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

void set_catalog_search_text(const fs::path& workspace_db,
                             const std::string& id,
                             const std::string& search_text) {
  sqlite3* db = nullptr;
  ASSERT_EQ(sqlite3_open(workspace_db.string().c_str(), &db), SQLITE_OK);
  sqlite3_stmt* stmt = nullptr;
  ASSERT_EQ(sqlite3_prepare_v2(db,
                               "UPDATE documents SET search_text=? WHERE id=?;",
                               -1, &stmt, nullptr),
            SQLITE_OK);
  sqlite3_bind_text(stmt, 1, search_text.data(),
                    static_cast<int>(search_text.size()), SQLITE_TRANSIENT);
  sqlite3_bind_text(stmt, 2, id.c_str(), -1, SQLITE_TRANSIENT);
  ASSERT_EQ(sqlite3_step(stmt), SQLITE_DONE);
  EXPECT_EQ(sqlite3_changes(db), 1);
  sqlite3_finalize(stmt);
  sqlite3_close(db);
}

size_t count_utf8_scalars(const std::string& text) {
  size_t count = 0;
  for (const unsigned char byte : text) {
    if ((byte & 0xC0u) != 0x80u) ++count;
  }
  return count;
}

std::string repeat_bytes(const std::string& unit, size_t count) {
  std::string out;
  out.reserve(unit.size() * count);
  for (size_t i = 0; i < count; ++i) out += unit;
  return out;
}

