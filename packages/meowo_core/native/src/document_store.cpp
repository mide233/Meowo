#include "document_store.h"

#include "common/error.h"

#include <sqlite3.h>

#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>
#include <set>
#include <system_error>
#include <unordered_set>

namespace fs = std::filesystem;

namespace meowo {

namespace {

constexpr int kMaxPagedPages = 500;
constexpr int kMaxLayersPerPage = 5;
constexpr double kMaxPageDimensionPt = 20000.0;
constexpr double kMaxPageMarginPt = 1200.0;
constexpr size_t kMaxPageTextContentBytes = 256ull * 1024ull;
constexpr uint32_t kStrokePointsBlobMagic = 0x3154504Du;  // "MPT1" little-endian
constexpr uint32_t kPackedWireMagic = 0x314B504Du;        // "MPK1" little-endian
constexpr size_t kStrokePointsBlobHeaderBytes = 8;
constexpr size_t kStrokePointsBlobPointBytes = 12;
constexpr size_t kMaxPackedJsonBytes = 64ull * 1024ull * 1024ull;
constexpr uint32_t kMaxPackedStrokes = 500000u;
constexpr uint32_t kMaxPackedPointsPerStroke = 1000000u;

void write_le_u32(uint8_t* dst, uint32_t value) {
  dst[0] = static_cast<uint8_t>(value & 0xFFu);
  dst[1] = static_cast<uint8_t>((value >> 8) & 0xFFu);
  dst[2] = static_cast<uint8_t>((value >> 16) & 0xFFu);
  dst[3] = static_cast<uint8_t>((value >> 24) & 0xFFu);
}

uint32_t read_le_u32(const uint8_t* src) {
  return static_cast<uint32_t>(src[0]) |
         (static_cast<uint32_t>(src[1]) << 8) |
         (static_cast<uint32_t>(src[2]) << 16) |
         (static_cast<uint32_t>(src[3]) << 24);
}

void write_le_f32(uint8_t* dst, float value) {
  uint32_t bits = 0;
  std::memcpy(&bits, &value, sizeof(bits));
  write_le_u32(dst, bits);
}

float read_le_f32(const uint8_t* src) {
  const uint32_t bits = read_le_u32(src);
  float value = 0.0f;
  std::memcpy(&value, &bits, sizeof(value));
  return value;
}

std::vector<uint8_t> pack_stroke_points_blob(const json& points) {
  if (points.size() > static_cast<size_t>(std::numeric_limits<uint32_t>::max())) {
    throw CoreError("bad_request", "Too many stroke points");
  }
  const uint32_t count = static_cast<uint32_t>(points.size());
  std::vector<uint8_t> out(kStrokePointsBlobHeaderBytes +
                           static_cast<size_t>(count) * kStrokePointsBlobPointBytes);
  write_le_u32(out.data(), kStrokePointsBlobMagic);
  write_le_u32(out.data() + 4, count);
  uint8_t* cursor = out.data() + kStrokePointsBlobHeaderBytes;
  for (const auto& pt : points) {
    const float x = static_cast<float>(pt[0].get<double>());
    const float y = static_cast<float>(pt[1].get<double>());
    const float p = pt.size() >= 3 ? static_cast<float>(pt[2].get<double>()) : 1.0f;
    write_le_f32(cursor, x);
    write_le_f32(cursor + 4, y);
    write_le_f32(cursor + 8, p);
    cursor += kStrokePointsBlobPointBytes;
  }
  return out;
}

json unpack_stroke_points_blob(const std::vector<uint8_t>& blob) {
  if (blob.size() < kStrokePointsBlobHeaderBytes) {
    throw CoreError("invalid_document_format", "Corrupt stroke points_blob header");
  }
  const uint32_t magic = read_le_u32(blob.data());
  if (magic != kStrokePointsBlobMagic) {
    throw CoreError("invalid_document_format", "Unknown stroke points_blob magic");
  }
  const uint32_t count = read_le_u32(blob.data() + 4);
  const size_t expected =
      kStrokePointsBlobHeaderBytes +
      static_cast<size_t>(count) * kStrokePointsBlobPointBytes;
  if (blob.size() != expected) {
    throw CoreError("invalid_document_format", "Stroke points_blob size mismatch");
  }
  json points = json::array();
  const uint8_t* cursor = blob.data() + kStrokePointsBlobHeaderBytes;
  for (uint32_t i = 0; i < count; ++i) {
    const double x = static_cast<double>(read_le_f32(cursor));
    const double y = static_cast<double>(read_le_f32(cursor + 4));
    const double p = static_cast<double>(read_le_f32(cursor + 8));
    if (!std::isfinite(x) || !std::isfinite(y) || !std::isfinite(p)) {
      throw CoreError("invalid_document_format", "Non-finite value in points_blob");
    }
    points.push_back(json::array({x, y, p}));
    cursor += kStrokePointsBlobPointBytes;
  }
  return points;
}

struct ParsedMargins {
  double top = 0.0;
  double right = 0.0;
  double bottom = 0.0;
  double left = 0.0;

  bool is_zero() const {
    return top == 0.0 && right == 0.0 && bottom == 0.0 && left == 0.0;
  }

