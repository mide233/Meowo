#include "book_session_cache.h"

#include "common/error.h"
#include "common/sqlite.h"
#include "common/util.h"
#include "document_store.h"
#include "mupdf_blob_stream.h"

#include <sqlite3.h>

#include <algorithm>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <limits>
#include <list>
#include <unordered_map>
#include <vector>

#ifdef MEOWO_HAS_MUPDF
#include <mupdf/fitz.h>
#endif

namespace meowo {

#ifdef MEOWO_HAS_MUPDF

namespace {

constexpr size_t kMaxCachedSessions = 2;
constexpr size_t kMaxDisplayListsPerSession = 8;
constexpr size_t kTransientBlobBufBytes = 16384;
constexpr int32_t kMaxTileDimension = 4096;
constexpr int64_t kMaxTilePixels = 16ll * 1024ll * 1024ll;  // 64 MiB RGBA cap
constexpr double kMinRenderScale = 0.05;
constexpr double kMaxRenderScale = 12.0;
constexpr size_t kMaxEpubSvgBytes = 24ull * 1024ull * 1024ull;
constexpr size_t kMaxEpubTextBytes = 256ull * 1024ull;
constexpr int kMaxSvgUnresolvedUseRefs = 800;
constexpr double kEpubFixedWidth = 595.276;
constexpr double kEpubFixedHeight = 841.89;
constexpr double kEpubFixedFontSize = 12.0;

std::string make_sqlite_immutable_uri(const std::filesystem::path& path) {
  std::string raw = path.string();
  std::string encoded = "file:";
  encoded.reserve(raw.size() + 32);
  for (unsigned char ch : raw) {
    if (ch == '\\') {
      encoded.push_back('/');
    } else if (ch == '?') {
      encoded += "%3F";
    } else if (ch == '#') {
      encoded += "%23";
    } else if (ch == '%') {
      encoded += "%25";
    } else {
      encoded.push_back(static_cast<char>(ch));
    }
  }
  encoded += "?immutable=1";
  return encoded;
}

// Reopenable SQLite BLOB stream for MuPDF.
//
// Between render calls, `db` and `blob` are both NULL (zero SQLite read locks,
// zero open file descriptors). Whenever MuPDF invokes `next`, if `blob` is not
// open yet, it lazily opens a read-only SQLite connection + sqlite3_blob_open.
// At the end of every render call, `TransientBlobGuard` closes both `blob` and
// `db` immediately while MuPDF's parsed document/xref/display-lists stay hot.
struct ReopenableBlobState {
  char* db_path = nullptr;
  char* immutable_uri = nullptr;
  int use_immutable = 0;
  sqlite3_int64 rowid = 0;
  int64_t size = 0;
  int64_t pos = 0;
  sqlite3* db = nullptr;
  sqlite3_blob* blob = nullptr;
  unsigned char buffer[kTransientBlobBufBytes];
};

void close_reopenable_handles(ReopenableBlobState* state) noexcept {
  if (!state) return;
  if (state->blob) {
    sqlite3_blob_close(state->blob);
    state->blob = nullptr;
  }
  if (state->db) {
    sqlite3_close(state->db);
    state->db = nullptr;
  }
}

void ensure_reopenable_blob_open(fz_context* ctx, ReopenableBlobState* state) {
  if (state->blob) return;
  sqlite3* db = nullptr;
  int rc = SQLITE_ERROR;
  if (state->use_immutable && state->immutable_uri) {
    rc = sqlite3_open_v2(state->immutable_uri, &db,
                         SQLITE_OPEN_READONLY | SQLITE_OPEN_URI, nullptr);
  } else if (state->db_path) {
    rc = sqlite3_open_v2(state->db_path, &db, SQLITE_OPEN_READONLY, nullptr);
  }
  if (rc != SQLITE_OK || !db) {
    if (db) sqlite3_close(db);
    fz_throw(ctx, FZ_ERROR_SYSTEM, "unable to reopen book sqlite db: %d", rc);
  }
  sqlite3_busy_timeout(db, 3000);
  sqlite3_blob* blob = nullptr;
  rc = sqlite3_blob_open(db, "main", "assets", "bytes", state->rowid, 0, &blob);
  if (rc != SQLITE_OK || !blob) {
    if (blob) sqlite3_blob_close(blob);
    sqlite3_close(db);
    fz_throw(ctx, FZ_ERROR_SYSTEM, "unable to reopen book source blob: %d", rc);
  }
  const int actual_size = sqlite3_blob_bytes(blob);
  if (actual_size != state->size) {
    sqlite3_blob_close(blob);
    sqlite3_close(db);
    fz_throw(ctx, FZ_ERROR_SYSTEM, "book source blob size changed");
  }
  state->db = db;
  state->blob = blob;
}

int next_reopenable_blob(fz_context* ctx, fz_stream* stm, size_t /*max*/) {
  auto* state = static_cast<ReopenableBlobState*>(stm->state);
  if (!state) return EOF;
  if (state->pos >= state->size) {
    stm->rp = state->buffer;
    stm->wp = state->buffer;
    return EOF;
  }
  ensure_reopenable_blob_open(ctx, state);
  const int64_t remaining = state->size - state->pos;
  const int to_read = static_cast<int>(
      std::min<int64_t>(remaining, static_cast<int64_t>(sizeof(state->buffer))));
  if (to_read <= 0) {
    stm->rp = state->buffer;
    stm->wp = state->buffer;
    return EOF;
  }
  const int rc = sqlite3_blob_read(state->blob, state->buffer, to_read,
                                   static_cast<int>(state->pos));
  if (rc != SQLITE_OK) {
    close_reopenable_handles(state);
    fz_throw(ctx, FZ_ERROR_SYSTEM, "sqlite3_blob_read failed: %d", rc);
  }
  state->pos += to_read;
  stm->rp = state->buffer;
  stm->wp = state->buffer + to_read;
  stm->pos = state->pos;
  return *stm->rp++;
}

void seek_reopenable_blob(fz_context* ctx, fz_stream* stm, int64_t offset,
                          int whence) {
  auto* state = static_cast<ReopenableBlobState*>(stm->state);
  if (!state) fz_throw(ctx, FZ_ERROR_SYSTEM, "invalid blob stream state");
  int64_t target = 0;
  if (whence == SEEK_SET) {
    target = offset;
  } else if (whence == SEEK_CUR) {
    const int64_t logical = stm->pos - static_cast<int64_t>(stm->wp - stm->rp);
    target = logical + offset;
  } else if (whence == SEEK_END) {
    target = state->size + offset;
  } else {
    fz_throw(ctx, FZ_ERROR_ARGUMENT, "invalid seek whence");
  }
  if (target < 0) target = 0;
  if (target > state->size) target = state->size;
  state->pos = target;
  stm->pos = target;
  stm->rp = state->buffer;
  stm->wp = state->buffer;
}

void drop_reopenable_blob(fz_context* ctx, void* raw_state) {
  auto* state = static_cast<ReopenableBlobState*>(raw_state);
  if (!state) return;
  close_reopenable_handles(state);
  std::free(state->db_path);
  std::free(state->immutable_uri);
  fz_free(ctx, state);
}

struct TransientBlobGuard {
  ReopenableBlobState* state = nullptr;
  explicit TransientBlobGuard(ReopenableBlobState* s) : state(s) {}
  ~TransientBlobGuard() { close_reopenable_handles(state); }
};

// Minimal SVG font <use> inliner (shared logic for cached EPUB reflow SVG).
bool inline_svg_font_uses(const std::string& svg, std::string& out,
                          std::string& error) {
  std::unordered_map<std::string, std::string> glyphs;
  size_t pos = 0;
  while ((pos = svg.find("<path id=\"font_", pos)) != std::string::npos) {
    const size_t id_start = pos + 10;
    const size_t id_end = svg.find('"', id_start);
    const size_t tag_end = svg.find("/>", pos);
    if (id_end == std::string::npos || tag_end == std::string::npos ||
        id_end > tag_end) {
      error = "SVG 字体路径格式无效";
      return false;
    }
    const size_t d_key = svg.find(" d=\"", id_end);
    if (d_key == std::string::npos || d_key > tag_end) {
      pos = tag_end + 2;
      continue;
    }
    const size_t d_start = d_key + 4;
    const size_t d_end = svg.find('"', d_start);
    if (d_end == std::string::npos || d_end > tag_end) {
      error = "SVG 字体路径数据无效";
      return false;
    }
    glyphs.emplace(svg.substr(id_start, id_end - id_start),
                   svg.substr(d_start, d_end - d_start));
    pos = tag_end + 2;
  }

  out.clear();
  out.reserve(svg.size());
  size_t cursor = 0;
  int remaining_uses = 0;
  while (cursor < svg.size()) {
    const size_t use_pos = svg.find("<use ", cursor);
    const size_t defs_pos = svg.find("<defs>", cursor);
    if (defs_pos != std::string::npos &&
        (use_pos == std::string::npos || defs_pos < use_pos)) {
      const size_t defs_end = svg.find("</defs>", defs_pos);
      if (defs_end != std::string::npos) {
        const std::string_view block(svg.data() + defs_pos,
                                     defs_end + 7 - defs_pos);
        if (block.find("id=\"font_") != std::string_view::npos &&
            block.find("<clipPath") == std::string_view::npos &&
            block.find("<mask") == std::string_view::npos &&
            block.find("<image") == std::string_view::npos &&
            block.find("<pattern") == std::string_view::npos) {
          out.append(svg, cursor, defs_pos - cursor);
          cursor = defs_end + 7;
          continue;
        }
      }
      out.append(svg, cursor, defs_pos + 6 - cursor);
      cursor = defs_pos + 6;
      continue;
    }
    if (use_pos == std::string::npos) {
      out.append(svg, cursor, svg.size() - cursor);
      break;
    }
    const size_t tag_end = svg.find("/>", use_pos);
    if (tag_end == std::string::npos) {
      out.append(svg, cursor, svg.size() - cursor);
      break;
    }
    out.append(svg, cursor, use_pos - cursor);
    const std::string_view tag(svg.data() + use_pos, tag_end + 2 - use_pos);
    const size_t href_pos = tag.find("xlink:href=\"#font_");
    if (href_pos == std::string_view::npos) {
      out.append(tag);
      ++remaining_uses;
      cursor = tag_end + 2;
      continue;
    }
    const size_t id_start = href_pos + 13;
    const size_t id_end = tag.find('"', id_start);
    if (id_end == std::string_view::npos) {
      out.append(tag);
      ++remaining_uses;
      cursor = tag_end + 2;
      continue;
    }
    const auto found = glyphs.find(std::string(tag.substr(id_start, id_end - id_start)));
    if (found == glyphs.end()) {
      out.append(tag);
      ++remaining_uses;
      cursor = tag_end + 2;
      continue;
    }
    out.append("<path ");
    out.append(tag.substr(5, href_pos - 5));
    out.append("d=\"");
    out.append(found->second);
    out.append("\"");
    out.append(tag.substr(id_end + 1));
    if (out.size() > kMaxEpubSvgBytes) {
      error = "SVG 输出超出单页限制";
      return false;
    }
    cursor = tag_end + 2;
  }
  if (remaining_uses > kMaxSvgUnresolvedUseRefs) {
    error = "SVG 引用数量超出安全限制";
    return false;
  }
  return true;
}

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
  }
  return found;
}

