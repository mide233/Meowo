#include "vault_backup.h"

#include "common/error.h"
#include "common/platform_fs.h"
#include "common/sha256.h"
#include "common/sync_clock.h"
#include "common/zip_stream.h"
#include "workspace_schema.h"

#include <algorithm>
#include <system_error>
#include <unordered_map>

namespace fs = std::filesystem;

namespace meowo {

namespace {

constexpr const char* kVaultFormat = "meowo-vault-zip";
constexpr uint32_t kVaultFormatVersion = 2;
constexpr uint64_t kMaxSnapshotDbBytes = 4ull * 1024ull * 1024ull * 1024ull;

void write_vault_progress(const std::string& path, const char* phase,
                          int completed, int total) {
  if (path.empty()) return;
  try {
    const fs::path target(path);
    ensure_directory(target.parent_path());
    const json payload{{"phase", phase},
                       {"completed", completed},
                       {"total", total}};
    write_progress_json_atomic(target, payload.dump());
  } catch (...) {
  }
}

struct ParsedManifest {
  uint32_t version = 0;
  uint32_t schema_version = 0;
  int64_t created_at_ms = 0;
  int64_t document_count = 0;
  int64_t blob_count = 0;
  struct Entry {
    std::string name;
    std::string kind;
    uint64_t size = 0;
    std::string sha256;
  };
  std::vector<Entry> entries;
  std::unordered_map<std::string, size_t> by_name;
};

ParsedManifest parse_vault_manifest(const ZipReader& reader) {
  const ZipReadEntry* me = reader.find("manifest.json");
  if (!me) {
    throw CoreError("invalid_backup", "Backup archive is missing manifest.json");
  }
  const std::string raw = reader.read_entry_bytes(*me, 16ull * 1024ull * 1024ull);
  const json j = json::parse(raw, nullptr, false);
  if (j.is_discarded() || !j.is_object() ||
      j.value("format", "") != kVaultFormat || !j.contains("entries") ||
      !j["entries"].is_array()) {
    throw CoreError("invalid_backup", "Invalid vault backup manifest.json");
  }
  ParsedManifest out;
  out.version = j.value("version", 0u);
  out.schema_version = j.value("schemaVersion", 0u);
  out.created_at_ms = j.value("createdAt", int64_t{0});
  out.document_count = j.value("documentCount", int64_t{0});
  out.blob_count = j.value("blobCount", int64_t{0});
  if (out.version != kVaultFormatVersion ||
      (out.schema_version != static_cast<uint32_t>(kWorkspaceSchemaVNext) &&
       out.schema_version != static_cast<uint32_t>(kWorkspaceSchemaV4))) {
    throw CoreError("invalid_backup", "Unsupported vault backup version");
  }
  for (const auto& item : j["entries"]) {
    if (!item.is_object() || !item.contains("name") || !item["name"].is_string() ||
        !item.contains("sha256") || !item["sha256"].is_string() ||
        !item.contains("size") || !item["size"].is_number_unsigned()) {
      throw CoreError("invalid_backup", "Malformed entry in vault manifest");
    }
    ParsedManifest::Entry e;
    e.name = item["name"].get<std::string>();
    e.kind = item.value("kind", "blob");
    e.size = item["size"].get<uint64_t>();
    e.sha256 = item["sha256"].get<std::string>();
    if (!Sha256::is_valid_hex(e.sha256)) {
      throw CoreError("invalid_backup",
                      "Invalid SHA-256 in vault manifest for " + e.name);
    }
    if (out.by_name.count(e.name)) {
      throw CoreError("invalid_backup",
                      "Duplicate manifest entry: " + e.name);
    }
    out.by_name[e.name] = out.entries.size();
    out.entries.push_back(std::move(e));
  }
  if (!out.by_name.count("workspace.sqlite")) {
    throw CoreError("invalid_backup",
                    "Vault manifest is missing workspace.sqlite");
  }
  return out;
}

}  // namespace

VaultBackupExportStats write_vault_backup_file(
    Database& workspace_db, const BlobStore& blobs,
    const fs::path& temp_output_path, const std::string& progress_path,
    const std::function<bool()>& cancel_check) {
  if (cancel_check && cancel_check()) {
    throw CoreError("cancelled", "Backup cancelled");
  }
  write_vault_progress(progress_path, "snapshot", 0, 1);

  // Create online snapshot next to temp_output_path (never writes in workspace_root).
  const fs::path snapshot_path =
      fs::path(temp_output_path.string() + ".db-snap-" + new_uuidv7());
  TempPath snap_guard(snapshot_path);
  TempPath snap_wal(fs::path(snapshot_path.string() + "-wal"));
  TempPath snap_shm(fs::path(snapshot_path.string() + "-shm"));
  TempPath snap_jrn(fs::path(snapshot_path.string() + "-journal"));

  workspace_db.backup_to(snapshot_path);

  // Clean journal mode on standalone snapshot and query consistent metadata.
  int64_t doc_count = 0;
  int64_t schema_version = kWorkspaceSchemaVNext;
  struct BlobToPack {
    std::string sha256;
    std::string mime;
    int64_t size = 0;
  };
  std::vector<BlobToPack> local_blobs;
  {
    Database snap_db(snapshot_path);
    snap_db.exec("PRAGMA journal_mode=DELETE;");
    const int64_t ver = pragma_int(snap_db, "user_version");
    if (ver > 0) schema_version = ver;
    {
      Statement cnt(snap_db,
                    "SELECT COUNT(*) FROM documents WHERE deleted_at IS NULL;");
      if (cnt.step_row()) doc_count = cnt.column_int64(0);
    }
    {
      Statement bstmt(
          snap_db,
          "SELECT sha256, mime, size FROM blobs WHERE local_state = 'local' "
          "ORDER BY sha256;");
      while (bstmt.step_row()) {
        local_blobs.push_back(BlobToPack{bstmt.column_text(0),
                                         bstmt.column_text(1),
                                         bstmt.column_int64(2)});
      }
    }
  }
  remove_path_quietly(fs::path(snapshot_path.string() + "-wal"));
  remove_path_quietly(fs::path(snapshot_path.string() + "-shm"));
  remove_path_quietly(fs::path(snapshot_path.string() + "-journal"));

  const int total_steps = static_cast<int>(local_blobs.size()) + 2;
  int completed = 1;
  write_vault_progress(progress_path, "packing", completed, total_steps);

  ZipWriter writer;
  writer.open(temp_output_path, false);

  json manifest_entries = json::array();
  const auto db_stat = writer.write_file(
      "workspace.sqlite", snapshot_path, ZipCompression::kDeflate, cancel_check);
  manifest_entries.push_back(json{
      {"name", "workspace.sqlite"},
      {"kind", "database"},
      {"size", db_stat.uncompressed_size},
      {"sha256", db_stat.sha256},
  });
  ++completed;
  write_vault_progress(progress_path, "packing", completed, total_steps);

  for (const auto& b : local_blobs) {
    if (cancel_check && cancel_check()) {
      throw CoreError("cancelled", "Backup cancelled");
    }
    const fs::path bp = blobs.path_for(b.sha256);
    if (!is_regular_file_path(bp)) {
      throw CoreError("storage_export_failed",
                      "Local blob missing during vault backup: " + b.sha256);
    }
    const std::string entry_name = "blobs/" + b.sha256;
    const ZipCompression method =
        ZipWriter::smart_compression_for_mime(b.mime, "");
    const auto st = writer.write_file(entry_name, bp, method, cancel_check);
    if (st.sha256 != b.sha256) {
      throw CoreError("storage_export_failed",
                      "Blob corrupted on disk during backup: " + b.sha256);
    }
    manifest_entries.push_back(json{
        {"name", entry_name},
        {"kind", "blob"},
        {"size", st.uncompressed_size},
        {"sha256", st.sha256},
    });
    ++completed;
    write_vault_progress(progress_path, "packing", completed, total_steps);
  }

  const json manifest{
      {"format", kVaultFormat},
      {"version", kVaultFormatVersion},
      {"schemaVersion", schema_version},
      {"createdAt", now_ms()},
      {"documentCount", doc_count},
      {"blobCount", static_cast<int64_t>(local_blobs.size())},
      {"entries", std::move(manifest_entries)},
  };
  writer.write_string("manifest.json", json_dump(manifest),
                      ZipCompression::kDeflate);
  const uint64_t archive_size = writer.finish();
  write_vault_progress(progress_path, "done", total_steps, total_steps);

  return VaultBackupExportStats{
      static_cast<int64_t>(archive_size),
      doc_count,
      static_cast<int64_t>(local_blobs.size()),
      static_cast<int64_t>(local_blobs.size() + 1),
  };
}

VaultBackupInfo inspect_vault_backup_file(
    const fs::path& source_path, const std::function<bool()>& cancel_check) {
  VaultBackupInfo info;
  try {
    ZipReader reader;
    reader.open(source_path);
    const ParsedManifest manifest = parse_vault_manifest(reader);

    info.version = manifest.version;
    info.schema_version = manifest.schema_version;
    info.created_at_ms = manifest.created_at_ms;
    info.document_count = manifest.document_count;
    info.blob_count = manifest.blob_count;
    info.total_bytes = static_cast<int64_t>(reader.archive_size());

    // Every manifest entry must exist in the ZIP and pass full SHA-256 check.
    for (const auto& me : manifest.entries) {
      if (cancel_check && cancel_check()) {
        throw CoreError("cancelled", "Inspection cancelled");
      }
      const ZipReadEntry* ze = reader.find(me.name);
      if (!ze) {
        throw CoreError("invalid_backup",
                        "Backup archive missing declared entry: " + me.name);
      }
      if (ze->uncompressed_size != me.size) {
        throw CoreError("invalid_backup",
                        "Backup entry size mismatch: " + me.name);
      }
      const uint64_t limit =
          (me.name == "workspace.sqlite") ? kMaxSnapshotDbBytes
                                          : static_cast<uint64_t>(kMaxBookBlobBytes);
      const std::string actual =
          reader.verify_entry_sha256(*ze, limit, cancel_check);
      if (actual != me.sha256) {
        throw CoreError("invalid_backup",
                        "Backup entry failed SHA-256 verification: " + me.name);
      }
      if (me.kind == "blob") {
        if (me.name.rfind("blobs/", 0) != 0 ||
            me.name.substr(6) != me.sha256) {
          throw CoreError("invalid_backup",
                          "Blob entry path does not match SHA-256: " + me.name);
        }
      }
      info.entries.push_back(VaultBackupEntrySummary{
          me.kind, me.name, static_cast<int64_t>(me.size), me.sha256});
    }
    info.valid = true;
  } catch (const CoreError& e) {
    if (e.code() == "cancelled") throw;
    info.valid = false;
    info.error_message = e.message();
  } catch (const std::exception& e) {
    info.valid = false;
    info.error_message = e.what();
  }
  return info;
}

VaultBackupInfo extract_and_verify_vault_backup(
    const fs::path& source_path, const fs::path& staging_dir,
    const std::string& progress_path,
    const std::function<bool()>& cancel_check) {
  ZipReader reader;
  reader.open(source_path);
  const ParsedManifest manifest = parse_vault_manifest(reader);

  ensure_directory(staging_dir, "storage_failed");
  const fs::path staged_db_path = staging_dir / "workspace.sqlite";
  const fs::path staged_blobs_dir = staging_dir / "blobs";
  ensure_directory(staged_blobs_dir, "storage_failed");

  const int total_steps = static_cast<int>(manifest.entries.size()) + 1;
  int completed = 0;
  write_vault_progress(progress_path, "extracting", completed, total_steps);

  VaultBackupInfo info;
  info.version = manifest.version;
  info.schema_version = manifest.schema_version;
  info.created_at_ms = manifest.created_at_ms;
  info.document_count = manifest.document_count;
  info.blob_count = manifest.blob_count;
  info.total_bytes = static_cast<int64_t>(reader.archive_size());

  for (const auto& me : manifest.entries) {
    if (cancel_check && cancel_check()) {
      throw CoreError("cancelled", "Restore cancelled");
    }
    const ZipReadEntry* ze = reader.find(me.name);
    if (!ze || ze->uncompressed_size != me.size) {
      throw CoreError("invalid_backup",
                      "Backup entry missing or size mismatch: " + me.name);
    }

    fs::path out_path;
    uint64_t limit = static_cast<uint64_t>(kMaxBookBlobBytes);
    if (me.name == "workspace.sqlite") {
      out_path = staged_db_path;
      limit = kMaxSnapshotDbBytes;
    } else if (me.name.rfind("blobs/", 0) == 0) {
      const std::string sha = me.name.substr(6);
      if (!Sha256::is_valid_hex(sha) || sha != me.sha256) {
        throw CoreError("invalid_backup",
                        "Invalid blob path in vault backup: " + me.name);
      }
      out_path = staged_blobs_dir / sha.substr(0, 2) / sha;
      ensure_directory(out_path.parent_path(), "storage_failed");
    } else {
      throw CoreError("invalid_backup",
                      "Unexpected entry in vault backup: " + me.name);
    }

    std::string actual_sha;
    reader.extract_entry_to_file(*ze, out_path, limit, actual_sha, cancel_check);
    if (actual_sha != me.sha256) {
      throw CoreError("invalid_backup",
                      "Extracted entry failed SHA-256 check: " + me.name);
    }
    info.entries.push_back(VaultBackupEntrySummary{
        me.kind, me.name, static_cast<int64_t>(me.size), me.sha256});
    ++completed;
    write_vault_progress(progress_path, "extracting", completed, total_steps);
  }

  // Verify extracted workspace.sqlite integrity, schema v4/v5, and blob completeness.
  write_vault_progress(progress_path, "verifying", completed, total_steps);
  {
    Database verify_db = Database::open_readonly(staged_db_path);
    const int64_t ver = pragma_int(verify_db, "user_version");
    if (pragma_int(verify_db, "application_id") != kApplicationId ||
        (ver != kWorkspaceSchemaVNext && ver != kWorkspaceSchemaV4)) {
      throw CoreError("invalid_backup",
                      "Restored workspace.sqlite has incompatible header/version");
    }
    const bool valid = (ver == kWorkspaceSchemaVNext)
                           ? validate_workspace_vnext_schema(verify_db)
                           : validate_workspace_v4_schema(verify_db);
    if (!valid) {
      throw CoreError("invalid_backup",
                      "Restored workspace.sqlite schema is incomplete");
    }
    {
      Statement qc(verify_db, "PRAGMA quick_check(10);");
      if (!qc.step_row() || qc.column_text(0) != "ok") {
        throw CoreError("invalid_backup",
                        "Restored workspace.sqlite failed quick_check");
      }
    }
    {
      Statement fk(verify_db, "PRAGMA foreign_key_check;");
      if (fk.step_row()) {
        throw CoreError("invalid_backup",
                        "Restored workspace.sqlite failed foreign_key_check");
      }
    }
    // Verify every local_state='local' blob row exists on disk with exact size.
    {
      Statement bstmt(
          verify_db,
          "SELECT sha256, size FROM blobs WHERE local_state = 'local';");
      while (bstmt.step_row()) {
        const std::string sha = bstmt.column_text(0);
        const int64_t expected_sz = bstmt.column_int64(1);
        if (!Sha256::is_valid_hex(sha)) {
          throw CoreError("invalid_backup", "Corrupt blob hash in backup DB");
        }
        const fs::path bp = staged_blobs_dir / sha.substr(0, 2) / sha;
        int64_t actual_sz = 0;
        std::string err;
        if (!regular_file_size(bp, actual_sz, err) || actual_sz != expected_sz) {
          throw CoreError("invalid_backup",
                          "Backup DB references missing blob: " + sha);
        }
      }
    }
  }

  write_vault_progress(progress_path, "done", total_steps, total_steps);
  info.valid = true;
  return info;
}

void prune_pre_restore_backups(const fs::path& backups_dir, size_t max_keep) {
  std::error_code ec;
  if (!fs::exists(backups_dir, ec)) return;

  struct Entry {
    fs::path path;
    std::string filename;
  };
  std::vector<Entry> found;
  for (const auto& entry : fs::directory_iterator(backups_dir, ec)) {
    if (ec) break;
    const std::string name = entry.path().filename().string();
    if (name.rfind("pre-restore-", 0) == 0 &&
        name.size() >= 12 &&
        name.compare(name.size() - 12, 12, ".meowo-vault") == 0) {
      found.push_back(Entry{entry.path(), name});
    }
  }
  if (found.size() <= max_keep) return;
  // Sort descending by filename (timestamp ms prefix gives newest first).
  std::sort(found.begin(), found.end(),
            [](const Entry& a, const Entry& b) {
              return a.filename > b.filename;
            });
  for (size_t i = max_keep; i < found.size(); ++i) {
    remove_path_quietly(found[i].path);
  }
}

}  // namespace meowo
