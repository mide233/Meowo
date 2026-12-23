# 数据格式（Format v2）

本文件定义 `workspace.sqlite` 与 `.meowo` 文档数据库 v2。两者均为 SQLite 3；不兼容 Alpha.8 及更早的 JSON payload 格式。

> 通用 PRAGMA 标识：`application_id = 0x4D454F57`（"MEOW"），文档 `user_version = 2`，工作区 `user_version = 2`。
>
> **Alpha.11（Reading Studio）不改变 schema**：没有新表/列/索引/FTS/迁移，`user_version` 仍为 2；只增加阅读/书签的 `settings` 键、`open_document` 摘要 `annotationCount`、`get_page` 的 `textContent` 返回与更严格的保存/`book_json` 校验。
>
> **Alpha.12（Study Pro）仍不改变 schema**：无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind；形状以既有 `stroke` 元素的折线 `points` 保存（无新 kind），文本/正文样式更新既有 `fontSize/lineHeight/color/align/opacity` 字段并保留 Markdown，页面背景使用既有 `pages.background`（Dart `PageSummary.background`/`copyWith`）；`reading.*`/`bookmarks.*` 仍仅在工作区 `settings`，不在 `.meowo` 快照；`diffPage` 元素索引 upsert `save_document` 契约不变；原生只读 worker 回退不产生持久数据。
>
> **Alpha.13（Stored-Text Search & Polish，历史交付，仍不改变 schema）**：无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/文档字段；新增唯一工作区全局设置键 `editor.recentColors`（紧凑 JSON v1，最多 8 个不透明 `#rrggbb`、≤256 UTF-8 字节，Dart `core/editor_preferences.dart` 编解码，损坏宽容清空，只读不写，不加入 purge 清理，不在 `.meowo` 快照）；`search_book_text` 的 `mode` 仅是可选的协议 JSON 请求/响应字段（不落盘），已存文本回退只读取既有 `pages.text_content`，不写表/索引/临时文件；其余 schema v2 与既有设置键不变。
>
> **Alpha.14（Rich Markdown & Continuous Scroll）仍不改变 schema**：无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/文档字段；富 Markdown 仅为展示层，已保存的 `markdown`/`body_json.markdown` 字符串、几何/样式字段与源页不可变规则**完全不变**（画布/缩略图/PNG/PDF 叠加层/预览解析渲染，不落盘派生文本）；新增唯一工作区全局设置键 `reader.layout`（字符串 `paged` 或 `scroll`，默认 `paged`；Dart `core/reading_preferences.dart` `ReaderLayout`/`decodeReaderLayout`/`encodeReaderLayout` 编解码，缺失/损坏/未知回退 `paged`，只读不写，写入失败吞掉，不加入 purge 清理，不在 `.meowo` 快照；原生仅通用 key/value ≤4096 字节校验，不解析语义）；Alpha.13 `search_book_text` 的 `mode` 与 `editor.recentColors` 语义不变，`reading.*`/`bookmarks.*` 不变。
>
> **Alpha.15（Scroll Text Selection, Search Focus, Cleanup & Text Fit，历史交付，保留）仍不改变 schema**：无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/文档字段/设置键；无新原生 op/错误码/白名单项/C ABI 变更（核心仅版本字符串 `1.0.0-alpha.15`）。滚动单页文本选择/活动搜索命中定位仅为只读 UI 状态/滚动偏移，不写文档/设置/磁盘；文本框显式适应（`fitTextElementToContent`）仅更新既有 `text` 元素的 `h` 几何字段（经既有 `save_document` 批次与不变量校验，原始 Markdown/样式/x/y/w 保留）；`meowo-open` 与 Android `staged-*` 清理仅操作系统临时目录/cache 下临时叶目录，不入库、不读写工作区/文档/设置。Dart `BookSearchMode`/`search_book_text` `mode`、`reading.*`/`bookmarks.*`/`editor.recentColors`/`reader.layout` 语义全部不变。
>
> **Alpha.16（Library Search Snippets, PDF Page Labels & Export Scopes，历史交付，保留）仍不改变 schema**：无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/文档字段/设置键；无新原生 op/C ABI/错误码/白名单项/worker 方法（核心仅版本字符串 `1.0.0-alpha.16` 与两个加性协议字段）。资料库片段仅响应字段（读取既有 catalog `documents.search_text`，不写文档/设置/不建索引/临时文件）；PDF 页标签仅 `get_book_reader_info` 响应字段（读取源 PDF `/PageLabels`，不写文档/设置/不新增持久化/提取/临时文件）；PDF 导出范围 `PdfExportScope` 仅 UI 内存快照与页面子集选择（复用既有 `export_pdf` 管线，不改 `.meowo`/导出文件格式/静态无文本层语义）。`reading.*`/`bookmarks.*`/`editor.recentColors`/`reader.layout` 语义全部不变。
>
> **Alpha.17（Search Follow-through & Read-only Markdown Export）仍不改变 schema**：无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/文档字段/设置键；无新 C ABI/错误码/worker 方法。原生仅新增只读 op `export_markdown`（请求 `{documentId,targetPath,overwrite?}` → 响应 `{path,size}`；加入只读白名单、非 Dart `_workerWriteOps`），以只读连接打开文档并单次 deferred 读事务投影既有表列，写出独立用户 `.md` 目标文件（确定性 Markdown v1，见 §4.1），不写资料库/文档/设置、不调用 MuPDF/OCR/提取源资产；输出文件不属于 `.meowo`/workspace 数据格式；依赖 SQLite JSON1，已在 Linux 与 Pixel 3 XL Android 15 真机运行期验证（其它 Android 版本未验证）。Dart 书内搜索自动滚动/持久搜索条/分页命中定位/书签复制 Markdown 仅会话内状态与系统剪贴板，不落盘、不写设置/文档。`reading.*`/`bookmarks.*`/`editor.recentColors`/`reader.layout` 语义全部不变。

