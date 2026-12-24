#include "helpers.h"

#include <chrono>
#include <cmath>
#include <fstream>
#include <thread>

#include <gtest/gtest.h>
#include <sqlite3.h>

#include <filesystem>
#include <fstream>

using namespace meowo_test;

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

  // Create a memo natively in workspace.sqlite (zero shadow .meowo files).
  const json created = core.call(
      {{"op", "create_memo"},
       {"basicMarkdown", "Remember to review **color theory** notes"},
       {"detailMarkdown", "## Key Points\n- Warm light, cool shadow"}});
  const std::string memo_id = created["memo"]["id"];
  ASSERT_FALSE(memo_id.empty());
  EXPECT_FALSE(fs::exists(dir.path / "documents"));

  // Memos stay cleanly separated from the main Library documents list & count.
  const json docs = core.call({{"op", "list_documents"}});
  EXPECT_TRUE(docs["items"].empty());
  const json info = core.call({{"op", "workspace_info"}});
  EXPECT_EQ(info["documentCount"], 0);

  // Stream a real binary file attachment into the content-addressed BlobStore.
  const fs::path sample_file = dir.path / "sketch.txt";
  {
    std::ofstream out(sample_file, std::ios::binary);
    out << "sketch payload";
  }
  const json added = core.call({{"op", "add_asset_file"},
                                {"sourcePath", sample_file.string()},
                                {"name", "sketch.txt"},
                                {"mime", "text/plain"}});
  const std::string asset_id = added["id"];
  ASSERT_EQ(asset_id.size(), 64u);
  expect_blob_matches_file(dir.path, asset_id, sample_file);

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

  // Search memos by text & attachment name without JSON key false positives.
  const json found = core.call({{"op", "list_memos"}, {"query", "sketch.txt"}});
  ASSERT_EQ(found["memos"].size(), 1u);
  EXPECT_EQ(found["memos"][0]["id"], memo_id);
  const json no_false_pos = core.call({{"op", "list_memos"}, {"query", "assetId"}});
  EXPECT_TRUE(no_false_pos["memos"].empty());

  // Blob referenced by memo_attachments resists deletion.
  const json blob_info = core.call({{"op", "asset_info"}, {"assetId", asset_id}});
  EXPECT_EQ(blob_info["id"], asset_id);
  EXPECT_CORE_ERROR(
      core.call({{"op", "delete_asset"}, {"assetId", asset_id}}),
      "asset_in_use");

  // Promote memo to a full Library Note (zero blob duplication) and delete source memo.
  const json promoted = core.call({{"op", "promote_memo_to_note"},
                                   {"id", memo_id},
                                   {"title", "Color Theory"},
                                   {"deleteMemo", true}});
  const std::string note_id = promoted["document"]["id"];
  ASSERT_FALSE(note_id.empty());
  EXPECT_NE(note_id, memo_id);
  const json docs_after = core.call({{"op", "list_documents"}});
  ASSERT_EQ(docs_after["items"].size(), 1u);
  EXPECT_EQ(docs_after["items"][0]["title"], "Color Theory");
  const json memos_after = core.call({{"op", "list_memos"}});
  EXPECT_TRUE(memos_after["memos"].empty());

  // Markdown export works cleanly on the promoted note document.
  const fs::path md_target = dir.path / "memo-export.md";
  const json exported = core.call({{"op", "export_markdown"},
                                   {"documentId", note_id},
                                   {"targetPath", md_target.string()}});
  EXPECT_GT(exported["size"].get<int64_t>(), 0);
  EXPECT_TRUE(fs::exists(md_target));

  // Blob is still referenced by the promoted note's attachment element.
  const json note_assets =
      core.call({{"op", "list_assets"}, {"documentId", note_id}});
  ASSERT_EQ(note_assets["assets"].size(), 1u);
  EXPECT_EQ(note_assets["assets"][0]["id"], asset_id);
  EXPECT_EQ(note_assets["assets"][0]["referenced"], true);

  // Create another memo with an exclusive blob and delete it cleanly (GCs orphan blob).
  const fs::path temp_file = dir.path / "temp.txt";
  write_binary_file(temp_file, "temporary memo attachment");
  const std::string temp_sha = core.call({{"op", "add_asset_file"},
                                          {"sourcePath", temp_file.string()},
                                          {"name", "temp.txt"},
                                          {"mime", "text/plain"}})["id"];
  const json m2 = core.call(
      {{"op", "create_memo"},
       {"basicMarkdown", "Temporary quick thought"},
       {"basicAssets",
        json::array({{{"assetId", temp_sha},
                      {"name", "temp.txt"},
                      {"mime", "text/plain"},
                      {"size", 25},
                      {"isImage", false}}})}});
  const std::string m2_id = m2["memo"]["id"];
  const fs::path temp_blob_path =
      dir.path / "blobs" / temp_sha.substr(0, 2) / temp_sha;
  EXPECT_TRUE(fs::exists(temp_blob_path));
  core.call({{"op", "delete_memo"}, {"id", m2_id}});
  EXPECT_FALSE(fs::exists(temp_blob_path));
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

  // Markdown '#' conflict hardening: headings with inline '#', tilde/indented
  // fences, 4-space code, multi-backtick code, LaTeX math, HTML comments,
  // reference links, inline links, hex colors, pure numbers, and punctuation
  // must NEVER produce false tags, while real tags (including line-start
  // `#工作`, `#2026计划`, `#v2`, `#add`) continue to extract cleanly.
  const json m4 = core.call(
      {{"op", "create_memo"},
       {"basicMarkdown",
        "# Heading with #not_a_tag\n"
        "  ## Subheading #include\n"
        "~~~python\n#tilde_fence\n~~~\n"
        "  ```cpp\n#indented_fence\n  ```\n"
        "    #four_space_code\n"
        "Multi-tick ``#multi_tick`` and math $#math_arg$ and $$#display_math$$\n"
        "<!-- #html_comment --> and [ref]( #inline_anchor ) and <https://a.b/#auto>\n"
        "[ref-id]: #ref_anchor\n"
        "Colors #fff #FFFFFF #2B2A27 #aabbccdd and numbers #1 #42 #2026 #1/2\n"
        "Symbols #--- #___ #=eq #+plus #$dollar \\#escaped [[Book #p5]]\n"
        "#工作 Real tags #2026计划 #v2 #add"}});
  const std::vector<std::string> expected = {"工作", "2026计划", "v2", "add"};
  ASSERT_EQ(m4["memo"]["tags"].size(), expected.size());
  for (size_t i = 0; i < expected.size(); ++i) {
    EXPECT_EQ(m4["memo"]["tags"][i], expected[i]);
  }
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
  ASSERT_TRUE(done.contains("spawnedItem"));
  EXPECT_EQ(done["spawnedItem"]["title"], "Standup");
  EXPECT_EQ(done["spawnedItem"]["completed"], false);
  EXPECT_EQ(done["spawnedItem"]["dueDate"], "2026-01-05");
  ASSERT_EQ(done["spawnedItem"]["steps"].size(), 1u);
  EXPECT_EQ(done["spawnedItem"]["steps"][0]["completed"], false);
}

