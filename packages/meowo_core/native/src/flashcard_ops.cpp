#include "workspace.h"

#include "apkg_io.h"
#include "common/error.h"
#include "common/util.h"
#include "fsrs.h"

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <ctime>
#include <filesystem>
#include <string>
#include <system_error>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace fs = std::filesystem;

namespace meowo {

namespace {

constexpr size_t kMaxFlashcardFrontBytes = 32ull * 1024ull;
constexpr size_t kMaxFlashcardBackBytes = 64ull * 1024ull;
constexpr size_t kMaxFlashcardDeckBytes = 64;
constexpr size_t kMaxSourceRefTitleBytes = 256;
constexpr size_t kMaxSourceRefLabelBytes = 64;
constexpr size_t kMaxSourceRefExcerptBytes = 512;
constexpr int64_t kMsPerMinute = 60LL * 1000LL;
constexpr int64_t kMsPerDay = 86400LL * 1000LL;
constexpr int64_t kMaxValidTimestampMs = 4102444800000LL;  // 2100-01-01T00:00:00Z

std::string validate_fc_utf8(const std::string& value, const char* label,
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

json normalize_fc_source_ref(const json& raw) {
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
    out["documentTitle"] = trim(validate_fc_utf8(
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
    out["pageLabel"] = trim(validate_fc_utf8(
        *page_label, "sourceRef.pageLabel", kMaxSourceRefLabelBytes, false));
  }
  if (auto excerpt = optional_string_field(raw, "excerpt");
      excerpt && !trim(*excerpt).empty()) {
    out["excerpt"] = trim(validate_fc_utf8(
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

std::string ascii_lower_trimmed(std::string s) {
  s = trim(std::move(s));
  for (char& ch : s) {
    if (ch >= 'A' && ch <= 'Z') ch = static_cast<char>(ch - 'A' + 'a');
  }
  return s;
}

// Validates optional `@l,t,r,b` integer percentage suffix (0..100, l<r, t<b).
bool is_valid_region_anchor_suffix(std::string_view suffix) {
  if (suffix.empty()) return true;
  if (suffix.front() != '@') return false;
  suffix.remove_prefix(1);
  int vals[4] = {0, 0, 0, 0};
  size_t pos = 0;
  for (int part = 0; part < 4; ++part) {
    const size_t comma = (part < 3) ? suffix.find(',', pos) : std::string_view::npos;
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

// Strips a valid trailing page anchor `#p<digits>` or `#p<digits>@l,t,r,b`
// while leaving literal `#` inside document titles like "C# Basics" untouched.
std::string strip_wikilink_page_anchor(std::string raw) {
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
        if (all_digits && is_valid_region_anchor_suffix(region)) {
          return trim(raw.substr(0, hash));
        }
      }
    }
  }
  return raw;
}

std::vector<std::string> extract_wikilink_titles_shared(
    const std::string& text, size_t max_titles = 64) {
  std::vector<std::string> out;
  std::unordered_set<std::string> seen;
  size_t pos = 0;
  while (pos < text.size() && out.size() < max_titles) {
    const size_t open = text.find("[[", pos);
    if (open == std::string::npos) break;
    const size_t close = text.find("]]", open + 2);
    if (close == std::string::npos) break;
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
        if (!raw.empty()) {
          const std::string base = strip_wikilink_page_anchor(raw);
          if (base != raw && seen.insert(ascii_lower_trimmed(raw)).second) {
            out.push_back(raw);
          }
          if (!base.empty() && out.size() < max_titles &&
              seen.insert(ascii_lower_trimmed(base)).second) {
            out.push_back(base);
          }
        }
        pos = close + 2;
        continue;
      }
    }
    pos = open + 2;
  }
  return out;
}

// Fast targeted scan checking whether |text| contains [[target]],
// [[target#pN]], or [[target#pN|...]] without capping out after 64 links.
bool text_mentions_wikilink(const std::string& text,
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
        if (ascii_lower_trimmed(raw) == target_norm) {
          return true;
        }
        const std::string base = strip_wikilink_page_anchor(raw);
        if (base != raw && ascii_lower_trimmed(base) == target_norm) {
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

int64_t validate_now_ms(const json& request) {
  const int64_t value = optional_int64_field(request, "nowMs").value_or(now_ms());
  if (value < 0 || value > kMaxValidTimestampMs) {
    throw CoreError("bad_request", "nowMs is out of valid range");
  }
  return value;
}

int64_t floor_div(int64_t a, int64_t b) {
  int64_t q = a / b;
  int64_t r = a % b;
  if (r != 0 && ((r < 0) != (b < 0))) --q;
  return q;
}

std::string utc_day_iso_from_days(int64_t z_days) {
  // Howard Hinnant's civil_from_days algorithm (total, overflow-safe, locale-free).
  const int64_t z = z_days + 719468;
  const int64_t era = (z >= 0 ? z : z - 146096) / 146097;
  const unsigned doe = static_cast<unsigned>(z - era * 146097);
  const unsigned yoe =
      (doe - doe / 1460 + doe / 36524 - doe / 146096) / 365;
  const int64_t y = static_cast<int64_t>(yoe) + era * 400;
  const unsigned doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
  const unsigned mp = (5 * doy + 2) / 153;
  const unsigned d = doy - (153 * mp + 2) / 5 + 1;
  const unsigned m = mp < 10 ? mp + 3 : mp - 9;
  const int64_t year = y + (m <= 2 ? 1 : 0);
  char buf[48];
  std::snprintf(buf, sizeof(buf), "%04lld-%02u-%02u",
                static_cast<long long>(year), m, d);
  return std::string(buf);
}

std::string utc_day_iso_from_ms(int64_t ms) {
  return utc_day_iso_from_days(floor_div(ms, kMsPerDay));
}

std::string flashcard_select_columns(bool has_fsrs_cols) {
  if (has_fsrs_cols) {
    return "id, front_markdown, back_markdown, deck, source_ref_json, "
           "ease, interval_days, repetitions, due_at, last_reviewed_at, "
           "created_at, updated_at, fsrs_stability, fsrs_difficulty, fsrs_state";
  }
  return "id, front_markdown, back_markdown, deck, source_ref_json, "
         "ease, interval_days, repetitions, due_at, last_reviewed_at, "
         "created_at, updated_at";
}

json flashcard_from_row(Statement& stmt, bool has_fsrs_cols = false) {
  json source_ref = nullptr;
  if (!stmt.is_null(4)) {
    const std::string raw = stmt.column_text(4);
    if (!raw.empty()) {
      auto parsed = json::parse(raw, nullptr, false);
      if (parsed.is_object()) source_ref = std::move(parsed);
    }
  }
  const double stability = has_fsrs_cols ? stmt.column_double(12) : 0.0;
  const double difficulty = has_fsrs_cols ? stmt.column_double(13) : 0.0;
  const int64_t fsrs_state = has_fsrs_cols ? stmt.column_int64(14) : 0;
  return json{
      {"id", stmt.column_text(0)},
      {"frontMarkdown", stmt.column_text(1)},
      {"backMarkdown", stmt.column_text(2)},
      {"deck", stmt.column_text(3)},
      {"sourceRef", std::move(source_ref)},
      {"ease", stmt.column_double(5)},
      {"intervalDays", stmt.column_int64(6)},
      {"repetitions", stmt.column_int64(7)},
      {"dueAt", stmt.column_int64(8)},
      {"lastReviewedAt",
       stmt.is_null(9) ? json(nullptr) : json(stmt.column_int64(9))},
      {"createdAt", stmt.column_int64(10)},
      {"updatedAt", stmt.column_int64(11)},
      {"stability", std::isfinite(stability) ? stability : 0.0},
      {"difficulty", std::isfinite(difficulty) ? difficulty : 0.0},
      {"fsrsState", fsrs_state},
  };
}

void validate_apkg_export_target(const fs::path& target_path, bool overwrite) {
  const fs::path parent = target_path.parent_path().empty()
                              ? fs::path(".")
                              : target_path.parent_path();
  if (!is_directory_path(parent)) {
    throw CoreError("target_directory_missing",
                    "Target directory does not exist");
  }
  std::error_code ec;
  const auto status = fs::symlink_status(target_path, ec);
  if (ec == std::errc::no_such_file_or_directory ||
      ec == std::errc::not_a_directory || ec == std::errc::filename_too_long) {
    return;
  }
  if (ec) {
    throw CoreError("target_directory_missing",
                    "Unable to inspect target path: " + ec.message());
  }
  if (!fs::exists(status)) return;
  if (!overwrite) {
    throw CoreError("target_exists", "Target file already exists");
  }
  if (!fs::is_regular_file(status)) {
    throw CoreError("target_exists",
                    "Target exists and is not a regular file");
  }
}

}  // namespace

json Workspace::list_flashcards(const json& request) {
  if (!has_flashcards_table_) {
    return json{
        {"flashcards", json::array()},
        {"dueCount", 0},
        {"totalCount", 0},
        {"decks", json::array()},
    };
  }
  const auto raw_deck = optional_string_field(request, "deck");
  std::optional<std::string> deck;
  if (raw_deck) {
    const std::string cleaned =
        trim(validate_fc_utf8(*raw_deck, "deck", kMaxFlashcardDeckBytes, true));
    if (!cleaned.empty()) deck = cleaned;
  }
  const bool due_only = optional_bool_field(request, "dueOnly", false);
  const int64_t now = validate_now_ms(request);
  const int64_t raw_limit =
      optional_int64_field(request, "limit").value_or(200);
  const int64_t limit = std::clamp<int64_t>(raw_limit, 1, 5000);

  std::string where;
  std::vector<std::string> text_binds;
  bool bind_due = false;
  if (deck) {
    where += " WHERE deck=?";
    text_binds.push_back(*deck);
  }
  if (due_only) {
    where += where.empty() ? " WHERE due_at<=?" : " AND due_at<=?";
    bind_due = true;
  }

  const std::string sql =
      "SELECT " + flashcard_select_columns(has_fsrs_columns_) +
      " FROM flashcards" +
      where + " ORDER BY due_at ASC, created_at ASC LIMIT ?;";
  Statement stmt(db_->get(), sql.c_str());
  int idx = 1;
  for (const auto& t : text_binds) stmt.bind_text(idx++, t);
  if (bind_due) stmt.bind_int64(idx++, now);
  stmt.bind_int64(idx, limit);

  json cards = json::array();
  while (stmt.step_row()) {
    cards.push_back(flashcard_from_row(stmt, has_fsrs_columns_));
  }

  Statement due_stmt(db_->get(),
                     "SELECT COUNT(*) FROM flashcards WHERE due_at<=?;");
  due_stmt.bind_int64(1, now);
  due_stmt.step_row();
  const int64_t due_count = due_stmt.column_int64(0);

  Statement total_stmt(db_->get(), "SELECT COUNT(*) FROM flashcards;");
  total_stmt.step_row();
  const int64_t total_count = total_stmt.column_int64(0);

  Statement decks_stmt(
      db_->get(),
      "SELECT deck, COUNT(*) AS cnt, "
      "SUM(CASE WHEN due_at<=? THEN 1 ELSE 0 END) AS due_cnt "
      "FROM flashcards WHERE deck != '' GROUP BY deck ORDER BY cnt DESC, deck ASC;");
  decks_stmt.bind_int64(1, now);
  json decks = json::array();
  while (decks_stmt.step_row()) {
    decks.push_back(json{
        {"deck", decks_stmt.column_text(0)},
        {"total", decks_stmt.column_int64(1)},
        {"due", decks_stmt.column_int64(2)},
    });
  }

  return json{
      {"flashcards", std::move(cards)},
      {"dueCount", due_count},
      {"totalCount", total_count},
      {"decks", std::move(decks)},
  };
}

json Workspace::create_flashcard(const json& request) {
  require_writable();
  if (!has_flashcards_table_) {
    throw CoreError("workspace_format_unsupported",
                    "Flashcards require workspace schema v3");
  }
  const std::string front = trim(validate_fc_utf8(
      require_string_field(request, "frontMarkdown"), "frontMarkdown",
      kMaxFlashcardFrontBytes, false));
  const std::string back = trim(validate_fc_utf8(
      require_string_field(request, "backMarkdown"), "backMarkdown",
      kMaxFlashcardBackBytes, false));
  std::string deck;
  if (auto raw_deck = optional_string_field(request, "deck")) {
    deck = trim(validate_fc_utf8(*raw_deck, "deck", kMaxFlashcardDeckBytes,
                                 true));
  }
  std::optional<std::string> source_ref_str;
  json source_ref_json = nullptr;
  if (request.contains("sourceRef") && !request["sourceRef"].is_null()) {
    source_ref_json = normalize_fc_source_ref(request["sourceRef"]);
    source_ref_str = source_ref_json.dump();
  }

  const std::string id = new_id();
  const int64_t now = now_ms();

  Transaction tx(*db_);
  Statement stmt(
      db_->get(),
      "INSERT INTO flashcards(id, front_markdown, back_markdown, deck, "
      "source_ref_json, ease, interval_days, repetitions, due_at, "
      "last_reviewed_at, created_at, updated_at) "
      "VALUES(?, ?, ?, ?, ?, 2.5, 0, 0, ?, NULL, ?, ?);");
  stmt.bind_text(1, id);
  stmt.bind_text(2, front);
  stmt.bind_text(3, back);
  stmt.bind_text(4, deck);
  if (source_ref_str) {
    stmt.bind_text(5, *source_ref_str);
  } else {
    stmt.bind_null(5);
  }
  stmt.bind_int64(6, now);
  stmt.bind_int64(7, now);
  stmt.bind_int64(8, now);
  stmt.step_done();
  tx.commit();

  return json{
      {"flashcard",
       {{"id", id},
        {"frontMarkdown", front},
        {"backMarkdown", back},
        {"deck", deck},
        {"sourceRef", std::move(source_ref_json)},
        {"ease", 2.5},
        {"intervalDays", 0},
        {"repetitions", 0},
        {"dueAt", now},
        {"lastReviewedAt", nullptr},
        {"createdAt", now},
        {"updatedAt", now},
        {"stability", 0.0},
        {"difficulty", 0.0},
        {"fsrsState", 0}}},
  };
}

json Workspace::update_flashcard(const json& request) {
  require_writable();
  if (!has_flashcards_table_) {
    throw CoreError("workspace_format_unsupported",
                    "Flashcards require workspace schema v3");
  }
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid flashcard id");

  const int64_t now = now_ms();
  Transaction tx(*db_);
  Statement fetch(
      db_->get(),
      "SELECT id, front_markdown, back_markdown, deck FROM flashcards WHERE id=?;");
  fetch.bind_text(1, id);
  if (!fetch.step_row()) {
    throw CoreError("document_not_found", "Flashcard not found");
  }
  std::string front = fetch.column_text(1);
  std::string back = fetch.column_text(2);
  std::string deck = fetch.column_text(3);

  if (auto raw_front = optional_string_field(request, "frontMarkdown")) {
    front = trim(validate_fc_utf8(*raw_front, "frontMarkdown",
                                  kMaxFlashcardFrontBytes, false));
  }
  if (auto raw_back = optional_string_field(request, "backMarkdown")) {
    back = trim(validate_fc_utf8(*raw_back, "backMarkdown",
                                 kMaxFlashcardBackBytes, false));
  }
  if (auto raw_deck = optional_string_field(request, "deck")) {
    deck = trim(
        validate_fc_utf8(*raw_deck, "deck", kMaxFlashcardDeckBytes, true));
  }

  Statement upd(
      db_->get(),
      "UPDATE flashcards SET front_markdown=?, back_markdown=?, deck=?, "
      "updated_at=? WHERE id=?;");
  upd.bind_text(1, front);
  upd.bind_text(2, back);
  upd.bind_text(3, deck);
  upd.bind_int64(4, now);
  upd.bind_text(5, id);
  upd.step_done();

  const std::string reload_sql =
      "SELECT " + flashcard_select_columns(has_fsrs_columns_) +
      " FROM flashcards WHERE id=?;";
  Statement reload(db_->get(), reload_sql.c_str());
  reload.bind_text(1, id);
  if (!reload.step_row()) {
    throw CoreError("document_not_found", "Flashcard not found");
  }
  json card_json = flashcard_from_row(reload, has_fsrs_columns_);
  tx.commit();
  return json{{"flashcard", std::move(card_json)}};
}

json Workspace::delete_flashcard(const json& request) {
  require_writable();
  if (!has_flashcards_table_) {
    throw CoreError("workspace_format_unsupported",
                    "Flashcards require workspace schema v3");
  }
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid flashcard id");

  Transaction tx(*db_);
  Statement del(db_->get(), "DELETE FROM flashcards WHERE id=?;");
  del.bind_text(1, id);
  del.step_done();
  if (sqlite3_changes(db_->get()) == 0) {
    throw CoreError("document_not_found", "Flashcard not found");
  }
  tx.commit();
  return json{{"deleted", true}, {"id", id}};
}

json Workspace::review_flashcard(const json& request) {
  require_writable();
  if (!has_flashcards_table_) {
    throw CoreError("workspace_format_unsupported",
                    "Flashcards require workspace schema v3");
  }
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid flashcard id");
  const auto rating_opt = optional_int64_field(request, "rating");
  if (!rating_opt || *rating_opt < 1 || *rating_opt > 4) {
    throw CoreError("bad_request", "rating must be an integer 1..4");
  }
  const int rating = static_cast<int>(*rating_opt);
  const int64_t now = validate_now_ms(request);
  const std::string scheduler =
      optional_string_field(request, "scheduler").value_or("sm2");
  if (scheduler != "sm2" && scheduler != "fsrs") {
    throw CoreError("bad_request", "scheduler must be 'sm2' or 'fsrs'");
  }
  double desired_retention = 0.90;
  if (request.contains("desiredRetention") &&
      !request["desiredRetention"].is_null()) {
    if (!request["desiredRetention"].is_number()) {
      throw CoreError("bad_request", "desiredRetention must be a number");
    }
    const double raw_ret = request["desiredRetention"].get<double>();
    if (!std::isfinite(raw_ret) || raw_ret < 0.70 || raw_ret > 0.99) {
      throw CoreError("bad_request", "desiredRetention out of range");
    }
    desired_retention = std::clamp(raw_ret, 0.80, 0.95);
  }

  Transaction tx(*db_);
  const std::string fetch_sql =
      has_fsrs_columns_
          ? "SELECT ease, interval_days, repetitions, last_reviewed_at, "
            "fsrs_stability, fsrs_difficulty, fsrs_state FROM flashcards WHERE id=?;"
          : "SELECT ease, interval_days, repetitions, last_reviewed_at "
            "FROM flashcards WHERE id=?;";
  Statement fetch(db_->get(), fetch_sql.c_str());
  fetch.bind_text(1, id);
  if (!fetch.step_row()) {
    throw CoreError("document_not_found", "Flashcard not found");
  }
  double ease = fetch.column_double(0);
  int64_t interval_days = fetch.column_int64(1);
  int64_t reps = fetch.column_int64(2);
  const bool has_last_rev = !fetch.is_null(3);
  const int64_t last_rev_ms = has_last_rev ? fetch.column_int64(3) : now;
  double fsrs_s = has_fsrs_columns_ ? fetch.column_double(4) : 0.0;
  double fsrs_d = has_fsrs_columns_ ? fetch.column_double(5) : 0.0;
  int fsrs_state =
      has_fsrs_columns_ ? static_cast<int>(fetch.column_int64(6)) : 0;

  if (!std::isfinite(ease)) {
    ease = 2.5;
  } else {
    ease = std::clamp(ease, 1.3, 3.5);
  }
  interval_days = std::clamp<int64_t>(interval_days, 0, 3650);
  reps = std::clamp<int64_t>(reps, 0, 1000000);

  int64_t next_due = now;
  if (scheduler == "fsrs") {
    FsrsCardState cur;
    if (std::isfinite(fsrs_s) && std::isfinite(fsrs_d) &&
        fsrs_s > 0.0 && fsrs_d > 0.0 && fsrs_state > 0) {
      cur.stability = fsrs_s;
      cur.difficulty = fsrs_d;
      cur.state = fsrs_state;
      cur.interval_days = interval_days;
      cur.repetitions = reps;
    } else {
      cur = fsrs_bootstrap_from_sm2(ease, interval_days, reps);
    }
    const double elapsed_days =
        has_last_rev && now > last_rev_ms
            ? static_cast<double>(now - last_rev_ms) /
                  static_cast<double>(kMsPerDay)
            : 0.0;
    const FsrsStepResult step = fsrs_schedule_review(
        cur, rating, elapsed_days, desired_retention, now);
    fsrs_s = step.next.stability;
    fsrs_d = step.next.difficulty;
    fsrs_state = step.next.state;
    interval_days = step.next.interval_days;
    reps = step.next.repetitions;
    next_due = step.next_due_ms;
    // Keep legacy ease synchronized inversely with FSRS difficulty (1..10 -> 3.5..1.3).
    ease = std::clamp(3.5 - ((fsrs_d - 1.0) / 9.0) * 2.2, 1.3, 3.5);
  } else {
    // Classic SM-2 scheduling with 4 intuitive study ratings:
    // 1 = Again (lapse: review again in 10 min)
    // 2 = Hard  (gentle step / 1.2x interval, ease -0.15)
    // 3 = Good  (1d -> 6d -> interval * ease)
    // 4 = Easy  (4d -> 10d -> interval * ease * 1.3, ease +0.15)
    if (rating == 1) {
      reps = 0;
      interval_days = 0;
      ease = std::max(1.3, ease - 0.20);
      next_due = now + 10 * kMsPerMinute;
    } else if (rating == 2) {
      ease = std::max(1.3, ease - 0.15);
      if (reps == 0) {
        interval_days = 1;
      } else {
        interval_days = std::max<int64_t>(
            1, static_cast<int64_t>(std::llround(interval_days * 1.2)));
      }
      reps += 1;
    } else if (rating == 3) {
      if (reps == 0) {
        interval_days = 1;
      } else if (reps == 1) {
        interval_days = 6;
      } else {
        interval_days = std::max<int64_t>(
            interval_days + 1,
            static_cast<int64_t>(std::llround(interval_days * ease)));
      }
      reps += 1;
    } else {
      ease = std::min(3.5, ease + 0.15);
      if (reps == 0) {
        interval_days = 4;
      } else if (reps == 1) {
        interval_days = 10;
      } else {
        interval_days = std::max<int64_t>(
            interval_days + 2,
            static_cast<int64_t>(std::llround(interval_days * ease * 1.3)));
      }
      reps += 1;
    }
    interval_days = std::min<int64_t>(interval_days, 3650);
    if (rating > 1) {
      next_due = now + interval_days * kMsPerDay;
    }
    // Keep FSRS fields bootstrapped smoothly when SM-2 is used.
    const FsrsCardState synced = fsrs_bootstrap_from_sm2(ease, interval_days, reps);
    fsrs_s = synced.stability;
    fsrs_d = synced.difficulty;
    fsrs_state = synced.state;
  }

  const std::string day_iso = utc_day_iso_from_ms(now);
  if (has_fsrs_columns_) {
    Statement upd(
        db_->get(),
        "UPDATE flashcards SET ease=?, interval_days=?, repetitions=?, "
        "due_at=?, last_reviewed_at=?, updated_at=?, "
        "fsrs_stability=?, fsrs_difficulty=?, fsrs_state=? WHERE id=?;");
    upd.bind_double(1, ease);
    upd.bind_int64(2, interval_days);
    upd.bind_int64(3, reps);
    upd.bind_int64(4, next_due);
    upd.bind_int64(5, now);
    upd.bind_int64(6, now);
    upd.bind_double(7, fsrs_s);
    upd.bind_double(8, fsrs_d);
    upd.bind_int64(9, fsrs_state);
    upd.bind_text(10, id);
    upd.step_done();
  } else {
    Statement upd(
        db_->get(),
        "UPDATE flashcards SET ease=?, interval_days=?, repetitions=?, "
        "due_at=?, last_reviewed_at=?, updated_at=? WHERE id=?;");
    upd.bind_double(1, ease);
    upd.bind_int64(2, interval_days);
    upd.bind_int64(3, reps);
    upd.bind_int64(4, next_due);
    upd.bind_int64(5, now);
    upd.bind_int64(6, now);
    upd.bind_text(7, id);
    upd.step_done();
  }

  if (has_study_activity_table_) {
    Statement act(
        db_->get(),
        "INSERT INTO study_activity(day_iso, reviews, notes_edited, memos_created) "
        "VALUES(?, 1, 0, 0) "
        "ON CONFLICT(day_iso) DO UPDATE SET reviews = reviews + 1;");
    act.bind_text(1, day_iso);
    act.step_done();
  }

  const std::string reload_sql =
      "SELECT " + flashcard_select_columns(has_fsrs_columns_) +
      " FROM flashcards WHERE id=?;";
  Statement reload(db_->get(), reload_sql.c_str());
  reload.bind_text(1, id);
  if (!reload.step_row()) {
    throw CoreError("document_not_found", "Flashcard not found");
  }
  json card_json = flashcard_from_row(reload, has_fsrs_columns_);

  Statement due_stmt(db_->get(),
                     "SELECT COUNT(*) FROM flashcards WHERE due_at<=?;");
  due_stmt.bind_int64(1, now);
  due_stmt.step_row();
  const int64_t due_count = due_stmt.column_int64(0);
  tx.commit();

  return json{
      {"flashcard", std::move(card_json)},
      {"dueCount", due_count},
  };
}

json Workspace::get_study_heatmap(const json& request) {
  const int64_t raw_days = optional_int64_field(request, "days").value_or(84);
  const int days = static_cast<int>(std::clamp<int64_t>(raw_days, 7, 365));
  const int64_t now = validate_now_ms(request);
  const int64_t today_day = floor_div(now, kMsPerDay);
  const int64_t start_day = today_day - static_cast<int64_t>(days - 1);
  const int64_t start_ms = start_day * kMsPerDay;

  std::unordered_map<std::string, int64_t> counts;
  int64_t total_reviews = 0;

  if (has_study_activity_table_) {
    Statement act(db_->get(),
                  "SELECT day_iso, reviews, notes_edited, memos_created "
                  "FROM study_activity;");
    while (act.step_row()) {
      const std::string iso = act.column_text(0);
      const int64_t rev = act.column_int64(1);
      const int64_t edits = act.column_int64(2);
      const int64_t memos = act.column_int64(3);
      total_reviews += rev;
      counts[iso] += rev + edits + memos;
    }
  }

  // Also include organic learning activity: memos created & documents updated.
  if (has_todo_memo_tables_) {
    Statement memo_stmt(db_->get(),
                        "SELECT created_at FROM memos WHERE created_at>=?;");
    memo_stmt.bind_int64(1, start_ms);
    while (memo_stmt.step_row()) {
      counts[utc_day_iso_from_ms(memo_stmt.column_int64(0))] += 1;
    }
  }
  {
    Statement doc_stmt(
        db_->get(),
        "SELECT updated_at FROM documents WHERE deleted_at IS NULL AND updated_at>=?;");
    doc_stmt.bind_int64(1, start_ms);
    while (doc_stmt.step_row()) {
      counts[utc_day_iso_from_ms(doc_stmt.column_int64(0))] += 1;
    }
  }

  json day_entries = json::array();
  std::vector<int64_t> ordered_counts;
  ordered_counts.reserve(days);
  for (int i = 0; i < days; ++i) {
    const std::string iso = utc_day_iso_from_days(start_day + i);
    const int64_t c = counts.count(iso) ? counts[iso] : 0;
    ordered_counts.push_back(c);
    day_entries.push_back(json{{"dayIso", iso}, {"count", c}});
  }

  // Streak: consecutive active days ending today (or yesterday if today not yet reviewed).
  int64_t streak = 0;
  int idx = static_cast<int>(ordered_counts.size()) - 1;
  if (idx >= 0 && ordered_counts[idx] == 0) {
    idx--;
  }
  while (idx >= 0 && ordered_counts[idx] > 0) {
    streak++;
    idx--;
  }

  int64_t due_cards = 0;
  int64_t total_cards = 0;
  json diagnostics = {
      {"totalCount", 0},
      {"masteredCount", 0},
      {"learningCount", 0},
      {"newOrLapsedCount", 0},
      {"forecast7Days", json::array({0, 0, 0, 0, 0, 0, 0})},
      {"avgRetrievability", nullptr},
  };
  if (has_flashcards_table_) {
    Statement d1(db_->get(),
                 "SELECT COUNT(*) FROM flashcards WHERE due_at<=?;");
    d1.bind_int64(1, now);
    d1.step_row();
    due_cards = d1.column_int64(0);
    Statement d2(db_->get(), "SELECT COUNT(*) FROM flashcards;");
    d2.step_row();
    total_cards = d2.column_int64(0);

    // O(1) SQLite-native deck diagnostics (zero Markdown serialization!).
    std::optional<std::string> diag_deck;
    if (auto raw_deck = optional_string_field(request, "deck")) {
      const std::string cleaned =
          trim(validate_fc_utf8(*raw_deck, "deck", kMaxFlashcardDeckBytes, true));
      if (!cleaned.empty()) diag_deck = cleaned;
    }
    const int64_t tz_offset_min = std::clamp<int64_t>(
        optional_int64_field(request, "tzOffsetMinutes").value_or(0), -840,
        840);
    const int64_t tz_offset_ms = tz_offset_min * kMsPerMinute;
    const int64_t local_today_start_ms =
        floor_div(now + tz_offset_ms, kMsPerDay) * kMsPerDay - tz_offset_ms;

    const std::string where_deck = diag_deck ? " WHERE deck=?" : "";
    const std::string agg_sql =
        "SELECT COUNT(*), "
        "COALESCE(SUM(CASE WHEN repetitions>=2 AND interval_days>=21 THEN 1 ELSE 0 END), 0), "
        "COALESCE(SUM(CASE WHEN repetitions>=1 AND NOT (repetitions>=2 AND interval_days>=21) THEN 1 ELSE 0 END), 0), "
        "COALESCE(SUM(CASE WHEN repetitions<=0 THEN 1 ELSE 0 END), 0), "
        "COALESCE(SUM(CASE WHEN due_at<=? THEN 1 ELSE 0 END), 0), "
        "COALESCE(SUM(CASE WHEN due_at>? AND due_at<? THEN 1 ELSE 0 END), 0), "
        "COALESCE(SUM(CASE WHEN due_at>=? AND due_at<? THEN 1 ELSE 0 END), 0), "
        "COALESCE(SUM(CASE WHEN due_at>=? AND due_at<? THEN 1 ELSE 0 END), 0), "
        "COALESCE(SUM(CASE WHEN due_at>=? AND due_at<? THEN 1 ELSE 0 END), 0), "
        "COALESCE(SUM(CASE WHEN due_at>=? AND due_at<? THEN 1 ELSE 0 END), 0), "
        "COALESCE(SUM(CASE WHEN due_at>=? AND due_at<? THEN 1 ELSE 0 END), 0) "
        "FROM flashcards" +
        where_deck + ";";
    Statement agg(db_->get(), agg_sql.c_str());
    const int64_t d1_start = local_today_start_ms + kMsPerDay;
    agg.bind_int64(1, d1_start - 1);
    agg.bind_int64(2, d1_start - 1);
    agg.bind_int64(3, local_today_start_ms + 2 * kMsPerDay);
    agg.bind_int64(4, local_today_start_ms + 2 * kMsPerDay);
    agg.bind_int64(5, local_today_start_ms + 3 * kMsPerDay);
    agg.bind_int64(6, local_today_start_ms + 3 * kMsPerDay);
    agg.bind_int64(7, local_today_start_ms + 4 * kMsPerDay);
    agg.bind_int64(8, local_today_start_ms + 4 * kMsPerDay);
    agg.bind_int64(9, local_today_start_ms + 5 * kMsPerDay);
    agg.bind_int64(10, local_today_start_ms + 5 * kMsPerDay);
    agg.bind_int64(11, local_today_start_ms + 6 * kMsPerDay);
    agg.bind_int64(12, local_today_start_ms + 6 * kMsPerDay);
    agg.bind_int64(13, local_today_start_ms + 7 * kMsPerDay);
    if (diag_deck) agg.bind_text(14, *diag_deck);

    if (agg.step_row()) {
      diagnostics["totalCount"] = agg.column_int64(0);
      diagnostics["masteredCount"] = agg.column_int64(1);
      diagnostics["learningCount"] = agg.column_int64(2);
      diagnostics["newOrLapsedCount"] = agg.column_int64(3);
      diagnostics["forecast7Days"] = json::array({
          agg.column_int64(4),
          agg.column_int64(5),
          agg.column_int64(6),
          agg.column_int64(7),
          agg.column_int64(8),
          agg.column_int64(9),
          agg.column_int64(10),
      });
    }

    // Lightweight average FSRS retrievability across reviewed cards (including
    // legacy SM-2 cards bootstrapped via interval_days).
    {
      const std::string ret_sql =
          has_fsrs_columns_
              ? "SELECT fsrs_stability, interval_days, last_reviewed_at "
                "FROM flashcards "
                "WHERE (fsrs_stability > 0.0 OR repetitions > 0) "
                "AND last_reviewed_at IS NOT NULL" +
                    std::string(diag_deck ? " AND deck=?" : "") + ";"
              : "SELECT 0.0, interval_days, last_reviewed_at "
                "FROM flashcards "
                "WHERE repetitions > 0 AND last_reviewed_at IS NOT NULL" +
                    std::string(diag_deck ? " AND deck=?" : "") + ";";
      Statement ret_stmt(db_->get(), ret_sql.c_str());
      if (diag_deck) ret_stmt.bind_text(1, *diag_deck);
      double sum_r = 0.0;
      int64_t count_r = 0;
      while (ret_stmt.step_row()) {
        const double raw_s = ret_stmt.column_double(0);
        const int64_t ivl = std::clamp<int64_t>(ret_stmt.column_int64(1), 0, 3650);
        const double eff_s = (std::isfinite(raw_s) && raw_s > 0.0)
                                 ? raw_s
                                 : std::max(0.5, static_cast<double>(ivl));
        const int64_t lr = ret_stmt.column_int64(2);
        const double elapsed =
            now > lr ? static_cast<double>(now - lr) /
                           static_cast<double>(kMsPerDay)
                     : 0.0;
        sum_r += fsrs_retrievability(elapsed, eff_s);
        ++count_r;
      }
      if (count_r > 0) {
        diagnostics["avgRetrievability"] = static_cast<int64_t>(
            std::llround((sum_r / static_cast<double>(count_r)) * 100.0));
      }
    }
  }

  return json{
      {"days", std::move(day_entries)},
      {"streakDays", streak},
      {"totalReviews", total_reviews},
      {"dueFlashcards", due_cards},
      {"totalFlashcards", total_cards},
      {"diagnostics", std::move(diagnostics)},
  };
}

json Workspace::import_apkg(const json& request) {
  require_writable();
  if (!has_flashcards_table_) {
    throw CoreError("workspace_format_unsupported",
                    "Flashcards require workspace schema v3");
  }
  for (auto it = request.begin(); it != request.end(); ++it) {
    if (it.key() != "op" && it.key() != "sourcePath" &&
        it.key() != "defaultDeck" && it.key() != "maxCards") {
      throw CoreError("bad_request", "Unknown import_apkg field: " + it.key());
    }
  }
  const std::string raw_source = require_string_field(request, "sourcePath");
  if (has_nul_byte(raw_source) || !is_valid_utf8(raw_source) ||
      trim(raw_source).empty()) {
    throw CoreError("bad_request", "Invalid sourcePath");
  }
  std::string default_deck;
  if (auto raw_deck = optional_string_field(request, "defaultDeck")) {
    default_deck = trim(
        validate_fc_utf8(*raw_deck, "defaultDeck", kMaxFlashcardDeckBytes, true));
  }
  const int64_t max_cards = std::clamp<int64_t>(
      optional_int64_field(request, "maxCards").value_or(5000), 1, 5000);

  const fs::path source_path(
      reinterpret_cast<const char8_t*>(raw_source.data()),
      reinterpret_cast<const char8_t*>(raw_source.data() + raw_source.size()));
  const ApkgImportBatch batch =
      read_apkg_file(source_path, import_dir(), default_deck, max_cards);

  const int64_t now = now_ms();
  int64_t imported = 0;
  std::unordered_set<std::string> deck_set;

  Transaction tx(*db_);
  Statement ins(
      db_->get(),
      "INSERT INTO flashcards(id, front_markdown, back_markdown, deck, "
      "source_ref_json, ease, interval_days, repetitions, due_at, "
      "last_reviewed_at, created_at, updated_at) "
      "VALUES(?, ?, ?, ?, NULL, 2.5, 0, 0, ?, NULL, ?, ?);");
  for (const auto& card : batch.cards) {
    ins.reset();
    ins.bind_text(1, new_id());
    ins.bind_text(2, card.front_markdown);
    ins.bind_text(3, card.back_markdown);
    ins.bind_text(4, card.deck);
    ins.bind_int64(5, now);
    ins.bind_int64(6, now);
    ins.bind_int64(7, now);
    ins.step_done();
    ++imported;
    if (!card.deck.empty()) deck_set.insert(card.deck);
  }
  tx.commit();

  json deck_names = json::array();
  for (const auto& d : deck_set) deck_names.push_back(d);
  return json{
      {"importedCount", imported},
      {"skippedCount", batch.skipped_count},
      {"deckNames", std::move(deck_names)},
  };
}

json Workspace::export_apkg(const json& request) {
  if (!has_flashcards_table_) {
    throw CoreError("workspace_format_unsupported",
                    "Flashcards require workspace schema v3");
  }
  for (auto it = request.begin(); it != request.end(); ++it) {
    if (it.key() != "op" && it.key() != "targetPath" &&
        it.key() != "deck" && it.key() != "overwrite") {
      throw CoreError("bad_request", "Unknown export_apkg field: " + it.key());
    }
  }
  const std::string raw_target = require_string_field(request, "targetPath");
  if (has_nul_byte(raw_target) || !is_valid_utf8(raw_target) ||
      trim(raw_target).empty()) {
    throw CoreError("bad_request", "Invalid targetPath");
  }
  const bool overwrite = optional_bool_field(request, "overwrite", false);
  std::optional<std::string> filter_deck;
  if (auto raw_deck = optional_string_field(request, "deck")) {
    const std::string cleaned =
        trim(validate_fc_utf8(*raw_deck, "deck", kMaxFlashcardDeckBytes, true));
    if (!cleaned.empty()) filter_deck = cleaned;
  }

  const fs::path target_path(
      reinterpret_cast<const char8_t*>(raw_target.data()),
      reinterpret_cast<const char8_t*>(raw_target.data() + raw_target.size()));
  validate_apkg_export_target(target_path, overwrite);

  std::vector<ApkgExportCard> cards;
  {
    const std::string sql =
        "SELECT id, front_markdown, back_markdown, deck, created_at "
        "FROM flashcards" +
        std::string(filter_deck ? " WHERE deck=?" : "") +
        " ORDER BY created_at ASC;";
    Statement stmt(db_->get(), sql.c_str());
    if (filter_deck) stmt.bind_text(1, *filter_deck);
    while (stmt.step_row()) {
      ApkgExportCard c;
      c.id = stmt.column_text(0);
      c.front_markdown = stmt.column_text(1);
      c.back_markdown = stmt.column_text(2);
      c.deck = stmt.column_text(3);
      c.created_at_ms = stmt.column_int64(4);
      cards.push_back(std::move(c));
    }
  }

  // Stage transient SQLite & ZIP next to |target_path| (NEVER inside workspace
  // root so read-only workspaces can export cleanly!).
  const fs::path parent_dir = target_path.parent_path().empty()
                                  ? fs::path(".")
                                  : target_path.parent_path();
  fs::path temp_zip = target_path;
  temp_zip.concat(".tmp-" + new_id());

  // write_apkg_file exclusively creates, writes, and fsyncs temp_zip, cleaning
  // up only its own file on failure. Arm workspace cleanup ONLY after success!
  const int64_t size = write_apkg_file(cards, temp_zip, parent_dir);
  TempPath cleaner(temp_zip);
  std::string pub_msg;
  const PublishStatus pub =
      publish_temp_file(temp_zip, target_path, overwrite, pub_msg);
  if (pub == PublishStatus::kExists) {
    throw CoreError("target_exists",
                    pub_msg.empty() ? "Target file already exists" : pub_msg);
  }
  if (pub != PublishStatus::kOk) {
    throw CoreError("storage_export_failed",
                    pub_msg.empty() ? "Failed to publish Anki .apkg file"
                                    : pub_msg);
  }
  cleaner.release();

  return json{
      {"path", raw_target},
      {"size", size},
      {"exportedCount", static_cast<int64_t>(cards.size())},
  };
}

json Workspace::list_document_backlinks(const json& request) {
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id)) {
    throw CoreError("bad_request", "Invalid documentId");
  }
  const auto page_index = optional_int64_field(request, "pageIndex");
  if (page_index && (*page_index < 0 || *page_index > 1000000)) {
    throw CoreError("bad_request", "pageIndex out of range");
  }
  int64_t limit = optional_int64_field(request, "limit").value_or(50);
  if (limit < 1 || limit > 200) {
    throw CoreError("bad_request", "limit must be between 1 and 200");
  }
  const int64_t now = validate_now_ms(request);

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

  json flashcards = json::array();
  int64_t total_flashcards = 0;
  int64_t due_flashcards = 0;
  if (has_flashcards_table_) {
    std::string where = ref_where_base;
    if (page_index) {
      where +=
          " AND json_type(source_ref_json, '$.pageIndex')='integer' "
          "AND json_extract(source_ref_json, '$.pageIndex')=?";
    }
    {
      const std::string sql =
          "SELECT COUNT(*), SUM(CASE WHEN due_at<=? THEN 1 ELSE 0 END) "
          "FROM flashcards " +
          where + ";";
      Statement cnt(db_->get(), sql.c_str());
      int b = 1;
      cnt.bind_int64(b++, now);
      cnt.bind_text(b++, doc_id);
      if (page_index) cnt.bind_int64(b++, *page_index);
      if (cnt.step_row()) {
        total_flashcards = cnt.column_int64(0);
        due_flashcards = cnt.is_null(1) ? 0 : cnt.column_int64(1);
      }
    }
    const std::string sql =
        "SELECT id, front_markdown, back_markdown, deck, source_ref_json, "
        "ease, interval_days, repetitions, due_at, last_reviewed_at, "
        "created_at, updated_at FROM flashcards " +
        where + " ORDER BY due_at ASC, updated_at DESC LIMIT ?;";
    Statement stmt(db_->get(), sql.c_str());
    int b = 1;
    stmt.bind_text(b++, doc_id);
    if (page_index) stmt.bind_int64(b++, *page_index);
    stmt.bind_int64(b++, limit);
    while (stmt.step_row()) {
      json ref = stmt.is_null(4) ? json(nullptr) : parse_ref_col(stmt.column_text(4));
      flashcards.push_back(json{
          {"id", stmt.column_text(0)},
          {"frontMarkdown", stmt.column_text(1)},
          {"backMarkdown", stmt.column_text(2)},
          {"deck", stmt.column_text(3)},
          {"sourceRef", std::move(ref)},
          {"ease", stmt.column_double(5)},
          {"intervalDays", stmt.column_int64(6)},
          {"repetitions", stmt.column_int64(7)},
          {"dueAt", stmt.column_int64(8)},
          {"lastReviewedAt", stmt.is_null(9)
                                 ? json(nullptr)
                                 : json(stmt.column_int64(9))},
          {"createdAt", stmt.column_int64(10)},
          {"updatedAt", stmt.column_int64(11)},
      });
    }
  }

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
      json ref = stmt.is_null(9) ? json(nullptr) : parse_ref_col(stmt.column_text(9));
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

  // Inbound [[Wiki-Link]] mentions from other documents & memos (document-level).
  json mentioning_documents = json::array();
  int64_t total_mentions = 0;
  if (!page_index) {
    std::string self_title_norm;
    {
      Statement tstmt(db_->get(), "SELECT title FROM documents WHERE id=?;");
      tstmt.bind_text(1, doc_id);
      if (tstmt.step_row()) {
        self_title_norm = ascii_lower_trimmed(tstmt.column_text(0));
      }
    }
    if (!self_title_norm.empty()) {
      auto mentions_self = [&](const std::string& text) -> bool {
        return text_mentions_wikilink(text, self_title_norm);
      };

      // Inspect both head (256 KiB) and tail (512 KiB) of search_text so
      // user-authored canvas text boxes appended after large PDF page text are
      // never truncated away while keeping per-row memory strictly bounded.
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
        // Exclude self-canvas memo (document_id != doc_id) AND any memo already
        // counted via source_ref_json $.documentId == doc_id so total_memos is
        // never double-counted even when sourceRef memos exceed |limit|.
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
          // Skip memos already counted in the sourceRef COUNT(*) pass.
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
      json ref = stmt.is_null(10) ? json(nullptr) : parse_ref_col(stmt.column_text(10));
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
      {"flashcards", std::move(flashcards)},
      {"memos", std::move(memos)},
      {"todos", std::move(todos)},
      {"mentioningDocuments", std::move(mentioning_documents)},
      {"counts",
       {{"flashcards", total_flashcards},
        {"dueFlashcards", due_flashcards},
        {"memos", total_memos},
        {"todos", total_todos},
        {"mentions", total_mentions}}},
  };
}

json Workspace::get_knowledge_graph(const json& request) {
  for (const auto& [key, _] : request.items()) {
    if (key != "op" && key != "maxNodes" && key != "maxEdges") {
      throw CoreError("bad_request", "Unexpected request field: " + key);
    }
  }
  const int64_t max_nodes =
      int64_field(request, "maxNodes", 160, 10, 240);
  const int64_t max_edges =
      int64_field(request, "maxEdges", 400, 10, 600);

  auto ascii_lower = [](std::string s) {
    return ascii_lower_trimmed(std::move(s));
  };
  auto extract_wikilink_titles = [](const std::string& text) {
    return extract_wikilink_titles_shared(text);
  };

  auto first_line_preview = [](const std::string& primary,
                               const std::string& fallback) {
    auto pick = [](const std::string& md) -> std::string {
      size_t start = 0;
      while (start < md.size()) {
        size_t end = md.find('\n', start);
        if (end == std::string::npos) end = md.size();
        std::string line = trim(md.substr(start, end - start));
        if (!line.empty()) {
          return truncate_utf8(sanitize_utf8(line), 48);
        }
        start = end + 1;
      }
      return {};
    };
    std::string res = pick(primary);
    if (!res.empty()) return res;
    res = pick(fallback);
    return res.empty() ? std::string("Memo") : res;
  };

  struct GraphNode {
    std::string id;
    std::string entity_id;
    std::string kind;
    std::string label;
    int64_t weight = 1;
    int64_t degree = 0;
  };
  struct GraphEdge {
    std::string source;
    std::string target;
    std::string kind;
  };

  std::vector<GraphNode> nodes;
  std::unordered_map<std::string, size_t> node_index;
  std::unordered_map<std::string, std::string> title_to_doc_node;
  std::vector<GraphEdge> edges;
  std::unordered_set<std::string> seen_edges;
  bool truncated = false;

  auto add_node = [&](const std::string& id, const std::string& entity_id,
                      const std::string& kind, const std::string& label,
                      int64_t weight = 1) -> bool {
    auto it = node_index.find(id);
    if (it != node_index.end()) {
      nodes[it->second].weight = std::max(nodes[it->second].weight, weight);
      return true;
    }
    if (static_cast<int64_t>(nodes.size()) >= max_nodes) {
      truncated = true;
      return false;
    }
    node_index[id] = nodes.size();
    nodes.push_back(GraphNode{id, entity_id, kind, label, weight, 0});
    return true;
  };

  auto add_edge = [&](const std::string& src, const std::string& dst,
                      const std::string& kind) {
    if (src.empty() || dst.empty() || src == dst) return;
    if (node_index.find(src) == node_index.end() ||
        node_index.find(dst) == node_index.end()) {
      return;
    }
    const std::string key = src + "\x1f" + dst + "\x1f" + kind;
    if (!seen_edges.insert(key).second) return;
    if (static_cast<int64_t>(edges.size()) >= max_edges) {
      truncated = true;
      return;
    }
    edges.push_back(GraphEdge{src, dst, kind});
    nodes[node_index[src]].degree++;
    nodes[node_index[dst]].degree++;
  };

  struct DeferredReadTx {
    Database* db;
    bool active = false;
    explicit DeferredReadTx(Database* d) : db(d) {
      db->exec("BEGIN DEFERRED;");
      active = true;
    }
    void commit() {
      if (active) {
        active = false;
        db->exec("COMMIT;");
      }
    }
    ~DeferredReadTx() {
      if (active) {
        sqlite3_exec(db->get(), "ROLLBACK;", nullptr, nullptr, nullptr);
      }
    }
  } read_tx(db_.get());

  // Fair per-category node budgets (with unused-slot rollover so large libraries
  // never starve memos, tags, or flashcard decks).
  const int64_t doc_budget = std::max<int64_t>(4, (max_nodes * 50) / 100);
  const int64_t memo_reserve =
      has_todo_memo_tables_ ? std::max<int64_t>(2, (max_nodes * 28) / 100) : 0;
  const int64_t tag_reserve =
      has_memo_tags_table_ ? std::max<int64_t>(1, (max_nodes * 12) / 100) : 0;
  const int64_t deck_reserve =
      has_flashcards_table_ ? std::max<int64_t>(1, (max_nodes * 10) / 100) : 0;
  const int64_t doc_cap = std::max(
      doc_budget, max_nodes - memo_reserve - tag_reserve - deck_reserve);

  // 1. Load non-trashed books & notes (bounded search_text scan per row -> tiny RAM).
  std::vector<std::pair<std::string, std::vector<std::string>>> doc_wikilinks;
  {
    const char* sql =
        has_todo_memo_tables_
            ? "SELECT id, title, kind, page_count, "
              "CASE WHEN instr(search_text, '[[') > 0 "
              "THEN substr(search_text, 1, 524288) ELSE NULL END "
              "FROM documents WHERE deleted_at IS NULL "
              "AND id NOT IN (SELECT document_id FROM memos) "
              "ORDER BY updated_at DESC LIMIT ?;"
            : "SELECT id, title, kind, page_count, "
              "CASE WHEN instr(search_text, '[[') > 0 "
              "THEN substr(search_text, 1, 524288) ELSE NULL END "
              "FROM documents WHERE deleted_at IS NULL "
              "ORDER BY updated_at DESC LIMIT ?;";
    Statement stmt(db_->get(), sql);
    stmt.bind_int64(1, doc_cap + 1);
    int64_t loaded_docs = 0;
    while (stmt.step_row()) {
      if (loaded_docs >= doc_cap) {
        truncated = true;
        break;
      }
      const std::string id = stmt.column_text(0);
      const std::string title =
          truncate_utf8(sanitize_utf8(stmt.column_text(1)), 120);
      const std::string kind = stmt.column_text(2);
      const int64_t pages = std::max<int64_t>(1, stmt.column_int64(3));
      const std::string nid = "doc:" + id;
      const std::string nkind = (kind == "book") ? "book" : "note";
      if (!add_node(nid, id, nkind,
                    title.empty() ? std::string("Untitled") : title, pages)) {
        break;
      }
      loaded_docs++;
      const std::string norm = ascii_lower(title);
      if (!norm.empty() &&
          title_to_doc_node.find(norm) == title_to_doc_node.end()) {
        title_to_doc_node[norm] = nid;
      }
      if (!stmt.is_null(4)) {
        auto links = extract_wikilink_titles(stmt.column_text(4));
        if (!links.empty()) {
          doc_wikilinks.emplace_back(nid, std::move(links));
        }
      }
    }
  }

  // Document -> Document [[Wiki-Link]] edges.
  for (const auto& [src_nid, links] : doc_wikilinks) {
    for (const auto& target_title : links) {
      const auto it = title_to_doc_node.find(ascii_lower(target_title));
      if (it != title_to_doc_node.end()) {
        add_edge(src_nid, it->second, "wikilink");
      }
    }
  }

  // 2. Load active memos + sourceRef + [[Wiki-Link]] edges + filtered #tag nodes/edges.
  if (has_todo_memo_tables_) {
    const int64_t remaining_after_docs =
        std::max<int64_t>(0, max_nodes - static_cast<int64_t>(nodes.size()));
    const int64_t memo_cap = std::max<int64_t>(
        0, std::min<int64_t>(80, remaining_after_docs - tag_reserve - deck_reserve));
    std::vector<std::string> loaded_memo_ids;
    if (memo_cap > 0) {
      const std::string sql =
          std::string("SELECT id, basic_markdown, detail_markdown") +
          (has_memo_source_ref_column_ ? ", source_ref_json" : ", NULL") +
          " FROM memos ORDER BY pinned DESC, updated_at DESC LIMIT ?;";
      Statement stmt(db_->get(), sql.c_str());
      stmt.bind_int64(1, memo_cap + 1);
      int64_t loaded_memos = 0;
      while (stmt.step_row()) {
        if (loaded_memos >= memo_cap) {
          truncated = true;
          break;
        }
        const std::string id = stmt.column_text(0);
        const std::string basic = stmt.column_text(1);
        const std::string detail = stmt.column_text(2);
        const std::string ref_raw =
            stmt.is_null(3) ? std::string() : stmt.column_text(3);
        const std::string nid = "memo:" + id;
        if (!add_node(nid, id, "memo", first_line_preview(basic, detail), 1)) {
          break;
        }
        loaded_memos++;
        loaded_memo_ids.push_back(id);

        if (!ref_raw.empty()) {
          try {
            const json ref = json::parse(ref_raw);
            if (ref.is_object() && ref.contains("documentId") &&
                ref["documentId"].is_string()) {
              add_edge(nid, "doc:" + ref["documentId"].get<std::string>(),
                       "sourceRef");
            }
          } catch (...) {
          }
        }
        if (basic.find("[[") != std::string::npos) {
          for (const auto& t : extract_wikilink_titles(basic)) {
            const auto it = title_to_doc_node.find(ascii_lower(t));
            if (it != title_to_doc_node.end()) {
              add_edge(nid, it->second, "wikilink");
            }
          }
        }
        if (detail.find("[[") != std::string::npos) {
          for (const auto& t : extract_wikilink_titles(detail)) {
            const auto it = title_to_doc_node.find(ascii_lower(t));
            if (it != title_to_doc_node.end()) {
              add_edge(nid, it->second, "wikilink");
            }
          }
        }
      }
    }

    if (has_memo_tags_table_ && !loaded_memo_ids.empty()) {
      std::string in_clause;
      in_clause.reserve(loaded_memo_ids.size() * 2);
      for (size_t i = 0; i < loaded_memo_ids.size(); ++i) {
        if (i > 0) in_clause.push_back(',');
        in_clause.push_back('?');
      }
      const std::string sql =
          "SELECT memo_id, tag FROM memo_tags WHERE memo_id IN (" + in_clause +
          ") ORDER BY tag ASC;";
      Statement tag_stmt(db_->get(), sql.c_str());
      for (size_t i = 0; i < loaded_memo_ids.size(); ++i) {
        tag_stmt.bind_text(static_cast<int>(i + 1), loaded_memo_ids[i]);
      }
      while (tag_stmt.step_row()) {
        const std::string memo_id = tag_stmt.column_text(0);
        const std::string tag =
            truncate_utf8(sanitize_utf8(tag_stmt.column_text(1)), 64);
        const std::string memo_nid = "memo:" + memo_id;
        if (node_index.find(memo_nid) == node_index.end() || tag.empty()) {
          continue;
        }
        const std::string tag_nid = "tag:" + tag;
        if (add_node(tag_nid, tag, "tag", "#" + tag, 1)) {
          add_edge(memo_nid, tag_nid, "tag");
        }
      }
    }
  }

  // 3. Load flashcard decks & connect cleanly to sourceRef documents and memos.
  if (has_flashcards_table_) {
    const int64_t deck_cap = std::min<int64_t>(
        40, std::max<int64_t>(0, max_nodes - static_cast<int64_t>(nodes.size())));
    if (deck_cap > 0) {
      Statement deck_stmt(
          db_->get(),
          "SELECT CASE WHEN TRIM(deck)='' THEN 'General' ELSE TRIM(deck) END AS d, "
          "COUNT(*) FROM flashcards GROUP BY d ORDER BY COUNT(*) DESC LIMIT ?;");
      deck_stmt.bind_int64(1, deck_cap + 1);
      int64_t loaded_decks = 0;
      while (deck_stmt.step_row()) {
        if (loaded_decks >= deck_cap) {
          truncated = true;
          break;
        }
        const std::string deck =
            truncate_utf8(sanitize_utf8(deck_stmt.column_text(0)), 64);
        const int64_t cnt = deck_stmt.column_int64(1);
        if (!add_node("deck:" + deck, deck, "deck", deck, cnt)) break;
        loaded_decks++;
      }

      Statement fc_doc_edges(
          db_->get(),
          "SELECT DISTINCT "
          "CASE WHEN TRIM(deck)='' THEN 'General' ELSE TRIM(deck) END AS d, "
          "json_extract(source_ref_json, '$.documentId') "
          "FROM flashcards "
          "WHERE source_ref_json IS NOT NULL AND json_valid(source_ref_json)=1 "
          "AND json_type(source_ref_json)='object' "
          "AND json_type(source_ref_json, '$.documentId')='text';");
      while (fc_doc_edges.step_row()) {
        const std::string deck =
            truncate_utf8(sanitize_utf8(fc_doc_edges.column_text(0)), 64);
        const std::string doc_id = fc_doc_edges.column_text(1);
        add_edge("deck:" + deck, "doc:" + doc_id, "flashcard");
      }

      Statement fc_memo_edges(
          db_->get(),
          "SELECT DISTINCT "
          "CASE WHEN TRIM(deck)='' THEN 'General' ELSE TRIM(deck) END AS d, "
          "json_extract(source_ref_json, '$.memoId') "
          "FROM flashcards "
          "WHERE source_ref_json IS NOT NULL AND json_valid(source_ref_json)=1 "
          "AND json_type(source_ref_json)='object' "
          "AND json_type(source_ref_json, '$.memoId')='text';");
      while (fc_memo_edges.step_row()) {
        const std::string deck =
            truncate_utf8(sanitize_utf8(fc_memo_edges.column_text(0)), 64);
        const std::string memo_id = fc_memo_edges.column_text(1);
        add_edge("deck:" + deck, "memo:" + memo_id, "flashcard");
      }
    }
  }

  read_tx.commit();

  json nodes_json = json::array();
  for (const auto& n : nodes) {
    nodes_json.push_back(json{
        {"id", n.id},
        {"entityId", n.entity_id},
        {"kind", n.kind},
        {"label", n.label},
        {"weight", n.weight},
        {"degree", n.degree},
    });
  }
  json edges_json = json::array();
  for (const auto& e : edges) {
    edges_json.push_back(json{
        {"source", e.source},
        {"target", e.target},
        {"kind", e.kind},
    });
  }

  return json{
      {"nodes", std::move(nodes_json)},
      {"edges", std::move(edges_json)},
      {"truncated", truncated},
  };
}

}  // namespace meowo
