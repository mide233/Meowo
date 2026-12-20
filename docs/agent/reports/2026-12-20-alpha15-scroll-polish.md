# Alpha.15 交付报告：滚动文本选择、搜索命中定位、临时目录清理与文本框适应

- 日期：2026-12-20
- 版本：`1.0.0-alpha.15+15`（核心 `1.0.0-alpha.15`）
- 分支/基线：`feat/alpha11-reading-studio`，基线 Alpha.14 `80c48bb`（Alpha.14 链 `62c6b49` core / `1032985` app / `fc4c628` docs / `80c48bb` release）
- 代码提交：`f6af1f8`（core：`feat(core): bump core version to Alpha.15`，仅 `packages/meowo_core/native/src/common/util.h` 版本字符串）、`e5f546f`（app：`feat(app): add scroll text selection, search focus, cleanup and text fit for Alpha.15`，26 文件 +6,495/-122）；docs/release 为随后分支 HEAD 本地提交
- 状态：**Completed / Delivered / Verified**；不 push、不发布；Alpha.15 未在 Android 模拟器或真实设备运行，真实 Android arm64 设备未验证（无设备）；Android 7 天清理仅静态断言 + Dart 侧测试，Kotlin 未运行期验证

---

## 1. 交付范围与契约

在 **schema v2 严格不变**（无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/文档字段/设置键）与 **无新增原生功能 op/C ABI 函数/错误码/只读白名单项/worker 方法**的前提下交付四项改进；核心仅版本字符串升级为 `1.0.0-alpha.15`。Alpha.14 富 Markdown/连续滚动、Alpha.13 已存文本搜索回退/笔刷预设与最近颜色/异步附件、Alpha.12 形状/样式/多选/背景/异步资产与目录、Alpha.11 阅读工作台继续保留并回归。

### A. 连续滚动中单页文本选择/复制（保持滚动布局）

- **共享命中助手**：新增纯 `apps/meowo/lib/features/editor/reader_text_selection.dart`：`ReaderTextGlyph`、`flattenReaderTextLines`（按行、字符阅读顺序扁平化）、`readerTextHitTolerance(line)=max(6, line.fontSize*0.8)`、`hitTestReaderTextGlyphs`（每 glyph 归一化边界距离评分最小优先，边界距离相同按中心距离 tie-break，跳过非有限点/非正容差）、`hitTestReaderTextLines`；分页与滚动共用，分页行为/签名不变。
- **控制器**（`editor_controller.dart`）：
  - `setTool` 在书籍阅读模式滚动布局中仅允许 `hand`/`textSelect`（不切回 paged、不写 `reader.layout`，其他工具忽略）；`Select Text`/`T` 保持滚动并激活 `textSelect`；已为 `textSelect` 时早退保留现有选择（`_selectReaderText`）。
  - `readerTextLinesForDocumentPage(int documentIndex)`：返回已缓存文本行（非书/越界/笔记页/缺失或非法 `sourceIndex`/不可用→空），命中提升文本层缓存 LRU。
  - `ensureReaderTextLinesForPageIndex(int documentIndex)`：单源页一次加载（`get_book_page_reader_data` 既有只读 worker 路径），并发调用去重、复用当前在途批次（含页 id/generation 复核）、缓存提升与 LRU 保护、失败/不可用集合标记不重试、generation/dispose 丢弃、只读允许且不写文件/设置；`vector_unavailable` 清选择并标不可用；返回空不抛出。
  - 布局切换双向、离开阅读模式、页面导航/结构变更/不可用、dispose 清选择。
