#include "blob_store.h"
#include "common/error.h"
#include "common/sha256.h"
#include "common/sync_clock.h"
#include "common/zip_stream.h"
#include "helpers.h"
#include "meowo_core.h"
#include "sync_engine.h"
#include "workspace.h"
#include "workspace_schema.h"

#include <gtest/gtest.h>
#include <sqlite3.h>

#include <cstring>
#include <chrono>
#include <filesystem>
#include <fstream>
#include <string>
#include <thread>
#include <vector>

namespace fs = std::filesystem;
using json = nlohmann::json;
using namespace meowo_test;

namespace {

std::string read_all_bytes(const fs::path& p) {
  std::ifstream in(p, std::ios::binary);
  return std::string((std::istreambuf_iterator<char>(in)),
                     std::istreambuf_iterator<char>());
}

}  // namespace

TEST(StorageVNext, UnifiedSingleDbAndBlobDedupGcAndLru) {
  TempDir dir;
  Core core(dir.path);

  const json info = core.call({{"op", "workspace_info"}});
  EXPECT_EQ(info["schema"], 5);
  EXPECT_FALSE(info["readOnly"].get<bool>());
  EXPECT_TRUE(fs::exists(dir.path / "workspace.sqlite"));
  // Zero legacy documents/ directory created.
  EXPECT_FALSE(fs::exists(dir.path / "documents"));

  // Create a paged note and attach the same binary file twice -> O(1) dedup.
  const json created =
      core.call({{"op", "create_document"}, {"title", "Physics Notes"}, {"kind", "paged"}});
  const std::string doc_id = created["document"]["id"];
  const std::string page_id = created["pages"][0]["id"];
  const json page = core.call({{"op", "get_page"}, {"documentId", doc_id}, {"pageId", page_id}});
  const std::string layer_id = page["layers"][0]["id"];

  const fs::path sample = dir.path / "diagram.png";
  write_binary_file(sample, png_top_red_bottom_blue());

  const json a1 = core.call({{"op", "add_asset_file"},
                             {"documentId", doc_id},
                             {"sourcePath", sample.string()},
                             {"name", "diagram.png"},
                             {"mime", "image/png"}});
  const json a2 = core.call({{"op", "add_asset_file"},
                             {"documentId", doc_id},
                             {"sourcePath", sample.string()},
                             {"name", "diagram-copy.png"},
                             {"mime", "image/png"}});
  EXPECT_EQ(a1["id"], a2["id"]);
  EXPECT_TRUE(a2["deduplicated"].get<bool>());
  const std::string sha = a1["id"];
  EXPECT_TRUE(meowo::Sha256::is_valid_hex(sha));
  EXPECT_TRUE(fs::exists(dir.path / "blobs" / sha.substr(0, 2) / sha));

  // Reference blob from an image element on the page.
  core.call({{"op", "save_document"},
             {"documentId", doc_id},
             {"upsertElements",
              json::array({{{"id", "img-1"},
                            {"layerId", layer_id},
                            {"index", 0},
                            {"data",
                             {{"id", "img-1"},
                              {"type", "image"},
                              {"x", 10.0},
                              {"y", 20.0},
                              {"w", 100.0},
                              {"h", 100.0},
                              {"assetId", sha},
                              {"mime", "image/png"}}}}})}});

  // Deleting in-use blob is rejected.
  EXPECT_CORE_ERROR(core.call({{"op", "delete_asset"}, {"assetId", sha}}), "asset_in_use");

  // GC keeps referenced blob.
  const json gc1 = core.call({{"op", "gc_blobs"}});
  EXPECT_EQ(gc1["removedCount"], 0);

  // Extract blob and verify bit-exact match.
  const fs::path extracted = dir.path / "extracted.png";
  core.call({{"op", "extract_asset"},
             {"assetId", sha},
             {"targetPath", extracted.string()}});
  EXPECT_EQ(read_all_bytes(extracted), png_top_red_bottom_blue());

  // Purge document -> blob becomes unreferenced and is reclaimed automatically.
  core.call({{"op", "purge_document"}, {"id", doc_id}});
  EXPECT_FALSE(fs::exists(dir.path / "blobs" / sha.substr(0, 2) / sha));
}

TEST(StorageVNext, Fts5SearchWikilinksAndReadOnlyEmbeddedTasks) {
  TempDir dir;
  Core core(dir.path);

  const json doc_a =
      core.call({{"op", "create_document"}, {"title", "Quantum Mechanics"}, {"kind", "paged"}});
  const std::string id_a = doc_a["document"]["id"];
  const json doc_b =
      core.call({{"op", "create_document"}, {"title", "Study Plan"}, {"kind", "paged"}});
  const std::string id_b = doc_b["document"]["id"];
  const std::string page_b = doc_b["pages"][0]["id"];

  // Save text element with [[Quantum Mechanics]] wikilink and checkboxes.
  const json full_page_b =
      core.call({{"op", "get_page"}, {"documentId", id_b}, {"pageId", page_b}});
  const std::string layer_b = full_page_b["layers"][0]["id"];
  core.call({{"op", "save_document"},
             {"documentId", id_b},
             {"upsertElements",
              json::array({{{"id", "txt-study-plan"},
                            {"layerId", layer_b},
                            {"index", 0},
                            {"data",
                             {{"id", "txt-study-plan"},
                              {"type", "text"},
                              {"x", 40.0},
                              {"y", 40.0},
                              {"w", 400.0},
                              {"h", 180.0},
                              {"markdown",
                               "Review [[Quantum Mechanics]] chapter 3.\n"
                               "- [ ] Derive Schrodinger equation\n"
                               "- [x] Read Hilbert space appendix\n"
                               "中文量子力学笔记测试"}}}}})}});

  // FTS5 trigram search works for both English and CJK substrings!
  const json sr_en = core.call(
      {{"op", "search"}, {"query", "Schrodinger"}, {"includeSnippets", true}});
  ASSERT_EQ(sr_en["items"].size(), 1u);
  EXPECT_EQ(sr_en["items"][0]["id"], id_b);
  EXPECT_FALSE(sr_en["items"][0]["snippets"].empty());

  const json sr_zh = core.call({{"op", "search"}, {"query", "量子力学"}});
  ASSERT_EQ(sr_zh["items"].size(), 1u);
  EXPECT_EQ(sr_zh["items"][0]["id"], id_b);

  // Backlinks on doc_a find doc_b in O(log N) via wikilinks table!
  const json bl = core.call({{"op", "list_document_backlinks"}, {"documentId", id_a}});
  ASSERT_EQ(bl["mentioningDocuments"].size(), 1u);
  EXPECT_EQ(bl["mentioningDocuments"][0]["id"], id_b);

  // Read-only embedded task harvest returns incomplete tasks WITHOUT mutating last_opened!
  const json docs_before = core.call({{"op", "list_documents"}});
  int64_t last_opened_before = 0;
  for (const auto& d : docs_before["items"]) {
    if (d["id"] == id_b) last_opened_before = d["lastOpened"].get<int64_t>();
  }

  const json tasks = core.call({{"op", "harvest_embedded_tasks"}});
  ASSERT_EQ(tasks["items"].size(), 1u);
  EXPECT_EQ(tasks["items"][0]["title"], "Derive Schrodinger equation");
  EXPECT_EQ(tasks["items"][0]["documentId"], id_b);

  const json docs_after = core.call({{"op", "list_documents"}});
  for (const auto& d : docs_after["items"]) {
    if (d["id"] == id_b) {
      EXPECT_EQ(d["lastOpened"].get<int64_t>(), last_opened_before);
    }
  }
}

TEST(StorageVNext, MemoHasNoShadowDocumentAndPromotesCleanly) {
  TempDir dir;
  Core core(dir.path);

  const json created = core.call({{"op", "create_memo"},
                                  {"basicMarkdown", "Quick thought #physics"},
                                  {"detailMarkdown", "- [ ] Follow up on Feynman lectures"}});
  const std::string memo_id = created["memo"]["id"];

  // Zero documents created for the memo!
  const json docs = core.call({{"op", "list_documents"}});
  EXPECT_TRUE(docs["items"].empty());

  // Tags & embedded tasks indexed automatically.
  const json tags = core.call({{"op", "list_memo_tags"}});
  ASSERT_EQ(tags["tags"].size(), 1u);
  EXPECT_EQ(tags["tags"][0]["tag"], "physics");

  const json tasks = core.call({{"op", "harvest_embedded_tasks"}});
  ASSERT_EQ(tasks["items"].size(), 1u);
  EXPECT_EQ(tasks["items"][0]["sourceKind"], "memo");

  // Promote memo -> genuine paged note with isNotePage == false (can add pages!).
  const json promoted =
      core.call({{"op", "promote_memo_to_note"}, {"id", memo_id}, {"deleteMemo", true}});
  const std::string note_id = promoted["document"]["id"];
  const json opened = core.call({{"op", "open_document"}, {"id", note_id}});
  ASSERT_EQ(opened["pages"].size(), 1u);
  EXPECT_FALSE(opened["pages"][0]["isNotePage"].get<bool>());

  // Structural edit (add page 2) succeeds — the old isNotePage bug is dead!
  core.call({{"op", "save_document"},
             {"documentId", note_id},
             {"upsertPages",
              json::array({{{"id", "p2"},
                            {"index", 1},
                            {"width", 595.276},
                            {"height", 841.89},
                            {"background", "ruled"},
                            {"isNotePage", false}}})},
             {"upsertLayers",
              json::array({{{"id", "l2"},
                            {"pageId", "p2"},
                            {"index", 0},
                            {"name", "Layer 1"},
                            {"visible", true},
                            {"locked", false},
                            {"opacity", 1.0}}})}});
  const json reopened = core.call({{"op", "open_document"}, {"id", note_id}});
  EXPECT_EQ(reopened["pages"].size(), 2u);
}

TEST(StorageVNext, UnifiedZip64PackageAndVaultBackupRestore) {
  TempDir dir;
  TempDir ext;
  Core core(dir.path);

  const json created =
      core.call({{"op", "create_document"}, {"title", "Zip Test"}, {"kind", "paged"}});
  const std::string doc_id = created["document"]["id"];
  const std::string page_id = created["pages"][0]["id"];
  const json page = core.call({{"op", "get_page"}, {"documentId", doc_id}, {"pageId", page_id}});
  const std::string layer_id = page["layers"][0]["id"];

  core.call({{"op", "save_document"},
             {"documentId", doc_id},
             {"upsertElements",
              json::array({{{"id", "st-1"},
                            {"layerId", layer_id},
                            {"index", 0},
                            {"data",
                             {{"id", "st-1"},
                              {"type", "stroke"},
                              {"color", "#112233"},
                              {"width", 3.0},
                              {"opacity", 1.0},
                              {"highlighter", false},
                              {"points", {{10.0, 20.0, 0.5}, {30.0, 40.0, 0.9}}}}}}})}});

  // 1. Export & re-import single-doc ZIP64 `.meowo`.
  const fs::path pkg_path = ext.path / "note.meowo";
  const json exp = core.call({{"op", "export_document"},
                              {"documentId", doc_id},
                              {"targetPath", pkg_path.string()}});
  EXPECT_GT(exp["size"].get<int64_t>(), 0);

  const json imp =
      core.call({{"op", "import_document"}, {"sourcePath", pkg_path.string()}});
  const std::string imported_id = imp["id"];
  EXPECT_NE(imported_id, doc_id);
  const json imp_page =
      core.call({{"op", "get_page"}, {"documentId", imported_id}, {"pageIndex", 0}});
  ASSERT_EQ(imp_page["layers"][0]["elements"].size(), 1u);
  EXPECT_EQ(imp_page["layers"][0]["elements"][0]["points"].size(), 2u);

  // Tamper 1 byte of the ZIP -> import MUST reject!
  {
    std::string raw = read_all_bytes(pkg_path);
    ASSERT_GT(raw.size(), 64u);
    raw[40] ^= 0xFF;
    const fs::path bad_pkg = ext.path / "tampered.meowo";
    write_binary_file(bad_pkg, raw);
    EXPECT_CORE_ERROR(
        core.call({{"op", "import_document"}, {"sourcePath", bad_pkg.string()}}),
        "invalid_document_format");
  }

  // 2. Full ZIP64 `.meowo-vault` backup, inspect, mutate, and restore!
  const fs::path vault_path = ext.path / "full.meowo-vault";
  const json bkp = core.call({{"op", "export_workspace_backup"},
                              {"targetPath", vault_path.string()}});
  EXPECT_EQ(bkp["documentCount"], 2);

  const json insp = core.call({{"op", "inspect_workspace_backup"},
                               {"sourcePath", vault_path.string()}});
  EXPECT_TRUE(insp["valid"].get<bool>());
  EXPECT_EQ(insp["schemaVersion"], 5);

  // Add a 3rd doc, then restore -> back to 2 docs + pre-restore backup kept!
  core.call({{"op", "create_document"}, {"title", "Ephemeral"}, {"kind", "paged"}});
  EXPECT_EQ(core.call({{"op", "list_documents"}})["items"].size(), 3u);

  for (int r = 0; r < 4; ++r) {
    const json rst = core.call({{"op", "restore_workspace_backup"},
                                {"sourcePath", vault_path.string()}});
    EXPECT_TRUE(rst["restored"].get<bool>());
  }
  EXPECT_EQ(core.call({{"op", "list_documents"}})["items"].size(), 2u);

  // Verify pre-restore pruning kept at most 3 backups in backups/.
  int pre_restore_cnt = 0;
  for (const auto& e : fs::directory_iterator(dir.path / "backups")) {
    if (e.path().filename().string().rfind("pre-restore-", 0) == 0) {
      ++pre_restore_cnt;
    }
  }
  EXPECT_LE(pre_restore_cnt, 3);
}

