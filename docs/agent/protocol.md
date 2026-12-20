# C ABI 与核心协议（Protocol v2）

公开头文件：`packages/meowo_core/native/include/meowo_core.h`。其余 C++ 符号不属于稳定 ABI。

## 1. C ABI（6 个函数）

```c
const char* meowo_core_version(void);                 // "1.0.0-alpha.16"，静态字符串
uint64_t meowo_workspace_open(const char* root, char** error);
uint64_t meowo_workspace_open_ex(const char* root, int acquire_lock, char** error);
void meowo_workspace_close(uint64_t handle);
char* meowo_invoke(uint64_t handle, const char* request, char** error);
void meowo_free(char* ptr);
```

- `meowo_workspace_open_ex(root, acquire_lock, error)`：`root` 非空、有效 UTF-8；`acquire_lock=1` 时尝试 `.meowo.lock` `flock` 独占锁，拿不到锁（`EWOULDBLOCK`/`EAGAIN`）**不失败**，以只读模式打开（`workspace_info.readOnly=true`）；只读打开在不存在 `-wal/-shm` 旁文件时可用 immutable URI 回退读取只读目录；busy/不可用探测返回 `workspace_unavailable` 而不归档。`acquire_lock=0`（worker）：要求已有资料库目录与 `workspace.sqlite`，**绝不创建或归档**工作区，跳过目录扫描/清理；缺少目录/数据库返回 `workspace_unavailable`，旧/无效格式返回 `workspace_format_unsupported`。**Alpha.12 worker 只读回退（Alpha.13/Alpha.14 不变）**：`acquire_lock=0` 且非 fresh 时，若读写打开得到的连接实际只读（`sqlite3_db_readonly != 0`）或打开/初始化失败属于只读权限/FS 条件（`storage_open_failed`，或 `storage_failed` 且 SQLite 基础码 `READONLY`/`PERM`/`CANTOPEN`），不失败，改为严格只读打开（`readOnly=true`、`query_only`、仅无 `-wal/-shm` 时 immutable 回退）；此后仅只读白名单 op 可用，写操作返回 `workspace_read_only`；worker 不创建目录/数据库、不归档、不执行清理/目录扫描、不获取锁、不写 `-wal/-shm`/sidecar。可写工作区的 worker 行为不变（仍可执行非只读拦截的写 op）。缺失/损坏/忙碌等不属于只读条件的错误保持 `workspace_unavailable`/`workspace_format_unsupported` 且不归档。**残余边界**：只读目录/文件且已有 `-wal/-shm` 旁文件时不能 immutable 打开，可能返回 `workspace_unavailable`（绝不静默丢 WAL 帧）。
- 失败返回 `0`/`NULL`，`*error` 为 malloc 分配的 UTF-8 JSON（字段经 UTF-8 清理）：`{"code":"stable_code","message":"human fallback"}`，调用方用 `meowo_free` 释放。
- `meowo_invoke` 请求必须是非空、有效 UTF-8 的 JSON 对象（嵌套深度上限 256）；句柄无效 `invalid_handle`；空指针/空文本/非法 UTF-8/过深/解析失败/非对象请求 `bad_request`；未知操作 `unknown_op`；响应 JSON 序列化失败 `internal_error`。同一句柄上的并发 `meowo_invoke` 由每句柄互斥锁串行化。
- 错误/响应字符串均为 malloc 分配（OOM 返回 `out_of_memory`），调用方用 `meowo_free` 释放。Alpha.11/Alpha.12/Alpha.13/Alpha.14/Alpha.15/Alpha.16 均未改变 C ABI 函数集合或签名；Alpha.16 仅升级 `kCoreVersion = "1.0.0-alpha.16"` 并新增加性字段。
- **Alpha.14（Rich Markdown & Continuous Scroll，历史交付，保留）无原生协议变更**：`kCoreVersion = "1.0.0-alpha.14"`（`62c6b49` 仅改 `src/common/util.h`），无新 op/请求/响应字段/错误码/只读白名单项/worker 方法；富 Markdown 为纯 Dart 展示层（读取既有页面 `markdown`/正文，不写文档/不落盘）；连续滚动为 Dart 只读呈现，偏好 `reader.layout` 与阅读进度 `reading.<docId>` 通过既有 `get_setting`/`set_setting` 与 `get_page`/`render_book_pages_svg`/`get_book_page_reader_data` 工作（只读会话不写设置）；新增 ARB 键仅 `readerLayoutScroll`/`readerLayoutPaged`（非协议）。
- **Alpha.15（Scroll Text Selection, Search Focus, Cleanup & Text Fit，历史交付，保留）无原生协议变更**：`kCoreVersion = "1.0.0-alpha.15"`（`f6af1f8` 仅改 `src/common/util.h`），无新 op/请求/响应字段/错误码/只读白名单项/worker 方法/ABI 函数；滚动单页文本选择复用现有 `get_book_page_reader_data` 只读读取（`ensureReaderTextLinesForPageIndex` 按源页单次加载/去重/不写文件或设置）；搜索命中定位仅消费既有 `search_book_text` 响应 `matches[].quads/pageIndex`（不修改协议/模式/回退语义）；文本框显式适应为既有 `save_document` 文本元素 upsert 批次（仅 `h` 几何字段，单次历史）；`meowo-open`/Android `staged-*` 清理只操作 OS 临时/cache 临时目录，不调用/不新增核心 op，不改白名单/worker；新增 ARB 键仅 `fitTextBox`（非协议）。
- **Alpha.16（Library Search Snippets, PDF Page Labels & Export Scopes）为加性协议字段（无新 op/C ABI/错误码/白名单/worker）**：`kCoreVersion = "1.0.0-alpha.16"`（`12c1d5d`）。`list_documents`/`search` 新增可选请求字段 `includeSnippets`（默认 false；非 bool 即使空查询也 `bad_request`）；仅 true + trim 查询非空 + 查询 ≤1024 UTF-8 字节 + 命中既有 catalog `documents.search_text` 时，响应匹配项可含 `snippets:[{before,match,after}]`（最多 1 条/文档；详见 §3.1/§5.1 约定），无 flag/无片段时省略 `snippets` 键。`get_book_reader_info` 响应始终新增 `pageLabels`（字符串数组长度等于源 `pageCount` 或 `[]`；详见 §5.1）。其余 op/请求/响应/错误码/只读白名单/worker 方法不变；Dart 片段解析/页标签映射/导出范围选择纯客户端加性扩展（导出仍调用既有 `export_pdf`，仅页面子集不同），新增 ARB 键 4 个（非协议）。

## 2. 通用约定

