#pragma once

#include "common/sqlite.h"
#include "common/util.h"

#include <cstdint>
#include <filesystem>
#include <string>
#include <vector>

namespace meowo {

struct VaultBackupExportStats {
  int64_t size = 0;
  int64_t document_count = 0;
  int64_t entry_count = 0;
};

struct VaultBackupEntrySummary {
  uint8_t kind = 0;  // 1 = catalog, 2 = document
  std::string name;
  int64_t size = 0;
  uint32_t crc32 = 0;
};

struct VaultBackupInfo {
  bool valid = false;
  uint32_t version = 0;
  uint32_t schema_version = 0;
  int64_t created_at_ms = 0;
  int64_t document_count = 0;
  int64_t total_bytes = 0;
  std::vector<VaultBackupEntrySummary> entries;
  std::string error_message;
};

// Streams a consistent, CRC32-checksummed `.meowo-vault` backup of the active
// workspace catalog (via SQLite Online Backup API) and all referenced document
// `.meowo` databases into a newly created exclusive temporary file at
// |temp_output_path|. Never writes inside |workspace_root| (safe for read-only
// workspaces: transient DB snapshots live next to |temp_output_path|).
VaultBackupExportStats write_vault_backup_file(
    sqlite3* workspace_db,
    const std::filesystem::path& documents_dir,
    int schema_version,
    const std::filesystem::path& temp_output_path,
    bool has_todo_memo_tables,
    bool workspace_read_only);

// Streams and verifies a `.meowo-vault` file (magic, version, safe entry names,
// payload bounds, per-entry CRC32, and footer integrity) without modifying the
// active workspace.
VaultBackupInfo inspect_vault_backup_file(
    const std::filesystem::path& source_path);

// Verifies and extracts a `.meowo-vault` file into an empty |staging_dir|
// (creating `workspace.sqlite` and `documents/<id>.meowo`), running SQLite
// `PRAGMA quick_check(10)` on the extracted catalog before returning.
VaultBackupInfo extract_and_verify_vault_backup(
    const std::filesystem::path& source_path,
    const std::filesystem::path& staging_dir);

}  // namespace meowo
