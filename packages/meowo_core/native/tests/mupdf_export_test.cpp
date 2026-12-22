#include "helpers.h"

#include "mupdf_export.h"

#include <atomic>
#include <chrono>
#include <cstdio>
#include <fstream>
#include <iterator>
#include <limits>
#include <string>
#include <thread>
#include <vector>

#if defined(__GLIBC__)
#include <malloc.h>
#endif

namespace fs = std::filesystem;
using namespace meowo_test;

#ifdef MEOWO_HAS_MUPDF

namespace {

std::string build_pdf_bytes(const std::vector<std::string>& objects) {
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
  for (size_t offset : offsets) {
    char line[32];
    std::snprintf(line, sizeof(line), "%010zu 00000 n \n", offset);
    pdf += line;
  }
  pdf += "trailer\n<< /Size " + std::to_string(objects.size() + 1) +
         " /Root 1 0 R >>\nstartxref\n" + std::to_string(xref) + "\n%%EOF\n";
  return pdf;
}

std::string rect_pages_pdf_bytes(size_t operation_count) {
  std::string content;
  content.reserve(operation_count * 31 + 1);
  for (size_t i = 0; i < operation_count; ++i) {
    content += "0 0 1 rg 20 20 260 100 re f\n";
  }
  const std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
      "/Resources << >> /Contents 4 0 R >>",
      "<< /Length " + std::to_string(content.size()) + " >>\nstream\n" +
          content + "endstream",
  };
  return build_pdf_bytes(objects);
}

std::string annotated_pdf_bytes() {
  const std::string content = "0 0 1 rg 20 20 100 60 re f\n";
  const std::string appearance = "0 1 0 rg 0 0 100 100 re f\n";
  const std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
      "/Annots [5 0 R] /Contents 4 0 R >>",
      "<< /Length " + std::to_string(content.size()) + " >>\nstream\n" +
          content + "endstream",
      "<< /Type /Annot /Subtype /Square /Rect [50 50 250 250] /F 4 "
      "/AP << /N 6 0 R >> >>",
      "<< /Type /XObject /Subtype /Form /BBox [0 0 200 200] "
      "/Resources << >> /Length " +
          std::to_string(appearance.size()) + " >>\nstream\n" + appearance +
          "endstream",
  };
  return build_pdf_bytes(objects);
}

std::string create_text_paged_document(Core& core) {
  const json created = core.call(
      {{"op", "create_document"}, {"title", "Overlay"}, {"kind", "paged"}});
  const std::string id = created["document"]["id"];
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const std::string page_id = opened["pages"][0]["id"];
  const json page =
      core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
  const std::string layer_id = page["layers"][0]["id"];
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"upsertElements",
              json::array({json{{"id", "txt1"},
                                {"layerId", layer_id},
                                {"index", 0},
                                {"data", {{"id", "txt1"},
                                          {"type", "text"},
                                          {"x", 40.0},
                                          {"y", 40.0},
                                          {"w", 200.0},
                                          {"h", 80.0},
                                          {"markdown", "hello"}}}}})}});
  return id;
}

int count_green_pixels(const RgbImage& image) {
  int count = 0;
  for (int y = 0; y < image.height; ++y) {
    for (int x = 0; x < image.width; ++x) {
      const unsigned char* p = image.pixel(x, y);
      if (p[0] < 80 && p[1] > 150 && p[2] < 80) ++count;
    }
  }
  return count;
}

}  // namespace

