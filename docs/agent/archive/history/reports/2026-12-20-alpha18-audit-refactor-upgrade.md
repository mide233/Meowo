# Meowo Alpha.18 全量审计、重构与体验升级交付报告（`1.0.0-alpha.18+18`）

- 日期：2026-12-20
- 分支：`dev-agent`（基线 Alpha.17 `c3c9a3b`）
- 版本：`1.0.0-alpha.18+18`（原生核心 `1.0.0-alpha.18`）
- 契约：`.meowo` 与 workspace 严格保持 **schema v2 不变**（无新表/列/索引/FTS/迁移/元素 kind/设置键），**C ABI 6 函数不变**，只读白名单与原子发布语义不变。
- 本地提交序列（未 push、未发布）：
  1. `ab543c7` — `fix(core): fix MuPDF leak, read-only open, purge consistency, and stream PDFs zero-copy`
  2. `102d09c` — `fix(app): harden lifecycle flush, Android SAF bridge, editor correctness, and a11y`
  3. `8c053a4` — `refactor(app): modularize panels, sheets, scroll view, overlays, and live ink`
  4. `ebbc912` — `feat(app): pro ink engine, QuickShape, stylus/touch ergonomics, frictionless reader & quick toolbar`
  5. Docs & release metadata commit (HEAD) — 更新 Android `libmeowo_core.so` 副本、`dist/{README.md,SHA256SUMS}` 与 `docs/agent/` 同步。

---

## 1. 审计与修复（正确性、稳健性、安全与无障碍）

### 1.1 C++23 原生核心（`ab543c7`）

- **P0 修复 `fz_document_writer` 确定性内存泄漏**：`mupdf_import.cpp` 渲染 SVG 时在 `fz_close_document_writer` 后提前将 `writer = nullptr` 导致 `fz_drop_document_writer` 跳过释放；移除该行后每次 SVG 渲染不再泄漏。
- **P0 零拷贝 `sqlite3_blob_read` MuPDF 流（`mupdf_blob_stream.h/.cpp`）**：`render_book_pages_svg`、`get_book_reader_info`、`get_book_page_reader_data`、`search_book_text` 全部通过增量 SQLite BLOB `fz_stream` 直接读取书籍源 PDF，彻底消除每次调用提取最高 128 MiB 临时文件的磁盘写入与 RSS 峰值（120 MiB PDF SVG 渲染实测 195.29 ms、0 临时文件、0.00 MiB RSS 增量）。
- **P0 修复单实例只读工作区打开**：`workspace.cpp` 中 `acquire_lock` 与 `open_or_create_workspace_db` 在只读目录/文件下自动回退严格只读模式并释放文件锁，不再抛出 `attempt to write a readonly database`。
- **P0 修复 `bulk_purge_documents` / `empty_trash` 部分失败一致性**：在抛出磁盘删除失败前先提交已成功删除文件对应的 catalog 删除，消除悬挂 catalog 条目。
- **性能与内存热路径优化**：
  - `save_document`：层范围连续索引校验 + 无 `search_text`/结构变更时走 `UPDATE documents SET updated_at=?` 快路径（单元素平均保存降至 5.22 ms）。
  - `load_pages`：以 `LEFT JOIN` 聚合替代 N+1 子查询；`ReferenceScanner::scan_document` 移除重复 `scan_markdown` 并过滤 `WHERE e.kind != 'stroke'`。
  - `markdown_export.cpp`：先统计可见标注数再按需读取/清理/截断 `text_content`，并增加 32 KiB 写缓冲与 `fsync` `EINTR` 重试。
  - `mupdf_reader.cpp`：无分配 `check_search_text_limits` 预检，仅首个命中时惰性构建 `build_search_text`。
  - `core.cpp`：`std::string_view` 解析请求 + 释放 `g_handles_mutex` 后再执行 `~Workspace()`。
