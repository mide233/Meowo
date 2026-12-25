# Meowo 存储与容器格式规范（Storage vNext / Schema v5）

> 版本：`1.0.0-alpha.27`（分支 `feat/outline-notebook`）。仅记录当前代码已实现的磁盘布局、Schema v5（自动无损迁移 v4）、二进制笔画与容器格式；源码：`packages/meowo_core/native/src/workspace_schema.cpp`、`outline_ops.cpp`、`blob_store.h/.cpp`、`document_store.cpp`、`package_io.cpp`、`vault_backup.cpp`、`sync_engine.cpp`。

## 1. 磁盘布局与 SQLite 配置

```text
<workspace_root>/
├── workspace.sqlite          # 单一 ACID SQLite 数据库（Schema v5）
├── workspace.sqlite-wal/shm  # WAL 日志与共享内存索引（运行时）
├── .meowo.lock               # 进程级排他建议锁（AdvisoryFileLock）
├── blobs/<sha256[0..1]>/<sha256>  # 内容寻址不可变文件（64 位小写 hex）
├── tmp/                      # 临时目录（可写打开时清理孤儿文件）
└── backups/pre-restore-<ms>-<uuidv7>.meowo-vault  # 恢复前自动快照（最多保留 3 份）
```

- **SQLite 头标识**：`PRAGMA application_id = 0x4D454F57`（`"MEOW"`），`PRAGMA user_version = 5`。
- **可写 PRAGMA**：`foreign_keys=ON`、`journal_mode=WAL`、`synchronous=NORMAL`、`temp_store=MEMORY`、`cache_size=-16000`（~16 MiB）、`mmap_size=67108864`（64 MiB）。
- **只读模式**：锁竞争、只读文件系统或 `acquire_lock < 0` 强制只读时以只读打开并设 `PRAGMA query_only=ON`（仅当无 `-wal`/`-shm`/`-journal` 侧文件且非锁冲突失败时回退 `immutable=1`），不写旁文件、不清理 `tmp/`。
- **Schema v4 → v5 自动无损迁移**：可写打开有效 v4 数据库时自动事务执行 `migrate_workspace_v4_to_v5`（扩展 `documents.kind` 增加 `'outline'`、新增 `outline_pages` 与 `outline_page_blobs`、重建 `wikilinks`/`embedded_tasks` CHECK 约束并校验外键），只读打开同时兼容 v4 与 v5；更旧库（v1–v3）仍拒绝并交由启动错误页处理。

## 2. Schema v5 表结构（共 23 张表）

### 2.1 本地元数据与内容寻址 Blob（2）

| 表名 | 列（主键加粗） | 约束与关键索引 |
|---|---|---|
| `local_meta` | **`key`** TEXT, `value` TEXT | 仅本地不同步；初始化 `device_id`, `hlc_last`, `next_local_seq`, `e2ee_mode` (`"plain"`), `schema_created_at` |
| `blobs` | **`sha256`**, `size`, `mime`, `kind`, `local_state`, `remote_synced`, `pinned`, `last_accessed_at`, `created_at` | `size>=0`; `kind IN ('book_pdf','book_epub','image','audio','attachment')`; `local_state IN ('local','remote','evicted')`; `blobs_evict_idx` |

### 2.2 文件夹、文档、页面、图层与元素（5）

| 表名 | 列（主键加粗） | 约束与关键索引 |
|---|---|---|
| `folders` | **`id`**, `name`, `parent_id` FK(SET NULL), `created_at`, `updated_at`, `hlc`, `local_seq`, `deleted_at` | `folders_sync_idx(local_seq)` |
| `documents` | **`id`**, `title`, `kind`, `folder_id` FK(SET NULL), `favorite`, `trashed_at`, `last_opened_at`, `created_at`, `updated_at`, `paper_json`, `brushes_json`, `cover_json`, `book_format`, `source_blob` FK→blobs(RESTRICT), `source_name`, `author`, `original_title`, `encrypted`, `page_count`, `outline_json`, `page_labels_json`, `hlc`, `local_seq`, `deleted_at` | `kind IN ('paged','infinite','book','outline')`; `book_format IS NULL OR IN ('pdf','epub')`; 索引 `docs_active_updated_idx`, `docs_folder_idx`, `docs_favorite_idx`, `docs_source_blob_idx`, `docs_sync_idx` |
| `pages` | **`id`**, `document_id` FK(CASCADE), `sort_key`, `page_index`, `width` REAL, `height` REAL, `background`, `is_note_page`, `source_index`, `margin_json`, `title` (加性列，默认 `''`), `updated_at`, `hlc`, `local_seq`, `deleted_at` | `ensure_workspace_vnext_additive_columns` 兼容无 `title` 的早期 v4 库；页面正文列已彻底移除；索引 `pages_doc_order_idx`, `pages_doc_sort_idx`, `pages_sync_idx` |
| `layers` | **`id`**, `page_id` FK(CASCADE), `document_id` FK(CASCADE), `sort_key`, `layer_index`, `name`, `visible`, `locked`, `opacity` REAL, `updated_at`, `hlc`, `local_seq`, `deleted_at` | `layers_page_idx`, `layers_sync_idx` |
| `elements` | **`id`**, `layer_id` FK(CASCADE), `page_id` FK(CASCADE), `document_id` FK(CASCADE), `sort_key`, `element_index`, `kind`, `data_json`, `points_blob` BLOB, `blob_sha256` FK→blobs(RESTRICT), `plain_text`, `updated_at`, `hlc`, `local_seq`, `deleted_at` | `kind IN ('stroke','text','image','attachment')`; 索引 `elements_layer_idx`, `elements_layer_active_idx`, `elements_doc_page_active_idx`, `elements_non_stroke_idx`, `elements_blob_idx`, `elements_sync_idx` |

