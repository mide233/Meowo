# 2026-12-21 · Alpha.17 阅读搜索闭环与书签复制（已完成/已交付）

- 状态：`Completed / Delivered / Verified（Alpha.17 已交付；worktree 基于 Alpha.16 HEAD f1f1f4c；代码本地提交 998e4b7（core）、eac1240（app）；docs/release 为随后分支 HEAD 本地提交，未 push、未发布；Alpha.17 未在 Android 模拟器或真实 Android 设备运行）`
- 基线：`feat/alpha11-reading-studio` @ `f1f1f4c`（Alpha.16 已交付）
- 版本：`1.0.0-alpha.17+17`（`apps/meowo/pubspec.yaml`）/ 核心 `1.0.0-alpha.17`（`packages/meowo_core/native/src/common/util.h`）
- 目标：在不改变 schema v2、原生协议/ABI、持久设置键与数据文件的前提下，补齐书内搜索与书签的阅读闭环：搜索面板活动行自动滚动、阅读器持久搜索命中条、分页画布按活动命中自动缩放定位、书签列表复制为 Markdown。
- 用户约束：当前会话持续推进，不开新窗口/新会话；不 push、不发布；数据安全/只读优先；新增文案同时写 `app_en.arb` 与 `app_zh.arb` 后仅用 `flutter gen-l10n` 生成；真实 Android 设备未验证，Alpha.17 不得宣称为模拟器/真机已验证。

## 1. 范围（Dart/UI only，schema v2 / 原生协议不变）

### 1.1 书内搜索结果面板：活动行自动滚动
- `BookSearchSheet`（`reader_sheets.dart`）：将结果 `ListView` 改为有界 `SingleChildScrollView` + `Column`（检索全局上限 200 条，可接受）；保留 `book-search-results` key、每个分组 `search-group-$sourceIndex`、每个 `InkWell` 的 `search-match-$i` 等既有 key。
- 每个匹配行外层加稳定 `GlobalKey`；在以下时机 post-frame `Scrollable.ensureVisible(..., alignment: 0.5, duration: Duration.zero)`：面板以有效活动索引打开、活动索引变化、`controller.searchNavigationGeneration` 变化（同索引重新选择）；记录最近处理的 `(result identity, activeIndex, navigationGeneration)`，仅在 mounted/未释放/控制器一致/索引有效时执行；新结果无活动匹配时可回到顶部。不得干扰用户手动滚动（无关通知不触发）。
- 保持 `_stepMatch` 保存失败内联错误与 `_openMatch` 已存文本提示逻辑不变。

### 1.2 阅读器持久搜索命中条 `ReaderSearchMatchBar`
- 在 `reader_ui.dart`（或同目录新增小文件）实现紧凑条：`Material` + `SafeArea(top:false)` + 最小高度 44–48 px `Row`；单一/两行状态文本 `maxLines: 2` 省略；三个图标按钮 key：`reader-search-prev`（tooltip `previousMatch`）、`reader-search-next`（`nextMatch`）、`reader-search-clear`（`searchClear`），44–48 px 触控；不得出现固定宽文本；360×800@200% 与 640×360 横屏无溢出。
- 状态文本复用既有键：ready 且有效活动索引 → `searchMatchPosition(active+1,total)`；ready 有匹配但无活动索引 → `searchMatchCountText(l10n,total)`；loading → `searchLoading`；error → `errorCodeText(l10n, controller.bookSearchError ?? '')`；ready 零匹配 → `searchNoResults`。prev/next 在 loading/error/无匹配禁用；clear 始终可用。
- 已存文本回退提示：条内仅显示信息图标 key `reader-search-text-only` + `Tooltip`/`Semantics(label: searchTextOnlyNotice)`；**不得渲染可见 `Text(searchTextOnlyNotice)`**（与导航 SnackBar 去重）。成功步进且 `result.textOnly` 时调用 `showReaderSnack(context, l10n.searchTextOnlyNotice)`。
- 放置：`EditorScreen._buildReaderMode` 底部：现有 `TextSelectionBar`（有文本选择时）之后，将搜索条 + `ReaderBottomChrome` 放在同一 `_chromeVisibility(...)` 内，随 chrome 一起隐藏/恢复焦点语义。`EditorScreenState` 新增 `_searchSheetOpen`：`_openSearch` await 前 true，finally/控制器切换时 false；打开搜索面板时隐藏该条（避免与面板内相同文本/tooltip 重复）。
- 显示条件：书籍 reader 模式、`!_searchSheetOpen`、且 `bookSearchStatus != idle || bookSearchQuery.isNotEmpty`。操作：
  - `_stepReaderSearchMatch({required bool forward})`：快照 `textOnly`/是否有匹配；`await controller.nextSearchMatch(forward:)`；await 后复核 mounted/未释放；失败且有匹配：`SaveStatus.failed` 走 `_notifySaveFailure()`，否则 `_showSnack(l10n.errorGeneric)`；成功且 `textOnly` 显示提示。不额外 flush/定位，沿用控制器与 `ReaderScrollView` 逻辑。
  - Clear：`controller.clearBookSearch()`，请求阅读表面焦点，不写入设置、不导航。
  - 只读模式完全可用、零写入。
