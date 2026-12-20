#include "helpers.h"
#include "common/util.h"
#include "mupdf_reader.h"

#include <sqlite3.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <limits>
#include <optional>
#include <set>
#include <string>
#include <thread>
#include <utility>
#include <vector>

namespace fs = std::filesystem;
using namespace meowo_test;

#ifdef MEOWO_HAS_MUPDF

namespace {

std::string pdf_stream(const std::string& content) {
  return "<< /Length " + std::to_string(content.size()) + " >>\nstream\n" +
         content + "\nendstream";
}

std::string build_pdf(const std::vector<std::string>& objects) {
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

void write_pdf(const fs::path& path, const std::vector<std::string>& objects) {
  write_binary_file(path, build_pdf(objects));
}

void write_outline_pdf(const fs::path& path) {
  const std::string long_title(1500, 'x');
  const std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R /Outlines 9 0 R >>",
      "<< /Type /Pages /Kids [3 0 R 5 0 R 7 0 R] /Count 3 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
      "/Resources << /Font << /F1 16 0 R >> >> /Contents 4 0 R >>",
      pdf_stream("BT /F1 12 Tf 30 360 Td (Page One) Tj ET"),
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
      "/Resources << /Font << /F1 16 0 R >> >> /Contents 6 0 R >>",
      pdf_stream("BT /F1 12 Tf 30 360 Td (Page Two) Tj ET"),
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
      "/Resources << /Font << /F1 16 0 R >> >> /Contents 8 0 R >>",
      pdf_stream("BT /F1 12 Tf 30 360 Td (Page Three) Tj ET"),
      "<< /Type /Outlines /First 10 0 R /Last 14 0 R /Count 5 >>",
      "<< /Title (Chapter One) /Parent 9 0 R /Next 11 0 R /First 15 0 R "
      "/Last 15 0 R /Count 2 /Dest [3 0 R /Fit] >>",
      "<< /Title <FEFF591690E894FE63A5> /Parent 9 0 R /Prev 10 0 R "
      "/Next 12 0 R /A << /S /URI /URI (https://example.com/book) >> >>",
      "<< /Title (No Target) /Parent 9 0 R /Prev 11 0 R /Next 13 0 R >>",
      "<< /Title (" + long_title + ") /Parent 9 0 R /Prev 12 0 R "
      "/Next 14 0 R >>",
      "<< /Title (Missing Dest) /Parent 9 0 R /Prev 13 0 R "
      "/A << /S /GoTo /D (missing-target) >> >>",
      "<< /Title <FEFF4E2D65875C0F8282> /Parent 10 0 R /First 17 0 R "
      "/Last 17 0 R /Count 1 /Dest [5 0 R /Fit] >>",
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
      "<< /Title <FEFF7EC68282> /Parent 15 0 R /Dest [7 0 R /Fit] >>",
  };
  write_pdf(path, objects);
}

void write_links_pdf(const fs::path& path) {
  const std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
      "/Resources << /Font << /F1 8 0 R >> >> /Contents 4 0 R "
      "/Annots [6 0 R 7 0 R] >>",
      pdf_stream("BT /F1 12 Tf 30 360 Td (Link Page) Tj ET"),
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
      "/Resources << /Font << /F1 8 0 R >> >> /Contents 9 0 R >>",
      "<< /Type /Annot /Subtype /Link /Rect [20 30 120 60] "
      "/Border [0 0 0] /A << /S /URI /URI (https://example.com/page) >> >>",
      "<< /Type /Annot /Subtype /Link /Rect [150 200 250 230] "
      "/Border [0 0 0] /Dest [5 0 R /Fit] >>",
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
      pdf_stream("BT /F1 12 Tf 30 360 Td (Second Page) Tj ET"),
  };
  write_pdf(path, objects);
}

void write_deep_outline_pdf(const fs::path& path, int levels) {
  std::vector<std::string> objects;
  objects.push_back("<< /Type /Catalog /Pages 2 0 R /Outlines 6 0 R >>");
  objects.push_back("<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
  objects.push_back("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
                    "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>");
  objects.push_back(pdf_stream("BT /F1 12 Tf 30 360 Td (Deep) Tj ET"));
  objects.push_back("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>");
  objects.push_back("<< /Type /Outlines /First 7 0 R /Last 7 0 R /Count " +
                    std::to_string(levels) + " >>");
  for (int i = 0; i < levels; ++i) {
    const int parent = i == 0 ? 6 : 6 + i;
    std::string body = "<< /Title (D" + std::to_string(i) + ") /Parent " +
                       std::to_string(parent) + " 0 R";
    if (i + 1 < levels) {
      const int child = 8 + i;
      body += " /First " + std::to_string(child) + " 0 R /Last " +
              std::to_string(child) + " 0 R /Count 1";
    }
    body += " >>";
    objects.push_back(body);
  }
  write_pdf(path, objects);
}

void write_wide_outline_pdf(const fs::path& path, int nodes) {
  std::vector<std::string> objects;
  objects.push_back("<< /Type /Catalog /Pages 2 0 R /Outlines 6 0 R >>");
  objects.push_back("<< /Type /Pages /Kids [3 0 R] /Count 1 >>");
  objects.push_back("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
                    "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>");
  objects.push_back(pdf_stream("BT /F1 12 Tf 30 360 Td (Wide) Tj ET"));
  objects.push_back("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>");
  const std::string last_object = std::to_string(6 + nodes) + " 0 R";
  objects.push_back("<< /Type /Outlines /First 7 0 R /Last " + last_object +
                    " /Count " + std::to_string(nodes) + " >>");
  for (int i = 0; i < nodes; ++i) {
    std::string body = "<< /Title (N" + std::to_string(i) + ") /Parent 6 0 R";
    if (i > 0) {
      body += " /Prev " + std::to_string(6 + i) + " 0 R";
    }
    if (i + 1 < nodes) {
      body += " /Next " + std::to_string(8 + i) + " 0 R";
    }
    body += " >>";
    objects.push_back(body);
  }
  write_pdf(path, objects);
}

void write_search_pdf(const fs::path& path) {
  const std::string cmap =
      "/CIDInit /ProcSet findresource begin\n"
      "12 dict begin\n"
      "begincmap\n"
      "/CIDSystemInfo << /Registry (Adobe) /Ordering (UCS) /Supplement 0 >> def\n"
      "/CMapName /Adobe-Identity-UCS def\n"
      "/CMapType 2 def\n"
      "1 begincodespacerange\n"
      "<00> <FF>\n"
      "endcodespacerange\n"
      "4 beginbfchar\n"
      "<48> <FF28>\n"
      "<65> <FF45>\n"
      "<6C> <FF4C>\n"
      "<6F> <FF4F>\n"
      "endbfchar\n"
      "endcmap\n"
      "CMapName currentdict /CMap defineresource pop\n"
      "end\n"
      "end\n";
  const std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 500] "
      "/Resources << /Font << /F1 8 0 R >> >> /Contents 4 0 R >>",
      pdf_stream("BT /F1 16 Tf 40 360 Td (Hello) Tj ET\n"
                 "BT /F1 16 Tf 40 330 Td (World) Tj ET"),
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 500] "
      "/Resources << /Font << /F2 9 0 R >> >> /Contents 6 0 R >>",
      pdf_stream("BT /F2 16 Tf 40 360 Td (Hello) Tj ET"),
      pdf_stream(cmap),
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica "
      "/ToUnicode 7 0 R >>",
  };
  write_pdf(path, objects);
}

void write_many_matches_pdf(const fs::path& path, int count) {
  std::string line;
  for (int i = 0; i < count; ++i) line += "alpha ";
  const std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 400] "
      "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>",
      pdf_stream("BT /F1 10 Tf 20 380 Td (" + line + ") Tj ET"),
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
  };
  write_pdf(path, objects);
}

std::string hex4(uint32_t value) {
  char buffer[8];
  std::snprintf(buffer, sizeof(buffer), "%04X", value);
  return buffer;
}

std::string ascii_utf16hex(const std::string& ascii) {
  std::string out;
  for (const unsigned char c : ascii) out += hex4(c);
  return out;
}

std::string repeat_utf16hex(uint32_t codepoint, size_t count) {
  std::string out;
  const std::string unit = hex4(codepoint);
  out.reserve(unit.size() * count);
  for (size_t i = 0; i < count; ++i) out += unit;
  return out;
}

std::string repeat_utf8(const std::string& scalar, size_t count) {
  std::string out;
  out.reserve(scalar.size() * count);
  for (size_t i = 0; i < count; ++i) out += scalar;
  return out;
}

void write_utf8_outline_pdf(const fs::path& path) {
  const std::string title_hex = "FEFF" + repeat_utf16hex(0x4E2D, 500);
  const std::string uri_hex =
      "FEFF" + ascii_utf16hex("https://example.com/") +
      repeat_utf16hex(0x4E2D, 700);
  const std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R /Outlines 4 0 R >>",
      "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
      "/Resources << >> /Contents 5 0 R >>",
      "<< /Type /Outlines /First 6 0 R /Last 7 0 R /Count 2 >>",
      pdf_stream("q\nQ\n"),
      "<< /Title <" + title_hex + "> /Parent 4 0 R /Next 7 0 R >>",
      "<< /Title (Long Uri) /Parent 4 0 R /Prev 6 0 R "
      "/A << /S /URI /URI <" + uri_hex + "> >> >>",
  };
  write_pdf(path, objects);
}

void write_userunit_pdf(const fs::path& path) {
  const std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 200 300] /UserUnit 2 "
      "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>",
      pdf_stream("BT /F1 10 Tf 20 250 Td (UUText) Tj ET"),
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
  };
  write_pdf(path, objects);
}

void write_rotated_links_pdf(const fs::path& path) {
  const std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 400 300] "
      "/CropBox [20 30 380 270] /Rotate 90 "
      "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R "
      "/Annots [6 0 R 7 0 R] >>",
      pdf_stream("BT /F1 12 Tf 40 120 Td (Rot) Tj ET"),
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
      "<< /Type /Annot /Subtype /Link /Rect [50 100 150 130] "
      "/Border [0 0 0] /A << /S /URI /URI (https://example.com/rotated) >> >>",
      "<< /Type /Annot /Subtype /Link /Rect [200 150 300 180] "
      "/Border [0 0 0] /Dest [3 0 R /Fit] >>",
  };
  write_pdf(path, objects);
}

void write_simple_text_pdf(const fs::path& path) {
  const std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
      "/Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>",
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
      pdf_stream("BT /F1 24 Tf 40 330 Td (Hello Reader) Tj ET"),
  };
  write_pdf(path, objects);
}

void write_cyclic_outline_pdf(const fs::path& path) {
  const std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R /Outlines 6 0 R >>",
      "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
      "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>",
      pdf_stream("q\nQ\n"),
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
      "<< /Type /Outlines /First 7 0 R /Last 7 0 R /Count 1 >>",
      "<< /Title (Loop A) /Parent 6 0 R /First 8 0 R /Last 8 0 R /Count 1 "
      "/Dest [3 0 R /Fit] >>",
      "<< /Title (Loop B) /Parent 7 0 R /First 7 0 R /Last 7 0 R /Count 1 "
      "/Dest [3 0 R /Fit] >>",
  };
  write_pdf(path, objects);
}

std::string build_single_page_pdf(const std::string& content) {
  const std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
      "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>",
      pdf_stream(content),
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
  };
  return build_pdf(objects);
}

std::string build_many_links_pdf(int count, const std::string& uri,
                                 const std::string& text = "Budget") {
  std::string annots = "[";
  for (int i = 0; i < count; ++i) {
    if (i > 0) annots += " ";
    annots += std::to_string(6 + i) + " 0 R";
  }
  annots += "]";
  std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
      "/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R "
      "/Annots " + annots + " >>",
      pdf_stream("BT /F1 12 Tf 30 360 Td (" + text + ") Tj ET"),
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
  };
  objects.reserve(objects.size() + static_cast<size_t>(count));
  for (int i = 0; i < count; ++i) {
    objects.push_back(
        "<< /Type /Annot /Subtype /Link /Rect [10 10 30 20] "
        "/Border [0 0 0] /A << /S /URI /URI (" +
        uri + ") >> >>");
  }
  return build_pdf(objects);
}

std::string build_multipage_text_pdf(int page_count, const std::string& text) {
  std::string kids = "[";
  for (int i = 0; i < page_count; ++i) {
    if (i > 0) kids += " ";
    kids += std::to_string(3 + i) + " 0 R";
  }
  kids += "]";
  const int content_object = 3 + page_count;
  const int font_object = content_object + 1;
  std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids " + kids + " /Count " +
          std::to_string(page_count) + " >>",
  };
  objects.reserve(static_cast<size_t>(page_count) + 4);
  for (int i = 0; i < page_count; ++i) {
    objects.push_back(
        "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
        "/Resources << /Font << /F1 " +
        std::to_string(font_object) + " 0 R >> >> /Contents " +
        std::to_string(content_object) + " 0 R >>");
  }
  objects.push_back(
      pdf_stream("BT /F1 12 Tf 30 360 Td (" + text + ") Tj ET"));
  objects.push_back("<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>");
  return build_pdf(objects);
}

std::string build_malformed_gstate_pdf() {
  std::string deep;
  deep.reserve(20000);
  for (int i = 0; i < 5000; ++i) deep += "q\n";
  for (int i = 0; i < 5000; ++i) deep += "Q\n";
  const std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
      "/Resources << /Font << /F1 7 0 R >> >> /Contents 4 0 R >>",
      pdf_stream("BT /F1 12 Tf 30 360 Td (Good Page) Tj ET"),
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
      "/Resources << /Font << /F1 7 0 R >> >> /Contents 6 0 R >>",
      pdf_stream(deep),
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
  };
  return build_pdf(objects);
}

void write_oversized_text_pdf(const fs::path& path) {
  std::string line;
  for (int i = 0; i < 220; ++i) line.push_back('x');
  std::string content;
  for (int i = 0; i < 100; ++i) {
    content += "BT /F1 4 Tf 20 " + std::to_string(780 - i * 7) + " Td (" +
               line + ") Tj ET\n";
  }
  const std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R >>",
      "<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 >>",
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800] "
      "/Resources << /Font << /F1 7 0 R >> >> /Contents 4 0 R >>",
      pdf_stream(content),
      "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
      "/Resources << /Font << /F1 7 0 R >> >> /Contents 6 0 R >>",
      pdf_stream("BT /F1 12 Tf 30 360 Td (Small Page Text) Tj ET"),
      "<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>",
  };
  write_pdf(path, objects);
}

void exec_sqlite(const fs::path& path, const std::function<void(sqlite3*)>& run) {
  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open_v2(path.string().c_str(), &db,
                            SQLITE_OPEN_READWRITE, nullptr),
            SQLITE_OK);
  run(db);
  sqlite3_close(db);
}

void set_last_opened(const fs::path& workspace_db, const std::string& id,
                     std::optional<int64_t> value) {
  exec_sqlite(workspace_db, [&](sqlite3* db) {
    sqlite3_stmt* stmt = nullptr;
    ASSERT_EQ(sqlite3_prepare_v2(db, "UPDATE documents SET last_opened=? WHERE id=?;",
                                 -1, &stmt, nullptr),
              SQLITE_OK);
    if (value) {
      sqlite3_bind_int64(stmt, 1, *value);
    } else {
      sqlite3_bind_null(stmt, 1);
    }
    sqlite3_bind_text(stmt, 2, id.c_str(), -1, SQLITE_TRANSIENT);
    ASSERT_EQ(sqlite3_step(stmt), SQLITE_DONE);
    sqlite3_finalize(stmt);
  });
}

void insert_settings(const fs::path& workspace_db,
                     const std::vector<std::pair<std::string, std::string>>& entries) {
  exec_sqlite(workspace_db, [&](sqlite3* db) {
    ASSERT_EQ(sqlite3_exec(db, "BEGIN IMMEDIATE;", nullptr, nullptr, nullptr),
              SQLITE_OK);
    sqlite3_stmt* stmt = nullptr;
    ASSERT_EQ(sqlite3_prepare_v2(
                  db,
                  "INSERT OR REPLACE INTO settings(key, value) VALUES(?, ?);",
                  -1, &stmt, nullptr),
              SQLITE_OK);
    for (const auto& entry : entries) {
      sqlite3_bind_text(stmt, 1, entry.first.c_str(), -1, SQLITE_TRANSIENT);
      sqlite3_bind_text(stmt, 2, entry.second.c_str(), -1, SQLITE_TRANSIENT);
      ASSERT_EQ(sqlite3_step(stmt), SQLITE_DONE);
      sqlite3_reset(stmt);
    }
    sqlite3_finalize(stmt);
    ASSERT_EQ(sqlite3_exec(db, "COMMIT;", nullptr, nullptr, nullptr), SQLITE_OK);
  });
}

void delete_asset_row(const fs::path& document_db, const std::string& asset_id) {
  exec_sqlite(document_db, [&](sqlite3* db) {
    sqlite3_stmt* stmt = nullptr;
    ASSERT_EQ(sqlite3_prepare_v2(db, "DELETE FROM assets WHERE id=?;", -1, &stmt,
                                 nullptr),
              SQLITE_OK);
    sqlite3_bind_text(stmt, 1, asset_id.c_str(), -1, SQLITE_TRANSIENT);
    ASSERT_EQ(sqlite3_step(stmt), SQLITE_DONE);
    EXPECT_EQ(sqlite3_changes(db), 1);
    sqlite3_finalize(stmt);
  });
}

void corrupt_asset_bytes(const fs::path& document_db, const std::string& asset_id) {
  exec_sqlite(document_db, [&](sqlite3* db) {
    sqlite3_stmt* stmt = nullptr;
    ASSERT_EQ(sqlite3_prepare_v2(db, "SELECT rowid, size FROM assets WHERE id=?;",
                                 -1, &stmt, nullptr),
              SQLITE_OK);
    sqlite3_bind_text(stmt, 1, asset_id.c_str(), -1, SQLITE_TRANSIENT);
    ASSERT_EQ(sqlite3_step(stmt), SQLITE_ROW);
    const sqlite3_int64 rowid = sqlite3_column_int64(stmt, 0);
    const sqlite3_int64 size = sqlite3_column_int64(stmt, 1);
    sqlite3_finalize(stmt);
    ASSERT_GT(size, 0);
    ASSERT_LE(size, 1024 * 1024);
    sqlite3_blob* blob = nullptr;
    ASSERT_EQ(sqlite3_blob_open(db, "main", "assets", "bytes", rowid, 1, &blob),
              SQLITE_OK);
    std::vector<unsigned char> bytes(static_cast<size_t>(size), 0);
    const char* marker = "NOT A PDF DOCUMENT";
    const size_t marker_len = std::strlen(marker);
    for (size_t i = 0; i < bytes.size(); ++i) {
      bytes[i] = static_cast<unsigned char>(marker[i % marker_len]);
    }
    ASSERT_EQ(sqlite3_blob_write(blob, bytes.data(), static_cast<int>(bytes.size()),
                                 0),
              SQLITE_OK);
    sqlite3_blob_close(blob);
  });
}