### 2.3 书签、阅读进度与 EPUB 标注（3）

| 表名 | 列（主键加粗） | 约束与关键索引 |
|---|---|---|
| `bookmarks` | **`id`**, `document_id` FK(CASCADE), `page_id` FK(CASCADE), `anchor_json`, `label`, `created_at`, `updated_at`, `hlc`, `local_seq`, `deleted_at` | `bookmarks_doc_idx`, `bookmarks_sync_idx` |
| `reading_progress` | **`document_id`** FK(CASCADE), `page_index`, `anchor_json`, `scroll_offset` REAL, `zoom` REAL, `updated_at`, `hlc`, `local_seq` | `reading_progress_sync_idx` |
| `epub_annotations` | **`id`**, `document_id` FK(CASCADE), `chapter_index`, `start_offset`, `end_offset`, `quote_prefix`, `quote_exact`, `quote_suffix`, `color`, `style`, `note_markdown`, `created_at`, `updated_at`, `hlc`, `local_seq`, `deleted_at` | `style IN ('highlight','underline')`; `epub_ann_doc_chap_idx`, `epub_ann_sync_idx` |

### 2.4 Todo、Memo 与全局设置（6）

| 表名 | 列（主键加粗） | 约束与关键索引 |
|---|---|---|
| `todo_lists` | **`id`**, `name`, `color`, `icon`, `sort_key`, `sort_order`, `created_at`, `updated_at`, `hlc`, `local_seq`, `deleted_at` | — |
| `todo_items` | **`id`**, `list_id` FK(SET NULL), `title`, `completed`, `completed_at`, `important`, `my_day_date`, `due_date`, `note`, `steps_json`, `source_doc_id` FK(SET NULL), `source_ref_json`, `recurrence_json`, `sort_key`, `sort_order`, `created_at`, `updated_at`, `hlc`, `local_seq`, `deleted_at` | `todo_items_smart_idx`, `todo_items_source_idx`, `todo_items_sync_idx` |
| `memos` | **`id`**, `basic_markdown`, `detail_markdown`, `source_doc_id` FK(SET NULL), `source_ref_json`, `pinned`, `created_at`, `updated_at`, `hlc`, `local_seq`, `deleted_at` | `memos_timeline_idx`, `memos_created_desc_idx`, `memos_source_idx`, `memos_sync_idx` |
| `memo_attachments` | **`id`**, `memo_id` FK(CASCADE), `slot`, `sort_order`, `blob_sha256` FK→blobs(RESTRICT), `name`, `mime`, `size`, `is_image` | `slot IN ('basic','detail')`; `memo_att_memo_idx`, `memo_att_blob_idx` |
| `memo_tags` | (**`memo_id`** FK(CASCADE), **`tag`**) | `memo_tags_tag_idx(tag, memo_id)` |
| `settings` | **`key`**, `value`, `syncable` (默认 1), `updated_at`, `hlc`, `local_seq` | — |

### 2.4b Outline 大纲笔记本（2）

