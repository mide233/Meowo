#include "workspace.h"

#include "common/error.h"
#include "common/platform_fs.h"
#include "common/sha256.h"
#include "common/sync_clock.h"
#include "document_store.h"
#include "markdown_export.h"
#include "memo_tags.h"
#include "package_io.h"
#include "vault_backup.h"

#include <algorithm>
#include <cctype>
#include <limits>
#include <set>
#include <system_error>
#include <unordered_set>

namespace fs = std::filesystem;

namespace meowo {

namespace {

bool valid_setting_key(const std::string& key) {
  if (key.empty() || key.size() > 96) return false;
  return std::all_of(key.begin(), key.end(), [](unsigned char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
           (c >= '0' && c <= '9') || c == '_' || c == '-' || c == '.';
  });
}

void validate_export_target(const fs::path& target, bool overwrite) {
  const fs::path parent =
      target.parent_path().empty() ? fs::path(".") : target.parent_path();
  if (!is_directory_path(parent)) {
    throw CoreError("target_directory_missing",
                    "Target directory does not exist");
  }
  std::error_code ec;
  const fs::file_status st = fs::symlink_status(target, ec);
  if (!ec && st.type() != fs::file_type::not_found) {
    if (!overwrite || st.type() != fs::file_type::regular) {
      throw CoreError("target_exists", "Target file already exists");
    }
  }
}

std::string escape_like(std::string_view q) {
  std::string out;
  out.reserve(q.size() + 8);
  out.push_back('%');
  for (char c : q) {
    if (c == '%' || c == '_' || c == '\\') out.push_back('\\');
    out.push_back(c);
  }
  out.push_back('%');
  return out;
}

// Snippet builder for search results (UTF-8 safe, ASCII case-insensitive).
struct CatalogSnippet {
  std::string before;
  std::string match;
  std::string after;
};

unsigned char fold_ascii(unsigned char c) {
  return (c >= 'A' && c <= 'Z') ? static_cast<unsigned char>(c + 32) : c;
}

bool find_substring_ci(std::string_view hay, std::string_view needle,
                       size_t& start_out, size_t& end_out) {
  if (needle.empty() || needle.size() > hay.size()) return false;
  for (size_t i = 0; i + needle.size() <= hay.size(); ++i) {
    bool ok = true;
    for (size_t j = 0; j < needle.size(); ++j) {
      if (fold_ascii(static_cast<unsigned char>(hay[i + j])) !=
          fold_ascii(static_cast<unsigned char>(needle[j]))) {
        ok = false;
        break;
      }
    }
    if (ok) {
      start_out = i;
      end_out = i + needle.size();
      return true;
    }
  }
  return false;
}

std::string collapse_spaces(std::string_view sv) {
  std::string out;
  out.reserve(sv.size());
  bool prev = false;
  for (unsigned char c : sv) {
    if (c <= 0x20u) {
      if (!prev) {
        out.push_back(' ');
        prev = true;
      }
    } else {
      out.push_back(static_cast<char>(c));
      prev = false;
    }
  }
  return out;
}

bool make_snippet(std::string_view text, std::string_view query,
                  CatalogSnippet& out) {
  size_t s = 0;
  size_t e = 0;
  if (!find_substring_ci(text, query, s, e)) return false;
  // Walk back up to 48 bytes to a UTF-8 lead byte.
  size_t b_start = (s > 48) ? (s - 48) : 0;
  while (b_start < s && (static_cast<unsigned char>(text[b_start]) & 0xC0u) == 0x80u) {
    ++b_start;
  }
  // Walk forward up to 64 bytes to a UTF-8 boundary.
  size_t a_end = std::min(text.size(), e + 64);
  while (a_end > e && a_end < text.size() &&
         (static_cast<unsigned char>(text[a_end]) & 0xC0u) == 0x80u) {
    --a_end;
  }
  std::string before_col = collapse_spaces(text.substr(b_start, s - b_start));
  size_t bl = 0;
  while (bl < before_col.size() && before_col[bl] == ' ') ++bl;
  out.before = before_col.substr(bl);
  if (b_start > 0 && !out.before.empty()) out.before = "..." + out.before;
  out.match = collapse_spaces(text.substr(s, e - s));
  std::string after_col = collapse_spaces(text.substr(e, a_end - e));
  size_t ar = after_col.size();
  while (ar > 0 && after_col[ar - 1] == ' ') --ar;
  out.after = after_col.substr(0, ar);
  if (a_end < text.size() && !out.after.empty()) out.after += "...";
  return !out.match.empty();
}

// Checks whether a setting key maps to a first-class vNext table
// (`reading.<docId>`, `bookmarks.<docId>`, `cover.<docId>`).
bool parse_scoped_setting_key(std::string_view key, std::string_view prefix,
                              std::string& doc_id_out) {
  if (key.size() <= prefix.size() || key.substr(0, prefix.size()) != prefix) {
    return false;
  }
  const std::string id(key.substr(prefix.size()));
  if (!safe_id(id)) return false;
  doc_id_out = id;
  return true;
}

}  // namespace

Workspace::Workspace(fs::path root, bool take_lock, bool force_read_only)
    : root_(std::move(root)),
      workspace_path_(root_ / "workspace.sqlite"),
      blobs_(root_),
      book_sessions_(std::make_unique<BookSessionCache>()) {
  if (root_.empty()) {
    throw CoreError("bad_request", "Library path is empty");
  }
  if (force_read_only) {
    read_only_ = true;
  }
  if (take_lock && !force_read_only) {
    if (!path_entry_exists(root_)) {
      ensure_directory(root_, "storage_open_failed");
    }
    acquire_lock();
  }

  const bool exists = path_entry_exists(workspace_path_);
  if (read_only_) {
    if (!exists) {
      throw CoreError("workspace_unavailable",
                      "Read-only library has no workspace.sqlite");
    }
    open_readonly_workspace_db();
  } else {
    if (!exists && !take_lock) {
      throw CoreError("workspace_unavailable",
                      "Worker cannot initialize a missing workspace");
    }
    open_or_create_workspace_db(!exists, take_lock);
  }

  sync_ = load_sync_meta(*db_, read_only_);
  if (!read_only_ && take_lock) {
    ensure_directory(blobs_.blobs_dir(), "storage_open_failed");
    blobs_.cleanup_tmp_dir();
  }
}

Workspace::~Workspace() {
  if (book_sessions_) book_sessions_->clear();
  db_.reset();
  lock_.unlock();
}

void Workspace::acquire_lock() {
  std::string err;
  const LockStatus st =
      lock_.try_lock_exclusive(root_ / ".meowo.lock", err);
  if (st == LockStatus::kLocked) {
    read_only_ = false;
    return;
  }
  if (st == LockStatus::kContended || st == LockStatus::kReadOnlyFs) {
    read_only_ = true;
    return;
  }
  throw CoreError("workspace_unavailable",
                  "Unable to acquire workspace lock: " + err);
}

Workspace::ProbeResult Workspace::probe_workspace_db(
    const fs::path& path) const {
  ProbeResult res;
  try {
    Database db = Database::open_readonly(path);
    const int64_t app_id = pragma_int(db, "application_id");
    const int64_t version = pragma_int(db, "user_version");
    if (app_id != kApplicationId) {
      res.status = ProbeStatus::kInvalidFormat;
      res.message = "Not a Meowo workspace database";
      return res;
    }
    if (version != kWorkspaceSchemaVNext && version != kWorkspaceSchemaV4) {
      res.status = ProbeStatus::kInvalidFormat;
      res.message = "Incompatible workspace schema version " +
                    std::to_string(version) + " (expected vNext " +
                    std::to_string(kWorkspaceSchemaVNext) + ")";
      return res;
    }
    const bool valid = (version == kWorkspaceSchemaVNext)
                           ? validate_workspace_vnext_schema(db)
                           : validate_workspace_v4_schema(db);
    if (!valid) {
      res.status = ProbeStatus::kInvalidFormat;
      res.message = "Workspace schema v" + std::to_string(version) +
                    " is incomplete";
      return res;
    }
    res.status = ProbeStatus::kValid;
  } catch (const CoreError& e) {
    res.status = ProbeStatus::kUnavailable;
    res.message = e.message();
  }
  return res;
}

void Workspace::open_readonly_workspace_db() {
  const bool has_wal =
      path_entry_exists(fs::path(workspace_path_.string() + "-wal")) ||
      path_entry_exists(fs::path(workspace_path_.string() + "-shm"));
  const bool has_journal =
      path_entry_exists(fs::path(workspace_path_.string() + "-journal"));
  std::unique_ptr<Database> candidate;
  try {
    candidate = std::make_unique<Database>(
        Database::open_readonly(workspace_path_));
  } catch (const CoreError& e) {
    const auto& msg = e.message();
    const bool busy_or_locked =
        msg.find("locked") != std::string::npos ||
        msg.find("busy") != std::string::npos;
    if (busy_or_locked || has_wal || has_journal) {
      throw CoreError("workspace_unavailable",
                      "Unable to open read-only workspace with active journal");
    }
    candidate = std::make_unique<Database>(
        Database::open_readonly_immutable(workspace_path_));
  }
  const int64_t app_id = pragma_int(*candidate, "application_id");
  const int64_t ver = pragma_int(*candidate, "user_version");
  const bool schema_ok =
      (ver == kWorkspaceSchemaVNext && validate_workspace_vnext_schema(*candidate)) ||
      (ver == kWorkspaceSchemaV4 && validate_workspace_v4_schema(*candidate));
  if (app_id != kApplicationId || !schema_ok) {
    throw CoreError("invalid_document_format",
                    "Workspace database is invalid or incompatible");
  }
  candidate->exec("PRAGMA query_only = ON;");
  candidate->exec("PRAGMA foreign_keys = ON;");
  db_ = std::move(candidate);
  read_only_ = true;
}

void Workspace::open_or_create_workspace_db(bool fresh, bool take_lock) {
  if (fresh) {
    ensure_directory(root_, "storage_open_failed");
    auto db = std::make_unique<Database>(
        workspace_path_, SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE);
    db->exec("PRAGMA foreign_keys = ON;");
    db->exec("PRAGMA journal_mode = WAL;");
    db->exec("PRAGMA synchronous = NORMAL;");
    db->exec("PRAGMA temp_store = MEMORY;");
    db->exec("PRAGMA cache_size = -16000;");
    db->exec("PRAGMA mmap_size = 67108864;");
    Transaction tx(*db);
    create_workspace_vnext_schema(*db);
    tx.commit();
    db_ = std::move(db);
    read_only_ = false;
    return;
  }

  // Worker handles (take_lock=false) fall back cleanly to strict read-only
  // when opening a workspace on a read-only filesystem or directory.
  try {
    auto db = std::make_unique<Database>(workspace_path_, SQLITE_OPEN_READWRITE);
    if (sqlite3_db_readonly(db->get(), "main") != 0) {
      if (!take_lock) {
        db.reset();
        open_readonly_workspace_db();
        return;
      }
      throw CoreError("workspace_read_only",
                      "Workspace database is read-only");
    }
    const int64_t app_id = pragma_int(*db, "application_id");
    const int64_t ver = pragma_int(*db, "user_version");
    if (app_id != kApplicationId) {
      throw CoreError("invalid_document_format",
                      "Workspace database is invalid or incompatible with vNext");
    }
    if (ver == kWorkspaceSchemaV4) {
      if (!validate_workspace_v4_schema(*db)) {
        throw CoreError("invalid_document_format",
                        "Workspace database v4 schema is incomplete");
      }
      if (take_lock) {
        db->exec("PRAGMA journal_mode = WAL;");
        db->exec("PRAGMA synchronous = NORMAL;");
        db->exec("PRAGMA temp_store = MEMORY;");
        db->exec("PRAGMA cache_size = -16000;");
        db->exec("PRAGMA mmap_size = 67108864;");
        migrate_workspace_v4_to_v5(*db);
      } else {
        // Non-locking worker: open strictly read-only until main handle migrates.
        db.reset();
        open_readonly_workspace_db();
        return;
      }
    } else if (ver != kWorkspaceSchemaVNext ||
               !validate_workspace_vnext_schema(*db)) {
      throw CoreError("invalid_document_format",
                      "Workspace database is invalid or incompatible with vNext");
    }
    db->exec("PRAGMA foreign_keys = ON;");
    db->exec("PRAGMA journal_mode = WAL;");
    db->exec("PRAGMA synchronous = NORMAL;");
    db->exec("PRAGMA temp_store = MEMORY;");
    db->exec("PRAGMA cache_size = -16000;");
    db->exec("PRAGMA mmap_size = 67108864;");
    ensure_workspace_vnext_additive_columns(*db);
    db_ = std::move(db);
    read_only_ = false;
  } catch (const CoreError& e) {
    const bool is_lock_contention =
        e.message().find("locked") != std::string::npos ||
        e.message().find("busy") != std::string::npos;
    if (!take_lock && !is_lock_contention &&
        (e.code() == "storage_open_failed" || e.code() == "storage_failed")) {
      // Check if read-only open succeeds for non-locking worker.
      try {
        open_readonly_workspace_db();
        return;
      } catch (...) {
      }
    }
    throw;
  }
}

void Workspace::require_writable() const {
  if (read_only_) {
    throw CoreError("workspace_read_only",
                    "The library is open read-only in another instance");
  }
}

json Workspace::info() {
  Statement count(
      *db_,
      "SELECT COUNT(*) FROM documents "
      "WHERE deleted_at IS NULL AND trashed_at IS NULL;");
  count.step_row();
  const int64_t schema_ver = pragma_int(*db_, "user_version");
  const int64_t effective_ver =
      (schema_ver > 0) ? schema_ver : kWorkspaceSchemaVNext;
  const SyncMetaState live_sync = load_sync_meta(*db_, true);
  return json{
      {"root", root_.string()},
      {"version", kCoreVersion},
      {"schema", effective_ver},
      {"documentSchema", effective_ver},
      {"readOnly", read_only_},
      {"documentCount", count.column_int64(0)},
      {"deviceId", live_sync.device_id},
      {"localSeq", live_sync.next_local_seq - 1},
  };
}

json Workspace::summary_from_statement(Statement& stmt) const {
  // Columns:
  // 0:id, 1:title, 2:kind, 3:created_at, 4:updated_at, 5:folder_id,
  // 6:favorite, 7:trashed_at, 8:last_opened_at, 9:page_count,
  // 10:book_format, 11:author, 12:cover_json (optional)
  json item{
      {"id", stmt.column_text(0)},
      {"title", stmt.column_text(1)},
      {"kind", stmt.column_text(2)},
      {"createdAt", stmt.column_int64(3)},
      {"updatedAt", stmt.column_int64(4)},
      {"folderId",
       stmt.is_null(5) ? json(nullptr) : json(stmt.column_text(5))},
      {"favorite", stmt.column_int(6) != 0},
      {"deletedAt",
       stmt.is_null(7) ? json(nullptr) : json(stmt.column_int64(7))},
      {"lastOpened",
       stmt.is_null(8) ? json(nullptr) : json(stmt.column_int64(8))},
      {"pageCount", stmt.column_int(9)},
      {"bookFormat",
       stmt.is_null(10) ? json(nullptr) : json(stmt.column_text(10))},
      {"author",
       (stmt.is_null(11) || stmt.column_text_view(11).empty())
           ? json(nullptr)
           : json(stmt.column_text(11))},
  };
  return item;
}

bool Workspace::document_exists(const std::string& id) const {
  Statement stmt(
      *db_, "SELECT 1 FROM documents WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
  stmt.bind_text_static(1, id);
  return stmt.step_row();
}

bool Workspace::find_folder(const std::string& id) const {
  Statement stmt(
      *db_, "SELECT 1 FROM folders WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
  stmt.bind_text_static(1, id);
  return stmt.step_row();
}

int Workspace::folder_depth(const std::string& id) const {
  int depth = 0;
  std::string current = id;
  std::unordered_set<std::string> visited;
  Statement stmt(
      *db_,
      "SELECT parent_id FROM folders WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
  while (!current.empty()) {
    if (!visited.insert(current).second) break;
    stmt.reset();
    stmt.bind_text_static(1, current);
    if (!stmt.step_row()) break;
    ++depth;
    if (stmt.is_null(0)) break;
    current = stmt.column_text(0);
    if (depth > 16) break;
  }
  return depth;
}

Workspace::BookSourceMeta Workspace::resolve_book_source_locked(
    const std::string& document_id) {
  Statement stmt(
      *db_,
      "SELECT book_format, source_blob, source_name, title, author, encrypted, "
      "(SELECT COUNT(*) FROM pages p WHERE p.document_id = documents.id "
      " AND p.deleted_at IS NULL AND p.is_note_page = 0) "
      "FROM documents "
      "WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
  stmt.bind_text_static(1, document_id);
  if (!stmt.step_row()) {
    throw CoreError("document_not_found", "Document not found");
  }
  if (stmt.is_null(0) || stmt.is_null(1)) {
    throw CoreError("not_a_book", "Document is not a book with a source file");
  }
  BookSourceMeta meta;
  meta.format = stmt.column_text(0);
  meta.sha256 = stmt.column_text(1);
  meta.source_name = stmt.is_null(2) ? std::string() : stmt.column_text(2);
  meta.title = stmt.column_text(3);
  meta.author = stmt.column_text(4);
  meta.encrypted = stmt.column_int(5) != 0;
  meta.page_count = stmt.column_int(6);
  const auto rec = blobs_.get_record(*db_, meta.sha256);
  if (!rec || rec->local_state != "local") {
    throw CoreError("blob_not_downloaded",
                    "Book file is not cached locally");
  }
  meta.blob_path = blobs_.path_for(meta.sha256);
  if (!is_regular_file_path(meta.blob_path)) {
    throw CoreError("asset_not_found", "Book blob file is missing on disk");
  }
  const auto pw_it = session_passwords_.find(document_id);
  if (pw_it != session_passwords_.end()) {
    meta.password = pw_it->second;
  }
  return meta;
}

// ---------------------------------------------------------------------------
// Binary Fast-Path APIs
// ---------------------------------------------------------------------------

RgbaRenderResult Workspace::render_book_page_rgba(
    const std::string& document_id, int32_t page_index, double scale,
    int32_t clip_x, int32_t clip_y, int32_t clip_w, int32_t clip_h) {
  if (!safe_id(document_id)) {
    return RgbaRenderResult{false, "bad_request", "Invalid documentId"};
  }
  // Fast path: if BookSessionCache already has this document session hot,
  // render immediately WITHOUT locking catalog_mutex_!
  if (book_sessions_->has_session(document_id)) {
    return book_sessions_->render_cached_session_rgba(
        document_id, page_index, scale, clip_x, clip_y, clip_w, clip_h);
  }
  // Cache miss: briefly lock catalog_mutex_ only to resolve blob path & pw.
  BookSourceMeta meta;
  {
    std::lock_guard<std::mutex> guard(catalog_mutex_);
    meta = resolve_book_source_locked(document_id);
    blobs_.touch_access(*db_, meta.sha256, read_only_);
  }
  return book_sessions_->render_page_rgba(
      meta.blob_path, document_id, meta.sha256, meta.format, meta.password,
      page_index, scale, clip_x, clip_y, clip_w, clip_h);
}

RgbaRenderResult Workspace::render_epub_reflow_rgba(
    const std::string& document_id, int32_t page_index, double width,
    double height, double font_size, double scale) {
  if (!safe_id(document_id)) {
    return RgbaRenderResult{false, "bad_request", "Invalid documentId"};
  }
  BookSourceMeta meta;
  {
    std::lock_guard<std::mutex> guard(catalog_mutex_);
    meta = resolve_book_source_locked(document_id);
    if (meta.format != "epub") {
      return RgbaRenderResult{false, "not_an_epub",
                              "Document is not an EPUB book"};
    }
    blobs_.touch_access(*db_, meta.sha256, read_only_);
  }
  return book_sessions_->render_epub_reflow_rgba(
      meta.blob_path, document_id, meta.sha256, page_index, width, height,
      font_size, scale);
}

std::vector<uint8_t> Workspace::get_page_packed(const json& request) {
  std::lock_guard<std::mutex> guard(catalog_mutex_);
  if (!request.is_object()) {
    throw CoreError("bad_request", "Request must be an object");
  }
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
  const std::string page_id =
      optional_string_field(request, "pageId").value_or("");
  const int page_index = static_cast<int>(
      int64_field(request, "pageIndex", 0, 0, std::numeric_limits<int>::max()));
  return load_page_packed_in_db(*db_, doc_id, page_id, page_index);
}

json Workspace::save_document_packed(const uint8_t* payload,
                                     size_t payload_size) {
  std::lock_guard<std::mutex> guard(catalog_mutex_);
  require_writable();
  PackedRequest decoded = decode_mpk1_request(payload, payload_size);
  const std::string doc_id = require_string_field(decoded.header, "documentId");
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
  return save_document_in_db(*db_, sync_, doc_id, decoded.header,
                             &decoded.stroke_blobs)
      .payload;
}

// ---------------------------------------------------------------------------
// Main JSON Dispatch
// ---------------------------------------------------------------------------

json Workspace::invoke(const json& request) {
  if (!request.is_object()) {
    throw CoreError("bad_request", "Request must be an object");
  }
  const std::string op = require_string_field(request, "op");

  static const std::unordered_set<std::string> kAllowedWhenReadOnly = {
      "workspace_info",
      "workspace_bootstrap",
      "list_documents",
      "search",
      "open_document",
      "get_page",
      "list_folders",
      "get_setting",
      "list_settings",
      "list_bookmarks",
      "get_reading_progress",
      "asset_info",
      "list_assets",
      "extract_asset",
      "export_document",
      "export_markdown",
      "export_original_book",
      "statistics",
      "probe_book",
      "export_pdf",
      "get_book_reader_info",
      "get_book_page_reader_data",
      "search_book_text",
      "get_epub_reflow_page",
      "evict_book_session",
      "unlock_book_session",
      "get_book_index_status",
      "list_epub_annotations",
      "list_todo_lists",
      "list_todo_items",
      "list_memos",
      "list_memo_tags",
      "get_memo",
      "list_document_backlinks",
      "harvest_embedded_tasks",
      "list_outline_pages",
      "get_outline_page",
      "search_outline_pages",
      "export_outline_markdown_tree",
      "get_workspace_health",
      "export_workspace_backup",
      "inspect_workspace_backup",
      "publish_temp_file",
      "sync_pack_delta",
      "sync_status",
  };
  if (read_only_ && kAllowedWhenReadOnly.find(op) == kAllowedWhenReadOnly.end()) {
    throw CoreError("workspace_read_only",
                    "The library is open read-only in another instance");
  }

  // Operations that run heavy MuPDF / streaming I/O manage catalog_mutex_
  // themselves (so they never block concurrent stroke saves!).
  if (op == "probe_book") return probe_book(request);
  if (op == "get_epub_reflow_page") return get_epub_reflow_page(request);
  if (op == "get_book_page_reader_data") return get_book_page_reader_data(request);
  if (op == "search_book_text") return search_book_text(request);
  if (op == "index_book_pages_step") return index_book_pages_step(request);
  if (op == "evict_book_session") return evict_book_session(request);
  if (op == "unlock_book_session") return unlock_book_session(request);
  if (op == "export_pdf") return export_pdf(request);
  if (op == "export_original_book") return export_original_book(request);
  if (op == "bake_epub_to_pdf") return bake_epub_to_pdf(request);

  std::lock_guard<std::mutex> guard(catalog_mutex_);

  if (op == "workspace_info") return info();
  if (op == "workspace_bootstrap") return workspace_bootstrap(request);
  if (op == "list_documents") return list_documents(request);
  if (op == "search") return search(request);
  if (op == "create_document") return create_document(request);
  if (op == "open_document") return open_document(request);
  if (op == "touch_document_opened") return touch_document_opened(request);
  if (op == "get_page") return get_page(request);
  if (op == "save_document") return save_document(request);
  if (op == "rename_document") return rename_document(request);
  if (op == "toggle_favorite") return toggle_favorite(request);
  if (op == "move_document") return move_document(request);
  if (op == "delete_document") return delete_document(request);
  if (op == "restore_document") return restore_document(request);
  if (op == "purge_document") return purge_document(request);
  if (op == "bulk_document_action") return bulk_document_action(request);
  if (op == "bulk_purge_documents") return bulk_purge_documents(request);
  if (op == "empty_trash") return empty_trash();
  if (op == "list_folders") return list_folders();
  if (op == "create_folder") return create_folder(request);
  if (op == "rename_folder") return rename_folder(request);
  if (op == "delete_folder") return delete_folder(request);
  if (op == "get_setting") return get_setting(request);
  if (op == "list_settings") return list_settings(request);
  if (op == "set_setting") return set_setting(request);
  if (op == "list_bookmarks") return list_bookmarks(request);
  if (op == "upsert_bookmark") return upsert_bookmark(request);
  if (op == "delete_bookmark") return delete_bookmark(request);
  if (op == "get_reading_progress") return get_reading_progress(request);
  if (op == "set_reading_progress") return set_reading_progress(request);
  if (op == "set_document_cover") return set_document_cover(request);
  if (op == "statistics") return statistics();
  if (op == "add_asset_file") return add_asset_file(request);
  if (op == "extract_asset") return extract_asset(request);
  if (op == "asset_info") return asset_info(request);
  if (op == "list_assets") return list_assets(request);
  if (op == "delete_asset") return delete_asset(request);
  if (op == "export_document") return export_document(request);
  if (op == "import_document") return import_document(request);
  if (op == "export_markdown") return export_markdown(request);
  if (op == "gc_blobs") return gc_blobs(request);
  if (op == "evict_blobs_lru") return evict_blobs_lru(request);
  if (op == "import_book") return import_book(request);
  if (op == "import_markdown") return import_markdown(request);
  if (op == "get_book_reader_info") return get_book_reader_info(request);
  if (op == "get_book_index_status") return get_book_index_status(request);
  if (op == "list_epub_annotations") return list_epub_annotations(request);
  if (op == "upsert_epub_annotation") return upsert_epub_annotation(request);
  if (op == "delete_epub_annotation") return delete_epub_annotation(request);
  if (op == "list_todo_lists") return list_todo_lists();
  if (op == "create_todo_list") return create_todo_list(request);
  if (op == "update_todo_list") return update_todo_list(request);
  if (op == "delete_todo_list") return delete_todo_list(request);
  if (op == "list_todo_items") return list_todo_items(request);
  if (op == "create_todo_item") return create_todo_item(request);
  if (op == "update_todo_item") return update_todo_item(request);
  if (op == "delete_todo_item") return delete_todo_item(request);
  if (op == "reorder_todo_items") return reorder_todo_items(request);
  if (op == "list_memos") return list_memos(request);
  if (op == "list_memo_tags") return list_memo_tags();
  if (op == "get_memo") return get_memo(request);
  if (op == "create_memo") return create_memo(request);
  if (op == "update_memo") return update_memo(request);
  if (op == "delete_memo") return delete_memo(request);
  if (op == "promote_memo_to_note") return promote_memo_to_note(request);
  if (op == "list_document_backlinks") return list_document_backlinks(request);
  if (op == "harvest_embedded_tasks") return harvest_embedded_tasks(request);
  if (op == "list_outline_pages") return list_outline_pages(request);
  if (op == "get_outline_page") return get_outline_page(request);
  if (op == "create_outline_page") return create_outline_page(request);
  if (op == "update_outline_page") return update_outline_page(request);
  if (op == "move_outline_page") return move_outline_page(request);
  if (op == "duplicate_outline_page") return duplicate_outline_page(request);
  if (op == "trash_outline_page") return trash_outline_page(request);
  if (op == "restore_outline_page") return restore_outline_page(request);
  if (op == "purge_outline_page") return purge_outline_page(request);
  if (op == "archive_outline_page") return archive_outline_page(request);
  if (op == "search_outline_pages") return search_outline_pages(request);
  if (op == "export_outline_markdown_tree")
    return export_outline_markdown_tree(request);
  if (op == "import_outline_markdown_tree")
    return import_outline_markdown_tree(request);
  if (op == "get_workspace_health") return get_workspace_health();
  if (op == "optimize_workspace") return optimize_workspace();
  if (op == "publish_temp_file") return publish_temp_file_op(request);
  if (op == "export_workspace_backup") return export_workspace_backup(request);
  if (op == "inspect_workspace_backup") return inspect_workspace_backup(request);
  if (op == "restore_workspace_backup") return restore_workspace_backup(request);
  if (op == "sync_pack_delta") return sync_pack_delta(request);
  if (op == "sync_apply_delta") return sync_apply_delta(request);
  if (op == "sync_status") return sync_status();

  throw CoreError("unknown_op", "Unknown operation: " + op);
}

// ---------------------------------------------------------------------------
// Library & Catalog Ops
// ---------------------------------------------------------------------------

json Workspace::workspace_bootstrap(const json& request) {
  json doc_req = request.contains("documents") && request["documents"].is_object()
                     ? request["documents"]
                     : json::object();
  if (request.contains("sort") && request["sort"].is_string() &&
      !doc_req.contains("sort")) {
    doc_req["sort"] = request["sort"];
  }
  json settings_map = json::object();
  {
    Statement stmt(*db_, "SELECT key, value FROM settings ORDER BY key;");
    while (stmt.step_row()) {
      settings_map[stmt.column_text(0)] = stmt.column_text(1);
    }
  }
  json covers_map = json::object();
  {
    Statement stmt(
        *db_,
        "SELECT id, cover_json FROM documents "
        "WHERE deleted_at IS NULL AND cover_json IS NOT NULL;");
    while (stmt.step_row()) {
      covers_map[stmt.column_text(0)] = stmt.column_text(1);
    }
  }
  int64_t trash_count = 0;
  {
    Statement stmt(
        *db_,
        "SELECT COUNT(*) FROM documents "
        "WHERE deleted_at IS NULL AND trashed_at IS NOT NULL;");
    if (stmt.step_row()) trash_count = stmt.column_int64(0);
  }
  return json{
      {"info", info()},
      {"folders", list_folders()["items"]},
      {"documents", list_documents(doc_req)["items"]},
      {"settings", std::move(settings_map)},
      {"covers", std::move(covers_map)},
      {"trashCount", trash_count},
  };
}

json Workspace::touch_document_opened(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id) || !document_exists(id)) {
    throw CoreError("document_not_found", "Document not found");
  }
  const int64_t now = now_ms();
  Statement upd(*db_,
                "UPDATE documents SET last_opened_at = ? "
                "WHERE id = ? AND deleted_at IS NULL;");
  upd.bind_int64(1, now);
  upd.bind_text_static(2, id);
  upd.step_done();
  return json{{"id", id}, {"lastOpened", now}};
}

json Workspace::list_documents(const json& request) {
  const bool trash = optional_bool_field(request, "trash", false);
  const bool favorites = optional_bool_field(request, "favorites", false);
  const bool include_snippets =
      optional_bool_field(request, "includeSnippets", false);
  const std::string folder =
      optional_string_field(request, "folderId").value_or("");
  const std::string query =
      trim(optional_string_field(request, "query").value_or(""));
  const std::string sort =
      optional_string_field(request, "sort").value_or("updated");
  if (!folder.empty() && !safe_id(folder)) {
    throw CoreError("bad_request", "Invalid folder id");
  }

  // If searching, use FTS5 trigram index (or LIKE fallback for < 3 chars).
  // Track content snippets separately from title-only matches so title-only hits
  // return empty snippets (matching UI contract).
  std::unordered_set<std::string> matched_doc_ids;
  std::unordered_map<std::string, std::string> matched_body_content;
  bool filter_by_match_set = false;
  if (!query.empty()) {
    filter_by_match_set = true;
    if (const auto fts_q = build_fts5_trigram_query(query)) {
      Statement fts(
          *db_,
          "SELECT document_id, "
          "  MAX(CASE WHEN entity_kind != 'doc_meta' THEN content END) "
          "FROM search_fts "
          "WHERE document_id IS NOT NULL AND search_fts MATCH ? "
          "GROUP BY document_id;");
      fts.bind_text_static(1, *fts_q);
      while (fts.step_row()) {
        const std::string did = fts.column_text(0);
        matched_doc_ids.insert(did);
        if (!fts.is_null(1)) {
          matched_body_content.emplace(did, fts.column_text(1));
        }
      }
    } else {
      const std::string pat = escape_like(query);
      Statement sub(
          *db_,
          "SELECT document_id, "
          "  MAX(CASE WHEN entity_kind != 'doc_meta' THEN content END) "
          "FROM search_fts "
          "WHERE document_id IS NOT NULL AND content LIKE ? ESCAPE '\\' "
          "GROUP BY document_id;");
      sub.bind_text_static(1, pat);
      while (sub.step_row()) {
        const std::string did = sub.column_text(0);
        matched_doc_ids.insert(did);
        if (!sub.is_null(1)) {
          matched_body_content.emplace(did, sub.column_text(1));
        }
      }
    }
    // Always also include direct title matches (handles <3-char queries cleanly).
    {
      const std::string pat = escape_like(query);
      Statement tstmt(
          *db_,
          "SELECT id FROM documents "
          "WHERE deleted_at IS NULL AND title LIKE ? ESCAPE '\\';");
      tstmt.bind_text_static(1, pat);
      while (tstmt.step_row()) {
        matched_doc_ids.insert(tstmt.column_text(0));
      }
    }
    if (matched_doc_ids.empty()) {
      return json{{"items", json::array()}};
    }
  }

  std::string sql =
      "SELECT id, title, kind, created_at, updated_at, folder_id, favorite, "
      "trashed_at, last_opened_at, page_count, book_format, author "
      "FROM documents WHERE deleted_at IS NULL AND ";
  sql += trash ? "trashed_at IS NOT NULL" : "trashed_at IS NULL";
  if (favorites) sql += " AND favorite = 1";
  if (!folder.empty()) sql += " AND folder_id = ?";
  if (sort == "opened") {
    sql += " ORDER BY last_opened_at DESC, id DESC;";
  } else if (sort == "created") {
    sql += " ORDER BY created_at DESC, id DESC;";
  } else if (sort == "title") {
    sql += " ORDER BY title COLLATE NOCASE ASC, id ASC;";
  } else {
    sql += " ORDER BY updated_at DESC, id DESC;";
  }

  Statement stmt(*db_, sql.c_str());
  if (!folder.empty()) stmt.bind_text_static(1, folder);

  json items = json::array();
  while (stmt.step_row()) {
    const std::string did = stmt.column_text(0);
    if (filter_by_match_set && !matched_doc_ids.count(did)) continue;
    json item = summary_from_statement(stmt);
    if (include_snippets && !query.empty()) {
      const auto it = matched_body_content.find(did);
      if (it != matched_body_content.end()) {
        CatalogSnippet sn;
        if (make_snippet(it->second, query, sn)) {
          item["snippets"] = json::array({json{
              {"before", std::move(sn.before)},
              {"match", std::move(sn.match)},
              {"after", std::move(sn.after)},
          }});
        }
      }
    }
    items.push_back(std::move(item));
  }
  return json{{"items", std::move(items)}};
}

json Workspace::search(const json& request) {
  json req = request;
  req["trash"] = false;
  req["favorites"] = false;
  (void)optional_bool_field(req, "includeSnippets", false);
  if (trim(optional_string_field(req, "query").value_or("")).empty()) {
    return json{{"items", json::array()}};
  }
  return list_documents(req);
}

json Workspace::create_document(const json& request) {
  require_writable();
  const auto folder = optional_string_field(request, "folderId");
  std::optional<std::string> clean_folder;
  if (folder && !folder->empty()) {
    if (!safe_id(*folder)) throw CoreError("bad_request", "Invalid folder id");
    if (!find_folder(*folder)) {
      throw CoreError("folder_not_found", "Folder not found");
    }
    clean_folder = *folder;
  }
  Transaction tx(*db_);
  const json summary =
      create_document_rows_in_tx(*db_, sync_, request, clean_folder);
  tx.commit();
  return load_document_header_in_db(*db_, summary["id"].get<std::string>());
}

json Workspace::open_document(const json& request) {
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid document id");
  json header = load_document_header_in_db(*db_, id);
  if (!read_only_) {
    const int64_t ts = now_ms();
    Statement touch(*db_,
                    "UPDATE documents SET last_opened_at = ? WHERE id = ?;");
    touch.bind_int64(1, ts);
    touch.bind_text_static(2, id);
    touch.step_done();
  }
  return header;
}

json Workspace::get_page(const json& request) {
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
  const std::string page_id =
      optional_string_field(request, "pageId").value_or("");
  const int page_index = static_cast<int>(
      int64_field(request, "pageIndex", 0, 0, std::numeric_limits<int>::max()));
  return load_page_in_db(*db_, doc_id, page_id, page_index);
}

json Workspace::save_document(const json& request) {
  require_writable();
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
  return save_document_in_db(*db_, sync_, doc_id, request, nullptr).payload;
}

json Workspace::rename_document(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid document id");
  const std::string title =
      validate_title(require_string_field(request, "title", true));

  std::string old_title;
  std::string author;
  std::string orig_title;
  {
    Statement m(*db_,
                "SELECT title, author, original_title FROM documents "
                "WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
    m.bind_text_static(1, id);
    if (!m.step_row()) {
      throw CoreError("document_not_found", "Document not found");
    }
    old_title = m.column_text(0);
    author = m.column_text(1);
    orig_title = m.column_text(2);
  }

  // Helper: lowercase trimmed literal title (without stripping `#pN`).
  auto literal_norm = [](std::string_view sv) -> std::string {
    std::string s = trim(std::string(sv));
    for (char& c : s) {
      if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
    }
    return s;
  };
  const std::string old_literal_norm = literal_norm(old_title);
  const std::string truncated_sr_title = truncate_utf8(title, 256);

  // Ambiguous duplicate title guard: if another active document shares the
  // same literal title, skip wikilink rewriting so we never corrupt its links.
  bool allow_wikilink_rewrite = !old_literal_norm.empty() && old_title != title;
  if (allow_wikilink_rewrite) {
    Statement dup_chk(
        *db_,
        "SELECT title FROM documents "
        "WHERE deleted_at IS NULL AND trashed_at IS NULL AND id != ?;");
    dup_chk.bind_text_static(1, id);
    while (dup_chk.step_row()) {
      if (literal_norm(dup_chk.column_text_view(0)) == old_literal_norm) {
        allow_wikilink_rewrite = false;
        break;
      }
    }
  }

  // Helper: rewrite [[Old Title]], [[Old Title#pN]], [[Old Title#pN@coords]],
  // [[Old Title|alias]] outside fenced code, exact-run inline code, and math
  // spans ($...$ / $$...$$), preserving anchor & alias suffixes.
  auto rewrite_wikilinks = [&](const std::string& md, int& count_out) -> std::string {
    if (!allow_wikilink_rewrite || md.find("[[") == std::string::npos) {
      return md;
    }
    std::string out;
    out.reserve(md.size());
    bool in_fenced = false;
    char fence_char = 0;
    size_t fence_len = 0;
    size_t inline_ticks = 0;
    size_t math_dollars = 0;
    const size_t n = md.size();
    size_t i = 0;
    while (i < n) {
      if (inline_ticks == 0 && math_dollars == 0 &&
          (i == 0 || md[i - 1] == '\n')) {
        size_t ls = i;
        size_t spaces = 0;
        while (ls < n && md[ls] == ' ' && spaces < 4) {
          ++ls;
          ++spaces;
        }
        if (spaces <= 3 && ls < n && (md[ls] == '`' || md[ls] == '~')) {
          const char ch = md[ls];
          size_t run = 0;
          while (ls + run < n && md[ls + run] == ch) ++run;
          if (run >= 3) {
            if (!in_fenced) {
              in_fenced = true;
              fence_char = ch;
              fence_len = run;
              out.append(md.data() + i, (ls + run) - i);
              i = ls + run;
              while (i < n && md[i] != '\n') out.push_back(md[i++]);
              continue;
            } else if (ch == fence_char && run >= fence_len) {
              size_t tail = ls + run;
              while (tail < n &&
                     (md[tail] == ' ' || md[tail] == '\t' ||
                      md[tail] == '\r')) {
                ++tail;
              }
              if (tail == n || md[tail] == '\n') {
                in_fenced = false;
                fence_char = 0;
                fence_len = 0;
                out.append(md.data() + i, tail - i);
                i = tail;
                continue;
              }
            }
          }
        }
      }
      if (in_fenced) {
        out.push_back(md[i++]);
        continue;
      }
      if (math_dollars == 0 && md[i] == '`') {
        size_t run = 0;
        while (i + run < n && md[i + run] == '`') ++run;
        if (inline_ticks == 0) inline_ticks = run;
        else if (run == inline_ticks) inline_ticks = 0;
        out.append(md.data() + i, run);
        i += run;
        continue;
      }
      if (inline_ticks > 0) {
        if (md[i] == '\n') inline_ticks = 0;
        out.push_back(md[i++]);
        continue;
      }
      if (md[i] == '$' && (i == 0 || md[i - 1] != '\\')) {
        size_t run = (i + 1 < n && md[i + 1] == '$') ? 2 : 1;
        if (math_dollars == 0) math_dollars = run;
        else if (run == math_dollars) math_dollars = 0;
        out.append(md.data() + i, run);
        i += run;
        continue;
      }
      if (math_dollars > 0) {
        if (math_dollars == 1 && md[i] == '\n') math_dollars = 0;
        out.push_back(md[i++]);
        continue;
      }
      if (i + 1 < n && md[i] == '[' && md[i + 1] == '[') {
        const size_t start = i + 2;
        const size_t close = md.find("]]", start);
        if (close != std::string::npos && close > start && close - start <= 256) {
          const std::string_view inner(md.data() + start, close - start);
          if (inner.find('\n') == std::string_view::npos &&
              inner.find("[[") == std::string_view::npos) {
            const size_t pipe = inner.find('|');
            const std::string_view before_pipe =
                (pipe == std::string_view::npos) ? inner : inner.substr(0, pipe);
            const std::string_view alias_part =
                (pipe == std::string_view::npos) ? std::string_view()
                                                 : inner.substr(pipe);
            const bool exact_literal =
                (literal_norm(before_pipe) == old_literal_norm);
            const bool anchored_match =
                !exact_literal &&
                (normalize_wikilink_target(inner) == old_literal_norm);
            if (exact_literal || anchored_match) {
              std::string_view anchor_part;
              if (anchored_match) {
                const size_t raw_hash = before_pipe.rfind('#');
                if (raw_hash != std::string_view::npos) {
                  anchor_part = before_pipe.substr(raw_hash);
                }
              }
              out.append("[[");
              out.append(title);
              out.append(anchor_part);
              out.append(alias_part);
              out.append("]]");
              ++count_out;
              i = close + 2;
              continue;
            }
          }
        }
      }
      out.push_back(md[i++]);
    }
    return out;
  };

  Transaction tx(*db_);
  const int64_t now = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
  Statement stmt(
      *db_,
      "UPDATE documents SET title = ?, updated_at = ?, hlc = ?, local_seq = ? "
      "WHERE id = ?;");
  stmt.bind_text_static(1, title);
  stmt.bind_int64(2, now);
  stmt.bind_text_static(3, stamp.hlc);
  stmt.bind_int64(4, stamp.local_seq);
  stmt.bind_text_static(5, id);
  stmt.step_done();

  std::string fts = title;
  if (!author.empty()) {
    fts.push_back('\n');
    fts.append(author);
  }
  if (!orig_title.empty() && orig_title != title) {
    fts.push_back('\n');
    fts.append(orig_title);
  }
  upsert_fts_row(*db_, "doc_meta", id, id, std::nullopt, fts);

  int updated_wikilinks = 0;
  std::set<std::string> updated_doc_ids;

  if (old_title != title) {
    if (allow_wikilink_rewrite) {
      // 1. Refactor wikilinks in text elements.
      std::vector<std::tuple<std::string, std::string, int, std::string>> elem_updates;
      {
        Statement es(
            *db_,
            "SELECT e.id, e.document_id, p.page_index, e.data_json "
            "FROM elements e "
            "JOIN pages p ON p.id = e.page_id "
            "JOIN wikilinks w ON w.source_kind = 'element_text' AND w.source_id = e.id "
            "WHERE w.target_title_norm = ? AND e.deleted_at IS NULL;");
        es.bind_text_static(1, old_literal_norm);
        while (es.step_row()) {
          elem_updates.emplace_back(es.column_text(0), es.column_text(1),
                                    es.column_int(2), es.column_text(3));
        }
      }
      for (const auto& [eid, edoc, pidx, data_str] : elem_updates) {
        json data = json::parse(data_str, nullptr, false);
        if (!data.is_object() || !data.contains("markdown") ||
            !data["markdown"].is_string()) {
          continue;
        }
        int hits = 0;
        const std::string rewritten =
            rewrite_wikilinks(data["markdown"].get<std::string>(), hits);
        if (hits <= 0) continue;
        updated_wikilinks += hits;
        updated_doc_ids.insert(edoc);
        data["markdown"] = rewritten;
        const std::string next_json = data.dump();
        Statement upd(
            *db_,
            "UPDATE elements SET data_json = ?, plain_text = ?, updated_at = ?, "
            "hlc = ?, local_seq = ? WHERE id = ?;");
        upd.bind_text_static(1, next_json);
        upd.bind_text_static(2, rewritten);
        upd.bind_int64(3, now);
        upd.bind_text_static(4, stamp.hlc);
        upd.bind_int64(5, stamp.local_seq);
        upd.bind_text_static(6, eid);
        upd.step_done();
        upsert_fts_row(*db_, "element_text", eid, edoc, pidx, rewritten);
        sync_wikilinks_for_source(*db_, "element_text", eid, edoc, rewritten);
        sync_embedded_tasks_for_source(*db_, "element_text", eid, edoc, pidx,
                                       rewritten, now);
      }

      // 2. Refactor wikilinks in outline pages.
      if (table_exists(*db_, "outline_pages")) {
        const bool has_summary_cols =
            table_has_column(*db_, "outline_pages", "word_count") &&
            table_has_column(*db_, "outline_pages", "excerpt");
        std::vector<std::tuple<std::string, std::string, std::string,
                               std::string, bool, bool>>
            outline_rows;
        {
          Statement os(
              *db_,
              "SELECT DISTINCT op.id, op.document_id, op.title, "
              "op.content_markdown, op.trashed_at IS NOT NULL, op.is_template "
              "FROM outline_pages op "
              "JOIN wikilinks w ON w.source_kind = 'outline_page' "
              "  AND w.source_id = op.id "
              "WHERE w.target_title_norm = ? AND op.deleted_at IS NULL;");
          os.bind_text_static(1, old_literal_norm);
          while (os.step_row()) {
            outline_rows.emplace_back(os.column_text(0), os.column_text(1),
                                      os.column_text(2), os.column_text(3),
                                      os.column_int(4) != 0,
                                      os.column_int(5) != 0);
          }
        }
        for (const auto& [opid, odoc, otitle, omd, otrashed, otemplate] :
             outline_rows) {
          int hits = 0;
          const std::string rewritten = rewrite_wikilinks(omd, hits);
          if (hits <= 0) continue;
          updated_wikilinks += hits;
          updated_doc_ids.insert(odoc);
          if (has_summary_cols) {
            const int wc = count_outline_words(rewritten);
            const std::string ex = make_outline_excerpt(rewritten);
            Statement upd(
                *db_,
                "UPDATE outline_pages SET content_markdown = ?, updated_at = ?, "
                "hlc = ?, local_seq = ?, word_count = ?, excerpt = ? "
                "WHERE id = ?;");
            upd.bind_text_static(1, rewritten);
            upd.bind_int64(2, now);
            upd.bind_text_static(3, stamp.hlc);
            upd.bind_int64(4, stamp.local_seq);
            upd.bind_int(5, wc);
            upd.bind_text_static(6, ex);
            upd.bind_text_static(7, opid);
            upd.step_done();
          } else {
            Statement upd(
                *db_,
                "UPDATE outline_pages SET content_markdown = ?, updated_at = ?, "
                "hlc = ?, local_seq = ? WHERE id = ?;");
            upd.bind_text_static(1, rewritten);
            upd.bind_int64(2, now);
            upd.bind_text_static(3, stamp.hlc);
            upd.bind_int64(4, stamp.local_seq);
            upd.bind_text_static(5, opid);
            upd.step_done();
          }
          if (!otrashed && !otemplate) {
            std::string comb = otitle;
            if (!rewritten.empty()) {
              if (!comb.empty()) comb.push_back('\n');
              comb.append(rewritten);
            }
            upsert_fts_row(*db_, "outline_page", opid, odoc, std::nullopt, comb);
            sync_wikilinks_for_source(*db_, "outline_page", opid, odoc,
                                      rewritten);
            sync_embedded_tasks_for_source(*db_, "outline_page", opid, odoc,
                                           std::nullopt, rewritten, now);
          }
        }
      }
    }

    // 3. Refactor wikilinks + source_ref_json in memos.
    std::vector<std::tuple<std::string, std::string, std::string, std::string>> memo_rows;
    {
      Statement ms(
          *db_,
          "SELECT DISTINCT m.id, m.basic_markdown, m.detail_markdown, "
          "COALESCE(m.source_ref_json, '') "
          "FROM memos m "
          "LEFT JOIN wikilinks w ON w.source_kind = 'memo' AND w.source_id = m.id "
          "WHERE m.deleted_at IS NULL "
          "  AND (w.target_title_norm = ? OR m.source_doc_id = ?);");
      ms.bind_text_static(1, old_literal_norm);
      ms.bind_text_static(2, id);
      while (ms.step_row()) {
        memo_rows.emplace_back(ms.column_text(0), ms.column_text(1),
                               ms.column_text(2), ms.column_text(3));
      }
    }
    for (const auto& [mid, basic, detail, sr_str] : memo_rows) {
      int hits = 0;
      const std::string next_basic = rewrite_wikilinks(basic, hits);
      const std::string next_detail = rewrite_wikilinks(detail, hits);
      std::string next_sr = sr_str;
      bool sr_changed = false;
      if (!sr_str.empty()) {
        json sr = json::parse(sr_str, nullptr, false);
        if (sr.is_object() && sr.value("documentId", std::string()) == id &&
            sr.value("documentTitle", std::string()) != truncated_sr_title) {
          sr["documentTitle"] = truncated_sr_title;
          next_sr = sr.dump();
          sr_changed = true;
        }
      }
      if (hits <= 0 && !sr_changed) continue;
      updated_wikilinks += hits;
      Statement upd(
          *db_,
          "UPDATE memos SET basic_markdown = ?, detail_markdown = ?, "
          "source_ref_json = ?, updated_at = ?, hlc = ?, local_seq = ? "
          "WHERE id = ?;");
      upd.bind_text_static(1, next_basic);
      upd.bind_text_static(2, next_detail);
      if (next_sr.empty()) upd.bind_null(3);
      else upd.bind_text_static(3, next_sr);
      upd.bind_int64(4, now);
      upd.bind_text_static(5, stamp.hlc);
      upd.bind_int64(6, stamp.local_seq);
      upd.bind_text_static(7, mid);
      upd.step_done();
      std::string combined = next_basic;
      if (!next_detail.empty()) {
        if (!combined.empty()) combined.push_back('\n');
        combined.append(next_detail);
      }
      upsert_fts_row(*db_, "memo", mid, std::nullopt, std::nullopt, combined);
      sync_wikilinks_for_source(*db_, "memo", mid, std::nullopt, combined);
      sync_embedded_tasks_for_source(*db_, "memo", mid, std::nullopt,
                                     std::nullopt, combined, now);
      sync_memo_tags_for_memo(*db_, mid, next_basic, next_detail);
    }

    // 3b. Refactor wikilinks + FTS in EPUB annotations.
    std::vector<std::tuple<std::string, std::string, int, std::string,
                           std::string>>
        epub_rows;
    {
      Statement es(
          *db_,
          "SELECT DISTINCT a.id, a.document_id, a.chapter_index, a.quote_exact, "
          "a.note_markdown "
          "FROM epub_annotations a "
          "JOIN wikilinks w ON w.source_kind = 'epub_ann' "
          "  AND w.source_id = a.id "
          "JOIN documents d ON d.id = a.document_id "
          "WHERE w.target_title_norm = ? AND a.deleted_at IS NULL "
          "  AND d.deleted_at IS NULL;");
      es.bind_text_static(1, old_literal_norm);
      while (es.step_row()) {
        epub_rows.emplace_back(es.column_text(0), es.column_text(1),
                               es.column_int(2), es.column_text(3),
                               es.column_text(4));
      }
    }
    for (const auto& [aid, adoc, achap, quote, note] : epub_rows) {
      int hits = 0;
      const std::string next_note = rewrite_wikilinks(note, hits);
      if (hits <= 0) continue;
      updated_wikilinks += hits;
      updated_doc_ids.insert(adoc);
      Statement upd(
          *db_,
          "UPDATE epub_annotations SET note_markdown = ?, updated_at = ?, "
          "hlc = ?, local_seq = ? WHERE id = ?;");
      upd.bind_text_static(1, next_note);
      upd.bind_int64(2, now);
      upd.bind_text_static(3, stamp.hlc);
      upd.bind_int64(4, stamp.local_seq);
      upd.bind_text_static(5, aid);
      upd.step_done();
      std::string fts = quote;
      if (!next_note.empty()) {
        if (!fts.empty()) fts.push_back('\n');
        fts.append(next_note);
      }
      upsert_fts_row(*db_, "epub_ann", aid, adoc, achap, fts);
      sync_wikilinks_for_source(*db_, "epub_ann", aid, adoc, next_note);
    }

    // 4. Refactor source_ref_json.documentTitle in todo_items.
    std::vector<std::pair<std::string, std::string>> todo_rows;
    {
      Statement ts_stmt(
          *db_,
          "SELECT id, source_ref_json FROM todo_items "
          "WHERE source_doc_id = ? AND deleted_at IS NULL "
          "  AND source_ref_json IS NOT NULL;");
      ts_stmt.bind_text_static(1, id);
      while (ts_stmt.step_row()) {
        todo_rows.emplace_back(ts_stmt.column_text(0), ts_stmt.column_text(1));
      }
    }
    for (const auto& [tid, sr_str] : todo_rows) {
      json sr = json::parse(sr_str, nullptr, false);
      if (!sr.is_object() || sr.value("documentId", std::string()) != id ||
          sr.value("documentTitle", std::string()) == truncated_sr_title) {
        continue;
      }
      sr["documentTitle"] = truncated_sr_title;
      const std::string next_sr = sr.dump();
      Statement upd(
          *db_,
          "UPDATE todo_items SET source_ref_json = ?, updated_at = ?, "
          "hlc = ?, local_seq = ? WHERE id = ?;");
      upd.bind_text_static(1, next_sr);
      upd.bind_int64(2, now);
      upd.bind_text_static(3, stamp.hlc);
      upd.bind_int64(4, stamp.local_seq);
      upd.bind_text_static(5, tid);
      upd.step_done();
    }
  }

  tx.commit();
  json updated_docs_json = json::array();
  for (const auto& did : updated_doc_ids) updated_docs_json.push_back(did);
  return json{
      {"id", id},
      {"title", title},
      {"updatedAt", now},
      {"updatedWikiLinks", updated_wikilinks},
      {"updatedDocumentIds", std::move(updated_docs_json)},
  };
}

json Workspace::toggle_favorite(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid document id");
  Statement sel(*db_,
                "SELECT favorite FROM documents "
                "WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
  sel.bind_text_static(1, id);
  if (!sel.step_row()) {
    throw CoreError("document_not_found", "Document not found");
  }
  const bool next_fav = request.contains("favorite")
                            ? optional_bool_field(request, "favorite", false)
                            : (sel.column_int(0) == 0);
  Transaction tx(*db_);
  const int64_t now = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
  Statement upd(
      *db_,
      "UPDATE documents SET favorite = ?, updated_at = ?, hlc = ?, local_seq = ? "
      "WHERE id = ?;");
  upd.bind_int(1, next_fav ? 1 : 0);
  upd.bind_int64(2, now);
  upd.bind_text_static(3, stamp.hlc);
  upd.bind_int64(4, stamp.local_seq);
  upd.bind_text_static(5, id);
  upd.step_done();
  tx.commit();
  return json{{"id", id}, {"favorite", next_fav}};
}

json Workspace::move_document(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid document id");
  if (!document_exists(id)) {
    throw CoreError("document_not_found", "Document not found");
  }
  const auto folder = optional_string_field(request, "folderId");
  std::optional<std::string> clean_folder;
  if (folder && !folder->empty()) {
    if (!safe_id(*folder)) throw CoreError("bad_request", "Invalid folder id");
    if (!find_folder(*folder)) {
      throw CoreError("folder_not_found", "Folder not found");
    }
    clean_folder = *folder;
  }
  Transaction tx(*db_);
  const int64_t now = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
  Statement upd(
      *db_,
      "UPDATE documents SET folder_id = ?, updated_at = ?, hlc = ?, "
      "local_seq = ? WHERE id = ?;");
  upd.bind_text_optional(1, clean_folder);
  upd.bind_int64(2, now);
  upd.bind_text_static(3, stamp.hlc);
  upd.bind_int64(4, stamp.local_seq);
  upd.bind_text_static(5, id);
  upd.step_done();
  tx.commit();
  return json{{"id", id},
              {"folderId", clean_folder ? json(*clean_folder) : json(nullptr)}};
}

namespace {

void clear_outline_doc_derived_indexes(Database& db,
                                       const std::string& doc_id) {
  if (!table_exists(db, "outline_pages")) return;
  if (table_exists(db, "search_fts_map")) {
    std::vector<int64_t> rowids;
    {
      Statement sel(
          db,
          "SELECT fts_rowid FROM search_fts_map "
          "WHERE entity_kind = 'outline_page' AND document_id = ?;");
      sel.bind_text_static(1, doc_id);
      while (sel.step_row()) rowids.push_back(sel.column_int64(0));
    }
    if (!rowids.empty()) {
      Statement df(db, "DELETE FROM search_fts WHERE rowid = ?;");
      for (int64_t rid : rowids) {
        df.reset();
        df.bind_int64(1, rid);
        df.step_done();
      }
    }
    Statement dm(
        db,
        "DELETE FROM search_fts_map WHERE entity_kind = 'outline_page' "
        "AND document_id = ?;");
    dm.bind_text_static(1, doc_id);
    dm.step_done();
  } else {
    Statement df(
        db,
        "DELETE FROM search_fts WHERE entity_kind = 'outline_page' "
        "AND document_id = ?;");
    df.bind_text_static(1, doc_id);
    df.step_done();
  }
  Statement dw(
      db,
      "DELETE FROM wikilinks WHERE source_kind = 'outline_page' "
      "AND source_doc_id = ?;");
  dw.bind_text_static(1, doc_id);
  dw.step_done();
  Statement dt(
      db,
      "DELETE FROM embedded_tasks WHERE source_kind = 'outline_page' "
      "AND document_id = ?;");
  dt.bind_text_static(1, doc_id);
  dt.step_done();
}

void reindex_outline_doc_derived_indexes(Database& db,
                                         const std::string& doc_id) {
  if (!table_exists(db, "outline_pages")) return;
  Statement os(
      db,
      "SELECT id, title, content_markdown, updated_at FROM outline_pages "
      "WHERE document_id = ? AND deleted_at IS NULL AND trashed_at IS NULL "
      "AND is_template = 0;");
  os.bind_text_static(1, doc_id);
  while (os.step_row()) {
    const std::string pid = os.column_text(0);
    const std::string ptitle = os.column_text(1);
    const std::string md = os.column_text(2);
    const int64_t pupd = os.column_int64(3);
    std::string comb = ptitle;
    if (!md.empty()) {
      if (!comb.empty()) comb.push_back('\n');
      comb.append(md);
    }
    upsert_fts_row(db, "outline_page", pid, doc_id, std::nullopt, comb);
    if (!md.empty()) {
      sync_wikilinks_for_source(db, "outline_page", pid, doc_id, md);
      sync_embedded_tasks_for_source(db, "outline_page", pid, doc_id,
                                     std::nullopt, md, pupd);
    }
  }
}

}  // namespace

json Workspace::delete_document(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid document id");
  if (!document_exists(id)) {
    throw CoreError("document_not_found", "Document not found");
  }
  Transaction tx(*db_);
  const int64_t now = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
  Statement upd(
      *db_,
      "UPDATE documents SET trashed_at = ?, updated_at = ?, hlc = ?, "
      "local_seq = ? WHERE id = ?;");
  upd.bind_int64(1, now);
  upd.bind_int64(2, now);
  upd.bind_text_static(3, stamp.hlc);
  upd.bind_int64(4, stamp.local_seq);
  upd.bind_text_static(5, id);
  upd.step_done();
  clear_outline_doc_derived_indexes(*db_, id);
  tx.commit();
  return json{{"id", id}, {"deletedAt", now}};
}

json Workspace::restore_document(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid document id");
  if (!document_exists(id)) {
    throw CoreError("document_not_found", "Document not found");
  }
  Transaction tx(*db_);
  const int64_t now = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
  Statement upd(
      *db_,
      "UPDATE documents SET trashed_at = NULL, updated_at = ?, hlc = ?, "
      "local_seq = ? WHERE id = ?;");
  upd.bind_int64(1, now);
  upd.bind_text_static(2, stamp.hlc);
  upd.bind_int64(3, stamp.local_seq);
  upd.bind_text_static(4, id);
  upd.step_done();
  reindex_outline_doc_derived_indexes(*db_, id);
  tx.commit();
  return json{{"id", id}, {"restored", true}};
}

json Workspace::purge_document(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid document id");
  if (!document_exists(id)) {
    throw CoreError("document_not_found", "Document not found");
  }
  book_sessions_->evict(id);
  session_passwords_.erase(id);

  Transaction tx(*db_);
  const int64_t now = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);

  // Collect blobs owned by this document BEFORE deleting rows so we reclaim
  // only this document's newly orphaned blobs (never unrelated in-flight uploads).
  std::vector<std::string> candidate_blobs;
  {
    Statement s1(*db_, "SELECT source_blob FROM documents WHERE id = ? AND source_blob IS NOT NULL;");
    s1.bind_text_static(1, id);
    if (s1.step_row()) candidate_blobs.push_back(s1.column_text(0));
    Statement s2(*db_, "SELECT DISTINCT blob_sha256 FROM elements WHERE document_id = ? AND blob_sha256 IS NOT NULL;");
    s2.bind_text_static(1, id);
    while (s2.step_row()) candidate_blobs.push_back(s2.column_text(0));
    if (table_exists(*db_, "outline_page_blobs")) {
      Statement s2b(*db_, "SELECT DISTINCT blob_sha256 FROM outline_page_blobs WHERE document_id = ?;");
      s2b.bind_text_static(1, id);
      while (s2b.step_row()) candidate_blobs.push_back(s2b.column_text(0));
    }
    Statement s3(*db_, "SELECT value FROM settings WHERE key = ?;");
    s3.bind_text(1, "audioNotes." + id);
    if (s3.step_row()) {
      for (auto& sha : BlobStore::parse_audio_note_blob_refs(s3.column_text(0))) {
        candidate_blobs.push_back(std::move(sha));
      }
    }
    Statement ds(*db_, "DELETE FROM settings WHERE key = ?;");
    ds.bind_text(1, "audioNotes." + id);
    ds.step_done();
  }

  // Clean derived local indexes & cascade delete child rows while keeping
  // a lightweight sync tombstone on the document row (source_blob cleared so
  // BlobStore can reclaim unreferenced book files!).
  delete_fts_for_document(*db_, id);
  delete_wikilinks_for_document(*db_, id);
  delete_embedded_tasks_for_document(*db_, id);

  {
    Statement d1(*db_, "DELETE FROM book_page_texts WHERE document_id = ?;");
    d1.bind_text_static(1, id);
    d1.step_done();
    Statement d2(*db_, "DELETE FROM book_index_jobs WHERE document_id = ?;");
    d2.bind_text_static(1, id);
    d2.step_done();
    Statement d3(*db_, "DELETE FROM reading_progress WHERE document_id = ?;");
    d3.bind_text_static(1, id);
    d3.step_done();
    Statement d4(*db_, "DELETE FROM bookmarks WHERE document_id = ?;");
    d4.bind_text_static(1, id);
    d4.step_done();
    Statement d5(*db_, "DELETE FROM epub_annotations WHERE document_id = ?;");
    d5.bind_text_static(1, id);
    d5.step_done();
    Statement d6(*db_, "DELETE FROM elements WHERE document_id = ?;");
    d6.bind_text_static(1, id);
    d6.step_done();
    Statement d7(*db_, "DELETE FROM layers WHERE document_id = ?;");
    d7.bind_text_static(1, id);
    d7.step_done();
    Statement d8(*db_, "DELETE FROM pages WHERE document_id = ?;");
    d8.bind_text_static(1, id);
    d8.step_done();
    if (table_exists(*db_, "outline_page_blobs")) {
      Statement d9(*db_, "DELETE FROM outline_page_blobs WHERE document_id = ?;");
      d9.bind_text_static(1, id);
      d9.step_done();
    }
    if (table_exists(*db_, "outline_pages")) {
      Statement d10(*db_, "DELETE FROM outline_pages WHERE document_id = ?;");
      d10.bind_text_static(1, id);
      d10.step_done();
    }
  }

  Statement tomb(
      *db_,
      "UPDATE documents SET deleted_at = ?, trashed_at = ?, updated_at = ?, "
      "source_blob = NULL, cover_json = NULL, outline_json = NULL, "
      "page_labels_json = NULL, page_count = 0, hlc = ?, local_seq = ? "
      "WHERE id = ?;");
  tomb.bind_int64(1, now);
  tomb.bind_int64(2, now);
  tomb.bind_int64(3, now);
  tomb.bind_text_static(4, stamp.hlc);
  tomb.bind_int64(5, stamp.local_seq);
  tomb.bind_text_static(6, id);
  tomb.step_done();

  std::vector<fs::path> deferred_unlinks;
  blobs_.reclaim_candidates(*db_, candidate_blobs, &deferred_unlinks);
  tx.commit();
  BlobStore::remove_deferred_unlinks(deferred_unlinks);
  return json{{"id", id}, {"purged", true}};
}

json Workspace::bulk_document_action(const json& request) {
  require_writable();
  const std::string action = require_string_field(request, "action");
  if (!request.contains("ids") || !request["ids"].is_array()) {
    throw CoreError("bad_request", "ids must be an array");
  }
  std::vector<std::string> ids;
  for (const auto& item : request["ids"]) {
    if (!item.is_string() || !safe_id(item.get<std::string>())) {
      throw CoreError("bad_request", "Invalid id in ids");
    }
    ids.push_back(item.get<std::string>());
  }
  if (action != "delete" && action != "trash" && action != "restore" &&
      action != "move" && action != "favorite" && action != "unfavorite") {
    throw CoreError("bad_request", "Unknown bulk action: " + action);
  }
  std::optional<std::string> folder_id;
  if (action == "move") {
    const auto f = optional_string_field(request, "folderId");
    if (f && !f->empty()) {
      if (!safe_id(*f) || !find_folder(*f)) {
        throw CoreError("folder_not_found", "Folder not found");
      }
      folder_id = *f;
    }
  }

  Transaction tx(*db_);
  const int64_t now = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
  int64_t affected = 0;
  for (const auto& id : ids) {
    if (!document_exists(id)) continue;
    if (action == "delete" || action == "trash") {
      Statement s(*db_,
                  "UPDATE documents SET trashed_at = ?, updated_at = ?, "
                  "hlc = ?, local_seq = ? WHERE id = ?;");
      s.bind_int64(1, now);
      s.bind_int64(2, now);
      s.bind_text_static(3, stamp.hlc);
      s.bind_int64(4, stamp.local_seq);
      s.bind_text_static(5, id);
      s.step_done();
      clear_outline_doc_derived_indexes(*db_, id);
    } else if (action == "restore") {
      Statement s(*db_,
                  "UPDATE documents SET trashed_at = NULL, updated_at = ?, "
                  "hlc = ?, local_seq = ? WHERE id = ?;");
      s.bind_int64(1, now);
      s.bind_text_static(2, stamp.hlc);
      s.bind_int64(3, stamp.local_seq);
      s.bind_text_static(4, id);
      s.step_done();
      reindex_outline_doc_derived_indexes(*db_, id);
    } else if (action == "move") {
      Statement s(*db_,
                  "UPDATE documents SET folder_id = ?, updated_at = ?, "
                  "hlc = ?, local_seq = ? WHERE id = ?;");
      s.bind_text_optional(1, folder_id);
      s.bind_int64(2, now);
      s.bind_text_static(3, stamp.hlc);
      s.bind_int64(4, stamp.local_seq);
      s.bind_text_static(5, id);
      s.step_done();
    } else {
      const int fav = (action == "favorite") ? 1 : 0;
      Statement s(*db_,
                  "UPDATE documents SET favorite = ?, updated_at = ?, "
                  "hlc = ?, local_seq = ? WHERE id = ?;");
      s.bind_int(1, fav);
      s.bind_int64(2, now);
      s.bind_text_static(3, stamp.hlc);
      s.bind_int64(4, stamp.local_seq);
      s.bind_text_static(5, id);
      s.step_done();
    }
    ++affected;
  }
  tx.commit();
  return json{{"affected", affected}};
}

json Workspace::bulk_purge_documents(const json& request) {
  require_writable();
  if (!request.contains("ids") || !request["ids"].is_array()) {
    throw CoreError("bad_request", "ids must be an array");
  }
  int64_t purged = 0;
  json purged_ids = json::array();
  for (const auto& item : request["ids"]) {
    if (!item.is_string() || !safe_id(item.get<std::string>())) {
      throw CoreError("bad_request", "Invalid id in ids");
    }
    const std::string id = item.get<std::string>();
    if (!document_exists(id)) continue;
    purge_document(json{{"id", id}});
    purged_ids.push_back(id);
    ++purged;
  }
  return json{{"purged", purged}, {"ids", std::move(purged_ids)}};
}

json Workspace::empty_trash() {
  require_writable();
  std::vector<std::string> trashed_ids;
  {
    Statement stmt(
        *db_,
        "SELECT id FROM documents WHERE deleted_at IS NULL "
        "AND trashed_at IS NOT NULL;");
    while (stmt.step_row()) trashed_ids.push_back(stmt.column_text(0));
  }
  for (const auto& id : trashed_ids) {
    purge_document(json{{"id", id}});
  }
  return json{{"purged", static_cast<int64_t>(trashed_ids.size())},
              {"ids", std::move(trashed_ids)}};
}

// ---------------------------------------------------------------------------
// Folders
// ---------------------------------------------------------------------------

json Workspace::list_folders() {
  Statement stmt(
      *db_,
      "SELECT id, name, parent_id, created_at FROM folders "
      "WHERE deleted_at IS NULL ORDER BY name COLLATE NOCASE ASC, id ASC;");
  json items = json::array();
  while (stmt.step_row()) {
    items.push_back(json{
        {"id", stmt.column_text(0)},
        {"name", stmt.column_text(1)},
        {"parentId",
         stmt.is_null(2) ? json(nullptr) : json(stmt.column_text(2))},
        {"createdAt", stmt.column_int64(3)},
    });
  }
  return json{{"items", std::move(items)}};
}

json Workspace::create_folder(const json& request) {
  require_writable();
  const std::string name =
      trim(require_string_field(request, "name", false));
  if (name.empty() || name.size() > 120) {
    throw CoreError("bad_request", "Folder name must be 1..120 bytes");
  }
  const auto parent = optional_string_field(request, "parentId");
  std::optional<std::string> clean_parent;
  if (parent && !parent->empty()) {
    if (!safe_id(*parent) || !find_folder(*parent)) {
      throw CoreError("folder_not_found", "Parent folder not found");
    }
    if (folder_depth(*parent) >= 3) {
      throw CoreError("folder_depth_limit", "Folder nesting limit reached");
    }
    clean_parent = *parent;
  }
  const std::string id = new_uuidv7();
  const int64_t now = now_ms();
  Transaction tx(*db_);
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
  Statement stmt(
      *db_,
      "INSERT INTO folders(id, name, parent_id, created_at, updated_at, hlc, "
      "local_seq, deleted_at) VALUES(?, ?, ?, ?, ?, ?, ?, NULL);");
  stmt.bind_text_static(1, id);
  stmt.bind_text_static(2, name);
  stmt.bind_text_optional(3, clean_parent);
  stmt.bind_int64(4, now);
  stmt.bind_int64(5, now);
  stmt.bind_text_static(6, stamp.hlc);
  stmt.bind_int64(7, stamp.local_seq);
  stmt.step_done();
  tx.commit();
  return json{{"id", id},
              {"name", name},
              {"parentId", clean_parent ? json(*clean_parent) : json(nullptr)},
              {"createdAt", now}};
}

json Workspace::rename_folder(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id) || !find_folder(id)) {
    throw CoreError("folder_not_found", "Folder not found");
  }
  const std::string name =
      trim(require_string_field(request, "name", false));
  if (name.empty() || name.size() > 120) {
    throw CoreError("bad_request", "Folder name must be 1..120 bytes");
  }
  Transaction tx(*db_);
  const int64_t now = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
  Statement stmt(
      *db_,
      "UPDATE folders SET name = ?, updated_at = ?, hlc = ?, local_seq = ? "
      "WHERE id = ?;");
  stmt.bind_text_static(1, name);
  stmt.bind_int64(2, now);
  stmt.bind_text_static(3, stamp.hlc);
  stmt.bind_int64(4, stamp.local_seq);
  stmt.bind_text_static(5, id);
  stmt.step_done();
  tx.commit();
  return json{{"id", id}, {"name", name}};
}

json Workspace::delete_folder(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id) || !find_folder(id)) {
    throw CoreError("folder_not_found", "Folder not found");
  }
  Transaction tx(*db_);
  const int64_t now = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
  // Detach children documents & sub-folders before tombstoning folder.
  {
    Statement d(*db_,
                "UPDATE documents SET folder_id = NULL, updated_at = ?, "
                "hlc = ?, local_seq = ? WHERE folder_id = ?;");
    d.bind_int64(1, now);
    d.bind_text_static(2, stamp.hlc);
    d.bind_int64(3, stamp.local_seq);
    d.bind_text_static(4, id);
    d.step_done();
  }
  {
    Statement f(*db_,
                "UPDATE folders SET parent_id = NULL, updated_at = ?, "
                "hlc = ?, local_seq = ? WHERE parent_id = ?;");
    f.bind_int64(1, now);
    f.bind_text_static(2, stamp.hlc);
    f.bind_int64(3, stamp.local_seq);
    f.bind_text_static(4, id);
    f.step_done();
  }
  {
    Statement del(*db_,
                  "UPDATE folders SET deleted_at = ?, updated_at = ?, hlc = ?, "
                  "local_seq = ? WHERE id = ?;");
    del.bind_int64(1, now);
    del.bind_int64(2, now);
    del.bind_text_static(3, stamp.hlc);
    del.bind_int64(4, stamp.local_seq);
    del.bind_text_static(5, id);
    del.step_done();
  }
  tx.commit();
  return json{{"id", id}, {"deleted", true}};
}

