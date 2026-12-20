# HANDOFF · Alpha.14 Rich Markdown & Continuous Scroll（交付/接手入口）

- 更新日期：2026-12-20
- 分支：`feat/alpha11-reading-studio`（基线 Alpha.13 `7a3d064`；Alpha.13 链 `ca65f51` core / `e4a6d87` app / `6e3f71b` docs / `7a3d064` release；本地提交，未 push、未发布）
- 工作目录：`/home/mide/local_playground/Meowo`
- 当前版本：**`1.0.0-alpha.14+14`**（核心 `1.0.0-alpha.14`）
- 代码提交：`62c6b49`（core：`bump core version to Alpha.14`，仅 `src/common/util.h`）、`1032985`（app：`add rich Markdown rendering and continuous scroll reader for Alpha.14`，26 文件 +10,080/-137）；docs/release 为随后分支 HEAD 本地提交（未 push、不发布）
- 交付状态：**Alpha.14 Delivered / Verified**。`scripts/verify.sh --bench` exit 0：Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **97/97（8 套件）**；`flutter gen-l10n`；`flutter analyze` **No issues found**；Flutter **393/393 All tests passed（26 个测试文件，新增 `markdown_text_test.dart`、`reader_scroll_test.dart` 并扩展 reader/audit_ui_dialog/l10n/performance_foundation 测试）**；Release 基准与压力复测 exit 0；Linux/Android release 构建成功，Android APK `--verify-only` 静态校验通过；`dist/` 已覆盖为 Alpha.14（旧 Alpha.13 二进制已移除，`SHA256SUMS` 更新且 `sha256sum -c` 通过，`dist/README.md` 已重写；二进制被 `.gitignore` 忽略，发布提交只跟踪 `dist/README.md` 与 `dist/SHA256SUMS`）。
- **Alpha.14 未在模拟器或真实 Android 设备运行**；真实 Android 设备未验证（无设备）；`dist/` arm64 APK 仅构建 + 静态校验，未安装运行。Alpha.13/Alpha.12 亦未在模拟器/真机运行；Alpha.11 x86_64 审计模拟器 E2E（`testing.md` §5.4）仅为历史证据，不覆盖 Alpha.14。不 push、不发布；本轮未创建会话/模拟器。

---

## 1. 接手前必读

1. `AGENTS.md`（规则、架构速记、测试约定、限制）
2. `README.md`（当前 Alpha.14 最终状态、功能、命令与限制）
3. `docs/agent/README.md`（文档索引/当前状态）
4. `docs/agent/plans/2026-12-20-alpha14-rich-reader.md`（冻结契约 + 最终执行/偏差与审查修复记录）
5. `docs/agent/reports/2026-12-20-alpha14-rich-reader.md`（Alpha.14 交付报告：内容、最终验证/基准/压力/产物、审查修复、偏差与限制）
6. 本文件（契约、文件地图、最终验证/产物、后续事项）
7. `docs/agent/architecture.md`、`format.md`、`protocol.md`、`ux.md`、`testing.md`、`decisions.md`（D-048）
8. 历史参考：`docs/agent/reports/2026-12-20-alpha13-search-polish.md`（Alpha.13 历史，不是当前状态）、`docs/agent/reports/2026-12-20-alpha12-study-pro.md`（Alpha.12 历史）、`docs/agent/reports/2026-12-19-alpha11-reading-studio.md`（Alpha.11 历史）

---

## 2. Alpha.14 交付契约与实现摘要

### 2.1 目标与约束

在保持 **schema v2 严格不变**（无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/文档字段）与**无新增原生 op/C ABI 函数/错误码/白名单项/worker 方法**的前提下：
1. 新增共享富 Markdown 展示层（新直接依赖 `markdown: ^7.3.1` 锁定 7.3.1 BSD-3-Clause，`THIRD_PARTY_NOTICES.md` 已更新为直接依赖 rich canvas/PNG/PDF text layout & preview），让画布、缩略图、PNG、PDF 叠加层与预览一致渲染常用 Markdown，原始 Markdown/几何/字段完全保留；
2. 增加书籍阅读模式连续垂直滚动布局 MVP（`reader.layout` 全局工作区设置，默认仍分页），只读呈现、懒加载、有界资源窗口与锚点提交，保持现有分页行为/测试不变。
全部功能已落地、独立审查修复、测试并随 `62c6b49`/`1032985` 本地提交；docs/release 为随后本地提交，未 push/未发布。

### 2.2 工作流 R：富 Markdown 渲染（`1032985`）

