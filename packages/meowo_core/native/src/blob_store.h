#pragma once

#include "common/sqlite.h"
#include "common/util.h"

#include <cstdint>
#include <filesystem>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_set>
#include <vector>

namespace meowo {

constexpr int64_t kMaxBookBlobBytes = 2ll * 1024ll * 1024ll * 1024ll;   // 2 GiB
constexpr int64_t kMaxAssetBlobBytes = 256ll * 1024ll * 1024ll;         // 256 MiB

struct BlobRecord {
  std::string sha256;
  int64_t size = 0;
  std::string mime;
  std::string kind;         // book_pdf | book_epub | image | audio | attachment
  std::string local_state;  // local | remote | evicted
  bool remote_synced = false;
  bool pinned = false;
  int64_t last_accessed_at = 0;
  int64_t created_at = 0;
  bool deduplicated = false;
};

struct StagedBlob {
  std::filesystem::path temp_path;
  std::string sha256;
  int64_t size = 0;
};

struct BlobGcStats {
  int64_t removed_count = 0;
  int64_t reclaimed_bytes = 0;
};

// Content-addressed immutable binary store at <root>/blobs/<sha256[0..1]>/<sha256>
// paired with the `blobs` metadata table inside workspace.sqlite.
class BlobStore {
 public:
  explicit BlobStore(std::filesystem::path root);

  const std::filesystem::path& root() const { return root_; }
  std::filesystem::path blobs_dir() const { return root_ / "blobs"; }
  std::filesystem::path tmp_dir() const { return root_ / "tmp"; }

  // Returns <root>/blobs/<sha256[0..1]>/<sha256>. Throws bad_request if invalid.
  std::filesystem::path path_for(std::string_view sha256) const;

  // Streams |source| in 1 MiB chunks to tmp/, computes SHA-256, deduplicates or
  // atomically publishes into blobs/, and upserts the `blobs` row in |db|.
  // Caller may wrap in an active Transaction or let this run standalone.
  // Tracks newly created blob files so callers can remove them on rollback.
  class PublishRollback {
   public:
    PublishRollback() = default;
    ~PublishRollback();
    PublishRollback(const PublishRollback&) = delete;
    PublishRollback& operator=(const PublishRollback&) = delete;
    void track(const std::filesystem::path& path);
    void disarm() { paths_.clear(); }

   private:
    std::vector<std::filesystem::path> paths_;
  };

  BlobRecord put_file(Database& db, const std::filesystem::path& source,
                      const std::string& mime, const std::string& kind,
                      bool pinned = false,
                      PublishRollback* rollback = nullptr);

  // Writes an in-memory buffer into the content-addressed blob store.
  BlobRecord put_bytes(Database& db, const void* data, size_t size,
                       const std::string& mime, const std::string& kind,
                       bool pinned = false,
                       PublishRollback* rollback = nullptr);

  // Registers an existing file already verified at |sha256| (e.g. during ZIP
  // restore/import) without re-copying when already in blobs/.
  BlobRecord adopt_temp_file(Database& db, const std::filesystem::path& temp_file,
                             const std::string& sha256, int64_t size,
                             const std::string& mime, const std::string& kind,
                             bool pinned = false,
                             PublishRollback* rollback = nullptr);

  // Registers an existing local blob file already verified at |sha256| without
  // touching it (used when an imported package references a local blob).
  BlobRecord register_local_blob(Database& db, const std::string& sha256,
                                 int64_t size, const std::string& mime,
                                 const std::string& kind, bool pinned = false);

  // Registers a remote-only blob placeholder (local_state='remote') during sync.
  void register_remote_blob(Database& db, const std::string& sha256,
                            int64_t size, const std::string& mime,
                            const std::string& kind);

  std::optional<BlobRecord> get_record(Database& db,
                                       std::string_view sha256) const;
  bool has_local_file(std::string_view sha256) const;

  // Streams the blob to |target| via exclusive temp file + atomic publish.
  int64_t extract_to_file(Database& db, std::string_view sha256,
                          const std::filesystem::path& target,
                          bool overwrite) const;

  // Streams |source| in 1 MiB chunks to tmp/, computes SHA-256, and fsyncs
  // without touching SQLite (safe to call outside BEGIN IMMEDIATE).
  StagedBlob stage_file_to_temp(const std::filesystem::path& source,
                                const std::string& kind) const;

  // Reads a bounded blob into memory (e.g., small image/preview).
  std::string read_bytes(std::string_view sha256, int64_t max_bytes) const;

  // Updates last_accessed_at for LRU tracking (no-op if read_only).
  void touch_access(Database& db, std::string_view sha256, bool read_only) const;

  // Marks unreferenced blobs and removes their files & DB rows. When
  // |deferred_unlinks| is non-null, file paths are appended instead of unlinked
  // so callers can remove them only after the surrounding transaction commits.
  BlobGcStats gc_orphans(
      Database& db, int64_t grace_ms = 0,
      std::vector<std::filesystem::path>* deferred_unlinks = nullptr) const;

  // Reclaims ONLY the specified candidate SHA-256 blobs if they have zero
  // remaining references (never sweeps unrelated concurrent in-flight uploads).
  BlobGcStats reclaim_candidates(
      Database& db, const std::vector<std::string>& candidates,
      std::vector<std::filesystem::path>* deferred_unlinks = nullptr) const;

  // Evicts oldest unpinned synced local blobs until at least |target_free_bytes|
  // are reclaimed. Local files are unlinked and local_state becomes 'evicted'.
  BlobGcStats evict_lru(
      Database& db, int64_t target_free_bytes,
      std::vector<std::filesystem::path>* deferred_unlinks = nullptr) const;

  // Removes files whose DB rows were already committed by a deferred GC call.
  static void remove_deferred_unlinks(
      std::vector<std::filesystem::path>& deferred_unlinks);

  // Cleans orphaned temp files inside <root>/tmp/. Pass min_age_ms=0 only at
  // startup while holding the exclusive lock; use a conservative threshold
  // (e.g. 1h) during live optimize_workspace calls.
  void cleanup_tmp_dir(int64_t min_age_ms = 0) const;

  // Collects all blob SHA-256 hashes referenced by audioNotes.* settings so
  // orphan GC and delete_asset never destroy recorded voice notes.
  // Parses an audioNotes.<docId> JSON value (both current {"v":1,"sessions":[...]} and legacy array shapes) and returns all valid asset SHA-256 refs.
  static std::vector<std::string> parse_audio_note_blob_refs(std::string_view raw);

  static std::unordered_set<std::string> collect_audio_note_blob_refs(
      Database& db);

  static bool is_valid_kind(std::string_view kind);
  static int64_t max_bytes_for_kind(std::string_view kind);
  static std::string infer_kind(std::string_view mime, std::string_view name);

 private:
  std::filesystem::path root_;

  BlobRecord upsert_blob_row(Database& db, const std::string& sha256,
                             int64_t size, const std::string& mime,
                             const std::string& kind, bool pinned,
                             bool deduplicated);
};

}  // namespace meowo
