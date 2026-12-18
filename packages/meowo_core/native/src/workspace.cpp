#include "workspace.h"

#include "asset_store.h"
#include "common/error.h"
#include "document_store.h"

#include <fcntl.h>
#include <sys/file.h>
#include <unistd.h>

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <cstring>
#include <system_error>
#include <thread>
#include <unordered_set>
#include <vector>

namespace fs = std::filesystem;

namespace meowo {

namespace {

constexpr const char* kWorkspaceSchema = R"SQL(
CREATE TABLE folders (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  parent_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
  created_at INTEGER NOT NULL
);
CREATE TABLE documents (
  id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  kind TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
  favorite INTEGER NOT NULL DEFAULT 0,
  deleted_at INTEGER,
  last_opened INTEGER,
  page_count INTEGER NOT NULL DEFAULT 0,
  book_format TEXT,
  author TEXT,
  search_text TEXT NOT NULL DEFAULT ''
);
CREATE INDEX documents_updated_idx ON documents(updated_at DESC);
CREATE TABLE settings (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);
)SQL";

bool valid_setting_key(const std::string& key) {
  if (key.empty() || key.size() > 64) return false;
  return std::all_of(key.begin(), key.end(), [](unsigned char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
           (c >= '0' && c <= '9') || c == '_' || c == '-' || c == '.';
  });
}

std::string now_stamp() {
  const int64_t ms = now_ms();
  return std::to_string(ms);
}

}  // namespace

Workspace::FileLock::~FileLock() {
  if (fd >= 0) ::close(fd);
}

Workspace::Workspace(fs::path root, bool take_lock)
    : root_(fs::absolute(std::move(root))),
      workspace_path_(root_ / "workspace.sqlite") {
  ensure_directory(root_);
  ensure_directory(documents_dir());
  if (take_lock) acquire_lock();

  bool fresh = !file_exists(workspace_path_);
  if (!fresh && !workspace_is_v2(workspace_path_)) {
    if (read_only_) {
      throw CoreError("workspace_format_unsupported",
                      "The library uses an old or invalid format; close other instances and restart");
    }
    archive_legacy_workspace();
    fresh = true;
  }
  if (read_only_ && !file_exists(workspace_path_)) {
    // The first instance may still be creating the file while holding the
    // lock; wait briefly for it instead of showing a misleading error.
    for (int i = 0; i < 100 && !file_exists(workspace_path_); ++i) {
      std::this_thread::sleep_for(std::chrono::milliseconds(20));
    }
    if (!file_exists(workspace_path_)) {
      throw CoreError("workspace_unavailable", "Another instance is initializing the library");
    }
  }
  open_or_create_workspace_db(fresh);
  // Background workers (take_lock=false) only perform one focused operation;
  // they must not scan or clean the library while the UI instance owns it.
  if (!read_only_ && take_lock) {
    cleanup_import_artifacts();
    reconcile_catalog();
  }
}

Workspace::~Workspace() = default;

void Workspace::acquire_lock() {
  const fs::path lock_path = root_ / ".meowo.lock";
  const int fd = ::open(lock_path.string().c_str(), O_RDWR | O_CREAT | O_CLOEXEC, 0644);
  if (fd < 0) {
    throw CoreError("workspace_open_failed",
                    "Unable to open library lock file: " + std::string(std::strerror(errno)));
  }
  if (::flock(fd, LOCK_EX | LOCK_NB) == 0) {
    lock_.fd = fd;
    read_only_ = false;
    return;
  }
  const int error = errno;
  ::close(fd);
  if (error == EWOULDBLOCK || error == EAGAIN) {
    // Another instance owns the library: keep the door open for reading.
    read_only_ = true;
    return;
  }
  throw CoreError("workspace_open_failed",
                  "Unable to lock library: " + std::string(std::strerror(error)));
}

bool Workspace::workspace_is_v2(const fs::path& path) {
  try {
    Database probe(path, SQLITE_OPEN_READONLY);
    if (pragma_int(probe, "application_id") != kApplicationId) return false;
    if (pragma_int(probe, "user_version") != kWorkspaceSchemaVersion) return false;
    if (!table_exists(probe, "documents") || !table_exists(probe, "folders") ||
        !table_exists(probe, "settings")) {
      return false;
    }
    Statement stmt(probe.get(), "SELECT search_text, page_count, book_format, author, "
                                "last_opened, folder_id, favorite, deleted_at "
                                "FROM documents LIMIT 0;");
    return true;
  } catch (...) {
    return false;
  }
}

