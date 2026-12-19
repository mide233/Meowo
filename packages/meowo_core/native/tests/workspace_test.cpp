#include "helpers.h"

#include "common/util.h"

#include <fcntl.h>
#include <sqlite3.h>
#include <sys/file.h>
#include <unistd.h>

#include <atomic>
#include <chrono>
#include <fstream>
#include <iterator>
#include <set>
#include <string>
#include <thread>
#include <vector>

namespace fs = std::filesystem;
using namespace meowo_test;

namespace {

std::set<std::string> snapshot_tree(const fs::path& root) {
  std::set<std::string> entries;
  std::error_code ec;
  for (fs::recursive_directory_iterator it(root, ec), end; !ec && it != end;
       it.increment(ec)) {
    entries.insert(fs::relative(it->path(), root).string());
  }
  return entries;
}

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

void run_sql(const fs::path& path, const std::string& sql) {
  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open(path.string().c_str(), &db), SQLITE_OK);
  ASSERT_EQ(sqlite3_exec(db, sql.c_str(), nullptr, nullptr, nullptr), SQLITE_OK);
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
      if (fs::is_regular_file(entry.path(), ec)) fs::permissions(entry.path(), file_perms, ec);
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

}  // namespace

TEST(Workspace, CreatesOpensRenamesFavoritesAndTrashesDocument) {
  TempDir temp;
  Core core(temp.path);
  const json info = core.call({{"op", "workspace_info"}});
  EXPECT_EQ(info["schema"], 2);
  EXPECT_EQ(info["documentSchema"], 2);
  EXPECT_EQ(info["readOnly"], false);

  const json created = core.call({{"op", "create_document"},
                                  {"title", "  Physics 101  "},
                                  {"kind", "paged"},
                                  {"paper", {{"preset", "A5"}, {"landscape", true},
                                             {"background", "ruled"}}}});
  const json& doc = created["document"];
  ASSERT_EQ(created["pages"].size(), 1u);
  EXPECT_EQ(doc["title"], "Physics 101");
  EXPECT_EQ(doc["kind"], "paged");
  EXPECT_EQ(doc["book"], nullptr);
  EXPECT_NEAR(doc["paper"]["width"].get<double>(), 595.276, 0.01);
  EXPECT_NEAR(doc["paper"]["height"].get<double>(), 419.528, 0.01);
  ASSERT_EQ(created["pages"][0]["background"], "ruled");
  const std::string id = doc["id"];

  const json listed = core.call({{"op", "list_documents"}});
  ASSERT_EQ(listed["items"].size(), 1u);
  EXPECT_EQ(listed["items"][0]["id"], id);
  EXPECT_EQ(listed["items"][0]["pageCount"], 1);

  const json renamed = core.call({{"op", "rename_document"}, {"id", id}, {"title", "Linear Algebra"}});
  EXPECT_EQ(renamed["title"], "Linear Algebra");

  json fav = core.call({{"op", "toggle_favorite"}, {"id", id}});
  EXPECT_EQ(fav["favorite"], true);
  fav = core.call({{"op", "toggle_favorite"}, {"id", id}});
  EXPECT_EQ(fav["favorite"], false);

  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  EXPECT_EQ(opened["document"]["title"], "Linear Algebra");
  ASSERT_EQ(opened["pages"].size(), 1u);

  core.call({{"op", "delete_document"}, {"id", id}});
  EXPECT_TRUE(core.call({{"op", "list_documents"}})["items"].empty());
  const json trash = core.call({{"op", "list_documents"}, {"trash", true}});
  ASSERT_EQ(trash["items"].size(), 1u);
  EXPECT_EQ(trash["items"][0]["id"], id);
  core.call({{"op", "restore_document"}, {"id", id}});
  ASSERT_EQ(core.call({{"op", "list_documents"}})["items"].size(), 1u);

  core.call({{"op", "delete_document"}, {"id", id}});
  core.call({{"op", "purge_document"}, {"id", id}});
  EXPECT_TRUE(core.call({{"op", "list_documents"}, {"trash", true}})["items"].empty());
  EXPECT_FALSE(fs::exists(temp.path / "documents" / (id + ".meowo")));
}

TEST(Workspace, TitleTruncationKeepsValidUtf8AndCatalogUsable) {
  TempDir temp;
  Core core(temp.path);
  std::string cjk;
  for (int i = 0; i < 167; ++i) cjk += "\xe4\xb8\xad";  // 501 UTF-8 bytes
  const json created =
      core.call({{"op", "create_document"}, {"title", cjk}, {"kind", "paged"}});
  const std::string truncated = created["document"]["title"];
  EXPECT_EQ(truncated.size(), 498u);
  std::string expected_cjk;
  for (int i = 0; i < 166; ++i) expected_cjk += "\xe4\xb8\xad";
  EXPECT_EQ(truncated, expected_cjk);
  EXPECT_NO_THROW(created.dump());

  const std::string emoji = "\xf0\x9f\x93\x98";  // U+1F4D8, 4 bytes
  std::string many_emoji;
  for (int i = 0; i < 126; ++i) many_emoji += emoji;
  const json emoji_capped =
      core.call({{"op", "create_document"}, {"title", many_emoji}, {"kind", "paged"}});
  const std::string emoji_title = emoji_capped["document"]["title"];
  EXPECT_EQ(emoji_title.size(), 500u);
  std::string expected_emoji;
  for (int i = 0; i < 125; ++i) expected_emoji += emoji;
  EXPECT_EQ(emoji_title, expected_emoji);
  EXPECT_NO_THROW(emoji_capped.dump());

  const json plain =
      core.call({{"op", "create_document"}, {"title", "Plain"}, {"kind", "paged"}});
  EXPECT_EQ(plain["document"]["title"], "Plain");

  const json listed = core.call({{"op", "list_documents"}});
  ASSERT_EQ(listed["items"].size(), 3u);
  EXPECT_EQ(core.call({{"op", "search"}, {"query", "中"}})["items"].size(), 1u);
  const std::string id = created["document"]["id"];
  const json renamed =
      core.call({{"op", "rename_document"}, {"id", id}, {"title", cjk + "后缀"}});
  EXPECT_EQ(renamed["title"].get<std::string>().size(), 498u);
  EXPECT_EQ(core.call({{"op", "list_documents"}})["items"].size(), 3u);
}

