#include "helpers.h"

#include <sqlite3.h>

#ifdef MEOWO_HAS_MUPDF
#include <mupdf/fitz.h>
#include <mupdf/pdf.h>
#endif

#include <cstdio>
#include <cstring>
#include <fstream>
#include <sstream>
#include <stdexcept>

namespace meowo_test {

namespace fs = std::filesystem;

Core::Core(const fs::path& root, bool acquire_lock) {
  char* error = nullptr;
  handle_ = meowo_workspace_open_ex(root.string().c_str(), acquire_lock ? 1 : 0, &error);
  if (!handle_) {
    const std::string raw = error ? error : "unknown";
    meowo_free(error);
    json parsed = json::parse(raw, nullptr, false);
    if (parsed.is_object()) {
      throw CoreFailure(parsed.value("code", "unknown"), parsed.value("message", raw));
    }
    throw CoreFailure("unknown", raw);
  }
}

Core::~Core() {
  if (handle_) meowo_workspace_close(handle_);
}

json Core::call(const json& request) {
  const std::string text = request.dump();
  char* error = nullptr;
  char* result = meowo_invoke(handle_, text.c_str(), &error);
  if (!result) {
    const std::string raw = error ? error : "unknown";
    meowo_free(error);
    json parsed = json::parse(raw, nullptr, false);
    if (parsed.is_object()) {
      throw CoreFailure(parsed.value("code", "unknown"), parsed.value("message", raw));
    }
    throw CoreFailure("unknown", raw);
  }
  const std::string output(result);
  meowo_free(result);
  return json::parse(output);
}

TempDir::TempDir() {
  std::string pattern = (fs::temp_directory_path() / "meowo-core-test-XXXXXX").string();
  char* result = mkdtemp(pattern.data());
  if (!result) throw std::runtime_error("mkdtemp failed");
  path = result;
}

TempDir::~TempDir() {
  std::error_code ec;
  fs::remove_all(path, ec);
}

void write_binary_file(const fs::path& path, const std::string& bytes) {
  std::ofstream out(path, std::ios::binary);
  out.write(bytes.data(), static_cast<std::streamsize>(bytes.size()));
}

namespace {

std::string build_pdf(const std::vector<std::string>& objects,
                      const std::string& padding_comment = {}) {
  std::string pdf = "%PDF-1.4\n%\xE2\xE3\xCF\xD3\n";
  if (!padding_comment.empty()) pdf += padding_comment;
  std::vector<size_t> offsets;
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

// 2x2 PNG: top row red, bottom row blue.
const unsigned char kTopRedBottomBluePng[] = {
    0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d,
    0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x14, 0x00, 0x00, 0x00, 0x14,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x8d, 0x89, 0x1d, 0x0d, 0x00, 0x00, 0x00,
    0x27, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0xfc, 0xcf, 0xc0, 0xf0,
    0x9f, 0x81, 0x8a, 0x80, 0x89, 0x9a, 0x86, 0x8d, 0x50, 0x03, 0x47, 0xc1,
    0x28, 0x18, 0x05, 0xc4, 0x00, 0x46, 0x06, 0x86, 0xff, 0xa3, 0xc5, 0xd7,
    0x20, 0x33, 0x10, 0x00, 0xf7, 0xf8, 0x04, 0x0f, 0xb2, 0x88, 0x6d, 0xdf,
    0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
};

// 20x20 translucent-middle overlay: top rows magenta, bottom rows green.
const unsigned char kTopMagentaBottomGreenPng[] = {
    0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d,
    0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x14, 0x00, 0x00, 0x00, 0x14,
    0x08, 0x06, 0x00, 0x00, 0x00, 0x8d, 0x89, 0x1d, 0x0d, 0x00, 0x00, 0x00,
    0x27, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0xfc, 0xcf, 0xf0, 0xff,
    0x3f, 0x03, 0x15, 0x01, 0x13, 0x35, 0x0d, 0x1b, 0xa1, 0x06, 0x8e, 0x82,
    0x51, 0x30, 0x0a, 0x88, 0x01, 0x8c, 0x0c, 0xff, 0x19, 0x46, 0x8b, 0xaf,
    0x41, 0x66, 0x20, 0x00, 0x44, 0x0f, 0x05, 0x0e, 0x65, 0x94, 0xbf, 0x8b,
    0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4e, 0x44, 0xae, 0x42, 0x60, 0x82,
};

}  // namespace

void write_vector_pdf(const fs::path& path, size_t padding) {
  const std::string content1 =
      "BT /F1 24 Tf 40 340 Td (Hello Vector) Tj ET\n"
      "0 0 1 rg 20 20 260 100 re f\n"
      "1 0 0 RG 3 w 20 200 m 280 300 l S\n";
  const std::string content2 =
      "BT /F1 20 Tf 40 340 Td (Page Two) Tj ET\n"
      "0 .6 .2 rg 100 100 100 100 re f\n";
  const std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400]"
      " /Resources << /Font << /F1 7 0 R >> >> /Contents 4 0 R >>",
      "<< /Length " + std::to_string(content1.size()) + " >>\nstream\n" + content1 +
          "endstream",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400]"
      " /Resources << /Font << /F1 7 0 R >> >> /Contents 6 0 R >>",
      "<< /Length " + std::to_string(content2.size()) + " >>\nstream\n" + content2 +
          "endstream",
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
  };
  std::string padding_comment;
  if (padding > 0) padding_comment = "%" + std::string(padding, 'x') + "\n";
  write_binary_file(path, build_pdf(objects, padding_comment));
}

