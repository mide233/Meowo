#include "document_store.h"

#include "common/error.h"
#include "common/sha256.h"
#include "common/sync_clock.h"

#include <algorithm>
#include <cmath>
#include <cstring>
#include <limits>
#include <set>
#include <unordered_map>
#include <unordered_set>

namespace meowo {

namespace {

constexpr int kMaxPagedPages = 500;
constexpr int kMaxLayersPerPage = 5;
constexpr double kMaxPageDimensionPt = 20000.0;
constexpr double kMaxPageMarginPt = 1200.0;
constexpr size_t kMaxPageTitleBytes = 200;
constexpr size_t kMaxPageTextContentBytes = 256ull * 1024ull;
constexpr uint32_t kStrokePointsBlobMagic = 0x3154504Du;  // "MPT1" LE
constexpr uint32_t kPackedWireMagic = 0x314B504Du;        // "MPK1" LE
constexpr size_t kStrokePointsBlobHeaderBytes = 8;
constexpr size_t kStrokePointsBlobPointBytes = 12;
constexpr size_t kMaxPackedJsonBytes = 64ull * 1024ull * 1024ull;
constexpr uint32_t kMaxPackedStrokes = 500000u;
constexpr uint32_t kMaxPackedPointsPerStroke = 1000000u;

inline void write_le_u32(uint8_t* dst, uint32_t value) {
  dst[0] = static_cast<uint8_t>(value & 0xFFu);
  dst[1] = static_cast<uint8_t>((value >> 8) & 0xFFu);
  dst[2] = static_cast<uint8_t>((value >> 16) & 0xFFu);
  dst[3] = static_cast<uint8_t>((value >> 24) & 0xFFu);
}

inline uint32_t read_le_u32(const uint8_t* src) {
  return static_cast<uint32_t>(src[0]) |
         (static_cast<uint32_t>(src[1]) << 8) |
         (static_cast<uint32_t>(src[2]) << 16) |
         (static_cast<uint32_t>(src[3]) << 24);
}

inline void write_le_f32(uint8_t* dst, float value) {
  uint32_t bits = 0;
  std::memcpy(&bits, &value, sizeof(bits));
  write_le_u32(dst, bits);
}

inline float read_le_f32(const uint8_t* src) {
  const uint32_t bits = read_le_u32(src);
  float value = 0.0f;
  std::memcpy(&value, &bits, sizeof(value));
  return value;
}

inline bool ieee754_f32_bits_finite(uint32_t bits) {
  return (bits & 0x7F800000u) != 0x7F800000u;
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

ParsedMargins parse_and_validate_margins(const json& obj,
                                         const char* error_code) {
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

json parse_json_strict(std::string_view text, const char* field) {
  const json parsed = json::parse(text.begin(), text.end(), nullptr, false);
  if (parsed.is_discarded()) {
    throw CoreError("invalid_document_format",
                    std::string("Invalid JSON metadata in ") + field);
  }
  return parsed;
}

std::string sanitize_page_title(const std::string& raw) {
  std::string collapsed;
  collapsed.reserve(raw.size());
  bool pending_space = false;
  for (size_t i = 0; i < raw.size();) {
    const unsigned char c = static_cast<unsigned char>(raw[i]);
    if (c == '\r' || c == '\n') {
      pending_space = !collapsed.empty();
      ++i;
      continue;
    }
    // Collapse U+2028 (E2 80 A8) and U+2029 (E2 80 A9) to spaces.
    if (c == 0xE2 && i + 2 < raw.size() &&
        static_cast<unsigned char>(raw[i + 1]) == 0x80 &&
        (static_cast<unsigned char>(raw[i + 2]) == 0xA8 ||
         static_cast<unsigned char>(raw[i + 2]) == 0xA9)) {
      pending_space = !collapsed.empty();
      i += 3;
      continue;
    }
    if (c == ' ' || c == '\t') {
      if (!collapsed.empty()) pending_space = true;
      ++i;
      continue;
    }
    if (pending_space) {
      collapsed.push_back(' ');
      pending_space = false;
    }
    collapsed.push_back(raw[i]);
    ++i;
  }
  return truncate_utf8(collapsed, kMaxPageTitleBytes);
}

void validate_page_payload(const json& page) {
  if (!page.is_object()) throw CoreError("bad_request", "Page must be an object");
  const std::string id = require_string_field(page, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Page id is invalid");
  const double width = optional_number_field(page, "width").value_or(0.0);
  const double height = optional_number_field(page, "height").value_or(0.0);
  if (!(width > 0) || !(height > 0) || !std::isfinite(width) ||
      !std::isfinite(height) || width > kMaxPageDimensionPt ||
      height > kMaxPageDimensionPt) {
    throw CoreError("bad_request", "Page size is invalid");
  }
  const std::string background =
      optional_string_field(page, "background").value_or("blank");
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
  if (page.contains("title") && !page["title"].is_null()) {
    if (!page["title"].is_string()) {
      throw CoreError("bad_request", "page title must be a string");
    }
    const std::string& title = page["title"].get_ref<const std::string&>();
    if (!is_valid_utf8(title)) {
      throw CoreError("bad_request", "page title must be valid UTF-8");
    }
  }
  int64_field(page, "index", 0, 0, std::numeric_limits<int>::max());
}

// Serializes stroke metadata JSON skipping the "points" key without deep
// copying the entire nlohmann::json object or allocating per-key json wrappers.
std::string serialize_stroke_metadata_without_points(const json& data) {
  if (!data.contains("points")) {
    return data.dump();
  }
  std::string out;
  out.reserve(192);
  out.push_back('{');
  bool first = true;
  for (auto it = data.begin(); it != data.end(); ++it) {
    if (it.key() == "points") continue;
    if (!first) out.push_back(',');
    first = false;
    out.append(json(it.key()).dump());
    out.push_back(':');
    const json& val = it.value();
    if (val.is_string()) {
      out.append(val.dump());
    } else if (val.is_boolean()) {
      out.append(val.get<bool>() ? "true" : "false");
    } else if (val.is_null()) {
      out.append("null");
    } else {
      out.append(val.dump());
    }
  }
  out.push_back('}');
  return out;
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
      throw CoreError("bad_request",
                      std::string("Expected string ids in ") + field);
    }
    const std::string id = item.get<std::string>();
    if (!safe_id(id)) {
      throw CoreError("bad_request", "Invalid id in " + std::string(field));
    }
    if (!seen.insert(id).second) {
      throw CoreError("bad_request",
                      "Duplicate id in " + std::string(field));
    }
    ids.push_back(id);
  }
  return ids;
}

bool same_set(const std::vector<std::string>& a,
              const std::vector<std::string>& b) {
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

std::vector<std::string> active_doc_page_ids(Database& db,
                                             const std::string& document_id) {
  Statement stmt(
      db,
      "SELECT id FROM pages WHERE document_id = ? AND deleted_at IS NULL "
      "ORDER BY page_index, sort_key, id;");
  stmt.bind_text_static(1, document_id);
  std::vector<std::string> ids;
  while (stmt.step_row()) ids.push_back(stmt.column_text(0));
  return ids;
}

std::vector<std::string> active_source_page_ids(
    Database& db, const std::string& document_id) {
  Statement stmt(
      db,
      "SELECT id FROM pages "
      "WHERE document_id = ? AND deleted_at IS NULL AND is_note_page = 0 "
      "ORDER BY page_index, sort_key, id;");
  stmt.bind_text_static(1, document_id);
  std::vector<std::string> ids;
  while (stmt.step_row()) ids.push_back(stmt.column_text(0));
  return ids;
}

std::vector<std::string> active_page_layer_ids(Database& db,
                                               const std::string& document_id,
                                               const std::string& page_id) {
  Statement stmt(
      db,
      "SELECT id FROM layers "
      "WHERE document_id = ? AND page_id = ? AND deleted_at IS NULL "
      "ORDER BY layer_index, sort_key, id;");
  stmt.bind_text_static(1, document_id);
  stmt.bind_text_static(2, page_id);
  std::vector<std::string> ids;
  while (stmt.step_row()) ids.push_back(stmt.column_text(0));
  return ids;
}

std::vector<std::string> active_layer_element_ids(
    Database& db, const std::string& document_id, const std::string& layer_id) {
  Statement stmt(
      db,
      "SELECT id FROM elements "
      "WHERE document_id = ? AND layer_id = ? AND deleted_at IS NULL "
      "ORDER BY element_index, sort_key, id;");
  stmt.bind_text_static(1, document_id);
  stmt.bind_text_static(2, layer_id);
  std::vector<std::string> ids;
  while (stmt.step_row()) ids.push_back(stmt.column_text(0));
  return ids;
}

void check_contiguous_doc_pages(Database& db, const std::string& document_id) {
  Statement stmt(
      db,
      "SELECT COUNT(*), MIN(page_index), MAX(page_index), "
      "COUNT(DISTINCT page_index) FROM pages "
      "WHERE document_id = ? AND deleted_at IS NULL;");
  stmt.bind_text_static(1, document_id);
  stmt.step_row();
  const int64_t cnt = stmt.column_int64(0);
  if (cnt == 0) return;
  if (stmt.column_int64(1) != 0 || stmt.column_int64(2) != cnt - 1 ||
      stmt.column_int64(3) != cnt) {
    throw CoreError("invalid_order",
                    "pages indexes must be contiguous from 0");
  }
}

void check_contiguous_doc_layers(Database& db, const std::string& document_id) {
  Statement stmt(
      db,
      "SELECT p.id, COUNT(l.id), MIN(l.layer_index), MAX(l.layer_index), "
      "COUNT(DISTINCT l.layer_index) "
      "FROM pages p "
      "LEFT JOIN layers l ON l.page_id = p.id AND l.deleted_at IS NULL "
      "WHERE p.document_id = ? AND p.deleted_at IS NULL "
      "GROUP BY p.id;");
  stmt.bind_text_static(1, document_id);
  while (stmt.step_row()) {
    const int64_t cnt = stmt.column_int64(1);
    if (cnt < 1 || cnt > kMaxLayersPerPage) {
      throw CoreError("layer_limit",
                      "Each page must have between 1 and 5 layers");
    }
    if (stmt.column_int64(2) != 0 || stmt.column_int64(3) != cnt - 1 ||
        stmt.column_int64(4) != cnt) {
      throw CoreError("invalid_order",
                      "layers indexes must be contiguous from 0");
    }
  }
}

void check_contiguous_layer_elements(
    Database& db, const std::unordered_set<std::string>& layer_ids) {
  if (layer_ids.empty()) return;
  Statement stmt(
      db,
      "SELECT COUNT(*), MIN(element_index), MAX(element_index), "
      "COUNT(DISTINCT element_index) "
      "FROM elements WHERE layer_id = ? AND deleted_at IS NULL;");
  for (const auto& lid : layer_ids) {
    stmt.reset();
    stmt.bind_text_static(1, lid);
    stmt.step_row();
    const int64_t cnt = stmt.column_int64(0);
    if (cnt == 0) continue;
    if (stmt.column_int64(1) != 0 || stmt.column_int64(2) != cnt - 1 ||
        stmt.column_int64(3) != cnt) {
      throw CoreError("invalid_order",
                      "elements indexes must be contiguous from 0");
    }
  }
}

}  // namespace

bool is_valid_page_background(const std::string& background) {
  return background == "blank" || background == "ruled" ||
         background == "grid" || background == "dotted" ||
         background == "cornell" || background == "todo" ||
         background == "music" || background == "isometric";
}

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
  const json paper =
      request.contains("paper") ? request["paper"] : json::object();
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
    if (!(mm_width >= 50 && mm_width <= 2000) ||
        !(mm_height >= 50 && mm_height <= 2000)) {
      throw CoreError("bad_request",
                      "Custom paper must be between 50 and 2000 mm");
    }
    width = mm_width * 72.0 / 25.4;
    height = mm_height * 72.0 / 25.4;
  } else {
    throw CoreError("bad_request", "Unknown paper preset: " + preset);
  }
  const bool landscape = optional_bool_field(paper, "landscape", false);
  if (landscape) std::swap(width, height);
  const std::string background =
      optional_string_field(paper, "background").value_or("blank");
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
  std::string title;
  title.reserve(std::min<size_t>(trimmed.size(), 500));
  for (size_t i = 0; i < trimmed.size();) {
    const unsigned char lead = static_cast<unsigned char>(trimmed[i]);
    size_t length = 0;
    if (lead < 0x80) length = 1;
    else if ((lead & 0xE0) == 0xC0) length = 2;
    else if ((lead & 0xF0) == 0xE0) length = 3;
    else if ((lead & 0xF8) == 0xF0) length = 4;
    else {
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

std::vector<uint8_t> pack_stroke_points_blob(const json& points) {
  if (!points.is_array()) {
    throw CoreError("bad_request", "Stroke points must be an array");
  }
  if (points.size() > static_cast<size_t>(kMaxPackedPointsPerStroke)) {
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
    // Strict finite float32 check after double->float cast (catches overflow to Inf).
    if (!std::isfinite(x) || !std::isfinite(y) || !std::isfinite(p)) {
      throw CoreError("bad_request", "Stroke point overflows finite float32");
    }
    write_le_f32(cursor, x);
    write_le_f32(cursor + 4, y);
    write_le_f32(cursor + 8, p);
    cursor += kStrokePointsBlobPointBytes;
  }
  return out;
}

bool validate_mpt1_blob(const uint8_t* data, size_t size, uint32_t& count_out) {
  if (!data || size < kStrokePointsBlobHeaderBytes) return false;
  if (read_le_u32(data) != kStrokePointsBlobMagic) return false;
  const uint32_t count = read_le_u32(data + 4);
  if (count > kMaxPackedPointsPerStroke) return false;
  const size_t expected =
      kStrokePointsBlobHeaderBytes +
      static_cast<size_t>(count) * kStrokePointsBlobPointBytes;
  if (size != expected) return false;
  const uint8_t* ptr = data + kStrokePointsBlobHeaderBytes;
  for (uint32_t i = 0; i < count; ++i) {
    if (!ieee754_f32_bits_finite(read_le_u32(ptr)) ||
        !ieee754_f32_bits_finite(read_le_u32(ptr + 4)) ||
        !ieee754_f32_bits_finite(read_le_u32(ptr + 8))) {
      return false;
    }
    ptr += kStrokePointsBlobPointBytes;
  }
  count_out = count;
  return true;
}

json unpack_stroke_points_blob(const uint8_t* data, size_t size) {
  uint32_t count = 0;
  if (!validate_mpt1_blob(data, size, count)) {
    throw CoreError("invalid_document_format", "Corrupt stroke points_blob");
  }
  json points = json::array();
  const uint8_t* cursor = data + kStrokePointsBlobHeaderBytes;
  for (uint32_t i = 0; i < count; ++i) {
    const double x = static_cast<double>(read_le_f32(cursor));
    const double y = static_cast<double>(read_le_f32(cursor + 4));
    const double p = static_cast<double>(read_le_f32(cursor + 8));
    points.push_back(json::array({x, y, p}));
    cursor += kStrokePointsBlobPointBytes;
  }
  return points;
}

void validate_element_payload(const json& data) {
  const std::string type = json_string(data, "type");
  const auto check_number = [&](const char* key) {
    if (!data.contains(key) || data[key].is_null()) return;
    const auto value = optional_number_field(data, key);
    if (!value || !std::isfinite(*value)) {
      throw CoreError("bad_request",
                      std::string("Invalid numeric element field: ") + key);
    }
  };
  for (const char* key : {"x", "y", "w", "h", "width", "fontSize", "lineHeight",
                          "opacity", "rotation", "cropLeft", "cropTop",
                          "cropRight", "cropBottom", "size"}) {
    check_number(key);
  }
  if (data.contains("opacity") && !data["opacity"].is_null()) {
    const double opacity = data["opacity"].get<double>();
    if (opacity < 0.0 || opacity > 1.0) {
      throw CoreError("bad_request", "Element opacity must be between 0 and 1");
    }
  }
  for (const char* key : {"color", "align", "markdown", "name", "mime",
                          "assetId", "brush", "fromElementId", "toElementId"}) {
    if (data.contains(key) && !data[key].is_null() && !data[key].is_string()) {
      throw CoreError("bad_request",
                      std::string("Expected string element field: ") + key);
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
    if (has_from &&
        !safe_id(data["fromElementId"].get_ref<const std::string&>())) {
      throw CoreError("bad_request", "Invalid connector fromElementId");
    }
    if (has_to &&
        !safe_id(data["toElementId"].get_ref<const std::string&>())) {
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
      throw CoreError("bad_request",
                      std::string("Expected boolean element field: ") + key);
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
        const double v = coordinate.get<double>();
        if (!std::isfinite(v) || !std::isfinite(static_cast<float>(v))) {
          throw CoreError("bad_request", "Stroke point values must be finite");
        }
      }
    }
  }
  if (type != "stroke" && type != "text" && type != "image" &&
      type != "attachment") {
    throw CoreError("bad_request", "Unknown element type: " + type);
  }
}

std::string extract_element_plain_text(const std::string& kind,
                                       const json& data) {
  if (kind == "text") {
    return json_string(data, "markdown");
  }
  if (kind == "attachment") {
    return json_string(data, "name");
  }
  return {};
}

std::optional<std::string> extract_element_blob_sha256(
    Database& db, const std::string& kind, const json& data) {
  if (kind != "image" && kind != "attachment") return std::nullopt;
  const std::string asset_id = json_string(data, "assetId");
  if (!Sha256::is_valid_hex(asset_id)) return std::nullopt;
  Statement chk(db, "SELECT 1 FROM blobs WHERE sha256 = ? LIMIT 1;");
  chk.bind_text_static(1, asset_id);
  if (chk.step_row()) return asset_id;
  return std::nullopt;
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
      if (!ieee754_f32_bits_finite(read_le_u32(ptr)) ||
          !ieee754_f32_bits_finite(read_le_u32(ptr + 4)) ||
          !ieee754_f32_bits_finite(read_le_u32(ptr + 8))) {
        throw CoreError("bad_request",
                        "MPK1 stroke point contains non-finite float");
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

void insert_page_in_tx(Database& db, const std::string& document_id,
                       const json& page, const SyncStamp& stamp,
                       int64_t now_ts) {
  validate_page_payload(page);
  const std::string id = require_string_field(page, "id");
  const int index = static_cast<int>(
      int64_field(page, "index", 0, 0, std::numeric_limits<int>::max()));
  const std::string sort_key =
      optional_string_field(page, "sortKey")
          .value_or(frac_index::key_for_index(index));
  const double width = optional_number_field(page, "width").value_or(0.0);
  const double height = optional_number_field(page, "height").value_or(0.0);
  const std::string background =
      optional_string_field(page, "background").value_or("blank");
  const bool is_note = optional_bool_field(page, "isNotePage", false);
  std::optional<int> source_index;
  if (page.contains("sourceIndex") && !page["sourceIndex"].is_null()) {
    source_index =
        static_cast<int>(optional_int64_field(page, "sourceIndex").value_or(0));
  }
  std::string margin_json = "{}";
  if (page.contains("margins") && !page["margins"].is_null()) {
    const ParsedMargins parsed =
        parse_and_validate_margins(page["margins"], "bad_request");
    if (!parsed.is_zero()) margin_json = parsed.to_json().dump();
  }
  const std::string page_title =
      (page.contains("title") && page["title"].is_string())
          ? sanitize_page_title(page["title"].get<std::string>())
          : std::string();

  {
    Statement existing(db, "SELECT document_id FROM pages WHERE id = ? LIMIT 1;");
    existing.bind_text_static(1, id);
    if (existing.step_row() && existing.column_text(0) != document_id) {
      throw CoreError("bad_request", "Page belongs to another document");
    }
  }

  Statement stmt(
      db,
      "INSERT INTO pages(id, document_id, sort_key, page_index, width, height, "
      "background, is_note_page, source_index, margin_json, title, updated_at, "
      "hlc, local_seq, deleted_at) "
      "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL) "
      "ON CONFLICT(id) DO UPDATE SET "
      "sort_key=excluded.sort_key, page_index=excluded.page_index, "
      "width=excluded.width, height=excluded.height, "
      "background=excluded.background, is_note_page=excluded.is_note_page, "
      "source_index=excluded.source_index, margin_json=excluded.margin_json, "
      "title=excluded.title, "
      "updated_at=excluded.updated_at, hlc=excluded.hlc, "
      "local_seq=excluded.local_seq, deleted_at=NULL;");
  stmt.bind_text_static(1, id);
  stmt.bind_text_static(2, document_id);
  stmt.bind_text_static(3, sort_key);
  stmt.bind_int(4, index);
  stmt.bind_double(5, width);
  stmt.bind_double(6, height);
  stmt.bind_text_static(7, background);
  stmt.bind_int(8, is_note ? 1 : 0);
  if (source_index) stmt.bind_int(9, *source_index);
  else stmt.bind_null(9);
  stmt.bind_text_static(10, margin_json);
  stmt.bind_text_static(11, page_title);
  stmt.bind_int64(12, now_ts);
  stmt.bind_text_static(13, stamp.hlc);
  stmt.bind_int64(14, stamp.local_seq);
  stmt.step_done();

  // Maintain derived local FTS index for optional sheet title.
  upsert_fts_row(db, "page_title", id, document_id, index, page_title);

  // If caller explicitly supplied textContent (e.g. book source page), store in
  // book_page_texts as well.
  if (page.contains("textContent") && page["textContent"].is_string()) {
    const std::string& tc = page["textContent"].get_ref<const std::string&>();
    if (!tc.empty() && source_index) {
      Statement bpt(
          db,
          "INSERT INTO book_page_texts(document_id, page_index, text_content) "
          "VALUES(?, ?, ?) "
          "ON CONFLICT(document_id, page_index) DO UPDATE SET "
          "text_content=excluded.text_content;");
      bpt.bind_text_static(1, document_id);
      bpt.bind_int(2, *source_index);
      bpt.bind_text_static(3, tc);
      bpt.step_done();
    }
  }
}

void insert_layer_in_tx(Database& db, const std::string& document_id,
                        const json& layer, const SyncStamp& stamp,
                        int64_t now_ts) {
  if (!layer.is_object()) {
    throw CoreError("bad_request", "Layer must be an object");
  }
  const std::string id = require_string_field(layer, "id");
  const std::string page_id = require_string_field(layer, "pageId");
  if (!safe_id(id) || !safe_id(page_id)) {
    throw CoreError("bad_request", "Invalid layer/page id");
  }
  const int index = static_cast<int>(
      int64_field(layer, "index", 0, 0, std::numeric_limits<int>::max()));
  const std::string sort_key =
      optional_string_field(layer, "sortKey")
          .value_or(frac_index::key_for_index(index));
  const std::string name = optional_string_field(layer, "name").value_or("");
  const bool visible = optional_bool_field(layer, "visible", true);
  const bool locked = optional_bool_field(layer, "locked", false);
  const double opacity = optional_number_field(layer, "opacity").value_or(1.0);
  if (!(opacity >= 0.0 && opacity <= 1.0) || !std::isfinite(opacity)) {
    throw CoreError("bad_request", "Layer opacity must be between 0 and 1");
  }
  {
    Statement page_exists(
        db,
        "SELECT 1 FROM pages WHERE id = ? AND document_id = ? "
        "AND deleted_at IS NULL LIMIT 1;");
    page_exists.bind_text_static(1, page_id);
    page_exists.bind_text_static(2, document_id);
    if (!page_exists.step_row()) {
      throw CoreError("bad_request", "Layer references a missing page");
    }
  }
  {
    Statement existing(db,
                       "SELECT document_id, page_id FROM layers WHERE id = ? "
                       "LIMIT 1;");
    existing.bind_text_static(1, id);
    if (existing.step_row()) {
      if (existing.column_text(0) != document_id) {
        throw CoreError("bad_request", "Layer belongs to another document");
      }
      if (existing.column_text(1) != page_id) {
        throw CoreError("bad_request", "Layer cannot move across pages");
      }
    }
  }
  Statement stmt(
      db,
      "INSERT INTO layers(id, page_id, document_id, sort_key, layer_index, "
      "name, visible, locked, opacity, updated_at, hlc, local_seq, deleted_at) "
      "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL) "
      "ON CONFLICT(id) DO UPDATE SET "
      "page_id=excluded.page_id, sort_key=excluded.sort_key, "
      "layer_index=excluded.layer_index, name=excluded.name, "
      "visible=excluded.visible, locked=excluded.locked, "
      "opacity=excluded.opacity, updated_at=excluded.updated_at, "
      "hlc=excluded.hlc, local_seq=excluded.local_seq, deleted_at=NULL;");
  stmt.bind_text_static(1, id);
  stmt.bind_text_static(2, page_id);
  stmt.bind_text_static(3, document_id);
  stmt.bind_text_static(4, sort_key);
  stmt.bind_int(5, index);
  stmt.bind_text_static(6, name);
  stmt.bind_int(7, visible ? 1 : 0);
  stmt.bind_int(8, locked ? 1 : 0);
  stmt.bind_double(9, opacity);
  stmt.bind_int64(10, now_ts);
  stmt.bind_text_static(11, stamp.hlc);
  stmt.bind_int64(12, stamp.local_seq);
  stmt.step_done();
}

void insert_element_in_tx(
    Database& db, const std::string& document_id, const std::string& page_id,
    const json& item, const SyncStamp& stamp, int64_t now_ts,
    const std::unordered_map<std::string, std::vector<uint8_t>>* packed_blobs) {
  if (!item.is_object()) {
    throw CoreError("bad_request", "Element must be an object");
  }
  const std::string id = require_string_field(item, "id");
  const std::string layer_id = require_string_field(item, "layerId");
  if (!safe_id(id) || !safe_id(layer_id)) {
    throw CoreError("bad_request", "Invalid element/layer id");
  }
  const int index = static_cast<int>(
      int64_field(item, "index", 0, 0, std::numeric_limits<int>::max()));
  const std::string sort_key =
      optional_string_field(item, "sortKey")
          .value_or(frac_index::key_for_index(index));
  if (!item.contains("data") || !item["data"].is_object()) {
    throw CoreError("bad_request", "Element data must be an object");
  }
  const json& data = item["data"];
  const std::string data_id = require_string_field(data, "id");
  const std::string type = require_string_field(data, "type");
  if (data_id != id) throw CoreError("bad_request", "Element id mismatch");
  validate_element_payload(data);

  std::vector<uint8_t> packed_points;
  const std::vector<uint8_t>* blob_to_store = nullptr;
  std::string stored_json;
  if (type == "stroke") {
    if (packed_blobs) {
      const auto found = packed_blobs->find(id);
      if (found != packed_blobs->end()) blob_to_store = &found->second;
    }
    if (blob_to_store != nullptr) {
      stored_json = serialize_stroke_metadata_without_points(data);
    } else if (data.contains("points") && data["points"].is_array()) {
      packed_points = pack_stroke_points_blob(data["points"]);
      blob_to_store = &packed_points;
      stored_json = serialize_stroke_metadata_without_points(data);
    } else {
      stored_json = data.dump();
    }
  } else {
    stored_json = data.dump();
  }

  const std::string plain_text = extract_element_plain_text(type, data);
  const auto blob_sha = extract_element_blob_sha256(db, type, data);

  {
    Statement existing(db, "SELECT document_id FROM elements WHERE id = ? LIMIT 1;");
    existing.bind_text_static(1, id);
    if (existing.step_row() && existing.column_text(0) != document_id) {
      throw CoreError("bad_request", "Element belongs to another document");
    }
  }

  Statement stmt(
      db,
      "INSERT INTO elements(id, layer_id, page_id, document_id, sort_key, "
      "element_index, kind, data_json, points_blob, blob_sha256, plain_text, "
      "updated_at, hlc, local_seq, deleted_at) "
      "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL) "
      "ON CONFLICT(id) DO UPDATE SET "
      "layer_id=excluded.layer_id, page_id=excluded.page_id, "
      "sort_key=excluded.sort_key, element_index=excluded.element_index, "
      "kind=excluded.kind, data_json=excluded.data_json, "
      "points_blob=excluded.points_blob, blob_sha256=excluded.blob_sha256, "
      "plain_text=excluded.plain_text, updated_at=excluded.updated_at, "
      "hlc=excluded.hlc, local_seq=excluded.local_seq, deleted_at=NULL;");
  stmt.bind_text_static(1, id);
  stmt.bind_text_static(2, layer_id);
  stmt.bind_text_static(3, page_id);
  stmt.bind_text_static(4, document_id);
  stmt.bind_text_static(5, sort_key);
  stmt.bind_int(6, index);
  stmt.bind_text_static(7, type);
  stmt.bind_text_static(8, stored_json);
  if (blob_to_store != nullptr) {
    stmt.bind_blob_static(9, blob_to_store->data(), blob_to_store->size());
  } else {
    stmt.bind_null(9);
  }
  if (blob_sha) stmt.bind_text_static(10, *blob_sha);
  else stmt.bind_null(10);
  stmt.bind_text_static(11, plain_text);
  stmt.bind_int64(12, now_ts);
  stmt.bind_text_static(13, stamp.hlc);
  stmt.bind_int64(14, stamp.local_seq);
  stmt.step_done();
}

json create_document_rows_in_tx(Database& db, SyncMetaState& sync,
                                const json& request,
                                const std::optional<std::string>& folder_id) {
  const std::string kind =
      optional_string_field(request, "kind").value_or("paged");
  if (kind != "paged" && kind != "infinite" && kind != "outline") {
    throw CoreError("bad_request",
                    "Document kind must be paged, infinite, or outline");
  }
  const std::string title =
      validate_title(optional_string_field(request, "title").value_or("Untitled"));
  const json paper = paper_from_request(request);
  const std::string id = new_uuidv7();
  const int64_t now = now_ms();
  const SyncStamp stamp = next_sync_stamp(db, sync, now);
  const json brushes = default_brushes();

  Statement doc_stmt(
      db,
      "INSERT INTO documents(id, title, kind, folder_id, favorite, trashed_at, "
      "last_opened_at, created_at, updated_at, paper_json, brushes_json, "
      "cover_json, book_format, source_blob, source_name, author, "
      "original_title, encrypted, page_count, outline_json, page_labels_json, "
      "hlc, local_seq, deleted_at) "
      "VALUES(?, ?, ?, ?, 0, NULL, ?, ?, ?, ?, ?, NULL, NULL, NULL, NULL, '', "
      "'', 0, 1, NULL, NULL, ?, ?, NULL);");
  doc_stmt.bind_text_static(1, id);
  doc_stmt.bind_text_static(2, title);
  doc_stmt.bind_text_static(3, kind);
  doc_stmt.bind_text_optional(4, folder_id);
  doc_stmt.bind_int64(5, now);
  doc_stmt.bind_int64(6, now);
  doc_stmt.bind_int64(7, now);
  const std::string paper_str = paper.dump();
  const std::string brushes_str = brushes.dump();
  doc_stmt.bind_text_static(8, paper_str);
  doc_stmt.bind_text_static(9, brushes_str);
  doc_stmt.bind_text_static(10, stamp.hlc);
  doc_stmt.bind_int64(11, stamp.local_seq);
  doc_stmt.step_done();

  if (kind == "outline") {
    const std::string root_page_id = new_uuidv7();
    const std::string root_sort = frac_index::initial();
    Statement op_stmt(
        db,
        "INSERT INTO outline_pages(id, document_id, parent_id, sort_key, title, "
        "icon, cover_json, content_markdown, pinned, is_template, archived_at, "
        "trashed_at, created_at, updated_at, hlc, local_seq, deleted_at) "
        "VALUES(?, ?, NULL, ?, ?, '', NULL, '', 0, 0, NULL, NULL, ?, ?, ?, ?, NULL);");
    op_stmt.bind_text_static(1, root_page_id);
    op_stmt.bind_text_static(2, id);
    op_stmt.bind_text_static(3, root_sort);
    op_stmt.bind_text_static(4, title);
    op_stmt.bind_int64(5, now);
    op_stmt.bind_int64(6, now);
    op_stmt.bind_text_static(7, stamp.hlc);
    op_stmt.bind_int64(8, stamp.local_seq);
    op_stmt.step_done();
    upsert_fts_row(db, "outline_page", root_page_id, id, std::nullopt, title);
  } else {
    const std::string page_id = new_uuidv7();
    const json initial_page{{"id", page_id},
                            {"index", 0},
                            {"width", paper["width"]},
                            {"height", paper["height"]},
                            {"background", paper["background"]},
                            {"isNotePage", false}};
    insert_page_in_tx(db, id, initial_page, stamp, now);

    const std::string layer_id = new_uuidv7();
    const json initial_layer{{"id", layer_id},
                             {"pageId", page_id},
                             {"index", 0},
                             {"name", ""},
                             {"visible", true},
                             {"locked", false},
                             {"opacity", 1.0}};
    insert_layer_in_tx(db, id, initial_layer, stamp, now);
  }

  upsert_fts_row(db, "doc_meta", id, id, std::nullopt, title);

  return json{
      {"id", id},
      {"title", title},
      {"kind", kind},
      {"createdAt", now},
      {"updatedAt", now},
      {"folderId", folder_id ? json(*folder_id) : json(nullptr)},
      {"favorite", false},
      {"deletedAt", nullptr},
      {"lastOpened", now},
      {"pageCount", 1},
      {"bookFormat", nullptr},
      {"author", nullptr},
  };
}

json load_document_meta_in_db(Database& db, const std::string& document_id) {
  Statement stmt(
      db,
      "SELECT id, title, kind, created_at, updated_at, paper_json, "
      "brushes_json, book_format, source_blob, source_name, author, "
      "original_title, encrypted, page_count, cover_json "
      "FROM documents WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
  stmt.bind_text_static(1, document_id);
  if (!stmt.step_row()) {
    throw CoreError("document_not_found", "Document not found");
  }
  const std::string kind = stmt.column_text(2);
  json meta{{"id", stmt.column_text(0)},
            {"title", stmt.column_text(1)},
            {"kind", kind},
            {"createdAt", stmt.column_int64(3)},
            {"updatedAt", stmt.column_int64(4)}};
  const json paper = parse_json_strict(stmt.column_text_view(5), "paper_json");
  if (!paper.is_object()) {
    throw CoreError("invalid_document_format", "paper_json must be an object");
  }
  meta["paper"] = paper;
  const json brushes =
      parse_json_strict(stmt.column_text_view(6), "brushes_json");
  if (!brushes.is_object()) {
    throw CoreError("invalid_document_format", "brushes_json must be an object");
  }
  meta["brushes"] = brushes;

  if (!stmt.is_null(7)) {
    const std::string fmt = stmt.column_text(7);
    const std::string source_blob =
        stmt.is_null(8) ? std::string() : stmt.column_text(8);
    const std::string source_name =
        stmt.is_null(9) ? std::string() : stmt.column_text(9);
    int source_page_count = stmt.column_int(13);
    if (kind == "book") {
      Statement sc(
          db,
          "SELECT COUNT(*) FROM pages "
          "WHERE document_id = ? AND deleted_at IS NULL AND is_note_page = 0;");
      sc.bind_text_static(1, document_id);
      if (sc.step_row()) source_page_count = sc.column_int(0);
    }
    json book{
        {"format", fmt},
        {"mime", fmt == "epub" ? "application/epub+zip" : "application/pdf"},
        {"assetId", source_blob},
        {"sourceName", source_name},
        {"title", stmt.column_text(11)},
        {"author", stmt.column_text(10)},
        {"encrypted", stmt.column_int(12) != 0},
        {"pageCount", source_page_count},
        {"vector", "rgba"},
    };
    meta["book"] = std::move(book);
  } else {
    meta["book"] = nullptr;
  }

  if (!stmt.is_null(14)) {
    const std::string_view cov = stmt.column_text_view(14);
    if (!cov.empty()) {
      const json parsed = json::parse(cov.begin(), cov.end(), nullptr, false);
      if (!parsed.is_discarded()) meta["cover"] = parsed;
    }
  }
  return meta;
}

json load_document_pages_in_db(Database& db, const std::string& document_id) {
  const bool has_title = pages_has_title_column(db);
  Statement stmt(
      db,
      has_title
          ? "SELECT p.id, p.page_index, p.width, p.height, p.background, "
            "p.is_note_page, p.source_index, "
            "COALESCE(c.cnt, 0), p.margin_json, p.sort_key, p.title "
            "FROM pages p "
            "LEFT JOIN (SELECT page_id, COUNT(*) AS cnt FROM elements "
            "           WHERE document_id = ? AND deleted_at IS NULL "
            "           GROUP BY page_id) c ON c.page_id = p.id "
            "WHERE p.document_id = ? AND p.deleted_at IS NULL "
            "ORDER BY p.page_index, p.sort_key, p.id;"
          : "SELECT p.id, p.page_index, p.width, p.height, p.background, "
            "p.is_note_page, p.source_index, "
            "COALESCE(c.cnt, 0), p.margin_json, p.sort_key, '' "
            "FROM pages p "
            "LEFT JOIN (SELECT page_id, COUNT(*) AS cnt FROM elements "
            "           WHERE document_id = ? AND deleted_at IS NULL "
            "           GROUP BY page_id) c ON c.page_id = p.id "
            "WHERE p.document_id = ? AND p.deleted_at IS NULL "
            "ORDER BY p.page_index, p.sort_key, p.id;");
  stmt.bind_text_static(1, document_id);
  stmt.bind_text_static(2, document_id);

  json pages = json::array();
  while (stmt.step_row()) {
    json page{
        {"id", stmt.column_text(0)},
        {"index", stmt.column_int(1)},
        {"width", stmt.column_double(2)},
        {"height", stmt.column_double(3)},
        {"background", stmt.column_text(4)},
        {"isNotePage", stmt.column_int(5) != 0},
        {"sourceIndex",
         stmt.is_null(6) ? json(nullptr) : json(stmt.column_int(6))},
        {"sourceAssetId", nullptr},
        {"annotationCount", stmt.column_int64(7)},
    };
    if (!stmt.is_null(8)) {
      const std::string_view raw_margin = stmt.column_text_view(8);
      if (!raw_margin.empty() && raw_margin != "{}") {
        const json parsed_json =
            parse_json_strict(raw_margin, "pages.margin_json");
        const ParsedMargins parsed =
            parse_and_validate_margins(parsed_json, "invalid_document_format");
        if (!parsed.is_zero()) page["margins"] = parsed.to_json();
      }
    }
    if (!stmt.is_null(10)) {
      const std::string_view title = stmt.column_text_view(10);
      if (!title.empty()) page["title"] = std::string(title);
    }
    pages.push_back(std::move(page));
  }
  return pages;
}

json load_document_header_in_db(Database& db, const std::string& document_id) {
  json meta = load_document_meta_in_db(db, document_id);
  json pages = (meta.value("kind", "") == "outline")
                   ? json::array()
                   : load_document_pages_in_db(db, document_id);
  return json{{"document", std::move(meta)}, {"pages", std::move(pages)}};
}

json load_page_in_db(Database& db, const std::string& document_id,
                     const std::string& page_id, int page_index) {
  // Verify document exists.
  {
    Statement dchk(
        db, "SELECT 1 FROM documents WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
    dchk.bind_text_static(1, document_id);
    if (!dchk.step_row()) {
      throw CoreError("document_not_found", "Document not found");
    }
  }

  std::string resolved_id = page_id;
  if (resolved_id.empty()) {
    Statement stmt(
        db,
        "SELECT id FROM pages WHERE document_id = ? AND page_index = ? "
        "AND deleted_at IS NULL LIMIT 1;");
    stmt.bind_text_static(1, document_id);
    stmt.bind_int(2, page_index);
    if (!stmt.step_row()) throw CoreError("page_not_found", "Page not found");
    resolved_id = stmt.column_text(0);
  }

  const bool has_title = pages_has_title_column(db);
  Statement page_stmt(
      db,
      has_title
          ? "SELECT p.id, p.page_index, p.width, p.height, p.background, "
            "p.is_note_page, p.source_index, "
            "p.margin_json, COALESCE(b.text_content, ''), p.title "
            "FROM pages p "
            "LEFT JOIN book_page_texts b "
            "  ON b.document_id = p.document_id AND b.page_index = p.source_index "
            "WHERE p.id = ? AND p.document_id = ? AND p.deleted_at IS NULL LIMIT 1;"
          : "SELECT p.id, p.page_index, p.width, p.height, p.background, "
            "p.is_note_page, p.source_index, "
            "p.margin_json, COALESCE(b.text_content, ''), '' "
            "FROM pages p "
            "LEFT JOIN book_page_texts b "
            "  ON b.document_id = p.document_id AND b.page_index = p.source_index "
            "WHERE p.id = ? AND p.document_id = ? AND p.deleted_at IS NULL LIMIT 1;");
  page_stmt.bind_text_static(1, resolved_id);
  page_stmt.bind_text_static(2, document_id);
  if (!page_stmt.step_row()) {
    throw CoreError("page_not_found", "Page not found");
  }

  const std::string text_content = truncate_utf8(
      sanitize_utf8(page_stmt.column_text(8)), kMaxPageTextContentBytes);
  json page{
      {"id", page_stmt.column_text(0)},
      {"index", page_stmt.column_int(1)},
      {"width", page_stmt.column_double(2)},
      {"height", page_stmt.column_double(3)},
      {"background", page_stmt.column_text(4)},
      {"isNotePage", page_stmt.column_int(5) != 0},
      {"sourceIndex",
       page_stmt.is_null(6) ? json(nullptr) : json(page_stmt.column_int(6))},
      {"sourceAssetId", nullptr},
      {"textContent", text_content},
  };
  if (!page_stmt.is_null(9)) {
    const std::string_view title = page_stmt.column_text_view(9);
    if (!title.empty()) page["title"] = std::string(title);
  }
  if (!page_stmt.is_null(7)) {
    const std::string_view raw_margin = page_stmt.column_text_view(7);
    if (!raw_margin.empty() && raw_margin != "{}") {
      const json parsed_json =
          parse_json_strict(raw_margin, "pages.margin_json");
      const ParsedMargins parsed =
          parse_and_validate_margins(parsed_json, "invalid_document_format");
      if (!parsed.is_zero()) page["margins"] = parsed.to_json();
    }
  }

  json layers = json::array();
  Statement layer_stmt(
      db,
      "SELECT id, layer_index, name, visible, locked, opacity FROM layers "
      "WHERE page_id = ? AND deleted_at IS NULL "
      "ORDER BY layer_index, sort_key, id;");
  layer_stmt.bind_text_static(1, resolved_id);

  Statement elem_stmt(
      db,
      "SELECT id, kind, data_json, points_blob FROM elements "
      "WHERE layer_id = ? AND deleted_at IS NULL "
      "ORDER BY element_index, sort_key, id;");

  while (layer_stmt.step_row()) {
    const std::string lid = layer_stmt.column_text(0);
    json layer{{"id", lid},
               {"index", layer_stmt.column_int(1)},
               {"name", layer_stmt.column_text(2)},
               {"visible", layer_stmt.column_int(3) != 0},
               {"locked", layer_stmt.column_int(4) != 0},
               {"opacity", layer_stmt.column_double(5)}};
    json elements = json::array();
    elem_stmt.reset();
    elem_stmt.bind_text_static(1, lid);
    while (elem_stmt.step_row()) {
      const std::string eid = elem_stmt.column_text(0);
      const std::string kind = elem_stmt.column_text(1);
      json parsed =
          parse_json_strict(elem_stmt.column_text_view(2), "elements.data_json");
      if (!parsed.is_object() || json_string(parsed, "id") != eid ||
          json_string(parsed, "type") != kind) {
        throw CoreError("invalid_document_format",
                        "Element metadata does not match its row");
      }
      if (kind == "stroke" && !elem_stmt.is_null(3)) {
        const auto [ptr, len] = elem_stmt.column_blob_view(3);
        parsed["points"] = unpack_stroke_points_blob(ptr, len);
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

// Zero-copy high-speed MPK1 page loader:
// Streams raw stroke data_json directly into the output JSON buffer and appends
// raw MPT1 float32 point bytes directly into a single flat stroke table buffer
// (zero nlohmann::json::parse/dump per stroke, zero per-stroke heap allocs!).
std::vector<uint8_t> load_page_packed_in_db(Database& db,
                                            const std::string& document_id,
                                            const std::string& page_id,
                                            int page_index) {
  {
    Statement dchk(
        db, "SELECT 1 FROM documents WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
    dchk.bind_text_static(1, document_id);
    if (!dchk.step_row()) {
      throw CoreError("document_not_found", "Document not found");
    }
  }

  std::string resolved_id = page_id;
  if (resolved_id.empty()) {
    Statement stmt(
        db,
        "SELECT id FROM pages WHERE document_id = ? AND page_index = ? "
        "AND deleted_at IS NULL LIMIT 1;");
    stmt.bind_text_static(1, document_id);
    stmt.bind_int(2, page_index);
    if (!stmt.step_row()) throw CoreError("page_not_found", "Page not found");
    resolved_id = stmt.column_text(0);
  }

  const bool has_title = pages_has_title_column(db);
  Statement page_stmt(
      db,
      has_title
          ? "SELECT p.id, p.page_index, p.width, p.height, p.background, "
            "p.is_note_page, p.source_index, "
            "p.margin_json, COALESCE(b.text_content, ''), p.title "
            "FROM pages p "
            "LEFT JOIN book_page_texts b "
            "  ON b.document_id = p.document_id AND b.page_index = p.source_index "
            "WHERE p.id = ? AND p.document_id = ? AND p.deleted_at IS NULL LIMIT 1;"
          : "SELECT p.id, p.page_index, p.width, p.height, p.background, "
            "p.is_note_page, p.source_index, "
            "p.margin_json, COALESCE(b.text_content, ''), '' "
            "FROM pages p "
            "LEFT JOIN book_page_texts b "
            "  ON b.document_id = p.document_id AND b.page_index = p.source_index "
            "WHERE p.id = ? AND p.document_id = ? AND p.deleted_at IS NULL LIMIT 1;");
  page_stmt.bind_text_static(1, resolved_id);
  page_stmt.bind_text_static(2, document_id);
  if (!page_stmt.step_row()) {
    throw CoreError("page_not_found", "Page not found");
  }

  json page_meta{
      {"id", page_stmt.column_text(0)},
      {"index", page_stmt.column_int(1)},
      {"width", page_stmt.column_double(2)},
      {"height", page_stmt.column_double(3)},
      {"background", page_stmt.column_text(4)},
      {"isNotePage", page_stmt.column_int(5) != 0},
      {"sourceIndex",
       page_stmt.is_null(6) ? json(nullptr) : json(page_stmt.column_int(6))},
      {"sourceAssetId", nullptr},
      {"textContent",
       truncate_utf8(sanitize_utf8(page_stmt.column_text(8)),
                     kMaxPageTextContentBytes)},
  };
  if (!page_stmt.is_null(9)) {
    const std::string_view title = page_stmt.column_text_view(9);
    if (!title.empty()) page_meta["title"] = std::string(title);
  }
  if (!page_stmt.is_null(7)) {
    const std::string_view raw_margin = page_stmt.column_text_view(7);
    if (!raw_margin.empty() && raw_margin != "{}") {
      const json parsed_json =
          parse_json_strict(raw_margin, "pages.margin_json");
      const ParsedMargins parsed =
          parse_and_validate_margins(parsed_json, "invalid_document_format");
      if (!parsed.is_zero()) page_meta["margins"] = parsed.to_json();
    }
  }

  // Stream page JSON directly to avoid building a huge nlohmann::json DOM
  // for 20,000+ strokes.
  std::string header_json = json_dump(page_meta);
  header_json.pop_back();  // remove trailing '}'
  header_json.append(",\"layers\":[");

  // Single flat buffer for stroke table: [u32 stroke_count] + entries.
  std::vector<uint8_t> stroke_table;
  stroke_table.reserve(64 * 1024);
  stroke_table.resize(4);  // reserve space for stroke_count
  uint32_t stroke_count = 0;

  auto append_u32 = [](std::vector<uint8_t>& buf, uint32_t v) {
    const size_t old = buf.size();
    buf.resize(old + 4);
    write_le_u32(buf.data() + old, v);
  };

  Statement layer_stmt(
      db,
      "SELECT id, layer_index, name, visible, locked, opacity FROM layers "
      "WHERE page_id = ? AND deleted_at IS NULL "
      "ORDER BY layer_index, sort_key, id;");
  layer_stmt.bind_text_static(1, resolved_id);

  Statement elem_stmt(
      db,
      "SELECT id, kind, data_json, points_blob FROM elements "
      "WHERE layer_id = ? AND deleted_at IS NULL "
      "ORDER BY element_index, sort_key, id;");

  bool first_layer = true;
  while (layer_stmt.step_row()) {
    if (!first_layer) header_json.push_back(',');
    first_layer = false;

    const std::string lid = layer_stmt.column_text(0);
    json layer_meta{{"id", lid},
                    {"index", layer_stmt.column_int(1)},
                    {"name", layer_stmt.column_text(2)},
                    {"visible", layer_stmt.column_int(3) != 0},
                    {"locked", layer_stmt.column_int(4) != 0},
                    {"opacity", layer_stmt.column_double(5)}};
    std::string lstr = json_dump(layer_meta);
    lstr.pop_back();
    header_json.append(lstr);
    header_json.append(",\"elements\":[");

    elem_stmt.reset();
    elem_stmt.bind_text_static(1, lid);
    bool first_elem = true;
    while (elem_stmt.step_row()) {
      if (!first_elem) header_json.push_back(',');
      first_elem = false;

      const std::string_view eid = elem_stmt.column_text_view(0);
      const std::string_view kind = elem_stmt.column_text_view(1);
      const std::string_view raw_json = elem_stmt.column_text_view(2);

      if (kind == "stroke" && !elem_stmt.is_null(3)) {
        // Fast path: raw_json already omits "points", points_blob is MPT1.
        const auto [ptr, len] = elem_stmt.column_blob_view(3);
        uint32_t pt_count = 0;
        if (!validate_mpt1_blob(ptr, len, pt_count)) {
          throw CoreError("invalid_document_format",
                          "Corrupt stroke points_blob");
        }
        if (raw_json.size() < 2 || raw_json.front() != '{' ||
            raw_json.back() != '}') {
          throw CoreError("invalid_document_format",
                          "Corrupt stroke data_json");
        }
        header_json.append(raw_json);

        const size_t raw_bytes =
            static_cast<size_t>(pt_count) * kStrokePointsBlobPointBytes;
        append_u32(stroke_table, static_cast<uint32_t>(eid.size()));
        const size_t id_pos = stroke_table.size();
        stroke_table.resize(id_pos + eid.size());
        if (!eid.empty()) {
          std::memcpy(stroke_table.data() + id_pos, eid.data(), eid.size());
        }
        append_u32(stroke_table, pt_count);
        if (raw_bytes > 0) {
          const size_t pt_pos = stroke_table.size();
          stroke_table.resize(pt_pos + raw_bytes);
          std::memcpy(stroke_table.data() + pt_pos,
                      ptr + kStrokePointsBlobHeaderBytes, raw_bytes);
        }
        ++stroke_count;
      } else if (kind == "stroke") {
        // Rare stroke without points_blob (inline JSON points): pack on fly.
        json parsed = parse_json_strict(raw_json, "elements.data_json");
        if (!parsed.is_object()) {
          throw CoreError("invalid_document_format",
                          "Stroke data_json must be an object");
        }
        validate_element_payload(parsed);
        if (parsed.contains("points") && parsed["points"].is_array()) {
          const std::vector<uint8_t> mpt1 =
              pack_stroke_points_blob(parsed["points"]);
          const uint32_t pt_count = read_le_u32(mpt1.data() + 4);
          const size_t raw_bytes =
              static_cast<size_t>(pt_count) * kStrokePointsBlobPointBytes;
          parsed.erase("points");
          header_json.append(json_dump(parsed));

          append_u32(stroke_table, static_cast<uint32_t>(eid.size()));
          const size_t id_pos = stroke_table.size();
          stroke_table.resize(id_pos + eid.size());
          std::memcpy(stroke_table.data() + id_pos, eid.data(), eid.size());
          append_u32(stroke_table, pt_count);
          if (raw_bytes > 0) {
            const size_t pt_pos = stroke_table.size();
            stroke_table.resize(pt_pos + raw_bytes);
            std::memcpy(stroke_table.data() + pt_pos,
                        mpt1.data() + kStrokePointsBlobHeaderBytes, raw_bytes);
          }
          ++stroke_count;
        } else {
          header_json.append(json_dump(parsed));
        }
      } else {
        // Non-stroke element (text/image/attachment): validate & pass through.
        if (raw_json.size() < 2 || raw_json.front() != '{' ||
            raw_json.back() != '}') {
          throw CoreError("invalid_document_format",
                          "Corrupt element data_json");
        }
        header_json.append(raw_json);
      }
    }
    header_json.append("]}");
  }
  header_json.append("]}");

  if (header_json.size() > kMaxPackedJsonBytes) {
    throw CoreError("internal_error",
                    "Packed page header exceeds safety limit");
  }
  write_le_u32(stroke_table.data(), stroke_count);

  std::vector<uint8_t> out(8 + header_json.size() + stroke_table.size());
  write_le_u32(out.data(), kPackedWireMagic);
  write_le_u32(out.data() + 4, static_cast<uint32_t>(header_json.size()));
  if (!header_json.empty()) {
    std::memcpy(out.data() + 8, header_json.data(), header_json.size());
  }
  std::memcpy(out.data() + 8 + header_json.size(), stroke_table.data(),
              stroke_table.size());
  return out;
}

SaveDocumentResult save_document_in_db(
    Database& db, SyncMetaState& sync, const std::string& document_id,
    const json& request,
    const std::unordered_map<std::string, std::vector<uint8_t>>* packed_blobs) {
  Transaction tx(db);

  // 1. Verify document exists and load its kind/title/author/orig_title.
  std::string kind;
  std::string current_title;
  std::string current_author;
  std::string current_orig_title;
  {
    Statement doc_stmt(
        db,
        "SELECT kind, title, author, original_title FROM documents "
        "WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
    doc_stmt.bind_text_static(1, document_id);
    if (!doc_stmt.step_row()) {
      throw CoreError("document_not_found", "Document not found");
    }
    kind = doc_stmt.column_text(0);
    current_title = doc_stmt.column_text(1);
    current_author = doc_stmt.column_text(2);
    current_orig_title = doc_stmt.column_text(3);
  }
  if (kind == "outline") {
    throw CoreError("bad_request",
                    "Outline documents must use outline_page ops");
  }

  const int64_t now = now_ms();
  const SyncStamp stamp = next_sync_stamp(db, sync, now);

  const bool pages_or_layers_touched =
      request.contains("deleteLayers") || request.contains("deletePages") ||
      request.contains("upsertPages") || request.contains("upsertLayers") ||
      request.contains("pageOrder") || request.contains("layerOrder");
  std::unordered_set<std::string> touched_layers;

  std::vector<std::string> source_pages_before;
  if (kind == "book" && pages_or_layers_touched) {
    source_pages_before = active_source_page_ids(db, document_id);
  }

  // 2. Deletions first (children before parents). Soft-delete with tombstones
  //    for sync propagation, and clean derived local indexes.
  if (request.contains("deleteElements")) {
    Statement lookup(
        db,
        "SELECT layer_id, kind FROM elements "
        "WHERE id = ? AND document_id = ? AND deleted_at IS NULL;");
    Statement del(
        db,
        "UPDATE elements SET deleted_at = ?, blob_sha256 = NULL, "
        "points_blob = NULL, updated_at = ?, hlc = ?, local_seq = ? "
        "WHERE id = ? AND document_id = ?;");
    for (const auto& id :
         require_ids(request["deleteElements"], "deleteElements")) {
      lookup.reset();
      lookup.bind_text_static(1, id);
      lookup.bind_text_static(2, document_id);
      std::string el_kind;
      if (lookup.step_row()) {
        touched_layers.insert(lookup.column_text(0));
        el_kind = lookup.column_text(1);
      }
      del.reset();
      del.bind_int64(1, now);
      del.bind_int64(2, now);
      del.bind_text_static(3, stamp.hlc);
      del.bind_int64(4, stamp.local_seq);
      del.bind_text_static(5, id);
      del.bind_text_static(6, document_id);
      del.step_done();
      if (el_kind == "text" || el_kind == "attachment") {
        delete_fts_row(db, "element_text", id);
        if (el_kind == "text") {
          delete_wikilinks_for_source(db, "element_text", id);
          delete_embedded_tasks_for_source(db, "element_text", id);
        }
      }
    }
  }

  if (request.contains("deleteLayers")) {
    Statement del_elems(
        db,
        "UPDATE elements SET deleted_at = ?, blob_sha256 = NULL, "
        "points_blob = NULL, updated_at = ?, hlc = ?, local_seq = ? "
        "WHERE layer_id = ? AND document_id = ? "
        "AND deleted_at IS NULL;");
    Statement find_text_elems(
        db,
        "SELECT id, kind FROM elements "
        "WHERE layer_id = ? AND document_id = ? AND deleted_at IS NULL "
        "AND kind != 'stroke';");
    Statement del_layer(
        db,
        "UPDATE layers SET deleted_at = ?, updated_at = ?, hlc = ?, "
        "local_seq = ? WHERE id = ? AND document_id = ?;");
    for (const auto& lid :
         require_ids(request["deleteLayers"], "deleteLayers")) {
      find_text_elems.reset();
      find_text_elems.bind_text_static(1, lid);
      find_text_elems.bind_text_static(2, document_id);
      while (find_text_elems.step_row()) {
        const std::string eid = find_text_elems.column_text(0);
        const std::string ek = find_text_elems.column_text(1);
        delete_fts_row(db, "element_text", eid);
        if (ek == "text") {
          delete_wikilinks_for_source(db, "element_text", eid);
          delete_embedded_tasks_for_source(db, "element_text", eid);
        }
      }
      del_elems.reset();
      del_elems.bind_int64(1, now);
      del_elems.bind_int64(2, now);
      del_elems.bind_text_static(3, stamp.hlc);
      del_elems.bind_int64(4, stamp.local_seq);
      del_elems.bind_text_static(5, lid);
      del_elems.bind_text_static(6, document_id);
      del_elems.step_done();

      del_layer.reset();
      del_layer.bind_int64(1, now);
      del_layer.bind_int64(2, now);
      del_layer.bind_text_static(3, stamp.hlc);
      del_layer.bind_int64(4, stamp.local_seq);
      del_layer.bind_text_static(5, lid);
      del_layer.bind_text_static(6, document_id);
      del_layer.step_done();
    }
  }

  if (request.contains("deletePages")) {
    Statement find_text_elems(
        db,
        "SELECT id, kind FROM elements "
        "WHERE page_id = ? AND document_id = ? AND deleted_at IS NULL "
        "AND kind != 'stroke';");
    Statement del_elems(
        db,
        "UPDATE elements SET deleted_at = ?, blob_sha256 = NULL, "
        "points_blob = NULL, updated_at = ?, hlc = ?, local_seq = ? "
        "WHERE page_id = ? AND document_id = ? "
        "AND deleted_at IS NULL;");
    Statement del_layers(
        db,
        "UPDATE layers SET deleted_at = ?, updated_at = ?, hlc = ?, "
        "local_seq = ? WHERE page_id = ? AND document_id = ? "
        "AND deleted_at IS NULL;");
    Statement del_page(
        db,
        "UPDATE pages SET deleted_at = ?, updated_at = ?, hlc = ?, "
        "local_seq = ? WHERE id = ? AND document_id = ?;");
    for (const auto& pid : require_ids(request["deletePages"], "deletePages")) {
      find_text_elems.reset();
      find_text_elems.bind_text_static(1, pid);
      find_text_elems.bind_text_static(2, document_id);
      while (find_text_elems.step_row()) {
        const std::string eid = find_text_elems.column_text(0);
        const std::string ek = find_text_elems.column_text(1);
        delete_fts_row(db, "element_text", eid);
        if (ek == "text") {
          delete_wikilinks_for_source(db, "element_text", eid);
          delete_embedded_tasks_for_source(db, "element_text", eid);
        }
      }
      delete_fts_row(db, "page_title", pid);

      del_elems.reset();
      del_elems.bind_int64(1, now);
      del_elems.bind_int64(2, now);
      del_elems.bind_text_static(3, stamp.hlc);
      del_elems.bind_int64(4, stamp.local_seq);
      del_elems.bind_text_static(5, pid);
      del_elems.bind_text_static(6, document_id);
      del_elems.step_done();

      del_layers.reset();
      del_layers.bind_int64(1, now);
      del_layers.bind_int64(2, now);
      del_layers.bind_text_static(3, stamp.hlc);
      del_layers.bind_int64(4, stamp.local_seq);
      del_layers.bind_text_static(5, pid);
      del_layers.bind_text_static(6, document_id);
      del_layers.step_done();

      del_page.reset();
      del_page.bind_int64(1, now);
      del_page.bind_int64(2, now);
      del_page.bind_text_static(3, stamp.hlc);
      del_page.bind_int64(4, stamp.local_seq);
      del_page.bind_text_static(5, pid);
      del_page.bind_text_static(6, document_id);
      del_page.step_done();
    }
  }

  // 3. Upsert pages (enforcing book source-page immutability).
  if (request.contains("upsertPages")) {
    if (!request["upsertPages"].is_array()) {
      throw CoreError("bad_request", "upsertPages must be an array");
    }
    Statement check_page(
        db,
        "SELECT is_note_page, width, height, background, source_index, "
        "title FROM pages "
        "WHERE id = ? AND document_id = ? AND deleted_at IS NULL LIMIT 1;");
    for (const auto& page : request["upsertPages"]) {
      validate_page_payload(page);
      const std::string pid = page["id"].get<std::string>();
      check_page.reset();
      check_page.bind_text_static(1, pid);
      check_page.bind_text_static(2, document_id);
      const bool exists = check_page.step_row();

      if (kind == "book") {
        const bool new_note = optional_bool_field(page, "isNotePage", false);
        if (exists) {
          const bool was_note = check_page.column_int(0) != 0;
          if (!was_note) {
            const double w = optional_number_field(page, "width").value_or(0.0);
            const double h = optional_number_field(page, "height").value_or(0.0);
            const bool same_size =
                std::abs(w - check_page.column_double(1)) < 0.0001 &&
                std::abs(h - check_page.column_double(2)) < 0.0001;
            const std::string bg =
                optional_string_field(page, "background").value_or("blank");
            const bool same_bg = (bg == check_page.column_text(3));
            const bool orig_src_null = check_page.is_null(4);
            const bool new_src_null =
                !page.contains("sourceIndex") || page["sourceIndex"].is_null();
            const bool same_src =
                orig_src_null == new_src_null &&
                (orig_src_null ||
                 check_page.column_int(4) ==
                     optional_int64_field(page, "sourceIndex").value_or(0));
            const std::string orig_title =
                check_page.is_null(5) ? std::string() : check_page.column_text(5);
            const std::string new_title =
                (page.contains("title") && page["title"].is_string())
                    ? sanitize_page_title(page["title"].get<std::string>())
                    : std::string();
            const bool same_title = (orig_title == new_title);
            if (new_note || !same_size || !same_bg || !same_src ||
                !same_title ||
                (page.contains("textContent") && !page["textContent"].is_null())) {
              throw CoreError("book_source_immutable",
                              "Book source pages cannot be modified or reordered");
            }
          } else if (!new_note) {
            throw CoreError("book_source_immutable",
                            "Note pages cannot become source pages");
          }
        } else if (!new_note) {
          throw CoreError("book_source_immutable",
                          "New pages in a book must be note pages");
        }
      }

      insert_page_in_tx(db, document_id, page, stamp, now);
    }
  }

  // 4. Upsert layers.
  if (request.contains("upsertLayers")) {
    if (!request["upsertLayers"].is_array()) {
      throw CoreError("bad_request", "upsertLayers must be an array");
    }
    for (const auto& layer : request["upsertLayers"]) {
      insert_layer_in_tx(db, document_id, layer, stamp, now);
    }
  }

  // 5. Upsert elements (HOT PATH: hoisted prepared statements, cached
  //    layer_id -> (page_id, page_index, max_idx), SQLITE_STATIC bindings,
  //    O(log N) append verification without scanning 20k rows!).
  std::unordered_set<std::string> verified_append_only_layers;
  const bool no_deletes_or_reorders =
      !request.contains("deleteElements") &&
      !request.contains("deleteLayers") &&
      !request.contains("elementOrder");
  if (request.contains("upsertElements")) {
    if (!request["upsertElements"].is_array()) {
      throw CoreError("bad_request", "upsertElements must be an array");
    }
    const auto& items = request["upsertElements"];
    if (!items.empty()) {
      struct LayerInfo {
        std::string page_id;
        int page_index = 0;
        int64_t next_append_index = 0;
        bool initially_empty = false;
        bool pure_append_or_inplace = true;
      };
      std::unordered_map<std::string, LayerInfo> layer_cache;
      std::unordered_set<std::string> non_append_layers;

      Statement find_layer(
          db,
          "SELECT l.page_id, p.page_index, "
          "(SELECT MAX(e.element_index) FROM elements e "
          " WHERE e.layer_id = l.id AND e.deleted_at IS NULL) "
          "FROM layers l "
          "JOIN pages p ON p.id = l.page_id "
          "WHERE l.id = ? AND l.document_id = ? AND l.deleted_at IS NULL "
          "AND p.deleted_at IS NULL LIMIT 1;");
      Statement elem_owner(
          db,
          "SELECT document_id, layer_id, kind, element_index, deleted_at "
          "FROM elements WHERE id = ? LIMIT 1;");
      Statement upsert_elem(
          db,
          "INSERT INTO elements(id, layer_id, page_id, document_id, sort_key, "
          "element_index, kind, data_json, points_blob, blob_sha256, "
          "plain_text, updated_at, hlc, local_seq, deleted_at) "
          "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL) "
          "ON CONFLICT(id) DO UPDATE SET "
          "layer_id=excluded.layer_id, page_id=excluded.page_id, "
          "sort_key=excluded.sort_key, element_index=excluded.element_index, "
          "kind=excluded.kind, data_json=excluded.data_json, "
          "points_blob=excluded.points_blob, blob_sha256=excluded.blob_sha256, "
          "plain_text=excluded.plain_text, updated_at=excluded.updated_at, "
          "hlc=excluded.hlc, local_seq=excluded.local_seq, deleted_at=NULL;");
      Statement blob_check(
          db, "SELECT 1 FROM blobs WHERE sha256 = ? LIMIT 1;");

      for (const auto& item : items) {
        if (!item.is_object()) {
          throw CoreError("bad_request", "Element must be an object");
        }
        const std::string id = require_string_field(item, "id");
        const std::string layer_id = require_string_field(item, "layerId");
        if (!safe_id(id) || !safe_id(layer_id)) {
          throw CoreError("bad_request", "Invalid element/layer id");
        }
        const int index = static_cast<int>(
            int64_field(item, "index", 0, 0, std::numeric_limits<int>::max()));
        const std::string sort_key =
            optional_string_field(item, "sortKey")
                .value_or(frac_index::key_for_index(index));
        if (!item.contains("data") || !item["data"].is_object()) {
          throw CoreError("bad_request", "Element data must be an object");
        }
        const json& data = item["data"];
        const std::string data_id = require_string_field(data, "id");
        const std::string type = require_string_field(data, "type");
        if (data_id != id) {
          throw CoreError("bad_request", "Element id mismatch");
        }
        validate_element_payload(data);
        elem_owner.reset();
        elem_owner.bind_text_static(1, id);
        bool had_active_prev = false;
        std::string prev_lid;
        std::string prev_kind;
        int prev_idx = -1;
        if (elem_owner.step_row()) {
          if (elem_owner.column_text(0) != document_id) {
            throw CoreError("bad_request",
                            "Element belongs to another document");
          }
          if (elem_owner.is_null(4)) {
            had_active_prev = true;
            prev_lid = elem_owner.column_text(1);
            prev_kind = elem_owner.column_text(2);
            prev_idx = elem_owner.column_int(3);
          }
        }

        // Resolve layer_id -> (page_id, page_index, next_append_index) via O(log N) MAX.
        auto lcit = layer_cache.find(layer_id);
        if (lcit == layer_cache.end()) {
          find_layer.reset();
          find_layer.bind_text_static(1, layer_id);
          find_layer.bind_text_static(2, document_id);
          if (!find_layer.step_row()) {
            throw CoreError("bad_request",
                            "Element references a missing layer");
          }
          const bool empty = find_layer.is_null(2);
          const int64_t next_idx = empty ? 0 : (find_layer.column_int64(2) + 1);
          lcit = layer_cache
                     .emplace(layer_id,
                              LayerInfo{find_layer.column_text(0),
                                        find_layer.column_int(1), next_idx,
                                        empty,
                                        no_deletes_or_reorders &&
                                            non_append_layers.count(layer_id) ==
                                                0})
                     .first;
        }
        LayerInfo& linfo = lcit->second;
        touched_layers.insert(layer_id);

        // Track previous layer/index using the already-queried ownership row.
        if (had_active_prev) {
          if (prev_lid != layer_id) {
            touched_layers.insert(prev_lid);
            non_append_layers.insert(prev_lid);
            non_append_layers.insert(layer_id);
            auto prev_it = layer_cache.find(prev_lid);
            if (prev_it != layer_cache.end()) {
              prev_it->second.pure_append_or_inplace = false;
            }
            linfo.pure_append_or_inplace = false;
          } else if (prev_idx != index) {
            linfo.pure_append_or_inplace = false;
          }
        } else {
          if (index == linfo.next_append_index) {
            ++linfo.next_append_index;
          } else {
            linfo.pure_append_or_inplace = false;
          }
        }

        std::vector<uint8_t> packed_points;
        const std::vector<uint8_t>* blob_to_store = nullptr;
        std::string stored_json;
        if (type == "stroke") {
          if (packed_blobs) {
            const auto found = packed_blobs->find(id);
            if (found != packed_blobs->end()) blob_to_store = &found->second;
          }
          if (blob_to_store != nullptr) {
            stored_json = serialize_stroke_metadata_without_points(data);
          } else if (data.contains("points") && data["points"].is_array()) {
            packed_points = pack_stroke_points_blob(data["points"]);
            blob_to_store = &packed_points;
            stored_json = serialize_stroke_metadata_without_points(data);
          } else {
            stored_json = data.dump();
          }
        } else {
          stored_json = data.dump();
        }

        const std::string plain_text = extract_element_plain_text(type, data);
        std::optional<std::string> blob_sha;
        if (type == "image" || type == "attachment") {
          const std::string aid = json_string(data, "assetId");
          if (Sha256::is_valid_hex(aid)) {
            blob_check.reset();
            blob_check.bind_text_static(1, aid);
            if (blob_check.step_row()) blob_sha = aid;
          }
        }

        upsert_elem.reset();
        upsert_elem.bind_text_static(1, id);
        upsert_elem.bind_text_static(2, layer_id);
        upsert_elem.bind_text_static(3, linfo.page_id);
        upsert_elem.bind_text_static(4, document_id);
        upsert_elem.bind_text_static(5, sort_key);
        upsert_elem.bind_int(6, index);
        upsert_elem.bind_text_static(7, type);
        upsert_elem.bind_text_static(8, stored_json);
        if (blob_to_store != nullptr) {
          upsert_elem.bind_blob_static(9, blob_to_store->data(),
                                       blob_to_store->size());
        } else {
          upsert_elem.bind_null(9);
        }
        if (blob_sha) upsert_elem.bind_text_static(10, *blob_sha);
        else upsert_elem.bind_null(10);
        upsert_elem.bind_text_static(11, plain_text);
        upsert_elem.bind_int64(12, now);
        upsert_elem.bind_text_static(13, stamp.hlc);
        upsert_elem.bind_int64(14, stamp.local_seq);
        upsert_elem.step_done();

        // Incremental derived index maintenance (only for non-strokes!).
        if (prev_kind == "text" && type != "text") {
          delete_wikilinks_for_source(db, "element_text", id);
          delete_embedded_tasks_for_source(db, "element_text", id);
        }
        if (type == "text" || type == "attachment") {
          upsert_fts_row(db, "element_text", id, document_id, linfo.page_index,
                         plain_text);
          if (type == "text") {
            sync_wikilinks_for_source(db, "element_text", id, document_id,
                                      plain_text);
            sync_embedded_tasks_for_source(db, "element_text", id, document_id,
                                           linfo.page_index, plain_text, now);
          }
        } else if (prev_kind == "text" || prev_kind == "attachment") {
          delete_fts_row(db, "element_text", id);
        }
      }

      for (const auto& [lid, info] : layer_cache) {
        if (info.pure_append_or_inplace && non_append_layers.count(lid) == 0) {
          verified_append_only_layers.insert(lid);
        }
      }
    }
  }

  // 6. Order updates (pageOrder, layerOrder, elementOrder) updating both
  //    materialized integer index AND Fractional sort_key.
  if (request.contains("pageOrder")) {
    const auto ids = require_ids(request["pageOrder"], "pageOrder");
    const auto existing = active_doc_page_ids(db, document_id);
    require_order_matches(existing, ids, "pageOrder");
    Statement upd(
        db,
        "UPDATE pages SET page_index = ?, sort_key = ?, updated_at = ?, "
        "hlc = ?, local_seq = ? WHERE id = ? AND document_id = ?;");
    for (size_t i = 0; i < ids.size(); ++i) {
      const std::string sk = frac_index::key_for_index(static_cast<int64_t>(i));
      upd.reset();
      upd.bind_int64(1, static_cast<int64_t>(i));
      upd.bind_text_static(2, sk);
      upd.bind_int64(3, now);
      upd.bind_text_static(4, stamp.hlc);
      upd.bind_int64(5, stamp.local_seq);
      upd.bind_text_static(6, ids[i]);
      upd.bind_text_static(7, document_id);
      upd.step_done();
    }
  }
  if (request.contains("pageOrder") || request.contains("upsertPages") ||
      request.contains("deletePages")) {
    Statement updTasks(
        db,
        "UPDATE embedded_tasks SET page_index = ("
        "SELECT p.page_index FROM elements e JOIN pages p ON p.id = e.page_id "
        "WHERE e.id = embedded_tasks.source_id AND e.document_id = embedded_tasks.document_id"
        ") WHERE document_id = ? AND source_kind = 'element_text' AND EXISTS ("
        "SELECT 1 FROM elements e JOIN pages p ON p.id = e.page_id "
        "WHERE e.id = embedded_tasks.source_id AND e.document_id = ?);");
    updTasks.bind_text_static(1, document_id);
    updTasks.bind_text_static(2, document_id);
    updTasks.step_done();
    const bool has_fts_map = table_exists(db, "search_fts_map");
    if (has_fts_map) {
      Statement updElementFts(
          db,
          "UPDATE search_fts SET page_index = ("
          "SELECT p.page_index FROM elements e JOIN pages p ON p.id = e.page_id "
          "WHERE e.id = search_fts.entity_id AND e.document_id = search_fts.document_id"
          ") WHERE rowid IN ("
          "SELECT fts_rowid FROM search_fts_map "
          "WHERE document_id = ? AND entity_kind = 'element_text'"
          ") AND document_id = ? AND entity_kind = 'element_text' AND EXISTS ("
          "SELECT 1 FROM elements e JOIN pages p ON p.id = e.page_id "
          "WHERE e.id = search_fts.entity_id AND e.document_id = ?);");
      updElementFts.bind_text_static(1, document_id);
      updElementFts.bind_text_static(2, document_id);
      updElementFts.bind_text_static(3, document_id);
      updElementFts.step_done();
      Statement updPageFts(
          db,
          "UPDATE search_fts SET page_index = ("
          "SELECT p.page_index FROM pages p WHERE p.id = search_fts.entity_id "
          "AND p.document_id = search_fts.document_id"
          ") WHERE rowid IN ("
          "SELECT fts_rowid FROM search_fts_map "
          "WHERE document_id = ? AND entity_kind = 'page_title'"
          ") AND document_id = ? AND entity_kind = 'page_title' AND EXISTS ("
          "SELECT 1 FROM pages p WHERE p.id = search_fts.entity_id "
          "AND p.document_id = ?);");
      updPageFts.bind_text_static(1, document_id);
      updPageFts.bind_text_static(2, document_id);
      updPageFts.bind_text_static(3, document_id);
      updPageFts.step_done();
    } else {
      Statement updElementFts(
          db,
          "UPDATE search_fts SET page_index = ("
          "SELECT p.page_index FROM elements e JOIN pages p ON p.id = e.page_id "
          "WHERE e.id = search_fts.entity_id AND e.document_id = search_fts.document_id"
          ") WHERE document_id = ? AND entity_kind = 'element_text' AND EXISTS ("
          "SELECT 1 FROM elements e JOIN pages p ON p.id = e.page_id "
          "WHERE e.id = search_fts.entity_id AND e.document_id = ?);");
      updElementFts.bind_text_static(1, document_id);
      updElementFts.bind_text_static(2, document_id);
      updElementFts.step_done();
      Statement updPageFts(
          db,
          "UPDATE search_fts SET page_index = ("
          "SELECT p.page_index FROM pages p WHERE p.id = search_fts.entity_id "
          "AND p.document_id = search_fts.document_id"
          ") WHERE document_id = ? AND entity_kind = 'page_title' AND EXISTS ("
          "SELECT 1 FROM pages p WHERE p.id = search_fts.entity_id "
          "AND p.document_id = ?);");
      updPageFts.bind_text_static(1, document_id);
      updPageFts.bind_text_static(2, document_id);
      updPageFts.step_done();
    }
  }

  if (request.contains("layerOrder")) {
    if (!request["layerOrder"].is_array()) {
      throw CoreError("bad_request", "layerOrder must be an array");
    }
    Statement upd(
        db,
        "UPDATE layers SET layer_index = ?, sort_key = ?, updated_at = ?, "
        "hlc = ?, local_seq = ? WHERE id = ? AND page_id = ? AND document_id = ?;");
    for (const auto& entry : request["layerOrder"]) {
      if (!entry.is_object()) {
        throw CoreError("bad_request", "layerOrder entry must be an object");
      }
      const std::string page_id = require_string_field(entry, "pageId");
      if (!safe_id(page_id)) {
        throw CoreError("bad_request", "Invalid pageId in layerOrder");
      }
      if (!entry.contains("ids")) {
        throw CoreError("bad_request", "layerOrder entry is missing ids");
      }
      const auto ids = require_ids(entry["ids"], "layerOrder.ids");
      require_order_matches(active_page_layer_ids(db, document_id, page_id),
                            ids, "layerOrder");
      for (size_t i = 0; i < ids.size(); ++i) {
        const std::string sk =
            frac_index::key_for_index(static_cast<int64_t>(i));
        upd.reset();
        upd.bind_int64(1, static_cast<int64_t>(i));
        upd.bind_text_static(2, sk);
        upd.bind_int64(3, now);
        upd.bind_text_static(4, stamp.hlc);
        upd.bind_int64(5, stamp.local_seq);
        upd.bind_text_static(6, ids[i]);
        upd.bind_text_static(7, page_id);
        upd.bind_text_static(8, document_id);
        upd.step_done();
      }
    }
  }

  if (request.contains("elementOrder")) {
    if (!request["elementOrder"].is_array()) {
      throw CoreError("bad_request", "elementOrder must be an array");
    }
    Statement upd(
        db,
        "UPDATE elements SET element_index = ?, sort_key = ?, updated_at = ?, "
        "hlc = ?, local_seq = ? "
        "WHERE id = ? AND layer_id = ? AND document_id = ?;");
    for (const auto& entry : request["elementOrder"]) {
      if (!entry.is_object()) {
        throw CoreError("bad_request", "elementOrder entry must be an object");
      }
      const std::string layer_id = require_string_field(entry, "layerId");
      if (!safe_id(layer_id)) {
        throw CoreError("bad_request", "Invalid layerId in elementOrder");
      }
      if (!entry.contains("ids")) {
        throw CoreError("bad_request", "elementOrder entry is missing ids");
      }
      const auto ids = require_ids(entry["ids"], "elementOrder.ids");
      require_order_matches(active_layer_element_ids(db, document_id, layer_id),
                            ids, "elementOrder");
      for (size_t i = 0; i < ids.size(); ++i) {
        const std::string sk =
            frac_index::key_for_index(static_cast<int64_t>(i));
        upd.reset();
        upd.bind_int64(1, static_cast<int64_t>(i));
        upd.bind_text_static(2, sk);
        upd.bind_int64(3, now);
        upd.bind_text_static(4, stamp.hlc);
        upd.bind_int64(5, stamp.local_seq);
        upd.bind_text_static(6, ids[i]);
        upd.bind_text_static(7, layer_id);
        upd.bind_text_static(8, document_id);
        upd.step_done();
      }
      touched_layers.insert(layer_id);
    }
  }

  // 7. Document-level metadata updates.
  if (request.contains("title")) {
    const std::string new_title =
        validate_title(require_string_field(request, "title", true));
    Statement stmt(db, "UPDATE documents SET title = ? WHERE id = ?;");
    stmt.bind_text_static(1, new_title);
    stmt.bind_text_static(2, document_id);
    stmt.step_done();
    current_title = new_title;

    std::string fts_meta = current_title;
    if (!current_author.empty()) {
      fts_meta.push_back('\n');
      fts_meta.append(current_author);
    }
    if (!current_orig_title.empty() && current_orig_title != current_title) {
      fts_meta.push_back('\n');
      fts_meta.append(current_orig_title);
    }
    upsert_fts_row(db, "doc_meta", document_id, document_id, std::nullopt,
                   fts_meta);
  }
  if (request.contains("brushes")) {
    if (!request["brushes"].is_object()) {
      throw CoreError("bad_request", "brushes must be an object");
    }
    const std::string brushes_str = request["brushes"].dump();
    Statement stmt(db, "UPDATE documents SET brushes_json = ? WHERE id = ?;");
    stmt.bind_text_static(1, brushes_str);
    stmt.bind_text_static(2, document_id);
    stmt.step_done();
  }

  // 8. Validate document invariants.
  int64_t page_count = 0;
  if (pages_or_layers_touched) {
    if (kind == "book") {
      const auto source_after = active_source_page_ids(db, document_id);
      if (source_pages_before != source_after) {
        throw CoreError(
            "book_source_immutable",
            "Source pages of a book cannot be added, removed, or reordered");
      }
    }
    const auto active_pages = active_doc_page_ids(db, document_id);
    page_count = static_cast<int64_t>(active_pages.size());
    if (kind == "paged" || kind == "infinite") {
      if (page_count == 0) {
        throw CoreError("invalid_structure",
                        kind == "infinite"
                            ? "Infinite documents need at least one sheet"
                            : "Paged documents need at least one page");
      }
      if (page_count > kMaxPagedPages) {
        throw CoreError("page_limit",
                        kind == "infinite"
                            ? "Infinite documents cannot exceed 500 sheets"
                            : "Paged documents cannot exceed 500 pages");
      }
    }
    if (page_count == 0) {
      throw CoreError("invalid_structure", "Document has no pages");
    }
    if (kind != "book") {
      Statement note_chk(
          db,
          "SELECT COUNT(*) FROM pages "
          "WHERE document_id = ? AND deleted_at IS NULL AND is_note_page != 0;");
      note_chk.bind_text_static(1, document_id);
      note_chk.step_row();
      if (note_chk.column_int64(0) != 0) {
        throw CoreError("invalid_structure",
                        "Only book documents may contain note pages");
      }
    }
    check_contiguous_doc_pages(db, document_id);
    check_contiguous_doc_layers(db, document_id);
  }

  for (const auto& lid : verified_append_only_layers) {
    touched_layers.erase(lid);
  }
  check_contiguous_layer_elements(db, touched_layers);

  // 9. Touch document updated_at, sync stamp, and page_count.
  if (pages_or_layers_touched) {
    Statement touch(
        db,
        "UPDATE documents SET updated_at = ?, page_count = ?, hlc = ?, "
        "local_seq = ? WHERE id = ?;");
    touch.bind_int64(1, now);
    touch.bind_int64(2, page_count);
    touch.bind_text_static(3, stamp.hlc);
    touch.bind_int64(4, stamp.local_seq);
    touch.bind_text_static(5, document_id);
    touch.step_done();
  } else {
    Statement touch(
        db,
        "UPDATE documents SET updated_at = ?, hlc = ?, local_seq = ? "
        "WHERE id = ?;");
    touch.bind_int64(1, now);
    touch.bind_text_static(2, stamp.hlc);
    touch.bind_int64(3, stamp.local_seq);
    touch.bind_text_static(4, document_id);
    touch.step_done();
  }

  tx.commit();
  return SaveDocumentResult{json{{"updatedAt", now}}, now};
}

}  // namespace meowo
