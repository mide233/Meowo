# Alpha.11 · Reading Studio + Instant Ink 实施计划

- 日期：2026-12-19
- 分支：`feat/alpha11-reading-studio`（基线 `bba0a2e`，Alpha.10）
- 状态：`Complete / Delivered（Alpha.11 1.0.0-alpha.11+11；代码提交 9cb3d9d、5a3b3aa；UI 审查关闭；最终 verify/bench/stress/build/dist 完成；未 push/未发布；Alpha.11 已在 x86_64 审计模拟器完成关键阅读流程 E2E；真实 Android 真机未验证；新 OpenCode 会话 `ses_d71373717ffeGYrLGlkRVwJGKl` 创建后已按用户要求立即中断，当前会话继续推进）`
- 目标：把 Meowo 从“能打开书的批注画布”升级为顶级阅读/笔记工作台：PDF 矢量书支持结构化文本层（选择/复制）、书内搜索、目录与链接、阅读模式/续读/书签/页导航；同时补齐页面重排与关键低延迟快路径。保持 schema v2（不升版本）、只读安全、流式 I/O、中英 l10n、真实 FFI/C++ 测试与可复现验证证据。
- 本文件同时是并行实现代理之间的**接口冻结契约**。实现时如发现现有代码约定不同，以现有代码风格为准，但 JSON 字段名、行为与限制不得擅自改变；确需修改先记录在实现报告/本文件补充节。

## 1. 范围（本轮必须交付）

### 1.1 原生后端（packages/meowo_core/native，schema 仍为 v2）

新增只读操作并加入 `Workspace::invoke` 只读白名单（`workspace.cpp`）：

1. `get_book_reader_info`
   - 请求：`{ "documentId": string }`
   - 响应：
     ```json
     {
       "available": true,
       "reason": "",
       "pageCount": 12,
       "outline": [
         { "title": "Chapter 1", "pageIndex": 0, "uri": "", "children": [] }
       ]
     }
     ```
   - `pageIndex` 为 0-based **源页**索引；无有效内部目标时为 `null`。`uri` 外部/未解析 URI（UTF-8 清理、长度有界），内部已解析目标时为空字符串；`children` 数组。`available=false` 时 `reason` 给稳定原因字符串（如 `epub_fixed_page`、`encrypted_pdf`、`large_source_raster`、`source_unavailable`、`source_open_failed`，或保留的 `vectorFallbackReason`），`outline=[]`，`pageCount` 取 `book.pageCount`。非书/非法 id/损坏文档仍抛现有稳定错误（`document_not_found`、`not_a_book`、`bad_request` 等）。
   - 仅当书为未加密 PDF 矢量（`vector == "svg"`，源 `book_source` 资产存在且 `0 < size <= 128 MiB`）才尝试打开源 PDF；EPUB/加密/大源/无 source 直接 `available:false`，不得提取或尝试密码。可复用 `book_ops.cpp` 现有资格判断语义。
   - 目录来自 MuPDF `fz_load_outline`；严格处理内部/外部链接、PDF 0-based 章节/页转换、无效目标保留标题无目标；外部 URI 只返回字符串，不自动打开。限制：最多 5000 节点、深度 32、标题/URI UTF-8 安全截断，树遍历有节点计数防环/异常；全部输出有限、UTF-8 清理。资源所有权遵守 MuPDF 报告（长跳转安全，fz_try 外无 C++ 析构对象，拷贝数据后再 drop）。

2. `get_book_page_reader_data`
   - 请求：`{ "documentId": string, "pageIndexes": [int, ...] }`
   - `pageIndexes`：1..8 个严格整数（拒绝 bool/浮点/字符串/重复/越界），0-based 源页索引，范围为 `book.pageCount`。沿用 `strict_page_index` 风格。
   - 响应：
     ```json
     {
       "pages": [
         {
           "index": 0,
           "width": 300.0,
           "height": 400.0,
           "lines": [
             {
               "text": "Hello Reader",
               "bbox": [x0, y0, x1, y1],
               "fontSize": 12.0,
               "chars": [
                 { "c": "H", "quad": [ulx, uly, urx, ury, llx, lly, lrx, lry] }
               ]
             }
           ],
           "links": [
             { "rect": [x0, y0, x1, y1], "uri": "https://example.com", "pageIndex": null, "external": true }
           ]
         }
       ],
       "failures": [ { "index": 1, "error": "text_layer_too_large" } ]
     }
     ```
   - 坐标：MuPDF fitz display 坐标系（72 dpi 点、左上原点、+x 右、+y 下），已包含 CropBox/MediaBox/Rotate/UserUnit，**不得二次应用 page transform**；字符 quad 顺序为 (ul, ur, ll, lr)，与 `page.width/height`（`fz_bound_page`）一致，PNG/SVG 均按页点坐标铺满，因此 Dart 直接使用。`bbox` 为行字符 quad 并集。`links[].rect` 同样 display 点；`external` 通过 `fz_is_external_link` 判定；内部链接解析成功填 0-based 源页 `pageIndex`，否则 null；`uri` 清理/截断。禁止自动打开或执行 Launch/file 动作，只返回字符串。
   - 文本提取使用 MuPDF structured text（`fz_new_stext_page_from_page` 或显示列表等价方式，保持与导入 `text_content` 一致；选择可包含空格/合成空格；不包含 OCR）。每页限制：例如 20k 字符/4 MiB 响应预算等明确上限，超限把该页放入 `failures`（如 `text_layer_too_large`），绝不静默截断半页数据。单页 MuPDF 异常放入 `failures:[{index,error:"page_reader_failed"}]` 并继续其他页。源 PDF 打开/资格错误与 `get_book_reader_info` 一致；`vector_unavailable` 用于对该书请求页数据但书不满足矢量资格。
   - 不持久化缓存、不创建旁文件；源 `book_source` 通过 `extract_asset_to_file` 1 MiB 流式提取到临时目录 `TempPath`，路径不返回、不外泄。

