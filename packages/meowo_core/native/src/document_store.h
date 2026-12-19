#pragma once

#include "common/sqlite.h"
#include "common/util.h"

#include <filesystem>
#include <optional>
#include <string>
#include <vector>

namespace meowo {

json default_pressure_curve();
json default_brushes();
json paper_from_request(const json& request);
std::string validate_title(const std::string& title);

// Creates a new document database with schema v2. The file must not exist.
Database create_new_document_db(const std::filesystem::path& path);

// Opens an existing document database and verifies application_id/user_version.
// |read_only| skips write-flavoured pragmas; the connection is still opened RW
// so SQLite can attach to a live WAL without changing file permissions.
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
json load_page(Database& db, const std::string& page_id, int page_index);
json save_document_file(const std::filesystem::path& path, const json& request);
json update_document_title(const std::filesystem::path& path,
                           const std::string& title);
int64_t document_updated_at(const std::filesystem::path& path);
json document_asset_meta(const std::filesystem::path& path);

std::string document_search_text(Database& db);
void copy_document_snapshot(const std::filesystem::path& source,
                            const std::filesystem::path& target, bool overwrite);

}  // namespace meowo
