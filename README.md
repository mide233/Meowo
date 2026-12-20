# Meowo 喵记

本地优先的手写笔记、文档与 PDF/EPUB 阅读批注应用。  
Flutter（Material 3 UI）+ C++23 核心 + SQLite + MuPDF，支持 Android（arm64-v8a，Android 12+）与 Linux x64。

当前版本：**1.0.0-alpha.16**（`1.0.0-alpha.16+16`，核心 `1.0.0-alpha.16`；分支 `feat/alpha11-reading-studio`，基线 Alpha.15 `9e5c794`）。Alpha.16 已交付并验证：**资料库搜索结果片段**（`list_documents`/`search` 可选 `includeSnippets`，仅读取 catalog `search_text`，字面 ASCII 大小写折叠 + 非 ASCII 精确，折叠空白/控制符、有界 160 标量/640 字节居中片段；卡片 `Text.rich` 高亮 match、陈旧/错误/非激活隐藏、只读可用）、**PDF 自定义页码标签**（`get_book_reader_info` 加性 `pageLabels`，仅合格未加密矢量 PDF ≤5000 页且每标签 ≤128 字节，有界 `/PageLabels` 预检、异常/重复/不可见标签回退数字，分页/滚动底栏、tile 语义、页面导航、书签、搜索分组、目录与编辑器页码显示自定义标签，资料库卡片与跳转保持数字；无新 ARB 键）、**PDF 导出范围**（新增 `PdfExportScope { all, current, custom, annotated, notes, bookmarked }` 纯解析与 6 chip 对话框：有标注/笔记/书签计数、零计数禁用、custom 始终可用；导出管线/静态压平无文本层不变）；**schema v2 严格不变**（无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/文档字段/设置键），**无新增原生 op/C ABI 函数/错误码/白名单项/worker 方法**（原生仅新增上述两个加性协议字段，核心版本 `1.0.0-alpha.16`），新增 ARB 仅 4 键 `searchMatchContext`、`exportAnnotatedPages`、`exportNotePages`、`exportBookmarkedPages`。Alpha.15 的滚动单页文本选择/搜索定位/`meowo-open` 与 Android staged 有界 7 天清理/文本框适应已交付并保留（历史）；Alpha.14 富 Markdown 共享绘制与连续滚动、Alpha.13 已存文本搜索回退/笔刷预设与最近颜色/异步附件、Alpha.12 形状/样式/多选/背景/异步资产与目录、Alpha.11 阅读工作台继续保留并回归。
本地代码提交：`12c1d5d`（core：`feat(core): add library search snippets and PDF page labels for Alpha.16`，7 文件 +1,584/-5）、`1bd00ff`（app：`feat(app): add library snippets, PDF page labels and export scopes for Alpha.16`，32 文件 +4,176/-206，新建 `reader_page_labels.dart`/`pdf_export_scope.dart`/`export_scope_test.dart`）；docs/release 为随后分支 HEAD 本地提交，**不 push、不发布**。`dist/` 已覆盖为 Alpha.16 产物（旧 Alpha.15 二进制已移除，`dist/SHA256SUMS` 已更新且 `sha256sum -c` 通过，`dist/README.md` 由 main 重写为 Alpha.16；二进制被 `.gitignore` 忽略，发布提交只跟踪 `dist/README.md` 与 `dist/SHA256SUMS`）。

