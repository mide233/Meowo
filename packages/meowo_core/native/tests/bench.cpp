#include "meowo_core.h"

#include <nlohmann/json.hpp>

#include <sys/resource.h>
#include <unistd.h>

#include <algorithm>
#include <chrono>
#include <cstdint>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <stdexcept>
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

void append_le_u32(std::vector<uint8_t>& out, uint32_t v) {
  out.push_back(static_cast<uint8_t>(v & 0xFFu));
  out.push_back(static_cast<uint8_t>((v >> 8) & 0xFFu));
  out.push_back(static_cast<uint8_t>((v >> 16) & 0xFFu));
  out.push_back(static_cast<uint8_t>((v >> 24) & 0xFFu));
}

void append_le_f32(std::vector<uint8_t>& out, float f) {
  uint32_t bits = 0;
  std::memcpy(&bits, &f, sizeof(bits));
  append_le_u32(out, bits);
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

void write_minimal_pdf(const fs::path& path) {
  std::string pdf = "%PDF-1.4\n";
  std::vector<size_t> offsets(6, 0);
  auto add_obj = [&](int num, const std::string& body) {
    offsets[static_cast<size_t>(num)] = pdf.size();
    pdf += std::to_string(num) + " 0 obj\n" + body + "\nendobj\n";
  };
  add_obj(1, "<< /Type /Catalog /Pages 2 0 R >>");
  add_obj(2, "<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
  add_obj(3,
          "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] "
          "/Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>");
  add_obj(4, "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>");
  const std::string stream =
      "BT /F1 18 Tf 72 720 Td (Meowo Benchmark PDF Page 1) Tj "
      "0 -28 Td (Vector text rendering latency test) Tj ET\n";
  add_obj(5, "<< /Length " + std::to_string(stream.size()) + " >>\nstream\n" +
                 stream + "endstream");
  const size_t xref_offset = pdf.size();
  pdf += "xref\n0 6\n";
  pdf += "0000000000 65535 f \n";
  for (size_t i = 1; i <= 5; ++i) {
    char buf[32];
    std::snprintf(buf, sizeof(buf), "%010zu 00000 n \n", offsets[i]);
    pdf += buf;
  }
  pdf += "trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n";
  pdf += std::to_string(xref_offset) + "\n%%EOF\n";

  std::ofstream out(path, std::ios::binary);
  out.write(pdf.data(), static_cast<std::streamsize>(pdf.size()));
  if (!out) throw std::runtime_error("failed to write minimal benchmark PDF");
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
                                  {"sourceAssetId", nullptr}});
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

    // 2. 20k strokes on one page, JSON batch save + MPK1 packed batch save + single element saves.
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

    // 2b. 20k strokes packed save (meowo_save_document_packed / MPK1).
    const json packed_doc =
        call(handle, {{"op", "create_document"}, {"title", "Bench Packed Strokes"},
                      {"kind", "paged"}});
    const std::string packed_doc_id = packed_doc["document"]["id"];
    const std::string packed_page_id = packed_doc["pages"][0]["id"];
    const json packed_page = call(handle, {{"op", "get_page"},
                                           {"documentId", packed_doc_id},
                                           {"pageId", packed_page_id}});
    const std::string packed_layer = packed_page["layers"][0]["id"];
    json packed_elems = json::array();
    for (int i = 0; i < 20000; ++i) {
      const std::string id = "ps-" + std::to_string(i);
      packed_elems.push_back(json{
          {"id", id},
          {"layerId", packed_layer},
          {"index", i},
          {"data",
           {{"id", id},
            {"type", "stroke"},
            {"color", "#223344"},
            {"width", 2.5},
            {"opacity", 1.0},
            {"highlighter", false}}}});
    }
    const std::string header_json =
        json{{"op", "save_document"},
             {"documentId", packed_doc_id},
             {"upsertElements", packed_elems}}
            .dump();
    std::vector<uint8_t> mpk1;
    mpk1.reserve(12 + header_json.size() + 20000u * (16u + 5u * 12u));
    mpk1.push_back('M');
    mpk1.push_back('P');
    mpk1.push_back('K');
    mpk1.push_back('1');
    append_le_u32(mpk1, static_cast<uint32_t>(header_json.size()));
    mpk1.insert(mpk1.end(), header_json.begin(), header_json.end());
    append_le_u32(mpk1, 20000u);
    for (int i = 0; i < 20000; ++i) {
      const std::string id = "ps-" + std::to_string(i);
      append_le_u32(mpk1, static_cast<uint32_t>(id.size()));
      mpk1.insert(mpk1.end(), id.begin(), id.end());
      append_le_u32(mpk1, 5u);
      const float x = 40.0f + static_cast<float>(i % 50) * 10.0f;
      const float y = 60.0f + static_cast<float>(i / 50) * 2.0f;
      for (int j = 0; j < 5; ++j) {
        append_le_f32(mpk1, x + static_cast<float>(j) * 2.0f);
        append_le_f32(mpk1, y + static_cast<float>(j));
        append_le_f32(mpk1, 0.8f);
      }
    }
    t = Clock::now();
    char* save_packed_err = nullptr;
    char* save_packed_res = meowo_save_document_packed(
        handle, mpk1.data(), mpk1.size(), &save_packed_err);
    if (!save_packed_res) {
      throw std::runtime_error("save_document_packed failed: " +
                               error_text(save_packed_err));
    }
    metrics["save_20k_strokes_packed_ms"] = ms_since(t);
    meowo_free(save_packed_res);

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

    // 4. PDF RGBA cold & hot render + EPUB reflow page.
    const fs::path bench_pdf = root / "bench-sample.pdf";
    write_minimal_pdf(bench_pdf);
    const json pdf_imported =
        call(handle, {{"op", "import_book"}, {"sourcePath", bench_pdf.string()}});
    const std::string pdf_doc_id = pdf_imported["id"];
    // Close & reopen workspace so BookSessionCache starts completely cold.
    meowo_workspace_close(handle);
    handle = open_workspace(root);

    int32_t rw = 0, rh = 0, rstride = 0;
    char* rerr = nullptr;
    t = Clock::now();
    uint8_t* cold_px = meowo_render_book_page_rgba(
        handle, pdf_doc_id.c_str(), 0, 1.5, 0, 0, 0, 0, &rw, &rh, &rstride,
        &rerr);
    if (!cold_px) {
      throw std::runtime_error("cold render_book_page_rgba failed: " +
                               error_text(rerr));
    }
    metrics["render_book_page_rgba_cold_ms"] = ms_since(t);
    meowo_buffer_free(cold_px);

    t = Clock::now();
    uint8_t* hot_px = meowo_render_book_page_rgba(
        handle, pdf_doc_id.c_str(), 0, 1.5, 0, 0, 0, 0, &rw, &rh, &rstride,
        &rerr);
    if (!hot_px) {
      throw std::runtime_error("hot render_book_page_rgba failed: " +
                               error_text(rerr));
    }
    metrics["render_book_page_rgba_hot_ms"] = ms_since(t);
    meowo_buffer_free(hot_px);

#ifdef MEOWO_TEST_FIXTURES_DIR
    const fs::path epub_fixture = fs::path(MEOWO_TEST_FIXTURES_DIR) / "sample.epub";
    if (fs::exists(epub_fixture)) {
      const json epub_imported =
          call(handle, {{"op", "import_book"}, {"sourcePath", epub_fixture.string()}});
      const std::string epub_doc_id = epub_imported["id"];
      t = Clock::now();
      const json reflow = call(handle, {{"op", "get_epub_reflow_page"},
                                        {"documentId", epub_doc_id},
                                        {"pageIndex", 0},
                                        {"width", 595.276},
                                        {"height", 841.89},
                                        {"fontSize", 14.0}});
      metrics["epub_reflow_page_ms"] = ms_since(t);
      if (reflow.value("pageCount", 0) <= 0) {
        throw std::runtime_error("epub reflow returned zero pages");
      }
    }
#endif

    meowo_workspace_close(handle);
    handle = 0;

    // 5. 500-document workspace: cold open, FTS5 search, backlinks, embedded task harvest.
    const fs::path ws500 = root / "ws-500";
    fs::create_directories(ws500);
    uint64_t h500 = open_workspace(ws500);
    const json hub_doc = call(h500, {{"op", "create_document"},
                                     {"title", "Quantum Architecture Hub"},
                                     {"kind", "paged"}});
    const std::string hub_id = hub_doc["document"]["id"];
    for (int i = 1; i < 500; ++i) {
      const json created =
          call(h500, {{"op", "create_document"},
                      {"title", "Bench Note " + std::to_string(i)},
                      {"kind", "paged"}});
      const std::string doc_id = created["document"]["id"];
      const std::string page_id = created["pages"][0]["id"];
      std::string md = "Notes section " + std::to_string(i) +
                       " covering geometry and systems.\n";
      if (i % 5 == 0) {
        md += "See [[Quantum Architecture Hub]] for references.\n";
        md += "- [ ] Review proof " + std::to_string(i) + "\n";
      }
      if (i % 10 == 0) {
        md += "Key result: hyperbolic manifold theorem holds globally.\n";
      }
      const json page_obj = call(h500, {{"op", "get_page"},
                                        {"documentId", doc_id},
                                        {"pageId", page_id}});
      const std::string layer_id = page_obj["layers"][0]["id"];
      call(h500, {{"op", "save_document"},
                  {"documentId", doc_id},
                  {"upsertElements",
                   json::array({json{{"id", "bench-txt-" + std::to_string(i)},
                                     {"layerId", layer_id},
                                     {"index", 0},
                                     {"data",
                                      {{"id", "bench-txt-" + std::to_string(i)},
                                       {"type", "text"},
                                       {"x", 40.0},
                                       {"y", 40.0},
                                       {"w", 400.0},
                                       {"h", 300.0},
                                       {"markdown", md}}}}})}});
    }
    meowo_workspace_close(h500);

    t = Clock::now();
    h500 = open_workspace(ws500);
    metrics["cold_open_500_docs_ms"] = ms_since(t);

    t = Clock::now();
    const json search_res = call(h500, {{"op", "search"},
                                        {"query", "hyperbolic manifold"},
                                        {"includeSnippets", true}});
    metrics["fts5_search_500_docs_ms"] = ms_since(t);
    if (search_res["items"].empty()) {
      throw std::runtime_error("fts5 search returned zero items");
    }

    t = Clock::now();
    const json backlinks =
        call(h500, {{"op", "list_document_backlinks"}, {"documentId", hub_id}});
    metrics["list_backlinks_ms"] = ms_since(t);
    if (backlinks["mentioningDocuments"].empty()) {
      throw std::runtime_error("list_document_backlinks returned zero hits");
    }

    t = Clock::now();
    const json harvested = call(h500, {{"op", "harvest_embedded_tasks"}});
    metrics["harvest_embedded_tasks_ms"] = ms_since(t);
    if (harvested["items"].empty()) {
      throw std::runtime_error("harvest_embedded_tasks returned zero tasks");
    }

    metrics["peak_rss_mib"] = peak_rss_mib();
    meowo_workspace_close(h500);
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