TEST(Workspace, FoldersBulkActionsAndEmptyTrash) {
  TempDir temp;
  Core core(temp.path);
  const json a = core.call({{"op", "create_document"}, {"title", "A"}, {"kind", "paged"}});
  const json b = core.call({{"op", "create_document"}, {"title", "B"}, {"kind", "infinite"}});
  const std::string ida = a["document"]["id"];
  const std::string idb = b["document"]["id"];

  const json f1 = core.call({{"op", "create_folder"}, {"name", "School"}});
  const json f2 = core.call({{"op", "create_folder"}, {"name", "Term 1"}, {"parentId", f1["id"]}});
  const json f3 = core.call({{"op", "create_folder"}, {"name", "Week 1"}, {"parentId", f2["id"]}});
  EXPECT_CORE_ERROR(core.call({{"op", "create_folder"}, {"name", "Too deep"}, {"parentId", f3["id"]}}),
                    "folder_depth_limit");
  EXPECT_EQ(core.call({{"op", "list_folders"}})["items"].size(), 3u);

  core.call({{"op", "move_document"}, {"id", ida}, {"folderId", f1["id"]}});
  const json in_folder = core.call({{"op", "list_documents"}, {"folderId", f1["id"]}});
  ASSERT_EQ(in_folder["items"].size(), 1u);
  EXPECT_EQ(in_folder["items"][0]["id"], ida);

  const json bulk = core.call({{"op", "bulk_document_action"},
                               {"ids", {ida, idb}},
                               {"action", "favorite"}});
  EXPECT_EQ(bulk["updated"], 2);
  EXPECT_EQ(core.call({{"op", "list_documents"}, {"favorites", true}})["items"].size(), 2u);

  core.call({{"op", "bulk_document_action"}, {"ids", {ida, idb}}, {"action", "move"},
             {"folderId", f2["id"]}});
  EXPECT_EQ(core.call({{"op", "list_documents"}, {"folderId", f2["id"]}})["items"].size(), 2u);

  const json renamed = core.call({{"op", "rename_folder"}, {"id", f2["id"]}, {"name", "Semester"}});
  EXPECT_EQ(renamed["name"], "Semester");
  core.call({{"op", "delete_folder"}, {"id", f1["id"]}});
  // Child folder f2 is promoted to top level; deleted folder's documents move
  // to unclassified (B is in f2, A was moved to f2 too).
  core.call({{"op", "delete_folder"}, {"id", f2["id"]}});
  const json folders = core.call({{"op", "list_folders"}})["items"];
  ASSERT_EQ(folders.size(), 1u);
  EXPECT_EQ(folders[0]["id"], f3["id"]);
  EXPECT_EQ(core.call({{"op", "list_documents"}})["items"].size(), 2u);

  core.call({{"op", "bulk_document_action"}, {"ids", {ida, idb}}, {"action", "trash"}});
  const json emptied = core.call({{"op", "empty_trash"}});
  EXPECT_EQ(emptied["count"], 2);
  EXPECT_TRUE(core.call({{"op", "list_documents"}})["items"].empty());
  EXPECT_TRUE(core.call({{"op", "list_documents"}, {"trash", true}})["items"].empty());
}

TEST(Workspace, SettingsSearchAndCatalogReconciliation) {
  TempDir temp;
  std::string id;
  {
    Core core(temp.path);
    core.call({{"op", "set_setting"}, {"key", "locale"}, {"value", "zh"}});
    EXPECT_EQ(core.call({{"op", "get_setting"}, {"key", "locale"}})["value"], "zh");
    EXPECT_EQ(core.call({{"op", "get_setting"}, {"key", "missing"}})["value"], nullptr);

    const json created = core.call({{"op", "create_document"}, {"title", "Quantum Notes"}, {"kind", "paged"}});
    id = created["document"]["id"];
    const std::string page_id = created["pages"][0]["id"];
    // Fetch the page to find the default layer id, then add searchable text.
    const json page = core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
    const std::string layer = page["layers"][0]["id"];
    core.call({{"op", "save_document"},
               {"documentId", id},
               {"upsertElements", json::array({json{{"id", "text_search"},
                                                     {"layerId", layer},
                                                     {"index", 0},
                                                     {"data", {{"id", "text_search"},
                                                               {"type", "text"},
                                                               {"x", 40}, {"y", 40},
                                                               {"w", 200}, {"h", 80},
                                                               {"markdown", "薛定谔方程"}}}}})}});
    const json found = core.call({{"op", "search"}, {"query", "薛定谔"}});
    ASSERT_EQ(found["items"].size(), 1u);
    EXPECT_EQ(found["items"][0]["id"], id);
    EXPECT_EQ(core.call({{"op", "search"}, {"query", "quantum"}})["items"].size(), 1u);
    EXPECT_TRUE(core.call({{"op", "search"}, {"query", "%"}})["items"].empty());

    // Remove the catalog row behind the app's back; reopening repairs it.
    sqlite3* db = nullptr;
    ASSERT_EQ(sqlite3_open((temp.path / "workspace.sqlite").string().c_str(), &db), SQLITE_OK);
    ASSERT_EQ(sqlite3_exec(db, "DELETE FROM documents;", nullptr, nullptr, nullptr), SQLITE_OK);
    sqlite3_close(db);
  }
  {
    Core reopened(temp.path);
    const json listed = reopened.call({{"op", "list_documents"}});
    ASSERT_EQ(listed["items"].size(), 1u);
    EXPECT_EQ(listed["items"][0]["id"], id);
    EXPECT_EQ(listed["items"][0]["title"], "Quantum Notes");
    EXPECT_EQ(reopened.call({{"op", "search"}, {"query", "薛定谔"}})["items"].size(), 1u);
    EXPECT_EQ(reopened.call({{"op", "get_setting"}, {"key", "locale"}})["value"], "zh");
  }
}

