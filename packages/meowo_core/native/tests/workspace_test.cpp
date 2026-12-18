#include "helpers.h"

#include <sqlite3.h>

#include <fstream>

namespace fs = std::filesystem;
using namespace meowo_test;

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