void replace_asset_bytes(const fs::path& document_db,
                         const std::string& asset_id,
                         const std::string& bytes) {
  exec_sqlite(document_db, [&](sqlite3* db) {
    sqlite3_stmt* stmt = nullptr;
    ASSERT_EQ(sqlite3_prepare_v2(db,
                                 "UPDATE assets SET size=?, bytes=? WHERE id=?;",
                                 -1, &stmt, nullptr),
              SQLITE_OK);
    sqlite3_bind_int64(stmt, 1, static_cast<sqlite3_int64>(bytes.size()));
    sqlite3_bind_blob(stmt, 2, bytes.data(), static_cast<int>(bytes.size()),
                      SQLITE_TRANSIENT);
    sqlite3_bind_text(stmt, 3, asset_id.c_str(), -1, SQLITE_TRANSIENT);
    ASSERT_EQ(sqlite3_step(stmt), SQLITE_DONE);
    EXPECT_EQ(sqlite3_changes(db), 1);
    sqlite3_finalize(stmt);
  });
}

void set_page_text_content(const fs::path& document_db,
                           const std::string& page_id,
                           const std::string& text) {
  exec_sqlite(document_db, [&](sqlite3* db) {
    sqlite3_stmt* stmt = nullptr;
    ASSERT_EQ(sqlite3_prepare_v2(
                  db, "UPDATE pages SET text_content=? WHERE id=?;", -1, &stmt,
                  nullptr),
              SQLITE_OK);
    sqlite3_bind_text(stmt, 1, text.data(), static_cast<int>(text.size()),
                      SQLITE_TRANSIENT);
    sqlite3_bind_text(stmt, 2, page_id.c_str(), -1, SQLITE_TRANSIENT);
    ASSERT_EQ(sqlite3_step(stmt), SQLITE_DONE);
    EXPECT_EQ(sqlite3_changes(db), 1);
    sqlite3_finalize(stmt);
  });
}

void set_page_source_index_int(const fs::path& document_db,
                               const std::string& page_id, int64_t value) {
  exec_sqlite(document_db, [&](sqlite3* db) {
    sqlite3_stmt* stmt = nullptr;
    ASSERT_EQ(sqlite3_prepare_v2(
                  db, "UPDATE pages SET source_index=? WHERE id=?;", -1, &stmt,
                  nullptr),
              SQLITE_OK);
    sqlite3_bind_int64(stmt, 1, value);
    sqlite3_bind_text(stmt, 2, page_id.c_str(), -1, SQLITE_TRANSIENT);
    ASSERT_EQ(sqlite3_step(stmt), SQLITE_DONE);
    EXPECT_EQ(sqlite3_changes(db), 1);
    sqlite3_finalize(stmt);
  });
}

void set_page_source_index_double(const fs::path& document_db,
                                  const std::string& page_id, double value) {
  exec_sqlite(document_db, [&](sqlite3* db) {
    sqlite3_stmt* stmt = nullptr;
    ASSERT_EQ(sqlite3_prepare_v2(
                  db, "UPDATE pages SET source_index=? WHERE id=?;", -1, &stmt,
                  nullptr),
              SQLITE_OK);
    sqlite3_bind_double(stmt, 1, value);
    sqlite3_bind_text(stmt, 2, page_id.c_str(), -1, SQLITE_TRANSIENT);
    ASSERT_EQ(sqlite3_step(stmt), SQLITE_DONE);
    EXPECT_EQ(sqlite3_changes(db), 1);
    sqlite3_finalize(stmt);
  });
}

void set_page_source_index_text(const fs::path& document_db,
                                const std::string& page_id,
                                const std::string& value) {
  exec_sqlite(document_db, [&](sqlite3* db) {
    sqlite3_stmt* stmt = nullptr;
    ASSERT_EQ(sqlite3_prepare_v2(
                  db, "UPDATE pages SET source_index=? WHERE id=?;", -1, &stmt,
                  nullptr),
              SQLITE_OK);
    sqlite3_bind_text(stmt, 1, value.c_str(), -1, SQLITE_TRANSIENT);
    sqlite3_bind_text(stmt, 2, page_id.c_str(), -1, SQLITE_TRANSIENT);
    ASSERT_EQ(sqlite3_step(stmt), SQLITE_DONE);
    EXPECT_EQ(sqlite3_changes(db), 1);
    sqlite3_finalize(stmt);
  });
}

size_t count_utf8_scalars(const std::string& text) {
  size_t count = 0;
  for (const unsigned char byte : text) {
    if ((byte & 0xC0u) != 0x80u) ++count;
  }
  return count;
}

std::vector<int> match_indexes(const json& result) {
  std::vector<int> indexes;
  for (const auto& match : result["matches"]) {
    indexes.push_back(match["index"].get<int>());
  }
  return indexes;
}

void expect_stored_match_shape(const json& result) {
  EXPECT_EQ(result["mode"], "stored_text");
  EXPECT_FALSE(result.contains("cancelled"));
  EXPECT_TRUE(result["matches"].is_array());
  EXPECT_TRUE(result["truncated"].is_boolean());
  for (const auto& match : result["matches"]) {
    EXPECT_TRUE(match["quads"].is_array());
    EXPECT_TRUE(match["quads"].empty());
    const std::string snippet = match["snippet"];
    EXPECT_TRUE(meowo::is_valid_utf8(snippet));
    EXPECT_FALSE(meowo::has_nul_byte(snippet));
    EXPECT_LE(count_utf8_scalars(snippet), 160u);
    EXPECT_LE(snippet.size(), 640u);
  }
}

struct StoredCancelProbe {
  meowo::StoredSearchCancelPhase phase = meowo::StoredSearchCancelPhase::kFold;
  size_t threshold = 0;
  bool triggered = false;
};

StoredCancelProbe* g_stored_cancel_probe = nullptr;

bool stored_cancel_test_hook(meowo::StoredSearchCancelPhase phase,
                             size_t progress) {
  StoredCancelProbe* probe = g_stored_cancel_probe;
  if (!probe || probe->phase != phase || progress < probe->threshold) {
    return false;
  }
  probe->triggered = true;
  return true;
}

class ScopedStoredCancelHook {
 public:
  explicit ScopedStoredCancelHook(StoredCancelProbe& probe) {
    g_stored_cancel_probe = &probe;
    meowo::set_stored_search_cancel_test_hook(&stored_cancel_test_hook);
  }
  ~ScopedStoredCancelHook() {
    meowo::set_stored_search_cancel_test_hook(nullptr);
    g_stored_cancel_probe = nullptr;
  }
  ScopedStoredCancelHook(const ScopedStoredCancelHook&) = delete;
  ScopedStoredCancelHook& operator=(const ScopedStoredCancelHook&) = delete;
};

std::set<std::string> reader_temp_entries() {
  std::set<std::string> entries;
  std::error_code ec;
  const fs::path temp = fs::temp_directory_path(ec);
  if (ec) return entries;
  for (fs::directory_iterator it(temp, ec), end; !ec && it != end;
       it.increment(ec)) {
    if (ec) break;
    const std::string name = it->path().filename().string();
    if (name.rfind("meowo-reader-", 0) == 0) entries.insert(name);
  }
  return entries;
}

std::string import_pdf(Core& core, const fs::path& pdf) {
  return core.call({{"op", "import_book"}, {"sourcePath", pdf.string()}})["id"];
}

std::string book_source_asset_id(Core& core, const std::string& id) {
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  return opened["document"]["book"]["assetId"];
}

std::string make_ascii_uri(size_t length) {
  std::string uri = "https://example.com/";
  while (uri.size() < length) uri.push_back('a');
  if (uri.size() > length) uri.resize(length);
  return uri;
}

json raw_invoke(Core& core, const std::string& raw, std::string& error_code) {
  char* error = nullptr;
  char* result = meowo_invoke(core.handle(), raw.c_str(), &error);
  error_code.clear();
  if (!result) {
    const std::string text = error ? error : "";
    meowo_free(error);
    const json parsed = json::parse(text, nullptr, false);
    EXPECT_TRUE(parsed.is_object()) << text;
    if (parsed.is_object()) error_code = parsed.value("code", "");
    return json(nullptr);
  }
  const std::string output(result);
  meowo_free(result);
  return json::parse(output);
}

bool json_number_array_finite(const json& value, size_t expected_size) {
  if (!value.is_array() || value.size() != expected_size) return false;
  for (const auto& item : value) {
    if (!item.is_number()) return false;
    const double number = item.get<double>();
    if (!std::isfinite(number)) return false;
  }
  return true;
}

std::string build_pages_pdf_with_tail(
    int page_count, const std::string& catalog_extra,
    const std::vector<std::string>& tail_objects) {
  std::string kids = "[";
  for (int i = 0; i < page_count; ++i) {
    if (i > 0) kids += " ";
    kids += std::to_string(3 + i) + " 0 R";
  }
  kids += "]";
  const int content_object = 3 + page_count;
  std::vector<std::string> objects = {
      "<< /Type /Catalog /Pages 2 0 R" + catalog_extra + " >>",
      "<< /Type /Pages /Kids " + kids + " /Count " +
          std::to_string(page_count) + " >>",
  };
  objects.reserve(static_cast<size_t>(page_count) + 3 + tail_objects.size());
  for (int i = 0; i < page_count; ++i) {
    objects.push_back("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] "
                      "/Contents " +
                      std::to_string(content_object) + " 0 R >>");
  }
  objects.push_back(pdf_stream("q\nQ\n"));
  for (const auto& object : tail_objects) objects.push_back(object);
  return build_pdf(objects);
}

void write_labeled_pdf(const fs::path& path, int page_count,
                       const std::string& page_labels_body,
                       const std::string& extra_catalog = "") {
  const int labels_object = page_count + 4;
  write_binary_file(
      path, build_pages_pdf_with_tail(
                page_count,
                " /PageLabels " + std::to_string(labels_object) + " 0 R" +
                    extra_catalog,
                {page_labels_body}));
}

void expect_page_labels(const json& info,
                        const std::vector<std::string>& expected) {
  ASSERT_TRUE(info.contains("pageLabels")) << info.dump();
  ASSERT_TRUE(info["pageLabels"].is_array());
  ASSERT_EQ(info["pageLabels"].size(), expected.size());
  for (size_t i = 0; i < expected.size(); ++i) {
    const std::string label = info["pageLabels"][i];
    EXPECT_EQ(label, expected[i]) << "page " << i;
    EXPECT_TRUE(meowo::is_valid_utf8(label));
    EXPECT_FALSE(label.empty());
    EXPECT_LE(label.size(), 128u);
  }
}

void expect_keep_outline(const json& info) {
  EXPECT_EQ(info["available"], true);
  ASSERT_EQ(info["outline"].size(), 1u);
  EXPECT_EQ(info["outline"][0]["title"], "Keep Outline");
  EXPECT_EQ(info["outline"][0]["pageIndex"], 0);
}

}  // namespace

TEST(BookReader, ReadsNestedUtf8ExternalAndBoundedOutline) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "outline.pdf";
  write_outline_pdf(pdf);
  const std::string id = import_pdf(core, pdf);

  const json info = core.call({{"op", "get_book_reader_info"},
                               {"documentId", id}});
  EXPECT_EQ(info["available"], true);
  EXPECT_EQ(info["reason"], "");
  EXPECT_EQ(info["pageCount"], 3);
  const json& outline = info["outline"];
  ASSERT_EQ(outline.size(), 5u);

  EXPECT_EQ(outline[0]["title"], "Chapter One");
  EXPECT_EQ(outline[0]["pageIndex"], 0);
  EXPECT_EQ(outline[0]["uri"], "");
  ASSERT_EQ(outline[0]["children"].size(), 1u);
  EXPECT_EQ(outline[0]["children"][0]["title"], "\xE4\xB8\xAD\xE6\x96\x87\xE5\xB0\x8F\xE8\x8A\x82");
  EXPECT_EQ(outline[0]["children"][0]["pageIndex"], 1);
  EXPECT_EQ(outline[0]["children"][0]["uri"], "");
  ASSERT_EQ(outline[0]["children"][0]["children"].size(), 1u);
  EXPECT_EQ(outline[0]["children"][0]["children"][0]["title"], "\xE7\xBB\x86\xE8\x8A\x82");
  EXPECT_EQ(outline[0]["children"][0]["children"][0]["pageIndex"], 2);
  EXPECT_TRUE(outline[0]["children"][0]["children"][0]["children"].empty());

  EXPECT_EQ(outline[1]["title"], "\xE5\xA4\x96\xE9\x83\xA8\xE9\x93\xBE\xE6\x8E\xA5");
  EXPECT_TRUE(outline[1]["pageIndex"].is_null());
  EXPECT_EQ(outline[1]["uri"], "https://example.com/book");

  EXPECT_EQ(outline[2]["title"], "No Target");
  EXPECT_TRUE(outline[2]["pageIndex"].is_null());
  EXPECT_EQ(outline[2]["uri"], "");

  EXPECT_EQ(outline[3]["title"].get<std::string>().size(), 1024u);
  EXPECT_EQ(outline[3]["title"], std::string(1024, 'x'));
  EXPECT_TRUE(outline[3]["pageIndex"].is_null());

  EXPECT_EQ(outline[4]["title"], "Missing Dest");
  EXPECT_TRUE(outline[4]["pageIndex"].is_null());
  EXPECT_TRUE(outline[4]["uri"].is_string());
  EXPECT_FALSE(outline[4]["children"].is_null());
}

TEST(BookReader, BoundsOutlineDepthAndNodeCount) {
  TempDir temp;
  Core core(temp.path);
  const fs::path deep_pdf = temp.path / "deep-outline.pdf";
  write_deep_outline_pdf(deep_pdf, 40);
  const std::string deep_id = import_pdf(core, deep_pdf);
  const json deep = core.call({{"op", "get_book_reader_info"},
                               {"documentId", deep_id}});
  EXPECT_EQ(deep["available"], true);
  ASSERT_EQ(deep["outline"].size(), 1u);
  int depth = 0;
  const json* node = &deep["outline"][0];
  while (node) {
    ++depth;
    const json& children = (*node)["children"];
    if (children.empty()) break;
    EXPECT_EQ(children.size(), 1u);
    node = &children[0];
  }
  EXPECT_EQ(depth, 32);
  EXPECT_EQ(deep["outline"][0]["title"], "D0");

  const fs::path wide_pdf = temp.path / "wide-outline.pdf";
  write_wide_outline_pdf(wide_pdf, 5005);
  const std::string wide_id = import_pdf(core, wide_pdf);
  const json wide = core.call({{"op", "get_book_reader_info"},
                               {"documentId", wide_id}});
  EXPECT_EQ(wide["available"], true);
  EXPECT_EQ(wide["outline"].size(), 5000u);
  EXPECT_EQ(wide["outline"][0]["title"], "N0");
  EXPECT_EQ(wide["outline"][4999]["title"], "N4999");
}

TEST(BookReader, ExtractsRotatedCroppedTextQuadsAndDisplayLinks) {
  TempDir temp;
  Core core(temp.path);
  const fs::path geometry = temp.path / "geometry.pdf";
  write_geometry_pdf(geometry);
  const std::string geometry_id = import_pdf(core, geometry);
  const json opened = core.call({{"op", "open_document"}, {"id", geometry_id}});
  const double summary_width = opened["pages"][0]["width"];
  const double summary_height = opened["pages"][0]["height"];

  const json data = core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", geometry_id},
                               {"pageIndexes", json::array({0, 1})}});
  ASSERT_TRUE(data["failures"].empty());
  ASSERT_EQ(data["pages"].size(), 2u);
  const json& page0 = data["pages"][0];
  EXPECT_EQ(page0["index"], 0);
  EXPECT_NEAR(page0["width"].get<double>(), 240.0, 0.01);
  EXPECT_NEAR(page0["height"].get<double>(), 360.0, 0.01);
  EXPECT_NEAR(page0["width"].get<double>(), summary_width, 0.01);
  EXPECT_NEAR(page0["height"].get<double>(), summary_height, 0.01);

  bool found_text = false;
  for (const auto& line : page0["lines"]) {
    const std::string text = line["text"];
    const double font_size = line["fontSize"];
    ASSERT_TRUE(json_number_array_finite(line["bbox"], 4));
    EXPECT_TRUE(line["chars"].is_array());
    EXPECT_TRUE(line["chars"].size() <= 20000u);
    const double x0 = line["bbox"][0];
    const double y0 = line["bbox"][1];
    const double x1 = line["bbox"][2];
    const double y1 = line["bbox"][3];
    EXPECT_LE(x0, x1);
    EXPECT_LE(y0, y1);
    EXPECT_GE(x0, -5.0);
    EXPECT_GE(y0, -5.0);
    EXPECT_LE(x1, 245.0);
    EXPECT_LE(y1, 365.0);
    double char_min_x = std::numeric_limits<double>::infinity();
    double char_min_y = std::numeric_limits<double>::infinity();
    double char_max_x = -std::numeric_limits<double>::infinity();
    double char_max_y = -std::numeric_limits<double>::infinity();
    std::string joined;
    for (const auto& ch : line["chars"]) {
      const std::string c = ch["c"];
      EXPECT_FALSE(c.empty());
      ASSERT_TRUE(json_number_array_finite(ch["quad"], 8));
      const json& q = ch["quad"];
      joined += c;
      char_min_x = std::min({char_min_x, q[0].get<double>(), q[2].get<double>(),
                             q[4].get<double>(), q[6].get<double>()});
      char_min_y = std::min({char_min_y, q[1].get<double>(), q[3].get<double>(),
                             q[5].get<double>(), q[7].get<double>()});
      char_max_x = std::max({char_max_x, q[0].get<double>(), q[2].get<double>(),
                             q[4].get<double>(), q[6].get<double>()});
      char_max_y = std::max({char_max_y, q[1].get<double>(), q[3].get<double>(),
                             q[5].get<double>(), q[7].get<double>()});
    }
    if (!line["chars"].empty()) {
      EXPECT_NEAR(x0, char_min_x, 0.01);
      EXPECT_NEAR(y0, char_min_y, 0.01);
      EXPECT_NEAR(x1, char_max_x, 0.01);
      EXPECT_NEAR(y1, char_max_y, 0.01);
    }
    if (joined == "GEOMETRY_SECRET") {
      found_text = true;
      EXPECT_NEAR(font_size, 24.0, 0.5);
      // Rotate 90 turns the horizontal PDF text line into a vertical display
      // line; applying the page transform twice would also move it off-page.
      EXPECT_GT(y1 - y0, x1 - x0);
    }
  }
  EXPECT_TRUE(found_text);
  const json& page1 = data["pages"][1];
  EXPECT_EQ(page1["index"], 1);
  EXPECT_NEAR(page1["width"].get<double>(), 500.0, 0.01);
  EXPECT_NEAR(page1["height"].get<double>(), 700.0, 0.01);
  EXPECT_TRUE(page1["lines"].empty());
  EXPECT_TRUE(page1["links"].empty());

  const fs::path links_pdf = temp.path / "links.pdf";
  write_links_pdf(links_pdf);
  const std::string links_id = import_pdf(core, links_pdf);
  const json link_data = core.call({{"op", "get_book_page_reader_data"},
                                    {"documentId", links_id},
                                    {"pageIndexes", json::array({0})}});
  ASSERT_TRUE(link_data["failures"].empty());
  ASSERT_EQ(link_data["pages"].size(), 1u);
  const json& link_page = link_data["pages"][0];
  EXPECT_NEAR(link_page["width"].get<double>(), 300.0, 0.01);
  EXPECT_NEAR(link_page["height"].get<double>(), 400.0, 0.01);
  ASSERT_EQ(link_page["links"].size(), 2u);
  bool saw_external = false;
  bool saw_internal = false;
  for (const auto& link : link_page["links"]) {
    ASSERT_TRUE(json_number_array_finite(link["rect"], 4));
    EXPECT_TRUE(link["uri"].is_string());
    if (link["external"].get<bool>()) {
      saw_external = true;
      EXPECT_EQ(link["uri"], "https://example.com/page");
      EXPECT_TRUE(link["pageIndex"].is_null());
      EXPECT_NEAR(link["rect"][0].get<double>(), 20.0, 0.01);
      EXPECT_NEAR(link["rect"][1].get<double>(), 340.0, 0.01);
      EXPECT_NEAR(link["rect"][2].get<double>(), 120.0, 0.01);
      EXPECT_NEAR(link["rect"][3].get<double>(), 370.0, 0.01);
    } else {
      saw_internal = true;
      EXPECT_EQ(link["pageIndex"], 1);
      EXPECT_NEAR(link["rect"][0].get<double>(), 150.0, 0.01);
      EXPECT_NEAR(link["rect"][1].get<double>(), 170.0, 0.01);
      EXPECT_NEAR(link["rect"][2].get<double>(), 250.0, 0.01);
      EXPECT_NEAR(link["rect"][3].get<double>(), 200.0, 0.01);
    }
  }
  EXPECT_TRUE(saw_external);
  EXPECT_TRUE(saw_internal);
}

