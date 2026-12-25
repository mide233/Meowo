# Meowo 协议与 C ABI 规范（vNext / Schema v5）

> 版本：`1.0.0-alpha.27`（`kCoreVersion`）。仅记录当前代码已实现的边界契约；源码：`packages/meowo_core/native/include/meowo_core.h`、`src/core.cpp`、`src/workspace.cpp`、`src/outline_ops.cpp`、`apps/meowo/lib/core/meowo_core.dart`、`apps/meowo/lib/data/repository.dart`。

## 1. C ABI 导出函数

动态库：Android/Linux `libmeowo_core.so`，Windows `meowo_core.dll`（桌面支持 `MEOWO_CORE_LIB` 覆盖）。除 `meowo_core_version` 外，所有返回指针均需用对应释放函数释放。

| 函数 | 签名摘要 | 说明 |
|---|---|---|
| `meowo_core_version` | `const char* (void)` | 静态版本号（不 free） |
| `meowo_workspace_open` | `uint64_t (const char* root, char** error)` | 等价于 `open_ex(root, 1, error)`；失败返回 `0` |
| `meowo_workspace_open_ex` | `uint64_t (const char* root, int acquire_lock, char** error)` | `acquire_lock > 0` 抢占 `.meowo.lock`（竞争或只读 FS 时降级只读）；`0` 供后台 worker 共用可写库；`< 0`（`-1`）强制以只读打开（用于只读工作区的 worker） |
| `meowo_workspace_close` | `void (uint64_t handle)` | 关闭句柄；`0` 安全无操作；析构在句柄表锁外执行 |
| `meowo_invoke` | `char* (uint64_t handle, const char* request, char** error)` | 执行 JSON 请求，返回 JSON（`meowo_free`）；失败返回 `NULL` |
| `meowo_render_book_page_rgba` | `uint8_t* (handle, doc_id, page_index, scale, clip_x/y/w/h, out_w/h/stride, error)` | MuPDF 会话+显示列表缓存直接渲染整页或 tile（`clip_w>0 && clip_h>0`）为 RGBA8888（`meowo_buffer_free`）；不持 `catalog_mutex_` |
| `meowo_render_epub_reflow_rgba` | `uint8_t* (handle, doc_id, page_index, width, height, font_size, scale, out_w/h/stride, error)` | 按指定重排参数（宽度/高度/字号）直接将 EPUB 页面渲染为 RGBA8888（不回退到固定 A4 布局，`meowo_buffer_free`） |
| `meowo_get_page_packed` | `uint8_t* (handle, request_json, size_t* out_size, char** error)` | 返回二进制 `MPK1` 单页数据（`meowo_buffer_free`），免去密集笔画 JSON 往返 |
| `meowo_save_document_packed` | `char* (handle, const uint8_t* payload, size_t payload_size, char** error)` | 提交 `MPK1` 批次保存，返回 JSON（`meowo_free`） |
| `meowo_free` / `meowo_buffer_free` | `void (char*)` / `void (uint8_t*)` | 释放字符串（含 `*error`）/ 释放二进制缓冲 |

## 2. JSON 请求、响应与错误码

- **请求**：非空合法 UTF-8 JSON 对象，必填字符串 `"op"`；解析前检查嵌套深度 ≤ **256**；强类型字段校验（非法类型/越界/NUL 均抛 `bad_request`）。
- **响应**：成功直接返回顶层 JSON 对象；失败返回 `NULL`/`0`，`*error` 为 `{"code":"<code>","message":"<fallback>"}`（Dart `MeowoCore._parseError` 解析为 `MeowoException`）。

**C++ 核心实际错误码（44 个）**：

| 分类 | 错误码 |
|---|---|
| 协议/通用 | `bad_request`, `unknown_op`, `invalid_handle`, `internal_error`, `out_of_memory`, `cancelled`, `invalid_path` |
| 工作区/存储 | `workspace_unavailable`, `workspace_read_only`, `storage_open_failed`, `storage_migration_failed`, `storage_failed`, `storage_export_failed`, `target_directory_missing`, `target_exists`, `file_not_found`, `invalid_backup`, `unsupported_format` |
| 文档/结构 | `document_not_found`, `page_not_found`, `folder_not_found`, `folder_depth_limit`, `invalid_document_format`, `invalid_structure`, `invalid_order`, `page_limit`, `layer_limit` |
| 资产/Blob | `asset_not_found`, `asset_in_use`, `asset_too_large`, `blob_not_downloaded` |
| 书籍/MuPDF | `not_a_book`, `book_source_immutable`, `book_import_failed`, `book_password_required`, `book_password_invalid`, `book_search_failed`, `text_layer_too_large`, `page_reader_failed`, `render_failed`, `export_pdf_failed` |
| Todo/Memo/同步 | `todo_list_not_found`, `todo_item_not_found`, `memo_not_found`, `decryption_failed` |

