#include "workspace.h"

#include "blob_store.h"
#include "common/error.h"
#include "common/platform_fs.h"
#include "common/sha256.h"
#include "common/sync_clock.h"
#include "common/util.h"
#include "workspace_schema.h"

#include <algorithm>
#include <cctype>
#include <fstream>
#include <functional>
#include <map>
#include <set>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace fs = std::filesystem;

namespace meowo {

namespace {

constexpr size_t kMaxOutlineTitleBytes = 300;
constexpr size_t kMaxOutlineIconBytes = 64;
constexpr size_t kMaxOutlineCoverBytes = 4096;
constexpr size_t kMaxOutlineMarkdownBytes = 2ull * 1024ull * 1024ull;
constexpr int kMaxOutlineTreeImportDepth = 16;
constexpr int kMaxOutlineTreeDepth = 256;
constexpr size_t kMaxOutlineTreeImportFiles = 2000;
constexpr std::string_view kBlobScheme = "meowo-blob://";

bool path_within_root(const fs::path& candidate, const fs::path& root) {
  std::error_code ec1;
  std::error_code ec2;
  const fs::path canon_root = fs::weakly_canonical(root, ec1);
  const fs::path canon_cand = fs::weakly_canonical(candidate, ec2);
  if (ec1 || ec2) return false;
  auto r_it = canon_root.begin();
  auto c_it = canon_cand.begin();
  for (; r_it != canon_root.end(); ++r_it, ++c_it) {
    if (c_it == canon_cand.end() || *r_it != *c_it) return false;
  }
  return true;
}

void ensure_real_dir_no_symlink(const fs::path& dir, const char* err_code) {
  if (dir.empty()) return;
  std::error_code ec;
  const fs::file_status st = fs::symlink_status(dir, ec);
  if (!ec && st.type() != fs::file_type::not_found) {
    if (st.type() == fs::file_type::symlink ||
        st.type() != fs::file_type::directory) {
      throw CoreError("invalid_path",
                      "Export directory cannot be a symlink or non-directory");
    }
    return;
  }
  const fs::path parent = dir.parent_path();
  if (!parent.empty() && parent != dir) {
    ensure_real_dir_no_symlink(parent, err_code);
  }
  ec.clear();
  if (!fs::create_directory(dir, ec) && ec) {
    const fs::file_status post = fs::symlink_status(dir, ec);
    if (ec || post.type() != fs::file_type::directory) {
      throw CoreError(err_code, "Unable to create directory");
    }
  }
}

bool has_symlink_along_relative_path(const fs::path& base_dir,
                                     const fs::path& rel_path) {
  fs::path probe = base_dir;
  for (const auto& part : rel_path) {
    const std::string s = part.string();
    if (s.empty() || s == ".") continue;
    probe /= part;
    std::error_code ec;
    const fs::file_status st = fs::symlink_status(probe, ec);
    if (!ec && st.type() == fs::file_type::symlink) return true;
  }
  return false;
}

std::string fold_ascii_lower(std::string_view s) {
  std::string out(s);
  for (char& c : out) {
    if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
  }
  return out;
}

bool is_outline_document(Database& db, const std::string& doc_id,
                         std::string* title_out = nullptr) {
  Statement stmt(
      db,
      "SELECT kind, title FROM documents "
      "WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
  stmt.bind_text_static(1, doc_id);
  if (!stmt.step_row()) {
    throw CoreError("document_not_found", "Document not found");
  }
  if (stmt.column_text_view(0) != "outline") {
    return false;
  }
  if (title_out) *title_out = stmt.column_text(1);
  return true;
}

void require_outline_document(Database& db, const std::string& doc_id,
                              std::string* title_out = nullptr) {
  if (!is_outline_document(db, doc_id, title_out)) {
    throw CoreError("bad_request", "Document is not an outline notebook");
  }
}

std::string validate_outline_title(const std::string& raw) {
  if (raw.find('\0') != std::string::npos || !is_valid_utf8(raw)) {
    throw CoreError("bad_request", "Invalid UTF-8 in outline page title");
  }
  std::string out = trim(raw);
  if (out.size() > kMaxOutlineTitleBytes) {
    out = truncate_utf8(out, kMaxOutlineTitleBytes);
  }
  return out;
}

std::string validate_outline_icon(const std::string& raw) {
  if (raw.find('\0') != std::string::npos || !is_valid_utf8(raw)) {
    throw CoreError("bad_request", "Invalid UTF-8 in outline page icon");
  }
  std::string out = trim(raw);
  if (out.size() > kMaxOutlineIconBytes) {
    throw CoreError("bad_request", "Outline page icon exceeds maximum length");
  }
  return out;
}

std::optional<std::string> validate_outline_cover(
    const std::optional<std::string>& raw) {
  if (!raw || raw->empty()) return std::nullopt;
  if (raw->find('\0') != std::string::npos || !is_valid_utf8(*raw) ||
      raw->size() > kMaxOutlineCoverBytes) {
    throw CoreError("bad_request", "Invalid outline page coverJson");
  }
  const json parsed = json::parse(raw->begin(), raw->end(), nullptr, false);
  if (parsed.is_discarded() || !parsed.is_object()) {
    throw CoreError("bad_request", "coverJson must be a valid JSON object");
  }
  return *raw;
}

std::string validate_outline_markdown(const std::string& raw) {
  if (raw.find('\0') != std::string::npos || !is_valid_utf8(raw)) {
    throw CoreError("bad_request", "Invalid UTF-8 in outline page content");
  }
  if (raw.size() > kMaxOutlineMarkdownBytes) {
    throw CoreError("bad_request", "Outline page content exceeds 2 MiB limit");
  }
  return raw;
}

bool is_hex64_lower(std::string_view sv) {
  if (sv.size() != 64) return false;
  for (char c : sv) {
    if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
  }
  return true;
}

}  // namespace

namespace {

uint32_t decode_utf8_cp(std::string_view s, size_t& i) {
  const unsigned char c0 = static_cast<unsigned char>(s[i]);
  if (c0 < 0x80u) {
    ++i;
    return c0;
  }
  if ((c0 & 0xE0u) == 0xC0u && i + 1 < s.size()) {
    const unsigned char c1 = static_cast<unsigned char>(s[i + 1]);
    if ((c1 & 0xC0u) == 0x80u) {
      i += 2;
      return ((c0 & 0x1Fu) << 6) | (c1 & 0x3Fu);
    }
  }
  if ((c0 & 0xF0u) == 0xE0u && i + 2 < s.size()) {
    const unsigned char c1 = static_cast<unsigned char>(s[i + 1]);
    const unsigned char c2 = static_cast<unsigned char>(s[i + 2]);
    if ((c1 & 0xC0u) == 0x80u && (c2 & 0xC0u) == 0x80u) {
      i += 3;
      return ((c0 & 0x0Fu) << 12) | ((c1 & 0x3Fu) << 6) | (c2 & 0x3Fu);
    }
  }
  if ((c0 & 0xF8u) == 0xF0u && i + 3 < s.size()) {
    const unsigned char c1 = static_cast<unsigned char>(s[i + 1]);
    const unsigned char c2 = static_cast<unsigned char>(s[i + 2]);
    const unsigned char c3 = static_cast<unsigned char>(s[i + 3]);
    if ((c1 & 0xC0u) == 0x80u && (c2 & 0xC0u) == 0x80u &&
        (c3 & 0xC0u) == 0x80u) {
      i += 4;
      return ((c0 & 0x07u) << 18) | ((c1 & 0x3Fu) << 12) |
             ((c2 & 0x3Fu) << 6) | (c3 & 0x3Fu);
    }
  }
  ++i;
  return 0xFFFDu;
}

bool is_cjk_word_cp(uint32_t cp) {
  return (cp >= 0x3040u && cp <= 0x30FFu) ||
         (cp >= 0x3400u && cp <= 0x4DBFu) ||
         (cp >= 0x4E00u && cp <= 0x9FFFu) ||
         (cp >= 0xF900u && cp <= 0xFAFFu) ||
         (cp >= 0xAC00u && cp <= 0xD7AFu);
}

bool is_digit_cp(uint32_t cp) {
  return (cp >= '0' && cp <= '9') || (cp >= 0xFF10u && cp <= 0xFF19u);
}

bool is_latin_word_cp(uint32_t cp) {
  return (cp >= 'A' && cp <= 'Z') || (cp >= 'a' && cp <= 'z') ||
         (cp >= '0' && cp <= '9') ||
         (cp >= 0x00C0u && cp <= 0x024Fu) ||
         (cp >= 0x0400u && cp <= 0x04FFu) ||
         (cp >= 0xFF10u && cp <= 0xFF19u) ||
         (cp >= 0xFF21u && cp <= 0xFF3Au) ||
         (cp >= 0xFF41u && cp <= 0xFF5Au);
}

bool is_word_joiner_cp(uint32_t cp) {
  return cp == '\'' || cp == 0x2019u || cp == '_' || cp == '-';
}

bool starts_with_url_scheme_ci(std::string_view sv, size_t pos) {
  const auto match_ci = [&](std::string_view prefix) {
    if (pos + prefix.size() > sv.size()) return false;
    for (size_t k = 0; k < prefix.size(); ++k) {
      if (std::tolower(static_cast<unsigned char>(sv[pos + k])) != prefix[k]) {
        return false;
      }
    }
    return true;
  };
  return match_ci("https://") || match_ci("http://") || match_ci("mailto:");
}

std::string_view strip_leading_block_prefix(std::string_view line) {
  while (!line.empty() && (line.front() == ' ' || line.front() == '\t')) {
    line.remove_prefix(1);
  }
  while (!line.empty() && line.front() == '>') {
    line.remove_prefix(1);
    while (!line.empty() && (line.front() == ' ' || line.front() == '\t')) {
      line.remove_prefix(1);
    }
  }
  // ATX heading prefix (# .. ###### ).
  if (!line.empty() && line.front() == '#') {
    size_t h = 0;
    while (h < line.size() && h < 6 && line[h] == '#') ++h;
    if (h == line.size() || line[h] == ' ' || line[h] == '\t') {
      line.remove_prefix(h);
      while (!line.empty() && (line.front() == ' ' || line.front() == '\t')) {
        line.remove_prefix(1);
      }
      return line;
    }
  }
  // Task list or bullet list (- [x] , - [ ] , - , * , + ).
  if (line.size() >= 2 &&
      (line[0] == '-' || line[0] == '*' || line[0] == '+') &&
      (line[1] == ' ' || line[1] == '\t')) {
    line.remove_prefix(2);
    while (!line.empty() && (line.front() == ' ' || line.front() == '\t')) {
      line.remove_prefix(1);
    }
    if (line.size() >= 3 && line[0] == '[' &&
        (line[1] == ' ' || line[1] == 'x' || line[1] == 'X') &&
        line[2] == ']') {
      line.remove_prefix(3);
      while (!line.empty() && (line.front() == ' ' || line.front() == '\t')) {
        line.remove_prefix(1);
      }
    }
    return line;
  }
  // Numeric ordered list (1. , 12) ) or single-letter alpha list (a. , A. ).
  size_t d = 0;
  while (d < line.size() && d < 9 &&
         std::isdigit(static_cast<unsigned char>(line[d]))) {
    ++d;
  }
  if (d > 0 && d + 1 < line.size() && (line[d] == '.' || line[d] == ')') &&
      (line[d + 1] == ' ' || line[d + 1] == '\t')) {
    line.remove_prefix(d + 2);
    return line;
  }
  if (line.size() >= 3 &&
      std::isalpha(static_cast<unsigned char>(line[0])) &&
      line[1] == '.' && (line[2] == ' ' || line[2] == '\t')) {
    line.remove_prefix(3);
    return line;
  }
  return line;
}

std::string strip_outline_markdown_for_words(std::string_view md) {
  std::string out;
  out.reserve(md.size());
  bool in_code_fence = false;
  bool in_math_block = false;
  bool in_embed = false;
  size_t pos = 0;
  while (pos < md.size()) {
    size_t nl = md.find('\n', pos);
    const size_t line_end = (nl == std::string_view::npos) ? md.size() : nl;
    std::string_view line = md.substr(pos, line_end - pos);
    if (!line.empty() && line.back() == '\r') line.remove_suffix(1);
    pos = (nl == std::string_view::npos) ? md.size() : nl + 1;

    std::string_view trimmed = line;
    while (!trimmed.empty() && (trimmed.front() == ' ' || trimmed.front() == '\t')) {
      trimmed.remove_prefix(1);
    }
    while (!trimmed.empty() && (trimmed.back() == ' ' || trimmed.back() == '\t')) {
      trimmed.remove_suffix(1);
    }

    if (in_code_fence) {
      if (trimmed.rfind("```", 0) == 0 || trimmed.rfind("~~~", 0) == 0) {
        in_code_fence = false;
        continue;
      }
      out.append(line);
      out.push_back('\n');
      continue;
    }
    if (in_math_block) {
      if (trimmed == "$$") {
        in_math_block = false;
        continue;
      }
      // Strip LaTeX commands inside math blocks.
      for (size_t i = 0; i < line.size();) {
        if (line[i] == '\\' && i + 1 < line.size() &&
            std::isalpha(static_cast<unsigned char>(line[i + 1]))) {
          ++i;
          size_t cmd_start = i;
          while (i < line.size() &&
                 std::isalpha(static_cast<unsigned char>(line[i]))) {
            ++i;
          }
          std::string_view cmd = line.substr(cmd_start, i - cmd_start);
          if ((cmd == "begin" || cmd == "end") && i < line.size() &&
              line[i] == '{') {
            const size_t close = line.find('}', i + 1);
            if (close != std::string_view::npos) i = close + 1;
          }
          out.push_back(' ');
        } else {
          out.push_back(line[i++]);
        }
      }
      out.push_back('\n');
      continue;
    }
    if (in_embed) {
      if (trimmed == ":::") in_embed = false;
      continue;
    }
    if (trimmed.rfind("```", 0) == 0 || trimmed.rfind("~~~", 0) == 0) {
      in_code_fence = true;
      continue;
    }
    if (trimmed == "$$") {
      in_math_block = true;
      continue;
    }
    if (trimmed == "[TOC]" || trimmed == "[toc]" ||
        trimmed.rfind("[attachment:", 0) == 0) {
      continue;
    }
    if (trimmed.rfind(":::embed", 0) == 0) {
      in_embed = true;
      continue;
    }
    if (trimmed.rfind(":::", 0) == 0 || trimmed.rfind("+++", 0) == 0) {
      if (trimmed.rfind("+++", 0) == 0 && trimmed.size() > 3) {
        out.append(trimmed.substr(3));
        out.push_back('\n');
      }
      continue;
    }
    // Skip horizontal rules (---, ***, ___).
    if (trimmed.size() >= 3 &&
        (trimmed.find_first_not_of('-') == std::string_view::npos ||
         trimmed.find_first_not_of('*') == std::string_view::npos ||
         trimmed.find_first_not_of('_') == std::string_view::npos)) {
      continue;
    }

    line = strip_leading_block_prefix(line);

    // Inline strip: images/links URLs, wiki-link targets, autolinks, bare URLs,
    // HTML tags, LaTeX \cmds, and inline formatting delimiters.
    for (size_t i = 0; i < line.size();) {
      if (line[i] == '[' && i + 1 < line.size() && line[i + 1] == '[') {
        const size_t close = line.find("]]", i + 2);
        if (close != std::string_view::npos) {
          std::string_view inner = line.substr(i + 2, close - (i + 2));
          const size_t bar = inner.find('|');
          out.push_back(' ');
          out.append(bar == std::string_view::npos ? inner : inner.substr(bar + 1));
          out.push_back(' ');
          i = close + 2;
          continue;
        }
      }
      if ((line[i] == '!' && i + 1 < line.size() && line[i + 1] == '[') ||
          line[i] == '[') {
        const size_t open_b = (line[i] == '!') ? i + 1 : i;
        const size_t close_b = line.find(']', open_b + 1);
        if (close_b != std::string_view::npos && close_b + 1 < line.size() &&
            line[close_b + 1] == '(') {
          int depth = 1;
          size_t j = close_b + 2;
          while (j < line.size() && depth > 0) {
            if (line[j] == '(') ++depth;
            else if (line[j] == ')') --depth;
            ++j;
          }
          if (depth == 0) {
            out.push_back(' ');
            out.append(line.substr(open_b + 1, close_b - (open_b + 1)));
            out.push_back(' ');
            i = j;
            continue;
          }
        }
      }
      if (line[i] == '<' && starts_with_url_scheme_ci(line, i + 1)) {
        const size_t close = line.find('>', i + 1);
        if (close != std::string_view::npos) {
          out.append(" u ");
          i = close + 1;
          continue;
        }
      }
      if (starts_with_url_scheme_ci(line, i)) {
        size_t j = i;
        while (j < line.size() &&
               !std::isspace(static_cast<unsigned char>(line[j])) &&
               line[j] != '<' && line[j] != '>' && line[j] != '(' &&
               line[j] != ')') {
          ++j;
        }
        out.append(" u ");
        i = j;
        continue;
      }
      if (line[i] == '<' && i + 1 < line.size() &&
          (std::isalpha(static_cast<unsigned char>(line[i + 1])) ||
           line[i + 1] == '/')) {
        const size_t close = line.find('>', i + 1);
        if (close != std::string_view::npos) {
          out.push_back(' ');
          i = close + 1;
          continue;
        }
      }
      if (line[i] == '\\' && i + 1 < line.size()) {
        if (std::isalpha(static_cast<unsigned char>(line[i + 1]))) {
          ++i;
          size_t cmd_start = i;
          while (i < line.size() &&
                 std::isalpha(static_cast<unsigned char>(line[i]))) {
            ++i;
          }
          std::string_view cmd = line.substr(cmd_start, i - cmd_start);
          if ((cmd == "begin" || cmd == "end") && i < line.size() &&
              line[i] == '{') {
            const size_t close = line.find('}', i + 1);
            if (close != std::string_view::npos) i = close + 1;
          }
          out.push_back(' ');
          continue;
        }
        if (std::ispunct(static_cast<unsigned char>(line[i + 1]))) {
          out.push_back(line[i + 1]);
          i += 2;
          continue;
        }
      }
      if (i + 1 < line.size() &&
          ((line[i] == '*' && line[i + 1] == '*') ||
           (line[i] == '~' && line[i + 1] == '~') ||
           (line[i] == '=' && line[i + 1] == '=') ||
           (line[i] == '_' && line[i + 1] == '_'))) {
        i += 2;
        continue;
      }
      if (line[i] == '`' || line[i] == '*') {
        ++i;
        continue;
      }
      out.push_back(line[i++]);
    }
    out.push_back('\n');
  }
  return out;
}

}  // namespace

int count_outline_words(std::string_view md) {
  const std::string text = strip_outline_markdown_for_words(md);
  int words = 0;
  bool in_word = false;
  for (size_t i = 0; i < text.size();) {
    const uint32_t cp = decode_utf8_cp(text, i);
    if (is_cjk_word_cp(cp)) {
      ++words;
      in_word = false;
    } else if (is_latin_word_cp(cp)) {
      if (!in_word) {
        ++words;
        in_word = true;
      }
    } else if (in_word && is_word_joiner_cp(cp)) {
      // Only bridge within a Latin word if followed by another Latin word char.
      size_t peek = i;
      if (peek < text.size() && is_latin_word_cp(decode_utf8_cp(text, peek))) {
        continue;
      }
      in_word = false;
    } else if (in_word && (cp == '.' || cp == ',')) {
      // Keep decimals, grouped numbers, and dotted versions (e.g. 9.99, 1,000, v1.0.27) as 1 word.
      size_t peek = i;
      if (peek < text.size() && is_digit_cp(decode_utf8_cp(text, peek))) {
        continue;
      }
      in_word = false;
    } else {
      in_word = false;
    }
  }
  return words;
}

std::string make_outline_excerpt(std::string_view md) {
  std::string out;
  out.reserve(160);
  bool prev_space = true;
  for (size_t i = 0; i < md.size() && out.size() < 160;) {
    const unsigned char c = static_cast<unsigned char>(md[i]);
    if (c == '\r' || c == '\n' || c == '\t' || c == ' ') {
      if (!prev_space) {
        out.push_back(' ');
        prev_space = true;
      }
      ++i;
      continue;
    }
    if (c == '#' || c == '*' || c == '`' || c == '~') {
      ++i;
      continue;
    }
    out.push_back(static_cast<char>(c));
    prev_space = false;
    ++i;
  }
  return trim(truncate_utf8(out, 140));
}

void sync_outline_page_blobs(Database& db, const std::string& page_id,
                             const std::string& doc_id,
                             const std::string& markdown,
                             const std::optional<std::string>& cover_json) {
  Statement del(db, "DELETE FROM outline_page_blobs WHERE page_id = ?;");
  del.bind_text_static(1, page_id);
  del.step_done();

  std::set<std::pair<std::string, std::string>> refs;  // (sha256, kind)

  // Scan markdown for `meowo-blob://<64hex>`.
  size_t pos = 0;
  while ((pos = markdown.find(kBlobScheme, pos)) != std::string::npos) {
    const size_t sha_start = pos + kBlobScheme.size();
    if (sha_start + 64 <= markdown.size()) {
      const std::string_view cand(markdown.data() + sha_start, 64);
      if (is_hex64_lower(cand)) {
        // Distinguish image vs attachment by inspecting the enclosing link
        // `[...](meowo-blob://...)` on the same line.
        std::string bkind = "image";
        if (pos >= 2 && markdown[pos - 1] == '(' && markdown[pos - 2] == ']') {
          const size_t line_start = markdown.rfind('\n', pos - 2);
          const size_t search_from =
              (line_start == std::string::npos) ? 0 : line_start + 1;
          const size_t bracket = markdown.rfind('[', pos - 2);
          if (bracket != std::string::npos && bracket >= search_from) {
            const std::string_view label(markdown.data() + bracket,
                                         (pos - 2) - bracket + 1);
            if (label.rfind("[attachment:", 0) == 0) {
              bkind = "attachment";
            }
          }
        }
        refs.emplace(std::string(cand), std::move(bkind));
      }
    }
    pos = sha_start;
  }

  // Scan coverJson for `{ "type": "blob", "value": "<64hex>" }`.
  if (cover_json && !cover_json->empty()) {
    const json cov =
        json::parse(cover_json->begin(), cover_json->end(), nullptr, false);
    if (cov.is_object() && cov.value("type", "") == "blob" &&
        cov.contains("value") && cov["value"].is_string()) {
      const std::string sha = cov["value"].get<std::string>();
      if (is_hex64_lower(sha)) refs.emplace(sha, "cover");
    }
  }

  if (refs.empty()) return;

  Statement exists_blob(db, "SELECT 1 FROM blobs WHERE sha256 = ? LIMIT 1;");
  Statement ins(
      db,
      "INSERT OR IGNORE INTO outline_page_blobs(page_id, document_id, "
      "blob_sha256, kind) VALUES(?, ?, ?, ?);");
  for (const auto& [sha, kind] : refs) {
    exists_blob.reset();
    exists_blob.bind_text_static(1, sha);
    if (!exists_blob.step_row()) continue;
    ins.reset();
    ins.bind_text_static(1, page_id);
    ins.bind_text_static(2, doc_id);
    ins.bind_text_static(3, sha);
    ins.bind_text_static(4, kind);
    ins.step_done();
  }
}

void recompute_outline_doc_page_count(Database& db, const std::string& doc_id) {
  Statement cnt(
      db,
      "SELECT COUNT(*) FROM outline_pages "
      "WHERE document_id = ? AND deleted_at IS NULL AND trashed_at IS NULL "
      "  AND is_template = 0;");
  cnt.bind_text_static(1, doc_id);
  cnt.step_row();
  const int64_t page_count = cnt.column_int64(0);
  Statement upd(db, "UPDATE documents SET page_count = ? WHERE id = ?;");
  upd.bind_int64(1, page_count);
  upd.bind_text_static(2, doc_id);
  upd.step_done();
}

namespace {

void sync_outline_page_indexes(Database& db, const std::string& page_id,
                               const std::string& doc_id,
                               const std::string& title,
                               const std::string& markdown, bool active,
                               int64_t updated_at) {
  if (!active) {
    delete_fts_row(db, "outline_page", page_id);
    delete_wikilinks_for_source(db, "outline_page", page_id);
    delete_embedded_tasks_for_source(db, "outline_page", page_id);
    return;
  }
  std::string combined = title;
  if (!markdown.empty()) {
    if (!combined.empty()) combined.push_back('\n');
    combined.append(markdown);
  }
  upsert_fts_row(db, "outline_page", page_id, doc_id, std::nullopt, combined);
  sync_wikilinks_for_source(db, "outline_page", page_id, doc_id, markdown);
  sync_embedded_tasks_for_source(db, "outline_page", page_id, doc_id,
                                 std::nullopt, markdown, updated_at);
}

void refresh_outline_doc_stats(Database& db, SyncMetaState& sync,
                               const std::string& doc_id, int64_t now) {
  Statement cnt(
      db,
      "SELECT COUNT(*) FROM outline_pages "
      "WHERE document_id = ? AND deleted_at IS NULL AND trashed_at IS NULL "
      "  AND is_template = 0;");
  cnt.bind_text_static(1, doc_id);
  cnt.step_row();
  const int64_t page_count = cnt.column_int64(0);
  const SyncStamp stamp = next_sync_stamp(db, sync, now);
  Statement upd(
      db,
      "UPDATE documents SET page_count = ?, updated_at = ?, hlc = ?, "
      "local_seq = ? WHERE id = ?;");
  upd.bind_int64(1, page_count);
  upd.bind_int64(2, now);
  upd.bind_text_static(3, stamp.hlc);
  upd.bind_int64(4, stamp.local_seq);
  upd.bind_text_static(5, doc_id);
  upd.step_done();
}

json outline_summary_from_stmt(Statement& stmt) {
  // 0:id 1:document_id 2:parent_id 3:sort_key 4:title 5:icon 6:cover_json
  // 7:content_markdown 8:pinned 9:is_template 10:archived_at 11:trashed_at
  // 12:created_at 13:updated_at
  const std::string_view md = stmt.column_text_view(7);
  return json{
      {"id", stmt.column_text(0)},
      {"documentId", stmt.column_text(1)},
      {"parentId",
       stmt.is_null(2) ? json(nullptr) : json(stmt.column_text(2))},
      {"sortKey", stmt.column_text(3)},
      {"title", stmt.column_text(4)},
      {"icon", stmt.column_text(5)},
      {"coverJson",
       stmt.is_null(6) ? json(nullptr) : json(stmt.column_text(6))},
      {"pinned", stmt.column_int(8) != 0},
      {"isTemplate", stmt.column_int(9) != 0},
      {"archivedAt",
       stmt.is_null(10) ? json(nullptr) : json(stmt.column_int64(10))},
      {"trashedAt",
       stmt.is_null(11) ? json(nullptr) : json(stmt.column_int64(11))},
      {"createdAt", stmt.column_int64(12)},
      {"updatedAt", stmt.column_int64(13)},
      {"wordCount", count_outline_words(md)},
      {"excerpt", make_outline_excerpt(md)},
  };
}

json load_outline_page_full(Database& db, const std::string& doc_id,
                            const std::string& page_id) {
  Statement stmt(
      db,
      "SELECT id, document_id, parent_id, sort_key, title, icon, cover_json, "
      "content_markdown, pinned, is_template, archived_at, trashed_at, "
      "created_at, updated_at "
      "FROM outline_pages "
      "WHERE id = ? AND document_id = ? AND deleted_at IS NULL LIMIT 1;");
  stmt.bind_text_static(1, page_id);
  stmt.bind_text_static(2, doc_id);
  if (!stmt.step_row()) {
    throw CoreError("page_not_found", "Outline page not found");
  }
  json obj = outline_summary_from_stmt(stmt);
  obj["contentMarkdown"] = stmt.column_text(7);

  json blobs_arr = json::array();
  Statement bs(
      db,
      "SELECT opb.blob_sha256, opb.kind, b.mime, b.size "
      "FROM outline_page_blobs opb "
      "JOIN blobs b ON b.sha256 = opb.blob_sha256 "
      "WHERE opb.page_id = ?;");
  bs.bind_text_static(1, page_id);
  while (bs.step_row()) {
    blobs_arr.push_back(json{
        {"sha256", bs.column_text(0)},
        {"kind", bs.column_text(1)},
        {"mime", bs.column_text(2)},
        {"size", bs.column_int64(3)},
    });
  }
  obj["blobs"] = std::move(blobs_arr);
  return obj;
}

std::string rebalance_outline_siblings(
    Database& db, SyncMetaState& sync, const std::string& doc_id,
    const std::optional<std::string>& parent_id,
    const std::vector<std::string>& ordered_ids,
    const std::string& target_id, int64_t now) {
  Statement upd(
      db,
      "UPDATE outline_pages SET sort_key = ?, updated_at = ?, hlc = ?, "
      "local_seq = ? WHERE id = ?;");
  std::string result_key;
  for (size_t i = 0; i < ordered_ids.size(); ++i) {
    const std::string k = frac_index::key_for_index(static_cast<int64_t>(i));
    if (ordered_ids[i] == target_id) result_key = k;
    if (ordered_ids[i] == "__new__") continue;
    const SyncStamp stamp = next_sync_stamp(db, sync, now);
    upd.reset();
    upd.bind_text_static(1, k);
    upd.bind_int64(2, now);
    upd.bind_text_static(3, stamp.hlc);
    upd.bind_int64(4, stamp.local_seq);
    upd.bind_text_static(5, ordered_ids[i]);
    upd.step_done();
  }
  (void)doc_id;
  (void)parent_id;
  return result_key;
}

std::string compute_outline_sibling_sort_key(
    Database& db, SyncMetaState& sync, const std::string& doc_id,
    const std::optional<std::string>& parent_id,
    const std::string& exclude_page_id,
    const std::optional<std::string>& after_id,
    const std::optional<std::string>& before_id, int64_t now) {
  std::vector<std::pair<std::string, std::string>> siblings;  // (id, sort_key)
  Statement stmt(
      db,
      parent_id
          ? "SELECT id, sort_key FROM outline_pages "
            "WHERE document_id = ? AND parent_id = ? AND deleted_at IS NULL "
            "ORDER BY sort_key ASC, created_at ASC, id ASC;"
          : "SELECT id, sort_key FROM outline_pages "
            "WHERE document_id = ? AND parent_id IS NULL AND deleted_at IS NULL "
            "ORDER BY sort_key ASC, created_at ASC, id ASC;");
  stmt.bind_text_static(1, doc_id);
  if (parent_id) stmt.bind_text_static(2, *parent_id);
  while (stmt.step_row()) {
    const std::string sid = stmt.column_text(0);
    if (!exclude_page_id.empty() && sid == exclude_page_id) continue;
    siblings.emplace_back(sid, stmt.column_text(1));
  }

  if (siblings.empty()) return frac_index::initial();

  int insert_pos = static_cast<int>(siblings.size());
  if (after_id && !after_id->empty()) {
    for (size_t i = 0; i < siblings.size(); ++i) {
      if (siblings[i].first == *after_id) {
        insert_pos = static_cast<int>(i + 1);
        break;
      }
    }
  } else if (before_id && !before_id->empty()) {
    for (size_t i = 0; i < siblings.size(); ++i) {
      if (siblings[i].first == *before_id) {
        insert_pos = static_cast<int>(i);
        break;
      }
    }
  }

  std::string key;
  if (insert_pos <= 0) {
    key = frac_index::before(siblings.front().second);
  } else if (insert_pos >= static_cast<int>(siblings.size())) {
    key = frac_index::after(siblings.back().second);
  } else {
    const std::string& prev_k = siblings[insert_pos - 1].second;
    const std::string& next_k = siblings[insert_pos].second;
    if (prev_k < next_k) {
      key = frac_index::between(prev_k, next_k);
    }
  }

  if (key.empty() || key.size() > 48) {
    std::vector<std::string> ordered;
    ordered.reserve(siblings.size() + 1);
    for (int i = 0; i < insert_pos; ++i) ordered.push_back(siblings[i].first);
    const std::string placeholder =
        exclude_page_id.empty() ? "__new__" : exclude_page_id;
    ordered.push_back(placeholder);
    for (size_t i = static_cast<size_t>(insert_pos); i < siblings.size(); ++i) {
      ordered.push_back(siblings[i].first);
    }
    return rebalance_outline_siblings(db, sync, doc_id, parent_id, ordered,
                                      placeholder, now);
  }
  return key;
}

void collect_outline_descendants(Database& db, const std::string& doc_id,
                                 const std::string& root_id,
                                 std::vector<std::string>& out_ids,
                                 bool only_active_or_same_trash = false,
                                 std::optional<int64_t> match_trash_ts = std::nullopt) {
  std::unordered_set<std::string> visited;
  std::vector<std::string> stack{root_id};
  Statement ch(
      db,
      "SELECT id, trashed_at FROM outline_pages "
      "WHERE document_id = ? AND parent_id = ? AND deleted_at IS NULL;");
  while (!stack.empty()) {
    const std::string cur = std::move(stack.back());
    stack.pop_back();
    if (!visited.insert(cur).second) continue;
    out_ids.push_back(cur);
    ch.reset();
    ch.bind_text_static(1, doc_id);
    ch.bind_text_static(2, cur);
    while (ch.step_row()) {
      const std::string cid = ch.column_text(0);
      if (only_active_or_same_trash && match_trash_ts) {
        if (ch.is_null(1) || ch.column_int64(1) != *match_trash_ts) continue;
      }
      stack.push_back(cid);
    }
  }
}

std::string sanitize_fs_name(std::string_view raw) {
  std::string out;
  out.reserve(raw.size());
  for (unsigned char c : raw) {
    if (c < 0x20u || c == '/' || c == '\\' || c == ':' || c == '*' ||
        c == '?' || c == '"' || c == '<' || c == '>' || c == '|') {
      out.push_back('_');
    } else {
      out.push_back(static_cast<char>(c));
    }
  }
  out = trim(out);
  while (!out.empty() && (out.back() == '.' || out.back() == ' ')) {
    out.pop_back();
  }
  if (!out.empty() && out.front() == '.') out.front() = '_';
  if (out.empty() || out == "." || out == "..") out = "Untitled";
  if (out.size() > 100) out = truncate_utf8(out, 100);
  return out;
}

std::string ext_for_mime(std::string_view mime) {
  if (mime == "image/png") return ".png";
  if (mime == "image/jpeg" || mime == "image/jpg") return ".jpg";
  if (mime == "image/webp") return ".webp";
  if (mime == "image/gif") return ".gif";
  if (mime == "image/svg+xml") return ".svg";
  if (mime == "application/pdf") return ".pdf";
  if (mime == "audio/mp4" || mime == "audio/m4a") return ".m4a";
  if (mime == "text/plain") return ".txt";
  if (mime == "text/markdown") return ".md";
  return ".bin";
}

std::string mime_for_ext(std::string_view ext_lower) {
  if (ext_lower == ".png") return "image/png";
  if (ext_lower == ".jpg" || ext_lower == ".jpeg") return "image/jpeg";
  if (ext_lower == ".webp") return "image/webp";
  if (ext_lower == ".gif") return "image/gif";
  if (ext_lower == ".svg") return "image/svg+xml";
  if (ext_lower == ".pdf") return "application/pdf";
  if (ext_lower == ".m4a") return "audio/mp4";
  if (ext_lower == ".mp3") return "audio/mpeg";
  if (ext_lower == ".txt") return "text/plain";
  if (ext_lower == ".md") return "text/markdown";
  return "application/octet-stream";
}

std::string blob_kind_for_mime(std::string_view mime) {
  if (mime.rfind("image/", 0) == 0) return "image";
  if (mime.rfind("audio/", 0) == 0) return "audio";
  return "attachment";
}

bool make_outline_snippet(std::string_view hay, std::string_view needle,
                          std::string& before, std::string& match,
                          std::string& after) {
  if (needle.empty() || needle.size() > hay.size()) return false;
  auto ascii_lower_byte = [](char c) -> unsigned char {
    return (c >= 'A' && c <= 'Z') ? static_cast<unsigned char>(c - 'A' + 'a')
                                  : static_cast<unsigned char>(c);
  };
  size_t pos = std::string::npos;
  const size_t limit = hay.size() - needle.size();
  const unsigned char first = ascii_lower_byte(needle[0]);
  for (size_t i = 0; i <= limit; ++i) {
    if (ascii_lower_byte(hay[i]) != first) continue;
    bool ok = true;
    for (size_t j = 1; j < needle.size(); ++j) {
      if (ascii_lower_byte(hay[i + j]) != ascii_lower_byte(needle[j])) {
        ok = false;
        break;
      }
    }
    if (ok) {
      pos = i;
      break;
    }
  }
  if (pos == std::string::npos) return false;
  size_t b_start = (pos > 36) ? (pos - 36) : 0;
  while (b_start < pos &&
         (static_cast<unsigned char>(hay[b_start]) & 0xC0u) == 0x80u) {
    ++b_start;
  }
  size_t a_end = std::min(hay.size(), pos + needle.size() + 48);
  while (a_end > pos + needle.size() && a_end < hay.size() &&
         (static_cast<unsigned char>(hay[a_end]) & 0xC0u) == 0x80u) {
    --a_end;
  }
  before = std::string(hay.substr(b_start, pos - b_start));
  match = std::string(hay.substr(pos, needle.size()));
  after = std::string(hay.substr(pos + needle.size(),
                                   a_end - (pos + needle.size())));
  for (std::string* s : {&before, &match, &after}) {
    for (char& c : *s) {
      if (c == '\r' || c == '\n' || c == '\t') c = ' ';
    }
  }
  if (b_start > 0 && !before.empty()) before = "..." + before;
  if (a_end < hay.size() && !after.empty()) after += "...";
  return true;
}

std::string read_text_file_bounded(const fs::path& p, size_t max_bytes) {
  int64_t sz = 0;
  std::string err;
  if (!regular_file_size(p, sz, err) || sz < 0 ||
      static_cast<uint64_t>(sz) > max_bytes) {
    throw CoreError("bad_request", "Markdown file invalid or exceeds size limit");
  }
  std::ifstream in(p, std::ios::binary);
  if (!in) throw CoreError("storage_failed", "Unable to open markdown file");
  std::string out(static_cast<size_t>(sz), '\0');
  if (sz > 0) {
    in.read(out.data(), static_cast<std::streamsize>(sz));
    if (in.gcount() != static_cast<std::streamsize>(sz)) {
      throw CoreError("storage_failed", "Short read on markdown file");
    }
  }
  return sanitize_utf8(out);
}

void write_atomic_string(const fs::path& target, std::string_view data,
                         bool overwrite) {
  const fs::path parent =
      target.parent_path().empty() ? fs::path(".") : target.parent_path();
  ensure_directory(parent, "storage_export_failed");
  const fs::path tmp =
      parent / (target.filename().string() + ".tmp-" + new_uuidv7());
  TempPath guard(tmp);
  ExclusiveFile f;
  std::string err;
  if (!f.open_exclusive(tmp, false, err)) {
    throw CoreError("storage_export_failed", "Unable to open temp file: " + err);
  }
  if (!data.empty() && !f.write_all(data.data(), data.size(), err)) {
    f.close_quietly();
    throw CoreError("storage_export_failed", "Unable to write temp file: " + err);
  }
  if (!f.sync_and_close(err)) {
    throw CoreError("storage_export_failed", "Unable to sync temp file: " + err);
  }
  const PublishStatus pub = publish_temp_file(tmp, target, overwrite, err);
  if (pub == PublishStatus::kExists) {
    throw CoreError("target_exists", "Export file already exists");
  }
  if (pub != PublishStatus::kOk) {
    throw CoreError("storage_export_failed",
                    "Unable to publish exported file: " + err);
  }
  guard.release();
}

}  // namespace

json Workspace::list_outline_pages(const json& request) {
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
  if (!table_exists(*db_, "outline_pages")) {
    return json{{"items", json::array()}};
  }
  require_outline_document(*db_, doc_id);
  const bool inc_trashed =
      optional_bool_field(request, "includeTrashed", false);
  const bool inc_archived =
      optional_bool_field(request, "includeArchived", false);
  const bool inc_templates =
      optional_bool_field(request, "includeTemplates", false);

  const bool has_summary_cols =
      table_has_column(*db_, "outline_pages", "word_count") &&
      table_has_column(*db_, "outline_pages", "excerpt");
  std::string sql = has_summary_cols
                        ? "SELECT id, document_id, parent_id, sort_key, title, "
                          "icon, cover_json, "
                          "CASE WHEN word_count < 0 THEN content_markdown "
                          "ELSE '' END, "
                          "pinned, is_template, archived_at, trashed_at, "
                          "created_at, updated_at, word_count, excerpt "
                          "FROM outline_pages WHERE document_id = ? "
                          "AND deleted_at IS NULL"
                        : "SELECT id, document_id, parent_id, sort_key, title, "
                          "icon, cover_json, content_markdown, pinned, "
                          "is_template, archived_at, trashed_at, "
                          "created_at, updated_at "
                          "FROM outline_pages WHERE document_id = ? "
                          "AND deleted_at IS NULL";
  if (!inc_trashed) sql += " AND trashed_at IS NULL";
  if (!inc_archived) sql += " AND archived_at IS NULL";
  if (!inc_templates) sql += " AND is_template = 0";
  sql += " ORDER BY COALESCE(parent_id, ''), sort_key ASC, created_at ASC, id ASC;";

  Statement stmt(*db_, sql.c_str());
  stmt.bind_text_static(1, doc_id);
  json items = json::array();
  while (stmt.step_row()) {
    json row = outline_summary_from_stmt(stmt);
    if (has_summary_cols) {
      const int64_t wc = stmt.column_int64(14);
      if (wc >= 0) {
        row["wordCount"] = wc;
        row["excerpt"] = stmt.column_text(15);
      }
    }
    items.push_back(std::move(row));
  }
  return json{{"items", std::move(items)}};
}

json Workspace::get_outline_page(const json& request) {
  const std::string doc_id = require_string_field(request, "documentId");
  const std::string page_id = require_string_field(request, "pageId");
  if (!safe_id(doc_id) || !safe_id(page_id)) {
    throw CoreError("bad_request", "Invalid documentId or pageId");
  }
  if (!table_exists(*db_, "outline_pages")) {
    throw CoreError("page_not_found", "Outline page not found");
  }
  require_outline_document(*db_, doc_id);
  return load_outline_page_full(*db_, doc_id, page_id);
}

json Workspace::create_outline_page(const json& request) {
  require_writable();
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
  require_outline_document(*db_, doc_id);

  std::optional<std::string> parent_id;
  if (auto p = optional_string_field(request, "parentId"); p && !p->empty()) {
    if (!safe_id(*p)) throw CoreError("bad_request", "Invalid parentId");
    Statement chk(
        *db_,
        "SELECT is_template FROM outline_pages "
        "WHERE id = ? AND document_id = ? AND deleted_at IS NULL "
        "  AND trashed_at IS NULL LIMIT 1;");
    chk.bind_text_static(1, *p);
    chk.bind_text_static(2, doc_id);
    if (!chk.step_row()) {
      throw CoreError("page_not_found", "Parent outline page not found");
    }
    if (chk.column_int(0) != 0) {
      throw CoreError("bad_request",
                      "Cannot create outline page under a template");
    }
    parent_id = *p;
  }

  const std::string title = validate_outline_title(
      optional_string_field(request, "title").value_or(""));
  const std::string icon = validate_outline_icon(
      optional_string_field(request, "icon").value_or(""));
  const auto cover_json =
      validate_outline_cover(optional_string_field(request, "coverJson"));
  const std::string content = validate_outline_markdown(
      optional_string_field(request, "contentMarkdown").value_or(""));
  const bool pinned = optional_bool_field(request, "pinned", false);
  const bool is_template = optional_bool_field(request, "isTemplate", false);
  const auto after_id = optional_string_field(request, "afterPageId");

  Transaction tx(*db_);
  const std::string page_id = new_uuidv7();
  const int64_t now = now_ms();
  const std::string sort_key = compute_outline_sibling_sort_key(
      *db_, sync_, doc_id, parent_id, "", after_id, std::nullopt, now);
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
  const int wc = count_outline_words(content);
  const std::string ex = make_outline_excerpt(content);

  Statement ins(
      *db_,
      "INSERT INTO outline_pages(id, document_id, parent_id, sort_key, title, "
      "icon, cover_json, content_markdown, pinned, is_template, archived_at, "
      "trashed_at, created_at, updated_at, hlc, local_seq, deleted_at, "
      "word_count, excerpt) "
      "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, NULL, ?, ?, ?, ?, NULL, ?, ?);");
  ins.bind_text_static(1, page_id);
  ins.bind_text_static(2, doc_id);
  ins.bind_text_optional(3, parent_id);
  ins.bind_text_static(4, sort_key);
  ins.bind_text_static(5, title);
  ins.bind_text_static(6, icon);
  ins.bind_text_optional(7, cover_json);
  ins.bind_text_static(8, content);
  ins.bind_int(9, pinned ? 1 : 0);
  ins.bind_int(10, is_template ? 1 : 0);
  ins.bind_int64(11, now);
  ins.bind_int64(12, now);
  ins.bind_text_static(13, stamp.hlc);
  ins.bind_int64(14, stamp.local_seq);
  ins.bind_int(15, wc);
  ins.bind_text_static(16, ex);
  ins.step_done();

  sync_outline_page_blobs(*db_, page_id, doc_id, content, cover_json);
  sync_outline_page_indexes(*db_, page_id, doc_id, title, content,
                            !is_template, now);
  refresh_outline_doc_stats(*db_, sync_, doc_id, now);
  tx.commit();
  return load_outline_page_full(*db_, doc_id, page_id);
}

json Workspace::update_outline_page(const json& request) {
  require_writable();
  const std::string doc_id = require_string_field(request, "documentId");
  const std::string page_id = require_string_field(request, "pageId");
  if (!safe_id(doc_id) || !safe_id(page_id)) {
    throw CoreError("bad_request", "Invalid documentId or pageId");
  }
  require_outline_document(*db_, doc_id);

  Transaction tx(*db_);
  Statement cur(
      *db_,
      "SELECT title, icon, cover_json, content_markdown, pinned, is_template, "
      "archived_at, trashed_at, word_count, excerpt "
      "FROM outline_pages "
      "WHERE id = ? AND document_id = ? AND deleted_at IS NULL LIMIT 1;");
  cur.bind_text_static(1, page_id);
  cur.bind_text_static(2, doc_id);
  if (!cur.step_row()) {
    throw CoreError("page_not_found", "Outline page not found");
  }
  std::string title = cur.column_text(0);
  std::string icon = cur.column_text(1);
  std::optional<std::string> cover_json;
  if (!cur.is_null(2)) cover_json = cur.column_text(2);
  std::string content = cur.column_text(3);
  bool pinned = cur.column_int(4) != 0;
  bool is_template = cur.column_int(5) != 0;
  std::optional<int64_t> archived_at;
  if (!cur.is_null(6)) archived_at = cur.column_int64(6);
  const bool trashed = !cur.is_null(7);
  const int old_wc = cur.column_int(8);
  const std::string old_ex = cur.column_text(9);
  const bool was_template = is_template;
  const std::string old_title = title;
  const std::optional<std::string> old_cover_json = cover_json;
  const std::string old_content = content;
  const bool was_active = (!trashed && !was_template);

  if (request.contains("title")) {
    if (!request["title"].is_string()) {
      throw CoreError("bad_request", "title must be a string");
    }
    title = validate_outline_title(request["title"].get<std::string>());
  }
  if (request.contains("icon")) {
    if (!request["icon"].is_string()) {
      throw CoreError("bad_request", "icon must be a string");
    }
    icon = validate_outline_icon(request["icon"].get<std::string>());
  }
  if (request.contains("coverJson")) {
    if (request["coverJson"].is_null()) {
      cover_json.reset();
    } else if (request["coverJson"].is_string()) {
      cover_json =
          validate_outline_cover(request["coverJson"].get<std::string>());
    } else {
      throw CoreError("bad_request", "coverJson must be string or null");
    }
  }
  if (request.contains("contentMarkdown")) {
    if (!request["contentMarkdown"].is_string()) {
      throw CoreError("bad_request", "contentMarkdown must be a string");
    }
    content = validate_outline_markdown(
        request["contentMarkdown"].get<std::string>());
  }
  if (request.contains("pinned")) {
    if (!request["pinned"].is_boolean()) {
      throw CoreError("bad_request", "pinned must be a boolean");
    }
    pinned = request["pinned"].get<bool>();
  }
  if (request.contains("isTemplate")) {
    if (!request["isTemplate"].is_boolean()) {
      throw CoreError("bad_request", "isTemplate must be a boolean");
    }
    is_template = request["isTemplate"].get<bool>();
  }
  if (request.contains("archivedAt")) {
    if (request["archivedAt"].is_null()) {
      archived_at.reset();
    } else if (request["archivedAt"].is_number_integer()) {
      archived_at = request["archivedAt"].get<int64_t>();
    } else {
      throw CoreError("bad_request", "archivedAt must be integer or null");
    }
  }

  const bool title_changed = (title != old_title);
  const bool content_changed = (content != old_content);
  const bool cover_changed = (cover_json != old_cover_json);
  const bool is_active = (!trashed && !is_template);
  const bool active_changed = (is_active != was_active);
  const int wc = (content_changed || old_wc < 0)
                     ? count_outline_words(content)
                     : old_wc;
  const std::string ex = (content_changed || old_wc < 0)
                             ? make_outline_excerpt(content)
                             : old_ex;

  const int64_t now = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
  Statement upd(
      *db_,
      "UPDATE outline_pages SET title = ?, icon = ?, cover_json = ?, "
      "content_markdown = ?, pinned = ?, is_template = ?, archived_at = ?, "
      "updated_at = ?, hlc = ?, local_seq = ?, word_count = ?, excerpt = ? "
      "WHERE id = ?;");
  upd.bind_text_static(1, title);
  upd.bind_text_static(2, icon);
  upd.bind_text_optional(3, cover_json);
  upd.bind_text_static(4, content);
  upd.bind_int(5, pinned ? 1 : 0);
  upd.bind_int(6, is_template ? 1 : 0);
  if (archived_at) upd.bind_int64(7, *archived_at);
  else upd.bind_null(7);
  upd.bind_int64(8, now);
  upd.bind_text_static(9, stamp.hlc);
  upd.bind_int64(10, stamp.local_seq);
  upd.bind_int(11, wc);
  upd.bind_text_static(12, ex);
  upd.bind_text_static(13, page_id);
  upd.step_done();

  if (content_changed || cover_changed) {
    sync_outline_page_blobs(*db_, page_id, doc_id, content, cover_json);
  }
  if (title_changed || content_changed || active_changed) {
    if (!is_active) {
      delete_fts_row(*db_, "outline_page", page_id);
      delete_wikilinks_for_source(*db_, "outline_page", page_id);
      delete_embedded_tasks_for_source(*db_, "outline_page", page_id);
    } else {
      std::string combined = title;
      if (!content.empty()) {
        if (!combined.empty()) combined.push_back('\n');
        combined.append(content);
      }
      upsert_fts_row(*db_, "outline_page", page_id, doc_id, std::nullopt,
                     combined);
      if (content_changed || active_changed) {
        sync_wikilinks_for_source(*db_, "outline_page", page_id, doc_id,
                                  content);
        sync_embedded_tasks_for_source(*db_, "outline_page", page_id, doc_id,
                                       std::nullopt, content, now);
      }
    }
  }
  if (was_template != is_template) {
    refresh_outline_doc_stats(*db_, sync_, doc_id, now);
  } else {
    const SyncStamp dstamp = next_sync_stamp(*db_, sync_, now);
    Statement du(
        *db_,
        "UPDATE documents SET updated_at = ?, hlc = ?, local_seq = ? "
        "WHERE id = ?;");
    du.bind_int64(1, now);
    du.bind_text_static(2, dstamp.hlc);
    du.bind_int64(3, dstamp.local_seq);
    du.bind_text_static(4, doc_id);
    du.step_done();
  }
  tx.commit();
  return json{
      {"id", page_id},
      {"updatedAt", now},
      {"wordCount", wc},
      {"excerpt", ex},
  };
}

json Workspace::move_outline_page(const json& request) {
  require_writable();
  const std::string doc_id = require_string_field(request, "documentId");
  const std::string page_id = require_string_field(request, "pageId");
  if (!safe_id(doc_id) || !safe_id(page_id)) {
    throw CoreError("bad_request", "Invalid documentId or pageId");
  }
  require_outline_document(*db_, doc_id);

  std::optional<std::string> new_parent_id;
  if (request.contains("newParentId") && !request["newParentId"].is_null()) {
    if (!request["newParentId"].is_string()) {
      throw CoreError("bad_request", "newParentId must be string or null");
    }
    const std::string np = request["newParentId"].get<std::string>();
    if (!np.empty()) {
      if (!safe_id(np)) throw CoreError("bad_request", "Invalid newParentId");
      new_parent_id = np;
    }
  }
  const auto after_id = optional_string_field(request, "afterPageId");
  const auto before_id = optional_string_field(request, "beforePageId");

  Transaction tx(*db_);
  Statement cur(
      *db_,
      "SELECT trashed_at FROM outline_pages "
      "WHERE id = ? AND document_id = ? AND deleted_at IS NULL LIMIT 1;");
  cur.bind_text_static(1, page_id);
  cur.bind_text_static(2, doc_id);
  if (!cur.step_row()) {
    throw CoreError("page_not_found", "Outline page not found");
  }
  if (!cur.is_null(0) && new_parent_id) {
    throw CoreError("bad_request",
                    "Cannot move a trashed outline page under an active parent");
  }

  // Prevent cycles: walk ancestors of new_parent_id.
  if (new_parent_id) {
    std::string walk = *new_parent_id;
    std::unordered_set<std::string> seen;
    Statement anc(
        *db_,
        "SELECT parent_id, trashed_at, is_template FROM outline_pages "
        "WHERE id = ? AND document_id = ? AND deleted_at IS NULL LIMIT 1;");
    while (!walk.empty()) {
      if (walk == page_id) {
        throw CoreError("bad_request",
                        "Cannot move outline page into itself or a descendant");
      }
      if (!seen.insert(walk).second) {
        throw CoreError("bad_request", "Detected cycle in outline tree");
      }
      anc.reset();
      anc.bind_text_static(1, walk);
      anc.bind_text_static(2, doc_id);
      if (!anc.step_row() || !anc.is_null(1)) {
        throw CoreError("page_not_found", "Target parent outline page not found");
      }
      if (anc.column_int(2) != 0) {
        throw CoreError("bad_request",
                        "Cannot move outline page under a template");
      }
      if (anc.is_null(0)) break;
      walk = anc.column_text(0);
    }
  }

  const int64_t now = now_ms();
  const std::string new_sort = compute_outline_sibling_sort_key(
      *db_, sync_, doc_id, new_parent_id, page_id, after_id, before_id, now);
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
  Statement upd(
      *db_,
      "UPDATE outline_pages SET parent_id = ?, sort_key = ?, updated_at = ?, "
      "hlc = ?, local_seq = ? WHERE id = ?;");
  upd.bind_text_optional(1, new_parent_id);
  upd.bind_text_static(2, new_sort);
  upd.bind_int64(3, now);
  upd.bind_text_static(4, stamp.hlc);
  upd.bind_int64(5, stamp.local_seq);
  upd.bind_text_static(6, page_id);
  upd.step_done();
  tx.commit();
  return json{
      {"id", page_id},
      {"parentId", new_parent_id ? json(*new_parent_id) : json(nullptr)},
      {"sortKey", new_sort},
      {"updatedAt", now},
  };
}

json Workspace::duplicate_outline_page(const json& request) {
  require_writable();
  const std::string doc_id = require_string_field(request, "documentId");
  const std::string page_id = require_string_field(request, "pageId");
  if (!safe_id(doc_id) || !safe_id(page_id)) {
    throw CoreError("bad_request", "Invalid documentId or pageId");
  }
  require_outline_document(*db_, doc_id);
  const bool include_children =
      optional_bool_field(request, "includeChildren", true);

  Transaction tx(*db_);
  const int64_t now = now_ms();

  std::unordered_set<std::string> visited;
  std::function<std::string(const std::string&, const std::optional<std::string>&,
                            bool, int)>
      clone_node = [&](const std::string& src_id,
                       const std::optional<std::string>& dst_parent,
                       bool is_root, int depth) -> std::string {
    if (depth > kMaxOutlineTreeDepth || !visited.insert(src_id).second) {
      return "";
    }
    Statement q(
        *db_,
        "SELECT parent_id, title, icon, cover_json, content_markdown, "
        "is_template FROM outline_pages "
        "WHERE id = ? AND document_id = ? AND deleted_at IS NULL LIMIT 1;");
    q.bind_text_static(1, src_id);
    q.bind_text_static(2, doc_id);
    if (!q.step_row()) {
      throw CoreError("page_not_found", "Outline page not found");
    }
    const std::optional<std::string> src_parent =
        q.is_null(0) ? std::nullopt : std::optional<std::string>(q.column_text(0));
    const std::optional<std::string> actual_parent =
        is_root ? src_parent : dst_parent;
    std::string title = q.column_text(1);
    if (is_root && !title.empty()) title = truncate_utf8(title + " (Copy)", kMaxOutlineTitleBytes);
    const std::string icon = q.column_text(2);
    const std::optional<std::string> cover =
        q.is_null(3) ? std::nullopt : std::optional<std::string>(q.column_text(3));
    const std::string md = q.column_text(4);
    const bool is_tpl = q.column_int(5) != 0;

    const std::string new_id = new_uuidv7();
    const std::string sort_key = compute_outline_sibling_sort_key(
        *db_, sync_, doc_id, actual_parent, "",
        is_root ? std::optional<std::string>(src_id) : std::nullopt,
        std::nullopt, now);
    const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
    Statement ins(
        *db_,
        "INSERT INTO outline_pages(id, document_id, parent_id, sort_key, title, "
        "icon, cover_json, content_markdown, pinned, is_template, archived_at, "
        "trashed_at, created_at, updated_at, hlc, local_seq, deleted_at, "
        "word_count, excerpt) "
        "VALUES(?, ?, ?, ?, ?, ?, ?, ?, 0, ?, NULL, NULL, ?, ?, ?, ?, NULL, ?, ?);");
    ins.bind_text_static(1, new_id);
    ins.bind_text_static(2, doc_id);
    ins.bind_text_optional(3, actual_parent);
    ins.bind_text_static(4, sort_key);
    ins.bind_text_static(5, title);
    ins.bind_text_static(6, icon);
    ins.bind_text_optional(7, cover);
    ins.bind_text_static(8, md);
    ins.bind_int(9, is_tpl ? 1 : 0);
    ins.bind_int64(10, now);
    ins.bind_int64(11, now);
    ins.bind_text_static(12, stamp.hlc);
    ins.bind_int64(13, stamp.local_seq);
    const std::string excerpt = make_outline_excerpt(md);
    ins.bind_int(14, count_outline_words(md));
    ins.bind_text_static(15, excerpt);
    ins.step_done();

    sync_outline_page_blobs(*db_, new_id, doc_id, md, cover);
    sync_outline_page_indexes(*db_, new_id, doc_id, title, md, !is_tpl, now);

    if (include_children) {
      std::vector<std::string> child_ids;
      Statement ch(
          *db_,
          "SELECT id FROM outline_pages "
          "WHERE document_id = ? AND parent_id = ? AND deleted_at IS NULL "
          "  AND trashed_at IS NULL ORDER BY sort_key ASC, created_at ASC;");
      ch.bind_text_static(1, doc_id);
      ch.bind_text_static(2, src_id);
      while (ch.step_row()) child_ids.push_back(ch.column_text(0));
      for (const auto& cid : child_ids) {
        clone_node(cid, new_id, false, depth + 1);
      }
    }
    return new_id;
  };

  const std::string new_root_id = clone_node(page_id, std::nullopt, true, 0);
  refresh_outline_doc_stats(*db_, sync_, doc_id, now);
  tx.commit();
  return load_outline_page_full(*db_, doc_id, new_root_id);
}

json Workspace::trash_outline_page(const json& request) {
  require_writable();
  const std::string doc_id = require_string_field(request, "documentId");
  const std::string page_id = require_string_field(request, "pageId");
  if (!safe_id(doc_id) || !safe_id(page_id)) {
    throw CoreError("bad_request", "Invalid documentId or pageId");
  }
  require_outline_document(*db_, doc_id);

  Transaction tx(*db_);
  Statement chk(
      *db_,
      "SELECT 1 FROM outline_pages "
      "WHERE id = ? AND document_id = ? AND deleted_at IS NULL LIMIT 1;");
  chk.bind_text_static(1, page_id);
  chk.bind_text_static(2, doc_id);
  if (!chk.step_row()) {
    throw CoreError("page_not_found", "Outline page not found");
  }

  std::vector<std::string> ids;
  collect_outline_descendants(*db_, doc_id, page_id, ids);
  const int64_t now = now_ms();
  int64_t affected = 0;
  Statement is_active(
      *db_,
      "SELECT 1 FROM outline_pages "
      "WHERE id = ? AND deleted_at IS NULL AND trashed_at IS NULL LIMIT 1;");
  Statement upd(
      *db_,
      "UPDATE outline_pages SET trashed_at = ?, pinned = 0, updated_at = ?, "
      "hlc = ?, local_seq = ? WHERE id = ? AND trashed_at IS NULL;");
  for (const auto& id : ids) {
    is_active.reset();
    is_active.bind_text_static(1, id);
    if (!is_active.step_row()) continue;
    const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
    upd.reset();
    upd.bind_int64(1, now);
    upd.bind_int64(2, now);
    upd.bind_text_static(3, stamp.hlc);
    upd.bind_int64(4, stamp.local_seq);
    upd.bind_text_static(5, id);
    upd.step_done();
    if (sqlite3_changes(db_->get()) > 0) {
      ++affected;
      sync_outline_page_indexes(*db_, id, doc_id, "", "", false, now);
    }
  }
  if (affected > 0) {
    refresh_outline_doc_stats(*db_, sync_, doc_id, now);
  }
  tx.commit();
  return json{{"id", page_id}, {"trashedAt", now}, {"affected", affected}};
}

json Workspace::restore_outline_page(const json& request) {
  require_writable();
  const std::string doc_id = require_string_field(request, "documentId");
  const std::string page_id = require_string_field(request, "pageId");
  if (!safe_id(doc_id) || !safe_id(page_id)) {
    throw CoreError("bad_request", "Invalid documentId or pageId");
  }
  require_outline_document(*db_, doc_id);

  Transaction tx(*db_);
  Statement cur(
      *db_,
      "SELECT parent_id, trashed_at FROM outline_pages "
      "WHERE id = ? AND document_id = ? AND deleted_at IS NULL LIMIT 1;");
  cur.bind_text_static(1, page_id);
  cur.bind_text_static(2, doc_id);
  if (!cur.step_row()) {
    throw CoreError("page_not_found", "Outline page not found");
  }
  const std::optional<std::string> parent_id =
      cur.is_null(0) ? std::nullopt
                     : std::optional<std::string>(cur.column_text(0));
  const std::optional<int64_t> trashed_ts =
      cur.is_null(1) ? std::nullopt
                     : std::optional<int64_t>(cur.column_int64(1));
  if (!trashed_ts) {
    return json{{"id", page_id}, {"restored", false}, {"affected", 0}};
  }

  // If parent is gone/trashed, lift restored root to top level.
  bool clear_parent = false;
  if (parent_id) {
    Statement pc(
        *db_,
        "SELECT trashed_at, deleted_at FROM outline_pages WHERE id = ? LIMIT 1;");
    pc.bind_text_static(1, *parent_id);
    if (!pc.step_row() || !pc.is_null(0) || !pc.is_null(1)) {
      clear_parent = true;
    }
  }

  std::vector<std::string> ids;
  collect_outline_descendants(*db_, doc_id, page_id, ids, true, trashed_ts);
  const int64_t now = now_ms();
  Statement upd(
      *db_,
      "UPDATE outline_pages SET trashed_at = NULL, updated_at = ?, hlc = ?, "
      "local_seq = ? WHERE id = ?;");
  Statement load_row(
      *db_,
      "SELECT title, content_markdown, is_template FROM outline_pages "
      "WHERE id = ? LIMIT 1;");
  for (size_t i = 0; i < ids.size(); ++i) {
    const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
    upd.reset();
    upd.bind_int64(1, now);
    upd.bind_text_static(2, stamp.hlc);
    upd.bind_int64(3, stamp.local_seq);
    upd.bind_text_static(4, ids[i]);
    upd.step_done();
    if (i == 0 && clear_parent) {
      const std::string root_sort = compute_outline_sibling_sort_key(
          *db_, sync_, doc_id, std::nullopt, ids[0], std::nullopt, std::nullopt,
          now);
      Statement cp(*db_,
                   "UPDATE outline_pages SET parent_id = NULL, sort_key = ? "
                   "WHERE id = ?;");
      cp.bind_text_static(1, root_sort);
      cp.bind_text_static(2, ids[0]);
      cp.step_done();
    }
    load_row.reset();
    load_row.bind_text_static(1, ids[i]);
    if (load_row.step_row()) {
      sync_outline_page_indexes(*db_, ids[i], doc_id, load_row.column_text(0),
                                load_row.column_text(1),
                                load_row.column_int(2) == 0, now);
    }
  }
  refresh_outline_doc_stats(*db_, sync_, doc_id, now);
  tx.commit();
  return json{{"id", page_id}, {"restored", true}, {"affected", ids.size()}};
}

json Workspace::purge_outline_page(const json& request) {
  require_writable();
  const std::string doc_id = require_string_field(request, "documentId");
  const std::string page_id = require_string_field(request, "pageId");
  if (!safe_id(doc_id) || !safe_id(page_id)) {
    throw CoreError("bad_request", "Invalid documentId or pageId");
  }
  require_outline_document(*db_, doc_id);

  Transaction tx(*db_);
  Statement chk(
      *db_,
      "SELECT 1 FROM outline_pages "
      "WHERE id = ? AND document_id = ? AND deleted_at IS NULL LIMIT 1;");
  chk.bind_text_static(1, page_id);
  chk.bind_text_static(2, doc_id);
  if (!chk.step_row()) {
    throw CoreError("page_not_found", "Outline page not found");
  }

  std::vector<std::string> ids;
  collect_outline_descendants(*db_, doc_id, page_id, ids);
  std::vector<std::string> candidate_blobs;
  const int64_t now = now_ms();
  Statement bs(
      *db_, "SELECT blob_sha256 FROM outline_page_blobs WHERE page_id = ?;");
  Statement del_b(
      *db_, "DELETE FROM outline_page_blobs WHERE page_id = ?;");
  Statement tomb(
      *db_,
      "UPDATE outline_pages SET deleted_at = ?, trashed_at = ?, "
      "content_markdown = '', cover_json = NULL, updated_at = ?, hlc = ?, "
      "local_seq = ? WHERE id = ?;");
  for (const auto& id : ids) {
    bs.reset();
    bs.bind_text_static(1, id);
    while (bs.step_row()) candidate_blobs.push_back(bs.column_text(0));
    del_b.reset();
    del_b.bind_text_static(1, id);
    del_b.step_done();
    sync_outline_page_indexes(*db_, id, doc_id, "", "", false, now);
    const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
    tomb.reset();
    tomb.bind_int64(1, now);
    tomb.bind_int64(2, now);
    tomb.bind_int64(3, now);
    tomb.bind_text_static(4, stamp.hlc);
    tomb.bind_int64(5, stamp.local_seq);
    tomb.bind_text_static(6, id);
    tomb.step_done();
  }
  std::vector<fs::path> deferred_unlinks;
  blobs_.reclaim_candidates(*db_, candidate_blobs, &deferred_unlinks);
  refresh_outline_doc_stats(*db_, sync_, doc_id, now);
  tx.commit();
  BlobStore::remove_deferred_unlinks(deferred_unlinks);
  return json{{"id", page_id}, {"purged", true}, {"affected", ids.size()}};
}

json Workspace::archive_outline_page(const json& request) {
  require_writable();
  const std::string doc_id = require_string_field(request, "documentId");
  const std::string page_id = require_string_field(request, "pageId");
  if (!safe_id(doc_id) || !safe_id(page_id)) {
    throw CoreError("bad_request", "Invalid documentId or pageId");
  }
  require_outline_document(*db_, doc_id);
  const bool archived = optional_bool_field(request, "archived", true);

  Transaction tx(*db_);
  const int64_t now = now_ms();
  const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
  Statement upd(
      *db_,
      "UPDATE outline_pages SET archived_at = ?, pinned = CASE WHEN ? THEN 0 ELSE pinned END, "
      "updated_at = ?, hlc = ?, local_seq = ? "
      "WHERE id = ? AND document_id = ? AND deleted_at IS NULL;");
  if (archived) upd.bind_int64(1, now);
  else upd.bind_null(1);
  upd.bind_int(2, archived ? 1 : 0);
  upd.bind_int64(3, now);
  upd.bind_text_static(4, stamp.hlc);
  upd.bind_int64(5, stamp.local_seq);
  upd.bind_text_static(6, page_id);
  upd.bind_text_static(7, doc_id);
  upd.step_done();
  if (sqlite3_changes(db_->get()) == 0) {
    throw CoreError("page_not_found", "Outline page not found");
  }
  tx.commit();
  return json{
      {"id", page_id},
      {"archivedAt", archived ? json(now) : json(nullptr)},
  };
}

json Workspace::search_outline_pages(const json& request) {
  const std::string doc_id = require_string_field(request, "documentId");
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
  if (!table_exists(*db_, "outline_pages")) {
    return json{{"items", json::array()}};
  }
  require_outline_document(*db_, doc_id);
  const std::string query =
      trim(optional_string_field(request, "query").value_or(""));
  const int64_t limit = int64_field(request, "limit", 50, 1, 200);
  if (query.empty()) return json{{"items", json::array()}};

  const auto fts_q = build_fts5_trigram_query(query);
  json items = json::array();
  std::unordered_set<std::string> seen;

  auto push_row = [&](const std::string& pid, const std::string& title,
                      const std::string& icon, const std::string& md) {
    if (!seen.insert(pid).second) return;
    std::string before, match, after;
    if (!make_outline_snippet(md, query, before, match, after)) {
      if (!make_outline_snippet(title, query, before, match, after)) {
        before = make_outline_excerpt(md);
      }
    }
    items.push_back(json{
        {"pageId", pid},
        {"title", title},
        {"icon", icon},
        {"before", before},
        {"match", match},
        {"after", after},
    });
  };

  if (fts_q) {
    Statement stmt(
        *db_,
        "SELECT op.id, op.title, op.icon, op.content_markdown "
        "FROM search_fts f "
        "JOIN outline_pages op ON op.id = f.entity_id "
        "WHERE f.entity_kind = 'outline_page' AND f.document_id = ? "
        "  AND search_fts MATCH ? AND op.deleted_at IS NULL "
        "  AND op.trashed_at IS NULL AND op.is_template = 0 "
        "ORDER BY op.updated_at DESC LIMIT ?;");
    stmt.bind_text_static(1, doc_id);
    stmt.bind_text_static(2, *fts_q);
    stmt.bind_int64(3, limit);
    while (stmt.step_row()) {
      push_row(stmt.column_text(0), stmt.column_text(1), stmt.column_text(2),
               stmt.column_text(3));
    }
  } else {
    std::string like = "%";
    for (char c : query) {
      if (c == '%' || c == '_' || c == '\\') like.push_back('\\');
      like.push_back(c);
    }
    like.push_back('%');
    Statement stmt(
        *db_,
        "SELECT id, title, icon, content_markdown FROM outline_pages "
        "WHERE document_id = ? AND deleted_at IS NULL AND trashed_at IS NULL "
        "  AND is_template = 0 "
        "  AND (title LIKE ? ESCAPE '\\' OR content_markdown LIKE ? ESCAPE '\\') "
        "ORDER BY updated_at DESC LIMIT ?;");
    stmt.bind_text_static(1, doc_id);
    stmt.bind_text_static(2, like);
    stmt.bind_text_static(3, like);
    stmt.bind_int64(4, limit);
    while (stmt.step_row()) {
      push_row(stmt.column_text(0), stmt.column_text(1), stmt.column_text(2),
               stmt.column_text(3));
    }
  }
  return json{{"items", std::move(items)}};
}

json Workspace::export_outline_markdown_tree(const json& request) {
  const std::string doc_id = require_string_field(request, "documentId");
  const std::string target_dir_str = require_path_field(request, "targetDir");
  const bool overwrite = optional_bool_field(request, "overwrite", false);
  if (!safe_id(doc_id)) throw CoreError("bad_request", "Invalid documentId");
  require_outline_document(*db_, doc_id);

  const fs::path target_dir(target_dir_str);
  if (path_within_root(target_dir, root_)) {
    throw CoreError("invalid_path",
                    "Cannot export inside workspace directory");
  }
  ensure_real_dir_no_symlink(target_dir, "storage_export_failed");

  struct Node {
    std::string id;
    std::string parent_id;
    std::string title;
  };
  std::vector<Node> nodes;
  std::unordered_set<std::string> present_ids;
  std::unordered_map<std::string, std::vector<size_t>> children;
  {
    Statement stmt(
        *db_,
        "SELECT id, COALESCE(parent_id, ''), title "
        "FROM outline_pages "
        "WHERE document_id = ? AND deleted_at IS NULL AND trashed_at IS NULL "
        "  AND is_template = 0 "
        "ORDER BY sort_key ASC, created_at ASC, id ASC;");
    stmt.bind_text_static(1, doc_id);
    while (stmt.step_row()) {
      const std::string id = stmt.column_text(0);
      present_ids.insert(id);
      nodes.push_back(Node{id, stmt.column_text(1), stmt.column_text(2)});
    }
  }
  Statement load_md(
      *db_, "SELECT content_markdown FROM outline_pages WHERE id = ? LIMIT 1;");
  for (size_t idx = 0; idx < nodes.size(); ++idx) {
    const std::string& pid = nodes[idx].parent_id;
    if (!pid.empty() && present_ids.count(pid)) {
      children[pid].push_back(idx);
    } else {
      children[""].push_back(idx);
    }
  }

  std::unordered_map<std::string, std::string> exported_blob_rel;
  int64_t exported_pages = 0;
  int64_t exported_blobs = 0;

  auto export_blob_to_assets = [&](const std::string& sha,
                                   const std::string& rel_prefix) -> std::string {
    auto it = exported_blob_rel.find(sha);
    if (it != exported_blob_rel.end()) return rel_prefix + it->second;
    const auto rec = blobs_.get_record(*db_, sha);
    if (!rec || rec->local_state != "local" || !blobs_.has_local_file(sha)) {
      return std::string(kBlobScheme) + sha;
    }
    const std::string fname = sha + ext_for_mime(rec->mime);
    const fs::path assets_dir = target_dir / "assets";
    ensure_real_dir_no_symlink(assets_dir, "storage_export_failed");
    const fs::path dst = assets_dir / fname;
    blobs_.extract_to_file(*db_, sha, dst, overwrite);
    exported_blob_rel[sha] = "assets/" + fname;
    ++exported_blobs;
    return rel_prefix + "assets/" + fname;
  };

  std::unordered_set<std::string> visited_export;
  std::function<void(const std::string&, const fs::path&, int)> write_level =
      [&](const std::string& parent_id, const fs::path& dir, int depth) {
        if (depth > kMaxOutlineTreeDepth) return;
        auto it = children.find(parent_id);
        if (it == children.end()) return;
        ensure_real_dir_no_symlink(dir, "storage_export_failed");
        std::unordered_set<std::string> used_names;
        const std::string rel_prefix = [&]() {
          std::string p;
          for (int d = 0; d < depth; ++d) p += "../";
          return p;
        }();
        for (size_t idx : it->second) {
          const Node& n = nodes[idx];
          if (!visited_export.insert(n.id).second) continue;
          std::string base =
              sanitize_fs_name(n.title.empty() ? "Untitled" : n.title);
          if (fold_ascii_lower(base) == "assets") base += "-page";
          std::string unique = base;
          int suffix = 2;
          while (!used_names.insert(fold_ascii_lower(unique)).second) {
            unique = base + "-" + std::to_string(suffix++);
          }

          // Stream markdown body one page at a time to keep RAM flat.
          load_md.reset();
          load_md.bind_text_static(1, n.id);
          const std::string md =
              load_md.step_row() ? load_md.column_text(0) : std::string();

          // Rewrite meowo-blob:// refs to relative assets/ paths.
          std::string rewritten;
          rewritten.reserve(md.size());
          size_t pos = 0;
          while (pos < md.size()) {
            const size_t hit = md.find(kBlobScheme, pos);
            if (hit == std::string::npos) {
              rewritten.append(md.data() + pos, md.size() - pos);
              break;
            }
            rewritten.append(md.data() + pos, hit - pos);
            const size_t sha_start = hit + kBlobScheme.size();
            if (sha_start + 64 <= md.size() &&
                is_hex64_lower(std::string_view(md.data() + sha_start, 64))) {
              const std::string sha(md.data() + sha_start, 64);
              rewritten.append(export_blob_to_assets(sha, rel_prefix));
              pos = sha_start + 64;
            } else {
              rewritten.append(kBlobScheme);
              pos = sha_start;
            }
          }

          std::string file_body;
          if (!n.title.empty()) {
            file_body = "# " + n.title + "\n\n" + rewritten;
          } else {
            file_body = rewritten;
          }
          if (!file_body.empty() && file_body.back() != '\n') {
            file_body.push_back('\n');
          }

          write_atomic_string(dir / (unique + ".md"), file_body, overwrite);
          ++exported_pages;

          if (children.count(n.id)) {
            write_level(n.id, dir / unique, depth + 1);
          }
        }
      };

  write_level("", target_dir, 0);
  // Emit any disconnected cycle nodes that were unreachable from roots.
  for (size_t idx = 0; idx < nodes.size(); ++idx) {
    if (!visited_export.count(nodes[idx].id)) {
      children["__cycle_roots__"].push_back(idx);
    }
  }
  if (children.count("__cycle_roots__")) {
    write_level("__cycle_roots__", target_dir, 0);
  }
  return json{
      {"targetDir", target_dir.string()},
      {"exportedPages", exported_pages},
      {"exportedBlobs", exported_blobs},
  };
}

json Workspace::import_outline_markdown_tree(const json& request) {
  require_writable();
  const std::string source_dir_str = require_path_field(request, "sourceDir");
  const fs::path source_dir(source_dir_str);
  std::error_code ec;
  if (!fs::is_directory(source_dir, ec) || fs::is_symlink(source_dir, ec)) {
    throw CoreError("bad_request", "sourceDir must be a real directory");
  }

  std::string doc_id;
  bool created_doc = false;
  if (auto existing = optional_string_field(request, "documentId");
      existing && !existing->empty()) {
    if (!safe_id(*existing)) throw CoreError("bad_request", "Invalid documentId");
    require_outline_document(*db_, *existing);
    doc_id = *existing;
  }

  const auto folder_id = optional_string_field(request, "folderId");
  std::optional<std::string> clean_folder;
  if (folder_id && !folder_id->empty()) {
    if (!safe_id(*folder_id) || !find_folder(*folder_id)) {
      throw CoreError("folder_not_found", "Folder not found");
    }
    clean_folder = *folder_id;
  }

  const std::string doc_title =
      optional_string_field(request, "title").value_or(
          source_dir.filename().empty() ? "Imported Outline"
                                        : source_dir.filename().string());
  const std::string clean_doc_title = validate_outline_title(doc_title);

  Transaction tx(*db_);
  BlobStore::PublishRollback blob_rollback;
  if (doc_id.empty()) {
    const int64_t now = now_ms();
    const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
    doc_id = new_uuidv7();
    Statement ds(
        *db_,
        "INSERT INTO documents(id, title, kind, folder_id, favorite, "
        "trashed_at, last_opened_at, created_at, updated_at, paper_json, "
        "brushes_json, cover_json, book_format, source_blob, source_name, "
        "author, original_title, encrypted, page_count, outline_json, "
        "page_labels_json, hlc, local_seq, deleted_at) "
        "VALUES(?, ?, 'outline', ?, 0, NULL, ?, ?, ?, '{}', '{}', NULL, NULL, "
        "NULL, NULL, '', '', 0, 0, NULL, NULL, ?, ?, NULL);");
    ds.bind_text_static(1, doc_id);
    ds.bind_text_static(2, clean_doc_title);
    ds.bind_text_optional(3, clean_folder);
    ds.bind_int64(4, now);
    ds.bind_int64(5, now);
    ds.bind_int64(6, now);
    ds.bind_text_static(7, stamp.hlc);
    ds.bind_int64(8, stamp.local_seq);
    ds.step_done();
    upsert_fts_row(*db_, "doc_meta", doc_id, doc_id, std::nullopt,
                   clean_doc_title);
    created_doc = true;
  }

  int64_t imported_pages = 0;
  int64_t imported_blobs = 0;
  size_t visited_files = 0;
  std::unordered_map<std::string, std::string> local_file_to_sha;
  const fs::path canon_root = fs::weakly_canonical(source_dir, ec);
  if (ec) throw CoreError("bad_request", "Unable to resolve sourceDir");

  auto rewrite_local_links = [&](const std::string& md,
                                 const fs::path& md_dir) -> std::string {
    // Rewrites markdown links `](relative/path.ext)` to `](meowo-blob://<sha>)`.
    std::string out;
    out.reserve(md.size());
    size_t pos = 0;
    while (pos < md.size()) {
      const size_t open = md.find("](", pos);
      if (open == std::string::npos) {
        out.append(md.data() + pos, md.size() - pos);
        break;
      }
      out.append(md.data() + pos, open + 2 - pos);
      const size_t target_start = open + 2;
      const size_t close = md.find(')', target_start);
      if (close == std::string::npos) {
        out.append(md.data() + target_start, md.size() - target_start);
        break;
      }
      const std::string raw_target =
          md.substr(target_start, close - target_start);
      std::string url_part = raw_target;
      std::string rest_part;
      const size_t sp = raw_target.find(' ');
      if (sp != std::string::npos) {
        url_part = raw_target.substr(0, sp);
        rest_part = raw_target.substr(sp);
      }
      const bool is_external =
          url_part.empty() || url_part.find("://") != std::string::npos ||
          url_part[0] == '#' || url_part[0] == '/';
      if (!is_external) {
        std::error_code lec;
        const fs::path rel_p(url_part);
        const bool has_symlink =
            has_symlink_along_relative_path(md_dir, rel_p);
        const fs::path raw_cand = md_dir / rel_p;
        const fs::file_status raw_st = fs::symlink_status(raw_cand, lec);
        const fs::path cand = fs::weakly_canonical(raw_cand, lec);
        bool inside = !has_symlink && !lec &&
                      raw_st.type() == fs::file_type::regular;
        if (inside) {
          auto r_it = canon_root.begin();
          auto c_it = cand.begin();
          for (; r_it != canon_root.end(); ++r_it, ++c_it) {
            if (c_it == cand.end() || *r_it != *c_it) {
              inside = false;
              break;
            }
          }
        }
        if (inside) {
          const std::string key = cand.string();
          std::string sha;
          auto hit = local_file_to_sha.find(key);
          if (hit != local_file_to_sha.end()) {
            sha = hit->second;
          } else {
            const std::string ext = fold_ascii_lower(cand.extension().string());
            const std::string mime = mime_for_ext(ext);
            const std::string bkind = blob_kind_for_mime(mime);
            try {
              const BlobRecord rec = blobs_.put_file(
                  *db_, cand, mime, bkind, false, &blob_rollback);
              sha = rec.sha256;
              local_file_to_sha[key] = sha;
              if (!rec.deduplicated) ++imported_blobs;
            } catch (const CoreError& ce) {
              const std::string& code = ce.code();
              if (code != "asset_too_large" && code != "bad_request" &&
                  code != "invalid_path" && code != "file_not_found") {
                throw;
              }
            }
          }
          if (!sha.empty()) {
            out.append(kBlobScheme);
            out.append(sha);
            out.append(rest_part);
            out.push_back(')');
            pos = close + 1;
            continue;
          }
        }
      }
      out.append(raw_target);
      out.push_back(')');
      pos = close + 1;
    }
    return out;
  };

  std::unordered_map<std::string, std::string> last_sort_key_by_parent;
  auto insert_imported_page =
      [&](const std::optional<std::string>& parent_id, const std::string& title,
          const std::string& md) -> std::string {
    const std::string pid = new_uuidv7();
    const std::string pkey = parent_id.value_or("");
    std::string sk;
    auto sk_it = last_sort_key_by_parent.find(pkey);
    const int64_t now = now_ms();
    if (sk_it == last_sort_key_by_parent.end()) {
      sk = compute_outline_sibling_sort_key(
          *db_, sync_, doc_id, parent_id, "", std::nullopt, std::nullopt, now);
    } else {
      sk = frac_index::after(sk_it->second);
    }
    last_sort_key_by_parent[pkey] = sk;
    const SyncStamp stamp = next_sync_stamp(*db_, sync_, now);
    const std::string clean_title = validate_outline_title(title);
    if (md.size() > kMaxOutlineMarkdownBytes) {
      throw CoreError("bad_request",
                      "Imported markdown exceeds 2 MiB limit");
    }
    const std::string& clean_md = md;
    const int wc = count_outline_words(clean_md);
    const std::string ex = make_outline_excerpt(clean_md);
    Statement ins(
        *db_,
        "INSERT INTO outline_pages(id, document_id, parent_id, sort_key, title, "
        "icon, cover_json, content_markdown, pinned, is_template, archived_at, "
        "trashed_at, created_at, updated_at, hlc, local_seq, deleted_at, "
        "word_count, excerpt) "
        "VALUES(?, ?, ?, ?, ?, '', NULL, ?, 0, 0, NULL, NULL, ?, ?, ?, ?, NULL, ?, ?);");
    ins.bind_text_static(1, pid);
    ins.bind_text_static(2, doc_id);
    ins.bind_text_optional(3, parent_id);
    ins.bind_text_static(4, sk);
    ins.bind_text_static(5, clean_title);
    ins.bind_text_static(6, clean_md);
    ins.bind_int64(7, now);
    ins.bind_int64(8, now);
    ins.bind_text_static(9, stamp.hlc);
    ins.bind_int64(10, stamp.local_seq);
    ins.bind_int(11, wc);
    ins.bind_text_static(12, ex);
    ins.step_done();
    sync_outline_page_blobs(*db_, pid, doc_id, clean_md, std::nullopt);
    sync_outline_page_indexes(*db_, pid, doc_id, clean_title, clean_md, true,
                              now);
    ++imported_pages;
    return pid;
  };

  std::function<void(const fs::path&, const std::optional<std::string>&, int)>
      walk = [&](const fs::path& dir,
                 const std::optional<std::string>& parent_id, int depth) {
        if (depth > kMaxOutlineTreeImportDepth ||
            visited_files >= kMaxOutlineTreeImportFiles) {
          return;
        }
        std::vector<fs::path> md_files;
        std::vector<fs::path> sub_dirs;
        std::error_code dec;
        for (const auto& entry : fs::directory_iterator(dir, dec)) {
          if (dec) break;
          const std::string name = entry.path().filename().string();
          if (name.empty() || name[0] == '.') continue;
          std::error_code sec;
          const auto st = fs::symlink_status(entry.path(), sec);
          if (sec || st.type() == fs::file_type::symlink) continue;
          if (st.type() == fs::file_type::directory) {
            if (depth == 0 && fold_ascii_lower(name) == "assets") continue;
            sub_dirs.push_back(entry.path());
          } else if (st.type() == fs::file_type::regular) {
            const std::string ext =
                fold_ascii_lower(entry.path().extension().string());
            if (ext == ".md" || ext == ".markdown") {
              md_files.push_back(entry.path());
            }
          }
        }
        std::sort(md_files.begin(), md_files.end());
        std::sort(sub_dirs.begin(), sub_dirs.end());

        std::unordered_map<std::string, std::string> stem_to_page_id;
        for (const auto& file : md_files) {
          if (visited_files >= kMaxOutlineTreeImportFiles) break;
          ++visited_files;
          std::string raw = read_text_file_bounded(file, kMaxOutlineMarkdownBytes);
          std::string title = file.stem().string();
          // Strip leading H1 matching title.
          if (raw.rfind("# ", 0) == 0) {
            const size_t nl = raw.find('\n');
            if (nl != std::string::npos) {
              const std::string h1 = trim(raw.substr(2, nl - 2));
              if (!h1.empty()) title = h1;
              size_t body_start = nl + 1;
              while (body_start < raw.size() &&
                     (raw[body_start] == '\r' || raw[body_start] == '\n')) {
                ++body_start;
              }
              raw = raw.substr(body_start);
            }
          }
          const std::string rewritten = rewrite_local_links(raw, dir);
          const std::string pid = insert_imported_page(parent_id, title, rewritten);
          stem_to_page_id[fold_ascii_lower(file.stem().string())] = pid;
        }
        for (const auto& sd : sub_dirs) {
          const std::string key = fold_ascii_lower(sd.filename().string());
          auto it = stem_to_page_id.find(key);
          std::string sub_parent;
          if (it != stem_to_page_id.end()) {
            sub_parent = it->second;
          } else {
            sub_parent =
                insert_imported_page(parent_id, sd.filename().string(), "");
          }
          walk(sd, sub_parent, depth + 1);
        }
      };

  walk(source_dir, std::nullopt, 0);
  refresh_outline_doc_stats(*db_, sync_, doc_id, now_ms());
  tx.commit();
  blob_rollback.disarm();

  json doc_meta;
  {
    Statement ds(
        *db_,
        "SELECT id, title, kind, created_at, updated_at, folder_id, favorite, "
        "trashed_at, last_opened_at, page_count, book_format, author "
        "FROM documents WHERE id = ? LIMIT 1;");
    ds.bind_text_static(1, doc_id);
    ds.step_row();
    doc_meta = summary_from_statement(ds);
  }
  return json{
      {"document", std::move(doc_meta)},
      {"createdDocument", created_doc},
      {"importedPages", imported_pages},
      {"importedBlobs", imported_blobs},
  };
}

}  // namespace meowo
