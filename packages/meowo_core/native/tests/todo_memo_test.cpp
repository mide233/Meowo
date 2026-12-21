#include "helpers.h"
#include "fsrs.h"

#include <cmath>
#include <fstream>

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

TEST(TodoMemoTest, SourceRefDeepLinkingAndValidation) {
  TempDir dir;
  Core core(dir.path);

  const json doc = core.call({{"op", "create_document"}, {"title", "Quantum Notes"}});
  const std::string doc_id = doc["document"]["id"];

  const json src_ref{{"documentId", doc_id},
                     {"documentTitle", "Quantum Notes"},
                     {"pageIndex", 4},
                     {"pageLabel", "iv"},
                     {"excerpt", "Wave-particle duality"}};

  // Todo item with sourceRef roundtrip + clearSourceRef.
  const json todo = core.call({{"op", "create_todo_item"},
                               {"title", "Review duality proof"},
                               {"sourceRef", src_ref}});
  const std::string todo_id = todo["item"]["id"];
  ASSERT_TRUE(todo["item"]["sourceRef"].is_object());
  EXPECT_EQ(todo["item"]["sourceRef"]["documentId"], doc_id);
  EXPECT_EQ(todo["item"]["sourceRef"]["pageIndex"], 4);
  EXPECT_EQ(todo["item"]["sourceRef"]["pageLabel"], "iv");

  const json listed_todos = core.call({{"op", "list_todo_items"}});
  ASSERT_EQ(listed_todos["items"].size(), 1u);
  EXPECT_EQ(listed_todos["items"][0]["sourceRef"]["documentTitle"], "Quantum Notes");

  const json cleared_todo = core.call(
      {{"op", "update_todo_item"}, {"id", todo_id}, {"clearSourceRef", true}});
  EXPECT_TRUE(cleared_todo["item"]["sourceRef"].is_null());

  // Memo with sourceRef + invalid sourceRef rejection.
  const json memo = core.call({{"op", "create_memo"},
                               {"basicMarkdown", "> Wave-particle duality\n\n#physics"},
                               {"sourceRef", src_ref}});
  const std::string memo_id = memo["memo"]["id"];
  ASSERT_TRUE(memo["memo"]["sourceRef"].is_object());
  EXPECT_EQ(memo["memo"]["sourceRef"]["documentId"], doc_id);

  EXPECT_CORE_ERROR(
      core.call({{"op", "create_todo_item"},
                 {"title", "Bad ref"},
                 {"sourceRef", json{{"documentTitle", "Missing IDs"}}}}),
      "bad_request");

  // Todo linked back to a memoId.
  const json linked_todo = core.call(
      {{"op", "create_todo_item"},
       {"title", "Follow up on memo"},
       {"sourceRef", json{{"memoId", memo_id}, {"documentTitle", "Memo"}}}});
  EXPECT_EQ(linked_todo["item"]["sourceRef"]["memoId"], memo_id);
}

