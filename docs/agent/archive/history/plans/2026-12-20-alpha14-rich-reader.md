# 2026-12-20 · Alpha.14 — 富 Markdown 渲染与连续垂直滚动阅读（冻结契约 + 最终执行记录）

- 状态：`Completed / Delivered（Alpha.14 已交付并完成最终验证；本地提交，未 push、未发布）`
- 基线：`feat/alpha11-reading-studio` · Alpha.13 末次提交 `7a3d064`（核心 `ca65f51`、应用 `e4a6d87`、文档 `6e3f71b`、发布 `7a3d064`）
- 最终版本：`1.0.0-alpha.14+14`（核心 `1.0.0-alpha.14`）
- 最终代码提交：`62c6b49`（`feat(core): bump core version to Alpha.14`，仅 `src/common/util.h`）、`1032985`（`feat(app): add rich Markdown rendering and continuous scroll reader for Alpha.14`，26 文件 +10,080/-137）；docs/release 为随后分支 HEAD 本地提交（无 push/发布）
- 用户指令：保持当前会话持续向前（不许停），不开新窗口/新会话，不 push、不发布；每个改动必须有真实测试/证据，禁止夸大真机或未执行验证。

## 0. 总则

- `.meowo`/workspace 仍为 **schema v2**：无新表、列、索引、FTS、迁移、持久缓存、sidecar、元素 kind 或 C ABI 变化；最终实现确认无新增原生 op/错误码/白名单项/worker 方法，`62c6b49` 仅更新 `kCoreVersion`。
- 两个并行实现工作流（R 富 Markdown、S 连续滚动）各自只写拥有文件，未使用 `git reset/stash/checkout` 或覆盖并发改动；不提交、不 push、不开模拟器/新会话。
- ARB 全部同时改 `app_en.arb` 与 `app_zh.arb`（键/占位符一致），`lib/l10n/generated/` 仅通过 `flutter gen-l10n` 生成；实际仅连续滚动新增 2 键 `readerLayoutScroll`/`readerLayoutPaged`，R 无新键。
- 既有分页行为/文案/唯一 key/tooltip/只读 LayersPanel 无菜单/隐藏 reader chrome 焦点排除等约束保持；默认仍为分页布局。
- 收尾实际执行：两工作流完成后由 main 独立审查 R/S 并修复全部发现，随后核心/应用版本升级与代码提交，执行全量 `scripts/verify.sh --bench`、压力测试、Linux/Android 构建与校验、`dist/` 覆盖；文档/报告/计划状态回填并随后本地提交（未 push）；最终状态与局限见 §4 及 `reports/2026-12-20-alpha14-rich-reader.md`。

## 1. 工作流 R：富 Markdown 渲染（画布 / 缩略图 / PNG / PDF 叠加层）— 已交付

### 1.1 现状与目标（契约）
- 原所有页面绘制（`page_painter.dart` 的 `paintTextBlock`）把 `TextElement.markdown` / `BodyText.markdown` 经 `plainTextFromMarkdown` 退化为纯文本；仅 Markdown 编辑器预览有格式。
- 目标：不改已保存原始 Markdown 字符串、几何、控制器、schema、原生代码与本地化键，将 `paintTextBlock` 内部替换为共享富 Markdown 绘制模块，使画布、缩略图、PNG 导出与 PDF 叠加层（300 DPI 栅格化）呈现一致格式。
- 直接依赖 `markdown: ^7.3.1` 到 `apps/meowo/pubspec.yaml` 同步 `pubspec.lock`；`THIRD_PARTY_NOTICES.md` 更新。

### 1.2 渲染范围（GFM 子集，preserve raw data）
- 支持：段落/空行与单换行；ATX/Setext 标题 h1..h6（相对基础字号约 1.6/1.4/1.25/1.15/1.08/1.0）；`**strong**`、`*em*`、粗斜体、`~~del~~`；行内 `code` 轻底色；围栏/缩进代码块等宽 + alpha 派生圆角底色/内边距（无语法高亮）；有序/无序/嵌套列表单行 gutter 按最宽 marker 对齐；静态任务列表 `[x]`/`[ ]`；仅块列表子项保留父 marker；引用缩进 + alpha 左侧竖线（嵌套叠加）；水平线；链接仅下划线（不可点击/不导航）；图片仅 alt 文本（绝不读取 URL/网络/嵌入资产）；表格按行扁平 ` | ` 分隔（表头加粗）；原始 HTML/转义/未知内联按字面文本；footnote definitions 按字面保留。
- 段落内单个换行保留为换行；`markdown_dialog.dart` 的预览设置 `softLineBreak: true` 保持一致（有意差异并记录）。
- 明确不做：WYSIWYG/光标编辑、可点击链接/任务勾选、Markdown 图片/嵌入资产/网络、语法高亮、LaTeX、表格网格对齐、PDF 可选矢量/文本层、自动适配框、旋转文字。

