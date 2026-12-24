#include "helpers.h"

#include <sys/stat.h>

#include <cstring>
#include <fstream>
#include <sstream>
#include <string>
#include <vector>

namespace fs = std::filesystem;
using namespace meowo_test;

#ifdef MEOWO_HAS_MUPDF

namespace {

fs::path blob_file_path(const fs::path& root, const std::string& sha256) {
  return root / "blobs" / sha256.substr(0, 2) / sha256;
}

void expect_files_equal_byte_for_byte(const fs::path& actual_path,
                                      const fs::path& expected_path) {
  std::error_code ec1, ec2;
  const auto actual_size = fs::file_size(actual_path, ec1);
  const auto expected_size = fs::file_size(expected_path, ec2);
  ASSERT_FALSE(ec1) << actual_path;
  ASSERT_FALSE(ec2) << expected_path;
  ASSERT_EQ(actual_size, expected_size);

  std::ifstream in_actual(actual_path, std::ios::binary);
  std::ifstream in_expected(expected_path, std::ios::binary);
  ASSERT_TRUE(in_actual);
  ASSERT_TRUE(in_expected);
  std::vector<char> buf_a(256 * 1024);
  std::vector<char> buf_e(256 * 1024);
  uintmax_t offset = 0;
  while (offset < actual_size) {
    const auto chunk = static_cast<std::streamsize>(
        std::min<uintmax_t>(buf_a.size(), actual_size - offset));
    in_actual.read(buf_a.data(), chunk);
    in_expected.read(buf_e.data(), chunk);
    ASSERT_EQ(in_actual.gcount(), chunk);
    ASSERT_EQ(in_expected.gcount(), chunk);
    ASSERT_EQ(std::memcmp(buf_a.data(), buf_e.data(), static_cast<size_t>(chunk)), 0)
        << "blob bytes differ at offset " << offset;
    offset += static_cast<uintmax_t>(chunk);
  }
}

void index_book_to_completion(Core& core, const std::string& doc_id,
                              int batch_size = 32) {
  for (int guard = 0; guard < 100; ++guard) {
    const json step = core.call({{"op", "index_book_pages_step"},
                                 {"documentId", doc_id},
                                 {"batchSize", batch_size}});
    if (step["done"].get<bool>()) return;
  }
  ADD_FAILURE() << "index_book_pages_step did not finish within 100 steps";
}

std::string render_rgba_error_code(Core& core, const std::string& doc_id,
                                   int32_t page_index, double scale,
                                   int32_t clip_x = 0, int32_t clip_y = 0,
                                   int32_t clip_w = 0, int32_t clip_h = 0) {
  int32_t w = 0, h = 0, stride = 0;
  char* err = nullptr;
  uint8_t* px = meowo_render_book_page_rgba(
      core.handle(), doc_id.c_str(), page_index, scale, clip_x, clip_y, clip_w,
      clip_h, &w, &h, &stride, &err);
  if (px) {
    meowo_buffer_free(px);
    if (err) meowo_free(err);
    return "";
  }
  std::string code;
  if (err) {
    const json parsed = json::parse(err, nullptr, false);
    if (parsed.is_object()) code = parsed.value("code", "");
    meowo_free(err);
  }
  return code;
}

bool buffer_has_non_white_pixel(const uint8_t* rgba, int32_t w, int32_t h,
                                int32_t stride) {
  for (int32_t y = 0; y < h; ++y) {
    const uint8_t* row = rgba + static_cast<size_t>(y) * stride;
    for (int32_t x = 0; x < w; ++x) {
      if (row[x * 4] < 245 || row[x * 4 + 1] < 245 || row[x * 4 + 2] < 245) {
        return true;
      }
    }
  }
  return false;
}

}  // namespace

