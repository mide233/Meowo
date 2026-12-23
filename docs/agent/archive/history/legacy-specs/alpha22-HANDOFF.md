# HANDOFF · Alpha.18 全量审计、重构与专业笔迹/阅读体验升级（交付/接手入口）

- 更新日期：2026-12-20
- 分支：`dev-agent`（基线 Alpha.17 `c3c9a3b`；本地提交，未 push、未发布）
- 当前版本：**`1.0.0-alpha.18+18`**（核心 `1.0.0-alpha.18`）
- Alpha.18 代码提交：`ab543c7`（原生核心修复 + 零拷贝 BLOB PDF 流）、`102d09c`（生命周期 `flushSync` + Android SAF `MeowoApplication` 加固 + 编辑器正确性与 Alpha.17 真机两条观察修复）、`8c053a4`（大文件模块化拆分 + 120Hz `_CanvasLiveInk`）、`ebbc912`（零结珠贝塞尔荧光笔、解析交点/扫描胶囊橡皮、QuickShape、触控笔/多指手势、PDF 长按一键高亮/摘录、目录筛选、返回栈、进度条速览、快捷选色圆点、Markdown 格式条）；docs/release 为 HEAD 本地提交。
- Alpha.18 验证状态：**Delivered / Verified**。`scripts/verify.sh --bench` exit 0（Android bridge 静态校验通过、C++23 Debug 零告警、CTest **1/1**、GTest **126/126、9 套件**、`flutter gen-l10n` 新增 11 键、`flutter analyze` **No issues found**、Flutter **532/532、33 文件**）；Release 基准（`save_single_element_avg_ms` 5.22 ms、峰值 RSS 139.42 MiB）与大 PDF 压力（120 MiB SVG 195.29 ms / 0 临时文件 / 13.51 MiB 峰值 RSS）exit 0；`dist/` 已更新为 `meowo-1.0.0-alpha.18-android-arm64.apk`（32,915,830 B）与 `meowo-1.0.0-alpha.18-linux-x64.tar.gz`（41,978,824 B）且 `SHA256SUMS` 与 `--verify-only` 通过；Linux 8 秒 `xvfb-run` 冒烟 `exit 124` 无崩溃；已在真实 **Google Pixel 3 XL（Android 15 / API 35，arm64-v8a）** 安装精确 `dist/` APK 完成端到端验证且 logcat 零 FATAL/ANR/E/flutter。详见 `docs/agent/reports/2026-12-20-alpha18-audit-refactor-upgrade.md`。
- **下一阶段路线图（D-054，待启动 Alpha.19）**：见 `docs/agent/plans/2026-12-20-alpha19-plus-master-roadmap.md`（Alpha.19 多笔型/旋转/Zoom Window + 容器 Android 平板 AVD → Alpha.20 Schema v3 无损迁移 + 滚动批注/保留文本层 PDF 导出/重排 EPUB/页边距留白 → Alpha.21 分屏/原位 Markdown/LaTeX/表格/模板 → Alpha.22 Windows + Windows Ink 三端矩阵；主包 `< 50 MB`）。

---

## 以下为 Alpha.17 历史交接详情（保留参考）

- 历史日期：2026-12-20
- 分支：`dev-agent`（已合并 `feat/alpha11-reading-studio`；基线 Alpha.16 `f1f1f4c`；本地提交，未 push、未发布）
- 工作目录：`/home/mide/local_playground/Meowo`
- 当前版本：**`1.0.0-alpha.17+17`**（核心 `1.0.0-alpha.17`）
- 代码提交：`998e4b7`（core：`feat(core): add read-only Markdown notes export and bump core to Alpha.17`，7 文件 +1,797/-3）、`eac1240`（app：`feat(app): complete Alpha.17 search follow-through and Markdown export`，23 文件 +2,754/-51，新建 `bookmarks_markdown.dart`、`bookmarks_markdown_test.dart`、`export_markdown_test.dart`、`export_markdown_menu_test.dart`）；docs/release 为随后分支 HEAD 本地提交（未 push、不发布）
- 交付状态：**Alpha.17 Delivered / Verified**。`scripts/verify.sh --bench` exit 0（日志 `/tmp/opencode/alpha17-verify.log`）：Android bridge 静态校验与脚本 `bash -n` 通过（既有 staged 清理静态断言保持）；C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **123/123（9 套件）**（Workspace 26、DocumentStore 7、AssetStore 6、BookImport 11、BookExport 11、MupdfImport 3、MupdfExport 7、BookReader 37、MarkdownExport 15）；`flutter gen-l10n`（新增 2 键）；`flutter analyze` **No issues found**；Flutter **513/513 All tests passed（31 个测试文件）**；Release 基准与压力复测 exit 0；Linux/Android release 构建成功，Android APK `--verify-only` 静态校验通过；`dist/` 已覆盖为 Alpha.17（旧 Alpha.16 二进制已移除，`SHA256SUMS` 更新且 `sha256sum -c` 通过，`dist/README.md` 由 main 重写；二进制被 `.gitignore` 忽略，发布提交只跟踪 `dist/README.md` 与 `dist/SHA256SUMS`）。
- **Alpha.17 已在 Google Pixel 3 XL（Android 15 / API 35，arm64-v8a）真实设备安装精确 `dist/` APK 并完成两轮（核心 + exhaustive）真机 E2E 验证及后续补验**（第一轮：搜索闭环/持久条/分页定位/连续滚动选择/书签复制/`export_markdown` 与 Android SQLite JSON1 运行期/富 Markdown/手指笔迹矩形形状撤销重做与冷启动持久化/附件 FileProvider/1 页 PDF 导出/历史资料库片段；第二轮：内/外部链接安全弹窗与复制、书签编辑/移除/空态、6-chip PDF 范围 UI/Current 页导出 18,818 B、PNG 10,826 B、`.meowo` 98,304 B、页面导航器跳转/过滤/插入笔记页/背景改点阵/复制/删除确认/笔记页拖拽重排、矩形/荧光笔/颜色预设/最近颜色/压感曲线设置对话框/橡皮擦除与撤销、文本框/正文/样式/适应文本框、200% 字体+横屏/竖屏人工回归；后续补验：受控 2 页 `/PageLabels` PDF `i`→`Ch.5`、Recently opened 3 文档排序与默认最近修改恢复、收藏 `alpha17-labels-test` 后 Favorites `收藏 · 1 个文档`、新建 `DeviceFolder`/移动文档与回收站移入/恢复（folder chip 0→1、Trash `1 个文档`/空态、All 3 文档）、设置 English/Dark 即时切换并恢复跟随系统中文界面；证据本地 `/tmp/opencode/meowo-device/`，`shots/01..80.png`，详见 `docs/agent/reports/2026-12-20-alpha17-real-device-verification.md` §2.1/§4）；**x86_64 Android 模拟器未运行 Alpha.17**；其它品牌/OEM/Android 版本（含 Android 16/API 36）未验证；真机未覆盖/限制项与两条次要观察见真机报告 §4；Android 7 天清理 Kotlin 仍仅静态断言 + Dart 测试、未运行期验证；Linux 仅 8 秒冒烟（exit 124 正常超时无崩溃），非完整人工交互验收。Alpha.16/Alpha.15/Alpha.14/Alpha.13/Alpha.12 历史均未在 Android 模拟器或真实设备运行；Alpha.11 x86_64 审计模拟器 E2E（`testing.md` §5.4）仅为历史证据，不覆盖 Alpha.17。不 push、不发布；本轮未创建会话/模拟器。

---

## 1. 接手前必读

1. `AGENTS.md`（规则、架构速记、测试约定、限制）
2. `README.md`（当前 Alpha.17 最终状态、功能、命令与限制）
3. `docs/agent/README.md`（文档索引/当前状态）
4. `docs/agent/plans/2026-12-21-alpha17-search-followthrough.md`（冻结契约 + 最终执行/偏差与审查修复记录）
5. `docs/agent/reports/2026-12-20-alpha17-search-followthrough.md`（Alpha.17 交付报告：内容、API/契约、最终验证/基准/压力/产物、审查修复、偏差与限制）与 `docs/agent/reports/2026-12-20-alpha17-real-device-verification.md`（Pixel 3 XL Android 15 真机验证报告与未覆盖项）
6. 本文件（契约、文件地图、最终验证/产物、后续事项）
7. `docs/agent/architecture.md`、`format.md`、`protocol.md`、`ux.md`、`testing.md`、`decisions.md`（D-051；D-050/D-049 已历史/取代）
8. 历史参考：`docs/agent/reports/2026-12-21-alpha16-library-labels-export.md`、`2026-12-20-alpha15-scroll-polish.md`、`2026-12-20-alpha14-rich-reader.md`、`2026-12-20-alpha13-search-polish.md`、`2026-12-20-alpha12-study-pro.md`、`2026-12-19-alpha11-reading-studio.md`（均历史，不是当前状态）

