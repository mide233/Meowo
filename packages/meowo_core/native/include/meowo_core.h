#ifndef MEOWO_CORE_H
#define MEOWO_CORE_H

#include <stddef.h>
#include <stdint.h>

#if defined(_WIN32)
#if defined(MEOWO_CORE_BUILD)
#define MEOWO_API __declspec(dllexport)
#else
#define MEOWO_API __declspec(dllimport)
#endif
#else
#define MEOWO_API __attribute__((visibility("default")))
#endif

#ifdef __cplusplus
extern "C" {
#endif

/* Returns a static, null-terminated version string. Do not free. */
MEOWO_API const char* meowo_core_version(void);

/*
 * Opens or creates a Meowo library directory.
 * Returns a non-zero handle on success, 0 on failure. On failure, *error is
 * set to a malloc-allocated UTF-8 message (free with meowo_free).
 */
MEOWO_API uint64_t meowo_workspace_open(const char* root, char** error);

/*
 * Like meowo_workspace_open, with tri-state lock/read-only control:
 *   acquire_lock > 0 : acquire exclusive workspace lock (fallback read-only)
 *   acquire_lock == 0: skip lock for background workers sharing a writable root
 *   acquire_lock < 0 : force strict read-only mode (SQLITE_OPEN_READONLY +
 *                      PRAGMA query_only=ON; never creates dirs or sidecars)
 */
MEOWO_API uint64_t meowo_workspace_open_ex(const char* root, int acquire_lock,
                                           char** error);

/* Closes a workspace handle. Safe to call with 0. */
MEOWO_API void meowo_workspace_close(uint64_t handle);

/*
 * Executes a JSON request. The returned string is malloc-allocated JSON and
 * must be freed with meowo_free. On failure, returns NULL and sets *error to a
 * malloc-allocated UTF-8 message.
 */
MEOWO_API char* meowo_invoke(uint64_t handle, const char* request, char** error);

/*
 * Renders a PDF/EPUB source page (or a viewport-clipped high-DPI tile when
 * clip_w > 0 && clip_h > 0) directly to an RGBA8888 pixel buffer using the
 * native MuPDF session & display-list cache. Zero JSON/SVG overhead.
 *
 * The returned buffer is malloc-allocated and must be freed with
 * meowo_buffer_free. On failure, returns NULL and sets *error.
 */
MEOWO_API uint8_t* meowo_render_book_page_rgba(uint64_t handle,
                                               const char* document_id,
                                               int32_t page_index,
                                               double scale,
                                               int32_t clip_x,
                                               int32_t clip_y,
                                               int32_t clip_w,
                                               int32_t clip_h,
                                               int32_t* out_width,
                                               int32_t* out_height,
                                               int32_t* out_stride,
                                               char** error);

/*
 * Layouts (when needed) and renders a reflowable EPUB page directly to an
 * RGBA8888 pixel buffer without reverting to fixed A4 layout.
 */
MEOWO_API uint8_t* meowo_render_epub_reflow_rgba(uint64_t handle,
                                                 const char* document_id,
                                                 int32_t page_index,
                                                 double width,
                                                 double height,
                                                 double font_size,
                                                 double scale,
                                                 int32_t* out_width,
                                                 int32_t* out_height,
                                                 int32_t* out_stride,
                                                 char** error);

/*
 * Loads one page in compact binary MPK1 format:
 *   [4B "MPK1"][u32 json_len][json_utf8 (strokes omit "points")]
 *   [u32 stroke_count]([u32 id_len][id_utf8][u32 pt_count][float32[3]*pt_count]...)
 *
 * Eliminates float->JSON->double round-trip for dense ink pages.
 * Returned buffer must be freed with meowo_buffer_free.
 */
MEOWO_API uint8_t* meowo_get_page_packed(uint64_t handle,
                                         const char* request_json,
                                         size_t* out_size,
                                         char** error);

/*
 * Saves a document batch in compact binary MPK1 format (identical wire layout
 * to meowo_get_page_packed, with save_document JSON header + binary stroke
 * points table). Returns JSON response string (free with meowo_free).
 */
MEOWO_API char* meowo_save_document_packed(uint64_t handle,
                                           const uint8_t* payload,
                                           size_t payload_size,
                                           char** error);

MEOWO_API void meowo_free(char* ptr);

MEOWO_API void meowo_buffer_free(uint8_t* ptr);

#ifdef __cplusplus
}
#endif

#endif
