#include "helpers.h"

#include "common/error.h"
#include "common/util.h"
#include "markdown_export.h"

#include <fcntl.h>
#include <sqlite3.h>
#include <sys/file.h>
#include <sys/stat.h>
#include <unistd.h>

#include <fstream>
#include <iterator>
#include <set>
#include <string>
#include <vector>

namespace fs = std::filesystem;
using namespace meowo_test;

namespace {

std::string read_file_bytes(const fs::path& path) {
  std::ifstream in(path, std::ios::binary);
  return std::string((std::istreambuf_iterator<char>(in)),
                     std::istreambuf_iterator<char>());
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

std::set<std::string> snapshot_tree(const fs::path& root) {
  std::set<std::string> entries;
  std::error_code ec;
  for (fs::recursive_directory_iterator it(root, ec), end; !ec && it != end;
       it.increment(ec)) {
    entries.insert(fs::relative(it->path(), root).string());
  }
  return entries;
}

bool has_temp_residue(const fs::path& dir) {
  std::error_code ec;
  for (fs::directory_iterator it(dir, ec), end; !ec && it != end;
       it.increment(ec)) {
    if (it->path().filename().string().find(".tmp-") != std::string::npos) {
      return true;
    }
  }
  return false;
}

void run_doc_sql(const fs::path& db_path, const std::string& sql) {
  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open(db_path.string().c_str(), &db), SQLITE_OK);
  ASSERT_EQ(sqlite3_exec(db, sql.c_str(), nullptr, nullptr, nullptr), SQLITE_OK);
  sqlite3_close(db);
}

void set_page_text_content(const fs::path& db_path, const std::string& page_id,
                           const std::string& text) {
  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open(db_path.string().c_str(), &db), SQLITE_OK);
  sqlite3_stmt* stmt = nullptr;
  ASSERT_EQ(sqlite3_prepare_v2(db, "UPDATE pages SET text_content=? WHERE id=?;",
                               -1, &stmt, nullptr),
            SQLITE_OK);
  sqlite3_bind_text(stmt, 1, text.data(), static_cast<int>(text.size()),
                    SQLITE_TRANSIENT);
  sqlite3_bind_text(stmt, 2, page_id.c_str(), -1, SQLITE_TRANSIENT);
  ASSERT_EQ(sqlite3_step(stmt), SQLITE_DONE);
  EXPECT_EQ(sqlite3_changes(db), 1);
  sqlite3_finalize(stmt);
  sqlite3_close(db);
}

void set_readonly_permissions(const fs::path& root, bool read_only) {
  std::error_code ec;
  const auto dir_perms = read_only
                             ? fs::perms::owner_read | fs::perms::owner_exec |
                                   fs::perms::group_read | fs::perms::group_exec |
                                   fs::perms::others_read | fs::perms::others_exec
                             : fs::perms::owner_all | fs::perms::group_read |
                                   fs::perms::group_exec | fs::perms::others_read |
                                   fs::perms::others_exec;
  const auto file_perms = read_only
                              ? fs::perms::owner_read | fs::perms::group_read |
                                    fs::perms::others_read
                              : fs::perms::owner_read | fs::perms::owner_write |
                                    fs::perms::group_read | fs::perms::others_read;
  const fs::path docs = root / "documents";
  if (fs::exists(docs)) {
    for (const auto& entry : fs::directory_iterator(docs, ec)) {
      if (fs::is_regular_file(entry.path(), ec)) {
        fs::permissions(entry.path(), file_perms, ec);
      }
    }
    fs::permissions(docs, dir_perms, ec);
  }
  const fs::path ws = root / "workspace.sqlite";
  if (fs::exists(ws)) fs::permissions(ws, file_perms, ec);
  for (const char* suffix : {"-wal", "-shm"}) {
    const fs::path p = root / (std::string("workspace.sqlite") + suffix);
    if (fs::exists(p)) fs::permissions(p, file_perms, ec);
  }
  fs::permissions(root, dir_perms, ec);
}

json page_with_body(const std::string& id, int index,
                    const std::string& markdown) {
  return json{{"id", id},
              {"index", index},
              {"width", 595.276},
              {"height", 841.89},
              {"background", "blank"},
              {"isNotePage", false},
              {"sourceIndex", nullptr},
              {"sourceAssetId", nullptr},
              {"body", json{{"type", "text"}, {"markdown", markdown}}}};
}

json blank_page(const std::string& id, int index) {
  return json{{"id", id},
              {"index", index},
              {"width", 595.276},
              {"height", 841.89},
              {"background", "blank"},
              {"isNotePage", false},
              {"sourceIndex", nullptr},
              {"sourceAssetId", nullptr},
              {"body", nullptr}};
}

json layer_write(const std::string& id, const std::string& page_id, int index,
                 bool visible = true, bool locked = false) {
  return json{{"id", id},        {"pageId", page_id}, {"index", index},
              {"name", ""},      {"visible", visible}, {"locked", locked},
              {"opacity", 1.0}};
}

json element_item(const std::string& id, const std::string& layer_id, int index,
                  const json& data) {
  return json{{"id", id}, {"layerId", layer_id}, {"index", index}, {"data", data}};
}

json stroke_data(const std::string& id, bool highlighter = false) {
  return json{{"id", id},
              {"type", "stroke"},
              {"color", "#0000FF"},
              {"width", 2.0},
              {"opacity", 1.0},
              {"highlighter", highlighter},
              {"points", json::array({json::array({10.0, 20.0, 1.0}),
                                      json::array({30.0, 40.0, 1.0})})}};
}

json text_data(const std::string& id, double x, double y,
               const std::string& markdown) {
  return json{{"id", id},      {"type", "text"}, {"x", x},   {"y", y},
              {"w", 200.0},    {"h", 60.0},      {"markdown", markdown}};
}

json image_data(const std::string& id) {
  return json{{"id", id},     {"type", "image"}, {"assetId", "asset-img"},
              {"x", 10.0},    {"y", 10.0},      {"w", 100.0},
              {"h", 100.0}};
}

json attachment_data(const std::string& id) {
  return json{{"id", id},         {"type", "attachment"},
              {"assetId", "asset-att"}, {"name", "file.bin"},
              {"mime", "application/octet-stream"}, {"size", 12},
              {"x", 10.0},        {"y", 10.0},
              {"w", 100.0},       {"h", 40.0},
              {"opacity", 1.0}};
}

}  // namespace

