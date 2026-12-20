# Alpha.14 交付报告 · Rich Markdown & Continuous Scroll（2026-12-20）

- 版本：`1.0.0-alpha.14+14`（核心 `1.0.0-alpha.14`）
- 分支：`feat/alpha11-reading-studio`（基线 Alpha.13 `7a3d064`；Alpha.13 链 `ca65f51` core、`e4a6d87` app、`6e3f71b` docs、`7a3d064` release）
- 代码提交：`62c6b49`（`feat(core): bump core version to Alpha.14`，仅 `packages/meowo_core/native/src/common/util.h`）、`1032985`（`feat(app): add rich Markdown rendering and continuous scroll reader for Alpha.14`，26 文件 +10,080/-137，含依赖/许可/核心库副本/l10n/测试）
- docs/release：随后分支 HEAD 本地提交（未 push、未发布）；`dist/README.md`、`dist/SHA256SUMS` 已由 main 重写/更新并保留为本地发布提交内容
- 交付状态：**Delivered / Verified**（本地验证与构建完成；**未在模拟器或真实 Android 设备运行**，真实 Android 设备未验证）
- 用户指令：保持当前会话持续向前（不许停），不开新会话/模拟器，不 push、不发布；禁止夸大验证。整个 Alpha.14 在单一会话内完成，未启动模拟器/真机。

---

## 1. 交付范围与冻结契约

Alpha.14 在保持 **schema v2 严格不变**（无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/文档字段）与**无新增原生 op/C ABI 函数/错误码/白名单项/worker 方法**的前提下交付两条工作流：

1. **R · 富 Markdown 渲染**：共享纯 Dart/ui/painting 绘制模块，让画布、缩略图、当前页 PNG、无限区域 PNG、PDF 300 DPI 叠加层与文本样式对话框预览一致呈现常用 Markdown；已保存的原始 Markdown 字符串、几何/样式字段、schema 与源页语义完全不变。
2. **S · 连续垂直滚动阅读**：书籍阅读模式新增 fit-width 单列纵向滚动布局 MVP（`reader.layout` 全局工作区设置，默认仍 `paged`），按需懒加载页 tiles、有界资源窗口、独立滚动矢量缓存与锚点同步；只读可完整浏览，不写文档/不逐次滚动 flush。

关键数据/兼容决定：
- 新增直接依赖 `markdown: ^7.3.1`，`pubspec.lock` 锁定 **7.3.1**（BSD-3-Clause），`THIRD_PARTY_NOTICES.md` 行更新为“Markdown parser (direct dependency; rich canvas/PNG/PDF text layout and preview)”。
- 新增唯一全局工作区设置 `reader.layout`（值 `paged`/`scroll`，缺失/损坏/未知/非法字符串 → `paged`）；与 `editor.recentColors`/`reading.<docId>`/`bookmarks.<docId>` 一样仅存 workspace settings、不在 `.meowo` 快照、只读不写、写失败吞掉；`reader.layout`/`editor.recentColors` 为全局键，**不加入 purge 清理**。
- 仅新增 2 个 ARB 键：`readerLayoutScroll`（en `Continuous scroll` / zh `连续滚动`）、`readerLayoutPaged`（en `Paged view` / zh `分页阅读`）；en/zh 同步，`lib/l10n/generated/` 仅由 `flutter gen-l10n` 生成，不手改。R 无新 l10n 键。
- Alpha.13 已存文本搜索回退/`mode`、笔刷预设与最近颜色、异步附件；Alpha.12 形状/样式/多选/背景/异步资产与目录/worker 只读回退；Alpha.11 阅读工作台全部保留并回归。
- 未知/未验证项按实际情况记录；未新增原生代码/测试，`62c6b49` 仅核心版本字符串升级。

---

## 2. 工作流 R：富 Markdown 展示层（`1032985`）