### 1.3 共享绘制模块与性能/兼容（实际完成）
- 新增纯 Dart/ui/painting `apps/meowo/lib/features/editor/markdown_text.dart`（无 BuildContext/widget/网络/异步）：`MarkdownDocument`/`MarkdownBlock`/`MarkdownInline`/`MarkdownFallbackReason`、`parseMarkdownDocument`、`plainTextFromMarkdown`（仍由 `page_painter.dart` 导出且旧输出/行为不变）、`plainTextForSemantics`、`measureMarkdownText`、`paintMarkdownText`、`MarkdownTextPainter`。
- `package:markdown` GFM AST：`ExtensionSet.gitHubFlavored` 去除 footnote definition 解析语法（未引用 footnote definitions 按字面保留），`encodeHtml: false`。
- 布局：块按 `rect.width` 减缩进布局，基础 `fontSize`/`lineHeight`/`TextAlign`/ltr 沿用既有语义；有效颜色 `color.withValues(alpha: (color.a * opacity).clamp(...))`；块间距与字号*行高成比例；标记/引用竖线占 gutter；代码底色/行内底色/链接下划线与所有装饰仅从文字颜色派生 alpha，**不使用不透明白色底**（保持源页叠加透明性）；裁剪到原 rect；内容超过 rect 底部 0.5 时保留右下角溢出圆点（accent、半径 3.5、按 opacity、位置不变）。
- 纯文本快速路径：等价单个无样式段落的输入走与旧 `_layoutText` 完全相同的 TextPainter 配置，保持纯文本像素/RGBA 兼容；`paintTextBlock` 签名不变委托共享富绘制；`paintBody` 无限画布/空 body 跳过等语义保持；可见性裁剪 `visualElementBounds.inflate(24)`、opacity<=0.01 跳过、几何 bounds 不变；静态 Picture 不逐帧重排。
- 守卫/回退：`kMaxRichMarkdownCodeUnits=100000`、嵌套深度 24、块数 6000、内联 span 预算 8192、预解析守卫（ASCII alnum run >2000、单行重复列表 marker/缩进链 >96、引用深度 >96、内联分隔符密度 >8192）、有界解析缓存 LRU 24（>16000 代码单元不缓存，进程内）、纯段落 O(n) 快路径；超限/过深/过复杂/解析异常回退旧 `plainTextFromMarkdown` 单 TextPainter，不崩溃、不丢数据。
- `text_style_dialog.dart` 溢出检测与预览使用共享富测量/绘制（`ValueKey('text-style-preview')`，内部宽度溢出修复），保留既有键/语义/溢出提示/360×800@200% + 640×340 横屏滚动。
- 测试 `apps/meowo/test/markdown_text_test.dart`（新增）：模型/内联/列表/任务/引用/表格/图片 alt/HTML 字面/转义/围栏/空/超阈值/守卫/缓存/异常回退、纯文本快速路径全 RGBA 一致性、富文本 vs 纯文本差异/无原始标记/标题更高/对齐位移/代码底色/列表引用 gutter/透明度 0/0.5/溢出点/裁剪/透明 alpha 0/1000 块安全、`renderPagedPagePng`/`renderInfiniteRegionPng`/`renderPageOverlayPng` 与 `PdfExportJob` smoke、既有 `plainTextFromMarkdown` 断言回归；扩展 `audit_ui_dialog_test.dart`（富预览像素/溢出/宽度/360@200% 横屏）与 `performance_foundation_test.dart`。无新 l10n 键。