- **`ReaderPageTile`/`ReaderScrollView`**：`textSelect` 且页模型已加载时仅在 page box（`Positioned` 内）包装指针监听，不包装整 tile 间隙；指针坐标 `pagePoint=local/scale`（`scale=pageWidth/model.width`）；外层手型 gap 点击/chrome/滚动条/锚点滚动不受影响。页面矩形内拖拽始终选择文本、不启动滚动；滚动需 Hand 工具/页间隙/chrome/滚动条/键盘。
  - 手势：按下先命中手柄（半径 `16/scale`，仅当前/选择页），否则准备文本行后 `beginTextSelection`；拖动越过 `2/scale` 或拖手柄 `extendTextSelection`；未拖抬起 `selectWordAt`；取消清理本次新建选择或保留既有；支持反向/多行/越界/pointer cancel。
  - 非锚点可见页：先异步预检文本层（generation/pointer id/mounted/controller 身份/page id 守卫）；仅命中文字/手柄时将该页 pin 为当前锚点但**不移动滚动**：取消 `_anchorTimer`、确保 page model、设置 `_pinnedAnchorIndex/_anchorIndex/_lastAnchorPageId/noteReaderScrollAnchor`、在 `_syncingFromScroll` 下 `syncReaderScrollPage(index)` 验证成功/页 id、强制 window report，再 `beginTextSelection`；空白未命中不改进度仅清旧选择；同步失败/保存失败/页面消失回滚并恢复待提交锚点同步、避免陈旧选择；非锚点失败清既有选择。
  - 选择仅绘于 `_ReaderOverlayPainter`（accent `0xFF275D8C` alpha .26、手柄半径 `6.5/scale`、边框 `1.3/scale`，仅当前 anchor 页），不进入 `_pictureFor`/`_ReaderTileSceneKey`/导出。
  - 真实用户滚动/间隙拖动/滚轮/`scrollBy`/`scrollToPage`/pending 跳转/resize、切回工具/布局/模式/页面结构/控制器替换/dispose 均清选择/手势；`_onScrollChanged` 仅在已有选择时通知，保持滚动无选择时零通知/零保存不变量。`TextSelectionBar` 现有布局/Copy/Clear、Ctrl/Cmd+C、Escape、系统返回优先逻辑复用；无新 l10n 键。
  - 只读可选/可复制且零写入/无历史/无保存 batch。**跨页选择与手柄自动滚动明确延后。**

### B. 滚动布局中活动搜索命中精确定位

- `ReaderScrollViewState._onControllerChanged` 同时观察 `bookSearchResult` 结果身份、`activeSearchMatchIndex` 与新增单调 `EditorController.searchNavigationGeneration`（仅在成功 `goToSearchMatch` 时递增，包括同活动索引/单结果 `nextSearchMatch` 回绕；无效/清空不递增），与 pending 控制器页跳转合并为单一目标 `(documentIndex, pagePoint?)`。
- 纯辅助（`reader_scroll_view.dart`，可测）：
  - `readerSearchMatchPagePoint(BookSearchMatch)`：取首个有效有限、正尺寸 quad 的 `bounds.center`，否则 null（空 quads 的已存文本回退/畸形 quads→页顶）。
  - `ReaderScrollMetrics.offsetForPagePointAtReadingLine(pageIndex, pagePoint, viewportHeight, {lineFraction=0.25})`：有限/NaN/无穷/退化矩阵/负视口防卫，clamp `0..maxScrollExtent`，非法回退页顶。
- 有效点把命中定位到约 25% 视口阅读线；清选择后 `jumpTo` 无动画；同页/跨页重复选择同一活动匹配也重新定位；普通页面/目录/书签/页面导航/内部链接/前后页仍到页顶；进入滚动时已有活动匹配仅初始化该页页顶（不自动跳转）；离开滚动/布局切换/清空搜索/手动滚动/程序跳转/dispose 清 pending 目标；只读零写入、不重录静态 Picture、无保存 batch；无新 l10n/settings/schema。

### C. `meowo-open` / Android `staged-*` 有界 7 天自动清理（Dart + Android）

