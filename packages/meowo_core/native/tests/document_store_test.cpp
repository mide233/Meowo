#include "helpers.h"

#include <sqlite3.h>

using namespace meowo_test;

namespace {

json create_paged(Core& core, const std::string& title = "Doc") {
  return core.call({{"op", "create_document"}, {"title", title}, {"kind", "paged"}});
}

void exec_doc_sql(const fs::path& db_path, const std::string& sql) {
  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open(db_path.string().c_str(), &db), SQLITE_OK);
  char* error = nullptr;
  const int rc = sqlite3_exec(db, sql.c_str(), nullptr, nullptr, &error);
  const std::string message = error ? error : "";
  sqlite3_free(error);
  sqlite3_close(db);
  ASSERT_EQ(rc, SQLITE_OK) << message;
}

}  // namespace

TEST(DocumentStore, SavesElementBatchAndUpdatesMetadata) {
  TempDir temp;
  Core core(temp.path);
  const json created = create_paged(core, "First");
  const std::string id = created["document"]["id"];
  const std::string page_id = created["pages"][0]["id"];
  const json page = core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
  ASSERT_EQ(page["layers"].size(), 1u);
  const std::string layer = page["layers"][0]["id"];
  EXPECT_EQ(page["layers"][0]["name"], "");
  EXPECT_EQ(page["layers"][0]["visible"], true);
  EXPECT_EQ(page["layers"][0]["locked"], false);
  EXPECT_EQ(page["body"], nullptr);

  const json stroke{{"id", "stroke-1"}, {"type", "stroke"}, {"color", "#112233"},
                    {"width", 3.5}, {"opacity", 0.9}, {"highlighter", false},
                    {"points", json::array({json::array({1.0, 2.0, 0.5}),
                                            json::array({3.0, 4.0, 1.0})})}};
  const json text{{"id", "text-1"}, {"type", "text"}, {"x", 10.0}, {"y", 20.0},
                  {"w", 120.0}, {"h", 40.0}, {"markdown", "**hello**"},
                  {"fontSize", 14.0}, {"lineHeight", 1.4}, {"color", "#222222"},
                  {"align", "left"}, {"opacity", 1.0}};
  const json curve{{0.0, 0.1}, {0.5, 0.8}, {1.0, 1.0}};
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"title", "Renamed"},
             {"brushes", {{"pen", {{"curve", curve}}}, {"highlighter", {{"curve", curve}}}}},
             {"upsertElements", json::array({
                 json{{"id", "stroke-1"}, {"layerId", layer}, {"index", 0}, {"data", stroke}},
                 json{{"id", "text-1"}, {"layerId", layer}, {"index", 1}, {"data", text}},
             })}});

  const json opened = core.call({{"op", "open_document"}, {"id", id}});
  EXPECT_EQ(opened["document"]["title"], "Renamed");
  EXPECT_EQ(opened["document"]["brushes"]["pen"]["curve"], curve);
  const json loaded = core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
  ASSERT_EQ(loaded["layers"][0]["elements"].size(), 2u);
  EXPECT_EQ(loaded["layers"][0]["elements"][0], stroke);
  EXPECT_EQ(loaded["layers"][0]["elements"][1], text);

  // Update an element and delete another in one transaction.
  json updated = stroke;
  updated["width"] = 5.0;
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"upsertElements", json::array({json{{"id", "stroke-1"},
                                                  {"layerId", layer},
                                                  {"index", 0},
                                                  {"data", updated}}})},
             {"deleteElements", json::array({"text-1"})}});
  const json after = core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
  ASSERT_EQ(after["layers"][0]["elements"].size(), 1u);
  EXPECT_EQ(after["layers"][0]["elements"][0]["width"], 5.0);

  // Deleting without fixing order is rejected atomically.
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"upsertElements", json::array({
                 json{{"id", "text-2"}, {"layerId", layer}, {"index", 1},
                      {"data", {{"id", "text-2"}, {"type", "text"}, {"markdown", "two"}}}},
             })}});
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"deleteElements", json::array({"stroke-1"})}}),
                    "invalid_order");
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"deleteElements", json::array({"stroke-1"})},
             {"elementOrder", json::array({json{{"layerId", layer},
                                                 {"ids", json::array({"text-2"})}}})}});
  const json compacted = core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
  ASSERT_EQ(compacted["layers"][0]["elements"].size(), 1u);
  EXPECT_EQ(compacted["layers"][0]["elements"][0]["id"], "text-2");
  EXPECT_EQ(compacted["layers"][0]["elements"][0]["markdown"], "two");
}