TEST(MupdfExport, PreservesVisibleAnnotationsInGraftedAndFlattenedModes) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp / "annotated.pdf";
  write_binary_file(pdf, annotated_pdf_bytes());
  const json imported =
      core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const std::string id = imported["id"];

  // Verify both lossless grafting (preserves /Annots) and flattened vector replay.
  for (bool preserve_text : {true, false}) {
    const fs::path target =
        temp / (preserve_text ? "annotated-graft.pdf" : "annotated-flat.pdf");
    const json result = core.call({{"op", "export_pdf"},
                                   {"documentId", id},
                                   {"targetPath", target.string()},
                                   {"preserveTextLayer", preserve_text},
                                   {"pageIndexes", json::array({0})}});
    EXPECT_EQ(result["vectorPages"], json::array({1}));
    EXPECT_TRUE(result["fallbackPages"].empty());
    ASSERT_TRUE(fs::exists(target));
    const RgbImage rendered = render_pdf_page(target, 0);
    ASSERT_EQ(rendered.width, 300);
    ASSERT_EQ(rendered.height, 400);
    EXPECT_GT(count_green_pixels(rendered), 1000);
  }
}

TEST(MupdfExport, EmptyOverlayFileProducesWarningInsteadOfSilentSkip) {
  TempDir temp;
  Core core(temp.path);
  const std::string id = create_text_paged_document(core);
  const fs::path overlay_dir = temp / "overlays";
  fs::create_directories(overlay_dir);
  write_binary_file(overlay_dir / "overlay-0.png", "");

  const fs::path target = temp / "empty-overlay.pdf";
  const json result = core.call({{"op", "export_pdf"},
                                 {"documentId", id},
                                 {"targetPath", target.string()},
                                 {"overlayDir", overlay_dir.string()}});
  EXPECT_EQ(result["ok"], true);
  ASSERT_FALSE(result["warnings"].empty());
  bool found_overlay_warning = false;
  for (const auto& warning : result["warnings"]) {
    const std::string text = warning.get<std::string>();
    if (text.find("overlay") != std::string::npos ||
        text.find("叠加层") != std::string::npos) {
      found_overlay_warning = true;
    }
  }
  EXPECT_TRUE(found_overlay_warning);
  EXPECT_TRUE(fs::exists(target));
}

TEST(MupdfExport, DirectBuilderWarnsForEmptyOverlayFile) {
  TempDir temp;
  const fs::path overlay = temp / "empty-overlay.png";
  write_binary_file(overlay, "");
  meowo::BookExportRequest request;
  request.targetPath = (temp / "direct-empty-overlay.pdf").string();
  meowo::BookExportPage page;
  page.pageNumber = 1;
  page.documentPageIndex = 0;
  page.notePage = true;
  page.overlayBelowInk = true;
  page.width = 300.0;
  page.height = 400.0;
  page.overlayPath = overlay.string();
  request.pages.push_back(page);

  const meowo::BookExportResult result = meowo::build_book_pdf(request);
  ASSERT_TRUE(result.ok) << result.error;
  bool found_overlay_warning = false;
  for (const auto& warning : result.warnings) {
    if (warning.find("叠加层") != std::string::npos) {
      found_overlay_warning = true;
    }
  }
  EXPECT_TRUE(found_overlay_warning);
}

