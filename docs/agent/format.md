# 数据格式（Format v2）

本文件定义 `workspace.sqlite` 与 `.meowo` 文档数据库 v2。两者均为 SQLite 3；不兼容 Alpha.8 及更早的 JSON payload 格式。

> 通用 PRAGMA 标识：`application_id = 0x4D454F57`（"MEOW"），文档 `user_version = 2`，工作区 `user_version = 2`。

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

- 连接参数：WAL、`synchronous=FULL`、`foreign_keys=ON`、busy timeout 5 s。
- `settings`：`locale`（`zh`/`en`/空=系统）、`theme`（`light`/`dark`/空=系统）等字符串设置。
- 目录表是可重建索引：每次可写打开（`take_lock=true`）执行 `reconcile_catalog` 扫描 `documents/*.meowo`，修复/补齐标题、类型、时间、页数、书籍格式、作者、搜索文本；删除不存在文件的陈旧行（保留文件夹/收藏/回收站/最近打开字段）。导入/保存/改名后也会 `sync_document_catalog`。
- 旧/无效工作区（`application_id`/`user_version`/表列不匹配或损坏）：在取得写锁且非只读时，移动到根目录 `legacy-archive-<毫秒时间戳>/`（包含 `workspace.sqlite*`、`documents/`、`.import/`），记录路径到 `workspace_info.legacyBackup` 并新建空库；只读模式下报 `workspace_format_unsupported`。
- 回收站：`deleted_at` 非空；`purge_document`/`bulk_purge_documents`/`empty_trash` 删除数据库行与 `documents/<id>.meowo` 及 `-wal/-shm/-journal` 旁文件。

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

索引非唯一；顺序连续性由 `save_document` 事务末尾的统一校验保证。

### 2.1 `document` 行字段 JSON

- `paper_json`：`{"preset":"A4|A5|B5|Letter|Legal|custom","width":pt,"height":pt,"landscape":bool,"background":"blank|ruled|grid|dotted"}`；自定义纸张请求单位为 mm（50–2000），存储为 pt。横版交换宽高。
- `brushes_json`：`{"pen":{"curve":[[x,y],...]},"highlighter":{"curve":[[x,y],...]}}`；曲线点为 0..1 归一化控制点（至少 2 个；默认 5 点直线）。
- `book_json`（仅 `kind=book`）：`{"format":"pdf|epub","mime":"application/pdf|application/epub+zip","assetId":"<source asset>","pageCount":N,"title":"","author":"","vector":"svg|raster","vectorFallbackReason":"<reason>","encrypted":bool}`。
  - 矢量条件：PDF、未加密、源大小 ≤128 MiB；`vectorFallbackReason` 可为 `epub_fixed_page`、`encrypted_pdf`、`large_source_raster`、`source_stream_failed`。
- 文档标题最长 500 字节（trim 后为空回退 `Untitled`）。

### 2.2 页面

- `width`/`height` 为页面 pt（书页取 MuPDF 显示边界，含裁剪/旋转后的显示尺寸），必须 >0。
- `background`：纸张图案；书源页以白色为底（`background` 常用 `blank`）；笔记页/普通页按图案绘制。
- `is_note_page`：`book` 中 0=源页（不可改/删/重排），1=可编辑笔记页。普通 `paged` 页此字段为 0。
- `source_index`/`source_asset_id`：书源页对应的源 PDF 页索引与页面 PNG 资产（`book_page`）。
- `body_json`：页面正文（可空）：`{"type":"text","layoutMode":"body","markdown":"...","fontSize":16,"lineHeight":1.5,"color":"#222222","align":"left|center|right","opacity":1,"x":48,"y":48,"w":...,"h":...}`。
- `text_content`：仅导入时写入的书页提取文本（≤256 KiB/页，用于搜索）；普通页为空；后续更新页时若请求未带 `textContent` 则保留原值。
- 每页至少 1 层、最多 5 层；`paged` 文档 1–500 页；`infinite` 恰好 1 页；`book` 至少 1 页，源页集合与相对顺序必须保持。

### 2.3 图层与元素

图层：`id, page_id, layer_index, name, visible, locked, opacity`。`name` 为空表示 UI 显示自动本地化名称（Layer N / 图层 N）。排序连续性由 `layer_index` 校验。

元素 `data_json`（`id`/`type` 必须与表列一致）：

