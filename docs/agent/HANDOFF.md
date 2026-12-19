# HANDOFF · Alpha.11 Reading Studio（新窗口/接手入口）

- 更新日期：2026-12-19
- 分支：`feat/alpha11-reading-studio`（基线 `bba0a2e` Alpha.10 `1.0.0-alpha.10+10`）
- 工作目录：`/home/mide/local_playground/Meowo`
- 当前版本：**`1.0.0-alpha.11+11`**（核心 `1.0.0-alpha.11`）
- 已完成代码提交：
  - `9cb3d9d` `feat(core): add Alpha.11 read-only book reader APIs and progress fields`
  - `5a3b3aa` `feat(app): deliver Alpha.11 reading studio, reader UI and performance upgrades`
- 文档/Alpha.11 发布打包提交：`cbea2ad` `release: package 1.0.0-alpha.11 and document reading studio delivery`；最终交接回填提交为上述提交之后的分支 HEAD 本地提交（不 push、不发布；提交哈希以 `git log` 为准）。
- 交付状态：**已实现、UI 审查关闭、最终门禁/基准/压力/构建/`dist/` 完成并已验证**。独立 UI 审查（`ses_d716b6403ffeliCNKsw6H5jLSO`）全部 P1/P2/P3 修复已集成；`reader_ui_test.dart` 新增 15 个聚焦测试（现 36 个）；最终 `scripts/verify.sh --bench` exit 0、`flutter analyze` No issues found、GTest 83/83（8 套件）、Flutter 218/218（21 文件）、Release 基准与压力已复测；`dist/` 已覆盖为 Alpha.11（旧 Alpha.10 二进制已移除，`dist/SHA256SUMS` 已更新）；Linux/Android release 构建成功，Linux 8 秒冒烟 `exit 124` 无崩溃，Android APK `--verify-only` 静态校验通过（debug 签名，仅内部测试用）。
- **Alpha.11 模拟器 E2E 与限制**：已用同源码临时 x86_64 审计 APK `/tmp/opencode/meowo-emulator/meowo-alpha11-emulator-x86_64.apk`（46,118,247 B，SHA256 `e100527c917340cf62082250b29e8d2ce9f768a5236ab05a51946997190368fa`，versionCode 11/1.0.0-alpha.11，不在 `dist/`）在 AVD `meowo-audit` 实测通过关键阅读流程（阅读模式/chrome/点击翻页、搜索/高亮/跳转、嵌套目录、书签标签/过滤、文本选择复制、内部/外部链接安全弹窗、Page Text、Pages 导航/过滤/插入笔记页/复制/删除确认取消、进度恢复、最近打开排序、force-stop 持久化、同进程重开保持可写；证据 `/tmp/opencode/meowo-emulator/alpha11-shots/` 01..38 与 `testing.md` §5.4）。**真实 Android arm64 真机未验证（无设备）；`dist` arm64 APK 仅构建+静态校验；拖拽重排手势、200%/横屏人工回归、重名导出 UI、完整 SAF 取消/云盘/system viewer、压感/延迟/完整掌拒/arm64 性能/长时间稳定性、源页 PDF 回归未在该构建上复测**；Linux 仅冒烟，非完整人工交互验收；不 push、不发布。
- 新 OpenCode 会话状态：曾创建后台会话 **`ses_d71373717ffeGYrLGlkRVwJGKl`**，但用户随后明确要求“不开新窗口，始终保持继续推进，我不让暂停绝对不准停下”，该会话已立即中断；其遗留的后台 QA 会话 `ses_d7133847fffdreEVI1o7N0RIiI` 与第二个 AVD `meowo-audit-b` 也已中断/停止并清理残留进程；后续在**当前会话**继续推进，无待回填占位符。

---

## 1. 接手前必读

