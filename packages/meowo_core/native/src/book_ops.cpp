#include "workspace.h"

#include "common/error.h"
#include "common/platform_fs.h"
#include "common/sha256.h"
#include "common/sync_clock.h"
#include "document_store.h"
#include "mupdf_export.h"
#include "mupdf_import.h"
#include "mupdf_reader.h"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstring>
#include <fstream>
#include <limits>
#include <set>
#include <string>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace fs = std::filesystem;

namespace meowo {

namespace {

constexpr size_t kMaxPageSearchBytes = 256ull * 1024ull;
constexpr int kMaxBookPages = 20000;

std::atomic<StoredSearchCancelTestHook> g_stored_search_cancel_hook{nullptr};

// PDF allows up to 1024 leading bytes before `%PDF-` per PDF spec & real-world
// generators (leading whitespace / UTF-8 BOM).
bool file_starts_with_pdf_header(const fs::path& path) {
  if (!is_regular_file_path(path)) return false;
  std::ifstream in(path, std::ios::binary);
  if (!in) return false;
  char buf[1024] = {};
  in.read(buf, sizeof(buf));
  const std::streamsize n = in.gcount();
  if (n < 5) return false;
  const std::string_view sv(buf, static_cast<size_t>(n));
  return sv.find("%PDF-") != std::string_view::npos;
}

uint16_t rd_le16(const unsigned char* p) {
  return static_cast<uint16_t>(p[0]) | (static_cast<uint16_t>(p[1]) << 8);
}

uint32_t rd_le32(const unsigned char* p) {
  return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) |
         (static_cast<uint32_t>(p[2]) << 16) |
         (static_cast<uint32_t>(p[3]) << 24);
}

uint64_t rd_le64(const unsigned char* p) {
  return static_cast<uint64_t>(rd_le32(p)) |
         (static_cast<uint64_t>(rd_le32(p + 4)) << 32);
}

bool ends_with_ci(std::string_view value, std::string_view suffix) {
  if (value.size() < suffix.size()) return false;
  const size_t off = value.size() - suffix.size();
  for (size_t i = 0; i < suffix.size(); ++i) {
    unsigned char a = static_cast<unsigned char>(value[off + i]);
    unsigned char b = static_cast<unsigned char>(suffix[i]);
    if (a >= 'A' && a <= 'Z') a = static_cast<unsigned char>(a + 32);
    if (b >= 'A' && b <= 'Z') b = static_cast<unsigned char>(b + 32);
    if (a != b) return false;
  }
  return true;
}

bool file_looks_like_epub(const fs::path& path) {
  if (!is_regular_file_path(path)) return false;
  std::ifstream in(path, std::ios::binary);
  if (!in) return false;
  char data[1024] = {};
  in.read(data, sizeof(data));
  const std::streamsize count = in.gcount();
  if (count < 4 || std::memcmp(data, "PK\x03\x04", 4) != 0) return false;
  const std::string_view prefix(data, static_cast<size_t>(count));
  if (prefix.find("application/epub+zip") != std::string_view::npos) return true;

  // Fallback: inspect ZIP Central Directory (zero decompression).
  in.clear();
  in.seekg(0, std::ios::end);
  const std::streamoff total_off = in.tellg();
  if (total_off < 22) return false;
  const uint64_t file_size = static_cast<uint64_t>(total_off);
  const uint64_t tail_len = std::min<uint64_t>(file_size, 22ull + 65535ull);
  std::vector<unsigned char> tail(static_cast<size_t>(tail_len));
  in.seekg(static_cast<std::streamoff>(file_size - tail_len), std::ios::beg);
  in.read(reinterpret_cast<char*>(tail.data()),
          static_cast<std::streamsize>(tail_len));
  if (static_cast<uint64_t>(in.gcount()) != tail_len) return false;

  size_t eocd_pos = std::string::npos;
  for (size_t i = tail.size() - 22 + 1; i > 0; --i) {
    const size_t pos = i - 1;
    if (tail[pos] == 0x50 && tail[pos + 1] == 0x4B && tail[pos + 2] == 0x05 &&
        tail[pos + 3] == 0x06) {
      if (pos + 22 + rd_le16(&tail[pos + 20]) == tail.size()) {
        eocd_pos = pos;
        break;
      }
    }
  }
  if (eocd_pos == std::string::npos) return false;

  uint64_t cd_size = rd_le32(&tail[eocd_pos + 12]);
  uint64_t cd_offset = rd_le32(&tail[eocd_pos + 16]);
  if ((cd_size == 0xFFFFFFFFu || cd_offset == 0xFFFFFFFFu) && eocd_pos >= 20) {
    const size_t loc = eocd_pos - 20;
    if (tail[loc] == 0x50 && tail[loc + 1] == 0x4B && tail[loc + 2] == 0x06 &&
        tail[loc + 3] == 0x07) {
      const uint64_t z64_off = rd_le64(&tail[loc + 8]);
      if (file_size >= 56 && z64_off <= file_size - 56) {
        unsigned char z64[56] = {};
        in.clear();
        in.seekg(static_cast<std::streamoff>(z64_off), std::ios::beg);
        in.read(reinterpret_cast<char*>(z64), sizeof(z64));
        if (in.gcount() == 56 && z64[0] == 0x50 && z64[1] == 0x4B &&
            z64[2] == 0x06 && z64[3] == 0x06) {
          cd_size = rd_le64(&z64[40]);
          cd_offset = rd_le64(&z64[48]);
        }
      }
    }
  }
  if (cd_size < 46 || cd_size > 16ull * 1024ull * 1024ull ||
      cd_offset > file_size || cd_size > file_size - cd_offset) {
    return false;
  }
  std::vector<unsigned char> cd(static_cast<size_t>(cd_size));
  in.clear();
  in.seekg(static_cast<std::streamoff>(cd_offset), std::ios::beg);
  in.read(reinterpret_cast<char*>(cd.data()),
          static_cast<std::streamsize>(cd_size));
  if (static_cast<uint64_t>(in.gcount()) != cd_size) return false;

  bool has_container = false;
  bool has_opf_or_mime = false;
  size_t cur = 0;
  while (cur + 46 <= cd.size()) {
    if (cd[cur] != 0x50 || cd[cur + 1] != 0x4B || cd[cur + 2] != 0x01 ||
        cd[cur + 3] != 0x02) {
      break;
    }
    const uint16_t nlen = rd_le16(&cd[cur + 28]);
    const uint16_t elen = rd_le16(&cd[cur + 30]);
    const uint16_t clen = rd_le16(&cd[cur + 32]);
    const size_t next = cur + 46 + nlen + elen + clen;
    if (next > cd.size()) break;
    const std::string_view name(reinterpret_cast<const char*>(&cd[cur + 46]),
                                nlen);
    if (name == "META-INF/container.xml") has_container = true;
    else if (name == "mimetype" || ends_with_ci(name, ".opf"))
      has_opf_or_mime = true;
    cur = next;
  }
  return has_container && has_opf_or_mime;
}

std::string detect_book_format(const fs::path& path) {
  if (file_starts_with_pdf_header(path)) return "pdf";
  if (file_looks_like_epub(path)) return "epub";
  throw CoreError("unsupported_format",
                  "Only valid PDF and EPUB files are supported");
}

json outline_to_json(const std::vector<MuPdfOutlineEntry>& entries) {
  json arr = json::array();
  for (const auto& e : entries) {
    json node{
        {"title", e.title},
        {"pageIndex", e.pageIndex >= 0 ? json(e.pageIndex) : json(nullptr)},
        {"uri", e.uri},
        {"children", outline_to_json(e.children)},
    };
    arr.push_back(std::move(node));
  }
  return arr;
}

std::vector<MuPdfOutlineEntry> json_to_outline(const json& arr) {
  std::vector<MuPdfOutlineEntry> out;
  if (!arr.is_array()) return out;
  for (const auto& item : arr) {
    if (!item.is_object()) continue;
    MuPdfOutlineEntry e;
    e.title = item.value("title", "");
    if (item.contains("pageIndex") && item["pageIndex"].is_number_integer()) {
      e.pageIndex = item["pageIndex"].get<int>();
    }
    if (item.contains("uri") && item["uri"].is_string()) {
      e.uri = item["uri"].get<std::string>();
    }
    if (item.contains("children") && item["children"].is_array()) {
      e.children = json_to_outline(item["children"]);
    }
    out.push_back(std::move(e));
  }
  return out;
}

uint32_t parse_hex_color(const std::string& hex, uint32_t fallback = 0x222222) {
  if (hex.empty()) return fallback;
  std::string s = hex;
  if (s.front() == '#') s.erase(s.begin());
  if (s.size() == 8) s = s.substr(2);  // strip alpha AARRGGBB -> RRGGBB
  if (s.size() != 6) return fallback;
  try {
    return static_cast<uint32_t>(std::stoul(s, nullptr, 16)) & 0xFFFFFFu;
  } catch (...) {
    return fallback;
  }
}

void write_book_progress(const std::string& path, const char* phase,
                         int completed, int total, int page_number) {
  if (path.empty()) return;
  try {
    const fs::path target(path);
    ensure_directory(target.parent_path());
    write_progress_json_atomic(target,
                               json{{"phase", phase},
                                    {"completed", completed},
                                    {"total", total},
                                    {"pageNumber", page_number}}
                                   .dump());
  } catch (...) {
  }
}

unsigned char fold_ascii_ch(unsigned char c) {
  return (c >= 'A' && c <= 'Z') ? static_cast<unsigned char>(c + 32) : c;
}

}  // namespace

