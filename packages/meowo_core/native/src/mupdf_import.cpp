#include "mupdf_import.h"

#include "common/util.h"
#include "mupdf_blob_stream.h"

#include <mupdf/fitz.h>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <limits>
#include <stdexcept>
#include <string>
#include <unordered_map>
#include <vector>

namespace meowo {
namespace {

constexpr float kRenderDpi = 96.0f;
constexpr float kPointsPerInch = 72.0f;
constexpr float kMaxRenderPixels = 5000.0f;
// A single page is returned through JSON/FFI; keep the transfer bounded.
constexpr size_t kMaxSvgBytes = 24ull * 1024ull * 1024ull;
constexpr size_t kMaxBatchSvgBytes = 48ull * 1024ull * 1024ull;
// Metadata is read dynamically (so valid long UTF-8 titles/authors are not
// split mid-codepoint), but still bounded against pathological documents.
constexpr size_t kMaxMetadataBytes = 64ull * 1024ull;
// vector_graphics_compiler rejects documents with more than 1000 <use>
// expansions. Font glyph references are inlined below; anything left is
// treated as unsupported so the caller keeps the PNG snapshot.
constexpr int kMaxUnresolvedUseRefs = 800;

void write_import_progress(const std::string& path, int completed, int total) {
  if (path.empty()) return;
  try {
    const json value{{"phase", "rendering"},
                     {"completed", completed},
                     {"total", total},
                     {"pageNumber", completed}};
    write_progress_json_atomic(std::filesystem::path(path), value.dump());
  } catch (...) {
    // Progress reporting is advisory and must never abort rendering.
  }
}

void copy_caught_message(fz_context* ctx, std::string& out) noexcept {
  try {
    const char* message = fz_caught_message(ctx);
    out.assign(message ? message : "未知错误");
  } catch (...) {
    try {
      out.clear();
    } catch (...) {
    }
  }
}

void set_error_text(std::string& out, const char* text) noexcept {
  try {
    out.assign(text ? text : "");
  } catch (...) {
    try {
      out.clear();
    } catch (...) {
    }
  }
}

bool next_utf8_codepoint(const char* data, size_t size, size_t index,
                         size_t& length) {
  const unsigned char lead = static_cast<unsigned char>(data[index]);
  if (lead < 0x80) {
    length = 1;
    return true;
  }
  if ((lead & 0xE0) == 0xC0) {
    length = 2;
  } else if ((lead & 0xF0) == 0xE0) {
    length = 3;
  } else if ((lead & 0xF8) == 0xF0) {
    length = 4;
  } else {
    return false;
  }
  if (index + length > size) return false;
  for (size_t j = 1; j < length; ++j) {
    if ((static_cast<unsigned char>(data[index + j]) & 0xC0) != 0x80) {
      return false;
    }
  }
  const unsigned char second = static_cast<unsigned char>(data[index + 1]);
  if (length == 2) return lead >= 0xC2;
  if (length == 3) {
    if (lead == 0xE0) return second >= 0xA0;
    if (lead == 0xED) return second <= 0x9F;
    return true;
  }
  if (lead == 0xF0) return second >= 0x90;
  if (lead == 0xF4) return second <= 0x8F;
  return lead <= 0xF4;
}

std::string utf8_safe_copy(const char* data, size_t max_bytes) {
  std::string out;
  if (!data || max_bytes == 0) return out;
  const size_t size = std::min(max_bytes, std::strlen(data));
  size_t i = 0;
  while (i < size) {
    size_t length = 0;
    if (next_utf8_codepoint(data, size, i, length)) {
      if (out.size() + length > max_bytes) break;
      out.append(data + i, length);
      i += length;
    } else {
      if (out.size() + 3 > max_bytes) break;
      out.append("\xEF\xBF\xBD");
      ++i;
    }
  }
  return out;
}

// Dynamic metadata buffer read inside fz_try. Uses plain malloc (no C++
// exceptions crossing MuPDF's longjmp boundary); the caller owns/frees |out|.
void lookup_metadata_heap(fz_context* ctx, fz_document* doc, const char* key,
                          char*& out) {
  out = nullptr;
  char probe[1] = {};
  const int needed = fz_lookup_metadata(ctx, doc, key, probe, sizeof(probe));
  if (needed <= 1) return;
  const size_t size = std::min<size_t>(
      static_cast<size_t>(needed), kMaxMetadataBytes + 1);
  char* buffer = static_cast<char*>(std::malloc(size));
  if (!buffer) return;
  out = buffer;
  buffer[0] = '\0';
  fz_lookup_metadata(ctx, doc, key, buffer, size);
  buffer[size - 1] = '\0';
}

bool document_is_encrypted(fz_context* ctx, fz_document* doc) {
  char encryption[128] = {};
  const int n = fz_lookup_metadata(ctx, doc, FZ_META_ENCRYPTION, encryption,
                                   sizeof(encryption));
  if (n <= 0) return false;
  encryption[sizeof(encryption) - 1] = '\0';
  return encryption[0] != '\0' && std::strcmp(encryption, "None") != 0;
}

// Owns the MuPDF context/document and any dynamically read metadata buffers.
struct PdfImportResources {
  fz_context* ctx = nullptr;
  fz_document** doc = nullptr;
  char** title = nullptr;
  char** author = nullptr;
  char** format = nullptr;

