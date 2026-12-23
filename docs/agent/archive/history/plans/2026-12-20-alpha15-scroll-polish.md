# 2026-12-20 · Alpha.15 计划：滚动文本选择、搜索定位、临时清理与文本框适应

- 状态：`Completed / Delivered`（最终门禁/基准/压力/构建/产物已实测，见 §4/§5；docs/release 为随后分支 HEAD 本地提交）
- 基线：`feat/alpha11-reading-studio` HEAD `80c48bb`（Alpha.14 发布提交；Alpha.14 链 `62c6b49`/`1032985`/`fc4c628`/`80c48bb`）
- 实际版本：`1.0.0-alpha.15+15`（core `1.0.0-alpha.15`）；schema v2 **不变**，无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/文档字段/设置键/C ABI/原生功能 op/错误码/白名单项/worker 方法。
- 本地代码提交：`f6af1f8`（core：`bump core version to Alpha.15`，仅 `packages/meowo_core/native/src/common/util.h` 版本字符串）、`e5f546f`（app：滚动文本选择、搜索定位、清理与文本框适应，26 文件 +6,495/-122）；docs/release 为随后分支 HEAD 本地提交，未 push、未发布。
- 用户指令：在当前会话推进，不新开窗口/会话，不 push、不发布；不夸大验证；真实 Android 设备仍待验收，Alpha.15 未在模拟器或真机运行（历史 Alpha.11 x86_64 E2E 仅作历史）。
- 约束：数据安全/保存失败阻止离开、原子发布/只读、流式 1 MiB 文件 I/O、`flutter gen-l10n` 生成 l10n（不得手改 generated）、中英 ARB 键/占位符一致、文档同步、本地分阶段提交。

## 1. 范围（实际交付）

Alpha.15 包含四项互补改进，全部落地并测试：

### A. 连续滚动中单页文本选择/复制（保持滚动布局；`e5f546f`）
- `EditorController` 复用既有文本选择状态与 API：`hasTextSelection/selectedText/selectedTextQuads/selectionAnchor/Focus/selectionStart/End`、`beginTextSelection/extendTextSelection/selectWordAt/setSelectionHandle/clearTextSelection`；只读允许选择/复制且零写入；无历史/保存 batch。
- `setTool` 在滚动布局中允许 `hand` 与 `textSelect`，**不**切回 paged 或写 `reader.layout`；其他工具忽略。`Select Text`/`T` 提交锚点并设置 `textSelect` 保持滚动；`_selectReaderText` 在已是 `textSelect` 时早退以保留现有选择。
- 新纯共享命中助手 `apps/meowo/lib/features/editor/reader_text_selection.dart`（实际实现）：`ReaderTextGlyph`、`flattenReaderTextLines`、`readerTextHitTolerance(line)=max(6, line.fontSize*0.8)`、`hitTestReaderTextGlyphs`（归一化边界距离最小优先、中心距离 tie-break、有限/正容差守卫）、`hitTestReaderTextLines`；分页与滚动共用，分页行为/签名不变。
- 控制器实际新增：`readerTextLinesForDocumentPage(int)`（缓存/LRU 提升/边界/笔记页/不可用安全）；`ensureReaderTextLinesForPageIndex(int)`（去重单源页加载 `getBookPageReaderData(documentId,[sourceIndex])`、复用当前在途批次、缓存提升与 LRU 保护、失败/不可用集合标记、generation/dispose 守卫、只读允许、`vector_unavailable` 清选择并标不可用、失败/不可用/dispose 返回空，不写文件/不改变 worker 白名单）；布局切换双向/离开阅读/页面导航或结构变更/不可用/dispose 清选择。
- `ReaderPageTile` 实际实现：`textSelect` 且 model 已加载时仅包装 page box（`Positioned` 内），不包装整 tile 间隙；指针坐标 `pagePoint=local/scale`，`scale=pageWidth/model.width`。外层手型 gap 点击/chrome/滚动条/anchor 滚动不变；在 `textSelect` 下页面矩形内拖拽始终选择文本、不滚动（滚动需 Hand/间隙/chrome/滚动条/键盘）。选择仅绘于 `_ReaderOverlayPainter`（accent `0xFF275D8C` alpha .26、手柄半径 `6.5/scale`、边框 `1.3/scale`，仅当前 anchor 页），不进入 `_pictureFor`/`_ReaderTileSceneKey`/导出。
- 手势：按下先命中手柄（`16/scale`，仅当前/选择页），否则准备该页后 `beginTextSelection`；移动越过 `2/scale` 或拖手柄 `extendTextSelection`；抬起未拖动 `selectWordAt`，拖过 `extendTextSelection`；取消清理本次新建或保留既有；支持反向/多行/越界取消/pointer cancel。
- 非 anchor 可见页：异步预检（缓存或 `ensureReaderTextLinesForPageIndex`，generation/pointer id/mounted/controller 身份/page id 守卫）；仅命中文字/手柄时将该页设为 anchor **不改变滚动位置**：取消 `_anchorTimer`、确保 page model、写 `_pinnedAnchorIndex/_anchorIndex/_lastAnchorPageId/noteReaderScrollAnchor`、在 `_syncingFromScroll` 下 `syncReaderScrollPage(index)` 并验证成功/页 id、强制 window report，再 `beginTextSelection`。空白未命中不改变进度仅清既有选择；同步失败/save failed/页面消失则不选择/回滚并恢复待提交锚点同步；非 anchor 失败清既有选择避免陈旧选择。选择非 anchor 页会使该页成为当前页并按既有权重 best-effort 写阅读进度（只读跳过）。
- 滚动/`scrollBy`/`scrollToPage`/pending 跳转/resize、切回 hand/其他工具、布局切换、离开阅读模式、页面导航/结构修改、控制器替换/dispose 等均清选择/手势；`_onScrollChanged` 仅已有选择时通知，保持滚动无选择零通知/零保存不变量。`TextSelectionBar` 现有布局/Copy/Clear、Ctrl/Cmd+C、Escape、系统返回优先逻辑复用；无新 l10n 键。**跨页选择、选择手柄自动滚动明确延后。**