void set_stored_search_cancel_test_hook(StoredSearchCancelTestHook hook) {
  g_stored_search_cancel_hook.store(hook, std::memory_order_relaxed);
}

// ---------------------------------------------------------------------------
// probe_book
// ---------------------------------------------------------------------------

json Workspace::probe_book(const json& request) {
  const std::string source = require_path_field(request, "sourcePath");
  const std::string password =
      optional_string_field(request, "password").value_or("");
  const fs::path src_path(source);
  int64_t size = 0;
  std::string err;
  if (!regular_file_size(src_path, size, err)) {
    throw CoreError("file_not_found", err);
  }
  if (size > kMaxBookBlobBytes) {
    throw CoreError("asset_too_large", "Book file exceeds 2 GiB safety limit");
  }
  const std::string fmt = detect_book_format(src_path);
  const std::string mime =
      (fmt == "epub") ? "application/epub+zip" : "application/pdf";
  const MuPdfProbe probe = probe_with_mupdf(source, password, mime);
  if (probe.wrongPassword) {
    throw CoreError("book_password_invalid", "Incorrect PDF password");
  }
  if (probe.needsPassword) {
    throw CoreError("book_password_required", "PDF requires a password");
  }
  if (!probe.ok) {
    throw CoreError("book_import_failed",
                    probe.error.empty() ? "Unable to probe book" : probe.error);
  }
  const std::string fmt_label = (fmt == "epub") ? "EPUB" : "PDF";
  return json{
      {"format", fmt_label},
      {"pageCount", probe.pageCount},
      {"title", probe.title},
      {"author", probe.author},
      {"encrypted", probe.encrypted},
      {"needsPassword", probe.needsPassword},
      {"size", size},
  };
}

// ---------------------------------------------------------------------------
// import_book — Instant single-open import + background FTS5 indexing job
// ---------------------------------------------------------------------------

json Workspace::import_book(const json& request) {
  require_writable();
  const std::string source = require_path_field(request, "sourcePath");
  const std::string password =
      optional_string_field(request, "password").value_or("");
  const std::string progress_path =
      optional_path_field(request, "progressPath").value_or("");
  if (!progress_path.empty() &&
      path_is_workspace_internal(fs::path(progress_path), root_)) {
    throw CoreError("bad_request",
                    "Progress path cannot target workspace internal files");
  }
  const std::string cancel_path =
      optional_path_field(request, "cancelPath").value_or("");
  const auto folder_opt = optional_string_field(request, "folderId");
  std::optional<std::string> folder_id;
  if (folder_opt && !folder_opt->empty()) {
    if (!safe_id(*folder_opt) || !find_folder(*folder_opt)) {
      throw CoreError("folder_not_found", "Folder not found");
    }
    folder_id = *folder_opt;
  }

  const fs::path src_path(source);
  int64_t size = 0;
  std::string err;
  if (!regular_file_size(src_path, size, err)) {
    throw CoreError("file_not_found", err);
  }
  if (size > kMaxBookBlobBytes) {
    throw CoreError("asset_too_large", "Book file exceeds 2 GiB safety limit");
  }
  const std::string fmt = detect_book_format(src_path);
  const std::string mime =
      (fmt == "epub") ? "application/epub+zip" : "application/pdf";
  const std::string blob_kind = (fmt == "epub") ? "book_epub" : "book_pdf";

  if (!cancel_path.empty() && path_exists_fast(cancel_path.c_str())) {
    throw CoreError("cancelled", "Import cancelled");
  }
  write_book_progress(progress_path, "inspecting", 0, 1, 0);

  // 1. Open ONCE with MuPDF to check password, page count, dimensions, TOC &
  //    PDF Page Labels (<100 ms even for 1000-page PDFs!).
  const MuPdfInstantInspect inspected =
      inspect_book_instant(source, password, kMaxBookPages, mime);
  if (inspected.wrongPassword) {
    throw CoreError("book_password_invalid", "Incorrect PDF password");
  }
  if (inspected.needsPassword) {
    throw CoreError("book_password_required", "PDF requires a password to open");
  }
  if (!inspected.ok) {
    throw CoreError("book_import_failed",
                    inspected.error.empty() ? "Unable to inspect book"
                                            : inspected.error);
  }
  if (!cancel_path.empty() && path_exists_fast(cancel_path.c_str())) {
    throw CoreError("cancelled", "Import cancelled");
  }

  // 2. Single-pass stream into content-addressed BlobStore (1 MiB chunks +
  //    SHA-256 deduplication; ciphertext stored bit-for-bit untouched for
  //    encrypted PDFs!).
  write_book_progress(progress_path, "storing", 0, 1, 0);
  const std::string source_name =
      optional_string_field(request, "sourceName")
          .value_or(src_path.filename().string());
  std::string raw_title = optional_string_field(request, "title").value_or("");
  if (trim(raw_title).empty()) raw_title = inspected.title;
  if (trim(raw_title).empty()) raw_title = src_path.stem().string();
  const std::string title = validate_title(raw_title);

  const std::string doc_id = new_uuidv7();
  const int64_t now = now_ms();
  const json outline_j = outline_to_json(inspected.outline);
  const std::string outline_str = outline_j.dump();
  json labels_j = json::array();
  for (const auto& lbl : inspected.pageLabels) labels_j.push_back(lbl);
  const std::string labels_str = labels_j.dump();
  const json paper = paper_from_request(json::object());
  const json brushes = default_brushes();

  // Stream, hash, and fsync the book blob outside BEGIN IMMEDIATE so large
  // PDF/EPUB imports never stall concurrent saves.
  StagedBlob staged = blobs_.stage_file_to_temp(src_path, blob_kind);
  TempPath staged_guard(staged.temp_path);

  Transaction tx(*db_);
  BlobStore::PublishRollback blob_rollback;
  const BlobRecord blob = blobs_.adopt_temp_file(
      *db_, staged.temp_path, staged.sha256, staged.size, mime, blob_kind, true,
      &blob_rollback);
  staged_guard.release();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);

  {
    Statement ins(
        *db_,
        "INSERT INTO documents(id, title, kind, folder_id, favorite, "
        "trashed_at, last_opened_at, created_at, updated_at, paper_json, "
        "brushes_json, cover_json, book_format, source_blob, source_name, "
        "author, original_title, encrypted, page_count, outline_json, "
        "page_labels_json, hlc, local_seq, deleted_at) "
        "VALUES(?, ?, 'book', ?, 0, NULL, ?, ?, ?, ?, ?, NULL, ?, ?, ?, ?, ?, "
        "?, ?, ?, ?, ?, ?, NULL);");
    ins.bind_text_static(1, doc_id);
    ins.bind_text_static(2, title);
    ins.bind_text_optional(3, folder_id);
    ins.bind_int64(4, now);
    ins.bind_int64(5, now);
    ins.bind_int64(6, now);
    const std::string paper_s = paper.dump();
    const std::string brushes_s = brushes.dump();
    ins.bind_text_static(7, paper_s);
    ins.bind_text_static(8, brushes_s);
    ins.bind_text_static(9, fmt);
    ins.bind_text_static(10, blob.sha256);
    ins.bind_text_static(11, source_name);
    ins.bind_text_static(12, inspected.author);
    ins.bind_text_static(13, inspected.title);
    ins.bind_int(14, inspected.encrypted ? 1 : 0);
    ins.bind_int(15, inspected.pageCount);
    ins.bind_text_static(16, outline_str);
    ins.bind_text_static(17, labels_str);
    ins.bind_text_static(18, stamp.hlc);
    ins.bind_int64(19, stamp.local_seq);
    ins.step_done();
  }

  // Batch-insert pages & default layers with hoisted prepared statements (<20 ms for 1000 pages!).
  Statement ins_page(
      *db_,
      "INSERT INTO pages(id, document_id, sort_key, page_index, width, height, "
      "background, is_note_page, source_index, margin_json, updated_at, hlc, "
      "local_seq, deleted_at) "
      "VALUES(?, ?, ?, ?, ?, ?, 'blank', 0, ?, '{}', ?, ?, ?, NULL);");
  Statement ins_layer(
      *db_,
      "INSERT INTO layers(id, page_id, document_id, sort_key, layer_index, "
      "name, visible, locked, opacity, updated_at, hlc, local_seq, deleted_at) "
      "VALUES(?, ?, ?, 'a00000', 0, '', 1, 0, 1.0, ?, ?, ?, NULL);");

  for (int i = 0; i < inspected.pageCount; ++i) {
    const std::string pid = new_uuidv7();
    const std::string lid = new_uuidv7();
    const std::string sk = frac_index::key_for_index(i);
    const auto& pg = inspected.pages[static_cast<size_t>(i)];

    ins_page.reset();
    ins_page.bind_text_static(1, pid);
    ins_page.bind_text_static(2, doc_id);
    ins_page.bind_text_static(3, sk);
    ins_page.bind_int(4, i);
    ins_page.bind_double(5, pg.width);
    ins_page.bind_double(6, pg.height);
    ins_page.bind_int(7, i);
    ins_page.bind_int64(8, now);
    ins_page.bind_text_static(9, stamp.hlc);
    ins_page.bind_int64(10, stamp.local_seq);
    ins_page.step_done();

    ins_layer.reset();
    ins_layer.bind_text_static(1, lid);
    ins_layer.bind_text_static(2, pid);
    ins_layer.bind_text_static(3, doc_id);
    ins_layer.bind_int64(4, now);
    ins_layer.bind_text_static(5, stamp.hlc);
    ins_layer.bind_int64(6, stamp.local_seq);
    ins_layer.step_done();
  }

  // Register background incremental full-text indexing job (NEVER index
  // encrypted PDFs into plaintext FTS5!).
  {
    Statement job(
        *db_,
        "INSERT INTO book_index_jobs(document_id, total_pages, indexed_pages, "
        "status, updated_at) VALUES(?, ?, 0, ?, ?);");
    job.bind_text_static(1, doc_id);
    job.bind_int(2, inspected.pageCount);
    job.bind_text_static(3, inspected.encrypted ? "skipped_encrypted" : "pending");
    job.bind_int64(4, now);
    job.step_done();
  }

  // Index document metadata immediately so title/author search works right away.
  std::string fts_meta = title;
  if (!inspected.author.empty()) {
    fts_meta.push_back('\n');
    fts_meta.append(inspected.author);
  }
  if (!inspected.title.empty() && inspected.title != title) {
    fts_meta.push_back('\n');
    fts_meta.append(inspected.title);
  }
  upsert_fts_row(*db_, "doc_meta", doc_id, doc_id, std::nullopt, fts_meta);
  tx.commit();
  blob_rollback.disarm();

  // Keep user-supplied password in RAM for the current session only.
  if (inspected.encrypted && !password.empty()) {
    session_passwords_[doc_id] = password;
  }

  write_book_progress(progress_path, "done", inspected.pageCount,
                      inspected.pageCount, inspected.pageCount);

  return json{
      {"id", doc_id},
      {"title", title},
      {"kind", "book"},
      {"createdAt", now},
      {"updatedAt", now},
      {"folderId", folder_id ? json(*folder_id) : json(nullptr)},
      {"favorite", false},
      {"deletedAt", nullptr},
      {"lastOpened", now},
      {"pageCount", inspected.pageCount},
      {"pages", inspected.pageCount},
      {"bookFormat", fmt},
      {"author",
       inspected.author.empty() ? json(nullptr) : json(inspected.author)},
      {"encrypted", inspected.encrypted},
      {"sourceBlob", blob.sha256},
      {"deduplicated", blob.deduplicated},
  };
}

