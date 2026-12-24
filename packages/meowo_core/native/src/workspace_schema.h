#pragma once

#include "common/sqlite.h"
#include "common/sync_clock.h"

#include <cstdint>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace meowo {

// Schema v5 = unified vNext single-database + content-addressed blob store +
// FTS5 + HLC sync architecture + Outline Wiki Notebook (outline_pages).
// Automatically and losslessly migrates existing schema v4 databases on open.
constexpr int kWorkspaceSchemaV4 = 4;
constexpr int kWorkspaceSchemaVNext = 5;

// Applies the full vNext DDL on a newly created workspace.sqlite database
// and initializes local_meta (device_id, hlc_last, next_local_seq, etc.).
void create_workspace_vnext_schema(Database& db);

// Validates that an existing workspace.sqlite matches vNext schema v4 or v5.
bool validate_workspace_v4_schema(Database& db);
bool validate_workspace_vnext_schema(Database& db);

// Atomically migrates a valid writable schema v4 database to schema v5.
// Caller must set `PRAGMA foreign_keys = OFF;` before calling; this function
// re-enables foreign_keys and validates `PRAGMA foreign_key_check;` afterwards.
void migrate_workspace_v4_to_v5(Database& db);

// Returns true if the `pages` table includes the additive `title` column.
bool pages_has_title_column(Database& db);

// Ensures additive vNext columns (e.g. `pages.title`) exist on a writable DB
// without bumping kWorkspaceSchemaVNext or breaking older v4 DBs / backups.
void ensure_workspace_vnext_additive_columns(Database& db);

// Loads or initializes device_id, HlcClock, and next_local_seq from local_meta.
struct SyncMetaState {
  std::string device_id;
  HlcClock hlc;
  int64_t next_local_seq = 1;

  SyncMetaState() : hlc("local") {}
};

SyncMetaState load_sync_meta(Database& db, bool read_only);

// Allocates a monotonic (hlc, local_seq) pair and persists counters inside the
// active transaction.
struct SyncStamp {
  std::string hlc;
  int64_t local_seq = 0;
};
SyncStamp next_sync_stamp(Database& db, SyncMetaState& state, int64_t ts_ms);

// ---------------------------------------------------------------------------
// Derived Local Index Maintenance (search_fts, wikilinks, embedded_tasks)
// All purely local and rebuildable; never synced directly.
// ---------------------------------------------------------------------------

void upsert_fts_row(Database& db, std::string_view entity_kind,
                    std::string_view entity_id,
                    std::optional<std::string_view> document_id,
                    std::optional<int> page_index,
                    std::string_view content);

void delete_fts_row(Database& db, std::string_view entity_kind,
                    std::string_view entity_id);

void delete_fts_for_document(Database& db, std::string_view document_id);

// Normalizes a [[target#pN|alias]] wikilink target into its lowercase document
// title key (preserving literal '#' inside titles like `C#`).
std::string normalize_wikilink_target(std::string_view raw);

// Extracts normalized lowercase [[target]] wikilinks (skipping code blocks).
std::vector<std::string> extract_wikilink_targets(std::string_view markdown);

void sync_wikilinks_for_source(Database& db, std::string_view source_kind,
                               std::string_view source_id,
                               std::optional<std::string_view> source_doc_id,
                               std::string_view markdown);

void delete_wikilinks_for_source(Database& db, std::string_view source_kind,
                                 std::string_view source_id);

void delete_wikilinks_for_document(Database& db, std::string_view document_id);

struct ParsedEmbeddedTask {
  int task_index = 0;
  std::string title;
  bool completed = false;
};

// Extracts Markdown checkboxes (`- [ ] ...`, `- [x] ...`, `* [ ] ...`, `1. [ ] ...`)
// outside fenced code blocks.
std::vector<ParsedEmbeddedTask> extract_markdown_tasks(std::string_view markdown);

void sync_embedded_tasks_for_source(Database& db, std::string_view source_kind,
                                    std::string_view source_id,
                                    std::optional<std::string_view> document_id,
                                    std::optional<int> page_index,
                                    std::string_view markdown,
                                    int64_t updated_at);

void delete_embedded_tasks_for_source(Database& db, std::string_view source_kind,
                                      std::string_view source_id);

void delete_embedded_tasks_for_document(Database& db,
                                        std::string_view document_id);

// Rebuilds all derived local indexes (search_fts, wikilinks, embedded_tasks)
// from authoritative rows inside the active transaction.
void rebuild_all_derived_indexes(Database& db);

// Drops and recreates the derived FTS5 table, then repopulates it (repair).
void recreate_search_index(Database& db);

// Synchronizes `outline_page_blobs` references for one outline page from its
// Markdown body (`meowo-blob://<64hex>`) and optional `coverJson`.
void sync_outline_page_blobs(Database& db, const std::string& page_id,
                             const std::string& doc_id,
                             const std::string& markdown,
                             const std::optional<std::string>& cover_json);

// Updates `documents.page_count` to match active non-template outline pages.
void recompute_outline_doc_page_count(Database& db, const std::string& doc_id);

// Counts words / CJK units and produces a plain-text excerpt for outline pages.
int count_outline_words(std::string_view markdown);
std::string make_outline_excerpt(std::string_view markdown);

// Escapes a user query into a safe FTS5 trigram MATCH expression, or returns
// std::nullopt if the query is too short (< 3 UTF-8 codepoints) for trigram
// indexing (callers fall back to LIKE/substring match).
std::optional<std::string> build_fts5_trigram_query(std::string_view query);

}  // namespace meowo