TEST(Workspace, SecondInstanceIsReadOnlyAndBlockedFromWrites) {
  TempDir temp;
  std::string id;
  {
    Core first(temp.path);
    const json created = first.call({{"op", "create_document"}, {"title", "Shared"}, {"kind", "paged"}});
    id = created["document"]["id"];
    Core second(temp.path);
    const json info = second.call({{"op", "workspace_info"}});
    EXPECT_EQ(info["readOnly"], true);
    EXPECT_EQ(second.call({{"op", "list_documents"}})["items"].size(), 1u);
    EXPECT_EQ(second.call({{"op", "open_document"}, {"id", id}})["document"]["title"], "Shared");
    EXPECT_CORE_ERROR(second.call({{"op", "create_document"}, {"title", "Nope"}, {"kind", "paged"}}),
                      "workspace_read_only");
    EXPECT_CORE_ERROR(second.call({{"op", "save_document"}, {"documentId", id}}),
                      "workspace_read_only");
    EXPECT_CORE_ERROR(second.call({{"op", "set_setting"}, {"key", "locale"}, {"value", "en"}}),
                      "workspace_read_only");
    EXPECT_CORE_ERROR(second.call({{"op", "delete_document"}, {"id", id}}),
                      "workspace_read_only");
  }
  // The lock is released after the first instance closes; a fresh instance is
  // writable again.
  Core reopened(temp.path);
  EXPECT_EQ(reopened.call({{"op", "workspace_info"}})["readOnly"], false);
  EXPECT_EQ(reopened.call({{"op", "open_document"}, {"id", id}})["document"]["title"], "Shared");
}

TEST(Workspace, ArchivesLegacyWorkspaceAndStartsFresh) {
  TempDir temp;
  {
    sqlite3* db = nullptr;
    ASSERT_EQ(sqlite3_open((temp.path / "workspace.sqlite").string().c_str(), &db), SQLITE_OK);
    ASSERT_EQ(sqlite3_exec(db,
                           "CREATE TABLE documents(id TEXT PRIMARY KEY, title TEXT);"
                           "PRAGMA user_version=1;",
                           nullptr, nullptr, nullptr),
              SQLITE_OK);
    sqlite3_close(db);
    ASSERT_TRUE(fs::exists(temp.path / "workspace.sqlite"));
  }
  Core core(temp.path);
  const json info = core.call({{"op", "workspace_info"}});
  EXPECT_TRUE(info.contains("legacyBackup"));
  const fs::path backup(info["legacyBackup"].get<std::string>());
  EXPECT_TRUE(fs::exists(backup / "workspace.sqlite"));
  EXPECT_TRUE(core.call({{"op", "list_documents"}})["items"].empty());
  EXPECT_EQ(info["schema"], 2);
}

TEST(Workspace, ExportsConsistentStandaloneSnapshot) {
  TempDir temp;
  Core core(temp.path);
  const json created = core.call({{"op", "create_document"}, {"title", "Snapshot"}, {"kind", "paged"}});
  const std::string id = created["document"]["id"];
  const fs::path target = temp.path / "copy.meowo";
  const json result = core.call({{"op", "export_document"}, {"id", id},
                                 {"targetPath", target.string()}});
  EXPECT_EQ(result["path"], target.string());
  EXPECT_GT(result["size"].get<int64_t>(), 0);
  ASSERT_TRUE(fs::exists(target));
  EXPECT_FALSE(fs::exists(target.string() + "-wal"));
  EXPECT_FALSE(fs::exists(target.string() + "-shm"));

  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open_v2(target.string().c_str(), &db, SQLITE_OPEN_READONLY, nullptr), SQLITE_OK);
  sqlite3_stmt* stmt = nullptr;
  ASSERT_EQ(sqlite3_prepare_v2(db, "PRAGMA application_id;", -1, &stmt, nullptr), SQLITE_OK);
  ASSERT_EQ(sqlite3_step(stmt), SQLITE_ROW);
  EXPECT_EQ(sqlite3_column_int64(stmt, 0), 0x4D454F57);
  sqlite3_finalize(stmt);
  ASSERT_EQ(sqlite3_prepare_v2(db, "PRAGMA user_version;", -1, &stmt, nullptr), SQLITE_OK);
  ASSERT_EQ(sqlite3_step(stmt), SQLITE_ROW);
  EXPECT_EQ(sqlite3_column_int64(stmt, 0), 2);
  sqlite3_finalize(stmt);
  sqlite3_close(db);

  EXPECT_CORE_ERROR(core.call({{"op", "export_document"}, {"id", id},
                               {"targetPath", target.string()}}),
                    "target_exists");
  const json overwritten = core.call({{"op", "export_document"}, {"id", id},
                                      {"targetPath", target.string()}, {"overwrite", true}});
  EXPECT_GT(overwritten["size"].get<int64_t>(), 0);
}

TEST(Workspace, RejectsInvalidUtf8AbiInputsAndMapsSerializationErrors) {
  TempDir temp;
  Core core(temp.path);
  std::string code;
  const json bad_utf8 = raw_invoke(
      core, std::string("{\"op\":\"workspace_info\",\"x\":\"") + "\xFF" + "\"}", code);
  EXPECT_EQ(bad_utf8, nullptr);
  EXPECT_EQ(code, "bad_request");

  const json overlong =
      raw_invoke(core, std::string("{\"op\":\"workspace_info\",\"x\":\"") + "\xC0\xAF" + "\"}",
                 code);
  EXPECT_EQ(overlong, nullptr);
  EXPECT_EQ(code, "bad_request");

  const json nested = raw_invoke(core, std::string(300, '[') + std::string(300, ']'), code);
  EXPECT_EQ(nested, nullptr);
  EXPECT_EQ(code, "bad_request");

  std::string bad_root = temp.path.string() + "/bad_";
  bad_root.push_back('\xFF');
  bad_root += "_lib";
  char* error = nullptr;
  const uint64_t handle =
      meowo_workspace_open_ex(bad_root.c_str(), 1, &error);
  EXPECT_EQ(handle, 0u);
  ASSERT_NE(error, nullptr);
  const json open_error = json::parse(std::string(error), nullptr, false);
  meowo_free(error);
  ASSERT_TRUE(open_error.is_object());
  EXPECT_EQ(open_error["code"], "bad_request");

  // A stored invalid UTF-8 value makes JSON serialization fail; the ABI must
  // report internal_error rather than bad_request or terminate.
  const json created = core.call({{"op", "create_document"}, {"title", "Valid"}, {"kind", "paged"}});
  ASSERT_TRUE(created.contains("document"));
  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open((temp.path / "workspace.sqlite").string().c_str(), &db), SQLITE_OK);
  sqlite3_stmt* stmt = nullptr;
  ASSERT_EQ(sqlite3_prepare_v2(db, "UPDATE documents SET title=?;", -1, &stmt, nullptr),
            SQLITE_OK);
  const char bad_byte = static_cast<char>(0xFF);
  sqlite3_bind_text(stmt, 1, &bad_byte, 1, SQLITE_TRANSIENT);
  ASSERT_EQ(sqlite3_step(stmt), SQLITE_DONE);
  sqlite3_finalize(stmt);
  sqlite3_close(db);
  const json listed = raw_invoke(core, "{\"op\":\"list_documents\"}", code);
  EXPECT_EQ(listed, nullptr);
  EXPECT_EQ(code, "internal_error");
}