### 1.4 R 独占文件（实际）
- `apps/meowo/pubspec.yaml`、`pubspec.lock`、`THIRD_PARTY_NOTICES.md`（仅 markdown 直接依赖同步）
- 新 `apps/meowo/lib/features/editor/markdown_text.dart`
- 修改 `apps/meowo/lib/features/editor/{page_painter,text_style_dialog,markdown_dialog}.dart`
- 新 `apps/meowo/test/markdown_text_test.dart`；扩展 `audit_ui_dialog_test.dart`、`performance_foundation_test.dart`
- 未触碰 controller/models/repository/native/其他 UI/ARB/generated l10n/dist/plan；与 S 文件无重叠。

### 1.5 R 审查与修复（已关闭）
- P1 病态输入在 100k 守卫下仍存在解析/布局超线性成本 → 预解析守卫 + 纯段落 O(n) 快路径 + 内联 span 预算 + 有界缓存。
- P2 列表 marker 与包裹块换行/顺序、未引用 footnote definitions 被丢弃 → 单行 gutter 按最宽 marker 对齐、仅块子项保留父 marker、footnote definition 语法按字面保留。
- P3 内联合并二次拼接、仅块列表顺序、测试缺口、文本样式预览宽度溢出 → `StringBuffer` 合并、顺序/包裹测试、语义/像素断言、内部宽度修复。
- R 聚焦回归 **86 个测试通过**，`flutter analyze` 干净；最终全量门禁见 §3/§4。

## 2. 工作流 S：连续垂直滚动阅读（书籍阅读模式 MVP）— 已交付

### 2.1 核心结论与范围（契约）
- 独立懒加载只读滚动呈现 + 多页资源窗口；未将 `CanvasView` 塞进 `ListView`，未在滚动回调调用 `controller.goToPage(index)`。
- MVP：仅 `book`、仅 `readerMode`、按宽度适配垂直滚动、只读呈现；支持搜索高亮、链接导航、内部外部跳转、进度/恢复、目录/书签/Pages/前后翻页跳转、静态 Picture 缓存与错误重试。
- 延后：滚动缩放/平移（忽略 pinch/Ctrl+滚轮/±/0/双击）、横屏双页/spread、滚动内文本选择（Select Text 或 T 切回分页并激活现有选择）、连续标注/编辑/绘制、`paged`/`infinite` 文档滚动、页内搜索命中精确滚动、按文档独立布局、跨标签实时同步、自定义主题、重量级离屏预录（未做测量需求）。
- 默认布局保持 `paged`，现有分页行为/测试不变；仅书籍阅读模式可选布局。

### 2.2 偏好与 Controller API（实际）
- `core/reading_preferences.dart`：`enum ReaderLayout { paged, scroll }`、`readerLayoutSettingKey = 'reader.layout'`、`decodeReaderLayout`（仅 `'scroll'` 为 scroll，缺失/非法/损坏 → `paged`）、`encodeReaderLayout`（`'paged'`/`'scroll'`）。全局工作区设置，不在 `.meowo`、不加入 purge 清理、只读不写、写失败吞掉默认回退且不破坏阅读。
- `EditorController`：`readerLayout` getter；`setReaderLayout`（仅书籍；进入 scroll 拒绝 failed/pending；写设置仅 `!readOnly` 且 try/catch；清选择/文本选择/变换/擦除、强制 hand、generation/窗口/滚动缓存清理；回 paged 调度当前页资源与 reader data）；`peekReaderPage`；`loadReaderPageModel`（异步有界读取、在途去重合并 waiters、先让出事件循环、取消/disposed 丢弃、失败不污染/不越界、LRU16、滚动时应用窗口资产）；`noteReaderScrollAnchor`；`syncReaderScrollPage`（有效范围/保存非 failed/scroll 活跃；缓存同步应用，否则异步加载；更新当前页/缓存/清理选择/调度 reader-data/best-effort `reading.<docId>`；不产生保存 batch、不每次滚动 flush）；`updateReaderWindow`（窗口代次/去重、缺失页模型加载、资产 retain union/预取无新 lease、独立 `BookVectorCache(maxEntries: 6)` 活跃期望 ≤5 按距锚点排序而分页仍 3、缺失源页合并单次 ≤8 页 `renderBookPagesSvg` 批、单在飞/期望窗口合并、陈旧 generation/requestId 丢弃、非矢量/笔记页跳过、失败标记不可用不重试、不毒化其他页）；`readerVectorForPage`/`readerLinksForDocumentPage`（笔记页映射/空安全）；离开 scroll/dispose 提交 outgoing 锚点并调度分页资源/向量；滚动中禁用编辑快捷键。
- 进入滚动前需 `flush()` 成功且无未保存变更，否则 UI 保持分页并显示既有保存失败反馈；`Select Text`/`T` 提交锚点切回 paged 当前页启用文本选择；`Annotate` 提交锚点退出到编辑器；系统返回等待未缓存锚点提交后离开（失败且保存失败阻止/提示）；只读可完整查看/切换不写设置。

