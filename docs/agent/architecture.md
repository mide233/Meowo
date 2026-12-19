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
        │  强类型模型（core/models.dart）
Repository（data/repository.dart）+ SaveBatch（data/save_batch.dart）
        │  Map/List/JSON（协议边界）
MeowoCore（core/meowo_core.dart） —— C ABI + ffi
        │  JSON 控制消息；资产/导出使用文件路径与进度文件
C++23 核心（packages/meowo_core/native）
  core.cpp → workspace.* → document_store.* / asset_store.* / book_ops.cpp
                              └───────────────┴─ mupdf_import.cpp / mupdf_export.cpp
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
| `src/workspace.*` | 工作区单例锁/只读打开、三态探测、旧格式归档及回滚、`invoke_mutex_` 串行、目录同步、文件夹/回收站/设置/搜索、资产与导出 op 入口 |
| `src/document_store.*` | 文档 schema v2 完整校验（列/主键/恰一行/JSON 元数据）、严格页/元素 payload 校验、UTF-8 标题截断、实体批次 `save_document`、不变量校验、快照导出 |
| `src/asset_store.*` | 流式 BLOB 写入/提取（1 MiB 分块）、512 MiB 上限、普通文件校验、事务内引用扫描、受保护资产与原子删除检查、资产列表 |
| `src/book_ops.cpp` | `probe_book`/`import_book`/`import_markdown`/`render_book_pages_svg`/`export_pdf` 编排、PDF/EPUB 内容识别、进度文件、取消检查点、叠加层/目标校验与发布 |
| `src/mupdf_import.cpp` | MuPDF 打开/密码与 owner-only 加密探测、96 DPI PNG+文本、动态 64 KiB UTF-8 安全元数据、按路径 SVG 渲染（内联字体 glyph `<use>`，24 MiB/页、48 MiB/批） |
| `src/mupdf_export.cpp` | 统一 PDF 导出：源页 `fz_run_page` 含注释/表单外观并压平去文字层；页面框/旋转/裁剪/UserUnit/Group 复制；矢量笔迹路径（高亮 PDF 仍 0.32 透明度 + Multiply）；叠加层校验/嵌入；取消轮询；临时目标输出 |

### 3.1 工作区打开、锁与只读

- 一个 `Workspace` 实例对应一个句柄；每个句柄用 `std::mutex invoke_mutex_` 串行化并发 `meowo_invoke`（同一句柄多线程调用安全串行）。
- 工作区写锁是根目录 `.meowo.lock` 的 POSIX `flock(LOCK_EX|LOCK_NB)`；拿不到锁（`EWOULDBLOCK`/`EAGAIN`）时以 `readOnly=true` 打开，而非拒绝启动。
- **可写打开**：连接使用 `WAL`、`synchronous=FULL`、`foreign_keys=ON`、5 s busy timeout；`take_lock=true` 且可写打开成功后执行 `cleanup_import_artifacts()` 与 `reconcile_catalog()`。
- **只读打开**：工作区与文档数据库连接使用 SQLite 只读打开并设 `PRAGMA query_only=ON; PRAGMA foreign_keys=ON;`，写操作由 `Workspace::invoke` 白名单与 UI 双重限制。
- **只读目录/WAL 回退**：`Database::open_readonly` 先以 `SQLITE_OPEN_READONLY` 打开；若失败且 `-wal`/`-shm` 均不存在，才尝试 `file:<percent-encoded-abs>?mode=ro&immutable=1` URI 回退读取（避免只读目录/WAL 初始化失败），**只要存在旁文件就绝不 immutable 打开**，以免静默丢失已提交 WAL 帧。
- **三态探测 `probe_workspace_db`**：`kValid`（application_id/user_version/完整表列与主键有效）、`kInvalidFormat`（版本/结构不匹配或 SQLite `CORRUPT/NOTADB/MISMATCH`）、`kUnavailable`（busy/locked、权限、I/O 等瞬时/不可用错误）。`kUnavailable` 一律返回 `workspace_unavailable`，不归档；只有确认旧/无效且可写持有锁时才归档。
- **旧工作区归档**：移动到根目录 `legacy-archive-<毫秒时间戳>/`（必要时加后缀），条目包括 `workspace.sqlite`、`-wal`、`-shm`、`-journal`、`documents/`、`.import/`；每个 rename 追踪并登记，任一失败逆序回滚已移动条目、删除空归档目录并返回 `workspace_archive_failed`；无条目时删除空归档目录且不记录 `legacyBackup`。
- **只读第二实例**：`workspace_info.readOnly=true`；白名单 op 见 `protocol.md §2`。`open_document` 在只读写句柄下不更新 `last_opened`。
- **worker（`acquire_lock=false`，`take_lock=false`）**：必须已有资料库目录和 `workspace.sqlite`，绝不创建目录/数据库、不归档旧格式、不执行 `reconcile_catalog`/`cleanup_import_artifacts`；缺失目录/数据库返回 `workspace_unavailable`，旧/无效格式返回 `workspace_format_unsupported`。