#ifdef MEOWO_HAS_MUPDF
TEST(StorageVNext, InstantPdfImportIncrementalIndexEncryptedAndLosslessExport) {
  TempDir dir;
  TempDir ext;
  Core core(dir.path);

  // 1. Instant PDF import + incremental indexing + FTS5-prefiltered search.
  const fs::path pdf_path = ext.path / "vector.pdf";
  write_vector_pdf(pdf_path);
  const json book = core.call({{"op", "import_book"},
                               {"sourcePath", pdf_path.string()},
                               {"title", "Vector Book"}});
  const std::string book_id = book["id"];
  EXPECT_EQ(book["pageCount"], 2);
  EXPECT_FALSE(book["encrypted"].get<bool>());

  // Step background incremental indexer to completion.
  const json step =
      core.call({{"op", "index_book_pages_step"}, {"documentId", book_id}});
  EXPECT_TRUE(step["done"].get<bool>());

  // Render RGBA tile via zero-copy BookSessionCache.
  int32_t w = 0, h = 0, stride = 0;
  char* rerr = nullptr;
  uint8_t* rgba = meowo_render_book_page_rgba(
      core.handle(), book_id.c_str(), 0, 1.5, 0, 0, 0, 0, &w, &h, &stride, &rerr);
  ASSERT_NE(rgba, nullptr) << (rerr ? rerr : "");
  EXPECT_GT(w, 0);
  EXPECT_GT(h, 0);
  EXPECT_EQ(stride, w * 4);
  meowo_buffer_free(rgba);

  // Export original book 1:1 bit-exact!
  const fs::path orig_out = ext.path / "original.pdf";
  core.call({{"op", "export_original_book"},
             {"documentId", book_id},
             {"targetPath", orig_out.string()}});
  EXPECT_EQ(read_all_bytes(orig_out), read_all_bytes(pdf_path));

  // Export annotated PDF with lossless pdf_graft_mapped_page preserving text layer!
  const fs::path ann_out = ext.path / "annotated.pdf";
  const json pdf_exp = core.call({{"op", "export_pdf"},
                                  {"documentId", book_id},
                                  {"targetPath", ann_out.string()},
                                  {"preserveTextLayer", true}});
  EXPECT_GT(pdf_exp["size"].get<int64_t>(), 0);
  EXPECT_FALSE(pdf_page_text(ann_out, 0).empty());

  // 2. Encrypted PDF: stored bit-exact ciphertext, skipped from FTS5, unlocked in RAM.
  const fs::path enc_pdf = ext.path / "secret.pdf";
  write_encrypted_pdf(pdf_path, enc_pdf, "meow123");
  EXPECT_CORE_ERROR(
      core.call({{"op", "import_book"}, {"sourcePath", enc_pdf.string()}}),
      "book_password_required");
  const json enc_book = core.call({{"op", "import_book"},
                                   {"sourcePath", enc_pdf.string()},
                                   {"password", "meow123"}});
  const std::string enc_id = enc_book["id"];
  EXPECT_TRUE(enc_book["encrypted"].get<bool>());

  // Indexer skips encrypted PDF (zero plaintext leak to FTS5!).
  const json idx_status =
      core.call({{"op", "get_book_index_status"}, {"documentId", enc_id}});
  EXPECT_EQ(idx_status["status"], "skipped_encrypted");

  // Evict session -> locked again -> wrong password fails -> right password unlocks!
  core.call({{"op", "evict_book_session"}, {"documentId", enc_id}});
  EXPECT_CORE_ERROR(
      core.call({{"op", "unlock_book_session"},
                 {"documentId", enc_id},
                 {"password", "wrong"}}),
      "book_password_invalid");
  const json unlocked = core.call({{"op", "unlock_book_session"},
                                   {"documentId", enc_id},
                                   {"password", "meow123"}});
  EXPECT_TRUE(unlocked["unlocked"].get<bool>());

  // Original export of encrypted PDF matches original ciphertext bit-for-bit!
  const fs::path enc_orig_out = ext.path / "secret-orig.pdf";
  core.call({{"op", "export_original_book"},
             {"documentId", enc_id},
             {"targetPath", enc_orig_out.string()}});
  EXPECT_EQ(read_all_bytes(enc_orig_out), read_all_bytes(enc_pdf));
}

TEST(StorageVNext, Epub3AAnnotationsReflowAndBakeToPdf) {
  TempDir dir;
  TempDir ext;
  Core core(dir.path);

  const fs::path epub_path(fixture_path("sample.epub"));
  if (!fs::exists(epub_path)) GTEST_SKIP() << "sample.epub fixture absent";

  const json book = core.call({{"op", "import_book"},
                               {"sourcePath", epub_path.string()},
                               {"title", "Sample EPUB"}});
  const std::string book_id = book["id"];
  EXPECT_EQ(book["bookFormat"], "epub");

  // Reflow layout returns text & page count.
  const json reflow = core.call({{"op", "get_epub_reflow_page"},
                                 {"documentId", book_id},
                                 {"pageIndex", 0},
                                 {"width", 480.0},
                                 {"height", 720.0},
                                 {"fontSize", 16.0}});
  EXPECT_GT(reflow["pageCount"].get<int>(), 0);

  // Logical anchor annotation CRUD (0% drift across font sizes).
  const json ann = core.call({{"op", "upsert_epub_annotation"},
                              {"documentId", book_id},
                              {"chapterIndex", 0},
                              {"startOffset", 10},
                              {"endOffset", 32},
                              {"quoteExact", "Hello EPUB highlight"},
                              {"noteMarkdown", "Key insight"}});
  const std::string ann_id = ann["annotation"]["id"];
  const json listed =
      core.call({{"op", "list_epub_annotations"}, {"documentId", book_id}});
  ASSERT_EQ(listed["items"].size(), 1u);
  EXPECT_EQ(listed["items"][0]["quoteExact"], "Hello EPUB highlight");

  // Markdown export includes EPUB semantic highlight!
  const fs::path md_out = ext.path / "epub-notes.md";
  core.call({{"op", "export_markdown"},
             {"documentId", book_id},
             {"targetPath", md_out.string()}});
  EXPECT_NE(read_all_bytes(md_out).find("Hello EPUB highlight"), std::string::npos);

  // 1-tap Bake EPUB -> separate fixed-layout PDF copy (original EPUB untouched!).
  const json baked = core.call({{"op", "bake_epub_to_pdf"}, {"documentId", book_id}});
  EXPECT_EQ(baked["bookFormat"], "pdf");
  EXPECT_NE(baked["id"], book_id);
  EXPECT_GT(baked["pageCount"].get<int>(), 0);

  core.call({{"op", "delete_epub_annotation"}, {"id", ann_id}});
  EXPECT_TRUE(core.call({{"op", "list_epub_annotations"}, {"documentId", book_id}})["items"].empty());
}
#endif

TEST(StorageVNext, SyncEngineTwoDeviceOfflineConvergenceAndE2EE) {
  // 1. E2EE EnvelopeCipher seal/open + tamper rejection + opaque HMAC blob IDs.
  meowo::HmacStreamEnvelopeCipher cipher("super-secret-master-key");
  const std::string sha = meowo::Sha256::hash_hex("hello world");
  const std::string remote_id = cipher.remote_blob_id(sha);
  EXPECT_NE(remote_id, sha);
  EXPECT_EQ(remote_id.size(), 64u);

  const std::string plain = "Sensitive user notes payload";
  auto sealed = cipher.seal(reinterpret_cast<const uint8_t*>(plain.data()),
                            plain.size(), "delta-1");
  auto opened = cipher.open(sealed.data(), sealed.size(), "delta-1");
  EXPECT_EQ(std::string(opened.begin(), opened.end()), plain);
  sealed.back() ^= 0x01;
  EXPECT_THROW(cipher.open(sealed.data(), sealed.size(), "delta-1"),
               std::exception);

  // 2. Two-Device Concurrent Offline Sync Simulation!
  TempDir dir_a;
  TempDir dir_b;
  Core dev_a(dir_a.path);
  Core dev_b(dir_b.path);

  // Device A creates a shared document & pushes initial delta to Device B.
  const json doc = dev_a.call(
      {{"op", "create_document"}, {"title", "Shared Notebook"}, {"kind", "paged"}});
  const std::string doc_id = doc["document"]["id"];
  const std::string page_id = doc["pages"][0]["id"];
  const json page0 =
      dev_a.call({{"op", "get_page"}, {"documentId", doc_id}, {"pageId", page_id}});
  const std::string layer_id = page0["layers"][0]["id"];

  const json init_delta =
      dev_a.call({{"op", "sync_pack_delta"}, {"sinceLocalSeq", 0}});
  const int64_t a_synced_seq = init_delta["toSeq"].get<int64_t>();
  dev_b.call({{"op", "sync_apply_delta"}, {"delta", init_delta}});

  // Both devices go OFFLINE and concurrently draw distinct strokes on the same page
  // (conflict-free union!) and edit the same memo (Conflict Copy!).
  const json created_memo = dev_a.call(
      {{"op", "create_memo"}, {"basicMarkdown", "Shared initial memo"}});
  const std::string memo_id = created_memo["memo"]["id"];
  const json memo_delta =
      dev_a.call({{"op", "sync_pack_delta"}, {"sinceLocalSeq", a_synced_seq}});
  const int64_t a_memo_seq = memo_delta["toSeq"].get<int64_t>();
  dev_b.call({{"op", "sync_apply_delta"}, {"delta", memo_delta}});

  const int64_t b_memo_seq =
      dev_b.call({{"op", "sync_status"}})["localSeq"].get<int64_t>();
  dev_a.call({{"op", "update_memo"},
              {"id", memo_id},
              {"basicMarkdown", "Device A offline memo edit"}});
  dev_a.call({{"op", "save_document"},
              {"documentId", doc_id},
              {"upsertElements",
               json::array({{{"id", "stroke-from-a"},
                             {"layerId", layer_id},
                             {"index", 0},
                             {"data",
                              {{"id", "stroke-from-a"},
                               {"type", "stroke"},
                               {"color", "#FF0000"},
                               {"width", 2.0},
                               {"opacity", 1.0},
                               {"highlighter", false},
                               {"points", {{1.0, 2.0, 0.5}, {3.0, 4.0, 0.5}}}}}}})}});

  dev_b.call({{"op", "update_memo"},
              {"id", memo_id},
              {"basicMarkdown", "Device B offline memo edit"}});
  dev_b.call({{"op", "save_document"},
              {"documentId", doc_id},
              {"upsertElements",
               json::array({{{"id", "stroke-from-b"},
                             {"layerId", layer_id},
                             {"index", 0},
                             {"data",
                              {{"id", "stroke-from-b"},
                               {"type", "stroke"},
                               {"color", "#0000FF"},
                               {"width", 2.0},
                               {"opacity", 1.0},
                               {"highlighter", false},
                               {"points", {{5.0, 6.0, 0.5}, {7.0, 8.0, 0.5}}}}}}})}});

  // Exchange deltas via MemorySyncTransport!
  meowo::MemorySyncTransport transport;
  const json delta_a =
      dev_a.call({{"op", "sync_pack_delta"}, {"sinceLocalSeq", a_memo_seq}});
  const json delta_b =
      dev_b.call({{"op", "sync_pack_delta"}, {"sinceLocalSeq", b_memo_seq}});
  const std::string da_str = delta_a.dump();
  const std::string db_str = delta_b.dump();
  transport.push_delta(meowo::SyncDeltaPacket{
      delta_a["deviceId"], a_memo_seq, delta_a["toSeq"],
      std::vector<uint8_t>(da_str.begin(), da_str.end())});
  transport.push_delta(meowo::SyncDeltaPacket{
      delta_b["deviceId"], b_memo_seq, delta_b["toSeq"],
      std::vector<uint8_t>(db_str.begin(), db_str.end())});

  // Device A pulls B's delta; Device B pulls A's delta.
  const auto pulled_a = transport.pull_deltas(delta_a["deviceId"], 0);
  ASSERT_EQ(pulled_a.size(), 1u);
  const json apply_a = dev_a.call(
      {{"op", "sync_apply_delta"},
       {"delta", json::parse(pulled_a[0].payload.begin(), pulled_a[0].payload.end())},
       {"lastSyncedLocalSeq", a_memo_seq}});
  EXPECT_EQ(apply_a["conflictCopies"], 1);

  const auto pulled_b = transport.pull_deltas(delta_b["deviceId"], 0);
  ASSERT_EQ(pulled_b.size(), 1u);
  const json apply_b = dev_b.call(
      {{"op", "sync_apply_delta"},
       {"delta", json::parse(pulled_b[0].payload.begin(), pulled_b[0].payload.end())},
       {"lastSyncedLocalSeq", b_memo_seq}});
  EXPECT_EQ(apply_b["conflictCopies"], 1);

  // Both devices now have BOTH strokes (conflict-free union) AND preserved
  // BOTH offline memo edits (primary memo + Conflict Copy memo)!
  const json page_a =
      dev_a.call({{"op", "get_page"}, {"documentId", doc_id}, {"pageId", page_id}});
  const json page_b =
      dev_b.call({{"op", "get_page"}, {"documentId", doc_id}, {"pageId", page_id}});
  EXPECT_EQ(page_a["layers"][0]["elements"].size(), 2u);
  EXPECT_EQ(page_b["layers"][0]["elements"].size(), 2u);
  EXPECT_EQ(dev_a.call({{"op", "list_memos"}})["memos"].size(), 2u);
  EXPECT_EQ(dev_b.call({{"op", "list_memos"}})["memos"].size(), 2u);
}