---

## 2. Alpha.17 交付契约与实现摘要

### 2.1 目标与约束

在保持 **schema v2 严格不变**（无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/文档字段/设置键）与 **无新增 C ABI 函数/错误码/worker 方法** 的前提下，交付搜索闭环、书签复制与只读 Markdown 笔记导出；原生仅新增**加性只读 op `export_markdown`**（加入 `kAllowedWhenReadOnly`，未加入 Dart `_workerWriteOps`）并升级核心版本字符串为 `1.0.0-alpha.17`：
1. **BookSearchSheet 活动行自动滚动**：结果区改为有界 `SingleChildScrollView`+`Column`（≤200 匹配），每行稳定 `GlobalKey`；打开有有效活动索引、活动索引变化、`searchNavigationGeneration` 变化（同索引重选）后 post-frame `Scrollable.ensureVisible(alignment:0.5, duration:zero)`；记录 `(result identity, activeIndex, navigationGeneration)`，仅在 mounted/未释放/控制器一致/索引有效时执行；新结果无活动匹配跳回顶部，无关通知/手动滚动不干扰；保存失败内联错误与已存文本提示逻辑保持。
2. **阅读器持久搜索条 `ReaderSearchMatchBar`**：key `reader-search-bar`，`Material` + `SafeArea(top:false)` 最小高 44，状态文本 `maxLines:2` 省略，复用 `searchMatchPosition`/`searchMatchCountText`/`searchLoading`/`errorCodeText`/`searchNoResults`；`reader-search-prev`/`reader-search-next` 在 loading/error/无匹配禁用、`reader-search-clear` 始终可用、44 px；放在 `TextSelectionBar` 之后并在与 `ReaderBottomChrome` 共享的 `_chromeVisibility` 包装内（隐藏时 `ExcludeFocus`/`ExcludeSemantics`/`IgnorePointer`/透明度 0）；`_searchSheetOpen` 在打开搜索面板前 true、finally/控制器切换 false，面板打开时隐藏搜索条；显示条件为书籍 `readerMode`、面板关闭且 `status!=idle || query` 非空；已存文本回退只显示信息图标 `reader-search-text-only`（`Tooltip(excludeFromSemantics:true)` + 单一显式 `Semantics(label: searchTextOnlyNotice)`，无重复可见文案），成功步进用 `showReaderSnack` 显示既有 SnackBar；保存失败导航走 `_notifySaveFailure()`、非保存失败显示 `errorGeneric`；清除清空搜索并请求阅读表面焦点、不写设置/不导航；只读零写入；`showReaderSnack(bottomMargin:)`/`readerSearchSnackBottomMarginEstimate` 按底部栈实测高度/文本缩放提升 SnackBar 边距避免与搜索条+底栏重叠（含面板打开时预留搜索条高度）。
3. **分页画布搜索命中缩放定位**：`CanvasViewState` 新增 `kPagedSearchRevealMinZoom=2.0` 与 `revealPagePoint(pagePoint,{minZoom})`；有限/正尺寸守卫、目标 zoom `max(_zoom,minZoom)` clamp、以命中点居中并 `_clampPagedOffset`，仅更新 `_zoom/_lastScale/_offset/_needsFit/_fittedPageId` + setState + `_scheduleZoomPublish`，**绝不重建静态 Picture**；观察 `searchNavigationGeneration`，post-frame 复核 mounted/控制器/页面 id/generation/active 索引/书籍 `readerMode`/`ReaderLayout.paged`/源页匹配/`readerSearchMatchPagePoint(match)` 有限后调用；无效/空 quads（含已存文本）、笔记页、滚动模式、非阅读模式、清除搜索、保存失败导航不改变视口；跨笔记页已测；命中定位到 ≥2× 后保留既有缩放副作用（重置 fit 前边缘点击/滑动翻页不可用）；滚动模式既有 25% 阅读线定位不变。
4. **书签“复制为 Markdown”**：新纯 Dart `bookmarks_markdown.dart` 生成 `# <escaped title> — <escaped heading>`、空行、`- <escaped pageToken> · <escaped kindLabel>[ — <escaped label>]`；按文档页索引升序稳定排序、跳过孤儿、重复页 ID 保留首次、空列表返回 `''`、空白标题回退 `untitled`、空白标签省略后缀；CR/LF/CRLF/U+2028/U+2029 折叠空格并反斜杠转义 Markdown 标点 `` \`*_{}[]()#+-.!|>~< ``；`\n` 连接无尾换行。`BookmarksSheet` 底部 `SafeArea` 按钮 key `bookmarks-copy-markdown`（生成内容空时隐藏），文案 `_copied ? copied : copyBookmarksMarkdown`，失败内联 `bookmarks-copy-error`（`copyFailed`），成功同时 `showReaderSnack(copied)`（模态 sheet 后方 SnackBar 与既有 PageTextSheet 设计一致，按钮文案为可见状态）；成功编辑标签/删除书签后重置 `_copied/_copyFailed`；仅剪贴板、无文档/设置/文件写入，只读可用；360×800@200% 与横屏布局已测。
5. **只读原生 Markdown 笔记导出 `export_markdown`**：请求 `{documentId,targetPath,overwrite?}` → 响应 `{path,size}`（`path` 精确等于请求 `targetPath`，`size` 为写入字节数）；加入 `kAllowedWhenReadOnly`、未加入 Dart `_workerWriteOps`；严格请求（仅 `op/documentId/targetPath/overwrite`，未知字段/缺失/错误类型/NUL/非法 UTF-8/空或非法 ID → `bad_request`），缺失文档 `document_not_found`；`open_document_db(path,true)` 只读打开 + 单次 deferred read transaction；不写工作区/文档/设置、不建 sidecar、不调用 MuPDF/OCR、不提取源资产；复用 `validate_export_target` + `publish_temp_file`（父目录缺失 `target_directory_missing`；已存在且 `overwrite=false` 或目录/符号链接/FIFO 任意 overwrite → `target_exists` 且不触碰；`overwrite=true` 仅替换普通文件；失败保留旧目标；临时文件 `O_CREAT|O_EXCL|O_NOFOLLOW` 独占创建，仅成功打开后武装 `TempPath` 清理，写入器失败仅清自身创建的临时文件，成功 fsync+close 后由 workspace 接管并原子发布）；错误复用既有 `bad_request`/`document_not_found`/`target_directory_missing`/`target_exists`/`storage_export_failed`/`invalid_document_format` 等，无新错误码。
6. **Markdown v1 输出**：确定性输出 `# <sanitized title>`（折叠空白/控制/U+2028/U+2029，fallback `Untitled`）；书籍可选 `> Author:`/`> Original title:`/`> Source: PDF|EPUB · N page(s)`（单数 `page`）；按连续 `page_index` 0..N-1 排序，仅输出 `!blank(body) || visibleBoxes非空 || visibleCounts.total>0` 的页 `## Page {index+1}`（书籍附 ` (Source)`/` (Note)`）；正文原始 Markdown 原样输出（仅无效 UTF-8 清理）；可见层文本框按 `(y,x,id)` 排序（隐藏层排除、锁定可见层包含、纯空白跳过但仍计入标注计数），`data_json` 的 x/y 缺失/null 默认 40、非数字/非有限拒绝；`Annotations: n stroke(s), n text box(es), n image(s), n attachment(s)` 仅可见总数 >0（含高亮与形状）；书籍源页仅在有可见标注且存储 `text_content` 非空白时输出 `Source text:` + 自适应反引号围栏（`max(3, 最长反引号 run+1)`，UTF-8/256 KiB 边界截断）；空文档仅标题头；不输出书签/设置/进度/笔迹/图片/附件。SQL 只投影可见层计数、正文、可见 `text` 元素 `data_json`、源页 `text_content`（绝不选择 stroke/image/attachment `data_json`、points 或 BLOB）；严格 `body_json`（SQL NULL 仅缺失；非 NULL 必须 `json_valid=1`/对象/`$.markdown` 文本，否则 `invalid_document_format`）与连续整数 `page_index`（`typeof(integer)`、≥0、0..N-1 无缺/重/溢出，拒绝文本/实数/负/INT64_MAX/缺口/重复，否则 `invalid_document_format`）；每页内存仅一页正文 + 当前页可见文本框向量 +（书籍源页）存储文本；依赖 SQLite JSON1（Linux 与 Pixel 3 XL Android 15 真机运行期已验证；其它 Android 版本未验证）。
7. **Dart/UI 导出接线**：`MeowoRepository.exportMarkdown` 经 `_worker('export_markdown')`（只读允许，不在 `_workerWriteOps`）并严格校验响应（缺失/空 `path` 或非整数/负 `size` → `bad_core`）；`WorkspaceController.exportMarkdown` 转发；`export_models.dart` 新增 `notesMarkdownFileName`（`<sanitized title>-notes.md`，fallback `untitled`）；编辑器顶栏导出菜单与阅读器 More 菜单新增 `exportMarkdown`；`_exportMarkdownImpl` 复用 `_ensureSaved`/flush、系统保存位置（MIME `text/markdown`）、覆盖确认、提交/丢弃导出目标、成功 SnackBar 复用 `exportMeowoSuccess(userVisiblePath)`、失败走既有 `_runGuarded`；`_runExport` busy 防重入、worker 执行、完成后原子发布；只读可导出且零资料库写入。
8. **ARB**：仅新增 2 键 en/zh 同步并由 `flutter gen-l10n` 生成：`copyBookmarksMarkdown`（`Copy as Markdown`/`复制为 Markdown`）、`exportMarkdown`（`Export notes as Markdown`/`导出 Markdown 笔记`）；其余复用既有键。