TEST(DocumentStore, EnforcesLayerLimitsAndContiguousOrder) {
  TempDir temp;
  Core core(temp.path);
  const json created = create_paged(core);
  const std::string id = created["document"]["id"];
  const std::string page_id = created["pages"][0]["id"];
  const json page = core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
  const std::string first_layer = page["layers"][0]["id"];

  json upserts = json::array();
  for (int i = 1; i <= 4; ++i) {
    const std::string layer_id = "layer-" + std::to_string(i);
    upserts.push_back(json{{"id", layer_id}, {"pageId", page_id}, {"index", i},
                           {"name", "Extra " + std::to_string(i)}, {"visible", true},
                           {"locked", false}, {"opacity", 0.5}});
  }
  core.call({{"op", "save_document"}, {"documentId", id}, {"upsertLayers", upserts}});
  EXPECT_EQ(core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}})["layers"].size(), 5u);

  EXPECT_CORE_ERROR(
      core.call({{"op", "save_document"}, {"documentId", id},
                 {"upsertLayers", json::array({json{{"id", "layer-6"}, {"pageId", page_id},
                                                       {"index", 5}, {"name", "Too many"},
                                                       {"visible", true}, {"locked", false},
                                                       {"opacity", 1.0}}})}}),
      "layer_limit");

  // Removing a middle layer needs an explicit compact order.
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"deleteLayers", json::array({"layer-2"})}}),
                    "invalid_order");
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"deleteLayers", json::array({"layer-2"})},
             {"layerOrder", json::array({json{{"pageId", page_id},
                                               {"ids", json::array({first_layer, "layer-1",
                                                                    "layer-3", "layer-4"})}}})}});
  const json layers = core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}})["layers"];
  ASSERT_EQ(layers.size(), 4u);
  EXPECT_EQ(layers[2]["id"], "layer-3");
  EXPECT_EQ(layers[2]["index"], 2);
}

TEST(DocumentStore, EnforcesPagedAndInfinitePageRules) {
  TempDir temp;
  Core core(temp.path);
  const json paged = create_paged(core);
  const std::string id = paged["document"]["id"];
  const std::string page_id = paged["pages"][0]["id"];

  // Deleting the only page is rejected and rolled back.
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"deletePages", json::array({page_id})}}),
                    "invalid_structure");

  // Adding more than 500 pages is rejected atomically.
  json extra = json::array();
  for (int i = 1; i <= 500; ++i) {
    extra.push_back(json{{"id", "page-" + std::to_string(i)}, {"index", i},
                         {"width", 300.0}, {"height", 400.0}, {"background", "blank"},
                         {"isNotePage", false}, {"sourceIndex", nullptr},
                         {"sourceAssetId", nullptr}, {"body", nullptr}});
  }
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertPages", extra}}),
                    "page_limit");
  EXPECT_EQ(core.call({{"op", "open_document"}, {"id", id}})["pages"].size(), 1u);

  const json infinite = core.call({{"op", "create_document"}, {"title", "Canvas"},
                                   {"kind", "infinite"}});
  const std::string infinite_id = infinite["document"]["id"];
  const std::string infinite_page = infinite["pages"][0]["id"];
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", infinite_id},
                               {"deletePages", json::array({infinite_page})}}),
                    "invalid_structure");
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", infinite_id},
                               {"upsertPages", json::array({json{
                                    {"id", "second"}, {"index", 1}, {"width", 300.0},
                                    {"height", 400.0}, {"background", "blank"},
                                    {"isNotePage", false}, {"body", nullptr}}})}}),
                    "invalid_structure");
}