TEST(StorageVNext, SyncEnginePacksAndAppliesBookmarksProgressAnnotationsListsSettings) {
  TempDir dir_a;
  TempDir dir_b;
  Core dev_a(dir_a.path);
  Core dev_b(dir_b.path);

  const json doc = dev_a.call({{"op", "create_document"},
                               {"title", "Synced Reader"},
                               {"kind", "paged"}});
  const std::string doc_id = doc["document"]["id"];
  const std::string page_id = doc["pages"][0]["id"];
  const json init_delta =
      dev_a.call({{"op", "sync_pack_delta"}, {"sinceLocalSeq", 0}});
  const int64_t synced_seq = init_delta["toSeq"].get<int64_t>();
  dev_b.call({{"op", "sync_apply_delta"}, {"delta", init_delta}});

  dev_a.call({{"op", "upsert_bookmark"},
              {"documentId", doc_id},
              {"pageId", page_id},
              {"anchorJson", R"({"block":"p2"})"},
              {"label", "Key passage"}});
  dev_a.call({{"op", "set_reading_progress"},
              {"documentId", doc_id},
              {"pageIndex", 3},
              {"anchorJson", R"({"pageIndex":3})"},
              {"scrollOffset", 42.5},
              {"zoom", 1.25}});
  dev_a.call({{"op", "upsert_epub_annotation"},
              {"documentId", doc_id},
              {"chapterIndex", 2},
              {"startOffset", 10},
              {"endOffset", 25},
              {"quoteExact", "highlighted quote"},
              {"color", "#FFCC00"},
              {"style", "underline"},
              {"noteMarkdown", "annotation note"}});
  dev_a.call({{"op", "create_todo_list"},
              {"name", "Reading queue"},
              {"color", 4294198070},
              {"icon", "book"},
              {"sortOrder", 4}});
  dev_a.call({{"op", "set_setting"},
              {"key", "reader.fontSize"},
              {"value", "18"}});
  const std::string audio_sha(64, 'a');
  const std::string audio_notes_key = "audioNotes." + doc_id;
  const json audio_notes = json{
      {"v", 1},
      {"sessions", json::array({{{"id", "note-1"},
                                 {"title", "Voice note"},
                                 {"assetId", audio_sha},
                                 {"mime", "audio/mp4"},
                                 {"durationMs", 4200}}})}};
  dev_a.call({{"op", "set_setting"},
              {"key", audio_notes_key},
              {"value", audio_notes.dump()}});

  const json delta =
      dev_a.call({{"op", "sync_pack_delta"}, {"sinceLocalSeq", synced_seq}});
  EXPECT_EQ(delta["bookmarks"].size(), 1u);
  EXPECT_EQ(delta["readingProgress"].size(), 1u);
  EXPECT_EQ(delta["epubAnnotations"].size(), 1u);
  EXPECT_EQ(delta["todoLists"].size(), 1u);
  EXPECT_FALSE(delta["settings"].empty());
  dev_b.call({{"op", "sync_apply_delta"}, {"delta", delta}});

  const json marks =
      dev_b.call({{"op", "list_bookmarks"}, {"documentId", doc_id}});
  ASSERT_EQ(marks["items"].size(), 1u);
  EXPECT_EQ(marks["items"][0]["label"], "Key passage");
  EXPECT_EQ(marks["items"][0]["pageId"], page_id);

  const json progress =
      dev_b.call({{"op", "get_reading_progress"}, {"documentId", doc_id}});
  EXPECT_EQ(progress["progress"]["pageIndex"], 3);
  EXPECT_DOUBLE_EQ(progress["progress"]["scrollOffset"].get<double>(), 42.5);
  EXPECT_DOUBLE_EQ(progress["progress"]["zoom"].get<double>(), 1.25);

  const json anns =
      dev_b.call({{"op", "list_epub_annotations"}, {"documentId", doc_id}});
  ASSERT_EQ(anns["items"].size(), 1u);
  EXPECT_EQ(anns["items"][0]["quoteExact"], "highlighted quote");
  EXPECT_EQ(anns["items"][0]["color"].get<int64_t>(), 0xFFFFCC00LL);
  EXPECT_EQ(anns["items"][0]["style"], "underline");
  EXPECT_EQ(anns["items"][0]["noteMarkdown"], "annotation note");

  const json lists = dev_b.call({{"op", "list_todo_lists"}});
  ASSERT_EQ(lists["lists"].size(), 1u);
  EXPECT_EQ(lists["lists"][0]["name"], "Reading queue");
  EXPECT_EQ(lists["lists"][0]["color"].get<int64_t>(), 4294198070LL);
  EXPECT_EQ(lists["lists"][0]["sortOrder"], 4);

  const json setting =
      dev_b.call({{"op", "get_setting"}, {"key", "reader.fontSize"}});
  EXPECT_EQ(setting["value"], "18");

  sqlite3* probe = nullptr;
  ASSERT_EQ(sqlite3_open_v2((dir_b.path / "workspace.sqlite").c_str(), &probe,
                            SQLITE_OPEN_READONLY, nullptr),
            SQLITE_OK);
  sqlite3_stmt* stmt = nullptr;
  ASSERT_EQ(sqlite3_prepare_v2(
                probe,
                "SELECT kind, remote_synced FROM blobs WHERE sha256 = ?;", -1,
                &stmt, nullptr),
            SQLITE_OK);
  sqlite3_bind_text(stmt, 1, audio_sha.c_str(), -1, SQLITE_TRANSIENT);
  ASSERT_EQ(sqlite3_step(stmt), SQLITE_ROW);
  EXPECT_EQ(std::string(reinterpret_cast<const char*>(sqlite3_column_text(stmt, 0))),
            "audio");
  EXPECT_EQ(sqlite3_column_int(stmt, 1), 1);
  sqlite3_finalize(stmt);
  sqlite3_close(probe);
}

TEST(StorageVNext, UpsertBookmarkAndAnnotationRejectCrossDocumentIds) {
  TempDir dir;
  Core core(dir.path);
  const json doc_a = core.call(
      {{"op", "create_document"}, {"title", "Owner A"}, {"kind", "paged"}});
  const json doc_b = core.call(
      {{"op", "create_document"}, {"title", "Owner B"}, {"kind", "paged"}});
  const std::string doc_a_id = doc_a["document"]["id"];
  const std::string doc_b_id = doc_b["document"]["id"];
  const std::string page_a_id = doc_a["pages"][0]["id"];

  core.call({{"op", "upsert_bookmark"},
             {"id", "bookmark-owner"},
             {"documentId", doc_a_id},
             {"pageId", page_a_id},
             {"label", "Owned mark"}});
  EXPECT_CORE_ERROR(
      core.call({{"op", "upsert_bookmark"},
                 {"id", "bookmark-owner"},
                 {"documentId", doc_b_id},
                 {"label", "Hijacked"}}),
      "bad_request");
  EXPECT_CORE_ERROR(
      core.call({{"op", "upsert_bookmark"},
                 {"id", "bookmark-cross-page"},
                 {"documentId", doc_b_id},
                 {"pageId", page_a_id},
                 {"label", "Wrong page"}}),
      "bad_request");
  const json marks_a =
      core.call({{"op", "list_bookmarks"}, {"documentId", doc_a_id}});
  ASSERT_EQ(marks_a["items"].size(), 1u);
  EXPECT_EQ(marks_a["items"][0]["label"], "Owned mark");
  const json marks_b =
      core.call({{"op", "list_bookmarks"}, {"documentId", doc_b_id}});
  EXPECT_TRUE(marks_b["items"].empty());

  core.call({{"op", "upsert_epub_annotation"},
             {"id", "annotation-owner"},
             {"documentId", doc_a_id},
             {"quoteExact", "owned quote"},
             {"noteMarkdown", "owned note"}});
  EXPECT_CORE_ERROR(
      core.call({{"op", "upsert_epub_annotation"},
                 {"id", "annotation-owner"},
                 {"documentId", doc_b_id},
                 {"quoteExact", "hijacked quote"},
                 {"noteMarkdown", "hijacked note"}}),
      "bad_request");
  const json anns_a =
      core.call({{"op", "list_epub_annotations"}, {"documentId", doc_a_id}});
  ASSERT_EQ(anns_a["items"].size(), 1u);
  EXPECT_EQ(anns_a["items"][0]["quoteExact"], "owned quote");
  EXPECT_EQ(anns_a["items"][0]["noteMarkdown"], "owned note");
  const json anns_b =
      core.call({{"op", "list_epub_annotations"}, {"documentId", doc_b_id}});
  EXPECT_TRUE(anns_b["items"].empty());
}

TEST(StorageVNext, SyncEngineRejectsCrossDocumentPagesAndRegistersRemoteBlobs) {
  TempDir dir_a;
  TempDir dir_b;
  Core dev_a(dir_a.path);
  Core dev_b(dir_b.path);

  const json doc_a = dev_a.call({{"op", "create_document"},
                                 {"title", "Owner A"},
                                 {"kind", "paged"}});
  const json doc_b = dev_a.call({{"op", "create_document"},
                                 {"title", "Owner B"},
                                 {"kind", "paged"}});
  const std::string doc_a_id = doc_a["document"]["id"];
  const std::string doc_b_id = doc_b["document"]["id"];
  const std::string page_a_id = doc_a["pages"][0]["id"];
  const std::string layer_a_id =
      dev_a.call({{"op", "get_page"},
                  {"documentId", doc_a_id},
                  {"pageId", page_a_id}})["layers"][0]["id"];

  const fs::path img = dir_a.path / "remote.png";
  write_binary_file(img, png_top_red_bottom_blue());
  const std::string sha = dev_a.call({{"op", "add_asset_file"},
                                      {"documentId", doc_a_id},
                                      {"sourcePath", img.string()},
                                      {"name", "remote.png"},
                                      {"mime", "image/png"}})["id"];
  const json image_data{
      {"id", "remote-image"},
      {"type", "image"},
      {"x", 12.0},
      {"y", 18.0},
      {"w", 120.0},
      {"h", 90.0},
      {"assetId", sha}};
  const json image_element{
      {"id", "remote-image"},
      {"layerId", layer_a_id},
      {"index", 0},
      {"data", image_data}};
  dev_a.call({{"op", "save_document"},
              {"documentId", doc_a_id},
              {"upsertElements", json::array({image_element})}});

  const json delta =
      dev_a.call({{"op", "sync_pack_delta"}, {"sinceLocalSeq", 0}});
  dev_b.call({{"op", "sync_apply_delta"}, {"delta", delta}});

  const json page =
      dev_b.call({{"op", "get_page"}, {"documentId", doc_a_id}, {"pageId", page_a_id}});
  ASSERT_EQ(page["layers"][0]["elements"].size(), 1u);
  const json assets = dev_b.call({{"op", "list_assets"}, {"documentId", doc_a_id}});
  bool found_remote_asset = false;
  for (const auto& item : assets["assets"]) {
    if (item.value("id", "") == sha) {
      found_remote_asset = true;
    }
  }
  EXPECT_TRUE(found_remote_asset);

  // A later remote delta tries to move Owner A's page under Owner B by ID.
  json forged = delta;
  auto& pages = forged["pages"];
  for (auto& p : pages) {
    if (p.value("id", "") == page_a_id) {
      p["documentId"] = doc_b_id;
      p["hlc"] = "zzzzzzzzzzzzzzzzzzzzzzzzzz";
      p["updatedAt"] = int64_t{9000000000000};
    }
  }
  const json applied = dev_b.call({{"op", "sync_apply_delta"}, {"delta", forged}});
  EXPECT_GE(applied["skippedStale"].get<int>(), 1);
  const json still_owned =
      dev_b.call({{"op", "get_page"}, {"documentId", doc_a_id}, {"pageId", page_a_id}});
  EXPECT_EQ(still_owned["id"], page_a_id);

  // Forged new layers/elements must match their parent document ownership.
  const std::string page_b_id = doc_b["pages"][0]["id"];
  json forged_children = delta;
  json fake_layer = forged_children["layers"][0];
  fake_layer["id"] = "forged-layer";
  fake_layer["pageId"] = page_a_id;
  fake_layer["documentId"] = doc_b_id;
  fake_layer["hlc"] = "zzzzzzzzzzzzzzzzzzzzzzzzzz";
  forged_children["layers"].push_back(fake_layer);
  json fake_element = forged_children["elements"][0];
  fake_element["id"] = "forged-element";
  fake_element["layerId"] = layer_a_id;
  fake_element["pageId"] = page_b_id;
  fake_element["documentId"] = doc_b_id;
  fake_element["hlc"] = "zzzzzzzzzzzzzzzzzzzzzzzzzz";
  forged_children["elements"].push_back(fake_element);
  const json child_result =
      dev_b.call({{"op", "sync_apply_delta"}, {"delta", forged_children}});
  EXPECT_GE(child_result["skippedStale"].get<int>(), 2);
  const json page_b =
      dev_b.call({{"op", "get_page"}, {"documentId", doc_b_id}, {"pageId", page_b_id}});
  EXPECT_TRUE(page_b["layers"][0]["elements"].empty());
  const json page_a_after =
      dev_b.call({{"op", "get_page"}, {"documentId", doc_a_id}, {"pageId", page_a_id}});
  EXPECT_EQ(page_a_after["layers"][0]["elements"].size(), 1u);
  EXPECT_EQ(page_a_after["layers"][0]["elements"][0]["id"], "remote-image");
}