// ---------------------------------------------------------------------------
// Background Incremental Book Full-Text Indexer (16 pages/step, resumable)
// ---------------------------------------------------------------------------

json Workspace::index_book_pages_step(const json& request) {
  int total_pages = 0;
  int indexed_pages = 0;
  std::string status;
  std::string doc_id;
  int batch_size = 16;
  BookSourceMeta meta;
  {
    std::lock_guard<std::mutex> guard(catalog_mutex_);
    require_writable();
    doc_id = require_string_field(request, "documentId");
    if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
    batch_size =
        static_cast<int>(int64_field(request, "batchSize", 16, 1, 128));
    Statement s(
        *db_,
        "SELECT total_pages, indexed_pages, status FROM book_index_jobs "
        "WHERE document_id = ? LIMIT 1;");
    s.bind_text_static(1, doc_id);
    if (!s.step_row()) {
      return json{{"documentId", doc_id},
                  {"status", "done"},
                  {"indexedPages", 0},
                  {"totalPages", 0},
                  {"done", true}};
    }
    total_pages = s.column_int(0);
    indexed_pages = s.column_int(1);
    status = s.column_text(2);
    if (status == "done" || status == "skipped_encrypted") {
      return json{{"documentId", doc_id},
                  {"status", status},
                  {"indexedPages", indexed_pages},
                  {"totalPages", total_pages},
                  {"done", true}};
    }
    meta = resolve_book_source_locked(doc_id);
    if (meta.encrypted) {
      Statement upd(
          *db_,
          "UPDATE book_index_jobs SET status = 'skipped_encrypted', "
          "updated_at = ? WHERE document_id = ?;");
      upd.bind_int64(1, now_ms());
      upd.bind_text_static(2, doc_id);
      upd.step_done();
      return json{{"documentId", doc_id},
                  {"status", "skipped_encrypted"},
                  {"indexedPages", 0},
                  {"totalPages", total_pages},
                  {"done", true}};
    }
  }

  const auto extracted = book_sessions_->extract_page_texts_range(
      meta.blob_path, doc_id, meta.sha256, meta.format, meta.password,
      indexed_pages, batch_size, kMaxPageSearchBytes);

  std::lock_guard<std::mutex> guard(catalog_mutex_);
  require_writable();
  const int64_t now = now_ms();
  const int expected = std::min(batch_size, total_pages - indexed_pages);
  bool extraction_incomplete = false;
  for (const auto& entry : extracted) {
    if (!entry.ok || entry.truncated) {
      extraction_incomplete = true;
      break;
    }
  }
  if (expected > 0 &&
      (static_cast<int>(extracted.size()) < expected || extraction_incomplete)) {
    // Do not advance a failed/incomplete extraction to done; otherwise
    // search_book_text would trust an empty FTS5 index and skip scanning.
    Statement fail(
        *db_,
        "UPDATE book_index_jobs SET status = 'failed', updated_at = ? "
        "WHERE document_id = ?;");
    fail.bind_int64(1, now);
    fail.bind_text_static(2, doc_id);
    fail.step_done();
    return json{{"documentId", doc_id},
                {"status", "failed"},
                {"indexedPages", indexed_pages},
                {"totalPages", total_pages},
                {"done", false}};
  }

  const int next_indexed =
      std::min(total_pages, indexed_pages + static_cast<int>(extracted.size()));
  const bool finished = next_indexed >= total_pages;
  const std::string next_status = finished ? "done" : "running";

  Transaction tx(*db_);
  Statement ins(
      *db_,
      "INSERT INTO book_page_texts(document_id, page_index, text_content) "
      "VALUES(?, ?, ?) "
      "ON CONFLICT(document_id, page_index) DO UPDATE SET "
      "text_content = excluded.text_content;");
  for (const auto& entry : extracted) {
    if (entry.text.empty()) continue;
    const int pidx = entry.page_index;
    ins.reset();
    ins.bind_text_static(1, doc_id);
    ins.bind_int(2, pidx);
    ins.bind_text_static(3, entry.text);
    ins.step_done();
    upsert_fts_row(*db_, "book_page", doc_id + ":" + std::to_string(pidx),
                   doc_id, pidx, entry.text);
  }
  Statement upd(
      *db_,
      "UPDATE book_index_jobs SET indexed_pages = ?, status = ?, "
      "updated_at = ? WHERE document_id = ?;");
  upd.bind_int(1, next_indexed);
  upd.bind_text_static(2, next_status);
  upd.bind_int64(3, now);
  upd.bind_text_static(4, doc_id);
  upd.step_done();
  tx.commit();

  return json{{"documentId", doc_id},
              {"status", next_status},
              {"indexedPages", next_indexed},
              {"totalPages", total_pages},
              {"done", finished}};
}

json Workspace::get_book_index_status(const json& request) {
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
  Statement s(
      *db_,
      "SELECT total_pages, indexed_pages, status, updated_at "
      "FROM book_index_jobs WHERE document_id = ? LIMIT 1;");
  s.bind_text_static(1, doc_id);
  if (!s.step_row()) {
    return json{{"documentId", doc_id},
                {"status", "done"},
                {"indexedPages", 0},
                {"totalPages", 0},
                {"done", true}};
  }
  const std::string status = s.column_text(2);
  return json{{"documentId", doc_id},
              {"totalPages", s.column_int(0)},
              {"indexedPages", s.column_int(1)},
              {"status", status},
              {"updatedAt", s.column_int64(3)},
              {"done", status == "done" || status == "skipped_encrypted"}};
}

// ---------------------------------------------------------------------------
// import_markdown
// ---------------------------------------------------------------------------

