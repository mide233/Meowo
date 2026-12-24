# Meowo 架构说明

> 基准：`1.0.0-alpha.27`（分支 `feat/outline-notebook`，schema **v5**，兼容无损迁移 v4）。本文仅记录当前代码已实现的架构。

## 1. 分层架构

Meowo 采用四层架构：Flutter UI 不直接碰 SQLite 或 MuPDF，所有持久化、检索、导出与书籍光栅化均经 `apps/meowo/lib/core/meowo_core.dart` 穿过稳定 C ABI 进入 C++23 核心。

```mermaid
flowchart TB
  UI["Flutter UI (features/*, ui/, app/)"]
  CTRL["控制器 (Workspace / Editor / Todo / Memo)"]
  REPO["MeowoRepository (data/repository.dart)"]
  DBW["NativeDbWorker (db_worker.dart)"]
  RNW["NativeRenderWorker (render_worker.dart)"]
  FFI["FFI (core/meowo_core.dart)"]
  ABI["C ABI (include/meowo_core.h)"]
  CORE["C++23 核心 (Workspace / DocumentStore / BlobStore / BookSessionCache / SyncEngine)"]
  STORE["Storage vNext: workspace.sqlite (WAL, FTS5) + blobs/ + MuPDF 1.26.3"]

  UI --> CTRL --> REPO
  REPO --> FFI
  REPO --> DBW --> FFI
  REPO --> RNW --> FFI
  FFI --> ABI --> CORE --> STORE
```

- **控制面**：JSON 请求经 `meowo_invoke` 进入 `core.cpp`（校验 UTF-8 与 JSON 嵌套深度）后派发至 `Workspace::invoke`。
- **数据面快路径**：
  - 书籍页/缩放瓦片经 `meowo_render_book_page_rgba` 直出 `RGBA8888` 像素缓冲（零 JSON/SVG）。
  - 笔迹密集页读写走二进制 `MPK1`（`meowo_get_page_packed` / `meowo_save_document_packed`），笔迹点以小端 `float32[3]`（`x, y, pressure`）传输。
  - 大文件（PDF/EPUB/图片/音频/附件/备份）一律传路径，核心按 `1 MiB` 分块流式 I/O。

---

## 2. Flutter 模块地图（`apps/meowo/lib/`）

| 目录/文件 | 职责 |
|---|---|
| `main.dart`、`startup_error_app.dart` | 启动与工作区打开；旧库/损坏失败时进入启动错误页（导出数据 / 清空并重试） |
| `app/` | `meowo_app.dart`（主题/语言/路由/分屏）与 `workspace_controller.dart`（文档目录、文件夹、标签页、阅读进度、封面缓存、`workspaceEpoch`） |
| `core/` | FFI 封装 `meowo_core.dart`、`errors.dart`、`ids.dart`、强类型模型（`models.dart`、`reader_models.dart`、`study_models.dart`、`todo_memo_models.dart`）与偏好模型 |
| `data/` | `repository.dart`（唯一数据门面与边界解析）、`db_worker.dart`、`render_worker.dart`、`save_batch.dart`（增量批次与 `diffPage`）、`packed_codec.dart`（`MPK1`）、`export_models.dart`、`library_recovery.dart` |
| `features/library/` | `library_screen.dart`、`cover_studio.dart`、`document_cover_cache.dart`、`workspace_health_dialog.dart` |
| `features/editor/` | `editor_controller.dart`、`editor_screen.dart`、`canvas_view.dart`、`page_painter.dart`、笔迹算法（`ink_geometry`/`smoother`/`ribbon`/`gestures`/`tool_nibs`）、阅读器（`book_raster`、`reader_scroll_view`、`reader_spread_view`、`epub_reflow_view`、`reader_text_selection`）、`pdf_export_job.dart`、`audio_notes.dart` 及双链/反链/学习板面板 |
| `features/todo/` | `todo_controller.dart`、`todo_screen.dart`、`embedded_task_harvester.dart` |
| `features/memo/` | `memo_controller.dart`、`memo_screen.dart`、`memo_detail_screen.dart`、`memo_sketch_sheet.dart` |
| `features/settings/` | 当前为空目录；设置弹窗聚合在 `ui/home_chrome.dart` 等顶层界面中 |
| `ui/` | `tokens.dart`、`theme.dart`、`surfaces.dart`、`motion.dart`、`home_chrome.dart`、`home_unified_sidebar.dart`、`anchored_menu.dart`、`rich_markdown_view.dart`、`workspace_search_view.dart` 及通用控件 |
| `platform/` | `export_target.dart`（Android SAF / 桌面文件选择器）、`dynamic_color.dart`（莫奈取色）、`open_temp_cleanup.dart` |
| `l10n/` | `app_en.arb` / `app_zh.arb` 与格式辅助；`generated/` 由 `flutter gen-l10n` 生成，禁止手改 |

