#pragma once

#include <cstddef>
#include <cstdint>
#include <string>
#include <vector>

struct fz_context;
struct fz_document;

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
std::string sanitize_utf8_bounded(const char* value, size_t maxBytes);

// Operates directly on an already-open MuPDF document (shared by
// BookSessionCache and instant book import — zero duplicate document opens!).
MuPdfReaderInfoResult read_book_reader_info_doc(fz_context* ctx,
                                                fz_document* doc,
                                                int pageCount);

MuPdfPageReaderBatch read_book_reader_pages_doc(
    fz_context* ctx, fz_document* doc, const std::vector<int>& pageIndexes,
    int pageCount);

// When |candidatePages| is non-empty, only scans those page indexes (pre-
// filtered via SQLite FTS5 / book_page_texts for 10-50x faster book search).
MuPdfBookSearchResult search_book_text_doc(
    fz_context* ctx, fz_document* doc, const std::string& query,
    const std::vector<int>& candidatePages, int pageCount,
    const std::string& cancelPath);

// Extracts bounded UTF-8 plain text for one source page (used by the
// background incremental 16-page FTS5 indexer).
std::string extract_book_page_text_doc(
    fz_context* ctx, fz_document* doc, int pageIndex, size_t maxBytes,
    bool* ok = nullptr, bool* truncated = nullptr);

// Path-based convenience wrappers (open directly via fz_open_file with bounded
// 48 MiB fz_store and optional password).
MuPdfReaderInfoResult read_pdf_reader_info(const std::string& filePath,
                                           int pageCount,
                                           const std::string& password = "",
                                           const std::string& format = "pdf");

MuPdfPageReaderBatch read_pdf_reader_pages(const std::string& filePath,
                                           const std::vector<int>& pageIndexes,
                                           int pageCount,
                                           const std::string& password = "",
                                           const std::string& format = "pdf");

MuPdfBookSearchResult search_pdf_book_text(const std::string& filePath,
                                           const std::string& query,
                                           int pageCount,
                                           const std::string& cancelPath,
                                           const std::string& password = "",
                                           const std::string& format = "pdf");

// Test-only seam for deterministic stored-text cancellation coverage.
enum class StoredSearchCancelPhase { kFold, kMatch };
using StoredSearchCancelTestHook = bool (*)(StoredSearchCancelPhase phase,
                                            size_t progress);
void set_stored_search_cancel_test_hook(StoredSearchCancelTestHook hook);

}  // namespace meowo