TEST(Workspace, ValidatesRequestFieldTypesAndNulPaths) {
  TempDir temp;
  Core core(temp.path);
  const json created = core.call({{"op", "create_document"}, {"title", "Typed"}, {"kind", "paged"}});
  const std::string id = created["document"]["id"];
  EXPECT_CORE_ERROR(core.call({{"op", "rename_document"}, {"id", id}, {"title", 123}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "rename_document"}, {"id", id}}), "bad_request");
  EXPECT_EQ(core.call({{"op", "open_document"}, {"id", id}})["document"]["title"], "Typed");
  EXPECT_CORE_ERROR(core.call({{"op", "list_documents"}, {"folderId", 999}}), "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "list_documents"}, {"trash", "yes"}}), "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "list_documents"}, {"query", 123}}), "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "move_document"}, {"id", id}, {"folderId", 999}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "create_folder"}, {"name", 123}}), "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "create_folder"}, {"name", "X"}, {"parentId", 123}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "get_setting"}, {"key", 123}}), "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id}, {"title", 123}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"brushes", "not-object"}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "bulk_document_action"}, {"ids", {123}},
                               {"action", "favorite"}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "bulk_purge_documents"}, {"ids", {123}}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "get_page"}, {"documentId", id}, {"pageIndex", 1.5}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "get_page"}, {"documentId", id},
                               {"pageIndex", int64_t{1} << 40}}),
                    "bad_request");

  const std::string source = (temp.path / "asset.bin").string();
  write_binary_file(source, "abc");
  std::string nul_path = source;
  nul_path.push_back('\0');
  nul_path += ".ignored";
  EXPECT_CORE_ERROR(core.call({{"op", "add_asset_file"}, {"documentId", id},
                               {"sourcePath", nul_path}}),
                    "bad_request");
  const std::string target = (temp.path / "out.bin").string();
  std::string nul_target = target;
  nul_target.push_back('\0');
  nul_target += ".tmp";
  const json asset = core.call({{"op", "add_asset_file"}, {"documentId", id},
                                {"sourcePath", source}, {"kind", "attachment"}});
  EXPECT_CORE_ERROR(core.call({{"op", "extract_asset"}, {"documentId", id},
                               {"assetId", asset["id"]}, {"targetPath", nul_target}}),
                    "bad_request");
  EXPECT_FALSE(fs::exists(target));
  EXPECT_CORE_ERROR(core.call({{"op", "export_document"}, {"id", id},
                               {"targetPath", nul_target}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "export_pdf"}, {"documentId", id},
                               {"targetPath", nul_target}}),
                    "bad_request");
}

TEST(Workspace, SerializesConcurrentInvokesOnOneHandle) {
  TempDir temp;
  Core core(temp.path);
  std::vector<std::string> ids;
  for (int i = 0; i < 4; ++i) {
    ids.push_back(core.call({{"op", "create_document"}, {"title", "D" + std::to_string(i)},
                             {"kind", "paged"}})["document"]["id"]);
  }
  std::atomic<int> failures{0};
  std::vector<std::thread> threads;
  for (int t = 0; t < 4; ++t) {
    threads.emplace_back([&, t]() {
      for (int j = 0; j < 25; ++j) {
        try {
          core.call({{"op", "rename_document"}, {"id", ids[static_cast<size_t>(t)]},
                     {"title", "T" + std::to_string(t) + "-" + std::to_string(j)}});
        } catch (...) {
          ++failures;
        }
      }
    });
  }
  for (auto& thread : threads) thread.join();
  EXPECT_EQ(failures.load(), 0);
  EXPECT_EQ(core.call({{"op", "list_documents"}})["items"].size(), 4u);
}

TEST(Workspace, BusyProbeDoesNotArchiveValidWorkspace) {
  TempDir temp;
  std::string id;
  {
    Core core(temp.path);
    id = core.call({{"op", "create_document"}, {"title", "Keep"}, {"kind", "paged"}})
             ["document"]["id"];
  }
  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open((temp.path / "workspace.sqlite").string().c_str(), &db), SQLITE_OK);
  ASSERT_EQ(sqlite3_exec(db, "PRAGMA journal_mode=DELETE;", nullptr, nullptr, nullptr),
            SQLITE_OK);
  ASSERT_EQ(sqlite3_exec(db, "PRAGMA locking_mode=EXCLUSIVE;", nullptr, nullptr, nullptr),
            SQLITE_OK);
  ASSERT_EQ(sqlite3_exec(db, "BEGIN EXCLUSIVE;", nullptr, nullptr, nullptr), SQLITE_OK);
  std::string code;
  try {
    Core unexpected(temp.path);
  } catch (const CoreFailure& failure) {
    code = failure.code();
  }
  EXPECT_EQ(code, "workspace_unavailable");
  for (const auto& entry : fs::directory_iterator(temp.path)) {
    EXPECT_NE(entry.path().filename().string().rfind("legacy-archive-", 0), 0u);
  }
  sqlite3_exec(db, "ROLLBACK;", nullptr, nullptr, nullptr);
  sqlite3_close(db);
  Core reopened(temp.path);
  const json items = reopened.call({{"op", "list_documents"}})["items"];
  ASSERT_EQ(items.size(), 1u);
  EXPECT_EQ(items[0]["id"], id);
}