### 3.2 严格 schema、字段与路径

- **工作区 schema**：校验 `folders/documents/settings` 所有必需列与主键；目录接口校验全部请求字段 JSON 类型（字符串/布尔/整数/数字/路径）。ID 为 1–64 位 `[A-Za-z0-9_-]`；需要路径或显式校验的 ID（document id、pageId、folderId 查询等）非法返回 `bad_request`，资源查询型 ID 不匹配按对应 `*_not_found` 处理。
- **路径**：`require_path_field`/`optional_path_field` 拒绝含 NUL 字节或非法 UTF-8 的路径（`bad_request`）；目录/文件参数按来源区分普通文件、目录、符号链接与特殊文件（FIFO/设备），非法输入返回 `file_unreadable`/`file_not_found`/`file_write_failed`/`target_exists` 等稳定码。
- **文档 schema**：`validate_document_db` 校验 `document/pages/layers/elements/assets` 全部必需列与主键、`application_id`、`user_version`、`document` 表恰好一行、`kind` 枚举、文档标题有效 UTF-8、`paper_json/book_json/brushes_json` 严格 JSON 对象；读取页面/图元时严格解析 `body_json`/`data_json` 并核对行 `id`/`kind` 与 JSON 字段一致。损坏/非法格式为 `invalid_document_format`，只读/WAL busy/IO 错误保留为存储错误或 `workspace_unavailable` 供重试。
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
- **引用保护**：扫描页 `body_json`/元素 `data_json` 的 `assetId`、`markdown` 中 `meowo://asset/<id>` 链接、页 `source_asset_id` 与 `book_json.assetId`；`delete_asset` 在写事务锁内扫描与删除，避免并发添加引用漏检（返回 `asset_in_use` 或串行等待）；`book_page`/`book_source` 受保护（`asset_protected`）。

### 3.4 线程/并发与 SQLite

- 同一个 `Workspace` 句柄的 `meowo_invoke` 由 `invoke_mutex_` 串行；句柄表本身由 `g_handles_mutex` 保护，`core.cpp` 以 `shared_ptr` 持有工作区避免 close/invoke 竞态。
- 主 UI 句柄负责本地快操作（保存通常数毫秒）。慢操作（导入、导出快照/PDF、SVG 渲染、添加资产）在 `Isolate.run` 中打开独立短生命周期句柄（`acquireLock=false`），只做单一 op；Dart `MeowoRepository` 在只读工作区下直接拦截 worker 写操作（`add_asset_file`/`import_book`/`import_markdown`）返回 `workspace_read_only`。
- SQLite `WAL` 支持 worker 与 UI 通过独立连接并发读写，写事务由 SQLite 串行化；只读连接设 `query_only=ON`，不写 WAL；繁忙/锁失败按 `workspace_unavailable`/`storage_open_failed` 等返回。
- 文档临时文件 `journal_mode=DELETE`（或结束后 checkpoint 并切 `DELETE`）保证单文件自包含后再发布；正常写作连接打开时切回 `WAL` + `synchronous=FULL`。
- Android 侧 `MainActivity` 以独立 `ExecutorService` 后台线程执行 SAF 文件复制/打开 staging，Activity 销毁时对未完成异步结果发送 `activity_destroyed` 并清理临时文件。

