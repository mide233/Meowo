#pragma once

#include <array>
#include <cstddef>
#include <cstdint>
#include <filesystem>
#include <string>
#include <string_view>

namespace meowo {

class Sha256 {
 public:
  Sha256();
  void reset();
  void update(const void* data, size_t size);
  void update(std::string_view text) { update(text.data(), text.size()); }

  std::array<uint8_t, 32> final_bytes();
  std::string final_hex();

  static std::array<uint8_t, 32> hash_bytes(const void* data, size_t size);
  static std::string hash_hex(const void* data, size_t size);
  static std::string hash_hex(std::string_view text) {
    return hash_hex(text.data(), text.size());
  }
  static std::string to_hex(const std::array<uint8_t, 32>& digest);
  static bool is_valid_hex(std::string_view hex);

  // Computes SHA-256 of a regular file via 1 MiB streaming chunks.
  // Returns false on I/O failure and populates |error|.
  static bool hash_file(const std::filesystem::path& path,
                        std::string& hex_out, int64_t& size_out,
                        std::string& error);

  // HMAC-SHA256 (used by E2EE EnvelopeCipher to derive opaque remote blob IDs
  // without leaking plaintext content hashes to untrusted storage servers).
  static std::array<uint8_t, 32> hmac_bytes(const void* key, size_t key_len,
                                            const void* data, size_t data_len);
  static std::string hmac_hex(std::string_view key, std::string_view data);

 private:
  void transform(const uint8_t block[64]);

  uint32_t state_[8];
  uint64_t bit_len_ = 0;
  uint8_t buffer_[64];
  size_t buffer_len_ = 0;
};

}  // namespace meowo
