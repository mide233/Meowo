# Alpha.17 交付报告：搜索闭环、书签 Markdown 复制与只读 Markdown 笔记导出

- 日期：2026-12-20
- 版本：`1.0.0-alpha.17+17`（核心 `1.0.0-alpha.17`）
- 分支/基线：`feat/alpha11-reading-studio`，基线 Alpha.16 `f1f1f4c`
- 代码提交：`998e4b7`（core：`feat(core): add read-only Markdown notes export and bump core to Alpha.17`，7 文件 +1,797/-3，新建 `markdown_export.h`/`markdown_export.cpp`/`tests/markdown_export_test.cpp`）、`eac1240`（app：`feat(app): complete Alpha.17 search follow-through and Markdown export`，23 文件 +2,754/-51，新建 `bookmarks_markdown.dart`/`bookmarks_markdown_test.dart`/`export_markdown_test.dart`/`export_markdown_menu_test.dart`）；docs/release 为随后分支 HEAD 本地提交（未 push、未发布）
- 状态：**Completed / Delivered / Verified**；交付时（真机前）记录为 **Alpha.17 未在 Android 模拟器或真实 Android 设备运行**；**后于 2026-12-20 在 Google Pixel 3 XL（Android 15 / API 35，arm64-v8a）真机安装精确 `dist/` APK 并完成两轮（核心 + exhaustive）真机 E2E 验证及后续补验（PDF 自定义页码标签、Recently opened 排序、收藏/文件夹/回收站、设置语言/主题）**（见 §8 与 `docs/agent/reports/2026-12-20-alpha17-real-device-verification.md`）；x86_64 Android 模拟器未运行 Alpha.17；其它 Android 设备/OEM/版本未验证；Linux 仅 8 秒冒烟，非完整人工交互验收；Android 7 天清理 Kotlin 仍仅静态断言 + Dart 测试、Kotlin 运行期未验证；`export_markdown` 依赖 SQLite JSON1，Linux 已验证、**Pixel 3 XL Android 15 真机运行期已验证**、其它 Android 版本未验证；验证后源码/测试/产物/哈希未改，未 push、未发布。

---

## 0. Executive summary

Alpha.17 在**严格不改变 schema v2、既有设置键、C ABI 6 函数与既有错误码**的前提下，完成搜索闭环、书签复制与只读 Markdown 笔记导出三组交付：

1. **书内搜索闭环（Dart/UI）**：搜索结果面板活动行自动滚动到可见；阅读器新增持久搜索命中条 `ReaderSearchMatchBar`（状态/上一处/下一处/清除、已存文本信息图标 + 成功步进 SnackBar、SnackBar 边距适配避免遮挡、与 chrome 显隐一致）；分页画布按活动命中 `revealPagePoint` 缩放 ≥2× 居中定位且不重录静态 Picture、不改变无效/笔记页/滚动/清除/失败导航的视口；滚动模式既有 25% 阅读线定位保持不变。
2. **书签“复制为 Markdown”（Dart/UI 纯函数 + 剪贴板）**：按文档页序、孤儿跳过、重复页保留首次、标点转义/换行折叠、空白标题/标签确定性回退；BookmarksSheet 底部操作按钮、成功/失败状态与编辑/删除后重置；只读可用、零写入。
3. **只读原生 Markdown 笔记导出 `export_markdown`（原生加性只读 op + Dart/UI）**：请求 `{documentId,targetPath,overwrite?}` → 响应 `{path,size}`；只读打开文档 + 单次 deferred 读事务，严格 `body_json`/连续 `page_index` 校验，仅投影标题/书籍元数据/非空页正文与可见文本框/可见标注计数/带可见标注的书籍源页存储文本；独占临时文件 + `publish_temp_file` 原子发布，保留旧目标与预存临时项；Dart 经只读 worker 封装、严格响应解析、编辑器顶栏与阅读器 More 菜单入口、保存/覆盖/提交清理流程；只读可导出且零资料库写入。

交付期间完成了独立 UI/原生只读审查并修复全部 P2/P3 级问题（详见 §2）。最终 `scripts/verify.sh --bench` exit 0：GTest **123/123（9 套件，新增 MarkdownExport 15）**、Flutter **513/513（31 个测试文件）**、`flutter analyze` No issues found；Release 基准与压力复测 exit 0；Linux/Android release 产物已构建并覆盖 `dist/`（旧 Alpha.16 二进制移除）。交付时（真机验证前）尚未在 Android 模拟器或真实 Android 设备运行；**后续 2026-12-20 已在 Pixel 3 XL Android 15 真机安装精确 `dist/` APK 并完成两轮（核心 + exhaustive）E2E 验证及后续补验（页面标签/排序/收藏/文件夹/回收站/设置；见 §8），x86_64 模拟器 Alpha.17 未运行，其它设备/版本与未覆盖项仍属未验证**。

---

## 1. 交付范围与契约

### 1.1 冻结契约与实际交付

- **schema v2 不变**：无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/文档字段/设置键；Alpha.16 工作区与 `.meowo` 可直接打开。
- **协议**：唯一新增为只读 op `export_markdown`（加入只读白名单，未加入 Dart `_workerWriteOps`）；无新 C ABI 函数/错误码/worker 方法/临时文件协议。
- **版本**：`apps/meowo/pubspec.yaml` `1.0.0-alpha.17+17`；`packages/meowo_core/native/src/common/util.h` `kCoreVersion = "1.0.0-alpha.17"`；Android 核心库副本 `libmeowo_core.so` 11,714,056 B。
- **ARB**：仅新增 2 键 en/zh 同步并由 `flutter gen-l10n` 生成：`copyBookmarksMarkdown`（`Copy as Markdown`/`复制为 Markdown`）、`exportMarkdown`（`Export notes as Markdown`/`导出 Markdown 笔记`）；其余复用既有键。未手改 generated l10n。
- **计划偏差**：初始计划（`docs/agent/plans/2026-12-21-alpha17-search-followthrough.md`）为 Dart/UI only、1 个新 ARB 键；执行中采纳只读原生 Markdown 导出（第 2 键），并因审查加强临时清理所有权、严格 JSON/索引校验与测试覆盖（见 §2、§5）。

### 1.2 搜索闭环（Dart/UI）