TEST(MarkdownExport, ExportsPagedDocumentDeterministicMarkdown) {
  TempDir temp;
  Core core(temp.path);
  const json created = core.call(
      {{"op", "create_document"}, {"title", "Notes\nTitle\x01"},
       {"kind", "paged"}});
  const std::string id = created["document"]["id"];
  const std::string page0 = created["pages"][0]["id"];
  const json page_json = core.call(
      {{"op", "get_page"}, {"documentId", id}, {"pageId", page0}});
  const std::string layer0 = page_json["layers"][0]["id"];

  // Stored reading progress/bookmarks/settings are never part of the export.
  core.call({{"op", "set_setting"}, {"key", "reading." + id},
             {"value", "SECRET PROGRESS"}});
  core.call({{"op", "set_setting"}, {"key", "bookmarks." + id},
             {"value", "SECRET BOOKMARK"}});

  const std::string body_markdown =
      "# Body Heading\n\nBody *markdown* stays verbatim.";
  core.call(
      {{"op", "save_document"},
       {"documentId", id},
       {"upsertPages",
        json::array({page_with_body(page0, 0, body_markdown),
                     blank_page("page-two", 1),
                     page_with_body("page-three", 2, "Only page three body")})},
       {"upsertLayers",
        json::array({layer_write("locked-layer", page0, 1, true, true),
                     layer_write("hidden-layer0", page0, 2, false, false),
                     layer_write("page-two-layer", "page-two", 0),
                     layer_write("page-two-hidden", "page-two", 1, false, false),
                     layer_write("page-three-layer", "page-three", 0)})},
       {"upsertElements",
        json::array(
            {element_item("st-visible", layer0, 0, stroke_data("st-visible")),
             element_item("st-highlighter", layer0, 1,
                          stroke_data("st-highlighter", true)),
             element_item("img-visible", layer0, 2, image_data("img-visible")),
             element_item("att-visible", layer0, 3,
                          attachment_data("att-visible")),
             element_item("tx-a", layer0, 4,
                          text_data("tx-a", 20.0, 50.0, "Same coordinate B")),
             element_item("tx-b", layer0, 5,
                          text_data("tx-b", 100.0, 50.0, "Same y right")),
             element_item("tx-0-same", layer0, 6,
                          text_data("tx-0-same", 20.0, 50.0,
                                    "Same coordinate A")),
             element_item("tx-top", "locked-layer", 0,
                          text_data("tx-top", 300.0, 10.0, "Top text")),
             element_item("tx-locked", "locked-layer", 1,
                          text_data("tx-locked", 10.0, 100.0,
                                    "Locked text box")),
             element_item("hidden-stroke", "hidden-layer0", 0,
                          stroke_data("hidden-stroke")),
             element_item("hidden-text", "hidden-layer0", 1,
                          text_data("hidden-text", 0.0, 0.0,
                                    "Hidden text must not export")),
             element_item("hidden-image", "hidden-layer0", 2,
                          image_data("hidden-image")),
             element_item("hidden-attachment", "hidden-layer0", 3,
                          attachment_data("hidden-attachment")),
             element_item("hidden-on-two", "page-two-hidden", 0,
                          text_data("hidden-on-two", 0.0, 0.0,
                                    "should not show"))})}});

  const fs::path doc_file = temp.path / "documents" / (id + ".meowo");
  const std::string doc_before = read_file_bytes(doc_file);
  const fs::path target = temp.path / "notes.md";
  const json result = core.call(
      {{"op", "export_markdown"}, {"documentId", id},
       {"targetPath", target.string()}});

  const std::string expected =
      "# Notes Title\n"
      "\n"
      "## Page 1\n"
      "\n"
      "# Body Heading\n"
      "\n"
      "Body *markdown* stays verbatim.\n"
      "\n"
      "Top text\n"
      "\n"
      "Same coordinate A\n"
      "\n"
      "Same coordinate B\n"
      "\n"
      "Same y right\n"
      "\n"
      "Locked text box\n"
      "\n"
      "Annotations: 2 stroke(s), 5 text box(es), 1 image(s), 1 attachment(s)\n"
      "\n"
      "## Page 3\n"
      "\n"
      "Only page three body\n";
  const std::string output = read_file_bytes(target);
  EXPECT_EQ(output, expected);
  EXPECT_EQ(result["path"], target.string());
  EXPECT_EQ(result["size"].get<int64_t>(),
            static_cast<int64_t>(expected.size()));
  EXPECT_EQ(static_cast<int64_t>(fs::file_size(target)),
            static_cast<int64_t>(expected.size()));
  EXPECT_TRUE(meowo::is_valid_utf8(output));
  EXPECT_EQ(output.find("Hidden"), std::string::npos);
  EXPECT_EQ(output.find("should not show"), std::string::npos);
  EXPECT_EQ(output.find("## Page 2"), std::string::npos);
  EXPECT_EQ(output.find("points"), std::string::npos);
  EXPECT_EQ(output.find("st-visible"), std::string::npos);
  EXPECT_EQ(output.find("asset-img"), std::string::npos);
  EXPECT_EQ(output.find("SECRET"), std::string::npos);
  EXPECT_EQ(read_file_bytes(doc_file), doc_before);
  EXPECT_FALSE(has_temp_residue(temp.path));
}

TEST(MarkdownExport, ExportsMinimalEmptyTitleAndPlainInfiniteHeading) {
  TempDir temp;
  Core core(temp.path);

  const json empty = core.call(
      {{"op", "create_document"}, {"title", "   "}, {"kind", "paged"}});
  const std::string empty_id = empty["document"]["id"];
  const fs::path empty_target = temp.path / "empty.md";
  const json empty_result =
      core.call({{"op", "export_markdown"}, {"documentId", empty_id},
                 {"targetPath", empty_target.string()}});
  EXPECT_EQ(read_file_bytes(empty_target), "# Untitled\n");
  EXPECT_EQ(empty_result["size"].get<int64_t>(),
            static_cast<int64_t>(std::string("# Untitled\n").size()));

  const json infinite = core.call(
      {{"op", "create_document"}, {"title", "Infinite Notes"},
       {"kind", "infinite"}});
  const std::string infinite_id = infinite["document"]["id"];
  const std::string page_id = infinite["pages"][0]["id"];
  const json page = core.call(
      {{"op", "get_page"}, {"documentId", infinite_id}, {"pageId", page_id}});
  const std::string layer = page["layers"][0]["id"];
  core.call({{"op", "save_document"}, {"documentId", infinite_id},
             {"upsertElements",
              json::array({element_item("canvas-text", layer, 0,
                                        text_data("canvas-text", 10.0, 10.0,
                                                  "Canvas text"))})}});
  const fs::path infinite_target = temp.path / "infinite.md";
  const json infinite_result =
      core.call({{"op", "export_markdown"}, {"documentId", infinite_id},
                 {"targetPath", infinite_target.string()}});
  const std::string infinite_expected =
      "# Infinite Notes\n"
      "\n"
      "## Page 1\n"
      "\n"
      "Canvas text\n"
      "\n"
      "Annotations: 0 stroke(s), 1 text box(es), 0 image(s), 0 attachment(s)\n";
  EXPECT_EQ(read_file_bytes(infinite_target), infinite_expected);
  EXPECT_EQ(infinite_result["size"].get<int64_t>(),
            static_cast<int64_t>(infinite_expected.size()));
}