---

## 3. C++23 核心模块地图（`packages/meowo_core/native/src/`）

源码编译为 `meowo_core_obj`：`libmeowo_core.so` 经 `meowo_core.map` 仅导出 C ABI；`meowo_core_tests` 直接链接内部对象。

| 源文件 | 职责 |
|---|---|
| `core.cpp` | C ABI 入口、句柄表（`g_handles_mutex`）、UTF-8/嵌套校验、异常转 JSON 错误 |
| `workspace.cpp` | `Workspace` 生命周期、文件锁与只读降级，以及库/文件夹/文档/书签/进度/封面/设置/资产/维护/备份 op 路由 |
| `workspace_schema.cpp` | schema v4 DDL、结构校验、同步戳（HLC + `local_seq`）、派生索引维护（FTS5/`wikilinks`/`embedded_tasks`） |
| `document_store.cpp` | 文档/页/层/元素读写与原子保存、`MPT1`/`MPK1` 编解码、分数索引维护、增量索引更新 |
| `blob_store.cpp` | `blobs/<sha256[0..1]>/<sha256>` 1 MiB 分块流式写入、SHA-256 去重、引用校验、孤儿 GC 与 LRU 淘汰 |
| `book_ops.cpp` | PDF/EPUB 探测与导入、原书与带标注 PDF 导出、阅读器文本/搜索、增量 16 页 FTS 索引、EPUB 锚点批注与烘焙 PDF |
| `book_session_cache.cpp` | 线程安全有界 LRU MuPDF 会话缓存、RGBA 页面/视口瓦片渲染、display list 与文本层缓存、加密 PDF 解锁 |
| `todo_memo_ops.cpp` | Todo 列表/条目与智能计数、Memo 分页/标签/双槽附件/升级为笔记、反链与嵌入任务查询 |
| `package_io.cpp` | `.meowo` 单文档 ZIP64 便携包导出与校验导入（`document.json` + `strokes.mpt1` + `blobs/` + `manifest.json`） |
| `vault_backup.cpp` | `.meowo-vault` 整库 ZIP64 备份（SQLite Online Backup + 全量 blob + SHA-256 清单）、校验、隔离暂存恢复与滚存 3 份 |
| `markdown_export.cpp` | 纯 SQLite 流式导出 Markdown 笔记（只读安全，不触碰 MuPDF 或 blob） |
| `sync_engine.cpp` | `pack_sync_delta` / `apply_sync_delta`、`EnvelopeCipher`（`plain` 与 `MWENC001` E2EE）、`SyncTransport` 与内存测试传输 |
| `mupdf_import.cpp` | MuPDF PDF/EPUB 探测、目录/页码标签提取、加密检测与密码验证 |
| `mupdf_reader.cpp` | MuPDF 结构化文本/链接抽取、全文搜索、EPUB 流式分页元数据与纯文本提取 |
| `mupdf_export.cpp` | 原书页（或光栅回退）+ 矢量笔迹 + 透明覆盖层合成导出 PDF |
| `mupdf_sysfont.cpp` | 进程级 MuPDF 递归锁（`fz_locks_context`）与 Android/Linux 系统字体按需加载 |
| `common/*.cpp` | `sqlite.cpp`（RAII/事务）、`platform_fs.cpp`（`publish_temp_file` 原子发布与文件锁）、`sha256.cpp`、`sync_clock.cpp`（UUIDv7/HLC/Base-62 分数索引）、`zip_stream.cpp`（流式 ZIP64）、`util.cpp`（严格校验与 `TempPath`） |

---

## 4. Isolate / Worker 并发模型

- **`NativeDbWorker`（`data/db_worker.dart`）**：常驻后台 Isolate，持一个 `acquireLock: false` 的暖 `MeowoCore` 句柄，承接异步 SQLite 查询、搜索、`getPagePacked`（`TransferableTypedData` 零拷贝）、导入导出与备份；库恢复后调 `reset()` 重建。
- **`NativeRenderWorker`（`data/render_worker.dart`）**：常驻后台 Isolate，专责 MuPDF 渲染与 EPUB 翻页。采用**双优先级队列**（前台阅读高优，封面等走 `lowPriority` 或 `runWithLowPriority` Zone 低优）+ 协作取消 `RenderCancelToken` + `TransferableTypedData` 回传像素。
- **原生锁分离**：`render_book_page_rgba` 优先在 `BookSessionCache` 独立互斥锁内命中只读 blob 会话，仅未命中时短暂锁 `catalog_mutex_`，不阻塞笔迹保存。