- **BookSearchSheet 活动行自动滚动**（`reader_sheets.dart`）：结果区改为有界 `SingleChildScrollView`（保留 `book-search-results` key）+ `Column`（检索全局上限 200 条，可接受）；保留 `search-group-*`、`search-match-*` 等既有 key，每匹配行外层稳定 `GlobalKey`（`_matchRowKeys`）。`_maybeScheduleSearchScroll`/`_applySearchScroll` 记录 `(result identity, activeIndex, searchNavigationGeneration)`，仅在打开带有效活动索引、活动索引变化、`searchNavigationGeneration` 变化（同索引重选）后 post-frame `Scrollable.ensureVisible(alignment: 0.5, duration: Duration.zero)`；unmounted/`_disposed`/控制器身份不一致/索引无效直接跳过；新结果无活动匹配时 `_resultsController.jumpTo(0)`；无关通知/手动滚动不触发重新定位；`_stepMatch` 保存失败内联错误与 `_openMatch` 已存文本提示逻辑保持。
- **持久搜索条 `ReaderSearchMatchBar`**（`reader_ui.dart`）：key `reader-search-bar`，`Material` + `SafeArea(top:false)` 最小高 44，`Padding` + `Row`；状态文本 `maxLines: 2` 省略，按状态复用既有本地化：loading → `searchLoading`；error → `errorCodeText(l10n, bookSearchError)`；ready 有匹配且 active 有效 → `searchMatchPosition(active+1, total)`；ready 有匹配无 active → `searchMatchCountText(total)`；ready 零匹配 → `searchNoResults`（idle 且无匹配同样 `searchNoResults`）。图标按钮 44×44：`reader-search-prev`（tooltip `previousMatch`，loading/error/无匹配禁用）、`reader-search-next`（`nextMatch`，同上禁用）、`reader-search-clear`（`searchClear`，始终可用）。已存文本回退仅信息图标 `reader-search-text-only`：`Tooltip(excludeFromSemantics: true)` + 单一显式 `Semantics(label: searchTextOnlyNotice)`，无可见重复文案。放置于 `EditorScreen` 底部 `Column`：`TextSelectionBar` 之后、与 `ReaderBottomChrome` 同处 `_chromeVisibility` 包装（隐藏时 `ExcludeFocus`/`ExcludeSemantics`/`IgnorePointer`/透明度 0）。`_searchSheetOpen` 在 `_openSearch` await 前 true、finally/控制器切换 false，打开搜索面板时隐藏搜索条。显示条件：`controller.readerMode && controller.meta.isBook && !_searchSheetOpen && (controller.bookSearchStatus != BookSearchStatus.idle || controller.bookSearchQuery.isNotEmpty)`。`_stepReaderSearchMatch` 快照 `textOnly` 与是否有匹配，`await nextSearchMatch` 后复核 mounted/未释放/controller；失败且有匹配时 `SaveStatus.failed` → `_notifySaveFailure()`，否则 `_showSnack(errorGeneric)`；成功且 `textOnly` → `showReaderSnack(searchTextOnlyNotice, bottomMargin: ...)`。清除调用 `clearBookSearch()` 并 `_requestReaderSurfaceFocus()`，不写设置/不导航。`showReaderSnack(bottomMargin:)` 支持浮层 SnackBar 底边距；`readerSearchSnackBottomMarginEstimate` 与 `_readerSearchNoticeBottomMargin` 按底部栈 `RenderBox.size.height` 实测（面板打开时预留搜索条估算高度）与 `textScaler` 计算，至少 `kReaderSnackBottomMargin=86`，加 16 px 间隙，避免搜索条/底栏遮挡；只读零写入。
- **分页画布搜索命中定位**（`canvas_view.dart`）：`kPagedSearchRevealMinZoom = 2.0`；`revealPagePoint(pagePoint, {minZoom = kPagedSearchRevealMinZoom})` 守卫 mounted/未销毁/非无限/页存在/点与 minZoom 有限/`_zoom`/`_fitScale`/视口与页尺寸有限非空正；目标缩放 `max(_zoom, minZoom).clamp(1, 8)`，以命中点居中计算 candidate 并 `_clampPagedOffset`；仅更新 `_zoom/_lastScale/_offset/_needsFit/_fittedPageId` 后 setState + `_scheduleZoomPublish`；不触碰静态 Picture/`_StaticSceneKey`。`CanvasViewState` 监听控制器，观察 `searchNavigationGeneration` 变化；post-frame `_runPendingSearchReveal` 复核 mounted、控制器身份未销毁、当前页 id 未变、generation/active 索引未变、`meta.isBook`、`readerMode`、`readerLayout == ReaderLayout.paged`、结果与匹配有效、当前页非笔记页且 `sourceIndex` 非空、匹配 `pageIndex == page.sourceIndex`、`readerSearchMatchPagePoint(match)` 有限，才调用 `revealPagePoint`；任意检查失败/空 quads（含已存文本）/清除/保存失败导航不改视口。跨笔记页定位已测试；≥2× 后沿用既有缩放约束（重置 fit 前边缘点击/滑动翻页不可用）；滚动模式既有定位逻辑不变。

### 1.3 书签复制为 Markdown（Dart/UI）

- **纯模块 `features/editor/bookmarks_markdown.dart`**：`escapeBookmarksMarkdown(value)` 将 CR/LF/CRLF/U+2028/U+2029 规范化为单个空格，并反斜杠转义 Markdown 标点 `` \`*_{}[]()#+-.!|>~< ``；`bookmarksMarkdown({title, pages, bookmarks, heading, untitled, sourceLabel, noteLabel, pageTokenFor})`：按 page id 映射，跳过页 ID 不存在的孤儿书签，重复页 ID 保留首次出现的书签；按文档页 `index` 升序排序，同索引按首次出现顺序稳定；标题 `trim().isEmpty` 时回退 `untitled`；输出两行头 `# <escaped title> — <escaped heading>` + 空行，之后每项 `- <escaped pageToken> · <escaped kindLabel>[ — <escaped label>]`（空白标签省略后缀），行以 `\n` 连接、无尾换行；无有效书签返回 `''`；纯函数无 IO/缓存。
- **BookmarksSheet UI**（`reader_sheets.dart`）：`_copied/_copyFailed/_copying` 状态；`_markdownFor(l10n)` 调 `bookmarksMarkdown`（`pageTokenFor: controller.pageLabelOrNumber`，`heading: readerBookmarks`）；底部 `SafeArea(top:false)` 操作区仅在生成内容非空时显示：失败内联 `Text(l10n.copyFailed, key: ValueKey('bookmarks-copy-error'))`，按钮 `ValueKey('bookmarks-copy-markdown')`，label `_copied ? l10n.copied : l10n.copyBookmarksMarkdown`，`_copying` 禁用并发；`_copyMarkdown` 通过 `copyTextToClipboard`，成功 `_copied=true/_copyFailed=false` 并 `showReaderSnack(context, l10n.copied)`，失败 `_copied=false/_copyFailed=true`；控制器切换、成功 `_editLabel`/`_remove` 后重置复制状态；只读可复制，零写入（无文档/设置/文件写入）。模态 sheet 内 SnackBar 位于 sheet 后方，与既有 PageTextSheet 设计一致（按钮标签提供可见反馈）。

