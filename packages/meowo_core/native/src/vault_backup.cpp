#include "vault_backup.h"

#include "common/error.h"
#include "common/platform_fs.h"
#include "document_store.h"

#include <algorithm>
#include <array>
#include <cstring>
#include <fstream>
#include <limits>
#include <unordered_set>

namespace meowo {
namespace {

namespace fs = std::filesystem;

constexpr std::array<uint8_t, 8> kVaultHeaderMagic = {
    'M', 'W', 'V', 'T', 'V', '0', '0', '1'};
constexpr std::array<uint8_t, 8> kVaultFooterMagic = {
    'M', 'W', 'V', 'T', 'E', 'N', 'D', '1'};
constexpr uint32_t kVaultFormatVersion = 1;
constexpr uint8_t kEntryKindCatalog = 1;
constexpr uint8_t kEntryKindDocument = 2;
constexpr uint32_t kMaxVaultEntries = 100000;
constexpr uint64_t kMaxSingleEntryBytes = 2ull * 1024ull * 1024ull * 1024ull;
constexpr uint64_t kMaxTotalVaultBytes = 16ull * 1024ull * 1024ull * 1024ull;

// Standard IEEE 802.3 CRC32 (polynomial 0xEDB88320).
const std::array<uint32_t, 256>& crc32_table() {
  static const auto table = [] {
    std::array<uint32_t, 256> t{};
    for (uint32_t i = 0; i < 256; ++i) {
      uint32_t c = i;
      for (int bit = 0; bit < 8; ++bit) {
        c = (c & 1u) ? (0xEDB88320u ^ (c >> 1u)) : (c >> 1u);
      }
      t[i] = c;
    }
    return t;
  }();
  return table;
}

uint32_t crc32_update(uint32_t crc, const uint8_t* data, size_t len) {
  const auto& t = crc32_table();
  uint32_t c = crc ^ 0xFFFFFFFFu;
  for (size_t i = 0; i < len; ++i) {
    c = t[(c ^ data[i]) & 0xFFu] ^ (c >> 8u);
  }
  return c ^ 0xFFFFFFFFu;
}

void write_u16_le(std::vector<uint8_t>& buf, uint16_t v) {
  buf.push_back(static_cast<uint8_t>(v & 0xFFu));
  buf.push_back(static_cast<uint8_t>((v >> 8u) & 0xFFu));
}

void write_u32_le(std::vector<uint8_t>& buf, uint32_t v) {
  for (int i = 0; i < 4; ++i) {
    buf.push_back(static_cast<uint8_t>((v >> (i * 8)) & 0xFFu));
  }
}

void write_u64_le(std::vector<uint8_t>& buf, uint64_t v) {
  for (int i = 0; i < 8; ++i) {
    buf.push_back(static_cast<uint8_t>((v >> (i * 8)) & 0xFFu));
  }
}

uint16_t read_u16_le(const uint8_t* p) {
  return static_cast<uint16_t>(p[0]) | (static_cast<uint16_t>(p[1]) << 8u);
}

uint32_t read_u32_le(const uint8_t* p) {
  return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8u) |
         (static_cast<uint32_t>(p[2]) << 16u) |
         (static_cast<uint32_t>(p[3]) << 24u);
}

uint64_t read_u64_le(const uint8_t* p) {
  uint64_t v = 0;
  for (int i = 0; i < 8; ++i) {
    v |= static_cast<uint64_t>(p[i]) << (i * 8);
  }
  return v;
}

bool valid_backup_entry_name(uint8_t kind, const std::string& name) {
  if (name.empty() || name.size() > 256 || has_nul_byte(name) ||
      !is_valid_utf8(name)) {
    return false;
  }
  if (name.find('/') != std::string::npos ||
      name.find('\\') != std::string::npos ||
      name.find("..") != std::string::npos) {
    return false;
  }
  if (kind == kEntryKindCatalog) {
    return name == "workspace.sqlite";
  }
  if (kind == kEntryKindDocument) {
    constexpr std::string_view kExt = ".meowo";
    if (name.size() <= kExt.size() ||
        name.compare(name.size() - kExt.size(), kExt.size(), kExt) != 0) {
      return false;
    }
    const std::string stem = name.substr(0, name.size() - kExt.size());
    return safe_id(stem);
  }
  return false;
}

constexpr std::array<uint8_t, 16> kSqliteHeaderMagic = {
    'S', 'Q', 'L', 'i', 't', 'e', ' ', 'f',
    'o', 'r', 'm', 'a', 't', ' ', '3', '\0'};

// Removes a temporary SQLite database and any transient sidecar files on scope exit.
struct SqliteTempGuard {
  fs::path path;
  explicit SqliteTempGuard(fs::path p) : path(std::move(p)) {}
  ~SqliteTempGuard() {
    if (path.empty()) return;
    remove_path_quietly(path);
    remove_path_quietly(fs::path(path.string() + "-wal"));
    remove_path_quietly(fs::path(path.string() + "-shm"));
    remove_path_quietly(fs::path(path.string() + "-journal"));
  }
};

// Snapshots an open SQLite DB into |dest_path| (creating |dest_path|
// exclusively first to prevent symlink attacks).
void snapshot_sqlite_online(sqlite3* src_db, const fs::path& dest_path) {
  {
    ExclusiveFile f;
    std::string err;
    if (!f.open_exclusive(dest_path, true, err)) {
      throw CoreError("storage_export_failed",
                      "Unable to create snapshot temp file: " + err);
    }
    if (!f.close_only(err)) {
      throw CoreError("storage_export_failed",
                      "Unable to finalize snapshot temp file: " + err);
    }
  }
  sqlite3* raw_dst = nullptr;
  const int rc = sqlite3_open_v2(
      dest_path.string().c_str(), &raw_dst,
      SQLITE_OPEN_READWRITE | SQLITE_OPEN_FULLMUTEX, nullptr);
  struct DbCloser {
    sqlite3* db = nullptr;
    ~DbCloser() {
      if (db) sqlite3_close(db);
    }
  } closer{raw_dst};
  if (rc != SQLITE_OK || !raw_dst) {
    throw CoreError("storage_export_failed",
                    "Unable to open snapshot destination SQLite DB");
  }
  sqlite3_backup* backup = sqlite3_backup_init(raw_dst, "main", src_db, "main");
  if (!backup) {
    throw CoreError("storage_export_failed",
                    std::string("sqlite3_backup_init failed: ") +
                        sqlite3_errmsg(raw_dst));
  }
  int step_rc = SQLITE_OK;
  int busy_retries = 0;
  constexpr int kMaxBusyRetries = 300;  // 300 * 10ms = 3s cap.
  do {
    step_rc = sqlite3_backup_step(backup, 256);
    if (step_rc == SQLITE_BUSY || step_rc == SQLITE_LOCKED) {
      if (++busy_retries > kMaxBusyRetries) break;
      sqlite3_sleep(10);
    }
  } while (step_rc == SQLITE_OK || step_rc == SQLITE_BUSY ||
           step_rc == SQLITE_LOCKED);
  const int finish_rc = sqlite3_backup_finish(backup);
  if (step_rc != SQLITE_DONE || finish_rc != SQLITE_OK) {
    throw CoreError("storage_export_failed",
                    std::string("SQLite online backup failed: ") +
                        sqlite3_errmsg(raw_dst));
  }
}

void snapshot_document_file(const fs::path& src_doc_path,
                            const fs::path& dest_path,
                            bool workspace_read_only) {
  // Never follow symlinks when backing up documents.
  std::error_code ec;
  const auto st = fs::symlink_status(src_doc_path, ec);
  if (ec || !fs::is_regular_file(st)) {
    throw CoreError("storage_export_failed",
                    "Document entry is not a regular file");
  }
  const bool has_sidecars =
      path_entry_exists(fs::path(src_doc_path.string() + "-wal")) ||
      path_entry_exists(fs::path(src_doc_path.string() + "-shm"));
  // When backing up a read-only workspace without WAL/SHM sidecars, open with
  // immutable=1 directly so SQLite never attempts creating a -shm file inside
  // the workspace root. Otherwise use open_document_db(read_only=true), which
  // reads WAL cleanly without ever silently dropping uncommitted frames.
  if (workspace_read_only && !has_sidecars) {
    Database src = Database::open_readonly_immutable(src_doc_path);
    snapshot_sqlite_online(src.get(), dest_path);
    return;
  }
  Database src = open_document_db(src_doc_path, /*read_only=*/true);
  snapshot_sqlite_online(src.get(), dest_path);
}

uint32_t compute_file_crc32(const fs::path& path, uint64_t& out_size) {
  std::ifstream in(path, std::ios::binary);
  if (!in) {
    throw CoreError("storage_export_failed",
                    "Unable to open snapshot file for checksum");
  }
  std::vector<uint8_t> buf(kAssetCopyChunkBytes);
  uint32_t crc = 0;
  uint64_t total = 0;
  while (in) {
    in.read(reinterpret_cast<char*>(buf.data()),
            static_cast<std::streamsize>(buf.size()));
    const auto got = static_cast<size_t>(in.gcount());
    if (got > 0) {
      crc = crc32_update(crc, buf.data(), got);
      total += got;
    }
  }
  if (in.bad()) {
    throw CoreError("storage_export_failed",
                    "Read error while checksumming snapshot file");
  }
  out_size = total;
  return crc;
}

void append_entry_to_vault(ExclusiveFile& out,
                           uint8_t kind,
                           const std::string& name,
                           const fs::path& payload_path,
                           uint32_t& running_manifest_crc,
                           int64_t& total_written) {
  if (!valid_backup_entry_name(kind, name)) {
    throw CoreError("storage_export_failed", "Invalid vault entry name");
  }
  uint64_t payload_size = 0;
  const uint32_t payload_crc = compute_file_crc32(payload_path, payload_size);
  if (payload_size > kMaxSingleEntryBytes) {
    throw CoreError("storage_export_failed",
                    "Entry exceeds maximum backup size");
  }
  if (static_cast<uint64_t>(total_written) + payload_size + 64 >
      kMaxTotalVaultBytes) {
    throw CoreError("storage_export_failed",
                    "Workspace exceeds maximum backup size");
  }

  std::vector<uint8_t> entry_hdr;
  entry_hdr.reserve(1 + 2 + name.size() + 8 + 4);
  entry_hdr.push_back(kind);
  write_u16_le(entry_hdr, static_cast<uint16_t>(name.size()));
  entry_hdr.insert(entry_hdr.end(), name.begin(), name.end());
  write_u64_le(entry_hdr, payload_size);
  write_u32_le(entry_hdr, payload_crc);

  std::string err;
  if (!out.write_all(entry_hdr.data(), entry_hdr.size(), err)) {
    throw CoreError("storage_export_failed", err);
  }
  total_written += static_cast<int64_t>(entry_hdr.size());
  running_manifest_crc =
      crc32_update(running_manifest_crc, entry_hdr.data(), entry_hdr.size());

  std::ifstream in(payload_path, std::ios::binary);
  if (!in) {
    throw CoreError("storage_export_failed",
                    "Unable to stream snapshot payload into vault");
  }
  std::vector<uint8_t> buf(kAssetCopyChunkBytes);
  uint64_t remaining = payload_size;
  while (remaining > 0) {
    const size_t want = static_cast<size_t>(
        std::min<uint64_t>(remaining, static_cast<uint64_t>(buf.size())));
    in.read(reinterpret_cast<char*>(buf.data()),
            static_cast<std::streamsize>(want));
    const auto got = static_cast<size_t>(in.gcount());
    if (got == 0) {
      throw CoreError("storage_export_failed",
                      "Unexpected EOF streaming snapshot payload");
    }
    if (!out.write_all(buf.data(), got, err)) {
      throw CoreError("storage_export_failed", err);
    }
    remaining -= got;
    total_written += static_cast<int64_t>(got);
  }
}

bool read_exact(std::ifstream& in, uint8_t* dst, size_t len) {
  in.read(reinterpret_cast<char*>(dst), static_cast<std::streamsize>(len));
  return in.good() && static_cast<size_t>(in.gcount()) == len;
}

VaultBackupInfo parse_vault_backup_impl(const fs::path& source_path,
                                        const fs::path* extract_dir) {
  VaultBackupInfo info;
  std::error_code ec;
  const auto st = fs::symlink_status(source_path, ec);
  if (ec || !fs::is_regular_file(st)) {
    info.error_message = "Backup file not found or not a regular file";
    return info;
  }
  const auto file_size_u = fs::file_size(source_path, ec);
  if (ec || file_size_u < 48 || file_size_u > kMaxTotalVaultBytes) {
    info.error_message = "Backup file size is invalid";
    return info;
  }
  info.total_bytes = static_cast<int64_t>(file_size_u);

  std::ifstream in(source_path, std::ios::binary);
  if (!in) {
    info.error_message = "Unable to open backup file";
    return info;
  }

  std::array<uint8_t, 32> hdr{};
  if (!read_exact(in, hdr.data(), hdr.size())) {
    info.error_message = "Truncated vault header";
    return info;
  }
  if (std::memcmp(hdr.data(), kVaultHeaderMagic.data(), 8) != 0) {
    info.error_message = "Unrecognized backup format header";
    return info;
  }
  info.version = read_u32_le(hdr.data() + 8);
  info.schema_version = read_u32_le(hdr.data() + 12);
  info.created_at_ms = static_cast<int64_t>(read_u64_le(hdr.data() + 16));
  const uint32_t entry_count = read_u32_le(hdr.data() + 24);
  if (info.version != kVaultFormatVersion) {
    info.error_message = "Unsupported backup format version";
    return info;
  }
  if (info.schema_version == 0 ||
      info.schema_version > static_cast<uint32_t>(kWorkspaceSchemaVersion)) {
    info.error_message = "Backup schema version is newer than this app";
    return info;
  }
  if (entry_count == 0 || entry_count > kMaxVaultEntries) {
    info.error_message = "Backup entry count is invalid";
    return info;
  }

  uint32_t manifest_crc = crc32_update(0, hdr.data(), hdr.size());
  bool saw_catalog = false;
  std::unordered_set<std::string> seen_names;
  std::vector<uint8_t> buf(kAssetCopyChunkBytes);

  if (extract_dir) {
    ensure_directory(*extract_dir);
    ensure_directory(*extract_dir / "documents");
  }

  for (uint32_t idx = 0; idx < entry_count; ++idx) {
    std::array<uint8_t, 3> prefix{};
    if (!read_exact(in, prefix.data(), prefix.size())) {
      info.error_message = "Truncated entry header";
      return info;
    }
    const uint8_t kind = prefix[0];
    const uint16_t name_len = read_u16_le(prefix.data() + 1);
    if (name_len == 0 || name_len > 256) {
      info.error_message = "Invalid entry name length";
      return info;
    }
    std::string name(name_len, '\0');
    if (!read_exact(in, reinterpret_cast<uint8_t*>(name.data()), name_len)) {
      info.error_message = "Truncated entry name";
      return info;
    }
    std::array<uint8_t, 12> meta{};
    if (!read_exact(in, meta.data(), meta.size())) {
      info.error_message = "Truncated entry metadata";
      return info;
    }
    const uint64_t payload_size = read_u64_le(meta.data());
    const uint32_t expected_crc = read_u32_le(meta.data() + 8);
    if (!valid_backup_entry_name(kind, name)) {
      info.error_message = "Unsafe or invalid entry name in backup";
      return info;
    }
    if (!seen_names.insert(name).second) {
      info.error_message = "Duplicate entry name in backup";
      return info;
    }
    if (payload_size > kMaxSingleEntryBytes) {
      info.error_message = "Entry payload exceeds size limit";
      return info;
    }
    if (kind == kEntryKindCatalog && payload_size < 100) {
      info.error_message = "Catalog entry is too small to be a valid SQLite database";
      return info;
    }
    const auto raw_pos = in.tellg();
    if (raw_pos < 0) {
      info.error_message = "Unable to read backup stream offset";
      return info;
    }
    const auto cur_pos = static_cast<uint64_t>(raw_pos);
    if (cur_pos > file_size_u || file_size_u - cur_pos < 16 ||
        payload_size > file_size_u - cur_pos - 16) {
      info.error_message = "Truncated entry payload";
      return info;
    }

    manifest_crc = crc32_update(manifest_crc, prefix.data(), prefix.size());
    manifest_crc = crc32_update(
        manifest_crc, reinterpret_cast<const uint8_t*>(name.data()),
        name.size());
    manifest_crc = crc32_update(manifest_crc, meta.data(), meta.size());

    ExclusiveFile out_file;
    if (extract_dir) {
      const fs::path dst = (kind == kEntryKindCatalog)
                               ? (*extract_dir / "workspace.sqlite")
                               : (*extract_dir / "documents" / name);
      std::string err;
      if (!out_file.open_exclusive(dst, true, err)) {
        info.error_message = "Unable to stage extracted file: " + err;
        return info;
      }
    }

    uint32_t actual_crc = 0;
    uint64_t remaining = payload_size;
    bool checked_sqlite_magic = (kind != kEntryKindCatalog);
    while (remaining > 0) {
      const size_t want = static_cast<size_t>(
          std::min<uint64_t>(remaining, static_cast<uint64_t>(buf.size())));
      if (!read_exact(in, buf.data(), want)) {
        info.error_message = "Unexpected EOF inside entry payload";
        return info;
      }
      if (!checked_sqlite_magic) {
        if (want < kSqliteHeaderMagic.size() ||
            std::memcmp(buf.data(), kSqliteHeaderMagic.data(),
                        kSqliteHeaderMagic.size()) != 0) {
          info.error_message =
              "Catalog entry does not have a valid SQLite header";
          return info;
        }
        checked_sqlite_magic = true;
      }
      actual_crc = crc32_update(actual_crc, buf.data(), want);
      if (extract_dir) {
        std::string err;
        if (!out_file.write_all(buf.data(), want, err)) {
          info.error_message = "Failed writing staged file: " + err;
          return info;
        }
      }
      remaining -= want;
    }
    if (extract_dir) {
      std::string err;
      if (!out_file.sync_and_close(err)) {
        info.error_message = "Failed syncing staged file: " + err;
        return info;
      }
    }
    if (actual_crc != expected_crc) {
      info.error_message = "CRC32 integrity mismatch for entry: " + name;
      return info;
    }

    if (kind == kEntryKindCatalog) {
      saw_catalog = true;
    } else if (kind == kEntryKindDocument) {
      info.document_count++;
    }
    info.entries.push_back(VaultBackupEntrySummary{
        kind, name, static_cast<int64_t>(payload_size), actual_crc});
  }

  std::array<uint8_t, 16> footer{};
  if (!read_exact(in, footer.data(), footer.size())) {
    info.error_message = "Truncated vault footer";
    return info;
  }
  if (std::memcmp(footer.data(), kVaultFooterMagic.data(), 8) != 0) {
    info.error_message = "Invalid vault footer magic";
    return info;
  }
  if (read_u32_le(footer.data() + 8) != entry_count ||
      read_u32_le(footer.data() + 12) != manifest_crc) {
    info.error_message = "Vault manifest checksum mismatch";
    return info;
  }
  const auto end_pos = in.tellg();
  if (end_pos < 0 || static_cast<uint64_t>(end_pos) != file_size_u) {
    info.error_message = "Unexpected trailing bytes after vault footer";
    return info;
  }
  if (!saw_catalog) {
    info.error_message = "Backup is missing workspace catalog database";
    return info;
  }

  if (extract_dir) {
    // Verify extracted catalog passes SQLite quick_check before swap.
    const fs::path staged_db_path = *extract_dir / "workspace.sqlite";
    sqlite3* raw = nullptr;
    const int rc = sqlite3_open_v2(
        staged_db_path.string().c_str(), &raw,
        SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nullptr);
    struct Closer {
      sqlite3* db = nullptr;
      ~Closer() {
        if (db) sqlite3_close(db);
      }
    } closer{raw};
    if (rc != SQLITE_OK || !raw) {
      info.error_message = "Extracted catalog is not a valid SQLite database";
      return info;
    }
    Statement qc(raw, "PRAGMA quick_check(10);");
    bool qc_ok = false;
    while (qc.step_row()) {
      const std::string msg = qc.column_text(0);
      if (msg == "ok") {
        qc_ok = true;
      } else {
        info.error_message = "Catalog integrity check failed: " + msg;
        return info;
      }
    }
    if (!qc_ok) {
      info.error_message = "Catalog integrity check produced no result";
      return info;
    }
  }

  info.valid = true;
  return info;
}

}  // namespace