### 2.1 模块与共享路径
- 新增 `apps/meowo/lib/features/editor/markdown_text.dart`：纯 Dart/ui/painting，不依赖 `BuildContext`/widget/网络/异步/文件系统；提供不可变模型（`MarkdownDocument`/`MarkdownBlock`/`MarkdownInline`/`MarkdownFallbackReason`）、`parseMarkdownDocument`、`plainTextFromMarkdown`、`plainTextForSemantics`、`measureMarkdownText`、`paintMarkdownText`、`MarkdownTextPainter`（`shouldRepaint` 精确比较）。
- `package:markdown` GFM AST：`ExtensionSet.gitHubFlavored` 去除 footnote definition 解析语法（未引用脚注按字面保留），`encodeHtml: false`。
- `page_painter.dart`：`paintTextBlock` 签名不变，委托 `paintMarkdownText`；仍 `export 'markdown_text.dart' show plainTextFromMarkdown;`，旧纯文本输出/行为与既有性能断言保留。画布静态 Picture、缩略图、`renderPagedPagePng`、`renderInfiniteRegionPng`、`renderPageOverlayPng`（PDF 叠加层）统一走共享富绘制。
- `text_style_dialog.dart`：溢出检测与预览改用 `measureMarkdownText`/`MarkdownTextPainter`（`ValueKey('text-style-preview')`，内部宽度溢出修复）；保留既有滑杆/色板/对齐/溢出提示/语义/Cancel/Apply/await 后复核/360×800@200% 与横屏滚动。
- `markdown_dialog.dart`：预览设置 `softLineBreak: true` 匹配画布单换行行为（有意差异，对话框仍用 `flutter_markdown`）。

### 2.2 支持与未支持
- 支持：段落/空行/单换行；ATX/Setext 标题 h1–h6（相对基础字号约 1.6/1.4/1.25/1.15/1.08/1.0）；粗体/斜体/粗斜体/删除线；行内代码轻底色；围栏/缩进代码块等宽+alpha 派生圆角底色/内边距（无语法高亮）；有序/无序/嵌套列表（单行 gutter 按最宽 marker 对齐）；静态任务 `[x]`/`[ ]`；仅块列表子项保留父 marker；引用缩进+alpha 左竖线（嵌套叠加）；水平线；链接仅下划线不可点击/不导航；图片仅 alt 文本（绝不读取 URL/网络/嵌入资产）；表格按行 ` | ` 扁平化（表头加粗）；原始 HTML/转义/未知内联字面；footnote definitions 按字面保留。
- 所有装饰/底色仅从有效文字颜色 alpha 派生，**不使用不透明白色底**（保持源页透明叠加层）；保留裁剪到 rect、透明度/对齐/几何/右下溢出圆点（accent、半径 3.5、按 opacity、位置不变）；`paintBody` 在 infinite/空 body 跳过等原有语义保持。
- 明确未做：WYSIWYG/光标编辑、可点击链接/任务切换、Markdown 图片/嵌入资产/网络、语法高亮、LaTeX、表格网格列、PDF 矢量/可选中文字层、自动适配文本框、旋转文字；普通大段纯文本仍走旧单 TextPainter 布局。

### 2.3 兼容/守卫/回退
- 纯文本段落旧 `_layoutText` 等价 TextPainter 快速路径保持像素/RGBA 兼容。
- 上限/守卫：`kMaxRichMarkdownCodeUnits=100000`、`kMaxRichMarkdownNestingDepth=24`、`kMaxRichMarkdownBlocks=6000`、`kMaxRichMarkdownInlineSpans=8192`；预解析守卫（ASCII 字母数字 run >2000、单行重复列表 marker/缩进链 >96、引用深度 >96、内联分隔符密度 >8192）；有界解析缓存 LRU 24（>16000 代码单元不缓存，进程内非持久）；纯段落 O(n) 快路径。
- 超限/过深/过复杂/解析异常回退旧 `plainTextFromMarkdown` + 单 TextPainter；不崩溃、不修改/丢弃原始 Markdown、不落盘派生内容。

### 2.4 测试
- 新增 `apps/meowo/test/markdown_text_test.dart`：解析/模型/内联/列表/任务/引用/表格/图片 alt/HTML 字面/转义/围栏/脚注/Setext/嵌套/仅块列表/确定性/缓存/`plainTextForSemantics`/超限/深度/块数/复杂度回退/内联预算/异常回退/纯文本 RGBA 逐字节一致/富文本差异/无原始标记/标题高度/对齐位移/代码底色/列表引用 gutter/单行 marker/表头加粗/链接删除线粗斜体/水平线/透明度 0 与 0.5/溢出点/裁剪/透明 alpha 0/1000 块安全/`shouldRepaint`/`paintBody` infinite/`renderPagedPagePng`/`renderInfiniteRegionPng`/`renderPageOverlayPng`/`PdfExportJob` smoke。
- 扩展 `audit_ui_dialog_test.dart`（富预览像素、语义去标记、标题富测量溢出检测、`text-style-preview` 宽度溢出、360/200% 与横屏响应式）与 `performance_foundation_test.dart`（信息性 timing 与解析守卫）。全量结果见 §4。