### 1.4 原生只读 `export_markdown`

- **入口**（`workspace.cpp`/`workspace.h`）：`Workspace::export_markdown` 严格请求形状——仅接受 `op`/`documentId`/`targetPath`/`overwrite`；未知字段、缺失必需字段、错误 JSON 类型、NUL 字节、非法 UTF-8、空/非法 ID → `bad_request`；文档文件缺失 `document_not_found`；`validate_export_target` 校验父目录/目标；出错复用既有稳定码，无新错误码。加入 `kAllowedWhenReadOnly`（只读白名单），未加入 Dart `_workerWriteOps`。
- **目标安全与临时文件**：`validate_export_target`：父目录须存在且为目录（否则 `target_directory_missing`）；目标已存在且 `overwrite=false` → `target_exists`；目录/符号链接/FIFO 等非普通目标即便 `overwrite=true` 也 `target_exists` 且不触碰；`overwrite=true` 仅替换普通文件；相对路径按其父目录解析。临时文件 `<target>.tmp-<id>` 由 `write_markdown_notes_export` 以 `O_WRONLY|O_CREAT|O_EXCL|O_CLOEXEC|O_NOFOLLOW` 独占创建（权限 0644）；`TempPath` 仅在独占打开成功后武装，预存文件/符号链接/目录冲突保留且不被删除；写入器内部失败只清理自身创建的临时文件；成功后 `fsync` + `close`，由 workspace 接管 `TempPath` 并 `publish_temp_file`（`kExists` → `target_exists`、`kFailed` → `storage_export_failed`，均清理临时文件并保留旧目标）；成功释放 cleanup 并返回 `{path: 请求 targetPath, size: 写入字节数}`。
- **导出实现**（`markdown_export.h/.cpp`）：`write_markdown_notes_export(document_path,temp_target)` 使用 `open_document_db(path,true)` 只读打开（schema 校验）+ 单个 deferred `BEGIN` 读事务；不写工作区/文档/设置/sidecar、不调用 MuPDF/OCR、不提取源资产。`MarkdownStream` 按 ≤1 MiB 块写入、块间空行、末尾保证换行。SQL 投影：`pages` 行 `SELECT id,page_index,typeof(page_index),is_note_page FROM pages ORDER BY page_index,id`，校验 `typeof = 'integer'`、`index >= 0`、从 0 连续（expected_index 递增，防 INT64_MAX 溢出），否则 `invalid_document_format`；页面内容 SQL `CASE` 严格校验 `body_json`（SQL NULL 仅缺失；非 NULL 必须 `json_valid=1`、`json_type=object`、`json_type($.markdown)='text'`，否则 `invalid_document_format`），仅投影 `$.markdown` 与书籍非笔记源页的 `text_content`（UTF-8 清理、256 KiB UTF-8 边界截断；其他页/文档不读取）；可见层计数 `SELECT e.kind, COUNT(*) ... JOIN layers l ... WHERE l.page_id=? AND l.visible=1 GROUP BY e.kind`（未知 kind 拒绝）；可见文本元素 `SELECT e.id, e.data_json ... WHERE l.page_id=? AND l.visible=1 AND e.kind='text' ORDER BY e.element_index, e.id`——严格验证对象、`id`/`type=='text'` 匹配、`markdown` 出现须为字符串（缺失/null 视为空）、x/y 缺失/null 默认 40、出现须为有限数字（否则 `invalid_document_format`）；UTF-8 清理后纯空白文本框过滤不输出但计数；剩余按 `(y,x,id)` 排序。**绝不 SELECT stroke/image/attachment `data_json`、points 或 `assets` BLOB/源资产**；每页仅持有该页正文 + 当前页可见文本框向量 +（源页）源文本。
- **输出确定性 Markdown v1**：
  - 标题：`sanitize_single_line`（UTF-8 清理，空白/C0-C1 控制/CR/LF/U+2028/U+2029 折叠单空格 + trim），空回退 `Untitled`，输出 `# <title>`。
  - 书籍元数据引用块：`> Author:`（非空）、`> Original title:`（非空）、`> Source: PDF|EPUB · N page(s)`（`pdf`→`PDF`、`epub`→`EPUB`、其他清理原样；`pageCount>0` 时追加 ` · N page`（1）或 ` · N pages`，0/缺失省略页数但保留格式）。
  - 页面：按 `page_index` 顺序；仅当 `!blank(body) || visibleBoxes非空 || visibleCounts.total>0` 输出 `## Page {index+1}`，书籍追加 ` (Source)`/` (Note)`；空/纯空白页省略（空文档只输出标题/元数据头）。正文原始 Markdown 作为独立 block 输出（仅无效 UTF-8 清理）；每个非空文本框原始 Markdown 独立 block；可见总数 >0 输出 `Annotations: n stroke(s), n text box(es), n image(s), n attachment(s)`（高亮/形状计入 stroke，空白文本框计入 text）；书籍源页仅当 `visibleCounts.total>0 && !blank(source_text)` 输出 `Source text:` block + 自适应反引号围栏（`max(3, longest consecutive backtick run + 1)`，内容为清洗/截断后的存储文本）。
  - 不输出书签/阅读进度/设置/笔迹点/图片/附件内容/OCR/实时提取；不修改资料库/文档/设置；依赖 SQLite JSON1（`json_valid`/`json_type`/`json_extract`）。

### 1.5 Dart/UI 接线与本地化

