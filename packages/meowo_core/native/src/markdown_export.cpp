#include "markdown_export.h"

#include "common/error.h"
#include "common/sqlite.h"
#include "common/util.h"
#include "document_store.h"

#include <fcntl.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <cmath>
#include <cstring>
#include <limits>
#include <string>
#include <system_error>
#include <utility>
#include <vector>

namespace fs = std::filesystem;

namespace meowo {

namespace {

constexpr size_t kMaxPageTextExportBytes = 256ull * 1024ull;

struct Utf8Scalar {
  uint32_t cp = 0xFFFDu;
  size_t offset = 0;
  size_t length = 1;
};

Utf8Scalar decode_scalar(const std::string& text, size_t index) {
  const unsigned char lead = static_cast<unsigned char>(text[index]);
  if (lead < 0x80u) return {lead, index, 1};
  size_t length = 0;
  uint32_t value = 0;
  if ((lead & 0xE0u) == 0xC0u) {
    length = 2;
    value = lead & 0x1Fu;
  } else if ((lead & 0xF0u) == 0xE0u) {
    length = 3;
    value = lead & 0x0Fu;
  } else if ((lead & 0xF8u) == 0xF0u) {
    length = 4;
    value = lead & 0x07u;
  } else {
    return {0xFFFDu, index, 1};
  }
  if (index + length > text.size()) return {0xFFFDu, index, 1};
  for (size_t i = 1; i < length; ++i) {
    const unsigned char byte = static_cast<unsigned char>(text[index + i]);
    if ((byte & 0xC0u) != 0x80u) return {0xFFFDu, index, 1};
    value = (value << 6) | (byte & 0x3Fu);
  }
  bool valid = true;
  if (length == 2) {
    valid = lead >= 0xC2u;
  } else if (length == 3) {
    if (lead == 0xE0u) valid = value >= 0x800u;
    else if (lead == 0xEDu) valid = value <= 0xD7FFu;
  } else {
    valid = value >= 0x10000u && value <= 0x10FFFFu;
  }
  if (!valid) return {0xFFFDu, index, 1};
  return {value, index, length};
}

bool is_single_line_space(uint32_t cp) {
  if (cp == ' ') return true;
  if (cp < 0x20u || cp == 0x7Fu || (cp >= 0x80u && cp <= 0x9Fu)) return true;
  return cp == 0x2028u || cp == 0x2029u;
}

// Folds CR/LF/C0/C1 controls and Unicode line separators to single spaces,
// collapses space runs, trims, and guarantees valid UTF-8. Used for headings
// and book metadata so stored text can never inject extra Markdown lines.
std::string sanitize_single_line(const std::string& raw) {
  const std::string clean = sanitize_utf8(raw);
  std::string out;
  out.reserve(clean.size());
  bool pending_space = false;
  for (size_t i = 0; i < clean.size();) {
    const Utf8Scalar scalar = decode_scalar(clean, i);
    if (is_single_line_space(scalar.cp)) {
      if (!out.empty()) pending_space = true;
    } else {
      if (pending_space) {
        out.push_back(' ');
        pending_space = false;
      }
      out.append(clean, scalar.offset, scalar.length);
    }
    i += scalar.length;
  }
  return out;
}

bool is_unicode_space(uint32_t cp) {
  if (cp == ' ' || (cp >= 0x09u && cp <= 0x0Du)) return true;
  if (cp == 0x85u || cp == 0xA0u || cp == 0x1680u) return true;
  if (cp >= 0x2000u && cp <= 0x200Au) return true;
  return cp == 0x2028u || cp == 0x2029u || cp == 0x202Fu ||
         cp == 0x205Fu || cp == 0x3000u;
}

bool is_blank_text(const std::string& text) {
  for (size_t i = 0; i < text.size();) {
    const Utf8Scalar scalar = decode_scalar(text, i);
    if (!is_unicode_space(scalar.cp)) return false;
    i += scalar.length;
  }
  return true;
}

size_t longest_backtick_run(const std::string& content) {
  size_t longest = 0;
  size_t current = 0;
  for (const char c : content) {
    if (c == '`') {
      ++current;
      if (current > longest) longest = current;
    } else {
      current = 0;
    }
  }
  return longest;
}

// Streams Markdown blocks directly to an exclusively created temporary file in
// the target directory. Memory is bounded per page: at most one body Markdown
// string, the current page's visible text box strings, and (for book source
// pages) stored source text sanitized/truncated to 256 KiB are held at a time.
// SQL projections never select stroke/image/attachment data_json (no stroke
// points), blobs, or source assets; the document is never assembled into one
// in-memory string.
class MarkdownStream {
 public:
  explicit MarkdownStream(const fs::path& path) {
    const std::string raw = path.string();
    const int fd = ::open(raw.c_str(),
                          O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW,
                          0644);
    if (fd < 0) {
      const int error = errno;
      throw CoreError("storage_export_failed",
                      "Unable to create Markdown export file: " +
                          std::string(std::strerror(error)));
    }
    fd_ = fd;
  }