## 4. Dart 层

### 4.1 核心绑定与数据层

- `core/meowo_core.dart`：`DynamicLibrary` 解析（Android `libmeowo_core.so`，桌面优先 `MEOWO_CORE_LIB`，再查 bundle/build 路径）；调用 `meowo_invoke` 并解析错误 JSON 为 `MeowoException(code, message)`；缺失库为 `core_library_missing`，非法响应为 `bad_core`。
- `core/models.dart`：`DocumentMeta`、`PaperSpec`、`BrushSettings`、`BookInfo`、`PageSummary`、`PageModel`、`PageLayer`、`BodyText`、`CanvasElement` sealed（`StrokeElement`/`TextElement`/`ImageElement`/`AttachmentElement`）、资产/文件夹/工作区/探测结果；不可变 `copyWith`。解析容错：无效点/未知元素类型/缺失字段按规则跳过或抛 `FormatException`，图片旋转使用 `visualBounds` 参与命中/包围盒/缩放。
- `core/ids.dart`：Dart 侧 UUIDv7。
- `data/repository.dart`：类型化仓库；快操同步；`_worker` 用 `Isolate.run`，错误包装为普通 Map 返回主线程抛 `MeowoException`；缓存 `readOnly` 并在 worker 写操作（`add_asset_file`/`import_book`/`import_markdown`）前拦截。
- `data/save_batch.dart`：`SaveBatch` 合并增删改/顺序；`diffPage(before, after)` 最小实体批次；`deletePage(pageId, layerIds:)`/`pageStructureBatch(deletePageLayers:)` 清理已持久层上的待写元素与顺序；`estimateDiffWeight` 计入原地修改元素、正文与图层属性变化。
- `data/export_models.dart`：导出结果/进度/估算、页码范围解析与错误码、文件名/大小/格式化；大数字页码防溢出。
- `platform/export_target.dart`：Linux 用 `file_selector`；Android 通过 MethodChannel `app.meowo/files` 提供线程后台操作：
  - `createDocument(name,mime)` → SAF `ACTION_CREATE_DOCUMENT`，返回 `{uri, displayName}` 或取消 null；Dart 用临时目录写本地临时文件，完成后 `copyFileToUri` 后台 1 MiB 流式复制，成功后更新实际 `displayName`；取消/失败调用 `cancelCopy` + `deleteDocument` 并删除本地临时目录。
  - `openDocument(mimeTypes,extensions)` → SAF `ACTION_OPEN_DOCUMENT`，MainActivity 后台 1 MiB 流式复制到 `cacheDir/meowo-picked-<uuid>/` 并返回 `{path,name,mime,size}`；Dart `discardPickedFile` 清理缓存副本。
  - `copyFileToUri`/`cancelCopy`/`deleteDocument`/`openFile` 均在 MainActivity 实现；`openFile` 仅允许 app-private 文件，直接共享 `cacheDir/meowo-open/` 或把旧 `code_cache` 源后台 staging 到 `cacheDir/meowo-open/`，经 FileProvider 只暴露该目录；无可用 viewer 返回 `no_handler`。
  - 打开附件：Dart 提取到系统临时目录后用平台桥打开；Android 失败经错误映射本地化，Linux `xdg-open` 失败及 `ProcessException` 映射为 `attachment_open_failed`。

### 4.2 状态管理