## 1. 工作区 `workspace.sqlite`

位置：资料库根目录（默认应用支持目录 `library/`，或 `MEOWO_LIBRARY` 环境变量指定）。

```sql
CREATE TABLE folders (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  parent_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
  created_at INTEGER NOT NULL
);
CREATE TABLE documents (
  id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  kind TEXT NOT NULL,
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  folder_id TEXT REFERENCES folders(id) ON DELETE SET NULL,
  favorite INTEGER NOT NULL DEFAULT 0,
  deleted_at INTEGER,
  last_opened INTEGER,
  page_count INTEGER NOT NULL DEFAULT 0,
  book_format TEXT,
  author TEXT,
  search_text TEXT NOT NULL DEFAULT ''
);
CREATE TABLE settings (
  key TEXT PRIMARY KEY,
  value TEXT NOT NULL
);
```

- **连接参数**：可写连接 WAL、`synchronous=FULL`、`foreign_keys=ON`、5 s busy timeout；只读连接（第二实例）使用 SQLite 只读打开 + `PRAGMA query_only=ON; PRAGMA foreign_keys=ON;`。若只读目录下普通只读打开失败且**不存在** `-wal`/`-shm` 旁文件，回退 `file:...?...&immutable=1` URI 只读打开（有 WAL/SHM 时不回退，避免读取旧快照）。**Alpha.12 worker 只读回退（Alpha.13/Alpha.14/Alpha.15/Alpha.16/Alpha.17 不变）**：`Workspace(take_lock=false)` 读写打开若连接实际只读（`sqlite3_db_readonly != 0`）或遇只读权限/文件系统错误（`storage_open_failed` 或 `storage_failed` + SQLite `READONLY`/`PERM`/`CANTOPEN`），改以相同的严格只读规则打开（`read_only_=true`、`query_only`、仅无旁文件时 immutable）；worker 不创建/归档/清理/加锁/写 sidecar，`workspace_info.readOnly=true`，写操作 `workspace_read_only`；可写 worker 不变；只读目录/文件带 `-wal/-shm` 旁文件的极端组合仍可能 `workspace_unavailable`，不会丢 WAL 帧。
- **打开校验**：校验 `application_id`、`user_version=2` 及 `folders/documents/settings` 全部必需列与主键。忙碌/锁/临时 I/O 错误返回 `workspace_unavailable`，不归档；无效/旧格式才进入归档流程。
- `settings`：key 1–64 位 `[A-Za-z0-9_.-]`，value ≤4096 字节。内置 `locale`（`zh`/`en`/空=系统）、`theme`（`light`/`dark`/空=系统）；Alpha.11 起还使用按文档键控的阅读状态与书签（仅存于工作区 settings，**不包含在 `.meowo` 快照导出中**）：
  - `reading.<documentId>`：紧凑 JSON `{"v":1,"pageId":"<pageId>","pageIndex":N}`；`pageIndex` 为非负整数，编码后 ≤128 UTF-8 字节。解码损坏/超限/越界/错误版本按无进度处理（打开书籍时依次按 `pageId`、有效 `pageIndex`、回退第 0 页）。
  - `bookmarks.<documentId>`：紧凑 JSON `{"v":1,"marks":[{"p":"<pageId>","label":"..."}]}`；label trim 后 ≤40 个 Unicode 标量且 ≤120 UTF-8 字节；最多 40 条且整个 value ≤4096 字节。解码损坏/超限/非法条目不崩溃（跳过/空列表，重复 `p` 保留首个）；下一次合法变更才覆盖。
  - 命名空间由 `reading.`/`bookmarks.` 前缀 + 文档 ID 构成（UUIDv7 下 ≤64 字节）；只读工作区只读取不写入；永久删除（purge 系列）成功后 best-effort 删除这两个键（失败不使 purge 失败），移入回收站/恢复保留设置。
  - 长度/格式不合法由 `set_setting` 的通用 key/value 校验或 Dart 编解码层拒绝；原生存储层不解析这些 JSON 值。
  - Alpha.12 未新增 settings 键；`additiveSelection` 等为纯 UI 状态不落盘；形状/样式/背景变更通过 `save_document` 写文档既有字段，不写 workspace settings。
  - **Alpha.13（历史，保留）**：新增全局设置键 `editor.recentColors`（**不按文档**），值为紧凑 JSON v1 `{"v":1,"colors":["#rrggbb",...]}`：最多 8 个颜色、仅不透明色、小写 `#rrggbb`（`colorToHex`）、整个 value ≤256 UTF-8 字节；Dart `core/editor_preferences.dart` 的 `decodeRecentColors` 对缺失/非法 JSON/错误版本/错误类型/非法或非不透明 hex/重复项/超长宽容处理（丢弃非法，去重保留首次按 `toARGB32()`，截断 8，全无效则空），`encodeRecentColors` 对 >8/非不透明/重复/编码后 >256 字节返回 null（控制器不写）。只读会话只读不写；设置写失败被控制器吞掉，不影响颜色动作/保存/历史/通知；不加入 purge 清理；不在 `.meowo` 快照；原生仅做通用 key/value 长度/格式校验，不解析 JSON。`search_book_text` 的 `mode` 不写 settings、不产生持久数据。
  - **Alpha.14（历史交付，保留）**：新增全局设置键 `reader.layout`（**不按文档**），规范值为 `paged` 或 `scroll`（默认/缺失/未知/损坏→`paged`；Dart `core/reading_preferences.dart` `ReaderLayout { paged, scroll }`、`readerLayoutSettingKey = 'reader.layout'`、`decodeReaderLayout`/`encodeReaderLayout`；编码只产生 `paged`/`scroll`）。Controller 仅在可写（`!readOnly`）时尝试 `set_setting`，try/catch 吞掉错误且不破坏当前阅读布局；只读不写；不加入 purge 清理；不在 `.meowo` 快照；原生仅通用 key/value 长度/格式校验（≤4096 字节），不解析语义。`reading.<docId>`/`bookmarks.<docId>`/`editor.recentColors` 语义不变；无其他新 settings/表/列/索引/元素 kind/缓存/sidecar。
  - **Alpha.15（历史交付，保留）**：**无新设置键**；滚动文本选择/搜索命中定位不读写 settings（仅会话内 UI 状态/滚动偏移；`reader.layout` 仍只由显式布局切换按 Alpha.14 规则读写）；`fitTextBox` 为 ARB 按钮 tooltip 而非 settings；`meowo-open`/staged 清理不写 settings/工作区（仅 OS 临时目录/cache 临时目录）；`reading.*`/`bookmarks.*`/`editor.recentColors`/`reader.layout` 语义与 purge 规则不变。
  - **Alpha.16 历史**：**无新设置键**；资料库片段（catalog `search_text` 响应字段）、PDF 页码标签（源 PDF 响应字段）、导出范围（UI 内存快照/选择）均不写入 settings/文档/磁盘；`includeSnippets`/`pageLabels` 是协议 JSON 字段而非持久数据；`reading.*`/`bookmarks.*`/`editor.recentColors`/`reader.layout` 语义与 purge 规则不变；未新增表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind。
  - **Alpha.17**：**无新设置键**；搜索自动滚动/持久搜索条/分页命中定位/书签复制 Markdown 均不写入 settings/文档/磁盘（书签复制仅系统剪贴板）；`export_markdown` 不写 settings/文档/资料库（只写用户选择的目标 `.md` 文件，经目标同目录独占临时文件+`publish_temp_file` 原子发布）；`reading.*`/`bookmarks.*`/`editor.recentColors`/`reader.layout` 语义与 purge 规则不变；未新增表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind。