- 所有 op 请求为 `{"op":"...", ...}`。所有字段类型严格校验：应有字符串/布尔/整数/数字/对象/数组的字段出现错误类型均返回 `bad_request`（不再静默回退默认值）；用于路径的字段另行校验（见下）。ID 为 1–64 位 `[A-Za-z0-9_-]`（实际使用 UUIDv7）；作为路径/显式校验的 ID（`documentId`/`id`、`pageId`、文件夹查询 `folderId` 等）非法返回 `bad_request`，只用于资源查询的 ID（如 `assetId`/部分 `folderId`）不匹配按对应 `*_not_found` 返回。
- **路径**：所有路径为有效 UTF-8 且不得含 NUL 字节（否则 `bad_request`）；源/目标按用途要求普通文件/目录；目录参数必须存在且为目录（`export_document`/`export_pdf` 不创建不存在的目标父目录，返回 `target_directory_missing`；`extract_asset` 会创建目标父目录）。相对目标路径按其父目录（空则 `.`）解析。
- **只读工作区允许的 op**：`workspace_info`, `list_documents`, `search`, `open_document`, `get_page`, `list_folders`, `get_setting`, `list_settings`, `asset_info`, `list_assets`, `extract_asset`, `export_document`, `statistics`, `probe_book`, `render_book_pages_svg`, `export_pdf`, `get_book_reader_info`, `get_book_page_reader_data`, `search_book_text`；其余（含所有写操作与 `import_book`/`import_markdown`/`add_asset_file`/`delete_asset`/`delete_*`/批量写/设置写等）返回 `workspace_read_only`。只读状态下 `open_document` 不更新 `last_opened`。Alpha.12 未新增 op/白名单项；Alpha.13 **同样未新增 op/白名单项/错误码**：Dart 的 `extractAssetAsync`/`listDocumentsAsync`/`listFoldersAsync`/`listAssetsAsync` 复用其中 `extract_asset`/`list_documents`/`list_folders`/`list_assets`，因此只读工作区也允许（**不加入 Dart `_workerWriteOps`**）；`deleteAssetAsync` 复用其中**不在白名单的写 op `delete_asset`**，已将 `delete_asset` 加入 Dart `_workerWriteOps` 使只读仓库先抛 `workspace_read_only`（原生仍校验）；`_workerWriteOps` 现为 `add_asset_file`/`import_book`/`import_markdown`/`delete_asset`。同步 `extractAsset`/`listDocuments`/`listFolders`/`listAssets`/`deleteAsset` Dart API 保留。`search_book_text` 的 `mode` 仅扩展现有 op 请求/响应字段，不改变白名单。**Alpha.14** 同样未新增 op/白名单项/错误码/请求字段：`reader.layout` 与 `editor.recentColors`/`reading.<docId>`/`bookmarks.<docId>` 均为普通 settings key（`get_setting`/`set_setting`）；只读会话下控制器不尝试写 `reader.layout`/`reading.<docId>`，原生 `set_setting` 仍按白名单返回 `workspace_read_only`；`reader.layout` 值语义（`paged`/`scroll`、缺失/损坏→`paged`）由 Dart 编解码，原生只做通用 key/value 校验（≤4096 字节）。**Alpha.15** 同样未新增 op/白名单项/错误码/请求/响应字段/worker 方法：滚动文本选择/搜索定位/文本框适应均为 Dart/UI 或既有 `save_document` 实体批次；只读会话下选择/复制/定位零写入、不调用 `set_setting`；`meowo-open`/Android `staged-*` 清理不经核心 op。**Alpha.16** 同样未新增 op/白名单项/错误码/worker 方法：仅 `list_documents`/`search` 新增可选请求 `includeSnippets`（仍在只读白名单）与 `get_book_reader_info` 新增响应 `pageLabels`（在只读白名单）；片段只读 catalog `search_text`、不打开页 DB；`pageLabels` 仅在既有合格源打开路径读取，不新增提取/临时文件/密码尝试；只读会话零写入。
- **只读阅读临时文件**：`get_book_reader_info`/`get_book_page_reader_data`/`search_book_text` 在只读工作区可用；矢量路径只读取文档库（只读回退规则不变），把 `book_source` 流式提取到系统临时目录的私有临时目录（不写工作区/文档，不返回路径），结束时含异常/取消由 `TempPath` 清理。**Alpha.13**：`search_book_text` 的 `mode:"auto"` 对元数据不资格的书籍走已存文本回退，使用已打开只读文档连接读取 `pages.text_content`，**绝不提取/读取源资产，也不创建临时目录/文件**；资格成立的矢量路径保持原临时提取/清理语义。**Alpha.14**：富 Markdown 与连续滚动均不新增临时文件/目录/缓存；滚动向量批复用既有只读 `render_book_pages_svg` 的临时提取与 `TempPath` 清理语义（≤8 页/批、单在飞），滚动页模型复用 `get_page`，滚动偏好/进度复用 `get_setting`/`set_setting` 小字符串。**Alpha.15**：滚动文本选择复用既有 `get_book_page_reader_data`（无新临时文件/白名单）；搜索定位复用既有结果；`fitTextElementToContent` 经既有 `save_document` 持久化；`meowo-open` 清理只动系统临时目录（Dart）与 `cacheDir/meowo-open/staged-*`（Android），不读写工作区/文档/设置，不改 native `meowo-reader-*` 临时目录或清理语义。**Alpha.16**：`includeSnippets` 只读 catalog（不触碰文档 DB/临时文件）；`pageLabels` 复用 `get_book_reader_info` 既有源 PDF 临时提取/TempPath 清理语义与资格判断（不合格/无源页/加密/EPUB/raster/大源直接 `[]` 不触发提取；不新增密码尝试/提取/临时目录）；导出范围复用既有 `export_pdf` 临时目标/清理/取消点。
- **严格文件类型**：源文件为目录/FIFO/设备/不可读、非普通文件返回 `file_unreadable`（源符号链接按普通文件目标检查）；文档/工作区路径为符号链接或非普通文件按对应格式错误拒绝；输出/提取目标若已存在且非普通文件（目录、符号链接、特殊文件），`export_document`/`export_pdf` 返回 `target_exists`（即使 `overwrite=true`），`extract_asset` 返回 `file_write_failed`，均不触碰原目标。
- **页码范围**：`pageIndexes` 元素必须为 JSON 整数（不接受浮点/字符串/溢出），范围 `0..INT32_MAX` 且小于文档/源页数；重复元素 `bad_request`。

### 主要错误码

`bad_request`、`unknown_op`、`invalid_handle`、`workspace_open_failed`、`workspace_read_only`、`workspace_format_unsupported`、`workspace_unavailable`、`workspace_archive_failed`、`storage_failed`、`storage_open_failed`、`storage_export_failed`、`document_not_found`、`page_not_found`、`invalid_document_format`、`legacy_document_format`、`unsupported_document_version`、`invalid_order`、`page_limit`、`invalid_structure`、`layer_limit`、`book_source_immutable`、`folder_not_found`、`folder_depth_limit`、`asset_not_found`、`asset_invalid`、`asset_too_large`、`asset_protected`、`asset_in_use`、`asset_corrupt`、`asset_read_failed`、`asset_write_failed`、`file_not_found`、`file_unreadable`、`file_too_large`、`file_write_failed`、`target_exists`、`target_directory_missing`、`book_open_failed`、`book_password_required`、`book_password_invalid`、`book_import_failed`、`not_a_book`、`vector_unavailable`、`source_unavailable`、`source_open_failed`、`outline_load_failed`、`text_layer_too_large`、`page_reader_failed`、`pdf_export_failed`、`no_pages`、`out_of_memory`、`internal_error`。

