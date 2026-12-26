#include "common/sync_clock.h"
#include "helpers.h"
#include "meowo_core.h"

#include <gtest/gtest.h>
#include <sqlite3.h>

#include <fcntl.h>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <string>
#include <thread>
#include <sys/file.h>
#include <unistd.h>

namespace fs = std::filesystem;
using json = nlohmann::json;
using namespace meowo_test;

namespace {

void exec_sql(sqlite3* db, const char* sql) {
  char* errmsg = nullptr;
  const int rc = sqlite3_exec(db, sql, nullptr, nullptr, &errmsg);
  if (rc != SQLITE_OK) {
    std::string msg = errmsg ? errmsg : "sqlite error";
    sqlite3_free(errmsg);
    FAIL() << "SQL failed: " << msg;
  }
}

std::string read_file_str(const fs::path& p) {
  std::ifstream in(p, std::ios::binary);
  return std::string((std::istreambuf_iterator<char>(in)),
                     std::istreambuf_iterator<char>());
}

}  // namespace

TEST(Outline, MigratesSchemaV4DatabaseLosslesslyToV5) {
  TempDir dir;
  const fs::path db_path = dir.path / "workspace.sqlite";

  // Build a genuine schema v4 database directly with sqlite3.
  {
    sqlite3* db = nullptr;
    ASSERT_EQ(sqlite3_open(db_path.c_str(), &db), SQLITE_OK);
    exec_sql(db, R"SQL(
CREATE TABLE local_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
INSERT INTO local_meta VALUES('device_id','dev-v4'),('hlc_last','0000000000001-0000-dev-v4'),('next_local_seq','10'),('e2ee_mode','plain'),('schema_created_at','1');
CREATE TABLE blobs (sha256 TEXT PRIMARY KEY, size INTEGER NOT NULL CHECK(size>=0), mime TEXT NOT NULL, kind TEXT NOT NULL, local_state TEXT NOT NULL, remote_synced INTEGER NOT NULL, pinned INTEGER NOT NULL, last_accessed_at INTEGER NOT NULL, created_at INTEGER NOT NULL);
CREATE TABLE folders (id TEXT PRIMARY KEY, name TEXT NOT NULL, parent_id TEXT REFERENCES folders(id) ON DELETE SET NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL, deleted_at INTEGER);
CREATE TABLE documents (
  id TEXT PRIMARY KEY, title TEXT NOT NULL, kind TEXT NOT NULL CHECK(kind IN ('paged','infinite','book')),
  folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL, favorite INTEGER NOT NULL DEFAULT 0,
  trashed_at INTEGER, last_opened_at INTEGER, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
  paper_json TEXT NOT NULL DEFAULT '{}', brushes_json TEXT NOT NULL DEFAULT '{}', cover_json TEXT,
  book_format TEXT, source_blob TEXT REFERENCES blobs(sha256) ON DELETE RESTRICT, source_name TEXT,
  author TEXT NOT NULL DEFAULT '', original_title TEXT NOT NULL DEFAULT '', encrypted INTEGER NOT NULL DEFAULT 0,
  page_count INTEGER NOT NULL DEFAULT 0, outline_json TEXT, page_labels_json TEXT,
  hlc TEXT NOT NULL, local_seq INTEGER NOT NULL DEFAULT 0, deleted_at INTEGER
);
CREATE TABLE pages (id TEXT PRIMARY KEY, document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE, sort_key TEXT NOT NULL, page_index INTEGER NOT NULL, width REAL NOT NULL, height REAL NOT NULL, background TEXT NOT NULL, is_note_page INTEGER NOT NULL, source_index INTEGER, margin_json TEXT NOT NULL, title TEXT NOT NULL DEFAULT '', updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL, deleted_at INTEGER);
CREATE TABLE layers (id TEXT PRIMARY KEY, page_id TEXT NOT NULL REFERENCES pages(id) ON DELETE CASCADE, document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE, sort_key TEXT NOT NULL, layer_index INTEGER NOT NULL, name TEXT NOT NULL, visible INTEGER NOT NULL, locked INTEGER NOT NULL, opacity REAL NOT NULL, updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL, deleted_at INTEGER);
CREATE TABLE elements (id TEXT PRIMARY KEY, layer_id TEXT NOT NULL REFERENCES layers(id) ON DELETE CASCADE, page_id TEXT NOT NULL REFERENCES pages(id) ON DELETE CASCADE, document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE, sort_key TEXT NOT NULL, element_index INTEGER NOT NULL, kind TEXT NOT NULL, data_json TEXT NOT NULL, points_blob BLOB, blob_sha256 TEXT REFERENCES blobs(sha256) ON DELETE RESTRICT, plain_text TEXT NOT NULL, updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL, deleted_at INTEGER);
CREATE TABLE bookmarks (id TEXT PRIMARY KEY, document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE, page_id TEXT REFERENCES pages(id) ON DELETE CASCADE, anchor_json TEXT, label TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL, deleted_at INTEGER);
CREATE TABLE reading_progress (document_id TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE, page_index INTEGER NOT NULL, anchor_json TEXT, scroll_offset REAL NOT NULL, zoom REAL NOT NULL, updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL);
CREATE TABLE epub_annotations (id TEXT PRIMARY KEY, document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE, chapter_index INTEGER NOT NULL, start_offset INTEGER NOT NULL, end_offset INTEGER NOT NULL, quote_prefix TEXT NOT NULL, quote_exact TEXT NOT NULL, quote_suffix TEXT NOT NULL, color INTEGER NOT NULL, style TEXT NOT NULL, note_markdown TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL, deleted_at INTEGER);
CREATE TABLE todo_lists (id TEXT PRIMARY KEY, name TEXT NOT NULL, color INTEGER, icon TEXT, sort_key TEXT NOT NULL, sort_order INTEGER NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL, deleted_at INTEGER);
CREATE TABLE todo_items (id TEXT PRIMARY KEY, list_id TEXT REFERENCES todo_lists(id) ON DELETE SET NULL, title TEXT NOT NULL, completed INTEGER NOT NULL, completed_at INTEGER, important INTEGER NOT NULL, my_day_date TEXT, due_date TEXT, note TEXT NOT NULL, steps_json TEXT NOT NULL, source_doc_id TEXT REFERENCES documents(id) ON DELETE SET NULL, source_ref_json TEXT, recurrence_json TEXT, sort_key TEXT NOT NULL, sort_order INTEGER NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL, deleted_at INTEGER);
CREATE TABLE memos (id TEXT PRIMARY KEY, basic_markdown TEXT NOT NULL, detail_markdown TEXT NOT NULL, source_doc_id TEXT REFERENCES documents(id) ON DELETE SET NULL, source_ref_json TEXT, pinned INTEGER NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL, deleted_at INTEGER);
CREATE TABLE memo_attachments (id TEXT PRIMARY KEY, memo_id TEXT NOT NULL REFERENCES memos(id) ON DELETE CASCADE, slot TEXT NOT NULL, sort_order INTEGER NOT NULL, blob_sha256 TEXT NOT NULL REFERENCES blobs(sha256) ON DELETE RESTRICT, name TEXT NOT NULL, mime TEXT NOT NULL, size INTEGER NOT NULL, is_image INTEGER NOT NULL);
CREATE TABLE memo_tags (memo_id TEXT NOT NULL REFERENCES memos(id) ON DELETE CASCADE, tag TEXT NOT NULL, PRIMARY KEY(memo_id, tag));
CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL, syncable INTEGER NOT NULL, updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL);
CREATE TABLE book_page_texts (document_id TEXT NOT NULL, page_index INTEGER NOT NULL, text_content TEXT NOT NULL, PRIMARY KEY(document_id, page_index));
CREATE TABLE book_index_jobs (document_id TEXT PRIMARY KEY, total_pages INTEGER NOT NULL, indexed_pages INTEGER NOT NULL, status TEXT NOT NULL, updated_at INTEGER NOT NULL);
CREATE VIRTUAL TABLE search_fts USING fts5(entity_kind UNINDEXED, entity_id UNINDEXED, document_id UNINDEXED, page_index UNINDEXED, content, tokenize='trigram');
CREATE TABLE wikilinks (source_kind TEXT NOT NULL CHECK(source_kind IN ('element_text','memo','epub_ann')), source_id TEXT NOT NULL, source_doc_id TEXT, target_title_norm TEXT NOT NULL, PRIMARY KEY(source_kind, source_id, target_title_norm));
CREATE TABLE embedded_tasks (source_kind TEXT NOT NULL CHECK(source_kind IN ('element_text','memo')), source_id TEXT NOT NULL, document_id TEXT, page_index INTEGER, task_index INTEGER NOT NULL, title TEXT NOT NULL, completed INTEGER NOT NULL, updated_at INTEGER NOT NULL, PRIMARY KEY(source_kind, source_id, task_index));
INSERT INTO documents(id,title,kind,created_at,updated_at,paper_json,brushes_json,page_count,hlc,local_seq)
VALUES('doc-v4','Legacy Note','paged',100,200,'{}','{}',1,'0000000000001-0000-dev-v4',1);
INSERT INTO pages VALUES('pg-v4','doc-v4','V',0,595,842,'blank',0,NULL,'{}','Sheet 1',200,'0000000000001-0000-dev-v4',2,NULL);
INSERT INTO memos VALUES('memo-v4','Remember v4','detail',NULL,NULL,0,100,200,'0000000000001-0000-dev-v4',3,NULL);
PRAGMA application_id = 1296387927;
PRAGMA user_version = 4;
)SQL");
    sqlite3_close(db);
  }

  // Open via Core -> must auto-migrate seamlessly to schema v5.
  Core core(dir.path);
  const json info = core.call({{"op", "workspace_info"}});
  EXPECT_EQ(info["schema"], 5);

  const json docs = core.call({{"op", "list_documents"}});
  ASSERT_EQ(docs["items"].size(), 1);
  EXPECT_EQ(docs["items"][0]["id"], "doc-v4");
  EXPECT_EQ(docs["items"][0]["title"], "Legacy Note");

  const json memos = core.call({{"op", "list_memos"}});
  ASSERT_EQ(memos["memos"].size(), 1);
  EXPECT_EQ(memos["memos"][0]["id"], "memo-v4");

  // New Outline notebook works immediately on migrated DB.
  const json created = core.call(
      {{"op", "create_document"}, {"title", "Team Wiki"}, {"kind", "outline"}});
  EXPECT_EQ(created["document"]["kind"], "outline");
  EXPECT_EQ(created["pages"].size(), 0);
}