  json to_json() const {
    return json{{"top", top}, {"right", right}, {"bottom", bottom}, {"left", left}};
  }
};

ParsedMargins parse_and_validate_margins(const json& obj, const char* error_code) {
  ParsedMargins out;
  if (!obj.is_object()) {
    throw CoreError(error_code, "Page margins must be an object");
  }
  for (const auto& item : obj.items()) {
    const std::string& key = item.key();
    if (key != "top" && key != "right" && key != "bottom" && key != "left") {
      throw CoreError(error_code, "Unknown page margin side: " + key);
    }
    if (!item.value().is_number()) {
      throw CoreError(error_code, "Page margin value must be a number");
    }
    const double value = item.value().get<double>();
    if (!std::isfinite(value) || value < 0.0 || value > kMaxPageMarginPt) {
      throw CoreError(error_code, "Page margin value out of range");
    }
    if (key == "top") out.top = value;
    else if (key == "right") out.right = value;
    else if (key == "bottom") out.bottom = value;
    else if (key == "left") out.left = value;
  }
  return out;
}

bool db_is_schema_v3(Database& db) {
  return pragma_int(db, "user_version") >= 3;
}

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
  text_content TEXT NOT NULL DEFAULT '',
  margin_json TEXT NOT NULL DEFAULT '{}'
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
  data_json TEXT NOT NULL,
  points_blob BLOB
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

json parse_json_strict(const std::string& text, const char* field) {
  const json parsed = json::parse(text, nullptr, false);
  if (parsed.is_discarded()) {
    throw CoreError("invalid_document_format",
                    std::string("Invalid JSON metadata in ") + field);
  }
  return parsed;
}

bool is_valid_page_background(const std::string& background) {
  return background == "blank" || background == "ruled" ||
         background == "grid" || background == "dotted" ||
         background == "cornell" || background == "todo" ||
         background == "music" || background == "isometric";
}

void validate_page_payload(const json& page) {
  if (!page.is_object()) throw CoreError("bad_request", "Page must be an object");
  const std::string id = require_string_field(page, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Page id is invalid");
  const double width = optional_number_field(page, "width").value_or(0.0);
  const double height = optional_number_field(page, "height").value_or(0.0);
  if (!(width > 0) || !(height > 0) || !std::isfinite(width) || !std::isfinite(height) ||
      width > kMaxPageDimensionPt || height > kMaxPageDimensionPt) {
    throw CoreError("bad_request", "Page size is invalid");
  }
  const std::string background = optional_string_field(page, "background").value_or("blank");
  if (!is_valid_page_background(background)) {
    throw CoreError("bad_request", "Unknown page background");
  }
  if (page.contains("isNotePage") && !page["isNotePage"].is_boolean()) {
    throw CoreError("bad_request", "isNotePage must be a boolean");
  }
  if (page.contains("sourceIndex") && !page["sourceIndex"].is_null()) {
    const int64_t source_index = optional_int64_field(page, "sourceIndex").value_or(0);
    if (source_index < 0 || source_index > std::numeric_limits<int>::max()) {
      throw CoreError("bad_request", "sourceIndex is invalid");
    }
  }
  if (page.contains("sourceAssetId") && !page["sourceAssetId"].is_null()) {
    if (!page["sourceAssetId"].is_string() ||
        !safe_id(page["sourceAssetId"].get<std::string>())) {
      throw CoreError("bad_request", "sourceAssetId is invalid");
    }
  }
  if (page.contains("body") && !page["body"].is_null()) {
    if (!page["body"].is_object()) {
      throw CoreError("bad_request", "body must be an object or null");
    }
    const json& body = page["body"];
    if (!body.contains("markdown") || !body["markdown"].is_string()) {
      throw CoreError("bad_request", "body.markdown must be a string");
    }
  }
  if (page.contains("textContent") && !page["textContent"].is_string()) {
    throw CoreError("bad_request", "textContent must be a string");
  }
  if (page.contains("textContent")) {
    const std::string& text =
        page["textContent"].get_ref<const std::string&>();
    if (!is_valid_utf8(text)) {
      throw CoreError("bad_request", "textContent must be valid UTF-8");
    }
    if (text.size() > kMaxPageTextContentBytes) {
      throw CoreError("bad_request", "textContent exceeds 256 KiB");
    }
  }
  if (page.contains("margins") && !page["margins"].is_null()) {
    parse_and_validate_margins(page["margins"], "bad_request");
  }
  int64_field(page, "index", 0, 0, std::numeric_limits<int>::max());
}

void validate_book_payload(const json& book) {
  if (!book.is_object()) {
    throw CoreError("invalid_document_format", "book_json must be an object");
  }
  const auto check_string = [&](const char* key) {
    if (!book.contains(key)) return;
    const json& value = book.at(key);
    if (!value.is_string()) {
      throw CoreError("invalid_document_format",
                      std::string("book_json field must be a string: ") + key);
    }
    if (!is_valid_utf8(value.get_ref<const std::string&>())) {
      throw CoreError("invalid_document_format",
                      std::string("book_json field is not valid UTF-8: ") + key);
    }
  };
  for (const char* key : {"format", "mime", "assetId", "title", "author",
                          "vector", "vectorFallbackReason"}) {
    check_string(key);
  }
  if (book.contains("format")) {
    const std::string& format = book.at("format").get_ref<const std::string&>();
    if (format != "pdf" && format != "epub") {
      throw CoreError("invalid_document_format", "book_json format is invalid");
    }
  }
  if (book.contains("vector")) {
    const std::string& vector = book.at("vector").get_ref<const std::string&>();
    if (vector != "svg" && vector != "raster") {
      throw CoreError("invalid_document_format", "book_json vector is invalid");
    }
  }
  if (!book.contains("encrypted") || !book.at("encrypted").is_boolean()) {
    throw CoreError("invalid_document_format",
                    "book_json encrypted must be a boolean");
  }
  if (book.contains("pageCount")) {
    const json& value = book.at("pageCount");
    if (!value.is_number_integer()) {
      throw CoreError("invalid_document_format", "book_json pageCount must be an integer");
    }
    int64_t page_count = 0;
    if (value.is_number_unsigned()) {
      const uint64_t raw = value.get<uint64_t>();
      if (raw > static_cast<uint64_t>(std::numeric_limits<int>::max())) {
        throw CoreError("invalid_document_format", "book_json pageCount is out of range");
      }
      page_count = static_cast<int64_t>(raw);
    } else {
      page_count = value.get<int64_t>();
    }
    if (page_count < 0 || page_count > std::numeric_limits<int>::max()) {
      throw CoreError("invalid_document_format", "book_json pageCount is out of range");
    }
  }
}

void validate_element_payload(const json& data) {
  const std::string type = json_string(data, "type");
  const auto check_number = [&](const char* key) {
    if (!data.contains(key) || data[key].is_null()) return;
    const auto value = optional_number_field(data, key);
    if (!value || !std::isfinite(*value)) {
      throw CoreError("bad_request", std::string("Invalid numeric element field: ") + key);
    }
  };
  for (const char* key : {"x", "y", "w", "h", "width", "fontSize", "lineHeight",
                          "opacity", "rotation", "cropLeft", "cropTop", "cropRight",
                          "cropBottom", "size"}) {
    check_number(key);
  }
  if (data.contains("opacity") && !data["opacity"].is_null()) {
    const double opacity = data["opacity"].get<double>();
    if (opacity < 0.0 || opacity > 1.0) {
      throw CoreError("bad_request", "Element opacity must be between 0 and 1");
    }
  }
  for (const char* key : {"color", "align", "markdown", "name", "mime", "assetId", "brush",
                          "fromElementId", "toElementId"}) {
    if (data.contains(key) && !data[key].is_null() && !data[key].is_string()) {
      throw CoreError("bad_request", std::string("Expected string element field: ") + key);
    }
  }
  const bool has_from =
      data.contains("fromElementId") && !data["fromElementId"].is_null();
  const bool has_to =
      data.contains("toElementId") && !data["toElementId"].is_null();
  if (has_from || has_to) {
    if (type != "stroke") {
      throw CoreError("bad_request",
                      "Connector endpoints are only valid on stroke elements");
    }
    if (has_from && !safe_id(data["fromElementId"].get_ref<const std::string&>())) {
      throw CoreError("bad_request", "Invalid connector fromElementId");
    }
    if (has_to && !safe_id(data["toElementId"].get_ref<const std::string&>())) {
      throw CoreError("bad_request", "Invalid connector toElementId");
    }
    if (has_from && has_to &&
        data["fromElementId"].get_ref<const std::string&>() ==
            data["toElementId"].get_ref<const std::string&>()) {
      throw CoreError("bad_request",
                      "Connector endpoints must reference distinct elements");
    }
  }
  if (data.contains("brush") && !data["brush"].is_null()) {
    const std::string& brush = data["brush"].get_ref<const std::string&>();
    if (brush != "ballpoint" && brush != "fountain" && brush != "brush" &&
        brush != "marker" && brush != "pencil" && brush != "dashed" &&
        brush != "tape") {
      throw CoreError("bad_request", "Unknown stroke brush kind: " + brush);
    }
  }
  for (const char* key : {"highlighter", "flipH", "flipV"}) {
    if (data.contains(key) && !data[key].is_null() && !data[key].is_boolean()) {
      throw CoreError("bad_request", std::string("Expected boolean element field: ") + key);
    }
  }
  if (data.contains("points") && !data["points"].is_null()) {
    if (!data["points"].is_array()) {
      throw CoreError("bad_request", "Element points must be an array");
    }
    for (const auto& point : data["points"]) {
      if (!point.is_array() || point.size() < 2 || point.size() > 3) {
        throw CoreError("bad_request", "Invalid stroke point");
      }
      for (const auto& coordinate : point) {
        if (!coordinate.is_number()) {
          throw CoreError("bad_request", "Stroke point values must be numbers");
        }
        if (!std::isfinite(coordinate.get<double>())) {
          throw CoreError("bad_request", "Stroke point values must be finite");
        }
      }
    }
  }
  if (type != "stroke" && type != "text" && type != "image" && type != "attachment") {
    throw CoreError("bad_request", "Unknown element type: " + type);
  }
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

void validate_page_fields(const json& page) { validate_page_payload(page); }

void insert_or_update_page(Database& db, const json& page, bool insert_only,
                           const std::string& text_content, bool v3) {
  validate_page_fields(page);
  const std::string id = require_string_field(page, "id");
  const int index =
      static_cast<int>(int64_field(page, "index", 0, 0, std::numeric_limits<int>::max()));
  const double width = optional_number_field(page, "width").value_or(0.0);
  const double height = optional_number_field(page, "height").value_or(0.0);
  const std::string background = optional_string_field(page, "background").value_or("blank");
  const bool is_note = optional_bool_field(page, "isNotePage", false);
  std::optional<int> source_index;
  if (page.contains("sourceIndex") && !page["sourceIndex"].is_null()) {
    const int64_t value = optional_int64_field(page, "sourceIndex").value_or(0);
    if (value < 0 || value > std::numeric_limits<int>::max()) {
      throw CoreError("bad_request", "sourceIndex is invalid");
    }
    source_index = static_cast<int>(value);
  }
  std::optional<std::string> source_asset;
  if (page.contains("sourceAssetId") && !page["sourceAssetId"].is_null()) {
    if (!page["sourceAssetId"].is_string()) {
      throw CoreError("bad_request", "sourceAssetId is invalid");
    }
    const auto value = page["sourceAssetId"].get<std::string>();
    if (!safe_id(value)) throw CoreError("bad_request", "sourceAssetId is invalid");
    source_asset = value;
  }
  std::optional<std::string> body_json;
  if (page.contains("body") && !page["body"].is_null()) {
    if (!page["body"].is_object()) throw CoreError("bad_request", "body must be an object or null");
    body_json = page["body"].dump();
  }
  std::string margin_json = "{}";
  if (page.contains("margins") && !page["margins"].is_null()) {
    const ParsedMargins parsed =
        parse_and_validate_margins(page["margins"], "bad_request");
    if (!parsed.is_zero()) margin_json = parsed.to_json().dump();
  }
  bool update_text = insert_only || page.contains("textContent");
  std::string sql;
  if (insert_only) {
    if (v3) {
      sql = "INSERT INTO pages(id, page_index, width, height, background, is_note_page, "
            "source_index, source_asset_id, body_json, text_content, margin_json) "
            "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);";
    } else {
      sql = "INSERT INTO pages(id, page_index, width, height, background, is_note_page, "
            "source_index, source_asset_id, body_json, text_content) "
            "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?);";
    }
  } else {
    if (v3) {
      sql = "INSERT INTO pages(id, page_index, width, height, background, is_note_page, "
            "source_index, source_asset_id, body_json, text_content, margin_json) "
            "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?) "
            "ON CONFLICT(id) DO UPDATE SET page_index=excluded.page_index, "
            "width=excluded.width, height=excluded.height, background=excluded.background, "
            "is_note_page=excluded.is_note_page, source_index=excluded.source_index, "
            "source_asset_id=excluded.source_asset_id, body_json=excluded.body_json, "
            "margin_json=excluded.margin_json";
    } else {
      sql = "INSERT INTO pages(id, page_index, width, height, background, is_note_page, "
            "source_index, source_asset_id, body_json, text_content) "
            "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?) "
            "ON CONFLICT(id) DO UPDATE SET page_index=excluded.page_index, "
            "width=excluded.width, height=excluded.height, background=excluded.background, "
            "is_note_page=excluded.is_note_page, source_index=excluded.source_index, "
            "source_asset_id=excluded.source_asset_id, body_json=excluded.body_json";
    }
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
  if (v3) stmt.bind_text(11, margin_json);
  stmt.step_done();
}

void insert_or_update_layer(Database& db, const json& layer) {
  if (!layer.is_object()) throw CoreError("bad_request", "Layer must be an object");
  const std::string id = require_string_field(layer, "id");
  const std::string page_id = require_string_field(layer, "pageId");
  if (!safe_id(id) || !safe_id(page_id)) throw CoreError("bad_request", "Invalid layer/page id");
  const int index = static_cast<int>(
      int64_field(layer, "index", 0, 0, std::numeric_limits<int>::max()));
  const std::string name = optional_string_field(layer, "name").value_or("");
  const bool visible = optional_bool_field(layer, "visible", true);
  const bool locked = optional_bool_field(layer, "locked", false);
  const double opacity = optional_number_field(layer, "opacity").value_or(1.0);
  if (!(opacity >= 0.0 && opacity <= 1.0) || !std::isfinite(opacity)) {
    throw CoreError("bad_request", "Layer opacity must be between 0 and 1");
  }
  {
    Statement page_exists(db.get(), "SELECT 1 FROM pages WHERE id=? LIMIT 1;");
    page_exists.bind_text(1, page_id);
    if (!page_exists.step_row()) {
      throw CoreError("bad_request", "Layer references a missing page");
    }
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

void insert_or_update_element(
    Database& db, const json& item, bool v3,
    const std::unordered_map<std::string, std::vector<uint8_t>>* packed_blobs =
        nullptr) {
  if (!item.is_object()) throw CoreError("bad_request", "Element must be an object");
  const std::string id = require_string_field(item, "id");
  const std::string layer_id = require_string_field(item, "layerId");
  if (!safe_id(id) || !safe_id(layer_id)) {
    throw CoreError("bad_request", "Invalid element/layer id");
  }
  const int index = static_cast<int>(
      int64_field(item, "index", 0, 0, std::numeric_limits<int>::max()));
  if (!item.contains("data") || !item["data"].is_object()) {
    throw CoreError("bad_request", "Element data must be an object");
  }
  const json& data = item["data"];
  const std::string data_id = require_string_field(data, "id");
  const std::string type = require_string_field(data, "type");
  if (data_id != id) throw CoreError("bad_request", "Element id mismatch");
  validate_kind(type);
  validate_element_payload(data);
  {
    Statement layer_exists(db.get(), "SELECT 1 FROM layers WHERE id=? LIMIT 1;");
    layer_exists.bind_text(1, layer_id);
    if (!layer_exists.step_row()) {
      throw CoreError("bad_request", "Element references a missing layer");
    }
  }
  const std::vector<uint8_t>* external_blob = nullptr;
  if (packed_blobs && type == "stroke") {
    const auto found = packed_blobs->find(id);
    if (found != packed_blobs->end()) external_blob = &found->second;
  }
  if (v3) {
    std::vector<uint8_t> packed_points;
    const std::vector<uint8_t>* blob_to_store = nullptr;
    std::string stored_json;
    if (external_blob != nullptr) {
      blob_to_store = external_blob;
      if (data.contains("points")) {
        json slim = data;
        slim.erase("points");
        stored_json = slim.dump();
      } else {
        stored_json = data.dump();
      }
    } else if (type == "stroke" && data.contains("points") &&
               data["points"].is_array()) {
      packed_points = pack_stroke_points_blob(data["points"]);
      blob_to_store = &packed_points;
      json slim = data;
      slim.erase("points");
      stored_json = slim.dump();
    } else {
      stored_json = data.dump();
    }
    Statement stmt(
        db.get(),
        "INSERT INTO elements(id, layer_id, element_index, kind, data_json, points_blob) "
        "VALUES(?, ?, ?, ?, ?, ?) "
        "ON CONFLICT(id) DO UPDATE SET layer_id=excluded.layer_id, "
        "element_index=excluded.element_index, kind=excluded.kind, "
        "data_json=excluded.data_json, points_blob=excluded.points_blob;");
    stmt.bind_text(1, id);
    stmt.bind_text(2, layer_id);
    stmt.bind_int(3, index);
    stmt.bind_text(4, type);
    stmt.bind_text(5, stored_json);
    if (blob_to_store != nullptr) {
      stmt.bind_blob(6, blob_to_store->data(), blob_to_store->size());
    } else {
      stmt.bind_null(6);
    }
    stmt.step_done();
    return;
  }
  std::string legacy_json;
  if (external_blob != nullptr) {
    json expanded = data;
    expanded["points"] = unpack_stroke_points_blob(*external_blob);
    legacy_json = expanded.dump();
  } else {
    legacy_json = data.dump();
  }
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
  stmt.bind_text(5, legacy_json);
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

void check_contiguous_element_indexes_for_layers(
    Database& db, const std::unordered_set<std::string>& layer_ids) {
  if (layer_ids.empty()) return;
  Statement stmt(db.get(),
                 "SELECT element_index FROM elements WHERE layer_id=? "
                 "ORDER BY element_index;");
  for (const auto& layer_id : layer_ids) {
    stmt.reset();
    stmt.bind_text(1, layer_id);
    int64_t expected = 0;
    while (stmt.step_row()) {
      if (stmt.column_int64(0) != expected) {
        throw CoreError("invalid_order",
                        "elements indexes must be contiguous from 0");
      }
      ++expected;
    }
  }
}

void validate_document_invariants(
    Database& db, const std::string& kind, bool check_pages_and_layers,
    const std::unordered_set<std::string>& touched_layers,
    bool check_all_elements) {
  if (check_pages_and_layers) {
    // Page count / ordering.
    const auto page_ids = ids_of(db, "SELECT id FROM pages ORDER BY page_index, id;");
    if (kind == "infinite" && page_ids.size() != 1) {
      throw CoreError("invalid_structure",
                      "Infinite documents must have exactly one page");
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
    if (kind != "book") {
      Statement note_pages(db.get(), "SELECT COUNT(*) FROM pages WHERE is_note_page != 0;");
      note_pages.step_row();
      if (note_pages.column_int64(0) != 0) {
        throw CoreError("invalid_structure",
                        "Only book documents may contain note pages");
      }
    }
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
  }
  if (check_all_elements) {
    check_contiguous_indexes(db, "elements", "layer_id", "element_index");
  } else {
    check_contiguous_element_indexes_for_layers(db, touched_layers);
  }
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
  if (request.contains("paper") && !request["paper"].is_object()) {
    throw CoreError("bad_request", "paper must be an object");
  }
  const json paper = request.contains("paper") ? request["paper"] : json::object();
  std::string preset = optional_string_field(paper, "preset").value_or("A4");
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
    const double mm_width = optional_number_field(paper, "width").value_or(210.0);
    const double mm_height = optional_number_field(paper, "height").value_or(297.0);
    if (!(mm_width >= 50 && mm_width <= 2000) || !(mm_height >= 50 && mm_height <= 2000)) {
      throw CoreError("bad_request", "Custom paper must be between 50 and 2000 mm");
    }
    width = mm_width * 72.0 / 25.4;
    height = mm_height * 72.0 / 25.4;
  } else {
    throw CoreError("bad_request", "Unknown paper preset: " + preset);
  }
  const bool landscape = optional_bool_field(paper, "landscape", false);
  if (landscape) std::swap(width, height);
  const std::string background = optional_string_field(paper, "background").value_or("blank");
  if (!is_valid_page_background(background)) {
    throw CoreError("bad_request", "Unknown page background");
  }
  return json{{"preset", preset},
              {"width", width},
              {"height", height},
              {"landscape", landscape},
              {"background", background}};
}

std::string validate_title(const std::string& raw) {
  const std::string trimmed = trim(raw);
  if (trimmed.empty()) return "Untitled";
  // Titles are capped at 500 UTF-8 bytes. Copy complete code points so a
  // multi-byte character is never split (which would create invalid UTF-8 in
  // SQLite and break every later JSON catalog response).
  std::string title;
  title.reserve(std::min<size_t>(trimmed.size(), 500));
  for (size_t i = 0; i < trimmed.size();) {
    const unsigned char lead = static_cast<unsigned char>(trimmed[i]);
    size_t length = 0;
    if (lead < 0x80) {
      length = 1;
    } else if ((lead & 0xE0) == 0xC0) {
      length = 2;
    } else if ((lead & 0xF0) == 0xE0) {
      length = 3;
    } else if ((lead & 0xF8) == 0xF0) {
      length = 4;
    } else {
      ++i;
      continue;
    }
    if (i + length > trimmed.size()) break;
    bool valid = true;
    for (size_t j = 1; j < length; ++j) {
      if ((static_cast<unsigned char>(trimmed[i + j]) & 0xC0) != 0x80) {
        valid = false;
        break;
      }
    }
    if (valid && length == 2) {
      valid = lead >= 0xC2;
    } else if (valid && length == 3) {
      const unsigned char second = static_cast<unsigned char>(trimmed[i + 1]);
      if (lead == 0xE0) valid = second >= 0xA0;
      else if (lead == 0xED) valid = second <= 0x9F;
    } else if (valid && length == 4) {
      const unsigned char second = static_cast<unsigned char>(trimmed[i + 1]);
      if (lead == 0xF0) valid = second >= 0x90;
      else if (lead == 0xF4) valid = second <= 0x8F;
      else if (lead > 0xF4) valid = false;
    }
    if (!valid) {
      ++i;
      continue;
    }
    if (title.size() + length > 500) break;
    title.append(trimmed, i, length);
    i += length;
  }
  return title.empty() ? "Untitled" : title;
}

Database create_new_document_db(const fs::path& path) {
  if (path_entry_exists(path)) {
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
  try {
    const int64_t app_id = pragma_int(db, "application_id");
    const int64_t version = pragma_int(db, "user_version");
    if (app_id != kApplicationId) {
      throw CoreError("invalid_document_format",
                      "Not a Meowo document: " + path.filename().string());
    }
    if (version != 2 && version != kDocumentSchemaVersion) {
      throw CoreError(version == 1 ? "legacy_document_format"
                                   : "unsupported_document_version",
                      "Unsupported document version " + std::to_string(version));
    }
    std::vector<std::string> required_page_columns = {
        "id", "page_index", "width", "height", "background",
        "is_note_page", "source_index", "source_asset_id",
        "body_json", "text_content"};
    std::vector<std::string> required_element_columns = {
        "id", "layer_id", "element_index", "kind", "data_json"};
    if (version >= 3) {
      required_page_columns.push_back("margin_json");
      required_element_columns.push_back("points_blob");
    }
    const bool schema_complete =
        table_has_columns(db, "document",
                          {"id", "title", "kind", "created_at", "updated_at",
                           "paper_json", "book_json", "brushes_json"},
                          {"id"}) &&
        table_has_columns(db, "pages", required_page_columns, {"id"}) &&
        table_has_columns(db, "layers",
                          {"id", "page_id", "layer_index", "name", "visible",
                           "locked", "opacity"},
                          {"id"}) &&
        table_has_columns(db, "elements", required_element_columns, {"id"}) &&
        table_has_columns(db, "assets",
                          {"id", "name", "mime", "kind", "size", "bytes"},
                          {"id"});
    if (!schema_complete) {
      throw CoreError("invalid_document_format", "Document schema is incomplete");
    }
    {
      Statement count(db.get(), "SELECT COUNT(*) FROM document;");
      count.step_row();
      if (count.column_int64(0) != 1) {
        throw CoreError("invalid_document_format",
                        "Document database must contain exactly one document row");
      }
    }
    {
      Statement meta(db.get(),
                     "SELECT kind, title, paper_json, book_json, brushes_json "
                     "FROM document;");
      if (!meta.step_row()) {
        throw CoreError("invalid_document_format", "Document row missing");
      }
      const std::string kind = meta.column_text(0);
      if (kind != "paged" && kind != "infinite" && kind != "book") {
        throw CoreError("invalid_document_format", "Invalid document kind");
      }
      if (!is_valid_utf8(meta.column_text(1))) {
        throw CoreError("invalid_document_format", "Document title is not valid UTF-8");
      }
      const json paper = parse_json_strict(meta.column_text(2), "paper_json");
      if (!paper.is_object()) {
        throw CoreError("invalid_document_format", "paper_json must be an object");
      }
      if (!meta.is_null(3)) {
        const json book = parse_json_strict(meta.column_text(3), "book_json");
        if (!book.is_object()) {
          throw CoreError("invalid_document_format", "book_json must be an object");
        }
        validate_book_payload(book);
      }
      const json brushes = parse_json_strict(meta.column_text(4), "brushes_json");
      if (!brushes.is_object()) {
        throw CoreError("invalid_document_format", "brushes_json must be an object");
      }
    }
  } catch (const CoreError& e) {
    if (e.code() == "invalid_document_format" ||
        e.code() == "legacy_document_format" ||
        e.code() == "unsupported_document_version") {
      throw;
    }
    if (sqlite_error_code_is_transient(db.error_code())) {
      // Read-only/WAL initialization, busy and I/O failures are not format
      // corruption; preserve the storage error so callers can retry safely.
      throw;
    }
    if (e.code() == "storage_failed") {
      throw CoreError("invalid_document_format",
                      "Corrupt or invalid document database: " + e.message());
    }
    throw;
  }
}

Database open_document_db(const fs::path& path, bool read_only) {
  std::error_code ec;
  const auto link_status = fs::symlink_status(path, ec);
  if (ec == std::errc::no_such_file_or_directory || ec == std::errc::not_a_directory) {
    throw CoreError("document_not_found", "Document file not found");
  }
  if (ec) {
    throw CoreError("storage_open_failed", "Unable to inspect document file: " + ec.message());
  }
  if (!fs::exists(link_status)) {
    throw CoreError("document_not_found", "Document file not found");
  }
  if (fs::is_symlink(link_status)) {
    throw CoreError("invalid_document_format", "Document file must not be a symbolic link");
  }
  if (!fs::is_regular_file(link_status)) {
    throw CoreError("invalid_document_format", "Document path is not a regular file");
  }
  if (read_only) {
    const bool has_sidecars =
        path_entry_exists(fs::path(path.string() + "-wal")) ||
        path_entry_exists(fs::path(path.string() + "-shm"));
    try {
      Database db = Database::open_readonly(path);
      validate_document_db(db, path);
      db.exec("PRAGMA query_only=ON;");
      db.exec("PRAGMA foreign_keys=ON;");
      return db;
    } catch (const CoreError& e) {
      if (e.code() == "invalid_document_format" || e.code() == "legacy_document_format" ||
          e.code() == "unsupported_document_version") {
        throw;
      }
      if (!has_sidecars) {
        try {
          Database db = Database::open_readonly_immutable(path);
          validate_document_db(db, path);
          db.exec("PRAGMA query_only=ON;");
          db.exec("PRAGMA foreign_keys=ON;");
          return db;
        } catch (const CoreError& immutable_error) {
          if (immutable_error.code() == "invalid_document_format" ||
              immutable_error.code() == "legacy_document_format" ||
              immutable_error.code() == "unsupported_document_version") {
            throw;
          }
        }
      }
      throw;
    }
  }
  Database db(path, SQLITE_OPEN_READWRITE);
  validate_document_db(db, path);
  db.exec("PRAGMA foreign_keys=ON;");
  db.exec("PRAGMA journal_mode=WAL;");
  db.exec("PRAGMA synchronous=FULL;");
  if (pragma_int(db, "user_version") == 2) {
    // Non-destructive atomic v2 -> v3 online migration (D-054).
    // Read-only opens never reach this path and leave v2 files untouched.
    Transaction tx(db);
    if (!table_has_column(db, "pages", "margin_json")) {
      db.exec("ALTER TABLE pages ADD COLUMN margin_json TEXT NOT NULL DEFAULT '{}';");
    }
    if (!table_has_column(db, "elements", "points_blob")) {
      db.exec("ALTER TABLE elements ADD COLUMN points_blob BLOB;");
    }
    db.exec("PRAGMA user_version=" + std::to_string(kDocumentSchemaVersion) + ";");
    tx.commit();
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
  const auto text = optional_string_field(page, "textContent");
  insert_or_update_page(db, page, true, text.value_or(""), db_is_schema_v3(db));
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
  const json paper = parse_json_strict(stmt.column_text(5), "paper_json");
  if (!paper.is_object()) {
    throw CoreError("invalid_document_format", "paper_json must be an object");
  }
  meta["paper"] = paper;
  if (stmt.is_null(6)) {
    meta["book"] = nullptr;
  } else {
    const json book = parse_json_strict(stmt.column_text(6), "book_json");
    if (!book.is_object()) {
      throw CoreError("invalid_document_format", "book_json must be an object");
    }
    validate_book_payload(book);
    meta["book"] = book;
  }
  const json brushes = parse_json_strict(stmt.column_text(7), "brushes_json");
  if (!brushes.is_object()) {
    throw CoreError("invalid_document_format", "brushes_json must be an object");
  }
  meta["brushes"] = brushes;
  return meta;
}

json load_pages(Database& db) {
  const bool v3 = db_is_schema_v3(db);
  const char* sql = v3
      ? "SELECT p.id, p.page_index, p.width, p.height, p.background, "
        "p.is_note_page, p.source_index, p.source_asset_id, "
        "(p.body_json IS NOT NULL AND p.body_json != ''), "
        "COALESCE(c.cnt, 0), p.margin_json "
        "FROM pages p "
        "LEFT JOIN (SELECT l.page_id AS page_id, COUNT(*) AS cnt "
        "           FROM elements e JOIN layers l ON l.id = e.layer_id "
        "           GROUP BY l.page_id) c ON c.page_id = p.id "
        "ORDER BY p.page_index, p.id;"
      : "SELECT p.id, p.page_index, p.width, p.height, p.background, "
        "p.is_note_page, p.source_index, p.source_asset_id, "
        "(p.body_json IS NOT NULL AND p.body_json != ''), "
        "COALESCE(c.cnt, 0) "
        "FROM pages p "
        "LEFT JOIN (SELECT l.page_id AS page_id, COUNT(*) AS cnt "
        "           FROM elements e JOIN layers l ON l.id = e.layer_id "
        "           GROUP BY l.page_id) c ON c.page_id = p.id "
        "ORDER BY p.page_index, p.id;";
  Statement stmt(db.get(), sql);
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
              {"hasBody", stmt.column_int(8) != 0},
              {"annotationCount", stmt.column_int64(9)}};
    if (v3 && !stmt.is_null(10)) {
      const std::string raw_margin = stmt.column_text(10);
      if (!raw_margin.empty() && raw_margin != "{}") {
        const json parsed_json = parse_json_strict(raw_margin, "pages.margin_json");
        const ParsedMargins parsed =
            parse_and_validate_margins(parsed_json, "invalid_document_format");
        if (!parsed.is_zero()) page["margins"] = parsed.to_json();
      }
    }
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
  const bool v3 = db_is_schema_v3(db);
  Statement page_stmt(
      db.get(),
      v3 ? "SELECT id, page_index, width, height, background, is_note_page, source_index, "
           "source_asset_id, body_json, text_content, margin_json FROM pages WHERE id=?;"
         : "SELECT id, page_index, width, height, background, is_note_page, source_index, "
           "source_asset_id, body_json, text_content FROM pages WHERE id=?;");
  page_stmt.bind_text(1, resolved_id);
  if (!page_stmt.step_row()) throw CoreError("page_not_found", "Page not found");
  json body = nullptr;
  if (!page_stmt.is_null(8)) {
    body = parse_json_strict(page_stmt.column_text(8), "pages.body_json");
    if (!body.is_object()) {
      throw CoreError("invalid_document_format", "Page body must be an object");
    }
  }
  constexpr size_t kMaxPageTextBytes = kMaxPageTextContentBytes;
  const std::string text_content =
      truncate_utf8(sanitize_utf8(page_stmt.column_text(9)), kMaxPageTextBytes);
  json page{{"id", page_stmt.column_text(0)},
            {"index", page_stmt.column_int(1)},
            {"width", page_stmt.column_double(2)},
            {"height", page_stmt.column_double(3)},
            {"background", page_stmt.column_text(4)},
            {"isNotePage", page_stmt.column_int(5) != 0},
            {"sourceIndex", page_stmt.is_null(6) ? json(nullptr) : json(page_stmt.column_int(6))},
            {"sourceAssetId", page_stmt.is_null(7) ? json(nullptr) : json(page_stmt.column_text(7))},
            {"body", std::move(body)},
            {"textContent", text_content}};
  if (v3 && !page_stmt.is_null(10)) {
    const std::string raw_margin = page_stmt.column_text(10);
    if (!raw_margin.empty() && raw_margin != "{}") {
      const json parsed_json = parse_json_strict(raw_margin, "pages.margin_json");
      const ParsedMargins parsed =
          parse_and_validate_margins(parsed_json, "invalid_document_format");
      if (!parsed.is_zero()) page["margins"] = parsed.to_json();
    }
  }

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
        v3 ? "SELECT id, kind, data_json, points_blob FROM elements WHERE layer_id=? "
             "ORDER BY element_index, id;"
           : "SELECT id, kind, data_json FROM elements WHERE layer_id=? "
             "ORDER BY element_index, id;");
    element_stmt.bind_text(1, layer["id"].get<std::string>());
    while (element_stmt.step_row()) {
      const std::string element_id = element_stmt.column_text(0);
      const std::string kind = element_stmt.column_text(1);
      json parsed = parse_json_strict(element_stmt.column_text(2), "elements.data_json");
      if (!parsed.is_object() || json_string(parsed, "id") != element_id ||
          json_string(parsed, "type") != kind) {
        throw CoreError("invalid_document_format", "Element metadata does not match its row");
      }
      if (v3 && kind == "stroke" && !element_stmt.is_null(3)) {
        parsed["points"] = unpack_stroke_points_blob(element_stmt.column_blob(3));
      }
      try {
        validate_element_payload(parsed);
      } catch (const CoreError&) {
        throw CoreError("invalid_document_format", "Element data is invalid");
      }
      elements.push_back(std::move(parsed));
    }
    layer["elements"] = std::move(elements);
    layers.push_back(std::move(layer));
  }
  page["layers"] = std::move(layers);
  return page;
}

std::vector<uint8_t> load_page_packed(Database& db, const std::string& page_id,
                                      int page_index) {
  std::string resolved_id = page_id;
  if (resolved_id.empty()) {
    Statement stmt(db.get(), "SELECT id FROM pages WHERE page_index=?;");
    stmt.bind_int(1, page_index);
    if (!stmt.step_row()) throw CoreError("page_not_found", "Page not found");
    resolved_id = stmt.column_text(0);
  }
  const bool v3 = db_is_schema_v3(db);
  Statement page_stmt(
      db.get(),
      v3 ? "SELECT id, page_index, width, height, background, is_note_page, source_index, "
           "source_asset_id, body_json, text_content, margin_json FROM pages WHERE id=?;"
         : "SELECT id, page_index, width, height, background, is_note_page, source_index, "
           "source_asset_id, body_json, text_content FROM pages WHERE id=?;");
  page_stmt.bind_text(1, resolved_id);
  if (!page_stmt.step_row()) throw CoreError("page_not_found", "Page not found");
  json body = nullptr;
  if (!page_stmt.is_null(8)) {
    body = parse_json_strict(page_stmt.column_text(8), "pages.body_json");
    if (!body.is_object()) {
      throw CoreError("invalid_document_format", "Page body must be an object");
    }
  }
  constexpr size_t kMaxPageTextBytes = kMaxPageTextContentBytes;
  const std::string text_content =
      truncate_utf8(sanitize_utf8(page_stmt.column_text(9)), kMaxPageTextBytes);
  json page{{"id", page_stmt.column_text(0)},
            {"index", page_stmt.column_int(1)},
            {"width", page_stmt.column_double(2)},
            {"height", page_stmt.column_double(3)},
            {"background", page_stmt.column_text(4)},
            {"isNotePage", page_stmt.column_int(5) != 0},
            {"sourceIndex", page_stmt.is_null(6) ? json(nullptr) : json(page_stmt.column_int(6))},
            {"sourceAssetId", page_stmt.is_null(7) ? json(nullptr) : json(page_stmt.column_text(7))},
            {"body", std::move(body)},
            {"textContent", text_content}};
  if (v3 && !page_stmt.is_null(10)) {
    const std::string raw_margin = page_stmt.column_text(10);
    if (!raw_margin.empty() && raw_margin != "{}") {
      const json parsed_json = parse_json_strict(raw_margin, "pages.margin_json");
      const ParsedMargins parsed =
          parse_and_validate_margins(parsed_json, "invalid_document_format");
      if (!parsed.is_zero()) page["margins"] = parsed.to_json();
    }
  }

  struct PackedStrokeEntry {
    std::string id;
    uint32_t point_count = 0;
    // Raw little-endian float32[3] * point_count bytes.
    std::vector<uint8_t> raw_floats;
  };
  std::vector<PackedStrokeEntry> packed_strokes;
  size_t stroke_table_bytes = 4;  // uint32 stroke_count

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
        v3 ? "SELECT id, kind, data_json, points_blob FROM elements WHERE layer_id=? "
             "ORDER BY element_index, id;"
           : "SELECT id, kind, data_json FROM elements WHERE layer_id=? "
             "ORDER BY element_index, id;");
    element_stmt.bind_text(1, layer["id"].get<std::string>());
    while (element_stmt.step_row()) {
      const std::string element_id = element_stmt.column_text(0);
      const std::string kind = element_stmt.column_text(1);
      json parsed = parse_json_strict(element_stmt.column_text(2), "elements.data_json");
      if (!parsed.is_object() || json_string(parsed, "id") != element_id ||
          json_string(parsed, "type") != kind) {
        throw CoreError("invalid_document_format", "Element metadata does not match its row");
      }
      if (kind == "stroke") {
        if (v3 && !element_stmt.is_null(3)) {
          const std::vector<uint8_t> blob = element_stmt.column_blob(3);
          if (blob.size() < kStrokePointsBlobHeaderBytes ||
              read_le_u32(blob.data()) != kStrokePointsBlobMagic) {
            throw CoreError("invalid_document_format", "Corrupt stroke points_blob");
          }
          const uint32_t count = read_le_u32(blob.data() + 4);
          const size_t raw_bytes =
              static_cast<size_t>(count) * kStrokePointsBlobPointBytes;
          if (blob.size() != kStrokePointsBlobHeaderBytes + raw_bytes) {
            throw CoreError("invalid_document_format", "Stroke points_blob size mismatch");
          }
          const uint8_t* ptr = blob.data() + kStrokePointsBlobHeaderBytes;
          for (uint32_t i = 0; i < count; ++i) {
            const float x = read_le_f32(ptr);
            const float y = read_le_f32(ptr + 4);
            const float p = read_le_f32(ptr + 8);
            if (!std::isfinite(x) || !std::isfinite(y) || !std::isfinite(p)) {
              throw CoreError("invalid_document_format", "Non-finite value in points_blob");
            }
            ptr += kStrokePointsBlobPointBytes;
          }
          parsed.erase("points");
          try {
            validate_element_payload(parsed);
          } catch (const CoreError&) {
            throw CoreError("invalid_document_format", "Element data is invalid");
          }
          PackedStrokeEntry entry;
          entry.id = element_id;
          entry.point_count = count;
          entry.raw_floats.assign(blob.begin() + kStrokePointsBlobHeaderBytes,
                                  blob.end());
          stroke_table_bytes += 4 + entry.id.size() + 4 + entry.raw_floats.size();
          packed_strokes.push_back(std::move(entry));
        } else {
          try {
            validate_element_payload(parsed);
          } catch (const CoreError&) {
            throw CoreError("invalid_document_format", "Element data is invalid");
          }
          if (parsed.contains("points") && parsed["points"].is_array()) {
            const std::vector<uint8_t> mpt1 = pack_stroke_points_blob(parsed["points"]);
            const uint32_t count = read_le_u32(mpt1.data() + 4);
            parsed.erase("points");
            PackedStrokeEntry entry;
            entry.id = element_id;
            entry.point_count = count;
            entry.raw_floats.assign(mpt1.begin() + kStrokePointsBlobHeaderBytes,
                                    mpt1.end());
            stroke_table_bytes += 4 + entry.id.size() + 4 + entry.raw_floats.size();
            packed_strokes.push_back(std::move(entry));
          }
        }
      } else {
        try {
          validate_element_payload(parsed);
        } catch (const CoreError&) {
          throw CoreError("invalid_document_format", "Element data is invalid");
        }
      }
      elements.push_back(std::move(parsed));
    }
    layer["elements"] = std::move(elements);
    layers.push_back(std::move(layer));
  }
  page["layers"] = std::move(layers);

  const std::string header_json = json_dump(page);
  if (header_json.size() > kMaxPackedJsonBytes) {
    throw CoreError("internal_error", "Packed page header exceeds safety limit");
  }
  std::vector<uint8_t> out;
  out.resize(8 + header_json.size() + stroke_table_bytes);
  uint8_t* dst = out.data();
  write_le_u32(dst, kPackedWireMagic);
  write_le_u32(dst + 4, static_cast<uint32_t>(header_json.size()));
  dst += 8;
  if (!header_json.empty()) {
    std::memcpy(dst, header_json.data(), header_json.size());
    dst += header_json.size();
  }
  write_le_u32(dst, static_cast<uint32_t>(packed_strokes.size()));
  dst += 4;
  for (const auto& entry : packed_strokes) {
    write_le_u32(dst, static_cast<uint32_t>(entry.id.size()));
    dst += 4;
    if (!entry.id.empty()) {
      std::memcpy(dst, entry.id.data(), entry.id.size());
      dst += entry.id.size();
    }
    write_le_u32(dst, entry.point_count);
    dst += 4;
    if (!entry.raw_floats.empty()) {
      std::memcpy(dst, entry.raw_floats.data(), entry.raw_floats.size());
      dst += entry.raw_floats.size();
    }
  }
  return out;
}

PackedRequest decode_mpk1_request(const uint8_t* payload, size_t payload_size) {
  if (!payload || payload_size < 12) {
    throw CoreError("bad_request", "MPK1 payload is truncated");
  }
  if (read_le_u32(payload) != kPackedWireMagic) {
    throw CoreError("bad_request", "Unknown MPK1 payload magic");
  }
  const uint32_t json_len = read_le_u32(payload + 4);
  if (json_len == 0 || json_len > kMaxPackedJsonBytes ||
      static_cast<size_t>(json_len) > payload_size - 12) {
    throw CoreError("bad_request", "MPK1 header length is invalid");
  }
  const std::string_view header_view(reinterpret_cast<const char*>(payload + 8),
                                     json_len);
  if (!is_valid_utf8_view(header_view)) {
    throw CoreError("bad_request", "MPK1 header is not valid UTF-8");
  }
  PackedRequest out;
  try {
    out.header = json::parse(header_view.begin(), header_view.end());
  } catch (const nlohmann::json::exception& e) {
    throw CoreError("bad_request", std::string("Invalid MPK1 JSON: ") + e.what());
  }
  if (!out.header.is_object()) {
    throw CoreError("bad_request", "MPK1 header must be a JSON object");
  }

  size_t pos = 8 + static_cast<size_t>(json_len);
  if (pos + 4 > payload_size) {
    throw CoreError("bad_request", "MPK1 stroke count is missing");
  }
  const uint32_t stroke_count = read_le_u32(payload + pos);
  pos += 4;
  if (stroke_count > kMaxPackedStrokes) {
    throw CoreError("bad_request", "MPK1 stroke count exceeds limit");
  }
  out.stroke_blobs.reserve(stroke_count);
  for (uint32_t s = 0; s < stroke_count; ++s) {
    if (pos + 4 > payload_size) {
      throw CoreError("bad_request", "MPK1 stroke id length is truncated");
    }
    const uint32_t id_len = read_le_u32(payload + pos);
    pos += 4;
    if (id_len == 0 || id_len > 128 || pos + id_len + 4 > payload_size) {
      throw CoreError("bad_request", "MPK1 stroke id is invalid");
    }
    std::string id(reinterpret_cast<const char*>(payload + pos), id_len);
    pos += id_len;
    if (!safe_id(id)) {
      throw CoreError("bad_request", "MPK1 stroke id contains invalid characters");
    }
    const uint32_t pt_count = read_le_u32(payload + pos);
    pos += 4;
    if (pt_count > kMaxPackedPointsPerStroke) {
      throw CoreError("bad_request", "MPK1 stroke point count exceeds limit");
    }
    const size_t raw_bytes =
        static_cast<size_t>(pt_count) * kStrokePointsBlobPointBytes;
    if (raw_bytes > payload_size - pos) {
      throw CoreError("bad_request", "MPK1 stroke points are truncated");
    }
    const uint8_t* ptr = payload + pos;
    for (uint32_t i = 0; i < pt_count; ++i) {
      const float x = read_le_f32(ptr);
      const float y = read_le_f32(ptr + 4);
      const float p = read_le_f32(ptr + 8);
      if (!std::isfinite(x) || !std::isfinite(y) || !std::isfinite(p)) {
        throw CoreError("bad_request", "MPK1 stroke point contains non-finite float");
      }
      ptr += kStrokePointsBlobPointBytes;
    }
    std::vector<uint8_t> mpt1(kStrokePointsBlobHeaderBytes + raw_bytes);
    write_le_u32(mpt1.data(), kStrokePointsBlobMagic);
    write_le_u32(mpt1.data() + 4, pt_count);
    if (raw_bytes > 0) {
      std::memcpy(mpt1.data() + kStrokePointsBlobHeaderBytes, payload + pos,
                  raw_bytes);
    }
    pos += raw_bytes;
    out.stroke_blobs[std::move(id)] = std::move(mpt1);
  }
  if (pos != payload_size) {
    throw CoreError("bad_request", "MPK1 payload has trailing bytes");
  }
  return out;
}

SaveDocumentResult save_document_file_packed(
    const fs::path& path, const json& request,
    const std::unordered_map<std::string, std::vector<uint8_t>>& packed_blobs) {
  Database db = open_document_db(path);
  const bool v3 = db_is_schema_v3(db);
  Transaction tx(db);

  const json before_meta = load_document_meta(db);
  const std::string kind = before_meta.value("kind", "paged");
  const bool pages_or_layers_touched =
      request.contains("deleteLayers") || request.contains("deletePages") ||
      request.contains("upsertPages") || request.contains("upsertLayers") ||
      request.contains("pageOrder") || request.contains("layerOrder");
  bool catalog_dirty =
      request.contains("title") || request.contains("deletePages") ||
      request.contains("deleteLayers") || request.contains("upsertPages");
  std::unordered_set<std::string> touched_layers;

  std::vector<std::string> source_pages_before;
  if (kind == "book" && pages_or_layers_touched) {
    source_pages_before =
        ids_of(db, "SELECT id FROM pages WHERE is_note_page=0 ORDER BY page_index, id;");
  }

  // Deletions first: children before parents.
  if (request.contains("deleteElements")) {
    Statement lookup(db.get(), "SELECT layer_id, kind FROM elements WHERE id=?;");
    Statement del(db.get(), "DELETE FROM elements WHERE id=?;");
    for (const auto& id : require_ids(request["deleteElements"], "deleteElements")) {
      lookup.reset();
      lookup.bind_text(1, id);
      if (lookup.step_row()) {
        touched_layers.insert(lookup.column_text(0));
        const std::string el_kind = lookup.column_text(1);
        if (el_kind == "text" || el_kind == "attachment") catalog_dirty = true;
      }
      del.reset();
      del.bind_text(1, id);
      del.step_done();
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
        const bool new_note = optional_bool_field(page, "isNotePage", false);
        if (exists) {
          Statement original(
              db.get(),
              "SELECT is_note_page, width, height, background, source_index, "
              "source_asset_id, body_json, text_content FROM pages WHERE id=?;");
          original.bind_text(1, id);
          if (!original.step_row()) throw CoreError("page_not_found", "Page not found");
          const bool was_note = original.column_int(0) != 0;
          if (!was_note) {
            const double width = optional_number_field(page, "width").value_or(0.0);
            const double height = optional_number_field(page, "height").value_or(0.0);
            const bool same_size =
                std::abs(width - original.column_double(1)) < 0.0001 &&
                std::abs(height - original.column_double(2)) < 0.0001;
            const std::string background =
                optional_string_field(page, "background").value_or("blank");
            const bool same_bg = background == original.column_text(3);
            const bool original_source_null = original.is_null(4);
            const bool new_source_null =
                !page.contains("sourceIndex") || page["sourceIndex"].is_null();
            const int64_t original_source = original.column_int(4);
            const int64_t new_source =
                new_source_null ? 0 : optional_int64_field(page, "sourceIndex").value_or(0);
            const bool same_source_index =
                original_source_null == new_source_null &&
                (original_source_null || original_source == new_source);
            const bool original_asset_null = original.is_null(5);
            const std::string original_asset =
                original_asset_null ? std::string() : original.column_text(5);
            const bool new_asset_null =
                !page.contains("sourceAssetId") || page["sourceAssetId"].is_null();
            const std::string new_asset =
                new_asset_null ? std::string() : page["sourceAssetId"].get<std::string>();
            const bool same_source_asset =
                original_asset_null == new_asset_null &&
                (original_asset_null || original_asset == new_asset);
            if (new_note || !same_size || !same_bg || !same_source_index ||
                !same_source_asset) {
              throw CoreError("book_source_immutable",
                              "Book source pages cannot be modified or reordered");
            }
            const bool original_body_null = original.is_null(6);
            json original_body = nullptr;
            if (!original_body_null) {
              original_body = parse_json_strict(original.column_text(6), "pages.body_json");
              if (!original_body.is_object()) {
                throw CoreError("invalid_document_format", "Page body must be an object");
              }
            }
            json new_body = nullptr;
            if (page.contains("body") && !page["body"].is_null()) {
              new_body = page["body"];
            }
            const bool same_body =
                (original_body_null && new_body.is_null()) ||
                (!original_body_null && !new_body.is_null() &&
                 original_body == new_body);
            if (!same_body) {
              throw CoreError("book_source_immutable",
                              "Book source page body cannot be modified");
            }
            const std::string original_text =
                original.is_null(7) ? std::string() : original.column_text(7);
            if (page.contains("textContent")) {
              const auto new_text = optional_string_field(page, "textContent").value_or("");
              if (new_text != original_text) {
                throw CoreError("book_source_immutable",
                                "Book source page text cannot be modified");
              }
            }
          } else if (!new_note) {
            throw CoreError("book_source_immutable", "Note pages cannot become source pages");
          }
        } else if (!new_note) {
          throw CoreError("book_source_immutable",
                          "New pages in a book must be note pages");
        }
      }
      const auto text_content = optional_string_field(page, "textContent");
      insert_or_update_page(db, page, false, text_content.value_or(""), v3);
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
    Statement lookup_prev(db.get(), "SELECT layer_id, kind FROM elements WHERE id=?;");
    for (const auto& item : request["upsertElements"]) {
      if (item.is_object()) {
        if (item.contains("id") && item["id"].is_string()) {
          lookup_prev.reset();
          lookup_prev.bind_text(1, item["id"].get<std::string>());
          if (lookup_prev.step_row()) {
            touched_layers.insert(lookup_prev.column_text(0));
            const std::string prev_kind = lookup_prev.column_text(1);
            if (prev_kind == "text" || prev_kind == "attachment") {
              catalog_dirty = true;
            }
          }
        }
        if (item.contains("layerId") && item["layerId"].is_string()) {
          touched_layers.insert(item["layerId"].get<std::string>());
        }
        if (item.contains("data") && item["data"].is_object() &&
            item["data"].contains("type") && item["data"]["type"].is_string()) {
          const std::string& el_type =
              item["data"]["type"].get_ref<const std::string&>();
          if (el_type == "text" || el_type == "attachment") catalog_dirty = true;
        }
      }
      insert_or_update_element(db, item, v3,
                               packed_blobs.empty() ? nullptr : &packed_blobs);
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
      const std::string page_id = require_string_field(entry, "pageId");
      if (!safe_id(page_id)) throw CoreError("bad_request", "Invalid pageId in layerOrder");
      if (!entry.contains("ids")) {
        throw CoreError("bad_request", "layerOrder entry is missing ids");
      }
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
      const std::string layer_id = require_string_field(entry, "layerId");
      if (!safe_id(layer_id)) throw CoreError("bad_request", "Invalid layerId in elementOrder");
      if (!entry.contains("ids")) {
        throw CoreError("bad_request", "elementOrder entry is missing ids");
      }
      const auto ids = require_ids(entry["ids"], "elementOrder.ids");
      require_order_matches(ids_of_layer_elements(db, layer_id), ids, "elementOrder");
      renumber_elements(db, layer_id, ids);
      touched_layers.insert(layer_id);
    }
  }

  if (request.contains("title")) {
    const std::string title = require_string_field(request, "title", true);
    Statement stmt(db.get(), "UPDATE document SET title=?;");
    stmt.bind_text(1, validate_title(title));
    stmt.step_done();
  }
  if (request.contains("brushes")) {
    if (!request["brushes"].is_object()) {
      throw CoreError("bad_request", "brushes must be an object");
    }
    Statement stmt(db.get(), "UPDATE document SET brushes_json=?;");
    stmt.bind_text(1, request["brushes"].dump());
    stmt.step_done();
  }

  if (kind == "book" && pages_or_layers_touched) {
    validate_book_source_order(db, source_pages_before);
  }
  validate_document_invariants(db, kind, pages_or_layers_touched,
                               touched_layers, false);

  const int64_t updated_at = now_ms();
  Statement touch(db.get(), "UPDATE document SET updated_at=?;");
  touch.bind_int64(1, updated_at);
  touch.step_done();

  tx.commit();
  return SaveDocumentResult{json{{"updatedAt", updated_at}}, catalog_dirty,
                            updated_at};
}

SaveDocumentResult save_document_file_detailed(const fs::path& path,
                                               const json& request) {
  static const std::unordered_map<std::string, std::vector<uint8_t>> kEmptyBlobs;
  return save_document_file_packed(path, request, kEmptyBlobs);
}

json save_document_file(const fs::path& path, const json& request) {
  return save_document_file_detailed(path, request).payload;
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

void copy_document_snapshot(const fs::path& source, const fs::path& target,
                            bool overwrite) {
  const fs::path parent =
      target.parent_path().empty() ? fs::path(".") : target.parent_path();
  if (!is_directory_path(parent)) {
    throw CoreError("target_directory_missing", "Target directory does not exist");
  }
  Database db = open_document_db(source, true);
  const fs::path temp = target.string() + ".tmp-" + new_id();
  TempPath cleanup(temp);
  TempPath cleanup_wal(fs::path(temp.string() + "-wal"));
  TempPath cleanup_shm(fs::path(temp.string() + "-shm"));
  TempPath cleanup_journal(fs::path(temp.string() + "-journal"));
  db.backup_to(temp);
  {
    // Standalone exports must not reference -wal/-shm sidecars.
    Database exported(temp);
    exported.exec("PRAGMA journal_mode=DELETE;");
  }
  // Remove any leftover temp sidecars once the exported DB is closed.
  remove_path_quietly(fs::path(temp.string() + "-wal"));
  remove_path_quietly(fs::path(temp.string() + "-shm"));
  remove_path_quietly(fs::path(temp.string() + "-journal"));
  std::string message;
  const PublishStatus status = publish_temp_file(temp, target, overwrite, message);
  if (status == PublishStatus::kExists) {
    throw CoreError("target_exists", "Target file already exists");
  }
  if (status == PublishStatus::kFailed) {
    throw CoreError("storage_export_failed",
                    "Unable to finalize document export: " + message);
  }
  cleanup.release();
  cleanup_wal.release();
  cleanup_shm.release();
  cleanup_journal.release();
}

}  // namespace meowo
