#include "helpers.h"

#include <fstream>
#include <iterator>

namespace fs = std::filesystem;
using namespace meowo_test;

#ifdef MEOWO_HAS_MUPDF

namespace {

std::string create_paged(Core& core, const std::string& title) {
  return core.call({{"op", "create_document"}, {"title", title}, {"kind", "paged"}})
      ["document"]["id"];
}

void write_overlay(const fs::path& dir, int page_index, const std::string& bytes) {
  fs::create_directories(dir);
  write_binary_file(dir / ("overlay-" + std::to_string(page_index) + ".png"), bytes);
}

json setup_page_with_layer(Core& core, const std::string& id, int index = 0) {
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const std::string page_id = opened["pages"][static_cast<size_t>(index)]["id"];
  const json page = core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
  return json{{"pageId", page_id}, {"layerId", page["layers"][0]["id"]}, {"page", page}};
}

void add_stroke(Core& core, const std::string& doc_id, const std::string& layer_id,
                const std::string& element_id, double x1, double y1, double x2, double y2,
                const std::string& color = "#0000FF", double width = 8.0,
                bool highlighter = false, int index = 0) {
  core.call({{"op", "save_document"},
             {"documentId", doc_id},
             {"upsertElements", json::array({json{
                  {"id", element_id}, {"layerId", layer_id}, {"index", index},
                  {"data", {{"id", element_id}, {"type", "stroke"},
                            {"color", color}, {"width", width},
                            {"opacity", 1.0}, {"highlighter", highlighter},
                            {"points", json::array({json::array({x1, y1, 1.0}),
                                                    json::array({x2, y2, 1.0})})}}}}})}});
}

}  // namespace

TEST(BookExport, PreservesVectorGeometryAndDropsTextLayer) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "geometry.pdf";
  write_geometry_pdf(pdf);
  const json imported = core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const std::string id = imported["id"];
  const fs::path target = temp.path / "geometry-out.pdf";
  const json result = core.call({{"op", "export_pdf"}, {"documentId", id},
                                 {"targetPath", target.string()},
                                 {"pageIndexes", json::array({0})}});
  EXPECT_EQ(result["exportedPages"], json::array({1}));
  EXPECT_EQ(result["vectorPages"], json::array({1}));
  EXPECT_TRUE(result["fallbackPages"].empty());
  ASSERT_TRUE(fs::exists(target));
  EXPECT_GT(result["outputBytes"].get<int64_t>(), 0);

  const RgbImage rendered = render_pdf_page(target, 0);
  EXPECT_EQ(rendered.width, 240);
  EXPECT_EQ(rendered.height, 360);
  EXPECT_TRUE(pdf_page_text(target, 0).empty());
  const std::string content = pdf_page_content(target, 0);
  EXPECT_EQ(content.find("GEOMETRY_SECRET"), std::string::npos);
  EXPECT_EQ(content.find(" Tj"), std::string::npos);
  EXPECT_NE(content.find(" m\n"), std::string::npos);
}

TEST(BookExport, WritesInkAndHighlighterAsVectorPaths) {
  TempDir temp;
  Core core(temp.path);
  const std::string id = create_paged(core, "Vector");
  const json setup = setup_page_with_layer(core, id);
  const std::string layer = setup["layerId"];
  add_stroke(core, id, layer, "stroke-blue", 40, 100, 300, 100, "#0000FF", 10.0, false, 0);
  add_stroke(core, id, layer, "stroke-hl", 40, 220, 300, 220, "#FFFF00", 14.0, true, 1);
  const fs::path target = temp.path / "vector-out.pdf";
  const json result = core.call({{"op", "export_pdf"}, {"documentId", id},
                                 {"targetPath", target.string()}});
  EXPECT_EQ(result["exportedPages"], json::array({1}));
  EXPECT_TRUE(result["fallbackPages"].empty());
  const std::string content = pdf_page_content(target, 0);
  EXPECT_NE(content.find("RG"), std::string::npos);
  EXPECT_NE(content.find(" gs"), std::string::npos);
  const RgbImage rendered = render_pdf_page(target, 0);
  const unsigned char* blue = rendered.pixel(150, 100);
  EXPECT_GT(blue[2], 120);
  const unsigned char* highlight = rendered.pixel(150, 220);
  // Multiply yellow at 32% alpha on the white page leaves blue around 170.
  EXPECT_GT(highlight[0], 200);
  EXPECT_GT(highlight[1], 200);
  EXPECT_LT(highlight[2], 230);
  EXPECT_GT(highlight[2], 120);
}