// ---------------------------------------------------------------------------
// Settings + Transparent First-Class Table Bridge (reading / bookmarks / cover)
// ---------------------------------------------------------------------------

json Workspace::get_setting(const json& request) {
  const std::string key = require_string_field(request, "key");
  if (!valid_setting_key(key)) {
    throw CoreError("bad_request", "Invalid setting key");
  }
  std::string doc_id;
  if (parse_scoped_setting_key(key, "cover.", doc_id)) {
    Statement stmt(*db_,
                   "SELECT cover_json FROM documents "
                   "WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
    stmt.bind_text_static(1, doc_id);
    if (!stmt.step_row() || stmt.is_null(0)) {
      return json{{"key", key}, {"value", nullptr}};
    }
    return json{{"key", key}, {"value", stmt.column_text(0)}};
  }
  if (parse_scoped_setting_key(key, "reading.", doc_id)) {
    Statement stmt(
        *db_,
        "SELECT page_index, anchor_json, scroll_offset, zoom, updated_at "
        "FROM reading_progress WHERE document_id = ? LIMIT 1;");
    stmt.bind_text_static(1, doc_id);
    if (!stmt.step_row()) {
      return json{{"key", key}, {"value", nullptr}};
    }
    // If anchor_json stores the original Dart JSON payload, return it verbatim;
    // otherwise synthesize standard reading progress JSON.
    if (!stmt.is_null(1)) {
      const std::string raw = stmt.column_text(1);
      if (!raw.empty() && raw.front() == '{') {
        return json{{"key", key}, {"value", raw}};
      }
    }
    json val{{"pageIndex", stmt.column_int(0)},
             {"scrollOffset", stmt.column_double(2)},
             {"zoom", stmt.column_double(3)},
             {"updatedAt", stmt.column_int64(4)}};
    return json{{"key", key}, {"value", val.dump()}};
  }
  if (parse_scoped_setting_key(key, "bookmarks.", doc_id)) {
    Statement stmt(
        *db_,
        "SELECT COALESCE(page_id, anchor_json, ''), label FROM bookmarks "
        "WHERE document_id = ? AND deleted_at IS NULL "
        "ORDER BY created_at ASC, rowid ASC;");
    stmt.bind_text_static(1, doc_id);
    json marks = json::array();
    while (stmt.step_row()) {
      const std::string pid = stmt.column_text(0);
      if (pid.empty()) continue;
      marks.push_back(json{{"p", pid}, {"label", stmt.column_text(1)}});
    }
    if (marks.empty()) return json{{"key", key}, {"value", nullptr}};
    return json{{"key", key},
                {"value", json{{"v", 1}, {"marks", std::move(marks)}}.dump()}};
  }

  Statement stmt(*db_, "SELECT value FROM settings WHERE key = ? LIMIT 1;");
  stmt.bind_text_static(1, key);
  if (!stmt.step_row()) {
    return json{{"key", key}, {"value", nullptr}};
  }
  return json{{"key", key}, {"value", stmt.column_text(0)}};
}

json Workspace::list_settings(const json& request) {
  const std::string prefix =
      optional_string_field(request, "prefix").value_or("");
  const int64_t limit = int64_field(request, "limit", 500, 1, 2000);
  const int64_t offset = int64_field(request, "offset", 0, 0, 1000000);

  json items = json::array();
  if (prefix == "cover.") {
    Statement stmt(
        *db_,
        "SELECT id, cover_json FROM documents "
        "WHERE deleted_at IS NULL AND cover_json IS NOT NULL "
        "ORDER BY id ASC LIMIT ? OFFSET ?;");
    stmt.bind_int64(1, limit + 1);
    stmt.bind_int64(2, offset);
    while (stmt.step_row()) {
      items.push_back(json{{"key", "cover." + stmt.column_text(0)},
                           {"value", stmt.column_text(1)}});
    }
    bool truncated = false;
    if (static_cast<int64_t>(items.size()) > limit) {
      items.erase(items.end() - 1);
      truncated = true;
    }
    return json{
        {"items", std::move(items)}, {"truncated", truncated}, {"hasMore", truncated}};
  }
  if (prefix == "reading.") {
    Statement stmt(
        *db_,
        "SELECT document_id, page_index, anchor_json, scroll_offset, zoom, "
        "updated_at FROM reading_progress ORDER BY document_id ASC LIMIT ? OFFSET ?;");
    stmt.bind_int64(1, limit + 1);
    stmt.bind_int64(2, offset);
    while (stmt.step_row()) {
      std::string val;
      if (!stmt.is_null(2) && !stmt.column_text_view(2).empty() &&
          stmt.column_text_view(2).front() == '{') {
        val = stmt.column_text(2);
      } else {
        val = json{{"pageIndex", stmt.column_int(1)},
                   {"scrollOffset", stmt.column_double(3)},
                   {"zoom", stmt.column_double(4)},
                   {"updatedAt", stmt.column_int64(5)}}
                  .dump();
      }
      items.push_back(json{{"key", "reading." + stmt.column_text(0)},
                           {"value", std::move(val)}});
    }
    bool truncated = false;
    if (static_cast<int64_t>(items.size()) > limit) {
      items.erase(items.end() - 1);
      truncated = true;
    }
    return json{
        {"items", std::move(items)}, {"truncated", truncated}, {"hasMore", truncated}};
  }
  if (prefix == "bookmarks.") {
    Statement dstmt(
        *db_,
        "SELECT DISTINCT document_id FROM bookmarks "
        "WHERE deleted_at IS NULL ORDER BY document_id ASC LIMIT ? OFFSET ?;");
    dstmt.bind_int64(1, limit + 1);
    dstmt.bind_int64(2, offset);
    Statement bstmt(
        *db_,
        "SELECT COALESCE(page_id, anchor_json, ''), label FROM bookmarks "
        "WHERE document_id = ? AND deleted_at IS NULL "
        "ORDER BY created_at ASC, rowid ASC;");
    while (dstmt.step_row()) {
      const std::string did = dstmt.column_text(0);
      bstmt.reset();
      bstmt.bind_text_static(1, did);
      json marks = json::array();
      while (bstmt.step_row()) {
        const std::string pid = bstmt.column_text(0);
        if (!pid.empty()) {
          marks.push_back(json{{"p", pid}, {"label", bstmt.column_text(1)}});
        }
      }
      if (!marks.empty()) {
        items.push_back(json{
            {"key", "bookmarks." + did},
            {"value", json{{"v", 1}, {"marks", std::move(marks)}}.dump()},
        });
      }
    }
    bool truncated = false;
    if (static_cast<int64_t>(items.size()) > limit) {
      items.erase(items.end() - 1);
      truncated = true;
    }
    return json{
        {"items", std::move(items)}, {"truncated", truncated}, {"hasMore", truncated}};
  }

  // Range query using PK index (beats substr() full scan!).
  if (prefix.empty()) {
    Statement stmt(*db_,
                   "SELECT key, value FROM settings ORDER BY key ASC "
                   "LIMIT ? OFFSET ?;");
    stmt.bind_int64(1, limit + 1);
    stmt.bind_int64(2, offset);
    while (stmt.step_row()) {
      items.push_back(
          json{{"key", stmt.column_text(0)}, {"value", stmt.column_text(1)}});
    }
  } else {
    std::string upper = prefix;
    while (!upper.empty() && static_cast<unsigned char>(upper.back()) == 0xFF) {
      upper.pop_back();
    }
    if (!upper.empty()) {
      upper.back() =
          static_cast<char>(static_cast<unsigned char>(upper.back()) + 1);
      Statement stmt(
          *db_,
          "SELECT key, value FROM settings WHERE key >= ? AND key < ? "
          "ORDER BY key ASC LIMIT ? OFFSET ?;");
      stmt.bind_text_static(1, prefix);
      stmt.bind_text_static(2, upper);
      stmt.bind_int64(3, limit + 1);
      stmt.bind_int64(4, offset);
      while (stmt.step_row()) {
        items.push_back(
            json{{"key", stmt.column_text(0)}, {"value", stmt.column_text(1)}});
      }
    } else {
      Statement stmt(
          *db_,
          "SELECT key, value FROM settings WHERE key >= ? "
          "ORDER BY key ASC LIMIT ? OFFSET ?;");
      stmt.bind_text_static(1, prefix);
      stmt.bind_int64(2, limit + 1);
      stmt.bind_int64(3, offset);
      while (stmt.step_row()) {
        items.push_back(
            json{{"key", stmt.column_text(0)}, {"value", stmt.column_text(1)}});
      }
    }
  }
  bool has_more = false;
  if (static_cast<int64_t>(items.size()) > limit) {
    items.erase(items.end() - 1);
    has_more = true;
  }
  return json{
      {"items", std::move(items)}, {"truncated", has_more}, {"hasMore", has_more}};
}

json Workspace::set_setting(const json& request) {
  require_writable();
  const std::string key = require_string_field(request, "key");
  if (!valid_setting_key(key)) {
    throw CoreError("bad_request", "Invalid setting key");
  }
  std::optional<std::string> val;
  if (request.contains("value") && !request["value"].is_null()) {
    val = require_string_field(request, "value", true);
  }

  std::string doc_id;
  if (parse_scoped_setting_key(key, "cover.", doc_id)) {
    if (!document_exists(doc_id)) {
      return json{{"key", key}, {"value", nullptr}};
    }
    Transaction tx(*db_);
    const int64_t now = now_ms();
    const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
    Statement upd(
        *db_,
        "UPDATE documents SET cover_json = ?, hlc = ?, local_seq = ? WHERE id = ?;");
    if (val && !val->empty()) upd.bind_text_static(1, *val);
    else upd.bind_null(1);
    upd.bind_text_static(2, stamp.hlc);
    upd.bind_int64(3, stamp.local_seq);
    upd.bind_text_static(4, doc_id);
    upd.step_done();
    tx.commit();
    return json{{"key", key}, {"value", val ? json(*val) : json(nullptr)}};
  }

  if (parse_scoped_setting_key(key, "reading.", doc_id)) {
    if (!document_exists(doc_id)) {
      return json{{"key", key}, {"value", nullptr}};
    }
    Transaction tx(*db_);
    if (!val || val->empty()) {
      Statement del(*db_, "DELETE FROM reading_progress WHERE document_id = ?;");
      del.bind_text_static(1, doc_id);
      del.step_done();
    } else {
      const json parsed = json::parse(*val, nullptr, false);
      int page_idx = 0;
      double scroll = 0.0;
      double zoom = 1.0;
      if (parsed.is_object()) {
        page_idx = parsed.value("pageIndex", 0);
        scroll = parsed.value("scrollOffset", 0.0);
        zoom = parsed.value("zoom", 1.0);
      }
      const int64_t now = now_ms();
      const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
      Statement ups(
          *db_,
          "INSERT INTO reading_progress(document_id, page_index, anchor_json, "
          "scroll_offset, zoom, updated_at, hlc, local_seq) "
          "VALUES(?, ?, ?, ?, ?, ?, ?, ?) "
          "ON CONFLICT(document_id) DO UPDATE SET "
          "page_index=excluded.page_index, anchor_json=excluded.anchor_json, "
          "scroll_offset=excluded.scroll_offset, zoom=excluded.zoom, "
          "updated_at=excluded.updated_at, hlc=excluded.hlc, "
          "local_seq=excluded.local_seq;");
      ups.bind_text_static(1, doc_id);
      ups.bind_int(2, page_idx);
      ups.bind_text_static(3, *val);
      ups.bind_double(4, scroll);
      ups.bind_double(5, zoom);
      ups.bind_int64(6, now);
      ups.bind_text_static(7, stamp.hlc);
      ups.bind_int64(8, stamp.local_seq);
      ups.step_done();
    }
    tx.commit();
    return json{{"key", key}, {"value", val ? json(*val) : json(nullptr)}};
  }

  if (parse_scoped_setting_key(key, "bookmarks.", doc_id)) {
    if (!document_exists(doc_id)) {
      return json{{"key", key}, {"value", nullptr}};
    }
    json parsed_bookmarks;
    const json* list_ptr = nullptr;
    bool legacy_noop = false;
    if (val && !val->empty()) {
      parsed_bookmarks = json::parse(*val, nullptr, false);
      if (parsed_bookmarks.is_array()) {
        list_ptr = &parsed_bookmarks;
      } else if (parsed_bookmarks.is_object() &&
                 parsed_bookmarks.contains("marks") &&
                 parsed_bookmarks["marks"].is_array()) {
        list_ptr = &parsed_bookmarks["marks"];
      } else if (parsed_bookmarks.is_discarded()) {
        // Legacy/coarse bookmark payloads may be plain opaque strings. Treat
        // non-JSON scalars as a no-op instead of rejecting or wiping marks.
        const auto first = val->find_first_not_of(" \t\r\n");
        if (first != std::string::npos &&
            ((*val)[first] == '{' || (*val)[first] == '[')) {
          throw CoreError("bad_request", "Invalid bookmarks setting value");
        }
        legacy_noop = true;
      } else {
        throw CoreError("bad_request", "Invalid bookmarks setting value");
      }
    }
    if (legacy_noop) {
      return json{{"key", key}, {"value", val ? json(*val) : json(nullptr)}};
    }
    Transaction tx(*db_);
    const int64_t now = now_ms();
    const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
    Statement clear(
        *db_,
        "UPDATE bookmarks SET deleted_at = ?, updated_at = ?, hlc = ?, "
        "local_seq = ? WHERE document_id = ? AND deleted_at IS NULL;");
    clear.bind_int64(1, now);
    clear.bind_int64(2, now);
    clear.bind_text_static(3, stamp.hlc);
    clear.bind_int64(4, stamp.local_seq);
    clear.bind_text_static(5, doc_id);
    clear.step_done();

    {
      if (list_ptr) {
        Statement chk_page(
            *db_,
            "SELECT 1 FROM pages WHERE id = ? AND document_id = ? LIMIT 1;");
        Statement chk_owner(
            *db_,
            "SELECT document_id FROM bookmarks WHERE id = ? LIMIT 1;");
        Statement ins(
            *db_,
            "INSERT INTO bookmarks(id, document_id, page_id, anchor_json, "
            "label, created_at, updated_at, hlc, local_seq, deleted_at) "
            "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, NULL) "
            "ON CONFLICT(id) DO UPDATE SET page_id=excluded.page_id, "
            "anchor_json=excluded.anchor_json, label=excluded.label, "
            "updated_at=excluded.updated_at, hlc=excluded.hlc, "
            "local_seq=excluded.local_seq, deleted_at=NULL;");
        int64_t ord = 0;
        for (const auto& bm : *list_ptr) {
          if (!bm.is_object()) continue;
          const std::string bid =
              (bm.contains("id") && bm["id"].is_string() &&
               safe_id(bm["id"].get<std::string>()))
                  ? bm["id"].get<std::string>()
                  : new_uuidv7();
          chk_owner.reset();
          chk_owner.bind_text_static(1, bid);
          if (chk_owner.step_row() && chk_owner.column_text(0) != doc_id) {
            throw CoreError("bad_request",
                            "Bookmark belongs to another document");
          }
          std::string raw_pid;
          if (bm.contains("p") && bm["p"].is_string()) {
            raw_pid = bm["p"].get<std::string>();
          } else if (bm.contains("pageId") && bm["pageId"].is_string()) {
            raw_pid = bm["pageId"].get<std::string>();
          }
          std::optional<std::string> pid;
          std::optional<std::string> anchor;
          if (!raw_pid.empty()) {
            chk_page.reset();
            chk_page.bind_text_static(1, raw_pid);
            chk_page.bind_text_static(2, doc_id);
            if (chk_page.step_row()) {
              pid = raw_pid;
            } else {
              anchor = raw_pid;
            }
          }
          if (!anchor && bm.contains("anchorJson") &&
              bm["anchorJson"].is_string()) {
            anchor = bm["anchorJson"].get<std::string>();
          }
          ins.reset();
          ins.bind_text_static(1, bid);
          ins.bind_text_static(2, doc_id);
          ins.bind_text_optional(3, pid);
          ins.bind_text_optional(4, anchor);
          ins.bind_text(5, bm.value("label", ""));
          ins.bind_int64(6, bm.value("createdAt", now + ord));
          ins.bind_int64(7, now);
          ins.bind_text_static(8, stamp.hlc);
          ins.bind_int64(9, stamp.local_seq);
          ins.step_done();
          ++ord;
        }
      }
    }
    tx.commit();
    return json{{"key", key}, {"value", val ? json(*val) : json(nullptr)}};
  }

  Transaction tx(*db_);
  const int64_t now = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
  if (!val) {
    Statement del(*db_, "DELETE FROM settings WHERE key = ?;");
    del.bind_text_static(1, key);
    del.step_done();
  } else {
    const bool syncable = optional_bool_field(request, "syncable", true);
    Statement ups(
        *db_,
        "INSERT INTO settings(key, value, syncable, updated_at, hlc, local_seq) "
        "VALUES(?, ?, ?, ?, ?, ?) "
        "ON CONFLICT(key) DO UPDATE SET value=excluded.value, "
        "syncable=excluded.syncable, updated_at=excluded.updated_at, "
        "hlc=excluded.hlc, local_seq=excluded.local_seq;");
    ups.bind_text_static(1, key);
    ups.bind_text_static(2, *val);
    ups.bind_int(3, syncable ? 1 : 0);
    ups.bind_int64(4, now);
    ups.bind_text_static(5, stamp.hlc);
    ups.bind_int64(6, stamp.local_seq);
    ups.step_done();
  }
  tx.commit();
  return json{{"key", key}, {"value", val ? json(*val) : json(nullptr)}};
}

// ---------------------------------------------------------------------------
// First-Class Bookmark, Reading Progress & Cover Ops
// ---------------------------------------------------------------------------

json Workspace::list_bookmarks(const json& request) {
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
  Statement stmt(
      *db_,
      "SELECT id, page_id, anchor_json, label, created_at, updated_at "
      "FROM bookmarks WHERE document_id = ? AND deleted_at IS NULL "
      "ORDER BY created_at ASC;");
  stmt.bind_text_static(1, doc_id);
  json items = json::array();
  while (stmt.step_row()) {
    items.push_back(json{
        {"id", stmt.column_text(0)},
        {"pageId",
         stmt.is_null(1) ? json(nullptr) : json(stmt.column_text(1))},
        {"anchorJson",
         stmt.is_null(2) ? json(nullptr) : json(stmt.column_text(2))},
        {"label", stmt.column_text(3)},
        {"createdAt", stmt.column_int64(4)},
        {"updatedAt", stmt.column_int64(5)},
    });
  }
  return json{{"items", std::move(items)}};
}

json Workspace::upsert_bookmark(const json& request) {
  require_writable();
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id) || !document_exists(doc_id)) {
    throw CoreError("document_not_found", "Document not found");
  }
  const std::string id =
      optional_string_field(request, "id").value_or(new_uuidv7());
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid bookmark id");
  const auto page_id = optional_string_field(request, "pageId");
  const auto anchor = optional_string_field(request, "anchorJson");
  const std::string label =
      optional_string_field(request, "label").value_or("");
  if (page_id && !page_id->empty()) {
    if (!safe_id(*page_id)) {
      throw CoreError("bad_request", "Invalid bookmark pageId");
    }
    Statement page_owner(
        *db_, "SELECT 1 FROM pages WHERE id = ? AND document_id = ? LIMIT 1;");
    page_owner.bind_text_static(1, *page_id);
    page_owner.bind_text_static(2, doc_id);
    if (!page_owner.step_row()) {
      throw CoreError("bad_request", "Bookmark page does not belong to document");
    }
  }
  {
    Statement existing(*db_,
                       "SELECT document_id FROM bookmarks WHERE id = ? LIMIT 1;");
    existing.bind_text_static(1, id);
    if (existing.step_row() && existing.column_text(0) != doc_id) {
      throw CoreError("bad_request", "Bookmark id belongs to another document");
    }
  }

  Transaction tx(*db_);
  const int64_t now = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
  Statement ups(
      *db_,
      "INSERT INTO bookmarks(id, document_id, page_id, anchor_json, label, "
      "created_at, updated_at, hlc, local_seq, deleted_at) "
      "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, NULL) "
      "ON CONFLICT(id) DO UPDATE SET page_id=excluded.page_id, "
      "anchor_json=excluded.anchor_json, label=excluded.label, "
      "updated_at=excluded.updated_at, hlc=excluded.hlc, "
      "local_seq=excluded.local_seq, deleted_at=NULL;");
  ups.bind_text_static(1, id);
  ups.bind_text_static(2, doc_id);
  ups.bind_text_optional(3, page_id);
  ups.bind_text_optional(4, anchor);
  ups.bind_text_static(5, label);
  ups.bind_int64(6, now);
  ups.bind_int64(7, now);
  ups.bind_text_static(8, stamp.hlc);
  ups.bind_int64(9, stamp.local_seq);
  ups.step_done();
  tx.commit();
  return json{{"id", id},
              {"documentId", doc_id},
              {"pageId", page_id ? json(*page_id) : json(nullptr)},
              {"anchorJson", anchor ? json(*anchor) : json(nullptr)},
              {"label", label},
              {"updatedAt", now}};
}