- **目录表是可重建索引**：每次可写且取得写锁打开（`take_lock=true`）执行 `reconcile_catalog`，扫描 `documents/*.meowo`，修复/补齐标题、类型、时间、页数、书籍格式、作者、搜索文本；只删除文件确实不存在的陈旧行；文件存在但损坏/暂时不可读时保留现有 catalog 行及其文件夹/收藏/回收站/最近打开字段。导入/保存/改名/资产变更/删除/恢复后也会 `sync_document_catalog`。
- **旧/无效工作区**：在取得写锁且非只读时，移动到根目录 `legacy-archive-<毫秒时间戳>/`（冲突加 `-1` 等后缀），条目包括 `workspace.sqlite`、`workspace.sqlite-wal`、`workspace.sqlite-shm`、`workspace.sqlite-journal`、`documents/`、`.import/`；每个 rename 记录，任一失败逆序回滚已移动项、删除空归档目录并返回 `workspace_archive_failed`；无条目时删除空归档目录且不写 `legacyBackup`。成功后记录路径到 `workspace_info.legacyBackup` 并新建空库；只读模式或 worker 打开旧库返回 `workspace_format_unsupported`。
- **回收站**：`deleted_at` 非空；`purge_document`/`bulk_purge_documents`/`empty_trash` 先校验并删除 `documents/<id>.meowo` 及 `-wal/-shm/-journal` 旁文件，删除失败（如无权限）返回 `storage_failed` 且**不删除 catalog 行**，成功后才删除数据库行。

## 2. 文档 `documents/<id>.meowo`

单文件 SQLite 数据库：内容 + 资产 BLOB 自包含。

```sql
CREATE TABLE document (
  id TEXT PRIMARY KEY,
  title TEXT NOT NULL,
  kind TEXT NOT NULL CHECK(kind IN ('paged','infinite','book')),
  created_at INTEGER NOT NULL,
  updated_at INTEGER NOT NULL,
  paper_json TEXT NOT NULL,
  book_json TEXT,
  brushes_json TEXT NOT NULL
);
CREATE TABLE pages (
  id TEXT PRIMARY KEY,
  page_index INTEGER NOT NULL,
  width REAL NOT NULL,
  height REAL NOT NULL,
  background TEXT NOT NULL DEFAULT 'blank',
  is_note_page INTEGER NOT NULL DEFAULT 0,
  source_index INTEGER,
  source_asset_id TEXT,
  body_json TEXT,
  text_content TEXT NOT NULL DEFAULT ''
);
CREATE INDEX pages_order_idx ON pages(page_index);
CREATE TABLE layers (
  id TEXT PRIMARY KEY,
  page_id TEXT NOT NULL REFERENCES pages(id) ON DELETE CASCADE,
  layer_index INTEGER NOT NULL,
  name TEXT NOT NULL DEFAULT '',
  visible INTEGER NOT NULL DEFAULT 1,
  locked INTEGER NOT NULL DEFAULT 0,
  opacity REAL NOT NULL DEFAULT 1.0
);
CREATE INDEX layers_page_idx ON layers(page_id, layer_index);
CREATE TABLE elements (
  id TEXT PRIMARY KEY,
  layer_id TEXT NOT NULL REFERENCES layers(id) ON DELETE CASCADE,
  element_index INTEGER NOT NULL,
  kind TEXT NOT NULL CHECK(kind IN ('stroke','text','image','attachment')),
  data_json TEXT NOT NULL
);
CREATE INDEX elements_layer_idx ON elements(layer_id, element_index);
CREATE TABLE assets (
  id TEXT PRIMARY KEY,
  name TEXT NOT NULL,
  mime TEXT NOT NULL,
  kind TEXT NOT NULL,
  size INTEGER NOT NULL,
  bytes BLOB NOT NULL
);
```