TEST(MarkdownExport, TargetSafetyOverwriteErrorsAndCorruptCleanup) {
  TempDir temp;
  Core core(temp.path);
  const std::string id =
      core.call({{"op", "create_document"}, {"title", "Safety"},
                 {"kind", "paged"}})["document"]["id"];
  const fs::path fresh = temp.path / "fresh.md";
  const json result = core.call(
      {{"op", "export_markdown"}, {"documentId", id},
       {"targetPath", fresh.string()}});
  EXPECT_EQ(result["path"], fresh.string());
  EXPECT_EQ(result["size"].get<int64_t>(),
            static_cast<int64_t>(std::string("# Safety\n").size()));
  EXPECT_EQ(read_file_bytes(fresh), "# Safety\n");

  write_binary_file(fresh, "OLD-IMPORTANT");
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"}, {"documentId", id},
                               {"targetPath", fresh.string()}}),
                    "target_exists");
  EXPECT_EQ(read_file_bytes(fresh), "OLD-IMPORTANT");
  EXPECT_FALSE(has_temp_residue(temp.path));

  const json replaced = core.call(
      {{"op", "export_markdown"}, {"documentId", id},
       {"targetPath", fresh.string()}, {"overwrite", true}});
  EXPECT_EQ(replaced["path"], fresh.string());
  EXPECT_EQ(replaced["size"].get<int64_t>(),
            static_cast<int64_t>(std::string("# Safety\n").size()));
  EXPECT_EQ(read_file_bytes(fresh), "# Safety\n");
  EXPECT_FALSE(has_temp_residue(temp.path));

  const fs::path empty_dir = temp.path / "target_dir";
  fs::create_directories(empty_dir);
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"}, {"documentId", id},
                               {"targetPath", empty_dir.string()}}),
                    "target_exists");
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"}, {"documentId", id},
                               {"targetPath", empty_dir.string()},
                               {"overwrite", true}}),
                    "target_exists");
  EXPECT_TRUE(fs::is_directory(empty_dir));
  EXPECT_FALSE(has_temp_residue(temp.path));

  const fs::path victim = temp.path / "victim.txt";
  write_binary_file(victim, "VICTIM");
  const fs::path link = temp.path / "link.md";
  fs::create_symlink(victim, link);
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"}, {"documentId", id},
                               {"targetPath", link.string()}}),
                    "target_exists");
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"}, {"documentId", id},
                               {"targetPath", link.string()},
                               {"overwrite", true}}),
                    "target_exists");
  EXPECT_TRUE(fs::is_symlink(link));
  EXPECT_EQ(read_file_bytes(victim), "VICTIM");
  EXPECT_FALSE(has_temp_residue(temp.path));

  const fs::path fifo = temp.path / "target.fifo";
  ASSERT_EQ(::mkfifo(fifo.string().c_str(), 0644), 0);
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"}, {"documentId", id},
                               {"targetPath", fifo.string()}}),
                    "target_exists");
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"}, {"documentId", id},
                               {"targetPath", fifo.string()},
                               {"overwrite", true}}),
                    "target_exists");
  struct stat fifo_stat {};
  ASSERT_EQ(::lstat(fifo.string().c_str(), &fifo_stat), 0);
  EXPECT_TRUE(S_ISFIFO(fifo_stat.st_mode));
  EXPECT_FALSE(has_temp_residue(temp.path));

  const fs::path missing_parent = temp.path / "no-such-dir" / "out.md";
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"}, {"documentId", id},
                               {"targetPath", missing_parent.string()}}),
                    "target_directory_missing");
  EXPECT_FALSE(fs::exists(missing_parent.parent_path()));
  EXPECT_FALSE(has_temp_residue(temp.path));

  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"},
                               {"documentId", "missing"},
                               {"targetPath", (temp.path / "missing.md").string()}}),
                    "document_not_found");
  EXPECT_FALSE(fs::exists(temp.path / "missing.md"));

  const fs::path unused = temp.path / "unused.md";
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"},
                               {"targetPath", unused.string()}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"}, {"documentId", id}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"}, {"documentId", 1},
                               {"targetPath", unused.string()}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"}, {"documentId", id},
                               {"targetPath", 1}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"}, {"documentId", id},
                               {"targetPath", ""}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"}, {"documentId", id},
                               {"targetPath", unused.string()},
                               {"overwrite", "true"}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"}, {"documentId", id},
                               {"targetPath", unused.string()},
                               {"overwrite", nullptr}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"}, {"documentId", id},
                               {"targetPath", unused.string()},
                               {"extra", true}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"},
                               {"documentId", "../bad"},
                               {"targetPath", unused.string()}}),
                    "bad_request");
  std::string nul_target = unused.string();
  nul_target.push_back('\0');
  nul_target += ".x";
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"}, {"documentId", id},
                               {"targetPath", nul_target}}),
                    "bad_request");
  EXPECT_FALSE(fs::exists(unused));
  EXPECT_FALSE(has_temp_residue(temp.path));

  // Corrupt document database.
  const std::string bad_id =
      core.call({{"op", "create_document"}, {"title", "Corrupt"},
                 {"kind", "paged"}})["document"]["id"];
  write_binary_file(temp.path / "documents" / (bad_id + ".meowo"),
                    "not-a-sqlite-database");
  const fs::path bad_target = temp.path / "bad.md";
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"},
                               {"documentId", bad_id},
                               {"targetPath", bad_target.string()}}),
                    "invalid_document_format");
  EXPECT_FALSE(fs::exists(bad_target));
  EXPECT_FALSE(has_temp_residue(temp.path));

  // Corruption encountered after the temp file starts writing must clean the
  // temp and preserve an existing target.
  const json body_created =
      core.call({{"op", "create_document"}, {"title", "CorruptBody"},
                 {"kind", "paged"}});
  const std::string body_id = body_created["document"]["id"];
  const std::string body_page = body_created["pages"][0]["id"];
  core.call({{"op", "save_document"}, {"documentId", body_id},
             {"upsertPages",
              json::array({page_with_body(body_page, 0, "Original body")})}});
  const fs::path body_doc = temp.path / "documents" / (body_id + ".meowo");
  run_doc_sql(body_doc, "UPDATE pages SET body_json='not-json';");
  const fs::path old_target = temp.path / "old-target.md";
  write_binary_file(old_target, "KEEP-ME");
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"},
                               {"documentId", body_id},
                               {"targetPath", old_target.string()},
                               {"overwrite", true}}),
                    "invalid_document_format");
  EXPECT_EQ(read_file_bytes(old_target), "KEEP-ME");
  EXPECT_FALSE(has_temp_residue(temp.path));

  // Malformed visible text element data is also rejected as a format error.
  const json text_created =
      core.call({{"op", "create_document"}, {"title", "CorruptText"},
                 {"kind", "paged"}});
  const std::string text_id = text_created["document"]["id"];
  const std::string text_page = text_created["pages"][0]["id"];
  const json text_page_json = core.call(
      {{"op", "get_page"}, {"documentId", text_id}, {"pageId", text_page}});
  const std::string text_layer = text_page_json["layers"][0]["id"];
  core.call({{"op", "save_document"}, {"documentId", text_id},
             {"upsertElements",
              json::array({element_item("bad-text", text_layer, 0,
                                        text_data("bad-text", 10.0, 10.0,
                                                  "Text"))})}});
  run_doc_sql(temp.path / "documents" / (text_id + ".meowo"),
              "UPDATE elements SET data_json='not-json' WHERE id='bad-text';");
  const fs::path text_target = temp.path / "bad-text.md";
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"},
                               {"documentId", text_id},
                               {"targetPath", text_target.string()}}),
                    "invalid_document_format");
  EXPECT_FALSE(fs::exists(text_target));
  EXPECT_FALSE(has_temp_residue(temp.path));
}