struct BookSession {
  std::string document_id;
  std::string asset_id;
  std::string format;  // "pdf" or "epub"
  std::filesystem::path doc_path;
  sqlite3_int64 rowid = 0;
  int64_t blob_size = 0;
  bool use_immutable = false;

  fz_context* ctx = nullptr;
  fz_document* doc = nullptr;
  // Non-owning pointer into fz_stream's state; valid while `doc` holds the
  // stream alive. Cleared before `fz_drop_document`.
  ReopenableBlobState* blob_state = nullptr;
  int32_t page_count = 0;

  // For EPUB reflow sessions:
  bool epub_laid_out = false;
  double epub_width = 0.0;
  double epub_height = 0.0;
  double epub_font_size = 0.0;

  // MRU-front display-list LRU for PDF/fixed-page rendering.
  std::list<CachedDisplayList> display_lists;

  ~BookSession() {
    if (ctx) {
      for (auto& entry : display_lists) {
        if (entry.list) {
          fz_drop_display_list(ctx, entry.list);
          entry.list = nullptr;
        }
      }
      display_lists.clear();
      if (blob_state) {
        close_reopenable_handles(blob_state);
        blob_state = nullptr;
      }
      if (doc) {
        fz_drop_document(ctx, doc);
        doc = nullptr;
      }
      fz_drop_context(ctx);
      ctx = nullptr;
    }
  }
};