void Workspace::archive_legacy_workspace() {
  fs::path archive = root_ / ("legacy-archive-" + now_stamp());
  int suffix = 1;
  while (file_exists(archive)) {
    archive = root_ / ("legacy-archive-" + now_stamp() + "-" + std::to_string(suffix++));
  }
  ensure_directory(archive);
  bool moved_any = false;
  const std::vector<std::string> entries = {
      "workspace.sqlite", "workspace.sqlite-wal", "workspace.sqlite-shm",
      "documents",        ".import",
  };
  for (const auto& name : entries) {
    const fs::path from = root_ / name;
    if (!file_exists(from)) continue;
    const fs::path to = archive / name;
    std::error_code ec;
    fs::rename(from, to, ec);
    if (ec) {
      throw CoreError("workspace_archive_failed",
                      "Unable to archive old library data: " + ec.message());
    }
    moved_any = true;
  }
  if (moved_any) legacy_backup_ = archive.string();
  ensure_directory(documents_dir());
}

void Workspace::open_or_create_workspace_db(bool fresh) {
  if (read_only_) {
    db_ = std::make_unique<Database>(workspace_path_, SQLITE_OPEN_READWRITE);
    if (pragma_int(*db_, "application_id") != kApplicationId ||
        pragma_int(*db_, "user_version") != kWorkspaceSchemaVersion) {
      throw CoreError("workspace_format_unsupported", "Unsupported library format");
    }
    db_->exec("PRAGMA foreign_keys=ON;");
    return;
  }
  db_ = std::make_unique<Database>(workspace_path_);
  db_->exec("PRAGMA foreign_keys=ON;");
  db_->exec("PRAGMA journal_mode=WAL;");
  db_->exec("PRAGMA synchronous=FULL;");
  if (fresh) {
    db_->exec("PRAGMA application_id=" + std::to_string(kApplicationId) + ";");
    db_->exec("PRAGMA user_version=" + std::to_string(kWorkspaceSchemaVersion) + ";");
    db_->exec(kWorkspaceSchema);
  } else {
    if (pragma_int(*db_, "application_id") != kApplicationId ||
        pragma_int(*db_, "user_version") != kWorkspaceSchemaVersion) {
      throw CoreError("workspace_format_unsupported", "Unsupported library format");
    }
  }
}

void Workspace::cleanup_import_artifacts() {
  remove_tree_quietly(import_dir());
  std::error_code ec;
  for (fs::directory_iterator it(documents_dir(), ec), end; !ec && it != end;
       it.increment(ec)) {
    if (!it->is_regular_file(ec)) continue;
    const std::string name = it->path().filename().string();
    if (!name.empty() && name.front() == '.') {
      remove_path_quietly(it->path());
    }
  }
}

void Workspace::require_writable() const {
  if (read_only_) {
    throw CoreError("workspace_read_only",
                    "The library is open read-only in another instance");
  }
}

fs::path Workspace::document_path(const std::string& id) const {
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid document id");
  return documents_dir() / document_file_name(id);
}

json Workspace::require_object(const json& request, const char* what) const {
  if (!request.is_object()) throw CoreError("bad_request", std::string(what) + " must be an object");
  return request;
}

bool Workspace::find_folder(const std::string& id) const {
  if (!safe_id(id)) return false;
  Statement stmt(db_->get(), "SELECT 1 FROM folders WHERE id=? LIMIT 1;");
  stmt.bind_text(1, id);
  return stmt.step_row();
}

int Workspace::folder_depth(const std::string& id) const {
  int depth = 0;
  std::string current = id;
  std::unordered_set<std::string> seen;
  while (!current.empty()) {
    if (!seen.insert(current).second) break;
    Statement stmt(db_->get(), "SELECT parent_id FROM folders WHERE id=?;");
    stmt.bind_text(1, current);
    if (!stmt.step_row()) return 0;
    ++depth;
    current = stmt.is_null(0) ? std::string() : stmt.column_text(0);
    if (depth > 32) break;
  }
  return depth;
}

json Workspace::summary_from_statement(Statement& stmt) const {
  const std::string book_format = stmt.is_null(10) ? std::string() : stmt.column_text(10);
  const std::string author = stmt.is_null(11) ? std::string() : stmt.column_text(11);
  return json{
      {"id", stmt.column_text(0)},
      {"title", stmt.column_text(1)},
      {"kind", stmt.column_text(2)},
      {"createdAt", stmt.column_int64(3)},
      {"updatedAt", stmt.column_int64(4)},
      {"folderId", stmt.is_null(5) ? json(nullptr) : json(stmt.column_text(5))},
      {"favorite", stmt.column_int(6) != 0},
      {"deletedAt", stmt.is_null(7) ? json(nullptr) : json(stmt.column_int64(7))},
      {"lastOpened", stmt.is_null(8) ? json(nullptr) : json(stmt.column_int64(8))},
      {"pageCount", stmt.column_int(9)},
      {"bookFormat", book_format.empty() ? json(nullptr) : json(book_format)},
      {"author", author.empty() ? json(nullptr) : json(author)},
  };
}

std::optional<json> Workspace::load_document_for_catalog(const std::string& id,
                                                         bool read_only) const {
  const fs::path path = documents_dir() / document_file_name(id);
  if (!file_exists(path)) return std::nullopt;
  try {
    Database doc = open_document_db(path, read_only);
    const json meta = load_document_meta(doc);
    if (meta.value("id", "") != id) return std::nullopt;
    const json pages = load_pages(doc);
    std::string search = document_search_text(doc);
    return json{{"document", meta}, {"pages", pages}, {"searchText", search}};
  } catch (...) {
    return std::nullopt;
  }
}

