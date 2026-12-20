# 架构（Architecture）

## 1. 目标

- **低消耗**：大文件与长文档不产生整文件/文档级内存副本；页面按需加载，缓存有明确上限；图片从文件流式解码并限制单图/总像素。
- **可维护、可读**：模块单一职责，强类型不可变模型，协议与格式有严格校验、文档和测试。
- **可靠**：事务保存、失败可恢复、第二实例只读、只读目录可读回退、取消/进度/原子发布。
- **好用**：响应式界面、中英本地化、键盘与触控可用、导出走系统文件选择器，Android 进程生命周期与 SAF 文件桥可靠。

## 2. 分层

```text
Flutter UI（features/、ui/、app/）
        │  Intent → controller
Controller / WorkspaceController / EditorController
        │  强类型模型（core/models.dart、core/reader_models.dart、core/reading_preferences.dart、core/editor_preferences.dart）
Repository（data/repository.dart）+ SaveBatch（data/save_batch.dart）
        │  Map/List/JSON（协议边界）
MeowoCore（core/meowo_core.dart） —— C ABI + ffi
        │  JSON 控制消息；资产/导出使用文件路径与进度文件
C++23 核心（packages/meowo_core/native）
  core.cpp → workspace.* → document_store.* / asset_store.* / book_ops.cpp
                              └───────────────┴─ mupdf_import.cpp / mupdf_export.cpp / mupdf_reader.cpp
        │
SQLite（workspace.sqlite、documents/<id>.meowo） + MuPDF 1.26.3 静态库
```

Flutter 不直接打开 SQLite，也不直接调用 MuPDF；`packages/meowo_core` 的公开 C ABI 只有 `include/meowo_core.h` 中的 **6 个函数**（`meowo_core_version`、`meowo_workspace_open`、`meowo_workspace_open_ex`、`meowo_workspace_close`、`meowo_invoke`、`meowo_free`）。

## 3. C++ 核心模块

| 文件 | 职责 |
|---|---|
| `src/core.cpp` | 句柄表（`shared_ptr<Workspace>`）、C ABI、UTF-8/空请求/JSON 嵌套深度（≤256）校验、异常到错误 JSON 的兜底、响应序列化 |
| `src/common/error.h` | `CoreError(code, message)`；错误 JSON 字段经 `sanitize_utf8` 清理 |
| `src/common/sqlite.*` | `Database`/`Statement`/`Transaction` RAII；WAL/busy timeout；`open_readonly` 与无旁文件时的 immutable URI 回退；SQLite 瞬时/损坏错误分类；表列与主键校验 |
| `src/common/util.*` | 时间、UUIDv7、安全 ID、UTF-8 校验/清理/按码点截断、NUL 检测、严格请求字段读取器、普通文件/目录校验、`publish_temp_file` 原子发布、`TempPath` |
| `src/workspace.*` | 工作区单例锁/只读打开、三态探测、旧格式归档及回滚、`invoke_mutex_` 串行、目录同步、文件夹/回收站/设置（含 `list_settings` 前缀/offset 分页）/`sort:"opened"`/搜索、资产与导出 op 入口；只读白名单含阅读工作台只读 op 与 `list_documents`/`list_folders`/`list_assets`/`extract_asset`；Alpha.12 `take_lock=false` worker 只读回退；Alpha.13 未改白名单/回退 |
| `src/document_store.*` | 文档 schema v2 完整校验（列/主键/恰一行/JSON 元数据、严格 `book_json` 校验）、严格页/元素 payload 校验（含 `textContent` 类型/UTF-8/≤256 KiB 保存规则）、UTF-8 标题截断、实体批次 `save_document`、不变量校验、`annotationCount`/`textContent` 读取、快照导出 |
| `src/asset_store.*` | 流式 BLOB 写入/提取（1 MiB 分块）、512 MiB 上限、普通文件校验、事务内引用扫描、受保护资产与原子删除检查、资产列表（`list_assets`） |
| `src/book_ops.cpp` | `probe_book`/`import_book`/`import_markdown`/`render_book_pages_svg`/`export_pdf` 编排、PDF/EPUB 内容识别、进度文件、取消检查点、叠加层/目标校验与发布；阅读只读 op（`get_book_reader_info`/`get_book_page_reader_data`/`search_book_text`）资格判断、临时源提取与 JSON 输出限制；**Alpha.13** `search_book_text` 可选 `mode:"vector"|"auto"` 与 `auto` 已存源页文本回退（`fold_stored_text`/`source_index` 过滤排序/KMP 字面匹配/有界 snippet/200 截断/取消检查，不读源资产、不建临时文件） |
| `src/mupdf_import.cpp` | MuPDF 打开/密码与 owner-only 加密探测、96 DPI PNG+文本、动态 64 KiB UTF-8 安全元数据、按路径 SVG 渲染（内联字体 glyph `<use>`，24 MiB/页、48 MiB/批） |
| `src/mupdf_export.cpp` | 统一 PDF 导出：源页 `fz_run_page` 含注释/表单外观并压平去文字层；页面框/旋转/裁剪/UserUnit/Group 复制；矢量笔迹路径（高亮 PDF 仍 0.32 透明度 + Multiply）；叠加层校验/嵌入；取消轮询；临时目标输出 |
| `src/mupdf_reader.*` | 只读 MuPDF 阅读工作台：outline（节点/深度/字段上限与环检测、0-based 内部目标解析）、结构化文本行/字符 quads/链接（display 点坐标、不二次变换、字符/链接/JSON 上限与逐页失败）、`fz_search_stext_page_cb` 书内搜索（snippet/quads/200 匹配截断、单页上限、协作取消、临时文件清理）；Alpha.13 `mupdf_reader.h` 增加内部空白/控制符折叠辅助声明供已存文本回退使用（非 C ABI/协议）；绝不尝试密码或写持久缓存 |

### 3.1 工作区打开、锁与只读

- 一个 `Workspace` 实例对应一个句柄；每个句柄用 `std::mutex invoke_mutex_` 串行化并发 `meowo_invoke`（同一句柄多线程调用安全串行）。
- 工作区写锁是根目录 `.meowo.lock` 的 POSIX `flock(LOCK_EX|LOCK_NB)`；拿不到锁（`EWOULDBLOCK`/`EAGAIN`）时以 `readOnly=true` 打开，而非拒绝启动。
- **可写打开**：连接使用 `WAL`、`synchronous=FULL`、`foreign_keys=ON`、5 s busy timeout；`take_lock=true` 且可写打开成功后执行 `cleanup_import_artifacts()` 与 `reconcile_catalog()`。
- **只读打开**：工作区与文档数据库连接使用 SQLite 只读打开并设 `PRAGMA query_only=ON; PRAGMA foreign_keys=ON;`，写操作由 `Workspace::invoke` 白名单与 UI 双重限制。
- **只读目录/WAL 回退**：`Database::open_readonly` 先以 `SQLITE_OPEN_READONLY` 打开；若失败且 `-wal`/`-shm` 均不存在，才尝试 `file:<percent-encoded-abs>?mode=ro&immutable=1` URI 回退读取（避免只读目录/WAL 初始化失败），**只要存在旁文件就绝不 immutable 打开**，以免静默丢失已提交 WAL 帧。
- **三态探测 `probe_workspace_db`**：`kValid`（application_id/user_version/完整表列与主键有效）、`kInvalidFormat`（版本/结构不匹配或 SQLite `CORRUPT/NOTADB/MISMATCH`）、`kUnavailable`（busy/locked、权限、I/O 等瞬时/不可用错误）。`kUnavailable` 一律返回 `workspace_unavailable`，不归档；只有确认旧/无效且可写持有锁时才归档。
- **旧工作区归档**：移动到根目录 `legacy-archive-<毫秒时间戳>/`（必要时加后缀），条目包括 `workspace.sqlite`、`-wal`、`-shm`、`-journal`、`documents/`、`.import/`；每个 rename 追踪并登记，任一失败逆序回滚已移动条目、删除空归档目录并返回 `workspace_archive_failed`；无条目时删除空归档目录且不记录 `legacyBackup`。
- **只读第二实例**：`workspace_info.readOnly=true`；白名单 op 见 `protocol.md §2`（Alpha.11 增 `list_settings`、`get_book_reader_info`、`get_book_page_reader_data`、`search_book_text`；Alpha.12 未新增白名单项，`list_assets` 原已在白名单）。`open_document` 在只读写句柄下不更新 `last_opened`。阅读 op 允许只读；源 PDF 临时提取只在系统临时目录，不写工作区/文档；Alpha.13 已存文本回退只读已打开的文档连接，绝不提取源资产或创建临时目录。
- **worker（`acquire_lock=false`/`take_lock=false`）**：必须已有资料库目录和 `workspace.sqlite`，绝不创建目录/数据库、不归档旧格式、不执行 `reconcile_catalog`/`cleanup_import_artifacts`；缺失目录/数据库返回 `workspace_unavailable`，旧/无效格式返回 `workspace_format_unsupported`。**Alpha.12 只读回退**：worker 读写打开若发现连接实际只读（`sqlite3_db_readonly(db,"main") != 0`）或打开/初始化失败属于只读权限/文件系统条件（`storage_open_failed`，或 `storage_failed` 且 SQLite 基础码为 `READONLY`/`PERM`/`CANTOPEN`），不报错也不创建/修改文件，而是置 `read_only_=true` 并改用 `open_readonly_workspace_db()` 严格只读连接（`query_only`，仅无 `-wal/-shm` 时 immutable 回退）；此后 `workspace_info.readOnly=true`，写操作与不在只读白名单的 op 返回 `workspace_read_only`，不执行锁/归档/清理/目录扫描、不产生 sidecar/`-wal/-shm`。可写工作区的 worker 行为不变（仍可执行其被允许的写 op）。busy/corrupt/缺失等不属于只读条件的错误原样保留（`workspace_unavailable`/`workspace_format_unsupported`，不归档）。**残余边界**：只读目录/文件且已存在 `-wal/-shm` 旁文件时仍按上述规则不能 immutable 打开，可能返回 `workspace_unavailable`（绝不静默丢 WAL 帧、不触碰旁文件）。Alpha.13 未改变该语义。