TEST(StorageVNext, SyncApplyPersistsReceivedClockAcrossRestart) {
  TempDir dir_a;
  TempDir dir_b;
  std::string in_memory_hlc;
  std::string before_hlc;
  {
    Core dev_a(dir_a.path);
    Core dev_b(dir_b.path);
    before_hlc = dev_b.call({{"op", "sync_status"}})["hlc"];
    dev_a.call({{"op", "create_document"}, {"title", "Clock"}, {"kind", "paged"}});
    const json delta =
        dev_a.call({{"op", "sync_pack_delta"}, {"sinceLocalSeq", 0}});
    ASSERT_FALSE(delta["hlc"].get<std::string>().empty());
    dev_b.call({{"op", "sync_apply_delta"}, {"delta", delta}});
    in_memory_hlc = dev_b.call({{"op", "sync_status"}})["hlc"];
    EXPECT_NE(in_memory_hlc, before_hlc);
  }
  Core reopened(dir_b.path);
  EXPECT_EQ(reopened.call({{"op", "sync_status"}})["hlc"], in_memory_hlc);
}

TEST(StorageVNext, SyncEnginePacksMemoAttachmentsAndTags) {
  TempDir dir_a;
  TempDir dir_b;
  Core dev_a(dir_a.path);
  Core dev_b(dir_b.path);

  const auto img_bytes = png_top_red_bottom_blue();
  const fs::path img = dir_a.path / "memo-pic.png";
  write_binary_file(img, img_bytes);
  const std::string sha1 =
      dev_a.call({{"op", "add_asset_file"},
                  {"sourcePath", img.string()},
                  {"name", "memo-pic.png"},
                  {"mime", "image/png"}})
          ["id"];
  const json created = dev_a.call(
      {{"op", "create_memo"},
       {"basicMarkdown", "packed #alpha note"},
       {"detailMarkdown", "details #beta"},
       {"basicAssets", json::array({{{"assetId", sha1},
                                     {"name", "memo-pic.png"},
                                     {"mime", "image/png"},
                                     {"size", static_cast<int64_t>(img_bytes.size())},
                                     {"isImage", true}}})}});
  const std::string memo_id = created["memo"]["id"];
  const json initial_delta =
      dev_a.call({{"op", "sync_pack_delta"}, {"sinceLocalSeq", 0}});
  ASSERT_TRUE(initial_delta.contains("memoAttachments"));
  EXPECT_EQ(initial_delta["memoAttachments"].size(), 1u);
  dev_b.call({{"op", "sync_apply_delta"}, {"delta", initial_delta}});

  const json memos_b = dev_b.call({{"op", "list_memos"}});
  ASSERT_EQ(memos_b["memos"].size(), 1u);
  const json& memo_b = memos_b["memos"][0];
  EXPECT_EQ(memo_b["id"], memo_id);
  ASSERT_EQ(memo_b["basicAssets"].size(), 1u);
  EXPECT_EQ(memo_b["basicAssets"][0]["assetId"], sha1);
  EXPECT_EQ(memo_b["basicAssets"][0]["name"], "memo-pic.png");
  EXPECT_TRUE(memo_b["basicAssets"][0]["isImage"]);
  EXPECT_EQ(memo_b["tags"].size(), 2u);
  const json tags_b = dev_b.call({{"op", "list_memo_tags"}});
  std::vector<std::string> tag_names;
  for (const auto& t : tags_b["tags"]) {
    tag_names.push_back(t["tag"].get<std::string>());
  }
  EXPECT_NE(std::find(tag_names.begin(), tag_names.end(), "alpha"),
            tag_names.end());
  EXPECT_NE(std::find(tag_names.begin(), tag_names.end(), "beta"),
            tag_names.end());

  // Offline memo edits on both devices preserve each side's attachment/tags
  // in the primary memo and conflict copy.
  const fs::path img_b = dir_b.path / "memo-b.png";
  const std::string img_b_bytes("\x09\x08\x07\x06\x05", 5);
  write_binary_file(img_b, img_b_bytes);
  const std::string sha2 =
      dev_b.call({{"op", "add_asset_file"},
                  {"sourcePath", img_b.string()},
                  {"name", "memo-b.png"},
                  {"mime", "image/png"}})
          ["id"];
  const int64_t base_seq = initial_delta["toSeq"].get<int64_t>();
  dev_a.call({{"op", "update_memo"},
              {"id", memo_id},
              {"basicMarkdown", "packed #alpha dev-a"},
              {"basicAssets", json::array({{{"assetId", sha1},
                                             {"name", "memo-pic.png"},
                                             {"mime", "image/png"},
                                             {"size", static_cast<int64_t>(img_bytes.size())},
                                             {"isImage", true}}})}});
  std::this_thread::sleep_for(std::chrono::milliseconds(5));
  const int64_t b_seq =
      dev_b.call({{"op", "sync_status"}})["localSeq"].get<int64_t>();
  dev_b.call({{"op", "update_memo"},
              {"id", memo_id},
              {"basicMarkdown", "packed #gamma dev-b"},
              {"basicAssets", json::array({{{"assetId", sha2},
                                             {"name", "memo-b.png"},
                                             {"mime", "image/png"},
                                             {"size", static_cast<int64_t>(img_b_bytes.size())},
                                             {"isImage", true}}})}});
  const json delta_a2 =
      dev_a.call({{"op", "sync_pack_delta"}, {"sinceLocalSeq", base_seq}});
  const json delta_b2 =
      dev_b.call({{"op", "sync_pack_delta"}, {"sinceLocalSeq", b_seq}});
  const json apply_a2 =
      dev_a.call({{"op", "sync_apply_delta"},
                  {"delta", delta_b2},
                  {"lastSyncedLocalSeq", base_seq}});
  EXPECT_EQ(apply_a2["conflictCopies"], 1);
  const json apply_b2 =
      dev_b.call({{"op", "sync_apply_delta"},
                  {"delta", delta_a2},
                  {"lastSyncedLocalSeq", b_seq}});
  EXPECT_EQ(apply_b2["conflictCopies"], 1);

  const json memos_a2 = dev_a.call({{"op", "list_memos"}});
  ASSERT_EQ(memos_a2["memos"].size(), 2u);
  for (const auto& m : memos_a2["memos"]) {
    ASSERT_EQ(m["basicAssets"].size(), 1u);
    if (m["id"] == memo_id) {
      EXPECT_EQ(m["basicAssets"][0]["assetId"], sha2);
      EXPECT_NE(std::find(m["tags"].begin(), m["tags"].end(), "gamma"),
                m["tags"].end());
    } else {
      EXPECT_EQ(m["basicAssets"][0]["assetId"], sha1);
      EXPECT_NE(std::find(m["tags"].begin(), m["tags"].end(), "alpha"),
                m["tags"].end());
    }
  }
  const json memos_b2 = dev_b.call({{"op", "list_memos"}});
  ASSERT_EQ(memos_b2["memos"].size(), 2u);
  for (const auto& m : memos_b2["memos"]) {
    ASSERT_EQ(m["basicAssets"].size(), 1u);
    if (m["id"] == memo_id) {
      EXPECT_EQ(m["basicAssets"][0]["assetId"], sha2);
      EXPECT_NE(std::find(m["tags"].begin(), m["tags"].end(), "gamma"),
                m["tags"].end());
    } else {
      EXPECT_EQ(m["basicAssets"][0]["assetId"], sha1);
      EXPECT_NE(std::find(m["tags"].begin(), m["tags"].end(), "alpha"),
                m["tags"].end());
    }
  }
}

TEST(StorageVNext, PackageImportRejectsDuplicateIds) {
  TempDir dir;
  Core core(dir.path);
  const json created =
      core.call({{"op", "create_document"}, {"title", "Duplicate IDs"},
                 {"kind", "paged"}});
  const std::string doc_id = created["document"]["id"];
  const std::string page_id = created["pages"][0]["id"];
  const json page =
      core.call({{"op", "get_page"}, {"documentId", doc_id}, {"pageIndex", 0}});
  const std::string layer_id = page["layers"][0]["id"];
  core.call({{"op", "save_document"},
             {"documentId", doc_id},
             {"upsertElements",
              json::array({{{"id", "dup-stroke"},
                            {"layerId", layer_id},
                            {"index", 0},
                            {"data",
                             {{"id", "dup-stroke"},
                              {"type", "stroke"},
                              {"color", "#112233"},
                              {"width", 3.0},
                              {"opacity", 1.0},
                              {"highlighter", false},
                              {"points", {{10.0, 20.0, 0.5}}}}}}})}});

  const fs::path pkg_path = dir.path / "dup.meowo";
  core.call({{"op", "export_document"},
             {"documentId", doc_id},
             {"targetPath", pkg_path.string()}});

  meowo::ZipReader reader;
  reader.open(pkg_path);
  const meowo::ZipReadEntry* doc_entry = reader.find("document.json");
  const meowo::ZipReadEntry* strokes_entry = reader.find("strokes.mpt1");
  ASSERT_NE(doc_entry, nullptr);
  ASSERT_NE(strokes_entry, nullptr);
  const json doc_json =
      json::parse(reader.read_entry_bytes(*doc_entry, 8ull * 1024ull * 1024ull));
  const std::string strokes_raw =
      reader.read_entry_bytes(*strokes_entry, 64ull * 1024ull * 1024ull);
  reader.close();

  auto write_package = [&](const fs::path& dest, const json& document_json,
                           const std::string& strokes) {
    meowo::ZipWriter writer;
    writer.open(dest, false);
    json entries = json::array();
    const auto record = [&](const meowo::ZipWriteEntryStats& st) {
      entries.push_back(json{{"name", st.name},
                             {"size", st.uncompressed_size},
                             {"sha256", st.sha256}});
    };
    record(writer.write_string("document.json", document_json.dump(),
                               meowo::ZipCompression::kDeflate));
    record(writer.write_string("strokes.mpt1", strokes,
                               meowo::ZipCompression::kDeflate));
    const json manifest{{"format", "meowo-doc-zip"},
                        {"version", 1},
                        {"schemaVersion", meowo::kWorkspaceSchemaVNext},
                        {"createdAt", 1},
                        {"entries", entries}};
    writer.write_string("manifest.json", manifest.dump(),
                        meowo::ZipCompression::kDeflate);
    writer.finish();
  };

  json duplicate_element = doc_json;
  auto& elements =
      duplicate_element["pages"][0]["layers"][0]["elements"];
  ASSERT_FALSE(elements.empty());
  elements.push_back(elements[0]);
  const fs::path duplicate_elem_pkg = dir.path / "dup_elem.meowo";
  write_package(duplicate_elem_pkg, duplicate_element, strokes_raw);
  EXPECT_CORE_ERROR(
      core.call({{"op", "import_document"},
                 {"sourcePath", duplicate_elem_pkg.string()}}),
      "invalid_document_format");

  ASSERT_GE(strokes_raw.size(), 8u);
  std::string duplicate_strokes = strokes_raw;
  duplicate_strokes[4] = 2;
  duplicate_strokes[5] = 0;
  duplicate_strokes[6] = 0;
  duplicate_strokes[7] = 0;
  duplicate_strokes.append(strokes_raw.substr(8));
  const fs::path duplicate_stroke_pkg = dir.path / "dup_stroke.meowo";
  write_package(duplicate_stroke_pkg, doc_json, duplicate_strokes);
  EXPECT_CORE_ERROR(
      core.call({{"op", "import_document"},
                 {"sourcePath", duplicate_stroke_pkg.string()}}),
      "invalid_document_format");

  json kind_mismatch = doc_json;
  kind_mismatch["pages"][0]["layers"][0]["elements"][0]["kind"] = "text";
  const fs::path kind_mismatch_pkg = dir.path / "kind_mismatch.meowo";
  write_package(kind_mismatch_pkg, kind_mismatch, strokes_raw);
  EXPECT_CORE_ERROR(
      core.call({{"op", "import_document"},
                 {"sourcePath", kind_mismatch_pkg.string()}}),
      "invalid_document_format");

  json dangling_asset = doc_json;
  auto& dangling_el = dangling_asset["pages"][0]["layers"][0]["elements"][0];
  dangling_el["kind"] = "attachment";
  dangling_el["data"]["type"] = "attachment";
  dangling_el["data"]["assetId"] = std::string(64, 'f');
  const fs::path dangling_asset_pkg = dir.path / "dangling_asset.meowo";
  write_package(dangling_asset_pkg, dangling_asset, strokes_raw);
  EXPECT_CORE_ERROR(
      core.call({{"op", "import_document"},
                 {"sourcePath", dangling_asset_pkg.string()}}),
      "invalid_document_format");

  json dangling_source = doc_json;
  dangling_source["document"]["sourceBlob"] = std::string(64, 'a');
  const fs::path dangling_source_pkg = dir.path / "dangling_source.meowo";
  write_package(dangling_source_pkg, dangling_source, strokes_raw);
  EXPECT_CORE_ERROR(
      core.call({{"op", "import_document"},
                 {"sourcePath", dangling_source_pkg.string()}}),
      "invalid_document_format");
}