1. `AGENTS.md`（不可违反规则、架构速记、测试约定、限制）
2. `README.md`（仓库入口、当前 Alpha.11 验证/产物与限制）
3. `docs/agent/README.md`（文档索引、当前状态、限制）
4. `docs/agent/plans/2026-12-19-alpha11-reading-studio.md`（冻结契约 §1–§2 + 最终执行状态/偏差 §3）
5. 本文件（交接状态、契约、文件地图、证据与剩余事项）
6. `docs/agent/architecture.md`、`format.md`、`protocol.md`、`ux.md`、`testing.md`、`decisions.md`（D-045）
7. `docs/agent/reports/2026-12-19-alpha11-reading-studio.md`（Alpha.11 交付报告）

---

## 2. 目标与已实现范围

### 2.1 核心目标

把 Meowo 从“可批注书籍画布”升级为阅读/笔记工作台：结构化文本层选择、书内搜索、目录/链接、阅读模式/续读/书签/页面导航/重排、资料库作者与阅读进度、缓存/快路径性能加固；**保持 schema v2 不变**（无新表/列/FTS/迁移/持久缓存/sidecar）、只读安全、流式 I/O、中英 l10n、真实 FFI/C++ 测试与诚实文档。目标已达成并完成 UI 审查收尾。

### 2.2 原生 API 契约（`packages/meowo_core/native`）

只读白名单新增：`list_settings`、`get_book_reader_info`、`get_book_page_reader_data`、`search_book_text`（均在只读工作区/worker 模式可用；`list_documents sort:"opened"` 已支持）。源 PDF 经 1 MiB 流式提取到系统临时目录 `meowo-reader-<id>/source.pdf`（目录 0700/文件 0600 best-effort，`TempPath` 递归清理，不返回路径）；不写工作区/文档、不缓存、不尝试密码、不执行外部动作。

| API | 关键契约 |
|---|---|
| `get_book_reader_info {documentId}` | 仅未加密矢量 PDF（`format=="pdf"`、`vector=="svg"`、`encrypted==false`、`book_source` 0<size≤128 MiB）尝试打开源。否则 `{available:false, reason, pageCount, outline:[]}`，`reason` ∈ `epub_fixed_page`/`encrypted_pdf`/`large_source_raster`/`source_unavailable`/`source_open_failed` 或保留 `vectorFallbackReason`。成功返回 `{available:true,reason:"",pageCount,outline:[{title,pageIndex(0-based|null),uri,children}]}`；内部解析目标 `uri=""`，外部/未解析保留 URI。上限 5000 节点/深度 32/title 1024 B/URI 2048 B + 环检测；加载/转换失败抛 `outline_load_failed`，确实无目录返回 available + `outline:[]`。不尝试密码。 |
| `get_book_page_reader_data {documentId, pageIndexes}` | `pageIndexes` 为 1..8 个互异严格整数（0-based 源页，范围内），否则 `bad_request`。返回 `{pages:[{index,width,height,lines:[{text,bbox,fontSize,chars:[{c,quad}]}],links:[{rect,uri,pageIndex|null,external}]}], failures:[{index,error}]}`。坐标全部为 MuPDF display 点坐标（左上原点，已含 CropBox/MediaBox/Rotate/UserUnit，不二次变换）；`quad` 顺序 `[ulx,uly,urx,ury,llx,lly,lrx,lry]`；每页 ≤20,000 chars、≤2,000 links、页 JSON ≤4 MiB，超限失败 `text_layer_too_large`（绝不返回半页），单页 MuPDF 异常 `page_reader_failed` 并继续其他页；失败按请求顺序。不合格书 `vector_unavailable`，源缺失 `source_unavailable`，打开失败 `source_open_failed`，加密 `vector_unavailable`。 |
| `search_book_text {documentId, query, cancelPath?}` | query：严格字符串、有效 UTF-8、无 NUL、trim 非空、≤1024 UTF-8 B、至少一个非 Unicode 空白/控制/分隔字符，否则 `bad_request`。逐源页用 `fz_search_stext_page_cb`（大小写/全角/跨行空白折叠/MuPDF 语义）；返回 `{query, matches:[{index(0-based), snippet, quads}], truncated}`；snippet ≤160 标量（控制/空白规范化），每匹配 ≤64 quads，全局最多 200 匹配（第 201 命中停止并 `truncated=true`；恰好 200 为 false）。无跨页匹配、无注释/OCR/扫描图。每页文本构造 ≤20,000 chars/4,000 lines/4 MiB，超限抛 `text_layer_too_large`；单页加载/提取/搜索失败抛 `page_reader_failed`（清空之前结果）。`cancelPath` 在开始/源提取前后/逐页/文本构造/命中回调检查；取消返回 `{cancelled:true,query,matches:[],truncated:false}` 并清理临时目录。 |
| `list_settings {prefix?, offset?}` | prefix 缺省/空=全部，否则 ≤64 B 且 `[A-Za-z0-9_.-]`；offset 缺省 0，严格 int 0..INT32_MAX（否则 `bad_request`）；按 key 升序 `LIMIT 501 OFFSET ?`，返回最多 500 项 + `truncated:bool`。`offset` 为对冻结契约的分页扩展，Dart 层自动翻页聚合。 |
| 其他 | `list_documents`（`search` 委托）支持 `sort:"opened"`（`ORDER BY last_opened DESC, id DESC`，NULL 自然排后；未知 sort 回退 `updated`）；`open_document` 页摘要新增 `annotationCount`（该页所有图层元素总数，无元素 0）；`get_page` 新增 `textContent`（UTF-8 清理/≤256 KiB 读取防御）；`save_document` 显式 `textContent` 必须有效 UTF-8 字符串且 ≤256 KiB，否则 `bad_request` 整体回滚，省略保留原值；`book_json` 校验更严格（字符串字段 UTF-8、`format`/`vector` 枚举、`encrypted` 必填 bool、`pageCount` 整数范围），非法 `invalid_document_format`。 |