std::unique_ptr<BookSession> open_book_session(
    const std::filesystem::path& doc_path,
    const std::string& document_id,
    const std::string& asset_id,
    const std::string& format,
    std::string& error_code,
    std::string& error_message) {
  sqlite3_int64 rowid = 0;
  int64_t blob_size = 0;
  bool use_immutable = false;
  try {
    const bool has_sidecars =
        path_entry_exists(std::filesystem::path(doc_path.string() + "-wal")) ||
        path_entry_exists(std::filesystem::path(doc_path.string() + "-shm"));
    Database db = open_document_db(doc_path, true);
    if (!resolve_sqlite_blob_asset(db.get(), asset_id, kMaxAssetBytes, rowid,
                                   blob_size)) {
      error_code = "source_unavailable";
      error_message = "Book source asset cannot be streamed";
      return nullptr;
    }
    // Check if normal readonly open works (vs immutable fallback).
    sqlite3* probe = nullptr;
    if (sqlite3_open_v2(doc_path.string().c_str(), &probe,
                        SQLITE_OPEN_READONLY, nullptr) == SQLITE_OK &&
        probe) {
      sqlite3_close(probe);
      use_immutable = false;
    } else {
      if (probe) sqlite3_close(probe);
      use_immutable = !has_sidecars;
    }
  } catch (const CoreError& e) {
    error_code = e.code();
    error_message = e.message();
    return nullptr;
  } catch (const std::exception& e) {
    error_code = "source_open_failed";
    error_message = e.what();
    return nullptr;
  }

  auto session = std::make_unique<BookSession>();
  session->document_id = document_id;
  session->asset_id = asset_id;
  session->format = format;
  session->doc_path = doc_path;
  session->rowid = rowid;
  session->blob_size = blob_size;
  session->use_immutable = use_immutable;

  // Bounded 32 MiB MuPDF store per session so peak RSS stays compact on mobile.
  session->ctx = fz_new_context(nullptr, nullptr, 32ull * 1024ull * 1024ull);
  if (!session->ctx) {
    error_code = "source_open_failed";
    error_message = "Unable to allocate MuPDF context";
    return nullptr;
  }

  const std::string path_str = doc_path.string();
  const std::string uri_str =
      use_immutable ? make_sqlite_immutable_uri(doc_path) : std::string();
  const char* magic = (format == "epub") ? "source.epub" : "source.pdf";

  ReopenableBlobState* state = nullptr;
  fz_stream* stm = nullptr;
  bool ok = false;
  std::string caught;
  fz_var(state);
  fz_var(stm);
  fz_var(ok);

  fz_try(session->ctx) {
    fz_register_document_handlers(session->ctx);
    state = fz_malloc_struct(session->ctx, ReopenableBlobState);
    state->db_path = static_cast<char*>(std::malloc(path_str.size() + 1));
    if (!state->db_path) fz_throw(session->ctx, FZ_ERROR_SYSTEM, "OOM");
    std::memcpy(state->db_path, path_str.c_str(), path_str.size() + 1);
    if (use_immutable) {
      state->immutable_uri =
          static_cast<char*>(std::malloc(uri_str.size() + 1));
      if (!state->immutable_uri) fz_throw(session->ctx, FZ_ERROR_SYSTEM, "OOM");
      std::memcpy(state->immutable_uri, uri_str.c_str(), uri_str.size() + 1);
    }
    state->use_immutable = use_immutable ? 1 : 0;
    state->rowid = rowid;
    state->size = blob_size;
    state->pos = 0;

    stm = fz_new_stream(session->ctx, state, next_reopenable_blob,
                        drop_reopenable_blob);
    stm->seek = seek_reopenable_blob;
    // Ownership of `state` now belongs to `stm`.
    session->blob_state = state;

    fz_try(session->ctx) {
      session->doc = fz_open_document_with_stream(session->ctx, magic, stm);
    }
    fz_always(session->ctx) {
      fz_drop_stream(session->ctx, stm);
      stm = nullptr;
    }
    fz_catch(session->ctx) {
      session->blob_state = nullptr;
      fz_rethrow(session->ctx);
    }
    if (!session->doc) {
      fz_throw(session->ctx, FZ_ERROR_ARGUMENT, "MuPDF unable to open book");
    }
    if (fz_needs_password(session->ctx, session->doc)) {
      fz_throw(session->ctx, FZ_ERROR_ARGUMENT, "Encrypted book requires password");
    }
    if (format == "pdf") {
      session->page_count = fz_count_pages(session->ctx, session->doc);
      if (session->page_count <= 0) {
        fz_throw(session->ctx, FZ_ERROR_ARGUMENT, "Book has no pages");
      }
    }
    ok = true;
  }
  fz_catch(session->ctx) {
    const char* msg = fz_caught_message(session->ctx);
    caught = msg ? msg : "Unable to open book";
    ok = false;
  }

  // Always close transient SQLite handles before leaving open_book_session!
  if (session->blob_state) close_reopenable_handles(session->blob_state);

  if (!ok) {
    error_code = "source_open_failed";
    error_message = caught.empty() ? "Unable to open book" : caught;
    return nullptr;
  }
  return session;
}