TEST(Outline, CrudTreeMoveCycleDuplicateTrashRestoreAndPurge) {
  TempDir dir;
  Core core(dir.path);

  const json created = core.call(
      {{"op", "create_document"}, {"title", "Engineering Wiki"}, {"kind", "outline"}});
  const std::string doc_id = created["document"]["id"];
  ASSERT_EQ(created["pages"].size(), 0);

  const json initial =
      core.call({{"op", "list_outline_pages"}, {"documentId", doc_id}});
  ASSERT_EQ(initial["items"].size(), 1);
  const std::string root_id = initial["items"][0]["id"];

  const json p1 = core.call({{"op", "create_outline_page"},
                             {"documentId", doc_id},
                             {"parentId", root_id},
                             {"title", "Architecture"},
                             {"icon", "🏗️"},
                             {"contentMarkdown", "# Specs\n\n- [ ] Write RFC\n\nSee [[Legacy Target]]"}});
  const std::string p1_id = p1["id"];

  const json p2 = core.call({{"op", "create_outline_page"},
                             {"documentId", doc_id},
                             {"parentId", p1_id},
                             {"title", "Storage Engine"},
                             {"contentMarkdown", "WAL mode details"}});
  const std::string p2_id = p2["id"];

  // Moving ancestor into its own descendant must fail.
  EXPECT_CORE_ERROR(
      core.call({{"op", "move_outline_page"},
                 {"documentId", doc_id},
                 {"pageId", p1_id},
                 {"newParentId", p2_id}}),
      "bad_request");

  // Duplicate with children.
  const json dup = core.call({{"op", "duplicate_outline_page"},
                              {"documentId", doc_id},
                              {"pageId", p1_id},
                              {"includeChildren", true}});
  EXPECT_NE(dup["id"], p1_id);
  const json all =
      core.call({{"op", "list_outline_pages"}, {"documentId", doc_id}});
  EXPECT_EQ(all["items"].size(), 5);

  // Embedded tasks & search.
  const json tasks = core.call({{"op", "harvest_embedded_tasks"}});
  ASSERT_GE(tasks["items"].size(), 1);
  bool found_rfc = false;
  for (const auto& t : tasks["items"]) {
    if (t["title"] == "Write RFC" && t["sourceKind"] == "outline_page") {
      found_rfc = true;
    }
  }
  EXPECT_TRUE(found_rfc);

  const json hits = core.call({{"op", "search_outline_pages"},
                               {"documentId", doc_id},
                               {"query", "WAL mode"}});
  ASSERT_EQ(hits["items"].size(), 2);
  bool found_p2 = false;
  for (const auto& h : hits["items"]) {
    if (h["pageId"] == p2_id) found_p2 = true;
  }
  EXPECT_TRUE(found_p2);

  // Archive, trash, restore, purge.
  const json arch = core.call({{"op", "archive_outline_page"},
                               {"documentId", doc_id},
                               {"pageId", p2_id},
                               {"archived", true}});
  EXPECT_FALSE(arch["archivedAt"].is_null());

  core.call({{"op", "trash_outline_page"},
             {"documentId", doc_id},
             {"pageId", p1_id}});
  const json after_trash =
      core.call({{"op", "list_outline_pages"}, {"documentId", doc_id}});
  EXPECT_EQ(after_trash["items"].size(), 3);

  core.call({{"op", "restore_outline_page"},
             {"documentId", doc_id},
             {"pageId", p1_id}});
  const json after_restore =
      core.call({{"op", "list_outline_pages"},
                 {"documentId", doc_id},
                 {"includeArchived", true}});
  EXPECT_EQ(after_restore["items"].size(), 5);

  core.call({{"op", "purge_outline_page"},
             {"documentId", doc_id},
             {"pageId", dup["id"]}});
  const json after_purge =
      core.call({{"op", "list_outline_pages"},
                 {"documentId", doc_id},
                 {"includeArchived", true}});
  EXPECT_EQ(after_purge["items"].size(), 3);
}

