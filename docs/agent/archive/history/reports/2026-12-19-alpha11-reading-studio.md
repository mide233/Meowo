# 2026-12-19 · Alpha.11 Reading Studio 交付报告

- 状态：`Delivered + verified on feat/alpha11-reading-studio（UI 审查关闭；最终 verify/bench/stress/build/dist 完成；Alpha.11 x86_64 审计模拟器关键阅读流程 E2E 通过；未 push/未 release；真实 Android arm64 真机未验证）`
- 分支：`feat/alpha11-reading-studio`（基线 `bba0a2e` Alpha.10）
- 版本：**`1.0.0-alpha.11+11`**（核心 `1.0.0-alpha.11`）
- 代码提交：`9cb3d9d`（core/native 阅读只读 API 与进度字段）、`5a3b3aa`（Dart/Flutter Reading Studio、阅读 UI、性能与测试）；文档/Alpha.11 打包提交 `cbea2ad`（最终交接回填提交为分支 HEAD 本地提交），**不 push、不发布**
- 新 OpenCode 会话 `ses_d71373717ffeGYrLGlkRVwJGKl` 创建后已按用户“不开新窗口”要求立即中断，后续在当前会话继续推进（见 HANDOFF.md）；其余最终验证/产物/提交事实均已在本文档及长期文档记录
- 目标：把 Meowo 从“可批注书籍画布”升级为阅读/笔记工作台（结构化文本层/选择、书内搜索、目录/链接、阅读模式/续读/书签/页面导航/重排、资料库进度、性能与缓存加固），**保持 schema v2 不变**（无新表/列/FTS/迁移/持久缓存/sidecar）、只读安全、流式 I/O、中英 l10n、真实 FFI/C++ 测试与诚实文档。目标已达成。

---

## 1. 交付内容

### 1.1 原生核心（C++23 / MuPDF 1.26.3）

| 文件 | 状态 | 内容 |
|---|---|---|
| `src/mupdf_reader.{h,cpp}` | 新增 | 阅读器只读提取：outline（5000 节点/深度 32/title 1024 B/URI 2048 B/环检测）、结构化文本行/字符 quad（display 点坐标、20,000 chars/页、2,000 links/页）、`fz_search_stext_page_cb` 书内搜索（snippet ≤160 标量、≤64 quads/匹配、200 匹配截断、页 text 构造 20,000 chars/4,000 lines/4 MiB、协作取消） |
| `src/book_ops.cpp` | 修改 | `get_book_reader_info`/`get_book_page_reader_data`/`search_book_text` 编排：资格判断与 `reason`、流式临时源提取（`meowo-reader-<id>/source.pdf`，0700/0600 best-effort，`TempPath` 清理）、严格参数校验、`outline_load_failed`/`vector_unavailable`/`source_unavailable`/`source_open_failed`/`text_layer_too_large`/`page_reader_failed` 错误语义、页 JSON 4 MiB 上限、失败继续/排序、取消响应 |
| `src/workspace.{h,cpp}` | 修改 | 只读白名单加入 `list_settings`、`get_book_reader_info`、`get_book_page_reader_data`、`search_book_text`；`list_settings`（prefix + 新增 offset 分页）；`list_documents`/`search` `sort:"opened"`（`ORDER BY last_opened DESC, id DESC`） |
| `src/document_store.cpp` | 修改 | `open_document` 页摘要 `annotationCount`；`get_page` 返回 `textContent`（读取 UTF-8 清理/≤256 KiB 防御）；`save_document` 对显式 `textContent` 严格校验有效 UTF-8 且 ≤256 KiB（省略保留）；`book_json` 严格校验（字符串字段 UTF-8、`format`/`vector` 枚举、`encrypted` 必填 bool、`pageCount` 整数范围），非法 `invalid_document_format` |
| `src/common/util.h`、`CMakeLists.txt` | 修改 | 核心版本 `kCoreVersion = "1.0.0-alpha.11"`；纳入 `tests/book_reader_test.cpp` |
| `tests/book_reader_test.cpp` | 新增（20 用例） | 见 §3 覆盖 |