---

## 3. 工作流 S：连续垂直滚动阅读（`1032985`）

### 3.1 偏好与 UI
- `core/reading_preferences.dart`：`enum ReaderLayout { paged, scroll }`、`readerLayoutSettingKey='reader.layout'`、`decodeReaderLayout`（仅 `'scroll'` → scroll，其余→`paged`）、`encodeReaderLayout`（规范 `paged`/`scroll`）。
- `EditorScreen`/`reader_ui.dart`：书籍阅读模式 More 菜单新增 `reader-layout-toggle`（仅书籍；标签按当前布局显示 `readerLayoutScroll`/`readerLayoutPaged`）；进入滚动前先 `flush()` 且要求无未保存变更，否则保持分页并显示既有保存失败反馈（SnackBar/重试）；切回分页、Annotate、Select Text/T、系统返回、搜索、目录、书签、Page Text、页面导航、前后翻、内部链接、切 tab 等页面相关操作前提交当前锚点（未缓存模型时异步等待；失败且 `SaveStatus.failed` 阻止/提示，不谎称成功）。只读会话可完整浏览/切换布局/搜索/链接/目录/Page Text，但无 `reader.layout`/`reading.*` 写入。
- `editor_screen.dart`：滚动视图独立焦点节点；键盘方向键上下滚动（±120 px）、左右忽略；PageUp/PageDown/Space/Shift+Space 经锚点提交后走既有翻页；Ctrl+F/Esc 保持；缩放 `+/-/0` 在滚动焦点处理中被忽略；编辑快捷键 Ctrl/Cmd+Z/Y/V/Delete/Backspace 在滚动视图激活期间被禁用；`Select Text` 或 `T` 提交锚点并切回 `paged` 当前页再启用既有文本选择；`Annotate` 提交锚点并退出到编辑器；系统返回等待未缓存锚点提交后再离开（`handleBack`）；隐藏 chrome 维持 `ExcludeFocus`/`ExcludeSemantics`/`IgnorePointer`。

### 3.2 几何、sliver 与 tile 渲染
- 新增 `apps/meowo/lib/features/editor/reader_scroll_view.dart`：`ReaderScrollMetrics`（`kReaderScrollHorizontalMargin=16`、`kReaderScrollMaxContentWidth=920`、`kReaderScrollPageGap=20`、`kReaderScrollTopPadding/kReaderScrollBottomPadding=80`、`kReaderScrollReadingLineFraction=0.25`；前缀和+binary search；有限/NaN/无穷/零/空页/可变页尺寸/短横屏/末页底部锚定/逆映射）。
- `ReaderScrollView`/`ReaderScrollViewState`：`ScrollController` + 自定义 metrics sliver（`SliverMultiBoxAdaptorWidget`/`RenderSliverFixedExtentBoxAdaptor`）仅构造视口附近 tiles，远跳/初始恢复不构造中间页/不加载整本；初始定位按 controller 页并在约束就绪后应用一次；尺寸变化保持当前页；页表变更（插入/删除笔记页）重锚/重建。
- 每页 `ReaderPageTile`：`RepaintBoundary` + 静态 `ui.Picture` 缓存（`_ReaderTileSceneKey` 按页/矢量/图片 token 键，tile dispose 释放）+ 独立 `_ReaderOverlayPainter`（搜索高亮/当前命中/链接仅 live overlay，不进入静态 Picture/导出）；PNG 立即显示并在 SVG 就绪后升级；加载/错误占位与显式 Retry（不自动循环重试）；错误页不毒化其他页；空白点击切 chrome；内部链接原位滚动跳转，外部链接沿用安全复制弹窗；链接命中按 tile 当前页 rect 且不误触 chrome；搜索空 quads 回退安全不绘高亮，仍页面跳转并显示既有 `searchTextOnlyNotice` 提示；360×800@200% 与横屏无溢出；tile 具本地化语义标签。
- 锚点：当前页取视口 25% 阅读线（短/宽页底部固定最后页，显式导航目标保持到真实用户滚动）；滚动停止去抖 120 ms `syncReaderScrollPage`（不产生保存 batch、不每次滚动 flush 文档、仅 best-effort 写 `reading.<docId>`）；窗口变化去抖 60 ms 上报 `updateReaderWindow`；外部 controller 页面变化观察者跳转并防重入。