**Dart 边界补充错误码**：`core_library_missing`, `workspace_open_failed`, `core_call_failed`, `bad_core`。

## 3. 全量 JSON 操作（98 个 op）

按 `Workspace::invoke` 分发核实；**RO** = 位于 `kAllowedWhenReadOnly`（44 个），**无全局锁** = 在 `catalog_mutex_` 外执行（9 个，内部自行加锁以避免阻塞笔画保存）。

### 3.1 工作区、目录与健康（6）
| op | 属性 | 说明 |
|---|---|---|
| `workspace_info` | RO | 返回 `root/version/schema/documentSchema/readOnly/documentCount/deviceId/localSeq` |
| `workspace_bootstrap` | RO | 启动聚合查询（文件夹、文档列表、阅读进度、设置） |
| `list_documents` | RO | 按回收站/收藏/文件夹/关键词/排序列出文档摘要 |
| `search` | RO | 全局检索（FTS5 trigram，`< 3` 码点回退 `LIKE`）并返回摘要片段 |
| `statistics` | RO | 文档、页面、待办、闪念与存储统计 |
| `get_workspace_health` | RO | 完整性检查与 FTS5 自愈（见 §3.8） |

### 3.2 文档与页面（14）
| op | 属性 | 说明 |
|---|---|---|
| `create_document` | 写 | 创建 `paged`/`infinite` 文档、初始页与默认图层 |
| `open_document` | RO | 返回 `{document, pages}` 页头 |
| `touch_document_opened` | 写 | 更新 `last_opened_at` |
| `get_page` | RO | JSON 读取单页（密集笔画走 `meowo_get_page_packed`） |
| `save_document` | 写 | 事务提交页/图层/元素增删改排序（密集笔画走 `meowo_save_document_packed`） |
| `rename_document` / `toggle_favorite` / `move_document` | 写 | 重命名 / 收藏 / 移动文件夹 |
| `delete_document` / `restore_document` / `purge_document` | 写 | 移入回收站 / 还原 / 永久删除（写 `deleted_at` 并回收无引用候选 blob） |
| `bulk_document_action` / `bulk_purge_documents` / `empty_trash` | 写 | 批量操作（返回 `{"affected": N}`） / 批量永久删除 / 清空回收站 |

### 3.3 文件夹、设置、书签、阅读进度与封面（13）
| op | 属性 | 说明 |
|---|---|---|
| `list_folders` | RO | 列出未删除文件夹 |
| `create_folder` / `rename_folder` / `delete_folder` | 写 | 文件夹增改删（名称 1..120 B，嵌套上限 3） |
| `get_setting` / `list_settings` | RO | 读设置 / 分页列设置（每页 ≤500，`{items, truncated}`）；`cover.*`/`reading.*`/`bookmarks.*` 路由至一等表 |
| `set_setting` | 写 | 写或删（`value: null`）设置；上述三前缀路由至一等表 |
| `list_bookmarks` / `upsert_bookmark` / `delete_bookmark` | RO / 写 / 写 | 文档书签查/增改/软删 |
| `get_reading_progress` / `set_reading_progress` | RO / 写 | 阅读进度查/改 |
| `set_document_cover` | 写 | 更新 `documents.cover_json` |

### 3.4 资产、Blob 与文档导入导出（10）
| op | 属性 | 说明 |
|---|---|---|
| `add_asset_file` / `delete_asset` | 写 | 1 MiB 流式入库（SHA-256 去重）/ 删除未引用资产（否则 `asset_in_use`） |
| `extract_asset` / `asset_info` / `list_assets` | RO | 流式提取（原子发布）/ 单项信息 / 列出资产及引用 |
| `export_document` / `import_document` | RO / 写 | 导出/导入 `.meowo` ZIP64 便携包（导入分配新 UUIDv7） |
| `export_markdown` | RO | 导出 Markdown（原子发布，不改写原始 Markdown） |
| `gc_blobs` / `evict_blobs_lru` | 写 | 清理无引用孤儿 blob（保护 `audioNotes.*`）/ LRU 驱逐已同步未 pin blob |

