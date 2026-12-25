#include "blob_store.h"

#include "common/error.h"
#include "common/platform_fs.h"
#include "common/sha256.h"
#include "common/sync_clock.h"

#include <nlohmann/json.hpp>

#include <algorithm>
#include <cctype>
#include <fstream>
#include <system_error>
#include <vector>

namespace fs = std::filesystem;

namespace meowo {

namespace {

std::string lower_ascii(std::string_view text) {
  std::string out(text);
  for (char& c : out) {
    if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
  }
  return out;
}

bool ends_with(std::string_view s, std::string_view suffix) {
  return s.size() >= suffix.size() &&
         s.compare(s.size() - suffix.size(), suffix.size(), suffix) == 0;
}

bool file_matches_sha256(const fs::path& path, int64_t expected_size,
                         std::string_view expected_sha) {
  if (expected_size < 0) return false;
  int64_t existing_size = 0;
  std::string err;
  if (!regular_file_size(path, existing_size, err) ||
      existing_size != expected_size) {
    return false;
  }
  std::string actual_sha;
  int64_t hashed_size = 0;
  if (!Sha256::hash_file(path, actual_sha, hashed_size, err)) return false;
  return hashed_size == expected_size && actual_sha == expected_sha;
}

}  // namespace

BlobStore::BlobStore(fs::path root) : root_(std::move(root)) {}

bool BlobStore::is_valid_kind(std::string_view kind) {
  return kind == "book_pdf" || kind == "book_epub" || kind == "image" ||
         kind == "audio" || kind == "attachment";
}

int64_t BlobStore::max_bytes_for_kind(std::string_view kind) {
  if (kind == "book_pdf" || kind == "book_epub") return kMaxBookBlobBytes;
  return kMaxAssetBlobBytes;
}

std::string BlobStore::infer_kind(std::string_view mime, std::string_view name) {
  const std::string lm = lower_ascii(mime);
  const std::string ln = lower_ascii(name);
  if (lm == "application/pdf" || ends_with(ln, ".pdf")) return "book_pdf";
  if (lm == "application/epub+zip" || ends_with(ln, ".epub")) return "book_epub";
  if (lm.rfind("image/", 0) == 0 || ends_with(ln, ".png") ||
      ends_with(ln, ".jpg") || ends_with(ln, ".jpeg") ||
      ends_with(ln, ".webp") || ends_with(ln, ".gif")) {
    return "image";
  }
  if (lm.rfind("audio/", 0) == 0 || ends_with(ln, ".m4a") ||
      ends_with(ln, ".mp3") || ends_with(ln, ".wav") ||
      ends_with(ln, ".ogg") || ends_with(ln, ".aac")) {
    return "audio";
  }
  return "attachment";
}

fs::path BlobStore::path_for(std::string_view sha256) const {
  if (!Sha256::is_valid_hex(sha256)) {
    throw CoreError("bad_request", "Invalid blob SHA-256 identifier");
  }
  const std::string hex(sha256);
  return blobs_dir() / hex.substr(0, 2) / hex;
}

BlobRecord BlobStore::upsert_blob_row(Database& db, const std::string& sha256,
                                      int64_t size, const std::string& mime,
                                      const std::string& kind, bool pinned,
                                      bool deduplicated) {
  const int64_t now = now_ms();
  const std::string clean_mime =
      mime.empty() ? "application/octet-stream" : mime;
  Statement stmt(
      db,
      "INSERT INTO blobs(sha256, size, mime, kind, local_state, remote_synced, "
      "pinned, last_accessed_at, created_at) "
      "VALUES(?, ?, ?, ?, 'local', 0, ?, ?, ?) "
      "ON CONFLICT(sha256) DO UPDATE SET "
      "local_state = 'local', "
      "size = excluded.size, "
      "mime = CASE WHEN blobs.local_state != 'local' OR blobs.mime = '' OR "
      "blobs.mime = 'application/octet-stream' THEN excluded.mime "
      "ELSE blobs.mime END, "
      "kind = CASE WHEN blobs.local_state != 'local' OR "
      "blobs.kind = 'attachment' THEN excluded.kind ELSE blobs.kind END, "
      "pinned = MAX(blobs.pinned, excluded.pinned), "
      "last_accessed_at = excluded.last_accessed_at;");
  stmt.bind_text_static(1, sha256);
  stmt.bind_int64(2, size);
  stmt.bind_text_static(3, clean_mime);
  stmt.bind_text_static(4, kind);
  stmt.bind_int(5, pinned ? 1 : 0);
  stmt.bind_int64(6, now);
  stmt.bind_int64(7, now);
  stmt.step_done();

  BlobRecord rec;
  rec.sha256 = sha256;
  rec.size = size;
  rec.mime = clean_mime;
  rec.kind = kind;
  rec.local_state = "local";
  rec.pinned = pinned;
  rec.last_accessed_at = now;
  rec.created_at = now;
  rec.deduplicated = deduplicated;
  return rec;
}

BlobStore::PublishRollback::~PublishRollback() {
  for (const auto& path : paths_) remove_path_quietly(path);
}

void BlobStore::PublishRollback::track(const fs::path& path) {
  paths_.push_back(path);
}

BlobRecord BlobStore::put_file(Database& db, const fs::path& source,
                               const std::string& mime,
                               const std::string& kind, bool pinned,
                               PublishRollback* rollback) {
  if (!is_valid_kind(kind)) {
    throw CoreError("bad_request", "Unknown blob kind: " + kind);
  }
  int64_t expected_size = 0;
  std::string err;
  if (!regular_file_size(source, expected_size, err)) {
    throw CoreError("file_not_found", err);
  }
  const int64_t limit = max_bytes_for_kind(kind);
  if (expected_size > limit) {
    throw CoreError("asset_too_large",
                    "File exceeds maximum allowed blob size");
  }

  ensure_directory(tmp_dir(), "storage_failed");
  const fs::path temp_path = tmp_dir() / ("blob-" + new_uuidv7() + ".part");
  TempPath guard(temp_path);

  std::ifstream in(source, std::ios::binary);
  if (!in) {
    throw CoreError("file_not_found",
                    "Unable to open source file: " + source.string());
  }

  ExclusiveFile out;
  if (!out.open_exclusive(temp_path, true, err)) {
    throw CoreError("storage_failed", "Unable to stage blob file: " + err);
  }

  Sha256 hasher;
  std::vector<char> buffer(kAssetCopyChunkBytes);
  int64_t copied = 0;
  while (in) {
    in.read(buffer.data(), static_cast<std::streamsize>(buffer.size()));
    const std::streamsize got = in.gcount();
    if (got > 0) {
      copied += static_cast<int64_t>(got);
      if (copied > limit) {
        out.close_quietly();
        throw CoreError("asset_too_large",
                        "File grew beyond maximum allowed blob size");
      }
      hasher.update(buffer.data(), static_cast<size_t>(got));
      if (!out.write_all(buffer.data(), static_cast<size_t>(got), err)) {
        out.close_quietly();
        throw CoreError("storage_failed", "Unable to write staged blob: " + err);
      }
    }
  }
  if (in.bad()) {
    out.close_quietly();
    throw CoreError("storage_failed", "I/O error reading source file");
  }
  if (!out.sync_and_close(err)) {
    throw CoreError("storage_failed", "Unable to sync staged blob: " + err);
  }

  const std::string sha256 = hasher.final_hex();
  BlobRecord rec = adopt_temp_file(db, temp_path, sha256, copied, mime, kind,
                                   pinned, rollback);
  guard.release();
  return rec;
}

BlobRecord BlobStore::put_bytes(Database& db, const void* data, size_t size,
                                const std::string& mime,
                                const std::string& kind, bool pinned,
                                PublishRollback* rollback) {
  if (!is_valid_kind(kind)) {
    throw CoreError("bad_request", "Unknown blob kind: " + kind);
  }
  const int64_t limit = max_bytes_for_kind(kind);
  if (static_cast<int64_t>(size) > limit) {
    throw CoreError("asset_too_large", "Blob exceeds maximum allowed size");
  }
  const std::string sha256 = Sha256::hash_hex(data, size);
  const fs::path final_path = path_for(sha256);

  // Dedup only when the existing content-addressed file still matches the
  // expected hash, so a corrupted same-size file gets replaced safely.
  std::string err;
  if (file_matches_sha256(final_path, static_cast<int64_t>(size), sha256)) {
    return upsert_blob_row(db, sha256, static_cast<int64_t>(size), mime, kind,
                           pinned, true);
  }

  ensure_directory(tmp_dir(), "storage_failed");
  const fs::path temp_path = tmp_dir() / ("blob-" + new_uuidv7() + ".part");
  TempPath guard(temp_path);

  ExclusiveFile out;
  if (!out.open_exclusive(temp_path, true, err)) {
    throw CoreError("storage_failed", "Unable to stage blob: " + err);
  }
  if (size > 0 && !out.write_all(data, size, err)) {
    out.close_quietly();
    throw CoreError("storage_failed", "Unable to write blob: " + err);
  }
  if (!out.sync_and_close(err)) {
    throw CoreError("storage_failed", "Unable to sync blob: " + err);
  }

  BlobRecord rec = adopt_temp_file(db, temp_path, sha256,
                                   static_cast<int64_t>(size), mime, kind,
                                   pinned, rollback);
  guard.release();
  return rec;
}

BlobRecord BlobStore::register_local_blob(Database& db,
                                          const std::string& sha256,
                                          int64_t size,
                                          const std::string& mime,
                                          const std::string& kind,
                                          bool pinned) {
  if (!Sha256::is_valid_hex(sha256)) {
    throw CoreError("bad_request", "Invalid SHA-256 hash");
  }
  if (!is_valid_kind(kind)) {
    throw CoreError("bad_request", "Unknown blob kind: " + kind);
  }
  if (size < 0) {
    throw CoreError("bad_request", "Invalid blob size");
  }
  const fs::path target = path_for(sha256);
  if (!file_matches_sha256(target, size, sha256)) {
    throw CoreError("storage_failed",
                    "Existing local blob does not match package metadata");
  }
  return upsert_blob_row(db, sha256, size, mime, kind, pinned, true);
}

BlobRecord BlobStore::adopt_temp_file(Database& db, const fs::path& temp_file,
                                      const std::string& sha256, int64_t size,
                                      const std::string& mime,
                                      const std::string& kind, bool pinned,
                                      PublishRollback* rollback) {
  if (!Sha256::is_valid_hex(sha256)) {
    throw CoreError("bad_request", "Invalid SHA-256 hash");
  }
  if (!is_valid_kind(kind)) {
    throw CoreError("bad_request", "Unknown blob kind: " + kind);
  }
  const fs::path target = path_for(sha256);
  if (temp_file == target) {
    return register_local_blob(db, sha256, size, mime, kind, pinned);
  }
  std::string err;
  bool deduplicated = false;
  bool published_target = false;

  if (file_matches_sha256(target, size, sha256)) {
    remove_path_quietly(temp_file);
    deduplicated = true;
  } else {
    ensure_directory(target.parent_path(), "storage_failed");
    const PublishStatus pub = publish_temp_file(temp_file, target, false, err);
    if (pub == PublishStatus::kExists) {
      if (file_matches_sha256(target, size, sha256)) {
        remove_path_quietly(temp_file);
        deduplicated = true;
      } else {
        // Corrupt existing target: overwrite safely.
        const PublishStatus pub2 =
            publish_temp_file(temp_file, target, true, err);
        if (pub2 != PublishStatus::kOk) {
          remove_path_quietly(temp_file);
          throw CoreError("storage_failed",
                          "Unable to publish blob file: " + err);
        }
        published_target = true;
      }
    } else if (pub != PublishStatus::kOk) {
      remove_path_quietly(temp_file);
      throw CoreError("storage_failed", "Unable to publish blob file: " + err);
    } else {
      published_target = true;
    }
  }

  PublishRollback local_rollback;
  if (published_target) {
    if (rollback) rollback->track(target);
    else local_rollback.track(target);
  }
  BlobRecord rec =
      upsert_blob_row(db, sha256, size, mime, kind, pinned, deduplicated);
  local_rollback.disarm();
  return rec;
}

void BlobStore::register_remote_blob(Database& db, const std::string& sha256,
                                     int64_t size, const std::string& mime,
                                     const std::string& kind) {
  if (!Sha256::is_valid_hex(sha256) || !is_valid_kind(kind) || size < 0) {
    throw CoreError("bad_request", "Invalid remote blob metadata");
  }
  const int64_t now = now_ms();
  Statement stmt(
      db,
      "INSERT INTO blobs(sha256, size, mime, kind, local_state, remote_synced, "
      "pinned, last_accessed_at, created_at) "
      "VALUES(?, ?, ?, ?, 'remote', 1, 0, ?, ?) "
      "ON CONFLICT(sha256) DO UPDATE SET remote_synced = 1;");
  const std::string clean_mime =
      mime.empty() ? "application/octet-stream" : mime;
  stmt.bind_text_static(1, sha256);
  stmt.bind_int64(2, size);
  stmt.bind_text_static(3, clean_mime);
  stmt.bind_text_static(4, kind);
  stmt.bind_int64(5, now);
  stmt.bind_int64(6, now);
  stmt.step_done();
}

std::optional<BlobRecord> BlobStore::get_record(Database& db,
                                                std::string_view sha256) const {
  if (!Sha256::is_valid_hex(sha256)) return std::nullopt;
  Statement stmt(
      db,
      "SELECT sha256, size, mime, kind, local_state, remote_synced, pinned, "
      "last_accessed_at, created_at FROM blobs WHERE sha256 = ? LIMIT 1;");
  stmt.bind_text_static(1, sha256);
  if (!stmt.step_row()) return std::nullopt;
  BlobRecord rec;
  rec.sha256 = stmt.column_text(0);
  rec.size = stmt.column_int64(1);
  rec.mime = stmt.column_text(2);
  rec.kind = stmt.column_text(3);
  rec.local_state = stmt.column_text(4);
  rec.remote_synced = stmt.column_int(5) != 0;
  rec.pinned = stmt.column_int(6) != 0;
  rec.last_accessed_at = stmt.column_int64(7);
  rec.created_at = stmt.column_int64(8);
  return rec;
}

bool BlobStore::has_local_file(std::string_view sha256) const {
  if (!Sha256::is_valid_hex(sha256)) return false;
  return is_regular_file_path(path_for(sha256));
}

int64_t BlobStore::extract_to_file(Database& db, std::string_view sha256,
                                   const fs::path& target,
                                   bool overwrite) const {
  const auto rec = get_record(db, sha256);
  if (!rec) {
    throw CoreError("asset_not_found", "Blob metadata not found");
  }
  if (rec->local_state != "local") {
    throw CoreError("blob_not_downloaded",
                    "Blob is not cached locally (state=" + rec->local_state + ")");
  }
  const fs::path src = path_for(sha256);
  if (!is_regular_file_path(src)) {
    throw CoreError("asset_not_found", "Local blob file is missing on disk");
  }
  int64_t disk_size = 0;
  std::string size_err;
  if (!regular_file_size(src, disk_size, size_err) || disk_size != rec->size) {
    throw CoreError("storage_failed", "Local blob size does not match metadata");
  }

  const fs::path parent = target.parent_path();
  if (!parent.empty() && !is_directory_path(parent)) {
    throw CoreError("target_directory_missing",
                    "Export target directory does not exist");
  }
  {
    std::error_code ec;
    const fs::file_status st = fs::symlink_status(target, ec);
    if (!ec && st.type() != fs::file_type::not_found) {
      if (!overwrite || st.type() != fs::file_type::regular) {
        throw CoreError("target_exists", "Export target already exists");
      }
    }
  }

  const fs::path temp =
      (parent.empty() ? fs::path(".") : parent) /
      (target.filename().string() + ".tmp-" + new_uuidv7());
  TempPath guard(temp);

  std::ifstream in(src, std::ios::binary);
  if (!in) {
    throw CoreError("asset_not_found", "Unable to open blob for extraction");
  }
  ExclusiveFile out;
  std::string err;
  if (!out.open_exclusive(temp, false, err)) {
    throw CoreError("storage_export_failed",
                    "Unable to create extraction temp file: " + err);
  }
  std::vector<char> chunk(kAssetCopyChunkBytes);
  Sha256 hasher;
  int64_t total = 0;
  while (in) {
    in.read(chunk.data(), static_cast<std::streamsize>(chunk.size()));
    const std::streamsize got = in.gcount();
    if (got > 0) {
      if (!out.write_all(chunk.data(), static_cast<size_t>(got), err)) {
        out.close_quietly();
        throw CoreError("storage_export_failed",
                        "Unable to write extracted blob: " + err);
      }
      hasher.update(chunk.data(), static_cast<size_t>(got));
      total += static_cast<int64_t>(got);
    }
  }
  if (in.bad()) {
    out.close_quietly();
    throw CoreError("storage_export_failed", "I/O error reading blob");
  }
  if (total != rec->size || hasher.final_hex() != rec->sha256) {
    out.close_quietly();
    throw CoreError("storage_failed", "Local blob failed integrity verification");
  }
  if (!out.sync_and_close(err)) {
    throw CoreError("storage_export_failed",
                    "Unable to sync extracted blob: " + err);
  }
  const PublishStatus pub = publish_temp_file(temp, target, overwrite, err);
  if (pub == PublishStatus::kExists) {
    throw CoreError("target_exists", "Export target already exists");
  }
  if (pub != PublishStatus::kOk) {
    throw CoreError("storage_export_failed",
                    "Unable to publish extracted blob: " + err);
  }
  guard.release();
  return total;
}

std::string BlobStore::read_bytes(std::string_view sha256,
                                  int64_t max_bytes) const {
  const fs::path src = path_for(sha256);
  int64_t size = 0;
  std::string err;
  if (!regular_file_size(src, size, err)) {
    throw CoreError("asset_not_found", "Blob file missing: " + err);
  }
  if (size > max_bytes) {
    throw CoreError("asset_too_large", "Blob exceeds in-memory read limit");
  }
  std::ifstream in(src, std::ios::binary);
  if (!in) {
    throw CoreError("asset_not_found", "Unable to open blob file");
  }
  std::string out(static_cast<size_t>(size), '\0');
  if (size > 0) {
    in.read(out.data(), static_cast<std::streamsize>(size));
    if (in.gcount() != static_cast<std::streamsize>(size)) {
      throw CoreError("storage_failed", "Short read on blob file");
    }
  }
  Sha256 hasher;
  if (size > 0) hasher.update(out.data(), out.size());
  if (hasher.final_hex() != sha256) {
    throw CoreError("storage_failed", "Blob failed integrity verification");
  }
  return out;
}

void BlobStore::touch_access(Database& db, std::string_view sha256,
                             bool read_only) const {
  if (read_only || !Sha256::is_valid_hex(sha256)) return;
  try {
    Statement stmt(db,
                   "UPDATE blobs SET last_accessed_at = ? WHERE sha256 = ?;");
    stmt.bind_int64(1, now_ms());
    stmt.bind_text_static(2, sha256);
    stmt.step_done();
  } catch (...) {
  }
}

std::vector<std::string> BlobStore::parse_audio_note_blob_refs(
    std::string_view raw) {
  std::vector<std::string> refs;
  if (raw.empty()) return refs;
  const nlohmann::json parsed =
      nlohmann::json::parse(raw.begin(), raw.end(), nullptr, false);
  const nlohmann::json* sessions = nullptr;
  if (parsed.is_array()) {
    sessions = &parsed;
  } else if (parsed.is_object()) {
    auto it = parsed.find("sessions");
    if (it != parsed.end() && it->is_array()) sessions = &(*it);
  }
  if (!sessions) return refs;
  for (const auto& entry : *sessions) {
    if (!entry.is_object()) continue;
    auto it = entry.find("assetId");
    if (it != entry.end() && it->is_string()) {
      const std::string sha = it->get<std::string>();
      if (Sha256::is_valid_hex(sha)) refs.push_back(sha);
    }
  }
  return refs;
}

std::unordered_set<std::string> BlobStore::collect_audio_note_blob_refs(
    Database& db) {
  std::unordered_set<std::string> refs;
  Statement stmt(db,
                 "SELECT value FROM settings WHERE key LIKE 'audioNotes.%';");
  while (stmt.step_row()) {
    const std::string raw = stmt.column_text(0);
    const auto parsed = parse_audio_note_blob_refs(raw);
    refs.insert(parsed.begin(), parsed.end());
  }
  return refs;
}

BlobGcStats BlobStore::gc_orphans(
    Database& db, int64_t grace_ms,
    std::vector<fs::path>* deferred_unlinks) const {
  BlobGcStats stats;
  const int64_t cutoff = now_ms() - std::max<int64_t>(0, grace_ms);
  const auto audio_refs = collect_audio_note_blob_refs(db);

  // Single SQL mark query across all foreign-key references in workspace.sqlite.
  const bool has_opb = table_exists(db, "outline_page_blobs");
  Statement find_stmt(
      db,
      has_opb
          ? "SELECT b.sha256, b.size FROM blobs b "
            "WHERE b.created_at <= ? "
            "  AND NOT EXISTS (SELECT 1 FROM documents d WHERE d.source_blob = b.sha256) "
            "  AND NOT EXISTS (SELECT 1 FROM elements e WHERE e.blob_sha256 = b.sha256) "
            "  AND NOT EXISTS (SELECT 1 FROM memo_attachments m WHERE m.blob_sha256 = b.sha256) "
            "  AND NOT EXISTS (SELECT 1 FROM outline_page_blobs opb WHERE opb.blob_sha256 = b.sha256);"
          : "SELECT b.sha256, b.size FROM blobs b "
            "WHERE b.created_at <= ? "
            "  AND NOT EXISTS (SELECT 1 FROM documents d WHERE d.source_blob = b.sha256) "
            "  AND NOT EXISTS (SELECT 1 FROM elements e WHERE e.blob_sha256 = b.sha256) "
            "  AND NOT EXISTS (SELECT 1 FROM memo_attachments m WHERE m.blob_sha256 = b.sha256);");
  find_stmt.bind_int64(1, cutoff);
  std::vector<std::pair<std::string, int64_t>> orphans;
  while (find_stmt.step_row()) {
    const std::string sha = find_stmt.column_text(0);
    if (audio_refs.find(sha) != audio_refs.end()) continue;
    orphans.emplace_back(sha, find_stmt.column_int64(1));
  }
  if (orphans.empty()) return stats;

  Statement del_stmt(db, "DELETE FROM blobs WHERE sha256 = ?;");
  for (const auto& [sha, sz] : orphans) {
    del_stmt.reset();
    del_stmt.bind_text_static(1, sha);
    del_stmt.step_done();
    const fs::path path = path_for(sha);
    if (deferred_unlinks) deferred_unlinks->push_back(path);
    else remove_path_quietly(path);
    ++stats.removed_count;
    stats.reclaimed_bytes += sz;
  }
  return stats;
}

BlobGcStats BlobStore::reclaim_candidates(
    Database& db, const std::vector<std::string>& candidates,
    std::vector<fs::path>* deferred_unlinks) const {
  BlobGcStats stats;
  if (candidates.empty()) return stats;
  const auto audio_refs = collect_audio_note_blob_refs(db);
  std::unordered_set<std::string> seen;

  const bool has_opb = table_exists(db, "outline_page_blobs");
  Statement chk_stmt(
      db,
      has_opb
          ? "SELECT b.size, "
            "  (SELECT COUNT(*) FROM documents d WHERE d.source_blob = b.sha256) + "
            "  (SELECT COUNT(*) FROM elements e WHERE e.blob_sha256 = b.sha256) + "
            "  (SELECT COUNT(*) FROM memo_attachments m WHERE m.blob_sha256 = b.sha256) + "
            "  (SELECT COUNT(*) FROM outline_page_blobs opb WHERE opb.blob_sha256 = b.sha256) "
            "FROM blobs b WHERE b.sha256 = ? LIMIT 1;"
          : "SELECT b.size, "
            "  (SELECT COUNT(*) FROM documents d WHERE d.source_blob = b.sha256) + "
            "  (SELECT COUNT(*) FROM elements e WHERE e.blob_sha256 = b.sha256) + "
            "  (SELECT COUNT(*) FROM memo_attachments m WHERE m.blob_sha256 = b.sha256) "
            "FROM blobs b WHERE b.sha256 = ? LIMIT 1;");
  Statement del_stmt(db, "DELETE FROM blobs WHERE sha256 = ?;");

  for (const auto& sha : candidates) {
    if (!Sha256::is_valid_hex(sha) || !seen.insert(sha).second) continue;
    if (audio_refs.find(sha) != audio_refs.end()) continue;
    chk_stmt.reset();
    chk_stmt.bind_text_static(1, sha);
    if (!chk_stmt.step_row()) continue;
    const int64_t sz = chk_stmt.column_int64(0);
    const int64_t refs = chk_stmt.column_int64(1);
    if (refs > 0) continue;
    del_stmt.reset();
    del_stmt.bind_text_static(1, sha);
    del_stmt.step_done();
    const fs::path path = path_for(sha);
    if (deferred_unlinks) deferred_unlinks->push_back(path);
    else remove_path_quietly(path);
    ++stats.removed_count;
    stats.reclaimed_bytes += sz;
  }
  return stats;
}

BlobGcStats BlobStore::evict_lru(
    Database& db, int64_t target_free_bytes,
    std::vector<fs::path>* deferred_unlinks) const {
  BlobGcStats stats;
  if (target_free_bytes <= 0) return stats;

  Statement find_stmt(
      db,
      "SELECT sha256, size FROM blobs "
      "WHERE local_state = 'local' AND remote_synced = 1 AND pinned = 0 "
      "ORDER BY last_accessed_at ASC;");
  std::vector<std::pair<std::string, int64_t>> victims;
  while (find_stmt.step_row()) {
    victims.emplace_back(find_stmt.column_text(0), find_stmt.column_int64(1));
  }

  Statement upd_stmt(
      db, "UPDATE blobs SET local_state = 'evicted' WHERE sha256 = ?;");
  for (const auto& [sha, sz] : victims) {
    if (stats.reclaimed_bytes >= target_free_bytes) break;
    upd_stmt.reset();
    upd_stmt.bind_text_static(1, sha);
    upd_stmt.step_done();
    const fs::path path = path_for(sha);
    if (deferred_unlinks) deferred_unlinks->push_back(path);
    else remove_path_quietly(path);
    ++stats.removed_count;
    stats.reclaimed_bytes += sz;
  }
  return stats;
}

void BlobStore::remove_deferred_unlinks(
    std::vector<fs::path>& deferred_unlinks) {
  for (const auto& path : deferred_unlinks) {
    remove_path_quietly(path);
  }
  deferred_unlinks.clear();
}

StagedBlob BlobStore::stage_file_to_temp(const fs::path& source,
                                          const std::string& kind) const {
  if (!is_valid_kind(kind)) {
    throw CoreError("bad_request", "Unknown blob kind: " + kind);
  }
  const int64_t limit = max_bytes_for_kind(kind);

  std::string err;
  int64_t expected_size = 0;
  if (!regular_file_size(source, expected_size, err)) {
    throw CoreError("file_not_found", err);
  }
  if (expected_size > limit) {
    throw CoreError("asset_too_large",
                    "File exceeds maximum allowed blob size");
  }

  ensure_directory(tmp_dir(), "storage_failed");
  const fs::path temp_path = tmp_dir() / ("blob-" + new_uuidv7() + ".part");
  TempPath guard(temp_path);

  std::ifstream in(source, std::ios::binary);
  if (!in) {
    throw CoreError("file_not_found",
                    "Unable to open source file: " + source.string());
  }

  ExclusiveFile out;
  if (!out.open_exclusive(temp_path, true, err)) {
    throw CoreError("storage_failed", "Unable to stage blob file: " + err);
  }

  Sha256 hasher;
  std::vector<char> buffer(kAssetCopyChunkBytes);
  int64_t copied = 0;
  while (in) {
    in.read(buffer.data(), static_cast<std::streamsize>(buffer.size()));
    const std::streamsize got = in.gcount();
    if (got > 0) {
      copied += static_cast<int64_t>(got);
      if (copied > limit) {
        out.close_quietly();
        throw CoreError("asset_too_large",
                        "File grew beyond maximum allowed blob size");
      }
      hasher.update(buffer.data(), static_cast<size_t>(got));
      if (!out.write_all(buffer.data(), static_cast<size_t>(got), err)) {
        out.close_quietly();
        throw CoreError("storage_failed", "Unable to write staged blob: " + err);
      }
    }
  }
  if (in.bad()) {
    out.close_quietly();
    throw CoreError("storage_failed", "I/O error reading source file");
  }
  if (!out.sync_and_close(err)) {
    throw CoreError("storage_failed", "Unable to sync staged blob: " + err);
  }

  StagedBlob staged{temp_path, hasher.final_hex(), copied};
  guard.release();
  return staged;
}

void BlobStore::cleanup_tmp_dir(int64_t min_age_ms) const {
  std::error_code ec;
  if (!fs::exists(tmp_dir(), ec)) return;
  const auto now_ft = fs::file_time_type::clock::now();
  for (const auto& entry : fs::directory_iterator(tmp_dir(), ec)) {
    if (ec) break;
    if (min_age_ms > 0) {
      std::error_code t_ec;
      const auto mtime = fs::last_write_time(entry.path(), t_ec);
      if (t_ec) continue;
      const auto age_ms = std::chrono::duration_cast<std::chrono::milliseconds>(
                              now_ft - mtime)
                              .count();
      if (age_ms < min_age_ms) continue;
    }
    remove_tree_quietly(entry.path());
  }
}

}  // namespace meowo
