#include "helpers.h"

#include "mupdf_import.h"

#include <cstdio>
#include <fstream>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

#ifdef MEOWO_HAS_MUPDF
#include <mupdf/fitz.h>
#include <mupdf/pdf.h>
#endif

namespace fs = std::filesystem;
using namespace meowo_test;

#ifdef MEOWO_HAS_MUPDF

namespace {

std::string build_pdf_bytes(const std::vector<std::string>& objects,
                            const std::string& info_ref = {}) {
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
         " /Root 1 0 R";
  if (!info_ref.empty()) pdf += " /Info " + info_ref;
  pdf += " >>\nstartxref\n" + std::to_string(xref) + "\n%%EOF\n";
  return pdf;
}

std::string utf16be_hex_for_codepoint(unsigned int codepoint, size_t count) {
  char buffer[8];
  std::snprintf(buffer, sizeof(buffer), "%04X", codepoint);
  std::string out = "FEFF";
  for (size_t i = 0; i < count; ++i) out += buffer;
  return out;
}

std::string long_metadata_pdf_bytes() {
  const std::string content = "0 0 1 rg 20 20 100 100 re f\n";
  // 200 CJK characters => 600 UTF-8 bytes, past the old 512-byte stack buffer.
  const std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
      "/Resources << >> /Contents 4 0 R >>",
      "<< /Length " + std::to_string(content.size()) + " >>\nstream\n" +
          content + "endstream",
      "<< /Title <" + utf16be_hex_for_codepoint(0x4E2D, 200) + "> "
      "/Author <" + utf16be_hex_for_codepoint(0x4F5C, 200) + "> >>",
  };
  return build_pdf_bytes(objects, "5 0 R");
}

void write_owner_only_encrypted_pdf(const fs::path& source, const fs::path& target,
                                     const std::string& owner_password) {
  fz_context* ctx = fz_new_context(nullptr, nullptr, FZ_STORE_DEFAULT);
  if (!ctx) throw std::runtime_error("fz_new_context failed");
  fz_register_document_handlers(ctx);
  pdf_document* doc = nullptr;
  fz_var(doc);
  std::string error_text;
  fz_try(ctx) {
    doc = pdf_open_document(ctx, source.string().c_str());
    if (!doc) fz_throw(ctx, FZ_ERROR_ARGUMENT, "open failed");
    pdf_write_options options = pdf_default_write_options;
    options.do_encrypt = PDF_ENCRYPT_AES_256;
    std::snprintf(options.upwd_utf8, sizeof(options.upwd_utf8), "%s", "");
    std::snprintf(options.opwd_utf8, sizeof(options.opwd_utf8), "%s",
                  owner_password.c_str());
    pdf_save_document(ctx, doc, target.string().c_str(), &options);
  }
  fz_always(ctx) {
    if (doc) pdf_drop_document(ctx, doc);
  }
  fz_catch(ctx) {
    const char* message = fz_caught_message(ctx);
    if (message) error_text = message;
  }
  fz_drop_context(ctx);
  if (!error_text.empty()) throw std::runtime_error(error_text);
}

}  // namespace

TEST(MupdfImport, ReadsLongUtf8MetadataWithoutSplittingCodepoints) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp / "long_metadata.pdf";
  write_binary_file(pdf, long_metadata_pdf_bytes());

  const json probe =
      core.call({{"op", "probe_book"}, {"sourcePath", pdf.string()}});
  EXPECT_EQ(probe["pageCount"], 1);
  EXPECT_EQ(probe["encrypted"], false);
  std::string expected_title;
  std::string expected_author;
  for (int i = 0; i < 200; ++i) {
    expected_title += "\xE4\xB8\xAD";
    expected_author += "\xE4\xBD\x9C";
  }
  EXPECT_EQ(probe["title"].get<std::string>(), expected_title);
  EXPECT_EQ(probe["author"].get<std::string>(), expected_author);
  EXPECT_NO_THROW((void)probe.dump());

  const json imported =
      core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}});
  const json opened =
      core.call({{"op", "open_document"}, {"id", imported["id"]}});
  EXPECT_EQ(opened["document"]["book"]["title"].get<std::string>(),
            expected_title);
  EXPECT_EQ(opened["document"]["book"]["author"].get<std::string>(),
            expected_author);
  EXPECT_NO_THROW((void)opened.dump());
  const json listed = core.call({{"op", "list_documents"}});
  ASSERT_EQ(listed["items"].size(), 1u);
}

TEST(MupdfImport, OwnerOnlyEncryptedPdfOpensFreelyWithLazyAndVectorSupport) {
  TempDir temp;
  Core core(temp.path);
  const fs::path plain = temp / "plain.pdf";
  const fs::path owner_locked = temp / "owner_only.pdf";
  write_vector_pdf(plain);
  write_owner_only_encrypted_pdf(plain, owner_locked, "owner-secret");

  // Owner-only permission-locked PDFs (empty user open password) authenticate
  // automatically in MuPDF and unlock full lazy rendering, outline/text reader
  // tools, SVG vector pages, and vector PDF export.
  const json probe =
      core.call({{"op", "probe_book"}, {"sourcePath", owner_locked.string()}});
  EXPECT_EQ(probe["encrypted"], false);
  EXPECT_EQ(probe["needsPassword"], false);
  EXPECT_EQ(probe["pageCount"], 2);

  const json imported =
      core.call({{"op", "import_book"}, {"sourcePath", owner_locked.string()}});
  const std::string id = imported["id"];
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const json& book = opened["document"]["book"];
  EXPECT_EQ(book["encrypted"], false);
  EXPECT_EQ(book["vector"], "svg");
  EXPECT_EQ(book["renderMode"], "native_lazy");

  const json rendered = core.call({{"op", "render_book_pages_svg"},
                                   {"documentId", id},
                                   {"pageIndexes", json::array({0})}});
  ASSERT_EQ(rendered["pages"].size(), 1u);
  EXPECT_TRUE(rendered["failures"].empty());

  const auto svg_pages =
      meowo::render_pdf_pages_svg_from_path(owner_locked.string(), {0});
  ASSERT_EQ(svg_pages.size(), 1u);
  EXPECT_TRUE(svg_pages[0].ok);

  const fs::path target = temp / "owner-only-out.pdf";
  const json exported = core.call({{"op", "export_pdf"},
                                   {"documentId", id},
                                   {"targetPath", target.string()},
                                   {"pageIndexes", json::array({0})}});
  ASSERT_EQ(exported["vectorPages"].size(), 1u);
  EXPECT_TRUE(exported["fallbackPages"].empty());
  EXPECT_TRUE(fs::exists(target));
}

TEST(MupdfImport, RendersIntoUnicodeOutputDirectory) {
  TempDir temp;
  const fs::path source = temp / "向量 源文件.pdf";
  write_vector_pdf(source);
  const fs::path output_dir = temp / "输出 目录";
  fs::create_directories(output_dir);
  const fs::path progress = temp / "进度 进度.json";

  const meowo::MuPdfResult result =
      meowo::render_with_mupdf(source.string(), output_dir.string(), "", 0,
                               progress.string());
  ASSERT_TRUE(result.ok) << result.error;
  EXPECT_EQ(result.pageCount, 2);
  ASSERT_EQ(result.pages.size(), 2u);
  EXPECT_TRUE(fs::exists(output_dir / "page-0001.png"));
  EXPECT_TRUE(fs::exists(output_dir / "page-0002.png"));
  EXPECT_TRUE(fs::exists(output_dir / "page-0001.txt"));
  EXPECT_TRUE(fs::exists(progress));
}

#endif