CachedDisplayList* get_or_build_display_list(BookSession& session,
                                             int32_t page_index,
                                             uint64_t& hit_counter,
                                             std::string& error_out) {
  for (auto it = session.display_lists.begin();
       it != session.display_lists.end(); ++it) {
    if (it->page_index == page_index) {
      ++hit_counter;
      if (it != session.display_lists.begin()) {
        session.display_lists.splice(session.display_lists.begin(),
                                     session.display_lists, it);
      }
      return &session.display_lists.front();
    }
  }

  fz_page* page = nullptr;
  fz_display_list* list = nullptr;
  fz_device* dev = nullptr;
  fz_rect bounds = fz_empty_rect;
  bool ok = false;
  fz_var(page);
  fz_var(list);
  fz_var(dev);
  fz_var(bounds);
  fz_var(ok);

  fz_try(session.ctx) {
    page = fz_load_page(session.ctx, session.doc, page_index);
    if (!page) fz_throw(session.ctx, FZ_ERROR_ARGUMENT, "Unable to load page");
    bounds = fz_bound_page(session.ctx, page);
    const float w = bounds.x1 - bounds.x0;
    const float h = bounds.y1 - bounds.y0;
    if (!std::isfinite(w) || !std::isfinite(h) || !(w > 0.0f) || !(h > 0.0f)) {
      fz_throw(session.ctx, FZ_ERROR_ARGUMENT, "Invalid page dimensions");
    }
    list = fz_new_display_list(session.ctx, bounds);
    dev = fz_new_list_device(session.ctx, list);
    fz_run_page(session.ctx, page, dev, fz_identity, nullptr);
    fz_close_device(session.ctx, dev);
    ok = true;
  }
  fz_always(session.ctx) {
    if (dev) fz_drop_device(session.ctx, dev);
    if (page) fz_drop_page(session.ctx, page);
    if (!ok && list) {
      fz_drop_display_list(session.ctx, list);
      list = nullptr;
    }
  }
  fz_catch(session.ctx) {
    const char* msg = fz_caught_message(session.ctx);
    error_out = msg ? msg : "Unable to build page display list";
    ok = false;
  }
  if (!ok || !list) return nullptr;

  const bool scalable = display_list_has_scalable_image(session.ctx, list);
  while (session.display_lists.size() >= kMaxDisplayListsPerSession) {
    auto& back = session.display_lists.back();
    if (back.list) fz_drop_display_list(session.ctx, back.list);
    session.display_lists.pop_back();
  }
  session.display_lists.push_front(
      CachedDisplayList{page_index, list, bounds, scalable});
  return &session.display_lists.front();
}

bool ensure_epub_layout(BookSession& session, double width, double height,
                        double font_size, uint64_t* hit_counter,
                        std::string& error_out) {
  const bool layout_matches =
      session.epub_laid_out &&
      std::abs(session.epub_width - width) < 0.5 &&
      std::abs(session.epub_height - height) < 0.5 &&
      std::abs(session.epub_font_size - font_size) < 0.05;
  if (layout_matches) {
    if (hit_counter) ++(*hit_counter);
    return true;
  }

  // Re-layout invalidates any cached display lists from a different geometry.
  for (auto& entry : session.display_lists) {
    if (entry.list) fz_drop_display_list(session.ctx, entry.list);
  }
  session.display_lists.clear();

  bool ok = false;
  std::string caught;
  fz_var(ok);
  fz_try(session.ctx) {
    if (fz_is_document_reflowable(session.ctx, session.doc)) {
      fz_layout_document(session.ctx, session.doc,
                         static_cast<float>(width),
                         static_cast<float>(height),
                         static_cast<float>(font_size));
    }
    const int count = fz_count_pages(session.ctx, session.doc);
    if (count <= 0) {
      fz_throw(session.ctx, FZ_ERROR_ARGUMENT, "EPUB has no renderable pages");
    }
    session.page_count = count;
    session.epub_laid_out = true;
    session.epub_width = width;
    session.epub_height = height;
    session.epub_font_size = font_size;
    ok = true;
  }
  fz_catch(session.ctx) {
    const char* msg = fz_caught_message(session.ctx);
    caught = msg ? msg : "Unable to layout EPUB";
    ok = false;
  }
  if (!ok) {
    error_out = caught;
    return false;
  }
  return true;
}

}  // namespace

struct BookSessionCache::Impl {
  // MRU at front, LRU at back.
  std::list<std::unique_ptr<BookSession>> sessions;
  uint64_t epub_hits = 0;
  uint64_t dlist_hits = 0;

