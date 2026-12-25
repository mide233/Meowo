#include "book_session_cache.h"

#include "common/error.h"
#include "common/util.h"

#include <algorithm>
#include <cmath>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <list>
#include <mutex>
#include <unordered_map>
#include <unordered_set>
#include <vector>

#ifdef MEOWO_HAS_MUPDF
#include "mupdf_sysfont.h"
#include <mupdf/fitz.h>
#include <mupdf/pdf.h>
#endif

namespace meowo {

#ifdef MEOWO_HAS_MUPDF

namespace {

constexpr size_t kMaxCachedSessions = 3;
constexpr size_t kMaxDisplayListsPerSession = 8;
constexpr size_t kMaxReaderPagesPerSession = 8;
constexpr size_t kSessionStoreBytes = 48ull * 1024ull * 1024ull;  // 48 MiB
constexpr int32_t kMaxTileDimension = 4096;
constexpr int64_t kMaxTilePixels = 16ll * 1024ll * 1024ll;  // 64 MiB RGBA cap
constexpr double kMinRenderScale = 0.05;
constexpr double kMaxRenderScale = 12.0;
constexpr double kEpubDefaultWidth = 595.276;
constexpr double kEpubDefaultHeight = 841.89;
constexpr double kEpubDefaultFontSize = 12.0;
constexpr size_t kMaxEpubTextBytes = 256ull * 1024ull;

struct CachedDisplayList {
  int32_t page_index = -1;
  fz_display_list* list = nullptr;
  fz_rect bounds = fz_empty_rect;
  bool has_scalable_image = false;
};

struct ScalableImageProbeDevice {
  fz_device super;
  bool found = false;
};

void probe_fill_image(fz_context* /*ctx*/, fz_device* dev, fz_image* img,
                      fz_matrix /*ctm*/, float /*alpha*/,
                      fz_color_params /*color_params*/) {
  if (img && img->scalable) {
    reinterpret_cast<ScalableImageProbeDevice*>(dev)->found = true;
  }
}

void probe_fill_image_mask(fz_context* /*ctx*/, fz_device* dev, fz_image* img,
                           fz_matrix /*ctm*/, fz_colorspace* /*cs*/,
                           const float* /*color*/, float /*alpha*/,
                           fz_color_params /*color_params*/) {
  if (img && img->scalable) {
    reinterpret_cast<ScalableImageProbeDevice*>(dev)->found = true;
  }
}

bool display_list_has_scalable_image(fz_context* ctx, fz_display_list* list) {
  if (!ctx || !list) return false;
  ScalableImageProbeDevice* probe = nullptr;
  bool found = false;
  fz_var(probe);
  fz_var(found);
  fz_try(ctx) {
    probe = reinterpret_cast<ScalableImageProbeDevice*>(
        fz_new_device_of_size(ctx, sizeof(ScalableImageProbeDevice)));
    probe->found = false;
    probe->super.fill_image = probe_fill_image;
    probe->super.fill_image_mask = probe_fill_image_mask;
    fz_run_display_list(ctx, list, &probe->super, fz_identity, fz_infinite_rect,
                        nullptr);
    fz_close_device(ctx, &probe->super);
    found = probe->found;
  }
  fz_always(ctx) {
    if (probe) fz_drop_device(ctx, &probe->super);
  }
  fz_catch(ctx) {
    found = false;
    fz_ignore_error(ctx);
  }
  return found;
}

struct CachedReaderPage {
  int page_index = -1;
  MuPdfPageReaderData data;
};

struct BookSession {
  std::string document_id;
  std::string sha256;
  std::string format;  // "pdf" | "epub"
  std::filesystem::path blob_path;
  std::string password;

  fz_context* ctx = nullptr;
  fz_document* doc = nullptr;
  int32_t page_count = 0;

  // EPUB layout tracking
  bool epub_laid_out = false;
  double layout_width = 0.0;
  double layout_height = 0.0;
  double layout_font_size = 0.0;

  // Bounded display-list LRU (most recent at front)
  std::list<CachedDisplayList> display_lists;
  // Bounded structured reader-data LRU (most recent at front)
  std::list<CachedReaderPage> reader_pages;

  ~BookSession() { close(); }

  void clear_display_lists() {
    if (!ctx) {
      display_lists.clear();
      return;
    }
    for (auto& entry : display_lists) {
      if (entry.list) fz_drop_display_list(ctx, entry.list);
    }
    display_lists.clear();
  }

  void close() {
    clear_display_lists();
    reader_pages.clear();
    if (ctx && doc) {
      fz_drop_document(ctx, doc);
      doc = nullptr;
    }
    if (ctx) {
      fz_drop_context(ctx);
      ctx = nullptr;
    }
    page_count = 0;
    epub_laid_out = false;
  }
};

}  // namespace

struct BookSessionCache::Impl {
  mutable std::mutex mutex;
  std::list<std::unique_ptr<BookSession>> sessions;
  uint64_t epub_layout_hits = 0;
  uint64_t display_list_hits = 0;

  BookSession* find_session_locked(const std::string& doc_id) {
    for (auto it = sessions.begin(); it != sessions.end(); ++it) {
      if ((*it)->document_id == doc_id) {
        if (it != sessions.begin()) {
          sessions.splice(sessions.begin(), sessions, it);
        }
        return sessions.front().get();
      }
    }
    return nullptr;
  }

