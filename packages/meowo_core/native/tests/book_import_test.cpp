#include "helpers.h"

#include <sys/stat.h>

#include <fstream>
#include <sstream>

namespace fs = std::filesystem;
using namespace meowo_test;

#ifdef MEOWO_HAS_MUPDF

TEST(BookImport, ProbesImportsAndRendersVectorPdf) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "vector.pdf";
  write_vector_pdf(pdf);

  const json probe = core.call({{"op", "probe_book"}, {"sourcePath", pdf.string()}});
  EXPECT_EQ(probe["pageCount"], 2);
  EXPECT_EQ(probe["encrypted"], false);
  EXPECT_NE(probe["format"].get<std::string>().find("PDF"), std::string::npos);

  const fs::path progress = temp.path / "import-progress.json";
  const json imported = core.call({{"op", "import_book"},
                                   {"sourcePath", pdf.string()},
                                   {"progressPath", progress.string()}});
  const std::string id = imported["id"];
  EXPECT_EQ(imported["pages"], 2);
  EXPECT_EQ(imported["engine"], "mupdf");
  ASSERT_TRUE(fs::exists(progress));
  {
    std::ifstream in(progress);
    std::stringstream buffer;
    buffer << in.rdbuf();
    const json value = json::parse(buffer.str());
    EXPECT_EQ(value["phase"], "done");
    EXPECT_EQ(value["total"], 2);
  }

  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const json& doc = opened["document"];
  EXPECT_EQ(doc["kind"], "book");
  EXPECT_EQ(doc["title"], "vector");
  EXPECT_EQ(doc["book"]["format"], "pdf");
  EXPECT_EQ(doc["book"]["mime"], "application/pdf");
  EXPECT_EQ(doc["book"]["vector"], "svg");
  EXPECT_EQ(doc["book"]["renderMode"], "native_lazy");
  EXPECT_EQ(doc["book"]["encrypted"], false);
  EXPECT_EQ(doc["book"]["pageCount"], 2);
  ASSERT_EQ(opened["pages"].size(), 2u);
  EXPECT_EQ(opened["pages"][0]["sourceIndex"], 0);
  EXPECT_EQ(opened["pages"][1]["sourceIndex"], 1);
  EXPECT_TRUE(opened["pages"][0]["sourceAssetId"].is_null());
  EXPECT_NEAR(opened["pages"][0]["width"].get<double>(), 300.0, 0.01);
  EXPECT_NEAR(opened["pages"][0]["height"].get<double>(), 400.0, 0.01);

  const json page = core.call({{"op", "get_page"}, {"documentId", id},
                               {"pageId", opened["pages"][0]["id"]}});
  EXPECT_EQ(page["body"], nullptr);
  ASSERT_EQ(page["layers"].size(), 1u);
  EXPECT_TRUE(page["layers"][0]["elements"].empty());

  const json rendered = core.call({{"op", "render_book_pages_svg"},
                                   {"documentId", id},
                                   {"pageIndexes", {0, 1}}});
  ASSERT_TRUE(rendered["failures"].empty());
  ASSERT_EQ(rendered["pages"].size(), 2u);
  for (const auto& entry : rendered["pages"]) {
    const std::string svg = entry["svg"];
    EXPECT_EQ(svg.rfind("<svg", 0), 0u);
    EXPECT_NE(svg.find("<path"), std::string::npos);
    EXPECT_EQ(svg.find("xlink:href=\"#font_"), std::string::npos);
    EXPECT_GT(svg.size(), 1000u);
    EXPECT_NEAR(entry["width"].get<double>(), 300.0, 0.01);
    EXPECT_NEAR(entry["height"].get<double>(), 400.0, 0.01);
  }

  EXPECT_EQ(core.call({{"op", "search"}, {"query", "Hello Vector"}})["items"].size(), 1u);
  EXPECT_EQ(core.call({{"op", "search"}, {"query", "Page Two"}})["items"].size(), 1u);

  const json assets = core.call({{"op", "list_assets"}, {"documentId", id}});
  EXPECT_TRUE(assets["assets"].empty());
  const json source_info = core.call({{"op", "asset_info"}, {"documentId", id},
                                      {"assetId", doc["book"]["assetId"]}});
  EXPECT_EQ(source_info["kind"], "book_source");
  EXPECT_CORE_ERROR(core.call({{"op", "delete_asset"}, {"documentId", id},
                               {"assetId", doc["book"]["assetId"]}}),
                    "asset_protected");
}

