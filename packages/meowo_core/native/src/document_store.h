#pragma once

#include "common/sqlite.h"
#include "common/util.h"

#include <filesystem>
#include <optional>
#include <string>
#include <unordered_map>
#include <vector>

namespace meowo {

json default_pressure_curve();
json default_brushes();
json paper_from_request(const json& request);
std::string validate_title(const std::string& title);

// Creates a new document database with schema v2. The file must not exist.
Database create_new_document_db(const std::filesystem::path& path);

// Opens an existing document database and verifies application_id/user_version.
// |read_only| opens a strict read-only connection with PRAGMA query_only=ON
// (falling back to immutable URI only when no -wal/-shm sidecar exists).
Database open_document_db(const std::filesystem::path& path,
                          bool read_only = false);

void validate_document_db(Database& db, const std::filesystem::path& path);
void finalize_document_file(Database& db);

void insert_document_row(Database& db, const json& document);
void insert_page_row(Database& db, const json& page);
void insert_layer_row(Database& db, const json& layer);

json load_document_meta(Database& db);
json load_pages(Database& db);
json load_document_header(const std::filesystem::path& path,
                          bool read_only = false);
struct SaveDocumentResult {
  json payload;
  bool catalog_dirty = true;
  int64_t updated_at = 0;
};

json load_page(Database& db, const std::string& page_id, int page_index);
// Encodes a page in compact binary MPK1 format (JSON header without stroke
// point arrays + raw little-endian float32[3] stroke table).
std::vector<uint8_t> load_page_packed(Database& db, const std::string& page_id,
                                      int page_index);

SaveDocumentResult save_document_file_detailed(const std::filesystem::path& path,
                                               const json& request);
// Decodes an MPK1 binary save payload and commits it atomically.
// Outputs the target documentId so Workspace can sync its catalog.
SaveDocumentResult save_document_file_packed(
    const std::filesystem::path& path, const json& request,
    const std::unordered_map<std::string, std::vector<uint8_t>>& packed_blobs);

// Parses an MPK1 binary buffer into its JSON header and validated MPT1
// points_blob table (keyed by stroke element id).
struct PackedRequest {
  json header;
  std::unordered_map<std::string, std::vector<uint8_t>> stroke_blobs;
};
PackedRequest decode_mpk1_request(const uint8_t* payload, size_t payload_size);

json save_document_file(const std::filesystem::path& path, const json& request);
json update_document_title(const std::filesystem::path& path,
                           const std::string& title);

std::string document_search_text(Database& db);
void copy_document_snapshot(const std::filesystem::path& source,
                            const std::filesystem::path& target, bool overwrite);

}  // namespace meowo