TEST(BookImport, ProbesImportsRendersRgbaAndIndexesPdf) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "vector.pdf";
  write_vector_pdf(pdf);

  const json probe =
      core.call({{"op", "probe_book"}, {"sourcePath", pdf.string()}});
  EXPECT_EQ(probe["pageCount"], 2);
  EXPECT_EQ(probe["encrypted"], false);
  EXPECT_NE(probe["format"].get<std::string>().find("PDF"), std::string::npos);

  const fs::path progress = temp.path / "import-progress.json";
  const json imported = core.call({{"op", "import_book"},
                                   {"sourcePath", pdf.string()},
                                   {"progressPath", progress.string()}});
  const std::string id = imported["id"];
  const std::string sha = imported["sourceBlob"];
  EXPECT_EQ(imported["pages"], 2);
  EXPECT_EQ(imported["pageCount"], 2);
  EXPECT_EQ(imported["bookFormat"], "pdf");
  EXPECT_EQ(imported["encrypted"], false);
  EXPECT_EQ(sha.size(), 64u);
  ASSERT_TRUE(fs::exists(progress));
  {
    std::ifstream in(progress);
    std::stringstream buffer;
    buffer << in.rdbuf();
    const json value = json::parse(buffer.str());
    EXPECT_EQ(value["phase"], "done");
    EXPECT_EQ(value["total"], 2);
  }

  // Instant import queues an async background full-text indexing job.
  const json initial_idx =
      core.call({{"op", "get_book_index_status"}, {"documentId", id}});
  EXPECT_EQ(initial_idx["status"], "pending");
  EXPECT_EQ(initial_idx["done"], false);
  EXPECT_EQ(initial_idx["indexedPages"], 0);
  EXPECT_EQ(initial_idx["totalPages"], 2);

  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const json& doc = opened["document"];
  EXPECT_EQ(doc["kind"], "book");
  EXPECT_EQ(doc["title"], "vector");
  EXPECT_EQ(doc["book"]["format"], "pdf");
  EXPECT_EQ(doc["book"]["mime"], "application/pdf");
  EXPECT_EQ(doc["book"]["vector"], "rgba");
  EXPECT_EQ(doc["book"]["assetId"], sha);
  EXPECT_EQ(doc["book"]["encrypted"], false);
  EXPECT_EQ(doc["book"]["pageCount"], 2);
  ASSERT_EQ(opened["pages"].size(), 2u);
  EXPECT_EQ(opened["pages"][0]["sourceIndex"], 0);
  EXPECT_EQ(opened["pages"][1]["sourceIndex"], 1);
  EXPECT_TRUE(opened["pages"][0]["sourceAssetId"].is_null());
  EXPECT_NEAR(opened["pages"][0]["width"].get<double>(), 300.0, 0.01);
  EXPECT_NEAR(opened["pages"][0]["height"].get<double>(), 400.0, 0.01);

  const json page = core.call({{"op", "get_page"},
                               {"documentId", id},
                               {"pageId", opened["pages"][0]["id"]}});
  EXPECT_FALSE(page.contains("body"));
  ASSERT_EQ(page["layers"].size(), 1u);
  EXPECT_TRUE(page["layers"][0]["elements"].empty());

  // Unified native RGBA rendering via BookSessionCache (full page + clipped tile).
  for (int32_t page_index : {0, 1}) {
    int32_t w = 0, h = 0, stride = 0;
    char* err = nullptr;
    uint8_t* rgba = meowo_render_book_page_rgba(
        core.handle(), id.c_str(), page_index, 1.0, 0, 0, 0, 0, &w, &h, &stride,
        &err);
    ASSERT_NE(rgba, nullptr) << (err ? err : "");
    EXPECT_EQ(w, 300);
    EXPECT_EQ(h, 400);
    EXPECT_EQ(stride, 300 * 4);
    EXPECT_TRUE(buffer_has_non_white_pixel(rgba, w, h, stride));
    meowo_buffer_free(rgba);
  }
  {
    int32_t w = 0, h = 0, stride = 0;
    char* err = nullptr;
    uint8_t* tile = meowo_render_book_page_rgba(
        core.handle(), id.c_str(), 0, 2.0, 20, 20, 120, 100, &w, &h, &stride,
        &err);
    ASSERT_NE(tile, nullptr) << (err ? err : "");
    EXPECT_EQ(w, 120);
    EXPECT_EQ(h, 100);
    EXPECT_EQ(stride, 120 * 4);
    meowo_buffer_free(tile);
  }

  // Incremental background indexing populates book_page_texts + FTS5.
  index_book_to_completion(core, id, 1);
  const json done_idx =
      core.call({{"op", "get_book_index_status"}, {"documentId", id}});
  EXPECT_EQ(done_idx["status"], "done");
  EXPECT_EQ(done_idx["done"], true);
  EXPECT_EQ(done_idx["indexedPages"], 2);

  EXPECT_EQ(core.call({{"op", "search"}, {"query", "Hello Vector"}})["items"].size(),
            1u);
  EXPECT_EQ(core.call({{"op", "search"}, {"query", "Page Two"}})["items"].size(),
            1u);

  const json assets = core.call({{"op", "list_assets"}, {"documentId", id}});
  EXPECT_TRUE(assets["assets"].empty());
  const json source_info =
      core.call({{"op", "asset_info"}, {"assetId", doc["book"]["assetId"]}});
  EXPECT_EQ(source_info["kind"], "book_pdf");
  EXPECT_EQ(source_info["mime"], "application/pdf");
  EXPECT_EQ(source_info["localState"], "local");
  EXPECT_EQ(source_info["pinned"], true);
  EXPECT_CORE_ERROR(
      core.call({{"op", "delete_asset"}, {"assetId", doc["book"]["assetId"]}}),
      "asset_in_use");

  expect_files_equal_byte_for_byte(blob_file_path(temp.path, sha), pdf);
}