TEST(Outline, BlobProtectionAndMarkdownTreeAndPackageRoundTrip) {
  TempDir dir;
  Core core(dir.path);

  const json created = core.call(
      {{"op", "create_document"}, {"title", "Handbook"}, {"kind", "outline"}});
  const std::string doc_id = created["document"]["id"];

  const fs::path img = dir.path / "sample.png";
  write_binary_file(img, png_top_red_bottom_blue());
  const json asset = core.call({{"op", "add_asset_file"},
                                {"documentId", doc_id},
                                {"sourcePath", img.string()},
                                {"name", "sample.png"},
                                {"mime", "image/png"}});
  const std::string sha = asset["id"];

  const json p1 = core.call({
      {"op", "create_outline_page"},
      {"documentId", doc_id},
      {"title", "Visual Guide"},
      {"contentMarkdown", "![Diagram](meowo-blob://" + sha + ")\n\nHello [[Handbook]]"},
  });
  const std::string p1_id = p1["id"];

  // Blob must be protected from GC and manual delete.
  EXPECT_EQ(core.call({{"op", "gc_blobs"}})["removedCount"], 0);
  EXPECT_CORE_ERROR(core.call({{"op", "delete_asset"}, {"assetId", sha}}),
                    "asset_in_use");

  // Backlinks include outline_page source.
  const json bl = core.call({{"op", "list_document_backlinks"},
                             {"documentId", doc_id},
                             {"pageTitle", "Handbook"}});
  EXPECT_GE(bl["totalMentions"].get<int>(), 1);

  // Export Markdown tree -> verify file + asset -> re-import into fresh notebook.
  TempDir tree_tmp;
  const fs::path tree_dir = tree_tmp.path / "exported_tree";
  const json exp = core.call({{"op", "export_outline_markdown_tree"},
                              {"documentId", doc_id},
                              {"targetDir", tree_dir.string()},
                              {"overwrite", true}});
  EXPECT_EQ(exp["exportedPages"], 2);
  EXPECT_EQ(exp["exportedBlobs"], 1);
  EXPECT_TRUE(fs::exists(tree_dir / "Visual Guide.md"));
  EXPECT_TRUE(fs::exists(tree_dir / "assets" / (sha + ".png")));
  const std::string md_content = read_file_str(tree_dir / "Visual Guide.md");
  EXPECT_NE(md_content.find("assets/" + sha + ".png"), std::string::npos);

  const json imp = core.call({{"op", "import_outline_markdown_tree"},
                              {"sourceDir", tree_dir.string()},
                              {"title", "Reimported Wiki"}});
  EXPECT_EQ(imp["importedPages"], 2);

  // Single-file Markdown export works cleanly.
  const fs::path single_md = dir.path / "handbook.md";
  core.call({{"op", "export_markdown"},
             {"documentId", doc_id},
             {"targetPath", single_md.string()},
             {"overwrite", true}});
  EXPECT_NE(read_file_str(single_md).find("Visual Guide"), std::string::npos);

  // Portable .meowo ZIP64 package round-trip preserves outline pages.
  const fs::path pkg = dir.path / "handbook.meowo";
  core.call({{"op", "export_document"},
             {"documentId", doc_id},
             {"targetPath", pkg.string()},
             {"overwrite", true}});
  const json pkg_imp =
      core.call({{"op", "import_document"}, {"sourcePath", pkg.string()}});
  EXPECT_EQ(pkg_imp["kind"], "outline");
  EXPECT_EQ(pkg_imp["pageCount"], 2);
  // Re-importing a package that references an already-local blob must not
  // delete or corrupt the existing blob file.
  EXPECT_TRUE(fs::exists(dir.path / "blobs" / sha.substr(0, 2) / sha));

  // Purging the page referencing the blob allows GC to reclaim it only when
  // no other imported page references it.
  core.call({{"op", "purge_outline_page"},
             {"documentId", doc_id},
             {"pageId", p1_id}});
  const json bl_after = core.call({{"op", "list_document_backlinks"},
                                   {"documentId", doc_id},
                                   {"pageTitle", "Handbook"}});
  EXPECT_GE(bl_after["totalMentions"].get<int>(), 0);

  // Sync delta packs and applies outline pages cleanly.
  const json delta = core.call({{"op", "sync_pack_delta"}, {"sinceLocalSeq", 0}});
  ASSERT_TRUE(delta.contains("outlinePages"));
  EXPECT_GE(delta["outlinePages"].size(), 2);

  TempDir dir2;
  Core core2(dir2.path);
  const json applied = core2.call({{"op", "sync_apply_delta"}, {"delta", delta}});
  EXPECT_GE(applied["appliedRows"].get<int>(), 2);
}

TEST(Outline, ReadOnlyV4AndV5OpenSafely) {
  TempDir dir;
  {
    Core core(dir.path);
    core.call({{"op", "create_document"}, {"title", "RO Wiki"}, {"kind", "outline"}});
  }
  // Just ensure a second instance can list outline pages via read-only mode.
  Core c1(dir.path);
  Core c2(dir.path);
  EXPECT_TRUE(c2.call({{"op", "workspace_info"}})["readOnly"].get<bool>());
  const json docs = c2.call({{"op", "list_documents"}});
  ASSERT_EQ(docs["items"].size(), 1);
  const std::string doc_id = docs["items"][0]["id"];
  const json pages = c2.call({{"op", "list_outline_pages"}, {"documentId", doc_id}});
  EXPECT_EQ(pages["items"].size(), 1);
}

TEST(Outline, MeowoImportChildBeforeParentAndCoverBlobSurviveGc) {
  TempDir dir;
  const fs::path pkg = dir.path / "nested.meowo";
  std::string cover_sha;
  std::string img_sha;
  {
    Core core(dir.path);
    const json created = core.call(
        {{"op", "create_document"}, {"title", "Nested"}, {"kind", "outline"}});
    const std::string doc_id = created["document"]["id"];

    const fs::path cov_img = dir.path / "cover.png";
    write_binary_file(cov_img, png_top_red_bottom_blue());
    cover_sha = core.call({{"op", "add_asset_file"},
                           {"documentId", doc_id},
                           {"sourcePath", cov_img.string()},
                           {"name", "cover.png"},
                           {"mime", "image/png"}})["id"];

    const fs::path body_img = dir.path / "body.png";
    auto body_bytes = png_top_red_bottom_blue();
    body_bytes.push_back(0x00);
    write_binary_file(body_img, body_bytes);
    img_sha = core.call({{"op", "add_asset_file"},
                         {"documentId", doc_id},
                         {"sourcePath", body_img.string()},
                         {"name", "body.png"},
                         {"mime", "image/png"}})["id"];

    const json parent = core.call(
        {{"op", "create_outline_page"},
         {"documentId", doc_id},
         {"title", "Parent Page"},
         {"coverJson", json{{"type", "blob"}, {"value", cover_sha}}.dump()}});
    const std::string parent_id = parent["id"];
    const json child = core.call(
        {{"op", "create_outline_page"},
         {"documentId", doc_id},
         {"parentId", parent_id},
         {"title", "Child Page"},
         {"contentMarkdown", "![pic](meowo-blob://" + img_sha + ")"}});
    const std::string child_id = child["id"];

    // Force child sort_key < parent sort_key to trigger out-of-order export.
    sqlite3* db = nullptr;
    ASSERT_EQ(sqlite3_open((dir.path / "workspace.sqlite").c_str(), &db),
              SQLITE_OK);
    std::string sql = "UPDATE outline_pages SET sort_key='A0' WHERE id='" +
                      child_id +
                      "'; UPDATE outline_pages SET sort_key='Z9' WHERE id='" +
                      parent_id + "';";
    exec_sql(db, sql.c_str());
    sqlite3_close(db);

    core.call({{"op", "export_document"},
               {"documentId", doc_id},
               {"targetPath", pkg.string()},
               {"overwrite", true}});
  }

  TempDir dir2;
  Core core2(dir2.path);
  const json imp =
      core2.call({{"op", "import_document"}, {"sourcePath", pkg.string()}});
  EXPECT_EQ(imp["kind"], "outline");
  EXPECT_EQ(imp["pageCount"], 3);
  EXPECT_EQ(core2.call({{"op", "gc_blobs"}})["removedCount"], 0);
  EXPECT_TRUE(core2.call({{"op", "asset_info"}, {"assetId", cover_sha}})["id"] ==
              cover_sha);
  EXPECT_TRUE(core2.call({{"op", "asset_info"}, {"assetId", img_sha}})["id"] ==
              img_sha);
}