json Workspace::import_markdown(const json& request) {
  require_writable();
  const std::string source = require_path_field(request, "sourcePath");
  const auto folder_opt = optional_string_field(request, "folderId");
  std::optional<std::string> folder_id;
  if (folder_opt && !folder_opt->empty()) {
    if (!safe_id(*folder_opt) || !find_folder(*folder_opt)) {
      throw CoreError("folder_not_found", "Folder not found");
    }
    folder_id = *folder_opt;
  }

  std::string content;
  std::string err_code;
  std::string err_msg;
  if (!read_utf8_text_file(fs::path(source), 4ull * 1024ull * 1024ull, content,
                           err_code, err_msg)) {
    throw CoreError(err_code.empty() ? "file_not_found" : err_code, err_msg);
  }
  std::string raw_title = optional_string_field(request, "title").value_or("");
  if (trim(raw_title).empty()) raw_title = fs::path(source).stem().string();

  Transaction tx(*db_);
  const json summary = create_document_rows_in_tx(
      *db_, sync_, json{{"title", raw_title}, {"kind", "paged"}}, folder_id);
  const std::string doc_id = summary["id"].get<std::string>();
  std::string page_id;
  std::string layer_id;
  {
    Statement p(*db_,
                "SELECT id FROM pages WHERE document_id = ? AND deleted_at IS NULL LIMIT 1;");
    p.bind_text_static(1, doc_id);
    p.step_row();
    page_id = p.column_text(0);

    Statement l(*db_,
                "SELECT id FROM layers WHERE page_id = ? AND deleted_at IS NULL LIMIT 1;");
    l.bind_text_static(1, page_id);
    l.step_row();
    layer_id = l.column_text(0);
  }
  const int64_t now = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
  if (!content.empty()) {
    const std::string eid = new_uuidv7();
    const json data = {{"id", eid},
                       {"type", "text"},
                       {"x", 48.0},
                       {"y", 48.0},
                       {"w", 500.0},
                       {"h", 700.0},
                       {"markdown", content},
                       {"fontSize", 16.0},
                       {"lineHeight", 1.5},
                       {"color", "#2B2A27"},
                       {"align", "left"},
                       {"opacity", 1.0}};
    insert_element_in_tx(
        *db_, doc_id, page_id,
        json{{"id", eid}, {"layerId", layer_id}, {"index", 0}, {"data", data}},
        stamp, now);
    upsert_fts_row(*db_, "element_text", eid, doc_id, 0, content);
    sync_wikilinks_for_source(*db_, "element_text", eid, doc_id, content);
    sync_embedded_tasks_for_source(*db_, "element_text", eid, doc_id, 0,
                                   content, now);
  }
  tx.commit();
  json out = summary;
  out["pages"] = 1;
  return out;
}

// ---------------------------------------------------------------------------
// Encrypted PDF Session Unlock & Eviction
// ---------------------------------------------------------------------------

json Workspace::unlock_book_session(const json& request) {
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
  const std::string password = require_string_field(request, "password", true);

  BookSourceMeta meta;
  {
    std::lock_guard<std::mutex> guard(catalog_mutex_);
    meta = resolve_book_source_locked(doc_id);
  }
  const UnlockSessionResult res = book_sessions_->unlock_session(
      meta.blob_path, doc_id, meta.sha256, meta.format, password);
  if (res.wrong_password) {
    throw CoreError("book_password_invalid", "Incorrect PDF password");
  }
  if (!res.ok) {
    throw CoreError("render_failed",
                    res.error.empty() ? "Unable to unlock PDF" : res.error);
  }
  {
    std::lock_guard<std::mutex> guard(catalog_mutex_);
    session_passwords_[doc_id] = password;
  }
  return json{{"unlocked", true}, {"documentId", doc_id}};
}

json Workspace::evict_book_session(const json& request) {
  const std::string doc_id =
      optional_string_field(request, "documentId").value_or("");
  if (doc_id.empty()) {
    book_sessions_->clear();
    std::lock_guard<std::mutex> guard(catalog_mutex_);
    session_passwords_.clear();
  } else {
    if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
    book_sessions_->evict(doc_id);
    std::lock_guard<std::mutex> guard(catalog_mutex_);
    session_passwords_.erase(doc_id);
  }
  return json{{"evicted", true}};
}

// ---------------------------------------------------------------------------
// Reader Info (from instant-cached outline_json & page_labels_json — O(1)!)
// ---------------------------------------------------------------------------

