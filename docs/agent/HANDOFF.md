# HANDOFF · Alpha.15 Scroll Text Selection, Search Focus, Cleanup & Text Fit（交付/接手入口）

- 更新日期：2026-12-20
- 分支：`feat/alpha11-reading-studio`（基线 Alpha.14 `80c48bb`；Alpha.14 链 `62c6b49` core / `1032985` app / `fc4c628` docs / `80c48bb` release；本地提交，未 push、未发布）
- 工作目录：`/home/mide/local_playground/Meowo`
- 当前版本：**`1.0.0-alpha.15+15`**（核心 `1.0.0-alpha.15`）
- 代码提交：`f6af1f8`（core：`bump core version to Alpha.15`，仅 `src/common/util.h` 版本字符串）、`e5f546f`（app：`add scroll text selection, search focus, cleanup and text fit for Alpha.15`，26 文件 +6,495/-122）；docs/release 为随后分支 HEAD 本地提交（未 push、不发布）
- 交付状态：**Alpha.15 Delivered / Verified**。`scripts/verify.sh --bench` exit 0：Android bridge 静态校验与脚本 `bash -n` 通过（含新增 staged 清理静态断言）；C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **97/97（8 套件）**（Alpha.15 未改原生功能代码/测试，仅核心版本字符串升级）；`flutter gen-l10n`；`flutter analyze` **No issues found**；Flutter **442/442 All tests passed（27 个测试文件，新增 `open_temp_cleanup_test.dart` 并扩展 reader/study/l10n/performance_foundation 测试）**；Release 基准与压力复测 exit 0；Linux/Android release 构建成功，Android APK `--verify-only` 静态校验通过；`dist/` 已覆盖为 Alpha.15（旧 Alpha.14 二进制已移除，`SHA256SUMS` 更新且 `sha256sum -c` 通过，`dist/README.md` 由 main 重写；二进制被 `.gitignore` 忽略，发布提交只跟踪 `dist/README.md` 与 `dist/SHA256SUMS`）。
- **Alpha.15 未在模拟器或真实 Android 设备运行**；真实 Android 设备未验证（无设备）；`dist/` arm64 APK 仅构建 + 静态校验，未安装运行；Android 7 天临时清理仅静态断言 + Dart 侧测试，Kotlin 清理未运行期验证。Alpha.14/Alpha.13/Alpha.12 亦未在模拟器/真机运行；Alpha.11 x86_64 审计模拟器 E2E（`testing.md` §5.4）仅为历史证据，不覆盖 Alpha.15。不 push、不发布；本轮未创建会话/模拟器。

---

## 1. 接手前必读

1. `AGENTS.md`（规则、架构速记、测试约定、限制）
2. `README.md`（当前 Alpha.15 最终状态、功能、命令与限制）
3. `docs/agent/README.md`（文档索引/当前状态）
4. `docs/agent/plans/2026-12-20-alpha15-scroll-polish.md`（冻结契约 + 最终执行/偏差与审查修复记录）
5. `docs/agent/reports/2026-12-20-alpha15-scroll-polish.md`（Alpha.15 交付报告：内容、最终验证/基准/压力/产物、审查修复、偏差与限制）
6. 本文件（契约、文件地图、最终验证/产物、后续事项）
7. `docs/agent/architecture.md`、`format.md`、`protocol.md`、`ux.md`、`testing.md`、`decisions.md`（D-049；D-048 已历史化）
8. 历史参考：`docs/agent/reports/2026-12-20-alpha14-rich-reader.md`（Alpha.14 历史，不是当前状态）、`docs/agent/reports/2026-12-20-alpha13-search-polish.md`（Alpha.13 历史）、`docs/agent/reports/2026-12-20-alpha12-study-pro.md`（Alpha.12 历史）、`docs/agent/reports/2026-12-19-alpha11-reading-studio.md`（Alpha.11 历史）

---

## 2. Alpha.15 交付契约与实现摘要

### 2.1 目标与约束

在保持 **schema v2 严格不变**（无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/文档字段/设置键）与**无新增原生功能 op/C ABI 函数/错误码/白名单项/worker 方法**的前提下（核心仅版本字符串 `1.0.0-alpha.15`）：
1. 连续滚动阅读中支持单页文本选择/复制并保持滚动布局（共享命中助手、非锚点页预检/锚点提交、只读零写入；跨页/手柄自动滚动延后）；
2. 滚动布局中活动搜索命中按首个有效 quad 中心精确定位到 25% 阅读线，空/非法 quads（含已存文本回退）回退页顶，同一活动匹配重选也重新定位；
3. `meowo-open`（Dart）与 Android `staged-<uuid>`（MainActivity）有界 7 天 best-effort 自动清理，进程注册表保护当前在用路径、跳过符号链接/特殊项、不删除 root/doc 父目录；
4. 文本框显式适应内容（共享富测量 `measureMarkdownText`、选择栏 `selection-fit-text` 按钮、唯一新 ARB 键 `fitTextBox`），不自动在样式更新中改高。
全部功能已落地、独立审查修复、测试并随 `f6af1f8`/`e5f546f` 本地提交；docs/release 为随后本地提交，未 push/未发布。

### 2.2 工作流 A：滚动内单页文本选择/复制（`e5f546f`）