TEST(StorageVNextTest, AudioNoteBlobsProtectedFromGcAndDeleteAsset) {
  TempDir dir;
  Core core(dir.path);

  const json doc = core.call({{"op", "create_document"}, {"title", "Lecture"}});
  const std::string doc_id = doc["document"]["id"];

  const fs::path m4a = dir.path / "lecture.m4a";
  {
    std::ofstream out(m4a, std::ios::binary);
    out << "FAKE_M4A_AUDIO_PAYLOAD_1234567890";
  }
  const json asset = core.call({{"op", "add_asset_file"},
                                {"documentId", doc_id},
                                {"sourcePath", m4a.string()},
                                {"name", "lecture.m4a"},
                                {"mime", "audio/mp4"},
                                {"kind", "audio"}});
  const std::string sha = asset["id"];

  // Register audio note in settings (matching AudioNoteController.stopAndSaveRecording).
  const json audio_list = json::array({{{"id", "note-1"},
                                        {"title", "Voice Note 1"},
                                        {"assetId", sha},
                                        {"mime", "audio/mp4"},
                                        {"durationMs", 4200}}});
  core.call({{"op", "set_setting"},
             {"key", "audioNotes." + doc_id},
             {"value", audio_list.dump()}});

  // Explicit GC with graceMs=0 and delete_asset must both preserve the blob!
  const json gc = core.call({{"op", "gc_blobs"}, {"graceMs", 0}});
  EXPECT_EQ(gc["removedCount"], 0);
  EXPECT_CORE_ERROR(
      core.call({{"op", "delete_asset"}, {"assetId", sha}}), "asset_in_use");

  // Current Dart object shape {"v":1,"sessions":[...]} is protected too.
  const json audio_obj = json{{"v", 1}, {"sessions", audio_list}};
  core.call({{"op", "set_setting"},
             {"key", "audioNotes." + doc_id},
             {"value", audio_obj.dump()}});
  EXPECT_EQ(core.call({{"op", "gc_blobs"}, {"graceMs", 0}})["removedCount"], 0);
  EXPECT_CORE_ERROR(
      core.call({{"op", "delete_asset"}, {"assetId", sha}}), "asset_in_use");

  // Extraction still succeeds.
  const fs::path extracted = dir.path / "out.m4a";
  const json ex = core.call({{"op", "extract_asset"},
                             {"documentId", doc_id},
                             {"assetId", sha},
                             {"targetPath", extracted.string()}});
  EXPECT_GT(ex["size"].get<int64_t>(), 0);
}

TEST(StorageVNextTest, InvalidBookmarksSettingDoesNotWipeExistingBookmarks) {
  TempDir dir;
  Core core(dir.path);
  const json doc = core.call({{"op", "create_document"}, {"title", "Bookmarks"}});
  const std::string doc_id = doc["document"]["id"];
  const std::string page_id = doc["pages"][0]["id"];
  const json valid = json{{"v", 1},
                          {"marks", json::array({{{"p", page_id}, {"label", "Kept"}}})}};
  core.call({{"op", "set_setting"},
             {"key", "bookmarks." + doc_id},
             {"value", valid.dump()}});
  core.call({{"op", "set_setting"},
             {"key", "bookmarks." + doc_id},
             {"value", "SECRET BOOKMARK"}});
  EXPECT_CORE_ERROR(core.call({{"op", "set_setting"},
                               {"key", "bookmarks." + doc_id},
                               {"value", "{not valid json"}}),
                    "bad_request");
  const json unsupported = json::object({{"v", 1}});
  EXPECT_CORE_ERROR(core.call({{"op", "set_setting"},
                               {"key", "bookmarks." + doc_id},
                               {"value", unsupported.dump()}}),
                    "bad_request");
  const json setting = core.call(
      {{"op", "get_setting"}, {"key", "bookmarks." + doc_id}});
  ASSERT_FALSE(setting["value"].is_null());
  const json value = json::parse(setting["value"].get<std::string>());
  ASSERT_EQ(value["marks"].size(), 1u);
  EXPECT_EQ(value["marks"][0]["label"], "Kept");
}

TEST(StorageVNextTest, MemoMarkdownExportAndEpubAnnotationHexColorAndEmbeddedTasks) {
  TempDir dir;
  Core core(dir.path);

  // 1. Memo Markdown export fallback works deterministically.
  const json memo = core.call({{"op", "create_memo"},
                               {"basicMarkdown", "Quick thought #idea"},
                               {"detailMarkdown", "Detailed body\n\n~~~md\n- [ ] fenced\n~~~\n- [ ] \n- [ ] Real task"}});
  const std::string memo_id = memo["memo"]["id"];
  const fs::path md_out = dir.path / "memo.md";
  const json exp = core.call({{"op", "export_markdown"},
                              {"documentId", memo_id},
                              {"targetPath", md_out.string()}});
  EXPECT_GT(exp["size"].get<int64_t>(), 0);
  std::ifstream in(md_out);
  const std::string content((std::istreambuf_iterator<char>(in)),
                            std::istreambuf_iterator<char>());
  EXPECT_NE(content.find("Quick thought #idea"), std::string::npos);
  EXPECT_NE(content.find("Detailed body"), std::string::npos);

  // 2. Embedded tasks skips ~~~ fence and preserves ordinal across blank checkbox line!
  const json tasks = core.call({{"op", "harvest_embedded_tasks"}});
  ASSERT_EQ(tasks["items"].size(), 1u);
  EXPECT_EQ(tasks["items"][0]["title"], "Real task");
  EXPECT_EQ(tasks["items"][0]["taskIndex"], 1);

  // 3. EPUB annotation upsert accepts #RRGGBB hex string color and returns createdAt.
  const json doc = core.call({{"op", "create_document"}, {"title", "Book"}});
  const std::string doc_id = doc["document"]["id"];
  const json ann = core.call({{"op", "upsert_epub_annotation"},
                              {"documentId", doc_id},
                              {"chapterIndex", 0},
                              {"startOffset", 10},
                              {"endOffset", 25},
                              {"quoteExact", "highlighted text"},
                              {"color", "#FFE066"}});
  EXPECT_GT(ann["annotation"]["createdAt"].get<int64_t>(), 0);
  EXPECT_EQ(ann["annotation"]["color"].get<int64_t>(), 0xFFFFE066ll);

  const json listed = core.call({{"op", "list_epub_annotations"}, {"documentId", doc_id}});
  ASSERT_EQ(listed["items"].size(), 1u);
  EXPECT_EQ(listed["items"][0]["color"].get<int64_t>(), 0xFFFFE066ll);

  // 4. touch_document_opened & workspace_bootstrap honors sort + trashCount.
  const json doc2 = core.call({{"op", "create_document"}, {"title", "AAA First"}});
  const std::string doc2_id = doc2["document"]["id"];
  const json doc3 = core.call({{"op", "create_document"}, {"title", "Trashed Doc"}});
  core.call({{"op", "delete_document"}, {"id", doc3["document"]["id"].get<std::string>()}});
  const json touched = core.call({{"op", "touch_document_opened"}, {"id", doc2_id}});
  EXPECT_GT(touched["lastOpened"].get<int64_t>(), 0);
  const json boot = core.call({{"op", "workspace_bootstrap"}, {"sort", "title"}});
  EXPECT_EQ(boot["trashCount"], 1);
  ASSERT_GE(boot["documents"].size(), 2u);
  EXPECT_EQ(boot["documents"][0]["title"], "AAA First");
}

TEST(StorageVNext, PackageImportRollbackRemovesPublishedBlobs) {
  TempDir source_dir;
  TempDir import_dir;
  Core source_core(source_dir.path);
  Core import_core(import_dir.path);
  const json created = source_core.call(
      {{"op", "create_document"}, {"title", "Blob Package"}, {"kind", "paged"}});
  const std::string doc_id = created["document"]["id"];
  const std::string page_id = created["pages"][0]["id"];
  const json page = source_core.call(
      {{"op", "get_page"}, {"documentId", doc_id}, {"pageId", page_id}});
  const std::string layer_id = page["layers"][0]["id"];
  const fs::path img = source_dir.path / "asset.png";
  write_binary_file(img, png_top_red_bottom_blue());
  const std::string sha = source_core.call({{"op", "add_asset_file"},
                                            {"documentId", doc_id},
                                            {"sourcePath", img.string()},
                                            {"name", "asset.png"},
                                            {"mime", "image/png"}})
                              ["id"];
  const json asset_element{
      {"id", "rollback-image"},
      {"layerId", layer_id},
      {"index", 0},
      {"data",
       {{"id", "rollback-image"},
        {"type", "image"},
        {"x", 12.0},
        {"y", 18.0},
        {"w", 120.0},
        {"h", 90.0},
        {"assetId", sha}}}};
  source_core.call({{"op", "save_document"},
                    {"documentId", doc_id},
                    {"upsertElements", json::array({asset_element})}});
  const fs::path exported = source_dir.path / "export.meowo";
  source_core.call({{"op", "export_document"},
                    {"documentId", doc_id},
                    {"targetPath", exported.string()}});

  meowo::ZipReader reader;
  reader.open(exported);
  const meowo::ZipReadEntry* doc_entry = reader.find("document.json");
  const meowo::ZipReadEntry* strokes_entry = reader.find("strokes.mpt1");
  const meowo::ZipReadEntry* blob_entry = reader.find("blobs/" + sha);
  ASSERT_NE(doc_entry, nullptr);
  ASSERT_NE(strokes_entry, nullptr);
  ASSERT_NE(blob_entry, nullptr);
  json doc_json =
      json::parse(reader.read_entry_bytes(*doc_entry, 8ull * 1024ull * 1024ull));
  const std::string strokes_raw =
      reader.read_entry_bytes(*strokes_entry, 64ull * 1024ull * 1024ull);
  const std::string blob_raw =
      reader.read_entry_bytes(*blob_entry, 64ull * 1024ull * 1024ull);
  reader.close();

  doc_json["document"]["kind"] = "invalid_kind";
  const fs::path bad_pkg = source_dir.path / "rollback.meowo";
  meowo::ZipWriter writer;
  writer.open(bad_pkg, false);
  json entries = json::array();
  const auto record = [&](const meowo::ZipWriteEntryStats& st) {
    entries.push_back(json{{"name", st.name},
                           {"size", st.uncompressed_size},
                           {"sha256", st.sha256}});
  };
  record(writer.write_string("document.json", doc_json.dump(),
                             meowo::ZipCompression::kDeflate));
  record(writer.write_string("strokes.mpt1", strokes_raw,
                             meowo::ZipCompression::kDeflate));
  record(writer.write_string("blobs/" + sha, blob_raw,
                             meowo::ZipCompression::kDeflate));
  const json manifest{{"format", "meowo-doc-zip"},
                      {"version", 1},
                      {"schemaVersion", meowo::kWorkspaceSchemaVNext},
                      {"createdAt", 1},
                      {"entries", entries}};
  writer.write_string("manifest.json", manifest.dump(),
                      meowo::ZipCompression::kDeflate);
  writer.finish();

  EXPECT_CORE_ERROR(
      import_core.call(
          {{"op", "import_document"}, {"sourcePath", bad_pkg.string()}}),
      "invalid_document_format");
  const fs::path import_blob = import_dir.path / "blobs" / sha.substr(0, 2) / sha;
  EXPECT_FALSE(fs::exists(import_blob));
}

