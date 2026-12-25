#include "workspace.h"

#include "common/error.h"
#include "common/sha256.h"
#include "common/sync_clock.h"
#include "document_store.h"
#include "memo_tags.h"

#include <algorithm>
#include <cctype>
#include <cstdio>
#include <limits>
#include <optional>
#include <string>
#include <unordered_set>
#include <vector>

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
                               size_t max_bytes, bool allow_empty) {
  if (!is_valid_utf8(value)) {
    throw CoreError("bad_request", std::string(label) + " must be valid UTF-8");
  }
  if (has_nul_byte(value)) {
    throw CoreError("bad_request", std::string(label) + " must not contain NUL");
  }
  if (!allow_empty && trim(value).empty()) {
    throw CoreError("bad_request", std::string(label) + " cannot be empty");
  }
  if (value.size() > max_bytes) {
    throw CoreError("bad_request", std::string(label) + " exceeds length limit");
  }
  return value;
}

std::string escape_like_pat(std::string_view q) {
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
  static constexpr int kDays[12] = {31, 28, 31, 30, 31, 30,
                                    31, 31, 30, 31, 30, 31};
  int max_d = kDays[month - 1];
  if (month == 2 && is_leap_year(year)) max_d = 29;
  return day >= 1 && day <= max_d;
}

std::string validate_iso_date(const std::string& raw, const char* label) {
  const std::string s = trim(raw);
  if (!is_valid_iso_date_str(s)) {
    throw CoreError("bad_request",
                    std::string(label) + " must be YYYY-MM-DD");
  }
  return s;
}