TEST(DocumentStore, RejectsMalformedRequestsAndUnknownDocuments) {
  TempDir temp;
  Core core(temp.path);
  const json created = create_paged(core);
  const std::string id = created["document"]["id"];
  const json page = core.call({{"op", "get_page"}, {"documentId", id},
                               {"pageId", created["pages"][0]["id"]}});
  const std::string layer = page["layers"][0]["id"];

  EXPECT_CORE_ERROR(core.call({{"op", "get_page"}, {"documentId", "missing"}}),
                    "document_not_found");
  EXPECT_CORE_ERROR(core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", "nope"}}),
                    "page_not_found");
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertElements", json::array({json{
                                    {"id", "bad"}, {"layerId", layer}, {"index", 0},
                                    {"data", {{"id", "different"}, {"type", "stroke"}}}}})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertElements", json::array({json{
                                    {"id", "bad2"}, {"layerId", layer}, {"index", 0},
                                    {"data", {{"id", "bad2"}, {"type", "shape"}}}}})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "no_such_operation"}}), "unknown_op");
}

TEST(DocumentStore, BodyTextCanBeEditedOnNoteAndPagedPages) {
  TempDir temp;
  Core core(temp.path);
  const json created = create_paged(core);
  const std::string id = created["document"]["id"];
  const json page = core.call({{"op", "get_page"}, {"documentId", id},
                               {"pageId", created["pages"][0]["id"]}});
  json page_write{{"id", page["id"]}, {"index", 0}, {"width", page["width"]},
                  {"height", page["height"]}, {"background", page["background"]},
                  {"isNotePage", false}, {"sourceIndex", nullptr},
                  {"sourceAssetId", nullptr},
                  {"body", {{"type", "text"}, {"markdown", "正文内容"}}}};
  core.call({{"op", "save_document"}, {"documentId", id},
             {"upsertPages", json::array({page_write})}});
  const json loaded = core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", page["id"]}});
  EXPECT_EQ(loaded["body"]["markdown"], "正文内容");
  EXPECT_EQ(core.call({{"op", "search"}, {"query", "正文内容"}})["items"].size(), 1u);
}

