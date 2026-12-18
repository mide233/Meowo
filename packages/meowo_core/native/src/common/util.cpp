#include "common/util.h"

#include <algorithm>
#include <chrono>
#include <cstdio>
#include <fstream>
#include <random>
#include <system_error>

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

void ensure_directory(const std::filesystem::path& path) {
  if (path.empty()) return;
  std::error_code ec;
  std::filesystem::create_directories(path, ec);
  if (ec) {
    throw std::runtime_error("Unable to create directory " + path.string() + ": " +
                             ec.message());
  }
}

int64_t file_size_or_zero(const std::filesystem::path& path) {
  std::error_code ec;
  const auto size = std::filesystem::file_size(path, ec);
  return ec ? 0 : static_cast<int64_t>(size);
}

std::optional<std::string> read_small_text_file(const std::filesystem::path& path,
                                                size_t max_bytes) {
  std::ifstream in(path, std::ios::binary);
  if (!in) return std::nullopt;
  std::string out;
  out.resize(max_bytes);
  in.read(out.data(), static_cast<std::streamsize>(max_bytes));
  const auto read = static_cast<size_t>(in.gcount());
  out.resize(read);
  return out;
}

bool file_exists(const std::filesystem::path& path) {
  std::error_code ec;
  return std::filesystem::exists(path, ec);
}

void remove_path_quietly(const std::filesystem::path& path) {
  if (path.empty()) return;
  std::error_code ec;
  std::filesystem::remove(path, ec);
}

void remove_tree_quietly(const std::filesystem::path& path) {
  if (path.empty()) return;
  std::error_code ec;
  std::filesystem::remove_all(path, ec);
}

std::string json_dump(const json& value) { return value.dump(); }

std::string error_json(const std::string& code, const std::string& message) {
  return json{{"code", code}, {"message", message}}.dump();
}

std::optional<int64_t> json_int64_or_none(const json& object, const char* key) {
  if (!object.is_object() || !object.contains(key) || object.at(key).is_null()) {
    return std::nullopt;
  }
  const auto& value = object.at(key);
  if (!value.is_number_integer()) return std::nullopt;
  return value.get<int64_t>();
}

std::string json_string(const json& object, const char* key,
                        const std::string& fallback) {
  if (!object.is_object() || !object.contains(key)) return fallback;
  const auto& value = object.at(key);
  if (!value.is_string()) return fallback;
  return value.get<std::string>();
}

TempPath::~TempPath() {
  if (!remove_ || path_.empty()) return;
  std::error_code ec;
  if (std::filesystem::is_directory(path_, ec)) {
    std::filesystem::remove_all(path_, ec);
  } else {
    std::filesystem::remove(path_, ec);
  }
}

}  // namespace meowo
