#pragma once

#include "mupdf_reader.h"

#include <string>
#include <vector>

namespace meowo {

struct MuPdfPage {
  double width = 0;
  double height = 0;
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

struct MuPdfInstantInspect {
  bool ok = false;
  bool encrypted = false;
  bool needsPassword = false;
  bool wrongPassword = false;
  std::string error;
  int pageCount = 0;
  std::string title;
  std::string author;
  std::string format;
  std::vector<MuPdfPage> pages;
  std::vector<MuPdfOutlineEntry> outline;
  std::vector<std::string> pageLabels;
};

struct MuPdfEpubReflowPage {
  bool ok = false;
  std::string error;
  int pageCount = 0;
  int pageIndex = 0;
  double width = 0;
  double height = 0;
  std::string text;
};

// Opens a PDF/EPUB once with bounded 32 MiB fz_store and counts pages without
// rendering; used for pre-import inspection & password detection.
MuPdfProbe probe_with_mupdf(const std::string& sourcePath,
                            const std::string& password,
                            const std::string& mimeHint = "");

// Instant single-open book import inspector (<100 ms for 1000-page PDFs):
// opens sourcePath ONCE, authenticates password if needed, reads title/author,
// pageCount, every page's dimensions, TOC (outline), and PDF Page Labels.
// Does NOT extract full-book text on the import path — background incremental
// 16-page FTS5 indexer populates book_page_texts asynchronously.
MuPdfInstantInspect inspect_book_instant(const std::string& sourcePath,
                                         const std::string& password,
                                         int maxPages,
                                         const std::string& mimeHint = "");

}  // namespace meowo