### 2.2 原生实现（`998e4b7`）

- `packages/meowo_core/native/src/markdown_export.h/.cpp`：`write_markdown_notes_export(document_path,temp_target)`；`MarkdownStream` 独占创建临时文件、1 MiB 分块写入、块间空行、末尾保证换行、fsync+close；`TempPath` 仅在独占打开成功后武装；只读打开文档 + `BEGIN` 单次快照；标题/元数据单行化；页面严格 `typeof(page_index)` 与连续 0..N-1 校验；`body_json` 严格 SQL JSON1 校验；可见层计数（`l.visible=1` group kind）与可见文本元素投影；纯空白文本框过滤但计数；文本坐标默认 40 与非法类型拒绝；按 `(y,x,id)` 排序；书籍元数据与源页存储文本围栏（256 KiB UTF-8 截断）；错误复用既有 `invalid_document_format`/`storage_export_failed` 等。
- `workspace.cpp`：`kAllowedWhenReadOnly` 加入 `"export_markdown"`；invoke 分发 `Workspace::export_markdown`；严格请求字段/ID/路径/overwrite；`path_entry_exists(source)` 缺失 → `document_not_found`；`validate_export_target`；调用 writer 写 `target.tmp-<id>`；写成功后 `TempPath cleanup(temp)` 接管并 `publish_temp_file`（`kExists` → `target_exists`、`kFailed` → `storage_export_failed`，均清理临时文件且保留旧目标）；成功后释放 cleanup 返回 `{path,size}`。
- `workspace.h` 声明、`CMakeLists.txt` 加入源文件与测试、`common/util.h` `kCoreVersion = "1.0.0-alpha.17"`；`tests/markdown_export_test.cpp` **15 用例**（`MarkdownExport` 套件）。

### 2.3 Dart/UI 实现（`eac1240`）

- `reader_sheets.dart`：`BookSearchSheet` `_matchRowKeys`/`_maybeScheduleSearchScroll`/`_applySearchScroll` 使用有界 `SingleChildScrollView`+`Column`，保存 `_handledScrollResult/_handledScrollActive/_handledScrollGeneration`，post-frame 复核 mounted/`_disposed`/控制器身份；`_openMatch` 等保存失败内联错误保留。`BookmarksSheet` 引入 `bookmarks_markdown.dart`，`_markdownFor` 实时生成，`_copied/_copyFailed/_copying`，底部 `SafeArea` 操作区/内联 `bookmarks-copy-error`/`bookmarks-copy-markdown`，`_copyMarkdown` 使用 `copyTextToClipboard`，成功/失败 `setState` + 成功 `showReaderSnack`；控制器切换、成功标签编辑/删除重置复制状态；只读可复制。
- `reader_ui.dart`：`ReaderSearchMatchBar`、`readerSearchSnackBottomMarginEstimate`、`showReaderSnack(bottomMargin:)`；More 菜单新增 `markdown` 项（`exportMarkdown`）。
- `canvas_view.dart`：`kPagedSearchRevealMinZoom`、`revealPagePoint`、`_onControllerChanged`/`_runPendingSearchReveal` 观察 `searchNavigationGeneration` 并 post-frame 复核全部条件；仅更新变换并发布缩放，不触碰静态 Picture。
- `editor_screen.dart`：`_readerSearchBarVisible`、`_readerSearchSnackBottomMargin`/`_readerBottomStackKey`、`_stepReaderSearchMatch`、`_clearReaderSearch`、`_searchSheetOpen` 处理、底部栈与 `ReaderSearchMatchBar` 接线、`SearchSheet` 传入 `storedTextSnackBottomMargin`；`_exportMarkdown`/`_exportMarkdownImpl`、`notesMarkdownFileName`、顶部导出菜单回调；`_runGuarded`/`commitExportDestination`/`discardExportDestination` 复用。
- `editor_bars.dart`：`EditorScreenActions.onExportMarkdown`，顶部导出菜单 `PopupMenuItem(value:'markdown', child: Text(l10n.exportMarkdown))`。
- `repository.dart`/`workspace_controller.dart`/`export_models.dart`：`exportMarkdown` worker/严格响应解析/转发/`notesMarkdownFileName`。
- `l10n`：`app_en.arb`/`app_zh.arb` 各新增 2 键，generated 仅由 `flutter gen-l10n` 生成。
- 版本/原生库副本：`apps/meowo/pubspec.yaml` `1.0.0-alpha.17+17`；`apps/meowo/android/app/src/main/jniLibs/arm64-v8a/libmeowo_core.so` 11,714,056 B。
- 测试：新增 `bookmarks_markdown_test.dart`（6）、`export_markdown_test.dart`（2）、`export_markdown_menu_test.dart`（1）；扩展 `export_scope_test.dart`（+1 `notesMarkdownFileName`）、`l10n_test.dart`（2 新键）、`reader_controller_test.dart`（Alpha.17 覆盖）、`reader_ui_test.dart`（102 用例，新增搜索面板自动滚动/步进保存失败、持久搜索条状态/隐藏/清除/已存文本无重复/保存失败与通用错误/200% 与横屏/选择条与隐藏 chrome、分页命中定位/静态 Picture 不重录/跨笔记页/不可用匹配、只读零写入、书签复制成功/失败/空隐藏/状态重置/200% 横屏、SnackBar 边距等）。

### 2.4 审查闭环与偏差

- 独立只读 UI 审查（`ses_d6d7febb1ffeBxs7qEQdzRG8Go`）无 P0/P1；P2/P3 由 UI agent 修复并补测：SnackBar 与持久搜索条重叠（按底部栈实测高度提升边距 + 几何测试）、书签复制状态在编辑/删除后重置（+ 测试）、`Tooltip(excludeFromSemantics:true)` 防止与显式 `Semantics` 重复读屏、纯空白书签标签省略后缀；补充保存失败导航视口不变、跨笔记页跨页定位、滚动模式持久搜索条、复制状态重置、200%+横屏布局测试。模态 sheet 内 SnackBar 位于 sheet 后方与既有 PageTextSheet 一致，保留并记录为设计说明。
- 独立原生审查（`ses_d6d7963bdffeYUhwbR6JY9ziBU`）无 P0/P1/P2；P3 由 native agent 修复并补测：临时文件清理所有权仅覆盖自身创建的临时文件（预存文件/符号链接/目录冲突保留）、严格 `body_json` 空/数组/非字符串/畸形拒绝并保留旧目标、严格连续整数 `page_index` 拒绝 INT64_MAX/缺口/重复、内存/空白文本框语义测试、非法 UTF-8 请求字段、`overwrite=false` 目录/符号链接/FIFO、256 KiB UTF-8 边界、单数/EPUB 元数据、x/y 默认与非法类型；最终原生 `MarkdownExport` 15 用例。
- 相对初始计划偏差：初始计划为 Dart/UI only 搜索闭环 + 书签复制（仅 1 个 ARB 键），执行中新增了只读原生 `export_markdown`（Markdown 笔记导出，第 2 个 ARB 键 `exportMarkdown`）；最终 GTest 123/9 套件、Flutter 513/31 文件；原生传文件清理所有权与严格 JSON/index 校验按审查加强；模态 sheet SnackBar 保持既有 PageTextSheet 设计。

---

## 3. 文件地图

### 3.1 新增源文件/测试/文档