TEST(BookImport, StreamsLargePdfSourceByteForByteAndDeduplicates) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "large-ish.pdf";
  const size_t padding = 5 * 1024 * 1024;
  write_vector_pdf(pdf, padding);

  const json first =
      core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const std::string id = first["id"];
  const std::string sha = first["sourceBlob"];
  EXPECT_EQ(first["deduplicated"], false);
  expect_files_equal_byte_for_byte(blob_file_path(temp.path, sha), pdf);

  // Content-addressed blob deduplication avoids storing duplicate copies.
  const json second =
      core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  EXPECT_EQ(second["sourceBlob"], sha);
  EXPECT_EQ(second["deduplicated"], true);

  for (int32_t page_index : {0, 1}) {
    int32_t w = 0, h = 0, stride = 0;
    char* err = nullptr;
    uint8_t* rgba = meowo_render_book_page_rgba(
        core.handle(), id.c_str(), page_index, 1.0, 0, 0, 0, 0, &w, &h, &stride,
        &err);
    ASSERT_NE(rgba, nullptr) << (err ? err : "");
    EXPECT_EQ(w, 300);
    EXPECT_EQ(h, 400);
    meowo_buffer_free(rgba);
  }
}

TEST(BookImport, ImportsEpubAsVectorBookRendersRgbaAndBakesToPdf) {
  TempDir temp;
  Core core(temp.path);
  const fs::path epub = fixture_path("sample.epub");
  ASSERT_TRUE(fs::exists(epub));
  const json probe =
      core.call({{"op", "probe_book"}, {"sourcePath", epub.string()}});
  EXPECT_GT(probe["pageCount"].get<int>(), 0);
  EXPECT_EQ(probe["format"], "EPUB");

  const json imported =
      core.call({{"op", "import_book"}, {"sourcePath", epub.string()}});
  const std::string id = imported["id"];
  const std::string sha = imported["sourceBlob"];
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const json& book = opened["document"]["book"];
  EXPECT_EQ(opened["document"]["kind"], "book");
  EXPECT_EQ(book["format"], "epub");
  EXPECT_EQ(book["mime"], "application/epub+zip");
  EXPECT_EQ(book["vector"], "rgba");
  EXPECT_EQ(book["assetId"], sha);
  EXPECT_GT(opened["pages"].size(), 0u);
  expect_files_equal_byte_for_byte(blob_file_path(temp.path, sha), epub);

  // EPUB renders natively to RGBA8888 via BookSessionCache.
  {
    int32_t w = 0, h = 0, stride = 0;
    char* err = nullptr;
    uint8_t* rgba = meowo_render_book_page_rgba(
        core.handle(), id.c_str(), 0, 1.0, 0, 0, 0, 0, &w, &h, &stride, &err);
    ASSERT_NE(rgba, nullptr) << (err ? err : "");
    EXPECT_GT(w, 0);
    EXPECT_GT(h, 0);
    meowo_buffer_free(rgba);
  }

  // Vector EPUB-to-PDF export preserves vector pages without raster fallback.
  const fs::path target = temp.path / "epub-export.pdf";
  const json exported = core.call({{"op", "export_pdf"},
                                   {"documentId", id},
                                   {"targetPath", target.string()}});
  EXPECT_TRUE(fs::exists(target));
  EXPECT_FALSE(exported["vectorPages"].empty());
  EXPECT_TRUE(exported["fallbackPages"].empty());

  // 1-tap bake EPUB to a fixed-layout PDF copy leaves original EPUB intact.
  const json baked = core.call({{"op", "bake_epub_to_pdf"}, {"documentId", id}});
  EXPECT_EQ(baked["kind"], "book");
  EXPECT_EQ(baked["bookFormat"], "pdf");
  EXPECT_GT(baked["pageCount"].get<int>(), 0);
  EXPECT_NE(baked["id"], id);
}