**只读 API 契约摘要（以 `protocol.md §5.1` 为准）**
- `get_book_reader_info {documentId}`：仅未加密 PDF 矢量书（`format=="pdf"`、`vector=="svg"`、`encrypted==false`、`book_source` 存在且 `0 < size ≤ 128 MiB`）尝试打开源；否则 `available:false, outline:[], reason`（`epub_fixed_page`/`encrypted_pdf`/`large_source_raster`/`source_unavailable`/`source_open_failed` 或保留的 `vectorFallbackReason`）。不尝试密码、不抽取。返回 `{available,reason,pageCount,outline:[{title,pageIndex(0-based|null),uri,children}]}`；内部目标解析后 `uri=""`，外部/未解析保留 URI；`fz_load_outline`/转换失败抛 `outline_load_failed`，真正无目录返回 available + 空数组。
- `get_book_page_reader_data {documentId, pageIndexes}`：1..8 个互异严格整数（0-based 源页）；返回 `{pages:[{index,width,height,lines:[{text,bbox,fontSize,chars:[{c,quad}]}],links:[{rect,uri,pageIndex|null,external}]}], failures:[{index,error:"text_layer_too_large"|"page_reader_failed"}]}`；坐标均为 display 点（左上原点，不二次变换）；单页超限不返回半页，单页失败继续其他页；`vector_unavailable`/`source_unavailable`/`source_open_failed`。
- `search_book_text {documentId, query, cancelPath?}`：query 严格 UTF-8、无 NUL、trim 后非空、≤1024 UTF-8 B、至少一个非空白/控制可见字符；返回 `{query, matches:[{index(0-based), snippet(≤160 标量, 控制/空白规范化), quads(≤64)}], truncated, cancelled?}`；不搜索注释/表单/OCR/扫描图、不跨页；取消返回 `{cancelled:true, query, matches:[], truncated:false}` 并清理临时文件；超预算抛 `text_layer_too_large`，单页异常抛 `page_reader_failed`。
- `list_settings {prefix?, offset?}`：prefix 空或 ≤64 B `[A-Za-z0-9_.-]`；offset 严格 int 0..INT32_MAX（缺省 0）；按 key 升序 `LIMIT 501 OFFSET ?`，返回最多 500 项 + `truncated`。
- 无 schema 变化（仍 v2）；无持久缓存/FTS/sidecar；所有阅读 op 为只读且可在只读工作区/worker 模式使用。

### 1.2 Dart 数据层与控制器