- 原生：`packages/meowo_core/native/src/markdown_export.h`、`packages/meowo_core/native/src/markdown_export.cpp`、`packages/meowo_core/native/tests/markdown_export_test.cpp`
- Dart：`apps/meowo/lib/features/editor/bookmarks_markdown.dart`
- 测试：`apps/meowo/test/bookmarks_markdown_test.dart`、`apps/meowo/test/export_markdown_test.dart`、`apps/meowo/test/export_markdown_menu_test.dart`
- 文档：`docs/agent/plans/2026-12-21-alpha17-search-followthrough.md`、`docs/agent/reports/2026-12-20-alpha17-search-followthrough.md`、本文件；长期文档 `README.md`、`AGENTS.md`、`docs/agent/{README,architecture,format,protocol,ux,testing,decisions}.md` 已同步。

### 3.2 修改文件（已包含在提交）

- 原生（`998e4b7`，7 文件 +1,797/-3）：`packages/meowo_core/native/CMakeLists.txt`、`src/common/util.h`、`src/workspace.h`、`src/workspace.cpp`、新增 `src/markdown_export.h`、`src/markdown_export.cpp`、`tests/markdown_export_test.cpp`。
- Dart/Android/配置/测试（`eac1240`，23 文件 +2,754/-51）：
  - Android 核心库副本：`apps/meowo/android/app/src/main/jniLibs/arm64-v8a/libmeowo_core.so`（11,714,056 B）。
  - 应用实现：`apps/meowo/lib/app/workspace_controller.dart`、`apps/meowo/lib/data/{export_models.dart,repository.dart}`、`apps/meowo/lib/features/editor/{bookmarks_markdown.dart,canvas_view.dart,editor_bars.dart,editor_screen.dart,reader_sheets.dart,reader_ui.dart}`
  - 版本：`apps/meowo/pubspec.yaml`（`version: 1.0.0-alpha.17+17`）
  - 本地化：`apps/meowo/lib/l10n/{app_en,app_zh}.arb` 各新增 2 键；`apps/meowo/lib/l10n/generated/{app_localizations,app_localizations_en,app_localizations_zh}.dart` 仅由 `flutter gen-l10n` 生成（不手改）
  - 测试：新增 `bookmarks_markdown_test.dart`/`export_markdown_test.dart`/`export_markdown_menu_test.dart`；修改 `export_scope_test.dart`、`l10n_test.dart`、`reader_controller_test.dart`、`reader_ui_test.dart`
- 文档（本轮同步）：见 §3.1。
- 产物（不在文档编辑范围；由 main 构建/更新）：`dist/meowo-1.0.0-alpha.17-linux-x64.tar.gz`、`dist/meowo-1.0.0-alpha.17-android-arm64.apk`、`dist/SHA256SUMS`、`dist/README.md`；旧 Alpha.16 tar/apk 已移除；二进制被 `.gitignore` 忽略。

### 3.3 关键参考位置

- 书内搜索自动滚动/持久条：`apps/meowo/lib/features/editor/reader_sheets.dart`（`BookSearchSheet` `_maybeScheduleSearchScroll`/`_applySearchScroll`）、`reader_ui.dart`（`ReaderSearchMatchBar`/`readerSearchSnackBottomMarginEstimate`/`showReaderSnack`）、`editor_screen.dart`（`_readerSearchBarVisible`/`_stepReaderSearchMatch`/`_clearReaderSearch`/`_searchSheetOpen`/底部栈）、`reader_ui_test.dart`。
- 分页搜索命中定位：`apps/meowo/lib/features/editor/canvas_view.dart`（`kPagedSearchRevealMinZoom`/`revealPagePoint`/`_runPendingSearchReveal`）、`reader_ui_test.dart`。
- 书签复制 Markdown：`apps/meowo/lib/features/editor/bookmarks_markdown.dart`、`reader_sheets.dart`（`BookmarksSheet` `_markdownFor`/`_copyMarkdown`/操作区）、`bookmarks_markdown_test.dart`、`reader_ui_test.dart`。
- 原生 Markdown 导出：`packages/meowo_core/native/src/markdown_export.{h,cpp}`、`workspace.cpp`（`export_markdown`/`kAllowedWhenReadOnly`）、`tests/markdown_export_test.cpp`。
- Dart 导出接线：`apps/meowo/lib/data/{repository.dart,export_models.dart}`、`app/workspace_controller.dart`、`features/editor/{editor_bars.dart,editor_screen.dart,reader_ui.dart}`、`export_markdown_test.dart`/`export_markdown_menu_test.dart`、`export_scope_test.dart`。
- 既有保留：`data/repository.dart`（`_workerWriteOps` 不含 `export_markdown`）、`features/editor/{markdown_text,reader_scroll_view,reader_text_selection,reader_page_labels,pdf_export_scope}.dart`、`platform/open_temp_cleanup.dart`、`android/.../MainActivity.kt`、`packages/meowo_core/native/src/{workspace,document_store,asset_store,book_ops,mupdf_reader,mupdf_import,mupdf_export}.*`（除上述 Alpha.17 变更外）。
- 测试说明/覆盖：`docs/agent/testing.md` §1–§3；交付报告 §1–§5。

---

## 4. 最终验证与产物（2026-12-20，已实测）

日志：`/tmp/opencode/alpha17-verify.log`、`/tmp/opencode/alpha17-stress.log`、`/tmp/opencode/alpha17-build-linux.log`、`/tmp/opencode/alpha17-build-android.log`、`/tmp/opencode/meowo-alpha17-smoke.log`；冒烟目录 `/tmp/opencode/meowo-alpha17-smoke`。

### 4.1 门禁与测试

- `scripts/verify.sh --bench` **exit 0**：Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **123/123 tests、9 suites**（Workspace 26、DocumentStore 7、AssetStore 6、BookImport 11、BookExport 11、MupdfImport 3、MupdfExport 7、BookReader 37、MarkdownExport 15）；`flutter gen-l10n`（新增 2 键）；`flutter analyze` **No issues found**；Flutter **513/513 All tests passed（31 个测试文件）**（新增 `bookmarks_markdown_test.dart`/`export_markdown_test.dart`/`export_markdown_menu_test.dart`，扩展 `export_scope_test.dart`/`l10n_test.dart`/`reader_controller_test.dart`/`reader_ui_test.dart`）。
- 历史 Alpha.16 为 GTest 108/108（8 套件）、Flutter 486/486（28 文件）；Alpha.15 为 97/97、442/442（27 文件）；Alpha.14 为 97/97、393/393（26 文件）；Alpha.13 为 97/97、309/309（24 文件）；Alpha.12 为 86/86、278/278（23 文件）；Alpha.11 为 83/83、218/218（实际 20 文件）；不得作为 Alpha.17 结果。

### 4.2 Release 基准（`scripts/verify.sh --bench` / `scripts/bench.sh`，Release，Linux x64）

`add_64mib_asset_ms` 133.476665；`create_500_pages_ms` 21.004229；`extract_64mib_asset_ms` 25.693109；`load_20k_strokes_ms` 182.169905；`load_empty_page_in_500_doc_ms` 0.299733；`open_500_page_doc_ms` 2.967069；`save_20k_strokes_ms` 508.745772；`save_single_element_avg_ms` 6.0493615200000015；`rss_after_500_pages_mib` 12.08984375；`rss_after_20k_strokes_mib` / `peak_rss_mib` 144.72265625 MiB（含 20k 笔迹 JSON 夹具）。

### 4.3 Release 压力（`scripts/stress_large_pdf.sh`，exit 0）

- 120 MiB 源（`source_bytes` 125,830,077）：`import_ms` 476.145671、`render_svg_ms` 225.186724、`get_page_ms` 0.261628、`export_ms` 220.151507、`exported_pages` 2、`fallback_pages` 0、`output_bytes` 3,754、`pages` 2、`peak_rss_mib` 14.55859375 MiB、`svg_bytes` 7,895、`vector` `svg`、`vector_pages` 2。
- 329 MiB 源（`source_bytes` 344,982,461）：`import_ms` 1298.008133、`render_svg_ms` 0、`get_page_ms` 0.246529、`export_ms` 7.599019、`exported_pages` 2、`fallback_pages` 2、`output_bytes` 12,697、`pages` 2、`peak_rss_mib` 14.66796875 MiB、`vector` `raster`、`vector_fallback_reason` `large_source_raster`、`vector_pages` 0。

### 4.4 发布产物（`dist/`，本地构建；未 push/未发布）