  BookSession* acquire(const std::filesystem::path& doc_path,
                       const std::string& document_id,
                       const std::string& asset_id,
                       const std::string& format,
                       std::string& error_code,
                       std::string& error_message) {
    for (auto it = sessions.begin(); it != sessions.end(); ++it) {
      BookSession* s = it->get();
      if (s->document_id == document_id && s->asset_id == asset_id &&
          s->format == format && s->doc_path == doc_path) {
        if (it != sessions.begin()) {
          sessions.splice(sessions.begin(), sessions, it);
        }
        return s;
      }
    }
    auto fresh = open_book_session(doc_path, document_id, asset_id, format,
                                   error_code, error_message);
    if (!fresh) return nullptr;
    while (sessions.size() >= kMaxCachedSessions) {
      sessions.pop_back();
    }
    sessions.push_front(std::move(fresh));
    return sessions.front().get();
  }

  void evict(const std::string& document_id) {
    sessions.remove_if([&](const std::unique_ptr<BookSession>& s) {
      return s && s->document_id == document_id;
    });
  }

  void clear() { sessions.clear(); }
};

BookSessionCache::BookSessionCache() : impl_(std::make_unique<Impl>()) {}
BookSessionCache::~BookSessionCache() = default;

RgbaRenderResult BookSessionCache::render_page_rgba(
    const std::filesystem::path& doc_path,
    const std::string& document_id,
    const std::string& asset_id,
    const std::string& format,
    int32_t page_index,
    double scale,
    int32_t clip_x,
    int32_t clip_y,
    int32_t clip_w,
    int32_t clip_h) {
  RgbaRenderResult out;
  if (!std::isfinite(scale) || scale < kMinRenderScale ||
      scale > kMaxRenderScale) {
    out.error_code = "bad_request";
    out.error_message = "Render scale is out of range";
    return out;
  }
  if (page_index < 0) {
    out.error_code = "bad_request";
    out.error_message = "pageIndex must be non-negative";
    return out;
  }

  BookSession* session =
      impl_->acquire(doc_path, document_id, asset_id, format, out.error_code,
                     out.error_message);
  if (!session) return out;

  TransientBlobGuard blob_guard(session->blob_state);

  if (format == "epub") {
    std::string layout_err;
    if (!ensure_epub_layout(*session, kEpubFixedWidth, kEpubFixedHeight,
                            kEpubFixedFontSize, nullptr, layout_err)) {
      out.error_code = "source_open_failed";
      out.error_message = layout_err;
      return out;
    }
  }

  if (page_index >= session->page_count) {
    out.error_code = "page_not_found";
    out.error_message = "Page index out of range";
    return out;
  }

  std::string dl_error;
  CachedDisplayList* dl =
      get_or_build_display_list(*session, page_index, impl_->dlist_hits, dl_error);
  if (!dl) {
    out.error_code = "render_failed";
    out.error_message = dl_error.empty() ? "Unable to prepare page" : dl_error;
    return out;
  }

  // Translate page origin to (0, 0) before scaling so PDFs with non-zero
  // CropBox/MediaBox origin render predictably in [0..w*scale, 0..h*scale].
  const float fscale = static_cast<float>(scale);
  const fz_matrix ctm =
      fz_concat(fz_translate(-dl->bounds.x0, -dl->bounds.y0),
                fz_scale(fscale, fscale));
  const fz_rect transformed = fz_transform_rect(dl->bounds, ctm);
  fz_irect page_bbox = fz_round_rect(transformed);
  if (page_bbox.x1 <= page_bbox.x0 || page_bbox.y1 <= page_bbox.y0) {
    out.error_code = "render_failed";
    out.error_message = "Scaled page bounds are empty";
    return out;
  }

  fz_irect target_bbox = page_bbox;
  if (clip_w > 0 && clip_h > 0) {
    const int32_t x0 = std::clamp(clip_x, page_bbox.x0, page_bbox.x1);
    const int32_t y0 = std::clamp(clip_y, page_bbox.y0, page_bbox.y1);
    const int64_t x1_64 =
        std::min<int64_t>(static_cast<int64_t>(clip_x) + clip_w, page_bbox.x1);
    const int64_t y1_64 =
        std::min<int64_t>(static_cast<int64_t>(clip_y) + clip_h, page_bbox.y1);
    const int32_t x1 = static_cast<int32_t>(std::max<int64_t>(x0, x1_64));
    const int32_t y1 = static_cast<int32_t>(std::max<int64_t>(y0, y1_64));
    if (x1 <= x0 || y1 <= y0) {
      out.error_code = "bad_request";
      out.error_message = "Clip rectangle is outside page bounds";
      return out;
    }
    target_bbox = fz_make_irect(x0, y0, x1, y1);
  }

  const int32_t out_w = target_bbox.x1 - target_bbox.x0;
  const int32_t out_h = target_bbox.y1 - target_bbox.y0;
  if (out_w <= 0 || out_h <= 0 || out_w > kMaxTileDimension ||
      out_h > kMaxTileDimension ||
      static_cast<int64_t>(out_w) * static_cast<int64_t>(out_h) >
          kMaxTilePixels) {
    out.error_code = "bad_request";
    out.error_message = "Requested render dimensions exceed safety limit";
    return out;
  }

  fz_pixmap* pix = nullptr;
  fz_device* dev = nullptr;
  uint8_t* pixels = nullptr;
  int32_t stride = 0;
  bool ok = false;
  std::string caught;
  fz_var(pix);
  fz_var(dev);
  fz_var(pixels);
  fz_var(stride);
  fz_var(ok);

  // MuPDF 1.26.3's `fz_get_pixmap_from_image` for `image->scalable` (inline
  // <svg> in fixed-layout EPUBs) returns a subarea pixmap without updating
  // `local_ctm`, causing clipped tiles to stretch/misalign. EPUB pages can also
  // wrap scalable SVG/HTML boxes inside clip/group nodes. When a clipped tile
  // is requested on a scalable-image page or any EPUB page, render the full
  // page at a bounded high-res scale (never triggering subarea cropping inside
  // MuPDF) and crop the exact target sub-rectangle in memory.
  const bool is_clipped = (clip_w > 0 && clip_h > 0) &&
                          (target_bbox.x0 != page_bbox.x0 ||
                           target_bbox.y0 != page_bbox.y0 ||
                           target_bbox.x1 != page_bbox.x1 ||
                           target_bbox.y1 != page_bbox.y1);
  bool use_full_then_crop =
      is_clipped && (dl->has_scalable_image || format == "epub");
  fz_var(use_full_then_crop);

  fz_try(session->ctx) {
    if (use_full_then_crop) {
      constexpr float kMaxFullScalableDim = 3800.0f;
      const float page_w_pts = std::max(1.0f, dl->bounds.x1 - dl->bounds.x0);
      const float page_h_pts = std::max(1.0f, dl->bounds.y1 - dl->bounds.y0);
      const float render_scale =
          std::min(fscale, kMaxFullScalableDim / std::max(page_w_pts, page_h_pts));
      const fz_matrix full_ctm =
          fz_concat(fz_translate(-dl->bounds.x0, -dl->bounds.y0),
                    fz_scale(render_scale, render_scale));
      const fz_irect full_bbox =
          fz_round_rect(fz_transform_rect(dl->bounds, full_ctm));
      const int32_t full_w = full_bbox.x1 - full_bbox.x0;
      const int32_t full_h = full_bbox.y1 - full_bbox.y0;
      if (full_w <= 0 || full_h <= 0) {
        fz_throw(session->ctx, FZ_ERROR_ARGUMENT, "Empty scalable page bounds");
      }

      pix = fz_new_pixmap_with_bbox(session->ctx, fz_device_rgb(session->ctx),
                                    full_bbox, nullptr, 1);
      fz_clear_pixmap_with_value(session->ctx, pix, 255);
      dev = fz_new_draw_device(session->ctx, fz_identity, pix);
      fz_run_display_list(session->ctx, dl->list, dev, full_ctm,
                          fz_rect_from_irect(full_bbox), nullptr);
      fz_close_device(session->ctx, dev);

      const double ratio = static_cast<double>(render_scale) /
                           static_cast<double>(fscale);
      const int32_t cx0 = std::clamp(
          static_cast<int32_t>(
              std::lround((target_bbox.x0 - page_bbox.x0) * ratio)),
          0, std::max(0, full_w - 1));
      const int32_t cy0 = std::clamp(
          static_cast<int32_t>(
              std::lround((target_bbox.y0 - page_bbox.y0) * ratio)),
          0, std::max(0, full_h - 1));
      const int32_t cx1 = std::clamp(
          static_cast<int32_t>(
              std::lround((target_bbox.x1 - page_bbox.x0) * ratio)),
          cx0 + 1, full_w);
      const int32_t cy1 = std::clamp(
          static_cast<int32_t>(
              std::lround((target_bbox.y1 - page_bbox.y0) * ratio)),
          cy0 + 1, full_h);
      const int32_t crop_w = cx1 - cx0;
      const int32_t crop_h = cy1 - cy0;
      const int32_t n = fz_pixmap_components(session->ctx, pix);
      const ptrdiff_t src_stride = fz_pixmap_stride(session->ctx, pix);
      if (crop_w <= 0 || crop_h <= 0 || n != 4) {
        fz_throw(session->ctx, FZ_ERROR_SYSTEM, "Unexpected pixmap format");
      }
      stride = crop_w * 4;
      const size_t total_bytes =
          static_cast<size_t>(stride) * static_cast<size_t>(crop_h);
      pixels = static_cast<uint8_t*>(std::malloc(total_bytes));
      if (!pixels) fz_throw(session->ctx, FZ_ERROR_SYSTEM, "Out of memory");
      const unsigned char* src = fz_pixmap_samples(session->ctx, pix);
      for (int32_t row = 0; row < crop_h; ++row) {
        std::memcpy(pixels + static_cast<size_t>(row) * stride,
                    src + static_cast<ptrdiff_t>(cy0 + row) * src_stride +
                        static_cast<ptrdiff_t>(cx0) * 4,
                    static_cast<size_t>(stride));
      }
      out.width = crop_w;
      out.height = crop_h;
      out.stride = stride;
      out.pixels = pixels;
      pixels = nullptr;
      ok = true;
    } else {
      // alpha=1 produces tightly packed RGBA8888 (4 bytes/pixel) which Flutter
      // ui.decodeImageFromPixels accepts natively with zero channel swizzling.
      pix = fz_new_pixmap_with_bbox(session->ctx, fz_device_rgb(session->ctx),
                                    target_bbox, nullptr, 1);
      fz_clear_pixmap_with_value(session->ctx, pix, 255);
      dev = fz_new_draw_device(session->ctx, fz_identity, pix);
      fz_run_display_list(session->ctx, dl->list, dev, ctm,
                          fz_rect_from_irect(target_bbox), nullptr);
      fz_close_device(session->ctx, dev);

      const int32_t w = fz_pixmap_width(session->ctx, pix);
      const int32_t h = fz_pixmap_height(session->ctx, pix);
      const int32_t n = fz_pixmap_components(session->ctx, pix);
      const ptrdiff_t src_stride = fz_pixmap_stride(session->ctx, pix);
      if (w <= 0 || h <= 0 || n != 4) {
        fz_throw(session->ctx, FZ_ERROR_SYSTEM, "Unexpected pixmap format");
      }
      stride = w * 4;
      const size_t total_bytes =
          static_cast<size_t>(stride) * static_cast<size_t>(h);
      pixels = static_cast<uint8_t*>(std::malloc(total_bytes));
      if (!pixels) fz_throw(session->ctx, FZ_ERROR_SYSTEM, "Out of memory");
      const unsigned char* src = fz_pixmap_samples(session->ctx, pix);
      if (src_stride == stride) {
        std::memcpy(pixels, src, total_bytes);
      } else {
        for (int32_t row = 0; row < h; ++row) {
          std::memcpy(pixels + static_cast<size_t>(row) * stride,
                      src + static_cast<ptrdiff_t>(row) * src_stride,
                      static_cast<size_t>(stride));
        }
      }
      out.width = w;
      out.height = h;
      out.stride = stride;
      out.pixels = pixels;
      pixels = nullptr;
      ok = true;
    }
  }
  fz_always(session->ctx) {
    if (dev) fz_drop_device(session->ctx, dev);
    if (pix) fz_drop_pixmap(session->ctx, pix);
    if (pixels) std::free(pixels);
  }
  fz_catch(session->ctx) {
    const char* msg = fz_caught_message(session->ctx);
    caught = msg ? msg : "Unable to render PDF page";
    ok = false;
  }

  if (!ok) {
    out.error_code = "render_failed";
    out.error_message = caught;
    return out;
  }
  out.ok = true;
  return out;
}

