#include "workspace.h"

#include "asset_store.h"
#include "common/error.h"
#include "document_store.h"
#include "mupdf_export.h"
#include "mupdf_import.h"

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <fstream>
#include <limits>
#include <set>
#include <string>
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
    const fs::path temp = target.string() + ".tmp-" + new_id();
    const json value{{"phase", phase},
                     {"completed", completed},
                     {"total", total},
                     {"pageNumber", page_number}};
    {
      std::ofstream out(temp, std::ios::binary | std::ios::trunc);
      if (!out) return;
      const std::string text = value.dump();
      out.write(text.data(), static_cast<std::streamsize>(text.size()));
      out.flush();
      if (!out) return;
    }
    std::error_code ec;
    fs::rename(temp, target, ec);
    if (ec) {
      fs::remove(target, ec);
      fs::rename(temp, target, ec);
    }
  } catch (...) {
    // Progress is advisory and must never abort a long operation.
  }
}

bool file_starts_with_pdf_header(const fs::path& path) {
  std::ifstream in(path, std::ios::binary);
  if (!in) return false;
  char header[5] = {};
  in.read(header, sizeof(header));
  return in.gcount() == 5 && std::string(header, 5) == "%PDF-";
}

std::string source_mime_for(const fs::path& path) {
  std::string ext = path.extension().string();
  std::transform(ext.begin(), ext.end(), ext.begin(),
                 [](unsigned char c) { return static_cast<char>(std::tolower(c)); });
  if (ext == ".epub") return "application/epub+zip";
  if (file_starts_with_pdf_header(path)) return "application/pdf";
  return "application/epub+zip";
}

bool is_pdf_path(const fs::path& path) {
  return source_mime_for(path) == "application/pdf";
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

std::vector<int> parse_page_indexes(const json& request, int page_count) {
  std::vector<int> indexes;
  if (!request.contains("pageIndexes") || request["pageIndexes"].is_null()) {
    indexes.reserve(static_cast<size_t>(page_count));
    for (int i = 0; i < page_count; ++i) indexes.push_back(i);
    return indexes;
  }
  if (!request["pageIndexes"].is_array()) {
    throw CoreError("bad_request", "pageIndexes must be an array");
  }
  std::set<int> seen;
  for (const auto& item : request["pageIndexes"]) {
    if (!item.is_number_integer()) {
      throw CoreError("bad_request", "pageIndexes must contain integers");
    }
    const int index = item.get<int>();
    if (index < 0 || index >= page_count) {
      throw CoreError("bad_request", "pageIndexes contains an out-of-range page");
    }
    if (!seen.insert(index).second) {
      throw CoreError("bad_request", "pageIndexes contains a duplicate page");
    }
    indexes.push_back(index);
  }
  if (indexes.empty()) throw CoreError("no_pages", "No pages selected for export");
  return indexes;
}

}  // namespace

json Workspace::probe_book(const json& request) {
  const std::string source = json_string(request, "sourcePath");
  if (source.empty()) throw CoreError("bad_request", "sourcePath is required");
  if (!file_exists(source)) throw CoreError("file_not_found", "Book file not found");
  const MuPdfProbe probe =
      probe_with_mupdf(source, json_string(request, "password"));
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
              {"title", probe.title},
              {"author", probe.author},
              {"format", probe.format}};
}