### 2.3 `ReaderScrollMetrics` 与 `ReaderScrollView`（实际）
- 新 `features/editor/reader_scroll_view.dart`：`ReaderScrollMetrics` 确定性前缀和 fit-width 布局（`kReaderScrollHorizontalMargin=16`、`kReaderScrollMaxContentWidth=920`、`kReaderScrollPageGap=20`、`kReaderScrollTopPadding/kReaderScrollBottomPadding=80`、`kReaderScrollReadingLineFraction=0.25`；`pageWidth/extentFor/offsetForPage/pageAtScrollOffset/visibleRange/offsetForPagePoint` 等二分 O(log n)；有限/NaN/无穷/零/空页守卫；支持 1–2000 页、可变页尺寸/短横屏/末页底部锚点）。
- `ReaderScrollView`/`ReaderScrollViewState`：`ScrollController` + 自定义 metrics sliver（`SliverMultiBoxAdaptorWidget`/`RenderSliverFixedExtentBoxAdaptor`）仅构建视口附近 tiles，远跳/初始恢复不构造中间页/不加载整本；每页 `RepaintBoundary` + `ReaderPageTile` 静态 `ui.Picture` 缓存（`_ReaderTileSceneKey` 按 page/vector/image token，tile dispose 释放）+ 实时 `_ReaderOverlayPainter`（搜索高亮/链接命中仅 live overlay）；PNG 立即显示、SVG 就绪升级；错误占位 + 显式 Retry（不自动重试循环）；`commitCurrentPage`/`scrollToPage`/`scrollBy`/键盘回调；初始定位按 controller 页；尺寸变化保持当前页；页表变更重锚；25% 阅读线 + 短/宽页底部锚定/显式目标 pin；锚点去抖 120 ms、窗口报告去抖 60 ms；外部页面变化观察者跳转防重入；空白点击切 chrome；内部链接原位跳转/外部链接安全弹窗；隐藏 chrome 继续 `ExcludeFocus`/`ExcludeSemantics`/`IgnorePointer`；方向键滚动、PageUp/PageDown/Space/Shift+Space 翻页、Ctrl+F/Esc 保持、缩放键与边缘/滑动/滚轮翻页禁用；360×800@200% 与横屏适配；只读无设置写。

### 2.4 S 独占文件（实际）
- `apps/meowo/lib/core/reading_preferences.dart`
- 修改 `apps/meowo/lib/features/editor/{editor_controller,editor_screen,reader_ui}.dart`；新 `reader_scroll_view.dart`
- `apps/meowo/lib/l10n/{app_en,app_zh}.arb` 各新增 `readerLayoutScroll`/`readerLayoutPaged` 2 键；`lib/l10n/generated/*` 仅 `flutter gen-l10n` 生成
- 新 `apps/meowo/test/reader_scroll_test.dart`；扩展 `reader_controller_test.dart`、`reader_integration_test.dart`、`reader_ui_test.dart`、`l10n_test.dart`、`performance_foundation_test.dart`（与 R 不重叠）；`reader_sheets.dart`、`editor_bars.dart` 未改（通过既有菜单/回调接入）。
- 未触碰 `page_painter.dart`/`text_style_dialog.dart`/`markdown_text.dart`/`markdown_dialog.dart` 等 R 文件；未改 native/models/repository/pubspec/plan。