void Workspace::write_catalog_from_header(const std::string& id,
                                          const json& header,
                                          const std::string& search_text,
                                          bool allow_insert) {
  const json& meta = header.at("document");
  const json& pages = header.at("pages");
  std::string book_format;
  std::string author;
  if (meta.contains("book") && meta["book"].is_object()) {
    book_format = json_string(meta["book"], "format");
    author = json_string(meta["book"], "author");
  }
  const std::string title = json_string(meta, "title", "Untitled");
  const std::string kind = json_string(meta, "kind", "paged");
  const int64_t created = meta.value("createdAt", now_ms());
  const int64_t updated = meta.value("updatedAt", now_ms());
  const int page_count = static_cast<int>(pages.size());

  Statement update(
      db_->get(),
      "UPDATE documents SET title=?, kind=?, created_at=?, updated_at=?, page_count=?, "
      "book_format=?, author=?, search_text=? WHERE id=?;");
  update.bind_text(1, title);
  update.bind_text(2, kind);
  update.bind_int64(3, created);
  update.bind_int64(4, updated);
  update.bind_int(5, page_count);
  if (book_format.empty()) {
    update.bind_null(6);
  } else {
    update.bind_text(6, book_format);
  }
  if (author.empty()) {
    update.bind_null(7);
  } else {
    update.bind_text(7, author);
  }
  update.bind_text(8, search_text);
  update.bind_text(9, id);
  update.step_done();
  if (sqlite3_changes(db_->get()) > 0 || !allow_insert) return;

  Statement insert(
      db_->get(),
      "INSERT INTO documents(id, title, kind, created_at, updated_at, folder_id, "
      "favorite, deleted_at, last_opened, page_count, book_format, author, search_text) "
      "VALUES(?, ?, ?, ?, ?, NULL, 0, NULL, NULL, ?, ?, ?, ?);");
  insert.bind_text(1, id);
  insert.bind_text(2, title);
  insert.bind_text(3, kind);
  insert.bind_int64(4, created);
  insert.bind_int64(5, updated);
  insert.bind_int(6, page_count);
  if (book_format.empty()) {
    insert.bind_null(7);
  } else {
    insert.bind_text(7, book_format);
  }
  if (author.empty()) {
    insert.bind_null(8);
  } else {
    insert.bind_text(8, author);
  }
  insert.bind_text(9, search_text);
  insert.step_done();
}

void Workspace::sync_document_catalog(const std::string& id) {
  if (read_only_) return;
  const fs::path path = document_path(id);
  if (!file_exists(path)) {
    Statement del(db_->get(), "DELETE FROM documents WHERE id=?;");
    del.bind_text(1, id);
    del.step_done();
    return;
  }
  const auto loaded = load_document_for_catalog(id, true);
  if (!loaded) return;
  Transaction tx(*db_);
  write_catalog_from_header(id, *loaded, loaded->value("searchText", ""), true);
  tx.commit();
}

void Workspace::reconcile_catalog() {
  std::unordered_set<std::string> valid_ids;
  Transaction tx(*db_);
  std::error_code ec;
  for (fs::directory_iterator it(documents_dir(), ec), end; !ec && it != end;
       it.increment(ec)) {
    if (!it->is_regular_file(ec)) continue;
    const fs::path file = it->path();
    if (file.extension() != ".meowo") continue;
    const std::string name = file.filename().string();
    if (name.empty() || name.front() == '.') continue;
    const std::string id = file.stem().string();
    if (!safe_id(id)) continue;
    const auto loaded = load_document_for_catalog(id, true);
    if (!loaded) continue;
    valid_ids.insert(id);
    write_catalog_from_header(id, *loaded, loaded->value("searchText", ""), true);
  }

  std::vector<std::string> stale;
  {
    Statement stmt(db_->get(), "SELECT id FROM documents;");
    while (stmt.step_row()) {
      const std::string id = stmt.column_text(0);
      if (valid_ids.find(id) == valid_ids.end()) stale.push_back(id);
    }
  }
  for (const auto& id : stale) {
    Statement del(db_->get(), "DELETE FROM documents WHERE id=?;");
    del.bind_text(1, id);
    del.step_done();
  }
  tx.commit();
}

json Workspace::info() {
  Statement count(db_->get(), "SELECT COUNT(*) FROM documents WHERE deleted_at IS NULL;");
  count.step_row();
  json out{{"root", root_.string()},
           {"version", kCoreVersion},
           {"schema", kWorkspaceSchemaVersion},
           {"documentSchema", kDocumentSchemaVersion},
           {"readOnly", read_only_},
           {"documentCount", count.column_int64(0)}};
  if (legacy_backup_) out["legacyBackup"] = *legacy_backup_;
  return out;
}