TEST(BookReader, ReportsUnavailableReasonsWithoutTouchingSource) {
  TempDir temp;
  Core core(temp.path);

  const json paged = core.call({{"op", "create_document"},
                                {"title", "Paged"}, {"kind", "paged"}});
  const std::string paged_id = paged["document"]["id"];
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_reader_info"},
                               {"documentId", paged_id}}),
                    "not_a_book");
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", paged_id},
                               {"pageIndexes", json::array({0})}}),
                    "not_a_book");
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"},
                               {"documentId", paged_id}, {"query", "x"}}),
                    "not_a_book");

  EXPECT_CORE_ERROR(core.call({{"op", "get_book_reader_info"},
                               {"documentId", "does-not-exist"}}),
                    "document_not_found");
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_reader_info"},
                               {"documentId", "../bad"}}),
                    "bad_request");

  const fs::path epub = fixture_path("sample.epub");
  const std::string epub_id = import_pdf(core, epub);
  const json epub_info = core.call({{"op", "get_book_reader_info"},
                                    {"documentId", epub_id}});
  EXPECT_EQ(epub_info["available"], false);
  EXPECT_EQ(epub_info["reason"], "epub_fixed_page");
  EXPECT_TRUE(epub_info["outline"].empty());
  EXPECT_TRUE(epub_info["pageLabels"].is_array());
  EXPECT_TRUE(epub_info["pageLabels"].empty());
  EXPECT_GT(epub_info["pageCount"].get<int>(), 0);
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", epub_id},
                               {"pageIndexes", json::array({0})}}),
                    "vector_unavailable");
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"},
                               {"documentId", epub_id}, {"query", "x"}}),
                    "vector_unavailable");

  const fs::path plain = temp.path / "plain.pdf";
  const fs::path encrypted = temp.path / "encrypted.pdf";
  write_vector_pdf(plain);
  write_encrypted_pdf(plain, encrypted, "secret");
  const json encrypted_imported =
      core.call({{"op", "import_book"}, {"sourcePath", encrypted.string()},
                 {"password", "secret"}});
  const std::string encrypted_id = encrypted_imported["id"];
  const json encrypted_opened =
      core.call({{"op", "open_document"}, {"id", encrypted_id}});
  const fs::path encrypted_db =
      temp.path / "documents" / (encrypted_id + ".meowo");
  delete_asset_row(encrypted_db,
                   encrypted_opened["document"]["book"]["assetId"]);
  const json encrypted_info = core.call({{"op", "get_book_reader_info"},
                                         {"documentId", encrypted_id}});
  EXPECT_EQ(encrypted_info["available"], false);
  EXPECT_EQ(encrypted_info["reason"], "encrypted_pdf");
  EXPECT_TRUE(encrypted_info["outline"].empty());
  EXPECT_TRUE(encrypted_info["pageLabels"].is_array());
  EXPECT_TRUE(encrypted_info["pageLabels"].empty());
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", encrypted_id},
                               {"pageIndexes", json::array({0})}}),
                    "vector_unavailable");
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"},
                               {"documentId", encrypted_id}, {"query", "x"}}),
                    "vector_unavailable");

  const fs::path vector_pdf = temp.path / "vector.pdf";
  write_vector_pdf(vector_pdf);
  const std::string large_id = import_pdf(core, vector_pdf);
  const fs::path large_db = temp.path / "documents" / (large_id + ".meowo");
  json large_opened = core.call({{"op", "open_document"}, {"id", large_id}});
  set_asset_size_metadata(large_db, large_opened["document"]["book"]["assetId"],
                          200ll * 1024ll * 1024ll);
  const json large_info = core.call({{"op", "get_book_reader_info"},
                                     {"documentId", large_id}});
  EXPECT_EQ(large_info["available"], false);
  EXPECT_EQ(large_info["reason"], "large_source_raster");
  EXPECT_TRUE(large_info["pageLabels"].is_array());
  EXPECT_TRUE(large_info["pageLabels"].empty());
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", large_id},
                               {"pageIndexes", json::array({0})}}),
                    "vector_unavailable");
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"},
                               {"documentId", large_id}, {"query", "Hello"}}),
                    "vector_unavailable");

  const std::string missing_id = import_pdf(core, vector_pdf);
  const fs::path missing_db = temp.path / "documents" / (missing_id + ".meowo");
  const json missing_opened =
      core.call({{"op", "open_document"}, {"id", missing_id}});
  delete_asset_row(missing_db, missing_opened["document"]["book"]["assetId"]);
  const json missing_info = core.call({{"op", "get_book_reader_info"},
                                       {"documentId", missing_id}});
  EXPECT_EQ(missing_info["available"], false);
  EXPECT_EQ(missing_info["reason"], "source_unavailable");
  EXPECT_TRUE(missing_info["pageLabels"].is_array());
  EXPECT_TRUE(missing_info["pageLabels"].empty());
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", missing_id},
                               {"pageIndexes", json::array({0})}}),
                    "vector_unavailable");
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"},
                               {"documentId", missing_id}, {"query", "Hello"}}),
                    "vector_unavailable");

  const std::string corrupt_id = import_pdf(core, vector_pdf);
  const fs::path corrupt_db = temp.path / "documents" / (corrupt_id + ".meowo");
  const json corrupt_opened =
      core.call({{"op", "open_document"}, {"id", corrupt_id}});
  corrupt_asset_bytes(corrupt_db, corrupt_opened["document"]["book"]["assetId"]);
  const json corrupt_info = core.call({{"op", "get_book_reader_info"},
                                       {"documentId", corrupt_id}});
  EXPECT_EQ(corrupt_info["available"], false);
  EXPECT_EQ(corrupt_info["reason"], "source_open_failed");
  EXPECT_TRUE(corrupt_info["pageLabels"].is_array());
  EXPECT_TRUE(corrupt_info["pageLabels"].empty());
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", corrupt_id},
                               {"pageIndexes", json::array({0})}}),
                    "source_open_failed");
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"},
                               {"documentId", corrupt_id}, {"query", "Hello"}}),
                    "source_open_failed");

  const std::string fallback_id = import_pdf(core, vector_pdf);
  const fs::path fallback_db = temp.path / "documents" / (fallback_id + ".meowo");
  modify_book_json(fallback_db, [](json& book) {
    book["vector"] = "raster";
    book["vectorFallbackReason"] = "custom_raster_reason";
  });
  const json fallback_info = core.call({{"op", "get_book_reader_info"},
                                        {"documentId", fallback_id}});
  EXPECT_EQ(fallback_info["available"], false);
  EXPECT_EQ(fallback_info["reason"], "custom_raster_reason");
  EXPECT_TRUE(fallback_info["pageLabels"].is_array());
  EXPECT_TRUE(fallback_info["pageLabels"].empty());
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", fallback_id},
                               {"pageIndexes", json::array({0})}}),
                    "vector_unavailable");
}

TEST(BookReader, ValidatesReaderRequestParametersStrictly) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "vector.pdf";
  write_vector_pdf(pdf);
  const std::string id = import_pdf(core, pdf);

  EXPECT_CORE_ERROR(core.call({{"op", "get_book_reader_info"}}), "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_reader_info"},
                               {"documentId", 123}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_reader_info"},
                               {"documentId", ""}}),
                    "bad_request");

  EXPECT_CORE_ERROR(core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", id}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", id}, {"pageIndexes", nullptr}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", id}, {"pageIndexes", json::object()}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", id}, {"pageIndexes", json::array()}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", id},
                               {"pageIndexes", json::array({0, 0, 0, 0, 0, 0, 0, 0, 0})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", id}, {"pageIndexes", json::array({true})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", id}, {"pageIndexes", json::array({0.5})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", id}, {"pageIndexes", json::array({"0"})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", id}, {"pageIndexes", json::array({-1})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", id}, {"pageIndexes", json::array({2})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", id}, {"pageIndexes", json::array({0, 0})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", id},
                               {"pageIndexes", json::array({1099511627776LL})}}),
                    "bad_request");
  const json ordered = core.call({{"op", "get_book_page_reader_data"},
                                  {"documentId", id},
                                  {"pageIndexes", json::array({1, 0})}});
  ASSERT_TRUE(ordered["failures"].empty());
  ASSERT_EQ(ordered["pages"].size(), 2u);
  EXPECT_EQ(ordered["pages"][0]["index"], 1);
  EXPECT_EQ(ordered["pages"][1]["index"], 0);

  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"}, {"documentId", id}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"}, {"documentId", id},
                               {"query", 123}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"}, {"documentId", id},
                               {"query", nullptr}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"}, {"documentId", id},
                               {"query", ""}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"}, {"documentId", id},
                               {"query", " \t\n "}}),
                    "bad_request");
  for (const char* whitespace_only :
       {"\xC2\xA0", "\xE2\x80\xA8", "\xE2\x80\xA9", "\xE3\x80\x80",
        "\xE2\x80\x83", "\xC2\xA0\xE2\x80\xA8"}) {
    EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"},
                                 {"documentId", id},
                                 {"query", whitespace_only}}),
                      "bad_request");
  }
  const json unicode_with_text =
      core.call({{"op", "search_book_text"}, {"documentId", id},
                 {"query", "\xC2\xA0Hello"}});
  EXPECT_FALSE(unicode_with_text.contains("cancelled"));
  EXPECT_TRUE(unicode_with_text.contains("matches"));
  std::string raw_error;
  const json invalid_utf8_request = raw_invoke(
      core,
      std::string("{\"op\":\"search_book_text\",\"documentId\":\"") + id +
          "\",\"query\":\"\xFF\"}",
      raw_error);
  EXPECT_EQ(invalid_utf8_request, nullptr);
  EXPECT_EQ(raw_error, "bad_request");
  const json surrogate_request = raw_invoke(
      core,
      std::string("{\"op\":\"search_book_text\",\"documentId\":\"") + id +
          "\",\"query\":\"\\uD800\"}",
      raw_error);
  EXPECT_EQ(surrogate_request, nullptr);
  EXPECT_EQ(raw_error, "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"}, {"documentId", id},
                               {"query", std::string("a\0b", 3)}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"}, {"documentId", id},
                               {"query", std::string(1025, 'a')}}),
                    "bad_request");
  const json long_query = core.call({{"op", "search_book_text"},
                                     {"documentId", id},
                                     {"query", std::string(1024, 'a')}});
  EXPECT_EQ(long_query["query"].get<std::string>().size(), 1024u);
  EXPECT_TRUE(long_query["matches"].empty());
  EXPECT_EQ(long_query["truncated"], false);
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"}, {"documentId", id},
                               {"query", "x"}, {"cancelPath", 123}}),
                    "bad_request");
  std::string nul_path = (temp.path / "cancel").string();
  nul_path.push_back('\0');
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"}, {"documentId", id},
                               {"query", "x"}, {"cancelPath", nul_path}}),
                    "bad_request");
}

TEST(BookReader, SearchesCrossLineCaseFullwidthAndTruncates) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "search.pdf";
  write_search_pdf(pdf);
  const std::string id = import_pdf(core, pdf);

  const json cross = core.call({{"op", "search_book_text"},
                                {"documentId", id},
                                {"query", "  hello world  "}});
  EXPECT_EQ(cross["query"], "hello world");
  EXPECT_EQ(cross["truncated"], false);
  ASSERT_FALSE(cross["matches"].empty());
  const json& first = cross["matches"][0];
  EXPECT_EQ(first["index"], 0);
  EXPECT_NE(first["snippet"].get<std::string>().find("Hello"), std::string::npos);
  EXPECT_NE(first["snippet"].get<std::string>().find("World"), std::string::npos);
  EXPECT_LE(first["snippet"].get<std::string>().size(), 640u);
  ASSERT_FALSE(first["quads"].empty());
  EXPECT_LE(first["quads"].size(), 64u);
  for (const auto& quad : first["quads"]) {
    ASSERT_TRUE(json_number_array_finite(quad, 8));
  }
  for (const char c : first["snippet"].get<std::string>()) {
    EXPECT_NE(static_cast<unsigned char>(c), 0x00u);
  }

  const json upper = core.call({{"op", "search_book_text"},
                                {"documentId", id},
                                {"query", "HELLO WORLD"}});
  ASSERT_FALSE(upper["matches"].empty());
  EXPECT_EQ(upper["matches"][0]["index"], 0);

  const json fullwidth = core.call({{"op", "search_book_text"},
                                    {"documentId", id},
                                    {"query", "hello"}});
  bool saw_fullwidth_page = false;
  for (const auto& match : fullwidth["matches"]) {
    if (match["index"] == 1) {
      saw_fullwidth_page = true;
      EXPECT_NE(match["snippet"].get<std::string>().find(
                    "\xEF\xBC\xA8\xEF\xBD\x85\xEF\xBD\x8C\xEF\xBD\x8C\xEF\xBD\x8F"),
                std::string::npos);
    }
  }
  EXPECT_TRUE(saw_fullwidth_page);
  const json fullwidth_query = core.call({{"op", "search_book_text"},
                                          {"documentId", id},
                                          {"query", "\xEF\xBD\x97\xEF\xBD\x8F\xEF\xBD\x92\xEF\xBD\x8C\xEF\xBD\x84"}});
  ASSERT_FALSE(fullwidth_query["matches"].empty());
  EXPECT_EQ(fullwidth_query["matches"][0]["index"], 0);

  const json none = core.call({{"op", "search_book_text"},
                               {"documentId", id}, {"query", "absent_term"}});
  EXPECT_TRUE(none["matches"].empty());
  EXPECT_EQ(none["truncated"], false);
  const json cross_page = core.call({{"op", "search_book_text"},
                                     {"documentId", id},
                                     {"query", "world hello"}});
  EXPECT_TRUE(cross_page["matches"].empty());
  EXPECT_EQ(cross_page["truncated"], false);

  const fs::path cancel_path = temp.path / "cancel-search";
  const std::set<std::string> temp_before = reader_temp_entries();
  write_binary_file(cancel_path, "cancel");
  const json cancelled = core.call({{"op", "search_book_text"},
                                    {"documentId", id}, {"query", "hello"},
                                    {"cancelPath", cancel_path.string()}});
  EXPECT_EQ(cancelled["cancelled"], true);
  EXPECT_EQ(cancelled["query"], "hello");
  EXPECT_TRUE(cancelled["matches"].empty());
  EXPECT_EQ(cancelled["truncated"], false);
  EXPECT_EQ(reader_temp_entries(), temp_before);

  const fs::path many_pdf = temp.path / "many.pdf";
  write_many_matches_pdf(many_pdf, 250);
  const std::string many_id = import_pdf(core, many_pdf);
  const json many = core.call({{"op", "search_book_text"},
                               {"documentId", many_id}, {"query", "alpha"}});
  EXPECT_EQ(many["query"], "alpha");
  EXPECT_EQ(many["truncated"], true);
  ASSERT_EQ(many["matches"].size(), 200u);
  for (const auto& match : many["matches"]) {
    EXPECT_EQ(match["index"], 0);
    EXPECT_LE(match["snippet"].get<std::string>().size(), 640u);
    ASSERT_FALSE(match["quads"].empty());
    EXPECT_LE(match["quads"].size(), 64u);
  }

  const fs::path exact_pdf = temp.path / "exact-matches.pdf";
  write_many_matches_pdf(exact_pdf, 200);
  const std::string exact_id = import_pdf(core, exact_pdf);
  const json exact = core.call({{"op", "search_book_text"},
                                {"documentId", exact_id}, {"query", "alpha"}});
  EXPECT_EQ(exact["truncated"], false);
  EXPECT_EQ(exact["matches"].size(), 200u);
}

TEST(BookReader, LimitsLargeTextLayersAndContinuesAfterPageFailures) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "oversized-text.pdf";
  write_oversized_text_pdf(pdf);
  const std::string id = import_pdf(core, pdf);
  const json data = core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", id},
                               {"pageIndexes", json::array({0, 1})}});
  ASSERT_EQ(data["pages"].size(), 1u);
  EXPECT_EQ(data["pages"][0]["index"], 1);
  EXPECT_NE(data["pages"][0]["lines"][0]["text"].get<std::string>().find(
                "Small Page Text"),
            std::string::npos);
  ASSERT_EQ(data["failures"].size(), 1u);
  EXPECT_EQ(data["failures"][0]["index"], 0);
  EXPECT_EQ(data["failures"][0]["error"], "text_layer_too_large");
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"},
                               {"documentId", id}, {"query", "x"}}),
                    "text_layer_too_large");

  std::string many_lines;
  for (int i = 0; i < 4001; ++i) {
    many_lines += "BT /F1 1 Tf 10 " + std::to_string(10000 - i) +
                  " Td (a) Tj ET\n";
  }
  const fs::path lines_pdf = temp.path / "many-lines.pdf";
  write_binary_file(lines_pdf, build_single_page_pdf(many_lines));
  const std::string lines_id = import_pdf(core, lines_pdf);
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"},
                               {"documentId", lines_id}, {"query", "a"}}),
                    "text_layer_too_large");

  const fs::path vector_pdf = temp.path / "short.pdf";
  write_vector_pdf(vector_pdf);
  const std::string short_id = import_pdf(core, vector_pdf);
  const fs::path doc_db = temp.path / "documents" / (short_id + ".meowo");
  modify_book_json(doc_db, [](json& book) { book["pageCount"] = 3; });
  const json with_failure =
      core.call({{"op", "get_book_page_reader_data"},
                 {"documentId", short_id},
                 {"pageIndexes", json::array({2, 0})}});
  ASSERT_EQ(with_failure["pages"].size(), 1u);
  EXPECT_EQ(with_failure["pages"][0]["index"], 0);
  ASSERT_EQ(with_failure["failures"].size(), 1u);
  EXPECT_EQ(with_failure["failures"][0]["index"], 2);
  EXPECT_EQ(with_failure["failures"][0]["error"], "page_reader_failed");
}