### 3.2 严格 schema、字段与路径

- **工作区 schema**：校验 `folders/documents/settings` 所有必需列与主键；目录接口校验全部请求字段 JSON 类型（字符串/布尔/整数/数字/路径）。ID 为 1–64 位 `[A-Za-z0-9_-]`；需要路径或显式校验的 ID（document id、pageId、folderId 查询等）非法返回 `bad_request`，资源查询型 ID 不匹配按对应 `*_not_found` 处理。
- **路径**：`require_path_field`/`optional_path_field` 拒绝含 NUL 字节或非法 UTF-8 的路径（`bad_request`）；目录/文件参数按来源区分普通文件、目录、符号链接与特殊文件（FIFO/设备），非法输入返回 `file_unreadable`/`file_not_found`/`file_write_failed`/`target_exists` 等稳定码。
- **文档 schema**：`validate_document_db` 校验 `document/pages/layers/elements/assets` 全部必需列与主键、`application_id`、`user_version`、`document` 表恰好一行、`kind` 枚举、文档标题有效 UTF-8、`paper_json/book_json/brushes_json` 严格 JSON 对象（`book_json` 校验字符串字段 UTF-8/枚举、`encrypted` 必填 bool、`pageCount` 整数范围）；读取页面/图元时严格解析 `body_json`/`data_json` 并核对行 `id`/`kind` 与 JSON 字段一致。损坏/非法格式为 `invalid_document_format`，只读/WAL busy/IO 错误保留为存储错误或 `workspace_unavailable` 供重试。
- **阅读相关字段**：`save_document` upsertPages 若显式带 `textContent` 必须为有效 UTF-8 字符串且 ≤256 KiB（否则 `bad_request` 整批回滚），省略则保留已有值；`get_page` 读取时对 `text_content` UTF-8 清理并截断至 256 KiB 防御；`open_document` 页摘要 `annotationCount` 由 DB 汇总所有图层元素数（无元素 0）。Alpha.11/Alpha.12/Alpha.13 不改变 schema v2。
- **Alpha.12 既有字段的编辑器用法（schema 仍 v2）**：形状仅生成普通 `stroke` 元素的折线 `points`（无新 kind/列）；文本/正文样式只更新既有的 `fontSize/lineHeight/color/align/opacity` 字段并保留 `markdown`；页面背景更新既有 `pages.background` 并通过 `PageSummary.background`/`copyWith(background:)` 同步摘要。控制器/UI 负责归一化（字号 clamp `4..200`、UI `8..72`；行高 `1..3`；透明度 `0..1`；文本几何修复最小 `40×24` 且有限/在页界或无限画布界内；非有限输入忽略）；book 源页背景/正文修改被控制器拒绝（`book_source_immutable`/`body_no_book_source`），服务端原有源页不可变校验保持不变。无新表/列/索引/FTS/迁移/持久缓存/sidecar。
- **Alpha.13 设置与搜索字段**：无文档 schema/列变更；新增唯一工作区 `settings` 键 `editor.recentColors`（紧凑 JSON v1，≤256 UTF-8 字节，最多 8 个不透明 `#rrggbb`；Dart `core/editor_preferences.dart` 编解码；损坏宽容置空；只读不写；不加入 purge 清理；不写 `.meowo` 快照）；`search_book_text` 请求可选 `mode`（`"vector"` 默认/省略、`"auto"`）与响应 `mode`（`"vector"`/`"stored_text"`）仅为协议 JSON 字段，不落盘、无新表/索引/错误码；回退只读源页 `text_content`。
- **标题**：trim 后为空回退 `Untitled`；最长 **500 UTF-8 字节**，按完整 Unicode 码点截断，绝不切断多字节字符。Dart 输入框同步 200 字符与 500 字节输入格式化（文件夹名 80 字符/200 字节）。
- **页尺寸/索引/元素**：宽高 >0 且 ≤20000 pt；页/层/元素 `index` 为非负整数（pageIndex 请求严格 JSON 整数且范围 0..INT32_MAX/页数内）；opacity 0..1 且有限；元素数值字段有限，`points` 为 2–3 个有限数值的数组；类型/背景枚举严格校验。
- **源页语义**：`book` 源页（`is_note_page=0`）的宽高、背景、`source_index`、`source_asset_id`、`is_note_page`、`body_json`、`text_content` 均不可修改，源页不可增删/重排；**允许在源页图层上增删改批注元素**（手写、高亮、文本、图片、附件）。笔记页可编辑；非 `book` 文档不允许笔记页；`book` 新页必须是笔记页。500 页上限仅适用于 `paged` 文档（`book` 不设 500 页上限，Dart 复制页限制也已对齐）。
- **批量保存**：`save_document` 请求字段类型严格；删除顺序/引用校验后事务末尾统一校验索引连续、层数 1–5、页数/笔记页/源页不变量；非法字段、缺失/重复 ID、缺失引用返回 `bad_request`，顺序集合缺/多 ID 返回 `invalid_order`，越界/结构非法返回 `page_limit`/`invalid_structure`/`layer_limit`/`book_source_immutable`。

### 3.3 原子发布、资产与导出

- `publish_temp_file(temp, target, overwrite, message)`：要求 `temp != target`；目标存在且 `overwrite=false` 返回 `PublishStatus::kExists`（不覆盖）；目标存在且 `overwrite=true` 仅允许替换普通文件；目录、符号链接、特殊文件一律拒绝且不触碰目标；目标不存在且 `overwrite=false` 使用 Linux `renameat2(RENAME_NOREPLACE)`，不支持时回退 `link()+unlink()`；失败时临时文件保留给调用方 `TempPath` 清理、已有目标不变。
- **文档写路径**：创建/导入书籍/Markdown 写隐藏临时文档（`.create-<id>.meowo` / `.import-<id>.meowo`，`journal_mode=DELETE`、逐页事务），完成后 `publish_temp_file(..., overwrite=false)`；快照导出 `sqlite3_backup` 到目标同目录/临时目录后切 `DELETE` 再发布，`overwrite=false` 不替换已有目标，失败不复制 WAL/SHM。
- **创建/归档/清理**：写失败 `TempPath` 清理隐藏临时文件；启动可写实例清理 `.import/` 与 `documents/.*`；worker 与只读实例不执行清理；旧格式归档失败回滚。
- **回收站删除**：`purge_document`/`bulk_purge_documents`/`empty_trash` 先以 `remove_file_checked` 校验并删除文档文件与 `-wal/-shm/-journal`；删除失败返回 `storage_failed`，保留 catalog 行与剩余文件；成功后才删除 catalog 行。
- **目录同步**：`reconcile_catalog` 只清理文件确实不存在的陈旧行；存在但损坏/不可读的文件保留其现有 catalog 行（文件夹/收藏/回收站/最近打开元数据不丢失）；保存/改名/导入/资产/删除/恢复后 `sync_document_catalog` 更新搜索文本与摘要。
- **资产**：`add_asset_file` 仅接受普通可读文件（目录/FIFO/设备拒绝为 `file_unreadable`，0 字节普通文件允许）、512 MiB 上限在流式写入前检查；写入用 `INSERT ... zeroblob(size)` + `sqlite3_blob_open/write` 1 MiB 分块；提取用 `sqlite3_blob_read` 1 MiB 分块到 `target.tmp-<id>`（`O_EXCL|O_NOFOLLOW`，校验 `sqlite3_blob_bytes == size`）后发布覆盖目标，目录/符号链接/特殊目标为 `file_write_failed`，corrupt 时保留已有目标且清理临时文件。
- **引用保护**：扫描页 `body_json`/元素 `data_json` 的 `assetId`、`markdown` 中 `meowo://asset/<id>` 链接、页 `source_asset_id` 与 `book_json.assetId`；`delete_asset` 在写事务锁内扫描与删除，避免并发添加引用漏检（返回 `asset_in_use` 或串行等待）；`book_page`/`book_source` 受保护（`asset_protected`）。Alpha.13 `deleteAssetAsync` 仍走同一原生 `delete_asset` 写事务与校验；`listAssetsAsync` 走既有只读 `list_assets`。