- `data/repository.dart`：`Future<ExportDocumentResult> exportMarkdown(documentId, targetPath, {overwrite = false})` 经 `_worker('export_markdown', {documentId, targetPath, overwrite})`（只读允许、不在 `_workerWriteOps`）；严格响应校验：`path` 必须非空字符串，`size` 必须非负整数，否则 `FormatException` → `MeowoException('bad_core')`。
- `app/workspace_controller.dart`：`exportMarkdown` 直接转发 `repository.exportMarkdown`。
- `data/export_models.dart`：`notesMarkdownFileName(title, {fallback = 'Untitled'})` 返回 `sanitizeFileTitle(title, fallback: fallback) + '-notes.md'`。
- `features/editor/editor_bars.dart`：`EditorScreenActions.onExportMarkdown`；顶部导出菜单新增 `PopupMenuItem(value: 'markdown', child: Text(l10n.exportMarkdown))`。
- `features/editor/reader_ui.dart`：`ReaderTopChrome` 更多菜单新增 `markdown` 项调用 `actions.onExportMarkdown`；`showReaderSnack`/`readerSearchSnackBottomMarginEstimate`/`ReaderSearchMatchBar`。
- `features/editor/editor_screen.dart`：`_exportMarkdown`（`_runExport` busy 包装）→ `_exportMarkdownImpl`：`_ensureSaved` → 截断文件标题、建议名 `notesMarkdownFileName(title, fallback: l10n.untitled)`、MIME `text/markdown` → `_chooseExportDestination` → 目标存在时 `_confirmOverwriteIfNeeded` → `_runGuarded` 调用 `workspace.exportMarkdown(controller.documentId, destination.filePath, overwrite: destination.exists)` → `commitExportDestination` + SnackBar `l10n.exportMeowoSuccess(destination.userVisiblePath)`；`finally` 未提交则 `discardExportDestination`；只读可导出。`_searchSheetOpen`/`_readerSearchBarVisible`/底部搜索条/`_stepReaderSearchMatch`/`_clearReaderSearch`/`_openSearch` SnackBar 底部边距闭包接线。
- ARB：`app_en.arb`/`app_zh.arb` 各新增 2 键；`l10n/generated/*` 仅由 `flutter gen-l10n` 生成。无其他新错误/提示/对话框文案键。

---

## 2. 审查发现与修复闭环

### 2.1 独立只读 UI 审查（`ses_d6d7febb1ffeBxs7qEQdzRG8Go`）

未发现 P0/P1；P2/P3 由 UI agent 修复并包含在最终 `eac1240`：

- **SnackBar 与持久搜索条重叠**：`showReaderSnack` 增加 `bottomMargin`；`editor_screen.dart` 以 `_readerBottomStackKey` 实测底部栈高度（+ 面板打开时预留搜索条估算高度）与 `textScaler` 计算 SnackBar 底边距，测试典型与 360×800@200% 几何不重叠。
- **书签复制状态未在编辑/删除后复位**：成功 `_editLabel`/`_remove` 后重置 `_copied/_copyFailed`（并控制器切换时重置），补测。
- **读屏重复语义**：已存文本信息图标 `Tooltip(excludeFromSemantics: true)`，仅保留单一显式 `Semantics(label: searchTextOnlyNotice)`，测试确认无重复可见文案/语义。
- **空白书签标签**：`markdown` 生成仅对非空白标签追加 ` — label`，补测；`escapeBookmarksMarkdown` 保留文本标点转义与换行折叠。
- **补充测试**：保存失败导航视口不变、跨笔记页跨页 reveal、滚动模式持久搜索条步进/清除/已存文本、复制状态重置、200% 与横屏布局、模态 sheet 内 SnackBar 后方设计备注保留（与既有 PageTextSheet 一致）。

### 2.2 独立只读原生审查（`ses_d6d7963bdffeYUhwbR6JY9ziBU`）

未发现 P0/P1/P2；P3 由 native agent 修复并包含在最终 `998e4b7`：

- **临时文件清理所有权**：`TempPath` 仅在独占打开成功后武装；写入器失败只清理自身创建的临时文件；预存文件/符号链接/目录碰撞保留且删除不触碰（新增 `ExclusiveTempOpenNeverRemovesPreexistingPaths` 测试）。
- **严格 `body_json`**：SQL NULL 仅表示缺失；非 NULL 必须有效 JSON 对象且 `$.markdown` 为文本，拒绝空字符串/数组/非字符串 markdown/畸形 JSON，返回 `invalid_document_format` 并保留旧目标（新增测试）。
- **严格连续 `page_index`**：要求 SQLite 整数类型、非负、从 0 连续，拒绝文本/实数/负/INT64_MAX 溢出/缺口/重复（新增 `RejectsMalformedPageIndexes`）。
- **文本坐标/空白文本框语义**：x/y 缺失/null 默认 40、非法类型拒绝；纯空白可见文本框跳过输出但仍计入标注计数（新增测试）。
- **请求/目标/边界测试补强**：ABI 非法 UTF-8 请求字段；`overwrite=false` 下目录/符号链接/FIFO 不触碰；书籍源文本 256 KiB UTF-8 边界截断；单数 `page` 与 EPUB 格式元数据。
- 最终原生 `MarkdownExport` 套件 **15 用例**全部通过。

### 2.3 计划偏差

- 初始计划仅含 Dart/UI 搜索闭环 + 书签复制；执行中新增只读原生 `export_markdown`、Dart/UI 菜单与保存流程、第 2 个 ARB 键 `exportMarkdown`。
- 原生传文件拆分为独立 `markdown_export.h/.cpp` 模块与 `markdown_export_test.cpp`（CMake 注册）。
- 审查加强：SnackBar 遮挡修复与实测边距、复制状态重置、信息图标语义去重、清理所有权、严格 JSON/index 校验、目标安全与测试。

---

## 3. 文件变更地图

