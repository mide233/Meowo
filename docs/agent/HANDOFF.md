# HANDOFF · Alpha.16 Library Search Snippets, PDF Page Labels & Export Scopes（交付/接手入口）

- 更新日期：2026-12-21
- 分支：`feat/alpha11-reading-studio`（基线 Alpha.15 `9e5c794`；本地提交，未 push、未发布）
- 工作目录：`/home/mide/local_playground/Meowo`
- 当前版本：**`1.0.0-alpha.16+16`**（核心 `1.0.0-alpha.16`）
- 代码提交：`12c1d5d`（core：`feat(core): add library search snippets and PDF page labels for Alpha.16`，7 文件 +1,584/-5）、`1bd00ff`（app：`feat(app): add library snippets, PDF page labels and export scopes for Alpha.16`，32 文件 +4,176/-206，新建 `reader_page_labels.dart`、`pdf_export_scope.dart`、`export_scope_test.dart`）；docs/release 为随后分支 HEAD 本地提交（未 push、不发布）
- 交付状态：**Alpha.16 Delivered / Verified**。`scripts/verify.sh --bench` exit 0（日志 `/tmp/opencode/alpha16-verify.log`）：Android bridge 静态校验与脚本 `bash -n` 通过（既有 staged 清理静态断言保持）；C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **108/108（8 套件）**（Workspace 26、DocumentStore 7、AssetStore 6、BookImport 11、BookExport 11、MupdfImport 3、MupdfExport 7、BookReader 37）；`flutter gen-l10n`；`flutter analyze` **No issues found**；Flutter **486/486 All tests passed（28 个测试文件）**；Release 基准与压力复测 exit 0；Linux/Android release 构建成功，Android APK `--verify-only` 静态校验通过；`dist/` 已覆盖为 Alpha.16（旧 Alpha.15 二进制已移除，`SHA256SUMS` 更新且 `sha256sum -c` 通过，`dist/README.md` 由 main 重写；二进制被 `.gitignore` 忽略，发布提交只跟踪 `dist/README.md` 与 `dist/SHA256SUMS`）。
- **Alpha.16 未在模拟器或真实 Android 设备运行**；真实 Android 设备未验证（无设备）；`dist/` arm64 APK 仅构建 + 静态校验，未安装运行；Android 7 天临时清理仅静态断言 + Dart 侧测试，Kotlin 清理未运行期验证；Linux 仅 8 秒冒烟（exit 124 正常超时无崩溃），非完整人工交互验收。Alpha.15/Alpha.14/Alpha.13/Alpha.12 亦未在模拟器/真机运行；Alpha.11 x86_64 审计模拟器 E2E（`testing.md` §5.4）仅为历史证据，不覆盖 Alpha.16。不 push、不发布；本轮未创建会话/模拟器。

---

## 1. 接手前必读

1. `AGENTS.md`（规则、架构速记、测试约定、限制）
2. `README.md`（当前 Alpha.16 最终状态、功能、命令与限制）
3. `docs/agent/README.md`（文档索引/当前状态）
4. `docs/agent/plans/2026-12-21-alpha16-library-labels-export.md`（冻结契约 + 最终执行/偏差与审查修复记录）
5. `docs/agent/reports/2026-12-21-alpha16-library-labels-export.md`（Alpha.16 交付报告：内容、最终验证/基准/压力/产物、审查修复、偏差与限制）
6. 本文件（契约、文件地图、最终验证/产物、后续事项）
7. `docs/agent/architecture.md`、`format.md`、`protocol.md`、`ux.md`、`testing.md`、`decisions.md`（D-050；D-049 已历史/取代）
8. 历史参考：`docs/agent/reports/2026-12-20-alpha15-scroll-polish.md`、`2026-12-20-alpha14-rich-reader.md`、`2026-12-20-alpha13-search-polish.md`、`2026-12-20-alpha12-study-pro.md`、`2026-12-19-alpha11-reading-studio.md`（均历史，不是当前状态）

---

## 2. Alpha.16 交付契约与实现摘要

### 2.1 目标与约束

在保持 **schema v2 严格不变**（无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/文档字段/设置键）与 **无新增原生 op/C ABI 函数/错误码/只读白名单项/worker 方法** 的前提下（原生仅新增两个加性协议字段并升级核心版本字符串为 `1.0.0-alpha.16`）：
1. **资料库搜索片段**：`list_documents`/`search` 可选请求 `includeSnippets`（默认 false，非法非 bool 即使空查询 `bad_request`）；仅 true + trim 查询非空 + 查询 ≤1024 UTF-8 字节 + 命中既有 catalog `documents.search_text` 时，匹配项可带最多 1 条 `snippets:[{before,match,after}]`；跳过标题回显、>8 MiB 行/超长查询无片段、仅 ASCII 折叠 + 非 ASCII 精确、LIKE 字面、控制/空白折叠、≤160 标量/≤640 字节居中保留大小写；不打开页 DB/不建临时文件；无 flag 省略键。Dart 严格解析/卡片 `Text.rich` 高亮/陈旧隐藏/只读可用。
2. **PDF 页码标签**：`get_book_reader_info` 响应始终新增 `pageLabels`（长度=源 pageCount 或 `[]`）；仅合格未加密矢量 PDF（`vector=="svg"`、`book_source` 0<size≤128 MiB）、≤5000 页、每标签有效 UTF-8 非空 trim 后 ≤128 字节；MuPDF `pdf_page_label` + 有界 `/PageLabels` 预检（深度 ≤32/节点与 Nums ≤4096/环检测/`/S,/P,/St,/Limits` 校验），异常/空/控制/超长/重复规范化/仅不可见字符标签回退数字，全默认→`[]`；畸形树跳过但绝不使 reader info/outline 失败；不尝试密码/不新增提取/临时/错误码。Dart 严格解析、`reader_page_labels.dart` 规范化/源↔文档映射、`EditorController` 缓存/只读显示、`maybeAutoLoadReaderInfo` 自动加载；显示于分页/滚动底栏、tile 语义、页面导航器、书签、搜索分组、目录、编辑器页码；资料库卡片与数字跳转保持数字；无新 ARB 键。
3. **PDF 导出范围**：新增 `PdfExportScope { all, current, custom, annotated, notes, bookmarked }`/`PdfExportPageSnapshot`/纯 `resolvePdfExportScope` 与 `pdf_export_scope.dart` 6-chip 对话框（零计数禁用、custom 始终可用、6 个 key、新 3 计数文案键）；`editor_screen.dart` 快照页面+书签，0 页报错/1 页直接/>1 页选择范围；旧私有 `_PdfRangeDialog` 移除；估算/job/取消/发布/覆盖/只读/静态无文本层不变。
4. **ARB**：仅新增 4 键 en/zh 同步并由 `flutter gen-l10n` 生成：`searchMatchContext`、`exportAnnotatedPages`、`exportNotePages`、`exportBookmarkedPages`；无页标签/新错误键。