> 注：`source_open_failed`/`source_unavailable` 同时也是部分导出回退原因；阅读操作直接以对应稳定错误码抛出。Alpha.13 `search_book_text` 未新增错误码：没有可搜索的已存文本时沿用 `vector_unavailable`，消息为 `Book has no stored searchable text`；非法 `mode` 返回 `bad_request`。Dart 侧书签操作错误码（`bookmark_limit_reached`/`invalid_bookmark_label`/`bookmark_not_found`/`workspace_read_only`/`storage_failed`/`page_not_found`）由 `EditorController` 返回，不是原生 op 错误。`outline_load_failed`/`text_layer_too_large`/`page_reader_failed`/`source_open_failed`/`source_unavailable` 的 Dart 文案映射已实现于 `l10n/error_text.dart`（`outline_load_failed` → `errorOutlineLoadFailed`，`source_open_failed` 同时用于 fallback）并由测试覆盖，详见 `ux.md`。Alpha.12 控制器通知码 `body_no_book_source`（infinite/book 源页禁止正文样式）、`book_source_immutable`（book 源页背景等不可改）、`layer_locked`/`layer_hidden`/`workspace_read_only` 沿用既有通知机制，不是新的原生 op 错误码；Alpha.13 Dart 顶层解析畸形资产响应为 `bad_core`（亦非原生错误码），`AttachmentsSheet` 复用既有 `asset_in_use`/`asset_protected`/`asset_not_found`/`save_failed` 等本地化文案。Alpha.14 无新原生错误码/协议错误；富 Markdown 解析异常/超限在 Dart 内部回退 `plainTextFromMarkdown` 纯文本，不产生原生/UI 错误；滚动 tile 加载/模板错误显示既有本地化错误占位+显式 `retry`（不自动循环重试），保存失败/未保存变更阻止进入滚动并复用既有保存失败提示，锚点/导航失败保留当前页不谎称成功；`reader.layout`/`reading.<docId>` 设置写失败/只读吞掉不影响阅读/保存。**Alpha.15** 无新原生错误码/协议错误：滚动文本选择只读/无写入，非锚点页预检同步失败/保存失败仅内部回滚并清/恢复选择/锚点同步，不抛到 UI；搜索定位复用既有搜索结果/导航失败处理，不产生新错误；文本框适应仅复用 `layer_hidden`/`layer_locked`/`workspace_read_only` 等既有通知与保存失败路径；`meowo-open`/Android 清理错误全部吞掉不产生错误码/UI；新增 ARB `fitTextBox` 仅按钮 tooltip。**Alpha.16**：无新原生错误码/协议错误；`includeSnippets` 非布尔/`null`（即使空查询）返回既有 `bad_request`；Dart 畸形片段响应抛 `MeowoException('bad_core')`、`pageLabels` 缺失/null 合法为 `[]` 但类型/长度违规抛 `FormatException`（不静默降级）；原生 `/PageLabels` 畸形/循环/过深/过大或 MuPDF 标签异常只跳过自定义标签或回退十进制，不使 reader info/outline 失败；导出范围错误复用既有 `exportRange*`（空选择 `exportRangeNoExportPages`/`no_pages`）；无新错误码/文案键。

## 3. 工作区与资料库

| op | 请求 | 返回 |
|---|---|---|
| `workspace_info` | — | `{root, version, schema:2, documentSchema:2, readOnly, documentCount, legacyBackup?}` |
| `list_documents` | `{trash?:bool, favorites?:bool, folderId?:string, query?:string, includeSnippets?:bool, sort?:"updated"\|"opened"\|"created"\|"title"}` | `{items:[DocumentSummary]}`；`sort:"opened"` 按 `last_opened DESC, id DESC`（NULL 自然排后）；未知 `sort` 回退 `updated`；`includeSnippets` 默认 false、非法非 bool 即使空查询也 `bad_request`；仅 true + trim 查询非空 + 查询 ≤1024 UTF-8 字节 + 命中 catalog `search_text` 时匹配项可带 `snippets:[{before,match,after}]`（最多 1 条/文档，无 flag/无片段省略键；详见 §3.1） |
| `search` | `{query?:string, includeSnippets?:bool, sort?:"updated"\|"opened"\|"created"\|"title"}` | `{items:[...]}`（非回收站/非收藏；子串匹配标题/缓存搜索文本；空查询返回空；委托 `list_documents`，`sort` 同语义含 `opened`；`includeSnippets` 校验与片段语义同上，非法非 bool 即使空查询 `bad_request`） |
| `create_document` | `{title:string, kind?:"paged"\|"infinite", paper?:{preset?,width?,height?,landscape?,background?}, folderId?:string}` | `{document: DocumentMeta, pages:[PageSummary]}` |
| `open_document` | `{id:string}` | `{document, pages}`（仅可写时更新 `last_opened`；每页摘要含 `annotationCount` = 该页所有图层元素总数，无元素 0） |
| `get_page` | `{documentId, pageId?:string}` 或 `{documentId, pageIndex:integer}`（必须有其一；`pageIndex` 0..INT32_MAX） | `Page`（含 `layers[].elements[]`、`body`、`textContent`；`textContent` 为存储的提取文本，读取时 UTF-8 清理/≤256 KiB 截断防御） |
| `save_document` | 见 `format.md §2.4`（严格字段类型） | `{updatedAt}` |
| `rename_document` | `{id, title:string}`（空串 trim 后 `Untitled`，≤500 UTF-8 字节按码点截断） | `{id, title, updatedAt}` |
| `toggle_favorite` | `{id}` | `{id, favorite}` |
| `move_document` | `{id, folderId?:string}`（空/省略=未分类） | `{id, folderId}` |
| `delete_document` / `restore_document` | `{id}` | `{id, deleted}` / `{id, restored}` |
| `purge_document` | `{id}` | `{id, purged}`（先删文件，失败 `storage_failed` 保留 catalog/文件） |
| `bulk_document_action` | `{ids:[string], action:"favorite"\|"unfavorite"\|"trash"\|"restore"\|"move", folderId?:string}` | `{updated}` |
| `bulk_purge_documents` | `{ids:[string]}` | `{ids:[...]}`（先删文件，失败 `storage_failed` 不删 catalog） |
| `empty_trash` | — | `{ids:[...], count}`（同上） |
| `list_folders` | — | `{items:[{id,name,parentId,createdAt}]}` |
| `create_folder` | `{name:string, parentId?:string}`（trim 后 1–200 字节） | `{id,name,parentId,createdAt}`（最多 3 层，超限 `folder_depth_limit`） |
| `rename_folder` | `{id, name:string}` | `{id, name}` |
| `delete_folder` | `{id}` | `{id, deleted}`（文档移未分类，子文件夹提升） |
| `get_setting` | `{key:string}` | `{key, value:string\|null}`（Alpha.13 含 `editor.recentColors` 等普通设置键；Alpha.14 含 `reader.layout`；原生不解析 JSON/枚举语义） |
| `list_settings` | `{prefix?:string, offset?:int}` | `{items:[{key,value}], truncated:bool}`；prefix 省略/空=全部，否则 ≤64 字节且 `[A-Za-z0-9_.-]`；offset 省略=0，严格整数 0..INT32_MAX；按 key 升序，每页最多 500 项，可能还有后续页时 `truncated=true`（`LIMIT 501 OFFSET ?`）；非法 `bad_request` |
| `set_setting` | `{key:string, value:string\|null}`（null 删除；value ≤4096 字节） | `{key, value}`（只读 `workspace_read_only`；Dart 最近颜色仅非只读时 best-effort 调用；Alpha.14 `reader.layout`/阅读进度同为非只读 best-effort，写失败吞掉） |
| `statistics` | — | `{documents, trash}` |
| `export_document` | `{id, targetPath:string, overwrite?:bool}` | `{path, size}`（目标父目录必须存在；已有普通目标仅 `overwrite=true` 替换；目录/符号链接/特殊目标 `target_exists`；原子发布且不复制 WAL/SHM） |

