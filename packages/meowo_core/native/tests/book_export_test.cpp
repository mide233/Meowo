#include "helpers.h"
#include "mupdf_reader.h"

#include <cstdio>
#include <cstring>
#include <fstream>
#include <iterator>
#include <string>
#include <vector>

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
  const json page =
      core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
  return json{{"pageId", page_id},
              {"layerId", page["layers"][0]["id"]},
              {"page", page}};
}

void add_stroke(Core& core, const std::string& doc_id, const std::string& layer_id,
                const std::string& element_id, double x1, double y1, double x2,
                double y2, const std::string& color = "#0000FF", double width = 8.0,
                bool highlighter = false, int index = 0,
                const std::string& brush = "ballpoint") {
  core.call(
      {{"op", "save_document"},
       {"documentId", doc_id},
       {"upsertElements",
        json::array({json{
            {"id", element_id},
            {"layerId", layer_id},
            {"index", index},
            {"data", {{"id", element_id},
                      {"type", "stroke"},
                      {"brush", brush},
                      {"color", color},
                      {"width", width},
                      {"opacity", 1.0},
                      {"highlighter", highlighter},
                      {"points", json::array({json::array({x1, y1, 1.0}),
                                              json::array({x2, y2, 1.0})})}}}}})}});
}

std::string build_outline_pdf_bytes() {
  auto pdf_stream = [](const std::string& content) {
    return "<< /Length " + std::to_string(content.size()) + " >>\nstream\n" +
           content + "\nendstream";
  };
  const std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R /Outlines 8 0 R >>",
      "<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
      "/Resources << /Font << /F1 7 0 R >> >> /Contents 4 0 R >>",
      pdf_stream("BT /F1 14 Tf 30 350 Td (Chapter One Body) Tj ET"),
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
      "/Resources << /Font << /F1 7 0 R >> >> /Contents 6 0 R >>",
      pdf_stream("BT /F1 14 Tf 30 350 Td (Chapter Two Body) Tj ET"),
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
      "<< /Type /Outlines /First 9 0 R /Last 10 0 R /Count 2 >>",
      "<< /Title (Part One) /Parent 8 0 R /Next 10 0 R /Dest [3 0 R /Fit] >>",
      "<< /Title (Part Two) /Parent 8 0 R /Prev 9 0 R /Dest [5 0 R /Fit] >>",
  };
  std::string pdf = "%PDF-1.4\n%\xE2\xE3\xCF\xD3\n";
  std::vector<size_t> offsets;
  offsets.reserve(objects.size());
  for (size_t i = 0; i < objects.size(); ++i) {
    offsets.push_back(pdf.size());
    pdf += std::to_string(i + 1) + " 0 obj\n" + objects[i] + "\nendobj\n";
  }
  const size_t xref = pdf.size();
  pdf += "xref\n0 " + std::to_string(objects.size() + 1) + "\n";
  pdf += "0000000000 65535 f \n";
  for (const size_t offset : offsets) {
    char line[32];
    std::snprintf(line, sizeof(line), "%010zu 00000 n \n", offset);
    pdf += line;
  }
  pdf += "trailer\n<< /Size " + std::to_string(objects.size() + 1) +
         " /Root 1 0 R >>\nstartxref\n" + std::to_string(xref) + "\n%%EOF\n";
  return pdf;
}

}  // namespace