TEST(MarkdownExport, ReadOnlyHandleAndWorkerFallbackExportWithoutWrites) {
  if (::geteuid() == 0) {
    GTEST_SKIP() << "permission failure checks skipped as root";
  }
  TempDir library;
  TempDir scratch;
  std::string id;
  std::string page_id;
  {
    Core owner(library.path);
    const json created = owner.call({{"op", "create_document"},
                                     {"title", "ReadOnly Export"},
                                     {"kind", "paged"}});
    id = created["document"]["id"];
    page_id = created["pages"][0]["id"];
    owner.call({{"op", "save_document"}, {"documentId", id},
                {"upsertPages", json::array({page_with_body(
                                    page_id, 0, "Body from read-only")})}});

    const std::set<std::string> files_before = snapshot_tree(library.path);
    const fs::path doc_file = library.path / "documents" / (id + ".meowo");
    const std::string workspace_before =
        read_file_bytes(library.path / "workspace.sqlite");
    const std::string doc_before = read_file_bytes(doc_file);
    Core second(library.path);
    EXPECT_EQ(second.call({{"op", "workspace_info"}})["readOnly"], true);
    const fs::path target = scratch.path / "readonly.md";
    const json exported =
        second.call({{"op", "export_markdown"}, {"documentId", id},
                     {"targetPath", target.string()}});
    const std::string expected =
        "# ReadOnly Export\n\n## Page 1\n\nBody from read-only\n";
    EXPECT_EQ(exported["path"], target.string());
    EXPECT_EQ(exported["size"].get<int64_t>(),
              static_cast<int64_t>(expected.size()));
    EXPECT_EQ(read_file_bytes(target), expected);
    EXPECT_CORE_ERROR(second.call({{"op", "rename_document"}, {"id", id},
                                   {"title", "Nope"}}),
                      "workspace_read_only");
    EXPECT_EQ(snapshot_tree(library.path), files_before);
    EXPECT_EQ(read_file_bytes(library.path / "workspace.sqlite"),
              workspace_before);
    EXPECT_EQ(read_file_bytes(doc_file), doc_before);
  }

  set_readonly_permissions(library.path, true);
  const std::set<std::string> files_before = snapshot_tree(library.path);
  const fs::path doc_file = library.path / "documents" / (id + ".meowo");
  const std::string workspace_before =
      read_file_bytes(library.path / "workspace.sqlite");
  const std::string doc_before = read_file_bytes(doc_file);
  const fs::path worker_target = scratch.path / "worker.md";
  {
    Core worker(library.path, false);
    EXPECT_EQ(worker.call({{"op", "workspace_info"}})["readOnly"], true);
    const json exported =
        worker.call({{"op", "export_markdown"}, {"documentId", id},
                     {"targetPath", worker_target.string()}});
    const std::string expected =
        "# ReadOnly Export\n\n## Page 1\n\nBody from read-only\n";
    EXPECT_EQ(exported["size"].get<int64_t>(),
              static_cast<int64_t>(expected.size()));
    EXPECT_EQ(read_file_bytes(worker_target), expected);
    EXPECT_CORE_ERROR(worker.call({{"op", "set_setting"}, {"key", "locale"},
                                   {"value", "en"}}),
                      "workspace_read_only");
  }
  EXPECT_EQ(snapshot_tree(library.path), files_before);
  EXPECT_FALSE(fs::exists(library.path / "workspace.sqlite-wal"));
  EXPECT_FALSE(fs::exists(library.path / "workspace.sqlite-shm"));
  EXPECT_EQ(read_file_bytes(library.path / "workspace.sqlite"), workspace_before);
  EXPECT_EQ(read_file_bytes(doc_file), doc_before);
  set_readonly_permissions(library.path, false);
}