**错误码**：原生使用 `outline_load_failed`、`text_layer_too_large`、`page_reader_failed`、`source_open_failed`、`source_unavailable`、`vector_unavailable`；Dart 控制器书签返回 `bookmark_limit_reached`、`invalid_bookmark_label`、`bookmark_not_found`、`workspace_read_only`、`storage_failed`、`page_not_found`（`workspace_unavailable` 保留）。Dart `error_text.dart` 已映射全部已知阅读/书签/只读/存储错误码与 `outline_load_failed`；`fallbackReasonText` 映射 `source_open_failed` 等。

### 2.3 格式/设置（schema v2 不变）

- `workspace.sqlite` 与 `.meowo` 仍 `user_version=2`；无新表/列/索引/FTS/迁移/持久缓存/sidecar。
- `settings` 按文档键控值（仅存 workspace，不进入 `.meowo` 快照）：
  - `reading.<docId>`：`{"v":1,"pageId":"...","pageIndex":N}`，N 非负整数，编码 ≤128 UTF-8 B；损坏/超限按无进度。
  - `bookmarks.<docId>`：`{"v":1,"marks":[{"p":"pageId","label":"..."}]}`；最多 40 条、整值 ≤4096 B、label trim 后 ≤40 Unicode 标量且 ≤120 UTF-8 B；坏 JSON 宽容空列表、跳过非法项、重复 pageId 保留首个；下一次合法变更才覆盖。
- 权限/语义：只读工作区只读取不写；永久 purge 成功后 best-effort 删除两键（失败不影响 purge，generation 防陈旧加载复活）；trash/restore 保留。
- `text_content` 仍由导入写入（≤256 KiB/页），用于资料库搜索与 Page Text 展示；**不是 OCR，也不是实时文本层**。

### 2.4 Dart 数据层与控制器

