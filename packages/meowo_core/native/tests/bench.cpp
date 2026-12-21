#include "meowo_core.h"

#include <nlohmann/json.hpp>

#include <sys/resource.h>
#include <unistd.h>

#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <string>
#include <vector>

namespace fs = std::filesystem;
using json = nlohmann::json;
using Clock = std::chrono::steady_clock;

namespace {

double ms_since(Clock::time_point start) {
  return std::chrono::duration<double, std::milli>(Clock::now() - start).count();
}

double peak_rss_mib() {
  struct rusage usage {};
  getrusage(RUSAGE_SELF, &usage);
  return static_cast<double>(usage.ru_maxrss) / 1024.0;
}

std::string error_text(char* error) {
  std::string message = error ? error : "unknown error";
  meowo_free(error);
  return message;
}

uint64_t open_workspace(const fs::path& root) {
  char* error = nullptr;
  const uint64_t handle = meowo_workspace_open(root.string().c_str(), &error);
  if (!handle) throw std::runtime_error("workspace open failed: " + error_text(error));
  return handle;
}

json call(uint64_t handle, const json& request) {
  const std::string text = request.dump();
  char* error = nullptr;
  char* result = meowo_invoke(handle, text.c_str(), &error);
  if (!result) throw std::runtime_error("invoke failed: " + error_text(error));
  const std::string output(result);
  meowo_free(result);
  return json::parse(output);
}

void write_pattern(const fs::path& path, size_t bytes) {
  std::ofstream out(path, std::ios::binary);
  std::vector<char> chunk(1024 * 1024);
  uint32_t state = 0x12345678u;
  for (char& c : chunk) {
    state = state * 1664525u + 1013904223u;
    c = static_cast<char>(state >> 24);
  }
  size_t written = 0;
  while (written < bytes) {
    const size_t take = std::min(chunk.size(), bytes - written);
    out.write(chunk.data(), static_cast<std::streamsize>(take));
    written += take;
  }
}

}  // namespace

