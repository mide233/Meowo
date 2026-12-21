#include "helpers.h"

#include <gtest/gtest.h>
#include <sqlite3.h>

#include <filesystem>
#include <fstream>

using namespace meowo_test;

TEST(TodoMemo, WorkspaceV2MigratesLosslesslyToV3AndReadOnlyV2ReadsCleanly) {
  TempDir dir;
  fs::create_directories(dir.path / "documents");
  const fs::path db_path = dir.path / "workspace.sqlite";

  // Seed a genuine v2 workspace database with existing folder and setting.
  {
    sqlite3* db = nullptr;
    ASSERT_EQ(sqlite3_open(db_path.string().c_str(), &db), SQLITE_OK);
    const char* sql = R"SQL(
      PRAGMA application_id = 1296387927;
      PRAGMA user_version = 2;
      CREATE TABLE folders (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        parent_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
        created_at INTEGER NOT NULL
      );
      CREATE TABLE documents (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL,
        kind TEXT NOT NULL,
        created_at INTEGER NOT NULL,
        updated_at INTEGER NOT NULL,
        folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
        favorite INTEGER NOT NULL DEFAULT 0,
        deleted_at INTEGER,
        last_opened INTEGER,
        page_count INTEGER NOT NULL DEFAULT 0,
        book_format TEXT,
        author TEXT,
        search_text TEXT NOT NULL DEFAULT ''
      );
      CREATE INDEX documents_updated_idx ON documents(updated_at DESC);
      CREATE TABLE settings (
        key TEXT PRIMARY KEY,
        value TEXT NOT NULL
      );
      INSERT INTO folders VALUES ('f1', 'Work', NULL, 1000);
      INSERT INTO settings VALUES ('locale', 'zh');
    )SQL";
    ASSERT_EQ(sqlite3_exec(db, sql, nullptr, nullptr, nullptr), SQLITE_OK);
    sqlite3_close(db);
  }

  // 1. Read-only worker opens v2 cleanly without mutating user_version.
  {
    Core ro(dir.path, /*acquire_lock=*/false);
    const json lists = ro.call({{"op", "list_todo_lists"}});
    EXPECT_TRUE(lists["lists"].empty());
    const json memos = ro.call({{"op", "list_memos"}});
    EXPECT_TRUE(memos["memos"].empty());

    sqlite3* check = nullptr;
    ASSERT_EQ(sqlite3_open(db_path.string().c_str(), &check), SQLITE_OK);
    sqlite3_stmt* st = nullptr;
    ASSERT_EQ(sqlite3_prepare_v2(check, "PRAGMA user_version;", -1, &st, nullptr),
              SQLITE_OK);
    ASSERT_EQ(sqlite3_step(st), SQLITE_ROW);
    EXPECT_EQ(sqlite3_column_int(st, 0), 2);
    sqlite3_finalize(st);
    sqlite3_close(check);
  }

  // 2. Writable open losslessly migrates v2 -> v3 and preserves folder/setting.
  {
    Core core(dir.path);
    const json info = core.call({{"op", "workspace_info"}});
    EXPECT_EQ(info["schema"], 3);
    EXPECT_FALSE(info.contains("legacyBackup"));
    const json folders = core.call({{"op", "list_folders"}});
    ASSERT_EQ(folders["items"].size(), 1u);
    EXPECT_EQ(folders["items"][0]["name"], "Work");
    const json setting = core.call({{"op", "get_setting"}, {"key", "locale"}});
    EXPECT_EQ(setting["value"], "zh");
  }
}

TEST(TodoMemo, TodoListsAndItemsLifecycleAndSmartFilters) {
  TempDir dir;
  Core core(dir.path);

  const json created_list = core.call(
      {{"op", "create_todo_list"}, {"name", "Reading Plan"}, {"color", 0xFF3366CC}});
  const std::string list_id = created_list["list"]["id"];
  EXPECT_EQ(created_list["list"]["name"], "Reading Plan");

  const json t1 = core.call({{"op", "create_todo_item"},
                             {"title", "Finish chapter 3"},
                             {"listId", list_id},
                             {"important", true},
                             {"myDayDate", "2026-12-21"},
                             {"dueDate", "2026-12-21"},
                             {"note", "Highlight key diagrams"},
                             {"steps",
                              json::array({{{"title", "Read pages 30-45"},
                                            {"completed", false}},
                                           {{"title", "Write summary"},
                                            {"completed", true}}})}});
  const std::string t1_id = t1["item"]["id"];
  ASSERT_EQ(t1["item"]["steps"].size(), 2u);
  EXPECT_EQ(t1["item"]["important"], true);

  const json t2 = core.call(
      {{"op", "create_todo_item"}, {"title", "Buy notebook paper"}});
  const std::string t2_id = t2["item"]["id"];

  const json all =
      core.call({{"op", "list_todo_items"}, {"filter", "all"}, {"today", "2026-12-21"}});
  ASSERT_EQ(all["items"].size(), 2u);
  EXPECT_EQ(all["counts"]["all"], 2);
  EXPECT_EQ(all["counts"]["myDay"], 1);
  EXPECT_EQ(all["counts"]["important"], 1);
  EXPECT_EQ(all["counts"]["planned"], 1);
  EXPECT_EQ(all["counts"]["tasks"], 1);

  const json my_day = core.call(
      {{"op", "list_todo_items"}, {"filter", "my_day"}, {"today", "2026-12-21"}});
  ASSERT_EQ(my_day["items"].size(), 1u);
  EXPECT_EQ(my_day["items"][0]["id"], t1_id);

  // Toggle complete & verify counts update.
  const json updated = core.call(
      {{"op", "update_todo_item"}, {"id", t1_id}, {"completed", true}});
  EXPECT_EQ(updated["item"]["completed"], true);
  EXPECT_FALSE(updated["item"]["completedAt"].is_null());

  const json after_done = core.call(
      {{"op", "list_todo_items"}, {"filter", "important"}, {"today", "2026-12-21"}});
  EXPECT_EQ(after_done["counts"]["important"], 0);
  EXPECT_EQ(after_done["counts"]["all"], 1);

  // Deleting list without deleteItems preserves task in default Tasks list.
  core.call({{"op", "delete_todo_list"}, {"id", list_id}, {"deleteItems", false}});
  const json tasks = core.call({{"op", "list_todo_items"}, {"filter", "tasks"}});
  EXPECT_EQ(tasks["items"].size(), 2u);

  // Strict date validation rejects bad dates.
  EXPECT_CORE_ERROR(
      core.call({{"op", "create_todo_item"}, {"title", "Bad"}, {"dueDate", "2026-02-30"}}),
      "bad_request");

  core.call({{"op", "delete_todo_item"}, {"id", t2_id}});
  const json remaining = core.call({{"op", "list_todo_items"}, {"filter", "all"}});
  EXPECT_EQ(remaining["items"].size(), 1u);
}

