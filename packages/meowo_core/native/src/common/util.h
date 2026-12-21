#pragma once

#include <nlohmann/json.hpp>

#include <cstdint>
#include <filesystem>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace meowo {

using json = nlohmann::json;

constexpr int32_t kApplicationId = 0x4D454F57;  // "MEOW"
constexpr const char* kCoreVersion = "1.0.0-alpha.23";
constexpr int kDocumentSchemaVersion = 3;
constexpr int kWorkspaceSchemaVersion = 2;
constexpr int64_t kMaxAssetBytes = 512ll * 1024ll * 1024ll;
constexpr int64_t kMaxVectorSourceBytes = 128ll * 1024ll * 1024ll;
constexpr size_t kAssetCopyChunkBytes = 1024ull * 1024ull;

int64_t now_ms();
std::string new_id();
bool safe_id(const std::string& value);
std::string trim(std::string value);

bool is_valid_utf8_view(std::string_view value);
bool is_valid_utf8(const std::string& value);
std::string sanitize_utf8(const std::string& value);
std::string truncate_utf8(const std::string& value, size_t max_bytes);
bool has_nul_byte(const std::string& value);
void write_progress_json_atomic(const std::filesystem::path& target,
                                const std::string& payload);

void ensure_directory(const std::filesystem::path& path,
                      const char* error_code = "storage_failed");
int64_t file_size_or_zero(const std::filesystem::path& path);
bool regular_file_size(const std::filesystem::path& path, int64_t& size,
                       std::string& message);
std::optional<std::string> read_small_text_file(const std::filesystem::path& path,
                                                size_t max_bytes);
bool read_utf8_text_file(const std::filesystem::path& path, size_t max_bytes,
                         std::string& out, std::string& code, std::string& message);
bool file_exists(const std::filesystem::path& path);
bool path_entry_exists(const std::filesystem::path& path);
bool is_regular_file_path(const std::filesystem::path& path);
bool is_directory_path(const std::filesystem::path& path);
void remove_path_quietly(const std::filesystem::path& path);
bool remove_file_checked(const std::filesystem::path& path, std::string& message);
void remove_tree_quietly(const std::filesystem::path& path);

enum class PublishStatus { kOk, kExists, kFailed };
// Atomically publishes |temp| at |target|. Existing directories, symlinks and
// special files are rejected; existing regular files are only replaced when
// |overwrite| is true. The caller keeps ownership of |temp| on failure.
PublishStatus publish_temp_file(const std::filesystem::path& temp,
                                const std::filesystem::path& target, bool overwrite,
                                std::string& message);

std::string json_dump(const json& value);
std::string error_json(const std::string& code, const std::string& message);
std::string json_string(const json& object, const char* key,
                        const std::string& fallback = "");

// Strict request field helpers: wrong types return bad_request instead of
// silently falling back to defaults.
std::string require_string_field(const json& object, const char* key,
                                 bool allow_empty = false);
std::optional<std::string> optional_string_field(const json& object, const char* key);
bool optional_bool_field(const json& object, const char* key, bool fallback);
std::optional<int64_t> optional_int64_field(const json& object, const char* key);
int64_t int64_field(const json& object, const char* key, int64_t fallback,
                    int64_t min_value, int64_t max_value);
std::optional<double> optional_number_field(const json& object, const char* key);
std::string require_path_field(const json& object, const char* key,
                               bool allow_empty = false);
std::optional<std::string> optional_path_field(const json& object, const char* key,
                                               bool allow_empty = true);

// Removes a temporary file or directory when leaving scope.
class TempPath {
 public:
  TempPath() = default;
  explicit TempPath(std::filesystem::path path) : path_(std::move(path)) {}
  ~TempPath();
  TempPath(const TempPath&) = delete;
  TempPath& operator=(const TempPath&) = delete;
  TempPath(TempPath&& other) noexcept : path_(std::move(other.path_)), remove_(other.remove_) {
    other.path_.clear();
    other.remove_ = false;
  }

  const std::filesystem::path& path() const { return path_; }
  void set(std::filesystem::path path, bool remove = true);
  void release() { remove_ = false; }

 private:
  std::filesystem::path path_;
  bool remove_ = true;
};

}  // namespace meowo
