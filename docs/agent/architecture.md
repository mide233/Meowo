# 架构（Architecture）

## 1. 目标

- **低消耗**：大文件与长文档不产生整文件/整文档级内存副本；页面按需加载，缓存有明确上限。
- **可维护、可读**：模块单一职责，强类型不可变模型，短小文件，协议与格式有文档和测试。
- **可靠**：事务保存、失败可恢复、第二实例只读、取消/进度/原子导出。
- **好用**：响应式全新界面、中英本地化、键盘与触控可用、导出走系统文件选择器。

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

Flutter 不直接打开 SQLite，也不直接调用 MuPDF；`packages/meowo_core` 的公开 C ABI 只有 `include/meowo_core.h` 中的 5 个函数。

## 3. C++ 核心模块

| 文件 | 职责 |
|---|---|
| `src/common/error.h` | `CoreError(code, message)`；C ABI 统一转 JSON 错误 |
| `src/common/sqlite.*` | `Database` / `Statement` / `Transaction` RAII、backup、busy timeout |
| `src/common/util.*` | 时间、UUIDv7、安全 ID、原子路径/临时路径、JSON 工具、限制常量 |
| `src/workspace.*` | 工作区打开/锁/只读、旧格式归档、目录同步、文件夹、回收站、设置、搜索、资产/导出 op 入口 |
| `src/document_store.*` | 文档 schema v2 创建/校验、页/层/元素读取、`save_document` 实体批次、不变量校验、快照导出 |
| `src/asset_store.*` | 流式 BLOB 写入/提取、大小上限、引用扫描、资产列表/删除保护 |
| `src/book_ops.cpp` | `probe_book` / `import_book` / `import_markdown` / `render_book_pages_svg` / 统一 `export_pdf` 编排 |
| `src/mupdf_import.cpp` | MuPDF 打开/渲染页面 PNG+文本、密码探测、按路径生成页面 SVG（内联字体 glyph `<use>`） |
| `src/mupdf_export.cpp` | MuPDF PDF writer；压平设备去文字层；源页矢量重建 + 页面旋转/裁剪方向修复；矢量笔迹/荧光笔路径；叠加层嵌入 |

线程/并发：
- 一个 `Workspace` 实例对应一个句柄；`meowo_invoke` 通过 `shared_ptr` 持有，避免 close/invoke 竞态。
- UI 主线程使用主工作区句柄（写操作在核心写事务中）。慢操作在 `Isolate.run` 中打开新句柄（`acquireLock=false`），只做单一操作，不执行目录扫描/旧文件清理。
- 工作区写锁使用 POSIX `flock`；第二实例拿不到锁时以 `readOnly=true` 打开，读写由 `Workspace::invoke` 白名单与 UI 双重限制。
- SQLite 使用 `WAL`、`synchronous=FULL`、`foreign_keys=ON`、5 s busy timeout；worker 与 UI 通过 WAL 并发读写，写事务由 SQLite 串行化。
- 文档导入先写入隐藏临时文件（`documents/.import-<id>.meowo`，journal=DELETE、逐页事务），完成后原子 rename；失败清理临时文件。

## 4. Dart 层

### 4.1 核心绑定与数据层

- `core/meowo_core.dart`：`DynamicLibrary` 解析（Android 用 `libmeowo_core.so`，桌面优先 `MEOWO_CORE_LIB`，再查 bundle/build 路径）、C ABI 封装、JSON 错误解析为 `MeowoException(code, message)`。
- `core/models.dart`：`DocumentMeta`、`PaperSpec`、`BrushSettings`、`BookInfo`、`PageSummary`、`PageModel`、`PageLayer`、`BodyText`、`CanvasElement` sealed（`StrokeElement`/`TextElement`/`ImageElement`/`AttachmentElement`）、资产/文件夹/工作区/探测结果等；全部不可变，`copyWith` + `toJson`/`fromJson`。
- `core/ids.dart`：Dart 侧 UUIDv7（页/层/元素 ID）。
- `data/repository.dart`：类型化仓库；本地快操作用主线程同步调用（保存元素通常 <10 ms），慢操作走 `_worker`（`Isolate.run`，返回普通 Map 结果或错误码/消息，主线程抛 `MeowoException`）。
- `data/save_batch.dart`：`SaveBatch` 合并增删改与顺序；`diffPage(before, after)` 生成最小页/层/元素批次；`pageStructureBatch` 处理插入/删除/复制页。
- `data/export_models.dart`：PDF 导出结果/进度/估算、页码范围解析与校验错误码、文件名/大小工具。
- `platform/export_target.dart`：统一导出目标。Linux 用 `file_selector.getSaveLocation`；Android 通过 MethodChannel `app.meowo/files` 调 SAF `ACTION_CREATE_DOCUMENT` 返回 content URI，导出先写临时文件再流式复制到 URI。