### B. 滚动布局中活动搜索命中精确定位（`e5f546f`）
- `ReaderScrollViewState._onControllerChanged` 观察 `bookSearchResult` 结果身份、`activeSearchMatchIndex` 与新增单调 `EditorController.searchNavigationGeneration`（仅在成功 `goToSearchMatch` 时递增，包括同活动索引/单结果 `nextSearchMatch` 回绕；无效/清空不递增），与 pending 控制器页跳转合并为单一目标 `(documentIndex, pagePoint?)`。
- 实际新增纯辅助：`readerSearchMatchPagePoint(BookSearchMatch)` 取首个有效有限、正尺寸 quad 的 `bounds.center`（否则 null）；`ReaderScrollMetrics.offsetForPagePointAtReadingLine(pageIndex, pagePoint, viewportHeight, {lineFraction=0.25})` 计算偏移并有限/clamp `maxScrollExtent`（非法/退化矩阵回退页顶）。有效点定位到 25% 阅读线；空/非法 quads（已存文本回退）或不可用回退页顶；同页/跨页重复选择同一活动匹配也重新定位。
- 复用 `scrollToPage` 的 pin/anchor/`noteReaderScrollAnchor`/window report/sync，清选择，`jumpTo` 无动画；离开滚动/布局切换/清空搜索/手动滚动/程序跳转/dispose 清除 pending 目标；进入滚动时已有活动匹配仅初始化该页页顶（不自动跳转）；目录/书签/页面/链接/前后页等导航仍页顶。只读零写入、不重录静态 Picture、无保存 batch；无新 l10n/设置/schema/native。