TEST(MarkdownExport, StreamsMultiPageDocumentWithAccurateSize) {
  TempDir temp;
  Core core(temp.path);
  const json created = core.call(
      {{"op", "create_document"}, {"title", "Streaming"}, {"kind", "paged"}});
  const std::string id = created["document"]["id"];
  const std::string page0 = created["pages"][0]["id"];
  const json page0_json = core.call(
      {{"op", "get_page"}, {"documentId", id}, {"pageId", page0}});
  const std::string layer0 = page0_json["layers"][0]["id"];
  (void)layer0;

  constexpr int kPages = 24;
  std::string chunk;
  chunk.reserve(16 * 1024);
  while (chunk.size() < 16 * 1024) {
    chunk += "stream line 0123456789abcdef\n";
  }
  json pages = json::array();
  json layers = json::array();
  pages.push_back(
      page_with_body(page0, 0, "PageMarker-0\n" + chunk + "EndMarker-0"));
  for (int i = 1; i < kPages; ++i) {
    const std::string pid = "stream-page-" + std::to_string(i);
    const std::string lid = "stream-layer-" + std::to_string(i);
    pages.push_back(page_with_body(
        pid, i, "PageMarker-" + std::to_string(i) + "\n" + chunk + "EndMarker-" +
                    std::to_string(i)));
    layers.push_back(layer_write(lid, pid, 0));
  }
  core.call({{"op", "save_document"}, {"documentId", id},
             {"upsertPages", pages}, {"upsertLayers", layers}});

  const fs::path target = temp.path / "stream.md";
  const json result = core.call(
      {{"op", "export_markdown"}, {"documentId", id},
       {"targetPath", target.string()}});
  const std::string output = read_file_bytes(target);
  EXPECT_EQ(result["size"].get<int64_t>(),
            static_cast<int64_t>(output.size()));
  EXPECT_EQ(static_cast<int64_t>(fs::file_size(target)),
            static_cast<int64_t>(output.size()));
  EXPECT_GT(output.size(), static_cast<size_t>(kPages) * 16u * 1024u);
  EXPECT_TRUE(meowo::is_valid_utf8(output));
  EXPECT_EQ(output.rfind("# Streaming\n", 0), 0u);
  for (int i = 0; i < kPages; ++i) {
    EXPECT_NE(output.find("## Page " + std::to_string(i + 1) + "\n"),
              std::string::npos);
    EXPECT_NE(output.find("PageMarker-" + std::to_string(i) + "\n"),
              std::string::npos);
    EXPECT_NE(output.find("EndMarker-" + std::to_string(i)),
              std::string::npos);
  }
  EXPECT_FALSE(has_temp_residue(temp.path));
}

TEST(MarkdownExport, ExclusiveTempOpenNeverRemovesPreexistingPaths) {
  TempDir temp;
  Core core(temp.path);
  const std::string id =
      core.call({{"op", "create_document"}, {"title", "Collision"},
                 {"kind", "paged"}})["document"]["id"];
  const fs::path doc_file = temp.path / "documents" / (id + ".meowo");

  const auto expect_storage_failure = [&](const fs::path& temp_target) {
    bool failed = false;
    try {
      (void)meowo::write_markdown_notes_export(doc_file, temp_target);
    } catch (const meowo::CoreError& error) {
      failed = true;
      EXPECT_EQ(error.code(), "storage_export_failed");
    }
    EXPECT_TRUE(failed);
  };

  const fs::path existing = temp.path / "collision.md.tmp-existing";
  write_binary_file(existing, "DO-NOT-DELETE");
  expect_storage_failure(existing);
  EXPECT_EQ(read_file_bytes(existing), "DO-NOT-DELETE");

  const fs::path victim = temp.path / "victim.txt";
  write_binary_file(victim, "VICTIM");
  const fs::path link = temp.path / "collision-link.md.tmp-existing";
  fs::create_symlink(victim, link);
  expect_storage_failure(link);
  EXPECT_TRUE(fs::is_symlink(link));
  EXPECT_EQ(read_file_bytes(victim), "VICTIM");

  const fs::path dir = temp.path / "collision-dir.md.tmp-existing";
  fs::create_directories(dir);
  expect_storage_failure(dir);
  EXPECT_TRUE(fs::is_directory(dir));
}

TEST(MarkdownExport, RejectsNonStrictBodyJsonAndPreservesTarget) {
  TempDir temp;
  Core core(temp.path);
  const std::string id =
      core.call({{"op", "create_document"}, {"title", "BodyStrict"},
                 {"kind", "paged"}})["document"]["id"];
  const fs::path doc_file = temp.path / "documents" / (id + ".meowo");
  const fs::path target = temp.path / "strict.md";

  const std::vector<std::pair<std::string, std::string>> corruptions = {
      {"UPDATE pages SET body_json='';", "empty string"},
      {"UPDATE pages SET body_json='[]';", "array"},
      {"UPDATE pages SET body_json='{\"markdown\":123}';",
       "non-string markdown"},
      {"UPDATE pages SET body_json='{\"markdown\":null}';", "null markdown"},
      {"UPDATE pages SET body_json='{\"type\":\"text\"}';",
       "missing markdown"},
      {"UPDATE pages SET body_json='not-json';", "malformed json"},
  };
  for (const auto& [sql, label] : corruptions) {
    SCOPED_TRACE(label);
    run_doc_sql(doc_file, sql);
    EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"},
                                 {"documentId", id},
                                 {"targetPath", target.string()}}),
                      "invalid_document_format");
    EXPECT_FALSE(fs::exists(target));
    EXPECT_FALSE(has_temp_residue(temp.path));
  }

  run_doc_sql(doc_file, "UPDATE pages SET body_json='{\"markdown\":123}';");
  write_binary_file(target, "KEEP-ME");
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"}, {"documentId", id},
                               {"targetPath", target.string()},
                               {"overwrite", true}}),
                    "invalid_document_format");
  EXPECT_EQ(read_file_bytes(target), "KEEP-ME");
  EXPECT_FALSE(has_temp_residue(temp.path));

  run_doc_sql(
      doc_file,
      "UPDATE pages SET body_json='{\"type\":\"text\","
      "\"markdown\":\"Recovered body\"}';");
  const std::string recovered =
      "# BodyStrict\n\n## Page 1\n\nRecovered body\n";
  const json ok = core.call({{"op", "export_markdown"},
                             {"documentId", id},
                             {"targetPath", target.string()},
                             {"overwrite", true}});
  EXPECT_EQ(read_file_bytes(target), recovered);
  EXPECT_EQ(ok["size"].get<int64_t>(),
            static_cast<int64_t>(recovered.size()));

  // Normal pages without body store SQL NULL, which remains absent/valid.
  run_doc_sql(doc_file, "UPDATE pages SET body_json=NULL;");
  const fs::path null_target = temp.path / "null-body.md";
  const json empty = core.call({{"op", "export_markdown"},
                                {"documentId", id},
                                {"targetPath", null_target.string()}});
  EXPECT_EQ(read_file_bytes(null_target), "# BodyStrict\n");
  EXPECT_EQ(empty["size"].get<int64_t>(),
            static_cast<int64_t>(std::string("# BodyStrict\n").size()));
}