3. `search_book_text`
   - 请求：`{ "documentId": string, "query": string }`（可加 `cancelPath` 若现有取消模式易复用；实现报告注明最终支持情况）
   - `query`：trim 后非空，UTF-8 清理/校验，不得超过 1024 字节，拒绝 NUL；非法抛 `bad_request`。
   - 响应：
     ```json
     {
       "query": "hello",
       "matches": [
         { "index": 0, "snippet": "Hello Reader", "quads": [[ulx, uly, urx, ury, llx, lly, lrx, lry]] }
       ],
       "truncated": false
     }
     ```
   - 逐源页用 MuPDF `fz_search_stext_page` 语义（大小写/全角/空白折叠按 MuPDF，含跨行匹配），quads 为 display 页点坐标且有限；`index` 为 0-based 源页索引；`snippet` 为 UTF-8 安全、控制字符折叠/空白压缩、约 ≤160 字符的匹配上下文。全局最多 200 个匹配，超出停止并 `truncated:true`；单匹配 quads 数量有界（如 64），查询无结果 `matches:[]`。书不满足矢量资格抛 `vector_unavailable`；源打开失败有稳定错误。纯只读 worker 友好，无持久化副作用。
   - 如支持 `cancelPath`：取消返回 `{"cancelled": true, "query": "...", "matches": [], "truncated": false}`，并遵循现有取消响应清理语义。

4. `list_settings`（只读白名单）
   - 请求：`{ "prefix": string? }`，默认 `""`；prefix 仅允许空或匹配设置键字符集 `[A-Za-z0-9_.-]` 且 ≤64 字节，非法抛 `bad_request`。
   - 响应：`{ "items": [ { "key": string, "value": string } ], "truncated": bool }`；按 key 升序，最多 500 项，省略/空 prefix 返回全部设置。无值/错误严格按现有 settings schema。

5. 资料库/页面读取增强（不改 schema）
   - `list_documents`（以及经其委托的 `search`）：`sort` 新增 `"opened"`，语义 `ORDER BY last_opened DESC, id DESC`（NULL 自然排后）。
   - `open_document` 返回的 `pages` 摘要每项新增 `"annotationCount": int`（该页所有图层的元素总数，按现有 DB 查询高效计算；无元素为 0）。
   - `load_page`（`get_page` 响应）新增该页存储的 `"textContent": string`（源页提取文本/笔记页可能为空；≤256 KiB）；现有字段不变。Dart `toPageWriteJson` 不得回传 `textContent`，核心保存保持不变。
   - 原生测试：新增 `book_reader_test.cpp` 覆盖目录（嵌套/中文 UTF-8/外部/无目标/有界）、文本 quads 与旋转+CropBox 几何、内部/外部链接、非书/EPUB/加密/大源/不可用原因、参数严格性（类型/重复/越界/超 8 页）、`text_layer_too_large`/失败继续、搜索命中/跨行/全角/大小写/`truncated`、settings prefix 边界/500 限制、`sort=opened`、`annotationCount`、`textContent`、只读工作区白名单与 worker 模式成功。测试夹具可参考现有 `helpers.*` 与 `writeTestPdf`；不提交大 fixture。

### 1.2 Dart 数据层与编辑器控制器（apps/meowo/lib）