TEST(TodoMemoTest, FlomoTagsExtractionFilteringAndPagination) {
  TempDir dir;
  Core core(dir.path);

  const json m1 = core.call(
      {{"op", "create_memo"},
       {"basicMarkdown",
        "# Heading Not A Tag\nCheck https://example.com#anchor and `#inline_code`.\n"
        "```cpp\n#fenced_code\n```\n"
        "Real tags: #Reading/Physics #阅读/量子 #Ideas!"}});
  const std::string m1_id = m1["memo"]["id"];
  ASSERT_EQ(m1["memo"]["tags"].size(), 3u);
  EXPECT_EQ(m1["memo"]["tags"][0], "reading/physics");
  EXPECT_EQ(m1["memo"]["tags"][1], "阅读/量子");
  EXPECT_EQ(m1["memo"]["tags"][2], "ideas");

  const json m2 = core.call(
      {{"op", "create_memo"},
       {"basicMarkdown", "Another note #reading #ideas"}});
  const std::string m2_id = m2["memo"]["id"];

  const json m3 = core.call(
      {{"op", "create_memo"},
       {"basicMarkdown", "Plain note without tags"}});
  (void)m3;

  // list_memo_tags aggregates counts sorted by count DESC, tag ASC.
  const json tags_res = core.call({{"op", "list_memo_tags"}});
  ASSERT_EQ(tags_res["tags"].size(), 4u);
  EXPECT_EQ(tags_res["tags"][0]["tag"], "ideas");
  EXPECT_EQ(tags_res["tags"][0]["count"], 2);

  // Hierarchical prefix match: filtering #reading matches both #reading and #reading/physics.
  const json by_reading = core.call({{"op", "list_memos"}, {"tag", "#Reading"}});
  ASSERT_EQ(by_reading["memos"].size(), 2u);
  EXPECT_EQ(by_reading["total"], 2);
  EXPECT_EQ(by_reading["hasMore"], false);

  // Pagination: limit=2 on 3 memos reports hasMore=true, offset=2 reports hasMore=false.
  const json page0 = core.call({{"op", "list_memos"}, {"limit", 2}, {"offset", 0}});
  ASSERT_EQ(page0["memos"].size(), 2u);
  EXPECT_EQ(page0["total"], 3);
  EXPECT_EQ(page0["hasMore"], true);
  const json page1 = core.call({{"op", "list_memos"}, {"limit", 2}, {"offset", 2}});
  ASSERT_EQ(page1["memos"].size(), 1u);
  EXPECT_EQ(page1["hasMore"], false);

  // Updating markdown re-syncs memo_tags; deleting memo cascades memo_tags.
  core.call({{"op", "update_memo"}, {"id", m1_id}, {"basicMarkdown", "Updated #swift"}});
  const json by_swift = core.call({{"op", "list_memos"}, {"tag", "swift"}});
  ASSERT_EQ(by_swift["memos"].size(), 1u);
  EXPECT_EQ(by_swift["memos"][0]["id"], m1_id);

  core.call({{"op", "delete_memo"}, {"id", m2_id}});
  const json after_del = core.call({{"op", "list_memo_tags"}});
  ASSERT_EQ(after_del["tags"].size(), 1u);
  EXPECT_EQ(after_del["tags"][0]["tag"], "swift");
}

TEST(TodoMemoTest, TodoReorderAndRecurringRollover) {
  TempDir dir;
  Core core(dir.path);

  const json a = core.call({{"op", "create_todo_item"}, {"title", "Alpha"}});
  const json b = core.call({{"op", "create_todo_item"}, {"title", "Beta"}});
  const json c = core.call({{"op", "create_todo_item"}, {"title", "Gamma"}});
  const std::string a_id = a["item"]["id"];
  const std::string b_id = b["item"]["id"];
  const std::string c_id = c["item"]["id"];

  // Reorder Gamma -> Alpha -> Beta and verify sortOrder persists in listing.
  core.call({{"op", "reorder_todo_items"},
             {"orderedIds", json::array({c_id, a_id, b_id})}});
  const json listed = core.call({{"op", "list_todo_items"}, {"filter", "all"}});
  ASSERT_EQ(listed["items"].size(), 3u);
  EXPECT_EQ(listed["items"][0]["id"], c_id);
  EXPECT_EQ(listed["items"][1]["id"], a_id);
  EXPECT_EQ(listed["items"][2]["id"], b_id);

  // Create a recurring weekday task due Friday 2026-01-02 -> completing spawns Monday 2026-01-05!
  const json rec = core.call(
      {{"op", "create_todo_item"},
       {"title", "Standup"},
       {"dueDate", "2026-01-02"},
       {"recurrence", json{{"freq", "weekdays"}, {"interval", 1}}},
       {"steps", json::array({{{"title", "Check blockers"}, {"completed", true}}})}});
  const std::string rec_id = rec["item"]["id"];
  ASSERT_EQ(rec["item"]["recurrence"]["freq"], "weekdays");

  const json done = core.call(
      {{"op", "update_todo_item"}, {"id", rec_id}, {"completed", true}});
  ASSERT_TRUE(done["item"]["completed"].get<bool>());
  ASSERT_TRUE(done.contains("nextItem"));
  EXPECT_EQ(done["nextItem"]["title"], "Standup");
  EXPECT_EQ(done["nextItem"]["completed"], false);
  EXPECT_EQ(done["nextItem"]["dueDate"], "2026-01-05");
  ASSERT_EQ(done["nextItem"]["steps"].size(), 1u);
  EXPECT_EQ(done["nextItem"]["steps"][0]["completed"], false);
}