| 文件 | 状态 | 内容 |
|---|---|---|
| `lib/core/reader_models.dart` | 新增 | `TextQuad` 几何（bounds/center/contains/distanceTo/退化处理）、`PageTextChar`/`PageTextLine`/`BookLink`/`BookOutlineNode`（节点/深度上限）/`BookReaderInfo`/`BookPageReaderData`/`BookPageFailure`/`BookPageReaderBatch`/`BookSearchMatch`/`BookSearchResult`/`BookSearchStatus`/`BookmarkEntry`；严格 JSON 解析（重复索引/非法类型/非有限值拒绝） |
| `lib/core/reading_preferences.dart` | 新增 | `reading.<docId>`（JSON v1 ≤128 B）与 `bookmarks.<docId>`（JSON v1 ≤40 条、≤4096 B、label trim ≤40 标量且 ≤120 UTF-8 B）编解码；坏 JSON 宽容解码为空/跳过、去重；encode 超限返回 null |
| `lib/core/models.dart` | 修改 | 导出上述两文件；`PageSummary.annotationCount`（默认 0、读取非负防御、copyWith）；`PageModel.textContent`（只读元数据，解析保留、copyWith 保留、`toPageWriteJson` 不回写）；`PageModel.annotationCount` 由内存图层元素计数 |
| `lib/data/repository.dart` | 修改 | 异步 worker 方法 `getBookReaderInfo`、`getBookPageReaderData`（空请求短路）、`searchBookText`、`listSettings`；`collectListSettingsPages` 自动 offset 分页聚合（严格校验每页 items/类型/重复 key/truncated 空页/offset 前进/INT32/最多 1000 页，错误 `bad_core`）；只读工作区允许阅读读取；`getPage`/`openDocument` 解析新字段 |
| `lib/data/save_batch.dart` | 修改 | `diffPage`/`estimateDiffWeight` identity、正文结构化相等比较快路径（避免重复 JSON encode、最小批次语义不变） |
| `lib/features/editor/editor_controller.dart` | 修改 | 书籍默认 `readerMode=true`+hand+续读；`loadReaderInfo`（去重/缓存/refresh/generation/dispose）；页文本/链接 ±1 预取（bounded LRU 12、保护当前页、失败记录、`vector_unavailable` 静默不可用、过期丢弃、源页→文档页映射、`goToSourcePage`/`goToBookLink`）；`EditorTool.textSelect`/文本选择（单词/跨行/反向/复制 `\n` 拼接/只读/清除/不写模型历史）；`searchInBook`/`clearBookSearch`/`goToSearchMatch`/`nextSearchMatch`/当前页匹配高亮状态；书签 CRUD/错误码/cap/标签/只读拒绝/失败回滚/孤儿清理与 undo 恢复、redo 再清理；`canReorderPage`/`reorderPage` 最小 `pageOrder` batch、book 仅笔记页+源序保护、undo/redo 保持当前页 ID/图层/选择；`_pruneSelection` early return、`_assetIdsFor` identity cache、实时擦除增量摘要计数、`_updateSummaryForPage`/`_syncSummaryAnnotationCount` |
| `lib/features/editor/page_thumbnail_cache.dart` | 修改 | 32 项真 LRU（命中/peek 触摸）；按 key generation + epoch 失效在途结果（陈旧完成返回 null 不缓存）；按键/批量失效；任务异常不缓存 |
| `lib/features/editor/book_vector.dart` | 修改 | `BookVectorPage` disposed 防护；`BookVectorCache` 有界总 3（active+retired LRU）、同 key 去重、500 ms retired grace 恢复、过期/销毁丢弃、解析 null 标 unavailable、陈旧/真实失败处理 |
| `lib/features/editor/asset_cache.dart` | 修改 | 解码并发限 4；desired 跟踪丢弃陈旧加载；pins/`AssetImageLease`；800 ms 延迟释放与 retired 恢复；真实失败缓存；dispose 立即解决未完成 future 并延迟清理临时目录 |
| `lib/features/editor/page_painter.dart` | 修改 | Markdown 正则提升为顶层常量；`_paintStrokeData` 直接消费 `StrokePoint`/默认曲线复用，避免每笔临时列表；渲染像素语义保持 |
| `lib/features/editor/canvas_view.dart` | 修改 | 阅读模式手势/链接命中/边缘翻页/中央切换 chrome；文本选择拖动/单词/手柄（反向与点词手柄拖动修复）；搜索高亮/选择 quads/链接仅 live overlay；`_StaticSceneKey` 忽略 DocumentMeta 身份/标题/updatedAt（按 kind/paper/brushes/page/vector/imageTokens）；`shouldRepaint` 精确比较；`Ctrl/Cmd+滚轮` 指针缩放、普通滚轮 fit 节流翻页/缩放后平移、跨页保留缩放；切换 tab/控制器重置缩放；paged 平移/缩放 clamp 不离开视口；链接命中仅 reader mode 书籍可见区 |
| `lib/features/editor/editor_bars.dart` | 修改 | 书籍更多菜单阅读入口（搜索/目录/Page Text/Overview/Bookmark/Bookmarks/Reading mode）；`TextSelectionBar`（key `text-selection-bar`，Copy/Clear）；底部 `textSelect` 工具按钮 |
| `lib/features/editor/editor_panels.dart` | 修改 | 页面导航器：跳页校验、过滤 All/Notes/Annotated/Bookmarked、`ValueKey(pageId)`、批注/书签标记/语义（`pageTileSemantic`+单复数）、滚动当前页、长按拖拽重排+边缘自动滚动+`page-drop-end`、只读禁用、操作菜单（书签/编辑标签/插入/复制/删除）、删除确认对话框（`page-delete-confirm`） |
| `lib/features/editor/editor_screen.dart` | 修改 | 阅读模式布局/chrome 显隐（`ExcludeFocus`+`IgnorePointer`+`ExcludeSemantics`+透明度）、显式 `_canvasFocusNode`、返回键处理（清选择/搜索/显 chrome）、阅读快捷键（Space 仅画布焦点；导航键忽略重复/不覆盖聚焦按钮）、复制文本提示、标签栏隐藏配合、书签 toggle 反馈、保存失败 chip/SnackBar/重试与失败导航反馈 |
| `lib/features/editor/reader_ui.dart` | 新增 | `ReaderTopChrome`/`ReaderBottomChrome`（key `reader-*`）、`TextSelectionBar` 相关、外部链接安全 URL 复制对话框（不自动打开） |
| `lib/features/editor/reader_sheets.dart` | 新增 | `BookSearchSheet`（250 ms debounce/Enter/加载/空/错误重试/不可用说明/分组/截断/导航/单复数计数）、`OutlineSheet`（展开/高亮/跳转/外部链接/错误重试/不可用；深目录缩进上限 6×16 px）、`PageTextSheet`（提取文本/复制全部/空态/复制失败内联显示）、`BookmarksSheet`（跳转/编辑标签/删除/只读禁用）、`showBookmarkLabelDialog`、`showInsertNotePageDialog`（背景选项 Blank/Ruled/Grid/Dotted `insert-bg-*` + 位置 After current/End） |
| `lib/app/meowo_app.dart` | 修改 | `MeowoShell` 活动 tab `readerMode` 时隐藏标签栏；`handleBack` 消费逻辑；顶/底 SafeArea |
| `lib/app/workspace_controller.dart` | 修改 | `LibrarySort.opened`；`reading.*` 进度加载（worker 分页、generation、malformed 跳过、purged 过滤、首帧同步）；`readingPositionFor`；purge 后 best-effort 清理 reading/bookmarks（失败不影响 purge、防陈旧加载复活）；trash/restore 保留 |
| `lib/features/library/library_screen.dart` | 修改 | 书籍卡片作者 + 有效阅读进度（`Page X of Y` + 进度条；0-based→1-based/clamp、无效/缺失隐藏）；排序菜单 Recently opened；返回资料库首帧进度 |
| `lib/l10n/error_text.dart`、`lib/l10n/count_text.dart`、`lib/l10n/app_{en,zh}.arb`、生成 `generated/` | 修改（generated 由 `flutter gen-l10n` 产生，不由文档轮手改） | 映射 `outline_load_failed`/`source_open_failed`/`source_unavailable`/`text_layer_too_large`/`page_reader_failed`、书签错误与 `workspace_read_only`/`storage_failed` 等；fallback `source_unavailable`/`source_open_failed`；`count_text.dart` 增 `searchMatchCountText`/`annotationCountText`（ARB `oneSearchMatch`/`oneAnnotation`）并用于搜索/导航语义；`pageTileSemantic` 显式 ARB 占位符元数据；中英阅读/搜索/目录/Page Text/书签/页面导航/资料库进度/Recently opened 文案键与生成代码 |