- **文件安全与编译零警告**：加固 `extract_asset_to_file`（仅 `O_EXCL` 打开成功后武装 `TempPath` + `fsync`）、`copy_document_snapshot`（失败清理临时 WAL/SHM/journal 旁文件）、`Statement::check_prepare`、`Database::open_readonly` 旁文件非 `ENOENT` 检查、步进 `backup_to`、`validate_page_payload` 对称校验、`add_extgstate` `fz_try` 守卫、`std::isfinite` 边界检查、原子 `write_progress_json_atomic` 抽取、脚本中 `CMakeCache.txt` 跨容器路径自动清理，消除全部 C++ 编译器告警。

### 1.2 Flutter 应用、数据层与 Android 桥（`102d09c`）

- **P0 生命周期不丢数据**：新增同步 `EditorController.flushSync()` 供 `WorkspaceController.dispose()` 调用，避免未落盘的防抖编辑在关闭时静默丢失；`MeowoShell.onExitRequested` 调用 `flushAllTabs()` 并提示错误；`closeTab` 刷新后台标签页；`hidden`/`paused` 去重刷新；`openDocument` 并发去重。
- **P0 Android `MainActivity` 泄漏与后台 SAF 清理**：将 `backgroundCleanupExecutor`、`deleteSafDocumentBlocking`、`installDetachedFilesChannelHandler` 与有界 24h `schedulePickedCacheCleanup()` 上移至 `MeowoApplication.kt`；`MainActivity.kt` 将所有 SAF/文件删除移出主线程，通过 `activeCopyFutures` 支持取消中断，用 `AtomicBoolean` 守卫 `scheduleStagedCleanup` 单飞执行；`python3 scripts/check_android_bridge.py` 全部通过。
- **P0 `EditorController` 事务与手势一致性**：修复 `_saveNow()` 失败合并顺序（`snapshot.absorb(_pending); _pending = snapshot;`）；在 `deleteSelection`/`selectAt`/`selectByPolygon`/`setReaderLayout(scroll)` 前提交活动手势；修复 `SaveBatch.deletePage` 保留 `pageOrder`；`IdGenerator.next()` 严格单调 UUIDv7；`MeowoCore` 增加 `_closed`/`FormatException`/`try-finally` 释放保护。
- **P1 交互与 Alpha.17 真机两条观察全部闭环**：
  - **移动端 `LayersPanel` 冻结修复**：外包 `ListenableBuilder` 后移动端底部弹窗新增/删除/切换图层立即实时刷新。
  - **修复 Alpha.17 真机观察 #1**：`_TabsBar` 改为响应式 `ConstrainedBox(minHeight: 44)` + 窄屏双标签对称均分 + 40×44 关闭触控目标，200% 字体竖屏双标签零裁切。
  - **修复 Alpha.17 真机观察 #2**：默认 `BodyText` 颜色对齐 `AppColors.ink` (`0xFF2B2A27`)，`localizedColorName` 支持 `fallbackLabel` + `#RRGGBB` 并识别 `0xFF222222` 为黑色，正文样式对话框不再误标 `笔迹颜色`。
  - 阅读模式屏蔽编辑快捷键（`Ctrl+Z/Y/V`/`Delete`/`Backspace`/`P`/`E`/`V`）；修复 `BookSearchSheet` Unicode 片段高亮越界、`ReaderPageTile` 深色模式错误文字不可见、`PressureCurveDialog` 控制点跳变与焦点环、`BookVectorCache` retired 优先淘汰、`AssetImageCache` 损坏文件重试与安全 pin 释放、锁/隐层编辑守卫、`_navigationGeneration`/`_bookSearchGeneration` 竞态保护、`distributeSelection` 重叠修复、`CanvasView` 中键/取消指针 ID 隔离、`MarkdownDialog` 软键盘 `viewInsets.bottom` 适配、`BookmarksSheet` 孤儿过滤。

---