- 可选但推荐：搜索条可见时增加 `_showSnack` 底部偏移，避免 SnackBar 遮挡；不改 `ReaderScrollMetrics` padding。

### 1.3 分页画布搜索命中缩放定位（可选但纳入本版）
- `CanvasViewState`：新增 `kPagedSearchRevealMinZoom = 2.0` 与 `revealPagePoint(Offset pagePoint, {double minZoom = kPagedSearchRevealMinZoom})`。仅分页有效几何；目标 zoom `max(_zoom, minZoom).clamp`；以唯一命中点为中心设置 offset 并用既有 `_clampPagedOffset`；只更新 `_zoom/_lastScale/_offset/_needsFit/_fittedPageId` 后 `setState` 和 `_scheduleZoomPublish()`；绝不重建静态 Picture/改变静态 key（`staticPictureRecordCount` 不变）。
- 触发：观察 `controller.searchNavigationGeneration`；仅书籍 + `readerMode` + `ReaderLayout.paged` + 该页为匹配源页 + `readerSearchMatchPagePoint(match)` 有限非空 + generation 变化；post-frame 回调复核 mounted/控制器/页面 id/generation/活动匹配后调用。无效/空 quads（含已存文本）、笔记页、滚动模式、非阅读模式、清除搜索、保存失败导致的失败导航不改变视图。复用 `readerSearchMatchPagePoint`（从 `reader_scroll_view.dart` 导出/共享，避免重复）。
- 记录副作用：命中定位到 ≥2.0 倍后与现有缩放行为一致，边缘点击/滑动翻页在重置 fit 前不可用；滚动模式既有定位不变。

### 1.4 书签列表复制为 Markdown
- 新纯 Dart 文件 `lib/features/editor/bookmarks_markdown.dart`：输入标题、pages、bookmarks、本地化 heading（`readerBookmarks`）、`untitled`、source/note 标签、`pageTokenFor(index)` 回调。按文档页序（升序，稳定同页）输出；跳过缺失页的孤儿书签；重复页 id 保留首次；无有效记录返回空串；标题空回退 `untitled`；有标签才追加 ` — <label>`。输出契约（测试锁定）：
  ```
  # <escaped title> — <escaped heading>

  - <escaped pageToken> · <escaped kindLabel> — <escaped label>
  ```
- 所有插值做 Markdown 安全处理：CR/LF/CRLF/U+2028/U+2029 折叠为空格；反斜杠转义 Markdown 标点（`\` 反引号 `* _ { } [ ] ( ) # + - . ! | > ~ <`），防标签内换行/格式注入。
- `BookmarksSheet`：新增 `_copied/_copyFailed`（可选 busy）；底部操作区（`SafeArea(top:false)` + padding）根据当前 controller 书签实时生成；无 markdown 时禁用/隐藏。按钮 key `ValueKey('bookmarks-copy-markdown')`，文案 `_copied ? copied : copyBookmarksMarkdown`；成功复制到系统剪贴板后 `_copied=true/_copyFailed=false` + `showReaderSnack(context, l10n.copied)`；失败 `_copied=false/_copyFailed=true` + 内联 `Text(l10n.copyFailed, key: ValueKey('bookmarks-copy-error'))`。仅剪贴板，不写文件/设置/文档、不 flush、不修改书签；只读可用。复制调用沿用 `copyTextToClipboard`。

## 2. 本地化（初始计划 1 个新键；实际交付 2 个）
- 两个 ARB 同时新增并在之后运行 `flutter gen-l10n`（禁止手改 generated）：
  - `copyBookmarksMarkdown`：en `Copy as Markdown` / zh `复制为 Markdown`
  - `exportMarkdown`：en `Export notes as Markdown` / zh `导出 Markdown 笔记`（执行期新增只读 Markdown 导出项所需，见 Addendum 与下方偏差）