json Workspace::delete_bookmark(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid bookmark id");
  Transaction tx(*db_);
  const int64_t now = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
  Statement del(
      *db_,
      "UPDATE bookmarks SET deleted_at = ?, updated_at = ?, hlc = ?, "
      "local_seq = ? WHERE id = ?;");
  del.bind_int64(1, now);
  del.bind_int64(2, now);
  del.bind_text_static(3, stamp.hlc);
  del.bind_int64(4, stamp.local_seq);
  del.bind_text_static(5, id);
  del.step_done();
  tx.commit();
  return json{{"id", id}, {"deleted", true}};
}

json Workspace::get_reading_progress(const json& request) {
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
  Statement stmt(
      *db_,
      "SELECT page_index, anchor_json, scroll_offset, zoom, updated_at "
      "FROM reading_progress WHERE document_id = ? LIMIT 1;");
  stmt.bind_text_static(1, doc_id);
  if (!stmt.step_row()) {
    return json{{"progress", nullptr}};
  }
  return json{
      {"progress",
       {{"documentId", doc_id},
        {"pageIndex", stmt.column_int(0)},
        {"anchorJson",
         stmt.is_null(1) ? json(nullptr) : json(stmt.column_text(1))},
        {"scrollOffset", stmt.column_double(2)},
        {"zoom", stmt.column_double(3)},
        {"updatedAt", stmt.column_int64(4)}}},
  };
}