TEST(StorageVNext, PackageImportRepairsCorruptExistingBlob) {
  TempDir source_dir;
  TempDir import_dir;
  Core source_core(source_dir.path);
  Core import_core(import_dir.path);
  const json created = source_core.call(
      {{"op", "create_document"}, {"title", "Repair Blob"}, {"kind", "paged"}});
  const std::string doc_id = created["document"]["id"];
  const std::string page_id = created["pages"][0]["id"];
  const json page = source_core.call(
      {{"op", "get_page"}, {"documentId", doc_id}, {"pageId", page_id}});
  const std::string layer_id = page["layers"][0]["id"];
  const std::string img_bytes = png_top_red_bottom_blue();
  const fs::path img = source_dir.path / "repair.png";
  write_binary_file(img, img_bytes);
  const std::string sha = source_core.call({{"op", "add_asset_file"},
                                            {"documentId", doc_id},
                                            {"sourcePath", img.string()},
                                            {"name", "repair.png"},
                                            {"mime", "image/png"}})
                              ["id"];
  const json element{
      {"id", "repair-image"},
      {"layerId", layer_id},
      {"index", 0},
      {"data",
       {{"id", "repair-image"},
        {"type", "image"},
        {"x", 12.0},
        {"y", 18.0},
        {"w", 120.0},
        {"h", 90.0},
        {"assetId", sha}}}};
  source_core.call({{"op", "save_document"},
                    {"documentId", doc_id},
                    {"upsertElements", json::array({element})}});
  const fs::path package = source_dir.path / "repair.meowo";
  source_core.call({{"op", "export_document"},
                    {"documentId", doc_id},
                    {"targetPath", package.string()}});

  const fs::path target =
      import_dir.path / "blobs" / sha.substr(0, 2) / sha;
  fs::create_directories(target.parent_path());
  write_binary_file(target, std::string(img_bytes.size(), 'x'));
  const json imported = import_core.call(
      {{"op", "import_document"}, {"sourcePath", package.string()}});
  EXPECT_FALSE(imported.value("id", std::string()).empty());
  EXPECT_EQ(read_all_bytes(target), img_bytes);
}

TEST(StorageVNext, LegacyBookmarksSettingRejectsCrossDocumentIds) {
  TempDir dir;
  Core core(dir.path);
  const json a = core.call(
      {{"op", "create_document"}, {"title", "Bookmark A"}, {"kind", "paged"}});
  const json b = core.call(
      {{"op", "create_document"}, {"title", "Bookmark B"}, {"kind", "paged"}});
  const std::string a_id = a["document"]["id"];
  const std::string a_page = a["pages"][0]["id"];
  const std::string b_id = b["document"]["id"];
  const std::string b_page = b["pages"][0]["id"];
  const std::string key_b = "bookmarks." + b_id;
  const json seed = {{"v", 1},
                     {"marks", json::array({json{
                          {"id", "bm-owner"}, {"p", b_page}, {"label", "B"}}})}};
  core.call({{"op", "set_setting"}, {"key", key_b}, {"value", seed.dump()}});
  const json steal = json::array({json{
      {"id", "bm-owner"}, {"p", a_page}, {"label", "steal"}}});
  EXPECT_CORE_ERROR(
      core.call({{"op", "set_setting"}, {"key", "bookmarks." + a_id},
                 {"value", steal.dump()}}),
      "bad_request");
  const json kept = core.call({{"op", "get_setting"}, {"key", key_b}});
  EXPECT_NE(kept["value"].get<std::string>().find("\"B\""),
            std::string::npos);
  EXPECT_EQ(kept["value"].get<std::string>().find("steal"), std::string::npos);
}

TEST(StorageVNext, SyncEngineHardensFoldersTombstonesAttachmentsAndRollback) {
  TempDir dir_a;
  TempDir dir_b;
  Core dev_a(dir_a.path);
  Core dev_b(dir_b.path);

  // 1. Out-of-order folder parent/child sync (rename parent so child has lower
  //    local_seq than parent).
  const json parent =
      dev_a.call({{"op", "create_folder"}, {"name", "Parent"}});
  const std::string parent_id = parent["id"];
  const json child = dev_a.call(
      {{"op", "create_folder"}, {"name", "Child"}, {"parentId", parent_id}});
  const std::string child_id = child["id"];
  dev_a.call(
      {{"op", "rename_folder"}, {"id", parent_id}, {"name", "Parent 2"}});

  // Also seed a todo list + todo item referencing it (covers listId UAF fix).
  const json list = dev_a.call({{"op", "create_todo_list"},
                                {"name", "Work"},
                                {"color", 4294198070LL}});
  const std::string list_id = list["list"]["id"];
  const json item = dev_a.call(
      {{"op", "create_todo_item"}, {"title", "Ship fix"}, {"listId", list_id}});
  const std::string todo_id = item["item"]["id"];

  // Seed a memo with attachment A1 and tag #keep.
  const fs::path f1 = dir_a.path / "a1.bin";
  const fs::path f2 = dir_a.path / "a2.bin";
  write_binary_file(f1, "attachment-one-payload");
  write_binary_file(f2, "attachment-two-payload");
  const std::string sha1 = dev_a.call({{"op", "add_asset_file"},
                                       {"sourcePath", f1.string()},
                                       {"name", "a1.bin"},
                                       {"mime", "application/octet-stream"}})["id"];
  const std::string sha2 = dev_a.call({{"op", "add_asset_file"},
                                       {"sourcePath", f2.string()},
                                       {"name", "a2.bin"},
                                       {"mime", "application/octet-stream"}})["id"];
  const json memo = dev_a.call(
      {{"op", "create_memo"},
       {"basicMarkdown", "Same text #keep"},
       {"basicAssets", json::array({json{{"assetId", sha1},
                                         {"name", "a1.bin"},
                                         {"mime", "application/octet-stream"},
                                         {"size", 22},
                                         {"isImage", false}}})}});
  const std::string memo_id = memo["memo"]["id"];

  const json init_delta =
      dev_a.call({{"op", "sync_pack_delta"}, {"sinceLocalSeq", 0}});
  const int64_t a_seq1 = init_delta["toSeq"].get<int64_t>();
  dev_b.call({{"op", "sync_apply_delta"}, {"delta", init_delta}});

  // Verify out-of-order folder parent linkage and todo listId survived cleanly.
  const json b_folders = dev_b.call({{"op", "list_folders"}});
  bool found_child = false;
  for (const auto& f : b_folders["items"]) {
    if (f["id"] == child_id) {
      found_child = true;
      EXPECT_EQ(f["parentId"], parent_id);
    }
  }
  EXPECT_TRUE(found_child);
  const json b_todos =
      dev_b.call({{"op", "list_todo_items"}, {"listId", list_id}});
  ASSERT_EQ(b_todos["items"].size(), 1u);
  EXPECT_EQ(b_todos["items"][0]["id"], todo_id);
  EXPECT_EQ(b_todos["items"][0]["listId"], list_id);

  // 2. Attachment-only offline conflict: same text on A & B, different
  //    attachments -> creates a conflict copy preserving the losing attachment.
  const int64_t b_seq1 =
      dev_b.call({{"op", "sync_status"}})["localSeq"].get<int64_t>();
  dev_a.call(
      {{"op", "update_memo"},
       {"id", memo_id},
       {"basicMarkdown", "Same text #keep"},
       {"basicAssets", json::array({json{{"assetId", sha2},
                                         {"name", "a2.bin"},
                                         {"mime", "application/octet-stream"},
                                         {"size", 22},
                                         {"isImage", false}}})}});
  // Touch B with same text and original attachment removed.
  dev_b.call({{"op", "update_memo"},
              {"id", memo_id},
              {"basicMarkdown", "Same text #keep"},
              {"basicAssets", json::array()}});
  const json delta_a2 =
      dev_a.call({{"op", "sync_pack_delta"}, {"sinceLocalSeq", a_seq1}});
  const json apply_attach = dev_b.call({{"op", "sync_apply_delta"},
                                        {"delta", delta_a2},
                                        {"lastSyncedLocalSeq", b_seq1}});
  EXPECT_EQ(apply_attach["conflictCopies"], 1);

  // 3. Tombstone must NOT spawn a live conflict copy when one side deletes the
  //    memo while the other side pins it.
  const fs::path f3 = dir_a.path / "a3.bin";
  write_binary_file(f3, "attachment-three-payload");
  const std::string sha3 = dev_a.call({{"op", "add_asset_file"},
                                       {"sourcePath", f3.string()},
                                       {"name", "a3.bin"},
                                       {"mime", "application/octet-stream"}})["id"];
  const json memo_del = dev_a.call(
      {{"op", "create_memo"},
       {"basicMarkdown", "Delete me #vanish"},
       {"basicAssets", json::array({json{{"assetId", sha3},
                                         {"name", "a3.bin"},
                                         {"mime", "application/octet-stream"},
                                         {"size", 24},
                                         {"isImage", false}}})}});
  const std::string del_id = memo_del["memo"]["id"];
  const json d_seed = dev_a.call(
      {{"op", "sync_pack_delta"}, {"sinceLocalSeq", delta_a2["toSeq"]}});
  const int64_t a_seq2 = d_seed["toSeq"].get<int64_t>();
  dev_b.call({{"op", "sync_apply_delta"}, {"delta", d_seed}});
  const int64_t b_seq2 =
      dev_b.call({{"op", "sync_status"}})["localSeq"].get<int64_t>();

  dev_a.call({{"op", "update_memo"}, {"id", del_id}, {"pinned", true}});
  dev_b.call({{"op", "delete_memo"}, {"id", del_id}});
  const json delta_b_del =
      dev_b.call({{"op", "sync_pack_delta"}, {"sinceLocalSeq", b_seq2}});
  const json apply_del = dev_a.call({{"op", "sync_apply_delta"},
                                     {"delta", delta_b_del},
                                     {"lastSyncedLocalSeq", a_seq2}});
  EXPECT_EQ(apply_del["conflictCopies"], 0);
  // Deleting on remote must also clear memo_tags so #vanish disappears.
  const json tags_a = dev_a.call({{"op", "list_memo_tags"}});
  for (const auto& t : tags_a["tags"]) {
    EXPECT_NE(t["tag"], "vanish");
  }

  // 4. Failed sync_apply_delta must not advance in-memory HLC.
  const std::string hlc_before = dev_a.call({{"op", "sync_status"}})["hlc"];
  json bad_delta = {
      {"hlc", "9999999999999-ffff-future"},
      {"memoAttachments", json::array({json{{"memoId", ""}, {"slot", "bad"}}})},
      {"memos", json::array({json{{"id", "m1"}, {"hlc", "9999999999999-ffff-future"}}})},
  };
  EXPECT_CORE_ERROR(
      dev_a.call({{"op", "sync_apply_delta"}, {"delta", bad_delta}}),
      "bad_request");
  EXPECT_EQ(dev_a.call({{"op", "sync_status"}})["hlc"], hlc_before);
}

TEST(StorageVNext, VaultRestoreRejectsForeignKeyViolations) {
  TempDir dir;
  TempDir ext;
  Core core(dir.path);
  core.call({{"op", "create_document"}, {"title", "Keep Me"}, {"kind", "paged"}});

  const fs::path vault_path = ext.path / "good.meowo-vault";
  core.call({{"op", "export_workspace_backup"},
             {"targetPath", vault_path.string()}});

  // Extract workspace.sqlite + manifest.json from vault, inject dangling FK.
  meowo::ZipReader reader;
  reader.open(vault_path);
  const meowo::ZipReadEntry* db_entry = reader.find("workspace.sqlite");
  const meowo::ZipReadEntry* mf_entry = reader.find("manifest.json");
  ASSERT_NE(db_entry, nullptr);
  ASSERT_NE(mf_entry, nullptr);
  const fs::path tmp_db = ext.path / "tampered.sqlite";
  {
    std::string db_bytes =
        reader.read_entry_bytes(*db_entry, 64ull * 1024ull * 1024ull);
    write_binary_file(tmp_db, db_bytes);
  }
  json manifest =
      json::parse(reader.read_entry_bytes(*mf_entry, 8ull * 1024ull * 1024ull));
  reader.close();

  sqlite3* raw_db = nullptr;
  ASSERT_EQ(sqlite3_open(tmp_db.string().c_str(), &raw_db), SQLITE_OK);
  char* errmsg = nullptr;
  const char* sql =
      "PRAGMA foreign_keys = OFF;"
      "INSERT INTO pages(id, document_id, sort_key, page_index, width, height, "
      "background, is_note_page, source_index, margin_json, title, updated_at, "
      "hlc, local_seq, deleted_at) "
      "VALUES('orphan-p1', 'missing-doc-id', 'a00000', 0, 595.0, 842.0, "
      "'blank', 1, NULL, '{}', '', 1, '0000000000001-0000-dev', 1, NULL);";
  ASSERT_EQ(sqlite3_exec(raw_db, sql, nullptr, nullptr, &errmsg), SQLITE_OK)
      << (errmsg ? errmsg : "");
  sqlite3_close(raw_db);

  const fs::path bad_vault = ext.path / "bad_fk.meowo-vault";
  meowo::ZipWriter writer;
  writer.open(bad_vault, false);
  const std::string bad_db_bytes = read_all_bytes(tmp_db);
  const auto db_stats = writer.write_string("workspace.sqlite", bad_db_bytes,
                                            meowo::ZipCompression::kDeflate);
  for (auto& entry : manifest["entries"]) {
    if (entry["name"] == "workspace.sqlite") {
      entry["size"] = db_stats.uncompressed_size;
      entry["sha256"] = db_stats.sha256;
    }
  }
  writer.write_string("manifest.json", manifest.dump(),
                      meowo::ZipCompression::kDeflate);
  writer.finish();

  EXPECT_CORE_ERROR(
      core.call({{"op", "restore_workspace_backup"},
                 {"sourcePath", bad_vault.string()}}),
      "invalid_backup");

  const json docs = core.call({{"op", "list_documents"}});
  ASSERT_EQ(docs["items"].size(), 1u);
  EXPECT_EQ(docs["items"][0]["title"], "Keep Me");
}