MuPdfEpubReflowPage BookSessionCache::render_epub_reflow_page(
    const std::filesystem::path& doc_path,
    const std::string& document_id,
    const std::string& asset_id,
    int32_t page_index,
    double width,
    double height,
    double font_size) {
  MuPdfEpubReflowPage out;
  std::string err_code;
  std::string err_msg;
  BookSession* session =
      impl_->acquire(doc_path, document_id, asset_id, "epub", err_code, err_msg);
  if (!session) {
    out.error = err_msg.empty() ? "Unable to open EPUB" : err_msg;
    return out;
  }

  TransientBlobGuard blob_guard(session->blob_state);

  std::string layout_err;
  if (!ensure_epub_layout(*session, width, height, font_size, &impl_->epub_hits,
                          layout_err)) {
    out.error = layout_err;
    return out;
  }

  const int clamped_index =
      std::clamp(static_cast<int>(page_index), 0, session->page_count - 1);
  out.pageCount = session->page_count;
  out.pageIndex = clamped_index;

  fz_page* page = nullptr;
  fz_buffer* svg_buf = nullptr;
  fz_document_writer* writer = nullptr;
  fz_stext_page* stext = nullptr;
  fz_buffer* text_buf = nullptr;
  std::string raw_svg;
  std::string raw_text;
  float page_w = 0.0f;
  float page_h = 0.0f;
  bool ok = false;
  std::string caught;

  fz_var(page);
  fz_var(svg_buf);
  fz_var(writer);
  fz_var(stext);
  fz_var(text_buf);
  fz_var(page_w);
  fz_var(page_h);
  fz_var(ok);

  fz_try(session->ctx) {
    page = fz_load_page(session->ctx, session->doc, clamped_index);
    if (!page) fz_throw(session->ctx, FZ_ERROR_ARGUMENT, "Unable to load page");
    const fz_rect bounds = fz_bound_page(session->ctx, page);
    page_w = bounds.x1 - bounds.x0;
    page_h = bounds.y1 - bounds.y0;
    if (!std::isfinite(page_w) || !std::isfinite(page_h) ||
        !(page_w > 0.0f) || !(page_h > 0.0f)) {
      fz_throw(session->ctx, FZ_ERROR_ARGUMENT, "Invalid EPUB page bounds");
    }

    svg_buf = fz_new_buffer(session->ctx, 32768);
    writer = fz_new_document_writer_with_buffer(session->ctx, svg_buf, "svg",
                                                "text=path");
    fz_device* dev = fz_begin_page(session->ctx, writer, bounds);
    fz_run_page(session->ctx, page, dev, fz_identity, nullptr);
    fz_end_page(session->ctx, writer);
    fz_close_document_writer(session->ctx, writer);
    fz_drop_document_writer(session->ctx, writer);
    writer = nullptr;

    unsigned char* data = nullptr;
    const size_t len = fz_buffer_storage(session->ctx, svg_buf, &data);
    if (!data || len == 0 || len > kMaxEpubSvgBytes) {
      fz_throw(session->ctx, FZ_ERROR_ARGUMENT, "EPUB SVG output invalid or too large");
    }
    raw_svg.assign(reinterpret_cast<const char*>(data), len);

    // Best-effort plain text extraction.
    stext = fz_new_stext_page_from_page(session->ctx, page, nullptr);
    if (stext) {
      text_buf = fz_new_buffer_from_stext_page(session->ctx, stext);
      if (text_buf) {
        unsigned char* tptr = nullptr;
        const size_t tlen = fz_buffer_storage(session->ctx, text_buf, &tptr);
        if (tptr && tlen > 0) {
          raw_text.assign(reinterpret_cast<const char*>(tptr),
                          std::min(tlen, kMaxEpubTextBytes));
        }
      }
    }
    ok = true;
  }
  fz_always(session->ctx) {
    if (writer) fz_drop_document_writer(session->ctx, writer);
    if (text_buf) fz_drop_buffer(session->ctx, text_buf);
    if (stext) fz_drop_stext_page(session->ctx, stext);
    if (svg_buf) fz_drop_buffer(session->ctx, svg_buf);
    if (page) fz_drop_page(session->ctx, page);
  }
  fz_catch(session->ctx) {
    const char* msg = fz_caught_message(session->ctx);
    caught = msg ? msg : "Unable to render reflowable EPUB page";
    ok = false;
  }

  if (!ok) {
    out.error = caught;
    return out;
  }

  std::string flattened;
  std::string flatten_error;
  if (!inline_svg_font_uses(raw_svg, flattened, flatten_error)) {
    out.error = flatten_error.empty() ? "EPUB SVG flatten failed" : flatten_error;
    return out;
  }
  out.width = page_w;
  out.height = page_h;
  out.svg = std::move(flattened);
  out.text = truncate_utf8(sanitize_utf8(raw_text), kMaxEpubTextBytes);
  out.ok = true;
  return out;
}