- 版本：`1.0.0-alpha.17+17`，core `1.0.0-alpha.17`；旧 Alpha.16 二进制已移除；`dist/SHA256SUMS` 已更新且 `sha256sum -c` 通过；`dist/README.md` 由 main 重写为 Alpha.17；二进制由 `.gitignore` 忽略，发布提交只跟踪 README+SHA。
- Linux：`dist/meowo-1.0.0-alpha.17-linux-x64.tar.gz`，**42,144,264 B**，SHA256 **`5a24719c8fa5cbce742605e8e81917eeaa78605a0ef83d0f350ca9b37335fd1d`**；顶层 `meowo-1.0.0-alpha.17-linux-x64/bundle/meowo`；`scripts/build_linux_app.sh` 成功；解压到 `/tmp/opencode/meowo-alpha17-smoke` 后 `timeout 8s bundle/meowo` 退出 124（正常超时）无崩溃，日志仅 Impeller OpenGLESSDF 后端提示与无害 GTK 光标主题消息；**非完整人工交互验收**。
- Android：`dist/meowo-1.0.0-alpha.17-android-arm64.apk`，**32,734,702 B**，SHA256 **`a6e62026ed3beae86d2f5a3dcf5c97b6acb25cc19a2c4b54b785183df7723fdc`**；包名 `app.meowo`，versionCode 17 / versionName 1.0.0-alpha.17，minSdk 31 / targetSdk 36 / compileSdk 36，仅 `arm64-v8a`；`libapp.so` 8,389,512 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,714,056 B；Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`、SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`、MD5 `85c9628a7275923d0f30d6a55b812e63`；`scripts/build_android_apk.sh --verify-only` 通过（构建日志 `/tmp/opencode/alpha17-build-android.log`）。**已在 Pixel 3 XL Android 15 / API 35 arm64 真机安装精确 APK 并通过 `adb install -r`（Success），完成两轮核心+exhaustive E2E 及页面标签/排序补验，见 §4.5；验证后应用仍安装并运行于资料库 3 文档（含 `alpha17-labels-test`）并留存测试数据；debug 签名内部测试，不能用于商店）。**
- **未验证范围**：仅单台 Pixel 3 XL Android 15（API 35）arm64 真机验证；x86_64 Android 模拟器未运行 Alpha.17；其它品牌/OEM/Android 版本（含 Android 16/API 36）未验证；Android 7 天清理 Kotlin/原生 `meowo-open` 清理未运行期验证；Linux 仅 8 秒冒烟；Alpha.11 x86_64 审计模拟器 E2E 与 Alpha.16/Alpha.15/Alpha.14/Alpha.13/Alpha.12 历史验证仅历史（`testing.md` §5.4）；真机未覆盖云盘/其它 SAF provider/系统分享/其它 viewer、PDF 重复名报告/取消、多页范围 custom/annotated/notes/bookmarked 子集提交、PDF 自定义页码标签非受控/畸形边界、书签复制失败路径、滚动选择反向/多行/手柄、附件未引用删除/竞态、压感主动笔/悬停/完整掌拒、资料库其它排序模式（最近创建/标题 A–Z）、文件夹重命名/删除、永久删除/清空回收站 purge、设置重启持久化及其它 locale/theme 组合、系统剪贴板原始内容独立读回、长时稳定性/性能 PSS/发热；已知次要观察（未修复）：200% 竖屏资料库双文档标签最右关闭按钮裁切约 8 px、正文样式自定义色块 a11y 命名为 `笔迹颜色`。

### 4.5 真实 Android 设备验证（Pixel 3 XL / Android 15，2026-12-20，两轮 + 后续补验）

- 设备：Pixel 3 XL（`crosshatch`），Android 15 / API 35，arm64-v8a，1440×2960 @ 560 dpi，USB 连接（初始 1%→3%，最终约 7% USB 充电，屏幕可能休眠；无活动触控笔）；此前未装 `app.meowo`；不记录设备序列号；`adb install -r` 精确 `dist` APK Success。首次冷启动 1397 ms，force-stop 冷启动 PID 7792 / 375 ms；`app.meowo` logcat 无 FATAL/ANR/SIGSEGV/E/flutter/FileUriExposed；一条无关系统 GMS（PID 3048）`SecurityException`/GoogleCertificatesRslt 日志。最终字体 1.0/竖屏/自动旋转恢复；应用仍安装/运行在资料库 All 3 文档（`alpha17-labels-test` 恢复并位于 `DeviceFolder`），设置恢复 Theme 跟随系统/Language 跟随系统（中文界面），测试数据/输出留存未清理。
- 证据本地 `/tmp/opencode/meowo-device/`（不提交）：`shots/01..29.png` + `29-library-search-snippet.xml`（第一轮）、`30..74.png`（第二轮 exhaustive）、`75-page-labels-reader.png`/`76-page-label-ch5.png`、`77-library-sort-opened.png`/`78-final-library-3docs.png`、`79-library-favorites.png`、`80-settings-dark.png`；受控标签 fixture `labels-test.pdf`；拉取 `alpha17-device-test-notes.md`（48 B）、`device-notes-notes.md`（223 B）、`device-notes-annotated.md`（294 B）、`device-notes-annotated-20261220.pdf`（106,943 B）、`alpha17-device-test-annotated-20261220.pdf`（18,818 B）、`alpha17-device-test-page-2.png`（10,826 B）、`alpha17-device-test.meowo`（98,304 B）；logcat `logcat-after-cold-relaunch.log`。
- 第一轮实测通过：SAF 导入 3 页受控 PDF 直接阅读模式 + chrome 开关/目录 Chapter One 跳转/页 2 加书签 `已添加书签`；书内搜索 `Quantum` `3 处匹配`、点结果 2 自动 ≥2× 缩放居中高亮 + `第 2 / 3 个` 持久搜索条、下一处 3/3/上一处 2/3/清除隐藏且停留 2/3；连续滚动上滑到 3/3（下一页禁用）、选择文本点词预览 `Three’` + 复制 `已复制` + 取消；书签 sheet `复制为 Markdown` → `已复制`；未批注 PDF `导出 Markdown 笔记` SAF 保存 `alpha17-device-test-notes.md` 48 B 精确 `# alpha17-device-test\n\n> Source: PDF · 3 pages\n`（Android SQLite JSON1 运行期通过）；富 Markdown `device-notes.md` 导入真机渲染与导出 `device-notes-notes.md` 223 B 原始正文逐字节保留；手指笔迹 + 形状矩形 + 撤销两次/重做一次；冷启动后库 2 文档/`继续阅读: 第 3 / 3 页`、重开笔迹存在矩形按撤销状态不存在；加笔迹后导出同名自动重命名 `device-notes-notes (1).md` 294 B 追加 `Annotations: 1 stroke(s), 0 text box(es), 0 image(s), 0 attachment(s)`；附件 `device-attachment.txt` 23 B 使用中/删除禁用，点击经 Android 15 chooser 由外部 HTMLViewer 打开显示文本（无 FileUriExposed/SecurityException）；1 页 `导出 PDF` 直接 SAF 保存 `device-notes-annotated-20261220.pdf` 106,943 B（1 页 A4 PDF 1.7 未加密、无文本层，完成对话框 `已导出页面：1`）；返回资料库搜索 `Quantum` 过滤 `alpha17-device-test` 并显示 `匹配上下文：...` 片段语义（Alpha.16 历史能力真机回归）。
- 第二轮 exhaustive：内/外部链接（内部跳第 2/3 页保留书签；外部弹应用内安全 `外部链接` 对话框不自动打开浏览器，复制变 `已复制`）；书签编辑 `ReadingStart`/复制/移除后空态且复制按钮隐藏；`阅读工具`→`导出 PDF` 6 chips（全部 3 页/当前页 2/自定义范围可用；有标注/笔记页/已加书签 0 禁用）选当前页导出 18,818 B（1 页 300×400 pts 未加密，`已导出页面：2`）；PNG 导出 10,826 B（600×800 RGBA 非空）；`.meowo` 导出 98,304 B SQLite v2（app id 1296387927，24 pages）；页面导航器非法输入本地化错误、跳 3/3、笔记/批注过滤、插入方格笔记页、背景改点阵持久化、复制（5 页）/删除确认、原始 motion events 拖拽重排 5/5→4/5；矩形/荧光笔/红笔/颜色预设（1.5/2.5/5.0 pt + 8 色）+ 最近颜色/压感曲线设置对话框（手指）/橡皮擦除与撤销；文本框 `Device **Text** Box` 30pt/行高 2.0/蓝居中/适应文本框；页面正文 `Page **body** note` 24pt 绿居中；200% 字体+横屏/竖屏（资料库/编辑器/阅读器/搜索/页面导航器）回归通过，事后恢复字体/旋转。
- 后续补验：受控 2 页 `/PageLabels` fixture（`/Nums [0 << /S /r >> 1 << /S /D /St 5 /P (Ch.) >>]`）推 `/sdcard/Download/alpha17-labels-test.pdf` SAF 导入，底栏立即 `第 i / 2 页`，下一页 `第 Ch.5 / 2 页`（截图 75/76；无崩溃/E/flutter；仅受控 fixture）；资料库 3 文档（`alpha17-labels-test`、`alpha17-device-test`、`device-notes`）排序菜单 `最近修改`/`最近打开`/`最近创建`/`标题 A–Z`，选 `最近打开` 顺序 `alpha17-labels-test`→`alpha17-device-test`→`device-notes`（截图 77），恢复默认 `最近修改` 显示 3 文档（截图 78）；卡片菜单 `打开`/`导出 .meowo 副本`/`重命名`/`收藏`/`移动到文件夹`/`移到回收站`，收藏 `alpha17-labels-test` 后 Favorites chip `收藏 · 1 个文档`（截图 79）；文件夹 sheet 含 `全部`/`收藏`/`回收站` + 文件夹列表/`新建文件夹`，创建 `DeviceFolder`（`新建文件夹` 对话框计数 `还可输入 80 个字符`），`移动到文件夹` 列出 `未分类`/`DeviceFolder`，移入后 folder chip `DeviceFolder · 1 个文档`；移入回收站确认 `移到回收站`/`将 1 个文档移到回收站。`（取消/确定）后 folder 变 0，Trash chip `回收站 · 1 个文档`/头部 `清空回收站`/卡片菜单 `恢复`/`永久删除`，恢复后空态 `回收站是空的` 且 All 显示 3 文档；设置对话框 `设置`（语言 `跟随系统`/`简体中文`/`English`、主题 `跟随系统`/`浅色`/`深色`、位置 `/data/user/0/app.meowo/files/library`、`版本 · 1.0.0-alpha.17`），切 English 立即英文标签、切 Dark 即时深色（截图 80），恢复 Theme 跟随系统/Language 跟随系统后回中文界面；文件夹重命名/删除、永久删除/清空回收站 purge、重启后语言/主题持久化未测。
- 未覆盖/仍属限制：见 `未验证范围` 与 `docs/agent/reports/2026-12-20-alpha17-real-device-verification.md` §4；两条次要观察（200% 竖屏资料库双文档标签最右关闭按钮裁切约 8 px、正文样式自定义色块 a11y 命名 `笔迹颜色`）未修复；设备与测试数据保留（All 3 文档/`alpha17-labels-test` 位于 `DeviceFolder`/书 5 页/标签 PDF/`/sdcard/Download/` 输出），设置恢复跟随系统/中文，清理由负责人决定；验证后源码/产物/哈希未改。