- 新模型：`lib/core/reader_models.dart`（`TextQuad`、`PageTextChar/Line`、`BookLink`、`BookOutlineNode`、`BookReaderInfo`、`BookPageReaderData`、`BookPageFailure`、`BookPageReaderBatch`、`BookSearchMatch/Result/Status`、`BookmarkEntry`）；`lib/core/reading_preferences.dart`（编解码/上限/防御/`ReadingPosition`）。
- `models.dart`：`PageSummary.annotationCount`；`PageModel.textContent`（只读，`toPageWriteJson` 不输出）；`PageModel.annotationCount` 内存计算。
- `repository.dart`：`getBookReaderInfo`/`getBookPageReaderData`/`searchBookText`/`listSettings` 异步 worker 包装；`collectListSettingsPages` 按 offset 自动聚合（校验畸形/重复 key/空截断页/offset 不前进/INT32 上限/最多 1000 页，错误 `bad_core`）；只读工作区允许读取。`getPage`/`openDocument` 解析新字段。
- `save_batch.dart`：`diffPage`/`estimateDiffWeight` identity/正文结构比较快路径。
- `EditorController`：
  - book 初始化默认 `readerMode=true` + hand；从 `reading.<docId>` 恢复（pageId→有效 pageIndex→0；不阻塞）；可写导航/结构变更后 best-effort 写回，只读不写。
  - `loadReaderInfo({refresh})` 懒加载去重/缓存/generation/dispose；`readerInfo`/`readerInfoLoading`/`readerInfoError`。
  - 当前源页文本层/链接 ±1 预取、bounded LRU 12（保护当前页、失败页不重试、过期 generation 丢弃、`vector_unavailable` 静默不可用并清缓存/选择、笔记页不请求）；源页→文档页按非笔记页 `sourceIndex` 动态映射；`goToSourcePage`/`goToBookLink` 失败不破坏保存状态。
  - `EditorTool.textSelect`：单词/拖动/跨行/反向、`selectedText` 按行 `\n` 拼接、`beginTextSelection`/`extendTextSelection`/`selectWordAt`/`clearTextSelection`、只读可用、不写模型/历史/导出；切工具/翻页/退出阅读模式/dispose 清除。UI 审查收尾修正反向与点词选择的手柄拖动（端点归一化/拖动手柄）。
  - `searchInBook`（trim/空清空/generation/dispose 安全/只读允许）、`clearBookSearch`、`goToSearchMatch`/`nextSearchMatch`（源页→文档页映射、保存失败返回 false）、`currentPageSearchMatches` 等；UI 250 ms debounce/Enter。
  - 书签 `toggleBookmark`/`setBookmarkLabel`/`removeBookmark`（同步设置写、错误码、失败不改内存）；加载防御/过滤不存在 pageId；删除页/结构变更清理孤儿并 best-effort 写回，undo 恢复/redo 再清理；`reloadBookmarks`。
  - 页面重排 `canReorderPage`/`reorderPage`：仅 `pageOrder` 最小 batch；非 infinite、≥2 页；book 仅笔记页可移且源页相对顺序不可变；undo/redo 保持当前页 ID/图层/选择；保存失败保留 pending；只读拒绝。
  - 快路径：`_pruneSelection` 空选择 early return；`_assetIdsFor` 页 identity 缓存；实时擦除增量摘要计数与模型同步。
  - 缓存：`PageThumbnailCache` 32 项真 LRU + per-key generation/epoch 失效；`BookVectorCache` 有界总 3（active+retired LRU、500 ms retire grace 可恢复）；`AssetImageCache` 文件流式解码、解码并发限 4、stale 加载丢弃、pins/lease、800 ms 延迟释放、优雅 dispose。
  - 画布/绘制：静态 `ui.Picture` 的 `_StaticSceneKey` 忽略 `DocumentMeta` identity/title/updatedAt（kind/paper/brushes/page/vector/imageTokens）；`shouldRepaint` 精确；文本选择/搜索高亮/链接/手柄仅 live overlay；`page_painter` 正则提升/描边避免每笔临时列表。

### 2.5 UI/UX 与审查收尾（全部已修复并测试）

已实现：书籍默认阅读模式（`MeowoShell` 隐藏标签栏；`EditorScreen` 隐藏编辑顶底栏）；`reader-top-bar`/`reader-bottom-bar` 轻量 chrome；central tap 切换、边缘点击翻页（fit）、链接命中优先；pinch/Ctrl/Cmd+滚轮缩放、wheel 平移/节流翻页（24 px/280 ms）、跨页保留缩放；键盘 PageUp/PageDown/Space/Shift+Space/+/−/0/Ctrl/Cmd+F/T/H/Esc 等；`text-selection-bar`（Copy/Clear，独立于 `selection-bar`）；搜索/目录/Page Text/书签/页面导航 sheets；页面导航器跳页、过滤、`ValueKey(pageId)`、拖拽重排+边缘自动滚动+末尾落点、只读禁用、插入笔记页背景选项（Blank/Ruled/Grid/Dotted, `insert-bg-*`）+ 位置、页面导航器删除确认（`page-delete-confirm`）；Page Text 显示当前页 `textContent` 并复制；书签列表/标签/删除；资料库作者+有效进度（0-based→1-based、损坏隐藏）/Recently opened；中英 ARB + `flutter gen-l10n` 生成代码（不手改 generated）；`error_text.dart` 映射阅读/书签错误码；`count_text.dart` 单复数。