TEST(DocumentStore, RejectsCorruptSchemaMetadataAndRowCounts) {
  {
    TempDir temp;
    Core core(temp.path);
    const json created = create_paged(core);
    const std::string id = created["document"]["id"];
    const std::string page_id = created["pages"][0]["id"];
    const fs::path db_path = temp.path / "documents" / (id + ".meowo");
    exec_doc_sql(db_path,
                 "PRAGMA foreign_keys=OFF; ALTER TABLE elements RENAME TO elements_old;"
                 "DROP TABLE elements_old;"
                 "CREATE TABLE elements(id TEXT PRIMARY KEY, layer_id TEXT NOT NULL,"
                 "element_index INTEGER NOT NULL, kind TEXT NOT NULL);");
    EXPECT_CORE_ERROR(core.call({{"op", "open_document"}, {"id", id}}),
                      "invalid_document_format");
    EXPECT_CORE_ERROR(core.call({{"op", "get_page"}, {"documentId", id},
                                 {"pageId", page_id}}),
                      "invalid_document_format");
  }
  {
    TempDir temp;
    Core core(temp.path);
    const json created = create_paged(core);
    const std::string id = created["document"]["id"];
    const fs::path db_path = temp.path / "documents" / (id + ".meowo");
    exec_doc_sql(db_path, "DELETE FROM document;");
    EXPECT_CORE_ERROR(core.call({{"op", "open_document"}, {"id", id}}),
                      "invalid_document_format");
  }
  {
    TempDir temp;
    Core core(temp.path);
    const json created = create_paged(core);
    const std::string id = created["document"]["id"];
    const fs::path db_path = temp.path / "documents" / (id + ".meowo");
    exec_doc_sql(db_path,
                 "INSERT INTO document(id,title,kind,created_at,updated_at,paper_json,"
                 "book_json,brushes_json) SELECT 'second',title,kind,created_at,updated_at,"
                 "paper_json,book_json,brushes_json FROM document;");
    EXPECT_CORE_ERROR(core.call({{"op", "open_document"}, {"id", id}}),
                      "invalid_document_format");
  }
  {
    TempDir temp;
    Core core(temp.path);
    const json created = create_paged(core);
    const std::string id = created["document"]["id"];
    const fs::path db_path = temp.path / "documents" / (id + ".meowo");
    exec_doc_sql(db_path, "UPDATE document SET paper_json='{bad';");
    EXPECT_CORE_ERROR(core.call({{"op", "open_document"}, {"id", id}}),
                      "invalid_document_format");
  }
  {
    TempDir temp;
    Core core(temp.path);
    const json created = create_paged(core);
    const std::string id = created["document"]["id"];
    const std::string page_id = created["pages"][0]["id"];
    const fs::path db_path = temp.path / "documents" / (id + ".meowo");
    exec_doc_sql(db_path, "UPDATE pages SET body_json='{bad';");
    EXPECT_CORE_ERROR(core.call({{"op", "get_page"}, {"documentId", id},
                                 {"pageId", page_id}}),
                      "invalid_document_format");
  }
  {
    TempDir temp;
    Core core(temp.path);
    const json created = create_paged(core);
    const std::string id = created["document"]["id"];
    const std::string page_id = created["pages"][0]["id"];
    const fs::path db_path = temp.path / "documents" / (id + ".meowo");
    exec_doc_sql(db_path,
                 "INSERT INTO elements(id,layer_id,element_index,kind,data_json) "
                 "SELECT 'broken', id, 0, 'stroke', '{bad' FROM layers LIMIT 1;");
    EXPECT_CORE_ERROR(core.call({{"op", "get_page"}, {"documentId", id},
                                 {"pageId", page_id}}),
                      "invalid_document_format");
  }
  {
    TempDir temp;
    Core core(temp.path);
    const json created = create_paged(core);
    const std::string id = created["document"]["id"];
    const fs::path db_path = temp.path / "documents" / (id + ".meowo");
    write_binary_file(db_path, "not a sqlite database");
    EXPECT_CORE_ERROR(core.call({{"op", "open_document"}, {"id", id}}),
                      "invalid_document_format");
  }
}

TEST(DocumentStore, RejectsMissingOrderIdsAndInvalidTypedBatchesAtomically) {
  TempDir temp;
  Core core(temp.path);
  const json created = create_paged(core);
  const std::string id = created["document"]["id"];
  const std::string page_id = created["pages"][0]["id"];
  const json page = core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
  const std::string layer = page["layers"][0]["id"];

  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"layerOrder", json::array({json{{"pageId", page_id}}})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"elementOrder", json::array({json{{"layerId", layer}}})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"elementOrder", json::array({json{{"ids", json::array()}}})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"pageOrder", nullptr}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertElements", json::array({json{
                                    {"id", "e-bad-index"}, {"layerId", layer},
                                    {"index", 0.5},
                                    {"data", {{"id", "e-bad-index"}, {"type", "stroke"}}}}})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertElements", json::array({json{
                                    {"id", "e-bad-width"}, {"layerId", layer}, {"index", 0},
                                    {"data", {{"id", "e-bad-width"}, {"type", "stroke"},
                                              {"width", "wide"}}}}})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertElements", json::array({json{
                                    {"id", "e-bad-points"}, {"layerId", layer}, {"index", 0},
                                    {"data", {{"id", "e-bad-points"}, {"type", "stroke"},
                                              {"points", "nope"}}}}})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertElements", json::array({json{
                                    {"id", "e-missing-layer"}, {"layerId", "no-such-layer"},
                                    {"index", 0},
                                    {"data", {{"id", "e-missing-layer"}, {"type", "stroke"}}}}})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertLayers", json::array({json{
                                    {"id", "l-missing-page"}, {"pageId", "no-such-page"},
                                    {"index", 0}, {"name", ""}, {"visible", true},
                                    {"locked", false}, {"opacity", 1.0}}})}}),
                    "bad_request");
  const json note_page{{"id", "paged-note"}, {"index", 1}, {"width", 300.0},
                       {"height", 400.0}, {"background", "blank"},
                       {"isNotePage", true}, {"sourceIndex", nullptr},
                       {"sourceAssetId", nullptr}, {"body", nullptr}};
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertPages", json::array({note_page})}}),
                    "invalid_structure");
  const json huge_page{{"id", "paged-huge"}, {"index", 1}, {"width", 1e308},
                       {"height", 400.0}, {"background", "blank"},
                       {"isNotePage", false}, {"sourceIndex", nullptr},
                       {"sourceAssetId", nullptr}, {"body", nullptr}};
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertPages", json::array({huge_page})}}),
                    "bad_request");
  const json float_index_page{{"id", "paged-float"}, {"index", 0.5}, {"width", 300.0},
                              {"height", 400.0}, {"background", "blank"},
                              {"isNotePage", false}, {"body", nullptr}};
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertPages", json::array({float_index_page})}}),
                    "bad_request");
  const json missing_markdown_body{{"id", page_id}, {"index", 0}, {"width", 595.0},
                                   {"height", 842.0}, {"background", "blank"},
                                   {"isNotePage", false}, {"body", json::object()}};
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertPages", json::array({missing_markdown_body})}}),
                    "bad_request");
  const json after = core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
  EXPECT_EQ(after["layers"].size(), 1u);
  EXPECT_TRUE(after["layers"][0]["elements"].empty());
  EXPECT_EQ(core.call({{"op", "open_document"}, {"id", id}})["pages"].size(), 1u);
}