- **共享命中助手**：新增纯 `apps/meowo/lib/features/editor/reader_text_selection.dart`：`ReaderTextGlyph`、`flattenReaderTextLines`、`readerTextHitTolerance`（`max(6, line.fontSize*0.8)`）、`hitTestReaderTextGlyphs`（归一化边界距离最小优先、中心距离 tie-break、非有限/非正容差跳过）、`hitTestReaderTextLines`；分页与滚动共用，分页行为/签名不变。
- **控制器**：`setTool` 在书籍阅读模式滚动布局中仅允许 `hand`/`textSelect`（不切回分页、不写 `reader.layout`，其他工具忽略）；`Select Text`/`T` 保持滚动并激活 `textSelect`（已激活早退保留现有选择）。新增 `readerTextLinesForDocumentPage(int)`（缓存文本行、LRU 提升、非书/越界/笔记页/无效 sourceIndex/不可用→空）与 `ensureReaderTextLinesForPageIndex(int)`（单源页一次加载/并发去重/复用当前在途批次/失败与不可用集合/generation/dispose 守卫/只读允许，`vector_unavailable` 清选择并标不可用）；布局切换双向/离开阅读/页面导航或结构变更/不可用/dispose 清选择；滚动中无选择保持零通知/零保存。
- **`ReaderPageTile`/`ReaderScrollView`**：`textSelect` 下仅 page box 包装指针监听（间隙/chrome/滚动条/手型滚动/链接不受影响），指针坐标 `local/scale`；按下先命中手柄（`16/scale`，仅当前/选择页），否则准备文本行后 `beginTextSelection`；拖过 `2/scale` 或拖手柄 `extendTextSelection`，未拖抬起 `selectWordAt`，取消清理本次手势/保留既有；支持反向/多行/越界/pointer cancel。非锚点可见页先异步预检（generation/指针 id/挂载/控制器/页面 id 守卫）命中文字/手柄才 pin 该页：取消 `_anchorTimer`、确保模型、`_pinnedAnchorIndex/_anchorIndex/_lastAnchorPageId/noteReaderScrollAnchor`、`_syncingFromScroll` 下 `syncReaderScrollPage` 验证成功/页 id、强制窗口报告，再 `beginTextSelection`（空白未命中不改进度仅清旧选择；同步/保存失败/页面消失回滚并恢复锚点同步/避免陈旧选择；非锚点失败清旧选择）。选择仅绘于 `_ReaderOverlayPainter`（accent `0xFF275D8C` alpha .26、手柄半径 `6.5/scale`、边框 `1.3/scale`，仅 anchor 页），绝不进入静态 `ui.Picture`/导出；真实滚动/间隙拖动/滚轮/`scrollBy`/`scrollToPage`/pending 跳转/resize/工具/布局/模式/页面结构/控制器替换/dispose 清选择并复位手势；只读可选/可复制且零写入/无历史/无保存 batch。**跨页选择与手柄自动滚动明确延后**。
- **审查修复闭环**：pointer-down 取消 pending `_anchorTimer`；当前页/手柄选择直接 pin 字段不滚动/不同步；空白/失败/取消/工具/回滚恢复 pending 锚点同步；选择消失时复位活动手势；同指针 pending 预检期间再点击重置旧手势/新一代；控制器清选择时指针按下复位手势；非锚点失败清既有选择且回滚重排锚点同步；重排的锚点同步为单次去抖重试残余。

### 2.3 工作流 B：滚动布局活动搜索命中精确滚动（`e5f546f`）

- `ReaderScrollViewState._onControllerChanged` 观察 `bookSearchResult` 身份、`activeSearchMatchIndex` 与新增单调 `EditorController.searchNavigationGeneration`（仅成功 `goToSearchMatch` 含同活动索引/单结果 `nextSearchMatch` 回绕递增；无效/清空不递增），合并 pending 控制器页跳转。
- `readerSearchMatchPagePoint(BookSearchMatch)`：取首个有效有限非零尺寸 quad 的 `bounds.center`，否则 null；有效点用新纯 `ReaderScrollMetrics.offsetForPagePointAtReadingLine(pageIndex, point, viewportHeight, lineFraction=0.25)`（有限/clamp `maxScrollExtent`）定位到 25% 阅读线，空/非法 quads（已存文本回退）回退页顶。清选择后 `jumpTo` 不带动画；同页/跨页重复选择同一活动匹配也重新定位；普通页面/目录/书签/页面导航/链接仍页顶；进入滚动时已有活动匹配仅初始化页顶（不自动跳转）；离开滚动/布局切换/清空搜索/手动滚动/dispose 清除 pending 目标；只读零写入、不重录静态 Picture、无保存 batch；无新 l10n/native/schema/settings。

### 2.4 工作流 C：`meowo-open` 有界 7 天自动清理（`e5f546f`）