  PdfImportResources(fz_context* context, fz_document** document,
                     char** title_out, char** author_out, char** format_out)
      : ctx(context),
        doc(document),
        title(title_out),
        author(author_out),
        format(format_out) {}

  ~PdfImportResources() {
    if (title && *title) {
      std::free(*title);
      *title = nullptr;
    }
    if (author && *author) {
      std::free(*author);
      *author = nullptr;
    }
    if (format && *format) {
      std::free(*format);
      *format = nullptr;
    }
    if (!ctx) return;
    if (doc && *doc) {
      fz_drop_document(ctx, *doc);
      *doc = nullptr;
    }
    fz_drop_context(ctx);
  }
};

std::string attr_value(const std::string& tag, const std::string& name) {
  const std::string needle = " " + name + "=\"";
  const size_t start = tag.find(needle);
  if (start == std::string::npos) return {};
  const size_t value_start = start + needle.size();
  const size_t end = tag.find('"', value_start);
  if (end == std::string::npos) return {};
  return tag.substr(value_start, end - value_start);
}

void erase_attr(std::string& tag, const std::string& name) {
  const std::string needle = " " + name + "=\"";
  const size_t start = tag.find(needle);
  if (start == std::string::npos) return;
  const size_t value_start = start + needle.size();
  const size_t end = tag.find('"', value_start);
  if (end == std::string::npos) return;
  tag.erase(start, end - start + 1);
}

// MuPDF emits text as <path id="font_x_y"> definitions plus one <use> per
// glyph. Flutter's SVG parser expands every <use> and refuses pages with more
// than 1000 of them, so inline font glyphs as transformed <path> elements.
// Image/pattern <use> nodes are left intact (and capped below).
bool flatten_font_uses(const std::string& svg, std::string& out, std::string& error) {
  std::unordered_map<std::string, std::string> font_paths;
  size_t scan = 0;
  while ((scan = svg.find("<path", scan)) != std::string::npos) {
    const size_t end = svg.find("/>", scan);
    if (end == std::string::npos) break;
    const std::string tag = svg.substr(scan, end - scan + 2);
    const std::string id = attr_value(tag, "id");
    if (id.rfind("font_", 0) == 0) {
      const std::string d = attr_value(tag, "d");
      if (!d.empty()) font_paths.emplace(id, d);
    }
    scan = end + 2;
  }

  out.clear();
  out.reserve(svg.size() + svg.size() / 2);
  size_t pos = 0;
  while (true) {
    const size_t use = svg.find("<use", pos);
    if (use == std::string::npos) {
      out.append(svg, pos, std::string::npos);
      break;
    }
    const size_t end = svg.find("/>", use);
    if (end == std::string::npos) {
      out.append(svg, pos, std::string::npos);
      break;
    }
    out.append(svg, pos, use - pos);
    const std::string tag = svg.substr(use, end - use + 2);
    std::string href = attr_value(tag, "xlink:href");
    if (href.empty()) href = attr_value(tag, "href");
    if (!href.empty() && href.front() == '#') href.erase(0, 1);
    const auto font = font_paths.find(href);
    if (font == font_paths.end()) {
      out.append(tag);
    } else {
      std::string attrs = tag.substr(4, tag.size() - 6);
      erase_attr(attrs, "xlink:href");
      erase_attr(attrs, "href");
      erase_attr(attrs, "data-text");
      while (!attrs.empty() && attrs.back() == ' ') attrs.pop_back();
      out.append("<path");
      out.append(attrs);
      out.append(" d=\"");
      out.append(font->second);
      out.append("\"/>");
    }
    pos = end + 2;
    if (out.size() > kMaxSvgBytes) {
      error = "页面矢量内容过大";
      return false;
    }
  }

  int remaining_uses = 0;
  scan = 0;
  while ((scan = out.find("<use", scan)) != std::string::npos) {
    ++remaining_uses;
    scan += 4;
  }
  if (remaining_uses > kMaxUnresolvedUseRefs) {
    error = "页面矢量引用过多，已回退位图";
    return false;
  }
  if (out.size() > kMaxSvgBytes) {
    error = "页面矢量内容过大";
    return false;
  }
  return true;
}

void render_pdf_page_svg(fz_context* ctx, fz_document* doc, int page_index,
                         MuPdfVectorPage& result) {
  result.pageIndex = page_index;
  fz_page* page = nullptr;
  fz_buffer* buffer = nullptr;
  fz_document_writer* writer = nullptr;
  std::string raw_svg;
  bool rendered = false;
  fz_var(page);
  fz_var(buffer);
  fz_var(writer);
  fz_var(rendered);
  fz_var(raw_svg);

  fz_try(ctx) {
    page = fz_load_page(ctx, doc, page_index);
    if (!page) fz_throw(ctx, FZ_ERROR_ARGUMENT, "无法加载页面");
    const fz_rect bounds = fz_bound_page(ctx, page);
    result.width = bounds.x1 - bounds.x0;
    result.height = bounds.y1 - bounds.y0;
    if (!std::isfinite(result.width) || !std::isfinite(result.height) ||
        !(result.width > 0.0) || !(result.height > 0.0)) {
      fz_throw(ctx, FZ_ERROR_ARGUMENT, "页面尺寸无效");
    }

    buffer = fz_new_buffer(ctx, 64 * 1024);
    writer = fz_new_document_writer_with_buffer(ctx, buffer, "svg", "text=path");
    fz_device* device = fz_begin_page(ctx, writer, bounds);
    fz_run_page(ctx, page, device, fz_identity, nullptr);
    fz_end_page(ctx, writer);
    fz_close_document_writer(ctx, writer);
    // Do NOT null |writer| here: fz_close_document_writer only flushes/closes
    // the output; fz_drop_document_writer below is still required to free it.

    unsigned char* data = nullptr;
    const size_t length = fz_buffer_storage(ctx, buffer, &data);
    if (!data || length == 0) fz_throw(ctx, FZ_ERROR_ARGUMENT, "页面矢量输出为空");
    if (length > kMaxSvgBytes * 2) {
      fz_throw(ctx, FZ_ERROR_LIMIT, "页面矢量内容过大");
    }
    bool assigned = true;
    try {
      raw_svg.assign(reinterpret_cast<const char*>(data), length);
    } catch (...) {
      assigned = false;
    }
    if (!assigned) {
      fz_throw(ctx, FZ_ERROR_LIMIT, "页面矢量内容过大");
    }
    rendered = true;
  }
  fz_catch(ctx) {
    result.ok = false;
    result.svg.clear();
    copy_caught_message(ctx, result.error);
  }

  if (writer) fz_drop_document_writer(ctx, writer);
  if (buffer) fz_drop_buffer(ctx, buffer);
  if (page) fz_drop_page(ctx, page);
  if (!rendered) return;

  try {
    std::string flattened;
    std::string flatten_error;
    if (!flatten_font_uses(raw_svg, flattened, flatten_error)) {
      result.ok = false;
      result.error.assign(flatten_error);
      return;
    }
    result.svg = std::move(flattened);
    result.ok = true;
  } catch (const std::exception& e) {
    result.ok = false;
    result.svg.clear();
    try {
      result.error.assign(e.what());
    } catch (...) {
      result.error.clear();
    }
  } catch (...) {
    result.ok = false;
    result.svg.clear();
    result.error.clear();
  }
}

fz_document* open_mupdf_document_with_hint(fz_context* ctx,
                                           const std::string& sourcePath,
                                           const std::string& mimeHint) {
  if (mimeHint.empty()) {
    return fz_open_document(ctx, sourcePath.c_str());
  }
  fz_stream* stm = fz_open_file(ctx, sourcePath.c_str());
  if (!stm) fz_throw(ctx, FZ_ERROR_SYSTEM, "无法打开源文档文件");
  fz_document* doc = nullptr;
  fz_try(ctx) {
    doc = fz_open_document_with_stream(ctx, mimeHint.c_str(), stm);
  }
  fz_always(ctx) {
    fz_drop_stream(ctx, stm);
  }
  fz_catch(ctx) {
    fz_rethrow(ctx);
  }
  return doc;
}

}  // namespace

MuPdfResult render_with_mupdf(const std::string& sourcePath,
                              const std::string& outputDir,
                              const std::string& password, int maxPages,
                              const std::string& progressPath,
                              const std::string& mimeHint) {
  MuPdfResult result;
  result.version = FZ_VERSION;

  fz_context* ctx = fz_new_context(nullptr, nullptr, FZ_STORE_DEFAULT);
  if (!ctx) {
    result.error = "无法创建 MuPDF 上下文";
    return result;
  }

  fz_document* doc = nullptr;
  fz_page* page = nullptr;
  fz_pixmap* pix = nullptr;
  fz_stext_page* stext = nullptr;
  fz_buffer* text_buffer = nullptr;
  int pageCount = 0;
  char* raw_title = nullptr;
  char* raw_author = nullptr;
  char* raw_format = nullptr;
  bool setup_ok = false;
  bool encrypted = false;

  PdfImportResources cleanup(ctx, &doc, &raw_title, &raw_author, &raw_format);
  fz_var(doc);
  fz_var(page);
  fz_var(pix);
  fz_var(stext);
  fz_var(text_buffer);
  fz_var(pageCount);
  fz_var(raw_title);
  fz_var(raw_author);
  fz_var(raw_format);
  fz_var(setup_ok);
  fz_var(encrypted);

  fz_try(ctx) {
    fz_register_document_handlers(ctx);
    doc = open_mupdf_document_with_hint(ctx, sourcePath, mimeHint);
    if (!doc) fz_throw(ctx, FZ_ERROR_ARGUMENT, "MuPDF 无法打开文档");

    if (document_is_encrypted(ctx, doc)) encrypted = true;
    if (fz_needs_password(ctx, doc)) {
      encrypted = true;
      // fz_needs_password remains true after successful authentication; the
      // return value of fz_authenticate_password is the authoritative result.
      if (password.empty() ||
          fz_authenticate_password(ctx, doc, password.c_str()) == 0) {
        fz_throw(ctx, FZ_ERROR_ARGUMENT, "文档已加密，需要正确的密码");
      }
    }

    if (fz_is_document_reflowable(ctx, doc)) {
      // Fixed A4 snapshot; the original EPUB is retained as a source asset.
      fz_layout_document(ctx, doc, 595.276f, 841.89f, 12.0f);
    }

    pageCount = fz_count_pages(ctx, doc);
    if (pageCount <= 0) fz_throw(ctx, FZ_ERROR_ARGUMENT, "文档没有可渲染页面");
    if (maxPages > 0 && pageCount > maxPages) {
      fz_throw(ctx, FZ_ERROR_ARGUMENT, "文档页数超过当前导入上限");
    }
    lookup_metadata_heap(ctx, doc, FZ_META_INFO_TITLE, raw_title);
    lookup_metadata_heap(ctx, doc, FZ_META_INFO_AUTHOR, raw_author);
    lookup_metadata_heap(ctx, doc, FZ_META_FORMAT, raw_format);
    setup_ok = true;
  }
  fz_catch(ctx) {
    copy_caught_message(ctx, result.error);
    result.ok = false;
  }
  if (!setup_ok) {
    if (result.error.empty()) {
      set_error_text(result.error, "MuPDF 无法打开文档");
    }
    return result;
  }

  result.encrypted = encrypted;
  result.pageCount = pageCount;

  bool reserved = true;
  try {
    result.pages.reserve(static_cast<size_t>(pageCount));
  } catch (...) {
    reserved = false;
  }
  if (!reserved) {
    set_error_text(result.error, "内存不足");
    return result;
  }
  write_import_progress(progressPath, 0, pageCount);

  for (int i = 0; i < pageCount; ++i) {
    char png_name[64] = {};
    char text_name[64] = {};
    std::snprintf(png_name, sizeof(png_name), "page-%04d.png", i + 1);
    std::snprintf(text_name, sizeof(text_name), "page-%04d.txt", i + 1);
    std::string png_path;
    std::string text_path;
    bool paths_ok = true;
    try {
      const std::filesystem::path base(outputDir);
      png_path = (base / std::filesystem::path(png_name)).string();
      text_path = (base / std::filesystem::path(text_name)).string();
    } catch (...) {
      paths_ok = false;
    }
    if (!paths_ok) {
      set_error_text(result.error, "内存不足");
      return result;
    }

    bool page_ok = false;
    float page_width = 0.0f;
    float page_height = 0.0f;
    fz_var(page_ok);
    fz_var(page_width);
    fz_var(page_height);
    fz_try(ctx) {
      page = fz_load_page(ctx, doc, i);
      if (!page) fz_throw(ctx, FZ_ERROR_ARGUMENT, "无法加载页面");
      const fz_rect bounds = fz_bound_page(ctx, page);
      const float width = bounds.x1 - bounds.x0;
      const float height = bounds.y1 - bounds.y0;
      if (!std::isfinite(width) || !std::isfinite(height) ||
          !(width > 0.0f) || !(height > 0.0f)) {
        fz_throw(ctx, FZ_ERROR_ARGUMENT, "页面尺寸无效");
      }

      const float dpiScale = kRenderDpi / kPointsPerInch;
      const float pixelCapScale = kMaxRenderPixels / std::max(width, height);
      const float scale = std::min(dpiScale, pixelCapScale);
      const fz_matrix ctm = fz_scale(scale, scale);
      pix = fz_new_pixmap_from_page(ctx, page, ctm, fz_device_rgb(ctx), 0);
      if (!pix) fz_throw(ctx, FZ_ERROR_ARGUMENT, "页面渲染失败");

      fz_save_pixmap_as_png(ctx, pix, png_path.c_str());

      stext = fz_new_stext_page_from_page(ctx, page, nullptr);
      if (stext) {
        text_buffer = fz_new_buffer_from_stext_page(ctx, stext);
        if (text_buffer) fz_save_buffer(ctx, text_buffer, text_path.c_str());
      }

      page_width = width;
      page_height = height;
      page_ok = true;
    }
    fz_always(ctx) {
      if (text_buffer) {
        fz_drop_buffer(ctx, text_buffer);
        text_buffer = nullptr;
      }
      if (stext) {
        fz_drop_stext_page(ctx, stext);
        stext = nullptr;
      }
      if (pix) {
        fz_drop_pixmap(ctx, pix);
        pix = nullptr;
      }
      if (page) {
        fz_drop_page(ctx, page);
        page = nullptr;
      }
    }
    fz_catch(ctx) {
      copy_caught_message(ctx, result.error);
      result.ok = false;
    }
    if (!page_ok) {
      if (result.error.empty()) {
        set_error_text(result.error, "页面渲染失败");
      }
      return result;
    }

    bool pushed = true;
    try {
      result.pages.push_back(MuPdfPage{static_cast<double>(page_width),
                                       static_cast<double>(page_height),
                                       std::string()});
    } catch (...) {
      pushed = false;
    }
    if (!pushed) {
      set_error_text(result.error, "内存不足");
      return result;
    }
    write_import_progress(progressPath, i + 1, pageCount);
  }

  try {
    result.title = utf8_safe_copy(raw_title, kMaxMetadataBytes);
    result.author = utf8_safe_copy(raw_author, kMaxMetadataBytes);
    result.format = utf8_safe_copy(raw_format, kMaxMetadataBytes);
  } catch (...) {
    set_error_text(result.error, "内存不足");
    return result;
  }
  result.ok = true;
  return result;
}

MuPdfResult inspect_pdf_for_lazy_import(const std::string& sourcePath,
                                        const std::string& password,
                                        int maxPages,
                                        const std::string& progressPath,
                                        const std::string& mimeHint) {
  MuPdfResult result;
  result.version = FZ_VERSION;

  fz_context* ctx = fz_new_context(nullptr, nullptr, 32ull * 1024ull * 1024ull);
  if (!ctx) {
    result.error = "无法创建 MuPDF 上下文";
    return result;
  }

  fz_document* doc = nullptr;
  fz_page* page = nullptr;
  fz_stext_page* stext = nullptr;
  fz_buffer* text_buffer = nullptr;
  int pageCount = 0;
  char* raw_title = nullptr;
  char* raw_author = nullptr;
  char* raw_format = nullptr;
  bool setup_ok = false;
  bool encrypted = false;

  PdfImportResources cleanup(ctx, &doc, &raw_title, &raw_author, &raw_format);
  fz_var(doc);
  fz_var(page);
  fz_var(stext);
  fz_var(text_buffer);
  fz_var(pageCount);
  fz_var(raw_title);
  fz_var(raw_author);
  fz_var(raw_format);
  fz_var(setup_ok);
  fz_var(encrypted);

  fz_try(ctx) {
    fz_register_document_handlers(ctx);
    doc = open_mupdf_document_with_hint(ctx, sourcePath, mimeHint);
    if (!doc) fz_throw(ctx, FZ_ERROR_ARGUMENT, "MuPDF 无法打开文档");

    if (document_is_encrypted(ctx, doc)) encrypted = true;
    if (fz_needs_password(ctx, doc)) {
      encrypted = true;
      if (password.empty() ||
          fz_authenticate_password(ctx, doc, password.c_str()) == 0) {
        fz_throw(ctx, FZ_ERROR_ARGUMENT, "文档已加密，需要正确的密码");
      }
    }

    if (fz_is_document_reflowable(ctx, doc)) {
      // Fixed A4 coordinates matching BookSessionCache fixed-page layout.
      fz_layout_document(ctx, doc, 595.276f, 841.89f, 12.0f);
    }

    pageCount = fz_count_pages(ctx, doc);
    if (pageCount <= 0) fz_throw(ctx, FZ_ERROR_ARGUMENT, "文档没有可渲染页面");
    if (maxPages > 0 && pageCount > maxPages) {
      fz_throw(ctx, FZ_ERROR_ARGUMENT, "文档页数超过当前导入上限");
    }
    lookup_metadata_heap(ctx, doc, FZ_META_INFO_TITLE, raw_title);
    lookup_metadata_heap(ctx, doc, FZ_META_INFO_AUTHOR, raw_author);
    lookup_metadata_heap(ctx, doc, FZ_META_FORMAT, raw_format);
    setup_ok = true;
  }
  fz_catch(ctx) {
    copy_caught_message(ctx, result.error);
    result.ok = false;
  }
  if (!setup_ok) {
    if (result.error.empty()) {
      set_error_text(result.error, "MuPDF 无法打开文档");
    }
    return result;
  }

  result.encrypted = encrypted;
  result.pageCount = pageCount;
  try {
    result.pages.reserve(static_cast<size_t>(pageCount));
  } catch (...) {
    set_error_text(result.error, "内存不足");
    return result;
  }
  write_import_progress(progressPath, 0, pageCount);

  constexpr size_t kMaxPageTextBytes = 256ull * 1024ull;
  for (int i = 0; i < pageCount; ++i) {
    bool page_ok = false;
    float page_width = 0.0f;
    float page_height = 0.0f;
    std::string page_text;
    fz_var(page_ok);
    fz_var(page_width);
    fz_var(page_height);

    fz_try(ctx) {
      page = fz_load_page(ctx, doc, i);
      if (!page) fz_throw(ctx, FZ_ERROR_ARGUMENT, "无法加载页面");
      const fz_rect bounds = fz_bound_page(ctx, page);
      const float width = bounds.x1 - bounds.x0;
      const float height = bounds.y1 - bounds.y0;
      if (!std::isfinite(width) || !std::isfinite(height) ||
          !(width > 0.0f) || !(height > 0.0f)) {
        fz_throw(ctx, FZ_ERROR_ARGUMENT, "页面尺寸无效");
      }

      stext = fz_new_stext_page_from_page(ctx, page, nullptr);
      if (stext) {
        text_buffer = fz_new_buffer_from_stext_page(ctx, stext);
        if (text_buffer) {
          unsigned char* ptr = nullptr;
          const size_t len = fz_buffer_storage(ctx, text_buffer, &ptr);
          if (ptr && len > 0) {
            page_text.assign(reinterpret_cast<const char*>(ptr),
                             std::min(len, kMaxPageTextBytes));
          }
        }
      }
      page_width = width;
      page_height = height;
      page_ok = true;
    }
    fz_always(ctx) {
      if (text_buffer) {
        fz_drop_buffer(ctx, text_buffer);
        text_buffer = nullptr;
      }
      if (stext) {
        fz_drop_stext_page(ctx, stext);
        stext = nullptr;
      }
      if (page) {
        fz_drop_page(ctx, page);
        page = nullptr;
      }
    }
    fz_catch(ctx) {
      copy_caught_message(ctx, result.error);
      result.ok = false;
    }
    if (!page_ok) {
      if (result.error.empty()) {
        set_error_text(result.error, "页面解析失败");
      }
      return result;
    }

    try {
      result.pages.push_back(MuPdfPage{
          static_cast<double>(page_width),
          static_cast<double>(page_height),
          truncate_utf8(sanitize_utf8(page_text), kMaxPageTextBytes)});
    } catch (...) {
      set_error_text(result.error, "内存不足");
      return result;
    }
    if (i == 0 || (i + 1) == pageCount || ((i + 1) % 16) == 0) {
      write_import_progress(progressPath, i + 1, pageCount);
    }
  }

  try {
    result.title = utf8_safe_copy(raw_title, kMaxMetadataBytes);
    result.author = utf8_safe_copy(raw_author, kMaxMetadataBytes);
    result.format = utf8_safe_copy(raw_format, kMaxMetadataBytes);
  } catch (...) {
    set_error_text(result.error, "内存不足");
    return result;
  }
  result.ok = true;
  return result;
}

MuPdfProbe probe_with_mupdf(const std::string& sourcePath,
                            const std::string& password,
                            const std::string& mimeHint) {
  MuPdfProbe result;
  fz_context* ctx = fz_new_context(nullptr, nullptr, FZ_STORE_DEFAULT);
  if (!ctx) {
    result.error = "无法创建 MuPDF 上下文";
    return result;
  }
  fz_document* doc = nullptr;
  char* raw_title = nullptr;
  char* raw_author = nullptr;
  char* raw_format = nullptr;
  PdfImportResources cleanup(ctx, &doc, &raw_title, &raw_author, &raw_format);
  fz_var(doc);
  fz_var(raw_title);
  fz_var(raw_author);
  fz_var(raw_format);
  bool ok = false;
  bool encrypted = false;
  bool needs_password = false;
  bool wrong_password = false;
  int page_count = 0;
  fz_var(ok);
  fz_var(encrypted);
  fz_var(needs_password);
  fz_var(wrong_password);
  fz_var(page_count);
  fz_try(ctx) {
    fz_register_document_handlers(ctx);
    doc = open_mupdf_document_with_hint(ctx, sourcePath, mimeHint);
    if (!doc) fz_throw(ctx, FZ_ERROR_ARGUMENT, "MuPDF 无法打开文档");
    if (document_is_encrypted(ctx, doc)) encrypted = true;
    if (fz_needs_password(ctx, doc)) {
      encrypted = true;
      if (password.empty()) {
        needs_password = true;
        fz_throw(ctx, FZ_ERROR_ARGUMENT, "book_password_required");
      }
      if (!fz_authenticate_password(ctx, doc, password.c_str())) {
        needs_password = true;
        wrong_password = true;
        fz_throw(ctx, FZ_ERROR_ARGUMENT, "book_password_invalid");
      }
    }
    if (fz_is_document_reflowable(ctx, doc)) {
      fz_layout_document(ctx, doc, 595.276f, 841.89f, 12.0f);
    }
    page_count = fz_count_pages(ctx, doc);
    lookup_metadata_heap(ctx, doc, FZ_META_INFO_TITLE, raw_title);
    lookup_metadata_heap(ctx, doc, FZ_META_INFO_AUTHOR, raw_author);
    lookup_metadata_heap(ctx, doc, FZ_META_FORMAT, raw_format);
    ok = true;
  }
  fz_catch(ctx) {
    copy_caught_message(ctx, result.error);
  }
  result.ok = false;
  result.encrypted = encrypted;
  result.needsPassword = needs_password;
  result.wrongPassword = wrong_password;
  result.pageCount = page_count;
  if (needs_password) {
    try {
      result.error = wrong_password ? "book_password_invalid"
                                    : "book_password_required";
    } catch (...) {
      result.error.clear();
    }
  }
  if (ok) {
    try {
      result.title = utf8_safe_copy(raw_title, kMaxMetadataBytes);
      result.author = utf8_safe_copy(raw_author, kMaxMetadataBytes);
      result.format = utf8_safe_copy(raw_format, kMaxMetadataBytes);
      result.ok = true;
    } catch (...) {
      result.ok = false;
      result.title.clear();
      result.author.clear();
      result.format.clear();
      set_error_text(result.error, "内存不足");
    }
  }
  return result;
}

namespace {

std::vector<MuPdfVectorPage> render_pdf_pages_svg_impl(
    const std::string* pdfPath, sqlite3* db, int64_t rowid, int64_t size,
    const std::vector<int>& pageIndexes) {
  std::vector<MuPdfVectorPage> results(pageIndexes.size());
  for (size_t i = 0; i < pageIndexes.size(); ++i) {
    results[i].pageIndex = pageIndexes[i];
  }
  if (pdfPath && pdfPath->empty()) {
    for (auto& page : results) page.error = "书籍源文件为空";
    return results;
  }

  fz_context* ctx = fz_new_context(nullptr, nullptr, FZ_STORE_DEFAULT);
  if (!ctx) {
    for (auto& page : results) page.error = "无法创建 MuPDF 上下文";
    return results;
  }

  fz_document* doc = nullptr;
  fz_var(doc);
  struct DocCleanup {
    fz_context* ctx;
    fz_document** doc;
    DocCleanup(fz_context* context, fz_document** document)
        : ctx(context), doc(document) {}
    ~DocCleanup() {
      if (*doc) {
        fz_drop_document(ctx, *doc);
        *doc = nullptr;
      }
      fz_drop_context(ctx);
    }
  } cleanup(ctx, &doc);

  bool setup_ok = false;
  int page_count = 0;
  std::string outer_error;
  fz_var(setup_ok);
  fz_var(page_count);
  fz_try(ctx) {
    fz_register_document_handlers(ctx);
    if (pdfPath) {
      doc = fz_open_document(ctx, pdfPath->c_str());
    } else {
      fz_stream* stm = open_sqlite_blob_stream(ctx, db, rowid, size);
      if (!stm) fz_throw(ctx, FZ_ERROR_SYSTEM, "无法打开 PDF 资产流");
      fz_try(ctx) {
        doc = fz_open_document_with_stream(ctx, "source.pdf", stm);
      }
      fz_always(ctx) {
        fz_drop_stream(ctx, stm);
      }
      fz_catch(ctx) {
        fz_rethrow(ctx);
      }
    }
    if (!doc) fz_throw(ctx, FZ_ERROR_ARGUMENT, "MuPDF 无法打开 PDF");
    if (document_is_encrypted(ctx, doc) || fz_needs_password(ctx, doc)) {
      fz_throw(ctx, FZ_ERROR_ARGUMENT, "文档已加密，保留位图页面");
    }
    page_count = fz_count_pages(ctx, doc);
    setup_ok = true;
  }
  fz_catch(ctx) {
    copy_caught_message(ctx, outer_error);
  }
  if (!setup_ok) {
    if (outer_error.empty()) outer_error = "MuPDF 无法打开 PDF";
    for (auto& page : results) {
      if (!page.ok && page.error.empty()) page.error = outer_error;
    }
    return results;
  }

  size_t total_svg_bytes = 0;
  bool batch_full = false;
  for (auto& result : results) {
    if (batch_full) {
      result.error = "批量矢量内容过大";
      continue;
    }
    if (result.pageIndex < 0 || result.pageIndex >= page_count) {
      result.error = "页面序号超出范围";
      continue;
    }
    render_pdf_page_svg(ctx, doc, result.pageIndex, result);
    if (result.ok) {
      total_svg_bytes += result.svg.size();
      if (total_svg_bytes > kMaxBatchSvgBytes) {
        result.ok = false;
        result.svg.clear();
        result.error = "批量矢量内容过大";
        batch_full = true;
      }
    }
  }
  return results;
}

}  // namespace

std::vector<MuPdfVectorPage> render_pdf_pages_svg_from_path(
    const std::string& pdfPath, const std::vector<int>& pageIndexes) {
  return render_pdf_pages_svg_impl(&pdfPath, nullptr, 0, 0, pageIndexes);
}

std::vector<MuPdfVectorPage> render_pdf_pages_svg_from_blob(
    sqlite3* db, int64_t rowid, int64_t size,
    const std::vector<int>& pageIndexes) {
  return render_pdf_pages_svg_impl(nullptr, db, rowid, size, pageIndexes);
}

MuPdfEpubReflowPage render_epub_reflow_page_from_blob(
    sqlite3* db, int64_t rowid, int64_t size, int pageIndex, double width,
    double height, double fontSize) {
  MuPdfEpubReflowPage out;
  fz_context* ctx = fz_new_context(nullptr, nullptr, FZ_STORE_DEFAULT);
  if (!ctx) {
    out.error = "无法创建 MuPDF 上下文";
    return out;
  }

  fz_document* doc = nullptr;
  fz_var(doc);
  struct DocCleanup {
    fz_context* ctx;
    fz_document** doc;
    DocCleanup(fz_context* context, fz_document** document)
        : ctx(context), doc(document) {}
    ~DocCleanup() {
      if (*doc) {
        fz_drop_document(ctx, *doc);
        *doc = nullptr;
      }
      fz_drop_context(ctx);
    }
  } cleanup(ctx, &doc);

  bool setup_ok = false;
  int page_count = 0;
  fz_var(setup_ok);
  fz_var(page_count);
  fz_try(ctx) {
    fz_register_document_handlers(ctx);
    fz_stream* stm = open_sqlite_blob_stream(ctx, db, rowid, size);
    if (!stm) fz_throw(ctx, FZ_ERROR_SYSTEM, "无法打开 EPUB 资产流");
    fz_try(ctx) {
      doc = fz_open_document_with_stream(ctx, "source.epub", stm);
    }
    fz_always(ctx) {
      fz_drop_stream(ctx, stm);
    }
    fz_catch(ctx) {
      fz_rethrow(ctx);
    }
    if (!doc) fz_throw(ctx, FZ_ERROR_ARGUMENT, "MuPDF 无法打开 EPUB");
    if (fz_is_document_reflowable(ctx, doc)) {
      fz_layout_document(ctx, doc, static_cast<float>(width),
                         static_cast<float>(height),
                         static_cast<float>(fontSize));
    }
    page_count = fz_count_pages(ctx, doc);
    if (page_count <= 0) fz_throw(ctx, FZ_ERROR_ARGUMENT, "EPUB 没有可渲染页面");
    setup_ok = true;
  }
  fz_catch(ctx) {
    copy_caught_message(ctx, out.error);
  }
  if (!setup_ok) {
    if (out.error.empty()) out.error = "MuPDF 无法打开 EPUB";
    return out;
  }

  const int clamped_index = std::clamp(pageIndex, 0, page_count - 1);
  out.pageCount = page_count;
  out.pageIndex = clamped_index;

  MuPdfVectorPage svg_page;
  render_pdf_page_svg(ctx, doc, clamped_index, svg_page);
  if (!svg_page.ok) {
    out.error = svg_page.error.empty() ? "EPUB 重排渲染失败" : svg_page.error;
    return out;
  }
  out.width = svg_page.width;
  out.height = svg_page.height;
  out.svg = std::move(svg_page.svg);

  // Best-effort plain text extraction for the reflowed page (bounded 256 KiB).
  fz_page* page = nullptr;
  fz_stext_page* stext = nullptr;
  fz_buffer* text_buf = nullptr;
  std::string extracted_text;
  fz_var(page);
  fz_var(stext);
  fz_var(text_buf);
  fz_try(ctx) {
    page = fz_load_page(ctx, doc, clamped_index);
    if (page) {
      stext = fz_new_stext_page_from_page(ctx, page, nullptr);
      if (stext) {
        text_buf = fz_new_buffer_from_stext_page(ctx, stext);
        if (text_buf) {
          unsigned char* ptr = nullptr;
          const size_t len = fz_buffer_storage(ctx, text_buf, &ptr);
          if (ptr && len > 0) {
            constexpr size_t kMaxTextBytes = 256ull * 1024ull;
            const size_t copy_len = std::min(len, kMaxTextBytes);
            extracted_text.assign(reinterpret_cast<const char*>(ptr), copy_len);
          }
        }
      }
    }
  }
  fz_always(ctx) {
    if (text_buf) fz_drop_buffer(ctx, text_buf);
    if (stext) fz_drop_stext_page(ctx, stext);
    if (page) fz_drop_page(ctx, page);
  }
  fz_catch(ctx) {
    extracted_text.clear();
  }
  out.text = truncate_utf8(sanitize_utf8(extracted_text), 256ull * 1024ull);
  out.ok = true;
  return out;
}

}  // namespace meowo