TEST(BookExport, PreservesVectorGeometryInFlattenedAndLosslessModes) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "geometry.pdf";
  write_geometry_pdf(pdf);
  const json imported =
      core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const std::string id = imported["id"];

  // Flattened mode (preserveTextLayer: false) converts text to vector outlines.
  const fs::path flattened = temp.path / "geometry-flat.pdf";
  const json flat_res = core.call({{"op", "export_pdf"},
                                   {"documentId", id},
                                   {"targetPath", flattened.string()},
                                   {"preserveTextLayer", false},
                                   {"pageIndexes", json::array({0})}});
  EXPECT_EQ(flat_res["exportedPages"], json::array({1}));
  EXPECT_EQ(flat_res["vectorPages"], json::array({1}));
  EXPECT_TRUE(flat_res["fallbackPages"].empty());
  ASSERT_TRUE(fs::exists(flattened));
  EXPECT_GT(flat_res["size"].get<int64_t>(), 0);

  const RgbImage flat_img = render_pdf_page(flattened, 0);
  EXPECT_EQ(flat_img.width, 240);
  EXPECT_EQ(flat_img.height, 360);
  EXPECT_TRUE(pdf_page_text(flattened, 0).empty());
  const std::string flat_content = pdf_page_content(flattened, 0);
  EXPECT_EQ(flat_content.find("GEOMETRY_SECRET"), std::string::npos);
  EXPECT_EQ(flat_content.find(" Tj"), std::string::npos);
  EXPECT_NE(flat_content.find(" m\n"), std::string::npos);

  // Default vNext mode (preserveTextLayer defaults to true) grafts losslessly
  // and keeps selectable text intact.
  const fs::path lossless = temp.path / "geometry-lossless.pdf";
  const json graft_res = core.call({{"op", "export_pdf"},
                                    {"documentId", id},
                                    {"targetPath", lossless.string()},
                                    {"pageIndexes", json::array({0})}});
  EXPECT_EQ(graft_res["exportedPages"], json::array({1}));
  EXPECT_EQ(graft_res["vectorPages"], json::array({1}));
  EXPECT_TRUE(graft_res["fallbackPages"].empty());
  ASSERT_TRUE(fs::exists(lossless));
  EXPECT_NE(pdf_page_text(lossless, 0).find("GEOMETRY_SECRET"),
            std::string::npos);
}

