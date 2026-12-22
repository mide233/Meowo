#pragma once

#include <sqlite3.h>

#include <cstdint>
#include <filesystem>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace meowo {

// Thin RAII wrappers around SQLite. They keep all SQL error handling in one
// place so the domain modules read as straightforward use cases.

class Database {
 public:
  explicit Database(const std::filesystem::path& path,
                    int flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE);
  ~Database();
  Database(const Database&) = delete;
  Database& operator=(const Database&) = delete;
  Database(Database&& other) noexcept;
  Database& operator=(Database&& other) noexcept;

  // Opens an existing database read-only. If the plain read-only open cannot
  // initialize WAL shared memory (for example a writable WAL DB on a read-only
  // directory), an immutable URI fallback is used only when no -wal/-shm sidecar
  // exists, so committed WAL frames can never be silently ignored.
  static Database open_readonly(const std::filesystem::path& path);
  static Database open_readonly_immutable(const std::filesystem::path& path);

  sqlite3* get() const { return db_; }
  int error_code() const;
  std::string error_message() const;

  void exec(const char* sql);
  void exec(const std::string& sql) { exec(sql.c_str()); }
  void pragma(const std::string& statement);

  // Copies the live database (including committed WAL frames) into a
  // consistent standalone file at |target|.
  void backup_to(const std::filesystem::path& target);

  std::optional<bool> cached_pages_has_title() const {
    return pages_has_title_cache_;
  }
  void set_cached_pages_has_title(bool value) const {
    pages_has_title_cache_ = value;
  }

 private:
  sqlite3* db_ = nullptr;
  mutable std::optional<bool> pages_has_title_cache_;
};

class Statement {
 public:
  Statement(Database& db, const char* sql);
  explicit Statement(sqlite3* db, const char* sql);
  ~Statement();
  Statement(const Statement&) = delete;
  Statement& operator=(const Statement&) = delete;

  sqlite3_stmt* get() const { return stmt_; }
  void reset();

  void bind_text(int index, const std::string& value);
  void bind_text_static(int index, std::string_view value);
  void bind_text_optional(int index, const std::optional<std::string>& value);
  void bind_int64(int index, int64_t value);
  void bind_int(int index, int value) { bind_int64(index, value); }
  void bind_double(int index, double value);
  void bind_blob(int index, const void* data, size_t size);
  void bind_blob_static(int index, const void* data, size_t size);
  void bind_null(int index);

  bool step_row();
  void step_done();

  bool is_null(int column) const;
  std::string column_text(int column) const;
  std::string_view column_text_view(int column) const;
  std::optional<std::string> column_text_optional(int column) const;
  int64_t column_int64(int column) const;
  int column_int(int column) const { return static_cast<int>(column_int64(column)); }
  double column_double(int column) const;
  std::vector<uint8_t> column_blob(int column) const;
  std::pair<const uint8_t*, size_t> column_blob_view(int column) const;

 private:
  sqlite3_stmt* stmt_ = nullptr;

  void check_prepare(sqlite3* db, int rc, const char* sql);
  void check_step(int rc);
};

// BEGIN IMMEDIATE / COMMIT / ROLLBACK. Nested transactions are intentionally
// not supported; keep each use case a single flat transaction.
class Transaction {
 public:
  explicit Transaction(Database& db);
  ~Transaction();
  Transaction(const Transaction&) = delete;
  Transaction& operator=(const Transaction&) = delete;

  void commit();

 private:
  Database& db_;
  bool done_ = false;
};

int64_t pragma_int(Database& db, const char* pragma);
bool table_exists(Database& db, const std::string& table);
bool sqlite_error_code_is_transient(int code);
bool sqlite_error_code_is_corrupt(int code);
bool table_has_columns(Database& db, const std::string& table,
                       const std::vector<std::string>& required_columns,
                       const std::vector<std::string>& primary_key_columns);
bool table_has_column(Database& db, const std::string& table,
                      const std::string& column);

}  // namespace meowo
