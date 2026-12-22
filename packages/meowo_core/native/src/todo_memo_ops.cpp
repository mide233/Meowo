#include "workspace.h"

#include "common/error.h"
#include "common/platform_fs.h"
#include "document_store.h"

#include <algorithm>
#include <cctype>
#include <cstdio>
#include <filesystem>
#include <limits>
#include <optional>
#include <string>
#include <unordered_set>
#include <vector>

namespace fs = std::filesystem;

namespace meowo {

namespace {

constexpr size_t kMaxTodoListNameBytes = 120;
constexpr size_t kMaxTodoIconBytes = 48;
constexpr size_t kMaxTodoTitleBytes = 500;
constexpr size_t kMaxTodoNoteBytes = 65536;
constexpr size_t kMaxTodoStepTitleBytes = 300;
constexpr size_t kMaxTodoSteps = 100;
constexpr size_t kMaxMemoMarkdownBytes = 256ull * 1024ull;
constexpr size_t kMaxMemoAssets = 64;
constexpr size_t kMaxMemoAssetNameBytes = 256;
constexpr size_t kMaxMemoAssetMimeBytes = 128;
constexpr size_t kMaxSourceRefTitleBytes = 256;
constexpr size_t kMaxSourceRefLabelBytes = 64;
constexpr size_t kMaxSourceRefExcerptBytes = 512;
constexpr size_t kMaxMemoTagBytes = 64;
constexpr size_t kMaxMemoTagsPerMemo = 32;

std::string validate_utf8_text(const std::string& value, const char* label,
                               size_t max_bytes, bool allow_empty);

json normalize_source_ref(const json& raw) {
  if (!raw.is_object()) {
    throw CoreError("bad_request", "sourceRef must be an object");
  }
  json out = json::object();
  if (auto doc_id = optional_string_field(raw, "documentId");
      doc_id && !doc_id->empty()) {
    if (!safe_id(*doc_id)) {
      throw CoreError("bad_request", "Invalid sourceRef.documentId");
    }
    out["documentId"] = *doc_id;
  }
  if (auto doc_title = optional_string_field(raw, "documentTitle");
      doc_title && !trim(*doc_title).empty()) {
    out["documentTitle"] = trim(validate_utf8_text(
        *doc_title, "sourceRef.documentTitle", kMaxSourceRefTitleBytes, false));
  }
  if (auto page_index = optional_int64_field(raw, "pageIndex")) {
    if (*page_index < 0 || *page_index > 1000000) {
      throw CoreError("bad_request", "sourceRef.pageIndex out of range");
    }
    out["pageIndex"] = *page_index;
  }
  if (auto page_label = optional_string_field(raw, "pageLabel");
      page_label && !trim(*page_label).empty()) {
    out["pageLabel"] = trim(validate_utf8_text(
        *page_label, "sourceRef.pageLabel", kMaxSourceRefLabelBytes, false));
  }
  if (auto excerpt = optional_string_field(raw, "excerpt");
      excerpt && !trim(*excerpt).empty()) {
    out["excerpt"] = trim(validate_utf8_text(
        *excerpt, "sourceRef.excerpt", kMaxSourceRefExcerptBytes, false));
  }
  if (auto memo_id = optional_string_field(raw, "memoId");
      memo_id && !memo_id->empty()) {
    if (!safe_id(*memo_id)) {
      throw CoreError("bad_request", "Invalid sourceRef.memoId");
    }
    out["memoId"] = *memo_id;
  }
  if (!out.contains("documentId") && !out.contains("memoId")) {
    throw CoreError("bad_request",
                    "sourceRef must specify documentId or memoId");
  }
  return out;
}

json parse_stored_source_ref(const std::string& raw) {
  if (raw.empty()) return nullptr;
  const json parsed = json::parse(raw, nullptr, false);
  if (parsed.is_discarded() || !parsed.is_object()) return nullptr;
  return parsed;
}

json normalize_recurrence(const json& raw) {
  if (!raw.is_object()) {
    throw CoreError("bad_request", "recurrence must be an object");
  }
  const std::string freq = require_string_field(raw, "freq", false);
  if (freq != "daily" && freq != "weekdays" && freq != "weekly" &&
      freq != "monthly") {
    throw CoreError("bad_request", "Invalid recurrence freq: " + freq);
  }
  const int64_t interval = int64_field(raw, "interval", 1, 1, 365);
  return json{{"freq", freq}, {"interval", interval}};
}

json parse_stored_recurrence(const std::string& raw) {
  if (raw.empty()) return nullptr;
  const json parsed = json::parse(raw, nullptr, false);
  if (parsed.is_discarded() || !parsed.is_object()) return nullptr;
  return parsed;
}

// Compute civil date arithmetic for recurring task rollover (Howard Hinnant's
// days-from-civil algorithm, completely timezone-free and leap-year exact).
int64_t days_from_civil(int y, unsigned m, unsigned d) {
  y -= m <= 2;
  const int era = (y >= 0 ? y : y - 399) / 400;
  const unsigned yoe = static_cast<unsigned>(y - era * 400);
  const unsigned doy =
      (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
  const unsigned doe = yoe * 365 + yoe / 4 - yoe / 100 + doy;
  return static_cast<int64_t>(era) * 146097 + static_cast<int64_t>(doe) - 719468;
}

std::string civil_from_days(int64_t z) {
  z += 719468;
  const int64_t era = (z >= 0 ? z : z - 146096) / 146097;
  const unsigned doe = static_cast<unsigned>(z - era * 146097);
  const unsigned yoe =
      (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
  int64_t y = static_cast<int64_t>(yoe) + era * 400;
  const unsigned doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
  const unsigned mp = (5 * doy + 2) / 153;
  const unsigned d = doy - (153 * mp + 2) / 5 + 1;
  const unsigned m = mp + (mp < 10 ? 3 : -9);
  y += (m <= 2);
  char buf[48];
  std::snprintf(buf, sizeof(buf), "%04lld-%02u-%02u",
                static_cast<long long>(y), m, d);
  return std::string(buf);
}

bool is_leap_year(int year) {
  return (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0);
}

bool is_valid_iso_date_str(const std::string& value) {
  if (value.size() != 10 || value[4] != '-' || value[7] != '-') return false;
  for (size_t i = 0; i < value.size(); ++i) {
    if (i == 4 || i == 7) continue;
    if (!std::isdigit(static_cast<unsigned char>(value[i]))) return false;
  }
  const int year = std::stoi(value.substr(0, 4));
  const int month = std::stoi(value.substr(5, 2));
  const int day = std::stoi(value.substr(8, 2));
  if (year < 1970 || year > 2999 || month < 1 || month > 12) return false;
  static constexpr int kDaysInMonth[12] = {
      31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
  int max_day = kDaysInMonth[month - 1];
  if (month == 2 && is_leap_year(year)) {
    max_day = 29;
  }
  return day >= 1 && day <= max_day;
}

std::optional<std::string> compute_next_recurrence_date(
    const std::string& base_iso, const json& recurrence) {
  if (!is_valid_iso_date_str(base_iso)) return std::nullopt;
  const int y = std::stoi(base_iso.substr(0, 4));
  const unsigned m = static_cast<unsigned>(std::stoi(base_iso.substr(5, 2)));
  const unsigned d = static_cast<unsigned>(std::stoi(base_iso.substr(8, 2)));
  const std::string freq = recurrence.value("freq", "daily");
  const int64_t interval = recurrence.value("interval", 1);

  if (freq == "monthly") {
    const int64_t total_months =
        static_cast<int64_t>(y) * 12 + static_cast<int64_t>(m - 1) + interval;
    const int64_t ny = total_months / 12;
    if (ny > 2999 || ny < 1970) return std::nullopt;
    const int nm = static_cast<int>(total_months % 12) + 1;
    static constexpr int kDays[12] = {
        31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
    int max_d = kDays[nm - 1];
    if (nm == 2 && is_leap_year(static_cast<int>(ny))) {
      max_d = 29;
    }
    const int nd = std::min(static_cast<int>(d), max_d);
    char buf[48];
    std::snprintf(buf, sizeof(buf), "%04lld-%02d-%02d",
                  static_cast<long long>(ny), nm, nd);
    return std::string(buf);
  }
  int64_t days = days_from_civil(y, m, d);
  if (freq == "weekly") {
    days += 7 * interval;
  } else if (freq == "weekdays") {
    int64_t rem = interval;
    while (rem > 0) {
      ++days;
      int dow = static_cast<int>((days + 4) % 7);
      if (dow < 0) dow += 7;
      if (dow != 0 && dow != 6) --rem;
    }
  } else {
    days += interval;
  }
  const std::string next = civil_from_days(days);
  if (!is_valid_iso_date_str(next)) return std::nullopt;
  return next;
}

bool is_ascii_space(unsigned char c) {
  return c == ' ' || c == '\t' || c == '\r' || c == '\n';
}

bool is_tag_stop_ascii(unsigned char c) {
  if (is_ascii_space(c)) return true;
  switch (c) {
    case '#':
    case ',':
    case '.':
    case '!':
    case '?':
    case ':':
    case ';':
    case '(':
    case ')':
    case '[':
    case ']':
    case '{':
    case '}':
    case '<':
    case '>':
    case '"':
    case '\'':
    case '`':
    case '*':
    case '~':
    case '|':
    case '\\':
      return true;
    default:
      return false;
  }
}

bool is_cjk_punct_at(const std::string& s, size_t pos, size_t& len) {
  if (pos + 3 > s.size()) return false;
  const std::string_view sv(s.data() + pos, 3);
  // Common 3-byte UTF-8 CJK punctuation stops: 。 ， ！ ？ ： ； 、 （ ） 【 】 《 》 「 」 『 』
  if (sv == "\xE3\x80\x82" || sv == "\xEF\xBC\x8C" || sv == "\xEF\xBC\x81" ||
      sv == "\xEF\xBC\x9F" || sv == "\xEF\xBC\x9A" || sv == "\xEF\xBC\x9B" ||
      sv == "\xE3\x80\x81" || sv == "\xEF\xBC\x88" || sv == "\xEF\xBC\x89" ||
      sv == "\xE3\x80\x90" || sv == "\xE3\x80\x91" || sv == "\xE3\x80\x8A" ||
      sv == "\xE3\x80\x8B" || sv == "\xE3\x80\x8C" || sv == "\xE3\x80\x8D" ||
      sv == "\xE3\x80\x8E" || sv == "\xE3\x80\x8F") {
    len = 3;
    return true;
  }
  return false;
}

std::string normalize_single_tag(const std::string& raw) {
  std::string out;
  out.reserve(raw.size());
  bool prev_slash = false;
  for (size_t i = 0; i < raw.size(); ++i) {
    unsigned char c = static_cast<unsigned char>(raw[i]);
    if (c == '/') {
      if (out.empty() || prev_slash) continue;
      prev_slash = true;
      out.push_back('/');
      continue;
    }
    prev_slash = false;
    if (c >= 'A' && c <= 'Z') {
      out.push_back(static_cast<char>(c - 'A' + 'a'));
    } else {
      out.push_back(static_cast<char>(c));
    }
  }
  while (!out.empty() && out.back() == '/') out.pop_back();
  if (out.empty() || out.size() > kMaxMemoTagBytes) return "";
  return out;
}

void scan_tags_from_text(const std::string& text,
                         std::vector<std::string>& out,
                         std::unordered_set<std::string>& seen) {
  bool in_fenced_code = false;
  bool in_inline_code = false;
  size_t i = 0;
  const size_t n = text.size();
  while (i < n && out.size() < kMaxMemoTagsPerMemo) {
    // Check fenced code block toggle at line start.
    if ((i == 0 || text[i - 1] == '\n') && i + 2 < n &&
        text[i] == '`' && text[i + 1] == '`' && text[i + 2] == '`') {
      in_fenced_code = !in_fenced_code;
      in_inline_code = false;
      while (i < n && text[i] != '\n') ++i;
      continue;
    }
    if (in_fenced_code) {
      ++i;
      continue;
    }
    if (text[i] == '`') {
      in_inline_code = !in_inline_code;
      ++i;
      continue;
    }
    if (in_inline_code) {
      if (text[i] == '\n') in_inline_code = false;
      ++i;
      continue;
    }
    if (text[i] == '#') {
      const bool boundary_before =
          (i == 0) || is_ascii_space(static_cast<unsigned char>(text[i - 1]));
      if (boundary_before && i + 1 < n) {
        const unsigned char first = static_cast<unsigned char>(text[i + 1]);
        size_t punct_len = 0;
        if (first != '#' && first != '/' && !is_tag_stop_ascii(first) &&
            !is_cjk_punct_at(text, i + 1, punct_len)) {
          size_t end = i + 1;
          while (end < n) {
            const unsigned char ch = static_cast<unsigned char>(text[end]);
            if (is_tag_stop_ascii(ch)) break;
            if (is_cjk_punct_at(text, end, punct_len)) break;
            ++end;
          }
          const std::string candidate =
              normalize_single_tag(text.substr(i + 1, end - (i + 1)));
          if (!candidate.empty() && seen.insert(candidate).second) {
            out.push_back(candidate);
          }
          i = end;
          continue;
        }
      }
    }
    ++i;
  }
}

std::vector<std::string> extract_memo_tags(const std::string& basic_md,
                                           const std::string& detail_md) {
  std::vector<std::string> out;
  std::unordered_set<std::string> seen;
  scan_tags_from_text(basic_md, out, seen);
  scan_tags_from_text(detail_md, out, seen);
  return out;
}

std::string validate_utf8_text(const std::string& value, const char* label,
                               size_t max_bytes, bool allow_empty) {
  if (has_nul_byte(value) || !is_valid_utf8(value)) {
    throw CoreError("bad_request", std::string(label) + " must be valid UTF-8");
  }
  if (value.size() > max_bytes) {
    throw CoreError("bad_request", std::string(label) + " is too long");
  }
  if (!allow_empty && trim(value).empty()) {
    throw CoreError("bad_request", std::string(label) + " must not be empty");
  }
  return value;
}

std::string validate_iso_date(const std::string& raw, const char* field) {
  const std::string value = trim(raw);
  if (value.size() != 10 || value[4] != '-' || value[7] != '-') {
    throw CoreError("bad_request",
                    std::string(field) + " must use YYYY-MM-DD format");
  }
  for (size_t i = 0; i < value.size(); ++i) {
    if (i == 4 || i == 7) continue;
    if (!std::isdigit(static_cast<unsigned char>(value[i]))) {
      throw CoreError("bad_request",
                      std::string(field) + " must use YYYY-MM-DD format");
    }
  }
  const int year = std::stoi(value.substr(0, 4));
  const int month = std::stoi(value.substr(5, 2));
  const int day = std::stoi(value.substr(8, 2));
  if (year < 1970 || year > 2999 || month < 1 || month > 12) {
    throw CoreError("bad_request", std::string(field) + " is out of range");
  }
  static constexpr int kDaysInMonth[12] = {
      31, 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31};
  int max_day = kDaysInMonth[month - 1];
  if (month == 2 && is_leap_year(year)) {
    max_day = 29;
  }
  if (day < 1 || day > max_day) {
    throw CoreError("bad_request", std::string(field) + " is not a valid date");
  }
  return value;
}

json normalize_todo_steps(const json& raw) {
  if (!raw.is_array()) {
    throw CoreError("bad_request", "steps must be an array");
  }
  if (raw.size() > kMaxTodoSteps) {
    throw CoreError("bad_request", "Too many steps");
  }
  json normalized = json::array();
  std::unordered_set<std::string> seen_ids;
  for (const auto& entry : raw) {
    if (!entry.is_object()) {
      throw CoreError("bad_request", "Each step must be an object");
    }
    std::string step_id = optional_string_field(entry, "id").value_or("");
    if (step_id.empty()) {
      step_id = new_id();
    } else if (!safe_id(step_id)) {
      throw CoreError("bad_request", "Invalid step id");
    }
    if (!seen_ids.insert(step_id).second) {
      throw CoreError("bad_request", "Duplicate step id");
    }
    const std::string title = trim(validate_utf8_text(
        require_string_field(entry, "title", false), "Step title",
        kMaxTodoStepTitleBytes, false));
    const bool completed = optional_bool_field(entry, "completed", false);
    normalized.push_back(
        json{{"id", step_id}, {"title", title}, {"completed", completed}});
  }
  return normalized;
}

json parse_stored_steps(const std::string& raw) {
  if (raw.empty()) return json::array();
  const json parsed = json::parse(raw, nullptr, false);
  if (parsed.is_discarded() || !parsed.is_array()) return json::array();
  return parsed;
}

json normalize_memo_assets(const json& raw, const char* field) {
  if (!raw.is_array()) {
    throw CoreError("bad_request", std::string(field) + " must be an array");
  }
  if (raw.size() > kMaxMemoAssets) {
    throw CoreError("bad_request", std::string(field) + " exceeds maximum count");
  }
  json out = json::array();
  std::unordered_set<std::string> seen;
  for (const auto& item : raw) {
    if (!item.is_object()) {
      throw CoreError("bad_request",
                      std::string(field) + " entries must be objects");
    }
    const std::string asset_id = require_string_field(item, "assetId");
    if (!safe_id(asset_id)) {
      throw CoreError("bad_request", "Invalid asset id in memo assets");
    }
    if (!seen.insert(asset_id).second) {
      throw CoreError("bad_request", "Duplicate asset id in memo assets");
    }
    const std::string name = trim(validate_utf8_text(
        require_string_field(item, "name", false), "Asset name",
        kMaxMemoAssetNameBytes, false));
    const std::string mime = trim(validate_utf8_text(
        optional_string_field(item, "mime")
            .value_or("application/octet-stream"),
        "Asset mime", kMaxMemoAssetMimeBytes, false));
    const int64_t size = int64_field(item, "size", 0, 0, kMaxAssetBytes);
    const bool is_image = optional_bool_field(item, "isImage", false);
    out.push_back(json{{"assetId", asset_id},
                       {"name", name},
                       {"mime", mime},
                       {"size", size},
                       {"isImage", is_image}});
  }
  return out;
}

json parse_stored_assets(const std::string& raw) {
  if (raw.empty()) return json::array();
  const json parsed = json::parse(raw, nullptr, false);
  if (parsed.is_discarded() || !parsed.is_array()) return json::array();
  return parsed;
}

std::string escape_like_pattern(const std::string& query) {
  std::string escaped;
  escaped.reserve(query.size() + 4);
  for (char c : query) {
    if (c == '%' || c == '_' || c == '\\') escaped.push_back('\\');
    escaped.push_back(c);
  }
  return "%" + escaped + "%";
}

std::string derive_memo_title(const std::string& basic_md,
                              const std::string& detail_md) {
  auto first_line = [](const std::string& text) -> std::string {
    size_t start = 0;
    while (start < text.size()) {
      size_t end = text.find('\n', start);
      if (end == std::string::npos) end = text.size();
      std::string line = trim(text.substr(start, end - start));
      // Strip common leading Markdown heading/list/quote markers.
      size_t p = 0;
      while (p < line.size() &&
             (line[p] == '#' || line[p] == '>' || line[p] == '-' ||
              line[p] == '*' || line[p] == ' ')) {
        ++p;
      }
      line = trim(line.substr(p));
      if (!line.empty()) return truncate_utf8(line, 120);
      if (end == text.size()) break;
      start = end + 1;
    }
    return "";
  };
  std::string title = first_line(basic_md);
  if (title.empty()) title = first_line(detail_md);
  if (title.empty()) title = "Memo";
  return title;
}

std::string combine_memo_markdown(const std::string& basic_md,
                                  const std::string& detail_md) {
  const bool has_basic = !trim(basic_md).empty();
  const bool has_detail = !trim(detail_md).empty();
  if (has_basic && has_detail) {
    return basic_md + "\n\n---\n\n" + detail_md;
  }
  if (has_basic) return basic_md;
  return detail_md;
}

json todo_list_from_stmt(Statement& stmt) {
  json out{{"id", stmt.column_text(0)},
           {"name", stmt.column_text(1)},
           {"color", stmt.is_null(2) ? json(nullptr) : json(stmt.column_int64(2))},
           {"icon", stmt.is_null(3) ? json(nullptr) : json(stmt.column_text(3))},
           {"sortOrder", stmt.column_int64(4)},
           {"createdAt", stmt.column_int64(5)},
           {"updatedAt", stmt.column_int64(6)},
           {"activeCount", stmt.column_int64(7)}};
  return out;
}

json todo_item_from_stmt(Statement& stmt, bool has_source_ref,
                         bool has_recurrence) {
  int next_col = 13;
  json source_ref = nullptr;
  if (has_source_ref) {
    if (!stmt.is_null(next_col)) {
      source_ref = parse_stored_source_ref(stmt.column_text(next_col));
    }
    ++next_col;
  }
  json recurrence = nullptr;
  if (has_recurrence) {
    if (!stmt.is_null(next_col)) {
      recurrence = parse_stored_recurrence(stmt.column_text(next_col));
    }
    ++next_col;
  }
  return json{
      {"id", stmt.column_text(0)},
      {"listId", stmt.is_null(1) ? json(nullptr) : json(stmt.column_text(1))},
      {"title", stmt.column_text(2)},
      {"completed", stmt.column_int64(3) != 0},
      {"completedAt",
       stmt.is_null(4) ? json(nullptr) : json(stmt.column_int64(4))},
      {"important", stmt.column_int64(5) != 0},
      {"myDayDate", stmt.is_null(6) ? json(nullptr) : json(stmt.column_text(6))},
      {"dueDate", stmt.is_null(7) ? json(nullptr) : json(stmt.column_text(7))},
      {"note", stmt.column_text(8)},
      {"steps", parse_stored_steps(stmt.column_text(9))},
      {"sortOrder", stmt.column_int64(10)},
      {"createdAt", stmt.column_int64(11)},
      {"updatedAt", stmt.column_int64(12)},
      {"sourceRef", source_ref},
      {"recurrence", recurrence},
  };
}

json memo_from_stmt(Statement& stmt, bool has_source_ref) {
  const std::string basic_md = stmt.column_text(2);
  const std::string detail_md = stmt.column_text(3);
  json tags = json::array();
  for (const auto& t : extract_memo_tags(basic_md, detail_md)) {
    tags.push_back(t);
  }
  return json{
      {"id", stmt.column_text(0)},
      {"documentId", stmt.column_text(1)},
      {"basicMarkdown", basic_md},
      {"detailMarkdown", detail_md},
      {"basicAssets", parse_stored_assets(stmt.column_text(4))},
      {"detailAssets", parse_stored_assets(stmt.column_text(5))},
      {"pinned", stmt.column_int64(6) != 0},
      {"createdAt", stmt.column_int64(7)},
      {"updatedAt", stmt.column_int64(8)},
      {"sourceRef",
       (has_source_ref && !stmt.is_null(9))
           ? parse_stored_source_ref(stmt.column_text(9))
           : json(nullptr)},
      {"tags", tags},
  };
}

bool todo_list_exists(Database& db, const std::string& id) {
  Statement stmt(db.get(), "SELECT 1 FROM todo_lists WHERE id=? LIMIT 1;");
  stmt.bind_text(1, id);
  return stmt.step_row();
}

}  // namespace

// ---------------------------------------------------------------------------
// Workspace helpers for Todo & Memo
// ---------------------------------------------------------------------------

void Workspace::require_todo_memo_tables() const {
  if (!has_todo_memo_tables_) {
    throw CoreError("workspace_format_unsupported",
                    "Workspace must be migrated to schema v3 for Todo and Memo writes");
  }
}

void Workspace::detect_or_upgrade_todo_memo_extensions(bool allow_write) {
  if (!has_todo_memo_tables_ || !db_) {
    has_todo_source_ref_column_ = false;
    has_memo_source_ref_column_ = false;
    has_recurrence_column_ = false;
    has_memo_tags_table_ = false;
    return;
  }
  bool todo_has_ref =
      table_has_column(*db_, "todo_items", "source_ref_json");
  bool todo_has_rec =
      table_has_column(*db_, "todo_items", "recurrence_json");
  bool memo_has_ref =
      table_has_column(*db_, "memos", "source_ref_json");
  bool tags_table = table_has_columns(
      *db_, "memo_tags", {"memo_id", "tag"}, {"memo_id", "tag"});

  if (allow_write &&
      (!todo_has_ref || !todo_has_rec || !memo_has_ref || !tags_table)) {
    Transaction tx(*db_);
    if (!todo_has_ref) {
      db_->exec("ALTER TABLE todo_items ADD COLUMN source_ref_json TEXT;");
      todo_has_ref = true;
    }
    if (!todo_has_rec) {
      db_->exec("ALTER TABLE todo_items ADD COLUMN recurrence_json TEXT;");
      todo_has_rec = true;
    }
    if (!memo_has_ref) {
      db_->exec("ALTER TABLE memos ADD COLUMN source_ref_json TEXT;");
      memo_has_ref = true;
    }
    if (!tags_table) {
      db_->exec(
          "CREATE TABLE IF NOT EXISTS memo_tags ("
          "  memo_id TEXT NOT NULL REFERENCES memos(id) ON DELETE CASCADE,"
          "  tag TEXT NOT NULL,"
          "  PRIMARY KEY (memo_id, tag)"
          ");"
          "CREATE INDEX IF NOT EXISTS memo_tags_tag_idx "
          "ON memo_tags(tag, memo_id);");
      Statement scan(db_->get(),
                     "SELECT id, basic_markdown, detail_markdown FROM memos;");
      while (scan.step_row()) {
        sync_memo_tags_in_tx(scan.column_text(0), scan.column_text(1),
                             scan.column_text(2), true);
      }
      tags_table = true;
    }
    tx.commit();
  }
  has_todo_source_ref_column_ = todo_has_ref;
  has_memo_source_ref_column_ = memo_has_ref;
  has_recurrence_column_ = todo_has_rec;
  has_memo_tags_table_ = tags_table;
}

void Workspace::sync_memo_tags_in_tx(const std::string& memo_id,
                                     const std::string& basic_md,
                                     const std::string& detail_md,
                                     bool force) {
  if (!force && !has_memo_tags_table_) return;
  Statement del(db_->get(), "DELETE FROM memo_tags WHERE memo_id=?;");
  del.bind_text(1, memo_id);
  del.step_done();
  const auto tags = extract_memo_tags(basic_md, detail_md);
  if (tags.empty()) return;
  Statement ins(
      db_->get(),
      "INSERT OR IGNORE INTO memo_tags(memo_id, tag) VALUES(?, ?);");
  for (const auto& tag : tags) {
    ins.reset();
    ins.bind_text(1, memo_id);
    ins.bind_text(2, tag);
    ins.step_done();
  }
}

std::unordered_set<std::string> Workspace::memo_referenced_asset_ids(
    const std::string& document_id) const {
  std::unordered_set<std::string> refs;
  if (!has_todo_memo_tables_ || !safe_id(document_id)) return refs;
  Statement stmt(
      db_->get(),
      "SELECT basic_assets_json, detail_assets_json FROM memos WHERE document_id=? LIMIT 1;");
  stmt.bind_text(1, document_id);
  if (!stmt.step_row()) return refs;
  for (int col = 0; col < 2; ++col) {
    const json arr = parse_stored_assets(stmt.column_text(col));
    for (const auto& entry : arr) {
      if (entry.is_object()) {
        const std::string aid = json_string(entry, "assetId");
        if (!aid.empty()) refs.insert(aid);
      }
    }
  }
  return refs;
}

// ---------------------------------------------------------------------------
// Todo List ops
// ---------------------------------------------------------------------------

json Workspace::list_todo_lists() {
  if (!has_todo_memo_tables_) return json{{"lists", json::array()}};
  Statement stmt(
      db_->get(),
      "SELECT l.id, l.name, l.color, l.icon, l.sort_order, l.created_at, l.updated_at, "
      "(SELECT COUNT(*) FROM todo_items i WHERE i.list_id = l.id AND i.completed = 0) "
      "FROM todo_lists l ORDER BY l.sort_order ASC, l.created_at ASC, l.id ASC;");
  json lists = json::array();
  while (stmt.step_row()) {
    lists.push_back(todo_list_from_stmt(stmt));
  }
  return json{{"lists", lists}};
}

json Workspace::create_todo_list(const json& request) {
  require_writable();
  require_todo_memo_tables();
  const std::string name = trim(validate_utf8_text(
      require_string_field(request, "name", false), "List name",
      kMaxTodoListNameBytes, false));
  const auto color = optional_int64_field(request, "color");
  const auto icon = optional_string_field(request, "icon");
  if (icon && !icon->empty()) {
    validate_utf8_text(*icon, "Icon", kMaxTodoIconBytes, false);
  }
  const int64_t sort_order = int64_field(request, "sortOrder", 0, -1000000, 1000000);
  const std::string id = new_id();
  const int64_t ts = now_ms();

  Statement stmt(
      db_->get(),
      "INSERT INTO todo_lists(id, name, color, icon, sort_order, created_at, updated_at) "
      "VALUES(?, ?, ?, ?, ?, ?, ?);");
  stmt.bind_text(1, id);
  stmt.bind_text(2, name);
  if (color) stmt.bind_int64(3, *color);
  else stmt.bind_null(3);
  if (icon && !trim(*icon).empty()) stmt.bind_text(4, trim(*icon));
  else stmt.bind_null(4);
  stmt.bind_int64(5, sort_order);
  stmt.bind_int64(6, ts);
  stmt.bind_int64(7, ts);
  stmt.step_done();

  return json{{"list",
               json{{"id", id},
                    {"name", name},
                    {"color", color ? json(*color) : json(nullptr)},
                    {"icon", (icon && !trim(*icon).empty()) ? json(trim(*icon))
                                                            : json(nullptr)},
                    {"sortOrder", sort_order},
                    {"createdAt", ts},
                    {"updatedAt", ts},
                    {"activeCount", 0}}}};
}

json Workspace::update_todo_list(const json& request) {
  require_writable();
  require_todo_memo_tables();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid todo list id");

  Statement existing(
      db_->get(),
      "SELECT id, name, color, icon, sort_order, created_at, updated_at, "
      "(SELECT COUNT(*) FROM todo_items i WHERE i.list_id = todo_lists.id AND i.completed = 0) "
      "FROM todo_lists WHERE id=?;");
  existing.bind_text(1, id);
  if (!existing.step_row()) {
    throw CoreError("todo_list_not_found", "Todo list not found");
  }
  std::string name = existing.column_text(1);
  std::optional<int64_t> color =
      existing.is_null(2) ? std::nullopt
                          : std::optional<int64_t>(existing.column_int64(2));
  std::optional<std::string> icon =
      existing.is_null(3) ? std::nullopt
                          : std::optional<std::string>(existing.column_text(3));
  int64_t sort_order = existing.column_int64(4);
  const int64_t created_at = existing.column_int64(5);
  const int64_t active_count = existing.column_int64(7);

  if (auto next_name = optional_string_field(request, "name")) {
    name = trim(validate_utf8_text(*next_name, "List name", kMaxTodoListNameBytes,
                                   false));
  }
  if (optional_bool_field(request, "clearColor", false)) {
    color.reset();
  } else if (auto next_color = optional_int64_field(request, "color")) {
    color = *next_color;
  }
  if (optional_bool_field(request, "clearIcon", false)) {
    icon.reset();
  } else if (auto next_icon = optional_string_field(request, "icon")) {
    const std::string trimmed = trim(*next_icon);
    if (trimmed.empty()) {
      icon.reset();
    } else {
      validate_utf8_text(trimmed, "Icon", kMaxTodoIconBytes, false);
      icon = trimmed;
    }
  }
  if (request.contains("sortOrder") && !request["sortOrder"].is_null()) {
    sort_order = int64_field(request, "sortOrder", sort_order, -1000000, 1000000);
  }
  const int64_t ts = now_ms();

  Statement upd(
      db_->get(),
      "UPDATE todo_lists SET name=?, color=?, icon=?, sort_order=?, updated_at=? WHERE id=?;");
  upd.bind_text(1, name);
  if (color) upd.bind_int64(2, *color);
  else upd.bind_null(2);
  if (icon) upd.bind_text(3, *icon);
  else upd.bind_null(3);
  upd.bind_int64(4, sort_order);
  upd.bind_int64(5, ts);
  upd.bind_text(6, id);
  upd.step_done();

  return json{{"list",
               json{{"id", id},
                    {"name", name},
                    {"color", color ? json(*color) : json(nullptr)},
                    {"icon", icon ? json(*icon) : json(nullptr)},
                    {"sortOrder", sort_order},
                    {"createdAt", created_at},
                    {"updatedAt", ts},
                    {"activeCount", active_count}}}};
}

json Workspace::delete_todo_list(const json& request) {
  require_writable();
  require_todo_memo_tables();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid todo list id");
  if (!todo_list_exists(*db_, id)) {
    throw CoreError("todo_list_not_found", "Todo list not found");
  }
  const bool delete_items = optional_bool_field(request, "deleteItems", false);
  Transaction tx(*db_);
  if (delete_items) {
    Statement del_items(db_->get(), "DELETE FROM todo_items WHERE list_id=?;");
    del_items.bind_text(1, id);
    del_items.step_done();
  }
  Statement del_list(db_->get(), "DELETE FROM todo_lists WHERE id=?;");
  del_list.bind_text(1, id);
  del_list.step_done();
  tx.commit();
  return json{{"deleted", true}, {"id", id}};
}

// ---------------------------------------------------------------------------
// Todo Item ops
// ---------------------------------------------------------------------------

json Workspace::list_todo_items(const json& request) {
  if (!has_todo_memo_tables_) {
    return json{{"items", json::array()},
                {"counts",
                 {{"all", 0},
                  {"myDay", 0},
                  {"important", 0},
                  {"planned", 0},
                  {"tasks", 0}}}};
  }
  const std::string filter =
      optional_string_field(request, "filter").value_or("all");
  const std::string list_id =
      optional_string_field(request, "listId").value_or("");
  const auto today_opt = optional_string_field(request, "today");
  const std::string today =
      (today_opt && !trim(*today_opt).empty())
          ? validate_iso_date(*today_opt, "today")
          : "";
  const std::string query =
      trim(optional_string_field(request, "query").value_or(""));
  const bool include_completed =
      optional_bool_field(request, "includeCompleted", true);

  std::string sql =
      "SELECT id, list_id, title, completed, completed_at, important, "
      "my_day_date, due_date, note, steps_json, sort_order, created_at, updated_at";
  if (has_todo_source_ref_column_) sql += ", source_ref_json";
  if (has_recurrence_column_) sql += ", recurrence_json";
  sql += " FROM todo_items WHERE 1=1";
  if (!include_completed) {
    sql += " AND completed=0";
  }
  if (filter == "my_day") {
    if (today.empty()) {
      sql += " AND my_day_date IS NOT NULL";
    } else {
      sql += " AND (my_day_date=? OR (due_date IS NOT NULL AND due_date <= ? AND completed=0))";
    }
  } else if (filter == "important") {
    sql += " AND important=1";
  } else if (filter == "planned") {
    sql += " AND due_date IS NOT NULL";
  } else if (filter == "tasks") {
    sql += " AND list_id IS NULL";
  } else if (filter == "list") {
    if (!safe_id(list_id)) throw CoreError("bad_request", "Invalid todo list id");
    sql += " AND list_id=?";
  } else if (filter != "all") {
    throw CoreError("bad_request", "Unknown todo filter: " + filter);
  }
  if (!query.empty()) {
    sql += " AND (title LIKE ? ESCAPE '\\' OR note LIKE ? ESCAPE '\\' "
           "OR EXISTS (SELECT 1 FROM json_each(steps_json) "
           "WHERE json_extract(value, '$.title') LIKE ? ESCAPE '\\'))";
  }
  if (filter == "planned") {
    sql += " ORDER BY completed ASC, due_date ASC, important DESC, created_at DESC;";
  } else {
    sql += " ORDER BY completed ASC, important DESC, sort_order ASC, created_at DESC, id DESC;";
  }

  Statement stmt(db_->get(), sql.c_str());
  int bind_idx = 1;
  if (filter == "my_day" && !today.empty()) {
    stmt.bind_text(bind_idx++, today);
    stmt.bind_text(bind_idx++, today);
  } else if (filter == "list") {
    stmt.bind_text(bind_idx++, list_id);
  }
  if (!query.empty()) {
    const std::string pat = escape_like_pattern(query);
    stmt.bind_text(bind_idx++, pat);
    stmt.bind_text(bind_idx++, pat);
    stmt.bind_text(bind_idx++, pat);
  }

  json items = json::array();
  while (stmt.step_row()) {
    items.push_back(todo_item_from_stmt(stmt, has_todo_source_ref_column_,
                                        has_recurrence_column_));
  }

  // Compute active (incomplete) smart-view counts in one clean pass.
  int64_t count_all = 0;
  int64_t count_my_day = 0;
  int64_t count_important = 0;
  int64_t count_planned = 0;
  int64_t count_tasks = 0;
  {
    Statement cstmt(
        db_->get(),
        "SELECT "
        "COUNT(*), "
        "SUM(CASE WHEN important=1 THEN 1 ELSE 0 END), "
        "SUM(CASE WHEN due_date IS NOT NULL THEN 1 ELSE 0 END), "
        "SUM(CASE WHEN list_id IS NULL THEN 1 ELSE 0 END), "
        "SUM(CASE WHEN (? != '' AND (my_day_date=? OR (due_date IS NOT NULL AND due_date <= ?))) "
        "OR (? = '' AND my_day_date IS NOT NULL) THEN 1 ELSE 0 END) "
        "FROM todo_items WHERE completed=0;");
    cstmt.bind_text(1, today);
    cstmt.bind_text(2, today);
    cstmt.bind_text(3, today);
    cstmt.bind_text(4, today);
    if (cstmt.step_row()) {
      count_all = cstmt.column_int64(0);
      count_important = cstmt.is_null(1) ? 0 : cstmt.column_int64(1);
      count_planned = cstmt.is_null(2) ? 0 : cstmt.column_int64(2);
      count_tasks = cstmt.is_null(3) ? 0 : cstmt.column_int64(3);
      count_my_day = cstmt.is_null(4) ? 0 : cstmt.column_int64(4);
    }
  }

  return json{{"items", items},
              {"counts",
               {{"all", count_all},
                {"myDay", count_my_day},
                {"important", count_important},
                {"planned", count_planned},
                {"tasks", count_tasks}}}};
}

json Workspace::create_todo_item(const json& request) {
  require_writable();
  require_todo_memo_tables();
  const std::string title = trim(validate_utf8_text(
      require_string_field(request, "title", false), "Todo title",
      kMaxTodoTitleBytes, false));
  const auto list_id_opt = optional_string_field(request, "listId");
  std::optional<std::string> list_id;
  if (list_id_opt && !list_id_opt->empty()) {
    if (!safe_id(*list_id_opt)) {
      throw CoreError("bad_request", "Invalid todo list id");
    }
    if (!todo_list_exists(*db_, *list_id_opt)) {
      throw CoreError("todo_list_not_found", "Todo list not found");
    }
    list_id = *list_id_opt;
  }
  const bool important = optional_bool_field(request, "important", false);
  std::optional<std::string> my_day_date;
  if (auto raw = optional_string_field(request, "myDayDate");
      raw && !trim(*raw).empty()) {
    my_day_date = validate_iso_date(*raw, "myDayDate");
  }
  std::optional<std::string> due_date;
  if (auto raw = optional_string_field(request, "dueDate");
      raw && !trim(*raw).empty()) {
    due_date = validate_iso_date(*raw, "dueDate");
  }
  const std::string note = validate_utf8_text(
      optional_string_field(request, "note").value_or(""), "Todo note",
      kMaxTodoNoteBytes, true);
  json steps = json::array();
  if (request.contains("steps") && !request["steps"].is_null()) {
    steps = normalize_todo_steps(request["steps"]);
  }
  json source_ref = nullptr;
  if (request.contains("sourceRef") && !request["sourceRef"].is_null()) {
    source_ref = normalize_source_ref(request["sourceRef"]);
  }
  json recurrence = nullptr;
  if (request.contains("recurrence") && !request["recurrence"].is_null()) {
    recurrence = normalize_recurrence(request["recurrence"]);
  }
  const int64_t sort_order = int64_field(request, "sortOrder", 0, -1000000, 1000000);
  const std::string id = new_id();
  const int64_t ts = now_ms();

  const bool write_both_todo_ext =
      has_todo_source_ref_column_ && has_recurrence_column_;
  if (write_both_todo_ext) {
    Statement stmt(
        db_->get(),
        "INSERT INTO todo_items(id, list_id, title, completed, completed_at, "
        "important, my_day_date, due_date, note, steps_json, source_ref_json, "
        "recurrence_json, sort_order, created_at, updated_at) "
        "VALUES(?, ?, ?, 0, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?);");
    stmt.bind_text(1, id);
    if (list_id) stmt.bind_text(2, *list_id);
    else stmt.bind_null(2);
    stmt.bind_text(3, title);
    stmt.bind_int64(4, important ? 1 : 0);
    if (my_day_date) stmt.bind_text(5, *my_day_date);
    else stmt.bind_null(5);
    if (due_date) stmt.bind_text(6, *due_date);
    else stmt.bind_null(6);
    stmt.bind_text(7, note);
    stmt.bind_text(8, steps.dump());
    if (!source_ref.is_null()) stmt.bind_text(9, source_ref.dump());
    else stmt.bind_null(9);
    if (!recurrence.is_null()) stmt.bind_text(10, recurrence.dump());
    else stmt.bind_null(10);
    stmt.bind_int64(11, sort_order);
    stmt.bind_int64(12, ts);
    stmt.bind_int64(13, ts);
    stmt.step_done();
  } else {
    Statement stmt(
        db_->get(),
        "INSERT INTO todo_items(id, list_id, title, completed, completed_at, "
        "important, my_day_date, due_date, note, steps_json, sort_order, created_at, updated_at) "
        "VALUES(?, ?, ?, 0, NULL, ?, ?, ?, ?, ?, ?, ?, ?);");
    stmt.bind_text(1, id);
    if (list_id) stmt.bind_text(2, *list_id);
    else stmt.bind_null(2);
    stmt.bind_text(3, title);
    stmt.bind_int64(4, important ? 1 : 0);
    if (my_day_date) stmt.bind_text(5, *my_day_date);
    else stmt.bind_null(5);
    if (due_date) stmt.bind_text(6, *due_date);
    else stmt.bind_null(6);
    stmt.bind_text(7, note);
    stmt.bind_text(8, steps.dump());
    stmt.bind_int64(9, sort_order);
    stmt.bind_int64(10, ts);
    stmt.bind_int64(11, ts);
    stmt.step_done();
  }

  return json{{"item",
               json{{"id", id},
                    {"listId", list_id ? json(*list_id) : json(nullptr)},
                    {"title", title},
                    {"completed", false},
                    {"completedAt", nullptr},
                    {"important", important},
                    {"myDayDate",
                     my_day_date ? json(*my_day_date) : json(nullptr)},
                    {"dueDate", due_date ? json(*due_date) : json(nullptr)},
                    {"note", note},
                    {"steps", steps},
                    {"sourceRef", write_both_todo_ext ? source_ref : json(nullptr)},
                    {"recurrence", write_both_todo_ext ? recurrence : json(nullptr)},
                    {"sortOrder", sort_order},
                    {"createdAt", ts},
                    {"updatedAt", ts}}}};
}

json Workspace::update_todo_item(const json& request) {
  require_writable();
  require_todo_memo_tables();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid todo item id");

  std::string sel_sql =
      "SELECT id, list_id, title, completed, completed_at, important, "
      "my_day_date, due_date, note, steps_json, sort_order, created_at, updated_at";
  if (has_todo_source_ref_column_) sel_sql += ", source_ref_json";
  if (has_recurrence_column_) sel_sql += ", recurrence_json";
  sel_sql += " FROM todo_items WHERE id=?;";
  Statement existing(db_->get(), sel_sql.c_str());
  existing.bind_text(1, id);
  if (!existing.step_row()) {
    throw CoreError("todo_not_found", "Todo item not found");
  }
  std::optional<std::string> list_id =
      existing.is_null(1) ? std::nullopt
                          : std::optional<std::string>(existing.column_text(1));
  std::string title = existing.column_text(2);
  const bool was_completed = existing.column_int64(3) != 0;
  bool completed = was_completed;
  std::optional<int64_t> completed_at =
      existing.is_null(4) ? std::nullopt
                          : std::optional<int64_t>(existing.column_int64(4));
  bool important = existing.column_int64(5) != 0;
  std::optional<std::string> my_day_date =
      existing.is_null(6) ? std::nullopt
                          : std::optional<std::string>(existing.column_text(6));
  std::optional<std::string> due_date =
      existing.is_null(7) ? std::nullopt
                          : std::optional<std::string>(existing.column_text(7));
  std::string note = existing.column_text(8);
  json steps = parse_stored_steps(existing.column_text(9));
  int64_t sort_order = existing.column_int64(10);
  const int64_t created_at = existing.column_int64(11);
  int extra_col = 13;
  json source_ref = nullptr;
  if (has_todo_source_ref_column_) {
    if (!existing.is_null(extra_col)) {
      source_ref = parse_stored_source_ref(existing.column_text(extra_col));
    }
    ++extra_col;
  }
  json recurrence = nullptr;
  if (has_recurrence_column_) {
    if (!existing.is_null(extra_col)) {
      recurrence = parse_stored_recurrence(existing.column_text(extra_col));
    }
    ++extra_col;
  }
  const int64_t ts = now_ms();

  if (auto next_title = optional_string_field(request, "title")) {
    title = trim(validate_utf8_text(*next_title, "Todo title",
                                    kMaxTodoTitleBytes, false));
  }
  if (optional_bool_field(request, "clearListId", false)) {
    list_id.reset();
  } else if (auto next_list = optional_string_field(request, "listId")) {
    if (next_list->empty()) {
      list_id.reset();
    } else {
      if (!safe_id(*next_list)) {
        throw CoreError("bad_request", "Invalid todo list id");
      }
      if (!todo_list_exists(*db_, *next_list)) {
        throw CoreError("todo_list_not_found", "Todo list not found");
      }
      list_id = *next_list;
    }
  }
  if (request.contains("completed") && !request["completed"].is_null()) {
    const bool next_completed = optional_bool_field(request, "completed", completed);
    if (next_completed != completed) {
      completed = next_completed;
      if (completed) completed_at = ts;
      else completed_at.reset();
    }
  }
  if (request.contains("important") && !request["important"].is_null()) {
    important = optional_bool_field(request, "important", important);
  }
  if (optional_bool_field(request, "clearMyDayDate", false)) {
    my_day_date.reset();
  } else if (auto next_my_day = optional_string_field(request, "myDayDate")) {
    if (trim(*next_my_day).empty()) my_day_date.reset();
    else my_day_date = validate_iso_date(*next_my_day, "myDayDate");
  }
  if (optional_bool_field(request, "clearDueDate", false)) {
    due_date.reset();
  } else if (auto next_due = optional_string_field(request, "dueDate")) {
    if (trim(*next_due).empty()) due_date.reset();
    else due_date = validate_iso_date(*next_due, "dueDate");
  }
  if (auto next_note = optional_string_field(request, "note")) {
    note = validate_utf8_text(*next_note, "Todo note", kMaxTodoNoteBytes, true);
  }
  if (request.contains("steps") && !request["steps"].is_null()) {
    steps = normalize_todo_steps(request["steps"]);
  }
  if (optional_bool_field(request, "clearSourceRef", false)) {
    source_ref = nullptr;
  } else if (request.contains("sourceRef") && !request["sourceRef"].is_null()) {
    source_ref = normalize_source_ref(request["sourceRef"]);
  }
  if (optional_bool_field(request, "clearRecurrence", false)) {
    recurrence = nullptr;
  } else if (request.contains("recurrence") &&
             !request["recurrence"].is_null()) {
    recurrence = normalize_recurrence(request["recurrence"]);
  }
  if (request.contains("sortOrder") && !request["sortOrder"].is_null()) {
    sort_order = int64_field(request, "sortOrder", sort_order, -1000000, 1000000);
  }

  // When transitioning an incomplete recurring task to completed, spawn the
  // next occurrence atomically inside the same transaction.
  json next_item_json = nullptr;
  Transaction tx(*db_);
  const bool write_both_todo_ext =
      has_todo_source_ref_column_ && has_recurrence_column_;
  if (write_both_todo_ext) {
    Statement upd(
        db_->get(),
        "UPDATE todo_items SET list_id=?, title=?, completed=?, completed_at=?, "
        "important=?, my_day_date=?, due_date=?, note=?, steps_json=?, "
        "source_ref_json=?, recurrence_json=?, sort_order=?, updated_at=? WHERE id=?;");
    if (list_id) upd.bind_text(1, *list_id);
    else upd.bind_null(1);
    upd.bind_text(2, title);
    upd.bind_int64(3, completed ? 1 : 0);
    if (completed_at) upd.bind_int64(4, *completed_at);
    else upd.bind_null(4);
    upd.bind_int64(5, important ? 1 : 0);
    if (my_day_date) upd.bind_text(6, *my_day_date);
    else upd.bind_null(6);
    if (due_date) upd.bind_text(7, *due_date);
    else upd.bind_null(7);
    upd.bind_text(8, note);
    upd.bind_text(9, steps.dump());
    if (!source_ref.is_null()) upd.bind_text(10, source_ref.dump());
    else upd.bind_null(10);
    if (!recurrence.is_null()) upd.bind_text(11, recurrence.dump());
    else upd.bind_null(11);
    upd.bind_int64(12, sort_order);
    upd.bind_int64(13, ts);
    upd.bind_text(14, id);
    upd.step_done();

    if (!was_completed && completed && !recurrence.is_null()) {
      std::string base_date;
      if (due_date && is_valid_iso_date_str(*due_date)) {
        base_date = *due_date;
      } else if (auto t = optional_string_field(request, "today");
                 t && !trim(*t).empty()) {
        base_date = validate_iso_date(*t, "today");
      } else if (my_day_date && is_valid_iso_date_str(*my_day_date)) {
        base_date = *my_day_date;
      } else {
        base_date = civil_from_days(ts / 86400000);
      }
      const auto next_due_opt =
          compute_next_recurrence_date(base_date, recurrence);
      if (next_due_opt) {
        const std::string& next_due = *next_due_opt;
        const std::string next_id = new_id();
        json reset_steps = json::array();
        for (const auto& s : steps) {
          if (!s.is_object()) continue;
          reset_steps.push_back(json{{"id", new_id()},
                                     {"title", s.value("title", "")},
                                     {"completed", false}});
        }
        Statement ins(
            db_->get(),
            "INSERT INTO todo_items(id, list_id, title, completed, completed_at, "
            "important, my_day_date, due_date, note, steps_json, source_ref_json, "
            "recurrence_json, sort_order, created_at, updated_at) "
            "VALUES(?, ?, ?, 0, NULL, ?, NULL, ?, ?, ?, ?, ?, ?, ?, ?);");
        ins.bind_text(1, next_id);
        if (list_id) ins.bind_text(2, *list_id);
        else ins.bind_null(2);
        ins.bind_text(3, title);
        ins.bind_int64(4, important ? 1 : 0);
        ins.bind_text(5, next_due);
        ins.bind_text(6, note);
        ins.bind_text(7, reset_steps.dump());
        if (!source_ref.is_null()) ins.bind_text(8, source_ref.dump());
        else ins.bind_null(8);
        ins.bind_text(9, recurrence.dump());
        ins.bind_int64(10, sort_order);
        ins.bind_int64(11, ts + 1);
        ins.bind_int64(12, ts + 1);
        ins.step_done();
        next_item_json = json{
            {"id", next_id},
            {"listId", list_id ? json(*list_id) : json(nullptr)},
            {"title", title},
            {"completed", false},
            {"completedAt", nullptr},
            {"important", important},
            {"myDayDate", nullptr},
            {"dueDate", next_due},
            {"note", note},
            {"steps", reset_steps},
            {"sourceRef", source_ref},
            {"recurrence", recurrence},
            {"sortOrder", sort_order},
            {"createdAt", ts + 1},
            {"updatedAt", ts + 1},
        };
      }
    }
  } else {
    Statement upd(
        db_->get(),
        "UPDATE todo_items SET list_id=?, title=?, completed=?, completed_at=?, "
        "important=?, my_day_date=?, due_date=?, note=?, steps_json=?, sort_order=?, "
        "updated_at=? WHERE id=?;");
    if (list_id) upd.bind_text(1, *list_id);
    else upd.bind_null(1);
    upd.bind_text(2, title);
    upd.bind_int64(3, completed ? 1 : 0);
    if (completed_at) upd.bind_int64(4, *completed_at);
    else upd.bind_null(4);
    upd.bind_int64(5, important ? 1 : 0);
    if (my_day_date) upd.bind_text(6, *my_day_date);
    else upd.bind_null(6);
    if (due_date) upd.bind_text(7, *due_date);
    else upd.bind_null(7);
    upd.bind_text(8, note);
    upd.bind_text(9, steps.dump());
    upd.bind_int64(10, sort_order);
    upd.bind_int64(11, ts);
    upd.bind_text(12, id);
    upd.step_done();
  }
  tx.commit();

  json response{
      {"item",
       json{{"id", id},
            {"listId", list_id ? json(*list_id) : json(nullptr)},
            {"title", title},
            {"completed", completed},
            {"completedAt",
             completed_at ? json(*completed_at) : json(nullptr)},
            {"important", important},
            {"myDayDate", my_day_date ? json(*my_day_date) : json(nullptr)},
            {"dueDate", due_date ? json(*due_date) : json(nullptr)},
            {"note", note},
            {"steps", steps},
            {"sourceRef", write_both_todo_ext ? source_ref : json(nullptr)},
            {"recurrence", write_both_todo_ext ? recurrence : json(nullptr)},
            {"sortOrder", sort_order},
            {"createdAt", created_at},
            {"updatedAt", ts}}}};
  if (!next_item_json.is_null()) {
    response["nextItem"] = std::move(next_item_json);
  }
  return response;
}

json Workspace::reorder_todo_items(const json& request) {
  require_writable();
  require_todo_memo_tables();
  if (!request.contains("orderedIds") || !request["orderedIds"].is_array()) {
    throw CoreError("bad_request", "orderedIds must be an array");
  }
  const auto& arr = request["orderedIds"];
  if (arr.size() > 5000) {
    throw CoreError("bad_request", "orderedIds exceeds maximum size");
  }
  std::vector<std::string> ids;
  ids.reserve(arr.size());
  for (const auto& entry : arr) {
    if (!entry.is_string()) {
      throw CoreError("bad_request", "orderedIds entries must be strings");
    }
    const std::string id = entry.get<std::string>();
    if (!safe_id(id)) {
      throw CoreError("bad_request", "Invalid todo item id in orderedIds");
    }
    ids.push_back(id);
  }
  const int64_t ts = now_ms();
  Transaction tx(*db_);
  Statement upd(
      db_->get(),
      "UPDATE todo_items SET sort_order=?, updated_at=? WHERE id=?;");
  for (size_t i = 0; i < ids.size(); ++i) {
    upd.reset();
    upd.bind_int64(1, static_cast<int64_t>(i));
    upd.bind_int64(2, ts);
    upd.bind_text(3, ids[i]);
    upd.step_done();
  }
  tx.commit();
  return json{{"reordered", static_cast<int64_t>(ids.size())}};
}

json Workspace::delete_todo_item(const json& request) {
  require_writable();
  require_todo_memo_tables();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid todo item id");
  Statement check(db_->get(), "SELECT 1 FROM todo_items WHERE id=? LIMIT 1;");
  check.bind_text(1, id);
  if (!check.step_row()) {
    throw CoreError("todo_not_found", "Todo item not found");
  }
  Statement del(db_->get(), "DELETE FROM todo_items WHERE id=?;");
  del.bind_text(1, id);
  del.step_done();
  return json{{"deleted", true}, {"id", id}};
}

// ---------------------------------------------------------------------------
// Memo (IM-style single-page note) ops
// ---------------------------------------------------------------------------

json Workspace::list_memos(const json& request) {
  if (!has_todo_memo_tables_) {
    return json{{"memos", json::array()}, {"total", 0}, {"hasMore", false}};
  }
  const std::string query =
      trim(optional_string_field(request, "query").value_or(""));
  const std::string raw_tag_filter =
      trim(optional_string_field(request, "tag").value_or(""));
  std::string tag_filter = raw_tag_filter;
  while (!tag_filter.empty() && tag_filter.front() == '#') {
    tag_filter.erase(tag_filter.begin());
  }
  tag_filter = normalize_single_tag(tag_filter);
  if (!raw_tag_filter.empty() && tag_filter.empty()) {
    return json{{"memos", json::array()}, {"total", 0}, {"hasMore", false}};
  }
  const bool pinned_only = optional_bool_field(request, "pinnedOnly", false);
  const int64_t limit = int64_field(request, "limit", 500, 1, 2000);
  const int64_t offset = int64_field(request, "offset", 0, 0, 1000000);

  std::string where = " WHERE 1=1";
  if (pinned_only) where += " AND pinned=1";
  if (!tag_filter.empty()) {
    if (has_memo_tags_table_) {
      where += " AND EXISTS (SELECT 1 FROM memo_tags mt "
               "WHERE mt.memo_id = memos.id AND (mt.tag = ? OR mt.tag LIKE ? ESCAPE '\\'))";
    } else {
      where += " AND (basic_markdown LIKE ? ESCAPE '\\' OR detail_markdown LIKE ? ESCAPE '\\')";
    }
  }
  if (!query.empty()) {
    where += " AND (basic_markdown LIKE ? ESCAPE '\\' OR detail_markdown LIKE ? ESCAPE '\\' "
             "OR EXISTS (SELECT 1 FROM json_each(basic_assets_json) "
             "WHERE json_extract(value, '$.name') LIKE ? ESCAPE '\\') "
             "OR EXISTS (SELECT 1 FROM json_each(detail_assets_json) "
             "WHERE json_extract(value, '$.name') LIKE ? ESCAPE '\\'))";
  }

  auto bind_filters = [&](Statement& st) -> int {
    int i = 1;
    if (!tag_filter.empty()) {
      if (has_memo_tags_table_) {
        st.bind_text(i++, tag_filter);
        // Prefix match nested tags like #reading/physics when filtering #reading
        std::string prefix;
        for (char c : tag_filter) {
          if (c == '%' || c == '_' || c == '\\') prefix.push_back('\\');
          prefix.push_back(c);
        }
        st.bind_text(i++, prefix + "/%");
      } else {
        const std::string pat = escape_like_pattern("#" + tag_filter);
        st.bind_text(i++, pat);
        st.bind_text(i++, pat);
      }
    }
    if (!query.empty()) {
      const std::string pat = escape_like_pattern(query);
      st.bind_text(i++, pat);
      st.bind_text(i++, pat);
      st.bind_text(i++, pat);
      st.bind_text(i++, pat);
    }
    return i;
  };

  int64_t total = 0;
  {
    const std::string count_sql = "SELECT COUNT(*) FROM memos" + where + ";";
    Statement cstmt(db_->get(), count_sql.c_str());
    bind_filters(cstmt);
    if (cstmt.step_row()) total = cstmt.column_int64(0);
  }

  // Fetch the newest `limit` memos (DESC) and reverse to ascending IM order so
  // memo #501+ never disappears behind the oldest 500 messages.
  const std::string cols = has_memo_source_ref_column_
                               ? "id, document_id, basic_markdown, detail_markdown, "
                                 "basic_assets_json, detail_assets_json, pinned, "
                                 "created_at, updated_at, source_ref_json"
                               : "id, document_id, basic_markdown, detail_markdown, "
                                 "basic_assets_json, detail_assets_json, pinned, "
                                 "created_at, updated_at";
  const std::string sql =
      "SELECT " + cols + " FROM memos" + where +
      " ORDER BY created_at DESC, id DESC LIMIT ? OFFSET ?;";
  Statement stmt(db_->get(), sql.c_str());
  int idx = bind_filters(stmt);
  stmt.bind_int64(idx++, limit);
  stmt.bind_int64(idx++, offset);

  std::vector<json> collected;
  while (stmt.step_row()) {
    collected.push_back(memo_from_stmt(stmt, has_memo_source_ref_column_));
  }
  std::reverse(collected.begin(), collected.end());
  const bool has_more =
      (offset + static_cast<int64_t>(collected.size())) < total;
  json memos = json::array();
  for (auto& item : collected) {
    memos.push_back(std::move(item));
  }
  return json{{"memos", memos}, {"total", total}, {"hasMore", has_more}};
}

json Workspace::list_memo_tags() {
  if (!has_todo_memo_tables_ || !has_memo_tags_table_) {
    return json{{"tags", json::array()}};
  }
  Statement stmt(
      db_->get(),
      "SELECT tag, COUNT(*) AS cnt FROM memo_tags "
      "GROUP BY tag ORDER BY cnt DESC, tag ASC LIMIT 200;");
  json tags = json::array();
  while (stmt.step_row()) {
    tags.push_back(
        json{{"tag", stmt.column_text(0)}, {"count", stmt.column_int64(1)}});
  }
  return json{{"tags", tags}};
}

json Workspace::get_memo(const json& request) {
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid memo id");
  if (!has_todo_memo_tables_) {
    throw CoreError("memo_not_found", "Memo not found");
  }
  const char* sql =
      has_memo_source_ref_column_
          ? "SELECT id, document_id, basic_markdown, detail_markdown, "
            "basic_assets_json, detail_assets_json, pinned, created_at, "
            "updated_at, source_ref_json FROM memos WHERE id=?;"
          : "SELECT id, document_id, basic_markdown, detail_markdown, "
            "basic_assets_json, detail_assets_json, pinned, created_at, "
            "updated_at FROM memos WHERE id=?;";
  Statement stmt(db_->get(), sql);
  stmt.bind_text(1, id);
  if (!stmt.step_row()) {
    throw CoreError("memo_not_found", "Memo not found");
  }
  return json{{"memo", memo_from_stmt(stmt, has_memo_source_ref_column_)}};
}

json Workspace::create_memo(const json& request) {
  require_writable();
  require_todo_memo_tables();
  const std::string basic_md = validate_utf8_text(
      optional_string_field(request, "basicMarkdown").value_or(""),
      "basicMarkdown", kMaxMemoMarkdownBytes, true);
  const std::string detail_md = validate_utf8_text(
      optional_string_field(request, "detailMarkdown").value_or(""),
      "detailMarkdown", kMaxMemoMarkdownBytes, true);
  json basic_assets = json::array();
  if (request.contains("basicAssets") && !request["basicAssets"].is_null()) {
    basic_assets = normalize_memo_assets(request["basicAssets"], "basicAssets");
  }
  json detail_assets = json::array();
  if (request.contains("detailAssets") && !request["detailAssets"].is_null()) {
    detail_assets =
        normalize_memo_assets(request["detailAssets"], "detailAssets");
  }
  const bool pinned = optional_bool_field(request, "pinned", false);
  json source_ref = nullptr;
  if (request.contains("sourceRef") && !request["sourceRef"].is_null()) {
    source_ref = normalize_source_ref(request["sourceRef"]);
  }

  const std::string memo_id = new_id();
  const std::string doc_id = new_id();
  const std::string page_id = new_id();
  const std::string layer_id = new_id();
  const int64_t ts = now_ms();
  const std::string title = validate_title(derive_memo_title(basic_md, detail_md));
  const std::string combined_md = combine_memo_markdown(basic_md, detail_md);
  const json paper = paper_from_request(json{{"paper", {{"preset", "A4"}}}});

  // Create a genuine single-page .meowo package backing this memo so streaming
  // assets (images & attachments), Markdown export, .meowo export, and full
  // canvas annotation all work natively without duplication.
  const fs::path temp = documents_dir() / (".memo-" + doc_id + ".meowo");
  TempPath cleanup(temp);
  {
    Database doc = create_new_document_db(temp);
    Transaction tx(doc);
    insert_document_row(
        doc, json{{"id", doc_id},
                  {"title", title},
                  {"kind", "paged"},
                  {"createdAt", ts},
                  {"updatedAt", ts},
                  {"paper", paper},
                  {"book", nullptr},
                  {"brushes", default_brushes()}});
    json page_json{{"id", page_id},
                   {"index", 0},
                   {"width", paper["width"]},
                   {"height", paper["height"]},
                   {"background", "blank"},
                   {"isNotePage", true},
                   {"body", json{{"markdown", combined_md},
                                 {"fontSize", 16.0},
                                 {"lineHeight", 1.55},
                                 {"color", "#1F2328"},
                                 {"align", "left"},
                                 {"opacity", 1.0}}}};
    insert_page_row(doc, page_json);
    insert_layer_row(doc, json{{"id", layer_id},
                               {"pageId", page_id},
                               {"index", 0},
                               {"name", "Layer 1"},
                               {"visible", true},
                               {"locked", false},
                               {"opacity", 1.0}});
    tx.commit();
    finalize_document_file(doc);
  }
  const fs::path final_path = document_path(doc_id);
  std::string publish_msg;
  if (publish_temp_file(temp, final_path, false, publish_msg) !=
      PublishStatus::kOk) {
    throw CoreError("storage_failed",
                    "Unable to create memo document: " + publish_msg);
  }
  cleanup.release();

  try {
    Transaction tx(*db_);
    Statement ins_doc(
        db_->get(),
        "INSERT INTO documents(id, title, kind, created_at, updated_at, folder_id, "
        "favorite, deleted_at, last_opened, page_count, book_format, author, search_text) "
        "VALUES(?, ?, 'paged', ?, ?, NULL, 0, NULL, ?, 1, NULL, NULL, ?);");
    ins_doc.bind_text(1, doc_id);
    ins_doc.bind_text(2, title);
    ins_doc.bind_int64(3, ts);
    ins_doc.bind_int64(4, ts);
    ins_doc.bind_int64(5, ts);
    ins_doc.bind_text(6, combined_md);
    ins_doc.step_done();

    if (has_memo_source_ref_column_) {
      Statement ins_memo(
          db_->get(),
          "INSERT INTO memos(id, document_id, basic_markdown, detail_markdown, "
          "basic_assets_json, detail_assets_json, source_ref_json, pinned, "
          "created_at, updated_at) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?);");
      ins_memo.bind_text(1, memo_id);
      ins_memo.bind_text(2, doc_id);
      ins_memo.bind_text(3, basic_md);
      ins_memo.bind_text(4, detail_md);
      ins_memo.bind_text(5, basic_assets.dump());
      ins_memo.bind_text(6, detail_assets.dump());
      if (!source_ref.is_null()) ins_memo.bind_text(7, source_ref.dump());
      else ins_memo.bind_null(7);
      ins_memo.bind_int64(8, pinned ? 1 : 0);
      ins_memo.bind_int64(9, ts);
      ins_memo.bind_int64(10, ts);
      ins_memo.step_done();
    } else {
      Statement ins_memo(
          db_->get(),
          "INSERT INTO memos(id, document_id, basic_markdown, detail_markdown, "
          "basic_assets_json, detail_assets_json, pinned, created_at, updated_at) "
          "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?);");
      ins_memo.bind_text(1, memo_id);
      ins_memo.bind_text(2, doc_id);
      ins_memo.bind_text(3, basic_md);
      ins_memo.bind_text(4, detail_md);
      ins_memo.bind_text(5, basic_assets.dump());
      ins_memo.bind_text(6, detail_assets.dump());
      ins_memo.bind_int64(7, pinned ? 1 : 0);
      ins_memo.bind_int64(8, ts);
      ins_memo.bind_int64(9, ts);
      ins_memo.step_done();
    }
    sync_memo_tags_in_tx(memo_id, basic_md, detail_md);
    tx.commit();
  } catch (...) {
    std::string ignore_msg;
    (void)remove_document_files_checked(doc_id, ignore_msg);
    throw;
  }

  json tags = json::array();
  for (const auto& t : extract_memo_tags(basic_md, detail_md)) {
    tags.push_back(t);
  }
  return json{{"memo",
               json{{"id", memo_id},
                    {"documentId", doc_id},
                    {"basicMarkdown", basic_md},
                    {"detailMarkdown", detail_md},
                    {"basicAssets", basic_assets},
                    {"detailAssets", detail_assets},
                    {"sourceRef", has_memo_source_ref_column_ ? source_ref : json(nullptr)},
                    {"tags", tags},
                    {"pinned", pinned},
                    {"createdAt", ts},
                    {"updatedAt", ts}}}};
}

json Workspace::update_memo(const json& request) {
  require_writable();
  require_todo_memo_tables();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid memo id");

  const char* sel_sql =
      has_memo_source_ref_column_
          ? "SELECT id, document_id, basic_markdown, detail_markdown, "
            "basic_assets_json, detail_assets_json, pinned, created_at, "
            "updated_at, source_ref_json FROM memos WHERE id=?;"
          : "SELECT id, document_id, basic_markdown, detail_markdown, "
            "basic_assets_json, detail_assets_json, pinned, created_at, "
            "updated_at FROM memos WHERE id=?;";
  Statement existing(db_->get(), sel_sql);
  existing.bind_text(1, id);
  if (!existing.step_row()) {
    throw CoreError("memo_not_found", "Memo not found");
  }
  const std::string doc_id = existing.column_text(1);
  std::string basic_md = existing.column_text(2);
  std::string detail_md = existing.column_text(3);
  json basic_assets = parse_stored_assets(existing.column_text(4));
  json detail_assets = parse_stored_assets(existing.column_text(5));
  bool pinned = existing.column_int64(6) != 0;
  const int64_t created_at = existing.column_int64(7);
  json source_ref =
      (has_memo_source_ref_column_ && !existing.is_null(9))
          ? parse_stored_source_ref(existing.column_text(9))
          : json(nullptr);

  bool markdown_changed = false;
  if (auto next_basic = optional_string_field(request, "basicMarkdown")) {
    basic_md = validate_utf8_text(*next_basic, "basicMarkdown",
                                  kMaxMemoMarkdownBytes, true);
    markdown_changed = true;
  }
  if (auto next_detail = optional_string_field(request, "detailMarkdown")) {
    detail_md = validate_utf8_text(*next_detail, "detailMarkdown",
                                   kMaxMemoMarkdownBytes, true);
    markdown_changed = true;
  }
  if (request.contains("basicAssets") && !request["basicAssets"].is_null()) {
    basic_assets = normalize_memo_assets(request["basicAssets"], "basicAssets");
  }
  if (request.contains("detailAssets") && !request["detailAssets"].is_null()) {
    detail_assets =
        normalize_memo_assets(request["detailAssets"], "detailAssets");
  }
  if (request.contains("pinned") && !request["pinned"].is_null()) {
    pinned = optional_bool_field(request, "pinned", pinned);
  }
  if (optional_bool_field(request, "clearSourceRef", false)) {
    source_ref = nullptr;
  } else if (request.contains("sourceRef") && !request["sourceRef"].is_null()) {
    source_ref = normalize_source_ref(request["sourceRef"]);
  }

  const int64_t ts = now_ms();
  const std::string title = validate_title(derive_memo_title(basic_md, detail_md));
  const std::string combined_md = combine_memo_markdown(basic_md, detail_md);

  // Sync combined markdown & derived title into the backing single-page .meowo
  // document so Markdown export and full canvas editor stay consistent.
  if (markdown_changed) {
    const fs::path doc_file = document_path(doc_id);
    if (path_entry_exists(doc_file)) {
      Database doc = open_document_db(doc_file, false);
      Transaction dtx(doc);
      Statement upd_doc(doc.get(),
                        "UPDATE document SET title=?, updated_at=?;");
      upd_doc.bind_text(1, title);
      upd_doc.bind_int64(2, ts);
      upd_doc.step_done();

      Statement read_body(
          doc.get(),
          "SELECT id, body_json FROM pages WHERE page_index=0 LIMIT 1;");
      if (read_body.step_row()) {
        const std::string page_id = read_body.column_text(0);
        json body = json::object();
        if (!read_body.is_null(1)) {
          const json parsed = json::parse(read_body.column_text(1), nullptr, false);
          if (!parsed.is_discarded() && parsed.is_object()) body = parsed;
        }
        body["markdown"] = combined_md;
        if (!body.contains("fontSize")) body["fontSize"] = 16.0;
        if (!body.contains("lineHeight")) body["lineHeight"] = 1.55;
        if (!body.contains("color")) body["color"] = "#1F2328";
        if (!body.contains("align")) body["align"] = "left";
        if (!body.contains("opacity")) body["opacity"] = 1.0;
        Statement upd_page(doc.get(), "UPDATE pages SET body_json=? WHERE id=?;");
        upd_page.bind_text(1, body.dump());
        upd_page.bind_text(2, page_id);
        upd_page.step_done();
      }
      dtx.commit();
    }
  }

  Transaction tx(*db_);
  if (has_memo_source_ref_column_) {
    Statement upd_memo(
        db_->get(),
        "UPDATE memos SET basic_markdown=?, detail_markdown=?, basic_assets_json=?, "
        "detail_assets_json=?, source_ref_json=?, pinned=?, updated_at=? WHERE id=?;");
    upd_memo.bind_text(1, basic_md);
    upd_memo.bind_text(2, detail_md);
    upd_memo.bind_text(3, basic_assets.dump());
    upd_memo.bind_text(4, detail_assets.dump());
    if (!source_ref.is_null()) upd_memo.bind_text(5, source_ref.dump());
    else upd_memo.bind_null(5);
    upd_memo.bind_int64(6, pinned ? 1 : 0);
    upd_memo.bind_int64(7, ts);
    upd_memo.bind_text(8, id);
    upd_memo.step_done();
  } else {
    Statement upd_memo(
        db_->get(),
        "UPDATE memos SET basic_markdown=?, detail_markdown=?, basic_assets_json=?, "
        "detail_assets_json=?, pinned=?, updated_at=? WHERE id=?;");
    upd_memo.bind_text(1, basic_md);
    upd_memo.bind_text(2, detail_md);
    upd_memo.bind_text(3, basic_assets.dump());
    upd_memo.bind_text(4, detail_assets.dump());
    upd_memo.bind_int64(5, pinned ? 1 : 0);
    upd_memo.bind_int64(6, ts);
    upd_memo.bind_text(7, id);
    upd_memo.step_done();
  }
  sync_memo_tags_in_tx(id, basic_md, detail_md);

  if (markdown_changed) {
    Statement upd_cat(
        db_->get(),
        "UPDATE documents SET title=?, updated_at=?, search_text=? WHERE id=?;");
    upd_cat.bind_text(1, title);
    upd_cat.bind_int64(2, ts);
    upd_cat.bind_text(3, combined_md);
    upd_cat.bind_text(4, doc_id);
    upd_cat.step_done();
  }
  tx.commit();

  json tags = json::array();
  for (const auto& t : extract_memo_tags(basic_md, detail_md)) {
    tags.push_back(t);
  }
  return json{{"memo",
               json{{"id", id},
                    {"documentId", doc_id},
                    {"basicMarkdown", basic_md},
                    {"detailMarkdown", detail_md},
                    {"basicAssets", basic_assets},
                    {"detailAssets", detail_assets},
                    {"sourceRef", has_memo_source_ref_column_ ? source_ref : json(nullptr)},
                    {"tags", tags},
                    {"pinned", pinned},
                    {"createdAt", created_at},
                    {"updatedAt", ts}}}};
}

json Workspace::delete_memo(const json& request) {
  require_writable();
  require_todo_memo_tables();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid memo id");

  Statement existing(db_->get(),
                     "SELECT document_id FROM memos WHERE id=? LIMIT 1;");
  existing.bind_text(1, id);
  if (!existing.step_row()) {
    throw CoreError("memo_not_found", "Memo not found");
  }
  const std::string doc_id = existing.column_text(0);

  // Never drop DB catalog/memo row if removing the backing .meowo file fails.
  if (safe_id(doc_id)) {
    std::string remove_error;
    if (!remove_document_files_checked(doc_id, remove_error)) {
      throw CoreError("storage_failed",
                      "Unable to remove memo files: " + remove_error);
    }
  }

  Transaction tx(*db_);
  Statement del_memo(db_->get(), "DELETE FROM memos WHERE id=?;");
  del_memo.bind_text(1, id);
  del_memo.step_done();

  Statement del_doc(db_->get(), "DELETE FROM documents WHERE id=?;");
  del_doc.bind_text(1, doc_id);
  del_doc.step_done();
  tx.commit();

  return json{{"deleted", true}, {"id", id}, {"documentId", doc_id}};
}

json Workspace::promote_memo_to_note(const json& request) {
  require_writable();
  require_todo_memo_tables();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid memo id");

  Statement existing(
      db_->get(),
      "SELECT document_id, basic_markdown, detail_markdown FROM memos WHERE id=?;");
  existing.bind_text(1, id);
  if (!existing.step_row()) {
    throw CoreError("memo_not_found", "Memo not found");
  }
  const std::string doc_id = existing.column_text(0);
  const std::string basic_md = existing.column_text(1);
  const std::string detail_md = existing.column_text(2);
  const std::string folder =
      optional_string_field(request, "folderId").value_or("");
  if (!folder.empty() && !find_folder(folder)) {
    throw CoreError("folder_not_found", "Folder not found");
  }
  std::string title = optional_string_field(request, "title").value_or("");
  if (trim(title).empty()) {
    title = derive_memo_title(basic_md, detail_md);
  }
  title = validate_title(title);

  const fs::path doc_file = document_path(doc_id);
  if (!path_entry_exists(doc_file)) {
    throw CoreError("document_not_found", "Backing document not found");
  }
  const int64_t ts = now_ms();
  update_document_title(doc_file, title);

  Transaction tx(*db_);
  Statement del_memo(db_->get(), "DELETE FROM memos WHERE id=?;");
  del_memo.bind_text(1, id);
  del_memo.step_done();

  Statement upd_doc(
      db_->get(),
      "UPDATE documents SET title=?, folder_id=?, deleted_at=NULL, updated_at=? WHERE id=?;");
  upd_doc.bind_text(1, title);
  if (!folder.empty()) upd_doc.bind_text(2, folder);
  else upd_doc.bind_null(2);
  upd_doc.bind_int64(3, ts);
  upd_doc.bind_text(4, doc_id);
  upd_doc.step_done();
  tx.commit();

  return json{{"document",
               json{{"id", doc_id}, {"title", title}, {"kind", "paged"}}}};
}

namespace {

std::string bl_ascii_lower_trimmed(std::string s) {
  s = trim(std::move(s));
  for (char& ch : s) {
    if (ch >= 'A' && ch <= 'Z') ch = static_cast<char>(ch - 'A' + 'a');
  }
  return s;
}

bool bl_is_valid_region_anchor_suffix(std::string_view suffix) {
  if (suffix.empty()) return true;
  if (suffix.front() != '@') return false;
  suffix.remove_prefix(1);
  int vals[4] = {0, 0, 0, 0};
  size_t pos = 0;
  for (int part = 0; part < 4; ++part) {
    const size_t comma =
        (part < 3) ? suffix.find(',', pos) : std::string_view::npos;
    if (part < 3 && comma == std::string_view::npos) return false;
    std::string_view tok =
        (part < 3) ? suffix.substr(pos, comma - pos) : suffix.substr(pos);
    if (tok.empty() || tok.size() > 3) return false;
    int v = 0;
    for (char c : tok) {
      if (c < '0' || c > '9') return false;
      v = v * 10 + (c - '0');
    }
    if (v < 0 || v > 100) return false;
    vals[part] = v;
    if (part < 3) pos = comma + 1;
  }
  return vals[0] < vals[2] && vals[1] < vals[3];
}

std::string bl_strip_wikilink_page_anchor(std::string raw) {
  raw = trim(std::move(raw));
  const size_t hash = raw.rfind('#');
  if (hash != std::string::npos && hash > 0 && hash + 2 <= raw.size()) {
    const char p = raw[hash + 1];
    if (p == 'p' || p == 'P') {
      const std::string_view after_p(raw.data() + hash + 2,
                                     raw.size() - (hash + 2));
      const size_t at = after_p.find('@');
      const std::string_view digits =
          (at == std::string_view::npos) ? after_p : after_p.substr(0, at);
      const std::string_view region =
          (at == std::string_view::npos) ? std::string_view{}
                                         : after_p.substr(at);
      if (digits.size() >= 1 && digits.size() <= 6 && digits[0] != '0') {
        bool all_digits = true;
        for (char c : digits) {
          if (c < '0' || c > '9') {
            all_digits = false;
            break;
          }
        }
        if (all_digits && bl_is_valid_region_anchor_suffix(region)) {
          return trim(raw.substr(0, hash));
        }
      }
    }
  }
  return raw;
}

bool bl_text_mentions_wikilink(const std::string& text,
                               const std::string& target_norm) {
  if (target_norm.empty()) return false;
  size_t pos = 0;
  while (pos < text.size()) {
    const size_t open = text.find("[[", pos);
    if (open == std::string::npos) return false;
    const size_t close = text.find("]]", open + 2);
    if (close == std::string::npos) return false;
    const size_t next_open = text.find("[[", open + 2);
    if (next_open != std::string::npos && next_open < close) {
      pos = next_open;
      continue;
    }
    const size_t len = close - (open + 2);
    if (len > 0 && len <= 180) {
      std::string raw = text.substr(open + 2, len);
      if (raw.find('\n') == std::string::npos &&
          raw.find('\r') == std::string::npos &&
          raw.find('[') == std::string::npos &&
          raw.find(']') == std::string::npos) {
        const size_t bar = raw.find('|');
        if (bar != std::string::npos) raw.resize(bar);
        raw = trim(std::move(raw));
        if (bl_ascii_lower_trimmed(raw) == target_norm) return true;
        const std::string base = bl_strip_wikilink_page_anchor(raw);
        if (base != raw && bl_ascii_lower_trimmed(base) == target_norm) {
          return true;
        }
        pos = close + 2;
        continue;
      }
    }
    pos = open + 2;
  }
  return false;
}

}  // namespace

json Workspace::list_document_backlinks(const json& request) {
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id)) {
    throw CoreError("bad_request", "Invalid documentId");
  }
  const auto page_index = optional_int64_field(request, "pageIndex");
  if (page_index && (*page_index < 0 || *page_index > 1000000)) {
    throw CoreError("bad_request", "pageIndex out of range");
  }
  const int64_t limit = optional_int64_field(request, "limit").value_or(50);
  if (limit < 1 || limit > 200) {
    throw CoreError("bad_request", "limit must be between 1 and 200");
  }

  auto parse_json_col = [](const std::string& raw, json fallback) -> json {
    if (raw.empty()) return fallback;
    try {
      return json::parse(raw);
    } catch (...) {
      return fallback;
    }
  };
  auto parse_ref_col = [&](const std::string& raw) -> json {
    json parsed = parse_json_col(raw, nullptr);
    return parsed.is_object() ? parsed : json(nullptr);
  };

  struct DeferredReadTx {
    Database* db = nullptr;
    bool active = false;
    explicit DeferredReadTx(Database* d) : db(d) {
      if (db) {
        db->exec("BEGIN DEFERRED;");
        active = true;
      }
    }
    void commit() {
      if (active && db) {
        active = false;
        db->exec("COMMIT;");
      }
    }
    ~DeferredReadTx() {
      if (active && db) {
        try {
          db->exec("ROLLBACK;");
        } catch (...) {
        }
      }
    }
  };

  DeferredReadTx read_tx(db_.get());

  const std::string ref_where_base =
      "WHERE source_ref_json IS NOT NULL AND json_valid(source_ref_json)=1 "
      "AND json_type(source_ref_json)='object' "
      "AND json_type(source_ref_json, '$.documentId')='text' "
      "AND json_extract(source_ref_json, '$.documentId')=?";

  json memos = json::array();
  int64_t total_memos = 0;
  std::unordered_set<std::string> seen_memo_ids;
  if (has_todo_memo_tables_ && has_memo_source_ref_column_) {
    std::string where = ref_where_base;
    if (page_index) {
      where +=
          " AND json_type(source_ref_json, '$.pageIndex')='integer' "
          "AND json_extract(source_ref_json, '$.pageIndex')=?";
    }
    {
      const std::string sql = "SELECT COUNT(*) FROM memos " + where + ";";
      Statement cnt(db_->get(), sql.c_str());
      int b = 1;
      cnt.bind_text(b++, doc_id);
      if (page_index) cnt.bind_int64(b++, *page_index);
      if (cnt.step_row()) total_memos = cnt.column_int64(0);
    }
    const std::string sql =
        "SELECT id, document_id, basic_markdown, detail_markdown, "
        "basic_assets_json, detail_assets_json, pinned, created_at, "
        "updated_at, source_ref_json FROM memos " +
        where + " ORDER BY pinned DESC, updated_at DESC LIMIT ?;";
    Statement stmt(db_->get(), sql.c_str());
    int b = 1;
    stmt.bind_text(b++, doc_id);
    if (page_index) stmt.bind_int64(b++, *page_index);
    stmt.bind_int64(b++, limit);
    while (stmt.step_row()) {
      const std::string memo_id = stmt.column_text(0);
      seen_memo_ids.insert(memo_id);
      json ref =
          stmt.is_null(9) ? json(nullptr) : parse_ref_col(stmt.column_text(9));
      json tags = json::array();
      if (has_memo_tags_table_) {
        Statement tag_stmt(
            db_->get(),
            "SELECT tag FROM memo_tags WHERE memo_id=? ORDER BY tag ASC;");
        tag_stmt.bind_text(1, memo_id);
        while (tag_stmt.step_row()) {
          tags.push_back(tag_stmt.column_text(0));
        }
      }
      json basic_assets = parse_json_col(stmt.column_text(4), json::array());
      if (!basic_assets.is_array()) basic_assets = json::array();
      json detail_assets = parse_json_col(stmt.column_text(5), json::array());
      if (!detail_assets.is_array()) detail_assets = json::array();
      memos.push_back(json{
          {"id", memo_id},
          {"documentId", stmt.column_text(1)},
          {"basicMarkdown", stmt.column_text(2)},
          {"detailMarkdown", stmt.column_text(3)},
          {"basicAssets", std::move(basic_assets)},
          {"detailAssets", std::move(detail_assets)},
          {"pinned", stmt.column_int64(6) != 0},
          {"createdAt", stmt.column_int64(7)},
          {"updatedAt", stmt.column_int64(8)},
          {"sourceRef", std::move(ref)},
          {"tags", std::move(tags)},
      });
    }
  }

  json mentioning_documents = json::array();
  int64_t total_mentions = 0;
  if (!page_index) {
    std::string self_title_norm;
    {
      Statement tstmt(db_->get(), "SELECT title FROM documents WHERE id=?;");
      tstmt.bind_text(1, doc_id);
      if (tstmt.step_row()) {
        self_title_norm = bl_ascii_lower_trimmed(tstmt.column_text(0));
      }
    }
    if (!self_title_norm.empty()) {
      auto mentions_self = [&](const std::string& text) -> bool {
        return bl_text_mentions_wikilink(text, self_title_norm);
      };
      const char* doc_sql =
          has_todo_memo_tables_
              ? "SELECT id, title, kind, updated_at, "
                "substr(search_text, 1, 262144), "
                "CASE WHEN length(search_text) > 262144 "
                "THEN substr(search_text, -524288) ELSE NULL END "
                "FROM documents "
                "WHERE id != ? AND deleted_at IS NULL "
                "AND instr(search_text, '[[') > 0 "
                "AND id NOT IN (SELECT document_id FROM memos) "
                "ORDER BY updated_at DESC LIMIT 500;"
              : "SELECT id, title, kind, updated_at, "
                "substr(search_text, 1, 262144), "
                "CASE WHEN length(search_text) > 262144 "
                "THEN substr(search_text, -524288) ELSE NULL END "
                "FROM documents "
                "WHERE id != ? AND deleted_at IS NULL "
                "AND instr(search_text, '[[') > 0 "
                "ORDER BY updated_at DESC LIMIT 500;";
      Statement dstmt(db_->get(), doc_sql);
      dstmt.bind_text(1, doc_id);
      while (dstmt.step_row()) {
        const bool hit_head =
            !dstmt.is_null(4) && mentions_self(dstmt.column_text(4));
        const bool hit_tail =
            !hit_head && !dstmt.is_null(5) && mentions_self(dstmt.column_text(5));
        if (!hit_head && !hit_tail) continue;
        total_mentions++;
        if (static_cast<int64_t>(mentioning_documents.size()) < limit) {
          mentioning_documents.push_back(json{
              {"id", dstmt.column_text(0)},
              {"title", truncate_utf8(sanitize_utf8(dstmt.column_text(1)), 120)},
              {"kind", dstmt.column_text(2)},
              {"updatedAt", dstmt.column_int64(3)},
          });
        }
      }

      if (has_todo_memo_tables_) {
        const std::string msql =
            std::string(
                "SELECT id, document_id, basic_markdown, detail_markdown, "
                "basic_assets_json, detail_assets_json, pinned, created_at, "
                "updated_at") +
            (has_memo_source_ref_column_ ? ", source_ref_json" : ", NULL") +
            " FROM memos WHERE document_id != ? "
            "AND (instr(basic_markdown, '[[') > 0 "
            "OR instr(detail_markdown, '[[') > 0) "
            "ORDER BY pinned DESC, updated_at DESC LIMIT 500;";
        Statement mstmt(db_->get(), msql.c_str());
        mstmt.bind_text(1, doc_id);
        while (mstmt.step_row()) {
          const std::string memo_id = mstmt.column_text(0);
          if (seen_memo_ids.find(memo_id) != seen_memo_ids.end()) continue;
          json ref = mstmt.is_null(9)
                         ? json(nullptr)
                         : parse_ref_col(mstmt.column_text(9));
          if (ref.is_object() && ref.contains("documentId") &&
              ref["documentId"].is_string() &&
              ref["documentId"].get<std::string>() == doc_id) {
            continue;
          }
          const std::string basic = mstmt.column_text(2);
          const std::string detail = mstmt.column_text(3);
          if (!mentions_self(basic) && !mentions_self(detail)) continue;
          seen_memo_ids.insert(memo_id);
          total_memos++;
          if (static_cast<int64_t>(memos.size()) < limit) {
            json tags = json::array();
            if (has_memo_tags_table_) {
              Statement tag_stmt(
                  db_->get(),
                  "SELECT tag FROM memo_tags WHERE memo_id=? ORDER BY tag ASC;");
              tag_stmt.bind_text(1, memo_id);
              while (tag_stmt.step_row()) {
                tags.push_back(tag_stmt.column_text(0));
              }
            }
            json basic_assets =
                parse_json_col(mstmt.column_text(4), json::array());
            if (!basic_assets.is_array()) basic_assets = json::array();
            json detail_assets =
                parse_json_col(mstmt.column_text(5), json::array());
            if (!detail_assets.is_array()) detail_assets = json::array();
            memos.push_back(json{
                {"id", memo_id},
                {"documentId", mstmt.column_text(1)},
                {"basicMarkdown", basic},
                {"detailMarkdown", detail},
                {"basicAssets", std::move(basic_assets)},
                {"detailAssets", std::move(detail_assets)},
                {"pinned", mstmt.column_int64(6) != 0},
                {"createdAt", mstmt.column_int64(7)},
                {"updatedAt", mstmt.column_int64(8)},
                {"sourceRef", std::move(ref)},
                {"tags", std::move(tags)},
            });
          }
        }
      }
    }
  }

  json todos = json::array();
  int64_t total_todos = 0;
  if (has_todo_memo_tables_ && has_todo_source_ref_column_) {
    std::string where = ref_where_base;
    if (page_index) {
      where +=
          " AND json_type(source_ref_json, '$.pageIndex')='integer' "
          "AND json_extract(source_ref_json, '$.pageIndex')=?";
    }
    {
      const std::string sql = "SELECT COUNT(*) FROM todo_items " + where + ";";
      Statement cnt(db_->get(), sql.c_str());
      int b = 1;
      cnt.bind_text(b++, doc_id);
      if (page_index) cnt.bind_int64(b++, *page_index);
      if (cnt.step_row()) total_todos = cnt.column_int64(0);
    }
    const std::string sql =
        std::string(
            "SELECT id, list_id, title, completed, completed_at, important, "
            "my_day_date, due_date, note, steps_json, source_ref_json, "
            "sort_order, created_at, updated_at") +
        (has_recurrence_column_ ? ", recurrence_json" : ", NULL") +
        " FROM todo_items " + where +
        " ORDER BY completed ASC, sort_order ASC, updated_at DESC LIMIT ?;";
    Statement stmt(db_->get(), sql.c_str());
    int b = 1;
    stmt.bind_text(b++, doc_id);
    if (page_index) stmt.bind_int64(b++, *page_index);
    stmt.bind_int64(b++, limit);
    while (stmt.step_row()) {
      json ref = stmt.is_null(10) ? json(nullptr)
                                  : parse_ref_col(stmt.column_text(10));
      json steps = parse_json_col(stmt.column_text(9), json::array());
      if (!steps.is_array()) steps = json::array();
      json recurrence = stmt.is_null(14)
                            ? json(nullptr)
                            : parse_ref_col(stmt.column_text(14));
      todos.push_back(json{
          {"id", stmt.column_text(0)},
          {"listId", stmt.is_null(1) ? json(nullptr)
                                     : json(stmt.column_text(1))},
          {"title", stmt.column_text(2)},
          {"completed", stmt.column_int64(3) != 0},
          {"completedAt", stmt.is_null(4) ? json(nullptr)
                                          : json(stmt.column_int64(4))},
          {"important", stmt.column_int64(5) != 0},
          {"myDayDate", stmt.is_null(6) ? json(nullptr)
                                        : json(stmt.column_text(6))},
          {"dueDate", stmt.is_null(7) ? json(nullptr)
                                      : json(stmt.column_text(7))},
          {"note", stmt.column_text(8)},
          {"steps", std::move(steps)},
          {"sourceRef", std::move(ref)},
          {"sortOrder", stmt.column_int64(11)},
          {"createdAt", stmt.column_int64(12)},
          {"updatedAt", stmt.column_int64(13)},
          {"recurrence", std::move(recurrence)},
      });
    }
  }
  read_tx.commit();

  return json{
      {"memos", std::move(memos)},
      {"todos", std::move(todos)},
      {"mentioningDocuments", std::move(mentioning_documents)},
      {"counts",
       {{"memos", total_memos},
        {"todos", total_todos},
        {"mentions", total_mentions}}},
  };
}

}  // namespace meowo