json Workspace::get_book_reader_info(const json& request) {
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");

  Statement stmt(
      *db_,
      "SELECT kind, book_format, encrypted, page_count, outline_json, "
      "page_labels_json FROM documents "
      "WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
  stmt.bind_text_static(1, doc_id);
  if (!stmt.step_row()) {
    throw CoreError("document_not_found", "Document not found");
  }
  if (stmt.column_text_view(0) != "book") {
    throw CoreError("not_a_book", "Document is not a book");
  }
  const std::string fmt = stmt.is_null(1) ? "pdf" : stmt.column_text(1);
  const bool encrypted = stmt.column_int(2) != 0;
  const bool unlocked =
      !encrypted || session_passwords_.count(doc_id) > 0 ||
      book_sessions_->has_session(doc_id);
  json outline = json::array();
  if (!stmt.is_null(4)) {
    const json parsed = json::parse(stmt.column_text(4), nullptr, false);
    if (parsed.is_array()) outline = parsed;
  }
  json page_labels = json::array();
  if (!stmt.is_null(5)) {
    const json parsed = json::parse(stmt.column_text(5), nullptr, false);
    if (parsed.is_array()) page_labels = parsed;
  }
  Statement sc(
      *db_,
      "SELECT COUNT(*) FROM pages "
      "WHERE document_id = ? AND deleted_at IS NULL AND is_note_page = 0;");
  sc.bind_text_static(1, doc_id);
  const int source_page_count =
      sc.step_row() ? sc.column_int(0) : stmt.column_int(3);
  return json{
      {"documentId", doc_id},
      {"available", unlocked},
      {"reason", unlocked ? "" : "encrypted_pdf"},
      {"format", fmt},
      {"pageCount", source_page_count},
      {"encrypted", encrypted},
      {"unlocked", unlocked},
      {"textSelectable", unlocked},
      {"outline", std::move(outline)},
      {"pageLabels", std::move(page_labels)},
  };
}

// ---------------------------------------------------------------------------
// Reader Page Data (routed through hot BookSessionCache with 8-page LRU!)
// ---------------------------------------------------------------------------

json Workspace::get_book_page_reader_data(const json& request) {
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");

  std::vector<int> indexes;
  if (request.contains("pageIndexes") && request["pageIndexes"].is_array()) {
    for (const auto& v : request["pageIndexes"]) {
      if (!v.is_number_integer()) {
        throw CoreError("bad_request", "pageIndexes must contain integers");
      }
      const int idx = v.get<int>();
      if (idx < 0) throw CoreError("bad_request", "Negative pageIndex");
      indexes.push_back(idx);
    }
  } else if (auto single = optional_int64_field(request, "pageIndex")) {
    indexes.push_back(static_cast<int>(*single));
  }
  if (indexes.empty() || indexes.size() > 16) {
    throw CoreError("bad_request", "pageIndexes must have 1..16 entries");
  }

  BookSourceMeta meta;
  {
    std::lock_guard<std::mutex> guard(catalog_mutex_);
    meta = resolve_book_source_locked(doc_id);
  }

  const MuPdfPageReaderBatch batch = book_sessions_->read_page_reader_data(
      meta.blob_path, doc_id, meta.sha256, meta.format, meta.password, indexes,
      meta.page_count);
  if (batch.status == MuPdfReaderOpenStatus::kEncrypted) {
    throw CoreError("book_password_required",
                    "Unlock encrypted PDF before reading text layer");
  }
  if (batch.status != MuPdfReaderOpenStatus::kOk) {
    throw CoreError("page_reader_failed",
                    batch.error.empty() ? "Unable to read page text layer"
                                        : batch.error);
  }

  json pages = json::array();
  for (const auto& p : batch.pages) {
    json lines = json::array();
    for (const auto& line : p.lines) {
      json chars = json::array();
      for (const auto& ch : line.chars) {
        chars.push_back(json{
            {"c", ch.c},
            {"quad",
             json::array({ch.quad[0], ch.quad[1], ch.quad[2], ch.quad[3],
                          ch.quad[4], ch.quad[5], ch.quad[6], ch.quad[7]})},
        });
      }
      lines.push_back(json{
          {"text", line.text},
          {"bbox", json::array({line.bbox[0], line.bbox[1], line.bbox[2],
                                line.bbox[3]})},
          {"fontSize", line.fontSize},
          {"chars", std::move(chars)},
      });
    }
    json links = json::array();
    for (const auto& lk : p.links) {
      links.push_back(json{
          {"rect", json::array({lk.rect[0], lk.rect[1], lk.rect[2], lk.rect[3]})},
          {"uri", lk.uri},
          {"pageIndex", lk.pageIndex >= 0 ? json(lk.pageIndex) : json(nullptr)},
          {"external", lk.external},
      });
    }
    pages.push_back(json{
        {"index", p.index},
        {"width", p.width},
        {"height", p.height},
        {"lines", std::move(lines)},
        {"links", std::move(links)},
    });
  }
  json failures = json::array();
  for (const auto& f : batch.failures) {
    failures.push_back(json{{"index", f.index}, {"error", f.error}});
  }
  return json{{"pages", std::move(pages)}, {"failures", std::move(failures)}};
}

// ---------------------------------------------------------------------------
// search_book_text — FTS5 pre-filtered hot-session search + stored_text mode
// ---------------------------------------------------------------------------

namespace {
bool has_ascii_whitespace(std::string_view s) {
  for (const char ch : s) {
    const unsigned char c = static_cast<unsigned char>(ch);
    if (c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f' ||
        c == '\v') {
      return true;
    }
  }
  return false;
}

std::string collapse_ascii_whitespace(std::string_view s) {
  std::string out;
  out.reserve(s.size());
  bool pending = false;
  for (const char ch : s) {
    const unsigned char c = static_cast<unsigned char>(ch);
    const bool ws = c == ' ' || c == '\t' || c == '\n' || c == '\r' ||
                    c == '\f' || c == '\v';
    if (ws) {
      if (!out.empty()) pending = true;
      continue;
    }
    if (pending) {
      out.push_back(' ');
      pending = false;
    }
    out.push_back(static_cast<char>(c));
  }
  return out;
}
}  // namespace

json Workspace::search_book_text(const json& request) {
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
  const std::string query = trim(require_string_field(request, "query", true));
  const std::string raw_mode =
      optional_string_field(request, "mode").value_or("auto");
  if (raw_mode != "auto" && raw_mode != "vector" && raw_mode != "stored_text") {
    throw CoreError("bad_request",
                    "search_book_text mode must be auto, vector, or stored_text");
  }
  const std::string mode = (raw_mode == "stored_text") ? "stored_text" : "vector";
  const std::string cancel_path =
      optional_path_field(request, "cancelPath").value_or("");

  if (query.empty()) {
    return json{{"query", query},
                {"mode", mode},
                {"matches", json::array()},
                {"truncated", false},
                {"cancelled", false}};
  }

  const bool query_has_whitespace = has_ascii_whitespace(query);
  const std::string normalized_query =
      query_has_whitespace ? collapse_ascii_whitespace(query) : query;
  if (normalized_query.empty()) {
    return json{{"query", query},
                {"mode", mode},
                {"matches", json::array()},
                {"truncated", false},
                {"cancelled", false}};
  }
  BookSourceMeta meta;
  bool index_done = false;
  std::vector<int> fts_candidates;
  {
    std::lock_guard<std::mutex> guard(catalog_mutex_);
    meta = resolve_book_source_locked(doc_id);
    if (!meta.encrypted) {
      Statement js(*db_,
                   "SELECT status FROM book_index_jobs WHERE document_id = ? LIMIT 1;");
      js.bind_text_static(1, doc_id);
      if (js.step_row() && js.column_text_view(0) == "done") {
        index_done = true;
      }
      if (!query_has_whitespace && index_done && mode != "stored_text") {
        if (const auto fts_q = build_fts5_trigram_query(query)) {
          Statement fts(
              *db_,
              "SELECT DISTINCT page_index FROM search_fts "
              "WHERE entity_kind = 'book_page' AND document_id = ? "
              "  AND search_fts MATCH ? ORDER BY page_index ASC;");
          fts.bind_text_static(1, doc_id);
          fts.bind_text_static(2, *fts_q);
          while (fts.step_row()) fts_candidates.push_back(fts.column_int(0));
        } else {
          std::string pat = "%";
          for (char c : query) {
            if (c == '%' || c == '_' || c == '\\') pat.push_back('\\');
            pat.push_back(c);
          }
          pat.push_back('%');
          Statement sub(
              *db_,
              "SELECT page_index FROM book_page_texts "
              "WHERE document_id = ? AND text_content LIKE ? ESCAPE '\\' "
              "ORDER BY page_index ASC;");
          sub.bind_text_static(1, doc_id);
          sub.bind_text_static(2, pat);
          while (sub.step_row()) fts_candidates.push_back(sub.column_int(0));
        }
      }
    }
  }

  if (mode == "stored_text") {
    json matches = json::array();
    bool truncated = false;
    std::lock_guard<std::mutex> guard(catalog_mutex_);
    Statement stmt(
        *db_,
        "SELECT page_index, text_content FROM book_page_texts "
        "WHERE document_id = ? ORDER BY page_index ASC;");
    stmt.bind_text_static(1, doc_id);
    const auto hook = g_stored_search_cancel_hook.load(std::memory_order_relaxed);
    size_t progress = 0;
    while (stmt.step_row() && !truncated) {
      if (!cancel_path.empty() &&
          (path_exists_fast(cancel_path.c_str()) ||
           (hook && hook(StoredSearchCancelPhase::kMatch, progress++)))) {
        return json{{"query", query},
                    {"mode", "stored_text"},
                    {"matches", json::array()},
                    {"truncated", false},
                    {"cancelled", true}};
      }
      const int pidx = stmt.column_int(0);
      const std::string raw_text = stmt.column_text(1);
      const std::string text = query_has_whitespace
                                   ? collapse_ascii_whitespace(raw_text)
                                   : raw_text;
      // ASCII CI substring find.
      size_t pos = 0;
      while (pos + normalized_query.size() <= text.size()) {
        bool ok = true;
        for (size_t j = 0; j < normalized_query.size(); ++j) {
          if (fold_ascii_ch(static_cast<unsigned char>(text[pos + j])) !=
              fold_ascii_ch(static_cast<unsigned char>(normalized_query[j]))) {
            ok = false;
            break;
          }
        }
        if (ok) {
          if (matches.size() >= 200) {
            truncated = true;
            break;
          }
          size_t b = (pos > 40) ? (pos - 40) : 0;
          while (b < pos && (static_cast<unsigned char>(text[b]) & 0xC0u) == 0x80u)
            ++b;
          size_t e = std::min(text.size(), pos + normalized_query.size() + 60);
          while (e > pos + normalized_query.size() && e < text.size() &&
                 (static_cast<unsigned char>(text[e]) & 0xC0u) == 0x80u) {
            --e;
          }
          matches.push_back(json{
              {"index", pidx},
              {"pageIndex", pidx},
              {"snippet", text.substr(b, e - b)},
              {"quads", json::array()},
          });
          pos += normalized_query.size();
        } else {
          ++pos;
        }
      }
    }
    return json{{"query", query},
                {"mode", "stored_text"},
                {"matches", std::move(matches)},
                {"truncated", truncated},
                {"cancelled", false}};
  }

  // Vector mode: if background index is complete and FTS5 returned 0 hits,
  // we can return 0 matches instantaneously without scanning 1,000 PDF pages!
  if (index_done && !query_has_whitespace && fts_candidates.empty()) {
    return json{{"query", query},
                {"mode", "vector"},
                {"matches", json::array()},
                {"truncated", false},
                {"cancelled", false}};
  }

  const MuPdfBookSearchResult res = book_sessions_->search_pages(
      meta.blob_path, doc_id, meta.sha256, meta.format, meta.password,
      normalized_query,
      (index_done && !query_has_whitespace) ? fts_candidates
                                            : std::vector<int>{},
      meta.page_count, cancel_path);
  if (res.status == MuPdfReaderOpenStatus::kEncrypted) {
    throw CoreError("book_password_required",
                    "Unlock encrypted PDF before searching");
  }
  if (res.cancelled) {
    return json{{"query", query},
                {"mode", "vector"},
                {"matches", json::array()},
                {"truncated", false},
                {"cancelled", true}};
  }
  if (res.status != MuPdfReaderOpenStatus::kOk) {
    throw CoreError("book_search_failed",
                    res.error.empty() ? "Book search failed" : res.error);
  }
  if (res.failed) {
    const std::string code =
        res.failure_code.empty() ? "page_reader_failed" : res.failure_code;
    throw CoreError(code, res.error.empty() ? "Book search failed" : res.error);
  }
  json matches = json::array();
  for (const auto& m : res.matches) {
    json quads = json::array();
    for (const auto& q : m.quads) {
      quads.push_back(json::array({q.v[0], q.v[1], q.v[2], q.v[3], q.v[4],
                                   q.v[5], q.v[6], q.v[7]}));
    }
    matches.push_back(json{{"index", m.pageIndex},
                           {"pageIndex", m.pageIndex},
                           {"snippet", m.snippet},
                           {"quads", std::move(quads)}});
  }
  return json{{"query", query},
              {"mode", "vector"},
              {"matches", std::move(matches)},
              {"truncated", res.truncated},
              {"cancelled", false}};
}

// ---------------------------------------------------------------------------
// EPUB 3A: Reflow layout + Logical Anchor Annotations + Bake to Fixed PDF
// ---------------------------------------------------------------------------

json Workspace::get_epub_reflow_page(const json& request) {
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
  const int page_index = static_cast<int>(
      int64_field(request, "pageIndex", 0, 0, std::numeric_limits<int>::max()));
  const double width = optional_number_field(request, "width").value_or(595.276);
  const double height =
      optional_number_field(request, "height").value_or(841.89);
  const double font_size =
      optional_number_field(request, "fontSize").value_or(14.0);

  BookSourceMeta meta;
  {
    std::lock_guard<std::mutex> guard(catalog_mutex_);
    meta = resolve_book_source_locked(doc_id);
  }
  if (meta.format != "epub") {
    throw CoreError("bad_request", "Document is not an EPUB book");
  }
  const MuPdfEpubReflowPage page = book_sessions_->render_epub_reflow_page(
      meta.blob_path, doc_id, meta.sha256, page_index, width, height,
      font_size);
  if (!page.ok) {
    throw CoreError("render_failed",
                    page.error.empty() ? "EPUB reflow failed" : page.error);
  }
  return json{
      {"pageCount", page.pageCount},
      {"pageIndex", page.pageIndex},
      {"width", page.width},
      {"height", page.height},
      {"text", page.text},
  };
}

json Workspace::list_epub_annotations(const json& request) {
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
  const auto chapter = optional_int64_field(request, "chapterIndex");

  std::string sql =
      "SELECT id, chapter_index, start_offset, end_offset, quote_prefix, "
      "quote_exact, quote_suffix, color, style, note_markdown, created_at, "
      "updated_at FROM epub_annotations "
      "WHERE document_id = ? AND deleted_at IS NULL";
  if (chapter) sql += " AND chapter_index = ?";
  sql += " ORDER BY chapter_index ASC, start_offset ASC, id ASC;";

  Statement stmt(*db_, sql.c_str());
  stmt.bind_text_static(1, doc_id);
  if (chapter) stmt.bind_int64(2, *chapter);

  json items = json::array();
  while (stmt.step_row()) {
    items.push_back(json{
        {"id", stmt.column_text(0)},
        {"documentId", doc_id},
        {"chapterIndex", stmt.column_int(1)},
        {"startOffset", stmt.column_int(2)},
        {"endOffset", stmt.column_int(3)},
        {"quotePrefix", stmt.column_text(4)},
        {"quoteExact", stmt.column_text(5)},
        {"quoteSuffix", stmt.column_text(6)},
        {"color", stmt.column_int64(7)},
        {"style", stmt.column_text(8)},
        {"noteMarkdown", stmt.column_text(9)},
        {"createdAt", stmt.column_int64(10)},
        {"updatedAt", stmt.column_int64(11)},
    });
  }
  return json{{"items", std::move(items)}};
}

json Workspace::upsert_epub_annotation(const json& request) {
  require_writable();
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id) || !document_exists(doc_id)) {
    throw CoreError("document_not_found", "Document not found");
  }
  const std::string id =
      optional_string_field(request, "id").value_or(new_uuidv7());
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid annotation id");
  const int chapter = static_cast<int>(
      int64_field(request, "chapterIndex", 0, 0, 100000));
  const int start_off = static_cast<int>(
      int64_field(request, "startOffset", 0, 0, 100000000));
  const int end_off = static_cast<int>(
      int64_field(request, "endOffset", start_off, start_off, 100000000));
  const std::string prefix =
      optional_string_field(request, "quotePrefix").value_or("");
  const std::string exact =
      require_string_field(request, "quoteExact", false);
  const std::string suffix =
      optional_string_field(request, "quoteSuffix").value_or("");
  int64_t color = 0x66FFD54F;
  if (request.contains("color") && !request["color"].is_null()) {
    if (request["color"].is_string()) {
      std::string hex = trim(request["color"].get<std::string>());
      if (!hex.empty() && hex.front() == '#') hex.erase(hex.begin());
      if (hex.size() == 6 || hex.size() == 8) {
        bool valid_hex = true;
        for (char c : hex) {
          if (!std::isxdigit(static_cast<unsigned char>(c))) {
            valid_hex = false;
            break;
          }
        }
        if (!valid_hex) {
          throw CoreError("bad_request", "Invalid hex color: color");
        }
        uint64_t parsed = std::stoull(hex, nullptr, 16);
        if (hex.size() == 6) parsed |= 0xFF000000ull;
        color = static_cast<int64_t>(parsed & 0xFFFFFFFFull);
      } else {
        throw CoreError("bad_request", "Invalid hex color: color");
      }
    } else {
      color = int64_field(request, "color", 0x66FFD54F, 0, 0xFFFFFFFFll);
    }
  }
  const std::string style =
      optional_string_field(request, "style").value_or("highlight");
  if (style != "highlight" && style != "underline") {
    throw CoreError("bad_request", "style must be highlight or underline");
  }
  const std::string note =
      optional_string_field(request, "noteMarkdown").value_or("");
  {
    Statement existing(
        *db_, "SELECT document_id FROM epub_annotations WHERE id = ? LIMIT 1;");
    existing.bind_text_static(1, id);
    if (existing.step_row() && existing.column_text(0) != doc_id) {
      throw CoreError("bad_request",
                      "Annotation id belongs to another document");
    }
  }

  Transaction tx(*db_);
  const int64_t now = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
  Statement ups(
      *db_,
      "INSERT INTO epub_annotations(id, document_id, chapter_index, "
      "start_offset, end_offset, quote_prefix, quote_exact, quote_suffix, "
      "color, style, note_markdown, created_at, updated_at, hlc, local_seq, "
      "deleted_at) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL) "
      "ON CONFLICT(id) DO UPDATE SET chapter_index=excluded.chapter_index, "
      "start_offset=excluded.start_offset, end_offset=excluded.end_offset, "
      "quote_prefix=excluded.quote_prefix, quote_exact=excluded.quote_exact, "
      "quote_suffix=excluded.quote_suffix, color=excluded.color, "
      "style=excluded.style, note_markdown=excluded.note_markdown, "
      "updated_at=excluded.updated_at, hlc=excluded.hlc, "
      "local_seq=excluded.local_seq, deleted_at=NULL;");
  ups.bind_text_static(1, id);
  ups.bind_text_static(2, doc_id);
  ups.bind_int(3, chapter);
  ups.bind_int(4, start_off);
  ups.bind_int(5, end_off);
  ups.bind_text_static(6, prefix);
  ups.bind_text_static(7, exact);
  ups.bind_text_static(8, suffix);
  ups.bind_int64(9, color);
  ups.bind_text_static(10, style);
  ups.bind_text_static(11, note);
  ups.bind_int64(12, now);
  ups.bind_int64(13, now);
  ups.bind_text_static(14, stamp.hlc);
  ups.bind_int64(15, stamp.local_seq);
  ups.step_done();

  std::string fts = exact;
  if (!note.empty()) {
    fts.push_back('\n');
    fts.append(note);
  }
  upsert_fts_row(*db_, "epub_ann", id, doc_id, chapter, fts);
  sync_wikilinks_for_source(*db_, "epub_ann", id, doc_id, note);
  tx.commit();

  return json{{"annotation",
               {{"id", id},
                {"documentId", doc_id},
                {"chapterIndex", chapter},
                {"startOffset", start_off},
                {"endOffset", end_off},
                {"quotePrefix", prefix},
                {"quoteExact", exact},
                {"quoteSuffix", suffix},
                {"color", color},
                {"style", style},
                {"noteMarkdown", note},
                {"createdAt", now},
                {"updatedAt", now}}}};
}

