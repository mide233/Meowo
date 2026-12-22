#pragma once

#include "blob_store.h"
#include "common/sqlite.h"
#include "common/util.h"
#include "workspace_schema.h"

#include <cstdint>
#include <optional>
#include <string>
#include <unordered_map>
#include <vector>

namespace meowo {

json default_pressure_curve();
json default_brushes();
json paper_from_request(const json& request);
std::string validate_title(const std::string& title);
bool is_valid_page_background(const std::string& background);

// Binary MPT1 stroke points helpers (strict finite float32 validation).
std::vector<uint8_t> pack_stroke_points_blob(const json& points);
json unpack_stroke_points_blob(const uint8_t* data, size_t size);
bool validate_mpt1_blob(const uint8_t* data, size_t size, uint32_t& count_out);

// Parses an MPK1 binary buffer into its JSON header and validated MPT1
// points_blob table (keyed by stroke element id).
struct PackedRequest {
  json header;
  std::unordered_map<std::string, std::vector<uint8_t>> stroke_blobs;
};
PackedRequest decode_mpk1_request(const uint8_t* payload, size_t payload_size);

struct SaveDocumentResult {
  json payload;
  int64_t updated_at = 0;
};

// Creates a new document (with initial page + default layer) directly inside
// workspace.sqlite within the caller's active Transaction.
json create_document_rows_in_tx(Database& db, SyncMetaState& sync,
                                const json& request,
                                const std::optional<std::string>& folder_id);

// Loads document header (`{document, pages}`) from workspace.sqlite.
json load_document_meta_in_db(Database& db, const std::string& document_id);
json load_document_pages_in_db(Database& db, const std::string& document_id);
json load_document_header_in_db(Database& db, const std::string& document_id);

// Loads a single page (JSON or zero-copy MPK1 binary) from workspace.sqlite.
json load_page_in_db(Database& db, const std::string& document_id,
                     const std::string& page_id, int page_index);
std::vector<uint8_t> load_page_packed_in_db(Database& db,
                                            const std::string& document_id,
                                            const std::string& page_id,
                                            int page_index);

// Commits a full save_document batch (JSON or MPK1) atomically inside
// workspace.sqlite, maintaining Fractional sort_keys, HLC/local_seq sync
// metadata, and incremental search_fts / wikilinks / embedded_tasks indexes.
SaveDocumentResult save_document_in_db(
    Database& db, SyncMetaState& sync, const std::string& document_id,
    const json& request,
    const std::unordered_map<std::string, std::vector<uint8_t>>* packed_blobs =
        nullptr);

// Book / page creation helpers used by book_ops & markdown import inside a TX.
void insert_page_in_tx(Database& db, const std::string& document_id,
                       const json& page, const SyncStamp& stamp,
                       int64_t now_ts);
void insert_layer_in_tx(Database& db, const std::string& document_id,
                        const json& layer, const SyncStamp& stamp,
                        int64_t now_ts);
void insert_element_in_tx(
    Database& db, const std::string& document_id, const std::string& page_id,
    const json& item, const SyncStamp& stamp, int64_t now_ts,
    const std::unordered_map<std::string, std::vector<uint8_t>>* packed_blobs =
        nullptr);

// Extracts plain text from an element JSON object for plain_text/FTS/tasks.
std::string extract_element_plain_text(const std::string& kind,
                                       const json& data);
std::optional<std::string> extract_element_blob_sha256(Database& db,
                                                       const std::string& kind,
                                                       const json& data);

// Element payload validator (shared with package import & sync).
void validate_element_payload(const json& data);

}  // namespace meowo