TEST(Workspace, WorkerOpenNeverCreatesOrArchivesWorkspace) {
  TempDir legacy_root;
  {
    sqlite3* db = nullptr;
    ASSERT_EQ(sqlite3_open((legacy_root.path / "workspace.sqlite").string().c_str(), &db),
              SQLITE_OK);
    ASSERT_EQ(sqlite3_exec(db,
                           "CREATE TABLE documents(id TEXT PRIMARY KEY, title TEXT);"
                           "PRAGMA user_version=1;",
                           nullptr, nullptr, nullptr),
              SQLITE_OK);
    sqlite3_close(db);
  }
  char* error = nullptr;
  uint64_t handle = meowo_workspace_open_ex(legacy_root.path.string().c_str(), 0, &error);
  EXPECT_EQ(handle, 0u);
  ASSERT_NE(error, nullptr);
  json parsed = json::parse(std::string(error), nullptr, false);
  meowo_free(error);
  ASSERT_TRUE(parsed.is_object());
  EXPECT_EQ(parsed["code"], "workspace_format_unsupported");
  EXPECT_TRUE(fs::exists(legacy_root.path / "workspace.sqlite"));
  for (const auto& entry : fs::directory_iterator(legacy_root.path)) {
    EXPECT_NE(entry.path().filename().string().rfind("legacy-archive-", 0), 0u);
  }

  TempDir missing_root;
  error = nullptr;
  handle = meowo_workspace_open_ex(missing_root.path.string().c_str(), 0, &error);
  EXPECT_EQ(handle, 0u);
  ASSERT_NE(error, nullptr);
  parsed = json::parse(std::string(error), nullptr, false);
  meowo_free(error);
  ASSERT_TRUE(parsed.is_object());
  EXPECT_EQ(parsed["code"], "workspace_unavailable");
  EXPECT_FALSE(fs::exists(missing_root.path / "workspace.sqlite"));
  EXPECT_FALSE(fs::exists(missing_root.path / "documents"));
}

TEST(Workspace, ArchiveIncludesJournalAndReportsFailureWithoutLeftovers) {
  TempDir temp;
  {
    sqlite3* db = nullptr;
    ASSERT_EQ(sqlite3_open((temp.path / "workspace.sqlite").string().c_str(), &db), SQLITE_OK);
    ASSERT_EQ(sqlite3_exec(db,
                           "CREATE TABLE documents(id TEXT PRIMARY KEY, title TEXT);"
                           "PRAGMA user_version=1;",
                           nullptr, nullptr, nullptr),
              SQLITE_OK);
    sqlite3_close(db);
    write_binary_file(temp.path / "workspace.sqlite-journal", "old-journal");
  }
  {
    Core core(temp.path);
    const json info = core.call({{"op", "workspace_info"}});
    ASSERT_TRUE(info.contains("legacyBackup"));
    const fs::path backup(info["legacyBackup"].get<std::string>());
    EXPECT_TRUE(fs::exists(backup / "workspace.sqlite"));
    EXPECT_TRUE(fs::exists(backup / "workspace.sqlite-journal"));
    EXPECT_FALSE(fs::exists(temp.path / "workspace.sqlite-journal"));
  }

  if (::geteuid() == 0) GTEST_SKIP() << "permission failure checks skipped as root";
  TempDir ro;
  {
    sqlite3* db = nullptr;
    ASSERT_EQ(sqlite3_open((ro.path / "workspace.sqlite").string().c_str(), &db), SQLITE_OK);
    ASSERT_EQ(sqlite3_exec(db,
                           "CREATE TABLE documents(id TEXT PRIMARY KEY, title TEXT);"
                           "PRAGMA user_version=1;",
                           nullptr, nullptr, nullptr),
              SQLITE_OK);
    sqlite3_close(db);
    write_binary_file(ro.path / ".meowo.lock", "");
  }
  std::error_code ec;
  fs::permissions(ro.path,
                  fs::perms::owner_read | fs::perms::owner_exec |
                      fs::perms::group_read | fs::perms::group_exec |
                      fs::perms::others_read | fs::perms::others_exec,
                  ec);
  std::string code;
  try {
    Core unexpected(ro.path);
  } catch (const CoreFailure& failure) {
    code = failure.code();
  }
  fs::permissions(ro.path, fs::perms::all, ec);
  EXPECT_EQ(code, "workspace_archive_failed");
  EXPECT_TRUE(fs::exists(ro.path / "workspace.sqlite"));
  for (const auto& entry : fs::directory_iterator(ro.path)) {
    EXPECT_NE(entry.path().filename().string().rfind("legacy-archive-", 0), 0u);
  }
}

TEST(Workspace, PurgeAndEmptyTrashPreserveCatalogWhenUnlinkFails) {
  if (::geteuid() == 0) GTEST_SKIP() << "permission failure checks skipped as root";
  TempDir temp;
  Core core(temp.path);
  const std::string id = core.call({{"op", "create_document"}, {"title", "TrashMe"},
                                    {"kind", "paged"}})["document"]["id"];
  core.call({{"op", "delete_document"}, {"id", id}});
  const fs::path docs_dir = temp.path / "documents";
  std::error_code ec;
  fs::permissions(docs_dir,
                  fs::perms::owner_read | fs::perms::owner_exec |
                      fs::perms::group_read | fs::perms::group_exec |
                      fs::perms::others_read | fs::perms::others_exec,
                  ec);
  std::string code;
  try {
    core.call({{"op", "purge_document"}, {"id", id}});
  } catch (const CoreFailure& failure) {
    code = failure.code();
  }
  fs::permissions(docs_dir, fs::perms::all, ec);
  EXPECT_EQ(code, "storage_failed");
  EXPECT_TRUE(fs::exists(docs_dir / (id + ".meowo")));
  ASSERT_EQ(core.call({{"op", "list_documents"}, {"trash", true}})["items"].size(), 1u);

  fs::permissions(docs_dir,
                  fs::perms::owner_read | fs::perms::owner_exec |
                      fs::perms::group_read | fs::perms::group_exec |
                      fs::perms::others_read | fs::perms::others_exec,
                  ec);
  code.clear();
  try {
    core.call({{"op", "empty_trash"}});
  } catch (const CoreFailure& failure) {
    code = failure.code();
  }
  fs::permissions(docs_dir, fs::perms::all, ec);
  EXPECT_EQ(code, "storage_failed");
  EXPECT_EQ(core.call({{"op", "list_documents"}, {"trash", true}})["items"].size(), 1u);
  core.call({{"op", "empty_trash"}});
  EXPECT_TRUE(core.call({{"op", "list_documents"}, {"trash", true}})["items"].empty());
  EXPECT_FALSE(fs::exists(docs_dir / (id + ".meowo")));
  EXPECT_CORE_ERROR(core.call({{"op", "purge_document"}, {"id", id}}),
                    "document_not_found");
}