  BookSession* get_or_open_locked(const std::filesystem::path& blob_path,
                                  const std::string& document_id,
                                  const std::string& sha256,
                                  const std::string& format,
                                  const std::string& password,
                                  std::string& error_code,
                                  std::string& error_msg) {
    if (BookSession* existing = find_session_locked(document_id)) {
      if (existing->sha256 == sha256 && existing->format == format &&
          existing->blob_path == blob_path &&
          (password.empty() || existing->password == password)) {
        return existing;
      }
      // Underlying blob or password changed: drop stale session.
      for (auto it = sessions.begin(); it != sessions.end(); ++it) {
        if ((*it)->document_id == document_id) {
          sessions.erase(it);
          break;
        }
      }
    }

    auto session = std::make_unique<BookSession>();
    session->document_id = document_id;
    session->sha256 = sha256;
    session->format = format;
    session->blob_path = blob_path;
    session->password = password;

    session->ctx = fz_new_context(nullptr, meowo_mupdf_locks(), kSessionStoreBytes);
    if (!session->ctx) {
      error_code = "out_of_memory";
      error_msg = "Out of memory creating MuPDF session context";
      return nullptr;
    }

    fz_context* ctx = session->ctx;
    const char* magic = (format == "epub") ? "book.epub" : "book.pdf";
    fz_document* doc = nullptr;
    bool needs_pw = false;
    bool wrong_pw = false;
    bool ok = false;
    fz_var(magic);
    fz_var(doc);
    fz_var(needs_pw);
    fz_var(wrong_pw);
    fz_var(ok);

    const std::string blob_path_str = blob_path.string();
    fz_try(ctx) {
      fz_register_document_handlers(ctx);
      install_meowo_system_fonts(ctx);
      fz_stream* stm = fz_open_file(ctx, blob_path_str.c_str());
      if (!stm) fz_throw(ctx, FZ_ERROR_SYSTEM, "Unable to open book blob file");
      fz_try(ctx) { doc = fz_open_document_with_stream(ctx, magic, stm); }
      fz_always(ctx) { fz_drop_stream(ctx, stm); }
      fz_catch(ctx) { fz_rethrow(ctx); }

      if (!doc) fz_throw(ctx, FZ_ERROR_ARGUMENT, "Unable to open book document");
      if (fz_needs_password(ctx, doc)) {
        if (password.empty()) {
          needs_pw = true;
          fz_throw(ctx, FZ_ERROR_ARGUMENT, "Password required");
        }
        if (!fz_authenticate_password(ctx, doc, password.c_str())) {
          wrong_pw = true;
          fz_throw(ctx, FZ_ERROR_ARGUMENT, "Incorrect password");
        }
      }
      if (format == "epub") {
        fz_layout_document(ctx, doc, static_cast<float>(kEpubDefaultWidth),
                           static_cast<float>(kEpubDefaultHeight),
                           static_cast<float>(kEpubDefaultFontSize));
        session->epub_laid_out = true;
        session->layout_width = kEpubDefaultWidth;
        session->layout_height = kEpubDefaultHeight;
        session->layout_font_size = kEpubDefaultFontSize;
      }
      session->page_count = fz_count_pages(ctx, doc);
      if (session->page_count <= 0) {
        fz_throw(ctx, FZ_ERROR_ARGUMENT, "Document has zero pages");
      }
      ok = true;
    }
    fz_catch(ctx) {
      const char* msg = fz_caught_message(ctx);
      error_msg = msg ? msg : "Unable to open book session";
      if (wrong_pw) error_code = "book_password_invalid";
      else if (needs_pw) error_code = "book_password_required";
      else error_code = "render_failed";
      fz_ignore_error(ctx);
    }

    if (!ok) {
      if (doc) fz_drop_document(ctx, doc);
      return nullptr;
    }
    session->doc = doc;

    while (sessions.size() >= kMaxCachedSessions) {
      sessions.pop_back();
    }
    sessions.push_front(std::move(session));
    return sessions.front().get();
  }

  bool get_or_build_display_list(BookSession* session, int32_t page_index,
                                 fz_display_list*& list_out,
                                 fz_rect& bounds_out, bool& has_scalable_out,
                                 std::string& error_out) {
    for (auto it = session->display_lists.begin();
         it != session->display_lists.end(); ++it) {
      if (it->page_index == page_index) {
        if (it != session->display_lists.begin()) {
          session->display_lists.splice(session->display_lists.begin(),
                                        session->display_lists, it);
        }
        ++display_list_hits;
        list_out = session->display_lists.front().list;
        bounds_out = session->display_lists.front().bounds;
        has_scalable_out = session->display_lists.front().has_scalable_image;
        return true;
      }
    }

    fz_context* ctx = session->ctx;
    fz_page* page = nullptr;
    fz_display_list* dlist = nullptr;
    fz_device* dev = nullptr;
    fz_rect bounds = fz_empty_rect;
    bool ok = false;
    fz_var(page);
    fz_var(dlist);
    fz_var(dev);
    fz_var(bounds);
    fz_var(ok);

    fz_try(ctx) {
      page = fz_load_page(ctx, session->doc, page_index);
      if (!page) fz_throw(ctx, FZ_ERROR_ARGUMENT, "Unable to load page");
      bounds = fz_bound_page(ctx, page);
      dlist = fz_new_display_list(ctx, bounds);
      dev = fz_new_list_device(ctx, dlist);
      fz_run_page(ctx, page, dev, fz_identity, nullptr);
      fz_close_device(ctx, dev);
      ok = true;
    }
    fz_always(ctx) {
      if (dev) fz_drop_device(ctx, dev);
      if (page) fz_drop_page(ctx, page);
    }
    fz_catch(ctx) {
      if (dlist) {
        fz_drop_display_list(ctx, dlist);
        dlist = nullptr;
      }
      const char* msg = fz_caught_message(ctx);
      error_out = msg ? msg : "Unable to build page display list";
      fz_ignore_error(ctx);
    }

    if (!ok || !dlist) return false;
    const bool has_scalable =
        (session->format == "epub") &&
        display_list_has_scalable_image(ctx, dlist);
    while (session->display_lists.size() >= kMaxDisplayListsPerSession) {
      auto& back = session->display_lists.back();
      if (back.list) fz_drop_display_list(ctx, back.list);
      session->display_lists.pop_back();
    }
    session->display_lists.push_front(
        CachedDisplayList{page_index, dlist, bounds, has_scalable});
    list_out = dlist;
    bounds_out = bounds;
    has_scalable_out = has_scalable;
    return true;
  }