### C. `meowo-open` 临时打开目录有界自动清理（Dart + Android；`e5f546f`）
- Dart 新纯 `dart:io` 模块 `apps/meowo/lib/platform/open_temp_cleanup.dart` 实际实现：
  - 常量 `openTempDirectoryName='meowo-open'`、`openTempRetention=Duration(days: 7)`、`openTempSweepInterval=Duration(hours: 12)`、`openTempResumeInterval=Duration(hours: 6)`、`openTempMaxEntries=512`、`openTempMaxDeletions=64`。
  - `OpenTempRegistry`（`instance`、`protect`/`clear`/`protectedPaths`/`isProtected`，规范化绝对路径重叠保护）、`protectOpenTempPath`、`normalizeOpenTempPath`（绝对化/折叠 `.`/`..`/重复/尾分隔符，不触盘）、`sweepOpenTemp({tempRoot, now, minAge, maxEntries, maxDeletions, protectedPaths, registry})` → `OpenTempCleanupReport{scannedEntries, deletedLeaves, protectedLeaves, skippedLeaves}`。
  - 仅按 `root -> 安全 doc 组件 ^[A-Za-z0-9_-]{1,128}$ -> 严格 UUID 叶真实目录` 遍历；不跟随符号链接；跳过符号链接/特殊/未知/未匹配项/未来时间/stat 失败；仅删除 `modified<=now && now-modified>=minAge` 且整树仅普通文件/真实目录的叶；活注册表在检查前与删除前复核；保留 root/doc 父目录；每轮有界；所有错误吞掉；不触碰 `meowo-assets-*` 或 native TempPath。
  - `MeowoApp`/`MeowoShell` 首帧 post-frame 触发、`Timer.periodic(openTempSweepInterval)`、resume 节流 ≥ `openTempResumeInterval`、single-flight、错误吞掉并复位、dispose 取消不 setState；注入 `openTempSweep`/`openTempClock` 与 `MeowoApp.debugDefaultOpenTempSweep` 测试 seam；`test_helpers.dart` 注入 no-op 防 widget 测试触碰真实 host temp。`EditorController.openAsset` 在创建目录/提取前 `protectOpenTempPath(dir.path)`。
- Android `MainActivity.kt` 实际实现：
  - 保留 `OPEN_DIR_NAME`/FileProvider/manifest/MethodChannel 方法/签名/URI 逻辑；新增 `STAGED_DIR_PREFIX="staged-"`、`STAGED_RETENTION_MS=7 days`、`MAX_CLEANUP_ENTRIES=512`、`MAX_CLEANUP_DELETIONS=64`、严格 `STAGED_DIR_REGEX`、进程级 `openedStagedPaths`（`ConcurrentHashMap.newKeySet`）。
  - `scheduleStagedCleanup()` 在既有 `ioExecutor` 执行（`onCreate`、`openFile`、成功 staged 启动后机会式），捕获 `RejectedExecutionException`/中断/异常；`cleanupStaleStagedDirs()` canonical `cacheDir/meowo-open` 真实非符号链接 root 且在 cacheDir 内、仅直接子项匹配 `staged-<uuid>` 正则且为真实非符号链接目录、跳过未来/stat 失败/未知/符号链接/特殊/`openedStagedPaths`、>7 天；两阶段 NIO `Files.walkFileTree` 不 `FOLLOW_LINKS` 检查+删除、不删除 root、单次有界；`deleteStagedDirSafely` 安全删除；`cleanupStagedDirOnFailure` 复用 `deleteStagedDirSafely`（不用 `deleteRecursively`）；staged 路径复制前注册，仅创建/启动失败且安全删除成功后移除，成功启动保留保护。
  - `scripts/check_android_bridge.py` 新增 `check_open_temp_cleanup_invariants` 静态断言覆盖前缀正则/7 天/未来跳过/canonical containment/符号链接与特殊项/root 保留/不 FOLLOW_LINKS/复制前注册/有界/`onCreate` 调度/禁递归与 root 删除/`Files.delete` allowlist。