TEST(TodoMemo, MemoLifecycleAssetsMarkdownExportAndPromoteToNote) {
  TempDir dir;
  Core core(dir.path);

  // Create a memo like sending a message to yourself.
  const json created = core.call(
      {{"op", "create_memo"},
       {"basicMarkdown", "Remember to review **color theory** notes"},
       {"detailMarkdown", "## Key Points\n- Warm light, cool shadow"}});
  const std::string memo_id = created["memo"]["id"];
  const std::string doc_id = created["memo"]["documentId"];
  ASSERT_FALSE(memo_id.empty());
  ASSERT_FALSE(doc_id.empty());

  // Memos stay cleanly separated from the main Library documents list & count.
  const json docs = core.call({{"op", "list_documents"}});
  EXPECT_TRUE(docs["items"].empty());
  const json info = core.call({{"op", "workspace_info"}});
  EXPECT_EQ(info["documentCount"], 0);

  // Stream a real binary file attachment into the memo's backing .meowo store.
  const fs::path sample_file = dir.path / "sketch.txt";
  {
    std::ofstream out(sample_file, std::ios::binary);
    out << "sketch payload";
  }
  const json added = core.call({{"op", "add_asset_file"},
                                {"documentId", doc_id},
                                {"sourcePath", sample_file.string()},
                                {"name", "sketch.txt"},
                                {"mime", "text/plain"}});
  const std::string asset_id = added["id"];
  ASSERT_FALSE(asset_id.empty());

  const json updated = core.call(
      {{"op", "update_memo"},
       {"id", memo_id},
       {"pinned", true},
       {"detailAssets",
        json::array({{{"assetId", asset_id},
                      {"name", "sketch.txt"},
                      {"mime", "text/plain"},
                      {"size", 14},
                      {"isImage", false}}})}});
  EXPECT_EQ(updated["memo"]["pinned"], true);
  ASSERT_EQ(updated["memo"]["detailAssets"].size(), 1u);

  // Markdown export works seamlessly on the memo's backing document.
  const fs::path md_target = dir.path / "memo-export.md";
  const json exported = core.call({{"op", "export_markdown"},
                                   {"documentId", doc_id},
                                   {"targetPath", md_target.string()}});
  EXPECT_GT(exported["size"].get<int64_t>(), 0);
  EXPECT_TRUE(fs::exists(md_target));

  // Search memos by text & attachment name without JSON key false positives.
  const json found = core.call({{"op", "list_memos"}, {"query", "sketch.txt"}});
  ASSERT_EQ(found["memos"].size(), 1u);
  EXPECT_EQ(found["memos"][0]["id"], memo_id);
  const json no_false_pos = core.call({{"op", "list_memos"}, {"query", "assetId"}});
  EXPECT_TRUE(no_false_pos["memos"].empty());

  // Asset referenced by memo reports referenced=true and resists deletion.
  const json listed_assets =
      core.call({{"op", "list_assets"}, {"documentId", doc_id}});
  ASSERT_EQ(listed_assets["assets"].size(), 1u);
  EXPECT_EQ(listed_assets["assets"][0]["referenced"], true);
  EXPECT_CORE_ERROR(
      core.call({{"op", "delete_asset"},
                 {"documentId", doc_id},
                 {"assetId", asset_id}}),
      "asset_in_use");

  // Promote memo to a full Library Note: zero-copy, immediately visible in Library.
  const json promoted = core.call(
      {{"op", "promote_memo_to_note"}, {"id", memo_id}, {"title", "Color Theory"}});
  EXPECT_EQ(promoted["document"]["id"], doc_id);
  const json docs_after = core.call({{"op", "list_documents"}});
  ASSERT_EQ(docs_after["items"].size(), 1u);
  EXPECT_EQ(docs_after["items"][0]["title"], "Color Theory");
  const json memos_after = core.call({{"op", "list_memos"}});
  EXPECT_TRUE(memos_after["memos"].empty());

  // Create another memo and delete it cleanly (removes backing .meowo file).
  const json m2 = core.call(
      {{"op", "create_memo"}, {"basicMarkdown", "Temporary quick thought"}});
  const std::string m2_id = m2["memo"]["id"];
  const std::string m2_doc = m2["memo"]["documentId"];
  EXPECT_TRUE(fs::exists(dir.path / "documents" / (m2_doc + ".meowo")));
  core.call({{"op", "delete_memo"}, {"id", m2_id}});
  EXPECT_FALSE(fs::exists(dir.path / "documents" / (m2_doc + ".meowo")));
}