## 2. 可维护性重构与性能优化（`8c053a4`）

- **120Hz/240Hz 零 `setState` 实时墨水重绘**：引入 `_CanvasLiveInk extends ChangeNotifier` 作为 `_CanvasPainter` 的 `repaint` listenable，书写/形状/套索/橡皮光标移动期间彻底跳过 widget `build()` 与 `setState()`（保留单一 `CustomPaint(key: ValueKey('meowo-canvas'))` 契约）。
- **提取共享 `reader_overlays.dart`**：统一 `canvas_view.dart` 与 `reader_scroll_view.dart` 的搜索高亮、链接与文本选择绘制。
- **大文件模块化拆分（零外部 API 破坏）**：
  - `editor_panels.dart` → `layers_panel.dart`、`page_picker_sheet.dart`、`attachments_sheet.dart`
  - `reader_sheets.dart` → `book_search_sheet.dart`、`outline_sheet.dart`、`page_text_sheet.dart`、`bookmarks_sheet.dart`
  - `reader_scroll_view.dart` → `reader_scroll_metrics.dart`、`reader_page_tile.dart`
  - `study_dialogs.dart` 统一 `pageBackgroundLabel`

---

## 3. 专业笔迹、手势与阅读器体验迭代（`ebbc912`）

1. **专业级墨水渲染与零结珠荧光笔（`page_painter.dart`）**：均一笔迹/荧光笔合并为单条二次中点贝塞尔 `Path`（彻底消除荧光笔接头叠加暗斑与 50–500× 减少绘制调用，同时保留 ≤5 顶点几何图形锐利折角）；半透明变宽压感笔迹使用 `saveLayer` 分段平滑贝塞尔渲染。
2. **精确解析几何与防穿隧橡皮擦（`ink_geometry.dart` / `editor_controller.dart`）**：
   - `splitStroke` 由 1.5 pt 重采样升级为**精确圆-线段解析交点切割**（直线/形状切割不爆点）；
   - 新增扫描胶囊橡皮 `eraseSegment` / `strokeTouchesSegment` / `splitStrokeBySegment`（快速拖拽永不穿透细线）+ 画布实时橡皮圆环光标；
   - 新增 **仅擦除荧光笔（`eraserHighlighterOnly`）** 与 **小/中/大橡皮尺寸（8/14/24 pt）**；
   - 选区 `selectAt`/`selectByPolygon` 升级为笔迹窄相位命中（不再误选对角线包围盒空白角落）。
3. **Draw-and-Hold QuickShape（`ink_geometry.dart` / `canvas_view.dart`）**：笔/荧光笔绘制后停顿 420 ms 自动识别并吸附为直线（含 5° 水平/垂直吸附）、矩形、圆/椭圆（荧光笔仅吸附直线），带触觉反馈，继续拖离 >14 px 自动解除吸附。
4. **触控笔优先与多指人体工学（`canvas_view.dart`）**：
   - `invertedStylus` 尾端自动临时切换橡皮擦（不改当前工具）；
   - 120 ms 内手掌误触后落笔自动撤销误触笔迹并接管压感笔；
   - 非阅读编辑模式下**双指轻点撤销 / 三指轻点重做**（<260 ms、<14 px 位移）；
   - 非阅读移动模式双击缩放 2× / 还原适应。
5. **无摩擦 PDF 阅读与批注流（`editor_controller.dart` / `canvas_view.dart` / `reader_ui.dart` / `editor_bars.dart` / `outline_sheet.dart`）**：
   - **移动模式直接长按选中 PDF 文本**（450 ms 长按即选词并弹出操作栏，无需切换工具）；
   - 文本选择栏一键 **高亮（`highlightSelectedText`）** 与 **摘录为引用卡片（`quoteSelectedTextToNote`）**（纯 schema v2、支持撤销，SnackBar 自动避让底部栏）；
   - **导航返回栈（Jump-Back Pill `返回 X`）**：目录/内链/书签/搜索/进度条跳转自动记录来源页，一键返回且不循环压栈；
   - **底部进度条水平拖拽速览（Scrubber）**：保留 `LinearProgressIndicator` 结构同时支持拖拽预览与松手跳转；
   - **目录即时筛选（`outline-filter-field`）**：输入关键词递归匹配并自动展开匹配子章节。