TEST(MarkdownExport, RejectsMalformedPageIndexes) {
  TempDir temp;
  Core core(temp.path);
  const std::string id =
      core.call({{"op", "create_document"}, {"title", "IndexStrict"},
                 {"kind", "paged"}})["document"]["id"];
  const fs::path doc_file = temp.path / "documents" / (id + ".meowo");
  const fs::path target = temp.path / "index.md";

  const std::vector<std::pair<std::string, std::string>> corruptions = {
      {"UPDATE pages SET page_index='abc';", "text"},
      {"UPDATE pages SET page_index=0.5;", "real"},
      {"UPDATE pages SET page_index=-1;", "negative"},
      {"UPDATE pages SET page_index=9223372036854775807;", "int64 max"},
      {"UPDATE pages SET page_index=5;", "gap"},
  };
  for (const auto& [sql, label] : corruptions) {
    SCOPED_TRACE(label);
    run_doc_sql(doc_file, "UPDATE pages SET page_index=0;");
    run_doc_sql(doc_file, sql);
    EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"},
                                 {"documentId", id},
                                 {"targetPath", target.string()}}),
                      "invalid_document_format");
    EXPECT_FALSE(fs::exists(target));
    EXPECT_FALSE(has_temp_residue(temp.path));
  }
  run_doc_sql(doc_file, "UPDATE pages SET page_index=0;");
  const fs::path ok_target = temp.path / "index-ok.md";
  core.call({{"op", "export_markdown"}, {"documentId", id},
             {"targetPath", ok_target.string()}});
  EXPECT_EQ(read_file_bytes(ok_target), "# IndexStrict\n");

  core.call({{"op", "save_document"},
             {"documentId", id},
             {"upsertPages", json::array({blank_page("dup-page", 1)})},
             {"upsertLayers",
              json::array({layer_write("dup-layer", "dup-page", 0)})}});
  run_doc_sql(doc_file,
              "UPDATE pages SET page_index=0 WHERE id='dup-page';");
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"},
                               {"documentId", id},
                               {"targetPath", target.string()}}),
                    "invalid_document_format");
  EXPECT_FALSE(fs::exists(target));
  EXPECT_FALSE(has_temp_residue(temp.path));
  run_doc_sql(doc_file,
              "UPDATE pages SET page_index=5 WHERE id='dup-page';");
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"},
                               {"documentId", id},
                               {"targetPath", target.string()}}),
                    "invalid_document_format");
  EXPECT_FALSE(fs::exists(target));
  EXPECT_FALSE(has_temp_residue(temp.path));
}