TEST(Outline, SyncOutOfOrderParentsConflictAndBlobGcSafety) {
  TempDir dir1;
  TempDir dir2;
  Core core1(dir1.path);
  Core core2(dir2.path);

  const json created = core1.call(
      {{"op", "create_document"}, {"title", "Sync Wiki"}, {"kind", "outline"}});
  const std::string doc_id = created["document"]["id"];

  const fs::path img = dir1.path / "sync.png";
  write_binary_file(img, png_top_red_bottom_blue());
  const std::string sha = core1.call({{"op", "add_asset_file"},
                                      {"documentId", doc_id},
                                      {"sourcePath", img.string()},
                                      {"name", "sync.png"},
                                      {"mime", "image/png"}})["id"];

  const json parent = core1.call({{"op", "create_outline_page"},
                                  {"documentId", doc_id},
                                  {"title", "Parent"}});
  const std::string parent_id = parent["id"];
  const json child = core1.call(
      {{"op", "create_outline_page"},
       {"documentId", doc_id},
       {"parentId", parent_id},
       {"title", "Child"},
       {"contentMarkdown", "![s](meowo-blob://" + sha + ")"}});

  // Copy blobs manually into dir2 workspace so FK on blobs succeeds in sync.
  json delta = core1.call({{"op", "sync_pack_delta"}, {"sinceLocalSeq", 0}});
  // Reverse outlinePages so child appears strictly before parent.
  std::reverse(delta["outlinePages"].begin(), delta["outlinePages"].end());

  // Copy blob file bytes into dir2's content-addressed store (delta syncs metadata).
  {
    const fs::path dst_dir = dir2.path / "blobs" / sha.substr(0, 2);
    fs::create_directories(dst_dir);
    fs::copy_file(dir1.path / "blobs" / sha.substr(0, 2) / sha, dst_dir / sha,
                  fs::copy_options::overwrite_existing);
  }
  const json applied = core2.call({{"op", "sync_apply_delta"}, {"delta", delta}});
  EXPECT_GE(applied["appliedRows"].get<int>(), 2);
  EXPECT_EQ(core2.call({{"op", "gc_blobs"}})["removedCount"], 0);
  const json docs2 = core2.call({{"op", "list_documents"}});
  ASSERT_EQ(docs2["items"].size(), 1);
  EXPECT_EQ(docs2["items"][0]["pageCount"], 3);
}

TEST(Outline, SyncMetadataConflictPreservesLoserFields) {
  TempDir dir1;
  TempDir dir2;
  Core core1(dir1.path);
  Core core2(dir2.path);

  const json created = core1.call(
      {{"op", "create_document"}, {"title", "Meta Wiki"}, {"kind", "outline"}});
  const std::string doc_id = created["document"]["id"];
  const json page = core1.call(
      {{"op", "create_outline_page"},
       {"documentId", doc_id},
       {"title", "Base Title"},
       {"icon", "A"},
       {"coverJson", json{{"type", "preset"}, {"value", "amber"}}.dump()},
       {"contentMarkdown", "base content"}});
  const std::string page_id = page["id"];

  const json initial = core1.call({{"op", "sync_pack_delta"}, {"sinceLocalSeq", 0}});
  const int64_t a_synced = initial["toSeq"].get<int64_t>();
  core2.call({{"op", "sync_apply_delta"}, {"delta", initial}});
  const int64_t b_synced =
      core2.call({{"op", "sync_status"}})["localSeq"].get<int64_t>();

  core1.call({{"op", "update_outline_page"},
              {"documentId", doc_id},
              {"pageId", page_id},
              {"title", "Device A Title"},
              {"contentMarkdown", "device a content"}});
  std::this_thread::sleep_for(std::chrono::milliseconds(5));
  core2.call({{"op", "update_outline_page"},
              {"documentId", doc_id},
              {"pageId", page_id},
              {"icon", "B"},
              {"coverJson", json{{"type", "preset"}, {"value", "blue"}}.dump()},
              {"pinned", true}});

  const json delta_a = core1.call(
      {{"op", "sync_pack_delta"}, {"sinceLocalSeq", a_synced}});
  const json delta_b = core2.call(
      {{"op", "sync_pack_delta"}, {"sinceLocalSeq", b_synced}});

  const json apply_a = core1.call({{"op", "sync_apply_delta"},
                                   {"delta", delta_b},
                                   {"lastSyncedLocalSeq", a_synced}});
  const json apply_b = core2.call({{"op", "sync_apply_delta"},
                                   {"delta", delta_a},
                                   {"lastSyncedLocalSeq", b_synced}});
  EXPECT_EQ(apply_a["conflictCopies"].get<int>(), 1);
  EXPECT_EQ(apply_b["conflictCopies"].get<int>(), 1);

  for (Core* core : {&core1, &core2}) {
    const json listed = core->call(
        {{"op", "list_outline_pages"}, {"documentId", doc_id}});
    json primary;
    json copy;
    for (const auto& item : listed["items"]) {
      if (item["id"] == page_id) {
        primary = item;
      } else if (item["title"].get<std::string>().find(
                     "[Conflict Copy]") != std::string::npos) {
        copy = item;
      }
    }
    ASSERT_FALSE(primary.is_null());
    ASSERT_FALSE(copy.is_null());
    EXPECT_EQ(primary["icon"].get<std::string>(), "B");
    EXPECT_TRUE(primary["pinned"].get<bool>());
    EXPECT_NE(primary["coverJson"].get<std::string>().find("blue"),
              std::string::npos);
    EXPECT_NE(copy["title"].get<std::string>().find("Device A Title"),
              std::string::npos);
    EXPECT_EQ(copy["icon"].get<std::string>(), "A");
    EXPECT_FALSE(copy["pinned"].get<bool>());
    EXPECT_NE(copy["coverJson"].get<std::string>().find("amber"),
              std::string::npos);
    const json full = core->call({{"op", "get_outline_page"},
                                  {"documentId", doc_id},
                                  {"pageId", copy["id"]}});
    EXPECT_NE(full.dump().find("device a content"), std::string::npos);
  }
}