TEST(BookExport, WritesInkAndHighlighterAsVectorPaths) {
  TempDir temp;
  Core core(temp.path);
  const std::string id = create_paged(core, "Vector");
  const json setup = setup_page_with_layer(core, id);
  const std::string layer = setup["layerId"];
  add_stroke(core, id, layer, "stroke-blue", 40, 100, 300, 100, "#0000FF", 10.0,
             false, 0);
  add_stroke(core, id, layer, "stroke-hl", 40, 220, 300, 220, "#FFFF00", 14.0,
             true, 1);
  const fs::path target = temp.path / "vector-out.pdf";
  const json result = core.call({{"op", "export_pdf"},
                                 {"documentId", id},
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
  const json imported =
      core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const std::string id = imported["id"];
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  ASSERT_EQ(opened["pages"].size(), 1u);
  EXPECT_NEAR(opened["pages"][0]["width"].get<double>(), 240.0, 0.5);
  EXPECT_NEAR(opened["pages"][0]["height"].get<double>(), 360.0, 0.5);

  const json setup = setup_page_with_layer(core, id);
  add_stroke(core, id, setup["layerId"], "rotated-ink", 40, 180, 200, 180,
             "#0000FF", 8.0);

  const fs::path overlay_dir = temp.path / "overlays";
  write_overlay(overlay_dir, 0, png_top_magenta_bottom_green());

  // Verify both lossless grafting (/FmMeowoAnn) and flattened vector replay.
  for (bool preserve_text : {true, false}) {
    const fs::path target =
        temp.path / (preserve_text ? "rotated-graft.pdf" : "rotated-flat.pdf");
    const json result = core.call({{"op", "export_pdf"},
                                   {"documentId", id},
                                   {"targetPath", target.string()},
                                   {"preserveTextLayer", preserve_text},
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
      EXPECT_GE(p[0], rmin);
      EXPECT_LE(p[0], rmax);
      EXPECT_GE(p[1], gmin);
      EXPECT_LE(p[1], gmax);
      EXPECT_GE(p[2], bmin);
      EXPECT_LE(p[2], bmax);
    };
    // Overlay top magenta / bottom green; ink blue; middle of overlay is transparent.
    check(120, 5, 180, 255, 0, 80, 180, 255);
    check(120, 355, 0, 80, 150, 255, 0, 80);
    check(60, 180, 0, 80, 0, 80, 150, 255);
    check(220, 180, 240, 255, 240, 255, 240, 255);
  }
}

TEST(BookExport, PaintsOverlayBackgroundBelowVectorInkOnNormalPages) {
  TempDir temp;
  Core core(temp.path);
  const std::string id = create_paged(core, "Overlay");
  const json setup = setup_page_with_layer(core, id);
  add_stroke(core, id, setup["layerId"], "ink", 100, 200, 400, 200, "#0000FF",
             10.0);
  const fs::path overlay_dir = temp.path / "overlays";
  write_overlay(overlay_dir, 0, png_top_red_bottom_blue());
  const fs::path target = temp.path / "overlay-out.pdf";
  const json result = core.call({{"op", "export_pdf"},
                                 {"documentId", id},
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
  const unsigned char* bottom =
      rendered.pixel(rendered.width / 2, rendered.height - 8);
  EXPECT_LT(bottom[0], 80);
  EXPECT_LT(bottom[1], 80);
  EXPECT_GT(bottom[2], 180);
}

TEST(BookExport, PreservesOutlinesAndMetadataInLosslessExport) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "with-outline.pdf";
  write_binary_file(pdf, build_outline_pdf_bytes());
  const json imported = core.call({{"op", "import_book"},
                                   {"sourcePath", pdf.string()},
                                   {"title", "Exported Title"}});
  const std::string id = imported["id"];

  const fs::path target = temp.path / "outline-out.pdf";
  const json result = core.call({{"op", "export_pdf"},
                                 {"documentId", id},
                                 {"targetPath", target.string()}});
  EXPECT_EQ(result["exportedPages"], json::array({1, 2}));
  EXPECT_EQ(result["vectorPages"], json::array({1, 2}));
  EXPECT_TRUE(result["fallbackPages"].empty());
  ASSERT_TRUE(fs::exists(target));

  // Verify /Info Title metadata, selectable text, and remapped /Outlines.
  const json probed =
      core.call({{"op", "probe_book"}, {"sourcePath", target.string()}});
  EXPECT_EQ(probed["title"], "Exported Title");
  EXPECT_EQ(probed["pageCount"], 2);
  EXPECT_NE(pdf_page_text(target, 0).find("Chapter One Body"),
            std::string::npos);
  EXPECT_NE(pdf_page_text(target, 1).find("Chapter Two Body"),
            std::string::npos);

  const meowo::MuPdfReaderInfoResult reader_info =
      meowo::read_pdf_reader_info(target.string(), 2);
  ASSERT_TRUE(reader_info.opened);
  ASSERT_EQ(reader_info.outline.size(), 2u);
  EXPECT_EQ(reader_info.outline[0].title, "Part One");
  EXPECT_EQ(reader_info.outline[0].pageIndex, 0);
  EXPECT_EQ(reader_info.outline[1].title, "Part Two");
  EXPECT_EQ(reader_info.outline[1].pageIndex, 1);
}

TEST(BookExport, ExportsNotePagesWithUprightInkAndActualPageNumbers) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "book.pdf";
  write_vector_pdf(pdf);
  const json imported =
      core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const std::string id = imported["id"];
  const json note_page{{"id", "note-page"},
                       {"index", 2},
                       {"width", 300.0},
                       {"height", 400.0},
                       {"background", "blank"},
                       {"isNotePage", true},
                       {"sourceIndex", nullptr},
                       {"sourceAssetId", nullptr},
                       {"body", nullptr}};
  const json note_layer{{"id", "note-layer"},
                        {"pageId", "note-page"},
                        {"index", 0},
                        {"name", ""},
                        {"visible", true},
                        {"locked", false},
                        {"opacity", 1.0}};
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"upsertPages", json::array({note_page})},
             {"upsertLayers", json::array({note_layer})}});
  add_stroke(core, id, "note-layer", "note-ink", 20, 20, 200, 20, "#00AA00",
             8.0);
  const fs::path target = temp.path / "with-note.pdf";
  const json result = core.call({{"op", "export_pdf"},
                                 {"documentId", id},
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

TEST(BookExport, ExportsStudyTapeModesViaWorkspaceOp) {
  TempDir temp;
  Core core(temp.path);
  const std::string id = create_paged(core, "TapeDoc");
  const json setup = setup_page_with_layer(core, id);
  add_stroke(core, id, setup["layerId"], "tape-1", 40, 120, 260, 120, "#E6A100",
             8.0, false, 0, "tape");

  auto count_non_white = [](const RgbImage& img) -> int {
    int count = 0;
    for (size_t i = 0; i + 2 < img.rgb.size(); i += 3) {
      if (img.rgb[i] < 245 || img.rgb[i + 1] < 245 || img.rgb[i + 2] < 245) {
        ++count;
      }
    }
    return count;
  };

  const fs::path cov = temp.path / "tape-covered.pdf";
  const fs::path rev = temp.path / "tape-revealed.pdf";
  const fs::path hid = temp.path / "tape-hidden.pdf";
  core.call({{"op", "export_pdf"},
             {"documentId", id},
             {"targetPath", cov.string()},
             {"studyTapeMode", "covered"}});
  core.call({{"op", "export_pdf"},
             {"documentId", id},
             {"targetPath", rev.string()},
             {"studyTapeMode", "revealed"}});
  core.call({{"op", "export_pdf"},
             {"documentId", id},
             {"targetPath", hid.string()},
             {"studyTapeMode", "hidden"}});

  const RgbImage cov_img = render_pdf_page(cov, 0);
  const RgbImage rev_img = render_pdf_page(rev, 0);
  const RgbImage hid_img = render_pdf_page(hid, 0);
  EXPECT_GT(count_non_white(cov_img), 1000);
  EXPECT_GT(count_non_white(rev_img), 500);
  EXPECT_EQ(count_non_white(hid_img), 0);
}

TEST(BookExport, ExportsOriginalBookBitExactAndHonorsOverwrite) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "orig.pdf";
  write_vector_pdf(pdf);
  const json imported =
      core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const std::string id = imported["id"];

  const fs::path target = temp.path / "exported-orig.pdf";
  const json res = core.call({{"op", "export_original_book"},
                              {"documentId", id},
                              {"targetPath", target.string()}});
  EXPECT_EQ(res["sha256"], imported["sourceBlob"]);
  ASSERT_TRUE(fs::exists(target));
  EXPECT_EQ(fs::file_size(target), fs::file_size(pdf));

  EXPECT_CORE_ERROR(core.call({{"op", "export_original_book"},
                               {"documentId", id},
                               {"targetPath", target.string()}}),
                    "target_exists");
  const json overwritten = core.call({{"op", "export_original_book"},
                                      {"documentId", id},
                                      {"targetPath", target.string()},
                                      {"overwrite", true}});
  EXPECT_EQ(overwritten["size"].get<int64_t>(),
            static_cast<int64_t>(fs::file_size(pdf)));
}

TEST(BookExport, RequiresOverwriteHonorsCancelAndWritesProgress) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "geom.pdf";
  write_geometry_pdf(pdf);
  const json imported =
      core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const std::string id = imported["id"];
  const fs::path target = temp.path / "out.pdf";
  write_binary_file(target, "old");

  EXPECT_CORE_ERROR(core.call({{"op", "export_pdf"},
                               {"documentId", id},
                               {"targetPath", target.string()},
                               {"pageIndexes", json::array({0})}}),
                    "target_exists");
  const json overwritten = core.call({{"op", "export_pdf"},
                                      {"documentId", id},
                                      {"targetPath", target.string()},
                                      {"pageIndexes", json::array({0})},
                                      {"overwrite", true}});
  EXPECT_EQ(overwritten["exportedPages"], json::array({1}));
  EXPECT_GT(fs::file_size(target), 100u);

  const fs::path cancelled_target = temp.path / "cancelled.pdf";
  const fs::path cancel = temp.path / "cancel.flag";
  write_binary_file(cancel, "1");
  const json cancelled = core.call({{"op", "export_pdf"},
                                    {"documentId", id},
                                    {"targetPath", cancelled_target.string()},
                                    {"pageIndexes", json::array({0})},
                                    {"cancelPath", cancel.string()}});
  EXPECT_EQ(cancelled["cancelled"], true);
  EXPECT_FALSE(fs::exists(cancelled_target));
  fs::remove(cancel);

  const fs::path progress = temp.path / "progress.json";
  const json done = core.call({{"op", "export_pdf"},
                               {"documentId", id},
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
  EXPECT_CORE_ERROR(core.call({{"op", "export_pdf"},
                               {"documentId", id},
                               {"targetPath", target.string()},
                               {"pageIndexes", json::array({5})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "export_pdf"},
                               {"documentId", id},
                               {"targetPath", target.string()},
                               {"pageIndexes", json::array()}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "export_pdf"},
                               {"documentId", "missing"},
                               {"targetPath", target.string()}}),
                    "document_not_found");
}

TEST(BookExport, RejectsSpecialTargetsPreservesTargetOnCancelAndValidatesOptions) {
  TempDir temp;
  Core core(temp.path);
  const std::string id = create_paged(core, "Targets");

  const fs::path empty_dir = temp.path / "pdf_target_dir";
  fs::create_directories(empty_dir);
  EXPECT_CORE_ERROR(core.call({{"op", "export_pdf"},
                               {"documentId", id},
                               {"targetPath", empty_dir.string()},
                               {"overwrite", true}}),
                    "target_exists");
  EXPECT_TRUE(fs::is_directory(empty_dir));

  // Existing symlink target must never be overwritten or follow through to victim.
  const fs::path victim = temp.path / "victim.txt";
  write_binary_file(victim, "VICTIM");
  const fs::path link = temp.path / "link_target.pdf";
  fs::create_symlink(victim, link);
  try {
    core.call({{"op", "export_pdf"},
               {"documentId", id},
               {"targetPath", link.string()},
               {"overwrite", true}});
    ADD_FAILURE() << "Expected export_pdf to reject symlink target";
  } catch (const CoreFailure& failure) {
    EXPECT_TRUE(failure.code() == "target_exists" ||
                failure.code() == "storage_export_failed")
        << failure.code();
  }
  EXPECT_TRUE(fs::is_symlink(link));
  EXPECT_EQ(fs::file_size(victim), 6u);

  const fs::path target = temp.path / "existing.pdf";
  write_binary_file(target, "OLD-IMPORTANT-PDF");
  const fs::path cancel = temp.path / "cancel.flag";
  write_binary_file(cancel, "1");
  const json cancelled = core.call({{"op", "export_pdf"},
                                    {"documentId", id},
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
  EXPECT_CORE_ERROR(core.call({{"op", "export_pdf"},
                               {"documentId", id},
                               {"targetPath", target.string()},
                               {"pageIndexes", json::array({0})}}),
                    "target_exists");
  const json replaced = core.call({{"op", "export_pdf"},
                                   {"documentId", id},
                                   {"targetPath", target.string()},
                                   {"pageIndexes", json::array({0})},
                                   {"overwrite", true}});
  EXPECT_EQ(replaced["cancelled"], false);
  EXPECT_GT(fs::file_size(target), 20u);

  const fs::path parent_file = temp.path / "parent_file";
  write_binary_file(parent_file, "x");
  EXPECT_CORE_ERROR(core.call({{"op", "export_pdf"},
                               {"documentId", id},
                               {"targetPath", (parent_file / "out.pdf").string()}}),
                    "target_directory_missing");
  const fs::path invalid_target = temp.path / "invalid-options.pdf";
  EXPECT_CORE_ERROR(core.call({{"op", "export_pdf"},
                               {"documentId", id},
                               {"targetPath", invalid_target.string()},
                               {"overwrite", "true"}}),
                    "bad_request");
}

TEST(BookExport, PreservesSearchableTextLayerAndExpandsMargins) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "searchable.pdf";
  write_geometry_pdf(pdf);
  const json imported =
      core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const std::string id = imported["id"];
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const std::string page_id = opened["pages"][0]["id"];
  const json page = core.call({{"op", "get_page"},
                               {"documentId", id},
                               {"pageId", page_id}});
  const std::string layer_id = page["layers"][0]["id"];

  // Book source pages allow origin-invariant margin expansion + ink inside the margin!
  core.call(
      {{"op", "save_document"},
       {"documentId", id},
       {"upsertPages",
        json::array({json{
            {"id", page_id},
            {"index", 0},
            {"width", page["width"]},
            {"height", page["height"]},
            {"background", page["background"]},
            {"isNotePage", false},
            {"sourceIndex", page["sourceIndex"]},
            {"sourceAssetId", page["sourceAssetId"]},
            {"margins",
             {{"top", 0.0}, {"right", 180.0}, {"bottom", 120.0}, {"left", 0.0}}}}})},
       {"upsertElements",
        json::array({json{
            {"id", "margin-ink"},
            {"layerId", layer_id},
            {"index", 0},
            {"data",
             {{"id", "margin-ink"},
              {"type", "stroke"},
              {"color", "#0000FF"},
              {"width", 10.0},
              {"highlighter", false},
              {"opacity", 1.0},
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