TEST(TodoMemoTest, ListDocumentBacklinksAggregatesAndFiltersByPage) {
  TempDir dir;
  Core core(dir.path);

  const json doc = core.call({{"op", "create_document"}, {"title", "Optics Textbook"}});
  const std::string doc_id = doc["document"]["id"];
  const json other = core.call({{"op", "create_document"}, {"title", "Other Book"}});
  const std::string other_id = other["document"]["id"];

  // Create linked Memo (p.2), Memo (p.5), Todo (p.5), and unrelated item.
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
  EXPECT_EQ(all["totalMemos"], 2);
  EXPECT_EQ(all["totalTodos"], 1);
  EXPECT_EQ(all["memos"].size(), 2u);
  EXPECT_EQ(all["todos"].size(), 1u);

  const json page2 = core.call(
      {{"op", "list_document_backlinks"}, {"documentId", doc_id}, {"pageIndex", 2}});
  EXPECT_EQ(page2["totalMemos"], 1);
  EXPECT_EQ(page2["totalTodos"], 0);

  const json page5 = core.call(
      {{"op", "list_document_backlinks"}, {"documentId", doc_id}, {"pageIndex", 5}});
  EXPECT_EQ(page5["totalMemos"], 1);
  EXPECT_EQ(page5["totalTodos"], 1);

  EXPECT_CORE_ERROR(
      core.call({{"op", "list_document_backlinks"}, {"documentId", "../bad"}}),
      "bad_request");
}

