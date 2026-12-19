# 数据格式（Format v2）

本文件定义 `workspace.sqlite` 与 `.meowo` 文档数据库 v2。两者均为 SQLite 3；不兼容 Alpha.8 及更早的 JSON payload 格式。

> 通用 PRAGMA 标识：`application_id = 0x4D454F57`（"MEOW"），文档 `user_version = 2`，工作区 `user_version = 2`。
>
> **Alpha.11（Reading Studio）不改变 schema**：没有新表/列/索引/FTS/迁移，`user_version` 仍为 2；只增加阅读/书签的 `settings` 键、`open_document` 摘要 `annotationCount`、`get_page` 的 `textContent` 返回与更严格的保存/`book_json` 校验。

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

- **连接参数**：可写连接 WAL、`synchronous=FULL`、`foreign_keys=ON`、5 s busy timeout；只读连接（第二实例）使用 SQLite 只读打开 + `PRAGMA query_only=ON; PRAGMA foreign_keys=ON;`。若只读目录下普通只读打开失败且**不存在** `-wal`/`-shm` 旁文件，回退 `file:...?...&immutable=1` URI 只读打开（有 WAL/SHM 时不回退，避免读取旧快照）。
- **打开校验**：校验 `application_id`、`user_version=2` 及 `folders/documents/settings` 全部必需列与主键。忙碌/锁/临时 I/O 错误返回 `workspace_unavailable`，不归档；无效/旧格式才进入归档流程。
- `settings`：key 1–64 位 `[A-Za-z0-9_.-]`，value ≤4096 字节。内置 `locale`（`zh`/`en`/空=系统）、`theme`（`light`/`dark`/空=系统）；Alpha.11 起还使用按文档键控的阅读状态与书签（仅存于工作区 settings，**不包含在 `.meowo` 快照导出中**）：
  - `reading.<documentId>`：紧凑 JSON `{"v":1,"pageId":"<pageId>","pageIndex":N}`；`pageIndex` 为非负整数，编码后 ≤128 UTF-8 字节。解码损坏/超限/越界/错误版本按无进度处理（打开书籍时依次按 `pageId`、有效 `pageIndex`、回退第 0 页）。
  - `bookmarks.<documentId>`：紧凑 JSON `{"v":1,"marks":[{"p":"<pageId>","label":"..."}]}`；label trim 后 ≤40 个 Unicode 标量且 ≤120 UTF-8 字节；最多 40 条且整个 value ≤4096 字节。解码损坏/超限/非法条目不崩溃（跳过/空列表，重复 `p` 保留首个）；下一次合法变更才覆盖。
  - 命名空间由 `reading.`/`bookmarks.` 前缀 + 文档 ID 构成（UUIDv7 下 ≤64 字节）；只读工作区只读取不写入；永久删除（purge 系列）成功后 best-effort 删除这两个键（失败不使 purge 失败），移入回收站/恢复保留设置。
  - 长度/格式不合法由 `set_setting` 的通用 key/value 校验或 Dart 编解码层拒绝；原生存储层不解析这些 JSON 值。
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

索引非唯一；打开文档时校验**全部表列与主键**、`application_id`/`user_version`、`document` 表恰好一行、`kind` 枚举、`title` 有效 UTF-8、`paper_json`/`brushes_json` 与非空 `book_json` 为严格 JSON 对象；读取页/元素时严格解析 `body_json`/`data_json` 并校验元数据一致。损坏/不合法返回 `invalid_document_format`（旧 `user_version=1` 为 `legacy_document_format`，其它版本为 `unsupported_document_version`）；只读/IO 错误保留为存储错误。文档路径若为符号链接或非普通文件拒绝打开；打开写入时 WAL/FULL，只读时只读连接/query_only（同 §1 回退规则）。顺序连续性由 `save_document` 事务末尾统一校验。

### 2.1 `document` 行字段 JSON

- `paper_json`：`{"preset":"A4|A5|B5|Letter|Legal|custom","width":pt,"height":pt,"landscape":bool,"background":"blank|ruled|grid|dotted"}`；自定义纸张请求单位为 mm（50–2000），存储为 pt。横版交换宽高；非法预设/背景返回 `bad_request`。
- `brushes_json`：`{"pen":{"curve":[[x,y],...]},"highlighter":{"curve":[[x,y],...]}}`；曲线点为 0..1 归一化控制点（至少 2 个；默认 5 点直线）。
- `book_json`（仅 `kind=book`）：`{"format":"pdf|epub","mime":"application/pdf|application/epub+zip","assetId":"<source asset>","pageCount":N,"title":"","author":"","vector":"svg|raster","vectorFallbackReason":"<reason>","encrypted":bool}`。`vectorFallbackReason` 仅 `vector=raster` 时写入，值可为 `epub_fixed_page`、`encrypted_pdf`、`large_source_raster`；导出期回退原因（`source_stream_failed` 等）不写回文档。
  - 严格校验（`validate_book_payload`，失败 `invalid_document_format`）：对象；字符串字段 `format/mime/assetId/title/author/vector/vectorFallbackReason` 若出现必须为有效 UTF-8 字符串（`format` 仅 `pdf|epub`，`vector` 仅 `svg|raster`）；`encrypted` **必须存在且为 bool**；`pageCount` 若出现必须为整数且 0..INT32_MAX。
  - 矢量条件：源为 PDF、未加密（含 owner-only 加密检测）、源大小 ≤128 MiB。
