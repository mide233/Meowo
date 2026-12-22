#pragma once

#include "common/sqlite.h"
#include "common/util.h"
#include "workspace_schema.h"

#include <cstdint>
#include <memory>
#include <optional>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

namespace meowo {

// ---------------------------------------------------------------------------
// EnvelopeCipher — Pluggable E2EE boundary (Plain passthrough or AEAD E2EE).
// Remote blob identifiers use HMAC-SHA256(key, sha256) so untrusted servers
// cannot correlate plaintext file fingerprints.
// ---------------------------------------------------------------------------
class EnvelopeCipher {
 public:
  virtual ~EnvelopeCipher() = default;
  virtual std::string mode_name() const = 0;
  virtual std::string remote_blob_id(std::string_view plaintext_sha256) const = 0;
  virtual std::vector<uint8_t> seal(const uint8_t* plaintext, size_t size,
                                    std::string_view aad) const = 0;
  virtual std::vector<uint8_t> open(const uint8_t* ciphertext, size_t size,
                                    std::string_view aad) const = 0;
};

class PlainEnvelopeCipher final : public EnvelopeCipher {
 public:
  std::string mode_name() const override { return "plain"; }
  std::string remote_blob_id(std::string_view sha) const override {
    return std::string(sha);
  }
  std::vector<uint8_t> seal(const uint8_t* data, size_t size,
                            std::string_view) const override {
    return std::vector<uint8_t>(data, data + size);
  }
  std::vector<uint8_t> open(const uint8_t* data, size_t size,
                            std::string_view) const override {
    return std::vector<uint8_t>(data, data + size);
  }
};

// Keyed HMAC-authenticated streaming envelope cipher (MWENC001) ready for
// E2EE cloud sync & encrypted backups; uses HMAC-SHA256 remote blob IDs +
// SHA-256 CTR keystream + HMAC-SHA256 authentication tag.
class HmacStreamEnvelopeCipher final : public EnvelopeCipher {
 public:
  explicit HmacStreamEnvelopeCipher(std::string master_key);
  std::string mode_name() const override { return "e2ee"; }
  std::string remote_blob_id(std::string_view sha) const override;
  std::vector<uint8_t> seal(const uint8_t* plaintext, size_t size,
                            std::string_view aad) const override;
  std::vector<uint8_t> open(const uint8_t* ciphertext, size_t size,
                            std::string_view aad) const override;

 private:
  std::string key_;
};

// ---------------------------------------------------------------------------
// SyncTransport — Pluggable transport supporting both Object Stores (WebDAV/S3)
// and Self-Hosted Delta Sync Servers.
// ---------------------------------------------------------------------------
struct SyncDeltaPacket {
  std::string source_device_id;
  int64_t from_seq = 0;
  int64_t to_seq = 0;
  std::vector<uint8_t> payload;  // sealed JSON delta
};

class SyncTransport {
 public:
  virtual ~SyncTransport() = default;
  virtual void push_delta(const SyncDeltaPacket& packet) = 0;
  virtual std::vector<SyncDeltaPacket> pull_deltas(
      const std::string& device_id, int64_t after_cursor) = 0;
  virtual void put_blob(const std::string& remote_id,
                        const std::vector<uint8_t>& data) = 0;
  virtual std::optional<std::vector<uint8_t>> get_blob(
      const std::string& remote_id) = 0;
};

// Deterministic in-memory transport for two-device concurrent offline sync
// verification tests.
class MemorySyncTransport final : public SyncTransport {
 public:
  void push_delta(const SyncDeltaPacket& packet) override;
  std::vector<SyncDeltaPacket> pull_deltas(const std::string& device_id,
                                           int64_t after_cursor) override;
  void put_blob(const std::string& remote_id,
                const std::vector<uint8_t>& data) override;
  std::optional<std::vector<uint8_t>> get_blob(
      const std::string& remote_id) override;

  size_t total_deltas() const { return deltas_.size(); }

 private:
  std::vector<SyncDeltaPacket> deltas_;
  std::unordered_map<std::string, std::vector<uint8_t>> blobs_;
};

// ---------------------------------------------------------------------------
// Delta Pack & Apply (Entity-level HLC LWW + Long-Text Conflict Copy)
// ---------------------------------------------------------------------------
struct SyncApplyStats {
  int64_t applied_rows = 0;
  int64_t skipped_stale = 0;
  int64_t conflict_copies = 0;
};

// Packs all rows with `local_seq > since_local_seq` across all syncable tables
// into a deterministic JSON delta envelope.
json pack_sync_delta(Database& db, const SyncMetaState& sync,
                     int64_t since_local_seq);

// Applies a remote JSON delta inside a single Transaction using deterministic
// HLC LWW resolution, generating a preserved Conflict Copy whenever both local
// and remote concurrently edited the same long Markdown body (`pages.body_markdown`,
// text `elements`, or `memos`) since `last_synced_seq`.
SyncApplyStats apply_sync_delta(Database& db, SyncMetaState& sync,
                                const json& delta,
                                int64_t last_synced_local_seq = 0);

}  // namespace meowo