- `DocumentSummary`：`{id,title,kind,createdAt,updatedAt,folderId,favorite,deletedAt,lastOpened,pageCount,bookFormat,author}`；**Alpha.16** 仅在 `includeSnippets=true` 且实际命中生成时条件附带 `snippets:[{before,match,after}]`（省略表示无片段；旧客户端忽略/缺失兼容）。
- `DocumentMeta`：`{id,title,kind,createdAt,updatedAt,paper,brushes,book}`。
- `PageSummary`：`{id,index,width,height,background,isNotePage,sourceIndex,sourceAssetId,hasBody,annotationCount}`。
- `Page`：`{id,index,width,height,background,isNotePage,sourceIndex,sourceAssetId,body,textContent,layers:[{id,index,name,visible,locked,opacity,elements:[...]}]}`。

Dart `PageSummary.annotationCount` 在内存模型上由当前元素数计算并随编辑/撤销同步；`PageModel.textContent` 只读元数据，`toPageWriteJson` 不回传。`save_document` 的页 upsert 若显式提供 `textContent` 必须为有效 UTF-8 字符串且 ≤256 KiB（否则 `bad_request`），省略时保留原值。Alpha.13 未改变任何工作区/文档 op 字段（除 `search_book_text` 的 `mode` 与响应 `mode`，见 §5.1）。**Alpha.14** 也未改变任何工作区/文档 op 字段/响应结构/错误码：`reader.layout` 与 `reading.<docId>`/`bookmarks.<docId>`/`editor.recentColors` 均为普通 settings 行（≤4096 字节），富 Markdown 与滚动布局/资源窗口全部为 Dart/Flutter 层逻辑；原始 Markdown/几何/文档字段不变。**Alpha.15** 同样未改变任何工作区/文档 op 字段/响应结构/错误码：`fitTextElementToContent` 通过既有 `save_document` 文本元素 upsert 写入既有 `h` 几何字段；滚动选择/搜索定位不写文档/设置。**Alpha.16** 仅扩展两个加性字段（`list_documents`/`search` 可选请求 `includeSnippets` 与条件响应 `snippets`；`get_book_reader_info` 始终响应 `pageLabels`），工作区/文档其余 op、字段、响应结构、错误码与严格类型语义不变；Dart 严格解析畸形片段响应/页标签并在客户端做纯范围解析（不新增 op）。

### 3.1 资料库搜索片段字段（Alpha.16，加性）

- `list_documents`/`search` 的 `includeSnippets` 若出现必须为 JSON bool（`null`/数字/字符串返回 `bad_request`，即使查询为空）；省略/false 时行为与旧版完全一致且响应不含 `snippets` 键。
- 仅在 `includeSnippets=true`、trim 后查询非空、查询 UTF-8 字节数 ≤1024 且条目命中既有 catalog `documents.search_text` 时，最多附加 1 条 `snippets:[{before,match,after}]`；三个字段均为字符串，`match` 非空。查询 >1024 UTF-8 字节仍返回匹配项但无片段（非错误）。无片段命中（例如仅标题命中/纯标题回显/`search_text` >8 MiB 行）省略键。
- 片段生成：只读该条 catalog `search_text`（不打开 `.meowo` 页 DB/不建临时文件/索引）；若 `search_text` 以 `title + "\n"` 开头先跳过该前缀（仅标题命中不产生片段）；`search_text` >8 MiB 的行仍匹配但不生成片段。匹配为字面 ASCII `A`–`Z` 大小写折叠 + 非 ASCII 精确（与现有 LIKE 语义一致，`%`/`_`/`\` 按字面），控制符/Unicode 空白折叠为单个 ASCII 空格并 trim，非法 UTF-8 清理为 U+FFFD、不含 NUL；片段总长（before+match+after）≤160 Unicode 标量且 ≤640 UTF-8 字节，以匹配为中心截取并保留原大小写；超长匹配取匹配起点起前 160 标量。只读句柄/worker 允许。

## 4. 资产

| op | 请求 | 返回 |
|---|---|---|
| `add_asset_file` | `{documentId, sourcePath, name?:string, mime?:string, kind?:"image"\|"attachment"}` | `{id,name,mime,kind,size}`（源必须普通可读文件；目录/FIFO/设备/不可读 `file_unreadable`；512 MiB 上限；0 字节文件允许） |
| `asset_info` | `{documentId, assetId}` | `{id,name,mime,kind,size}` |
| `list_assets` | `{documentId}` | `{assets:[{id,name,mime,kind,size,referenced,referenceCount,references:[{pageIndex?,pageId?,type,elementId?,layerId?}]}]}`（排除 `book_source`/`book_page`） |
| `extract_asset` | `{documentId, assetId, targetPath}` | `{path, size, mime}`（流式写入目标临时文件后覆盖普通目标；目标目录/符号链接/特殊文件 `file_write_failed`；BLOB 大小不一致 `asset_corrupt` 且不改已有目标、清理临时文件） |
| `delete_asset` | `{documentId, assetId}` | `{id, deleted}`；内部资产 `asset_protected`；被引用 `asset_in_use`（写事务内原子引用扫描）；只读 `workspace_read_only` |

`add_asset_file` 与 `extract_asset` 均不通过 JSON/base64 传输文件内容。引用扫描包含页正文、元素 `assetId`/Markdown `meowo://asset/<id>` 链接、页 `source_asset_id` 与 `book_json.assetId`。Alpha.12 Dart `extractAssetAsync` 通过只读 worker 执行同一 `extract_asset`（只读工作区允许；不把 op 加入 `_workerWriteOps`），返回同一 `{path,size,mime}`；错误（缺失/目录/符号链接/只读等）按原生 `MeowoException` 传播。原生 `asset_corrupt` 提取正/负路径（损坏元数据/BLOB 大小不一致时保留已有目标、清理临时文件）由原生 `asset_store_test` 覆盖；Dart 异步集成测试覆盖缺失资产、目录/符号链接目标、只读提取，未单独构造损坏 BLOB。

