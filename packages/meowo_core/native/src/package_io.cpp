#include "package_io.h"

#include "common/error.h"
#include "common/platform_fs.h"
#include "common/sha256.h"
#include "common/sync_clock.h"
#include "common/zip_stream.h"
#include "document_store.h"

#include <cstring>
#include <fstream>
#include <set>
#include <unordered_map>
#include <unordered_set>
#include <vector>

namespace fs = std::filesystem;

namespace meowo {

namespace {

constexpr uint32_t kStrokesPackMagic = 0x3150534Du;  // "MSP1" LE
constexpr size_t kMaxPackageJsonBytes = 64ull * 1024ull * 1024ull;
constexpr size_t kMaxStrokesPackBytes = 256ull * 1024ull * 1024ull;

inline void write_le32(std::ostream& out, uint32_t v) {
  const uint8_t bytes[4] = {
      static_cast<uint8_t>(v & 0xFFu),
      static_cast<uint8_t>((v >> 8) & 0xFFu),
      static_cast<uint8_t>((v >> 16) & 0xFFu),
      static_cast<uint8_t>((v >> 24) & 0xFFu),
  };
  out.write(reinterpret_cast<const char*>(bytes), 4);
}

bool local_blob_matches_sha256(const fs::path& path, std::string_view sha,
                               uint64_t expected_size) {
  std::error_code ec;
  const auto size = fs::file_size(path, ec);
  if (ec || size != expected_size) return false;
  std::string actual;
  int64_t hashed_size = 0;
  std::string err;
  if (!Sha256::hash_file(path, actual, hashed_size, err)) return false;
  return hashed_size == static_cast<int64_t>(expected_size) && actual == sha;
}

inline uint32_t read_le32(const uint8_t* p) {
  return static_cast<uint32_t>(p[0]) | (static_cast<uint32_t>(p[1]) << 8) |
         (static_cast<uint32_t>(p[2]) << 16) |
         (static_cast<uint32_t>(p[3]) << 24);
}

void validate_target_for_publish(const fs::path& target, bool overwrite) {
  const fs::path parent =
      target.parent_path().empty() ? fs::path(".") : target.parent_path();
  if (!is_directory_path(parent)) {
    throw CoreError("target_directory_missing",
                    "Target directory does not exist");
  }
  std::error_code ec;
  const fs::file_status st = fs::symlink_status(target, ec);
  if (!ec && st.type() != fs::file_type::not_found) {
    if (!overwrite || st.type() != fs::file_type::regular) {
      throw CoreError("target_exists", "Target file already exists");
    }
  }
}

}  // namespace

PackageExportResult export_document_package(
    Database& db, const BlobStore& blobs, const std::string& document_id,
    const fs::path& target_path, bool overwrite,
    const std::function<bool()>& cancel_check) {
  if (path_is_workspace_internal(target_path, blobs.root())) {
    throw CoreError("bad_request",
                    "Export destination cannot target workspace internal files");
  }
  validate_target_for_publish(target_path, overwrite);
  const fs::path parent =
      target_path.parent_path().empty() ? fs::path(".") : target_path.parent_path();

  // Build document.json + strokes.mpt1 + referenced blob list from a single
  // consistent read of workspace.sqlite. Strokes are spooled to a temp file
  // instead of accumulating the entire binary pack in memory.
  json doc_obj;
  std::set<std::string> blob_shas;
  {
    Statement stmt(
        db,
        "SELECT id, title, kind, favorite, created_at, updated_at, paper_json, "
        "brushes_json, cover_json, book_format, source_blob, source_name, "
        "author, original_title, encrypted, page_count, outline_json, "
        "page_labels_json "
        "FROM documents WHERE id = ? AND deleted_at IS NULL LIMIT 1;");
    stmt.bind_text_static(1, document_id);
    if (!stmt.step_row()) {
      throw CoreError("document_not_found", "Document not found");
    }
    doc_obj = json{
        {"id", stmt.column_text(0)},
        {"title", stmt.column_text(1)},
        {"kind", stmt.column_text(2)},
        {"favorite", stmt.column_int(3) != 0},
        {"createdAt", stmt.column_int64(4)},
        {"updatedAt", stmt.column_int64(5)},
        {"paper", json::parse(stmt.column_text(6), nullptr, false)},
        {"brushes", json::parse(stmt.column_text(7), nullptr, false)},
        {"cover", stmt.is_null(8)
                      ? json(nullptr)
                      : json::parse(stmt.column_text(8), nullptr, false)},
        {"bookFormat", stmt.is_null(9) ? json(nullptr) : json(stmt.column_text(9))},
        {"sourceBlob", stmt.is_null(10) ? json(nullptr) : json(stmt.column_text(10))},
        {"sourceName", stmt.is_null(11) ? json(nullptr) : json(stmt.column_text(11))},
        {"author", stmt.column_text(12)},
        {"originalTitle", stmt.column_text(13)},
        {"encrypted", stmt.column_int(14) != 0},
        {"pageCount", stmt.column_int(15)},
        {"outline", stmt.is_null(16)
                        ? json(nullptr)
                        : json::parse(stmt.column_text(16), nullptr, false)},
        {"pageLabels", stmt.is_null(17)
                           ? json(nullptr)
                           : json::parse(stmt.column_text(17), nullptr, false)},
    };
    if (!stmt.is_null(10)) {
      const std::string sha = stmt.column_text(10);
      if (Sha256::is_valid_hex(sha)) blob_shas.insert(sha);
    }
  }

  // Pages + layers + elements + streamed binary stroke pack.
  const fs::path strokes_temp_path =
      parent / (target_path.filename().string() + ".sp-" + new_uuidv7());
  TempPath strokes_guard(strokes_temp_path);
  std::ofstream strokes_out(
      strokes_temp_path, std::ios::binary | std::ios::trunc);
  if (!strokes_out) {
    throw CoreError("storage_export_failed",
                    "Unable to create temporary stroke pack for export");
  }
  write_le32(strokes_out, kStrokesPackMagic);
  write_le32(strokes_out, 0);  // placeholder stroke count
  uint32_t stroke_count = 0;

  // Spool page JSON alongside the stroke pack so very large documents are
  // exported with bounded memory instead of holding every page in RAM.
  const fs::path pages_spool_path =
      parent / (target_path.filename().string() + ".pages-" + new_uuidv7());
  TempPath pages_spool_guard(pages_spool_path);
  std::ofstream pages_spool(
      pages_spool_path, std::ios::binary | std::ios::trunc);
  if (!pages_spool) {
    throw CoreError("storage_export_failed",
                    "Unable to create temporary page spool for export");
  }
  bool first_page = true;
  {
    const bool has_page_title = pages_has_title_column(db);
    Statement p_stmt(
        db,
        has_page_title
            ? "SELECT id, sort_key, page_index, width, height, background, "
              "is_note_page, source_index, margin_json, title FROM pages "
              "WHERE document_id = ? AND deleted_at IS NULL "
              "ORDER BY page_index, sort_key, id;"
            : "SELECT id, sort_key, page_index, width, height, background, "
              "is_note_page, source_index, margin_json, '' FROM pages "
              "WHERE document_id = ? AND deleted_at IS NULL "
              "ORDER BY page_index, sort_key, id;");
    p_stmt.bind_text_static(1, document_id);

    Statement l_stmt(
        db,
        "SELECT id, sort_key, layer_index, name, visible, locked, opacity "
        "FROM layers WHERE page_id = ? AND deleted_at IS NULL "
        "ORDER BY layer_index, sort_key, id;");

    Statement e_stmt(
        db,
        "SELECT id, sort_key, element_index, kind, data_json, points_blob, "
        "blob_sha256 FROM elements "
        "WHERE layer_id = ? AND deleted_at IS NULL "
        "ORDER BY element_index, sort_key, id;");

    while (p_stmt.step_row()) {
      if (cancel_check && cancel_check()) {
        throw CoreError("cancelled", "Export cancelled");
      }
      const std::string pid = p_stmt.column_text(0);
      json page_obj{
          {"id", pid},
          {"sortKey", p_stmt.column_text(1)},
          {"index", p_stmt.column_int(2)},
          {"width", p_stmt.column_double(3)},
          {"height", p_stmt.column_double(4)},
          {"background", p_stmt.column_text(5)},
          {"isNotePage", p_stmt.column_int(6) != 0},
          {"sourceIndex",
           p_stmt.is_null(7) ? json(nullptr) : json(p_stmt.column_int(7))},
          {"margins", json::parse(p_stmt.column_text(8), nullptr, false)},
      };
      if (!p_stmt.is_null(9)) {
        const std::string title = p_stmt.column_text(9);
        if (!title.empty()) page_obj["title"] = title;
      }

      json layers_arr = json::array();
      l_stmt.reset();
      l_stmt.bind_text_static(1, pid);
      while (l_stmt.step_row()) {
        const std::string lid = l_stmt.column_text(0);
        json layer_obj{
            {"id", lid},
            {"sortKey", l_stmt.column_text(1)},
            {"index", l_stmt.column_int(2)},
            {"name", l_stmt.column_text(3)},
            {"visible", l_stmt.column_int(4) != 0},
            {"locked", l_stmt.column_int(5) != 0},
            {"opacity", l_stmt.column_double(6)},
        };

        json elems_arr = json::array();
        e_stmt.reset();
        e_stmt.bind_text_static(1, lid);
        while (e_stmt.step_row()) {
          const std::string eid = e_stmt.column_text(0);
          const std::string kind = e_stmt.column_text(3);
          json el_obj{
              {"id", eid},
              {"sortKey", e_stmt.column_text(1)},
              {"index", e_stmt.column_int(2)},
              {"kind", kind},
              {"data", json::parse(e_stmt.column_text(4), nullptr, false)},
          };
          if (kind == "stroke" && !e_stmt.is_null(5)) {
            const auto [ptr, len] = e_stmt.column_blob_view(5);
            write_le32(strokes_out, static_cast<uint32_t>(eid.size()));
            strokes_out.write(eid.data(),
                              static_cast<std::streamsize>(eid.size()));
            write_le32(strokes_out, static_cast<uint32_t>(len));
            if (len > 0) {
              strokes_out.write(reinterpret_cast<const char*>(ptr),
                                static_cast<std::streamsize>(len));
            }
            if (!strokes_out) {
              throw CoreError("storage_export_failed",
                              "Unable to write temporary stroke pack for export");
            }
            ++stroke_count;
          }
          if (!e_stmt.is_null(6)) {
            const std::string sha = e_stmt.column_text(6);
            if (Sha256::is_valid_hex(sha)) {
              el_obj["blobSha256"] = sha;
              blob_shas.insert(sha);
            }
          }
          elems_arr.push_back(std::move(el_obj));
        }
        layer_obj["elements"] = std::move(elems_arr);
        layers_arr.push_back(std::move(layer_obj));
      }
      page_obj["layers"] = std::move(layers_arr);
      if (!first_page) pages_spool.put(',');
      first_page = false;
      pages_spool << json_dump(page_obj);
      if (!pages_spool) {
        throw CoreError("storage_export_failed",
                        "Unable to write temporary page spool for export");
      }
    }
  }
  pages_spool.close();
  if (!pages_spool) {
    throw CoreError("storage_export_failed",
                    "Unable to close temporary page spool for export");
  }

  // Patch stroke count header and finish spooling.
  strokes_out.seekp(4, std::ios::beg);
  write_le32(strokes_out, stroke_count);
  strokes_out.flush();
  if (!strokes_out) {
    throw CoreError("storage_export_failed",
                    "Unable to finish temporary stroke pack for export");
  }
  strokes_out.close();
  if (!strokes_out) {
    throw CoreError("storage_export_failed",
                    "Unable to close temporary stroke pack for export");
  }

  // Bookmarks.
  json bookmarks_arr = json::array();
  {
    Statement stmt(
        db,
        "SELECT id, page_id, anchor_json, label, created_at, updated_at "
        "FROM bookmarks WHERE document_id = ? AND deleted_at IS NULL "
        "ORDER BY created_at ASC;");
    stmt.bind_text_static(1, document_id);
    while (stmt.step_row()) {
      bookmarks_arr.push_back(json{
          {"id", stmt.column_text(0)},
          {"pageId", stmt.is_null(1) ? json(nullptr) : json(stmt.column_text(1))},
          {"anchorJson",
           stmt.is_null(2) ? json(nullptr) : json(stmt.column_text(2))},
          {"label", stmt.column_text(3)},
          {"createdAt", stmt.column_int64(4)},
          {"updatedAt", stmt.column_int64(5)},
      });
    }
  }

  // EPUB annotations.
  json epub_anns_arr = json::array();
  {
    Statement stmt(
        db,
        "SELECT id, chapter_index, start_offset, end_offset, quote_prefix, "
        "quote_exact, quote_suffix, color, style, note_markdown, created_at, "
        "updated_at FROM epub_annotations "
        "WHERE document_id = ? AND deleted_at IS NULL "
        "ORDER BY chapter_index, start_offset, id;");
    stmt.bind_text_static(1, document_id);
    while (stmt.step_row()) {
      epub_anns_arr.push_back(json{
          {"id", stmt.column_text(0)},
          {"chapterIndex", stmt.column_int(1)},
          {"startOffset", stmt.column_int(2)},
          {"endOffset", stmt.column_int(3)},
          {"quotePrefix", stmt.column_text(4)},
          {"quoteExact", stmt.column_text(5)},
          {"quoteSuffix", stmt.column_text(6)},
          {"color", stmt.column_int64(7)},
          {"style", stmt.column_text(8)},
          {"noteMarkdown", stmt.column_text(9)},
          {"createdAt", stmt.column_int64(10)},
          {"updatedAt", stmt.column_int64(11)},
      });
    }
  }

  // Outline pages (for kind == 'outline').
  json outline_pages_arr = json::array();
  if (doc_obj.value("kind", "") == "outline" &&
      table_exists(db, "outline_pages")) {
    Statement os(
        db,
        "SELECT id, parent_id, sort_key, title, icon, cover_json, "
        "content_markdown, pinned, is_template, archived_at, trashed_at, "
        "created_at, updated_at FROM outline_pages "
        "WHERE document_id = ? AND deleted_at IS NULL "
        "ORDER BY sort_key ASC, created_at ASC, id ASC;");
    os.bind_text_static(1, document_id);
    while (os.step_row()) {
      outline_pages_arr.push_back(json{
          {"id", os.column_text(0)},
          {"parentId", os.is_null(1) ? json(nullptr) : json(os.column_text(1))},
          {"sortKey", os.column_text(2)},
          {"title", os.column_text(3)},
          {"icon", os.column_text(4)},
          {"coverJson", os.is_null(5) ? json(nullptr) : json(os.column_text(5))},
          {"contentMarkdown", os.column_text(6)},
          {"pinned", os.column_int(7) != 0},
          {"isTemplate", os.column_int(8) != 0},
          {"archivedAt", os.is_null(9) ? json(nullptr) : json(os.column_int64(9))},
          {"trashedAt", os.is_null(10) ? json(nullptr) : json(os.column_int64(10))},
          {"createdAt", os.column_int64(11)},
          {"updatedAt", os.column_int64(12)},
      });
    }
    Statement bs(
        db,
        "SELECT DISTINCT blob_sha256 FROM outline_page_blobs "
        "WHERE document_id = ?;");
    bs.bind_text_static(1, document_id);
    while (bs.step_row()) {
      const std::string sha = bs.column_text(0);
      if (Sha256::is_valid_hex(sha)) blob_shas.insert(sha);
    }
  }

  // Collect blob metadata for manifest & smart compression.
  json blobs_meta = json::object();
  std::vector<BlobRecord> blob_records;
  for (const auto& sha : blob_shas) {
    const auto rec = blobs.get_record(db, sha);
    if (!rec || rec->local_state != "local" || !blobs.has_local_file(sha)) {
      throw CoreError("blob_not_downloaded",
                      "Referenced blob is not available locally: " + sha);
    }
    blobs_meta[sha] = json{{"size", rec->size},
                           {"mime", rec->mime},
                           {"kind", rec->kind}};
    blob_records.push_back(*rec);
  }

  const fs::path doc_json_path =
      parent / (target_path.filename().string() + ".doc-" + new_uuidv7());
  TempPath doc_json_guard(doc_json_path);
  {
    std::ofstream doc_out(
        doc_json_path, std::ios::binary | std::ios::trunc);
    if (!doc_out) {
      throw CoreError("storage_export_failed",
                      "Unable to create temporary document JSON for export");
    }
    std::ifstream pages_in(pages_spool_path, std::ios::binary);
    if (!pages_in) {
      throw CoreError("storage_export_failed",
                      "Unable to read temporary page spool for export");
    }
    doc_out << "{\"bookmarks\":" << json_dump(bookmarks_arr)
            << ",\"blobs\":" << json_dump(blobs_meta)
            << ",\"document\":" << json_dump(doc_obj)
            << ",\"epubAnnotations\":" << json_dump(epub_anns_arr)
            << ",\"format\":\"meowo-doc-zip\""
            << ",\"outlinePages\":" << json_dump(outline_pages_arr)
            << ",\"pages\":[";
    if (fs::file_size(pages_spool_path) > 0) {
      doc_out << pages_in.rdbuf();
    }
    doc_out << "],\"schemaVersion\":" << kWorkspaceSchemaVNext << "}";
    doc_out.flush();
    if (!doc_out) {
      throw CoreError("storage_export_failed",
                      "Unable to write temporary document JSON for export");
    }
  }

  // Stream into exclusive temp ZIP file next to target_path.
  const fs::path temp_path =
      parent / (target_path.filename().string() + ".tmp-" + new_uuidv7());
  TempPath guard(temp_path);

  ZipWriter writer;
  writer.open(temp_path, false);

  json manifest_entries = json::array();
  const auto record_stat = [&](const ZipWriteEntryStats& st) {
    manifest_entries.push_back(json{
        {"name", st.name},
        {"size", st.uncompressed_size},
        {"sha256", st.sha256},
    });
  };

  record_stat(writer.write_file("document.json", doc_json_path,
                                ZipCompression::kDeflate));
  record_stat(writer.write_file("strokes.mpt1", strokes_temp_path,
                                ZipCompression::kDeflate, cancel_check));

  for (const auto& rec : blob_records) {
    const std::string entry_name = "blobs/" + rec.sha256;
    const ZipCompression method =
        ZipWriter::smart_compression_for_mime(rec.mime, "");
    const ZipWriteEntryStats st = writer.write_file(
        entry_name, blobs.path_for(rec.sha256), method, cancel_check);
    if (st.sha256 != rec.sha256) {
      throw CoreError("invalid_document_format",
                      "Local blob failed SHA-256 verification during export");
    }
    record_stat(st);
  }

  const json manifest{
      {"format", "meowo-doc-zip"},
      {"version", 1},
      {"schemaVersion", kWorkspaceSchemaVNext},
      {"createdAt", now_ms()},
      {"entries", std::move(manifest_entries)},
  };
  writer.write_string("manifest.json", json_dump(manifest),
                      ZipCompression::kDeflate);
  const uint64_t final_size = writer.finish();

  std::string err;
  const PublishStatus pub =
      publish_temp_file(temp_path, target_path, overwrite, err);
  if (pub == PublishStatus::kExists) {
    throw CoreError("target_exists", "Target file already exists");
  }
  if (pub != PublishStatus::kOk) {
    throw CoreError("storage_export_failed",
                    "Unable to publish exported package: " + err);
  }
  guard.release();

  return PackageExportResult{target_path.string(),
                             static_cast<int64_t>(final_size),
                             static_cast<int64_t>(blob_records.size())};
}

json import_document_package(
    Database& db, BlobStore& blobs, SyncMetaState& sync,
    const fs::path& source_path, const std::optional<std::string>& folder_id,
    const std::function<bool()>& cancel_check) {
  ZipReader reader;
  reader.open(source_path);

  const ZipReadEntry* manifest_entry = reader.find("manifest.json");
  const ZipReadEntry* doc_entry = reader.find("document.json");
  const ZipReadEntry* strokes_entry = reader.find("strokes.mpt1");
  if (!manifest_entry || !doc_entry || !strokes_entry) {
    throw CoreError("invalid_document_format",
                    "Package is missing required entries (manifest/document/strokes)");
  }

  const std::string manifest_raw =
      reader.read_entry_bytes(*manifest_entry, 8ull * 1024ull * 1024ull);
  const json manifest = json::parse(manifest_raw, nullptr, false);
  if (manifest.is_discarded() || !manifest.is_object() ||
      manifest.value("format", "") != "meowo-doc-zip" ||
      !manifest.contains("entries") || !manifest["entries"].is_array()) {
    throw CoreError("invalid_document_format", "Invalid package manifest.json");
  }

  std::unordered_map<std::string, std::pair<uint64_t, std::string>> expected_hashes;
  for (const auto& item : manifest["entries"]) {
    if (!item.is_object() || !item.contains("name") || !item["name"].is_string() ||
        !item.contains("sha256") || !item["sha256"].is_string() ||
        !item.contains("size") || !item["size"].is_number_unsigned()) {
      throw CoreError("invalid_document_format",
                      "Malformed manifest entry in package");
    }
    const std::string name = item["name"].get<std::string>();
    const std::string sha = item["sha256"].get<std::string>();
    if (!Sha256::is_valid_hex(sha)) {
      throw CoreError("invalid_document_format",
                      "Invalid SHA-256 in package manifest");
    }
    expected_hashes[name] = {item["size"].get<uint64_t>(), sha};
  }

  // Read & verify document.json.
  std::string doc_sha;
  const std::string doc_raw =
      reader.read_entry_bytes(*doc_entry, kMaxPackageJsonBytes, &doc_sha);
  if (!expected_hashes.count("document.json") ||
      expected_hashes["document.json"].second != doc_sha ||
      expected_hashes["document.json"].first != doc_raw.size()) {
    throw CoreError("invalid_document_format",
                    "document.json failed SHA-256 verification");
  }
  const json pkg = json::parse(doc_raw, nullptr, false);
  if (pkg.is_discarded() || !pkg.is_object() || !pkg.contains("document") ||
      !pkg["document"].is_object() || !pkg.contains("pages") ||
      !pkg["pages"].is_array()) {
    throw CoreError("invalid_document_format", "Invalid document.json payload");
  }

  // Read & verify strokes.mpt1.
  std::string strokes_sha;
  const std::string strokes_raw =
      reader.read_entry_bytes(*strokes_entry, kMaxStrokesPackBytes, &strokes_sha);
  if (!expected_hashes.count("strokes.mpt1") ||
      expected_hashes["strokes.mpt1"].second != strokes_sha ||
      expected_hashes["strokes.mpt1"].first != strokes_raw.size()) {
    throw CoreError("invalid_document_format",
                    "strokes.mpt1 failed SHA-256 verification");
  }

  std::unordered_map<std::string, std::vector<uint8_t>> strokes_by_old_id;
  if (strokes_raw.size() < 8) {
    throw CoreError("invalid_document_format", "Truncated strokes.mpt1");
  }
  const auto* sb = reinterpret_cast<const uint8_t*>(strokes_raw.data());
  if (read_le32(sb) != kStrokesPackMagic) {
    throw CoreError("invalid_document_format", "Invalid strokes.mpt1 magic");
  }
  const uint32_t stroke_cnt = read_le32(sb + 4);
  size_t pos = 8;
  for (uint32_t i = 0; i < stroke_cnt; ++i) {
    if (pos + 4 > strokes_raw.size()) {
      throw CoreError("invalid_document_format", "Truncated stroke id length");
    }
    const uint32_t id_len = read_le32(sb + pos);
    pos += 4;
    if (id_len == 0 || id_len > 128 || pos + id_len + 4 > strokes_raw.size()) {
      throw CoreError("invalid_document_format", "Corrupt stroke id in package");
    }
    std::string old_id(reinterpret_cast<const char*>(sb + pos), id_len);
    pos += id_len;
    const uint32_t blob_len = read_le32(sb + pos);
    pos += 4;
    if (blob_len > strokes_raw.size() - pos) {
      throw CoreError("invalid_document_format", "Truncated stroke blob");
    }
    uint32_t pt_cnt = 0;
    if (!validate_mpt1_blob(sb + pos, blob_len, pt_cnt)) {
      throw CoreError("invalid_document_format", "Corrupt MPT1 stroke blob");
    }
    if (strokes_by_old_id.count(old_id)) {
      throw CoreError("invalid_document_format",
                      "Duplicate stroke id in strokes.mpt1");
    }
    strokes_by_old_id.emplace(std::move(old_id),
                              std::vector<uint8_t>(sb + pos, sb + pos + blob_len));
    pos += blob_len;
  }
  if (pos != strokes_raw.size()) {
    throw CoreError("invalid_document_format", "Trailing bytes in strokes.mpt1");
  }

  // Extract & verify all referenced blobs into staging temp files first.
  const json blobs_meta =
      pkg.contains("blobs") && pkg["blobs"].is_object() ? pkg["blobs"]
                                                        : json::object();
  struct StagedBlob {
    std::string sha256;
    int64_t size = 0;
    std::string mime;
    std::string kind;
    fs::path temp_path;
    bool already_local = false;
  };
  std::vector<StagedBlob> staged;
  std::vector<TempPath> guards;

  const auto blob_available = [&](const std::string& sha) {
    return blobs_meta.contains(sha);
  };
  const auto require_blob_reference = [&](const std::string& sha,
                                          const char* label) {
    if (!Sha256::is_valid_hex(sha)) {
      throw CoreError("invalid_document_format",
                      std::string("Invalid ") + label + " SHA-256");
    }
    if (!blob_available(sha)) {
      throw CoreError("invalid_document_format",
                      std::string("Package missing referenced blob for ") +
                          label + ": " + sha);
    }
  };
  const auto is_lower_hex64 = [](std::string_view s) {
    if (s.size() != 64) return false;
    for (char c : s) {
      if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f'))) return false;
    }
    return true;
  };
  {
    const json& doc = pkg["document"];
    if (doc.contains("sourceBlob") && doc["sourceBlob"].is_string()) {
      require_blob_reference(doc["sourceBlob"].get<std::string>(),
                             "document sourceBlob");
    }
    for (const auto& p : pkg["pages"]) {
      if (!p.is_object() || !p.contains("layers") || !p["layers"].is_array()) {
        continue;
      }
      for (const auto& l : p["layers"]) {
        if (!l.is_object() || !l.contains("elements") ||
            !l["elements"].is_array()) {
          continue;
        }
        for (const auto& e : l["elements"]) {
          if (!e.is_object()) continue;
          const json& data =
              e.contains("data") && e["data"].is_object() ? e["data"]
                                                          : json::object();
          const std::string kind = e.value("kind", "");
          const std::string data_type = data.value("type", "");
          if (!kind.empty() && !data_type.empty() && kind != data_type) {
            throw CoreError("invalid_document_format",
                            "Element kind does not match element data type");
          }
          const std::string effective_kind =
              kind.empty() ? data_type : kind;
          if ((effective_kind == "image" || effective_kind == "attachment") &&
              data.contains("assetId") && data["assetId"].is_string()) {
            const std::string asset_id = data["assetId"].get<std::string>();
            if (!asset_id.empty()) {
              require_blob_reference(asset_id, "element assetId");
            }
          }
        }
      }
    }
    if (doc.value("kind", "") == "outline" &&
        pkg.contains("outlinePages") && pkg["outlinePages"].is_array()) {
      for (const auto& op : pkg["outlinePages"]) {
        if (!op.is_object()) continue;
        const std::string md = op.value("contentMarkdown", "");
        size_t pos = 0;
        constexpr std::string_view kScheme = "meowo-blob://";
        while ((pos = md.find(kScheme, pos)) != std::string::npos) {
          const size_t sha_start = pos + kScheme.size();
          if (sha_start + 64 <= md.size()) {
            const std::string cand = md.substr(sha_start, 64);
            if (is_lower_hex64(cand)) {
              require_blob_reference(cand, "outline markdown blob");
            }
          }
          pos = sha_start;
        }
        if (op.contains("coverJson") && op["coverJson"].is_string()) {
          const json cov =
              json::parse(op["coverJson"].get<std::string>(), nullptr, false);
          if (cov.is_object() && cov.value("type", "") == "blob" &&
              cov.contains("value") && cov["value"].is_string()) {
            const std::string sha = cov["value"].get<std::string>();
            if (is_lower_hex64(sha)) {
              require_blob_reference(sha, "outline cover blob");
            }
          }
        }
      }
    }
  }

  ensure_directory(blobs.tmp_dir(), "storage_failed");
  for (const auto& kv : blobs_meta.items()) {
    if (cancel_check && cancel_check()) {
      throw CoreError("cancelled", "Import cancelled");
    }
    const std::string sha = kv.key();
    if (!Sha256::is_valid_hex(sha) || !kv.value().is_object()) {
      throw CoreError("invalid_document_format", "Invalid blob entry metadata");
    }
    const std::string entry_name = "blobs/" + sha;
    const ZipReadEntry* be = reader.find(entry_name);
    if (!be || !expected_hashes.count(entry_name) ||
        expected_hashes[entry_name].second != sha) {
      throw CoreError("invalid_document_format",
                      "Package missing verified blob: " + sha);
    }
    const std::string mime =
        kv.value().value("mime", "application/octet-stream");
    const std::string bkind = kv.value().value("kind", "attachment");
    if (!BlobStore::is_valid_kind(bkind)) {
      throw CoreError("invalid_document_format", "Invalid blob kind: " + bkind);
    }
    const int64_t limit = BlobStore::max_bytes_for_kind(bkind);

    const fs::path existing_path = blobs.path_for(sha);
    const bool local_matches =
        blobs.has_local_file(sha) &&
        local_blob_matches_sha256(existing_path, sha, be->uncompressed_size);
    if (local_matches) {
      // Verify entry integrity even when deduped locally.
      const std::string actual = reader.verify_entry_sha256(
          *be, static_cast<uint64_t>(limit), cancel_check);
      if (actual != sha) {
        throw CoreError("invalid_document_format",
                        "Blob failed SHA-256 verification: " + sha);
      }
      staged.push_back(StagedBlob{sha, static_cast<int64_t>(be->uncompressed_size),
                                  mime, bkind, {}, true});
    } else {
      const fs::path tp = blobs.tmp_dir() / ("pkg-" + new_uuidv7() + ".part");
      guards.emplace_back(tp);
      std::string actual;
      const uint64_t written = reader.extract_entry_to_file(
          *be, tp, static_cast<uint64_t>(limit), actual, cancel_check);
      if (actual != sha) {
        throw CoreError("invalid_document_format",
                        "Extracted blob failed SHA-256 check: " + sha);
      }
      staged.push_back(StagedBlob{sha, static_cast<int64_t>(written), mime,
                                  bkind, tp, false});
    }
  }

  // Commit everything into workspace.sqlite inside a single atomic transaction.
  Transaction tx(db);
  SyncMetaState next_sync = sync;
  BlobStore::PublishRollback published_blobs;

  for (size_t i = 0; i < staged.size(); ++i) {
    auto& sb_item = staged[i];
    if (sb_item.already_local) {
      blobs.register_local_blob(db, sb_item.sha256, sb_item.size, sb_item.mime,
                                sb_item.kind, false);
    } else {
      blobs.adopt_temp_file(db, sb_item.temp_path, sb_item.sha256, sb_item.size,
                            sb_item.mime, sb_item.kind, false,
                            &published_blobs);
    }
  }
  for (auto& g : guards) g.release();

  const json& doc = pkg["document"];
  const std::string kind = doc.value("kind", "paged");
  if (kind != "paged" && kind != "infinite" && kind != "book" &&
      kind != "outline") {
    throw CoreError("invalid_document_format", "Invalid document kind");
  }
  const std::string new_doc_id = new_uuidv7();
  const std::string title = validate_title(doc.value("title", "Untitled"));
  const int64_t now = now_ms();
  const SyncStamp stamp = next_sync_stamp(db, next_sync, now);

  const json paper = doc.contains("paper") && doc["paper"].is_object()
                         ? doc["paper"]
                         : paper_from_request(json::object());
  const json brushes = doc.contains("brushes") && doc["brushes"].is_object()
                           ? doc["brushes"]
                           : default_brushes();
  std::optional<std::string> cover_json;
  if (doc.contains("cover") && !doc["cover"].is_null()) {
    cover_json = doc["cover"].dump();
  }
  std::optional<std::string> book_format;
  if (doc.contains("bookFormat") && doc["bookFormat"].is_string()) {
    const std::string fmt = doc["bookFormat"].get<std::string>();
    if (fmt != "pdf" && fmt != "epub") {
      throw CoreError("invalid_document_format", "Invalid bookFormat");
    }
    book_format = fmt;
  }
  std::optional<std::string> source_blob;
  if (doc.contains("sourceBlob") && doc["sourceBlob"].is_string()) {
    const std::string sb_sha = doc["sourceBlob"].get<std::string>();
    if (!Sha256::is_valid_hex(sb_sha)) {
      throw CoreError("invalid_document_format", "Invalid sourceBlob SHA-256");
    }
    source_blob = sb_sha;
  }
  std::optional<std::string> source_name;
  if (doc.contains("sourceName") && doc["sourceName"].is_string()) {
    source_name = doc["sourceName"].get<std::string>();
  }
  const std::string author = doc.value("author", "");
  const std::string orig_title = doc.value("originalTitle", "");
  const bool encrypted = doc.value("encrypted", false);
  const bool favorite = doc.value("favorite", false);
  std::optional<std::string> outline_json;
  if (doc.contains("outline") && !doc["outline"].is_null()) {
    outline_json = doc["outline"].dump();
  }
  std::optional<std::string> page_labels_json;
  if (doc.contains("pageLabels") && !doc["pageLabels"].is_null()) {
    page_labels_json = doc["pageLabels"].dump();
  }

  const auto& pages = pkg["pages"];
  if (kind != "outline" && pages.empty()) {
    throw CoreError("invalid_document_format", "Imported document has no pages");
  }

  {
    Statement ins(
        db,
        "INSERT INTO documents(id, title, kind, folder_id, favorite, "
        "trashed_at, last_opened_at, created_at, updated_at, paper_json, "
        "brushes_json, cover_json, book_format, source_blob, source_name, "
        "author, original_title, encrypted, page_count, outline_json, "
        "page_labels_json, hlc, local_seq, deleted_at) "
        "VALUES(?, ?, ?, ?, ?, NULL, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, "
        "?, ?, ?, ?, NULL);");
    ins.bind_text_static(1, new_doc_id);
    ins.bind_text_static(2, title);
    ins.bind_text_static(3, kind);
    ins.bind_text_optional(4, folder_id);
    ins.bind_int(5, favorite ? 1 : 0);
    ins.bind_int64(6, now);
    ins.bind_int64(7, now);
    const std::string paper_s = paper.dump();
    const std::string brushes_s = brushes.dump();
    ins.bind_text_static(8, paper_s);
    ins.bind_text_static(9, brushes_s);
    ins.bind_text_optional(10, cover_json);
    ins.bind_text_optional(11, book_format);
    ins.bind_text_optional(12, source_blob);
    ins.bind_text_optional(13, source_name);
    ins.bind_text_static(14, author);
    ins.bind_text_static(15, orig_title);
    ins.bind_int(16, encrypted ? 1 : 0);
    ins.bind_int(17, static_cast<int>(pages.size()));
    ins.bind_text_optional(18, outline_json);
    ins.bind_text_optional(19, page_labels_json);
    ins.bind_text_static(20, stamp.hlc);
    ins.bind_int64(21, stamp.local_seq);
    ins.step_done();
  }

  // First pass: assign fresh UUIDv7s for pages, layers, and elements so
  // connector endpoints (`fromElementId`/`toElementId`) & bookmarks remap cleanly.
  std::unordered_map<std::string, std::string> page_id_map;
  std::unordered_map<std::string, std::string> elem_id_map;
  for (const auto& p : pages) {
    if (!p.is_object()) {
      throw CoreError("invalid_document_format", "Page must be an object");
    }
    const std::string old_pid = p.value("id", "");
    if (old_pid.empty()) {
      throw CoreError("invalid_document_format", "Page id is required");
    }
    if (page_id_map.count(old_pid)) {
      throw CoreError("invalid_document_format", "Duplicate page id in package");
    }
    page_id_map.emplace(old_pid, new_uuidv7());
    if (p.contains("layers") && p["layers"].is_array()) {
      for (const auto& l : p["layers"]) {
        if (!l.is_object()) {
          throw CoreError("invalid_document_format",
                          "Layer must be an object");
        }
        if (l.contains("elements") && l["elements"].is_array()) {
          for (const auto& e : l["elements"]) {
            if (!e.is_object()) {
              throw CoreError("invalid_document_format",
                              "Element must be an object");
            }
            const std::string old_eid = e.value("id", "");
            if (old_eid.empty()) {
              throw CoreError("invalid_document_format", "Element id is required");
            }
            if (elem_id_map.count(old_eid)) {
              throw CoreError("invalid_document_format",
                              "Duplicate element id in package");
            }
            elem_id_map.emplace(old_eid, new_uuidv7());
          }
        }
      }
    }
  }

  // Insert pages, layers, elements.
  for (size_t pi = 0; pi < pages.size(); ++pi) {
    const json& p = pages[pi];
    const std::string old_pid = p.value("id", "");
    const std::string new_pid = page_id_map[old_pid];

    json page_req{
        {"id", new_pid},
        {"index", static_cast<int>(pi)},
        {"sortKey", p.value("sortKey", frac_index::key_for_index(static_cast<int64_t>(pi)))},
        {"width", p.value("width", 595.276)},
        {"height", p.value("height", 841.89)},
        {"background", p.value("background", "blank")},
        {"isNotePage", p.value("isNotePage", false)},
    };
    if (p.contains("title") && p["title"].is_string()) {
      page_req["title"] = p["title"].get<std::string>();
    }
    if (p.contains("sourceIndex") && !p["sourceIndex"].is_null()) {
      page_req["sourceIndex"] = p["sourceIndex"];
    }
    if (p.contains("margins") && p["margins"].is_object() &&
        !p["margins"].empty()) {
      page_req["margins"] = p["margins"];
    }
    insert_page_in_tx(db, new_doc_id, page_req, stamp, now);

    const json& layers =
        p.contains("layers") && p["layers"].is_array() ? p["layers"]
                                                       : json::array();
    if (layers.empty()) {
      const json def_layer{{"id", new_uuidv7()},
                           {"pageId", new_pid},
                           {"index", 0},
                           {"name", ""},
                           {"visible", true},
                           {"locked", false},
                           {"opacity", 1.0}};
      insert_layer_in_tx(db, new_doc_id, def_layer, stamp, now);
    } else {
      for (size_t li = 0; li < layers.size(); ++li) {
        const json& l = layers[li];
        const std::string new_lid = new_uuidv7();
        json layer_req{
            {"id", new_lid},
            {"pageId", new_pid},
            {"index", static_cast<int>(li)},
            {"sortKey", l.value("sortKey", frac_index::key_for_index(static_cast<int64_t>(li)))},
            {"name", l.value("name", "")},
            {"visible", l.value("visible", true)},
            {"locked", l.value("locked", false)},
            {"opacity", l.value("opacity", 1.0)},
        };
        insert_layer_in_tx(db, new_doc_id, layer_req, stamp, now);

        if (l.contains("elements") && l["elements"].is_array()) {
          std::unordered_map<std::string, std::vector<uint8_t>> remapped_blobs;
          for (size_t ei = 0; ei < l["elements"].size(); ++ei) {
            const json& e = l["elements"][ei];
            const std::string old_eid = e.value("id", "");
            const std::string new_eid =
                elem_id_map.count(old_eid) ? elem_id_map[old_eid] : new_uuidv7();
            json data = e.contains("data") && e["data"].is_object()
                            ? e["data"]
                            : json::object();
            data["id"] = new_eid;
            if (data.contains("fromElementId") &&
                data["fromElementId"].is_string()) {
              const auto it =
                  elem_id_map.find(data["fromElementId"].get<std::string>());
              if (it != elem_id_map.end()) data["fromElementId"] = it->second;
              else data.erase("fromElementId");
            }
            if (data.contains("toElementId") &&
                data["toElementId"].is_string()) {
              const auto it =
                  elem_id_map.find(data["toElementId"].get<std::string>());
              if (it != elem_id_map.end()) data["toElementId"] = it->second;
              else data.erase("toElementId");
            }
            const auto sb_it = strokes_by_old_id.find(old_eid);
            if (sb_it != strokes_by_old_id.end()) {
              remapped_blobs[new_eid] = std::move(sb_it->second);
            }
            json el_item{
                {"id", new_eid},
                {"layerId", new_lid},
                {"index", static_cast<int>(ei)},
                {"sortKey",
                 e.value("sortKey",
                         frac_index::key_for_index(static_cast<int64_t>(ei)))},
                {"data", data},
            };
            insert_element_in_tx(
                db, new_doc_id, new_pid, el_item, stamp, now,
                remapped_blobs.empty() ? nullptr : &remapped_blobs);

            const std::string ek = e.value("kind", data.value("type", ""));
            if (ek == "text" || ek == "attachment") {
              const std::string pt = extract_element_plain_text(ek, data);
              upsert_fts_row(db, "element_text", new_eid, new_doc_id,
                             static_cast<int>(pi), pt);
              if (ek == "text") {
                sync_wikilinks_for_source(db, "element_text", new_eid,
                                          new_doc_id, pt);
                sync_embedded_tasks_for_source(db, "element_text", new_eid,
                                               new_doc_id, static_cast<int>(pi),
                                               pt, now);
              }
            }
          }
        }
      }
    }
  }

  // Bookmarks.
  if (pkg.contains("bookmarks") && pkg["bookmarks"].is_array()) {
    Statement ins(
        db,
        "INSERT INTO bookmarks(id, document_id, page_id, anchor_json, label, "
        "created_at, updated_at, hlc, local_seq, deleted_at) "
        "VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, NULL);");
    for (const auto& bm : pkg["bookmarks"]) {
      if (!bm.is_object()) continue;
      std::optional<std::string> new_pid;
      if (bm.contains("pageId") && bm["pageId"].is_string()) {
        const auto it = page_id_map.find(bm["pageId"].get<std::string>());
        if (it != page_id_map.end()) new_pid = it->second;
      }
      std::optional<std::string> anchor;
      if (bm.contains("anchorJson") && bm["anchorJson"].is_string()) {
        anchor = bm["anchorJson"].get<std::string>();
      }
      if (!new_pid && !anchor) continue;
      ins.reset();
      const std::string bid = new_uuidv7();
      ins.bind_text_static(1, bid);
      ins.bind_text_static(2, new_doc_id);
      ins.bind_text_optional(3, new_pid);
      ins.bind_text_optional(4, anchor);
      ins.bind_text(5, bm.value("label", ""));
      ins.bind_int64(6, bm.value("createdAt", now));
      ins.bind_int64(7, now);
      ins.bind_text_static(8, stamp.hlc);
      ins.bind_int64(9, stamp.local_seq);
      ins.step_done();
    }
  }

  // EPUB annotations.
  if (pkg.contains("epubAnnotations") && pkg["epubAnnotations"].is_array()) {
    Statement ins(
        db,
        "INSERT INTO epub_annotations(id, document_id, chapter_index, "
        "start_offset, end_offset, quote_prefix, quote_exact, quote_suffix, "
        "color, style, note_markdown, created_at, updated_at, hlc, local_seq, "
        "deleted_at) VALUES(?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL);");
    for (const auto& ann : pkg["epubAnnotations"]) {
      if (!ann.is_object()) continue;
      const std::string aid = new_uuidv7();
      const std::string quote = ann.value("quoteExact", "");
      const std::string note = ann.value("noteMarkdown", "");
      const int chap = ann.value("chapterIndex", 0);
      ins.reset();
      ins.bind_text_static(1, aid);
      ins.bind_text_static(2, new_doc_id);
      ins.bind_int(3, chap);
      ins.bind_int(4, ann.value("startOffset", 0));
      ins.bind_int(5, ann.value("endOffset", 0));
      ins.bind_text(6, ann.value("quotePrefix", ""));
      ins.bind_text_static(7, quote);
      ins.bind_text(8, ann.value("quoteSuffix", ""));
      const std::string ann_style = ann.value("style", "highlight");
      if (ann_style != "highlight" && ann_style != "underline") {
        throw CoreError("invalid_document_format",
                        "Invalid EPUB annotation style");
      }
      ins.bind_int64(9, ann.value("color", static_cast<int64_t>(0x66FFD54F)));
      ins.bind_text_static(10, ann_style);
      ins.bind_text_static(11, note);
      ins.bind_int64(12, ann.value("createdAt", now));
      ins.bind_int64(13, now);
      ins.bind_text_static(14, stamp.hlc);
      ins.bind_int64(15, stamp.local_seq);
      ins.step_done();

      std::string comb = quote;
      if (!note.empty()) {
        if (!comb.empty()) comb.push_back('\n');
        comb.append(note);
      }
      upsert_fts_row(db, "epub_ann", aid, new_doc_id, chap, comb);
      if (!note.empty()) {
        sync_wikilinks_for_source(db, "epub_ann", aid, new_doc_id, note);
      }
    }
  }

  // Outline pages (remapping ids & parentIds cleanly).
  int64_t outline_page_count = 0;
  if (kind == "outline" && pkg.contains("outlinePages") &&
      pkg["outlinePages"].is_array()) {
    std::unordered_map<std::string, std::string> op_id_map;
    for (const auto& op : pkg["outlinePages"]) {
      if (!op.is_object()) {
        throw CoreError("invalid_document_format",
                        "Outline page must be an object");
      }
      const std::string old_id = op.value("id", "");
      if (old_id.empty()) {
        throw CoreError("invalid_document_format",
                        "Outline page id is required");
      }
      if (op_id_map.count(old_id)) {
        throw CoreError("invalid_document_format",
                        "Duplicate outline page id in package");
      }
      op_id_map.emplace(old_id, new_uuidv7());
    }
    Statement ins(
        db,
        "INSERT INTO outline_pages(id, document_id, parent_id, sort_key, title, "
        "icon, cover_json, content_markdown, pinned, is_template, archived_at, "
        "trashed_at, created_at, updated_at, hlc, local_seq, deleted_at, word_count, excerpt) "
        "VALUES(?, ?, NULL, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, NULL, ?, ?);");
    std::unordered_set<std::string> inserted_ids;
    std::vector<std::pair<std::string, std::string>> pending_parents;
    for (const auto& op : pkg["outlinePages"]) {
      if (!op.is_object()) continue;
      const std::string old_id = op.value("id", "");
      const std::string new_pid =
          op_id_map.count(old_id) ? op_id_map[old_id] : new_uuidv7();
      std::optional<std::string> new_parent;
      if (op.contains("parentId") && op["parentId"].is_string()) {
        const auto it = op_id_map.find(op["parentId"].get<std::string>());
        if (it != op_id_map.end()) new_parent = it->second;
      }
      const std::string ptitle = op.value("title", "");
      const std::string pmd = op.value("contentMarkdown", "");
      const bool is_tpl = op.value("isTemplate", false);
      const bool is_trashed =
          op.contains("trashedAt") && op["trashedAt"].is_number_integer();
      const std::optional<std::string> cov =
          (op.contains("coverJson") && op["coverJson"].is_string())
              ? std::optional<std::string>(op["coverJson"].get<std::string>())
              : std::nullopt;
      std::string sk = op.value("sortKey", frac_index::initial());
      if (sk.empty() || sk == "0") sk = frac_index::initial();
      ins.reset();
      ins.bind_text_static(1, new_pid);
      ins.bind_text_static(2, new_doc_id);
      ins.bind_text_static(3, sk);
      ins.bind_text_static(4, ptitle);
      ins.bind_text(5, op.value("icon", ""));
      ins.bind_text_optional(6, cov);
      ins.bind_text_static(7, pmd);
      ins.bind_int(8, op.value("pinned", false) ? 1 : 0);
      ins.bind_int(9, is_tpl ? 1 : 0);
      if (op.contains("archivedAt") && op["archivedAt"].is_number_integer())
        ins.bind_int64(10, op["archivedAt"].get<int64_t>());
      else
        ins.bind_null(10);
      if (is_trashed) ins.bind_int64(11, op["trashedAt"].get<int64_t>());
      else ins.bind_null(11);
      ins.bind_int64(12, op.value("createdAt", now));
      ins.bind_int64(13, op.value("updatedAt", now));
      ins.bind_text_static(14, stamp.hlc);
      ins.bind_int64(15, stamp.local_seq);
      const std::string pexcerpt = make_outline_excerpt(pmd);
      ins.bind_int(16, count_outline_words(pmd));
      ins.bind_text_static(17, pexcerpt);
      ins.step_done();
      inserted_ids.insert(new_pid);
      if (new_parent) pending_parents.emplace_back(new_pid, *new_parent);

      sync_outline_page_blobs(db, new_pid, new_doc_id, pmd, cov);
      if (!is_tpl && !is_trashed) {
        ++outline_page_count;
        std::string comb = ptitle;
        if (!pmd.empty()) {
          if (!comb.empty()) comb.push_back('\n');
          comb.append(pmd);
        }
        upsert_fts_row(db, "outline_page", new_pid, new_doc_id, std::nullopt,
                       comb);
        if (!pmd.empty()) {
          sync_wikilinks_for_source(db, "outline_page", new_pid, new_doc_id,
                                    pmd);
          sync_embedded_tasks_for_source(db, "outline_page", new_pid,
                                         new_doc_id, std::nullopt, pmd, now);
        }
      }
    }
    // Pass 2: link parent_id safely with cycle prevention.
    std::unordered_map<std::string, std::string> assigned_parent;
    Statement upd_parent(
        db, "UPDATE outline_pages SET parent_id = ? WHERE id = ?;");
    for (const auto& [child_id, parent_id] : pending_parents) {
      if (parent_id == child_id || !inserted_ids.count(parent_id)) continue;
      bool creates_cycle = false;
      bool reached_root = false;
      std::string cur = parent_id;
      for (int steps = 0; steps < 256; ++steps) {
        if (cur == child_id) {
          creates_cycle = true;
          break;
        }
        auto it = assigned_parent.find(cur);
        if (it == assigned_parent.end()) {
          reached_root = true;
          break;
        }
        cur = it->second;
      }
      if (creates_cycle || !reached_root) continue;
      upd_parent.reset();
      upd_parent.bind_text_static(1, parent_id);
      upd_parent.bind_text_static(2, child_id);
      upd_parent.step_done();
      assigned_parent[child_id] = parent_id;
    }
    Statement uc(db, "UPDATE documents SET page_count = ? WHERE id = ?;");
    uc.bind_int64(1, outline_page_count);
    uc.bind_text_static(2, new_doc_id);
    uc.step_done();
  }

  // Schedule background full-text indexing if imported book is unencrypted.
  if (kind == "book") {
    int source_page_count = 0;
    for (const auto& p : pages) {
      if (p.is_object() && !p.value("isNotePage", false)) {
        ++source_page_count;
      }
    }
    Statement job(
        db,
        "INSERT INTO book_index_jobs(document_id, total_pages, indexed_pages, "
        "status, updated_at) VALUES(?, ?, 0, ?, ?);");
    job.bind_text_static(1, new_doc_id);
    job.bind_int(2, source_page_count);
    job.bind_text_static(3, encrypted ? "skipped_encrypted" : "pending");
    job.bind_int64(4, now);
    job.step_done();
  }

  // Index document metadata in FTS5.
  std::string fts_meta = title;
  if (!author.empty()) {
    fts_meta.push_back('\n');
    fts_meta.append(author);
  }
  if (!orig_title.empty() && orig_title != title) {
    fts_meta.push_back('\n');
    fts_meta.append(orig_title);
  }
  upsert_fts_row(db, "doc_meta", new_doc_id, new_doc_id, std::nullopt, fts_meta);

  tx.commit();
  sync = std::move(next_sync);
  published_blobs.disarm();

  return json{
      {"id", new_doc_id},
      {"title", title},
      {"kind", kind},
      {"createdAt", now},
      {"updatedAt", now},
      {"folderId", folder_id ? json(*folder_id) : json(nullptr)},
      {"favorite", favorite},
      {"deletedAt", nullptr},
      {"lastOpened", nullptr},
      {"pageCount", kind == "outline" ? static_cast<int>(outline_page_count)
                                      : static_cast<int>(pages.size())},
      {"pages", kind == "outline" ? static_cast<int>(outline_page_count)
                                  : static_cast<int>(pages.size())},
      {"bookFormat", book_format ? json(*book_format) : json(nullptr)},
      {"author", author.empty() ? json(nullptr) : json(author)},
  };
}

}  // namespace meowo
