#include "workspace.h"

#include "asset_store.h"
#include "common/error.h"
#include "document_store.h"
#include "mupdf_blob_stream.h"
#include "mupdf_export.h"
#include "mupdf_import.h"
#include "mupdf_reader.h"

#include <algorithm>
#include <atomic>
#include <cstdint>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <limits>
#include <map>
#include <set>
#include <string>
#include <system_error>
#include <utility>
#include <vector>

namespace fs = std::filesystem;

namespace meowo {

namespace {

constexpr const char* kFallbackEncrypted = "encrypted_pdf";
constexpr const char* kFallbackEpub = "epub_fixed_page";
constexpr const char* kFallbackLarge = "large_source_raster";
constexpr const char* kFallbackStreamFailed = "source_stream_failed";
constexpr const char* kFallbackMissingIndex = "missing_source_index";
constexpr size_t kMaxPageSearchBytes = 256ull * 1024ull;

void write_progress(const std::string& path, const char* phase, int completed,
                    int total, int page_number) {
  if (path.empty()) return;
  try {
    const fs::path target(path);
    ensure_directory(target.parent_path());
    const json value{{"phase", phase},
                     {"completed", completed},
                     {"total", total},
                     {"pageNumber", page_number}};
    write_progress_json_atomic(target, value.dump());
  } catch (...) {
    // Progress is advisory and must never abort a long operation.
  }
}

bool file_starts_with_pdf_header(const fs::path& path) {
  if (!is_regular_file_path(path)) return false;
  std::ifstream in(path, std::ios::binary);
  if (!in) return false;
  char header[5] = {};
  in.read(header, sizeof(header));
  return in.gcount() == 5 && std::string(header, 5) == "%PDF-";
}

uint16_t read_le16(const unsigned char* p) {
  return static_cast<uint16_t>(p[0]) | (static_cast<uint16_t>(p[1]) << 8);
}

uint32_t read_le32(const unsigned char* p) {
  return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) |
         (static_cast<uint32_t>(p[2]) << 16) |
         (static_cast<uint32_t>(p[3]) << 24);
}

uint64_t read_le64(const unsigned char* p) {
  return static_cast<uint64_t>(read_le32(p)) |
         (static_cast<uint64_t>(read_le32(p + 4)) << 32);
}

bool ends_with_ascii_ci(const std::string& value, const char* suffix) {
  const size_t suffix_len = std::strlen(suffix);
  if (value.size() < suffix_len) return false;
  const size_t offset = value.size() - suffix_len;
  for (size_t i = 0; i < suffix_len; ++i) {
    unsigned char a = static_cast<unsigned char>(value[offset + i]);
    unsigned char b = static_cast<unsigned char>(suffix[i]);
    if (a >= 'A' && a <= 'Z') a = static_cast<unsigned char>(a + ('a' - 'A'));
    if (b >= 'A' && b <= 'Z') b = static_cast<unsigned char>(b + ('a' - 'A'));
    if (a != b) return false;
  }
  return true;
}

bool file_looks_like_epub(const fs::path& path) {
  if (!is_regular_file_path(path)) return false;
  std::ifstream in(path, std::ios::binary);
  if (!in) return false;
  char data[1024] = {};
  in.read(data, sizeof(data));
  const std::streamsize count = in.gcount();
  if (count < 4 || std::memcmp(data, "PK\x03\x04", 4) != 0) return false;
  const std::string prefix(data, static_cast<size_t>(count));
  // Fast path: standard OCF EPUB stores uncompressed `mimetype` first.
  if (prefix.find("application/epub+zip") != std::string::npos) return true;

  // Fallback for valid real-world EPUBs (e.g., fixed-layout art books / manga
  // packagers) whose `mimetype` entry appears later in the ZIP or is
  // compressed: inspect the ZIP Central Directory (bounded, zero decompression).
  in.clear();
  in.seekg(0, std::ios::end);
  const std::streamoff total_off = in.tellg();
  if (total_off < 22) return false;
  const uint64_t file_size = static_cast<uint64_t>(total_off);

  constexpr uint64_t kMaxEocdWindow = 22ull + 65535ull;
  const uint64_t tail_len = std::min<uint64_t>(file_size, kMaxEocdWindow);
  const uint64_t tail_start = file_size - tail_len;
  std::vector<unsigned char> tail(static_cast<size_t>(tail_len));
  in.seekg(static_cast<std::streamoff>(tail_start), std::ios::beg);
  in.read(reinterpret_cast<char*>(tail.data()), static_cast<std::streamsize>(tail_len));
  if (static_cast<uint64_t>(in.gcount()) != tail_len) return false;

  // Locate End of Central Directory record (PK\x05\x06) from the end.
  size_t eocd_pos = std::string::npos;
  for (size_t i = tail.size() - 22 + 1; i > 0; --i) {
    const size_t pos = i - 1;
    if (tail[pos] == 0x50 && tail[pos + 1] == 0x4B &&
        tail[pos + 2] == 0x05 && tail[pos + 3] == 0x06) {
      const uint16_t comment_len = read_le16(&tail[pos + 20]);
      if (pos + 22 + comment_len == tail.size()) {
        eocd_pos = pos;
        break;
      }
    }
  }
  if (eocd_pos == std::string::npos) return false;

  uint64_t cd_size = read_le32(&tail[eocd_pos + 12]);
  uint64_t cd_offset = read_le32(&tail[eocd_pos + 16]);

  // Support ZIP64 End of Central Directory Locator (PK\x06\x07) if present.
  if ((cd_size == 0xFFFFFFFFu || cd_offset == 0xFFFFFFFFu) && eocd_pos >= 20) {
    const size_t loc_pos = eocd_pos - 20;
    if (tail[loc_pos] == 0x50 && tail[loc_pos + 1] == 0x4B &&
        tail[loc_pos + 2] == 0x06 && tail[loc_pos + 3] == 0x07) {
      const uint64_t z64_eocd_offset = read_le64(&tail[loc_pos + 8]);
      if (z64_eocd_offset + 56 <= file_size) {
        unsigned char z64[56] = {};
        in.clear();
        in.seekg(static_cast<std::streamoff>(z64_eocd_offset), std::ios::beg);
        in.read(reinterpret_cast<char*>(z64), sizeof(z64));
        if (in.gcount() == sizeof(z64) && z64[0] == 0x50 && z64[1] == 0x4B &&
            z64[2] == 0x06 && z64[3] == 0x06) {
          cd_size = read_le64(&z64[40]);
          cd_offset = read_le64(&z64[48]);
        }
      }
    }
  }

  constexpr uint64_t kMaxCentralDirBytes = 16ull * 1024ull * 1024ull;
  if (cd_size < 46 || cd_size > kMaxCentralDirBytes ||
      cd_offset > file_size || cd_size > file_size - cd_offset) {
    return false;
  }

  std::vector<unsigned char> cd(static_cast<size_t>(cd_size));
  in.clear();
  in.seekg(static_cast<std::streamoff>(cd_offset), std::ios::beg);
  in.read(reinterpret_cast<char*>(cd.data()), static_cast<std::streamsize>(cd_size));
  if (static_cast<uint64_t>(in.gcount()) != cd_size) return false;

  bool has_container_xml = false;
  bool has_opf = false;
  bool has_mimetype = false;
  uint16_t mimetype_compression = 0;
  uint32_t mimetype_size = 0;
  uint32_t mimetype_local_offset = 0;

  size_t cursor = 0;
  constexpr size_t kMaxEntries = 65535;
  size_t entries = 0;
  while (cursor + 46 <= cd.size() && entries < kMaxEntries) {
    if (cd[cursor] != 0x50 || cd[cursor + 1] != 0x4B ||
        cd[cursor + 2] != 0x01 || cd[cursor + 3] != 0x02) {
      break;
    }
    const uint16_t compression = read_le16(&cd[cursor + 10]);
    const uint32_t uncomp_size = read_le32(&cd[cursor + 24]);
    const uint16_t name_len = read_le16(&cd[cursor + 28]);
    const uint16_t extra_len = read_le16(&cd[cursor + 30]);
    const uint16_t comment_len = read_le16(&cd[cursor + 32]);
    const uint32_t local_off = read_le32(&cd[cursor + 42]);
    const size_t next = cursor + 46 + name_len + extra_len + comment_len;
    if (next > cd.size()) break;

    const std::string name(
        reinterpret_cast<const char*>(&cd[cursor + 46]), name_len);
    if (name == "META-INF/container.xml") {
      has_container_xml = true;
    } else if (name == "mimetype") {
      has_mimetype = true;
      mimetype_compression = compression;
      mimetype_size = uncomp_size;
      mimetype_local_offset = local_off;
    } else if (ends_with_ascii_ci(name, ".opf")) {
      has_opf = true;
    }
    cursor = next;
    ++entries;
  }

  // Every valid EPUB (OCF 2.0/3.0) requires META-INF/container.xml; this cleanly
  // distinguishes EPUB from generic ZIP, Office OpenXML (.docx/.xlsx), and
  // OpenDocument (.odt/.ods/.odp) archives.
  if (!has_container_xml) return false;

  // If `mimetype` is stored uncompressed, verify its value is actually EPUB
  // (rejects non-EPUB OCF containers such as OpenDocument).
  if (has_mimetype && mimetype_compression == 0 && mimetype_size > 0 &&
      mimetype_size <= 128 &&
      static_cast<uint64_t>(mimetype_local_offset) + 30 <= file_size) {
    unsigned char local_hdr[30] = {};
    in.clear();
    in.seekg(static_cast<std::streamoff>(mimetype_local_offset), std::ios::beg);
    in.read(reinterpret_cast<char*>(local_hdr), sizeof(local_hdr));
    if (in.gcount() == sizeof(local_hdr) && local_hdr[0] == 0x50 &&
        local_hdr[1] == 0x4B && local_hdr[2] == 0x03 && local_hdr[3] == 0x04) {
      const uint16_t l_name = read_le16(&local_hdr[26]);
      const uint16_t l_extra = read_le16(&local_hdr[28]);
      const uint64_t payload_off =
          static_cast<uint64_t>(mimetype_local_offset) + 30 + l_name + l_extra;
      if (payload_off + mimetype_size <= file_size) {
        std::string payload(mimetype_size, '\0');
        in.seekg(static_cast<std::streamoff>(payload_off), std::ios::beg);
        in.read(payload.data(), static_cast<std::streamsize>(mimetype_size));
        if (static_cast<uint32_t>(in.gcount()) == mimetype_size) {
          while (!payload.empty() &&
                 (payload.back() == '\0' || payload.back() == ' ' ||
                  payload.back() == '\r' || payload.back() == '\n' ||
                  payload.back() == '\t')) {
            payload.pop_back();
          }
          return payload == "application/epub+zip";
        }
      }
    }
  }

  return has_mimetype || has_opf;
}

std::string source_mime_for(const fs::path& path) {
  if (file_starts_with_pdf_header(path)) return "application/pdf";
  if (file_looks_like_epub(path)) return "application/epub+zip";
  return "";
}

void require_readable_source_file(const fs::path& path, const char* missing_code,
                                  const char* missing_message) {
  if (!path_entry_exists(path)) throw CoreError(missing_code, missing_message);
  if (!is_regular_file_path(path)) {
    throw CoreError("file_unreadable", "Source path is not a regular file");
  }
  std::ifstream in(path, std::ios::binary);
  if (!in) throw CoreError("file_unreadable", "Unable to read source file");
}

void validate_export_target(const fs::path& target_path, bool overwrite) {
  const fs::path parent =
      target_path.parent_path().empty() ? fs::path(".") : target_path.parent_path();
  if (!is_directory_path(parent)) {
    throw CoreError("target_directory_missing", "Target directory does not exist");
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
  if (!overwrite) throw CoreError("target_exists", "Target file already exists");
  if (!fs::is_regular_file(status)) {
    throw CoreError("target_exists", "Target exists and is not a regular file");
  }
}

json cancelled_export_response(const std::vector<std::string>& warnings) {
  return json{{"ok", true},
              {"cancelled", true},
              {"exportedPages", json::array()},
              {"vectorPages", json::array()},
              {"fallbackPages", json::array()},
              {"warnings", warnings},
              {"outputBytes", 0}};
}

bool overlay_file_has_png_signature(const fs::path& path) {
  if (!is_regular_file_path(path)) return false;
  std::ifstream in(path, std::ios::binary);
  if (!in) return false;
  unsigned char header[8] = {};
  in.read(reinterpret_cast<char*>(header), sizeof(header));
  static constexpr unsigned char kPngSignature[8] = {0x89, 'P', 'N', 'G',
                                                     0x0D, 0x0A, 0x1A, 0x0A};
  return in.gcount() == 8 && std::memcmp(header, kPngSignature, 8) == 0;
}

uint32_t parse_hex_color(const std::string& raw) {
  std::string value = raw;
  if (!value.empty() && value.front() == '#') value.erase(0, 1);
  if (value.size() == 8) value.erase(0, 2);  // AARRGGBB -> RRGGBB
  if (value.size() != 6) return 0x222222;
  try {
    return static_cast<uint32_t>(std::stoul(value, nullptr, 16)) & 0xffffffu;
  } catch (...) {
    return 0x222222;
  }
}

std::vector<std::pair<double, double>> pressure_curve_for(const json& brushes,
                                                          bool highlighter) {
  std::vector<std::pair<double, double>> curve;
  if (brushes.is_object()) {
    const char* key = highlighter ? "highlighter" : "pen";
    if (brushes.contains(key) && brushes[key].is_object()) {
      const json& raw = brushes[key].value("curve", json::array());
      if (raw.is_array()) {
        for (const auto& point : raw) {
          if (point.is_array() && point.size() >= 2 &&
              point[0].is_number() && point[1].is_number()) {
            curve.emplace_back(std::clamp(point[0].get<double>(), 0.0, 1.0),
                               std::clamp(point[1].get<double>(), 0.0, 1.0));
          }
        }
      }
    }
  }
  std::sort(curve.begin(), curve.end(),
            [](const auto& a, const auto& b) { return a.first < b.first; });
  if (curve.size() < 2) {
    return {{0.0, 0.0}, {0.25, 0.25}, {0.5, 0.5}, {0.75, 0.75}, {1.0, 1.0}};
  }
  curve.front().first = 0.0;
  curve.back().first = 1.0;
  return curve;
}

std::vector<ExportStroke> collect_strokes(const json& page, const json& brushes,
                                          double offset_x, double offset_y) {
  std::vector<ExportStroke> strokes;
  const json& layers = page.value("layers", json::array());
  if (!layers.is_array()) return strokes;
  for (const auto& layer : layers) {
    if (!layer.is_object() || layer.value("visible", true) == false) continue;
    const double layer_opacity = std::clamp(layer.value("opacity", 1.0), 0.0, 1.0);
    if (layer_opacity <= 0.01) continue;
    const json& elements = layer.value("elements", json::array());
    if (!elements.is_array()) continue;
    for (const auto& element : elements) {
      if (!element.is_object() || json_string(element, "type") != "stroke") continue;
      ExportStroke stroke;
      stroke.rgb = parse_hex_color(json_string(element, "color", "#222222"));
      stroke.width = element.value("width", 2.0);
      stroke.highlighter = element.value("highlighter", false);
      stroke.brush = json_string(element, "brush", "ballpoint");
      stroke.opacity =
          std::clamp(layer_opacity * element.value("opacity", 1.0), 0.0, 1.0);
      stroke.pressureCurve = pressure_curve_for(brushes, stroke.highlighter);
      const json& points = element.value("points", json::array());
      if (points.is_array()) {
        for (const auto& point : points) {
          if (!point.is_array() || point.size() < 2 || !point[0].is_number() ||
              !point[1].is_number()) {
            continue;
          }
          ExportStrokePoint out;
          out.x = point[0].get<double>() - offset_x;
          out.y = point[1].get<double>() - offset_y;
          out.pressure = point.size() >= 3 && point[2].is_number()
                             ? std::clamp(point[2].get<double>(), 0.0, 1.0)
                             : 1.0;
          stroke.points.push_back(out);
        }
      }
      if (!stroke.points.empty()) strokes.push_back(std::move(stroke));
    }
  }
  return strokes;
}

bool page_has_raster_content(const json& page) {
  if (page.contains("body") && page["body"].is_object()) return true;
  const json& layers = page.value("layers", json::array());
  if (!layers.is_array()) return false;
  for (const auto& layer : layers) {
    if (!layer.is_object() || layer.value("visible", true) == false) continue;
    const double opacity = layer.value("opacity", 1.0);
    if (opacity <= 0.01) continue;
    const json& elements = layer.value("elements", json::array());
    if (!elements.is_array()) continue;
    for (const auto& element : elements) {
      if (!element.is_object()) continue;
      const std::string type = json_string(element, "type");
      if (type == "text" || type == "image" || type == "attachment") {
        if (element.value("opacity", 1.0) > 0.01) return true;
      }
    }
  }
  return false;
}

int strict_page_index(const json& item, int page_count) {
  if (!item.is_number_integer()) {
    throw CoreError("bad_request", "pageIndexes must contain integers");
  }
  int64_t raw = 0;
  if (item.is_number_unsigned()) {
    const uint64_t value = item.get<uint64_t>();
    if (value > static_cast<uint64_t>(std::numeric_limits<int>::max())) {
      throw CoreError("bad_request", "pageIndexes contains an out-of-range page");
    }
    raw = static_cast<int64_t>(value);
  } else {
    raw = item.get<int64_t>();
  }
  if (raw < 0 || raw > static_cast<int64_t>(std::numeric_limits<int>::max()) ||
      raw >= page_count) {
    throw CoreError("bad_request", "pageIndexes contains an out-of-range page");
  }
  return static_cast<int>(raw);
}

std::vector<int> parse_page_indexes(const json& request, int page_count) {
  std::vector<int> indexes;
  if (!request.contains("pageIndexes")) {
    indexes.reserve(static_cast<size_t>(page_count));
    for (int i = 0; i < page_count; ++i) indexes.push_back(i);
    return indexes;
  }
  if (!request["pageIndexes"].is_array()) {
    throw CoreError("bad_request", "pageIndexes must be an array");
  }
  std::set<int> seen;
  for (const auto& item : request["pageIndexes"]) {
    const int index = strict_page_index(item, page_count);
    if (!seen.insert(index).second) {
      throw CoreError("bad_request", "pageIndexes contains a duplicate page");
    }
    indexes.push_back(index);
  }
  if (indexes.empty()) throw CoreError("no_pages", "No pages selected for export");
  return indexes;
}

constexpr size_t kMaxReaderPageJsonBytes = 4ull * 1024ull * 1024ull;
constexpr size_t kMaxReaderPageCount = 8;
constexpr size_t kMaxReaderReasonBytes = 128;
constexpr size_t kMaxSearchQueryBytes = 1024;
constexpr size_t kMaxStoredSearchMatches = 200;
constexpr size_t kMaxStoredSnippetScalars = 160;

std::atomic<StoredSearchCancelTestHook> g_stored_search_cancel_test_hook{
    nullptr};

bool stored_scan_cancelled(const std::string& cancel_path,
                           StoredSearchCancelPhase phase, size_t progress) {
  if (export_cancel_requested(cancel_path)) return true;
  if (cancel_path.empty()) return false;
  const StoredSearchCancelTestHook hook =
      g_stored_search_cancel_test_hook.load(std::memory_order_acquire);
  return hook != nullptr && hook(phase, progress);
}

int safe_book_page_count(const json& book) {
  if (!book.is_object() || !book.contains("pageCount")) return 0;
  const json& value = book.at("pageCount");
  if (!value.is_number_integer()) return 0;
  int64_t raw = 0;
  if (value.is_number_unsigned()) {
    const uint64_t unsigned_value = value.get<uint64_t>();
    if (unsigned_value > static_cast<uint64_t>(std::numeric_limits<int>::max())) {
      return 0;
    }
    raw = static_cast<int64_t>(unsigned_value);
  } else {
    raw = value.get<int64_t>();
  }
  if (raw < 0 || raw > std::numeric_limits<int>::max()) return 0;
  return static_cast<int>(raw);
}

bool safe_book_bool(const json& book, const char* key) {
  if (!book.is_object() || !book.contains(key)) return false;
  const json& value = book.at(key);
  return value.is_boolean() && value.get<bool>();
}

std::string sanitize_reason(const std::string& raw) {
  return truncate_utf8(sanitize_utf8(raw), kMaxReaderReasonBytes);
}

struct ReaderBookInfo {
  int pageCount = 0;
  std::string format;
  std::string assetId;
  std::string fallbackReason;
  bool isPdf = false;
  bool encrypted = false;
  bool vectorSvg = false;
  bool qualified = false;
  std::string unavailableReason;
};

ReaderBookInfo prepare_reader_book(Database& doc, const json& book) {
  ReaderBookInfo info;
  info.pageCount = safe_book_page_count(book);
  info.format = sanitize_utf8(json_string(book, "format"));
  info.assetId = json_string(book, "assetId");
  info.fallbackReason = sanitize_reason(json_string(book, "vectorFallbackReason"));
  info.isPdf = info.format == "pdf";
  info.encrypted = safe_book_bool(book, "encrypted");
  info.vectorSvg = json_string(book, "vector", "raster") == "svg";

  if (!info.isPdf) {
    info.unavailableReason = !info.fallbackReason.empty()
                                 ? info.fallbackReason
                                 : (info.format.empty() ? "source_unavailable"
                                                        : "epub_fixed_page");
    return info;
  }
  if (info.encrypted) {
    info.unavailableReason = !info.fallbackReason.empty() ? info.fallbackReason
                                                           : "encrypted_pdf";
    return info;
  }
  if (!info.vectorSvg) {
    if (!info.fallbackReason.empty()) {
      info.unavailableReason = info.fallbackReason;
      return info;
    }
    int64_t size = 0;
    bool have_size = false;
    if (!info.assetId.empty()) {
      try {
        size = get_asset_size(doc, info.assetId);
        have_size = true;
      } catch (const CoreError&) {
        have_size = false;
      }
    }
    if (!have_size || size <= 0) {
      info.unavailableReason = "source_unavailable";
    } else if (static_cast<uint64_t>(size) >
               static_cast<uint64_t>(kMaxVectorSourceBytes)) {
      info.unavailableReason = "large_source_raster";
    } else {
      info.unavailableReason = "source_unavailable";
    }
    return info;
  }
  if (info.assetId.empty()) {
    info.unavailableReason =
        !info.fallbackReason.empty() ? info.fallbackReason : "source_unavailable";
    return info;
  }
  int64_t size = 0;
  bool have_size = false;
  try {
    size = get_asset_size(doc, info.assetId);
    have_size = true;
  } catch (const CoreError&) {
    have_size = false;
  }
  if (!have_size || size <= 0) {
    info.unavailableReason =
        !info.fallbackReason.empty() ? info.fallbackReason : "source_unavailable";
    return info;
  }
  if (static_cast<uint64_t>(size) >
      static_cast<uint64_t>(kMaxVectorSourceBytes)) {
    info.unavailableReason =
        !info.fallbackReason.empty() ? info.fallbackReason : "large_source_raster";
    return info;
  }
  info.qualified = true;
  info.unavailableReason.clear();
  return info;
}

json outline_entries_to_json(const std::vector<MuPdfOutlineEntry>& entries) {
  json items = json::array();
  for (const auto& entry : entries) {
    items.push_back(json{
        {"title", sanitize_utf8(entry.title)},
        {"pageIndex", entry.pageIndex >= 0 ? json(entry.pageIndex) : json(nullptr)},
        {"uri", sanitize_utf8(entry.uri)},
        {"children", outline_entries_to_json(entry.children)},
    });
  }
  return items;
}

json reader_page_to_json(const MuPdfPageReaderData& page) {
  json lines = json::array();
  for (const auto& line : page.lines) {
    json chars = json::array();
    for (const auto& ch : line.chars) {
      json quad = json::array();
      for (double value : ch.quad) quad.push_back(value);
      chars.push_back(json{{"c", ch.c}, {"quad", std::move(quad)}});
    }
    json bbox = json::array();
    for (double value : line.bbox) bbox.push_back(value);
    lines.push_back(json{{"text", line.text},
                         {"bbox", std::move(bbox)},
                         {"fontSize", line.fontSize},
                         {"chars", std::move(chars)}});
  }
  json links = json::array();
  for (const auto& link : page.links) {
    json rect = json::array();
    for (double value : link.rect) rect.push_back(value);
    links.push_back(json{
        {"rect", std::move(rect)},
        {"uri", sanitize_utf8(link.uri)},
        {"pageIndex", link.pageIndex >= 0 ? json(link.pageIndex) : json(nullptr)},
        {"external", link.external},
    });
  }
  return json{{"index", page.index},
              {"width", page.width},
              {"height", page.height},
              {"lines", std::move(lines)},
              {"links", std::move(links)}};
}

bool is_query_space_or_control(uint32_t cp) {
  if (cp <= 0x20u || (cp >= 0x7Fu && cp <= 0x9Fu)) return true;
  if (cp == 0xA0u || cp == 0x1680u) return true;
  if (cp >= 0x2000u && cp <= 0x200Au) return true;
  if (cp == 0x2028u || cp == 0x2029u || cp == 0x202Fu || cp == 0x205Fu) {
    return true;
  }
  return cp == 0x3000u;
}

bool query_has_text_scalar(const std::string& value) {
  size_t i = 0;
  while (i < value.size()) {
    const unsigned char lead = static_cast<unsigned char>(value[i]);
    uint32_t cp = 0xFFFDu;
    size_t length = 1;
    if (lead < 0x80u) {
      cp = lead;
    } else if ((lead & 0xE0u) == 0xC0u && i + 1 < value.size()) {
      length = 2;
      cp = ((lead & 0x1Fu) << 6) |
           (static_cast<unsigned char>(value[i + 1]) & 0x3Fu);
    } else if ((lead & 0xF0u) == 0xE0u && i + 2 < value.size()) {
      length = 3;
      cp = ((lead & 0x0Fu) << 12) |
           ((static_cast<unsigned char>(value[i + 1]) & 0x3Fu) << 6) |
           (static_cast<unsigned char>(value[i + 2]) & 0x3Fu);
    } else if ((lead & 0xF8u) == 0xF0u && i + 3 < value.size()) {
      length = 4;
      cp = ((lead & 0x07u) << 18) |
           ((static_cast<unsigned char>(value[i + 1]) & 0x3Fu) << 12) |
           ((static_cast<unsigned char>(value[i + 2]) & 0x3Fu) << 6) |
           (static_cast<unsigned char>(value[i + 3]) & 0x3Fu);
    }
    i += length;
    if (!is_query_space_or_control(cp)) return true;
  }
  return false;
}

void validate_search_query(const std::string& raw, std::string& query) {
  if (has_nul_byte(raw)) {
    throw CoreError("bad_request", "Search query contains a NUL byte");
  }
  if (!is_valid_utf8(raw)) {
    throw CoreError("bad_request", "Search query is not valid UTF-8");
  }
  query = trim(raw);
  if (query.empty()) {
    throw CoreError("bad_request", "Search query must not be empty");
  }
  if (query.size() > kMaxSearchQueryBytes) {
    throw CoreError("bad_request", "Search query is too long");
  }
  if (!query_has_text_scalar(query)) {
    throw CoreError("bad_request", "Search query must contain a visible character");
  }
}

void append_utf8_scalar(std::string& out, uint32_t cp) {
  if (cp <= 0 || cp > 0x10FFFFu || (cp >= 0xD800u && cp <= 0xDFFFu)) {
    out.append("\xEF\xBF\xBD");
    return;
  }
  if (cp < 0x80u) {
    out.push_back(static_cast<char>(cp));
  } else if (cp < 0x800u) {
    out.push_back(static_cast<char>(0xC0u | (cp >> 6)));
    out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
  } else if (cp < 0x10000u) {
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

void decode_utf8_scalar(const std::string& text, size_t& index, uint32_t& cp) {
  const unsigned char lead = static_cast<unsigned char>(text[index]);
  if (lead < 0x80u) {
    cp = lead;
    ++index;
    return;
  }
  size_t length = 1;
  if ((lead & 0xE0u) == 0xC0u) {
    length = 2;
  } else if ((lead & 0xF0u) == 0xE0u) {
    length = 3;
  } else if ((lead & 0xF8u) == 0xF0u) {
    length = 4;
  } else {
    cp = 0xFFFDu;
    ++index;
    return;
  }
  if (index + length > text.size()) {
    cp = 0xFFFDu;
    ++index;
    return;
  }
  uint32_t value = 0;
  if (length == 2) {
    value = lead & 0x1Fu;
  } else if (length == 3) {
    value = lead & 0x0Fu;
  } else {
    value = lead & 0x07u;
  }
  for (size_t i = 1; i < length; ++i) {
    const unsigned char byte = static_cast<unsigned char>(text[index + i]);
    if ((byte & 0xC0u) != 0x80u) {
      cp = 0xFFFDu;
      ++index;
      return;
    }
    value = (value << 6) | (byte & 0x3Fu);
  }
  bool valid = true;
  if (length == 2) {
    valid = lead >= 0xC2u;
  } else if (length == 3) {
    if (lead == 0xE0u) {
      valid = value >= 0x800u;
    } else if (lead == 0xEDu) {
      valid = value <= 0xD7FFu;
    }
  } else {
    valid = value >= 0x10000u && value <= 0x10FFFFu;
  }
  if (!valid) {
    cp = 0xFFFDu;
    ++index;
    return;
  }
  cp = value;
  index += length;
}

struct FoldedStoredText {
  std::vector<uint32_t> display;
  std::vector<uint32_t> match;
};

// Folds Unicode whitespace/control runs to a single ASCII space, trims, and
// lowercases only ASCII A-Z for matching while preserving display scalars.
FoldedStoredText fold_stored_text(const std::string& raw,
                                  const std::string& cancel_path,
                                  bool& cancelled) {
  cancelled = false;
  FoldedStoredText out;
  const std::string clean =
      truncate_utf8(sanitize_utf8(raw), kMaxPageSearchBytes);
  out.display.reserve(clean.size());
  out.match.reserve(clean.size());
  bool pending_space = false;
  bool has_output = false;
  size_t scalar_count = 0;
  size_t i = 0;
  while (i < clean.size()) {
    if ((scalar_count & 0xFFFu) == 0 &&
        stored_scan_cancelled(cancel_path, StoredSearchCancelPhase::kFold,
                              scalar_count)) {
      cancelled = true;
      out.display.clear();
      out.match.clear();
      return out;
    }
    uint32_t cp = 0;
    decode_utf8_scalar(clean, i, cp);
    ++scalar_count;
    if (is_query_space_or_control(cp)) {
      if (has_output) pending_space = true;
      continue;
    }
    if (pending_space) {
      out.display.push_back(0x20u);
      out.match.push_back(0x20u);
      pending_space = false;
    }
    uint32_t lowered = cp;
    if (cp >= 'A' && cp <= 'Z') lowered = cp + ('a' - 'A');
    out.display.push_back(cp);
    out.match.push_back(lowered);
    has_output = true;
  }
  return out;
}

std::string build_stored_snippet(const std::vector<uint32_t>& display,
                                 size_t match_start, size_t match_length) {
  const size_t size = display.size();
  if (match_start >= size || match_length == 0 ||
      match_length > size - match_start) {
    return {};
  }
  size_t begin = 0;
  size_t end = 0;
  if (match_length >= kMaxStoredSnippetScalars) {
    begin = match_start;
    end = match_start + kMaxStoredSnippetScalars;
  } else {
    const size_t remaining = kMaxStoredSnippetScalars - match_length;
    const size_t before = std::min(match_start, remaining / 2);
    begin = match_start - before;
    const size_t after_available = size - (match_start + match_length);
    const size_t after = std::min(after_available, remaining - before);
    const size_t leftover = remaining - before - after;
    if (leftover > 0 && begin > 0) {
      const size_t extra_before = std::min(begin, leftover);
      begin -= extra_before;
    }
    end = match_start + match_length + after;
    if (end - begin > kMaxStoredSnippetScalars) {
      end = begin + kMaxStoredSnippetScalars;
    }
  }
  while (begin < end && display[begin] == 0x20u) ++begin;
  while (end > begin && display[end - 1] == 0x20u) --end;
  std::string out;
  out.reserve((end - begin) * 3);
  for (size_t i = begin; i < end; ++i) {
    append_utf8_scalar(out, display[i]);
  }
  return out;
}

json search_stored_book_text(Database& doc, const ReaderBookInfo& info,
                             const std::string& query,
                             const std::vector<uint32_t>& folded_query,
                             const std::string& cancel_path) {
  const auto cancelled_response = [&]() {
    return json{{"cancelled", true},
                {"query", query},
                {"mode", "stored_text"},
                {"matches", json::array()},
                {"truncated", false}};
  };
  if (export_cancel_requested(cancel_path)) return cancelled_response();

  json matches = json::array();
  bool truncated = false;
  bool saw_text = false;
  std::vector<size_t> prefix;
  if (!folded_query.empty()) {
    prefix.assign(folded_query.size(), 0);
    for (size_t i = 1, j = 0; i < folded_query.size(); ++i) {
      while (j > 0 && folded_query[i] != folded_query[j]) {
        j = prefix[j - 1];
      }
      if (folded_query[i] == folded_query[j]) ++j;
      prefix[i] = j;
    }
  }

  Statement stmt(
      doc.get(),
      "SELECT source_index, page_index, id, text_content FROM pages "
      "WHERE is_note_page=0 AND source_index IS NOT NULL AND source_index>=0 "
      "ORDER BY source_index, page_index, id;");
  while (stmt.step_row()) {
    if (export_cancel_requested(cancel_path)) return cancelled_response();
    if (sqlite3_column_type(stmt.get(), 0) != SQLITE_INTEGER) continue;
    const int64_t raw_index = stmt.column_int64(0);
    if (raw_index < 0 ||
        raw_index > static_cast<int64_t>(std::numeric_limits<int>::max()) ||
        raw_index >= static_cast<int64_t>(info.pageCount)) {
      continue;
    }
    const int source_index = static_cast<int>(raw_index);
    std::string raw_text;
    if (!stmt.is_null(3)) raw_text = stmt.column_text(3);
    if (raw_text.empty()) continue;
    bool page_cancelled = false;
    const FoldedStoredText page =
        fold_stored_text(raw_text, cancel_path, page_cancelled);
    if (page_cancelled || export_cancel_requested(cancel_path)) {
      return cancelled_response();
    }
    if (page.match.empty()) continue;
    saw_text = true;
    const size_t query_length = folded_query.size();
    if (query_length == 0 || page.match.size() < query_length) continue;
    size_t matched = 0;
    for (size_t i = 0; i < page.match.size(); ++i) {
      if ((i & 0xFFFu) == 0 &&
          stored_scan_cancelled(cancel_path, StoredSearchCancelPhase::kMatch,
                                i)) {
        return cancelled_response();
      }
      while (matched > 0 && page.match[i] != folded_query[matched]) {
        matched = prefix[matched - 1];
      }
      if (page.match[i] == folded_query[matched]) ++matched;
      if (matched == query_length) {
        const size_t start = i + 1 - query_length;
        if (matches.size() >= kMaxStoredSearchMatches) {
          truncated = true;
          break;
        }
        matches.push_back(
            json{{"index", source_index},
                 {"snippet", build_stored_snippet(page.display, start,
                                                  query_length)},
                 {"quads", json::array()}});
        matched = 0;
      }
    }
    if (export_cancel_requested(cancel_path)) return cancelled_response();
    if (truncated) break;
  }
  if (export_cancel_requested(cancel_path)) return cancelled_response();
  if (!saw_text) {
    throw CoreError("vector_unavailable", "Book has no stored searchable text");
  }
  return json{{"query", query},
              {"mode", "stored_text"},
              {"matches", std::move(matches)},
              {"truncated", truncated}};
}

}  // namespace

void set_stored_search_cancel_test_hook(StoredSearchCancelTestHook hook) {
  g_stored_search_cancel_test_hook.store(hook, std::memory_order_release);
}

json Workspace::probe_book(const json& request) {
  const std::string source = require_path_field(request, "sourcePath");
  const fs::path source_path(source);
  require_readable_source_file(source_path, "file_not_found", "Book file not found");
  const std::string password = optional_string_field(request, "password").value_or("");
  const std::string mime = source_mime_for(source_path);
  if (mime.empty()) {
    throw CoreError("book_open_failed", "Only PDF and EPUB books are supported");
  }
  const MuPdfProbe probe = probe_with_mupdf(source, password, mime);
  if (!probe.ok) {
    if (probe.needsPassword) {
      throw CoreError(probe.wrongPassword ? "book_password_invalid" : "book_password_required",
                      probe.wrongPassword ? "Incorrect book password"
                                          : "This book requires a password");
    }
    throw CoreError("book_open_failed",
                    probe.error.empty() ? "Unable to open book" : probe.error);
  }
  return json{{"pageCount", probe.pageCount},
              {"encrypted", probe.encrypted},
              {"needsPassword", probe.needsPassword},
              {"title", sanitize_utf8(probe.title)},
              {"author", sanitize_utf8(probe.author)},
              {"format", sanitize_utf8(probe.format)}};
}

json Workspace::import_book(const json& request) {
  require_writable();
  const std::string source = require_path_field(request, "sourcePath");
  const fs::path source_path(source);
  require_readable_source_file(source_path, "file_not_found", "Book file not found");
  int64_t source_size = 0;
  std::string size_error;
  if (!regular_file_size(source_path, source_size, size_error)) {
    throw CoreError("file_unreadable", "Unable to read book source: " + size_error);
  }
  if (static_cast<uint64_t>(source_size) > static_cast<uint64_t>(kMaxAssetBytes)) {
    throw CoreError("asset_too_large", "A book source cannot exceed 512 MiB");
  }
  const std::string password = optional_string_field(request, "password").value_or("");
  const auto requested_title = optional_string_field(request, "title");
  const std::string progress_path =
      optional_path_field(request, "progressPath").value_or("");
  const std::string mime = source_mime_for(source_path);
  if (mime.empty()) {
    throw CoreError("book_import_failed", "Only PDF and EPUB books are supported");
  }
  const MuPdfProbe probe = probe_with_mupdf(source_path.string(), password, mime);
  if (!probe.ok) {
    if (probe.needsPassword) {
      throw CoreError(probe.wrongPassword ? "book_password_invalid" : "book_password_required",
                      probe.wrongPassword ? "Incorrect book password"
                                          : "This book requires a password");
    }
    throw CoreError("book_import_failed",
                    probe.error.empty() ? "Unable to open book" : probe.error);
  }
  if (probe.pageCount <= 0) throw CoreError("book_import_failed", "Book has no pages");

  const bool pdf = mime == "application/pdf";
  const std::string probe_title = sanitize_utf8(probe.title);
  const std::string probe_author = sanitize_utf8(probe.author);
  std::string title = requested_title.value_or("");
  if (trim(title).empty()) title = probe_title;
  if (trim(title).empty()) title = sanitize_utf8(source_path.stem().string());
  title = validate_title(title);

  const std::string id = new_id();
  const bool pre_render_snapshots =
      optional_bool_field(request, "preRenderSnapshots", false);
  const bool lazy_book = !probe.encrypted && !pre_render_snapshots;
  const fs::path render_dir = import_dir() / id;
  TempPath render_cleanup(render_dir);
  if (!lazy_book) {
    ensure_directory(render_dir, "book_import_failed");
  }
  const fs::path temp_doc = documents_dir() / (".import-" + id + ".meowo");
  TempPath doc_cleanup(temp_doc);

  write_progress(progress_path, "rendering", 0, probe.pageCount, 0);
  const MuPdfResult rendered =
      lazy_book ? inspect_pdf_for_lazy_import(source_path.string(), password, 0,
                                              progress_path, mime)
                : render_with_mupdf(source_path.string(), render_dir.string(),
                                    password, 0, progress_path, mime);
  if (!rendered.ok) {
    throw CoreError("book_import_failed",
                    rendered.error.empty() ? "Unable to render book pages" : rendered.error);
  }
  if (rendered.pageCount <= 0) {
    throw CoreError("book_import_failed", "Rendered book has no pages");
  }
  if (rendered.pages.size() < static_cast<size_t>(rendered.pageCount)) {
    throw CoreError("book_import_failed", "Rendered book pages are incomplete");
  }

  const int64_t created = now_ms();
  const double first_width =
      rendered.pages.empty() ? 595.276 : rendered.pages.front().width;
  const double first_height =
      rendered.pages.empty() ? 841.89 : rendered.pages.front().height;
  const json paper{{"preset", "custom"},
                   {"width", first_width},
                   {"height", first_height},
                   {"landscape", first_width > first_height},
                   {"background", "blank"}};
  const std::string source_asset_id = new_id();
  std::string vector = "svg";
  std::string vector_reason;
  if (!pdf) {
    vector = "raster";
    vector_reason = kFallbackEpub;
  } else if (probe.encrypted) {
    vector = "raster";
    vector_reason = kFallbackEncrypted;
  } else if (static_cast<uint64_t>(source_size) > static_cast<uint64_t>(kMaxVectorSourceBytes)) {
    vector = "raster";
    vector_reason = kFallbackLarge;
  }
  json book{{"format", pdf ? "pdf" : "epub"},
            {"mime", mime},
            {"assetId", source_asset_id},
            {"pageCount", rendered.pageCount},
            {"title", probe_title},
            {"author", probe_author},
            {"vector", vector},
            {"renderMode", lazy_book ? "native_lazy" : "snapshot"},
            {"encrypted", probe.encrypted}};
  if (!vector_reason.empty()) book["vectorFallbackReason"] = vector_reason;

  {
    Database doc = create_new_document_db(temp_doc);
    // Temporary import files need no WAL/journal duplication; every page is
    // committed into a hidden file that is renamed only after success.
    doc.exec("PRAGMA journal_mode=DELETE;");
    doc.exec("PRAGMA synchronous=NORMAL;");
    {
      Transaction tx(doc);
      insert_document_row(doc, json{{"id", id}, {"title", title}, {"kind", "book"},
                                    {"createdAt", created}, {"updatedAt", created},
                                    {"paper", paper}, {"book", book},
                                    {"brushes", default_brushes()}});
      save_asset_from_file(doc, source_asset_id,
                           sanitize_utf8(source_path.filename().string()), mime,
                           "book_source", source_path, source_size);
      tx.commit();
    }
    write_progress(progress_path, "saving", 0, rendered.pageCount, 0);
    if (lazy_book) {
      // Single atomic transaction for all page & layer metadata — zero PNG
      // raster assets, zero per-page fsync storms!
      Transaction tx(doc);
      for (int i = 0; i < rendered.pageCount; ++i) {
        const MuPdfPage& page = rendered.pages[static_cast<size_t>(i)];
        const std::string page_id = new_id();
        const std::string layer_id = new_id();
        insert_page_row(
            doc,
            json{{"id", page_id}, {"index", i}, {"width", page.width},
                 {"height", page.height}, {"background", "blank"},
                 {"isNotePage", false}, {"sourceIndex", i},
                 {"sourceAssetId", nullptr}, {"body", nullptr},
                 {"textContent", page.text}});
        insert_layer_row(doc, json{{"id", layer_id}, {"pageId", page_id}, {"index", 0},
                                   {"name", ""}, {"visible", true}, {"locked", false},
                                   {"opacity", 1.0}});
      }
      tx.commit();
      write_progress(progress_path, "saving", rendered.pageCount,
                     rendered.pageCount, rendered.pageCount);
    } else {
      for (int i = 0; i < rendered.pageCount; ++i) {
        const MuPdfPage& page = rendered.pages[static_cast<size_t>(i)];
        char page_name[64];
        std::snprintf(page_name, sizeof(page_name), "page-%04d.png", i + 1);
        char text_name[64];
        std::snprintf(text_name, sizeof(text_name), "page-%04d.txt", i + 1);
        const fs::path png_path = render_dir / page_name;
        if (!path_entry_exists(png_path)) {
          throw CoreError("book_import_failed", "Rendered page image is missing");
        }
        int64_t png_size = 0;
        std::string png_error;
        if (!regular_file_size(png_path, png_size, png_error)) {
          throw CoreError("book_import_failed",
                          "Rendered page image is invalid: " + png_error);
        }
        if (static_cast<uint64_t>(png_size) > static_cast<uint64_t>(kMaxAssetBytes)) {
          throw CoreError("asset_too_large", "Rendered page exceeds the asset limit");
        }
        const std::string page_asset_id = new_id();
        const std::string page_id = new_id();
        const std::string layer_id = new_id();
        std::string text;
        if (auto content = read_small_text_file(render_dir / text_name, kMaxPageSearchBytes)) {
          text = truncate_utf8(sanitize_utf8(*content), kMaxPageSearchBytes);
        }
        Transaction tx(doc);
        insert_page_row(
            doc,
            json{{"id", page_id}, {"index", i}, {"width", page.width},
                 {"height", page.height}, {"background", "blank"},
                 {"isNotePage", false}, {"sourceIndex", i},
                 {"sourceAssetId", page_asset_id}, {"body", nullptr},
                 {"textContent", text}});
        insert_layer_row(doc, json{{"id", layer_id}, {"pageId", page_id}, {"index", 0},
                                   {"name", ""}, {"visible", true}, {"locked", false},
                                   {"opacity", 1.0}});
        save_asset_from_file(doc, page_asset_id, page_name, "image/png", "book_page",
                             png_path, png_size);
        tx.commit();
        write_progress(progress_path, "saving", i + 1, rendered.pageCount, i + 1);
      }
    }
  }

  const fs::path final_path = document_path(id);
  {
    std::string message;
    const PublishStatus status =
        publish_temp_file(temp_doc, final_path, false, message);
    if (status != PublishStatus::kOk) {
      throw CoreError("storage_failed", "Unable to finalize imported book: " + message);
    }
    doc_cleanup.release();
  }
  render_cleanup.release();
  remove_tree_quietly(render_dir);
  sync_document_catalog(id);
  write_progress(progress_path, "done", rendered.pageCount, rendered.pageCount,
                 rendered.pageCount);
  return json{{"id", id},
              {"title", title},
              {"pages", rendered.pageCount},
              {"engine", "mupdf"},
              {"version", rendered.version}};
}

json Workspace::import_markdown(const json& request) {
  require_writable();
  const std::string source = require_path_field(request, "sourcePath");
  const fs::path source_path(source);
  if (!path_entry_exists(source_path)) {
    throw CoreError("file_not_found", "Markdown file not found");
  }
  constexpr int64_t kMaxMarkdownBytes = 8ll * 1024ll * 1024ll;
  std::string content;
  std::string read_code;
  std::string read_message;
  if (!read_utf8_text_file(source_path, static_cast<size_t>(kMaxMarkdownBytes),
                           content, read_code, read_message)) {
    throw CoreError(read_code.empty() ? "file_unreadable" : read_code, read_message);
  }
  const auto requested_title = optional_string_field(request, "title");
  const auto progress_path = optional_path_field(request, "progressPath");
  (void)progress_path;
  std::string title = requested_title.value_or("");
  if (trim(title).empty()) title = sanitize_utf8(source_path.stem().string());
  title = validate_title(title);
  const json paper = paper_from_request(
      request.contains("paper") ? request
                                : json{{"paper", json{{"preset", "A4"}}}});
  const std::string id = new_id();
  const int64_t created = now_ms();
  const fs::path temp = documents_dir() / (".create-" + id + ".meowo");
  TempPath cleanup(temp);
  const std::string page_id = new_id();
  const std::string layer_id = new_id();
  {
    Database doc = create_new_document_db(temp);
    doc.exec("PRAGMA journal_mode=DELETE;");
    doc.exec("PRAGMA synchronous=NORMAL;");
    Transaction tx(doc);
    insert_document_row(doc, json{{"id", id}, {"title", title}, {"kind", "paged"},
                                  {"createdAt", created}, {"updatedAt", created},
                                  {"paper", paper}, {"book", nullptr},
                                  {"brushes", default_brushes()}});
    insert_page_row(
        doc,
        json{{"id", page_id}, {"index", 0}, {"width", paper["width"]},
             {"height", paper["height"]}, {"background", paper["background"]},
             {"isNotePage", false}, {"sourceIndex", nullptr},
             {"sourceAssetId", nullptr},
             {"body", json{{"type", "text"}, {"layoutMode", "body"},
                           {"x", 48.0}, {"y", 48.0},
                           {"w", paper["width"].get<double>() - 96.0},
                           {"h", paper["height"].get<double>() - 96.0},
                           {"markdown", content}, {"fontSize", 16.0},
                           {"lineHeight", 1.5}, {"color", "#222222"},
                           {"align", "left"}, {"opacity", 1.0}}}});
    insert_layer_row(doc, json{{"id", layer_id}, {"pageId", page_id}, {"index", 0},
                               {"name", ""}, {"visible", true}, {"locked", false},
                               {"opacity", 1.0}});
    tx.commit();
  }
  const fs::path final_path = document_path(id);
  std::string publish_message;
  const PublishStatus status = publish_temp_file(temp, final_path, false, publish_message);
  if (status != PublishStatus::kOk) {
    throw CoreError("storage_failed", "Unable to create document file: " + publish_message);
  }
  cleanup.release();
  sync_document_catalog(id);
  return json{{"id", id}, {"title", title}, {"pages", 1}};
}

json Workspace::render_book_pages_svg(const json& request) {
  const std::string doc_id = require_string_field(request, "documentId");
  const fs::path path = document_path(doc_id);
  Database doc = open_document_db(path, true);
  const json meta = load_document_meta(doc);
  if (meta.value("kind", "") != "book" || !meta.contains("book") ||
      !meta["book"].is_object()) {
    throw CoreError("not_a_book", "Document is not a book");
  }
  const json& book = meta["book"];
  if (book.value("format", "") != "pdf" || book.value("vector", "raster") != "svg") {
    throw CoreError("vector_unavailable", "Vector pages are not available for this book");
  }
  if (!request.contains("pageIndexes") || !request["pageIndexes"].is_array()) {
    throw CoreError("bad_request", "pageIndexes must be an array");
  }
  const json& raw_indexes = request["pageIndexes"];
  if (raw_indexes.empty() || raw_indexes.size() > 8) {
    throw CoreError("bad_request", "Request between 1 and 8 pages");
  }
  const int page_count = book.value("pageCount", 0);
  std::vector<int> indexes;
  std::set<int> seen;
  for (const auto& item : raw_indexes) {
    const int index = strict_page_index(item, page_count);
    if (!seen.insert(index).second) {
      throw CoreError("bad_request", "pageIndexes contains duplicate pages");
    }
    indexes.push_back(index);
  }
  const std::string asset_id = json_string(book, "assetId");
  if (asset_id.empty()) throw CoreError("vector_unavailable", "Book source asset is missing");
  const int64_t source_size = get_asset_size(doc, asset_id);
  if (source_size <= 0) throw CoreError("vector_unavailable", "Book source asset is empty");
  if (static_cast<uint64_t>(source_size) > static_cast<uint64_t>(kMaxVectorSourceBytes)) {
    throw CoreError("vector_unavailable", "Book source exceeds the vector threshold");
  }
  sqlite3_int64 rowid = 0;
  int64_t blob_size = 0;
  if (!resolve_sqlite_blob_asset(doc.get(), asset_id, kMaxVectorSourceBytes,
                                 rowid, blob_size)) {
    throw CoreError("asset_corrupt", "Book source asset cannot be streamed");
  }
  const auto rendered =
      render_pdf_pages_svg_from_blob(doc.get(), rowid, blob_size, indexes);
  json pages = json::array();
  json failures = json::array();
  for (const auto& page : rendered) {
    if (page.ok) {
      pages.push_back(json{{"index", page.pageIndex},
                           {"width", page.width},
                           {"height", page.height},
                           {"svg", page.svg}});
    } else {
      failures.push_back(json{
          {"index", page.pageIndex},
          {"error", sanitize_utf8(page.error.empty() ? "vector render failed"
                                                     : page.error)}});
    }
  }
  return json{{"pages", pages}, {"failures", failures}};
}

json Workspace::export_pdf(const json& request) {
  const std::string doc_id = require_string_field(request, "documentId");
  const std::string target = require_path_field(request, "targetPath");
  const bool overwrite = optional_bool_field(request, "overwrite", false);
  const bool preserve_text_layer =
      optional_bool_field(request, "preserveTextLayer", false);
  StudyTapeExportMode study_tape_mode = StudyTapeExportMode::Covered;
  if (request.contains("studyTapeMode") && !request["studyTapeMode"].is_null()) {
    if (!request["studyTapeMode"].is_string()) {
      throw CoreError("bad_request", "studyTapeMode must be a string");
    }
    const std::string mode_str = request["studyTapeMode"].get<std::string>();
    if (mode_str == "covered") {
      study_tape_mode = StudyTapeExportMode::Covered;
    } else if (mode_str == "revealed") {
      study_tape_mode = StudyTapeExportMode::Revealed;
    } else if (mode_str == "hidden") {
      study_tape_mode = StudyTapeExportMode::Hidden;
    } else {
      throw CoreError("bad_request", "Invalid studyTapeMode");
    }
  }
  const std::string overlay_dir =
      optional_path_field(request, "overlayDir").value_or("");
  const std::string progress_path =
      optional_path_field(request, "progressPath").value_or("");
  const std::string cancel_path =
      optional_path_field(request, "cancelPath").value_or("");
  const fs::path doc_path = document_path(doc_id);
  if (!path_entry_exists(doc_path)) {
    throw CoreError("document_not_found", "Document not found");
  }
  const fs::path target_path(target);
  validate_export_target(target_path, overwrite);

  bool has_region = false;
  double region_x = 0.0;
  double region_y = 0.0;
  double region_width = 0.0;
  double region_height = 0.0;
  if (request.contains("region")) {
    if (!request["region"].is_object()) {
      throw CoreError("bad_request", "region must be an object");
    }
    const json& region = request["region"];
    region_x = optional_number_field(region, "x").value_or(0.0);
    region_y = optional_number_field(region, "y").value_or(0.0);
    region_width = optional_number_field(region, "width").value_or(0.0);
    region_height = optional_number_field(region, "height").value_or(0.0);
    if (!(region_width > 0) || !(region_height > 0) || !std::isfinite(region_width) ||
        !std::isfinite(region_height) || !std::isfinite(region_x) ||
        !std::isfinite(region_y) || region_width > 1000000.0 ||
        region_height > 1000000.0) {
      throw CoreError("bad_request", "Invalid export region");
    }
    has_region = true;
  }

  if (export_cancel_requested(cancel_path)) {
    return cancelled_export_response({});
  }

  Database doc = open_document_db(doc_path, true);
  const json meta = load_document_meta(doc);
  const std::string kind = meta.value("kind", "paged");
  const json pages = load_pages(doc);
  const json brushes = meta.value("brushes", default_brushes());
  const std::vector<int> indexes =
      parse_page_indexes(request, static_cast<int>(pages.size()));
  const json& book_ref = meta.contains("book") && meta["book"].is_object()
                             ? meta["book"]
                             : json::object();
  const bool is_book = kind == "book" && !book_ref.empty();
  const bool book_pdf = is_book && book_ref.value("format", "") == "pdf";
  const bool encrypted = is_book && book_ref.value("encrypted", false);
  const bool vector_mode = is_book && book_ref.value("vector", "raster") == "svg";

  bool any_source_page = false;
  for (const int index : indexes) {
    const json& summary = pages[static_cast<size_t>(index)];
    if (is_book && !summary.value("isNotePage", false)) {
      any_source_page = true;
      break;
    }
  }

  int64_t source_size = 0;
  const std::string source_asset_id = json_string(book_ref, "assetId");
  if (is_book && any_source_page && !source_asset_id.empty()) {
    try {
      source_size = get_asset_size(doc, source_asset_id);
    } catch (...) {
      source_size = 0;
    }
  }

  std::string fallback_reason;
  if (is_book) {
    if (!book_pdf) fallback_reason = kFallbackEpub;
    else if (encrypted) fallback_reason = kFallbackEncrypted;
    else if (source_size <= 0) fallback_reason = kFallbackStreamFailed;
    else if (static_cast<uint64_t>(source_size) >
             static_cast<uint64_t>(kMaxVectorSourceBytes)) {
      fallback_reason = kFallbackLarge;
    } else if (!vector_mode) {
      fallback_reason =
          sanitize_utf8(json_string(book_ref, "vectorFallbackReason"));
      if (fallback_reason.empty()) fallback_reason = kFallbackLarge;
    }
  }

  bool use_source = is_book && book_pdf && !encrypted && vector_mode &&
                    any_source_page && source_size > 0 &&
                    static_cast<uint64_t>(source_size) <=
                        static_cast<uint64_t>(kMaxVectorSourceBytes);
  TempPath source_temp;
  bool source_stream_failed = false;
  if (use_source) {
    if (export_cancel_requested(cancel_path)) {
      return cancelled_export_response({});
    }
    const fs::path temp_source =
        fs::temp_directory_path() / ("meowo-export-src-" + new_id() + ".pdf");
    source_temp.set(temp_source);
    try {
      extract_asset_to_file(doc, source_asset_id, temp_source);
    } catch (...) {
      source_temp.release();
      remove_path_quietly(temp_source);
      use_source = false;
      source_stream_failed = true;
      fallback_reason = kFallbackStreamFailed;
    }
  }
  if (export_cancel_requested(cancel_path)) {
    return cancelled_export_response({});
  }

  const fs::path temp_target = target_path.string() + ".tmp-" + new_id();
  TempPath target_cleanup(temp_target);
  BookExportRequest export_request;
  export_request.targetPath = temp_target.string();
  export_request.sourcePath = use_source ? source_temp.path().string() : "";
  export_request.sourceEncrypted = encrypted;
  export_request.preserveTextLayer = preserve_text_layer;
  export_request.studyTapeMode = study_tape_mode;
  export_request.progressPath = progress_path;
  export_request.cancelPath = cancel_path;
  std::vector<std::string> pre_warnings;

  for (const int index : indexes) {
    const json& summary = pages[static_cast<size_t>(index)];
    const json page = load_page(doc, json_string(summary, "id"), -1);
    BookExportPage out;
    out.pageNumber = index + 1;
    out.documentPageIndex = index;
    out.notePage = !is_book || page.value("isNotePage", false);
    out.overlayBelowInk = out.notePage;
    out.width = has_region ? region_width : page.value("width", 595.276);
    out.height = has_region ? region_height : page.value("height", 841.89);
    if (!(out.width > 0) || !(out.height > 0)) {
      out.width = 595.276;
      out.height = 841.89;
    }
    if (!has_region && page.contains("margins") && page["margins"].is_object()) {
      const json& m = page["margins"];
      out.marginTop = std::clamp(m.value("top", 0.0), 0.0, 1200.0);
      out.marginRight = std::clamp(m.value("right", 0.0), 0.0, 1200.0);
      out.marginBottom = std::clamp(m.value("bottom", 0.0), 0.0, 1200.0);
      out.marginLeft = std::clamp(m.value("left", 0.0), 0.0, 1200.0);
    }
    if (!overlay_dir.empty()) {
      const fs::path overlay =
          fs::path(overlay_dir) / ("overlay-" + std::to_string(index) + ".png");
      if (path_entry_exists(overlay)) {
        if (is_regular_file_path(overlay) && overlay_file_has_png_signature(overlay)) {
          out.overlayPath = overlay.string();
        } else {
          pre_warnings.push_back("Page " + std::to_string(index + 1) +
                                 " overlay image is invalid");
        }
      } else if (page_has_raster_content(page)) {
        pre_warnings.push_back("Page " + std::to_string(index + 1) +
                               " has no raster overlay image");
      }
    } else if (page_has_raster_content(page)) {
      pre_warnings.push_back("Page " + std::to_string(index + 1) +
                             " has no raster overlay image");
    }
    out.strokes = collect_strokes(page, brushes, has_region ? region_x : 0.0,
                                  has_region ? region_y : 0.0);

    if (is_book && !out.notePage) {
      const json& source_index_value = page.value("sourceIndex", json(nullptr));
      const int source_index =
          source_index_value.is_number_integer() ? source_index_value.get<int>() : -1;
      out.sourceIndex = source_index;
      const int source_page_count = book_ref.value("pageCount", 0);
      if (source_index < 0 || source_index >= source_page_count) {
        out.forceFallback = true;
        out.fallbackReason = kFallbackMissingIndex;
      } else if (!use_source) {
        out.forceFallback = true;
        out.fallbackReason = source_stream_failed ? kFallbackStreamFailed
                                                  : (fallback_reason.empty()
                                                         ? kFallbackLarge
                                                         : fallback_reason);
      }
      const std::string page_asset = json_string(page, "sourceAssetId");
      if (!page_asset.empty()) {
        const fs::path path = doc_path;
        out.loadFallbackPng = [path, page_asset]() {
          Database source_db = open_document_db(path, true);
          constexpr int64_t kMaxFallbackPngBytes = 64ll * 1024ll * 1024ll;
          const int64_t size = get_asset_size(source_db, page_asset);
          if (size > kMaxFallbackPngBytes) {
            throw CoreError("asset_too_large",
                            "Stored page bitmap exceeds the 64 MiB PDF fallback limit");
          }
          return load_asset_bytes(source_db, page_asset, kMaxFallbackPngBytes);
        };
      } else if (source_index >= 0 && !book_ref.value("encrypted", false)) {
        // Lazy-imported unencrypted PDF: render fallback PNG on-demand directly
        // from the stored book_source BLOB via MuPDF session cache.
        const fs::path path = doc_path;
        const std::string asset_id = json_string(book_ref, "assetId");
        const std::string fmt = json_string(book_ref, "format");
        const int src_idx = source_index;
        BookSessionCache* cache = book_sessions_.get();
        out.loadFallbackPng = [path, doc_id, asset_id, fmt, src_idx, cache]() {
          std::string png;
          std::string err;
          if (!cache ||
              !cache->render_page_png_bytes(path, doc_id, asset_id, fmt,
                                            src_idx, 150.0, png, err)) {
            throw CoreError("pdf_export_failed",
                            err.empty() ? "Unable to render on-demand page fallback"
                                        : err);
          }
          return png;
        };
      }
    }
    export_request.pages.push_back(std::move(out));
  }

  if (export_cancel_requested(cancel_path)) {
    return cancelled_export_response(pre_warnings);
  }
  BookExportResult result = build_book_pdf(export_request);
  if (result.cancelled) {
    return cancelled_export_response(pre_warnings);
  }
  if (!result.ok) {
    throw CoreError("pdf_export_failed",
                    result.error.empty() ? "PDF export failed" : result.error);
  }
  if (export_cancel_requested(cancel_path)) {
    return cancelled_export_response(pre_warnings);
  }
  std::string publish_message;
  const PublishStatus status =
      publish_temp_file(temp_target, target_path, overwrite, publish_message);
  if (status == PublishStatus::kExists) {
    throw CoreError("target_exists", "Target file already exists");
  }
  if (status == PublishStatus::kFailed) {
    throw CoreError("pdf_export_failed", "Unable to finalize PDF: " + publish_message);
  }
  target_cleanup.release();
  result.outputBytes = static_cast<size_t>(file_size_or_zero(target_path));
  json fallbacks = json::array();
  for (const auto& fallback : result.fallbackPages) {
    fallbacks.push_back(json{{"pageNumber", fallback.pageNumber},
                             {"reason", sanitize_utf8(fallback.reason)},
                             {"detail", sanitize_utf8(fallback.detail)}});
  }
  json warnings = pre_warnings;
  for (const auto& warning : result.warnings) {
    warnings.push_back(sanitize_utf8(warning));
  }
  return json{{"ok", true},
              {"cancelled", false},
              {"exportedPages", result.exportedPages},
              {"vectorPages", result.vectorPages},
              {"fallbackPages", fallbacks},
              {"warnings", warnings},
              {"outputBytes", result.outputBytes}};
}

json Workspace::get_book_reader_info(const json& request) {
  const std::string document_id = require_string_field(request, "documentId");
  Database doc = open_document_db(document_path(document_id), true);
  const json meta = load_document_meta(doc);
  if (json_string(meta, "kind") != "book" || !meta.contains("book") ||
      !meta["book"].is_object()) {
    throw CoreError("not_a_book", "Document is not a book");
  }
  const ReaderBookInfo info = prepare_reader_book(doc, meta["book"]);
  const auto unavailable = [&](const std::string& reason) {
    return json{{"available", false},
                {"reason", reason},
                {"pageCount", info.pageCount},
                {"outline", json::array()},
                {"pageLabels", json::array()}};
  };
  if (!info.qualified) return unavailable(info.unavailableReason);

  sqlite3_int64 rowid = 0;
  int64_t blob_size = 0;
  if (!resolve_sqlite_blob_asset(doc.get(), info.assetId, kMaxVectorSourceBytes,
                                 rowid, blob_size)) {
    return unavailable("source_unavailable");
  }
  const MuPdfReaderInfoResult result =
      read_pdf_reader_info_from_blob(doc.get(), rowid, blob_size, info.pageCount);
  if (!result.opened) {
    return unavailable(result.encrypted ? "encrypted_pdf" : "source_open_failed");
  }
  if (result.encrypted) return unavailable("encrypted_pdf");
  if (result.outline_failed) {
    throw CoreError("outline_load_failed", "Unable to load book outline");
  }
  json page_labels = json::array();
  if (info.pageCount > 0 &&
      result.page_labels.size() == static_cast<size_t>(info.pageCount)) {
    for (const auto& label : result.page_labels) {
      page_labels.push_back(label);
    }
  }
  return json{{"available", true},
              {"reason", ""},
              {"pageCount", info.pageCount},
              {"outline", outline_entries_to_json(result.outline)},
              {"pageLabels", std::move(page_labels)}};
}

json Workspace::get_book_page_reader_data(const json& request) {
  const std::string document_id = require_string_field(request, "documentId");
  Database doc = open_document_db(document_path(document_id), true);
  const json meta = load_document_meta(doc);
  if (json_string(meta, "kind") != "book" || !meta.contains("book") ||
      !meta["book"].is_object()) {
    throw CoreError("not_a_book", "Document is not a book");
  }
  const ReaderBookInfo info = prepare_reader_book(doc, meta["book"]);
  if (!info.qualified) {
    throw CoreError("vector_unavailable", "Vector reader is not available for this book");
  }
  if (!request.contains("pageIndexes") || !request["pageIndexes"].is_array()) {
    throw CoreError("bad_request", "pageIndexes must be an array");
  }
  const json& raw_indexes = request["pageIndexes"];
  if (raw_indexes.empty() || raw_indexes.size() > kMaxReaderPageCount) {
    throw CoreError("bad_request", "Request between 1 and 8 pages");
  }
  std::vector<int> indexes;
  std::set<int> seen;
  for (const auto& item : raw_indexes) {
    const int index = strict_page_index(item, info.pageCount);
    if (!seen.insert(index).second) {
      throw CoreError("bad_request", "pageIndexes contains duplicate pages");
    }
    indexes.push_back(index);
  }

  sqlite3_int64 rowid = 0;
  int64_t blob_size = 0;
  if (!resolve_sqlite_blob_asset(doc.get(), info.assetId, kMaxVectorSourceBytes,
                                 rowid, blob_size)) {
    throw CoreError("source_unavailable", "Book source is unavailable");
  }
  const MuPdfPageReaderBatch batch = read_pdf_reader_pages_from_blob(
      doc.get(), rowid, blob_size, indexes, info.pageCount);
  if (batch.status == MuPdfReaderOpenStatus::kEncrypted) {
    throw CoreError("vector_unavailable", "Book source is encrypted");
  }
  if (batch.status != MuPdfReaderOpenStatus::kOk) {
    throw CoreError("source_open_failed", "Unable to open book source");
  }

  std::map<int, size_t> order;
  for (size_t i = 0; i < indexes.size(); ++i) order[indexes[i]] = i;
  struct FailureEntry {
    size_t order = 0;
    int index = 0;
    std::string error;
  };
  std::vector<FailureEntry> failure_entries;
  for (const auto& failure : batch.failures) {
    FailureEntry entry;
    entry.index = failure.index;
    const auto found = order.find(failure.index);
    entry.order = found == order.end() ? indexes.size() : found->second;
    entry.error = failure.error;
    failure_entries.push_back(std::move(entry));
  }

  json pages = json::array();
  for (const auto& page : batch.pages) {
    json page_json = reader_page_to_json(page);
    if (page_json.dump().size() > kMaxReaderPageJsonBytes) {
      FailureEntry entry;
      entry.index = page.index;
      const auto found = order.find(page.index);
      entry.order = found == order.end() ? indexes.size() : found->second;
      entry.error = "text_layer_too_large";
      failure_entries.push_back(std::move(entry));
      continue;
    }
    pages.push_back(std::move(page_json));
  }
  std::sort(failure_entries.begin(), failure_entries.end(),
            [](const FailureEntry& a, const FailureEntry& b) {
              if (a.order != b.order) return a.order < b.order;
              return a.index < b.index;
            });
  json failures = json::array();
  for (const auto& failure : failure_entries) {
    failures.push_back(json{{"index", failure.index},
                            {"error", sanitize_utf8(failure.error)}});
  }
  return json{{"pages", std::move(pages)}, {"failures", std::move(failures)}};
}

json Workspace::search_book_text(const json& request) {
  const std::string document_id = require_string_field(request, "documentId");
  const std::string raw_query = require_string_field(request, "query", true);
  std::string query;
  validate_search_query(raw_query, query);
  std::string mode = "vector";
  if (const auto raw_mode = optional_string_field(request, "mode")) {
    if (*raw_mode != "vector" && *raw_mode != "auto") {
      throw CoreError("bad_request", "Search mode must be vector or auto");
    }
    mode = *raw_mode;
  }
  const std::string cancel_path =
      optional_path_field(request, "cancelPath").value_or("");

  Database doc = open_document_db(document_path(document_id), true);
  const json meta = load_document_meta(doc);
  if (json_string(meta, "kind") != "book" || !meta.contains("book") ||
      !meta["book"].is_object()) {
    throw CoreError("not_a_book", "Document is not a book");
  }
  const ReaderBookInfo info = prepare_reader_book(doc, meta["book"]);
  if (mode == "auto" && !info.qualified) {
    bool query_cancelled = false;
    const FoldedStoredText folded_query =
        fold_stored_text(query, "", query_cancelled);
    return search_stored_book_text(doc, info, query, folded_query.match,
                                   cancel_path);
  }
  if (!info.qualified) {
    throw CoreError("vector_unavailable", "Vector reader is not available for this book");
  }
  const auto cancelled_response = [&]() {
    return json{{"cancelled", true},
                {"query", query},
                {"mode", "vector"},
                {"matches", json::array()},
                {"truncated", false}};
  };
  if (export_cancel_requested(cancel_path)) return cancelled_response();

  sqlite3_int64 rowid = 0;
  int64_t blob_size = 0;
  if (!resolve_sqlite_blob_asset(doc.get(), info.assetId, kMaxVectorSourceBytes,
                                 rowid, blob_size)) {
    throw CoreError("source_unavailable", "Book source is unavailable");
  }
  if (export_cancel_requested(cancel_path)) return cancelled_response();
  const MuPdfBookSearchResult result = search_pdf_book_text_from_blob(
      doc.get(), rowid, blob_size, query, info.pageCount, cancel_path);
  if (result.cancelled || export_cancel_requested(cancel_path)) {
    return cancelled_response();
  }
  if (result.status == MuPdfReaderOpenStatus::kEncrypted) {
    throw CoreError("vector_unavailable", "Book source is encrypted");
  }
  if (result.status != MuPdfReaderOpenStatus::kOk) {
    throw CoreError("source_open_failed", "Unable to open book source");
  }
  if (!result.failure_code.empty()) {
    throw CoreError(result.failure_code,
                    result.failure_code == "text_layer_too_large"
                        ? "Book text layer is too large"
                        : "Unable to read book page text");
  }
  if (result.failed) {
    throw CoreError("internal_error", "Unable to build search results");
  }
  json matches = json::array();
  for (const auto& match : result.matches) {
    json quads = json::array();
    for (const auto& quad : match.quads) {
      json entry = json::array();
      for (double value : quad.v) entry.push_back(value);
      quads.push_back(std::move(entry));
    }
    matches.push_back(json{{"index", match.pageIndex},
                           {"snippet", sanitize_utf8(match.snippet)},
                           {"quads", std::move(quads)}});
  }
  return json{{"query", query},
              {"mode", "vector"},
              {"matches", std::move(matches)},
              {"truncated", result.truncated}};
}

json Workspace::get_epub_reflow_page(const json& request) {
  const std::string document_id = require_string_field(request, "documentId");
  const int page_index = static_cast<int>(
      int64_field(request, "pageIndex", 0, 0, std::numeric_limits<int>::max()));
  const double width = optional_number_field(request, "width").value_or(420.0);
  const double height = optional_number_field(request, "height").value_or(680.0);
  const double font_size =
      optional_number_field(request, "fontSize").value_or(14.0);
  if (!std::isfinite(width) || width < 160.0 || width > 2400.0 ||
      !std::isfinite(height) || height < 200.0 || height > 3200.0 ||
      !std::isfinite(font_size) || font_size < 8.0 || font_size > 36.0) {
    throw CoreError("bad_request", "EPUB reflow viewport or fontSize is out of range");
  }

  Database doc = open_document_db(document_path(document_id), true);
  const json meta = load_document_meta(doc);
  if (json_string(meta, "kind") != "book" || !meta.contains("book") ||
      !meta["book"].is_object()) {
    throw CoreError("not_a_book", "Document is not a book");
  }
  const json& book = meta["book"];
  if (json_string(book, "format") != "epub") {
    throw CoreError("vector_unavailable", "Document is not a reflowable EPUB book");
  }
  const std::string asset_id = json_string(book, "assetId");
  if (asset_id.empty()) {
    throw CoreError("source_unavailable", "EPUB source asset is missing");
  }
  const MuPdfEpubReflowPage page = book_sessions_->render_epub_reflow_page(
      document_path(document_id), document_id, asset_id, page_index, width,
      height, font_size);
  if (!page.ok) {
    throw CoreError("source_open_failed",
                    page.error.empty() ? "Unable to render reflowable EPUB page"
                                       : page.error);
  }
  return json{{"pageCount", page.pageCount},
              {"pageIndex", page.pageIndex},
              {"width", page.width},
              {"height", page.height},
              {"svg", page.svg},
              {"text", page.text}};
}

RgbaRenderResult Workspace::render_book_page_rgba(
    const std::string& document_id,
    int32_t page_index,
    double scale,
    int32_t clip_x,
    int32_t clip_y,
    int32_t clip_w,
    int32_t clip_h) {
  std::lock_guard<std::mutex> guard(invoke_mutex_);
  RgbaRenderResult out;
  if (!safe_id(document_id)) {
    out.error_code = "bad_request";
    out.error_message = "Invalid documentId";
    return out;
  }
  const fs::path path = document_path(document_id);
  std::string format;
  std::string asset_id;
  try {
    Database doc = open_document_db(path, true);
    const json meta = load_document_meta(doc);
    if (json_string(meta, "kind") != "book" || !meta.contains("book") ||
        !meta["book"].is_object()) {
      out.error_code = "not_a_book";
      out.error_message = "Document is not a book";
      return out;
    }
    const json& book = meta["book"];
    if (book.value("encrypted", false)) {
      out.error_code = "vector_unavailable";
      out.error_message = "Encrypted book uses stored raster page snapshots";
      return out;
    }
    format = json_string(book, "format");
    if (format != "pdf" && format != "epub") {
      out.error_code = "vector_unavailable";
      out.error_message = "Unsupported book format";
      return out;
    }
    asset_id = json_string(book, "assetId");
    if (asset_id.empty()) {
      out.error_code = "source_unavailable";
      out.error_message = "Book source asset is missing";
      return out;
    }
  } catch (const CoreError& e) {
    out.error_code = e.code();
    out.error_message = e.message();
    return out;
  } catch (const std::exception& e) {
    out.error_code = "source_open_failed";
    out.error_message = e.what();
    return out;
  }
  return book_sessions_->render_page_rgba(path, document_id, asset_id, format,
                                          page_index, scale, clip_x, clip_y,
                                          clip_w, clip_h);
}

json Workspace::evict_book_session(const json& request) {
  const auto doc_id = optional_string_field(request, "documentId");
  if (doc_id && !doc_id->empty()) {
    if (!safe_id(*doc_id)) {
      throw CoreError("bad_request", "Invalid documentId");
    }
    book_sessions_->evict(*doc_id);
  } else {
    book_sessions_->clear();
  }
  return json{{"evicted", true},
              {"activeSessions", book_sessions_->active_session_count()},
              {"epubLayoutHits", book_sessions_->epub_layout_hits()},
              {"displayListHits", book_sessions_->display_list_hits()}};
}

}  // namespace meowo