- **文档标题**：trim 后为空回退 `Untitled`；最长 **500 UTF-8 字节**，按完整 Unicode 码点截断（绝不截断多字节字符）。

### 2.2 页面

- `width`/`height` 为页面 pt（书页取 MuPDF 显示边界，含裁剪/旋转后的显示尺寸），必须 `0 < 尺寸 ≤ 20000 pt` 且有限。
- `background`：`blank|ruled|grid|dotted`；书源页以白色为底（`background` 常用 `blank`）；笔记页/普通页按图案绘制。
- `is_note_page`：`book` 中 0=源页，1=可编辑笔记页；普通 `paged`/`infinite` 文档**不允许**存在笔记页（`invalid_structure`）。
- `source_index`/`source_asset_id`：书源页对应的 0 基源 PDF 页索引与非负整数范围，及页面 PNG 资产 ID（`book_page`）；类型/范围严格校验。
- `body_json`：页面正文（可空）：`{"type":"text","layoutMode":"body","markdown":"...","fontSize":16,"lineHeight":1.5,"color":"#222222","align":"left|center|right","opacity":1,"x":48,"y":48,"w":...,"h":...}`；非空必须为 JSON 对象。
- `text_content`：仅导入时写入的书页提取文本（≤256 KiB/页，UTF-8 安全截断，用于搜索与 Page Text 展示；空白/扫描/无文本层可为空；**不是 OCR，也不是阅读器动态文本层**）；普通页为空。保存页时若请求显式带 `textContent`，必须为字符串、有效 UTF-8 且 ≤256 KiB（否则 `bad_request` 且批次回滚）；省略/未带时保留数据库中已有值。`get_page` 返回 `textContent` 时同样按 256 KiB 上限安全截断/清理（含历史异常值防御）；Dart `toPageWriteJson` 不写回该字段。
- **源页语义**：`book` 源页的宽高、背景、`source_index`、`source_asset_id`、`is_note_page`、`body_json`、`text_content` 均不可修改；源页不可增删/重排；但**允许在源页图层上保存批注元素**（笔迹/文本/图片/附件）。
- 每页至少 1 层、最多 5 层；`paged` 文档 1–500 页；`infinite` 恰好 1 页；`book` 至少 1 页（不设 500 页上限），源页集合与相对顺序必须保持。

### 2.3 图层与元素

图层：`id, page_id, layer_index, name, visible, locked, opacity`。`name` 为空表示 UI 显示自动本地化名称（Layer N / 图层 N）。`opacity` 为 0..1 有限数；`layer_index` 在每个页内从 0 连续。插入/更新图层时 `page_id` 必须存在（否则 `bad_request`）。

元素 `data_json`（`id`/`type` 必须与表列一致）：
- `stroke`：`{"id","type":"stroke","color":"#RRGGBB","width":pt,"opacity":0..1,"highlighter":bool,"points":[[x,y,pressure],...]}`
- `text`：`{"id","type":"text","x","y","w","h","markdown","fontSize","lineHeight","color","align","opacity"}`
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

## 3. 资产与流式 I/O