TEST(BookReader, ListsSettingsWithPrefixAndCaps) {
  TempDir temp;
  Core core(temp.path);
  core.call({{"op", "set_setting"}, {"key", "reading.docA"}, {"value", "p1"}});
  core.call({{"op", "set_setting"}, {"key", "reading.docB"}, {"value", "p2"}});
  core.call({{"op", "set_setting"}, {"key", "bookmarks.docA"}, {"value", "[]"}});
  core.call({{"op", "set_setting"}, {"key", "locale"}, {"value", "zh"}});
  core.call({{"op", "set_setting"}, {"key", "theme"}, {"value", "dark"}});
  core.call({{"op", "set_setting"}, {"key", "A.a-0_"}, {"value", "v"}});

  const json all = core.call({{"op", "list_settings"}});
  EXPECT_EQ(all["truncated"], false);
  ASSERT_EQ(all["items"].size(), 6u);
  EXPECT_EQ(all["items"][0]["key"], "A.a-0_");
  EXPECT_EQ(all["items"][0]["value"], "v");
  for (size_t i = 1; i < all["items"].size(); ++i) {
    EXPECT_LT(all["items"][i - 1]["key"].get<std::string>(),
              all["items"][i]["key"].get<std::string>());
  }
  const json empty_prefix = core.call({{"op", "list_settings"}, {"prefix", ""}});
  EXPECT_EQ(empty_prefix, all);

  const json reading = core.call({{"op", "list_settings"}, {"prefix", "reading."}});
  ASSERT_EQ(reading["items"].size(), 2u);
  EXPECT_EQ(reading["items"][0]["key"], "reading.docA");
  EXPECT_EQ(reading["items"][1]["key"], "reading.docB");
  EXPECT_EQ(reading["truncated"], false);
  EXPECT_TRUE(core.call({{"op", "list_settings"}, {"prefix", "missing."}})["items"]
                  .empty());

  const std::string max_prefix(64, 'p');
  core.call({{"op", "set_setting"}, {"key", max_prefix}, {"value", "ok"}});
  const json max_result =
      core.call({{"op", "list_settings"}, {"prefix", max_prefix}});
  ASSERT_EQ(max_result["items"].size(), 1u);
  EXPECT_EQ(max_result["items"][0]["key"], max_prefix);
  EXPECT_CORE_ERROR(core.call({{"op", "list_settings"},
                               {"prefix", std::string(65, 'p')}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "list_settings"}, {"prefix", 123}}),
                    "bad_request");
  for (const char* bad : {"bad%", "bad*", "bad?", "bad/", "bad ", "中文",
                          "bad[", "bad\\"}) {
    EXPECT_CORE_ERROR(core.call({{"op", "list_settings"}, {"prefix", bad}}),
                      "bad_request");
  }

  const fs::path workspace_db = temp.path / "workspace.sqlite";
  std::vector<std::pair<std::string, std::string>> bulk_entries;
  for (int i = 0; i < 505; ++i) {
    char key[64];
    std::snprintf(key, sizeof(key), "bulk.%03d", i);
    bulk_entries.emplace_back(key, "v" + std::to_string(i));
  }
  for (int i = 0; i < 500; ++i) {
    char key[64];
    std::snprintf(key, sizeof(key), "exact.%03d", i);
    bulk_entries.emplace_back(key, "e" + std::to_string(i));
  }
  insert_settings(workspace_db, bulk_entries);
  const json bulk = core.call({{"op", "list_settings"}, {"prefix", "bulk."}});
  EXPECT_EQ(bulk["truncated"], true);
  ASSERT_EQ(bulk["items"].size(), 500u);
  EXPECT_EQ(bulk["items"][0]["key"], "bulk.000");
  EXPECT_EQ(bulk["items"][499]["key"], "bulk.499");
  EXPECT_EQ(bulk["items"][0]["value"], "v0");
  const json exact = core.call({{"op", "list_settings"}, {"prefix", "exact."}});
  EXPECT_EQ(exact["truncated"], false);
  ASSERT_EQ(exact["items"].size(), 500u);
  EXPECT_EQ(exact["items"][0]["key"], "exact.000");
  EXPECT_EQ(exact["items"][499]["key"], "exact.499");
  const json capped_all = core.call({{"op", "list_settings"}});
  EXPECT_EQ(capped_all["truncated"], true);
  EXPECT_EQ(capped_all["items"].size(), 500u);

  const json bulk_page1 =
      core.call({{"op", "list_settings"}, {"prefix", "bulk."}, {"offset", 0}});
  EXPECT_EQ(bulk_page1["truncated"], true);
  ASSERT_EQ(bulk_page1["items"].size(), 500u);
  EXPECT_EQ(bulk_page1["items"][0]["key"], "bulk.000");
  EXPECT_EQ(bulk_page1["items"][499]["key"], "bulk.499");
  const json bulk_page2 =
      core.call({{"op", "list_settings"}, {"prefix", "bulk."}, {"offset", 500}});
  EXPECT_EQ(bulk_page2["truncated"], false);
  ASSERT_EQ(bulk_page2["items"].size(), 5u);
  EXPECT_EQ(bulk_page2["items"][0]["key"], "bulk.500");
  EXPECT_EQ(bulk_page2["items"][4]["key"], "bulk.504");
  EXPECT_EQ(bulk_page2["items"][4]["value"], "v504");
  const json bulk_tail =
      core.call({{"op", "list_settings"}, {"prefix", "bulk."}, {"offset", 499}});
  EXPECT_EQ(bulk_tail["truncated"], false);
  ASSERT_EQ(bulk_tail["items"].size(), 6u);
  EXPECT_EQ(bulk_tail["items"][0]["key"], "bulk.499");
  EXPECT_EQ(bulk_tail["items"][5]["key"], "bulk.504");
  const json bulk_at_end =
      core.call({{"op", "list_settings"}, {"prefix", "bulk."}, {"offset", 505}});
  EXPECT_EQ(bulk_at_end["truncated"], false);
  EXPECT_TRUE(bulk_at_end["items"].empty());
  const json bulk_beyond =
      core.call({{"op", "list_settings"}, {"prefix", "bulk."}, {"offset", 506}});
  EXPECT_EQ(bulk_beyond["truncated"], false);
  EXPECT_TRUE(bulk_beyond["items"].empty());

  const json exact_page =
      core.call({{"op", "list_settings"}, {"prefix", "exact."}, {"offset", 0}});
  EXPECT_EQ(exact_page["truncated"], false);
  ASSERT_EQ(exact_page["items"].size(), 500u);
  EXPECT_EQ(exact_page["items"][0]["key"], "exact.000");
  EXPECT_EQ(exact_page["items"][499]["key"], "exact.499");
  const json exact_last =
      core.call({{"op", "list_settings"}, {"prefix", "exact."}, {"offset", 499}});
  EXPECT_EQ(exact_last["truncated"], false);
  ASSERT_EQ(exact_last["items"].size(), 1u);
  EXPECT_EQ(exact_last["items"][0]["key"], "exact.499");
  const json exact_end =
      core.call({{"op", "list_settings"}, {"prefix", "exact."}, {"offset", 500}});
  EXPECT_EQ(exact_end["truncated"], false);
  EXPECT_TRUE(exact_end["items"].empty());
  const json exact_middle =
      core.call({{"op", "list_settings"}, {"prefix", "exact."}, {"offset", 250}});
  EXPECT_EQ(exact_middle["truncated"], false);
  ASSERT_EQ(exact_middle["items"].size(), 250u);
  EXPECT_EQ(exact_middle["items"][0]["key"], "exact.250");
  EXPECT_EQ(exact_middle["items"][249]["key"], "exact.499");

  const json zero_explicit =
      core.call({{"op", "list_settings"}, {"offset", 0}});
  EXPECT_EQ(zero_explicit, capped_all);
  EXPECT_CORE_ERROR(core.call({{"op", "list_settings"}, {"offset", true}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "list_settings"}, {"offset", false}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "list_settings"}, {"offset", 1.0}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "list_settings"}, {"offset", 1.5}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "list_settings"}, {"offset", "0"}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "list_settings"}, {"offset", nullptr}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "list_settings"}, {"offset", -1}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "list_settings"}, {"offset", json::array()}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "list_settings"}, {"offset", json::object()}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "list_settings"},
                               {"offset", int64_t{1} << 40}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "list_settings"},
                               {"offset", uint64_t{9223372036854775808ULL}}}),
                    "bad_request");
}

TEST(BookReader, ListsDocumentsByOpenedOrder) {
  TempDir temp;
  Core core(temp.path);
  const std::string a = core.call({{"op", "create_document"}, {"title", "Alpha"},
                                   {"kind", "paged"}})["document"]["id"];
  const std::string b = core.call({{"op", "create_document"}, {"title", "Beta"},
                                   {"kind", "paged"}})["document"]["id"];
  const std::string c = core.call({{"op", "create_document"}, {"title", "Gamma"},
                                   {"kind", "paged"}})["document"]["id"];
  const std::string d = core.call({{"op", "create_document"}, {"title", "Delta"},
                                   {"kind", "paged"}})["document"]["id"];
  const std::string e = core.call({{"op", "create_document"}, {"title", "Echo"},
                                   {"kind", "paged"}})["document"]["id"];
  const fs::path workspace_db = temp.path / "workspace.sqlite";
  set_last_opened(workspace_db, a, 300);
  set_last_opened(workspace_db, b, 200);
  set_last_opened(workspace_db, c, std::nullopt);
  set_last_opened(workspace_db, d, 100);
  set_last_opened(workspace_db, e, std::nullopt);
  const json opened = core.call({{"op", "list_documents"}, {"sort", "opened"}});
  ASSERT_EQ(opened["items"].size(), 5u);
  EXPECT_EQ(opened["items"][0]["id"], a);
  EXPECT_EQ(opened["items"][1]["id"], b);
  EXPECT_EQ(opened["items"][2]["id"], d);
  const std::string first_null = c > e ? c : e;
  const std::string second_null = c > e ? e : c;
  EXPECT_EQ(opened["items"][3]["id"], first_null);
  EXPECT_EQ(opened["items"][4]["id"], second_null);

  set_last_opened(workspace_db, a, 400);
  set_last_opened(workspace_db, b, 400);
  set_last_opened(workspace_db, d, 400);
  const json tied = core.call({{"op", "list_documents"}, {"sort", "opened"}});
  ASSERT_EQ(tied["items"].size(), 5u);
  std::vector<std::string> tied_high = {a, b, d};
  std::sort(tied_high.begin(), tied_high.end(), std::greater<std::string>());
  EXPECT_EQ(tied["items"][0]["id"], tied_high[0]);
  EXPECT_EQ(tied["items"][1]["id"], tied_high[1]);
  EXPECT_EQ(tied["items"][2]["id"], tied_high[2]);
  EXPECT_EQ(tied["items"][3]["id"], first_null);
  EXPECT_EQ(tied["items"][4]["id"], second_null);

  set_last_opened(workspace_db, c, 500);
  const json search = core.call({{"op", "search"}, {"query", "a"},
                                 {"sort", "opened"}});
  ASSERT_EQ(search["items"].size(), 4u);
  EXPECT_EQ(search["items"][0]["id"], c);
  EXPECT_EQ(search["items"][1]["id"], tied_high[0]);
  EXPECT_EQ(search["items"][2]["id"], tied_high[1]);
  EXPECT_EQ(search["items"][3]["id"], tied_high[2]);
}

TEST(BookReader, ReportsAnnotationCountsAndTextContent) {
  TempDir temp;
  Core core(temp.path);
  const fs::path geometry = temp.path / "geometry.pdf";
  write_geometry_pdf(geometry);
  const std::string id = import_pdf(core, geometry);
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  ASSERT_EQ(opened["pages"].size(), 2u);
  for (const auto& page : opened["pages"]) {
    EXPECT_EQ(page["annotationCount"], 0);
  }
  const std::string page0_id = opened["pages"][0]["id"];
  const std::string page1_id = opened["pages"][1]["id"];
  const json page0 = core.call({{"op", "get_page"}, {"documentId", id},
                                {"pageId", page0_id}});
  EXPECT_NE(page0["textContent"].get<std::string>().find("GEOMETRY_SECRET"),
            std::string::npos);
  const json page1 = core.call({{"op", "get_page"}, {"documentId", id},
                                {"pageId", page1_id}});
  EXPECT_EQ(page1["textContent"], "");

  const std::string layer0 = page0["layers"][0]["id"];
  const std::string layer1 = "reader-layer-1";
  const std::string note_id = "reader-note-page";
  const std::string note_layer = "reader-note-layer";
  const json stroke1{{"id", "reader-stroke-1"}, {"type", "stroke"},
                     {"color", "#0000FF"}, {"width", 2.0}, {"opacity", 1.0},
                     {"highlighter", false},
                     {"points", json::array({json::array({10.0, 10.0, 1.0}),
                                             json::array({20.0, 20.0, 1.0})})}};
  const json stroke2{{"id", "reader-stroke-2"}, {"type", "stroke"},
                     {"color", "#FF0000"}, {"width", 3.0}, {"opacity", 1.0},
                     {"highlighter", false},
                     {"points", json::array({json::array({30.0, 30.0, 1.0}),
                                             json::array({40.0, 40.0, 1.0})})}};
  const json stroke3{{"id", "reader-stroke-3"}, {"type", "stroke"},
                     {"color", "#00AA00"}, {"width", 2.0}, {"opacity", 1.0},
                     {"highlighter", false},
                     {"points", json::array({json::array({50.0, 50.0, 1.0}),
                                             json::array({60.0, 60.0, 1.0})})}};
  const json note_page{{"id", note_id}, {"index", 2}, {"width", 300.0},
                       {"height", 400.0}, {"background", "blank"},
                       {"isNotePage", true}, {"sourceIndex", nullptr},
                       {"sourceAssetId", nullptr}, {"body", nullptr},
                       {"textContent", "Note text content"}};
  json layers = json::array();
  layers.push_back(json{{"id", layer1}, {"pageId", page0_id}, {"index", 1},
                        {"name", "Second"}, {"visible", true}, {"locked", false},
                        {"opacity", 1.0}});
  layers.push_back(json{{"id", note_layer}, {"pageId", note_id}, {"index", 0},
                        {"name", ""}, {"visible", true}, {"locked", false},
                        {"opacity", 1.0}});
  json elements = json::array();
  elements.push_back(json{{"id", "reader-stroke-1"}, {"layerId", layer0},
                          {"index", 0}, {"data", stroke1}});
  elements.push_back(json{{"id", "reader-stroke-2"}, {"layerId", layer0},
                          {"index", 1}, {"data", stroke2}});
  elements.push_back(json{{"id", "reader-stroke-3"}, {"layerId", layer1},
                          {"index", 0}, {"data", stroke3}});
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"upsertPages", json::array({note_page})},
             {"upsertLayers", layers},
             {"upsertElements", elements},
             {"pageOrder", json::array({page0_id, page1_id, note_id})}});

  const json updated = core.call({{"op", "open_document"}, {"id", id}});
  ASSERT_EQ(updated["pages"].size(), 3u);
  EXPECT_EQ(updated["pages"][0]["annotationCount"], 3);
  EXPECT_EQ(updated["pages"][1]["annotationCount"], 0);
  EXPECT_EQ(updated["pages"][2]["annotationCount"], 0);
  const json note = core.call({{"op", "get_page"}, {"documentId", id},
                               {"pageId", note_id}});
  EXPECT_EQ(note["textContent"], "Note text content");

  core.call({{"op", "save_document"}, {"documentId", id},
             {"deleteElements", json::array({"reader-stroke-1", "reader-stroke-2"})}});
  const json after_delete = core.call({{"op", "open_document"}, {"id", id}});
  ASSERT_EQ(after_delete["pages"].size(), 3u);
  EXPECT_EQ(after_delete["pages"][0]["annotationCount"], 1);
}

TEST(BookReader, ReaderOpsSucceedInReadOnlyAndWorkerModes) {
  TempDir temp;
  const fs::path pdf = temp.path / "outline.pdf";
  write_outline_pdf(pdf);
  std::string id;
  {
    Core writer(temp.path);
    id = import_pdf(writer, pdf);
    writer.call({{"op", "set_setting"}, {"key", "reading.test"},
                 {"value", "{\"v\":1,\"pageId\":\"p\",\"pageIndex\":0}"}});
  }
  Core first(temp.path);
  const json second_info =
      first.call({{"op", "list_documents"}, {"sort", "opened"}});
  ASSERT_EQ(second_info["items"].size(), 1u);

  Core read_only(temp.path);
  EXPECT_EQ(read_only.call({{"op", "workspace_info"}})["readOnly"], true);
  const json info = read_only.call({{"op", "get_book_reader_info"},
                                    {"documentId", id}});
  EXPECT_EQ(info["available"], true);
  EXPECT_EQ(info["pageCount"], 3);
  EXPECT_TRUE(info["pageLabels"].is_array());
  EXPECT_TRUE(info["pageLabels"].empty());
  ASSERT_EQ(info["outline"].size(), 5u);
  const json pages = read_only.call({{"op", "get_book_page_reader_data"},
                                     {"documentId", id},
                                     {"pageIndexes", json::array({0})}});
  ASSERT_TRUE(pages["failures"].empty());
  ASSERT_EQ(pages["pages"].size(), 1u);
  EXPECT_FALSE(pages["pages"][0]["lines"].empty());
  const json search = read_only.call({{"op", "search_book_text"},
                                      {"documentId", id},
                                      {"query", "Page Two"}});
  ASSERT_FALSE(search["matches"].empty());
  EXPECT_EQ(search["matches"][0]["index"], 1);
  const json settings = read_only.call({{"op", "list_settings"},
                                        {"prefix", "reading."}});
  ASSERT_EQ(settings["items"].size(), 1u);
  EXPECT_EQ(settings["items"][0]["key"], "reading.test");
  const json opened = read_only.call({{"op", "open_document"}, {"id", id}});
  ASSERT_TRUE(opened["pages"][0].contains("annotationCount"));
  const json page = read_only.call({{"op", "get_page"},
                                    {"documentId", id},
                                    {"pageId", opened["pages"][0]["id"]}});
  EXPECT_NE(page["textContent"].get<std::string>().find("Page One"),
            std::string::npos);
  EXPECT_CORE_ERROR(read_only.call({{"op", "set_setting"}, {"key", "locale"},
                                    {"value", "en"}}),
                    "workspace_read_only");

  Core worker(temp.path, false);
  const json worker_info = worker.call({{"op", "get_book_reader_info"},
                                        {"documentId", id}});
  EXPECT_EQ(worker_info["available"], true);
  EXPECT_TRUE(worker_info["pageLabels"].is_array());
  EXPECT_TRUE(worker_info["pageLabels"].empty());
  const json worker_pages = worker.call({{"op", "get_book_page_reader_data"},
                                         {"documentId", id},
                                         {"pageIndexes", json::array({1, 0})}});
  ASSERT_EQ(worker_pages["pages"].size(), 2u);
  EXPECT_EQ(worker_pages["pages"][0]["index"], 1);
  const json worker_search = worker.call({{"op", "search_book_text"},
                                          {"documentId", id},
                                          {"query", "Page One"}});
  ASSERT_FALSE(worker_search["matches"].empty());
  const json worker_settings = worker.call({{"op", "list_settings"},
                                            {"prefix", "reading."}});
  ASSERT_EQ(worker_settings["items"].size(), 1u);
}