  ~MarkdownStream() {
    if (fd_ >= 0) ::close(fd_);
  }

  MarkdownStream(const MarkdownStream&) = delete;
  MarkdownStream& operator=(const MarkdownStream&) = delete;

  // Writes |text| verbatim (already UTF-8 sanitized) as one Markdown block.
  void block(const std::string& text) {
    begin_block();
    write_bytes(text.data(), text.size());
    ensure_newline();
  }

  void fenced_block(const std::string& content, size_t delimiter_length) {
    const std::string delimiter(delimiter_length, '`');
    begin_block();
    write_bytes(delimiter.data(), delimiter.size());
    write_bytes("\n", 1);
    if (!content.empty()) {
      write_bytes(content.data(), content.size());
      ensure_newline();
    }
    write_bytes(delimiter.data(), delimiter.size());
    ensure_newline();
  }

  int64_t finish() {
    ensure_newline();
    flush_buffer();
    int failure = 0;
    while (::fsync(fd_) != 0) {
      if (errno == EINTR) continue;
      failure = errno;
      break;
    }
    if (::close(fd_) != 0 && failure == 0) failure = errno;
    fd_ = -1;
    if (failure != 0) {
      throw CoreError("storage_export_failed",
                      "Unable to finalize Markdown export: " +
                          std::string(std::strerror(failure)));
    }
    return bytes_;
  }

 private:
  static constexpr size_t kWriteBufferCapacity = 32ull * 1024ull;
  int fd_ = -1;
  int64_t bytes_ = 0;
  bool has_block_ = false;
  bool last_newline_ = true;
  std::string buffer_;

  void begin_block() {
    if (has_block_) write_bytes("\n", 1);
    has_block_ = true;
  }

  void ensure_newline() {
    if (bytes_ > 0 && !last_newline_) write_bytes("\n", 1);
  }

  void flush_buffer() {
    if (buffer_.empty()) return;
    write_raw(buffer_.data(), buffer_.size());
    buffer_.clear();
  }

  void write_bytes(const char* data, size_t length) {
    if (length == 0) return;
    if (bytes_ > std::numeric_limits<int64_t>::max() -
                    static_cast<int64_t>(length)) {
      throw CoreError("storage_export_failed",
                      "Markdown export is too large");
    }
    bytes_ += static_cast<int64_t>(length);
    last_newline_ = data[length - 1] == '\n';
    if (length >= kWriteBufferCapacity) {
      flush_buffer();
      write_raw(data, length);
      return;
    }
    if (buffer_.size() + length > kWriteBufferCapacity) {
      flush_buffer();
    }
    buffer_.append(data, length);
  }

  void write_raw(const char* data, size_t length) {
    size_t offset = 0;
    while (offset < length) {
      const size_t chunk = std::min<size_t>(length - offset, 1024ull * 1024ull);
      const ssize_t written = ::write(fd_, data + offset, chunk);
      if (written < 0) {
        if (errno == EINTR) continue;
        const int error = errno;
        throw CoreError("storage_export_failed",
                        "Unable to write Markdown export: " +
                            std::string(std::strerror(error)));
      }
      if (written == 0) {
        throw CoreError("storage_export_failed",
                        "Unable to write Markdown export: short write");
      }
      offset += static_cast<size_t>(written);
    }
  }
};

struct PageListRow {
  std::string id;
  int64_t page_index = 0;
  bool is_note = false;
};

struct PageCounts {
  int64_t stroke = 0;
  int64_t text = 0;
  int64_t image = 0;
  int64_t attachment = 0;