- **Dart** 新纯 `dart:io` 模块 `apps/meowo/lib/platform/open_temp_cleanup.dart`：
  - 常量：`openTempDirectoryName='meowo-open'`、`openTempRetention=Duration(days: 7)`、`openTempSweepInterval=Duration(hours: 12)`、`openTempResumeInterval=Duration(hours: 6)`、`openTempMaxEntries=512`、`openTempMaxDeletions=64`。
  - `OpenTempRegistry`（`instance`、`protect/clear/protectedPaths/isProtected`，规范化绝对路径重叠保护）、`protectOpenTempPath`、`normalizeOpenTempPath`（绝对化/折叠 `.`/`..`/重复与尾分隔符，不触盘）、`sweepOpenTemp({tempRoot, now, minAge, maxEntries, maxDeletions, protectedPaths, registry})` → `OpenTempCleanupReport{scannedEntries, deletedLeaves, protectedLeaves, skippedLeaves}`。
  - 仅按 `root -> 安全 doc 组件 ^[A-Za-z0-9_-]{1,128}$ -> 严格 UUID 叶真实目录` 遍历；不跟随符号链接；跳过符号链接/特殊/未知/不匹配/未来时间/stat 失败；仅删除 `modified<=now && now-modified>=minAge` 且整树仅普通文件/真实目录的叶；活注册表在检查前与删除前复核；保留 root/doc 父目录；单次有界 512 扫描/64 删除；错误吞掉；不触碰 `meowo-assets-*` 或 native TempPath。
  - `MeowoApp`/`MeowoShell` 首帧 post-frame 触发一次、`Timer.periodic(12h)`、resume 节流 ≥6h、single-flight、错误吞掉并复位、dispose 取消不 setState；`MeowoApp.openTempSweep`/`openTempClock` 与 `MeowoApp.debugDefaultOpenTempSweep` 测试 seam；`test_helpers.dart` 注入 no-op 防 widget 测试触碰真实 host temp；`EditorController.openAsset` 创建/提取前 `protectOpenTempPath(dir.path)`。失败提取目录仍保留（不即时删除，7 天清理回收）。
- **Android** `apps/meowo/android/app/src/main/kotlin/app/meowo/MainActivity.kt`：
  - 保留 `OPEN_DIR_NAME`/FileProvider/manifest/`file_paths.xml`/MethodChannel 方法/签名/URI 逻辑不变；新增 `STAGED_DIR_PREFIX="staged-"`、`STAGED_RETENTION_MS=7 days`、`MAX_CLEANUP_ENTRIES=512`、`MAX_CLEANUP_DELETIONS=64`、严格 `STAGED_DIR_REGEX`（`staged-<uuid>`）、进程生命周期 `openedStagedPaths`（`ConcurrentHashMap.newKeySet`）。
  - `scheduleStagedCleanup()` 在既有 `ioExecutor` 执行（`onCreate`、`openFile`、成功 staged 启动后机会式），捕获 `RejectedExecutionException`/中断/异常；`cleanupStaleStagedDirs()` 验证 canonical `cacheDir/meowo-open` 真实非符号链接 root 且在 `cacheDir` 内、仅直接子项匹配 `staged-<uuid>` 真实非符号链接目录、>7 天、跳过未来/stat 失败/符号链接/特殊/未知/`openedStagedPaths`；两阶段 NIO `Files.walkFileTree` 不 `FOLLOW_LINKS` 检查+删除、不删除 root、单次有界；`deleteStagedDirSafely` 安全删除；`cleanupStagedDirOnFailure` 复用 `deleteStagedDirSafely`（不使用递归删除）；staged 路径复制前注册、仅创建/启动失败且安全删除成功后移除、成功启动保留保护。
  - `scripts/check_android_bridge.py` 新增静态断言覆盖 staged 前缀正则、7 天保留、未来跳过、canonical containment、符号链接/特殊项防护、root 保留、不 FOLLOW_LINKS、复制前注册、有界限制、`onCreate`/scheduler 接线、禁用递归/root 删除、`Files.delete` allowlist、失败清理复用安全删除等。
