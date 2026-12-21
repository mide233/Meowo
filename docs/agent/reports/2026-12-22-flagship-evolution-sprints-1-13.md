# Meowo Flagship Evolution Delivery Report (Sprints 1–13)

- **Date**: 2026-12-22
- **Branch**: `feat/flagship-evolution` (local commits only — not pushed or published)
- **Schema**: Document & Workspace **Schema v3** (automatic transactional v2 → v3 migration; backward-compatible read-only v2 `.meowo` support)
- **Native Core & App Verification**:
  - C++23 Linux & Android `arm64-v8a`: **0 compiler warnings**
  - C++ GTests (`meowo_core_tests`): **153 / 153 PASS**
  - `flutter analyze`: **0 issues**
  - Flutter automated test suite: **641 / 641 PASS**
  - Android `arm64-v8a` Release APK size: **35.7 MB** (`< 50 MB` target)
  - Live real-device visual & Logcat verification on **Google Pixel 3 XL (`8AFY0K01A`, Android 15 / API 35, Impeller OpenGLES)**: cold start **440–574 ms**, **0** FATAL/ANR/FlutterError/Exception entries.

---

## 1. Sprint-by-Sprint Delivery Summary

| Sprint | Key Capabilities Shipped |
| :--- | :--- |
| **Sprint 1** | Variable-width ribbon ink engine (`ink_ribbon.dart`), multiply highlighter, velocity-pressure curve fix, Infinite Canvas P0 fix, async search & per-asset thumbnails |
| **Sprint 2** | Zero-FBO Reading Themes (`Paper`/`Sepia`/`Mint`/`Dark`), 4-color PDF highlight bar, continuous scroll gesture parity, 4-tab Study Inspector |
| **Sprint 3** | `Reader ↔ Memo ↔ Todo` deep-linking (`source_ref_json`), Flomo `#tag` extraction/filtering, upward memo pagination, unified All-Workspace Search |
| **Sprint 4** | O(1) incremental GPU ink backing blit, Zoom Window picture cache, Arrow/Triangle QuickShape, floating selection pill, Todo reorder/recurrence/My Day Suggestions |
| **Sprint 5** | Pure-Dart 2D LaTeX Box Layout (`math_box_painter.dart`), 1-tap interactive canvas checkboxes, Paper Studio 4 tones, multi-select bulk page manager |
| **Sprint 6** | Direct on-canvas inline Markdown editing, universal free-angle element rotation, text side-reflow handles, 120Hz QuickShape hold-drag refinement, unified `MeowoRichMarkdownView`, Memo Quick-Sketch pad |
| **Sprint 7** | Offline SM-2 Spaced-Repetition Flashcards + 12-week Study Activity Heatmap, 1-tap Make Flashcard, Smart PDF Auto-Crop, Visual Miniature Paper Template Gallery |
| **Sprint 8** | GoodNotes-style Study Tape (`BrushKind.tape`), 120Hz Glowing Laser Pointer (`EditorTool.laser`), global Pomodoro Focus Timer, Memo Daily Rediscover card |
| **Sprint 9** | WYSIWYG PDF tape/marker/pencil export, Dark-Surface Auto-Ink, `Ctrl+K` Command Palette (non-trashed docs + memos + todos), RFC-4180 LaTeX-safe Anki TSV I/O, Shift-Snap shapes |
| **Sprint 10** | WYSIWYG quadratic-to-cubic PDF Bezier strokes & variable-width calligraphy/chisel vector ribbons + `StudyTapeExportMode` (`Covered`/`Revealed`/`Hidden`), Adaptive 2-Page Book Spread (`ReaderLayout.spread`) + `ReadingPaceTracker` live ETA, Reusable Vector Stamps (`stamp_library.dart`, 10 built-in + `editor.customStamps`) |
| **Sprint 11** | Bidirectional Knowledge Backlinks Inspector (`list_document_backlinks` C++ read-only op + 5th Study Inspector tab), Geometric Highlight & Study-Tape Text Harvest + Readwise Markdown export & 1-tap Cloze Flashcard Harvest, 120Hz Magnetic Alignment Snap Guides & 45° Angle Detent HUD |
| **Sprint 12** | Tactile Precision Straightedge / Virtual Ruler (`canvas_ruler.dart`, mm/cm ticks, 15°/45° detents, upright flipped angle/cm HUD, magnetic edge lock, QuickShape isolation, Hand-tool drag), 5-category STEM LaTeX `MathComposerBar` + live CJK/Latin word & reading-time stats + heading quick-jump, `get_workspace_health` / async `optimize_workspace` + pure-vector 0 KB Notebook Cover Studio (`cover.<docId>`) |
| **Sprint 13** | Atomic Streaming Local Vault Backup & Verified Restore (`.meowo-vault` v1: SQLite Online Backup API + IEEE CRC32 + read-only-safe export/inspect + pre-restore safety archive & tracked rollback + `WorkspaceController.restoreFromBackup` with `_workspaceEpoch` cache invalidation & `NativeRenderWorker` reset), `MathComposerBar` + live word stats wired into `MemoDetailScreen` |