TEST(BookReader, ReportsDisplayQuadVertexOrderAndUserUnitGeometry) {
  TempDir temp;
  Core core(temp.path);
  const fs::path simple_pdf = temp.path / "simple-text.pdf";
  write_simple_text_pdf(simple_pdf);
  const std::string simple_id = import_pdf(core, simple_pdf);
  const json simple = core.call({{"op", "get_book_page_reader_data"},
                                 {"documentId", simple_id},
                                 {"pageIndexes", json::array({0})}});
  ASSERT_TRUE(simple["failures"].empty());
  ASSERT_EQ(simple["pages"].size(), 1u);
  const json& simple_page = simple["pages"][0];
  EXPECT_NEAR(simple_page["width"].get<double>(), 300.0, 0.01);
  EXPECT_NEAR(simple_page["height"].get<double>(), 400.0, 0.01);
  bool found_line = false;
  for (const auto& line : simple_page["lines"]) {
    const std::string text = line["text"];
    if (text.find("Hello Reader") == std::string::npos) continue;
    found_line = true;
    EXPECT_NEAR(line["fontSize"].get<double>(), 24.0, 0.5);
    ASSERT_FALSE(line["chars"].empty());
    EXPECT_EQ(line["chars"][0]["c"], "H");
    const json& quad = line["chars"][0]["quad"];
    ASSERT_TRUE(json_number_array_finite(quad, 8));
    const double ulx = quad[0];
    const double uly = quad[1];
    const double urx = quad[2];
    const double ury = quad[3];
    const double llx = quad[4];
    const double lly = quad[5];
    const double lrx = quad[6];
    const double lry = quad[7];
    // Unrotated text: ul(top-left), ur(top-right), ll(bottom-left), lr(bottom-right).
    EXPECT_LT(ulx, urx);
    EXPECT_LT(llx, lrx);
    EXPECT_LT(uly, lly);
    EXPECT_LT(ury, lry);
    EXPECT_NEAR(uly, ury, 0.5);
    EXPECT_NEAR(lly, lry, 0.5);
    EXPECT_NEAR(ulx, llx, 0.5);
    EXPECT_NEAR(urx, lrx, 0.5);
    if (line["chars"].size() > 1) {
      const json& next_quad = line["chars"][1]["quad"];
      EXPECT_GE(next_quad[0].get<double>(), urx - 0.5);
    }
  }
  EXPECT_TRUE(found_line);

  const fs::path userunit_pdf = temp.path / "userunit.pdf";
  write_userunit_pdf(userunit_pdf);
  const std::string userunit_id = import_pdf(core, userunit_pdf);
  const json userunit = core.call({{"op", "get_book_page_reader_data"},
                                   {"documentId", userunit_id},
                                   {"pageIndexes", json::array({0})}});
  ASSERT_TRUE(userunit["failures"].empty());
  ASSERT_EQ(userunit["pages"].size(), 1u);
  const json& uu_page = userunit["pages"][0];
  EXPECT_NEAR(uu_page["width"].get<double>(), 400.0, 0.01);
  EXPECT_NEAR(uu_page["height"].get<double>(), 600.0, 0.01);
  bool found_uu = false;
  for (const auto& line : uu_page["lines"]) {
    if (line["text"].get<std::string>().find("UUText") == std::string::npos) {
      continue;
    }
    found_uu = true;
    EXPECT_NEAR(line["fontSize"].get<double>(), 20.0, 0.5);
    ASSERT_FALSE(line["chars"].empty());
    const json& quad = line["chars"][0]["quad"];
    ASSERT_TRUE(json_number_array_finite(quad, 8));
    EXPECT_GT(quad[2].get<double>() - quad[0].get<double>(), 10.0);
    EXPECT_NEAR(line["bbox"][0].get<double>(), 40.0, 8.0);
    EXPECT_LT(line["bbox"][1].get<double>(), 100.0);
    EXPECT_GT(line["bbox"][3].get<double>(), 90.0);
    EXPECT_LT(line["bbox"][3].get<double>(), 110.0);
  }
  EXPECT_TRUE(found_uu);
}

TEST(BookReader, ExtractsRotatedCroppedLinkRects) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "rotated-links.pdf";
  write_rotated_links_pdf(pdf);
  const std::string id = import_pdf(core, pdf);
  const json data = core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", id},
                               {"pageIndexes", json::array({0})}});
  ASSERT_TRUE(data["failures"].empty());
  ASSERT_EQ(data["pages"].size(), 1u);
  const json& page = data["pages"][0];
  EXPECT_NEAR(page["width"].get<double>(), 240.0, 0.01);
  EXPECT_NEAR(page["height"].get<double>(), 360.0, 0.01);
  ASSERT_EQ(page["links"].size(), 2u);
  bool saw_external = false;
  bool saw_internal = false;
  for (const auto& link : page["links"]) {
    ASSERT_TRUE(json_number_array_finite(link["rect"], 4));
    if (link["external"].get<bool>()) {
      saw_external = true;
      EXPECT_EQ(link["uri"], "https://example.com/rotated");
      EXPECT_TRUE(link["pageIndex"].is_null());
      EXPECT_NEAR(link["rect"][0].get<double>(), 70.0, 0.01);
      EXPECT_NEAR(link["rect"][1].get<double>(), 30.0, 0.01);
      EXPECT_NEAR(link["rect"][2].get<double>(), 100.0, 0.01);
      EXPECT_NEAR(link["rect"][3].get<double>(), 130.0, 0.01);
    } else {
      saw_internal = true;
      EXPECT_EQ(link["pageIndex"], 0);
      EXPECT_NEAR(link["rect"][0].get<double>(), 120.0, 0.01);
      EXPECT_NEAR(link["rect"][1].get<double>(), 180.0, 0.01);
      EXPECT_NEAR(link["rect"][2].get<double>(), 150.0, 0.01);
      EXPECT_NEAR(link["rect"][3].get<double>(), 280.0, 0.01);
    }
  }
  EXPECT_TRUE(saw_external);
  EXPECT_TRUE(saw_internal);
}

TEST(BookReader, TruncatesMultibyteOutlineFieldsAndSanitizesInvalidUtf8) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "utf8-outline.pdf";
  write_utf8_outline_pdf(pdf);
  const std::string id = import_pdf(core, pdf);
  const json info = core.call({{"op", "get_book_reader_info"},
                               {"documentId", id}});
  EXPECT_EQ(info["available"], true);
  ASSERT_EQ(info["outline"].size(), 2u);
  const std::string chinese = "\xE4\xB8\xAD";
  const std::string expected_title = repeat_utf8(chinese, 341);
  EXPECT_EQ(info["outline"][0]["title"], expected_title);
  EXPECT_EQ(info["outline"][0]["title"].get<std::string>().size(), 1023u);
  EXPECT_TRUE(info["outline"][0]["pageIndex"].is_null());
  const std::string expected_uri =
      "https://example.com/" + repeat_utf8(chinese, 676);
  EXPECT_EQ(info["outline"][1]["uri"], expected_uri);
  EXPECT_EQ(info["outline"][1]["uri"].get<std::string>().size(), 2048u);
  EXPECT_TRUE(meowo::is_valid_utf8(info["outline"][1]["uri"]));

  const char invalid[] = {'A', static_cast<char>(0xFF),
                          static_cast<char>(0xC0), static_cast<char>(0xAF),
                          'B', '\0'};
  const std::string cleaned =
      meowo::sanitize_utf8_bounded(invalid, 1024);
  EXPECT_TRUE(meowo::is_valid_utf8(cleaned));
  EXPECT_EQ(cleaned, std::string("A") +
                        repeat_utf8("\xEF\xBF\xBD", 3) + "B");
  const char two_invalid[] = {static_cast<char>(0xFF),
                              static_cast<char>(0xFF), '\0'};
  const std::string capped_invalid =
      meowo::sanitize_utf8_bounded(two_invalid, 4);
  EXPECT_EQ(capped_invalid, "\xEF\xBF\xBD");
  const std::string long_chinese = repeat_utf8(chinese, 500);
  EXPECT_EQ(meowo::sanitize_utf8_bounded(long_chinese.c_str(), 1024),
            expected_title);
  EXPECT_EQ(meowo::sanitize_utf8_bounded("abc", 2), "ab");
  EXPECT_TRUE(meowo::sanitize_utf8_bounded(nullptr, 1024).empty());
  EXPECT_TRUE(meowo::sanitize_utf8_bounded("abc", 0).empty());
}

TEST(BookReader, PropagatesOutlineLoadFailureButAllowsAbsentOutline) {
  TempDir temp;
  Core core(temp.path);
  const fs::path cyclic_pdf = temp.path / "cyclic-outline.pdf";
  write_cyclic_outline_pdf(cyclic_pdf);
  const std::string cyclic_id = import_pdf(core, cyclic_pdf);
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_reader_info"},
                               {"documentId", cyclic_id}}),
                    "outline_load_failed");

  const fs::path plain_pdf = temp.path / "no-outline.pdf";
  write_simple_text_pdf(plain_pdf);
  const std::string plain_id = import_pdf(core, plain_pdf);
  const json plain_info = core.call({{"op", "get_book_reader_info"},
                                     {"documentId", plain_id}});
  EXPECT_EQ(plain_info["available"], true);
  EXPECT_EQ(plain_info["reason"], "");
  EXPECT_EQ(plain_info["pageCount"], 1);
  EXPECT_TRUE(plain_info["outline"].empty());
}

TEST(BookReader, RejectsMalformedBookMetadata) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "metadata.pdf";
  write_vector_pdf(pdf);

  const std::string bad_encrypted = import_pdf(core, pdf);
  const fs::path bad_encrypted_db =
      temp.path / "documents" / (bad_encrypted + ".meowo");
  modify_book_json(bad_encrypted_db,
                   [](json& book) { book["encrypted"] = "true"; });
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_reader_info"},
                               {"documentId", bad_encrypted}}),
                    "invalid_document_format");
  EXPECT_CORE_ERROR(core.call({{"op", "open_document"}, {"id", bad_encrypted}}),
                    "invalid_document_format");
  EXPECT_CORE_ERROR(core.call({{"op", "get_page"},
                               {"documentId", bad_encrypted}, {"pageIndex", 0}}),
                    "invalid_document_format");

  const std::string bad_vector = import_pdf(core, pdf);
  const fs::path bad_vector_db =
      temp.path / "documents" / (bad_vector + ".meowo");
  modify_book_json(bad_vector_db, [](json& book) { book["vector"] = 123; });
  EXPECT_CORE_ERROR(core.call({{"op", "open_document"}, {"id", bad_vector}}),
                    "invalid_document_format");

  const std::string bad_count = import_pdf(core, pdf);
  const fs::path bad_count_db =
      temp.path / "documents" / (bad_count + ".meowo");
  modify_book_json(bad_count_db,
                   [](json& book) { book["pageCount"] = "2"; });
  EXPECT_CORE_ERROR(core.call({{"op", "get_book_reader_info"},
                               {"documentId", bad_count}}),
                    "invalid_document_format");
  modify_book_json(bad_count_db, [](json& book) {
    book["pageCount"] = 2;
    book.erase("encrypted");
  });
  EXPECT_CORE_ERROR(core.call({{"op", "open_document"}, {"id", bad_count}}),
                    "invalid_document_format");

  const std::string bad_format = import_pdf(core, pdf);
  const fs::path bad_format_db =
      temp.path / "documents" / (bad_format + ".meowo");
  modify_book_json(bad_format_db,
                   [](json& book) { book["format"] = "txt"; });
  EXPECT_CORE_ERROR(core.call({{"op", "open_document"}, {"id", bad_format}}),
                    "invalid_document_format");
}

TEST(BookReader, EnforcesTextContentLimitOnSaveAndReadGuard) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "text-limit.pdf";
  write_geometry_pdf(pdf);
  const std::string id = import_pdf(core, pdf);
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  ASSERT_EQ(opened["pages"].size(), 2u);
  const std::string page0 = opened["pages"][0]["id"];
  const std::string page1 = opened["pages"][1]["id"];
  const fs::path doc_db = temp.path / "documents" / (id + ".meowo");

  const std::string note_id = "text-limit-note";
  const std::string note_layer = "text-limit-note-layer";
  const std::string max_text(256u * 1024u, 'a');
  json note_page{{"id", note_id}, {"index", 2}, {"width", 300.0},
                 {"height", 400.0}, {"background", "blank"},
                 {"isNotePage", true}, {"sourceIndex", nullptr},
                 {"sourceAssetId", nullptr}, {"body", nullptr},
                 {"textContent", max_text}};
  json layers = json::array();
  layers.push_back(json{{"id", note_layer}, {"pageId", note_id}, {"index", 0},
                        {"name", ""}, {"visible", true}, {"locked", false},
                        {"opacity", 1.0}});
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"upsertPages", json::array({note_page})},
             {"upsertLayers", layers},
             {"pageOrder", json::array({page0, page1, note_id})}});
  const json saved = core.call({{"op", "get_page"}, {"documentId", id},
                                {"pageId", note_id}});
  ASSERT_EQ(saved["textContent"].get<std::string>().size(), 256u * 1024u);
  EXPECT_EQ(saved["textContent"], max_text);

  json oversized = note_page;
  oversized["textContent"] = std::string(256u * 1024u + 1u, 'b');
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"},
                               {"documentId", id},
                               {"upsertPages", json::array({oversized})}}),
                    "bad_request");
  const json after_reject = core.call({{"op", "get_page"}, {"documentId", id},
                                       {"pageId", note_id}});
  EXPECT_EQ(after_reject["textContent"], max_text);

  json omitted = note_page;
  omitted.erase("textContent");
  omitted["width"] = 321.0;
  core.call({{"op", "save_document"}, {"documentId", id},
             {"upsertPages", json::array({omitted})}});
  const json preserved = core.call({{"op", "get_page"}, {"documentId", id},
                                    {"pageId", note_id}});
  EXPECT_NEAR(preserved["width"].get<double>(), 321.0, 0.01);
  EXPECT_EQ(preserved["textContent"], max_text);

  set_page_text_content(doc_db, note_id, std::string(300000, 'b'));
  const json guarded = core.call({{"op", "get_page"}, {"documentId", id},
                                  {"pageId", note_id}});
  ASSERT_EQ(guarded["textContent"].get<std::string>().size(), 256u * 1024u);
  EXPECT_EQ(guarded["textContent"].get<std::string>(),
            std::string(256u * 1024u, 'b'));
}

TEST(BookReader, EnforcesPageJsonBudgetAndLinkCountCaps) {
  TempDir temp;
  Core core(temp.path);
  const fs::path base_path = temp.path / "base-one.pdf";
  write_binary_file(base_path,
                    build_single_page_pdf(
                        "BT /F1 12 Tf 30 360 Td (Base) Tj ET"));

  const std::string cap_id = import_pdf(core, base_path);
  const std::string cap_asset = book_source_asset_id(core, cap_id);
  const fs::path cap_db = temp.path / "documents" / (cap_id + ".meowo");
  replace_asset_bytes(cap_db, cap_asset,
                      build_many_links_pdf(2001,
                                           "https://example.com/cap"));
  const json cap_data = core.call({{"op", "get_book_page_reader_data"},
                                   {"documentId", cap_id},
                                   {"pageIndexes", json::array({0})}});
  EXPECT_TRUE(cap_data["pages"].empty());
  ASSERT_EQ(cap_data["failures"].size(), 1u);
  EXPECT_EQ(cap_data["failures"][0]["index"], 0);
  EXPECT_EQ(cap_data["failures"][0]["error"], "text_layer_too_large");

  const std::string budget_id = import_pdf(core, base_path);
  const std::string budget_asset = book_source_asset_id(core, budget_id);
  const fs::path budget_db =
      temp.path / "documents" / (budget_id + ".meowo");
  const std::string long_uri = make_ascii_uri(2048);
  ASSERT_EQ(long_uri.size(), 2048u);
  replace_asset_bytes(budget_db, budget_asset,
                      build_many_links_pdf(2000, long_uri,
                                           std::string(500, 'x')));
  const json budget_data = core.call({{"op", "get_book_page_reader_data"},
                                      {"documentId", budget_id},
                                      {"pageIndexes", json::array({0})}});
  EXPECT_TRUE(budget_data["pages"].empty());
  ASSERT_EQ(budget_data["failures"].size(), 1u);
  EXPECT_EQ(budget_data["failures"][0]["index"], 0);
  EXPECT_EQ(budget_data["failures"][0]["error"], "text_layer_too_large");
}

TEST(BookReader, SearchFailsOnMalformedContentStreamPage) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "vector.pdf";
  write_vector_pdf(pdf);
  const std::string id = import_pdf(core, pdf);
  const std::string asset = book_source_asset_id(core, id);
  const fs::path doc_db = temp.path / "documents" / (id + ".meowo");
  replace_asset_bytes(doc_db, asset, build_malformed_gstate_pdf());

  const std::set<std::string> temp_before = reader_temp_entries();
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"},
                               {"documentId", id}, {"query", "Good"}}),
                    "page_reader_failed");
  EXPECT_EQ(reader_temp_entries(), temp_before);

  const json data = core.call({{"op", "get_book_page_reader_data"},
                               {"documentId", id},
                               {"pageIndexes", json::array({1})}});
  EXPECT_TRUE(data["pages"].empty());
  ASSERT_EQ(data["failures"].size(), 1u);
  EXPECT_EQ(data["failures"][0]["index"], 1);
  EXPECT_EQ(data["failures"][0]["error"], "page_reader_failed");
}

TEST(BookReader, SearchCancelsDuringPagesAndCleansTemp) {
  TempDir temp;
  Core core(temp.path);
  const fs::path base_path = temp.path / "cancel-base.pdf";
  write_binary_file(base_path,
                    build_single_page_pdf(
                        "BT /F1 12 Tf 30 360 Td (Base) Tj ET"));
  const std::string id = import_pdf(core, base_path);
  const std::string asset = book_source_asset_id(core, id);
  const fs::path doc_db = temp.path / "documents" / (id + ".meowo");
  constexpr int kPageCount = 1500;
  replace_asset_bytes(doc_db, asset,
                      build_multipage_text_pdf(kPageCount, "alpha beta"));
  modify_book_json(doc_db, [](json& book) { book["pageCount"] = 1500; });

  const std::set<std::string> temp_before = reader_temp_entries();
  const fs::path cancel_path = temp.path / "cancel-during-search";
  std::atomic<bool> search_started{false};
  std::atomic<bool> search_finished{false};
  std::atomic<bool> saw_temp{false};
  std::atomic<bool> wrote_cancel{false};
  std::thread watcher([&]() {
    while (!search_started.load(std::memory_order_acquire) &&
           !search_finished.load(std::memory_order_acquire)) {
      std::this_thread::yield();
    }
    // Let the 1500-page vector search start scanning pages, verify zero
    // reader temp directories are created (streamed directly from SQLite BLOB),
    // then signal cooperative cancellation mid-flight.
    std::this_thread::sleep_for(std::chrono::milliseconds(5));
    const std::set<std::string> entries = reader_temp_entries();
    for (const auto& name : entries) {
      if (temp_before.find(name) == temp_before.end()) {
        saw_temp.store(true);
        break;
      }
    }
    if (!search_finished.load(std::memory_order_acquire)) {
      write_binary_file(cancel_path, "cancel");
      wrote_cancel.store(true);
    }
  });

  json result;
  bool threw = false;
  try {
    search_started.store(true, std::memory_order_release);
    result = core.call({{"op", "search_book_text"},
                        {"documentId", id},
                        {"query", "missing"},
                        {"cancelPath", cancel_path.string()}});
  } catch (...) {
    threw = true;
  }
  search_finished.store(true, std::memory_order_release);
  watcher.join();
  EXPECT_FALSE(threw);
  EXPECT_FALSE(saw_temp.load());
  EXPECT_TRUE(wrote_cancel.load());
  EXPECT_EQ(result["cancelled"], true);
  EXPECT_EQ(result["query"], "missing");
  EXPECT_EQ(result["mode"], "vector");
  EXPECT_TRUE(result["matches"].empty());
  EXPECT_EQ(result["truncated"], false);
  EXPECT_EQ(reader_temp_entries(), temp_before);
}