- **模块**：新增 `apps/meowo/lib/features/editor/markdown_text.dart`（纯 Dart/ui/painting，不依赖 widget/BuildContext/网络/异步/文件系统）：`plainTextFromMarkdown`（仍由 `page_painter.dart` 导出，旧输出/行为保留）、不可变 `MarkdownDocument`/`MarkdownBlock`/`MarkdownInline`/`MarkdownFallbackReason`、`parseMarkdownDocument`、`plainTextForSemantics`、`measureMarkdownText`、`paintMarkdownText`、`MarkdownTextPainter`（`shouldRepaint` 全字段比较）。
- **共享绘制**：`page_painter.dart` 的 `paintTextBlock` 签名不变，委托 `paintMarkdownText`；画布静态 Picture、缩略图、`renderPagedPagePng`、`renderInfiniteRegionPng`、`renderPageOverlayPng`（PDF 300 DPI 叠加层）统一富布局；`text_style_dialog.dart` 溢出检测与预览使用共享测量/绘制（`ValueKey('text-style-preview')`，内部宽度溢出修复）；`markdown_dialog.dart` 仍用 `flutter_markdown` 预览但设置 `softLineBreak: true` 匹配画布单换行（有意差异）。无新 l10n 键。
- **渲染子集**：段落/空行/单换行；ATX/Setext 标题 h1–h6（相对基础字号约 1.6/1.4/1.25/1.15/1.08/1.0）；粗体/斜体/粗斜体/删除线；行内代码轻底色；围栏/缩进代码块等宽 + alpha 派生圆角底色/内边距（无语法高亮）；有序/无序/嵌套列表（单行 gutter 按最宽 marker 对齐）；静态任务 `[x]`/`[ ]`；仅块列表项保留父 marker；引用缩进 + alpha 左竖线（嵌套叠加）；水平线；链接仅下划线不可点击/不导航；图片仅渲染 alt 文本，绝不读取 URL/网络/资产；表格按行 ` | ` 扁平化（表头加粗）；原始 HTML/转义/未知子节点按字面文本；footnote definition 语法按字面保留。所有装饰/底色仅从有效文字颜色 alpha 派生，**绝不使用不透明白底**；保留裁剪到 rect、alpha/opacity、对齐、几何、右下角溢出圆点。
- **守卫/兼容**：纯文本段落旧 `_layoutText` 等价 TextPainter 快速路径保持像素/RGBA 兼容；`kMaxRichMarkdownCodeUnits=100000`、`kMaxRichMarkdownNestingDepth=24`、`kMaxRichMarkdownBlocks=6000`、`kMaxRichMarkdownInlineSpans=8192`、预解析守卫（ASCII alnum run >2000、单行列表 marker/缩进链 >96、引用深度 >96、内联分隔符密度 >8192）、有界解析缓存 LRU 24（>16000 单元不缓存，进程内非持久）、纯段落 O(n) 快路径；超限/过深/复杂/解析异常回退旧 `plainTextFromMarkdown` + 单 TextPainter，不崩溃、不丢 raw Markdown。
- **明确不做**：WYSIWYG/光标编辑、可点击链接/任务切换、Markdown 图片/嵌入资产/网络、语法高亮、LaTeX、表格网格列、PDF 矢量/可选中文字层、自动适配文本框、旋转文字；普通大段纯文本仍走旧单 TextPainter 布局。
- **R 审查闭环**：P1 病态输入解析/布局超线性成本 → 预解析守卫 + 纯段落 O(n) 快路径 + span 预算 + LRU；P2 列表 marker/换行与仅块列表顺序、未引用 footnote definitions 被丢弃 → 单行 gutter/最宽 marker、只块子项保留父 marker、footnote 语法按字面；P3 内联合并二次拼接/测试缺口/文本样式预览宽度溢出 → `StringBuffer`、顺序/包裹与像素/语义测试、宽度修复。R 聚焦回归 **86 个测试通过**、`flutter analyze` 干净。

### 2.3 工作流 S：连续垂直滚动阅读（`1032985`）

