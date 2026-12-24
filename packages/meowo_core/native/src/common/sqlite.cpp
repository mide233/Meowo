#include "common/sqlite.h"

#include "common/error.h"

#include <algorithm>
#include <set>
#include <system_error>
#include <utility>

namespace meowo {

namespace {

std::string sqlite_message(sqlite3* db) {
  if (!db) return "unknown sqlite error";
  const char* message = sqlite3_errmsg(db);
  return message ? message : "unknown sqlite error";
}

std::string percent_encode_path(const std::string& path) {
  static const char* kHex = "0123456789ABCDEF";
  std::string out;
  out.reserve(path.size() * 3);
  for (const unsigned char c : path) {
    const bool unreserved = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
                            (c >= '0' && c <= '9') || c == '-' || c == '.' ||
                            c == '_' || c == '~' || c == '/';
    if (unreserved) {
      out.push_back(static_cast<char>(c));
    } else {
      out.push_back('%');
      out.push_back(kHex[c >> 4]);
      out.push_back(kHex[c & 0x0F]);
    }
  }
  return out;
}

std::string immutable_uri(const std::filesystem::path& path) {
  std::error_code ec;
  const std::filesystem::path absolute = std::filesystem::absolute(path, ec);
  const std::string raw = ec ? path.string() : absolute.lexically_normal().string();
  return "file:" + percent_encode_path(raw) + "?mode=ro&immutable=1";
}

}  // namespace

Database::Database(const std::filesystem::path& path, int flags) {
  const int rc = sqlite3_open_v2(path.string().c_str(), &db_,
                                 flags | SQLITE_OPEN_FULLMUTEX, nullptr);
  if (rc != SQLITE_OK) {
    const std::string message = sqlite_message(db_);
    if (db_) {
      sqlite3_close(db_);
      db_ = nullptr;
    }
    throw CoreError("storage_open_failed",
                    "Unable to open database " + path.string() + ": " + message);
  }
  sqlite3_busy_timeout(db_, 5000);
}

Database::~Database() {
  if (db_) sqlite3_close(db_);
}

Database Database::open_readonly(const std::filesystem::path& path) {
  int probe_rc = SQLITE_OK;
  try {
    Database db(path, SQLITE_OPEN_READONLY);
    // Force SQLite to actually open/read the database header (and WAL/SHM if
    // any) inside the try block so a read-only WAL directory without sidecars
    // cleanly falls back to immutable mode instead of failing lazily later.
    probe_rc = sqlite3_exec(db.get(), "PRAGMA schema_version;", nullptr,
                            nullptr, nullptr);
    if (probe_rc != SQLITE_OK) {
      throw CoreError("storage_failed",
                      "SQL failed: " + sqlite_message(db.get()));
    }
    return db;
  } catch (const CoreError& first_error) {
    // NEVER bypass an active exclusive/busy lock with immutable=1!
    if (probe_rc == SQLITE_BUSY || probe_rc == SQLITE_LOCKED ||
        first_error.message().find("locked") != std::string::npos ||
        first_error.message().find("busy") != std::string::npos) {
      throw first_error;
    }
    const auto sidecar_definitely_absent = [](const std::filesystem::path& p) {
      std::error_code ec;
      const auto status = std::filesystem::symlink_status(p, ec);
      if (ec) {
        return ec == std::errc::no_such_file_or_directory ||
               ec == std::errc::not_a_directory;
      }
      return !std::filesystem::exists(status);
    };
    const bool no_wal =
        sidecar_definitely_absent(std::filesystem::path(path.string() + "-wal"));
    const bool no_shm =
        sidecar_definitely_absent(std::filesystem::path(path.string() + "-shm"));
    const bool no_journal = sidecar_definitely_absent(
        std::filesystem::path(path.string() + "-journal"));
    if (no_wal && no_shm && no_journal) {
      try {
        return Database(std::filesystem::path(immutable_uri(path)),
                        SQLITE_OPEN_READONLY | SQLITE_OPEN_URI);
      } catch (...) {
      }
    }
    throw first_error;
  }
}

Database Database::open_readonly_immutable(const std::filesystem::path& path) {
  return Database(std::filesystem::path(immutable_uri(path)),
                  SQLITE_OPEN_READONLY | SQLITE_OPEN_URI);
}

int Database::error_code() const {
  if (!db_) return SQLITE_MISUSE;
  return sqlite3_extended_errcode(db_);
}

std::string Database::error_message() const { return sqlite_message(db_); }

Database::Database(Database&& other) noexcept
    : db_(other.db_), pages_has_title_cache_(other.pages_has_title_cache_) {
  other.db_ = nullptr;
  other.pages_has_title_cache_.reset();
}

Database& Database::operator=(Database&& other) noexcept {
  if (this == &other) return *this;
  if (db_) sqlite3_close(db_);
  db_ = other.db_;
  pages_has_title_cache_ = other.pages_has_title_cache_;
  other.db_ = nullptr;
  other.pages_has_title_cache_.reset();
  return *this;
}

void Database::exec(const char* sql) {
  char* error = nullptr;
  const int rc = sqlite3_exec(db_, sql, nullptr, nullptr, &error);
  if (rc != SQLITE_OK) {
    const std::string message = error ? error : sqlite_message(db_);
    sqlite3_free(error);
    throw CoreError("storage_failed", "SQL failed: " + message);
  }
}

void Database::pragma(const std::string& statement) {
  exec(statement);
}

void Database::backup_to(const std::filesystem::path& target) {
  if (!target.parent_path().empty()) {
    std::error_code dir_ec;
    std::filesystem::create_directories(target.parent_path(), dir_ec);
    if (dir_ec) {
      throw CoreError("storage_export_failed",
                      "Unable to create export directory: " + dir_ec.message());
    }
  }
  sqlite3* dest = nullptr;
  const int open_rc = sqlite3_open_v2(
      target.string().c_str(), &dest,
      SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX, nullptr);
  if (open_rc != SQLITE_OK) {
    const std::string message = sqlite_message(dest);
    if (dest) sqlite3_close(dest);
    throw CoreError("storage_export_failed",
                    "Unable to create export file: " + message);
  }
  sqlite3_busy_timeout(dest, 5000);
  sqlite3_backup* backup = sqlite3_backup_init(dest, "main", db_, "main");
  if (!backup) {
    const std::string message = sqlite_message(dest);
    sqlite3_close(dest);
    throw CoreError("storage_export_failed", "Unable to start backup: " + message);
  }
  int step_rc = SQLITE_OK;
  int busy_retries = 0;
  do {
    step_rc = sqlite3_backup_step(backup, 256);
    if (step_rc == SQLITE_BUSY || step_rc == SQLITE_LOCKED) {
      if (++busy_retries > 200) break;
      sqlite3_sleep(5);
    }
  } while (step_rc == SQLITE_OK || step_rc == SQLITE_BUSY ||
           step_rc == SQLITE_LOCKED);
  const int finish_rc = sqlite3_backup_finish(backup);
  if (step_rc != SQLITE_DONE || finish_rc != SQLITE_OK) {
    const std::string message = sqlite_message(dest);
    sqlite3_close(dest);
    throw CoreError("storage_export_failed", "Unable to copy database: " + message);
  }
  sqlite3_close(dest);
}

Statement::Statement(Database& db, const char* sql) : stmt_(nullptr) {
  check_prepare(db.get(), sqlite3_prepare_v2(db.get(), sql, -1, &stmt_, nullptr), sql);
}

Statement::Statement(sqlite3* db, const char* sql) : stmt_(nullptr) {
  check_prepare(db, sqlite3_prepare_v2(db, sql, -1, &stmt_, nullptr), sql);
}

Statement::~Statement() {
  if (stmt_) sqlite3_finalize(stmt_);
}

void Statement::check_prepare(sqlite3* db, int rc, const char* sql) {
  if (rc != SQLITE_OK) {
    const std::string message =
        db ? sqlite3_errmsg(db) : "sqlite prepare failed";
    if (stmt_) {
      sqlite3_finalize(stmt_);
      stmt_ = nullptr;
    }
    throw CoreError("storage_failed",
                    std::string("Unable to prepare SQL: ") + message + " [" + sql + "]");
  }
}

void Statement::check_step(int rc) {
  if (rc != SQLITE_ROW && rc != SQLITE_DONE) {
    throw CoreError("storage_failed",
                    std::string("SQL statement failed: ") + sqlite3_errmsg(sqlite3_db_handle(stmt_)));
  }
}

void Statement::reset() {
  sqlite3_reset(stmt_);
  sqlite3_clear_bindings(stmt_);
}

void Statement::bind_text(int index, const std::string& value) {
  if (sqlite3_bind_text64(stmt_, index, value.data(),
                          static_cast<sqlite3_uint64>(value.size()),
                          SQLITE_TRANSIENT, SQLITE_UTF8) != SQLITE_OK) {
    throw CoreError("storage_failed", "Unable to bind text parameter");
  }
}

void Statement::bind_text_static(int index, std::string_view value) {
  static constexpr char kEmpty[] = "";
  const char* ptr = value.empty() ? kEmpty : value.data();
  if (sqlite3_bind_text64(stmt_, index, ptr,
                          static_cast<sqlite3_uint64>(value.size()),
                          SQLITE_STATIC, SQLITE_UTF8) != SQLITE_OK) {
    throw CoreError("storage_failed", "Unable to bind static text parameter");
  }
}

void Statement::bind_text_optional(int index,
                                   const std::optional<std::string>& value) {
  if (!value) {
    bind_null(index);
    return;
  }
  bind_text(index, *value);
}

void Statement::bind_int64(int index, int64_t value) {
  if (sqlite3_bind_int64(stmt_, index, value) != SQLITE_OK) {
    throw CoreError("storage_failed", "Unable to bind integer parameter");
  }
}

void Statement::bind_double(int index, double value) {
  if (sqlite3_bind_double(stmt_, index, value) != SQLITE_OK) {
    throw CoreError("storage_failed", "Unable to bind number parameter");
  }
}

void Statement::bind_blob(int index, const void* data, size_t size) {
  if (sqlite3_bind_blob64(stmt_, index, data, static_cast<sqlite3_uint64>(size),
                          SQLITE_TRANSIENT) != SQLITE_OK) {
    throw CoreError("storage_failed", "Unable to bind blob parameter");
  }
}

void Statement::bind_blob_static(int index, const void* data, size_t size) {
  static constexpr uint8_t kEmpty = 0;
  const void* ptr = (size == 0 || !data) ? &kEmpty : data;
  if (sqlite3_bind_blob64(stmt_, index, ptr, static_cast<sqlite3_uint64>(size),
                          SQLITE_STATIC) != SQLITE_OK) {
    throw CoreError("storage_failed", "Unable to bind static blob parameter");
  }
}

void Statement::bind_null(int index) {
  if (sqlite3_bind_null(stmt_, index) != SQLITE_OK) {
    throw CoreError("storage_failed", "Unable to bind null parameter");
  }
}

bool Statement::step_row() {
  const int rc = sqlite3_step(stmt_);
  if (rc == SQLITE_ROW) return true;
  if (rc == SQLITE_DONE) return false;
  check_step(rc);
  return false;
}

void Statement::step_done() {
  const int rc = sqlite3_step(stmt_);
  if (rc != SQLITE_DONE) check_step(rc);
}

bool Statement::is_null(int column) const {
  return sqlite3_column_type(stmt_, column) == SQLITE_NULL;
}

std::string Statement::column_text(int column) const {
  const unsigned char* text = sqlite3_column_text(stmt_, column);
  const int bytes = sqlite3_column_bytes(stmt_, column);
  if (!text || bytes <= 0) return {};
  return std::string(reinterpret_cast<const char*>(text), static_cast<size_t>(bytes));
}

std::string_view Statement::column_text_view(int column) const {
  const unsigned char* text = sqlite3_column_text(stmt_, column);
  const int bytes = sqlite3_column_bytes(stmt_, column);
  if (!text || bytes <= 0) return {};
  return std::string_view(reinterpret_cast<const char*>(text),
                          static_cast<size_t>(bytes));
}

std::optional<std::string> Statement::column_text_optional(int column) const {
  if (is_null(column)) return std::nullopt;
  return column_text(column);
}

int64_t Statement::column_int64(int column) const {
  return sqlite3_column_int64(stmt_, column);
}

double Statement::column_double(int column) const {
  return sqlite3_column_double(stmt_, column);
}

std::vector<uint8_t> Statement::column_blob(int column) const {
  const void* ptr = sqlite3_column_blob(stmt_, column);
  const int bytes = sqlite3_column_bytes(stmt_, column);
  if (!ptr || bytes <= 0) return {};
  const auto* raw = static_cast<const uint8_t*>(ptr);
  return std::vector<uint8_t>(raw, raw + static_cast<size_t>(bytes));
}

std::pair<const uint8_t*, size_t> Statement::column_blob_view(int column) const {
  const void* ptr = sqlite3_column_blob(stmt_, column);
  const int bytes = sqlite3_column_bytes(stmt_, column);
  if (!ptr || bytes <= 0) return {nullptr, 0};
  return {static_cast<const uint8_t*>(ptr), static_cast<size_t>(bytes)};
}

Transaction::Transaction(Database& db) : db_(db) { db_.exec("BEGIN IMMEDIATE;"); }

Transaction::~Transaction() {
  if (done_) return;
  try {
    db_.exec("ROLLBACK;");
  } catch (...) {
  }
}

void Transaction::commit() {
  db_.exec("COMMIT;");
  done_ = true;
}

int64_t pragma_int(Database& db, const char* pragma) {
  Statement stmt(db, (std::string("PRAGMA ") + pragma + ";").c_str());
  return stmt.step_row() ? stmt.column_int64(0) : 0;
}

bool table_exists(Database& db, const std::string& table) {
  Statement stmt(
      db,
      "SELECT 1 FROM sqlite_master WHERE type='table' AND name=? LIMIT 1;");
  stmt.bind_text(1, table);
  return stmt.step_row();
}

bool sqlite_error_code_is_transient(int code) {
  const int base = code & 0xFF;
  switch (base) {
    case SQLITE_BUSY:
    case SQLITE_LOCKED:
    case SQLITE_IOERR:
    case SQLITE_FULL:
    case SQLITE_CANTOPEN:
    case SQLITE_PROTOCOL:
    case SQLITE_NOMEM:
    case SQLITE_ABORT:
    case SQLITE_INTERRUPT:
    case SQLITE_PERM:
    case SQLITE_READONLY:
    case SQLITE_AUTH:
    case SQLITE_RANGE:
      return true;
    default:
      return false;
  }
}

bool sqlite_error_code_is_corrupt(int code) {
  const int base = code & 0xFF;
  return base == SQLITE_CORRUPT || base == SQLITE_NOTADB || base == SQLITE_MISMATCH;
}

bool table_has_columns(Database& db, const std::string& table,
                       const std::vector<std::string>& required_columns,
                       const std::vector<std::string>& primary_key_columns) {
  if (!table_exists(db, table)) return false;
  Statement stmt(db.get(), ("PRAGMA table_info(\"" + table + "\");").c_str());
  std::set<std::string> names;
  std::set<std::string> pk_columns;
  while (stmt.step_row()) {
    const std::string name = stmt.column_text(1);
    names.insert(name);
    if (stmt.column_int(5) > 0) pk_columns.insert(name);
  }
  for (const auto& required : required_columns) {
    if (names.find(required) == names.end()) return false;
  }
  std::set<std::string> expected_pk(primary_key_columns.begin(),
                                    primary_key_columns.end());
  return pk_columns == expected_pk;
}

bool table_has_column(Database& db, const std::string& table,
                      const std::string& column) {
  if (!table_exists(db, table)) return false;
  Statement stmt(db.get(), ("PRAGMA table_info(\"" + table + "\");").c_str());
  while (stmt.step_row()) {
    if (stmt.column_text(1) == column) return true;
  }
  return false;
}

}  // namespace meowo