VaultBackupExportStats write_vault_backup_file(
    sqlite3* workspace_db,
    const fs::path& documents_dir,
    int schema_version,
    const fs::path& temp_output_path,
    bool has_todo_memo_tables,
    bool workspace_read_only) {
  const fs::path scratch_parent = temp_output_path.parent_path().empty()
                                      ? fs::path(".")
                                      : temp_output_path.parent_path();
  const fs::path catalog_snap_path =
      scratch_parent / (".meowo-snap-cat-" + new_id() + ".sqlite");
  SqliteTempGuard catalog_snap_cleanup(catalog_snap_path);

  // Step 1: Online snapshot of active catalog DB (captures live WAL cleanly).
  snapshot_sqlite_online(workspace_db, catalog_snap_path);

  // Step 2: Query consistent list of document IDs from the snapshot DB!
  std::vector<std::string> doc_ids;
  {
    sqlite3* raw_snap = nullptr;
    const int rc = sqlite3_open_v2(
        catalog_snap_path.string().c_str(), &raw_snap,
        SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX, nullptr);
    struct Closer {
      sqlite3* db = nullptr;
      ~Closer() {
        if (db) sqlite3_close(db);
      }
    } closer{raw_snap};
    if (rc != SQLITE_OK || !raw_snap) {
      throw CoreError("storage_export_failed",
                      "Unable to inspect catalog snapshot");
    }
    std::unordered_set<std::string> seen;
    {
      Statement s(raw_snap, "SELECT id FROM documents ORDER BY id ASC;");
      while (s.step_row()) {
        const std::string id = s.column_text(0);
        if (safe_id(id) && seen.insert(id).second) {
          doc_ids.push_back(id);
        }
      }
    }
    if (has_todo_memo_tables) {
      // Also include any memo-backed document IDs if present.
      Statement check_tbl(
          raw_snap,
          "SELECT 1 FROM sqlite_master WHERE type='table' AND name='memos';");
      if (check_tbl.step_row()) {
        Statement s(raw_snap,
                    "SELECT document_id FROM memos ORDER BY document_id ASC;");
        while (s.step_row()) {
          const std::string id = s.column_text(0);
          if (safe_id(id) && seen.insert(id).second) {
            doc_ids.push_back(id);
          }
        }
      }
    }
  }

  // Filter to existing regular (non-symlink) .meowo files on disk.
  std::vector<std::string> existing_doc_ids;
  existing_doc_ids.reserve(doc_ids.size());
  for (const auto& id : doc_ids) {
    const fs::path p = documents_dir / (id + ".meowo");
    std::error_code ec;
    const auto st = fs::symlink_status(p, ec);
    if (!ec && fs::is_regular_file(st)) {
      existing_doc_ids.push_back(id);
    }
  }

  const size_t total_entries = 1 + existing_doc_ids.size();
  if (total_entries > kMaxVaultEntries) {
    throw CoreError("storage_export_failed",
                    "Workspace exceeds maximum vault entry limit");
  }
  const uint32_t entry_count = static_cast<uint32_t>(total_entries);

  ExclusiveFile out;
  std::string err;
  if (!out.open_exclusive(temp_output_path, /*private_mode=*/true, err)) {
    throw CoreError("storage_export_failed",
                    "Unable to create vault backup temp file: " + err);
  }
  TempPath output_cleanup(temp_output_path);

  std::vector<uint8_t> hdr;
  hdr.reserve(32);
  hdr.insert(hdr.end(), kVaultHeaderMagic.begin(), kVaultHeaderMagic.end());
  write_u32_le(hdr, kVaultFormatVersion);
  write_u32_le(hdr, static_cast<uint32_t>(schema_version));
  write_u64_le(hdr, static_cast<uint64_t>(now_ms()));
  write_u32_le(hdr, entry_count);
  write_u32_le(hdr, 0u);
  if (!out.write_all(hdr.data(), hdr.size(), err)) {
    throw CoreError("storage_export_failed", err);
  }
  int64_t total_written = static_cast<int64_t>(hdr.size());
  uint32_t manifest_crc = crc32_update(0, hdr.data(), hdr.size());

  append_entry_to_vault(out, kEntryKindCatalog, "workspace.sqlite",
                        catalog_snap_path, manifest_crc, total_written);

  for (const auto& id : existing_doc_ids) {
    const fs::path doc_src = documents_dir / (id + ".meowo");
    const fs::path doc_snap =
        scratch_parent / (".meowo-snap-doc-" + new_id() + ".meowo");
    SqliteTempGuard doc_snap_cleanup(doc_snap);
    snapshot_document_file(doc_src, doc_snap, workspace_read_only);
    append_entry_to_vault(out, kEntryKindDocument, id + ".meowo", doc_snap,
                          manifest_crc, total_written);
  }

  std::vector<uint8_t> footer;
  footer.reserve(16);
  footer.insert(footer.end(), kVaultFooterMagic.begin(),
                kVaultFooterMagic.end());
  write_u32_le(footer, entry_count);
  write_u32_le(footer, manifest_crc);
  if (!out.write_all(footer.data(), footer.size(), err)) {
    throw CoreError("storage_export_failed", err);
  }
  total_written += static_cast<int64_t>(footer.size());

  if (!out.sync_and_close(err)) {
    throw CoreError("storage_export_failed", err);
  }
  output_cleanup.release();

  VaultBackupExportStats stats;
  stats.size = total_written;
  stats.document_count = static_cast<int64_t>(existing_doc_ids.size());
  stats.entry_count = static_cast<int64_t>(entry_count);
  return stats;
}

VaultBackupInfo inspect_vault_backup_file(const fs::path& source_path) {
  return parse_vault_backup_impl(source_path, nullptr);
}

VaultBackupInfo extract_and_verify_vault_backup(const fs::path& source_path,
                                                const fs::path& staging_dir) {
  return parse_vault_backup_impl(source_path, &staging_dir);
}

}  // namespace meowo