### 3.3 控制器与资源窗口
- `EditorController`：`readerLayout`/`setReaderLayout`；`peekReaderPage`/`loadReaderPageModel`（去重合并 waiters、可取消等待、先让出事件循环避免 build 中同步 I/O、disposed/取消/失败安全、LRU16、滚动时应用窗口资产）；`noteReaderScrollAnchor`；`syncReaderScrollPage`（仅 active scroll/范围有效/保存非 failed；缓存即时应用、未缓存异步加载锚点模型；应用时更新当前页/缓存/清理选择/调度 reader-data/best-effort 进度；不产生保存 batch）；`updateReaderWindow`（窗口代次/去重、缺失页模型加载、资产 retain union + 预取无新 lease、`_scheduleScrollVectors`）；`readerVectorForPage`/`readerLinksForDocumentPage`（源页↔文档页经非笔记页 `sourceIndex` 映射、空安全）。
- 缓存/批量：分页 `_vectors` 仍 `BookVectorCache()`（默认总 3）；滚动新增独立 `_scrollVectors = BookVectorCache(maxEntries: 6)`，`maxScrollVectorActivePages=5`、`maxScrollVectorTotalPages=6`、`maxVectorBatchPages=8`；单在飞 `renderBookPagesSvg` 批合并期望窗口、requestId/generation 防过期、非矢量/笔记页跳过、失败 `markUnavailable` 不重试、不毒化其他页；滚动页模型加载复用 LRU16；文本层/链接复用 LRU12；离开 scroll 或 dispose 提交 outgoing 锚点并调度分页资源；未知/陈旧回调不 notify/不抛。
- `l10n`：仅 `readerLayoutScroll`/`readerLayoutPaged` 新增（en/zh 键/参数一致），`l10n_test.dart` 断言新增键与既有唯一 key 回归。

### 3.4 测试
- 新增 `reader_scroll_test.dart`：偏好编解码（`reader.layout` 非 `reading.`/`bookmarks.` 前缀、缺失/空/`SCROLL`/损坏→`paged`、规范编码）；`ReaderScrollMetrics` fit-width 几何/边距/间隙/chrome 预留/前缀和、最大宽 920 居中、可变页尺寸/逆映射、`visibleRange`/锚点短横屏/间隙/边界、1–2000 页确定性二分、空页安全、短宽页底部锚点与 item 映射、零/NaN/无穷不泄漏非有限值。
- 扩展 `reader_controller_test.dart`（偏好加载/只读/失败吞掉/非书分页、布局切换清理/资源重调度/保存失败拒绝、`loadReaderPageModel` 去重取消/失败/LRU16、`syncReaderScrollPage` 无保存 batch/进度/失败安全/映射、`updateReaderWindow` 资产联合预取/滚动缓存 6 vs 分页 3/单在飞 ≤8/陈旧丢弃/笔记页与 raster 跳过/失败不毒化、`readerVectorForPage`/`readerLinksForDocumentPage`、离开/销毁调度分页与锚点、编辑快捷键 gated）；`reader_integration_test.dart`（真实 FFI 矢量滚动窗口/链接/进度/只读/布局恢复；raster/加密不请求 SVG）；`reader_ui_test.dart`（布局菜单/双向切换/持久化/恢复/只读无写；进入 flush 失败阻止；拖拽/滚轮锚点/进度/零文档保存；禁用边缘/滑动/滚轮翻页与缩放；空白 chrome；链接/外链弹窗；搜索高亮 live overlay 不污染静态 Picture/空 quads 回退提示；键盘/隐藏 chrome 焦点排除/Annotate/Select Text/T；按钮/目录/书签/Pages 导航与笔记页插入安全；错误占位 Retry/资产失败恢复；PNG→SVG 升级/失败安全；切 tab 重置；360×800@200% 与横屏 resize；短宽页锚点/首页末页稳定；编辑快捷键不改文档；Annotate 调度分页向量；系统返回等待未缓存锚点；窗口资产联合保留外部 lease；既有分页回归）；`l10n_test.dart`；`performance_foundation_test.dart`（合成 500 页仅挂载近视口 tiles 且窗口有界/单在飞/缓存边界；信息性 timing，不声称真机滚动性能）。

