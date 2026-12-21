#pragma once

#include "book_session_cache.h"
#include "common/platform_fs.h"
#include "common/sqlite.h"
#include "common/util.h"

#include <cstdint>
#include <filesystem>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <unordered_set>
#include <vector>

namespace meowo {

// Owns one open library. All catalog writes go through this class; document
// contents live in documents/<id>.meowo and are accessed by document_store.
class Workspace {
 public:
  Workspace(std::filesystem::path root, bool take_lock);
  ~Workspace();
  Workspace(const Workspace&) = delete;
  Workspace& operator=(const Workspace&) = delete;

  json invoke(const json& request);
  json info();

  // Binary fast-path APIs (serialized under invoke_mutex_).
  RgbaRenderResult render_book_page_rgba(const std::string& document_id,
                                         int32_t page_index,
                                         double scale,
                                         int32_t clip_x,
                                         int32_t clip_y,
                                         int32_t clip_w,
                                         int32_t clip_h);
  std::vector<uint8_t> get_page_packed(const json& request);
  json save_document_packed(const uint8_t* payload, size_t payload_size);

 private:
  enum class ProbeStatus { kValid, kInvalidFormat, kUnavailable };
  struct ProbeResult {
    ProbeStatus status = ProbeStatus::kUnavailable;
    std::string message;
  };

  std::filesystem::path root_;
  std::filesystem::path workspace_path_;
  bool read_only_ = false;
  bool has_todo_memo_tables_ = false;
  bool has_todo_source_ref_column_ = false;
  bool has_memo_source_ref_column_ = false;
  bool has_recurrence_column_ = false;
  bool has_memo_tags_table_ = false;
  bool has_flashcards_table_ = false;
  bool has_fsrs_columns_ = false;
  bool has_study_activity_table_ = false;
  AdvisoryFileLock lock_;
  std::unique_ptr<Database> db_;
  std::unique_ptr<BookSessionCache> book_sessions_;
  std::optional<std::string> legacy_backup_;
  std::mutex invoke_mutex_;

  // Lifecycle / storage helpers.
  void acquire_lock();
  ProbeResult probe_workspace_db(const std::filesystem::path& path) const;
  void archive_legacy_workspace();
  void open_readonly_workspace_db();
  void open_or_create_workspace_db(bool fresh, bool take_lock);
  void migrate_workspace_v2_to_v3();
  void detect_or_upgrade_todo_memo_extensions(bool allow_write);
  void sync_memo_tags_in_tx(const std::string& memo_id,
                            const std::string& basic_md,
                            const std::string& detail_md,
                            bool force = false);
  void reconcile_catalog();
  void cleanup_import_artifacts();
  void require_writable() const;
  void require_todo_memo_tables() const;
  std::unordered_set<std::string> memo_referenced_asset_ids(
      const std::string& document_id) const;
  std::filesystem::path documents_dir() const { return root_ / "documents"; }
  std::filesystem::path document_path(const std::string& id) const;
  std::filesystem::path import_dir() const { return root_ / ".import"; }

  // Catalog helpers.
  json summary_from_statement(Statement& stmt) const;
  void write_catalog_from_header(const std::string& id, const json& header,
                                 const std::string& search_text, bool allow_insert);
  void sync_document_catalog(const std::string& id);
  std::optional<json> load_document_for_catalog(const std::string& id,
                                                bool read_only) const;
  bool remove_document_files_checked(const std::string& id, std::string& message) const;
  bool document_exists_in_catalog(const std::string& id) const;
  std::string document_file_name(const std::string& id) const { return id + ".meowo"; }
  bool find_folder(const std::string& id) const;
  int folder_depth(const std::string& id) const;

  // Library ops.
  json list_documents(const json& request);
  json search(const json& request);
  json create_document(const json& request);
  json open_document(const json& request);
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

  // Asset ops.
  json add_asset_file(const json& request);
  json extract_asset(const json& request);
  json asset_info(const json& request);
  json list_assets(const json& request);
  json delete_asset(const json& request);
  json export_document(const json& request);
  json import_document(const json& request);
  json export_markdown(const json& request);

  // Book / PDF ops (implemented in book_ops.cpp).
  json probe_book(const json& request);
  json import_book(const json& request);
  json import_markdown(const json& request);
  json render_book_pages_svg(const json& request);
  json export_pdf(const json& request);
  json get_book_reader_info(const json& request);
  json get_book_page_reader_data(const json& request);
  json search_book_text(const json& request);
  json get_epub_reflow_page(const json& request);
  json evict_book_session(const json& request);

  // Todo & Memo ops (implemented in todo_memo_ops.cpp).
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

  // Flashcards & Study Activity ops (implemented in flashcard_ops.cpp).
  json list_flashcards(const json& request);
  json create_flashcard(const json& request);
  json update_flashcard(const json& request);
  json delete_flashcard(const json& request);
  json review_flashcard(const json& request);
  json get_study_heatmap(const json& request);
  json import_apkg(const json& request);
  json export_apkg(const json& request);
  json list_document_backlinks(const json& request);
  json get_knowledge_graph(const json& request);
  json get_workspace_health();
  json optimize_workspace();
  json export_workspace_backup(const json& request);
  json inspect_workspace_backup(const json& request);
  json restore_workspace_backup(const json& request);

  friend struct BookOpsAccess;
};

}  // namespace meowo