### 4.2 状态管理

- `app/workspace_controller.dart`（`ChangeNotifier`）：资料库筛选/文件夹/搜索/排序、文档列表、打开的编辑器 tab、语言/主题设置、导入进度轮询（180 ms 读进度文件）、导入/导出/文件夹/批量操作、只读模式。
- `features/editor/editor_controller.dart`：单文档编辑器状态：
  - 懒加载当前页（`repository.getPage`）；最多缓存 16 个 `PageModel`（LRU）；资源加载交给 `AssetImageCache` 与 `BookVectorCache`。
  - 工具：pen / highlighter / eraser（像素切分笔迹或整笔）/ select（点选、框选、套索、移动、角柄缩放、复制粘贴删除）/ hand（平移、翻页滑动）。
  - 历史：`_HistoryEntry` 保存受影响页的前后模型（不可变共享未变元素）与闭包；上限 100 步或 48 MiB；结构操作/页面编辑/擦除手势/变换均可撤销重做。
  - 持久化：650 ms debounce + 3 s 最大延迟；`diffPage` 结果进入 `_pending`；`_saveNow` 用新 `SaveBatch` 替换 accumulator 后调用仓库；失败恢复 pending、标记 `SaveStatus.failed`、发 `save_failed` 通知；`flush()` 在切页/切 tab/返回/导出/生命周期/关闭时强制保存。
- `features/editor/asset_cache.dart`：图片资产按 `assetId` 提取到系统临时目录并解码，LRU 上限 48 张 / 128 MiB；淘汰后延迟 800 ms 释放，避免正在绘制的帧引用已释放 `ui.Image`。
- `features/editor/book_vector.dart`：解析页面 SVG 为 `ui.Picture`；仅保留当前页，旧页延迟释放。

### 4.3 画布与渲染

- `canvas_view.dart`：原始 `Listener` 手势（鼠标/触控/笔）；双指缩放平移、滚轮缩放、中键平移、平移/翻页滑动阈值、选择变换、套索、绘制/擦除实时预览。页面/世界变换与无限画布范围约束；`CanvasViewState` 暴露 `worldToScreen`、`pagePixelRect` 供测试与导出。
- `page_painter.dart`：统一绘制函数，画布显示、缩略图、PNG 导出、PDF 叠加层共用一套排版：纸张/横线/方格/点阵、Markdown 纯文本预览、图片裁剪/旋转/翻转、附件卡片、笔迹压力曲线、书页背景（矢量 SVG 或 PNG）。
- 静态画面缓存：`CanvasViewState._pictureFor` 将整页/无限画布内容录制为 `ui.Picture`，以 `(document, page, vector, 图片对象标识列表)` 作为 key；实时笔迹、选择框、套索在上层叠加绘制，避免每帧重放大量笔迹。
- `page_render.dart`：`renderPagedPagePng`（PNG/缩略图）、`renderInfiniteRegionPng`（无限画布区域 PNG/叠加层）、`renderPageOverlayPng`（PDF 导出用 ~300 DPI 叠加层，单页尺寸/像素上限：8192 边 / 32 MP）；`pageNeedsOverlay` 判断书页源页是否含文本/图片/附件。

### 4.4 PDF 导出管线（统一）

1. UI 先 `flush()` 确保文档落库。
2. Dart 逐页加载 `PageModel`，在 300 DPI 上限内渲染叠加层 PNG：
   - 普通书页/笔记页：纸张背景 + 正文 + 文本/图片/附件（不画笔迹/荧光笔）；
   - 源 PDF 页：透明背景，只画文本/图片/附件（无则跳过叠加层）。