  bool ensure_epub_layout(BookSession* session, double width, double height,
                          double font_size, std::string& error_out,
                          bool* cache_hit_out = nullptr) {
    if (!session || session->format != "epub" || !session->ctx || !session->doc) {
      return true;
    }
    if (session->epub_laid_out &&
        std::abs(session->layout_width - width) < 0.5 &&
        std::abs(session->layout_height - height) < 0.5 &&
        std::abs(session->layout_font_size - font_size) < 0.05) {
      if (cache_hit_out) *cache_hit_out = true;
      return true;
    }
    if (cache_hit_out) *cache_hit_out = false;
    fz_context* ctx = session->ctx;
    bool ok = false;
    fz_var(ok);
    fz_try(ctx) {
      session->epub_laid_out = false;
      session->page_count = 0;
      session->clear_display_lists();
      session->reader_pages.clear();
      fz_layout_document(ctx, session->doc,
                         static_cast<float>(width),
                         static_cast<float>(height),
                         static_cast<float>(font_size));
      session->page_count = fz_count_pages(ctx, session->doc);
      session->epub_laid_out = true;
      session->layout_width = width;
      session->layout_height = height;
      session->layout_font_size = font_size;
      ok = true;
    }
    fz_catch(ctx) {
      const char* msg = fz_caught_message(ctx);
      error_out = msg ? msg : "Unable to layout EPUB";
      fz_ignore_error(ctx);
    }
    return ok;
  }

  bool ensure_epub_fixed_layout(BookSession* session, std::string& error_out) {
    return ensure_epub_layout(session, kEpubDefaultWidth, kEpubDefaultHeight,
                              kEpubDefaultFontSize, error_out);
  }