TEST(BookReader, StoredTextSearchFallsBackForUnqualifiedSources) {
  TempDir temp;
  Core core(temp.path);

  // EPUB: stored page text remains searchable after the source asset is gone,
  // and no reader temp directory is created.
  {
    const fs::path epub = fixture_path("sample.epub");
    const std::string id = import_pdf(core, epub);
    const json opened = core.call({{"op", "open_document"}, {"id", id}});
    ASSERT_FALSE(opened["pages"].empty());
    const fs::path doc_db = temp.path / "documents" / (id + ".meowo");
    const std::string asset = opened["document"]["book"]["assetId"];
    set_page_text_content(doc_db, opened["pages"][0]["id"],
                          "Alpha archived page text");
    delete_asset_row(doc_db, asset);
    const std::set<std::string> temp_before = reader_temp_entries();
    const json result = core.call({{"op", "search_book_text"},
                                   {"documentId", id},
                                   {"query", "  alpha ARCHIVED  "},
                                   {"mode", "auto"}});
    EXPECT_EQ(result["query"], "alpha ARCHIVED");
    expect_stored_match_shape(result);
    EXPECT_EQ(result["truncated"], false);
    ASSERT_EQ(result["matches"].size(), 1u);
    EXPECT_EQ(result["matches"][0]["index"], 0);
    EXPECT_EQ(result["matches"][0]["snippet"], "Alpha archived page text");
    EXPECT_EQ(reader_temp_entries(), temp_before);
    EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"},
                                 {"documentId", id}, {"query", "alpha"}}),
                      "vector_unavailable");
    EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"},
                                 {"documentId", id}, {"query", "alpha"},
                                 {"mode", "vector"}}),
                      "vector_unavailable");
  }

  // Metadata-encrypted book falls back to stored text even without a source.
  {
    const fs::path plain = temp.path / "encrypted-fallback-plain.pdf";
    const fs::path encrypted = temp.path / "encrypted-fallback.pdf";
    write_vector_pdf(plain);
    write_encrypted_pdf(plain, encrypted, "secret");
    const json imported =
        core.call({{"op", "import_book"}, {"sourcePath", encrypted.string()},
                   {"password", "secret"}});
    const std::string id = imported["id"];
    const json opened = core.call({{"op", "open_document"}, {"id", id}});
    const fs::path doc_db = temp.path / "documents" / (id + ".meowo");
    set_page_text_content(doc_db, opened["pages"][0]["id"],
                          "Encrypted stored text");
    delete_asset_row(doc_db, opened["document"]["book"]["assetId"]);
    const std::set<std::string> temp_before = reader_temp_entries();
    const json result = core.call({{"op", "search_book_text"},
                                   {"documentId", id},
                                   {"query", "encrypted STORED"},
                                   {"mode", "auto"}});
    expect_stored_match_shape(result);
    ASSERT_EQ(result["matches"].size(), 1u);
    EXPECT_EQ(result["matches"][0]["index"], 0);
    EXPECT_EQ(result["matches"][0]["snippet"], "Encrypted stored text");
    EXPECT_EQ(reader_temp_entries(), temp_before);
    const json info = core.call({{"op", "get_book_reader_info"},
                                 {"documentId", id}});
    EXPECT_EQ(info["available"], false);
    EXPECT_EQ(info["reason"], "encrypted_pdf");
  }

  // Vector PDF above the source-size threshold falls back to stored text.
  {
    const fs::path pdf = temp.path / "large-fallback-source.pdf";
    write_vector_pdf(pdf);
    const std::string id = import_pdf(core, pdf);
    const json opened = core.call({{"op", "open_document"}, {"id", id}});
    const fs::path doc_db = temp.path / "documents" / (id + ".meowo");
    set_page_text_content(doc_db, opened["pages"][0]["id"],
                          "Large source stored text");
    set_asset_size_metadata(doc_db, opened["document"]["book"]["assetId"],
                            200ll * 1024ll * 1024ll);
    const std::set<std::string> temp_before = reader_temp_entries();
    const json result = core.call({{"op", "search_book_text"},
                                   {"documentId", id},
                                   {"query", "stored"},
                                   {"mode", "auto"}});
    expect_stored_match_shape(result);
    ASSERT_EQ(result["matches"].size(), 1u);
    EXPECT_EQ(result["matches"][0]["index"], 0);
    EXPECT_EQ(result["matches"][0]["snippet"], "Large source stored text");
    EXPECT_EQ(reader_temp_entries(), temp_before);
  }

  // Missing source asset makes metadata qualification false and uses stored text.
  {
    const fs::path pdf = temp.path / "missing-fallback-source.pdf";
    write_vector_pdf(pdf);
    const std::string id = import_pdf(core, pdf);
    const json opened = core.call({{"op", "open_document"}, {"id", id}});
    const fs::path doc_db = temp.path / "documents" / (id + ".meowo");
    set_page_text_content(doc_db, opened["pages"][0]["id"],
                          "Missing asset stored text");
    delete_asset_row(doc_db, opened["document"]["book"]["assetId"]);
    const std::set<std::string> temp_before = reader_temp_entries();
    const json result = core.call({{"op", "search_book_text"},
                                   {"documentId", id},
                                   {"query", "missing asset"},
                                   {"mode", "auto"}});
    expect_stored_match_shape(result);
    ASSERT_EQ(result["matches"].size(), 1u);
    EXPECT_EQ(result["matches"][0]["index"], 0);
    EXPECT_EQ(result["matches"][0]["snippet"], "Missing asset stored text");
    EXPECT_EQ(reader_temp_entries(), temp_before);
  }
}

TEST(BookReader, StoredTextSearchReportsUnavailableWithoutSearchableText) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "empty-stored.pdf";
  write_vector_pdf(pdf);
  const std::string id = import_pdf(core, pdf);
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const fs::path doc_db = temp.path / "documents" / (id + ".meowo");
  ASSERT_EQ(opened["pages"].size(), 2u);
  for (const auto& page : opened["pages"]) {
    set_page_text_content(doc_db, page["id"], "");
  }
  modify_book_json(doc_db, [](json& book) {
    book["vector"] = "raster";
    book["vectorFallbackReason"] = "custom_raster_reason";
  });
  const auto expect_no_text = [&]() {
    try {
      core.call({{"op", "search_book_text"},
                 {"documentId", id},
                 {"query", "anything"},
                 {"mode", "auto"}});
      ADD_FAILURE() << "Expected vector_unavailable";
    } catch (const CoreFailure& failure) {
      EXPECT_EQ(failure.code(), "vector_unavailable");
      EXPECT_EQ(failure.message(), "Book has no stored searchable text");
    }
  };
  expect_no_text();

  set_page_text_content(doc_db, opened["pages"][0]["id"],
                        " \t\r\n\xC2\xA0\xE2\x80\xA8\xE3\x80\x80");
  expect_no_text();

  const std::set<std::string> temp_before = reader_temp_entries();
  const fs::path cancel_path = temp.path / "cancel-empty-stored";
  write_binary_file(cancel_path, "cancel");
  const json cancelled = core.call({{"op", "search_book_text"},
                                    {"documentId", id},
                                    {"query", "anything"},
                                    {"mode", "auto"},
                                    {"cancelPath", cancel_path.string()}});
  EXPECT_EQ(cancelled["cancelled"], true);
  EXPECT_EQ(cancelled["mode"], "stored_text");
  EXPECT_EQ(cancelled["query"], "anything");
  EXPECT_TRUE(cancelled["matches"].empty());
  EXPECT_EQ(cancelled["truncated"], false);
  EXPECT_EQ(reader_temp_entries(), temp_before);

  const std::string paged =
      core.call({{"op", "create_document"}, {"title", "Paged"},
                 {"kind", "paged"}})["document"]["id"];
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"},
                               {"documentId", paged}, {"query", "x"},
                               {"mode", "auto"}}),
                    "not_a_book");
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"},
                               {"documentId", "missing-book"},
                               {"query", "x"}, {"mode", "auto"}}),
                    "document_not_found");
}

TEST(BookReader, StoredTextSearchOrdersPagesExcludesNotesAndSkipsIndexes) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "stored-order.pdf";
  write_binary_file(pdf, build_multipage_text_pdf(4, "Base"));
  const std::string id = import_pdf(core, pdf);
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  ASSERT_EQ(opened["pages"].size(), 4u);
  const fs::path doc_db = temp.path / "documents" / (id + ".meowo");
  std::vector<std::string> ids;
  for (const auto& page : opened["pages"]) ids.push_back(page["id"]);
  const std::vector<std::string> snippets = {
      "order beta zero", "order beta one", "order beta two",
      "order beta three"};
  for (size_t i = 0; i < ids.size(); ++i) {
    set_page_text_content(doc_db, ids[i], snippets[i]);
  }
  modify_book_json(doc_db, [](json& book) {
    book["vector"] = "raster";
    book["vectorFallbackReason"] = "custom_raster_reason";
  });

  const std::string note_id = "stored-note-page";
  const std::string note_layer = "stored-note-layer";
  const json note_page{{"id", note_id}, {"index", 4}, {"width", 300.0},
                       {"height", 400.0}, {"background", "blank"},
                       {"isNotePage", true}, {"sourceIndex", nullptr},
                       {"sourceAssetId", nullptr}, {"body", nullptr},
                       {"textContent", "order beta note"}};
  json layers = json::array();
  layers.push_back(json{{"id", note_layer}, {"pageId", note_id}, {"index", 0},
                        {"name", ""}, {"visible", true}, {"locked", false},
                        {"opacity", 1.0}});
  std::vector<std::string> note_order = ids;
  note_order.push_back(note_id);
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"upsertPages", json::array({note_page})},
             {"upsertLayers", layers},
             {"pageOrder", note_order}});
  // Source pages keep their relative page order, so permute stored
  // source_index values directly to verify scan ordering by source_index.
  set_page_source_index_int(doc_db, ids[0], 3);
  set_page_source_index_int(doc_db, ids[1], 0);
  set_page_source_index_int(doc_db, ids[2], 2);
  set_page_source_index_int(doc_db, ids[3], 1);
  const std::vector<std::string> ordered_snippets = {
      snippets[1], snippets[3], snippets[2], snippets[0]};

  const auto search = [&]() {
    return core.call({{"op", "search_book_text"},
                      {"documentId", id},
                      {"query", "order beta"},
                      {"mode", "auto"}});
  };
  {
    const json result = search();
    expect_stored_match_shape(result);
    EXPECT_EQ(result["truncated"], false);
    EXPECT_EQ(match_indexes(result), (std::vector<int>{0, 1, 2, 3}));
    ASSERT_EQ(result["matches"].size(), 4u);
    for (size_t i = 0; i < 4; ++i) {
      EXPECT_EQ(result["matches"][i]["snippet"], ordered_snippets[i]);
    }
  }
  // Negative source_index is filtered by the scan query.
  set_page_source_index_int(doc_db, ids[1], -5);
  {
    const json result = search();
    expect_stored_match_shape(result);
    EXPECT_EQ(match_indexes(result), (std::vector<int>{1, 2, 3}));
  }
  // Non-integer REAL, TEXT and out-of-range INTEGER source indexes are skipped.
  set_page_source_index_double(doc_db, ids[1], 1.5);
  EXPECT_EQ(match_indexes(search()), (std::vector<int>{1, 2, 3}));
  set_page_source_index_text(doc_db, ids[1], "abc");
  EXPECT_EQ(match_indexes(search()), (std::vector<int>{1, 2, 3}));
  set_page_source_index_int(doc_db, ids[1], 99);
  EXPECT_EQ(match_indexes(search()), (std::vector<int>{1, 2, 3}));
  set_page_source_index_int(doc_db, ids[1], 9223372036854775807ll);
  EXPECT_EQ(match_indexes(search()), (std::vector<int>{1, 2, 3}));
  set_page_source_index_int(doc_db, ids[1], 0);
  {
    const json result = search();
    expect_stored_match_shape(result);
    EXPECT_EQ(match_indexes(result), (std::vector<int>{0, 1, 2, 3}));
  }
}

TEST(BookReader, StoredTextSearchFoldsLinesLiteralsCaseAndDirtyUtf8) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "stored-fold.pdf";
  write_vector_pdf(pdf);
  const std::string id = import_pdf(core, pdf);
  json opened = core.call({{"op", "open_document"}, {"id", id}});
  ASSERT_EQ(opened["pages"].size(), 2u);
  const fs::path doc_db = temp.path / "documents" / (id + ".meowo");
  const std::string page0 = opened["pages"][0]["id"];
  const std::string page1 = opened["pages"][1]["id"];
  modify_book_json(doc_db, [](json& book) {
    book["vector"] = "raster";
    book["vectorFallbackReason"] = "custom_raster_reason";
  });
  const auto search = [&](const std::string& query) {
    return core.call({{"op", "search_book_text"},
                      {"documentId", id},
                      {"query", query},
                      {"mode", "auto"}});
  };

  // Cross-line folding uses the native whitespace/control set and is within a
  // single page only; snippet preserves original case.
  set_page_text_content(doc_db, page0, "  Hello\n\tWorld  ");
  set_page_text_content(doc_db, page1, "tail\nend");
  {
    const json result = search("hello world");
    expect_stored_match_shape(result);
    ASSERT_EQ(result["matches"].size(), 1u);
    EXPECT_EQ(result["matches"][0]["index"], 0);
    EXPECT_EQ(result["matches"][0]["snippet"], "Hello World");
    const json cross_page = search("world tail");
    expect_stored_match_shape(cross_page);
    EXPECT_TRUE(cross_page["matches"].empty());
    EXPECT_EQ(cross_page["truncated"], false);
    const json page1_result = search("TAIL END");
    expect_stored_match_shape(page1_result);
    ASSERT_EQ(page1_result["matches"].size(), 1u);
    EXPECT_EQ(page1_result["matches"][0]["index"], 1);
    EXPECT_EQ(page1_result["matches"][0]["snippet"], "tail end");
  }

  // SQL LIKE wildcards and regex metacharacters are literal substrings.
  set_page_text_content(doc_db, page0,
                        "100% done_with.*+?[]() and 50% done");
  set_page_text_content(doc_db, page1, "");
  {
    const json percent = search("%");
    expect_stored_match_shape(percent);
    EXPECT_EQ(percent["matches"].size(), 2u);
    const json underscore = search("_");
    expect_stored_match_shape(underscore);
    ASSERT_EQ(underscore["matches"].size(), 1u);
    EXPECT_EQ(underscore["matches"][0]["snippet"],
              "100% done_with.*+?[]() and 50% done");
    const json regex_chars = search(".*+?[]()");
    expect_stored_match_shape(regex_chars);
    ASSERT_EQ(regex_chars["matches"].size(), 1u);
    const json dot = search(".");
    expect_stored_match_shape(dot);
    ASSERT_EQ(dot["matches"].size(), 1u);
    const json absent = search("doneXwith");
    expect_stored_match_shape(absent);
    EXPECT_TRUE(absent["matches"].empty());
  }

  // Only ASCII A-Z is case-folded; no Unicode/fullwidth folding.
  const std::string sharp_s = "\xC3\x9F";
  const std::string upper_umlauts =
      "\xC3\x84" "\xC3\x96" "\xC3\x9C";
  const std::string lower_umlauts =
      "\xC3\xA4" "\xC3\xB6" "\xC3\xBC";
  const std::string fullwidth_hello =
      "\xEF\xBC\xA8" "\xEF\xBD\x85" "\xEF\xBD\x8C" "\xEF\xBD\x8C" "\xEF\xBD\x8F";
  const std::string fullwidth_hello_lower =
      "\xEF\xBD\x88" "\xEF\xBD\x85" "\xEF\xBD\x8C" "\xEF\xBD\x8C" "\xEF\xBD\x8F";
  set_page_text_content(
      doc_db, page0,
      "Stra" + sharp_s + "e " + fullwidth_hello + " " + upper_umlauts);
  set_page_text_content(doc_db, page1, "");
  {
    const json ascii = search("STRA" + sharp_s + "E");
    expect_stored_match_shape(ascii);
    ASSERT_EQ(ascii["matches"].size(), 1u);
    const std::string snippet = ascii["matches"][0]["snippet"];
    EXPECT_EQ(snippet.substr(0, 11), "Stra" + sharp_s + "e " +
                                         fullwidth_hello.substr(0, 3));
    EXPECT_TRUE(search("STRASSE")["matches"].empty());
    EXPECT_TRUE(search("hello")["matches"].empty());
    const json fullwidth = search(fullwidth_hello);
    expect_stored_match_shape(fullwidth);
    ASSERT_EQ(fullwidth["matches"].size(), 1u);
    EXPECT_TRUE(search(fullwidth_hello_lower)["matches"].empty());
    EXPECT_TRUE(search(lower_umlauts)["matches"].empty());
    const json umlaut = search(upper_umlauts);
    expect_stored_match_shape(umlaut);
    ASSERT_EQ(umlaut["matches"].size(), 1u);
  }

  // Embedded NUL bytes fold to spaces; malformed UTF-8 is replaced safely.
  std::string dirty = "A";
  dirty.push_back('\0');
  dirty += "B \xFF bad \xC3\x28 \xE4\xB8\xAD tail";
  set_page_text_content(doc_db, page0, dirty);
  set_page_text_content(doc_db, page1, "");
  {
    const json nul_result = search("a b");
    expect_stored_match_shape(nul_result);
    ASSERT_EQ(nul_result["matches"].size(), 1u);
    const std::string snippet = nul_result["matches"][0]["snippet"];
    EXPECT_EQ(snippet.rfind("A B ", 0), 0u);
    EXPECT_EQ(snippet.find('\0'), std::string::npos);
    const json invalid = search("bad");
    expect_stored_match_shape(invalid);
    ASSERT_EQ(invalid["matches"].size(), 1u);
    EXPECT_NE(invalid["matches"][0]["snippet"].get<std::string>().find(
                  "\xEF\xBF\xBD"),
              std::string::npos);
    const json chinese = search("\xE4\xB8\xAD");
    expect_stored_match_shape(chinese);
    ASSERT_EQ(chinese["matches"].size(), 1u);
    EXPECT_TRUE(meowo::is_valid_utf8(chinese["matches"][0]["snippet"]));
  }

  // Literal matching is left-to-right and non-overlapping.
  set_page_text_content(doc_db, page0, "aaaaa");
  {
    const json overlapping = search("aa");
    expect_stored_match_shape(overlapping);
    EXPECT_EQ(overlapping["matches"].size(), 2u);
  }

  // Raw stored text is sanitized and truncated to 256 KiB at scalar boundaries.
  const std::string two_byte = "\xC3\xA9";
  set_page_text_content(doc_db, page0,
                        std::string(256u * 1024u - 1u, 'a') + two_byte);
  {
    const json truncated = search(two_byte);
    expect_stored_match_shape(truncated);
    EXPECT_TRUE(truncated["matches"].empty());
    EXPECT_EQ(truncated["truncated"], false);
  }
  set_page_text_content(doc_db, page0,
                        std::string(256u * 1024u - 2u, 'a') + two_byte);
  {
    const json kept = search(two_byte);
    expect_stored_match_shape(kept);
    ASSERT_EQ(kept["matches"].size(), 1u);
    const std::string snippet = kept["matches"][0]["snippet"];
    EXPECT_EQ(count_utf8_scalars(snippet), 160u);
    ASSERT_GE(snippet.size(), 2u);
    EXPECT_EQ(snippet.substr(snippet.size() - 2), two_byte);
  }
}