json Workspace::invoke(const json& request) {
  if (!request.is_object()) throw CoreError("bad_request", "Request must be an object");
  const std::string op = json_string(request, "op");
  if (op.empty()) throw CoreError("bad_request", "Missing op");

  static const std::unordered_set<std::string> kAllowedWhenReadOnly = {
      "workspace_info", "list_documents", "search", "open_document", "get_page",
      "list_folders",  "get_setting",    "asset_info", "list_assets",
      "extract_asset", "export_document", "statistics", "probe_book",
      "render_book_pages_svg", "export_pdf",
  };
  if (read_only_ && kAllowedWhenReadOnly.find(op) == kAllowedWhenReadOnly.end()) {
    throw CoreError("workspace_read_only",
                    "The library is open read-only in another instance");
  }

  if (op == "workspace_info") return info();
  if (op == "list_documents") return list_documents(request);
  if (op == "search") return search(request);
  if (op == "create_document") return create_document(request);
  if (op == "open_document") return open_document(request);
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
  if (op == "set_setting") return set_setting(request);
  if (op == "statistics") return statistics();
  if (op == "add_asset_file") return add_asset_file(request);
  if (op == "extract_asset") return extract_asset(request);
  if (op == "asset_info") return asset_info(request);
  if (op == "list_assets") return list_assets(request);
  if (op == "delete_asset") return delete_asset(request);
  if (op == "export_document") return export_document(request);
  if (op == "probe_book") return probe_book(request);
  if (op == "import_book") return import_book(request);
  if (op == "import_markdown") return import_markdown(request);
  if (op == "render_book_pages_svg") return render_book_pages_svg(request);
  if (op == "export_pdf") return export_pdf(request);
  throw CoreError("unknown_op", "Unknown operation: " + op);
}

json Workspace::list_documents(const json& request) {
  const bool trash = request.value("trash", false);
  const bool favorites = request.value("favorites", false);
  const std::string folder = json_string(request, "folderId");
  const std::string query = trim(json_string(request, "query"));
  const std::string sort = json_string(request, "sort", "updated");

  std::string sql =
      "SELECT id, title, kind, created_at, updated_at, folder_id, favorite, deleted_at, "
      "last_opened, page_count, book_format, author FROM documents WHERE ";
  sql += trash ? "deleted_at IS NOT NULL" : "deleted_at IS NULL";
  if (favorites) sql += " AND favorite=1";
  if (!folder.empty()) {
    if (!safe_id(folder)) throw CoreError("bad_request", "Invalid folder id");
    sql += " AND folder_id=?";
  }
  if (!query.empty()) sql += " AND (title LIKE ? ESCAPE '\\' OR search_text LIKE ? ESCAPE '\\')";
  if (sort == "created") {
    sql += " ORDER BY created_at DESC, id DESC;";
  } else if (sort == "title") {
    sql += " ORDER BY title COLLATE NOCASE ASC, id ASC;";
  } else {
    sql += " ORDER BY updated_at DESC, id DESC;";
  }
  Statement stmt(db_->get(), sql.c_str());
  int index = 1;
  if (!folder.empty()) stmt.bind_text(index++, folder);
  if (!query.empty()) {
    // Escape LIKE wildcards so a user searching for "%" finds literal text.
    std::string escaped;
    escaped.reserve(query.size() + 4);
    for (char c : query) {
      if (c == '%' || c == '_' || c == '\\') escaped.push_back('\\');
      escaped.push_back(c);
    }
    const std::string pattern = "%" + escaped + "%";
    stmt.bind_text(index++, pattern);
    stmt.bind_text(index++, pattern);
  }
  json items = json::array();
  while (stmt.step_row()) items.push_back(summary_from_statement(stmt));
  return json{{"items", items}};
}

json Workspace::search(const json& request) {
  json req = request;
  req["trash"] = false;
  req["favorites"] = false;
  if (trim(json_string(req, "query")).empty()) return json{{"items", json::array()}};
  return list_documents(req);
}