- 明确限制已文档化：best-effort 7 天年龄清理，同进程保护，符号链接跳过，有界后台；外部 viewer 跨 7 天重启后仍打开旧临时文件可能失败（接受）；失败提取目录不在 viewer 返回时删除而保留至 7 天清理；AssetImageCache/native TempPath 不变；Android 清理 Kotlin 运行期未测试（仅 Dart 测试 + 静态断言）。

### D. 文本框适应内容（显式操作；`e5f546f`）
- `EditorController.fitTextElementToContent(String id)` 实际实现：`_requireWritable()`、页存在、元素存在且为 `TextElement`、隐藏/锁定层通知并拒绝；共享 `measureMarkdownText` 按当前 markdown/w/fontSize/lineHeight/color/align/opacity 测量，设置 `h=max(24, ceil(measured.height))` 并 clamp 页面/无限画布边界（页底附近余量 <24 时保持最小/保守），保留 x/y/w/markdown/样式并通过 `_repairedTextGeometry` 修复几何；单次历史（label `'text'` via `_applyPageChange`）；无变化/失败返回 false。**不**在 `updateTextElementStyle` 内自动改高度（既有测试断言 h 不变保留）。
- UI：`editor_bars.dart` `EditorScreenActions.onFitTextSelection`；选择栏仅单个选中 `TextElement` 时显示 key `selection-fit-text` 图标按钮（tooltip 新 ARB 键 `fitTextBox`，44×44，只读禁用，位于既有横向滚动选择栏，360/200% 无溢出）；`editor_screen.dart` `_fitSelectionTextToContent` 在调用前复核 mounted/disposed/readOnly/页面与选中元素为当前页 `TextElement`（同步实现，无 await）；`app_en.arb` `"Fit text box"`/`app_zh.arb` `"适应文本框"` + `flutter gen-l10n` 生成（不手改）。无 schema/native/settings 变更。

## 2. 并行实现与文件所有权（实际执行）
- **Scroll agent**：`editor_controller.dart`、`reader_scroll_view.dart`、`editor_screen.dart`（滚动相关）、新 `reader_text_selection.dart`；测试 `reader_controller_test.dart`、`reader_scroll_test.dart`、`reader_ui_test.dart`、`reader_integration_test.dart`、`performance_foundation_test.dart`；实现 A+B。
- **Cleanup agent**：新 `lib/platform/open_temp_cleanup.dart`、`lib/app/meowo_app.dart`、`android/.../MainActivity.kt`、`scripts/check_android_bridge.py`、新 `test/open_temp_cleanup_test.dart`、`test/test_helpers.dart`；main 在 `EditorController.openAsset` 接入 `protectOpenTempPath` 一行并补测试断言（`study_controller_test.dart`）。
- **Fit agent**：在 Scroll agent 完成后实现 `fitTextElementToContent`/`selection-fit-text`/`onFitTextSelection`/ARB 两文件+gen-l10n/`editor_bar.dart`/`editor_screen.dart` 及测试（`study_controller_test.dart`/`study_ui_test.dart`/`l10n_test.dart`）。
- 主代理独立只读审查修复、全量门禁、版本升版、构建/打包、文档同步与本地提交（`f6af1f8`、`e5f546f`）。

## 3. 测试结果（实际）
- C++：未改原生功能代码/测试，仅版本字符串；CTest wrapper **1/1**、直接 GTest **97/97、8 套件**（Workspace 21/DocumentStore 7/AssetStore 6/BookImport 11/BookExport 11/MupdfImport 3/MupdfExport 7/BookReader 31）。
- Dart/Flutter：**442/442 All tests passed、27 个测试文件**（新增 `open_temp_cleanup_test.dart`：旧叶删除/父目录保留、近期/未来保留、注册表与删除前复核保护、符号链接 root/doc/leaf 跳过且目标不动、特殊/未知项保留、失败安全、512 上限与多轮清空、路径规范化、启动 post-frame single-flight/dispose 取消、异常复位、resume 6h 节流；扩展 `reader_controller_test.dart`、`reader_scroll_test.dart`、`reader_integration_test.dart`、`reader_ui_test.dart`、`study_controller_test.dart`、`study_ui_test.dart`、`l10n_test.dart`、`performance_foundation_test.dart`）。
- `flutter gen-l10n` 成功；`flutter analyze` **No issues found**；Android bridge 静态校验与脚本 `bash -n` 通过。