TEST(MarkdownExport, WhitespaceOnlyVisibleTextBoxCountsButIsNotEmitted) {
  TempDir temp;
  Core core(temp.path);
  const json created = core.call(
      {{"op", "create_document"}, {"title", "Whitespace Box"},
       {"kind", "paged"}});
  const std::string id = created["document"]["id"];
  const std::string page_id = created["pages"][0]["id"];
  const json page = core.call(
      {{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
  const std::string layer = page["layers"][0]["id"];
  core.call(
      {{"op", "save_document"},
       {"documentId", id},
       {"upsertPages", json::array({blank_page("ws-only-page", 1)})},
       {"upsertLayers",
        json::array({layer_write("ws-only-layer", "ws-only-page", 0)})},
       {"upsertElements",
        json::array(
            {element_item("ws-box", layer, 0,
                          text_data("ws-box", 10.0, 10.0, "  \n\t ")),
             element_item("visible-box", layer, 1,
                          text_data("visible-box", 20.0, 50.0, "Visible box")),
             element_item("ws-only-box", "ws-only-layer", 0,
                          text_data("ws-only-box", 10.0, 10.0, " \t\n "))})}});
  const fs::path target = temp.path / "ws.md";
  core.call({{"op", "export_markdown"}, {"documentId", id},
             {"targetPath", target.string()}});
  const std::string expected =
      "# Whitespace Box\n"
      "\n"
      "## Page 1\n"
      "\n"
      "Visible box\n"
      "\n"
      "Annotations: 0 stroke(s), 2 text box(es), 0 image(s), 0 attachment(s)\n"
      "\n"
      "## Page 2\n"
      "\n"
      "Annotations: 0 stroke(s), 1 text box(es), 0 image(s), 0 attachment(s)\n";
  EXPECT_EQ(read_file_bytes(target), expected);
}

TEST(MarkdownExport, TextElementCoordinatesDefaultAndRejectInvalidTypes) {
  TempDir temp;
  Core core(temp.path);
  const json created = core.call(
      {{"op", "create_document"}, {"title", "Coords"}, {"kind", "paged"}});
  const std::string id = created["document"]["id"];
  const std::string page_id = created["pages"][0]["id"];
  const json page = core.call(
      {{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
  const std::string layer = page["layers"][0]["id"];
  const json default_box = {
      {"id", "coord-default"}, {"type", "text"}, {"markdown", "Default coords"}};
  const json null_box = {{"id", "coord-null"}, {"type", "text"},
                         {"x", nullptr}, {"y", nullptr},
                         {"markdown", "Null coords"}};
  core.call(
      {{"op", "save_document"},
       {"documentId", id},
       {"upsertElements",
        json::array(
            {element_item("coord-before", layer, 0,
                          text_data("coord-before", 10.0, 39.0, "Before")),
             element_item("coord-default", layer, 1, default_box),
             element_item("coord-null", layer, 2, null_box),
             element_item("coord-after", layer, 3,
                          text_data("coord-after", 50.0, 41.0, "After"))})}});
  const fs::path target = temp.path / "coords.md";
  core.call({{"op", "export_markdown"}, {"documentId", id},
             {"targetPath", target.string()}});
  const std::string expected =
      "# Coords\n"
      "\n"
      "## Page 1\n"
      "\n"
      "Before\n"
      "\n"
      "Default coords\n"
      "\n"
      "Null coords\n"
      "\n"
      "After\n"
      "\n"
      "Annotations: 0 stroke(s), 4 text box(es), 0 image(s), 0 attachment(s)\n";
  EXPECT_EQ(read_file_bytes(target), expected);

  const fs::path doc_file = temp.path / "documents" / (id + ".meowo");
  run_doc_sql(doc_file,
              "UPDATE elements SET data_json="
              "'{\"id\":\"coord-before\",\"type\":\"text\",\"x\":\"oops\","
              "\"y\":39.0,\"markdown\":\"Before\"}' "
              "WHERE id='coord-before';");
  const fs::path bad_target = temp.path / "coords-bad.md";
  EXPECT_CORE_ERROR(core.call({{"op", "export_markdown"}, {"documentId", id},
                               {"targetPath", bad_target.string()}}),
                    "invalid_document_format");
  EXPECT_FALSE(fs::exists(bad_target));
  EXPECT_FALSE(has_temp_residue(temp.path));
}

TEST(MarkdownExport, RejectsInvalidUtf8RequestFieldsViaAbi) {
  TempDir temp;
  Core core(temp.path);
  const std::string id =
      core.call({{"op", "create_document"}, {"title", "Abi"},
                 {"kind", "paged"}})["document"]["id"];
  std::string code;
  std::string raw_target = "{\"op\":\"export_markdown\",\"documentId\":\"" +
                           id + "\",\"targetPath\":\"" +
                           temp.path.string() + "/invalid-";
  raw_target.push_back(static_cast<char>(0xFF));
  raw_target += "\"}";
  const json bad_target = raw_invoke(core, raw_target, code);
  EXPECT_EQ(bad_target, nullptr);
  EXPECT_EQ(code, "bad_request");

  std::string raw_doc =
      "{\"op\":\"export_markdown\",\"documentId\":\"doc-";
  raw_doc.push_back(static_cast<char>(0xFF));
  raw_doc += "\",\"targetPath\":\"" + temp.path.string() + "/valid.md\"}";
  const json bad_doc = raw_invoke(core, raw_doc, code);
  EXPECT_EQ(bad_doc, nullptr);
  EXPECT_EQ(code, "bad_request");
  EXPECT_FALSE(has_temp_residue(temp.path));
}

#ifdef MEOWO_HAS_MUPDF
TEST(MarkdownExport, BookMetadataFencedSourceFallbackAndZeroAnnotationOmission) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "book.pdf";
  write_vector_pdf(pdf);
  const json imported = core.call({{"op", "import_book"},
                                   {"sourcePath", pdf.string()},
                                   {"title", "Book Notes"}});
  const std::string id = imported["id"];
  const fs::path doc_file = temp.path / "documents" / (id + ".meowo");
  modify_book_json(doc_file, [](json& book) {
    book["title"] = "Original\nTitle";
    book["author"] = " Alice\r\nBob\x01 ";
  });
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  ASSERT_EQ(opened["pages"].size(), 2u);
  const std::string p0 = opened["pages"][0]["id"];
  const json page0 = core.call(
      {{"op", "get_page"}, {"documentId", id}, {"pageId", p0}});
  const std::string layer0 = page0["layers"][0]["id"];
  core.call({{"op", "save_document"}, {"documentId", id},
             {"upsertElements",
              json::array({element_item("src-stroke", layer0, 0,
                                        stroke_data("src-stroke"))})}});
  std::string source_text = "Alpha ``` beta\n";
  source_text += "```` gamma ";
  source_text.push_back(static_cast<char>(0xFF));
  source_text += "\ndelta\n";
  set_page_text_content(doc_file, p0, source_text);

  const fs::path target = temp.path / "book.md";
  const json result = core.call(
      {{"op", "export_markdown"}, {"documentId", id},
       {"targetPath", target.string()}});
  const std::string expected =
      "# Book Notes\n"
      "\n"
      "> Author: Alice Bob\n"
      "> Original title: Original Title\n"
      "> Source: PDF \xC2\xB7 2 pages\n"
      "\n"
      "## Page 1 (Source)\n"
      "\n"
      "Annotations: 1 stroke(s), 0 text box(es), 0 image(s), 0 attachment(s)\n"
      "\n"
      "Source text:\n"
      "\n"
      "`````\n"
      "Alpha ``` beta\n"
      "```` gamma \xEF\xBF\xBD\n"
      "delta\n"
      "`````\n";
  const std::string output = read_file_bytes(target);
  EXPECT_EQ(output, expected);
  EXPECT_EQ(result["size"].get<int64_t>(),
            static_cast<int64_t>(expected.size()));
  EXPECT_TRUE(meowo::is_valid_utf8(output));
  // Source page 2 has stored text ("Page Two") but no visible annotations.
  EXPECT_EQ(output.find("Page Two"), std::string::npos);
  EXPECT_EQ(output.find("## Page 2"), std::string::npos);
}

TEST(MarkdownExport, BookNotePagesAndWhitespaceSourceTextStayDeterministic) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "notes.pdf";
  write_vector_pdf(pdf);
  const json imported = core.call({{"op", "import_book"},
                                   {"sourcePath", pdf.string()},
                                   {"title", "Note Book"}});
  const std::string id = imported["id"];
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  ASSERT_EQ(opened["pages"].size(), 2u);
  const std::string p0 = opened["pages"][0]["id"];
  const std::string p1 = opened["pages"][1]["id"];
  const json page0 = core.call(
      {{"op", "get_page"}, {"documentId", id}, {"pageId", p0}});
  const std::string layer0 = page0["layers"][0]["id"];
  const json note_page{
      {"id", "note-page"},
      {"index", 1},
      {"width", 300.0},
      {"height", 400.0},
      {"background", "blank"},
      {"isNotePage", true},
      {"sourceIndex", nullptr},
      {"sourceAssetId", nullptr},
      {"body", json{{"type", "text"}, {"markdown", "Note body"}}},
      {"textContent", "NOTE STORED TEXT IGNORED"}};
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"upsertPages", json::array({note_page})},
             {"upsertLayers",
              json::array({layer_write("note-layer", "note-page", 0)})},
             {"pageOrder", json::array({p0, "note-page", p1})}});
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"upsertElements",
              json::array({element_item("note-text", "note-layer", 0,
                                        text_data("note-text", 10.0, 10.0,
                                                  "Note text box"))})}});
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"upsertElements",
              json::array({element_item("src-ink", layer0, 0,
                                        stroke_data("src-ink"))})}});
  const fs::path doc_file = temp.path / "documents" / (id + ".meowo");
  set_page_text_content(doc_file, p0, "  \n\t ");
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"upsertLayers",
              json::array({layer_write("src-hidden", p1, 1, false, false)})},
             {"upsertElements",
              json::array({element_item("hidden-src-ink", "src-hidden", 0,
                                        stroke_data("hidden-src-ink"))})}});

  const fs::path target = temp.path / "notes.md";
  const json result = core.call(
      {{"op", "export_markdown"}, {"documentId", id},
       {"targetPath", target.string()}});
  const std::string expected =
      "# Note Book\n"
      "\n"
      "> Source: PDF \xC2\xB7 2 pages\n"
      "\n"
      "## Page 1 (Source)\n"
      "\n"
      "Annotations: 1 stroke(s), 0 text box(es), 0 image(s), 0 attachment(s)\n"
      "\n"
      "## Page 2 (Note)\n"
      "\n"
      "Note body\n"
      "\n"
      "Note text box\n"
      "\n"
      "Annotations: 0 stroke(s), 1 text box(es), 0 image(s), 0 attachment(s)\n";
  const std::string output = read_file_bytes(target);
  EXPECT_EQ(output, expected);
  EXPECT_EQ(result["size"].get<int64_t>(),
            static_cast<int64_t>(expected.size()));
  EXPECT_EQ(output.find("Source text:"), std::string::npos);
  EXPECT_EQ(output.find("```"), std::string::npos);
  EXPECT_EQ(output.find("NOTE STORED TEXT IGNORED"), std::string::npos);
  // Source page 3 only has a hidden annotation and stored "Page Two".
  EXPECT_EQ(output.find("Page Two"), std::string::npos);
  EXPECT_EQ(output.find("## Page 3"), std::string::npos);
}