**独立 UI 审查（`ses_d716b6403ffeliCNKsw6H5jLSO`）全部 P1/P2/P3 已修复并集成**（新增 15 个聚焦测试，`reader_ui_test.dart` 现 36 个；`flutter analyze` 干净）：
- 切换 tab/控制器时重置缩放，缩放不会泄漏到另一文档；分页平移/缩放 clamp，页面不能移出视口；
- 反向选择与点词选择手柄拖动修复；隐藏 reader chrome 使用 `ExcludeFocus` 退出键盘遍历；
- Space 仅在画布聚焦时翻页；导航键忽略按住重复且不覆盖已聚焦按钮；
- 缩放状态下手型点击可切换 chrome 并激活链接；书内链接命中仅 reader mode && book 的可见区域；
- 阅读模式保存失败显示 chip/SnackBar/重试且导航失败不假装成功；页面瓦片删除确认、插入笔记页背景选项；
- Page Text 复制失败内联显示（不被 sheet 遮挡）；深目录缩进上限 6×16 px（360 px/200%）；`pageTileSemantic` 显式 ARB 占位符元数据；
- 单复数安全语法 key `searchMatchCountText`/`annotationCountText`；错误映射含 `outline_load_failed`、`source_open_failed`、`source_unavailable`、`text_layer_too_large`、`page_reader_failed`、书签错误与 workspace/read-only/storage 码。

语义说明：Page Text 显示导入存储的 `textContent`（含 raster/EPUB 导入提取文本，可能为空；不是 OCR/实时文本层）；结构化目录/实时文本层/书内搜索/链接仅未加密矢量 PDF；外部链接仅显示 URL + Copy 弹窗，不自动打开。

---

## 3. 文件地图

### 3.1 新增源文件（代码提交 `9cb3d9d`/`5a3b3aa`）

- 原生：`packages/meowo_core/native/src/mupdf_reader.{h,cpp}`、`packages/meowo_core/native/tests/book_reader_test.cpp`
- Dart：`apps/meowo/lib/core/reader_models.dart`、`apps/meowo/lib/core/reading_preferences.dart`、`apps/meowo/lib/features/editor/reader_ui.dart`、`apps/meowo/lib/features/editor/reader_sheets.dart`
- 测试：`apps/meowo/test/{reader_models_test,reader_controller_test,reader_integration_test,reader_ui_test,performance_foundation_test,workspace_library_test,library_ui_progress_test}.dart`
- 文档：`docs/agent/plans/2026-12-19-alpha11-reading-studio.md`、`docs/agent/reports/2026-12-19-alpha11-reading-studio.md`、`docs/agent/HANDOFF.md`

### 3.2 修改源/测试文件（已包含在代码提交中）