TEST(BookExport, KeepsOverlayAndInkUprightOnRotatedCroppedPage) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "rotated.pdf";
  write_blank_rotated_pdf(pdf);
  const json imported = core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const std::string id = imported["id"];
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  ASSERT_EQ(opened["pages"].size(), 1u);
  EXPECT_NEAR(opened["pages"][0]["width"].get<double>(), 240.0, 0.5);
  EXPECT_NEAR(opened["pages"][0]["height"].get<double>(), 360.0, 0.5);

  const json setup = setup_page_with_layer(core, id);
  add_stroke(core, id, setup["layerId"], "rotated-ink", 40, 180, 200, 180, "#0000FF", 8.0);

  const fs::path overlay_dir = temp.path / "overlays";
  write_overlay(overlay_dir, 0, png_top_magenta_bottom_green());
  const fs::path target = temp.path / "rotated-out.pdf";
  const json result = core.call({{"op", "export_pdf"}, {"documentId", id},
                                 {"targetPath", target.string()},
                                 {"pageIndexes", json::array({0})},
                                 {"overlayDir", overlay_dir.string()}});
  EXPECT_EQ(result["vectorPages"], json::array({1}));
  EXPECT_TRUE(result["fallbackPages"].empty());
  const RgbImage rendered = render_pdf_page(target, 0);
  ASSERT_EQ(rendered.width, 240);
  ASSERT_EQ(rendered.height, 360);
  const auto check = [&](int x, int y, int rmin, int rmax, int gmin, int gmax,
                         int bmin, int bmax) {
    const unsigned char* p = rendered.pixel(x, y);
    EXPECT_GE(p[0], rmin); EXPECT_LE(p[0], rmax);
    EXPECT_GE(p[1], gmin); EXPECT_LE(p[1], gmax);
    EXPECT_GE(p[2], bmin); EXPECT_LE(p[2], bmax);
  };
  // Overlay top magenta / bottom green; ink blue; middle of overlay is transparent.
  check(120, 5, 180, 255, 0, 80, 180, 255);
  check(120, 355, 0, 80, 150, 255, 0, 80);
  check(60, 180, 0, 80, 0, 80, 150, 255);
  check(220, 180, 240, 255, 240, 255, 240, 255);
}

TEST(BookExport, PaintsOverlayBackgroundBelowVectorInkOnNormalPages) {
  TempDir temp;
  Core core(temp.path);
  const std::string id = create_paged(core, "Overlay");
  const json setup = setup_page_with_layer(core, id);
  const double height = setup["page"]["height"].get<double>();
  add_stroke(core, id, setup["layerId"], "ink", 100, 200, 400, 200, "#0000FF", 10.0);
  const fs::path overlay_dir = temp.path / "overlays";
  write_overlay(overlay_dir, 0, png_top_red_bottom_blue());
  const fs::path target = temp.path / "overlay-out.pdf";
  const json result = core.call({{"op", "export_pdf"}, {"documentId", id},
                                 {"targetPath", target.string()},
                                 {"overlayDir", overlay_dir.string()}});
  EXPECT_EQ(result["exportedPages"], json::array({1}));
  EXPECT_TRUE(result["fallbackPages"].empty());
  const RgbImage rendered = render_pdf_page(target, 0);
  ASSERT_GT(rendered.height, 400);
  const unsigned char* top = rendered.pixel(rendered.width / 2, 8);
  EXPECT_GT(top[0], 180);
  EXPECT_LT(top[1], 80);
  EXPECT_LT(top[2], 80);
  const unsigned char* ink = rendered.pixel(150, 200);
  EXPECT_LT(ink[0], 80);
  EXPECT_LT(ink[1], 80);
  EXPECT_GT(ink[2], 150);
  const unsigned char* bottom = rendered.pixel(rendered.width / 2, rendered.height - 8);
  EXPECT_LT(bottom[0], 80);
  EXPECT_LT(bottom[1], 80);
  EXPECT_GT(bottom[2], 180);
  (void)height;
}