json Workspace::set_reading_progress(const json& request) {
  require_writable();
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id) || !document_exists(doc_id)) {
    throw CoreError("document_not_found", "Document not found");
  }
  const int page_index = static_cast<int>(
      int64_field(request, "pageIndex", 0, 0, std::numeric_limits<int>::max()));
  const auto anchor = optional_string_field(request, "anchorJson");
  const double scroll_offset =
      optional_number_field(request, "scrollOffset").value_or(0.0);
  const double zoom = optional_number_field(request, "zoom").value_or(1.0);

  Transaction tx(*db_);
  const int64_t now = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
  Statement ups(
      *db_,
      "INSERT INTO reading_progress(document_id, page_index, anchor_json, "
      "scroll_offset, zoom, updated_at, hlc, local_seq) "
      "VALUES(?, ?, ?, ?, ?, ?, ?, ?) "
      "ON CONFLICT(document_id) DO UPDATE SET "
      "page_index=excluded.page_index, anchor_json=excluded.anchor_json, "
      "scroll_offset=excluded.scroll_offset, zoom=excluded.zoom, "
      "updated_at=excluded.updated_at, hlc=excluded.hlc, "
      "local_seq=excluded.local_seq;");
  ups.bind_text_static(1, doc_id);
  ups.bind_int(2, page_index);
  ups.bind_text_optional(3, anchor);
  ups.bind_double(4, scroll_offset);
  ups.bind_double(5, zoom);
  ups.bind_int64(6, now);
  ups.bind_text_static(7, stamp.hlc);
  ups.bind_int64(8, stamp.local_seq);
  ups.step_done();
  tx.commit();
  return json{{"updatedAt", now}};
}