TEST(BookImport, ImportsMarkdownIntoEditableBodyPage) {
  TempDir temp;
  Core core(temp.path);
  const fs::path md = temp.path / "lecture.md";
  write_binary_file(md, "# 课堂笔记\n\n量子力学与线性代数。\n");
  const json imported =
      core.call({{"op", "import_markdown"}, {"sourcePath", md.string()}});
  const std::string id = imported["id"];
  EXPECT_EQ(imported["pages"], 1);
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  EXPECT_EQ(opened["document"]["kind"], "paged");
  ASSERT_EQ(opened["pages"].size(), 1u);
  EXPECT_FALSE(opened["pages"][0].contains("hasBody"));
  const json page = core.call({{"op", "get_page"},
                               {"documentId", id},
                               {"pageId", opened["pages"][0]["id"]}});
  EXPECT_FALSE(page.contains("body"));
  ASSERT_EQ(page["layers"].size(), 1u);
  ASSERT_EQ(page["layers"][0]["elements"].size(), 1u);
  EXPECT_EQ(page["layers"][0]["elements"][0]["type"], "text");
  EXPECT_NE(page["layers"][0]["elements"][0]["markdown"]
                .get<std::string>()
                .find("量子力学"),
            std::string::npos);
  EXPECT_EQ(core.call({{"op", "search"}, {"query", "线性代数"}})["items"].size(),
            1u);
}