索引非唯一；打开文档时校验**全部表列与主键**、`application_id`/`user_version`、`document` 表恰好一行、`kind` 枚举、`title` 有效 UTF-8、`paper_json`/`brushes_json` 与非空 `book_json` 为严格 JSON 对象；读取页/元素时严格解析 `body_json`/`data_json` 并校验元数据一致。损坏/不合法返回 `invalid_document_format`（旧 `user_version=1` 为 `legacy_document_format`，其它版本为 `unsupported_document_version`）；只读/IO 错误保留为存储错误。文档路径若为符号链接或非普通文件拒绝打开；打开写入时 WAL/FULL，只读时只读连接/query_only（同 §1 回退规则）。顺序连续性由 `save_document` 事务末尾统一校验。Alpha.13/Alpha.14/Alpha.15/Alpha.16/Alpha.17 未增删任何表/列/索引/约束。

### 2.1 `document` 行字段 JSON

- `paper_json`：`{"preset":"A4|A5|B5|Letter|Legal|custom","width":pt,"height":pt,"landscape":bool,"background":"blank|ruled|grid|dotted"}`；自定义纸张请求单位为 mm（50–2000），存储为 pt。横版交换宽高；非法预设/背景返回 `bad_request`。
- `brushes_json`：`{"pen":{"curve":[[x,y],...]},"highlighter":{"curve":[[x,y],...]}}`；曲线点为 0..1 归一化控制点（至少 2 个；默认 5 点直线）。Alpha.13 内置笔刷预设/最近颜色不写入 `brushes_json`（预设仅修改内存/保存时的元素颜色/画笔槽位；最近颜色存工作区全局 `settings`）。
- `book_json`（仅 `kind=book`）：`{"format":"pdf|epub","mime":"application/pdf|application/epub+zip","assetId":"<source asset>","pageCount":N,"title":"","author":"","vector":"svg|raster","vectorFallbackReason":"<reason>","encrypted":bool}`。`vectorFallbackReason` 仅 `vector=raster` 时写入，值可为 `epub_fixed_page`、`encrypted_pdf`、`large_source_raster`；导出期回退原因（`source_stream_failed` 等）不写回文档。
  - 严格校验（`validate_book_payload`，失败 `invalid_document_format`）：对象；字符串字段 `format/mime/assetId/title/author/vector/vectorFallbackReason` 若出现必须为有效 UTF-8 字符串（`format` 仅 `pdf|epub`，`vector` 仅 `svg|raster`）；`encrypted` **必须存在且为 bool**；`pageCount` 若出现必须为整数且 0..INT32_MAX。
  - 矢量条件：源为 PDF、未加密（含 owner-only 加密检测）、源大小 ≤128 MiB。Alpha.13 书内搜索 `auto` 资格判定复用同一元数据（未加密矢量 PDF、`book_source` 0<size≤128 MiB），不满足时回退已存文本。
- **文档标题**：trim 后为空回退 `Untitled`；最长 **500 UTF-8 字节**，按完整 Unicode 码点截断（绝不截断多字节字符）。

### 2.2 页面

- `width`/`height` 为页面 pt（书页取 MuPDF 显示边界，含裁剪/旋转后的显示尺寸），必须 `0 < 尺寸 ≤ 20000 pt` 且有限。
- `background`：`blank|ruled|grid|dotted`；书源页以白色为底（`background` 常用 `blank`）；笔记页/普通页按图案绘制。Alpha.12 起 `EditorController.setPageBackground` 可在非只读的 `paged`/`infinite`/book 笔记页修改背景并同步 `PageSummary.background`（撤销/重做/保存/导出）；book 源页背景保持不可变（控制器通知 `book_source_immutable` 不写）。
- `is_note_page`：`book` 中 0=源页，1=可编辑笔记页；普通 `paged`/`infinite` 文档**不允许**存在笔记页（`invalid_structure`）。
- `source_index`/`source_asset_id`：书源页对应的 0 基源 PDF 页索引与非负整数范围，及页面 PNG 资产 ID（`book_page`）；类型/范围严格校验。Alpha.13 已存文本搜索回退只选取 `is_note_page=0 AND source_index IS NOT NULL AND source_index>=0` 的页，按 `source_index, page_index, id` 排序，跳过非整数/负/越界 `source_index`，结果 `index` 为 0-based `source_index`；不读取 `source_asset_id`。
- `body_json`：页面正文（可空）：`{"type":"text","layoutMode":"body","markdown":"...","fontSize":16,"lineHeight":1.5,"color":"#222222","align":"left|center|right","opacity":1,"x":48,"y":48,"w":...,"h":...}`；非空必须为 JSON 对象。Alpha.12 `EditorController.updateBodyStyle` 在 book 笔记页/普通 `paged` 页更新既有样式字段（保留 markdown 与几何；控制器 clamp 字号 `4..200`、行高 `1..3`、透明度 `0..1`），对 `infinite`/book 源页/无正文拒绝并通知 `body_no_book_source`；存储 schema/校验不变。
- `text_content`：仅导入时写入的书页提取文本（≤256 KiB/页，UTF-8 安全截断，用于搜索与 Page Text 展示；空白/扫描/无文本层可为空；**不是 OCR，也不是阅读器动态文本层**）；普通页为空。保存页时若请求显式带 `textContent`，必须为字符串、有效 UTF-8 且 ≤256 KiB（否则 `bad_request` 且批次回滚）；省略/未带时保留数据库中已有值。`get_page` 返回 `textContent` 时同样按 256 KiB 上限安全截断/清理（含历史异常值防御）；Dart `toPageWriteJson` 不写回该字段。Alpha.13 已存文本搜索回退只读该列：NULL 当空、UTF-8 清理、按标量 256 KiB 截断，绝不修改/重写该列；不搜索笔记页/正文。`search_book_text` 的 `mode`/结果不落盘。**Alpha.14** 富 Markdown 仅展示层：`body_json.markdown`/文本元素 `data_json.markdown` 的原始字符串、几何与字段严格校验/保存规则完全不变，不新增列/字段/派生文本落盘；Alpha.14 滚动布局偏好不写入文档。**Alpha.16 历史** 资料库片段/PDF 页标签/导出范围均不入库、不改 `text_content`/`search_text` 列/表结构；`snippets` 仅由既有 catalog `search_text` 即时生成，`pageLabels` 仅由源 PDF 即时读取。**Alpha.17** `export_markdown` 只读 `text_content`（仅书籍非笔记源页，UTF-8 清理并按 256 KiB UTF-8 边界截断后用于 `Source text:` 围栏回退），绝不修改/写回该列；普通文档/笔记页不读取 `text_content`；搜索/书签复制/持久条均不写 `text_content` 或 `search_text`。
- **源页语义**：`book` 源页的宽高、背景、`source_index`、`source_asset_id`、`is_note_page`、`body_json`、`text_content` 均不可修改；源页不可增删/重排；但**允许在源页图层上保存批注元素**（笔迹/文本/图片/附件）。
- 每页至少 1 层、最多 5 层；`paged` 文档 1–500 页；`infinite` 恰好 1 页；`book` 至少 1 页（不设 500 页上限），源页集合与相对顺序必须保持。