---

## 5. 后续事项（Phase 2 backlog，保持 schema v2）

1. 真实 Android 设备剩余验收：Pixel 3 XL Android 15 两轮核心+exhaustive 及后续补验（页面标签/排序/收藏/文件夹/回收站/设置）已完成（§4.5/真机报告），其余设备/OEM/Android 版本（含 Android 16/API 36）及真机未覆盖项仍需按 `docs/agent/testing.md` §4/§7 执行（云盘/其它 SAF provider/系统分享/其它 viewer、PDF 重名报告/取消、多页范围 custom/annotated/notes/bookmarked 子集提交、PDF 自定义页码标签非受控/畸形边界、书签复制失败路径、滚动选择反向/多行/手柄、附件未引用删除/竞态、资料库其它排序模式（最近创建/标题 A–Z）、文件夹重命名/删除、永久删除/清空回收站 purge、设置重启持久化及其它 locale/theme 组合、系统剪贴板原始内容独立读回、压感主动笔/悬停/完整掌拒、长时稳定性/帧率/PSS 与 Android 7 天 Kotlin 清理运行期、`meowo-open` 原生清理运行期）；未执行项保持未验证，不用自动测试或历史模拟器结果替代。
2. Markdown 导出可选增强：导出前选项/模板/语言标题/页码设置/进度取消 UI/大文档基准/书签或标注样式可选输出（需评估协议字段、只读与数据安全；当前固定英文结构与仅笔记/可见文本范围）；Android SQLite JSON1 已在 Pixel 3 XL Android 15 真机运行期确认，仍可补其它 OEM/Android 版本矩阵。
3. 搜索体验可选增强：搜索面板跳转高亮/分组折叠/正则或全词/大小写选项/搜索历史（需保持已存文本回退无 quads 语义与只读零写入）；分页命中定位最小缩放/动画/多命中逐页导航可选（注意既有缩放副作用）；书签复制模板/批量导出/粘贴导入可选。
4. 连续滚动可选增强（Alpha.15 延后）：跨页文本选择与手柄自动滚动、滚动内缩放/平移/双页横屏、连续标注/编辑（需重新设计只读/编辑契约与锚点/保存安全）、按文档布局偏好/跨标签同步、自定义主题、离屏预录/渲染压力基准；真机滚动帧率/PSS 仍需测量。
5. 富 Markdown 可选增强：WYSIWYG/可点击链接/任务交互/内嵌图片/语法高亮/LaTeX/表格网格/PDF 矢量文字（需评估 schema/安全/原生与导出语义）；`flutter_markdown` 对话框预览是否统一共享富渲染；自动文本框适配（Alpha.15 仅显式按钮）。
6. 清理可选增强：跨进程清理协调、保留期设置、viewer 返回即删（需处理外部 viewer 持有/Android 二次 staging/安全回收）；当前 best-effort 7 天、进程注册表保护、Android 清理运行期未测试。
7. 其他可选增强：Alpha.16 历史片段/页码标签/导出范围增强（若负责人要求）；已存文本搜索语义增强（Unicode 大小写/多语言/高亮）；大资料库/搜索延迟基准；形状填充/端点/顶点编辑、选区编组/旋转/翻转、真实设备长时间稳定性与压感/延迟/完整掌拒、覆盖率/fuzz/独立安全审计、完整 AGPL 文本与许可证包。
8. 不新开会话/模拟器；不 push、不发布；不改生成 l10n；schema v2 不变。

---

## 6. 模拟器状态与清理（2026-12-20 已执行）

- Alpha.17 未启动/使用任何 Android 模拟器（Alpha.16/Alpha.15/Alpha.14/Alpha.13/Alpha.12 亦未使用；Alpha.17 改用一台真实 Pixel 3 XL Android 15 设备完成两轮验收及后续补验，见 §4.5）；Alpha.11 后模拟器均已停止且无 qemu/flutter_tester 残留。**2026-12-20 已按用户要求清理宿主机模拟器设施**：删除 AVD `.tools/android-avd`、SDK `system-images;android-36;google_apis;x86_64` 与 `emulator` 包、`.tools/mupdf/mupdf-1.26.3-source/build/android-x86_64`、`/tmp/opencode/{meowo-emulator,emulator-qa,alpha11-qa}` 及 `~/.android` 模拟器状态文件；`sdkmanager --list_installed` 不再含 emulator/system-images，`adb devices` 仅列出物理 Pixel 3 XL `8AFY0K01A`（仍连接/安装精确 APK 并留存测试数据，未触碰，清理由负责人决定）。详见 `docs/agent/testing.md` §5。
- Alpha.11 x86_64 审计模拟器 E2E（`testing.md` §5.4，历史证据目录 `/tmp/opencode/meowo-emulator/alpha11-shots/` 已随 2026-12-20 清理移除）仅为 Alpha.11 历史，**不是 Alpha.17 结果**。
- 如需重新部署模拟器，按 `docs/agent/testing.md` §5.1/§5.2 重新安装 `emulator` 包与系统镜像并重建 AVD；不要误删 `dist/`、真实构建产物或仓库文件；清理前确认无其他 AVD 使用同一镜像。Alpha.17/Alpha.16/Alpha.15/Alpha.14/Alpha.13 日志与冒烟目录确认不再需要后可单独清理。

---

## 7. 已知限制与风险

