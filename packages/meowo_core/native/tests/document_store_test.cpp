#include "helpers.h"

#include <sqlite3.h>

using namespace meowo_test;

namespace {

json create_paged(Core& core, const std::string& title = "Doc") {
  return core.call({{"op", "create_document"}, {"title", title}, {"kind", "paged"}});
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
  EXPECT_FALSE(page.contains("body"));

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
                         {"sourceAssetId", nullptr}});
  }
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertPages", extra}}),
                    "page_limit");
  EXPECT_EQ(core.call({{"op", "open_document"}, {"id", id}})["pages"].size(), 1u);

  const json infinite = core.call({{"op", "create_document"}, {"title", "Canvas"},
                                   {"kind", "infinite"}});
  const std::string infinite_id = infinite["document"]["id"];
  const std::string infinite_page = infinite["pages"][0]["id"];
  // Deleting the only sheet is still rejected atomically.
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", infinite_id},
                               {"deletePages", json::array({infinite_page})}}),
                    "invalid_structure");

  // OneNote-style multi-sheet infinite canvas: adding, reordering, and deleting
  // sheets persists cleanly up to kMaxPagedPages (500).
  core.call({{"op", "save_document"}, {"documentId", infinite_id},
             {"upsertPages", json::array({json{
                  {"id", "second"}, {"index", 1}, {"width", 595.0},
                  {"height", 842.0}, {"background", "grid"},
                  {"isNotePage", false}}})},
             {"upsertLayers", json::array({json{
                  {"id", "second-layer"}, {"pageId", "second"}, {"index", 0},
                  {"name", ""}, {"visible", true}, {"locked", false},
                  {"opacity", 1.0}}})},
             {"pageOrder", json::array({infinite_page, "second"})}});
  const json reopened_inf = core.call({{"op", "open_document"}, {"id", infinite_id}});
  ASSERT_EQ(reopened_inf["pages"].size(), 2u);
  EXPECT_EQ(reopened_inf["pages"][1]["id"], "second");
  EXPECT_EQ(reopened_inf["pages"][1]["background"], "grid");

  // Reordering sheets and deleting the extra sheet back down to 1 succeeds.
  core.call({{"op", "save_document"}, {"documentId", infinite_id},
             {"pageOrder", json::array({"second", infinite_page})}});
  EXPECT_EQ(core.call({{"op", "open_document"}, {"id", infinite_id}})["pages"][0]["id"],
            "second");
  core.call({{"op", "save_document"}, {"documentId", infinite_id},
             {"deletePages", json::array({"second"})},
             {"pageOrder", json::array({infinite_page})}});
  EXPECT_EQ(core.call({{"op", "open_document"}, {"id", infinite_id}})["pages"].size(), 1u);

  // Exceeding 500 sheets on an infinite canvas is rejected atomically.
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", infinite_id},
                               {"upsertPages", extra}}),
                    "page_limit");
  EXPECT_EQ(core.call({{"op", "open_document"}, {"id", infinite_id}})["pages"].size(), 1u);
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

TEST(DocumentStore, TextElementCanBeEditedAndSearchedOnPagedPages) {
  TempDir temp;
  Core core(temp.path);
  const json created = create_paged(core);
  const std::string id = created["document"]["id"];
  const json page = core.call({{"op", "get_page"}, {"documentId", id},
                               {"pageId", created["pages"][0]["id"]}});
  const std::string layer = page["layers"][0]["id"];
  const json el{{"id", "txt-body"},
                {"layerId", layer},
                {"index", 0},
                {"data", {{"id", "txt-body"},
                          {"type", "text"},
                          {"x", 40.0},
                          {"y", 40.0},
                          {"w", 300.0},
                          {"h", 80.0},
                          {"markdown", "正文内容"}}}};
  core.call({{"op", "save_document"}, {"documentId", id},
             {"upsertElements", json::array({el})}});
  const json loaded = core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", page["id"]}});
  EXPECT_EQ(loaded["layers"][0]["elements"][0]["markdown"], "正文内容");
  EXPECT_EQ(core.call({{"op", "search"}, {"query", "正文内容"}})["items"].size(), 1u);
}