TEST(BookExport, RasterFallbackBitmapKeepsOrientation) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "red-blue.pdf";
  write_red_blue_pdf(pdf);
  const json imported = core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const std::string id = imported["id"];
  const fs::path db = temp.path / "documents" / (id + ".meowo");
  modify_book_json(db, [](json& book) {
    book["vector"] = "raster";
    book["vectorFallbackReason"] = "large_source_raster";
  });
  const fs::path target = temp.path / "fallback.pdf";
  const json result = core.call({{"op", "export_pdf"}, {"documentId", id},
                                 {"targetPath", target.string()}});
  EXPECT_TRUE(result["vectorPages"].empty());
  ASSERT_EQ(result["fallbackPages"].size(), 1u);
  EXPECT_EQ(result["fallbackPages"][0]["reason"], "large_source_raster");
  const RgbImage rendered = render_pdf_page(target, 0);
  ASSERT_EQ(rendered.width, 300);
  ASSERT_EQ(rendered.height, 400);
  const unsigned char* top = rendered.pixel(150, 8);
  EXPECT_GT(top[0], 180); EXPECT_LT(top[1], 80); EXPECT_LT(top[2], 80);
  const unsigned char* bottom = rendered.pixel(150, 392);
  EXPECT_LT(bottom[0], 80); EXPECT_LT(bottom[1], 80); EXPECT_GT(bottom[2], 180);
}

TEST(BookExport, ExportsNotePagesWithUprightInkAndActualPageNumbers) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "book.pdf";
  write_vector_pdf(pdf);
  const json imported = core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const std::string id = imported["id"];
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const json note_page{{"id", "note-page"}, {"index", 2}, {"width", 300.0},
                       {"height", 400.0}, {"background", "blank"},
                       {"isNotePage", true}, {"sourceIndex", nullptr},
                       {"sourceAssetId", nullptr}, {"body", nullptr}};
  const json note_layer{{"id", "note-layer"}, {"pageId", "note-page"}, {"index", 0},
                        {"name", ""}, {"visible", true}, {"locked", false},
                        {"opacity", 1.0}};
  core.call({{"op", "save_document"}, {"documentId", id},
             {"upsertPages", json::array({note_page})},
             {"upsertLayers", json::array({note_layer})}});
  add_stroke(core, id, "note-layer", "note-ink", 20, 20, 200, 20, "#00AA00", 8.0);
  const fs::path target = temp.path / "with-note.pdf";
  const json result = core.call({{"op", "export_pdf"}, {"documentId", id},
                                 {"targetPath", target.string()},
                                 {"pageIndexes", json::array({1, 2})}});
  EXPECT_EQ(result["exportedPages"], json::array({2, 3}));
  EXPECT_EQ(result["vectorPages"], json::array({2}));
  EXPECT_TRUE(result["fallbackPages"].empty());
  const RgbImage note = render_pdf_page(target, 1);
  ASSERT_EQ(note.width, 300);
  ASSERT_EQ(note.height, 400);
  const unsigned char* p = note.pixel(100, 20);
  EXPECT_LT(p[0], 80);
  EXPECT_GT(p[1], 100);
  EXPECT_LT(p[2], 80);
}