  int64_t total() const { return stroke + text + image + attachment; }
};

struct TextBox {
  double x = 40.0;
  double y = 40.0;
  std::string id;
  std::string markdown;
};

void write_header(MarkdownStream& out, const json& meta, const std::string& kind) {
  std::string title = sanitize_single_line(json_string(meta, "title"));
  if (title.empty()) title = "Untitled";
  out.block("# " + title);

  if (kind != "book" || !meta.contains("book") || !meta["book"].is_object()) {
    return;
  }
  const json& book = meta["book"];
  std::string metadata;
  const auto add_line = [&](const std::string& line) {
    if (!metadata.empty()) metadata.push_back('\n');
    metadata += line;
  };
  const std::string author = sanitize_single_line(json_string(book, "author"));
  if (!author.empty()) add_line("> Author: " + author);
  const std::string original_title =
      sanitize_single_line(json_string(book, "title"));
  if (!original_title.empty()) add_line("> Original title: " + original_title);

  const std::string format = json_string(book, "format");
  std::string format_label;
  if (format == "pdf") {
    format_label = "PDF";
  } else if (format == "epub") {
    format_label = "EPUB";
  } else {
    format_label = sanitize_single_line(format);
  }
  int64_t page_count = 0;
  if (book.contains("pageCount") && book["pageCount"].is_number_integer()) {
    const auto count = optional_int64_field(book, "pageCount");
    if (count && *count > 0) page_count = *count;
  }
  std::string source = format_label;
  if (page_count > 0) {
    if (!source.empty()) source += " \xC2\xB7 ";
    source += std::to_string(page_count);
    source += page_count == 1 ? " page" : " pages";
  }
  if (!source.empty()) add_line("> Source: " + source);
  if (!metadata.empty()) out.block(metadata);
}

void append_counts_block(MarkdownStream& out, const PageCounts& counts) {
  if (counts.total() == 0) return;
  out.block("Annotations: " + std::to_string(counts.stroke) +
            " stroke(s), " + std::to_string(counts.text) +
            " text box(es), " + std::to_string(counts.image) +
            " image(s), " + std::to_string(counts.attachment) +
            " attachment(s)");
}

}  // namespace

int64_t write_markdown_notes_export(const fs::path& document_path,
                                    const fs::path& temp_target) {
  Database db = open_document_db(document_path, true);
  // A deferred read transaction pins one consistent snapshot of document meta,
  // pages and visible elements for the whole export.
  db.exec("BEGIN;");
  try {
    TempPath temp_cleanup;
    MarkdownStream out(temp_target);
    // Arm cleanup only after the exclusive open succeeded so an EEXIST
    // collision at temp_target (pre-existing file/symlink/directory) is never
    // removed by this export. On later failures only the file we created is
    // cleaned up; on success ownership transfers to the caller.
    temp_cleanup.set(temp_target);
    const json meta = load_document_meta(db);
    const std::string kind = json_string(meta, "kind", "paged");
    const bool is_book = kind == "book";
    write_header(out, meta, kind);

    std::vector<PageListRow> pages;
    {
      Statement stmt(db.get(),
                     "SELECT id, page_index, typeof(page_index), is_note_page "
                     "FROM pages ORDER BY page_index, id;");
      int64_t expected_index = 0;
      while (stmt.step_row()) {
        if (stmt.column_text(2) != "integer") {
          throw CoreError("invalid_document_format", "Page index is invalid");
        }
        const int64_t index = stmt.column_int64(1);
        if (index < 0 || index != expected_index) {
          throw CoreError("invalid_document_format",
                          "Page indexes must be contiguous from 0");
        }
        if (expected_index == std::numeric_limits<int64_t>::max()) {
          throw CoreError("invalid_document_format", "Page index is invalid");
        }
        ++expected_index;
        pages.push_back(PageListRow{stmt.column_text(0), index,
                                    stmt.column_int(3) != 0});
      }
    }

    Statement content_stmt(
        db.get(),
        "SELECT "
        "CASE WHEN body_json IS NULL THEN 1 "
        "     WHEN json_valid(body_json) != 1 THEN 0 "
        "     WHEN json_type(body_json) != 'object' THEN 0 "
        "     WHEN json_type(body_json, '$.markdown') IS NOT 'text' THEN 0 "
        "     ELSE 1 END, "
        "CASE WHEN body_json IS NULL THEN NULL "
        "     WHEN json_valid(body_json) != 1 THEN NULL "
        "     WHEN json_type(body_json) != 'object' THEN NULL "
        "     WHEN json_type(body_json, '$.markdown') = 'text' "
        "       THEN json_extract(body_json, '$.markdown') "
        "     ELSE NULL END, "
        "CASE WHEN ? THEN text_content ELSE NULL END "
        "FROM pages WHERE id=?;");
    Statement count_stmt(
        db.get(),
        "SELECT e.kind, COUNT(*) FROM elements e "
        "JOIN layers l ON l.id = e.layer_id "
        "WHERE l.page_id=? AND l.visible=1 GROUP BY e.kind;");
    Statement text_stmt(
        db.get(),
        "SELECT e.id, e.data_json FROM elements e "
        "JOIN layers l ON l.id = e.layer_id "
        "WHERE l.page_id=? AND l.visible=1 AND e.kind='text' "
        "ORDER BY e.element_index, e.id;");

    for (const auto& page : pages) {
      const bool is_note = page.is_note;
      // Count visible elements first so unannotated book source pages never
      // read/sanitize/truncate up to 256 KiB of text_content only to drop it.
      PageCounts counts;
      count_stmt.reset();
      count_stmt.bind_text(1, page.id);
      while (count_stmt.step_row()) {
        const std::string element_kind = count_stmt.column_text(0);
        const int64_t count = count_stmt.column_int64(1);
        if (element_kind == "stroke") {
          counts.stroke += count;
        } else if (element_kind == "text") {
          counts.text += count;
        } else if (element_kind == "image") {
          counts.image += count;
        } else if (element_kind == "attachment") {
          counts.attachment += count;
        } else {
          throw CoreError("invalid_document_format",
                          "Invalid element kind: " + element_kind);
        }
      }
      count_stmt.reset();

      // Stored source text is only read for annotated book source pages; notes,
      // unannotated source pages, and regular documents never read text_content.
      const bool source_page = is_book && !is_note;
      const bool need_source_text = source_page && counts.total() > 0;
      content_stmt.reset();
      content_stmt.bind_int(1, need_source_text ? 1 : 0);
      content_stmt.bind_text(2, page.id);
      if (!content_stmt.step_row()) {
        throw CoreError("invalid_document_format",
                        "Page row is missing");
      }
      const bool body_valid = content_stmt.column_int(0) != 0;
      std::string body_markdown =
          content_stmt.is_null(1) ? std::string() : content_stmt.column_text(1);
      std::string source_text =
          content_stmt.is_null(2) ? std::string() : content_stmt.column_text(2);
      content_stmt.reset();
      if (!body_valid) {
        throw CoreError("invalid_document_format",
                        "Invalid JSON metadata in pages.body_json");
      }
      body_markdown = sanitize_utf8(body_markdown);
      if (need_source_text) {
        source_text = truncate_utf8(sanitize_utf8(source_text),
                                    kMaxPageTextExportBytes);
      } else {
        source_text.clear();
      }

      std::vector<TextBox> boxes;
      text_stmt.reset();
      text_stmt.bind_text(1, page.id);
      while (text_stmt.step_row()) {
        const std::string element_id = text_stmt.column_text(0);
        const std::string raw_data = text_stmt.column_text(1);
        const json data = json::parse(raw_data, nullptr, false);
        if (data.is_discarded() || !data.is_object() ||
            json_string(data, "id") != element_id ||
            json_string(data, "type") != "text") {
          throw CoreError("invalid_document_format",
                          "Element metadata does not match its row");
        }
        const auto read_coordinate = [&](const char* key) {
          if (!data.contains(key) || data[key].is_null()) return 40.0;
          if (!data[key].is_number()) {
            throw CoreError("invalid_document_format",
                            "Text element coordinates are invalid");
          }
          const double value = data[key].get<double>();
          if (!std::isfinite(value)) {
            throw CoreError("invalid_document_format",
                            "Text element coordinates are invalid");
          }
          return value;
        };
        TextBox box;
        box.x = read_coordinate("x");
        box.y = read_coordinate("y");
        box.id = element_id;
        if (data.contains("markdown") && !data["markdown"].is_null()) {
          if (!data["markdown"].is_string()) {
            throw CoreError("invalid_document_format",
                            "Text element markdown is invalid");
          }
          box.markdown = data["markdown"].get<std::string>();
        }
        box.markdown = sanitize_utf8(box.markdown);
        if (!is_blank_text(box.markdown)) boxes.push_back(std::move(box));
      }
      text_stmt.reset();

      std::sort(boxes.begin(), boxes.end(),
                [](const TextBox& a, const TextBox& b) {
                  if (a.y < b.y) return true;
                  if (a.y > b.y) return false;
                  if (a.x < b.x) return true;
                  if (a.x > b.x) return false;
                  return a.id < b.id;
                });

      const bool body_present = !is_blank_text(body_markdown);
      const bool annotations_present = counts.total() > 0;
      if (!body_present && boxes.empty() && !annotations_present) {
        // Empty/whitespace-only pages (and zero-annotation book source pages,
        // even when stored text_content exists) are omitted deterministically.
        continue;
      }

      std::string heading = "## Page " + std::to_string(page.page_index + 1);
      if (is_book) heading += is_note ? " (Note)" : " (Source)";
      out.block(heading);
      if (body_present) out.block(body_markdown);
      for (const auto& box : boxes) out.block(box.markdown);
      append_counts_block(out, counts);
      // Book source stored text is a fallback only alongside visible
      // annotations; it is fenced adaptively and never extracted via MuPDF.
      if (source_page && annotations_present && !is_blank_text(source_text)) {
        out.block("Source text:");
        const size_t delimiter =
            std::max<size_t>(3, longest_backtick_run(source_text) + 1);
        out.fenced_block(source_text, delimiter);
      }
    }

    const int64_t bytes = out.finish();
    db.exec("COMMIT;");
    temp_cleanup.release();
    return bytes;
  } catch (...) {
    try {
      db.exec("ROLLBACK;");
    } catch (...) {
    }
    throw;
  }
}

}  // namespace meowo