---

## 4. 独立审查闭环与最终测试

### 4.1 R/S 审查修复
- **R 审查**：P1 病态输入在 100k 守卫下仍有超线性解析/布局成本；P2 列表 marker 换行/包裹块、未引用 footnote definitions 丢弃；P3 内联合并二次拼接、仅块列表顺序、测试缺口、文本样式预览宽度溢出。修复：预解析守卫（ASCII alnum run >2000、单行列表 marker/缩进链 >96、引用深度 >96、内联分隔符密度 >8192）+ 纯段落 O(n) 快路径 + 内联 span 预算 + 有界 LRU；单行 gutter 按最宽 marker 对齐、仅块子项保留父 marker；footnote 语法按字面保留；`StringBuffer` 合并；补充顺序/包裹/像素/语义测试；预览宽度修复。R 聚焦回归 **86 个测试通过**，`flutter analyze` 干净。
- **S 审查**：P1 远跳/初始恢复仍构造中间 tiles/整本页加载，短/宽页最后页不可达或 Next 振荡；P2 自动重试循环破坏错误态、Retry/直接加载缺资产、离开滚动未调度分页资源/向量、滚动中编辑快捷键生效、切 tab/dispose 丢待提交锚点、系统返回仅 best-effort；P3 API 守卫/进入 flush 契约/竞态与 mounted 守卫/测试缺口。修复：真正 metrics sliver 懒构建与二分定位；底部锚点/显式目标 pin；错误占位保留 + 显式 Retry（不自动循环）与资源补齐；离开/销毁调度分页资源/向量；编辑快捷键 gated；切走/销毁提交 outgoing 锚点；系统返回等待未缓存锚点提交；滚动 API 严格守卫/进入前 flush/竞态与 mounted/disposed 防护；补测。S 聚焦回归 **155/155 通过**，`flutter analyze` 干净。

### 4.2 最终全量门禁
`scripts/verify.sh --bench` **exit 0**（Linux x64 本机，2026-12-20，日志 `/tmp/opencode/alpha14-verify.log`）：
- Android bridge 静态校验（`python3 scripts/check_android_bridge.py`）与脚本 `bash -n` 通过；
- C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **97/97 tests、8 suites**：Workspace 21、DocumentStore 7、AssetStore 6、BookImport 11、BookExport 11、MupdfImport 3、MupdfExport 7、BookReader 31（Alpha.14 未改原生代码/测试）；
- `flutter gen-l10n` 成功；`flutter analyze` **No issues found**；
- Flutter **393/393 All tests passed，26 个测试文件**：新增 `markdown_text_test.dart`、`reader_scroll_test.dart`；扩展 `reader_controller_test.dart`、`reader_integration_test.dart`、`reader_ui_test.dart`、`audit_ui_dialog_test.dart`、`l10n_test.dart`、`performance_foundation_test.dart`。Alpha.13 历史为 309/309（24 文件）；Alpha.12 为 278/278（23 文件）；Alpha.11 为 218/218（实际 20 文件）。

### 4.3 Release 基准（Linux x64）
`add_64mib_asset_ms` 119.126458；`create_500_pages_ms` 21.625671；`extract_64mib_asset_ms` 23.294441；`load_20k_strokes_ms` 178.863053；`load_empty_page_in_500_doc_ms` 0.289863；`open_500_page_doc_ms` 2.893206；`save_20k_strokes_ms` 503.797379；`save_single_element_avg_ms` 5.85091046；`rss_after_500_pages_mib` 11.921875 MiB；`rss_after_20k_strokes_mib`/`peak_rss_mib` 144.55859375 MiB。