TEST(BookReader, StoredTextSearchBuildsBoundedSnippets) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "stored-snippets.pdf";
  write_vector_pdf(pdf);
  const std::string id = import_pdf(core, pdf);
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const fs::path doc_db = temp.path / "documents" / (id + ".meowo");
  const std::string page0 = opened["pages"][0]["id"];
  const std::string page1 = opened["pages"][1]["id"];
  modify_book_json(doc_db, [](json& book) {
    book["vector"] = "raster";
    book["vectorFallbackReason"] = "custom_raster_reason";
  });
  set_page_text_content(doc_db, page1, "");
  const auto search = [&](const std::string& query) {
    return core.call({{"op", "search_book_text"},
                      {"documentId", id},
                      {"query", query},
                      {"mode", "auto"}});
  };

  set_page_text_content(doc_db, page0,
                        std::string(300, 'a') + "NEEDLE" +
                            std::string(300, 'b'));
  {
    const json result = search("needle");
    expect_stored_match_shape(result);
    ASSERT_EQ(result["matches"].size(), 1u);
    EXPECT_EQ(result["matches"][0]["snippet"],
              std::string(77, 'a') + "NEEDLE" + std::string(77, 'b'));
  }
  set_page_text_content(doc_db, page0, std::string(300, 'a') + "NEEDLE");
  {
    const json result = search("needle");
    expect_stored_match_shape(result);
    ASSERT_EQ(result["matches"].size(), 1u);
    EXPECT_EQ(result["matches"][0]["snippet"],
              std::string(154, 'a') + "NEEDLE");
  }
  set_page_text_content(doc_db, page0, "NEEDLE" + std::string(300, 'b'));
  {
    const json result = search("needle");
    expect_stored_match_shape(result);
    ASSERT_EQ(result["matches"].size(), 1u);
    EXPECT_EQ(result["matches"][0]["snippet"],
              "NEEDLE" + std::string(154, 'b'));
  }
  {
    const std::string long_match(200, 'q');
    set_page_text_content(doc_db, page0, "zzz" + long_match + "yyy");
    const json result = search(long_match);
    expect_stored_match_shape(result);
    ASSERT_EQ(result["matches"].size(), 1u);
    EXPECT_EQ(result["matches"][0]["snippet"], std::string(160, 'q'));
  }
  {
    const std::string emoji = "\xF0\x9F\x98\x80";  // 4-byte UTF-8 scalar
    const std::string marker = "\xF0\x9F\x98\x8E";
    set_page_text_content(doc_db, page0,
                          repeat_utf8(emoji, 100) + marker +
                              repeat_utf8(emoji, 100));
    const json result = search(marker);
    expect_stored_match_shape(result);
    ASSERT_EQ(result["matches"].size(), 1u);
    const std::string snippet = result["matches"][0]["snippet"];
    EXPECT_EQ(count_utf8_scalars(snippet), 160u);
    EXPECT_EQ(snippet.size(), 640u);
    EXPECT_EQ(snippet, repeat_utf8(emoji, 79) + marker +
                           repeat_utf8(emoji, 80));
  }
  {
    set_page_text_content(doc_db, page0, "   left\t\nmiddle  right   ");
    const json result = search("middle");
    expect_stored_match_shape(result);
    ASSERT_EQ(result["matches"].size(), 1u);
    EXPECT_EQ(result["matches"][0]["snippet"], "left middle right");
  }
}

TEST(BookReader, StoredTextSearchCapsMatchesAndDetectsTruncation) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "stored-caps.pdf";
  write_vector_pdf(pdf);
  const std::string id = import_pdf(core, pdf);
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const fs::path doc_db = temp.path / "documents" / (id + ".meowo");
  const std::string page0 = opened["pages"][0]["id"];
  const std::string page1 = opened["pages"][1]["id"];
  modify_book_json(doc_db, [](json& book) {
    book["vector"] = "raster";
    book["vectorFallbackReason"] = "custom_raster_reason";
  });
  const auto repeated_alpha = [](int count) {
    std::string text;
    for (int i = 0; i < count; ++i) text += "alpha ";
    return text;
  };
  const auto search = [&]() {
    return core.call({{"op", "search_book_text"},
                      {"documentId", id},
                      {"query", "alpha"},
                      {"mode", "auto"}});
  };
  {
    set_page_text_content(doc_db, page0, repeated_alpha(200));
    set_page_text_content(doc_db, page1, "");
    const json exact = search();
    expect_stored_match_shape(exact);
    EXPECT_EQ(exact["matches"].size(), 200u);
    EXPECT_EQ(exact["truncated"], false);
    EXPECT_EQ(match_indexes(exact), std::vector<int>(200u, 0));
  }
  {
    set_page_text_content(doc_db, page0, repeated_alpha(150));
    set_page_text_content(doc_db, page1, repeated_alpha(50));
    const json exact_split = search();
    expect_stored_match_shape(exact_split);
    EXPECT_EQ(exact_split["matches"].size(), 200u);
    EXPECT_EQ(exact_split["truncated"], false);
    std::vector<int> expected(150u, 0);
    expected.insert(expected.end(), 50u, 1);
    EXPECT_EQ(match_indexes(exact_split), expected);
  }
  {
    set_page_text_content(doc_db, page0, repeated_alpha(150));
    set_page_text_content(doc_db, page1, repeated_alpha(51));
    const json capped = search();
    expect_stored_match_shape(capped);
    EXPECT_EQ(capped["matches"].size(), 200u);
    EXPECT_EQ(capped["truncated"], true);
    std::vector<int> expected(150u, 0);
    expected.insert(expected.end(), 50u, 1);
    EXPECT_EQ(match_indexes(capped), expected);
    for (const auto& match : capped["matches"]) {
      EXPECT_NE(match["snippet"].get<std::string>().find("alpha"),
                std::string::npos);
    }
  }
}

TEST(BookReader, AutoSearchKeepsQualifiedSourceErrors) {
  TempDir temp;
  Core core(temp.path);

  // Qualification held, but source bytes are corrupt: original error, no fallback.
  {
    const fs::path pdf = temp.path / "corrupt-auto.pdf";
    write_vector_pdf(pdf);
    const std::string id = import_pdf(core, pdf);
    const json opened = core.call({{"op", "open_document"}, {"id", id}});
    const fs::path doc_db = temp.path / "documents" / (id + ".meowo");
    set_page_text_content(doc_db, opened["pages"][0]["id"],
                          "stored fallback must not be used");
    corrupt_asset_bytes(doc_db, opened["document"]["book"]["assetId"]);
    const std::set<std::string> temp_before = reader_temp_entries();
    EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"},
                                 {"documentId", id}, {"query", "stored"},
                                 {"mode", "auto"}}),
                      "source_open_failed");
    EXPECT_EQ(reader_temp_entries(), temp_before);
  }

  // Qualified source that is actually encrypted surfaces the original error.
  {
    const fs::path plain = temp.path / "actual-encrypted-plain.pdf";
    const fs::path encrypted = temp.path / "actual-encrypted.pdf";
    write_vector_pdf(plain);
    write_encrypted_pdf(plain, encrypted, "secret");
    const fs::path pdf = temp.path / "qualified-encrypted.pdf";
    write_vector_pdf(pdf);
    const std::string id = import_pdf(core, pdf);
    const json opened = core.call({{"op", "open_document"}, {"id", id}});
    const fs::path doc_db = temp.path / "documents" / (id + ".meowo");
    set_page_text_content(doc_db, opened["pages"][0]["id"],
                          "stored fallback must not be used");
    const auto encrypted_bytes =
        meowo::read_small_text_file(encrypted, 1024u * 1024u);
    ASSERT_TRUE(encrypted_bytes.has_value());
    replace_asset_bytes(doc_db, opened["document"]["book"]["assetId"],
                        *encrypted_bytes);
    const std::set<std::string> temp_before = reader_temp_entries();
    try {
      core.call({{"op", "search_book_text"},
                 {"documentId", id}, {"query", "stored"},
                 {"mode", "auto"}});
      ADD_FAILURE() << "Expected vector_unavailable";
    } catch (const CoreFailure& failure) {
      EXPECT_EQ(failure.code(), "vector_unavailable");
      EXPECT_EQ(failure.message(), "Book source is encrypted");
    }
    EXPECT_EQ(reader_temp_entries(), temp_before);
  }

  // Malformed page content and oversized text layers keep original errors.
  {
    const fs::path pdf = temp.path / "malformed-auto.pdf";
    write_vector_pdf(pdf);
    const std::string id = import_pdf(core, pdf);
    const json opened = core.call({{"op", "open_document"}, {"id", id}});
    const fs::path doc_db = temp.path / "documents" / (id + ".meowo");
    set_page_text_content(doc_db, opened["pages"][0]["id"],
                          "stored fallback must not be used");
    replace_asset_bytes(doc_db, opened["document"]["book"]["assetId"],
                        build_malformed_gstate_pdf());
    const std::set<std::string> temp_before = reader_temp_entries();
    EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"},
                                 {"documentId", id}, {"query", "Good"},
                                 {"mode", "auto"}}),
                      "page_reader_failed");
    EXPECT_EQ(reader_temp_entries(), temp_before);
  }
  {
    const fs::path pdf = temp.path / "oversized-auto.pdf";
    write_oversized_text_pdf(pdf);
    const std::string id = import_pdf(core, pdf);
    const json opened = core.call({{"op", "open_document"}, {"id", id}});
    const fs::path doc_db = temp.path / "documents" / (id + ".meowo");
    set_page_text_content(doc_db, opened["pages"][0]["id"],
                          "stored fallback must not be used");
    const std::set<std::string> temp_before = reader_temp_entries();
    EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"},
                                 {"documentId", id}, {"query", "x"},
                                 {"mode", "auto"}}),
                      "text_layer_too_large");
    EXPECT_EQ(reader_temp_entries(), temp_before);
  }
}

TEST(BookReader, StoredTextSearchCancelsAndLeavesNoTempFiles) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "stored-cancel.pdf";
  write_vector_pdf(pdf);
  const std::string id = import_pdf(core, pdf);
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const fs::path doc_db = temp.path / "documents" / (id + ".meowo");
  set_page_text_content(doc_db, opened["pages"][0]["id"],
                        "alpha beta gamma");
  modify_book_json(doc_db, [](json& book) {
    book["vector"] = "raster";
    book["vectorFallbackReason"] = "custom_raster_reason";
  });
  const std::set<std::string> temp_before = reader_temp_entries();
  const fs::path cancel_path = temp.path / "cancel-stored";
  write_binary_file(cancel_path, "cancel");
  const json cancelled = core.call({{"op", "search_book_text"},
                                    {"documentId", id},
                                    {"query", "alpha"},
                                    {"mode", "auto"},
                                    {"cancelPath", cancel_path.string()}});
  EXPECT_EQ(cancelled["cancelled"], true);
  EXPECT_EQ(cancelled["query"], "alpha");
  EXPECT_EQ(cancelled["mode"], "stored_text");
  EXPECT_TRUE(cancelled["matches"].is_array());
  EXPECT_TRUE(cancelled["matches"].empty());
  EXPECT_EQ(cancelled["truncated"], false);
  EXPECT_EQ(reader_temp_entries(), temp_before);

  // Qualified vector cancellation also reports mode vector and cleans temp.
  const fs::path vector_pdf = temp.path / "vector-cancel.pdf";
  write_vector_pdf(vector_pdf);
  const std::string vector_id = import_pdf(core, vector_pdf);
  const fs::path vector_cancel = temp.path / "cancel-vector-auto";
  write_binary_file(vector_cancel, "cancel");
  const std::set<std::string> vector_temp_before = reader_temp_entries();
  const json vector_cancelled =
      core.call({{"op", "search_book_text"},
                 {"documentId", vector_id}, {"query", "Hello"},
                 {"mode", "auto"},
                 {"cancelPath", vector_cancel.string()}});
  EXPECT_EQ(vector_cancelled["cancelled"], true);
  EXPECT_EQ(vector_cancelled["query"], "Hello");
  EXPECT_EQ(vector_cancelled["mode"], "vector");
  EXPECT_TRUE(vector_cancelled["matches"].empty());
  EXPECT_EQ(vector_cancelled["truncated"], false);
  EXPECT_EQ(reader_temp_entries(), vector_temp_before);
}

TEST(BookReader, StoredTextSearchCancelsMidFoldAndMidMatchDeterministically) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "stored-mid-cancel.pdf";
  write_vector_pdf(pdf);
  const std::string id = import_pdf(core, pdf);
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  ASSERT_EQ(opened["pages"].size(), 2u);
  const fs::path doc_db = temp.path / "documents" / (id + ".meowo");
  const std::string page0 = opened["pages"][0]["id"];
  const std::string page1 = opened["pages"][1]["id"];
  modify_book_json(doc_db, [](json& book) {
    book["vector"] = "raster";
    book["vectorFallbackReason"] = "custom_raster_reason";
  });
  const fs::path cancel_path = temp.path / "cancel-seam-path";
  ASSERT_FALSE(fs::exists(cancel_path));
  const auto search = [&](const std::string& query, bool with_cancel) {
    json request{{"op", "search_book_text"},
                 {"documentId", id},
                 {"query", query},
                 {"mode", "auto"}};
    if (with_cancel) request["cancelPath"] = cancel_path.string();
    return core.call(request);
  };
  const std::set<std::string> temp_before = reader_temp_entries();

  // Mid-normalization cancellation after page 0 already produced a hit must
  // discard that partial match. The seam only fires for non-empty cancelPath.
  set_page_text_content(doc_db, page0, "needle alpha");
  set_page_text_content(doc_db, page1, std::string(12000, 'x'));
  {
    const json baseline = search("  needle  ", false);
    expect_stored_match_shape(baseline);
    ASSERT_EQ(baseline["matches"].size(), 1u);
    EXPECT_EQ(baseline["matches"][0]["index"], 0);
    EXPECT_EQ(baseline["matches"][0]["snippet"], "needle alpha");
  }
  {
    StoredCancelProbe probe;
    probe.phase = meowo::StoredSearchCancelPhase::kFold;
    probe.threshold = 8192;
    ScopedStoredCancelHook hook(probe);
    const json result = search("  needle  ", true);
    EXPECT_TRUE(probe.triggered);
    EXPECT_EQ(result["cancelled"], true);
    EXPECT_EQ(result["query"], "needle");
    EXPECT_EQ(result["mode"], "stored_text");
    EXPECT_TRUE(result["matches"].is_array());
    EXPECT_TRUE(result["matches"].empty());
    EXPECT_EQ(result["truncated"], false);
    EXPECT_EQ(reader_temp_entries(), temp_before);
  }
  {
    // Hook reset: default filesystem cancelPath behavior is unchanged.
    const json after_reset = search("  needle  ", true);
    expect_stored_match_shape(after_reset);
    ASSERT_EQ(after_reset["matches"].size(), 1u);
    EXPECT_EQ(after_reset["matches"][0]["index"], 0);
  }

  // Mid-matching cancellation after an earlier hit in the same page must
  // discard partial matches.
  set_page_text_content(doc_db, page0,
                        "needle " + std::string(12000, 'x'));
  set_page_text_content(doc_db, page1, "");
  {
    const json baseline = search("needle", false);
    expect_stored_match_shape(baseline);
    ASSERT_EQ(baseline["matches"].size(), 1u);
    EXPECT_EQ(baseline["matches"][0]["index"], 0);
  }
  {
    StoredCancelProbe probe;
    probe.phase = meowo::StoredSearchCancelPhase::kMatch;
    probe.threshold = 8192;
    ScopedStoredCancelHook hook(probe);
    const json result = search("needle", true);
    EXPECT_TRUE(probe.triggered);
    EXPECT_EQ(result["cancelled"], true);
    EXPECT_EQ(result["query"], "needle");
    EXPECT_EQ(result["mode"], "stored_text");
    EXPECT_TRUE(result["matches"].is_array());
    EXPECT_TRUE(result["matches"].empty());
    EXPECT_EQ(result["truncated"], false);
    EXPECT_EQ(reader_temp_entries(), temp_before);
  }
  {
    const json after_reset = search("needle", true);
    expect_stored_match_shape(after_reset);
    ASSERT_EQ(after_reset["matches"].size(), 1u);
    EXPECT_EQ(after_reset["matches"][0]["index"], 0);
  }
  EXPECT_EQ(reader_temp_entries(), temp_before);
}

TEST(BookReader, ValidatesSearchModeAndKeepsLegacyVectorBehavior) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "mode-vector.pdf";
  write_vector_pdf(pdf);
  const std::string id = import_pdf(core, pdf);
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const fs::path doc_db = temp.path / "documents" / (id + ".meowo");
  set_page_text_content(doc_db, opened["pages"][0]["id"],
                        "stored-only token");

  const json legacy = core.call({{"op", "search_book_text"},
                                 {"documentId", id}, {"query", "Hello"}});
  EXPECT_EQ(legacy["mode"], "vector");
  EXPECT_EQ(legacy["query"], "Hello");
  EXPECT_EQ(legacy["truncated"], false);
  ASSERT_FALSE(legacy["matches"].empty());
  EXPECT_FALSE(legacy["matches"][0]["quads"].empty());
  const json explicit_vector =
      core.call({{"op", "search_book_text"}, {"documentId", id},
                 {"query", "Hello"}, {"mode", "vector"}});
  EXPECT_EQ(legacy, explicit_vector);
  const json explicit_auto =
      core.call({{"op", "search_book_text"}, {"documentId", id},
                 {"query", "Hello"}, {"mode", "auto"}});
  EXPECT_EQ(explicit_auto, legacy);
  const json stored_not_used =
      core.call({{"op", "search_book_text"}, {"documentId", id},
                 {"query", "stored-only"}, {"mode", "auto"}});
  EXPECT_EQ(stored_not_used["mode"], "vector");
  EXPECT_TRUE(stored_not_used["matches"].empty());
  EXPECT_EQ(stored_not_used["truncated"], false);

  const std::vector<json> bad_modes = {
      "stored_text", "", "AUTO", "Vector", " vector", 123, true, false,
      nullptr, json::array(), json::object()};
  for (const auto& bad_mode : bad_modes) {
    EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"},
                                 {"documentId", id}, {"query", "Hello"},
                                 {"mode", bad_mode}}),
                      "bad_request");
  }
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"},
                               {"documentId", id}, {"query", ""},
                               {"mode", "auto"}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"},
                               {"documentId", id}, {"query", " \t\n "},
                               {"mode", "auto"}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"},
                               {"documentId", id}, {"query", std::string(1025, 'a')},
                               {"mode", "auto"}}),
                    "bad_request");
  std::string nul_query = "a";
  nul_query.push_back('\0');
  EXPECT_CORE_ERROR(core.call({{"op", "search_book_text"},
                               {"documentId", id}, {"query", nul_query},
                               {"mode", "auto"}}),
                    "bad_request");
}