TEST(BookExport, InfiniteCanvasExportOffsetsStrokesByRegion) {
  TempDir temp;
  Core core(temp.path);
  const json created = core.call({{"op", "create_document"}, {"title", "Canvas"},
                                  {"kind", "infinite"}});
  const std::string id = created["document"]["id"];
  const json setup = setup_page_with_layer(core, id);
  add_stroke(core, id, setup["layerId"], "world-ink", 150, 220, 350, 220, "#0000FF", 8.0);
  const fs::path target = temp.path / "infinite.pdf";
  const json result = core.call({{"op", "export_pdf"}, {"documentId", id},
                                 {"targetPath", target.string()},
                                 {"region", {{"x", 100.0}, {"y", 150.0},
                                            {"width", 300.0}, {"height", 200.0}}}});
  EXPECT_EQ(result["exportedPages"], json::array({1}));
  const RgbImage rendered = render_pdf_page(target, 0);
  ASSERT_EQ(rendered.width, 300);
  ASSERT_EQ(rendered.height, 200);
  const unsigned char* p = rendered.pixel(100, 70);
  EXPECT_LT(p[0], 80); EXPECT_LT(p[1], 80); EXPECT_GT(p[2], 150);
}

TEST(BookExport, WarnsMissingOverlayAndReportsMissingPages) {
  TempDir temp;
  Core core(temp.path);
  const std::string id = create_paged(core, "Text");
  const json setup = setup_page_with_layer(core, id);
  const std::string layer = setup["layerId"];
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"upsertElements", json::array({json{
                  {"id", "txt"}, {"layerId", layer}, {"index", 0},
                  {"data", {{"id", "txt"}, {"type", "text"}, {"x", 40.0}, {"y", 40.0},
                            {"w", 200.0}, {"h", 80.0}, {"markdown", "hello"}}}}})}});
  const fs::path target = temp.path / "missing-overlay.pdf";
  const json result = core.call({{"op", "export_pdf"}, {"documentId", id},
                                 {"targetPath", target.string()}});
  EXPECT_EQ(result["exportedPages"], json::array({1}));
  ASSERT_FALSE(result["warnings"].empty());
  EXPECT_NE(result["warnings"][0].get<std::string>().find("overlay"), std::string::npos);
  EXPECT_TRUE(fs::exists(target));
}

TEST(BookExport, RequiresOverwriteHonorsCancelAndWritesProgress) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "geom.pdf";
  write_geometry_pdf(pdf);
  const json imported = core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const std::string id = imported["id"];
  const fs::path target = temp.path / "out.pdf";
  write_binary_file(target, "old");

  EXPECT_CORE_ERROR(core.call({{"op", "export_pdf"}, {"documentId", id},
                               {"targetPath", target.string()},
                               {"pageIndexes", json::array({0})}}),
                    "target_exists");
  const json overwritten = core.call({{"op", "export_pdf"}, {"documentId", id},
                                      {"targetPath", target.string()},
                                      {"pageIndexes", json::array({0})},
                                      {"overwrite", true}});
  EXPECT_EQ(overwritten["exportedPages"], json::array({1}));
  EXPECT_GT(fs::file_size(target), 100u);

  const fs::path cancelled_target = temp.path / "cancelled.pdf";
  const fs::path cancel = temp.path / "cancel.flag";
  write_binary_file(cancel, "1");
  const json cancelled = core.call({{"op", "export_pdf"}, {"documentId", id},
                                    {"targetPath", cancelled_target.string()},
                                    {"pageIndexes", json::array({0})},
                                    {"cancelPath", cancel.string()}});
  EXPECT_EQ(cancelled["cancelled"], true);
  EXPECT_FALSE(fs::exists(cancelled_target));
  fs::remove(cancel);

  const fs::path progress = temp.path / "progress.json";
  const json done = core.call({{"op", "export_pdf"}, {"documentId", id},
                               {"targetPath", target.string()},
                               {"pageIndexes", json::array({0})},
                               {"progressPath", progress.string()},
                               {"overwrite", true}});
  EXPECT_EQ(done["cancelled"], false);
  ASSERT_TRUE(fs::exists(progress));
  {
    std::ifstream in(progress);
    const std::string text((std::istreambuf_iterator<char>(in)),
                           std::istreambuf_iterator<char>());
    const json status = json::parse(text);
    EXPECT_EQ(status["phase"], "done");
    EXPECT_EQ(status["completed"], 1);
    EXPECT_EQ(status["total"], 1);
  }
}