TEST(DocumentStore, RejectsCorruptSchemaMetadataAndRowCounts) {
  {
    TempDir temp;
    {
      Core core(temp.path);
      (void)create_paged(core);
    }
    exec_workspace_sql(
        temp.path,
        "PRAGMA foreign_keys=OFF; DROP TABLE elements;"
        "CREATE TABLE elements(id TEXT PRIMARY KEY, layer_id TEXT NOT NULL,"
        "element_index INTEGER NOT NULL, kind TEXT NOT NULL);");
    EXPECT_CORE_ERROR(Core(temp.path), "invalid_document_format");
  }
  {
    TempDir temp;
    Core core(temp.path);
    const json created = create_paged(core);
    const std::string id = created["document"]["id"];
    exec_workspace_sql(temp.path, "UPDATE documents SET paper_json='{bad';");
    EXPECT_CORE_ERROR(core.call({{"op", "open_document"}, {"id", id}}),
                      "invalid_document_format");
  }
  {
    TempDir temp;
    Core core(temp.path);
    const json created = create_paged(core);
    const std::string id = created["document"]["id"];
    exec_workspace_sql(temp.path, "UPDATE documents SET brushes_json='{bad';");
    EXPECT_CORE_ERROR(core.call({{"op", "open_document"}, {"id", id}}),
                      "invalid_document_format");
  }
  {
    TempDir temp;
    Core core(temp.path);
    const json created = create_paged(core);
    const std::string id = created["document"]["id"];
    const std::string page_id = created["pages"][0]["id"];
    exec_workspace_sql(temp.path, "UPDATE pages SET margin_json='{bad';");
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
    const std::string page_id = created["pages"][0]["id"];
    exec_workspace_sql(
        temp.path,
        "INSERT INTO elements(id,layer_id,page_id,document_id,sort_key,"
        "element_index,kind,data_json,updated_at,hlc,local_seq) "
        "SELECT 'broken', id, page_id, document_id, 'a00000', 0, 'stroke', "
        "'{bad', 1, '0-0-dev', 1 FROM layers LIMIT 1;");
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
    exec_workspace_sql(
        temp.path,
        "INSERT INTO elements(id,layer_id,page_id,document_id,sort_key,"
        "element_index,kind,data_json,points_blob,updated_at,hlc,local_seq) "
        "SELECT 'bad-blob', id, page_id, document_id, 'a00000', 0, 'stroke', "
        "'{\"id\":\"bad-blob\",\"type\":\"stroke\"}', X'deadbeef', 1, "
        "'0-0-dev', 1 FROM layers LIMIT 1;");
    EXPECT_CORE_ERROR(core.call({{"op", "get_page"}, {"documentId", id},
                                 {"pageId", page_id}}),
                      "invalid_document_format");
  }
  {
    TempDir temp;
    write_binary_file(temp.path / "workspace.sqlite", "not a sqlite database");
    EXPECT_THROW(Core reopened(temp.path), CoreFailure);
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
                       {"sourceAssetId", nullptr}};
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertPages", json::array({note_page})}}),
                    "invalid_structure");
  const json huge_page{{"id", "paged-huge"}, {"index", 1}, {"width", 1e308},
                       {"height", 400.0}, {"background", "blank"},
                       {"isNotePage", false}, {"sourceIndex", nullptr},
                       {"sourceAssetId", nullptr}};
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertPages", json::array({huge_page})}}),
                    "bad_request");
  const json float_index_page{{"id", "paged-float"}, {"index", 0.5}, {"width", 300.0},
                              {"height", 400.0}, {"background", "blank"},
                              {"isNotePage", false}};
  EXPECT_CORE_ERROR(core.call({{"op", "save_document"}, {"documentId", id},
                               {"upsertPages", json::array({float_index_page})}}),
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

  // Verify on-disk SQLite representation in workspace.sqlite uses MPT1 binary blob and slim data_json.
  const fs::path ws_path = dir.path / "workspace.sqlite";
  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open_v2(ws_path.string().c_str(), &db, SQLITE_OPEN_READONLY, nullptr), SQLITE_OK);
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