**Dart 侧书签错误码**：`bookmark_limit_reached`、`invalid_bookmark_label`、`bookmark_not_found`、`workspace_read_only`、`storage_failed`（通用存储失败，`workspace_unavailable` 保留）、`page_not_found`。

### 1.3 独立 UI 审查收尾

- 审查会话 `ses_d716b6403ffeliCNKsw6H5jLSO` 已完成，全部 P1/P2/P3 发现修复并集成；`apps/meowo/test/reader_ui_test.dart` 新增 **15 个聚焦测试**（现 **36** 个）。
- 修复项：切换 tab/控制器重置缩放（防止缩放泄漏到另一文档）；分页平移/缩放 clamp（页面不能移出视口）；反向与点词文本选择手柄拖动修复；隐藏阅读 chrome 使用 `ExcludeFocus` 脱离键盘遍历；Space 仅在画布聚焦时翻页，导航键忽略按住重复且不覆盖已聚焦按钮；缩放后手型点击可切换 chrome 并激活链接；`pageTileSemantic` 显式 ARB 占位符元数据；书内链接命中仅 reader mode && book 的可见区域；阅读保存失败显示 chip/SnackBar/重试且失败导航不撒谎；页面瓦片删除确认；插入笔记页背景选项（Blank/Ruled/Grid/Dotted）；Page Text 复制失败在 sheet 内联显示；深层目录缩进上限 6×16 px（360 px/200%）；单复数安全 `searchMatchCountText`/`annotationCountText`；错误映射含 `outline_load_failed`、`source_open_failed`、`source_unavailable`、`text_layer_too_large`、`page_reader_failed`、书签与 workspace/只读/存储码。
- `flutter analyze` 在修复后干净；最终全量门禁（见 §2）通过。

