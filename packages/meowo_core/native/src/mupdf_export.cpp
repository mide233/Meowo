#include "mupdf_export.h"

#include "common/platform_fs.h"
#include "common/util.h"
#include "mupdf_sysfont.h"

#include <mupdf/fitz.h>
#include <mupdf/pdf.h>

#include <nlohmann/json.hpp>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iterator>
#include <limits>
#include <string>
#include <unordered_map>
#include <utility>
#include <vector>

namespace fs = std::filesystem;
using json = nlohmann::json;

namespace meowo {

bool export_cancel_requested(const std::string& cancelPath) {
  if (cancelPath.empty()) return false;
  return path_exists_fast(cancelPath.c_str());
}

namespace {

constexpr const char* kFallbackVectorFailed = "vector_render_failed";
constexpr const char* kFallbackMissingBitmap = "missing_page_bitmap";
constexpr const char* kFallbackSourceUnavailable = "source_unavailable";
constexpr const char* kFallbackSourceOpenFailed = "source_open_failed";
constexpr const char* kFallbackSourceNotPdf = "source_not_pdf";
constexpr const char* kFallbackEncryptedNoPassword = "encrypted_pdf_no_password";

// Copies the caught MuPDF message without letting a C++ allocation/exception
// escape an fz_catch/fz_always cleanup path.
void copy_caught_message(fz_context* ctx, std::string& out) noexcept {
  try {
    const char* message = fz_caught_message(ctx);
    out.assign(message ? message : "未知错误");
  } catch (...) {
    out.clear();
  }
}

void copy_caught_message_into(fz_context* ctx, char* buffer, size_t size) noexcept {
  if (!buffer || size == 0) return;
  const char* message = fz_caught_message(ctx);
  std::snprintf(buffer, size, "%s", message ? message : "未知错误");
}

void set_error_text(std::string& out, const char* text) noexcept {
  try {
    out.assign(text ? text : "");
  } catch (...) {
    out.clear();
  }
}

void set_error_prefixed(fz_context* ctx, std::string& out, const char* prefix) noexcept {
  try {
    const char* message = fz_caught_message(ctx);
    out.assign(prefix ? prefix : "");
    if (message) out += message;
  } catch (...) {
    set_error_text(out, prefix);
  }
}

bool cancel_requested(const std::string& path) {
  return export_cancel_requested(path);
}

// Polls the cooperative cancel file at a bounded rate from MuPDF device
// callbacks and stroke loops so a single large page can be interrupted too.
struct CancelState {
  const std::string* cancel_path = nullptr;
  std::chrono::steady_clock::time_point last_check{};
  bool requested = false;

