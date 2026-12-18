#include "helpers.h"

#include <fstream>
#include <vector>

namespace fs = std::filesystem;
using namespace meowo_test;

namespace {

std::string create_doc(Core& core, const std::string& title = "Attachments") {
  return core.call({{"op", "create_document"}, {"title", title}, {"kind", "paged"}})
      ["document"]["id"];
}

void write_pattern_file(const fs::path& path, size_t bytes) {
  std::ofstream out(path, std::ios::binary);
  std::vector<char> chunk(64 * 1024);
  size_t written = 0;
  uint32_t state = 0x12345678u;
  while (written < bytes) {
    const size_t take = std::min(chunk.size(), bytes - written);
    for (size_t i = 0; i < take; ++i) {
      state = state * 1664525u + 1013904223u;
      chunk[i] = static_cast<char>(state >> 24);
    }
    out.write(chunk.data(), static_cast<std::streamsize>(take));
    written += take;
  }
}

bool files_equal(const fs::path& a, const fs::path& b) {
  std::error_code ec;
  if (fs::file_size(a, ec) != fs::file_size(b, ec)) return false;
  std::ifstream left(a, std::ios::binary);
  std::ifstream right(b, std::ios::binary);
  std::vector<char> lb(64 * 1024), rb(64 * 1024);
  while (left && right) {
    left.read(lb.data(), static_cast<std::streamsize>(lb.size()));
    right.read(rb.data(), static_cast<std::streamsize>(rb.size()));
    const auto ln = left.gcount();
    if (ln != right.gcount()) return false;
    if (std::memcmp(lb.data(), rb.data(), static_cast<size_t>(ln)) != 0) return false;
  }
  return true;
}

}  // namespace

TEST(AssetStore, StreamsLargeAssetAndExtractsByteForByte) {
  TempDir temp;
  Core core(temp.path);
  const std::string id = create_doc(core);
  const fs::path source = temp.path / "big.bin";
  write_pattern_file(source, 5 * 1024 * 1024 + 123);
  const json asset = core.call({{"op", "add_asset_file"},
                                {"documentId", id},
                                {"sourcePath", source.string()},
                                {"name", "big.bin"},
                                {"mime", "application/octet-stream"},
                                {"kind", "attachment"}});
  EXPECT_EQ(asset["size"].get<int64_t>(), static_cast<int64_t>(fs::file_size(source)));
  EXPECT_EQ(asset["kind"], "attachment");
  const std::string asset_id = asset["id"];

  expect_asset_matches_file(temp.path / "documents" / (id + ".meowo"), asset_id, source);

  const fs::path extracted = temp.path / "cache" / "extracted.bin";
  const json out = core.call({{"op", "extract_asset"}, {"documentId", id},
                              {"assetId", asset_id}, {"targetPath", extracted.string()}});
  EXPECT_EQ(out["path"], extracted.string());
  EXPECT_EQ(out["size"].get<int64_t>(), asset["size"].get<int64_t>());
  ASSERT_TRUE(fs::exists(extracted));
  EXPECT_TRUE(files_equal(source, extracted));

  const json info = core.call({{"op", "asset_info"}, {"documentId", id}, {"assetId", asset_id}});
  EXPECT_EQ(info["name"], "big.bin");
  const json listed = core.call({{"op", "list_assets"}, {"documentId", id}});
  ASSERT_EQ(listed["assets"].size(), 1u);
  EXPECT_EQ(listed["assets"][0]["referenced"], false);

  EXPECT_EQ(core.call({{"op", "search"}, {"query", "big.bin"}})["items"].size(), 1u);
  core.call({{"op", "delete_asset"}, {"documentId", id}, {"assetId", asset_id}});
  EXPECT_TRUE(core.call({{"op", "list_assets"}, {"documentId", id}})["assets"].empty());
  EXPECT_CORE_ERROR(core.call({{"op", "asset_info"}, {"documentId", id}, {"assetId", asset_id}}),
                    "asset_not_found");
}