TEST(Workspace, ReconcilePreservesMetadataForCorruptDocument) {
  TempDir temp;
  std::string id;
  std::string folder_id;
  {
    Core core(temp.path);
    folder_id = core.call({{"op", "create_folder"}, {"name", "Important"}})["id"];
    id = core.call({{"op", "create_document"}, {"title", "Valuable"}, {"kind", "paged"}})
             ["document"]["id"];
    core.call({{"op", "move_document"}, {"id", id}, {"folderId", folder_id}});
    core.call({{"op", "toggle_favorite"}, {"id", id}});
    core.call({{"op", "delete_document"}, {"id", id}});
  }
  const fs::path document_file = temp.path / "documents" / (id + ".meowo");
  const fs::path backup = temp.path / "doc-backup.meowo";
  fs::copy_file(document_file, backup);
  write_binary_file(document_file, "corrupt document bytes");

  {
    Core reopened(temp.path);
    EXPECT_TRUE(reopened.call({{"op", "list_documents"}})["items"].empty());
    const json trash = reopened.call({{"op", "list_documents"}, {"trash", true}})["items"];
    ASSERT_EQ(trash.size(), 1u);
    EXPECT_EQ(trash[0]["id"], id);
    EXPECT_EQ(trash[0]["folderId"], folder_id);
    EXPECT_EQ(trash[0]["favorite"], true);
    EXPECT_CORE_ERROR(reopened.call({{"op", "open_document"}, {"id", id}}),
                      "invalid_document_format");
  }
  fs::copy_file(backup, document_file, fs::copy_options::overwrite_existing);
  {
    Core reopened(temp.path);
    const json trash = reopened.call({{"op", "list_documents"}, {"trash", true}})["items"];
    ASSERT_EQ(trash.size(), 1u);
    EXPECT_EQ(trash[0]["folderId"], folder_id);
    EXPECT_EQ(trash[0]["favorite"], true);
    reopened.call({{"op", "restore_document"}, {"id", id}});
    const json active = reopened.call({{"op", "list_documents"}})["items"];
    ASSERT_EQ(active.size(), 1u);
    EXPECT_EQ(active[0]["folderId"], folder_id);
    EXPECT_EQ(active[0]["favorite"], true);
  }
}

TEST(Workspace, ReadOnlyHandleReadsReadOnlyDirectoryAndWALDocument) {
  if (::geteuid() == 0) GTEST_SKIP() << "permission failure checks skipped as root";
  TempDir temp;
  std::string id;
  std::string page_id;
  {
    Core first(temp.path);
    const json created = first.call({{"op", "create_document"}, {"title", "RO"},
                                     {"kind", "paged"}});
    id = created["document"]["id"];
    page_id = created["pages"][0]["id"];
    // Saving/renaming leaves the document header in WAL journal mode.
    first.call({{"op", "rename_document"}, {"id", id}, {"title", "ReadOnly"}});
  }
  const int lock_fd =
      ::open((temp.path / ".meowo.lock").string().c_str(), O_RDWR | O_CREAT, 0644);
  ASSERT_GE(lock_fd, 0);
  ASSERT_EQ(::flock(lock_fd, LOCK_EX | LOCK_NB), 0);
  set_readonly_permissions(temp.path, true);
  std::string got_title;
  bool read_only = false;
  bool page_ok = false;
  std::string code;
  try {
    Core second(temp.path);
    read_only = second.call({{"op", "workspace_info"}})["readOnly"].get<bool>();
    const json opened = second.call({{"op", "open_document"}, {"id", id}});
    got_title = opened["document"]["title"];
    const json page = second.call({{"op", "get_page"}, {"documentId", id},
                                   {"pageId", page_id}});
    page_ok = page["id"] == page_id;
  } catch (const CoreFailure& failure) {
    code = failure.code() + ": " + failure.message();
  }
  set_readonly_permissions(temp.path, false);
  ::flock(lock_fd, LOCK_UN);
  ::close(lock_fd);
  EXPECT_EQ(code, "");
  EXPECT_TRUE(read_only);
  EXPECT_EQ(got_title, "ReadOnly");
  EXPECT_TRUE(page_ok);
}