| 表名 | 列（主键加粗） | 约束与关键索引 |
|---|---|---|
| `outline_pages` | **`id`**, `document_id` FK(CASCADE), `parent_id` FK(SET NULL), `sort_key`, `title`, `icon`, `cover_json`, `content_markdown`, `pinned`, `is_template`, `archived_at`, `trashed_at`, `created_at`, `updated_at`, `hlc`, `local_seq`, `deleted_at`, `word_count` (加性列，默认 `-1`), `excerpt` (加性列，默认 `''`) | `outline_pages_doc_tree_idx`, `outline_pages_doc_parent_idx`, `outline_pages_sync_idx` |
| `outline_page_blobs` | (**`page_id`** FK→outline_pages(CASCADE), **`blob_sha256`** FK→blobs(RESTRICT), **`kind`**), `document_id` | `kind IN ('image','attachment','cover')`; `outline_page_blobs_doc_idx`, `outline_page_blobs_blob_idx` |

### 2.5 本地可重建派生索引（5，不同步）

| 表名 | 结构与规则 |
|---|---|
| `book_page_texts` | (**`document_id`**, **`page_index`**), `text_content` — 书籍已提取页文本 |
| `book_index_jobs` | **`document_id`**, `total_pages`, `indexed_pages`, `status` (`pending\|running\|done\|skipped_encrypted\|failed`), `updated_at` |
| `search_fts` | `FTS5` 虚表：`entity_kind`, `entity_id`, `document_id`, `page_index`（均 `UNINDEXED`）+ `content`，`tokenize='trigram'`。查询 `<3` UTF-8 码点回退 `LIKE`；损坏可由 `recreate_search_index` 重建 |
| `search_fts_map` | 索引侧表：`(entity_kind, entity_id)` 主键 → `(document_id, fts_rowid)` + `search_fts_map_doc_idx`，把 FTS5 删除/更新从全表扫描降为 `O(log N)` 按 `rowid` 定位；可写打开既有 v5 库时自动创建并回填（只读打开不要求存在） |
| `wikilinks` | (**`source_kind`**, **`source_id`**, **`target_title_norm`**), `source_doc_id`；`source_kind IN ('element_text','memo','epub_ann','outline_page')`。解析 `[[target#pN@coords|alias]]`（跳过代码/数学公式），小写归一化且保留标题内 `#`（如 `C#`） |
| `embedded_tasks` | (**`source_kind`**, **`source_id`**, **`task_index`**), `document_id`, `page_index`, `title`, `completed`, `updated_at`；`source_kind IN ('element_text','memo','outline_page')`。提取代码块外 Markdown 复选框任务 |

## 3. 同步元数据、排序与加密信封

- **ID**：RFC 9562 **UUIDv7**（48 位毫秒 + version 7 + 74 位随机）。
- **HLC**：`<13位毫秒>-<4位小写hex计数器>-<device_id>`，字典序即全局全序，时钟回拨仍单调递增。
- **`local_seq`**：单调递增整数（`local_meta.next_local_seq`），`sync_pack_delta` 按 `local_seq > sinceLocalSeq` 拉取增量。
- **HLC 持久化**：`sync_apply_delta` 接收远端 HLC 后推进并持久化 `local_meta.hlc_last`，仅在事务提交后同步内存态，重启后保持单调。
- **Tombstones**：可同步表均以 `deleted_at` 软删，避免物理删行丢失同步删除事件。
- **分数索引（`sort_key`）**：Base-62 字典序，用于 `pages`/`layers`/`elements`/`todo_lists`/`todo_items`。
- **E2EE 信封（`MWENC001`）**：`[8B "MWENC001"][16B nonce][ciphertext][32B HMAC-SHA256 tag]`（Encrypt-then-MAC，覆盖 header + nonce + AAD + ciphertext）。

## 4. Settings 键约定

`settings.key` 限制 1..96 字节，字符集 `[a-zA-Z0-9_.-]`。

- **虚拟前缀键（透明路由至一等表）**：`reading.<docId>` ↔ `reading_progress`、`bookmarks.<docId>` ↔ `bookmarks`、`cover.<docId>` ↔ `documents.cover_json`。
- **受 GC 保护键**：`audioNotes.<docId>`（`BlobStore::collect_audio_note_blob_refs` 扫描其引用的 SHA-256 防止被误回收）。
- **常用全局 UI 键**：`locale`, `theme`, `reader.layout` (`paged|scroll|spread`), `reader.theme` (`paper|sepia|mint|dark`), `editor.paperTone` (`paper|ivory|sage|slate`), `editor.recentColors` (JSON v1，≤8 个 `#RRGGBB`，≤256 B), `editor.scribbleToErase`, `editor.smartStraightHighlighter`, `editor.multiFingerGestures`, `editor.quickShape`。

## 5. 二进制笔画与通信编码（MPT1 / MSP1 / MPK1）