- **Dart**：新增纯 `dart:io` `apps/meowo/lib/platform/open_temp_cleanup.dart`：常量 `openTempDirectoryName='meowo-open'`、`openTempRetention=7 days`、`openTempSweepInterval=12h`、`openTempResumeInterval=6h`、`openTempMaxEntries=512`、`openTempMaxDeletions=64`；`OpenTempRegistry`/`protectOpenTempPath`/`OpenTempRegistry.instance`（规范化绝对路径重叠保护，检查/删除前复核活注册表）、`normalizeOpenTempPath`、`sweepOpenTemp({tempRoot, now, minAge, maxEntries, maxDeletions, protectedPaths, registry})` 返回 `OpenTempCleanupReport{scannedEntries, deletedLeaves, protectedLeaves, skippedLeaves}`；只遍历 `root -> 安全 doc 组件 [A-Za-z0-9_-]{1,128} -> 严格 UUID 叶真实目录`，不跟随符号链接、跳过特殊/未知/未来/stat 失败项，仅删除早于 minAge 且整树仅普通文件/真实目录的叶，保留 root/doc 父目录，错误吞掉，不触碰 `meowo-assets-*`/native TempPath。
- **生命周期/集成**：`MeowoApp`/`MeowoShell` post-frame 首帧触发、`Timer.periodic(12h)`、resume 节流 ≥6h、single-flight、错误吞掉并复位、dispose 取消不 setState；`MeowoApp.openTempSweep`/`openTempClock` 与 `MeowoApp.debugDefaultOpenTempSweep` 为测试 seam，`test_helpers.dart` 注入 no-op 防 widget 测试触碰真实 host temp；`EditorController.openAsset` 在创建/提取叶目录前 `protectOpenTempPath(dir.path)`；失败提取目录仍保留（不即时删除，由 7 天清理回收）。
- **Android `MainActivity.kt`**：`OPEN_DIR_NAME` 不变；新增 `STAGED_DIR_PREFIX="staged-"`、`STAGED_RETENTION_MS=7 days`、`MAX_CLEANUP_ENTRIES=512`、`MAX_CLEANUP_DELETIONS=64`、严格 `STAGED_DIR_REGEX`、进程生命周期 `openedStagedPaths`；`scheduleStagedCleanup()` 在既有 `ioExecutor` 执行（`onCreate`、`openFile`、成功 staged 启动后机会式），canonical `cacheDir/meowo-open` 真实非符号链接且在 `cacheDir` 内、仅直接子项匹配 `staged-<uuid>` 真实非符号链接目录、>7 天、跳过未来/stat 失败/符号链接/特殊/未知/`openedStagedPaths`；两阶段 NIO `Files.walkFileTree` 不 `FOLLOW_LINKS` 检查+删除、不删除 root、单次有界、捕获 `RejectedExecutionException`/中断/异常；staged 路径复制前注册、仅创建/启动失败且 `deleteStagedDirSafely` 成功删除后移除、成功启动保留；`cleanupStagedDirOnFailure` 复用 `deleteStagedDirSafely`（不用递归删除）；不改 manifest/FileProvider/`file_paths.xml`/MethodChannel 方法/签名/URI 逻辑；`scripts/check_android_bridge.py` 新增静态断言覆盖前缀/7 天/未来跳过/canonical containment/符号链接与特殊项防护/root 保留/不 FOLLOW_LINKS/复制前注册/有界/`onCreate` 调度/禁递归与 root 删除/`Files.delete` 白名单/失败清理。残余：best-effort FS 竞态、跨进程/重启竞态、外部 viewer >7 天仍打开旧文件可能失败、最终删除后微小竞态；**Android 清理运行期未执行**（仅静态校验 + Dart 测试，Kotlin 未运行期验证）。

### 2.5 工作流 D：文本框显式适应内容（`e5f546f`）

- `EditorController.fitTextElementToContent(String id)`：写守卫/页存在/寻找元素且为 `TextElement`；隐藏/锁定层通知并拒绝；共享 `measureMarkdownText` 以当前 markdown/宽度/fontSize/lineHeight/color/align/opacity 测量，设 `h=max(24, ceil(measured.height))` 并 clamp 页面/无限画布边界，保留 x/y/w/markdown/样式并修复几何；单次历史 label `'text'`（`_applyPageChange`），无变化 false；`updateTextElementStyle` **不**自动改高度（既有行为/测试回归保留）；目标在页底附近可能为最小 24 保守修复 y。
- UI：`editor_bars.dart` `EditorScreenActions.onFitTextSelection`，选择栏单选 `TextElement` 时显示 key `selection-fit-text` 图标按钮（44×44，tooltip `fitTextBox`，可编辑才能按、只读禁用，位于横向滚动选择栏）；`editor_screen.dart` `_fitSelectionTextToContent` 复核 mounted/disposed/readOnly/页面与选中元素为当前页 `TextElement` 后调用；en/zh ARB 唯一新增键 `fitTextBox`（`Fit text box`/`适应文本框`），仅由 `flutter gen-l10n` 生成（不手改）。

### 2.6 测试/协议/数据与保留能力

- C++ 原生功能未改（`f6af1f8` 仅 `kCoreVersion = "1.0.0-alpha.15"`）：无新 op/请求字段/响应字段/错误码/白名单项/worker 方法/C ABI 变化；GTest 仍 **97/97、8 套件**（Workspace 21/DocumentStore 7/AssetStore 6/BookImport 11/BookExport 11/MupdfImport 3/MupdfExport 7/BookReader 31）。
- Dart：新增 `open_temp_cleanup_test.dart`（清理/保护/符号链接/失败/上限/生命周期/边界），扩展 `reader_controller_test.dart`、`reader_integration_test.dart`、`reader_scroll_test.dart`、`reader_ui_test.dart`、`study_controller_test.dart`、`study_ui_test.dart`、`l10n_test.dart`、`performance_foundation_test.dart`；Flutter **442/442（27 文件）**。
- 保留 Alpha.14 富 Markdown/连续滚动、Alpha.13 已存文本搜索回退/笔刷预设与最近颜色/异步附件、Alpha.12 形状/样式/多选/背景/异步资产与目录、Alpha.11 阅读工作台。schema v2 不变；`reading.*`/`bookmarks.*`/`editor.recentColors`/`reader.layout` 仅工作区 settings、不在 `.meowo` 快照（后两者全局键、不加入 purge 清理）；无新设置键/原生错误/ABI 风险。