- `app/workspace_controller.dart`（`ChangeNotifier`）：资料库筛选/文件夹/搜索/排序、文档列表、打开的编辑器 tab、语言/主题设置（只读时仅临时切换不持久化）、导入进度轮询（180 ms 读进度文件，带 generation 防过期回调）、导入/导出/文件夹/批量操作、只读模式、`PopScope` 返回/退出 flush 拦截。
- `features/editor/editor_controller.dart`：单文档编辑器状态：
  - 懒加载当前页；`_pageCache` 是 LRU，最多 16 个 `PageModel`（总是淘汰最旧非当前页）；资源加载交给 `AssetImageCache`/`BookVectorCache`。
  - 工具：pen / highlighter / eraser（像素切分或整笔）/ select（点选、框选、套索、移动、角柄缩放、复制粘贴删除）/ hand（平移、翻页滑动）。
  - 历史：`_HistoryEntry` 保存变更前后页模型引用与闭包；上限 100 步或 48 MiB（权重覆盖增删/修改元素、正文、图层属性）；结构操作/页面编辑/擦除手势/变换均可撤销重做。
  - 持久化：650 ms debounce + 3 s 最大延迟；`_applyPageChange`/实时手势经 `diffPage` 进入 `_pending`；`_saveNow` 替换 accumulator 后调用仓库；失败恢复 pending、`SaveStatus.failed`、`notice('save_failed')`；切换页/标签/返回/导出/生命周期/退出前 `flush()`；导航前先提交未结束的擦除/选择变换；`goToPage` 加载失败保持原页；`dispose` 后拒绝所有变更/flush，异步资产插入在销毁后回滚删除。
- `features/editor/asset_cache.dart`：`AssetImageCache` 将资产提取到临时文件，使用 `ImmutableBuffer.fromFilePath` + `ImageDescriptor` 从文件流式解码（不整文件 `readAsBytes`）；单图像素上限 `128 MiB/4 ≈ 33.5M` 像素，超大图按比例降采样；LRU 上限 48 张 / 128 MiB；淘汰延迟 800 ms 释放；`pins`/`AssetImageLease` 保护正在渲染/导出的图像不被淘汰；隐藏图层资源不加载，图层显示后重新 retain/load。
- `features/editor/book_vector.dart`：SVG 解析为 `ui.Picture`；仅保留当前页（desired），旧页延迟释放并在返回时恢复 recently retired；解析失败标记不可用保留 PNG 回退。
- `features/editor/page_thumbnail_cache.dart`：串行渲染缩略图，32 项**FIFO**（非严格 LRU）并带 epoch 使 `clear()` 作废在途结果；任务异常不缓存。

### 4.3 画布与渲染

- `canvas_view.dart`：原始 `Listener` 手势（鼠标/触控/笔）；双指缩放平移、滚轮缩放、中键平移、手型平移/翻页滑动阈值、选择变换、套索、绘制/擦除实时预览。页面/世界变换与无限画布范围约束；视口 resize/旋转时保持缩放中心并重新居中（短横屏自适应边距）；`CanvasViewState` 暴露 `worldToScreen`、`pagePixelRect`、`panByScreen`、`zoomBy` 供测试、键盘与导出使用。
- 输入隔离：活动非触摸指针（stylus/invertedStylus/mouse）期间忽略 touch 指针（基础掌拒隔离，不是完整掌拒）；鼠标右键/非主键忽略；双指 pinch 正确取消当前笔画/擦除/选择手势并在剩余一指抬起后保持跟踪；canvas 请求焦点，键盘方向键平移 40 px、`+/-` 缩放、`0` 适应页面。
- 高亮笔：画布/PNG/缩略图 `page_painter.dart` 使用普通 `source-over`（alpha `0.38 × opacity`），不再使用 `BlendMode.multiply`，避免 Android Impeller/GLES 光栅线程卡死；PDF 导出中高亮仍以路径 + 0.32×opacity + PDF Multiply 绘制（真机未确认视觉差异）。
- `page_painter.dart`：画布、缩略图、PNG 与 PDF 叠加层共用排版：纸张/横线/方格/点阵、Markdown 纯文本、图片裁剪/旋转/翻转、附件卡片、压力曲线、书页背景（SVG 或 PNG）。
- 静态画面缓存：`CanvasViewState._pictureFor` 以 `(document, page, vector, 图片对象标识列表)` 为 key 录制整页/无限画布 `ui.Picture`；实时笔迹/选择框/套索在上层叠加。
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