TEST(BookReader, StoredTextSearchWorksInReadOnlyAndWorkerModes) {
  TempDir temp;
  std::string epub_id;
  std::string vector_id;
  {
    Core writer(temp.path);
    const fs::path epub = fixture_path("sample.epub");
    epub_id = import_pdf(writer, epub);
    const json epub_opened =
        writer.call({{"op", "open_document"}, {"id", epub_id}});
    const fs::path epub_db = temp.path / "documents" / (epub_id + ".meowo");
    set_page_text_content(epub_db, epub_opened["pages"][0]["id"],
                          "Read only stored marker");
    delete_asset_row(epub_db, epub_opened["document"]["book"]["assetId"]);

    const fs::path pdf = temp.path / "ro-vector.pdf";
    write_vector_pdf(pdf);
    vector_id = import_pdf(writer, pdf);
    const json vector_opened =
        writer.call({{"op", "open_document"}, {"id", vector_id}});
    const fs::path vector_db = temp.path / "documents" / (vector_id + ".meowo");
    set_page_text_content(vector_db, vector_opened["pages"][0]["id"],
                          "Stored must not win for vector");
  }
  Core first(temp.path);
  Core read_only(temp.path);
  EXPECT_EQ(read_only.call({{"op", "workspace_info"}})["readOnly"], true);
  const std::set<std::string> temp_before = reader_temp_entries();
  {
    const json stored = read_only.call({{"op", "search_book_text"},
                                        {"documentId", epub_id},
                                        {"query", "stored marker"},
                                        {"mode", "auto"}});
    expect_stored_match_shape(stored);
    ASSERT_EQ(stored["matches"].size(), 1u);
    EXPECT_EQ(stored["matches"][0]["index"], 0);
    EXPECT_EQ(stored["matches"][0]["snippet"], "Read only stored marker");
  }
  {
    const json vector = read_only.call({{"op", "search_book_text"},
                                        {"documentId", vector_id},
                                        {"query", "Hello"},
                                        {"mode", "auto"}});
    EXPECT_EQ(vector["mode"], "vector");
    ASSERT_FALSE(vector["matches"].empty());
    EXPECT_FALSE(vector["matches"][0]["quads"].empty());
  }
  EXPECT_EQ(reader_temp_entries(), temp_before);
  EXPECT_CORE_ERROR(read_only.call({{"op", "set_setting"}, {"key", "locale"},
                                    {"value", "en"}}),
                    "workspace_read_only");

  Core worker(temp.path, false);
  {
    const json stored = worker.call({{"op", "search_book_text"},
                                     {"documentId", epub_id},
                                     {"query", "stored marker"},
                                     {"mode", "auto"}});
    expect_stored_match_shape(stored);
    ASSERT_EQ(stored["matches"].size(), 1u);
    EXPECT_EQ(stored["matches"][0]["index"], 0);
  }
  {
    const json vector = worker.call({{"op", "search_book_text"},
                                     {"documentId", vector_id},
                                     {"query", "Hello"}, {"mode", "auto"}});
    EXPECT_EQ(vector["mode"], "vector");
    ASSERT_FALSE(vector["matches"].empty());
  }
  EXPECT_EQ(reader_temp_entries(), temp_before);
}

TEST(BookReader, ReadsPageLabelsFromNestedNumberTreeWithoutOutline) {
  TempDir temp;
  Core core(temp.path);
  const int page_count = 6;
  const int base = page_count + 4;
  const std::vector<std::string> tail = {
      "<< /Kids [" + std::to_string(base + 1) + " 0 R " +
          std::to_string(base + 2) + " 0 R] >>",
      "<< /Nums [0 << /S /r /P (pre-) >> 2 << /S /D >>] >>",
      "<< /Nums [4 << /S /A /St 3 >> 5 << /S /a /P <FEFF4E2D6587> >>] >>",
  };
  const fs::path pdf = temp.path / "nested-labels.pdf";
  write_binary_file(
      pdf, build_pages_pdf_with_tail(
               page_count,
               " /PageLabels " + std::to_string(base) + " 0 R", tail));
  const std::string id = import_pdf(core, pdf);
  const json info = core.call(
      {{"op", "get_book_reader_info"}, {"documentId", id}});
  EXPECT_EQ(info["available"], true);
  EXPECT_EQ(info["reason"], "");
  EXPECT_EQ(info["pageCount"], page_count);
  ASSERT_TRUE(info["outline"].is_array());
  EXPECT_TRUE(info["outline"].empty());
  expect_page_labels(info,
                     {"pre-i", "pre-ii", "1", "2", "C",
                      "\xE4\xB8\xAD\xE6\x96\x87"
                      "a"});
}

TEST(BookReader, PageLabelsKeepDuplicatesAndDefaultDecimalFallbacks) {
  TempDir temp;
  Core core(temp.path);
  const auto info_for = [&](const fs::path& path) {
    const std::string id = import_pdf(core, path);
    return core.call({{"op", "get_book_reader_info"}, {"documentId", id}});
  };

  const fs::path duplicates = temp.path / "duplicate-labels.pdf";
  write_labeled_pdf(duplicates, 3, "<< /Nums [0 << /P (dup) >>] >>");
  const json duplicate_info = info_for(duplicates);
  EXPECT_EQ(duplicate_info["available"], true);
  expect_page_labels(duplicate_info, {"dup", "dup", "dup"});

  const fs::path explicit_default = temp.path / "default-labels.pdf";
  write_labeled_pdf(explicit_default, 3, "<< /Nums [0 << /S /D >>] >>");
  const json default_info = info_for(explicit_default);
  EXPECT_EQ(default_info["available"], true);
  expect_page_labels(default_info, {});

  const fs::path direct_default = temp.path / "direct-default-labels.pdf";
  write_binary_file(
      direct_default,
      build_pages_pdf_with_tail(
          2, " /PageLabels << /Nums [0 << /S /D >>] >>", {}));
  const json direct_info = info_for(direct_default);
  EXPECT_EQ(direct_info["available"], true);
  expect_page_labels(direct_info, {});

  const fs::path before_range = temp.path / "before-range-labels.pdf";
  write_labeled_pdf(before_range, 5,
                    "<< /Nums [2 << /S /A /P (App-) >>] >>");
  const json before_info = info_for(before_range);
  EXPECT_EQ(before_info["available"], true);
  expect_page_labels(before_info, {"1", "2", "App-A", "App-B", "App-C"});
}

TEST(BookReader, PageLabelsFallbackForOverlongInvalidAndControlLabels) {
  TempDir temp;
  Core core(temp.path);
  const auto info_for = [&](const fs::path& path) {
    const std::string id = import_pdf(core, path);
    return core.call({{"op", "get_book_reader_info"}, {"documentId", id}});
  };

  const std::string long_prefix(200, 'x');
  const fs::path overlong = temp.path / "overlong-labels.pdf";
  write_labeled_pdf(overlong, 4,
                    "<< /Nums [0 << /S /D /P (" + long_prefix +
                        ") >> 2 << /P (custom) >>] >>");
  const json overlong_info = info_for(overlong);
  EXPECT_EQ(overlong_info["available"], true);
  expect_page_labels(overlong_info, {"1", "2", "custom", "custom"});

  const std::string limit_prefix(128, 'y');
  const std::string over_limit_prefix(129, 'y');
  const fs::path label_limit = temp.path / "label-limit-labels.pdf";
  write_labeled_pdf(label_limit, 2,
                    "<< /Nums [0 << /P (" + limit_prefix + ") >> "
                    "1 << /P (" + over_limit_prefix + ") >>] >>");
  const json label_limit_info = info_for(label_limit);
  EXPECT_EQ(label_limit_info["available"], true);
  expect_page_labels(label_limit_info, {limit_prefix, "2"});

  const fs::path invalid_utf16 = temp.path / "invalid-utf16-labels.pdf";
  write_labeled_pdf(
      invalid_utf16, 2,
      "<< /Nums [0 << /S /D /P <FEFFD800> >>] >>");
  const json invalid_utf16_info = info_for(invalid_utf16);
  EXPECT_EQ(invalid_utf16_info["available"], true);
  expect_page_labels(invalid_utf16_info, {});

  const fs::path control = temp.path / "control-labels.pdf";
  write_labeled_pdf(
      control, 2,
      "<< /Nums [0 << /P <6261640A6C6162656C> >>] >>");
  const json control_info = info_for(control);
  EXPECT_EQ(control_info["available"], true);
  expect_page_labels(control_info, {});

  const fs::path over_pages = temp.path / "over-page-cap-labels.pdf";
  write_labeled_pdf(over_pages, 1, "<< /Nums [0 << /P (custom) >>] >>");
  const std::string over_pages_id = import_pdf(core, over_pages);
  const fs::path over_pages_db =
      temp.path / "documents" / (over_pages_id + ".meowo");
  modify_book_json(over_pages_db, [](json& book) {
    book["pageCount"] = 5001;
  });
  const json over_pages_info = core.call(
      {{"op", "get_book_reader_info"}, {"documentId", over_pages_id}});
  EXPECT_EQ(over_pages_info["available"], true);
  EXPECT_EQ(over_pages_info["pageCount"], 5001);
  expect_page_labels(over_pages_info, {});
  EXPECT_TRUE(over_pages_info["outline"].is_array());
}

TEST(BookReader, PageLabelsRejectMalformedTreesAndKeepOutline) {
  TempDir temp;
  Core core(temp.path);
  const auto check_malformed =
      [&](const std::string& name, const std::string& labels_catalog_ref,
          const std::vector<std::string>& labels_objects,
          int extra_checks = 0) {
        const int page_count = 1;
        const int base = page_count + 4;
        std::vector<std::string> tail = labels_objects;
        const int outline_root = base + static_cast<int>(tail.size());
        const int outline_item = outline_root + 1;
        tail.push_back("<< /Type /Outlines /First " +
                       std::to_string(outline_item) +
                       " 0 R /Last " + std::to_string(outline_item) +
                       " 0 R /Count 1 >>");
        tail.push_back("<< /Title (Keep Outline) /Parent " +
                       std::to_string(outline_root) +
                       " 0 R /Dest [3 0 R /Fit] >>");
        const std::string catalog =
            labels_catalog_ref + " /Outlines " +
            std::to_string(outline_root) + " 0 R";
        const fs::path pdf = temp.path / (name + ".pdf");
        write_binary_file(pdf,
                          build_pages_pdf_with_tail(page_count, catalog, tail));
        const std::string id = import_pdf(core, pdf);
        const json info = core.call(
            {{"op", "get_book_reader_info"}, {"documentId", id}});
        expect_keep_outline(info);
        EXPECT_TRUE(info["pageLabels"].is_array());
        EXPECT_TRUE(info["pageLabels"].empty());
        if (extra_checks > 0) {
          EXPECT_EQ(info["pageCount"], page_count);
        }
      };

  {
    const int base = 5;
    check_malformed("cyclic-labels",
                    " /PageLabels " + std::to_string(base) + " 0 R",
                    {"<< /Kids [" + std::to_string(base) + " 0 R] >>"});
  }
  {
    const int base = 5;
    const int levels = 40;
    std::vector<std::string> objects;
    for (int i = 0; i < levels; ++i) {
      if (i + 1 < levels) {
        objects.push_back("<< /Kids [" + std::to_string(base + i + 1) +
                          " 0 R] >>");
      } else {
        objects.push_back("<< >>");
      }
    }
    check_malformed("deep-labels",
                    " /PageLabels " + std::to_string(base) + " 0 R",
                    objects);
  }
  {
    const int base = 5;
    check_malformed("odd-nums-labels",
                    " /PageLabels " + std::to_string(base) + " 0 R",
                    {"<< /Nums [0 << /S /D >> 1] >>"});
  }
  {
    check_malformed("non-dict-root-labels", " /PageLabels 42", {});
  }
  {
    const int base = 5;
    check_malformed("non-array-kids-labels",
                    " /PageLabels " + std::to_string(base) + " 0 R",
                    {"<< /Kids 7 >>"});
  }
  {
    const int base = 5;
    check_malformed("shared-child-labels",
                    " /PageLabels " + std::to_string(base) + " 0 R",
                    {"<< /Kids [" + std::to_string(base + 1) +
                     " 0 R " + std::to_string(base + 1) + " 0 R] >>",
                     "<< /Nums [0 << /P (x) >>] >>"});
  }
  for (const char* st_value : {"2147483647", "-4", "(x)"}) {
    const int base = 5;
    const std::string body =
        std::string("<< /Nums [0 << /S /D /St ") + st_value + " >>] >>";
    check_malformed(std::string("absurd-st-") +
                        (std::string(st_value).find('(') != std::string::npos
                             ? "string"
                             : st_value),
                    " /PageLabels " + std::to_string(base) + " 0 R",
                    {body});
  }
  {
    const int base = 5;
    std::string nums = "[";
    for (int i = 0; i <= 4096; ++i) {
      if (i > 0) nums += " ";
      nums += std::to_string(i) + " << /S /D >>";
    }
    nums += "]";
    check_malformed("huge-nums-labels",
                    " /PageLabels " + std::to_string(base) + " 0 R",
                    {"<< /Nums " + nums + " >>"});
  }
  {
    const int base = 5;
    std::string kids = "[";
    std::vector<std::string> objects;
    for (int i = 0; i < 4096; ++i) {
      if (i > 0) kids += " ";
      kids += std::to_string(base + 1 + i) + " 0 R";
      objects.push_back("<< >>");
    }
    kids += "]";
    objects.insert(objects.begin(), "<< /Kids " + kids + " >>");
    check_malformed("huge-node-tree-labels",
                    " /PageLabels " + std::to_string(base) + " 0 R",
                    objects);
  }
  (void)temp;
}

TEST(BookReader, PageLabelsSupportMoreThanFiveHundredPages) {
  TempDir temp;
  Core core(temp.path);
  const int page_count = 505;
  const int base = page_count + 4;
  const fs::path pdf = temp.path / "many-pages-labels.pdf";
  write_binary_file(
      pdf, build_pages_pdf_with_tail(
               page_count,
               " /PageLabels " + std::to_string(base) + " 0 R",
               {"<< /Nums [2 << /S /D /P (X) >>] >>"}));
  const std::string id = import_pdf(core, pdf);
  const json info = core.call(
      {{"op", "get_book_reader_info"}, {"documentId", id}});
  EXPECT_EQ(info["available"], true);
  EXPECT_EQ(info["pageCount"], page_count);
  ASSERT_EQ(info["pageLabels"].size(), static_cast<size_t>(page_count));
  EXPECT_EQ(info["pageLabels"][0], "1");
  EXPECT_EQ(info["pageLabels"][1], "2");
  EXPECT_EQ(info["pageLabels"][2], "X1");
  EXPECT_EQ(info["pageLabels"][page_count - 1], "X503");
  for (const auto& value : info["pageLabels"]) {
    const std::string label = value;
    EXPECT_TRUE(meowo::is_valid_utf8(label));
    EXPECT_FALSE(label.empty());
    EXPECT_LE(label.size(), 128u);
  }
}

TEST(BookReader, PageLabelsWorkInReadOnlyAndWorkerModes) {
  TempDir temp;
  std::string id;
  {
    Core writer(temp.path);
    const fs::path pdf = temp.path / "readonly-labels.pdf";
    write_labeled_pdf(pdf, 2, "<< /Nums [0 << /S /R /P (Sec ) >>] >>");
    id = import_pdf(writer, pdf);
  }
  Core first(temp.path);
  Core read_only(temp.path);
  EXPECT_EQ(read_only.call({{"op", "workspace_info"}})["readOnly"], true);
  const json info = read_only.call(
      {{"op", "get_book_reader_info"}, {"documentId", id}});
  EXPECT_EQ(info["available"], true);
  expect_page_labels(info, {"Sec I", "Sec II"});
  Core worker(temp.path, false);
  const json worker_info = worker.call(
      {{"op", "get_book_reader_info"}, {"documentId", id}});
  EXPECT_EQ(worker_info["available"], true);
  expect_page_labels(worker_info, {"Sec I", "Sec II"});
}

TEST(BookReader, RendersReflowableEpubWithDynamicFontSize) {
  TempDir temp;
  std::string epub_id;
  {
    Core writer(temp.path);
    const fs::path epub = fixture_path("sample.epub");
    epub_id = import_pdf(writer, epub);

    const json small_font = writer.call({{"op", "get_epub_reflow_page"},
                                         {"documentId", epub_id},
                                         {"pageIndex", 0},
                                         {"width", 360.0},
                                         {"height", 560.0},
                                         {"fontSize", 11.0}});
    EXPECT_GT(small_font["pageCount"].get<int>(), 0);
    EXPECT_EQ(small_font["pageIndex"].get<int>(), 0);
    EXPECT_NE(small_font["svg"].get<std::string>().find("<svg"), std::string::npos);
    EXPECT_FALSE(small_font["text"].get<std::string>().empty());

    const json large_font = writer.call({{"op", "get_epub_reflow_page"},
                                         {"documentId", epub_id},
                                         {"pageIndex", 0},
                                         {"width", 360.0},
                                         {"height", 560.0},
                                         {"fontSize", 24.0}});
    EXPECT_GE(large_font["pageCount"].get<int>(), small_font["pageCount"].get<int>());
    EXPECT_NE(large_font["svg"].get<std::string>().find("<svg"), std::string::npos);

    // Out-of-range parameters are rejected.
    EXPECT_CORE_ERROR(writer.call({{"op", "get_epub_reflow_page"},
                                   {"documentId", epub_id},
                                   {"fontSize", 4.0}}),
                      "bad_request");
  }

  // Must also work in read-only mode without writes.
  Core holder(temp.path);
  Core ro(temp.path);
  EXPECT_EQ(ro.call({{"op", "workspace_info"}})["readOnly"], true);
  const json ro_page = ro.call({{"op", "get_epub_reflow_page"},
                                {"documentId", epub_id},
                                {"pageIndex", 0},
                                {"width", 400.0},
                                {"height", 640.0},
                                {"fontSize", 16.0}});
  EXPECT_GT(ro_page["pageCount"].get<int>(), 0);
  EXPECT_NE(ro_page["svg"].get<std::string>().find("<svg"), std::string::npos);
}

#endif