TEST(BookImport, EncryptedPdfRequiresPasswordSkipsFtsAndSupportsSessionUnlock) {
  TempDir temp;
  Core core(temp.path);
  const fs::path plain = temp.path / "plain.pdf";
  const fs::path encrypted = temp.path / "encrypted.pdf";
  write_vector_pdf(plain);
  write_encrypted_pdf(plain, encrypted, "secret");

  EXPECT_CORE_ERROR(
      core.call({{"op", "probe_book"}, {"sourcePath", encrypted.string()}}),
      "book_password_required");
  EXPECT_CORE_ERROR(core.call({{"op", "probe_book"},
                               {"sourcePath", encrypted.string()},
                               {"password", "wrong"}}),
                    "book_password_invalid");
  const json probe = core.call({{"op", "probe_book"},
                                {"sourcePath", encrypted.string()},
                                {"password", "secret"}});
  EXPECT_EQ(probe["pageCount"], 2);
  EXPECT_EQ(probe["encrypted"], true);

  EXPECT_CORE_ERROR(core.call({{"op", "import_book"},
                               {"sourcePath", encrypted.string()},
                               {"password", "wrong"}}),
                    "book_password_invalid");
  const json imported = core.call({{"op", "import_book"},
                                   {"sourcePath", encrypted.string()},
                                   {"password", "secret"}});
  const std::string id = imported["id"];
  const std::string sha = imported["sourceBlob"];
  EXPECT_EQ(imported["encrypted"], true);

  // Ciphertext blob is stored bit-for-bit untouched.
  expect_files_equal_byte_for_byte(blob_file_path(temp.path, sha), encrypted);

  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  EXPECT_EQ(opened["document"]["book"]["vector"], "rgba");
  EXPECT_EQ(opened["document"]["book"]["encrypted"], true);

  // Encrypted PDFs are NEVER indexed into plaintext FTS5.
  const json idx_status =
      core.call({{"op", "get_book_index_status"}, {"documentId", id}});
  EXPECT_EQ(idx_status["status"], "skipped_encrypted");
  EXPECT_EQ(idx_status["done"], true);
  EXPECT_EQ(idx_status["indexedPages"], 0);

  // Immediately after import, RAM session password allows RGBA rendering & vector export.
  {
    int32_t w = 0, h = 0, stride = 0;
    char* err = nullptr;
    uint8_t* rgba = meowo_render_book_page_rgba(
        core.handle(), id.c_str(), 0, 1.0, 0, 0, 0, 0, &w, &h, &stride, &err);
    ASSERT_NE(rgba, nullptr) << (err ? err : "");
    EXPECT_EQ(w, 300);
    EXPECT_EQ(h, 400);
    meowo_buffer_free(rgba);
  }

  // Evicting the session clears the RAM password: PDF is locked again until unlocked.
  core.call({{"op", "evict_book_session"}, {"documentId", id}});
  const json locked_info =
      core.call({{"op", "get_book_reader_info"}, {"documentId", id}});
  EXPECT_EQ(locked_info["available"], false);
  EXPECT_EQ(locked_info["reason"], "encrypted_pdf");
  EXPECT_EQ(locked_info["encrypted"], true);
  EXPECT_EQ(locked_info["unlocked"], false);
  EXPECT_EQ(render_rgba_error_code(core, id, 0, 1.0), "book_password_required");

  // Exporting while locked cannot decrypt source and reports fallback pages.
  const fs::path locked_target = temp.path / "encrypted-locked-out.pdf";
  const json locked_export =
      core.call({{"op", "export_pdf"},
                 {"documentId", id},
                 {"targetPath", locked_target.string()}});
  EXPECT_TRUE(fs::exists(locked_target));
  EXPECT_TRUE(locked_export["vectorPages"].empty());
  EXPECT_EQ(locked_export["fallbackPages"].size(), 2u);

  // Unlocking with the wrong password fails; unlocking with the right password restores access.
  EXPECT_CORE_ERROR(core.call({{"op", "unlock_book_session"},
                               {"documentId", id},
                               {"password", "wrong"}}),
                    "book_password_invalid");
  const json unlocked = core.call({{"op", "unlock_book_session"},
                                   {"documentId", id},
                                   {"password", "secret"}});
  EXPECT_EQ(unlocked["unlocked"], true);

  const json unlocked_info =
      core.call({{"op", "get_book_reader_info"}, {"documentId", id}});
  EXPECT_EQ(unlocked_info["available"], true);
  EXPECT_EQ(unlocked_info["unlocked"], true);

  const fs::path unlocked_target = temp.path / "encrypted-unlocked-out.pdf";
  const json unlocked_export =
      core.call({{"op", "export_pdf"},
                 {"documentId", id},
                 {"targetPath", unlocked_target.string()}});
  EXPECT_TRUE(fs::exists(unlocked_target));
  EXPECT_EQ(unlocked_export["vectorPages"], json::array({1, 2}));
  EXPECT_TRUE(unlocked_export["fallbackPages"].empty());
}

TEST(BookImport, KeepsSourcePagesImmutableWhileAllowingNotePages) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "book.pdf";
  write_vector_pdf(pdf);
  const json imported =
      core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const std::string id = imported["id"];
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const std::string p0 = opened["pages"][0]["id"];
  const std::string p1 = opened["pages"][1]["id"];

  EXPECT_CORE_ERROR(core.call({{"op", "save_document"},
                               {"documentId", id},
                               {"deletePages", json::array({p0})}}),
                    "book_source_immutable");
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"},
                               {"documentId", id},
                               {"pageOrder", json::array({p1, p0})}}),
                    "book_source_immutable");

  json modified = opened["pages"][0];
  modified["width"] = 500.0;
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"},
                               {"documentId", id},
                               {"upsertPages", json::array({modified})}}),
                    "book_source_immutable");
  EXPECT_CORE_ERROR(
      core.call({{"op", "save_document"},
                 {"documentId", id},
                 {"upsertPages",
                  json::array({json{{"id", "fake-source"},
                                    {"index", 2},
                                    {"width", 300.0},
                                    {"height", 400.0},
                                    {"background", "blank"},
                                    {"isNotePage", false}}})}}),
      "book_source_immutable");

  // Insert a note page between source pages.
  const json note_page{{"id", "note-page"},
                       {"index", 1},
                       {"width", 595.276},
                       {"height", 841.89},
                       {"background", "blank"},
                       {"isNotePage", true},
                       {"sourceIndex", nullptr},
                       {"sourceAssetId", nullptr}};
  const json note_layer{{"id", "note-layer"},
                        {"pageId", "note-page"},
                        {"index", 0},
                        {"name", "Notes"},
                        {"visible", true},
                        {"locked", false},
                        {"opacity", 1.0}};
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"upsertPages", json::array({note_page})},
             {"upsertLayers", json::array({note_layer})},
             {"pageOrder", json::array({p0, "note-page", p1})}});
  const json updated = core.call({{"op", "open_document"}, {"id", id}});
  ASSERT_EQ(updated["pages"].size(), 3u);
  EXPECT_TRUE(updated["pages"][1]["isNotePage"]);
  EXPECT_EQ(updated["pages"][2]["id"], p1);

  // Removing the note page leaves the source pages intact and ordered.
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"deletePages", json::array({"note-page"})},
             {"pageOrder", json::array({p0, p1})}});
  EXPECT_EQ(core.call({{"op", "open_document"}, {"id", id}})["pages"].size(),
            2u);
}

