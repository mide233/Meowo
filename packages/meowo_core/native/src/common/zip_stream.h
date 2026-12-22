#pragma once

#include <cstdint>
#include <filesystem>
#include <functional>
#include <string>
#include <string_view>
#include <unordered_map>
#include <vector>

namespace meowo {

enum class ZipCompression : uint16_t {
  kStore = 0,
  kDeflate = 8,
};

struct ZipWriteEntryStats {
  std::string name;
  uint64_t uncompressed_size = 0;
  uint64_t compressed_size = 0;
  uint32_t crc32 = 0;
  std::string sha256;
  ZipCompression method = ZipCompression::kStore;
};

// Single-pass streaming ZIP64 writer backed by ExclusiveFile + zlib.
// Computes both CRC32 and SHA-256 on the fly without re-reading inputs.
class ZipWriter {
 public:
  ZipWriter();
  ~ZipWriter();
  ZipWriter(const ZipWriter&) = delete;
  ZipWriter& operator=(const ZipWriter&) = delete;

  void open(const std::filesystem::path& temp_output_path,
            bool private_mode = false);

  ZipWriteEntryStats write_bytes(std::string_view entry_name,
                                 const void* data, size_t size,
                                 ZipCompression method);

  ZipWriteEntryStats write_string(std::string_view entry_name,
                                  std::string_view text,
                                  ZipCompression method = ZipCompression::kDeflate) {
    return write_bytes(entry_name, text.data(), text.size(), method);
  }

  // Streams a regular file in 1 MiB chunks. Optional |cancel_check| aborts
  // early with CoreError("cancelled", ...).
  ZipWriteEntryStats write_file(
      std::string_view entry_name, const std::filesystem::path& source_path,
      ZipCompression method,
      const std::function<bool()>& cancel_check = {});

  // Writes Central Directory + ZIP64 EOCD + EOCD, fsyncs, and closes.
  // Returns total archive byte size.
  uint64_t finish();
  void abort();

  static ZipCompression smart_compression_for_mime(std::string_view mime,
                                                   std::string_view name);

 private:
  struct CentralRecord {
    std::string name;
    uint16_t method = 0;
    uint32_t crc32 = 0;
    uint64_t compressed_size = 0;
    uint64_t uncompressed_size = 0;
    uint64_t local_header_offset = 0;
  };

  struct Impl;
  std::unique_ptr<Impl> impl_;
  std::vector<CentralRecord> records_;
  std::unordered_map<std::string, size_t> seen_names_;
  uint64_t offset_ = 0;
  bool finished_ = false;

  void write_raw(const void* data, size_t size);
  void write_local_header(std::string_view name, uint16_t method);
  void write_data_descriptor(uint32_t crc, uint64_t comp_size,
                             uint64_t uncomp_size);
};

struct ZipReadEntry {
  std::string name;
  uint16_t method = 0;
  uint32_t crc32 = 0;
  uint64_t compressed_size = 0;
  uint64_t uncompressed_size = 0;
  uint64_t local_header_offset = 0;
};

// Streaming ZIP64 reader with strict path-traversal protection, bounded memory
// reads, CRC32 verification, and on-the-fly SHA-256 verification.
class ZipReader {
 public:
  ZipReader() = default;
  ~ZipReader();
  ZipReader(const ZipReader&) = delete;
  ZipReader& operator=(const ZipReader&) = delete;

  void open(const std::filesystem::path& path);
  void close();

  uint64_t archive_size() const { return file_size_; }
  const std::vector<ZipReadEntry>& entries() const { return entries_; }
  const ZipReadEntry* find(std::string_view name) const;

  // Reads an entry into memory (verifies CRC32, rejects > max_bytes).
  std::string read_entry_bytes(const ZipReadEntry& entry, size_t max_bytes,
                               std::string* sha256_out = nullptr) const;

  // Streams an entry to a newly created exclusive temp file while verifying
  // CRC32 and computing SHA-256. Returns uncompressed bytes written.
  uint64_t extract_entry_to_file(
      const ZipReadEntry& entry, const std::filesystem::path& temp_target,
      uint64_t max_bytes, std::string& sha256_out,
      const std::function<bool()>& cancel_check = {}) const;

  // Verifies entry stream (CRC32 + SHA-256) without writing to disk.
  std::string verify_entry_sha256(
      const ZipReadEntry& entry, uint64_t max_bytes,
      const std::function<bool()>& cancel_check = {}) const;

  static bool is_safe_entry_name(std::string_view name);

 private:
  std::filesystem::path path_;
  uint64_t file_size_ = 0;
  std::vector<ZipReadEntry> entries_;
  std::unordered_map<std::string, size_t> index_;

  void stream_entry(
      const ZipReadEntry& entry, uint64_t max_bytes,
      const std::function<void(const uint8_t*, size_t)>& sink,
      std::string& sha256_out,
      const std::function<bool()>& cancel_check) const;
};

}  // namespace meowo