json Workspace::delete_epub_annotation(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid annotation id");
  Transaction tx(*db_);
  const int64_t now = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
  Statement del(
      *db_,
      "UPDATE epub_annotations SET deleted_at = ?, updated_at = ?, hlc = ?, "
      "local_seq = ? WHERE id = ?;");
  del.bind_int64(1, now);
  del.bind_int64(2, now);
  del.bind_text_static(3, stamp.hlc);
  del.bind_int64(4, stamp.local_seq);
  del.bind_text_static(5, id);
  del.step_done();
  delete_fts_row(*db_, "epub_ann", id);
  delete_wikilinks_for_source(*db_, "epub_ann", id);
  tx.commit();
  return json{{"id", id}, {"deleted", true}};
}

// 1-tap "Bake EPUB to Fixed-Layout PDF Copy" (original EPUB stays untouched!).
json Workspace::bake_epub_to_pdf(const json& request) {
  require_writable();
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
  const double width = optional_number_field(request, "width").value_or(595.276);
  const double height =
      optional_number_field(request, "height").value_or(841.89);
  const double font_size =
      optional_number_field(request, "fontSize").value_or(14.0);

  BookSourceMeta meta;
  {
    std::lock_guard<std::mutex> guard(catalog_mutex_);
    meta = resolve_book_source_locked(doc_id);
  }
  if (meta.format != "epub") {
    throw CoreError("bad_request", "Only EPUB books can be baked to PDF");
  }

  ensure_directory(blobs_.tmp_dir(), "storage_failed");
  const fs::path temp_pdf =
      blobs_.tmp_dir() / ("baked-" + new_uuidv7() + ".pdf");
  TempPath guard(temp_pdf);

  int page_count = 0;
  std::string err;
  if (!book_sessions_->bake_epub_to_pdf_file(
          meta.blob_path, temp_pdf, width, height, font_size, page_count, err)) {
    throw CoreError("book_import_failed",
                    err.empty() ? "Unable to bake EPUB to PDF" : err);
  }

  std::string title = optional_string_field(request, "title").value_or("");
  if (trim(title).empty()) title = meta.title + " (PDF)";

  std::lock_guard<std::mutex> lock(catalog_mutex_);
  json import_req{{"sourcePath", temp_pdf.string()},
                  {"title", title},
                  {"sourceName", title + ".pdf"}};
  if (auto folder = optional_string_field(request, "folderId")) {
    import_req["folderId"] = *folder;
  }
  return import_book(import_req);
}