  // Zero-copy RGBA render directly into malloc output buffer via
  // fz_new_pixmap_with_bbox_and_data!
  RgbaRenderResult render_session_rgba(BookSession* session, int32_t page_index,
                                       double scale, int32_t clip_x,
                                       int32_t clip_y, int32_t clip_w,
                                       int32_t clip_h,
                                       bool enforce_fixed_layout = true) {
    RgbaRenderResult res;
    if (!session || !session->ctx || !session->doc) {
      res.error_code = "render_failed";
      res.error_message = "Book session is not open";
      return res;
    }
    if (enforce_fixed_layout) {
      std::string layout_err;
      if (!ensure_epub_fixed_layout(session, layout_err)) {
        res.error_code = "render_failed";
        res.error_message = layout_err;
        return res;
      }
    }
    if (page_index < 0 || page_index >= session->page_count) {
      res.error_code = "page_not_found";
      res.error_message = "Book page index out of range";
      return res;
    }
    if (!std::isfinite(scale) || scale < kMinRenderScale ||
        scale > kMaxRenderScale) {
      res.error_code = "bad_request";
      res.error_message = "Render scale out of range";
      return res;
    }

    fz_display_list* dlist = nullptr;
    fz_rect page_bounds = fz_empty_rect;
    bool has_scalable = false;
    std::string dl_err;
    if (!get_or_build_display_list(session, page_index, dlist, page_bounds,
                                   has_scalable, dl_err)) {
      res.error_code = "render_failed";
      res.error_message = dl_err;
      return res;
    }

    const float fscale = static_cast<float>(scale);
    const fz_matrix ctm =
        fz_concat(fz_translate(-page_bounds.x0, -page_bounds.y0),
                  fz_scale(fscale, fscale));
    const fz_irect full_bbox =
        fz_round_rect(fz_transform_rect(page_bounds, ctm));
    fz_irect bbox = full_bbox;
    const bool is_clipped = (clip_w > 0 && clip_h > 0);
    if (is_clipped) {
      const int64_t x0 = static_cast<int64_t>(full_bbox.x0) + clip_x;
      const int64_t y0 = static_cast<int64_t>(full_bbox.y0) + clip_y;
      const int64_t x1 = x0 + clip_w;
      const int64_t y1 = y0 + clip_h;
      fz_irect req = fz_make_irect(
          static_cast<int32_t>(std::clamp<int64_t>(x0, full_bbox.x0, full_bbox.x1)),
          static_cast<int32_t>(std::clamp<int64_t>(y0, full_bbox.y0, full_bbox.y1)),
          static_cast<int32_t>(std::clamp<int64_t>(x1, full_bbox.x0, full_bbox.x1)),
          static_cast<int32_t>(std::clamp<int64_t>(y1, full_bbox.y0, full_bbox.y1)));
      bbox = fz_intersect_irect(full_bbox, req);
    }

    const int32_t w = bbox.x1 - bbox.x0;
    const int32_t h = bbox.y1 - bbox.y0;
    if (w <= 0 || h <= 0) {
      res.error_code = "bad_request";
      res.error_message = "Empty render clip region";
      return res;
    }
    if (w > kMaxTileDimension || h > kMaxTileDimension ||
        static_cast<int64_t>(w) * static_cast<int64_t>(h) > kMaxTilePixels) {
      res.error_code = "bad_request";
      res.error_message = "Requested render tile exceeds safety pixel cap";
      return res;
    }

    fz_context* ctx = session->ctx;
    fz_pixmap* pix = nullptr;
    fz_device* dev = nullptr;
    bool ok = false;
    fz_var(pix);
    fz_var(dev);
    fz_var(ok);

    // MuPDF scalable SVG images inside EPUB pages mis-offset when drawn into a
    // non-zero-origin clipped pixmap; render the full page and crop those tiles.
    if (is_clipped && has_scalable) {
      constexpr float kMaxFullScalableDim = 3800.0f;
      const float pw = std::max(1.0f, page_bounds.x1 - page_bounds.x0);
      const float ph = std::max(1.0f, page_bounds.y1 - page_bounds.y0);
      const float rscale =
          std::min(fscale, kMaxFullScalableDim / std::max(pw, ph));
      const fz_matrix full_ctm =
          fz_concat(fz_translate(-page_bounds.x0, -page_bounds.y0),
                    fz_scale(rscale, rscale));
      const fz_irect fb = fz_round_rect(fz_transform_rect(page_bounds, full_ctm));
      const int32_t fw = fb.x1 - fb.x0;
      const int32_t fh = fb.y1 - fb.y0;
      uint8_t* pixels = nullptr;
      int32_t crop_w = 0;
      int32_t crop_h = 0;
      int32_t stride = 0;
      fz_var(pixels);
      fz_var(crop_w);
      fz_var(crop_h);
      fz_var(stride);
      fz_try(ctx) {
        if (fw <= 0 || fh <= 0) {
          fz_throw(ctx, FZ_ERROR_ARGUMENT, "Empty scalable page bounds");
        }
        pix = fz_new_pixmap_with_bbox(ctx, fz_device_rgb(ctx), fb, nullptr, 1);
        fz_clear_pixmap_with_value(ctx, pix, 0xFF);
        dev = fz_new_draw_device(ctx, fz_identity, pix);
        fz_run_display_list(ctx, dlist, dev, full_ctm, fz_rect_from_irect(fb),
                            nullptr);
        fz_close_device(ctx, dev);
        const double ratio =
            static_cast<double>(rscale) / static_cast<double>(fscale);
        const int32_t cx0 = std::clamp(
            static_cast<int32_t>(std::lround((bbox.x0 - full_bbox.x0) * ratio)),
            0, std::max(0, fw - 1));
        const int32_t cy0 = std::clamp(
            static_cast<int32_t>(std::lround((bbox.y0 - full_bbox.y0) * ratio)),
            0, std::max(0, fh - 1));
        const int32_t cx1 = std::clamp(
            static_cast<int32_t>(std::lround((bbox.x1 - full_bbox.x0) * ratio)),
            cx0 + 1, fw);
        const int32_t cy1 = std::clamp(
            static_cast<int32_t>(std::lround((bbox.y1 - full_bbox.y0) * ratio)),
            cy0 + 1, fh);
        crop_w = cx1 - cx0;
        crop_h = cy1 - cy0;
        stride = crop_w * 4;
        pixels = static_cast<uint8_t*>(
            std::malloc(static_cast<size_t>(stride) * static_cast<size_t>(crop_h)));
        if (!pixels) fz_throw(ctx, FZ_ERROR_SYSTEM, "Out of memory");
        const unsigned char* src = fz_pixmap_samples(ctx, pix);
        const ptrdiff_t src_stride = fz_pixmap_stride(ctx, pix);
        for (int32_t row = 0; row < crop_h; ++row) {
          std::memcpy(pixels + static_cast<size_t>(row) * stride,
                      src + static_cast<ptrdiff_t>(cy0 + row) * src_stride +
                          static_cast<ptrdiff_t>(cx0) * 4,
                      static_cast<size_t>(stride));
        }
        ok = true;
      }
      fz_always(ctx) {
        if (dev) fz_drop_device(ctx, dev);
        if (pix) fz_drop_pixmap(ctx, pix);
      }
      fz_catch(ctx) {
        if (pixels) {
          std::free(pixels);
          pixels = nullptr;
        }
        const char* msg = fz_caught_message(ctx);
        res.error_code = "render_failed";
        res.error_message = msg ? msg : "MuPDF draw failed";
        fz_ignore_error(ctx);
      }
      if (!ok) return res;
      res.ok = true;
      res.pixels = pixels;
      res.width = crop_w;
      res.height = crop_h;
      res.stride = stride;
      return res;
    }

    const int32_t stride = w * 4;
    const size_t total_bytes =
        static_cast<size_t>(stride) * static_cast<size_t>(h);
    uint8_t* pixels = static_cast<uint8_t*>(std::malloc(total_bytes));
    if (!pixels) {
      res.error_code = "out_of_memory";
      res.error_message = "Out of memory allocating RGBA render buffer";
      return res;
    }
    // Pre-fill opaque white background.
    std::memset(pixels, 0xFF, total_bytes);

    fz_try(ctx) {
      pix = fz_new_pixmap_with_bbox_and_data(ctx, fz_device_rgb(ctx), bbox,
                                             nullptr, 1, pixels);
      dev = fz_new_draw_device(ctx, fz_identity, pix);
      fz_run_display_list(ctx, dlist, dev, ctm, fz_rect_from_irect(bbox),
                          nullptr);
      fz_close_device(ctx, dev);
      ok = true;
    }
    fz_always(ctx) {
      if (dev) fz_drop_device(ctx, dev);
      if (pix) fz_drop_pixmap(ctx, pix);
    }
    fz_catch(ctx) {
      const char* msg = fz_caught_message(ctx);
      res.error_code = "render_failed";
      res.error_message = msg ? msg : "MuPDF draw failed";
      fz_ignore_error(ctx);
    }

    if (!ok) {
      std::free(pixels);
      return res;
    }
    res.ok = true;
    res.pixels = pixels;
    res.width = w;
    res.height = h;
    res.stride = stride;
    return res;
  }
};

BookSessionCache::BookSessionCache() : impl_(std::make_unique<Impl>()) {}
BookSessionCache::~BookSessionCache() = default;

bool BookSessionCache::has_session(const std::string& document_id) const {
  std::lock_guard<std::mutex> lock(impl_->mutex);
  for (const auto& s : impl_->sessions) {
    if (s->document_id == document_id) return true;
  }
  return false;
}

RgbaRenderResult BookSessionCache::render_cached_session_rgba(
    const std::string& document_id, int32_t page_index, double scale,
    int32_t clip_x, int32_t clip_y, int32_t clip_w, int32_t clip_h) {
  std::lock_guard<std::mutex> lock(impl_->mutex);
  BookSession* s = impl_->find_session_locked(document_id);
  if (!s) {
    return RgbaRenderResult{false, "session_evicted", "Session not cached"};
  }
  return impl_->render_session_rgba(s, page_index, scale, clip_x, clip_y,
                                    clip_w, clip_h);
}

RgbaRenderResult BookSessionCache::render_page_rgba(
    const std::filesystem::path& blob_path, const std::string& document_id,
    const std::string& sha256, const std::string& format,
    const std::string& password, int32_t page_index, double scale,
    int32_t clip_x, int32_t clip_y, int32_t clip_w, int32_t clip_h) {
  std::lock_guard<std::mutex> lock(impl_->mutex);
  std::string ec, em;
  BookSession* s = impl_->get_or_open_locked(blob_path, document_id, sha256,
                                             format, password, ec, em);
  if (!s) {
    return RgbaRenderResult{false, ec, em};
  }
  return impl_->render_session_rgba(s, page_index, scale, clip_x, clip_y,
                                    clip_w, clip_h);
}

UnlockSessionResult BookSessionCache::unlock_session(
    const std::filesystem::path& blob_path, const std::string& document_id,
    const std::string& sha256, const std::string& format,
    const std::string& password) {
  std::lock_guard<std::mutex> lock(impl_->mutex);
  // Evict any existing locked/stale session first.
  for (auto it = impl_->sessions.begin(); it != impl_->sessions.end(); ++it) {
    if ((*it)->document_id == document_id) {
      impl_->sessions.erase(it);
      break;
    }
  }
  std::string ec, em;
  BookSession* s = impl_->get_or_open_locked(blob_path, document_id, sha256,
                                             format, password, ec, em);
  if (!s) {
    return UnlockSessionResult{false, ec == "book_password_invalid", em};
  }
  return UnlockSessionResult{true, false, {}};
}

MuPdfEpubReflowPage BookSessionCache::render_epub_reflow_page(
    const std::filesystem::path& blob_path, const std::string& document_id,
    const std::string& sha256, int32_t page_index, double width, double height,
    double font_size) {
  std::lock_guard<std::mutex> lock(impl_->mutex);
  MuPdfEpubReflowPage out;
  std::string ec, em;
  BookSession* s = impl_->get_or_open_locked(blob_path, document_id, sha256,
                                             "epub", "", ec, em);
  if (!s) {
    out.error = em;
    return out;
  }

  const double w = std::clamp(width, 200.0, 2400.0);
  const double h = std::clamp(height, 200.0, 3200.0);
  const double fs = std::clamp(font_size, 6.0, 48.0);

  bool cache_hit = false;
  if (!impl_->ensure_epub_layout(s, w, h, fs, em, &cache_hit)) {
    out.error = em.empty() ? "Unable to layout EPUB" : em;
    return out;
  }
  if (cache_hit) {
    ++impl_->epub_layout_hits;
  }

  if (s->page_count <= 0) {
    out.error = "EPUB has zero pages";
    return out;
  }
  const int32_t clamped = std::clamp(page_index, 0, s->page_count - 1);
  out.ok = true;
  out.pageCount = s->page_count;
  out.pageIndex = clamped;
  out.width = w;
  out.height = h;
  out.text = extract_book_page_text_doc(s->ctx, s->doc, clamped,
                                        kMaxEpubTextBytes);
  return out;
}

RgbaRenderResult BookSessionCache::render_epub_reflow_rgba(
    const std::filesystem::path& blob_path, const std::string& document_id,
    const std::string& sha256, int32_t page_index, double width, double height,
    double font_size, double scale) {
  std::lock_guard<std::mutex> lock(impl_->mutex);
  std::string ec, em;
  BookSession* s = impl_->get_or_open_locked(blob_path, document_id, sha256,
                                             "epub", "", ec, em);
  if (!s) {
    return RgbaRenderResult{false, ec, em};
  }
  const double w = std::clamp(width, 200.0, 2400.0);
  const double h = std::clamp(height, 200.0, 3200.0);
  const double fs = std::clamp(font_size, 6.0, 48.0);
  bool cache_hit = false;
  if (!impl_->ensure_epub_layout(s, w, h, fs, em, &cache_hit)) {
    return RgbaRenderResult{false, "render_failed",
                            em.empty() ? "Unable to layout EPUB" : em};
  }
  if (cache_hit) {
    ++impl_->epub_layout_hits;
  }
  if (s->page_count <= 0) {
    return RgbaRenderResult{false, "page_not_found", "EPUB has zero pages"};
  }
  if (page_index < 0 || page_index >= s->page_count) {
    return RgbaRenderResult{false, "page_not_found",
                            "Reflowed EPUB page index out of range"};
  }
  return impl_->render_session_rgba(s, page_index, scale, 0, 0, 0, 0,
                                    /*enforce_fixed_layout=*/false);
}

MuPdfPageReaderBatch BookSessionCache::read_page_reader_data(
    const std::filesystem::path& blob_path, const std::string& document_id,
    const std::string& sha256, const std::string& format,
    const std::string& password, const std::vector<int>& page_indexes,
    int /*page_count*/) {
  std::lock_guard<std::mutex> lock(impl_->mutex);
  MuPdfPageReaderBatch out;
  std::string ec, em;
  BookSession* s = impl_->get_or_open_locked(blob_path, document_id, sha256,
                                             format, password, ec, em);
  if (!s) {
    out.status = (ec == "book_password_required" || ec == "book_password_invalid")
                     ? MuPdfReaderOpenStatus::kEncrypted
                     : MuPdfReaderOpenStatus::kOpenFailed;
    out.error = em;
    return out;
  }

  if (!impl_->ensure_epub_fixed_layout(s, em)) {
    out.status = MuPdfReaderOpenStatus::kOpenFailed;
    out.error = em;
    return out;
  }

  out.status = MuPdfReaderOpenStatus::kOk;
  std::unordered_map<int, MuPdfPageReaderData> fetched;
  std::vector<int> misses;
  for (int idx : page_indexes) {
    if (fetched.count(idx)) continue;
    bool hit = false;
    for (auto it = s->reader_pages.begin(); it != s->reader_pages.end(); ++it) {
      if (it->page_index == idx) {
        if (it != s->reader_pages.begin()) {
          s->reader_pages.splice(s->reader_pages.begin(), s->reader_pages, it);
        }
        fetched.emplace(idx, it->data);
        hit = true;
        break;
      }
    }
    if (!hit) misses.push_back(idx);
  }

  if (!misses.empty()) {
    const int eff_count = s->page_count;
    MuPdfPageReaderBatch fresh =
        read_book_reader_pages_doc(s->ctx, s->doc, misses, eff_count);
    for (auto& p : fresh.pages) {
      while (s->reader_pages.size() >= kMaxReaderPagesPerSession) {
        s->reader_pages.pop_back();
      }
      s->reader_pages.push_front(CachedReaderPage{p.index, p});
      fetched.emplace(p.index, std::move(p));
    }
    for (auto& f : fresh.failures) out.failures.push_back(std::move(f));
  }
  std::unordered_set<int> emitted;
  for (int idx : page_indexes) {
    if (!emitted.insert(idx).second) continue;
    auto it = fetched.find(idx);
    if (it != fetched.end()) {
      out.pages.push_back(std::move(it->second));
    }
  }
  return out;
}

MuPdfBookSearchResult BookSessionCache::search_pages(
    const std::filesystem::path& blob_path, const std::string& document_id,
    const std::string& sha256, const std::string& format,
    const std::string& password, const std::string& query,
    const std::vector<int>& candidate_pages, int /*page_count*/,
    const std::string& cancel_path) {
  std::lock_guard<std::mutex> lock(impl_->mutex);
  std::string ec, em;
  BookSession* s = impl_->get_or_open_locked(blob_path, document_id, sha256,
                                             format, password, ec, em);
  if (!s) {
    MuPdfBookSearchResult r;
    r.status = (ec == "book_password_required" || ec == "book_password_invalid")
                   ? MuPdfReaderOpenStatus::kEncrypted
                   : MuPdfReaderOpenStatus::kOpenFailed;
    r.error = em;
    return r;
  }
  if (!impl_->ensure_epub_fixed_layout(s, em)) {
    MuPdfBookSearchResult r;
    r.status = MuPdfReaderOpenStatus::kOpenFailed;
    r.error = em;
    return r;
  }

  const int eff_count = s->page_count;
  return search_book_text_doc(s->ctx, s->doc, query, candidate_pages, eff_count,
                              cancel_path);
}

std::vector<BookPageTextRangeEntry> BookSessionCache::extract_page_texts_range(
    const std::filesystem::path& blob_path, const std::string& document_id,
    const std::string& sha256, const std::string& format,
    const std::string& password, int start_page, int count,
    size_t max_bytes_per_page) {
  std::lock_guard<std::mutex> lock(impl_->mutex);
  std::vector<BookPageTextRangeEntry> out;
  std::string ec, em;
  BookSession* s = impl_->get_or_open_locked(blob_path, document_id, sha256,
                                             format, password, ec, em);
  if (!s) return out;

  if (!impl_->ensure_epub_fixed_layout(s, em)) return out;

  const int end = std::min(s->page_count, start_page + count);
  for (int i = std::max(0, start_page); i < end; ++i) {
    bool page_ok = false;
    bool page_truncated = false;
    std::string text = extract_book_page_text_doc(
        s->ctx, s->doc, i, max_bytes_per_page, &page_ok, &page_truncated);
    out.push_back({i, std::move(text), page_ok, page_truncated});
  }
  return out;
}

bool BookSessionCache::render_page_png_bytes(
    const std::filesystem::path& blob_path, const std::string& document_id,
    const std::string& sha256, const std::string& format,
    const std::string& password, int32_t page_index, double dpi,
    std::string& png_out, std::string& error_out) {
  std::lock_guard<std::mutex> lock(impl_->mutex);
  std::string ec, em;
  BookSession* s = impl_->get_or_open_locked(blob_path, document_id, sha256,
                                             format, password, ec, em);
  if (!s) {
    error_out = em;
    return false;
  }
  if (!impl_->ensure_epub_fixed_layout(s, em)) {
    error_out = em;
    return false;
  }

  if (page_index < 0 || page_index >= s->page_count) {
    error_out = "Page index out of range";
    return false;
  }
  double scale = std::clamp(dpi / 72.0, kMinRenderScale, 4.0);
  fz_display_list* dlist = nullptr;
  fz_rect bounds = fz_empty_rect;
  bool has_scalable = false;
  if (!impl_->get_or_build_display_list(s, page_index, dlist, bounds,
                                        has_scalable, error_out)) {
    return false;
  }
  (void)has_scalable;
  const double bw = std::max(1.0, static_cast<double>(bounds.x1 - bounds.x0));
  const double bh = std::max(1.0, static_cast<double>(bounds.y1 - bounds.y0));
  const double max_dim_scale =
      static_cast<double>(kMaxTileDimension) / std::max(bw, bh);
  const double max_px_scale =
      std::sqrt(static_cast<double>(kMaxTilePixels) / (bw * bh));
  scale = std::min({scale, max_dim_scale, max_px_scale});
  if (!std::isfinite(scale) || scale <= 0.0) {
    error_out = "Invalid PNG render scale";
    return false;
  }

  fz_context* ctx = s->ctx;
  fz_pixmap* pix = nullptr;
  fz_buffer* buf = nullptr;
  fz_output* out = nullptr;
  fz_device* dev = nullptr;
  bool ok = false;
  fz_var(pix);
  fz_var(buf);
  fz_var(out);
  fz_var(dev);
  fz_var(ok);

  fz_try(ctx) {
    const fz_matrix ctm =
        fz_concat(fz_translate(-bounds.x0, -bounds.y0),
                  fz_scale(static_cast<float>(scale), static_cast<float>(scale)));
    const fz_irect bbox = fz_round_rect(fz_transform_rect(bounds, ctm));
    pix = fz_new_pixmap_with_bbox(ctx, fz_device_rgb(ctx), bbox, nullptr, 0);
    fz_clear_pixmap_with_value(ctx, pix, 0xFF);
    dev = fz_new_draw_device(ctx, fz_identity, pix);
    fz_run_display_list(ctx, dlist, dev, ctm, fz_rect_from_irect(bbox),
                        nullptr);
    fz_close_device(ctx, dev);
    fz_drop_device(ctx, dev);
    dev = nullptr;

    buf = fz_new_buffer(ctx, 16384);
    out = fz_new_output_with_buffer(ctx, buf);
    fz_write_pixmap_as_png(ctx, out, pix);
    fz_close_output(ctx, out);
    unsigned char* data = nullptr;
    const size_t len = fz_buffer_storage(ctx, buf, &data);
    png_out.assign(reinterpret_cast<const char*>(data), len);
    ok = true;
  }
  fz_always(ctx) {
    if (dev) fz_drop_device(ctx, dev);
    if (out) fz_drop_output(ctx, out);
    if (buf) fz_drop_buffer(ctx, buf);
    if (pix) fz_drop_pixmap(ctx, pix);
  }
  fz_catch(ctx) {
    const char* msg = fz_caught_message(ctx);
    error_out = msg ? msg : "PNG render failed";
    fz_ignore_error(ctx);
  }
  return ok;
}

bool BookSessionCache::bake_epub_to_pdf_file(
    const std::filesystem::path& blob_path,
    const std::filesystem::path& temp_pdf_path, double width, double height,
    double font_size, int& page_count_out, std::string& error_out) {
  const double w = std::clamp(width, 200.0, 2400.0);
  const double h = std::clamp(height, 200.0, 3200.0);
  const double fs = std::clamp(font_size, 6.0, 48.0);

  fz_context* ctx = fz_new_context(nullptr, meowo_mupdf_locks(), kSessionStoreBytes);
  if (!ctx) {
    error_out = "Out of memory creating MuPDF context";
    return false;
  }
  fz_document* src = nullptr;
  pdf_document* dst = nullptr;
  bool ok = false;
  fz_var(src);
  fz_var(dst);
  fz_var(ok);

  const std::string blob_path_str = blob_path.string();
  const std::string temp_pdf_str = temp_pdf_path.string();
  fz_try(ctx) {
    fz_register_document_handlers(ctx);
    install_meowo_system_fonts(ctx);
    fz_stream* stm = fz_open_file(ctx, blob_path_str.c_str());
    if (!stm) fz_throw(ctx, FZ_ERROR_SYSTEM, "Unable to open EPUB blob");
    fz_try(ctx) { src = fz_open_document_with_stream(ctx, "book.epub", stm); }
    fz_always(ctx) { fz_drop_stream(ctx, stm); }
    fz_catch(ctx) { fz_rethrow(ctx); }

    fz_layout_document(ctx, src, static_cast<float>(w), static_cast<float>(h),
                       static_cast<float>(fs));
    const int n = fz_count_pages(ctx, src);
    if (n <= 0) fz_throw(ctx, FZ_ERROR_ARGUMENT, "EPUB has zero pages");

    dst = pdf_create_document(ctx);
    int i = 0;
    fz_var(i);
    for (i = 0; i < n; ++i) {
      fz_page* page = nullptr;
      pdf_obj* resources = nullptr;
      fz_buffer* content = nullptr;
      fz_device* dev = nullptr;
      pdf_obj* page_obj = nullptr;
      pdf_obj* page_ref = nullptr;
      fz_var(page);
      fz_var(resources);
      fz_var(content);
      fz_var(dev);
      fz_var(page_obj);
      fz_var(page_ref);

      fz_try(ctx) {
        page = fz_load_page(ctx, src, i);
        const fz_rect bounds = fz_bound_page(ctx, page);
        const float pw = std::max(1.0f, bounds.x1 - bounds.x0);
        const float ph = std::max(1.0f, bounds.y1 - bounds.y0);
        // Flip top-left display coordinates to bottom-left PDF coordinates.
        const fz_matrix flip = fz_concat(fz_scale(1.0f, -1.0f),
                                         fz_translate(0.0f, ph));
        resources = pdf_new_dict(ctx, dst, 4);
        content = fz_new_buffer(ctx, 4096);
        dev = pdf_new_pdf_device(ctx, dst, flip, resources, content);
        fz_run_page(ctx, page, dev, fz_identity, nullptr);
        fz_close_device(ctx, dev);
        fz_drop_device(ctx, dev);
        dev = nullptr;

        page_obj = pdf_new_dict(ctx, dst, 6);
        pdf_dict_put(ctx, page_obj, PDF_NAME(Type), PDF_NAME(Page));
        pdf_dict_put_rect(ctx, page_obj, PDF_NAME(MediaBox),
                          fz_make_rect(0, 0, pw, ph));
        pdf_dict_put(ctx, page_obj, PDF_NAME(Resources), resources);
        pdf_dict_put_drop(ctx, page_obj, PDF_NAME(Contents),
                          pdf_add_stream(ctx, dst, content, nullptr, 1));
        page_ref = pdf_add_object(ctx, dst, page_obj);
        pdf_insert_page(ctx, dst, -1, page_ref);
      }
      fz_always(ctx) {
        if (dev) fz_drop_device(ctx, dev);
        if (content) fz_drop_buffer(ctx, content);
        if (resources) pdf_drop_obj(ctx, resources);
        if (page_ref) pdf_drop_obj(ctx, page_ref);
        if (page_obj) pdf_drop_obj(ctx, page_obj);
        if (page) fz_drop_page(ctx, page);
      }
      fz_catch(ctx) { fz_rethrow(ctx); }
    }

    pdf_write_options opts = pdf_default_write_options;
    opts.do_compress = 1;
    opts.do_garbage = 2;
    pdf_save_document(ctx, dst, temp_pdf_str.c_str(), &opts);
    page_count_out = n;
    ok = true;
  }
  fz_always(ctx) {
    if (dst) pdf_drop_document(ctx, dst);
    if (src) fz_drop_document(ctx, src);
  }
  fz_catch(ctx) {
    const char* msg = fz_caught_message(ctx);
    error_out = msg ? msg : "Unable to bake EPUB to PDF";
    fz_ignore_error(ctx);
  }

  fz_drop_context(ctx);
  return ok;
}

void BookSessionCache::evict(const std::string& document_id) {
  std::lock_guard<std::mutex> lock(impl_->mutex);
  for (auto it = impl_->sessions.begin(); it != impl_->sessions.end(); ++it) {
    if ((*it)->document_id == document_id) {
      impl_->sessions.erase(it);
      return;
    }
  }
}

void BookSessionCache::clear() {
  std::lock_guard<std::mutex> lock(impl_->mutex);
  impl_->sessions.clear();
}

size_t BookSessionCache::active_session_count() const {
  std::lock_guard<std::mutex> lock(impl_->mutex);
  return impl_->sessions.size();
}

uint64_t BookSessionCache::epub_layout_hits() const {
  std::lock_guard<std::mutex> lock(impl_->mutex);
  return impl_->epub_layout_hits;
}

uint64_t BookSessionCache::display_list_hits() const {
  std::lock_guard<std::mutex> lock(impl_->mutex);
  return impl_->display_list_hits;
}

#else

struct BookSessionCache::Impl {};
BookSessionCache::BookSessionCache() : impl_(std::make_unique<Impl>()) {}
BookSessionCache::~BookSessionCache() = default;
bool BookSessionCache::has_session(const std::string&) const { return false; }
RgbaRenderResult BookSessionCache::render_cached_session_rgba(
    const std::string&, int32_t, double, int32_t, int32_t, int32_t, int32_t) {
  return RgbaRenderResult{false, "mupdf_disabled", "MuPDF not compiled"};
}
RgbaRenderResult BookSessionCache::render_page_rgba(
    const std::filesystem::path&, const std::string&, const std::string&,
    const std::string&, const std::string&, int32_t, double, int32_t, int32_t,
    int32_t, int32_t) {
  return RgbaRenderResult{false, "mupdf_disabled", "MuPDF not compiled"};
}
UnlockSessionResult BookSessionCache::unlock_session(
    const std::filesystem::path&, const std::string&, const std::string&,
    const std::string&, const std::string&) {
  return UnlockSessionResult{false, false, "MuPDF not compiled"};
}
MuPdfEpubReflowPage BookSessionCache::render_epub_reflow_page(
    const std::filesystem::path&, const std::string&, const std::string&,
    int32_t, double, double, double) {
  return MuPdfEpubReflowPage{false, "MuPDF not compiled"};
}
RgbaRenderResult BookSessionCache::render_epub_reflow_rgba(
    const std::filesystem::path&, const std::string&, const std::string&,
    int32_t, double, double, double, double) {
  return RgbaRenderResult{false, "mupdf_disabled", "MuPDF not compiled"};
}
MuPdfPageReaderBatch BookSessionCache::read_page_reader_data(
    const std::filesystem::path&, const std::string&, const std::string&,
    const std::string&, const std::string&, const std::vector<int>&, int) {
  return MuPdfPageReaderBatch{};
}
MuPdfBookSearchResult BookSessionCache::search_pages(
    const std::filesystem::path&, const std::string&, const std::string&,
    const std::string&, const std::string&, const std::string&,
    const std::vector<int>&, int, const std::string&) {
  return MuPdfBookSearchResult{};
}
std::vector<BookPageTextRangeEntry> BookSessionCache::extract_page_texts_range(const std::filesystem::path&,
                                           const std::string&,
                                           const std::string&,
                                           const std::string&,
                                           const std::string&, int, int,
                                           size_t) {
  return {};
}
bool BookSessionCache::render_page_png_bytes(
    const std::filesystem::path&, const std::string&, const std::string&,
    const std::string&, const std::string&, int32_t, double, std::string&,
    std::string& err) {
  err = "MuPDF not compiled";
  return false;
}
bool BookSessionCache::bake_epub_to_pdf_file(
    const std::filesystem::path&, const std::filesystem::path&, double, double,
    double, int&, std::string& err) {
  err = "MuPDF not compiled";
  return false;
}
void BookSessionCache::evict(const std::string&) {}
void BookSessionCache::clear() {}
size_t BookSessionCache::active_session_count() const { return 0; }
uint64_t BookSessionCache::epub_layout_hits() const { return 0; }
uint64_t BookSessionCache::display_list_hits() const { return 0; }

#endif

}  // namespace meowo