TEST(TodoMemoTest, FlashcardsSm2SchedulingAndHeatmap) {
  TempDir dir;
  Core core(dir.path);

  const json doc = core.call({{"op", "create_document"}, {"title", "Linear Algebra"}});
  const std::string doc_id = doc["document"]["id"];

  const json created = core.call({
      {"op", "create_flashcard"},
      {"frontMarkdown", "State the spectral theorem"},
      {"backMarkdown", "$$A = Q \\Lambda Q^T$$"},
      {"deck", "Math"},
      {"sourceRef", json{{"documentId", doc_id}, {"documentTitle", "Linear Algebra"}, {"pageIndex", 4}}},
  });
  const std::string fc_id = created["flashcard"]["id"];
  EXPECT_EQ(created["flashcard"]["deck"], "Math");
  EXPECT_EQ(created["flashcard"]["repetitions"], 0);
  EXPECT_EQ(created["flashcard"]["sourceRef"]["pageIndex"], 4);

  const int64_t t0 = 1767225600000LL;  // 2026-01-01T00:00:00Z
  // First Good review -> 1 day interval, reps=1
  const json r1 = core.call({{"op", "review_flashcard"}, {"id", fc_id}, {"rating", 3}, {"nowMs", t0}});
  EXPECT_EQ(r1["flashcard"]["intervalDays"], 1);
  EXPECT_EQ(r1["flashcard"]["repetitions"], 1);
  EXPECT_EQ(r1["dueCount"], 0);

  // Second Good review -> 6 days interval, reps=2
  const json r2 = core.call({{"op", "review_flashcard"}, {"id", fc_id}, {"rating", 3}, {"nowMs", t0 + 86400000LL}});
  EXPECT_EQ(r2["flashcard"]["intervalDays"], 6);
  EXPECT_EQ(r2["flashcard"]["repetitions"], 2);

  // Again rating resets reps to 0, interval 0, ease drops
  const json r3 = core.call({{"op", "review_flashcard"}, {"id", fc_id}, {"rating", 1}, {"nowMs", t0 + 2 * 86400000LL}});
  EXPECT_EQ(r3["flashcard"]["intervalDays"], 0);
  EXPECT_EQ(r3["flashcard"]["repetitions"], 0);
  EXPECT_LT(r3["flashcard"]["ease"].get<double>(), 2.5);

  // Heatmap reports 3 reviews and active streak
  const json hm = core.call({{"op", "get_study_heatmap"}, {"days", 14}, {"nowMs", t0 + 2 * 86400000LL}});
  EXPECT_EQ(hm["days"].size(), 14u);
  EXPECT_EQ(hm["totalReviews"], 3);
  EXPECT_GE(hm["streakDays"].get<int64_t>(), 3);

  // Update and delete work cleanly
  const json upd = core.call({{"op", "update_flashcard"}, {"id", fc_id}, {"deck", "Eigen"}});
  EXPECT_EQ(upd["flashcard"]["deck"], "Eigen");
  const json del = core.call({{"op", "delete_flashcard"}, {"id", fc_id}});
  EXPECT_EQ(del["deleted"], true);
}