**Alpha.13 异步附件包装（未改原生 op/返回结构）**：

- `MeowoRepository.listAssetsAsync(documentId)` 经 `_worker('list_assets', {'documentId': ...})` 执行（`list_assets` 原在只读白名单，**不加入 `_workerWriteOps`**；只读工作区允许），顶层 `parseAssetListResponse` 严格解析返回 `List<AssetInfo>`：`assets` 必须为列表；条目严格字段类型/非负整数、唯一且非空 id；引用规则 `referenced == references.isNotEmpty`、`referenceCount == references.length`；`references` 条目严格字段，`pageId/pageIndex/elementId/layerId` 可选可空，`pageIndex` 若出现须为非负整数；任何畸形响应抛 `bad_core`（不静默降级）。同步 `listAssets` 保留。
- `MeowoRepository.deleteAssetAsync(documentId, assetId)` 经 `_worker('delete_asset', {'documentId': ..., 'assetId': ...})` 执行；`delete_asset` **不在只读白名单且已加入 Dart `_workerWriteOps`**，只读仓库在发起 worker 前即抛 `workspace_read_only`，原生写事务 `require_writable` 与引用保护仍兜底；顶层 `validateDeleteAssetResponse` 校验返回为对象、`id == assetId`、`deleted == true`，畸形抛 `bad_core`。原生 `asset_in_use`/`asset_protected`/`asset_not_found`/`asset_corrupt` 等错误码/消息原样传播，由 `AttachmentsSheet` 本地化展示。同步 `deleteAsset` 保留。

## 5. 书籍 / Markdown

| op | 请求 | 返回 |
|---|---|---|
| `probe_book` | `{sourcePath, password?:string}` | `{pageCount, encrypted, needsPassword:false, title, author, format}`；按内容识别 PDF（`%PDF-`）或 EPUB（zip 头 + `application/epub+zip`），非 PDF/EPUB 返回 `book_open_failed`；密码缺失/错误分别 `book_password_required`/`book_password_invalid`；owner-only 加密也标记 `encrypted=true` |
| `import_book` | `{sourcePath, password?:string, title?:string, progressPath?:string}` | `{id, title, pages, engine:"mupdf", version}`；源 ≤512 MiB；进度文件 phase `rendering`→`saving`→`done`；标题/作者元数据动态读取 ≤64 KiB/字段并 UTF-8 安全复制；每页提取文本 ≤256 KiB 写入 `pages.text_content` |
| `import_markdown` | `{sourcePath, title?:string, paper?:object, progressPath?:string}` | `{id, title, pages:1}`（普通 UTF-8 文件 ≤8 MiB；超限 `file_too_large`，非法 UTF-8/目录/FIFO/不可读 `file_unreadable`；空文件允许；`progressPath` 当前接受但不写进度） |
| `render_book_pages_svg` | `{documentId, pageIndexes:[1..8 个 0 基源 PDF 页索引]}` | `{pages:[{index,width,height,svg}], failures:[{index,error}]}`；仅 `format=pdf && vector=svg` 且源 ≤128 MiB，否则 `vector_unavailable`；`pageIndexes` 必须 1–8 个互异、严格整数且在源页数内（非法/重复/空/超 8 `bad_request`）；单页 SVG ≤24 MiB、批 ≤48 MiB；临时提取源 PDF 后清理 |
| `export_pdf` | `{documentId, targetPath, pageIndexes?, overlayDir?, progressPath?, cancelPath?, overwrite?:bool, region?:{x,y,width,height}}` | `{ok, cancelled, exportedPages:[1-based 文档页码], vectorPages:[源矢量页页码], fallbackPages:[{pageNumber,reason,detail}], warnings:[...], outputBytes}` |

`export_pdf` 行为：
- `pageIndexes` 省略=全部页（按文档页索引 0 基）；空数组 `no_pages`；非整数/越界/重复 `bad_request`。`overwrite` 非布尔 `bad_request`；`region` 必须为对象，x/y/width/height 有限数且 width/height >0 且 ≤1,000,000。
- 目标父目录必须存在且为目录（`target_directory_missing`）；目标已存在且 `overwrite=false` 或目标非普通文件（目录/符号链接等，即便 `overwrite=true`）→ `target_exists`，不触碰原目标；相对路径目标支持。
- 叠加层文件查找 `overlayDir/overlay-<pageIndex>.png`：必须存在、普通文件且具有 PNG 8 字节签名；缺失且页面有栅格内容（正文/文本/图片/附件，可见层且 opacity>0.01）时在 `warnings` 报告 `Page N has no raster overlay image`；文件存在但非普通/非 PNG/空/不可读时产生兼容警告（预检 `Page N overlay image is invalid` 或导出阶段 `第 N 页...`），不静默忽略。书页源页无栅格内容时不需要叠加层。
- 源页矢量条件：书籍源为未加密 PDF、`vector=svg`、源大小 >0 且 ≤128 MiB；否则源页回退存储的 PNG（每页读取上限 64 MiB），`fallbackPages.reason` 可为 `large_source_raster`、`encrypted_pdf`、`epub_fixed_page`、`source_stream_failed`、`missing_source_index`、`vector_render_failed`、`missing_page_bitmap`、`source_open_failed`、`source_not_pdf`、`encrypted_pdf_no_password`、`source_unavailable` 等，`detail` 为错误详情。
- 普通书页/笔记页始终走“叠加层（含纸张背景）+ 矢量笔迹”路径（不进入 `fallbackPages`）；源页矢量导出失败时逐页回退 PNG 并记录 fallback；源页可见注释/表单外观被压平为静态路径/内容（文字转轮廓，无文本层）。
- `region`：用于无限画布裁剪导出（页面尺寸取 region，笔迹坐标按 region 原点平移）；覆盖 `overlayDir` 与进度/取消路径规则。
- `progressPath` 文件 JSON：`{phase:"exporting"|"saving"|"done"|"cancelled", completed, total, pageNumber}`；进度为尽力而为（`.tmp` 替换，读取端忽略解析失败）。`cancelPath` 文件存在即协作取消（在开始、源提取前后、每页、MuPDF 回调/笔迹路径循环与最终保存后检查）；取消返回 `{ok:true,cancelled:true,...空数组...,warnings,outputBytes:0}`，不产生/不覆盖目标，临时文件清理。
- 输出 PDF 为**压平静态文件**：无交互注释/表单；源页文字转为轮廓（无文本层），笔迹/荧光笔为 PDF 路径（高亮路径使用 0.32 透明度 + Multiply 混合）；叠加层为 PNG；普通页/笔记页叠加层在笔迹下，源页透明叠加层在笔迹上。
- 导出先写目标同目录 `.tmp-<id>` 临时文件，成功后按 `overwrite` 通过 `publish_temp_file` 原子发布；失败/取消保留已有目标并清理临时文件。`warnings` 为核心兼容字符串（英文/中文），Dart 仅对已知模式本地化。