- 复用既有键：`searchMatchPosition`、`searchMatchCountText`、`searchLoading`、`searchNoResults`、`previousMatch`、`nextMatch`、`searchClear`、`searchTextOnlyNotice`、`errorCodeText`、`saveFailedBody`、`errorGeneric`、`retry`、`readerBookmarks`、`untitled`、`sourcePageLabel`、`notePageLabel`、`copied`、`copyFailed`。

## 3. 测试计划
- 纯函数：`bookmarksMarkdown` 页序、孤儿跳过、重复页去重、空列表、空标签、自定义页 token、转义（换行/标点）、精确输出；`l10n_test` 新键 en/zh。
- Widget（`reader_ui_test.dart` 或 `study_ui_test.dart`）：
  - 搜索面板 30–40 条匹配打开/步进/同索引重选活动行可见，无关通知不滚动，保存失败保留内联错误。
  - 持久搜索条：面板打开时隐藏、各状态文案/禁用、清除、只读零写入、已存文本无重复可见文案 + SnackBar、保存失败提示、360×800@200% 与 640×360、隐藏 chrome 焦点/语义排除、与文本选择条共存。
  - 分页定位：有效 quad 缩放 ≥2.0 居中、同页重选重新定位、空/畸形 quad 或已存文本不变视图、静态 Picture 记录数不变、清除不重置视口、只读可用、非搜索导航/缩放手势不变。
  - 书签复制：真实生成 Markdown + mock 剪贴板成功/失败、按钮文案变化、readOnly 可复制零写入、孤儿-only/空隐藏或禁用、不产生文件。
  - 回归既有 unique tooltip/key 断言、hidden chrome 焦点遍历、scroll 精确定位/零写入/静态 Picture 计数等。
- 完整门禁：`scripts/verify.sh --bench`、压力脚本；版本升级 `1.0.0-alpha.17+17` / core `1.0.0-alpha.17`；Linux/Android 构建 + 静态校验 + Linux 8 秒冒烟；覆盖 `dist/` Alpha.17 并如实记录哈希；文档/报告/HANDOFF 同步；本地分阶段提交，不 push、不发布。

## 4. 实施与验收
- 所有改动保持 schema v2、原生协议/C ABI、持久设置不变；无新依赖。
- 真实 Android 设备未验证；Alpha.17 未在 Android 模拟器或真实 Android 设备运行；`dist` arm64 APK 仅构建+静态校验；Linux 仅 8 秒冒烟；APK debug 签名仅内部测试。

## Addendum: read-only Markdown notes export (adopted during execution)

- Scope: native read-only op `export_markdown` `{documentId,targetPath,overwrite?}` -> `{path,size}`; whitelisted for read-only handles/workers, NOT added to Dart `_workerWriteOps`; no schema/settings/C ABI/error code additions (reuse existing export/publish validation and errors). Target safety = same atomic temp+publish rules, reject directory/symlink/special untouched, `overwrite=false` refuses existing, `overwrite=true` replaces only regular file, old target preserved on failure.
- Output: deterministic notes Markdown v1 (fixed English structural headings; no OCR/MuPDF/live extraction): sanitized title heading, optional book metadata quote lines, per exported document page heading with Source/Note marker for books, raw body Markdown and visible-layer text boxes sorted top-to-bottom (hidden excluded, locked visible included), book source stored `text_content` fallback in adaptive backtick fence only when visible annotations exist (whitespace omitted), visible annotation counts line. Stored annotations/settings/bookmarks/reading progress are not included; strokes are not dumped.
- Native agent owns `native/src/{workspace.h,workspace.cpp,markdown_export.h,markdown_export.cpp}`, CMake and native tests. Dart repository/UI wiring (menu, save guard, file picker, overwrite confirm, snackbar, readOnly export) follows after the UI search/bookmarks agent completes to avoid file conflicts. Alpha.17 version bumps already applied (`1.0.0-alpha.17+17` / core `1.0.0-alpha.17`). Implementation/verification/artifacts/docs completed per §7 below.

---

## 7. 最终状态与交付结果（实际，2026-12-20）