TEST(TodoMemoTest, ListDocumentBacklinksAggregatesAndFiltersByPage) {
  TempDir dir;
  Core core(dir.path);

  const json doc = core.call({{"op", "create_document"}, {"title", "Optics Textbook"}});
  const std::string doc_id = doc["document"]["id"];
  const json other = core.call({{"op", "create_document"}, {"title", "Other Book"}});
  const std::string other_id = other["document"]["id"];

  // Create linked Flashcard (p.2), Memo (p.2), Memo (p.5), Todo (p.5), and unrelated item.
  core.call({{"op", "create_flashcard"},
             {"frontMarkdown", "Snell's Law?"},
             {"backMarkdown", "$$n_1\\sin\\theta_1 = n_2\\sin\\theta_2$$"},
             {"deck", "Optics"},
             {"sourceRef", {{"documentId", doc_id}, {"pageIndex", 2}, {"pageLabel", "3"}}}});
  core.call({{"op", "create_memo"},
             {"basicMarkdown", "Key insight on refraction #optics"},
             {"sourceRef", {{"documentId", doc_id}, {"pageIndex", 2}, {"pageLabel", "3"}}}});
  core.call({{"op", "create_memo"},
             {"basicMarkdown", "Dispersion prism notes"},
             {"sourceRef", {{"documentId", doc_id}, {"pageIndex", 5}, {"pageLabel", "6"}}}});
  core.call({{"op", "create_todo_item"},
             {"title", "Derive Brewster angle"},
             {"sourceRef", {{"documentId", doc_id}, {"pageIndex", 5}, {"pageLabel", "6"}}}});
  core.call({{"op", "create_memo"},
             {"basicMarkdown", "Unrelated note"},
             {"sourceRef", {{"documentId", other_id}, {"pageIndex", 0}}}});

  const json all = core.call({{"op", "list_document_backlinks"}, {"documentId", doc_id}});
  EXPECT_EQ(all["counts"]["flashcards"], 1);
  EXPECT_EQ(all["counts"]["memos"], 2);
  EXPECT_EQ(all["counts"]["todos"], 1);
  EXPECT_EQ(all["flashcards"].size(), 1u);
  EXPECT_EQ(all["memos"].size(), 2u);
  EXPECT_EQ(all["todos"].size(), 1u);

  const json page2 = core.call(
      {{"op", "list_document_backlinks"}, {"documentId", doc_id}, {"pageIndex", 2}});
  EXPECT_EQ(page2["counts"]["flashcards"], 1);
  EXPECT_EQ(page2["counts"]["memos"], 1);
  EXPECT_EQ(page2["counts"]["todos"], 0);

  const json page5 = core.call(
      {{"op", "list_document_backlinks"}, {"documentId", doc_id}, {"pageIndex", 5}});
  EXPECT_EQ(page5["counts"]["flashcards"], 0);
  EXPECT_EQ(page5["counts"]["memos"], 1);
  EXPECT_EQ(page5["counts"]["todos"], 1);

  EXPECT_CORE_ERROR(
      core.call({{"op", "list_document_backlinks"}, {"documentId", "../bad"}}),
      "bad_request");
}

TEST(TodoMemoTest, Fsrs5SchedulingLosslessBootstrapAndO1Diagnostics) {
  // Exact FSRS-5 power-law forgetting curve: R(S, S) == 0.90.
  EXPECT_NEAR(meowo::fsrs_retrievability(10.0, 10.0), 0.90, 1e-6);
  EXPECT_GT(meowo::fsrs_next_interval(20.0, 0.85),
            meowo::fsrs_next_interval(20.0, 0.95));

  TempDir dir;
  Core core(dir.path);

  const int64_t t0 = 1766000000000LL;
  const int64_t day = 86400LL * 1000LL;

  const json c1 = core.call({{"op", "create_flashcard"},
                             {"frontMarkdown", "FSRS Card"},
                             {"backMarkdown", "Answer"},
                             {"deck", "Physics"}});
  const std::string id1 = c1["flashcard"]["id"];

  const json c2 = core.call({{"op", "create_flashcard"},
                             {"frontMarkdown", "SM2 Legacy Card"},
                             {"backMarkdown", "Answer 2"},
                             {"deck", "Physics"}});
  const std::string id2 = c2["flashcard"]["id"];

  // First FSRS-5 Good review: stability ~3.17d -> interval 3d at 90% retention.
  const json r1 = core.call({{"op", "review_flashcard"},
                             {"id", id1},
                             {"rating", 3},
                             {"scheduler", "fsrs"},
                             {"desiredRetention", 0.90},
                             {"nowMs", t0}});
  EXPECT_GT(r1["flashcard"]["stability"].get<double>(), 3.0);
  EXPECT_EQ(r1["flashcard"]["fsrsState"].get<int>(), 2);
  EXPECT_GE(r1["flashcard"]["intervalDays"].get<int64_t>(), 3);

  // Second FSRS-5 Good review after 4 days grows stability meaningfully.
  const double s1 = r1["flashcard"]["stability"].get<double>();
  const json r2 = core.call({{"op", "review_flashcard"},
                             {"id", id1},
                             {"rating", 3},
                             {"scheduler", "fsrs"},
                             {"desiredRetention", 0.90},
                             {"nowMs", t0 + 4 * day}});
  EXPECT_GT(r2["flashcard"]["stability"].get<double>(), s1 * 2.0);

  // SM-2 card reviewed twice, then seamlessly switched to FSRS-5 (lossless bootstrap).
  core.call({{"op", "review_flashcard"}, {"id", id2}, {"rating", 3}, {"scheduler", "sm2"}, {"nowMs", t0}});
  core.call({{"op", "review_flashcard"}, {"id", id2}, {"rating", 3}, {"scheduler", "sm2"}, {"nowMs", t0 + day}});
  const json r_boot = core.call({{"op", "review_flashcard"},
                                 {"id", id2},
                                 {"rating", 3},
                                 {"scheduler", "fsrs"},
                                 {"desiredRetention", 0.90},
                                 {"nowMs", t0 + 7 * day}});
  EXPECT_GT(r_boot["flashcard"]["stability"].get<double>(), 6.0);
  EXPECT_GE(r_boot["flashcard"]["repetitions"].get<int64_t>(), 3);

  // O(1) SQLite diagnostics inside get_study_heatmap.
  const json hm = core.call({{"op", "get_study_heatmap"},
                             {"deck", "Physics"},
                             {"nowMs", t0 + 7 * day}});
  ASSERT_TRUE(hm.contains("diagnostics"));
  EXPECT_EQ(hm["diagnostics"]["totalCount"].get<int64_t>(), 2);
  EXPECT_EQ(hm["diagnostics"]["forecast7Days"].size(), 7u);
  EXPECT_TRUE(hm["diagnostics"]["avgRetrievability"].is_number_integer());
  EXPECT_GE(hm["diagnostics"]["avgRetrievability"].get<int64_t>(), 80);
}

