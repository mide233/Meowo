#include "workspace_schema.h"

#include "memo_tags.h"

#include "common/error.h"
#include "common/util.h"

#include <algorithm>
#include <cctype>
#include <unordered_set>

namespace meowo {

namespace {

constexpr const char* kWorkspaceVNextDdl = R"SQL(
-- 0. Local device metadata & Content-Addressed Blob registry
CREATE TABLE local_meta (
  key   TEXT PRIMARY KEY,
  value TEXT NOT NULL
);

CREATE TABLE blobs (
  sha256           TEXT PRIMARY KEY,
  size             INTEGER NOT NULL CHECK(size >= 0),
  mime             TEXT NOT NULL DEFAULT 'application/octet-stream',
  kind             TEXT NOT NULL CHECK(kind IN ('book_pdf','book_epub','image','audio','attachment')),
  local_state      TEXT NOT NULL DEFAULT 'local' CHECK(local_state IN ('local','remote','evicted')),
  remote_synced    INTEGER NOT NULL DEFAULT 0,
  pinned           INTEGER NOT NULL DEFAULT 0,
  last_accessed_at INTEGER NOT NULL,
  created_at       INTEGER NOT NULL
);
CREATE INDEX blobs_evict_idx ON blobs(local_state, pinned, last_accessed_at);

-- 1. Folders & Documents
CREATE TABLE folders (
  id         TEXT PRIMARY KEY,
  name       TEXT NOT NULL,
  parent_id  TEXT REFERENCES folders(id) ON DELETE SET NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  hlc        TEXT NOT NULL,
  local_seq  INTEGER NOT NULL DEFAULT 0,
  deleted_at INTEGER
);
CREATE INDEX folders_sync_idx ON folders(local_seq);

CREATE TABLE documents (
  id               TEXT PRIMARY KEY,
  title            TEXT NOT NULL,
  kind             TEXT NOT NULL CHECK(kind IN ('paged','infinite','book','outline')),
  folder_id        TEXT REFERENCES folders(id) ON DELETE SET NULL,
  favorite         INTEGER NOT NULL DEFAULT 0,
  trashed_at       INTEGER,
  last_opened_at   INTEGER,
  created_at       INTEGER NOT NULL,
  updated_at       INTEGER NOT NULL,
  paper_json       TEXT NOT NULL DEFAULT '{}',
  brushes_json     TEXT NOT NULL DEFAULT '{}',
  cover_json       TEXT,
  book_format      TEXT CHECK(book_format IS NULL OR book_format IN ('pdf','epub')),
  source_blob      TEXT REFERENCES blobs(sha256) ON DELETE RESTRICT,
  source_name      TEXT,
  author           TEXT NOT NULL DEFAULT '',
  original_title   TEXT NOT NULL DEFAULT '',
  encrypted        INTEGER NOT NULL DEFAULT 0,
  page_count       INTEGER NOT NULL DEFAULT 0,
  outline_json     TEXT,
  page_labels_json TEXT,
  hlc              TEXT NOT NULL,
  local_seq        INTEGER NOT NULL DEFAULT 0,
  deleted_at       INTEGER
);
CREATE INDEX docs_active_updated_idx ON documents(deleted_at, trashed_at, updated_at DESC);
CREATE INDEX docs_folder_idx         ON documents(deleted_at, trashed_at, folder_id);
CREATE INDEX docs_favorite_idx       ON documents(deleted_at, trashed_at, favorite);
CREATE INDEX docs_source_blob_idx    ON documents(source_blob) WHERE source_blob IS NOT NULL;
CREATE INDEX docs_sync_idx           ON documents(local_seq);

-- 2. Pages, Layers & Elements
CREATE TABLE pages (
  id              TEXT PRIMARY KEY,
  document_id     TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  sort_key        TEXT NOT NULL,
  page_index      INTEGER NOT NULL,
  width           REAL NOT NULL,
  height          REAL NOT NULL,
  background      TEXT NOT NULL DEFAULT 'blank',
  is_note_page    INTEGER NOT NULL DEFAULT 0,
  source_index    INTEGER,
  margin_json     TEXT NOT NULL DEFAULT '{}',
  title           TEXT NOT NULL DEFAULT '',
  updated_at      INTEGER NOT NULL,
  hlc             TEXT NOT NULL,
  local_seq       INTEGER NOT NULL DEFAULT 0,
  deleted_at      INTEGER
);
CREATE INDEX pages_doc_order_idx ON pages(document_id, deleted_at, page_index);
CREATE INDEX pages_doc_sort_idx  ON pages(document_id, sort_key);
CREATE INDEX pages_sync_idx      ON pages(local_seq);

CREATE TABLE layers (
  id          TEXT PRIMARY KEY,
  page_id     TEXT NOT NULL REFERENCES pages(id) ON DELETE CASCADE,
  document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  sort_key    TEXT NOT NULL,
  layer_index INTEGER NOT NULL,
  name        TEXT NOT NULL DEFAULT '',
  visible     INTEGER NOT NULL DEFAULT 1,
  locked      INTEGER NOT NULL DEFAULT 0,
  opacity     REAL NOT NULL DEFAULT 1.0,
  updated_at  INTEGER NOT NULL,
  hlc         TEXT NOT NULL,
  local_seq   INTEGER NOT NULL DEFAULT 0,
  deleted_at  INTEGER
);
CREATE INDEX layers_page_idx ON layers(page_id, deleted_at, layer_index);
CREATE INDEX layers_sync_idx ON layers(local_seq);

CREATE TABLE elements (
  id            TEXT PRIMARY KEY,
  layer_id      TEXT NOT NULL REFERENCES layers(id) ON DELETE CASCADE,
  page_id       TEXT NOT NULL REFERENCES pages(id) ON DELETE CASCADE,
  document_id   TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  sort_key      TEXT NOT NULL,
  element_index INTEGER NOT NULL,
  kind          TEXT NOT NULL CHECK(kind IN ('stroke','text','image','attachment')),
  data_json     TEXT NOT NULL,
  points_blob   BLOB,
  blob_sha256   TEXT REFERENCES blobs(sha256) ON DELETE RESTRICT,
  plain_text    TEXT NOT NULL DEFAULT '',
  updated_at    INTEGER NOT NULL,
  hlc           TEXT NOT NULL,
  local_seq     INTEGER NOT NULL DEFAULT 0,
  deleted_at    INTEGER
);
CREATE INDEX elements_layer_idx      ON elements(layer_id, deleted_at, element_index);
CREATE INDEX elements_layer_active_idx ON elements(layer_id, element_index) WHERE deleted_at IS NULL;
CREATE INDEX elements_doc_page_active_idx ON elements(document_id, page_id) WHERE deleted_at IS NULL;
CREATE INDEX elements_non_stroke_idx ON elements(document_id, page_id) WHERE kind != 'stroke' AND deleted_at IS NULL;
CREATE INDEX elements_blob_idx       ON elements(blob_sha256) WHERE blob_sha256 IS NOT NULL;
CREATE INDEX elements_sync_idx       ON elements(local_seq);

-- 3. Bookmarks, Reading Progress & EPUB Logical Anchor Annotations
CREATE TABLE bookmarks (
  id          TEXT PRIMARY KEY,
  document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  page_id     TEXT REFERENCES pages(id) ON DELETE CASCADE,
  anchor_json TEXT,
  label       TEXT NOT NULL DEFAULT '',
  created_at  INTEGER NOT NULL,
  updated_at  INTEGER NOT NULL,
  hlc         TEXT NOT NULL,
  local_seq   INTEGER NOT NULL DEFAULT 0,
  deleted_at  INTEGER
);
CREATE INDEX bookmarks_doc_idx  ON bookmarks(document_id, deleted_at);
CREATE INDEX bookmarks_sync_idx ON bookmarks(local_seq);

CREATE TABLE reading_progress (
  document_id   TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  page_index    INTEGER NOT NULL DEFAULT 0,
  anchor_json   TEXT,
  scroll_offset REAL NOT NULL DEFAULT 0.0,
  zoom          REAL NOT NULL DEFAULT 1.0,
  updated_at    INTEGER NOT NULL,
  hlc           TEXT NOT NULL,
  local_seq     INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX reading_progress_sync_idx ON reading_progress(local_seq);

CREATE TABLE epub_annotations (
  id            TEXT PRIMARY KEY,
  document_id   TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  chapter_index INTEGER NOT NULL,
  start_offset  INTEGER NOT NULL,
  end_offset    INTEGER NOT NULL,
  quote_prefix  TEXT NOT NULL DEFAULT '',
  quote_exact   TEXT NOT NULL,
  quote_suffix  TEXT NOT NULL DEFAULT '',
  color         INTEGER NOT NULL,
  style         TEXT NOT NULL DEFAULT 'highlight' CHECK(style IN ('highlight','underline')),
  note_markdown TEXT NOT NULL DEFAULT '',
  created_at    INTEGER NOT NULL,
  updated_at    INTEGER NOT NULL,
  hlc           TEXT NOT NULL,
  local_seq     INTEGER NOT NULL DEFAULT 0,
  deleted_at    INTEGER
);
CREATE INDEX epub_ann_doc_chap_idx ON epub_annotations(document_id, deleted_at, chapter_index, start_offset);
CREATE INDEX epub_ann_sync_idx     ON epub_annotations(local_seq);

-- 4. Todo & Memo (no shadow .meowo documents!)
CREATE TABLE todo_lists (
  id         TEXT PRIMARY KEY,
  name       TEXT NOT NULL,
  color      INTEGER,
  icon       TEXT,
  sort_key   TEXT NOT NULL,
  sort_order INTEGER NOT NULL DEFAULT 0,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  hlc        TEXT NOT NULL,
  local_seq  INTEGER NOT NULL DEFAULT 0,
  deleted_at INTEGER
);

CREATE TABLE todo_items (
  id              TEXT PRIMARY KEY,
  list_id         TEXT REFERENCES todo_lists(id) ON DELETE SET NULL,
  title           TEXT NOT NULL,
  completed       INTEGER NOT NULL DEFAULT 0,
  completed_at    INTEGER,
  important       INTEGER NOT NULL DEFAULT 0,
  my_day_date     TEXT,
  due_date        TEXT,
  note            TEXT NOT NULL DEFAULT '',
  steps_json      TEXT NOT NULL DEFAULT '[]',
  source_doc_id   TEXT REFERENCES documents(id) ON DELETE SET NULL,
  source_ref_json TEXT,
  recurrence_json TEXT,
  sort_key        TEXT NOT NULL,
  sort_order      INTEGER NOT NULL DEFAULT 0,
  created_at      INTEGER NOT NULL,
  updated_at      INTEGER NOT NULL,
  hlc             TEXT NOT NULL,
  local_seq       INTEGER NOT NULL DEFAULT 0,
  deleted_at      INTEGER
);
CREATE INDEX todo_items_smart_idx  ON todo_items(deleted_at, completed, important, my_day_date, due_date, list_id);
CREATE INDEX todo_items_source_idx ON todo_items(source_doc_id) WHERE source_doc_id IS NOT NULL AND deleted_at IS NULL;
CREATE INDEX todo_items_sync_idx   ON todo_items(local_seq);

CREATE TABLE memos (
  id              TEXT PRIMARY KEY,
  basic_markdown  TEXT NOT NULL DEFAULT '',
  detail_markdown TEXT NOT NULL DEFAULT '',
  source_doc_id   TEXT REFERENCES documents(id) ON DELETE SET NULL,
  source_ref_json TEXT,
  pinned          INTEGER NOT NULL DEFAULT 0,
  created_at      INTEGER NOT NULL,
  updated_at      INTEGER NOT NULL,
  hlc             TEXT NOT NULL,
  local_seq       INTEGER NOT NULL DEFAULT 0,
  deleted_at      INTEGER
);
CREATE INDEX memos_timeline_idx ON memos(deleted_at, pinned DESC, created_at ASC);
CREATE INDEX memos_created_desc_idx ON memos(deleted_at, created_at DESC, id DESC);
CREATE INDEX memos_source_idx   ON memos(source_doc_id) WHERE source_doc_id IS NOT NULL AND deleted_at IS NULL;
CREATE INDEX memos_sync_idx     ON memos(local_seq);

CREATE TABLE memo_attachments (
  id          TEXT PRIMARY KEY,
  memo_id     TEXT NOT NULL REFERENCES memos(id) ON DELETE CASCADE,
  slot        TEXT NOT NULL CHECK(slot IN ('basic','detail')),
  sort_order  INTEGER NOT NULL DEFAULT 0,
  blob_sha256 TEXT NOT NULL REFERENCES blobs(sha256) ON DELETE RESTRICT,
  name        TEXT NOT NULL,
  mime        TEXT NOT NULL,
  size        INTEGER NOT NULL,
  is_image    INTEGER NOT NULL DEFAULT 0
);
CREATE INDEX memo_att_memo_idx ON memo_attachments(memo_id, slot, sort_order);
CREATE INDEX memo_att_blob_idx ON memo_attachments(blob_sha256);

CREATE TABLE memo_tags (
  memo_id TEXT NOT NULL REFERENCES memos(id) ON DELETE CASCADE,
  tag     TEXT NOT NULL,
  PRIMARY KEY (memo_id, tag)
);
CREATE INDEX memo_tags_tag_idx ON memo_tags(tag, memo_id);

-- 4b. Outline Wiki Notebooks (nested document tree, Markdown blocks)
CREATE TABLE outline_pages (
  id               TEXT PRIMARY KEY,
  document_id      TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  parent_id        TEXT REFERENCES outline_pages(id) ON DELETE SET NULL,
  sort_key         TEXT NOT NULL,
  title            TEXT NOT NULL DEFAULT '',
  icon             TEXT NOT NULL DEFAULT '',
  cover_json       TEXT,
  content_markdown TEXT NOT NULL DEFAULT '',
  pinned           INTEGER NOT NULL DEFAULT 0,
  is_template      INTEGER NOT NULL DEFAULT 0,
  archived_at      INTEGER,
  trashed_at       INTEGER,
  created_at       INTEGER NOT NULL,
  updated_at       INTEGER NOT NULL,
  hlc              TEXT NOT NULL,
  local_seq        INTEGER NOT NULL DEFAULT 0,
  deleted_at       INTEGER,
  word_count       INTEGER NOT NULL DEFAULT -1,
  excerpt          TEXT NOT NULL DEFAULT ''
);
CREATE INDEX outline_pages_doc_tree_idx   ON outline_pages(document_id, deleted_at, trashed_at, is_template, parent_id, sort_key);
CREATE INDEX outline_pages_doc_parent_idx ON outline_pages(document_id, parent_id, sort_key) WHERE deleted_at IS NULL;
CREATE INDEX outline_pages_sync_idx       ON outline_pages(local_seq);

CREATE TABLE outline_page_blobs (
  page_id     TEXT NOT NULL REFERENCES outline_pages(id) ON DELETE CASCADE,
  document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  blob_sha256 TEXT NOT NULL REFERENCES blobs(sha256) ON DELETE RESTRICT,
  kind        TEXT NOT NULL CHECK(kind IN ('image','attachment','cover')),
  PRIMARY KEY (page_id, blob_sha256, kind)
);
CREATE INDEX outline_page_blobs_doc_idx  ON outline_page_blobs(document_id);
CREATE INDEX outline_page_blobs_blob_idx ON outline_page_blobs(blob_sha256);

-- 5. Global Preferences
CREATE TABLE settings (
  key        TEXT PRIMARY KEY,
  value      TEXT NOT NULL,
  syncable   INTEGER NOT NULL DEFAULT 1,
  updated_at INTEGER NOT NULL,
  hlc        TEXT NOT NULL,
  local_seq  INTEGER NOT NULL DEFAULT 0
);

-- 6. Local Rebuildable Derived Indexes (never synced directly)
CREATE TABLE book_page_texts (
  document_id  TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  page_index   INTEGER NOT NULL,
  text_content TEXT NOT NULL,
  PRIMARY KEY (document_id, page_index)
);

CREATE TABLE book_index_jobs (
  document_id    TEXT PRIMARY KEY REFERENCES documents(id) ON DELETE CASCADE,
  total_pages    INTEGER NOT NULL,
  indexed_pages  INTEGER NOT NULL DEFAULT 0,
  status         TEXT NOT NULL DEFAULT 'pending' CHECK(status IN ('pending','running','done','skipped_encrypted','failed')),
  updated_at     INTEGER NOT NULL
);

CREATE VIRTUAL TABLE search_fts USING fts5(
  entity_kind UNINDEXED,
  entity_id   UNINDEXED,
  document_id UNINDEXED,
  page_index  UNINDEXED,
  content,
  tokenize = 'trigram'
);

CREATE TABLE IF NOT EXISTS search_fts_map (
  entity_kind TEXT NOT NULL,
  entity_id   TEXT NOT NULL,
  document_id TEXT,
  fts_rowid   INTEGER NOT NULL,
  PRIMARY KEY (entity_kind, entity_id)
);
CREATE INDEX IF NOT EXISTS search_fts_map_doc_idx ON search_fts_map(document_id);

CREATE TABLE wikilinks (
  source_kind       TEXT NOT NULL CHECK(source_kind IN ('element_text','memo','epub_ann','outline_page')),
  source_id         TEXT NOT NULL,
  source_doc_id     TEXT,
  target_title_norm TEXT NOT NULL,
  PRIMARY KEY (source_kind, source_id, target_title_norm)
);
CREATE INDEX wikilinks_target_idx ON wikilinks(target_title_norm);

CREATE TABLE embedded_tasks (
  source_kind   TEXT NOT NULL CHECK(source_kind IN ('element_text','memo','outline_page')),
  source_id     TEXT NOT NULL,
  document_id   TEXT,
  page_index    INTEGER,
  task_index    INTEGER NOT NULL,
  title         TEXT NOT NULL,
  completed     INTEGER NOT NULL DEFAULT 0,
  updated_at    INTEGER NOT NULL,
  PRIMARY KEY (source_kind, source_id, task_index)
);
CREATE INDEX embedded_tasks_open_idx ON embedded_tasks(completed, updated_at DESC);
)SQL";

}  // namespace

std::string normalize_wikilink_target(std::string_view raw) {
  // Trim outer whitespace, strip alias after '|', and strip a trailing page or
  // region anchor `#p<digits>` / `#p<digits>@l,t,r,b` (preserving literal '#'
  // inside titles such as `C#`).
  const size_t pipe = raw.find('|');
  if (pipe != std::string_view::npos) raw = raw.substr(0, pipe);
  std::string s = trim(std::string(raw));
  const size_t hash = s.rfind('#');
  if (hash != std::string::npos && hash > 0 && hash + 2 < s.size()) {
    const char p = s[hash + 1];
    if (p == 'p' || p == 'P') {
      size_t k = hash + 2;
      size_t digit_count = 0;
      while (k < s.size() && s[k] >= '0' && s[k] <= '9') {
        ++k;
        ++digit_count;
      }
      bool valid_anchor = (digit_count > 0 && k == s.size());
      if (digit_count > 0 && k < s.size() && s[k] == '@') {
        ++k;
        bool has_coord = (k < s.size());
        for (; k < s.size(); ++k) {
          const char ch = s[k];
          if (!((ch >= '0' && ch <= '9') || ch == ',' || ch == '.' ||
                ch == '-')) {
            has_coord = false;
            break;
          }
        }
        valid_anchor = has_coord;
      }
      if (valid_anchor) {
        s = trim(s.substr(0, hash));
      }
    }
  }
  for (char& c : s) {
    if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
  }
  return s;
}

namespace {

size_t utf8_codepoint_count(std::string_view s) {
  size_t count = 0;
  for (unsigned char c : s) {
    if ((c & 0xC0u) != 0x80u) ++count;
  }
  return count;
}

void set_local_meta(Database& db, std::string_view key,
                    std::string_view value) {
  Statement stmt(db,
                 "INSERT INTO local_meta(key, value) VALUES(?, ?) "
                 "ON CONFLICT(key) DO UPDATE SET value = excluded.value;");
  stmt.bind_text_static(1, key);
  stmt.bind_text_static(2, value);
  stmt.step_done();
}

std::optional<std::string> get_local_meta(Database& db, std::string_view key) {
  Statement stmt(db, "SELECT value FROM local_meta WHERE key = ? LIMIT 1;");
  stmt.bind_text_static(1, key);
  if (!stmt.step_row()) return std::nullopt;
  return stmt.column_text(0);
}

}  // namespace

void create_workspace_vnext_schema(Database& db) {
  db.exec(kWorkspaceVNextDdl);
  const std::string device_id = new_uuidv7();
  const int64_t now = now_ms();
  set_local_meta(db, "device_id", device_id);
  set_local_meta(db, "hlc_last", HlcClock::format(now, 0, device_id));
  set_local_meta(db, "next_local_seq", "1");
  set_local_meta(db, "e2ee_mode", "plain");
  set_local_meta(db, "schema_created_at", std::to_string(now));
  db.pragma("PRAGMA application_id = " + std::to_string(kApplicationId) + ";");
  db.pragma("PRAGMA user_version = " + std::to_string(kWorkspaceSchemaVNext) + ";");
}

bool validate_workspace_v4_schema(Database& db) {
  return table_has_columns(db, "local_meta", {"key", "value"}, {"key"}) &&
         table_has_columns(
             db, "blobs",
             {"sha256", "size", "mime", "kind", "local_state", "remote_synced",
              "pinned", "last_accessed_at", "created_at"},
             {"sha256"}) &&
         table_has_columns(
             db, "folders",
             {"id", "name", "parent_id", "created_at", "updated_at", "hlc",
              "local_seq", "deleted_at"},
             {"id"}) &&
         table_has_columns(
             db, "documents",
             {"id", "title", "kind", "folder_id", "favorite", "trashed_at",
              "last_opened_at", "created_at", "updated_at", "paper_json",
              "brushes_json", "cover_json", "book_format", "source_blob",
              "source_name", "author", "original_title", "encrypted",
              "page_count", "outline_json", "page_labels_json", "hlc",
              "local_seq", "deleted_at"},
             {"id"}) &&
         table_has_columns(
             db, "pages",
             {"id", "document_id", "sort_key", "page_index", "width", "height",
              "background", "is_note_page", "source_index", "margin_json",
              "updated_at", "hlc", "local_seq", "deleted_at"},
             {"id"}) &&
         table_has_columns(
             db, "layers",
             {"id", "page_id", "document_id", "sort_key", "layer_index", "name",
              "visible", "locked", "opacity", "updated_at", "hlc", "local_seq",
              "deleted_at"},
             {"id"}) &&
         table_has_columns(
             db, "elements",
             {"id", "layer_id", "page_id", "document_id", "sort_key",
              "element_index", "kind", "data_json", "points_blob",
              "blob_sha256", "plain_text", "updated_at", "hlc", "local_seq",
              "deleted_at"},
             {"id"}) &&
         table_has_columns(
             db, "bookmarks",
             {"id", "document_id", "page_id", "anchor_json", "label",
              "created_at", "updated_at", "hlc", "local_seq", "deleted_at"},
             {"id"}) &&
         table_has_columns(
             db, "reading_progress",
             {"document_id", "page_index", "anchor_json", "scroll_offset",
              "zoom", "updated_at", "hlc", "local_seq"},
             {"document_id"}) &&
         table_has_columns(
             db, "epub_annotations",
             {"id", "document_id", "chapter_index", "start_offset",
              "end_offset", "quote_prefix", "quote_exact", "quote_suffix",
              "color", "style", "note_markdown", "created_at", "updated_at",
              "hlc", "local_seq", "deleted_at"},
             {"id"}) &&
         table_has_columns(
             db, "todo_lists",
             {"id", "name", "color", "icon", "sort_key", "sort_order",
              "created_at", "updated_at", "hlc", "local_seq", "deleted_at"},
             {"id"}) &&
         table_has_columns(
             db, "todo_items",
             {"id", "list_id", "title", "completed", "completed_at",
              "important", "my_day_date", "due_date", "note", "steps_json",
              "source_doc_id", "source_ref_json", "recurrence_json", "sort_key",
              "sort_order", "created_at", "updated_at", "hlc", "local_seq",
              "deleted_at"},
             {"id"}) &&
         table_has_columns(
             db, "memos",
             {"id", "basic_markdown", "detail_markdown", "source_doc_id",
              "source_ref_json", "pinned", "created_at", "updated_at", "hlc",
              "local_seq", "deleted_at"},
             {"id"}) &&
         table_has_columns(
             db, "memo_attachments",
             {"id", "memo_id", "slot", "sort_order", "blob_sha256", "name",
              "mime", "size", "is_image"},
             {"id"}) &&
         table_has_columns(db, "memo_tags", {"memo_id", "tag"},
                           {"memo_id", "tag"}) &&
         table_has_columns(
             db, "settings",
             {"key", "value", "syncable", "updated_at", "hlc", "local_seq"},
             {"key"}) &&
         table_has_columns(db, "book_page_texts",
                           {"document_id", "page_index", "text_content"},
                           {"document_id", "page_index"}) &&
         table_has_columns(
             db, "book_index_jobs",
             {"document_id", "total_pages", "indexed_pages", "status",
              "updated_at"},
             {"document_id"}) &&
         table_exists(db, "search_fts") &&
         table_has_columns(
             db, "wikilinks",
             {"source_kind", "source_id", "source_doc_id", "target_title_norm"},
             {"source_kind", "source_id", "target_title_norm"}) &&
         table_has_columns(
             db, "embedded_tasks",
             {"source_kind", "source_id", "document_id", "page_index",
              "task_index", "title", "completed", "updated_at"},
             {"source_kind", "source_id", "task_index"});
}

bool validate_workspace_vnext_schema(Database& db) {
  return validate_workspace_v4_schema(db) &&
         table_has_columns(
             db, "outline_pages",
             {"id", "document_id", "parent_id", "sort_key", "title", "icon",
              "cover_json", "content_markdown", "pinned", "is_template",
              "archived_at", "trashed_at", "created_at", "updated_at", "hlc",
              "local_seq", "deleted_at"},
             {"id"}) &&
         table_has_columns(
             db, "outline_page_blobs",
             {"page_id", "document_id", "blob_sha256", "kind"},
             {"page_id", "blob_sha256", "kind"});
}

void migrate_workspace_v4_to_v5(Database& db) {
  db.exec("PRAGMA foreign_keys = OFF;");
  try {
    Transaction tx(db);

    // 1. Rebuild `documents` to extend kind CHECK constraint with 'outline'.
    db.exec(R"SQL(
CREATE TABLE documents_v5 (
  id               TEXT PRIMARY KEY,
  title            TEXT NOT NULL,
  kind             TEXT NOT NULL CHECK(kind IN ('paged','infinite','book','outline')),
  folder_id        TEXT REFERENCES folders(id) ON DELETE SET NULL,
  favorite         INTEGER NOT NULL DEFAULT 0,
  trashed_at       INTEGER,
  last_opened_at   INTEGER,
  created_at       INTEGER NOT NULL,
  updated_at       INTEGER NOT NULL,
  paper_json       TEXT NOT NULL DEFAULT '{}',
  brushes_json     TEXT NOT NULL DEFAULT '{}',
  cover_json       TEXT,
  book_format      TEXT CHECK(book_format IS NULL OR book_format IN ('pdf','epub')),
  source_blob      TEXT REFERENCES blobs(sha256) ON DELETE RESTRICT,
  source_name      TEXT,
  author           TEXT NOT NULL DEFAULT '',
  original_title   TEXT NOT NULL DEFAULT '',
  encrypted        INTEGER NOT NULL DEFAULT 0,
  page_count       INTEGER NOT NULL DEFAULT 0,
  outline_json     TEXT,
  page_labels_json TEXT,
  hlc              TEXT NOT NULL,
  local_seq        INTEGER NOT NULL DEFAULT 0,
  deleted_at       INTEGER
);
INSERT INTO documents_v5(
  id, title, kind, folder_id, favorite, trashed_at, last_opened_at,
  created_at, updated_at, paper_json, brushes_json, cover_json,
  book_format, source_blob, source_name, author, original_title,
  encrypted, page_count, outline_json, page_labels_json,
  hlc, local_seq, deleted_at
)
SELECT
  id, title, kind, folder_id, favorite, trashed_at, last_opened_at,
  created_at, updated_at, paper_json, brushes_json, cover_json,
  book_format, source_blob, source_name, author, original_title,
  encrypted, page_count, outline_json, page_labels_json,
  hlc, local_seq, deleted_at
FROM documents;
DROP TABLE documents;
ALTER TABLE documents_v5 RENAME TO documents;
CREATE INDEX docs_active_updated_idx ON documents(deleted_at, trashed_at, updated_at DESC);
CREATE INDEX docs_folder_idx         ON documents(deleted_at, trashed_at, folder_id);
CREATE INDEX docs_favorite_idx       ON documents(deleted_at, trashed_at, favorite);
CREATE INDEX docs_source_blob_idx    ON documents(source_blob) WHERE source_blob IS NOT NULL;
CREATE INDEX docs_sync_idx           ON documents(local_seq);
)SQL");

    // 2. Create outline_pages and outline_page_blobs tables.
    db.exec(R"SQL(
CREATE TABLE IF NOT EXISTS outline_pages (
  id               TEXT PRIMARY KEY,
  document_id      TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  parent_id        TEXT REFERENCES outline_pages(id) ON DELETE SET NULL,
  sort_key         TEXT NOT NULL,
  title            TEXT NOT NULL DEFAULT '',
  icon             TEXT NOT NULL DEFAULT '',
  cover_json       TEXT,
  content_markdown TEXT NOT NULL DEFAULT '',
  pinned           INTEGER NOT NULL DEFAULT 0,
  is_template      INTEGER NOT NULL DEFAULT 0,
  archived_at      INTEGER,
  trashed_at       INTEGER,
  created_at       INTEGER NOT NULL,
  updated_at       INTEGER NOT NULL,
  hlc              TEXT NOT NULL,
  local_seq        INTEGER NOT NULL DEFAULT 0,
  deleted_at       INTEGER,
  word_count       INTEGER NOT NULL DEFAULT -1,
  excerpt          TEXT NOT NULL DEFAULT ''
);
CREATE INDEX IF NOT EXISTS outline_pages_doc_tree_idx   ON outline_pages(document_id, deleted_at, trashed_at, is_template, parent_id, sort_key);
CREATE INDEX IF NOT EXISTS outline_pages_doc_parent_idx ON outline_pages(document_id, parent_id, sort_key) WHERE deleted_at IS NULL;
CREATE INDEX IF NOT EXISTS outline_pages_sync_idx       ON outline_pages(local_seq);

CREATE TABLE IF NOT EXISTS outline_page_blobs (
  page_id     TEXT NOT NULL REFERENCES outline_pages(id) ON DELETE CASCADE,
  document_id TEXT NOT NULL REFERENCES documents(id) ON DELETE CASCADE,
  blob_sha256 TEXT NOT NULL REFERENCES blobs(sha256) ON DELETE RESTRICT,
  kind        TEXT NOT NULL CHECK(kind IN ('image','attachment','cover')),
  PRIMARY KEY (page_id, blob_sha256, kind)
);
CREATE INDEX IF NOT EXISTS outline_page_blobs_doc_idx  ON outline_page_blobs(document_id);
CREATE INDEX IF NOT EXISTS outline_page_blobs_blob_idx ON outline_page_blobs(blob_sha256);
)SQL");

    // 3. Rebuild derived index tables with extended CHECK constraints.
    db.exec(R"SQL(
DROP TABLE IF EXISTS wikilinks;
CREATE TABLE wikilinks (
  source_kind       TEXT NOT NULL CHECK(source_kind IN ('element_text','memo','epub_ann','outline_page')),
  source_id         TEXT NOT NULL,
  source_doc_id     TEXT,
  target_title_norm TEXT NOT NULL,
  PRIMARY KEY (source_kind, source_id, target_title_norm)
);
CREATE INDEX wikilinks_target_idx ON wikilinks(target_title_norm);

DROP TABLE IF EXISTS embedded_tasks;
CREATE TABLE embedded_tasks (
  source_kind   TEXT NOT NULL CHECK(source_kind IN ('element_text','memo','outline_page')),
  source_id     TEXT NOT NULL,
  document_id   TEXT,
  page_index    INTEGER,
  task_index    INTEGER NOT NULL,
  title         TEXT NOT NULL,
  completed     INTEGER NOT NULL DEFAULT 0,
  updated_at    INTEGER NOT NULL,
  PRIMARY KEY (source_kind, source_id, task_index)
);
CREATE INDEX embedded_tasks_open_idx ON embedded_tasks(completed, updated_at DESC);
)SQL");

    ensure_workspace_vnext_additive_columns(db);
    // Only repopulate wikilinks & embedded_tasks (recreated above with wider
    // CHECK constraints); leave search_fts untouched so big books stay fast.
    if (!table_exists(db, "search_fts")) {
      rebuild_all_derived_indexes(db);
    } else {
      {
        Statement stmt(
            db,
            "SELECT e.id, e.document_id, p.page_index, e.plain_text, "
            "e.updated_at FROM elements e "
            "JOIN pages p ON p.id = e.page_id "
            "JOIN documents d ON d.id = e.document_id "
            "WHERE d.deleted_at IS NULL AND p.deleted_at IS NULL "
            "  AND e.deleted_at IS NULL AND e.kind = 'text' "
            "  AND e.plain_text != '';");
        while (stmt.step_row()) {
          const std::string eid = stmt.column_text(0);
          const std::string did = stmt.column_text(1);
          const int idx = stmt.column_int(2);
          const std::string txt = stmt.column_text(3);
          const int64_t upd = stmt.column_int64(4);
          sync_wikilinks_for_source(db, "element_text", eid, did, txt);
          sync_embedded_tasks_for_source(db, "element_text", eid, did, idx, txt,
                                         upd);
        }
      }
      {
        Statement stmt(
            db,
            "SELECT a.id, a.document_id, a.note_markdown "
            "FROM epub_annotations a JOIN documents d ON d.id = a.document_id "
            "WHERE d.deleted_at IS NULL AND a.deleted_at IS NULL "
            "  AND a.note_markdown != '';");
        while (stmt.step_row()) {
          sync_wikilinks_for_source(db, "epub_ann", stmt.column_text(0),
                                    stmt.column_text(1), stmt.column_text(2));
        }
      }
      {
        Statement stmt(
            db,
            "SELECT id, basic_markdown, detail_markdown, updated_at FROM memos "
            "WHERE deleted_at IS NULL;");
        while (stmt.step_row()) {
          const std::string mid = stmt.column_text(0);
          std::string combined = stmt.column_text(1);
          const std::string detail = stmt.column_text(2);
          if (!detail.empty()) {
            if (!combined.empty()) combined.push_back('\n');
            combined.append(detail);
          }
          if (!combined.empty()) {
            sync_wikilinks_for_source(db, "memo", mid, std::nullopt, combined);
            sync_embedded_tasks_for_source(db, "memo", mid, std::nullopt,
                                           std::nullopt, combined,
                                           stmt.column_int64(3));
          }
        }
      }
    }
    db.pragma("PRAGMA user_version = " + std::to_string(kWorkspaceSchemaVNext) +
              ";");
    Statement fk(db, "PRAGMA foreign_key_check;");
    if (fk.step_row()) {
      throw CoreError("storage_migration_failed",
                      "Foreign key check failed after v4->v5 migration");
    }
    tx.commit();
  } catch (...) {
    try {
      db.exec("PRAGMA foreign_keys = ON;");
    } catch (...) {
    }
    throw;
  }
  db.exec("PRAGMA foreign_keys = ON;");
}

bool pages_has_title_column(Database& db) {
  if (auto cached = db.cached_pages_has_title()) return *cached;
  const bool present = table_has_column(db, "pages", "title");
  db.set_cached_pages_has_title(present);
  return present;
}

void ensure_workspace_vnext_additive_columns(Database& db) {
  if (!pages_has_title_column(db)) {
    db.exec("ALTER TABLE pages ADD COLUMN title TEXT NOT NULL DEFAULT '';");
    db.set_cached_pages_has_title(true);
  }
  db.exec(
      "CREATE INDEX IF NOT EXISTS elements_doc_page_active_idx "
      "ON elements(document_id, page_id) WHERE deleted_at IS NULL;");
  db.exec(
      "CREATE INDEX IF NOT EXISTS memos_created_desc_idx "
      "ON memos(deleted_at, created_at DESC, id DESC);");
  if (!table_exists(db, "search_fts_map")) {
    db.exec(R"SQL(
CREATE TABLE IF NOT EXISTS search_fts_map (
  entity_kind TEXT NOT NULL,
  entity_id   TEXT NOT NULL,
  document_id TEXT,
  fts_rowid   INTEGER NOT NULL,
  PRIMARY KEY (entity_kind, entity_id)
);
CREATE INDEX IF NOT EXISTS search_fts_map_doc_idx ON search_fts_map(document_id);
)SQL");
    if (table_exists(db, "search_fts")) {
      db.exec(
          "INSERT OR IGNORE INTO search_fts_map("
          "entity_kind, entity_id, document_id, fts_rowid) "
          "SELECT entity_kind, entity_id, document_id, rowid FROM search_fts;");
    }
  }
  if (table_exists(db, "outline_pages")) {
    db.exec(
        "CREATE INDEX IF NOT EXISTS outline_pages_doc_parent_idx "
        "ON outline_pages(document_id, parent_id, sort_key) "
        "WHERE deleted_at IS NULL;");
    if (!table_has_column(db, "outline_pages", "word_count")) {
      db.exec(
          "ALTER TABLE outline_pages ADD COLUMN word_count INTEGER NOT NULL "
          "DEFAULT -1;");
    }
    if (!table_has_column(db, "outline_pages", "excerpt")) {
      db.exec(
          "ALTER TABLE outline_pages ADD COLUMN excerpt TEXT NOT NULL "
          "DEFAULT '';");
    }
  }
}

SyncMetaState load_sync_meta(Database& db, bool read_only) {
  SyncMetaState state;
  auto dev = get_local_meta(db, "device_id");
  if (!dev || dev->empty()) {
    state.device_id = new_uuidv7();
    if (!read_only) set_local_meta(db, "device_id", state.device_id);
  } else {
    state.device_id = *dev;
  }

  int64_t hlc_ms = 0;
  uint16_t hlc_ctr = 0;
  std::string hlc_dev;
  if (auto last = get_local_meta(db, "hlc_last");
      last && HlcClock::parse(*last, hlc_ms, hlc_ctr, hlc_dev)) {
    state.hlc = HlcClock(state.device_id, hlc_ms, hlc_ctr);
  } else {
    state.hlc = HlcClock(state.device_id, now_ms(), 0);
  }

  if (auto seq_str = get_local_meta(db, "next_local_seq")) {
    try {
      state.next_local_seq = std::max<int64_t>(1, std::stoll(*seq_str));
    } catch (...) {
      state.next_local_seq = 1;
    }
  } else {
    state.next_local_seq = 1;
  }
  return state;
}

SyncStamp next_sync_stamp(Database& db, SyncMetaState& state, int64_t ts_ms) {
  // Always synchronize against local_meta inside the active BEGIN IMMEDIATE
  // transaction so multiple persistent worker handles never regress seq/HLC.
  if (auto seq_str = get_local_meta(db, "next_local_seq")) {
    try {
      const int64_t db_seq = std::max<int64_t>(1, std::stoll(*seq_str));
      state.next_local_seq = std::max(state.next_local_seq, db_seq);
    } catch (...) {
    }
  }
  if (auto last = get_local_meta(db, "hlc_last"); last && !last->empty()) {
    try {
      state.hlc.receive(*last, ts_ms);
    } catch (...) {
    }
  }
  SyncStamp stamp;
  stamp.hlc = state.hlc.tick(ts_ms);
  stamp.local_seq = state.next_local_seq++;
  set_local_meta(db, "hlc_last", stamp.hlc);
  set_local_meta(db, "next_local_seq", std::to_string(state.next_local_seq));
  return stamp;
}

namespace {

void insert_fts_row_direct(Database& db, std::string_view entity_kind,
                           std::string_view entity_id,
                           std::optional<std::string_view> document_id,
                           std::optional<int> page_index,
                           std::string_view content,
                           bool has_map) {
  if (content.empty()) return;
  Statement ins(
      db,
      "INSERT INTO search_fts(entity_kind, entity_id, document_id, page_index, "
      "content) VALUES(?, ?, ?, ?, ?);");
  ins.bind_text_static(1, entity_kind);
  ins.bind_text_static(2, entity_id);
  if (document_id) ins.bind_text_static(3, *document_id);
  else ins.bind_null(3);
  if (page_index) ins.bind_int(4, *page_index);
  else ins.bind_null(4);
  ins.bind_text_static(5, content);
  ins.step_done();
  if (has_map) {
    const int64_t rid = sqlite3_last_insert_rowid(db.get());
    Statement map_ins(
        db,
        "INSERT INTO search_fts_map(entity_kind, entity_id, document_id, fts_rowid) "
        "VALUES(?, ?, ?, ?) "
        "ON CONFLICT(entity_kind, entity_id) DO UPDATE SET "
        "document_id=excluded.document_id, fts_rowid=excluded.fts_rowid;");
    map_ins.bind_text_static(1, entity_kind);
    map_ins.bind_text_static(2, entity_id);
    if (document_id) map_ins.bind_text_static(3, *document_id);
    else map_ins.bind_null(3);
    map_ins.bind_int64(4, rid);
    map_ins.step_done();
  }
}

}  // namespace

void delete_fts_row(Database& db, std::string_view entity_kind,
                    std::string_view entity_id) {
  if (table_exists(db, "search_fts_map")) {
    Statement sel(db,
                  "SELECT fts_rowid FROM search_fts_map "
                  "WHERE entity_kind = ? AND entity_id = ? LIMIT 1;");
    sel.bind_text_static(1, entity_kind);
    sel.bind_text_static(2, entity_id);
    if (sel.step_row()) {
      const int64_t rid = sel.column_int64(0);
      Statement del_fts(db, "DELETE FROM search_fts WHERE rowid = ?;");
      del_fts.bind_int64(1, rid);
      del_fts.step_done();
      Statement del_map(db,
                        "DELETE FROM search_fts_map "
                        "WHERE entity_kind = ? AND entity_id = ?;");
      del_map.bind_text_static(1, entity_kind);
      del_map.bind_text_static(2, entity_id);
      del_map.step_done();
    }
    return;
  }
  Statement del(db,
                "DELETE FROM search_fts WHERE entity_kind = ? AND entity_id = ?;");
  del.bind_text_static(1, entity_kind);
  del.bind_text_static(2, entity_id);
  del.step_done();
}

void upsert_fts_row(Database& db, std::string_view entity_kind,
                    std::string_view entity_id,
                    std::optional<std::string_view> document_id,
                    std::optional<int> page_index,
                    std::string_view content) {
  delete_fts_row(db, entity_kind, entity_id);
  if (content.empty()) return;
  insert_fts_row_direct(db, entity_kind, entity_id, document_id, page_index,
                        content, table_exists(db, "search_fts_map"));
}

void delete_fts_for_document(Database& db, std::string_view document_id) {
  if (table_exists(db, "search_fts_map")) {
    std::vector<int64_t> rowids;
    {
      Statement sel(
          db,
          "SELECT fts_rowid FROM search_fts_map WHERE document_id = ?;");
      sel.bind_text_static(1, document_id);
      while (sel.step_row()) rowids.push_back(sel.column_int64(0));
    }
    if (!rowids.empty()) {
      Statement del_fts(db, "DELETE FROM search_fts WHERE rowid = ?;");
      for (int64_t rid : rowids) {
        del_fts.reset();
        del_fts.bind_int64(1, rid);
        del_fts.step_done();
      }
      Statement del_map(db,
                        "DELETE FROM search_fts_map WHERE document_id = ?;");
      del_map.bind_text_static(1, document_id);
      del_map.step_done();
    }
    return;
  }
  Statement del(db, "DELETE FROM search_fts WHERE document_id = ?;");
  del.bind_text_static(1, document_id);
  del.step_done();
}

std::vector<std::string> extract_wikilink_targets(std::string_view markdown) {
  std::vector<std::string> out;
  std::unordered_set<std::string> seen;
  bool in_fenced = false;
  char fence_char = 0;
  size_t fence_len = 0;
  size_t inline_ticks = 0;
  size_t math_dollars = 0;
  const size_t n = markdown.size();
  size_t i = 0;
  while (i < n) {
    if (inline_ticks == 0 && math_dollars == 0 &&
        (i == 0 || markdown[i - 1] == '\n')) {
      size_t ls = i;
      size_t spaces = 0;
      while (ls < n && markdown[ls] == ' ' && spaces < 4) {
        ++ls;
        ++spaces;
      }
      if (spaces <= 3 && ls < n &&
          (markdown[ls] == '`' || markdown[ls] == '~')) {
        const char ch = markdown[ls];
        size_t run = 0;
        while (ls + run < n && markdown[ls + run] == ch) ++run;
        if (run >= 3) {
          if (!in_fenced) {
            in_fenced = true;
            fence_char = ch;
            fence_len = run;
            i = ls + run;
            while (i < n && markdown[i] != '\n') ++i;
            continue;
          } else if (ch == fence_char && run >= fence_len) {
            size_t tail = ls + run;
            while (tail < n &&
                   (markdown[tail] == ' ' || markdown[tail] == '\t' ||
                    markdown[tail] == '\r')) {
              ++tail;
            }
            if (tail == n || markdown[tail] == '\n') {
              in_fenced = false;
              fence_char = 0;
              fence_len = 0;
              i = tail;
              continue;
            }
          }
        }
      }
    }
    if (in_fenced) {
      ++i;
      continue;
    }
    if (math_dollars == 0 && markdown[i] == '`') {
      size_t run = 0;
      while (i + run < n && markdown[i + run] == '`') ++run;
      if (inline_ticks == 0) {
        inline_ticks = run;
      } else if (run == inline_ticks) {
        inline_ticks = 0;
      }
      i += run;
      continue;
    }
    if (inline_ticks > 0) {
      if (markdown[i] == '\n') inline_ticks = 0;
      ++i;
      continue;
    }
    if (markdown[i] == '$' && (i == 0 || markdown[i - 1] != '\\')) {
      size_t run = (i + 1 < n && markdown[i + 1] == '$') ? 2 : 1;
      if (math_dollars == 0) {
        math_dollars = run;
      } else if (run == math_dollars) {
        math_dollars = 0;
      }
      i += run;
      continue;
    }
    if (math_dollars > 0) {
      if (math_dollars == 1 && markdown[i] == '\n') math_dollars = 0;
      ++i;
      continue;
    }
    if (i + 1 < n && markdown[i] == '[' && markdown[i + 1] == '[') {
      const size_t start = i + 2;
      const size_t close = markdown.find("]]", start);
      if (close != std::string_view::npos && close > start &&
          close - start <= 256) {
        const std::string_view inner = markdown.substr(start, close - start);
        if (inner.find('\n') == std::string_view::npos &&
            inner.find("[[") == std::string_view::npos) {
          const size_t pipe = inner.find('|');
          const std::string_view before_pipe =
              (pipe == std::string_view::npos) ? inner : inner.substr(0, pipe);
          std::string literal = trim(std::string(before_pipe));
          for (char& c : literal) {
            if (c >= 'A' && c <= 'Z') c = static_cast<char>(c - 'A' + 'a');
          }
          if (!literal.empty() && seen.insert(literal).second) {
            out.push_back(literal);
          }
          const std::string norm = normalize_wikilink_target(inner);
          if (!norm.empty() && seen.insert(norm).second) {
            out.push_back(norm);
          }
          i = close + 2;
          continue;
        }
      }
    }
    ++i;
  }
  return out;
}

void delete_wikilinks_for_source(Database& db, std::string_view source_kind,
                                 std::string_view source_id) {
  Statement del(db,
                "DELETE FROM wikilinks WHERE source_kind = ? AND source_id = ?;");
  del.bind_text_static(1, source_kind);
  del.bind_text_static(2, source_id);
  del.step_done();
}

void sync_wikilinks_for_source(Database& db, std::string_view source_kind,
                               std::string_view source_id,
                               std::optional<std::string_view> source_doc_id,
                               std::string_view markdown) {
  delete_wikilinks_for_source(db, source_kind, source_id);
  const auto targets = extract_wikilink_targets(markdown);
  if (targets.empty()) return;
  Statement ins(
      db,
      "INSERT OR IGNORE INTO wikilinks(source_kind, source_id, source_doc_id, "
      "target_title_norm) VALUES(?, ?, ?, ?);");
  for (const auto& t : targets) {
    ins.reset();
    ins.bind_text_static(1, source_kind);
    ins.bind_text_static(2, source_id);
    if (source_doc_id) ins.bind_text_static(3, *source_doc_id);
    else ins.bind_null(3);
    ins.bind_text_static(4, t);
    ins.step_done();
  }
}

void delete_wikilinks_for_document(Database& db, std::string_view document_id) {
  Statement del(db, "DELETE FROM wikilinks WHERE source_doc_id = ?;");
  del.bind_text_static(1, document_id);
  del.step_done();
}

std::vector<ParsedEmbeddedTask> extract_markdown_tasks(
    std::string_view markdown) {
  std::vector<ParsedEmbeddedTask> tasks;
  char fence_char = '\0';
  int task_index = 0;
  size_t pos = 0;
  const size_t n = markdown.size();

  while (pos < n) {
    size_t eol = markdown.find('\n', pos);
    if (eol == std::string_view::npos) eol = n;
    std::string_view line = markdown.substr(pos, eol - pos);
    if (!line.empty() && line.back() == '\r') line.remove_suffix(1);
    pos = (eol < n) ? (eol + 1) : n;

    size_t i = 0;
    while (i < line.size() && (line[i] == ' ' || line[i] == '\t')) ++i;
    // Allow optional blockquote prefix `> `.
    while (i < line.size() && line[i] == '>') {
      ++i;
      while (i < line.size() && (line[i] == ' ' || line[i] == '\t')) ++i;
    }

    if (i + 2 < line.size() &&
        ((line[i] == '`' && line[i + 1] == '`' && line[i + 2] == '`') ||
         (line[i] == '~' && line[i + 1] == '~' && line[i + 2] == '~'))) {
      if (fence_char == '\0') {
        fence_char = line[i];
      } else if (fence_char == line[i]) {
        fence_char = '\0';
      }
      continue;
    }
    if (fence_char != '\0') continue;

    // Match unordered (`- `, `* `, `+ `) or ordered (`1. `, `1) `) list marker.
    size_t after_marker = std::string_view::npos;
    if (i + 1 < line.size() &&
        (line[i] == '-' || line[i] == '*' || line[i] == '+') &&
        (line[i + 1] == ' ' || line[i + 1] == '\t')) {
      after_marker = i + 2;
    } else if (i < line.size() && std::isdigit(static_cast<unsigned char>(line[i]))) {
      size_t j = i;
      while (j < line.size() && std::isdigit(static_cast<unsigned char>(line[j]))) {
        ++j;
      }
      if (j + 1 < line.size() && (line[j] == '.' || line[j] == ')') &&
          (line[j + 1] == ' ' || line[j + 1] == '\t')) {
        after_marker = j + 2;
      }
    }
    if (after_marker == std::string_view::npos) continue;

    while (after_marker < line.size() &&
           (line[after_marker] == ' ' || line[after_marker] == '\t')) {
      ++after_marker;
    }
    if (after_marker + 3 >= line.size()) continue;
    if (line[after_marker] != '[' || line[after_marker + 2] != ']') continue;
    const char mark = line[after_marker + 1];
    if (mark != ' ' && mark != 'x' && mark != 'X') continue;
    if (line[after_marker + 3] != ' ' && line[after_marker + 3] != '\t') continue;

    // Advance ordinal BEFORE skipping blank checkbox titles so native indices
    // stay 1:1 aligned with Dart's extractIndexedMarkdownTasks/toggleMarkdownTaskAt.
    const int current_idx = task_index++;
    std::string title = trim(std::string(line.substr(after_marker + 4)));
    if (title.empty()) continue;
    if (title.size() > 500) title = truncate_utf8(title, 500);
    tasks.push_back(ParsedEmbeddedTask{current_idx, std::move(title),
                                       mark == 'x' || mark == 'X'});
  }
  return tasks;
}

void delete_embedded_tasks_for_source(Database& db, std::string_view source_kind,
                                      std::string_view source_id) {
  Statement del(
      db, "DELETE FROM embedded_tasks WHERE source_kind = ? AND source_id = ?;");
  del.bind_text_static(1, source_kind);
  del.bind_text_static(2, source_id);
  del.step_done();
}

void sync_embedded_tasks_for_source(Database& db, std::string_view source_kind,
                                    std::string_view source_id,
                                    std::optional<std::string_view> document_id,
                                    std::optional<int> page_index,
                                    std::string_view markdown,
                                    int64_t updated_at) {
  delete_embedded_tasks_for_source(db, source_kind, source_id);
  const auto tasks = extract_markdown_tasks(markdown);
  if (tasks.empty()) return;
  Statement ins(
      db,
      "INSERT INTO embedded_tasks(source_kind, source_id, document_id, "
      "page_index, task_index, title, completed, updated_at) "
      "VALUES(?, ?, ?, ?, ?, ?, ?, ?);");
  for (const auto& t : tasks) {
    ins.reset();
    ins.bind_text_static(1, source_kind);
    ins.bind_text_static(2, source_id);
    if (document_id) ins.bind_text_static(3, *document_id);
    else ins.bind_null(3);
    if (page_index) ins.bind_int(4, *page_index);
    else ins.bind_null(4);
    ins.bind_int(5, t.task_index);
    ins.bind_text_static(6, t.title);
    ins.bind_int(7, t.completed ? 1 : 0);
    ins.bind_int64(8, updated_at);
    ins.step_done();
  }
}

void delete_embedded_tasks_for_document(Database& db,
                                        std::string_view document_id) {
  Statement del(db, "DELETE FROM embedded_tasks WHERE document_id = ?;");
  del.bind_text_static(1, document_id);
  del.step_done();
}

void recreate_search_index(Database& db) {
  db.exec("DROP TABLE IF EXISTS search_fts;");
  db.exec(
      "CREATE VIRTUAL TABLE search_fts USING fts5("
      "entity_kind UNINDEXED, entity_id UNINDEXED, document_id UNINDEXED, "
      "page_index UNINDEXED, content, tokenize = 'trigram');");
  rebuild_all_derived_indexes(db);
}

void rebuild_all_derived_indexes(Database& db) {
  db.exec("DELETE FROM search_fts;");
  if (table_exists(db, "search_fts_map")) {
    db.exec("DELETE FROM search_fts_map;");
  }
  db.exec("DELETE FROM wikilinks;");
  db.exec("DELETE FROM embedded_tasks;");
  rebuild_all_memo_tags(db);

  // 1. Document metadata
  {
    Statement stmt(
        db,
        "SELECT id, title, author, original_title FROM documents "
        "WHERE deleted_at IS NULL;");
    while (stmt.step_row()) {
      const std::string id = stmt.column_text(0);
      std::string text = stmt.column_text(1);
      const std::string author = stmt.column_text(2);
      const std::string orig = stmt.column_text(3);
      if (!author.empty()) {
        text.push_back('\n');
        text.append(author);
      }
      if (!orig.empty() && orig != text) {
        text.push_back('\n');
        text.append(orig);
      }
      upsert_fts_row(db, "doc_meta", id, id, std::nullopt, text);
    }
  }

  // 2. Optional sheet titles (pages.title)
  if (pages_has_title_column(db)) {
    Statement stmt(
        db,
        "SELECT p.id, p.document_id, p.page_index, p.title "
        "FROM pages p JOIN documents d ON d.id = p.document_id "
        "WHERE d.deleted_at IS NULL AND p.deleted_at IS NULL "
        "  AND p.title != '';");
    while (stmt.step_row()) {
      upsert_fts_row(db, "page_title", stmt.column_text(0), stmt.column_text(1),
                     stmt.column_int(2), stmt.column_text(3));
    }
  }

  // 3. Text & attachment elements
  {
    Statement stmt(
        db,
        "SELECT e.id, e.document_id, p.page_index, e.kind, e.plain_text, "
        "e.updated_at FROM elements e "
        "JOIN pages p ON p.id = e.page_id "
        "JOIN documents d ON d.id = e.document_id "
        "WHERE d.deleted_at IS NULL AND p.deleted_at IS NULL "
        "  AND e.deleted_at IS NULL AND e.kind != 'stroke' AND e.plain_text != '';");
    while (stmt.step_row()) {
      const std::string eid = stmt.column_text(0);
      const std::string did = stmt.column_text(1);
      const int idx = stmt.column_int(2);
      const std::string kind = stmt.column_text(3);
      const std::string txt = stmt.column_text(4);
      const int64_t upd = stmt.column_int64(5);
      upsert_fts_row(db, "element_text", eid, did, idx, txt);
      if (kind == "text") {
        sync_wikilinks_for_source(db, "element_text", eid, did, txt);
        sync_embedded_tasks_for_source(db, "element_text", eid, did, idx, txt, upd);
      }
    }
  }

  // 4. Book page texts
  {
    Statement stmt(
        db,
        "SELECT b.document_id, b.page_index, b.text_content "
        "FROM book_page_texts b JOIN documents d ON d.id = b.document_id "
        "WHERE d.deleted_at IS NULL AND d.encrypted = 0 AND b.text_content != '';");
    while (stmt.step_row()) {
      const std::string did = stmt.column_text(0);
      const int idx = stmt.column_int(1);
      const std::string eid = did + ":" + std::to_string(idx);
      upsert_fts_row(db, "book_page", eid, did, idx, stmt.column_text(2));
    }
  }

  // 5. EPUB annotations
  {
    Statement stmt(
        db,
        "SELECT a.id, a.document_id, a.chapter_index, a.quote_exact, a.note_markdown "
        "FROM epub_annotations a JOIN documents d ON d.id = a.document_id "
        "WHERE d.deleted_at IS NULL AND a.deleted_at IS NULL;");
    while (stmt.step_row()) {
      const std::string aid = stmt.column_text(0);
      const std::string did = stmt.column_text(1);
      const int chap = stmt.column_int(2);
      const std::string quote = stmt.column_text(3);
      const std::string note = stmt.column_text(4);
      std::string combined = quote;
      if (!note.empty()) {
        if (!combined.empty()) combined.push_back('\n');
        combined.append(note);
      }
      upsert_fts_row(db, "epub_ann", aid, did, chap, combined);
      if (!note.empty()) {
        sync_wikilinks_for_source(db, "epub_ann", aid, did, note);
      }
    }
  }

  // 6. Memos
  {
    Statement stmt(
        db,
        "SELECT id, basic_markdown, detail_markdown, updated_at FROM memos "
        "WHERE deleted_at IS NULL;");
    while (stmt.step_row()) {
      const std::string mid = stmt.column_text(0);
      const std::string basic = stmt.column_text(1);
      const std::string detail = stmt.column_text(2);
      const int64_t upd = stmt.column_int64(3);
      std::string combined = basic;
      if (!detail.empty()) {
        if (!combined.empty()) combined.push_back('\n');
        combined.append(detail);
      }
      upsert_fts_row(db, "memo", mid, std::nullopt, std::nullopt, combined);
      sync_wikilinks_for_source(db, "memo", mid, std::nullopt, combined);
      sync_embedded_tasks_for_source(db, "memo", mid, std::nullopt, std::nullopt,
                                     combined, upd);
    }
  }

  // 7. Todo items
  {
    Statement stmt(
        db,
        "SELECT id, title, note FROM todo_items WHERE deleted_at IS NULL;");
    while (stmt.step_row()) {
      const std::string tid = stmt.column_text(0);
      std::string combined = stmt.column_text(1);
      const std::string note = stmt.column_text(2);
      if (!note.empty()) {
        combined.push_back('\n');
        combined.append(note);
      }
      upsert_fts_row(db, "todo", tid, std::nullopt, std::nullopt, combined);
    }
  }

  // 8. Outline pages
  if (table_exists(db, "outline_pages")) {
    Statement stmt(
        db,
        "SELECT op.id, op.document_id, op.title, op.content_markdown, "
        "op.updated_at, op.is_template "
        "FROM outline_pages op "
        "JOIN documents d ON d.id = op.document_id "
        "WHERE d.deleted_at IS NULL AND d.trashed_at IS NULL "
        "  AND op.deleted_at IS NULL AND op.trashed_at IS NULL;");
    while (stmt.step_row()) {
      const std::string pid = stmt.column_text(0);
      const std::string did = stmt.column_text(1);
      const std::string title = stmt.column_text(2);
      const std::string md = stmt.column_text(3);
      const int64_t upd = stmt.column_int64(4);
      const bool is_template = stmt.column_int(5) != 0;
      if (is_template) continue;
      std::string combined = title;
      if (!md.empty()) {
        if (!combined.empty()) combined.push_back('\n');
        combined.append(md);
      }
      upsert_fts_row(db, "outline_page", pid, did, std::nullopt, combined);
      if (!md.empty()) {
        sync_wikilinks_for_source(db, "outline_page", pid, did, md);
        sync_embedded_tasks_for_source(db, "outline_page", pid, did,
                                       std::nullopt, md, upd);
      }
    }
  }
}

std::optional<std::string> build_fts5_trigram_query(std::string_view query) {
  std::string filtered;
  filtered.reserve(query.size());
  for (char c : query) {
    if (c != '\0') filtered.push_back(c);
  }
  if (utf8_codepoint_count(filtered) < 3) return std::nullopt;
  std::string out;
  out.reserve(filtered.size() + 4);
  out.push_back('"');
  for (char c : filtered) {
    if (c == '"') {
      out.push_back('"');
      out.push_back('"');
    } else {
      out.push_back(c);
    }
  }
  out.push_back('"');
  return out;
}

}  // namespace meowo