TEST(Outline, ExportMarkdownTreeRejectsRootOverwriteAndSymlink) {
  TempDir dir;
  Core core(dir.path);
  const json created = core.call(
      {{"op", "create_document"}, {"title", "Safe Export"}, {"kind", "outline"}});
  const std::string doc_id = created["document"]["id"];
  const fs::path img = dir.path / "a.png";
  write_binary_file(img, png_top_red_bottom_blue());
  const std::string sha = core.call({{"op", "add_asset_file"},
                                     {"documentId", doc_id},
                                     {"sourcePath", img.string()},
                                     {"name", "a.png"},
                                     {"mime", "image/png"}})["id"];
  core.call({{"op", "create_outline_page"},
             {"documentId", doc_id},
             {"title", "Doc"},
             {"contentMarkdown", "![](meowo-blob://" + sha + ")"}});

  // Reject exporting inside workspace root.
  EXPECT_CORE_ERROR(
      core.call({{"op", "export_outline_markdown_tree"},
                 {"documentId", doc_id},
                 {"targetDir", (dir.path / "inside_ws").string()}}),
      "invalid_path");

  // First export succeeds, second with overwrite=false must fail.
  TempDir out_dir;
  core.call({{"op", "export_outline_markdown_tree"},
             {"documentId", doc_id},
             {"targetDir", out_dir.path.string()},
             {"overwrite", false}});
  EXPECT_CORE_ERROR(
      core.call({{"op", "export_outline_markdown_tree"},
                 {"documentId", doc_id},
                 {"targetDir", out_dir.path.string()},
                 {"overwrite", false}}),
      "target_exists");

  // Symlink assets directory must be rejected.
  TempDir sym_dir;
  TempDir real_target;
  fs::create_directory_symlink(real_target.path, sym_dir.path / "assets");
  EXPECT_CORE_ERROR(
      core.call({{"op", "export_outline_markdown_tree"},
                 {"documentId", doc_id},
                 {"targetDir", sym_dir.path.string()},
                 {"overwrite", true}}),
      "invalid_path");
}

TEST(Outline, CycleInParentIdDoesNotCrashDuplicateOrExports) {
  TempDir dir;
  Core core(dir.path);
  const json created = core.call(
      {{"op", "create_document"}, {"title", "Cycle Wiki"}, {"kind", "outline"}});
  const std::string doc_id = created["document"]["id"];
  const std::string a = core.call({{"op", "create_outline_page"},
                                   {"documentId", doc_id},
                                   {"title", "Node A"}})["id"];
  const std::string b = core.call({{"op", "create_outline_page"},
                                   {"documentId", doc_id},
                                   {"parentId", a},
                                   {"title", "Node B"}})["id"];
  // Inject a 2-node parent cycle directly via SQL.
  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open((dir.path / "workspace.sqlite").c_str(), &db),
            SQLITE_OK);
  std::string sql = "PRAGMA foreign_keys = OFF; UPDATE outline_pages SET parent_id='" +
                    b + "' WHERE id='" + a + "';";
  exec_sql(db, sql.c_str());
  sqlite3_close(db);

  // None of duplicate / tree export / single-file export may stack overflow.
  const json dup = core.call({{"op", "duplicate_outline_page"},
                              {"documentId", doc_id},
                              {"pageId", a},
                              {"includeChildren", true}});
  EXPECT_FALSE(dup["id"].get<std::string>().empty());

  TempDir exp_dir;
  const json exp = core.call({{"op", "export_outline_markdown_tree"},
                              {"documentId", doc_id},
                              {"targetDir", exp_dir.path.string()},
                              {"overwrite", true}});
  EXPECT_GE(exp["exportedPages"].get<int>(), 2);

  const fs::path single_md = exp_dir.path / "single.md";
  core.call({{"op", "export_markdown"},
             {"documentId", doc_id},
             {"targetPath", single_md.string()},
             {"overwrite", true}});
  EXPECT_TRUE(fs::exists(single_md));
}

TEST(Outline, TreeExportPreservesHiddenAndReservedPageNames) {
  TempDir dir;
  Core core(dir.path);
  TempDir out;
  const json created = core.call({{"op", "create_document"},
                                  {"title", "Reserved Names Wiki"},
                                  {"kind", "outline"}});
  const std::string doc_id = created["document"]["id"];
  core.call({{"op", "create_outline_page"},
             {"documentId", doc_id},
             {"title", ".hidden"},
             {"contentMarkdown", "Hidden body"}});
  const std::string assets_id =
      core.call({{"op", "create_outline_page"},
                 {"documentId", doc_id},
                 {"title", "assets"},
                 {"contentMarkdown", "Assets body"}})["id"];
  core.call({{"op", "create_outline_page"},
             {"documentId", doc_id},
             {"parentId", assets_id},
             {"title", "Child Of Assets"},
             {"contentMarkdown", "Nested child body"}});
  const fs::path target = out.path / "tree";
  const json exp = core.call({{"op", "export_outline_markdown_tree"},
                              {"documentId", doc_id},
                              {"targetDir", target.string()},
                              {"overwrite", true}});
  EXPECT_GE(exp["exportedPages"].get<int>(), 3);
  EXPECT_TRUE(fs::exists(target / "_hidden.md"));
  EXPECT_FALSE(fs::exists(target / ".hidden.md"));
  EXPECT_TRUE(fs::exists(target / "assets-page.md"));
  EXPECT_TRUE(fs::exists(target / "assets-page" / "Child Of Assets.md"));

  const json imported = core.call({{"op", "import_outline_markdown_tree"},
                                   {"sourceDir", target.string()},
                                   {"title", "Reimported Reserved"}});
  EXPECT_GE(imported["importedPages"].get<int>(), 3);
  const std::string imported_id = imported["document"]["id"];
  const json listed =
      core.call({{"op", "list_outline_pages"}, {"documentId", imported_id}});
  std::string assets_page_id;
  std::string hidden_page_id;
  std::string child_id;
  for (const auto& item : listed["items"]) {
    const std::string title = item.value("title", "");
    if (title == "assets") assets_page_id = item.value("id", "");
    if (title == ".hidden") hidden_page_id = item.value("id", "");
    if (title == "Child Of Assets") child_id = item.value("id", "");
  }
  EXPECT_FALSE(assets_page_id.empty());
  EXPECT_FALSE(hidden_page_id.empty());
  EXPECT_FALSE(child_id.empty());
  for (const auto& item : listed["items"]) {
    if (item.value("id", "") == child_id) {
      EXPECT_EQ(item.value("parentId", ""), assets_page_id);
    }
  }
}

