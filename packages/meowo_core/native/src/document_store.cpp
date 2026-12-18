#include "document_store.h"

#include "common/error.h"

#include <sqlite3.h>

#include <algorithm>
#include <cmath>
#include <set>
#include <unordered_set>

namespace fs = std::filesystem;

namespace meowo {

namespace {

constexpr int kMaxPagedPages = 500;
constexpr int kMaxLayersPerPage = 5;

const char* kDocumentSchema = R"SQL(
CREATE TABLE document (
  id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  kind TEXT NOT NULL CHECK(kind IN ('paged', 'infinite', 'book')),
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  paper_json TEXT NOT NULL,
  book_json TEXT,
  brushes_json TEXT NOT NULL
);
CREATE TABLE pages (
  id TEXT PRIMARY KEY,
  page_index INTEGER NOT NULL,
  width REAL NOT NULL,
  height REAL NOT NULL,
  background TEXT NOT NULL DEFAULT 'blank',
  is_note_page INTEGER NOT NULL DEFAULT 0,
  source_index INTEGER,
  source_asset_id TEXT,
  body_json TEXT,
  text_content TEXT NOT NULL DEFAULT ''
);
CREATE INDEX pages_order_idx ON pages(page_index);
CREATE TABLE layers (
  id TEXT PRIMARY KEY,
  page_id TEXT NOT NULL REFERENCES pages(id) ON DELETE CASCADE,
  layer_index INTEGER NOT NULL,
  name TEXT NOT NULL DEFAULT '',
  visible INTEGER NOT NULL DEFAULT 1,
  locked INTEGER NOT NULL DEFAULT 0,
  opacity REAL NOT NULL DEFAULT 1.0
);
CREATE INDEX layers_page_idx ON layers(page_id, layer_index);
CREATE TABLE elements (
  id TEXT PRIMARY KEY,
  layer_id TEXT NOT NULL REFERENCES layers(id) ON DELETE CASCADE,
  element_index INTEGER NOT NULL,
  kind TEXT NOT NULL CHECK(kind IN ('stroke', 'text', 'image', 'attachment')),
  data_json TEXT NOT NULL
);
CREATE INDEX elements_layer_idx ON elements(layer_id, element_index);
CREATE TABLE assets (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  mime TEXT NOT NULL,
  kind TEXT NOT NULL,
  size INTEGER NOT NULL,
  bytes BLOB NOT NULL
);
)SQL";

json parse_json_or(const std::string& text, json fallback) {
  const json parsed = json::parse(text, nullptr, false);
  return parsed.is_discarded() ? std::move(fallback) : parsed;
}

void update_page_indexes(Database& db, const std::vector<std::string>& ids) {
  Statement stmt(db.get(), "UPDATE pages SET page_index=? WHERE id=?;");
  for (size_t i = 0; i < ids.size(); ++i) {
    stmt.bind_int64(1, static_cast<int64_t>(i));
    stmt.bind_text(2, ids[i]);
    stmt.step_done();
    stmt.reset();
  }
}

void renumber_layers(Database& db, const std::string& page_id,
                     const std::vector<std::string>& ids) {
  Statement stmt(db.get(), "UPDATE layers SET layer_index=? WHERE id=? AND page_id=?;");
  for (size_t i = 0; i < ids.size(); ++i) {
    stmt.bind_int64(1, static_cast<int64_t>(i));
    stmt.bind_text(2, ids[i]);
    stmt.bind_text(3, page_id);
    stmt.step_done();
    stmt.reset();
  }
}

void renumber_elements(Database& db, const std::string& layer_id,
                       const std::vector<std::string>& ids) {
  Statement stmt(db.get(),
                 "UPDATE elements SET element_index=? WHERE id=? AND layer_id=?;");
  for (size_t i = 0; i < ids.size(); ++i) {
    stmt.bind_int64(1, static_cast<int64_t>(i));
    stmt.bind_text(2, ids[i]);
    stmt.bind_text(3, layer_id);
    stmt.step_done();
    stmt.reset();
  }
}

std::vector<std::string> ids_of(Database& db, const std::string& sql) {
  Statement stmt(db.get(), sql.c_str());
  std::vector<std::string> ids;
  while (stmt.step_row()) ids.push_back(stmt.column_text(0));
  return ids;
}

std::vector<std::string> ids_of_page_layers(Database& db,
                                            const std::string& page_id) {
  Statement stmt(db.get(),
                 "SELECT id FROM layers WHERE page_id=? ORDER BY layer_index, id;");
  stmt.bind_text(1, page_id);
  std::vector<std::string> ids;
  while (stmt.step_row()) ids.push_back(stmt.column_text(0));
  return ids;
}

std::vector<std::string> ids_of_layer_elements(Database& db,
                                               const std::string& layer_id) {
  Statement stmt(db.get(),
                 "SELECT id FROM elements WHERE layer_id=? ORDER BY element_index, id;");
  stmt.bind_text(1, layer_id);
  std::vector<std::string> ids;
  while (stmt.step_row()) ids.push_back(stmt.column_text(0));
  return ids;
}

std::vector<std::string> require_ids(const json& value, const char* field) {
  if (!value.is_array()) {
    throw CoreError("bad_request", std::string("Expected array: ") + field);
  }
  std::vector<std::string> ids;
  std::unordered_set<std::string> seen;
  ids.reserve(value.size());
  for (const auto& item : value) {
    if (!item.is_string()) {
      throw CoreError("bad_request", std::string("Expected string ids in ") + field);
    }
    const std::string id = item.get<std::string>();
    if (!safe_id(id)) throw CoreError("bad_request", "Invalid id in " + std::string(field));
    if (!seen.insert(id).second) {
      throw CoreError("bad_request", "Duplicate id in " + std::string(field));
    }
    ids.push_back(id);
  }
  return ids;
}

bool same_set(const std::vector<std::string>& a, const std::vector<std::string>& b) {
  if (a.size() != b.size()) return false;
  std::set<std::string> left(a.begin(), a.end());
  std::set<std::string> right(b.begin(), b.end());
  return left == right;
}

void require_order_matches(const std::vector<std::string>& existing,
                           const std::vector<std::string>& requested,
                           const char* field) {
  if (!same_set(existing, requested)) {
    throw CoreError("invalid_order",
                    std::string(field) + " must list every existing id exactly once");
  }
}

void validate_kind(const std::string& kind) {
  if (kind != "stroke" && kind != "text" && kind != "image" &&
      kind != "attachment") {
    throw CoreError("bad_request", "Unknown element type: " + kind);
  }
}

void validate_page_fields(const json& page) {
  if (!page.is_object()) throw CoreError("bad_request", "Page must be an object");
  const std::string id = json_string(page, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Page id is invalid");
  const double width = page.value("width", 0.0);
  const double height = page.value("height", 0.0);
  if (!(width > 0) || !(height > 0) || !std::isfinite(width) || !std::isfinite(height)) {
    throw CoreError("bad_request", "Page size is invalid");
  }
  const std::string background = json_string(page, "background", "blank");
  if (background != "blank" && background != "ruled" && background != "grid" &&
      background != "dotted") {
    throw CoreError("bad_request", "Unknown page background");
  }
}

void insert_or_update_page(Database& db, const json& page, bool insert_only,
                           const std::string& text_content) {
  validate_page_fields(page);
  const std::string id = page["id"];
  const int index = page.value("index", 0);
  if (index < 0) throw CoreError("bad_request", "Page index must be non-negative");
  const double width = page["width"];
  const double height = page["height"];
  const std::string background = page.value("background", "blank");
  const bool is_note = page.value("isNotePage", false);
  std::optional<int> source_index;
  if (page.contains("sourceIndex") && !page["sourceIndex"].is_null()) {
    if (!page["sourceIndex"].is_number_integer()) {
      throw CoreError("bad_request", "sourceIndex must be an integer");
    }
    source_index = page["sourceIndex"].get<int>();
  }
  std::optional<std::string> source_asset;
  if (page.contains("sourceAssetId") && !page["sourceAssetId"].is_null()) {
    const auto value = page["sourceAssetId"].get<std::string>();
    if (!safe_id(value)) throw CoreError("bad_request", "sourceAssetId is invalid");
    source_asset = value;
  }
  std::optional<std::string> body_json;
  if (page.contains("body") && !page["body"].is_null()) {
    if (!page["body"].is_object()) throw CoreError("bad_request", "body must be an object or null");
    body_json = page["body"].dump();
  }
  bool update_text = insert_only || page.contains("textContent");
  std::string sql;
  if (insert_only) {
    sql = "INSERT INTO pages(id, page_index, width, height, background, is_note_page, "
          "source_index, source_asset_id, body_json, text_content) "
          "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?);";
  } else {
    sql = "INSERT INTO pages(id, page_index, width, height, background, is_note_page, "
          "source_index, source_asset_id, body_json, text_content) "
          "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?) "
          "ON CONFLICT(id) DO UPDATE SET page_index=excluded.page_index, "
          "width=excluded.width, height=excluded.height, background=excluded.background, "
          "is_note_page=excluded.is_note_page, source_index=excluded.source_index, "
          "source_asset_id=excluded.source_asset_id, body_json=excluded.body_json";
    if (update_text) sql += ", text_content=excluded.text_content";
    sql += ";";
  }
  Statement stmt(db.get(), sql.c_str());
  stmt.bind_text(1, id);
  stmt.bind_int(2, index);
  stmt.bind_double(3, width);
  stmt.bind_double(4, height);
  stmt.bind_text(5, background);
  stmt.bind_int(6, is_note ? 1 : 0);
  if (source_index) {
    stmt.bind_int(7, *source_index);
  } else {
    stmt.bind_null(7);
  }
  stmt.bind_text_optional(8, source_asset);
  stmt.bind_text_optional(9, body_json);
  stmt.bind_text(10, text_content);
  stmt.step_done();
}

void insert_or_update_layer(Database& db, const json& layer) {
  if (!layer.is_object()) throw CoreError("bad_request", "Layer must be an object");
  const std::string id = json_string(layer, "id");
  const std::string page_id = json_string(layer, "pageId");
  if (!safe_id(id) || !safe_id(page_id)) throw CoreError("bad_request", "Invalid layer/page id");
  const int index = layer.value("index", 0);
  if (index < 0) throw CoreError("bad_request", "Layer index must be non-negative");
  const std::string name = json_string(layer, "name", "");
  const bool visible = layer.value("visible", true);
  const bool locked = layer.value("locked", false);
  const double opacity = layer.value("opacity", 1.0);
  if (!(opacity >= 0.0 && opacity <= 1.0)) {
    throw CoreError("bad_request", "Layer opacity must be between 0 and 1");
  }
  Statement stmt(
      db.get(),
      "INSERT INTO layers(id, page_id, layer_index, name, visible, locked, opacity) "
      "VALUES(?, ?, ?, ?, ?, ?, ?) "
      "ON CONFLICT(id) DO UPDATE SET page_id=excluded.page_id, "
      "layer_index=excluded.layer_index, name=excluded.name, visible=excluded.visible, "
      "locked=excluded.locked, opacity=excluded.opacity;");
  stmt.bind_text(1, id);
  stmt.bind_text(2, page_id);
  stmt.bind_int(3, index);
  stmt.bind_text(4, name);
  stmt.bind_int(5, visible ? 1 : 0);
  stmt.bind_int(6, locked ? 1 : 0);
  stmt.bind_double(7, opacity);
  stmt.step_done();
}

void insert_or_update_element(Database& db, const json& item) {
  if (!item.is_object()) throw CoreError("bad_request", "Element must be an object");
  const std::string id = json_string(item, "id");
  const std::string layer_id = json_string(item, "layerId");
  if (!safe_id(id) || !safe_id(layer_id)) {
    throw CoreError("bad_request", "Invalid element/layer id");
  }
  const int index = item.value("index", 0);
  if (index < 0) throw CoreError("bad_request", "Element index must be non-negative");
  if (!item.contains("data") || !item["data"].is_object()) {
    throw CoreError("bad_request", "Element data must be an object");
  }
  const json& data = item["data"];
  const std::string data_id = json_string(data, "id");
  const std::string type = json_string(data, "type");
  if (data_id != id) throw CoreError("bad_request", "Element id mismatch");
  validate_kind(type);
  Statement stmt(
      db.get(),
      "INSERT INTO elements(id, layer_id, element_index, kind, data_json) "
      "VALUES(?, ?, ?, ?, ?) "
      "ON CONFLICT(id) DO UPDATE SET layer_id=excluded.layer_id, "
      "element_index=excluded.element_index, kind=excluded.kind, "
      "data_json=excluded.data_json;");
  stmt.bind_text(1, id);
  stmt.bind_text(2, layer_id);
  stmt.bind_int(3, index);
  stmt.bind_text(4, type);
  stmt.bind_text(5, data.dump());
  stmt.step_done();
}

void check_contiguous_indexes(Database& db, const std::string& table,
                              const std::string& scope_column,
                              const std::string& index_column) {
  const bool scoped = !scope_column.empty();
  const std::string sql =
      "SELECT " + (scoped ? scope_column + ", " : std::string()) + index_column +
      " FROM " + table + " ORDER BY " +
      (scoped ? scope_column + ", " : std::string()) + index_column + ";";
  Statement stmt(db.get(), sql.c_str());
  std::string current_scope;
  int64_t expected = 0;
  bool first = true;
  while (stmt.step_row()) {
    if (scoped) {
      const std::string scope = stmt.is_null(0) ? std::string() : stmt.column_text(0);
      const int64_t index = stmt.column_int64(1);
      if (first || scope != current_scope) {
        current_scope = scope;
        expected = 0;
        first = false;
      }
      if (index != expected) {
        throw CoreError("invalid_order", table + " indexes must be contiguous from 0");
      }
      ++expected;
    } else {
      const int64_t index = stmt.column_int64(0);
      if (index != expected) {
        throw CoreError("invalid_order", table + " indexes must be contiguous from 0");
      }
      ++expected;
    }
  }
}

void validate_book_source_order(Database& db,
                                const std::vector<std::string>& before) {
  Statement stmt(
      db.get(),
      "SELECT id FROM pages WHERE is_note_page=0 ORDER BY page_index, id;");
  std::vector<std::string> after;
  while (stmt.step_row()) after.push_back(stmt.column_text(0));
  if (before != after) {
    throw CoreError("book_source_immutable",
                    "Source pages of a book cannot be added, removed, or reordered");
  }
}

void validate_document_invariants(Database& db, const std::string& kind) {
  // Page count / ordering.
  const auto page_ids = ids_of(db, "SELECT id FROM pages ORDER BY page_index, id;");
  if (kind == "infinite" && page_ids.size() != 1) {
    throw CoreError("invalid_structure", "Infinite documents must have exactly one page");
  }
  if (kind == "paged") {
    if (page_ids.empty()) {
      throw CoreError("invalid_structure", "Paged documents need at least one page");
    }
    if (page_ids.size() > static_cast<size_t>(kMaxPagedPages)) {
      throw CoreError("page_limit", "Paged documents cannot exceed 500 pages");
    }
  }
  if (page_ids.empty()) throw CoreError("invalid_structure", "Document has no pages");
  check_contiguous_indexes(db, "pages", "", "page_index");

  // Layer count / ordering per page.
  Statement layer_counts(
      db.get(),
      "SELECT p.id, COUNT(l.id) FROM pages p LEFT JOIN layers l ON l.page_id=p.id "
      "GROUP BY p.id;");
  while (layer_counts.step_row()) {
    const int64_t count = layer_counts.column_int64(1);
    if (count < 1 || count > kMaxLayersPerPage) {
      throw CoreError("layer_limit", "Each page must have between 1 and 5 layers");
    }
  }
  check_contiguous_indexes(db, "layers", "page_id", "layer_index");
  check_contiguous_indexes(db, "elements", "layer_id", "element_index");
}

}  // namespace

json default_pressure_curve() {
  return json::array({{0.0, 0.0}, {0.25, 0.25}, {0.5, 0.5}, {0.75, 0.75}, {1.0, 1.0}});
}

json default_brushes() {
  return json{{"pen", {{"curve", default_pressure_curve()}}},
              {"highlighter", {{"curve", default_pressure_curve()}}}};
}

json paper_from_request(const json& request) {
  const json paper = request.contains("paper") && request["paper"].is_object()
                         ? request["paper"]
                         : json::object();
  std::string preset = json_string(paper, "preset", "A4");
  double width = 595.276;
  double height = 841.89;
  if (preset == "A4") {
    width = 595.276;
    height = 841.89;
  } else if (preset == "A5") {
    width = 419.528;
    height = 595.276;
  } else if (preset == "B5") {
    width = 498.898;
    height = 708.661;
  } else if (preset == "Letter") {
    width = 612.0;
    height = 792.0;
  } else if (preset == "Legal") {
    width = 612.0;
    height = 1008.0;
  } else if (preset == "custom") {
    const double mm_width = paper.value("width", 210.0);
    const double mm_height = paper.value("height", 297.0);
    if (!(mm_width >= 50 && mm_width <= 2000) || !(mm_height >= 50 && mm_height <= 2000)) {
      throw CoreError("bad_request", "Custom paper must be between 50 and 2000 mm");
    }
    width = mm_width * 72.0 / 25.4;
    height = mm_height * 72.0 / 25.4;
  } else {
    throw CoreError("bad_request", "Unknown paper preset: " + preset);
  }
  const bool landscape = paper.value("landscape", false);
  if (landscape) std::swap(width, height);
  std::string background = json_string(paper, "background", "blank");
  if (background != "blank" && background != "ruled" && background != "grid" &&
      background != "dotted") {
    background = "blank";
  }
  return json{{"preset", preset},
              {"width", width},
              {"height", height},
              {"landscape", landscape},
              {"background", background}};
}

std::string validate_title(const std::string& raw) {
  std::string title = trim(raw);
  if (title.empty()) title = "Untitled";
  if (title.size() > 500) title.resize(500);
  return title;
}

Database create_new_document_db(const fs::path& path) {
  if (file_exists(path)) {
    throw CoreError("storage_failed", "Document file already exists: " + path.string());
  }
  ensure_directory(path.parent_path());
  Database db(path);
  db.exec("PRAGMA journal_mode=WAL;");
  db.exec("PRAGMA synchronous=FULL;");
  db.exec("PRAGMA foreign_keys=ON;");
  db.exec("PRAGMA application_id=" + std::to_string(kApplicationId) + ";");
  db.exec("PRAGMA user_version=" + std::to_string(kDocumentSchemaVersion) + ";");
  db.exec(kDocumentSchema);
  return db;
}

void validate_document_db(Database& db, const fs::path& path) {
  const int64_t app_id = pragma_int(db, "application_id");
  const int64_t version = pragma_int(db, "user_version");
  if (app_id != kApplicationId) {
    throw CoreError("invalid_document_format",
                    "Not a Meowo document: " + path.filename().string());
  }
  if (version != kDocumentSchemaVersion) {
    throw CoreError(version == 1 ? "legacy_document_format"
                                 : "unsupported_document_version",
                    "Unsupported document version " + std::to_string(version));
  }
  if (!table_exists(db, "document") || !table_exists(db, "pages") ||
      !table_exists(db, "layers") || !table_exists(db, "elements") ||
      !table_exists(db, "assets")) {
    throw CoreError("invalid_document_format", "Document schema is incomplete");
  }
}

Database open_document_db(const fs::path& path, bool read_only) {
  if (!file_exists(path)) {
    throw CoreError("document_not_found", "Document file not found");
  }
  Database db(path, SQLITE_OPEN_READWRITE);
  validate_document_db(db, path);
  db.exec("PRAGMA foreign_keys=ON;");
  if (!read_only) {
    db.exec("PRAGMA journal_mode=WAL;");
    db.exec("PRAGMA synchronous=FULL;");
  }
  return db;
}

void finalize_document_file(Database& db) {
  db.exec("PRAGMA wal_checkpoint(TRUNCATE);");
  db.exec("PRAGMA journal_mode=DELETE;");
}

void insert_document_row(Database& db, const json& document) {
  const std::string id = json_string(document, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid document id");
  Statement stmt(
      db.get(),
      "INSERT INTO document(id, title, kind, created_at, updated_at, paper_json, "
      "book_json, brushes_json) VALUES(?, ?, ?, ?, ?, ?, ?, ?);");
  stmt.bind_text(1, id);
  stmt.bind_text(2, validate_title(json_string(document, "title", "Untitled")));
  stmt.bind_text(3, json_string(document, "kind", "paged"));
  stmt.bind_int64(4, document.value("createdAt", now_ms()));
  stmt.bind_int64(5, document.value("updatedAt", now_ms()));
  stmt.bind_text(6, document.contains("paper") ? document["paper"].dump() : json::object().dump());
  if (document.contains("book") && !document["book"].is_null()) {
    stmt.bind_text(7, document["book"].dump());
  } else {
    stmt.bind_null(7);
  }
  stmt.bind_text(8, document.contains("brushes") ? document["brushes"].dump()
                                                  : default_brushes().dump());
  stmt.step_done();
}

void insert_page_row(Database& db, const json& page) {
  insert_or_update_page(db, page, true, json_string(page, "textContent"));
}

void insert_layer_row(Database& db, const json& layer) {
  insert_or_update_layer(db, layer);
}

json load_document_meta(Database& db) {
  Statement stmt(
      db.get(),
      "SELECT id, title, kind, created_at, updated_at, paper_json, book_json, "
      "brushes_json FROM document LIMIT 1;");
  if (!stmt.step_row()) throw CoreError("invalid_document_format", "Document row missing");
  json meta{{"id", stmt.column_text(0)},
            {"title", stmt.column_text(1)},
            {"kind", stmt.column_text(2)},
            {"createdAt", stmt.column_int64(3)},
            {"updatedAt", stmt.column_int64(4)}};
  meta["paper"] = parse_json_or(stmt.column_text(5), json::object());
  meta["book"] = stmt.is_null(6) ? json(nullptr)
                                 : parse_json_or(stmt.column_text(6), json(nullptr));
  meta["brushes"] = parse_json_or(stmt.column_text(7), default_brushes());
  return meta;
}

json load_pages(Database& db) {
  Statement stmt(
      db.get(),
      "SELECT id, page_index, width, height, background, is_note_page, source_index, "
      "source_asset_id, (body_json IS NOT NULL AND body_json != '') "
      "FROM pages ORDER BY page_index, id;");
  json pages = json::array();
  while (stmt.step_row()) {
    json page{{"id", stmt.column_text(0)},
              {"index", stmt.column_int(1)},
              {"width", stmt.column_double(2)},
              {"height", stmt.column_double(3)},
              {"background", stmt.column_text(4)},
              {"isNotePage", stmt.column_int(5) != 0},
              {"sourceIndex", stmt.is_null(6) ? json(nullptr) : json(stmt.column_int(6))},
              {"sourceAssetId", stmt.is_null(7) ? json(nullptr) : json(stmt.column_text(7))},
              {"hasBody", stmt.column_int(8) != 0}};
    pages.push_back(std::move(page));
  }
  return pages;
}

json load_document_header(const fs::path& path, bool read_only) {
  Database db = open_document_db(path, read_only);
  json meta = load_document_meta(db);
  json pages = load_pages(db);
  return json{{"document", meta}, {"pages", pages}};
}

json load_page(Database& db, const std::string& page_id, int page_index) {
  std::string resolved_id = page_id;
  if (resolved_id.empty()) {
    Statement stmt(db.get(), "SELECT id FROM pages WHERE page_index=?;");
    stmt.bind_int(1, page_index);
    if (!stmt.step_row()) throw CoreError("page_not_found", "Page not found");
    resolved_id = stmt.column_text(0);
  }
  Statement page_stmt(
      db.get(),
      "SELECT id, page_index, width, height, background, is_note_page, source_index, "
      "source_asset_id, body_json FROM pages WHERE id=?;");
  page_stmt.bind_text(1, resolved_id);
  if (!page_stmt.step_row()) throw CoreError("page_not_found", "Page not found");
  json page{{"id", page_stmt.column_text(0)},
            {"index", page_stmt.column_int(1)},
            {"width", page_stmt.column_double(2)},
            {"height", page_stmt.column_double(3)},
            {"background", page_stmt.column_text(4)},
            {"isNotePage", page_stmt.column_int(5) != 0},
            {"sourceIndex", page_stmt.is_null(6) ? json(nullptr) : json(page_stmt.column_int(6))},
            {"sourceAssetId", page_stmt.is_null(7) ? json(nullptr) : json(page_stmt.column_text(7))},
            {"body", page_stmt.is_null(8) ? json(nullptr)
                                           : parse_json_or(page_stmt.column_text(8), json(nullptr))}};

  json layers = json::array();
  Statement layer_stmt(
      db.get(),
      "SELECT id, layer_index, name, visible, locked, opacity FROM layers "
      "WHERE page_id=? ORDER BY layer_index, id;");
  layer_stmt.bind_text(1, resolved_id);
  while (layer_stmt.step_row()) {
    json layer{{"id", layer_stmt.column_text(0)},
               {"index", layer_stmt.column_int(1)},
               {"name", layer_stmt.column_text(2)},
               {"visible", layer_stmt.column_int(3) != 0},
               {"locked", layer_stmt.column_int(4) != 0},
               {"opacity", layer_stmt.column_double(5)}};
    json elements = json::array();
    Statement element_stmt(
        db.get(),
        "SELECT data_json FROM elements WHERE layer_id=? ORDER BY element_index, id;");
    element_stmt.bind_text(1, layer["id"].get<std::string>());
    while (element_stmt.step_row()) {
      const json parsed = json::parse(element_stmt.column_text(0), nullptr, false);
      if (!parsed.is_discarded()) elements.push_back(parsed);
    }
    layer["elements"] = std::move(elements);
    layers.push_back(std::move(layer));
  }
  page["layers"] = std::move(layers);
  return page;
}

json save_document_file(const fs::path& path, const json& request) {
  Database db = open_document_db(path);
  Transaction tx(db);

  const json before_meta = load_document_meta(db);
  const std::string kind = before_meta.value("kind", "paged");
  std::vector<std::string> source_pages_before;
  if (kind == "book") {
    source_pages_before =
        ids_of(db, "SELECT id FROM pages WHERE is_note_page=0 ORDER BY page_index, id;");
  }

  // Deletions first: children before parents.
  if (request.contains("deleteElements")) {
    for (const auto& id : require_ids(request["deleteElements"], "deleteElements")) {
      Statement stmt(db.get(), "DELETE FROM elements WHERE id=?;");
      stmt.bind_text(1, id);
      stmt.step_done();
    }
  }
  if (request.contains("deleteLayers")) {
    for (const auto& id : require_ids(request["deleteLayers"], "deleteLayers")) {
      Statement stmt(db.get(), "DELETE FROM layers WHERE id=?;");
      stmt.bind_text(1, id);
      stmt.step_done();
    }
  }
  if (request.contains("deletePages")) {
    for (const auto& id : require_ids(request["deletePages"], "deletePages")) {
      Statement stmt(db.get(), "DELETE FROM pages WHERE id=?;");
      stmt.bind_text(1, id);
      stmt.step_done();
    }
  }

  // Page upserts (body edits on source pages are allowed; source structure is not).
  if (request.contains("upsertPages")) {
    if (!request["upsertPages"].is_array()) {
      throw CoreError("bad_request", "upsertPages must be an array");
    }
    for (const auto& page : request["upsertPages"]) {
      validate_page_fields(page);
      const std::string id = page["id"];
      const bool exists = [&] {
        Statement stmt(db.get(), "SELECT 1 FROM pages WHERE id=?;");
        stmt.bind_text(1, id);
        return stmt.step_row();
      }();
      if (kind == "book") {
        if (exists) {
          Statement original(db.get(),
                             "SELECT is_note_page, width, height, background, "
                             "source_index, source_asset_id FROM pages WHERE id=?;");
          original.bind_text(1, id);
          if (!original.step_row()) throw CoreError("page_not_found", "Page not found");
          const bool was_note = original.column_int(0) != 0;
          if (!was_note) {
            const bool new_note = page.value("isNotePage", false);
            const bool same_size = std::abs(page.value("width", 0.0) - original.column_double(1)) < 0.0001 &&
                                   std::abs(page.value("height", 0.0) - original.column_double(2)) < 0.0001;
            const bool same_bg = json_string(page, "background", "blank") ==
                                 original.column_text(3);
            const bool same_source_index =
                page.contains("sourceIndex") && !page["sourceIndex"].is_null() &&
                page["sourceIndex"].get<int>() == original.column_int(4);
            const bool same_source_asset =
                page.contains("sourceAssetId") && !page["sourceAssetId"].is_null() &&
                page["sourceAssetId"].get<std::string>() == original.column_text(5);
            if (new_note || !same_size || !same_bg || !same_source_index ||
                !same_source_asset) {
              throw CoreError("book_source_immutable",
                              "Book source pages cannot be modified or reordered");
            }
          } else if (!page.value("isNotePage", false)) {
            throw CoreError("book_source_immutable", "Note pages cannot become source pages");
          }
        } else if (!page.value("isNotePage", false)) {
          throw CoreError("book_source_immutable",
                          "New pages in a book must be note pages");
        }
      }
      insert_or_update_page(db, page, false, json_string(page, "textContent"));
    }
  }

  if (request.contains("upsertLayers")) {
    if (!request["upsertLayers"].is_array()) {
      throw CoreError("bad_request", "upsertLayers must be an array");
    }
    for (const auto& layer : request["upsertLayers"]) {
      insert_or_update_layer(db, layer);
    }
  }

  if (request.contains("upsertElements")) {
    if (!request["upsertElements"].is_array()) {
      throw CoreError("bad_request", "upsertElements must be an array");
    }
    for (const auto& item : request["upsertElements"]) {
      insert_or_update_element(db, item);
    }
  }

  if (request.contains("pageOrder")) {
    const auto ids = require_ids(request["pageOrder"], "pageOrder");
    const auto existing = ids_of(db, "SELECT id FROM pages ORDER BY page_index, id;");
    require_order_matches(existing, ids, "pageOrder");
    update_page_indexes(db, ids);
  }
  if (request.contains("layerOrder")) {
    if (!request["layerOrder"].is_array()) {
      throw CoreError("bad_request", "layerOrder must be an array");
    }
    for (const auto& entry : request["layerOrder"]) {
      if (!entry.is_object()) throw CoreError("bad_request", "layerOrder entry must be an object");
      const std::string page_id = json_string(entry, "pageId");
      if (!safe_id(page_id)) throw CoreError("bad_request", "Invalid pageId in layerOrder");
      const auto ids = require_ids(entry["ids"], "layerOrder.ids");
      require_order_matches(ids_of_page_layers(db, page_id), ids, "layerOrder");
      renumber_layers(db, page_id, ids);
    }
  }
  if (request.contains("elementOrder")) {
    if (!request["elementOrder"].is_array()) {
      throw CoreError("bad_request", "elementOrder must be an array");
    }
    for (const auto& entry : request["elementOrder"]) {
      if (!entry.is_object()) throw CoreError("bad_request", "elementOrder entry must be an object");
      const std::string layer_id = json_string(entry, "layerId");
      if (!safe_id(layer_id)) throw CoreError("bad_request", "Invalid layerId in elementOrder");
      const auto ids = require_ids(entry["ids"], "elementOrder.ids");
      require_order_matches(ids_of_layer_elements(db, layer_id), ids, "elementOrder");
      renumber_elements(db, layer_id, ids);
    }
  }

  if (request.contains("title") && request["title"].is_string()) {
    Statement stmt(db.get(), "UPDATE document SET title=?;");
    stmt.bind_text(1, validate_title(request["title"].get<std::string>()));
    stmt.step_done();
  }
  if (request.contains("brushes") && request["brushes"].is_object()) {
    Statement stmt(db.get(), "UPDATE document SET brushes_json=?;");
    stmt.bind_text(1, request["brushes"].dump());
    stmt.step_done();
  }

  if (kind == "book") validate_book_source_order(db, source_pages_before);
  validate_document_invariants(db, kind);

  const int64_t updated_at = now_ms();
  Statement touch(db.get(), "UPDATE document SET updated_at=?;");
  touch.bind_int64(1, updated_at);
  touch.step_done();

  tx.commit();
  return json{{"updatedAt", updated_at}};
}

json update_document_title(const fs::path& path, const std::string& raw_title) {
  Database db = open_document_db(path);
  Transaction tx(db);
  const std::string title = validate_title(raw_title);
  const int64_t updated_at = now_ms();
  Statement stmt(db.get(), "UPDATE document SET title=?, updated_at=?;");
  stmt.bind_text(1, title);
  stmt.bind_int64(2, updated_at);
  stmt.step_done();
  tx.commit();
  return json{{"title", title}, {"updatedAt", updated_at}};
}

int64_t document_updated_at(const fs::path& path, bool read_only = false) {
  Database db = open_document_db(path, read_only);
  const json meta = load_document_meta(db);
  return meta.value("updatedAt", int64_t{0});
}

json document_asset_meta(const fs::path& path) {
  Database db = open_document_db(path);
  const json meta = load_document_meta(db);
  json book = meta.value("book", json(nullptr));
  json assets = json::array();
  if (book.is_object()) {
    Statement stmt(db.get(),
                   "SELECT id, name, mime, kind, size FROM assets WHERE kind='book_source' LIMIT 1;");
    if (stmt.step_row()) {
      assets.push_back(json{{"id", stmt.column_text(0)},
                            {"name", stmt.column_text(1)},
                            {"mime", stmt.column_text(2)},
                            {"kind", stmt.column_text(3)},
                            {"size", stmt.column_int64(4)}});
    }
  }
  return json{{"book", book}, {"assets", assets}};
}

std::string document_search_text(Database& db) {
  std::string text;
  auto append = [&](const std::string& part) {
    if (part.empty()) return;
    if (text.size() + part.size() + 1 > 8ull * 1024ull * 1024ull) return;
    text += part;
    text.push_back('\n');
  };
  {
    Statement stmt(db.get(), "SELECT title FROM document LIMIT 1;");
    if (stmt.step_row()) append(stmt.column_text(0));
  }
  {
    Statement stmt(db.get(), "SELECT book_json FROM document LIMIT 1;");
    if (stmt.step_row() && !stmt.is_null(0)) {
      const json book = parse_json_or(stmt.column_text(0), json::object());
      if (book.is_object()) {
        append(json_string(book, "title"));
        append(json_string(book, "author"));
      }
    }
  }
  {
    Statement stmt(db.get(), "SELECT body_json, text_content FROM pages ORDER BY page_index;");
    while (stmt.step_row()) {
      if (!stmt.is_null(0)) {
        const json body = parse_json_or(stmt.column_text(0), json::object());
        if (body.is_object()) append(json_string(body, "markdown"));
      }
      if (!stmt.is_null(1)) append(stmt.column_text(1));
    }
  }
  {
    Statement stmt(db.get(),
                   "SELECT data_json FROM elements WHERE kind IN ('text','attachment') "
                   "ORDER BY layer_id, element_index;");
    while (stmt.step_row()) {
      const json data = parse_json_or(stmt.column_text(0), json::object());
      if (!data.is_object()) continue;
      if (data.contains("markdown") && data["markdown"].is_string()) {
        append(data["markdown"].get<std::string>());
      }
      if (data.value("type", "") == "attachment") {
        append(json_string(data, "name"));
      }
    }
  }
  {
    Statement stmt(db.get(),
                   "SELECT name FROM assets WHERE kind NOT IN ('book_page','book_source');");
    while (stmt.step_row()) append(stmt.column_text(0));
  }
  return text;
}

void copy_document_snapshot(const fs::path& source, const fs::path& target) {
  Database db = open_document_db(source, true);
  const fs::path temp = target.string() + ".tmp-" + new_id();
  TempPath cleanup(temp);
  db.backup_to(temp);
  {
    // Standalone exports must not reference -wal/-shm sidecars.
    Database exported(temp);
    exported.exec("PRAGMA journal_mode=DELETE;");
  }
  ensure_directory(target.parent_path());
  std::error_code ec;
  fs::rename(temp, target, ec);
  if (ec) {
    fs::remove(target, ec);
    fs::rename(temp, target, ec);
    if (ec) throw CoreError("storage_export_failed", "Unable to finalize document export");
  }
  cleanup.release();
}

}  // namespace meowo