TEST(Workspace, WorkerOpenReadOnlyWorkspaceAllowsReadsAndBlocksWrites) {
  if (::geteuid() == 0) GTEST_SKIP() << "permission failure checks skipped as root";
  TempDir library;
  TempDir scratch;
  const fs::path source = scratch.path / "source.bin";
  write_binary_file(source, "asset-payload");
  const fs::path extracted = scratch.path / "extracted.bin";
  std::string doc_id;
  std::string page_id;
  std::string asset_id;
  {
    Core owner(library.path);
    const json created = owner.call({{"op", "create_document"},
                                     {"title", "Read-only Worker"},
                                     {"kind", "paged"}});
    doc_id = created["document"]["id"];
    page_id = created["pages"][0]["id"];
    const json asset = owner.call({{"op", "add_asset_file"},
                                   {"documentId", doc_id},
                                   {"sourcePath", source.string()},
                                   {"kind", "attachment"},
                                   {"name", "source.bin"}});
    asset_id = asset["id"];
    owner.call({{"op", "set_setting"}, {"key", "locale"}, {"value", "zh"}});
  }
  set_readonly_permissions(library.path, true);
  const std::set<std::string> files_before = snapshot_tree(library.path);
  const std::string workspace_before =
      read_file_bytes(library.path / "workspace.sqlite");
  const fs::path doc_file = library.path / "documents" / (doc_id + ".meowo");
  const std::string doc_before = read_file_bytes(doc_file);
  {
    Core worker(library.path, false);
    EXPECT_EQ(worker.call({{"op", "workspace_info"}})["readOnly"], true);
    const json listed = worker.call({{"op", "list_documents"}});
    ASSERT_EQ(listed["items"].size(), 1u);
    EXPECT_EQ(listed["items"][0]["id"], doc_id);
    EXPECT_EQ(listed["items"][0]["title"], "Read-only Worker");
    const json settings =
        worker.call({{"op", "list_settings"}, {"prefix", "locale"}});
    ASSERT_EQ(settings["items"].size(), 1u);
    EXPECT_EQ(settings["items"][0]["key"], "locale");
    EXPECT_EQ(settings["items"][0]["value"], "zh");
    EXPECT_EQ(worker.call({{"op", "get_setting"}, {"key", "locale"}})["value"], "zh");
    EXPECT_EQ(worker.call({{"op", "open_document"}, {"id", doc_id}})["document"]["title"],
              "Read-only Worker");
    EXPECT_EQ(worker.call({{"op", "get_page"}, {"documentId", doc_id},
                           {"pageId", page_id}})["id"],
              page_id);
    const json asset_meta = worker.call({{"op", "asset_info"},
                                         {"documentId", doc_id},
                                         {"assetId", asset_id}});
    EXPECT_EQ(asset_meta["size"], 13);
    const json copied = worker.call({{"op", "extract_asset"},
                                     {"documentId", doc_id},
                                     {"assetId", asset_id},
                                     {"targetPath", extracted.string()}});
    EXPECT_EQ(copied["path"], extracted.string());
    EXPECT_EQ(read_file_bytes(extracted), "asset-payload");

    EXPECT_CORE_ERROR(worker.call({{"op", "set_setting"}, {"key", "locale"},
                                   {"value", "en"}}),
                      "workspace_read_only");
    EXPECT_CORE_ERROR(worker.call({{"op", "rename_document"}, {"id", doc_id},
                                   {"title", "Changed"}}),
                      "workspace_read_only");
    EXPECT_CORE_ERROR(worker.call({{"op", "add_asset_file"},
                                   {"documentId", doc_id},
                                   {"sourcePath", source.string()}}),
                      "workspace_read_only");
    EXPECT_CORE_ERROR(worker.call({{"op", "delete_document"}, {"id", doc_id}}),
                      "workspace_read_only");
  }
  EXPECT_EQ(snapshot_tree(library.path), files_before);
  EXPECT_FALSE(fs::exists(library.path / "workspace.sqlite-wal"));
  EXPECT_FALSE(fs::exists(library.path / "workspace.sqlite-shm"));
  EXPECT_EQ(read_file_bytes(library.path / "workspace.sqlite"), workspace_before);
  EXPECT_EQ(read_file_bytes(doc_file), doc_before);
  set_readonly_permissions(library.path, false);
  {
    Core reopened(library.path);
    EXPECT_EQ(reopened.call({{"op", "workspace_info"}})["readOnly"], false);
    const json docs = reopened.call({{"op", "list_documents"}});
    ASSERT_EQ(docs["items"].size(), 1u);
    EXPECT_EQ(docs["items"][0]["title"], "Read-only Worker");
    EXPECT_EQ(reopened.call({{"op", "get_setting"}, {"key", "locale"}})["value"], "zh");
    EXPECT_EQ(reopened.call({{"op", "list_assets"}, {"documentId", doc_id}})["assets"].size(),
              1u);
  }
}

TEST(Workspace, WorkerOpenOnWritableWorkspaceStillAllowsWrites) {
  TempDir library;
  TempDir scratch;
  const fs::path source = scratch.path / "asset.bin";
  write_binary_file(source, "worker-asset");
  std::string doc_id;
  {
    Core owner(library.path);
    const json created = owner.call({{"op", "create_document"},
                                     {"title", "Writable Worker"},
                                     {"kind", "paged"}});
    doc_id = created["document"]["id"];
    Core worker(library.path, false);
    EXPECT_EQ(worker.call({{"op", "workspace_info"}})["readOnly"], false);
    worker.call({{"op", "set_setting"}, {"key", "locale"}, {"value", "en"}});
    const json asset = worker.call({{"op", "add_asset_file"},
                                    {"documentId", doc_id},
                                    {"sourcePath", source.string()},
                                    {"kind", "attachment"}});
    EXPECT_EQ(asset["size"], 12);
    EXPECT_EQ(owner.call({{"op", "get_setting"}, {"key", "locale"}})["value"], "en");
    const json renamed = worker.call({{"op", "rename_document"}, {"id", doc_id},
                                      {"title", "Worker Renamed"}});
    EXPECT_EQ(renamed["title"], "Worker Renamed");
  }
  {
    Core reopened(library.path);
    EXPECT_EQ(reopened.call({{"op", "workspace_info"}})["readOnly"], false);
    EXPECT_EQ(reopened.call({{"op", "get_setting"}, {"key", "locale"}})["value"], "en");
    EXPECT_EQ(reopened.call({{"op", "open_document"}, {"id", doc_id}})["document"]["title"],
              "Worker Renamed");
    const json assets = reopened.call({{"op", "list_assets"}, {"documentId", doc_id}});
    ASSERT_EQ(assets["assets"].size(), 1u);
  }
}