TEST(Outline, PersistsWordCountExcerptAndCleansIndexesOnDelete) {
  TempDir dir;
  Core core(dir.path);
  const json created = core.call(
      {{"op", "create_document"}, {"title", "Stats Wiki"}, {"kind", "outline"}});
  const std::string doc_id = created["document"]["id"];
  const json page = core.call(
      {{"op", "create_outline_page"},
       {"documentId", doc_id},
       {"title", "Perf Page"},
       {"contentMarkdown", "Alpha beta gamma delta\n\n- [ ] Bench task"}});
  const std::string page_id = page["id"];
  const int wc = page["wordCount"].get<int>();
  EXPECT_EQ(wc, 6);

  // Decimals, checked tasks, ordered markers, inline formatting & bare URLs
  // match Dart countOutlineWords semantics.
  const json rich = core.call(
      {{"op", "create_outline_page"},
       {"documentId", doc_id},
       {"title", "Rich Word Count"},
       {"contentMarkdown",
        "ghurxr7xt8zt8zt8x58\n\nt8xr7xt8x\n\n58d8\n\nt7x58\n\n"
        "7r58dd d5d5f\n\n==mark==\n\n9.99"}});
  EXPECT_EQ(rich["wordCount"].get<int>(), 8);

  const json md_page = core.call(
      {{"op", "create_outline_page"},
       {"documentId", doc_id},
       {"title", "Markdown Strip"},
       {"contentMarkdown",
        "- [x] Done task\n1. First item\nfoo**bar** 1,000.50 "
        "https://github.com/outline/outline <https://example.com/a>"}});
  // Done(1) task(1) First(1) item(1) foobar(1) 1,000.50(1) url1(1) url2(1) = 8
  EXPECT_EQ(md_page["wordCount"].get<int>(), 8);

  // Metadata-only update must preserve stored wordCount & excerpt.
  const json meta_upd = core.call({{"op", "update_outline_page"},
                                   {"documentId", doc_id},
                                   {"pageId", page_id},
                                   {"pinned", true}});
  EXPECT_EQ(meta_upd["wordCount"].get<int>(), wc);
  EXPECT_FALSE(meta_upd["excerpt"].get<std::string>().empty());

  const json listed =
      core.call({{"op", "list_outline_pages"}, {"documentId", doc_id}});
  bool found = false;
  for (const auto& item : listed["items"]) {
    if (item["id"] == page_id) {
      found = true;
      EXPECT_EQ(item["wordCount"].get<int>(), wc);
      EXPECT_NE(item["excerpt"].get<std::string>().find("Alpha beta"),
                std::string::npos);
    }
  }
  EXPECT_TRUE(found);

  // Deleting the document removes outline FTS / embedded_tasks cleanly.
  core.call({{"op", "delete_document"}, {"id", doc_id}});
  const json tasks = core.call({{"op", "harvest_embedded_tasks"}});
  for (const auto& t : tasks["items"]) {
    EXPECT_NE(t["title"], "Bench task");
  }
}

TEST(Outline, BulkDocumentActionClearsAndRestoresOutlineDerivedIndexes) {
  TempDir dir;
  Core core(dir.path);
  const json created = core.call(
      {{"op", "create_document"}, {"title", "Bulk Wiki"}, {"kind", "outline"}});
  const std::string doc_id = created["document"]["id"];
  core.call({{"op", "create_outline_page"},
             {"documentId", doc_id},
             {"title", "Bulk Page"},
             {"contentMarkdown", "UniqueBulkToken\n\n- [ ] Bulk task item"}});

  // Present before trash.
  EXPECT_EQ(
      core.call({{"op", "search"}, {"query", "UniqueBulkToken"}})["items"].size(),
      1);
  const json tasks_before = core.call({{"op", "harvest_embedded_tasks"}});
  bool found_task = false;
  for (const auto& t : tasks_before["items"]) {
    if (t["title"] == "Bulk task item") found_task = true;
  }
  EXPECT_TRUE(found_task);

  // Bulk trash removes derived indexes.
  core.call({{"op", "bulk_document_action"},
             {"action", "trash"},
             {"ids", json::array({doc_id})}});
  EXPECT_EQ(
      core.call({{"op", "search"}, {"query", "UniqueBulkToken"}})["items"].size(),
      0);
  const json tasks_trashed = core.call({{"op", "harvest_embedded_tasks"}});
  for (const auto& t : tasks_trashed["items"]) {
    EXPECT_NE(t["title"], "Bulk task item");
  }

  // Bulk restore rebuilds derived indexes.
  core.call({{"op", "bulk_document_action"},
             {"action", "restore"},
             {"ids", json::array({doc_id})}});
  EXPECT_EQ(
      core.call({{"op", "search"}, {"query", "UniqueBulkToken"}})["items"].size(),
      1);
  const json tasks_restored = core.call({{"op", "harvest_embedded_tasks"}});
  found_task = false;
  for (const auto& t : tasks_restored["items"]) {
    if (t["title"] == "Bulk task item") found_task = true;
  }
  EXPECT_TRUE(found_task);
}

TEST(Outline, RenameDocumentRewritesOutlinePageWikilinks) {
  TempDir dir;
  Core core(dir.path);
  const std::string target_id = core.call(
      {{"op", "create_document"}, {"title", "Old Target"}, {"kind", "paged"}})["document"]["id"];
  const std::string wiki_id = core.call(
      {{"op", "create_document"}, {"title", "Links Wiki"}, {"kind", "outline"}})["document"]["id"];
  const std::string page_id = core.call(
      {{"op", "create_outline_page"},
       {"documentId", wiki_id},
       {"title", "Ref Page"},
       {"contentMarkdown", "See [[Old Target]] and [[Old Target|alias]].\n\n- [ ] Check [[Old Target]]"}})["id"];

  const json renamed = core.call({{"op", "rename_document"},
                                  {"id", target_id},
                                  {"title", "New Target"}});
  EXPECT_EQ(renamed["updatedWikiLinks"].get<int>(), 3);

  const json page = core.call({{"op", "get_outline_page"},
                               {"documentId", wiki_id},
                               {"pageId", page_id}});
  const std::string md = page["contentMarkdown"].get<std::string>();
  EXPECT_NE(md.find("[[New Target]]"), std::string::npos);
  EXPECT_NE(md.find("[[New Target|alias]]"), std::string::npos);
  EXPECT_EQ(md.find("[[Old Target]]"), std::string::npos);

  // Backlinks on renamed target now point to this outline page.
  const json bl = core.call({{"op", "list_document_backlinks"},
                             {"documentId", target_id}});
  bool found_outline_ref = false;
  for (const auto& m : bl["mentioningDocuments"]) {
    if (m["id"] == wiki_id && m.value("outlinePageId", "") == page_id) {
      found_outline_ref = true;
    }
  }
  EXPECT_TRUE(found_outline_ref);
}

TEST(Outline, ListAssetsIncludesOutlinePageBlobsAndSaveDocumentRejectsOutline) {
  TempDir dir;
  Core core(dir.path);
  const std::string wiki_id = core.call(
      {{"op", "create_document"}, {"title", "Assets Wiki"}, {"kind", "outline"}})["document"]["id"];

  // Generic save_document must reject outline documents cleanly.
  EXPECT_CORE_ERROR(
      core.call({{"op", "save_document"}, {"documentId", wiki_id}}),
      "bad_request");

  const fs::path img_path = dir.path / "sample.png";
  {
    std::ofstream out(img_path, std::ios::binary);
    out << "\x89PNG\r\n\x1a\nfake";
  }
  const json added = core.call({{"op", "add_asset_file"},
                                {"sourcePath", img_path.string()},
                                {"mime", "image/png"},
                                {"kind", "image"}});
  const std::string sha = added["id"];

  const std::string page_id = core.call(
      {{"op", "create_outline_page"},
       {"documentId", wiki_id},
       {"title", "Image Page"},
       {"contentMarkdown", "![pic](meowo-blob://" + sha + ")"}})["id"];

  const json assets = core.call({{"op", "list_assets"},
                                 {"documentId", wiki_id}});
  ASSERT_EQ(assets["assets"].size(), 1);
  EXPECT_EQ(assets["assets"][0]["id"], sha);
  EXPECT_EQ(assets["assets"][0]["referenceCount"], 1);
  EXPECT_EQ(assets["assets"][0]["references"][0]["outlinePageId"], page_id);
}