### 3.5 书籍（PDF / EPUB）与阅读器（17）
| op | 属性 | 说明 |
|---|---|---|
| `probe_book` | RO / 无全局锁 | 探测外部 PDF/EPUB 页数、标题、作者、加密状态 |
| `import_book` / `import_markdown` | 写 | 流式导入 PDF/EPUB（≤2 GiB）或 Markdown 为文档 |
| `export_original_book` / `export_pdf` | RO / 无全局锁 | 导出原书 / MuPDF 矢量导出含标注 PDF（支持进度、取消及无极画布按页 `regionsByPage` 裁剪） |
| `get_book_reader_info` | RO | 获取大纲、页码标签、页数等 |
| `get_book_page_reader_data` / `search_book_text` | RO / 无全局锁 | 单页可选中文本与链接 / 书内全文检索 |
| `get_epub_reflow_page` | RO / 无全局锁 | 按视口与字号重排 EPUB 页面 |
| `evict_book_session` / `unlock_book_session` | RO / 无全局锁 | 释放 MuPDF 会话缓存 / 内存解锁加密 PDF |
| `index_book_pages_step` / `get_book_index_status` | 写 / RO | 分批提取书页文本入 `book_page_texts` 与 `search_fts` / 查询索引进度 |
| `list_epub_annotations` / `upsert_epub_annotation` / `delete_epub_annotation` | RO / 写 / 写 | EPUB 逻辑锚点高亮/下划线/批注查增改删 |
| `bake_epub_to_pdf` | 写 / 无全局锁 | 将 EPUB 烘焙为固定版面 PDF 书籍 |

### 3.6 Todo、Memo、双向链接与内嵌任务（18）
| op | 属性 | 说明 |
|---|---|---|
| `list_todo_lists` | RO | 列出待办清单 |
| `create_todo_list` / `update_todo_list` / `delete_todo_list` | 写 | 待办清单增改删 |
| `list_todo_items` | RO | 智能视图/清单/来源查询待办 |
| `create_todo_item` / `update_todo_item` / `delete_todo_item` / `reorder_todo_items` | 写 | 待办条目增改删与重排 |
| `list_memos` / `list_memo_tags` / `get_memo` | RO | 闪念时间线、标签与详情 |
| `create_memo` / `update_memo` / `delete_memo` / `promote_memo_to_note` | 写 | 闪念增改删与提升为笔记 |
| `list_document_backlinks` / `harvest_embedded_tasks` | RO | 基于 `wikilinks` 查反链（支持可选 `pageTitle`、`excludeOutlinePageId`；大纲页来源附带 `outlinePageId`/`outlinePageTitle`）/ 基于 `embedded_tasks` 汇总内嵌复选框任务 |

### 3.7 维护、整库备份与同步（7）
| op | 属性 | 说明 |
|---|---|---|
| `publish_temp_file` | RO | 原子发布外部临时文件到外部目标路径（允许只读工作区导出；`overwrite=false` 不覆盖，拒绝符号链接/目录/特殊文件及工作区内部源/目标路径） |
| `optimize_workspace` | 写 | 孤儿 blob GC（在线运行带 5 分钟宽限期）+ 清理超过 1 小时的 `tmp/` 残留 + `PRAGMA wal_checkpoint(TRUNCATE)` + `PRAGMA optimize` |
| `export_workspace_backup` / `inspect_workspace_backup` | RO | 流式导出/校验 `.meowo-vault` ZIP64 整库备份 |
| `restore_workspace_backup` | 写 | `tmp/` 全量校验 → 自动快照至 `backups/`（保留 3 份）→ 原子切换（失败回滚） |
| `sync_pack_delta` / `sync_apply_delta` / `sync_status` | RO / 写 / RO | 增量打包 / HLC LWW 应用（含文件夹两阶段建树、文档、页面、图层、元素、便签及附件/标签、待办清单/条目、大纲、书签、阅读进度、EPUB 批注、可同步设置；校验父子归属、外键、64 位 ARGB 与远程 blob 占位，防墓碑复活冲突副本，仅当派生内容变化时重建索引，提交后持久化 HLC）/ 查询同步状态 |

### 3.8 Outline 大纲笔记本（13）
| op | 属性 | 说明 |
|---|---|---|
| `list_outline_pages` | RO | 列出大纲页摘要（优先读缓存 `word_count`/`excerpt`；支持 `includeTrashed`/`includeArchived`/`includeTemplates`） |
| `get_outline_page` | RO | 读取单页完整 Markdown 与 `blobs` 列表 |
| `search_outline_pages` | RO | 笔记本内全文检索与片段高亮 |
| `export_outline_markdown_tree` | RO | 流式导出整棵 Markdown 目录树（原子发布，拒绝符号链接/工作区内目录） |
| `create_outline_page` / `update_outline_page` | 写 | 新建/更新大纲页（强类型校验、拒绝模板父节点、按脏字段更新派生索引） |
| `move_outline_page` / `duplicate_outline_page` | 写 | 树节点重排/嵌套（防环、拒绝模板父节点与回收站移入活跃父节点）/ 复制页面或子树 |
| `trash_outline_page` / `restore_outline_page` / `purge_outline_page` | 写 | 移入回收站（仅转换活跃行）/ 还原（幂等，悬空升根重算 `sort_key`）/ 永久软删并回收无引用 blob |
| `archive_outline_page` | 写 | 归档/取消归档（归档时自动取消置顶） |
| `import_outline_markdown_tree` | 写 | 从本地目录流式导入 Markdown 树与相对路径附件（≤16 层、≤2,000 文件、单文件 ≤2 MiB） |