int64_t days_from_civil(int y, unsigned m, unsigned d) {
  y -= m <= 2;
  const int era = (y >= 0 ? y : y - 399) / 400;
  const unsigned yoe = static_cast<unsigned>(y - era * 400);
  const unsigned doy = (153 * (m + (m > 2 ? -3 : 9)) + 2) / 5 + d - 1;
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

std::optional<std::string> compute_next_recurrence_date(
    const std::string& base_iso, const json& recurrence) {
  if (!is_valid_iso_date_str(base_iso)) return std::nullopt;
  const int y = std::stoi(base_iso.substr(0, 4));
  const unsigned m = static_cast<unsigned>(std::stoi(base_iso.substr(5, 2)));
  const unsigned d = static_cast<unsigned>(std::stoi(base_iso.substr(8, 2)));
  const std::string freq = recurrence.value("freq", "daily");
  const int64_t interval = recurrence.value("interval", 1);

  if (freq == "monthly") {
    const int64_t total_m =
        static_cast<int64_t>(y) * 12 + static_cast<int64_t>(m - 1) + interval;
    const int64_t ny = total_m / 12;
    if (ny > 2999 || ny < 1970) return std::nullopt;
    const int nm = static_cast<int>(total_m % 12) + 1;
    static constexpr int kDays[12] = {31, 28, 31, 30, 31, 30,
                                      31, 31, 30, 31, 30, 31};
    int max_d = kDays[nm - 1];
    if (nm == 2 && is_leap_year(static_cast<int>(ny))) max_d = 29;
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
  return is_valid_iso_date_str(next) ? std::optional<std::string>(next)
                                     : std::nullopt;
}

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

std::optional<std::string> extract_source_doc_id(Database& db,
                                                 const json& source_ref) {
  if (!source_ref.is_object() || !source_ref.contains("documentId") ||
      !source_ref["documentId"].is_string()) {
    return std::nullopt;
  }
  const std::string did = source_ref["documentId"].get<std::string>();
  Statement chk(db, "SELECT 1 FROM documents WHERE id = ? LIMIT 1;");
  chk.bind_text_static(1, did);
  return chk.step_row() ? std::optional<std::string>(did) : std::nullopt;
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

json normalize_steps(const json& raw) {
  if (!raw.is_array()) {
    throw CoreError("bad_request", "steps must be an array");
  }
  if (raw.size() > kMaxTodoSteps) {
    throw CoreError("bad_request", "Too many todo steps");
  }
  json out = json::array();
  std::unordered_set<std::string> seen;
  for (const auto& s : raw) {
    if (!s.is_object()) {
      throw CoreError("bad_request", "Todo step must be an object");
    }
    std::string sid = optional_string_field(s, "id").value_or("");
    if (sid.empty() || !safe_id(sid) || !seen.insert(sid).second) {
      sid = new_uuidv7();
      seen.insert(sid);
    }
    const std::string title = trim(validate_utf8_text(
        require_string_field(s, "title", false), "Step title",
        kMaxTodoStepTitleBytes, false));
    const bool done = optional_bool_field(s, "completed", false);
    out.push_back(json{{"id", sid}, {"title", title}, {"completed", done}});
  }
  return out;
}

bool is_ascii_space(unsigned char c) {
  return c == ' ' || c == '\t' || c == '\r' || c == '\n';
}

bool is_tag_stop_ascii(unsigned char c) {
  if (is_ascii_space(c)) return true;
  switch (c) {
    case '#': case ',': case '.': case '!': case '?': case ':': case ';':
    case '(': case ')': case '[': case ']': case '{': case '}': case '<':
    case '>': case '"': case '\'': case '`': case '*': case '~': case '|':
    case '\\': case '=': case '+': case '$': case '%': case '^': case '&':
    case '@':
      return true;
    default:
      return false;
  }
}

bool is_hex_color_tag(const std::string& s) {
  const size_t len = s.size();
  if (len != 3 && len != 4 && len != 6 && len != 8) return false;
  bool has_digit = false;
  bool all_same = true;
  for (size_t i = 0; i < len; ++i) {
    const unsigned char c = static_cast<unsigned char>(s[i]);
    const bool digit = (c >= '0' && c <= '9');
    const bool hex_alpha = (c >= 'a' && c <= 'f');
    if (!digit && !hex_alpha) return false;
    if (digit) has_digit = true;
    if (i > 0 && s[i] != s[0]) all_same = false;
  }
  if (len == 6 || len == 8) return true;
  return has_digit || all_same;
}

std::string normalize_single_tag(const std::string& raw) {
  std::string out;
  out.reserve(raw.size());
  bool prev_slash = false;
  for (unsigned char c : raw) {
    if (c == '/') {
      if (out.empty() || prev_slash) continue;
      prev_slash = true;
      out.push_back('/');
      continue;
    }
    prev_slash = false;
    if (c >= 'A' && c <= 'Z') out.push_back(static_cast<char>(c - 'A' + 'a'));
    else out.push_back(static_cast<char>(c));
  }
  while (!out.empty() &&
         (out.back() == '/' || out.back() == '-' || out.back() == '_')) {
    out.pop_back();
  }
  if (out.empty() || out.size() > kMaxMemoTagBytes) return {};
  // Reject tags starting with Markdown/punctuation symbols (`#-`, `#_`, `#---`).
  if (out.front() == '-' || out.front() == '_') return {};
  // Require at least one letter or non-ASCII (e.g. CJK) byte so pure numeric
  // hashes like `#1`, `#42`, `#2026`, `#1/2` are never parsed as tags.
  bool has_letter_or_unicode = false;
  for (unsigned char c : out) {
    if ((c >= 'a' && c <= 'z') || c >= 0x80u) {
      has_letter_or_unicode = true;
      break;
    }
  }
  if (!has_letter_or_unicode) return {};
  if (is_hex_color_tag(out)) return {};
  return out;
}

std::vector<std::string> extract_memo_tags(const std::string& basic_md,
                                           const std::string& detail_md) {
  std::vector<std::string> out;
  std::unordered_set<std::string> seen;
  auto scan = [&](const std::string& text) {
    bool in_fenced = false;
    char fence_char = '\0';
    size_t fence_len = 0;
    bool in_display_math = false;
    bool in_inline_math = false;
    const size_t n = text.size();

    auto skip_to_eol = [&](size_t pos) {
      while (pos < n && text[pos] != '\n') ++pos;
      return pos;
    };

    for (size_t i = 0; i < n && out.size() < kMaxMemoTagsPerMemo;) {
      const bool at_line_start = (i == 0 || text[i - 1] == '\n');
      if (at_line_start) {
        in_inline_math = false;
        // Count leading spaces/tabs on this line.
        size_t ls = i;
        size_t spaces = 0;
        bool starts_with_tab = false;
        while (ls < n && (text[ls] == ' ' || text[ls] == '\t')) {
          if (text[ls] == '\t') {
            starts_with_tab = true;
            break;
          }
          ++spaces;
          ++ls;
        }

        // Check fenced code block open/close (0..3 leading spaces, ``` or ~~~).
        if (!starts_with_tab && spaces <= 3 && ls < n &&
            (text[ls] == '`' || text[ls] == '~')) {
          const char ch = text[ls];
          size_t run = 0;
          while (ls + run < n && text[ls + run] == ch) ++run;
          if (run >= 3) {
            if (!in_fenced) {
              in_fenced = true;
              fence_char = ch;
              fence_len = run;
              in_display_math = false;
              i = skip_to_eol(ls + run);
              continue;
            } else if (ch == fence_char && run >= fence_len) {
              // Closing fence allows only trailing spaces/CR until EOL.
              size_t tail = ls + run;
              while (tail < n &&
                     (text[tail] == ' ' || text[tail] == '\t' ||
                      text[tail] == '\r')) {
                ++tail;
              }
              if (tail == n || text[tail] == '\n') {
                in_fenced = false;
                fence_char = '\0';
                fence_len = 0;
                i = tail;
                continue;
              }
            }
          }
        }

        if (in_fenced) {
          i = skip_to_eol(i);
          if (i < n) ++i;
          continue;
        }

        // Skip 4-space or tab indented Markdown code lines (outside math).
        if (!in_display_math && (starts_with_tab || spaces >= 4)) {
          i = skip_to_eol(i);
          if (i < n) ++i;
          continue;
        }

        // Skip ATX Markdown heading lines (`^ {0,3}#{1,6}([ \t\r]|$)`).
        // Preserves Flomo-style `#tag` at line start (no space after `#`).
        if (!in_display_math && ls < n && text[ls] == '#') {
          size_t hashes = 0;
          while (ls + hashes < n && text[ls + hashes] == '#' && hashes < 7) {
            ++hashes;
          }
          const size_t after = ls + hashes;
          if (hashes >= 1 && hashes <= 6 &&
              (after == n || text[after] == ' ' || text[after] == '\t' ||
               text[after] == '\r' || text[after] == '\n')) {
            i = skip_to_eol(after);
            if (i < n) ++i;
            continue;
          }
        }

        // Skip Markdown reference link definitions (`^ {0,3}\[[^\]]+\]:`).
        if (!in_display_math && ls < n && text[ls] == '[' &&
            !(ls + 1 < n && text[ls + 1] == '[')) {
          size_t rb = ls + 1;
          while (rb < n && text[rb] != ']' && text[rb] != '\n') ++rb;
          if (rb + 1 < n && text[rb] == ']' && text[rb + 1] == ':') {
            i = skip_to_eol(rb + 2);
            if (i < n) ++i;
            continue;
          }
        }
      }

      if (in_fenced) {
        ++i;
        continue;
      }

      // Skip display math `$$ ... $$` and inline math `$ ... $`.
      if (text[i] == '$' && (i == 0 || text[i - 1] != '\\')) {
        if (i + 1 < n && text[i + 1] == '$') {
          in_display_math = !in_display_math;
          in_inline_math = false;
          i += 2;
          continue;
        }
        if (!in_display_math) {
          if (in_inline_math) {
            in_inline_math = false;
            ++i;
            continue;
          }
          // Only enter inline math if a matching unescaped closing '$' exists
          // on the same line with non-space inner boundaries and no backtick.
          const bool next_is_space =
              (i + 1 >= n || text[i + 1] == ' ' || text[i + 1] == '\t' ||
               text[i + 1] == '\n' || text[i + 1] == '\r');
          if (!next_is_space) {
            bool has_closing = false;
            for (size_t j = i + 1; j < n && text[j] != '\n' && text[j] != '\r';
                 ++j) {
              if (text[j] == '`' || (text[j] == '$' && j + 1 < n &&
                                     text[j + 1] == '$')) {
                break;
              }
              if (text[j] == '$' && text[j - 1] != '\\') {
                const bool prev_is_space =
                    (text[j - 1] == ' ' || text[j - 1] == '\t');
                if (!prev_is_space && j > i + 1) {
                  has_closing = true;
                }
                break;
              }
            }
            if (has_closing) {
              in_inline_math = true;
              ++i;
              continue;
            }
          }
          ++i;
          continue;
        }
      }
      if (in_display_math || in_inline_math) {
        if (text[i] == '\n') in_inline_math = false;
        ++i;
        continue;
      }

      // CommonMark multi-backtick inline code spans (match exact tick count).
      if (text[i] == '`') {
        size_t ticks = 0;
        while (i + ticks < n && text[i + ticks] == '`') ++ticks;
        size_t j = i + ticks;
        bool closed = false;
        while (j < n) {
          if (text[j] == '\n' && j + 1 < n && text[j + 1] == '\n') break;
          if (text[j] == '`') {
            size_t close_ticks = 0;
            while (j + close_ticks < n && text[j + close_ticks] == '`') {
              ++close_ticks;
            }
            if (close_ticks == ticks) {
              i = j + close_ticks;
              closed = true;
              break;
            }
            j += close_ticks;
            continue;
          }
          ++j;
        }
        if (!closed) i += ticks;
        continue;
      }

      // Skip backslash-escaped characters (e.g. `\#not-a-tag`).
      if (text[i] == '\\' && i + 1 < n) {
        i += 2;
        continue;
      }

      // Skip HTML comments (`<!-- ... -->`).
      if (text[i] == '<' && i + 3 < n && text[i + 1] == '!' &&
          text[i + 2] == '-' && text[i + 3] == '-') {
        const size_t close = text.find("-->", i + 4);
        if (close != std::string::npos) {
          i = close + 3;
          continue;
        }
      }

      // Skip autolinks / HTML tags (`<https://...#frag>`, `<span ...>`).
      if (text[i] == '<') {
        size_t close = i + 1;
        while (close < n && text[close] != '>' && text[close] != '\n') ++close;
        if (close < n && text[close] == '>') {
          i = close + 1;
          continue;
        }
      }

      // Skip `[[...]]` wiki-links so page anchors like `[[Book #p5]]` are
      // never misparsed as Memo tags.
      if (text[i] == '[' && i + 1 < n && text[i + 1] == '[') {
        const size_t close = text.find("]]", i + 2);
        if (close != std::string::npos) {
          i = close + 2;
          continue;
        }
      }

      // Skip Markdown inline link destinations `](...)` (including `#anchor`).
      if (text[i] == ']' && i + 1 < n && text[i + 1] == '(') {
        size_t j = i + 2;
        int depth = 1;
        while (j < n && depth > 0 && text[j] != '\n') {
          if (text[j] == '\\' && j + 1 < n) {
            j += 2;
            continue;
          }
          if (text[j] == '(') ++depth;
          else if (text[j] == ')') --depth;
          ++j;
        }
        if (depth == 0) {
          i = j;
          continue;
        }
      }

      if (text[i] == '#' &&
          (i == 0 || is_ascii_space(static_cast<unsigned char>(text[i - 1]))) &&
          i + 1 < n) {
        const unsigned char first = static_cast<unsigned char>(text[i + 1]);
        if (first != '#' && first != '/' && !is_tag_stop_ascii(first)) {
          size_t end = i + 1;
          while (end < n && !is_tag_stop_ascii(static_cast<unsigned char>(text[end]))) {
            ++end;
          }
          const std::string cand =
              normalize_single_tag(text.substr(i + 1, end - (i + 1)));
          if (!cand.empty() && seen.insert(cand).second) out.push_back(cand);
          i = end;
          continue;
        }
      }
      ++i;
    }
  };
  scan(basic_md);
  scan(detail_md);
  return out;
}

void sync_memo_tags_tx(Database& db, const std::string& memo_id,
                       const std::string& basic_md,
                       const std::string& detail_md) {
  Statement del(db, "DELETE FROM memo_tags WHERE memo_id = ?;");
  del.bind_text_static(1, memo_id);
  del.step_done();
  const auto tags = extract_memo_tags(basic_md, detail_md);
  if (tags.empty()) return;
  Statement ins(db,
                "INSERT OR IGNORE INTO memo_tags(memo_id, tag) VALUES(?, ?);");
  for (const auto& t : tags) {
    ins.reset();
    ins.bind_text_static(1, memo_id);
    ins.bind_text_static(2, t);
    ins.step_done();
  }
}

struct NormalizedMemoAsset {
  std::string asset_id;  // blob sha256
  std::string name;
  std::string mime;
  int64_t size = 0;
  bool is_image = false;
};

std::vector<NormalizedMemoAsset> parse_memo_assets(const json& raw,
                                                   const char* field) {
  if (!raw.is_array()) {
    throw CoreError("bad_request", std::string(field) + " must be an array");
  }
  if (raw.size() > kMaxMemoAssets) {
    throw CoreError("bad_request", std::string(field) + " exceeds max count");
  }
  std::vector<NormalizedMemoAsset> out;
  out.reserve(raw.size());
  for (const auto& item : raw) {
    if (!item.is_object()) {
      throw CoreError("bad_request", "Memo asset must be an object");
    }
    const std::string aid = require_string_field(item, "assetId");
    if (!Sha256::is_valid_hex(aid)) {
      throw CoreError("bad_request", "Memo assetId must be a valid SHA-256");
    }
    const std::string name = validate_utf8_text(
        optional_string_field(item, "name").value_or("attachment"), "Asset name",
        kMaxMemoAssetNameBytes, false);
    const std::string mime = validate_utf8_text(
        optional_string_field(item, "mime").value_or("application/octet-stream"),
        "Asset mime", kMaxMemoAssetMimeBytes, false);
    const int64_t sz = int64_field(item, "size", 0, 0, kMaxAssetBlobBytes);
    const bool is_img =
        optional_bool_field(item, "isImage", mime.rfind("image/", 0) == 0);
    out.push_back(NormalizedMemoAsset{aid, name, mime, sz, is_img});
  }
  return out;
}

void write_memo_attachments_tx(Database& db, const std::string& memo_id,
                               const char* slot,
                               const std::vector<NormalizedMemoAsset>& assets) {
  Statement del(db,
                "DELETE FROM memo_attachments WHERE memo_id = ? AND slot = ?;");
  del.bind_text_static(1, memo_id);
  del.bind_text_static(2, slot);
  del.step_done();
  if (assets.empty()) return;

  Statement chk_blob(db, "SELECT 1 FROM blobs WHERE sha256 = ? LIMIT 1;");
  Statement ins(
      db,
      "INSERT INTO memo_attachments(id, memo_id, slot, sort_order, blob_sha256, "
      "name, mime, size, is_image) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?);");
  for (size_t i = 0; i < assets.size(); ++i) {
    const auto& a = assets[i];
    chk_blob.reset();
    chk_blob.bind_text_static(1, a.asset_id);
    if (!chk_blob.step_row()) {
      throw CoreError("asset_not_found",
                      "Memo references missing blob: " + a.asset_id);
    }
    const std::string row_id = new_uuidv7();
    ins.reset();
    ins.bind_text_static(1, row_id);
    ins.bind_text_static(2, memo_id);
    ins.bind_text_static(3, slot);
    ins.bind_int(4, static_cast<int>(i));
    ins.bind_text_static(5, a.asset_id);
    ins.bind_text_static(6, a.name);
    ins.bind_text_static(7, a.mime);
    ins.bind_int64(8, a.size);
    ins.bind_int(9, a.is_image ? 1 : 0);
    ins.step_done();
  }
}

json load_memo_assets_json(Database& db, const std::string& memo_id,
                           const char* slot) {
  Statement stmt(
      db,
      "SELECT blob_sha256, name, mime, size, is_image FROM memo_attachments "
      "WHERE memo_id = ? AND slot = ? ORDER BY sort_order ASC, id ASC;");
  stmt.bind_text_static(1, memo_id);
  stmt.bind_text_static(2, slot);
  json arr = json::array();
  while (stmt.step_row()) {
    arr.push_back(json{
        {"assetId", stmt.column_text(0)},
        {"name", stmt.column_text(1)},
        {"mime", stmt.column_text(2)},
        {"size", stmt.column_int64(3)},
        {"isImage", stmt.column_int(4) != 0},
    });
  }
  return arr;
}

json load_memo_tags_json(Database& db, const std::string& memo_id) {
  Statement stmt(db,
                 "SELECT tag FROM memo_tags WHERE memo_id = ? ORDER BY rowid ASC;");
  stmt.bind_text_static(1, memo_id);
  json arr = json::array();
  while (stmt.step_row()) arr.push_back(stmt.column_text(0));
  return arr;
}

json build_memo_json(Database& db, Statement& stmt) {
  // Columns: 0:id, 1:basic_markdown, 2:detail_markdown, 3:source_ref_json,
  // 4:pinned, 5:created_at, 6:updated_at
  const std::string id = stmt.column_text(0);
  json source_ref = nullptr;
  if (!stmt.is_null(3)) {
    const json parsed = json::parse(stmt.column_text(3), nullptr, false);
    if (parsed.is_object()) source_ref = parsed;
  }
  return json{
      {"id", id},
      // Compatibility alias: Dart uses memo.documentId when calling addAssetFile/
      // extractAsset; in vNext blobs are global so memo.id works cleanly with
      // zero shadow .meowo files!
      {"documentId", id},
      {"basicMarkdown", stmt.column_text(1)},
      {"detailMarkdown", stmt.column_text(2)},
      {"basicAssets", load_memo_assets_json(db, id, "basic")},
      {"detailAssets", load_memo_assets_json(db, id, "detail")},
      {"sourceRef", std::move(source_ref)},
      {"tags", load_memo_tags_json(db, id)},
      {"pinned", stmt.column_int(4) != 0},
      {"createdAt", stmt.column_int64(5)},
      {"updatedAt", stmt.column_int64(6)},
  };
}

json todo_list_from_stmt(Statement& stmt) {
  return json{
      {"id", stmt.column_text(0)},
      {"name", stmt.column_text(1)},
      {"color", stmt.is_null(2) ? json(nullptr) : json(stmt.column_int64(2))},
      {"icon", stmt.is_null(3) ? json(nullptr) : json(stmt.column_text(3))},
      {"sortOrder", stmt.column_int64(4)},
      {"createdAt", stmt.column_int64(5)},
      {"updatedAt", stmt.column_int64(6)},
      {"activeCount", stmt.column_int64(7)},
  };
}

json todo_item_from_stmt(Statement& stmt) {
  // 0:id, 1:list_id, 2:title, 3:completed, 4:completed_at, 5:important,
  // 6:my_day_date, 7:due_date, 8:note, 9:steps_json, 10:sort_order,
  // 11:created_at, 12:updated_at, 13:source_ref_json, 14:recurrence_json
  json steps = json::parse(stmt.column_text(9), nullptr, false);
  if (!steps.is_array()) steps = json::array();
  json source_ref = nullptr;
  if (!stmt.is_null(13)) {
    const json p = json::parse(stmt.column_text(13), nullptr, false);
    if (p.is_object()) source_ref = p;
  }
  json recurrence = nullptr;
  if (!stmt.is_null(14)) {
    const json p = json::parse(stmt.column_text(14), nullptr, false);
    if (p.is_object()) recurrence = p;
  }
  return json{
      {"id", stmt.column_text(0)},
      {"listId", stmt.is_null(1) ? json(nullptr) : json(stmt.column_text(1))},
      {"title", stmt.column_text(2)},
      {"completed", stmt.column_int(3) != 0},
      {"completedAt",
       stmt.is_null(4) ? json(nullptr) : json(stmt.column_int64(4))},
      {"important", stmt.column_int(5) != 0},
      {"myDayDate",
       stmt.is_null(6) ? json(nullptr) : json(stmt.column_text(6))},
      {"dueDate", stmt.is_null(7) ? json(nullptr) : json(stmt.column_text(7))},
      {"note", stmt.column_text(8)},
      {"steps", std::move(steps)},
      {"sortOrder", stmt.column_int64(10)},
      {"createdAt", stmt.column_int64(11)},
      {"updatedAt", stmt.column_int64(12)},
      {"sourceRef", std::move(source_ref)},
      {"recurrence", std::move(recurrence)},
  };
}

bool todo_list_exists(Database& db, const std::string& id) {
  Statement stmt(
      db, "SELECT 1 FROM todo_lists WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
  stmt.bind_text_static(1, id);
  return stmt.step_row();
}

std::string derive_memo_title(const std::string& basic,
                              const std::string& detail) {
  const std::string& src = !trim(basic).empty() ? basic : detail;
  size_t nl = src.find('\n');
  std::string line = trim(nl == std::string::npos ? src : src.substr(0, nl));
  while (!line.empty() && (line.front() == '#' || line.front() == ' ')) {
    line.erase(line.begin());
  }
  return line.empty() ? "Memo" : truncate_utf8(line, 80);
}

std::string combine_memo_markdown(const std::string& basic,
                                  const std::string& detail) {
  if (detail.empty()) return basic;
  if (basic.empty()) return detail;
  return basic + "\n\n---\n\n" + detail;
}

}  // namespace

void sync_memo_tags_for_memo(Database& db, const std::string& memo_id,
                             const std::string& basic_md,
                             const std::string& detail_md) {
  sync_memo_tags_tx(db, memo_id, basic_md, detail_md);
}

void rebuild_all_memo_tags(Database& db) {
  db.exec("DELETE FROM memo_tags;");
  Statement sel(
      db,
      "SELECT id, basic_markdown, detail_markdown FROM memos "
      "WHERE deleted_at IS NULL;");
  Statement ins(db,
                "INSERT OR IGNORE INTO memo_tags(memo_id, tag) VALUES(?, ?);");
  while (sel.step_row()) {
    const std::string memo_id = sel.column_text(0);
    const std::string basic = sel.column_text(1);
    const std::string detail = sel.column_text(2);
    const auto tags = extract_memo_tags(basic, detail);
    for (const auto& tag : tags) {
      ins.reset();
      ins.bind_text(1, memo_id);
      ins.bind_text(2, tag);
      ins.step_done();
    }
  }
}

// ---------------------------------------------------------------------------
// Todo Lists
// ---------------------------------------------------------------------------

json Workspace::list_todo_lists() {
  Statement stmt(
      *db_,
      "SELECT l.id, l.name, l.color, l.icon, l.sort_order, l.created_at, "
      "l.updated_at, "
      "(SELECT COUNT(*) FROM todo_items i "
      " WHERE i.list_id = l.id AND i.deleted_at IS NULL AND i.completed = 0) "
      "FROM todo_lists l WHERE l.deleted_at IS NULL "
      "ORDER BY l.sort_order ASC, l.sort_key ASC, l.created_at ASC, l.id ASC;");
  json lists = json::array();
  while (stmt.step_row()) lists.push_back(todo_list_from_stmt(stmt));
  return json{{"lists", std::move(lists)}};
}

json Workspace::create_todo_list(const json& request) {
  require_writable();
  const std::string name = trim(validate_utf8_text(
      require_string_field(request, "name", false), "List name",
      kMaxTodoListNameBytes, false));
  const auto color = optional_int64_field(request, "color");
  const auto icon_raw = optional_string_field(request, "icon");
  std::optional<std::string> icon;
  if (icon_raw && !trim(*icon_raw).empty()) {
    validate_utf8_text(*icon_raw, "Icon", kMaxTodoIconBytes, false);
    icon = trim(*icon_raw);
  }
  const int64_t sort_order =
      int64_field(request, "sortOrder", 0, -1000000, 1000000);
  const std::string id = new_uuidv7();
  const int64_t ts = now_ms();
  const std::string sk = frac_index::key_for_index(std::max<int64_t>(0, sort_order));

  Transaction tx(*db_);
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, ts);
  Statement stmt(
      *db_,
      "INSERT INTO todo_lists(id, name, color, icon, sort_key, sort_order, "
      "created_at, updated_at, hlc, local_seq, deleted_at) "
      "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL);");
  stmt.bind_text_static(1, id);
  stmt.bind_text_static(2, name);
  if (color) stmt.bind_int64(3, *color);
  else stmt.bind_null(3);
  stmt.bind_text_optional(4, icon);
  stmt.bind_text_static(5, sk);
  stmt.bind_int64(6, sort_order);
  stmt.bind_int64(7, ts);
  stmt.bind_int64(8, ts);
  stmt.bind_text_static(9, stamp.hlc);
  stmt.bind_int64(10, stamp.local_seq);
  stmt.step_done();
  tx.commit();

  return json{{"list",
               {{"id", id},
                {"name", name},
                {"color", color ? json(*color) : json(nullptr)},
                {"icon", icon ? json(*icon) : json(nullptr)},
                {"sortOrder", sort_order},
                {"createdAt", ts},
                {"updatedAt", ts},
                {"activeCount", 0}}}};
}

json Workspace::update_todo_list(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid todo list id");

  Statement existing(
      *db_,
      "SELECT id, name, color, icon, sort_order, created_at, updated_at, "
      "(SELECT COUNT(*) FROM todo_items i "
      " WHERE i.list_id = todo_lists.id AND i.deleted_at IS NULL AND i.completed = 0) "
      "FROM todo_lists WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
  existing.bind_text_static(1, id);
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
    name = trim(validate_utf8_text(*next_name, "List name",
                                   kMaxTodoListNameBytes, false));
  }
  if (optional_bool_field(request, "clearColor", false)) {
    color.reset();
  } else if (auto nc = optional_int64_field(request, "color")) {
    color = *nc;
  }
  if (optional_bool_field(request, "clearIcon", false)) {
    icon.reset();
  } else if (auto ni = optional_string_field(request, "icon")) {
    const std::string t = trim(*ni);
    if (t.empty()) icon.reset();
    else {
      validate_utf8_text(t, "Icon", kMaxTodoIconBytes, false);
      icon = t;
    }
  }
  if (request.contains("sortOrder") && !request["sortOrder"].is_null()) {
    sort_order = int64_field(request, "sortOrder", sort_order, -1000000, 1000000);
  }
  const int64_t ts = now_ms();
  const std::string sk = frac_index::key_for_index(std::max<int64_t>(0, sort_order));

  Transaction tx(*db_);
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, ts);
  Statement upd(
      *db_,
      "UPDATE todo_lists SET name = ?, color = ?, icon = ?, sort_key = ?, "
      "sort_order = ?, updated_at = ?, hlc = ?, local_seq = ? WHERE id = ?;");
  upd.bind_text_static(1, name);
  if (color) upd.bind_int64(2, *color);
  else upd.bind_null(2);
  upd.bind_text_optional(3, icon);
  upd.bind_text_static(4, sk);
  upd.bind_int64(5, sort_order);
  upd.bind_int64(6, ts);
  upd.bind_text_static(7, stamp.hlc);
  upd.bind_int64(8, stamp.local_seq);
  upd.bind_text_static(9, id);
  upd.step_done();
  tx.commit();

  return json{{"list",
               {{"id", id},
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
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id) || !todo_list_exists(*db_, id)) {
    throw CoreError("todo_list_not_found", "Todo list not found");
  }
  const bool delete_items = optional_bool_field(request, "deleteItems", false);
  Transaction tx(*db_);
  const int64_t ts = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, ts);
  if (delete_items) {
    Statement find(*db_,
                   "SELECT id FROM todo_items WHERE list_id = ? AND deleted_at IS NULL;");
    find.bind_text_static(1, id);
    while (find.step_row()) delete_fts_row(*db_, "todo", find.column_text(0));
    Statement del_i(
        *db_,
        "UPDATE todo_items SET deleted_at = ?, updated_at = ?, hlc = ?, "
        "local_seq = ? WHERE list_id = ? AND deleted_at IS NULL;");
    del_i.bind_int64(1, ts);
    del_i.bind_int64(2, ts);
    del_i.bind_text_static(3, stamp.hlc);
    del_i.bind_int64(4, stamp.local_seq);
    del_i.bind_text_static(5, id);
    del_i.step_done();
  } else {
    Statement detach(
        *db_,
        "UPDATE todo_items SET list_id = NULL, updated_at = ?, hlc = ?, "
        "local_seq = ? WHERE list_id = ? AND deleted_at IS NULL;");
    detach.bind_int64(1, ts);
    detach.bind_text_static(2, stamp.hlc);
    detach.bind_int64(3, stamp.local_seq);
    detach.bind_text_static(4, id);
    detach.step_done();
  }
  Statement del_l(
      *db_,
      "UPDATE todo_lists SET deleted_at = ?, updated_at = ?, hlc = ?, "
      "local_seq = ? WHERE id = ?;");
  del_l.bind_int64(1, ts);
  del_l.bind_int64(2, ts);
  del_l.bind_text_static(3, stamp.hlc);
  del_l.bind_int64(4, stamp.local_seq);
  del_l.bind_text_static(5, id);
  del_l.step_done();
  tx.commit();
  return json{{"deleted", true}, {"id", id}};
}

// ---------------------------------------------------------------------------
// Todo Items
// ---------------------------------------------------------------------------

json Workspace::list_todo_items(const json& request) {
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
      "my_day_date, due_date, note, steps_json, sort_order, created_at, "
      "updated_at, source_ref_json, recurrence_json "
      "FROM todo_items WHERE deleted_at IS NULL";
  if (!include_completed) sql += " AND completed = 0";
  if (filter == "my_day") {
    if (today.empty()) {
      sql += " AND my_day_date IS NOT NULL";
    } else {
      sql += " AND (my_day_date = ? OR (due_date IS NOT NULL AND due_date <= ? "
             "AND completed = 0))";
    }
  } else if (filter == "important") {
    sql += " AND important = 1";
  } else if (filter == "planned") {
    sql += " AND due_date IS NOT NULL";
  } else if (filter == "tasks") {
    sql += " AND list_id IS NULL";
  } else if (filter == "list") {
    if (!safe_id(list_id)) throw CoreError("bad_request", "Invalid todo list id");
    sql += " AND list_id = ?";
  } else if (filter != "all") {
    throw CoreError("bad_request", "Unknown todo filter: " + filter);
  }
  if (!query.empty()) {
    sql += " AND (title LIKE ? ESCAPE '\\' OR note LIKE ? ESCAPE '\\' "
           "OR steps_json LIKE ? ESCAPE '\\')";
  }
  if (filter == "planned") {
    sql += " ORDER BY completed ASC, due_date ASC, important DESC, created_at DESC;";
  } else {
    sql += " ORDER BY completed ASC, important DESC, sort_order ASC, sort_key ASC, created_at DESC, id DESC;";
  }

  Statement stmt(*db_, sql.c_str());
  int bi = 1;
  if (filter == "my_day" && !today.empty()) {
    stmt.bind_text_static(bi++, today);
    stmt.bind_text_static(bi++, today);
  } else if (filter == "list") {
    stmt.bind_text_static(bi++, list_id);
  }
  const std::string pat = query.empty() ? std::string() : escape_like_pat(query);
  if (!query.empty()) {
    stmt.bind_text_static(bi++, pat);
    stmt.bind_text_static(bi++, pat);
    stmt.bind_text_static(bi++, pat);
  }

  json items = json::array();
  while (stmt.step_row()) items.push_back(todo_item_from_stmt(stmt));

  int64_t count_all = 0, count_my_day = 0, count_important = 0,
          count_planned = 0, count_tasks = 0;
  {
    Statement cstmt(
        *db_,
        "SELECT COUNT(*), "
        "SUM(CASE WHEN important = 1 THEN 1 ELSE 0 END), "
        "SUM(CASE WHEN due_date IS NOT NULL THEN 1 ELSE 0 END), "
        "SUM(CASE WHEN list_id IS NULL THEN 1 ELSE 0 END), "
        "SUM(CASE WHEN (? != '' AND (my_day_date = ? OR "
        "(due_date IS NOT NULL AND due_date <= ?))) "
        "OR (? = '' AND my_day_date IS NOT NULL) THEN 1 ELSE 0 END) "
        "FROM todo_items WHERE deleted_at IS NULL AND completed = 0;");
    cstmt.bind_text_static(1, today);
    cstmt.bind_text_static(2, today);
    cstmt.bind_text_static(3, today);
    cstmt.bind_text_static(4, today);
    if (cstmt.step_row()) {
      count_all = cstmt.column_int64(0);
      count_important = cstmt.is_null(1) ? 0 : cstmt.column_int64(1);
      count_planned = cstmt.is_null(2) ? 0 : cstmt.column_int64(2);
      count_tasks = cstmt.is_null(3) ? 0 : cstmt.column_int64(3);
      count_my_day = cstmt.is_null(4) ? 0 : cstmt.column_int64(4);
    }
  }

  return json{{"items", std::move(items)},
              {"counts",
               {{"all", count_all},
                {"myDay", count_my_day},
                {"important", count_important},
                {"planned", count_planned},
                {"tasks", count_tasks}}}};
}

json Workspace::create_todo_item(const json& request) {
  require_writable();
  const std::string title = trim(validate_utf8_text(
      require_string_field(request, "title", false), "Todo title",
      kMaxTodoTitleBytes, false));
  std::optional<std::string> list_id;
  if (auto lid = optional_string_field(request, "listId"); lid && !lid->empty()) {
    if (!safe_id(*lid) || !todo_list_exists(*db_, *lid)) {
      throw CoreError("todo_list_not_found", "Todo list not found");
    }
    list_id = *lid;
  }
  const bool important = optional_bool_field(request, "important", false);
  std::optional<std::string> my_day;
  if (auto md = optional_string_field(request, "myDayDate"); md && !trim(*md).empty()) {
    my_day = validate_iso_date(*md, "myDayDate");
  }
  std::optional<std::string> due_date;
  if (auto dd = optional_string_field(request, "dueDate"); dd && !trim(*dd).empty()) {
    due_date = validate_iso_date(*dd, "dueDate");
  }
  const std::string note = validate_utf8_text(
      optional_string_field(request, "note").value_or(""), "Todo note",
      kMaxTodoNoteBytes, true);
  json steps = json::array();
  if (request.contains("steps") && !request["steps"].is_null()) {
    steps = normalize_steps(request["steps"]);
  }
  json source_ref = nullptr;
  if (request.contains("sourceRef") && !request["sourceRef"].is_null()) {
    source_ref = normalize_source_ref(request["sourceRef"]);
  }
  json recurrence = nullptr;
  if (request.contains("recurrence") && !request["recurrence"].is_null()) {
    recurrence = normalize_recurrence(request["recurrence"]);
  }
  const int64_t sort_order =
      int64_field(request, "sortOrder", 0, -1000000, 1000000);
  const std::string id = new_uuidv7();
  const int64_t ts = now_ms();
  const std::string sk = frac_index::key_for_index(std::max<int64_t>(0, sort_order));
  const auto src_doc_id = extract_source_doc_id(*db_, source_ref);

  Transaction tx(*db_);
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, ts);
  Statement stmt(
      *db_,
      "INSERT INTO todo_items(id, list_id, title, completed, completed_at, "
      "important, my_day_date, due_date, note, steps_json, source_doc_id, "
      "source_ref_json, recurrence_json, sort_key, sort_order, created_at, "
      "updated_at, hlc, local_seq, deleted_at) "
      "VALUES(?, ?, ?, 0, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL);");
  stmt.bind_text_static(1, id);
  stmt.bind_text_optional(2, list_id);
  stmt.bind_text_static(3, title);
  stmt.bind_int(4, important ? 1 : 0);
  stmt.bind_text_optional(5, my_day);
  stmt.bind_text_optional(6, due_date);
  stmt.bind_text_static(7, note);
  const std::string steps_str = steps.dump();
  stmt.bind_text_static(8, steps_str);
  stmt.bind_text_optional(9, src_doc_id);
  const std::string sr_str = source_ref.is_null() ? std::string() : source_ref.dump();
  if (!sr_str.empty()) stmt.bind_text_static(10, sr_str);
  else stmt.bind_null(10);
  const std::string rec_str = recurrence.is_null() ? std::string() : recurrence.dump();
  if (!rec_str.empty()) stmt.bind_text_static(11, rec_str);
  else stmt.bind_null(11);
  stmt.bind_text_static(12, sk);
  stmt.bind_int64(13, sort_order);
  stmt.bind_int64(14, ts);
  stmt.bind_int64(15, ts);
  stmt.bind_text_static(16, stamp.hlc);
  stmt.bind_int64(17, stamp.local_seq);
  stmt.step_done();

  std::string fts = title;
  if (!note.empty()) {
    fts.push_back('\n');
    fts.append(note);
  }
  upsert_fts_row(*db_, "todo", id, std::nullopt, std::nullopt, fts);
  tx.commit();

  return json{{"item",
               {{"id", id},
                {"listId", list_id ? json(*list_id) : json(nullptr)},
                {"title", title},
                {"completed", false},
                {"completedAt", nullptr},
                {"important", important},
                {"myDayDate", my_day ? json(*my_day) : json(nullptr)},
                {"dueDate", due_date ? json(*due_date) : json(nullptr)},
                {"note", note},
                {"steps", std::move(steps)},
                {"sortOrder", sort_order},
                {"createdAt", ts},
                {"updatedAt", ts},
                {"sourceRef", std::move(source_ref)},
                {"recurrence", std::move(recurrence)}}}};
}