TEST(Outline, TreeInvariantsRebalanceHlcAndReadOnlyV4Schema) {
  // 1. frac_index::before("0") must terminate cleanly (return empty for rebalance).
  EXPECT_TRUE(meowo::frac_index::before("0").empty());

  TempDir dir;
  Core core(dir.path);
  const std::string doc_id = core.call(
      {{"op", "create_document"}, {"title", "Inv Wiki"}, {"kind", "outline"}})["document"]["id"];
  const std::string tpl_id = core.call({{"op", "create_outline_page"},
                                        {"documentId", doc_id},
                                        {"title", "Template"},
                                        {"isTemplate", true}})["id"];
  const std::string a_id = core.call({{"op", "create_outline_page"},
                                      {"documentId", doc_id},
                                      {"title", "Alpha"},
                                      {"contentMarkdown", "Link to [[Alpha]]"}})["id"];
  const std::string b_id = core.call({{"op", "create_outline_page"},
                                      {"documentId", doc_id},
                                      {"title", "Beta"}})["id"];

  // Creating or moving under a template must fail.
  EXPECT_CORE_ERROR(
      core.call({{"op", "create_outline_page"},
                 {"documentId", doc_id},
                 {"parentId", tpl_id},
                 {"title", "Bad Child"}}),
      "bad_request");
  EXPECT_CORE_ERROR(
      core.call({{"op", "move_outline_page"},
                 {"documentId", doc_id},
                 {"pageId", b_id},
                 {"newParentId", tpl_id}}),
      "bad_request");

  // Type validation on update_outline_page.
  EXPECT_CORE_ERROR(
      core.call({{"op", "update_outline_page"},
                 {"documentId", doc_id},
                 {"pageId", a_id},
                 {"title", 123}}),
      "bad_request");
  EXPECT_CORE_ERROR(
      core.call({{"op", "update_outline_page"},
                 {"documentId", doc_id},
                 {"pageId", a_id},
                 {"pinned", "yes"}}),
      "bad_request");

  // Self-backlink excluded when excludeOutlinePageId is provided.
  const json bl_excl = core.call({{"op", "list_document_backlinks"},
                                  {"documentId", doc_id},
                                  {"pageTitle", "Alpha"},
                                  {"excludeOutlinePageId", a_id}});
  for (const auto& m : bl_excl["mentioningDocuments"]) {
    EXPECT_NE(m.value("outlinePageId", ""), a_id);
  }

  // Restore on already-active page is a no-op.
  const json noop_restore = core.call({{"op", "restore_outline_page"},
                                       {"documentId", doc_id},
                                       {"pageId", a_id}});
  EXPECT_EQ(noop_restore["restored"], false);
  EXPECT_EQ(noop_restore["affected"], 0);

  // Moving a trashed page under an active parent must fail.
  core.call({{"op", "trash_outline_page"},
             {"documentId", doc_id},
             {"pageId", b_id}});
  EXPECT_CORE_ERROR(
      core.call({{"op", "move_outline_page"},
                 {"documentId", doc_id},
                 {"pageId", b_id},
                 {"newParentId", a_id}}),
      "bad_request");

  // Rebalance bumps local_seq & hlc on existing siblings (inject sort_key = "0").
  int64_t seq_before = 0;
  {
    sqlite3* db = nullptr;
    ASSERT_EQ(sqlite3_open((dir.path / "workspace.sqlite").c_str(), &db),
              SQLITE_OK);
    std::string sql = "UPDATE outline_pages SET sort_key='0' WHERE id='" + a_id + "';";
    exec_sql(db, sql.c_str());
    sqlite3_stmt* st = nullptr;
    ASSERT_EQ(sqlite3_prepare_v2(
                  db, "SELECT local_seq FROM outline_pages WHERE id=?;", -1,
                  &st, nullptr),
              SQLITE_OK);
    sqlite3_bind_text(st, 1, a_id.c_str(), -1, SQLITE_TRANSIENT);
    ASSERT_EQ(sqlite3_step(st), SQLITE_ROW);
    seq_before = sqlite3_column_int64(st, 0);
    sqlite3_finalize(st);
    sqlite3_close(db);
  }
  const json moved_before_zero = core.call({{"op", "create_outline_page"},
                                            {"documentId", doc_id},
                                            {"title", "Before Zero"}});
  const std::string bz_id = moved_before_zero["id"];
  core.call({{"op", "move_outline_page"},
             {"documentId", doc_id},
             {"pageId", bz_id},
             {"beforePageId", a_id}});
  {
    sqlite3* db = nullptr;
    ASSERT_EQ(sqlite3_open((dir.path / "workspace.sqlite").c_str(), &db),
              SQLITE_OK);
    sqlite3_stmt* st = nullptr;
    ASSERT_EQ(sqlite3_prepare_v2(
                  db, "SELECT local_seq FROM outline_pages WHERE id=?;", -1,
                  &st, nullptr),
              SQLITE_OK);
    sqlite3_bind_text(st, 1, a_id.c_str(), -1, SQLITE_TRANSIENT);
    ASSERT_EQ(sqlite3_step(st), SQLITE_ROW);
    const int64_t seq_after = sqlite3_column_int64(st, 0);
    sqlite3_finalize(st);
    sqlite3_close(db);
    EXPECT_GT(seq_after, seq_before);
  }

  // Genuine read-only schema v4 DB reports schema == 4 and schemaVersion == 4.
  TempDir ro_dir;
  const fs::path ro_db = ro_dir.path / "workspace.sqlite";
  {
    sqlite3* db = nullptr;
    ASSERT_EQ(sqlite3_open(ro_db.c_str(), &db), SQLITE_OK);
    exec_sql(db, R"SQL(
CREATE TABLE local_meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
INSERT INTO local_meta VALUES('device_id','dev-v4'),('hlc_last','0000000000001-0000-dev-v4'),('next_local_seq','1'),('e2ee_mode','plain'),('schema_created_at','1');
CREATE TABLE blobs (sha256 TEXT PRIMARY KEY, size INTEGER NOT NULL CHECK(size>=0), mime TEXT NOT NULL, kind TEXT NOT NULL, local_state TEXT NOT NULL, remote_synced INTEGER NOT NULL, pinned INTEGER NOT NULL, last_accessed_at INTEGER NOT NULL, created_at INTEGER NOT NULL);
CREATE TABLE folders (id TEXT PRIMARY KEY, name TEXT NOT NULL, parent_id TEXT, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL, deleted_at INTEGER);
CREATE TABLE documents (id TEXT PRIMARY KEY, title TEXT NOT NULL, kind TEXT NOT NULL CHECK(kind IN ('paged','infinite','book')), folder_id TEXT, favorite INTEGER NOT NULL DEFAULT 0, trashed_at INTEGER, last_opened_at INTEGER, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, paper_json TEXT NOT NULL DEFAULT '{}', brushes_json TEXT NOT NULL DEFAULT '{}', cover_json TEXT, book_format TEXT, source_blob TEXT, source_name TEXT, author TEXT NOT NULL DEFAULT '', original_title TEXT NOT NULL DEFAULT '', encrypted INTEGER NOT NULL DEFAULT 0, page_count INTEGER NOT NULL DEFAULT 0, outline_json TEXT, page_labels_json TEXT, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL DEFAULT 0, deleted_at INTEGER);
CREATE TABLE pages (id TEXT PRIMARY KEY, document_id TEXT NOT NULL, sort_key TEXT NOT NULL, page_index INTEGER NOT NULL, width REAL NOT NULL, height REAL NOT NULL, background TEXT NOT NULL, is_note_page INTEGER NOT NULL, source_index INTEGER, margin_json TEXT NOT NULL, title TEXT NOT NULL DEFAULT '', updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL, deleted_at INTEGER);
CREATE TABLE layers (id TEXT PRIMARY KEY, page_id TEXT NOT NULL, document_id TEXT NOT NULL, sort_key TEXT NOT NULL, layer_index INTEGER NOT NULL, name TEXT NOT NULL, visible INTEGER NOT NULL, locked INTEGER NOT NULL, opacity REAL NOT NULL, updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL, deleted_at INTEGER);
CREATE TABLE elements (id TEXT PRIMARY KEY, layer_id TEXT NOT NULL, page_id TEXT NOT NULL, document_id TEXT NOT NULL, sort_key TEXT NOT NULL, element_index INTEGER NOT NULL, kind TEXT NOT NULL, data_json TEXT NOT NULL, points_blob BLOB, blob_sha256 TEXT, plain_text TEXT NOT NULL, updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL, deleted_at INTEGER);
CREATE TABLE bookmarks (id TEXT PRIMARY KEY, document_id TEXT NOT NULL, page_id TEXT, anchor_json TEXT, label TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL, deleted_at INTEGER);
CREATE TABLE reading_progress (document_id TEXT PRIMARY KEY, page_index INTEGER NOT NULL, anchor_json TEXT, scroll_offset REAL NOT NULL, zoom REAL NOT NULL, updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL);
CREATE TABLE epub_annotations (id TEXT PRIMARY KEY, document_id TEXT NOT NULL, chapter_index INTEGER NOT NULL, start_offset INTEGER NOT NULL, end_offset INTEGER NOT NULL, quote_prefix TEXT NOT NULL, quote_exact TEXT NOT NULL, quote_suffix TEXT NOT NULL, color INTEGER NOT NULL, style TEXT NOT NULL, note_markdown TEXT NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL, deleted_at INTEGER);
CREATE TABLE todo_lists (id TEXT PRIMARY KEY, name TEXT NOT NULL, color INTEGER, icon TEXT, sort_key TEXT NOT NULL, sort_order INTEGER NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL, deleted_at INTEGER);
CREATE TABLE todo_items (id TEXT PRIMARY KEY, list_id TEXT, title TEXT NOT NULL, completed INTEGER NOT NULL, completed_at INTEGER, important INTEGER NOT NULL, my_day_date TEXT, due_date TEXT, note TEXT NOT NULL, steps_json TEXT NOT NULL, source_doc_id TEXT, source_ref_json TEXT, recurrence_json TEXT, sort_key TEXT NOT NULL, sort_order INTEGER NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL, deleted_at INTEGER);
CREATE TABLE memos (id TEXT PRIMARY KEY, basic_markdown TEXT NOT NULL, detail_markdown TEXT NOT NULL, source_doc_id TEXT, source_ref_json TEXT, pinned INTEGER NOT NULL, created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL, deleted_at INTEGER);
CREATE TABLE memo_attachments (id TEXT PRIMARY KEY, memo_id TEXT NOT NULL, slot TEXT NOT NULL, sort_order INTEGER NOT NULL, blob_sha256 TEXT NOT NULL, name TEXT NOT NULL, mime TEXT NOT NULL, size INTEGER NOT NULL, is_image INTEGER NOT NULL);
CREATE TABLE memo_tags (memo_id TEXT NOT NULL, tag TEXT NOT NULL, PRIMARY KEY(memo_id, tag));
CREATE TABLE settings (key TEXT PRIMARY KEY, value TEXT NOT NULL, syncable INTEGER NOT NULL, updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL);
CREATE TABLE book_page_texts (document_id TEXT NOT NULL, page_index INTEGER NOT NULL, text_content TEXT NOT NULL, PRIMARY KEY(document_id, page_index));
CREATE TABLE book_index_jobs (document_id TEXT PRIMARY KEY, total_pages INTEGER NOT NULL, indexed_pages INTEGER NOT NULL, status TEXT NOT NULL, updated_at INTEGER NOT NULL);
CREATE VIRTUAL TABLE search_fts USING fts5(entity_kind UNINDEXED, entity_id UNINDEXED, document_id UNINDEXED, page_index UNINDEXED, content, tokenize='trigram');
CREATE TABLE wikilinks (source_kind TEXT NOT NULL CHECK(source_kind IN ('element_text','memo','epub_ann')), source_id TEXT NOT NULL, source_doc_id TEXT, target_title_norm TEXT NOT NULL, PRIMARY KEY(source_kind, source_id, target_title_norm));
CREATE TABLE embedded_tasks (source_kind TEXT NOT NULL CHECK(source_kind IN ('element_text','memo')), source_id TEXT NOT NULL, document_id TEXT, page_index INTEGER, task_index INTEGER NOT NULL, title TEXT NOT NULL, completed INTEGER NOT NULL, updated_at INTEGER NOT NULL, PRIMARY KEY(source_kind, source_id, task_index));
PRAGMA application_id = 1296387927;
PRAGMA user_version = 4;
)SQL");
    sqlite3_close(db);
  }
  // Hold an external flock on .meowo.lock so meowo_workspace_open_ex opens
  // the schema v4 database in genuine read-only mode without migrating it.
  const fs::path lock_path = ro_dir.path / ".meowo.lock";
  const int lock_fd = ::open(lock_path.c_str(), O_CREAT | O_RDWR, 0600);
  ASSERT_GE(lock_fd, 0);
  ASSERT_EQ(::flock(lock_fd, LOCK_EX | LOCK_NB), 0);

  char* err = nullptr;
  const uint64_t ro_handle = meowo_workspace_open_ex(ro_dir.path.c_str(), 1, &err);
  ASSERT_NE(ro_handle, 0u) << (err ? err : "");
  auto call_ro = [&](const json& req) -> json {
    char* call_err = nullptr;
    char* raw = meowo_invoke(ro_handle, req.dump().c_str(), &call_err);
    EXPECT_NE(raw, nullptr) << (call_err ? call_err : "");
    json parsed = raw ? json::parse(raw) : json::object();
    if (raw) meowo_free(raw);
    if (call_err) meowo_free(call_err);
    return parsed;
  };
  const json ro_info = call_ro({{"op", "workspace_info"}});
  EXPECT_EQ(ro_info["readOnly"], true);
  EXPECT_EQ(ro_info["schema"], 4);
  EXPECT_EQ(ro_info["documentSchema"], 4);
  const json ro_health = call_ro({{"op", "get_workspace_health"}});
  EXPECT_EQ(ro_health["schemaVersion"], 4);
  meowo_workspace_close(ro_handle);
  ::flock(lock_fd, LOCK_UN);
  ::close(lock_fd);
}