3. 书页源 PDF 临时提取（仅 ≤128 MiB、非加密、矢量模式）供 MuPDF 打开；>128 MiB/加密/EPUB 不提取源 BLOB，强制 PNG 页回退。
4. C++ `build_book_pdf` 逐页写 PDF：
   - 源页：MuPDF 源内容重放（文字转轮廓路径）+ 页面属性复制（MediaBox/CropBox/Rotate 等）；叠加层（透明）与矢量笔迹按显示坐标变换一次嵌入；
   - 普通页/笔记页：页面框 + 叠加层在下 + 矢量笔迹在上；
   - 单页矢量失败回退存储的页面 PNG 并报告原因；取消/进度走文件协议；先写目标同目录临时文件，成功后原子替换。
5. Dart 无源页文档也走同一导出管线（不再使用 Dart `pdf` 包生成）；导出报告展示实际页码、PNG 回退原因与警告。

### 4.5 书籍导入

- `probe_book`（MuPDF）→ 密码检测（`book_password_required` / `book_password_invalid`）→ `import_book`：
  - 源文件流式写入 `book_source` 资产；
  - MuPDF 逐页渲染 96 DPI PNG（最长边 ≤5000 px）与提取文本（≤256 KiB/页作为搜索文本）；保存为 `book_page` 资产；
  - 页面宽高取 MuPDF 显示边界；矢量模式仅用于 ≤128 MiB、未加密、源为 PDF 的文件；EPUB/加密/超阈值分别记录 `epub_fixed_page` / `encrypted_pdf` / `large_source_raster`；
  - 临时文档文件逐页提交，成功后 rename，返回后主线程刷新目录并打开文档。
- 旧工作区检测：`application_id`/`user_version`/表结构不匹配时移动 `workspace.sqlite*`、`documents/`、`.import/` 到 `legacy-archive-<时间戳>/`，新建空工作区并在 `workspace_info.legacyBackup` 返回路径。

## 5. 内存与性能策略

| 资源 | 策略 |
|---|---|
| PDF/EPUB 源文件 | 文件路径 + 1 MiB 分块 `zeroblob`/`sqlite3_blob_write`；读取用 `stream_asset_to_file` 到临时文件 |
| 页面模型 | 仅加载当前页；控制器 LRU 16 页 |
| 图片资产 | 提取到临时文件再解码；LRU 48 张/128 MiB，延迟释放 |
| 矢量页 SVG | 仅当前页缓存；加载/解析异步，失败保留 PNG 回退 |
| 撤销历史 | 不可变模型共享未变元素，只保存变更页前后引用；100 步/48 MiB 上限 |
| 保存 | 实体级增量 batch；不重写整篇文档 JSON；单条笔迹/文本保存通常数毫秒 |
| PDF 导出 | 逐页渲染叠加层与写入；MuPDF 不把整本源 PDF 读入内存；目标临时文件 |
| 搜索 | 每文档 `search_text` 缓存于 workspace catalog，由文档 DB 提取正文/文本元素/附件名/书页文本维护；标题/文本/资源名 LIKE 子串匹配（非 FTS5） |

## 6. 错误与恢复

- C++ 抛出 `CoreError(code, message)`；C ABI 转成 JSON `{"code","message"}` 写入 `char** error`（malloc，Dart `meowo_free`）。非预期异常归为 `internal_error`。
- Dart `MeowoException(code,message)`；`l10n/error_text.dart` 将核心码映射为本地化提示；未知错误保留原文。
- UI 操作统一 `_guard` 显示 SnackBar；编辑器通知（图层锁定/隐藏、页上限、只读、保存失败等）通过 `EditorController.notice` + `EditorScreen` 本地化展示。
- 保存失败：不清空 pending、不切页/关闭/导出；状态栏显示错误并可点击重试。
- 应用生命周期：paused/hidden 自动 flush；退出请求先 flush，失败则取消退出（桌面平台）。

## 7. 扩展指南

- 新增核心操作：在 `Workspace` 声明/分发 → 实现于 `workspace.cpp`/`book_ops.cpp` → 更新 `protocol.md` → 增加 C++ 测试 → Dart `MeowoRepository` 类型化封装 → (如涉及 UI) controller/widget test。
- 新增元素类型：`models.dart` sealed 分支 + `page_painter.dart` 绘制 + `diffPage` 自动覆盖 → C++ `validate_kind`/`collect_strokes`/overlay 逻辑（如需要）→ 协议/格式文档。
- 新增 UI 文案：同时加入 `app_en.arb` 与 `app_zh.arb`，运行 `flutter gen-l10n`，提交生成代码。
- 数据库/协议改动：更新 `format.md`/`protocol.md`、版本常量（当前 v2）与迁移/归档策略、回归 fixture。