### 5.1 阅读工作台只读 API（Alpha.11；Alpha.13 扩展搜索 mode，Alpha.14/Alpha.15 未改，Alpha.16 增加 `pageLabels`；schema v2 不变）

以下 3 个 op 均为只读、无持久化缓存/sidecar/工作区副作用，矢量路径将源 PDF 从文档库 `book_source` 资产以 1 MiB 分块流式提取到系统临时目录 `meowo-reader-<id>/`（目录 0700、文件 0600 best-effort），返回前/异常/取消时由 `TempPath` 递归清理，临时路径不返回也不外泄。三者对非书/非法 id/损坏文档沿用 `not_a_book`/`bad_request`/`document_not_found`/`invalid_document_format` 等；**不尝试密码、不抽取/不执行 Launch/file 等动作、无 OCR、不搜索注释/表单内容、不跨页匹配**。Alpha.13 已存文本回退路径不提取源资产/不建临时目录，只读已打开文档连接。Alpha.14 连续滚动布局仅复用这些既有只读 op（文本层/链接 `get_book_page_reader_data`、页模型 `get_page`、向量 `render_book_pages_svg`、搜索 `search_book_text`）与普通 settings，不新增只读白名单或返回字段。Alpha.15 滚动文本选择仅经 `get_book_page_reader_data` 按页读取既有文本行（无新字段/临时语义/白名单），搜索定位仅读既有 `matches[].quads` 与 `index`，不改变响应或错误码。Alpha.16 `get_book_reader_info` 始终新增 `pageLabels`（见下），复用同一资格/源临时提取/清理路径，不在不资格时提取源文件。

| op | 请求 | 返回 |
|---|---|---|
| `get_book_reader_info` | `{documentId}` | `{available, reason, pageCount, outline:[{title,pageIndex,uri,children}], pageLabels:[string]}` |
| `get_book_page_reader_data` | `{documentId, pageIndexes:[1..8 个互异严格整数]}` | `{pages:[{index,width,height,lines:[{text,bbox,fontSize,chars:[{c,quad}]}],links:[{rect,uri,pageIndex,external}]}], failures:[{index,error}]}` |
| `search_book_text` | `{documentId, query, cancelPath?, mode?:"vector"\|"auto"}` | `{query, mode:"vector"\|"stored_text", matches:[{index, snippet, quads}], truncated, cancelled?}` |

**资格与 `reason`（`get_book_reader_info`）**：
- 仅当书为未加密 PDF 矢量（`format=="pdf"`、`vector=="svg"`、`encrypted==false`）且 `book_source` 资产存在、大小 `0 < size ≤ 128 MiB` 才尝试打开源 PDF。其他情况 `available=false`、`outline=[]`、`pageCount` 取存储的 `book.pageCount`；`reason` 为稳定字符串：`epub_fixed_page`、`encrypted_pdf`、`large_source_raster`、`source_unavailable`、`source_open_failed`，或保留的 `vectorFallbackReason`（若存在）；不抽取/不尝试密码。
- 可用时返回 `available=true, reason:"", pageCount, outline`。目录来自 MuPDF `fz_load_outline`：`pageIndex` 为 0-based **源页**索引（内部目标解析成功时 `uri=""`）；外部或未解析 URI 保留 `uri` 且 `pageIndex=null`；无目标节点 `pageIndex=null`。上限：最多 5000 节点、深度 32、title ≤1024 UTF-8 字节、uri ≤2048 UTF-8 字节（UTF-8 安全截断/替换），带节点环防护。MuPDF 加载/转换真正失败抛 `outline_load_failed`（不伪装无目录）；源 PDF 确实没有目录返回 `available=true` 与空 `outline`。
- 未达资格时 `get_book_page_reader_data` 抛 `vector_unavailable`；源资产缺失 `source_unavailable`；加密源 `vector_unavailable`；打开失败 `source_open_failed`。Alpha.13 `search_book_text` 的 `mode:"auto"` 对未达资格书籍改走已存文本回退（见下），`mode:"vector"`/省略保持上述资格错误。
- **`pageLabels`（Alpha.16，始终存在）**：成功响应始终含 `pageLabels`：字符串数组，与源 `pageCount` 等长（`available=true` 且合格）或 `[]`（无自定义标签/不合格/无法安全解析）。仅当书籍为未加密矢量 PDF（`format=="pdf"`、`vector=="svg"`、`encrypted==false`、`book_source` 存在且 `0<size≤128 MiB`）、源页数 ≤5000 且源 PDF 的 `/PageLabels` 可安全读取时尝试自定义标签；每页经 MuPDF `pdf_page_label(ctx,pdf,index,buf,size)`（`pdf_specifics`、在 `fz_try` 内、512 字节缓冲）获取；结果为有效 UTF-8、非空、trim 后 ≤128 UTF-8 字节且不含 C0/C1 控制符时采用，否则该页回退十进制 `index+1`；空结果/异常/malformed 回退十进制；若全部页都为默认十进制则整体返回 `[]`。调用 MuPDF 前先迭代有界预检 `/PageLabels`：深度 ≤32、节点 ≤4096、`/Nums` 对 ≤4096、间接对象 `(num,gen)` 环检测、校验 `/S` 为 `D/R/r/A/a`、`/P` 为字符串、`/St` 为 `1..1,000,000`、`/Limits` 结构、键严格递增且至少 1 对；畸形/环/过深/过大/不合法直接跳过自定义标签返回 `[]`，**绝不使 `get_book_reader_info`/outline 失败**。加密/EPUB/raster/大源/缺失源直接 `[]`，不尝试密码、不新增提取/临时文件/错误码或 outline 语义改变；标签不缓存/不落盘/不写设置。