### 4.4 Release 压力（`scripts/stress_large_pdf.sh` exit 0，日志 `/tmp/opencode/alpha14-stress.log`）
- 120 MiB 矢量 PDF：`source_bytes` 125,830,077；`import_ms` 432.152681；`render_svg_ms` 204.992407；`get_page_ms` 0.240165；`export_ms` 205.167895；`exported_pages` 2；`fallback_pages` 0；`output_bytes` 3,754；`pages` 2；`peak_rss_mib` 14.04296875；`svg_bytes` 7,895；`vector` `svg`；`vector_pages` 2。
- 329 MiB PDF（PNG 回退）：`source_bytes` 344,982,461；`import_ms` 1117.580803；`render_svg_ms` 0；`get_page_ms` 0.27092；`export_ms` 7.502425；`exported_pages` 2；`fallback_pages` 2；`output_bytes` 12,697；`pages` 2；`peak_rss_mib` 14.26171875；`vector` `raster`；`vector_fallback_reason` `large_source_raster`；`vector_pages` 0。

---

## 5. 最终产物与校验（`dist/`，本地构建，未 push/未发布）

- 版本 `1.0.0-alpha.14+14` / core `1.0.0-alpha.14`；旧 Alpha.13 二进制已移除；`dist/SHA256SUMS` 已更新且 `sha256sum -c` 通过；`dist/README.md` 已重写为 Alpha.14；二进制被 `.gitignore` 忽略，发布提交只跟踪 `dist/README.md` 与 `dist/SHA256SUMS`。
- **Linux**：`dist/meowo-1.0.0-alpha.14-linux-x64.tar.gz`，**42,040,726 B**，SHA256 **`ae3b4fb5f8a2a11e31fd4186f447321a1b164c866a3804d37690e7b3f4e2fbe2`**；顶层 `meowo-1.0.0-alpha.14-linux-x64/bundle/meowo`；`scripts/build_linux_app.sh` 成功（日志 `/tmp/opencode/alpha14-build-linux.log`）；解压到 `/tmp/opencode/meowo-alpha14-smoke` 后 `timeout 8s bundle/meowo` 退出 **124**（正常超时）无崩溃，日志 `/tmp/opencode/meowo-alpha14-smoke.log` 仅 Impeller OpenGLESSDF 后端提示与无害 GTK 光标主题消息（`Unable to load  from the cursor theme`）；**非完整人工交互验收**。
- **Android**：`dist/meowo-1.0.0-alpha.14-android-arm64.apk`，**32,616,106 B**，SHA256 **`4fe1a65174eb9b5657784ac622e675e391314cb89191da5cc2c5942de133fb60`**；包名 `app.meowo`，versionCode `14` / versionName `1.0.0-alpha.14`，minSdk 31 / targetSdk 36 / compileSdk 36，仅 `arm64-v8a`；`.so`：`libapp.so` 8,323,976 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,661,000 B；Android Debug 证书 DN `C=US,O=Android,CN=Android Debug`，SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`、SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`、MD5 `85c9628a7275923d0f30d6a55b812e63`；`scripts/build_android_apk.sh --verify-only` 通过（日志 `/tmp/opencode/alpha14-build-android.log`）。**仅构建+静态校验，未安装运行；debug 签名内部测试，不能用于商店发布。**

---

## 6. 偏差、实现细节与已知限制

### 6.1 契约偏差/实现细节记录
- Markdown 对话框预览按契约采用 `softLineBreak: true` 以与画布单换行一致；它仍由 `flutter_markdown` 渲染（仅文本样式预览/画布/导出走共享富绘制），作为有意差异保留并写入 ux/architecture。
- `markdown_text.dart` 在冻结契约基础上补充了更精确的预解析守卫（ASCII alnum run >2000、单行列表 marker/缩进链 >96、引用深度 >96、内联分隔符密度 >8192）、footnote definition 按字面保留、纯段落 O(n) 快路径、`StringBuffer` 合并等审查修复；均不新增持久化/协议/数据字段。
- 滚动实现使用自定义 metrics sliver 而非普通 `ListView.builder`，确保远跳/恢复不构造中间 tiles；每 tile 静态 Picture token 缓存、PNG→SVG 升级、显式 Retry、窗口去抖/锚点去抖与目标 pin 均为契约的具体实现；分页仍用默认 3 页 `BookVectorCache`，滚动独立 `maxEntries: 6` active≤5。
- 最终接口/文件：`ReaderLayout`/`reader.layout`、`reader-layout-toggle`、`markdown_text.dart`、`reader_scroll_view.dart`；未创建额外新文件；无 `reader_sheets.dart`/`editor_bars.dart` 改动（通过既有回调接入菜单）。
- 无原生/协议/schema/生产 repository 变更（除版本号与核心库副本重建）；`62c6b49` 只有 `kCoreVersion`。