TEST(AssetStore, ProtectsReferencedAssetsIncludingMarkdownLinks) {
  TempDir temp;
  Core core(temp.path);
  const std::string id = create_doc(core);
  const fs::path source = temp.path / "note.txt";
  write_binary_file(source, "hello");
  const json asset = core.call({{"op", "add_asset_file"},
                                {"documentId", id},
                                {"sourcePath", source.string()},
                                {"name", "note.txt"},
                                {"mime", "text/plain"}});
  const std::string asset_id = asset["id"];
  const json page = core.call({{"op", "open_document"}, {"id", id}});
  const std::string page_id = page["pages"][0]["id"];
  const json loaded = core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
  const std::string layer = loaded["layers"][0]["id"];

  core.call({{"op", "save_document"},
             {"documentId", id},
             {"upsertElements", json::array({json{
                  {"id", "att-1"}, {"layerId", layer}, {"index", 0},
                  {"data", {{"id", "att-1"}, {"type", "attachment"},
                            {"assetId", asset_id}, {"name", "note.txt"},
                            {"mime", "text/plain"}, {"size", 5},
                            {"x", 10.0}, {"y", 20.0}, {"w", 180.0}, {"h", 48.0},
                            {"opacity", 1.0}}}}})}});
  const json listed = core.call({{"op", "list_assets"}, {"documentId", id}});
  ASSERT_EQ(listed["assets"].size(), 1u);
  EXPECT_EQ(listed["assets"][0]["referenced"], true);
  EXPECT_EQ(listed["assets"][0]["referenceCount"], 1);
  EXPECT_EQ(listed["assets"][0]["references"][0]["pageIndex"], 0);
  EXPECT_EQ(listed["assets"][0]["references"][0]["type"], "attachment");
  EXPECT_CORE_ERROR(core.call({{"op", "delete_asset"}, {"documentId", id}, {"assetId", asset_id}}),
                    "asset_in_use");

  core.call({{"op", "save_document"}, {"documentId", id},
             {"deleteElements", json::array({"att-1"})}});
  // Add a text element that links to the asset in Markdown; that also counts.
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"upsertElements", json::array({json{
                  {"id", "txt-link"}, {"layerId", layer}, {"index", 0},
                  {"data", {{"id", "txt-link"}, {"type", "text"}, {"x", 10.0}, {"y", 10.0},
                            {"w", 200.0}, {"h", 60.0},
                            {"markdown", "see [file](meowo://asset/" + asset_id + ")"}}}}})}});
  const json linked = core.call({{"op", "list_assets"}, {"documentId", id}});
  EXPECT_EQ(linked["assets"][0]["references"][0]["type"], "markdown");
  EXPECT_CORE_ERROR(core.call({{"op", "delete_asset"}, {"documentId", id}, {"assetId", asset_id}}),
                    "asset_in_use");

  core.call({{"op", "save_document"}, {"documentId", id},
             {"deleteElements", json::array({"txt-link"})}});
  core.call({{"op", "delete_asset"}, {"documentId", id}, {"assetId", asset_id}});
  EXPECT_TRUE(core.call({{"op", "list_assets"}, {"documentId", id}})["assets"].empty());
}

TEST(AssetStore, RejectsOversizedFilesBeforeStreaming) {
  TempDir temp;
  Core core(temp.path);
  const std::string id = create_doc(core);
  const fs::path huge = temp.path / "huge.bin";
  {
    std::ofstream out(huge, std::ios::binary);
    out.seekp(512ll * 1024ll * 1024ll + 1);
    out.put('\0');
  }
  EXPECT_CORE_ERROR(core.call({{"op", "add_asset_file"},
                               {"documentId", id},
                               {"sourcePath", huge.string()},
                               {"name", "huge.bin"}}),
                    "asset_too_large");
  EXPECT_TRUE(core.call({{"op", "list_assets"}, {"documentId", id}})["assets"].empty());
}