TEST(BookImport, StreamsLargePdfSourceByteForByteAndKeepsVector) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "large-ish.pdf";
  const size_t padding = 5 * 1024 * 1024;
  write_vector_pdf(pdf, padding);
  const json imported = core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const std::string id = imported["id"];
  const fs::path document_db = temp.path / "documents" / (id + ".meowo");
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const std::string source_asset = opened["document"]["book"]["assetId"];
  expect_asset_matches_file(document_db, source_asset, pdf);
  EXPECT_EQ(core.call({{"op", "render_book_pages_svg"}, {"documentId", id},
                       {"pageIndexes", {0, 1}}})["pages"].size(), 2u);
}

TEST(BookImport, OversizedSourceRejectsVectorAndExportsRasterFallback) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "oversized.pdf";
  write_vector_pdf(pdf);
  const json imported = core.call({{"op", "import_book"},
                                   {"sourcePath", pdf.string()},
                                   {"preRenderSnapshots", true}});
  const std::string id = imported["id"];
  const fs::path document_db = temp.path / "documents" / (id + ".meowo");
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const std::string source_asset = opened["document"]["book"]["assetId"];
  set_asset_size_metadata(document_db, source_asset, 200ll * 1024ll * 1024ll);

  EXPECT_CORE_ERROR(core.call({{"op", "render_book_pages_svg"}, {"documentId", id},
                               {"pageIndexes", {0}}}),
                    "vector_unavailable");
  const fs::path target = temp.path / "oversized-out.pdf";
  const json exported = core.call({{"op", "export_pdf"}, {"documentId", id},
                                   {"targetPath", target.string()}});
  ASSERT_TRUE(fs::exists(target));
  EXPECT_EQ(exported["vectorPages"], json::array());
  EXPECT_EQ(exported["exportedPages"].size(), 2u);
  ASSERT_EQ(exported["fallbackPages"].size(), 2u);
  for (const auto& fallback : exported["fallbackPages"]) {
    EXPECT_EQ(fallback["reason"], "large_source_raster");
  }
  const RgbImage rendered = render_pdf_page(target, 0);
  EXPECT_EQ(rendered.width, 300);
  EXPECT_EQ(rendered.height, 400);
}

TEST(BookImport, ImportsEpubAsFixedRasterPagesAndPreservesSource) {
  TempDir temp;
  Core core(temp.path);
  const fs::path epub = fixture_path("sample.epub");
  ASSERT_TRUE(fs::exists(epub));
  const json probe = core.call({{"op", "probe_book"}, {"sourcePath", epub.string()}});
  EXPECT_GT(probe["pageCount"].get<int>(), 0);

  const json imported = core.call({{"op", "import_book"}, {"sourcePath", epub.string()}});
  const std::string id = imported["id"];
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const json& book = opened["document"]["book"];
  EXPECT_EQ(opened["document"]["kind"], "book");
  EXPECT_EQ(book["format"], "epub");
  EXPECT_EQ(book["mime"], "application/epub+zip");
  EXPECT_EQ(book["vector"], "raster");
  EXPECT_EQ(book["vectorFallbackReason"], "epub_fixed_page");
  EXPECT_GT(opened["pages"].size(), 0u);
  expect_asset_matches_file(temp.path / "documents" / (id + ".meowo"),
                            book["assetId"], epub);

  EXPECT_CORE_ERROR(core.call({{"op", "render_book_pages_svg"}, {"documentId", id},
                               {"pageIndexes", {0}}}),
                    "vector_unavailable");
  const fs::path target = temp.path / "epub-export.pdf";
  const json exported = core.call({{"op", "export_pdf"}, {"documentId", id},
                                   {"targetPath", target.string()}});
  EXPECT_TRUE(fs::exists(target));
  EXPECT_TRUE(exported["vectorPages"].empty());
  ASSERT_FALSE(exported["fallbackPages"].empty());
  for (const auto& fallback : exported["fallbackPages"]) {
    EXPECT_EQ(fallback["reason"], "epub_fixed_page");
  }
}