## 4. 执行偏差与审查修复闭环（实际）
- **初始计划 vs 实际**：
  - 计划 §1A 原“Select Text/T 切回分页”被 Alpha.15 需求替换为 **保持滚动布局并激活 `textSelect`**；`_selectReaderText` 已激活时早退保留选择；测试断言同步更新。
  - 计划 §2 的“main 后续在 `EditorController.openAsset` 接入 `protectOpenTempPath` 一行”已实际接入在创建目录前，并补 `study_controller_test.dart` 注册保护断言。
  - 计划 §1D 写 `_fitSelectionTextToContent` “await 后复核”；实际为同步回调，无 await，入口复核 mounted/disposed/readOnly 与页面/元素身份（`fitTextElementToContent` 内部再校验写/页/元素/层状态）。
  - 计划 §1C 的 Android 清理实际用两阶段 `Files.walkFileTree` + 有界检查/删除函数 `deleteStagedDirSafely`，失败清理复用同一函数（不使用递归删除）；`scripts/check_android_bridge.py` 静态断言覆盖。
  - 新 ARB 键实际为唯一 `fitTextBox`（Plan 建议名一致）；`markdown_text.dart` 复用 `measureMarkdownText` 无改动。
- **审查发现与修复（均已含在 `e5f546f`）**：
  - A：pointer-down 取消 pending `_anchorTimer`；当前页/手柄选择直接 pin 字段、不滚动/不同步；空白未命中/预检失败/取消/切工具/回滚均恢复待提交锚点同步；选择在指针按住时消失会复位活动手势；同指针在 pending preflight 期间再次点击重置旧手势并开新 generation；控制器在指针按下时清选择会复位手势；非锚点失败清除既有选择，回滚重新调度锚点同步（残余：重排锚点同步为单次去抖重试）；滚动清空手势保护与 `_onScrollChanged` 仅在已有选择时通知；`reader_ui_test` 增补相应回归（包括 200%/横屏/只读/笔记页/真实 gap 拖动与滚轮）。
  - B：加入 `searchNavigationGeneration` 处理同活动索引/单结果回绕重选；无效/清空不递增；`readerSearchMatchPagePoint` 有限/正尺寸校验与 `offsetForPagePointAtReadingLine` NaN/无穷/clamp 防卫；pending 搜索目标在布局切换/dispose/手动滚动清除；纯单测与 UI/集成测试补全。
  - C：`test_helpers.dart` 为 widget 测试默认 no-op `openTempSweep` 避免触碰 host temp；`MeowoApp` 首帧 post-frame、12h 定时、resume ≥6h 节流、single-flight、错误吞掉复位、dispose 取消；清理模块注册表删除前复核、重叠保护、符号链接/特殊项跳过、失败安全；Android 静态断言与失败清理安全删除路径；`open_temp_cleanup_test.dart` 补全。
  - D：`fitTextElementToContent` 的页界/无限画布界 clamp、最小高度 24、只读/隐藏/锁定/非文本守卫、单次历史与 `updateTextElementStyle` 不改高度回归补测；UI 按钮显示条件/只读禁用/360/200%/横屏；l10n 仅新增 `fitTextBox` 验证。