TEST(BookExport, RejectsInvalidRangeAndUnknownDocument) {
  TempDir temp;
  Core core(temp.path);
  const std::string id = create_paged(core, "Doc");
  const fs::path target = temp.path / "bad.pdf";
  EXPECT_CORE_ERROR(core.call({{"op", "export_pdf"}, {"documentId", id},
                               {"targetPath", target.string()},
                               {"pageIndexes", json::array({5})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "export_pdf"}, {"documentId", id},
                               {"targetPath", target.string()},
                               {"pageIndexes", json::array()}}),
                    "no_pages");
  EXPECT_CORE_ERROR(core.call({{"op", "export_pdf"}, {"documentId", "missing"},
                               {"targetPath", target.string()}}),
                    "document_not_found");
}


TEST(BookExport, RejectsSpecialTargetsPreservesTargetOnCancelAndValidatesOptions) {
  TempDir temp;
  Core core(temp.path);
  const std::string id = create_paged(core, "Targets");

  const fs::path empty_dir = temp.path / "pdf_target_dir";
  fs::create_directories(empty_dir);
  EXPECT_CORE_ERROR(core.call({{"op", "export_pdf"}, {"documentId", id},
                               {"targetPath", empty_dir.string()}, {"overwrite", true}}),
                    "target_exists");
  EXPECT_TRUE(fs::is_directory(empty_dir));

  const fs::path victim = temp.path / "victim.txt";
  write_binary_file(victim, "VICTIM");
  const fs::path link = temp.path / "link_target.pdf";
  fs::create_symlink(victim, link);
  EXPECT_CORE_ERROR(core.call({{"op", "export_pdf"}, {"documentId", id},
                               {"targetPath", link.string()}, {"overwrite", true}}),
                    "target_exists");
  EXPECT_TRUE(fs::is_symlink(link));
  EXPECT_EQ(fs::file_size(victim), 6u);

  const fs::path target = temp.path / "existing.pdf";
  write_binary_file(target, "OLD-IMPORTANT-PDF");
  const fs::path cancel = temp.path / "cancel.flag";
  write_binary_file(cancel, "1");
  const json cancelled = core.call({{"op", "export_pdf"}, {"documentId", id},
                                    {"targetPath", target.string()},
                                    {"pageIndexes", json::array({0})},
                                    {"overwrite", true},
                                    {"cancelPath", cancel.string()}});
  EXPECT_EQ(cancelled["cancelled"], true);
  {
    std::ifstream in(target, std::ios::binary);
    const std::string data((std::istreambuf_iterator<char>(in)),
                           std::istreambuf_iterator<char>());
    EXPECT_EQ(data, "OLD-IMPORTANT-PDF");
  }
  for (const auto& entry : fs::directory_iterator(temp.path)) {
    EXPECT_EQ(entry.path().filename().string().find(".tmp-"), std::string::npos);
  }
  fs::remove(cancel);
  EXPECT_CORE_ERROR(core.call({{"op", "export_pdf"}, {"documentId", id},
                               {"targetPath", target.string()},
                               {"pageIndexes", json::array({0})}}),
                    "target_exists");
  const json replaced = core.call({{"op", "export_pdf"}, {"documentId", id},
                                   {"targetPath", target.string()},
                                   {"pageIndexes", json::array({0})},
                                   {"overwrite", true}});
  EXPECT_EQ(replaced["cancelled"], false);
  EXPECT_GT(fs::file_size(target), 20u);

  const fs::path parent_file = temp.path / "parent_file";
  write_binary_file(parent_file, "x");
  EXPECT_CORE_ERROR(core.call({{"op", "export_pdf"}, {"documentId", id},
                               {"targetPath", (parent_file / "out.pdf").string()}}),
                    "target_directory_missing");
  const fs::path invalid_target = temp.path / "invalid-options.pdf";
  EXPECT_CORE_ERROR(core.call({{"op", "export_pdf"}, {"documentId", id},
                               {"targetPath", invalid_target.string()},
                               {"region", "full"}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "export_pdf"}, {"documentId", id},
                               {"targetPath", invalid_target.string()},
                               {"overwrite", "true"}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "export_pdf"}, {"documentId", id},
                               {"targetPath", invalid_target.string()},
                               {"pageIndexes", json::array({0, 0})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "export_pdf"}, {"documentId", id},
                               {"targetPath", invalid_target.string()},
                               {"pageIndexes", json::array({1099511627776LL})}}),
                    "bad_request");

  const std::string text_id = create_paged(core, "OverlayText");
  const json setup = setup_page_with_layer(core, text_id);
  core.call({{"op", "save_document"}, {"documentId", text_id},
             {"upsertElements", json::array({json{
                  {"id", "txt"}, {"layerId", setup["layerId"]}, {"index", 0},
                  {"data", {{"id", "txt"}, {"type", "text"}, {"x", 40.0}, {"y", 40.0},
                            {"w", 200.0}, {"h", 80.0}, {"markdown", "hello"}}}}})}});
  const fs::path overlay_dir = temp.path / "overlays";
  fs::create_directories(overlay_dir / "overlay-0.png");
  const fs::path overlay_out = temp.path / "overlay-out.pdf";
  const json overlay_result =
      core.call({{"op", "export_pdf"}, {"documentId", text_id},
                 {"targetPath", overlay_out.string()},
                 {"overlayDir", overlay_dir.string()}});
  EXPECT_EQ(overlay_result["cancelled"], false);
  ASSERT_FALSE(overlay_result["warnings"].empty());
  EXPECT_NE(overlay_result["warnings"][0].get<std::string>().find("overlay"),
            std::string::npos);
  EXPECT_TRUE(fs::exists(overlay_out));
}