json Workspace::create_document(const json& request) {
  require_writable();
  const std::string kind = json_string(request, "kind", "paged");
  if (kind != "paged" && kind != "infinite") {
    throw CoreError("bad_request", "Only paged or infinite documents can be created");
  }
  const json paper = paper_from_request(request);
  const std::string title = validate_title(json_string(request, "title", "Untitled"));
  const std::string id = new_id();
  const std::string folder = json_string(request, "folderId");
  if (!folder.empty() && !find_folder(folder)) {
    throw CoreError("folder_not_found", "Folder not found");
  }
  const int64_t created = now_ms();
  const fs::path temp = documents_dir() / (".create-" + id + ".meowo");
  TempPath cleanup(temp);
  const std::string page_id = new_id();
  const std::string layer_id = new_id();
  {
    Database doc = create_new_document_db(temp);
    Transaction tx(doc);
    insert_document_row(
        doc, json{{"id", id}, {"title", title}, {"kind", kind},
                  {"createdAt", created}, {"updatedAt", created},
                  {"paper", paper}, {"book", nullptr}, {"brushes", default_brushes()}});
    insert_page_row(doc, json{{"id", page_id}, {"index", 0},
                              {"width", paper["width"]}, {"height", paper["height"]},
                              {"background", paper["background"]},
                              {"isNotePage", false}, {"sourceIndex", nullptr},
                              {"sourceAssetId", nullptr}, {"body", nullptr}});
    insert_layer_row(doc, json{{"id", layer_id}, {"pageId", page_id}, {"index", 0},
                               {"name", ""}, {"visible", true}, {"locked", false},
                               {"opacity", 1.0}});
    tx.commit();
    finalize_document_file(doc);
  }
  const fs::path final_path = document_path(id);
  std::error_code ec;
  fs::rename(temp, final_path, ec);
  if (ec) throw CoreError("storage_failed", "Unable to create document file: " + ec.message());
  cleanup.release();

  Transaction catalog(*db_);
  write_catalog_from_header(id, load_document_header(final_path, true), "", true);
  if (!folder.empty()) {
    Statement move(db_->get(), "UPDATE documents SET folder_id=? WHERE id=?;");
    move.bind_text(1, folder);
    move.bind_text(2, id);
    move.step_done();
  }
  Statement opened(db_->get(), "UPDATE documents SET last_opened=? WHERE id=?;");
  opened.bind_int64(1, created);
  opened.bind_text(2, id);
  opened.step_done();
  catalog.commit();
  return load_document_header(final_path, true);
}

json Workspace::open_document(const json& request) {
  const std::string id = json_string(request, "id");
  const fs::path path = document_path(id);
  if (!file_exists(path)) throw CoreError("document_not_found", "Document not found");
  const json header = load_document_header(path, true);
  if (header["document"].value("id", "") != id) {
    throw CoreError("invalid_document_format", "Document id does not match its file name");
  }
  if (!read_only_) {
    Statement stmt(db_->get(), "UPDATE documents SET last_opened=? WHERE id=?;");
    stmt.bind_int64(1, now_ms());
    stmt.bind_text(2, id);
    stmt.step_done();
  }
  return header;
}

json Workspace::get_page(const json& request) {
  const std::string id = json_string(request, "documentId");
  const std::string page_id = json_string(request, "pageId");
  const int page_index = request.value("pageIndex", -1);
  Database doc = open_document_db(document_path(id), true);
  return load_page(doc, page_id, page_index);
}

json Workspace::save_document(const json& request) {
  require_writable();
  const std::string id = json_string(request, "documentId");
  const fs::path path = document_path(id);
  if (!file_exists(path)) throw CoreError("document_not_found", "Document not found");
  const json result = save_document_file(path, request);
  sync_document_catalog(id);
  return result;
}

json Workspace::rename_document(const json& request) {
  require_writable();
  const std::string id = json_string(request, "id");
  const fs::path path = document_path(id);
  if (!file_exists(path)) throw CoreError("document_not_found", "Document not found");
  const json result = update_document_title(path, json_string(request, "title"));
  sync_document_catalog(id);
  return json{{"id", id}, {"title", result["title"]}, {"updatedAt", result["updatedAt"]}};
}

json Workspace::toggle_favorite(const json& request) {
  require_writable();
  const std::string id = json_string(request, "id");
  const fs::path path = document_path(id);
  if (!file_exists(path)) throw CoreError("document_not_found", "Document not found");
  auto ensure_row = [&] {
    Statement exists(db_->get(), "SELECT 1 FROM documents WHERE id=?;");
    exists.bind_text(1, id);
    if (!exists.step_row()) sync_document_catalog(id);
  };
  ensure_row();
  Statement stmt(db_->get(), "UPDATE documents SET favorite=1-favorite WHERE id=?;");
  stmt.bind_text(1, id);
  stmt.step_done();
  Statement read(db_->get(), "SELECT favorite FROM documents WHERE id=?;");
  read.bind_text(1, id);
  if (!read.step_row()) throw CoreError("document_not_found", "Document not found");
  return json{{"id", id}, {"favorite", read.column_int(0) != 0}};
}

json Workspace::move_document(const json& request) {
  require_writable();
  const std::string id = json_string(request, "id");
  const std::string folder = json_string(request, "folderId");
  if (!file_exists(document_path(id))) {
    throw CoreError("document_not_found", "Document not found");
  }
  if (!folder.empty() && !find_folder(folder)) {
    throw CoreError("folder_not_found", "Folder not found");
  }
  Statement stmt(db_->get(), "UPDATE documents SET folder_id=? WHERE id=?;");
  if (folder.empty()) {
    stmt.bind_null(1);
  } else {
    stmt.bind_text(1, folder);
  }
  stmt.bind_text(2, id);
  stmt.step_done();
  if (sqlite3_changes(db_->get()) == 0) {
    sync_document_catalog(id);
    stmt.reset();
    if (folder.empty()) stmt.bind_null(1); else stmt.bind_text(1, folder);
    stmt.bind_text(2, id);
    stmt.step_done();
  }
  return json{{"id", id}, {"folderId", folder.empty() ? json(nullptr) : json(folder)}};
}