- **残余/限制**：best-effort FS 竞态；跨进程/重启竞态与外部 viewer 持有 >7 天旧文件可能失败（接受）；最终删除后微小竞态；失败提取目录保留至 7 天清理；Android 清理未运行期验证（仅 Dart 测试 + 静态断言，Kotlin 未执行）。

### D. 文本框显式适应内容

- `EditorController.fitTextElementToContent(String id)`：`_requireWritable`、页存在、元素存在且为 `TextElement`；隐藏/锁定层通知（`layer_hidden`/`layer_locked`）并拒绝；共享 `measureMarkdownText` 按当前 markdown/宽度/fontSize/lineHeight/color/align/opacity 测量，设置 `h=max(24, ceil(measured.height))` 并 clamp 页面/无限画布边界；保留 x/y/w/markdown/样式，必要时修复几何；单次历史（label `'text'` via `_applyPageChange`）；无变化/失败 false；`updateTextElementStyle` **不**自动改高（既有行为/回归保留）；目标在页底附近可能为最小 24 保守修复 y。
- UI：`editor_bars.dart` `EditorScreenActions.onFitTextSelection`；选择栏单选 `TextElement` 时显示 key `selection-fit-text` 图标按钮（tooltip 新 ARB 键 `fitTextBox`，44×44，只读禁用，位于既有横向滚动选择栏，360/200% 无溢出）；`editor_screen.dart` `_fitSelectionTextToContent` 入口复核 mounted/disposed/readOnly/页面与选中元素为当前页 `TextElement`（同步实现，无 await）。
- 本地化：仅新增 en/zh ARB 键 `fitTextBox`（en `Fit text box`、zh `适应文本框`），`flutter gen-l10n` 生成 `generated/`（不手改）；无 schema/native/settings 变更。

---

## 2. 文件变更地图

- 原生（`f6af1f8`）：`packages/meowo_core/native/src/common/util.h`（`kCoreVersion = "1.0.0-alpha.15"`，1 文件）。
- Dart/Android/配置/测试/脚本（`e5f546f`，26 文件 +6,495/-122）：
  - Android 应用层：`apps/meowo/android/app/src/main/kotlin/app/meowo/MainActivity.kt`；核心库副本 `apps/meowo/android/app/src/main/jniLibs/arm64-v8a/libmeowo_core.so`（版本重建，大小仍 11,661,000 B）
  - 新增 Dart：`apps/meowo/lib/features/editor/reader_text_selection.dart`、`apps/meowo/lib/platform/open_temp_cleanup.dart`
  - 修改 Dart：`apps/meowo/lib/app/meowo_app.dart`、`apps/meowo/lib/features/editor/{editor_bars,editor_controller,editor_screen,reader_scroll_view}.dart`
  - 依赖版本：`apps/meowo/pubspec.yaml`（`1.0.0-alpha.15+15`）
  - 本地化：`apps/meowo/lib/l10n/{app_en,app_zh}.arb`、`apps/meowo/lib/l10n/generated/{app_localizations,app_localizations_en,app_localizations_zh}.dart`（仅由 `flutter gen-l10n` 生成）
  - 脚本：`scripts/check_android_bridge.py`
  - 测试：新增 `apps/meowo/test/open_temp_cleanup_test.dart`；修改 `apps/meowo/test/{l10n,performance_foundation,reader_controller,reader_integration,reader_scroll,reader_ui,study_controller,study_ui,test_helpers}.dart`（`test_helpers.dart` 为辅助非测试文件）
- 文档（本轮）：`README.md`、`AGENTS.md`、`docs/agent/{README,architecture,format,protocol,ux,testing,decisions,HANDOFF}.md`、`docs/agent/plans/2026-12-20-alpha15-scroll-polish.md`、本报告。
- 产物（由 main 构建/更新，不在 docs 编辑范围）：`dist/meowo-1.0.0-alpha.15-linux-x64.tar.gz`、`dist/meowo-1.0.0-alpha.15-android-arm64.apk`、`dist/SHA256SUMS`、`dist/README.md`；旧 Alpha.14 二进制已移除。