6. **高频快捷工具条（`editor_bars.dart` / `markdown_dialog.dart`）**：
   - 笔/荧光笔工具栏新增 4 枚**单点快速选色圆点**（优先最近颜色 + 默认色板）；
   - Markdown 编辑弹窗新增横向**格式快捷条**（`H1`/`H2`/`B`/`I`/`</>`/`>`/`•`/`☑`）；
   - 中英同步新增 11 个 ARB 键，经 `flutter gen-l10n` 生成。

---

## 4. 最终验证、基准、压力与构建产物（2026-12-20 实测）

### 4.1 自动化门禁（`scripts/verify.sh --bench` exit 0）

- Android 文件桥静态校验（`scripts/check_android_bridge.py`）与脚本语法：通过
- C++23 Debug 构建 + CTest wrapper **1/1** + 直接 GTest **126/126（9 套件）**，零编译器警告
- `flutter gen-l10n` + `flutter analyze`：**No issues found**
- Flutter 全量测试：**532/532 通过（33 个测试文件）**（新增 `audit_hardening_test.dart` 9 用例、`alpha18_pro_features_test.dart` 10 用例）

### 4.2 Release 基准与压力测试（Linux x64）

- **Release 基准（`scripts/verify.sh --bench`）**：
  - `create_500_pages_ms`: `43.77 ms` | `open_500_page_doc_ms`: `3.70 ms` | `load_empty_page_in_500_doc_ms`: `0.33 ms`
  - `save_single_element_avg_ms`: **`5.22 ms`** | `save_20k_strokes_ms`: `605.85 ms` | `load_20k_strokes_ms`: `200.26 ms`
  - `add_64mib_asset_ms`: `241.97 ms` | `extract_64mib_asset_ms`: `62.76 ms`
  - `rss_after_500_pages_mib`: `11.93 MiB` | `peak_rss_mib`: **`139.42 MiB`**
- **Release 大 PDF 压力测试（`scripts/stress_large_pdf.sh` exit 0）**：
  - **120 MiB PDF**（125,830,077 B）：`import_ms` `656.03 ms`、`render_svg_ms` **`195.29 ms`**、`get_page_ms` `0.29 ms`、`export_ms` `339.92 ms`、`rss_after_import_mib` `13.50 MiB` → `rss_after_svg_mib` **`13.50 MiB`**（0 增量）、`peak_rss_mib` **`13.51 MiB`**、`vector=svg`
  - **329 MiB PDF**（344,982,461 B）：`import_ms` `1684.06 ms`、`export_ms` `9.29 ms`、`peak_rss_mib` **`14.06 MiB`**、`vector=raster`（`large_source_raster`）

### 4.3 `dist/` 构建产物（本地内部测试，未 push/未发布）

| 产物 | 大小 | SHA256 |
|---|---:|---|
| `dist/meowo-1.0.0-alpha.18-android-arm64.apk` | 32,915,830 B | `64e9a369f02e70b2960f7a4b5406b7652a1a9a5b74b177a0ec16c3684c2275eb` |
| `dist/meowo-1.0.0-alpha.18-linux-x64.tar.gz` | 41,978,824 B | `dd4a87dbe5241b958ff3726dc0d5a541b4abeda3daeeccde56ee1f95166d05f5` |

- `scripts/build_android_apk.sh --verify-only dist/meowo-1.0.0-alpha.18-android-arm64.apk` 通过（仅 `arm64-v8a`：`libapp.so` 8,520,584 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,747,560 B）。
- Linux bundle 8 秒 `xvfb-run` 冒烟 `exit 124`（正常超时无崩溃）。

