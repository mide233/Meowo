#pragma once

#include <cstdint>
#include <filesystem>

namespace meowo {

// Streams a deterministic Markdown v1 notes export for the document at
// |document_path| into |temp_target|. The document database is opened strictly
// read-only through open_document_db (schema validation) and read from one
// transaction snapshot; nothing in the workspace, document, or source assets is
// modified and MuPDF/OCR is never used. |temp_target| is created exclusively
// (O_CREAT|O_EXCL|O_NOFOLLOW) and must not already exist: a pre-existing path
// at |temp_target| is never removed or replaced on failure. Cleanup is armed
// only after the exclusive open succeeds; on failure this function removes
// only the temp file it created. On success the created file is left in place
// (flushed and fsynced), and the caller owns cleanup and atomic publication.
// Returns the exact number of bytes written.
//
// Memory is bounded per page: one page's body Markdown, its visible text box
// vector, and (for book source pages only) stored source text capped to
// 256 KiB are held at a time. Stroke/image/attachment data_json (including
// stroke points) and asset blobs are never selected or loaded.
int64_t write_markdown_notes_export(const std::filesystem::path& document_path,
                                    const std::filesystem::path& temp_target);

}  // namespace meowo