所有多字节整数与 IEEE-754 `float32` 均为**小端序**，点坐标 `(x, y, pressure)` 严格校验为有限 `float32`。

| 格式 | 魔数 | 用途 | 布局 |
|---|---|---|---|
| **MPT1** | `0x3154504D` (`"MPT1"`) | SQLite `elements.points_blob` | `[4B "MPT1"][u32 pt_count][f32(x,y,p) × pt_count]`（12 B/点） |
| **MSP1** | `0x3150534D` (`"MSP1"`) | `.meowo` 内 `strokes.mpt1` | `[4B "MSP1"][u32 stroke_count]` + 重复 `[u32 id_len][id_utf8][u32 blob_len][MPT1]` |
| **MPK1** | `0x314B504D` (`"MPK1"`) | C ABI `get_page_packed` / `save_document_packed` | `[4B "MPK1"][u32 json_len][json_utf8(笔画省points)][u32 stroke_count]` + 重复 `[u32 id_len][id_utf8][u32 pt_count][f32(x,y,p) × pt_count]` |

## 6. 容器格式：`.meowo` 与 `.meowo-vault`

两者均为标准 **ZIP64** 流式归档（`zip_stream.cpp`），已压缩媒体自动 `STORE`，文本/JSON/DB 使用 `Deflate`，附全量条目 SHA-256 清单。

- **`.meowo` 单文档便携包**（`meowo-doc-zip` v1）：
  - `document.json`（Deflate）：`format`, `schemaVersion: 5`, `document`, `pages`, `outlinePages`, `bookmarks`, `epubAnnotations`, `blobs` 元数据。
  - `strokes.mpt1`（Deflate）：`MSP1` 打包的笔画。
  - `blobs/<sha256>`（智能压缩）：文档引用的全部本地 blob（缺本地文件抛 `blob_not_downloaded`）。
  - `manifest.json`（Deflate）：`format: "meowo-doc-zip"`, `version: 1`, `schemaVersion: 5`, `createdAt`, `entries: [{name, size, sha256}]`。
- **`.meowo-vault` 整库备份**（`meowo-vault-zip` v2）：
  - `workspace.sqlite`（Deflate）：SQLite Online Backup API 快照（转 `journal_mode=DELETE`）。
  - `blobs/<sha256>`（智能压缩）：全部 `local_state='local'` blob 并复核 SHA-256。
  - `manifest.json`（Deflate）：`format: "meowo-vault-zip"`, `version: 2`, `schemaVersion: 5`（只读 v4 库时反映实际 `user_version`）, `createdAt`, `documentCount`, `blobCount`, `entries: [{name, kind("database"|"blob"), size, sha256}]`。
  - 恢复先在 `tmp/restore-<uuid>` 全量校验（SHA-256 + `PRAGMA quick_check(10)` + `PRAGMA foreign_key_check` + 本地 blob 完备性），再备份当前库至 `backups/` 并原子切换。

## 7. 已验证上限与约束

| 维度 | 上限 | 来源 |
|---|---|---|
| 书籍 Blob / 资产 Blob | 2 GiB / 256 MiB | `blob_store.h` |
| 流式分块拷贝大小 | 1 MiB | `util.h` |
| 笔记分页文档 / 书籍最大页数 | 500 / 20,000 | `document_store.cpp` / `book_ops.cpp` |
| 单页图层 / 宽高 / 页边距 | 5 层 / 20,000 pt / 1,200 pt | `document_store.cpp` |
| 页标题 / 单页纯文本 | 200 B / 256 KiB | `document_store.cpp` |
| 文件夹嵌套深度 / 名称 | 3 层 / 1..120 B | `workspace.cpp` |
| MPK1 JSON 头 / 笔画数 / 单笔画点数 | 64 MiB / 500,000 / 1,000,000 | `document_store.cpp` |
| `.meowo` `document.json` / `strokes.mpt1` | 64 MiB / 256 MiB | `package_io.cpp` |
| ZIP 中央目录 / 最大条目数 | 64 MiB / 200,000 | `zip_stream.cpp` |
| 整库快照 DB 体积 / JSON 嵌套深度 | 4 GiB / 256 层 | `vault_backup.cpp` / `core.cpp` |
| Outline 标题 / 图标 / 正文 / 封面 JSON / 树深 / 目录导入 | 300 B / 64 B / 2 MiB / 4 KiB / 256 层 / 16 层 · 2,000 文件 | `outline_ops.cpp` |
| MuPDF 大纲节点 / 深度 / 单页检索字符 | 5,000 / 32 / 20,000 | `mupdf_reader.cpp` |
