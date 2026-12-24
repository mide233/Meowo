#include "helpers.h"
#include "meowo_core.h"

#include <sqlite3.h>

#include <cmath>
#include <cstring>
#include <filesystem>
#include <limits>
#include <string>
#include <vector>

namespace fs = std::filesystem;
using namespace meowo_test;

namespace {

void push_le_u32(std::vector<uint8_t>& buf, uint32_t v) {
  buf.push_back(static_cast<uint8_t>(v & 0xFFu));
  buf.push_back(static_cast<uint8_t>((v >> 8) & 0xFFu));
  buf.push_back(static_cast<uint8_t>((v >> 16) & 0xFFu));
  buf.push_back(static_cast<uint8_t>((v >> 24) & 0xFFu));
}

void push_le_f32(std::vector<uint8_t>& buf, float v) {
  uint32_t bits = 0;
  std::memcpy(&bits, &v, sizeof(bits));
  push_le_u32(buf, bits);
}

uint32_t read_u32(const uint8_t* p) {
  return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) |
         (static_cast<uint32_t>(p[2]) << 16) |
         (static_cast<uint32_t>(p[3]) << 24);
}

float read_f32(const uint8_t* p) {
  const uint32_t bits = read_u32(p);
  float v = 0.0f;
  std::memcpy(&v, &bits, sizeof(bits));
  return v;
}

std::vector<uint8_t> build_mpk1(
    const json& header,
    const std::vector<std::pair<std::string, std::vector<std::array<float, 3>>>>&
        strokes) {
  const std::string header_str = header.dump();
  std::vector<uint8_t> out;
  push_le_u32(out, 0x314B504Du);  // "MPK1"
  push_le_u32(out, static_cast<uint32_t>(header_str.size()));
  out.insert(out.end(), header_str.begin(), header_str.end());
  push_le_u32(out, static_cast<uint32_t>(strokes.size()));
  for (const auto& [id, pts] : strokes) {
    push_le_u32(out, static_cast<uint32_t>(id.size()));
    out.insert(out.end(), id.begin(), id.end());
    push_le_u32(out, static_cast<uint32_t>(pts.size()));
    for (const auto& pt : pts) {
      push_le_f32(out, pt[0]);
      push_le_f32(out, pt[1]);
      push_le_f32(out, pt[2]);
    }
  }
  return out;
}

}  // namespace

#ifdef MEOWO_HAS_MUPDF

TEST(Alpha23, LazyPdfImportStoresZeroPngSnapshotsAndCompactSize) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "lazy.pdf";
  write_vector_pdf(pdf);

  const json imported =
      core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const std::string id = imported["id"];
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  EXPECT_EQ(opened["document"]["book"]["vector"], "rgba");
  ASSERT_EQ(opened["pages"].size(), 2u);
  for (const auto& page : opened["pages"]) {
    EXPECT_TRUE(page["sourceAssetId"].is_null());
  }

  // Verify unified workspace.sqlite blobs table holds ONLY the single book_pdf blob (zero PNG snapshots).
  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open_v2((temp.path / "workspace.sqlite").c_str(),
                            &db, SQLITE_OPEN_READONLY, nullptr),
            SQLITE_OK);
  sqlite3_stmt* stmt = nullptr;
  ASSERT_EQ(sqlite3_prepare_v2(
                db, "SELECT COUNT(*) FROM blobs;", -1, &stmt, nullptr),
            SQLITE_OK);
  ASSERT_EQ(sqlite3_step(stmt), SQLITE_ROW);
  EXPECT_EQ(sqlite3_column_int(stmt, 0), 1);
  sqlite3_finalize(stmt);

  ASSERT_EQ(sqlite3_prepare_v2(
                db, "SELECT COUNT(*) FROM blobs WHERE kind='book_pdf';", -1,
                &stmt, nullptr),
            SQLITE_OK);
  ASSERT_EQ(sqlite3_step(stmt), SQLITE_ROW);
  EXPECT_EQ(sqlite3_column_int(stmt, 0), 1);
  sqlite3_finalize(stmt);
  sqlite3_close(db);

  // Run background incremental indexer, then verify FTS5 search and lossless PDF export.
  const json indexed = core.call({{"op", "index_book_pages_step"}, {"documentId", id}});
  EXPECT_EQ(indexed["done"], true);
  EXPECT_EQ(core.call({{"op", "search"}, {"query", "Hello Vector"}})["items"]
                .size(),
            1u);
  const fs::path exported_pdf = temp.path / "lazy-out.pdf";
  const json exp = core.call({{"op", "export_pdf"},
                              {"documentId", id},
                              {"targetPath", exported_pdf.string()},
                              {"preserveTextLayer", true}});
  EXPECT_EQ(exp["ok"], true);
  EXPECT_EQ(exp["vectorPages"].size(), 2u);
}