---

## 3. 文件地图

### 3.1 新增源文件/测试/文档

- Dart：`apps/meowo/lib/features/editor/reader_text_selection.dart`、`apps/meowo/lib/platform/open_temp_cleanup.dart`
- 测试：`apps/meowo/test/open_temp_cleanup_test.dart`
- 文档：`docs/agent/plans/2026-12-20-alpha15-scroll-polish.md`（已由规划稿更新为 Completed/Delivered）、`docs/agent/reports/2026-12-20-alpha15-scroll-polish.md`、本文件；长期文档 `README.md`、`AGENTS.md`、`docs/agent/{README,architecture,format,protocol,ux,testing,decisions}.md` 已同步

### 3.2 修改文件（已包含在提交）

- 原生（`f6af1f8`）：`packages/meowo_core/native/src/common/util.h`（`kCoreVersion = "1.0.0-alpha.15"`，1 文件）
- Dart/Android/配置/测试（`e5f546f`，26 文件 +6,495/-122）：
  - Android 原生应用层：`apps/meowo/android/app/src/main/kotlin/app/meowo/MainActivity.kt`（staged 清理/进程保护/生命周期调度，不改桥接方法签名/manifest/FileProvider）；`apps/meowo/android/app/src/main/jniLibs/arm64-v8a/libmeowo_core.so`（核心版本重建，大小仍 11,661,000 B）
  - 应用实现：`apps/meowo/lib/app/meowo_app.dart`、`apps/meowo/lib/features/editor/{editor_bars,editor_controller,editor_screen,reader_scroll_view,reader_text_selection}.dart`、`apps/meowo/lib/platform/open_temp_cleanup.dart`
  - 依赖版本：`apps/meowo/pubspec.yaml`（`version: 1.0.0-alpha.15+15`）
  - 本地化：`apps/meowo/lib/l10n/{app_en,app_zh}.arb` 各新增 1 键 `fitTextBox`；`apps/meowo/lib/l10n/generated/{app_localizations,app_localizations_en,app_localizations_zh}.dart` 仅由 `flutter gen-l10n` 生成（不手改）
  - 脚本：`scripts/check_android_bridge.py`（staged 清理静态断言）
  - 测试：`apps/meowo/test/{open_temp_cleanup,reader_controller,reader_integration,reader_scroll,reader_ui,study_controller,study_ui,l10n,performance_foundation}_test.dart`、`apps/meowo/test/test_helpers.dart`
- 文档（本轮同步）：见 §3.1
- 产物（不在文档编辑范围；已由 main 真实构建并更新）：`dist/meowo-1.0.0-alpha.15-linux-x64.tar.gz`、`dist/meowo-1.0.0-alpha.15-android-arm64.apk`、`dist/SHA256SUMS`、`dist/README.md`；旧 Alpha.14 tar/apk 已移除；二进制被 `.gitignore` 忽略。

### 3.3 关键参考位置

- 滚动选择/搜索定位：`apps/meowo/lib/features/editor/reader_text_selection.dart`（命中助手）；`reader_scroll_view.dart`（`offsetForPagePointAtReadingLine`/`readerSearchMatchPagePoint`、`ReaderScrollViewState` 选择手势/非锚点预检/pin/搜索观察/`_ReaderOverlayPainter`）；`editor_controller.dart`（`setTool` 滚动守卫、`readerTextLinesForDocumentPage`、`ensureReaderTextLinesForPageIndex`、`searchNavigationGeneration`、`fitTextElementToContent`）；测试 `reader_scroll_test.dart`、`reader_controller_test.dart`、`reader_ui_test.dart`、`reader_integration_test.dart`、`performance_foundation_test.dart`。
- 清理：`apps/meowo/lib/platform/open_temp_cleanup.dart`（常量/注册表/规范化/遍历/报告）、`apps/meowo/lib/app/meowo_app.dart`（`MeowoApp`/`MeowoShell` 触发/single-flight/节流/dispose/seam）、`apps/meowo/lib/features/editor/editor_controller.dart`（`openAsset` 注册保护）、`apps/meowo/android/app/src/main/kotlin/app/meowo/MainActivity.kt`（`scheduleStagedCleanup`/`cleanupStaleStagedDirs`/`deleteStagedDirSafely`/`openedStagedPaths`）、`scripts/check_android_bridge.py`（`check_open_temp_cleanup_invariants`）、测试 `open_temp_cleanup_test.dart`、`test_helpers.dart`。
- 文本框适应：`apps/meowo/lib/features/editor/editor_controller.dart`（`fitTextElementToContent`）、`editor_bars.dart`（`selection-fit-text`）、`editor_screen.dart`（`_fitSelectionTextToContent`）、`markdown_text.dart`（`measureMarkdownText`）、ARB/generated、测试 `study_controller_test.dart`、`study_ui_test.dart`、`l10n_test.dart`。
- 既有只读/worker/引擎保留：`apps/meowo/lib/data/repository.dart`、`apps/meowo/lib/features/editor/{asset_cache,book_vector,page_thumbnail_cache}.dart`、`packages/meowo_core/native/src/{workspace,book_ops,mupdf_reader}.*`（Alpha.15 未改）。
- 测试说明/覆盖：`docs/agent/testing.md` §1–§3；交付报告 §1–§4。