TEST(DocumentStore, InfiniteSheetTitleRoundTripsAndMigratesLegacyV4) {
  TempDir dir;
  std::string doc_id;
  std::string sheet1_id;
  fs::path exported_pkg = dir.path / "sheets.meowo";
  {
    Core core(dir.path);
    const json created = core.call({{"op", "create_document"},
                                    {"title", "Notebook"},
                                    {"kind", "infinite"}});
    doc_id = created["document"]["id"];
    sheet1_id = created["pages"][0]["id"];
    const json p1 = core.call({{"op", "get_page"}, {"documentId", doc_id}, {"pageId", sheet1_id}});
    EXPECT_FALSE(p1.contains("title"));

    // Set title with surrounding whitespace & newline -> sanitized and searchable.
    core.call({{"op", "save_document"},
               {"documentId", doc_id},
               {"upsertPages", json::array({json{
                    {"id", sheet1_id}, {"index", 0},
                    {"width", p1["width"]}, {"height", p1["height"]},
                    {"background", p1["background"]}, {"isNotePage", false},
                    {"title", "  Sprint\nPlan  "}}})}});
    const json opened = core.call({{"op", "open_document"}, {"id", doc_id}});
    EXPECT_EQ(opened["pages"][0]["title"], "Sprint Plan");
    const json reloaded = core.call({{"op", "get_page"}, {"documentId", doc_id}, {"pageId", sheet1_id}});
    EXPECT_EQ(reloaded["title"], "Sprint Plan");

    // Verify get_page_packed emits the title as well.
    {
      const std::string req = json{{"documentId", doc_id}, {"pageId", sheet1_id}}.dump();
      size_t out_size = 0;
      char* err = nullptr;
      uint8_t* buf = meowo_get_page_packed(core.handle(), req.c_str(), &out_size, &err);
      ASSERT_NE(buf, nullptr) << (err ? err : "");
      ASSERT_GT(out_size, 12u);
      const uint32_t header_len =
          static_cast<uint32_t>(buf[4]) | (static_cast<uint32_t>(buf[5]) << 8) |
          (static_cast<uint32_t>(buf[6]) << 16) | (static_cast<uint32_t>(buf[7]) << 24);
      const std::string header_json(reinterpret_cast<const char*>(buf + 8), header_len);
      EXPECT_NE(header_json.find("\"title\":\"Sprint Plan\""), std::string::npos);
      meowo_buffer_free(buf);
    }

    // Search finds the renamed sheet via FTS5.
    const json search_res = core.call({{"op", "search"}, {"query", "Sprint Plan"}});
    EXPECT_EQ(search_res["items"].size(), 1u);

    // Invalid title types are rejected.
    EXPECT_CORE_ERROR(core.call({{"op", "save_document"},
                                 {"documentId", doc_id},
                                 {"upsertPages", json::array({json{
                                      {"id", sheet1_id}, {"index", 0},
                                      {"width", p1["width"]}, {"height", p1["height"]},
                                      {"background", p1["background"]}, {"isNotePage", false},
                                      {"title", 123}}})}}),
                      "bad_request");

    // Export and re-import .meowo package preserves sheet title.
    core.call({{"op", "export_document"},
               {"documentId", doc_id},
               {"targetPath", exported_pkg.string()},
               {"overwrite", true}});
    const json imported = core.call({{"op", "import_document"},
                                     {"sourcePath", exported_pkg.string()}});
    const std::string imp_id = imported["id"];
    const json imp_open = core.call({{"op", "open_document"}, {"id", imp_id}});
    EXPECT_EQ(imp_open["pages"][0]["title"], "Sprint Plan");

    // Clear title back to empty omits title key on reload.
    core.call({{"op", "save_document"},
               {"documentId", doc_id},
               {"upsertPages", json::array({json{
                    {"id", sheet1_id}, {"index", 0},
                    {"width", p1["width"]}, {"height", p1["height"]},
                    {"background", p1["background"]}, {"isNotePage", false},
                    {"title", ""}}})}});
    const json cleared = core.call({{"op", "get_page"}, {"documentId", doc_id}, {"pageId", sheet1_id}});
    EXPECT_FALSE(cleared.contains("title"));
  }

  // Legacy v4 workspace lacking `pages.title`:
  // 1) Rebuild `pages` table without `title`.
  TempDir legacy;
  std::string leg_doc_id;
  std::string leg_page_id;
  {
    Core core(legacy.path);
    const json created = core.call({{"op", "create_document"},
                                    {"title", "Legacy"},
                                    {"kind", "infinite"}});
    leg_doc_id = created["document"]["id"];
    leg_page_id = created["pages"][0]["id"];
  }
  exec_workspace_sql(
      legacy.path,
      "PRAGMA foreign_keys=OFF;"
      "CREATE TABLE pages_old AS SELECT id, document_id, sort_key, page_index, "
      "width, height, background, is_note_page, source_index, margin_json, "
      "updated_at, hlc, local_seq, deleted_at "
      "FROM pages;"
      "DROP TABLE pages;"
      "CREATE TABLE pages ("
      "id TEXT PRIMARY KEY, document_id TEXT NOT NULL, sort_key TEXT NOT NULL, "
      "page_index INTEGER NOT NULL, width REAL NOT NULL, height REAL NOT NULL, "
      "background TEXT NOT NULL DEFAULT 'blank', is_note_page INTEGER NOT NULL DEFAULT 0, "
      "source_index INTEGER, margin_json TEXT NOT NULL DEFAULT '{}', "
      "updated_at INTEGER NOT NULL, hlc TEXT NOT NULL, local_seq INTEGER NOT NULL DEFAULT 0, "
      "deleted_at INTEGER);"
      "INSERT INTO pages SELECT * FROM pages_old;"
      "DROP TABLE pages_old;");

  // 2) Strictly read-only handle reads cleanly without mutating the DB or dir.
  if (::geteuid() != 0) {
    const fs::path db_file = legacy.path / "workspace.sqlite";
    const auto orig_dir_perms = fs::status(legacy.path).permissions();
    const auto orig_db_perms = fs::status(db_file).permissions();
    struct RestorePerms {
      fs::path dir;
      fs::path file;
      fs::perms dir_p;
      fs::perms file_p;
      ~RestorePerms() {
        std::error_code ec;
        fs::permissions(dir, dir_p, fs::perm_options::replace, ec);
        fs::permissions(file, file_p, fs::perm_options::replace, ec);
      }
    } restore{legacy.path, db_file, orig_dir_perms, orig_db_perms};
    fs::permissions(db_file, fs::perms::owner_read, fs::perm_options::replace);
    fs::permissions(legacy.path, fs::perms::owner_read | fs::perms::owner_exec,
                    fs::perm_options::replace);
    {
      Core ro(legacy.path, false);
      EXPECT_EQ(ro.call({{"op", "workspace_info"}})["readOnly"], true);
      const json opened = ro.call({{"op", "open_document"}, {"id", leg_doc_id}});
      EXPECT_EQ(opened["pages"].size(), 1u);
      EXPECT_FALSE(opened["pages"][0].contains("title"));
      const json pg = ro.call({{"op", "get_page"}, {"documentId", leg_doc_id}, {"pageId", leg_page_id}});
      EXPECT_FALSE(pg.contains("title"));
      const std::string req = json{{"documentId", leg_doc_id}, {"pageId", leg_page_id}}.dump();
      size_t out_size = 0;
      char* err = nullptr;
      uint8_t* buf = meowo_get_page_packed(ro.handle(), req.c_str(), &out_size, &err);
      ASSERT_NE(buf, nullptr) << (err ? err : "");
      meowo_buffer_free(buf);
    }
  }

  // 3) Writable handle auto-adds `pages.title` and saves renamed sheet.
  {
    Core rw(legacy.path);
    const json pg = rw.call({{"op", "get_page"}, {"documentId", leg_doc_id}, {"pageId", leg_page_id}});
    rw.call({{"op", "save_document"},
             {"documentId", leg_doc_id},
             {"upsertPages", json::array({json{
                  {"id", leg_page_id}, {"index", 0},
                  {"width", pg["width"]}, {"height", pg["height"]},
                  {"background", pg["background"]}, {"isNotePage", false},
                  {"title", "Migrated Sheet"}}})}});
    const json reopened = rw.call({{"op", "open_document"}, {"id", leg_doc_id}});
    EXPECT_EQ(reopened["pages"][0]["title"], "Migrated Sheet");
  }
}