void write_geometry_pdf(const fs::path& path) {
  const std::string content1 =
      "BT /F1 24 Tf 40 120 Td (GEOMETRY_SECRET) Tj ET\n"
      "0 0 1 rg 40 40 120 80 re f\n"
      "1 0 0 RG 3 w 20 200 m 280 200 l S\n";
  const std::string content2 = "0 .5 0 rg 50 50 200 120 re f\n";
  const std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 300]"
      " /CropBox [20 30 380 270] /Rotate 90"
      " /Resources << /Font << /F1 7 0 R >> >> /Contents 4 0 R >>",
      "<< /Length " + std::to_string(content1.size()) + " >>\nstream\n" + content1 +
          "endstream",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 500 700]"
      " /Resources << >> /Contents 6 0 R >>",
      "<< /Length " + std::to_string(content2.size()) + " >>\nstream\n" + content2 +
          "endstream",
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
  };
  write_binary_file(path, build_pdf(objects));
}

void write_blank_rotated_pdf(const fs::path& path) {
  const std::string content = "q\n1 1 1 rg 0 0 400 300 re f\nQ\n";
  const std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 300]"
      " /CropBox [20 30 380 270] /Rotate 90 /Contents 4 0 R >>",
      "<< /Length " + std::to_string(content.size()) + " >>\nstream\n" +
          content + "endstream",
  };
  write_binary_file(path, build_pdf(objects));
}

void write_red_blue_pdf(const fs::path& path) {
  const std::string content =
      "1 0 0 rg 0 200 300 200 re f\n"
      "0 0 1 rg 0 0 300 200 re f\n";
  const std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400]"
      " /Resources << >> /Contents 4 0 R >>",
      "<< /Length " + std::to_string(content.size()) + " >>\nstream\n" +
          content + "endstream",
  };
  write_binary_file(path, build_pdf(objects));
}

std::string png_top_red_bottom_blue() {
  return std::string(reinterpret_cast<const char*>(kTopRedBottomBluePng),
                     sizeof(kTopRedBottomBluePng));
}

std::string png_top_magenta_bottom_green() {
  return std::string(reinterpret_cast<const char*>(kTopMagentaBottomGreenPng),
                     sizeof(kTopMagentaBottomGreenPng));
}