TEST(BookImport, ImportsMarkdownIntoEditableBodyPage) {
  TempDir temp;
  Core core(temp.path);
  const fs::path md = temp.path / "lecture.md";
  write_binary_file(md, "# 课堂笔记\n\n量子力学与线性代数。\n");
  const json imported = core.call({{"op", "import_markdown"}, {"sourcePath", md.string()}});
  const std::string id = imported["id"];
  EXPECT_EQ(imported["pages"], 1);
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  EXPECT_EQ(opened["document"]["kind"], "paged");
  ASSERT_EQ(opened["pages"].size(), 1u);
  EXPECT_TRUE(opened["pages"][0]["hasBody"]);
  const json page = core.call({{"op", "get_page"}, {"documentId", id},
                               {"pageId", opened["pages"][0]["id"]}});
  EXPECT_NE(page["body"]["markdown"].get<std::string>().find("量子力学"), std::string::npos);
  EXPECT_EQ(core.call({{"op", "search"}, {"query", "线性代数"}})["items"].size(), 1u);
}

TEST(BookImport, EncryptedPdfRequiresPasswordAndFallsBackToRaster) {
  TempDir temp;
  Core core(temp.path);
  const fs::path plain = temp.path / "plain.pdf";
  const fs::path encrypted = temp.path / "encrypted.pdf";
  write_vector_pdf(plain);
  write_encrypted_pdf(plain, encrypted, "secret");

  EXPECT_CORE_ERROR(core.call({{"op", "probe_book"}, {"sourcePath", encrypted.string()}}),
                    "book_password_required");
  EXPECT_CORE_ERROR(core.call({{"op", "probe_book"}, {"sourcePath", encrypted.string()},
                               {"password", "wrong"}}),
                    "book_password_invalid");
  const json probe = core.call({{"op", "probe_book"}, {"sourcePath", encrypted.string()},
                                {"password", "secret"}});
  EXPECT_EQ(probe["pageCount"], 2);
  EXPECT_EQ(probe["encrypted"], true);

  EXPECT_CORE_ERROR(core.call({{"op", "import_book"}, {"sourcePath", encrypted.string()},
                               {"password", "wrong"}}),
                    "book_password_invalid");
  const json imported = core.call({{"op", "import_book"}, {"sourcePath", encrypted.string()},
                                   {"password", "secret"}});
  const std::string id = imported["id"];
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  EXPECT_EQ(opened["document"]["book"]["vector"], "raster");
  EXPECT_EQ(opened["document"]["book"]["vectorFallbackReason"], "encrypted_pdf");
  EXPECT_EQ(opened["document"]["book"]["encrypted"], true);
  EXPECT_CORE_ERROR(core.call({{"op", "render_book_pages_svg"}, {"documentId", id},
                               {"pageIndexes", {0}}}),
                    "vector_unavailable");
  const fs::path target = temp.path / "encrypted-out.pdf";
  const json exported = core.call({{"op", "export_pdf"}, {"documentId", id},
                                   {"targetPath", target.string()}});
  ASSERT_EQ(exported["fallbackPages"].size(), 2u);
  EXPECT_EQ(exported["fallbackPages"][0]["reason"], "encrypted_pdf");
  EXPECT_TRUE(fs::exists(target));
}