TEST(MupdfExport, DirectBuilderCancelsDuringPageAndNeverCreatesTarget) {
  TempDir temp;
  const fs::path source = temp / "slow-source.pdf";
  write_binary_file(source, rect_pages_pdf_bytes(150000));
  const fs::path progress = temp / "builder-progress.json";
  const fs::path cancel = temp / "builder-cancel.flag";
  const fs::path target = temp / "builder-cancelled.pdf";

  meowo::BookExportRequest request;
  request.targetPath = target.string();
  request.sourcePath = source.string();
  request.progressPath = progress.string();
  request.cancelPath = cancel.string();
  meowo::BookExportPage page;
  page.pageNumber = 1;
  page.documentPageIndex = 0;
  page.notePage = false;
  page.width = 300.0;
  page.height = 400.0;
  page.sourceIndex = 0;
  request.pages.push_back(page);

  std::atomic<bool> stop{false};
  std::thread watcher([&] {
    for (int i = 0; i < 5000 && !stop.load(); ++i) {
      std::error_code ec;
      if (fs::exists(progress, ec)) {
        std::this_thread::sleep_for(std::chrono::milliseconds(5));
        write_binary_file(cancel, "1");
        return;
      }
      std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
  });
  const meowo::BookExportResult result = meowo::build_book_pdf(request);
  stop = true;
  watcher.join();

  EXPECT_TRUE(result.cancelled);
  EXPECT_FALSE(result.ok);
  EXPECT_FALSE(fs::exists(target));
}

TEST(MupdfExport, DirectBuilderCorruptSourceFallsBackToCallbackPng) {
  TempDir temp;
  const fs::path garbage = temp / "corrupt.pdf";
  write_binary_file(garbage, std::string(256, 'x'));
  const fs::path target = temp / "corrupt-fallback.pdf";

  meowo::BookExportRequest request;
  request.targetPath = target.string();
  request.sourcePath = garbage.string();
  request.preserveTextLayer = true;
  meowo::BookExportPage page;
  page.pageNumber = 1;
  page.documentPageIndex = 0;
  page.notePage = false;
  page.width = 300.0;
  page.height = 400.0;
  page.sourceIndex = 0;
  page.loadFallbackPng = []() { return png_top_red_bottom_blue(); };
  request.pages.push_back(page);

  const meowo::BookExportResult result = meowo::build_book_pdf(request);
  ASSERT_TRUE(result.ok) << result.error;
  EXPECT_TRUE(result.vectorPages.empty());
  ASSERT_EQ(result.fallbackPages.size(), 1u);
  EXPECT_EQ(result.fallbackPages[0].reason, "source_open_failed");
  ASSERT_TRUE(fs::exists(target));

  // Verify fallback bitmap keeps upright orientation (top red, bottom blue).
  const RgbImage rendered = render_pdf_page(target, 0);
  ASSERT_EQ(rendered.width, 300);
  ASSERT_EQ(rendered.height, 400);
  const unsigned char* top = rendered.pixel(150, 8);
  EXPECT_GT(top[0], 180);
  EXPECT_LT(top[1], 80);
  EXPECT_LT(top[2], 80);
  const unsigned char* bottom = rendered.pixel(150, 392);
  EXPECT_LT(bottom[0], 80);
  EXPECT_LT(bottom[1], 80);
  EXPECT_GT(bottom[2], 180);
}

TEST(MupdfExport, CancelDuringLastPageDoesNotOverwriteExistingTarget) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp / "slow.pdf";
  write_binary_file(pdf, rect_pages_pdf_bytes(150000));
  const json imported =
      core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const std::string id = imported["id"];

  const std::string old_bytes = "OLD_PDF_BYTES";
  const fs::path target = temp / "cancelled.pdf";
  write_binary_file(target, old_bytes);
  const fs::path progress = temp / "progress.json";
  const fs::path cancel = temp / "cancel.flag";
  std::atomic<bool> stop{false};
  std::thread watcher([&] {
    for (int i = 0; i < 5000 && !stop.load(); ++i) {
      std::error_code ec;
      if (fs::exists(progress, ec)) {
        std::this_thread::sleep_for(std::chrono::milliseconds(5));
        write_binary_file(cancel, "1");
        return;
      }
      std::this_thread::sleep_for(std::chrono::milliseconds(1));
    }
  });

  json result;
  std::string failure;
  try {
    // Use preserveTextLayer: false so FlattenDevice replays the 150k-rect page
    // and checks CancelState mid-page before publishing.
    result = core.call({{"op", "export_pdf"},
                        {"documentId", id},
                        {"targetPath", target.string()},
                        {"preserveTextLayer", false},
                        {"pageIndexes", json::array({0})},
                        {"overwrite", true},
                        {"progressPath", progress.string()},
                        {"cancelPath", cancel.string()}});
  } catch (const CoreFailure& error) {
    failure = error.what();
  }
  stop = true;
  watcher.join();
  ASSERT_TRUE(failure.empty()) << failure;
  EXPECT_EQ(result["cancelled"], true);
  std::ifstream in(target, std::ios::binary);
  const std::string contents((std::istreambuf_iterator<char>(in)),
                             std::istreambuf_iterator<char>());
  EXPECT_EQ(contents, old_bytes);
}