### 2.2 原生加性字段与安全边界（`12c1d5d`）

- `workspace.cpp`：`list_documents`/`search` 校验收到的 `includeSnippets` 为 bool（`optional_bool_field` 默认 false，类型错误即使空查询也 `bad_request`）；`snippets_active` 同时要求 flag、trim 查询非空、查询 ≤1024 UTF-8 字节。命中只读单条 catalog `search_text`（不打开 `.meowo` 页 DB/不创建临时文件/索引），若以 `title+"\n"` 开头先跳过标题前缀；`search_text` >8 MiB 行仍匹配但不生成片段；查询 >1024 字节仍匹配无片段；WHERE/LIKE 语义保持（ASCII 大小写折叠、`%`/`_`/`\` 字面、非 ASCII 精确）；片段按 Unicode 标量/UTF-8 安全截取，折叠空白/控制为单空格+trim，非法字节→FFFD、无 NUL，总长 ≤160 标量且 ≤640 字节、居中保留大小写；只读/worker 句柄允许；无 flag 响应省略 `snippets` 键。
- `mupdf_reader.cpp/.h` + `book_ops.cpp`：`get_book_reader_info` 响应始终带 `pageLabels`（`[]` 或字符串数组）。仅合格未加密矢量 PDF（`vector=="svg"`、`book_source` 0<size≤128 MiB）且源页 ≤5000 进入读取：先 `page_labels_preflight` 迭代遍历 `/PageLabels` 树（深度 ≤32、节点 ≤4096、`/Nums` 对 ≤4096、间接对象 `(num,gen)` 环检测、校验 `/S` 为 `D/R/r/A/a`、`/P` 字符串、`/St` 为 `1..1,000,000`、`/Limits`、键严格递增且 ≥1 对）；畸形/环/过深/过大跳过自定义标签返回 `[]`，不影响 reader info/outline。预检通过后逐页 `pdf_page_label(ctx,pdf,index,buf,size)`（`pdf_specifics`、`fz_try` 内、512 缓冲）；结果经 UTF-8 校验、非空、trim 后 ≤128 字节、无 C0/C1 控制才采用，否则回退十进制 `index+1`；异常/空/malformed 回退十进制；全部等于默认十进制则整体 `[]`。加密/EPUB/raster/大源/缺失源直接 `[]`，不尝试密码/不新增提取/临时文件/错误码；outline 语义不变。
- 其余原生（`document_store.*`、`asset_store.*`、`mupdf_import.cpp`、`mupdf_export.cpp`、`core.cpp` 等）未改；`util.h` 仅 `kCoreVersion = "1.0.0-alpha.16"`。C ABI 仍 6 函数，无新 op/错误码/白名单/worker 方法/表/列/索引/迁移/设置键。

### 2.3 Dart 片段与库 UI（`1bd00ff`）

- `core/models.dart`：`DocumentSearchSnippet { before, match, after, text }`（`text=before+match+after`）；`DocumentSummary.snippets` 默认 `const []`，`fromJson` 严格校验缺失/null→`[]`、出现必须为列表且 ≤3 个 map、三项均字符串且 `match` 非空（否则 `FormatException`），列表不可变，`toJson` 输出；copy/元数据合并保留 snippets。
- `data/repository.dart`：同步/异步列表在 trim 查询非空时发送 `includeSnippets: true`（签名不变），畸形响应 `MeowoException('bad_core')`。
- `app/workspace_controller.dart`：`_catalogQuery`/`catalogQuery` 仅最新目录结果应用时设置；`snippetsActive = error == null && query.trim().isNotEmpty && query.trim() == catalogQuery`；打开 tab 较新元数据合并保留 snippets；陈旧/错误/加载期间保留旧卡片但 `snippetsActive=false` 隐藏陈旧片段。
- `features/library/library_screen.dart`：卡片 `ValueKey('document-snippet-${id}')`，`Text.rich` before/match/after，maxLines 2 ellipsis；match 加粗 + `tertiaryContainer/onTertiaryContainer`，普通 12 px/1.3 `onSurfaceVariant`；非激活/空/纯文本等于标题隐藏；`Semantics(searchMatchContext(text))` + `ExcludeSemantics`；网格仅 `snippetsActive` 时 `mainAxisExtent` 增加 `36*textScale+10`；360×800@200% 与横屏可读；只读可用。

### 2.4 Dart 页标签与阅读 UI（`1bd00ff`）

- `core/reader_models.dart`：`BookReaderInfo.pageLabels` 不可变默认 `const []`；`fromJson` 缺失/null→`[]`，出现须为字符串列表、长度 0 或 ==pageCount 且 ≤5000，否则 `FormatException`；`toJson` 输出 `pageLabels`；服务端始终返回该键。
- 新 `features/editor/reader_page_labels.dart`：`maxReaderPageLabels=5000`、`maxPageLabelBytes=128`、`normalizeReaderPageLabel`（拒绝不成对 UTF-16、C0/C1 控制符、trim 后空、trim 后 >128 UTF-8 字节、仅不可见字符标签（P3-2：空白/格式字符/零宽/BOM/双向控制，`_hasVisibleLabelRune`；有可见字符时保留内部空白/emoji ZWJ））、重复规范化标签全部不可用；`ReaderPageLabelIndex`（`empty`、`isEmpty`/`length`、`customLabelForSourceIndex(int?)`、`customLabelForDocumentIndex(int,List<PageSummary>)`，笔记页/缺失/非法→null）。
- `EditorController`：由 `_readerInfo` 派生缓存 `ReaderPageLabelIndex`，随 refresh/error/unavailable/dispose 清除；`customPageLabelForDocumentIndex(int)`/`pageLabelOrNumber(int)` 只读、无额外请求/写入。
- `features/editor/reader_ui.dart`：`maybeAutoLoadReaderInfo(EditorController)`（P3-1：`isDisposed`/`!isBook`/已有 info/加载中/错误则返回，否则 `loadReaderInfo()`；**不要求 `readerMode`**），由 `ReaderBottomChrome`、`ReaderScrollView` `ReaderPageTile`、`PagePickerSheet`、`BookmarksSheet` post-frame 调用；显示自定义标签于分页/滚动底栏（`readingProgressFormat(pageToken,total)`）、滚动 tile 语义、页面导航器瓦片视觉/语义、书签行、搜索分组头、目录尾部、编辑器页码指示；默认数字回退；数字跳转 1..N 与资料库卡片保持数字；无新 ARB 键。

### 2.5 导出范围（`1bd00ff`）

- `data/export_models.dart`：`PdfExportScope { all, current, custom, annotated, notes, bookmarked }`、`PdfExportPageSnapshot { id, isNotePage, annotationCount }`、`resolvePdfExportScope({scope, pages, bookmarkedPageIds, currentIndex, customIndexes, customRange})` 返回排序、去重、范围内索引（custom 字符串复用 `parsePageRange` 错误语义；不修改输入；空匹配空列表）。
- 新 `features/editor/pdf_export_scope.dart`：`showPdfExportScopeDialog` 挂载时快照页面与书签 ID；`PdfExportScopeDialog` 6 chips key `pdf-export-scope-{all,current,custom,annotated,notes,bookmarked}`（零计数禁用，custom 始终可用；新计数文案键 `exportAnnotatedPages`/`exportNotePages`/`exportBookmarkedPages`）；field/error/submit/cancel keys；空提交复用既有本地化 `exportRangeNoExportPages`/`no_pages`；不修改控制器/数据。
- `features/editor/editor_screen.dart`：`_exportPdfImpl` 快照页面+书签，0 页报错、1 页直接、>1 页打开新对话框；删除旧私有 `_PdfRangeDialog`；估算/`PdfExportJob`/取消/进度/发布/覆盖/只读不变；PDF 仍静态压平无文本层。

### 2.6 测试/ARB/审查与保留能力

- 原生测试新增 11（Workspace +5、BookReader +6），GTest **108/108、8 套件**；Dart 新增 `export_scope_test.dart` 并扩展 9 文件，Flutter **486/486、28 文件**；仅新增 4 个 en/zh ARB 键并由 `flutter gen-l10n` 生成。
- 独立只读审查无 P0/P1/P2，仅 P3 全部修复：P3-1 自动加载页标签覆盖非阅读/Annotate 模式（`maybeAutoLoadReaderInfo` 去掉 `readerMode` 条件）；P3-2 拒绝仅不可见字符标签（`_hasVisibleLabelRune`）；P3-3 资料库网格片段高度仅 `snippetsActive` 扩展；每项均有聚焦回归测试（`reader_ui_test`/`reader_controller_test`/`library_ui_progress_test` 等），另修正文档小问题。
- schema v2 不变；`reading.*`/`bookmarks.*`/`editor.recentColors`/`reader.layout` 语义不变（后两者全局键、不加入 purge 清理）；Alpha.15 滚动单页文本选择/搜索定位/文本框适应/`meowo-open` 与 Android staged 清理、Alpha.14 富 Markdown/连续滚动、Alpha.13 已存文本搜索回退/笔刷预设与最近颜色/异步附件、Alpha.12 形状/样式/多选/背景/异步资产与目录、Alpha.11 阅读工作台均保留并回归。

---

## 3. 文件地图

### 3.1 新增源文件/测试/文档

- 原生：无新增文件；修改 `packages/meowo_core/native/src/{workspace.cpp,mupdf_reader.cpp,mupdf_reader.h,book_ops.cpp,common/util.h}` 与 `tests/{workspace_test.cpp,book_reader_test.cpp}`。
- Dart：`apps/meowo/lib/features/editor/reader_page_labels.dart`、`apps/meowo/lib/features/editor/pdf_export_scope.dart`
- 测试：`apps/meowo/test/export_scope_test.dart`
- 文档：`docs/agent/plans/2026-12-21-alpha16-library-labels-export.md`（冻结契约 + 最终状态/结果/审查修复）、`docs/agent/reports/2026-12-21-alpha16-library-labels-export.md`、本文件；长期文档 `README.md`、`AGENTS.md`、`docs/agent/{README,architecture,format,protocol,ux,testing,decisions}.md` 已同步。

### 3.2 修改文件（已包含在提交）

- 原生（`12c1d5d`，7 文件 +1,584/-5）：`packages/meowo_core/native/src/{workspace.cpp,mupdf_reader.cpp,mupdf_reader.h,book_ops.cpp,common/util.h}`、`tests/{workspace_test.cpp,book_reader_test.cpp}`。
- Dart/Android/配置/测试（`1bd00ff`，32 文件 +4,176/-206）：
  - Android 核心库副本：`apps/meowo/android/app/src/main/jniLibs/arm64-v8a/libmeowo_core.so`（11,673,400 B）。
  - 应用实现：`apps/meowo/lib/app/workspace_controller.dart`、`apps/meowo/lib/core/{models.dart,reader_models.dart}`、`apps/meowo/lib/data/{export_models.dart,repository.dart}`、`apps/meowo/lib/features/editor/{editor_bars.dart,editor_controller.dart,editor_panels.dart,editor_screen.dart,pdf_export_scope.dart,reader_page_labels.dart,reader_scroll_view.dart,reader_sheets.dart,reader_ui.dart}`、`apps/meowo/lib/features/library/library_screen.dart`
  - 依赖版本：`apps/meowo/pubspec.yaml`（`version: 1.0.0-alpha.16+16`）
  - 本地化：`apps/meowo/lib/l10n/{app_en,app_zh}.arb` 各新增 4 键；`apps/meowo/lib/l10n/generated/{app_localizations,app_localizations_en,app_localizations_zh}.dart` 仅由 `flutter gen-l10n` 生成（不手改）
  - 测试：新增 `apps/meowo/test/export_scope_test.dart`；修改 `apps/meowo/test/{models,core_integration,workspace_library,library_ui_progress,reader_models,reader_controller,reader_integration,reader_ui,l10n}_test.dart`
- 文档（本轮同步）：见 §3.1。
- 产物（不在文档编辑范围；由 main 构建/更新）：`dist/meowo-1.0.0-alpha.16-linux-x64.tar.gz`、`dist/meowo-1.0.0-alpha.16-android-arm64.apk`、`dist/SHA256SUMS`、`dist/README.md`；旧 Alpha.15 tar/apk 已移除；二进制被 `.gitignore` 忽略。

### 3.3 关键参考位置

- 资料库片段：`packages/meowo_core/native/src/workspace.cpp`（`include_snippets`/`snippets_active`/片段构造）、`apps/meowo/lib/core/models.dart`（`DocumentSearchSnippet`/`DocumentSummary.snippets`）、`data/repository.dart`、`app/workspace_controller.dart`（`catalogQuery`/`snippetsActive`）、`features/library/library_screen.dart`；测试 `workspace_test.cpp`、`models_test.dart`、`core_integration_test.dart`、`workspace_library_test.dart`、`library_ui_progress_test.dart`。
- PDF 页码标签：`packages/meowo_core/native/src/mupdf_reader.{h,cpp}`（`read_pdf_page_labels`/`page_labels_preflight`/`validate_page_label_entry`）、`book_ops.cpp`（`get_book_reader_info`）、`apps/meowo/lib/core/reader_models.dart`、`features/editor/reader_page_labels.dart`、`editor_controller.dart`、`reader_ui.dart`/`reader_scroll_view.dart`/`reader_sheets.dart`/`editor_panels.dart`/`editor_bars.dart`；测试 `book_reader_test.cpp`、`reader_models_test.dart`、`reader_controller_test.dart`、`reader_integration_test.dart`、`reader_ui_test.dart`。
- 导出范围：`apps/meowo/lib/data/export_models.dart`、`features/editor/pdf_export_scope.dart`、`editor_screen.dart`（`_exportPdfImpl`）、ARB 4 键；测试 `export_scope_test.dart`。
- 既有保留：`apps/meowo/lib/data/repository.dart`（只读 worker/`_workerWriteOps`）、`features/editor/{markdown_text,reader_scroll_view,reader_text_selection}.dart`、`platform/open_temp_cleanup.dart`、`android/.../MainActivity.kt`、`packages/meowo_core/native/src/{workspace,document_store,asset_store,book_ops,mupdf_reader}.*`（除上述 Alpha.16 变更外）。
- 测试说明/覆盖：`docs/agent/testing.md` §1–§3；交付报告 §1–§4。

---

## 4. 最终验证与产物（2026-12-21，已实测）

日志：`/tmp/opencode/alpha16-verify.log`、`/tmp/opencode/alpha16-stress.log`、`/tmp/opencode/alpha16-build-linux.log`、`/tmp/opencode/alpha16-build-android.log`、`/tmp/opencode/meowo-alpha16-smoke.log`；冒烟目录 `/tmp/opencode/meowo-alpha16-smoke`。

### 4.1 门禁与测试

- `scripts/verify.sh --bench` **exit 0**：Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **108/108 tests、8 suites**（Workspace 26、DocumentStore 7、AssetStore 6、BookImport 11、BookExport 11、MupdfImport 3、MupdfExport 7、BookReader 37）；`flutter gen-l10n`；`flutter analyze` **No issues found**；Flutter **486/486 All tests passed（28 个测试文件）**（新增 `export_scope_test.dart`，扩展 models/core_integration/workspace_library/library_ui_progress/reader_models/reader_controller/reader_integration/reader_ui/l10n 测试）。
- 历史 Alpha.15 为 GTest 97/97、Flutter 442/442（27 文件）；Alpha.14 为 97/97、393/393（26 文件）；Alpha.13 为 97/97、309/309（24 文件）；Alpha.12 为 86/86、278/278（23 文件）；Alpha.11 为 83/83、218/218（实际 20 文件）；不得作为 Alpha.16 结果。

### 4.2 Release 基准（`scripts/verify.sh --bench` / `scripts/bench.sh`，Release，Linux x64）

`add_64mib_asset_ms` 116.809342；`create_500_pages_ms` 20.652863；`extract_64mib_asset_ms` 22.949896；`load_20k_strokes_ms` 176.647902；`load_empty_page_in_500_doc_ms` 0.268145；`open_500_page_doc_ms` 2.824902；`save_20k_strokes_ms` 496.493412；`save_single_element_avg_ms` 5.9370731；`rss_after_500_pages_mib` 11.984375；`rss_after_20k_strokes_mib` / `peak_rss_mib` 144.62109375 MiB（含 20k 笔迹 JSON 夹具）。

### 4.3 Release 压力（`scripts/stress_large_pdf.sh`，exit 0）

- 120 MiB 源（`source_bytes` 125,830,077）：`import_ms` 450.749348、`render_svg_ms` 213.073816、`get_page_ms` 0.23756、`export_ms` 210.684684、`exported_pages` 2、`fallback_pages` 0、`output_bytes` 3,754、`pages` 2、`peak_rss_mib` 14.34765625 MiB、`svg_bytes` 7,895、`vector` `svg`、`vector_fallback_reason` `""`、`vector_page_available` true、`vector_pages` 2。
- 329 MiB 源（`source_bytes` 344,982,461）：`import_ms` 1165.968012、`render_svg_ms` 0、`get_page_ms` 0.251163、`export_ms` 7.346929、`exported_pages` 2、`fallback_pages` 2、`output_bytes` 12,697、`pages` 2、`peak_rss_mib` 14.484375 MiB、`vector` `raster`、`vector_fallback_reason` `large_source_raster`、`vector_page_available` false、`vector_pages` 0。

### 4.4 发布产物（`dist/`，本地构建；未 push/未发布）

- 版本：`1.0.0-alpha.16+16`，core `1.0.0-alpha.16`；旧 Alpha.15 二进制已移除；`dist/SHA256SUMS` 已更新且 `sha256sum -c` 通过；`dist/README.md` 由 main 重写为 Alpha.16；二进制由 `.gitignore` 忽略，发布提交只跟踪 README+SHA。
- Linux：`dist/meowo-1.0.0-alpha.16-linux-x64.tar.gz`，**42,099,227 B**，SHA256 **`22918bbde80f63f51481e24d8d96cb21e011652ec06075e11288c5ae563b8f32`**；顶层 `meowo-1.0.0-alpha.16-linux-x64/bundle/meowo`；`scripts/build_linux_app.sh` 成功；解压到 `/tmp/opencode/meowo-alpha16-smoke` 后 `timeout 8s bundle/meowo` 退出 124（正常超时）无崩溃，日志仅 Impeller OpenGLESSDF 后端提示与无害 GTK 光标主题消息（`Unable to load  from the cursor theme`）；**非完整人工交互验收**。
- Android：`dist/meowo-1.0.0-alpha.16-android-arm64.apk`，**32,694,042 B**，SHA256 **`f2a4b72ba435274d87fe05715aa35c5914ce13a5b4c3100d5e190054f7404df3`**；包名 `app.meowo`，versionCode 16 / versionName 1.0.0-alpha.16，minSdk 31 / targetSdk 36 / compileSdk 36，仅 `arm64-v8a`；`libapp.so` 8,389,512 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,673,400 B；Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`、SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`、MD5 `85c9628a7275923d0f30d6a55b812e63`；`scripts/build_android_apk.sh --verify-only` 通过（仅静态校验；未安装运行；debug 签名内部测试，不能用于商店）。
- **未验证范围**：真实 Android arm64 设备未验证（无设备）；Alpha.16 未在模拟器运行；`dist/` arm64 APK 仅构建+静态校验；Android 7 天清理仅静态断言 + Dart 测试，Kotlin 清理未运行期验证；Linux 仅 8 秒冒烟；Alpha.11 x86_64 审计模拟器 E2E 与 Alpha.15/Alpha.14/Alpha.13/Alpha.12 历史验证仅历史（`testing.md` §5.4）；片段/页标签/导出范围与 Alpha.15 滚动选择/搜索定位/文本适应/清理真机手感、帧率、PSS 未实测。

---

## 5. 后续事项（Phase 2 backlog，保持 schema v2）

1. 真实 Android 设备验收：连接真机按 `docs/agent/testing.md` §4 执行，优先 Alpha.16 补充清单（搜索片段高亮/标题隐藏/陈旧错误隐藏/网格 200%、PDF 页标签分页+滚动/导航器/书签/搜索分组/目录/编辑器显示/Annotate 自动加载/重复与不可见与畸形树回退/数字跳转不变、导出范围 6 chips 计数/禁用/子集输出/空范围错误/只读/360@200% 横屏）及 Alpha.15 历史补充清单与更早回归；未执行项保持未验证，不用自动测试或历史模拟器结果替代。
2. 资料库片段可选增强（若负责人要求）：更多语言大小写折叠/词组匹配/高亮范围/来源页定位（需评估 catalog-only 边界与 schema/索引影响）；页码标签可选增强：更多页码样式/逻辑页码到文档页映射规则、编辑 UI 自定义标签（当前只读显示 PDF `/PageLabels`）；导出范围可选增强：更多筛选/预设/跨文档合并（需新协议与数据安全评估）。
3. 连续滚动可选增强（Alpha.15 延后）：跨页文本选择与手柄自动滚动、滚动内缩放/平移/双页横屏、连续标注/编辑（需重新设计只读/编辑契约与锚点/保存安全）、按文档布局偏好/跨标签同步、自定义主题、离屏预录/渲染压力基准；真机滚动帧率/PSS 仍需测量。
4. 富 Markdown 可选增强：WYSIWYG/可点击链接/任务交互/内嵌图片/语法高亮/LaTeX/表格网格/PDF 矢量文字（需评估 schema/安全/原生与导出语义）；`flutter_markdown` 对话框预览是否统一共享富渲染（当前保持 `softLineBreak: true` 预览差异）；自动文本框适配（Alpha.15 仅显式按钮）。
5. 清理可选增强：跨进程清理协调、保留期设置、viewer 返回即删（需处理外部 viewer 持有/Android 二次 staging/安全回收）；当前 best-effort 7 天、进程注册表保护、Android 清理运行期未测试。
6. 其他可选增强：已存文本搜索语义增强（Unicode 大小写/多语言/高亮，需评估与矢量语义差异/schema/协议影响）、大资料库/搜索延迟基准、形状填充/端点/顶点编辑、选区编组/旋转/翻转、真实设备长时间稳定性与压感/延迟/完整掌拒、覆盖率/fuzz/独立安全审计、完整 AGPL 文本与许可证包。
7. 不新开会话/模拟器；不 push、不发布；不改生成 l10n；schema v2 不变。

---

## 6. 模拟器状态与清理（未在本轮执行）

- Alpha.16 未启动/使用任何模拟器（Alpha.15/Alpha.14/Alpha.13/Alpha.12 亦未使用）；当前模拟器均停止（Alpha.11 交付后主 `emulator-5554` 与第二个 AVD `meowo-audit-b` 已停止，`adb devices` 为空，无 qemu/flutter_tester 残留；AVD `meowo-audit`、系统镜像与 `/tmp/opencode/{meowo-emulator,emulator-qa,audit-*,alpha11-avd,alpha11-qa}` 保留）。
- Alpha.11 x86_64 审计模拟器 E2E（`testing.md` §5.4，证据 `/tmp/opencode/meowo-emulator/alpha11-shots/`）仅为 Alpha.11 历史，**不是 Alpha.16 结果**。
- 如需清理按 `docs/agent/testing.md` §5.2；不要误删 `dist/`、真实构建产物或仓库文件；清理前确认无其他 AVD 使用同一镜像。Alpha.16/Alpha.15/Alpha.14/Alpha.13 日志与冒烟目录确认不再需要后可单独清理。

---

## 7. 已知限制与风险

- **验证/产物**：真实 Android 设备未验证；Alpha.16 未模拟器运行；`dist/` arm64 APK 仅构建+静态校验，未安装运行；Android 清理 Kotlin 未运行期验证；Linux 仅 8 秒冒烟；APK debug 签名内部测试不能用于商店；不 push/不发布。
- **资料库搜索片段（Alpha.16）**：仅基于 catalog `documents.search_text`（不打开页 DB/不提供来源页码/元素定位）；仅 ASCII `A`–`Z` 大小写折叠（非 ASCII 精确）、`%`/`_`/`\` 字面量、跳过标题回显、`search_text` >8 MiB 行与查询 >1024 UTF-8 字节不生成片段；原生最多 1 条/文档、总长 ≤160 Unicode 标量且 ≤640 UTF-8 字节、居中保留大小写、无 NUL、无 OCR；畸形片段响应 `bad_core`；陈旧/错误/非激活隐藏且网格高度仅 `snippetsActive` 扩展；只读可用；无真机/模拟器测量。
- **PDF 页码标签（Alpha.16）**：仅合格未加密矢量 PDF（`vector=="svg"`、`book_source` 0<size≤128 MiB）且 ≤5000 页、标签 trim 后 ≤128 UTF-8 字节；异常/空/控制/超长/重复规范化标签/仅不可见字符标签回退数字；畸形/环/过深/过大 `/PageLabels` 树跳过自定义标签 `[]` 且不影响 reader info/outline；全部默认十进制 `[]`；自动加载失败不无限重试；资料库卡片与数字跳转保持数字；不持久化/不写设置/无新 ARB 键；无真机/模拟器测量。
- **PDF 导出范围（Alpha.16）**：仅 UI 快照选择/计数（all/current/custom/annotated/notes/bookmarked；零计数禁用、custom 始终可用、空范围既有错误），旧私有 `_PdfRangeDialog` 已移除；导出管线/取消/估算/覆盖/只读与静态压平无文本层不变；无跨文档导出。
- **滚动文本选择（Alpha.15 历史交付，保留）**：仅单页锚点归属；跨页选择与手柄自动滚动延后；`textSelect` 页面矩形内拖拽选择文本不滚动，滚动需 Hand/间隙/chrome/滚动条/键盘；非锚点可见页必须预检命中文字/手柄并 pin 为当前页（同步/保存失败/页面消失回滚并恢复锚点同步；重排的锚点同步为单次去抖重试残余）；选择仅 live overlay（accent/手柄/边框不进入静态 Picture/导出）；清选择覆盖真实滚动/间隙拖动/滚轮/程序跳转/resize/工具/布局/模式/页面结构/控制器替换/dispose；只读可选可复制且零写入/无历史/无保存 batch；无真机/模拟器手感/流畅度/PSS 测量。
- **连续滚动阅读/搜索定位（Alpha.14/Alpha.15 历史交付，保留）**：仅书籍阅读模式、按宽度适配、只读呈现；无滚动内缩放/平移/双击/捏合（缩放键忽略）、无横屏双页/spread、无连续标注/编辑/绘制、无分页/无限画布滚动、无按文档独立布局/跨标签同步/自定义主题/重量级离屏预录；活动搜索命中取首个有效 quad 中心定位 25% 阅读线并 clamp，空/非法 quads（已存文本回退）回退页顶，同一活动匹配重选经 `searchNavigationGeneration` 重新定位，进入滚动时已有活动匹配初始化为页顶，其他导航仍页顶；滚动锚点去抖 120 ms/窗口 60 ms，未缓存锚点系统返回/Annotate/切回分页需等待异步提交；保存失败/未保存变更阻止进入滚动，离开失败提示并保留当前页；`reader.layout` 为全局工作区设置（`paged`/`scroll`，缺失/损坏/未知→`paged`，不在 `.meowo` 快照/不加入 purge 清理/只读不写/写失败吞掉；受通用设置 ≤4096 字节约束）；独立滚动矢量缓存 maxEntries 6 active≤5，分页仍总 3；滚动流畅度/PSS/锚点体感未在真机/模拟器测量。
- **文本框适应（Alpha.15 历史交付，保留）**：仅显式 `fitTextElementToContent`/`selection-fit-text`（单选 `TextElement`，tooltip `fitTextBox`，44×44，只读禁用）；`updateTextElementStyle` 不自动改高；`h=max(24, ceil(measured.height))` clamp 页界/无限画布界，页底附近可能为最小 24 保守修复 y；保留 x/y/w/Markdown/样式；隐藏/锁定/只读/非文本/不存在守卫与单次历史 `'text'`；仅新增 ARB 键 `fitTextBox`。
- **`meowo-open` 清理（Alpha.15 历史交付，保留）**：best-effort 7 天保留；Dart 首帧/12h 定时/resume ≥6h 节流、单次 ≤512 扫描/≤64 删除；Android `onCreate`/openFile/成功 staged 启动后机会式、单次 512/64、两阶段 NIO 不 FOLLOW_LINKS；仅真实目录/严格前缀、跳过符号链接/特殊/未知/未来/stat 失败、保留 root/doc 父目录、错误吞掉、不触碰 `meowo-assets-*`/native TempPath；进程注册表保护当前在用路径；失败提取目录保留至 7 天清理（不在 viewer 返回时删除）；跨进程/重启竞态、外部 viewer >7 天后仍打开旧文件可能失败、最终删除后微小竞态为可接受残余；Android 清理运行期未验证（Kotlin 未运行，仅静态断言 + Dart 测试）。
- **富 Markdown（Alpha.14 历史交付，保留）**：仅展示层；不支持 WYSIWYG/光标编辑、可点击链接/任务切换、Markdown 图片/嵌入资产/网络、语法高亮、LaTeX、表格网格列、PDF 矢量/可选中文字层、自动适配文本框、旋转文字；普通大段纯文本仍走旧单 TextPainter 布局；极端内联/病态输入（>100k UTF-16 单元、深度 24、6000 块、span 8192、预解析守卫、解析异常）回退旧 `plainTextFromMarkdown` 纯文本投影；解析缓存进程内有界 LRU 24（>16000 单元不缓存，非持久化）；Markdown 对话框预览 `softLineBreak: true` 为有意差异；表格退化为按行 ` | ` 扁平文本；装饰/底色仅从文字颜色 alpha 派生，不使用不透明白底；无真机/模拟器渲染性能测量；原始 Markdown/几何/schema 不变。
- **阅读工作台/书内搜索（Alpha.11–Alpha.13 历史交付，保留）**：结构化目录/实时文本层/选择/链接仍仅未加密矢量 PDF 且源 ≤128 MiB（`vector=="svg"`、`book_source` 0<size≤128 MiB）；EPUB、加密（含 owner-only）、>128 MiB PDF 走 PNG 并返回不可用 `reason`/`vector_unavailable`（不尝试密码）。Alpha.13 已存文本搜索回退仅扫描导入时保存的非笔记源页 `text_content`（≤256 KiB/页，NULL/非法 UTF-8 清理截断），仅 ASCII A–Z 大小写折叠、Unicode 空白/控制符折叠单空格、字面量 KMP 页内不重叠；`quads: []` 无坐标/页内高亮，不跨页，不搜笔记页/正文/标题/作者/附件名/批注/注释/表单，无正则/通配/OCR；无存储文本返回 `vector_unavailable`（`Book has no stored searchable text`）；矢量合格源打开/渲染失败保持原错误不静默回退；取消不返回部分命中。**无 OCR**（扫描/图片页无文本层/搜索命中/选择）；外部 URL 只显示/复制不自动打开；Page Text 仅显示导入存储的 `text_content`（可能为空；含 raster/EPUB 导入提取文本，非 OCR/实时文本层）；资料库搜索仍包含导入提取文本。
- **笔刷预设/最近颜色（Alpha.13 历史交付，保留）**：固定内置 4 项（无自定义预设编辑）；应用预设只更新当前笔/荧光笔槽位 color/width，不切工具/shapeKind、不改压力曲线/透明度/历史/保存状态、不写最近颜色；`editor.recentColors` 为工作区全局设置（≤8 个不透明色/≤256 B 紧凑 JSON v1），损坏宽容清空、只读不写、设置失败吞掉且不影响绘制/保存/历史/通知，非不透明色不记录/不持久化，不实时跨标签同步，不加入 purge 清理，不在 `.meowo` 快照；对话框按工具仅显示相应预设（笔/荧光笔），不新增可见 `pt` 文本（宽度在语义 value）。
- **异步附件/面板（Alpha.13 历史交付，保留）**：`listAssetsAsync` 只读 worker 允许（不在 `_workerWriteOps`），`deleteAssetAsync`/`delete_asset` 在 `_workerWriteOps` 只读仓库前置拒绝、原生仍校验；同步 API 保留；畸形响应 `bad_core`；附件面板加载/错误/重试保留旧行、`save_failed` 阻止读取陈旧元数据、删除确认/复核/flush/竞态错误本地化、busy/opening 禁用与进度；`openAsset` 临时目录清理限制见上。
- **形状/样式/多选/背景（Alpha.12 历史交付，保留）**：形状是普通折线 `StrokeElement`，无填充、无端点/手柄/顶点编辑、无虚线/阴影，箭头靠 retraced 折线；画布最小拖拽长度随缩放自适应且切页按页面身份取消；文本字号控制器 clamp `4..200`、UI 滑杆 `8..72`，行高 `1..3`、透明度控制器与 UI 均 `0..1`（UI 百分比滑杆 20 档）；正文样式不支持 book 源页与 infinite（`body_no_book_source`）；book 源页背景不可改（`book_source_immutable`），仅笔记页可改；additive 套索并集（仅点选切换成员）；对齐 ≥2、分布 ≥3、z-order 仅所属图层内；无跨页多选/编组。
- **数据/兼容**：`.meowo` 与 workspace 仍 schema v2，无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/设置键；`reading.*`/`bookmarks.*`/`editor.recentColors`/`reader.layout` 仅 workspace settings，不在 `.meowo` 快照；`reading.*`/`bookmarks.*` purge 后 best-effort 清理、trash/restore 保留；`editor.recentColors`/`reader.layout` 不加入 purge 清理；损坏设置宽容处理；旧 Alpha 工作区自动归档不迁移；Alpha.16 片段/页标签/导出范围不落盘/不写设置。
- **异步/缓存/只读**：`extractAssetAsync` 复用只读 `extract_asset` worker（只读允许，同步 `extractAsset` 保留）；缩略图按页失效仅 dispose 全清；原生 `asset_corrupt` 提取正/负路径由原生 GTest 覆盖，Dart 集成覆盖缺失/目录/符号链接目标/只读提取，未单独在 Dart 构造损坏 BLOB；只读 worker 回退在只读目录/文件带 `-wal/-shm` 旁文件时仍可能 `workspace_unavailable`（不丢 WAL 帧、不触碰 sidecar）；widget 测试用 `SyncCatalogRepository` 同步目录读取，生产异步路径由 repository/workspace 测试覆盖；高亮 source-over 仅在 Alpha.10 模拟器历史复测，真机未复测；核心部分警告/回退原因仍有兼容/历史字符串（已映射已知模式）；`test_helpers.dart` 注入 no-op `openTempSweep`，真实清理由 `open_temp_cleanup_test.dart` 和主应用路径覆盖。
- **其他**：Markdown 预览对话框仍使用 `flutter_markdown`（`softLineBreak: true`），画布/导出/样式预览用 Alpha.14 共享富绘制；基础掌拒仅活动笔/鼠标忽略 touch；无覆盖率/fuzz/独立安全审计；未包含完整 AGPL-3.0 文本/最终依赖许可证包；未做完整 TalkBack/键盘审计。
- 详见 `docs/agent/README.md`、`docs/agent/reports/2026-12-21-alpha16-library-labels-export.md` 与历史 `docs/agent/reports/2026-12-20-alpha15-scroll-polish.md`、`2026-12-20-alpha14-rich-reader.md`、`2026-12-20-alpha13-search-polish.md`、`2026-12-20-alpha12-study-pro.md`、`2026-12-19-alpha11-reading-studio.md`。

---

## 8. 新窗口/接手开始清单

1. `git status --short`、`git branch --show-current`（`feat/alpha11-reading-studio`）、`git log --oneline -8`（应见 `1bd00ff`、`12c1d5d`、`9e5c794`、`9e74fb6`、`e5f546f`、`f6af1f8`、`80c48bb` 及后续 docs/release 提交）；不修改旧 hash/历史记录。
2. 检查 README.md、AGENTS.md、docs/agent 下 Alpha.16 状态/计数/产物/提交一致，且无未填的 Alpha.16 占位符或旧版本当前状态残留。
3. 阅读 `README.md`、`AGENTS.md`、本文件、`docs/agent/reports/2026-12-21-alpha16-library-labels-export.md`、`docs/agent/plans/2026-12-21-alpha16-library-labels-export.md`、`docs/agent/testing.md` §1–§6。
4. 不把 Alpha.15/Alpha.14/Alpha.13/Alpha.12/Alpha.11/Alpha.10 历史数字、模拟器 E2E、旧 dist 哈希当作 Alpha.16 结果；不 push/不发布；不新开窗口/模拟器；不改生成 l10n；schema v2 不变；真实 Android 设备/Alpha.16 模拟器与 Linux 完整交互验收、Android 清理运行期仍待负责人执行。