TEST(DocumentStore, ClearsStrokePointsOnSoftDeleteAndStaleIndexesOnTypeChange) {
  TempDir dir;
  Core core(dir.path);
  const json target = create_paged(core, "Target Doc");
  const std::string target_id = target["document"]["id"];
  const json created = create_paged(core, "Source Doc");
  const std::string id = created["document"]["id"];
  const std::string page_id = created["pages"][0]["id"];
  const json page = core.call({{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
  const std::string layer = page["layers"][0]["id"];

  core.call({{"op", "save_document"},
             {"documentId", id},
             {"upsertElements", json::array({
                 json{{"id", "stroke-del"}, {"layerId", layer}, {"index", 0},
                      {"data", {{"id", "stroke-del"}, {"type", "stroke"}, {"color", "#111111"},
                                {"width", 2.0}, {"highlighter", false}, {"opacity", 1.0},
                                {"points", json::array({json::array({1.0, 2.0, 0.5}),
                                                        json::array({3.0, 4.0, 1.0})})}}}},
                 json{{"id", "text-keep"}, {"layerId", layer}, {"index", 1},
                      {"data", {{"id", "text-keep"}, {"type", "text"}, {"x", 10.0}, {"y", 30.0},
                                {"w", 200.0}, {"h", 80.0},
                                {"markdown", "[[Target Doc]]\n- [ ] Task to clear"}}}},
             })}});

  // Type change text -> attachment should remove stale backlinks and embedded tasks.
  const json bl_before = core.call({{"op", "list_document_backlinks"}, {"documentId", target_id}});
  ASSERT_EQ(bl_before["mentioningDocuments"].size(), 1u);
  ASSERT_EQ(core.call({{"op", "harvest_embedded_tasks"}})["items"].size(), 1u);
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"upsertElements", json::array({json{
                  {"id", "text-keep"}, {"layerId", layer}, {"index", 1},
                  {"data", {{"id", "text-keep"}, {"type", "attachment"}, {"name", "file.bin"},
                            {"mime", "application/octet-stream"}, {"size", 0}, {"x", 10.0},
                            {"y", 30.0}, {"w", 200.0}, {"h", 80.0}}}}})}});
  const json bl_after = core.call({{"op", "list_document_backlinks"}, {"documentId", target_id}});
  EXPECT_EQ(bl_after["mentioningDocuments"].size(), 0u);
  EXPECT_EQ(core.call({{"op", "harvest_embedded_tasks"}})["items"].size(), 0u);

  // Soft-deleting an element clears points_blob to avoid retaining stroke data.
  const fs::path ws_path = dir.path / "workspace.sqlite";
  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open_v2(ws_path.string().c_str(), &db, SQLITE_OPEN_READONLY, nullptr), SQLITE_OK);
  auto points_type = [&](const char* element_id) -> int {
    sqlite3_stmt* st = nullptr;
    EXPECT_EQ(sqlite3_prepare_v2(db, "SELECT points_blob FROM elements WHERE id=?;", -1, &st, nullptr),
              SQLITE_OK);
    sqlite3_bind_text(st, 1, element_id, -1, SQLITE_TRANSIENT);
    EXPECT_EQ(sqlite3_step(st), SQLITE_ROW);
    const int type = sqlite3_column_type(st, 0);
    sqlite3_finalize(st);
    return type;
  };
  EXPECT_EQ(points_type("stroke-del"), SQLITE_BLOB);
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"deleteElements", json::array({"stroke-del"})},
             {"elementOrder", json::array({json{{"layerId", layer},
                                                 {"ids", json::array({"text-keep"})}}})}});
  EXPECT_EQ(points_type("stroke-del"), SQLITE_NULL);
  sqlite3_close(db);
}

