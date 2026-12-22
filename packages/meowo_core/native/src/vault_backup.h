#pragma once

#include "blob_store.h"
#include "common/sqlite.h"
#include "common/util.h"

#include <cstdint>
#include <filesystem>
#include <functional>
#include <string>
#include <vector>

namespace meowo {

struct VaultBackupExportStats {
  int64_t size = 0;
  int64_t document_count = 0;
  int64_t blob_count = 0;
  int64_t entry_count = 0;
};

struct VaultBackupEntrySummary {
  std::string kind;  // "database" | "blob"
  std::string name;
  int64_t size = 0;
  std::string sha256;
};

struct VaultBackupInfo {
  bool valid = false;
  uint32_t version = 0;
  uint32_t schema_version = 0;
  int64_t created_at_ms = 0;
  int64_t document_count = 0;
  int64_t blob_count = 0;
  int64_t total_bytes = 0;
  std::vector<VaultBackupEntrySummary> entries;
  std::string error_message;
};

// Streams a consistent, SHA-256-manifested ZIP64 `.meowo-vault` backup of
// workspace.sqlite (via SQLite Online Backup API) + all local content-addressed
// blobs into a newly created exclusive file at |temp_output_path|.
// Never writes inside workspace_root (safe on read-only workspaces).
VaultBackupExportStats write_vault_backup_file(
    Database& workspace_db, const BlobStore& blobs,
    const std::filesystem::path& temp_output_path,
    const std::string& progress_path = "",
    const std::function<bool()>& cancel_check = {});

// Streams and verifies a `.meowo-vault` ZIP64 file (ZIP structure, manifest,
// and full per-entry SHA-256 across workspace.sqlite and every blob) without
// modifying the live workspace.
VaultBackupInfo inspect_vault_backup_file(
    const std::filesystem::path& source_path,
    const std::function<bool()>& cancel_check = {});

// Extracts and verifies a `.meowo-vault` ZIP64 archive into an empty
// |staging_dir| (producing `workspace.sqlite` + `blobs/<sha[0..1]>/<sha>`),
// verifying every entry's SHA-256, schema v4 completeness, SQLite
// `PRAGMA quick_check(10)`, AND blob completeness for every `local_state='local'`
// row in `blobs`.
VaultBackupInfo extract_and_verify_vault_backup(
    const std::filesystem::path& source_path,
    const std::filesystem::path& staging_dir,
    const std::string& progress_path = "",
    const std::function<bool()>& cancel_check = {});

// Prunes `backups/pre-restore-*.meowo-vault` keeping at most |max_keep| newest.
void prune_pre_restore_backups(const std::filesystem::path& backups_dir,
                               size_t max_keep = 3);

}  // namespace meowo