#if defined(__GLIBC__)
TEST(MupdfExport, RepeatedVectorExportReleasesPdfDeviceBuffers) {
  TempDir temp;
  const fs::path source = temp / "leak-source.pdf";
  write_binary_file(source, rect_pages_pdf_bytes(4000));
  const fs::path target = temp / "leak-out.pdf";

  meowo::BookExportRequest request;
  request.targetPath = target.string();
  request.sourcePath = source.string();
  meowo::BookExportPage page;
  page.pageNumber = 1;
  page.documentPageIndex = 0;
  page.notePage = false;
  page.width = 300.0;
  page.height = 400.0;
  page.sourceIndex = 0;
  request.pages.push_back(page);

  for (int i = 0; i < 2; ++i) {
    std::error_code ec;
    fs::remove(target, ec);
    const meowo::BookExportResult warmup = meowo::build_book_pdf(request);
    ASSERT_TRUE(warmup.ok) << warmup.error;
  }
  struct mallinfo2 before_info = mallinfo2();
  const size_t before = before_info.uordblks;
  for (int i = 0; i < 40; ++i) {
    std::error_code ec;
    fs::remove(target, ec);
    const meowo::BookExportResult result = meowo::build_book_pdf(request);
    ASSERT_TRUE(result.ok) << result.error;
  }
  struct mallinfo2 after_info = mallinfo2();
  const size_t after = after_info.uordblks;
  const size_t growth = after > before ? after - before : 0;
  EXPECT_LT(growth, 1024u * 1024u)
      << "unexpected heap growth across repeated vector exports: " << growth;
}
#endif

TEST(MupdfExport, VectorRibbonAndBezierSanitizesNaNPoints) {
  TempDir temp;
  const fs::path target = temp / "ribbon-bezier.pdf";
  meowo::BookExportRequest request;
  request.targetPath = target.string();
  meowo::BookExportPage page;
  page.pageNumber = 1;
  page.documentPageIndex = 0;
  page.notePage = true;
  page.width = 400.0;
  page.height = 500.0;

  // Fountain pen ribbon with injected NaN point & NaN pressure.
  meowo::ExportStroke fountain;
  fountain.brush = "fountain";
  fountain.rgb = 0x1A2B3C;
  fountain.width = 4.0;
  fountain.points = {
      {40.0, 50.0, 0.3},
      {std::numeric_limits<double>::quiet_NaN(), 60.0, 0.5},
      {80.0, 75.0, std::numeric_limits<double>::quiet_NaN()},
      {130.0, 95.0, 0.85},
      {190.0, 120.0, 0.6},
      {250.0, 140.0, 0.4},
  };
  page.strokes.push_back(fountain);

  // Freehand ballpoint (>5 points, constant pressure) -> smooth Bezier `c`.
  meowo::ExportStroke ballpoint;
  ballpoint.brush = "ballpoint";
  ballpoint.rgb = 0xCC2200;
  ballpoint.width = 2.5;
  for (int i = 0; i < 8; ++i) {
    ballpoint.points.push_back(
        {50.0 + i * 25.0, 220.0 + (i % 2 == 0 ? 0.0 : 18.0), 0.7});
  }
  page.strokes.push_back(ballpoint);

  // Chisel marker -> filled ribbon contour.
  meowo::ExportStroke marker;
  marker.brush = "marker";
  marker.rgb = 0x2277CC;
  marker.width = 6.0;
  marker.points = {{60.0, 320.0, 0.8}, {140.0, 340.0, 0.8}, {220.0, 310.0, 0.8}};
  page.strokes.push_back(marker);

  request.pages.push_back(page);
  const meowo::BookExportResult result = meowo::build_book_pdf(request);
  ASSERT_TRUE(result.ok) << result.error;
  ASSERT_TRUE(fs::exists(target));
  const std::string stream = pdf_page_content(target, 0);
  EXPECT_NE(stream.find("h f"), std::string::npos);
  EXPECT_NE(stream.find(" c\n"), std::string::npos);
  EXPECT_EQ(stream.find("nan"), std::string::npos);
  EXPECT_EQ(stream.find("inf"), std::string::npos);
  const RgbImage rendered = render_pdf_page(target, 0);
  EXPECT_EQ(rendered.width, 400);
  EXPECT_EQ(rendered.height, 500);
  bool found_ink = false;
  for (size_t i = 0; i + 2 < rendered.rgb.size(); i += 3) {
    if (rendered.rgb[i] < 240 || rendered.rgb[i + 1] < 240 ||
        rendered.rgb[i + 2] < 240) {
      found_ink = true;
      break;
    }
  }
  EXPECT_TRUE(found_ink);
}