---

## 3. 审查发现与修复闭环（均已含在 `e5f546f`）

- **滚动选择**：pointer-down 取消 pending `_anchorTimer`；当前页/手柄选择直接 pin 字段、不滚动/不同步；空白未命中/预检失败/取消/切工具/回滚均恢复待提交锚点同步；选择在指针按住时消失会复位活动手势；同指针 pending preflight 期间再次点击重置旧手势并开新 generation；控制器在指针按下时清选择复位手势；非锚点失败清既有选择，回滚重新调度锚点同步（残余：重排锚点同步为单次去抖重试）；`reader_ui_test.dart` 新增对应回归（tap/drag/handle/copy/Esc/back、非锚点 pin 不改滚动、空白 miss、滚动/工具/布局/导航/搜索清选择、预检竞态/失败回滚/同指针重击/控制器清选择、360@200%/横屏、只读零写入、笔记页安全、真实 gap 拖动/滚轮清除）。
- **搜索定位**：新增 `searchNavigationGeneration` 处理同活动索引/单结果 `nextSearchMatch` 回绕重选；无效/清空不递增；`readerSearchMatchPagePoint` 有限/正尺寸校验、`offsetForPagePointAtReadingLine` NaN/无穷/负视口/clamp 防卫；pending 搜索目标在布局切换/dispose/手动滚动清除；`reader_scroll_test.dart` 纯函数单测、`reader_ui_test.dart` UI 测试（同页/跨页/空 quads 回退页顶/重选重新定位/只读/静态不重录/无保存 batch）。
- **清理**：`test_helpers.dart` 注入 no-op `openTempSweep` 防 widget 测试触碰真实 host temp；`MeowoApp` 首帧 post-frame、12h 定时、resume ≥6h 节流、single-flight、错误吞掉复位、dispose 取消；清理模块注册表删除前复核/重叠保护/符号链接/特殊项/失败安全；Android 静态断言 + 失败清理复用安全删除路径；`open_temp_cleanup_test.dart` 覆盖旧叶删除/父目录保留、近期/未来保留、注册表与删除前复核保护、符号链接 root/doc/leaf 跳过且目标不动、特殊/未知项保留、失败安全、512 上限与多轮清空、路径规范化、启动 post-frame single-flight/dispose 取消、异常复位、resume 6h 节流。
- **文本框适应**：页界/无限画布界 clamp、最小高度 24、只读/隐藏/锁定/非文本守卫、单次历史与 `updateTextElementStyle` 不改高度回归；UI 显示条件/只读禁用/点击/撤销/360@200%/横屏/语义；l10n 仅新增 `fitTextBox` 一致性。
- **计划偏差**：原 Alpha.15 计划“Select Text/T 切回分页”被需求替换为保持滚动并激活 `textSelect`；`_fitSelectionTextToContent` 实际为同步复核回调（无 await）；Android 清理实际为两阶段 `Files.walkFileTree` + `deleteStagedDirSafely`（非递归删除）；`EditorController.openAsset` 的 `protectOpenTempPath` 已在 `e5f546f` 集成（非后续补丁）。

---

## 4. 测试与最终验证（2026-12-20，Linux x64 本机）

### 4.1 全量门禁