- 原生（`998e4b7`，7 文件 +1,797/-3）：`packages/meowo_core/native/CMakeLists.txt`、`src/common/util.h`、`src/workspace.h`、`src/workspace.cpp`、新增 `src/markdown_export.h`、`src/markdown_export.cpp`、`tests/markdown_export_test.cpp`。
- Dart/Android/配置/测试（`eac1240`，23 文件 +2,754/-51）：
  - Android 核心库副本：`apps/meowo/android/app/src/main/jniLibs/arm64-v8a/libmeowo_core.so`（11,714,056 B）。
  - 新增 Dart：`apps/meowo/lib/features/editor/bookmarks_markdown.dart`。
  - 修改 Dart：`apps/meowo/lib/app/workspace_controller.dart`、`apps/meowo/lib/data/{export_models.dart,repository.dart}`、`apps/meowo/lib/features/editor/{canvas_view.dart,editor_bars.dart,editor_screen.dart,reader_sheets.dart,reader_ui.dart}`。
  - 版本：`apps/meowo/pubspec.yaml`（`version: 1.0.0-alpha.17+17`）。
  - 本地化：`apps/meowo/lib/l10n/{app_en,app_zh}.arb`（各 +2 键）；`lib/l10n/generated/{app_localizations,app_localizations_en,app_localizations_zh}.dart`（仅 `flutter gen-l10n` 生成）。
  - 测试：新增 `apps/meowo/test/{bookmarks_markdown_test.dart,export_markdown_test.dart,export_markdown_menu_test.dart}`；修改 `apps/meowo/test/{export_scope_test.dart,l10n_test.dart,reader_controller_test.dart,reader_ui_test.dart}`。
- 文档（本轮）：`README.md`、`AGENTS.md`、`docs/agent/{README,architecture,format,protocol,ux,testing,decisions,HANDOFF}.md`、`docs/agent/plans/2026-12-21-alpha17-search-followthrough.md`、本报告；`dist/README.md` 由 main 重写（docs 工作未改 dist）。
- 产物（由 main 构建/更新，不在 docs 编辑范围）：`dist/meowo-1.0.0-alpha.17-linux-x64.tar.gz`、`dist/meowo-1.0.0-alpha.17-android-arm64.apk`、`dist/SHA256SUMS`、`dist/README.md`；旧 Alpha.16 二进制已移除。

---

## 4. 测试与最终验证（2026-12-20，Linux x64 本机）

### 4.1 全量门禁

- `scripts/verify.sh --bench` **exit 0**，日志 `/tmp/opencode/alpha17-verify.log`：
  - Android bridge 静态校验（`python3 scripts/check_android_bridge.py`，既有 staged 清理断言保持）与脚本 `bash -n` 通过；
  - C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **123/123 tests、9 suites**：Workspace **26**、DocumentStore **7**、AssetStore **6**、BookImport **11**、BookExport **11**、MupdfImport **3**、MupdfExport **7**、BookReader **37**、**MarkdownExport 15**；
  - `flutter gen-l10n` 成功（新增 2 键）；`flutter analyze` **No issues found**；
  - Flutter **513/513 All tests passed、31 个测试文件**：新增 `bookmarks_markdown_test.dart`（6）、`export_markdown_test.dart`（2）、`export_markdown_menu_test.dart`（1）；扩展 `export_scope_test.dart`（+ `notesMarkdownFileName` 覆盖，共 15）、`l10n_test.dart`（2 新键）、`reader_controller_test.dart`（48）、`reader_ui_test.dart`（102：搜索面板自动滚动/保存失败内联、持久搜索条各状态/隐藏/清除/已存文本无重复/SnackBar 边距/200% 与横屏/选择条/隐藏 chrome、分页命中定位与静态 Picture、跨笔记页、不可用匹配、只读零写入、书签复制成功/失败/空隐藏/状态重置/200% 横屏）。焦点子集先前计数：reader_ui 102、bookmarks_markdown 6、l10n 2、export_scope 15、export_markdown_test 2、export_markdown_menu_test 1；全量最终以 513/513 为准。

### 4.2 Release 基准（`scripts/verify.sh --bench` / `scripts/bench.sh`，Release，Linux x64）

| 指标（JSON 字段） | 结果 |
|---|---:|
| `add_64mib_asset_ms` | 133.476665 ms |
| `create_500_pages_ms` | 21.004229 ms |
| `extract_64mib_asset_ms` | 25.693109 ms |
| `load_20k_strokes_ms` | 182.169905 ms |
| `load_empty_page_in_500_doc_ms` | 0.299733 ms |
| `open_500_page_doc_ms` | 2.967069 ms |
| `save_20k_strokes_ms` | 508.745772 ms |
| `save_single_element_avg_ms` | 6.0493615200000015 ms |
| `rss_after_500_pages_mib` | 12.08984375 MiB |
| `rss_after_20k_strokes_mib` / `peak_rss_mib` | 144.72265625 MiB |

判读：数值为 Linux x64 本机 Release 基准（峰值 RSS 含 20k 笔迹 JSON 夹具），不替代 Android 真机性能验收；Pixel 3 XL 真机仅验证核心功能与冷启动时间，未做性能/PSS 基准；Alpha.17 未改基准热路径，`export_markdown` 仅按需执行且未纳入基准/压力脚本。

### 4.3 Release 大 PDF 压力（`scripts/stress_large_pdf.sh` exit 0，日志 `/tmp/opencode/alpha17-stress.log`）

| 场景 | 120 MiB 矢量 PDF | 329 MiB PDF（PNG 回退） |
|---|---:|---:|
| `source_bytes` | 125,830,077 | 344,982,461 |
| `import_ms` | 476.145671 | 1298.008133 |
| `render_svg_ms` | 225.186724 | 0 |
| `get_page_ms` | 0.261628 | 0.246529 |
| `export_ms` | 220.151507 | 7.599019 |
| `exported_pages` | 2 | 2 |
| `fallback_pages` | 0 | 2 |
| `output_bytes` | 3,754 | 12,697 |
| `pages` | 2 | 2 |
| `peak_rss_mib` | 14.55859375 | 14.66796875 |
| `svg_bytes` | 7,895 | 0 |
| `vector` | `svg` | `raster` |
| `vector_fallback_reason` | `""` | `large_source_raster` |
| `vector_page_available` | true | false |
| `vector_pages` | 2 | 0 |

### 4.4 构建产物与分发状态（`dist/`，本地构建，未 push/未发布）

