#include "markdown_export.h"

#include "common/error.h"
#include "common/platform_fs.h"
#include "common/util.h"

#include <algorithm>
#include <cmath>
#include <string>
#include <string_view>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace fs = std::filesystem;

namespace meowo {

namespace {

constexpr size_t kMaxSourceTextBytes = 256ull * 1024ull;

std::string collapse_single_line(std::string_view raw,
                                 const std::string& fallback = "") {
  const std::string clean = sanitize_utf8(std::string(raw));
  std::string out;
  out.reserve(clean.size());
  bool prev_space = true;
  for (size_t i = 0; i < clean.size();) {
    const unsigned char c = static_cast<unsigned char>(clean[i]);
    // Collapse U+2028 (E2 80 A8) and U+2029 (E2 80 A9) as spaces.
    if (c == 0xE2u && i + 2 < clean.size() &&
        static_cast<unsigned char>(clean[i + 1]) == 0x80u &&
        (static_cast<unsigned char>(clean[i + 2]) == 0xA8u ||
         static_cast<unsigned char>(clean[i + 2]) == 0xA9u)) {
      if (!prev_space) {
        out.push_back(' ');
        prev_space = true;
      }
      i += 3;
      continue;
    }
    if (c <= 0x20u || c == 0x7Fu) {
      if (!prev_space) {
        out.push_back(' ');
        prev_space = true;
      }
      ++i;
      continue;
    }
    out.push_back(static_cast<char>(c));
    prev_space = false;
    ++i;
  }
  while (!out.empty() && out.back() == ' ') out.pop_back();
  return out.empty() ? fallback : out;
}

bool is_blank_text(std::string_view text) {
  for (unsigned char c : text) {
    if (c > 0x20u) return false;
  }
  return true;
}

std::string adaptive_fence(std::string_view text) {
  size_t longest = 0;
  size_t cur = 0;
  for (char c : text) {
    if (c == '`') {
      ++cur;
      if (cur > longest) longest = cur;
    } else {
      cur = 0;
    }
  }
  return std::string(std::max<size_t>(3, longest + 1), '`');
}

struct TextBoxEntry {
  std::string id;
  double x = 40.0;
  double y = 40.0;
  std::string markdown;
};

struct PageCounts {
  int64_t strokes = 0;
  int64_t texts = 0;
  int64_t images = 0;
  int64_t attachments = 0;
  int64_t total() const { return strokes + texts + images + attachments; }
};

class MarkdownWriter {
 public:
  explicit MarkdownWriter(const fs::path& path) : temp_path_(path) {
    std::string err;
    if (!file_.open_exclusive(path, false, err)) {
      throw CoreError("storage_export_failed",
                      "Unable to create Markdown export temp file: " + err);
    }
    guard_.set(path, true);
  }

  void append(std::string_view s) {
    if (s.empty()) return;
    buf_.append(s);
    if (buf_.size() >= 64 * 1024) flush();
  }

  void flush() {
    if (buf_.empty()) return;
    std::string err;
    if (!file_.write_all(buf_.data(), buf_.size(), err)) {
      file_.close_quietly();
      throw CoreError("storage_export_failed",
                      "Unable to write Markdown export: " + err);
    }
    written_ += static_cast<int64_t>(buf_.size());
    buf_.clear();
  }

  int64_t finish() {
    flush();
    std::string err;
    if (!file_.sync_and_close(err)) {
      throw CoreError("storage_export_failed",
                      "Unable to sync Markdown export: " + err);
    }
    guard_.release();
    return written_;
  }

