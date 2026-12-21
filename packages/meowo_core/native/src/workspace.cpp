#include "workspace.h"

#include "asset_store.h"
#include "common/error.h"
#include "common/platform_fs.h"
#include "document_store.h"
#include "markdown_export.h"
#include "vault_backup.h"

#include <algorithm>
#include <chrono>
#include <limits>
#include <cstdio>
#include <cstring>
#include <system_error>
#include <thread>
#include <unordered_set>
#include <vector>

namespace fs = std::filesystem;

namespace meowo {

namespace {

constexpr const char* kWorkspaceSchema = R"SQL(
CREATE TABLE folders (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  parent_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
  created_at INTEGER NOT NULL
);
CREATE TABLE documents (
  id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  kind TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
  favorite INTEGER NOT NULL DEFAULT 0,
  deleted_at INTEGER,
  last_opened INTEGER,
  page_count INTEGER NOT NULL DEFAULT 0,
  book_format TEXT,
  author TEXT,
  search_text TEXT NOT NULL DEFAULT ''
);
CREATE INDEX documents_updated_idx ON documents(updated_at DESC);
CREATE TABLE settings (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);
CREATE TABLE todo_lists (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  color INTEGER,
  icon TEXT,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE TABLE todo_items (
  id TEXT PRIMARY KEY,
  list_id TEXT REFERENCES todo_lists(id) ON DELETE SET NULL,
  title TEXT NOT NULL,
  completed INTEGER NOT NULL DEFAULT 0,
  completed_at INTEGER,
  important INTEGER NOT NULL DEFAULT 0,
  my_day_date TEXT,
  due_date TEXT,
  note TEXT NOT NULL DEFAULT '',
  steps_json TEXT NOT NULL DEFAULT '[]',
  source_ref_json TEXT,
  recurrence_json TEXT,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE INDEX todo_items_list_idx ON todo_items(list_id, completed, sort_order, created_at DESC);
CREATE INDEX todo_items_due_idx ON todo_items(due_date);
CREATE TABLE memos (
  id TEXT PRIMARY KEY,
  document_id TEXT NOT NULL UNIQUE,
  basic_markdown TEXT NOT NULL DEFAULT '',
  detail_markdown TEXT NOT NULL DEFAULT '',
  basic_assets_json TEXT NOT NULL DEFAULT '[]',
  detail_assets_json TEXT NOT NULL DEFAULT '[]',
  source_ref_json TEXT,
  pinned INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE INDEX memos_created_idx ON memos(created_at ASC);
CREATE TABLE memo_tags (
  memo_id TEXT NOT NULL REFERENCES memos(id) ON DELETE CASCADE,
  tag TEXT NOT NULL,
  PRIMARY KEY (memo_id, tag)
);
CREATE INDEX memo_tags_tag_idx ON memo_tags(tag, memo_id);
CREATE TABLE flashcards (
  id TEXT PRIMARY KEY,
  front_markdown TEXT NOT NULL,
  back_markdown TEXT NOT NULL,
  deck TEXT NOT NULL DEFAULT '',
  source_ref_json TEXT,
  ease REAL NOT NULL DEFAULT 2.5,
  interval_days INTEGER NOT NULL DEFAULT 0,
  repetitions INTEGER NOT NULL DEFAULT 0,
  due_at INTEGER NOT NULL,
  last_reviewed_at INTEGER,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  fsrs_stability REAL NOT NULL DEFAULT 0.0,
  fsrs_difficulty REAL NOT NULL DEFAULT 0.0,
  fsrs_state INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX flashcards_due_idx ON flashcards(due_at ASC);
CREATE INDEX flashcards_deck_idx ON flashcards(deck, due_at ASC);
CREATE TABLE study_activity (
  day_iso TEXT PRIMARY KEY,
  reviews INTEGER NOT NULL DEFAULT 0,
  notes_edited INTEGER NOT NULL DEFAULT 0,
  memos_created INTEGER NOT NULL DEFAULT 0
);
)SQL";

constexpr const char* kWorkspaceV2ToV3Sql = R"SQL(
CREATE TABLE IF NOT EXISTS todo_lists (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  color INTEGER,
  icon TEXT,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE TABLE IF NOT EXISTS todo_items (
  id TEXT PRIMARY KEY,
  list_id TEXT REFERENCES todo_lists(id) ON DELETE SET NULL,
  title TEXT NOT NULL,
  completed INTEGER NOT NULL DEFAULT 0,
  completed_at INTEGER,
  important INTEGER NOT NULL DEFAULT 0,
  my_day_date TEXT,
  due_date TEXT,
  note TEXT NOT NULL DEFAULT '',
  steps_json TEXT NOT NULL DEFAULT '[]',
  source_ref_json TEXT,
  recurrence_json TEXT,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS todo_items_list_idx ON todo_items(list_id, completed, sort_order, created_at DESC);
CREATE INDEX IF NOT EXISTS todo_items_due_idx ON todo_items(due_date);
CREATE TABLE IF NOT EXISTS memos (
  id TEXT PRIMARY KEY,
  document_id TEXT NOT NULL UNIQUE,
  basic_markdown TEXT NOT NULL DEFAULT '',
  detail_markdown TEXT NOT NULL DEFAULT '',
  basic_assets_json TEXT NOT NULL DEFAULT '[]',
  detail_assets_json TEXT NOT NULL DEFAULT '[]',
  source_ref_json TEXT,
  pinned INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL
);
CREATE INDEX IF NOT EXISTS memos_created_idx ON memos(created_at ASC);
CREATE TABLE IF NOT EXISTS memo_tags (
  memo_id TEXT NOT NULL REFERENCES memos(id) ON DELETE CASCADE,
  tag TEXT NOT NULL,
  PRIMARY KEY (memo_id, tag)
);
CREATE INDEX IF NOT EXISTS memo_tags_tag_idx ON memo_tags(tag, memo_id);
CREATE TABLE IF NOT EXISTS flashcards (
  id TEXT PRIMARY KEY,
  front_markdown TEXT NOT NULL,
  back_markdown TEXT NOT NULL,
  deck TEXT NOT NULL DEFAULT '',
  source_ref_json TEXT,
  ease REAL NOT NULL DEFAULT 2.5,
  interval_days INTEGER NOT NULL DEFAULT 0,
  repetitions INTEGER NOT NULL DEFAULT 0,
  due_at INTEGER NOT NULL,
  last_reviewed_at INTEGER,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  fsrs_stability REAL NOT NULL DEFAULT 0.0,
  fsrs_difficulty REAL NOT NULL DEFAULT 0.0,
  fsrs_state INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX IF NOT EXISTS flashcards_due_idx ON flashcards(due_at ASC);
CREATE INDEX IF NOT EXISTS flashcards_deck_idx ON flashcards(deck, due_at ASC);
CREATE TABLE IF NOT EXISTS study_activity (
  day_iso TEXT PRIMARY KEY,
  reviews INTEGER NOT NULL DEFAULT 0,
  notes_edited INTEGER NOT NULL DEFAULT 0,
  memos_created INTEGER NOT NULL DEFAULT 0
);
)SQL";

bool valid_setting_key(const std::string& key) {
  if (key.empty() || key.size() > 64) return false;
  return std::all_of(key.begin(), key.end(), [](unsigned char c) {
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
           (c >= '0' && c <= '9') || c == '_' || c == '-' || c == '.';
  });
}

std::string now_stamp() {
  const int64_t ms = now_ms();
  return std::to_string(ms);
}

bool workspace_schema_v2_valid(Database& db) {
  return table_has_columns(db, "folders", {"id", "name", "parent_id", "created_at"},
                           {"id"}) &&
         table_has_columns(db, "documents",
                           {"id", "title", "kind", "created_at", "updated_at",
                            "folder_id", "favorite", "deleted_at", "last_opened",
                            "page_count", "book_format", "author", "search_text"},
                           {"id"}) &&
         table_has_columns(db, "settings", {"key", "value"}, {"key"});
}

bool workspace_schema_v3_valid(Database& db) {
  return workspace_schema_v2_valid(db) &&
         table_has_columns(db, "todo_lists",
                           {"id", "name", "color", "icon", "sort_order",
                            "created_at", "updated_at"},
                           {"id"}) &&
         table_has_columns(db, "todo_items",
                           {"id", "list_id", "title", "completed", "completed_at",
                            "important", "my_day_date", "due_date", "note",
                            "steps_json", "sort_order", "created_at", "updated_at"},
                           {"id"}) &&
         table_has_columns(db, "memos",
                           {"id", "document_id", "basic_markdown", "detail_markdown",
                            "basic_assets_json", "detail_assets_json", "pinned",
                            "created_at", "updated_at"},
                           {"id"});
}

bool workspace_schema_valid_for_version(Database& db, int version) {
  if (version == 2) return workspace_schema_v2_valid(db);
  if (version == kWorkspaceSchemaVersion) return workspace_schema_v3_valid(db);
  return false;
}

bool sqlite_error_is_readonly_condition(int code) {
  const int base = code & 0xFF;
  return base == SQLITE_READONLY || base == SQLITE_PERM || base == SQLITE_CANTOPEN;
}

constexpr size_t kMaxCatalogSnippetQueryBytes = 1024;
constexpr size_t kMaxCatalogSnippetScalars = 160;
constexpr size_t kMaxCatalogSearchTextBytes = 8ull * 1024ull * 1024ull;

bool is_catalog_snippet_space_or_control(uint32_t cp) {
  if (cp < 0x20u || (cp >= 0x7Fu && cp <= 0x9Fu)) return true;
  if (cp == 0x20u || cp == 0xA0u || cp == 0x1680u) return true;
  if (cp >= 0x2000u && cp <= 0x200Au) return true;
  if (cp == 0x2028u || cp == 0x2029u || cp == 0x202Fu || cp == 0x205Fu) {
    return true;
  }
  return cp == 0x3000u;
}

void decode_catalog_scalar(const std::string& text, size_t limit, size_t& index,
                           uint32_t& cp) {
  const unsigned char lead = static_cast<unsigned char>(text[index]);
  size_t length = 1;
  if (lead < 0x80u) {
    cp = lead;
    ++index;
    return;
  }
  if ((lead & 0xE0u) == 0xC0u) {
    length = 2;
  } else if ((lead & 0xF0u) == 0xE0u) {
    length = 3;
  } else if ((lead & 0xF8u) == 0xF0u) {
    length = 4;
  } else {
    cp = 0xFFFDu;
    ++index;
    return;
  }
  if (index + length > limit) {
    cp = 0xFFFDu;
    ++index;
    return;
  }
  uint32_t value = 0;
  if (length == 2) value = lead & 0x1Fu;
  else if (length == 3) value = lead & 0x0Fu;
  else value = lead & 0x07u;
  for (size_t i = 1; i < length; ++i) {
    const unsigned char byte = static_cast<unsigned char>(text[index + i]);
    if ((byte & 0xC0u) != 0x80u) {
      cp = 0xFFFDu;
      ++index;
      return;
    }
    value = (value << 6) | (byte & 0x3Fu);
  }
  bool valid = true;
  if (length == 2) {
    valid = lead >= 0xC2u;
  } else if (length == 3) {
    if (lead == 0xE0u) valid = value >= 0x800u;
    else if (lead == 0xEDu) valid = value <= 0xD7FFu;
  } else {
    valid = value >= 0x10000u && value <= 0x10FFFFu;
  }
  if (!valid) {
    cp = 0xFFFDu;
    ++index;
    return;
  }
  cp = value;
  index += length;
}

void append_catalog_scalar(std::string& out, uint32_t cp) {
  if (cp <= 0 || cp > 0x10FFFFu || (cp >= 0xD800u && cp <= 0xDFFFu)) {
    out.append("\xEF\xBF\xBD");
    return;
  }
  if (cp < 0x80u) {
    out.push_back(static_cast<char>(cp));
  } else if (cp < 0x800u) {
    out.push_back(static_cast<char>(0xC0u | (cp >> 6)));
    out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
  } else if (cp < 0x10000u) {
    out.push_back(static_cast<char>(0xE0u | (cp >> 12)));
    out.push_back(static_cast<char>(0x80u | ((cp >> 6) & 0x3Fu)));
    out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
  } else {
    out.push_back(static_cast<char>(0xF0u | (cp >> 18)));
    out.push_back(static_cast<char>(0x80u | ((cp >> 12) & 0x3Fu)));
    out.push_back(static_cast<char>(0x80u | ((cp >> 6) & 0x3Fu)));
    out.push_back(static_cast<char>(0x80u | (cp & 0x3Fu)));
  }
}

unsigned char fold_catalog_ascii(unsigned char value) {
  return (value >= 'A' && value <= 'Z')
             ? static_cast<unsigned char>(value + ('a' - 'A'))
             : value;
}

// Literal substring search matching SQLite LIKE semantics: only ASCII A-Z are
// case-insensitive, while all other bytes (including non-ASCII) compare exact.
bool find_catalog_match(const std::string& haystack, size_t start,
                        const std::string& needle, size_t& match_start,
                        size_t& match_end) {
  if (needle.empty() || start >= haystack.size() ||
      needle.size() > haystack.size() - start) {
    return false;
  }
  std::vector<size_t> prefix(needle.size(), 0);
  for (size_t i = 1, j = 0; i < needle.size(); ++i) {
    const unsigned char needle_i = fold_catalog_ascii(
        static_cast<unsigned char>(needle[i]));
    while (j > 0 &&
           needle_i != fold_catalog_ascii(static_cast<unsigned char>(needle[j]))) {
      j = prefix[j - 1];
    }
    if (needle_i ==
        fold_catalog_ascii(static_cast<unsigned char>(needle[j]))) {
      ++j;
    }
    prefix[i] = j;
  }
  size_t matched = 0;
  for (size_t i = start; i < haystack.size(); ++i) {
    const unsigned char value =
        fold_catalog_ascii(static_cast<unsigned char>(haystack[i]));
    while (matched > 0 &&
           value != fold_catalog_ascii(
                        static_cast<unsigned char>(needle[matched]))) {
      matched = prefix[matched - 1];
    }
    if (value ==
        fold_catalog_ascii(static_cast<unsigned char>(needle[matched]))) {
      ++matched;
    }
    if (matched == needle.size()) {
      match_start = i + 1 - needle.size();
      match_end = i + 1;
      return true;
    }
  }
  return false;
}

std::vector<uint32_t> collect_catalog_scalars_before(
    const std::string& text, size_t start, size_t match_start,
    size_t max_scalars) {
  std::vector<uint32_t> scalars;
  if (max_scalars == 0 || start >= match_start) return scalars;
  const size_t window = max_scalars * 4 + 4;
  size_t candidate =
      match_start > window ? match_start - window : start;
  if (candidate < start) candidate = start;
  // Back up to the leading byte of a scalar so a valid multi-byte sequence is
  // not split into replacement characters at the window edge.
  while (candidate > start &&
         (static_cast<unsigned char>(text[candidate]) & 0xC0u) == 0x80u) {
    --candidate;
  }
  size_t index = candidate;
  while (index < match_start) {
    uint32_t cp = 0;
    decode_catalog_scalar(text, match_start, index, cp);
    if (scalars.size() >= max_scalars) scalars.erase(scalars.begin());
    scalars.push_back(cp);
  }
  return scalars;
}

std::vector<uint32_t> collect_catalog_scalars_after(
    const std::string& text, size_t match_end, size_t max_scalars) {
  std::vector<uint32_t> scalars;
  size_t index = match_end;
  while (index < text.size() && scalars.size() < max_scalars) {
    uint32_t cp = 0;
    decode_catalog_scalar(text, text.size(), index, cp);
    scalars.push_back(cp);
  }
  return scalars;
}

struct CatalogSnippet {
  std::string before;
  std::string match;
  std::string after;
};

bool build_catalog_snippet(const std::string& title,
                           const std::string& search_text,
                           const std::string& query, CatalogSnippet& out) {
  if (query.empty() || query.size() > kMaxCatalogSnippetQueryBytes) {
    return false;
  }
  if (search_text.empty() ||
      search_text.size() > kMaxCatalogSearchTextBytes) {
    return false;
  }
  size_t body_start = 0;
  const std::string title_prefix = title + "\n";
  if (search_text.size() >= title_prefix.size() &&
      search_text.compare(0, title_prefix.size(), title_prefix) == 0) {
    body_start = title_prefix.size();
  }
  size_t match_start = 0;
  size_t match_end = 0;
  if (!find_catalog_match(search_text, body_start, query, match_start,
                          match_end)) {
    return false;
  }

  std::vector<uint32_t> match_scalars;
  size_t index = match_start;
  while (index < match_end &&
         match_scalars.size() < kMaxCatalogSnippetScalars) {
    uint32_t cp = 0;
    decode_catalog_scalar(search_text, match_end, index, cp);
    match_scalars.push_back(cp);
  }
  std::vector<uint32_t> before_scalars;
  std::vector<uint32_t> after_scalars;
  if (match_scalars.size() < kMaxCatalogSnippetScalars) {
    const size_t remaining = kMaxCatalogSnippetScalars - match_scalars.size();
    const std::vector<uint32_t> before_all =
        collect_catalog_scalars_before(search_text, body_start, match_start,
                                       remaining);
    const std::vector<uint32_t> after_all =
        collect_catalog_scalars_after(search_text, match_end, remaining);
    size_t take_before = std::min(before_all.size(), remaining / 2);
    size_t take_after =
        std::min(after_all.size(), remaining - take_before);
    const size_t leftover = remaining - take_before - take_after;
    if (leftover > 0 && before_all.size() > take_before) {
      take_before += std::min(leftover, before_all.size() - take_before);
    }
    before_scalars.assign(before_all.end() -
                              static_cast<std::ptrdiff_t>(take_before),
                          before_all.end());
    after_scalars.assign(after_all.begin(),
                         after_all.begin() +
                             static_cast<std::ptrdiff_t>(take_after));
  }

  std::string segments[3];
  size_t output_scalars = 0;
  bool has_output = false;
  bool pending_space = false;
  int last_segment = -1;
  auto emit = [&](int segment, uint32_t cp) {
    if (output_scalars >= kMaxCatalogSnippetScalars) return false;
    append_catalog_scalar(segments[segment], cp);
    ++output_scalars;
    return true;
  };
  auto process = [&](const std::vector<uint32_t>& scalars, int segment) {
    for (const uint32_t cp : scalars) {
      if (is_catalog_snippet_space_or_control(cp)) {
        if (has_output) pending_space = true;
        continue;
      }
      if (pending_space) {
        int space_segment = last_segment;
        if (last_segment == 1 && segment != 1) {
          space_segment = segment;
        } else if (last_segment != 1 && segment == 1) {
          space_segment = last_segment;
        }
        if (space_segment < 0 || !emit(space_segment, ' ')) return false;
        pending_space = false;
      }
      if (!emit(segment, cp)) return false;
      has_output = true;
      last_segment = segment;
    }
    return true;
  };
  if (!process(before_scalars, 0) || !process(match_scalars, 1) ||
      !process(after_scalars, 2)) {
    return false;
  }
  if (segments[1].empty()) return false;
  out.before = std::move(segments[0]);
  out.match = std::move(segments[1]);
  out.after = std::move(segments[2]);
  return true;
}

void validate_export_target(const fs::path& target_path, bool overwrite) {
  const fs::path parent =
      target_path.parent_path().empty() ? fs::path(".") : target_path.parent_path();
  if (!is_directory_path(parent)) {
    throw CoreError("target_directory_missing", "Target directory does not exist");
  }
  std::error_code ec;
  const auto status = fs::symlink_status(target_path, ec);
  if (ec == std::errc::no_such_file_or_directory ||
      ec == std::errc::not_a_directory || ec == std::errc::filename_too_long) {
    return;
  }
  if (ec) {
    throw CoreError("target_directory_missing",
                    "Unable to inspect target path: " + ec.message());
  }
  if (!fs::exists(status)) return;
  if (!overwrite) throw CoreError("target_exists", "Target file already exists");
  if (!fs::is_regular_file(status)) {
    throw CoreError("target_exists", "Target exists and is not a regular file");
  }
}

}  // namespace

Workspace::Workspace(fs::path root, bool take_lock)
    : root_(fs::absolute(std::move(root))),
      workspace_path_(root_ / "workspace.sqlite") {
  if (take_lock) {
    ensure_directory(root_, "workspace_open_failed");
  } else if (!is_directory_path(root_)) {
    throw CoreError("workspace_unavailable", "Library directory does not exist");
  }
  if (take_lock) acquire_lock();

  bool fresh = false;
  if (!path_entry_exists(workspace_path_)) {
    if (!take_lock) {
      throw CoreError("workspace_unavailable", "Workspace database is missing");
    }
    if (read_only_) {
      // The first instance may still be creating the file while holding the
      // lock; wait briefly for it instead of showing a misleading error.
      for (int i = 0; i < 100 && !path_entry_exists(workspace_path_); ++i) {
        std::this_thread::sleep_for(std::chrono::milliseconds(20));
      }
      if (!path_entry_exists(workspace_path_)) {
        throw CoreError("workspace_unavailable", "Another instance is initializing the library");
      }
    } else {
      fresh = true;
    }
  }
  if (!fresh) {
    const ProbeResult probe = probe_workspace_db(workspace_path_);
    if (probe.status == ProbeStatus::kUnavailable) {
      throw CoreError("workspace_unavailable",
                      probe.message.empty() ? "Library is temporarily unavailable" : probe.message);
    }
    if (probe.status == ProbeStatus::kInvalidFormat) {
      if (read_only_ || !take_lock) {
        throw CoreError("workspace_format_unsupported",
                        "The library uses an old or invalid format; close other instances and restart");
      }
      archive_legacy_workspace();
      fresh = true;
    }
  }

  if (fresh) {
    ensure_directory(documents_dir(), "workspace_open_failed");
  } else if (!is_directory_path(documents_dir())) {
    throw CoreError("workspace_unavailable", "Library documents directory is missing");
  }
  open_or_create_workspace_db(fresh, take_lock);
  book_sessions_ = std::make_unique<BookSessionCache>();
  // Background workers (take_lock=false) only perform one focused operation;
  // they must not scan or clean the library while the UI instance owns it.
  if (!read_only_ && take_lock) {
    cleanup_import_artifacts();
    reconcile_catalog();
  }
}

Workspace::~Workspace() {
  if (book_sessions_) book_sessions_->clear();
}

void Workspace::acquire_lock() {
  const fs::path lock_path = root_ / ".meowo.lock";
  std::string err;
  const LockStatus status = lock_.try_lock_exclusive(lock_path, err);
  if (status == LockStatus::kLocked) {
    read_only_ = false;
    return;
  }
  if (status == LockStatus::kReadOnlyFs || status == LockStatus::kContended) {
    // Either the directory is read-only or another instance owns the lock:
    // keep the door open in strict read-only mode.
    read_only_ = true;
    return;
  }
  throw CoreError("workspace_open_failed",
                  "Unable to lock library: " + err);
}

Workspace::ProbeResult Workspace::probe_workspace_db(const fs::path& path) const {
  ProbeResult result;
  std::error_code status_ec;
  const auto status = fs::symlink_status(path, status_ec);
  if (status_ec || !fs::exists(status)) {
    result.status = ProbeStatus::kUnavailable;
    result.message = "Unable to inspect workspace database";
    return result;
  }
  if (!fs::is_regular_file(status)) {
    result.status = ProbeStatus::kInvalidFormat;
    result.message = "Workspace path is not a regular file";
    return result;
  }
  const auto check_db = [&](Database& probe) -> ProbeResult {
    ProbeResult checked;
    if (pragma_int(probe, "application_id") != kApplicationId) {
      checked.status = ProbeStatus::kInvalidFormat;
      checked.message = "Workspace application id mismatch";
      return checked;
    }
    const int version = pragma_int(probe, "user_version");
    if (version != 2 && version != kWorkspaceSchemaVersion) {
      checked.status = ProbeStatus::kInvalidFormat;
      checked.message = "Workspace schema version mismatch";
      return checked;
    }
    if (!workspace_schema_valid_for_version(probe, version)) {
      checked.status = ProbeStatus::kInvalidFormat;
      checked.message = "Workspace schema is incomplete";
      return checked;
    }
    checked.status = ProbeStatus::kValid;
    return checked;
  };
  const bool has_sidecars =
      path_entry_exists(fs::path(path.string() + "-wal")) ||
      path_entry_exists(fs::path(path.string() + "-shm"));
  try {
    Database probe = Database::open_readonly(path);
    try {
      return check_db(probe);
    } catch (const CoreError& e) {
      const int code = probe.error_code();
      if (sqlite_error_code_is_corrupt(code)) {
        result.status = ProbeStatus::kInvalidFormat;
        result.message = e.message();
        return result;
      }
      const int base = code & 0xFF;
      if (base == SQLITE_BUSY || base == SQLITE_LOCKED) {
        result.status = ProbeStatus::kUnavailable;
        result.message = e.message();
        return result;
      }
      if (!has_sidecars) {
        try {
          Database immutable = Database::open_readonly_immutable(path);
          try {
            return check_db(immutable);
          } catch (const CoreError& immutable_error) {
            if (sqlite_error_code_is_corrupt(immutable.error_code())) {
              result.status = ProbeStatus::kInvalidFormat;
            } else {
              result.status = ProbeStatus::kUnavailable;
            }
            result.message = immutable_error.message();
            return result;
          }
        } catch (const CoreError& immutable_open_error) {
          result.status = ProbeStatus::kUnavailable;
          result.message = immutable_open_error.message();
          return result;
        }
      }
      result.status = ProbeStatus::kUnavailable;
      result.message = e.message();
      return result;
    }
  } catch (const CoreError& e) {
    result.status = ProbeStatus::kUnavailable;
    result.message = e.message();
    return result;
  }
}

void Workspace::archive_legacy_workspace() {
  fs::path archive = root_ / ("legacy-archive-" + now_stamp());
  int suffix = 1;
  while (path_entry_exists(archive)) {
    archive = root_ / ("legacy-archive-" + now_stamp() + "-" + std::to_string(suffix++));
  }
  std::error_code ec;
  fs::create_directories(archive, ec);
  if (ec || !is_directory_path(archive)) {
    throw CoreError("workspace_archive_failed",
                    "Unable to create archive directory: " +
                        (ec ? ec.message() : std::string("not a directory")));
  }
  struct MovedEntry {
    fs::path from;
    fs::path to;
  };
  std::vector<MovedEntry> moved;
  const std::vector<std::string> entries = {
      "workspace.sqlite",    "workspace.sqlite-wal",
      "workspace.sqlite-shm", "workspace.sqlite-journal",
      "documents",           ".import",
  };
  for (const auto& name : entries) {
    const fs::path from = root_ / name;
    if (!path_entry_exists(from)) continue;
    const fs::path to = archive / name;
    ec.clear();
    fs::rename(from, to, ec);
    if (ec) {
      const std::string failure = ec.message();
      for (auto it = moved.rbegin(); it != moved.rend(); ++it) {
        std::error_code rollback_ec;
        fs::rename(it->to, it->from, rollback_ec);
      }
      std::error_code remove_ec;
      fs::remove(archive, remove_ec);
      throw CoreError("workspace_archive_failed",
                      "Unable to archive old library data: " + failure);
    }
    moved.push_back({from, to});
  }
  if (moved.empty()) {
    std::error_code remove_ec;
    fs::remove(archive, remove_ec);
    legacy_backup_.reset();
    return;
  }
  legacy_backup_ = archive.string();
}

void Workspace::open_readonly_workspace_db() {
  const bool has_sidecars =
      path_entry_exists(fs::path(workspace_path_.string() + "-wal")) ||
      path_entry_exists(fs::path(workspace_path_.string() + "-shm"));
  auto open_attempt = [&](bool immutable) {
    if (immutable) {
      return std::make_unique<Database>(
          Database::open_readonly_immutable(workspace_path_));
    }
    return std::make_unique<Database>(Database::open_readonly(workspace_path_));
  };
  try {
    db_ = open_attempt(false);
    db_->exec("PRAGMA query_only=ON;");
    db_->exec("PRAGMA foreign_keys=ON;");
    const int version = pragma_int(*db_, "user_version");
    if (pragma_int(*db_, "application_id") != kApplicationId ||
        !workspace_schema_valid_for_version(*db_, version)) {
      db_.reset();
      throw CoreError("workspace_format_unsupported", "Unsupported library format");
    }
    has_todo_memo_tables_ = (version >= 3);
    detect_or_upgrade_todo_memo_extensions(false);
    return;
  } catch (const CoreError& e) {
    if (e.code() == "workspace_format_unsupported") throw;
    const int original_code = db_ ? db_->error_code() : 0;
    db_.reset();
    if (!has_sidecars) {
      try {
        db_ = open_attempt(true);
        db_->exec("PRAGMA query_only=ON;");
        db_->exec("PRAGMA foreign_keys=ON;");
        const int version = pragma_int(*db_, "user_version");
        if (pragma_int(*db_, "application_id") != kApplicationId ||
            !workspace_schema_valid_for_version(*db_, version)) {
          db_.reset();
          throw CoreError("workspace_format_unsupported", "Unsupported library format");
        }
        has_todo_memo_tables_ = (version >= 3);
        detect_or_upgrade_todo_memo_extensions(false);
        return;
      } catch (const CoreError& immutable_error) {
        if (immutable_error.code() == "workspace_format_unsupported") throw;
        const int immutable_code = db_ ? db_->error_code() : 0;
        db_.reset();
        if (sqlite_error_code_is_transient(original_code) ||
            sqlite_error_code_is_transient(immutable_code)) {
          throw CoreError("workspace_unavailable", e.message());
        }
      }
    }
    if (sqlite_error_code_is_transient(original_code)) {
      throw CoreError("workspace_unavailable", e.message());
    }
    throw;
  }
}

void Workspace::open_or_create_workspace_db(bool fresh, bool take_lock) {
  if (read_only_) {
    open_readonly_workspace_db();
    return;
  }
  const bool existing_open = !fresh;
  bool fallback_readonly = false;
  try {
    const int flags = fresh ? (SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE)
                            : SQLITE_OPEN_READWRITE;
    db_ = std::make_unique<Database>(workspace_path_, flags);
    db_->exec("PRAGMA foreign_keys=ON;");
    if (fresh) {
      db_->exec("PRAGMA journal_mode=WAL;");
      db_->exec("PRAGMA synchronous=FULL;");
      db_->exec("PRAGMA application_id=" + std::to_string(kApplicationId) + ";");
      db_->exec("PRAGMA user_version=" + std::to_string(kWorkspaceSchemaVersion) + ";");
      db_->exec(kWorkspaceSchema);
      has_todo_memo_tables_ = true;
      has_todo_source_ref_column_ = true;
      has_memo_source_ref_column_ = true;
      has_recurrence_column_ = true;
      has_memo_tags_table_ = true;
      has_flashcards_table_ = true;
      has_fsrs_columns_ = true;
      has_study_activity_table_ = true;
    } else if (sqlite3_db_readonly(db_->get(), "main") != 0) {
      // SQLite may silently open a read-only file or directory read-write
      // as a read-only connection. Honor that condition so the workspace uses
      // strict read-only mode instead of failing on writes or WAL pragmas.
      db_.reset();
      fallback_readonly = true;
    } else {
      const int version = pragma_int(*db_, "user_version");
      if (pragma_int(*db_, "application_id") != kApplicationId ||
          !workspace_schema_valid_for_version(*db_, version)) {
        throw CoreError("workspace_format_unsupported", "Unsupported library format");
      }
      if (take_lock) {
        db_->exec("PRAGMA journal_mode=WAL;");
        db_->exec("PRAGMA synchronous=FULL;");
      }
      if (version == 2) {
        if (take_lock) {
          migrate_workspace_v2_to_v3();
          has_todo_memo_tables_ = true;
        } else {
          has_todo_memo_tables_ = false;
        }
      } else {
        has_todo_memo_tables_ = true;
      }
      detect_or_upgrade_todo_memo_extensions(take_lock && !read_only_);
    }
  } catch (const CoreError& e) {
    if (e.code() == "workspace_format_unsupported") throw;
    const int code = db_ ? db_->error_code() : 0;
    const bool readonly_failure =
        existing_open &&
        (e.code() == "storage_open_failed" ||
         (e.code() == "storage_failed" && sqlite_error_is_readonly_condition(code)));
    if (readonly_failure) {
      db_.reset();
      fallback_readonly = true;
    } else {
      if (sqlite_error_code_is_transient(code)) {
        throw CoreError("workspace_unavailable", e.message());
      }
      throw;
    }
  }
  if (fallback_readonly) {
    lock_.unlock();
    read_only_ = true;
    open_readonly_workspace_db();
  }
}

void Workspace::migrate_workspace_v2_to_v3() {
  Transaction tx(*db_);
  db_->exec(kWorkspaceV2ToV3Sql);
  db_->exec("PRAGMA user_version=" + std::to_string(kWorkspaceSchemaVersion) + ";");
  tx.commit();
}

void Workspace::cleanup_import_artifacts() {
  remove_tree_quietly(import_dir());
  std::error_code ec;
  for (fs::directory_iterator it(documents_dir(), ec), end; !ec && it != end;
       it.increment(ec)) {
    std::error_code entry_ec;
    const auto status = it->symlink_status(entry_ec);
    if (entry_ec || !fs::is_regular_file(status)) continue;
    const std::string name = it->path().filename().string();
    if (!name.empty() && name.front() == '.') {
      remove_path_quietly(it->path());
    }
  }
}

void Workspace::require_writable() const {
  if (read_only_) {
    throw CoreError("workspace_read_only",
                    "The library is open read-only in another instance");
  }
}

fs::path Workspace::document_path(const std::string& id) const {
  if (!safe_id(id)) throw CoreError("bad_request", "Invalid document id");
  return documents_dir() / document_file_name(id);
}

bool Workspace::find_folder(const std::string& id) const {
  if (!safe_id(id)) return false;
  Statement stmt(db_->get(), "SELECT 1 FROM folders WHERE id=? LIMIT 1;");
  stmt.bind_text(1, id);
  return stmt.step_row();
}

int Workspace::folder_depth(const std::string& id) const {
  int depth = 0;
  std::string current = id;
  std::unordered_set<std::string> seen;
  while (!current.empty()) {
    if (!seen.insert(current).second) break;
    Statement stmt(db_->get(), "SELECT parent_id FROM folders WHERE id=?;");
    stmt.bind_text(1, current);
    if (!stmt.step_row()) return 0;
    ++depth;
    current = stmt.is_null(0) ? std::string() : stmt.column_text(0);
    if (depth > 32) break;
  }
  return depth;
}

json Workspace::summary_from_statement(Statement& stmt) const {
  const std::string book_format = stmt.is_null(10) ? std::string() : stmt.column_text(10);
  const std::string author = stmt.is_null(11) ? std::string() : stmt.column_text(11);
  return json{
      {"id", stmt.column_text(0)},
      {"title", stmt.column_text(1)},
      {"kind", stmt.column_text(2)},
      {"createdAt", stmt.column_int64(3)},
      {"updatedAt", stmt.column_int64(4)},
      {"folderId", stmt.is_null(5) ? json(nullptr) : json(stmt.column_text(5))},
      {"favorite", stmt.column_int(6) != 0},
      {"deletedAt", stmt.is_null(7) ? json(nullptr) : json(stmt.column_int64(7))},
      {"lastOpened", stmt.is_null(8) ? json(nullptr) : json(stmt.column_int64(8))},
      {"pageCount", stmt.column_int(9)},
      {"bookFormat", book_format.empty() ? json(nullptr) : json(book_format)},
      {"author", author.empty() ? json(nullptr) : json(author)},
  };
}

std::optional<json> Workspace::load_document_for_catalog(const std::string& id,
                                                         bool read_only) const {
  const fs::path path = documents_dir() / document_file_name(id);
  if (!path_entry_exists(path)) return std::nullopt;
  Database doc = open_document_db(path, read_only);
  const json meta = load_document_meta(doc);
  if (meta.value("id", "") != id) {
    throw CoreError("invalid_document_format",
                    "Document id does not match its file name");
  }
  const json pages = load_pages(doc);
  std::string search = document_search_text(doc);
  return json{{"document", meta}, {"pages", pages}, {"searchText", search}};
}

void Workspace::write_catalog_from_header(const std::string& id,
                                          const json& header,
                                          const std::string& search_text,
                                          bool allow_insert) {
  const json& meta = header.at("document");
  const json& pages = header.at("pages");
  std::string book_format;
  std::string author;
  if (meta.contains("book") && meta["book"].is_object()) {
    book_format = json_string(meta["book"], "format");
    author = json_string(meta["book"], "author");
  }
  const std::string title = json_string(meta, "title", "Untitled");
  const std::string kind = json_string(meta, "kind", "paged");
  const int64_t created = meta.value("createdAt", now_ms());
  const int64_t updated = meta.value("updatedAt", now_ms());
  const int page_count = static_cast<int>(pages.size());

  Statement update(
      db_->get(),
      "UPDATE documents SET title=?, kind=?, created_at=?, updated_at=?, page_count=?, "
      "book_format=?, author=?, search_text=? WHERE id=?;");
  update.bind_text(1, title);
  update.bind_text(2, kind);
  update.bind_int64(3, created);
  update.bind_int64(4, updated);
  update.bind_int(5, page_count);
  if (book_format.empty()) {
    update.bind_null(6);
  } else {
    update.bind_text(6, book_format);
  }
  if (author.empty()) {
    update.bind_null(7);
  } else {
    update.bind_text(7, author);
  }
  update.bind_text(8, search_text);
  update.bind_text(9, id);
  update.step_done();
  if (sqlite3_changes(db_->get()) > 0 || !allow_insert) return;

  Statement insert(
      db_->get(),
      "INSERT INTO documents(id, title, kind, created_at, updated_at, folder_id, "
      "favorite, deleted_at, last_opened, page_count, book_format, author, search_text) "
      "VALUES(?, ?, ?, ?, ?, NULL, 0, NULL, NULL, ?, ?, ?, ?);");
  insert.bind_text(1, id);
  insert.bind_text(2, title);
  insert.bind_text(3, kind);
  insert.bind_int64(4, created);
  insert.bind_int64(5, updated);
  insert.bind_int(6, page_count);
  if (book_format.empty()) {
    insert.bind_null(7);
  } else {
    insert.bind_text(7, book_format);
  }
  if (author.empty()) {
    insert.bind_null(8);
  } else {
    insert.bind_text(8, author);
  }
  insert.bind_text(9, search_text);
  insert.step_done();
}

void Workspace::sync_document_catalog(const std::string& id) {
  if (read_only_) return;
  const fs::path path = document_path(id);
  if (!path_entry_exists(path)) {
    Statement del(db_->get(), "DELETE FROM documents WHERE id=?;");
    del.bind_text(1, id);
    del.step_done();
    return;
  }
  const auto loaded = load_document_for_catalog(id, true);
  if (!loaded) return;
  Transaction tx(*db_);
  write_catalog_from_header(id, *loaded, loaded->value("searchText", ""), true);
  tx.commit();
}

bool Workspace::remove_document_files_checked(const std::string& id,
                                              std::string& message) const {
  const fs::path path = document_path(id);
  const std::vector<fs::path> targets = {
      path, fs::path(path.string() + "-wal"), fs::path(path.string() + "-shm"),
      fs::path(path.string() + "-journal"),
  };
  for (const auto& target : targets) {
    std::string local_message;
    if (!remove_file_checked(target, local_message)) {
      message = target.filename().string() + ": " + local_message;
      return false;
    }
  }
  return true;
}

bool Workspace::document_exists_in_catalog(const std::string& id) const {
  Statement stmt(db_->get(), "SELECT 1 FROM documents WHERE id=? LIMIT 1;");
  stmt.bind_text(1, id);
  return stmt.step_row();
}

void Workspace::reconcile_catalog() {
  std::unordered_set<std::string> present_ids;
  std::unordered_set<std::string> valid_ids;
  Transaction tx(*db_);
  std::error_code ec;
  fs::directory_iterator it(documents_dir(), ec);
  if (ec) {
    throw CoreError("storage_failed",
                    "Unable to scan documents directory: " + ec.message());
  }
  const fs::directory_iterator end;
  for (; it != end; it.increment(ec)) {
    if (ec) {
      throw CoreError("storage_failed",
                      "Unable to scan documents directory: " + ec.message());
    }
    std::error_code status_ec;
    const auto status = it->symlink_status(status_ec);
    if (status_ec) {
      throw CoreError("storage_failed",
                      "Unable to inspect documents directory entry: " +
                          status_ec.message());
    }
    if (!fs::is_regular_file(status)) continue;
    const fs::path file = it->path();
    if (file.extension() != ".meowo") continue;
    const std::string name = file.filename().string();
    if (name.empty() || name.front() == '.') continue;
    const std::string id = file.stem().string();
    if (!safe_id(id)) continue;
    present_ids.insert(id);
    try {
      const auto loaded = load_document_for_catalog(id, true);
      if (!loaded) continue;
      valid_ids.insert(id);
      write_catalog_from_header(id, *loaded, loaded->value("searchText", ""), true);
    } catch (const std::exception&) {
      // The file exists: keep any existing catalog row (folder/favorite/trash
      // metadata) so a corrupt or temporarily unreadable document never
      // silently revives or loses its metadata.
    }
  }
  if (ec) {
    throw CoreError("storage_failed",
                    "Unable to scan documents directory: " + ec.message());
  }

  std::vector<std::string> stale;
  {
    Statement stmt(db_->get(), "SELECT id FROM documents;");
    while (stmt.step_row()) {
      const std::string id = stmt.column_text(0);
      if (present_ids.find(id) != present_ids.end()) continue;
      if (valid_ids.find(id) != valid_ids.end()) continue;
      if (!safe_id(id)) {
        stale.push_back(id);
        continue;
      }
      const fs::path path = documents_dir() / document_file_name(id);
      if (!path_entry_exists(path)) stale.push_back(id);
    }
  }
  for (const auto& id : stale) {
    if (has_todo_memo_tables_) {
      Statement del_memo(db_->get(), "DELETE FROM memos WHERE document_id=?;");
      del_memo.bind_text(1, id);
      del_memo.step_done();
    }
    Statement del(db_->get(), "DELETE FROM documents WHERE id=?;");
    del.bind_text(1, id);
    del.step_done();
  }
  if (has_todo_memo_tables_) {
    db_->exec(
        "DELETE FROM memos WHERE document_id NOT IN (SELECT id FROM documents);");
  }
  tx.commit();
}

json Workspace::info() {
  const char* count_sql = has_todo_memo_tables_
                              ? "SELECT COUNT(*) FROM documents WHERE deleted_at IS NULL "
                                "AND id NOT IN (SELECT document_id FROM memos);"
                              : "SELECT COUNT(*) FROM documents WHERE deleted_at IS NULL;";
  Statement count(db_->get(), count_sql);
  count.step_row();
  json out{{"root", root_.string()},
           {"version", kCoreVersion},
           {"schema", has_todo_memo_tables_ ? kWorkspaceSchemaVersion : 2},
           {"documentSchema", kDocumentSchemaVersion},
           {"readOnly", read_only_},
           {"documentCount", count.column_int64(0)}};
  if (legacy_backup_) out["legacyBackup"] = *legacy_backup_;
  return out;
}

json Workspace::invoke(const json& request) {
  std::lock_guard<std::mutex> guard(invoke_mutex_);
  if (!request.is_object()) throw CoreError("bad_request", "Request must be an object");
  const std::string op = require_string_field(request, "op");

  static const std::unordered_set<std::string> kAllowedWhenReadOnly = {
      "workspace_info", "list_documents", "search", "open_document", "get_page",
      "list_folders",  "get_setting",    "list_settings", "asset_info",
      "list_assets",   "extract_asset",  "export_document", "export_markdown",
      "statistics",    "probe_book",     "render_book_pages_svg", "export_pdf",
      "get_book_reader_info", "get_book_page_reader_data", "search_book_text",
      "get_epub_reflow_page", "evict_book_session",
      "list_todo_lists", "list_todo_items", "list_memos", "list_memo_tags",
      "get_memo", "list_flashcards", "get_study_heatmap", "export_apkg",
      "list_document_backlinks", "get_knowledge_graph", "get_workspace_health",
      "export_workspace_backup", "inspect_workspace_backup",
  };
  if (read_only_ && kAllowedWhenReadOnly.find(op) == kAllowedWhenReadOnly.end()) {
    throw CoreError("workspace_read_only",
                    "The library is open read-only in another instance");
  }

  if (op == "workspace_info") return info();
  if (op == "list_documents") return list_documents(request);
  if (op == "search") return search(request);
  if (op == "create_document") return create_document(request);
  if (op == "open_document") return open_document(request);
  if (op == "get_page") return get_page(request);
  if (op == "save_document") return save_document(request);
  if (op == "rename_document") return rename_document(request);
  if (op == "toggle_favorite") return toggle_favorite(request);
  if (op == "move_document") return move_document(request);
  if (op == "delete_document") return delete_document(request);
  if (op == "restore_document") return restore_document(request);
  if (op == "purge_document") return purge_document(request);
  if (op == "bulk_document_action") return bulk_document_action(request);
  if (op == "bulk_purge_documents") return bulk_purge_documents(request);
  if (op == "empty_trash") return empty_trash();
  if (op == "list_folders") return list_folders();
  if (op == "create_folder") return create_folder(request);
  if (op == "rename_folder") return rename_folder(request);
  if (op == "delete_folder") return delete_folder(request);
  if (op == "get_setting") return get_setting(request);
  if (op == "list_settings") return list_settings(request);
  if (op == "set_setting") return set_setting(request);
  if (op == "statistics") return statistics();
  if (op == "add_asset_file") return add_asset_file(request);
  if (op == "extract_asset") return extract_asset(request);
  if (op == "asset_info") return asset_info(request);
  if (op == "list_assets") return list_assets(request);
  if (op == "delete_asset") return delete_asset(request);
  if (op == "export_document") return export_document(request);
  if (op == "import_document") return import_document(request);
  if (op == "export_markdown") return export_markdown(request);
  if (op == "probe_book") return probe_book(request);
  if (op == "import_book") return import_book(request);
  if (op == "import_markdown") return import_markdown(request);
  if (op == "render_book_pages_svg") return render_book_pages_svg(request);
  if (op == "export_pdf") return export_pdf(request);
  if (op == "get_book_reader_info") return get_book_reader_info(request);
  if (op == "get_book_page_reader_data") return get_book_page_reader_data(request);
  if (op == "search_book_text") return search_book_text(request);
  if (op == "get_epub_reflow_page") return get_epub_reflow_page(request);
  if (op == "evict_book_session") return evict_book_session(request);
  if (op == "list_todo_lists") return list_todo_lists();
  if (op == "create_todo_list") return create_todo_list(request);
  if (op == "update_todo_list") return update_todo_list(request);
  if (op == "delete_todo_list") return delete_todo_list(request);
  if (op == "list_todo_items") return list_todo_items(request);
  if (op == "create_todo_item") return create_todo_item(request);
  if (op == "update_todo_item") return update_todo_item(request);
  if (op == "delete_todo_item") return delete_todo_item(request);
  if (op == "reorder_todo_items") return reorder_todo_items(request);
  if (op == "list_memos") return list_memos(request);
  if (op == "list_memo_tags") return list_memo_tags();
  if (op == "get_memo") return get_memo(request);
  if (op == "create_memo") return create_memo(request);
  if (op == "update_memo") return update_memo(request);
  if (op == "delete_memo") return delete_memo(request);
  if (op == "promote_memo_to_note") return promote_memo_to_note(request);
  if (op == "list_flashcards") return list_flashcards(request);
  if (op == "create_flashcard") return create_flashcard(request);
  if (op == "update_flashcard") return update_flashcard(request);
  if (op == "delete_flashcard") return delete_flashcard(request);
  if (op == "review_flashcard") return review_flashcard(request);
  if (op == "get_study_heatmap") return get_study_heatmap(request);
  if (op == "import_apkg") return import_apkg(request);
  if (op == "export_apkg") return export_apkg(request);
  if (op == "list_document_backlinks") return list_document_backlinks(request);
  if (op == "get_knowledge_graph") return get_knowledge_graph(request);
  if (op == "get_workspace_health") return get_workspace_health();
  if (op == "optimize_workspace") return optimize_workspace();
  if (op == "export_workspace_backup") return export_workspace_backup(request);
  if (op == "inspect_workspace_backup") return inspect_workspace_backup(request);
  if (op == "restore_workspace_backup") return restore_workspace_backup(request);
  throw CoreError("unknown_op", "Unknown operation: " + op);
}

json Workspace::list_documents(const json& request) {
  const bool trash = optional_bool_field(request, "trash", false);
  const bool favorites = optional_bool_field(request, "favorites", false);
  const bool include_snippets =
      optional_bool_field(request, "includeSnippets", false);
  const std::string folder = optional_string_field(request, "folderId").value_or("");
  const std::string query = trim(optional_string_field(request, "query").value_or(""));
  const std::string sort = optional_string_field(request, "sort").value_or("updated");
  const bool snippets_active =
      include_snippets && !query.empty() &&
      query.size() <= kMaxCatalogSnippetQueryBytes;

  std::string sql =
      "SELECT id, title, kind, created_at, updated_at, folder_id, favorite, deleted_at, "
      "last_opened, page_count, book_format, author";
  if (snippets_active) {
    sql += ", CASE WHEN length(CAST(search_text AS BLOB)) <= ";
    sql += std::to_string(kMaxCatalogSearchTextBytes);
    sql += " THEN search_text ELSE NULL END";
  }
  sql += " FROM documents WHERE ";
  sql += trash ? "deleted_at IS NOT NULL" : "deleted_at IS NULL";
  if (has_todo_memo_tables_) {
    sql += " AND id NOT IN (SELECT document_id FROM memos)";
  }
  if (favorites) sql += " AND favorite=1";
  if (!folder.empty()) {
    if (!safe_id(folder)) throw CoreError("bad_request", "Invalid folder id");
    sql += " AND folder_id=?";
  }
  if (!query.empty()) sql += " AND (title LIKE ? ESCAPE '\\' OR search_text LIKE ? ESCAPE '\\')";
  if (sort == "opened") {
    sql += " ORDER BY last_opened DESC, id DESC;";
  } else if (sort == "created") {
    sql += " ORDER BY created_at DESC, id DESC;";
  } else if (sort == "title") {
    sql += " ORDER BY title COLLATE NOCASE ASC, id ASC;";
  } else {
    sql += " ORDER BY updated_at DESC, id DESC;";
  }
  Statement stmt(db_->get(), sql.c_str());
  int index = 1;
  if (!folder.empty()) stmt.bind_text(index++, folder);
  if (!query.empty()) {
    // Escape LIKE wildcards so a user searching for "%" finds literal text.
    std::string escaped;
    escaped.reserve(query.size() + 4);
    for (char c : query) {
      if (c == '%' || c == '_' || c == '\\') escaped.push_back('\\');
      escaped.push_back(c);
    }
    const std::string pattern = "%" + escaped + "%";
    stmt.bind_text(index++, pattern);
    stmt.bind_text(index++, pattern);
  }
  json items = json::array();
  while (stmt.step_row()) {
    json item = summary_from_statement(stmt);
    if (snippets_active && !stmt.is_null(12)) {
      const int bytes = sqlite3_column_bytes(stmt.get(), 12);
      if (bytes > 0 &&
          static_cast<size_t>(bytes) <= kMaxCatalogSearchTextBytes) {
        const std::string search_text = stmt.column_text(12);
        CatalogSnippet snippet;
        if (build_catalog_snippet(stmt.column_text(1), search_text, query,
                                  snippet)) {
          item["snippets"] = json::array(
              {json{{"before", std::move(snippet.before)},
                    {"match", std::move(snippet.match)},
                    {"after", std::move(snippet.after)}}});
        }
      }
    }
    items.push_back(std::move(item));
  }
  return json{{"items", items}};
}

json Workspace::search(const json& request) {
  json req = request;
  req["trash"] = false;
  req["favorites"] = false;
  (void)optional_bool_field(req, "includeSnippets", false);
  if (trim(optional_string_field(req, "query").value_or("")).empty()) {
    return json{{"items", json::array()}};
  }
  return list_documents(req);
}

json Workspace::create_document(const json& request) {
  require_writable();
  const std::string kind = optional_string_field(request, "kind").value_or("paged");
  if (kind != "paged" && kind != "infinite") {
    throw CoreError("bad_request", "Only paged or infinite documents can be created");
  }
  const json paper = paper_from_request(request);
  const std::string title =
      validate_title(require_string_field(request, "title", true));
  const std::string id = new_id();
  const std::string folder = optional_string_field(request, "folderId").value_or("");
  if (!folder.empty() && !find_folder(folder)) {
    throw CoreError("folder_not_found", "Folder not found");
  }
  const int64_t created = now_ms();
  const fs::path temp = documents_dir() / (".create-" + id + ".meowo");
  TempPath cleanup(temp);
  const std::string page_id = new_id();
  const std::string layer_id = new_id();
  {
    Database doc = create_new_document_db(temp);
    Transaction tx(doc);
    insert_document_row(
        doc, json{{"id", id}, {"title", title}, {"kind", kind},
                  {"createdAt", created}, {"updatedAt", created},
                  {"paper", paper}, {"book", nullptr}, {"brushes", default_brushes()}});
    insert_page_row(doc, json{{"id", page_id}, {"index", 0},
                              {"width", paper["width"]}, {"height", paper["height"]},
                              {"background", paper["background"]},
                              {"isNotePage", false}, {"sourceIndex", nullptr},
                              {"sourceAssetId", nullptr}, {"body", nullptr}});
    insert_layer_row(doc, json{{"id", layer_id}, {"pageId", page_id}, {"index", 0},
                               {"name", ""}, {"visible", true}, {"locked", false},
                               {"opacity", 1.0}});
    tx.commit();
    finalize_document_file(doc);
  }
  const fs::path final_path = document_path(id);
  std::string publish_message;
  const PublishStatus published = publish_temp_file(temp, final_path, false, publish_message);
  if (published != PublishStatus::kOk) {
    throw CoreError("storage_failed",
                    "Unable to create document file: " + publish_message);
  }
  cleanup.release();

  Transaction catalog(*db_);
  write_catalog_from_header(id, load_document_header(final_path, true), "", true);
  if (!folder.empty()) {
    Statement move(db_->get(), "UPDATE documents SET folder_id=? WHERE id=?;");
    move.bind_text(1, folder);
    move.bind_text(2, id);
    move.step_done();
  }
  Statement opened(db_->get(), "UPDATE documents SET last_opened=? WHERE id=?;");
  opened.bind_int64(1, created);
  opened.bind_text(2, id);
  opened.step_done();
  catalog.commit();
  return load_document_header(final_path, true);
}

json Workspace::open_document(const json& request) {
  const std::string id = require_string_field(request, "id");
  const fs::path path = document_path(id);
  if (!path_entry_exists(path)) throw CoreError("document_not_found", "Document not found");
  const json header = load_document_header(path, true);
  if (header["document"].value("id", "") != id) {
    throw CoreError("invalid_document_format", "Document id does not match its file name");
  }
  if (!read_only_) {
    Statement stmt(db_->get(), "UPDATE documents SET last_opened=? WHERE id=?;");
    stmt.bind_int64(1, now_ms());
    stmt.bind_text(2, id);
    stmt.step_done();
  }
  return header;
}

json Workspace::get_page(const json& request) {
  const std::string id = require_string_field(request, "documentId");
  const auto page_id = optional_string_field(request, "pageId");
  const auto raw_index = optional_int64_field(request, "pageIndex");
  if (raw_index && (*raw_index < 0 || *raw_index > std::numeric_limits<int>::max())) {
    throw CoreError("bad_request", "pageIndex is out of range");
  }
  if (page_id) {
    if (page_id->empty()) {
      throw CoreError("bad_request", "pageId must not be empty");
    }
    if (!safe_id(*page_id)) {
      throw CoreError("bad_request", "Invalid pageId");
    }
    Database doc = open_document_db(document_path(id), true);
    return load_page(doc, *page_id, -1);
  }
  Database doc = open_document_db(document_path(id), true);
  if (!raw_index) {
    throw CoreError("bad_request", "Either pageId or pageIndex is required");
  }
  return load_page(doc, "", static_cast<int>(*raw_index));
}

std::vector<uint8_t> Workspace::get_page_packed(const json& request) {
  std::lock_guard<std::mutex> guard(invoke_mutex_);
  if (!request.is_object()) throw CoreError("bad_request", "Request must be an object");
  const std::string id = require_string_field(request, "documentId");
  const auto page_id = optional_string_field(request, "pageId");
  const auto raw_index = optional_int64_field(request, "pageIndex");
  if (raw_index && (*raw_index < 0 || *raw_index > std::numeric_limits<int>::max())) {
    throw CoreError("bad_request", "pageIndex is out of range");
  }
  if (page_id) {
    if (page_id->empty()) throw CoreError("bad_request", "pageId must not be empty");
    if (!safe_id(*page_id)) throw CoreError("bad_request", "Invalid pageId");
    Database doc = open_document_db(document_path(id), true);
    return load_page_packed(doc, *page_id, -1);
  }
  Database doc = open_document_db(document_path(id), true);
  if (!raw_index) {
    throw CoreError("bad_request", "Either pageId or pageIndex is required");
  }
  return load_page_packed(doc, "", static_cast<int>(*raw_index));
}

json Workspace::save_document_packed(const uint8_t* payload, size_t payload_size) {
  std::lock_guard<std::mutex> guard(invoke_mutex_);
  require_writable();
  const PackedRequest packed = decode_mpk1_request(payload, payload_size);
  const std::string id = require_string_field(packed.header, "documentId");
  const fs::path path = document_path(id);
  if (!path_entry_exists(path)) throw CoreError("document_not_found", "Document not found");
  const SaveDocumentResult saved =
      save_document_file_packed(path, packed.header, packed.stroke_blobs);
  if (!saved.catalog_dirty) {
    Statement update(db_->get(), "UPDATE documents SET updated_at=? WHERE id=?;");
    update.bind_int64(1, saved.updated_at);
    update.bind_text(2, id);
    update.step_done();
    if (sqlite3_changes(db_->get()) == 0) {
      sync_document_catalog(id);
    }
  } else {
    sync_document_catalog(id);
  }
  return saved.payload;
}

json Workspace::save_document(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "documentId");
  const fs::path path = document_path(id);
  if (!path_entry_exists(path)) throw CoreError("document_not_found", "Document not found");
  const SaveDocumentResult saved = save_document_file_detailed(path, request);
  if (!saved.catalog_dirty) {
    Statement update(db_->get(), "UPDATE documents SET updated_at=? WHERE id=?;");
    update.bind_int64(1, saved.updated_at);
    update.bind_text(2, id);
    update.step_done();
    if (sqlite3_changes(db_->get()) == 0) {
      sync_document_catalog(id);
    }
  } else {
    sync_document_catalog(id);
  }
  return saved.payload;
}

namespace {

std::string ascii_lower_trim_ws(std::string s) {
  s = trim(std::move(s));
  for (char& ch : s) {
    if (ch >= 'A' && ch <= 'Z') ch = static_cast<char>(ch - 'A' + 'a');
  }
  return s;
}

size_t find_exact_backtick_run(std::string_view line, size_t from, size_t run) {
  size_t pos = from;
  while (pos < line.size()) {
    if (line[pos] == '`') {
      size_t r = 0;
      while (pos + r < line.size() && line[pos + r] == '`') r++;
      if (r == run) return pos;
      pos += r;
    } else {
      pos++;
    }
  }
  return std::string_view::npos;
}

std::string derive_memo_title_for_sync(const std::string& basic_md,
                                       const std::string& detail_md) {
  auto first_line = [](const std::string& text) -> std::string {
    size_t start = 0;
    while (start < text.size()) {
      size_t end = text.find('\n', start);
      if (end == std::string::npos) end = text.size();
      std::string line = trim(text.substr(start, end - start));
      size_t p = 0;
      while (p < line.size() &&
             (line[p] == '#' || line[p] == '>' || line[p] == '-' ||
              line[p] == '*' || line[p] == ' ')) {
        ++p;
      }
      line = trim(line.substr(p));
      if (!line.empty()) return truncate_utf8(line, 120);
      if (end == text.size()) break;
      start = end + 1;
    }
    return "";
  };
  std::string title = first_line(basic_md);
  if (title.empty()) title = first_line(detail_md);
  if (title.empty()) title = "Memo";
  return title;
}

std::string combine_memo_markdown_for_sync(const std::string& basic_md,
                                           const std::string& detail_md) {
  const bool has_basic = !trim(basic_md).empty();
  const bool has_detail = !trim(detail_md).empty();
  if (has_basic && has_detail) {
    return basic_md + "\n\n---\n\n" + detail_md;
  }
  if (has_basic) return basic_md;
  return detail_md;
}

std::optional<std::string> rewrite_wikilinks_in_markdown(
    const std::string& input,
    const std::string& old_norm,
    const std::string& new_title,
    int64_t& replacements_out) {
  if (old_norm.empty() || new_title.empty() ||
      input.find("[[") == std::string::npos) {
    return std::nullopt;
  }
  // Never emit illegal bracket/newline/pipe chars inside [[...]].
  if (new_title.find('[') != std::string::npos ||
      new_title.find(']') != std::string::npos ||
      new_title.find('\n') != std::string::npos ||
      new_title.find('\r') != std::string::npos ||
      new_title.find('|') != std::string::npos) {
    return std::nullopt;
  }

  std::string out;
  out.reserve(input.size() + 32);
  bool changed = false;
  bool in_fence = false;
  bool in_math_block = false;
  char fence_char = '\0';
  size_t fence_len = 0;

  size_t line_start = 0;
  while (line_start <= input.size()) {
    const size_t nl = input.find('\n', line_start);
    const bool has_nl = nl != std::string::npos;
    const size_t line_end = has_nl ? nl : input.size();
    std::string_view line(input.data() + line_start, line_end - line_start);

    // Strip trailing \r for fence/math block check only.
    std::string_view clean = line;
    if (!clean.empty() && clean.back() == '\r') {
      clean.remove_suffix(1);
    }
    size_t indent = 0;
    while (indent < clean.size() &&
           (clean[indent] == ' ' || clean[indent] == '\t')) {
      indent++;
    }
    std::string_view trimmed = clean.substr(indent);
    bool is_fence_line = false;
    if (!in_math_block && trimmed.size() >= 3 &&
        ((trimmed[0] == '`' && trimmed[1] == '`' && trimmed[2] == '`') ||
         (trimmed[0] == '~' && trimmed[1] == '~' && trimmed[2] == '~'))) {
      const char ch = trimmed[0];
      size_t run = 0;
      while (run < trimmed.size() && trimmed[run] == ch) run++;
      std::string_view rest = trimmed.substr(run);
      bool rest_ws = true;
      for (char c : rest) {
        if (c != ' ' && c != '\t') {
          rest_ws = false;
          break;
        }
      }
      if (!in_fence) {
        if (ch != '`' || rest.find('`') == std::string_view::npos) {
          in_fence = true;
          fence_char = ch;
          fence_len = run;
          is_fence_line = true;
        }
      } else if (ch == fence_char && run >= fence_len && rest_ws) {
        in_fence = false;
        fence_char = '\0';
        fence_len = 0;
        is_fence_line = true;
      }
    }

    bool is_math_fence_line = false;
    if (!in_fence && trimmed.size() >= 2 && trimmed[0] == '$' &&
        trimmed[1] == '$') {
      std::string_view rest = trimmed.substr(2);
      bool rest_ws = true;
      for (char c : rest) {
        if (c != ' ' && c != '\t') {
          rest_ws = false;
          break;
        }
      }
      if (rest_ws) {
        in_math_block = !in_math_block;
        is_math_fence_line = true;
      }
    }

    if (in_fence || is_fence_line || in_math_block || is_math_fence_line ||
        line.find("[[") == std::string_view::npos) {
      out.append(line.data(), line.size());
    } else {
      size_t i = 0;
      size_t code_ticks = 0;
      while (i < line.size()) {
        const char ch = line[i];
        if (code_ticks == 0 && ch == '\\' && i + 1 < line.size()) {
          out.push_back(ch);
          out.push_back(line[i + 1]);
          i += 2;
          continue;
        }
        if (ch == '`') {
          size_t run = 0;
          while (i + run < line.size() && line[i + run] == '`') run++;
          if (code_ticks == 0) {
            if (find_exact_backtick_run(line, i + run, run) !=
                std::string_view::npos) {
              code_ticks = run;
            }
          } else if (code_ticks == run) {
            code_ticks = 0;
          }
          out.append(line.data() + i, run);
          i += run;
          continue;
        }
        // Skip inline $...$ and $$...$$ math spans intact.
        if (code_ticks == 0 && ch == '$') {
          const bool is_double = (i + 1 < line.size() && line[i + 1] == '$');
          const size_t delim_len = is_double ? 2 : 1;
          const size_t content_start = i + delim_len;
          size_t close = std::string_view::npos;
          for (size_t k = content_start; k < line.size(); k++) {
            if (line[k] == '\\' && k + 1 < line.size()) {
              k++;
              continue;
            }
            if (is_double) {
              if (k + 1 < line.size() && line[k] == '$' && line[k + 1] == '$') {
                close = k;
                break;
              }
            } else {
              if (line[k] == '$') {
                close = k;
                break;
              }
            }
          }
          if (close != std::string_view::npos && close > content_start) {
            std::string_view expr = line.substr(content_start, close - content_start);
            const bool valid_single =
                is_double || (expr.front() != ' ' && expr.back() != ' ');
            if (valid_single) {
              const size_t span_end = close + delim_len;
              out.append(line.data() + i, span_end - i);
              i = span_end;
              continue;
            }
          }
        }
        if (code_ticks == 0 && ch == '[' && i + 1 < line.size() &&
            line[i + 1] == '[') {
          const size_t close = line.find("]]", i + 2);
          if (close != std::string_view::npos && close > i + 2) {
            const size_t next_open = line.find("[[", i + 2);
            if (next_open == std::string_view::npos || next_open > close) {
              std::string_view inner = line.substr(i + 2, close - (i + 2));
              if (inner.find('[') == std::string_view::npos &&
                  inner.find(']') == std::string_view::npos &&
                  inner.find('`') == std::string_view::npos) {
                const size_t bar = inner.find('|');
                std::string_view target_sv =
                    (bar == std::string_view::npos) ? inner
                                                    : inner.substr(0, bar);
                // Trim leading and trailing spaces/tabs before exact-title check.
                size_t trim_start = 0;
                while (trim_start < target_sv.size() &&
                       (target_sv[trim_start] == ' ' ||
                        target_sv[trim_start] == '\t')) {
                  trim_start++;
                }
                size_t trim_end = target_sv.size();
                while (trim_end > trim_start &&
                       (target_sv[trim_end - 1] == ' ' ||
                        target_sv[trim_end - 1] == '\t')) {
                  trim_end--;
                }
                std::string_view trimmed_target =
                    target_sv.substr(trim_start, trim_end - trim_start);

                // First check exact match on the unstripped title (supports docs
                // literally titled e.g. "Sprint #p2"); only strip trailing #pN
                // anchor when the unstripped title doesn't match directly.
                bool matched = false;
                std::string_view anchor_sv;
                if (ascii_lower_trim_ws(std::string(trimmed_target)) ==
                    old_norm) {
                  matched = true;
                } else {
                  const size_t hash = trimmed_target.rfind('#');
                  if (hash != std::string_view::npos && hash > 0 &&
                      hash + 2 <= trimmed_target.size() &&
                      (trimmed_target[hash + 1] == 'p' ||
                       trimmed_target[hash + 1] == 'P')) {
                    const std::string_view after_p =
                        trimmed_target.substr(hash + 2);
                    const size_t at = after_p.find('@');
                    const std::string_view digits =
                        (at == std::string_view::npos) ? after_p
                                                       : after_p.substr(0, at);
                    const std::string_view region =
                        (at == std::string_view::npos) ? std::string_view{}
                                                       : after_p.substr(at);
                    bool region_ok = region.empty();
                    if (!region_ok && region.front() == '@') {
                      std::string_view body = region.substr(1);
                      int vals[4] = {0, 0, 0, 0};
                      size_t rpos = 0;
                      region_ok = true;
                      for (int part = 0; part < 4; ++part) {
                        const size_t comma =
                            (part < 3) ? body.find(',', rpos)
                                       : std::string_view::npos;
                        if (part < 3 && comma == std::string_view::npos) {
                          region_ok = false;
                          break;
                        }
                        std::string_view tok =
                            (part < 3) ? body.substr(rpos, comma - rpos)
                                       : body.substr(rpos);
                        if (tok.empty() || tok.size() > 3) {
                          region_ok = false;
                          break;
                        }
                        int v = 0;
                        for (char c : tok) {
                          if (c < '0' || c > '9') {
                            region_ok = false;
                            break;
                          }
                          v = v * 10 + (c - '0');
                        }
                        if (!region_ok || v < 0 || v > 100) {
                          region_ok = false;
                          break;
                        }
                        vals[part] = v;
                        if (part < 3) rpos = comma + 1;
                      }
                      if (region_ok &&
                          !(vals[0] < vals[2] && vals[1] < vals[3])) {
                        region_ok = false;
                      }
                    }
                    if (region_ok && digits.size() >= 1 && digits.size() <= 6 &&
                        digits[0] != '0') {
                      bool all_digits = true;
                      for (char c : digits) {
                        if (c < '0' || c > '9') {
                          all_digits = false;
                          break;
                        }
                      }
                      if (all_digits) {
                        std::string_view title_sv =
                            trimmed_target.substr(0, hash);
                        if (ascii_lower_trim_ws(std::string(title_sv)) ==
                            old_norm) {
                          matched = true;
                          anchor_sv = trimmed_target.substr(hash);
                        }
                      }
                    }
                  }
                }
                if (matched) {
                  out.append("[[");
                  out.append(new_title);
                  if (!anchor_sv.empty()) {
                    out.append(anchor_sv.data(), anchor_sv.size());
                  }
                  if (bar != std::string_view::npos) {
                    out.append(inner.data() + bar, inner.size() - bar);
                  }
                  out.append("]]");
                  changed = true;
                  replacements_out++;
                  i = close + 2;
                  continue;
                }
              }
            }
          }
        }
        out.push_back(ch);
        i++;
      }
    }

    if (has_nl) {
      out.push_back('\n');
      line_start = nl + 1;
    } else {
      break;
    }
  }

  if (!changed) return std::nullopt;
  return out;
}

}  // namespace

json Workspace::rename_document(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  const std::string title = require_string_field(request, "title", true);
  const bool update_wiki_links =
      optional_bool_field(request, "updateWikiLinks", true);
  const fs::path path = document_path(id);
  if (!path_entry_exists(path)) throw CoreError("document_not_found", "Document not found");

  std::string old_title;
  {
    Statement prev(db_->get(), "SELECT title FROM documents WHERE id=?;");
    prev.bind_text(1, id);
    if (prev.step_row()) old_title = prev.column_text(0);
  }

  const json result = update_document_title(path, title);
  const std::string new_title = result["title"].get<std::string>();
  sync_document_catalog(id);

  int64_t updated_links = 0;
  std::vector<std::string> updated_document_ids;
  const std::string old_norm = ascii_lower_trim_ws(old_title);
  const std::string new_norm = ascii_lower_trim_ws(new_title);
  const bool title_changed = !old_title.empty() && old_title != new_title;

  // Check whether another non-trashed document shares old_norm; if ambiguous,
  // avoid rewriting [[Title]] links by name while still updating exact-ID SourceRefs.
  bool ambiguous_old_title = false;
  if (update_wiki_links && !old_norm.empty() && old_norm != new_norm) {
    Statement dup(
        db_->get(),
        "SELECT title FROM documents WHERE id != ? AND deleted_at IS NULL "
        "AND lower(trim(title)) = ? LIMIT 1;");
    dup.bind_text(1, id);
    dup.bind_text(2, old_norm);
    if (dup.step_row() &&
        ascii_lower_trim_ws(dup.column_text(0)) == old_norm) {
      ambiguous_old_title = true;
    }
  }

  const bool should_rewrite_wikilinks =
      update_wiki_links && !old_norm.empty() && old_norm != new_norm &&
      !ambiguous_old_title;

  if (update_wiki_links && (should_rewrite_wikilinks || title_changed)) {
    const int64_t ts = now_ms();
    // SourceRef documentTitle enforces kMaxSourceRefTitleBytes = 256.
    const std::string ref_title = truncate_utf8(new_title, 256);

    // 1. Refactor catalog memos, flashcards & SourceRef documentTitle atomically.
    std::vector<std::tuple<std::string, std::string, std::string, std::string>>
        memo_doc_syncs;
    {
      Transaction tx(*db_);
      if (has_todo_memo_tables_) {
        if (should_rewrite_wikilinks) {
          {
            Statement s(db_->get(),
                        "SELECT id, document_id, basic_markdown, detail_markdown "
                        "FROM memos "
                        "WHERE instr(basic_markdown, '[[') > 0 "
                        "OR instr(detail_markdown, '[[') > 0;");
            while (s.step_row()) {
              const std::string mid = s.column_text(0);
              const std::string mdoc = s.column_text(1);
              const std::string b = s.column_text(2);
              const std::string d = s.column_text(3);
              auto nb = rewrite_wikilinks_in_markdown(b, old_norm, new_title,
                                                      updated_links);
              auto nd = rewrite_wikilinks_in_markdown(d, old_norm, new_title,
                                                      updated_links);
              if (nb || nd) {
                memo_doc_syncs.emplace_back(mid, mdoc, nb.value_or(b),
                                            nd.value_or(d));
              }
            }
          }
          Statement up(db_->get(),
                       "UPDATE memos SET basic_markdown=?, detail_markdown=?, "
                       "updated_at=? WHERE id=?;");
          for (const auto& [mid, mdoc, nb, nd] : memo_doc_syncs) {
            up.reset();
            up.bind_text(1, nb);
            up.bind_text(2, nd);
            up.bind_int64(3, ts);
            up.bind_text(4, mid);
            up.step_done();
            sync_memo_tags_in_tx(mid, nb, nd);
          }
        }
        if (title_changed && has_memo_source_ref_column_) {
          Statement ref_up(
              db_->get(),
              "UPDATE memos SET source_ref_json="
              "json_set(source_ref_json, '$.documentTitle', ?) "
              "WHERE source_ref_json IS NOT NULL AND json_valid(source_ref_json)=1 "
              "AND json_type(source_ref_json)='object' "
              "AND json_extract(source_ref_json, '$.documentId')=? "
              "AND json_type(source_ref_json, '$.documentTitle')='text';");
          ref_up.bind_text(1, ref_title);
          ref_up.bind_text(2, id);
          ref_up.step_done();
        }
        if (title_changed && has_todo_source_ref_column_) {
          Statement ref_up(
              db_->get(),
              "UPDATE todo_items SET source_ref_json="
              "json_set(source_ref_json, '$.documentTitle', ?) "
              "WHERE source_ref_json IS NOT NULL AND json_valid(source_ref_json)=1 "
              "AND json_type(source_ref_json)='object' "
              "AND json_extract(source_ref_json, '$.documentId')=? "
              "AND json_type(source_ref_json, '$.documentTitle')='text';");
          ref_up.bind_text(1, ref_title);
          ref_up.bind_text(2, id);
          ref_up.step_done();
        }
      }
      if (has_flashcards_table_) {
        if (should_rewrite_wikilinks) {
          std::vector<std::tuple<std::string, std::string, std::string>> fc_updates;
          {
            Statement s(db_->get(),
                        "SELECT id, front_markdown, back_markdown FROM flashcards "
                        "WHERE instr(front_markdown, '[[') > 0 "
                        "OR instr(back_markdown, '[[') > 0;");
            while (s.step_row()) {
              const std::string fid = s.column_text(0);
              const std::string f = s.column_text(1);
              const std::string b = s.column_text(2);
              auto nf = rewrite_wikilinks_in_markdown(f, old_norm, new_title,
                                                      updated_links);
              auto nb = rewrite_wikilinks_in_markdown(b, old_norm, new_title,
                                                      updated_links);
              if (nf || nb) {
                fc_updates.emplace_back(fid, nf.value_or(f), nb.value_or(b));
              }
            }
          }
          Statement up(db_->get(),
                       "UPDATE flashcards SET front_markdown=?, back_markdown=?, "
                       "updated_at=? WHERE id=?;");
          for (const auto& [fid, nf, nb] : fc_updates) {
            up.reset();
            up.bind_text(1, nf);
            up.bind_text(2, nb);
            up.bind_int64(3, ts);
            up.bind_text(4, fid);
            up.step_done();
          }
        }
        if (title_changed) {
          Statement ref_up(
              db_->get(),
              "UPDATE flashcards SET source_ref_json="
              "json_set(source_ref_json, '$.documentTitle', ?) "
              "WHERE source_ref_json IS NOT NULL AND json_valid(source_ref_json)=1 "
              "AND json_type(source_ref_json)='object' "
              "AND json_extract(source_ref_json, '$.documentId')=? "
              "AND json_type(source_ref_json, '$.documentTitle')='text';");
          ref_up.bind_text(1, ref_title);
          ref_up.bind_text(2, id);
          ref_up.step_done();
        }
      }
      tx.commit();
    }

    // Sync backing .meowo files for any updated memos so Markdown export &
    // canvas editing stay strictly consistent with catalog memos.
    for (const auto& [mid, mdoc_id, nb, nd] : memo_doc_syncs) {
      if (mdoc_id.empty()) continue;
      try {
        const fs::path mdoc_file = document_path(mdoc_id);
        if (!path_entry_exists(mdoc_file)) continue;
        Database mdoc = open_document_db(mdoc_file, /*read_only=*/false);
        const std::string mtitle =
            validate_title(derive_memo_title_for_sync(nb, nd));
        const std::string combined = combine_memo_markdown_for_sync(nb, nd);
        {
          Transaction dtx(mdoc);
          Statement upd_doc(mdoc.get(),
                            "UPDATE document SET title=?, updated_at=?;");
          upd_doc.bind_text(1, mtitle);
          upd_doc.bind_int64(2, ts);
          upd_doc.step_done();

          Statement read_body(
              mdoc.get(),
              "SELECT id, body_json FROM pages WHERE page_index=0 LIMIT 1;");
          if (read_body.step_row()) {
            const std::string page_id = read_body.column_text(0);
            json body = json::object();
            if (!read_body.is_null(1)) {
              const json parsed =
                  json::parse(read_body.column_text(1), nullptr, false);
              if (!parsed.is_discarded() && parsed.is_object()) body = parsed;
            }
            body["markdown"] = combined;
            if (!body.contains("fontSize")) body["fontSize"] = 16.0;
            if (!body.contains("lineHeight")) body["lineHeight"] = 1.55;
            if (!body.contains("color")) body["color"] = "#1F2328";
            if (!body.contains("align")) body["align"] = "left";
            if (!body.contains("opacity")) body["opacity"] = 1.0;
            Statement upd_page(mdoc.get(),
                               "UPDATE pages SET body_json=? WHERE id=?;");
            upd_page.bind_text(1, json_dump(body));
            upd_page.bind_text(2, page_id);
            upd_page.step_done();
          }
          dtx.commit();
        }
        sync_document_catalog(mdoc_id);
        updated_document_ids.push_back(mdoc_id);
      } catch (...) {
        // Best-effort backing memo doc sync; catalog memo is already updated.
      }
    }

    // 2. Refactor mentioning non-trashed .meowo documents (including self-links).
    if (should_rewrite_wikilinks) {
      std::vector<std::string> candidate_doc_ids;
      {
        const char* sql =
            has_todo_memo_tables_
                ? "SELECT id FROM documents WHERE deleted_at IS NULL "
                  "AND instr(search_text, '[[') > 0 "
                  "AND instr(lower(search_text), ?) > 0 "
                  "AND id NOT IN (SELECT document_id FROM memos);"
                : "SELECT id FROM documents WHERE deleted_at IS NULL "
                  "AND instr(search_text, '[[') > 0 "
                  "AND instr(lower(search_text), ?) > 0;";
        Statement s(db_->get(), sql);
        s.bind_text(1, old_norm);
        while (s.step_row()) {
          candidate_doc_ids.push_back(s.column_text(0));
        }
      }
      for (const auto& other_id : candidate_doc_ids) {
        try {
          const fs::path other_path = document_path(other_id);
          if (!path_entry_exists(other_path)) continue;
          Database doc_db = open_document_db(other_path, /*read_only=*/false);
          bool doc_changed = false;
          int64_t doc_links = 0;
          {
            Transaction doc_tx(doc_db);
            bool is_book = false;
            {
              Statement ks(doc_db.get(), "SELECT kind FROM document LIMIT 1;");
              if (ks.step_row()) is_book = (ks.column_text(0) == "book");
            }
            // Rewrite page body_json $.markdown (never mutate immutable book source pages).
            std::vector<std::pair<std::string, std::string>> body_updates;
            {
              const char* body_sql =
                  is_book
                      ? "SELECT id, body_json FROM pages "
                        "WHERE is_note_page != 0 AND body_json IS NOT NULL "
                        "AND instr(body_json, '[[') > 0;"
                      : "SELECT id, body_json FROM pages "
                        "WHERE body_json IS NOT NULL "
                        "AND instr(body_json, '[[') > 0;";
              Statement ps(doc_db.get(), body_sql);
              while (ps.step_row()) {
                const std::string pid = ps.column_text(0);
                const std::string raw = ps.column_text(1);
                json obj = json::parse(raw, nullptr, false);
                if (!obj.is_object() || !obj.contains("markdown") ||
                    !obj["markdown"].is_string()) {
                  continue;
                }
                auto next_md = rewrite_wikilinks_in_markdown(
                    obj["markdown"].get<std::string>(), old_norm, new_title,
                    doc_links);
                if (next_md) {
                  obj["markdown"] = *next_md;
                  body_updates.emplace_back(pid, json_dump(obj));
                }
              }
            }
            if (!body_updates.empty()) {
              Statement up(doc_db.get(), "UPDATE pages SET body_json=? WHERE id=?;");
              for (const auto& [pid, raw] : body_updates) {
                up.reset();
                up.bind_text(1, raw);
                up.bind_text(2, pid);
                up.step_done();
              }
              doc_changed = true;
            }

            // Rewrite text elements data_json $.markdown.
            std::vector<std::pair<std::string, std::string>> el_updates;
            {
              Statement es(doc_db.get(),
                           "SELECT id, data_json FROM elements "
                           "WHERE kind='text' AND instr(data_json, '[[') > 0;");
              while (es.step_row()) {
                const std::string eid = es.column_text(0);
                const std::string raw = es.column_text(1);
                json obj = json::parse(raw, nullptr, false);
                if (!obj.is_object() || !obj.contains("markdown") ||
                    !obj["markdown"].is_string()) {
                  continue;
                }
                auto next_md = rewrite_wikilinks_in_markdown(
                    obj["markdown"].get<std::string>(), old_norm, new_title,
                    doc_links);
                if (next_md) {
                  obj["markdown"] = *next_md;
                  el_updates.emplace_back(eid, json_dump(obj));
                }
              }
            }
            if (!el_updates.empty()) {
              Statement up(doc_db.get(),
                           "UPDATE elements SET data_json=? WHERE id=?;");
              for (const auto& [eid, raw] : el_updates) {
                up.reset();
                up.bind_text(1, raw);
                up.bind_text(2, eid);
                up.step_done();
              }
              doc_changed = true;
            }

            if (doc_changed) {
              Statement ts_up(doc_db.get(), "UPDATE document SET updated_at=?;");
              ts_up.bind_int64(1, ts);
              ts_up.step_done();
              doc_tx.commit();
              updated_links += doc_links;
              updated_document_ids.push_back(other_id);
            }
          }
          if (doc_changed) {
            sync_document_catalog(other_id);
          }
        } catch (...) {
          // Best-effort secondary document refactor; primary rename already succeeded.
        }
      }
    }
  }

  return json{
      {"id", id},
      {"title", result["title"]},
      {"updatedAt", result["updatedAt"]},
      {"updatedWikiLinks", updated_links},
      {"updatedDocumentIds", updated_document_ids},
  };
}

json Workspace::toggle_favorite(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  const fs::path path = document_path(id);
  if (!path_entry_exists(path)) throw CoreError("document_not_found", "Document not found");
  auto ensure_row = [&] {
    Statement exists(db_->get(), "SELECT 1 FROM documents WHERE id=?;");
    exists.bind_text(1, id);
    if (!exists.step_row()) sync_document_catalog(id);
  };
  ensure_row();
  Statement stmt(db_->get(), "UPDATE documents SET favorite=1-favorite WHERE id=?;");
  stmt.bind_text(1, id);
  stmt.step_done();
  Statement read(db_->get(), "SELECT favorite FROM documents WHERE id=?;");
  read.bind_text(1, id);
  if (!read.step_row()) throw CoreError("document_not_found", "Document not found");
  return json{{"id", id}, {"favorite", read.column_int(0) != 0}};
}

json Workspace::move_document(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  const std::string folder = optional_string_field(request, "folderId").value_or("");
  if (!path_entry_exists(document_path(id))) {
    throw CoreError("document_not_found", "Document not found");
  }
  if (!folder.empty() && !find_folder(folder)) {
    throw CoreError("folder_not_found", "Folder not found");
  }
  Statement stmt(db_->get(), "UPDATE documents SET folder_id=? WHERE id=?;");
  if (folder.empty()) {
    stmt.bind_null(1);
  } else {
    stmt.bind_text(1, folder);
  }
  stmt.bind_text(2, id);
  stmt.step_done();
  if (sqlite3_changes(db_->get()) == 0) {
    sync_document_catalog(id);
    stmt.reset();
    if (folder.empty()) stmt.bind_null(1); else stmt.bind_text(1, folder);
    stmt.bind_text(2, id);
    stmt.step_done();
  }
  return json{{"id", id}, {"folderId", folder.empty() ? json(nullptr) : json(folder)}};
}

json Workspace::delete_document(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  if (!path_entry_exists(document_path(id))) {
    throw CoreError("document_not_found", "Document not found");
  }
  if (!document_exists_in_catalog(id)) sync_document_catalog(id);
  if (!document_exists_in_catalog(id)) {
    throw CoreError("document_not_found", "Document not found");
  }
  Statement stmt(db_->get(), "UPDATE documents SET deleted_at=? WHERE id=?;");
  stmt.bind_int64(1, now_ms());
  stmt.bind_text(2, id);
  stmt.step_done();
  return json{{"id", id}, {"deleted", true}};
}

json Workspace::restore_document(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  if (!document_exists_in_catalog(id)) {
    if (path_entry_exists(document_path(id))) {
      sync_document_catalog(id);
    } else {
      throw CoreError("document_not_found", "Document not found");
    }
  }
  if (!path_entry_exists(document_path(id))) {
    throw CoreError("document_not_found", "Document not found");
  }
  Statement stmt(db_->get(), "UPDATE documents SET deleted_at=NULL WHERE id=?;");
  stmt.bind_text(1, id);
  stmt.step_done();
  if (sqlite3_changes(db_->get()) == 0) {
    throw CoreError("document_not_found", "Document not found");
  }
  return json{{"id", id}, {"restored", true}};
}

json Workspace::purge_document(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  if (book_sessions_) book_sessions_->evict(id);
  const fs::path path = document_path(id);
  bool any_entry = path_entry_exists(path);
  for (const char* suffix : {"-wal", "-shm", "-journal"}) {
    if (path_entry_exists(fs::path(path.string() + suffix))) any_entry = true;
  }
  const bool catalog_present = document_exists_in_catalog(id);
  if (!any_entry && !catalog_present) {
    throw CoreError("document_not_found", "Document not found");
  }
  if (any_entry) {
    std::string message;
    if (!remove_document_files_checked(id, message)) {
      throw CoreError("storage_failed", "Unable to delete document files: " + message);
    }
  }
  Transaction tx(*db_);
  if (has_todo_memo_tables_) {
    Statement del_memo(db_->get(), "DELETE FROM memos WHERE document_id=?;");
    del_memo.bind_text(1, id);
    del_memo.step_done();
  }
  Statement stmt(db_->get(), "DELETE FROM documents WHERE id=?;");
  stmt.bind_text(1, id);
  stmt.step_done();
  Statement del_cover(db_->get(), "DELETE FROM settings WHERE key=?;");
  del_cover.bind_text(1, "cover." + id);
  del_cover.step_done();
  tx.commit();
  return json{{"id", id}, {"purged", true}};
}

json Workspace::bulk_document_action(const json& request) {
  require_writable();
  if (!request.contains("ids") || !request["ids"].is_array()) {
    throw CoreError("bad_request", "ids must be an array");
  }
  const std::string action = require_string_field(request, "action");
  const std::string folder = optional_string_field(request, "folderId").value_or("");
  if (action != "favorite" && action != "unfavorite" && action != "trash" &&
      action != "restore" && action != "move") {
    throw CoreError("bad_request", "Unknown bulk action: " + action);
  }
  if (action == "move" && !folder.empty() && !find_folder(folder)) {
    throw CoreError("folder_not_found", "Folder not found");
  }
  int updated = 0;
  Transaction tx(*db_);
  for (const auto& item : request["ids"]) {
    if (!item.is_string()) {
      throw CoreError("bad_request", "ids must contain strings");
    }
    const std::string id = item.get<std::string>();
    if (!safe_id(id)) throw CoreError("bad_request", "Invalid document id");
    const fs::path path = document_path(id);
    if (!path_entry_exists(path)) continue;
    if (!document_exists_in_catalog(id)) {
      const auto loaded = load_document_for_catalog(id, true);
      if (loaded) {
        write_catalog_from_header(id, *loaded, loaded->value("searchText", ""), true);
      }
    }
    const char* sql = nullptr;
    if (action == "favorite") sql = "UPDATE documents SET favorite=1 WHERE id=?;";
    else if (action == "unfavorite") sql = "UPDATE documents SET favorite=0 WHERE id=?;";
    else if (action == "trash") sql = "UPDATE documents SET deleted_at=? WHERE id=?;";
    else if (action == "restore") sql = "UPDATE documents SET deleted_at=NULL WHERE id=?;";
    else sql = "UPDATE documents SET folder_id=? WHERE id=?;";
    Statement stmt(db_->get(), sql);
    if (action == "trash") {
      stmt.bind_int64(1, now_ms());
      stmt.bind_text(2, id);
    } else if (action == "move") {
      if (folder.empty()) stmt.bind_null(1); else stmt.bind_text(1, folder);
      stmt.bind_text(2, id);
    } else {
      stmt.bind_text(1, id);
    }
    stmt.step_done();
    if (sqlite3_changes(db_->get()) > 0) ++updated;
  }
  tx.commit();
  return json{{"updated", updated}};
}

json Workspace::bulk_purge_documents(const json& request) {
  require_writable();
  if (book_sessions_) book_sessions_->clear();
  if (!request.contains("ids") || !request["ids"].is_array()) {
    throw CoreError("bad_request", "ids must be an array");
  }
  std::vector<std::string> ids;
  std::unordered_set<std::string> seen;
  for (const auto& item : request["ids"]) {
    if (!item.is_string()) {
      throw CoreError("bad_request", "ids must contain strings");
    }
    const std::string id = item.get<std::string>();
    if (!safe_id(id)) throw CoreError("bad_request", "Invalid document id");
    if (!seen.insert(id).second) continue;
    const fs::path path = document_path(id);
    bool any_entry = path_entry_exists(path);
    for (const char* suffix : {"-wal", "-shm", "-journal"}) {
      if (path_entry_exists(fs::path(path.string() + suffix))) any_entry = true;
    }
    if (!any_entry && !document_exists_in_catalog(id)) continue;
    ids.push_back(id);
  }
  std::vector<std::string> removed_ids;
  removed_ids.reserve(ids.size());
  std::string failure_message;
  for (const auto& id : ids) {
    std::string message;
    if (!remove_document_files_checked(id, message)) {
      failure_message = message;
      break;
    }
    removed_ids.push_back(id);
  }
  if (!removed_ids.empty()) {
    Transaction tx(*db_);
    if (has_todo_memo_tables_) {
      Statement del_memo(db_->get(), "DELETE FROM memos WHERE document_id=?;");
      for (const auto& id : removed_ids) {
        del_memo.reset();
        del_memo.bind_text(1, id);
        del_memo.step_done();
      }
    }
    Statement del_cover(db_->get(), "DELETE FROM settings WHERE key=?;");
    Statement stmt(db_->get(), "DELETE FROM documents WHERE id=?;");
    for (const auto& id : removed_ids) {
      del_cover.reset();
      del_cover.bind_text(1, "cover." + id);
      del_cover.step_done();
      stmt.reset();
      stmt.bind_text(1, id);
      stmt.step_done();
    }
    tx.commit();
  }
  if (!failure_message.empty()) {
    throw CoreError("storage_failed",
                    "Unable to delete document files: " + failure_message);
  }
  return json{{"ids", removed_ids}};
}

json Workspace::empty_trash() {
  require_writable();
  if (book_sessions_) book_sessions_->clear();
  std::vector<std::string> ids;
  {
    Statement stmt(db_->get(), "SELECT id FROM documents WHERE deleted_at IS NOT NULL;");
    while (stmt.step_row()) ids.push_back(stmt.column_text(0));
  }
  std::vector<std::string> removed_ids;
  removed_ids.reserve(ids.size());
  std::string failure_message;
  for (const auto& id : ids) {
    if (!safe_id(id)) continue;
    std::string message;
    if (!remove_document_files_checked(id, message)) {
      failure_message = message;
      break;
    }
    removed_ids.push_back(id);
  }
  if (!removed_ids.empty()) {
    Transaction tx(*db_);
    if (has_todo_memo_tables_) {
      Statement del_memo(db_->get(), "DELETE FROM memos WHERE document_id=?;");
      for (const auto& id : removed_ids) {
        del_memo.reset();
        del_memo.bind_text(1, id);
        del_memo.step_done();
      }
    }
    Statement del_cover(db_->get(), "DELETE FROM settings WHERE key=?;");
    Statement del(db_->get(), "DELETE FROM documents WHERE id=?;");
    for (const auto& id : removed_ids) {
      del_cover.reset();
      del_cover.bind_text(1, "cover." + id);
      del_cover.step_done();
      del.reset();
      del.bind_text(1, id);
      del.step_done();
    }
    tx.commit();
  }
  if (!failure_message.empty()) {
    throw CoreError("storage_failed",
                    "Unable to delete document files: " + failure_message);
  }
  return json{{"ids", removed_ids}, {"count", removed_ids.size()}};
}

json Workspace::list_folders() {
  Statement stmt(db_->get(),
                 "SELECT id, name, parent_id, created_at FROM folders "
                 "ORDER BY name COLLATE NOCASE, id;");
  json items = json::array();
  while (stmt.step_row()) {
    items.push_back(json{{"id", stmt.column_text(0)},
                         {"name", stmt.column_text(1)},
                         {"parentId", stmt.is_null(2) ? json(nullptr) : json(stmt.column_text(2))},
                         {"createdAt", stmt.column_int64(3)}});
  }
  return json{{"items", items}};
}

json Workspace::create_folder(const json& request) {
  require_writable();
  std::string name = trim(require_string_field(request, "name", true));
  if (name.empty()) throw CoreError("bad_request", "Folder name is required");
  if (name.size() > 200) throw CoreError("bad_request", "Folder name is too long");
  const std::string parent = optional_string_field(request, "parentId").value_or("");
  if (!parent.empty()) {
    if (!find_folder(parent)) throw CoreError("folder_not_found", "Parent folder not found");
    if (folder_depth(parent) >= 3) {
      throw CoreError("folder_depth_limit", "Folders can be nested up to three levels");
    }
  }
  const std::string id = new_id();
  const int64_t created = now_ms();
  Statement stmt(db_->get(), "INSERT INTO folders(id, name, parent_id, created_at) VALUES(?, ?, ?, ?);");
  stmt.bind_text(1, id);
  stmt.bind_text(2, name);
  if (parent.empty()) stmt.bind_null(3); else stmt.bind_text(3, parent);
  stmt.bind_int64(4, created);
  stmt.step_done();
  return json{{"id", id}, {"name", name},
              {"parentId", parent.empty() ? json(nullptr) : json(parent)},
              {"createdAt", created}};
}

json Workspace::rename_folder(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  std::string name = trim(require_string_field(request, "name", true));
  if (name.empty()) throw CoreError("bad_request", "Folder name is required");
  if (name.size() > 200) throw CoreError("bad_request", "Folder name is too long");
  Statement stmt(db_->get(), "UPDATE folders SET name=? WHERE id=?;");
  stmt.bind_text(1, name);
  stmt.bind_text(2, id);
  stmt.step_done();
  if (sqlite3_changes(db_->get()) == 0) throw CoreError("folder_not_found", "Folder not found");
  return json{{"id", id}, {"name", name}};
}

json Workspace::delete_folder(const json& request) {
  require_writable();
  const std::string id = require_string_field(request, "id");
  if (!find_folder(id)) throw CoreError("folder_not_found", "Folder not found");
  Transaction tx(*db_);
  std::string parent;
  {
    Statement read(db_->get(), "SELECT parent_id FROM folders WHERE id=?;");
    read.bind_text(1, id);
    if (read.step_row() && !read.is_null(0)) parent = read.column_text(0);
  }
  Statement children(db_->get(), "UPDATE folders SET parent_id=? WHERE parent_id=?;");
  if (parent.empty()) children.bind_null(1); else children.bind_text(1, parent);
  children.bind_text(2, id);
  children.step_done();
  Statement docs(db_->get(), "UPDATE documents SET folder_id=NULL WHERE folder_id=?;");
  docs.bind_text(1, id);
  docs.step_done();
  Statement del(db_->get(), "DELETE FROM folders WHERE id=?;");
  del.bind_text(1, id);
  del.step_done();
  tx.commit();
  return json{{"id", id}, {"deleted", true}};
}

json Workspace::get_setting(const json& request) {
  const std::string key = require_string_field(request, "key", true);
  if (!valid_setting_key(key)) throw CoreError("bad_request", "Invalid setting key");
  Statement stmt(db_->get(), "SELECT value FROM settings WHERE key=?;");
  stmt.bind_text(1, key);
  if (!stmt.step_row()) return json{{"key", key}, {"value", nullptr}};
  return json{{"key", key}, {"value", stmt.column_text(0)}};
}

json Workspace::list_settings(const json& request) {
  const std::string prefix = optional_string_field(request, "prefix").value_or("");
  if (!prefix.empty()) {
    if (prefix.size() > 64) throw CoreError("bad_request", "Setting prefix is too long");
    if (!valid_setting_key(prefix)) {
      throw CoreError("bad_request", "Invalid setting prefix");
    }
  }
  const int64_t offset = optional_int64_field(request, "offset").value_or(0);
  if (offset < 0 || offset > std::numeric_limits<int>::max()) {
    throw CoreError("bad_request", "Setting offset is out of range");
  }
  const std::string sql =
      prefix.empty()
          ? "SELECT key, value FROM settings ORDER BY key ASC LIMIT 501 OFFSET ?;"
          : "SELECT key, value FROM settings WHERE substr(key, 1, ?) = ? "
            "ORDER BY key ASC LIMIT 501 OFFSET ?;";
  Statement stmt(db_->get(), sql.c_str());
  if (!prefix.empty()) {
    stmt.bind_int64(1, static_cast<int64_t>(prefix.size()));
    stmt.bind_text(2, prefix);
    stmt.bind_int64(3, offset);
  } else {
    stmt.bind_int64(1, offset);
  }
  json items = json::array();
  bool truncated = false;
  while (stmt.step_row()) {
    if (items.size() >= 500) {
      truncated = true;
      break;
    }
    items.push_back(json{{"key", stmt.column_text(0)},
                         {"value", stmt.column_text(1)}});
  }
  return json{{"items", items}, {"truncated", truncated}};
}

json Workspace::set_setting(const json& request) {
  require_writable();
  const std::string key = require_string_field(request, "key", true);
  if (!valid_setting_key(key)) throw CoreError("bad_request", "Invalid setting key");
  if (request.contains("value") && request["value"].is_null()) {
    Statement del(db_->get(), "DELETE FROM settings WHERE key=?;");
    del.bind_text(1, key);
    del.step_done();
    return json{{"key", key}, {"value", nullptr}};
  }
  if (!request.contains("value") || !request["value"].is_string()) {
    throw CoreError("bad_request", "Setting value must be a string or null");
  }
  const std::string value = request["value"];
  if (value.size() > 4096) throw CoreError("bad_request", "Setting value is too long");
  Statement stmt(db_->get(),
                 "INSERT INTO settings(key, value) VALUES(?, ?) "
                 "ON CONFLICT(key) DO UPDATE SET value=excluded.value;");
  stmt.bind_text(1, key);
  stmt.bind_text(2, value);
  stmt.step_done();
  return json{{"key", key}, {"value", value}};
}

json Workspace::statistics() {
  const char* active_sql = has_todo_memo_tables_
                               ? "SELECT COUNT(*) FROM documents WHERE deleted_at IS NULL "
                                 "AND id NOT IN (SELECT document_id FROM memos);"
                               : "SELECT COUNT(*) FROM documents WHERE deleted_at IS NULL;";
  const char* trash_sql = has_todo_memo_tables_
                              ? "SELECT COUNT(*) FROM documents WHERE deleted_at IS NOT NULL "
                                "AND id NOT IN (SELECT document_id FROM memos);"
                              : "SELECT COUNT(*) FROM documents WHERE deleted_at IS NOT NULL;";
  Statement docs(db_->get(), active_sql);
  docs.step_row();
  Statement trash(db_->get(), trash_sql);
  trash.step_row();
  return json{{"documents", docs.column_int64(0)}, {"trash", trash.column_int64(0)}};
}

json Workspace::add_asset_file(const json& request) {
  require_writable();
  const std::string document_id = require_string_field(request, "documentId");
  const fs::path path = document_path(document_id);
  if (!path_entry_exists(path)) throw CoreError("document_not_found", "Document not found");
  const std::string source = require_path_field(request, "sourcePath");
  const fs::path source_path(source);
  if (!path_entry_exists(source_path)) throw CoreError("file_not_found", "Source file not found");
  const std::string kind = optional_string_field(request, "kind").value_or("");
  if (!kind.empty() && kind != "image" && kind != "attachment") {
    throw CoreError("bad_request", "Invalid asset kind");
  }
  const std::string name = optional_string_field(request, "name").value_or("");
  const std::string mime = optional_string_field(request, "mime").value_or("");
  Database doc = open_document_db(path, false);
  const json meta = meowo::add_asset_file(doc, source_path, name, mime, kind);
  sync_document_catalog(document_id);
  return meta;
}

json Workspace::extract_asset(const json& request) {
  const std::string document_id = require_string_field(request, "documentId");
  const std::string asset_id = require_string_field(request, "assetId");
  const std::string target = require_path_field(request, "targetPath");
  const fs::path path = document_path(document_id);
  Database doc = open_document_db(path, true);
  const json meta = get_asset_metadata(doc, asset_id);
  extract_asset_to_file(doc, asset_id, target);
  return json{{"path", target}, {"size", meta["size"]}, {"mime", meta["mime"]}};
}

json Workspace::asset_info(const json& request) {
  const std::string document_id = require_string_field(request, "documentId");
  const std::string asset_id = require_string_field(request, "assetId");
  Database doc = open_document_db(document_path(document_id), true);
  return get_asset_metadata(doc, asset_id);
}

json Workspace::list_assets(const json& request) {
  const std::string document_id = require_string_field(request, "documentId");
  Database doc = open_document_db(document_path(document_id), true);
  json out = list_document_assets(doc);
  const auto memo_refs = memo_referenced_asset_ids(document_id);
  if (!memo_refs.empty() && out.contains("assets") && out["assets"].is_array()) {
    for (auto& asset : out["assets"]) {
      const std::string aid = json_string(asset, "id");
      if (memo_refs.find(aid) != memo_refs.end()) {
        asset["referenced"] = true;
        if (!asset.contains("references") || !asset["references"].is_array()) {
          asset["references"] = json::array();
        }
        asset["references"].push_back(json{{"type", "memo"}});
        asset["referenceCount"] =
            static_cast<int64_t>(asset["references"].size());
      }
    }
  }
  return out;
}

json Workspace::delete_asset(const json& request) {
  require_writable();
  const std::string document_id = require_string_field(request, "documentId");
  const std::string asset_id = require_string_field(request, "assetId");
  const auto memo_refs = memo_referenced_asset_ids(document_id);
  if (memo_refs.find(asset_id) != memo_refs.end()) {
    throw CoreError("asset_in_use",
                    "Asset is still referenced by a memo");
  }
  const fs::path path = document_path(document_id);
  {
    Database doc = open_document_db(path, false);
    meowo::delete_asset(doc, asset_id);
  }
  sync_document_catalog(document_id);
  return json{{"id", asset_id}, {"deleted", true}};
}

json Workspace::export_document(const json& request) {
  const std::string id = require_string_field(request, "id");
  const std::string target = require_path_field(request, "targetPath");
  const fs::path source = document_path(id);
  if (!path_entry_exists(source)) throw CoreError("document_not_found", "Document not found");
  const bool overwrite = optional_bool_field(request, "overwrite", false);
  const fs::path target_path(target);
  validate_export_target(target_path, overwrite);
  copy_document_snapshot(source, target_path, overwrite);
  return json{{"path", target_path.string()}, {"size", file_size_or_zero(target_path)}};
}

json Workspace::import_document(const json& request) {
  require_writable();
  const std::string source = require_path_field(request, "sourcePath");
  const auto requested_title = optional_string_field(request, "title");
  const auto requested_folder = optional_string_field(request, "folderId");
  const fs::path source_path(source);
  if (!path_entry_exists(source_path)) {
    throw CoreError("file_not_found", "Document package not found");
  }
  std::error_code ec;
  const auto st = fs::symlink_status(source_path, ec);
  if (ec || fs::is_symlink(st) || !fs::is_regular_file(st)) {
    throw CoreError("invalid_document_format",
                    "Document package must be a regular file");
  }
  int64_t file_size = 0;
  std::string size_err;
  if (!regular_file_size(source_path, file_size, size_err)) {
    throw CoreError("file_unreadable",
                    "Unable to inspect document package: " + size_err);
  }
  if (file_size <= 0 ||
      static_cast<uint64_t>(file_size) > static_cast<uint64_t>(kMaxAssetBytes)) {
    throw CoreError("asset_too_large",
                    "Document package exceeds the 512 MiB import limit");
  }
  if (requested_folder && !requested_folder->empty() &&
      !find_folder(*requested_folder)) {
    throw CoreError("folder_not_found", "Target folder not found");
  }

  // Strictly validate source .meowo read-only before copying into the workspace.
  json source_meta;
  size_t page_count = 0;
  {
    Database probe_db = open_document_db(source_path, true);
    source_meta = load_document_meta(probe_db);
    const json pages = load_pages(probe_db);
    page_count = pages.size();
    if (page_count == 0) {
      throw CoreError("invalid_document_format", "Document package has no pages");
    }
  }

  const std::string new_doc_id = new_id();
  const fs::path temp_doc = documents_dir() / (".import-" + new_doc_id + ".meowo");
  TempPath cleanup(temp_doc);
  TempPath cleanup_wal(fs::path(temp_doc.string() + "-wal"));
  TempPath cleanup_shm(fs::path(temp_doc.string() + "-shm"));
  TempPath cleanup_journal(fs::path(temp_doc.string() + "-journal"));

  // Copy via SQLite online backup API so WAL/standalone files copy cleanly.
  {
    Database src_db = open_document_db(source_path, true);
    src_db.backup_to(temp_doc);
  }

  std::string title = requested_title.value_or("");
  if (trim(title).empty()) title = json_string(source_meta, "title");
  if (trim(title).empty()) title = sanitize_utf8(source_path.stem().string());
  title = validate_title(title);

  // Open writable: automatically runs lossless v2 -> v3 migration if needed,
  // assigns a fresh unique document id, and resets to clean DELETE mode.
  {
    Database imported_db = open_document_db(temp_doc, false);
    const int64_t ts = now_ms();
    Transaction tx(imported_db);
    Statement update(
        imported_db.get(),
        "UPDATE document SET id=?, title=?, created_at=?, updated_at=?;");
    update.bind_text(1, new_doc_id);
    update.bind_text(2, title);
    update.bind_int64(3, ts);
    update.bind_int64(4, ts);
    update.step_done();
    tx.commit();
    finalize_document_file(imported_db);
  }
  remove_path_quietly(fs::path(temp_doc.string() + "-wal"));
  remove_path_quietly(fs::path(temp_doc.string() + "-shm"));
  remove_path_quietly(fs::path(temp_doc.string() + "-journal"));

  const fs::path final_path = document_path(new_doc_id);
  std::string publish_msg;
  const PublishStatus status =
      publish_temp_file(temp_doc, final_path, false, publish_msg);
  if (status != PublishStatus::kOk) {
    throw CoreError("storage_failed",
                    "Unable to finalize imported document: " + publish_msg);
  }
  cleanup.release();
  cleanup_wal.release();
  cleanup_shm.release();
  cleanup_journal.release();

  sync_document_catalog(new_doc_id);
  if (requested_folder && !requested_folder->empty()) {
    Statement move_stmt(db_->get(),
                        "UPDATE documents SET folder_id=? WHERE id=?;");
    move_stmt.bind_text(1, *requested_folder);
    move_stmt.bind_text(2, new_doc_id);
    move_stmt.step_done();
  }
  return json{{"id", new_doc_id},
              {"title", title},
              {"kind", json_string(source_meta, "kind")},
              {"pages", static_cast<int64_t>(page_count)}};
}

json Workspace::export_markdown(const json& request) {
  // Strict request shape: only the documented fields are accepted, with strict
  // JSON types for each (invalid/missing/unknown fields -> bad_request).
  for (const auto& item : request.items()) {
    const std::string& key = item.key();
    if (key != "op" && key != "documentId" && key != "targetPath" &&
        key != "overwrite") {
      throw CoreError("bad_request", "Unknown field: " + key);
    }
  }
  const std::string id = require_string_field(request, "documentId");
  const std::string target = require_path_field(request, "targetPath");
  const bool overwrite = optional_bool_field(request, "overwrite", false);
  const fs::path source = document_path(id);
  if (!path_entry_exists(source)) throw CoreError("document_not_found", "Document not found");
  const fs::path target_path(target);
  validate_export_target(target_path, overwrite);
  const fs::path temp = target_path.string() + ".tmp-" + new_id();
  // The writer exclusively creates the temp file and removes it on its own
  // failures; only after it succeeds do we arm cleanup for publish failures.
  const int64_t size = write_markdown_notes_export(source, temp);
  TempPath cleanup(temp);
  std::string publish_message;
  const PublishStatus published =
      publish_temp_file(temp, target_path, overwrite, publish_message);
  if (published == PublishStatus::kExists) {
    throw CoreError("target_exists", "Target file already exists");
  }
  if (published == PublishStatus::kFailed) {
    throw CoreError("storage_export_failed",
                    "Unable to finalize Markdown export: " + publish_message);
  }
  cleanup.release();
  return json{{"path", target}, {"size", size}};
}

json Workspace::get_workspace_health() {
  std::vector<std::string> integrity;
  bool ok = true;
  {
    Statement qc(db_->get(), "PRAGMA quick_check(10);");
    while (qc.step_row()) {
      const std::string msg = qc.column_text(0);
      integrity.push_back(msg);
      if (msg != "ok") ok = false;
    }
  }
  if (integrity.empty()) ok = false;

  auto safe_file_size = [](const fs::path& p) -> int64_t {
    std::error_code ec;
    const auto sz = fs::file_size(p, ec);
    return ec ? 0 : static_cast<int64_t>(sz);
  };

  // Deferred read transaction ensures all catalog counts & known IDs observe a
  // single consistent SQLite snapshot even under concurrent writer activity.
  struct ReadTxGuard {
    Database* db;
    bool active = false;
    explicit ReadTxGuard(Database* d) : db(d) {
      db->exec("BEGIN;");
      active = true;
    }
    void finish() {
      if (active) {
        active = false;
        db->exec("COMMIT;");
      }
    }
    ~ReadTxGuard() {
      if (active) {
        sqlite3_exec(db->get(), "ROLLBACK;", nullptr, nullptr, nullptr);
      }
    }
  } read_tx(db_.get());

  const int64_t catalog_db_bytes = safe_file_size(workspace_path_);
  const int64_t catalog_wal_bytes =
      safe_file_size(fs::path(workspace_path_.string() + "-wal")) +
      safe_file_size(fs::path(workspace_path_.string() + "-shm"));

  int64_t books_count = 0;
  int64_t notes_count = 0;
  int64_t trash_count = 0;
  int64_t books_bytes = 0;
  int64_t notes_bytes = 0;
  std::unordered_set<std::string> known_doc_ids;
  {
    const char* sql =
        has_todo_memo_tables_
            ? "SELECT id, kind, deleted_at FROM documents "
              "WHERE id NOT IN (SELECT document_id FROM memos);"
            : "SELECT id, kind, deleted_at FROM documents;";
    Statement stmt(db_->get(), sql);
    while (stmt.step_row()) {
      const std::string id = stmt.column_text(0);
      const std::string kind = stmt.column_text(1);
      const bool trashed = !stmt.is_null(2);
      if (!safe_id(id)) {
        ok = false;
        integrity.push_back("invalid document id in catalog");
        continue;
      }
      known_doc_ids.insert(id);
      const fs::path p = document_path(id);
      const int64_t sz =
          safe_file_size(p) + safe_file_size(fs::path(p.string() + "-wal"));
      if (trashed) {
        trash_count++;
      } else if (kind == "book") {
        books_count++;
      } else {
        notes_count++;
      }
      if (kind == "book") {
        books_bytes += sz;
      } else {
        notes_bytes += sz;
      }
    }
  }
  if (has_todo_memo_tables_) {
    Statement memo_docs(db_->get(), "SELECT document_id FROM memos;");
    while (memo_docs.step_row()) {
      const std::string id = memo_docs.column_text(0);
      if (!safe_id(id)) {
        ok = false;
        integrity.push_back("invalid memo document id in catalog");
        continue;
      }
      known_doc_ids.insert(id);
      const fs::path p = document_path(id);
      notes_bytes +=
          safe_file_size(p) + safe_file_size(fs::path(p.string() + "-wal"));
    }
  }

  int64_t flashcards_count = 0;
  if (has_flashcards_table_) {
    Statement s(db_->get(), "SELECT COUNT(*) FROM flashcards;");
    if (s.step_row()) flashcards_count = s.column_int64(0);
  }
  int64_t memos_count = 0;
  int64_t todos_count = 0;
  if (has_todo_memo_tables_) {
    Statement s1(db_->get(), "SELECT COUNT(*) FROM memos;");
    if (s1.step_row()) memos_count = s1.column_int64(0);
    Statement s2(db_->get(), "SELECT COUNT(*) FROM todo_items;");
    if (s2.step_row()) todos_count = s2.column_int64(0);
  }
  read_tx.finish();

  int64_t orphan_files = 0;
  {
    std::error_code ec;
    const fs::path docs_dir = documents_dir();
    if (fs::exists(docs_dir, ec) && !ec) {
      std::error_code iter_ec;
      for (auto it = fs::directory_iterator(docs_dir, iter_ec);
           !iter_ec && it != fs::directory_iterator();
           it.increment(iter_ec)) {
        std::error_code entry_ec;
        const auto st = it->symlink_status(entry_ec);
        if (entry_ec || !fs::is_regular_file(st)) continue;
        const fs::path p = it->path();
        if (p.extension() != ".meowo") continue;
        const std::string stem = p.stem().string();
        if (known_doc_ids.find(stem) == known_doc_ids.end()) {
          orphan_files++;
        }
      }
    }
  }

  return json{
      {"ok", ok},
      {"integrityMessages", integrity},
      {"schemaVersion", has_todo_memo_tables_ ? kWorkspaceSchemaVersion : 2},
      {"orphanDocumentFiles", orphan_files},
      {"counts",
       {{"documents", books_count + notes_count},
        {"books", books_count},
        {"notes", notes_count},
        {"trash", trash_count},
        {"flashcards", flashcards_count},
        {"memos", memos_count},
        {"todos", todos_count}}},
      {"bytes",
       {{"catalogDb", catalog_db_bytes},
        {"catalogWal", catalog_wal_bytes},
        {"booksTotal", books_bytes},
        {"notesTotal", notes_bytes},
        {"documentsTotal", books_bytes + notes_bytes}}},
  };
}

json Workspace::optimize_workspace() {
  require_writable();
  auto safe_file_size = [](const fs::path& p) -> int64_t {
    std::error_code ec;
    const auto sz = fs::file_size(p, ec);
    return ec ? 0 : static_cast<int64_t>(sz);
  };
  const fs::path wal_path(workspace_path_.string() + "-wal");
  const int64_t before_wal = safe_file_size(wal_path);
  int checkpoint_busy = 0;
  {
    Statement cp(db_->get(), "PRAGMA wal_checkpoint(TRUNCATE);");
    if (cp.step_row()) {
      checkpoint_busy = cp.column_int(0);
    }
  }
  db_->exec("PRAGMA optimize;");
  const int64_t after_wal = safe_file_size(wal_path);
  const int64_t reclaimed = before_wal > after_wal ? (before_wal - after_wal) : 0;
  return json{
      {"ok", checkpoint_busy == 0},
      {"busy", checkpoint_busy != 0},
      {"beforeWalBytes", before_wal},
      {"afterWalBytes", after_wal},
      {"reclaimedBytes", reclaimed},
  };
}

namespace {

bool is_path_within_root(const fs::path& candidate, const fs::path& root) {
  std::error_code ec1;
  std::error_code ec2;
  const fs::path canon_root = fs::weakly_canonical(root, ec1);
  const fs::path canon_cand = fs::weakly_canonical(candidate, ec2);
  if (ec1 || ec2) return false;
  auto r_it = canon_root.begin();
  auto c_it = canon_cand.begin();
  for (; r_it != canon_root.end(); ++r_it, ++c_it) {
    if (c_it == canon_cand.end() || *r_it != *c_it) return false;
  }
  return true;
}

}  // namespace

json Workspace::export_workspace_backup(const json& request) {
  for (const auto& [key, _] : request.items()) {
    if (key != "op" && key != "targetPath" && key != "overwrite") {
      throw CoreError("bad_request", "Unexpected request field: " + key);
    }
  }
  const std::string target = require_path_field(request, "targetPath");
  const bool overwrite = optional_bool_field(request, "overwrite", false);
  const fs::path target_path(target);
  if (is_path_within_root(target_path, root_)) {
    throw CoreError("bad_request",
                    "Backup destination cannot be inside the active workspace");
  }
  validate_export_target(target_path, overwrite);

  const fs::path temp =
      fs::path(target_path.string() + ".tmp-" + new_id());
  const int schema_ver =
      has_todo_memo_tables_ ? kWorkspaceSchemaVersion : 2;
  const auto stats = write_vault_backup_file(
      db_->get(), documents_dir(), schema_ver, temp, has_todo_memo_tables_,
      read_only_);
  TempPath cleanup(temp);

  std::string pub_msg;
  const auto status = publish_temp_file(temp, target_path, overwrite, pub_msg);
  if (status == PublishStatus::kExists) {
    throw CoreError("target_exists", pub_msg);
  }
  if (status != PublishStatus::kOk) {
    throw CoreError("storage_export_failed", pub_msg);
  }
  cleanup.release();

  return json{
      {"path", target},
      {"size", stats.size},
      {"documentCount", stats.document_count},
      {"entryCount", stats.entry_count},
  };
}

json Workspace::inspect_workspace_backup(const json& request) {
  for (const auto& [key, _] : request.items()) {
    if (key != "op" && key != "sourcePath") {
      throw CoreError("bad_request", "Unexpected request field: " + key);
    }
  }
  const std::string source = require_path_field(request, "sourcePath");
  const auto info = inspect_vault_backup_file(fs::path(source));
  json entries = json::array();
  for (const auto& e : info.entries) {
    entries.push_back(json{
        {"kind", e.kind == 1 ? "catalog" : "document"},
        {"name", e.name},
        {"size", e.size},
    });
  }
  return json{
      {"valid", info.valid},
      {"version", info.version},
      {"schemaVersion", info.schema_version},
      {"createdAtMs", info.created_at_ms},
      {"documentCount", info.document_count},
      {"totalBytes", info.total_bytes},
      {"entries", entries},
      {"error", info.valid ? json(nullptr) : json(info.error_message)},
  };
}

json Workspace::restore_workspace_backup(const json& request) {
  require_writable();
  for (const auto& [key, _] : request.items()) {
    if (key != "op" && key != "sourcePath") {
      throw CoreError("bad_request", "Unexpected request field: " + key);
    }
  }
  const std::string source = require_path_field(request, "sourcePath");
  const fs::path source_path(source);
  if (is_path_within_root(source_path, root_)) {
    throw CoreError("bad_request",
                    "Backup source file cannot live inside the active workspace");
  }
  const fs::path staging_dir = root_ / (".restore-staging-" + new_id());
  TempPath staging_cleanup(staging_dir);

  const auto info = extract_and_verify_vault_backup(source_path, staging_dir);
  if (!info.valid) {
    throw CoreError("invalid_document_format",
                    info.error_message.empty()
                        ? "Backup archive failed integrity verification"
                        : info.error_message);
  }
  // Probe the staged catalog BEFORE closing db_ or touching any live files.
  const ProbeResult pre_probe =
      probe_workspace_db(staging_dir / "workspace.sqlite");
  if (pre_probe.status != ProbeStatus::kValid) {
    throw CoreError("invalid_document_format",
                    "Restored workspace catalog is invalid: " +
                        pre_probe.message);
  }

  // Checkpoint and cleanly release all active SQLite/MuPDF handles before swap.
  if (book_sessions_) book_sessions_->clear();
  if (db_) {
    Statement cp(db_->get(), "PRAGMA wal_checkpoint(TRUNCATE);");
    while (cp.step_row()) {
    }
    db_.reset();
  }

  // Preserve current workspace non-destructively in archive/pre-restore-<ts>/.
  const fs::path archive_root = root_ / "archive";
  ensure_directory(archive_root);
  const fs::path archive_dir =
      archive_root / ("pre-restore-" + std::to_string(now_ms()) + "-" + new_id());
  ensure_directory(archive_dir);

  const fs::path wal_path(workspace_path_.string() + "-wal");
  const fs::path shm_path(workspace_path_.string() + "-shm");
  bool moved_db = false;
  bool moved_wal = false;
  bool moved_shm = false;
  bool moved_docs = false;
  bool placed_new_db = false;
  bool placed_new_docs = false;

  auto move_tracked = [](const fs::path& src, const fs::path& dst, bool& flag) {
    if (!path_entry_exists(src)) return;
    std::error_code ec;
    fs::rename(src, dst, ec);
    if (ec) {
      throw CoreError("storage_failed",
                      "Failed moving workspace file during restore: " +
                          ec.message());
    }
    flag = true;
  };

  auto rollback_from_archive = [&]() {
    std::error_code ec;
    db_.reset();
    if (placed_new_db) {
      remove_path_quietly(workspace_path_);
      remove_path_quietly(wal_path);
      remove_path_quietly(shm_path);
    }
    if (placed_new_docs) {
      remove_tree_quietly(documents_dir());
    }
    if (moved_db && path_entry_exists(archive_dir / "workspace.sqlite")) {
      fs::rename(archive_dir / "workspace.sqlite", workspace_path_, ec);
    }
    if (moved_wal && path_entry_exists(archive_dir / "workspace.sqlite-wal")) {
      fs::rename(archive_dir / "workspace.sqlite-wal", wal_path, ec);
    }
    if (moved_shm && path_entry_exists(archive_dir / "workspace.sqlite-shm")) {
      fs::rename(archive_dir / "workspace.sqlite-shm", shm_path, ec);
    }
    if (moved_docs && path_entry_exists(archive_dir / "documents")) {
      fs::rename(archive_dir / "documents", documents_dir(), ec);
    }
    // Remove empty archive_dir after full rollback.
    std::error_code rm_ec;
    if (fs::is_empty(archive_dir, rm_ec) && !rm_ec) {
      fs::remove(archive_dir, rm_ec);
    }
    try {
      read_only_ = false;
      open_or_create_workspace_db(/*fresh=*/false, /*take_lock=*/true);
    } catch (...) {
      // Best-effort restore of previous handle.
    }
  };

  try {
    move_tracked(workspace_path_, archive_dir / "workspace.sqlite", moved_db);
    move_tracked(wal_path, archive_dir / "workspace.sqlite-wal", moved_wal);
    move_tracked(shm_path, archive_dir / "workspace.sqlite-shm", moved_shm);
    move_tracked(documents_dir(), archive_dir / "documents", moved_docs);

    move_tracked(staging_dir / "workspace.sqlite", workspace_path_,
                 placed_new_db);
    move_tracked(staging_dir / "documents", documents_dir(), placed_new_docs);
    ensure_directory(documents_dir());

    read_only_ = false;
    open_or_create_workspace_db(/*fresh=*/false, /*take_lock=*/true);
    if (read_only_ || !db_) {
      throw CoreError("storage_failed",
                      "Unable to reopen restored workspace catalog writable");
    }
    reconcile_catalog();
  } catch (...) {
    rollback_from_archive();
    throw;
  }

  return json{
      {"restored", true},
      {"documentCount", info.document_count},
      {"schemaVersion", info.schema_version},
      {"archivePath", archive_dir.string()},
  };
}

}  // namespace meowo