**`get_book_page_reader_data`**：
- `pageIndexes` 必须存在且为 1..8 个元素、严格 JSON 整数（拒绝 bool/浮点/字符串/溢出）、互异且在 `0..pageCount-1`；否则 `bad_request`。响应按请求顺序返回可解析页；页失败放入 `failures` 并继续其他页。
- 坐标全部是 MuPDF display 点坐标（72 dpi、左上原点、+x 右、+y 下，已含 CropBox/MediaBox/Rotate/UserUnit），**不得二次应用 page transform**；`width/height` 来自 `fz_bound_page`，与 SVG/PNG 页铺满一致；`chars[].quad` 顺序为 `[ulx,uly,urx,ury,llx,lly,lrx,lry]`（左上、右上、左下、右下），行 `bbox` 为字符 quad 并集，`fontSize` 为行内最大有限字号。`links[].rect` 同为 display 点；`external` 由 `fz_is_external_link` 判定；内部链接解析成功给 0-based 源页 `pageIndex`，否则 `null`/未解析保留；URI 清理截断 ≤2048 UTF-8 字节；不自动打开/执行动作。
- 每页上限：≤20,000 字符、≤2,000 链接、单页 JSON ≤4 MiB；超限把该页放入 `failures` 为 `text_layer_too_large`，**不返回半页**。单页 MuPDF 加载/提取异常为 `failures:[{index,error:"page_reader_failed"}]` 并继续；页内非有限 quad/链接坐标跳过，页尺寸非有限/非正视为页失败。`failures` 按请求顺序排序。

**`search_book_text`（Alpha.11 矢量搜索 + Alpha.13 `mode`/已存文本回退）**：
- 请求字段 `documentId`、`query`、可选 `cancelPath`、可选 `mode`（Alpha.13）。`mode` 若出现必须为字符串 `"vector"` 或 `"auto"`，其他字符串/非字符串/`null` 等返回 `bad_request`；省略等价 `"vector"`。`query` 必须为字符串（缺省/类型错误 `bad_request`），有效 UTF-8、不得含 NUL 字节；trim 后非空、≤1024 UTF-8 字节，且至少含一个非 Unicode 空白/控制/格式分隔（`is_query_space_or_control` 集合含 C0/C1/常见空格/`U+3000` 等）的可见字符；否则 `bad_request`。此查询校验在 `auto` 两条路径前先执行；`not_a_book`/`document_not_found` 等沿用。`cancelPath?` 为可选路径（路径规则同通用路径校验）。
- **响应统一带 `mode`**：成功矢量 `{query, mode:"vector", matches:[{index, snippet, quads}], truncated}`；成功回退 `{query, mode:"stored_text", matches:[{index, snippet, quads:[]}], truncated}`；取消 `{cancelled:true, query, mode, matches:[], truncated:false}`（`mode` 为实际路径）。回退 `quads` 始终为空数组，不是 null。
- **`mode:"vector"`（默认/省略，完全保持旧行为与错误）**：按源页顺序逐页用 `fz_search_stext_page_cb`（MuPDF 搜索语义：大小写、全角、跨行空白折叠、连字符选项等），quads 为 display 点坐标且有限。`index` 为 0-based 源页索引；`snippet` 为匹配上下文、UTF-8 安全、控制字符/折叠空白规范化，最多约 160 个 Unicode 标量（编码后字节数可更大，测试上限宽松为 ≤640 字节）；每匹配最多 64 个 quads。全局最多 **200** 个匹配：达到第 201 个命中时停止并 `truncated=true`；恰好 200 个命中时 `truncated=false`。无命中 `matches:[]`。
- **`mode:"auto"`（Alpha.13）**：先做 `prepare_reader_book` 元数据资格判断。仅当资格成立（`format=="pdf"`、`vector=="svg"`、`encrypted==false`、`book_source` 资产存在且 `0 < size ≤ 128 MiB`）走向量路径；**资格成立后的源打开/临时提取/渲染/搜索失败保持原错误**（`source_open_failed`、`source_unavailable`、`text_layer_too_large`、`page_reader_failed`、`outline_load_failed` 等价稳定错误），不得静默回退到已存文本。资格不成立（EPUB、加密含 owner-only、超大源、缺失/不可用源等）走已存文本回退：
  - 使用已打开只读文档连接（`open_document_db(path,true)`）只 SELECT `pages` 表 `text_content` 与元数据：条件 `is_note_page=0 AND source_index IS NOT NULL AND source_index>=0`，按 `source_index, page_index, id` 升序；跳过非整数/负/越界 `source_index`；`index` 为 0-based `source_index`；**不读取/提取源资产，不创建临时文件/目录**；不搜索笔记页、正文 `body_json`、标题/作者、附件名、批注元素、注释/表单。
  - 文本归一：每页原存储 `text_content` NULL 当空、UTF-8 清理、按 Unicode 标量边界截断至 256 KiB；查询与页面各自将 Unicode 空白/控制符（与 `mupdf_reader.h` 内部 `is_fold_space_or_control`/`is_query_space_or_control` 同一集合）折叠为单个 ASCII 空格并 trim 首尾；**仅 ASCII `A`–`Z` 小写折叠**（不做 Unicode casefold/全角/变音符）；查询与折叠页文本做字面量子串 KMP 页内从左到右不重叠匹配（`%`/`_`/正则字符按字面），仅页内可跨换行（已折叠为空格），不跨页。
  - 命中 snippet：UTF-8 安全、无 NUL、控制/空白折叠、≤160 Unicode 标量且 ≤640 UTF-8 字节，以匹配为中心的连续窗口（匹配更长时取匹配起点前 160 标量），保留原大小写；全局最多 200 命中，第 201 个时停止并 `truncated=true`，恰好 200 为 false；`query` 仍为 trim 后原始查询。
  - 无任何非空存储文本：返回既有 `vector_unavailable`，消息 `Book has no stored searchable text`（不区分书籍完全不资格与所有源页文本为空）；有存储文本但零命中：成功返回 `mode:"stored_text"`、空 `matches`、`truncated:false`。
  - 取消：`cancelPath` 在扫描前、每页、折叠中与匹配循环中（约每 4096 标量）检查；确定性取消测试钩子仅存在于 C++ 内部测试（无 ABI/协议/公开字段）；取消清空 matches 并返回 `{cancelled:true, query, mode, matches:[], truncated:false}`；取消不返回部分命中，不创建/遗留临时文件。
- 矢量路径每页搜索文本构造上限：20,000 字符、4,000 行、4 MiB，超限抛 `text_layer_too_large`；单页加载/提取/搜索异常抛 `page_reader_failed`（之前页的结果一并清空丢弃）；不搜索注释/表单/OCR/扫描图页，不跨页匹配。
- 矢量路径若提供 `cancelPath`，在开始、源提取前后、逐页、文本构造期间与每次命中回调检查取消文件；取消返回 `{cancelled:true, query, mode:"vector", matches:[], truncated:false}`，并清理临时目录。
- Dart `MeowoRepository.searchBookText`/`getBookPageReaderData`/`getBookReaderInfo` 在 worker isolate 中异步调用这些 op；`searchBookText` 固定发送 `mode:"auto"`（生产一律 auto）；`listSettings` 通过 worker 按 `offset` 分页聚合（见 `ux.md`/`architecture.md`）。

## 6. 后台 worker 约定