- `stroke`：`{"id","type":"stroke","color":"#RRGGBB","width":pt,"opacity":0..1,"highlighter":bool,"points":[[x,y,pressure],...]}`
- `text`：`{"id","type":"text","x","y","w","h","markdown","fontSize","lineHeight","color","align","opacity"}`
- `image`：`{"id","type":"image","assetId","x","y","w","h","cropLeft","cropTop","cropRight","cropBottom","rotation":0|90|180|270,"flipH","flipV","opacity"}`
- `attachment`：`{"id","type":"attachment","assetId","name","mime","size","x","y","w","h","opacity"}`

不变量（`save_document` 事务内校验，失败整体回滚）：
1. 页/层/元素索引在各自作用域内从 0 连续无空缺。
2. 层数 1–5；页数符合文档类型限制。
3. `book` 的新页必须是笔记页；源页的宽高/背景/来源索引/来源资产不可变；源页相对顺序不可变（允许正文编辑）。
4. 元素 `type` 仅 4 种；`data.id == 表 id`。

### 2.4 批量保存 `save_document`

请求字段（均可选，省略即不变）：
- `documentId`；`title`；`brushes`
- `upsertPages` / `deletePages` / `pageOrder`
- `upsertLayers` / `deleteLayers` / `layerOrder: [{pageId,ids}]`
- `upsertElements` / `deleteElements` / `elementOrder: [{layerId,ids}]`

服务端执行顺序：删除元素→删除层→删除页→upsert 页→upsert 层→upsert 元素→应用 order→更新标题/画笔→校验不变量→更新 `document.updated_at`→提交。返回 `{"updatedAt": ms}`。
- 删除页会级联删除层/元素；删除层级联元素。
- 顺序未列全或重复返回 `invalid_order`；越界/结构不合法分别返回 `page_limit`/`invalid_structure`/`layer_limit`/`book_source_immutable`。

## 3. 资产与流式 I/O

- 单资产上限 **512 MiB**；超限在任何读取/写入前返回 `asset_too_large`。
- `assets.kind`：`image`（图片元素）、`attachment`（附件）、`book_source`（原始 PDF/EPUB）、`book_page`（渲染的页面 PNG）。书源/页面资产不出现在 `list_assets`，且拒绝 `delete_asset`（`asset_protected`）。
- 写入：`INSERT ... zeroblob(size)` → `sqlite3_blob_open` → 1 MiB 缓冲 `sqlite3_blob_write`；不做整文件内存字符串或 `SQLITE_TRANSIENT` 绑定。
- 提取：`sqlite3_blob_read` 1 MiB 分块写入目标临时文件后 rename；校验 `sqlite3_blob_bytes == size`。
- 引用保护：扫描所有页 `body_json`、元素 `data_json` 的 `assetId`/`markdown` 中的 `meowo://asset/<id>` 链接及 `book_json.assetId`。被引用资产删除返回 `asset_in_use`；附件面板展示页级引用位置。资产内容在文档内不做自动内容哈希去重（导入/添加按新 ID 存储）。
- 搜索文本：`document_search_text` 汇总标题、书籍标题/作者、每页正文与 `text_content`、文本元素 Markdown、附件名、非书籍内部资产名（总上限 8 MiB），在 `sync_document_catalog` 写入 workspace `search_text`。

## 4. 原子性与导出

- 创建/导入/快照导出：写同目录/系统临时文件 → 完成后 rename；失败删除临时文件。
- `finalize_document_file`：导入/创建临时库使用 `journal_mode=DELETE`（或结束后切回 DELETE 并 checkpoint），保证 rename 时单文件自包含；之后打开写入时切回 WAL。
- `export_document`：`sqlite3_backup` 复制到临时文件，目标库切 `journal_mode=DELETE` 后 rename；不复制 WAL。
- PDF 导出：目标同目录临时文件；完成后删除已有目标（若 overwrite）并 rename；取消/失败不触碰已有目标。
- 创建文档/导入文档的 catalog 更新与文件 rename 非跨库原子；依靠启动/打开时的 `reconcile_catalog` 修复索引漂移（文档文件是事实来源）。

## 5. 兼容与迁移

- alpha.9 起仅读写 v2。检测到旧 `.meowo` 在 `open_document_db` 返回 `legacy_document_format`（user_version=1）或 `unsupported_document_version`/`invalid_document_format`。
- 旧工作区自动归档（见 §1），不修改/删除归档内容；新应用不会列出归档中的文档。
- 未来 schema 变更规则：递增 `user_version`、创建新库文件/临时库迁移并备份原文件、增加旧 fixture 回归测试；不得就地破坏旧文件。