---

## 5. 编辑器模型与保存保护

- **`EditorController`**：管理文档元数据、`PageSummary` 列表、按需加载的不可变 `PageModel`、撤销/重做、笔刷与阅读状态。
- **`SaveBatch` + `diffPage`**：`diffPage(before, after)` 利用不可变引用共享计算最小增量，内置**单层尾插快路径**（99% 落笔场景零 `Map`/`Set` 分配，触发核心 `O(log N)` 追加）。编辑合并至 `_pending`，经 `encodeSaveBatchMpk1` 以 `MPK1` 提交；防抖 `650 ms`，连续书写每 `3 s` 强制落盘（`_maxSaveTimer`）。
- **保存失败保护**：`_saveNow()` 先切出 `snapshot` 再写盘；若抛错则执行 `snapshot.absorb(_pending)` 合并期间新编辑，置 `SaveStatus.failed` 并记录 `_saveError`，绝不丢数据或伪造「已保存」。`flush()` / `flushSync()` 失败返回 `false` 以阻止关闭或离开。

---

## 6. 渲染管线与 Impeller 规范

- **MuPDF 瓦片与 `BookSessionCache`**：直接 `fz_open_file` 读取不可变 `blobs/<sha256>`（零 SQLite 锁）；上限 `3` 会话、每会话 `8` 个 `fz_display_list` 与 `8` 页文本/链接 LRU、`48 MiB` `fz_store`、单瓦片 ≤ `4096 px` 且 ≤ `16M` 像素（`64 MiB` RGBA）。
- **基础页 + 缩放瓦片（`book_raster.dart`）**：整页渲染为 `BookRasterPage`（`ui.decodeImageFromPixels` 直传 GPU），放大 2×–8× 时叠加视口裁切 `BookRasterTile`。`BookRasterCache`（默认 4 项 LRU）采用活跃 + 退休 + `500 ms` 宽限释放防闪烁。
- **`page_painter.dart`**：按纸张底纹/原书光栅 → 图层元素（压感丝带、富 Markdown/数学、流式图片、附件）顺序绘制，静态内容缓存于 `ui.Picture`/离屏图，实时笔迹叠在前景。
- **连续滚动窗口与预取**：`ReaderScrollView` 跟踪 `_scrollWindow`、滚动方向与锚点 `_scrollAnchorIndex`，按距锚点距离受 `maxScrollVectorActivePages` 限制保留活跃页；同步预取前后 `±1` 页文本/链接（`_readerPageCache` LRU）并用 `assetCache.retain(ids)` 裁剪窗口外图片。
- **Impeller 约束**：
  - 大弹窗禁止分数缩放：`showMeowoDialog` 仅用淡入 + 轻微位移且缩放恒为 `1.0`，避免 CJK 字形图集缓存抖动；退出阶段自动 `IgnorePointer`。
  - 高大手机弹窗统一走 `showMeowoAdaptiveSheet`（`< 680 dp` 底部抽屉、`>= 680 dp` 最大宽 520dp 居中卡片）。
  - 阅读主题滤镜直挂 `Paint.colorFilter`、横向边缘渐隐用 `MeowoHorizontalFade`（均零 FBO）；圆角用 `RoundedRectangleBorder` 命中快速解析 RRect 着色器。

---

## 7. 动效与主题体系

- **`ui/motion.dart`**：统一 `MeowoMotion` 曲线（`Cubic(0.2, 0, 0, 1)`）、弹簧（`springSnappy`/`springFluid`/`springGentle`）与时长（`enterFast 160ms`、`enterMedium 240ms`、`enterPanel 300ms`、`exitFast 135ms`），封装 `MeowoPressScale`、`MeowoIconSwap`、`MeowoReveal`、`MeowoDirectionalTicker`、`MeowoFadeThrough`、`MeowoEntranceFadeSlide`、`showMeowoDialog`，均尊重 `MediaQuery.disableAnimationsOf`。
- **`ui/tokens.dart` & `ui/surfaces.dart`**：4 级图标（`16/18/20/24`）、字号阶梯（`11–24`，数字 `tabularFigures`）、顶栏/检视头 `48dp`、6 级圆角；以 `page -> card -> block -> inset` 明度层级代替重描边。
- **`ui/theme.dart` & `platform/dynamic_color.dart`**：暖纸明/暗 M3 主题 + Android 12+ 莫奈取色（中性表面做灰度校准保纸感）。