json Workspace::set_document_cover(const json& request) {
  require_writable();
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id) || !document_exists(doc_id)) {
    throw CoreError("document_not_found", "Document not found");
  }
  std::optional<std::string> cover;
  if (request.contains("cover") && !request["cover"].is_null()) {
    cover = request["cover"].is_string() ? request["cover"].get<std::string>()
                                         : request["cover"].dump();
  }
  Transaction tx(*db_);
  const int64_t now = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
  Statement upd(
      *db_,
      "UPDATE documents SET cover_json = ?, hlc = ?, local_seq = ? WHERE id = ?;");
  upd.bind_text_optional(1, cover);
  upd.bind_text_static(2, stamp.hlc);
  upd.bind_int64(3, stamp.local_seq);
  upd.bind_text_static(4, doc_id);
  upd.step_done();
  tx.commit();
  return json{{"documentId", doc_id}, {"updatedAt", now}};
}

json Workspace::statistics() {
  Statement stmt(
      *db_,
      "SELECT "
      "SUM(CASE WHEN trashed_at IS NULL THEN 1 ELSE 0 END), "
      "SUM(CASE WHEN trashed_at IS NULL AND favorite = 1 THEN 1 ELSE 0 END), "
      "SUM(CASE WHEN trashed_at IS NOT NULL THEN 1 ELSE 0 END), "
      "SUM(CASE WHEN trashed_at IS NULL AND kind = 'book' THEN 1 ELSE 0 END), "
      "SUM(CASE WHEN trashed_at IS NULL THEN page_count ELSE 0 END) "
      "FROM documents WHERE deleted_at IS NULL;");
  stmt.step_row();
  const int64_t total = stmt.is_null(0) ? 0 : stmt.column_int64(0);
  const int64_t favorites = stmt.is_null(1) ? 0 : stmt.column_int64(1);
  const int64_t trash = stmt.is_null(2) ? 0 : stmt.column_int64(2);
  const int64_t books = stmt.is_null(3) ? 0 : stmt.column_int64(3);
  const int64_t pages = stmt.is_null(4) ? 0 : stmt.column_int64(4);
  Statement bstmt(
      *db_,
      "SELECT COUNT(*), COALESCE(SUM(size), 0) FROM blobs "
      "WHERE local_state = 'local';");
  bstmt.step_row();
  return json{
      {"documents", total},
      {"favorites", favorites},
      {"trash", trash},
      {"books", books},
      {"notes", total - books},
      {"pages", pages},
      {"localBlobs", bstmt.column_int64(0)},
      {"localBlobBytes", bstmt.column_int64(1)},
  };
}