json Workspace::delete_document(const json& request) {
  require_writable();
  const std::string id = json_string(request, "id");
  if (!file_exists(document_path(id))) {
    throw CoreError("document_not_found", "Document not found");
  }
  auto ensure_row = [&] {
    Statement exists(db_->get(), "SELECT 1 FROM documents WHERE id=?;");
    exists.bind_text(1, id);
    if (!exists.step_row()) sync_document_catalog(id);
  };
  ensure_row();
  Statement stmt(db_->get(), "UPDATE documents SET deleted_at=? WHERE id=?;");
  stmt.bind_int64(1, now_ms());
  stmt.bind_text(2, id);
  stmt.step_done();
  return json{{"id", id}, {"deleted", true}};
}

json Workspace::restore_document(const json& request) {
  require_writable();
  const std::string id = json_string(request, "id");
  Statement stmt(db_->get(), "UPDATE documents SET deleted_at=NULL WHERE id=?;");
  stmt.bind_text(1, id);
  stmt.step_done();
  if (sqlite3_changes(db_->get()) == 0) {
    throw CoreError("document_not_found", "Document not found");
  }
  return json{{"id", id}, {"restored", true}};
}

json Workspace::purge_document(const json& request) {
  require_writable();
  const std::string id = json_string(request, "id");
  {
    Transaction tx(*db_);
    Statement stmt(db_->get(), "DELETE FROM documents WHERE id=?;");
    stmt.bind_text(1, id);
    stmt.step_done();
    tx.commit();
  }
  const fs::path path = document_path(id);
  remove_path_quietly(path);
  remove_path_quietly(path.string() + "-wal");
  remove_path_quietly(path.string() + "-shm");
  remove_path_quietly(path.string() + "-journal");
  return json{{"id", id}, {"purged", true}};
}

json Workspace::bulk_document_action(const json& request) {
  require_writable();
  if (!request.contains("ids") || !request["ids"].is_array()) {
    throw CoreError("bad_request", "ids must be an array");
  }
  const std::string action = json_string(request, "action");
  const std::string folder = json_string(request, "folderId");
  if (action == "move" && !folder.empty() && !find_folder(folder)) {
    throw CoreError("folder_not_found", "Folder not found");
  }
  if (action != "favorite" && action != "unfavorite" && action != "trash" &&
      action != "restore" && action != "move") {
    throw CoreError("bad_request", "Unknown bulk action: " + action);
  }
  int updated = 0;
  Transaction tx(*db_);
  for (const auto& item : request["ids"]) {
    if (!item.is_string()) continue;
    const std::string id = item.get<std::string>();
    if (!safe_id(id)) throw CoreError("bad_request", "Invalid document id");
    // Make sure a missing catalog row cannot make a bulk action silently skip.
    Statement exists(db_->get(), "SELECT 1 FROM documents WHERE id=?;");
    exists.bind_text(1, id);
    if (!exists.step_row()) {
      if (!file_exists(document_path(id))) continue;
      // sync_document_catalog is not used here because we hold a transaction.
      const auto loaded = load_document_for_catalog(id, true);
      if (loaded) write_catalog_from_header(id, *loaded, loaded->value("searchText", ""), true);
    }
    const char* sql = nullptr;
    if (action == "favorite") sql = "UPDATE documents SET favorite=1 WHERE id=?;";
    else if (action == "unfavorite") sql = "UPDATE documents SET favorite=0 WHERE id=?;";
    else if (action == "trash") sql = "UPDATE documents SET deleted_at=? WHERE id=?;";
    else if (action == "restore") sql = "UPDATE documents SET deleted_at=NULL WHERE id=?;";
    else sql = "UPDATE documents SET folder_id=? WHERE id=?;";
    Statement stmt(db_->get(), sql);
    if (action == "trash") {
      stmt.bind_int64(1, now_ms());
      stmt.bind_text(2, id);
    } else if (action == "move") {
      if (folder.empty()) stmt.bind_null(1); else stmt.bind_text(1, folder);
      stmt.bind_text(2, id);
    } else {
      stmt.bind_text(1, id);
    }
    stmt.step_done();
    if (sqlite3_changes(db_->get()) > 0) ++updated;
  }
  tx.commit();
  return json{{"updated", updated}};
}

json Workspace::bulk_purge_documents(const json& request) {
  require_writable();
  if (!request.contains("ids") || !request["ids"].is_array()) {
    throw CoreError("bad_request", "ids must be an array");
  }
  std::vector<std::string> ids;
  Transaction tx(*db_);
  for (const auto& item : request["ids"]) {
    if (!item.is_string()) continue;
    const std::string id = item.get<std::string>();
    if (!safe_id(id)) throw CoreError("bad_request", "Invalid document id");
    Statement stmt(db_->get(), "DELETE FROM documents WHERE id=?;");
    stmt.bind_text(1, id);
    stmt.step_done();
    ids.push_back(id);
  }
  tx.commit();
  for (const auto& id : ids) {
    const fs::path path = document_path(id);
    remove_path_quietly(path);
    remove_path_quietly(path.string() + "-wal");
    remove_path_quietly(path.string() + "-shm");
    remove_path_quietly(path.string() + "-journal");
  }
  return json{{"ids", ids}};
}