> 最终验证（2026-12-21，Linux x64 本机）：`scripts/verify.sh --bench` **exit 0**（日志 `/tmp/opencode/alpha16-verify.log`）——Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **108/108（8 套件）**（Workspace 26/DocumentStore 7/AssetStore 6/BookImport 11/BookExport 11/MupdfImport 3/MupdfExport 7/**BookReader 37**）；`flutter gen-l10n` 成功；`flutter analyze` **No issues found**；Flutter **486/486 tests passed（28 个测试文件）**（新增 `export_scope_test.dart`，扩展 models/core_integration/workspace_library/library_ui_progress/reader_models/reader_controller/reader_integration/reader_ui/l10n 测试）。Release 基准与压力测试已跑完并记录在 [testing.md](docs/agent/testing.md) §2 与 [Alpha.16 报告](docs/agent/reports/2026-12-21-alpha16-library-labels-export.md)；Linux 8 秒冒烟 `exit 124` 正常超时无崩溃。**Alpha.16 未在 Android 模拟器或真实 Android 设备运行**；真实 Android 设备未验证（无设备）；Android 端 7 天清理 Kotlin 仍仅静态校验 + Dart 侧测试、未运行期验证；`dist/` 的 arm64 APK 仅构建 + 静态校验（Android Debug 签名，内部测试用，不能用于商店），未安装运行。Alpha.15 历史为 GTest 97/97、Flutter 442/442（27 文件）；Alpha.14 历史为 393/393、26 文件；Alpha.13 历史为 309/309、24 文件；Alpha.12 为 278/278、23 文件；Alpha.11 为 218/218、实际 20 文件；历史记录不覆盖 Alpha.16。详情与交接见 [docs/agent/HANDOFF.md](docs/agent/HANDOFF.md) 与 [Alpha.16 报告](docs/agent/reports/2026-12-21-alpha16-library-labels-export.md)。

---

## 快速开始

```bash
# 1. 准备本地工具链（只需一次）
#    MuPDF 1.26.3 源码与静态库不入库，放到 .tools/mupdf/mupdf-1.26.3-source（或设 MEOWO_MUPDF_ROOT）
#    默认同时要求 Android SDK/NDK；仅做 Linux 可加 --skip-android
scripts/build_mupdf.sh [--skip-android]

# 2. 自动门禁：Android 静态校验 + C++ 构建 + CTest + flutter gen-l10n/analyze/test
scripts/verify.sh
scripts/verify.sh --bench     # 再跑 Release 基准

# 3. 压力测试（可选）
scripts/stress_large_pdf.sh

# 4. 构建应用
scripts/build_linux_app.sh     # -> apps/meowo/build/linux/x64/release/bundle
scripts/build_android_apk.sh   # -> apps/meowo/build/app/outputs/flutter-apk/app-release.apk（构建后自动静态校验 APK）
scripts/build_android_apk.sh --verify-only <apk>   # 单独校验已有 APK
```

### 前置依赖

- Flutter 3.47 / Dart 3.13（默认使用 `.tools/flutter`，也可设置 `FLUTTER=/path/to/flutter`）
- CMake ≥ 3.25、Ninja、C++23 编译器、pkg-config、`python3`（Android 文件桥静态校验）
- SQLite3 开发库、GoogleTest；Linux 打包需 `readelf`（可选 `ldd`）
- MuPDF 1.26.3 静态库（Linux 与 Android arm64；`MEOWO_MUPDF_ROOT` / `MEOWO_MUPDF_CACHE_DIR` / `MEOWO_MUPDF_ARCHIVE` / 可选 `MEOWO_MUPDF_SHA256`）
- Android：SDK（`ANDROID_HOME` 或 `apps/meowo/android/local.properties`）、NDK `28.2.13676358`、JDK 17+（`JAVA_HOME` 或 PATH 中的 `java`）；APK 校验需 `aapt`、`unzip`
- Dart 包：`markdown ^7.3.1`（Alpha.14 新增直接依赖，锁定 7.3.1，发布包内解析；离线构建需预置 pub cache）
- 构建脚本不再硬编码个人目录；缺少工具时会给出明确错误；`verify.sh` 只接受 `--bench`

### 运行

```bash
# Linux：解压 dist/meowo-1.0.0-alpha.16-linux-x64.tar.gz 后运行 bundle/meowo
./apps/meowo/build/linux/x64/release/bundle/meowo

# 可选：用独立资料库目录做冒烟测试
MEOWO_LIBRARY=/tmp/meowo-demo ./apps/meowo/build/linux/x64/release/bundle/meowo

# Android：连接设备后安装 dist/meowo-1.0.0-alpha.16-android-arm64.apk（debug 签名，内部测试用）
adb install -r apps/meowo/build/app/outputs/flutter-apk/app-release.apk
```

---

## 功能概览

- **资料库**：响应式卡片网格（200% 字体/横屏可滚动）、搜索（标题/正文/附件/书籍提取文本；**Alpha.16 搜索结果片段**：`includeSnippets` 仅基于 catalog `search_text`，匹配字面 ASCII 大小写折叠、折叠空白/控制符，最多 1 条/文档、总长 ≤160 Unicode 标量/≤640 UTF-8 字节，卡片 `document-snippet-<id>` 高亮 match、严格解析畸形 `bad_core`、陈旧/错误/非激活隐藏、只读可用）、收藏、排序（修改/最近打开/创建/标题）、文件夹（最多三级，新建自动进入当前文件夹）、回收站与清空、多选批量操作、导入进度、单复数文案、设置（中/英文/浅/深/跟随系统）；书籍卡片显示作者与有效阅读进度（`Page X of Y` + 进度条，损坏/缺失隐藏；Alpha.16 自定义页码标签仅在阅读器显示，资料库卡片保持数字）。异步目录（Alpha.12 引入，Alpha.13/Alpha.14/Alpha.15/Alpha.16 保留）：`listDocumentsAsync`/`listFoldersAsync` 在只读 worker isolate 中执行既有 `list_documents`/`list_folders`（只读工作区允许，同步 API 保留）；latest-wins generation 防陈旧，docs+folders 原子应用；加载期间保留旧卡片，失败保留旧卡片并显示错误、后续刷新可恢复；打开 tab 的较新元数据不被旧快照覆盖。
- **编辑器**：
  - **富 Markdown 渲染（Alpha.14 历史交付，展示层；schema/原始 Markdown 不变）**：`features/editor/markdown_text.dart`（纯 Dart/ui/painting）经 `package:markdown` GFM AST 渲染，`page_painter.dart` 的 `paintTextBlock` 委托共享 `paintMarkdownText`/`measureMarkdownText`/`MarkdownTextPainter`，画布静态 Picture、缩略图、当前页 PNG、无限区域 PNG、PDF 300 DPI 叠加层一致；`plainTextFromMarkdown` 仍导出且旧纯文本行为/性能断言保留。支持：段落/空行与单换行、ATX/Setext 标题 h1–h6（相对基础字号倍数约 1.6/1.4/1.25/1.15/1.08/1.0）、粗体/斜体/粗斜体/删除线、行内代码与围栏/缩进代码块（等宽 + 由文本颜色 alpha 派生的轻底色/圆角/内边距，无语法高亮）、有序/无序/嵌套列表（单行 gutter 按最宽标记对齐）、静态任务 `[x]`/`[ ]`、引用缩进与 alpha 左侧竖线、水平线、下划线链接（仅样式，不可点击）、图片仅渲染 alt 文本（绝不读取 URL/网络/资产）、表格按行扁平化为 ` | ` 分隔（表头加粗）、原始 HTML/转义/未知内联按字面文本、footnote definition 按字面保留；所有装饰/底色只从有效文字颜色 alpha 派生，**绝不使用不透明白底**（保留源页透明叠加层）；保留裁剪到原 rect、透明度/几何/对齐、右下角溢出圆点；文本样式对话框共享富测量/裁剪预览（key `text-style-preview`）；Markdown 对话框预览 `softLineBreak: true` 以匹配画布单换行（有意差异）。纯文本段落走与旧 `_layoutText` 等价的快速路径以保持像素兼容；保护：100,000 UTF-16 代码单元上限、嵌套深度 24、块数 6000、内联 span 预算 8192、预解析守卫（ASCII 字母数字连续 run >2000、单行重复列表标记/缩进链 >96、引用深度 >96、内联分隔符密度 >8192）、有界解析 LRU 24（>16000 单元不缓存）、纯段落 O(n) 快路径；超限/过深/过复杂/解析异常回退旧 `plainTextFromMarkdown` 单 TextPainter 纯文本投影，不崩溃、不改写原始 Markdown。**明确不做**：WYSIWYG 光标编辑、可点击链接/任务勾选、Markdown 内嵌图片/资产/网络、语法高亮、LaTeX、表格网格列、PDF 矢量/可选中文字、自动适配文本框（Alpha.15 提供显式 `fitTextBox` 适应操作，不在样式更新中自动改高）、旋转文字；普通大段纯文本仍走旧单 TextPainter 布局，极端内联/病态输入回退纯文本投影。
  - **连续垂直滚动阅读（Alpha.14 引入，Alpha.15 扩展；历史交付，保留；书籍阅读模式 MVP）**：`core/reading_preferences.dart` 新增 `enum ReaderLayout { paged, scroll }`、`readerLayoutSettingKey='reader.layout'`、宽容 `decodeReaderLayout`（缺失/损坏/未知 → `paged`）与规范 `encodeReaderLayout`（`paged`/`scroll`）；全局工作区 settings，不在 `.meowo` 快照、不加入 purge 清理、只读不写、写失败吞掉；**默认仍为 `paged`**，现有分页行为/测试不变。更多菜单 `reader-layout-toggle`（仅书籍；en `Continuous scroll` / `Paged view`，zh `连续滚动` / `分页阅读`；`readerLayoutScroll`/`readerLayoutPaged`）；进入滚动前必须 `flush()` 成功且无未保存变更，失败保留分页并显示既有保存失败反馈；切回分页/Annotate/Select Text/T/系统返回/页面相关操作前提交当前滚动锚点。`features/editor/reader_scroll_view.dart`：`ReaderScrollMetrics` 确定性前缀和 fit-width 布局（最大内容宽 920、水平边距 16、页间隙 20、上下 chrome 预留 80、25% 视口阅读线锚、二分查找、有限/NaN/无穷/零防卫；支持百余至 2000 页与横屏矮视口）；自定义 metrics-driven sliver（`SliverMultiBoxAdaptorWidget`/`RenderSliverFixedExtentBoxAdaptor`）仅构建视口附近 tiles，远跳/恢复不构造中间页；每页 `RepaintBoundary` + 按页/矢量/图片 token 键控的静态 `ui.Picture` 缓存（释放旧 picture），仅在 live overlay 绘搜索高亮/链接/手柄；PNG 立即显示并在 SVG 就绪后升级；加载/错误占位与**显式 Retry**（不自动重试循环）；内部链接原位跳转，外部链接沿用安全复制弹窗不自动打开；空白点击切换 chrome；滚动锚点去抖 120 ms、视口窗口报告去抖 60 ms，外部导航经观察者跳目标并防重入；隐藏 chrome 继续 `ExcludeFocus`/`ExcludeSemantics`/`IgnorePointer`；键盘方向键滚动、PageUp/PageDown/Space/Shift+Space 走既有翻页路径、Ctrl+F/Esc 保持，缩放 ±/0 在滚动模式被忽略；**Alpha.15 滚动内文本选择/搜索定位**：`setTool` 在滚动布局中仅允许 `hand`/`textSelect`（不切回分页、不写 `reader.layout`，其他工具拒绝），`Select Text`/`T` 保持滚动并激活文本选择（已激活则保留现有选择）；新纯共享助手 `reader_text_selection.dart`（扁平 glyph/排序、容差 `max(6, fontSize*0.8)`、边界优先再中心、有限守卫）与分页共用；`ReaderPageTile` 仅在 page box 内以 `textSelect` 捕获指针（间隙/chrome/滚动条/手型滚动不受影响），支持点词/拖拽/反向/多行/手柄命中 `16/scale`/拖动阈值 `2/scale`/取消；非锚点可见页先异步预检文本层（generation/指针/挂载/控制器/页面身份守卫）再 pin 锚点不移动滚动（同步失败/保存失败/页面消失则回滚并恢复锚点同步）；选择只绘于 `_ReaderOverlayPainter`（accent `0xFF275D8C` alpha .26、手柄半径 `6.5/scale`、边框 `1.3/scale`），不进入静态 Picture/导出；真实用户滚动/间隙拖动/滚轮/程序跳转/resize/工具/布局/模式/页面结构/控制器替换/dispose 清选择，只读可选可复制且零写入，滚动无选择时保持零通知/零保存；**跨页选择与手柄自动滚动明确延后**。活动搜索命中经搜索结果身份 + `activeSearchMatchIndex` + 单调 `searchNavigationGeneration` 观察，首个有效 quad 中心用 `offsetForPagePointAtReadingLine` 定位到 25% 阅读线（clamp），空/非法 quads（含已存文本回退）回退页顶；同一活动匹配重选也重新定位；其他目录/书签/页面链接等导航仍到页顶。控制器 `readerTextLinesForDocumentPage`（缓存、LRU 提升/空安全）/`ensureReaderTextLinesForPageIndex`（单源页一次加载/去重/复用当前在途批次/失败与不可用集合/generation/dispose 守卫、只读允许）；布局切换双向/离开阅读/页面导航或结构变更/不可用均清选择。**Alpha.15 仍明确延后**：跨页文本选择/手柄自动滚动、滚动缩放/平移/双击、横屏双页/双栏、连续标注/编辑、分页/无限画布滚动、按文档独立布局、跨标签实时同步、自定义主题、重量级离屏预录。
  - **笔刷预设与最近颜色（Alpha.13 引入，历史交付，保留）**：`BrushPreset { fine, standard, bold, highlighter }`（1.5/2.5/5.0 pt 墨色、14.0 pt 高亮黄；`penBrushPresets`/`highlighterBrushPresets`）在颜色对话框按工具显示；应用预设只更新当前笔/荧光笔槽位的颜色与线宽，不切换工具（形状工具激活时仍保持形状工具，只更新笔槽）、不改压力曲线/历史/保存状态/选择、不写入最近颜色。`core/editor_preferences.dart`（由 `models.dart` 导出）：`editor.recentColors` 存工作区全局 settings，紧凑 JSON v1 `{"v":1,"colors":["#rrggbb",...]}`，最多 8 个不透明颜色、≤256 UTF-8 字节；损坏/非法/超限宽容解码为空，去重保留首次出现；编码拒绝超 8/非不透明/重复/超限。`EditorController.recentColors` 返回不可变快照；初始化 best-effort 加载（只读允许、失败忽略）；`setActiveColor` 记录最近颜色（移到最前/去重/截断 8），仅在非只读时 `setSetting` 持久化且吞掉错误（不影响颜色生效、保存状态/pending/历史/通知）；非不透明颜色不记录不入库。颜色对话框标题保持 `penColor`、可滚动，预设按钮 key `brush-preset-{fine,standard,bold,highlighter}`（语义含宽度 value、无新增可见 `pt` 文本），非空时显示最近颜色区 `recent-color-<hex>`（原色板 `color-swatch-<hex>` 不变），本地化色名复用，48 px 目标/Wrap，360 px/200% 可滚动，await 后复核 mounted/disposed。
  - **异步附件（Alpha.13 引入，历史交付，保留）**：`MeowoRepository.listAssetsAsync` 经只读 `list_assets` worker 执行（不在 `_workerWriteOps`，只读允许）；`deleteAssetAsync` 经 `delete_asset` worker 执行且 `delete_asset` 加入 `_workerWriteOps`，只读仓库前置返回 `workspace_read_only`（原生 `require_writable` 仍兜底）；同步 API 保留。顶层严格解析 `parseAssetListResponse`/`validateDeleteAssetResponse`（唯一非空 id、字段/引用严格规则、`referenced == references.isNotEmpty`、`referenceCount == references.length`、可选可空 `pageId/pageIndex/elementId/layerId`、`pageIndex` 非负整数；删除 id 匹配且 `deleted == true`；畸形响应 `bad_core`）。`AttachmentsSheet` 以 `_assets/_error/_busy/_loading/_reloadGeneration/_openingIds` + mounted/controller 身份/docId/generation 守卫：卸载失效；`_reload` 先 flush（可写且 `save_failed` 时阻止读取陈旧元数据）再异步加载，加载/错误/重试期间保留旧行；添加/删除/打开有 busy/只读/重复打开守卫，删除确认后复核资产仍存在且未引用、flush 后再删，成功后本地移除并刷新，原生竞态错误（`asset_in_use`/`asset_protected`/`asset_not_found`）本地化展示；key `attachment-add`/`attachment-<id>`/`attachment-delete-<id>`，禁用态/打开进度保留。`openAsset`/`openAttachment` 唯一临时目录 `meowo-open/<docId>/<uuid>/<safeName>` 在 Alpha.15 接入有界 best-effort 7 天自动清理（`open_temp_cleanup.dart` 仅遍历真实目录、跳过符号链接/特殊项、保留 root/doc 父目录、进程注册表保护当前打开叶目录；后台启动/12 小时/恢复 ≥6 小时节流触发，错误吞掉不产生 UI/设置写入；失败提取目录仍由 7 天清理回收，不在 viewer 返回时立即删除）。
  - **形状工具（Alpha.12 引入，历史交付，保留）**：直线 / 箭头 / 矩形 / 椭圆，以普通 `StrokeElement` 折线保存（`ShapeKind` + `shapePolyline`；无新元素 kind/schema）；使用笔颜色与笔宽（即使荧光笔工具激活）；拖拽实时预览仅画布 live，不进入静态缓存/导出；最小拖拽长度随缩放自适应（`max(2.0, 4.0/scale)`）且切页按页面身份取消预览/手势；退化/非有限拖拽拒绝且不产生历史/批次；只读/锁定/隐藏层拒绝；支持 book 源页批注、撤销/重做、持久化与 PNG/PDF 导出；形状为折线，**无填充、无端点/手柄/顶点编辑、箭头靠 retraced 折线**。
  - **文本与正文样式（Alpha.12 引入，历史交付，保留）**：`updateTextElementStyle` / `updateBodyStyle` 更新既有字段（字号、行高、颜色、对齐、透明度），保留 Markdown；控制器归一化字号 `4..200`（UI 滑杆 `8..72`）、行高 `1..3`、透明度 `0..1`（UI 百分比滑杆 0..1、20 档），非有限输入忽略；损坏文本几何修复为有限且最小 `40×24`、位于页面边界（无限画布用无限边界）；单次历史/撤销。正文样式对话框标题使用 `bodyTextStyle`；不支持 book 源页与无限画布（`body_no_book_source` 通知），book 笔记页可用。**Alpha.15 文本框显式适应内容**：`EditorController.fitTextElementToContent(id)` 以共享 `measureMarkdownText` 按当前 Markdown/宽度/字号/行高/颜色/对齐/透明度测量，设 `h=max(24, ceil(height))` 并 clamp 页面/无限画布边界，保留 x/y/w/Markdown/样式修复几何，可写/隐藏/锁定/只读/非文本/不存在守卫与单次历史（label `'text'`）；选择栏单选 `TextElement` 时显示 `selection-fit-text`（tooltip 新 ARB 键 `fitTextBox`，44×44，只读禁用），`updateTextElementStyle` 不会自动改高度（既有行为保留）。
  - **多选/排列（Alpha.12 引入，历史交付，保留）**：`additiveSelection` 工具开关（纯 UI 状态）+ 画布 Shift/Ctrl/Meta 临时 additive；additive 点选切换成员、空白保留集合（画布点击用 pointer-down 点防抖动），套索为并集（不移除已有选中），全选选择当前页可见未锁元素且只读允许；对齐 6 向（≥2，按 visualBounds 联合边界）、水平/垂直等间隙分布（≥3）、置顶/置底（仅所属图层内重排，保留相对顺序，仅 `elementOrder` 变化，单次历史）；不改变 `diffPage` 对元素索引变化 upsert 的既有契约；只读允许选择但写类排列禁用/拒写。
  - **页面背景（Alpha.12 引入，历史交付，保留）**：`PageSummary.copyWith(background:)` + `setPageBackground`；paged/infinite/book 笔记页可改，book 源页拒绝并通知 `book_source_immutable`；支持撤销/重做/保存/导出；页面导航器内改背景会刷新对应缩略图。
  - **Alpha.16 PDF 导出范围**：`data/export_models.dart` 新增 `PdfExportScope { all, current, custom, annotated, notes, bookmarked }`、`PdfExportPageSnapshot` 与纯 `resolvePdfExportScope`（排序/去重/范围内）；新 `pdf_export_scope.dart` 在挂载时快照页面与书签 ID，6 个 chip（key `pdf-export-scope-{all,current,custom,annotated,notes,bookmarked}`，零计数禁用、custom 始终可用，新增 3 个计数文案键），0 页报错、1 页直接导出、>1 页打开对话框；估算/`PdfExportJob`/取消/发布/覆盖/只读不变，PDF 仍静态压平无文本层。
  - **Alpha.16 PDF 页码标签**：`get_book_reader_info` 新增 `pageLabels`（`BookReaderInfo.pageLabels` 严格解析），仅合格未加密矢量 PDF（`vector=="svg"`、`book_source` 0<size≤128 MiB、≤5000 页、每标签 trim 后 ≤128 UTF-8 字节）读取 MuPDF `pdf_page_label`，有界 `/PageLabels` 预检（深度 ≤32/节点与 Nums ≤4096/环检测/严格 `/S,/P,/St,/Limits`）不使 reader info/outline 失败；异常/空/控制/超长/重复规范化标签/仅不可见字符标签回退数字，全部默认十进制返回 `[]`；`reader_page_labels.dart` 纯规范化/映射，`EditorController` 缓存/只读显示，`maybeAutoLoadReaderInfo` 自动加载（Annotate/非阅读模式书也加载），分页/滚动底栏、tile 语义、页面导航器、书签、搜索分组头、目录尾部、编辑器页码显示自定义标签；数字跳转 1..N 与资料库卡片保持数字；无新 ARB 键。
  - 编辑器既有能力保留：笔 / 荧光笔（source-over 高亮）/ 像素与整笔橡皮 / 指针与矩形/自由套索选择 / 移动 / 文本选择；文本框（Markdown 源码 + 实时预览）；页面正文；图片（裁剪、90° 旋转、翻转）；附件（引用保护、Linux/Android 系统打开）；图层（最多 5 层，显隐、锁定、透明度、排序）；页增删/复制、笔记页插入、页面重排（书内仅笔记页可移动、源页顺序固定）；全局快捷键、方向键平移、缩放/适应页面。
- **阅读工作台（Alpha.11 引入；Alpha.12/Alpha.13/Alpha.14/Alpha.15 历史保留并增强）**：书籍默认进入阅读模式（隐藏 app tabs/编辑栏；轻量 chrome：返回/标题/搜索/目录/书签/更多/页面文本/页面导航/上下页与进度/Annotate）；分页模式边缘点击或键盘/滚轮翻页、pinch/Ctrl+滚轮缩放、跨页保留缩放（切换 tab/控制器重置缩放，分页平移/缩放 clamp 不离开视口）、中央点击切换 chrome；文本选择工具（跨行/反向/单词、端点/手柄拖动、独立复制条、Ctrl+C 文本优先、只读可复制）；书内搜索（250 ms debounce、结果分组、200 匹配截断、取消/过期防护、无 OCR 说明）；**Alpha.14 连续滚动布局**（见上；仅书籍阅读模式，分页仍默认；Alpha.15 为其增加单页文本选择/复制与活动搜索命中精确定位）；**Alpha.13 已存文本回退**：`search_book_text` 可选 `mode`：`"vector"`（省略/默认，旧行为与错误完全不变）或 `"auto"`（非法/非字符串 `bad_request`）；响应成功与取消均带 `mode: "vector"|"stored_text"`。`auto` 仅当 `prepare_reader_book` 元数据资格成立（未加密矢量 PDF、`vector=="svg"`、`book_source` 0<size≤128 MiB）走向量路径，资格成立后源打开/渲染错误原样保留（不静默回退）；否则用已打开只读文档连接扫描非笔记源页 `text_content`（`source_index` 非空且 ≥0，按 `source_index,page_index,id` 排序，跳过非法/负/越界 `source_index`；不读取源资产、不创建临时文件、不搜索笔记页/正文/标题/作者/批注/表单/注释），仅 ASCII A–Z 大小写折叠、字面量 KMP 页内不重叠匹配、Unicode 空白/控制符折叠为单个空格并 trim，NULL/非法 UTF-8 清理并按 256 KiB/标量边界截断，snippet UTF-8 安全/无 NUL/≤160 标量且 ≤640 字节（保留原大小写），全局上限 200 命中（第 201 个时 `truncated=true`）；取消检查贯穿扫描前/每页/折叠与匹配中（约每 4096 标量），取消返回 `{cancelled:true,query,mode,matches:[],truncated:false}`；无任何存储文本返回 `vector_unavailable`（消息 `Book has no stored searchable text`），有文本但零命中返回成功空结果；回退匹配 `quads: []`（无坐标/页内高亮）、不跨页、无正则/通配、无 OCR。Dart `BookSearchMode { vector, storedText }`（wire `vector`/`stored_text`），`BookSearchResult.mode` 默认 `vector`、`textOnly`、`toJson` 输出 `mode`，缺失/null 视为 vector，非法值抛异常，空 quads 安全；仓库 `searchBookText` 固定发送 `mode:"auto"`。搜索面板移除非矢量书早期 `readerInfo.available` 门（目录/文本层/链接仍仅矢量可用），`textOnly` 时显示内联提示 `book-search-text-only-notice`（`searchTextOnlyNotice`：en “Matches use saved page text. Highlights are not available for this book.” / zh “匹配来自已保存的页面文本，此书不支持页内高亮。”）并在匹配导航时用阅读器 SnackBar 展示同一提示；目录/内部链接跳转（外部链接仅显示/复制不自动打开；深层目录在 360 px/200% 下缩进上限 6×16 px）；Page Text（导入提取文本可选择/复制，复制失败内联显示）；书签列表/标签/40 条上限/只读禁用；页面导航器跳页、All/Notes/Annotated/Bookmarked 过滤、缩略图瓦片、长按拖拽重排与末尾落点、删除确认、插入笔记页位置与背景选项；续读位置/书签存于工作区 settings（不进入 `.meowo` 快照）。Alpha.11 的 UI 审查收尾修复均保留并回归。
- **即时手感 / 性能（Alpha.12 引入，Alpha.13/Alpha.14/Alpha.15 保留）**：
  - **Alpha.15 `meowo-open` 有界自动清理（Dart + Android）**：新纯 `dart:io` 模块 `platform/open_temp_cleanup.dart`：常量 `openTempDirectoryName='meowo-open'`、保留 7 天、运行期 12 小时重复、resume 最小 6 小时节流、单次最多扫描 512 项/删除 64 个叶目录；`protectOpenTempPath`/`OpenTempRegistry` 进程内保护，`normalizeOpenTempPath`，`sweepOpenTemp` 仅按 `root -> 安全 doc 组件 -> UUID 叶真实目录` 遍历、不跟随符号链接/跳过特殊项、仅删除早于 minAge 的叶目录、检查/删除前复核注册表、保留 root/doc 父目录、错误吞掉、不触碰 `meowo-assets-*`；`MeowoApp`/`MeowoShell` 首帧后台触发 + 12 小时定时 + resume 节流、single-flight、dispose 取消；`EditorController.openAsset` 在创建叶目录前注册 future 路径；测试注入 no-op seam。Android `MainActivity.kt` 在既有 `ioExecutor` 上 `onCreate`/openFile/成功 staged 启动后机会式清理 `cacheDir/meowo-open/staged-<uuid>`：canonical 根/包含校验、仅真实非符号链接目录且 >7 天、跳过未来/符号链接/特殊/未知、两阶段 NIO `Files.walkFileTree` 不 FOLLOW_LINKS 且有界、`deleteStagedDirSafely` 安全删除、进程级 `openedStagedPaths` 复制前注册/仅在安全删除失败清理后移除；不改 manifest/FileProvider/MethodChannel 签名；`check_android_bridge.py` 新增静态断言。`meowo-open` 清理仅 best-effort OS 临时目录操作，跨进程/重启竞态与外部 viewer >7 天后仍打开旧文件可能失败为可接受限制；Android 清理运行期未测试（Dart 测试 + 静态校验）。
  - `MeowoRepository.extractAssetAsync` 经只读 `extract_asset` worker 执行（不加入 Dart `_workerWriteOps`，只读工作区允许；同步 `extractAsset` 保留兼容）；`AssetImageCache` 在并发 limiter 槽内异步提取，保持 disposed/stale、失败缓存不污染、pin/lease、延迟释放与 dispose 等待 limiter idle 后清理目录；`EditorController.openAsset`/`openAttachment` 异步提取到唯一临时目录 `meowo-open/<docId>/<uuid>/<safeName>`（避免同名覆盖与外部 viewer 读取竞态，含 busy/销毁防护；Alpha.15 接入 best-effort 7 天后台清理与进程保护，见下）。
  - 编辑/撤销/结构操作不再整页清空缩略图：仅按受影响 page id 失效（结构增删/撤销失效新增/删除页，重排像素不变不失效），仅 dispose 全清；`PageThumbnailCache` 既有 per-key generation/epoch 使陈旧在途结果不缓存。
  - 原生 worker（`take_lock=false`）在只读权限/文件系统条件下回退严格只读连接（`readOnly=true`、`query_only`，仅无 `-wal/-shm` 时 immutable 回退；不创建/归档/清理/加锁/写 sidecar；写操作返回 `workspace_read_only`；可写 worker 行为不变）。
  - 既有缓存/快路径保持：页 LRU 16、阅读文本层 LRU 12、图片 LRU 48/128 MiB（解码并发 4、lease/pin、800 ms retired grace）、分页矢量页缓存总 3 页（500 ms grace；Alpha.14 滚动新增独立 `BookVectorCache(maxEntries: 6)` active≤5，互不污染）、缩略图 32 项真 LRU、历史 100 步/48 MiB、静态 Picture key 排除 DocumentMeta 元数据、`diffPage` 快速比较与 `SaveBatch` 最小批次；Alpha.14 富 Markdown 解析缓存有界 LRU 24。
- **PDF/EPUB**：MuPDF 按内容识别并导入为固定页书籍；≤128 MiB 未加密 PDF 以按需 SVG 矢量显示，超过阈值、加密（含 owner-only）或 EPUB 使用 PNG 页面；普通文档/笔记页正文可编辑；书籍源页结构与正文/textContent/背景只读，可直接批注（手写/高亮/文本/图片/附件/形状），可插入笔记页编辑正文与背景。**富 Markdown（Alpha.14）**：页面文本/正文的 Markdown 在画布、缩略图、PNG 与 PDF 叠加层中按同一富布局渲染，但仍是展示层——原始 Markdown 字符串、schema、文本选择/搜索高亮与 PDF 源页文字转轮廓（无文本层）语义不变。**结构化阅读 API（目录/实时文本层/链接）仅适用于未加密矢量 PDF 且源 ≤128 MiB**；EPUB/加密/大源返回明确不可用原因（不尝试密码），无 OCR/扫描文本/批注搜索、无跨页匹配。**Alpha.16 页码标签**：`get_book_reader_info` 始终返回 `pageLabels`（合格未加密矢量 PDF ≤5000 页且每标签 ≤128 UTF-8 字节时可能非空，否则 `[]`），仅阅读 UI 显示，不写文档/设置/新导出字段。**书内搜索**：矢量合格书籍走 MuPDF 文本层搜索（quads 高亮）；非矢量/不合格书籍在存在导入时保存的源页 `text_content` 时可回退已存文本搜索（仅 ASCII 大小写折叠的逐页字面匹配，无 quads/高亮，不与矢量搜索语义等价，不搜笔记页/标题/批注）。**资料库搜索片段（Alpha.16）**：只基于 catalog `search_text` 的响应加性字段，不打开页 DB/不改变搜索匹配范围与旧客户端响应。
- **导出**：`.meowo` 一致快照、当前页 PNG、压平 PDF（源页矢量 + 笔迹/荧光笔/形状折线矢量 + 文本/图片/附件约 300 DPI 透明叠加；源页可见注释/表单外观压平、文字转轮廓；Alpha.14 文本叠加层含富 Markdown 排版；**Alpha.16 导出范围**新增 Annotated pages/Note pages/Bookmarked pages 选择与计数、零计数禁用、custom 保持既有解析/错误，导出管线与静态无文本层语义不变）。桌面/Android 使用临时目标/SAF 流式复制与取消清理；Android `--verify-only` 校验 arm64-only 与精确 `.so` 集合。
- **数据安全**：流式资产读写、元素级增量事务保存、严格 schema/字段/路径/UTF-8 校验（含 `textContent` ≤256 KiB 与更严格 `book_json`）、标题 500 字节按码点截断、命令级撤销（最多 100 步 / 48 MiB）、保存失败保留待保存批次并阻止离开、第二实例只读与只读目录 immutable 回退、崩溃一致原子发布（no-replace/普通文件覆盖/拒绝目录/符号链接）、Android 进程级引擎复用、SAF 流式文件桥；**Alpha.16 仍为 schema v2，无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/设置键**；形状为普通 stroke、样式/背景用既有字段；`reading.*`/`bookmarks.*`/`editor.recentColors`/`reader.layout` 仅存 workspace settings，不在 `.meowo` 快照；`meowo-open` 清理只动 OS 临时目录。
- **本地化/无障碍**：Alpha.16 新增 4 个 en/zh 同步 ARB 键：`searchMatchContext`（`Match context: {snippet}`/`匹配上下文：{snippet}`）、`exportAnnotatedPages`（`Annotated pages ({n})`/`有标注的页面（{n}）`）、`exportNotePages`（`Note pages ({n})`/`笔记页（{n}）`）、`exportBookmarkedPages`（`Bookmarked pages ({n})`/`已加书签的页面（{n}）`）；Alpha.15 键 `fitTextBox`（`Fit text box`/`适应文本框`）保留；Alpha.14 键 `readerLayoutScroll`（Continuous scroll/连续滚动）、`readerLayoutPaged`（Paged view/分页阅读）保留；Alpha.13 键 `brushPresets, brushPresetFine, brushPresetStandard, brushPresetBold, brushPresetHighlighter, recentColors, searchTextOnlyNotice` 保留；键与消息参数一致，生成 l10n 仅由 `flutter gen-l10n` 产生。滚动 tiles/布局切换/重试占位/选择条/页标签复用既有本地化，无页标签新键；360 px/200% 与横屏可滚动回归，卡片片段具 `Semantics` 标签并 `ExcludeSemantics` 保护富文本读屏；隐藏 chrome 仍焦点/语义/指针排除。

完整边界、协议与已知限制见 [docs/agent/README.md](docs/agent/README.md) 与 [docs/agent/architecture.md](docs/agent/architecture.md)、[format.md](docs/agent/format.md)、[protocol.md](docs/agent/protocol.md)、[ux.md](docs/agent/ux.md)。

---

## 仓库结构

```text
apps/meowo/                     Flutter 应用（Android + Linux）
  lib/
    main.dart                   启动与资料库打开
    app/                        应用外壳、主题、WorkspaceController（Alpha.12 异步目录）、PopScope 生命周期
    core/                       FFI 绑定、错误、强类型模型（含 reader_models/reading_preferences；Alpha.16 DocumentSearchSnippet/snippets、BookReaderInfo.pageLabels；Alpha.14 ReaderLayout/reader.layout；Alpha.13 editor_preferences、BookSearchMode）
    data/                       仓库层（Alpha.16 includeSnippets 与严格响应解析；Alpha.16 export_models PdfExportScope/resolvePdfExportScope；Alpha.13 listAssetsAsync/deleteAssetAsync；Alpha.12 extractAssetAsync/listDocumentsAsync/listFoldersAsync）、增量 SaveBatch、导出模型
    features/library/           资料库界面与导入流程（Alpha.16 搜索片段卡片/网格高度；SAF 流式缓存、文件夹继承、阅读进度/Recently opened、加载/刷新保留）
    features/editor/            编辑器控制器、画布、绘制、导出任务、面板、reader_ui/reader_sheets、Alpha.16 reader_page_labels/pdf_export_scope、Alpha.15 reader_text_selection/fit、Alpha.14 markdown_text/reader_scroll_view、Alpha.13 brush_presets/颜色对话框/AttachmentsSheet 守卫、Alpha.12 形状/样式/背景对话框
    l10n/                       ARB（zh/en，Alpha.16 新增 4 键）、error_text、count_text 与生成代码（generated 不手改）
    platform/                   Android SAF / 文件桥接（pick/open/copy/delete/附件）、Alpha.15 open_temp_cleanup（meowo-open 7 天有界清理）
    ui/                         主题令牌、文本字节限制、错误反馈、通用对话框
  android/                      Kotlin MainActivity（Alpha.15 staged-* 有界 7 天清理）/MeowoApplication 文件桥与进程级引擎
  test/                         Flutter 单元/集成/Widget 测试（28 个文件 486 用例；Alpha.16 新增 export_scope_test 并扩展 models/core_integration/workspace_library/library_ui_progress/reader_models/reader_controller/reader_integration/reader_ui/l10n 测试）
packages/meowo_core/native/     C++23 核心
  include/meowo_core.h          稳定 C ABI（6 个函数，JSON 命令）
  src/common/                   错误、SQLite RAII/只读回退、严格字段/UTF-8/原子发布
  src/workspace.*               工作区锁/只读/三态探测/归档/文件夹/回收站/设置（分页）/搜索（Alpha.16 includeSnippets 片段）/排序（含 Alpha.12 worker 只读回退）
  src/document_store.*          规范化 schema v2、严格校验、批次事务、快照
  src/asset_store.*             流式 BLOB 写入/提取、512 MiB 上限、事务引用保护
  src/book_ops.cpp              PDF/EPUB/Markdown 导入、SVG 渲染、统一 PDF 导出、阅读器只读 op 编排（Alpha.16 pageLabels 始终输出）与 Alpha.13 已存文本搜索回退
  src/mupdf_import.cpp          MuPDF 页面 PNG/文本、元数据、SVG
  src/mupdf_export.cpp          MuPDF PDF writer、注释/表单压平、矢量笔迹、取消
  src/mupdf_reader.*            阅读器 outline/结构化文本/链接/搜索只读提取（Alpha.16 PDF 页码标签与有界 /PageLabels 预检）
  tests/                        GTest 108 用例/8 套件（Alpha.16 Workspace 26/BookReader 37 新增片段/页标签用例；CTest wrapper 1/1）；基准、大 PDF 压力工具
scripts/                        构建、验证、Android 静态校验（Alpha.15 含 staged 清理断言）、基准、压力、MuPDF 引导
docs/agent/                     架构/格式/协议/UX/测试、计划、交付/审计报告、HANDOFF/决策
dist/                           Alpha.16 打包产物与 SHA256SUMS（旧 Alpha.15 二进制已移除；见 dist/README.md）
```

---

## 数据与兼容性

- 资料库：`workspace.sqlite` schema v2；文档：`documents/<id>.meowo` 单文件 SQLite schema v2；均校验全部表列/主键与严格 JSON 元数据。Alpha.11/Alpha.12/Alpha.13/Alpha.14/Alpha.15/Alpha.16 均不改变 schema。
- 大 PDF 导入/提取不整文件进内存；单资产上限 512 MiB；源拒绝目录/FIFO/设备（源符号链接按目标校验），输出/提取目标拒绝目录/符号链接/特殊文件；覆盖导出不损坏已有目标。`extractAssetAsync` 复用同一原生流式实现与错误语义（目标目录/符号链接 `file_write_failed`、BLOB 不一致 `asset_corrupt` 保留旧目标并清理临时文件、父目录按需创建）；`listAssetsAsync` 复用 `list_assets`（只读允许），`deleteAssetAsync` 复用 `delete_asset` 并做只读前置拦截与引用保护，未新增原生错误码。Alpha.14/Alpha.15 无原生功能变更；Alpha.16 为原生加性只读响应字段/请求字段（`pageLabels`/`includeSnippets`）与核心版本 `1.0.0-alpha.16`，无新 op/错误码/白名单/表/索引。
- 单文档 `paged` 1–500 页（500 页上限不适用于 `book`）；`infinite` 恰好 1 页；每页 1–5 层；页面尺寸 ≤20000 pt；`book` 源页顺序/结构/正文/背景不可变、可在源页批注元素（含形状）；book 笔记页可编辑正文与背景。
- 新功能的数据表示：形状 = 普通 `stroke` 元素折线（箭头 retraced、矩形/椭圆闭合首尾同点，无新 kind）；文本/正文样式 = 既有元素/正文 JSON 的 `fontSize/lineHeight/color/align/opacity` 字段；页面背景 = 既有 `pages.background`；`additiveSelection` 为纯 UI 状态不落盘；Alpha.14 富 Markdown 渲染与连续滚动布局、Alpha.15 滚动文本选择/搜索定位/文本框显式适应/临时目录清理、Alpha.16 资料库片段（仅响应派生）、PDF 页码标签（仅响应派生）、导出范围（仅 UI 快照/选择）均不新增文档字段/元素 kind/表/列/索引/FTS/迁移/持久缓存/sidecar/设置键，原始 Markdown 字符串保持原样，`reader.layout` 仅工作区全局设置（`paged`/`scroll`，非法/缺失回退 `paged`）。
- 工作区全局持久设置：`editor.recentColors`（紧凑 JSON v1，最多 8 个不透明颜色/≤256 字节，不进入 `.meowo` 快照、不加入 purge 清理）、`reader.layout`（`paged` 或 `scroll`，不进入 `.meowo` 快照、不加入 purge 清理）；均只读不写、损坏宽容回退、设置失败吞掉不影响操作。
- **不兼容旧 Alpha 工作区**：检测到旧/损坏工作区时自动归档 `workspace.sqlite*`（含 journal）、`documents/`、`.import/` 到 `legacy-archive-<时间戳>/`（失败回滚）并新建资料库，启动后提示归档路径；归档保留旧数据但新应用不会列出。
- 搜索：资料库搜索使用缓存每文档搜索文本，包含导入 PDF/EPUB 提取文本（≤256 KiB/页）与正文/文本元素/附件名；Alpha.16 可选 `includeSnippets` 仅从既有 catalog `search_text` 生成片段，不打开页 DB、不建临时文件/索引；**书内搜索**按需通过原生 MuPDF 对未加密矢量 PDF 提取文本搜索（不落盘索引，最多 200 匹配，无 OCR/批注/注释搜索/跨页匹配）；非矢量/不合格书籍在存在已保存源页 `text_content` 时按需走已存文本回退（只读同连接扫描、无临时文件/新表/索引，仅 ASCII 大小写折叠的页内字面匹配、无坐标/quads/高亮，不搜笔记页/标题/批注；无存储文本返回 `vector_unavailable`）。资料库目录刷新由异步 worker 执行，结果语义与同步 API 一致。`get_book_reader_info` 的 `pageLabels` 仅合格未加密矢量 PDF 且 ≤5000 页返回（每标签 ≤128 UTF-8 字节，异常/重复/不可见标签回退数字；全部默认→`[]`），不持久化。
- 阅读状态：`reading.<docId>`（≤128 B）与 `bookmarks.<docId>`（≤40 条/≤4096 B）存于 workspace `settings`，不包含在 `.meowo` 快照中；只读不写；purge 后 best-effort 清理，trash/restore 保留；`editor.recentColors` 与 `reader.layout` 为工作区全局设置（非按文档），只读不写，设置写失败被吞掉，不参与 purge 清理；Alpha.16 未新增设置键，页码标签/搜索片段/导出范围均不持久化。

详细 schema 与不变量见 [docs/agent/format.md](docs/agent/format.md)，协议与 worker 语义见 [docs/agent/protocol.md](docs/agent/protocol.md)。

---

## 验证与已知限制

**Alpha.16 最终验证（2026-12-21，Linux x64 本机）**

- `scripts/verify.sh --bench` **exit 0**（日志 `/tmp/opencode/alpha16-verify.log`）：Android bridge 静态校验（`python3 scripts/check_android_bridge.py`）与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper **1/1** 通过；直接 GTest **108/108 tests、8 suites**（Workspace 26/DocumentStore 7/AssetStore 6/BookImport 11/BookExport 11/MupdfImport 3/MupdfExport 7/BookReader 37；Alpha.16 新增片段/页标签用例）；`flutter gen-l10n` 成功（新增 4 键）；`flutter analyze` **No issues found**；Flutter **486/486 All tests passed（28 个测试文件）**（新增 `export_scope_test.dart`，扩展 models/core_integration/workspace_library/library_ui_progress/reader_models/reader_controller/reader_integration/reader_ui/l10n 测试）。
- **Release 基准（Release，Linux x64）**：`add_64mib_asset_ms` 116.809342、`create_500_pages_ms` 20.652863、`extract_64mib_asset_ms` 22.949896、`load_20k_strokes_ms` 176.647902、`load_empty_page_in_500_doc_ms` 0.268145、`open_500_page_doc_ms` 2.824902、`save_20k_strokes_ms` 496.493412、`save_single_element_avg_ms` 5.9370731、`rss_after_500_pages_mib` 11.984375、`rss_after_20k_strokes_mib`/`peak_rss_mib` 144.62109375 MiB（峰值含 20k 笔迹 JSON 夹具）。
- **Release 压力（`scripts/stress_large_pdf.sh` exit 0，日志 `/tmp/opencode/alpha16-stress.log`）**：120 MiB 矢量 PDF（`source_bytes` 125,830,077 B）导入 450.749348 ms、SVG 213.073816 ms、`get_page` 0.23756 ms、导出 210.684684 ms、输出 3,754 B / 2 页 / `vector=svg` / `vector_pages=2` / fallback 0 / `svg_bytes=7,895` / `vector_page_available=true` / 峰值 RSS 14.34765625 MiB；329 MiB PDF（`source_bytes` 344,982,461 B）导入 1165.968012 ms、SVG 0、`get_page` 0.251163 ms、导出 7.346929 ms、输出 12,697 B / 2 页 / `vector=raster` / `vector_fallback_reason=large_source_raster` / `fallback_pages=2` / `vector_pages=0` / `vector_page_available=false` / 峰值 RSS 14.484375 MiB。
- **发布产物（`dist/`，本地构建，未 push/未发布；二进制被 `.gitignore` 忽略，发布提交只跟踪 `dist/README.md` 与 `dist/SHA256SUMS`）**：
  - Linux：`dist/meowo-1.0.0-alpha.16-linux-x64.tar.gz`，**42,099,227 B**，SHA256 **`22918bbde80f63f51481e24d8d96cb21e011652ec06075e11288c5ae563b8f32`**；顶层 `meowo-1.0.0-alpha.16-linux-x64/bundle/meowo`；解压到 `/tmp/opencode/meowo-alpha16-smoke` 后 8 秒冒烟 `timeout 8s bundle/meowo` 退出 124（正常超时）无崩溃，日志 `/tmp/opencode/meowo-alpha16-smoke.log` 仅 Impeller OpenGLESSDF 与无害 GTK 光标主题提示；非完整人工交互验收。构建日志 `/tmp/opencode/alpha16-build-linux.log`。
  - Android：`dist/meowo-1.0.0-alpha.16-android-arm64.apk`，**32,694,042 B**，SHA256 **`f2a4b72ba435274d87fe05715aa35c5914ce13a5b4c3100d5e190054f7404df3`**；包名 `app.meowo`，versionCode `16` / versionName `1.0.0-alpha.16`，minSdk 31 / targetSdk 36 / compileSdk 36，仅 `arm64-v8a`；`libapp.so` 8,389,512 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,673,400 B；Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`、SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`、MD5 `85c9628a7275923d0f30d6a55b812e63`；`scripts/build_android_apk.sh --verify-only` 通过（仅静态校验；debug 签名内部测试）。构建日志 `/tmp/opencode/alpha16-build-android.log`。
  - 旧 Alpha.15 二进制已移除；`dist/SHA256SUMS` 已更新且 `sha256sum -c` 通过；`dist/README.md` 由 main 重写为 Alpha.16。历史 Alpha.15（GTest 97/97、Flutter 442/442/27 文件、Linux 42,075,501 B SHA256 `9ed4913236af8899c794251eeb206f80fd45bdfce583f28937dba0ab6ff3ee73`、Android 32,681,646 B SHA256 `b67b3c9c2fc0a91211358be9de48562e23e79e49e5fc71e647e2eb233f2d3279`）及更早版本记录仅历史，见 [Alpha.15 报告](docs/agent/reports/2026-12-20-alpha15-scroll-polish.md) 等，不覆盖 Alpha.16。
  - **验证范围与未验证项**：**Alpha.16 未在 Android 模拟器或真实 Android 设备运行**；真实 Android arm64 设备未验证（无设备）；`dist/` arm64 APK 仅构建 + 静态校验，未安装运行；Linux 仅 8 秒冒烟（exit 124，非完整交互验收）；Android 端 7 天清理仍仅静态断言 + Dart 测试、Kotlin 运行期未验证；Alpha.11 x86_64 审计模拟器 E2E（[testing.md](docs/agent/testing.md) §5.4）与 Alpha.15/Alpha.14/Alpha.13/Alpha.12 历史验证仅为历史，不覆盖 Alpha.16；不 push、不发布。

**已知限制（Alpha.16）**

- **验证/产物**：真实 Android 设备未验证（无设备）；Alpha.16 未在模拟器运行；Linux 未做完整人工交互验收；`dist/` arm64 APK 仅构建+静态校验，debug 签名内部测试不能用于商店；Android 清理 Kotlin 运行期未测试；不 push、不发布。
- **资料库搜索片段（Alpha.16）**：仅基于 catalog `documents.search_text`（不打开 `.meowo` 页 DB、不提供来源页码/元素定位）；仅 ASCII `A`–`Z` 大小写折叠（非 ASCII 精确），`%`/`_`/`\` 为字面量而非通配；跳过 `search_text` 开头标题回显（仅标题命中无片段）；`search_text` >8 MiB 行仍匹配但无片段；查询 >1024 UTF-8 字节返回匹配但无片段；每文档最多 1 条片段、总长 ≤160 Unicode 标量且 ≤640 UTF-8 字节、居中保留大小写、控制/空白折叠单空格+trim；无 OCR；畸形片段响应 `bad_core`；陈旧/错误/非搜索状态隐藏片段。
- **PDF 页码标签（Alpha.16）**：仅未加密矢量 PDF（`vector=="svg"`、`book_source` 0<size≤128 MiB）且源页 ≤5000、每标签 trim 后 ≤128 UTF-8 字节；异常/空/控制/超长/重复规范化标签/仅不可见字符（空白/零宽/BOM/双向控制等）标签回退数字；畸形/环/过深/过大 `/PageLabels` 树跳过自定义标签返回 `[]`，不使 reader info/outline 失败；全部默认十进制返回 `[]`；资料库卡片与数字跳转保持数字；不持久化、不写设置/文档；无新 ARB 键。
- **PDF 导出范围（Alpha.16）**：仅 UI 选择范围与计数（all/current/custom/annotated/notes/bookmarked；零计数禁用、custom 始终可用），底层导出管线、取消/估算/覆盖/只读与静态压平无文本层语义不变；旧私有 `_PdfRangeDialog` 已由 `pdf_export_scope.dart` 取代；无跨文档合并导出。
- **保留限制（Alpha.15 及更早）**：滚动文本选择仅单页锚点归属、跨页选择与手柄自动滚动延后、`textSelect` 页面矩形内拖拽选择不滚动、非锚点页先预检命中并 pin、选择仅 live overlay 不入静态/导出、只读零写入；连续滚动仅书籍阅读模式 fit-width 只读呈现，无滚动内缩放/平移/双击/双页/连续编辑、活动搜索命中取首个有效 quad 中心定位 25% 阅读线、空 quads 回退页顶；`meowo-open`/Android `staged-*` 清理 best-effort 7 天（跨进程/重启竞态、外部 viewer 7 天后旧文件可能失败、失败目录保留至 7 天清理、Android Kotlin 未运行期验证）；文本框适应仅显式 `fitTextElementToContent`/`selection-fit-text`（`updateTextElementStyle` 不改高、页底可能保守修复 y）；富 Markdown 仅展示层（无 WYSIWYG/可点击链接/任务/内嵌图片/网络/高亮/LaTeX/表格网格/PDF 文字层）；阅读工作台/已存文本回退无 OCR/跨页匹配/高亮（回退 quads 空）；形状无填充/端点/手柄/顶点编辑；无 Windows 工程；无覆盖率/fuzz/独立安全审计/完整 TalkBack/键盘审计；未包含完整 AGPL-3.0 文本与最终依赖许可证包。
