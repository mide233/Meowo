#pragma once

#include "mupdf_reader.h"

#include <cstdint>
#include <functional>
#include <string>
#include <utility>
#include <vector>

namespace meowo {

struct ExportStrokePoint {
  double x = 0;
  double y = 0;
  double pressure = 1.0;
};

// A visible stroke translated from the document JSON into the exact values
// needed by the PDF content writer. Coordinates are page points, origin at the
// displayed top-left (the same space Flutter paints in).
struct ExportStroke {
  std::vector<ExportStrokePoint> points;
  uint32_t rgb = 0x222222;
  double width = 2.0;
  bool highlighter = false;
  double opacity = 1.0;
  std::string brush = "ballpoint";
  std::vector<std::pair<double, double>> pressureCurve;
};

struct BookExportPage {
  int pageNumber = 0;         // 1-based document page number
  int documentPageIndex = 0;  // 0-based document page index
  bool notePage = false;
  double width = 0;   // document page width in points
  double height = 0;  // document page height in points
  double marginTop = 0;
  double marginRight = 0;
  double marginBottom = 0;
  double marginLeft = 0;
  int sourceIndex = -1;
  bool forceFallback = false;
  std::string fallbackReason;
  std::string fallbackDetail;
  // Loaded lazily so vector exports never copy the per-page PNG fallback.
  std::function<std::string()> loadFallbackPng;
  std::string overlayPath;  // transparent PNG with text/images/attachments
  // True when the overlay carries the page background (normal pages and note
  // pages); it must be painted before vector ink. Book source pages keep the
  // overlay above ink as before.
  bool overlayBelowInk = false;
  std::vector<ExportStroke> strokes;
};

enum class StudyTapeExportMode {
  Covered,
  Revealed,
  Hidden,
};

struct BookExportRequest {
  std::string targetPath;   // caller supplies a temporary path
  // Path to immutable book blob (blobs/<sha256>), empty for non-book notes.
  std::string sourcePath;
  std::string sourceFormat = "pdf";  // "pdf" | "epub"
  std::string password;              // optional unlocked session password
  bool sourceEncrypted = false;
  // Metadata & outline preserved in output PDF.
  std::string title;
  std::string author;
  std::vector<MuPdfOutlineEntry> outline;
  // When true, PDF source pages are grafted losslessly via
  // pdf_graft_mapped_page preserving original fonts, selectable text layer,
  // and hyperlinks. Workspace::export_pdf defaults this to true.
  bool preserveTextLayer = false;
  StudyTapeExportMode studyTapeMode = StudyTapeExportMode::Covered;
  std::vector<BookExportPage> pages;
  std::string progressPath;
  std::string cancelPath;
};

struct BookExportFallback {
  int pageNumber = 0;
  std::string reason;
  std::string detail;
};

struct BookExportResult {
  bool ok = false;
  bool cancelled = false;
  std::string error;
  std::vector<int> exportedPages;
  std::vector<int> vectorPages;
  std::vector<BookExportFallback> fallbackPages;
  std::vector<std::string> warnings;
  size_t outputBytes = 0;
};

// Returns true when |cancelPath| is non-empty and exists. Callers that wrap
// build_book_pdf (notably book_ops) should check this before expensive source
// extraction and again immediately before publishing the temporary target.
bool export_cancel_requested(const std::string& cancelPath);

// Builds a flattened PDF. Original PDF source pages are rebuilt as vector
// content (text converted to outlines), visible annotation/widget appearances
// are flattened into the page, ink/highlighter strokes are written as PDF
// paths, and only the Dart-rendered raster overlay is embedded as an image.
// Per-page failures fall back to the stored page PNG instead of aborting.
BookExportResult build_book_pdf(const BookExportRequest& request);

}  // namespace meowo