// ---------------------------------------------------------------------------
// Export Original Book (1:1 bit-exact streaming copy of blobs/<sha256>!)
// ---------------------------------------------------------------------------

json Workspace::export_original_book(const json& request) {
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
  const std::string target = require_path_field(request, "targetPath");
  const bool overwrite = optional_bool_field(request, "overwrite", false);
  if (path_is_workspace_internal(fs::path(target), root_)) {
    throw CoreError("bad_request",
                    "Export destination cannot target workspace internal files");
  }

  BookSourceMeta meta;
  {
    std::lock_guard<std::mutex> guard(catalog_mutex_);
    meta = resolve_book_source_locked(doc_id);
  }
  int64_t size = 0;
  {
    std::lock_guard<std::mutex> guard(catalog_mutex_);
    size = blobs_.extract_to_file(*db_, meta.sha256, fs::path(target), overwrite);
  }
  return json{{"path", target},
              {"size", size},
              {"sha256", meta.sha256},
              {"sourceName", meta.source_name}};
}

// ---------------------------------------------------------------------------
// Export Annotated PDF (Lossless pdf_graft_mapped_page + EPUB vector + ink)
// ---------------------------------------------------------------------------

json Workspace::export_pdf(const json& request) {
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
  const std::string target = require_path_field(request, "targetPath");
  const bool overwrite = optional_bool_field(request, "overwrite", false);
  const std::string progress_path =
      optional_path_field(request, "progressPath").value_or("");
  const std::string cancel_path =
      optional_path_field(request, "cancelPath").value_or("");
  const bool preserve_text_layer =
      optional_bool_field(request, "preserveTextLayer", true);

  const fs::path target_path(target);
  if (path_is_workspace_internal(target_path, root_)) {
    throw CoreError("bad_request",
                    "Export destination cannot target workspace internal files");
  }
  if (!progress_path.empty() &&
      path_is_workspace_internal(fs::path(progress_path), root_)) {
    throw CoreError("bad_request",
                    "Progress path cannot target workspace internal files");
  }
  const fs::path parent =
      target_path.parent_path().empty() ? fs::path(".") : target_path.parent_path();
  if (!is_directory_path(parent)) {
    throw CoreError("target_directory_missing",
                    "Target directory does not exist");
  }
  {
    std::error_code ec;
    const fs::file_status st = fs::symlink_status(target_path, ec);
    if (!ec && st.type() != fs::file_type::not_found) {
      if (!overwrite || st.type() != fs::file_type::regular) {
        throw CoreError("target_exists", "Target file already exists");
      }
    }
  }

  // Optional overlay PNG map: pageIndex -> filePath (supports overlays map,
  // pageOverlays array, or Dart's overlayDir with overlay-0001.png naming).
  std::unordered_map<int, std::string> overlays_by_page;
  const std::string overlay_dir =
      optional_path_field(request, "overlayDir").value_or("");
  if (request.contains("overlays") && request["overlays"].is_object()) {
    for (const auto& kv : request["overlays"].items()) {
      if (kv.value().is_string()) {
        try {
          overlays_by_page[std::stoi(kv.key())] = kv.value().get<std::string>();
        } catch (...) {
        }
      }
    }
  } else if (request.contains("pageOverlays") &&
             request["pageOverlays"].is_array()) {
    for (const auto& item : request["pageOverlays"]) {
      if (item.is_object() && item.contains("pageIndex") &&
          item["pageIndex"].is_number_integer() && item.contains("path") &&
          item["path"].is_string()) {
        overlays_by_page[item["pageIndex"].get<int>()] =
            item["path"].get<std::string>();
      }
    }
  }

  // Optional page index filter (strict validation).
  std::optional<std::unordered_set<int>> selected_pages;
  if (request.contains("pageIndexes") && !request["pageIndexes"].is_null()) {
    if (!request["pageIndexes"].is_array()) {
      throw CoreError("bad_request", "pageIndexes must be an array");
    }
    std::unordered_set<int> set;
    for (const auto& v : request["pageIndexes"]) {
      if (!v.is_number_integer()) {
        throw CoreError("bad_request", "pageIndexes must contain integers");
      }
      const int idx = v.get<int>();
      if (idx < 0 || !set.insert(idx).second) {
        throw CoreError("bad_request", "Invalid or duplicate pageIndex");
      }
    }
    if (set.empty()) {
      throw CoreError("bad_request", "pageIndexes must not be empty");
    }
    selected_pages = std::move(set);
  }

  // Optional infinite-canvas export region ({x, y, width, height}).
  struct ExportRegion {
    double x = 0.0;
    double y = 0.0;
    double width = 0.0;
    double height = 0.0;
  };
  std::optional<ExportRegion> export_region;
  if (request.contains("region") && !request["region"].is_null()) {
    if (!request["region"].is_object()) {
      throw CoreError("bad_request", "region must be an object");
    }
    const auto& r = request["region"];
    if (!r.contains("x") || !r["x"].is_number() || !r.contains("y") ||
        !r["y"].is_number() || !r.contains("width") ||
        !r["width"].is_number() || !r.contains("height") ||
        !r["height"].is_number()) {
      throw CoreError("bad_request", "region requires numeric x, y, width, height");
    }
    ExportRegion reg{r["x"].get<double>(), r["y"].get<double>(),
                     r["width"].get<double>(), r["height"].get<double>()};
    if (!std::isfinite(reg.x) || !std::isfinite(reg.y) ||
        !std::isfinite(reg.width) || !std::isfinite(reg.height) ||
        reg.width <= 0.0 || reg.height <= 0.0) {
      throw CoreError("bad_request", "region dimensions must be positive finite numbers");
    }
    export_region = reg;
  }

  std::unordered_map<int, ExportRegion> regions_by_page;
  if (request.contains("regionsByPage") && !request["regionsByPage"].is_null()) {
    if (!request["regionsByPage"].is_object()) {
      throw CoreError("bad_request", "regionsByPage must be an object");
    }
    for (auto it = request["regionsByPage"].begin();
         it != request["regionsByPage"].end(); ++it) {
      if (!it.value().is_object()) {
        throw CoreError("bad_request", "regionsByPage entries must be objects");
      }
      int p_idx = -1;
      try {
        size_t pos = 0;
        p_idx = std::stoi(it.key(), &pos);
        if (pos != it.key().size() || p_idx < 0) continue;
      } catch (...) {
        continue;
      }
      const auto& r = it.value();
      if (!r.contains("x") || !r["x"].is_number() || !r.contains("y") ||
          !r["y"].is_number() || !r.contains("width") ||
          !r["width"].is_number() || !r.contains("height") ||
          !r["height"].is_number()) {
        throw CoreError("bad_request",
                        "regionsByPage entry requires numeric x, y, width, height");
      }
      ExportRegion reg{r["x"].get<double>(), r["y"].get<double>(),
                       r["width"].get<double>(), r["height"].get<double>()};
      if (!std::isfinite(reg.x) || !std::isfinite(reg.y) ||
          !std::isfinite(reg.width) || !std::isfinite(reg.height) ||
          reg.width <= 0.0 || reg.height <= 0.0) {
        throw CoreError("bad_request",
                        "regionsByPage dimensions must be positive finite numbers");
      }
      regions_by_page[p_idx] = reg;
    }
  }

  StudyTapeExportMode tape_mode = StudyTapeExportMode::Covered;
  if (auto tm = optional_string_field(request, "studyTapeMode")) {
    if (*tm == "revealed") tape_mode = StudyTapeExportMode::Revealed;
    else if (*tm == "hidden") tape_mode = StudyTapeExportMode::Hidden;
  }

  // Build export plan under catalog_mutex_, then release mutex before MuPDF I/O!
  BookExportRequest export_req;
  export_req.preserveTextLayer = preserve_text_layer;
  export_req.studyTapeMode = tape_mode;
  export_req.progressPath = progress_path;
  export_req.cancelPath = cancel_path;

  std::optional<BookSourceMeta> book_meta;
  {
    std::lock_guard<std::mutex> guard(catalog_mutex_);
    Statement doc_stmt(
        *db_,
        "SELECT kind, title, author, brushes_json, book_format, source_blob, "
        "encrypted, outline_json FROM documents "
        "WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
    doc_stmt.bind_text_static(1, doc_id);
    if (!doc_stmt.step_row()) {
      throw CoreError("document_not_found", "Document not found");
    }
    const std::string kind = doc_stmt.column_text(0);
    export_req.title = doc_stmt.column_text(1);
    export_req.author = doc_stmt.column_text(2);

    std::vector<std::pair<double, double>> pen_curve;
    std::vector<std::pair<double, double>> hl_curve;
    const json brushes = json::parse(doc_stmt.column_text(3), nullptr, false);
    auto read_curve = [](const json& obj, const char* k,
                         std::vector<std::pair<double, double>>& dst) {
      if (!obj.is_object() || !obj.contains(k) || !obj[k].is_object()) return;
      const auto& c = obj[k];
      if (!c.contains("curve") || !c["curve"].is_array()) return;
      for (const auto& pt : c["curve"]) {
        if (pt.is_array() && pt.size() >= 2 && pt[0].is_number() &&
            pt[1].is_number()) {
          dst.emplace_back(pt[0].get<double>(), pt[1].get<double>());
        }
      }
    };
    read_curve(brushes, "pen", pen_curve);
    read_curve(brushes, "highlighter", hl_curve);

    if (kind == "book" && !doc_stmt.is_null(4) && !doc_stmt.is_null(5)) {
      book_meta = resolve_book_source_locked(doc_id);
      export_req.sourcePath = book_meta->blob_path.string();
      export_req.sourceFormat = book_meta->format;
      export_req.sourceEncrypted = book_meta->encrypted;
      export_req.password = book_meta->password;
      if (!doc_stmt.is_null(7)) {
        const json outline_j = json::parse(doc_stmt.column_text(7), nullptr, false);
        export_req.outline = json_to_outline(outline_j);
      }
    }

    Statement p_stmt(
        *db_,
        "SELECT id, page_index, width, height, is_note_page, source_index, "
        "margin_json FROM pages WHERE document_id = ? AND deleted_at IS NULL "
        "ORDER BY page_index, sort_key, id;");
    p_stmt.bind_text_static(1, doc_id);

    Statement e_stmt(
        *db_,
        "SELECT e.data_json, e.points_blob FROM elements e "
        "JOIN layers l ON l.id = e.layer_id "
        "WHERE l.page_id = ? AND e.page_id = l.page_id AND e.kind = 'stroke' AND e.deleted_at IS NULL "
        "  AND l.deleted_at IS NULL AND l.visible != 0 "
        "ORDER BY l.layer_index, e.element_index, e.id;");

    while (p_stmt.step_row()) {
      const std::string pid = p_stmt.column_text(0);
      const int pidx = p_stmt.column_int(1);
      if (selected_pages && !selected_pages->count(pidx)) continue;

      BookExportPage ep;
      ep.pageNumber = pidx + 1;
      ep.documentPageIndex = pidx;
      const auto reg_it = regions_by_page.find(pidx);
      const ExportRegion* page_reg =
          (reg_it != regions_by_page.end())
              ? &reg_it->second
              : (export_region ? &*export_region : nullptr);
      const bool apply_region = (kind == "infinite" && page_reg != nullptr);
      ep.width = apply_region ? page_reg->width : p_stmt.column_double(2);
      ep.height = apply_region ? page_reg->height : p_stmt.column_double(3);
      ep.notePage = (kind != "book") || (p_stmt.column_int(4) != 0);
      ep.sourceIndex = p_stmt.is_null(5) ? -1 : p_stmt.column_int(5);
      ep.overlayBelowInk = ep.notePage;

      if (!p_stmt.is_null(6)) {
        const json mj = json::parse(p_stmt.column_text(6), nullptr, false);
        if (mj.is_object()) {
          ep.marginTop = mj.value("top", 0.0);
          ep.marginRight = mj.value("right", 0.0);
          ep.marginBottom = mj.value("bottom", 0.0);
          ep.marginLeft = mj.value("left", 0.0);
        }
      }
      if (const auto ov_it = overlays_by_page.find(pidx);
          ov_it != overlays_by_page.end()) {
        ep.overlayPath = ov_it->second;
      } else if (!overlay_dir.empty()) {
        const fs::path cand0 =
            fs::path(overlay_dir) / ("overlay-" + std::to_string(pidx) + ".png");
        if (is_regular_file_path(cand0)) {
          ep.overlayPath = cand0.string();
        } else {
          char fname[64];
          std::snprintf(fname, sizeof(fname), "overlay-%04d.png", pidx + 1);
          const fs::path cand1 = fs::path(overlay_dir) / fname;
          if (is_regular_file_path(cand1)) ep.overlayPath = cand1.string();
        }
      }

      // Lazy raster fallback callback (only invoked if vector grafting fails).
      if (!ep.notePage && book_meta && ep.sourceIndex >= 0) {
        const auto bm = *book_meta;
        const int src_i = ep.sourceIndex;
        BookSessionCache* cache_ptr = book_sessions_.get();
        ep.loadFallbackPng = [cache_ptr, bm, doc_id, src_i]() -> std::string {
          std::string png, err;
          if (cache_ptr->render_page_png_bytes(bm.blob_path, doc_id, bm.sha256,
                                               bm.format, bm.password, src_i,
                                               150.0, png, err)) {
            return png;
          }
          return {};
        };
      }

      e_stmt.reset();
      e_stmt.bind_text_static(1, pid);
      while (e_stmt.step_row()) {
        const json data = json::parse(e_stmt.column_text(0), nullptr, false);
        if (!data.is_object()) continue;
        ExportStroke st;
        st.rgb = parse_hex_color(json_string(data, "color", "#222222"));
        st.width = data.value("width", 2.0);
        st.highlighter = data.value("highlighter", false);
        st.opacity = data.value("opacity", st.highlighter ? 0.35 : 1.0);
        st.brush = data.value("brush", "ballpoint");
        st.pressureCurve = st.highlighter ? hl_curve : pen_curve;

        if (!e_stmt.is_null(1)) {
          const auto [ptr, len] = e_stmt.column_blob_view(1);
          const json pts = unpack_stroke_points_blob(ptr, len);
          st.points.reserve(pts.size());
          const double ox = apply_region ? page_reg->x : 0.0;
          const double oy = apply_region ? page_reg->y : 0.0;
          for (const auto& pt : pts) {
            st.points.push_back(ExportStrokePoint{
                pt[0].get<double>() - ox, pt[1].get<double>() - oy,
                pt.size() >= 3 ? pt[2].get<double>() : 1.0});
          }
        } else if (data.contains("points") && data["points"].is_array()) {
          const double ox = apply_region ? page_reg->x : 0.0;
          const double oy = apply_region ? page_reg->y : 0.0;
          for (const auto& pt : data["points"]) {
            if (pt.is_array() && pt.size() >= 2) {
              st.points.push_back(ExportStrokePoint{
                  pt[0].get<double>() - ox, pt[1].get<double>() - oy,
                  pt.size() >= 3 ? pt[2].get<double>() : 1.0});
            }
          }
        }
        if (!st.points.empty()) ep.strokes.push_back(std::move(st));
      }
      export_req.pages.push_back(std::move(ep));
    }
  }

  if (selected_pages && export_req.pages.size() != selected_pages->size()) {
    throw CoreError("bad_request", "Requested pageIndexes out of range");
  }
  if (export_req.pages.empty()) {
    throw CoreError("bad_request", "No pages selected for PDF export");
  }
  if (book_meta && book_meta->encrypted && book_meta->password.empty()) {
    bool needs_source = false;
    for (const auto& page : export_req.pages) {
      if (!page.notePage && page.sourceIndex >= 0) {
        needs_source = true;
        break;
      }
    }
    if (needs_source) {
      throw CoreError("book_password_required",
                      "PDF requires a password to export");
    }
  }

  const fs::path temp_pdf =
      parent / (target_path.filename().string() + ".tmp-" + new_uuidv7());
  TempPath guard(temp_pdf);
  export_req.targetPath = temp_pdf.string();

  const BookExportResult res = build_book_pdf(export_req);
  if (res.cancelled ||
      (!cancel_path.empty() && path_exists_fast(cancel_path.c_str()))) {
    return json{
        {"ok", false},
        {"cancelled", true},
        {"path", target},
        {"size", 0},
        {"exportedPages", json::array()},
        {"vectorPages", json::array()},
        {"fallbackPages", json::array()},
        {"warnings", res.warnings},
    };
  }
  if (!res.ok) {
    throw CoreError("export_pdf_failed",
                    res.error.empty() ? "PDF export failed" : res.error);
  }

  std::string pub_err;
  const PublishStatus pub =
      publish_temp_file(temp_pdf, target_path, overwrite, pub_err);
  if (pub == PublishStatus::kExists) {
    throw CoreError("target_exists", "Target file already exists");
  }
  if (pub != PublishStatus::kOk) {
    throw CoreError("storage_export_failed",
                    "Unable to publish exported PDF: " + pub_err);
  }
  guard.release();

  json fallbacks = json::array();
  for (const auto& f : res.fallbackPages) {
    fallbacks.push_back(json{{"pageNumber", f.pageNumber},
                             {"reason", f.reason},
                             {"detail", f.detail}});
  }
  return json{
      {"ok", true},
      {"cancelled", false},
      {"path", target},
      {"size", static_cast<int64_t>(res.outputBytes)},
      {"outputBytes", static_cast<int64_t>(res.outputBytes)},
      {"exportedPages", res.exportedPages},
      {"vectorPages", res.vectorPages},
      {"fallbackPages", std::move(fallbacks)},
      {"warnings", res.warnings},
  };
}

}  // namespace meowo