- 原生：`CMakeLists.txt`、`src/book_ops.cpp`、`src/document_store.cpp`、`src/workspace.{h,cpp}`、`src/common/util.h`（`kCoreVersion = "1.0.0-alpha.11"`）
- Dart：`apps/meowo/pubspec.yaml`（`1.0.0-alpha.11+11`）、`apps/meowo/android/app/src/main/jniLibs/arm64-v8a/libmeowo_core.so`（新版本核心 .so）、`lib/app/{meowo_app,workspace_controller}.dart`、`lib/core/models.dart`、`lib/data/{repository,save_batch}.dart`、`lib/features/editor/{asset_cache,book_vector,canvas_view,editor_bars,editor_controller,editor_panels,editor_screen,page_painter,page_thumbnail_cache}.dart`、`lib/features/library/library_screen.dart`、`lib/l10n/{app_en.arb,app_zh.arb,error_text.dart,count_text.dart}`；`lib/l10n/generated/*` 由 `flutter gen-l10n` 生成（**不要手改生成目录**）
- 测试：`test/{core_integration_test,editor_controller_test,models_test}.dart` 扩展；`reader_ui_test.dart` 新增 15 个审查收尾测试（36 用例）
- 文档（本轮交付更新）：`README.md`、`AGENTS.md`、`docs/agent/{README,architecture,format,protocol,ux,testing,decisions}.md`、计划、报告、HANDOFF；历史 Alpha.10 报告与 archive 保留为历史（旧 Alpha.10 产物已从 `dist/` 移除）
- 产物（已更新，不由文档改）：`dist/meowo-1.0.0-alpha.11-linux-x64.tar.gz`、`dist/meowo-1.0.0-alpha.11-android-arm64.apk`、`dist/SHA256SUMS`、`dist/README.md`

### 3.3 关键参考位置

- 原生契约实现：`packages/meowo_core/native/src/book_ops.cpp`（阅读 op 编排）、`src/mupdf_reader.cpp`（outline/页文本/搜索/上限）、`src/workspace.cpp`（只读白名单/`list_settings`/`list_documents` sort）、`src/document_store.cpp`（`validate_book_payload`/`textContent`/`load_pages`/`load_page`）、`src/common/util.h`（`kCoreVersion`）。
- Dart 实现：`lib/core/reader_models.dart`、`lib/core/reading_preferences.dart`、`lib/data/repository.dart`（`collectListSettingsPages` + 阅读方法）、`lib/features/editor/editor_controller.dart`（阅读资源/选择/搜索/书签/重排/缓存）、`reader_ui.dart`/`reader_sheets.dart`、`editor_panels.dart`（PagePickerSheet）、`canvas_view.dart`（阅读手势/静态 key/painter/缩放 clamp）、`editor_screen.dart`（chrome/focus/快捷键/保存失败反馈）。
- 测试清单/覆盖：`docs/agent/testing.md` §1；交付报告：`docs/agent/reports/2026-12-19-alpha11-reading-studio.md`。

---

## 4. 最终验证与产物（已实测，2026-12-19 Linux x64）

### 4.1 门禁与测试

- `scripts/verify.sh --bench` **exit 0**：Android bridge 静态校验（`python3 scripts/check_android_bridge.py`）与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper **1/1**；完整 GTest 直接运行 **83/83 tests、8 suites**（`book_reader_test.cpp` 20 + 原 63）；`flutter gen-l10n`；`flutter analyze` **No issues found**；Flutter **218/218 All tests passed**（21 个测试文件；`reader_ui_test.dart` 36，含 15 个 UI 审查收尾测试）。
- 独立 UI 审查 `ses_d716b6403ffeliCNKsw6H5jLSO` 全部 P1/P2/P3 已关闭。

### 4.2 Release 基准（`scripts/verify.sh --bench`）

`create_500_pages_ms` 21.51；`open_500_page_doc_ms` 2.96；`load_empty_page_in_500_doc_ms` 0.29；`save_20k_strokes_ms` 528.60；`load_20k_strokes_ms` 177.36；`save_single_element_avg_ms` 5.97；`add_64mib_asset_ms` 124.07；`extract_64mib_asset_ms` 24.21；`rss_after_500_pages_mib` 12.02；`rss_after_20k_strokes_mib` / 峰值 RSS 144.65 MiB（含测试 JSON 夹具）。

### 4.3 Release 压力（`MEOWO_STRESS_BUILD=$PWD/packages/meowo_core/native/build-stress MEOWO_STRESS_BUILD_TYPE=Release scripts/stress_large_pdf.sh`，exit 0）

- 120 MiB 源（125,830,077 B）：导入 454.46 ms、render_svg 232.43 ms、导出 224.71 ms、输出 3,754 B、2 页、矢量 `svg`、`vector_pages=2`、fallback 0、峰值 RSS 14.21 MiB。
- 329 MiB 源（344,982,461 B）：导入 1,266.36 ms、render_svg 0、导出 7.71 ms、输出 12,697 B、2 页、`raster`、`fallback_reason=large_source_raster`、`fallback_pages=2`、`vector_pages=0`、峰值 RSS 14.28 MiB。