### 6.2 已知限制与未验证项
- **验证/产物**：**Alpha.14 未在 Android 模拟器或真实 Android 设备运行**；真实 Android arm64 设备未验证（无设备）；`dist/` arm64 APK 仅构建+静态校验、未安装运行；Linux 仅 8 秒冒烟，**未做完整人工交互验收**；Alpha.13/Alpha.12 亦未模拟器/真机运行；Alpha.11 x86_64 审计模拟器 E2E 仅历史（`testing.md` §5.4）；不 push、不发布。
- **富 Markdown**：仅展示层；不支持 WYSIWYG/光标编辑、可点击链接/任务勾选、Markdown 图片/嵌入资产/网络、语法高亮、LaTeX、表格网格列、PDF 矢量/可选中文字层、自动适配文本框、旋转文字；普通大段纯文本仍走旧单 TextPainter；极端内联/病态输入（>100k UTF-16 单元、深度 24、块 6000、span 8192、预解析守卫、解析异常）回退 `plainTextFromMarkdown` 纯文本投影；解析缓存进程内有界 LRU 24（>16000 单元不缓存、非持久）；表格退化为按行 ` | ` 扁平文本；装饰/底色仅由文字颜色 alpha 派生；无真机/模拟器渲染性能测量。
- **连续滚动**：仅书籍阅读模式、按宽度适配、只读呈现；无滚动内缩放/平移/双击/捏合（缩放键忽略）、横屏双页/spread、滚动内文本选择（Select Text/T 切回分页当前页）、连续标注/编辑/绘制、页内搜索命中精确滚动、分页/无限画布滚动、按文档独立布局/跨标签实时同步/自定义主题/重量级离屏预录；滚动锚点去抖 120 ms/窗口 60 ms，未缓存锚点返回/Annotate/切回分页等待异步提交，失败且保存失败阻止/提示；`reader.layout` 仅全局工作区设置（`paged`/`scroll`，缺失/损坏/未知→`paged`，不在 `.meowo` 快照、不加入 purge 清理、只读不写、写失败吞掉）；独立滚动矢量缓存 `maxEntries: 6` active≤5，分页仍 3；滚动流畅度/PSS/手感和锚点体感未在真机/模拟器测量；无离线/自定义主题。
- **保留能力（Alpha.11–Alpha.13）**：结构化目录/实时文本层/选择/链接仅未加密矢量 PDF 且源 ≤128 MiB；无 OCR；Page Text 仅导入存储 `text_content`；已存文本搜索回退仅 ASCII 大小写折叠/字面 KMP/无 quads/不跨页/不搜笔记页/正文/标题/作者/批注/注释/表单，无存储文本 `vector_unavailable`（`Book has no stored searchable text`）；外部 URL 仅显示/复制；形状为折线无填充/手柄/顶点/编组；`meowo-open` 临时目录清理延后；只读 worker 带 `-wal/-shm` 仍可能 `workspace_unavailable`；`flutter_markdown` 对话框预览基础渲染；无覆盖率/fuzz/独立安全审计、无完整 TalkBack/键盘审计、未包含完整 AGPL 文本/最终许可证包。

---

## 7. 文档同步与交接

- 长期文档已同步至 Alpha.14：`README.md`、`AGENTS.md`、`docs/agent/{README,architecture,format,protocol,ux,testing,decisions}.md`（D-048，D-047 标为历史已交付）、`docs/agent/HANDOFF.md`、计划 `docs/agent/plans/2026-12-20-alpha14-rich-reader.md`（Completed/Delivered）；历史 Alpha.13/Alpha.12/Alpha.11/Alpha.10 报告与计划保留不动；本报告新增。
- 未改动 `dist/README.md`/`dist/SHA256SUMS`（已由 main 更新为 Alpha.14）、源码/测试/native/pubspec/ARB/generated l10n/scripts；未 commit/push/new session/emulator。
- 接下来见 `docs/agent/HANDOFF.md` §5：真实 Android 设备按 `testing.md` §4 执行 Alpha.14 补充清单与历史回归；其余 Phase 2 backlog 与 `meowo-open` 清理策略待负责人决定；不 push/不发布。