新增不可变模型（放 `lib/core/models.dart` 或独立 `lib/core/reader_models.dart` 后被导出/导入，保持现有模型风格与 `dart:ui` 类型使用习惯）：
- `TextQuad`（4 点 ul/ur/ll/lr，`Rect bounds`、`contains`/中心等纯几何辅助）。
- `PageTextChar { String c; TextQuad quad; }`、`PageTextLine { String text; Rect bbox; double fontSize; List<PageTextChar> chars; }`、`BookLink { Rect rect; String uri; int? pageIndex; bool external; }`。
- `BookOutlineNode { String title; int? pageIndex; String uri; List<BookOutlineNode> children; }`、`BookReaderInfo { bool available; String reason; int pageCount; List<BookOutlineNode> outline; }`。
- `BookPageReaderData { int index; double width; double height; List<PageTextLine> lines; List<BookLink> links; }`、`BookPageReaderBatch { List<BookPageReaderData> pages; List<int> failedIndexes; }`（或等价 typed failures，需让控制器区分失败页）。
- `BookSearchMatch { int pageIndex; String snippet; List<TextQuad> quads; }`、`BookSearchResult { String query; List<BookSearchMatch> matches; bool truncated; }`、`enum BookSearchStatus { idle, loading, ready, error }`。
- `BookmarkEntry { String pageId; String label; }`，以及紧凑 JSON codec helper（`reading.<docId>` / `bookmarks.<docId>` 严格解析、防御损坏/越界；可用新 `lib/core/reading_preferences.dart` 并在 tests 覆盖）。设置格式：
  - `reading.<docId>`：`{"v":1,"pageId":"<id>","pageIndex":N}`，N 非负整数，≤128 字节。
  - `bookmarks.<docId>`：`{"v":1,"marks":[{"p":"<pageId>","label":"..."}]}`；label trim 后 ≤40 个 Unicode 标量且 ≤120 UTF-8 字节；最多 40 条且整个值 ≤4096 字节；JSON 损坏按空书签处理，不崩溃；下一次合法变更才覆盖。
- 扩展 `PageSummary`：`annotationCount`（默认 0，解析 `annotationCount`，copyWith 保留）；`PageModel`：`textContent`（默认 `''`，从 `getPage` JSON 解析，`copyWith`/`summary`/元素更新保留；`toPageWriteJson` 不输出）。`PageModel.summary.annotationCount` 反映当前内存元素总数；控制器 `_updateSummaryForPage` 同步。
- 模型测试：JSON 往返、缺省字段容错、严格非法类型拒绝、copyWith、toPageWriteJson 不含 `textContent`、Bookmark/Reading codec 边界（坏 JSON、超长、UTF-8 字节、40 条、4096 字节）。

Repository（`lib/data/repository.dart`）新增 async worker 包装（与现有 `renderBookPagesSvg` 一致，可在只读工作区运行）：
- `Future<BookReaderInfo> getBookReaderInfo(String documentId)`
- `Future<BookPageReaderBatch> getBookPageReaderData(String documentId, List<int> pageIndexes)`
- `Future<BookSearchResult> searchBookText(String documentId, String query)`
- `Future<Map<String,String>> listSettings({String prefix = ''})`
- 现有 `getPage`/`openDocument` 解析 `textContent`/`annotationCount`。若顺手将 `extractAsset` 增加 worker async 包装须保持现有同步 API 兼容，避免无谓扩大范围；本轮可延后。