---

## 4. 最终验证与产物（2026-12-20，已实测）

日志：`/tmp/opencode/alpha15-verify.log`、`/tmp/opencode/alpha15-stress.log`、`/tmp/opencode/alpha15-build-linux.log`、`/tmp/opencode/alpha15-build-android.log`、`/tmp/opencode/meowo-alpha15-smoke.log`；冒烟目录 `/tmp/opencode/meowo-alpha15-smoke`。

### 4.1 门禁与测试

- `scripts/verify.sh --bench` **exit 0**：Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **97/97 tests、8 suites**（Workspace 21、DocumentStore 7、AssetStore 6、BookImport 11、BookExport 11、MupdfImport 3、MupdfExport 7、BookReader 31）；`flutter gen-l10n`；`flutter analyze` **No issues found**；Flutter **442/442 All tests passed（27 个测试文件）**（新增 `open_temp_cleanup_test.dart`，扩展 `reader_controller_test`、`reader_integration_test`、`reader_scroll_test`、`reader_ui_test`、`study_controller_test`、`study_ui_test`、`l10n_test`、`performance_foundation_test`）。
- 历史 Alpha.14 为 GTest 97/97、Flutter 393/393（26 文件）；Alpha.13 为 GTest 97/97、Flutter 309/309（24 文件）；Alpha.12 为 GTest 86/86、Flutter 278/278（23 文件）；Alpha.11 为 GTest 83/83、Flutter 218/218（实际 20 个测试文件；旧 21 文件记录为历史误差）；不得作为 Alpha.15 结果。

### 4.2 Release 基准（`scripts/verify.sh --bench` / `scripts/bench.sh`，Release，Linux x64）

`create_500_pages_ms` 20.551986；`open_500_page_doc_ms` 2.767018；`load_empty_page_in_500_doc_ms` 0.27532；`save_20k_strokes_ms` 498.921385；`load_20k_strokes_ms` 175.572861；`save_single_element_avg_ms` 5.54751804；`add_64mib_asset_ms` 115.102358；`extract_64mib_asset_ms` 22.990748；`rss_after_500_pages_mib` 11.859375；`rss_after_20k_strokes_mib` / `peak_rss_mib` 144.49609375 MiB（含测试 JSON 夹具）。

### 4.3 Release 压力（`scripts/stress_large_pdf.sh`，exit 0）

- 120 MiB 源（`source_bytes` 125,830,077）：`import_ms` 456.848561、`render_svg_ms` 221.998949、`get_page_ms` 0.24324、`export_ms` 227.075557、`exported_pages` 2、`fallback_pages` 0、`output_bytes` 3,754、`pages` 2、`peak_rss_mib` 14.13671875、`svg_bytes` 7,895、`vector` `svg`、`vector_fallback_reason` `""`、`vector_page_available` true、`vector_pages` 2。
- 329 MiB 源（`source_bytes` 344,982,461）：`import_ms` 1168.459449、`render_svg_ms` 0、`get_page_ms` 0.258763、`export_ms` 7.816466、`exported_pages` 2、`fallback_pages` 2、`output_bytes` 12,697、`pages` 2、`peak_rss_mib` 14.31640625、`vector` `raster`、`vector_fallback_reason` `large_source_raster`、`vector_page_available` false、`vector_pages` 0。

### 4.4 发布产物（`dist/`，本地构建；未 push/未发布）

- 版本：`1.0.0-alpha.15+15`，core `1.0.0-alpha.15`；旧 Alpha.14 tar/apk 已移除；`dist/SHA256SUMS` 已更新且 `sha256sum -c` 通过；`dist/README.md` 由 main 重写为 Alpha.15；二进制由 `.gitignore` 忽略，发布提交只跟踪 README+SHA。
- Linux：`dist/meowo-1.0.0-alpha.15-linux-x64.tar.gz`，**42,075,501 B**，SHA256 **`9ed4913236af8899c794251eeb206f80fd45bdfce583f28937dba0ab6ff3ee73`**；顶层 `meowo-1.0.0-alpha.15-linux-x64/bundle/meowo`；`scripts/build_linux_app.sh` 成功；解压到 `/tmp/opencode/meowo-alpha15-smoke` 后 `timeout 8s bundle/meowo` 退出 124（正常超时）无崩溃，日志仅 Impeller OpenGLESSDF 后端提示与无害 GTK 光标主题消息（`Unable to load  from the cursor theme`）；**非完整人工交互验收**。
- Android：`dist/meowo-1.0.0-alpha.15-android-arm64.apk`，**32,681,646 B**，SHA256 **`b67b3c9c2fc0a91211358be9de48562e23e79e49e5fc71e647e2eb233f2d3279`**；包名 `app.meowo`，versionCode 15 / versionName 1.0.0-alpha.15，minSdk 31 / targetSdk 36 / compileSdk 36，仅 `arm64-v8a`；`libapp.so` 8,389,512 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,661,000 B；Android Debug 证书 DN `C=US,O=Android,CN=Android Debug`，SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`、SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`；`scripts/build_android_apk.sh --verify-only` 通过（仅静态校验；未安装运行；debug 签名内部测试，不能用于商店）。
- **未验证范围**：真实 Android arm64 设备未验证（无设备）；Alpha.15 未在模拟器运行；`dist/` arm64 APK 仅构建+静态校验；Android 7 天清理仅静态断言 + Dart 测试，Kotlin 清理未运行期验证；Linux 仅 8 秒冒烟；Alpha.11 x86_64 审计模拟器 E2E 与 Alpha.14/Alpha.13/Alpha.12 历史验证仅历史（`testing.md` §5.4）；滚动选择/搜索定位/文本适应/清理的真机手感、帧率、PSS 未实测。