- **源/目标文件校验**：源必须为可读的普通文件（目录、FIFO、设备、不可读 -> `file_unreadable`/`file_not_found`；源符号链接按目标文件检查，指向普通可读文件时允许）；写入一个资产前检查大小，单资产上限 **512 MiB**，超限在任何读写前返回 `asset_too_large`；0 字节普通文件允许。写入中检测源文件提前结束或增长 -> `file_unreadable`。目标若已存在且非普通文件（目录/符号链接/特殊文件）拒绝并保留。
- `assets.kind`：`image`（图片元素）、`attachment`（附件）、`book_source`（原始 PDF/EPUB）、`book_page`（渲染的页面 PNG）。书源/页面资产不出现在 `list_assets`，且拒绝 `delete_asset`（`asset_protected`）。
- **写入**：`INSERT ... zeroblob(size)` → `sqlite3_blob_open` → 1 MiB 缓冲 `sqlite3_blob_write`；不做整文件内存字符串或 `SQLITE_TRANSIENT` BLOB 绑定。
- **提取**：`sqlite3_blob_read` 1 MiB 分块写入目标同目录/临时目录 `target.tmp-<id>`（`O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC|O_NOFOLLOW`），校验 `sqlite3_blob_bytes == size` 后 `publish_temp_file(temp, target, overwrite=true)`；目标已存在非普通文件在写入前 `file_write_failed`；元数据/BLOB 不一致 `asset_corrupt`，不改动已有目标且清理临时文件。父目录不存在时 `extract_asset` 会创建。
- **引用保护**：扫描所有页 `body_json`、元素 `data_json` 的 `assetId`、`markdown` 中的 `meowo://asset/<id>` 链接、页 `source_asset_id` 及 `book_json.assetId`。`delete_asset` 在写事务（`BEGIN IMMEDIATE`）内完成元数据/引用扫描与删除，避免并发新增引用漏检；被引用资产返回 `asset_in_use`；`book_page`/`book_source` 返回 `asset_protected`。附件面板展示页级引用位置；资产内容不做自动内容哈希去重（导入/添加按新 ID 存储）。
- **搜索文本**：`document_search_text` 汇总标题、书籍标题/作者、每页正文 `body_json.markdown` 与 `text_content`（含 PDF/EPUB 提取文本）、文本元素 Markdown、附件名、非书籍内部资产名（总上限 8 MiB），在 `sync_document_catalog` 写入 workspace `search_text`；这使资料库可搜索导入书籍的提取文本，但**不是**阅读器内文本层/书内搜索。

## 4. 原子性与导出

- **`publish_temp_file` 通用语义**：临时文件与目标不得相同；目标存在且 `overwrite=false` 返回存在（不覆盖）；`overwrite=true` 仅允许替换已存在普通文件（目录/符号链接/特殊文件拒绝且不触碰）；目标不存在且 `overwrite=false` 用 `renameat2(RENAME_NOREPLACE)`（Linux）或回退 `link()+unlink()`；失败时临时文件保留由调用方清理，已有目标保持不变。
- **创建/导入/快照导出**：写同目录隐藏临时文件 → 完成后按上述语义发布；失败删除临时文件。
- `finalize_document_file`：创建临时库用 `PRAGMA wal_checkpoint(TRUNCATE); PRAGMA journal_mode=DELETE;`；导入书籍/Markdown 从 `journal_mode=DELETE` 开始，保证 rename/发布时单文件自包含；之后可写打开时切回 WAL。
- `export_document`：目标父目录必须存在且为目录（相对路径 `foo.meowo` 的父目录视为 `.`，支持相对路径）；目标已存在且 `overwrite=false` → `target_exists`；目标存在但非普通文件（目录/符号链接等）即使 `overwrite=true` 也返回 `target_exists` 且保留原目标；`sqlite3_backup` 复制到目标同目录临时文件，目标库切 `journal_mode=DELETE` 后 `publish_temp_file`；不复制 WAL/SHM。
- **PDF 导出**：目标同目录临时文件 `<target>.tmp-<id>`；`overwrite=false` 时已有普通目标 → `target_exists`，`overwrite=true` 可替换普通文件；目录/符号链接/特殊目标拒绝为 `target_exists`；父目录缺失 → `target_directory_missing`。取消/失败不发布临时目标、不触碰已有目标；取消检测贯穿源提取、逐页及最终保存，保存后取消删除临时输出；成功后 `publish_temp_file` 原子发布。
- **进度文件**：最佳努力；导入 `rendering` 阶段直接截断写，导入 `saving/done` 与 PDF 导出进度写临时文件后替换（`publish_temp_file`/`.tmp`）；读取端忽略解析失败，失败不中止导入/导出。
- 创建/导入文档的 catalog 更新与文件发布非跨库原子；依靠每次可写启动的 `reconcile_catalog` 修复索引漂移（文档文件是事实来源，损坏文件保留 catalog 行）。

## 5. 兼容与迁移

- alpha.9 起仅读写 v2。检测到旧 `.meowo` 在 `open_document_db` 返回 `legacy_document_format`（`user_version=1`）或 `unsupported_document_version`/`invalid_document_format`（`application_id`/结构/行数/JSON 元数据/元素 payload 异常）。
- Alpha.11 仍为 v2，无 schema 迁移：Alpha.10 工作区可直接打开；`reading.*`/`bookmarks.*` 是普通 settings 行，旧版忽略且不需要迁移；`.meowo` 快照不携带工作区阅读进度/书签。
- 旧工作区自动归档（见 §1），不修改/删除归档内容；新应用不会列出归档中的文档。
- 未来 schema 变更规则：递增 `user_version`、创建新库文件/临时库迁移并备份原文件、增加旧 fixture 回归测试；不得就地破坏旧文件。