### 4.4 发布产物（`dist/`，本地构建；未 push/未发布）

- 版本：`1.0.0-alpha.11+11`，core `1.0.0-alpha.11`。
- Linux：`dist/meowo-1.0.0-alpha.11-linux-x64.tar.gz`，**41,905,097 B**，SHA256 **`b1a7615b085bd4ecf66b12ec4ac9b8f6827bb663f4c64fc170861bf94ad79ea4`**；顶层 `meowo-1.0.0-alpha.11-linux-x64/bundle/meowo`；`scripts/build_linux_app.sh` 成功；8 秒冒烟 `exit 124`（正常超时）无崩溃，日志仅 Impeller OpenGLESSDF 后端提示与无害 GTK cursor theme 提示。
- Android：`dist/meowo-1.0.0-alpha.11-android-arm64.apk`，**32,275,446 B**，SHA256 **`57b568ae419dfe18861e43bf14e3d1132445de758153276cf86d24484d1108d2`**；包名 `app.meowo`，versionCode 11 / versionName 1.0.0-alpha.11，minSdk 31 / targetSdk 36，仅 `arm64-v8a`；`libapp.so` 7,996,296 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,649,320 B；Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`；`scripts/build_android_apk.sh --verify-only` 静态校验通过（仅静态；debug 签名内部测试）。
- `dist/SHA256SUMS` 已更新；旧 Alpha.10 tar/apk 已移除。**Alpha.11 已在 x86_64 审计模拟器用临时 x86_64 APK 完成关键阅读流程 E2E（证据见 `testing.md` §5.4）；`dist` arm64 APK 仅构建+静态校验；真实 Android 真机未验证；Linux 仅冒烟。**
- 代码提交 `9cb3d9d`、`5a3b3aa`；文档/Alpha.11 发布打包提交 `cbea2ad`；最终交接回填提交为分支 HEAD 本地提交；不 push、不发布。

---

## 5. 剩余事项（main）

1. 已尝试启动的新 OpenCode 会话 `ses_d71373717ffeGYrLGlkRVwJGKl` 已按用户“不开新窗口”要求立即中断；后续由当前会话继续推进，无占位符待填。
2. 文档/Alpha.11 发布打包提交 `cbea2ad` 已完成；最终交接回填提交作为分支 HEAD 本地提交（`9cb3d9d`、`5a3b3aa`、`cbea2ad` 之后），**不 push、不发布**。
3. 不需要重跑代码门禁/构建/打包，除非主代理又修改了代码或产物；若重跑，更新 `testing.md`/报告/README/AGENTS/HANDOFF 中的实测结果并如实记录。
4. 模拟器均处于停止状态（主 `emulator-5554` 与中断 QA 会话启动的第二个 AVD `meowo-audit-b` 已停止，无 qemu/flutter_tester 残留）；AVD `meowo-audit`、`system-images;android-36;google_apis;x86_64`、`/tmp/opencode/{meowo-emulator,emulator-qa,audit-*,alpha11-avd,alpha11-qa}` 与 Alpha.11 x86_64 审计 APK/构建产物保留；需要清理时按 `docs/agent/testing.md` §5.2 手动执行。Alpha.11 关键阅读流程已在 x86_64 模拟器按 §5.4 复测；若需进一步真机验收，连接真机按 `testing.md` §4（含 Alpha.11 补充清单）执行，未执行项不得标记通过。

---

## 6. 模拟器清理指引（不在此执行）

- 当前状态：两模拟器均已停止（`emulator-5554` 主实例与 `emulator-5556` AVD `meowo-audit-b`），`adb devices` 为空，无 qemu/flutter_tester 残留；AVD `meowo-audit`（`.tools/android-avd`）、系统镜像 `system-images;android-36;google_apis;x86_64` 与 `/tmp/opencode/{meowo-emulator,emulator-qa,audit-*,alpha11-avd,alpha11-qa}` 保留。**Alpha.11 已在 x86_64 审计模拟器用临时 x86_64 APK 完成关键阅读流程 E2E（见 `testing.md` §5.4），源码自最终验证/打包后未变更，`dist/` 不受影响；真实 Android 真机未验证。**
- 清理命令与判定见 `docs/agent/testing.md` §5.2（停止 emulator、`avdmanager delete avd -n meowo-audit`、删除 AVD 目录/系统镜像/临时目录/x86_64 构建产物；检查无 `qemu-system` 残留，SDK 仅保留原有 emulator/platform-tools/build-tools/platforms/ndk）。清理前确认无其他 AVD 依赖该镜像。不要误删 `dist/` 或真实构建产物。

---

## 7. 已知限制与风险

- **未验证范围**：真实 Android 真机未验证（`dist` arm64 APK 仅构建+静态校验）；Alpha.11 已在 x86_64 审计模拟器用临时 x86_64 APK 实测关键阅读流程，但拖拽重排手势、200%/横屏人工回归、重名导出 UI、完整 SAF 取消/云盘/system viewer、压感/延迟/完整掌拒/arm64 性能/长时间稳定性、源页 PDF 回归未复测；Linux 仅 8 秒冒烟。Android 无设备时只能声称“构建 + 静态校验通过”，不能声称真机功能已验证。
- **发布**：不 push、不发布；APK 为 Android Debug 证书签名，仅内部测试，不能用于商店；无正式签名密钥；未包含完整 AGPL-3.0 文本与最终依赖许可证包。
- **阅读范围**：结构化目录/文本层/选择/书内搜索/链接仅未加密矢量 PDF（`vector=="svg"`、`book_source` 0<size≤128 MiB）；EPUB/加密/超大 PDF 走 PNG 并给不可用 `reason`/`vector_unavailable`（不尝试密码）；无 OCR/扫描图文本/批注注释搜索/跨页匹配；外部链接不自动打开；Page Text 仅显示导入存储的 `text_content`（可能为空）。
- **数据/兼容**：schema v2 不变，无新表/FTS/迁移/持久缓存/sidecar；`reading.*`/`bookmarks.*` 只存 workspace settings，不进 `.meowo` 快照；只读不写；purge best-effort 清理、trash/restore 保留；损坏设置宽容读取（书签跳过非法项）；旧 Alpha 工作区仅归档不迁移。
- **性能/缓存**：`extract_asset` 仍同步主线程；无持久索引，每次 `search_book_text` 按需扫描源 PDF（受 200 匹配/单页上限/取消保护）；文本层缓存 12 页/图片 48 张 128 MiB/缩略图 32/矢量 3 页；高亮 source-over 仅 Alpha.10 模拟器复测，真机未复测；无覆盖率/fuzz/独立安全审计。
- **UI 状态**：审查发现已全部关闭并有 15 个新测试；若后续改代码，需重新跑门禁并同步文档。本文件顶部已记录新窗口会话创建后按用户要求中断、当前会话继续推进的状态。

---

## 8. 新窗口开始清单

1. `git status --short`（应无未提交代码；最终交接回填提交后干净）、`git branch --show-current`（`feat/alpha11-reading-studio`）、`git log --oneline -8`（应看到 `cbea2ad`、`5a3b3aa`、`9cb3d9d`、`bba0a2e` 及其后的最终交接提交）。
2. `rg -n 'FINAL_HANDOFF_SESSION|<<FINAL_' README.md AGENTS.md docs/agent`：应无输出；无待回填占位符。
3. 阅读 `README.md`、`AGENTS.md`、`docs/agent/HANDOFF.md`（本文件）、`docs/agent/reports/2026-12-19-alpha11-reading-studio.md`、`docs/agent/testing.md` §1–§6。
4. 除非代码/产物被后续改动，无需重跑 `scripts/verify.sh --bench` 或构建；如需重验按 `testing.md` 命令执行并更新文档。
5. 不 push、不发布；如需清理模拟器按 `testing.md` §5.2；真实 Android 设备验收按 `testing.md` §4（未执行项保持未验证）。
