#include "apkg_io.h"

#include "common/error.h"
#include "common/platform_fs.h"
#include "common/sqlite.h"
#include "common/util.h"

#ifdef MEOWO_HAS_MUPDF
#include <mupdf/fitz.h>
#endif

#include <algorithm>
#include <array>
#include <cctype>
#include <chrono>
#include <cstdint>
#include <cstring>
#include <fstream>
#include <string>
#include <string_view>
#include <system_error>
#include <unordered_map>
#include <vector>

namespace fs = std::filesystem;

namespace meowo {

namespace {

constexpr uintmax_t kMaxApkgFileBytes = 128ull * 1024ull * 1024ull;
constexpr size_t kMaxAnkiDbBytes = 64ull * 1024ull * 1024ull;
constexpr size_t kStreamChunkBytes = 256ull * 1024ull;
constexpr size_t kMaxFrontBytes = 32ull * 1024ull;
constexpr size_t kMaxBackBytes = 64ull * 1024ull;
constexpr size_t kMaxDeckBytes = 64;

struct ScopedFileCleanup {
  fs::path path;
  bool armed = false;
  ~ScopedFileCleanup() {
    if (!armed || path.empty()) return;
    std::error_code ec;
    fs::remove(path, ec);
    fs::path wal = path;
    wal.concat("-wal");
    fs::remove(wal, ec);
    fs::path shm = path;
    shm.concat("-shm");
    fs::remove(shm, ec);
  }
};

std::string path_to_utf8(const fs::path& p) {
  const auto u8 = p.u8string();
  return std::string(reinterpret_cast<const char*>(u8.data()), u8.size());
}

std::string ascii_lower(std::string_view sv) {
  std::string out;
  out.reserve(sv.size());
  for (char c : sv) {
    if (c >= 'A' && c <= 'Z') {
      out.push_back(static_cast<char>(c - 'A' + 'a'));
    } else {
      out.push_back(c);
    }
  }
  return out;
}

std::string strip_nul_bytes(const std::string& raw) {
  std::string out;
  out.reserve(raw.size());
  for (char c : raw) {
    if (c != '\0') out.push_back(c);
  }
  return out;
}

std::string truncate_utf8_safe(const std::string& input, size_t max_bytes) {
  if (input.size() <= max_bytes) return input;
  size_t end = max_bytes;
  while (end > 0 &&
         (static_cast<unsigned char>(input[end]) & 0xC0u) == 0x80u) {
    --end;
  }
  return input.substr(0, end);
}

void append_utf8_codepoint(std::string& out, uint32_t cp) {
  if (cp == 0 || cp > 0x10FFFFu || (cp >= 0xD800u && cp <= 0xDFFFu)) return;
  if (cp <= 0x7Fu) {
    out.push_back(static_cast<char>(cp));
  } else if (cp <= 0x7FFu) {
    out.push_back(static_cast<char>(0xC0u | (cp >> 6)));
    out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
  } else if (cp <= 0xFFFFu) {
    out.push_back(static_cast<char>(0xE0u | (cp >> 12)));
    out.push_back(static_cast<char>(0x80u | ((cp >> 6) & 0x3Fu)));
    out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
  } else {
    out.push_back(static_cast<char>(0xF0u | (cp >> 18)));
    out.push_back(static_cast<char>(0x80u | ((cp >> 12) & 0x3Fu)));
    out.push_back(static_cast<char>(0x80u | ((cp >> 6) & 0x3Fu)));
    out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
  }
}

std::string decode_html_entities(const std::string& s) {
  std::string out;
  out.reserve(s.size());
  for (size_t i = 0; i < s.size();) {
    if (s[i] == '&') {
      const size_t semi = s.find(';', i + 1);
      if (semi != std::string::npos && semi - i <= 12) {
        const std::string ent = s.substr(i + 1, semi - i - 1);
        if (ent == "nbsp") {
          out.push_back(' ');
          i = semi + 1;
          continue;
        }
        if (ent == "amp") {
          out.push_back('&');
          i = semi + 1;
          continue;
        }
        if (ent == "lt") {
          out.push_back('<');
          i = semi + 1;
          continue;
        }
        if (ent == "gt") {
          out.push_back('>');
          i = semi + 1;
          continue;
        }
        if (ent == "quot") {
          out.push_back('"');
          i = semi + 1;
          continue;
        }
        if (ent == "apos") {
          out.push_back('\'');
          i = semi + 1;
          continue;
        }
        if (ent == "mdash") {
          out.append("\xE2\x80\x94");
          i = semi + 1;
          continue;
        }
        if (ent == "ndash") {
          out.append("\xE2\x80\x93");
          i = semi + 1;
          continue;
        }
        if (ent == "hellip") {
          out.append("\xE2\x80\xA6");
          i = semi + 1;
          continue;
        }
        if (ent == "times") {
          out.append("\xC3\x97");
          i = semi + 1;
          continue;
        }
        if (ent == "divide") {
          out.append("\xC3\xB7");
          i = semi + 1;
          continue;
        }
        if (ent == "plusmn") {
          out.append("\xC2\xB1");
          i = semi + 1;
          continue;
        }
        if (ent == "rarr") {
          out.append("\xE2\x86\x92");
          i = semi + 1;
          continue;
        }
        if (ent == "larr") {
          out.append("\xE2\x86\x90");
          i = semi + 1;
          continue;
        }
        if (ent.size() >= 2 && ent[0] == '#') {
          uint32_t cp = 0;
          bool ok = false;
          if ((ent[1] == 'x' || ent[1] == 'X') && ent.size() >= 3) {
            ok = true;
            for (size_t k = 2; k < ent.size(); ++k) {
              const char h = ent[k];
              uint32_t d = 0;
              if (h >= '0' && h <= '9') d = static_cast<uint32_t>(h - '0');
              else if (h >= 'a' && h <= 'f') d = static_cast<uint32_t>(h - 'a' + 10);
              else if (h >= 'A' && h <= 'F') d = static_cast<uint32_t>(h - 'A' + 10);
              else {
                ok = false;
                break;
              }
              cp = (cp << 4) | d;
              if (cp > 0x10FFFFu) {
                ok = false;
                break;
              }
            }
          } else {
            ok = true;
            for (size_t k = 1; k < ent.size(); ++k) {
              if (ent[k] < '0' || ent[k] > '9') {
                ok = false;
                break;
              }
              cp = cp * 10u + static_cast<uint32_t>(ent[k] - '0');
              if (cp > 0x10FFFFu) {
                ok = false;
                break;
              }
            }
          }
          if (ok && cp > 0 && cp <= 0x10FFFFu &&
              !(cp >= 0xD800u && cp <= 0xDFFFu)) {
            append_utf8_codepoint(out, cp);
            i = semi + 1;
            continue;
          }
        }
      }
    }
    out.push_back(s[i]);
    ++i;
  }
  return out;
}

std::string extract_html_attr(const std::string& raw_tag,
                              const std::string& attr_name) {
  const std::string lower = ascii_lower(raw_tag);
  const std::string needle = attr_name + "=";
  const size_t pos = lower.find(needle);
  if (pos == std::string::npos) return {};
  size_t val_start = pos + needle.size();
  while (val_start < raw_tag.size() &&
         std::isspace(static_cast<unsigned char>(raw_tag[val_start]))) {
    ++val_start;
  }
  if (val_start >= raw_tag.size()) return {};
  if (raw_tag[val_start] == '"' || raw_tag[val_start] == '\'') {
    const char quote = raw_tag[val_start];
    const size_t end = raw_tag.find(quote, val_start + 1);
    if (end == std::string::npos) return {};
    return trim(raw_tag.substr(val_start + 1, end - val_start - 1));
  }
  size_t end = val_start;
  while (end < raw_tag.size() &&
         !std::isspace(static_cast<unsigned char>(raw_tag[end])) &&
         raw_tag[end] != '/') {
    ++end;
  }
  return trim(raw_tag.substr(val_start, end - val_start));
}

std::string strip_anki_sound_tags(const std::string& s) {
  std::string out;
  out.reserve(s.size());
  for (size_t i = 0; i < s.size();) {
    if (s.compare(i, 7, "[sound:") == 0) {
      const size_t close = s.find(']', i + 7);
      if (close != std::string::npos && close - i < 256) {
        i = close + 1;
        continue;
      }
    }
    out.push_back(s[i]);
    ++i;
  }
  return out;
}

// Converts Anki field HTML + MathJax delimiters into clean Meowo Markdown
// while keeping `{{cN::answer::hint}}` syntax 100% intact and stripping NULs.
std::string anki_html_to_markdown(const std::string& raw) {
  const std::string s = strip_anki_sound_tags(
      sanitize_utf8(strip_nul_bytes(raw)));
  std::string out;
  out.reserve(s.size());

  bool skip_block = false;
  std::string skip_tag;

  for (size_t i = 0; i < s.size();) {
    if (!skip_block && s[i] == '\\' && i + 1 < s.size()) {
      const char next = s[i + 1];
      if (next == '(' || next == ')') {
        out.push_back('$');
        i += 2;
        continue;
      }
      if (next == '[' || next == ']') {
        out.append("$$");
        i += 2;
        continue;
      }
    }
    if (s[i] == '<') {
      const size_t gt = s.find('>', i + 1);
      if (gt != std::string::npos) {
        const std::string raw_tag = trim(s.substr(i + 1, gt - i - 1));
        const bool closing = !raw_tag.empty() && raw_tag.front() == '/';
        size_t name_start = closing ? 1 : 0;
        while (name_start < raw_tag.size() &&
               std::isspace(static_cast<unsigned char>(raw_tag[name_start]))) {
          ++name_start;
        }
        size_t name_end = name_start;
        while (name_end < raw_tag.size() &&
               !std::isspace(static_cast<unsigned char>(raw_tag[name_end])) &&
               raw_tag[name_end] != '/') {
          ++name_end;
        }
        const std::string tag =
            ascii_lower(std::string_view(raw_tag).substr(
                name_start, name_end - name_start));

        if (skip_block) {
          if (closing && tag == skip_tag) {
            skip_block = false;
            skip_tag.clear();
          }
          i = gt + 1;
          continue;
        }
        if (!closing && (tag == "style" || tag == "script")) {
          skip_block = true;
          skip_tag = tag;
          i = gt + 1;
          continue;
        }
        if (tag == "br") {
          out.push_back('\n');
        } else if (tag == "p" || tag == "div" || tag == "li" || tag == "tr") {
          if (!out.empty() && out.back() != '\n') out.push_back('\n');
          if (!closing && tag == "li") out.append("- ");
        } else if (tag == "b" || tag == "strong") {
          out.append("**");
        } else if (tag == "i" || tag == "em") {
          out.push_back('*');
        } else if (tag == "code") {
          out.push_back('`');
        } else if (!closing && tag == "img") {
          const std::string alt = extract_html_attr(raw_tag, "alt");
          if (!alt.empty()) {
            out.append(alt);
          }
        }
        i = gt + 1;
        continue;
      }
    }
    if (!skip_block) {
      if (s[i] == '\r') {
        ++i;
        continue;
      }
      out.push_back(s[i]);
    }
    ++i;
  }

  out = decode_html_entities(out);
  std::string compact;
  compact.reserve(out.size());
  int nl_run = 0;
  for (char c : out) {
    if (c == '\n') {
      ++nl_run;
      if (nl_run <= 2) compact.push_back('\n');
    } else {
      nl_run = 0;
      compact.push_back(c);
    }
  }
  return trim(compact);
}

// Strips internal ```meowo-occlusion ... ``` JSON fences on export, emitting
// any user caption or a clean `[Image Occlusion #N/M]` summary instead.
std::string sanitize_occlusion_for_anki(const std::string& md) {
  const std::string tag = "```meowo-occlusion";
  const size_t start = md.find(tag);
  if (start == std::string::npos) return md;
  const size_t line_end = md.find('\n', start);
  if (line_end == std::string::npos) return md;
  const size_t close = md.find("\n```", line_end + 1);
  if (close == std::string::npos) return md;

  const std::string payload =
      trim(md.substr(line_end + 1, close - (line_end + 1)));
  std::string remaining =
      trim(md.substr(0, start) + "\n" + md.substr(close + 4));
  if (!remaining.empty()) return remaining;

  auto parsed = json::parse(payload, nullptr, false);
  if (parsed.is_object() && parsed.contains("active") &&
      parsed["active"].is_number_integer() && parsed.contains("masks") &&
      parsed["masks"].is_array() && !parsed["masks"].empty()) {
    const int64_t active = parsed["active"].get<int64_t>() + 1;
    const size_t total = parsed["masks"].size();
    return "[Image Occlusion #" + std::to_string(active) + "/" +
           std::to_string(total) + "]";
  }
  return "[Image Occlusion]";
}

// Converts Meowo Markdown math delimiters (`$...$` / `$$...$$`) to Anki
// MathJax (`\(...\)` / `\[...\]`) outside backtick code spans, then HTML-escapes.
std::string markdown_to_anki_html(const std::string& raw) {
  const std::string s = sanitize_occlusion_for_anki(raw);
  std::string converted;
  converted.reserve(s.size() + 16);

  for (size_t i = 0; i < s.size();) {
    if (s[i] == '`') {
      size_t ticks = 0;
      while (i + ticks < s.size() && s[i + ticks] == '`') ++ticks;
      const std::string fence(ticks, '`');
      const size_t close = s.find(fence, i + ticks);
      if (close != std::string::npos) {
        converted.append(s, i, close + ticks - i);
        i = close + ticks;
        continue;
      }
      converted.append(s, i, ticks);
      i += ticks;
      continue;
    }
    if (s[i] == '\\' && i + 1 < s.size() && s[i + 1] == '$') {
      converted.push_back('$');
      i += 2;
      continue;
    }
    if (s[i] == '$' && i + 1 < s.size() && s[i + 1] == '$') {
      const size_t close = s.find("$$", i + 2);
      if (close != std::string::npos && close > i + 2) {
        converted.append("\\[");
        converted.append(s, i + 2, close - (i + 2));
        converted.append("\\]");
        i = close + 2;
        continue;
      }
    }
    if (s[i] == '$' && i + 1 < s.size() &&
        !std::isspace(static_cast<unsigned char>(s[i + 1]))) {
      size_t close = std::string::npos;
      for (size_t j = i + 1; j < s.size(); ++j) {
        if (s[j] == '\\' && j + 1 < s.size()) {
          ++j;
          continue;
        }
        if (s[j] == '\n') break;
        if (s[j] == '$' && !std::isspace(static_cast<unsigned char>(s[j - 1]))) {
          close = j;
          break;
        }
      }
      if (close != std::string::npos) {
        converted.append("\\(");
        converted.append(s, i + 1, close - (i + 1));
        converted.append("\\)");
        i = close + 1;
        continue;
      }
    }
    converted.push_back(s[i]);
    ++i;
  }

  std::string out;
  out.reserve(converted.size() + 16);
  for (char c : converted) {
    if (c == '&') {
      out.append("&amp;");
    } else if (c == '<') {
      out.append("&lt;");
    } else if (c == '>') {
      out.append("&gt;");
    } else if (c == '\r') {
      continue;
    } else if (c == '\n') {
      out.append("<br>");
    } else {
      out.push_back(c);
    }
  }
  return out;
}

bool strip_cloze_marker_cpp(const std::string& md, int& out_ord,
                            std::string& out_body) {
  out_ord = 0;
  out_body = md;
  const std::string trimmed = trim(md);
  if (trimmed.rfind("<!--", 0) == 0) {
    const size_t end = trimmed.find("-->");
    if (end != std::string::npos && end < 24) {
      const std::string inner = trim(trimmed.substr(4, end - 4));
      if (inner.size() >= 3 && (inner[0] == 'c' || inner[0] == 'C') &&
          inner[1] == ':') {
        int val = 0;
        bool ok = true;
        for (size_t k = 2; k < inner.size(); ++k) {
          if (inner[k] < '0' || inner[k] > '9') {
            ok = false;
            break;
          }
          val = val * 10 + (inner[k] - '0');
        }
        if (ok && val >= 1 && val <= 99) {
          out_ord = val - 1;
          size_t body_start = end + 3;
          while (body_start < trimmed.size() &&
                 (trimmed[body_start] == '\r' || trimmed[body_start] == '\n')) {
            ++body_start;
          }
          out_body = trimmed.substr(body_start);
        }
      }
    }
  }
  return out_body.find("{{c") != std::string::npos;
}

std::string normalize_anki_deck(const std::string& raw_deck,
                                const std::string& default_deck) {
  std::string s = trim(sanitize_utf8(strip_nul_bytes(raw_deck)));
  if (s.empty() || s == "Default") {
    s = trim(sanitize_utf8(strip_nul_bytes(default_deck)));
  }
  std::string out;
  out.reserve(s.size());
  for (size_t i = 0; i < s.size();) {
    if (i + 1 < s.size() && s[i] == ':' && s[i + 1] == ':') {
      out.append(" / ");
      i += 2;
    } else if (s[i] == '\r' || s[i] == '\n' || s[i] == '\t') {
      out.push_back(' ');
      ++i;
    } else {
      out.push_back(s[i]);
      ++i;
    }
  }
  return trim(truncate_utf8_safe(out, kMaxDeckBytes));
}

int64_t simple_field_checksum(const std::string& field) {
  uint32_t h = 2166136261u;
  for (unsigned char c : field) {
    h ^= c;
    h *= 16777619u;
  }
  return static_cast<int64_t>(h & 0x7FFFFFFFu);
}

#ifdef MEOWO_HAS_MUPDF
void silence_mupdf_log(void*, const char*) {}

struct ExclusiveOutputSink {
  ExclusiveFile* file = nullptr;
  int64_t written = 0;
  std::string error;
};

void exclusive_sink_write(fz_context* ctx, void* state, const void* data,
                          size_t n) {
  auto* sink = static_cast<ExclusiveOutputSink*>(state);
  if (n == 0) return;
  if (!sink->file->write_all(data, n, sink->error)) {
    fz_throw(ctx, FZ_ERROR_GENERIC, "zip write failed");
  }
  sink->written += static_cast<int64_t>(n);
}

int64_t exclusive_sink_tell(fz_context*, void* state) {
  auto* sink = static_cast<ExclusiveOutputSink*>(state);
  return sink->written;
}
#endif

}  // namespace

ApkgImportBatch read_apkg_file(const fs::path& source_path,
                               const fs::path& temp_dir,
                               const std::string& default_deck,
                               int64_t max_cards) {
#ifndef MEOWO_HAS_MUPDF
  (void)source_path;
  (void)temp_dir;
  (void)default_deck;
  (void)max_cards;
  throw CoreError("unsupported_format",
                  "Anki .apkg import requires MuPDF archive support");
#else
  std::error_code ec;
  const fs::file_status st = fs::symlink_status(source_path, ec);
  if (ec || !fs::exists(st)) {
    throw CoreError("file_not_found", "Anki .apkg file not found");
  }
  if (!fs::is_regular_file(st)) {
    throw CoreError("bad_request", "Anki .apkg source must be a regular file");
  }
  const uintmax_t file_size = fs::file_size(source_path, ec);
  if (ec || file_size == 0 || file_size > kMaxApkgFileBytes) {
    throw CoreError("file_too_large",
                    "Anki .apkg file is empty or exceeds 128 MiB limit");
  }

  fs::create_directories(temp_dir, ec);
  const fs::path db_temp =
      temp_dir / ("apkg-import-" + new_id() + ".sqlite");
  ScopedFileCleanup db_cleanup{db_temp, false};

  fz_context* ctx = fz_new_context(nullptr, nullptr, FZ_STORE_DEFAULT);
  if (!ctx) {
    throw CoreError("storage_failed", "Failed to initialize archive context");
  }
  fz_set_error_callback(ctx, silence_mupdf_log, nullptr);
  fz_set_warning_callback(ctx, silence_mupdf_log, nullptr);

  fz_archive* arch = nullptr;
  fz_stream* entry_stream = nullptr;
  bool has_zstd_only_stub = false;
  std::string mupdf_err;
  std::string io_err;
  size_t total_extracted = 0;
  bool bad_magic = false;
  bool oversized = false;

  {
    ExclusiveFile out_file;
    fz_try(ctx) {
      const std::string utf8_src = path_to_utf8(source_path);
      arch = fz_open_zip_archive(ctx, utf8_src.c_str());
      const bool has_anki21 =
          fz_has_archive_entry(ctx, arch, "collection.anki21") != 0;
      const bool has_anki2 =
          fz_has_archive_entry(ctx, arch, "collection.anki2") != 0;
      const bool has_anki21b =
          fz_has_archive_entry(ctx, arch, "collection.anki21b") != 0;

      const char* chosen = nullptr;
      if (has_anki21) {
        chosen = "collection.anki21";
      } else if (has_anki2) {
        chosen = "collection.anki2";
        has_zstd_only_stub = has_anki21b;
      } else if (has_anki21b) {
        mupdf_err = "anki21b_unsupported";
      } else {
        mupdf_err = "missing_collection";
      }

      if (chosen != nullptr) {
        // Bounded 256 KiB streaming extraction (ZIP-bomb immune: never relies on
        // untrusted ZIP central directory uncompressed size!).
        entry_stream = fz_open_archive_entry(ctx, arch, chosen);
        if (!out_file.open_exclusive(db_temp, true, io_err)) {
          mupdf_err = "stage_open_failed";
        } else {
          db_cleanup.armed = true;
          std::vector<unsigned char> chunk(kStreamChunkBytes);
          while (true) {
            const size_t n = fz_read(ctx, entry_stream, chunk.data(), chunk.size());
            if (n == 0) break;
            if (total_extracted == 0) {
              if (n < 16 || std::memcmp(chunk.data(), "SQLite format 3\0", 16) != 0) {
                bad_magic = true;
                break;
              }
            }
            if (total_extracted + n > kMaxAnkiDbBytes) {
              oversized = true;
              break;
            }
            if (!out_file.write_all(chunk.data(), n, io_err)) {
              mupdf_err = "stage_write_failed";
              break;
            }
            total_extracted += n;
          }
          if (!out_file.close_only(io_err) && mupdf_err.empty()) {
            mupdf_err = "stage_close_failed";
          }
        }
      }
    }
    fz_catch(ctx) {
      mupdf_err = fz_caught_message(ctx);
    }

    if (entry_stream) fz_drop_stream(ctx, entry_stream);
    if (arch) fz_drop_archive(ctx, arch);
    fz_drop_context(ctx);
  }

  if (mupdf_err == "anki21b_unsupported") {
    throw CoreError("unsupported_format",
                    "Anki 23+ ZSTD (.anki21b) packages must be exported with "
                    "legacy Anki 2.1 compatibility checked");
  }
  if (mupdf_err == "stage_open_failed" || mupdf_err == "stage_write_failed" ||
      mupdf_err == "stage_close_failed") {
    throw CoreError("storage_failed",
                    "Failed to stage Anki database: " + io_err);
  }
  if (!mupdf_err.empty()) {
    throw CoreError("invalid_document_format",
                    "Invalid Anki .apkg archive: " + mupdf_err);
  }
  if (bad_magic || oversized || total_extracted < 100) {
    throw CoreError("invalid_document_format",
                    "Anki collection database is corrupt or exceeds 64 MiB");
  }

  Database anki_db = Database::open_readonly(db_temp);

  std::unordered_map<int64_t, std::string> deck_names;
  std::unordered_map<int64_t, bool> cloze_models;
  try {
    Statement col_stmt(anki_db.get(), "SELECT decks, models FROM col LIMIT 1;");
    if (col_stmt.step_row()) {
      auto decks_json = json::parse(col_stmt.column_text(0), nullptr, false);
      if (decks_json.is_object()) {
        for (auto it = decks_json.begin(); it != decks_json.end(); ++it) {
          if (it.value().is_object() && it.value().contains("name") &&
              it.value()["name"].is_string()) {
            try {
              const int64_t did = std::stoll(it.key());
              deck_names[did] = it.value()["name"].get<std::string>();
            } catch (...) {
            }
          }
        }
      }
      auto models_json = json::parse(col_stmt.column_text(1), nullptr, false);
      if (models_json.is_object()) {
        for (auto it = models_json.begin(); it != models_json.end(); ++it) {
          if (it.value().is_object()) {
            try {
              const int64_t mid = std::stoll(it.key());
              const int type_val = it.value().value("type", 0);
              cloze_models[mid] = (type_val == 1);
            } catch (...) {
            }
          }
        }
      }
    }
  } catch (const std::exception&) {
    throw CoreError("invalid_document_format",
                    "Anki package is missing a valid col table");
  }

  ApkgImportBatch batch;
  const int64_t limit = std::clamp<int64_t>(max_cards, 1, 5000);
  Statement query(
      anki_db.get(),
      "SELECT c.did, c.ord, n.mid, n.flds "
      "FROM cards c JOIN notes n ON c.nid = n.id "
      "ORDER BY c.id ASC;");

  while (query.step_row()) {
    if (static_cast<int64_t>(batch.cards.size()) >= limit) {
      batch.skipped_count++;
      continue;
    }
    const int64_t did = query.column_int64(0);
    const int64_t ord = query.column_int64(1);
    const int64_t mid = query.column_int64(2);
    const std::string flds = query.column_text(3);

    std::vector<std::string> fields;
    size_t pos = 0;
    while (pos <= flds.size()) {
      const size_t sep = flds.find('\x1f', pos);
      if (sep == std::string::npos) {
        fields.push_back(flds.substr(pos));
        break;
      }
      fields.push_back(flds.substr(pos, sep - pos));
      pos = sep + 1;
    }
    if (fields.empty()) {
      batch.skipped_count++;
      continue;
    }

    const bool is_cloze =
        (cloze_models.count(mid) && cloze_models[mid]) ||
        fields[0].find("{{c") != std::string::npos;

    std::string front = anki_html_to_markdown(fields[0]);
    std::string back =
        fields.size() >= 2 ? anki_html_to_markdown(fields[1]) : std::string{};

    if (has_zstd_only_stub &&
        front.find("Please update to the latest Anki version") !=
            std::string::npos) {
      throw CoreError("unsupported_format",
                      "Anki 23+ ZSTD (.anki21b) packages must be exported with "
                      "legacy Anki 2.1 compatibility checked");
    }

    if (front.empty()) {
      batch.skipped_count++;
      continue;
    }
    if (is_cloze) {
      if (ord > 0 && ord < 99) {
        front = "<!--c:" + std::to_string(ord + 1) + "-->\n" + front;
      }
      if (back.empty()) {
        back = "Cloze #" + std::to_string(ord + 1);
      }
    } else if (back.empty()) {
      batch.skipped_count++;
      continue;
    }

    const std::string raw_deck =
        deck_names.count(did) ? deck_names[did] : std::string{};
    ApkgImportedCard card;
    card.front_markdown = truncate_utf8_safe(front, kMaxFrontBytes);
    card.back_markdown = truncate_utf8_safe(back, kMaxBackBytes);
    card.deck = normalize_anki_deck(raw_deck, default_deck);
    batch.cards.push_back(std::move(card));
  }

  return batch;
#endif
}

int64_t write_apkg_file(const std::vector<ApkgExportCard>& cards,
                        const fs::path& temp_zip_path,
                        const fs::path& temp_dir) {
#ifndef MEOWO_HAS_MUPDF
  (void)cards;
  (void)temp_zip_path;
  (void)temp_dir;
  throw CoreError("unsupported_format",
                  "Anki .apkg export requires MuPDF archive support");
#else
  std::error_code ec;
  fs::create_directories(temp_dir, ec);
  const fs::path db_temp =
      temp_dir / ("apkg-export-" + new_id() + ".sqlite");
  ScopedFileCleanup db_cleanup{db_temp, false};

  // Exclusively reserve db_temp BEFORE SQLite opens it (never clobbers or
  // follows symlinks, and arms cleanup only after creation succeeds).
  {
    ExclusiveFile db_reserve;
    std::string io_err;
    if (!db_reserve.open_exclusive(db_temp, true, io_err)) {
      throw CoreError("storage_export_failed",
                      "Failed to create staged Anki database: " + io_err);
    }
    db_cleanup.armed = true;
    if (!db_reserve.close_only(io_err)) {
      throw CoreError("storage_export_failed",
                      "Failed to prepare staged Anki database: " + io_err);
    }
  }

  const int64_t now_s = now_ms() / 1000;
  constexpr int64_t kBasicModelId = 1700000000001LL;
  constexpr int64_t kClozeModelId = 1700000000002LL;

  std::unordered_map<std::string, int64_t> deck_ids;
  deck_ids[""] = 1;
  int64_t next_did = 1700000100001LL;
  for (const auto& c : cards) {
    const std::string d = trim(c.deck);
    if (!d.empty() && !deck_ids.count(d)) {
      deck_ids[d] = next_did++;
    }
  }

  json decks_json = json::object();
  decks_json["1"] = {
      {"id", 1}, {"mod", now_s}, {"name", "Default"}, {"usn", 0},
      {"lrnToday", json::array({0, 0})}, {"revToday", json::array({0, 0})},
      {"newToday", json::array({0, 0})}, {"timeToday", json::array({0, 0})},
      {"collapsed", false}, {"desc", ""}, {"dyn", 0}, {"conf", 1},
  };
  for (const auto& [name, did] : deck_ids) {
    if (did == 1) continue;
    decks_json[std::to_string(did)] = {
        {"id", did}, {"mod", now_s}, {"name", name}, {"usn", 0},
        {"lrnToday", json::array({0, 0})}, {"revToday", json::array({0, 0})},
        {"newToday", json::array({0, 0})}, {"timeToday", json::array({0, 0})},
        {"collapsed", false}, {"desc", ""}, {"dyn", 0}, {"conf", 1},
    };
  }

  json models_json = json::object();
  models_json[std::to_string(kBasicModelId)] = {
      {"id", kBasicModelId},
      {"name", "Meowo Basic"},
      {"type", 0},
      {"mod", now_s},
      {"usn", 0},
      {"sortf", 0},
      {"did", 1},
      {"tmpls",
       json::array({{{"name", "Card 1"},
                     {"ord", 0},
                     {"qfmt", "{{Front}}"},
                     {"afmt", "{{FrontSide}}<hr id=answer>{{Back}}"},
                     {"bqfmt", ""},
                     {"bafmt", ""},
                     {"did", nullptr}}})},
      {"flds",
       json::array({{{"name", "Front"},
                     {"ord", 0},
                     {"sticky", false},
                     {"rtl", false},
                     {"font", "Arial"},
                     {"size", 20}},
                    {{"name", "Back"},
                     {"ord", 1},
                     {"sticky", false},
                     {"rtl", false},
                     {"font", "Arial"},
                     {"size", 20}}})},
      {"css", ".card { font-family: sans-serif; font-size: 18px; }"},
      {"latexPre", ""},
      {"latexPost", ""},
      {"tags", json::array()},
      {"vers", json::array()},
  };
  models_json[std::to_string(kClozeModelId)] = {
      {"id", kClozeModelId},
      {"name", "Meowo Cloze"},
      {"type", 1},
      {"mod", now_s},
      {"usn", 0},
      {"sortf", 0},
      {"did", 1},
      {"tmpls",
       json::array({{{"name", "Cloze"},
                     {"ord", 0},
                     {"qfmt", "{{cloze:Text}}"},
                     {"afmt", "{{cloze:Text}}<br>{{Extra}}"},
                     {"bqfmt", ""},
                     {"bafmt", ""},
                     {"did", nullptr}}})},
      {"flds",
       json::array({{{"name", "Text"},
                     {"ord", 0},
                     {"sticky", false},
                     {"rtl", false},
                     {"font", "Arial"},
                     {"size", 20}},
                    {{"name", "Extra"},
                     {"ord", 1},
                     {"sticky", false},
                     {"rtl", false},
                     {"font", "Arial"},
                     {"size", 20}}})},
      {"css",
       ".card { font-family: sans-serif; font-size: 18px; } "
       ".cloze { font-weight: bold; color: #2e7d52; }"},
      {"latexPre", ""},
      {"latexPost", ""},
      {"tags", json::array()},
      {"vers", json::array()},
  };

  json dconf_json = json::object();
  dconf_json["1"] = {
      {"id", 1}, {"mod", now_s}, {"name", "Default"}, {"usn", 0},
      {"maxTaken", 60}, {"autoplay", true}, {"timer", 0}, {"replayq", true},
      {"new", {{"burst", 0}, {"delays", json::array({1, 10})}, {"ints", json::array({1, 4, 7})}, {"initialFactor", 2500}, {"order", 1}, {"perDay", 20}}},
      {"rev", {{"perDay", 200}, {"ease4", 1.3}, {"fuzz", 0.05}, {"minSpace", 1}, {"ivlFct", 1}, {"maxIvl", 36500}}},
      {"lapse", {{"delays", json::array({10})}, {"mult", 0}, {"minInt", 1}, {"leechFails", 8}, {"leechAction", 0}}},
  };

  {
    Database anki_db(db_temp);
    anki_db.exec("PRAGMA journal_mode=DELETE; PRAGMA synchronous=OFF;");
    Transaction tx(anki_db);
    anki_db.exec(
        "CREATE TABLE col ("
        "  id INTEGER PRIMARY KEY, crt INTEGER NOT NULL, mod INTEGER NOT NULL,"
        "  scm INTEGER NOT NULL, ver INTEGER NOT NULL, dty INTEGER NOT NULL,"
        "  usn INTEGER NOT NULL, ls INTEGER NOT NULL, conf TEXT NOT NULL,"
        "  models TEXT NOT NULL, decks TEXT NOT NULL, dconf TEXT NOT NULL,"
        "  tags TEXT NOT NULL);"
        "CREATE TABLE notes ("
        "  id INTEGER PRIMARY KEY, guid TEXT NOT NULL, mid INTEGER NOT NULL,"
        "  mod INTEGER NOT NULL, usn INTEGER NOT NULL, tags TEXT NOT NULL,"
        "  flds TEXT NOT NULL, sfld TEXT NOT NULL, csum INTEGER NOT NULL,"
        "  flags INTEGER NOT NULL, data TEXT NOT NULL);"
        "CREATE TABLE cards ("
        "  id INTEGER PRIMARY KEY, nid INTEGER NOT NULL, did INTEGER NOT NULL,"
        "  ord INTEGER NOT NULL, mod INTEGER NOT NULL, usn INTEGER NOT NULL,"
        "  type INTEGER NOT NULL, queue INTEGER NOT NULL, due INTEGER NOT NULL,"
        "  ivl INTEGER NOT NULL, factor INTEGER NOT NULL, reps INTEGER NOT NULL,"
        "  lapses INTEGER NOT NULL, left INTEGER NOT NULL, odue INTEGER NOT NULL,"
        "  odid INTEGER NOT NULL, flags INTEGER NOT NULL, data TEXT NOT NULL);"
        "CREATE TABLE revlog ("
        "  id INTEGER PRIMARY KEY, cid INTEGER NOT NULL, usn INTEGER NOT NULL,"
        "  ease INTEGER NOT NULL, ivl INTEGER NOT NULL, lastIvl INTEGER NOT NULL,"
        "  factor INTEGER NOT NULL, time INTEGER NOT NULL, type INTEGER NOT NULL);"
        "CREATE TABLE graves ("
        "  usn INTEGER NOT NULL, oid INTEGER NOT NULL, type INTEGER NOT NULL);");

    Statement ins_col(
        anki_db.get(),
        "INSERT INTO col(id,crt,mod,scm,ver,dty,usn,ls,conf,models,decks,dconf,tags) "
        "VALUES(1,?,?,?,11,0,0,0,'{}',?,?,?,'{}');");
    ins_col.bind_int64(1, now_s);
    ins_col.bind_int64(2, now_s);
    ins_col.bind_int64(3, now_s * 1000);
    ins_col.bind_text(4, models_json.dump());
    ins_col.bind_text(5, decks_json.dump());
    ins_col.bind_text(6, dconf_json.dump());
    ins_col.step_done();

    Statement ins_note(
        anki_db.get(),
        "INSERT INTO notes(id,guid,mid,mod,usn,tags,flds,sfld,csum,flags,data) "
        "VALUES(?,?,?,?,0,'',?,?,?,0,'');");
    Statement ins_card(
        anki_db.get(),
        "INSERT INTO cards(id,nid,did,ord,mod,usn,type,queue,due,ivl,factor,"
        "reps,lapses,left,odue,odid,flags,data) "
        "VALUES(?,?,?,?,?,0,0,0,?,0,2500,0,0,0,0,0,0,'');");

    int64_t seq = now_s * 1000;
    for (size_t idx = 0; idx < cards.size(); ++idx) {
      const auto& c = cards[idx];
      int ord = 0;
      std::string front_body;
      const bool is_cloze =
          strip_cloze_marker_cpp(c.front_markdown, ord, front_body);
      const int64_t mid = is_cloze ? kClozeModelId : kBasicModelId;
      const std::string d_key = trim(c.deck);
      const int64_t did = deck_ids.count(d_key) ? deck_ids[d_key] : 1;

      const std::string html_front = markdown_to_anki_html(front_body);
      const std::string html_back = markdown_to_anki_html(c.back_markdown);
      const std::string flds = html_front + "\x1f" + html_back;
      const int64_t nid = seq + static_cast<int64_t>(idx) * 2 + 1;
      const int64_t cid = nid + 1;
      const std::string guid =
          c.id.empty() ? ("mw" + std::to_string(nid)) : c.id;

      ins_note.reset();
      ins_note.bind_int64(1, nid);
      ins_note.bind_text(2, guid);
      ins_note.bind_int64(3, mid);
      ins_note.bind_int64(4, now_s);
      ins_note.bind_text(5, flds);
      ins_note.bind_text(6, html_front);
      ins_note.bind_int64(7, simple_field_checksum(html_front));
      ins_note.step_done();

      ins_card.reset();
      ins_card.bind_int64(1, cid);
      ins_card.bind_int64(2, nid);
      ins_card.bind_int64(3, did);
      ins_card.bind_int64(4, is_cloze ? ord : 0);
      ins_card.bind_int64(5, now_s);
      ins_card.bind_int64(6, static_cast<int64_t>(idx) + 1);
      ins_card.step_done();
    }
    tx.commit();
  }

  std::ifstream in(db_temp, std::ios::binary | std::ios::ate);
  if (!in.is_open()) {
    throw CoreError("storage_export_failed",
                    "Failed to open staged Anki database");
  }
  const std::streamoff db_size = in.tellg();
  if (db_size <= 0 || static_cast<size_t>(db_size) > kMaxAnkiDbBytes) {
    throw CoreError("storage_export_failed",
                    "Staged Anki database exceeds size limit");
  }
  in.seekg(0, std::ios::beg);
  std::vector<unsigned char> db_bytes(static_cast<size_t>(db_size));
  if (!in.read(reinterpret_cast<char*>(db_bytes.data()), db_size)) {
    throw CoreError("storage_export_failed",
                    "Failed to read staged Anki database");
  }
  in.close();

  // Exclusively create temp_zip_path via O_CREAT|O_EXCL|O_NOFOLLOW (never
  // clobbers pre-existing files/symlinks), write via custom fz_output, and
  // fsync before handing ownership to Workspace::export_apkg!
  ExclusiveFile zip_file;
  std::string io_err;
  if (!zip_file.open_exclusive(temp_zip_path, false, io_err)) {
    throw CoreError("storage_export_failed",
                    "Failed to create temporary .apkg file: " + io_err);
  }
  ScopedFileCleanup zip_cleanup{temp_zip_path, true};

  fz_context* ctx = fz_new_context(nullptr, nullptr, FZ_STORE_DEFAULT);
  if (!ctx) {
    zip_file.close_quietly();
    throw CoreError("storage_export_failed",
                    "Failed to initialize zip writer context");
  }
  fz_set_error_callback(ctx, silence_mupdf_log, nullptr);
  fz_set_warning_callback(ctx, silence_mupdf_log, nullptr);

  ExclusiveOutputSink sink{&zip_file, 0, {}};
  fz_zip_writer* zip = nullptr;
  fz_buffer* col_buf = nullptr;
  fz_buffer* media_buf = nullptr;
  std::string zip_err;

  fz_try(ctx) {
    // bufsiz = 0 ensures every write hits sink immediately so tell() is exact.
    fz_output* out = fz_new_output(ctx, 0, &sink, exclusive_sink_write,
                                   nullptr, nullptr);
    out->tell = exclusive_sink_tell;
    zip = fz_new_zip_writer_with_output(ctx, out);
    col_buf =
        fz_new_buffer_from_copied_data(ctx, db_bytes.data(), db_bytes.size());
    fz_write_zip_entry(ctx, zip, "collection.anki2", col_buf, 1);
    const char* empty_media = "{}";
    media_buf = fz_new_buffer_from_copied_data(
        ctx, reinterpret_cast<const unsigned char*>(empty_media), 2);
    fz_write_zip_entry(ctx, zip, "media", media_buf, 0);
    fz_close_zip_writer(ctx, zip);
  }
  fz_catch(ctx) {
    zip_err = sink.error.empty() ? fz_caught_message(ctx) : sink.error;
  }

  if (media_buf) fz_drop_buffer(ctx, media_buf);
  if (col_buf) fz_drop_buffer(ctx, col_buf);
  if (zip) fz_drop_zip_writer(ctx, zip);
  fz_drop_context(ctx);

  if (!zip_err.empty()) {
    zip_file.close_quietly();
    throw CoreError("storage_export_failed",
                    "Failed to write Anki .apkg archive: " + zip_err);
  }
  if (!zip_file.sync_and_close(io_err) || sink.written <= 0) {
    throw CoreError("storage_export_failed",
                    "Failed to sync Anki .apkg archive: " + io_err);
  }

  // Ownership of temp_zip_path transfers to caller only after full fsync+close.
  zip_cleanup.armed = false;
  return sink.written;
#endif
}

}  // namespace meowo