TEST(DocumentStore, StrokeBrushKindsAreValidatedAndRoundTrip) {
  TempDir dir;
  Core core(dir.path);
  const json created = core.call({{"op", "create_document"}, {"title", "Brushes"}, {"kind", "paged"}});
  const std::string id = created["document"]["id"];
  const std::string page_id = created["pages"][0]["id"];
  const json page = core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
  const std::string layer = page["layers"][0]["id"];

  // Valid brush kinds save and round-trip cleanly.
  const std::vector<std::string> valid_brushes = {"ballpoint", "fountain", "brush", "dashed"};
  json elements = json::array();
  for (size_t i = 0; i < valid_brushes.size(); ++i) {
    const std::string eid = "e-brush-" + std::to_string(i);
    elements.push_back(json{
        {"id", eid},
        {"layerId", layer},
        {"index", static_cast<int>(i)},
        {"data", {
            {"id", eid},
            {"type", "stroke"},
            {"color", "#2B2A27"},
            {"width", 3.0},
            {"opacity", 1.0},
            {"highlighter", false},
            {"brush", valid_brushes[i]},
            {"points", json::array({json::array({10, 10, 0.5}), json::array({80, 40, 1.0})})},
        }},
    });
  }
  core.call({{"op", "save_document"}, {"documentId", id}, {"upsertElements", elements}});
  const json reloaded = core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
  ASSERT_EQ(reloaded["layers"][0]["elements"].size(), valid_brushes.size());
  for (size_t i = 0; i < valid_brushes.size(); ++i) {
    EXPECT_EQ(reloaded["layers"][0]["elements"][i]["brush"], valid_brushes[i]);
  }

  // Invalid brush kind or wrong type is rejected atomically.
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertElements", json::array({json{
                                    {"id", "e-bad-brush"}, {"layerId", layer}, {"index", 4},
                                    {"data", {{"id", "e-bad-brush"}, {"type", "stroke"},
                                              {"brush", "spray"}}}}})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertElements", json::array({json{
                                    {"id", "e-bad-brush-type"}, {"layerId", layer}, {"index", 4},
                                    {"data", {{"id", "e-bad-brush-type"}, {"type", "stroke"},
                                              {"brush", 42}}}}})}}),
                    "bad_request");
}