- **验证/产物**：Alpha.17 已在 Pixel 3 XL Android 15（API 35）arm64 真机安装精确 `dist/` APK 并完成两轮（核心 + exhaustive）E2E 及后续补验（PDF 自定义页码标签、排序、收藏/文件夹/回收站、设置语言/主题；验收范围与限制见 §4.5/真机报告，源码/产物/哈希未改）；x86_64 Android 模拟器未运行 Alpha.17，其它 Android 设备/OEM/版本未验证；其它未覆盖项：云盘/其它 SAF provider/系统分享/其它 viewer、PDF 重复名报告/取消、多页范围 custom/annotated/notes/bookmarked 子集提交、PDF 自定义页码标签非受控/畸形边界、书签复制失败路径、滚动选择反向/多行/手柄、附件未引用删除/竞态、压感主动笔/悬停/完整掌拒、资料库其它排序模式（最近创建/标题 A–Z）、文件夹重命名/删除、永久删除/清空回收站 purge、设置重启持久化及其它 locale/theme 组合、长时稳定性/性能 PSS/发热、系统剪贴板原始内容独立读回；Android 清理 Kotlin/原生 `meowo-open` 清理运行期未验证；`export_markdown` 的 Android SQLite JSON1 已在 Pixel 3 XL Android 15 运行期验证、其它 Android 版本未验证；两条次要观察（200% 竖屏资料库双文档标签最右关闭按钮裁切约 8 px、正文样式自定义色块 a11y 命名 `笔迹颜色`）未修复；Linux 仅 8 秒冒烟；APK debug 签名内部测试不能用于商店，验证后仍安装并运行于资料库 All 3 文档（`alpha17-labels-test` 位于 `DeviceFolder`，设置恢复跟随系统/中文）并留存测试数据（书 5 页/标签 PDF/`/sdcard/Download/` 输出未清理；清理由负责人决定）；不 push、不发布。
- **只读 Markdown 笔记导出（Alpha.17）**：仅保存的笔记/可见文本与书籍源页已存 `text_content`；不导出笔迹/图片/附件/书签/进度/设置；无 OCR/MuPDF/实时提取；固定英文结构标题；正文/文本框 Markdown 原文保留（仅无效 UTF-8 清理）；文本框按 `(y,x,id)` 排序，隐藏层排除、锁定可见层包含、纯空白跳过但仍计入标注计数；书籍源页存储文本仅在存在可见标注且非空白时附带（≤256 KiB UTF-8 边界截断、自适应反引号围栏）；空文档仅标题头；损坏 `body_json`（SQL NULL 仅缺失；非 NULL 必须有效 JSON 对象且 `$.markdown` 文本）与非法 `page_index`（要求整数 0..N-1 无缺/重/溢出）拒绝导出；每页仅一页正文+可见文本框+源文本内存；无进度/取消 UI（仅 busy 防重入 + worker，完成后原子发布）；目标安全经独占临时文件+`publish_temp_file`（缺失父目录/已存在/目录/符号链接/FIFO 安全拒绝且不触碰旧目标、失败保留旧目标）；只读工作区可导出且零资料库写入；不改变页面来源信息；无书签/页码映射/自定义样式/模板。
- **搜索面板/持久搜索条/分页命中定位/书签复制（Alpha.17）**：搜索面板有界（≤200 匹配）；活动行 `ensureVisible` 仅在打开/活动索引/generation 变化时触发，无关通知/手动滚动不干扰；新结果无活动匹配跳回顶部；保存失败保留内联错误与已存文本提示；持久搜索条仅在书籍阅读模式且搜索面板关闭时显示，面板打开时隐藏；状态复用既有本地化；已存文本回退仍无 quads/页内高亮（条内仅信息图标 `reader-search-text-only` + 单语义 + 成功步进 SnackBar，面板内保留既有内联提示与导航 SnackBar），保存失败/通用错误复用既有提示；SnackBar 边距按底部栈实测高度/文本缩放（面板打开时预留搜索条高度）提升，典型与 360×800@200% 已测；模态 sheet 内 SnackBar 位于 sheet 后方与既有 PageTextSheet 设计一致；分页命中定位最小 2.0× 居中 clamp，≥2× 后沿用既有缩放副作用（重置 fit 前边缘点击/滑动翻页不可用），无效/空 quads（含已存文本）、笔记页、滚动模式、非阅读模式、清除/失败导航不改视口，静态 Picture 不重录；滚动模式定位不变；清除不写设置/不导航；只读零写入；书签复制仅剪贴板、无文件/设置/文档写入，空列表隐藏按钮，成功/失败状态在成功编辑标签/删除书签后重置；无批量导出/粘贴导入/自定义模板/标签排序；360×800@200% 与横屏已测；无新设置键/文档字段。
- **Alpha.16 历史限制（已交付，保留）**：资料库搜索片段仅 catalog `search_text`（不打开页 DB/无来源定位、仅 ASCII 折叠/字面、跳过标题回显、>8 MiB 行/查询 >1024 字节无片段、每文档最多 1 条且 ≤160 标量/≤640 字节、无 OCR、畸形 `bad_core`、陈旧/错误/非激活隐藏且网格高度仅 `snippetsActive` 扩展）；PDF 页码标签仅合格未加密矢量 PDF ≤5000 页/每标签 trim 后 ≤128 字节，异常/空/控制/超长/重复/仅不可见标签回退数字，畸形 `/PageLabels` 树跳过自定义标签且不影响 reader info/outline，全默认 `[]`，资料库卡片与数字跳转保持数字，不持久化、不写设置、无新 ARB 键；PDF 导出范围仅 UI 快照选择/计数（all/current/custom/annotated/notes/bookmarked，零计数禁用、custom 始终可用、空范围既有错误、旧私有 `_PdfRangeDialog` 已移除），底层管线/取消/估算/覆盖/只读与静态压平无文本层不变、无跨文档合并。
- **滚动文本选择（Alpha.15 历史交付，保留）**：仅单页锚点归属；跨页选择与手柄自动滚动延后；`textSelect` 页面矩形内拖拽选择文本不滚动，滚动需 Hand/间隙/chrome/滚动条/键盘；非锚点可见页必须预检命中文字/手柄并 pin 为当前页（同步/保存失败/页面消失回滚并恢复锚点同步；重排的锚点同步为单次去抖重试残余）；选择仅 live overlay（accent/手柄/边框不进入静态 Picture/导出）；清选择覆盖真实滚动/间隙拖动/滚轮/程序跳转/resize/工具/布局/模式/页面结构/控制器替换/dispose；只读可选可复制且零写入/无历史/无保存 batch；无真机/模拟器手感/流畅度/PSS 测量。
- **连续滚动阅读/搜索定位（Alpha.14/Alpha.15 历史交付，保留）**：仅书籍阅读模式、按宽度适配、只读呈现；无滚动内缩放/平移/双击/捏合（缩放键忽略）、无横屏双页/spread、无连续标注/编辑/绘制、无分页/无限画布滚动、无按文档独立布局/跨标签同步/自定义主题/重量级离屏预录；活动搜索命中取首个有效 quad 中心定位 25% 阅读线并 clamp，空/非法 quads（已存文本回退）回退页顶，同一活动匹配重选经 `searchNavigationGeneration` 重新定位，进入滚动时已有活动匹配初始化为页顶，其他导航仍页顶；滚动锚点去抖 120 ms/窗口 60 ms，未缓存锚点系统返回/Annotate/切回分页需等待异步提交；保存失败/未保存变更阻止进入滚动，离开失败提示并保留当前页；`reader.layout` 为全局工作区设置（`paged`/`scroll`，缺失/损坏/未知→`paged`，不在 `.meowo` 快照/不加入 purge 清理/只读不写/写失败吞掉；受通用设置 ≤4096 字节约束）；独立滚动矢量缓存 maxEntries 6 active≤5，分页仍总 3；滚动流畅度/PSS/锚点体感未在真机/模拟器测量。
- **文本框适应（Alpha.15 历史交付，保留）**：仅显式 `fitTextElementToContent`/`selection-fit-text`（单选 `TextElement`，tooltip `fitTextBox`，44×44，只读禁用）；`updateTextElementStyle` 不自动改高；`h=max(24, ceil(measured.height))` clamp 页界/无限画布界，页底附近可能为最小 24 保守修复 y；保留 x/y/w/Markdown/样式；隐藏/锁定/只读/非文本/不存在守卫与单次历史 `'text'`；仅新增 ARB 键 `fitTextBox`。
- **`meowo-open` 清理（Alpha.15 历史交付，保留）**：best-effort 7 天保留；Dart 首帧/12h 定时/resume ≥6h 节流、单次 ≤512 扫描/≤64 删除；Android `onCreate`/openFile/成功 staged 启动后机会式、单次 512/64、两阶段 NIO 不 FOLLOW_LINKS；仅真实目录/严格前缀、跳过符号链接/特殊/未知/未来/stat 失败、保留 root/doc 父目录、错误吞掉、不触碰 `meowo-assets-*`/native TempPath；进程注册表保护当前在用路径；失败提取目录保留至 7 天清理（不在 viewer 返回时删除）；跨进程/重启竞态、外部 viewer >7 天后仍打开旧文件可能失败、最终删除后微小竞态为可接受残余；Android 清理运行期未验证（Kotlin 未运行，仅静态断言 + Dart 测试）。
- **富 Markdown（Alpha.14 历史交付，保留）**：仅展示层；不支持 WYSIWYG/光标编辑、可点击链接/任务切换、Markdown 图片/嵌入资产/网络、语法高亮、LaTeX、表格网格列、PDF 矢量/可选中文字层、自动适配文本框、旋转文字；普通大段纯文本仍走旧单 TextPainter 布局；极端内联/病态输入（>100k UTF-16 单元、深度 24、6000 块、span 8192、预解析守卫、解析异常）回退旧 `plainTextFromMarkdown` 纯文本投影；解析缓存进程内有界 LRU 24（>16000 单元不缓存，非持久化）；Markdown 对话框预览 `softLineBreak: true` 为有意差异；表格退化为按行 ` | ` 扁平文本；装饰/底色仅从文字颜色 alpha 派生，不使用不透明白底；无真机/模拟器渲染性能测量；原始 Markdown/几何/schema 不变。
- **阅读工作台/书内搜索（Alpha.11–Alpha.13 历史交付，保留）**：结构化目录/实时文本层/选择/链接仅未加密矢量 PDF 且源 ≤128 MiB（`vector=="svg"`、`book_source` 0<size≤128 MiB）；EPUB、加密（含 owner-only）、>128 MiB PDF 走 PNG 并返回不可用 `reason`/`vector_unavailable`（不尝试密码）。Alpha.13 已存文本搜索回退仅扫描导入时保存的非笔记源页 `text_content`（≤256 KiB/页，NULL/非法 UTF-8 清理截断），仅 ASCII A–Z 大小写折叠、Unicode 空白/控制符折叠单空格、字面量 KMP 页内不重叠；`quads: []` 无坐标/页内高亮，不跨页，不搜笔记页/正文/标题/作者/附件名/批注/注释/表单，无正则/通配/OCR；无存储文本返回 `vector_unavailable`（`Book has no stored searchable text`）；矢量合格源打开/渲染失败保持原错误不静默回退；取消不返回部分命中。**无 OCR**（扫描/图片页无文本层/搜索命中/选择）；外部 URL 只显示/复制不自动打开；Page Text 仅显示导入存储的 `text_content`（可能为空；含 raster/EPUB 导入提取文本，非 OCR/实时文本层）；资料库搜索仍包含导入提取文本。
- **笔刷预设/最近颜色（Alpha.13 历史交付，保留）**：固定内置 4 项（无自定义预设编辑）；应用预设只更新当前笔/荧光笔槽位 color/width，不切工具/shapeKind、不改压力曲线/透明度/历史/保存状态、不写最近颜色；`editor.recentColors` 为工作区全局设置（≤8 个不透明色/≤256 字节紧凑 JSON v1），损坏宽容清空、只读不写、设置失败吞掉且不影响绘制/保存/通知，非不透明色不记录/不持久化，不实时跨标签同步，不加入 purge 清理，不在 `.meowo` 快照；对话框按工具仅显示相应预设（笔/荧光笔），不新增可见 `pt` 文本（宽度在语义 value）。
- **异步附件/面板（Alpha.13 历史交付，保留）**：`listAssetsAsync` 只读 worker 允许（不在 `_workerWriteOps`），`deleteAssetAsync`/`delete_asset` 在 `_workerWriteOps` 只读仓库前置拒绝、原生仍校验；同步 API 保留；畸形响应 `bad_core`；附件面板加载/错误/重试保留旧行、`save_failed` 阻止读取陈旧元数据、删除确认/复核/flush/竞态错误本地化、busy/opening 禁用与进度；`openAsset` 临时目录清理限制见上。
- **形状/样式/多选/背景（Alpha.12 历史交付，保留）**：形状是普通折线 `StrokeElement`，无填充、无端点/手柄/顶点编辑、无虚线/阴影，箭头靠 retraced 折线；画布最小拖拽长度随缩放自适应且切页按页面身份取消；文本字号控制器 clamp `4..200`、UI 滑杆 `8..72`，行高 `1..3`、透明度控制器与 UI 均 `0..1`（UI 百分比滑杆 20 档）；正文样式不支持 book 源页与 infinite（`body_no_book_source`）；book 源页背景不可改（`book_source_immutable`），仅笔记页可改；additive 套索并集（仅点选切换成员）；对齐 ≥2、分布 ≥3、z-order 仅所属图层内；无跨页多选/编组。
- **数据/兼容**：`.meowo` 与 workspace 仍 schema v2，无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/设置键；`reading.*`/`bookmarks.*`/`editor.recentColors`/`reader.layout` 仅 workspace settings，不在 `.meowo` 快照；`reading.*`/`bookmarks.*` purge 后 best-effort 清理、trash/restore 保留；`editor.recentColors`/`reader.layout` 不加入 purge 清理；损坏设置宽容处理；旧 Alpha 工作区自动归档不迁移；Alpha.16 片段/页标签/导出范围与 Alpha.17 搜索闭环/书签复制不落盘/不写设置；Alpha.17 Markdown 导出仅写用户选择的目标文件（不进入资料库/文档 schema）。
- **异步/缓存/只读**：`extractAssetAsync` 复用只读 `extract_asset` worker（只读允许，同步 `extractAsset` 保留）；缩略图按页失效仅 dispose 全清；原生 `asset_corrupt` 提取正/负路径由原生 GTest 覆盖，Dart 集成覆盖缺失/目录/符号链接目标/只读提取，未单独在 Dart 构造损坏 BLOB；只读 worker 回退在只读目录/文件带 `-wal/-shm` 旁文件时仍可能 `workspace_unavailable`（不丢 WAL 帧、不触碰 sidecar）；widget 测试用 `SyncCatalogRepository` 同步目录读取，生产异步路径由 repository/workspace 测试覆盖；高亮 source-over 仅在 Alpha.10 模拟器历史复测，真机未复测；核心部分警告/回退原因仍有兼容/历史字符串（已映射已知模式）；`test_helpers.dart` 注入 no-op `openTempSweep`，真实清理由 `open_temp_cleanup_test.dart` 和主应用路径覆盖。
- **其他**：Markdown 预览对话框仍使用 `flutter_markdown`（`softLineBreak: true`），画布/导出/样式预览用 Alpha.14 共享富绘制；基础掌拒仅活动笔/鼠标忽略 touch；无覆盖率/fuzz/独立安全审计；未包含完整 AGPL-3.0 文本/最终依赖许可证包；未做完整 TalkBack/键盘审计。
- 详见 `docs/agent/README.md`、`docs/agent/reports/2026-12-20-alpha17-search-followthrough.md` 与历史 `docs/agent/reports/2026-12-21-alpha16-library-labels-export.md`、`2026-12-20-alpha15-scroll-polish.md`、`2026-12-20-alpha14-rich-reader.md`、`2026-12-20-alpha13-search-polish.md`、`2026-12-20-alpha12-study-pro.md`、`2026-12-19-alpha11-reading-studio.md`。