TEST(DocumentStore, RejectsCrossDocumentPageLayerAndElementIds) {
  TempDir dir;
  Core core(dir.path);
  const json doc_a = create_paged(core, "Doc A");
  const json doc_b = create_paged(core, "Doc B");
  const std::string a_id = doc_a["document"]["id"];
  const std::string b_id = doc_b["document"]["id"];
  const std::string page_a = doc_a["pages"][0]["id"];
  const std::string page_b = doc_b["pages"][0]["id"];
  const json loaded_a = core.call({{"op", "get_page"}, {"documentId", a_id}, {"pageId", page_a}});
  const json loaded_b = core.call({{"op", "get_page"}, {"documentId", b_id}, {"pageId", page_b}});
  const std::string layer_a = loaded_a["layers"][0]["id"];
  const std::string layer_b = loaded_b["layers"][0]["id"];

  const json stroke_data{{"id", "shared-elem"}, {"type", "stroke"},
                         {"color", "#112233"}, {"width", 2.0},
                         {"highlighter", false}, {"opacity", 1.0},
                         {"points", json::array({json::array({1.0, 2.0, 0.5}),
                                                json::array({3.0, 4.0, 1.0})})}};
  core.call({{"op", "save_document"}, {"documentId", a_id},
             {"upsertElements", json::array({json{
                  {"id", "shared-elem"}, {"layerId", layer_a}, {"index", 0},
                  {"data", stroke_data}}})}});

  EXPECT_CORE_ERROR(
      core.call({{"op", "save_document"}, {"documentId", b_id},
                 {"upsertPages", json::array({json{
                      {"id", page_a}, {"index", 0}, {"width", 100.0},
                      {"height", 100.0}, {"background", "blank"},
                      {"isNotePage", false}}})}}),
      "bad_request");
  EXPECT_CORE_ERROR(
      core.call({{"op", "save_document"}, {"documentId", b_id},
                 {"upsertLayers", json::array({json{
                      {"id", layer_a}, {"pageId", page_b}, {"index", 0}}})}}),
      "bad_request");
  EXPECT_CORE_ERROR(
      core.call({{"op", "save_document"}, {"documentId", b_id},
                 {"upsertElements", json::array({json{
                      {"id", "shared-elem"}, {"layerId", layer_b}, {"index", 0},
                      {"data", stroke_data}}})}}),
      "bad_request");

  const json after_a = core.call({{"op", "get_page"}, {"documentId", a_id}, {"pageId", page_a}});
  ASSERT_EQ(after_a["layers"].size(), 1u);
  EXPECT_EQ(after_a["layers"][0]["id"], layer_a);
  ASSERT_EQ(after_a["layers"][0]["elements"].size(), 1u);
  EXPECT_EQ(after_a["layers"][0]["elements"][0]["id"], "shared-elem");
  EXPECT_EQ(after_a["layers"][0]["elements"][0]["width"], 2.0);

  const json after_b = core.call({{"op", "get_page"}, {"documentId", b_id}, {"pageId", page_b}});
  ASSERT_EQ(after_b["layers"].size(), 1u);
  EXPECT_EQ(after_b["layers"][0]["id"], layer_b);
  EXPECT_EQ(after_b["layers"][0]["elements"].size(), 0u);
}

