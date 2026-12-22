#pragma once

#include <mupdf/fitz.h>

namespace meowo {

// Returns process-wide recursive mutex locks for thread-safe concurrent MuPDF
// contexts across Dart isolates (render worker, DB indexer, export).
fz_locks_context* meowo_mupdf_locks();

// Installs on-demand system font loading hooks on `ctx` (Android /system/fonts
// and Linux /usr/share/fonts) so CJK, serif/sans/mono, and non-Latin glyphs
// resolve from OS fonts without bundling multi-10MB fallback fonts in the
// native binary.
void install_meowo_system_fonts(fz_context* ctx);

}  // namespace meowo