void expect_asset_matches_file(const fs::path& db_path, const std::string& asset_id,
                               const fs::path& source_path) {
  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open_v2(db_path.string().c_str(), &db, SQLITE_OPEN_READONLY, nullptr),
            SQLITE_OK);
  sqlite3_stmt* stmt = nullptr;
  ASSERT_EQ(sqlite3_prepare_v2(db, "SELECT rowid, size FROM assets WHERE id=?;", -1,
                               &stmt, nullptr),
            SQLITE_OK);
  sqlite3_bind_text(stmt, 1, asset_id.c_str(), -1, SQLITE_TRANSIENT);
  ASSERT_EQ(sqlite3_step(stmt), SQLITE_ROW);
  const sqlite3_int64 rowid = sqlite3_column_int64(stmt, 0);
  const sqlite3_int64 stored_size = sqlite3_column_int64(stmt, 1);
  sqlite3_finalize(stmt);

  std::error_code ec;
  const auto source_size = fs::file_size(source_path, ec);
  ASSERT_FALSE(ec);
  EXPECT_EQ(static_cast<int64_t>(source_size), stored_size);

  sqlite3_blob* blob = nullptr;
  ASSERT_EQ(sqlite3_blob_open(db, "main", "assets", "bytes", rowid, 0, &blob), SQLITE_OK);
  EXPECT_EQ(sqlite3_blob_bytes(blob), stored_size);
  std::ifstream in(source_path, std::ios::binary);
  ASSERT_TRUE(in);
  std::vector<char> stored(256 * 1024);
  std::vector<char> expected(256 * 1024);
  int64_t offset = 0;
  while (offset < stored_size) {
    const int chunk = static_cast<int>(
        std::min<int64_t>(static_cast<int64_t>(stored.size()), stored_size - offset));
    ASSERT_EQ(sqlite3_blob_read(blob, stored.data(), chunk, static_cast<int>(offset)),
              SQLITE_OK);
    in.read(expected.data(), chunk);
    ASSERT_EQ(in.gcount(), static_cast<std::streamsize>(chunk));
    ASSERT_EQ(std::memcmp(stored.data(), expected.data(), chunk), 0)
        << "asset bytes differ at offset " << offset;
    offset += chunk;
  }
  EXPECT_EQ(in.peek(), std::char_traits<char>::eof());
  sqlite3_blob_close(blob);
  sqlite3_close(db);
}

void set_asset_size_metadata(const fs::path& db_path, const std::string& asset_id,
                             int64_t size) {
  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open_v2(db_path.string().c_str(), &db, SQLITE_OPEN_READWRITE, nullptr),
            SQLITE_OK);
  sqlite3_stmt* stmt = nullptr;
  ASSERT_EQ(sqlite3_prepare_v2(db, "UPDATE assets SET size=? WHERE id=?;", -1, &stmt,
                               nullptr),
            SQLITE_OK);
  sqlite3_bind_int64(stmt, 1, size);
  sqlite3_bind_text(stmt, 2, asset_id.c_str(), -1, SQLITE_TRANSIENT);
  ASSERT_EQ(sqlite3_step(stmt), SQLITE_DONE);
  sqlite3_finalize(stmt);
  sqlite3_close(db);
}

void modify_book_json(const fs::path& db_path,
                      const std::function<void(json&)>& mutate) {
  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open_v2(db_path.string().c_str(), &db, SQLITE_OPEN_READWRITE, nullptr),
            SQLITE_OK);
  json book;
  {
    sqlite3_stmt* stmt = nullptr;
    ASSERT_EQ(sqlite3_prepare_v2(db, "SELECT book_json FROM document LIMIT 1;", -1, &stmt,
                                 nullptr),
              SQLITE_OK);
    ASSERT_EQ(sqlite3_step(stmt), SQLITE_ROW);
    const unsigned char* text = sqlite3_column_text(stmt, 0);
    const int bytes = sqlite3_column_bytes(stmt, 0);
    book = json::parse(std::string(reinterpret_cast<const char*>(text), bytes));
    sqlite3_finalize(stmt);
  }
  mutate(book);
  {
    sqlite3_stmt* stmt = nullptr;
    ASSERT_EQ(sqlite3_prepare_v2(db, "UPDATE document SET book_json=?;", -1, &stmt, nullptr),
              SQLITE_OK);
    const std::string text = book.dump();
    sqlite3_bind_text(stmt, 1, text.c_str(), static_cast<int>(text.size()), SQLITE_TRANSIENT);
    ASSERT_EQ(sqlite3_step(stmt), SQLITE_DONE);
    sqlite3_finalize(stmt);
  }
  sqlite3_close(db);
}