TEST(TodoMemoTest, ListDocumentBacklinksFiltersPageBeforeApplyingLimit) {
  TempDir dir;
  Core core(dir.path);

  const json doc = core.call({{"op", "create_document"}, {"title", "Limit Test"}});
  const std::string doc_id = doc["document"]["id"];

  // Matching rows are created first so they sort after the non-matching rows
  // that would fill a SQL LIMIT applied before pageIndex filtering.
  core.call({{"op", "create_memo"},
             {"basicMarkdown", "Matching memo"},
             {"sourceRef", {{"documentId", doc_id}, {"pageIndex", 7}}}});
  core.call({{"op", "create_memo"},
             {"basicMarkdown", "Pinned memo A"},
             {"pinned", true},
             {"sourceRef", {{"documentId", doc_id}, {"pageIndex", 1}}}});
  core.call({{"op", "create_memo"},
             {"basicMarkdown", "Pinned memo B"},
             {"pinned", true},
             {"sourceRef", {{"documentId", doc_id}, {"pageIndex", 1}}}});

  core.call({{"op", "create_todo_item"},
             {"title", "Matching todo"},
             {"sourceRef", {{"documentId", doc_id}, {"pageIndex", 7}}}});
  std::this_thread::sleep_for(std::chrono::milliseconds(10));
  core.call({{"op", "create_todo_item"},
             {"title", "Later todo A"},
             {"sourceRef", {{"documentId", doc_id}, {"pageIndex", 3}}}});
  core.call({{"op", "create_todo_item"},
             {"title", "Later todo B"},
             {"sourceRef", {{"documentId", doc_id}, {"pageIndex", 3}}}});

  const json filtered = core.call(
      {{"op", "list_document_backlinks"},
       {"documentId", doc_id},
       {"pageIndex", 7},
       {"limit", 1}});
  EXPECT_EQ(filtered["totalMemos"], 1);
  EXPECT_EQ(filtered["memos"].size(), 1u);
  EXPECT_EQ(filtered["memos"][0]["basicMarkdown"], "Matching memo");
  EXPECT_EQ(filtered["totalTodos"], 1);
  EXPECT_EQ(filtered["todos"].size(), 1u);
  EXPECT_EQ(filtered["todos"][0]["title"], "Matching todo");
}

TEST(TodoMemoTest, ClearMyDayAndListAcceptsCanonicalAndLegacyKeys) {
  TempDir dir;
  Core core(dir.path);

  const json lst = core.call({{"op", "create_todo_list"}, {"name", "Work"}});
  const std::string list_id = lst["list"]["id"];

  const json t1 = core.call({{"op", "create_todo_item"},
                             {"title", "Task A"},
                             {"listId", list_id},
                             {"myDayDate", "2026-12-22"}});
  const std::string id1 = t1["item"]["id"];
  ASSERT_EQ(t1["item"]["myDayDate"], "2026-12-22");
  ASSERT_EQ(t1["item"]["listId"], list_id);

  // Canonical clearMyDay / clearList keys
  const json u1 = core.call({{"op", "update_todo_item"},
                             {"id", id1},
                             {"clearMyDay", true},
                             {"clearList", true}});
  EXPECT_TRUE(u1["item"]["myDayDate"].is_null());
  EXPECT_TRUE(u1["item"]["listId"].is_null());

  // Legacy alias clearMyDayDate / clearListId keys
  core.call({{"op", "update_todo_item"},
             {"id", id1},
             {"listId", list_id},
             {"myDayDate", "2026-12-22"}});
  const json u2 = core.call({{"op", "update_todo_item"},
                             {"id", id1},
                             {"clearMyDayDate", true},
                             {"clearListId", true}});
  EXPECT_TRUE(u2["item"]["myDayDate"].is_null());
  EXPECT_TRUE(u2["item"]["listId"].is_null());
}

TEST(TodoMemoTest, ReplacingMemoAttachmentReclaimsOldBlob) {
  TempDir dir;
  Core core(dir.path);
  const fs::path first = dir.path / "first.txt";
  const fs::path second = dir.path / "second.txt";
  write_binary_file(first, "first attachment");
  write_binary_file(second, "second attachment");
  const std::string first_sha = core.call({{"op", "add_asset_file"},
                                           {"sourcePath", first.string()},
                                           {"name", "first.txt"},
                                           {"mime", "text/plain"}})["id"];
  const std::string second_sha = core.call({{"op", "add_asset_file"},
                                            {"sourcePath", second.string()},
                                            {"name", "second.txt"},
                                            {"mime", "text/plain"}})["id"];
  const std::string memo_id = core.call(
      {{"op", "create_memo"},
       {"basicMarkdown", "Attachment swap"},
       {"basicAssets",
        json::array({{{"assetId", first_sha},
                      {"name", "first.txt"},
                      {"mime", "text/plain"},
                      {"size", 16},
                      {"isImage", false}}})}})["memo"]["id"];
  const fs::path first_path = dir.path / "blobs" / first_sha.substr(0, 2) / first_sha;
  ASSERT_TRUE(fs::exists(first_path));
  core.call({{"op", "update_memo"},
             {"id", memo_id},
             {"basicAssets",
              json::array({{{"assetId", second_sha},
                            {"name", "second.txt"},
                            {"mime", "text/plain"},
                            {"size", 17},
                            {"isImage", false}}})}});
  EXPECT_FALSE(fs::exists(first_path));
  const json loaded = core.call({{"op", "get_memo"}, {"id", memo_id}});
  ASSERT_EQ(loaded["memo"]["basicAssets"].size(), 1u);
  EXPECT_EQ(loaded["memo"]["basicAssets"][0]["assetId"], second_sha);
}