### 4.5 书籍导入

- `probe_book`（MuPDF）→ 按内容识别 PDF/EPUB（`%PDF-` 头或 `PK\x03\x04`+`application/epub+zip`；**不依赖扩展名**），扩展名/类型不符返回 `book_open_failed`/`book_import_failed`；密码错误/缺失分别 `book_password_invalid`/`book_password_required`；owner-only 加密（无用户密码）仍标记 `encrypted=true` 并走 `raster`/`encrypted_pdf`。
- `import_book`：
  - 源文件必须普通可读文件、≤512 MiB；流式写入 `book_source` 资产；
  - 元数据标题/作者/格式动态读取（≤64 KiB/字段，UTF-8 安全复制，不截断多字节字符）；
  - MuPDF 逐页渲染 96 DPI PNG（最长边 ≤5000 px）与提取文本（≤256 KiB/页，UTF-8 安全截断作为搜索文本）；页面宽高取 `fz_bound_page` 显示边界（含裁剪/旋转）；保存为 `book_page` 资产；
  - 矢量模式仅用于 ≤128 MiB、未加密、源为 PDF 的文件；EPUB/加密/超阈值分别记录 `epub_fixed_page`/`encrypted_pdf`/`large_source_raster`；
  - 临时文档 `.import-<id>.meowo`（journal DELETE）逐页事务提交，进度 `rendering→saving→done`；完成后 `publish_temp_file(..., overwrite=false)`，失败清理 `.import/` 渲染目录和临时文档；
  - 返回后主线程刷新目录并打开文档。
- `import_markdown`：读取普通 UTF-8 文件 ≤8 MiB（非法 UTF-8/目录/FIFO -> `file_unreadable`；超限 `file_too_large`），写入临时文档 `.create-<id>.meowo`（1 页，支持可选 `paper`，默认 A4），发布后同步 catalog；`progressPath` 目前被接受但不写进度。
- 旧工作区检测/归档见 §3.1；归档包含 `workspace.sqlite*`（含 journal）、`documents/`、`.import/`，失败回滚。

## 5. 内存与性能策略

| 资源 | 策略 |
|---|---|
| PDF/EPUB 源文件 | 文件路径 + 1 MiB 分块 `zeroblob`/`sqlite3_blob_write`；提取用 `extract_asset_to_file` 到临时文件（不整文件字符串/base64） |
| 页面模型 | 仅加载当前页；控制器 LRU 16 页（淘汰非当前最旧页） |
| 图片资产 | 提取到临时文件后 `ImmutableBuffer.fromFilePath` + `ImageDescriptor` 流式解码；单图上限 ~33.5M 像素；LRU 48 张/128 MiB，pin/lease 保护，延迟 800 ms 释放 |
| 矢量页 SVG | 仅当前页缓存 + recently retired 恢复；加载/解析异步，失败保留 PNG 回退 |
| 缩略图 | 串行渲染，32 项 FIFO，`clear`/epoch 作废在途结果 |
| 撤销历史 | 不可变模型共享未变元素；保存变更页前后引用；100 步/48 MiB（含原地修改/正文/图层权重） |
| 保存 | 实体级增量 batch；不重写整篇文档 JSON；单条笔迹/文本保存通常数毫秒 |
| PDF 导出 | 逐页渲染叠加层与写入；MuPDF 不把整本源 PDF 读入内存；源 PDF 临时文件；目标同目录临时文件 |
| 搜索 | 每文档 `search_text` 缓存于 workspace catalog，汇总标题、书标题/作者、正文与 `text_content`（PDF/EPUB 提取文本）、文本元素 Markdown、附件名、非书籍内部资产名（上限 8 MiB）；LIKE 子串匹配（非 FTS5） |

## 6. 错误与恢复