// ---------------------------------------------------------------------------
// Blob / Asset & Package Ops
// ---------------------------------------------------------------------------

json Workspace::add_asset_file(const json& request) {
  require_writable();
  const auto doc_id = optional_string_field(request, "documentId");
  if (doc_id && !doc_id->empty() && !safe_id(*doc_id)) {
    throw CoreError("bad_request", "Invalid documentId");
  }
  const std::string source = require_path_field(request, "sourcePath");
  const std::string name =
      optional_string_field(request, "name")
          .value_or(fs::path(source).filename().string());
  const std::string mime =
      optional_string_field(request, "mime")
          .value_or("application/octet-stream");
  std::string kind = optional_string_field(request, "kind").value_or("");
  if (kind.empty() || !BlobStore::is_valid_kind(kind)) {
    kind = BlobStore::infer_kind(mime, name);
  }
  StagedBlob staged = blobs_.stage_file_to_temp(fs::path(source), kind);
  TempPath staged_guard(staged.temp_path);

  Transaction tx(*db_);
  BlobStore::PublishRollback blob_rollback;
  const BlobRecord rec = blobs_.adopt_temp_file(
      *db_, staged.temp_path, staged.sha256, staged.size, mime, kind, false,
      &blob_rollback);
  staged_guard.release();
  tx.commit();
  blob_rollback.disarm();
  return json{
      {"id", rec.sha256},
      {"sha256", rec.sha256},
      {"name", name},
      {"mime", rec.mime},
      {"kind", rec.kind},
      {"size", rec.size},
      {"deduplicated", rec.deduplicated},
  };
}