- 版本：`1.0.0-alpha.17+17`，core `1.0.0-alpha.17`；旧 Alpha.16 二进制已移除；`dist/SHA256SUMS` 更新且 `sha256sum -c` 通过；`dist/README.md` 由 main 重写为 Alpha.17；二进制由 `.gitignore` 忽略，发布提交只跟踪 README+SHA。
- **Linux**：`dist/meowo-1.0.0-alpha.17-linux-x64.tar.gz`，**42,144,264 B**，SHA256 **`5a24719c8fa5cbce742605e8e81917eeaa78605a0ef83d0f350ca9b37335fd1d`**；构建日志 `/tmp/opencode/alpha17-build-linux.log`（`scripts/build_linux_app.sh` 成功）；顶层 `meowo-1.0.0-alpha.17-linux-x64/bundle/meowo`；解压 `/tmp/opencode/meowo-alpha17-smoke` 后 `timeout 8s bundle/meowo` exit 124（正常超时）无崩溃，日志 `/tmp/opencode/meowo-alpha17-smoke.log` 仅 Impeller OpenGLESSDF 与 GTK cursor theme 提示；非完整人工交互验收。
- **Android**：`dist/meowo-1.0.0-alpha.17-android-arm64.apk`，**32,734,702 B**，SHA256 **`a6e62026ed3beae86d2f5a3dcf5c97b6acb25cc19a2c4b54b785183df7723fdc`**；构建日志 `/tmp/opencode/alpha17-build-android.log`（`ANDROID_HOME=/home/mide/Android/Sdk JAVA_HOME=/usr/local/android-studio/jbr scripts/build_android_apk.sh`）；包名 `app.meowo`，versionCode `17`，versionName `1.0.0-alpha.17`，compileSdk 36 / minSdk 31 / targetSdk 36，仅 `arm64-v8a`；`.so`：`libapp.so` 8,389,512 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,714,056 B；Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`、SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`、MD5 `85c9628a7275923d0f30d6a55b812e63`；`scripts/build_android_apk.sh --verify-only` 通过（静态校验）；未安装运行，debug 签名仅内部测试。

---

## 5. 数据兼容与安全

- **数据格式**：`.meowo`/workspace 仍 schema v2，无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/文档字段/设置键；Alpha.16 工作区可直接打开；`reading.*`/`bookmarks.*`/`editor.recentColors`/`reader.layout` 仅 workspace settings、不在 `.meowo` 快照、只读不写、写失败吞掉、purge 规则不变；Alpha.17 无新设置键。
- **只读与安全**：`export_markdown` 加入只读白名单，只读句柄/只读 worker 回退均可导出；Dart 未加入 `_workerWriteOps`；只读打开文档 + 单次 deferred 读事务；不写资料库/文档/设置/sidecar；SQL 仅投影可见文本与计数，绝不选择笔迹/图片/附件 `data_json`、points、`assets.bytes`/源资产；不调用 MuPDF/OCR/不提取源资产；严格请求字段/路径/ID/JSON/index 校验；目标独占临时文件 + `publish_temp_file`（覆盖仅普通文件、目录/符号链接/FIFO 拒绝且不触碰、预存临时项不删、失败保留旧目标与清理临时文件）；输出确定性 Markdown v1；依赖 SQLite JSON1（Linux 与 Pixel 3 XL Android 15 真机运行期已验证，其它 Android 版本未验证）。
- **只读零写入**：搜索自动滚动/持久搜索条/分页定位/书签复制均不写文档/设置/模型/历史/保存 batch；书签复制仅剪贴板；Markdown 导出只写用户选择目标文件，零资料库写入。UI 保留只读入口与既有禁用规则。
- **不夸大验证**：见 §6。

---

## 6. 已知限制与未验证项

- **验证/产物**：交付时（真机前）Alpha.17 未在 Android 模拟器或真实 Android 设备运行、`dist/` arm64 APK 仅构建+静态校验；**后续 2026-12-20 已在 Pixel 3 XL Android 15 真机安装精确 `dist/` APK 并完成两轮（核心 + exhaustive）E2E 及后续补验（页面标签/排序/收藏/文件夹/回收站/设置；见 §8/真机报告），源码/产物/哈希未改**；x86_64 Android 模拟器未运行 Alpha.17；其它 Android 设备/OEM/版本（含 Android 16/API 36）未验证；Linux 仅 8 秒冒烟（exit 124 无崩溃），未做完整人工交互验收；APK 为 debug 签名内部测试，不能用于商店发布，验证后仍安装并运行于资料库 All 3 文档（`alpha17-labels-test` 位于 `DeviceFolder`，设置恢复跟随系统/中文）并留存测试数据（未清理）；不 push、不发布。
- **只读 Markdown 笔记导出**：仅保存的笔记/可见文本与书籍源页存储 `text_content`；不导出笔迹/图片/附件/书签/阅读进度/设置；不调用 MuPDF/OCR/实时文本提取；固定英文结构标题（`#` 标题、`>` 书籍元数据、`## Page N (Source|Note)`、`Annotations:`、`Source text:`）；正文/文本框 Markdown 原文保留（仅无效 UTF-8 清理），文本框按 `(y,x,id)` 排序、隐藏层排除、锁定可见层包含、纯空白跳过但仍计入标注计数；书籍源页存储文本仅在存在可见标注且非空白时附带（≤256 KiB UTF-8 边界截断、自适应反引号围栏）；空文档仅标题头；损坏 `body_json`/非法 `page_index` 拒绝导出并保留旧目标；每页仅一页正文+当前页可见文本框+源文本内存；依赖 SQLite JSON1（Linux 与 Pixel 3 XL Android 15 真机运行期已验证，其它 Android 版本未验证）；无进度/取消 UI（仅 `_runExport` busy 防重入 + worker，完成后原子发布）；不改变页面来源信息；无书签/页码映射/自定义模板/样式；Pixel 3 XL 真机已验证编辑器/阅读器导出入口、SAF 保存/同名重命名、未批注书籍头/正文保留/标注计数输出与 SQLite JSON1；损坏数据拒绝/大文档内存等边界由自动测试覆盖、未在真机逐项验证。
- **搜索闭环/书签复制**：搜索面板有界（≤200 匹配）；活动行 `ensureVisible` 仅在打开/活动变化/generation 变化时触发，无关通知/手动滚动不干扰；新结果无活动匹配回顶部；持久搜索条仅在书籍阅读模式且面板关闭时显示（面板打开隐藏），状态复用既有本地化；已存文本回退仍无 quads/页内高亮（条内仅信息图标 `reader-search-text-only` + 单语义 + 成功步进 SnackBar，面板内保留既有内联提示/导航 SnackBar）；保存失败/通用错误复用既有提示；SnackBar 底边距按底部栈实测高度/文本缩放提升（典型与 360×800@200% 已测）；模态 sheet 内 SnackBar 位于 sheet 后方与既有 PageTextSheet 设计一致；分页命中定位最小 2.0× 居中 clamp，≥2× 后沿用既有缩放约束（重置 fit 前边缘点击/滑动翻页不可用），无效/空 quads（含已存文本）、笔记页、滚动模式、非阅读模式、清除/失败导航不改视口，静态 Picture 不重录；滚动模式定位不变；清除不写设置/不导航；只读零写入；书签复制仅剪贴板、无文件/设置/文档写入，空列表隐藏按钮，成功/失败状态在成功编辑标签/删除书签后重置；无批量导出/导入/自定义模板/标签排序；360×800@200% 与横屏已测；无新设置键/文档字段。
- **保留历史限制**：Alpha.16 历史资料库片段（仅 catalog `search_text`/ASCII 折叠/字面/跳过标题回显/>8 MiB 行与 >1024 字节查询无片段/每文档 1 条 ≤160 标量/无 OCR/陈旧隐藏）、PDF 页码标签（仅合格未加密矢量 PDF ≤5000 页/≤128 字节/回退数字/畸形树跳过/不失败 reader info/outline/不持久化）、PDF 导出范围（UI 快照选择/计数/零计数禁用/custom 可用/静态无文本层不变）；Alpha.15 滚动单页文本选择（跨页选择与手柄自动滚动延后/选择仅 live overlay/只读零写入）、连续滚动限制、文本框显式适应、`meowo-open`/Android staged 7 天清理（Android Kotlin 运行期未验证）；Alpha.14 富 Markdown 展示层与连续滚动限制；Alpha.13 已存文本搜索回退/笔刷预设与最近颜色/异步附件限制；Alpha.12 形状/样式/多选/背景限制；Alpha.11 阅读工作台/无 OCR/结构化阅读仅未加密矢量 PDF 限制；Android 清理 Kotlin 未运行期验证；`extract_asset` 同步 API 保留；Windows 未实现；无覆盖率/fuzz/独立安全审计/完整 TalkBack/键盘审计；未包含完整 AGPL-3.0 文本与最终依赖许可证包。

