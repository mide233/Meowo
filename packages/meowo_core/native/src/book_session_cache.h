#pragma once

#include <cstdint>
#include <filesystem>
#include <memory>
#include <string>

#include "mupdf_import.h"

namespace meowo {

struct RgbaRenderResult {
  bool ok = false;
  std::string error_code;
  std::string error_message;
  // malloc-allocated RGBA8888 pixel buffer; caller transfers ownership to C API
  // (freed via meowo_buffer_free / std::free).
  uint8_t* pixels = nullptr;
  int32_t width = 0;
  int32_t height = 0;
  int32_t stride = 0;
};

// Bounded LRU cache of open MuPDF document sessions (PDF + EPUB) owned by one
// Workspace instance (serialized under Workspace::invoke_mutex_).
//
// Key architectural invariants:
// 1. Zero persistent SQLite locks or file handles between calls: the underlying
//    read-only SQLite connection and sqlite3_blob are opened lazily on demand
//    ONLY for the duration of a single MuPDF render call, then closed before
//    returning. This prevents SQLITE_BUSY on WAL transition/writes and prevents
//    file-locking errors on Windows.
// 2. Hot in-memory MuPDF state: fz_document, xref, fz_store (decoded fonts &
//    images), bounded fz_display_list LRU (8 pages per PDF session), and
//    laid-out EPUB dimensions stay warm in RAM across page turns and zoom tiles.
class BookSessionCache {
 public:
  BookSessionCache();
  ~BookSessionCache();
  BookSessionCache(const BookSessionCache&) = delete;
  BookSessionCache& operator=(const BookSessionCache&) = delete;

  // Renders a full page (when clip_w <= 0 || clip_h <= 0) or a viewport-clipped
  // high-DPI tile in scaled pixel coordinates to an RGBA8888 buffer.
  RgbaRenderResult render_page_rgba(const std::filesystem::path& doc_path,
                                    const std::string& document_id,
                                    const std::string& asset_id,
                                    const std::string& format,
                                    int32_t page_index,
                                    double scale,
                                    int32_t clip_x,
                                    int32_t clip_y,
                                    int32_t clip_w,
                                    int32_t clip_h);

  // Renders one reflowable EPUB page, reusing the cached laid-out fz_document
  // whenever (document_id, asset_id, width, height, font_size) match.
  MuPdfEpubReflowPage render_epub_reflow_page(
      const std::filesystem::path& doc_path,
      const std::string& document_id,
      const std::string& asset_id,
      int32_t page_index,
      double width,
      double height,
      double font_size);

  // Renders a single source page directly to PNG bytes (used as an on-demand
  // raster fallback for lazy-imported PDFs during PDF export).
  bool render_page_png_bytes(const std::filesystem::path& doc_path,
                             const std::string& document_id,
                             const std::string& asset_id,
                             const std::string& format,
                             int32_t page_index,
                             double dpi,
                             std::string& png_out,
                             std::string& error_out);

  // Evicts any cached session for document_id (called before delete/purge).
  void evict(const std::string& document_id);

  // Drops all cached sessions (called on empty_trash / workspace teardown).
  void clear();

  // Observability for tests and diagnostics.
  size_t active_session_count() const;
  uint64_t epub_layout_hits() const;
  uint64_t display_list_hits() const;

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

}  // namespace meowo