void expect_blob_matches_file(const fs::path& workspace_root,
                              const std::string& sha256,
                              const fs::path& source_path) {
  ASSERT_EQ(sha256.size(), 64u);
  const fs::path blob_path = workspace_root / "blobs" / sha256.substr(0, 2) / sha256;
  ASSERT_TRUE(fs::exists(blob_path)) << blob_path;

  std::error_code ec;
  const auto source_size = fs::file_size(source_path, ec);
  ASSERT_FALSE(ec);
  const auto blob_size = fs::file_size(blob_path, ec);
  ASSERT_FALSE(ec);
  EXPECT_EQ(source_size, blob_size);

  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open_v2((workspace_root / "workspace.sqlite").string().c_str(),
                            &db, SQLITE_OPEN_READONLY, nullptr),
            SQLITE_OK);
  sqlite3_stmt* stmt = nullptr;
  ASSERT_EQ(sqlite3_prepare_v2(db, "SELECT size FROM blobs WHERE sha256=?;", -1,
                               &stmt, nullptr),
            SQLITE_OK);
  sqlite3_bind_text(stmt, 1, sha256.c_str(), -1, SQLITE_TRANSIENT);
  ASSERT_EQ(sqlite3_step(stmt), SQLITE_ROW);
  EXPECT_EQ(sqlite3_column_int64(stmt, 0), static_cast<sqlite3_int64>(source_size));
  sqlite3_finalize(stmt);
  sqlite3_close(db);

  std::ifstream left(blob_path, std::ios::binary);
  std::ifstream right(source_path, std::ios::binary);
  ASSERT_TRUE(left);
  ASSERT_TRUE(right);
  std::vector<char> lb(256 * 1024), rb(256 * 1024);
  int64_t offset = 0;
  while (left && right) {
    left.read(lb.data(), static_cast<std::streamsize>(lb.size()));
    right.read(rb.data(), static_cast<std::streamsize>(rb.size()));
    const auto ln = left.gcount();
    ASSERT_EQ(ln, right.gcount());
    if (ln > 0) {
      ASSERT_EQ(std::memcmp(lb.data(), rb.data(), static_cast<size_t>(ln)), 0)
          << "blob bytes differ at offset " << offset;
      offset += static_cast<int64_t>(ln);
    }
  }
  EXPECT_EQ(offset, static_cast<int64_t>(source_size));
}

void set_blob_size_metadata(const fs::path& workspace_root,
                            const std::string& sha256, int64_t size) {
  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open_v2((workspace_root / "workspace.sqlite").string().c_str(),
                            &db, SQLITE_OPEN_READWRITE, nullptr),
            SQLITE_OK);
  sqlite3_stmt* stmt = nullptr;
  ASSERT_EQ(sqlite3_prepare_v2(db, "UPDATE blobs SET size=? WHERE sha256=?;", -1,
                               &stmt, nullptr),
            SQLITE_OK);
  sqlite3_bind_int64(stmt, 1, size);
  sqlite3_bind_text(stmt, 2, sha256.c_str(), -1, SQLITE_TRANSIENT);
  ASSERT_EQ(sqlite3_step(stmt), SQLITE_DONE);
  EXPECT_EQ(sqlite3_changes(db), 1);
  sqlite3_finalize(stmt);
  sqlite3_close(db);
}