### 1.4 测试文件

- 原生新增 `book_reader_test.cpp` 20 用例；核心 GTest 共 **83/83 用例、8 套件**（原有 7 套件 63 用例不变）；CTest wrapper 1/1 通过。
- Dart 新增 7 个测试文件：`reader_models_test.dart`（17）、`reader_controller_test.dart`（25）、`reader_integration_test.dart`（12）、`reader_ui_test.dart`（**36**，含 UI 审查 15 个新测试）、`performance_foundation_test.dart`（29）、`workspace_library_test.dart`（8）、`library_ui_progress_test.dart`（4）；并扩展 `models_test.dart`（17）、`core_integration_test.dart`（6）、`editor_controller_test.dart`（10）。合计 **218/218**（21 个测试文件）。

---

## 2. 最终验证与产物（2026-12-19，Linux x64 本机）

### 2.1 自动门禁

- `scripts/verify.sh --bench` **exit 0**：
  - Android bridge 静态校验 `python3 scripts/check_android_bridge.py` 通过；脚本 `bash -n` 通过；
  - C++ Debug 构建成功；CTest wrapper **1/1** 通过；完整 GTest 直接运行 **83/83 tests、8 suites**（新 `book_reader_test` 20）；
  - `flutter gen-l10n` 成功；`flutter analyze` **No issues found**；
  - Flutter tests **218/218 All tests passed**（21 个测试文件）。

### 2.2 Release 基准（`scripts/verify.sh --bench`）

| 指标 | 结果 |
|---|---:|
| `add_64mib_asset_ms` | 124.07 ms |
| `create_500_pages_ms` | 21.51 ms |
| `extract_64mib_asset_ms` | 24.21 ms |
| `load_20k_strokes_ms` | 177.36 ms |
| `load_empty_page_in_500_doc_ms` | 0.29 ms |
| `open_500_page_doc_ms` | 2.96 ms |
| `save_20k_strokes_ms` | 528.60 ms |
| `save_single_element_avg_ms` | 5.97 ms |
| `rss_after_500_pages_mib` | 12.02 MiB |
| `rss_after_20k_strokes_mib` / 峰值 RSS | 144.65 MiB（含 20k 笔迹 JSON 夹具） |

### 2.3 Release 压力

`MEOWO_STRESS_BUILD=$PWD/packages/meowo_core/native/build-stress MEOWO_STRESS_BUILD_TYPE=Release scripts/stress_large_pdf.sh` **exit 0**：

| 场景 | 源大小 | 导入 | SVG 渲染 | 导出 | 输出 / 页 / 矢量 | 回退 | 峰值 RSS |
|---|---:|---:|---:|---:|---|---|---:|
| 120 MiB | 125,830,077 B | 454.46 ms | 232.43 ms | 224.71 ms | 3,754 B / 2 页 / `svg`，`vector_pages=2` | 0 | 14.21 MiB |
| 329 MiB | 344,982,461 B | 1,266.36 ms | 0 | 7.71 ms | 12,697 B / 2 页 / `raster`，`vector_pages=0` | `large_source_raster`，`fallback_pages=2` | 14.28 MiB |

### 2.4 产物（`dist/`，本地构建，未 push/未发布）