---

## 8. Todo / Memo 与无极画布

- **Todo & Memo**：直存独立 SQLite 表（`todo_lists`、`todo_items`、`memos`、`memo_attachments`、`memo_tags`），无影子 `.meowo` 文档。
  - `TodoController`：智能视图（我的一天/重要/已计划/全部/任务/自定义列表）、步骤、重复、多选与嵌入任务收割（`embedded_tasks`）。
  - `MemoController`：聊天式输入与 200 条分页、标签/置顶、`basic`/`detail` 双槽附件（流式缩略图 36 项 LRU + `800 ms` 宽限释放）、一键升级笔记。
- **无极画布（Infinite Canvas）**：`kind='infinite'` 文档内支持多张「画纸」（复用 `pages` 表，可切换/重命名/列表查看）；默认坐标系为第四象限 `kInfiniteCanvasBounds = Rect.fromLTRB(0, 0, 100000, 100000)`，原点在左上角向右下延展（仅遇历史 `< -48` 元素时平滑负向扩展）。

---

## 9. Storage vNext 与同步就绪

- **磁盘布局**：`<root>/workspace.sqlite`（`application_id="MEOW"`, `user_version=4`, WAL）+ `.meowo.lock`（独占锁，失败降只读）+ `blobs/<sha256[0..1]>/<sha256>` + `tmp/` + `backups/`（恢复前滚存最多 3 份 `.meowo-vault`）。
- **表划分**：权威表（`local_meta`、`blobs`、`folders`、`documents`、`pages`、`layers`、`elements`、`bookmarks`、`reading_progress`、`epub_annotations`、`todo_*`、`memo*`、`settings`）与本地可重建索引（`book_page_texts`、`book_index_jobs`、`search_fts` FTS5 `trigram`、`wikilinks`、`embedded_tasks`）。
- **原子发布与只读**：所有可见输出经临时文件 + `publish_temp_file` 原子发布（拒绝目录/符号链接/特殊文件）；只读工作区以只读连接打开且零写入。
- **同步就绪（无传输层与 UI）**：实体主键采用 RFC 9562 UUIDv7，附 `hlc`（`<13位ms>-<4位hex>-<device_id>`）、`local_seq`、软删墓碑 `deleted_at` 及 Base-62 `sort_key`；`sync_engine.cpp` 已实现增量打包、实体级 HLC LWW + 长文本冲突副本、`EnvelopeCipher`（`plain`/`MWENC001`）与 `SyncTransport` 抽象。

---

## 10. Android 平台桥接

- **`MeowoApplication.kt`**：进程级单 `FlutterEngine`，Activity 销毁重进复用同一 Isolate 与工作区锁；销毁后挂载离线处理器兜底删除孤儿 SAF 文件。
- **`MainActivity.kt`（`app.meowo/files`）**：提供 `createDocument`、`openDocument`、`openDocuments`（多选导入）、`copyFileToUri`、`cancelCopy`、`deleteDocument`、`openFile`（FileProvider）、`openUrl`、`copyImageToClipboard`、`getDynamicPalette`。签名受 `scripts/check_android_bridge.py` 静态守护，仅做加性扩展。
- **`AudioNoteBridge.kt`（`app.meowo/audio`）**：零第三方依赖封装原生 `MediaRecorder`（AAC-LC `.m4a` @ 64 kbps）与 `MediaPlayer`（AudioFocus + 0.75×–2.0× 变速）。

---

## 11. 构建、打包布局与体积预算

- **C++ 核心**：C++23 + Ninja，Release 启 ThinLTO/LTO、`--gc-sections`、`--exclude-libs,ALL` 与 `meowo_core.map`；热路径 `-O3`、冷路径 `-Os`；系统字体按需加载免打包字体。
- **Android 打包**：仅 `arm64-v8a`（NDK `28.2.13676358`, `android-31`），`scripts/build_android_core.sh` strip 后提交至 `apps/meowo/android/app/src/main/jniLibs/arm64-v8a/libmeowo_core.so`；`scripts/build_android_apk.sh` 剥离 Dart 符号至 `dist/android-symbols` 并校验 APK 仅含 4 个 `.so`（`libapp.so`、`libdartjni.so`、`libflutter.so`、`libmeowo_core.so`）。**体积预算 `< 50 MB`（当前约 `34.2 MB`）**。
- **桌面端**：Linux x64 输出至 `apps/meowo/build/linux/x64/release/bundle`；Windows 脚本（`scripts/build_windows.ps1`）已就绪但未实机验证。