EditorController（`lib/features/editor/editor_controller.dart`；核心读取/选择/搜索/重排/阅读设置）：
- **书内阅读资源**：对 book 文档懒加载 `BookReaderInfo`（去重 in-flight、缓存、dispose 防护；`loadReaderInfo({bool refresh=false})`；公开 `readerInfo`/`readerInfoLoading`/`readerInfoError`；只读也允许）。当前源页文本层+链接按需批量加载（当前页 ±1 预取，bounded LRU 例如 12 页；用 generation/页面校验丢弃过期结果；仅对 book source 页索引 `sourceIndex`，失败/不可用记录不重复打爆；`vector_unavailable` 静默不可用）。公开当前页 `currentTextLines`、`currentBookLinks`、`textLayerLoading` 等供画布/面板使用。源页 index ↔ 文档页 index 必须通过 `_pages.indexWhere(!isNotePage && sourceIndex==...)` 动态映射（笔记页会移动页号）。`goToSourcePage(int sourceIndex)`/`goToBookLink(BookLink)` 返回 `Future<bool>`，成功导航且加载页面后 true；flush 失败/越界返回 false 不破坏保存状态。
- **文本选择**：工具枚举增加 `EditorTool.textSelect`（只读工作区允许选择/复制，不要求写权限；切换工具/翻页/退出阅读模式/dispose 清除选择）。公开 `hasTextSelection`、`selectedText`、`selectedTextQuads`、`selectionAnchor/Focus`（如需要画手柄），方法 `beginTextSelection(Offset pagePoint)`、`extendTextSelection(Offset pagePoint)`、`selectWordAt(Offset pagePoint)`（可选加分）、`clearTextSelection()`。按字符 quad 命中（取最近字符，容差合理）、支持跨行与反向拖动；复制文本按行 `\n` 拼接（不包含跨行额外空格）；不写 PageModel、不进入历史/保存/导出。
- **书内搜索**：`Future<void> searchInBook(String query)`（trim；空清空；generation 防过期；dispose 不 notify；错误存 `bookSearchError`，只读允许），`clearBookSearch()`；公开 `bookSearchQuery`、`bookSearchStatus`、`bookSearchResult`、`bookSearchError`、`activeSearchMatchIndex`、`currentPageSearchMatches`；`Future<bool> nextSearchMatch({bool forward = true})` 和 `Future<bool> goToSearchMatch(int index)` 按源页映射导航并设置 active；当前页高亮由画布 live overlay 绘制，不进入 PageModel/静态 Picture/导出。结构变更（增删页/重排）后结果若映射失效应清除或重新映射，至少不得崩溃/跳错页。
- **页面重排**：`bool canReorderPage(int index)`（可写、非 infinite、index 范围；book 中仅笔记页可拖；至少 2 页可重排等）与 `bool reorderPage(int from, int to)`；仅生成 `pageOrder` 最小 `SaveBatch`，维护 `_pending`、保存调度、undo/redo 历史（按 pageId 保持当前页/活动图层/选择），不破坏源页相对顺序（防御性检查源页 ID 子序列），`book` 可移动笔记页但不能改变源页顺序，readOnly/disposed/非法返回 false。不无谓清空按 pageId 键控的缩略图；保持 `_pageModelFor` 归一化。`_applyStructure` 风格的撤销重做与保存失败保留 pending 语义。
- **阅读模式与续读**：`bool readerMode`；book 文档 `initialize` 默认进入阅读模式并设工具为 `hand`（退出由 UI 切回工具）；提供 `setReaderMode(bool)`。book 初始化读取 `reading.<docId>`（经 repository.getSetting，损坏/越界/找不到 pageId 时回退 pageIndex 或 0），打开对应页；页面成功导航及结构变更后若 `!readOnly` 写回 `reading.<docId>`，写失败不阻塞阅读/切页（可一次性 notice 或静默，不得抛未捕获异常/破坏保存状态）；readOnly 只读进度不写；非 book 不改变现有行为。
- **书签**：load `bookmarks.<docId>`（损坏→空；prune 不存在 pageId 的条目；去重）；公开 `bookmarks`、`isPageBookmarked`、`isCurrentPageBookmarked`；`String? toggleBookmark(String pageId)`、`String? setBookmarkLabel(String pageId, String label)`、`String? removeBookmark(String pageId)`（同步小设置写，成功返回 null；错误码字符串：`bookmark_limit_reached`、`invalid_bookmark_label`、`workspace_read_only`、`storage_failed` 等，失败不改变内存状态）；cap 40 条与 4096 字节；空白 label 规范化为 `''`；只读允许读取但任何变更返回 `workspace_read_only` 不写；删除笔记页/结构变更时清理孤儿书签并尽力写回，失败不破坏 page 操作。提供 `reloadBookmarks()` 供外部刷新可选。
- **即时性快路径（本文件首批）**：`save_batch.dart` 中 `diffPage` 优先对象 identity 相等快路径，body 未变不重复 JSON encode，保持最小 batch 与 `estimateDiffWeight` 语义/测试；`editor_controller.dart` `_pruneSelection` 在 `_selectedIds` 为空时直接返回，避免每次编辑无谓全页扫描；资源扫描避免明显重复（只做安全低风险改动，不破坏现有测试）。`BookVectorCache`/`PageThumbnailCache`/画布 Picture 缓存等后续性能切片处理。
- 控制器测试：mock/real FFI 覆盖预取/过期、只读允许阅读/选择/搜索/复制但禁写设置、书签 cap/UTF-8/坏 JSON/失败回滚、续读写失败不阻塞、重排保存/撤销/重做/失败/源页保护/笔记页移动、文本选择跨行/反向/翻页清除、搜索过期与导航、源页映射笔记页偏移、dispose 后无通知/异常。