### 2.3 图层与元素

图层：`id, page_id, layer_index, name, visible, locked, opacity`。`name` 为空表示 UI 显示自动本地化名称（Layer N / 图层 N）。`opacity` 为 0..1 有限数；`layer_index` 在每个页内从 0 连续。插入/更新图层时 `page_id` 必须存在（否则 `bad_request`）。

元素 `data_json`（`id`/`type` 必须与表列一致）：
- `stroke`：`{"id","type":"stroke","color":"#RRGGBB","width":pt,"opacity":0..1,"highlighter":bool,"points":[[x,y,pressure],...]}`。Alpha.12 形状工具（直线/箭头/矩形/椭圆）以普通 stroke 折线保存：`color=penColor`、`width=penWidth`、`opacity=1`、`highlighter=false`、每点 pressure=1.0；箭头 5 点 retraced，矩形 5 点闭合（首尾同点），椭圆 `ellipseSegments+1` 点闭合，线 2 点；无新元素 kind/字段/填充/端点类型，PNG/PDF 导出按普通笔迹路径处理。Alpha.13 笔刷预设只影响应用到当前笔/荧光笔槽位的颜色/宽度与后续绘制/样式值；不新增字段。
- `text`：`{"id","type":"text","x","y","w","h","markdown","fontSize","lineHeight","color","align","opacity"}`。Alpha.12 `updateTextElementStyle` 更新既有字段（控制器 clamp 字号 `4..200`、行高 `1..3`、透明度 `0..1`，非有限忽略，保留 markdown）；损坏几何在控制器侧修复为有限、最小 `40×24`、位于页界（无限画布在 `kInfiniteCanvasBounds` 内），存储格式/严格校验不变。Alpha.13 笔刷预设仅影响新绘制/槽位样式值，不新增字段。Alpha.14 富 Markdown 解析 `markdown` 仅用于绘制/测量/导出叠加层/预览，不回写、不新增字段；无法解析/超复杂度时回退 `plainTextFromMarkdown` 展示，原始 `markdown` 保持原样。Alpha.15 `fitTextElementToContent` 仅更新既有 `h` 字段（共享 `measureMarkdownText`，最小 24 且 clamp 页界/无限画布界）并经 `_repairedTextGeometry` 修复几何，保留 x/y/w/markdown/样式；`updateTextElementStyle` 不自动改高度。Alpha.16 未改元素/文本字段或保存校验。Alpha.17 未改元素/文本字段或保存校验：`export_markdown` 只读可见层 `text` 元素 `data_json`（校验 id/type 匹配、`markdown` 字符串、x/y 缺失/null 默认 40、非数字/非有限 → `invalid_document_format`），不读/不改 stroke/image/attachment `data_json` 或 points，且不写回文档。
- `image`：`{"id","type":"image","assetId","x","y","w","h","cropLeft","cropTop","cropRight","cropBottom","rotation":0|90|180|270,"flipH","flipV","opacity"}`
- `attachment`：`{"id","type":"attachment","assetId","name","mime","size","x","y","w","h","opacity"}`

元素 JSON 严格校验（`save_document` 事务内失败整体回滚）：
- 数值字段（`x/y/w/h/width/fontSize/lineHeight/opacity/rotation/crop*/size`）若出现必须为有限数字；`opacity` 在 0..1；
- `color/align/markdown/name/mime/assetId` 若出现必须为字符串；`highlighter/flipH/flipV` 必须为布尔；
- `points` 必须为数组，每点长度 2–3 且值为有限数字；`type` 仅 `stroke|text|image|attachment`；
- 插入/更新元素时 `layer_id` 必须存在（否则 `bad_request`）；空对象/非法类型/非法点/未知背景等返回 `bad_request`。

不变量（`save_document` 事务内统一校验，失败整体回滚）：
1. 页/层/元素索引在各自作用域内从 0 连续无空缺（页按文档、层按页、元素按层）。
2. 每页 1–5 层；页数符合文档类型限制；非 `book` 不允许笔记页。
3. `book` 的新页必须是笔记页；源页宽高/背景/来源字段/`is_note_page`/`body_json`/`text_content` 不可变；源页相对顺序不可变（允许元素批注）。
4. 元素 `type` 仅 4 种；`data.id == 表 id`、`data.type == kind`。
5. 外键开启（`foreign_keys=ON`），页级联删层/元素、层级联删元素。

### 2.4 批量保存 `save_document`

请求字段（均可选，省略即不变；出现时类型必须严格正确）：
- `documentId`；`title`（字符串，可为空字符串→`Untitled`）；`brushes`（JSON 对象）
- `upsertPages` / `deletePages` / `pageOrder`（字符串 ID 数组）
- `upsertLayers` / `deleteLayers` / `layerOrder: [{pageId,ids}]`
- `upsertElements` / `deleteElements` / `elementOrder: [{layerId,ids}]`