TEST(TodoMemoTest, ApkgRoundTripReadOnlyExportAndSecurityGuards) {
  TempDir src_dir;
  Core src_core(src_dir.path);

  src_core.call({{"op", "create_flashcard"},
                 {"frontMarkdown", "What is Newton's 2nd law?"},
                 {"backMarkdown", "F = ma"},
                 {"deck", "Mechanics"}});
  src_core.call({{"op", "create_flashcard"},
                 {"frontMarkdown", "<!--c:2-->\nThe {{c1::heart}} pumps {{c2::blood}}."},
                 {"backMarkdown", "Circulatory system"},
                 {"deck", "Biology"}});

  const auto apkg_path = src_dir.path / "meowo-deck.apkg";
  const json exp = src_core.call({{"op", "export_apkg"},
                                  {"targetPath", apkg_path.string()}});
  EXPECT_EQ(exp["exportedCount"].get<int64_t>(), 2);
  EXPECT_GT(exp["size"].get<int64_t>(), 256);

  // overwrite=false rejects existing file cleanly.
  EXPECT_CORE_ERROR(
      src_core.call({{"op", "export_apkg"},
                     {"targetPath", apkg_path.string()},
                     {"overwrite", false}}),
      "target_exists");

  // Read-only second instance is allowed to export_apkg without writing inside workspace!
  Core ro_core(src_dir.path);
  const auto ro_apkg = src_dir.path / "ro-deck.apkg";
  const json ro_exp = ro_core.call({{"op", "export_apkg"},
                                    {"targetPath", ro_apkg.string()},
                                    {"deck", "Biology"}});
  EXPECT_EQ(ro_exp["exportedCount"].get<int64_t>(), 1);

  // Import into a brand new workspace and verify round-trip fidelity!
  TempDir dst_dir;
  Core dst_core(dst_dir.path);
  const json imp = dst_core.call({{"op", "import_apkg"},
                                  {"sourcePath", apkg_path.string()}});
  EXPECT_EQ(imp["importedCount"].get<int64_t>(), 2);
  const json listed = dst_core.call({{"op", "list_flashcards"}});
  ASSERT_EQ(listed["flashcards"].size(), 2u);
  bool found_basic = false;
  bool found_cloze = false;
  for (const auto& fc : listed["flashcards"]) {
    if (fc["deck"] == "Mechanics" &&
        fc["frontMarkdown"].get<std::string>().find("Newton") != std::string::npos) {
      found_basic = true;
    }
    if (fc["deck"] == "Biology" &&
        fc["frontMarkdown"].get<std::string>().rfind("<!--c:2-->\n", 0) == 0 &&
        fc["frontMarkdown"].get<std::string>().find("{{c2::blood}}") != std::string::npos) {
      found_cloze = true;
    }
  }
  EXPECT_TRUE(found_basic);
  EXPECT_TRUE(found_cloze);

  // Corrupt non-ZIP file is rejected cleanly.
  const auto bad_path = dst_dir.path / "corrupt.apkg";
  {
    std::ofstream bad(bad_path, std::ios::binary);
    bad << "not a zip archive at all";
  }
  EXPECT_CORE_ERROR(
      dst_core.call({{"op", "import_apkg"}, {"sourcePath", bad_path.string()}}),
      "invalid_document_format");
}
