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

bool is_leap_year(int year) {
  return (year % 4 == 0 && year % 100 != 0) || (year % 400 == 0);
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
  if (month == 2 && is_leap_year(year)) max_day = 29;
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

json todo_item_from_stmt(Statement& stmt) {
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
  };
}

json memo_from_stmt(Statement& stmt) {
  return json{
      {"id", stmt.column_text(0)},
      {"documentId", stmt.column_text(1)},
      {"basicMarkdown", stmt.column_text(2)},
      {"detailMarkdown", stmt.column_text(3)},
      {"basicAssets", parse_stored_assets(stmt.column_text(4))},
      {"detailAssets", parse_stored_assets(stmt.column_text(5))},
      {"pinned", stmt.column_int64(6) != 0},
      {"createdAt", stmt.column_int64(7)},
      {"updatedAt", stmt.column_int64(8)},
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
      "my_day_date, due_date, note, steps_json, sort_order, created_at, updated_at "
      "FROM todo_items WHERE 1=1";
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
    items.push_back(todo_item_from_stmt(stmt));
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
  const int64_t sort_order = int64_field(request, "sortOrder", 0, -1000000, 1000000);
  const std::string id = new_id();
  const int64_t ts = now_ms();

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
                    {"sortOrder", sort_order},
                    {"createdAt", ts},
                    {"updatedAt", ts}}}};
}

json Workspace::update_todo_item(const json& request) {
  require_writable();
  require_todo_memo_tables();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid todo item id");

  Statement existing(
      db_->get(),
      "SELECT id, list_id, title, completed, completed_at, important, "
      "my_day_date, due_date, note, steps_json, sort_order, created_at, updated_at "
      "FROM todo_items WHERE id=?;");
  existing.bind_text(1, id);
  if (!existing.step_row()) {
    throw CoreError("todo_not_found", "Todo item not found");
  }
  std::optional<std::string> list_id =
      existing.is_null(1) ? std::nullopt
                          : std::optional<std::string>(existing.column_text(1));
  std::string title = existing.column_text(2);
  bool completed = existing.column_int64(3) != 0;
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
  if (request.contains("sortOrder") && !request["sortOrder"].is_null()) {
    sort_order = int64_field(request, "sortOrder", sort_order, -1000000, 1000000);
  }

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

  return json{{"item",
               json{{"id", id},
                    {"listId", list_id ? json(*list_id) : json(nullptr)},
                    {"title", title},
                    {"completed", completed},
                    {"completedAt",
                     completed_at ? json(*completed_at) : json(nullptr)},
                    {"important", important},
                    {"myDayDate",
                     my_day_date ? json(*my_day_date) : json(nullptr)},
                    {"dueDate", due_date ? json(*due_date) : json(nullptr)},
                    {"note", note},
                    {"steps", steps},
                    {"sortOrder", sort_order},
                    {"createdAt", created_at},
                    {"updatedAt", ts}}}};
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
    return json{{"memos", json::array()}, {"total", 0}};
  }
  const std::string query =
      trim(optional_string_field(request, "query").value_or(""));
  const bool pinned_only = optional_bool_field(request, "pinnedOnly", false);
  const int64_t limit = int64_field(request, "limit", 500, 1, 2000);
  const int64_t offset = int64_field(request, "offset", 0, 0, 1000000);

  std::string where = " WHERE 1=1";
  if (pinned_only) where += " AND pinned=1";
  if (!query.empty()) {
    where += " AND (basic_markdown LIKE ? ESCAPE '\\' OR detail_markdown LIKE ? ESCAPE '\\' "
             "OR EXISTS (SELECT 1 FROM json_each(basic_assets_json) "
             "WHERE json_extract(value, '$.name') LIKE ? ESCAPE '\\') "
             "OR EXISTS (SELECT 1 FROM json_each(detail_assets_json) "
             "WHERE json_extract(value, '$.name') LIKE ? ESCAPE '\\'))";
  }

  int64_t total = 0;
  {
    const std::string count_sql = "SELECT COUNT(*) FROM memos" + where + ";";
    Statement cstmt(db_->get(), count_sql.c_str());
    if (!query.empty()) {
      const std::string pat = escape_like_pattern(query);
      cstmt.bind_text(1, pat);
      cstmt.bind_text(2, pat);
      cstmt.bind_text(3, pat);
      cstmt.bind_text(4, pat);
    }
    if (cstmt.step_row()) total = cstmt.column_int64(0);
  }

  // Fetch the newest `limit` memos (DESC) and reverse to ascending IM order so
  // memo #501+ never disappears behind the oldest 500 messages.
  const std::string sql =
      "SELECT id, document_id, basic_markdown, detail_markdown, "
      "basic_assets_json, detail_assets_json, pinned, created_at, updated_at "
      "FROM memos" +
      where + " ORDER BY created_at DESC, id DESC LIMIT ? OFFSET ?;";
  Statement stmt(db_->get(), sql.c_str());
  int idx = 1;
  if (!query.empty()) {
    const std::string pat = escape_like_pattern(query);
    stmt.bind_text(idx++, pat);
    stmt.bind_text(idx++, pat);
    stmt.bind_text(idx++, pat);
    stmt.bind_text(idx++, pat);
  }
  stmt.bind_int64(idx++, limit);
  stmt.bind_int64(idx++, offset);

  std::vector<json> collected;
  while (stmt.step_row()) {
    collected.push_back(memo_from_stmt(stmt));
  }
  std::reverse(collected.begin(), collected.end());
  json memos = json::array();
  for (auto& item : collected) {
    memos.push_back(std::move(item));
  }
  return json{{"memos", memos}, {"total", total}};
}

json Workspace::get_memo(const json& request) {
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid memo id");
  if (!has_todo_memo_tables_) {
    throw CoreError("memo_not_found", "Memo not found");
  }
  Statement stmt(
      db_->get(),
      "SELECT id, document_id, basic_markdown, detail_markdown, "
      "basic_assets_json, detail_assets_json, pinned, created_at, updated_at "
      "FROM memos WHERE id=?;");
  stmt.bind_text(1, id);
  if (!stmt.step_row()) {
    throw CoreError("memo_not_found", "Memo not found");
  }
  return json{{"memo", memo_from_stmt(stmt)}};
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
    tx.commit();
  } catch (...) {
    std::string ignore_msg;
    (void)remove_document_files_checked(doc_id, ignore_msg);
    throw;
  }

  return json{{"memo",
               json{{"id", memo_id},
                    {"documentId", doc_id},
                    {"basicMarkdown", basic_md},
                    {"detailMarkdown", detail_md},
                    {"basicAssets", basic_assets},
                    {"detailAssets", detail_assets},
                    {"pinned", pinned},
                    {"createdAt", ts},
                    {"updatedAt", ts}}}};
}

json Workspace::update_memo(const json& request) {
  require_writable();
  require_todo_memo_tables();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid memo id");

  Statement existing(
      db_->get(),
      "SELECT id, document_id, basic_markdown, detail_markdown, "
      "basic_assets_json, detail_assets_json, pinned, created_at, updated_at "
      "FROM memos WHERE id=?;");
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

  return json{{"memo",
               json{{"id", id},
                    {"documentId", doc_id},
                    {"basicMarkdown", basic_md},
                    {"detailMarkdown", detail_md},
                    {"basicAssets", basic_assets},
                    {"detailAssets", detail_assets},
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

}  // namespace meowo