TEST(MupdfExport, StudyTapeExportModesCoveredRevealedHidden) {
  TempDir temp;
  auto make_tape_request = [&](const fs::path& out_path,
                               meowo::StudyTapeExportMode mode) {
    meowo::BookExportRequest req;
    req.targetPath = out_path.string();
    req.studyTapeMode = mode;
    meowo::BookExportPage page;
    page.pageNumber = 1;
    page.documentPageIndex = 0;
    page.notePage = true;
    page.width = 300.0;
    page.height = 200.0;
    meowo::ExportStroke tape;
    tape.brush = "tape";
    tape.rgb = 0xE6A100;
    tape.width = 8.0;
    tape.points = {{40.0, 100.0, 1.0}, {100.0, 100.0, 1.0},
                   {160.0, 100.0, 1.0}, {220.0, 100.0, 1.0},
                   {250.0, 100.0, 1.0}, {270.0, 100.0, 1.0}};
    page.strokes.push_back(tape);
    req.pages.push_back(page);
    return req;
  };

  auto count_non_white = [](const RgbImage& img) -> int {
    int count = 0;
    for (size_t i = 0; i + 2 < img.rgb.size(); i += 3) {
      if (img.rgb[i] < 245 || img.rgb[i + 1] < 245 || img.rgb[i + 2] < 245) {
        ++count;
      }
    }
    return count;
  };

  const fs::path covered_pdf = temp / "tape-covered.pdf";
  const fs::path revealed_pdf = temp / "tape-revealed.pdf";
  const fs::path hidden_pdf = temp / "tape-hidden.pdf";
  ASSERT_TRUE(meowo::build_book_pdf(
                  make_tape_request(covered_pdf,
                                    meowo::StudyTapeExportMode::Covered))
                  .ok);
  ASSERT_TRUE(meowo::build_book_pdf(
                  make_tape_request(revealed_pdf,
                                    meowo::StudyTapeExportMode::Revealed))
                  .ok);
  ASSERT_TRUE(meowo::build_book_pdf(
                  make_tape_request(hidden_pdf,
                                    meowo::StudyTapeExportMode::Hidden))
                  .ok);

  const RgbImage cov_img = render_pdf_page(covered_pdf, 0);
  const RgbImage rev_img = render_pdf_page(revealed_pdf, 0);
  const RgbImage hid_img = render_pdf_page(hidden_pdf, 0);
  EXPECT_GT(count_non_white(cov_img), 1000);
  EXPECT_GT(count_non_white(rev_img), 500);
  EXPECT_EQ(count_non_white(hid_img), 0);
  // Covered tape is opaque (low blue channel inside strip body), whereas
  // Revealed tape is translucent (much lighter blue channel off the thin dash).
  EXPECT_LT(cov_img.pixel(150, 105)[2], 60);
  EXPECT_GT(rev_img.pixel(150, 105)[2], 180);
}

#endif