 private:
  fs::path temp_path_;
  ExclusiveFile file_;
  TempPath guard_;
  std::string buf_;
  int64_t written_ = 0;
};

std::string plural(int64_t n, const char* singular, const char* plural_form) {
  return std::to_string(n) + " " + (n == 1 ? singular : plural_form);
}

}  // namespace

int64_t write_markdown_notes_export(Database& db,
                                    const std::string& document_id,
                                    const fs::path& temp_target) {
  // Verify document exists and load header metadata.
  std::string title;
  std::string kind;
  std::string book_format;
  std::string author;
  std::string orig_title;
  int page_count = 0;

  {
    Statement stmt(
        db,
        "SELECT title, kind, COALESCE(book_format, ''), author, "
        "original_title, page_count FROM documents "
        "WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
    stmt.bind_text_static(1, document_id);
    if (!stmt.step_row()) {
      // Fallback: support exporting a first-class Memo via its ID so
      // MemoDetailScreen._exportMarkdown uses the exact same atomic pipeline.
      Statement mstmt(
          db,
          "SELECT basic_markdown, detail_markdown FROM memos "
          "WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
      mstmt.bind_text_static(1, document_id);
      if (!mstmt.step_row()) {
        throw CoreError("document_not_found", "Document not found");
      }
      const std::string basic = mstmt.column_text(0);
      const std::string detail = mstmt.column_text(1);
      MarkdownWriter out(temp_target);
      const bool has_basic = !trim(basic).empty();
      const bool has_detail = !trim(detail).empty();
      if (has_basic) {
        out.append(basic);
        if (basic.back() != '\n') out.append("\n");
      }
      if (has_basic && has_detail) {
        out.append("\n---\n\n");
      }
      if (has_detail) {
        out.append(detail);
        if (detail.back() != '\n') out.append("\n");
      }
      if (!has_basic && !has_detail) {
        out.append("# Memo\n");
      }
      return out.finish();
    }
    title = collapse_single_line(stmt.column_text_view(0), "Untitled");
    kind = stmt.column_text(1);
    book_format = stmt.column_text(2);
    author = collapse_single_line(stmt.column_text_view(3));
    orig_title = collapse_single_line(stmt.column_text_view(4));
    page_count = stmt.column_int(5);
  }

  MarkdownWriter out(temp_target);
  out.append("# ");
  out.append(title);
  out.append("\n");

  if (kind == "outline") {
    if (table_exists(db, "outline_pages")) {
      struct OutlineNode {
        std::string id;
        std::string parent_id;
        std::string title;
      };
      std::vector<OutlineNode> nodes;
      std::unordered_set<std::string> present_ids;
      std::unordered_map<std::string, std::vector<size_t>> children;
      Statement os(
          db,
          "SELECT id, COALESCE(parent_id, ''), title "
          "FROM outline_pages "
          "WHERE document_id = ? AND deleted_at IS NULL AND trashed_at IS NULL "
          "  AND is_template = 0 "
          "ORDER BY sort_key ASC, created_at ASC, id ASC;");
      os.bind_text_static(1, document_id);
      while (os.step_row()) {
        const std::string id = os.column_text(0);
        present_ids.insert(id);
        nodes.push_back(OutlineNode{id, os.column_text(1), os.column_text(2)});
      }
      Statement load_md(
          db,
          "SELECT content_markdown FROM outline_pages WHERE id = ? LIMIT 1;");
      for (size_t idx = 0; idx < nodes.size(); ++idx) {
        const std::string& pid = nodes[idx].parent_id;
        if (!pid.empty() && present_ids.count(pid)) {
          children[pid].push_back(idx);
        } else {
          children[""].push_back(idx);
        }
      }
      std::unordered_set<std::string> visited;
      auto emit = [&](auto&& self, const std::string& pid, int depth) -> void {
        if (depth > 256) return;
        auto it = children.find(pid);
        if (it == children.end()) return;
        for (size_t idx : it->second) {
          const auto& n = nodes[idx];
          if (!visited.insert(n.id).second) continue;
          load_md.reset();
          load_md.bind_text_static(1, n.id);
          const std::string md =
              load_md.step_row() ? load_md.column_text(0) : std::string();
          const int hlevel = std::clamp(depth + 2, 2, 6);
          out.append("\n---\n\n");
          out.append(std::string(static_cast<size_t>(hlevel), '#'));
          out.append(" ");
          out.append(n.title.empty() ? "Untitled" : n.title);
          out.append("\n");
          if (!md.empty()) {
            out.append("\n");
            out.append(md);
            if (md.back() != '\n') out.append("\n");
          }
          self(self, n.id, depth + 1);
        }
      };
      emit(emit, "", 0);
      // Emit any disconnected cycle nodes that were unreachable from roots.
      for (size_t idx = 0; idx < nodes.size(); ++idx) {
        if (!visited.count(nodes[idx].id)) {
          children["__cycle_roots__"].push_back(idx);
        }
      }
      if (children.count("__cycle_roots__")) {
        emit(emit, "__cycle_roots__", 0);
      }
    }
    return out.finish();
  }

  const bool is_book = (kind == "book");
  if (is_book) {
    bool wrote_meta = false;
    auto write_quote = [&](std::string_view label, std::string_view val) {
      if (val.empty()) return;
      if (!wrote_meta) {
        out.append("\n");
        wrote_meta = true;
      }
      out.append("> ");
      out.append(label);
      out.append(": ");
      out.append(val);
      out.append("\n");
    };
    write_quote("Author", author);
    if (!orig_title.empty() && orig_title != title) {
      write_quote("Original title", orig_title);
    }
    if (!book_format.empty()) {
      const std::string fmt_upper = (book_format == "epub") ? "EPUB" : "PDF";
      write_quote("Source",
                  fmt_upper + " \xC2\xB7 " + plural(page_count, "page", "pages"));
    }
  }

  // Stream pages in order (never reads stroke/image/attachment blobs!).
  Statement p_stmt(
      db,
      "SELECT p.id, p.page_index, typeof(p.page_index), p.is_note_page, "
      "p.source_index, COALESCE(b.text_content, '') "
      "FROM pages p "
      "LEFT JOIN book_page_texts b "
      "  ON b.document_id = p.document_id AND b.page_index = p.source_index "
      "WHERE p.document_id = ? AND p.deleted_at IS NULL "
      "ORDER BY p.page_index, p.sort_key, p.id;");
  p_stmt.bind_text_static(1, document_id);

  Statement count_stmt(
      db,
      "SELECT e.kind, COUNT(*) FROM elements e "
      "JOIN layers l ON l.id = e.layer_id "
      "WHERE l.page_id = ? AND e.page_id = l.page_id AND e.deleted_at IS NULL "
      "  AND l.deleted_at IS NULL AND l.visible != 0 "
      "GROUP BY e.kind;");

  Statement text_stmt(
      db,
      "SELECT e.id, e.data_json FROM elements e "
      "JOIN layers l ON l.id = e.layer_id "
      "WHERE l.page_id = ? AND e.page_id = l.page_id AND e.kind = 'text' AND e.deleted_at IS NULL "
      "  AND l.deleted_at IS NULL AND l.visible != 0;");

  int64_t expected_page_index = 0;
  while (p_stmt.step_row()) {
    const std::string pid = p_stmt.column_text(0);
    if (p_stmt.column_text_view(2) != "integer") {
      throw CoreError("invalid_document_format",
                      "Page index must be an integer");
    }
    const int64_t raw_page_index = p_stmt.column_int64(1);
    if (raw_page_index < 0 || raw_page_index != expected_page_index ||
        raw_page_index >= std::numeric_limits<int>::max()) {
      throw CoreError("invalid_document_format",
                      "Page indexes must be contiguous starting from 0");
    }
    ++expected_page_index;
    const int page_index = static_cast<int>(raw_page_index);
    const bool is_note = p_stmt.column_int(3) != 0;
    const std::string src_text =
        truncate_utf8(sanitize_utf8(p_stmt.column_text(5)), kMaxSourceTextBytes);

    PageCounts counts;
    count_stmt.reset();
    count_stmt.bind_text_static(1, pid);
    while (count_stmt.step_row()) {
      const std::string k = count_stmt.column_text(0);
      const int64_t n = count_stmt.column_int64(1);
      if (k == "stroke") counts.strokes = n;
      else if (k == "text") counts.texts = n;
      else if (k == "image") counts.images = n;
      else if (k == "attachment") counts.attachments = n;
    }

    std::vector<TextBoxEntry> boxes;
    text_stmt.reset();
    text_stmt.bind_text_static(1, pid);
    while (text_stmt.step_row()) {
      const std::string eid = text_stmt.column_text(0);
      const json data = json::parse(text_stmt.column_text(1), nullptr, false);
      if (data.is_discarded() || !data.is_object()) {
        throw CoreError("invalid_document_format",
                        "Invalid text element JSON during Markdown export");
      }
      double x = 40.0;
      double y = 40.0;
      if (data.contains("x") && !data["x"].is_null()) {
        if (!data["x"].is_number() || !std::isfinite(data["x"].get<double>())) {
          throw CoreError("invalid_document_format", "Invalid text x");
        }
        x = data["x"].get<double>();
      }
      if (data.contains("y") && !data["y"].is_null()) {
        if (!data["y"].is_number() || !std::isfinite(data["y"].get<double>())) {
          throw CoreError("invalid_document_format", "Invalid text y");
        }
        y = data["y"].get<double>();
      }
      const std::string md = sanitize_utf8(json_string(data, "markdown"));
      if (!is_blank_text(md)) {
        boxes.push_back(TextBoxEntry{eid, x, y, md});
      }
    }
    std::sort(boxes.begin(), boxes.end(),
              [](const TextBoxEntry& a, const TextBoxEntry& b) {
                if (a.y != b.y) return a.y < b.y;
                if (a.x != b.x) return a.x < b.x;
                return a.id < b.id;
              });

    if (boxes.empty() && counts.total() == 0) continue;

    out.append("\n## Page ");
    out.append(std::to_string(page_index + 1));
    if (is_book) {
      out.append(is_note ? " (Note)" : " (Source)");
    }
    out.append("\n");

    for (const auto& box : boxes) {
      out.append("\n");
      out.append(box.markdown);
      if (box.markdown.back() != '\n') out.append("\n");
    }

    if (counts.total() > 0) {
      out.append("\nAnnotations: ");
      out.append(std::to_string(counts.strokes) + " stroke(s), ");
      out.append(std::to_string(counts.texts) + " text box(es), ");
      out.append(std::to_string(counts.images) + " image(s), ");
      out.append(std::to_string(counts.attachments) + " attachment(s)\n");
    }

    if (is_book && !is_note && counts.total() > 0 && !is_blank_text(src_text)) {
      const std::string fence = adaptive_fence(src_text);
      out.append("\nSource text:\n");
      out.append(fence);
      out.append("\n");
      out.append(src_text);
      if (src_text.back() != '\n') out.append("\n");
      out.append(fence);
      out.append("\n");
    }
  }

  // EPUB semantic highlights & notes (from epub_annotations).
  if (is_book && book_format == "epub") {
    Statement ann_stmt(
        db,
        "SELECT chapter_index, quote_exact, note_markdown "
        "FROM epub_annotations "
        "WHERE document_id = ? AND deleted_at IS NULL "
        "ORDER BY chapter_index, start_offset, id;");
    ann_stmt.bind_text_static(1, document_id);
    bool wrote_header = false;
    while (ann_stmt.step_row()) {
      const int chap = ann_stmt.column_int(0);
      const std::string quote = sanitize_utf8(ann_stmt.column_text(1));
      const std::string note = sanitize_utf8(ann_stmt.column_text(2));
      if (is_blank_text(quote) && is_blank_text(note)) continue;
      if (!wrote_header) {
        out.append("\n## Highlights & Notes\n");
        wrote_header = true;
      }
      out.append("\n### Chapter ");
      out.append(std::to_string(chap + 1));
      out.append("\n");
      if (!is_blank_text(quote)) {
        out.append("\n> ");
        out.append(collapse_single_line(quote));
        out.append("\n");
      }
      if (!is_blank_text(note)) {
        out.append("\n");
        out.append(note);
        if (note.back() != '\n') out.append("\n");
      }
    }
  }

  return out.finish();
}

}  // namespace meowo