服务端执行顺序：删除元素→删除层→删除页→upsert 页→upsert 层→upsert 元素→应用 order→更新标题/画笔→校验不变量→更新 `document.updated_at`→提交。返回 `{"updatedAt": ms}`。
- 删除页会级联删除层/元素；删除层级联元素；`deleteElements`/`deleteLayers`/`deletePages` 重复或非法 ID 返回 `bad_request`。
- 页/层/元素 upsert 中缺失引用（页/层不存在）返回 `bad_request`；`index`/`sourceIndex`/`pageIndex` 非整数或越界返回 `bad_request`。
- `pageOrder`/`layerOrder`/`elementOrder` 集合未列全或多出 ID 返回 `invalid_order`；ID 数组内重复/非法返回 `bad_request`；顺序项缺少 `ids` 返回 `bad_request`。
- 结构/上限违规分别返回 `page_limit`/`invalid_structure`/`layer_limit`/`book_source_immutable`。
- Alpha.12 多选 z-order 仅改变受影响图层内的元素顺序（`elementOrder` 集合/顺序遵循既有严格校验），不新增 batch 字段、不改变 `diffPage` 对元素索引变化 upsert 的契约；文本/正文样式、形状（普通 stroke 元素 upsert）与页面背景（页 upsert 的 `background`）都走既有 `save_document` 事务与不变量校验。Alpha.13 未改变 batch 字段或执行顺序（笔刷预设/最近颜色不写文档，异步附件删除是资产表事务，见 §3）。**Alpha.14 未改变 batch 字段/执行顺序/校验**：富 Markdown 不写文档；滚动锚点同步只读设置 `reading.<docId>`、不产生保存 batch；`reader.layout` 仅工作区设置。**Alpha.15 未改变 batch 字段/执行顺序/校验**：滚动文本选择/搜索定位只读呈现且不写模型/不产生 batch；`fitTextElementToContent` 只是既有文本元素 `h` 的单次 upsert 批次（label `'text'`，无新字段）；临时目录清理不触碰文档。**Alpha.16 未改变 batch 字段/执行顺序/校验**：片段/页标签/导出范围不写文档、不产生保存 batch；导出范围只决定既有 `export_pdf` 的 `pageIndexes` 子集。**Alpha.17 未改变 batch 字段/执行顺序/校验**：`export_markdown` 纯只读单事务快照，不写文档/不产生保存 batch；书签复制/搜索闭环/分页定位不写文档模型；Markdown 导出输出为独立用户目标文件。

## 3. 资产与流式 I/O

- **源/目标文件校验**：源必须为可读的普通文件（目录、FIFO、设备、不可读 -> `file_unreadable`/`file_not_found`；源符号链接按目标文件检查，指向普通可读文件时允许）；写入一个资产前检查大小，单资产上限 **512 MiB**，超限在任何读写前返回 `asset_too_large`；0 字节普通文件允许。写入中检测源文件提前结束或增长 -> `file_unreadable`。目标若已存在且非普通文件（目录/符号链接/特殊文件）拒绝并保留。
- `assets.kind`：`image`（图片元素）、`attachment`（附件）、`book_source`（原始 PDF/EPUB）、`book_page`（渲染的页面 PNG）。书源/页面资产不出现在 `list_assets`，且拒绝 `delete_asset`（`asset_protected`）。
- **写入**：`INSERT ... zeroblob(size)` → `sqlite3_blob_open` → 1 MiB 缓冲 `sqlite3_blob_write`；不做整文件内存字符串或 `SQLITE_TRANSIENT` BLOB 绑定。
- **提取**：`sqlite3_blob_read` 1 MiB 分块写入目标同目录/临时目录 `target.tmp-<id>`（`O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC|O_NOFOLLOW`），校验 `sqlite3_blob_bytes == size` 后 `publish_temp_file(temp, target, overwrite=true)`；目标已存在非普通文件在写入前 `file_write_failed`；元数据/BLOB 不一致 `asset_corrupt`，不改动已有目标且清理临时文件。父目录不存在时 `extract_asset` 会创建。Alpha.12 Dart `extractAssetAsync` 复用同一 op 的只读 worker 执行（只读工作区允许）；原生 `asset_corrupt` 正/负路径（正常提取与损坏元数据拒绝并保留旧目标/清理临时文件）在原生 `asset_store_test` 覆盖，Dart 集成测试覆盖缺失资产、目录/符号链接目标与只读提取，未单独构造损坏 BLOB。Alpha.13 未改变提取/写入路径；`listAssetsAsync` 走只读 `list_assets`，`deleteAssetAsync` 复用 `delete_asset`（写 op，Dart 只读仓库前置拦截）；Alpha.14/Alpha.15 未改变资产/流式 I/O/存储格式；Alpha.15 `meowo-open`/Android `staged-*` 清理只删除 OS 临时/cache 临时叶目录，不触碰资产/文档/工作区/`meowo-assets-*`/native `meowo-reader-*`；Alpha.16 未改资产/导出存储格式（片段/页标签只读既有数据/源 PDF，不写资产）。Alpha.17 `export_markdown` 不选择/读取 `assets` 表/资产 BLOB/源资产，SQL 仅投影可见层计数、正文与可见 `text` 元素 `data_json`；不改变资产/流式 I/O/存储格式；输出 `body_json` 严格校验规则与 §4.1 相同（SQL NULL 仅缺失；非 NULL 必须有效 JSON 对象且 `$.markdown` 文本，否则 `invalid_document_format`）。
- **引用保护**：扫描所有页 `body_json`、元素 `data_json` 的 `assetId`、`markdown` 中的 `meowo://asset/<id>` 链接、页 `source_asset_id` 及 `book_json.assetId`。`delete_asset` 在写事务（`BEGIN IMMEDIATE`）内完成元数据/引用扫描与删除，避免并发新增引用漏检；被引用资产返回 `asset_in_use`；`book_page`/`book_source` 返回 `asset_protected`。附件面板展示页级引用位置；资产内容不做自动内容哈希去重（导入/添加按新 ID 存储）。Alpha.13 `listAssetsAsync`/`deleteAssetAsync` 的严格响应解析要求引用关系一致（`referenced == references.isNotEmpty`、`referenceCount == references.length`，唯一非空 id，字段类型严格，可选可空 `pageId/pageIndex/elementId/layerId` 且 `pageIndex` 非负整数），畸形响应 `bad_core`；原生 `asset_in_use`/`asset_protected`/`asset_not_found` 语义不变；未改变磁盘格式。
- **搜索文本**：`document_search_text` 汇总标题、书籍标题/作者、每页正文 `body_json.markdown` 与 `text_content`（含 PDF/EPUB 提取文本）、文本元素 Markdown、附件名、非书籍内部资产名（总上限 8 MiB），在 `sync_document_catalog` 写入 workspace `search_text`；这使资料库可搜索导入书籍的提取文本，但**不是**阅读器内文本层/书内搜索。Alpha.13 书内已存文本回退直接只读已打开文档页的 `text_content`，不使用 `search_text` 缓存、不建索引/缓存文件。