### 2.5 S 审查与修复（已关闭）
- P1 远跳/初始恢复仍构造全部中间 tiles/触发整本页加载、短/宽页最后页不可达或 Next 振荡 → 真正 metrics sliver 懒构建 + 二分定位只建近页；末页底部锚定/显式目标 pin。
- P2 自动重试循环破坏错误状态、Retry/直接加载缺资产、离开滚动未调度分页资源/向量、滚动中编辑快捷键生效、切 tab/dispose 丢待提交锚点、系统返回仅 best-effort 提交 → 显式 Retry 保留错误态、Retry/直接加载补齐资产、离开/销毁调度分页资源与向量、编辑快捷键 gated、切走/销毁提交 outgoing 锚点、返回等待未缓存锚点提交。
- P3 滚动 API 守卫、进入滚动 flush 契约、竞态/mounted 守卫、测试缺口补测。
- S 聚焦回归 **155/155 通过**，`flutter analyze` 干净；最终全量门禁见 §3/§4。

## 3. 并行交付与收尾（已完成，2026-12-20）

1. 两实现工作流完成后检查 `git status`/`git diff --check`，启动独立只读审查 R/S 并修复全部问题；最终聚焦回归 R 86/86、S 155/155，`flutter analyze` 干净。
2. 版本升级：`1.0.0-alpha.14+14` / 核心 `1.0.0-alpha.14`（`62c6b49` 仅 `kCoreVersion`）；运行 `scripts/verify.sh --bench` exit 0：Android bridge/脚本语法通过、C++ Debug、CTest wrapper 1/1、GTest **97/97、8 套件**、`flutter gen-l10n`、`flutter analyze` No issues found、Flutter **393/393（26 测试文件）**；`scripts/stress_large_pdf.sh` exit 0。
3. 构建 Linux/Android（`scripts/build_linux_app.sh`/`scripts/build_android_apk.sh`），更新 `dist/` 为 Alpha.14：移除 Alpha.13 二进制，重写 `dist/README.md`/`dist/SHA256SUMS`（`sha256sum -c` 通过），Linux 8 秒冒烟 exit 124 无崩溃，Android `--verify-only` 通过；`1032985` 提交应用代码/测试/l10n/依赖/许可/核心库副本（26 文件 +10,080/-137）。
4. 同步长期文档、Alpha.14 计划状态/新报告/HANDOFF/AGENTS/README/testing/decisions，确认无占位符；本地分阶段提交（core/app 已完成；docs/release 为随后分支 HEAD 本地提交，不 push）。最终结论：`schema v2` 不变、无原生协议变化；**Alpha.14 未在模拟器或真实 Android 设备运行**，真实 Android 设备未验证；Linux 仅 8 秒冒烟；`dist` arm64 APK 仅构建+静态校验。

## 4. 最终实测证据与产物（收尾记录）

