#include "meowo_core.h"

#include <nlohmann/json.hpp>

#include <sys/resource.h>
#include <unistd.h>

#include <chrono>
#include <cstdlib>
#include <filesystem>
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

json call(uint64_t handle, const json& request) {
  const std::string text = request.dump();
  char* error = nullptr;
  char* result = meowo_invoke(handle, text.c_str(), &error);
  if (!result) throw std::runtime_error("invoke failed: " + error_text(error));
  const std::string output(result);
  meowo_free(result);
  return json::parse(output);
}

}  // namespace

int main(int argc, char** argv) {
  if (argc < 3) {
    std::cerr << "usage: meowo_stress_large_pdf <source.pdf> <workspace-dir>\n";
    return 2;
  }
  const fs::path source = argv[1];
  const fs::path root = argv[2];
  fs::create_directories(root);
  char* error = nullptr;
  const uint64_t handle = meowo_workspace_open(root.string().c_str(), &error);
  if (!handle) {
    std::cerr << "workspace open failed: " << error_text(error) << "\n";
    return 1;
  }
  try {
    json metrics;
    metrics["source_bytes"] = fs::file_size(source);
    const auto import_start = Clock::now();
    const json imported = call(handle, {{"op", "import_book"}, {"sourcePath", source.string()}});
    metrics["import_ms"] = ms_since(import_start);
    metrics["pages"] = imported["pages"];
    const std::string id = imported["id"];
    const json opened = call(handle, {{"op", "open_document"}, {"id", id}});
    const json& book = opened["document"]["book"];
    metrics["vector"] = book.value("vector", "");
    metrics["vector_fallback_reason"] = book.value("vectorFallbackReason", "");
    metrics["rss_after_import_mib"] = peak_rss_mib();

    const json first_page = call(handle, {{"op", "get_page"},
                                           {"documentId", id},
                                           {"pageId", opened["pages"][0]["id"]}});
    metrics["first_page_ms"] = 0.0;
    (void)first_page;
    const auto page_start = Clock::now();
    call(handle, {{"op", "get_page"}, {"documentId", id},
                  {"pageId", opened["pages"][0]["id"]}});
    metrics["get_page_ms"] = ms_since(page_start);

    bool vector_ok = false;
    if (book.value("vector", "") == "svg") {
      const auto svg_start = Clock::now();
      const json rendered = call(handle, {{"op", "render_book_pages_svg"},
                                          {"documentId", id},
                                          {"pageIndexes", {0}}});
      metrics["render_svg_ms"] = ms_since(svg_start);
      vector_ok = !rendered["pages"].empty();
      metrics["svg_bytes"] = vector_ok ? rendered["pages"][0]["svg"].get<std::string>().size() : 0;
    } else {
      metrics["render_svg_ms"] = 0.0;
    }
    metrics["vector_page_available"] = vector_ok;
    metrics["rss_after_svg_mib"] = peak_rss_mib();

    const fs::path target = root / "stress-export.pdf";
    const auto export_start = Clock::now();
    const json exported = call(handle, {{"op", "export_pdf"},
                                        {"documentId", id},
                                        {"targetPath", target.string()},
                                        {"overwrite", true}});
    metrics["export_ms"] = ms_since(export_start);
    metrics["exported_pages"] = exported["exportedPages"].size();
    metrics["vector_pages"] = exported["vectorPages"].size();
    metrics["fallback_pages"] = exported["fallbackPages"].size();
    metrics["output_bytes"] = fs::exists(target) ? fs::file_size(target) : 0;
    metrics["peak_rss_mib"] = peak_rss_mib();
    meowo_workspace_close(handle);
    std::cout << metrics.dump(2) << "\n";
    return 0;
  } catch (const std::exception& e) {
    meowo_workspace_close(handle);
    std::cerr << "stress failed: " << e.what() << "\n";
    return 1;
  }
}