TEST(DocumentStore, MigratesSchemaV2ToV3AtomicallyAndReadsV2ReadOnlyWithoutMutation) {
  TempDir dir;
  // Create a fresh workspace so documents/ exists, then synthesize a genuine
  // Schema v2 .meowo database with legacy JSON points and no v3 columns.
  const std::string doc_id = "legacy-v2-doc";
  {
    Core init(dir.path);
    (void)init;
  }
  const fs::path v2_path = dir.path / "documents" / (doc_id + ".meowo");
  {
    sqlite3* db = nullptr;
    ASSERT_EQ(sqlite3_open(v2_path.string().c_str(), &db), SQLITE_OK);
    const char* sql = R"SQL(
      PRAGMA application_id = 1296387927;
      PRAGMA user_version = 2;
      CREATE TABLE document (
        id TEXT PRIMARY KEY, title TEXT NOT NULL, kind TEXT NOT NULL,
        created_at INTEGER NOT NULL, updated_at INTEGER NOT NULL,
        paper_json TEXT NOT NULL, book_json TEXT, brushes_json TEXT NOT NULL
      );
      CREATE TABLE pages (
        id TEXT PRIMARY KEY, page_index INTEGER NOT NULL, width REAL NOT NULL,
        height REAL NOT NULL, background TEXT NOT NULL DEFAULT 'blank',
        is_note_page INTEGER NOT NULL DEFAULT 0, source_index INTEGER,
        source_asset_id TEXT, body_json TEXT, text_content TEXT NOT NULL DEFAULT ''
      );
      CREATE TABLE layers (
        id TEXT PRIMARY KEY, page_id TEXT NOT NULL, layer_index INTEGER NOT NULL,
        name TEXT NOT NULL DEFAULT '', visible INTEGER NOT NULL DEFAULT 1,
        locked INTEGER NOT NULL DEFAULT 0, opacity REAL NOT NULL DEFAULT 1.0
      );
      CREATE TABLE elements (
        id TEXT PRIMARY KEY, layer_id TEXT NOT NULL, element_index INTEGER NOT NULL,
        kind TEXT NOT NULL, data_json TEXT NOT NULL
      );
      CREATE TABLE assets (
        id TEXT PRIMARY KEY, name TEXT NOT NULL, mime TEXT NOT NULL,
        kind TEXT NOT NULL, size INTEGER NOT NULL, bytes BLOB NOT NULL
      );
      INSERT INTO document VALUES ('legacy-v2-doc', 'Legacy V2', 'paged', 1000, 1000,
        '{"preset":"A4","width":595.276,"height":841.89,"landscape":false,"background":"blank"}',
        NULL, '{"pen":{"curve":[[0,0],[1,1]]},"highlighter":{"curve":[[0,0],[1,1]]}}');
      INSERT INTO pages VALUES ('p1', 0, 595.276, 841.89, 'blank', 0, NULL, NULL, NULL, '');
      INSERT INTO layers VALUES ('l1', 'p1', 0, 'Layer 1', 1, 0, 1.0);
      INSERT INTO elements VALUES ('s1', 'l1', 0, 'stroke',
        '{"id":"s1","type":"stroke","color":"#222222","width":2.5,"highlighter":false,"opacity":1.0,"points":[[12.5,24.5,0.6],[98.0,140.0,0.9]]}');
    )SQL";
    char* err = nullptr;
    ASSERT_EQ(sqlite3_exec(db, sql, nullptr, nullptr, &err), SQLITE_OK)
        << (err ? err : "");
    sqlite3_close(db);
  }

  // 1) Read-only instance reads the v2 document cleanly WITHOUT mutating user_version.
  {
    Core holder(dir.path);
    Core ro(dir.path);
    EXPECT_EQ(ro.call({{"op", "workspace_info"}})["readOnly"], true);
    const json opened = ro.call({{"op", "open_document"}, {"id", doc_id}});
    EXPECT_EQ(opened["document"]["title"], "Legacy V2");
    ASSERT_EQ(opened["pages"].size(), 1u);
    const json page = ro.call({{"op", "get_page"}, {"documentId", doc_id}, {"pageId", "p1"}});
    ASSERT_EQ(page["layers"][0]["elements"].size(), 1u);
    EXPECT_EQ(page["layers"][0]["elements"][0]["points"].size(), 2u);
    EXPECT_NEAR(page["layers"][0]["elements"][0]["points"][0][0].get<double>(), 12.5, 0.01);

    sqlite3* check_db = nullptr;
    ASSERT_EQ(sqlite3_open_v2(v2_path.string().c_str(), &check_db, SQLITE_OPEN_READONLY, nullptr),
              SQLITE_OK);
    sqlite3_stmt* st = nullptr;
    ASSERT_EQ(sqlite3_prepare_v2(check_db, "PRAGMA user_version;", -1, &st, nullptr), SQLITE_OK);
    ASSERT_EQ(sqlite3_step(st), SQLITE_ROW);
    EXPECT_EQ(sqlite3_column_int64(st, 0), 2);
    sqlite3_finalize(st);
    sqlite3_close(check_db);
  }

  // 2) Writable save migrates v2 -> v3 atomically, preserves existing v2 stroke,
  //    and packs new strokes into binary points_blob.
  {
    Core rw(dir.path);
    rw.call({{"op", "save_document"}, {"documentId", doc_id},
             {"upsertElements", json::array({json{
                  {"id", "s2"}, {"layerId", "l1"}, {"index", 1},
                  {"data", {{"id", "s2"}, {"type", "stroke"}, {"color", "#0000FF"},
                            {"width", 3.0}, {"highlighter", false}, {"opacity", 1.0},
                            {"brush", "fountain"},
                            {"points", json::array({json::array({-20.0, 10.0, 0.4}),
                                                    json::array({50.0, 60.0, 0.8})})}}}}})}});
    const json page = rw.call({{"op", "get_page"}, {"documentId", doc_id}, {"pageId", "p1"}});
    ASSERT_EQ(page["layers"][0]["elements"].size(), 2u);
    EXPECT_EQ(page["layers"][0]["elements"][0]["id"], "s1");
    EXPECT_EQ(page["layers"][0]["elements"][0]["points"].size(), 2u);
    EXPECT_EQ(page["layers"][0]["elements"][1]["id"], "s2");
    EXPECT_EQ(page["layers"][0]["elements"][1]["points"].size(), 2u);
    EXPECT_NEAR(page["layers"][0]["elements"][1]["points"][0][0].get<double>(), -20.0, 0.01);

    sqlite3* check_db = nullptr;
    ASSERT_EQ(sqlite3_open_v2(v2_path.string().c_str(), &check_db, SQLITE_OPEN_READONLY, nullptr),
              SQLITE_OK);
    sqlite3_stmt* st = nullptr;
    ASSERT_EQ(sqlite3_prepare_v2(check_db, "PRAGMA user_version;", -1, &st, nullptr), SQLITE_OK);
    ASSERT_EQ(sqlite3_step(st), SQLITE_ROW);
    EXPECT_EQ(sqlite3_column_int64(st, 0), 3);
    sqlite3_finalize(st);
    sqlite3_close(check_db);
  }
}