void exec_workspace_sql(const fs::path& workspace_root, const std::string& sql) {
  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open((workspace_root / "workspace.sqlite").string().c_str(), &db),
            SQLITE_OK);
  char* error = nullptr;
  const int rc = sqlite3_exec(db, sql.c_str(), nullptr, nullptr, &error);
  const std::string message = error ? error : "";
  sqlite3_free(error);
  sqlite3_close(db);
  ASSERT_EQ(rc, SQLITE_OK) << message;
}

void set_book_metadata(const fs::path& workspace_root,
                       const std::string& doc_id,
                       const std::string& original_title,
                       const std::string& author,
                       int64_t page_count) {
  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open_v2((workspace_root / "workspace.sqlite").string().c_str(),
                            &db, SQLITE_OPEN_READWRITE, nullptr),
            SQLITE_OK);
  sqlite3_stmt* stmt = nullptr;
  if (page_count >= 0) {
    ASSERT_EQ(sqlite3_prepare_v2(
                  db,
                  "UPDATE documents SET original_title=?, author=?, page_count=? "
                  "WHERE id=?;",
                  -1, &stmt, nullptr),
              SQLITE_OK);
    sqlite3_bind_text(stmt, 1, original_title.data(),
                      static_cast<int>(original_title.size()), SQLITE_TRANSIENT);
    sqlite3_bind_text(stmt, 2, author.data(),
                      static_cast<int>(author.size()), SQLITE_TRANSIENT);
    sqlite3_bind_int64(stmt, 3, page_count);
    sqlite3_bind_text(stmt, 4, doc_id.c_str(), -1, SQLITE_TRANSIENT);
  } else {
    ASSERT_EQ(sqlite3_prepare_v2(
                  db,
                  "UPDATE documents SET original_title=?, author=? WHERE id=?;",
                  -1, &stmt, nullptr),
              SQLITE_OK);
    sqlite3_bind_text(stmt, 1, original_title.data(),
                      static_cast<int>(original_title.size()), SQLITE_TRANSIENT);
    sqlite3_bind_text(stmt, 2, author.data(),
                      static_cast<int>(author.size()), SQLITE_TRANSIENT);
    sqlite3_bind_text(stmt, 3, doc_id.c_str(), -1, SQLITE_TRANSIENT);
  }
  ASSERT_EQ(sqlite3_step(stmt), SQLITE_DONE);
  EXPECT_EQ(sqlite3_changes(db), 1);
  sqlite3_finalize(stmt);
  sqlite3_close(db);
}

void set_book_page_text(const fs::path& workspace_root,
                        const std::string& doc_id,
                        int page_index,
                        const std::string& text) {
  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open_v2((workspace_root / "workspace.sqlite").string().c_str(),
                            &db, SQLITE_OPEN_READWRITE, nullptr),
            SQLITE_OK);
  sqlite3_stmt* stmt = nullptr;
  ASSERT_EQ(sqlite3_prepare_v2(
                db,
                "INSERT INTO book_page_texts(document_id, page_index, text_content) "
                "VALUES(?, ?, ?) "
                "ON CONFLICT(document_id, page_index) DO UPDATE SET "
                "text_content=excluded.text_content;",
                -1, &stmt, nullptr),
            SQLITE_OK);
  sqlite3_bind_text(stmt, 1, doc_id.c_str(), -1, SQLITE_TRANSIENT);
  sqlite3_bind_int(stmt, 2, page_index);
  sqlite3_bind_text(stmt, 3, text.data(), static_cast<int>(text.size()),
                    SQLITE_TRANSIENT);
  ASSERT_EQ(sqlite3_step(stmt), SQLITE_DONE);
  sqlite3_finalize(stmt);
  sqlite3_close(db);
}

std::string fixture_path(const std::string& name) {
  return std::string(MEOWO_TEST_FIXTURES_DIR) + "/" + name;
}