TEST(BookImport, RejectsDirectoriesFifosInvalidMarkdownAndWrongTypes) {
  TempDir temp;
  Core core(temp.path);
  const fs::path dir = temp.path / "dir.md";
  fs::create_directories(dir);
  EXPECT_CORE_ERROR(
      core.call({{"op", "import_markdown"}, {"sourcePath", dir.string()}}),
      "file_unreadable");
  EXPECT_CORE_ERROR(
      core.call({{"op", "probe_book"}, {"sourcePath", dir.string()}}),
      "file_not_found");
  EXPECT_CORE_ERROR(
      core.call({{"op", "import_book"}, {"sourcePath", dir.string()}}),
      "file_not_found");

  const fs::path fifo = temp.path / "pipe.md";
  ASSERT_EQ(::mkfifo(fifo.string().c_str(), 0644), 0);
  EXPECT_CORE_ERROR(
      core.call({{"op", "import_markdown"}, {"sourcePath", fifo.string()}}),
      "file_unreadable");
  EXPECT_CORE_ERROR(
      core.call({{"op", "probe_book"}, {"sourcePath", fifo.string()}}),
      "file_not_found");

  const fs::path invalid_utf8 = temp.path / "bad.md";
  write_binary_file(invalid_utf8, "hello \xFF world");
  EXPECT_CORE_ERROR(core.call({{"op", "import_markdown"},
                               {"sourcePath", invalid_utf8.string()}}),
                    "file_unreadable");
  std::string nul_path = invalid_utf8.string();
  nul_path.push_back('\0');
  nul_path += ".x";
  EXPECT_CORE_ERROR(
      core.call({{"op", "import_markdown"}, {"sourcePath", nul_path}}),
      "bad_request");

  const fs::path empty = temp.path / "empty.md";
  write_binary_file(empty, "");
  const json empty_doc =
      core.call({{"op", "import_markdown"}, {"sourcePath", empty.string()}});
  EXPECT_EQ(empty_doc["pages"], 1);
  EXPECT_CORE_ERROR(core.call({{"op", "import_markdown"},
                               {"sourcePath", empty.string()},
                               {"title", 123}}),
                    "bad_request");

  const fs::path pdf = temp.path / "book.pdf";
  write_vector_pdf(pdf);
  EXPECT_CORE_ERROR(core.call({{"op", "probe_book"},
                               {"sourcePath", pdf.string()},
                               {"password", 123}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "probe_book"},
                               {"sourcePath", pdf.string()},
                               {"password", nullptr}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "import_book"},
                               {"sourcePath", pdf.string()},
                               {"progressPath", 123}}),
                    "bad_request");
}