### 1.3 UI/UX（下一波实现，本波先冻结要求）
- Reader Mode 默认用于 book，隐藏 app tabs/top/bottom 工具栏（`MeowoShell` 监听 active editor readerMode），轻量 overlay（返回/标题/搜索/目录/书签/更多、上下页与进度、Annotate 入口）、center tap 开关 chrome、左右边缘翻页、pinch/键盘/滚轮语义（Ctrl/Cmd+滚轮缩放；普通滚轮/触控板平移，fit 页翻页有节流）、可访问性（隐藏 chrome IgnorePointer+ExcludeSemantics，200% 可滚动、语义标签、焦点）。
- 文本选择工具：顶部/底部工具栏明确入口（文本选择与元素选择区分），选择高亮+手柄/复制条（`text-selection-bar` 独立 key，避免与现有 `selection-bar` 冲突），Ctrl+C/复制写入系统剪贴板 + 本地化 Copied 反馈，只读可用。
- 书内搜索面板：全高 bottom sheet，autofocus、防抖、loading/empty/error/结果分组（页码/源页或笔记页标识/摘要查询高亮）、点击导航并高亮当前匹配；不可用书显示清晰提示，不假装 OCR/扫描文本可搜。
- 目录/链接 UI：阅读模式/更多菜单打开目录 sheet（嵌套展开、当前页高亮、无目录空态/加载错误重试）；内部链接点击跳转；外部链接只显示 URL + 复制，不自动打开外部应用（无 url_launcher 依赖）；页面文本 sheet 显示提取文本可选择复制/复制全部，空态说明无 OCR；只读均可查看/复制。
- 页面导航器：PagePickerSheet 打开定位当前页；跳页输入校验；过滤 All/Notes/Annotated/Bookmarked；tile `ValueKey(pageId)`、页码/标注数/书签标记、语义标签；网格拖拽重排（仅可重排页可拖，长按拖拽+DragTarget+尾部落点+边缘自动滚动，乐观/错误提示/只读禁用；笔记页在书中可拖，源页固定相对顺序）；插入笔记页 dialog 选择位置/背景并落新页；每页操作（插入/复制/删除等可行项）；书签 filter 列表支持标签编辑/删除/跳转；200%/360px/键盘 inset 适配。
- 顶部/阅读更多菜单加书签 toggle、目录、搜索、页面文本、页面导航；避免现有 toolbar 文案/tooltip/key 重复导致测试冲突；所有新文案同时加 `app_en.arb` 与 `app_zh.arb` 并 `flutter gen-l10n`。
- 资料库：卡片显示 author（book）与续读进度（读取 `reading.*`），新增 Recently opened 排序，purge 清理阅读/书签设置（尽力而为）；加载/过滤不阻塞不闪烁；无进度不显示假进度。
- 性能切片：`canvas_view.dart` 静态 Picture key 不因 save meta 更新失效；每 pointer move 避免全页元素重扫/大列表复制；`shouldRepaint` 精确比较；`page_painter.dart` 不每笔分配临时列表、正则 hoist；`BookVectorCache` 有界 LRU + 快速翻页合并 + 邻页预取（不通知非当前页）；`PageThumbnailCache` 真 LRU + 按页失效 + 缩略图低分辨率解码路径；`AssetImageCache` stale 加载丢弃/worker extract 若可行。必须配性能测试/微基准与回归证据，不能只改代码。

### 1.4 文档与验证（收尾）
- 同步：`docs/agent/{architecture,format,protocol,ux,testing,decisions,README}.md`、根 `README.md`、`AGENTS.md`、Alpha.11 报告、本计划状态、测试计数与限制。明确：schema 仍 v2；阅读位置/书签属于工作区 settings，不进入 `.meowo` 快照；无 OCR，扫描无文本层 PDF 不产生文本/搜索命中；真实 Android 真机仍未验证（除非本机实际执行并如实记录）；模拟器当前停止；未 push/未发布。
- 自动验证：`scripts/verify.sh`（CTest+Flutter+analyze+bridge+l10n）必须 exit 0；新增测试必须真实运行。`scripts/bench.sh`/必要压力或微基准有实测数据；构建 Linux/Android（内部 Alpha.11 版本升 `1.0.0-alpha.11+11`、core 版本；覆盖 `dist/` 仅当完整构建/静态校验通过，否则如实保留 Alpha.10 并交接说明）。争取分阶段本地提交，不 push。
- 交接文档：分支、提交链、功能/API/测试/性能数据、未完成项、已知限制、模拟器清理引用、下一步；随后启动新 OpenCode 会话继续。

## 2. 实现纪律
- 只改自己负责的文件；发现需要跨范围修改先在结果中说明，不要覆盖其他代理工作。
- 数据安全优先：不静默丢数据；保存失败保留 pending；原子发布/只读不变量不破坏；不读取大资产为整块字符串/base64；MuPDF 对象所有权/长跳转/线程安全按报告。
- 不伪造验证：代理只能报告实际跑过的命令/结果；未跑/失败要明确写。
- 不修改 `apps/meowo/lib/l10n/generated/`（由 `flutter gen-l10n` 生成）；不改历史 archive 文档。
- 不 git commit/push（由主代理集成后统一提交）；不要终止/干扰其他代理。

---

## 3. 执行状态与偏差（最终交付记录，2026-12-19；冻结契约 §1–§2 保持原文）

> 本节记录 `feat/alpha11-reading-studio` 的最终执行状态。以上 §1 为冻结契约（原文保留），以下是已落地内容、契约补充/偏差与最终证据；所有验证与产物均已实测记录；新 OpenCode 会话 `ses_d71373717ffeGYrLGlkRVwJGKl` 创建后已按用户要求立即中断，当前会话继续推进（见 `HANDOFF.md`）。

### 3.1 状态摘要