json Workspace::update_todo_item(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid todo item id");

  Statement sel(
      *db_,
      "SELECT id, list_id, title, completed, completed_at, important, "
      "my_day_date, due_date, note, steps_json, sort_order, created_at, "
      "updated_at, source_ref_json, recurrence_json "
      "FROM todo_items WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
  sel.bind_text_static(1, id);
  if (!sel.step_row()) {
    throw CoreError("todo_item_not_found", "Todo item not found");
  }
  json cur = todo_item_from_stmt(sel);

  std::optional<std::string> list_id =
      cur["listId"].is_string()
          ? std::optional<std::string>(cur["listId"].get<std::string>())
          : std::nullopt;
  std::string title = cur["title"].get<std::string>();
  bool was_completed = cur["completed"].get<bool>();
  bool completed = was_completed;
  std::optional<int64_t> completed_at =
      cur["completedAt"].is_number_integer()
          ? std::optional<int64_t>(cur["completedAt"].get<int64_t>())
          : std::nullopt;
  bool important = cur["important"].get<bool>();
  std::optional<std::string> my_day =
      cur["myDayDate"].is_string()
          ? std::optional<std::string>(cur["myDayDate"].get<std::string>())
          : std::nullopt;
  std::optional<std::string> due_date =
      cur["dueDate"].is_string()
          ? std::optional<std::string>(cur["dueDate"].get<std::string>())
          : std::nullopt;
  std::string note = cur["note"].get<std::string>();
  json steps = cur["steps"];
  int64_t sort_order = cur["sortOrder"].get<int64_t>();
  const int64_t created_at = cur["createdAt"].get<int64_t>();
  json source_ref = cur["sourceRef"];
  json recurrence = cur["recurrence"];

  if (optional_bool_field(request, "clearList", false) ||
      optional_bool_field(request, "clearListId", false)) {
    list_id.reset();
  } else if (auto lid = optional_string_field(request, "listId")) {
    if (lid->empty()) list_id.reset();
    else {
      if (!safe_id(*lid) || !todo_list_exists(*db_, *lid)) {
        throw CoreError("todo_list_not_found", "Todo list not found");
      }
      list_id = *lid;
    }
  }
  if (auto nt = optional_string_field(request, "title")) {
    title = trim(validate_utf8_text(*nt, "Todo title", kMaxTodoTitleBytes, false));
  }
  const int64_t ts = now_ms();
  if (request.contains("completed") && !request["completed"].is_null()) {
    completed = optional_bool_field(request, "completed", completed);
    if (completed && !was_completed) completed_at = ts;
    else if (!completed) completed_at.reset();
  }
  if (request.contains("important") && !request["important"].is_null()) {
    important = optional_bool_field(request, "important", important);
  }
  if (optional_bool_field(request, "clearMyDay", false) ||
      optional_bool_field(request, "clearMyDayDate", false)) {
    my_day.reset();
  } else if (auto md = optional_string_field(request, "myDayDate")) {
    my_day = trim(*md).empty() ? std::nullopt
                               : std::optional<std::string>(
                                     validate_iso_date(*md, "myDayDate"));
  }
  if (optional_bool_field(request, "clearDueDate", false)) {
    due_date.reset();
  } else if (auto dd = optional_string_field(request, "dueDate")) {
    due_date = trim(*dd).empty() ? std::nullopt
                                 : std::optional<std::string>(
                                       validate_iso_date(*dd, "dueDate"));
  }
  if (auto nn = optional_string_field(request, "note")) {
    note = validate_utf8_text(*nn, "Todo note", kMaxTodoNoteBytes, true);
  }
  if (request.contains("steps") && !request["steps"].is_null()) {
    steps = normalize_steps(request["steps"]);
  }
  if (optional_bool_field(request, "clearSourceRef", false)) {
    source_ref = nullptr;
  } else if (request.contains("sourceRef") && !request["sourceRef"].is_null()) {
    source_ref = normalize_source_ref(request["sourceRef"]);
  }
  if (optional_bool_field(request, "clearRecurrence", false)) {
    recurrence = nullptr;
  } else if (request.contains("recurrence") && !request["recurrence"].is_null()) {
    recurrence = normalize_recurrence(request["recurrence"]);
  }
  if (request.contains("sortOrder") && !request["sortOrder"].is_null()) {
    sort_order = int64_field(request, "sortOrder", sort_order, -1000000, 1000000);
  }

  const auto src_doc_id = extract_source_doc_id(*db_, source_ref);
  const std::string sk = frac_index::key_for_index(std::max<int64_t>(0, sort_order));

  Transaction tx(*db_);
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, ts);
  Statement upd(
      *db_,
      "UPDATE todo_items SET list_id = ?, title = ?, completed = ?, "
      "completed_at = ?, important = ?, my_day_date = ?, due_date = ?, "
      "note = ?, steps_json = ?, source_doc_id = ?, source_ref_json = ?, "
      "recurrence_json = ?, sort_key = ?, sort_order = ?, updated_at = ?, "
      "hlc = ?, local_seq = ? WHERE id = ?;");
  upd.bind_text_optional(1, list_id);
  upd.bind_text_static(2, title);
  upd.bind_int(3, completed ? 1 : 0);
  if (completed_at) upd.bind_int64(4, *completed_at);
  else upd.bind_null(4);
  upd.bind_int(5, important ? 1 : 0);
  upd.bind_text_optional(6, my_day);
  upd.bind_text_optional(7, due_date);
  upd.bind_text_static(8, note);
  const std::string steps_str = steps.dump();
  upd.bind_text_static(9, steps_str);
  upd.bind_text_optional(10, src_doc_id);
  const std::string sr_str = source_ref.is_null() ? std::string() : source_ref.dump();
  if (!sr_str.empty()) upd.bind_text_static(11, sr_str);
  else upd.bind_null(11);
  const std::string rec_str = recurrence.is_null() ? std::string() : recurrence.dump();
  if (!rec_str.empty()) upd.bind_text_static(12, rec_str);
  else upd.bind_null(12);
  upd.bind_text_static(13, sk);
  upd.bind_int64(14, sort_order);
  upd.bind_int64(15, ts);
  upd.bind_text_static(16, stamp.hlc);
  upd.bind_int64(17, stamp.local_seq);
  upd.bind_text_static(18, id);
  upd.step_done();

  std::string fts = title;
  if (!note.empty()) {
    fts.push_back('\n');
    fts.append(note);
  }
  upsert_fts_row(*db_, "todo", id, std::nullopt, std::nullopt, fts);

  // Recurring task rollover when transitioning incomplete -> completed.
  json spawned = nullptr;
  if (completed && !was_completed && recurrence.is_object()) {
    const std::string base =
        due_date.value_or(optional_string_field(request, "today").value_or(""));
    if (const auto next_due = compute_next_recurrence_date(base, recurrence)) {
      const std::string next_id = new_uuidv7();
      json reset_steps = json::array();
      for (const auto& s : steps) {
        if (s.is_object()) {
          reset_steps.push_back(json{
              {"id", new_uuidv7()},
              {"title", s.value("title", "")},
              {"completed", false},
          });
        }
      }
      const std::string rsteps_str = reset_steps.dump();
      Statement ins(
          *db_,
          "INSERT INTO todo_items(id, list_id, title, completed, completed_at, "
          "important, my_day_date, due_date, note, steps_json, source_doc_id, "
          "source_ref_json, recurrence_json, sort_key, sort_order, created_at, "
          "updated_at, hlc, local_seq, deleted_at) "
          "VALUES(?, ?, ?, 0, NULL, ?, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL);");
      ins.bind_text_static(1, next_id);
      ins.bind_text_optional(2, list_id);
      ins.bind_text_static(3, title);
      ins.bind_int(4, important ? 1 : 0);
      ins.bind_text_static(5, *next_due);
      ins.bind_text_static(6, note);
      ins.bind_text_static(7, rsteps_str);
      ins.bind_text_optional(8, src_doc_id);
      if (!sr_str.empty()) ins.bind_text_static(9, sr_str);
      else ins.bind_null(9);
      ins.bind_text_static(10, rec_str);
      ins.bind_text_static(11, sk);
      ins.bind_int64(12, sort_order);
      ins.bind_int64(13, ts);
      ins.bind_int64(14, ts);
      ins.bind_text_static(15, stamp.hlc);
      ins.bind_int64(16, stamp.local_seq);
      ins.step_done();
      upsert_fts_row(*db_, "todo", next_id, std::nullopt, std::nullopt, fts);

      spawned = json{{"id", next_id},
                     {"listId", list_id ? json(*list_id) : json(nullptr)},
                     {"title", title},
                     {"completed", false},
                     {"completedAt", nullptr},
                     {"important", important},
                     {"myDayDate", nullptr},
                     {"dueDate", *next_due},
                     {"note", note},
                     {"steps", std::move(reset_steps)},
                     {"sortOrder", sort_order},
                     {"createdAt", ts},
                     {"updatedAt", ts},
                     {"sourceRef", source_ref},
                     {"recurrence", recurrence}};
    }
  }
  tx.commit();

  json out{{"item",
            {{"id", id},
             {"listId", list_id ? json(*list_id) : json(nullptr)},
             {"title", title},
             {"completed", completed},
             {"completedAt",
              completed_at ? json(*completed_at) : json(nullptr)},
             {"important", important},
             {"myDayDate", my_day ? json(*my_day) : json(nullptr)},
             {"dueDate", due_date ? json(*due_date) : json(nullptr)},
             {"note", note},
             {"steps", std::move(steps)},
             {"sortOrder", sort_order},
             {"createdAt", created_at},
             {"updatedAt", ts},
             {"sourceRef", std::move(source_ref)},
             {"recurrence", std::move(recurrence)}}}};
  if (!spawned.is_null()) out["spawnedItem"] = std::move(spawned);
  return out;
}