TEST(BookImport, KeepsSourcePagesImmutableWhileAllowingNotePages) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "book.pdf";
  write_vector_pdf(pdf);
  const json imported = core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const std::string id = imported["id"];
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const std::string p0 = opened["pages"][0]["id"];
  const std::string p1 = opened["pages"][1]["id"];

  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"deletePages", json::array({p0})}}),
                    "book_source_immutable");
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"pageOrder", json::array({p1, p0})}}),
                    "book_source_immutable");

  json modified = opened["pages"][0];
  modified["width"] = 500.0;
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertPages", json::array({modified})}}),
                    "book_source_immutable");
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertPages", json::array({json{
                                    {"id", "fake-source"}, {"index", 2}, {"width", 300.0},
                                    {"height", 400.0}, {"background", "blank"},
                                    {"isNotePage", false}, {"body", nullptr}}})}}),
                    "book_source_immutable");

  // Insert a note page between source pages.
  const json note_page{{"id", "note-page"}, {"index", 1}, {"width", 595.276},
                       {"height", 841.89}, {"background", "blank"},
                       {"isNotePage", true}, {"sourceIndex", nullptr},
                       {"sourceAssetId", nullptr}, {"body", nullptr}};
  const json note_layer{{"id", "note-layer"}, {"pageId", "note-page"}, {"index", 0},
                        {"name", "Notes"}, {"visible", true}, {"locked", false},
                        {"opacity", 1.0}};
  core.call({{"op", "save_document"}, {"documentId", id},
             {"upsertPages", json::array({note_page})},
             {"upsertLayers", json::array({note_layer})},
             {"pageOrder", json::array({p0, "note-page", p1})}});
  const json updated = core.call({{"op", "open_document"}, {"id", id}});
  ASSERT_EQ(updated["pages"].size(), 3u);
  EXPECT_TRUE(updated["pages"][1]["isNotePage"]);
  EXPECT_EQ(updated["pages"][2]["id"], p1);

  // Removing the note page leaves the source pages intact and ordered.
  core.call({{"op", "save_document"}, {"documentId", id},
             {"deletePages", json::array({"note-page"})},
             {"pageOrder", json::array({p0, p1})}});
  EXPECT_EQ(core.call({{"op", "open_document"}, {"id", id}})["pages"].size(), 2u);
}

TEST(BookImport, EncryptedMetadataUsesRasterFallback) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "enc.pdf";
  write_vector_pdf(pdf);
  const json imported = core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const std::string id = imported["id"];
  const fs::path db = temp.path / "documents" / (id + ".meowo");
  modify_book_json(db, [](json& book) {
    book["encrypted"] = true;
    book["vector"] = "raster";
    book["vectorFallbackReason"] = "encrypted_pdf";
  });
  const fs::path target = temp.path / "enc-out.pdf";
  const json exported = core.call({{"op", "export_pdf"}, {"documentId", id},
                                   {"targetPath", target.string()}});
  ASSERT_EQ(exported["fallbackPages"].size(), 2u);
  EXPECT_EQ(exported["fallbackPages"][0]["reason"], "encrypted_pdf");
  EXPECT_TRUE(fs::exists(target));
}

TEST(BookImport, RejectsDirectoriesFifosInvalidMarkdownAndWrongTypes) {
  TempDir temp;
  Core core(temp.path);
  const fs::path dir = temp.path / "dir.md";
  fs::create_directories(dir);
  EXPECT_CORE_ERROR(core.call({{"op", "import_markdown"}, {"sourcePath", dir.string()}}),
                    "file_unreadable");
  EXPECT_CORE_ERROR(core.call({{"op", "probe_book"}, {"sourcePath", dir.string()}}),
                    "file_unreadable");
  EXPECT_CORE_ERROR(core.call({{"op", "import_book"}, {"sourcePath", dir.string()}}),
                    "file_unreadable");

  const fs::path fifo = temp.path / "pipe.md";
  ASSERT_EQ(::mkfifo(fifo.string().c_str(), 0644), 0);
  EXPECT_CORE_ERROR(core.call({{"op", "import_markdown"}, {"sourcePath", fifo.string()}}),
                    "file_unreadable");
  EXPECT_CORE_ERROR(core.call({{"op", "probe_book"}, {"sourcePath", fifo.string()}}),
                    "file_unreadable");

  const fs::path invalid_utf8 = temp.path / "bad.md";
  write_binary_file(invalid_utf8, "hello \xFF world");
  EXPECT_CORE_ERROR(core.call({{"op", "import_markdown"},
                               {"sourcePath", invalid_utf8.string()}}),
                    "file_unreadable");
  std::string nul_path = invalid_utf8.string();
  nul_path.push_back('\0');
  nul_path += ".x";
  EXPECT_CORE_ERROR(core.call({{"op", "import_markdown"}, {"sourcePath", nul_path}}),
                    "bad_request");

  const fs::path empty = temp.path / "empty.md";
  write_binary_file(empty, "");
  const json empty_doc =
      core.call({{"op", "import_markdown"}, {"sourcePath", empty.string()}});
  EXPECT_EQ(empty_doc["pages"], 1);
  EXPECT_CORE_ERROR(core.call({{"op", "import_markdown"}, {"sourcePath", empty.string()},
                               {"title", 123}}),
                    "bad_request");

  const fs::path pdf = temp.path / "book.pdf";
  write_vector_pdf(pdf);
  EXPECT_CORE_ERROR(core.call({{"op", "probe_book"}, {"sourcePath", pdf.string()},
                               {"password", 123}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "probe_book"}, {"sourcePath", pdf.string()},
                               {"password", nullptr}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "import_book"}, {"sourcePath", pdf.string()},
                               {"progressPath", 123}}),
                    "bad_request");
}