---

## 5. 后续事项（Phase 2 backlog，保持 schema v2）

1. 真实 Android 设备验收：连接真机按 `docs/agent/testing.md` §4 执行，优先 Alpha.15 补充清单（滚动单页文本选择/拖拽/手柄/复制/只读、非锚点页 pin 与空白 miss、滚动/间隙/chrome/滚动条/键盘清除与滚动方式、搜索命中 25% 阅读线定位/已存文本回退页顶/同匹配重选/其他导航页顶、`selection-fit-text` 按钮/只读禁用/撤销/200% 与横屏、`meowo-open` Dart 清理 7 天与保护/Android `staged-*` 清理静态行为观察）及 Alpha.14 历史补充清单（富 Markdown/连续滚动）、Alpha.13/Alpha.12/Alpha.11/Alpha.10 回归；未执行项保持未验证，不用自动测试或历史模拟器结果替代。
2. 连续滚动可选增强（若负责人要求）：跨页文本选择与手柄自动滚动、滚动内缩放/平移/双页横屏、连续标注/编辑（需重新设计只读/编辑契约与锚点/保存安全）、按文档布局偏好/跨标签同步、自定义主题、离屏预录/渲染压力基准；真机滚动帧率/PSS 仍需测量。搜索定位可选增强（页内高亮/更多导航语义需评估）。
3. 富 Markdown 可选增强（若负责人要求）：WYSIWYG/可点击链接/任务交互/内嵌图片/语法高亮/LaTeX/表格网格/PDF 矢量文字（需评估 schema/安全/原生与导出语义）；`flutter_markdown` 对话框预览是否统一共享富渲染（当前保持 `softLineBreak: true` 预览差异）；Alpha.15 仅显式适应文本框，无自动适配。
4. 清理可选增强：跨进程清理协调、保留期设置、viewer 返回即删（需处理外部 viewer 持有/Android 二次 staging/安全回收）；当前 best-effort 7 天、进程注册表保护、Android 清理运行期未测试。
5. 其他可选增强：已存文本搜索语义增强（Unicode 大小写/多语言/高亮，需评估与矢量语义差异/schema/协议影响）、大资料库/搜索延迟基准、形状填充/端点/顶点编辑、选区编组/旋转/翻转、真实设备长时间稳定性与压感/延迟/完整掌拒、覆盖率/fuzz/独立安全审计、完整 AGPL 文本与许可证包。
6. 不新开会话/模拟器；不 push、不发布；不改生成 l10n；schema v2 不变。

---

## 6. 模拟器状态与清理（未在本轮执行）

- Alpha.15 未启动/使用任何模拟器（Alpha.14/Alpha.13/Alpha.12 亦未使用）；当前模拟器均停止（Alpha.11 交付后主 `emulator-5554` 与第二个 AVD `meowo-audit-b` 已停止，`adb devices` 为空，无 qemu/flutter_tester 残留；AVD `meowo-audit`、系统镜像与 `/tmp/opencode/{meowo-emulator,emulator-qa,audit-*,alpha11-avd,alpha11-qa}` 保留）。
- Alpha.11 x86_64 审计模拟器 E2E（`testing.md` §5.4，证据 `/tmp/opencode/meowo-emulator/alpha11-shots/`）仅为 Alpha.11 历史，**不是 Alpha.15 结果**。
- 如需清理按 `docs/agent/testing.md` §5.2；不要误删 `dist/`、真实构建产物或仓库文件；清理前确认无其他 AVD 使用同一镜像。Alpha.15/Alpha.14/Alpha.13 日志与冒烟目录确认不再需要后可单独清理。

---

## 7. 已知限制与风险