- 状态：**已完成并验证交付**。分支 `feat/alpha11-reading-studio`，基线 `bba0a2e`；版本 **`1.0.0-alpha.11+11`**（核心 `1.0.0-alpha.11`）；代码提交 `9cb3d9d`、`5a3b3aa`；文档/Alpha.11 打包提交 `cbea2ad`；最终交接回填提交为分支 HEAD 本地提交；**不 push、不发布**。`dist/` 已覆盖为 Alpha.11，旧 Alpha.10 二进制已移除。
- 最终门禁（`scripts/verify.sh --bench` exit 0）：Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper **1/1**；完整 GTest 直接运行 **83/83 用例、8 套件**（新增 `book_reader_test.cpp` 20 + 原 63）；`flutter gen-l10n`；`flutter analyze` **No issues found**；Flutter **218/218 All tests passed**（21 个测试文件；`reader_ui_test.dart` 36 用例，含 UI 审查收尾 15 个新测试）。
- 独立 UI 审查 `ses_d716b6403ffeliCNKsw6H5jLSO` 全部 P1/P2/P3 已修复并集成（详见 §3.2 §1.3）。
- Release 基准（`--bench`）：`create_500_pages_ms` 21.51、`open_500_page_doc_ms` 2.96、`load_empty_page_in_500_doc_ms` 0.29、`save_20k_strokes_ms` 528.60、`load_20k_strokes_ms` 177.36、`save_single_element_avg_ms` 5.97、`add_64mib_asset_ms` 124.07、`extract_64mib_asset_ms` 24.21、`rss_after_500_pages_mib` 12.02、`rss_after_20k_strokes_mib` / 峰值 RSS 144.65 MiB（含测试 JSON 夹具）。
- Release 压力（exit 0）：120 MiB 源 125,830,077 B：导入 454.46 ms、SVG 232.43 ms、导出 224.71 ms / 2 页 / `svg` / `vector_pages=2` / fallback 0 / 输出 3,754 B、峰值 RSS 14.21 MiB；329 MiB 源 344,982,461 B：导入 1,266.36 ms、render_svg 0、导出 7.71 ms / 2 页 / `raster` / `large_source_raster` / `fallback_pages=2` / `vector_pages=0` / 输出 12,697 B、峰值 RSS 14.28 MiB。
- 产物：Linux `dist/meowo-1.0.0-alpha.11-linux-x64.tar.gz` 41,905,097 B，SHA256 `b1a7615b085bd4ecf66b12ec4ac9b8f6827bb663f4c64fc170861bf94ad79ea4`（顶层 `meowo-1.0.0-alpha.11-linux-x64/bundle/meowo`；`build_linux_app.sh` 成功；8 秒冒烟 exit 124 正常超时无崩溃，仅 Impeller OpenGLESSDF + 无害 GTK cursor theme 日志）；Android `dist/meowo-1.0.0-alpha.11-android-arm64.apk` 32,275,446 B，SHA256 `57b568ae419dfe18861e43bf14e3d1132445de758153276cf86d24484d1108d2`（包名 `app.meowo`，versionCode 11 / versionName 1.0.0-alpha.11，minSdk 31 / targetSdk 36，仅 `arm64-v8a`；`libapp.so` 7,996,296 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,649,320 B；Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`；`--verify-only` 静态校验通过，仅内部测试）。`dist/SHA256SUMS` 已更新。
- **验证范围与未验证项**：Alpha.11 已在 x86_64 审计模拟器用临时 x86_64 审计 APK 实测通过关键阅读流程（阅读模式/chrome/点击翻页、搜索/高亮/跳转、嵌套目录、书签标签/过滤、文本选择复制、内部/外部链接安全弹窗、Page Text、Pages 导航/过滤/插入笔记页/复制/删除确认取消、进度恢复、最近打开排序、force-stop 持久化、同进程重开；证据 `testing.md` §5.4 与 `/tmp/opencode/meowo-emulator/alpha11-shots/` 01..38）；**真实 Android 真机未验证，`dist` arm64 APK 仅构建+静态校验**；拖拽重排手势、200%/横屏人工回归、重名导出 UI、完整 SAF 取消/云盘/system viewer、压感/延迟/完整掌拒/arm64 性能/长时间稳定性、源页 PDF 回归未复测；Linux 仅冒烟（非完整人工验收）；APK debug 签名；不 push/不发布。两模拟器均已停止（含中断 QA 会话启动的第二个 AVD），AVD/镜像/临时目录保留（`testing.md §5.2` 可清理）。
- 剩余：无占位符；新 OpenCode 会话 `ses_d71373717ffeGYrLGlkRVwJGKl` 创建后已按用户要求立即中断，后续在当前会话继续推进（见 `HANDOFF.md`）。
- 详细记录见 [Alpha.11 报告](../reports/2026-12-19-alpha11-reading-studio.md) 与 [HANDOFF](../HANDOFF.md)。

### 3.2 按计划项对照与偏差

- **§1.1 原生后端**：`get_book_reader_info`、`get_book_page_reader_data`、`search_book_text`、`list_settings` 均已加入只读白名单并实现于 `book_ops.cpp`/`mupdf_reader.*`/`workspace.cpp`；`list_documents`/`search` 支持 `sort:"opened"`（`last_opened DESC, id DESC`）；`open_document` 摘要 `annotationCount`；`get_page` 返回 `textContent`（UTF-8 清理，≤256 KiB 读取防御），`save_document` 对显式 `textContent` 做有效 UTF-8/≤256 KiB 严格校验（省略保留），`book_json` 校验更严格（字符串字段 UTF-8/枚举、`encrypted` 必填 bool、`pageCount` 整数范围）；schema 仍 v2，无新表/FTS/迁移/持久缓存/sidecar。
  - **契约补充/偏差**：
    1. `list_settings` 在冻结契约的 `prefix` 基础上增加了 **`offset?`**（严格 int 0..INT32_MAX，缺省 0），按 key 升序 `LIMIT 501 OFFSET ?`，单页最多 500 项 + `truncated`；Dart `listSettings` 通过 `collectListSettingsPages` 自动循环聚合（校验重复 key/空截断页/offset 不前进/最多 1000 页），真实 FFI 测试 505 条设置完整读取。
    2. `get_book_reader_info` 明确目录加载失败抛 `outline_load_failed`（不伪装无目录）；真正无目录返回 `available:true` + `outline:[]`；资格/原因与不尝试密码语义按契约实现。
    3. `search_book_text` 实现了可选 `cancelPath`；query 额外拒绝仅 Unicode 空白/控制字符的查询；每页搜索文本上限 20,000 字符/4,000 行/4 MiB；单页失败清空此前匹配并抛 `page_reader_failed`/`text_layer_too_large`；全局 200 匹配，201 命中置 `truncated:true`，恰好 200 不截断；quads 每匹配 ≤64、snippet ≤160 标量（控制字符/空白折叠）。
    4. `get_book_page_reader_data` 单页 JSON >4 MiB 记为 `text_layer_too_large` 失败且不返回半页；每页 ≤20,000 字符、≤2,000 链接；失败页按请求顺序排序；坐标全部为 display 点（不二次变换）；链接外部判定 `fz_is_external_link`，不自动打开/执行。
    5. 源 PDF 临时目录为系统临时目录 `meowo-reader-<id>/source.pdf`，目录 0700/文件 0600 best-effort，`TempPath` 递归清理；读取管道 1 MiB 流式提取，不返回临时路径。
    6. 原生自动测试由新增 `book_reader_test.cpp` 20 用例 + 既有 63 用例构成 **83 用例/8 套件**；`CMakeLists.txt` 纳入该测试文件；直接运行 83/83，CTest wrapper 1/1。
- **§1.2 Dart 数据层与控制器**：`reader_models.dart`、`reading_preferences.dart`、`models.dart` 扩展（`annotationCount`/`textContent`）、`repository.dart` 四个异步 worker 方法、`EditorController` 阅读资源/文本选择/书内搜索/续读/书签/重排/快路径、缓存与 painter/canvas 优化均已实现并有测试。
  - **实现补充/偏差**：
    1. `reading.<docId>`/`bookmarks.<docId>` 编解码按契约上限（128 B/40 条/40 标量/120 B/4096 B）实现；decode 对损坏/超限宽容跳过，encode 失败返回 null；`bookmarks` 解码去重保留首个；空白标签 trim 后规范化为 `''`。
    2. `PageSummary.annotationCount` 原生来自 DB 全图层元素计数；Dart 模型 `PageModel.annotationCount` 由内存图层元素计算，控制器在编辑/实时擦除/结构/撤销重做同步摘要；`PageModel.toPageWriteJson` 不输出 `textContent`。
    3. `EditorController` 书籍初始化默认 `readerMode=true` 且工具 hand，非 book 保持原行为；`reading` 恢复顺序 `pageId`→有效 `pageIndex`→0；只读不写进度，writable 写失败静默不阻塞；页面导航/结构变更后 best-effort 写回。
    4. 文本层预取/缓存：当前源页 ±1 批量请求、LRU 12、保护当前源页、失败页不重试（失效/refresh 后可重试）、`vector_unavailable` 静默不可用并清缓存/选择；只有源页（非笔记页）读取；`goToSourcePage`/`goToBookLink` 失败不破坏保存状态；文本选择跨行按 `\n` 拼接、支持反向、只读可用、不写模型/历史；书内搜索由 UI 250 ms debounce/Enter 触发，controller generation 防过期、按非笔记源页映射导航，保存失败返回 false。
    5. 书签函数同步返回 `String?` 错误码；存储错误统一 `storage_failed`（`workspace_read_only`/`workspace_unavailable` 保留）；失败不改内存；删除页清理孤儿书签并 best-effort 写回，撤销按原位置恢复并再清理，重做恢复/清理对称有效。
    6. 页面重排要求 `_pages.length>=2`、非 infinite、index 有效、可写；book 仅 `from` 页为笔记页且 `_sameBookSourceOrder` 保持源页相对顺序；只生成 `pageOrder` 最小 batch；保留当前 pageId/图层（失效回退首层）/选择；不破坏 pending/保存失败语义。
    7. 性能：`diffPage`/`estimateDiffWeight` identity 与正文结构化比较快路径；`_pruneSelection` 空选择 early return；`_assetIdsFor` 页 identity 缓存；实时擦除增量维护摘要计数；`PageThumbnailCache` 真 LRU 32 + 按键版本/epoch；`BookVectorCache` 默认有界 3（active+retired）+ 500 ms retired grace；`AssetImageCache` 并发限 4/stale 加载丢弃/pin+lease/800 ms 延迟释放/优雅 dispose；静态 Picture `_StaticSceneKey` 忽略 DocumentMeta identity/title/updatedAt；文本选择/搜索高亮/链接/手柄仅 live overlay；`page_painter` 正则提升、描边不每笔构造临时列表。
- **§1.3 UI/UX**：书籍默认阅读模式、chrome 隐藏/切换/边缘翻页/跨页缩放保留/手势/键盘、`text-selection-bar`、搜索/目录/Page Text/书签/页面导航 sheets、资料库作者+进度/Recently opened、错误映射（书签与 `source_open_failed`/`source_unavailable`/`text_layer_too_large`/`page_reader_failed`/`outline_load_failed`）、中英 ARB 与生成代码均已实现并有 Widget/单元测试。
  - **UI 审查收尾（已完成）**：独立审查 `ses_d716b6403ffeliCNKsw6H5jLSO` 全部 P1/P2/P3 修复并集成，`reader_ui_test.dart` 新增 15 个聚焦测试（现 36 个）：
    1. 隐藏 chrome 使用 `ExcludeFocus(excluding: !visible)` + `ExcludeSemantics` + `IgnorePointer`；画布显式 `_canvasFocusNode` 并在 dispose 释放；Space 仅画布聚焦时翻页；导航键忽略按住重复且不覆盖聚焦按钮；
    2. 切换 tab/控制器重置缩放，防止缩放泄漏到另一文档；paged 平移/缩放 clamp 页面不离开视口；缩放后手型点击可切换 chrome/激活链接；
    3. 反向与点词选择手柄拖动修复；链接命中仅 reader mode 书籍可见区域；
    4. 页面导航器末尾落点 `page-drop-end` 保留；页面导航器内删除先弹确认对话框（`page-delete-confirm`）并重新校验身份/索引/导航/保存状态；插入笔记页对话框背景选择（Blank/Ruled/Grid/Dotted，`insert-bg-*`，默认书籍 blank/普通页继承纸张背景）与位置 `After current`/`At end`，`addPageAfterCurrent(background:)` 落新页；
    5. 阅读保存失败显示 chip/SnackBar/重试，导航失败不假装成功；Page Text 复制失败内联显示；深层目录缩进上限 6×16 px（360 px/200%）；`pageTileSemantic` 显式 ARB 占位符元数据；
    6. `error_text.dart` 映射 `outline_load_failed`（`errorOutlineLoadFailed`）及 `source_open_failed`/`source_unavailable`/`text_layer_too_large`/`page_reader_failed`、书签错误与 workspace/只读/存储码；`count_text.dart` 提供 `searchMatchCountText`/`annotationCountText` 与 ARB 单复数键；
    7. `flutter analyze` 干净；最终 Flutter 218/218 通过。
  - Page Text 语义澄清：显示导入时存入的页面 `textContent`（≤256 KiB，可能为空；含 raster/EPUB 导入提取文本），不是 OCR/实时文本层；结构化目录/文本层/搜索仍只限未加密矢量 PDF。
  - 外部链接仅显示 URL 与 Copy 对话框，不自动调用系统打开（无 `url_launcher` 依赖）。
- **§1.4 文档与验证**：架构/格式/协议/UX/测试/决策/README/AGENTS/本计划状态/报告/HANDOFF 已同步最终版本；冻结契约保持原文。
  - `scripts/verify.sh --bench` exit 0：GTest/CTest wrapper 1/1 + GTest 83/83（8 套件）、`flutter analyze` No issues found、`flutter gen-l10n`、Flutter 218/218（21 文件）、Android bridge 静态校验、脚本 `bash -n` 通过；
  - `scripts/stress_large_pdf.sh` exit 0（Release）；基准/压力数值见 §3.1、`testing.md §2` 与本报告 §2；
  - 版本升版 `1.0.0-alpha.11+11`/core `1.0.0-alpha.11`，Linux/Android release 构建与 `--verify-only` 静态校验完成，`dist/` 覆盖为 Alpha.11 并更新 `dist/SHA256SUMS`/`dist/README.md`；旧 Alpha.10 二进制移除；
  - 本地提交：代码 `9cb3d9d`、`5a3b3aa`，文档/Alpha.11 打包提交 `cbea2ad`，最终交接回填提交为分支 HEAD 本地提交；不 push、不发布；
  - 真实 Android 真机未验证（`dist` arm64 APK 仅静态校验）；Alpha.11 x86_64 审计模拟器关键阅读流程已实测通过（`testing.md` §5.4），拖拽重排手势/200%/横屏人工回归/导出重名 UI/完整 SAF/源页 PDF 回归/压感延迟/长时间稳定性未复测；两模拟器均已停止、AVD/镜像/临时目录保留；新 OpenCode 会话与遗留 QA 会话均按用户“不开新窗口”要求中断，当前会话继续推进（见 `HANDOFF.md`）。