## 5. 最终收尾与验证（已执行，2026-12-20）
- 最终全量 `scripts/verify.sh --bench` **exit 0**（日志 `/tmp/opencode/alpha15-verify.log`）；GTest 97/97（8 套件）、Flutter 442/442（27 文件）、`flutter gen-l10n`、`flutter analyze` No issues found、Android bridge/脚本语法通过。
- Release 基准（Linux x64）：`add_64mib_asset_ms` 115.102358、`create_500_pages_ms` 20.551986、`extract_64mib_asset_ms` 22.990748、`load_20k_strokes_ms` 175.572861、`load_empty_page_in_500_doc_ms` 0.27532、`open_500_page_doc_ms` 2.767018、`save_20k_strokes_ms` 498.921385、`save_single_element_avg_ms` 5.54751804、`peak_rss_mib`/`rss_after_20k_strokes_mib` 144.49609375、`rss_after_500_pages_mib` 11.859375。
- Release 压力 `scripts/stress_large_pdf.sh` **exit 0**（日志 `/tmp/opencode/alpha15-stress.log`）：120 MiB 矢量（`source_bytes` 125830077、`import_ms` 456.848561、`render_svg_ms` 221.998949、`get_page_ms` 0.24324、`export_ms` 227.075557、`exported_pages` 2、`fallback_pages` 0、`output_bytes` 3754、`pages` 2、`peak_rss_mib` 14.13671875、`svg_bytes` 7895、`vector` `svg`、`vector_fallback_reason` `""`、`vector_page_available` true、`vector_pages` 2）；329 MiB（`source_bytes` 344982461、`import_ms` 1168.459449、`render_svg_ms` 0、`get_page_ms` 0.258763、`export_ms` 7.816466、`exported_pages` 2、`fallback_pages` 2、`output_bytes` 12697、`pages` 2、`peak_rss_mib` 14.31640625、`vector` `raster`、`vector_fallback_reason` `large_source_raster`、`vector_page_available` false、`vector_pages` 0）。
- 构建（日志 `/tmp/opencode/alpha15-build-linux.log`、`/tmp/opencode/alpha15-build-android.log`）：Linux `dist/meowo-1.0.0-alpha.15-linux-x64.tar.gz` **42,075,501 B** SHA256 `9ed4913236af8899c794251eeb206f80fd45bdfce583f28937dba0ab6ff3ee73`（顶层 `meowo-1.0.0-alpha.15-linux-x64/bundle/meowo`；解压 `/tmp/opencode/meowo-alpha15-smoke` 8 秒冒烟 exit 124 正常超时无崩溃，仅 Impeller OpenGLESSDF + 无害 GTK 光标主题消息）；Android `dist/meowo-1.0.0-alpha.15-android-arm64.apk` **32,681,646 B** SHA256 `b67b3c9c2fc0a91211358be9de48562e23e79e49e5fc71e647e2eb233f2d3279`（`app.meowo`，versionCode 15/versionName 1.0.0-alpha.15，compileSdk 36/minSdk 31/targetSdk 36，仅 `arm64-v8a`；`libapp.so` 8,389,512 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,661,000 B；Android Debug cert DN `C=US, O=Android, CN=Android Debug`，SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`，SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`；`--verify-only` 静态校验通过；未安装运行；debug 签名内部测试）。
- `dist/` 覆盖为 Alpha.15、旧 Alpha.14 二进制已移除、`dist/SHA256SUMS` 更新且 `sha256sum -c` 通过、`dist/README.md` 由 main 重写（本 docs 工作不改 dist/README.md）。
- 文档同步：`README.md`、`AGENTS.md`、`docs/agent/{README,architecture,format,protocol,ux,testing,decisions,HANDOFF}.md`、本计划、新 `docs/agent/reports/2026-12-20-alpha15-scroll-polish.md`；未保留未填标记或复用旧版本数字；Alpha.14/Alpha.13/Alpha.12/Alpha.11/Alpha.10 历史保留并标注。
- 未验证/残余：真实 Android 设备、Alpha.15 模拟器、`dist/` arm64 APK 实机运行、Android 清理运行期（Kotlin 仅静态断言 + Dart 测试）、Linux 完整人工交互验收、滚动选择/搜索定位/文本适应真机手感与 PSS/帧率；不 push、不发布。代码提交 `f6af1f8`/`e5f546f` 已完成；docs/release 为随后分支 HEAD 本地提交（本计划/报告与长期文档改动在 docs 提交中；`dist/SHA256SUMS` 与 `dist/README.md` 由 main 发布提交跟踪），本地提交后工作区应干净。