## 4. 原子性与导出

- **`publish_temp_file` 通用语义**：临时文件与目标不得相同；目标存在且 `overwrite=false` 返回存在（不覆盖）；`overwrite=true` 仅允许替换已存在普通文件（目录/符号链接/特殊文件拒绝且不触碰）；目标不存在且 `overwrite=false` 用 `renameat2(RENAME_NOREPLACE)`（Linux）或回退 `link()+unlink()`；失败时临时文件保留由调用方清理，已有目标保持不变。
- **创建/导入/快照导出**：写同目录隐藏临时文件 → 完成后按上述语义发布；失败删除临时文件。
- `finalize_document_file`：创建临时库用 `PRAGMA wal_checkpoint(TRUNCATE); PRAGMA journal_mode=DELETE;`；导入书籍/Markdown 从 `journal_mode=DELETE` 开始，保证 rename/发布时单文件自包含；之后可写打开时切回 WAL。
- `export_document`：目标父目录必须存在且为目录（相对路径 `foo.meowo` 的父目录视为 `.`，支持相对路径）；目标已存在且 `overwrite=false` → `target_exists`；目标存在但非普通文件（目录/符号链接等）即使 `overwrite=true` 也返回 `target_exists` 且保留原目标；`sqlite3_backup` 复制到目标同目录临时文件，目标库切 `journal_mode=DELETE` 后 `publish_temp_file`；不复制 WAL/SHM。
- **PDF 导出**：目标同目录临时文件 `<target>.tmp-<id>`；`overwrite=false` 时已有普通目标 → `target_exists`，`overwrite=true` 可替换普通文件；目录/符号链接/特殊目标拒绝为 `target_exists`；父目录缺失 → `target_directory_missing`。取消/失败不发布临时目标、不触碰已有目标；取消检测贯穿源提取、逐页及最终保存，保存后取消删除临时输出；成功后 `publish_temp_file` 原子发布。
### 4.1 Markdown 笔记导出（Alpha.17，`export_markdown`）

- **只读输入与严格校验**：`open_document_db(path,true)` 只读打开（schema 校验），单个 deferred `BEGIN` 读事务固定快照；不写文档/工作区/sidecar/设置，不调用 MuPDF/OCR/不提取源资产。`pages` 要求 `typeof(page_index)='integer'`（拒绝文本/实数）、`page_index >= 0` 且按排序从 0 连续（拒绝负值/缺口/重复/INT64_MAX 溢出），否则 `invalid_document_format`。`body_json` 的 SQL NULL 仅表示缺失（空正文）；非 NULL 必须 `json_valid=1`、`json_type='object'`、`json_type($.markdown)='text'`，否则 `invalid_document_format`（空字符串/数组/非字符串 markdown/畸形 JSON 均拒绝）。可见 `text` 元素 `data_json` 必须可解析为对象、`id`/`type` 与行一致、`markdown` 若存在且非 null 须为字符串、`x`/`y` 缺失或 null 默认 40、出现必须为有限数字，否则 `invalid_document_format`。
- **投影与内存**：仅 SELECT `pages.body_json`（及书籍非笔记源页 `pages.text_content`）、可见层（`layers.visible=1`）的 `elements.kind` 计数与 `kind='text'` 的 `data_json`；**绝不选择** `stroke`/`image`/`attachment` 的 `data_json`、笔迹 points 或 `assets.bytes`。`text_content` 仅书籍非笔记源页读取，UTF-8 清理后按 256 KiB UTF-8 边界截断，普通页/笔记页不读取。每页内存仅一页正文 Markdown 字符串 + 当前页可见文本框向量 +（源页）源文本。
- **确定性 Markdown v1 输出**（`MarkdownStream` 流式写独占临时文件，块间空行，末尾保证换行）：
  - 标题：`sanitize_single_line(title)` 折叠空白/C0-C1 控制/U+2028/U+2029 为空格并 trim（UTF-8 清理），空回退 `Untitled`，输出 `# <title>`。
  - 书籍元数据（可选引用块）：`> Author: <author>`（非空）、`> Original title: <book.title>`（非空）、`> Source: PDF|EPUB · N page(s)`（格式 `pdf`→`PDF`、`epub`→`EPUB`、其他清理原样；`pageCount>0` 时追加 `· N page`（N=1）或 `· N pages`；`pageCount` 缺失/≤0 时仅格式字符串如有）。各行均按单行规则净化。
  - 页面顺序按 `page_index` 升序（要求连续 0..N-1）；仅在正文非纯空白、可见文本框非空或可见标注总数 >0 时输出页面，否则省略（空文档只输出标题/元数据头）。
  - 页标题 `## Page {index+1}`；书籍页附 ` (Source)`（源页）或 ` (Note)`（笔记页）。
  - 正文：`body_json.markdown` 原始 Markdown 作为独立 block 原样输出（仅无效 UTF-8 清理，不改写格式/换行内容）；空/纯空白正文省略。
  - 文本框：可见层（`layers.visible=1`）`kind='text'` 元素，按 `(y,x,id)` 升序排序；隐藏层排除；锁定但可见层包含；`markdown` 为 UTF-8 清理后的原始 Markdown 独立 block，纯空白（仅 Unicode 空白）文本框跳过输出但仍计入标注计数。
  - 标注计数：仅可见层元素总数 >0 时输出一行 `Annotations: n stroke(s), n text box(es), n image(s), n attachment(s)`（字段为可见层各 kind 数量；stroke 含高亮/形状；text 含空白文本框）。
  - 书籍源页存储文本回退：仅当该页存在可见标注（计数总数 >0）且源页 `text_content` 清理/截断后非纯空白时，输出 `Source text:` block 后跟自适应反引号围栏块，围栏长度 `max(3, 最长连续反引号 run+1)`；零可见标注的源页即使有 `text_content` 也不输出也不输出该页（若正文/文本框/计数均为空则整页省略）。
  - 不输出书签、阅读进度、工作区设置、笔迹/图片/附件内容、页码映射或 OCR；无进度/取消文件。
