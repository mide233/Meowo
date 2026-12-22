#pragma once

#include "blob_store.h"
#include "common/sqlite.h"
#include "common/util.h"
#include "workspace_schema.h"

#include <cstdint>
#include <filesystem>
#include <functional>
#include <optional>
#include <string>

namespace meowo {

struct PackageExportResult {
  std::string path;
  int64_t size = 0;
  int64_t blob_count = 0;
};

// Exports one document from workspace.sqlite + BlobStore into a portable
// standard ZIP64 `.meowo` package containing:
//   - document.json   (Deflate)
//   - strokes.mpt1    (Deflate)
//   - blobs/<sha256>  (STORE for already-compressed media, Deflate otherwise)
//   - manifest.json   (Deflate, full per-entry SHA-256 manifest)
// Safe on read-only workspaces (never writes inside workspace_root).
PackageExportResult export_document_package(
    Database& db, const BlobStore& blobs, const std::string& document_id,
    const std::filesystem::path& target_path, bool overwrite,
    const std::function<bool()>& cancel_check = {});

// Verifies and imports a `.meowo` ZIP64 portable package into workspace.sqlite
// and BlobStore (deduplicating blobs, generating fresh UUIDv7 IDs, preserving
// connector links, and indexing search_fts/wikilinks/embedded_tasks).
// Returns the newly created document summary JSON.
json import_document_package(
    Database& db, BlobStore& blobs, SyncMetaState& sync,
    const std::filesystem::path& source_path,
    const std::optional<std::string>& folder_id,
    const std::function<bool()>& cancel_check = {});

}  // namespace meowo