  bool check() {
    if (requested) return true;
    if (!cancel_path || cancel_path->empty()) return false;
    const auto now = std::chrono::steady_clock::now();
    if (last_check.time_since_epoch().count() != 0 &&
        now - last_check < std::chrono::milliseconds(10)) {
      return false;
    }
    last_check = now;
    if (cancel_requested(*cancel_path)) requested = true;
    return requested;
  }
};

void write_progress(const std::string& path, const char* phase, int completed,
                    int total, int page_number) {
  if (path.empty()) return;
  try {
    const json value{{"phase", phase},
                     {"completed", completed},
                     {"total", total},
                     {"pageNumber", page_number}};
    write_progress_json_atomic(fs::path(path), value.dump());
  } catch (...) {
    // Progress reporting must never break the export itself.
  }
}

void append_matrix(fz_context* ctx, fz_buffer* buffer, fz_matrix matrix) {
  fz_append_printf(ctx, buffer, "%g %g %g %g %g %g cm\n", matrix.a, matrix.b,
                   matrix.c, matrix.d, matrix.e, matrix.f);
}

double apply_pressure_curve(double pressure,
                            const std::vector<std::pair<double, double>>& curve) {
  const double safe = std::isfinite(pressure) ? pressure : 1.0;
  const double value = std::clamp(safe, 0.0, 1.0);
  if (curve.size() < 2) return value;
  for (size_t i = 1; i < curve.size(); ++i) {
    const auto [ax, ay] = curve[i - 1];
    const auto [bx, by] = curve[i];
    if (!std::isfinite(ax) || !std::isfinite(ay) || !std::isfinite(bx) ||
        !std::isfinite(by)) {
      continue;
    }
    if (value <= bx) {
      const double span = bx - ax;
      if (std::abs(span) < 0.000001) return std::clamp(by, 0.0, 1.0);
      const double t = (value - ax) / span;
      return std::clamp(ay + (by - ay) * t, 0.0, 1.0);
    }
  }
  const double last = curve.back().second;
  return std::isfinite(last) ? std::clamp(last, 0.0, 1.0) : value;
}

void append_circle(fz_context* ctx, fz_buffer* buffer, double x, double y,
                   double radius) {
  constexpr double k = 0.5522847498307936;
  const double c = radius * k;
  fz_append_printf(ctx, buffer, "%g %g m\n", x + radius, y);
  fz_append_printf(ctx, buffer, "%g %g %g %g %g %g c\n", x + radius, y + c,
                   x + c, y + radius, x, y + radius);
  fz_append_printf(ctx, buffer, "%g %g %g %g %g %g c\n", x - c, y + radius,
                   x - radius, y + c, x - radius, y);
  fz_append_printf(ctx, buffer, "%g %g %g %g %g %g c\n", x - radius, y - c,
                   x - c, y - radius, x, y - radius);
  fz_append_printf(ctx, buffer, "%g %g %g %g %g %g c\n", x + c, y - radius,
                   x + radius, y - c, x + radius, y);
  fz_append_string(ctx, buffer, "f\n");
}

struct PathAppend {
  fz_context* ctx = nullptr;
  fz_path* path = nullptr;
};

void path_moveto(fz_context*, void* arg, float x, float y) {
  PathAppend* state = static_cast<PathAppend*>(arg);
  fz_moveto(state->ctx, state->path, x, y);
}
void path_lineto(fz_context*, void* arg, float x, float y) {
  PathAppend* state = static_cast<PathAppend*>(arg);
  fz_lineto(state->ctx, state->path, x, y);
}
void path_curveto(fz_context*, void* arg, float x1, float y1, float x2,
                  float y2, float x3, float y3) {
  PathAppend* state = static_cast<PathAppend*>(arg);
  fz_curveto(state->ctx, state->path, x1, y1, x2, y2, x3, y3);
}
void path_closepath(fz_context*, void* arg) {
  PathAppend* state = static_cast<PathAppend*>(arg);
  fz_closepath(state->ctx, state->path);
}
void path_quadto(fz_context*, void* arg, float x1, float y1, float x2,
                 float y2) {
  PathAppend* state = static_cast<PathAppend*>(arg);
  fz_quadto(state->ctx, state->path, x1, y1, x2, y2);
}
void path_curvetov(fz_context*, void* arg, float x2, float y2, float x3,
                   float y3) {
  PathAppend* state = static_cast<PathAppend*>(arg);
  fz_curvetov(state->ctx, state->path, x2, y2, x3, y3);
}
void path_curvetoy(fz_context*, void* arg, float x1, float y1, float x3,
                   float y3) {
  PathAppend* state = static_cast<PathAppend*>(arg);
  fz_curvetoy(state->ctx, state->path, x1, y1, x3, y3);
}
void path_rectto(fz_context*, void* arg, float x1, float y1, float x2,
                 float y2) {
  PathAppend* state = static_cast<PathAppend*>(arg);
  fz_rectto(state->ctx, state->path, x1, y1, x2, y2);
}

const fz_path_walker kCopyPathWalker{
    path_moveto, path_lineto,  path_curveto, path_closepath,
    path_quadto, path_curvetov, path_curvetoy, path_rectto,
};

void append_path_copy(fz_context* ctx, fz_path* target, fz_path* source) {
  PathAppend state{ctx, target};
  fz_walk_path(ctx, source, &kCopyPathWalker, &state);
}

// A device that forwards every PDF-producing operation to an inner PDF device
// while turning text into glyph outlines. This is what removes the source text
// layer from the exported PDF: the result contains only paths and images.
struct FlattenDevice {
  fz_device super;
  fz_device* target = nullptr;
  CancelState* cancel = nullptr;
  bool preserve_text = false;
  int unsupported = 0;
};

FlattenDevice* flatten_cast(fz_device* dev) {
  return reinterpret_cast<FlattenDevice*>(dev);
}

void flatten_abort_if_cancelled(fz_context* ctx, FlattenDevice* self) {
  if (self->cancel && self->cancel->check()) {
    // Not FZ_ERROR_ABORT: fz_run_page_contents() swallows aborts, while we
    // want the export loop to observe cancellation and discard the page.
    fz_throw(ctx, FZ_ERROR_GENERIC, "export cancelled");
  }
}

void flatten_check_cancel(fz_context* ctx, fz_device* dev) {
  flatten_abort_if_cancelled(ctx, flatten_cast(dev));
}

void flatten_close(fz_context* ctx, fz_device* dev) {
  FlattenDevice* self = flatten_cast(dev);
  if (self->target) fz_close_device(ctx, self->target);
}
void flatten_drop(fz_context* ctx, fz_device* dev) {
  FlattenDevice* self = flatten_cast(dev);
  if (self->target) fz_drop_device(ctx, self->target);
  self->target = nullptr;
}
void flatten_fill_path(fz_context* ctx, fz_device* dev, const fz_path* path,
                       int even_odd, fz_matrix ctm, fz_colorspace* cs,
                       const float* color, float alpha, fz_color_params cp) {
  flatten_check_cancel(ctx, dev);
  fz_fill_path(ctx, flatten_cast(dev)->target, path, even_odd, ctm, cs, color,
               alpha, cp);
}
void flatten_stroke_path(fz_context* ctx, fz_device* dev, const fz_path* path,
                         const fz_stroke_state* stroke, fz_matrix ctm,
                         fz_colorspace* cs, const float* color, float alpha,
                         fz_color_params cp) {
  flatten_check_cancel(ctx, dev);
  fz_stroke_path(ctx, flatten_cast(dev)->target, path, stroke, ctm, cs, color,
                 alpha, cp);
}
void flatten_clip_path(fz_context* ctx, fz_device* dev, const fz_path* path,
                       int even_odd, fz_matrix ctm, fz_rect scissor) {
  flatten_check_cancel(ctx, dev);
  fz_clip_path(ctx, flatten_cast(dev)->target, path, even_odd, ctm, scissor);
}
void flatten_clip_stroke_path(fz_context* ctx, fz_device* dev,
                              const fz_path* path,
                              const fz_stroke_state* stroke, fz_matrix ctm,
                              fz_rect scissor) {
  flatten_check_cancel(ctx, dev);
  fz_clip_stroke_path(ctx, flatten_cast(dev)->target, path, stroke, ctm,
                      scissor);
}

template <typename Callback>
void for_each_glyph(fz_context* ctx, FlattenDevice* self, const fz_text* text,
                    fz_matrix ctm, Callback&& callback) {
  fz_text_span* span = text ? text->head : nullptr;
  fz_var(span);
  for (; span;
       span = span->next) {
    if (!span->font) continue;
    fz_matrix tm = span->trm;
    for (int i = 0; i < span->len; ++i) {
      flatten_abort_if_cancelled(ctx, self);
      const fz_text_item* item = &span->items[i];
      if (item->gid < 0) continue;
      tm.e = item->x;
      tm.f = item->y;
      const fz_matrix trm = fz_concat(tm, ctm);
      fz_path* path = fz_outline_glyph(ctx, span->font, item->gid, trm);
      if (!path) {
        self->unsupported = 1;
        continue;
      }
      fz_try(ctx) { callback(path); }
      fz_always(ctx) { fz_drop_path(ctx, path); }
      fz_catch(ctx) { fz_rethrow(ctx); }
    }
  }
}

void flatten_fill_text(fz_context* ctx, fz_device* dev, const fz_text* text,
                       fz_matrix ctm, fz_colorspace* cs, const float* color,
                       float alpha, fz_color_params cp) {
  FlattenDevice* self = flatten_cast(dev);
  flatten_check_cancel(ctx, dev);
  if (self->preserve_text) {
    fz_fill_text(ctx, self->target, text, ctm, cs, color, alpha, cp);
    return;
  }
  for_each_glyph(ctx, self, text, ctm, [&](fz_path* path) {
    flatten_abort_if_cancelled(ctx, self);
    fz_fill_path(ctx, self->target, path, 0, fz_identity, cs, color, alpha,
                 cp);
  });
}
void flatten_stroke_text(fz_context* ctx, fz_device* dev, const fz_text* text,
                         const fz_stroke_state* stroke, fz_matrix ctm,
                         fz_colorspace* cs, const float* color, float alpha,
                         fz_color_params cp) {
  FlattenDevice* self = flatten_cast(dev);
  flatten_check_cancel(ctx, dev);
  if (self->preserve_text) {
    fz_stroke_text(ctx, self->target, text, stroke, ctm, cs, color, alpha, cp);
    return;
  }
  for_each_glyph(ctx, self, text, ctm, [&](fz_path* path) {
    flatten_abort_if_cancelled(ctx, self);
    fz_stroke_path(ctx, self->target, path, stroke, fz_identity, cs, color,
                   alpha, cp);
  });
}
void flatten_clip_text(fz_context* ctx, fz_device* dev, const fz_text* text,
                       fz_matrix ctm, fz_rect scissor) {
  FlattenDevice* self = flatten_cast(dev);
  flatten_check_cancel(ctx, dev);
  if (self->preserve_text) {
    fz_clip_text(ctx, self->target, text, ctm, scissor);
    return;
  }
  fz_path* combined = fz_new_path(ctx);
  fz_try(ctx) {
    for_each_glyph(ctx, self, text, ctm, [&](fz_path* path) {
      append_path_copy(ctx, combined, path);
    });
    fz_clip_path(ctx, self->target, combined, 0, fz_identity, scissor);
  }
  fz_always(ctx) { fz_drop_path(ctx, combined); }
  fz_catch(ctx) { fz_rethrow(ctx); }
}
void flatten_clip_stroke_text(fz_context* ctx, fz_device* dev,
                              const fz_text* text,
                              const fz_stroke_state* stroke, fz_matrix ctm,
                              fz_rect scissor) {
  FlattenDevice* self = flatten_cast(dev);
  flatten_check_cancel(ctx, dev);
  if (self->preserve_text) {
    fz_clip_stroke_text(ctx, self->target, text, stroke, ctm, scissor);
    return;
  }
  fz_path* combined = fz_new_path(ctx);
  fz_try(ctx) {
    for_each_glyph(ctx, self, text, ctm, [&](fz_path* path) {
      append_path_copy(ctx, combined, path);
    });
    fz_clip_stroke_path(ctx, self->target, combined, stroke, fz_identity,
                        scissor);
  }
  fz_always(ctx) { fz_drop_path(ctx, combined); }
  fz_catch(ctx) { fz_rethrow(ctx); }
}
void flatten_ignore_text(fz_context* ctx, fz_device* dev, const fz_text* text,
                         fz_matrix ctm) {
  FlattenDevice* self = flatten_cast(dev);
  flatten_check_cancel(ctx, dev);
  if (self->preserve_text) {
    fz_ignore_text(ctx, self->target, text, ctm);
  }
}

void flatten_fill_shade(fz_context* ctx, fz_device* dev, fz_shade* shade,
                        fz_matrix ctm, float alpha, fz_color_params cp) {
  flatten_check_cancel(ctx, dev);
  fz_fill_shade(ctx, flatten_cast(dev)->target, shade, ctm, alpha, cp);
}
void flatten_fill_image(fz_context* ctx, fz_device* dev, fz_image* image,
                        fz_matrix ctm, float alpha, fz_color_params cp) {
  flatten_check_cancel(ctx, dev);
  fz_fill_image(ctx, flatten_cast(dev)->target, image, ctm, alpha, cp);
}
void flatten_fill_image_mask(fz_context* ctx, fz_device* dev, fz_image* image,
                             fz_matrix ctm, fz_colorspace* cs,
                             const float* color, float alpha,
                             fz_color_params cp) {
  flatten_check_cancel(ctx, dev);
  fz_fill_image_mask(ctx, flatten_cast(dev)->target, image, ctm, cs, color,
                     alpha, cp);
}
void flatten_clip_image_mask(fz_context* ctx, fz_device* dev, fz_image* image,
                             fz_matrix ctm, fz_rect scissor) {
  flatten_check_cancel(ctx, dev);
  fz_clip_image_mask(ctx, flatten_cast(dev)->target, image, ctm, scissor);
}
void flatten_pop_clip(fz_context* ctx, fz_device* dev) {
  flatten_check_cancel(ctx, dev);
  fz_pop_clip(ctx, flatten_cast(dev)->target);
}
void flatten_begin_mask(fz_context* ctx, fz_device* dev, fz_rect area,
                        int luminosity, fz_colorspace* cs, const float* bc,
                        fz_color_params cp) {
  flatten_check_cancel(ctx, dev);
  fz_begin_mask(ctx, flatten_cast(dev)->target, area, luminosity, cs, bc, cp);
}
void flatten_end_mask(fz_context* ctx, fz_device* dev, fz_function* fn) {
  flatten_check_cancel(ctx, dev);
  fz_end_mask_tr(ctx, flatten_cast(dev)->target, fn);
}
void flatten_begin_group(fz_context* ctx, fz_device* dev, fz_rect area,
                         fz_colorspace* cs, int isolated, int knockout,
                         int blendmode, float alpha) {
  flatten_check_cancel(ctx, dev);
  fz_begin_group(ctx, flatten_cast(dev)->target, area, cs, isolated, knockout,
                 blendmode, alpha);
}
void flatten_end_group(fz_context* ctx, fz_device* dev) {
  flatten_check_cancel(ctx, dev);
  fz_end_group(ctx, flatten_cast(dev)->target);
}
#if FZ_VERSION_MAJOR > 1 || \
    (FZ_VERSION_MAJOR == 1 && FZ_VERSION_MINOR >= 27)
int flatten_begin_tile(fz_context* ctx, fz_device* dev, fz_rect area,
                       fz_rect view, float xstep, float ystep, fz_matrix ctm,
                       int id, int doc_id) {
  flatten_check_cancel(ctx, dev);
  return fz_begin_tile_tid(ctx, flatten_cast(dev)->target, area, view, xstep,
                           ystep, ctm, id, doc_id);
}
#else
int flatten_begin_tile(fz_context* ctx, fz_device* dev, fz_rect area,
                       fz_rect view, float xstep, float ystep, fz_matrix ctm,
                       int id) {
  flatten_check_cancel(ctx, dev);
  return fz_begin_tile_id(ctx, flatten_cast(dev)->target, area, view, xstep,
                          ystep, ctm, id);
}
#endif
void flatten_end_tile(fz_context* ctx, fz_device* dev) {
  flatten_check_cancel(ctx, dev);
  fz_end_tile(ctx, flatten_cast(dev)->target);
}
void flatten_render_flags(fz_context* ctx, fz_device* dev, int set, int clear) {
  flatten_check_cancel(ctx, dev);
  fz_render_flags(ctx, flatten_cast(dev)->target, set, clear);
}
void flatten_set_default_colorspaces(fz_context* ctx, fz_device* dev,
                                     fz_default_colorspaces* cs) {
  flatten_check_cancel(ctx, dev);
  fz_set_default_colorspaces(ctx, flatten_cast(dev)->target, cs);
}
void flatten_begin_layer(fz_context* ctx, fz_device* dev, const char* name) {
  flatten_check_cancel(ctx, dev);
  fz_begin_layer(ctx, flatten_cast(dev)->target, name);
}
void flatten_end_layer(fz_context* ctx, fz_device* dev) {
  flatten_check_cancel(ctx, dev);
  fz_end_layer(ctx, flatten_cast(dev)->target);
}
// Structure/metatext can carry /ActualText, which would reintroduce a
// selectable text layer. A flattened export intentionally drops both.
void flatten_begin_structure(fz_context* ctx, fz_device* dev, fz_structure,
                             const char*, int) {
  flatten_check_cancel(ctx, dev);
}
void flatten_end_structure(fz_context* ctx, fz_device* dev) {
  flatten_check_cancel(ctx, dev);
}
void flatten_begin_metatext(fz_context* ctx, fz_device* dev, fz_metatext type,
                            const char* text) {
  FlattenDevice* self = flatten_cast(dev);
  flatten_check_cancel(ctx, dev);
  if (self->preserve_text) {
    fz_begin_metatext(ctx, self->target, type, text);
  }
}
void flatten_end_metatext(fz_context* ctx, fz_device* dev) {
  FlattenDevice* self = flatten_cast(dev);
  flatten_check_cancel(ctx, dev);
  if (self->preserve_text) {
    fz_end_metatext(ctx, self->target);
  }
}

fz_device* new_flatten_device(fz_context* ctx, fz_device* target,
                              CancelState* cancel, bool preserve_text) {
  FlattenDevice* dev = fz_new_derived_device(ctx, FlattenDevice);
  dev->target = fz_keep_device(ctx, target);
  dev->cancel = cancel;
  dev->preserve_text = preserve_text;
  dev->unsupported = 0;
  dev->super.close_device = flatten_close;
  dev->super.drop_device = flatten_drop;
  dev->super.fill_path = flatten_fill_path;
  dev->super.stroke_path = flatten_stroke_path;
  dev->super.clip_path = flatten_clip_path;
  dev->super.clip_stroke_path = flatten_clip_stroke_path;
  dev->super.fill_text = flatten_fill_text;
  dev->super.stroke_text = flatten_stroke_text;
  dev->super.clip_text = flatten_clip_text;
  dev->super.clip_stroke_text = flatten_clip_stroke_text;
  dev->super.ignore_text = flatten_ignore_text;
  dev->super.fill_shade = flatten_fill_shade;
  dev->super.fill_image = flatten_fill_image;
  dev->super.fill_image_mask = flatten_fill_image_mask;
  dev->super.clip_image_mask = flatten_clip_image_mask;
  dev->super.pop_clip = flatten_pop_clip;
  dev->super.begin_mask = flatten_begin_mask;
  dev->super.end_mask = flatten_end_mask;
  dev->super.begin_group = flatten_begin_group;
  dev->super.end_group = flatten_end_group;
  dev->super.begin_tile = flatten_begin_tile;
  dev->super.end_tile = flatten_end_tile;
  dev->super.render_flags = flatten_render_flags;
  dev->super.set_default_colorspaces = flatten_set_default_colorspaces;
  dev->super.begin_layer = flatten_begin_layer;
  dev->super.end_layer = flatten_end_layer;
  dev->super.begin_structure = flatten_begin_structure;
  dev->super.end_structure = flatten_end_structure;
  dev->super.begin_metatext = flatten_begin_metatext;
  dev->super.end_metatext = flatten_end_metatext;
  return reinterpret_cast<fz_device*>(dev);
}

struct ExtGStateDef {
  double alpha = 1.0;
  bool highlighter = false;
  std::string name;
};

struct RibbonPt {
  double x = 0.0;
  double y = 0.0;
};

enum class PlannedStrokeKind {
  Tape,
  SingleDot,
  UniformSmooth,
  FilledRibbon,
};

struct PlannedStroke {
  size_t stroke_index = 0;
  size_t state_index = 0;
  size_t aux_state_1 = static_cast<size_t>(-1);
  size_t aux_state_2 = static_cast<size_t>(-1);
  PlannedStrokeKind kind = PlannedStrokeKind::UniformSmooth;
  double uniform_width = 2.0;
  double dot_radius = 1.0;
  RibbonPt dot_center{};
  // Precomputed finite points for UniformSmooth / Tape or closed contour
  // vertices for FilledRibbon — zero C++ heap allocations inside fz_try.
  std::vector<RibbonPt> vertices;
};

// All C++ containers/strings needed while writing strokes are prepared before
// entering an fz_try block. MuPDF longjmps would otherwise skip destructors of
// local C++ objects allocated under the active fz_try frame.
struct StrokeRenderPlan {
  std::vector<ExtGStateDef> states;
  std::vector<PlannedStroke> strokes;
  StudyTapeExportMode tape_mode = StudyTapeExportMode::Covered;
};

double brush_radius_for(double base_width, double pressure,
                        const std::string& brush, size_t index, size_t count) {
  const double p = std::clamp(pressure, 0.05, 1.0);
  double taper = 1.0;
  const bool is_fountain = brush == "fountain";
  const bool is_brush = brush == "brush";
  if (count >= 6 && (is_fountain || is_brush)) {
    const double edge = static_cast<double>(std::min(index, count - 1 - index));
    if (edge < 3.0) {
      const double min_taper = is_brush ? 0.30 : 0.42;
      taper = min_taper + (1.0 - min_taper) * (edge / 3.0);
    }
  }
  double w = base_width * (0.45 + p * 0.85);
  if (is_fountain) {
    w = base_width * (0.40 + p * 0.95) * taper;
  } else if (is_brush) {
    w = base_width * (0.22 + p * 1.48) * taper;
  } else if (brush == "marker") {
    w = base_width * (0.95 + p * 0.45);
  } else if (brush == "pencil") {
    w = base_width * (0.45 + p * 0.80);
  }
  return std::max(0.30, w * 0.5);
}

void append_semicircle_cap(std::vector<RibbonPt>& out, RibbonPt center,
                           RibbonPt from, RibbonPt to, double radius) {
  const double a0 = std::atan2(from.y - center.y, from.x - center.x);
  const double a1 = std::atan2(to.y - center.y, to.x - center.x);
  constexpr double kPi = 3.14159265358979323846;
  double delta = a1 - a0;
  // Always sweep around the exterior clockwise arc (-pi) so neither start nor
  // end cap ever bites back into the ribbon interior.
  while (delta > 0.0) delta -= 2.0 * kPi;
  while (delta < -2.0 * kPi) delta += 2.0 * kPi;
  if (std::abs(delta) < 1e-4 || std::abs(delta + 2.0 * kPi) < 1e-4) {
    delta = -kPi;
  }
  constexpr int kSteps = 5;
  for (int s = 1; s < kSteps; ++s) {
    const double a = a0 + delta * (static_cast<double>(s) / kSteps);
    out.push_back(RibbonPt{center.x + std::cos(a) * radius,
                           center.y + std::sin(a) * radius});
  }
}

std::vector<RibbonPt> build_ribbon_polygon(
    const std::vector<ExportStrokePoint>& finite_pts,
    const std::vector<double>& pressures, double base_width,
    const std::string& brush) {
  std::vector<RibbonPt> pts;
  std::vector<double> prs;
  pts.reserve(finite_pts.size());
  prs.reserve(finite_pts.size());
  pts.push_back(RibbonPt{finite_pts.front().x, finite_pts.front().y});
  prs.push_back(pressures.front());
  for (size_t i = 1; i + 1 < finite_pts.size(); ++i) {
    const double dx = finite_pts[i].x - pts.back().x;
    const double dy = finite_pts[i].y - pts.back().y;
    if (dx * dx + dy * dy >= 0.0225) {
      pts.push_back(RibbonPt{finite_pts[i].x, finite_pts[i].y});
      prs.push_back(pressures[i]);
    }
  }
  const double ldx = finite_pts.back().x - pts.back().x;
  const double ldy = finite_pts.back().y - pts.back().y;
  if (ldx * ldx + ldy * ldy >= 0.0025) {
    pts.push_back(RibbonPt{finite_pts.back().x, finite_pts.back().y});
    prs.push_back(pressures.back());
  } else {
    prs.back() = pressures.back();
  }
  if (pts.size() < 2 ||
      (pts.size() == 2 &&
       std::hypot(pts[1].x - pts[0].x, pts[1].y - pts[0].y) < 0.05)) {
    return {};
  }

  // Smooth via quadratic midpoint subdivision (matches ink_ribbon.dart 1:1).
  std::vector<RibbonPt> spine;
  std::vector<double> spine_p;
  spine.reserve(pts.size() * 2);
  spine_p.reserve(pts.size() * 2);
  spine.push_back(pts.front());
  spine_p.push_back(prs.front());
  auto quad_at = [](RibbonPt p0, RibbonPt p1, RibbonPt p2, double t) -> RibbonPt {
    const double mt = 1.0 - t;
    return RibbonPt{mt * mt * p0.x + 2.0 * mt * t * p1.x + t * t * p2.x,
                    mt * mt * p0.y + 2.0 * mt * t * p1.y + t * t * p2.y};
  };
  for (size_t i = 1; i + 1 < pts.size(); ++i) {
    const RibbonPt m0{(pts[i - 1].x + pts[i].x) * 0.5,
                      (pts[i - 1].y + pts[i].y) * 0.5};
    const RibbonPt m1{(pts[i].x + pts[i + 1].x) * 0.5,
                      (pts[i].y + pts[i + 1].y) * 0.5};
    const double p0 = (prs[i - 1] + prs[i]) * 0.5;
    const double p1 = (prs[i] + prs[i + 1]) * 0.5;
    spine.push_back(quad_at(m0, pts[i], m1, 0.33));
    spine_p.push_back(p0 + (p1 - p0) * 0.33);
    spine.push_back(quad_at(m0, pts[i], m1, 0.72));
    spine_p.push_back(p0 + (p1 - p0) * 0.72);
  }
  spine.push_back(pts.back());
  spine_p.push_back(prs.back());

  const size_t n = spine.size();
  std::vector<RibbonPt> left(n);
  std::vector<RibbonPt> right(n);
  std::vector<double> radii(n, 1.0);
  constexpr double kChiselCos = 0.8191520442889918;
  constexpr double kChiselSin = 0.573576436351046;
  const bool is_marker = brush == "marker";
  double prev_tx = 1.0;
  double prev_ty = 0.0;
  for (size_t i = 0; i < n; ++i) {
    double dx = 0.0;
    double dy = 0.0;
    if (i == 0) {
      dx = spine[1].x - spine[0].x;
      dy = spine[1].y - spine[0].y;
    } else if (i + 1 == n) {
      dx = spine[n - 1].x - spine[n - 2].x;
      dy = spine[n - 1].y - spine[n - 2].y;
    } else {
      dx = spine[i + 1].x - spine[i - 1].x;
      dy = spine[i + 1].y - spine[i - 1].y;
    }
    const double len = std::hypot(dx, dy);
    double tx = prev_tx;
    double ty = prev_ty;
    if (len > 1e-5) {
      tx = dx / len;
      ty = dy / len;
      prev_tx = tx;
      prev_ty = ty;
    }
    const double nx = -ty;
    const double ny = tx;
    double r = brush_radius_for(base_width, spine_p[i], brush, i, n);
    if (is_marker) {
      const double cross = std::abs(tx * kChiselSin - ty * kChiselCos);
      r *= (0.36 + 0.92 * cross);
    }
    r = std::max(0.30, r);
    radii[i] = r;
    left[i] = RibbonPt{spine[i].x + nx * r, spine[i].y + ny * r};
    right[i] = RibbonPt{spine[i].x - nx * r, spine[i].y - ny * r};
  }

  std::vector<RibbonPt> poly;
  poly.reserve(n * 2 + 12);
  for (size_t i = 0; i < n; ++i) poly.push_back(left[i]);
  append_semicircle_cap(poly, spine.back(), left.back(), right.back(),
                        radii.back());
  for (size_t i = n; i-- > 0;) poly.push_back(right[i]);
  append_semicircle_cap(poly, spine.front(), right.front(), left.front(),
                        radii.front());
  return poly;
}

StrokeRenderPlan plan_strokes(const std::vector<ExportStroke>& strokes,
                              StudyTapeExportMode tape_mode) {
  StrokeRenderPlan plan;
  plan.tape_mode = tape_mode;
  std::unordered_map<std::string, size_t> states_by_key;
  auto intern_state = [&](double alpha, bool multiply) -> size_t {
    char key[64];
    std::snprintf(key, sizeof(key), "%.4f/%d", alpha, multiply ? 1 : 0);
    const std::string state_key(key);
    auto found = states_by_key.find(state_key);
    if (found != states_by_key.end()) return found->second;
    const size_t idx = plan.states.size();
    states_by_key.emplace(state_key, idx);
    plan.states.push_back(
        ExtGStateDef{alpha, multiply, "GS" + std::to_string(idx)});
    return idx;
  };
  plan.strokes.reserve(strokes.size());
  for (size_t i = 0; i < strokes.size(); ++i) {
    const ExportStroke& stroke = strokes[i];
    if (stroke.points.empty() || !(stroke.width > 0.0) ||
        !std::isfinite(stroke.width)) {
      continue;
    }
    const bool is_tape = !stroke.highlighter && stroke.brush == "tape";
    if (is_tape && tape_mode == StudyTapeExportMode::Hidden) continue;

    std::vector<ExportStrokePoint> finite;
    std::vector<double> pressures;
    finite.reserve(stroke.points.size());
    pressures.reserve(stroke.points.size());
    for (const auto& pt : stroke.points) {
      if (std::isfinite(pt.x) && std::isfinite(pt.y)) {
        finite.push_back(pt);
        pressures.push_back(
            apply_pressure_curve(pt.pressure, stroke.pressureCurve));
      }
    }
    if (finite.empty()) continue;

    const double raw_alpha =
        stroke.highlighter ? 0.32 * stroke.opacity : stroke.opacity;
    if (!(raw_alpha > 0.0) || !std::isfinite(raw_alpha)) continue;
    const double alpha = std::clamp(raw_alpha, 0.0, 1.0);
    if (alpha <= 0.0) continue;
    const size_t state_index = intern_state(alpha, stroke.highlighter);

    PlannedStroke planned;
    planned.stroke_index = i;
    planned.state_index = state_index;

    if (is_tape) {
      planned.kind = PlannedStrokeKind::Tape;
      planned.uniform_width = std::max(12.0, stroke.width * 2.6);
      planned.vertices.reserve(finite.size());
      for (const auto& pt : finite) {
        planned.vertices.push_back(RibbonPt{pt.x, pt.y});
      }
      if (tape_mode == StudyTapeExportMode::Covered) {
        planned.aux_state_1 = intern_state(alpha * 0.18, false);
      } else if (tape_mode == StudyTapeExportMode::Revealed) {
        planned.aux_state_1 = intern_state(alpha * 0.16, false);
        planned.aux_state_2 = intern_state(alpha * 0.65, false);
      }
      plan.strokes.push_back(std::move(planned));
      continue;
    }

    if (finite.size() == 1 ||
        (finite.size() == 2 &&
         std::hypot(finite[1].x - finite[0].x, finite[1].y - finite[0].y) <
             0.05)) {
      planned.kind = PlannedStrokeKind::SingleDot;
      planned.dot_center = RibbonPt{finite.front().x, finite.front().y};
      planned.dot_radius =
          brush_radius_for(stroke.width, pressures.front(), stroke.brush, 0, 1);
      plan.strokes.push_back(std::move(planned));
      continue;
    }

    const bool is_dashed = !stroke.highlighter && stroke.brush == "dashed";
    const bool is_fountain = !stroke.highlighter && stroke.brush == "fountain";
    const bool is_brush = !stroke.highlighter && stroke.brush == "brush";
    const bool is_marker = !stroke.highlighter && stroke.brush == "marker";
    double min_r = 1e9;
    double max_r = -1e9;
    if (!stroke.highlighter && !is_dashed && !is_fountain && !is_brush &&
        !is_marker) {
      for (size_t k = 0; k < finite.size(); ++k) {
        const double r = brush_radius_for(stroke.width, pressures[k],
                                          stroke.brush, k, finite.size());
        if (r < min_r) min_r = r;
        if (r > max_r) max_r = r;
        if ((max_r - min_r) * 2.0 > 0.2) break;
      }
    }
    const bool use_uniform =
        stroke.highlighter || is_dashed ||
        (!is_fountain && !is_brush && !is_marker && (max_r - min_r) * 2.0 <= 0.2);
    if (use_uniform) {
      planned.kind = PlannedStrokeKind::UniformSmooth;
      planned.uniform_width =
          stroke.highlighter || is_dashed
              ? brush_radius_for(stroke.width, pressures.front(), stroke.brush,
                                 0, finite.size()) *
                    2.0
              : (min_r + max_r);
      planned.vertices.reserve(finite.size());
      for (const auto& pt : finite) {
        planned.vertices.push_back(RibbonPt{pt.x, pt.y});
      }
    } else {
      planned.vertices =
          build_ribbon_polygon(finite, pressures, stroke.width, stroke.brush);
      if (planned.vertices.size() >= 3) {
        planned.kind = PlannedStrokeKind::FilledRibbon;
      } else {
        planned.kind = PlannedStrokeKind::SingleDot;
        planned.dot_center = RibbonPt{finite.front().x, finite.front().y};
        planned.dot_radius = brush_radius_for(stroke.width, pressures.front(),
                                              stroke.brush, 0, 1);
      }
    }
    plan.strokes.push_back(std::move(planned));
  }
  return plan;
}

// Emits a smooth quadratic-to-cubic PDF Bezier spine when count > 5, or sharp
// polyline edges for synthetic shapes (count <= 5). Zero C++ allocations.
void append_smooth_spine(fz_context* ctx, fz_buffer* content,
                         const std::vector<RibbonPt>& pts,
                         CancelState* cancel) {
  const size_t n = pts.size();
  if (n == 0) return;
  fz_append_printf(ctx, content, "%g %g m\n", pts[0].x, pts[0].y);
  if (n <= 5) {
    for (size_t i = 1; i < n; ++i) {
      fz_append_printf(ctx, content, "%g %g l\n", pts[i].x, pts[i].y);
    }
    return;
  }
  // Start segment to first midpoint.
  double prev_x = (pts[0].x + pts[1].x) * 0.5;
  double prev_y = (pts[0].y + pts[1].y) * 0.5;
  fz_append_printf(ctx, content, "%g %g l\n", prev_x, prev_y);
  for (size_t i = 1; i + 1 < n; ++i) {
    if (cancel && (i & 0x3ffu) == 0 && cancel->check()) {
      fz_throw(ctx, FZ_ERROR_GENERIC, "export cancelled");
    }
    const double qx = pts[i].x;
    const double qy = pts[i].y;
    const double next_x = (pts[i].x + pts[i + 1].x) * 0.5;
    const double next_y = (pts[i].y + pts[i + 1].y) * 0.5;
    const double c1x = prev_x + (2.0 / 3.0) * (qx - prev_x);
    const double c1y = prev_y + (2.0 / 3.0) * (qy - prev_y);
    const double c2x = next_x + (2.0 / 3.0) * (qx - next_x);
    const double c2y = next_y + (2.0 / 3.0) * (qy - next_y);
    fz_append_printf(ctx, content, "%g %g %g %g %g %g c\n", c1x, c1y, c2x, c2y,
                     next_x, next_y);
    prev_x = next_x;
    prev_y = next_y;
  }
  fz_append_printf(ctx, content, "%g %g l\n", pts.back().x, pts.back().y);
}

void add_extgstate(fz_context* ctx, pdf_document* doc, pdf_obj* gstates,
                   const char* name, double alpha, bool multiply) {
  pdf_obj* state = pdf_new_dict(ctx, doc, 4);
  fz_var(state);
  fz_try(ctx) {
    pdf_dict_put(ctx, state, PDF_NAME(Type), PDF_NAME(ExtGState));
    pdf_dict_put_real(ctx, state, PDF_NAME(ca), alpha);
    pdf_dict_put_real(ctx, state, PDF_NAME(CA), alpha);
    if (multiply) pdf_dict_put(ctx, state, PDF_NAME(BM), PDF_NAME(Multiply));
    pdf_dict_puts(ctx, gstates, name, state);
  }
  fz_always(ctx) {
    if (state) pdf_drop_obj(ctx, state);
  }
  fz_catch(ctx) {
    fz_rethrow(ctx);
  }
}

void ensure_resource_dict(fz_context* ctx, pdf_document* doc,
                          pdf_obj* resources, pdf_obj* key, pdf_obj** out) {
  pdf_obj* dict = pdf_dict_get(ctx, resources, key);
  if (!pdf_is_dict(ctx, dict)) {
    dict = pdf_new_dict(ctx, doc, 0);
    pdf_dict_put_drop(ctx, resources, key, dict);
  }
  *out = dict;
}

// No C++ allocation or non-trivial local destructor may live in here: it is
// called inside fz_try, and fz_throw longjmps out without C++ unwinding.
void append_strokes(fz_context* ctx, pdf_document* doc, pdf_obj* resources,
                    fz_buffer* content, const std::vector<ExportStroke>& strokes,
                    const StrokeRenderPlan& plan, CancelState* cancel) {
  if (plan.strokes.empty()) return;
  pdf_obj* extgstates = nullptr;
  ensure_resource_dict(ctx, doc, resources, PDF_NAME(ExtGState), &extgstates);
  for (const ExtGStateDef& state : plan.states) {
    add_extgstate(ctx, doc, extgstates, state.name.c_str(), state.alpha,
                  state.highlighter);
  }
  fz_append_string(ctx, content, "q\n1 J\n1 j\n");
  for (const PlannedStroke& planned : plan.strokes) {
    if (cancel && cancel->check()) {
      fz_throw(ctx, FZ_ERROR_GENERIC, "export cancelled");
    }
    if (planned.stroke_index >= strokes.size() ||
        planned.state_index >= plan.states.size()) {
      continue;
    }
    const ExportStroke& stroke = strokes[planned.stroke_index];
    const char* name = plan.states[planned.state_index].name.c_str();
    const double r = ((stroke.rgb >> 16) & 0xff) / 255.0;
    const double g = ((stroke.rgb >> 8) & 0xff) / 255.0;
    const double b = (stroke.rgb & 0xff) / 255.0;
    fz_append_printf(ctx, content, "q /%s gs %g %g %g RG %g %g %g rg\n", name,
                     r, g, b, r, g, b);
    const bool is_dashed =
        !stroke.highlighter && std::strcmp(stroke.brush.c_str(), "dashed") == 0;
    if (planned.kind == PlannedStrokeKind::Tape) {
      const double tape_w = planned.uniform_width;
      if (planned.vertices.empty()) {
        fz_append_string(ctx, content, "Q\n");
        continue;
      }
      if (plan.tape_mode == StudyTapeExportMode::Revealed) {
        if (planned.aux_state_1 < plan.states.size()) {
          const char* rev_fill = plan.states[planned.aux_state_1].name.c_str();
          fz_append_printf(ctx, content, "/%s gs ", rev_fill);
          if (planned.vertices.size() == 1) {
            append_circle(ctx, content, planned.vertices[0].x,
                          planned.vertices[0].y, tape_w * 0.5);
          } else {
            fz_append_printf(ctx, content, "%g w\n", tape_w);
            append_smooth_spine(ctx, content, planned.vertices, cancel);
            fz_append_string(ctx, content, "S\n");
          }
        }
        if (planned.aux_state_2 < plan.states.size()) {
          const char* rev_dash = plan.states[planned.aux_state_2].name.c_str();
          fz_append_printf(ctx, content, "/%s gs [5 4] 0 d %g w\n", rev_dash,
                           1.4);
          if (planned.vertices.size() == 1) {
            const double cx = planned.vertices[0].x;
            const double cy = planned.vertices[0].y;
            const double rad = tape_w * 0.5;
            const double k = 0.5522847498307936 * rad;
            fz_append_printf(
                ctx, content,
                "%g %g m %g %g %g %g %g %g c %g %g %g %g %g %g c "
                "%g %g %g %g %g %g c %g %g %g %g %g %g c S\n",
                cx + rad, cy, cx + rad, cy + k, cx + k, cy + rad, cx, cy + rad,
                cx - k, cy + rad, cx - rad, cy + k, cx - rad, cy, cx - rad,
                cy - k, cx - k, cy - rad, cx, cy - rad, cx + k, cy - rad,
                cx + rad, cy - k, cx + rad, cy);
          } else {
            append_smooth_spine(ctx, content, planned.vertices, cancel);
            fz_append_string(ctx, content, "S\n");
          }
        }
        fz_append_string(ctx, content, "Q\n");
        continue;
      }
      if (planned.vertices.size() == 1) {
        append_circle(ctx, content, planned.vertices[0].x,
                      planned.vertices[0].y, tape_w * 0.5);
        fz_append_string(ctx, content, "Q\n");
        continue;
      }
      fz_append_printf(ctx, content, "%g w\n", tape_w);
      append_smooth_spine(ctx, content, planned.vertices, cancel);
      fz_append_string(ctx, content, "S\n");
      if (planned.aux_state_1 < plan.states.size()) {
        const char* sheen_gs = plan.states[planned.aux_state_1].name.c_str();
        const double lum = 0.2126 * r + 0.7152 * g + 0.0722 * b;
        const double sr = lum > 0.55 ? 0.0 : 1.0;
        const double dash = std::max(3.0, tape_w * 0.25);
        fz_append_printf(ctx, content,
                         "/%s gs 0 J [%g %g] 0 d %g %g %g RG %g w\n", sheen_gs,
                         dash, dash * 1.15, sr, sr, sr, tape_w * 0.16);
        append_smooth_spine(ctx, content, planned.vertices, cancel);
        fz_append_string(ctx, content, "S\n");
      }
      fz_append_string(ctx, content, "Q\n");
      continue;
    }
    if (planned.kind == PlannedStrokeKind::SingleDot) {
      append_circle(ctx, content, planned.dot_center.x, planned.dot_center.y,
                    planned.dot_radius);
      fz_append_string(ctx, content, "Q\n");
      continue;
    }
    if (planned.kind == PlannedStrokeKind::FilledRibbon) {
      const auto& poly = planned.vertices;
      if (poly.size() >= 3) {
        fz_append_printf(ctx, content, "%g %g m\n", poly[0].x, poly[0].y);
        for (size_t i = 1; i < poly.size(); ++i) {
          if (cancel && (i & 0x3ffu) == 0 && cancel->check()) {
            fz_throw(ctx, FZ_ERROR_GENERIC, "export cancelled");
          }
          fz_append_printf(ctx, content, "%g %g l\n", poly[i].x, poly[i].y);
        }
        fz_append_string(ctx, content, "h f\n");
      }
      fz_append_string(ctx, content, "Q\n");
      continue;
    }
    if (is_dashed) {
      const double dash = std::max(4.0, planned.uniform_width * 2.8);
      const double gap = std::max(3.5, planned.uniform_width * 2.0);
      fz_append_printf(ctx, content, "[%g %g] 0 d\n", dash, gap);
    }
    fz_append_printf(ctx, content, "%g w\n", planned.uniform_width);
    append_smooth_spine(ctx, content, planned.vertices, cancel);
    fz_append_string(ctx, content, "S\nQ\n");
  }
  fz_append_string(ctx, content, "Q\n");
}

bool append_image(fz_context* ctx, pdf_document* doc, pdf_obj* resources,
                  fz_buffer* content, const std::string& png,
                  fz_matrix image_matrix, char* error_buf = nullptr,
                  size_t error_size = 0) {
  if (png.empty()) return false;
  fz_buffer* encoded = nullptr;
  fz_image* image = nullptr;
  pdf_obj* image_ref = nullptr;
  pdf_obj* xobjects = nullptr;
  bool ok = false;
  fz_var(encoded);
  fz_var(image);
  fz_var(image_ref);
  fz_var(ok);
  fz_try(ctx) {
    encoded = fz_new_buffer_from_copied_data(
        ctx, reinterpret_cast<const unsigned char*>(png.data()), png.size());
    image = fz_new_image_from_buffer(ctx, encoded);
    if (!image) fz_throw(ctx, FZ_ERROR_ARGUMENT, "无法解码叠加位图");
    image_ref = pdf_add_image(ctx, doc, image);
    ensure_resource_dict(ctx, doc, resources, PDF_NAME(XObject), &xobjects);
    char name[32];
    std::snprintf(name, sizeof(name), "Im%d", pdf_dict_len(ctx, xobjects));
    pdf_dict_puts(ctx, xobjects, name, image_ref);
    fz_append_printf(ctx, content, "q\n");
    append_matrix(ctx, content, image_matrix);
    fz_append_printf(ctx, content, "/%s Do\nQ\n", name);
    ok = true;
  }
  fz_always(ctx) {
    if (image_ref) pdf_drop_obj(ctx, image_ref);
    if (image) fz_drop_image(ctx, image);
    if (encoded) fz_drop_buffer(ctx, encoded);
  }
  fz_catch(ctx) {
    copy_caught_message_into(ctx, error_buf, error_size);
    ok = false;
  }
  return ok;
}

// Reads and validates the overlay before entering an fz_try block. Missing,
// non-regular, empty or unreadable files are reported to the caller as a
// warning instead of being silently skipped.
void prepare_overlay(const BookExportPage& page, std::string& bytes,
                     std::string& warning) {
  bytes.clear();
  warning.clear();
  if (page.overlayPath.empty()) return;
  const std::string prefix =
      "第 " + std::to_string(page.pageNumber) + " 页文字/图片叠加层";
  std::error_code ec;
  const fs::file_status status = fs::status(page.overlayPath, ec);
  if (ec || !fs::exists(status)) {
    warning = prefix + "文件不存在";
    return;
  }
  if (!fs::is_regular_file(status)) {
    warning = prefix + "不是普通文件";
    return;
  }
  const uintmax_t size = fs::file_size(page.overlayPath, ec);
  if (ec) {
    warning = prefix + "无法读取: " + ec.message();
    return;
  }
  if (size == 0) {
    warning = prefix + "文件为空";
    return;
  }
  if (size > static_cast<uintmax_t>(std::numeric_limits<size_t>::max())) {
    warning = prefix + "文件过大";
    return;
  }
  std::ifstream in(page.overlayPath, std::ios::binary);
  if (!in) {
    warning = prefix + "无法打开";
    return;
  }
  try {
    bytes.assign(std::istreambuf_iterator<char>(in),
                 std::istreambuf_iterator<char>());
  } catch (const std::exception& e) {
    bytes.clear();
    warning = prefix + "无法读取: " + e.what();
    return;
  } catch (...) {
    bytes.clear();
    warning = prefix + "无法读取";
    return;
  }
  if (in.bad() || bytes.empty() || bytes.size() != static_cast<size_t>(size)) {
    bytes.clear();
    warning = prefix + "文件读取失败或为空";
    return;
  }
}

void append_overlay_image(fz_context* ctx, pdf_document* doc,
                          pdf_obj* resources, fz_buffer* content,
                          const BookExportPage& page,
                          double display_width, double display_height,
                          const std::string& bytes, bool& failed,
                          char* error_buf, size_t error_size) {
  if (bytes.empty()) return;
  const double m_left = std::max(0.0, page.marginLeft);
  const double m_top = std::max(0.0, page.marginTop);
  const double m_right = std::max(0.0, page.marginRight);
  const double m_bottom = std::max(0.0, page.marginBottom);
  const double total_w = display_width + m_left + m_right;
  const double total_h = display_height + m_top + m_bottom;
  const fz_matrix placement{static_cast<float>(total_w),
                            0,
                            0,
                            static_cast<float>(-total_h),
                            static_cast<float>(-m_left),
                            static_cast<float>(display_height + m_bottom)};
  if (!append_image(ctx, doc, resources, content, bytes, placement, error_buf,
                    error_size)) {
    failed = true;
  }
}

void append_page_overlays(fz_context* ctx, pdf_document* doc,
                          pdf_obj* resources, fz_buffer* content,
                          const BookExportPage& page, fz_matrix outer,
                          double display_width, double display_height,
                          const std::string& overlay_bytes,
                          const StrokeRenderPlan& stroke_plan,
                          CancelState* cancel, bool& overlay_failed,
                          char* overlay_error, size_t overlay_error_size) {
  if (cancel && cancel->check()) {
    fz_throw(ctx, FZ_ERROR_GENERIC, "export cancelled");
  }
  fz_append_string(ctx, content, "q\n");
  append_matrix(ctx, content, outer);
  if (page.overlayBelowInk) {
    append_overlay_image(ctx, doc, resources, content, page, display_width,
                         display_height, overlay_bytes, overlay_failed,
                         overlay_error, overlay_error_size);
    append_strokes(ctx, doc, resources, content, page.strokes, stroke_plan,
                   cancel);
  } else {
    append_strokes(ctx, doc, resources, content, page.strokes, stroke_plan,
                   cancel);
    append_overlay_image(ctx, doc, resources, content, page, display_width,
                         display_height, overlay_bytes, overlay_failed,
                         overlay_error, overlay_error_size);
  }
  if (cancel && cancel->check()) {
    fz_throw(ctx, FZ_ERROR_GENERIC, "export cancelled");
  }
  fz_append_string(ctx, content, "Q\n");
}

void copy_page_attributes(fz_context* ctx, pdf_document* output,
                          pdf_obj* source_page, pdf_obj* target_page) {
  static pdf_obj* const kBoxes[] = {
      PDF_NAME(MediaBox), PDF_NAME(CropBox),  PDF_NAME(BleedBox),
      PDF_NAME(TrimBox),  PDF_NAME(ArtBox),
  };
  for (pdf_obj* key : kBoxes) {
    pdf_obj* value = pdf_dict_get_inheritable(ctx, source_page, key);
    if (value) {
      pdf_dict_put_rect(ctx, target_page, key, pdf_to_rect(ctx, value));
    }
  }
  const int rotate =
      pdf_dict_get_inheritable_int(ctx, source_page, PDF_NAME(Rotate));
  if (rotate != 0) {
    pdf_dict_put_int(ctx, target_page, PDF_NAME(Rotate), rotate);
  }
  const float user_unit =
      pdf_dict_get_inheritable_real(ctx, source_page, PDF_NAME(UserUnit));
  if (user_unit > 0 && std::abs(user_unit - 1.0f) > 0.00001f) {
    pdf_dict_put_real(ctx, target_page, PDF_NAME(UserUnit), user_unit);
  }
  // Page-level transparency groups affect blending of the flattened content.
  pdf_obj* group = pdf_dict_get(ctx, source_page, PDF_NAME(Group));
  if (group) {
    pdf_dict_put_drop(ctx, target_page, PDF_NAME(Group),
                      pdf_graft_object(ctx, output, group));
  }
}

}  // namespace

BookExportResult build_book_pdf(const BookExportRequest& request) {
  BookExportResult result;
  const int total = static_cast<int>(request.pages.size());
  if (total <= 0) {
    result.error = "没有可导出的页面";
    return result;
  }
  if (export_cancel_requested(request.cancelPath)) {
    result.cancelled = true;
    return result;
  }

  constexpr size_t kExportStoreBytes = 48ull * 1024ull * 1024ull;
  fz_context* ctx = fz_new_context(nullptr, meowo_mupdf_locks(), kExportStoreBytes);
  if (!ctx) {
    result.error = "无法创建 MuPDF 上下文";
    return result;
  }

  fz_document* source_doc = nullptr;
  pdf_document* source_pdf = nullptr;
  pdf_document* output = nullptr;
  pdf_graft_map* graft_map = nullptr;
  const bool is_epub_source = (request.sourceFormat == "epub");
  bool source_usable = !request.sourcePath.empty();
  const char* source_error_code = nullptr;
  char source_error_detail[512] = {};
  if (request.sourceEncrypted && request.password.empty()) {
    source_usable = false;
    source_error_code = kFallbackEncryptedNoPassword;
  }

  // RAII cleanup for MuPDF objects, including C++ exception paths (bad_alloc)
  // that can escape a per-page try block.
  struct ExportCleanup {
    fz_context* ctx = nullptr;
    fz_document** source_doc = nullptr;
    pdf_graft_map** graft_map = nullptr;
    pdf_document** output = nullptr;
    ExportCleanup(fz_context* context, fz_document** source,
                  pdf_graft_map** gm, pdf_document** out)
        : ctx(context), source_doc(source), graft_map(gm), output(out) {}
    ~ExportCleanup() {
      if (!ctx) return;
      if (graft_map && *graft_map) {
        pdf_drop_graft_map(ctx, *graft_map);
        *graft_map = nullptr;
      }
      if (output && *output) {
        pdf_drop_document(ctx, *output);
        *output = nullptr;
      }
      if (source_doc && *source_doc) {
        fz_drop_document(ctx, *source_doc);
        *source_doc = nullptr;
      }
      fz_drop_context(ctx);
    }
  } cleanup(ctx, &source_doc, &graft_map, &output);

  fz_var(source_doc);
  fz_var(source_pdf);
  fz_var(output);
  fz_var(graft_map);
  fz_var(source_usable);
  fz_var(source_error_code);

  bool handlers_ok = false;
  fz_var(handlers_ok);
  fz_try(ctx) {
    fz_register_document_handlers(ctx);
    install_meowo_system_fonts(ctx);
    handlers_ok = true;
  }
  fz_catch(ctx) {
    copy_caught_message(ctx, result.error);
    result.ok = false;
  }
  if (!handlers_ok) {
    if (result.error.empty()) {
      set_error_text(result.error, "Unable to initialize PDF library");
    }
    return result;
  }

  bool needs_source = false;
  for (const auto& page : request.pages) {
    if (!page.notePage && !page.forceFallback && page.sourceIndex >= 0) {
      needs_source = true;
      break;
    }
  }
  if (!needs_source) source_usable = false;

  if (source_usable) {
    fz_try(ctx) {
      const char* magic = is_epub_source ? "book.epub" : "book.pdf";
      fz_stream* stm = fz_open_file(ctx, request.sourcePath.c_str());
      if (!stm) fz_throw(ctx, FZ_ERROR_SYSTEM, "Unable to open source file");
      fz_try(ctx) {
        source_doc = fz_open_document_with_stream(ctx, magic, stm);
      }
      fz_always(ctx) { fz_drop_stream(ctx, stm); }
      fz_catch(ctx) { fz_rethrow(ctx); }

      if (!source_doc) {
        source_usable = false;
        source_error_code = kFallbackSourceOpenFailed;
      } else if (fz_needs_password(ctx, source_doc) &&
                 (request.password.empty() ||
                  !fz_authenticate_password(ctx, source_doc,
                                            request.password.c_str()))) {
        source_usable = false;
        source_error_code = kFallbackEncryptedNoPassword;
        fz_drop_document(ctx, source_doc);
        source_doc = nullptr;
        source_pdf = nullptr;
      } else if (is_epub_source) {
        fz_layout_document(ctx, source_doc, 595.276f, 841.89f, 12.0f);
        source_pdf = nullptr;
      } else {
        source_pdf = pdf_specifics(ctx, source_doc);
        if (!source_pdf) {
          source_usable = false;
          source_error_code = kFallbackSourceNotPdf;
          fz_drop_document(ctx, source_doc);
          source_doc = nullptr;
        }
      }
    }
    fz_catch(ctx) {
      if (source_doc) {
        fz_drop_document(ctx, source_doc);
        source_doc = nullptr;
      }
      source_pdf = nullptr;
      source_usable = false;
      source_error_code = kFallbackSourceOpenFailed;
      copy_caught_message_into(ctx, source_error_detail,
                               sizeof(source_error_detail));
    }
  }

  fz_try(ctx) {
    output = pdf_create_document(ctx);
    if (!output) fz_throw(ctx, FZ_ERROR_ARGUMENT, "无法创建 PDF 写入器");
    if (source_usable && source_pdf && request.preserveTextLayer) {
      graft_map = pdf_new_graft_map(ctx, output);
    }
  }
  fz_catch(ctx) {
    copy_caught_message(ctx, result.error);
    if (result.error.empty()) {
      set_error_text(result.error, "Unable to create PDF writer");
    }
    result.ok = false;
    return result;
  }

  write_progress(request.progressPath, "exporting", 0, total, 0);

  const std::string source_error =
      source_error_code ? std::string(source_error_code) : std::string();
  const std::string source_detail(source_error_detail);

  CancelState cancel_state;
  cancel_state.cancel_path = &request.cancelPath;

  int i = 0;
  fz_var(i);
  for (i = 0; i < total; ++i) {
    if (cancel_state.check() || export_cancel_requested(request.cancelPath)) {
      cancel_state.requested = true;
      result.cancelled = true;
      break;
    }
    const BookExportPage* page_ptr = &request.pages[static_cast<size_t>(i)];
    fz_var(page_ptr);
    const BookExportPage& page = *page_ptr;
    bool fallback = page.forceFallback || page.notePage ||
                    !source_usable || page.sourceIndex < 0;
    std::string fallback_reason = page.fallbackReason;
    std::string fallback_detail = page.fallbackDetail;
    if (!page.notePage && page.sourceIndex < 0 && fallback_reason.empty()) {
      fallback_reason = kFallbackSourceUnavailable;
    }
    if (!page.notePage && !source_usable && fallback_reason.empty()) {
      fallback_reason = source_error.empty() ? kFallbackSourceUnavailable
                                             : source_error;
    }
    if (!page.notePage && page.forceFallback && fallback_reason.empty()) {
      fallback_reason = kFallbackSourceUnavailable;
    }
    if (fallback_detail.empty() && !page.notePage && !source_usable &&
        !source_detail.empty() && fallback_reason == source_error) {
      fallback_detail = source_detail;
    }

    std::string overlay_bytes;
    std::string overlay_warning;
    prepare_overlay(page, overlay_bytes, overlay_warning);
    if (!overlay_warning.empty()) {
      result.warnings.push_back(overlay_warning);
    }
    const StrokeRenderPlan stroke_plan =
        plan_strokes(page.strokes, request.studyTapeMode);

    bool overlay_failed = false;
    char overlay_error[512] = {};
    fz_var(overlay_failed);

    bool inserted = false;
    fz_var(inserted);

    if (!fallback && is_epub_source) {
      // Vector EPUB source page via MuPDF pdf_new_pdf_device (crisp vector text!).
      fz_page* epub_page = nullptr;
      pdf_obj* resources = nullptr;
      fz_buffer* content = nullptr;
      fz_device* pdf_device = nullptr;
      pdf_obj* page_obj = nullptr;
      pdf_obj* page_ref = nullptr;
      char epub_err[512] = {};
      fz_var(epub_page);
      fz_var(resources);
      fz_var(content);
      fz_var(pdf_device);
      fz_var(page_obj);
      fz_var(page_ref);

      fz_try(ctx) {
        epub_page = fz_load_page(ctx, source_doc, page.sourceIndex);
        if (!epub_page) fz_throw(ctx, FZ_ERROR_ARGUMENT, "无法加载 EPUB 页面");
        const fz_rect bounds = fz_bound_page(ctx, epub_page);
        const double pw = std::max(1.0, static_cast<double>(bounds.x1 - bounds.x0));
        const double ph = std::max(1.0, static_cast<double>(bounds.y1 - bounds.y0));
        const double ml = std::max(0.0, page.marginLeft);
        const double mt = std::max(0.0, page.marginTop);
        const double mr = std::max(0.0, page.marginRight);
        const double mb = std::max(0.0, page.marginBottom);
        const double ew = pw + ml + mr;
        const double eh = ph + mt + mb;
        const fz_matrix flip = fz_concat(
            fz_scale(1.0f, -1.0f),
            fz_translate(static_cast<float>(ml), static_cast<float>(ph + mb)));

        resources = pdf_new_dict(ctx, output, 4);
        content = fz_new_buffer(ctx, 4096);
        fz_append_string(ctx, content, "q\n");
        pdf_device = pdf_new_pdf_device(ctx, output, flip, resources, content);
        fz_run_page(ctx, epub_page, pdf_device, fz_identity, nullptr);
        fz_close_device(ctx, pdf_device);
        fz_drop_device(ctx, pdf_device);
        pdf_device = nullptr;
        fz_append_string(ctx, content, "Q\n");

        const double doc_w = page.width > 0 ? page.width : pw;
        const double doc_h = page.height > 0 ? page.height : ph;
        const fz_matrix outer = fz_concat(
            fz_scale(static_cast<float>(pw / doc_w),
                     static_cast<float>(ph / doc_h)),
            flip);
        append_page_overlays(ctx, output, resources, content, page, outer,
                             doc_w, doc_h, overlay_bytes, stroke_plan,
                             &cancel_state, overlay_failed, overlay_error,
                             sizeof(overlay_error));

        page_obj = pdf_new_dict(ctx, output, 6);
        pdf_dict_put(ctx, page_obj, PDF_NAME(Type), PDF_NAME(Page));
        pdf_dict_put_rect(ctx, page_obj, PDF_NAME(MediaBox),
                          fz_make_rect(0, 0, static_cast<float>(ew),
                                       static_cast<float>(eh)));
        pdf_dict_put(ctx, page_obj, PDF_NAME(Resources), resources);
        pdf_dict_put_drop(ctx, page_obj, PDF_NAME(Contents),
                          pdf_add_stream(ctx, output, content, nullptr, 1));
        page_ref = pdf_add_object(ctx, output, page_obj);
        pdf_insert_page(ctx, output, -1, page_ref);
        inserted = true;
      }
      fz_always(ctx) {
        if (pdf_device) fz_drop_device(ctx, pdf_device);
        if (content) fz_drop_buffer(ctx, content);
        if (resources) pdf_drop_obj(ctx, resources);
        if (page_ref) pdf_drop_obj(ctx, page_ref);
        if (page_obj) pdf_drop_obj(ctx, page_obj);
        if (epub_page) fz_drop_page(ctx, epub_page);
      }
      fz_catch(ctx) {
        copy_caught_message_into(ctx, epub_err, sizeof(epub_err));
      }
      if (inserted) {
        result.vectorPages.push_back(page.pageNumber);
        result.exportedPages.push_back(page.pageNumber);
        write_progress(request.progressPath, "exporting", i + 1, total,
                       page.pageNumber);
        continue;
      }
      fallback = true;
      fallback_reason = kFallbackVectorFailed;
      fallback_detail.assign(epub_err);
    }

    if (!fallback && graft_map != nullptr && source_pdf != nullptr) {
      // Lossless PDF grafting via pdf_graft_mapped_page:
      // 100% preserves original fonts, selectable text layer, vector graphics,
      // and hyperlinks, then overlays user vector ink + overlay PNG inside an
      // isolated Form XObject (/FmMeowoAnn) so resource names never collide!
      fz_page* source_page = nullptr;
      pdf_obj* ann_res = nullptr;
      fz_buffer* ann_content = nullptr;
      pdf_obj* form_dict = nullptr;
      pdf_obj* form_ref = nullptr;
      fz_buffer* draw_cmd = nullptr;
      pdf_obj* draw_stream_ref = nullptr;
      fz_buffer* q_open = nullptr;
      fz_buffer* q_close = nullptr;
      pdf_obj* q_open_ref = nullptr;
      pdf_obj* q_close_ref = nullptr;
      pdf_obj* new_arr = nullptr;
      int out_page_idx = -1;
      bool page_grafted = false;
      char graft_err[512] = {};
      fz_var(source_page);
      fz_var(ann_res);
      fz_var(ann_content);
      fz_var(form_dict);
      fz_var(form_ref);
      fz_var(draw_cmd);
      fz_var(draw_stream_ref);
      fz_var(q_open);
      fz_var(q_close);
      fz_var(q_open_ref);
      fz_var(q_close_ref);
      fz_var(new_arr);
      fz_var(out_page_idx);
      fz_var(page_grafted);

      fz_try(ctx) {
        source_page = fz_load_page(ctx, source_doc, page.sourceIndex);
        if (!source_page) fz_throw(ctx, FZ_ERROR_ARGUMENT, "无法加载源页面");
        pdf_page* src_pdf_page = pdf_page_from_fz_page(ctx, source_page);
        if (!src_pdf_page) fz_throw(ctx, FZ_ERROR_ARGUMENT, "源页面不是 PDF");
        const fz_rect display_bounds = fz_bound_page(ctx, source_page);
        fz_rect crop_box = fz_empty_rect;
        fz_matrix page_ctm = fz_identity;
        pdf_page_transform(ctx, src_pdf_page, &crop_box, &page_ctm);
        const fz_matrix inverse = fz_invert_matrix(page_ctm);

        out_page_idx = pdf_count_pages(ctx, output);
        pdf_graft_mapped_page(ctx, graft_map, -1, source_pdf, page.sourceIndex);
        page_grafted = true;
        pdf_obj* dst_page = pdf_lookup_page_obj(ctx, output, out_page_idx);
        if (!dst_page) fz_throw(ctx, FZ_ERROR_ARGUMENT, "嫁接页面读取失败");
        // Preserve source page /Annots (hyperlinks & visible annotations) when
        // grafting!
        pdf_obj* src_page_obj =
            pdf_lookup_page_obj(ctx, source_pdf, page.sourceIndex);
        if (src_page_obj) {
          pdf_obj* src_annots =
              pdf_dict_get(ctx, src_page_obj, PDF_NAME(Annots));
          if (src_annots && !pdf_dict_get(ctx, dst_page, PDF_NAME(Annots))) {
            pdf_obj* grafted_annots =
                pdf_graft_mapped_object(ctx, graft_map, src_annots);
            if (grafted_annots) {
              pdf_dict_put_drop(ctx, dst_page, PDF_NAME(Annots),
                                grafted_annots);
            }
          }
        }

        const double page_width =
            page.width > 0 ? page.width : display_bounds.x1 - display_bounds.x0;
        const double page_height =
            page.height > 0 ? page.height : display_bounds.y1 - display_bounds.y0;
        const double sx =
            page_width > 0
                ? (display_bounds.x1 - display_bounds.x0) / page_width
                : 1.0;
        const double sy =
            page_height > 0
                ? (display_bounds.y1 - display_bounds.y0) / page_height
                : 1.0;

        fz_rect form_bbox = fz_transform_rect(display_bounds, inverse);
        if (page.marginTop > 0.0 || page.marginRight > 0.0 ||
            page.marginBottom > 0.0 || page.marginLeft > 0.0) {
          const fz_rect expanded_display = fz_make_rect(
              static_cast<float>(display_bounds.x0 - page.marginLeft * sx),
              static_cast<float>(display_bounds.y0 - page.marginTop * sy),
              static_cast<float>(display_bounds.x1 + page.marginRight * sx),
              static_cast<float>(display_bounds.y1 + page.marginBottom * sy));
          form_bbox = fz_transform_rect(expanded_display, inverse);
          pdf_dict_put_rect(ctx, dst_page, PDF_NAME(MediaBox), form_bbox);
          pdf_dict_put_rect(ctx, dst_page, PDF_NAME(CropBox), form_bbox);
          pdf_dict_del(ctx, dst_page, PDF_NAME(BleedBox));
          pdf_dict_del(ctx, dst_page, PDF_NAME(TrimBox));
          pdf_dict_del(ctx, dst_page, PDF_NAME(ArtBox));
        }

        const bool has_annotations =
            !overlay_bytes.empty() || !stroke_plan.strokes.empty();
        if (has_annotations) {
          ann_res = pdf_new_dict(ctx, output, 4);
          ann_content = fz_new_buffer(ctx, 2048);
          const fz_matrix outer = fz_concat(
              inverse, fz_scale(static_cast<float>(sx), static_cast<float>(sy)));
          append_page_overlays(ctx, output, ann_res, ann_content, page, outer,
                               page_width, page_height, overlay_bytes,
                               stroke_plan, &cancel_state, overlay_failed,
                               overlay_error, sizeof(overlay_error));

          form_dict = pdf_new_dict(ctx, output, 6);
          pdf_dict_put(ctx, form_dict, PDF_NAME(Type), PDF_NAME(XObject));
          pdf_dict_put(ctx, form_dict, PDF_NAME(Subtype), PDF_NAME(Form));
          pdf_dict_put_rect(ctx, form_dict, PDF_NAME(BBox), form_bbox);
          pdf_dict_put(ctx, form_dict, PDF_NAME(Resources), ann_res);
          form_ref = pdf_add_stream(ctx, output, ann_content, form_dict, 1);

          // Register /FmMeowoAnn in page's /Resources/XObject.
          pdf_obj* page_res = pdf_dict_get(ctx, dst_page, PDF_NAME(Resources));
          if (!pdf_is_dict(ctx, page_res)) {
            page_res = pdf_dict_put_dict(ctx, dst_page, PDF_NAME(Resources), 2);
          }
          pdf_obj* xobjs = pdf_dict_get(ctx, page_res, PDF_NAME(XObject));
          if (!pdf_is_dict(ctx, xobjs)) {
            xobjs = pdf_dict_put_dict(ctx, page_res, PDF_NAME(XObject), 2);
          }
          pdf_dict_puts(ctx, xobjs, "FmMeowoAnn", form_ref);

          // Wrap existing contents in q ... Q and paint /FmMeowoAnn on top.
          draw_cmd = fz_new_buffer(ctx, 64);
          fz_append_string(ctx, draw_cmd, "\nq\n/FmMeowoAnn Do\nQ\n");
          draw_stream_ref = pdf_add_stream(ctx, output, draw_cmd, nullptr, 1);

          pdf_obj* existing_contents =
              pdf_dict_get(ctx, dst_page, PDF_NAME(Contents));
          q_open = fz_new_buffer(ctx, 8);
          fz_append_string(ctx, q_open, "q\n");
          q_open_ref = pdf_add_stream(ctx, output, q_open, nullptr, 0);
          fz_drop_buffer(ctx, q_open);
          q_open = nullptr;
          q_close = fz_new_buffer(ctx, 8);
          fz_append_string(ctx, q_close, "\nQ\n");
          q_close_ref = pdf_add_stream(ctx, output, q_close, nullptr, 0);
          fz_drop_buffer(ctx, q_close);
          q_close = nullptr;

          new_arr = pdf_new_array(ctx, output, 4);
          pdf_array_push(ctx, new_arr, q_open_ref);
          if (pdf_is_array(ctx, existing_contents)) {
            const int len = pdf_array_len(ctx, existing_contents);
            for (int k = 0; k < len; ++k) {
              pdf_array_push(ctx, new_arr,
                             pdf_array_get(ctx, existing_contents, k));
            }
          } else if (existing_contents) {
            pdf_array_push(ctx, new_arr, existing_contents);
          }
          pdf_array_push(ctx, new_arr, q_close_ref);
          pdf_array_push(ctx, new_arr, draw_stream_ref);
          pdf_dict_put(ctx, dst_page, PDF_NAME(Contents), new_arr);
        }
        inserted = true;
      }
      fz_always(ctx) {
        if (q_close) fz_drop_buffer(ctx, q_close);
        if (q_open) fz_drop_buffer(ctx, q_open);
        if (new_arr) pdf_drop_obj(ctx, new_arr);
        if (q_close_ref) pdf_drop_obj(ctx, q_close_ref);
        if (q_open_ref) pdf_drop_obj(ctx, q_open_ref);
        if (draw_stream_ref) pdf_drop_obj(ctx, draw_stream_ref);
        if (draw_cmd) fz_drop_buffer(ctx, draw_cmd);
        if (form_ref) pdf_drop_obj(ctx, form_ref);
        if (form_dict) pdf_drop_obj(ctx, form_dict);
        if (ann_content) fz_drop_buffer(ctx, ann_content);
        if (ann_res) pdf_drop_obj(ctx, ann_res);
        if (source_page) fz_drop_page(ctx, source_page);
      }
      fz_catch(ctx) {
        if (page_grafted && out_page_idx >= 0) {
          fz_try(ctx) {
            if (out_page_idx < pdf_count_pages(ctx, output)) {
              pdf_delete_page(ctx, output, out_page_idx);
            }
          }
          fz_catch(ctx) { fz_ignore_error(ctx); }
        }
        copy_caught_message_into(ctx, graft_err, sizeof(graft_err));
      }

      if (cancel_state.requested || cancel_requested(request.cancelPath)) {
        cancel_state.requested = true;
        result.cancelled = true;
        break;
      }
      if (inserted) {
        result.vectorPages.push_back(page.pageNumber);
        result.exportedPages.push_back(page.pageNumber);
        if (overlay_failed) {
          result.warnings.push_back(
              "第 " + std::to_string(page.pageNumber) +
              " 页文字/图片叠加层无法嵌入: " + overlay_error);
        }
        write_progress(request.progressPath, "exporting", i + 1, total,
                       page.pageNumber);
        continue;
      }
      // If grafting failed for any esoteric PDF, fall through to vector replay.
    }

    if (!fallback) {
      // Build the vector source page. The page is only inserted after every
      // step succeeds so a failure can be replaced by the PNG fallback.
      fz_page* source_page = nullptr;
      pdf_obj* resources = nullptr;
      fz_buffer* source_content = nullptr;
      fz_buffer* content = nullptr;
      fz_device* pdf_device = nullptr;
      fz_device* flatten = nullptr;
      pdf_obj* output_page = nullptr;
      pdf_obj* output_ref = nullptr;
      fz_matrix page_ctm = fz_identity;
      fz_rect display_bounds = fz_empty_rect;
      bool unsupported = false;
      char vector_error[512] = {};
      fz_var(source_page);
      fz_var(resources);
      fz_var(source_content);
      fz_var(content);
      fz_var(pdf_device);
      fz_var(flatten);
      fz_var(output_page);
      fz_var(output_ref);
      fz_var(page_ctm);
      fz_var(display_bounds);
      fz_var(unsupported);

      fz_try(ctx) {
        source_page = fz_load_page(ctx, source_doc, page.sourceIndex);
        if (!source_page) fz_throw(ctx, FZ_ERROR_ARGUMENT, "无法加载源页面");
        pdf_page* source_pdf_page = pdf_page_from_fz_page(ctx, source_page);
        if (!source_pdf_page) fz_throw(ctx, FZ_ERROR_ARGUMENT, "源页面不是 PDF");
        display_bounds = fz_bound_page(ctx, source_page);
        fz_rect crop_box = fz_empty_rect;
        pdf_page_transform(ctx, source_pdf_page, &crop_box, &page_ctm);
        if (!std::isfinite(display_bounds.x0) ||
            !std::isfinite(display_bounds.y0) ||
            !std::isfinite(display_bounds.x1) ||
            !std::isfinite(display_bounds.y1) ||
            !(display_bounds.x1 > display_bounds.x0) ||
            !(display_bounds.y1 > display_bounds.y0)) {
          fz_throw(ctx, FZ_ERROR_ARGUMENT, "源页面尺寸无效");
        }
        const fz_matrix inverse = fz_invert_matrix(page_ctm);
        resources = pdf_new_dict(ctx, output, 4);
        source_content = fz_new_buffer(ctx, 4096);
        pdf_device =
            pdf_new_pdf_device(ctx, output, inverse, resources, source_content);
        flatten = new_flatten_device(ctx, pdf_device, &cancel_state,
                                     request.preserveTextLayer);
        // fz_run_page includes contents + annotation/widget appearances, just
        // like PNG import and SVG rendering; flattening turns all of them into
        // static page content instead of dropping visible annotations/forms.
        fz_run_page(ctx, source_page, flatten, fz_identity, nullptr);
        fz_close_device(ctx, flatten);
        unsupported = flatten_cast(flatten)->unsupported;
        // FlattenDevice keeps its own reference to pdf_device; drop both
        // references (or the original pdf_device ref leaks with its buffers).
        fz_drop_device(ctx, flatten);
        flatten = nullptr;
        fz_drop_device(ctx, pdf_device);
        pdf_device = nullptr;
        if (unsupported) {
          fz_throw(ctx, FZ_ERROR_ARGUMENT,
                   "页面包含无法转为轮廓的文字，已回退位图");
        }

        // pdf_new_pdf_device baked the inverse page CTM into source_content.
        // Source content can contain its own q/Q pairs (and the crop-box clip
        // always does), so the graphics state after replay is not guaranteed
        // to still carry the page CTM. Isolate the replay in q/Q so overlays
        // start from a known identity CTM; otherwise the overlay transform
        // applies the page inverse twice and rotated pages render inverted.
        content = fz_new_buffer(ctx, 4096);
        fz_append_string(ctx, content, "q\n");
        fz_append_buffer(ctx, content, source_content);
        fz_append_string(ctx, content, "Q\n");

        const double page_width =
            page.width > 0 ? page.width : display_bounds.x1 - display_bounds.x0;
        const double page_height = page.height > 0
                                       ? page.height
                                       : display_bounds.y1 - display_bounds.y0;
        const double sx =
            page_width > 0
                ? (display_bounds.x1 - display_bounds.x0) / page_width
                : 1.0;
        const double sy =
            page_height > 0
                ? (display_bounds.y1 - display_bounds.y0) / page_height
                : 1.0;
        const fz_matrix outer =
            fz_concat(inverse, fz_scale(static_cast<float>(sx),
                                        static_cast<float>(sy)));
        // content now starts from an identity CTM (the source replay above is
        // wrapped in q/Q), so outer maps display coordinates to PDF user
        // space exactly once for both strokes and the overlay image.
        append_page_overlays(ctx, output, resources, content, page, outer,
                             page_width, page_height,
                             overlay_bytes, stroke_plan, &cancel_state,
                             overlay_failed, overlay_error,
                             sizeof(overlay_error));

        pdf_obj* source_page_obj =
            pdf_lookup_page_obj(ctx, source_pdf, page.sourceIndex);
        if (!source_page_obj) {
          fz_throw(ctx, FZ_ERROR_ARGUMENT, "无法读取源页面对象");
        }
        output_page = pdf_new_dict(ctx, output, 8);
        pdf_dict_put(ctx, output_page, PDF_NAME(Type), PDF_NAME(Page));
        copy_page_attributes(ctx, output, source_page_obj, output_page);
        if (page.marginTop > 0.0 || page.marginRight > 0.0 ||
            page.marginBottom > 0.0 || page.marginLeft > 0.0) {
          const fz_rect expanded_display = fz_make_rect(
              static_cast<float>(display_bounds.x0 - page.marginLeft * sx),
              static_cast<float>(display_bounds.y0 - page.marginTop * sy),
              static_cast<float>(display_bounds.x1 + page.marginRight * sx),
              static_cast<float>(display_bounds.y1 + page.marginBottom * sy));
          const fz_rect expanded_pdf =
              fz_transform_rect(expanded_display, inverse);
          pdf_dict_put_rect(ctx, output_page, PDF_NAME(MediaBox), expanded_pdf);
          pdf_dict_put_rect(ctx, output_page, PDF_NAME(CropBox), expanded_pdf);
          pdf_dict_del(ctx, output_page, PDF_NAME(BleedBox));
          pdf_dict_del(ctx, output_page, PDF_NAME(TrimBox));
          pdf_dict_del(ctx, output_page, PDF_NAME(ArtBox));
        }
        pdf_dict_put(ctx, output_page, PDF_NAME(Resources), resources);
        pdf_dict_put_drop(ctx, output_page, PDF_NAME(Contents),
                          pdf_add_stream(ctx, output, content, nullptr, 1));
        output_ref = pdf_add_object(ctx, output, output_page);
        pdf_insert_page(ctx, output, -1, output_ref);
        inserted = true;
      }
      fz_always(ctx) {
        if (flatten) {
          fz_drop_device(ctx, flatten);
          flatten = nullptr;
        }
        if (pdf_device) {
          fz_drop_device(ctx, pdf_device);
          pdf_device = nullptr;
        }
        if (content) fz_drop_buffer(ctx, content);
        if (source_content) fz_drop_buffer(ctx, source_content);
        if (resources) pdf_drop_obj(ctx, resources);
        if (output_ref) pdf_drop_obj(ctx, output_ref);
        if (output_page) pdf_drop_obj(ctx, output_page);
        if (source_page) fz_drop_page(ctx, source_page);
      }
      fz_catch(ctx) {
        if (!cancel_state.requested &&
            cancel_requested(request.cancelPath)) {
          cancel_state.requested = true;
        }
        if (!cancel_state.requested) {
          copy_caught_message_into(ctx, vector_error, sizeof(vector_error));
        }
      }

      if (cancel_state.requested || cancel_requested(request.cancelPath)) {
        cancel_state.requested = true;
        result.cancelled = true;
        break;
      }
      if (inserted) {
        result.vectorPages.push_back(page.pageNumber);
        result.exportedPages.push_back(page.pageNumber);
        if (overlay_failed) {
          result.warnings.push_back(
              "第 " + std::to_string(page.pageNumber) +
              " 页文字/图片叠加层无法嵌入: " + overlay_error);
        }
        write_progress(request.progressPath, "exporting", i + 1, total,
                       page.pageNumber);
        continue;
      }
      fallback = true;
      fallback_reason = kFallbackVectorFailed;
      fallback_detail.assign(vector_error);
    }

    overlay_failed = false;
    overlay_error[0] = '\0';

    std::string fallback_png;
    std::string fallback_png_detail;
    if (!page.notePage && page.loadFallbackPng) {
      try {
        fallback_png = page.loadFallbackPng();
      } catch (const std::exception& e) {
        try {
          fallback_png_detail = e.what();
        } catch (...) {
        }
      } catch (...) {
      }
    }
    const bool has_fallback_png =
        !page.notePage && static_cast<bool>(page.loadFallbackPng);
    if (has_fallback_png && fallback_png.empty()) {
      fallback_reason = kFallbackMissingBitmap;
      if (fallback_detail.empty() && !fallback_png_detail.empty()) {
        fallback_detail = fallback_png_detail;
      }
    }

    // Raster fallback (also used for note pages when no vector source exists).
    pdf_obj* resources = nullptr;
    fz_buffer* content = nullptr;
    pdf_obj* page_obj = nullptr;
    pdf_obj* ref = nullptr;
    bool page_ok = false;
    bool fallback_embed_failed = false;
    char fallback_embed_error[512] = {};
    char raster_error[512] = {};
    double display_width = page.width > 0 ? page.width : 595.276;
    double display_height = page.height > 0 ? page.height : 841.89;
    fz_var(display_width);
    fz_var(display_height);
    const double m_left = std::max(0.0, page.marginLeft);
    const double m_top = std::max(0.0, page.marginTop);
    const double m_right = std::max(0.0, page.marginRight);
    const double m_bottom = std::max(0.0, page.marginBottom);
    const double expanded_width = display_width + m_left + m_right;
    const double expanded_height = display_height + m_top + m_bottom;
    fz_var(resources);
    fz_var(content);
    fz_var(page_obj);
    fz_var(ref);
    fz_var(page_ok);
    fz_var(fallback_embed_failed);
    const double sx = page.width > 0 ? display_width / page.width : 1.0;
    const double sy = page.height > 0 ? display_height / page.height : 1.0;
    // Display coordinates use a top-left origin; PDF page space uses a
    // bottom-left origin. Origin-invariant margins expand the page box around
    // [0, W] x [0, H] by translating the flipped origin by (m_left, H + m_bottom).
    const fz_matrix flip = fz_concat(
        fz_scale(1.0f, -1.0f),
        fz_translate(static_cast<float>(m_left),
                     static_cast<float>(display_height + m_bottom)));
    const fz_matrix outer =
        fz_concat(fz_scale(static_cast<float>(sx), static_cast<float>(sy)),
                  flip);

    fz_try(ctx) {
      resources = pdf_new_dict(ctx, output, 4);
      content = fz_new_buffer(ctx, 4096);
      if (!page.notePage && !fallback_png.empty()) {
        const fz_matrix placement{static_cast<float>(display_width),
                                  0,
                                  0,
                                  static_cast<float>(display_height),
                                  static_cast<float>(m_left),
                                  static_cast<float>(m_bottom)};
        if (!append_image(ctx, output, resources, content, fallback_png,
                          placement, fallback_embed_error,
                          sizeof(fallback_embed_error))) {
          fallback_embed_failed = true;
        }
      }
      append_page_overlays(ctx, output, resources, content, page, outer,
                           display_width, display_height, overlay_bytes,
                           stroke_plan, &cancel_state, overlay_failed,
                           overlay_error, sizeof(overlay_error));
      page_obj = pdf_new_dict(ctx, output, 6);
      pdf_dict_put(ctx, page_obj, PDF_NAME(Type), PDF_NAME(Page));
      pdf_dict_put_rect(ctx, page_obj, PDF_NAME(MediaBox),
                        fz_make_rect(0, 0, static_cast<float>(expanded_width),
                                     static_cast<float>(expanded_height)));
      pdf_dict_put(ctx, page_obj, PDF_NAME(Resources), resources);
      pdf_dict_put_drop(ctx, page_obj, PDF_NAME(Contents),
                        pdf_add_stream(ctx, output, content, nullptr, 1));
      ref = pdf_add_object(ctx, output, page_obj);
      pdf_insert_page(ctx, output, -1, ref);
      pdf_drop_obj(ctx, ref);
      ref = nullptr;
      page_ok = true;
    }
    fz_always(ctx) {
      if (ref) pdf_drop_obj(ctx, ref);
      if (page_obj) pdf_drop_obj(ctx, page_obj);
      if (content) fz_drop_buffer(ctx, content);
      if (resources) pdf_drop_obj(ctx, resources);
    }
    fz_catch(ctx) {
      if (!cancel_state.requested && cancel_requested(request.cancelPath)) {
        cancel_state.requested = true;
      }
      if (!cancel_state.requested) {
        copy_caught_message_into(ctx, raster_error, sizeof(raster_error));
      }
    }
    if (cancel_state.requested || cancel_requested(request.cancelPath)) {
      cancel_state.requested = true;
      result.cancelled = true;
      break;
    }
    if (!page_ok) {
      result.error = "第 " + std::to_string(page.pageNumber) +
                     " 页写入失败: " + raster_error;
      result.ok = false;
      break;
    }
    if (has_fallback_png && fallback_png.empty()) {
      result.warnings.push_back(
          "第 " + std::to_string(page.pageNumber) + " 页缺少 PNG 回退位图");
    }
    if (!page.notePage && !fallback_png.empty() && fallback_embed_failed) {
      result.warnings.push_back(
          "第 " + std::to_string(page.pageNumber) +
          " 页 PNG 回退位图无法嵌入: " + fallback_embed_error);
    }
    if (overlay_failed) {
      result.warnings.push_back(
          "第 " + std::to_string(page.pageNumber) +
          " 页文字/图片叠加层无法嵌入: " + overlay_error);
    }
    if (!page.notePage) {
      BookExportFallback entry;
      entry.pageNumber = page.pageNumber;
      entry.reason = fallback_reason.empty() ? kFallbackSourceUnavailable
                                             : fallback_reason;
      entry.detail = fallback_detail;
      result.fallbackPages.push_back(std::move(entry));
    }
    result.exportedPages.push_back(page.pageNumber);
    write_progress(request.progressPath, "exporting", i + 1, total,
                   page.pageNumber);
  }

  if (!result.cancelled && result.error.empty() &&
      (cancel_state.check() || export_cancel_requested(request.cancelPath))) {
    cancel_state.requested = true;
    result.cancelled = true;
  }
  if (result.cancelled) {
    write_progress(request.progressPath, "cancelled",
                   static_cast<int>(result.exportedPages.size()), total, 0);
  } else if (result.error.empty()) {
    write_progress(request.progressPath, "saving", total, total, 0);
    pdf_write_options options = pdf_default_write_options;
    options.do_compress = 1;
    options.do_garbage = 2;
    fz_try(ctx) {
      // Preserve PDF document metadata (/Info).
      pdf_obj* info = pdf_dict_get(ctx, pdf_trailer(ctx, output), PDF_NAME(Info));
      if (!pdf_is_dict(ctx, info)) {
        info = pdf_add_new_dict(ctx, output, 4);
        pdf_dict_put_drop(ctx, pdf_trailer(ctx, output), PDF_NAME(Info), info);
      }
      if (!request.title.empty()) {
        pdf_dict_put_text_string(ctx, info, PDF_NAME(Title),
                                 request.title.c_str());
      }
      if (!request.author.empty()) {
        pdf_dict_put_text_string(ctx, info, PDF_NAME(Author),
                                 request.author.c_str());
      }
      pdf_dict_put_text_string(ctx, info, PDF_NAME(Producer), "Meowo");

      // Remap source TOC/Outline to exported output page subset (avoid C++
      // containers with destructors inside fz_try/longjmp).
      if (!request.outline.empty()) {
        auto find_out_page = [&](int src_idx) -> int {
          for (size_t pi = 0; pi < request.pages.size(); ++pi) {
            const auto& pg = request.pages[pi];
            if (!pg.notePage && pg.sourceIndex == src_idx) {
              return static_cast<int>(pi);
            }
          }
          return -1;
        };
        auto build_outline = [&](auto&& self,
                                 const std::vector<MuPdfOutlineEntry>& nodes,
                                 pdf_obj* parent_ref) -> std::pair<pdf_obj*, pdf_obj*> {
          pdf_obj* first_ref = nullptr;
          pdf_obj* prev_ref = nullptr;
          for (const auto& entry : nodes) {
            const int out_idx = find_out_page(entry.pageIndex);
            pdf_obj* item = pdf_new_dict(ctx, output, 6);
            pdf_dict_put_text_string(ctx, item, PDF_NAME(Title),
                                     entry.title.c_str());
            pdf_dict_put(ctx, item, PDF_NAME(Parent), parent_ref);
            if (out_idx >= 0) {
              pdf_obj* page_ref = pdf_lookup_page_obj(ctx, output, out_idx);
              if (page_ref) {
                pdf_obj* dest = pdf_new_array(ctx, output, 2);
                pdf_array_push(ctx, dest, page_ref);
                pdf_array_push(ctx, dest, PDF_NAME(Fit));
                pdf_dict_put_drop(ctx, item, PDF_NAME(Dest), dest);
              }
            }
            pdf_obj* item_ref = pdf_add_object_drop(ctx, output, item);
            if (!entry.children.empty()) {
              auto [cfirst, clast] = self(self, entry.children, item_ref);
              if (cfirst && clast) {
                pdf_dict_put_drop(ctx, item_ref, PDF_NAME(First), cfirst);
                pdf_dict_put_drop(ctx, item_ref, PDF_NAME(Last), clast);
              } else {
                if (cfirst) pdf_drop_obj(ctx, cfirst);
                if (clast) pdf_drop_obj(ctx, clast);
              }
            }
            if (prev_ref) {
              pdf_dict_put(ctx, prev_ref, PDF_NAME(Next), item_ref);
              pdf_dict_put(ctx, item_ref, PDF_NAME(Prev), prev_ref);
              if (prev_ref != first_ref) pdf_drop_obj(ctx, prev_ref);
            } else {
              first_ref = item_ref;
            }
            prev_ref = item_ref;
          }
          if (first_ref && prev_ref && first_ref == prev_ref) {
            pdf_keep_obj(ctx, prev_ref);
          }
          return {first_ref, prev_ref};
        };
        pdf_obj* root_dict = pdf_new_dict(ctx, output, 4);
        pdf_dict_put(ctx, root_dict, PDF_NAME(Type), PDF_NAME(Outlines));
        pdf_obj* root_ref = pdf_add_object_drop(ctx, output, root_dict);
        auto [first_ref, last_ref] =
            build_outline(build_outline, request.outline, root_ref);
        if (first_ref && last_ref) {
          pdf_dict_put_drop(ctx, root_ref, PDF_NAME(First), first_ref);
          pdf_dict_put_drop(ctx, root_ref, PDF_NAME(Last), last_ref);
          pdf_obj* catalog =
              pdf_dict_get(ctx, pdf_trailer(ctx, output), PDF_NAME(Root));
          if (pdf_is_dict(ctx, catalog)) {
            pdf_dict_put(ctx, catalog, PDF_NAME(Outlines), root_ref);
          }
        } else {
          if (first_ref) pdf_drop_obj(ctx, first_ref);
          if (last_ref) pdf_drop_obj(ctx, last_ref);
        }
        pdf_drop_obj(ctx, root_ref);
      }

      pdf_save_document(ctx, output, request.targetPath.c_str(), &options);
      result.ok = true;
    }
    fz_catch(ctx) {
      set_error_prefixed(ctx, result.error, "保存 PDF 失败: ");
      result.ok = false;
    }
    if (result.ok) {
      if (export_cancel_requested(request.cancelPath) ||
          cancel_state.check()) {
        cancel_state.requested = true;
        std::error_code ec;
        fs::remove(request.targetPath, ec);
        result.ok = false;
        result.cancelled = true;
        result.outputBytes = 0;
        write_progress(request.progressPath, "cancelled",
                       static_cast<int>(result.exportedPages.size()), total, 0);
      } else {
        std::error_code ec;
        result.outputBytes = fs::file_size(request.targetPath, ec);
        if (ec) result.outputBytes = 0;
        write_progress(request.progressPath, "done", total, total, 0);
      }
    }
  }

  return result;
}

}  // namespace meowo