TEST(DocumentStore, PacksStrokePointsInBinaryBlobAndValidatesMargins) {
  TempDir dir;
  Core core(dir.path);
  const json created = core.call({{"op", "create_document"}, {"title", "BinaryPoints"}, {"kind", "paged"}});
  const std::string id = created["document"]["id"];
  const std::string page_id = created["pages"][0]["id"];
  const json page = core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
  const std::string layer = page["layers"][0]["id"];

  json pts = json::array();
  for (int i = 0; i < 200; ++i) {
    pts.push_back(json::array({-10.0 + i * 2.5, 5.0 + i * 1.25, 0.25 + (i % 50) * 0.015}));
  }
  core.call({{"op", "save_document"}, {"documentId", id},
             {"upsertPages", json::array({json{
                  {"id", page_id}, {"index", 0},
                  {"width", page["width"]}, {"height", page["height"]},
                  {"background", "blank"}, {"isNotePage", false},
                  {"margins", {{"top", 20.0}, {"right", 220.0}, {"bottom", 100.0}, {"left", 40.0}}}}})},
             {"upsertElements", json::array({json{
                  {"id", "s-packed"}, {"layerId", layer}, {"index", 0},
                  {"data", {{"id", "s-packed"}, {"type", "stroke"}, {"color", "#111111"},
                            {"width", 2.0}, {"highlighter", false}, {"opacity", 1.0},
                            {"points", pts}}}}})}});

  // Verify on-disk SQLite representation uses MPT1 binary blob and slim data_json.
  const fs::path doc_path = dir.path / "documents" / (id + ".meowo");
  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open_v2(doc_path.string().c_str(), &db, SQLITE_OPEN_READONLY, nullptr), SQLITE_OK);
  sqlite3_stmt* st = nullptr;
  ASSERT_EQ(sqlite3_prepare_v2(db, "SELECT data_json, points_blob FROM elements WHERE id='s-packed';",
                               -1, &st, nullptr), SQLITE_OK);
  ASSERT_EQ(sqlite3_step(st), SQLITE_ROW);
  const std::string raw_json(reinterpret_cast<const char*>(sqlite3_column_text(st, 0)));
  EXPECT_EQ(raw_json.find("\"points\""), std::string::npos);
  const int blob_len = sqlite3_column_bytes(st, 1);
  EXPECT_EQ(blob_len, 8 + 200 * 12);
  const char* blob_ptr = reinterpret_cast<const char*>(sqlite3_column_blob(st, 1));
  ASSERT_NE(blob_ptr, nullptr);
  EXPECT_EQ(std::string(blob_ptr, 4), "MPT1");
  sqlite3_finalize(st);
  sqlite3_close(db);

  // Verify round-trip via get_page & open_document.
  const json reloaded = core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
  ASSERT_TRUE(reloaded.contains("margins"));
  EXPECT_DOUBLE_EQ(reloaded["margins"]["top"].get<double>(), 20.0);
  EXPECT_DOUBLE_EQ(reloaded["margins"]["right"].get<double>(), 220.0);
  EXPECT_DOUBLE_EQ(reloaded["margins"]["bottom"].get<double>(), 100.0);
  EXPECT_DOUBLE_EQ(reloaded["margins"]["left"].get<double>(), 40.0);
  ASSERT_EQ(reloaded["layers"][0]["elements"][0]["points"].size(), 200u);
  EXPECT_NEAR(reloaded["layers"][0]["elements"][0]["points"][0][0].get<double>(), -10.0, 0.002);
  EXPECT_NEAR(reloaded["layers"][0]["elements"][0]["points"][199][1].get<double>(), 5.0 + 199 * 1.25, 0.002);

  // Invalid margins are strictly rejected.
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertPages", json::array({json{
                                    {"id", page_id}, {"index", 0},
                                    {"width", page["width"]}, {"height", page["height"]},
                                    {"background", "blank"}, {"isNotePage", false},
                                    {"margins", {{"right", -5.0}}}}})}}),
                    "bad_request");
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertPages", json::array({json{
                                    {"id", page_id}, {"index", 0},
                                    {"width", page["width"]}, {"height", page["height"]},
                                    {"background", "blank"}, {"isNotePage", false},
                                    {"margins", {{"right", 1500.0}}}}})}}),
                    "bad_request");
}

TEST(DocumentStore, AcceptsExtendedVectorPaperTemplatesAndRejectsUnknown) {
  TempDir dir;
  Core core(dir.path);
  const std::vector<std::string> templates = {
      "blank", "ruled", "grid", "dotted", "cornell", "todo", "music", "isometric"};
  for (const auto& bg : templates) {
    const json created = core.call({{"op", "create_document"},
                                    {"title", "Tpl " + bg},
                                    {"kind", "paged"},
                                    {"paper", {{"preset", "A4"}, {"background", bg}}}});
    EXPECT_EQ(created["pages"][0]["background"], bg);
  }
  EXPECT_CORE_ERROR(core.call({{"op", "create_document"},
                               {"title", "BadTpl"},
                               {"kind", "paged"},
                               {"paper", {{"preset", "A4"}, {"background", "plaid"}}}}),
                    "bad_request");
}