bool BookSessionCache::render_page_png_bytes(
    const std::filesystem::path& doc_path,
    const std::string& document_id,
    const std::string& asset_id,
    const std::string& format,
    int32_t page_index,
    double dpi,
    std::string& png_out,
    std::string& error_out) {
  std::string err_code;
  BookSession* session =
      impl_->acquire(doc_path, document_id, asset_id, format, err_code, error_out);
  if (!session) return false;

  TransientBlobGuard blob_guard(session->blob_state);
  if (format == "epub") {
    if (!ensure_epub_layout(*session, kEpubFixedWidth, kEpubFixedHeight,
                            kEpubFixedFontSize, nullptr, error_out)) {
      return false;
    }
  }
  if (page_index < 0 || page_index >= session->page_count) {
    error_out = "Page index out of range";
    return false;
  }

  CachedDisplayList* dl =
      get_or_build_display_list(*session, page_index, impl_->dlist_hits, error_out);
  if (!dl) return false;

  const float w = dl->bounds.x1 - dl->bounds.x0;
  const float h = dl->bounds.y1 - dl->bounds.y0;
  const float requested_scale = static_cast<float>(dpi / 72.0);
  const float cap_scale =
      static_cast<float>(kMaxTileDimension) / std::max(1.0f, std::max(w, h));
  const float scale = std::clamp(std::min(requested_scale, cap_scale), 0.1f, 4.0f);
  const fz_matrix ctm =
      fz_concat(fz_translate(-dl->bounds.x0, -dl->bounds.y0),
                fz_scale(scale, scale));
  const fz_irect bbox = fz_round_rect(fz_transform_rect(dl->bounds, ctm));

  fz_pixmap* pix = nullptr;
  fz_device* dev = nullptr;
  fz_buffer* buf = nullptr;
  bool ok = false;
  fz_var(pix);
  fz_var(dev);
  fz_var(buf);
  fz_var(ok);

  fz_try(session->ctx) {
    pix = fz_new_pixmap_with_bbox(session->ctx, fz_device_rgb(session->ctx),
                                  bbox, nullptr, 0);
    fz_clear_pixmap_with_value(session->ctx, pix, 255);
    dev = fz_new_draw_device(session->ctx, fz_identity, pix);
    fz_run_display_list(session->ctx, dl->list, dev, ctm,
                        fz_rect_from_irect(bbox), nullptr);
    fz_close_device(session->ctx, dev);
    buf = fz_new_buffer_from_pixmap_as_png(session->ctx, pix,
                                           fz_default_color_params);
    unsigned char* ptr = nullptr;
    const size_t len = fz_buffer_storage(session->ctx, buf, &ptr);
    if (!ptr || len == 0) {
      fz_throw(session->ctx, FZ_ERROR_SYSTEM, "Empty PNG output");
    }
    png_out.assign(reinterpret_cast<const char*>(ptr), len);
    ok = true;
  }
  fz_always(session->ctx) {
    if (buf) fz_drop_buffer(session->ctx, buf);
    if (dev) fz_drop_device(session->ctx, dev);
    if (pix) fz_drop_pixmap(session->ctx, pix);
  }
  fz_catch(session->ctx) {
    const char* msg = fz_caught_message(session->ctx);
    error_out = msg ? msg : "Unable to encode PNG fallback";
    ok = false;
  }
  return ok;
}

