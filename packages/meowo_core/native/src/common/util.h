#pragma once

#include <nlohmann/json.hpp>

#include <cstdint>
#include <filesystem>
#include <optional>
#include <string>

namespace meowo {

using json = nlohmann::json;

constexpr int32_t kApplicationId = 0x4D454F57;  // "MEOW"
constexpr const char* kCoreVersion = "1.0.0-alpha.9";
constexpr int kDocumentSchemaVersion = 2;
constexpr int kWorkspaceSchemaVersion = 2;
constexpr int64_t kMaxAssetBytes = 512ll * 1024ll * 1024ll;
constexpr int64_t kMaxVectorSourceBytes = 128ll * 1024ll * 1024ll;
constexpr size_t kAssetCopyChunkBytes = 1024ull * 1024ull;

int64_t now_ms();
std::string new_id();
bool safe_id(const std::string& value);
std::string trim(std::string value);

void ensure_directory(const std::filesystem::path& path);
int64_t file_size_or_zero(const std::filesystem::path& path);
std::optional<std::string> read_small_text_file(const std::filesystem::path& path,
                                                size_t max_bytes);
bool file_exists(const std::filesystem::path& path);
void remove_path_quietly(const std::filesystem::path& path);
void remove_tree_quietly(const std::filesystem::path& path);

std::string json_dump(const json& value);
std::string error_json(const std::string& code, const std::string& message);
std::optional<int64_t> json_int64_or_none(const json& object, const char* key);
std::string json_string(const json& object, const char* key,
                        const std::string& fallback = "");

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
  void set(std::filesystem::path path, bool remove = true) {
    path_ = std::move(path);
    remove_ = remove;
  }
  void release() { remove_ = false; }

 private:
  std::filesystem::path path_;
  bool remove_ = true;
};

}  // namespace meowo