json Workspace::reorder_todo_items(const json& request) {
  require_writable();
  const char* key = request.contains("orderedIds") ? "orderedIds" : "ids";
  if (!request.contains(key) || !request[key].is_array()) {
    throw CoreError("bad_request", "orderedIds must be an array");
  }
  Transaction tx(*db_);
  const int64_t ts = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, ts);
  Statement upd(
      *db_,
      "UPDATE todo_items SET sort_order = ?, sort_key = ?, updated_at = ?, "
      "hlc = ?, local_seq = ? WHERE id = ? AND deleted_at IS NULL;");
  int64_t idx = 0;
  for (const auto& item : request[key]) {
    if (!item.is_string() || !safe_id(item.get<std::string>())) {
      throw CoreError("bad_request", "Invalid todo id");
    }
    const std::string sk = frac_index::key_for_index(idx);
    upd.reset();
    upd.bind_int64(1, idx);
    upd.bind_text_static(2, sk);
    upd.bind_int64(3, ts);
    upd.bind_text_static(4, stamp.hlc);
    upd.bind_int64(5, stamp.local_seq);
    upd.bind_text_static(6, item.get_ref<const std::string&>());
    upd.step_done();
    ++idx;
  }
  tx.commit();
  return json{{"reordered", idx}};
}