### 3.9 `get_workspace_health` 与 FTS5 自动修复
1. 运行 `PRAGMA quick_check(10)` 并检查所有 `local_state='local'` blob 文件是否存在。
2. 若 `quick_check` 失败、工作区**可写**且全部错误消息均含 `"FTS5 table"`，在事务内执行 `recreate_search_index` 重建 `search_fts`，设置响应字段 `repairedSearchIndex: true` 并复测 `quick_check(10)`。
3. 响应含 `ok`, `integrityMessages`, `repairedSearchIndex`, `schemaVersion`, `orphanDocumentFiles`（缺失本地 blob 数）, `counts`, `bytes`。

## 4. 只读白名单与 Dart 路由集合

- **C++ `kAllowedWhenReadOnly`（44 个）**：即 §3 中全部标 **RO** 的 op；其余 op 在只读库抛 `workspace_read_only`。只读连接启用 `PRAGMA query_only = ON`，不写旁文件、不清理 `tmp/`。
- **Dart `_workerWriteOps`（19 个）**（`repository.dart` 调度 worker 前先检查 `readOnly`，只读直接抛 `workspace_read_only`）：`add_asset_file`, `delete_asset`, `touch_document_opened`, `update_memo`, `import_book`, `import_document`, `import_markdown`, `index_book_pages_step`, `upsert_epub_annotation`, `delete_epub_annotation`, `update_outline_page`, `duplicate_outline_page`, `purge_outline_page`, `import_outline_markdown_tree`, `bake_epub_to_pdf`, `gc_blobs`, `evict_blobs_lru`, `optimize_workspace`, `sync_apply_delta`。
- **Dart `_backgroundWorkerOps`（16 个）**（路由至 `_bgDbWorker` 避免阻塞交互查询）：`index_book_pages_step`, `import_book`, `import_document`, `import_markdown`, `export_document`, `export_markdown`, `export_outline_markdown_tree`, `import_outline_markdown_tree`, `export_original_book`, `export_pdf`, `bake_epub_to_pdf`, `gc_blobs`, `evict_blobs_lru`, `optimize_workspace`, `export_workspace_backup`, `inspect_workspace_backup`。

## 5. Worker / Isolate 并发模型

| 实例 | Isolate | 打开参数 | 职责 |
|---|---|---|---|
| 主 `MeowoCore` | UI Isolate | `acquireLock: true` | 持有 `.meowo.lock`；同步轻操作与 `save_document_packed` |
| `_dbWorker` (`NativeDbWorker`) | `meowo_db_worker` | `acquireLock: false, forceReadOnly: readOnly` | 交互异步 SQLite 查询、`get_page_packed`（`TransferableTypedData` 零拷贝） |
| `_bgDbWorker` (`NativeDbWorker`) | `meowo_db_worker` | `acquireLock: false, forceReadOnly: readOnly` | 执行 `_backgroundWorkerOps` 重型导入导出/索引/备份/GC |
| `_renderWorker` (`NativeRenderWorker`) | `meowo_render_worker` | `acquireLock: false, forceReadOnly: readOnly` | MuPDF 渲染与 EPUB 重排；双车道优先级队列（高优前景页 / 低优封面）+ `RenderCancelToken` + `TransferableTypedData` |

调用 `restore_workspace_backup` 前必须先执行 `MeowoRepository.resetRenderWorker()`（对全部 worker `disposeAndWait`）关闭所有底层句柄。

## 6. 进度文件、取消与原子发布

- **`progressPath`**：`import_book`、`export_pdf`、`export_workspace_backup`、`restore_workspace_backup` 通过 `write_progress_json_atomic`（临时文件 + 平台原子替换）写入 `{"phase": "...", "completed": N, "total": M}`。
- **`cancelPath`**：创建该文件即触发协作取消，核心轮询 `path_exists_fast` 并抛 `cancelled` 同时清理临时文件。
- **原子发布（`publish_temp_file`）**：用户可见输出一律先写目标同目录独占临时文件（不写入 `workspace_root`，保障只读导出安全）；拒绝目录/符号链接/特殊文件；`overwrite=false` 不覆盖已存在文件（返 `target_exists`）；失败由 `TempPath` 自动清理。