json Workspace::extract_asset(const json& request) {
  const std::string asset_id = require_string_field(request, "assetId");
  const std::string target = require_path_field(request, "targetPath");
  const bool overwrite = optional_bool_field(request, "overwrite", false);
  if (path_is_workspace_internal(fs::path(target), root_)) {
    throw CoreError("bad_request",
                    "Extraction destination cannot target workspace internal files");
  }
  const auto rec = blobs_.get_record(*db_, asset_id);
  const int64_t size =
      blobs_.extract_to_file(*db_, asset_id, fs::path(target), overwrite);
  blobs_.touch_access(*db_, asset_id, read_only_);
  return json{{"path", target},
              {"size", size},
              {"mime", rec ? rec->mime : std::string("application/octet-stream")}};
}

json Workspace::asset_info(const json& request) {
  const std::string asset_id = require_string_field(request, "assetId");
  const auto rec = blobs_.get_record(*db_, asset_id);
  if (!rec) throw CoreError("asset_not_found", "Asset not found");
  return json{
      {"id", rec->sha256},
      {"sha256", rec->sha256},
      {"mime", rec->mime},
      {"kind", rec->kind},
      {"size", rec->size},
      {"localState", rec->local_state},
      {"pinned", rec->pinned},
  };
}

json Workspace::list_assets(const json& request) {
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id) || !document_exists(doc_id)) {
    throw CoreError("document_not_found", "Document not found");
  }
  struct AssetAgg {
    std::string sha;
    std::string name;
    std::string mime;
    std::string kind;
    int64_t size = 0;
    json references = json::array();
  };
  std::vector<std::string> order;
  std::unordered_map<std::string, AssetAgg> by_sha;

  Statement stmt(
      *db_,
      "SELECT e.blob_sha256, b.size, b.mime, b.kind, e.plain_text, "
      "p.page_index, e.id, e.layer_id, e.kind "
      "FROM elements e "
      "JOIN blobs b ON b.sha256 = e.blob_sha256 "
      "JOIN pages p ON p.id = e.page_id "
      "WHERE e.document_id = ? AND e.deleted_at IS NULL "
      "  AND p.deleted_at IS NULL AND e.blob_sha256 IS NOT NULL "
      "ORDER BY p.page_index ASC, e.element_index ASC;");
  stmt.bind_text_static(1, doc_id);
  while (stmt.step_row()) {
    const std::string sha = stmt.column_text(0);
    auto it = by_sha.find(sha);
    if (it == by_sha.end()) {
      order.push_back(sha);
      it = by_sha
               .emplace(sha, AssetAgg{sha, stmt.column_text(4),
                                      stmt.column_text(2), stmt.column_text(3),
                                      stmt.column_int64(1), json::array()})
               .first;
    }
    it->second.references.push_back(json{
        {"pageIndex", stmt.column_int(5)},
        {"elementId", stmt.column_text(6)},
        {"layerId", stmt.column_text(7)},
        {"type", stmt.column_text(8)},
    });
  }

  if (table_exists(*db_, "outline_page_blobs") &&
      table_exists(*db_, "outline_pages")) {
    Statement os(
        *db_,
        "SELECT opb.blob_sha256, b.size, b.mime, b.kind, op.id, op.title, "
        "opb.kind "
        "FROM outline_page_blobs opb "
        "JOIN blobs b ON b.sha256 = opb.blob_sha256 "
        "JOIN outline_pages op ON op.id = opb.page_id "
        "WHERE opb.document_id = ? AND op.deleted_at IS NULL "
        "ORDER BY op.created_at ASC, opb.blob_sha256 ASC;");
    os.bind_text_static(1, doc_id);
    while (os.step_row()) {
      const std::string sha = os.column_text(0);
      auto it = by_sha.find(sha);
      if (it == by_sha.end()) {
        order.push_back(sha);
        it = by_sha
                 .emplace(sha, AssetAgg{sha, os.column_text(5),
                                        os.column_text(2), os.column_text(3),
                                        os.column_int64(1), json::array()})
                 .first;
      }
      it->second.references.push_back(json{
          {"outlinePageId", os.column_text(4)},
          {"outlinePageTitle", os.column_text(5)},
          {"type", os.column_text(6)},
      });
    }
  }

  json assets = json::array();
  for (const auto& sha : order) {
    auto& a = by_sha[sha];
    const int64_t ref_count = static_cast<int64_t>(a.references.size());
    assets.push_back(json{
        {"id", a.sha},
        {"name", a.name},
        {"mime", a.mime},
        {"kind", a.kind},
        {"size", a.size},
        {"referenced", ref_count > 0},
        {"referenceCount", ref_count},
        {"references", std::move(a.references)},
    });
  }
  return json{{"assets", std::move(assets)}};
}

json Workspace::delete_asset(const json& request) {
  require_writable();
  const std::string asset_id = require_string_field(request, "assetId");
  if (!Sha256::is_valid_hex(asset_id)) {
    throw CoreError("bad_request", "Invalid asset SHA-256 id");
  }
  Transaction tx(*db_);
  if (!blobs_.get_record(*db_, asset_id)) {
    throw CoreError("asset_not_found", "Asset not found");
  }
  // Check references atomically inside BEGIN IMMEDIATE transaction!
  const bool has_opb = table_exists(*db_, "outline_page_blobs");
  Statement ref_chk(
      *db_,
      has_opb
          ? "SELECT "
            "(SELECT COUNT(*) FROM documents WHERE source_blob = ?) + "
            "(SELECT COUNT(*) FROM elements WHERE blob_sha256 = ?) + "
            "(SELECT COUNT(*) FROM memo_attachments WHERE blob_sha256 = ?) + "
            "(SELECT COUNT(*) FROM outline_page_blobs WHERE blob_sha256 = ?);"
          : "SELECT "
            "(SELECT COUNT(*) FROM documents WHERE source_blob = ?) + "
            "(SELECT COUNT(*) FROM elements WHERE blob_sha256 = ?) + "
            "(SELECT COUNT(*) FROM memo_attachments WHERE blob_sha256 = ?);");
  ref_chk.bind_text_static(1, asset_id);
  ref_chk.bind_text_static(2, asset_id);
  ref_chk.bind_text_static(3, asset_id);
  if (has_opb) ref_chk.bind_text_static(4, asset_id);
  ref_chk.step_row();
  const auto audio_refs = BlobStore::collect_audio_note_blob_refs(*db_);
  if (ref_chk.column_int64(0) > 0 ||
      audio_refs.find(asset_id) != audio_refs.end()) {
    throw CoreError("asset_in_use",
                    "Asset is still referenced by one or more items");
  }
  Statement del(*db_, "DELETE FROM blobs WHERE sha256 = ?;");
  del.bind_text_static(1, asset_id);
  del.step_done();
  const fs::path asset_path = blobs_.path_for(asset_id);
  tx.commit();
  remove_path_quietly(asset_path);
  return json{{"id", asset_id}, {"deleted", true}};
}

json Workspace::gc_blobs(const json& request) {
  require_writable();
  const int64_t grace_ms =
      int64_field(request, "graceMs", 0, 0, 365ll * 24 * 3600 * 1000);
  Transaction tx(*db_);
  std::vector<fs::path> deferred_unlinks;
  const BlobGcStats st =
      blobs_.gc_orphans(*db_, grace_ms, &deferred_unlinks);
  tx.commit();
  BlobStore::remove_deferred_unlinks(deferred_unlinks);
  return json{{"removedCount", st.removed_count},
              {"reclaimedBytes", st.reclaimed_bytes}};
}

json Workspace::evict_blobs_lru(const json& request) {
  require_writable();
  const int64_t target_bytes =
      int64_field(request, "targetFreeBytes", 0, 0, 100ll * 1024 * 1024 * 1024);
  Transaction tx(*db_);
  std::vector<fs::path> deferred_unlinks;
  const BlobGcStats st =
      blobs_.evict_lru(*db_, target_bytes, &deferred_unlinks);
  tx.commit();
  BlobStore::remove_deferred_unlinks(deferred_unlinks);
  return json{{"evictedCount", st.removed_count},
              {"reclaimedBytes", st.reclaimed_bytes}};
}

json Workspace::export_document(const json& request) {
  const auto doc_id_opt = optional_string_field(request, "documentId");
  const std::string doc_id = doc_id_opt && !doc_id_opt->empty()
                                 ? *doc_id_opt
                                 : require_string_field(request, "id");
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
  const std::string target = require_path_field(request, "targetPath");
  const bool overwrite = optional_bool_field(request, "overwrite", false);
  const std::string cancel =
      optional_path_field(request, "cancelPath").value_or("");
  if (path_is_workspace_internal(fs::path(target), root_)) {
    throw CoreError("bad_request",
                    "Export destination cannot target workspace internal files");
  }
  const auto cancel_fn = [cancel]() {
    return !cancel.empty() && path_exists_fast(cancel.c_str());
  };
  const auto res = export_document_package(*db_, blobs_, doc_id,
                                           fs::path(target), overwrite,
                                           cancel_fn);
  return json{{"path", res.path},
              {"size", res.size},
              {"blobCount", res.blob_count}};
}

json Workspace::import_document(const json& request) {
  require_writable();
  const std::string source = require_path_field(request, "sourcePath");
  const auto folder = optional_string_field(request, "folderId");
  std::optional<std::string> clean_folder;
  if (folder && !folder->empty()) {
    if (!safe_id(*folder) || !find_folder(*folder)) {
      throw CoreError("folder_not_found", "Folder not found");
    }
    clean_folder = *folder;
  }
  const std::string cancel =
      optional_path_field(request, "cancelPath").value_or("");
  const auto cancel_fn = [cancel]() {
    return !cancel.empty() && path_exists_fast(cancel.c_str());
  };
  return import_document_package(*db_, blobs_, sync_, fs::path(source),
                                 clean_folder, cancel_fn);
}