json Workspace::delete_todo_item(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid todo item id");
  Transaction tx(*db_);
  const int64_t ts = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, ts);
  Statement del(
      *db_,
      "UPDATE todo_items SET deleted_at = ?, updated_at = ?, hlc = ?, "
      "local_seq = ? WHERE id = ?;");
  del.bind_int64(1, ts);
  del.bind_int64(2, ts);
  del.bind_text_static(3, stamp.hlc);
  del.bind_int64(4, stamp.local_seq);
  del.bind_text_static(5, id);
  del.step_done();
  delete_fts_row(*db_, "todo", id);
  tx.commit();
  return json{{"deleted", true}, {"id", id}};
}

// ---------------------------------------------------------------------------
// Memos (first-class single-DB entities, ZERO shadow .meowo files!)
// ---------------------------------------------------------------------------

json Workspace::list_memos(const json& request) {
  const std::string query =
      trim(optional_string_field(request, "query").value_or(""));
  std::string tag_filter =
      trim(optional_string_field(request, "tag").value_or(""));
  while (!tag_filter.empty() && tag_filter.front() == '#') {
    tag_filter.erase(tag_filter.begin());
  }
  const std::string norm_tag = normalize_single_tag(tag_filter);
  if (!tag_filter.empty() && norm_tag.empty()) {
    return json{{"memos", json::array()}, {"total", 0}, {"hasMore", false}};
  }
  const bool pinned_only = optional_bool_field(request, "pinnedOnly", false);
  const int64_t limit = int64_field(request, "limit", 500, 1, 2000);
  const int64_t offset = int64_field(request, "offset", 0, 0, 1000000);

  std::string where = " WHERE deleted_at IS NULL";
  if (pinned_only) where += " AND pinned = 1";
  if (!norm_tag.empty()) {
    where += " AND EXISTS (SELECT 1 FROM memo_tags mt "
             "WHERE mt.memo_id = memos.id AND (mt.tag = ? OR mt.tag LIKE ? ESCAPE '\\'))";
  }
  if (!query.empty()) {
    where += " AND (basic_markdown LIKE ? ESCAPE '\\' OR detail_markdown LIKE ? ESCAPE '\\' "
             "OR EXISTS (SELECT 1 FROM memo_attachments ma "
             "WHERE ma.memo_id = memos.id AND ma.name LIKE ? ESCAPE '\\'))";
  }

  std::string tag_prefix_pat;
  if (!norm_tag.empty()) {
    for (char c : norm_tag) {
      if (c == '%' || c == '_' || c == '\\') tag_prefix_pat.push_back('\\');
      tag_prefix_pat.push_back(c);
    }
    tag_prefix_pat += "/%";
  }
  const std::string q_pat = query.empty() ? std::string() : escape_like_pat(query);

  auto bind_where = [&](Statement& st) -> int {
    int bi = 1;
    if (!norm_tag.empty()) {
      st.bind_text_static(bi++, norm_tag);
      st.bind_text_static(bi++, tag_prefix_pat);
    }
    if (!query.empty()) {
      st.bind_text_static(bi++, q_pat);
      st.bind_text_static(bi++, q_pat);
      st.bind_text_static(bi++, q_pat);
    }
    return bi;
  };

  int64_t total = 0;
  {
    const std::string csql = "SELECT COUNT(*) FROM memos" + where + ";";
    Statement cs(*db_, csql.c_str());
    bind_where(cs);
    if (cs.step_row()) total = cs.column_int64(0);
  }

  const std::string sql =
      "SELECT id, basic_markdown, detail_markdown, source_ref_json, pinned, "
      "created_at, updated_at FROM memos" +
      where + " ORDER BY created_at DESC, id DESC LIMIT ? OFFSET ?;";
  Statement stmt(*db_, sql.c_str());
  int bi = bind_where(stmt);
  stmt.bind_int64(bi++, limit);
  stmt.bind_int64(bi++, offset);

  struct RawMemoRow {
    std::string id;
    std::string basic_markdown;
    std::string detail_markdown;
    json source_ref = nullptr;
    bool pinned = false;
    int64_t created_at = 0;
    int64_t updated_at = 0;
  };
  std::vector<RawMemoRow> rows;
  while (stmt.step_row()) {
    RawMemoRow r;
    r.id = stmt.column_text(0);
    r.basic_markdown = stmt.column_text(1);
    r.detail_markdown = stmt.column_text(2);
    if (!stmt.is_null(3)) {
      const json parsed = json::parse(stmt.column_text(3), nullptr, false);
      if (parsed.is_object()) r.source_ref = parsed;
    }
    r.pinned = stmt.column_int(4) != 0;
    r.created_at = stmt.column_int64(5);
    r.updated_at = stmt.column_int64(6);
    rows.push_back(std::move(r));
  }
  std::reverse(rows.begin(), rows.end());

  // Bulk-load all memo_attachments and memo_tags for this page in 2 batched
  // queries instead of 3*N prepared statements (eliminates 600-query N+1 storm).
  std::unordered_map<std::string, json> basic_assets_by_id;
  std::unordered_map<std::string, json> detail_assets_by_id;
  std::unordered_map<std::string, json> tags_by_id;
  if (!rows.empty()) {
    std::string placeholders;
    placeholders.reserve(rows.size() * 2);
    for (size_t i = 0; i < rows.size(); ++i) {
      if (i > 0) placeholders.push_back(',');
      placeholders.push_back('?');
    }
    {
      const std::string asql =
          "SELECT memo_id, slot, blob_sha256, name, mime, size, is_image "
          "FROM memo_attachments WHERE memo_id IN (" +
          placeholders + ") ORDER BY sort_order ASC, id ASC;";
      Statement astmt(*db_, asql.c_str());
      for (size_t i = 0; i < rows.size(); ++i) {
        astmt.bind_text_static(static_cast<int>(i + 1), rows[i].id);
      }
      while (astmt.step_row()) {
        const std::string mid = astmt.column_text(0);
        const std::string slot = astmt.column_text(1);
        json item{
            {"assetId", astmt.column_text(2)},
            {"name", astmt.column_text(3)},
            {"mime", astmt.column_text(4)},
            {"size", astmt.column_int64(5)},
            {"isImage", astmt.column_int(6) != 0},
        };
        auto& bucket = (slot == "detail") ? detail_assets_by_id[mid]
                                          : basic_assets_by_id[mid];
        if (!bucket.is_array()) bucket = json::array();
        bucket.push_back(std::move(item));
      }
    }
    {
      const std::string tsql =
          "SELECT memo_id, tag FROM memo_tags WHERE memo_id IN (" +
          placeholders + ") ORDER BY rowid ASC;";
      Statement tstmt(*db_, tsql.c_str());
      for (size_t i = 0; i < rows.size(); ++i) {
        tstmt.bind_text_static(static_cast<int>(i + 1), rows[i].id);
      }
      while (tstmt.step_row()) {
        const std::string mid = tstmt.column_text(0);
        auto& bucket = tags_by_id[mid];
        if (!bucket.is_array()) bucket = json::array();
        bucket.push_back(tstmt.column_text(1));
      }
    }
  }

  const bool has_more = (offset + static_cast<int64_t>(rows.size())) < total;
  json arr = json::array();
  for (auto& r : rows) {
    auto bit = basic_assets_by_id.find(r.id);
    auto dit = detail_assets_by_id.find(r.id);
    auto tit = tags_by_id.find(r.id);
    arr.push_back(json{
        {"id", r.id},
        {"documentId", r.id},
        {"basicMarkdown", std::move(r.basic_markdown)},
        {"detailMarkdown", std::move(r.detail_markdown)},
        {"basicAssets",
         bit != basic_assets_by_id.end() ? std::move(bit->second) : json::array()},
        {"detailAssets",
         dit != detail_assets_by_id.end() ? std::move(dit->second) : json::array()},
        {"sourceRef", std::move(r.source_ref)},
        {"tags", tit != tags_by_id.end() ? std::move(tit->second) : json::array()},
        {"pinned", r.pinned},
        {"createdAt", r.created_at},
        {"updatedAt", r.updated_at},
    });
  }
  return json{{"memos", std::move(arr)}, {"total", total}, {"hasMore", has_more}};
}

