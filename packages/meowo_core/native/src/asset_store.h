#pragma once

#include "common/sqlite.h"
#include "common/util.h"

#include <cstdint>
#include <filesystem>
#include <string>

namespace meowo {

// Inserts or replaces an asset row and fills its BLOB directly from |source|
// using SQLite incremental blob I/O. The caller owns the transaction when it
// needs atomicity across several assets. No full-file buffer is created.
void save_asset_from_file(Database& db, const std::string& id,
                          const std::string& name, const std::string& mime,
                          const std::string& kind,
                          const std::filesystem::path& source, int64_t size);

json add_asset_file(Database& db, const std::filesystem::path& source,
                    const std::string& name, const std::string& mime,
                    const std::string& kind = "");

json get_asset_metadata(Database& db, const std::string& asset_id);
bool asset_exists(Database& db, const std::string& asset_id);
int64_t get_asset_size(Database& db, const std::string& asset_id);

// Streams an asset out of the database into a file without materialising it.
void extract_asset_to_file(Database& db, const std::string& asset_id,
                           const std::filesystem::path& target);

// Reads a bounded asset (page fallback PNGs) into memory for MuPDF.
std::string load_asset_bytes(Database& db, const std::string& asset_id,
                             int64_t max_bytes);

json collect_asset_references(Database& db, const std::string& asset_id);
json list_document_assets(Database& db);
json delete_asset(Database& db, const std::string& asset_id);

}  // namespace meowo