TEST(StorageVNext, BlobDedupPreservesSpecificKindAndMime) {
  TempDir dir;
  Core core(dir.path);
  const json created =
      core.call({{"op", "create_document"}, {"title", "Dedup"}, {"kind", "paged"}});
  const std::string doc_id = created["document"]["id"];

  const auto img_bytes = png_top_red_bottom_blue();
  const fs::path img_path = dir.path / "pic.png";
  write_binary_file(img_path, img_bytes);
  const json first = core.call({{"op", "add_asset_file"},
                                {"documentId", doc_id},
                                {"sourcePath", img_path.string()},
                                {"name", "pic.png"},
                                {"mime", "image/png"},
                                {"kind", "image"}});
  const std::string sha = first["id"];

  // Re-add identical bytes as generic attachment/octet-stream.
  const fs::path bin_path = dir.path / "copy.bin";
  write_binary_file(bin_path, img_bytes);
  core.call({{"op", "add_asset_file"},
             {"documentId", doc_id},
             {"sourcePath", bin_path.string()},
             {"name", "copy.bin"},
             {"mime", "application/octet-stream"},
             {"kind", "attachment"}});

  const json info = core.call({{"op", "asset_info"}, {"assetId", sha}});
  EXPECT_EQ(info["mime"], "image/png");
  EXPECT_EQ(info["kind"], "image");
}

TEST(StorageVNext, PackageImportRejectsBlobOmittedFromManifestEvenIfPresentLocally) {
  TempDir source_dir;
  TempDir import_dir;
  Core source_core(source_dir.path);
  Core import_core(import_dir.path);

  const json created = source_core.call(
      {{"op", "create_document"}, {"title", "Unlisted Blob"}, {"kind", "paged"}});
  const std::string doc_id = created["document"]["id"];
  const json page = source_core.call(
      {{"op", "get_page"}, {"documentId", doc_id}, {"pageIndex", 0}});
  const std::string layer_id = page["layers"][0]["id"];

  const auto img_bytes = png_top_red_bottom_blue();
  const fs::path img_path = source_dir.path / "pic.png";
  write_binary_file(img_path, img_bytes);
  const std::string sha = source_core.call({{"op", "add_asset_file"},
                                            {"documentId", doc_id},
                                            {"sourcePath", img_path.string()},
                                            {"name", "pic.png"},
                                            {"mime", "image/png"},
                                            {"kind", "image"}})["id"];
  source_core.call({{"op", "save_document"},
                    {"documentId", doc_id},
                    {"upsertElements",
                     json::array({json{{"id", "img-1"},
                                       {"layerId", layer_id},
                                       {"index", 0},
                                       {"data",
                                        {{"id", "img-1"},
                                         {"type", "image"},
                                         {"x", 10.0},
                                         {"y", 10.0},
                                         {"w", 100.0},
                                         {"h", 80.0},
                                         {"assetId", sha}}}}})}});
  const fs::path exported = source_dir.path / "orig.meowo";
  source_core.call({{"op", "export_document"},
                    {"documentId", doc_id},
                    {"targetPath", exported.string()}});

  // Strip the blob from document.json["blobs"] while placing the raw file on
  // disk in import_dir/blobs/<xx>/<sha>.
  meowo::ZipReader reader;
  reader.open(exported);
  const meowo::ZipReadEntry* doc_entry = reader.find("document.json");
  const meowo::ZipReadEntry* strokes_entry = reader.find("strokes.mpt1");
  ASSERT_NE(doc_entry, nullptr);
  ASSERT_NE(strokes_entry, nullptr);
  json doc_json =
      json::parse(reader.read_entry_bytes(*doc_entry, 8ull * 1024ull * 1024ull));
  const std::string strokes_raw =
      reader.read_entry_bytes(*strokes_entry, 64ull * 1024ull * 1024ull);
  reader.close();

  doc_json["blobs"] = json::object();
  const fs::path pkg = source_dir.path / "omitted_blob.meowo";
  meowo::ZipWriter writer;
  writer.open(pkg, false);
  json entries = json::array();
  const auto record = [&](const meowo::ZipWriteEntryStats& st) {
    entries.push_back(json{{"name", st.name},
                           {"size", st.uncompressed_size},
                           {"sha256", st.sha256}});
  };
  record(writer.write_string("document.json", doc_json.dump(),
                             meowo::ZipCompression::kDeflate));
  record(writer.write_string("strokes.mpt1", strokes_raw,
                             meowo::ZipCompression::kDeflate));
  const json manifest{{"format", "meowo-doc-zip"},
                      {"version", 1},
                      {"schemaVersion", meowo::kWorkspaceSchemaVNext},
                      {"createdAt", 1},
                      {"entries", entries}};
  writer.write_string("manifest.json", manifest.dump(),
                      meowo::ZipCompression::kDeflate);
  writer.finish();

  const fs::path local_blob = import_dir.path / "blobs" / sha.substr(0, 2) / sha;
  fs::create_directories(local_blob.parent_path());
  write_binary_file(local_blob, img_bytes);

  EXPECT_CORE_ERROR(
      import_core.call({{"op", "import_document"}, {"sourcePath", pkg.string()}}),
      "invalid_document_format");
}

TEST(StorageVNext, P3RemoteOutlineAttachmentFencesAndPackageValidation) {
  // 1. Remote outline attachment link registers as kind="attachment", not "image".
  TempDir dir_a;
  TempDir dir_b;
  Core dev_a(dir_a.path);
  Core dev_b(dir_b.path);

  const std::string sha(64, 'c');
  const json outline_doc = dev_a.call(
      {{"op", "create_document"}, {"title", "KB"}, {"kind", "outline"}});
  const std::string odoc_id = outline_doc["document"]["id"];
  const json created_page = dev_a.call(
      {{"op", "create_outline_page"},
       {"documentId", odoc_id},
       {"title", "AttachPage"},
       {"contentMarkdown",
        "[attachment:doc.pdf](meowo-blob://" + sha + ")"}});
  const json delta =
      dev_a.call({{"op", "sync_pack_delta"}, {"sinceLocalSeq", 0}});
  dev_b.call({{"op", "sync_apply_delta"}, {"delta", delta}});

  const json b_info = dev_b.call({{"op", "asset_info"}, {"assetId", sha}});
  EXPECT_EQ(b_info["kind"], "attachment");

  // 2. extract_wikilink_targets ignores [[link]] inside indented fences and
  //    does not prematurely close on ```not-a-close.
  const auto links = meowo::extract_wikilink_targets(
      "  ```md\n"
      "```not-a-close\n"
      "[[HiddenInFence]]\n"
      "  ```\n"
      "[[VisibleAfterFence]]\n");
  ASSERT_EQ(links.size(), 1u);
  EXPECT_EQ(links[0], "visibleafterfence");

  // 3. import_document rejects invalid bookFormat and non-object layer entries.
  const json paged = dev_a.call(
      {{"op", "create_document"}, {"title", "PkgValidate"}, {"kind", "paged"}});
  const std::string pdoc_id = paged["document"]["id"];
  const fs::path good_pkg = dir_a.path / "good.meowo";
  dev_a.call({{"op", "export_document"},
              {"documentId", pdoc_id},
              {"targetPath", good_pkg.string()}});
  meowo::ZipReader reader;
  reader.open(good_pkg);
  const json doc_json = json::parse(
      reader.read_entry_bytes(*reader.find("document.json"), 8ull << 20));
  const std::string strokes_raw =
      reader.read_entry_bytes(*reader.find("strokes.mpt1"), 64ull << 20);
  reader.close();

  auto write_pkg = [&](const fs::path& dest, const json& dj) {
    meowo::ZipWriter writer;
    writer.open(dest, false);
    json entries = json::array();
    const auto rec = [&](const meowo::ZipWriteEntryStats& st) {
      entries.push_back(json{{"name", st.name},
                             {"size", st.uncompressed_size},
                             {"sha256", st.sha256}});
    };
    rec(writer.write_string("document.json", dj.dump(),
                            meowo::ZipCompression::kDeflate));
    rec(writer.write_string("strokes.mpt1", strokes_raw,
                            meowo::ZipCompression::kDeflate));
    const json manifest{{"format", "meowo-doc-zip"},
                        {"version", 1},
                        {"schemaVersion", meowo::kWorkspaceSchemaVNext},
                        {"createdAt", 1},
                        {"entries", entries}};
    writer.write_string("manifest.json", manifest.dump(),
                        meowo::ZipCompression::kDeflate);
    writer.finish();
  };

  json bad_fmt = doc_json;
  bad_fmt["document"]["bookFormat"] = "mobi";
  const fs::path bad_fmt_pkg = dir_a.path / "bad_fmt.meowo";
  write_pkg(bad_fmt_pkg, bad_fmt);
  EXPECT_CORE_ERROR(
      dev_b.call({{"op", "import_document"}, {"sourcePath", bad_fmt_pkg.string()}}),
      "invalid_document_format");

  json bad_layer = doc_json;
  bad_layer["pages"][0]["layers"] = json::array({"not-an-object"});
  const fs::path bad_layer_pkg = dir_a.path / "bad_layer.meowo";
  write_pkg(bad_layer_pkg, bad_layer);
  EXPECT_CORE_ERROR(
      dev_b.call({{"op", "import_document"}, {"sourcePath", bad_layer_pkg.string()}}),
      "invalid_document_format");

  (void)created_page;
}