- `scripts/verify.sh --bench` **exit 0**，日志 `/tmp/opencode/alpha15-verify.log`：
  - Android bridge 静态校验（`python3 scripts/check_android_bridge.py`，含新增 staged 清理断言）与脚本 `bash -n` 通过；
  - C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **97/97 tests、8 suites**（Workspace 21、DocumentStore 7、AssetStore 6、BookImport 11、BookExport 11、MupdfImport 3、MupdfExport 7、BookReader 31；Alpha.15 未改原生功能代码/测试，仅核心版本字符串升级）；
  - `flutter gen-l10n` 成功；`flutter analyze` **No issues found**；
  - Flutter **442/442 All tests passed，27 个测试文件**（新增 `open_temp_cleanup_test.dart`（15 个测试），扩展 `reader_controller_test.dart`（滚动 textSelect 保持滚动、手柄/清除/只读零写入、`ensureReaderTextLinesForPageIndex` 缓存/去重/批次复用/陈旧与 dispose/`vector_unavailable`）、`reader_scroll_test.dart`（`offsetForPagePointAtReadingLine`/`readerSearchMatchPagePoint`/扁平 glyph 命中）、`reader_integration_test.dart`（真实 FFI 滚动/只读）、`reader_ui_test.dart`（多项滚动选择/定位 UI 回归）、`study_controller_test.dart`（`fitTextElementToContent` 与 `openAsset` 注册保护）、`study_ui_test.dart`（`selection-fit-text`）、`l10n_test.dart`（`fitTextBox`）、`performance_foundation_test.dart`）。

### 4.2 Release 基准（`scripts/verify.sh --bench` / `scripts/bench.sh`，Release，Linux x64）

| 指标（JSON 字段） | 结果 |
|---|---:|
| `create_500_pages_ms` | 20.551986 ms |
| `open_500_page_doc_ms` | 2.767018 ms |
| `load_empty_page_in_500_doc_ms` | 0.27532 ms |
| `save_20k_strokes_ms` | 498.921385 ms |
| `load_20k_strokes_ms` | 175.572861 ms |
| `save_single_element_avg_ms` | 5.54751804 ms |
| `add_64mib_asset_ms` | 115.102358 ms |
| `extract_64mib_asset_ms` | 22.990748 ms |
| `rss_after_500_pages_mib` | 11.859375 MiB |
| `rss_after_20k_strokes_mib` / `peak_rss_mib` | 144.49609375 MiB（含测试 JSON 夹具） |

### 4.3 Release 大 PDF 压力（`scripts/stress_large_pdf.sh` exit 0，日志 `/tmp/opencode/alpha15-stress.log`）

| 场景 | 120 MiB 矢量 PDF | 329 MiB PDF（PNG 回退） |
|---|---:|---:|
| `source_bytes` | 125,830,077 | 344,982,461 |
| `import_ms` | 456.848561 | 1168.459449 |
| `render_svg_ms` | 221.998949 | 0 |
| `get_page_ms` | 0.24324 | 0.258763 |
| `export_ms` | 227.075557 | 7.816466 |
| `exported_pages` | 2 | 2 |
| `pages` | 2 | 2 |
| `vector` | `svg` | `raster` |
| `vector_pages` | 2 | 0 |
| `vector_fallback_reason` | `""` | `large_source_raster` |
| `fallback_pages` | 0 | 2 |
| `svg_bytes` | 7,895 | 0 |
| `output_bytes` | 3,754 | 12,697 |
| `peak_rss_mib` | 14.13671875 | 14.31640625 |
| `vector_page_available` | true | false |

上述为 Linux x64 实测；不替代 Android 真机/模拟器性能与滚动体验验收。

---

## 5. 构建产物与分发状态（`dist/`，未 push/未发布）

