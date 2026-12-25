#include "meowo_core.h"

#include "common/error.h"
#include "common/util.h"
#include "workspace.h"

#include <nlohmann/json.hpp>

#include <atomic>
#include <cstdlib>
#include <cstring>
#include <memory>
#include <mutex>
#include <string>
#include <string_view>
#include <unordered_map>

namespace meowo {

namespace {

std::mutex g_handles_mutex;
std::unordered_map<uint64_t, std::shared_ptr<Workspace>> g_handles;
std::atomic<uint64_t> g_next_handle{1};

void set_error(char** error, const std::string& payload) noexcept {
  if (!error) return;
  *error = static_cast<char*>(std::malloc(payload.size() + 1));
  if (!*error) return;
  std::memcpy(*error, payload.c_str(), payload.size() + 1);
}

void set_error_from_exception(char** error) noexcept {
  if (!error) return;
  try {
    throw;
  } catch (const CoreError& e) {
    set_error(error, error_json(e.code(), e.message()));
  } catch (const nlohmann::json::exception& e) {
    set_error(error, error_json("bad_request", e.what()));
  } catch (const std::exception& e) {
    set_error(error, error_json("internal_error", e.what()));
  } catch (...) {
    set_error(error, error_json("internal_error", "Unknown native error"));
  }
}

// Rejects pathologically nested JSON before nlohmann's recursive parser can
// exhaust the native stack. Strings/escapes are skipped.
bool nesting_within_limit(std::string_view text, size_t max_depth) {
  size_t depth = 0;
  bool in_string = false;
  bool escape = false;
  for (const char ch : text) {
    if (in_string) {
      if (escape) {
        escape = false;
      } else if (ch == '\\') {
        escape = true;
      } else if (ch == '"') {
        in_string = false;
      }
      continue;
    }
    if (ch == '"') {
      in_string = true;
    } else if (ch == '{' || ch == '[') {
      if (++depth > max_depth) return false;
    } else if (ch == '}' || ch == ']') {
      if (depth > 0) --depth;
    }
  }
  return true;
}

}  // namespace

}  // namespace meowo