json Workspace::list_memo_tags() {
  Statement stmt(
      *db_,
      "SELECT mt.tag, COUNT(*) AS cnt FROM memo_tags mt "
      "JOIN memos m ON m.id = mt.memo_id WHERE m.deleted_at IS NULL "
      "GROUP BY mt.tag ORDER BY cnt DESC, mt.tag ASC LIMIT 200;");
  json tags = json::array();
  while (stmt.step_row()) {
    tags.push_back(
        json{{"tag", stmt.column_text(0)}, {"count", stmt.column_int64(1)}});
  }
  return json{{"tags", std::move(tags)}};
}

json Workspace::get_memo(const json& request) {
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid memo id");
  Statement stmt(
      *db_,
      "SELECT id, basic_markdown, detail_markdown, source_ref_json, pinned, "
      "created_at, updated_at FROM memos "
      "WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
  stmt.bind_text_static(1, id);
  if (!stmt.step_row()) throw CoreError("memo_not_found", "Memo not found");
  return json{{"memo", build_memo_json(*db_, stmt)}};
}

json Workspace::create_memo(const json& request) {
  require_writable();
  const std::string basic_md = validate_utf8_text(
      optional_string_field(request, "basicMarkdown").value_or(""),
      "basicMarkdown", kMaxMemoMarkdownBytes, true);
  const std::string detail_md = validate_utf8_text(
      optional_string_field(request, "detailMarkdown").value_or(""),
      "detailMarkdown", kMaxMemoMarkdownBytes, true);
  std::vector<NormalizedMemoAsset> basic_assets;
  if (request.contains("basicAssets") && !request["basicAssets"].is_null()) {
    basic_assets = parse_memo_assets(request["basicAssets"], "basicAssets");
  }
  std::vector<NormalizedMemoAsset> detail_assets;
  if (request.contains("detailAssets") && !request["detailAssets"].is_null()) {
    detail_assets = parse_memo_assets(request["detailAssets"], "detailAssets");
  }
  const bool pinned = optional_bool_field(request, "pinned", false);
  json source_ref = nullptr;
  if (request.contains("sourceRef") && !request["sourceRef"].is_null()) {
    source_ref = normalize_source_ref(request["sourceRef"]);
  }

  const std::string id = new_uuidv7();
  const int64_t ts = now_ms();
  const auto src_doc_id = extract_source_doc_id(*db_, source_ref);

  Transaction tx(*db_);
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, ts);
  Statement ins(
      *db_,
      "INSERT INTO memos(id, basic_markdown, detail_markdown, source_doc_id, "
      "source_ref_json, pinned, created_at, updated_at, hlc, local_seq, "
      "deleted_at) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL);");
  ins.bind_text_static(1, id);
  ins.bind_text_static(2, basic_md);
  ins.bind_text_static(3, detail_md);
  ins.bind_text_optional(4, src_doc_id);
  const std::string sr_str = source_ref.is_null() ? std::string() : source_ref.dump();
  if (!sr_str.empty()) ins.bind_text_static(5, sr_str);
  else ins.bind_null(5);
  ins.bind_int(6, pinned ? 1 : 0);
  ins.bind_int64(7, ts);
  ins.bind_int64(8, ts);
  ins.bind_text_static(9, stamp.hlc);
  ins.bind_int64(10, stamp.local_seq);
  ins.step_done();

  write_memo_attachments_tx(*db_, id, "basic", basic_assets);
  write_memo_attachments_tx(*db_, id, "detail", detail_assets);
  sync_memo_tags_tx(*db_, id, basic_md, detail_md);

  const std::string combined = combine_memo_markdown(basic_md, detail_md);
  upsert_fts_row(*db_, "memo", id, std::nullopt, std::nullopt, combined);
  sync_wikilinks_for_source(*db_, "memo", id, std::nullopt, combined);
  sync_embedded_tasks_for_source(*db_, "memo", id, std::nullopt, std::nullopt,
                                 combined, ts);
  tx.commit();

  return get_memo(json{{"id", id}});
}

