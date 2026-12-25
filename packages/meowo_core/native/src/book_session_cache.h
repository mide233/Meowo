#pragma once

#include "mupdf_import.h"
#include "mupdf_reader.h"

#include <cstdint>
#include <filesystem>
#include <memory>
#include <string>
#include <utility>
#include <vector>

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

struct UnlockSessionResult {
  bool ok = false;
  bool wrong_password = false;
  std::string error;
};

// Thread-safe bounded LRU cache of open MuPDF document sessions (PDF + EPUB)
// reading directly from immutable content-addressed `blobs/<sha256>` files via
// `fz_open_file` (zero SQLite locks, bounded 48 MiB fz_store, decoupled mutex).
struct BookPageTextRangeEntry {
  int page_index = 0;
  std::string text;
  bool ok = false;
  bool truncated = false;
};

class BookSessionCache {
 public:
  BookSessionCache();
  ~BookSessionCache();
  BookSessionCache(const BookSessionCache&) = delete;
  BookSessionCache& operator=(const BookSessionCache&) = delete;

  // Fast check whether a session is already warm for |document_id|.
  bool has_session(const std::string& document_id) const;

  // Renders from an already-cached session without touching SQLite.
  RgbaRenderResult render_cached_session_rgba(const std::string& document_id,
                                              int32_t page_index,
                                              double scale,
                                              int32_t clip_x,
                                              int32_t clip_y,
                                              int32_t clip_w,
                                              int32_t clip_h);

  // Renders a full page (clip_w <= 0 || clip_h <= 0) or viewport-clipped tile
  // directly into a malloc-allocated RGBA8888 buffer (zero-copy pixmap).
  RgbaRenderResult render_page_rgba(const std::filesystem::path& blob_path,
                                    const std::string& document_id,
                                    const std::string& sha256,
                                    const std::string& format,
                                    const std::string& password,
                                    int32_t page_index,
                                    double scale,
                                    int32_t clip_x,
                                    int32_t clip_y,
                                    int32_t clip_w,
                                    int32_t clip_h);

  // Authenticates an encrypted PDF in memory and caches the unlocked session.
  UnlockSessionResult unlock_session(const std::filesystem::path& blob_path,
                                     const std::string& document_id,
                                     const std::string& sha256,
                                     const std::string& format,
                                     const std::string& password);

  // Layouts & extracts reflowable EPUB page metadata + text (no SVG!).
  MuPdfEpubReflowPage render_epub_reflow_page(
      const std::filesystem::path& blob_path,
      const std::string& document_id,
      const std::string& sha256,
      int32_t page_index,
      double width,
      double height,
      double font_size);

  // Layouts (if needed) & renders a reflowable EPUB page directly into a
  // malloc-allocated RGBA8888 buffer without reverting to fixed A4 layout.
  RgbaRenderResult render_epub_reflow_rgba(
      const std::filesystem::path& blob_path,
      const std::string& document_id,
      const std::string& sha256,
      int32_t page_index,
      double width,
      double height,
      double font_size,
      double scale);

  // Extracts structured text/links via the hot MuPDF session (with 8-page LRU).
  MuPdfPageReaderBatch read_page_reader_data(
      const std::filesystem::path& blob_path,
      const std::string& document_id,
      const std::string& sha256,
      const std::string& format,
      const std::string& password,
      const std::vector<int>& page_indexes,
      int page_count);

  // Searches via the hot MuPDF session (optionally restricted to FTS5-filtered
  // |candidate_pages|).
  MuPdfBookSearchResult search_pages(const std::filesystem::path& blob_path,
                                     const std::string& document_id,
                                     const std::string& sha256,
                                     const std::string& format,
                                     const std::string& password,
                                     const std::string& query,
                                     const std::vector<int>& candidate_pages,
                                     int page_count,
                                     const std::string& cancel_path);

  // Extracts plain text for a contiguous batch of pages (used by background
  // incremental 16-page FTS5 indexer).
  std::vector<BookPageTextRangeEntry> extract_page_texts_range(
      const std::filesystem::path& blob_path,
      const std::string& document_id,
      const std::string& sha256,
      const std::string& format,
      const std::string& password,
      int start_page,
      int count,
      size_t max_bytes_per_page);

  // Renders a single source page directly to PNG bytes (raster fallback).
  bool render_page_png_bytes(const std::filesystem::path& blob_path,
                             const std::string& document_id,
                             const std::string& sha256,
                             const std::string& format,
                             const std::string& password,
                             int32_t page_index,
                             double dpi,
                             std::string& png_out,
                             std::string& error_out);

  // Vector-renders an EPUB at (width, height, font_size) into a standalone
  // fixed-layout PDF file via MuPDF pdf_new_pdf_device.
  bool bake_epub_to_pdf_file(const std::filesystem::path& blob_path,
                             const std::filesystem::path& temp_pdf_path,
                             double width,
                             double height,
                             double font_size,
                             int& page_count_out,
                             std::string& error_out);

  void evict(const std::string& document_id);
  void clear();

  size_t active_session_count() const;
  uint64_t epub_layout_hits() const;
  uint64_t display_list_hits() const;

 private:
  struct Impl;
  std::unique_ptr<Impl> impl_;
};

}  // namespace meowo