- C++ 抛出 `CoreError(code, message)`；C ABI 转成 JSON `{"code","message"}` 写入 `char** error`（malloc，Dart `meowo_free`）。错误字段经 UTF-8 清理；请求非法 UTF-8/空请求/JSON 过深/解析失败为 `bad_request`；非预期异常为 `internal_error`；响应序列化失败为 `internal_error`。
- Dart `MeowoException(code,message)`；`l10n/error_text.dart` 映射已知核心/平台错误码，未知 `MeowoException` 保留原始 `message`；`fallbackReasonText` 映射常见 PNG 回退原因，未知显示 `fallbackUnknown`/“Unknown reason”；`localizedPdfWarning` 对核心历史警告字符串做兼容模式本地化，未知原样显示。
- UI 操作统一 `showErrorSnackBar`（`errorContainer` 背景 + `onErrorContainer` 文字）或底部弹层内错误对话框；编辑器通知（图层锁定/隐藏、层数/页数上下限、源页不可改/正文禁用、只读、保存失败、页面加载失败）通过 `EditorController.notice` + `EditorScreen` 本地化展示。
- 保存失败：不清空 pending、不切页/关闭/导出；状态栏显示错误并可点击重试；`PopScope` 返回/退出先 flush，失败阻止离开并提示。
- 应用生命周期：Android `paused/hidden` 自动 flush 当前 tab；退出请求先 flush，失败取消退出（桌面平台）。Android 进程级 `MeowoApplication` 复用单一 FlutterEngine/Dart isolate/核心句柄，Activity 销毁重建不产生第二个工作区句柄，真实第二进程仍由 flock 判定只读。
- 崩溃/异常一致性：首次可写打开修复目录 catalog；文档损坏保留 catalog 元数据不清空；隐藏临时文件/`.import/` 在下次可写启动清理；原子发布策略避免半成品覆盖已有用户文件；删除文件失败时保留 catalog 与文件。

## 7. 扩展指南

- 新增核心操作：在 `Workspace` 声明/分发 → 实现于 `workspace.cpp`/`book_ops.cpp` → 更新 `protocol.md` → 增加 C++ 测试 → Dart `MeowoRepository` 类型化封装 →（如涉及 UI）controller/widget test。
- 新增元素类型：`models.dart` sealed 分支 + `page_painter.dart` 绘制 + `diffPage` 自动覆盖 → C++ `validate_element_payload`/`collect_strokes`/overlay 逻辑（如需要）→ 协议/格式文档。
- 新增 UI 文案：同时加入 `app_en.arb` 与 `app_zh.arb`，运行 `flutter gen-l10n`，提交生成代码；错误码/警告若新增，同步 `error_text.dart` 与测试。
- 数据库/协议改动：更新 `format.md`/`protocol.md`、版本常量（当前 v2）与迁移/归档策略、回归 fixture；破坏性格式变化必须新库迁移/归档，不得就地破坏旧文件。

## 8. 已知限制（架构相关）

- 无 Windows 工程/Windows Ink。
- 无阅读器内 PDF 文本层/选择/书内搜索/大纲/链接/OCR；源 PDF 页提取文本仅进入资料库 `search_text`。
- `extract_asset` 仍在主线程同步执行；大附件提取可能阻塞 UI（后续可移入 worker）。
- `PageThumbnailCache` 为 FIFO 32 项而非严格 LRU；`AssetImageCache` 已流式解码但解码后的 `ui.Image` 仍占原生/GPU 内存。
- C++ 导出警告保留历史字符串，UI 只兼容映射已知模式；`source_open_failed` 等未映射回退原因显示 unknown。
- 高亮笔 source-over、返回退出同进程重开/force-stop 持久化、附件 FileProvider 打开与 SAF 实际文件名已在 **Alpha.10 x86_64 模拟器**复测通过；200%/横屏、源页 PDF 回归及真实 Android 真机仍未验证（基础掌拒仍仅活动笔/鼠标隔离 touch）。