- **偏好**：`apps/meowo/lib/core/reading_preferences.dart` 新增 `enum ReaderLayout { paged, scroll }`、`readerLayoutSettingKey='reader.layout'`、宽容 `decodeReaderLayout`（缺失/损坏/未知→`paged`）、规范 `encodeReaderLayout`（`paged`/`scroll`）；全局 workspace settings，不在 `.meowo` 快照、不加入 purge 清理、只读不写、写失败吞掉；**默认 `paged`**，现有分页行为/测试不变。
- **UI/菜单/ARB**：书籍阅读模式 More 菜单新增 `reader-layout-toggle`（仅书籍；en `Continuous scroll`/`Paged view`，zh `连续滚动`/`分页阅读`）；仅新增两个 ARB 键 `readerLayoutScroll`/`readerLayoutPaged`（en/zh 同步、仅 `flutter gen-l10n` 生成，不手改）。进入滚动前 UI 先 `flush()` 成功并要求无未保存变更，否则保留分页并显示既有保存失败反馈。
- **几何/呈现**：新增 `apps/meowo/lib/features/editor/reader_scroll_view.dart`：`ReaderScrollMetrics`（`kReaderScrollHorizontalMargin=16`、`kReaderScrollMaxContentWidth=920`、`kReaderScrollPageGap=20`、`kReaderScrollTopPadding/kReaderScrollBottomPadding=80`、`kReaderScrollReadingLineFraction=0.25`；前缀和 + O(log n) 二分；有限/NaN/无穷/零防卫；支持 1–2000 页、可变页尺寸/短横屏/末页底部锚定）；`ReaderScrollView`/`ReaderScrollViewState` 使用自定义 metrics sliver（`SliverMultiBoxAdaptorWidget`/`RenderSliverFixedExtentBoxAdaptor`）只构建视口附近 tiles，远跳/恢复不构造中间页/不加载整本；每页 `RepaintBoundary` + `ReaderPageTile` 静态 `ui.Picture` 缓存（`_ReaderTileSceneKey` 按 page/vector/image token，tile dispose 释放）；PNG 立即显示、SVG 就绪升级；加载/错误占位 + 显式 Retry（不自动循环重试）；搜索高亮/当前命中/链接仅 live overlay（不进入静态 Picture/导出；空 quads 回退搜索安全不画高亮，仍页面级跳转与提示）；内部链接原位跳转/外部链接安全复制弹窗；空白点击切 chrome；初始/恢复定位当前页；页表变更（插入/删除笔记页）重建布局并保持有效锚点；`commitCurrentPage`/`scrollToPage`/`scrollBy` 等 key/回调接口；隐藏 chrome 继续 `ExcludeFocus`/`ExcludeSemantics`/`IgnorePointer`；360×800@200% 与横屏适配。
- **锚点/时间**：当前页由视口 25% 阅读线决定；短/宽页底部边界固定最后页、显式导航目标保持到用户真实滚动；滚动/惯性停止去抖 120 ms 轻量同步（`syncReaderScrollPage`，不产生保存 batch、不每次滚动 `flush()`、仅可写时 best-effort 写 `reading.<docId>`）；窗口索引变化去抖 60 ms 上报 `updateReaderWindow`（不逐帧通知 controller）；外部 controller 页面变化经观察者跳转目标并防重入；切回分页/Annotate/Select Text/T/系统返回/搜索/目录/书签/Page Text/页面导航/前后翻/内部链接/切 tab 等页面相关操作前提交锚点（未缓存时等待异步加载；失败且 `SaveStatus.failed` 阻止/提示）；`Select Text`/`T` 提交并切回分页当前页启用既有文本选择；`Annotate` 提交并退出阅读模式到编辑器；系统返回 UI 等待未缓存锚点提交后再离开。
- **控制器**：`EditorController` 新增 `readerLayout`/`setReaderLayout`（仅书籍/未销毁/变化；进入 scroll 需 clean flush，调用方先 flush；清选择/文本选择/变换/擦除、强制 hand、递增向量/窗口/锚点 generation、清滚动窗口/缓存 desired；回到 paged 清滚动 desired 并调度当前页资源/reader data；仅 `!readOnly` 写设置并吞错）；`peekReaderPage`/`loadReaderPageModel`（在途按 pageId 去重合并 waiters、先 `await Future<void>.value()` 避免 build 中同步 I/O、取消/disposed 丢弃、失败安全、LRU16、滚动时应用窗口资产）；`noteReaderScrollAnchor`；`syncReaderScrollPage`（仅 scroll 活跃/有效范围/非 failed；缓存则同步应用，否则异步加载锚点模型；应用时更新 `_page`/index/cache、清选择/变换、调度 reader data、best-effort 进度，不改页面模型/不产生保存 batch）；`updateReaderWindow`（sanitize/排序/去重/相同早退、窗口代次、缺失页模型加载、资产 retain union + 预取无新 lease、`_scheduleScrollVectors`）；`readerVectorForPage`/`readerLinksForDocumentPage`（经非笔记页 `sourceIndex` 映射，空安全）；独立滚动 `BookVectorCache(maxEntries: 6)`（活跃期望 ≤5 按距锚点排序，分页 `BookVectorCache()` 仍总 3，互不污染）、单在飞 ≤8 页 `render_book_pages_svg` 批合并（期望窗口合并/requestId/generation 防过期/非矢量与笔记页跳过/失败 `markUnavailable` 不重试、不毒化其他页）；离开 scroll/销毁调度分页资源并提交 outgoing 锚点；滚动中编辑快捷键 Ctrl/Cmd+Z/Y/V/Delete/Backspace 禁用；只读全流程可浏览/导航/搜索/链接/目录/Page Text 且无设置写。
- **明确延后**：滚动内缩放/平移/双击/捏合（缩放键忽略）、横屏双页/spread、滚动内文本选择（Select Text/T 回分页）、连续标注/编辑/绘制、页内搜索命中精确滚动、分页/无限画布滚动、按文档布局偏好/跨标签实时同步、自定义主题、重量级离屏预录。
- **S 审查闭环**：P1 远跳/初始恢复构造中间 tiles 与整本页加载、短/宽页最后页不可达或 Next 振荡 → metrics sliver 真正懒构建只建近页、底部锚点/目标 pin；P2 自动重试循环破坏错误态、Retry/直接加载缺资产、离开滚动未调度分页资源/向量、滚动中编辑快捷键生效、切 tab/dispose 丢待提交锚点、系统返回仅 best-effort → 显式 Retry 保留错误态、Retry/直接加载补齐资产、离开/销毁调度分页资源与向量、编辑快捷键 gated、切走/销毁提交 outgoing 锚点、系统返回等待未缓存锚点提交；P3 API 守卫/进入 flush 契约/竞态与 mounted 守卫/测试缺口 → 修复并补测。S 聚焦回归 **155/155 通过**、`flutter analyze` 干净。