- 版本 `1.0.0-alpha.11+11`，core `1.0.0-alpha.11`。
- **Linux**：`dist/meowo-1.0.0-alpha.11-linux-x64.tar.gz`，**41,905,097 B**，SHA256 **`b1a7615b085bd4ecf66b12ec4ac9b8f6827bb663f4c64fc170861bf94ad79ea4`**；解压顶层 `meowo-1.0.0-alpha.11-linux-x64/bundle/meowo`；`scripts/build_linux_app.sh` 成功；解压 bundle 8 秒冒烟 `exit 124`（正常超时）无崩溃，日志仅 Impeller OpenGLESSDF 后端提示与无害 GTK cursor theme 提示。
- **Android**：`dist/meowo-1.0.0-alpha.11-android-arm64.apk`，**32,275,446 B**，SHA256 **`57b568ae419dfe18861e43bf14e3d1132445de758153276cf86d24484d1108d2`**；包名 `app.meowo`，versionCode 11 / versionName 1.0.0-alpha.11，minSdk 31 / targetSdk 36，仅 `arm64-v8a`；`libapp.so` 7,996,296 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,649,320 B；Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`；`scripts/build_android_apk.sh --verify-only` 通过（**仅静态校验；debug 签名，仅内部测试，不能用于商店**）。
- `dist/SHA256SUMS` 已更新；`dist/README.md` 已更新为 Alpha.11；旧 Alpha.10 tar/apk 已移除。Alpha.10 历史产物哈希与模拟器复测仅存于历史报告/§5.3。
- **Alpha.11 x86_64 审计模拟器 E2E**：2026-12-19 使用同源码构建的临时 x86_64 审计 APK `/tmp/opencode/meowo-emulator/meowo-alpha11-emulator-x86_64.apk`（46,118,247 B，SHA256 `e100527c917340cf62082250b29e8d2ce9f768a5236ab05a51946997190368fa`，versionCode 11 / versionName 1.0.0-alpha.11，**不在 `dist/`**）在保留 AVD `meowo-audit`（Android 16/API36 x86_64，1080×2340）实测通过关键阅读流程，证据 `/tmp/opencode/meowo-emulator/alpha11-shots/`（01..38 png/xml）：PDF 导入默认进入阅读模式（隐藏 tabs/上下栏）、中心点切换 chrome、右边缘点击翻页；书内搜索 `Quantum` 显示 3 个命中按页分组并可跳转（黄色 live 高亮）；目录 `Chapter One`/`Chapter Two` 及嵌套 `Nested Section` 导航；书签添加/移除、编辑标签保存 `Reading Start`、Bookmarked 过滤；Annotate 中 Text select 选中单词 `selectable` 显示高亮与手柄、Copy 产生 `Copied` 且 Android 剪贴板浮层显示 `selectable`；Page Text 显示提取文本与 Copy all；Pages 导航显示源页提示/跳转 Go/过滤（All/Notes/Annotated/Bookmarked）/计数/插入笔记页，页面操作含 Remove bookmark/Edit label/Insert note page；插入笔记页选择 Ruled + At end of document 生成第 4 页、Duplicate 生成第 5 页、Delete page 显示确认对话框后取消；页 1 内部链接点击跳转页 2；页 2 外部链接打开应用内安全弹窗（`External link`，说明不自动打开，URL `https://example.com/reader`，Close/Copy，Copy 后标签 `Copied`，未启动浏览器）；资料库卡片显示书籍作者/进度 `Continue reading: Page 2 of 5`，排序菜单含 Recently updated/opened/created/Title A–Z 且 Recently opened 可用；force-stop 后冷启动（PID 5628，TotalTime 900ms）保留 5 页与进度 `Page 5 of 5`，点击卡片恢复阅读模式第 5 页；Android 返回 launcher 后 monkey 同进程重开仍为 PID 5628、无只读横幅、`All · 1 document`、New/Import 可用；logcat 无 FATAL/ANR/SIGSEGV/E/flutter/E/AndroidRuntime。**未在该构建上复测**：拖拽重排手势、200%/横屏人工回归、PDF/PNG/.meowo 重名导出 UI、完整 SAF 取消/云盘/system viewer、压感/延迟/完整掌拒/arm64 性能/长时间稳定性、源页 PDF 批注/导出回归；**真实 Android arm64 真机仍未验证（无设备），`dist` arm64 APK 仅构建 + 静态校验**。两模拟器（主 `emulator-5554` 与中断的后台 QA 会话启动的 `emulator-5556` AVD `meowo-audit-b`）均已停止，`adb devices` 为空、无 qemu/flutter_tester 残留；AVD/系统镜像/临时目录（含 `/tmp/opencode/{alpha11-avd,alpha11-qa}`）保留，清理见 `testing.md` §5.2。

---

## 3. 与冻结计划的偏差/补充（最终）