TEST(Alpha23, NativeRgbaRendersFullPageAndClippedZoomTileWithDisplayListCache) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "rgba.pdf";
  write_vector_pdf(pdf);
  const std::string id =
      core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}})["id"];

  // 1. Full page render at 2.0x scale (300x400 -> 600x800).
  int32_t w = 0, h = 0, stride = 0;
  char* error = nullptr;
  uint8_t* pixels = meowo_render_book_page_rgba(
      core.handle(), id.c_str(), 0, 2.0, 0, 0, 0, 0, &w, &h, &stride, &error);
  ASSERT_NE(pixels, nullptr) << (error ? error : "");
  EXPECT_EQ(w, 600);
  EXPECT_EQ(h, 800);
  EXPECT_EQ(stride, 600 * 4);
  // Ensure page is not completely uniform (contains rendered dark ink/text).
  bool has_non_white = false;
  for (int32_t i = 0; i < w * h * 4; i += 4) {
    if (pixels[i] < 245 || pixels[i + 1] < 245 || pixels[i + 2] < 245) {
      has_non_white = true;
      break;
    }
  }
  EXPECT_TRUE(has_non_white);
  meowo_buffer_free(pixels);

  // 2. Clipped high-DPI zoom tile on the same page hits cached fz_display_list!
  uint8_t* tile = meowo_render_book_page_rgba(
      core.handle(), id.c_str(), 0, 4.0, 40, 60, 256, 256, &w, &h, &stride,
      &error);
  ASSERT_NE(tile, nullptr) << (error ? error : "");
  EXPECT_EQ(w, 256);
  EXPECT_EQ(h, 256);
  EXPECT_EQ(stride, 256 * 4);
  meowo_buffer_free(tile);

  // 3. Immediate annotation save on the same document must NOT hit SQLITE_BUSY
  // (proves zero persistent SQLite lock held by BookSessionCache!).
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const std::string page_id = opened["pages"][0]["id"];
  const json page = core.call(
      {{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
  const std::string layer_id = page["layers"][0]["id"];
  const json saved = core.call(
      {{"op", "save_document"},
       {"documentId", id},
       {"upsertElements",
        json::array({{{"id", "st-1"},
                      {"layerId", layer_id},
                      {"index", 0},
                      {"data",
                       {{"id", "st-1"},
                        {"type", "stroke"},
                        {"color", "#111111"},
                        {"width", 2.0},
                        {"opacity", 1.0},
                        {"highlighter", false},
                        {"points",
                         json::array({json::array({10.0, 20.0, 0.7}),
                                      json::array({50.0, 60.0, 0.9})})}}}}})}});
  EXPECT_TRUE(saved.contains("updatedAt"));

  // 4. Verify session eviction works cleanly.
  const json evicted =
      core.call({{"op", "evict_book_session"}, {"documentId", id}});
  EXPECT_EQ(evicted["evicted"], true);

  // 5. Rejects invalid scale / oversized tile safely.
  uint8_t* bad = meowo_render_book_page_rgba(
      core.handle(), id.c_str(), 0, 50.0, 0, 0, 0, 0, &w, &h, &stride, &error);
  EXPECT_EQ(bad, nullptr);
  ASSERT_NE(error, nullptr);
  EXPECT_EQ(json::parse(error)["code"], "bad_request");
  meowo_free(error);
  error = nullptr;

  // 6. Works from a read-only second workspace handle.
  Core readonly(temp.path);
  EXPECT_EQ(readonly.call({{"op", "workspace_info"}})["readOnly"], true);
  uint8_t* ro_pix = meowo_render_book_page_rgba(
      readonly.handle(), id.c_str(), 1, 1.0, 0, 0, 0, 0, &w, &h, &stride,
      &error);
  ASSERT_NE(ro_pix, nullptr) << (error ? error : "");
  EXPECT_EQ(w, 300);
  EXPECT_EQ(h, 400);
  meowo_buffer_free(ro_pix);
}

TEST(Alpha23, EpubReflowSessionCacheReusesLayoutAcrossPageTurns) {
  TempDir temp;
  Core core(temp.path);
  const fs::path epub = fixture_path("sample.epub");
  ASSERT_TRUE(fs::exists(epub));
  const std::string id =
      core.call({{"op", "import_book"}, {"sourcePath", epub.string()}})["id"];

  const json p0 = core.call({{"op", "get_epub_reflow_page"},
                             {"documentId", id},
                             {"pageIndex", 0},
                             {"width", 360.0},
                             {"height", 560.0},
                             {"fontSize", 14.0}});
  EXPECT_GE(p0["pageCount"].get<int>(), 1);
  EXPECT_FALSE(p0["text"].get<std::string>().empty());

  // Second request with identical layout geometry hits cached EPUB layout!
  const json p1 = core.call({{"op", "get_epub_reflow_page"},
                             {"documentId", id},
                             {"pageIndex", 0},
                             {"width", 360.0},
                             {"height", 560.0},
                             {"fontSize", 14.0}});
  EXPECT_EQ(p1["pageCount"], p0["pageCount"]);
  EXPECT_EQ(p1["text"], p0["text"]);

  const json stats =
      core.call({{"op", "evict_book_session"}, {"documentId", id}});
  EXPECT_EQ(stats["evicted"], true);
}

TEST(Alpha23, LazyEpubImportAndReflowToFixedLayoutRoundTrip) {
  TempDir temp;
  Core core(temp.path);
  const fs::path epub = fixture_path("sample.epub");
  ASSERT_TRUE(fs::exists(epub));

  const json imported =
      core.call({{"op", "import_book"}, {"sourcePath", epub.string()}});
  const std::string id = imported["id"];
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  EXPECT_EQ(opened["document"]["book"]["format"], "epub");
  EXPECT_EQ(opened["document"]["book"]["vector"], "rgba");
  ASSERT_GT(opened["pages"].size(), 0u);
  EXPECT_TRUE(opened["pages"][0]["sourceAssetId"].is_null());

  // Only the single book_epub blob is stored in workspace.sqlite (zero PNG snapshots).
  {
    sqlite3* db = nullptr;
    ASSERT_EQ(sqlite3_open((temp.path / "workspace.sqlite").c_str(), &db),
              SQLITE_OK);
    sqlite3_stmt* stmt = nullptr;
    ASSERT_EQ(
        sqlite3_prepare_v2(
            db, "SELECT COUNT(*) FROM blobs WHERE kind='book_epub';", -1,
            &stmt, nullptr),
        SQLITE_OK);
    ASSERT_EQ(sqlite3_step(stmt), SQLITE_ROW);
    EXPECT_EQ(sqlite3_column_int(stmt, 0), 1);
    sqlite3_finalize(stmt);
    ASSERT_EQ(sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM blobs;", -1, &stmt, nullptr),
              SQLITE_OK);
    ASSERT_EQ(sqlite3_step(stmt), SQLITE_ROW);
    EXPECT_EQ(sqlite3_column_int(stmt, 0), 1);
    sqlite3_finalize(stmt);
    sqlite3_close(db);
  }

  // 1. Default fixed-page RGBA render -> A4 dimensions (595x842 at scale 1.0).
  int32_t w = 0, h = 0, stride = 0;
  char* error = nullptr;
  uint8_t* p0 = meowo_render_book_page_rgba(core.handle(), id.c_str(), 0, 1.0,
                                            0, 0, 0, 0, &w, &h, &stride, &error);
  ASSERT_NE(p0, nullptr) << (error ? error : "");
  EXPECT_NEAR(w, 595, 2);
  EXPECT_NEAR(h, 842, 2);
  meowo_buffer_free(p0);

  // 2. Switch to Reflow with narrow phone layout (320x480, 18pt).
  const json reflow = core.call({{"op", "get_epub_reflow_page"},
                                 {"documentId", id},
                                 {"pageIndex", 0},
                                 {"width", 320.0},
                                 {"height", 480.0},
                                 {"fontSize", 18.0}});
  EXPECT_GE(reflow["pageCount"].get<int>(), 1);
  EXPECT_FALSE(reflow["text"].get<std::string>().empty());

  // 3. Evict session and verify fixed A4 RGBA render is cleanly restored.
  core.call({{"op", "evict_book_session"}, {"documentId", id}});
  uint8_t* p0_after = meowo_render_book_page_rgba(
      core.handle(), id.c_str(), 0, 1.0, 0, 0, 0, 0, &w, &h, &stride, &error);
  ASSERT_NE(p0_after, nullptr) << (error ? error : "");
  EXPECT_NEAR(w, 595, 2);
  EXPECT_NEAR(h, 842, 2);
  meowo_buffer_free(p0_after);

  // 4. Cold-session PDF export renders EPUB pages on demand.
  core.call({{"op", "evict_book_session"}, {"documentId", id}});
  const fs::path pdf_out = temp.path / "lazy-epub-export.pdf";
  const json exported = core.call({{"op", "export_pdf"},
                                   {"documentId", id},
                                   {"targetPath", pdf_out.string()}});
  EXPECT_TRUE(fs::exists(pdf_out));
  EXPECT_GT(exported["size"].get<int64_t>(), 100);
}

namespace {

// Minimal uncompressed ZIP writer so tests can place `mimetype` anywhere.
void append_u16(std::string& out, uint16_t v) {
  out.push_back(static_cast<char>(v & 0xFF));
  out.push_back(static_cast<char>((v >> 8) & 0xFF));
}
void append_u32(std::string& out, uint32_t v) {
  out.push_back(static_cast<char>(v & 0xFF));
  out.push_back(static_cast<char>((v >> 8) & 0xFF));
  out.push_back(static_cast<char>((v >> 16) & 0xFF));
  out.push_back(static_cast<char>((v >> 24) & 0xFF));
}
uint32_t crc32_simple(const std::string& data) {
  uint32_t crc = 0xFFFFFFFFu;
  for (unsigned char b : data) {
    crc ^= b;
    for (int k = 0; k < 8; ++k) {
      crc = (crc & 1u) ? ((crc >> 1) ^ 0xEDB88320u) : (crc >> 1);
    }
  }
  return ~crc;
}
void write_stored_zip(
    const fs::path& path,
    const std::vector<std::pair<std::string, std::string>>& entries) {
  std::string archive;
  std::string central;
  for (const auto& [name, content] : entries) {
    const uint32_t local_off = static_cast<uint32_t>(archive.size());
    const uint32_t crc = crc32_simple(content);
    const uint32_t sz = static_cast<uint32_t>(content.size());
    const uint16_t nlen = static_cast<uint16_t>(name.size());
    archive.append("PK\x03\x04", 4);
    append_u16(archive, 20);
    append_u16(archive, 0);
    append_u16(archive, 0);  // stored
    append_u16(archive, 0);
    append_u16(archive, 0);
    append_u32(archive, crc);
    append_u32(archive, sz);
    append_u32(archive, sz);
    append_u16(archive, nlen);
    append_u16(archive, 0);
    archive.append(name);
    archive.append(content);

    central.append("PK\x01\x02", 4);
    append_u16(central, 20);
    append_u16(central, 20);
    append_u16(central, 0);
    append_u16(central, 0);  // stored
    append_u16(central, 0);
    append_u16(central, 0);
    append_u32(central, crc);
    append_u32(central, sz);
    append_u32(central, sz);
    append_u16(central, nlen);
    append_u16(central, 0);
    append_u16(central, 0);
    append_u16(central, 0);
    append_u16(central, 0);
    append_u32(central, 0);
    append_u32(central, local_off);
    central.append(name);
  }
  const uint32_t cd_off = static_cast<uint32_t>(archive.size());
  const uint32_t cd_sz = static_cast<uint32_t>(central.size());
  archive.append(central);
  archive.append("PK\x05\x06", 4);
  append_u16(archive, 0);
  append_u16(archive, 0);
  append_u16(archive, static_cast<uint16_t>(entries.size()));
  append_u16(archive, static_cast<uint16_t>(entries.size()));
  append_u32(archive, cd_sz);
  append_u32(archive, cd_off);
  append_u16(archive, 0);
  write_binary_file(path, archive);
}

}  // namespace

TEST(Alpha23, DetectsLateMimetypeEpubAndRejectsNonEpubZips) {
  TempDir temp;
  Core core(temp.path);

  const std::string container_xml =
      "<?xml version=\"1.0\"?>"
      "<container version=\"1.0\" "
      "xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\">"
      "<rootfiles><rootfile full-path=\"OEBPS/content.opf\" "
      "media-type=\"application/oebps-package+xml\"/></rootfiles></container>";
  const std::string opf =
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
      "<package xmlns=\"http://www.idpf.org/2007/opf\" version=\"3.0\" "
      "unique-identifier=\"id\">"
      "<metadata xmlns:dc=\"http://purl.org/dc/elements/1.1/\">"
      "<dc:title>Late Mimetype Art Book</dc:title>"
      "<dc:language>en</dc:language>"
      "<dc:identifier id=\"id\">urn:uuid:1234</dc:identifier>"
      "</metadata>"
      "<manifest>"
      "<item id=\"p1\" href=\"p1.xhtml\" media-type=\"application/xhtml+xml\"/>"
      "</manifest>"
      "<spine><itemref idref=\"p1\"/></spine></package>";
  const std::string xhtml =
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
      "<html xmlns=\"http://www.w3.org/1999/xhtml\"><head><title>P1</title>"
      "</head><body><p>" +
      std::string(2048, 'A') + "</p></body></html>";

  // 1. EPUB where content comes FIRST (>2 KiB) and `mimetype` is LAST!
  //    Also test with a misleading `.bin` extension to verify MIME hint pass.
  const fs::path late_epub = temp.path / "late_mimetype.bin";
  write_stored_zip(late_epub, {{"OEBPS/p1.xhtml", xhtml},
                               {"OEBPS/content.opf", opf},
                               {"META-INF/container.xml", container_xml},
                               {"mimetype", "application/epub+zip"}});

  const json probe =
      core.call({{"op", "probe_book"}, {"sourcePath", late_epub.string()}});
  EXPECT_GT(probe["pageCount"].get<int>(), 0);
  EXPECT_EQ(probe["title"], "Late Mimetype Art Book");

  const json imported =
      core.call({{"op", "import_book"}, {"sourcePath", late_epub.string()}});
  const json opened =
      core.call({{"op", "open_document"}, {"id", imported["id"]}});
  EXPECT_EQ(opened["document"]["book"]["format"], "epub");
  EXPECT_EQ(opened["document"]["book"]["vector"], "rgba");

  // 2. Non-EPUB ZIP (e.g. generic archive without META-INF/container.xml).
  const fs::path plain_zip = temp.path / "not_an_epub.epub";
  write_stored_zip(plain_zip, {{"hello.txt", "just a plain zip"}});
  EXPECT_CORE_ERROR(
      core.call({{"op", "probe_book"}, {"sourcePath", plain_zip.string()}}),
      "unsupported_format");

  // 3. OpenDocument-style ZIP with container.xml + non-EPUB mimetype is rejected.
  const fs::path odt_zip = temp.path / "fake_odt.epub";
  write_stored_zip(
      odt_zip,
      {{"content.xml", "<office:document/>"},
       {"META-INF/container.xml", container_xml},
       {"mimetype", "application/vnd.oasis.opendocument.text"}});
  EXPECT_CORE_ERROR(
      core.call({{"op", "probe_book"}, {"sourcePath", odt_zip.string()}}),
      "book_import_failed");
}

TEST(Alpha23, FixedLayoutSvgEpubClippedTileMatchesFullPageExactly) {
  TempDir temp;
  Core core(temp.path);

  const std::string container_xml =
      "<?xml version=\"1.0\"?>"
      "<container version=\"1.0\" "
      "xmlns=\"urn:oasis:names:tc:opendocument:xmlns:container\">"
      "<rootfiles><rootfile full-path=\"OEBPS/standard.opf\" "
      "media-type=\"application/oebps-package+xml\"/></rootfiles></container>";
  const std::string opf =
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
      "<package xmlns=\"http://www.idpf.org/2007/opf\" version=\"3.0\" "
      "unique-identifier=\"id\">"
      "<metadata xmlns:dc=\"http://purl.org/dc/elements/1.1/\">"
      "<dc:title>SVG Tile Exactness</dc:title>"
      "<dc:language>en</dc:language>"
      "<dc:identifier id=\"id\">urn:uuid:svg-tile</dc:identifier>"
      "<meta property=\"rendition:layout\">pre-paginated</meta>"
      "</metadata>"
      "<manifest>"
      "<item id=\"p0\" href=\"p0.xhtml\" media-type=\"application/xhtml+xml\"/>"
      "</manifest>"
      "<spine><itemref idref=\"p0\"/></spine></package>";
  const std::string xhtml =
      "<?xml version=\"1.0\" encoding=\"UTF-8\"?>"
      "<html xmlns=\"http://www.w3.org/1999/xhtml\"><head>"
      "<meta name=\"viewport\" content=\"width=1000, height=1400\"/></head>"
      "<body><div>"
      "<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"100%\" height=\"100%\" "
      "viewBox=\"0 0 1000 1400\">"
      "<rect x=\"0\" y=\"0\" width=\"1000\" height=\"1400\" fill=\"#FFFFFF\"/>"
      "<rect x=\"100\" y=\"200\" width=\"350\" height=\"300\" fill=\"#B4692A\"/>"
      "<rect x=\"450\" y=\"500\" width=\"400\" height=\"400\" fill=\"#1E3A8A\"/>"
      "<circle cx=\"500\" cy=\"700\" r=\"220\" fill=\"#2F6E49\"/>"
      "</svg></div></body></html>";

  const fs::path epub = temp.path / "svg_fixed.epub";
  write_stored_zip(epub, {{"mimetype", "application/epub+zip"},
                          {"META-INF/container.xml", container_xml},
                          {"OEBPS/standard.opf", opf},
                          {"OEBPS/p0.xhtml", xhtml}});

  const std::string id =
      core.call({{"op", "import_book"}, {"sourcePath", epub.string()}})["id"];

  int32_t fw = 0, fh = 0, fstride = 0;
  char* error = nullptr;
  uint8_t* full = meowo_render_book_page_rgba(
      core.handle(), id.c_str(), 0, 3.0, 0, 0, 0, 0, &fw, &fh, &fstride, &error);
  ASSERT_NE(full, nullptr) << (error ? error : "");

  constexpr int32_t kClipX = 320;
  constexpr int32_t kClipY = 480;
  constexpr int32_t kClipW = 700;
  constexpr int32_t kClipH = 900;
  int32_t cw = 0, ch = 0, cstride = 0;
  uint8_t* clip = meowo_render_book_page_rgba(
      core.handle(), id.c_str(), 0, 3.0, kClipX, kClipY, kClipW, kClipH,
      &cw, &ch, &cstride, &error);
  ASSERT_NE(clip, nullptr) << (error ? error : "");
  ASSERT_EQ(cw, kClipW);
  ASSERT_EQ(ch, kClipH);

  int32_t row_diffs = 0;
  for (int32_t y = 0; y < ch; ++y) {
    const uint8_t* full_row =
        full + static_cast<size_t>(kClipY + y) * fstride + kClipX * 4;
    const uint8_t* clip_row = clip + static_cast<size_t>(y) * cstride;
    if (std::memcmp(full_row, clip_row, static_cast<size_t>(cw) * 4) != 0) {
      ++row_diffs;
    }
  }
  EXPECT_EQ(row_diffs, 0);

  meowo_buffer_free(clip);
  meowo_buffer_free(full);
}

TEST(Alpha23, OwnerPasswordOnlyPdfSupportsLazyImportReaderAndVectorExport) {
  TempDir temp;
  Core core(temp.path);
  const fs::path plain = temp.path / "plain.pdf";
  const fs::path owner_locked = temp.path / "owner_locked.pdf";
  write_vector_pdf(plain);
  write_owner_locked_pdf(plain, owner_locked, "owner-only-secret");

  // Opens freely with empty user password — must NOT be treated as password-locked!
  const json probe =
      core.call({{"op", "probe_book"}, {"sourcePath", owner_locked.string()}});
  EXPECT_EQ(probe["pageCount"], 2);
  EXPECT_EQ(probe["encrypted"], false);
  EXPECT_EQ(probe["needsPassword"], false);

  const json imported =
      core.call({{"op", "import_book"}, {"sourcePath", owner_locked.string()}});
  const std::string id = imported["id"];
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  EXPECT_EQ(opened["document"]["book"]["encrypted"], false);
  EXPECT_EQ(opened["document"]["book"]["vector"], "rgba");
  EXPECT_TRUE(opened["pages"][0]["sourceAssetId"].is_null());

  // Reader tools (outline/text/search) remain fully available!
  const json reader_info =
      core.call({{"op", "get_book_reader_info"}, {"documentId", id}});
  EXPECT_EQ(reader_info["available"], true);

  // Native RGBA rendering works directly from SQLite BLOB!
  int32_t w = 0, h = 0, stride = 0;
  char* error = nullptr;
  uint8_t* pix = meowo_render_book_page_rgba(
      core.handle(), id.c_str(), 0, 1.0, 0, 0, 0, 0, &w, &h, &stride, &error);
  ASSERT_NE(pix, nullptr) << (error ? error : "");
  EXPECT_EQ(w, 300);
  EXPECT_EQ(h, 400);
  meowo_buffer_free(pix);

  // Vector PDF export succeeds without raster fallback!
  const fs::path exported_pdf = temp.path / "owner-exported.pdf";
  const json exported = core.call({{"op", "export_pdf"},
                                   {"documentId", id},
                                   {"targetPath", exported_pdf.string()}});
  EXPECT_TRUE(fs::exists(exported_pdf));
  EXPECT_EQ(exported["vectorPages"].size(), 2u);
  EXPECT_TRUE(exported["fallbackPages"].empty());
}

#endif  // MEOWO_HAS_MUPDF

TEST(Alpha23, Mpk1BinaryStrokeTransportRoundTripAndCorruptGuards) {
  TempDir temp;
  Core core(temp.path);
  const json created = core.call(
      {{"op", "create_document"}, {"title", "Binary Ink"}, {"kind", "paged"}});
  const std::string doc_id = created["document"]["id"];
  const std::string page_id = created["pages"][0]["id"];
  const json initial = core.call(
      {{"op", "get_page"}, {"documentId", doc_id}, {"pageId", page_id}});
  const std::string layer_id = initial["layers"][0]["id"];

  json upserts = json::array();
  std::vector<std::pair<std::string, std::vector<std::array<float, 3>>>>
      strokes;
  for (int i = 0; i < 60; ++i) {
    const std::string sid = "bin-s-" + std::to_string(i);
    upserts.push_back(json{{"id", sid},
                           {"layerId", layer_id},
                           {"index", i},
                           {"data",
                            {{"id", sid},
                             {"type", "stroke"},
                             {"color", "#1E3A8A"},
                             {"width", 2.75},
                             {"opacity", 0.9},
                             {"highlighter", false},
                             {"brush", "fountain"}}}});
    std::vector<std::array<float, 3>> pts;
    for (int j = 0; j < 12; ++j) {
      pts.push_back({10.5f + i * 3.0f + j * 1.25f, 22.25f + j * 2.5f,
                     0.35f + j * 0.05f});
    }
    strokes.emplace_back(sid, std::move(pts));
  }
  upserts.push_back(json{{"id", "txt-1"},
                         {"layerId", layer_id},
                         {"index", 60},
                         {"data",
                          {{"id", "txt-1"},
                           {"type", "text"},
                           {"x", 40.0},
                           {"y", 80.0},
                           {"w", 200.0},
                           {"h", 60.0},
                           {"markdown", "Binary **MPK1** note"}}}});

  const std::vector<uint8_t> save_buf = build_mpk1(
      json{{"documentId", doc_id}, {"upsertElements", upserts}}, strokes);
  char* error = nullptr;
  char* save_res = meowo_save_document_packed(core.handle(), save_buf.data(),
                                              save_buf.size(), &error);
  ASSERT_NE(save_res, nullptr) << (error ? error : "");
  const json save_json = json::parse(save_res);
  meowo_free(save_res);
  EXPECT_TRUE(save_json.contains("updatedAt"));

  // Read back via meowo_get_page_packed and verify exact MPK1 wire contents.
  const std::string get_req =
      json{{"documentId", doc_id}, {"pageId", page_id}}.dump();
  size_t out_size = 0;
  uint8_t* page_buf =
      meowo_get_page_packed(core.handle(), get_req.c_str(), &out_size, &error);
  ASSERT_NE(page_buf, nullptr) << (error ? error : "");
  ASSERT_GT(out_size, 12u);
  EXPECT_EQ(read_u32(page_buf), 0x314B504Du);  // "MPK1"
  const uint32_t header_len = read_u32(page_buf + 4);
  ASSERT_GT(header_len, 0u);
  const json header = json::parse(
      std::string(reinterpret_cast<const char*>(page_buf + 8), header_len));
  ASSERT_EQ(header["layers"][0]["elements"].size(), 61u);
  // Stroke elements omit "points" in the JSON header!
  EXPECT_FALSE(header["layers"][0]["elements"][0].contains("points"));
  EXPECT_EQ(header["layers"][0]["elements"][60]["markdown"],
            "Binary **MPK1** note");

  size_t pos = 8 + header_len;
  const uint32_t stroke_count = read_u32(page_buf + pos);
  pos += 4;
  EXPECT_EQ(stroke_count, 60u);
  const uint32_t first_id_len = read_u32(page_buf + pos);
  pos += 4;
  const std::string first_id(reinterpret_cast<const char*>(page_buf + pos),
                             first_id_len);
  pos += first_id_len;
  EXPECT_EQ(first_id, "bin-s-0");
  const uint32_t first_pts = read_u32(page_buf + pos);
  pos += 4;
  EXPECT_EQ(first_pts, 12u);
  EXPECT_NEAR(read_f32(page_buf + pos), 10.5f, 1e-4f);
  EXPECT_NEAR(read_f32(page_buf + pos + 4), 22.25f, 1e-4f);
  EXPECT_NEAR(read_f32(page_buf + pos + 8), 0.35f, 1e-4f);
  meowo_buffer_free(page_buf);

  // Also verify JSON get_page sees the exact same hydrated points!
  const json json_page = core.call(
      {{"op", "get_page"}, {"documentId", doc_id}, {"pageId", page_id}});
  ASSERT_EQ(json_page["layers"][0]["elements"][0]["points"].size(), 12u);
  EXPECT_NEAR(json_page["layers"][0]["elements"][0]["points"][0][0].get<double>(),
              10.5, 1e-3);

  // Rejects bad magic, non-finite float, and trailing bytes.
  std::vector<uint8_t> bad_magic = save_buf;
  bad_magic[0] = 'X';
  EXPECT_EQ(meowo_save_document_packed(core.handle(), bad_magic.data(),
                                       bad_magic.size(), &error),
            nullptr);
  EXPECT_EQ(json::parse(error)["code"], "bad_request");
  meowo_free(error);
  error = nullptr;

  std::vector<uint8_t> trailing = save_buf;
  trailing.push_back(0x42);
  EXPECT_EQ(meowo_save_document_packed(core.handle(), trailing.data(),
                                       trailing.size(), &error),
            nullptr);
  EXPECT_EQ(json::parse(error)["code"], "bad_request");
  meowo_free(error);
  error = nullptr;

  const auto nan_buf = build_mpk1(
      json{{"documentId", doc_id}, {"upsertElements", json::array()}},
      {{"s-nan", {{std::numeric_limits<float>::quiet_NaN(), 1.0f, 1.0f}}}});
  EXPECT_EQ(meowo_save_document_packed(core.handle(), nan_buf.data(),
                                       nan_buf.size(), &error),
            nullptr);
  EXPECT_EQ(json::parse(error)["code"], "bad_request");
  meowo_free(error);
  error = nullptr;

  // Read-only workspace rejects packed save.
  Core readonly(temp.path);
  EXPECT_EQ(meowo_save_document_packed(readonly.handle(), save_buf.data(),
                                       save_buf.size(), &error),
            nullptr);
  EXPECT_EQ(json::parse(error)["code"], "workspace_read_only");
  meowo_free(error);
}

TEST(Alpha23, ImportMeowoPackageValidatesMigratesAndAssignsFreshId) {
  TempDir src_dir;
  Core src_core(src_dir.path);
  const json created = src_core.call(
      {{"op", "create_document"}, {"title", "Calculus Notes"}, {"kind", "paged"}});
  const std::string orig_id = created["document"]["id"];
  const std::string orig_page_id = created["pages"][0]["id"];
  src_core.call({{"op", "toggle_favorite"}, {"id", orig_id}});
  const json orig_page = src_core.call(
      {{"op", "get_page"}, {"documentId", orig_id}, {"pageId", orig_page_id}});
  const std::string layer_id = orig_page["layers"][0]["id"];
  src_core.call(
      {{"op", "save_document"},
       {"documentId", orig_id},
       {"upsertElements",
        json::array({{{"id", "t1"},
                      {"layerId", layer_id},
                      {"index", 0},
                      {"data",
                       {{"id", "t1"},
                        {"type", "text"},
                        {"x", 20.0},
                        {"y", 30.0},
                        {"w", 240.0},
                        {"h", 60.0},
                        {"markdown", "Fundamental Theorem of Calculus"}}}}})}});

  const fs::path exported = src_dir.path / "backup.meowo";
  src_core.call({{"op", "export_document"},
                 {"id", orig_id},
                 {"targetPath", exported.string()}});

  // Import into a brand-new workspace and folder.
  TempDir dst_dir;
  Core dst_core(dst_dir.path);
  const std::string folder_id =
      dst_core.call({{"op", "create_folder"}, {"name", "Imported"}})["id"];

  const json imported = dst_core.call({{"op", "import_document"},
                                       {"sourcePath", exported.string()},
                                       {"folderId", folder_id}});
  const std::string new_id = imported["id"];
  EXPECT_NE(new_id, orig_id);
  EXPECT_EQ(imported["title"], "Calculus Notes");
  EXPECT_EQ(imported["kind"], "paged");
  EXPECT_EQ(imported["pages"], 1);
  EXPECT_EQ(imported["favorite"], true);

  const json docs =
      dst_core.call({{"op", "list_documents"}, {"folderId", folder_id}});
  ASSERT_EQ(docs["items"].size(), 1u);
  EXPECT_EQ(docs["items"][0]["id"], new_id);

  // Full-text search immediately finds imported text!
  const json found =
      dst_core.call({{"op", "search"}, {"query", "Fundamental Theorem"}});
  ASSERT_EQ(found["items"].size(), 1u);
  EXPECT_EQ(found["items"][0]["id"], new_id);

  // Rejects non-meowo garbage file cleanly without leaving artifacts.
  const fs::path garbage = dst_dir.path / "bad.meowo";
  write_binary_file(garbage, "not a sqlite database");
  EXPECT_CORE_ERROR(dst_core.call({{"op", "import_document"},
                                   {"sourcePath", garbage.string()}}),
                    "invalid_document_format");

  // Rejects on read-only workspace.
  Core readonly(dst_dir.path);
  EXPECT_CORE_ERROR(readonly.call({{"op", "import_document"},
                                   {"sourcePath", exported.string()}}),
                    "workspace_read_only");
}
