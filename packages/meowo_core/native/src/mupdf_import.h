#pragma once

#include <cstdint>
#include <string>
#include <vector>

struct sqlite3;

namespace meowo {

struct MuPdfPage {
  double width = 0;
  double height = 0;
  // Populated directly in memory by inspect_pdf_for_lazy_import (bounded 256 KiB).
  std::string text;
};

struct MuPdfResult {
  bool ok = false;
  std::string error;
  int pageCount = 0;
  std::vector<MuPdfPage> pages;
  std::string title;
  std::string author;
  std::string format;
  std::string version;
  // True when the document required a password. Passwords are never
  // persisted, so encrypted books keep their PNG page snapshots.
  bool encrypted = false;
};

struct MuPdfVectorPage {
  bool ok = false;
  std::string error;
  int pageIndex = -1;
  double width = 0;
  double height = 0;
  std::string svg;
};

struct MuPdfProbe {
  bool ok = false;
  bool encrypted = false;
  bool needsPassword = false;
  bool wrongPassword = false;
  std::string error;
  int pageCount = 0;
  std::string title;
  std::string author;
  std::string format;
};

// Opens a PDF/EPUB and counts pages without rendering; used for the >500-page
// import warning before the full import job starts.
MuPdfProbe probe_with_mupdf(const std::string& sourcePath,
                            const std::string& password,
                            const std::string& mimeHint = "");

// Renders selected pages of a PDF path to standalone SVG documents. The path
// form lets large book sources stay on disk/MuPDF's own stream instead of being
// copied into the worker isolate's heap. Glyph <use> references are inlined
// because Flutter's SVG compiler rejects more than 1000 reference expansions
// per document.
std::vector<MuPdfVectorPage> render_pdf_pages_svg_from_path(
    const std::string& pdfPath, const std::vector<int>& pageIndexes);

// Zero-copy variant that streams directly from a SQLite assets.bytes BLOB.
std::vector<MuPdfVectorPage> render_pdf_pages_svg_from_blob(
    sqlite3* db, int64_t rowid, int64_t size,
    const std::vector<int>& pageIndexes);

struct MuPdfEpubReflowPage {
  bool ok = false;
  std::string error;
  int pageCount = 0;
  int pageIndex = 0;
  double width = 0;
  double height = 0;
  std::string svg;
  std::string text;
};

// Zero-copy dynamic EPUB reflow layout + SVG render from SQLite BLOB.
MuPdfEpubReflowPage render_epub_reflow_page_from_blob(
    sqlite3* db, int64_t rowid, int64_t size, int pageIndex, double width,
    double height, double fontSize);

// Fast lazy-import path for unencrypted PDFs and EPUBs: reads page dimensions
// and extracts bounded search text directly into memory without rendering PNGs
// or creating temporary files on disk.
MuPdfResult inspect_pdf_for_lazy_import(const std::string& sourcePath,
                                        const std::string& password,
                                        int maxPages,
                                        const std::string& progressPath = "",
                                        const std::string& mimeHint = "");

// Renders a PDF or EPUB to page-0001.png ... in outputDir using MuPDF.
// The caller owns outputDir and must clean it up. Text is written alongside
// each page as page-0001.txt. MuPDF uses longjmp internally; this function
// keeps C++ objects outside fz_try to keep the boundary safe.
MuPdfResult render_with_mupdf(const std::string& sourcePath,
                              const std::string& outputDir,
                              const std::string& password, int maxPages,
                              const std::string& progressPath = "",
                              const std::string& mimeHint = "");

}  // namespace meowo