json Workspace::import_book(const json& request) {
  require_writable();
  const std::string source = json_string(request, "sourcePath");
  if (source.empty()) throw CoreError("bad_request", "sourcePath is required");
  const fs::path source_path(source);
  if (!file_exists(source_path)) throw CoreError("file_not_found", "Book file not found");
  const int64_t source_size = file_size_or_zero(source_path);
  if (static_cast<uint64_t>(source_size) > static_cast<uint64_t>(kMaxAssetBytes)) {
    throw CoreError("asset_too_large", "A book source cannot exceed 512 MiB");
  }
  const std::string password = json_string(request, "password");
  const MuPdfProbe probe = probe_with_mupdf(source_path.string(), password);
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

  const bool pdf = is_pdf_path(source_path);
  const std::string mime = source_mime_for(source_path);
  std::string title = json_string(request, "title");
  if (trim(title).empty()) title = probe.title;
  if (trim(title).empty()) title = source_path.stem().string();
  title = validate_title(title);

  const std::string id = new_id();
  const std::string progress_path = json_string(request, "progressPath");
  const fs::path render_dir = import_dir() / id;
  ensure_directory(render_dir);
  TempPath render_cleanup(render_dir);
  const fs::path temp_doc = documents_dir() / (".import-" + id + ".meowo");
  TempPath doc_cleanup(temp_doc);

  write_progress(progress_path, "rendering", 0, probe.pageCount, 0);
  const MuPdfResult rendered =
      render_with_mupdf(source_path.string(), render_dir.string(), password, 0,
                        progress_path);
  if (!rendered.ok) {
    throw CoreError("book_import_failed",
                    rendered.error.empty() ? "Unable to render book pages" : rendered.error);
  }
  if (rendered.pageCount <= 0) {
    throw CoreError("book_import_failed", "Rendered book has no pages");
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
            {"title", probe.title},
            {"author", probe.author},
            {"vector", vector},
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
      save_asset_from_file(doc, source_asset_id, source_path.filename().string(), mime,
                           "book_source", source_path, source_size);
      tx.commit();
    }
    write_progress(progress_path, "saving", 0, rendered.pageCount, 0);
    for (int i = 0; i < rendered.pageCount; ++i) {
      const MuPdfPage& page = rendered.pages[static_cast<size_t>(i)];
      char page_name[64];
      std::snprintf(page_name, sizeof(page_name), "page-%04d.png", i + 1);
      char text_name[64];
      std::snprintf(text_name, sizeof(text_name), "page-%04d.txt", i + 1);
      const fs::path png_path = render_dir / page_name;
      if (!file_exists(png_path)) {
        throw CoreError("book_import_failed", "Rendered page image is missing");
      }
      const int64_t png_size = file_size_or_zero(png_path);
      if (static_cast<uint64_t>(png_size) > static_cast<uint64_t>(kMaxAssetBytes)) {
        throw CoreError("asset_too_large", "Rendered page exceeds the asset limit");
      }
      const std::string page_asset_id = new_id();
      const std::string page_id = new_id();
      const std::string layer_id = new_id();
      std::string text;
      if (auto content = read_small_text_file(render_dir / text_name, kMaxPageSearchBytes)) {
        text = std::move(*content);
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

  const fs::path final_path = document_path(id);
  {
    std::error_code ec;
    fs::rename(temp_doc, final_path, ec);
    if (ec) {
      throw CoreError("storage_failed", "Unable to finalize imported book: " + ec.message());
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
  const std::string source = json_string(request, "sourcePath");
  if (source.empty()) throw CoreError("bad_request", "sourcePath is required");
  const fs::path source_path(source);
  if (!file_exists(source_path)) throw CoreError("file_not_found", "Markdown file not found");
  constexpr int64_t kMaxMarkdownBytes = 8ll * 1024ll * 1024ll;
  if (file_size_or_zero(source_path) > kMaxMarkdownBytes) {
    throw CoreError("file_too_large", "Markdown files above 8 MiB are not supported");
  }
  const auto content = read_small_text_file(source_path, static_cast<size_t>(kMaxMarkdownBytes));
  if (!content) throw CoreError("file_unreadable", "Unable to read Markdown file");
  std::string title = json_string(request, "title");
  if (trim(title).empty()) title = source_path.stem().string();
  title = validate_title(title);
  const json paper = paper_from_request(request.contains("paper")
                                            ? request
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
                           {"markdown", *content}, {"fontSize", 16.0},
                           {"lineHeight", 1.5}, {"color", "#222222"},
                           {"align", "left"}, {"opacity", 1.0}}}});
    insert_layer_row(doc, json{{"id", layer_id}, {"pageId", page_id}, {"index", 0},
                               {"name", ""}, {"visible", true}, {"locked", false},
                               {"opacity", 1.0}});
    tx.commit();
  }
  const fs::path final_path = document_path(id);
  std::error_code ec;
  fs::rename(temp, final_path, ec);
  if (ec) throw CoreError("storage_failed", "Unable to create document file: " + ec.message());
  cleanup.release();
  sync_document_catalog(id);
  return json{{"id", id}, {"title", title}, {"pages", 1}};
}