void BookSessionCache::evict(const std::string& document_id) {
  impl_->evict(document_id);
}

void BookSessionCache::clear() { impl_->clear(); }

size_t BookSessionCache::active_session_count() const {
  return impl_->sessions.size();
}

uint64_t BookSessionCache::epub_layout_hits() const { return impl_->epub_hits; }

uint64_t BookSessionCache::display_list_hits() const {
  return impl_->dlist_hits;
}

#else  // !MEOWO_HAS_MUPDF

struct BookSessionCache::Impl {};
BookSessionCache::BookSessionCache() : impl_(std::make_unique<Impl>()) {}
BookSessionCache::~BookSessionCache() = default;

RgbaRenderResult BookSessionCache::render_page_rgba(
    const std::filesystem::path&, const std::string&, const std::string&,
    const std::string&, int32_t, double, int32_t, int32_t, int32_t, int32_t) {
  RgbaRenderResult out;
  out.error_code = "mupdf_unavailable";
  out.error_message = "MuPDF support is disabled";
  return out;
}

MuPdfEpubReflowPage BookSessionCache::render_epub_reflow_page(
    const std::filesystem::path&, const std::string&, const std::string&,
    int32_t, double, double, double) {
  MuPdfEpubReflowPage out;
  out.error = "MuPDF support is disabled";
  return out;
}

bool BookSessionCache::render_page_png_bytes(
    const std::filesystem::path&, const std::string&, const std::string&,
    const std::string&, int32_t, double, std::string&, std::string& error_out) {
  error_out = "MuPDF support is disabled";
  return false;
}

void BookSessionCache::evict(const std::string&) {}
void BookSessionCache::clear() {}
size_t BookSessionCache::active_session_count() const { return 0; }
uint64_t BookSessionCache::epub_layout_hits() const { return 0; }
uint64_t BookSessionCache::display_list_hits() const { return 0; }

#endif

}  // namespace meowo