Dart 慢操作（`import_book`, `import_markdown`, `probe_book`, `render_book_pages_svg`, `export_pdf`, `add_asset_file`, `export_document`, `extract_asset`（Alpha.12 `extractAssetAsync`）, `list_documents`/`list_folders`（Alpha.12 `listDocumentsAsync`/`listFoldersAsync`）, `list_assets`/`delete_asset`（Alpha.13 `listAssetsAsync`/`deleteAssetAsync`；`delete_asset` 为写 op）, `get_book_reader_info`, `get_book_page_reader_data`, `search_book_text`, `list_settings`）在 `Isolate.run` 中：
```
MeowoCore.open(root, acquireLock: false) → call(op, args) → close()
```
返回值必须是可跨 isolate 传输的普通 Map/List/primitive；错误包装为 `{ok:false, code, message}` 后主线程抛出 `MeowoException`。worker 打开工作区时要求目录与 `workspace.sqlite` 已存在，**不创建/归档**，跳过 `reconcile_catalog` 与 `cleanup_import_artifacts`；不参与 UI 生命周期。**Alpha.12**：worker 打开遇只读权限/FS 条件会回退严格只读连接（见 §1），此时 `workspace_info.readOnly=true` 且写/非白名单 op 返回 `workspace_read_only`；可写 worker 不变。Dart `MeowoRepository` 对只读句柄上的 worker 写操作（`add_asset_file`/`import_book`/`import_markdown`/Alpha.13 `delete_asset`）直接抛 `workspace_read_only`；`extract_asset`/`list_documents`/`list_folders`/`list_assets`/`list_settings`/阅读只读 op 不在 `_workerWriteOps`，只读仓库允许其 worker 执行（同步 API 保留）。`listDocumentsAsync`/`listFoldersAsync` 对响应做严格解析（`items` 非列表/条目非对象 → `bad_core`），`extractAssetAsync` 严格解析 `path/size/mime`；Alpha.13 `listAssetsAsync`/`deleteAssetAsync` 分别严格解析资产列表与删除响应（畸形 `bad_core`，见 §4）；`WorkspaceController` 以 latest-wins generation/旧结果保留/错误保留驱动异步目录刷新；`AttachmentsSheet` 以 generation/mounted/disposed/busy/opening 守卫驱动异步附件列表/删除（见 `architecture.md`/`ux.md`）。**Alpha.14 未改 worker 集合/包装/`_workerWriteOps`**：富 Markdown 与滚动几何/布局/tile 构建均在 UI isolate 执行，不新增 worker；滚动页加载复用现有 `get_page`（经 `loadReaderPageModel` 在主句柄读并先让出事件循环），向量批复用现有只读 `render_book_pages_svg` worker（`updateReaderWindow` 单在飞 ≤8 页批合并/陈旧丢弃），文本层/链接复用 `get_book_page_reader_data`，设置复用 `get_setting`/`set_setting`。**Alpha.15 同样未改 worker 集合/包装/`_workerWriteOps`**：滚动选择仅新增复用既有只读 `get_book_page_reader_data` 的单源页 `ensureReaderTextLinesForPageIndex`（去重/缓存/只读允许，不写文件/设置）；搜索定位消费既有结果；文本适应走既有主句柄 `save_document`；临时清理不调用核心 worker。**Alpha.16 同样未改 worker 集合/包装/`_workerWriteOps`**：`listDocumentsAsync`/`search`/`getBookReaderInfo` 等复用既有 worker 与白名单，仅附加 `includeSnippets` 请求字段/解析 `snippets`/`pageLabels`；页标签解析复用既有 `get_book_reader_info` worker 路径；导出范围不新增 worker（既有 `export_pdf` 子集）。

## 7. 进度文件与临时文件

- 进度文件是最佳努力且非事务性：导入 `rendering` 阶段核心直接截断写，导入 `saving/done` 与 PDF 导出进度使用临时文件替换（`.tmp`/唯一后缀）；读取端忽略解析失败，进度失败不影响主操作。
- 导入源资产大小在写入前检查；页面 PNG 逐页提交到隐藏临时文档（`.import-<id>.meowo`）；Markdown 导入使用 `.create-<id>.meowo`；发布使用 `publish_temp_file(..., overwrite=false)`。进程崩溃残留的 `documents/.*` 与 `.import/` 在下次可写工作区启动时清理，worker/只读不清理。
- 导出临时目标（`<target>.tmp-<id>`）、源 PDF 临时提取、SVG 渲染临时文件、PDF 导出临时目录、阅读器源 PDF 临时目录（`meowo-reader-<id>/`，含 `source.pdf`）使用唯一后缀/系统临时目录，在结束、取消或异常路径清理；目标发布失败不删除已有目标（临时文件由 `TempPath` 清理）。Alpha.13 `search_book_text` 的 `stored_text` 回退不创建上述任何临时文件/目录（也不触碰 `meowo-reader-*`）。Alpha.14 富 Markdown/滚动布局不新增临时文件/目录；滚动矢量批复用 `render_book_pages_svg` 既有临时提取与清理，页模型/文本层/设置不产生临时文件。Alpha.15 同样不新增 native 临时文件协议；`meowo-open`（Dart/Android）清理只作用于对应临时/cache 目录，不触碰 `meowo-reader-*`/导出临时目标。Alpha.16 `includeSnippets` 不创建任何文件；`pageLabels` 复用既有阅读 op 临时提取/清理（不合格直接 `[]` 不提取）；导出范围复用既有导出临时目标/清理。
- Alpha.12 附件/资产打开（Dart `EditorController.openAsset`/`openAttachment`）在系统临时目录创建每次唯一的 `meowo-open/<documentId>/<uuid>/<safeName>` 子目录并异步提取（避免同名覆盖与外部 viewer 读取竞态）；`safeName` 替换路径非法字符并 trim，空/`.`/`..` 回退 `asset`。Alpha.15 起改为有界 7 天 best-effort 自动清理（`openAsset` 创建前 `protectOpenTempPath`；Dart `MeowoApp` 首帧/12h/resume ≥6h 节流、单次 ≤512 扫描/≤64 删除、进程注册表保护/符号链接与特殊项跳过/root 与 doc 父目录保留/错误吞掉/不触碰 `meowo-assets-*`/native TempPath）；Android 对 `cacheDir/meowo-open/staged-<uuid>` 另行以两阶段 NIO `Files.walkFileTree`（不 FOLLOW_LINKS）7 天有界清理并保护进程级 `openedStagedPaths`；失败提取目录保留至 7 天清理（不在 viewer 返回时删除）；跨进程/重启竞态、外部 viewer >7 天后仍访问旧文件失败、最终删除后微小竞态为可接受残余；Kotlin 清理运行期未验证（静态断言 + Dart 测试）。
- 阅读器临时目录的 0700/文件 0600 权限为 best-effort（`chmod` 失败不中止）；只用于本次只读提取，不缓存、不写回资产/文档/工作区，退出后不保留。