---

## 8. 新窗口/接手开始清单

1. `git status --short`、`git branch --show-current`（`dev-agent`，已合并 `feat/alpha11-reading-studio`）、`git log --oneline -8`（应见 `eac1240`、`998e4b7`、`f1f1f4c`、`42e9d2a`、`1bd00ff`、`12c1d5d` 及后续 docs/release 提交）；不修改旧 hash/历史记录。
2. 检查 README.md、AGENTS.md、docs/agent 下 Alpha.17 状态/计数/产物/提交一致，且无未填的 Alpha.17 占位符或旧版本当前状态残留。
3. 阅读 `README.md`、`AGENTS.md`、本文件、`docs/agent/reports/2026-12-20-alpha17-search-followthrough.md`、`docs/agent/plans/2026-12-21-alpha17-search-followthrough.md`、`docs/agent/testing.md` §1–§6。
4. 不把 Alpha.16/Alpha.15/Alpha.14/Alpha.13/Alpha.12/Alpha.11/Alpha.10 历史数字、模拟器 E2E、旧 dist 哈希当作 Alpha.17 结果；不 push/不发布；不新开窗口/模拟器；不改生成 l10n；schema v2 不变；Alpha.17 Pixel 3 XL Android 15 两轮真机核心+exhaustive 及后续补验（标签/排序/收藏/文件夹/回收站/设置）已完成（§4.5/真机报告），其它 Android 设备/版本与真机未覆盖项、x86_64 Alpha.17 模拟器、Linux 完整交互验收、Android 清理 Kotlin 运行期仍属未验证/待负责人决定后续。