TEST(BookImport, DetectsPdfEpubByContentAndRejectsBadPageIndexes) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "actual_pdf.epub";
  write_vector_pdf(pdf);
  const json pdf_probe = core.call({{"op", "probe_book"}, {"sourcePath", pdf.string()}});
  EXPECT_EQ(pdf_probe["pageCount"], 2);
  const json pdf_imported =
      core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const json pdf_doc =
      core.call({{"op", "open_document"}, {"id", pdf_imported["id"]}})["document"];
  EXPECT_EQ(pdf_doc["book"]["format"], "pdf");
  EXPECT_EQ(pdf_doc["book"]["mime"], "application/pdf");
  EXPECT_EQ(pdf_doc["book"]["vector"], "svg");

  const fs::path epub = temp.path / "actual_epub.pdf";
  fs::copy_file(fixture_path("sample.epub"), epub);
  const json epub_probe = core.call({{"op", "probe_book"}, {"sourcePath", epub.string()}});
  EXPECT_GT(epub_probe["pageCount"].get<int>(), 0);
  const json epub_imported =
      core.call({{"op", "import_book"}, {"sourcePath", epub.string()}});
  const json epub_doc =
      core.call({{"op", "open_document"}, {"id", epub_imported["id"]}})["document"];
  EXPECT_EQ(epub_doc["book"]["format"], "epub");
  EXPECT_EQ(epub_doc["book"]["mime"], "application/epub+zip");
  EXPECT_EQ(epub_doc["book"]["vector"], "raster");

  const std::string id = pdf_imported["id"];
  EXPECT_CORE_ERROR(core.call({{"op", "render_book_pages_svg"}, {"documentId", id},
                               {"pageIndexes", json::array({0, 0})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "render_book_pages_svg"}, {"documentId", id},
                               {"pageIndexes", json::array({1099511627776LL})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "render_book_pages_svg"}, {"documentId", id},
                               {"pageIndexes", json::array({0.5})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "render_book_pages_svg"}, {"documentId", id},
                               {"pageIndexes", nullptr}}),
                    "bad_request");
}

TEST(BookImport, RejectsSourcePageBodyChangesButAllowsSourceAnnotations) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "book.pdf";
  write_vector_pdf(pdf);
  const json imported = core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const std::string id = imported["id"];
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const std::string page_id = opened["pages"][0]["id"];
  const json page = core.call({{"op", "get_page"}, {"documentId", id},
                               {"pageId", page_id}});
  const std::string layer = page["layers"][0]["id"];
  json body_page = opened["pages"][0];
  body_page["body"] = json{{"type", "text"}, {"markdown", "not allowed"}};
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertPages", json::array({body_page})}}),
                    "book_source_immutable");
  json text_page = opened["pages"][0];
  text_page["textContent"] = "changed";
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertPages", json::array({text_page})}}),
                    "book_source_immutable");

  const json stroke{{"id", "src-ink"}, {"type", "stroke"}, {"color", "#0000FF"},
                    {"width", 2.0}, {"opacity", 1.0}, {"highlighter", false},
                    {"points", json::array({json::array({10.0, 10.0, 1.0}),
                                            json::array({40.0, 40.0, 1.0})})}};
  core.call({{"op", "save_document"}, {"documentId", id},
             {"upsertElements", json::array({json{{"id", "src-ink"}, {"layerId", layer},
                                                   {"index", 0}, {"data", stroke}}})}});
  const json updated = core.call({{"op", "get_page"}, {"documentId", id},
                                  {"pageId", page_id}});
  ASSERT_EQ(updated["layers"][0]["elements"].size(), 1u);
  EXPECT_EQ(updated["layers"][0]["elements"][0]["id"], "src-ink");
}

#endif