#ifdef MEOWO_HAS_MUPDF
RgbImage render_pdf_page(const fs::path& path, int page_index) {
  RgbImage out;
  fz_context* ctx = fz_new_context(nullptr, nullptr, FZ_STORE_DEFAULT);
  if (!ctx) throw std::runtime_error("fz_new_context failed");
  fz_register_document_handlers(ctx);
  fz_document* doc = nullptr;
  fz_page* page = nullptr;
  fz_pixmap* pix = nullptr;
  fz_var(doc);
  fz_var(page);
  fz_var(pix);
  fz_try(ctx) {
    doc = fz_open_document(ctx, path.string().c_str());
    if (!doc) fz_throw(ctx, FZ_ERROR_ARGUMENT, "open failed");
    page = fz_load_page(ctx, doc, page_index);
    if (!page) fz_throw(ctx, FZ_ERROR_ARGUMENT, "load page failed");
    pix = fz_new_pixmap_from_page(ctx, page, fz_identity, fz_device_rgb(ctx), 0);
    if (!pix) fz_throw(ctx, FZ_ERROR_ARGUMENT, "render failed");
    out.width = pix->w;
    out.height = pix->h;
    out.rgb.resize(static_cast<size_t>(pix->w) * pix->h * 3);
    for (int y = 0; y < pix->h; ++y) {
      const unsigned char* row = pix->samples + y * pix->stride;
      std::memcpy(out.rgb.data() + static_cast<size_t>(y) * pix->w * 3, row,
                  static_cast<size_t>(pix->w) * 3);
    }
  }
  fz_always(ctx) {
    if (pix) fz_drop_pixmap(ctx, pix);
    if (page) fz_drop_page(ctx, page);
  }
  fz_catch(ctx) {
    if (doc) fz_drop_document(ctx, doc);
    const std::string message = fz_caught_message(ctx);
    fz_drop_context(ctx);
    throw std::runtime_error(message);
  }
  fz_drop_document(ctx, doc);
  fz_drop_context(ctx);
  return out;
}

std::string pdf_page_text(const fs::path& path, int page_index) {
  fz_context* ctx = fz_new_context(nullptr, nullptr, FZ_STORE_DEFAULT);
  if (!ctx) throw std::runtime_error("fz_new_context failed");
  fz_register_document_handlers(ctx);
  fz_document* doc = nullptr;
  fz_page* page = nullptr;
  fz_stext_page* stext = nullptr;
  fz_buffer* buffer = nullptr;
  fz_var(doc);
  fz_var(page);
  fz_var(stext);
  fz_var(buffer);
  std::string result;
  fz_try(ctx) {
    doc = fz_open_document(ctx, path.string().c_str());
    if (!doc) fz_throw(ctx, FZ_ERROR_ARGUMENT, "open failed");
    page = fz_load_page(ctx, doc, page_index);
    if (!page) fz_throw(ctx, FZ_ERROR_ARGUMENT, "load page failed");
    stext = fz_new_stext_page_from_page(ctx, page, nullptr);
    buffer = fz_new_buffer_from_stext_page(ctx, stext);
    if (buffer) {
      unsigned char* data = nullptr;
      const size_t size = fz_buffer_storage(ctx, buffer, &data);
      result.assign(reinterpret_cast<const char*>(data), size);
    }
  }
  fz_always(ctx) {
    if (buffer) fz_drop_buffer(ctx, buffer);
    if (stext) fz_drop_stext_page(ctx, stext);
    if (page) fz_drop_page(ctx, page);
  }
  fz_catch(ctx) {
    if (doc) fz_drop_document(ctx, doc);
    const std::string message = fz_caught_message(ctx);
    fz_drop_context(ctx);
    throw std::runtime_error(message);
  }
  fz_drop_document(ctx, doc);
  fz_drop_context(ctx);
  return result;
}