---

## 7. 提交链与后续

- **提交链（本地，未 push）**：`f1f1f4c`（Alpha.16 release）← `998e4b7`（core：只读 Markdown 导出 + 版本）← `eac1240`（app：搜索闭环/书签复制/Markdown 导出接线）← docs/release 元数据随后分支 HEAD 本地提交（`dist/README.md`、`dist/SHA256SUMS` 由 main 更新；docs 同步由文档提交记录）。
- **历史记录**：Alpha.16/Alpha.15/Alpha.14/Alpha.13/Alpha.12/Alpha.11/Alpha.10 报告/计划与历史数字保持原样并标记历史，不覆盖 Alpha.17。
- **后续建议**：Pixel 3 XL Android 15 两轮（核心 + exhaustive）真机 E2E 及后续补验（页面标签/排序/收藏/文件夹/回收站/设置）已完成（§8）；其余 Android 设备/OEM/版本（含 Android 16/API 36）与真机未覆盖项仍按 `docs/agent/testing.md` §4/§7 验收（云盘/其它 SAF provider/系统分享/其它 viewer、PDF 重名报告/取消、多页范围 custom/annotated/notes/bookmarked 子集提交、PDF 自定义页码标签非受控/畸形边界、书签复制失败路径、滚动选择反向/多行/手柄、附件未引用删除/竞态、资料库其它排序模式（最近创建/标题 A–Z）、文件夹重命名/删除、永久删除/清空回收站 purge、设置重启持久化及其它 locale/theme 组合、剪贴板原始内容独立读回、压感主动笔/悬停/完整掌拒、长时稳定性/PSS/发热、Android 7 天 Kotlin 清理与原生 `meowo-open` 清理运行期）；可选增强（Markdown 模板/选项/进度取消/书签或样式导出、搜索体验增强、滚动跨页选择等）需另行评估 schema/协议/安全影响；不新开会话/模拟器、不 push、不发布。

---

## 8. 真实设备补验（2026-12-20，后续；两轮 + 补验）