json Workspace::empty_trash() {
  require_writable();
  std::vector<std::string> ids;
  {
    Transaction tx(*db_);
    Statement stmt(db_->get(), "SELECT id FROM documents WHERE deleted_at IS NOT NULL;");
    while (stmt.step_row()) ids.push_back(stmt.column_text(0));
    Statement del(db_->get(), "DELETE FROM documents WHERE deleted_at IS NOT NULL;");
    del.step_done();
    tx.commit();
  }
  for (const auto& id : ids) {
    if (!safe_id(id)) continue;
    const fs::path path = document_path(id);
    remove_path_quietly(path);
    remove_path_quietly(path.string() + "-wal");
    remove_path_quietly(path.string() + "-shm");
    remove_path_quietly(path.string() + "-journal");
  }
  return json{{"ids", ids}, {"count", ids.size()}};
}

json Workspace::list_folders() {
  Statement stmt(db_->get(),
                 "SELECT id, name, parent_id, created_at FROM folders "
                 "ORDER BY name COLLATE NOCASE, id;");
  json items = json::array();
  while (stmt.step_row()) {
    items.push_back(json{{"id", stmt.column_text(0)},
                         {"name", stmt.column_text(1)},
                         {"parentId", stmt.is_null(2) ? json(nullptr) : json(stmt.column_text(2))},
                         {"createdAt", stmt.column_int64(3)}});
  }
  return json{{"items", items}};
}

json Workspace::create_folder(const json& request) {
  require_writable();
  std::string name = trim(json_string(request, "name"));
  if (name.empty()) throw CoreError("bad_request", "Folder name is required");
  if (name.size() > 200) throw CoreError("bad_request", "Folder name is too long");
  const std::string parent = json_string(request, "parentId");
  if (!parent.empty()) {
    if (!find_folder(parent)) throw CoreError("folder_not_found", "Parent folder not found");
    if (folder_depth(parent) >= 3) {
      throw CoreError("folder_depth_limit", "Folders can be nested up to three levels");
    }
  }
  const std::string id = new_id();
  const int64_t created = now_ms();
  Statement stmt(db_->get(), "INSERT INTO folders(id, name, parent_id, created_at) VALUES(?, ?, ?, ?);");
  stmt.bind_text(1, id);
  stmt.bind_text(2, name);
  if (parent.empty()) stmt.bind_null(3); else stmt.bind_text(3, parent);
  stmt.bind_int64(4, created);
  stmt.step_done();
  return json{{"id", id}, {"name", name},
              {"parentId", parent.empty() ? json(nullptr) : json(parent)},
              {"createdAt", created}};
}

json Workspace::rename_folder(const json& request) {
  require_writable();
  const std::string id = json_string(request, "id");
  std::string name = trim(json_string(request, "name"));
  if (name.empty()) throw CoreError("bad_request", "Folder name is required");
  if (name.size() > 200) throw CoreError("bad_request", "Folder name is too long");
  Statement stmt(db_->get(), "UPDATE folders SET name=? WHERE id=?;");
  stmt.bind_text(1, name);
  stmt.bind_text(2, id);
  stmt.step_done();
  if (sqlite3_changes(db_->get()) == 0) throw CoreError("folder_not_found", "Folder not found");
  return json{{"id", id}, {"name", name}};
}

json Workspace::delete_folder(const json& request) {
  require_writable();
  const std::string id = json_string(request, "id");
  if (!find_folder(id)) throw CoreError("folder_not_found", "Folder not found");
  Transaction tx(*db_);
  std::string parent;
  {
    Statement read(db_->get(), "SELECT parent_id FROM folders WHERE id=?;");
    read.bind_text(1, id);
    if (read.step_row() && !read.is_null(0)) parent = read.column_text(0);
  }
  Statement children(db_->get(), "UPDATE folders SET parent_id=? WHERE parent_id=?;");
  if (parent.empty()) children.bind_null(1); else children.bind_text(1, parent);
  children.bind_text(2, id);
  children.step_done();
  Statement docs(db_->get(), "UPDATE documents SET folder_id=NULL WHERE folder_id=?;");
  docs.bind_text(1, id);
  docs.step_done();
  Statement del(db_->get(), "DELETE FROM folders WHERE id=?;");
  del.bind_text(1, id);
  del.step_done();
  tx.commit();
  return json{{"id", id}, {"deleted", true}};
}