### 2.4 测试/协议/数据与保留能力

- C++ 原生未改（`62c6b49` 仅 `kCoreVersion = "1.0.0-alpha.14"`）：无新 op/请求字段/响应字段/错误码/白名单项/worker 方法/C ABI 变化；GTest 仍 **97/97、8 套件**（Workspace 21/DocumentStore 7/AssetStore 6/BookImport 11/BookExport 11/MupdfImport 3/MupdfExport 7/BookReader 31）。
- Dart：新增 `markdown_text_test.dart`（模型/渲染/像素/导出/性能/回退）、`reader_scroll_test.dart`（偏好/几何/边界/二分），扩展 `reader_controller_test.dart`（偏好/窗口/锚点/缓存/失败防护/交互守卫）、`reader_integration_test.dart`（真实 FFI 滚动向量/链接/进度/只读/raster 回退）、`reader_ui_test.dart`（布局菜单/切换/持久化/只读/锚点/链接/搜索/重试/键盘/Annotate/Tab/返回/横屏/200%）、`audit_ui_dialog_test.dart`（富预览/溢出/宽度）、`l10n_test.dart`（新键一致性）、`performance_foundation_test.dart`（合成 500 页 tiles 有界与信息性 timing）。最终 Flutter **393/393、26 文件**。
- 保留 Alpha.13（已存文本搜索回退/`mode`、笔刷预设/最近颜色、异步附件）、Alpha.12（形状/样式/多选/背景/异步资产与目录/worker 只读回退）、Alpha.11（阅读工作台/搜索/目录/书签/页面导航/进度）。schema v2 不变；`reading.*`/`bookmarks.*`/`editor.recentColors`/`reader.layout` 仅工作区 settings、不在 `.meowo` 快照（后两者全局键、不加入 purge 清理）；无新原生错误/ABI 风险。

---

## 3. 文件地图

### 3.1 新增源文件/测试/文档

- Dart：`apps/meowo/lib/features/editor/markdown_text.dart`、`apps/meowo/lib/features/editor/reader_scroll_view.dart`
- 测试：`apps/meowo/test/markdown_text_test.dart`、`apps/meowo/test/reader_scroll_test.dart`
- 文档：`docs/agent/plans/2026-12-20-alpha14-rich-reader.md`（由规划稿更新为 Completed/Delivered）、`docs/agent/reports/2026-12-20-alpha14-rich-reader.md`、本文件；长期文档 `README.md`、`AGENTS.md`、`docs/agent/{README,architecture,format,protocol,ux,testing,decisions}.md` 已同步

### 3.2 修改文件（已包含在提交）

- 原生（`62c6b49`）：`packages/meowo_core/native/src/common/util.h`（`kCoreVersion = "1.0.0-alpha.14"`，1 文件）
- Dart/配置/测试（`1032985`，26 文件 +10,080/-137）：
  - 依赖/许可：`apps/meowo/pubspec.yaml`（`version: 1.0.0-alpha.14+14`、`markdown: ^7.3.1`）、`apps/meowo/pubspec.lock`（锁定 7.3.1）、`THIRD_PARTY_NOTICES.md`（`markdown` 行更新为直接依赖 rich canvas/PNG/PDF text layout and preview）
  - 核心库副本：`apps/meowo/android/app/src/main/jniLibs/arm64-v8a/libmeowo_core.so`（Alpha.14 核心版本重建，大小仍 11,661,000 B）
  - Dart 实现：`apps/meowo/lib/core/reading_preferences.dart`、`apps/meowo/lib/features/editor/{editor_controller,editor_screen,markdown_dialog,markdown_text,page_painter,reader_scroll_view,reader_ui,text_style_dialog}.dart`
  - 本地化：`apps/meowo/lib/l10n/app_en.arb`、`app_zh.arb` 各新增 2 键；`apps/meowo/lib/l10n/generated/{app_localizations,app_localizations_en,app_localizations_zh}.dart` 仅由 `flutter gen-l10n` 生成（不手改）
  - 测试：`apps/meowo/test/{audit_ui_dialog,markdown_text,l10n,performance_foundation,reader_controller,reader_integration,reader_scroll,reader_ui}_test.dart`
- 文档（本轮同步）：见 §3.1
- 产物（不在文档编辑范围；已由 main 真实构建并更新）：`dist/meowo-1.0.0-alpha.14-linux-x64.tar.gz`、`dist/meowo-1.0.0-alpha.14-android-arm64.apk`、`dist/SHA256SUMS`、`dist/README.md`；旧 Alpha.13 tar/apk 已移除；二进制被 `.gitignore` 忽略。

### 3.3 关键参考位置