- **验证/产物**：真实 Android 设备未验证；Alpha.15 未模拟器运行；`dist/` arm64 APK 仅构建+静态校验，未安装运行；Android 清理 Kotlin 未运行期验证；Linux 仅 8 秒冒烟；APK debug 签名内部测试不能用于商店；不 push/不发布。
- **滚动文本选择（Alpha.15）**：仅单页锚点归属；跨页选择与手柄自动滚动延后；`textSelect` 下页面矩形内拖拽选择文本不滚动，滚动需 Hand/间隙/chrome/滚动条/键盘；非锚点可见页必须预检命中文字/手柄并 pin 为当前页（同步/保存失败/页面消失回滚并恢复锚点同步；重排的锚点同步为单次去抖重试残余）；选择仅 live overlay（accent/手柄/边框 alpha 派生，不进入静态 Picture/导出）；清选择覆盖真实滚动/间隙拖动/滚轮/程序跳转/resize/工具/布局/模式/页面结构/控制器替换/dispose；只读可选可复制且零写入/无历史/无保存 batch；无真机/模拟器选择手感/流畅度/PSS 测量。
- **连续滚动阅读/搜索定位（Alpha.14/Alpha.15）**：仅书籍阅读模式、按宽度适配、只读呈现；无滚动内缩放/平移/双击/捏合（缩放键忽略）、无横屏双页/spread、无连续标注/编辑/绘制、无分页/无限画布滚动、无按文档独立布局/跨标签实时同步/自定义主题/重量级离屏预录；活动搜索命中取首个有效 quad 中心定位 25% 阅读线并 clamp，空/非法 quads（含已存文本回退）回退页顶，同一活动匹配重选经 `searchNavigationGeneration` 重新定位，进入滚动时已有活动匹配初始化为页顶，其他目录/书签/页面/链接导航仍页顶；滚动锚点去抖 120 ms/窗口 60 ms，未缓存锚点系统返回/Annotate/切回分页需等待异步提交；保存失败/未保存变更阻止进入滚动，离开失败提示并保留当前页；`reader.layout` 为全局工作区设置（`paged`/`scroll`，缺失/损坏/未知→`paged`，不在 `.meowo` 快照/不加入 purge 清理/只读不写/写失败吞掉；受通用设置 ≤4096 字节约束）；独立滚动矢量缓存 maxEntries 6 active≤5，分页仍总 3；滚动流畅度/PSS/锚点体感未在真机/模拟器测量。
- **文本框适应（Alpha.15）**：仅显式 `fitTextElementToContent`/`selection-fit-text`（单选 `TextElement`，tooltip `fitTextBox`，44×44，只读禁用）；`updateTextElementStyle` 不自动改高；`h=max(24, ceil(measured.height))` clamp 页界/无限画布界，页底附近可能为最小 24 保守修复 y；保留 x/y/w/Markdown/样式；隐藏/锁定/只读/非文本/不存在守卫与单次历史 `'text'`；仅新增 ARB 键 `fitTextBox`。
- **`meowo-open` 清理（Alpha.15）**：best-effort 7 天保留；Dart 首帧/12h 定时/resume ≥6h 节流、单次 ≤512 扫描/≤64 删除；Android `onCreate`/openFile/成功 staged 启动后机会式、单次 512/64、两阶段 NIO 不 FOLLOW_LINKS；仅真实目录/严格前缀、跳过符号链接/特殊/未知/未来/stat 失败、保留 root/doc 父目录、错误吞掉、不触碰 `meowo-assets-*`/native TempPath；进程注册表保护当前在用路径；失败提取目录保留至 7 天清理（不在 viewer 返回时删除）；跨进程/重启竞态、外部 viewer >7 天后仍打开旧文件可能失败、最终删除后微小竞态为可接受残余；Android 清理运行期未验证（Kotlin 未运行，仅静态断言 + Dart 测试）。
- **富 Markdown（Alpha.14）**：仅展示层；不支持 WYSIWYG/光标编辑、可点击链接/任务切换、Markdown 图片/嵌入资产/网络、语法高亮、LaTeX、表格网格列、PDF 矢量/可选中文字层、自动适配文本框、旋转文字；普通大段纯文本仍走旧单 TextPainter 布局；极端内联/病态输入（>100k UTF-16 单元、深度 24、6000 块、span 8192、预解析守卫、解析异常）回退旧 `plainTextFromMarkdown` 纯文本投影；解析缓存进程内有界 LRU 24（>16000 单元不缓存，非持久化）；Markdown 对话框预览 `softLineBreak: true` 为有意差异；表格退化为按行 ` | ` 扁平文本；装饰/底色仅从文字颜色 alpha 派生，不使用不透明白底；无真机/模拟器渲染性能测量；原始 Markdown/几何/schema 不变。
- **阅读工作台/书内搜索（Alpha.11–Alpha.13 保留）**：结构化目录/实时文本层/选择/链接仍仅未加密矢量 PDF 且源 ≤128 MiB（`vector=="svg"`、`book_source` 0<size≤128 MiB）；EPUB、加密（含 owner-only）、>128 MiB PDF 走 PNG 并返回不可用 `reason`/`vector_unavailable`（不尝试密码）。Alpha.13 已存文本搜索回退仅扫描导入时保存的非笔记源页 `text_content`（≤256 KiB/页，NULL/非法 UTF-8 清理截断），仅 ASCII A–Z 大小写折叠、Unicode 空白/控制符折叠单空格、字面量 KMP 页内不重叠；`quads: []` 无坐标/页内高亮，不跨页，不搜笔记页/正文/标题/作者/附件名/批注/注释/表单，无正则/通配/OCR；无存储文本返回 `vector_unavailable`（`Book has no stored searchable text`）；矢量合格源打开/渲染失败保持原错误不静默回退；取消不返回部分命中。**无 OCR**（扫描/图片页无文本层/搜索命中/选择）；外部 URL 只显示/复制不自动打开；Page Text 仅显示导入存储的 `text_content`（可能为空；含 raster/EPUB 导入提取文本，非 OCR/实时文本层）；资料库搜索仍包含导入提取文本。
- **笔刷预设/最近颜色（Alpha.13 保留）**：固定内置 4 项（无自定义预设编辑）；应用预设只更新当前笔/荧光笔槽位 color/width，不切工具/shapeKind、不改压力曲线/透明度/历史/保存状态、不写最近颜色；`editor.recentColors` 为工作区全局设置（≤8 个不透明色/≤256 B 紧凑 JSON v1），损坏宽容清空、只读不写、设置失败吞掉且不影响绘制/保存/历史/通知，非不透明色不记录/不持久化，不实时跨标签同步，不加入 purge 清理，不在 `.meowo` 快照；对话框按工具仅显示相应预设（笔/荧光笔），不新增可见 `pt` 文本（宽度在语义 value）。
- **异步附件/面板（Alpha.13 保留）**：`listAssetsAsync` 只读 worker 允许（不在 `_workerWriteOps`），`deleteAssetAsync`/`delete_asset` 在 `_workerWriteOps` 只读仓库前置拒绝、原生仍校验；同步 API 保留；畸形响应 `bad_core`；附件面板加载/错误/重试保留旧行、`save_failed` 阻止读取陈旧元数据、删除确认/复核/flush/竞态错误本地化、busy/opening 禁用与进度；`openAsset` 临时清理限制见上。
- **形状/样式/多选/背景（Alpha.12 保留）**：形状是普通折线 `StrokeElement`，无填充、无端点/手柄/顶点编辑、无虚线/阴影，箭头靠 retraced 折线；画布最小拖拽长度随缩放自适应（`max(2.0, 4.0/scale)`）且切页按页面身份取消；文本字号控制器 clamp `4..200`、UI 滑杆 `8..72`，行高 `1..3`、透明度控制器与 UI 均 `0..1`（UI 百分比滑杆 20 档）；正文样式不支持 book 源页与 infinite（`body_no_book_source`）；book 源页背景不可改（`book_source_immutable`），仅笔记页可改；additive 套索并集（仅点选切换成员）；对齐 ≥2、分布 ≥3、z-order 仅所属图层内；无跨页多选/编组。
- **数据/兼容**：`.meowo` 与 workspace 仍 schema v2，无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/设置键；`reading.*`/`bookmarks.*`/`editor.recentColors`/`reader.layout` 仅 workspace settings，不在 `.meowo` 快照；`reading.*`/`bookmarks.*` purge 后 best-effort 清理、trash/restore 保留；`editor.recentColors`/`reader.layout` 不加入 purge 清理；损坏设置宽容处理；旧 Alpha 工作区自动归档不迁移。
- **异步/缓存/只读**：`extractAssetAsync` 复用只读 `extract_asset` worker（只读允许，同步 `extractAsset` 保留）；缩略图按页失效仅 dispose 全清；原生 `asset_corrupt` 提取正/负路径由原生 GTest 覆盖（保留已有目标、清理临时文件），Dart `extractAssetAsync` 集成覆盖缺失/目录/符号链接目标/只读提取，未单独在 Dart 构造损坏 BLOB；只读 worker 只读回退在只读目录/文件带 `-wal/-shm` 旁文件时仍可能 `workspace_unavailable`（不丢 WAL 帧、不触碰 sidecar）；widget 测试用 `SyncCatalogRepository` 同步目录读取，生产异步路径由 repository/workspace 测试覆盖；高亮 source-over 仅在 Alpha.10 模拟器历史复测，真机未复测；核心部分警告/回退原因仍有兼容/历史字符串（已映射已知模式）；`test_helpers.dart` 注入 no-op `openTempSweep`，真实清理由 `open_temp_cleanup_test.dart` 和主应用路径覆盖。
- **其他**：Markdown 预览对话框仍使用 `flutter_markdown`（`softLineBreak: true`），画布/导出/样式预览用 Alpha.14 共享富绘制；基础掌拒仅活动笔/鼠标忽略 touch；无覆盖率/fuzz/独立安全审计；未包含完整 AGPL-3.0 文本/最终依赖许可证包；未做完整 TalkBack/键盘审计。
- 详见 `docs/agent/README.md`、`docs/agent/reports/2026-12-20-alpha15-scroll-polish.md` 与历史 `docs/agent/reports/2026-12-20-alpha14-rich-reader.md`、`docs/agent/reports/2026-12-20-alpha13-search-polish.md`、`docs/agent/reports/2026-12-20-alpha12-study-pro.md`、`docs/agent/reports/2026-12-19-alpha11-reading-studio.md`。