json Workspace::get_setting(const json& request) {
  const std::string key = json_string(request, "key");
  if (!valid_setting_key(key)) throw CoreError("bad_request", "Invalid setting key");
  Statement stmt(db_->get(), "SELECT value FROM settings WHERE key=?;");
  stmt.bind_text(1, key);
  if (!stmt.step_row()) return json{{"key", key}, {"value", nullptr}};
  return json{{"key", key}, {"value", stmt.column_text(0)}};
}

json Workspace::set_setting(const json& request) {
  require_writable();
  const std::string key = json_string(request, "key");
  if (!valid_setting_key(key)) throw CoreError("bad_request", "Invalid setting key");
  if (request.contains("value") && request["value"].is_null()) {
    Statement del(db_->get(), "DELETE FROM settings WHERE key=?;");
    del.bind_text(1, key);
    del.step_done();
    return json{{"key", key}, {"value", nullptr}};
  }
  if (!request.contains("value") || !request["value"].is_string()) {
    throw CoreError("bad_request", "Setting value must be a string or null");
  }
  const std::string value = request["value"];
  if (value.size() > 4096) throw CoreError("bad_request", "Setting value is too long");
  Statement stmt(db_->get(),
                 "INSERT INTO settings(key, value) VALUES(?, ?) "
                 "ON CONFLICT(key) DO UPDATE SET value=excluded.value;");
  stmt.bind_text(1, key);
  stmt.bind_text(2, value);
  stmt.step_done();
  return json{{"key", key}, {"value", value}};
}

json Workspace::statistics() {
  Statement docs(db_->get(), "SELECT COUNT(*) FROM documents WHERE deleted_at IS NULL;");
  docs.step_row();
  Statement trash(db_->get(), "SELECT COUNT(*) FROM documents WHERE deleted_at IS NOT NULL;");
  trash.step_row();
  return json{{"documents", docs.column_int64(0)}, {"trash", trash.column_int64(0)}};
}

json Workspace::add_asset_file(const json& request) {
  require_writable();
  const std::string document_id = json_string(request, "documentId");
  const fs::path path = document_path(document_id);
  if (!file_exists(path)) throw CoreError("document_not_found", "Document not found");
  const std::string source = json_string(request, "sourcePath");
  if (source.empty()) throw CoreError("bad_request", "sourcePath is required");
  const fs::path source_path(source);
  if (!file_exists(source_path)) throw CoreError("file_not_found", "Source file not found");
  const std::string kind = json_string(request, "kind");
  if (!kind.empty() && kind != "image" && kind != "attachment") {
    throw CoreError("bad_request", "Invalid asset kind");
  }
  Database doc = open_document_db(path, false);
  const json meta = meowo::add_asset_file(doc, source_path, json_string(request, "name"),
                                          json_string(request, "mime"), kind);
  sync_document_catalog(document_id);
  return meta;
}

json Workspace::extract_asset(const json& request) {
  const std::string document_id = json_string(request, "documentId");
  const std::string asset_id = json_string(request, "assetId");
  const std::string target = json_string(request, "targetPath");
  if (target.empty()) throw CoreError("bad_request", "targetPath is required");
  const fs::path path = document_path(document_id);
  Database doc = open_document_db(path, true);
  const json meta = get_asset_metadata(doc, asset_id);
  extract_asset_to_file(doc, asset_id, target);
  return json{{"path", target}, {"size", meta["size"]}, {"mime", meta["mime"]}};
}

json Workspace::asset_info(const json& request) {
  const std::string document_id = json_string(request, "documentId");
  const std::string asset_id = json_string(request, "assetId");
  Database doc = open_document_db(document_path(document_id), true);
  return get_asset_metadata(doc, asset_id);
}

json Workspace::list_assets(const json& request) {
  const std::string document_id = json_string(request, "documentId");
  Database doc = open_document_db(document_path(document_id), true);
  return list_document_assets(doc);
}

json Workspace::delete_asset(const json& request) {
  require_writable();
  const std::string document_id = json_string(request, "documentId");
  const std::string asset_id = json_string(request, "assetId");
  const fs::path path = document_path(document_id);
  {
    Database doc = open_document_db(path, false);
    meowo::delete_asset(doc, asset_id);
  }
  sync_document_catalog(document_id);
  return json{{"id", asset_id}, {"deleted", true}};
}

json Workspace::export_document(const json& request) {
  const std::string id = json_string(request, "id");
  const std::string target = json_string(request, "targetPath");
  if (target.empty()) throw CoreError("bad_request", "targetPath is required");
  const fs::path source = document_path(id);
  if (!file_exists(source)) throw CoreError("document_not_found", "Document not found");
  const bool overwrite = request.value("overwrite", false);
  const fs::path target_path(target);
  if (file_exists(target_path) && !overwrite) {
    throw CoreError("target_exists", "Target file already exists");
  }
  if (!file_exists(target_path.parent_path())) {
    throw CoreError("target_directory_missing", "Target directory does not exist");
  }
  copy_document_snapshot(source, target_path);
  return json{{"path", target_path.string()}, {"size", file_size_or_zero(target_path)}};
}

}  // namespace meowo
