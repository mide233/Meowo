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
#include <unordered_map>

namespace meowo {

namespace {

std::mutex g_handles_mutex;
std::unordered_map<uint64_t, std::shared_ptr<Workspace>> g_handles;
std::atomic<uint64_t> g_next_handle{1};

void set_error(char** error, const std::string& payload) {
  if (!error) return;
  *error = static_cast<char*>(std::malloc(payload.size() + 1));
  if (!*error) return;
  std::memcpy(*error, payload.c_str(), payload.size() + 1);
}

void set_error_from_exception(char** error) {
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

}  // namespace

}  // namespace meowo

extern "C" {

const char* meowo_core_version(void) { return meowo::kCoreVersion; }

uint64_t meowo_workspace_open_ex(const char* root, int acquire_lock, char** error) {
  if (error) *error = nullptr;
  if (!root || !*root) {
    meowo::set_error(error, meowo::error_json("bad_request", "Library path is empty"));
    return 0;
  }
  try {
    auto workspace = std::make_shared<meowo::Workspace>(
        std::filesystem::path(root), acquire_lock != 0);
    std::lock_guard<std::mutex> lock(meowo::g_handles_mutex);
    const uint64_t handle = meowo::g_next_handle.fetch_add(1);
    meowo::g_handles[handle] = std::move(workspace);
    return handle;
  } catch (...) {
    meowo::set_error_from_exception(error);
    return 0;
  }
}

uint64_t meowo_workspace_open(const char* root, char** error) {
  return meowo_workspace_open_ex(root, 1, error);
}

void meowo_workspace_close(uint64_t handle) {
  std::lock_guard<std::mutex> lock(meowo::g_handles_mutex);
  meowo::g_handles.erase(handle);
}

char* meowo_invoke(uint64_t handle, const char* request, char** error) {
  if (error) *error = nullptr;
  if (!request) {
    meowo::set_error(error, meowo::error_json("bad_request", "Request is empty"));
    return nullptr;
  }
  try {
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
    const nlohmann::json parsed = nlohmann::json::parse(request);
    const nlohmann::json result = workspace->invoke(parsed);
    const std::string output = meowo::json_dump(result);
    char* text = static_cast<char*>(std::malloc(output.size() + 1));
    if (!text) {
      meowo::set_error(error, meowo::error_json("out_of_memory", "Out of memory"));
      return nullptr;
    }
    std::memcpy(text, output.c_str(), output.size() + 1);
    return text;
  } catch (...) {
    meowo::set_error_from_exception(error);
    return nullptr;
  }
}

void meowo_free(char* ptr) { std::free(ptr); }

}  // extern "C"