json Workspace::update_memo(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid memo id");

  Statement sel(
      *db_,
      "SELECT basic_markdown, detail_markdown, source_ref_json, pinned "
      "FROM memos WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
  sel.bind_text_static(1, id);
  if (!sel.step_row()) throw CoreError("memo_not_found", "Memo not found");

  std::string basic_md = sel.column_text(0);
  std::string detail_md = sel.column_text(1);
  json source_ref = nullptr;
  if (!sel.is_null(2)) {
    const json p = json::parse(sel.column_text(2), nullptr, false);
    if (p.is_object()) source_ref = p;
  }
  bool pinned = sel.column_int(3) != 0;

  if (auto b = optional_string_field(request, "basicMarkdown")) {
    basic_md = validate_utf8_text(*b, "basicMarkdown", kMaxMemoMarkdownBytes, true);
  }
  if (auto d = optional_string_field(request, "detailMarkdown")) {
    detail_md = validate_utf8_text(*d, "detailMarkdown", kMaxMemoMarkdownBytes, true);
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
  const auto src_doc_id = extract_source_doc_id(*db_, source_ref);

  Transaction tx(*db_);
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, ts);
  Statement upd(
      *db_,
      "UPDATE memos SET basic_markdown = ?, detail_markdown = ?, "
      "source_doc_id = ?, source_ref_json = ?, pinned = ?, updated_at = ?, "
      "hlc = ?, local_seq = ? WHERE id = ?;");
  upd.bind_text_static(1, basic_md);
  upd.bind_text_static(2, detail_md);
  upd.bind_text_optional(3, src_doc_id);
  const std::string sr_str = source_ref.is_null() ? std::string() : source_ref.dump();
  if (!sr_str.empty()) upd.bind_text_static(4, sr_str);
  else upd.bind_null(4);
  upd.bind_int(5, pinned ? 1 : 0);
  upd.bind_int64(6, ts);
  upd.bind_text_static(7, stamp.hlc);
  upd.bind_int64(8, stamp.local_seq);
  upd.bind_text_static(9, id);
  upd.step_done();

  std::vector<std::string> replaced_blobs;
  const auto collect_slot_blobs = [&](const char* slot) {
    Statement s(*db_,
                "SELECT DISTINCT blob_sha256 FROM memo_attachments "
                "WHERE memo_id = ? AND slot = ?;");
    s.bind_text_static(1, id);
    s.bind_text_static(2, slot);
    while (s.step_row()) replaced_blobs.push_back(s.column_text(0));
  };
  if (request.contains("basicAssets") && !request["basicAssets"].is_null()) {
    const auto assets = parse_memo_assets(request["basicAssets"], "basicAssets");
    collect_slot_blobs("basic");
    write_memo_attachments_tx(*db_, id, "basic", assets);
  }
  if (request.contains("detailAssets") && !request["detailAssets"].is_null()) {
    const auto assets =
        parse_memo_assets(request["detailAssets"], "detailAssets");
    collect_slot_blobs("detail");
    write_memo_attachments_tx(*db_, id, "detail", assets);
  }
  sync_memo_tags_tx(*db_, id, basic_md, detail_md);

  const std::string combined = combine_memo_markdown(basic_md, detail_md);
  upsert_fts_row(*db_, "memo", id, std::nullopt, std::nullopt, combined);
  sync_wikilinks_for_source(*db_, "memo", id, std::nullopt, combined);
  sync_embedded_tasks_for_source(*db_, "memo", id, std::nullopt, std::nullopt,
                                 combined, ts);
  std::vector<std::filesystem::path> deferred_unlinks;
  if (!replaced_blobs.empty()) {
    blobs_.reclaim_candidates(*db_, replaced_blobs, &deferred_unlinks);
  }
  tx.commit();
  BlobStore::remove_deferred_unlinks(deferred_unlinks);

  return get_memo(json{{"id", id}});
}

json Workspace::delete_memo(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid memo id");
  Transaction tx(*db_);
  const int64_t ts = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, ts);
  std::vector<std::string> candidate_blobs;
  {
    Statement s(*db_, "SELECT DISTINCT blob_sha256 FROM memo_attachments WHERE memo_id = ?;");
    s.bind_text_static(1, id);
    while (s.step_row()) candidate_blobs.push_back(s.column_text(0));
  }
  {
    Statement d(*db_, "DELETE FROM memo_attachments WHERE memo_id = ?;");
    d.bind_text_static(1, id);
    d.step_done();
  }
  {
    Statement d(*db_, "DELETE FROM memo_tags WHERE memo_id = ?;");
    d.bind_text_static(1, id);
    d.step_done();
  }
  Statement del(
      *db_,
      "UPDATE memos SET deleted_at = ?, updated_at = ?, hlc = ?, local_seq = ? "
      "WHERE id = ?;");
  del.bind_int64(1, ts);
  del.bind_int64(2, ts);
  del.bind_text_static(3, stamp.hlc);
  del.bind_int64(4, stamp.local_seq);
  del.bind_text_static(5, id);
  del.step_done();

  delete_fts_row(*db_, "memo", id);
  delete_wikilinks_for_source(*db_, "memo", id);
  delete_embedded_tasks_for_source(*db_, "memo", id);
  std::vector<std::filesystem::path> deferred_unlinks;
  blobs_.reclaim_candidates(*db_, candidate_blobs, &deferred_unlinks);
  tx.commit();
  BlobStore::remove_deferred_unlinks(deferred_unlinks);
  return json{{"deleted", true}, {"id", id}};
}

// Promotes a Memo into a clean first-class 'paged' note document (strictly
// is_note_page = 0, eliminating the old shadow-doc invariant bug!) with zero
// blob duplication.
json Workspace::promote_memo_to_note(const json& request) {
  require_writable();
  const std::string memo_id = require_string_field(request, "id");
  if (!safe_id(memo_id)) throw CoreError("bad_request", "Invalid memo id");
  const auto folder_opt = optional_string_field(request, "folderId");
  std::optional<std::string> folder_id;
  if (folder_opt && !folder_opt->empty()) {
    if (!safe_id(*folder_opt) || !find_folder(*folder_opt)) {
      throw CoreError("folder_not_found", "Folder not found");
    }
    folder_id = *folder_opt;
  }
  const bool remove_memo = optional_bool_field(request, "deleteMemo", false);

  Statement sel(
      *db_,
      "SELECT basic_markdown, detail_markdown FROM memos "
      "WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
  sel.bind_text_static(1, memo_id);
  if (!sel.step_row()) throw CoreError("memo_not_found", "Memo not found");
  const std::string basic_md = sel.column_text(0);
  const std::string detail_md = sel.column_text(1);
  const std::string combined = combine_memo_markdown(basic_md, detail_md);
  const std::string title = validate_title(
      optional_string_field(request, "title")
          .value_or(derive_memo_title(basic_md, detail_md)));

  // Collect memo attachments (referenced directly by SHA-256 — zero copy!).
  struct AttRow {
    std::string sha256;
    std::string name;
    std::string mime;
    int64_t size = 0;
    bool is_image = false;
  };
  std::vector<AttRow> atts;
  {
    Statement a(*db_,
                "SELECT blob_sha256, name, mime, size, is_image "
                "FROM memo_attachments WHERE memo_id = ? "
                "ORDER BY CASE slot WHEN 'basic' THEN 0 ELSE 1 END, sort_order ASC;");
    a.bind_text_static(1, memo_id);
    while (a.step_row()) {
      atts.push_back(AttRow{a.column_text(0), a.column_text(1),
                            a.column_text(2), a.column_int64(3),
                            a.column_int(4) != 0});
    }
  }

  Transaction tx(*db_);
  const json summary = create_document_rows_in_tx(
      *db_, sync_, json{{"title", title}, {"kind", "paged"}}, folder_id);
  const std::string doc_id = summary["id"].get<std::string>();

  // Locate the initial page & layer created by create_document_rows_in_tx.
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

  const int64_t ts = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, ts);

  // Place memo markdown as an editable TextElement card on Layer 1.
  int elem_index = 0;
  if (!combined.empty()) {
    const std::string text_eid = new_uuidv7();
    const json text_data = {{"id", text_eid},
                            {"type", "text"},
                            {"x", 48.0},
                            {"y", 48.0},
                            {"w", 500.0},
                            {"h", 340.0},
                            {"markdown", combined},
                            {"fontSize", 16.0},
                            {"lineHeight", 1.5},
                            {"color", "#2B2A27"},
                            {"align", "left"},
                            {"opacity", 1.0}};
    insert_element_in_tx(*db_, doc_id, page_id,
                         json{{"id", text_eid},
                              {"layerId", layer_id},
                              {"index", elem_index++},
                              {"data", text_data}},
                         stamp, ts);
    upsert_fts_row(*db_, "element_text", text_eid, doc_id, 0, combined);
    sync_wikilinks_for_source(*db_, "element_text", text_eid, doc_id, combined);
    sync_embedded_tasks_for_source(*db_, "element_text", text_eid, doc_id, 0,
                                   combined, ts);
  }

  // Place any memo images/attachments onto Layer 1.
  double cur_y = 420.0;
  for (size_t i = 0; i < atts.size(); ++i) {
    const auto& att = atts[i];
    const std::string eid = new_uuidv7();
    json data = att.is_image
                    ? json{{"id", eid},
                           {"type", "image"},
                           {"x", 48.0},
                           {"y", cur_y},
                           {"w", 320.0},
                           {"h", 220.0},
                           {"assetId", att.sha256},
                           {"mime", att.mime}}
                    : json{{"id", eid},
                           {"type", "attachment"},
                           {"x", 48.0},
                           {"y", cur_y},
                           {"w", 280.0},
                           {"h", 56.0},
                           {"assetId", att.sha256},
                           {"name", att.name},
                           {"mime", att.mime},
                           {"size", att.size}};
    cur_y += att.is_image ? 240.0 : 72.0;
    insert_element_in_tx(
        *db_, doc_id, page_id,
        json{{"id", eid},
             {"layerId", layer_id},
             {"index", elem_index++},
             {"data", data}},
        stamp, ts);
    if (!att.is_image && !att.name.empty()) {
      upsert_fts_row(*db_, "element_text", eid, doc_id, 0, att.name);
    }
  }

  if (remove_memo) {
    Statement d1(*db_, "DELETE FROM memo_attachments WHERE memo_id = ?;");
    d1.bind_text_static(1, memo_id);
    d1.step_done();
    Statement d2(*db_, "DELETE FROM memo_tags WHERE memo_id = ?;");
    d2.bind_text_static(1, memo_id);
    d2.step_done();
    Statement d3(
        *db_,
        "UPDATE memos SET deleted_at = ?, updated_at = ?, hlc = ?, local_seq = ? "
        "WHERE id = ?;");
    d3.bind_int64(1, ts);
    d3.bind_int64(2, ts);
    d3.bind_text_static(3, stamp.hlc);
    d3.bind_int64(4, stamp.local_seq);
    d3.bind_text_static(5, memo_id);
    d3.step_done();
    delete_fts_row(*db_, "memo", memo_id);
    delete_wikilinks_for_source(*db_, "memo", memo_id);
    delete_embedded_tasks_for_source(*db_, "memo", memo_id);
  }

  tx.commit();
  return json{{"document", summary}};
}

