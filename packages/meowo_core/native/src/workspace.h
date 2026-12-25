#pragma once

#include "blob_store.h"
#include "book_session_cache.h"
#include "common/platform_fs.h"
#include "common/sqlite.h"
#include "common/util.h"
#include "workspace_schema.h"

#include <cstdint>
#include <filesystem>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <unordered_map>
#include <vector>

namespace meowo {

// Owns one open Meowo library (vNext unified architecture):
//   <root>/workspace.sqlite (+ -wal / -shm)  -- single ACID SQLite DB
//   <root>/.meowo.lock                       -- process-level exclusive lock
//   <root>/blobs/<sha256[0..1]>/<sha256>     -- immutable content-addressed blobs
//   <root>/tmp/                              -- workspace scratch dir
//   <root>/backups/                          -- rolling pre-restore backups (keep 3)
class Workspace {
 public:
  Workspace(std::filesystem::path root, bool take_lock, bool force_read_only = false);
  ~Workspace();
  Workspace(const Workspace&) = delete;
  Workspace& operator=(const Workspace&) = delete;

  json invoke(const json& request);
  json info();

  // Binary fast-path APIs.
  // render_book_page_rgba uses BookSessionCache's own mutex and only touches
  // catalog_mutex_ on session cache miss (never blocks stroke saves!).
  RgbaRenderResult render_book_page_rgba(const std::string& document_id,
                                         int32_t page_index,
                                         double scale,
                                         int32_t clip_x,
                                         int32_t clip_y,
                                         int32_t clip_w,
                                         int32_t clip_h);
  RgbaRenderResult render_epub_reflow_rgba(const std::string& document_id,
                                           int32_t page_index,
                                           double width,
                                           double height,
                                           double font_size,
                                           double scale);
  std::vector<uint8_t> get_page_packed(const json& request);
  json save_document_packed(const uint8_t* payload, size_t payload_size);

 private:
  enum class ProbeStatus { kValid, kInvalidFormat, kUnavailable };
  struct ProbeResult {
    ProbeStatus status = ProbeStatus::kUnavailable;
    std::string message;
  };

  struct BookSourceMeta {
    std::filesystem::path blob_path;
    std::string sha256;
    std::string format;
    std::string source_name;
    std::string title;
    std::string author;
    bool encrypted = false;
    int page_count = 0;
    std::string password;
  };

  std::filesystem::path root_;
  std::filesystem::path workspace_path_;
  bool read_only_ = false;
  AdvisoryFileLock lock_;
  BlobStore blobs_;
  SyncMetaState sync_;
  std::unique_ptr<Database> db_;
  std::unique_ptr<BookSessionCache> book_sessions_;
  std::mutex catalog_mutex_;
  std::unordered_map<std::string, std::string> session_passwords_;

  // Lifecycle / storage helpers.
  void acquire_lock();
  ProbeResult probe_workspace_db(const std::filesystem::path& path) const;
  void open_readonly_workspace_db();
  void open_or_create_workspace_db(bool fresh, bool take_lock);
  void require_writable() const;
  std::filesystem::path backups_dir() const { return root_ / "backups"; }

  // Catalog & metadata helpers.
  json summary_from_statement(Statement& stmt) const;
  bool document_exists(const std::string& id) const;
  bool find_folder(const std::string& id) const;
  int folder_depth(const std::string& id) const;
  BookSourceMeta resolve_book_source_locked(const std::string& document_id);

  // Library ops (workspace.cpp).
  json workspace_bootstrap(const json& request);
  json list_documents(const json& request);
  json search(const json& request);
  json create_document(const json& request);
  json open_document(const json& request);
  json touch_document_opened(const json& request);
  json get_page(const json& request);
  json save_document(const json& request);
  json rename_document(const json& request);
  json toggle_favorite(const json& request);
  json move_document(const json& request);
  json delete_document(const json& request);
  json restore_document(const json& request);
  json purge_document(const json& request);
  json bulk_document_action(const json& request);
  json bulk_purge_documents(const json& request);
  json empty_trash();
  json list_folders();
  json create_folder(const json& request);
  json rename_folder(const json& request);
  json delete_folder(const json& request);
  json get_setting(const json& request);
  json list_settings(const json& request);
  json set_setting(const json& request);
  json statistics();

  // First-class bookmark, reading progress & cover ops (workspace.cpp).
  json list_bookmarks(const json& request);
  json upsert_bookmark(const json& request);
  json delete_bookmark(const json& request);
  json get_reading_progress(const json& request);
  json set_reading_progress(const json& request);
  json set_document_cover(const json& request);

  // Blob / asset & package ops (workspace.cpp).
  json add_asset_file(const json& request);
  json extract_asset(const json& request);
  json asset_info(const json& request);
  json list_assets(const json& request);
  json delete_asset(const json& request);
  json export_document(const json& request);
  json import_document(const json& request);
  json export_markdown(const json& request);
  json gc_blobs(const json& request);
  json evict_blobs_lru(const json& request);

  // Book / PDF / EPUB ops (book_ops.cpp).
  json probe_book(const json& request);
  json import_book(const json& request);
  json import_markdown(const json& request);
  json export_original_book(const json& request);
  json export_pdf(const json& request);
  json get_book_reader_info(const json& request);
  json get_book_page_reader_data(const json& request);
  json search_book_text(const json& request);
  json get_epub_reflow_page(const json& request);
  json evict_book_session(const json& request);
  json unlock_book_session(const json& request);
  json index_book_pages_step(const json& request);
  json get_book_index_status(const json& request);
  json list_epub_annotations(const json& request);
  json upsert_epub_annotation(const json& request);
  json delete_epub_annotation(const json& request);
  json bake_epub_to_pdf(const json& request);

  // Todo, Memo, Backlinks & Embedded Tasks ops (todo_memo_ops.cpp).
  json list_todo_lists();
  json create_todo_list(const json& request);
  json update_todo_list(const json& request);
  json delete_todo_list(const json& request);
  json list_todo_items(const json& request);
  json create_todo_item(const json& request);
  json update_todo_item(const json& request);
  json delete_todo_item(const json& request);
  json reorder_todo_items(const json& request);
  json list_memos(const json& request);
  json list_memo_tags();
  json get_memo(const json& request);
  json create_memo(const json& request);
  json update_memo(const json& request);
  json delete_memo(const json& request);
  json promote_memo_to_note(const json& request);
  json list_document_backlinks(const json& request);
  json harvest_embedded_tasks(const json& request);

  // Outline Wiki Notebook ops (outline_ops.cpp).
  json list_outline_pages(const json& request);
  json get_outline_page(const json& request);
  json create_outline_page(const json& request);
  json update_outline_page(const json& request);
  json move_outline_page(const json& request);
  json duplicate_outline_page(const json& request);
  json trash_outline_page(const json& request);
  json restore_outline_page(const json& request);
  json purge_outline_page(const json& request);
  json archive_outline_page(const json& request);
  json search_outline_pages(const json& request);
  json export_outline_markdown_tree(const json& request);
  json import_outline_markdown_tree(const json& request);

  // Workspace maintenance & vault backup ops (workspace.cpp).
  json publish_temp_file_op(const json& request);
  json get_workspace_health();
  json optimize_workspace();
  json export_workspace_backup(const json& request);
  json inspect_workspace_backup(const json& request);
  json restore_workspace_backup(const json& request);

  // Sync engine ops (sync_engine.cpp).
  json sync_pack_delta(const json& request);
  json sync_apply_delta(const json& request);
  json sync_status();

  friend struct BookOpsAccess;
};

}  // namespace meowo