TEST(DocumentStore, RejectsLayerPageMoveAndRefreshesPageOrderIndexes) {
  TempDir temp;
  Core core(temp.path);
  const json created = create_paged(core, "Reorder");
  const std::string id = created["document"]["id"];
  const std::string page1 = created["pages"][0]["id"];
  const json page_a = core.call(
      {{"op", "get_page"}, {"documentId", id}, {"pageId", page1}});
  const std::string layer1 = page_a["layers"][0]["id"];
  core.call({{"op", "save_document"}, {"documentId", id},
             {"upsertPages", json::array({json{
                  {"id", "second"}, {"index", 1}, {"width", 595.0},
                  {"height", 842.0}, {"background", "grid"},
                  {"isNotePage", false}}})},
             {"upsertLayers", json::array({json{
                  {"id", "second-layer"}, {"pageId", "second"}, {"index", 0},
                  {"name", ""}, {"visible", true}, {"locked", false},
                  {"opacity", 1.0}}})}});
  core.call({{"op", "save_document"}, {"documentId", id},
             {"upsertElements", json::array({json{
                  {"id", "task-text"}, {"layerId", layer1}, {"index", 0},
                  {"data", {{"id", "task-text"}, {"type", "text"},
                            {"x", 10.0}, {"y", 10.0}, {"w", 200.0},
                            {"h", 80.0}, {"markdown", "- [ ] Reorder me"}}}}})}});
  EXPECT_CORE_ERROR(
      core.call({{"op", "save_document"}, {"documentId", id},
                 {"upsertLayers", json::array({json{
                      {"id", layer1}, {"pageId", "second"}, {"index", 0}}})}}),
      "bad_request");
  core.call({{"op", "save_document"}, {"documentId", id},
             {"pageOrder", json::array({"second", page1})}});
  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open_v2((temp.path / "workspace.sqlite").string().c_str(),
                            &db, SQLITE_OPEN_READONLY, nullptr), SQLITE_OK);
  auto scalar = [&](const char* sql) -> int {
    sqlite3_stmt* st = nullptr;
    EXPECT_EQ(sqlite3_prepare_v2(db, sql, -1, &st, nullptr), SQLITE_OK);
    EXPECT_EQ(sqlite3_step(st), SQLITE_ROW);
    const int v = sqlite3_column_int(st, 0);
    sqlite3_finalize(st);
    return v;
  };
  EXPECT_EQ(scalar("SELECT COUNT(*) FROM embedded_tasks WHERE page_index=1;"), 1);
  EXPECT_EQ(scalar("SELECT COUNT(*) FROM search_fts WHERE entity_kind='element_text' AND entity_id='task-text' AND page_index=1;"), 1);
  sqlite3_close(db);
}