TEST(StorageVNext, Wave4SyncSeqFtsMapOptimizeGracePublishAndStrokeKeys) {
  TempDir dir;
  TempDir ext_dir;
  Core primary(dir.path);

  // 1. Live optimize_workspace retains freshly staged unreferenced blobs inside
  //    the 5-minute grace window so concurrent uploads are never deleted.
  const fs::path src_blob = ext_dir.path / "fresh.txt";
  write_binary_file(src_blob, "fresh unreferenced upload");
  const json added = primary.call({{"op", "add_asset_file"},
                                   {"sourcePath", src_blob.string()},
                                   {"name", "fresh.txt"},
                                   {"mime", "text/plain"}});
  const std::string fresh_sha = added["sha256"];
  const json opt = primary.call({{"op", "optimize_workspace"}});
  EXPECT_EQ(opt["ok"], true);
  EXPECT_EQ(primary.call({{"op", "asset_info"}, {"assetId", fresh_sha}})["id"],
            fresh_sha);

  // 2. publish_temp_file op enforces overwrite=false, succeeds on overwrite=true,
  //    and rejects workspace-internal target paths.
  const fs::path tmp_export = ext_dir.path / "export.tmp";
  const fs::path dst_export = ext_dir.path / "export.png";
  write_binary_file(tmp_export, "png-v1");
  primary.call({{"op", "publish_temp_file"},
                {"tempPath", tmp_export.string()},
                {"targetPath", dst_export.string()},
                {"overwrite", false}});
  write_binary_file(tmp_export, "png-v2");
  EXPECT_CORE_ERROR(primary.call({{"op", "publish_temp_file"},
                                  {"tempPath", tmp_export.string()},
                                  {"targetPath", dst_export.string()},
                                  {"overwrite", false}}),
                    "target_exists");
  primary.call({{"op", "publish_temp_file"},
                {"tempPath", tmp_export.string()},
                {"targetPath", dst_export.string()},
                {"overwrite", true}});
  write_binary_file(tmp_export, "png-v3");
  EXPECT_CORE_ERROR(
      primary.call({{"op", "publish_temp_file"},
                    {"tempPath", tmp_export.string()},
                    {"targetPath", (dir.path / "blobs" / "evil.png").string()},
                    {"overwrite", true}}),
      "invalid_path");

  // 3. Multi-handle next_local_seq monotonicity: mutations across two writable
  //    handles (main + non-locking worker) must advance localSeq strictly.
  const json doc_res = primary.call({{"op", "create_document"},
                                     {"title", "Wave4Doc"},
                                     {"kind", "paged"}});
  const std::string doc_id = doc_res["document"]["id"];
  const int64_t seq_before = primary.call({{"op", "sync_status"}})["localSeq"];
  {
    meowo::Workspace secondary(dir.path, /*take_lock=*/false);
    secondary.invoke(
        json{{"op", "create_memo"}, {"basicMarkdown", "from secondary"}});
    const int64_t seq_after_sec =
        secondary.invoke(json{{"op", "sync_status"}})["localSeq"];
    EXPECT_GT(seq_after_sec, seq_before);
    // Primary reads live local_meta even without restarting.
    EXPECT_GE(primary.call({{"op", "sync_status"}})["localSeq"].get<int64_t>(),
              seq_after_sec);
    EXPECT_GE(
        primary.call({{"op", "workspace_info"}})["localSeq"].get<int64_t>(),
        seq_after_sec);
    primary.call({{"op", "create_memo"}, {"basicMarkdown", "from primary"}});
    EXPECT_GT(primary.call({{"op", "sync_status"}})["localSeq"].get<int64_t>(),
              seq_after_sec);
  }

  // 4. Stroke metadata JSON key escaping (quote / backslash keys) survives
  //    save_document -> get_page cleanly.
  const json page0 = primary.call(
      {{"op", "get_page"}, {"documentId", doc_id}, {"pageIndex", 0}});
  const std::string layer_id = page0["layers"][0]["id"];
  primary.call({{"op", "save_document"},
                {"documentId", doc_id},
                {"upsertElements",
                 json::array({{{"id", "esc-stroke"},
                               {"layerId", layer_id},
                               {"index", 0},
                               {"data",
                                {{"id", "esc-stroke"},
                                 {"type", "stroke"},
                                 {"color", "#112233"},
                                 {"width", 2.0},
                                 {"opacity", 1.0},
                                 {"highlighter", false},
                                 {"weird\"key\\x", "ok"},
                                 {"points", {{1.0, 2.0, 0.5}}}}}}})}});
  const json reloaded = primary.call(
      {{"op", "get_page"}, {"documentId", doc_id}, {"pageIndex", 0}});
  ASSERT_EQ(reloaded["layers"][0]["elements"].size(), 1u);
  EXPECT_EQ(reloaded["layers"][0]["elements"][0]["weird\"key\\x"], "ok");

  // 5. search_fts_map keeps FTS5 search accurate across upsert/delete.
  const json m_res = primary.call(
      {{"op", "create_memo"}, {"basicMarkdown", "FindableZebraToken"}});
  const std::string memo_id = m_res["memo"]["id"];
  EXPECT_GE(primary.call({{"op", "list_memos"},
                          {"query", "FindableZebraToken"}})["memos"]
                .size(),
            1u);
  primary.call({{"op", "update_memo"},
                {"id", memo_id},
                {"basicMarkdown", "UpdatedHippoToken"}});
  EXPECT_EQ(primary.call({{"op", "list_memos"},
                          {"query", "FindableZebraToken"}})["memos"]
                .size(),
            0u);
  EXPECT_EQ(primary.call({{"op", "list_memos"},
                          {"query", "UpdatedHippoToken"}})["memos"]
                .size(),
            1u);
  primary.call({{"op", "delete_memo"}, {"id", memo_id}});
  EXPECT_EQ(primary.call({{"op", "list_memos"},
                          {"query", "UpdatedHippoToken"}})["memos"]
                .size(),
            0u);

  // 6. Verify search_fts_map table exists and matches active search_fts rows.
  meowo::Database db =
      meowo::Database::open_readonly(dir.path / "workspace.sqlite");
  meowo::Statement fts_cnt(db, "SELECT COUNT(*) FROM search_fts;");
  ASSERT_TRUE(fts_cnt.step_row());
  meowo::Statement map_cnt(db, "SELECT COUNT(*) FROM search_fts_map;");
  ASSERT_TRUE(map_cnt.step_row());
  EXPECT_EQ(fts_cnt.column_int64(0), map_cnt.column_int64(0));
}

TEST(StorageVNext, Round2FtsMapOutlineTrashPublishReadOnlyAndMemoCurrencyTag) {
  TempDir dir;
  TempDir external;
  Core core(dir.path);

  // 1. Create outline doc + page, trash it, create a memo (reusing any freed
  //    FTS rowid), restore & purge outline doc, verify memo stays searchable
  //    and search_fts_map matches search_fts exactly.
  const auto doc = core.call({{"op", "create_document"},
                              {"title", "Outline Doc"},
                              {"kind", "outline"}});
  const std::string doc_id = doc["document"]["id"].get<std::string>();
  core.call({{"op", "create_outline_page"},
             {"documentId", doc_id},
             {"title", "AlphaPage"},
             {"contentMarkdown", "UniqueOutlineToken999"}});
  core.call({{"op", "delete_document"}, {"id", doc_id}});
  const auto memo = core.call(
      {{"op", "create_memo"},
       {"basicMarkdown", "Spent $5 on coffee #life UniqueMemoToken888"}});
  const std::string memo_id = memo["memo"]["id"].get<std::string>();
  bool found_life_tag = false;
  for (const auto& t : memo["memo"]["tags"]) {
    if (t.get<std::string>() == "life") found_life_tag = true;
  }
  EXPECT_TRUE(found_life_tag);

  core.call({{"op", "restore_document"}, {"id", doc_id}});
  core.call({{"op", "delete_document"}, {"id", doc_id}});
  core.call({{"op", "purge_document"}, {"id", doc_id}});

  const auto memo_hits = core.call(
      {{"op", "list_memos"}, {"query", "UniqueMemoToken888"}})["memos"];
  ASSERT_EQ(memo_hits.size(), 1u);
  EXPECT_EQ(memo_hits[0]["id"].get<std::string>(), memo_id);

  {
    meowo::Database db =
        meowo::Database::open_readonly(dir.path / "workspace.sqlite");
    meowo::Statement fts_cnt(db, "SELECT COUNT(*) FROM search_fts;");
    ASSERT_TRUE(fts_cnt.step_row());
    meowo::Statement map_cnt(db, "SELECT COUNT(*) FROM search_fts_map;");
    ASSERT_TRUE(map_cnt.step_row());
    EXPECT_EQ(fts_cnt.column_int64(0), map_cnt.column_int64(0));
  }

  // 2. publish_temp_file is allowed on a read-only workspace, rejects a
  //    workspace-internal tempPath, and rejects a symlink tempPath.
  const auto src_tmp = external.path / "export.tmp";
  const auto dst_out = external.path / "export.png";
  write_binary_file(src_tmp, "PNGDATA");

  meowo::Workspace ro(dir.path, /*take_lock=*/false, /*force_read_only=*/true);
  EXPECT_THROW(
      ro.invoke({{"op", "publish_temp_file"},
                 {"tempPath", (dir.path / "blobs" / "evil.tmp").string()},
                 {"targetPath", dst_out.string()},
                 {"overwrite", false}}),
      meowo::CoreError);

  const auto sym_tmp = external.path / "sym.tmp";
  std::error_code ec;
  std::filesystem::create_symlink(src_tmp, sym_tmp, ec);
  if (!ec) {
    EXPECT_THROW(ro.invoke({{"op", "publish_temp_file"},
                            {"tempPath", sym_tmp.string()},
                            {"targetPath", dst_out.string()},
                            {"overwrite", false}}),
                 meowo::CoreError);
  }

  const auto pub = ro.invoke({{"op", "publish_temp_file"},
                              {"tempPath", src_tmp.string()},
                              {"targetPath", dst_out.string()},
                              {"overwrite", false}});
  EXPECT_TRUE(pub.value("ok", false));
  {
    std::ifstream ifs(dst_out, std::ios::binary);
    const std::string got((std::istreambuf_iterator<char>(ifs)),
                          std::istreambuf_iterator<char>());
    EXPECT_EQ(got, "PNGDATA");
  }

  // 3. Cross-layer move out of untouched prev_lid followed by append on
  //    prev_lid must NOT bypass contiguity check.
  const auto note = core.call({{"op", "create_document"},
                               {"title", "Layers"},
                               {"kind", "paged"}});
  const std::string nid = note["document"]["id"].get<std::string>();
  const auto page0 = core.call(
      {{"op", "get_page"}, {"documentId", nid}, {"pageIndex", 0}});
  const std::string page_id = page0["id"].get<std::string>();
  const std::string layer1 = page0["layers"][0]["id"].get<std::string>();
  const std::string layer2 = "layer-second-move";
  const std::string e0 = "elem-move-0";
  const std::string e1 = "elem-move-1";
  const std::string e2 = "elem-move-2";
  core.call({{"op", "save_document"},
             {"documentId", nid},
             {"upsertLayers", json::array({{{"id", layer2},
                                            {"pageId", page_id},
                                            {"index", 1},
                                            {"name", "L2"},
                                            {"visible", true},
                                            {"locked", false},
                                            {"opacity", 1.0}}})},
             {"upsertElements",
              json::array({{{"id", e0},
                            {"layerId", layer1},
                            {"index", 0},
                            {"data", {{"id", e0}, {"type", "text"}, {"x", 0}, {"y", 0}, {"w", 100}, {"h", 20}, {"markdown", "a"}}}},
                           {{"id", e1},
                            {"layerId", layer1},
                            {"index", 1},
                            {"data", {{"id", e1}, {"type", "text"}, {"x", 0}, {"y", 20}, {"w", 100}, {"h", 20}, {"markdown", "b"}}}}})}});
  // Move e0 out of layer1 (not yet in layer_cache) into layer2, and append e2
  // at index 2 on layer1 (leaving gap at index 0 -> must throw invalid_order!).
  EXPECT_THROW(
      core.call({{"op", "save_document"},
                 {"documentId", nid},
                 {"upsertElements",
                  json::array({{{"id", e0},
                                {"layerId", layer2},
                                {"index", 0},
                                {"data", {{"id", e0}, {"type", "text"}, {"x", 0}, {"y", 0}, {"w", 100}, {"h", 20}, {"markdown", "a"}}}},
                               {{"id", e2},
                                {"layerId", layer1},
                                {"index", 2},
                                {"data", {{"id", e2}, {"type", "text"}, {"x", 0}, {"y", 40}, {"w", 100}, {"h", 20}, {"markdown", "c"}}}}})}}),
      std::runtime_error);
}

TEST(StorageVNext, Round2BookNotePageFullScanSearchAndEpubReflowRgba) {
  TempDir dir;
  TempDir ext;
  Core core(dir.path);

  // 1. A PDF book with an inserted note page must still succeed on full-scan
  //    search_book_text (query with whitespace forces full-scan).
  const fs::path pdf_path = ext.path / "with-note.pdf";
  write_vector_pdf(pdf_path);
  const json book = core.call({{"op", "import_book"},
                               {"sourcePath", pdf_path.string()},
                               {"title", "PDF With Note"}});
  const std::string book_id = book["id"];
  const int orig_pages = book["pages"].get<int>();
  core.call({{"op", "save_document"},
             {"documentId", book_id},
             {"upsertPages",
              json::array({{{"id", "note-page-1"},
                             {"index", orig_pages},
                             {"width", 595.276},
                             {"height", 841.89},
                             {"background", "blank"},
                             {"isNotePage", true}}})},
             {"upsertLayers",
              json::array({{{"id", "note-layer-1"},
                             {"pageId", "note-page-1"},
                             {"index", 0},
                             {"name", "Layer 1"},
                             {"visible", true},
                             {"locked", false},
                             {"opacity", 1.0}}})}});
  // Must NOT throw page_reader_failed!
  const json search_res = core.call({{"op", "search_book_text"},
                                     {"documentId", book_id},
                                     {"query", "nonexistent phrase"},
                                     {"mode", "vector"}});
  EXPECT_TRUE(search_res.contains("matches"));

  // 2. meowo_render_epub_reflow_rgba renders reflowed EPUB pages at custom
  //    (width, height, fontSize), including pages beyond fixed A4 count.
  const fs::path epub_path(fixture_path("sample.epub"));
  if (!fs::exists(epub_path)) return;
  const json epub = core.call({{"op", "import_book"},
                               {"sourcePath", epub_path.string()},
                               {"title", "Reflow RGBA EPUB"}});
  const std::string epub_id = epub["id"];
  const json reflow = core.call({{"op", "get_epub_reflow_page"},
                                 {"documentId", epub_id},
                                 {"pageIndex", 0},
                                 {"width", 260.0},
                                 {"height", 340.0},
                                 {"fontSize", 24.0}});
  const int reflow_count = reflow["pageCount"].get<int>();
  ASSERT_GT(reflow_count, 0);
  const int last_reflow_idx = reflow_count - 1;
  int32_t w = 0, h = 0, stride = 0;
  char* err = nullptr;
  uint8_t* px = meowo_render_epub_reflow_rgba(
      core.handle(), epub_id.c_str(), last_reflow_idx, 260.0, 340.0, 24.0, 1.0,
      &w, &h, &stride, &err);
  if (err) {
    const std::string emsg(err);
    meowo_free(err);
    FAIL() << "meowo_render_epub_reflow_rgba failed: " << emsg;
  }
  ASSERT_NE(px, nullptr);
  EXPECT_NEAR(w, 260, 2);
  EXPECT_NEAR(h, 340, 2);
  EXPECT_GE(stride, w * 4);
  meowo_buffer_free(px);
}