TEST(BookExport, PreservesSearchableTextLayerAndExpandsMargins) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "searchable.pdf";
  write_geometry_pdf(pdf);
  const json imported = core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const std::string id = imported["id"];
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const std::string page_id = opened["pages"][0]["id"];
  const json page = core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
  const std::string layer_id = page["layers"][0]["id"];

  // Book source pages allow origin-invariant margin expansion + ink inside the margin!
  core.call({{"op", "save_document"}, {"documentId", id},
             {"upsertPages", json::array({json{
                  {"id", page_id}, {"index", 0},
                  {"width", page["width"]}, {"height", page["height"]},
                  {"background", page["background"]}, {"isNotePage", false},
                  {"sourceIndex", page["sourceIndex"]},
                  {"sourceAssetId", page["sourceAssetId"]},
                  {"margins", {{"top", 0.0}, {"right", 180.0}, {"bottom", 120.0}, {"left", 0.0}}}}})},
             {"upsertElements", json::array({json{
                  {"id", "margin-ink"}, {"layerId", layer_id}, {"index", 0},
                  {"data", {{"id", "margin-ink"}, {"type", "stroke"}, {"color", "#0000FF"},
                            {"width", 10.0}, {"highlighter", false}, {"opacity", 1.0},
                            {"points", json::array({json::array({300.0, 60.0, 1.0}),
                                                    json::array({380.0, 60.0, 1.0})})}}}}})}});

  const fs::path target = temp.path / "searchable-margins-out.pdf";
  const json result = core.call({{"op", "export_pdf"},
                                 {"documentId", id},
                                 {"targetPath", target.string()},
                                 {"preserveTextLayer", true},
                                 {"pageIndexes", json::array({0})}});
  EXPECT_EQ(result["exportedPages"], json::array({1}));
  EXPECT_EQ(result["vectorPages"], json::array({1}));
  EXPECT_TRUE(result["fallbackPages"].empty());
  ASSERT_TRUE(fs::exists(target));

  // Original searchable text must be preserved!
  const std::string extracted = pdf_page_text(target, 0);
  EXPECT_NE(extracted.find("GEOMETRY_SECRET"), std::string::npos);

  // Page dimensions must grow by right +180 and bottom +120, and blue ink must render in right margin!
  const RgbImage rendered = render_pdf_page(target, 0);
  EXPECT_EQ(rendered.width, 240 + 180);
  EXPECT_EQ(rendered.height, 360 + 120);
  const unsigned char* margin_px = rendered.pixel(340, 60);
  EXPECT_LT(margin_px[0], 80);
  EXPECT_LT(margin_px[1], 80);
  EXPECT_GT(margin_px[2], 150);
}

#endif