- 富 Markdown：`apps/meowo/lib/features/editor/markdown_text.dart`（模型/解析/守卫/缓存/布局/绘制/`MarkdownTextPainter`）；调用与导出 `page_painter.dart`（`paintTextBlock`、导出 `plainTextFromMarkdown`）；对话框预览 `markdown_dialog.dart`（`softLineBreak: true`）、`text_style_dialog.dart`（`measureMarkdownText`/`MarkdownTextPainter`/`text-style-preview`）；测试 `markdown_text_test.dart`、`audit_ui_dialog_test.dart`、`performance_foundation_test.dart`。
- 连续滚动：`apps/meowo/lib/core/reading_preferences.dart`（`ReaderLayout`/`reader.layout`）；`apps/meowo/lib/features/editor/reader_scroll_view.dart`（`ReaderScrollMetrics`/`ReaderScrollViewState`/`ReaderPageTile`/sliver/timers）；`editor_controller.dart`（`readerLayout`/`setReaderLayout`/`peekReaderPage`/`loadReaderPageModel`/`noteReaderScrollAnchor`/`syncReaderScrollPage`/`updateReaderWindow`/`readerVectorForPage`/`readerLinksForDocumentPage`/`_scrollVectors`/`maxScrollVector*`/`maxVectorBatchPages`）；`editor_screen.dart`（`reader-layout-toggle` 回调/锚点提交/键盘/Select Text/Annotate/返回）；`reader_ui.dart`（`onToggleReaderLayout` + 菜单项）；测试 `reader_scroll_test.dart`、`reader_controller_test.dart`、`reader_integration_test.dart`、`reader_ui_test.dart`。
- 既有只读/worker/引擎保留：`apps/meowo/lib/data/repository.dart`、`apps/meowo/lib/features/editor/{asset_cache,book_vector,page_thumbnail_cache}.dart`、`packages/meowo_core/native/src/{workspace,book_ops,mupdf_reader}.*`（Alpha.14 未改）。
- 测试说明/覆盖：`docs/agent/testing.md` §1–§3；交付报告 §1–§4。

---

## 4. 最终验证与产物（2026-12-20，已实测）

日志：`/tmp/opencode/alpha14-verify.log`、`/tmp/opencode/alpha14-stress.log`、`/tmp/opencode/alpha14-build-linux.log`、`/tmp/opencode/alpha14-build-android.log`、`/tmp/opencode/meowo-alpha14-smoke.log`；冒烟目录 `/tmp/opencode/meowo-alpha14-smoke`。

### 4.1 门禁与测试

- `scripts/verify.sh --bench` **exit 0**：Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **97/97 tests、8 suites**（Workspace 21、DocumentStore 7、AssetStore 6、BookImport 11、BookExport 11、MupdfImport 3、MupdfExport 7、BookReader 31）；`flutter gen-l10n`；`flutter analyze` **No issues found**；Flutter **393/393 All tests passed（26 个测试文件）**（新增 `markdown_text_test.dart`、`reader_scroll_test.dart`，扩展 `reader_controller_test`、`reader_integration_test`、`reader_ui_test`、`audit_ui_dialog_test`、`l10n_test`、`performance_foundation_test`）。
- 独立审查聚焦回归：R **86 个测试通过**、S **155/155 通过**，两者 `flutter analyze` 干净；均不替代最终 393/393 全量门禁。
- 历史 Alpha.13 为 GTest 97/97、Flutter 309/309（24 文件）；Alpha.12 为 GTest 86/86、Flutter 278/278（23 文件）；Alpha.11 为 GTest 83/83、Flutter 218/218（实际 20 个测试文件；旧 21 文件记录为历史误差）；不得作为 Alpha.14 结果。

### 4.2 Release 基准（`scripts/verify.sh --bench` / `scripts/bench.sh`，Release，Linux x64）

`create_500_pages_ms` 21.625671；`open_500_page_doc_ms` 2.893206；`load_empty_page_in_500_doc_ms` 0.289863；`save_20k_strokes_ms` 503.797379；`load_20k_strokes_ms` 178.863053；`save_single_element_avg_ms` 5.85091046；`add_64mib_asset_ms` 119.126458；`extract_64mib_asset_ms` 23.294441；`rss_after_500_pages_mib` 11.921875；`rss_after_20k_strokes_mib` / `peak_rss_mib` 144.55859375 MiB（含测试 JSON 夹具）。

### 4.3 Release 压力（`scripts/stress_large_pdf.sh`，exit 0）

- 120 MiB 源（`source_bytes` 125,830,077）：`import_ms` 432.152681、`render_svg_ms` 204.992407、`get_page_ms` 0.240165、`export_ms` 205.167895、`exported_pages` 2、`fallback_pages` 0、`output_bytes` 3,754、`pages` 2、`peak_rss_mib` 14.04296875、`svg_bytes` 7,895、`vector` `svg`、`vector_pages` 2。
- 329 MiB 源（`source_bytes` 344,982,461）：`import_ms` 1117.580803、`render_svg_ms` 0、`get_page_ms` 0.27092、`export_ms` 7.502425、`exported_pages` 2、`fallback_pages` 2、`output_bytes` 12,697、`pages` 2、`peak_rss_mib` 14.26171875、`vector` `raster`、`vector_fallback_reason` `large_source_raster`、`vector_pages` 0。

