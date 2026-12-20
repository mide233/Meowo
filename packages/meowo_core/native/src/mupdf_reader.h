#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

struct sqlite3;

namespace meowo {

struct MuPdfOutlineEntry {
  std::string title;
  std::string uri;
  int pageIndex = -1;  // -1 means null
  std::vector<MuPdfOutlineEntry> children;
};

struct MuPdfReaderInfoResult {
  bool opened = false;
  bool encrypted = false;
  bool outline_failed = false;
  std::string error;
  std::vector<MuPdfOutlineEntry> outline;
  std::vector<std::string> page_labels;
};

struct MuPdfTextChar {
  std::string c;
  double quad[8] = {};
};

struct MuPdfTextLine {
  std::string text;
  double bbox[4] = {};
  double fontSize = 0.0;
  std::vector<MuPdfTextChar> chars;
};

struct MuPdfLinkInfo {
  double rect[4] = {};
  std::string uri;
  int pageIndex = -1;  // -1 means null
  bool external = false;
};

struct MuPdfPageReaderData {
  int index = 0;
  double width = 0.0;
  double height = 0.0;
  std::vector<MuPdfTextLine> lines;
  std::vector<MuPdfLinkInfo> links;
};

struct MuPdfPageReaderFailure {
  int index = 0;
  std::string error;
};

enum class MuPdfReaderOpenStatus { kOk, kEncrypted, kOpenFailed };

struct MuPdfPageReaderBatch {
  MuPdfReaderOpenStatus status = MuPdfReaderOpenStatus::kOpenFailed;
  std::string error;
  std::vector<MuPdfPageReaderData> pages;
  std::vector<MuPdfPageReaderFailure> failures;
};

struct MuPdfQuad {
  double v[8] = {};
};

struct MuPdfSearchMatch {
  int pageIndex = 0;
  std::string snippet;
  std::vector<MuPdfQuad> quads;
};

struct MuPdfBookSearchResult {
  MuPdfReaderOpenStatus status = MuPdfReaderOpenStatus::kOpenFailed;
  std::string error;
  std::string failure_code;  // per-page: page_reader_failed / text_layer_too_large
  bool cancelled = false;
  bool truncated = false;
  bool failed = false;
  std::vector<MuPdfSearchMatch> matches;
};

// Copies a NUL-terminated string into at most |maxBytes| bytes of valid UTF-8.
// Invalid bytes become U+FFFD, and multi-byte code points are never split or
// read beyond maxBytes source bytes; the input is never copied in full first.
std::string sanitize_utf8_bounded(const char* value, size_t maxBytes);

// Reads the document outline of a source PDF. Never attempts a password; an
// encrypted source returns opened=false with encrypted=true.
MuPdfReaderInfoResult read_pdf_reader_info(const std::string& pdfPath,
                                           int pageCount);
MuPdfReaderInfoResult read_pdf_reader_info_from_blob(sqlite3* db, int64_t rowid,
                                                     int64_t size,
                                                     int pageCount);

// Extracts structured text lines/chars and links for selected source pages.
// Quads/rects are already in MuPDF display points (top-left origin) and must
// not be transformed again.
MuPdfPageReaderBatch read_pdf_reader_pages(const std::string& pdfPath,
                                           const std::vector<int>& pageIndexes,
                                           int pageCount);
MuPdfPageReaderBatch read_pdf_reader_pages_from_blob(
    sqlite3* db, int64_t rowid, int64_t size,
    const std::vector<int>& pageIndexes, int pageCount);

// Searches all source pages with MuPDF's structured text search semantics.
// Optional cancelPath follows the cooperative cancel-file convention.
MuPdfBookSearchResult search_pdf_book_text(const std::string& pdfPath,
                                           const std::string& query,
                                           int pageCount,
                                           const std::string& cancelPath);
MuPdfBookSearchResult search_pdf_book_text_from_blob(
    sqlite3* db, int64_t rowid, int64_t size, const std::string& query,
    int pageCount, const std::string& cancelPath);

// Test-only seam for deterministic stored-text cancellation coverage. It is
// not part of the C ABI or JSON protocol; null (the default) preserves the
// filesystem cancelPath behavior. Defined in book_ops.cpp and consulted only
// while scanning stored text when a non-empty cancelPath is supplied.
enum class StoredSearchCancelPhase { kFold, kMatch };
using StoredSearchCancelTestHook = bool (*)(StoredSearchCancelPhase phase,
                                            size_t progress);
void set_stored_search_cancel_test_hook(StoredSearchCancelTestHook hook);

}  // namespace meowo
