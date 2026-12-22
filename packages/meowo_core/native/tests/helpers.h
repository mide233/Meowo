#pragma once

#include "meowo_core.h"

#include <gtest/gtest.h>
#include <nlohmann/json.hpp>

#include <cstdint>
#include <filesystem>
#include <functional>
#include <string>
#include <vector>

namespace meowo_test {

using json = nlohmann::json;
namespace fs = std::filesystem;

class CoreFailure : public std::runtime_error {
 public:
  CoreFailure(std::string code, std::string message)
      : std::runtime_error(message), code_(std::move(code)), message_(std::move(message)) {}
  const std::string& code() const { return code_; }
  const std::string& message() const { return message_; }

 private:
  std::string code_;
  std::string message_;
};

class Core {
 public:
  explicit Core(const fs::path& root, bool acquire_lock = true);
  ~Core();
  Core(const Core&) = delete;
  Core& operator=(const Core&) = delete;

  json call(const json& request);
  uint64_t handle() const { return handle_; }

 private:
  uint64_t handle_ = 0;
};

struct TempDir {
  fs::path path;
  TempDir();
  ~TempDir();
  fs::path operator/(const std::string& name) const { return path / name; }
};

#define EXPECT_CORE_ERROR(expr, expected_code)                                  \
  do {                                                                          \
    try {                                                                       \
      (void)(expr);                                                             \
      ADD_FAILURE() << "Expected CoreFailure(" << (expected_code) << ")";      \
    } catch (const meowo_test::CoreFailure& failure) {                          \
      EXPECT_EQ(failure.code(), (expected_code)) << failure.message();          \
    }                                                                           \
  } while (false)

// PDF fixtures written directly as bytes so the tests do not depend on an
// external PDF generator.
void write_vector_pdf(const fs::path& path, size_t padding = 0);
void write_geometry_pdf(const fs::path& path);
void write_blank_rotated_pdf(const fs::path& path);
void write_red_blue_pdf(const fs::path& path);

std::string png_top_red_bottom_blue();
std::string png_top_magenta_bottom_green();
void write_binary_file(const fs::path& path, const std::string& bytes);

// Legacy per-document helpers retained so book_*_test.cpp / mupdf_*_test.cpp
// continue to compile untouched.
void expect_asset_matches_file(const fs::path& db_path,
                               const std::string& asset_id,
                               const fs::path& source_path);
void set_asset_size_metadata(const fs::path& db_path,
                             const std::string& asset_id, int64_t size);
void modify_book_json(const fs::path& db_path,
                      const std::function<void(json&)>& mutate);

// Storage vNext (schema v4 single-DB + content-addressed blobs/) helpers.
void expect_blob_matches_file(const fs::path& workspace_root,
                              const std::string& sha256,
                              const fs::path& source_path);
void set_blob_size_metadata(const fs::path& workspace_root,
                            const std::string& sha256, int64_t size);
void exec_workspace_sql(const fs::path& workspace_root, const std::string& sql);
void set_book_metadata(const fs::path& workspace_root,
                       const std::string& doc_id,
                       const std::string& original_title,
                       const std::string& author,
                       int64_t page_count = -1);
void set_book_page_text(const fs::path& workspace_root,
                        const std::string& doc_id,
                        int page_index,
                        const std::string& text);

std::string fixture_path(const std::string& name);

#ifdef MEOWO_HAS_MUPDF
struct RgbImage {
  int width = 0;
  int height = 0;
  std::vector<unsigned char> rgb;

  const unsigned char* pixel(int x, int y) const {
    return rgb.data() + (static_cast<size_t>(y) * width + x) * 3;
  }
};

RgbImage render_pdf_page(const fs::path& path, int page_index);
std::string pdf_page_text(const fs::path& path, int page_index);
std::string pdf_page_content(const fs::path& path, int page_index);
void write_encrypted_pdf(const fs::path& source, const fs::path& target,
                         const std::string& password);
void write_owner_locked_pdf(const fs::path& source, const fs::path& target,
                            const std::string& owner_password);
#endif

}  // namespace meowo_test