### 4.4 发布产物（`dist/`，本地构建；未 push/未发布）

- 版本：`1.0.0-alpha.14+14`，core `1.0.0-alpha.14`；旧 Alpha.13 tar/apk 已移除；`dist/SHA256SUMS` 已更新且 `sha256sum -c` 通过；`dist/README.md` 已重写为 Alpha.14；二进制由 `.gitignore` 忽略，发布提交只跟踪 README+SHA。
- Linux：`dist/meowo-1.0.0-alpha.14-linux-x64.tar.gz`，**42,040,726 B**，SHA256 **`ae3b4fb5f8a2a11e31fd4186f447321a1b164c866a3804d37690e7b3f4e2fbe2`**；顶层 `meowo-1.0.0-alpha.14-linux-x64/bundle/meowo`；`scripts/build_linux_app.sh` 成功；解压到 `/tmp/opencode/meowo-alpha14-smoke` 后 `timeout 8s bundle/meowo` 退出 124（正常超时）无崩溃，日志仅 Impeller OpenGLESSDF 后端提示与无害 GTK 光标主题消息；**非完整人工交互验收**。
- Android：`dist/meowo-1.0.0-alpha.14-android-arm64.apk`，**32,616,106 B**，SHA256 **`4fe1a65174eb9b5657784ac622e675e391314cb89191da5cc2c5942de133fb60`**；包名 `app.meowo`，versionCode 14 / versionName 1.0.0-alpha.14，minSdk 31 / targetSdk 36 / compileSdk 36，仅 `arm64-v8a`；`libapp.so` 8,323,976 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,661,000 B；Android Debug 证书 DN `C=US,O=Android,CN=Android Debug`，SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`、SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`、MD5 `85c9628a7275923d0f30d6a55b812e63`；`scripts/build_android_apk.sh --verify-only` 通过（仅静态校验；未安装运行；debug 签名内部测试，不能用于商店）。
- **未验证范围**：真实 Android arm64 设备未验证（无设备）；Alpha.14 未在模拟器运行；`dist/` arm64 APK 仅构建+静态校验；Linux 仅 8 秒冒烟；Alpha.11 x86_64 审计模拟器 E2E 与 Alpha.12/Alpha.13 历史验证仅历史（`testing.md` §5.4）；富 Markdown/连续滚动真机渲染帧率、滚动流畅度/PSS/手感未实测。

---

## 5. 后续事项（Phase 2 backlog，保持 schema v2）

1. 真实 Android 设备验收：连接真机按 `docs/agent/testing.md` §4 执行，优先 Alpha.14 补充清单（富 Markdown 画布/缩略图/PNG/PDF 叠加层/预览一致、透明叠加层/装饰 alpha/回退/性能；连续滚动布局切换/默认分页/全部页可达/懒加载远跳/锚点与返回等待/只读无设置写入/Retry/链接/搜索回退/Annotate/Select Text/快捷键/360@200%/横屏）及 Alpha.13 历史补充清单（已存文本搜索回退/笔刷预设与最近颜色/异步附件）与 Alpha.12/Alpha.11/Alpha.10 回归；未执行项保持未验证，不用自动测试或历史模拟器结果替代。
2. `meowo-open` 临时目录清理策略（Alpha.13 明确延后：外部 viewer 可能仍持有、Android 二次 staging、既有失败提取测试期望保留；需评估安全回收时机与引用保护）。
3. 富 Markdown 可选增强（若负责人要求）：WYSIWYG/可点击链接/任务交互/内嵌图片/语法高亮/LaTeX/表格网格/PDF 矢量文字（需评估 schema/安全/原生与导出语义，当前明确不做）；大文档/复杂 Markdown 真机性能优化；`flutter_markdown` 对话框预览是否统一共享富渲染（当前保持 `softLineBreak: true` 预览差异）。
4. 连续滚动可选增强（若负责人要求）：滚动内缩放/双页横屏、滚动内文本选择与连续标注（需重新设计只读/编辑契约与锚点/保存安全）、页内搜索命中精确滚动、按文档布局偏好/跨标签同步、自定义主题、离屏预录/渲染压力基准；当前均明确延后，真机滚动帧率/PSS 仍需测量。
5. 其他可选增强：已存文本搜索语义增强（Unicode 大小写/多语言/高亮，需评估与矢量语义差异/schema/协议影响，当前不做）、大资料库/搜索延迟基准、形状填充/端点/顶点编辑、选区编组/旋转/翻转、真实设备长时间稳定性与压感/延迟/完整掌拒、覆盖率/fuzz/独立安全审计、完整 AGPL 文本与许可证包。
6. 不新开会话/模拟器；不 push、不发布；不改生成 l10n；schema v2 不变。

---

## 6. 模拟器状态与清理（未在本轮执行）