TEST(BookImport, DetectsPdfEpubByContentAndValidatesRgbaRenderParams) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "actual_pdf.epub";
  write_vector_pdf(pdf);
  const json pdf_probe =
      core.call({{"op", "probe_book"}, {"sourcePath", pdf.string()}});
  EXPECT_EQ(pdf_probe["pageCount"], 2);
  const json pdf_imported =
      core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const json pdf_doc =
      core.call({{"op", "open_document"}, {"id", pdf_imported["id"]}})
          ["document"];
  EXPECT_EQ(pdf_doc["book"]["format"], "pdf");
  EXPECT_EQ(pdf_doc["book"]["mime"], "application/pdf");
  EXPECT_EQ(pdf_doc["book"]["vector"], "rgba");

  const fs::path epub = temp.path / "actual_epub.pdf";
  fs::copy_file(fixture_path("sample.epub"), epub);
  const json epub_probe =
      core.call({{"op", "probe_book"}, {"sourcePath", epub.string()}});
  EXPECT_GT(epub_probe["pageCount"].get<int>(), 0);
  const json epub_imported =
      core.call({{"op", "import_book"}, {"sourcePath", epub.string()}});
  const json epub_doc =
      core.call({{"op", "open_document"}, {"id", epub_imported["id"]}})
          ["document"];
  EXPECT_EQ(epub_doc["book"]["format"], "epub");
  EXPECT_EQ(epub_doc["book"]["mime"], "application/epub+zip");
  EXPECT_EQ(epub_doc["book"]["vector"], "rgba");

  const std::string id = pdf_imported["id"];
  EXPECT_EQ(render_rgba_error_code(core, id, -1, 1.0), "page_not_found");
  EXPECT_EQ(render_rgba_error_code(core, id, 2, 1.0), "page_not_found");
  EXPECT_EQ(render_rgba_error_code(core, id, 0, 0.0), "bad_request");
  EXPECT_EQ(render_rgba_error_code(core, id, 0, 99.0), "bad_request");
  EXPECT_EQ(render_rgba_error_code(core, id, 0, 1.0, 9999, 9999, 10, 10),
            "bad_request");
  EXPECT_EQ(render_rgba_error_code(core, "missing-doc", 0, 1.0),
            "document_not_found");
}

TEST(BookImport, RejectsSourcePageBodyChangesButAllowsSourceAnnotations) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "book.pdf";
  write_vector_pdf(pdf);
  const json imported =
      core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const std::string id = imported["id"];
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const std::string page_id = opened["pages"][0]["id"];
  const json page = core.call({{"op", "get_page"},
                               {"documentId", id},
                               {"pageId", page_id}});
  const std::string layer = page["layers"][0]["id"];
  json body_page = opened["pages"][0];
  body_page["background"] = "ruled";
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"},
                               {"documentId", id},
                               {"upsertPages", json::array({body_page})}}),
                    "book_source_immutable");

  const json stroke{{"id", "src-ink"},
                    {"type", "stroke"},
                    {"color", "#0000FF"},
                    {"width", 2.0},
                    {"opacity", 1.0},
                    {"highlighter", false},
                    {"points", json::array({json::array({10.0, 10.0, 1.0}),
                                            json::array({40.0, 40.0, 1.0})})}};
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"upsertElements",
              json::array({json{{"id", "src-ink"},
                                {"layerId", layer},
                                {"index", 0},
                                {"data", stroke}}})}});
  const json updated = core.call({{"op", "get_page"},
                                  {"documentId", id},
                                  {"pageId", page_id}});
  ASSERT_EQ(updated["layers"][0]["elements"].size(), 1u);
  EXPECT_EQ(updated["layers"][0]["elements"][0]["id"], "src-ink");
}


TEST(BookImport, RejectsProgressPathInsideWorkspaceInternals) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "book.pdf";
  write_vector_pdf(pdf);
  const fs::path sqlite_path = temp.path / "workspace.sqlite";
  ASSERT_TRUE(fs::exists(sqlite_path));
  const fs::path sqlite_copy = temp.path / "sqlite-before.copy";
  fs::copy_file(sqlite_path, sqlite_copy);
  EXPECT_CORE_ERROR(
      core.call({{"op", "import_book"},
                 {"sourcePath", pdf.string()},
                 {"progressPath", sqlite_path.string()}}),
      "bad_request");
  expect_files_equal_byte_for_byte(sqlite_path, sqlite_copy);
  const fs::path blob_target = temp.path / "blobs" / "aa" / "aa";
  EXPECT_CORE_ERROR(
      core.call({{"op", "import_book"},
                 {"sourcePath", pdf.string()},
                 {"progressPath", blob_target.string()}}),
      "bad_request");
  EXPECT_FALSE(fs::exists(blob_target));
  const fs::path link_path = temp.path / "progress-link";
  fs::create_symlink(sqlite_path, link_path);
  EXPECT_CORE_ERROR(
      core.call({{"op", "import_book"},
                 {"sourcePath", pdf.string()},
                 {"progressPath", link_path.string()}}),
      "bad_request");
  expect_files_equal_byte_for_byte(sqlite_path, sqlite_copy);
}
#endif