json Workspace::render_book_pages_svg(const json& request) {
  const std::string doc_id = json_string(request, "documentId");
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
  for (const auto& item : raw_indexes) {
    if (!item.is_number_integer()) throw CoreError("bad_request", "Page index must be an integer");
    const int index = item.get<int>();
    if (index < 0 || index >= page_count) {
      throw CoreError("bad_request", "Page index out of range");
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
  const fs::path temp_pdf =
      fs::temp_directory_path() / ("meowo-svg-" + new_id() + ".pdf");
  TempPath cleanup(temp_pdf);
  extract_asset_to_file(doc, asset_id, temp_pdf);
  const auto rendered = render_pdf_pages_svg_from_path(temp_pdf.string(), indexes);
  json pages = json::array();
  json failures = json::array();
  for (const auto& page : rendered) {
    if (page.ok) {
      pages.push_back(json{{"index", page.pageIndex},
                           {"width", page.width},
                           {"height", page.height},
                           {"svg", page.svg}});
    } else {
      failures.push_back(json{{"index", page.pageIndex},
                              {"error", page.error.empty() ? "vector render failed" : page.error}});
    }
  }
  return json{{"pages", pages}, {"failures", failures}};
}

json Workspace::export_pdf(const json& request) {
  const std::string doc_id = json_string(request, "documentId");
  const std::string target = json_string(request, "targetPath");
  if (target.empty()) throw CoreError("bad_request", "targetPath is required");
  const fs::path doc_path = document_path(doc_id);
  if (!file_exists(doc_path)) throw CoreError("document_not_found", "Document not found");
  const fs::path target_path(target);
  if (!file_exists(target_path.parent_path())) {
    throw CoreError("target_directory_missing", "Target directory does not exist");
  }
  const bool overwrite = request.value("overwrite", false);
  if (file_exists(target_path) && !overwrite) {
    throw CoreError("target_exists", "Target file already exists");
  }

  Database doc = open_document_db(doc_path, true);
  const json meta = load_document_meta(doc);
  const std::string kind = meta.value("kind", "paged");
  const json pages = load_pages(doc);
  const json brushes = meta.value("brushes", default_brushes());
  const std::vector<int> indexes = parse_page_indexes(request, static_cast<int>(pages.size()));
  const json& book_ref = meta.contains("book") && meta["book"].is_object()
                             ? meta["book"]
                             : json::object();
  const bool is_book = kind == "book" && !book_ref.empty();
  const bool book_pdf = is_book && book_ref.value("format", "") == "pdf";
  const bool encrypted = is_book && book_ref.value("encrypted", false);
  const bool vector_mode = is_book && book_ref.value("vector", "raster") == "svg";

  bool has_region = false;
  double region_x = 0.0;
  double region_y = 0.0;
  double region_width = 0.0;
  double region_height = 0.0;
  if (request.contains("region") && request["region"].is_object()) {
    const json& region = request["region"];
    region_x = region.value("x", 0.0);
    region_y = region.value("y", 0.0);
    region_width = region.value("width", 0.0);
    region_height = region.value("height", 0.0);
    if (!(region_width > 0) || !(region_height > 0) || !std::isfinite(region_width) ||
        !std::isfinite(region_height) || !std::isfinite(region_x) ||
        !std::isfinite(region_y)) {
      throw CoreError("bad_request", "Invalid export region");
    }
    has_region = true;
  }

  const std::string overlay_dir = json_string(request, "overlayDir");
  const std::string progress_path = json_string(request, "progressPath");
  const std::string cancel_path = json_string(request, "cancelPath");

  int64_t source_size = 0;
  const std::string source_asset_id = json_string(book_ref, "assetId");
  if (is_book && !source_asset_id.empty()) {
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
    else if (static_cast<uint64_t>(source_size) > static_cast<uint64_t>(kMaxVectorSourceBytes)) {
      fallback_reason = kFallbackLarge;
    } else if (!vector_mode) {
      fallback_reason = json_string(book_ref, "vectorFallbackReason");
      if (fallback_reason.empty()) fallback_reason = kFallbackLarge;
    }
  }

  bool use_source = is_book && book_pdf && !encrypted && vector_mode &&
                    source_size > 0 &&
                    static_cast<uint64_t>(source_size) <=
                        static_cast<uint64_t>(kMaxVectorSourceBytes);
  TempPath source_temp;
  bool source_stream_failed = false;
  if (use_source) {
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

  const fs::path temp_target = target_path.string() + ".tmp-" + new_id();
  TempPath target_cleanup(temp_target);
  BookExportRequest export_request;
  export_request.targetPath = temp_target.string();
  export_request.sourcePath = use_source ? source_temp.path().string() : "";
  export_request.sourceEncrypted = encrypted;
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
    if (!overlay_dir.empty()) {
      const fs::path overlay = fs::path(overlay_dir) / ("overlay-" + std::to_string(index) + ".png");
      if (file_exists(overlay)) {
        out.overlayPath = overlay.string();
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
          return load_asset_bytes(source_db, page_asset, 64ll * 1024ll * 1024ll);
        };
      }
    }
    export_request.pages.push_back(std::move(out));
  }

  BookExportResult result = build_book_pdf(export_request);
  if (result.cancelled) {
    return json{{"ok", true},
                {"cancelled", true},
                {"exportedPages", json::array()},
                {"vectorPages", json::array()},
                {"fallbackPages", json::array()},
                {"warnings", pre_warnings},
                {"outputBytes", 0}};
  }
  if (!result.ok) {
    throw CoreError("pdf_export_failed",
                    result.error.empty() ? "PDF export failed" : result.error);
  }
  if (file_exists(target_path) && overwrite) remove_path_quietly(target_path);
  {
    std::error_code ec;
    fs::rename(temp_target, target_path, ec);
    if (ec) {
      // Cross-device fallback is not expected because the temp file lives next
      // to the target, but handle replacement failures gracefully.
      fs::remove(target_path, ec);
      fs::rename(temp_target, target_path, ec);
      if (ec) {
        throw CoreError("pdf_export_failed", "Unable to finalize PDF: " + ec.message());
      }
    }
  }
  target_cleanup.release();
  result.outputBytes = static_cast<size_t>(file_size_or_zero(target_path));
  json fallbacks = json::array();
  for (const auto& fallback : result.fallbackPages) {
    fallbacks.push_back(json{{"pageNumber", fallback.pageNumber},
                             {"reason", fallback.reason},
                             {"detail", fallback.detail}});
  }
  json warnings = pre_warnings;
  for (const auto& warning : result.warnings) warnings.push_back(warning);
  return json{{"ok", true},
              {"cancelled", false},
              {"exportedPages", result.exportedPages},
              {"vectorPages", result.vectorPages},
              {"fallbackPages", fallbacks},
              {"warnings", warnings},
              {"outputBytes", result.outputBytes}};
}

}  // namespace meowo