- Alpha.14 未启动/使用任何模拟器（Alpha.13/Alpha.12 亦未使用）；当前模拟器均停止（Alpha.11 交付后主 `emulator-5554` 与第二个 AVD `meowo-audit-b` 已停止，`adb devices` 为空，无 qemu/flutter_tester 残留；AVD `meowo-audit`、系统镜像与 `/tmp/opencode/{meowo-emulator,emulator-qa,audit-*,alpha11-avd,alpha11-qa}` 保留）。
- Alpha.11 x86_64 审计模拟器 E2E（`testing.md` §5.4，证据 `/tmp/opencode/meowo-emulator/alpha11-shots/`）仅为 Alpha.11 历史，**不是 Alpha.14 结果**。
- 如需清理按 `docs/agent/testing.md` §5.2；不要误删 `dist/`、真实构建产物或仓库文件；清理前确认无其他 AVD 使用同一镜像。Alpha.14/Alpha.13 日志与冒烟目录确认不再需要后可单独清理。

---

## 7. 已知限制与风险

- **验证/产物**：真实 Android 设备未验证；Alpha.14 未模拟器运行；`dist/` arm64 APK 仅构建+静态校验，未安装运行；Linux 仅 8 秒冒烟；APK debug 签名内部测试不能用于商店；不 push/不发布。
- **富 Markdown（Alpha.14）**：仅展示层；不支持 WYSIWYG/光标编辑、可点击链接/任务切换、Markdown 图片/嵌入资产/网络、语法高亮、LaTeX、表格网格列、PDF 矢量/可选中文字层、自动适配文本框、旋转文字；普通大段纯文本仍走旧单 TextPainter 布局；极端内联/病态输入（>100k UTF-16 单元、深度 24、6000 块、span 8192、预解析守卫、解析异常）回退旧 `plainTextFromMarkdown` 纯文本投影；解析缓存进程内有界 LRU 24（>16000 单元不缓存，非持久化）；Markdown 对话框预览 `softLineBreak: true` 为有意差异；表格退化为按行 ` | ` 扁平文本；装饰/底色仅从文字颜色 alpha 派生，不使用不透明白底；无真机/模拟器渲染性能测量；原始 Markdown/几何/schema 不变。
- **连续滚动阅读（Alpha.14）**：仅书籍阅读模式、按宽度适配、只读呈现；无滚动内缩放/平移/双击/捏合（缩放键忽略）、无横屏双页/spread、无滚动内文本选择（Select Text/T 切回分页当前页）、无连续标注/编辑/绘制、无页内搜索命中精确滚动、无分页/无限画布滚动、无按文档独立布局/跨标签实时同步/自定义主题/重量级离屏预录；锚点去抖 120 ms/窗口 60 ms，未缓存锚点系统返回/Annotate/切回分页需等待异步提交；保存失败/未保存变更阻止进入滚动，离开失败提示并保留当前页；`reader.layout` 为全局工作区设置（`paged`/`scroll`，缺失/损坏/未知→`paged`，不在 `.meowo` 快照/不加入 purge 清理/只读不写/写失败吞掉）；独立滚动矢量缓存 maxEntries 6 active≤5，分页仍总 3；滚动流畅度/PSS/锚点体感未在真机/模拟器测量；无新的原生变更/模式。
- **阅读工作台/书内搜索（Alpha.11–Alpha.13 保留）**：结构化目录/实时文本层/选择/链接仍仅未加密矢量 PDF 且源 ≤128 MiB（`vector=="svg"`、`book_source` 0<size≤128 MiB）；EPUB、加密（含 owner-only）、>128 MiB PDF 走 PNG 并返回不可用 `reason`/`vector_unavailable`（不尝试密码）。Alpha.13 已存文本搜索回退仅扫描导入时保存的非笔记源页 `text_content`（≤256 KiB/页，NULL/非法 UTF-8 清理截断），仅 ASCII A–Z 大小写折叠、Unicode 空白/控制符折叠单空格、字面量 KMP 页内不重叠；`quads: []` 无坐标/页内高亮，不跨页，不搜笔记页/正文/标题/作者/附件名/批注/注释/表单，无正则/通配/OCR；无存储文本返回 `vector_unavailable`（`Book has no stored searchable text`）；矢量合格源打开/渲染失败保持原错误不静默回退；取消不返回部分命中。**无 OCR**（扫描/图片页无文本层/搜索命中/选择）；外部 URL 只显示/复制不自动打开；Page Text 仅显示导入存储的 `text_content`（可能为空；含 raster/EPUB 导入提取文本，非 OCR/实时文本层）；资料库搜索仍包含导入提取文本。
- **笔刷预设/最近颜色（Alpha.13 保留）**：固定内置 4 项（无自定义预设编辑）；应用预设只更新当前笔/荧光笔槽位 color/width，不切工具/shapeKind、不改压力曲线/透明度/历史/保存状态、不写最近颜色；`editor.recentColors` 为工作区全局设置（≤8 个不透明色/≤256 B 紧凑 JSON v1），损坏宽容清空、只读不写、设置失败吞掉且不影响绘制/保存/历史/通知，非不透明色不记录/不持久化，不实时跨标签同步，不加入 purge 清理，不在 `.meowo` 快照；对话框按工具仅显示相应预设（笔/荧光笔），不新增可见 `pt` 文本（宽度在语义 value）。
- **异步附件/面板（Alpha.13 保留）**：`listAssetsAsync` 只读 worker 允许（不在 `_workerWriteOps`），`deleteAssetAsync`/`delete_asset` 在 `_workerWriteOps` 只读仓库前置拒绝、原生仍校验；同步 API 保留；畸形响应 `bad_core`；附件面板加载/错误/重试保留旧行、`save_failed` 阻止读取陈旧元数据、删除确认/复核/flush/竞态错误本地化、busy/opening 禁用与进度；`openAsset` 每次唯一 `meowo-open/<docId>/<uuid>/<safeName>` 尚无清理策略（外部 viewer 可能仍持有/Android 二次 staging/既有测试期望保留失败目录，明确延后）。
- **形状/样式/多选/背景（Alpha.12 保留）**：形状是普通折线 `StrokeElement`，无填充、无端点/手柄/顶点编辑、无虚线/阴影，箭头靠 retraced 折线；画布最小拖拽长度随缩放自适应（`max(2.0, 4.0/scale)`）且切页按页面身份取消；文本字号控制器 clamp `4..200`、UI 滑杆 `8..72`，行高 `1..3`、透明度控制器与 UI 均 `0..1`（UI 百分比滑杆 20 档）；正文样式不支持 book 源页与 infinite（`body_no_book_source`）；book 源页背景不可改（`book_source_immutable`），仅笔记页可改；additive 套索并集（仅点选切换成员）；对齐 ≥2、分布 ≥3、z-order 仅所属图层内；无跨页多选/编组。
- **数据/兼容**：`.meowo` 与 workspace 仍 schema v2，无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind；`reading.*`/`bookmarks.*`/`editor.recentColors`/`reader.layout` 仅 workspace settings，不在 `.meowo` 快照；`reading.*`/`bookmarks.*` purge 后 best-effort 清理、trash/restore 保留；`editor.recentColors`/`reader.layout` 不加入 purge 清理；损坏设置宽容处理；旧 Alpha 工作区自动归档不迁移。
- **异步/缓存/只读**：`extractAssetAsync` 复用只读 `extract_asset` worker（只读允许，同步 `extractAsset` 保留）；`openAsset` 每次唯一 `meowo-open/<docId>/<uuid>/<safeName>` 尚无清理策略（可能累积）；缩略图按页失效仅 dispose 全清；原生 `asset_corrupt` 提取正/负路径由原生 GTest 覆盖（保留已有目标、清理临时文件），Dart `extractAssetAsync` 集成覆盖缺失/目录/符号链接目标/只读提取，未单独构造损坏 BLOB；只读 worker 回退在只读目录/文件带 `-wal/-shm` 时仍可能 `workspace_unavailable`（不丢 WAL 帧、不触碰 sidecar）；widget 测试用 `SyncCatalogRepository` 同步目录读取，生产异步路径由 repository/workspace 测试覆盖；高亮 source-over 仅在 Alpha.10 模拟器历史复测，真机未复测；核心部分警告/回退原因仍有兼容/历史字符串（已映射已知模式）。
- **其他**：Markdown 预览对话框仍使用 `flutter_markdown`（`softLineBreak: true`），画布/导出/样式预览用 Alpha.14 共享富绘制；基础掌拒仅活动笔/鼠标忽略 touch；无覆盖率/fuzz/独立安全审计；未包含完整 AGPL-3.0 文本/最终依赖许可证包；未做完整 TalkBack/键盘审计。
- 详见 `docs/agent/README.md`、`docs/agent/reports/2026-12-20-alpha14-rich-reader.md` 与历史 `docs/agent/reports/2026-12-20-alpha13-search-polish.md`、`docs/agent/reports/2026-12-20-alpha12-study-pro.md`。

---

## 8. 新窗口/接手开始清单

1. `git status --short`（docs/release 为随后本地提交，`dist/` 已为 Alpha.14，不修改旧哈希记录）、`git branch --show-current`（`feat/alpha11-reading-studio`）、`git log --oneline -8`（应见 `1032985`、`62c6b49`、`7a3d064`、`6e3f71b`、`e4a6d87`、`ca65f51` 及后续 docs/release 提交）。
2. 检查 README.md、AGENTS.md、docs/agent 下 Alpha.14 状态/计数/产物/提交一致，且无未填的 Alpha.14 标记或旧版本当前状态残留。
3. 阅读 `README.md`、`AGENTS.md`、本文件、`docs/agent/reports/2026-12-20-alpha14-rich-reader.md`、`docs/agent/plans/2026-12-20-alpha14-rich-reader.md`、`docs/agent/testing.md` §1–§6。
4. 不把 Alpha.13/Alpha.12/Alpha.11/Alpha.10 历史数字、模拟器 E2E、旧 dist 哈希当作 Alpha.14 结果；不 push/不发布；不新开窗口/模拟器；不改生成 l10n；schema v2 不变；真实 Android 设备/Alpha.14 模拟器与 Linux 完整交互验收仍待负责人执行。