- **目标安全与原子发布**：目标父目录必须存在且为目录（否则 `target_directory_missing`）；目标已存在且 `overwrite=false` → `target_exists`；目标为目录/符号链接/FIFO 等非普通文件即使 `overwrite=true` 也 `target_exists` 且不触碰；`overwrite=true` 仅允许替换普通文件。临时文件 `<target>.tmp-<id>` 由写入器以 `O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC|O_NOFOLLOW` 独占创建，仅成功打开后才武装 `TempPath`（预存文件/符号链接/目录冲突保留且不被删除；写入器失败仅清理自身创建的临时文件），写后 `fsync`+`close` 交 workspace；workspace 写成功后武装 `TempPath` 调 `publish_temp_file`，失败清理临时文件并保留已有目标；成功返回 `{path: 请求的 targetPath, size: 写入字节数}`。错误复用既有 `bad_request`/`document_not_found`/`target_directory_missing`/`target_exists`/`storage_export_failed`/`invalid_document_format` 等，无新错误码。依赖 SQLite JSON1（Linux 与 Pixel 3 XL Android 15 真机运行期已验证，其它 Android 版本未验证）。

- **进度文件**：最佳努力；导入 `rendering` 阶段直接截断写，导入 `saving/done` 与 PDF 导出进度写临时文件后替换（`publish_temp_file`/`.tmp`）；读取端忽略解析失败，失败不中止导入/导出。
- 创建/导入文档的 catalog 更新与文件发布非跨库原子；依靠每次可写启动的 `reconcile_catalog` 修复索引漂移（文档文件是事实来源，损坏文件保留 catalog 行）。

## 5. 兼容与迁移

- alpha.9 起仅读写 v2。检测到旧 `.meowo` 在 `open_document_db` 返回 `legacy_document_format`（`user_version=1`）或 `unsupported_document_version`/`invalid_document_format`（`application_id`/结构/行数/JSON 元数据/元素 payload 异常）。
- Alpha.11 仍为 v2，无 schema 迁移：Alpha.10 工作区可直接打开；`reading.*`/`bookmarks.*` 是普通 settings 行，旧版忽略且不需要迁移；`.meowo` 快照不携带工作区阅读进度/书签。Alpha.12 仍为 v2，无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind：Alpha.11 工作区与 `.meowo` 可直接打开；形状（普通 stroke 折线）、文本/正文样式（既有字段）与页面背景（既有 `background` 列）不需要迁移；`additiveSelection` 等 UI 状态不持久化。Alpha.13 仍为 v2，无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind：Alpha.12 工作区与 `.meowo` 可直接打开；`editor.recentColors` 是普通全局 settings 行（旧版忽略，缺失时为空；不参与 purge 清理/不写 `.meowo`）；`search_book_text` 的 `mode` 不落盘，回退只读既有 `text_content`；笔刷预设为内置常量。**Alpha.14 仍为 v2**，无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind：Alpha.13 工作区与 `.meowo` 可直接打开；`reader.layout` 是普通全局 settings 行（`paged`/`scroll`，旧版忽略，缺失/损坏→`paged`；不参与 purge 清理/不写 `.meowo`）；富 Markdown 仅展示层，不改写任何已保存 Markdown/几何/字段；`reading.*`/`bookmarks.*`/`editor.recentColors` 不变。**Alpha.15 仍为 v2**，无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/设置键：Alpha.14 工作区与 `.meowo` 可直接打开；滚动选择/搜索定位不落盘；文本框适应只改既有 `h`（旧版忽略/无需迁移）；临时目录清理不触数据库/文件格式。**Alpha.16 仍为 v2**，无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/设置键：Alpha.15 工作区与 `.meowo` 可直接打开；片段/页标签/导出范围均不落盘、无需迁移；`includeSnippets`/`pageLabels` 仅协议字段（旧客户端忽略新响应字段/无 flag 不接收 snippets）；既有 settings 键与文档字段不变。**Alpha.17 仍为 v2**，无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/设置键：Alpha.16 工作区与 `.meowo` 可直接打开；`export_markdown` 只读既有表列、输出独立用户 `.md` 文件（不进入 `.meowo`/workspace schema，无需迁移）；Dart 搜索自动滚动/持久搜索条/分页定位/书签复制仅会话内状态/剪贴板；既有 settings 键与文档字段不变；旧工作区归档规则不变。
- 旧工作区自动归档（见 §1），不修改/删除归档内容；新应用不会列出归档中的文档。
- 未来 schema 变更规则：递增 `user_version`、创建新库文件/临时库迁移并备份原文件、增加旧 fixture 回归测试；不得就地破坏旧文件。