void write_encrypted_pdf(const fs::path& source, const fs::path& target,
                         const std::string& password) {
  fz_context* ctx = fz_new_context(nullptr, nullptr, FZ_STORE_DEFAULT);
  if (!ctx) throw std::runtime_error("fz_new_context failed");
  fz_register_document_handlers(ctx);
  pdf_document* doc = nullptr;
  fz_var(doc);
  fz_try(ctx) {
    doc = pdf_open_document(ctx, source.string().c_str());
    if (!doc) fz_throw(ctx, FZ_ERROR_ARGUMENT, "open failed");
    pdf_write_options options = pdf_default_write_options;
    options.do_encrypt = PDF_ENCRYPT_AES_256;
    std::snprintf(options.upwd_utf8, sizeof(options.upwd_utf8), "%s",
                  password.c_str());
    std::snprintf(options.opwd_utf8, sizeof(options.opwd_utf8), "%s",
                  password.c_str());
    pdf_save_document(ctx, doc, target.string().c_str(), &options);
  }
  fz_always(ctx) {
    if (doc) pdf_drop_document(ctx, doc);
  }
  fz_catch(ctx) {
    const std::string message = fz_caught_message(ctx);
    fz_drop_context(ctx);
    throw std::runtime_error(message);
  }
  fz_drop_context(ctx);
}

void write_owner_locked_pdf(const fs::path& source, const fs::path& target,
                            const std::string& owner_password) {
  fz_context* ctx = fz_new_context(nullptr, nullptr, FZ_STORE_DEFAULT);
  if (!ctx) throw std::runtime_error("fz_new_context failed");
  fz_register_document_handlers(ctx);
  pdf_document* doc = nullptr;
  fz_var(doc);
  fz_try(ctx) {
    doc = pdf_open_document(ctx, source.string().c_str());
    if (!doc) fz_throw(ctx, FZ_ERROR_ARGUMENT, "open failed");
    pdf_write_options options = pdf_default_write_options;
    options.do_encrypt = PDF_ENCRYPT_AES_256;
    options.upwd_utf8[0] = '\0';  // Empty user open password
    std::snprintf(options.opwd_utf8, sizeof(options.opwd_utf8), "%s",
                  owner_password.c_str());
    pdf_save_document(ctx, doc, target.string().c_str(), &options);
  }
  fz_always(ctx) {
    if (doc) pdf_drop_document(ctx, doc);
  }
  fz_catch(ctx) {
    const std::string message = fz_caught_message(ctx);
    fz_drop_context(ctx);
    throw std::runtime_error(message);
  }
  fz_drop_context(ctx);
}

std::string pdf_page_content(const fs::path& path, int page_index) {
  fz_context* ctx = fz_new_context(nullptr, nullptr, FZ_STORE_DEFAULT);
  if (!ctx) throw std::runtime_error("fz_new_context failed");
  fz_register_document_handlers(ctx);
  pdf_document* pdf = nullptr;
  pdf_obj* page_obj = nullptr;
  pdf_obj* contents = nullptr;
  fz_buffer* buffer = nullptr;
  std::string result;
  fz_var(pdf);
  fz_var(page_obj);
  fz_var(contents);
  fz_var(buffer);
  fz_try(ctx) {
    pdf = pdf_open_document(ctx, path.string().c_str());
    if (!pdf) fz_throw(ctx, FZ_ERROR_ARGUMENT, "open failed");
    page_obj = pdf_lookup_page_obj(ctx, pdf, page_index);
    contents = pdf_dict_get(ctx, page_obj, PDF_NAME(Contents));
    if (contents && pdf_is_array(ctx, contents)) contents = pdf_array_get(ctx, contents, 0);
    if (!contents) fz_throw(ctx, FZ_ERROR_ARGUMENT, "no contents");
    buffer = pdf_load_stream(ctx, contents);
    unsigned char* data = nullptr;
    const size_t size = fz_buffer_storage(ctx, buffer, &data);
    result.assign(reinterpret_cast<const char*>(data), size);
  }
  fz_always(ctx) {
    if (buffer) fz_drop_buffer(ctx, buffer);
    if (pdf) pdf_drop_document(ctx, pdf);
  }
  fz_catch(ctx) {
    const std::string message = fz_caught_message(ctx);
    fz_drop_context(ctx);
    throw std::runtime_error(message);
  }
  fz_drop_context(ctx);
  return result;
}
#endif

}  // namespace meowo_test