- 设备/构建：Google Pixel 3 XL（Android 15 / API 35，arm64-v8a，1440×2960 @ 560 dpi）；精确 `dist/meowo-1.0.0-alpha.17-android-arm64.apk`（32,734,702 B，SHA256 `a6e62026ed3beae86d2f5a3dcf5c97b6acb25cc19a2c4b54b785183df7723fdc`）通过 `adb install -r` Success；首次冷启动 1397 ms、force-stop 冷启动（PID 7792）375 ms；`app.meowo` logcat 无 FATAL/ANR/SIGSEGV/E/flutter/FileUriExposed；仅一条无关系统 GMS（PID 3048）`SecurityException`/GoogleCertificatesRslt 日志；不记录设备序列号。最终字体 1.0/竖屏/自动旋转恢复，电池约 7% USB（屏幕可能休眠），应用仍安装/运行于资料库 All 3 文档（`alpha17-labels-test` 位于 `DeviceFolder`、`alpha17-device-test` 5 页进度第 4/5、`device-notes`），设置恢复 Theme 跟随系统/Language 跟随系统（中文界面），未清理/清数据。
- 证据（本地 `/tmp/opencode/meowo-device/`，不提交）：`shots/01..29.png` + `29-library-search-snippet.xml`、`30..74.png`、`75-page-labels-reader.png`、`76-page-label-ch5.png`、`77-library-sort-opened.png`、`78-final-library-3docs.png`、`79-library-favorites.png`、`80-settings-dark.png`；受控标签 fixture `labels-test.pdf`；`alpha17-device-test-notes.md`（48 B）、`device-notes-notes.md`（223 B）、`device-notes-annotated.md`（294 B）、`device-notes-annotated-20261220.pdf`（106,943 B）、`alpha17-device-test-annotated-20261220.pdf`（18,818 B）、`alpha17-device-test-page-2.png`（10,826 B）、`alpha17-device-test.meowo`（98,304 B）；`logcat-after-cold-relaunch.log`。
- 第一轮实测通过：SAF 导入 3 页受控 PDF → 阅读模式 `第 1 / 3 页`/chrome 开关/目录 Chapter One 跳转/页 2 加书签；搜索 `Quantum` 3 处匹配 → 点结果页 2 自动 ≥2× 居中高亮 + 持久条 `第 2 / 3 个`、下一处/上一处/清除；连续滚动上滑到 3/3（下一页禁用）、选择文本点词预览/复制（`已复制`）/取消；书签 sheet `复制为 Markdown` → `已复制`；未批注 PDF `导出 Markdown 笔记` 48 B 精确 `# alpha17-device-test\n\n> Source: PDF · 3 pages\n`（Android SQLite JSON1 通过）、富 Markdown `device-notes.md` 渲染与 `device-notes-notes.md` 223 B 正文原文保留、加笔迹导出 `device-notes-notes (1).md` 294 B 追加 `Annotations: 1 stroke(s), 0 text box(es), 0 image(s), 0 attachment(s)`；手指笔迹 + 形状矩形 + 撤销两次/重做一次；force-stop 冷启动后 2 文档/笔迹存在/矩形按撤销状态不存在/`继续阅读: 第 3 / 3 页` 持久化；附件 `device-attachment.txt` 23 B 使用中/删除禁用，经 Android 15 chooser 由外部 HTMLViewer 打开；1 页 PDF 导出 SAF `device-notes-annotated-20261220.pdf` 106,943 B（1 页 A4 PDF 1.7 未加密、`pdftotext` 无文本）；资料库搜索 `Quantum` 过滤并显示 `匹配上下文：...` 片段语义（Alpha.16 历史能力真机回归）。
- 第二轮 exhaustive：内/外部链接（内部跳第 2/3 页保留书签；外部弹应用内安全弹窗不自动打开浏览器，复制变 `已复制`）；书签编辑 `ReadingStart`/复制/移除后空态且复制按钮隐藏；6-chip PDF 范围对话框（全部 3 页/当前页 2/自定义范围可用，零计数有标注/笔记/已加书签禁用）选 Current 导出 `alpha17-device-test-annotated-20261220.pdf` 18,818 B（1 页 300×400 pts 未加密，`已导出页面：2`）；PNG `alpha17-device-test-page-2.png` 10,826 B（600×800 RGBA 非空）；`.meowo` `alpha17-device-test.meowo` 98,304 B SQLite v2（app id 1296387927，24 pages）；页面导航器非法输入本地化错误、跳 3/3、笔记/批注过滤、插入方格笔记页、背景改点阵持久化、复制/删除确认、原始 motion events 拖拽重排 5/5→4/5；矩形/荧光笔/红笔/颜色预设（1.5/2.5/5.0 pt + 8 色）+ 最近颜色/压感曲线设置对话框（手指）/橡皮擦除与撤销；文本框 `Device **Text** Box` 30pt/行高 2.0/蓝居中/适应文本框；页面正文 `Page **body** note` 24pt 绿居中；200% 字体+横屏/竖屏库/编辑器/阅读器/搜索/页面导航器回归（事后恢复字体/旋转）；次要观察（未修复）：200% 竖屏资料库双文档标签时最右标签关闭按钮被右缘裁切约 8 px（横屏正常），正文样式颜色对话框自定义当前色块 content-desc 为 `笔迹颜色`。
- 后续补验：受控 2 页 `/PageLabels` fixture（`/Nums [0 << /S /r >> 1 << /S /D /St 5 /P (Ch.) >>]`）推 `/sdcard/Download/alpha17-labels-test.pdf` SAF 导入，阅读器底栏立即 `第 i / 2 页`，下一页 `第 Ch.5 / 2 页`（截图 75/76；无崩溃/E/flutter；仅受控 fixture，其它复杂/畸形/重复/超长边界仅自动测试）；资料库 3 文档排序菜单 `最近修改`/`最近打开`/`最近创建`/`标题 A–Z`，选 `最近打开` 顺序 `alpha17-labels-test`、`alpha17-device-test`、`device-notes`（截图 77），恢复默认 `最近修改` 显示 3 文档（截图 78）；卡片菜单 `打开`/`导出 .meowo 副本`/`重命名`/`收藏`/`移动到文件夹`/`移到回收站`，收藏 `alpha17-labels-test` 后 Favorites chip `收藏 · 1 个文档`（截图 79）；文件夹 sheet 列出 `全部`/`收藏`/`回收站` + 文件夹列表/`新建文件夹`，创建 `DeviceFolder`（计数 `还可输入 80 个字符`），`移动到文件夹` 列出 `未分类`/`DeviceFolder`，移入后 folder chip `DeviceFolder · 1 个文档`；移入回收站确认 `移到回收站`/`将 1 个文档移到回收站。`（取消/确定）后 folder 变 0，Trash chip `回收站 · 1 个文档`/头部 `清空回收站`/卡片菜单 `恢复`/`永久删除`，恢复后空态 `回收站是空的` 且 All 3 文档；设置对话框 `设置`（语言 `跟随系统`/`简体中文`/`English`、主题 `跟随系统`/`浅色`/`深色`、位置 `/data/user/0/app.meowo/files/library`、`版本 · 1.0.0-alpha.17`），切 English 立即英文标签、切 Dark 即时深色（截图 80），恢复跟随系统后回中文界面；文件夹重命名/删除、永久删除/清空回收站 purge、重启后语言/主题持久化未测。
- 真机未覆盖项/限制：仅此单设备/系统，其它 OEM/Android 16/API 36/平板未验证；x86_64 Android 模拟器未运行 Alpha.17；无主动触控笔（压感/侧键/悬停未测）、完整掌拒未测（压感曲线设置对话框 UI 已用手指验证）；PDF 自定义页码标签仅受控 fixture，非受控/畸形边界仅自动测试；云盘/其它 SAF provider/系统分享/其它 viewer（仅 chooser→HTMLViewer）、PDF 重复名报告/取消、多页范围 custom/annotated/notes/bookmarked 子集提交、书签复制失败路径、滚动选择反向/多行/手柄、附件未引用删除/竞态、资料库其它排序模式（最近创建/标题 A–Z）、文件夹重命名/删除、永久删除/清空回收站 purge、设置重启持久化及其它 locale/theme 组合、系统剪贴板原始内容独立读回（书签复制/滚动复制/外链复制仅 UI 反馈）、长时稳定性/性能 PSS/发热、Android 7 天清理 Kotlin 与原生 `meowo-open` 清理运行期未验证；两条次要观察（200% 竖屏多标签关闭按钮裁切、正文自定义色块 a11y 命名）未修复。验证后应用/测试数据仍留存设备（All 3 文档/`alpha17-labels-test` 位于 `DeviceFolder`/书 5 页/标签 PDF/输出，设置恢复跟随系统/中文，未卸载/清数据），源码/产物/`dist` 哈希未改，未 push/发布。