- 最终门禁与测试：`scripts/verify.sh --bench` exit 0，日志 `/tmp/opencode/alpha14-verify.log`；GTest 97/97（Workspace 21/DocumentStore 7/AssetStore 6/BookImport 11/BookExport 11/MupdfImport 3/MupdfExport 7/BookReader 31）；Flutter 393/393（26 文件：新增 `markdown_text_test.dart`、`reader_scroll_test.dart`，扩展 `reader_controller_test`、`reader_integration_test`、`reader_ui_test`、`audit_ui_dialog_test`、`l10n_test`、`performance_foundation_test`）；`flutter analyze` No issues found；`flutter gen-l10n` 成功。
- Release 基准：`add_64mib_asset_ms` 119.126458、`create_500_pages_ms` 21.625671、`extract_64mib_asset_ms` 23.294441、`load_20k_strokes_ms` 178.863053、`load_empty_page_in_500_doc_ms` 0.289863、`open_500_page_doc_ms` 2.893206、`save_20k_strokes_ms` 503.797379、`save_single_element_avg_ms` 5.85091046、`rss_after_500_pages_mib` 11.921875 MiB、`rss_after_20k_strokes_mib`/`peak_rss_mib` 144.55859375 MiB。
- Release 压力（exit 0，日志 `/tmp/opencode/alpha14-stress.log`）：120 MiB 矢量 PDF `source_bytes` 125,830,077 / 导入 432.152681 ms / `render_svg` 204.992407 ms / `get_page` 0.240165 ms / 导出 205.167895 ms / `exported_pages` 2 / `fallback_pages` 0 / `output_bytes` 3,754 / `pages` 2 / `peak_rss_mib` 14.04296875 / `svg_bytes` 7,895 / `vector` `svg` / `vector_pages` 2；329 MiB PDF `source_bytes` 344,982,461 / 导入 1117.580803 ms / `render_svg` 0 / `get_page` 0.27092 ms / 导出 7.502425 ms / `exported_pages` 2 / `fallback_pages` 2 / `output_bytes` 12,697 / `pages` 2 / `peak_rss_mib` 14.26171875 / `vector` `raster` / `vector_fallback_reason` `large_source_raster` / `vector_pages` 0。
- 产物（本地构建，未 push/未发布；旧 Alpha.13 二进制移除；`dist/SHA256SUMS` 更新且 `sha256sum -c` 通过；二进制被 `.gitignore` 忽略，发布提交只跟踪 README+SHA）：
  - Linux `dist/meowo-1.0.0-alpha.14-linux-x64.tar.gz`：42,040,726 B，SHA256 `ae3b4fb5f8a2a11e31fd4186f447321a1b164c866a3804d37690e7b3f4e2fbe2`；顶层 `meowo-1.0.0-alpha.14-linux-x64/bundle/meowo`；解压 `/tmp/opencode/meowo-alpha14-smoke` 后 8 秒冒烟 exit 124 无崩溃，日志 `/tmp/opencode/meowo-alpha14-smoke.log` 仅 Impeller OpenGLESSDF 与无害 GTK 光标主题提示；非完整人工交互验收；构建日志 `/tmp/opencode/alpha14-build-linux.log`。
  - Android `dist/meowo-1.0.0-alpha.14-android-arm64.apk`：32,616,106 B，SHA256 `4fe1a65174eb9b5657784ac622e675e391314cb89191da5cc2c5942de133fb60`；包名 `app.meowo`，versionCode 14 / versionName 1.0.0-alpha.14，minSdk 31 / targetSdk 36 / compileSdk 36，仅 `arm64-v8a`；`.so`：`libapp.so` 8,323,976 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,661,000 B；Android Debug 证书 DN `C=US,O=Android,CN=Android Debug`，SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`、SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`、MD5 `85c9628a7275923d0f30d6a55b812e63`；`scripts/build_android_apk.sh --verify-only` 通过（仅构建+静态校验，未安装运行，debug 签名内部测试）；构建日志 `/tmp/opencode/alpha14-build-android.log`。
- **偏差/实现细节记录**：
  - Markdown 对话框预览按契约设置 `softLineBreak: true` 以匹配画布单换行（仍由 `flutter_markdown` 渲染），作为有意差异保留并记录于 `ux.md`/`architecture.md`；画布/缩略图/PNG/PDF 叠加层与文本样式对话框预览使用共享富绘制。
  - R 在冻结契约基础上补充预解析守卫（ASCII 字母数字 run >2000、单行重复列表 marker/缩进链 >96、引用深度 >96、内联分隔符密度 >8192）、纯段落 O(n) 快路径、未引用 footnote definitions 按字面保留、仅块列表项保留父 marker、`StringBuffer` 内联合并等审查修复；不新增持久化/协议/数据字段。
  - S 采用自定义 metrics sliver（`SliverMultiBoxAdaptorWidget`/`RenderSliverFixedExtentBoxAdaptor`）实现真正近视口懒构建与二分定位，并补充每 tile 静态 Picture token 缓存/PNG→SVG 升级/显式 Retry/窗口与锚点去抖/目标 pin（契约细节落地）；分页 `BookVectorCache` 仍默认 3，滚动独立 `maxEntries: 6` active≤5；无 `reader_sheets.dart`/`editor_bars.dart` 改动（通过既有回调/菜单接入）。
  - 未触碰 `models.dart`/`repository.dart`/native/protocol/schema；`62c6b49` 仅 `kCoreVersion`，核心库副本随 `1032985` 重建；l10n 仅新增 `readerLayoutScroll`/`readerLayoutPaged` 2 键（R 无新键）。
- 未验证/限制：**Alpha.14 未在 Android 模拟器或真实 Android 设备运行**；真实 Android 设备未验证（无设备）；`dist/` arm64 APK 仅构建+静态校验；Linux 仅 8 秒冒烟；Alpha.13/Alpha.12 亦未模拟器/真机运行；Alpha.11 x86_64 审计模拟器 E2E 仅历史（`testing.md` §5.4）；富 Markdown/连续滚动真机渲染/滚动流畅度/PSS/手感未测量；功能边界见 `reports/2026-12-20-alpha14-rich-reader.md` §6 与 `ux.md`/`architecture.md`。
