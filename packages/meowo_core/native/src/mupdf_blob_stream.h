#pragma once

#include <mupdf/fitz.h>
#include <sqlite3.h>

#include <cstdint>
#include <string>

namespace meowo {

// Validates that an asset row exists, has a non-empty bounded BLOB matching
// its declared metadata size, and returns its rowid and size.
bool resolve_sqlite_blob_asset(sqlite3* db, const std::string& asset_id,
                               int64_t max_bytes, sqlite3_int64& rowid_out,
                               int64_t& size_out);

// Opens a seekable MuPDF fz_stream backed directly by sqlite3_blob_read so
// large PDFs (up to 128 MiB) can be rendered, inspected, and searched without
// extracting a full temporary copy to disk.
//
// The caller must keep |db| open until the returned fz_stream (and any
// fz_document referencing it) has been dropped. Must be called inside fz_try
// or handle MuPDF errors accordingly; returns nullptr if sqlite3_blob_open
// fails before stream creation.
fz_stream* open_sqlite_blob_stream(fz_context* ctx, sqlite3* db,
                                   sqlite3_int64 rowid, int64_t size);

}  // namespace meowo