- **状态**：`Completed / Delivered / Verified`。版本 `1.0.0-alpha.17+17`（核心 `1.0.0-alpha.17`），分支 `feat/alpha11-reading-studio`，基线 Alpha.16 `f1f1f4c`；代码提交 `998e4b7`（core：`feat(core): add read-only Markdown notes export and bump core to Alpha.17`，7 文件 +1,797/-3）、`eac1240`（app：`feat(app): complete Alpha.17 search follow-through and Markdown export`，23 文件 +2,754/-51）；docs/release 为随后分支 HEAD 本地提交；不 push、不发布。
- **冻结范围完成**：1.1 搜索结果面板活动行自动滚动（有界 `SingleChildScrollView`+`Column` ≤200、稳定 GlobalKey、`ensureVisible(alignment .5, duration zero)` 只在打开有效活动索引/活动变化/`searchNavigationGeneration` 变化时触发，mounted/未释放/控制器一致/索引有效守卫，新结果无活动匹配回顶部，无关通知/手动滚动不扰动，保存失败内联错误与已存文本提示保留）；1.2 持久 `ReaderSearchMatchBar`（key `reader-search-bar`、最小高 44、状态文案复用既有键、prev/next/clear 44px 与禁用规则、文本选择条之后并与 `ReaderBottomChrome` 同 `_chromeVisibility`、`_searchSheetOpen` 隐藏、已存文本仅信息图标 + Tooltip 排除语义 + 单一显式 Semantics + 成功步进 SnackBar、SnackBar 实测边距适配、清除清空并请求焦点不写设置/不导航、只读零写入）；1.3 分页画布 `revealPagePoint`（`kPagedSearchRevealMinZoom=2.0`、居中 clamp、只更新 zoom/scale/offset/fit + 发布、不重录静态 Picture、观察 generation、post-frame 全条件复核、无效/空 quads/笔记页/滚动/非阅读/清除/失败导航不改视口、≥2× 保留既有缩放约束）；1.4 书签复制 Markdown（纯 `bookmarks_markdown.dart`：页序/孤儿跳过/重复保留首次/空标题 fallback/空白标签省略/标点转义/换行折叠/精确输出；`BookmarksSheet` 底部 SafeArea 按钮、成功/失败状态、内联错误、编辑/删除重置、只读可用）。
- **执行期新增/偏差**：新增只读原生 `export_markdown`（见 Addendum）+ Dart worker/仓库/控制器/菜单/保存流程/目标安全与 Markdown v1 输出；ARB 实际新增 2 键（`copyBookmarksMarkdown`、`exportMarkdown`）而非初始 1 键；原生文件分为 `markdown_export.h/.cpp` + `tests/markdown_export_test.cpp`，新增 `MarkdownExport` 15 用例；Dart 新增 `bookmarks_markdown_test.dart`/`export_markdown_test.dart`/`export_markdown_menu_test.dart` 并扩展 `export_scope_test.dart`/`l10n_test.dart`/`reader_controller_test.dart`/`reader_ui_test.dart`；最终 GTest **123/123（9 套件）**、Flutter **513/513（31 文件）**。
- **审查修复**：UI 审查（`ses_d6d7febb1ffeBxs7qEQdzRG8Go`）无 P0/P1，P2/P3 修复：SnackBar 与持久条重叠（底部栈实测边距+几何测试）、书签复制状态编辑/删除后重置（+测试）、Tooltip 排除语义、空白标签省略；模态 sheet 内 SnackBar 位于 sheet 后方与既有 PageTextSheet 一致（保留/注明）。原生审查（`ses_d6d7963bdffeYUhwbR6JY9ziBU`）无 P0/P1/P2，P3 修复：临时文件清理所有权只覆盖自身创建文件（预存文件/符号链接/目录冲突保留+测试）、严格 `body_json`（空/数组/非字符串/畸形拒绝并保留旧目标+测试）、严格连续整数 `page_index`（拒绝 INT64_MAX/缺口/重复+测试）、内存/空白文本框语义、非法 UTF-8 请求字段、`overwrite=false` 目录/符号链接/FIFO、256 KiB UTF-8 边界、单数/EPUB 元数据、x/y 默认与非法类型；最终原生 15 用例。
- **最终验证（实际）**：`scripts/verify.sh --bench` exit 0（日志 `/tmp/opencode/alpha17-verify.log`）：Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建；CTest wrapper 1/1；直接 GTest **123/123、9 套件**（Workspace 26、DocumentStore 7、AssetStore 6、BookImport 11、BookExport 11、MupdfImport 3、MupdfExport 7、BookReader 37、MarkdownExport 15）；`flutter gen-l10n`（2 新键）；`flutter analyze` No issues found；Flutter **513/513、31 个测试文件**。Release 基准：`add_64mib_asset_ms` 133.476665、`create_500_pages_ms` 21.004229、`extract_64mib_asset_ms` 25.693109、`load_20k_strokes_ms` 182.169905、`load_empty_page_in_500_doc_ms` 0.299733、`open_500_page_doc_ms` 2.967069、`save_20k_strokes_ms` 508.745772、`save_single_element_avg_ms` 6.0493615200000015、`rss_after_500_pages_mib` 12.08984375、`rss_after_20k_strokes_mib`/`peak_rss_mib` 144.72265625 MiB。Release 压力 `scripts/stress_large_pdf.sh` exit 0（`/tmp/opencode/alpha17-stress.log`）：120 MiB 源 125,830,077 B / 导入 476.145671 ms / SVG 225.186724 ms / get_page 0.261628 ms / 导出 220.151507 ms / 2 页 / fallback 0 / 输出 3,754 B / `svg_bytes` 7,895 / vector svg / vector_pages 2 / 峰值 RSS 14.55859375 MiB；329 MiB 源 344,982,461 B / 导入 1298.008133 ms / SVG 0 / get_page 0.246529 ms / 导出 7.599019 ms / 2 页 / fallback 2 / 输出 12,697 B / vector raster / large_source_raster / vector_pages 0 / 峰值 RSS 14.66796875 MiB。构建：Linux 日志 `/tmp/opencode/alpha17-build-linux.log`，`dist/meowo-1.0.0-alpha.17-linux-x64.tar.gz` **42,144,264 B**，SHA256 **`5a24719c8fa5cbce742605e8e81917eeaa78605a0ef83d0f350ca9b37335fd1d`**，顶层 `meowo-1.0.0-alpha.17-linux-x64/bundle/meowo`，解压 `/tmp/opencode/meowo-alpha17-smoke` 后 `timeout 8s` 冒烟 exit 124 正常超时无崩溃（日志 `/tmp/opencode/meowo-alpha17-smoke.log` 仅 Impeller OpenGLESSDF 与 GTK cursor theme）；Android 日志 `/tmp/opencode/alpha17-build-android.log`，`dist/meowo-1.0.0-alpha.17-android-arm64.apk` **32,734,702 B**，SHA256 **`a6e62026ed3beae86d2f5a3dcf5c97b6acb25cc19a2c4b54b785183df7723fdc`**，包名 `app.meowo`，versionCode 17 / versionName 1.0.0-alpha.17，compileSdk 36/minSdk 31/targetSdk 36，仅 `arm64-v8a`，`libapp.so` 8,389,512 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,714,056 B，Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`（SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`，MD5 `85c9628a7275923d0f30d6a55b812e63`），`--verify-only` 通过；旧 Alpha.16 二进制已移除；`SHA256SUMS` 更新且 `sha256sum -c` 通过；`dist/README.md` 由 main 重写（docs 工作不改 dist）。
- **文档同步**：`README.md`、`AGENTS.md`、`docs/agent/{README,architecture,format,protocol,ux,testing,decisions,HANDOFF}.md`、本计划与 `docs/agent/reports/2026-12-20-alpha17-search-followthrough.md`；Alpha.16/Alpha.15/Alpha.14/Alpha.13/Alpha.12/Alpha.11/Alpha.10 标记历史/已被取代；无未填占位符。
- **已知限制/未验证**：Alpha.17 未在 Android 模拟器或真实 Android 设备运行；真实 Android arm64 设备未验证（无设备）；`dist/` arm64 APK 仅构建+静态校验，未安装运行；Linux 仅 8 秒冒烟；APK debug 签名仅内部测试；Android 7 天清理 Kotlin 运行期未验证；`export_markdown` SQLite JSON1 Android 运行期未验证、仅笔记/可见文本与书籍源页存储文本、无笔迹/图片/附件/书签/进度/设置、无 OCR/MuPDF/实时提取、固定英文标题、损坏 body_json/page_index 拒绝、每页有界内存、无进度/取消 UI、独占临时文件+原子发布；搜索面板有界 200、面板打开隐藏搜索条、已存文本仅信息图标+SnackBar 无高亮、SnackBar 实测边距、模态 sheet SnackBar 后置、分页 reveal ≥2× 保留缩放副作用、无效/笔记/滚动/清除/失败导航不改视口；书签复制仅剪贴板、空列表隐藏、编辑/删除重置、无模板/导入；滚动文本选择仍单页/跨页延后；Alpha.16 历史片段/页标签/导出范围限制保留；schema v2/设置不变。