### 3.4 线程/并发与 SQLite

- 同一个 `Workspace` 句柄的 `meowo_invoke` 由 `invoke_mutex_` 串行；句柄表本身由 `g_handles_mutex` 保护，`core.cpp` 以 `shared_ptr` 持有工作区避免 close/invoke 竞态。
- 主 UI 句柄负责本地快操作（保存通常数毫秒）。慢操作（导入、导出快照/PDF、SVG 渲染、添加资产、**Alpha.12：资产提取 `extract_asset`、资料库目录 `list_documents`/`list_folders`**、阅读器 info/页文本/书内搜索、settings 分页；**Alpha.13：附件列表 `list_assets`、附件删除 `delete_asset`**）在 `Isolate.run` 中打开独立短生命周期句柄（`acquireLock=false`），只做单一 op；Dart `MeowoRepository` 在只读工作区下拦截 `_workerWriteOps`（`add_asset_file`/`import_book`/`import_markdown`/**Alpha.13 `delete_asset`**），`extractAssetAsync`/`listDocumentsAsync`/`listFoldersAsync`/`listAssetsAsync` 复用只读白名单 op（`extract_asset`/`list_documents`/`list_folders`/`list_assets`），只读工作区允许；同步 `extractAsset`/`listDocuments`/`listFolders`/`listAssets`/`deleteAsset` API 保留。原生 worker 打开在只读权限/FS 条件下回退严格只读连接（§3.1），仍不创建/归档/清理/加锁/写 sidecar；可写 worker 不变。
- 阅读 op 的源 PDF 临时目录（`meowo-reader-<id>/`）在系统临时目录，经 `extract_asset_to_file` 流式提取（1 MiB 分块），目录/文件权限 0700/0600 best-effort；`TempPath` 在成功/异常/取消路径清理。不缓存、不写文档/工作区/旁文件。Alpha.13 `search_book_text` 回退路径不触发源 PDF 提取，直接只读已打开文档 DB 的源页 `text_content`，不创建临时目录/文件。
- SQLite `WAL` 支持 worker 与 UI 通过独立连接并发读写，写事务由 SQLite 串行化；只读连接设 `query_only=ON`，不写 WAL；繁忙/锁失败按 `workspace_unavailable`/`storage_open_failed` 等返回。
- 文档临时文件 `journal_mode=DELETE`（或结束后 checkpoint 并切 `DELETE`）保证单文件自包含后再发布；正常写作连接打开时切回 `WAL` + `synchronous=FULL`。
- Android 侧 `MainActivity` 以独立 `ExecutorService` 后台线程执行 SAF 文件复制/打开 staging，Activity 销毁时对未完成异步结果发送 `activity_destroyed` 并清理临时文件。

## 4. Dart 层

### 4.1 核心绑定与数据层

- `core/meowo_core.dart`：`DynamicLibrary` 解析（Android `libmeowo_core.so`，桌面优先 `MEOWO_CORE_LIB`，再查 bundle/build 路径）；调用 `meowo_invoke` 并解析错误 JSON 为 `MeowoException(code, message)`；缺失库为 `core_library_missing`，非法响应为 `bad_core`。
- `core/models.dart`：`DocumentMeta`、`PaperSpec`、`BrushSettings`、`BookInfo`、`PageSummary`（含 `annotationCount`，默认 0/读取时非负防御；**Alpha.12 `background` 并在 `copyWith` 支持**）、`PageModel`（含只读 `textContent`，`toPageWriteJson` 不回传；`annotationCount` 由内存图层元素计数）、`PageLayer`、`BodyText`、`CanvasElement` sealed（`StrokeElement`/`TextElement`/`ImageElement`/`AttachmentElement`）、`SelectionAlign { left, centerHorizontal, right, top, centerVertical, bottom }`（Alpha.12，供控制器/UI 使用）、资产/文件夹/工作区/探测结果；不可变 `copyWith`。解析容错：无效点/未知元素类型/缺失字段按规则跳过或抛 `FormatException`，图片旋转使用 `visualBounds` 参与命中/包围盒/缩放。**Alpha.13**：由 `models.dart` 导出 `core/editor_preferences.dart`（`editor.recentColors` 编解码）；`brush_presets.dart` **不由 `models.dart` 导出**。
- `core/editor_preferences.dart`（Alpha.13，由 `models.dart` 导出）：`editorRecentColorsKey = 'editor.recentColors'`、`maxRecentColors = 8`、`maxRecentColorsValueBytes = 256`；`decodeRecentColors(String? raw)` 宽容解码缺失/非法 JSON/错误版本/错误类型/非法或非不透明 hex/重复项（保留首次按 `toARGB32()`）、最多 8；`encodeRecentColors(Iterable<Color>)` 产生紧凑 v1 JSON `{"v":1,"colors":["#rrggbb",...]}`（小写不透明 hex 经 `colorToHex`），拒绝 >8/非不透明/重复/编码后 >256 字节返回 null。设置仅存工作区全局 settings，不写 `.meowo`、不加入 purge 清理。
- `core/reader_models.dart`（由 `models.dart` 导出）：`TextQuad`（ul/ur/ll/lr，`bounds`/`center`/`contains`/`distanceTo`，含退化/旋转 quad 几何）、`PageTextChar`、`PageTextLine`、`BookLink`、`BookOutlineNode`、`BookReaderInfo`、`BookPageReaderData`、`BookPageFailure`/`BookPageReaderBatch`、`BookSearchMode { vector, storedText }`（Alpha.13，wire `vector`/`stored_text`）、`BookSearchMatch`/`BookSearchResult`/`BookSearchStatus`、`BookmarkEntry`；严格 JSON 解析（缺字段/错误类型/非有限数/重复索引/超 5000 节点或深度 32 抛出；可选字段默认值；不可变列表）。**Alpha.13**：`BookSearchResult.mode` 默认 `BookSearchMode.vector`，`bool get textOnly`，`fromJson` 缺失/null `mode` 视为 vector、非法值/类型抛 `FormatException`，`toJson` 输出标准 `mode` 字符串；回退匹配 `quads: []` 合法，空 quads 不触发高亮/异常。
- `core/reading_preferences.dart`：`reading.<docId>` 与 `bookmarks.<docId>` 编解码常量/辅助；`ReadingPosition` JSON v1 ≤128 字节，损坏/超限返回 null；`normalizeBookmarkLabel` trim 后 ≤40 Unicode 标量且 ≤120 UTF-8 字节；`decodeBookmarks` 对坏 JSON/超限/非法条目宽容跳过、去重、最多 40 条；`encodeBookmarks` 强制 40 条/4096 字节/唯一 pageId/label 规范，失败返回 null。
- `core/ids.dart`：Dart 侧 UUIDv7。
- `data/repository.dart`：类型化仓库；快操同步；`_worker` 用 `Isolate.run`，错误包装为普通 Map 返回主线程抛 `MeowoException`；缓存 `readOnly` 并在 worker 写操作前拦截。Alpha.11 新增异步 worker 包装 `getBookReaderInfo`、`getBookPageReaderData`（空页列表直接返回空批次）、`searchBookText`、`listSettings`（`collectListSettingsPages` 自动按 `offset` 聚合所有页，严格校验每页 items/类型/重复 key/截断空页/offset 前进/INT32 上限/最多 1000 页，失败抛 `bad_core`；原生单页上限 500，故 >500 设置能完整读取）；只读工作区允许这些读取。`getPage`/`openDocument` 解析 `textContent`/`annotationCount`。**Alpha.12**：新增 `extractAssetAsync`（复用 `extract_asset`，严格/tuple 解析，保留原生错误）、`listDocumentsAsync`/`listFoldersAsync`（复用 `list_documents`/`list_folders`，`_parseResponse` 严格校验 `items` 为列表、条目为对象，非法响应 `bad_core`；同步 API 保留且行为不变）；三者均不在 `_workerWriteOps`，只读工作区允许运行。**Alpha.13**：`searchBookText` 请求固定附带 `'mode': 'auto'`（仅旧测试/兼容可显式 `vector`，生产一律 auto）；新增 `listAssetsAsync`（`_worker('list_assets', ...)`，只读允许、**不加入 `_workerWriteOps`**，顶层 `parseAssetListResponse` 严格校验返回 `List<AssetInfo>`：`assets` 列表、字段类型/非负整数、唯一非空 id、引用字段严格规则、`referenced == references.isNotEmpty`、`referenceCount == references.length`、可选可空 `pageId/pageIndex/elementId/layerId`、`pageIndex` 非负整数；畸形 `bad_core`）；新增 `deleteAssetAsync(documentId, assetId)`（`_worker('delete_asset', ...)`，`delete_asset` 加入 `_workerWriteOps` 使只读仓库前置抛 `workspace_read_only`，原生 `require_writable` 仍兜底；顶层 `validateDeleteAssetResponse` 要求返回 id 匹配且 `deleted == true`，畸形 `bad_core`）；同步 `listAssets`/`deleteAsset` 保留。`_workerWriteOps` 现为 `add_asset_file`/`import_book`/`import_markdown`/`delete_asset`。
- `data/save_batch.dart`：`SaveBatch` 合并增删改/顺序；`diffPage(before, after)` 优先对象 identity 同一页/同一元素 fast path、正文结构化字段比较（不重复 JSON encode）生成最小实体批次；`deletePage(pageId, layerIds:)`/`pageStructureBatch(deletePageLayers:)` 清理已持久层上的待写元素与顺序；`estimateDiffWeight` 计入原地修改元素、正文与图层属性变化，identity 相同返回 0。Alpha.12 `_sameJson` 对不可编码/非有限 JSON 保守回退不相等，不改变元素索引 upsert 契约。
- `data/export_models.dart`：导出结果/进度/估算、页码范围解析与错误码、文件名/大小/格式化；大数字页码防溢出。
- `platform/export_target.dart`：Linux 用 `file_selector`；Android 通过 MethodChannel `app.meowo/files` 提供线程后台操作：
  - `createDocument(name,mime)` → SAF `ACTION_CREATE_DOCUMENT`，返回 `{uri, displayName}` 或取消 null；Dart 用临时目录写本地临时文件，完成后 `copyFileToUri` 后台 1 MiB 流式复制，成功后更新实际 `displayName`；取消/失败调用 `cancelCopy` + `deleteDocument` 并删除本地临时目录。
  - `openDocument(mimeTypes,extensions)` → SAF `ACTION_OPEN_DOCUMENT`，MainActivity 后台 1 MiB 流式复制到 `cacheDir/meowo-picked-<uuid>/` 并返回 `{path,name,mime,size}`；Dart `discardPickedFile` 清理缓存副本。
  - `copyFileToUri`/`cancelCopy`/`deleteDocument`/`openFile` 均在 MainActivity 实现；`openFile` 仅允许 app-private 文件，直接共享 `cacheDir/meowo-open/` 或把旧 `code_cache` 源后台 staging 到 `cacheDir/meowo-open/`，经 FileProvider 只暴露该目录；无可用 viewer 返回 `no_handler`。
  - 打开附件：Dart 提取到系统临时目录后用平台桥打开；Android 失败经错误映射本地化，Linux `xdg-open` 失败及 `ProcessException` 映射为 `attachment_open_failed`。

### 4.2 状态管理

- `app/workspace_controller.dart`（`ChangeNotifier`）：资料库筛选/文件夹/搜索/排序（`updated/opened/created/title`）、文档列表、打开的编辑器 tab、语言/主题设置（只读时仅临时切换不持久化）、导入进度轮询（180 ms 读进度文件，带 generation 防过期回调）、导入/导出/文件夹/批量操作、只读模式、`PopScope` 返回/退出 flush 拦截；Alpha.11 在启动/刷新时通过 `repository.listSettings(prefix: "reading.")`（worker 分页）加载/防御解码所有阅读进度（跳过 malformed/已永久删除 ID，带 generation 防陈旧结果；返回资料库时先同步当前已知文档再后台对账，首帧不显示陈旧进度）；`readingPositionFor(id)` 供资料库卡片；永久 purge 成功后 best-effort 删除 `reading.<id>`/`bookmarks.<id>`（失败不导致 purge 失败，递增 generation 阻止陈旧设置加载复活），trash/restore 不删设置。**Alpha.12 异步目录**：`refresh` 递增 `_catalogGeneration`（dispose 也失效），并行调用 `listDocumentsAsync`/`listFoldersAsync`（后者按 `reloadFolders`），仅当仍是最新 generation 时在同一完成点原子替换 docs+folders；`loading=true` 期间保留旧列表（空库首载才展示 spinner），错误设置 `error` 但保留旧 docs/folders，后续成功刷新清除错误恢复；`_mergeOpenDocumentMeta` 用已打开 tab 较新 `meta.updatedAt` 覆盖旧 worker 快照；`setFolder` 相同值/筛选 no-op 避免重复请求；与阅读进度加载的 generation/首帧对账配合不变。注意 `loading=false` 仅在 `catalogGeneration` 仍匹配时写入，避免陈旧进度请求提前结束 loading。Alpha.13 未改该控制器（`editor.recentColors` 由编辑器按需读写，不经资料库目录）。
- `features/editor/editor_controller.dart`：单文档编辑器状态：
  - 懒加载当前页；`_pageCache` 是 LRU，最多 16 个 `PageModel`（总是淘汰最旧非当前页）；资源加载交给 `AssetImageCache`/`BookVectorCache`。
  - **Alpha.13 笔刷预设与最近颜色**：`applyBrushPreset(BrushPreset preset)` 调用 `preset.color`/`preset.width` 只更新当前笔槽位（笔工具/形状等用笔槽；荧光笔工具用高亮槽），不切换 `EditorTool`/`shapeKind`，保留压力曲线/透明度/选择/历史/待保存/`SaveStatus`，不写 `recentColors`；`List<Color> get recentColors` 返回不可变快照；`initialize()` 以 try/catch best-effort 读取 `editor.recentColors`（只读允许，失败为空）；`setActiveColor` 先跳非不透明色，颜色生效后记录最近颜色（已在首位不写，否则移到最前/去重/截断 8），仅 `!readOnly` 时 `repository.setSetting(editorRecentColorsKey, value)` try/catch 持久化，异常吞掉绝不影响颜色动作/通知/pending/历史/undo/`SaveStatus`；设置值来自 `encodeRecentColors` 失败（null）时不写。**Alpha.13 未改变**既有工具、形状样式、文本/正文样式、additive/全选/对齐/分布/z-order、页面背景、异步打开资产/附件与缩略图精确失效。
  - **Alpha.12 工具/编辑（保留）**：`EditorTool.shape`（`shapeKind`/`setShapeKind`/`addShape`，见 §4.3/`ink_geometry.dart`）；`updateTextElementStyle`（锁/隐藏层拒绝，clamp 字号 `4..200`、行高 `1..3`、透明度 `0..1`，非有限忽略，保留 markdown，修复损坏文本几何为有限最小 `40×24` 且限页界/无限画布界，单次历史 label `text`）；`updateBodyStyle`（拒绝 infinite/book 源页通知 `body_no_book_source`、无 body false、book 笔记页可改，保留 markdown/几何，单次历史 label `body`）；`additiveSelection`/`setAdditiveSelection`（仅 UI 状态，初始化/离开选择工具重置）、`selectAt(...,{additive})`（additive 点选切换、空白保留）、`selectByPolygon(...,{additive})`（additive 并集永不移除）、`selectAll()`（可见未锁元素，只读允许）；`alignSelection`（≥2，按 `visualBounds` 联合边界 6 向，单次历史 `arrange`）、`distributeSelection(horizontal:)`（≥3，保持两端、等间隙/可负重叠，单次历史 `arrange`）、`bringSelectionToFront`/`sendSelectionToBack`（仅所属可见未锁图层内重排、保留相对顺序、仅 `elementOrder` 变化，单次历史 `arrange`）；`canChangePageBackground`/`setPageBackground`（同值/无页 false，book 源页通知 `book_source_immutable`，paged/infinite/book 笔记页 `_applyPageChange(label:'page_background')` 并同步 summary `background`）；`openAsset`/`openAttachment` 异步提取到唯一 `meowo-open/<docId>/<uuid>/<safeName>`（提取前后 disposed 检查、只读允许、错误传播）；页面/结构编辑仅按受影响页 id 失效缩略图（`_applyPageChange`/实时提交 `invalidatePage`，结构增删/撤销失效新增/删除页 `invalidateKeys`，重排像素不变不失效），仅 dispose `clear()`。
  - 工具：pen / highlighter / eraser（像素切分或整笔）/ select（点选、框选、套索、移动、角柄缩放、复制粘贴删除；Alpha.12 additive/全选/排列）/ **textSelect**（书籍文本选择：按字符 quad 命中、单词/跨行/反向拖动、复制按行 `\n` 拼接、手柄/高亮由 live overlay 绘制；只读可用，不写 `PageModel`/历史/保存/导出）/ hand（平移、翻页滑动）/ shape（折线形状，见上）。切工具/翻页/退出阅读模式/dispose 清除文本选择。
  - **阅读模式与续读**：book 文档 `initialize` 默认 `readerMode=true` 且工具为 hand（非 book 保持原行为）；从 `reading.<docId>` 恢复位置（先 pageId、再有效 pageIndex、否则 0；不阻塞阅读/损坏忽略）；页面成功导航或结构变更后若可写则 best-effort 写回（写失败不影响阅读/保存；只读不写）；`setReaderMode(bool)`。
  - **阅读资源**：`loadReaderInfo({refresh})` 懒加载 `getBookReaderInfo`（in-flight 去重/缓存/generation/dispose 防护；公开 `readerInfo`/`readerInfoLoading`/`readerInfoError`，只读允许）；当前源页文本层+链接经 `getBookPageReaderData` 按当前页 ±1 批量预取，bounded LRU 12 页（总是保护当前源页、按 source index 记录失败不重复重试、generation/已销毁丢弃过期结果）；`vector_unavailable` 静默标记不可用并清缓存/选择；笔记页不做源文本读取；源页↔文档页通过非笔记页 `sourceIndex` 动态映射（笔记页会移动页号）；`goToSourcePage`/`goToBookLink` 导航成功且加载页后 true，flush 失败/越界 false 不破坏保存状态；公开 `currentTextLines`/`currentBookLinks`/`textLayerLoading`/`currentTextLayerError`。
  - **书内搜索**：`searchInBook(query)` trim/空清空、generation 防过期、dispose 不通知，只读允许；`clearBookSearch`；搜索由 UI 250 ms debounce/Enter 触发（controller 立即发请求）；公开 `bookSearchQuery`/`bookSearchStatus`/`bookSearchResult`/`bookSearchError`/`activeSearchMatchIndex`/`currentPageSearchMatches`；`goToSearchMatch(index)`/`nextSearchMatch(forward)` 按非笔记源页映射导航并维护 active；保存失败/页面加载失败返回 false 保持状态；搜索高亮仅 live overlay。**Alpha.13**：仓库固定 `mode:'auto'`，结果可带 `BookSearchMode.storedText`（`textOnly`）；回退匹配 `quads` 为空不参与当前页高亮绘制，但匹配计数/分组/源页映射/活跃索引/跳转逻辑不变；UI 依据 `textOnly` 展示提示，控制器不持久化搜索模式/结果。
  - **书签**：初始化/`reloadBookmarks` 从 `bookmarks.<docId>` 加载并防御解码（损坏→空、过滤不存在 pageId/重复）；`bookmarks`/`isPageBookmarked`/`isCurrentPageBookmarked`；`toggleBookmark`/`setBookmarkLabel`/`removeBookmark` 同步写设置，成功返回 null，失败返回稳定错误码（`bookmark_limit_reached`/`invalid_bookmark_label`/`bookmark_not_found`/`workspace_read_only`/`storage_failed`/`page_not_found`）且不改变内存状态；空白 label 规范化为 `''`；只读可读禁写；删除页/结构变更/重排清理孤儿书签并 best-effort 写回（失败不破坏页面操作），撤销/重做按位置恢复并再次清理。
  - **页面重排**：`canReorderPage(index)`（可写、非 infinite、≥2 页、索引有效；book 仅笔记页可移）；`reorderPage(from,to)` 生成最小 `pageOrder` `SaveBatch`（含 `_pending` 合并/保存调度/undo-redo），按 pageId 保持当前页/活动图层（无效时回退首层）/选择，book 防御性校验源页 ID 子序列相对顺序且源页固定；不因重排清空按 pageId 键控的缩略图；失败/只读/disposed 返回 false。
  - 历史：`_HistoryEntry` 保存变更前后页模型引用与闭包；上限 100 步或 48 MiB（权重覆盖增删/修改元素、正文、图层属性）；结构操作/页面编辑/擦除手势/变换/重排均可撤销重做。
  - 持久化：650 ms debounce + 3 s 最大延迟；`_applyPageChange`/实时手势经 `diffPage` 进入 `_pending`；`_saveNow` 替换 accumulator 后调用仓库；失败恢复 pending、`SaveStatus.failed`、`notice('save_failed')`；切换页/标签/返回/导出/生命周期/退出前 `flush()`；导航前先提交未结束的擦除/选择变换；`goToPage` 加载失败保持原页；`dispose` 后拒绝所有变更/flush，异步资产插入在销毁后回滚删除。
  - 快路径/一致性：`_pruneSelection` 空选择 early return；`_assetIdsFor` 按页对象 identity 缓存可见资源 ID；实时擦除增量维护 `PageSummary.annotationCount`（并与页模型/undo/redo 同步）；`_updateSummaryForPage` 同步 `hasBody`/`annotationCount`。
- `features/editor/brush_presets.dart`（Alpha.13，新文件）：`enum BrushPreset { fine, standard, bold, highlighter }` 及 `width`/`color`/`isHighlighter` 扩展：Fine 1.5 pt、Standard 2.5 pt、Bold 5.0 pt 用 `AppColors.ink`；Highlighter 14.0 pt 用 `AppColors.highlighterPalette.first`；`penBrushPresets = [fine, standard, bold]`、`highlighterBrushPresets = [highlighter]`。
- `features/editor/asset_cache.dart`：`AssetImageCache` 将资产提取到临时文件，使用 `ImmutableBuffer.fromFilePath` + `ImageDescriptor` 从文件流式解码（不整文件 `readAsBytes`）；单图像素上限 `128 MiB/4 ≈ 33.5M` 像素，超大图按比例降采样；LRU 上限 48 张 / 128 MiB，解码并发限 4（`_AsyncLimiter`）；desired 集合/过期加载在提取或解码前丢弃，pins/`AssetImageLease` 保护正在渲染/导出的图像（lease 释放后恢复淘汰，pinned 不淘汰）；延迟 800 ms 释放退化帧（retired 恢复取消计时器）；dispose 立即解决未完成 future、等待 limiter idle 后延迟清理临时目录且不通知已销毁监听；真实失败缓存、陈旧失败不污染重试；隐藏图层资源不加载，图层显示后重新 retain/load。**Alpha.12**：提取阶段改用 `await repository.extractAssetAsync(...)`（仍在 limiter 槽内），await 前后均检查 disposed/stale；异步提取失败仅在非 stale/非 disposed 时缓存失败，dispose 等待在途提取/解码 limiter idle 后才删除缓存目录。Alpha.13 未改。
- `ink_geometry.dart`：`kInfiniteCanvasBounds`/`kInfiniteEmptyExportBounds`、`normalizePressureCurve`、几何/擦除辅助；**Alpha.12** 新增 `ShapeKind { line, arrow, rectangle, ellipse }` 与 `shapePolyline(kind, start, end, {minimumExtent=2.0, arrowHeadLength=12.0, ellipseSegments=64})`：非有限坐标/负参数/null；宽高均 `< minimumExtent` 返回 null；line 2 点；arrow `[start,end,wingA,end,wingB]`（28°，头长 clamp `[max(arrowHeadLength,0.22*d),0.45*d]`，`distance<=0` 拒绝）；rectangle 5 点闭合（min/max 归一化）；ellipse 闭合 `segments+1` 点（`ellipseSegments<3` 返回 null）；零宽/高保持有限退化。形状作为普通 `StrokeElement` 保存，无新元素 kind/schema；画布 live preview 由 `CanvasView` 绘制，不进入静态 Picture/导出（`addShape` 成功后导出为普通矢量笔迹）。
- `features/editor/book_vector.dart`：SVG 解析为 `ui.Picture`，`BookVectorPage` 带 disposed 防护；`BookVectorCache` 有界 LRU，硬上限默认 3（active `_pages` + retired `_retired` 合计）、同 key 去重、retire grace 500 ms（避免翻页过渡期释放正在绘制的 Picture）、最近页 retired 可恢复、当前/desired 页保留、过期/销毁结果丢弃、解析返回 null 标 unavailable、真实失败不污染重试；解析失败保留 PNG 回退。
- `features/editor/page_thumbnail_cache.dart`：串行/按 key 去重渲染缩略图，默认 32 项**真 LRU**（命中/peek 更新 recency）；按 key generation + 全局 epoch 使 `invalidate`/`invalidatePage`/`invalidateKeys`/`clear` 作废在途结果（陈旧完成返回 null、不缓存）；任务异常不缓存；`clear` 保留历史行为把已启动任务结果返回原调用方但不缓存。Alpha.12 中 `EditorController` 改用 `invalidatePage`/`invalidateKeys` 精确按受影响页失效（页编辑、实时提交、撤销/重做、页面增删/复制/恢复），重排页面像素不变不失效；只有 `dispose` 调用 `clear()`。

### 4.3 画布与渲染

- `canvas_view.dart`：原始 `Listener` 手势（鼠标/触控/笔）；双指缩放平移、滚轮缩放、中键平移、手型平移/翻页滑动阈值、选择变换、套索、绘制/擦除实时预览、文本选择（`textSelect` 工具：点按/拖动/反向跨行、字符 quad 命中与手柄）以及阅读器链接点击/边缘翻页/中央切换 chrome。页面/世界变换与无限画布范围约束；视口 resize/旋转时保持缩放中心并重新居中（短横屏自适应边距）；`CanvasViewState` 暴露 `worldToScreen`、`pagePixelRect`、`panByScreen`、`zoomBy` 供测试、键盘与导出使用。**Alpha.12**：形状拖拽在画布用 `shapePolyline` 实时预览（`inProgressPoints`/压力 1.0/非高亮），抬起 `addShape`；右键/额外触点/pinch/切工具/取消清空预览与手势，palm/第二指 pinch 取消；最小拖拽长度随缩放自适应为 `max(2.0, 4.0/max(scale,0.001))`，形状手势记录发起页 `_shapePage` 并在 build/move/up 按 `PageModel` identity 复核，切页取消预览/手势且不提交旧页；退化拖拽由 `addShape` 拒绝；不改既有 freehand/高亮/橡皮/选择手势。选择工具支持 `additiveSelection` 或 Shift/Ctrl/Meta：additive 下不启动移动/手柄缩放，点击使用 pointer-down 点走 `selectAt(additive:true)` 切换、拖动套索走 `selectByPolygon(additive:true)` 并集；非 additive 保持旧行为。**Alpha.13**：搜索高亮绘制只在匹配 `quads` 非空时进行；`storedText` 回退空 quads 不绘制高亮、不崩溃，live overlay 清空路径与既有搜索一致。
- **阅读模式输入**：hand 工具点击先命中当前页 `BookLink`（内部链接跳源页、外部链接交 UI 显示安全 URL 复制对话框，不自动打开）；非无限且 fit 缩放下点击左右边缘（视口宽 18% clamp 64–120 px）翻页；中间点击调用 `onReaderChromeToggle`；阅读模式跨页保留 `_zoom`（分页缩放 1–8×，翻页仍保持缩放）；`Ctrl/Cmd+滚轮` 以指针为中心缩放；普通滚轮/触控板在 fit 页按 24 px 累积 + 280 ms 节流翻页，缩放/无限画布里平移；键盘 `PageUp/PageDown` 翻页、阅读模式 `Space/Shift+Space` 翻页、`+/-/0` 缩放/适应、`Ctrl/Cmd+F` 书内搜索、`T` 文本选择、`H` 手型、`Esc` 清选择/搜索/显示隐藏 chrome。
- 输入隔离：活动非触摸指针（stylus/invertedStylus/mouse）期间忽略 touch 指针（基础掌拒隔离，不是完整掌拒）；鼠标右键/非主键忽略；双指 pinch 正确取消当前笔画/擦除/选择/文本选择手势并在剩余一指抬起后保持跟踪；canvas 请求焦点，键盘方向键平移 40 px、`+/-` 缩放、`0` 适应页面。
- 高亮笔：画布/PNG/缩略图 `page_painter.dart` 使用普通 `source-over`（alpha `0.38 × opacity`），不再使用 `BlendMode.multiply`，避免 Android Impeller/GLES 光栅线程卡死；PDF 导出中高亮仍以路径 + 0.32×opacity + PDF Multiply 绘制（真机未确认视觉差异）。
- `page_painter.dart`：画布、缩略图、PNG 与 PDF 叠加层共用排版：纸张/横线/方格/点阵、Markdown 纯文本、图片裁剪/旋转/翻转、附件卡片、压力曲线、书页背景（SVG 或 PNG）。Alpha.11 将 Markdown 正则提升为顶层常量，`paintStroke` 直接遍历 `StrokePoint`（不每笔构造临时点/压力列表、默认曲线复用常量）；绘制像素输出测试保持不变。
- 静态画面缓存：`CanvasViewState._pictureFor` 以 `_StaticSceneKey`（`DocumentKind`、paper 身份、brushes 身份、`PageModel` 身份、`BookVectorPage` 身份、图片资产 token 列表）录制整页/无限画布 `ui.Picture`；**忽略 `DocumentMeta` identity/标题/`updatedAt`**，因此重命名/保存时间变化不重录；实时笔迹/选择框/套索、文本选择 quads/手柄、搜索高亮与链接覆盖层只在 `_CanvasPainter` live overlay 绘制，绝不进入静态 Picture、`PageModel` 或导出；`shouldRepaint` 按上述引用/列表相等精确比较。UI 审查收尾加固：切换 tab/控制器重置缩放不泄漏到另一文档；分页平移/缩放 clamp 页面不离开视口；反向与点词选择手柄拖动修复；缩放状态下手型点击仍可切换 chrome/激活链接；书内链接命中仅 `readerMode && book` 的可见区域。
- `page_render.dart`：`renderPagedPagePng`、`renderInfiniteRegionPng`、`renderPageOverlayPng`（PDF 叠加层约 300 DPI；单页 ≤8192 边 / ≤32 MP）；`pageNeedsOverlay` 判断源页是否含栅格内容；`region` 支持无限画布裁剪导出；导出使用 `loadImagesLeaseForPage`/`loadManyLease` 并 `finally release`。

### 4.4 PDF 导出管线（统一）

1. UI 先 `flush()`；积分/导出互斥在 UI 与 `PdfExportJob` 双层防护（运行中禁止返回/二次导出，进度对话框 `PopScope(canPop:false)`）。
2. Dart 逐页加载 `PageModel`，在 300 DPI 上限内渲染叠加层 PNG：
   - 普通书页/笔记页：纸张背景 + 正文 + 文本/图片/附件（不画笔迹/荧光笔）；
   - 源 PDF 页：透明背景，只画正文/文本/图片/附件（无则跳过叠加层）。
3. 源 PDF 临时提取（仅存在源页、≤128 MiB、未加密、`vector=svg`）供 MuPDF 打开；>128 MiB/加密/EPUB 不提取源 BLOB，强制 PNG 页回退。
4. C++ `build_book_pdf` 逐页写 PDF：
   - 源页：`fz_run_page` 重放页面内容与可见注释/表单外观，FlattenDevice 将文字转为轮廓路径并丢弃结构/ActualText；复制页面盒/旋转/UserUnit/Group 属性；叠加层（源页透明）与矢量笔迹按显示坐标变换一次；源页无头/损坏按页回退 PNG；
   - 普通页/笔记页：页面框 + 叠加层在下 + 矢量笔迹在上；
   - 单页失败回退存储 PNG（≤64 MiB）并报告 `fallbackPages[{pageNumber,reason,detail}]`；`prepare_overlay`/`append_overlay_image` 对空/缺失/非普通/不可读/嵌入失败产生兼容字符串警告；取消在导出开始、源提取、页循环、MuPDF 设备回调（10 ms 节流）、笔迹路径循环与最终保存后检查；
   - 先写目标同目录 `.tmp-<id>` 临时目标，`pdf_save_document` 后若检测到取消则删除临时目标返回 `cancelled`；成功后通过 `publish_temp_file` 按 `overwrite` 语义原子发布（`overwrite=false` 不覆盖；目录/符号链接/普通文件规则同 §3.3）；取消/失败不触碰已有目标，临时文件由 `TempPath` 清理。
5. 导出进度文件为尽力而为（核心 `.tmp` 替换；Dart 轮询忽略解析失败），取消文件存在即协作取消；导出报告展示实际页码、PNG 回退原因/细节与警告；Dart `localizedPdfWarning` 将核心历史英文/中文警告字符串按已知模式本地化，未知警告原样显示。
6. 无源页文档（paged/infinite）也走同一导出管线；不使用 Dart `pdf` 包。

### 4.5 书籍导入与书内搜索

- `probe_book`（MuPDF）→ 按内容识别 PDF/EPUB（`%PDF-` 头或 `PK\x03\x04`+`application/epub+zip`；**不依赖扩展名**），扩展名/类型不符返回 `book_open_failed`/`book_import_failed`；密码错误/缺失分别 `book_password_invalid`/`book_password_required`；owner-only 加密（无用户密码）仍标记 `encrypted=true` 并走 `raster`/`encrypted_pdf`。
- `import_book`：
  - 源文件必须普通可读文件、≤512 MiB；流式写入 `book_source` 资产；
  - 元数据标题/作者/格式动态读取（≤64 KiB/字段，UTF-8 安全复制，不截断多字节字符）；
  - MuPDF 逐页渲染 96 DPI PNG（最长边 ≤5000 px）与提取文本（≤256 KiB/页，UTF-8 安全截断作为搜索文本）；页面宽高取 `fz_bound_page` 显示边界（含裁剪/旋转）；保存为 `book_page` 资产；
  - 矢量模式仅用于 ≤128 MiB、未加密、源为 PDF 的文件；EPUB/加密/超阈值分别记录 `epub_fixed_page`/`encrypted_pdf`/`large_source_raster`；
  - 导入时各页（含 raster/EPUB 回退）提取文本 ≤256 KiB 写入 `pages.text_content`（UTF-8 安全截断），用于资料库目录搜索、Page Text 展示与 **Alpha.13 非矢量书的已存文本搜索回退**；阅读器结构化文本层/outline/links 仍仅支持未加密矢量 PDF（见 `protocol.md §5.1`）；无 OCR，扫描/图片页 `text_content` 可为空；
  - 临时文档 `.import-<id>.meowo`（journal DELETE）逐页事务提交，进度 `rendering→saving→done`；完成后 `publish_temp_file(..., overwrite=false)`，失败清理 `.import/` 渲染目录和临时文档；
  - 返回后主线程刷新目录并打开文档。
- `search_book_text`（Alpha.11 + Alpha.13 扩展）：`prepare_reader_book` 判断元数据资格（未加密矢量 PDF `vector=="svg"`、`book_source` 0<size≤128 MiB、`format=="pdf"`、`encrypted==false`）。`mode` 默认 `"vector"`（旧行为与错误不变）；`"auto"` 仅在资格成立时走向量路径并保留资格成立后的源打开/渲染错误（`source_open_failed`/`source_unavailable`/`text_layer_too_large`/`page_reader_failed` 等，不静默回退）；否则（EPUB/加密/超大/缺失源等）用已打开只读文档连接 `open_document_db(path,true)` 只 SELECT `pages` 中 `is_note_page=0 AND source_index IS NOT NULL AND source_index>=0` 并按 `source_index, page_index, id` 排序，跳过非整数/越界/负 `source_index`；绝不读取/提取源资产，不创建临时文件/目录。每页 `text_content` NULL 当空、UTF-8 清理并按标量 256 KiB 截断；查询与页面各自将 Unicode 空白/控制符折叠为单个 ASCII 空格并 trim（沿用 `mupdf_reader.h` 内部 `is_fold_space_or_control`/`is_query_space_or_control` 集合），仅 ASCII A–Z 大小写折叠，字面量 KMP 页内不重叠匹配（`%`/`_`/正则字符按字面，不跨页、不搜笔记页/正文/标题/作者/批注/注释/表单）；snippet UTF-8 安全、无 NUL、空白/控制符折叠、≤160 Unicode 标量（≤640 UTF-8 字节）居中以匹配为中心的连续窗口并保留原大小写；全局 200 命中（第 201 个截断 `truncated=true`，恰好 200 为 false）；扫描前/每页/折叠与匹配中（约每 4096 标量）检查 `cancelPath`；取消清空 matches 并带 `mode`；无任何非空存储文本抛 `vector_unavailable`（消息 `Book has no stored searchable text`），有存储文本零命中返回成功空结果。确定性取消测试钩子仅在 C++ 测试内部（无 ABI/协议暴露）。
- `import_markdown`：读取普通 UTF-8 文件 ≤8 MiB（非法 UTF-8/目录/FIFO -> `file_unreadable`；超限 `file_too_large`），写入临时文档 `.create-<id>.meowo`（1 页，支持可选 `paper`，默认 A4），发布后同步 catalog；`progressPath` 目前被接受但不写进度。
- 旧工作区检测/归档见 §3.1；归档包含 `workspace.sqlite*`（含 journal）、`documents/`、`.import/`，失败回滚。

## 5. 内存与性能策略

| 资源 | 策略 |
|---|---|
| PDF/EPUB 源文件 | 文件路径 + 1 MiB 分块 `zeroblob`/`sqlite3_blob_write`；提取用 `extract_asset_to_file` 到临时文件（不整文件字符串/base64） |
| 页面模型 | 仅加载当前页；控制器 LRU 16 页（淘汰非当前最旧页）；`annotationCount`/资源 ID 按模型身份缓存 |
| 阅读文本层/链接 | 仅对矢量书源页按需批量加载，每批当前源页 ±1，bounded LRU 12 页（保护当前源页），generation 丢弃过期结果；失败页记录不反复重试；不持久化、无 sidecar、无全本缓存 |
| Reader info / outline | 每编辑器惰性加载一次（可在途去重/refresh 替换），节点/深度/字段有界；过期回调丢弃；不落盘 |
| 书内搜索 | 矢量路径：每次查询由原生 MuPDF 逐页临时提取结构化文本搜索（单页字符/行/字节上限），最多 200 命中；无 FTS/索引落盘；取消文件协作检查 + `TempPath` 清理临时目录。Alpha.13 已存文本回退：只读已打开文档 DB 扫描源页 `text_content`（每页按 256 KiB 标量边界截断后折叠/匹配），不读源资产、不建临时文件/目录，单次最多 200 命中，取消检查贯穿；无持久缓存/FTS |
| 图片资产 | 提取到临时文件（Alpha.12 `AssetImageCache` 在 limiter 槽内异步 `extractAssetAsync`）后 `ImmutableBuffer.fromFilePath` + `ImageDescriptor` 流式解码；单图上限 ~33.5M 像素；LRU 48 张/128 MiB，解码并发限 4，stale 加载丢弃，pin/lease 保护，延迟 800 ms 释放/优雅 dispose；`openAsset` 每次唯一 `meowo-open/<docId>/<uuid>/<safeName>`（无自动清理策略） |
| 矢量页 SVG | 有界 LRU 总 3 页（active+retired），retired grace 500 ms 内可恢复；加载/解析异步，失败保留 PNG 回退 |
| 缩略图 | 按 key 去重串行渲染，32 项真 LRU；per-key generation + epoch 失效在途结果；Alpha.12 仅按受影响页失效，dispose 才全清 |
| 资料库目录 | Alpha.12：`list_documents`/`list_folders` 在只读 worker isolate 执行，WorkspaceController latest-wins generation；旧 docs/folders 在加载/错误期间保留；docs+folders 原子应用；不缓存持久索引（schema v2 不变） |
| 编辑器偏好 | Alpha.13 `editor.recentColors`：最多 8 色/≤256 UTF-8 字节的小 JSON 设置，运行时仅保留不可变颜色快照；设置读写失败吞掉，不参与缓存/索引/FTS |
| 撤销历史 | 不可变模型共享未变元素；保存变更页前后引用；100 步/48 MiB（含原地修改/正文/图层权重） |
| 保存 | 实体级增量 batch（identity/正文比较快路径、每笔不重建临时列表/正则提升）；不重写整篇文档 JSON；单条笔迹/文本保存通常数毫秒 |
| PDF 导出 | 逐页渲染叠加层与写入；MuPDF 不把整本源 PDF 读入内存；源 PDF 临时文件；目标同目录临时文件 |
| 搜索（资料库） | 每文档 `search_text` 缓存于 workspace catalog，汇总标题、书标题/作者、正文与 `text_content`（PDF/EPUB 提取文本）、文本元素 Markdown、附件名、非书籍内部资产名（上限 8 MiB）；LIKE 子串匹配（非 FTS5）；排序支持 Recently opened（`last_opened DESC, id DESC`） |

## 6. 错误与恢复

- C++ 抛出 `CoreError(code, message)`；C ABI 转成 JSON `{"code","message"}` 写入 `char** error`（malloc，Dart `meowo_free`）。错误字段经 UTF-8 清理；请求非法 UTF-8/空请求/JSON 过深/解析失败为 `bad_request`；非预期异常为 `internal_error`；响应序列化失败为 `internal_error`。
- Dart `MeowoException(code,message)`；`l10n/error_text.dart` 映射已知核心/平台错误码（含阅读器 `source_open_failed`/`source_unavailable`/`text_layer_too_large`/`page_reader_failed`/`outline_load_failed`、书签 `bookmark_limit_reached`/`invalid_bookmark_label`/`bookmark_not_found`、`workspace_read_only`/`storage_failed` 等）；`fallbackReasonText` 也映射 `source_open_failed`，未知显示 `fallbackUnknown`/“Unknown reason”；`localizedPdfWarning` 对核心历史警告字符串做兼容模式本地化，未知原样显示。阅读/搜索结果/批注数单复数由 `l10n/count_text.dart` 的 `searchMatchCountText`/`annotationCountText` 等辅助统一处理。UI 审查收尾（`ses_d716b6403ffeliCNKsw6H5jLSO`）修复已集成并有 15 个新测试；最终验证/测试见 `testing.md`。**Alpha.12**：新增控制器通知 `body_no_book_source`（infinite/book 源页禁止正文样式）、沿用 `book_source_immutable`（book 源页背景等不可改）、`layer_locked`/`layer_hidden`；`extractAssetAsync`/`listDocumentsAsync`/`listFoldersAsync` 错误保留原生码或非法响应 `bad_core`；无新增原生错误码。**Alpha.13**：`search_book_text` 无新增原生错误码（回退无文本沿用 `vector_unavailable`，消息 `Book has no stored searchable text`；非法 `mode` `bad_request`）；`listAssetsAsync`/`deleteAssetAsync` 保留原生错误并严格解析畸形响应为 `bad_core`；`AttachmentsSheet` 复用既有错误本地化键展示 `asset_in_use`/`asset_protected`/`asset_not_found`/`save_failed`/`workspace_read_only`；`editor.recentColors` 设置读/写失败静默忽略不产生通知。
- UI 操作统一 `showErrorSnackBar`（`errorContainer` 背景 + `onErrorContainer` 文字）或底部弹层内错误对话框；编辑器通知（图层锁定/隐藏、层数/页数上下限、源页不可改/正文禁用、只读、保存失败、页面加载失败）通过 `EditorController.notice` + `EditorScreen` 本地化展示。
- 保存失败：不清空 pending、不切页/关闭/导出；状态栏显示错误并可点击重试；`PopScope` 返回/退出先 flush，失败阻止离开并提示。
- 应用生命周期：Android `paused/hidden` 自动 flush 当前 tab；退出请求先 flush，失败取消退出（桌面平台）。Android 进程级 `MeowoApplication` 复用单一 FlutterEngine/Dart isolate/核心句柄，Activity 销毁重建不产生第二个工作区句柄，真实第二进程仍由 flock 判定只读。
- 崩溃/异常一致性：首次可写打开修复目录 catalog；文档损坏保留 catalog 元数据不清空；隐藏临时文件/`.import/` 在下次可写启动清理；原子发布策略避免半成品覆盖已有用户文件；删除文件失败时保留 catalog 与文件。

## 7. 扩展指南

- 新增核心操作：在 `Workspace` 声明/分发 → 实现于 `workspace.cpp`/`book_ops.cpp`（阅读提取细节放 `mupdf_reader.*`）→ 只读 op 更新白名单 → 更新 `protocol.md` → 增加 C++ 测试 → Dart `MeowoRepository` 类型化封装（慢/重提取放 worker）→（如涉及 UI）controller/widget test。若加 worker 写操作，必须同步 Dart `_workerWriteOps` 与只读拦截测试。
- 只读阅读扩展原则：不改变 schema v2、不新增持久缓存/sidecar/索引；源文件流式提取到临时目录并清理；所有返回值/字段有上限且 UTF-8 安全；display 坐标不二次变换；不尝试密码、不自动执行外部动作、不把 OCR 当作可用能力；非矢量回退只读已存储文本、不提取源资产/不建临时文件。
- 新增元素类型：`models.dart` sealed 分支 + `page_painter.dart` 绘制 + `diffPage` 自动覆盖 → C++ `validate_element_payload`/`collect_strokes`/overlay 逻辑（如需要）→ 协议/格式文档。
- 新增 UI 文案：同时加入 `app_en.arb` 与 `app_zh.arb`，运行 `flutter gen-l10n`，提交生成代码；错误码/警告若新增，同步 `error_text.dart` 与测试。
- 数据库/协议改动：更新 `format.md`/`protocol.md`、版本常量（当前 v2）与迁移/归档策略、回归 fixture；破坏性格式变化必须新库迁移/归档，不得就地破坏旧文件。

## 8. 已知限制（架构相关）

- 无 Windows 工程/Windows Ink。
- 阅读器结构化目录/实时文本层/选择/链接仅支持未加密矢量 PDF 且源 ≤128 MiB（`vector=svg`、`book_source` 有效）；EPUB、加密 PDF、>128 MiB PDF 返回明确不可用 `reason` 或 `vector_unavailable`，只用 PNG 页面。**无 OCR**（扫描/图片页无文本层、无搜索命中、无选择；Page Text 只展示导入时存储的 `text_content`，可能为空），不搜索批注元素/注释/表单；无跨页搜索命中。
- **Alpha.13 已存文本搜索回退限制**：仅扫描导入时保存的非笔记源页 `text_content`（每页 ≤256 KiB；NULL/非法 UTF-8 清理截断）；仅 ASCII A–Z 大小写折叠（不做 Unicode/全角/变音符折叠），Unicode 空白/控制符折叠为单空格并 trim，字面量 KMP 页内不重叠（`%`/`_`/正则是字面量）；不跨页、不搜笔记页/正文/标题/作者/附件名/批注/注释/表单；回退匹配 `quads: []` 无坐标/页内高亮，与矢量 MuPDF 搜索语义不完全等价；无任何存储文本返回 `vector_unavailable`（`Book has no stored searchable text`）；矢量合格源打开/渲染失败保持原错误不静默回退；取消不返回部分命中；内部确定性取消测试钩子仅 C++ 测试用（无 ABI）。
- 阅读位置/书签/最近颜色存于工作区 `settings`（`reading.<docId>`/`bookmarks.<docId>`/`editor.recentColors`），不在 `.meowo` 快照中；损坏/非法值宽容忽略（书签跳过非法项，最近颜色清空），只读会话不写；`schema v2` 无新表/FTS/持久缓存；Alpha.13 仍为 v2（无元素 kind/schema/原生 op/错误码变更；`editor.recentColors` 全局设置不加入 purge 清理）。
- **Alpha.13 笔刷预设/最近颜色限制**：固定内置 4 项（无自定义预设编辑）；应用预设只更新当前槽位 color/width，不切换工具/shapeKind、不改压力曲线/透明度/历史/保存状态、不写最近颜色；`editor.recentColors` 最多 8 不透明色/≤256 B 紧凑 JSON v1，损坏宽容清空，设置失败吞掉且不影响颜色动作/保存/通知，非不透明色不记录/不持久化，跨已打开标签不实时同步，不进入 `.meowo` 快照；颜色对话框不新增可见 `pt` 文本（宽度在 Semantics value）。
- **Alpha.13 异步附件限制**：`listAssetsAsync` 只读 worker 允许（不在 `_workerWriteOps`），`deleteAssetAsync`/`delete_asset` 在 `_workerWriteOps` 只读仓库前置拒绝、原生 `require_writable` 仍兜底；同步 `listAssets`/`deleteAsset` 保留；严格响应解析畸形 `bad_core`；`AttachmentsSheet` 加载/错误/重试保留旧行、`save_failed` 阻止读取陈旧元数据、删除确认/复核/flush/竞态错误本地化、busy/opening 守卫；`meowo-open` 临时目录自动清理明确延后（外部 viewer 可能仍持有、Android 二次 staging、既有失败测试期望保留目录）。
- **Alpha.12 形状/样式/背景限制**：形状是折线 `StrokeElement`，无填充、无端点/手柄/顶点编辑/虚线/阴影，箭头靠 retraced 折线；画布最小拖拽长度随缩放自适应且切页按页面身份取消预览/手势；文本/正文样式控制器字号 `4..200` 与 UI `8..72` 不同，行高 `1..3`、透明度控制器与 UI 均 `0..1`（UI 百分比滑杆 20 档）；正文样式不支持 book 源页/infinite（`body_no_book_source`），book 源页背景不可改（`book_source_immutable`，仅笔记页可改）；文本/正文/背景对话框 await 后复核页面/元素/body 身份与可写状态。
- `extract_asset` 同步 API 仍保留在主线程（UI 路径改用 `extractAssetAsync` worker，只读工作区允许）；大附件提取同步 API 可能阻塞 UI，`openAsset` 唯一 `meowo-open` 临时目录尚无自动清理策略；原生 `asset_corrupt` 提取正/负路径由原生 GTest 覆盖（损坏 BLOB/元数据不一致保留已有目标并清临时文件），Dart `extractAssetAsync` 集成覆盖缺失资产、目录/符号链接目标与只读提取，未单独在 Dart 构造损坏 BLOB；原生 worker 只读回退在只读目录/文件带 `-wal/-shm` 旁文件时仍可能 `workspace_unavailable`（不丢 WAL 帧、不触碰 sidecar）。
- `AssetImageCache` 已流式解码但解码后的 `ui.Image` 仍占原生/GPU 内存；并发解码限 4/stale 丢弃/lease 保护不能消除大图内存本身。
- C++ 导出警告保留历史字符串，UI 只兼容映射已知模式；未知回退原因显示 unknown。
- 高亮笔 source-over、返回退出同进程重开/force-stop 持久化、附件 FileProvider 打开与 SAF 实际文件名已在 **Alpha.10 x86_64 模拟器**历史复测通过；**Alpha.11 已在 x86_64 审计模拟器用临时 x86_64 APK 实测通过关键阅读流程**（阅读模式/chrome/点击翻页、搜索命中/高亮/跳转、嵌套目录、书签标签/过滤、文本选择复制、内部/外部链接安全弹窗、Page Text、Pages 导航/过滤/插入笔记页/复制/删除确认、进度恢复、最近打开排序、同进程重开；证据见 `testing.md` §5.4，非真机/非 `dist` arm64 APK）——**这些均为历史，不覆盖 Alpha.13**；Alpha.12 历史记录亦不覆盖 Alpha.13；**Alpha.13 未在模拟器运行，真实 Android 真机仍未验证**（Linux 完整人工交互验收未执行）；200%/横屏与源页 PDF 人工回归、拖拽重排手势、压感/延迟/无障碍/arm64 性能仍未验证（基础掌拒仍仅活动笔/鼠标隔离 touch）；Alpha.13 已存文本搜索/笔刷预设/最近颜色/异步附件真机手感待验收。
