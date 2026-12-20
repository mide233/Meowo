#include "common/util.h"

#include "common/error.h"

#include <fcntl.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <unistd.h>

#include <algorithm>
#include <cerrno>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <limits>
#include <random>
#include <system_error>

#ifndef RENAME_NOREPLACE
#define RENAME_NOREPLACE (1 << 0)
#endif

namespace meowo {

namespace {

uint64_t random_u64() {
  static thread_local std::mt19937_64 engine([] {
    std::random_device device;
    std::seed_seq seed{device(), device(), device(), device(),
                       static_cast<unsigned>(std::chrono::high_resolution_clock::now()
                                                 .time_since_epoch()
                                                 .count())};
    return std::mt19937_64(seed);
  }());
  return engine();
}

std::string hex_u64(uint64_t value, int digits) {
  char buffer[32];
  std::snprintf(buffer, sizeof(buffer), "%0*llx", digits,
                static_cast<unsigned long long>(value));
  return std::string(buffer);
}

bool next_utf8_codepoint(std::string_view value, size_t index, size_t& length) {
  const unsigned char lead = static_cast<unsigned char>(value[index]);
  if (lead < 0x80) {
    length = 1;
    return true;
  }
  if ((lead & 0xE0) == 0xC0) {
    length = 2;
  } else if ((lead & 0xF0) == 0xE0) {
    length = 3;
  } else if ((lead & 0xF8) == 0xF0) {
    length = 4;
  } else {
    return false;
  }
  if (index + length > value.size()) return false;
  for (size_t j = 1; j < length; ++j) {
    if ((static_cast<unsigned char>(value[index + j]) & 0xC0) != 0x80) return false;
  }
  const unsigned char second = static_cast<unsigned char>(value[index + 1]);
  if (length == 2) return lead >= 0xC2;
  if (length == 3) {
    if (lead == 0xE0) return second >= 0xA0;
    if (lead == 0xED) return second <= 0x9F;
    return true;
  }
  if (lead == 0xF0) return second >= 0x90;
  if (lead == 0xF4) return second <= 0x8F;
  return lead <= 0xF4;
}

bool lookup_symlink_status(const std::filesystem::path& path,
                           std::filesystem::file_status& status, bool& exists,
                           std::string& message) {
  std::error_code ec;
  status = std::filesystem::symlink_status(path, ec);
  if (ec) {
    if (ec == std::errc::no_such_file_or_directory ||
        ec == std::errc::not_a_directory) {
      exists = false;
      return true;
    }
    message = ec.message();
    return false;
  }
  exists = std::filesystem::exists(status);
  return true;
}

}  // namespace

int64_t now_ms() {
  using namespace std::chrono;
  return duration_cast<milliseconds>(system_clock::now().time_since_epoch()).count();
}

// UUIDv7: milliseconds in the high 48 bits, random elsewhere. The result is
// time-ordered so SQLite primary-key inserts stay cache friendly.
std::string new_id() {
  const uint64_t timestamp = static_cast<uint64_t>(now_ms()) & 0xffffffffffffull;
  const uint64_t rand_a = random_u64() & 0x0fffull;
  const uint64_t rand_b = random_u64();
  return hex_u64(timestamp >> 16, 8) + "-" +
         hex_u64(timestamp & 0xffff, 4) + "-" +
         hex_u64(0x7000ull | rand_a, 4) + "-" +
         hex_u64(0x8000ull | ((rand_b >> 48) & 0x0fffull), 4) + "-" +
         hex_u64(rand_b & 0xffffffffffffull, 12);
}

bool safe_id(const std::string& value) {
  if (value.empty() || value.size() > 64) return false;
  return std::all_of(value.begin(), value.end(), [](unsigned char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
           (c >= '0' && c <= '9') || c == '-' || c == '_';
  });
}

std::string trim(std::string value) {
  const auto not_space = [](unsigned char c) {
    return c != ' ' && c != '\t' && c != '\n' && c != '\r';
  };
  value.erase(value.begin(), std::find_if(value.begin(), value.end(), not_space));
  value.erase(std::find_if(value.rbegin(), value.rend(), not_space).base(),
              value.end());
  return value;
}

bool is_valid_utf8_view(std::string_view value) {
  size_t i = 0;
  while (i < value.size()) {
    size_t length = 0;
    if (!next_utf8_codepoint(value, i, length)) return false;
    i += length;
  }
  return true;
}

bool is_valid_utf8(const std::string& value) {
  return is_valid_utf8_view(value);
}

std::string sanitize_utf8(const std::string& value) {
  std::string out;
  out.reserve(value.size());
  size_t i = 0;
  while (i < value.size()) {
    size_t length = 0;
    if (next_utf8_codepoint(value, i, length)) {
      out.append(value, i, length);
      i += length;
    } else {
      out.append("\xEF\xBF\xBD");
      ++i;
    }
  }
  return out;
}

std::string truncate_utf8(const std::string& value, size_t max_bytes) {
  std::string out;
  out.reserve(std::min(value.size(), max_bytes));
  size_t i = 0;
  while (i < value.size()) {
    size_t length = 0;
    if (!next_utf8_codepoint(value, i, length)) {
      ++i;
      continue;
    }
    if (out.size() + length > max_bytes) break;
    out.append(value, i, length);
    i += length;
  }
  return out;
}

bool has_nul_byte(const std::string& value) {
  return value.find('\0') != std::string::npos;
}

void ensure_directory(const std::filesystem::path& path, const char* error_code) {
  if (path.empty()) return;
  std::error_code ec;
  std::filesystem::create_directories(path, ec);
  if (ec) {
    throw CoreError(error_code ? error_code : "storage_failed",
                    "Unable to create directory " + path.string() + ": " +
                        ec.message());
  }
  if (!is_directory_path(path)) {
    throw CoreError(error_code ? error_code : "storage_failed",
                    "Path is not a directory: " + path.string());
  }
}

bool is_regular_file_path(const std::filesystem::path& path) {
  std::error_code ec;
  const auto status = std::filesystem::status(path, ec);
  return !ec && std::filesystem::is_regular_file(status);
}

bool is_directory_path(const std::filesystem::path& path) {
  std::error_code ec;
  const auto status = std::filesystem::status(path, ec);
  return !ec && std::filesystem::is_directory(status);
}

bool regular_file_size(const std::filesystem::path& path, int64_t& size,
                       std::string& message) {
  std::error_code ec;
  const auto status = std::filesystem::status(path, ec);
  if (ec || !std::filesystem::exists(status)) {
    message = ec ? ec.message() : "File not found";
    return false;
  }
  if (!std::filesystem::is_regular_file(status)) {
    message = "Path is not a regular file";
    return false;
  }
  const auto bytes = std::filesystem::file_size(path, ec);
  if (ec) {
    message = ec.message();
    return false;
  }
  if (bytes > static_cast<uintmax_t>(std::numeric_limits<int64_t>::max())) {
    message = "File is too large";
    return false;
  }
  size = static_cast<int64_t>(bytes);
  return true;
}

int64_t file_size_or_zero(const std::filesystem::path& path) {
  std::error_code ec;
  const auto size = std::filesystem::file_size(path, ec);
  return ec ? 0 : static_cast<int64_t>(size);
}

std::optional<std::string> read_small_text_file(const std::filesystem::path& path,
                                                size_t max_bytes) {
  if (!is_regular_file_path(path)) return std::nullopt;
  std::ifstream in(path, std::ios::binary);
  if (!in) return std::nullopt;
  std::string out;
  out.resize(max_bytes);
  in.read(out.data(), static_cast<std::streamsize>(max_bytes));
  if (in.bad() || (in.fail() && !in.eof()) || in.gcount() < 0) return std::nullopt;
  const auto read = static_cast<size_t>(in.gcount());
  out.resize(read);
  return truncate_utf8(sanitize_utf8(out), max_bytes);
}

void write_progress_json_atomic(const std::filesystem::path& target,
                                const std::string& payload) {
  if (target.empty()) return;
  try {
    const std::filesystem::path temp = target.string() + ".tmp-" + new_id();
    const int fd = ::open(temp.string().c_str(),
                          O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0600);
    if (fd < 0) return;
    size_t offset = 0;
    bool ok = true;
    while (offset < payload.size()) {
      const ssize_t n = ::write(fd, payload.data() + offset, payload.size() - offset);
      if (n < 0) {
        if (errno == EINTR) continue;
        ok = false;
        break;
      }
      if (n == 0) {
        ok = false;
        break;
      }
      offset += static_cast<size_t>(n);
    }
    if (::close(fd) != 0) ok = false;
    std::error_code ec;
    if (ok) {
      std::filesystem::rename(temp, target, ec);
      if (ec) std::filesystem::remove(temp, ec);
    } else {
      std::filesystem::remove(temp, ec);
    }
  } catch (...) {
  }
}

bool read_utf8_text_file(const std::filesystem::path& path, size_t max_bytes,
                         std::string& out, std::string& code, std::string& message) {
  int64_t size = 0;
  std::string stat_message;
  if (!regular_file_size(path, size, stat_message)) {
    code = "file_unreadable";
    message = "Unable to read file: " + stat_message;
    return false;
  }
  if (size < 0 || static_cast<uint64_t>(size) > static_cast<uint64_t>(max_bytes)) {
    code = "file_too_large";
    message = "File exceeds the supported size";
    return false;
  }
  std::ifstream in(path, std::ios::binary);
  if (!in) {
    code = "file_unreadable";
    message = "Unable to open file";
    return false;
  }
  std::string content(static_cast<size_t>(size), '\0');
  if (size > 0) {
    in.read(content.data(), static_cast<std::streamsize>(size));
    if (in.gcount() != static_cast<std::streamsize>(size)) {
      code = "file_unreadable";
      message = "Unable to read file";
      return false;
    }
  }
  if (in.bad() || in.fail()) {
    code = "file_unreadable";
    message = "Unable to read file";
    return false;
  }
  if (in.peek() != std::char_traits<char>::eof()) {
    code = "file_unreadable";
    message = "Source file changed while reading";
    return false;
  }
  if (!is_valid_utf8(content)) {
    code = "file_unreadable";
    message = "File is not valid UTF-8 text";
    return false;
  }
  out = std::move(content);
  return true;
}

bool file_exists(const std::filesystem::path& path) {
  std::error_code ec;
  return std::filesystem::exists(path, ec);
}

bool path_entry_exists(const std::filesystem::path& path) {
  std::error_code ec;
  const auto status = std::filesystem::symlink_status(path, ec);
  if (ec == std::errc::no_such_file_or_directory ||
      ec == std::errc::not_a_directory) {
    return false;
  }
  if (ec) return std::filesystem::exists(path, ec);
  return std::filesystem::exists(status);
}

void remove_path_quietly(const std::filesystem::path& path) {
  if (path.empty()) return;
  std::error_code ec;
  std::filesystem::remove(path, ec);
}

bool remove_file_checked(const std::filesystem::path& path, std::string& message) {
  if (path.empty()) return true;
  std::filesystem::file_status status;
  bool exists = false;
  if (!lookup_symlink_status(path, status, exists, message)) return false;
  if (!exists) return true;
  if (!std::filesystem::is_regular_file(status) && !std::filesystem::is_symlink(status)) {
    message = "Path is not a regular file";
    return false;
  }
  std::error_code ec;
  std::filesystem::remove(path, ec);
  if (ec) {
    message = ec.message();
    return false;
  }
  if (path_entry_exists(path)) {
    message = "File still exists after removal";
    return false;
  }
  return true;
}

void remove_tree_quietly(const std::filesystem::path& path) {
  if (path.empty()) return;
  std::error_code ec;
  std::filesystem::remove_all(path, ec);
}

namespace {
void fsync_parent_dir_best_effort(const std::filesystem::path& target) {
  const std::filesystem::path dir =
      target.parent_path().empty() ? std::filesystem::path(".") : target.parent_path();
  const int dir_fd = ::open(dir.string().c_str(), O_RDONLY | O_DIRECTORY | O_CLOEXEC);
  if (dir_fd < 0) return;
  while (::fsync(dir_fd) != 0 && errno == EINTR) {
  }
  ::close(dir_fd);
}
}  // namespace

PublishStatus publish_temp_file(const std::filesystem::path& temp,
                                const std::filesystem::path& target, bool overwrite,
                                std::string& message) {
  if (temp == target) {
    message = "Temporary path equals target path";
    return PublishStatus::kFailed;
  }
  std::filesystem::file_status target_status;
  bool exists = false;
  if (!lookup_symlink_status(target, target_status, exists, message)) {
    return PublishStatus::kFailed;
  }
  if (exists) {
    if (!overwrite) return PublishStatus::kExists;
    if (!std::filesystem::is_regular_file(target_status)) {
      message = "Target exists and is not a regular file";
      return PublishStatus::kFailed;
    }
    std::error_code ec;
    std::filesystem::rename(temp, target, ec);
    if (ec) {
      message = ec.message();
      return PublishStatus::kFailed;
    }
    fsync_parent_dir_best_effort(target);
    return PublishStatus::kOk;
  }
  if (overwrite) {
    std::error_code ec;
    std::filesystem::rename(temp, target, ec);
    if (ec) {
      message = ec.message();
      return PublishStatus::kFailed;
    }
    fsync_parent_dir_best_effort(target);
    return PublishStatus::kOk;
  }

  const std::string from = temp.string();
  const std::string to = target.string();
#if defined(__linux__) && defined(SYS_renameat2)
  if (::syscall(SYS_renameat2, AT_FDCWD, from.c_str(), AT_FDCWD, to.c_str(),
                RENAME_NOREPLACE) == 0) {
    fsync_parent_dir_best_effort(target);
    return PublishStatus::kOk;
  }
  const int err = errno;
  if (err == EEXIST) return PublishStatus::kExists;
  if (err != ENOSYS && err != EINVAL && err != EOPNOTSUPP) {
    message = std::strerror(err);
    return PublishStatus::kFailed;
  }
#endif
  if (::link(from.c_str(), to.c_str()) == 0) {
    ::unlink(from.c_str());
    fsync_parent_dir_best_effort(target);
    return PublishStatus::kOk;
  }
  const int link_err = errno;
  if (link_err == EEXIST) return PublishStatus::kExists;
  message = std::strerror(link_err);
  return PublishStatus::kFailed;
}

std::string json_dump(const json& value) { return value.dump(); }

std::string error_json(const std::string& code, const std::string& message) {
  try {
    return json{{"code", sanitize_utf8(code)},
                {"message", sanitize_utf8(message)}}.dump();
  } catch (...) {
    return "{\"code\":\"internal_error\",\"message\":\"native error\"}";
  }
}

std::string json_string(const json& object, const char* key,
                        const std::string& fallback) {
  if (!object.is_object() || !object.contains(key)) return fallback;
  const auto& value = object.at(key);
  if (!value.is_string()) return fallback;
  return value.get<std::string>();
}

std::string require_string_field(const json& object, const char* key,
                                 bool allow_empty) {
  if (!object.is_object() || !object.contains(key)) {
    throw CoreError("bad_request", std::string("Missing string field: ") + key);
  }
  const auto& value = object.at(key);
  if (!value.is_string()) {
    throw CoreError("bad_request", std::string("Expected string field: ") + key);
  }
  std::string result = value.get<std::string>();
  if (!allow_empty && result.empty()) {
    throw CoreError("bad_request", std::string("Field must not be empty: ") + key);
  }
  return result;
}

std::optional<std::string> optional_string_field(const json& object, const char* key) {
  if (!object.is_object() || !object.contains(key)) return std::nullopt;
  const auto& value = object.at(key);
  if (!value.is_string()) {
    throw CoreError("bad_request", std::string("Expected string field: ") + key);
  }
  return value.get<std::string>();
}

bool optional_bool_field(const json& object, const char* key, bool fallback) {
  if (!object.is_object() || !object.contains(key)) return fallback;
  const auto& value = object.at(key);
  if (!value.is_boolean()) {
    throw CoreError("bad_request", std::string("Expected boolean field: ") + key);
  }
  return value.get<bool>();
}

std::optional<int64_t> optional_int64_field(const json& object, const char* key) {
  if (!object.is_object() || !object.contains(key)) return std::nullopt;
  const auto& value = object.at(key);
  if (!value.is_number_integer()) {
    throw CoreError("bad_request", std::string("Expected integer field: ") + key);
  }
  if (value.is_number_unsigned()) {
    const uint64_t raw = value.get<uint64_t>();
    if (raw > static_cast<uint64_t>(std::numeric_limits<int64_t>::max())) {
      throw CoreError("bad_request", std::string("Integer field out of range: ") + key);
    }
    return static_cast<int64_t>(raw);
  }
  return value.get<int64_t>();
}

int64_t int64_field(const json& object, const char* key, int64_t fallback,
                    int64_t min_value, int64_t max_value) {
  const auto value = optional_int64_field(object, key);
  const int64_t result = value.value_or(fallback);
  if (result < min_value || result > max_value) {
    throw CoreError("bad_request", std::string("Integer field out of range: ") + key);
  }
  return result;
}

std::optional<double> optional_number_field(const json& object, const char* key) {
  if (!object.is_object() || !object.contains(key)) return std::nullopt;
  const auto& value = object.at(key);
  if (!value.is_number()) {
    throw CoreError("bad_request", std::string("Expected number field: ") + key);
  }
  const double result = value.get<double>();
  if (!std::isfinite(result)) {
    throw CoreError("bad_request", std::string("Number field is not finite: ") + key);
  }
  return result;
}

std::string require_path_field(const json& object, const char* key,
                               bool allow_empty) {
  std::string value = require_string_field(object, key, allow_empty);
  if (has_nul_byte(value)) {
    throw CoreError("bad_request", std::string("Path field contains NUL byte: ") + key);
  }
  if (!is_valid_utf8(value)) {
    throw CoreError("bad_request", std::string("Path field is not valid UTF-8: ") + key);
  }
  return value;
}

std::optional<std::string> optional_path_field(const json& object, const char* key,
                                               bool allow_empty) {
  const auto value = optional_string_field(object, key);
  if (!value) return std::nullopt;
  if (!allow_empty && value->empty()) {
    throw CoreError("bad_request", std::string("Path field must not be empty: ") + key);
  }
  if (has_nul_byte(*value)) {
    throw CoreError("bad_request", std::string("Path field contains NUL byte: ") + key);
  }
  if (!is_valid_utf8(*value)) {
    throw CoreError("bad_request", std::string("Path field is not valid UTF-8: ") + key);
  }
  return value;
}

namespace {
void cleanup_temp_path_no_follow(const std::filesystem::path& path) {
  if (path.empty()) return;
  std::error_code ec;
  const auto status = std::filesystem::symlink_status(path, ec);
  if (ec) return;
  if (std::filesystem::is_directory(status)) {
    std::filesystem::remove_all(path, ec);
  } else {
    std::filesystem::remove(path, ec);
  }
}
}  // namespace

void TempPath::set(std::filesystem::path path, bool remove) {
  if (remove_ && !path_.empty() && path_ != path) {
    cleanup_temp_path_no_follow(path_);
  }
  path_ = std::move(path);
  remove_ = remove;
}

TempPath::~TempPath() {
  if (!remove_ || path_.empty()) return;
  cleanup_temp_path_no_follow(path_);
}

}  // namespace meowo