---

## 8. 新窗口/接手开始清单

1. `git status --short`（docs/release 为随后本地提交，`dist/` 已为 Alpha.15，不修改旧哈希记录）、`git branch --show-current`（`feat/alpha11-reading-studio`）、`git log --oneline -8`（应见 `e5f546f`、`f6af1f8`、`80c48bb`、`fc4c628`、`1032985`、`62c6b49` 及后续 docs/release 提交）。
2. 检查 README.md、AGENTS.md、docs/agent 下 Alpha.15 状态/计数/产物/提交一致，且无未填的 Alpha.15 标记或旧版本当前状态残留。
3. 阅读 `README.md`、`AGENTS.md`、本文件、`docs/agent/reports/2026-12-20-alpha15-scroll-polish.md`、`docs/agent/plans/2026-12-20-alpha15-scroll-polish.md`、`docs/agent/testing.md` §1–§6。
4. 不把 Alpha.14/Alpha.13/Alpha.12/Alpha.11/Alpha.10 历史数字、模拟器 E2E、旧 dist 哈希当作 Alpha.15 结果；不 push/不发布；不新开窗口/模拟器；不改生成 l10n；schema v2 不变；真实 Android 设备/Alpha.15 模拟器与 Linux 完整交互验收、Android 清理运行期仍待负责人执行。