json Workspace::export_markdown(const json& request) {
  for (const auto& [key, _] : request.items()) {
    if (key != "op" && key != "documentId" && key != "targetPath" &&
        key != "overwrite") {
      throw CoreError("bad_request", "Unexpected request field: " + key);
    }
  }
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
  const std::string target = require_path_field(request, "targetPath");
  const bool overwrite = optional_bool_field(request, "overwrite", false);
  const fs::path target_path(target);
  if (path_is_workspace_internal(target_path, root_)) {
    throw CoreError("bad_request",
                    "Export destination cannot target workspace internal files");
  }
  validate_export_target(target_path, overwrite);

  const fs::path parent =
      target_path.parent_path().empty() ? fs::path(".") : target_path.parent_path();
  const fs::path temp =
      parent / (target_path.filename().string() + ".tmp-" + new_uuidv7());

  const int64_t size = write_markdown_notes_export(*db_, doc_id, temp);
  TempPath guard(temp);
  std::string err;
  const PublishStatus pub = publish_temp_file(temp, target_path, overwrite, err);
  if (pub == PublishStatus::kExists) {
    throw CoreError("target_exists", "Target file already exists");
  }
  if (pub != PublishStatus::kOk) {
    throw CoreError("storage_export_failed",
                    "Unable to publish Markdown export: " + err);
  }
  guard.release();
  return json{{"path", target}, {"size", size}};
}

// ---------------------------------------------------------------------------
// Workspace Health, Maintenance & Unified ZIP64 Vault Backup/Restore
// ---------------------------------------------------------------------------

json Workspace::get_workspace_health() {
  std::vector<std::string> integrity;
  bool ok = true;
  bool repaired_search_index = false;
  const auto run_quick_check = [&]() {
    integrity.clear();
    ok = true;
    Statement qc(*db_, "PRAGMA quick_check(10);");
    while (qc.step_row()) {
      const std::string msg = qc.column_text(0);
      integrity.push_back(msg);
      if (msg != "ok") ok = false;
    }
    if (integrity.empty()) ok = false;
  };
  run_quick_check();
  // The FTS5 table is purely derived data (rebuilt from documents/pages/
  // memos/todos), so an inconsistent inverted index is repaired in place
  // instead of being reported as a corrupt library.
  if (!ok && !read_only_) {
    bool only_fts = true;
    for (const auto& msg : integrity) {
      if (msg != "ok" && msg.find("FTS5 table") == std::string::npos) {
        only_fts = false;
      }
    }
    if (only_fts) {
      try {
        Transaction tx(*db_);
        recreate_search_index(*db_);
        tx.commit();
        repaired_search_index = true;
        run_quick_check();
      } catch (const std::exception&) {
        // Keep the original findings if the repair itself fails.
        run_quick_check();
      }
    }
  }

  const int64_t db_bytes = file_size_or_zero(workspace_path_);
  const int64_t wal_bytes =
      file_size_or_zero(fs::path(workspace_path_.string() + "-wal")) +
      file_size_or_zero(fs::path(workspace_path_.string() + "-shm"));

  int64_t books = 0, notes = 0, trash = 0, memos = 0, todos = 0;
  int64_t book_blob_bytes = 0, other_blob_bytes = 0, missing_blobs = 0;

  {
    Statement s(*db_,
                "SELECT kind, trashed_at FROM documents WHERE deleted_at IS NULL;");
    while (s.step_row()) {
      if (!s.is_null(1)) ++trash;
      else if (s.column_text_view(0) == "book") ++books;
      else ++notes;
    }
  }
  {
    Statement s(*db_, "SELECT COUNT(*) FROM memos WHERE deleted_at IS NULL;");
    if (s.step_row()) memos = s.column_int64(0);
  }
  {
    Statement s(*db_, "SELECT COUNT(*) FROM todo_items WHERE deleted_at IS NULL;");
    if (s.step_row()) todos = s.column_int64(0);
  }
  {
    Statement s(*db_,
                "SELECT sha256, kind, size FROM blobs WHERE local_state = 'local';");
    while (s.step_row()) {
      const std::string sha = s.column_text(0);
      const std::string kind = s.column_text(1);
      const int64_t sz = s.column_int64(2);
      if (!blobs_.has_local_file(sha)) {
        ++missing_blobs;
        ok = false;
        integrity.push_back("missing local blob: " + sha);
      }
      if (kind == "book_pdf" || kind == "book_epub") book_blob_bytes += sz;
      else other_blob_bytes += sz;
    }
  }

  const int64_t schema_ver = pragma_int(*db_, "user_version");
  const int64_t effective_ver =
      (schema_ver > 0) ? schema_ver : kWorkspaceSchemaVNext;
  return json{
      {"ok", ok},
      {"integrityMessages", integrity},
      {"repairedSearchIndex", repaired_search_index},
      {"schemaVersion", effective_ver},
      {"orphanDocumentFiles", missing_blobs},
      {"counts",
       {{"documents", books + notes},
        {"books", books},
        {"notes", notes},
        {"trash", trash},
        {"memos", memos},
        {"todos", todos}}},
      {"bytes",
       {{"catalogDb", db_bytes},
        {"catalogWal", wal_bytes},
        {"booksTotal", book_blob_bytes},
        {"notesTotal", other_blob_bytes},
        {"documentsTotal", book_blob_bytes + other_blob_bytes}}},
  };
}

json Workspace::publish_temp_file_op(const json& request) {
  const std::string source = require_path_field(request, "tempPath");
  const std::string target = require_path_field(request, "targetPath");
  const bool overwrite = optional_bool_field(request, "overwrite", false);
  const fs::path src_path(source);
  const fs::path dst_path(target);
  if (path_is_workspace_internal(src_path, root_)) {
    throw CoreError("invalid_path",
                    "Temporary path must not be inside workspace storage");
  }
  if (path_is_workspace_internal(dst_path, root_)) {
    throw CoreError("invalid_path",
                    "Target path must not be inside workspace storage");
  }
  std::string err;
  const PublishStatus status =
      publish_temp_file(src_path, dst_path, overwrite, err);
  if (status == PublishStatus::kExists) {
    throw CoreError("target_exists", "Target file already exists");
  }
  if (status != PublishStatus::kOk) {
    throw CoreError("storage_export_failed",
                    "Unable to publish file: " + err);
  }
  return json{{"ok", true}, {"path", target}};
}

json Workspace::optimize_workspace() {
  require_writable();
  const fs::path wal_path(workspace_path_.string() + "-wal");
  const int64_t before_wal = file_size_or_zero(wal_path);

  BlobGcStats gc;
  {
    std::vector<fs::path> deferred_unlinks;
    Transaction tx(*db_);
    // Use a 5-minute grace window so concurrent uploads from other workers
    // that have not yet been linked into a document/memo are never deleted.
    gc = blobs_.gc_orphans(*db_, 300000, &deferred_unlinks);
    tx.commit();
    BlobStore::remove_deferred_unlinks(deferred_unlinks);
  }
  // Only remove stale temp files (>1h old) during live optimize.
  blobs_.cleanup_tmp_dir(3600000);

  int checkpoint_busy = 0;
  {
    Statement cp(*db_, "PRAGMA wal_checkpoint(TRUNCATE);");
    if (cp.step_row()) checkpoint_busy = cp.column_int(0);
  }
  db_->exec("PRAGMA optimize;");
  const int64_t after_wal = file_size_or_zero(wal_path);
  const int64_t reclaimed =
      (before_wal > after_wal ? (before_wal - after_wal) : 0) +
      gc.reclaimed_bytes;
  return json{
      {"ok", checkpoint_busy == 0},
      {"busy", checkpoint_busy != 0},
      {"beforeWalBytes", before_wal},
      {"afterWalBytes", after_wal},
      {"reclaimedBytes", reclaimed},
      {"gcRemovedBlobs", gc.removed_count},
  };
}

json Workspace::export_workspace_backup(const json& request) {
  for (const auto& [key, _] : request.items()) {
    if (key != "op" && key != "targetPath" && key != "overwrite" &&
        key != "progressPath" && key != "cancelPath") {
      throw CoreError("bad_request", "Unexpected request field: " + key);
    }
  }
  const std::string target = require_path_field(request, "targetPath");
  const bool overwrite = optional_bool_field(request, "overwrite", false);
  const std::string progress =
      optional_path_field(request, "progressPath").value_or("");
  const std::string cancel =
      optional_path_field(request, "cancelPath").value_or("");
  const fs::path target_path(target);
  if (path_is_within_root(target_path, root_)) {
    throw CoreError("bad_request",
                    "Backup destination cannot be inside the active workspace");
  }
  if (!progress.empty() &&
      path_is_workspace_internal(fs::path(progress), root_)) {
    throw CoreError("bad_request",
                    "Progress path cannot target workspace internal files");
  }
  validate_export_target(target_path, overwrite);

  const fs::path temp =
      fs::path(target_path.string() + ".tmp-" + new_uuidv7());
  TempPath guard(temp);
  const auto cancel_fn = [cancel]() {
    return !cancel.empty() && path_exists_fast(cancel.c_str());
  };
  const auto stats =
      write_vault_backup_file(*db_, blobs_, temp, progress, cancel_fn);

  std::string pub_msg;
  const auto status = publish_temp_file(temp, target_path, overwrite, pub_msg);
  if (status == PublishStatus::kExists) {
    throw CoreError("target_exists", pub_msg);
  }
  if (status != PublishStatus::kOk) {
    throw CoreError("storage_export_failed", pub_msg);
  }
  guard.release();

  return json{
      {"path", target},
      {"size", stats.size},
      {"documentCount", stats.document_count},
      {"blobCount", stats.blob_count},
      {"entryCount", stats.entry_count},
  };
}

json Workspace::inspect_workspace_backup(const json& request) {
  for (const auto& [key, _] : request.items()) {
    if (key != "op" && key != "sourcePath" && key != "cancelPath") {
      throw CoreError("bad_request", "Unexpected request field: " + key);
    }
  }
  const std::string source = require_path_field(request, "sourcePath");
  const std::string cancel =
      optional_path_field(request, "cancelPath").value_or("");
  const auto cancel_fn = [cancel]() {
    return !cancel.empty() && path_exists_fast(cancel.c_str());
  };
  const auto info = inspect_vault_backup_file(fs::path(source), cancel_fn);
  json entries = json::array();
  for (const auto& e : info.entries) {
    entries.push_back(json{
        {"kind", e.kind},
        {"name", e.name},
        {"size", e.size},
        {"sha256", e.sha256},
    });
  }
  return json{
      {"valid", info.valid},
      {"version", info.version},
      {"schemaVersion", info.schema_version},
      {"createdAtMs", info.created_at_ms},
      {"documentCount", info.document_count},
      {"blobCount", info.blob_count},
      {"totalBytes", info.total_bytes},
      {"entries", std::move(entries)},
      {"error", info.valid ? json(nullptr) : json(info.error_message)},
  };
}

json Workspace::restore_workspace_backup(const json& request) {
  require_writable();
  for (const auto& [key, _] : request.items()) {
    if (key != "op" && key != "sourcePath" && key != "progressPath" &&
        key != "cancelPath") {
      throw CoreError("bad_request", "Unexpected request field: " + key);
    }
  }
  const std::string source = require_path_field(request, "sourcePath");
  const std::string progress =
      optional_path_field(request, "progressPath").value_or("");
  const std::string cancel =
      optional_path_field(request, "cancelPath").value_or("");
  const fs::path source_path(source);
  if (path_is_within_root(source_path, root_)) {
    throw CoreError("bad_request",
                    "Backup source file cannot live inside the active workspace");
  }
  if (!progress.empty() &&
      path_is_workspace_internal(fs::path(progress), root_)) {
    throw CoreError("bad_request",
                    "Progress path cannot target workspace internal files");
  }
  const auto cancel_fn = [cancel]() {
    return !cancel.empty() && path_exists_fast(cancel.c_str());
  };

  // 1. Extract & verify EVERY entry (SHA-256 + quick_check + blob completeness)
  //    in staging BEFORE touching the live workspace!
  const fs::path staging_dir = blobs_.tmp_dir() / ("restore-" + new_uuidv7());
  TempPath staging_guard(staging_dir);
  const auto info = extract_and_verify_vault_backup(source_path, staging_dir,
                                                    progress, cancel_fn);
  if (!info.valid) {
    throw CoreError("invalid_backup", info.error_message);
  }

  // 2. Snapshot current live workspace into backups/pre-restore-<ms>-<uuid>.meowo-vault
  //    and prune to keep at most 3 newest pre-restore backups.
  ensure_directory(backups_dir(), "storage_failed");
  const fs::path pre_restore_path =
      backups_dir() /
      ("pre-restore-" + std::to_string(now_ms()) + "-" + new_uuidv7() +
       ".meowo-vault");
  {
    const fs::path pre_tmp =
        fs::path(pre_restore_path.string() + ".tmp-" + new_uuidv7());
    TempPath pre_guard(pre_tmp);
    write_vault_backup_file(*db_, blobs_, pre_tmp);
    std::string err;
    if (publish_temp_file(pre_tmp, pre_restore_path, false, err) !=
        PublishStatus::kOk) {
      throw CoreError("storage_failed",
                      "Unable to save pre-restore safety backup: " + err);
    }
    pre_guard.release();
  }
  prune_pre_restore_backups(backups_dir(), 3);

  // 3. Close live handles and atomically swap workspace.sqlite + blobs/.
  if (book_sessions_) book_sessions_->clear();
  session_passwords_.clear();
  if (db_) {
    int cp_busy = 0;
    {
      Statement cp(*db_, "PRAGMA wal_checkpoint(TRUNCATE);");
      if (cp.step_row()) cp_busy = cp.column_int(0);
    }
    if (cp_busy != 0) {
      throw CoreError(
          "storage_busy",
          "Workspace database is busy with another connection; close active "
          "tasks and retry restore");
    }
    db_.reset();
  }

  const fs::path wal_path(workspace_path_.string() + "-wal");
  const fs::path shm_path(workspace_path_.string() + "-shm");
  const fs::path old_db_tmp =
      root_ / (".restore-old-db-" + new_uuidv7() + ".sqlite");
  const fs::path old_blobs_tmp = root_ / (".restore-old-blobs-" + new_uuidv7());

  bool moved_old_db = false;
  bool moved_old_blobs = false;
  bool placed_new_db = false;
  bool placed_new_blobs = false;

  auto rollback = [&]() {
    std::error_code ec;
    db_.reset();
    if (placed_new_db) {
      remove_path_quietly(workspace_path_);
      remove_path_quietly(wal_path);
      remove_path_quietly(shm_path);
    }
    if (placed_new_blobs) remove_tree_quietly(blobs_.blobs_dir());
    if (moved_old_db) fs::rename(old_db_tmp, workspace_path_, ec);
    if (moved_old_blobs) fs::rename(old_blobs_tmp, blobs_.blobs_dir(), ec);
    try {
      open_or_create_workspace_db(false, true);
      sync_ = load_sync_meta(*db_, read_only_);
    } catch (...) {
    }
  };

  try {
    std::error_code ec;
    if (path_entry_exists(workspace_path_)) {
      fs::rename(workspace_path_, old_db_tmp, ec);
      if (ec) throw CoreError("storage_failed", ec.message());
      moved_old_db = true;
    }
    remove_path_quietly(wal_path);
    remove_path_quietly(shm_path);
    if (path_entry_exists(blobs_.blobs_dir())) {
      fs::rename(blobs_.blobs_dir(), old_blobs_tmp, ec);
      if (ec) throw CoreError("storage_failed", ec.message());
      moved_old_blobs = true;
    }

    fs::rename(staging_dir / "workspace.sqlite", workspace_path_, ec);
    if (ec) throw CoreError("storage_failed", ec.message());
    placed_new_db = true;

    fs::rename(staging_dir / "blobs", blobs_.blobs_dir(), ec);
    if (ec) throw CoreError("storage_failed", ec.message());
    placed_new_blobs = true;

    fsync_parent_dir_best_effort(workspace_path_);
    open_or_create_workspace_db(false, true);
    sync_ = load_sync_meta(*db_, read_only_);
  } catch (...) {
    rollback();
    throw;
  }

  remove_path_quietly(old_db_tmp);
  remove_tree_quietly(old_blobs_tmp);

  return json{
      {"restored", true},
      {"documentCount", info.document_count},
      {"blobCount", info.blob_count},
      {"schemaVersion", info.schema_version},
      {"archivePath", pre_restore_path.string()},
  };
}

}  // namespace meowo