1. **`list_settings` 增加 `offset?`**：冻结契约只列 `prefix` 与 500 项上限；实际增加严格 `offset` 分页以支持完整读取 >500 设置，Dart `listSettings` 自动循环聚合并做严格分页校验（最多 1000 页，真实 FFI 505 条测试）。已在 `protocol.md`/`format.md`/计划 §3 记录。
2. **`outline_load_failed` 与无目录区分**：MuPDF 目录加载/转换失败稳定抛 `outline_load_failed`；仅确实无目录返回 `available:true, outline:[]`。Dart `error_text.dart` 已映射 `errorOutlineLoadFailed` 并测试。
3. **`search_book_text` 实现了可选 `cancelPath`**：冻结契约允许；按现有取消文件语义实现并测试取消/临时清理。
4. **结构化失败语义更细**：页 JSON >4 MiB 也记 `text_layer_too_large`；搜索单页字符/行/字节超限抛 `text_layer_too_large`，单页加载/提取/搜索失败清空结果抛 `page_reader_failed`；搜索 query 拒绝仅空白/控制字符。
5. **Page Text 语义**：显示导入时存入的 `text_content`（raster/EPUB 也可有导入提取文本，可能为空），不是 OCR/实时文本层；结构化目录/实时文本层/书内搜索仍仅限未加密矢量 PDF。
6. **schema v2 严格不变**：没有新表/列/索引/FTS/迁移/持久缓存/sidecar；`reading.*`/`bookmarks.*` 仅占 workspace `settings` 行，不在 `.meowo` 快照中。
7. **UI 审查收尾**：见 §1.3；全部 P1/P2/P3 已修复并新增 15 个聚焦测试（`reader_ui_test` 36），最终 218/218 与 analyze 通过。

---

## 4. 已知限制

- 结构化阅读（目录/实时文本层/选择/书内搜索/链接）仅未加密矢量 PDF 且源 ≤128 MiB；EPUB、加密 PDF（含 owner-only）、>128 MiB PDF 用 PNG 页面，返回不可用 `reason`/`vector_unavailable`，不尝试密码。
- 无 OCR：扫描/图片页无文本层、无可选字符/搜索命中；不搜索批注元素/注释/表单；搜索不跨页；外部链接只显示/复制不自动打开；Page Text 仅展示导入时存储的 `text_content`（≤256 KiB/页，可能为空；含 raster/EPUB 提取文本）。
- 阅读位置/书签只存在 workspace `settings`，不进入 `.meowo` 快照；损坏值宽容忽略（书签跳过非法项）；只读会话不写；purge 后 best-effort 清理、trash/restore 保留；schema v2 无迁移、无 FTS/持久缓存/sidecar。
- 无持久缓存/索引：每次打开/搜索按需提取；每编辑器文本层缓存 12 页、reader info 单次缓存；无 FTS。
- `extract_asset` 仍同步主线程；高亮 source-over 等 Alpha.10 模拟器结果不替代真机；完整掌拒/压感延迟/SAF 云盘/系统 viewer/长时间稳定性等仍待真实 Android 真机验收。
- 真实 Android 真机未验证（`dist` arm64 APK 仅构建 + 静态校验，Alpha.11 仅用临时 x86_64 审计 APK 完成模拟器 E2E）；Linux 仅 8 秒冒烟；APK 为 debug 签名仅内部测试；无正式签名密钥/完整 AGPL 文本/依赖许可证包；不 push、不发布；无覆盖率/fuzz/独立安全审计。
- 新 OpenCode 会话 `ses_d71373717ffeGYrLGlkRVwJGKl` 创建后已按用户要求立即中断；其遗留的后台 QA 会话 `ses_d7133847fffdreEVI1o7N0RIiI` 与第二个 AVD `meowo-audit-b` 也已中断/停止并清理残留进程；后续在当前会话继续推进（其余无未回填项）。

---

## 5. 后续与交接

- 详见 [HANDOFF.md](../HANDOFF.md)。代码提交 `9cb3d9d`、`5a3b3aa`；文档/Alpha.11 打包提交 `cbea2ad`；最终交接回填提交为分支 HEAD 本地提交，**不 push、不发布**。
- 后续：在**当前会话**继续推进（不新开窗口）；`cbea2ad` 及最终交接提交已记录；Alpha.11 x86_64 审计模拟器 E2E 已完成并记录（证据 `/tmp/opencode/meowo-emulator/alpha11-shots/`），两模拟器均已停止；如需可清理模拟器与临时目录（`testing.md` §5.2，资源保留）。真实 Android 设备验收按 `testing.md` §4（未执行项不得标记通过）。