---

## 5. Pixel 3 XL 真机 E2E 验证（Android 15 / API 35 / arm64-v8a）

在已连接的真实 **Google Pixel 3 XL**（Android 15 / API 35、`arm64-v8a`、1440×2960、560 dpi）安装精确产物 `dist/meowo-1.0.0-alpha.18-android-arm64.apk`（`versionCode=18`, `versionName=1.0.0-alpha.18`），完成端到端交互与截图视觉检查（本地证据 `/tmp/meowo-a18-device/`）：

- **冷启动**：1483 ms，进入资料库无异常。
- **移动端 `LayersPanel` 实时刷新**：新建书页笔记 → 打开图层底部弹窗 → 点击 `新建图层` → `图层 2` 立即实时渲染在打开的弹窗内。
- **Markdown 格式快捷条 + 观察 #2 修复**：插入正文弹窗中 `H1`/`H2`/`B`/`I`/`</>`/`>`/`•` 格式条正常渲染，点击 `H1`+`B` 并应用后渲染加粗标题；打开 `页面正文样式` 对话框确认无 `笔迹颜色` 误标。
- **快速选色圆点 + 零结珠流畅荧光笔 + 橡皮菜单**：1 次点击工具栏红色圆点绘制红笔；荧光笔绘制交叉笔迹截图视觉确认色阶均匀无接头结珠；橡皮设置菜单确认 `仅擦除荧光笔`、`小号橡皮`/`中号橡皮`/`大号橡皮`，实测开启 `仅擦除荧光笔` 横扫同时保留红笔。
- **观察 #1 修复（200% 字体竖屏双标签）**：打开 2 篇笔记并切至 `font_scale=2.0` 竖屏，实测两个 `关闭标签页` 按钮均为 `168×168 px`，最右边界 `1433/1440 px`（截图与 UI 树确认零裁切）；测完恢复 `font_scale=1.0`。
- **零拷贝 PDF 阅读 + 目录筛选 + 返回栈 + 拖拽进度条 + 长按高亮/摘录**：通过 Android SAF 导入 3 页测试 PDF `alpha18_test.pdf`，零拷贝 MuPDF BLOB 矢量渲染清晰；目录筛选输入框键入 `Quantum` 自动展开 `Quantum Section` 并跳转至 `第 2 / 3 页`，底部弹出 `返回 1` 胶囊，点击返回 `第 1 / 3 页` 且胶囊消失；水平拖拽进度条跳至 `第 3 / 3 页` 并再次 `返回 1`；移动模式直接长按 `"Hello Quantum World"` 弹出含 `高亮`/`摘录`/`复制`/`取消` 的文本选择栏，依次实测一键 `高亮` 与一键 `摘录`（截图确认黄色均匀高亮条与下方 Markdown 引用卡片）。
- **Logcat 审计**：全程 `FATAL EXCEPTION` / `ANR in app.meowo` / `E/flutter` / `SIGSEGV` / `SIGABRT` = **0**。

### 明确未覆盖项 / 限制

- 仅单台 Pixel 3 XL（Android 15 / API 35）验证，其它 OEM / Android 16 (API 36) 未验证；x86_64 模拟器未运行 Alpha.18。
- 压感主动笔（含尾端 `invertedStylus`、悬停与完整掌拒）与双指/三指多点触控撤销重做依赖物理多点/笔硬件，已在单元测试/代码审计覆盖，未在无主动笔的 Pixel 3 XL 上做硬件笔实测。
- Android 7 天/24h 清理 Kotlin 路径仍为静态断言 + Dart 侧测试，未做跨天运行期验证；Linux 仅 8 秒 `xvfb-run` 冒烟。
- APK 为 Android Debug 签名仅限内部测试；未 push、未发布。