TEST(MarkdownExport, BookSourceTextTruncatesAtUtf8Boundary) {
  TempDir temp;
  Core core(temp.path);
  const fs::path pdf = temp.path / "cap.pdf";
  write_vector_pdf(pdf);
  const json imported = core.call({{"op", "import_book"},
                                   {"sourcePath", pdf.string()},
                                   {"title", "Cap Book"}});
  const std::string id = imported["id"];
  const fs::path doc_file = temp.path / "documents" / (id + ".meowo");
  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  const std::string p0 = opened["pages"][0]["id"];
  const json page0 = core.call(
      {{"op", "get_page"}, {"documentId", id}, {"pageId", p0}});
  const std::string layer0 = page0["layers"][0]["id"];
  core.call({{"op", "save_document"}, {"documentId", id},
             {"upsertElements",
              json::array({element_item("cap-stroke", layer0, 0,
                                        stroke_data("cap-stroke"))})}});
  std::string source_text(256u * 1024u - 2u, 'a');
  source_text += "\xC3\xA9";  // 2-byte UTF-8 scalar exactly at 256 KiB.
  source_text += "EXTRA-BEYOND-CAP\n";
  set_page_text_content(doc_file, p0, source_text);

  const fs::path target = temp.path / "cap.md";
  const json result = core.call({{"op", "export_markdown"},
                                 {"documentId", id},
                                 {"targetPath", target.string()}});
  const std::string output = read_file_bytes(target);
  EXPECT_TRUE(meowo::is_valid_utf8(output));
  EXPECT_EQ(result["size"].get<int64_t>(),
            static_cast<int64_t>(output.size()));
  const std::string capped = source_text.substr(0, 256u * 1024u);
  EXPECT_NE(output.find(capped), std::string::npos);
  EXPECT_EQ(output.find("EXTRA-BEYOND-CAP"), std::string::npos);
  EXPECT_EQ(output.find("\xEF\xBF\xBD"), std::string::npos);
  EXPECT_NE(output.find(std::string(1024, 'a')), std::string::npos);
}

TEST(MarkdownExport, BookMetadataHandlesSingularPageCountAndEpubFormat) {
  TempDir temp;
  Core core(temp.path);

  const fs::path pdf = temp.path / "singular.pdf";
  write_vector_pdf(pdf);
  const json pdf_imported =
      core.call({{"op", "import_book"},
                 {"sourcePath", pdf.string()},
                 {"title", "Singular Book"}});
  const std::string pdf_id = pdf_imported["id"];
  const fs::path pdf_doc = temp.path / "documents" / (pdf_id + ".meowo");
  modify_book_json(pdf_doc, [](json& book) {
    book["title"] = "";
    book["author"] = "";
    book["pageCount"] = 1;
  });
  const fs::path pdf_target = temp.path / "singular.md";
  core.call({{"op", "export_markdown"},
             {"documentId", pdf_id},
             {"targetPath", pdf_target.string()}});
  EXPECT_EQ(read_file_bytes(pdf_target),
            "# Singular Book\n\n> Source: PDF \xC2\xB7 1 page\n");

  const fs::path epub = fixture_path("sample.epub");
  ASSERT_TRUE(fs::exists(epub));
  const json epub_imported =
      core.call({{"op", "import_book"},
                 {"sourcePath", epub.string()},
                 {"title", "EPUB Notes"}});
  const std::string epub_id = epub_imported["id"];
  const fs::path epub_doc = temp.path / "documents" / (epub_id + ".meowo");
  modify_book_json(epub_doc, [](json& book) {
    book["title"] = "";
    book["author"] = "";
  });
  const json epub_opened =
      core.call({{"op", "open_document"}, {"id", epub_id}});
  const int64_t page_count =
      epub_opened["document"]["book"]["pageCount"].get<int64_t>();
  ASSERT_GT(page_count, 0);
  const fs::path epub_target = temp.path / "epub.md";
  core.call({{"op", "export_markdown"},
             {"documentId", epub_id},
             {"targetPath", epub_target.string()}});
  const std::string expected_epub =
      "# EPUB Notes\n\n> Source: EPUB \xC2\xB7 " +
      std::to_string(page_count) +
      (page_count == 1 ? " page\n" : " pages\n");
  EXPECT_EQ(read_file_bytes(epub_target), expected_epub);
}
#endif