// ---------------------------------------------------------------------------
// Backlinks (O(log N) via wikilinks + source_doc_id indexes!)
// ---------------------------------------------------------------------------

json Workspace::list_document_backlinks(const json& request) {
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
  const auto page_index = optional_int64_field(request, "pageIndex");
  const int64_t limit = int64_field(request, "limit", 50, 1, 200);

  // 1. Direct memos linked via source_doc_id.
  json memos = json::array();
  std::unordered_set<std::string> seen_memos;
  int64_t total_memos = 0;
  {
    Statement stmt(
        *db_,
        "SELECT id, basic_markdown, detail_markdown, source_ref_json, pinned, "
        "created_at, updated_at FROM memos "
        "WHERE deleted_at IS NULL AND source_doc_id = ? "
        "ORDER BY pinned DESC, updated_at DESC;");
    stmt.bind_text_static(1, doc_id);
    while (stmt.step_row()) {
      if (total_memos >= limit) break;
      if (page_index) {
        const std::string sr_raw =
            stmt.is_null(3) ? std::string() : stmt.column_text(3);
        const json sr = sr_raw.empty() ? json(nullptr)
                                       : json::parse(sr_raw, nullptr, false);
        if (!sr.is_object() || !sr.contains("pageIndex") ||
            !sr["pageIndex"].is_number_integer() ||
            sr["pageIndex"].get<int64_t>() != *page_index) {
          continue;
        }
      }
      json m = build_memo_json(*db_, stmt);
      seen_memos.insert(m["id"].get<std::string>());
      memos.push_back(std::move(m));
      ++total_memos;
    }
  }

  // 2. Direct todos linked via source_doc_id.
  json todos = json::array();
  int64_t total_todos = 0;
  {
    Statement stmt(
        *db_,
        "SELECT id, list_id, title, completed, completed_at, important, "
        "my_day_date, due_date, note, steps_json, sort_order, created_at, "
        "updated_at, source_ref_json, recurrence_json "
        "FROM todo_items WHERE deleted_at IS NULL AND source_doc_id = ? "
        "ORDER BY completed ASC, updated_at DESC;");
    stmt.bind_text_static(1, doc_id);
    while (stmt.step_row()) {
      if (total_todos >= limit) break;
      json t = todo_item_from_stmt(stmt);
      if (page_index) {
        if (!t["sourceRef"].is_object() ||
            !t["sourceRef"].contains("pageIndex") ||
            t["sourceRef"]["pageIndex"].get<int64_t>() != *page_index) {
          continue;
        }
      }
      todos.push_back(std::move(t));
      ++total_todos;
    }
  }

  // 3. Wiki-Link mentions (`[[Doc Title]]`) in O(log N) via `wikilinks` table!
  json mentioning_documents = json::array();
  int64_t total_mentions = 0;
  if (!page_index) {
    std::string title_norm;
    if (auto override_title = optional_string_field(request, "pageTitle");
        override_title && !override_title->empty()) {
      if (override_title->find('\0') != std::string::npos ||
          !is_valid_utf8(*override_title)) {
        throw CoreError("bad_request", "Invalid UTF-8 in pageTitle");
      }
      title_norm = normalize_wikilink_target(*override_title);
    } else {
      Statement t(*db_,
                  "SELECT title FROM documents WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
      t.bind_text_static(1, doc_id);
      if (t.step_row()) {
        title_norm = trim(t.column_text(0));
        for (char& c : title_norm) {
          if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
        }
      }
    }
    std::optional<std::string> exclude_outline_page_id;
    if (auto excl = optional_string_field(request, "excludeOutlinePageId");
        excl && !excl->empty()) {
      if (!safe_id(*excl)) {
        throw CoreError("bad_request", "Invalid excludeOutlinePageId");
      }
      exclude_outline_page_id = *excl;
    }
    if (!title_norm.empty()) {
      const bool has_outline_pages = table_exists(*db_, "outline_pages");
      std::string dsql;
      if (has_outline_pages) {
        dsql =
            "SELECT DISTINCT d.id, d.title, d.kind, d.updated_at, "
            "CASE WHEN w.source_kind = 'outline_page' THEN w.source_id ELSE NULL END, "
            "CASE WHEN w.source_kind = 'outline_page' THEN COALESCE(op.title, '') ELSE '' END "
            "FROM wikilinks w "
            "JOIN documents d ON d.id = w.source_doc_id "
            "LEFT JOIN outline_pages op ON w.source_kind = 'outline_page' AND op.id = w.source_id "
            "WHERE w.target_title_norm = ? AND w.source_doc_id IS NOT NULL "
            "  AND (w.source_doc_id != ? OR w.source_kind = 'outline_page') "
            "  AND d.deleted_at IS NULL AND d.trashed_at IS NULL "
            "  AND (w.source_kind != 'outline_page' OR (op.deleted_at IS NULL AND op.trashed_at IS NULL AND op.is_template = 0)) ";
        if (exclude_outline_page_id) {
          dsql += "  AND NOT (w.source_kind = 'outline_page' AND w.source_id = ?) ";
        }
        dsql += "ORDER BY d.updated_at DESC LIMIT ?;";
      } else {
        dsql =
            "SELECT DISTINCT d.id, d.title, d.kind, d.updated_at, NULL, '' "
            "FROM wikilinks w JOIN documents d ON d.id = w.source_doc_id "
            "WHERE w.target_title_norm = ? AND w.source_doc_id IS NOT NULL "
            "  AND w.source_doc_id != ? AND d.deleted_at IS NULL "
            "  AND d.trashed_at IS NULL "
            "ORDER BY d.updated_at DESC LIMIT ?;";
      }
      Statement dstmt(*db_, dsql.c_str());
      int bind_idx = 1;
      dstmt.bind_text_static(bind_idx++, title_norm);
      dstmt.bind_text_static(bind_idx++, doc_id);
      if (has_outline_pages && exclude_outline_page_id) {
        dstmt.bind_text_static(bind_idx++, *exclude_outline_page_id);
      }
      dstmt.bind_int64(bind_idx++, limit);
      while (dstmt.step_row()) {
        json entry{
            {"id", dstmt.column_text(0)},
            {"title", truncate_utf8(sanitize_utf8(dstmt.column_text(1)), 120)},
            {"kind", dstmt.column_text(2)},
            {"updatedAt", dstmt.column_int64(3)},
        };
        if (!dstmt.is_null(4)) {
          entry["outlinePageId"] = dstmt.column_text(4);
          entry["outlinePageTitle"] =
              truncate_utf8(sanitize_utf8(dstmt.column_text(5)), 120);
        }
        mentioning_documents.push_back(std::move(entry));
        ++total_mentions;
      }

      Statement mstmt(
          *db_,
          "SELECT DISTINCT m.id, m.basic_markdown, m.detail_markdown, "
          "m.source_ref_json, m.pinned, m.created_at, m.updated_at "
          "FROM wikilinks w JOIN memos m ON m.id = w.source_id "
          "WHERE w.source_kind = 'memo' AND w.target_title_norm = ? "
          "  AND m.deleted_at IS NULL "
          "ORDER BY m.pinned DESC, m.updated_at DESC LIMIT ?;");
      mstmt.bind_text_static(1, title_norm);
      mstmt.bind_int64(2, limit);
      while (mstmt.step_row()) {
        const std::string mid = mstmt.column_text(0);
        if (seen_memos.insert(mid).second) {
          memos.push_back(build_memo_json(*db_, mstmt));
          ++total_memos;
        }
      }
    }
  }

  return json{
      {"memos", std::move(memos)},
      {"todos", std::move(todos)},
      {"mentioningDocuments", std::move(mentioning_documents)},
      {"totalMemos", total_memos},
      {"totalTodos", total_todos},
      {"totalMentions", total_mentions},
  };
}

// ---------------------------------------------------------------------------
// Native Read-Only Embedded Tasks Harvester (O(1) query, ZERO last_opened mutation!)
// ---------------------------------------------------------------------------

json Workspace::harvest_embedded_tasks(const json& request) {
  const bool include_completed =
      optional_bool_field(request, "includeCompleted", false);
  const int64_t limit = int64_field(request, "limit", 200, 1, 1000);

  const bool has_outline_pages = table_exists(*db_, "outline_pages");
  std::string sql =
      has_outline_pages
          ? "SELECT t.source_kind, t.source_id, t.document_id, t.page_index, "
            "t.task_index, t.title, t.completed, t.updated_at, "
            "COALESCE(d.title, ''), "
            "CASE WHEN t.source_kind = 'outline_page' THEN COALESCE(op.title, '') ELSE '' END "
            "FROM embedded_tasks t "
            "LEFT JOIN documents d ON d.id = t.document_id "
            "LEFT JOIN outline_pages op ON t.source_kind = 'outline_page' AND op.id = t.source_id "
            "WHERE (t.document_id IS NULL OR (d.deleted_at IS NULL AND d.trashed_at IS NULL)) "
            "  AND (t.source_kind != 'outline_page' OR (op.deleted_at IS NULL AND op.trashed_at IS NULL AND op.is_template = 0))"
          : "SELECT t.source_kind, t.source_id, t.document_id, t.page_index, "
            "t.task_index, t.title, t.completed, t.updated_at, "
            "COALESCE(d.title, ''), '' "
            "FROM embedded_tasks t "
            "LEFT JOIN documents d ON d.id = t.document_id "
            "WHERE (t.document_id IS NULL OR (d.deleted_at IS NULL AND d.trashed_at IS NULL))";
  if (!include_completed) sql += " AND t.completed = 0";
  sql += " ORDER BY t.completed ASC, t.updated_at DESC, t.task_index ASC LIMIT ?;";

  Statement stmt(*db_, sql.c_str());
  stmt.bind_int64(1, limit);
  json items = json::array();
  while (stmt.step_row()) {
    const std::string skind = stmt.column_text(0);
    const std::string sid = stmt.column_text(1);
    json item{
        {"sourceKind", skind},
        {"sourceId", sid},
        {"documentId",
         stmt.is_null(2) ? json(nullptr) : json(stmt.column_text(2))},
        {"pageIndex",
         stmt.is_null(3) ? json(nullptr) : json(stmt.column_int(3))},
        {"taskIndex", stmt.column_int(4)},
        {"title", stmt.column_text(5)},
        {"completed", stmt.column_int(6) != 0},
        {"updatedAt", stmt.column_int64(7)},
        {"documentTitle", stmt.column_text(8)},
    };
    if (skind == "outline_page") {
      item["outlinePageId"] = sid;
      item["outlinePageTitle"] = stmt.column_text(9);
    }
    items.push_back(std::move(item));
  }
  return json{{"items", std::move(items)}};
}

}  // namespace meowo