extern "C" {

const char* meowo_core_version(void) { return meowo::kCoreVersion; }

uint64_t meowo_workspace_open_ex(const char* root, int acquire_lock, char** error) {
  if (error) *error = nullptr;
  try {
    if (!root || !*root) {
      meowo::set_error(error, meowo::error_json("bad_request", "Library path is empty"));
      return 0;
    }
    const std::string root_text(root);
    if (!meowo::is_valid_utf8(root_text)) {
      meowo::set_error(error,
                       meowo::error_json("bad_request", "Library path is not valid UTF-8"));
      return 0;
    }
    auto workspace = std::make_shared<meowo::Workspace>(
        std::filesystem::path(root_text), acquire_lock > 0, acquire_lock < 0);
    std::lock_guard<std::mutex> lock(meowo::g_handles_mutex);
    const uint64_t handle = meowo::g_next_handle.fetch_add(1);
    meowo::g_handles[handle] = std::move(workspace);
    return handle;
  } catch (...) {
    try {
      meowo::set_error_from_exception(error);
    } catch (...) {
      if (error && !*error) {
        meowo::set_error(error, "{\"code\":\"internal_error\",\"message\":\"native error\"}");
      }
    }
    return 0;
  }
}

uint64_t meowo_workspace_open(const char* root, char** error) {
  return meowo_workspace_open_ex(root, 1, error);
}

void meowo_workspace_close(uint64_t handle) {
  try {
    std::shared_ptr<meowo::Workspace> closing;
    {
      std::lock_guard<std::mutex> lock(meowo::g_handles_mutex);
      const auto found = meowo::g_handles.find(handle);
      if (found != meowo::g_handles.end()) {
        closing = std::move(found->second);
        meowo::g_handles.erase(found);
      }
    }
    // Destroy Workspace outside g_handles_mutex so SQLite teardown/flock
    // release never blocks concurrent worker calls.
  } catch (...) {
  }
}

char* meowo_invoke(uint64_t handle, const char* request, char** error) {
  if (error) *error = nullptr;
  try {
    if (!request) {
      meowo::set_error(error, meowo::error_json("bad_request", "Request is empty"));
      return nullptr;
    }
    std::shared_ptr<meowo::Workspace> workspace;
    {
      std::lock_guard<std::mutex> lock(meowo::g_handles_mutex);
      const auto found = meowo::g_handles.find(handle);
      if (found != meowo::g_handles.end()) workspace = found->second;
    }
    if (!workspace) {
      meowo::set_error(error, meowo::error_json("invalid_handle", "Library handle is invalid"));
      return nullptr;
    }
    const std::string_view request_text(request);
    if (request_text.empty()) {
      meowo::set_error(error, meowo::error_json("bad_request", "Request is empty"));
      return nullptr;
    }
    if (!meowo::is_valid_utf8_view(request_text)) {
      meowo::set_error(error, meowo::error_json("bad_request", "Request is not valid UTF-8"));
      return nullptr;
    }
    if (!meowo::nesting_within_limit(request_text, 256)) {
      meowo::set_error(error,
                       meowo::error_json("bad_request", "Request JSON nesting is too deep"));
      return nullptr;
    }
    nlohmann::json parsed;
    try {
      parsed = nlohmann::json::parse(request_text.begin(), request_text.end());
    } catch (const nlohmann::json::exception& e) {
      meowo::set_error(error, meowo::error_json("bad_request", e.what()));
      return nullptr;
    }

    nlohmann::json result;
    try {
      result = workspace->invoke(parsed);
    } catch (const meowo::CoreError& e) {
      meowo::set_error(error, meowo::error_json(e.code(), e.message()));
      return nullptr;
    } catch (const nlohmann::json::exception& e) {
      meowo::set_error(error, meowo::error_json("bad_request", e.what()));
      return nullptr;
    } catch (const std::exception& e) {
      meowo::set_error(error, meowo::error_json("internal_error", e.what()));
      return nullptr;
    } catch (...) {
      meowo::set_error(error, meowo::error_json("internal_error", "Unknown native error"));
      return nullptr;
    }
    // Release request DOM before serializing response to reduce peak RSS.
    parsed = nlohmann::json();

    std::string output;
    try {
      output = meowo::json_dump(result);
    } catch (const nlohmann::json::exception& e) {
      meowo::set_error(error, meowo::error_json("internal_error", e.what()));
      return nullptr;
    } catch (const std::exception& e) {
      meowo::set_error(error, meowo::error_json("internal_error", e.what()));
      return nullptr;
    } catch (...) {
      meowo::set_error(error, meowo::error_json("internal_error", "Unable to serialize response"));
      return nullptr;
    }
    result = nlohmann::json();
    char* text = static_cast<char*>(std::malloc(output.size() + 1));
    if (!text) {
      meowo::set_error(error, meowo::error_json("out_of_memory", "Out of memory"));
      return nullptr;
    }
    std::memcpy(text, output.c_str(), output.size() + 1);
    return text;
  } catch (const meowo::CoreError& e) {
    meowo::set_error(error, meowo::error_json(e.code(), e.message()));
    return nullptr;
  } catch (const std::exception& e) {
    meowo::set_error(error, meowo::error_json("internal_error", e.what()));
    return nullptr;
  } catch (...) {
    try {
      meowo::set_error_from_exception(error);
    } catch (...) {
      if (error && !*error) {
        meowo::set_error(error, "{\"code\":\"internal_error\",\"message\":\"native error\"}");
      }
    }
    return nullptr;
  }
}

void meowo_free(char* ptr) { std::free(ptr); }

void meowo_buffer_free(uint8_t* ptr) { std::free(ptr); }

uint8_t* meowo_render_book_page_rgba(uint64_t handle,
                                     const char* document_id,
                                     int32_t page_index,
                                     double scale,
                                     int32_t clip_x,
                                     int32_t clip_y,
                                     int32_t clip_w,
                                     int32_t clip_h,
                                     int32_t* out_width,
                                     int32_t* out_height,
                                     int32_t* out_stride,
                                     char** error) {
  if (error) *error = nullptr;
  if (out_width) *out_width = 0;
  if (out_height) *out_height = 0;
  if (out_stride) *out_stride = 0;
  try {
    if (!document_id || !*document_id) {
      meowo::set_error(error,
                       meowo::error_json("bad_request", "document_id is empty"));
      return nullptr;
    }
    std::shared_ptr<meowo::Workspace> workspace;
    {
      std::lock_guard<std::mutex> lock(meowo::g_handles_mutex);
      const auto found = meowo::g_handles.find(handle);
      if (found != meowo::g_handles.end()) workspace = found->second;
    }
    if (!workspace) {
      meowo::set_error(error, meowo::error_json("invalid_handle",
                                                "Library handle is invalid"));
      return nullptr;
    }
    const std::string doc_id(document_id);
    if (!meowo::is_valid_utf8(doc_id)) {
      meowo::set_error(error, meowo::error_json("bad_request",
                                                "document_id is not valid UTF-8"));
      return nullptr;
    }
    meowo::RgbaRenderResult result = workspace->render_book_page_rgba(
        doc_id, page_index, scale, clip_x, clip_y, clip_w, clip_h);
    if (!result.ok || !result.pixels) {
      if (result.pixels) std::free(result.pixels);
      meowo::set_error(
          error,
          meowo::error_json(
              result.error_code.empty() ? "render_failed" : result.error_code,
              result.error_message.empty() ? "Unable to render book page"
                                           : result.error_message));
      return nullptr;
    }
    if (out_width) *out_width = result.width;
    if (out_height) *out_height = result.height;
    if (out_stride) *out_stride = result.stride;
    return result.pixels;
  } catch (...) {
    try {
      meowo::set_error_from_exception(error);
    } catch (...) {
      if (error && !*error) {
        meowo::set_error(error,
                         "{\"code\":\"internal_error\",\"message\":\"native error\"}");
      }
    }
    return nullptr;
  }
}

uint8_t* meowo_render_epub_reflow_rgba(uint64_t handle,
                                       const char* document_id,
                                       int32_t page_index,
                                       double width,
                                       double height,
                                       double font_size,
                                       double scale,
                                       int32_t* out_width,
                                       int32_t* out_height,
                                       int32_t* out_stride,
                                       char** error) {
  if (error) *error = nullptr;
  if (out_width) *out_width = 0;
  if (out_height) *out_height = 0;
  if (out_stride) *out_stride = 0;
  try {
    if (!document_id || !*document_id) {
      meowo::set_error(error,
                       meowo::error_json("bad_request", "document_id is empty"));
      return nullptr;
    }
    std::shared_ptr<meowo::Workspace> workspace;
    {
      std::lock_guard<std::mutex> lock(meowo::g_handles_mutex);
      const auto found = meowo::g_handles.find(handle);
      if (found != meowo::g_handles.end()) workspace = found->second;
    }
    if (!workspace) {
      meowo::set_error(error, meowo::error_json("invalid_handle",
                                                "Library handle is invalid"));
      return nullptr;
    }
    const std::string doc_id(document_id);
    if (!meowo::is_valid_utf8(doc_id)) {
      meowo::set_error(error, meowo::error_json("bad_request",
                                                "document_id is not valid UTF-8"));
      return nullptr;
    }
    meowo::RgbaRenderResult result = workspace->render_epub_reflow_rgba(
        doc_id, page_index, width, height, font_size, scale);
    if (!result.ok || !result.pixels) {
      if (result.pixels) std::free(result.pixels);
      meowo::set_error(
          error,
          meowo::error_json(
              result.error_code.empty() ? "render_failed" : result.error_code,
              result.error_message.empty() ? "Unable to render EPUB page"
                                           : result.error_message));
      return nullptr;
    }
    if (out_width) *out_width = result.width;
    if (out_height) *out_height = result.height;
    if (out_stride) *out_stride = result.stride;
    return result.pixels;
  } catch (...) {
    try {
      meowo::set_error_from_exception(error);
    } catch (...) {
      if (error && !*error) {
        meowo::set_error(error,
                         "{\"code\":\"internal_error\",\"message\":\"native error\"}");
      }
    }
    return nullptr;
  }
}

uint8_t* meowo_get_page_packed(uint64_t handle,
                               const char* request_json,
                               size_t* out_size,
                               char** error) {
  if (error) *error = nullptr;
  if (out_size) *out_size = 0;
  try {
    if (!request_json || !out_size) {
      meowo::set_error(error,
                       meowo::error_json("bad_request", "Invalid arguments"));
      return nullptr;
    }
    std::shared_ptr<meowo::Workspace> workspace;
    {
      std::lock_guard<std::mutex> lock(meowo::g_handles_mutex);
      const auto found = meowo::g_handles.find(handle);
      if (found != meowo::g_handles.end()) workspace = found->second;
    }
    if (!workspace) {
      meowo::set_error(error, meowo::error_json("invalid_handle",
                                                "Library handle is invalid"));
      return nullptr;
    }
    const std::string_view req_view(request_json);
    if (req_view.empty() || !meowo::is_valid_utf8_view(req_view) ||
        !meowo::nesting_within_limit(req_view, 256)) {
      meowo::set_error(error,
                       meowo::error_json("bad_request", "Invalid request JSON"));
      return nullptr;
    }
    const nlohmann::json parsed =
        nlohmann::json::parse(req_view.begin(), req_view.end());
    const std::vector<uint8_t> packed = workspace->get_page_packed(parsed);
    uint8_t* buf = static_cast<uint8_t*>(std::malloc(packed.size()));
    if (!buf) {
      meowo::set_error(error, meowo::error_json("out_of_memory", "Out of memory"));
      return nullptr;
    }
    if (!packed.empty()) {
      std::memcpy(buf, packed.data(), packed.size());
    }
    *out_size = packed.size();
    return buf;
  } catch (...) {
    try {
      meowo::set_error_from_exception(error);
    } catch (...) {
      if (error && !*error) {
        meowo::set_error(error,
                         "{\"code\":\"internal_error\",\"message\":\"native error\"}");
      }
    }
    return nullptr;
  }
}

char* meowo_save_document_packed(uint64_t handle,
                                 const uint8_t* payload,
                                 size_t payload_size,
                                 char** error) {
  if (error) *error = nullptr;
  try {
    if (!payload || payload_size == 0) {
      meowo::set_error(error,
                       meowo::error_json("bad_request", "Empty MPK1 payload"));
      return nullptr;
    }
    std::shared_ptr<meowo::Workspace> workspace;
    {
      std::lock_guard<std::mutex> lock(meowo::g_handles_mutex);
      const auto found = meowo::g_handles.find(handle);
      if (found != meowo::g_handles.end()) workspace = found->second;
    }
    if (!workspace) {
      meowo::set_error(error, meowo::error_json("invalid_handle",
                                                "Library handle is invalid"));
      return nullptr;
    }
    const nlohmann::json result =
        workspace->save_document_packed(payload, payload_size);
    const std::string output = meowo::json_dump(result);
    char* text = static_cast<char*>(std::malloc(output.size() + 1));
    if (!text) {
      meowo::set_error(error, meowo::error_json("out_of_memory", "Out of memory"));
      return nullptr;
    }
    std::memcpy(text, output.c_str(), output.size() + 1);
    return text;
  } catch (...) {
    try {
      meowo::set_error_from_exception(error);
    } catch (...) {
      if (error && !*error) {
        meowo::set_error(error,
                         "{\"code\":\"internal_error\",\"message\":\"native error\"}");
      }
    }
    return nullptr;
  }
}

}  // extern "C"