- 版本 `1.0.0-alpha.15+15` / core `1.0.0-alpha.15`；旧 Alpha.14 二进制已移除；`dist/SHA256SUMS` 更新为两项且 `sha256sum -c` 通过；`dist/README.md` 由 main 重写；二进制被 `.gitignore` 忽略，发布提交只跟踪 `dist/README.md` 与 `dist/SHA256SUMS`。
- **Linux**：`dist/meowo-1.0.0-alpha.15-linux-x64.tar.gz`，**42,075,501 B**，SHA256 **`9ed4913236af8899c794251eeb206f80fd45bdfce583f28937dba0ab6ff3ee73`**；顶层 `meowo-1.0.0-alpha.15-linux-x64/bundle/meowo`；构建日志 `/tmp/opencode/alpha15-build-linux.log`；解压到 `/tmp/opencode/meowo-alpha15-smoke` 后 `timeout 8s bundle/meowo` 退出 124（正常超时）无崩溃，日志 `/tmp/opencode/meowo-alpha15-smoke.log` 仅 Impeller OpenGLESSDF 与无害 GTK 光标主题提示（`Unable to load  from the cursor theme`）；**仅 8 秒冒烟，非完整人工交互验收**。
- **Android**：`dist/meowo-1.0.0-alpha.15-android-arm64.apk`，**32,681,646 B**，SHA256 **`b67b3c9c2fc0a91211358be9de48562e23e79e49e5fc71e647e2eb233f2d3279`**；包名 `app.meowo`，versionCode **15** / versionName **1.0.0-alpha.15**，compileSdk 36 / minSdk 31 / targetSdk 36，仅 `arm64-v8a`；`.so` 大小：`libapp.so` 8,389,512 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,661,000 B；Android Debug 证书 DN `C=US, O=Android, CN=Android Debug`，SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`，SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`；`scripts/build_android_apk.sh --verify-only` 通过（仅静态校验；debug 签名内部测试，不能用于商店）；构建日志 `/tmp/opencode/alpha15-build-android.log`。**未安装运行**。

---

## 6. 完成状态、已知限制与交接

- **完成**：A–D 全部落地、独立审查修复、测试覆盖与全量门禁/基准/压力/构建通过；文档（README/AGENTS/docs/agent/计划/本报告/HANDOFF）同步；D-048 标为历史、新增 D-049 Alpha.15；本地分阶段提交，不 push、不发布。
- **未验证/残余**：
  - **Alpha.15 未在 Android 模拟器或真实 Android 设备运行**；真实 Android arm64 设备未验证（无设备）；`dist/` arm64 APK 仅构建+静态校验，未安装运行；Linux 仅 8 秒冒烟，未完整人工交互验收；Alpha.11 x86_64 审计模拟器 E2E 仅历史（`testing.md` §5.4），不覆盖 Alpha.15。
  - Android `MainActivity` 7 天清理 Kotlin 逻辑未运行期验证（仅 `check_android_bridge.py` 静态断言 + Dart `open_temp_cleanup_test.dart`）；跨进程/重启竞态、外部 viewer >7 天旧文件访问失败、最终删除后微小竞态、失败提取目录保留至 7 天清理为已知残余。
  - 滚动文本选择仅单页锚点归属；跨页选择与手柄自动滚动延后；`textSelect` 页面矩形内拖拽不滚动；非锚点页选择需预检并 pin（重排锚点同步为单次去抖重试）；选择仅 live overlay；无真机/模拟器手感/流畅度/PSS/帧率测量。
  - 搜索定位仅活动搜索命中；首个有效 quad 中心/25% 阅读线；空 quads（已存文本回退）与非法点回退页顶；无页内文本高亮（回退模式）；进入滚动时已有活动匹配不自动跳转；其他导航页顶。
  - 文本框适应仅显式操作（无自动适配；`updateTextElementStyle` 不改高）；页底附近最小高度 24 可能保守修复 y；仅单选 `TextElement` 按钮可用；唯一新 ARB 键 `fitTextBox`。
  - 延续 Alpha.14/Alpha.13/Alpha.12/Alpha.11 既有富 Markdown、连续滚动、阅读工作台/搜索回退、笔刷预设/最近颜色、异步附件、形状/样式/多选/背景、只读 worker 回退、缓存/安全等限制；Markdown 对话框预览 `softLineBreak: true` 有意差异；无 OCR/跨页搜索/正则；无完整 AGPL 文本与许可证包；无覆盖率/fuzz/独立安全审计/完整 TalkBack/键盘审计；无 Windows 工程。
- **交接**：见 `docs/agent/HANDOFF.md`、`docs/agent/plans/2026-12-20-alpha15-scroll-polish.md`、`docs/agent/testing.md`、`docs/agent/decisions.md`（D-049）；真实 Android 设备验收与模拟器/滚动体验测量仍待负责人执行。