json expect_single_snippet(const json& item) {
  EXPECT_TRUE(item.contains("snippets")) << item.dump();
  if (!item.contains("snippets")) return json(nullptr);
  const json& snippets = item["snippets"];
  EXPECT_TRUE(snippets.is_array());
  EXPECT_EQ(snippets.size(), 1u);
  if (!snippets.is_array() || snippets.size() != 1) return json(nullptr);
  const json& snippet = snippets[0];
  EXPECT_TRUE(snippet.contains("before"));
  EXPECT_TRUE(snippet.contains("match"));
  EXPECT_TRUE(snippet.contains("after"));
  for (const char* key : {"before", "match", "after"}) {
    EXPECT_TRUE(snippet[key].is_string());
    const std::string value = snippet[key];
    EXPECT_TRUE(meowo::is_valid_utf8(value));
    EXPECT_FALSE(meowo::has_nul_byte(value));
  }
  const std::string combined = snippet["before"].get<std::string>() +
                               snippet["match"].get<std::string>() +
                               snippet["after"].get<std::string>();
  EXPECT_LE(count_utf8_scalars(combined), 160u);
  EXPECT_LE(combined.size(), 640u);
  return snippet;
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
  EXPECT_EQ(info["schema"], 3);
  EXPECT_EQ(info["documentSchema"], 3);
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
  EXPECT_EQ(info["schema"], 3);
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
  EXPECT_EQ(sqlite3_column_int64(stmt, 0), 3);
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

TEST(Workspace, ListDocumentsSnippetsFlagAndQueryValidation) {
  TempDir temp;
  Core core(temp.path);
  const json created = core.call({{"op", "create_document"},
                                  {"title", "TitleOnlyToken"},
                                  {"kind", "paged"}});
  const std::string id = created["document"]["id"];
  const std::string page_id = created["pages"][0]["id"];
  const json page = core.call(
      {{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
  const json page_write{{"id", page["id"]},
                        {"index", 0},
                        {"width", page["width"]},
                        {"height", page["height"]},
                        {"background", page["background"]},
                        {"isNotePage", false},
                        {"sourceIndex", nullptr},
                        {"sourceAssetId", nullptr},
                        {"body", {{"type", "text"}, {"markdown", "BodyAnchor words"}}}};
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"upsertPages", json::array({page_write})}});

  const json plain = core.call({{"op", "list_documents"}});
  ASSERT_EQ(plain["items"].size(), 1u);
  EXPECT_FALSE(plain["items"][0].contains("snippets"));

  const json flag_off = core.call(
      {{"op", "list_documents"}, {"query", "BodyAnchor"},
       {"includeSnippets", false}});
  ASSERT_EQ(flag_off["items"].size(), 1u);
  EXPECT_FALSE(flag_off["items"][0].contains("snippets"));

  const json title_only = core.call(
      {{"op", "list_documents"}, {"query", "TitleOnlyToken"},
       {"includeSnippets", true}});
  ASSERT_EQ(title_only["items"].size(), 1u);
  EXPECT_FALSE(title_only["items"][0].contains("snippets"));

  const json body_hit = core.call(
      {{"op", "list_documents"}, {"query", "BodyAnchor"},
       {"includeSnippets", true}});
  ASSERT_EQ(body_hit["items"].size(), 1u);
  const json snippet = expect_single_snippet(body_hit["items"][0]);
  ASSERT_FALSE(snippet.is_null());
  EXPECT_EQ(snippet["before"], "");
  EXPECT_EQ(snippet["match"], "BodyAnchor");
  EXPECT_EQ(snippet["after"], " words");

  const json search_title_only =
      core.call({{"op", "search"}, {"query", "TitleOnlyToken"},
                 {"includeSnippets", true}});
  ASSERT_EQ(search_title_only["items"].size(), 1u);
  EXPECT_FALSE(search_title_only["items"][0].contains("snippets"));

  const json search_body = core.call(
      {{"op", "search"}, {"query", "bodyAnchor"}, {"includeSnippets", true}});
  ASSERT_EQ(search_body["items"].size(), 1u);
  const json search_snippet = expect_single_snippet(search_body["items"][0]);
  ASSERT_FALSE(search_snippet.is_null());
  EXPECT_EQ(search_snippet["before"], "");
  EXPECT_EQ(search_snippet["match"], "BodyAnchor");
  EXPECT_EQ(search_snippet["after"], " words");

  const json search_off = core.call(
      {{"op", "search"}, {"query", "BodyAnchor"}, {"includeSnippets", false}});
  ASSERT_EQ(search_off["items"].size(), 1u);
  EXPECT_FALSE(search_off["items"][0].contains("snippets"));

  EXPECT_TRUE(core.call({{"op", "search"}, {"query", ""},
                         {"includeSnippets", true}})["items"].empty());
  EXPECT_TRUE(core.call({{"op", "search"}, {"query", "   "},
                         {"includeSnippets", true}})["items"].empty());
  EXPECT_TRUE(core.call({{"op", "search"}, {"query", ""}})["items"].empty());

  const json whitespace_query = core.call(
      {{"op", "list_documents"}, {"query", "   "}, {"includeSnippets", true}});
  ASSERT_EQ(whitespace_query["items"].size(), 1u);
  EXPECT_FALSE(whitespace_query["items"][0].contains("snippets"));

  const std::vector<json> bad_values = {json("yes"), json(1), json(nullptr),
                                        json::array(), json::object()};
  for (const auto& bad : bad_values) {
    EXPECT_CORE_ERROR(core.call({{"op", "list_documents"},
                                 {"includeSnippets", bad}}),
                      "bad_request");
    EXPECT_CORE_ERROR(core.call({{"op", "list_documents"},
                                 {"query", "BodyAnchor"},
                                 {"includeSnippets", bad}}),
                      "bad_request");
    EXPECT_CORE_ERROR(core.call({{"op", "search"},
                                 {"query", ""}, {"includeSnippets", bad}}),
                      "bad_request");
    EXPECT_CORE_ERROR(core.call({{"op", "search"},
                                 {"query", "BodyAnchor"},
                                 {"includeSnippets", bad}}),
                      "bad_request");
  }
  EXPECT_CORE_ERROR(core.call({{"op", "search"}, {"query", 123}}),
                    "bad_request");

  // Over the 1024-byte query cap: results still return, snippets are omitted.
  const std::string long_query(1025, 'a');
  set_catalog_search_text(temp.path / "workspace.sqlite", id,
                          "TitleOnlyToken\n" + std::string(1100, 'a') + "\n");
  const json over_cap = core.call(
      {{"op", "list_documents"}, {"query", long_query},
       {"includeSnippets", true}});
  ASSERT_EQ(over_cap["items"].size(), 1u);
  EXPECT_EQ(over_cap["items"][0]["id"], id);
  EXPECT_FALSE(over_cap["items"][0].contains("snippets"));
  const json search_over_cap = core.call(
      {{"op", "search"}, {"query", long_query}, {"includeSnippets", true}});
  ASSERT_EQ(search_over_cap["items"].size(), 1u);
  EXPECT_FALSE(search_over_cap["items"][0].contains("snippets"));

  // Exactly 1024 bytes still qualifies, and an overlong match truncates to
  // the first 160 scalars.
  const json within_cap = core.call(
      {{"op", "list_documents"}, {"query", std::string(1024, 'a')},
       {"includeSnippets", true}});
  ASSERT_EQ(within_cap["items"].size(), 1u);
  const json capped_snippet = expect_single_snippet(within_cap["items"][0]);
  ASSERT_FALSE(capped_snippet.is_null());
  EXPECT_EQ(capped_snippet["before"], "");
  EXPECT_EQ(capped_snippet["match"], std::string(160, 'a'));
  EXPECT_EQ(capped_snippet["after"], "");

  // A transient catalog row over 8 MiB is matched but never read for snippets.
  set_catalog_search_text(temp.path / "workspace.sqlite", id,
                          "TitleOnlyToken\n" +
                              std::string(8ull * 1024ull * 1024ull, 'x') +
                              "needle");
  const json oversized = core.call(
      {{"op", "list_documents"}, {"query", "needle"},
       {"includeSnippets", true}});
  ASSERT_EQ(oversized["items"].size(), 1u);
  EXPECT_FALSE(oversized["items"][0].contains("snippets"));
}

TEST(Workspace, ListDocumentsSnippetsMatchStoredCatalogSources) {
  TempDir temp;
  Core core(temp.path);
  const json created = core.call({{"op", "create_document"},
                                  {"title", "Stored Sources"},
                                  {"kind", "paged"}});
  const std::string id = created["document"]["id"];
  const std::string page_id = created["pages"][0]["id"];
  const json page = core.call(
      {{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
  const std::string layer = page["layers"][0]["id"];
  const json page_write{{"id", page["id"]},
                        {"index", 0},
                        {"width", page["width"]},
                        {"height", page["height"]},
                        {"background", page["background"]},
                        {"isNotePage", false},
                        {"sourceIndex", nullptr},
                        {"sourceAssetId", nullptr},
                        {"body", {{"type", "text"},
                                  {"markdown", "MARKDOWN_UNIQUE_BODY"}}},
                        {"textContent", "TEXT_UNIQUE_CONTENT"}};
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"upsertPages", json::array({page_write})}});

  const fs::path source = temp.path / "asset-source.bin";
  write_binary_file(source, "asset-bytes");
  const json asset = core.call({{"op", "add_asset_file"},
                                {"documentId", id},
                                {"sourcePath", source.string()},
                                {"kind", "attachment"},
                                {"name", "ASSET_UNIQUE_NAME"}});
  const std::string asset_id = asset["id"];
  const json text_element{{"id", "text-snippet"},
                          {"layerId", layer},
                          {"index", 0},
                          {"data", {{"id", "text-snippet"},
                                    {"type", "text"},
                                    {"x", 10.0},
                                    {"y", 10.0},
                                    {"w", 200.0},
                                    {"h", 40.0},
                                    {"markdown", "ELEMENT_UNIQUE_MARKDOWN"}}}};
  const json attachment_element{
      {"id", "attachment-snippet"},
      {"layerId", layer},
      {"index", 1},
      {"data", {{"id", "attachment-snippet"},
                {"type", "attachment"},
                {"assetId", asset_id},
                {"name", "ATTACHMENT_UNIQUE_NAME"},
                {"mime", "application/octet-stream"},
                {"size", 11},
                {"x", 10.0},
                {"y", 60.0},
                {"w", 180.0},
                {"h", 48.0},
                {"opacity", 1.0}}}};
  core.call({{"op", "save_document"},
             {"documentId", id},
             {"upsertElements",
              json::array({text_element, attachment_element})}});

  const std::vector<std::string> tokens = {
      "MARKDOWN_UNIQUE_BODY", "TEXT_UNIQUE_CONTENT",
      "ELEMENT_UNIQUE_MARKDOWN", "ATTACHMENT_UNIQUE_NAME",
      "ASSET_UNIQUE_NAME"};
  for (const auto& token : tokens) {
    const json result = core.call(
        {{"op", "list_documents"}, {"query", token}, {"includeSnippets", true}});
    ASSERT_EQ(result["items"].size(), 1u) << token;
    EXPECT_EQ(result["items"][0]["id"], id);
    const json snippet = expect_single_snippet(result["items"][0]);
    ASSERT_FALSE(snippet.is_null()) << token;
    EXPECT_EQ(snippet["match"], token);
  }
}

TEST(Workspace, ListDocumentsSnippetsNormalizeMatchAndBounds) {
  TempDir temp;
  Core core(temp.path);
  const json created = core.call({{"op", "create_document"},
                                  {"title", "NormDoc"},
                                  {"kind", "paged"}});
  const std::string id = created["document"]["id"];
  const fs::path workspace_db = temp.path / "workspace.sqlite";
  const auto query = [&](const std::string& value) {
    return core.call({{"op", "list_documents"},
                      {"query", value},
                      {"includeSnippets", true}});
  };

  // Whitespace and control folding around the preserved-case match.
  set_catalog_search_text(workspace_db, id,
                          "NormDoc\n  left\t\r\n\xC2\x85middle  right\n");
  {
    const json result = query("MIDDLE");
    ASSERT_EQ(result["items"].size(), 1u);
    const json snippet = expect_single_snippet(result["items"][0]);
    ASSERT_FALSE(snippet.is_null());
    EXPECT_EQ(snippet["before"], "left ");
    EXPECT_EQ(snippet["match"], "middle");
    EXPECT_EQ(snippet["after"], " right");
  }

  // Invalid bytes become U+FFFD and NUL becomes a folded separator.
  std::string invalid_bytes = "NormDoc\nabc";
  invalid_bytes.push_back(static_cast<char>(0xFF));
  invalid_bytes += "defNEEDLE";
  invalid_bytes.push_back(static_cast<char>(0xFE));
  invalid_bytes += "tail";
  set_catalog_search_text(workspace_db, id, invalid_bytes);
  {
    const json result = query("needle");
    ASSERT_EQ(result["items"].size(), 1u);
    const json snippet = expect_single_snippet(result["items"][0]);
    ASSERT_FALSE(snippet.is_null());
    EXPECT_EQ(snippet["before"], "abc\xEF\xBF\xBD"
                                 "def");
    EXPECT_EQ(snippet["match"], "NEEDLE");
    EXPECT_EQ(snippet["after"], "\xEF\xBF\xBD"
                                "tail");
  }
  std::string nul_after = "NormDoc\nNEEDLE abc";
  nul_after.push_back('\0');
  nul_after += "def tail";
  set_catalog_search_text(workspace_db, id, nul_after);
  {
    const json result = query("needle");
    ASSERT_EQ(result["items"].size(), 1u);
    const json snippet = expect_single_snippet(result["items"][0]);
    ASSERT_FALSE(snippet.is_null());
    EXPECT_EQ(snippet["before"], "");
    EXPECT_EQ(snippet["match"], "NEEDLE");
    EXPECT_EQ(snippet["after"], " abc def tail");
  }

  // Emoji centering stays UTF-8 scalar safe and within both caps.
  const std::string emoji = "\xF0\x9F\x98\x80";
  const std::string marker = "\xF0\x9F\x98\x8E";
  set_catalog_search_text(workspace_db, id,
                          "NormDoc\n" + repeat_bytes(emoji, 100) + marker +
                              repeat_bytes(emoji, 100));
  {
    const json result = query(marker);
    ASSERT_EQ(result["items"].size(), 1u);
    const json snippet = expect_single_snippet(result["items"][0]);
    ASSERT_FALSE(snippet.is_null());
    EXPECT_EQ(snippet["before"], repeat_bytes(emoji, 79));
    EXPECT_EQ(snippet["match"], marker);
    EXPECT_EQ(snippet["after"], repeat_bytes(emoji, 80));
    const std::string combined =
        snippet["before"].get<std::string>() +
        snippet["match"].get<std::string>() +
        snippet["after"].get<std::string>();
    EXPECT_EQ(count_utf8_scalars(combined), 160u);
    EXPECT_EQ(combined.size(), 640u);
  }

  // Long matches take the first 160 scalars from the match start.
  const std::string long_match(200, 'q');
  set_catalog_search_text(
      workspace_db, id, "NormDoc\nzzz" + long_match + "yyy");
  {
    const json result = query(long_match);
    ASSERT_EQ(result["items"].size(), 1u);
    const json snippet = expect_single_snippet(result["items"][0]);
    ASSERT_FALSE(snippet.is_null());
    EXPECT_EQ(snippet["before"], "");
    EXPECT_EQ(snippet["match"], std::string(160, 'q'));
    EXPECT_EQ(snippet["after"], "");
  }

  // ASCII case folding, CJK, and non-ASCII exact matching.
  set_catalog_search_text(workspace_db, id,
                          "NormDoc\nmIxEd 薛定谔 Äpfel");
  {
    const json mixed = query("MIXED");
    ASSERT_EQ(mixed["items"].size(), 1u);
    const json snippet = expect_single_snippet(mixed["items"][0]);
    ASSERT_FALSE(snippet.is_null());
    EXPECT_EQ(snippet["match"], "mIxEd");

    const json cjk = query("薛定谔");
    ASSERT_EQ(cjk["items"].size(), 1u);
    const json cjk_snippet = expect_single_snippet(cjk["items"][0]);
    ASSERT_FALSE(cjk_snippet.is_null());
    EXPECT_EQ(cjk_snippet["match"], "薛定谔");

    EXPECT_TRUE(query("äpfel")["items"].empty());
    const json exact = query("Äpfel");
    ASSERT_EQ(exact["items"].size(), 1u);
    const json exact_snippet = expect_single_snippet(exact["items"][0]);
    ASSERT_FALSE(exact_snippet.is_null());
    EXPECT_EQ(exact_snippet["match"], "Äpfel");
  }

  // Wildcards, backslashes, and regex-looking queries are literal.
  set_catalog_search_text(
      workspace_db, id,
      "NormDoc\n100%_done\\path (regex) [abc] .* end");
  for (const std::string literal : {"%", "_", "\\", ".*"}) {
    const json result = query(literal);
    ASSERT_EQ(result["items"].size(), 1u) << literal;
    const json snippet = expect_single_snippet(result["items"][0]);
    ASSERT_FALSE(snippet.is_null()) << literal;
    EXPECT_EQ(snippet["match"], literal);
  }
  EXPECT_TRUE(query("b.*d")["items"].empty());
  const json dot = query(".");
  ASSERT_EQ(dot["items"].size(), 1u);
  const json dot_snippet = expect_single_snippet(dot["items"][0]);
  ASSERT_FALSE(dot_snippet.is_null());
  EXPECT_EQ(dot_snippet["match"], ".");
}

TEST(Workspace, ListDocumentsSnippetsPreserveFiltersSortsAndSearchSemantics) {
  TempDir temp;
  Core core(temp.path);
  const auto create_with_body = [&](const std::string& title,
                                    const std::string& body) {
    const json created = core.call({{"op", "create_document"},
                                    {"title", title},
                                    {"kind", "paged"}});
    const std::string id = created["document"]["id"];
    const std::string page_id = created["pages"][0]["id"];
    const json page = core.call(
        {{"op", "get_page"}, {"documentId", id}, {"pageId", page_id}});
    const json page_write{{"id", page["id"]},
                          {"index", 0},
                          {"width", page["width"]},
                          {"height", page["height"]},
                          {"background", page["background"]},
                          {"isNotePage", false},
                          {"sourceIndex", nullptr},
                          {"sourceAssetId", nullptr},
                          {"body", {{"type", "text"}, {"markdown", body}}}};
    core.call({{"op", "save_document"},
               {"documentId", id},
               {"upsertPages", json::array({page_write})}});
    return id;
  };
  const std::string id_a = create_with_body("Alpha Note", "shared needle alpha");
  const std::string id_b = create_with_body("Beta Note", "shared needle beta");
  const std::string id_c = create_with_body("Gamma Note", "shared needle gamma");
  const json folder =
      core.call({{"op", "create_folder"}, {"name", "Snippet Folder"}});
  const std::string folder_id = folder["id"];
  core.call({{"op", "move_document"}, {"id", id_a}, {"folderId", folder_id}});
  core.call({{"op", "toggle_favorite"}, {"id", id_b}});
  core.call({{"op", "delete_document"}, {"id", id_c}});

  const auto ids_of = [](const json& result) {
    std::vector<std::string> ids;
    for (const auto& item : result["items"]) {
      ids.push_back(item["id"].get<std::string>());
    }
    return ids;
  };
  const json listed_with = core.call(
      {{"op", "list_documents"}, {"query", "needle"},
       {"includeSnippets", true}});
  const json listed_without = core.call(
      {{"op", "list_documents"}, {"query", "needle"}});
  ASSERT_EQ(listed_with["items"].size(), 2u);
  EXPECT_EQ(ids_of(listed_with), ids_of(listed_without));
  for (const auto& item : listed_with["items"]) {
    const json snippet = expect_single_snippet(item);
    ASSERT_FALSE(snippet.is_null());
    EXPECT_EQ(snippet["before"], "shared ");
    EXPECT_EQ(snippet["match"], "needle");
    const std::string id = item["id"];
    const json* plain_item = nullptr;
    for (const auto& candidate : listed_without["items"]) {
      if (candidate["id"] == id) plain_item = &candidate;
    }
    ASSERT_NE(plain_item, nullptr);
    json stripped = item;
    stripped.erase("snippets");
    EXPECT_EQ(stripped, *plain_item);
  }

  const json favorite = core.call(
      {{"op", "list_documents"}, {"query", "needle"}, {"favorites", true},
       {"includeSnippets", true}});
  ASSERT_EQ(favorite["items"].size(), 1u);
  EXPECT_EQ(favorite["items"][0]["id"], id_b);
  const json favorite_snippet = expect_single_snippet(favorite["items"][0]);
  ASSERT_FALSE(favorite_snippet.is_null());
  EXPECT_EQ(favorite_snippet["after"], " beta");

  const json in_folder = core.call(
      {{"op", "list_documents"}, {"query", "needle"},
       {"folderId", folder_id}, {"includeSnippets", true}});
  ASSERT_EQ(in_folder["items"].size(), 1u);
  EXPECT_EQ(in_folder["items"][0]["id"], id_a);
  ASSERT_FALSE(expect_single_snippet(in_folder["items"][0]).is_null());

  const json trash = core.call(
      {{"op", "list_documents"}, {"query", "needle"}, {"trash", true},
       {"includeSnippets", true}});
  ASSERT_EQ(trash["items"].size(), 1u);
  EXPECT_EQ(trash["items"][0]["id"], id_c);
  const json trash_snippet = expect_single_snippet(trash["items"][0]);
  ASSERT_FALSE(trash_snippet.is_null());
  EXPECT_EQ(trash_snippet["after"], " gamma");

  const json by_title_with = core.call(
      {{"op", "list_documents"}, {"query", "needle"}, {"sort", "title"},
       {"includeSnippets", true}});
  const json by_title_without = core.call(
      {{"op", "list_documents"}, {"query", "needle"}, {"sort", "title"}});
  EXPECT_EQ(ids_of(by_title_with), ids_of(by_title_without));
  ASSERT_EQ(by_title_with["items"].size(), 2u);
  EXPECT_EQ(by_title_with["items"][0]["id"], id_a);
  EXPECT_EQ(by_title_with["items"][1]["id"], id_b);
  for (const auto& item : by_title_with["items"]) {
    ASSERT_FALSE(expect_single_snippet(item).is_null());
  }

  const json searched = core.call(
      {{"op", "search"}, {"query", "needle"}, {"includeSnippets", true}});
  ASSERT_EQ(searched["items"].size(), 2u);
  EXPECT_NE(ids_of(searched)[0], id_c);
  for (const auto& item : searched["items"]) {
    ASSERT_FALSE(expect_single_snippet(item).is_null());
  }
  const json searched_plain =
      core.call({{"op", "search"}, {"query", "needle"}});
  EXPECT_EQ(ids_of(searched), ids_of(searched_plain));
  for (const auto& item : searched_plain["items"]) {
    EXPECT_FALSE(item.contains("snippets"));
  }
}

TEST(Workspace, ListDocumentsSnippetsReadOnlyWorkerMakesNoWrites) {
  if (::geteuid() == 0) GTEST_SKIP() << "permission failure checks skipped as root";
  TempDir library;
  std::string doc_id;
  {
    Core owner(library.path);
    const json created = owner.call({{"op", "create_document"},
                                     {"title", "Worker Snippets"},
                                     {"kind", "paged"}});
    doc_id = created["document"]["id"];
    const std::string page_id = created["pages"][0]["id"];
    const json page = owner.call({{"op", "get_page"},
                                  {"documentId", doc_id},
                                  {"pageId", page_id}});
    const json page_write{
        {"id", page["id"]},
        {"index", 0},
        {"width", page["width"]},
        {"height", page["height"]},
        {"background", page["background"]},
        {"isNotePage", false},
        {"sourceIndex", nullptr},
        {"sourceAssetId", nullptr},
        {"body", {{"type", "text"}, {"markdown", "worker needle text"}}}};
    owner.call({{"op", "save_document"},
                {"documentId", doc_id},
                {"upsertPages", json::array({page_write})}});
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
    const json listed = worker.call(
        {{"op", "list_documents"}, {"query", "needle"},
         {"includeSnippets", true}});
    ASSERT_EQ(listed["items"].size(), 1u);
    const json snippet = expect_single_snippet(listed["items"][0]);
    ASSERT_FALSE(snippet.is_null());
    EXPECT_EQ(snippet["before"], "worker ");
    EXPECT_EQ(snippet["match"], "needle");
    EXPECT_EQ(snippet["after"], " text");
    const json searched = worker.call(
        {{"op", "search"}, {"query", "NEEDLE"}, {"includeSnippets", true}});
    ASSERT_EQ(searched["items"].size(), 1u);
    const json search_snippet = expect_single_snippet(searched["items"][0]);
    ASSERT_FALSE(search_snippet.is_null());
    EXPECT_EQ(search_snippet["before"], "worker ");
    EXPECT_EQ(search_snippet["match"], "needle");
    EXPECT_EQ(search_snippet["after"], " text");
    EXPECT_CORE_ERROR(worker.call({{"op", "rename_document"},
                                   {"id", doc_id}, {"title", "Changed"}}),
                      "workspace_read_only");
  }
  EXPECT_EQ(snapshot_tree(library.path), files_before);
  EXPECT_FALSE(fs::exists(library.path / "workspace.sqlite-wal"));
  EXPECT_FALSE(fs::exists(library.path / "workspace.sqlite-shm"));
  EXPECT_EQ(read_file_bytes(library.path / "workspace.sqlite"), workspace_before);
  EXPECT_EQ(read_file_bytes(doc_file), doc_before);
  set_readonly_permissions(library.path, false);
  Core reopened(library.path);
  EXPECT_EQ(reopened.call({{"op", "workspace_info"}})["readOnly"], false);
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

TEST(Workspace, SingleInstanceReadOnlyDirectoryOpensReadOnlyCleanly) {
  if (::geteuid() == 0) GTEST_SKIP() << "root bypasses chmod read-only checks";
  TempDir library;
  std::string doc_id;
  {
    Core core(library.path);
    const json created = core.call({{"op", "create_document"},
                                    {"title", "ReadOnly Single"},
                                    {"kind", "paged"}});
    doc_id = created["document"]["id"].get<std::string>();
  }
  // Remove WAL sidecars cleanly and make the entire directory read-only.
  {
    sqlite3* db = nullptr;
    ASSERT_EQ(sqlite3_open((library.path / "workspace.sqlite").string().c_str(), &db),
              SQLITE_OK);
    ASSERT_EQ(sqlite3_exec(db, "PRAGMA journal_mode=DELETE;", nullptr, nullptr, nullptr),
              SQLITE_OK);
    sqlite3_close(db);
  }
  set_readonly_permissions(library.path, true);
  struct RestorePermissions {
    fs::path root;
    ~RestorePermissions() { set_readonly_permissions(root, false); }
  } restore{library.path};

  Core ro(library.path, true);
  const json info = ro.call({{"op", "workspace_info"}});
  EXPECT_EQ(info["readOnly"], true);
  const json list = ro.call({{"op", "list_documents"}});
  ASSERT_EQ(list["items"].size(), 1u);
  EXPECT_EQ(list["items"][0]["id"], doc_id);
  EXPECT_CORE_ERROR(
      ro.call({{"op", "rename_document"}, {"id", doc_id}, {"title", "No"}}),
      "workspace_read_only");
}

TEST(Workspace, BulkPurgePartialFailureCommitsAlreadyDeletedCatalogRows) {
  TempDir library;
  Core core(library.path);
  const std::string doc1 = core.call({{"op", "create_document"},
                                      {"title", "Doc1"},
                                      {"kind", "paged"}})["document"]["id"];
  const std::string doc2 = core.call({{"op", "create_document"},
                                      {"title", "Doc2"},
                                      {"kind", "paged"}})["document"]["id"];
  // Replace doc2's .meowo path with a non-empty directory so deleting doc2 fails
  // after doc1 has already been unlinked.
  const fs::path doc2_path = library.path / "documents" / (doc2 + ".meowo");
  fs::remove(doc2_path);
  fs::create_directory(doc2_path);
  write_binary_file(doc2_path / "blocker", "keep");

  EXPECT_CORE_ERROR(
      core.call({{"op", "bulk_purge_documents"}, {"ids", json::array({doc1, doc2})}}),
      "storage_failed");
  // doc1's catalog entry must already be removed (no ghost row); doc2 remains.
  const json listed = core.call({{"op", "list_documents"}});
  ASSERT_EQ(listed["items"].size(), 1u);
  EXPECT_EQ(listed["items"][0]["id"], doc2);

  fs::remove_all(doc2_path);
}

TEST(Workspace, StrokeOnlySaveFastPathUpdatesTimestampAndKeepsSearchText) {
  TempDir library;
  Core core(library.path);
  const json created = core.call({{"op", "create_document"},
                                  {"title", "FastSave"},
                                  {"kind", "paged"}});
  const std::string doc_id = created["document"]["id"];
  const std::string page_id = created["pages"][0]["id"];
  const json loaded = core.call({{"op", "get_page"},
                                 {"documentId", doc_id},
                                 {"pageId", page_id}});
  const std::string layer_id = loaded["layers"][0]["id"];

  // Save a text element first so catalog search_text contains "SearchAnchor".
  const json text_el{
      {"id", "text-1"}, {"type", "text"}, {"x", 20.0}, {"y", 30.0},
      {"w", 200.0}, {"h", 60.0}, {"markdown", "SearchAnchor"},
      {"fontSize", 16.0}, {"lineHeight", 1.4}, {"color", "#2b2a27"},
      {"align", "left"}, {"opacity", 1.0}};
  core.call({{"op", "save_document"},
             {"documentId", doc_id},
             {"upsertElements", json::array({json{{"id", "text-1"},
                                                  {"layerId", layer_id},
                                                  {"index", 0},
                                                  {"data", text_el}}})}});

  // Now save a stroke-only batch (hits the fast catalog sync path).
  const json stroke_el{
      {"id", "stroke-1"}, {"type", "stroke"}, {"color", "#2b2a27"},
      {"width", 2.5}, {"opacity", 1.0}, {"highlighter", false},
      {"points", json::array({json::array({10.0, 10.0, 0.5}),
                              json::array({50.0, 50.0, 0.5})})}};
  const json saved = core.call(
      {{"op", "save_document"},
       {"documentId", doc_id},
       {"upsertElements", json::array({json{{"id", "stroke-1"},
                                            {"layerId", layer_id},
                                            {"index", 1},
                                            {"data", stroke_el}}})}});
  EXPECT_TRUE(saved.contains("updatedAt"));

  // Search text is preserved and updatedAt is reflected in catalog.
  const json searched = core.call({{"op", "search"}, {"query", "SearchAnchor"}});
  ASSERT_EQ(searched["items"].size(), 1u);
  EXPECT_EQ(searched["items"][0]["id"], doc_id);
  EXPECT_EQ(searched["items"][0]["updatedAt"], saved["updatedAt"]);
}

TEST(Workspace, WorkspaceHealthAndOptimizeReportsIntegrityAndReclaimsWal) {
  TempDir temp;
  Core core(temp.path);
  const json created =
      core.call({{"op", "create_document"}, {"title", "Health Note"}, {"kind", "paged"}});
  const std::string doc_id = created["document"]["id"];
  core.call({{"op", "set_setting"}, {"key", "cover." + doc_id}, {"value", "{\"style\":\"classic\",\"color\":4288432955}"}});

  // Drop an orphan .meowo file in documents/ to verify orphan detection.
  write_binary_file(temp.path / "documents" / "orphan-doc.meowo", "stub");

  const json health = core.call({{"op", "get_workspace_health"}});
  EXPECT_EQ(health["ok"], true);
  EXPECT_EQ(health["orphanDocumentFiles"], 1);
  EXPECT_EQ(health["counts"]["notes"], 1);
  EXPECT_EQ(health["counts"]["documents"], 1);
  EXPECT_GT(health["bytes"]["catalogDb"].get<int64_t>(), 0);
  EXPECT_GT(health["bytes"]["notesTotal"].get<int64_t>(), 0);

  const json opt = core.call({{"op", "optimize_workspace"}});
  EXPECT_EQ(opt["ok"], true);
  EXPECT_GE(opt["reclaimedBytes"].get<int64_t>(), 0);

  // Purging the document also cleans its cover.<id> setting.
  core.call({{"op", "purge_document"}, {"id", doc_id}});
  const json cover_after =
      core.call({{"op", "get_setting"}, {"key", "cover." + doc_id}});
  EXPECT_TRUE(cover_after["value"].is_null());
}

TEST(Workspace, VaultBackupExportInspectCorruptRejectAndAtomicRestore) {
  TempDir temp;
  TempDir out_dir;
  Core core(temp.path);

  const json doc = core.call(
      {{"op", "create_document"}, {"title", "Vault Physics"}, {"kind", "paged"}});
  const std::string doc_id = doc["document"]["id"];
  core.call({{"op", "set_setting"},
             {"key", "cover." + doc_id},
             {"value", "{\"style\":\"leather\",\"color\":4280832583}"}});
  core.call({{"op", "create_flashcard"},
             {"frontMarkdown", "What is $F$?"},
             {"backMarkdown", "$F = ma$"},
             {"deck", "Physics"}});
  core.call({{"op", "create_memo"},
             {"basicMarkdown", "Remember #physics exam"}});

  const fs::path backup_path = out_dir.path / "meowo-vault-test.meowo-vault";
  const json exported = core.call({{"op", "export_workspace_backup"},
                                   {"targetPath", backup_path.string()},
                                   {"overwrite", false}});
  EXPECT_EQ(exported["path"], backup_path.string());
  EXPECT_GT(exported["size"].get<int64_t>(), 1024);
  EXPECT_GE(exported["documentCount"].get<int64_t>(), 2);  // note + memo doc
  EXPECT_TRUE(fs::exists(backup_path));

  // Self-targeting inside active workspace is rejected for both export and restore.
  EXPECT_CORE_ERROR(
      core.call({{"op", "export_workspace_backup"},
                 {"targetPath", (temp.path / "self.meowo-vault").string()},
                 {"overwrite", true}}),
      "bad_request");
  EXPECT_CORE_ERROR(
      core.call({{"op", "restore_workspace_backup"},
                 {"sourcePath", (temp.path / "self.meowo-vault").string()}}),
      "bad_request");

  // overwrite=false rejects existing target without modifying it.
  EXPECT_CORE_ERROR(core.call({{"op", "export_workspace_backup"},
                               {"targetPath", backup_path.string()},
                               {"overwrite", false}}),
                    "target_exists");

  // Inspect verifies magic + all CRC32s cleanly.
  const json inspected = core.call(
      {{"op", "inspect_workspace_backup"}, {"sourcePath", backup_path.string()}});
  EXPECT_EQ(inspected["valid"], true);
  EXPECT_EQ(inspected["version"], 1);
  EXPECT_EQ(inspected["documentCount"], exported["documentCount"]);
  EXPECT_TRUE(inspected["error"].is_null());

  // Corrupting a single payload byte fails CRC32 inspection & restore.
  const fs::path corrupt_path = out_dir.path / "corrupt.meowo-vault";
  fs::copy_file(backup_path, corrupt_path);
  {
    std::fstream f(corrupt_path, std::ios::in | std::ios::out | std::ios::binary);
    ASSERT_TRUE(f.good());
    f.seekg(256);
    char b = 0;
    f.read(&b, 1);
    b ^= 0x5A;
    f.seekp(256);
    f.write(&b, 1);
  }
  const json bad_inspect = core.call(
      {{"op", "inspect_workspace_backup"}, {"sourcePath", corrupt_path.string()}});
  EXPECT_EQ(bad_inspect["valid"], false);
  EXPECT_CORE_ERROR(core.call({{"op", "restore_workspace_backup"},
                               {"sourcePath", corrupt_path.string()}}),
                    "invalid_document_format");

  // Mutate workspace (purge original note, create a different note), then restore!
  core.call({{"op", "purge_document"}, {"id", doc_id}});
  core.call({{"op", "create_document"}, {"title", "Post-Backup Temp"}, {"kind", "paged"}});
  EXPECT_EQ(core.call({{"op", "list_documents"}})["items"].size(), 1u);
  EXPECT_EQ(core.call({{"op", "list_documents"}})["items"][0]["title"], "Post-Backup Temp");

  const json restored = core.call(
      {{"op", "restore_workspace_backup"}, {"sourcePath", backup_path.string()}});
  EXPECT_EQ(restored["restored"], true);
  EXPECT_EQ(restored["documentCount"], exported["documentCount"]);
  EXPECT_TRUE(fs::is_directory(restored["archivePath"].get<std::string>()));

  // Original document, cover setting, flashcard, and memo are all cleanly restored!
  const json docs_after = core.call({{"op", "list_documents"}})["items"];
  ASSERT_EQ(docs_after.size(), 1u);
  EXPECT_EQ(docs_after[0]["id"], doc_id);
  EXPECT_EQ(docs_after[0]["title"], "Vault Physics");
  EXPECT_EQ(core.call({{"op", "get_setting"}, {"key", "cover." + doc_id}})["value"],
            "{\"style\":\"leather\",\"color\":4280832583}");
  EXPECT_EQ(core.call({{"op", "list_flashcards"}})["flashcards"].size(), 1u);
  EXPECT_EQ(core.call({{"op", "list_memos"}})["memos"].size(), 1u);
}

TEST(Workspace, KnowledgeGraphBuildsDocumentMemoTagDeckAndWikiLinkEdges) {
  TempDir temp;
  Core core(temp.path);

  const json book = core.call(
      {{"op", "create_document"}, {"title", "Linear Algebra"}, {"kind", "paged"}});
  const std::string doc_id = book["document"]["id"];
  const json note = core.call(
      {{"op", "create_document"}, {"title", "Eigenvalues"}, {"kind", "paged"}});
  const std::string note_id = note["document"]["id"];

  // Create a memo that references Linear Algebra via sourceRef, links nested [[bad [[Eigenvalues|eigen]], and carries #math tag.
  core.call({{"op", "create_memo"},
             {"basicMarkdown", "See [[bad [[Eigenvalues|eigen]] for proof #math"},
             {"sourceRef", json{{"documentId", doc_id}, {"documentTitle", "Linear Algebra"}}}});

  // Create a flashcard deck linked to Linear Algebra.
  core.call({{"op", "create_flashcard"},
             {"frontMarkdown", "det(A - λI) = 0"},
             {"backMarkdown", "Characteristic polynomial"},
             {"deck", "LA-Deck"},
             {"sourceRef", json{{"documentId", doc_id}}}});

  const json graph = core.call({{"op", "get_knowledge_graph"}});
  EXPECT_EQ(graph["truncated"], false);
  ASSERT_GE(graph["nodes"].size(), 5u);  // 2 docs + 1 memo + 1 #math tag + 1 deck

  bool found_wikilink = false;
  bool found_source_ref = false;
  bool found_tag = false;
  bool found_flashcard = false;
  for (const auto& e : graph["edges"]) {
    const std::string kind = e["kind"];
    if (kind == "wikilink" && e["target"] == "doc:" + note_id) found_wikilink = true;
    if (kind == "sourceRef" && e["target"] == "doc:" + doc_id) found_source_ref = true;
    if (kind == "tag" && e["target"] == "tag:math") found_tag = true;
    if (kind == "flashcard" && e["source"] == "deck:LA-Deck" && e["target"] == "doc:" + doc_id) {
      found_flashcard = true;
    }
  }
  EXPECT_TRUE(found_wikilink);
  EXPECT_TRUE(found_source_ref);
  EXPECT_TRUE(found_tag);
  EXPECT_TRUE(found_flashcard);

  // Inbound [[Wiki-Link]] mention backlinks also surface in list_document_backlinks!
  const json backlinks =
      core.call({{"op", "list_document_backlinks"}, {"documentId", note_id}});
  EXPECT_GE(backlinks["counts"]["memos"].get<int64_t>(), 1);
  ASSERT_GE(backlinks["memos"].size(), 1u);
}

TEST(Workspace, RenameDocumentRefactorsWikiLinksAndSourceRefsPreservingCode) {
  TempDir temp;
  Core core(temp.path);

  const json doc_a = core.call(
      {{"op", "create_document"}, {"title", "Old Algebra"}, {"kind", "paged"}});
  const std::string id_a = doc_a["document"]["id"];
  const json doc_b = core.call(
      {{"op", "create_document"}, {"title", "Study Guide"}, {"kind", "paged"}});
  const std::string id_b = doc_b["document"]["id"];
  const json opened_b = core.call({{"op", "open_document"}, {"id", id_b}});
  const std::string page_b = opened_b["pages"][0]["id"];
  const json full_page_b =
      core.call({{"op", "get_page"}, {"documentId", id_b}, {"pageIndex", 0}});
  const std::string layer_b = full_page_b["layers"][0]["id"];

  // Put [[Old Algebra]] in Doc B's body + text element AND inside inline/fenced code.
  const json body_obj = {
      {"x", 40.0},
      {"y", 40.0},
      {"w", 400.0},
      {"h", 300.0},
      {"fontSize", 14.0},
      {"lineHeight", 1.4},
      {"color", "#111111"},
      {"align", "left"},
      {"opacity", 1.0},
      {"markdown",
       "See [[Old Algebra]] and `[[Old Algebra]]`.\n```\n[[Old Algebra]]\n```"},
  };
  const json text_el = {
      {"id", "txt-1"},
      {"type", "text"},
      {"x", 50.0},
      {"y", 100.0},
      {"w", 240.0},
      {"h", 60.0},
      {"fontSize", 14.0},
      {"lineHeight", 1.4},
      {"color", "#111111"},
      {"align", "left"},
      {"opacity", 1.0},
      {"markdown", "Card ref [[Old Algebra|LA]]"},
  };
  core.call({{"op", "save_document"},
             {"documentId", id_b},
             {"upsertPages", json::array({json{{"id", page_b},
                                               {"index", 0},
                                               {"width", 612.0},
                                               {"height", 792.0},
                                               {"background", "blank"},
                                               {"isNotePage", false},
                                               {"body", body_obj}}})},
             {"upsertElements", json::array({json{{"id", "txt-1"},
                                                  {"layerId", layer_b},
                                                  {"index", 0},
                                                  {"data", text_el}}})}});

  // Create a memo & flashcard linking [[Old Algebra]] + SourceRef.documentTitle.
  const json memo = core.call(
      {{"op", "create_memo"},
       {"basicMarkdown", "Review [[Old Algebra|Intro]] #math"},
       {"sourceRef",
        json{{"documentId", id_a}, {"documentTitle", "Old Algebra"}}}});
  const json fc = core.call(
      {{"op", "create_flashcard"},
       {"frontMarkdown", "From [[Old Algebra]]"},
       {"backMarkdown", "Answer"},
       {"deck", "Math"},
       {"sourceRef",
        json{{"documentId", id_a}, {"documentTitle", "Old Algebra"}}}});

  // Rename Doc A -> "Modern Algebra" and verify zero link rot!
  const json renamed = core.call({{"op", "rename_document"},
                                  {"id", id_a},
                                  {"title", "Modern Algebra"}});
  EXPECT_EQ(renamed["title"], "Modern Algebra");
  EXPECT_EQ(renamed["updatedWikiLinks"].get<int64_t>(), 4);  // memo + fc + body + text

  // Verify Doc B body & text updated while code spans stayed untouched.
  const json page_b_after =
      core.call({{"op", "get_page"}, {"documentId", id_b}, {"pageIndex", 0}});
  EXPECT_EQ(
      page_b_after["body"]["markdown"],
      "See [[Modern Algebra]] and `[[Old Algebra]]`.\n```\n[[Old Algebra]]\n```");
  EXPECT_EQ(page_b_after["layers"][0]["elements"][0]["markdown"],
            "Card ref [[Modern Algebra|LA]]");

  // Verify Memo & Flashcard updated both wiki-links and SourceRef.documentTitle.
  const json memo_after =
      core.call({{"op", "get_memo"}, {"id", memo["memo"]["id"]}})["memo"];
  EXPECT_EQ(memo_after["basicMarkdown"], "Review [[Modern Algebra|Intro]] #math");
  EXPECT_EQ(memo_after["sourceRef"]["documentTitle"], "Modern Algebra");

  const json fcs = core.call({{"op", "list_flashcards"}})["flashcards"];
  ASSERT_EQ(fcs.size(), 1u);
  EXPECT_EQ(fcs[0]["frontMarkdown"], "From [[Modern Algebra]]");
  EXPECT_EQ(fcs[0]["sourceRef"]["documentTitle"], "Modern Algebra");

  // Backlinks & Knowledge Graph remain 100% connected after rename!
  const json backlinks =
      core.call({{"op", "list_document_backlinks"}, {"documentId", id_a}});
  EXPECT_EQ(backlinks["counts"]["mentions"].get<int64_t>(), 1);
  ASSERT_EQ(backlinks["mentioningDocuments"].size(), 1u);
  EXPECT_EQ(backlinks["mentioningDocuments"][0]["id"], id_b);

  // Verify updatedDocumentIds includes doc B and memo backing doc, and memo
  // backing .meowo page body was kept in sync with catalog memos.
  ASSERT_TRUE(renamed.contains("updatedDocumentIds"));
  const auto updated_ids =
      renamed["updatedDocumentIds"].get<std::vector<std::string>>();
  EXPECT_NE(std::find(updated_ids.begin(), updated_ids.end(), id_b),
            updated_ids.end());
  const std::string memo_doc_id = memo["memo"]["documentId"];
  const json memo_page_after = core.call(
      {{"op", "get_page"}, {"documentId", memo_doc_id}, {"pageIndex", 0}});
  EXPECT_EQ(memo_page_after["body"]["markdown"],
            "Review [[Modern Algebra|Intro]] #math");

  // Math spans ($...$, $$...$$) and exact-run multi-backtick spans stay intact,
  // and >256-byte titles truncate SourceRef.documentTitle cleanly so future
  // update_memo calls never fail validation.
  const json math_memo = core.call(
      {{"op", "create_memo"},
       {"basicMarkdown",
        "Keep $f([[Modern Algebra]])$ and `` `x` [[Modern Algebra]] `` and "
        "rewrite [[Modern Algebra]]."},
       {"sourceRef",
        json{{"documentId", id_a}, {"documentTitle", "Modern Algebra"}}}});
  const std::string long_title(320, 'A');
  const json long_renamed = core.call(
      {{"op", "rename_document"}, {"id", id_a}, {"title", long_title}});
  EXPECT_EQ(long_renamed["title"], long_title);
  const json math_memo_after =
      core.call({{"op", "get_memo"}, {"id", math_memo["memo"]["id"]}})["memo"];
  EXPECT_EQ(
      math_memo_after["basicMarkdown"],
      "Keep $f([[Modern Algebra]])$ and `` `x` [[Modern Algebra]] `` and "
      "rewrite [[" + long_title + "]].");
  EXPECT_LE(math_memo_after["sourceRef"]["documentTitle"].get<std::string>().size(),
            256u);
  // Updating the memo afterwards must succeed (SourceRef title <= 256B).
  EXPECT_NO_THROW(core.call({{"op", "update_memo"},
                             {"id", math_memo["memo"]["id"]},
                             {"pinned", true}}));

  // Ambiguous duplicate title guard: when two docs share "Dup Title", renaming
  // one updates exact-ID SourceRefs without corrupting [[Dup Title]] links.
  const json dup1 = core.call(
      {{"op", "create_document"}, {"title", "Dup Title"}, {"kind", "paged"}});
  const json dup2 = core.call(
      {{"op", "create_document"}, {"title", "Dup Title"}, {"kind", "paged"}});
  const std::string dup1_id = dup1["document"]["id"];
  const json dup_memo = core.call(
      {{"op", "create_memo"},
       {"basicMarkdown", "Ambiguous [[Dup Title]]"},
       {"sourceRef",
        json{{"documentId", dup1_id}, {"documentTitle", "Dup Title"}}}});
  const json dup_renamed = core.call(
      {{"op", "rename_document"}, {"id", dup1_id}, {"title", "Unique One"}});
  EXPECT_EQ(dup_renamed["updatedWikiLinks"].get<int64_t>(), 0);
  const json dup_memo_after =
      core.call({{"op", "get_memo"}, {"id", dup_memo["memo"]["id"]}})["memo"];
  EXPECT_EQ(dup_memo_after["basicMarkdown"], "Ambiguous [[Dup Title]]");
  EXPECT_EQ(dup_memo_after["sourceRef"]["documentTitle"], "Unique One");
  (void)dup2;
}

TEST(Workspace, PageAnchoredWikiLinksGraphBacklinksAndRenamePreservation) {
  TempDir temp;
  Core core(temp.path);

  const json book_note = core.call(
      {{"op", "create_document"}, {"title", "Old Algebra"}, {"kind", "paged"}});
  const std::string book_id = book_note["document"]["id"];
  const json csharp_note = core.call(
      {{"op", "create_document"}, {"title", "C# Basics"}, {"kind", "paged"}});
  const std::string csharp_id = csharp_note["document"]["id"];

  const json memo = core.call(
      {{"op", "create_memo"},
       {"basicMarkdown",
        "Check [[Old Algebra#p3]], [[Old Algebra#p3@16,24,84,60]], [[Old Algebra#p3|Fig 1]], and [[C# Basics#p2]]."}});

  // Backlinks resolve anchored links (including @l,t,r,b region anchors) to base titles.
  const json alg_bl =
      core.call({{"op", "list_document_backlinks"}, {"documentId", book_id}});
  EXPECT_EQ(alg_bl["counts"]["memos"].get<int64_t>(), 1);
  const json cs_bl =
      core.call({{"op", "list_document_backlinks"}, {"documentId", csharp_id}});
  EXPECT_EQ(cs_bl["counts"]["memos"].get<int64_t>(), 1);

  // Knowledge Graph edges connect memo to both anchored targets.
  const json graph = core.call({{"op", "get_knowledge_graph"}});
  bool found_alg_edge = false;
  bool found_cs_edge = false;
  for (const auto& edge : graph["edges"]) {
    const std::string target = edge["target"];
    if (target == "doc:" + book_id) found_alg_edge = true;
    if (target == "doc:" + csharp_id) found_cs_edge = true;
  }
  EXPECT_TRUE(found_alg_edge);
  EXPECT_TRUE(found_cs_edge);

  // Renaming preserves `#p3`, `#p3@16,24,84,60`, `|Fig 1`, and literal `#` in "C# Basics#p2"!
  const json r1 = core.call({{"op", "rename_document"},
                             {"id", book_id},
                             {"title", "Modern Algebra"}});
  EXPECT_EQ(r1["updatedWikiLinks"].get<int64_t>(), 3);
  const json r2 = core.call({{"op", "rename_document"},
                             {"id", csharp_id},
                             {"title", "C# Advanced"}});
  EXPECT_EQ(r2["updatedWikiLinks"].get<int64_t>(), 1);

  const json memo_after =
      core.call({{"op", "get_memo"}, {"id", memo["memo"]["id"]}})["memo"];
  EXPECT_EQ(
      memo_after["basicMarkdown"],
      "Check [[Modern Algebra#p3]], [[Modern Algebra#p3@16,24,84,60]], [[Modern Algebra#p3|Fig 1]], and [[C# Advanced#p2]].");

  // Document literally named "Sprint #p2" matches directly for backlinks,
  // graph edges, and rename refactoring without stripping #p2.
  const json literal_doc = core.call(
      {{"op", "create_document"}, {"title", "Sprint #p2"}, {"kind", "paged"}});
  const std::string lit_id = literal_doc["document"]["id"];
  const json lit_memo = core.call(
      {{"op", "create_memo"}, {"basicMarkdown", "Track [[Sprint #p2]] now."}});
  const json lit_bl =
      core.call({{"op", "list_document_backlinks"}, {"documentId", lit_id}});
  EXPECT_EQ(lit_bl["counts"]["memos"].get<int64_t>(), 1);
  const json lit_renamed = core.call(
      {{"op", "rename_document"}, {"id", lit_id}, {"title", "Sprint Two"}});
  EXPECT_EQ(lit_renamed["updatedWikiLinks"].get<int64_t>(), 1);
  const json lit_memo_after =
      core.call({{"op", "get_memo"}, {"id", lit_memo["memo"]["id"]}})["memo"];
  EXPECT_EQ(lit_memo_after["basicMarkdown"], "Track [[Sprint Two]] now.");
}

TEST(Workspace, ConnectorElementEndpointValidationRejectsInvalidAndPreservesValid) {
  TempDir temp;
  Core core(temp.path);

  const json doc = core.call(
      {{"op", "create_document"}, {"title", "Board"}, {"kind", "infinite"}});
  const std::string doc_id = doc["document"]["id"];
  const json page =
      core.call({{"op", "get_page"}, {"documentId", doc_id}, {"pageIndex", 0}});
  const std::string layer_id = page["layers"][0]["id"];

  // Valid stroke connector roundtrips cleanly.
  const json valid_conn = {
      {"id", "conn-1"},
      {"type", "stroke"},
      {"color", "#B4692A"},
      {"width", 2.2},
      {"opacity", 0.9},
      {"highlighter", false},
      {"fromElementId", "card-a"},
      {"toElementId", "card-b"},
      {"points", json::array({json::array({0.0, 0.0, 0.5}),
                              json::array({100.0, 0.0, 0.5})})},
  };
  EXPECT_NO_THROW(core.call(
      {{"op", "save_document"},
       {"documentId", doc_id},
       {"upsertElements", json::array({json{{"id", "conn-1"},
                                            {"layerId", layer_id},
                                            {"index", 0},
                                            {"data", valid_conn}}})}}));
  const json reloaded =
      core.call({{"op", "get_page"}, {"documentId", doc_id}, {"pageIndex", 0}});
  ASSERT_EQ(reloaded["layers"][0]["elements"].size(), 1u);
  EXPECT_EQ(reloaded["layers"][0]["elements"][0]["fromElementId"], "card-a");
  EXPECT_EQ(reloaded["layers"][0]["elements"][0]["toElementId"], "card-b");

  // Reject self-loop (fromElementId == toElementId).
  json self_loop = valid_conn;
  self_loop["id"] = "conn-loop";
  self_loop["toElementId"] = "card-a";
  EXPECT_CORE_ERROR(
      core.call({{"op", "save_document"},
                 {"documentId", doc_id},
                 {"upsertElements", json::array({json{{"id", "conn-loop"},
                                                      {"layerId", layer_id},
                                                      {"index", 1},
                                                      {"data", self_loop}}})}}),
      "bad_request");

  // Reject invalid safe_id (empty string) and non-stroke connector fields.
  json bad_id = valid_conn;
  bad_id["id"] = "conn-bad";
  bad_id["fromElementId"] = "";
  EXPECT_CORE_ERROR(
      core.call({{"op", "save_document"},
                 {"documentId", doc_id},
                 {"upsertElements", json::array({json{{"id", "conn-bad"},
                                                      {"layerId", layer_id},
                                                      {"index", 1},
                                                      {"data", bad_id}}})}}),
      "bad_request");

  const json bad_text = {
      {"id", "txt-bad"},
      {"type", "text"},
      {"x", 10.0},
      {"y", 10.0},
      {"w", 100.0},
      {"h", 40.0},
      {"fontSize", 14.0},
      {"lineHeight", 1.4},
      {"color", "#111111"},
      {"align", "left"},
      {"opacity", 1.0},
      {"markdown", "hi"},
      {"fromElementId", "card-a"},
  };
  EXPECT_CORE_ERROR(
      core.call({{"op", "save_document"},
                 {"documentId", doc_id},
                 {"upsertElements", json::array({json{{"id", "txt-bad"},
                                                      {"layerId", layer_id},
                                                      {"index", 1},
                                                      {"data", bad_text}}})}}),
      "bad_request");
}