TEST(Workspace, WorkerOpenPreservesErrorsAndNeverCreatesWorkspaceFiles) {
  {
    TempDir missing;
    char* error = nullptr;
    const uint64_t handle =
        meowo_workspace_open_ex(missing.path.string().c_str(), 0, &error);
    EXPECT_EQ(handle, 0u);
    ASSERT_NE(error, nullptr);
    const json parsed = json::parse(std::string(error), nullptr, false);
    meowo_free(error);
    ASSERT_TRUE(parsed.is_object());
    EXPECT_EQ(parsed["code"], "workspace_unavailable");
    EXPECT_TRUE(snapshot_tree(missing.path).empty());
  }

  {
    TempDir corrupt;
    write_binary_file(corrupt.path / "workspace.sqlite", "corrupt-workspace");
    char* error = nullptr;
    const uint64_t handle =
        meowo_workspace_open_ex(corrupt.path.string().c_str(), 0, &error);
    EXPECT_EQ(handle, 0u);
    ASSERT_NE(error, nullptr);
    const json parsed = json::parse(std::string(error), nullptr, false);
    meowo_free(error);
    ASSERT_TRUE(parsed.is_object());
    EXPECT_EQ(parsed["code"], "workspace_format_unsupported");
    const std::set<std::string> entries = snapshot_tree(corrupt.path);
    ASSERT_EQ(entries.size(), 1u);
    EXPECT_TRUE(entries.count("workspace.sqlite"));
    EXPECT_EQ(read_file_bytes(corrupt.path / "workspace.sqlite"),
              "corrupt-workspace");
  }

  {
    TempDir library;
    {
      Core owner(library.path);
      owner.call({{"op", "create_document"}, {"title", "Missing Docs"},
                  {"kind", "paged"}});
    }
    std::error_code ec;
    fs::remove_all(library.path / "documents", ec);
    ASSERT_FALSE(ec);
    char* error = nullptr;
    const uint64_t handle =
        meowo_workspace_open_ex(library.path.string().c_str(), 0, &error);
    EXPECT_EQ(handle, 0u);
    ASSERT_NE(error, nullptr);
    const json parsed = json::parse(std::string(error), nullptr, false);
    meowo_free(error);
    ASSERT_TRUE(parsed.is_object());
    EXPECT_EQ(parsed["code"], "workspace_unavailable");
    EXPECT_FALSE(fs::exists(library.path / "documents"));
    for (const auto& name : snapshot_tree(library.path)) {
      EXPECT_NE(name.rfind("legacy-archive-", 0), 0u);
    }
  }

  {
    TempDir busy;
    {
      Core seed(busy.path);
      seed.call({{"op", "create_document"}, {"title", "Busy"}, {"kind", "paged"}});
    }
    sqlite3* db = nullptr;
    ASSERT_EQ(sqlite3_open((busy.path / "workspace.sqlite").string().c_str(), &db),
              SQLITE_OK);
    ASSERT_EQ(sqlite3_exec(db, "PRAGMA journal_mode=DELETE;", nullptr, nullptr, nullptr),
              SQLITE_OK);
    ASSERT_EQ(sqlite3_exec(db, "PRAGMA locking_mode=EXCLUSIVE;", nullptr, nullptr, nullptr),
              SQLITE_OK);
    ASSERT_EQ(sqlite3_exec(db, "BEGIN EXCLUSIVE;", nullptr, nullptr, nullptr), SQLITE_OK);
    char* error = nullptr;
    const uint64_t handle =
        meowo_workspace_open_ex(busy.path.string().c_str(), 0, &error);
    EXPECT_EQ(handle, 0u);
    ASSERT_NE(error, nullptr);
    const json parsed = json::parse(std::string(error), nullptr, false);
    meowo_free(error);
    ASSERT_TRUE(parsed.is_object());
    EXPECT_EQ(parsed["code"], "workspace_unavailable");
    for (const auto& name : snapshot_tree(busy.path)) {
      EXPECT_NE(name.rfind("legacy-archive-", 0), 0u);
    }
    sqlite3_exec(db, "ROLLBACK;", nullptr, nullptr, nullptr);
    sqlite3_close(db);
  }
}

TEST(Workspace, ExportDocumentRejectsDirectoryAndSymlinkTargetsAndHandlesRelative) {
  TempDir temp;
  Core core(temp.path);
  const std::string id = core.call({{"op", "create_document"}, {"title", "Export"},
                                    {"kind", "paged"}})["document"]["id"];
  const fs::path empty_dir = temp.path / "target_dir";
  fs::create_directories(empty_dir);
  EXPECT_CORE_ERROR(core.call({{"op", "export_document"}, {"id", id},
                               {"targetPath", empty_dir.string()}, {"overwrite", true}}),
                    "target_exists");
  EXPECT_TRUE(fs::is_directory(empty_dir));

  const fs::path victim = temp.path / "victim.txt";
  write_binary_file(victim, "VICTIM");
  const fs::path link = temp.path / "link.meowo";
  fs::create_symlink(victim, link);
  EXPECT_CORE_ERROR(core.call({{"op", "export_document"}, {"id", id},
                               {"targetPath", link.string()}, {"overwrite", true}}),
                    "target_exists");
  EXPECT_TRUE(fs::is_symlink(link));
  EXPECT_EQ(fs::file_size(victim), 6u);

  const fs::path old_cwd = fs::current_path();
  std::error_code ec;
  fs::current_path(temp.path, ec);
  ASSERT_FALSE(ec);
  std::string code;
  json result;
  try {
    result = core.call({{"op", "export_document"}, {"id", id},
                        {"targetPath", "relative.meowo"}});
  } catch (const CoreFailure& failure) {
    code = failure.code();
  }
  fs::current_path(old_cwd, ec);
  EXPECT_EQ(code, "");
  EXPECT_TRUE(result.contains("path"));
  EXPECT_TRUE(fs::exists(temp.path / "relative.meowo"));
}

TEST(Workspace, FailedPublishPreservesExistingTargetAndKeepsNoReplaceSemantics) {
  TempDir temp;
  const fs::path target = temp.path / "target.bin";
  write_binary_file(target, "OLD-TARGET");
  const fs::path missing_temp = temp.path / "missing.tmp";
  std::string message;
  EXPECT_EQ(meowo::publish_temp_file(missing_temp, target, true, message),
            meowo::PublishStatus::kFailed);
  {
    std::ifstream in(target, std::ios::binary);
    const std::string data((std::istreambuf_iterator<char>(in)),
                           std::istreambuf_iterator<char>());
    EXPECT_EQ(data, "OLD-TARGET");
  }

  const fs::path new_temp = temp.path / "new.tmp";
  write_binary_file(new_temp, "NEW-DATA");
  message.clear();
  EXPECT_EQ(meowo::publish_temp_file(new_temp, target, false, message),
            meowo::PublishStatus::kExists);
  {
    std::ifstream in(target, std::ios::binary);
    const std::string data((std::istreambuf_iterator<char>(in)),
                           std::istreambuf_iterator<char>());
    EXPECT_EQ(data, "OLD-TARGET");
  }
  EXPECT_TRUE(fs::exists(new_temp));
}