---

## 2. Native Protocol & `.meowo-vault` v1 Contract Additions

### New C++ JSON Operations (`packages/meowo_core/native/src/`)
- **Read-only (`kAllowedWhenReadOnly`, safe on read-only workspaces and outside `_workerWriteOps`)**:
  - `list_todo_lists`, `list_todo_items`, `list_memos`, `list_memo_tags`, `get_memo`
  - `list_flashcards`, `get_study_heatmap`, `list_document_backlinks`
  - `get_workspace_health`: deferred read transaction (`BEGIN`/`COMMIT`) + `PRAGMA quick_check(10)`, catalog/WAL/books/notes byte sizes, symlink-safe orphan `.meowo` detection.
  - `export_workspace_backup`: `{targetPath, overwrite?}` → `{path, size, documentCount, entryCount}`. Rejects self-targeting paths inside `root_`; uses SQLite Online Backup API (`sqlite3_backup_*`) with `open_readonly_immutable` when read-only without sidecars; creates `0600` exclusive temp archive (`O_CREAT|O_EXCL|O_NOFOLLOW`) outside `root_` and publishes atomically via `publish_temp_file`.
  - `inspect_workspace_backup`: `{sourcePath}` → `{valid, version, schemaVersion, createdAtMs, documentCount, totalBytes, entries, error}`. Streams and checks magic, version, safe entry names, SQLite 16-byte header on `workspace.sqlite`, overflow-free payload bounds, per-entry CRC32, and manifest footer CRC32.
- **Writable (`require_writable()`)**:
  - `create_todo_list`, `update_todo_list`, `delete_todo_list`, `create_todo_item`, `update_todo_item`, `delete_todo_item`, `reorder_todo_items`
  - `create_memo`, `update_memo`, `delete_memo`, `promote_memo_to_note`
  - `create_flashcard`, `update_flashcard`, `delete_flashcard`, `review_flashcard`
  - `optimize_workspace` (in `_workerWriteOps`, runs async): `PRAGMA wal_checkpoint(TRUNCATE)` (reporting `busy` status) + `PRAGMA optimize`.
  - `restore_workspace_backup`: `{sourcePath}` → `{restored, documentCount, schemaVersion, archivePath}`. Rejects paths inside `root_`; extracts to `.restore-staging-<id>`, verifies CRC32 + `PRAGMA quick_check(10)` + `probe_workspace_db` **before** closing `db_`; checkpoints and preserves live workspace (`workspace.sqlite`, `-wal`, `-shm`, `documents/`) in `archive/pre-restore-<ts>-<id>/`; swaps staged files with tracked move flags and full rollback restoration on any error.

### `.meowo-vault` v1 Binary Container Layout
- **32-byte Header (LE)**: `"MWVTV001"` (8 B) | `version=1` (u32) | `schema_version` (u32) | `created_at_ms` (i64) | `entry_count` (u32, `1..100000`) | `reserved=0` (u32).
- **Repeated Entries**: `kind` (`1=catalog`, `2=document`) | `name_len` (u16, `1..256`) | UTF-8 `name` (strictly `"workspace.sqlite"` or `"<safe_id>.meowo"`, zero path traversal) | `payload_size` (u64, ≤ 2 GiB) | `payload_crc32` (u32 IEEE 802.3) | streamed `payload` (1 MiB chunks).
- **16-byte Footer (LE)**: `"MWVTEND1"` (8 B) | `entry_count_echo` (u32) | `manifest_crc32` (u32 over header + all entry headers/CRCs).

---

## 3. Honesty & Remaining Boundaries
- Real-device visual/functional verification was performed on **Google Pixel 3 XL (Android 15 / API 35, arm64-v8a)**; other OEMs/Android versions and physical Windows x64 hosts were not tested in this loop.
- All commits remain local on `feat/flagship-evolution`; nothing has been pushed or published.
