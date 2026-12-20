#include "mupdf_blob_stream.h"

#include <algorithm>
#include <cstdio>
#include <limits>

namespace meowo {

namespace {

constexpr size_t kBlobStreamBufferBytes = 16384;

struct SqliteBlobStreamState {
  sqlite3_blob* blob;
  int64_t size;
  int64_t pos;
  unsigned char buffer[kBlobStreamBufferBytes];
};

int next_sqlite_blob(fz_context* ctx, fz_stream* stm, size_t /*max*/) {
  auto* state = static_cast<SqliteBlobStreamState*>(stm->state);
  if (!state || !state->blob) return EOF;
  if (state->pos >= state->size) {
    stm->rp = state->buffer;
    stm->wp = state->buffer;
    return EOF;
  }
  const int64_t remaining = state->size - state->pos;
  const int to_read = static_cast<int>(
      std::min<int64_t>(remaining, static_cast<int64_t>(sizeof(state->buffer))));
  if (to_read <= 0) {
    stm->rp = state->buffer;
    stm->wp = state->buffer;
    return EOF;
  }
  const int rc = sqlite3_blob_read(state->blob, state->buffer, to_read,
                                   static_cast<int>(state->pos));
  if (rc != SQLITE_OK) {
    fz_throw(ctx, FZ_ERROR_SYSTEM, "sqlite3_blob_read failed: %d", rc);
  }
  state->pos += to_read;
  stm->rp = state->buffer;
  stm->wp = state->buffer + to_read;
  stm->pos = state->pos;
  return *stm->rp++;
}

void seek_sqlite_blob(fz_context* ctx, fz_stream* stm, int64_t offset,
                      int whence) {
  auto* state = static_cast<SqliteBlobStreamState*>(stm->state);
  if (!state) fz_throw(ctx, FZ_ERROR_SYSTEM, "invalid blob stream state");
  int64_t target = 0;
  if (whence == SEEK_SET) {
    target = offset;
  } else if (whence == SEEK_CUR) {
    const int64_t logical = stm->pos - static_cast<int64_t>(stm->wp - stm->rp);
    target = logical + offset;
  } else if (whence == SEEK_END) {
    target = state->size + offset;
  } else {
    fz_throw(ctx, FZ_ERROR_ARGUMENT, "invalid seek whence");
  }
  if (target < 0) target = 0;
  if (target > state->size) target = state->size;
  state->pos = target;
  stm->pos = target;
  stm->rp = state->buffer;
  stm->wp = state->buffer;
}

void drop_sqlite_blob(fz_context* ctx, void* raw_state) {
  auto* state = static_cast<SqliteBlobStreamState*>(raw_state);
  if (!state) return;
  if (state->blob) {
    sqlite3_blob_close(state->blob);
    state->blob = nullptr;
  }
  fz_free(ctx, state);
}

}  // namespace

bool resolve_sqlite_blob_asset(sqlite3* db, const std::string& asset_id,
                               int64_t max_bytes, sqlite3_int64& rowid_out,
                               int64_t& size_out) {
  if (!db || asset_id.empty()) return false;
  sqlite3_stmt* stmt = nullptr;
  if (sqlite3_prepare_v2(db, "SELECT rowid, size FROM assets WHERE id=?;", -1,
                         &stmt, nullptr) != SQLITE_OK) {
    return false;
  }
  sqlite3_bind_text64(stmt, 1, asset_id.data(),
                      static_cast<sqlite3_uint64>(asset_id.size()),
                      SQLITE_TRANSIENT, SQLITE_UTF8);
  sqlite3_int64 rowid = 0;
  int64_t size = 0;
  const bool found = sqlite3_step(stmt) == SQLITE_ROW;
  if (found) {
    rowid = sqlite3_column_int64(stmt, 0);
    size = sqlite3_column_int64(stmt, 1);
  }
  sqlite3_finalize(stmt);
  if (!found || size <= 0 || size > max_bytes ||
      size > std::numeric_limits<int>::max()) {
    return false;
  }
  // Verify the blob can be opened and its actual byte length matches metadata.
  sqlite3_blob* probe = nullptr;
  if (sqlite3_blob_open(db, "main", "assets", "bytes", rowid, 0, &probe) !=
      SQLITE_OK) {
    return false;
  }
  const int blob_size = sqlite3_blob_bytes(probe);
  sqlite3_blob_close(probe);
  if (blob_size != size) return false;
  rowid_out = rowid;
  size_out = size;
  return true;
}

fz_stream* open_sqlite_blob_stream(fz_context* ctx, sqlite3* db,
                                   sqlite3_int64 rowid, int64_t size) {
  if (!ctx || !db || size <= 0 || size > std::numeric_limits<int>::max()) {
    return nullptr;
  }
  sqlite3_blob* blob = nullptr;
  if (sqlite3_blob_open(db, "main", "assets", "bytes", rowid, 0, &blob) !=
      SQLITE_OK) {
    return nullptr;
  }
  if (sqlite3_blob_bytes(blob) != size) {
    sqlite3_blob_close(blob);
    return nullptr;
  }
  SqliteBlobStreamState* state = nullptr;
  fz_var(state);
  fz_try(ctx) {
    state = fz_malloc_struct(ctx, SqliteBlobStreamState);
  }
  fz_catch(ctx) {
    sqlite3_blob_close(blob);
    fz_rethrow(ctx);
  }
  state->blob = blob;
  state->size = size;
  state->pos = 0;
  fz_stream* stm =
      fz_new_stream(ctx, state, next_sqlite_blob, drop_sqlite_blob);
  stm->seek = seek_sqlite_blob;
  return stm;
}

}  // namespace meowo