int main() {
  std::string pattern = (fs::temp_directory_path() / "meowo-bench-XXXXXX").string();
  char* dir = mkdtemp(pattern.data());
  if (!dir) {
    std::cerr << "mkdtemp failed\n";
    return 1;
  }
  const fs::path root(dir);
  try {
    uint64_t handle = open_workspace(root);
    json metrics;

    // 1. 500-page document open/save/load.
    const auto pages_start = Clock::now();
    const json paged = call(handle, {{"op", "create_document"}, {"title", "Bench 500"},
                                     {"kind", "paged"}});
    const std::string paged_id = paged["document"]["id"];
    json page_upserts = json::array();
    json layer_upserts = json::array();
    json page_order = json::array({paged["pages"][0]["id"].get<std::string>()});
    for (int i = 1; i < 500; ++i) {
      const std::string page_id = "bench-page-" + std::to_string(i);
      const std::string layer_id = "bench-layer-" + std::to_string(i);
      page_upserts.push_back(json{{"id", page_id}, {"index", i}, {"width", 595.276},
                                  {"height", 841.89}, {"background", "blank"},
                                  {"isNotePage", false}, {"sourceIndex", nullptr},
                                  {"sourceAssetId", nullptr}, {"body", nullptr}});
      layer_upserts.push_back(json{{"id", layer_id}, {"pageId", page_id}, {"index", 0},
                                   {"name", ""}, {"visible", true}, {"locked", false},
                                   {"opacity", 1.0}});
      page_order.push_back(page_id);
    }
    call(handle, {{"op", "save_document"}, {"documentId", paged_id},
                  {"upsertPages", page_upserts},
                  {"upsertLayers", layer_upserts},
                  {"pageOrder", page_order}});
    metrics["create_500_pages_ms"] = ms_since(pages_start);
    auto t = Clock::now();
    const json paged_opened = call(handle, {{"op", "open_document"}, {"id", paged_id}});
    metrics["open_500_page_doc_ms"] = ms_since(t);
    if (paged_opened["pages"].size() != 500) throw std::runtime_error("page count mismatch");
    t = Clock::now();
    const json paged_page = call(handle, {{"op", "get_page"}, {"documentId", paged_id},
                                          {"pageId", paged_opened["pages"][250]["id"]}});
    metrics["load_empty_page_in_500_doc_ms"] = ms_since(t);
    if (paged_page["layers"].size() != 1) throw std::runtime_error("page load mismatch");
    metrics["rss_after_500_pages_mib"] = peak_rss_mib();

    // 2. 20k strokes on one page, batch save + single element saves.
    const json strokes_doc = call(handle, {{"op", "create_document"}, {"title", "Bench Strokes"},
                                           {"kind", "paged"}});
    const std::string strokes_id = strokes_doc["document"]["id"];
    const std::string strokes_page = strokes_doc["pages"][0]["id"];
    const json page = call(handle, {{"op", "get_page"}, {"documentId", strokes_id},
                                    {"pageId", strokes_page}});
    const std::string layer = page["layers"][0]["id"];
    json elements = json::array();
    for (int i = 0; i < 20000; ++i) {
      const std::string id = "s-" + std::to_string(i);
      const double x = 40.0 + (i % 50) * 10.0;
      const double y = 60.0 + (i / 50) * 2.0;
      json points = json::array();
      for (int j = 0; j < 5; ++j) points.push_back(json::array({x + j * 2.0, y + j, 0.8}));
      elements.push_back(json{
          {"id", id}, {"layerId", layer}, {"index", i},
          {"data", {{"id", id}, {"type", "stroke"}, {"color", "#223344"},
                    {"width", 2.5}, {"opacity", 1.0}, {"highlighter", false},
                    {"points", points}}}});
    }
    t = Clock::now();
    call(handle, {{"op", "save_document"}, {"documentId", strokes_id},
                  {"upsertElements", elements}});
    metrics["save_20k_strokes_ms"] = ms_since(t);
    t = Clock::now();
    const json loaded_strokes = call(handle, {{"op", "get_page"}, {"documentId", strokes_id},
                                              {"pageId", strokes_page}});
    metrics["load_20k_strokes_ms"] = ms_since(t);
    if (loaded_strokes["layers"][0]["elements"].size() != 20000) {
      throw std::runtime_error("stroke count mismatch");
    }
    t = Clock::now();
    const std::string packed_req =
        json{{"documentId", strokes_id}, {"pageId", strokes_page}}.dump();
    size_t packed_size = 0;
    char* packed_err = nullptr;
    uint8_t* packed_buf =
        meowo_get_page_packed(handle, packed_req.c_str(), &packed_size, &packed_err);
    if (!packed_buf) {
      throw std::runtime_error("get_page_packed failed: " + error_text(packed_err));
    }
    metrics["load_20k_strokes_packed_ms"] = ms_since(t);
    metrics["load_20k_strokes_packed_bytes"] = packed_size;
    meowo_buffer_free(packed_buf);
    double single_total_ms = 0;
    for (int i = 0; i < 50; ++i) {
      const std::string id = "single-" + std::to_string(i);
      const json data{{"id", id}, {"type", "stroke"}, {"color", "#445566"},
                      {"width", 2.0}, {"opacity", 1.0}, {"highlighter", false},
                      {"points", json::array({json::array({10.0, 20.0, 0.5}),
                                              json::array({30.0, 40.0, 0.7})})}};
      const auto start = Clock::now();
      call(handle, {{"op", "save_document"}, {"documentId", strokes_id},
                    {"upsertElements", json::array({json{{"id", id},
                                                         {"layerId", layer},
                                                         {"index", 20000 + i},
                                                         {"data", data}}})}});
      single_total_ms += ms_since(start);
    }
    metrics["save_single_element_avg_ms"] = single_total_ms / 50.0;
    metrics["rss_after_20k_strokes_mib"] = peak_rss_mib();

    // 3. 64 MiB streaming asset add/extract.
    const fs::path asset_source = root / "bench-asset.bin";
    write_pattern(asset_source, 64ull * 1024 * 1024);
    t = Clock::now();
    const json asset = call(handle, {{"op", "add_asset_file"},
                                     {"documentId", strokes_id},
                                     {"sourcePath", asset_source.string()},
                                     {"name", "bench-asset.bin"},
                                     {"mime", "application/octet-stream"},
                                     {"kind", "attachment"}});
    metrics["add_64mib_asset_ms"] = ms_since(t);
    const fs::path extracted = root / "bench-extracted.bin";
    t = Clock::now();
    call(handle, {{"op", "extract_asset"}, {"documentId", strokes_id},
                  {"assetId", asset["id"]}, {"targetPath", extracted.string()}});
    metrics["extract_64mib_asset_ms"] = ms_since(t);
    std::error_code ec;
    if (fs::file_size(extracted, ec) != 64ull * 1024 * 1024) {
      throw std::runtime_error("asset extraction size mismatch");
    }
    metrics["peak_rss_mib"] = peak_rss_mib();

    meowo_workspace_close(handle);
    std::cout << metrics.dump(2) << "\n";
  } catch (const std::exception& e) {
    std::cerr << "bench failed: " << e.what() << "\n";
    std::error_code ec;
    fs::remove_all(root, ec);
    return 1;
  }
  std::error_code ec;
  fs::remove_all(root, ec);
  return 0;
}
