#include "mupdf_import.h"

#include "common/util.h"
#include "mupdf_sysfont.h"

#include <mupdf/fitz.h>
#include <mupdf/pdf.h>

#include <algorithm>
#include <cmath>
#include <cstring>

namespace meowo {

namespace {

constexpr size_t kImportStoreBytes = 32ull * 1024ull * 1024ull;
constexpr double kDefaultEpubWidth = 595.276;
constexpr double kDefaultEpubHeight = 841.89;
constexpr double kDefaultEpubFontSize = 12.0;

std::string lookup_metadata(fz_context* ctx, fz_document* doc,
                            const char* key) {
  char buf[1024] = {};
  int n = 0;
  fz_var(n);
  fz_try(ctx) { n = fz_lookup_metadata(ctx, doc, key, buf, sizeof(buf)); }
  fz_catch(ctx) {
    fz_ignore_error(ctx);
    return {};
  }
  if (n <= 0) return {};
  return sanitize_utf8_bounded(buf, sizeof(buf) - 1);
}

const char* magic_for_hint(const std::string& mimeHint,
                           const std::string& sourcePath) {
  if (mimeHint == "application/epub+zip" || mimeHint == "epub") {
    return "book.epub";
  }
  if (mimeHint == "application/pdf" || mimeHint == "pdf") {
    return "book.pdf";
  }
  if (sourcePath.size() >= 5) {
    std::string tail = sourcePath.substr(sourcePath.size() - 5);
    for (char& c : tail) {
      if (c >= 'A' && c <= 'Z') c = static_cast<char>(c + 32);
    }
    if (tail == ".epub") return "book.epub";
  }
  return "book.pdf";
}

}  // namespace

MuPdfProbe probe_with_mupdf(const std::string& sourcePath,
                            const std::string& password,
                            const std::string& mimeHint) {
  MuPdfProbe out;
  fz_context* ctx = fz_new_context(nullptr, meowo_mupdf_locks(), kImportStoreBytes);
  if (!ctx) {
    out.error = "Out of memory creating MuPDF context";
    return out;
  }
  fz_document* doc = nullptr;
  fz_var(doc);

  fz_try(ctx) {
    fz_register_document_handlers(ctx);
    install_meowo_system_fonts(ctx);
    const char* magic = magic_for_hint(mimeHint, sourcePath);
    fz_stream* stm = fz_open_file(ctx, sourcePath.c_str());
    if (!stm) fz_throw(ctx, FZ_ERROR_SYSTEM, "Unable to open book file");
    fz_try(ctx) { doc = fz_open_document_with_stream(ctx, magic, stm); }
    fz_always(ctx) { fz_drop_stream(ctx, stm); }
    fz_catch(ctx) { fz_rethrow(ctx); }

    if (!doc) fz_throw(ctx, FZ_ERROR_ARGUMENT, "Unable to parse book document");
    out.format = (std::strcmp(magic, "book.epub") == 0) ? "epub" : "pdf";

    if (fz_needs_password(ctx, doc)) {
      out.encrypted = true;
      if (password.empty()) {
        out.needsPassword = true;
        out.ok = true;
      } else if (!fz_authenticate_password(ctx, doc, password.c_str())) {
        out.wrongPassword = true;
        out.needsPassword = true;
        out.ok = false;
        out.error = "Incorrect password";
      } else {
        out.ok = true;
      }
    } else {
      out.ok = true;
    }

    if (out.ok && !out.needsPassword) {
      if (out.format == "epub") {
        fz_layout_document(ctx, doc, static_cast<float>(kDefaultEpubWidth),
                           static_cast<float>(kDefaultEpubHeight),
                           static_cast<float>(kDefaultEpubFontSize));
      }
      out.pageCount = fz_count_pages(ctx, doc);
      out.title = lookup_metadata(ctx, doc, FZ_META_INFO_TITLE);
      out.author = lookup_metadata(ctx, doc, FZ_META_INFO_AUTHOR);
    }
  }
  fz_always(ctx) {
    if (doc) fz_drop_document(ctx, doc);
  }
  fz_catch(ctx) {
    const char* msg = fz_caught_message(ctx);
    out.error = msg ? msg : "Unable to probe book";
    out.ok = false;
  }

  fz_drop_context(ctx);
  return out;
}

MuPdfInstantInspect inspect_book_instant(const std::string& sourcePath,
                                         const std::string& password,
                                         int maxPages,
                                         const std::string& mimeHint) {
  MuPdfInstantInspect out;
  fz_context* ctx = fz_new_context(nullptr, meowo_mupdf_locks(), kImportStoreBytes);
  if (!ctx) {
    out.error = "Out of memory creating MuPDF context";
    return out;
  }
  fz_document* doc = nullptr;
  fz_var(doc);

  fz_try(ctx) {
    fz_register_document_handlers(ctx);
    install_meowo_system_fonts(ctx);
    const char* magic = magic_for_hint(mimeHint, sourcePath);
    fz_stream* stm = fz_open_file(ctx, sourcePath.c_str());
    if (!stm) fz_throw(ctx, FZ_ERROR_SYSTEM, "Unable to open book file");
    fz_try(ctx) { doc = fz_open_document_with_stream(ctx, magic, stm); }
    fz_always(ctx) { fz_drop_stream(ctx, stm); }
    fz_catch(ctx) { fz_rethrow(ctx); }

    if (!doc) fz_throw(ctx, FZ_ERROR_ARGUMENT, "Unable to parse book document");
    out.format = (std::strcmp(magic, "book.epub") == 0) ? "epub" : "pdf";

    if (fz_needs_password(ctx, doc)) {
      out.encrypted = true;
      if (password.empty()) {
        out.needsPassword = true;
        out.ok = false;
        out.error = "Password required";
        fz_throw(ctx, FZ_ERROR_ARGUMENT, "Password required");
      }
      if (!fz_authenticate_password(ctx, doc, password.c_str())) {
        out.wrongPassword = true;
        out.needsPassword = true;
        out.ok = false;
        out.error = "Incorrect password";
        fz_throw(ctx, FZ_ERROR_ARGUMENT, "Incorrect password");
      }
    }

    if (out.format == "epub") {
      fz_layout_document(ctx, doc, static_cast<float>(kDefaultEpubWidth),
                         static_cast<float>(kDefaultEpubHeight),
                         static_cast<float>(kDefaultEpubFontSize));
    }

    int count = fz_count_pages(ctx, doc);
    fz_var(count);
    if (count <= 0) {
      fz_throw(ctx, FZ_ERROR_ARGUMENT, "Document contains zero pages");
    }
    if (maxPages > 0 && count > maxPages) {
      fz_throw(ctx, FZ_ERROR_ARGUMENT, "Book exceeds maximum page limit");
    }
    out.pageCount = count;
    out.title = lookup_metadata(ctx, doc, FZ_META_INFO_TITLE);
    out.author = lookup_metadata(ctx, doc, FZ_META_INFO_AUTHOR);

    out.pages.reserve(static_cast<size_t>(count));
    if (out.format == "epub") {
      // EPUB pages share uniform laid-out dimensions; O(1) instant import!
      for (int i = 0; i < count; ++i) {
        out.pages.push_back(MuPdfPage{kDefaultEpubWidth, kDefaultEpubHeight});
      }
    } else {
      int i = 0;
      fz_var(i);
      for (i = 0; i < count; ++i) {
        fz_rect r = fz_empty_rect;
        fz_page* p = nullptr;
        fz_var(r);
        fz_var(p);
        fz_try(ctx) {
          p = fz_load_page(ctx, doc, i);
          if (p) r = fz_bound_page(ctx, p);
        }
        fz_always(ctx) {
          if (p) fz_drop_page(ctx, p);
        }
        fz_catch(ctx) {
          fz_ignore_error(ctx);
          r = fz_make_rect(0, 0, 595.276f, 841.89f);
        }
        double w = static_cast<double>(r.x1) - r.x0;
        double h = static_cast<double>(r.y1) - r.y0;
        if (!std::isfinite(w) || !(w > 1.0)) w = 595.276;
        if (!std::isfinite(h) || !(h > 1.0)) h = 841.89;
        out.pages.push_back(MuPdfPage{w, h});
      }
    }

    // Extract TOC & PDF Page Labels in the exact same single MuPDF open!
    const MuPdfReaderInfoResult info =
        read_book_reader_info_doc(ctx, doc, count);
    out.outline = info.outline;
    out.pageLabels = info.page_labels;
    out.ok = true;
  }
  fz_always(ctx) {
    if (doc) fz_drop_document(ctx, doc);
  }
  fz_catch(ctx) {
    if (out.error.empty()) {
      const char* msg = fz_caught_message(ctx);
      out.error = msg ? msg : "Unable to inspect book";
    }
    out.ok = false;
  }

  fz_drop_context(ctx);
  return out;
}

}  // namespace meowo
