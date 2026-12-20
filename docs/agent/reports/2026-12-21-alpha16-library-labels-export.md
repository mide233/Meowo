# Alpha.16 交付报告：资料库搜索片段、PDF 页码标签与导出范围

- 日期：2026-12-21
- 版本：`1.0.0-alpha.16+16`（核心 `1.0.0-alpha.16`）
- 分支/基线：`feat/alpha11-reading-studio`，基线 Alpha.15 `9e5c794`
- 代码提交：`12c1d5d`（core：`feat(core): add library search snippets and PDF page labels for Alpha.16`，7 文件 +1,584/-5）、`1bd00ff`（app：`feat(app): add library snippets, PDF page labels and export scopes for Alpha.16`，32 文件 +4,176/-206，新建 `reader_page_labels.dart`、`pdf_export_scope.dart`、`export_scope_test.dart`）；docs/release 为随后分支 HEAD 本地提交
- 状态：**Completed / Delivered / Verified**；不 push、不发布；Alpha.16 未在 Android 模拟器或真实 Android 设备运行，真实 Android arm64 设备未验证（无设备）；Android 7 天清理 Kotlin 仍仅静态断言 + Dart 测试、未运行期验证

---

## 1. 交付范围与契约

在 **schema v2 严格不变**（无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/文档字段/设置键）与**无新增原生 op/C ABI 函数/错误码/只读白名单项/worker 方法**的前提下交付三项能力；核心仅新增两个加性协议字段（`list_documents`/`search` 可选请求 `includeSnippets`、`get_book_reader_info` 响应 `pageLabels`）并升级版本字符串为 `1.0.0-alpha.16`。Alpha.15 滚动文本选择/搜索定位/临时清理/文本框适应、Alpha.14 富 Markdown/连续滚动、Alpha.13 已存文本搜索回退/笔刷预设与最近颜色/异步附件、Alpha.12 形状/样式/多选/背景/异步资产与目录、Alpha.11 阅读工作台继续保留并回归。

### N. 原生加性字段（`12c1d5d`）

- **资料库搜索片段**：`list_documents`/`search` 新增可选布尔 `includeSnippets` 默认 false；非布尔（含空查询时）返回 `bad_request`。仅当 `includeSnippets=true` 且 trim 后查询非空、查询 ≤1024 UTF-8 字节且命中既有 catalog `documents.search_text` 时，匹配项可带 `snippets:[{before,match,after}]`（原生每文档最多 1 条）。跳过 `search_text` 开头 `title+"\n"`（仅标题命中不产生片段）；`search_text` >8 MiB 行仍正常匹配但不生成片段。匹配为字面 ASCII `A`–`Z` 大小写折叠 + 非 ASCII 精确（与 SQLite LIKE 语义一致，`%`/`_`/`\` 按字面）；控制符/Unicode 空白折叠为单空格并 trim，有效 UTF-8（非法字节清理为 FFFD）、无 NUL；片段总长 ≤160 Unicode 标量且 ≤640 UTF-8 字节、以匹配为中心、保留原大小写；查询 >1024 字节仍返回匹配但无片段。不打开 `.meowo` 页面 DB、不建临时文件/索引，只读与 worker 可用；未带 flag 的响应省略 `snippets` 键，旧客户端行为不变。
- **PDF 页码标签**：`get_book_reader_info` 始终新增 `pageLabels`（字符串数组，长度等于源 `pageCount` 或 `[]`）。仅未加密矢量 PDF（`vector=="svg"`、`book_source` 0<size≤128 MiB）、源页 ≤5000 且每标签有效 UTF-8 非空 ≤128 字节（trim 后）时，经 MuPDF `pdf_page_label(ctx,pdf,index,buf,size)`（`pdf_specifics`，在 `fz_try` 内）读取；空结果（MuPDF 1.26.3 `%z` 行为）、抛异常、超长、控制字符或 malformed 标签回退十进制 `index+1`；若所有条目均等于默认十进制则返回 `[]`。调用 MuPDF 前做迭代有界 `/PageLabels` 预检：深度 ≤32、节点 ≤4096、`/Nums` 对 ≤4096、间接对象 `(num,gen)` 环检测、校验 `/S` 为 `D/R/r/A/a`、`/P` 字符串、`/St` 1..1,000,000、`/Limits`、键严格递增且至少 1 对；畸形/环/过深/过大直接跳过自定义标签返回 `[]`，绝不使 reader info/outline 失败。不可用/加密/EPUB/raster/大源返回 `[]`；不尝试密码、不新增提取/临时文件/错误码；outline 语义不变。实际实现：`mupdf_reader.cpp` 的 `read_pdf_page_labels`/`page_labels_preflight`/`validate_page_label_entry` 与 `book_ops.cpp` 响应始终带 `pageLabels`。
- **形状/约束**：无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/设置键；无新原生 op/C ABI/错误码/白名单/worker 方法；不触碰 `meowo-open`/临时提取语义。

### D. Dart 资料库片段（`1bd00ff`）

- `core/models.dart`：不可变 `DocumentSearchSnippet {before, match, after, text}`；`DocumentSummary.snippets` 默认 `const []`，严格 `fromJson`（缺失/null → `[]`；出现须为列表且 ≤3 个 map，三条字段均为字符串且 `match` 非空；否则 `FormatException`），列表不可变，`toJson` 输出。
- `data/repository.dart`：同步与异步列表请求在 trim 查询非空时发送 `includeSnippets: true`，畸形响应抛 `MeowoException('bad_core')`。
- `app/workspace_controller.dart`：`catalogQuery` 仅在最新目录结果应用时记录；`snippetsActive = error == null && query.trim().isNotEmpty && query.trim() == catalogQuery`；打开 tab 的较新元数据合并保留 snippets；陈旧/错误/加载期间旧卡片保留但 `snippetsActive=false` 隐藏陈旧片段。
- `features/library/library_screen.dart`：卡片片段 key `ValueKey('document-snippet-${id}')`，`Text.rich` 渲染 before/match/after，maxLines 2 + 省略；match 加粗 + `tertiaryContainer/onTertiaryContainer`，普通 12 px/1.3 `onSurfaceVariant`；非激活/空/纯文本等于标题时隐藏；`Semantics(searchMatchContext(text))` + `ExcludeSemantics` 保护读屏；网格仅 `snippetsActive` 时增加 `36*textScale+10` 高度；只读工作区可用。

### L. Dart 页码标签与阅读 UI（`1bd00ff`）

- `core/reader_models.dart`：`BookReaderInfo.pageLabels` 不可变默认 `[]`，严格 fromJson（缺失/null → `[]`；列表字符串；长度 0 或 ==pageCount 且 ≤5000；否则 `FormatException`），`toJson` 输出。
- 新纯模块 `features/editor/reader_page_labels.dart`：`maxReaderPageLabels=5000`、`maxPageLabelBytes=128`；`normalizeReaderPageLabel` 拒绝不成对 UTF-16、C0/C1 控制符（含换行/制表/DEL）、trim 后空、trim 后 >128 UTF-8 字节；审查修复（P3-2）进一步拒绝仅不可见字符标签（空白/格式字符、零宽/BOM/双向控制等，经 `_hasVisibleLabelRune`；当存在其他可见字符时保留内部空白/emoji ZWJ）；规范化后重复的标签全部不可用；`ReaderPageLabelIndex` 提供源页与文档页映射，笔记页/非法/缺失返回 null。
- `features/editor/editor_controller.dart`：标签索引缓存随 reader info refresh/error/unavailable/dispose 清除；`customPageLabelForDocumentIndex(int)`/`pageLabelOrNumber(int)` 只读、不追加请求、不写设置/文档。
- 自动加载：`maybeAutoLoadReaderInfo`（P3-1 修复：不再要求 `readerMode`，仅 `isBook` 且未加载/加载中/错误）由 `ReaderBottomChrome`、`ReaderScrollView` `ReaderPageTile`、`PagePickerSheet`、`BookmarksSheet` post-frame 调用；默认数字回退。自定义标签显示于分页/滚动底栏（`readingProgressFormat(pageToken,total)`）、滚动 tile 语义、页面导航器瓦片视觉/语义、书签行、搜索分组头、目录尾部与编辑器页码指示；数字跳转 1..N 与资料库卡片保持数字；无新 ARB 键。

### E. PDF 导出范围（`1bd00ff`）

- `data/export_models.dart`：`PdfExportScope {all,current,custom,annotated,notes,bookmarked}`、`PdfExportPageSnapshot {id,isNotePage,annotationCount}` 与纯 `resolvePdfExportScope`（排序、去重、范围内；empty scope 返回空列表；custom 复用既有 `parsePageRange` 错误语义）。
- 新 `features/editor/pdf_export_scope.dart`：对话框在挂载时快照页面与书签 ID；6 个 chips（key `pdf-export-scope-{all,current,custom,annotated,notes,bookmarked}`），既有 all/current/custom 文案 + 新 annotated/note/bookmarked 计数文案；零计数禁用（custom 始终可用）；field/error/submit/cancel keys；空提交复用既有本地化 `exportRangeNoExportPages`/`no_pages`；不修改控制器/数据。
- `features/editor/editor_screen.dart`：`_exportPdfImpl` 快照页面+书签；0 页报错、1 页直接导出、>1 页打开新对话框；其余估算/`PdfExportJob`/取消/进度/发布/覆盖/只读不变；移除旧私有 `_PdfRangeDialog`。导出 PDF 仍为静态压平、无文本层。
- **ARB**：仅新增 en/zh 同步 4 键并由 `flutter gen-l10n` 生成：`searchMatchContext`（`Match context: {snippet}`/`匹配上下文：{snippet}`）、`exportAnnotatedPages`（`Annotated pages ({n})`/`有标注的页面（{n}）`）、`exportNotePages`（`Note pages ({n})`/`笔记页（{n}）`）、`exportBookmarkedPages`（`Bookmarked pages ({n})`/`已加书签的页面（{n}）`）；无页标签/新错误键。

---

## 2. 审查发现与修复闭环

独立只读审查未发现 P0/P1/P2，仅 P3，且全部修复并包含在最终代码提交 `1bd00ff` 中：

- **P3-1 自动加载 reader info 未覆盖非阅读/Annotate 模式**：`maybeAutoLoadReaderInfo` 不再要求 `readerMode`，仅检查 `isBook` 与未加载/加载中/错误；`PagePickerSheet` 等入口在 Annotate 模式的书籍也自动加载页标签；新增 reader_ui_test 回归。
- **P3-2 仅不可见字符的标签**：`normalizeReaderPageLabel` 增加 `_hasVisibleLabelRune`，拒绝仅空白/零宽/BOM/双向控制等标签并数字回退；保留含可见字符的内部空白/emoji ZWJ；补充 reader 测试。
- **P3-3 网格片段高度条件**：资料库网格额外高度仅在 `snippetsActive` 时添加（避免陈旧/错误/非搜索状态撑高卡片）；补充 library_ui_progress_test 回归。
- **文档小问题**：同步修正计划/报告/长期文档的措辞与计数；无代码语义变化。

---

## 3. 文件变更地图

- 原生（`12c1d5d`，7 文件 +1,584/-5）：`packages/meowo_core/native/src/{workspace.cpp,mupdf_reader.cpp,mupdf_reader.h,book_ops.cpp,common/util.h}`、`tests/{workspace_test.cpp,book_reader_test.cpp}`。
- Dart/Android/配置/测试（`1bd00ff`，32 文件 +4,176/-206）：
  - Android 核心库副本：`apps/meowo/android/app/src/main/jniLibs/arm64-v8a/libmeowo_core.so`（11,673,400 B）。
  - 新增 Dart：`apps/meowo/lib/features/editor/{reader_page_labels.dart,pdf_export_scope.dart}`。
  - 修改 Dart：`lib/app/workspace_controller.dart`、`lib/core/{models.dart,reader_models.dart}`、`lib/data/{export_models.dart,repository.dart}`、`lib/features/editor/{editor_bars.dart,editor_controller.dart,editor_panels.dart,editor_screen.dart,reader_scroll_view.dart,reader_sheets.dart,reader_ui.dart}`、`lib/features/library/library_screen.dart`。
  - 本地化：`apps/meowo/lib/l10n/{app_en,app_zh}.arb`、`lib/l10n/generated/{app_localizations,app_localizations_en,app_localizations_zh}.dart`（仅 `flutter gen-l10n` 生成，不手改）。
  - 版本：`apps/meowo/pubspec.yaml`（`1.0.0-alpha.16+16`）。
  - 测试：新增 `apps/meowo/test/export_scope_test.dart`；扩展 `core_integration_test.dart`、`l10n_test.dart`、`library_ui_progress_test.dart`、`models_test.dart`、`reader_controller_test.dart`、`reader_integration_test.dart`、`reader_models_test.dart`、`reader_ui_test.dart`、`workspace_library_test.dart`。
- 文档（本轮）：`README.md`、`AGENTS.md`、`docs/agent/{README,architecture,format,protocol,ux,testing,decisions,HANDOFF}.md`、`docs/agent/plans/2026-12-21-alpha16-library-labels-export.md`、本报告。
- 产物（由 main 构建/更新，不在 docs 编辑范围）：`dist/meowo-1.0.0-alpha.16-linux-x64.tar.gz`、`dist/meowo-1.0.0-alpha.16-android-arm64.apk`、`dist/SHA256SUMS`、`dist/README.md`；旧 Alpha.15 二进制已移除。

---

## 4. 测试与最终验证（2026-12-21，Linux x64 本机）

### 4.1 全量门禁

- `scripts/verify.sh --bench` **exit 0**，日志 `/tmp/opencode/alpha16-verify.log`：
  - Android bridge 静态校验与脚本 `bash -n` 通过（`check_android_bridge.py` 既有 staged 清理断言保持，无新脚本断言需求）；
  - C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **108/108 tests、8 suites**：Workspace **26**、DocumentStore **7**、AssetStore **6**、BookImport **11**、BookExport **11**、MupdfImport **3**、MupdfExport **7**、BookReader **37**（Workspace +5、BookReader +6）；
  - `flutter gen-l10n` 成功；`flutter analyze` **No issues found**；
  - Flutter **486/486 All tests passed、28 个测试文件**：新增 `export_scope_test.dart`（纯范围解析、对话框 6 chips/计数/禁用/选择/取消/不可变快照/readOnly/360@200%/横屏/语义/l10n）；扩展 `models_test.dart`（snippet 严格解析/不可变/序列化）、`core_integration_test.dart`（真实 FFI snippets/只读/畸形响应）、`workspace_library_test.dart`（catalogQuery/snippetsActive/陈旧/错误/合并）、`library_ui_progress_test.dart`（片段高亮/隐藏标题/网格高度/360@200%/只读/陈旧）、`reader_models_test.dart`（`pageLabels` 严格解析/长度/上限/序列化）、`reader_controller_test.dart`（规范化/重复/控制/不可见字符/超长/笔记页映射/刷新/generation/dispose/只读/自动加载 helper/显示）、`reader_integration_test.dart`（真实 FFI PageLabels）、`reader_ui_test.dart`（分页/滚动底栏/页面导航/书签/搜索分组/目录/编辑器页码、自动加载、Annotate 模式、只读、360@200%/横屏、数字跳转/回退）、`l10n_test.dart`（4 新键 en/zh 一致）。

### 4.2 Release 基准（`scripts/verify.sh --bench` / `scripts/bench.sh`）

| 指标（JSON 字段） | 结果 |
|---|---:|
| `add_64mib_asset_ms` | 116.809342 ms |
| `create_500_pages_ms` | 20.652863 ms |
| `extract_64mib_asset_ms` | 22.949896 ms |
| `load_20k_strokes_ms` | 176.647902 ms |
| `load_empty_page_in_500_doc_ms` | 0.268145 ms |
| `open_500_page_doc_ms` | 2.824902 ms |
| `save_20k_strokes_ms` | 496.493412 ms |
| `save_single_element_avg_ms` | 5.9370731 ms |
| `rss_after_500_pages_mib` | 11.984375 MiB |
| `rss_after_20k_strokes_mib` / `peak_rss_mib` | 144.62109375 MiB |

判读：数值为 Linux x64 本机 release 基准（峰值 RSS 含测试 JSON 夹具），不替代 Android 真机性能验收；Alpha.16 未改导出/渲染热路径。

### 4.3 Release 大 PDF 压力（`scripts/stress_large_pdf.sh` exit 0，日志 `/tmp/opencode/alpha16-stress.log`）

| 场景 | 120 MiB 矢量 PDF | 329 MiB PDF（PNG 回退） |
|---|---:|---:|
| `source_bytes` | 125,830,077 | 344,982,461 |
| `import_ms` | 450.749348 | 1165.968012 |
| `render_svg_ms` | 213.073816 | 0 |
| `get_page_ms` | 0.23756 | 0.251163 |
| `export_ms` | 210.684684 | 7.346929 |
| `exported_pages` | 2 | 2 |
| `fallback_pages` | 0 | 2 |
| `output_bytes` | 3,754 | 12,697 |
| `pages` | 2 | 2 |
| `peak_rss_mib` | 14.34765625 | 14.484375 |
| `svg_bytes` | 7,895 | 0 |
| `vector` | `svg` | `raster` |
| `vector_fallback_reason` | `""` | `large_source_raster` |
| `vector_page_available` | true | false |
| `vector_pages` | 2 | 0 |

---

## 5. 构建产物与分发状态（`dist/`，本地构建，未 push/未发布）

- 版本 `1.0.0-alpha.16+16` / core `1.0.0-alpha.16`；旧 Alpha.15 二进制已移除；`dist/SHA256SUMS` 更新且 `sha256sum -c` 通过；`dist/README.md` 由 main 重写；二进制被 `.gitignore` 忽略，发布提交只跟踪 `dist/README.md` 与 `dist/SHA256SUMS`。
- **Linux**：`dist/meowo-1.0.0-alpha.16-linux-x64.tar.gz`，**42,099,227 B**，SHA256 **`22918bbde80f63f51481e24d8d96cb21e011652ec06075e11288c5ae563b8f32`**；顶层 `meowo-1.0.0-alpha.16-linux-x64/bundle/meowo`；构建日志 `/tmp/opencode/alpha16-build-linux.log`；解压 `/tmp/opencode/meowo-alpha16-smoke` 后 `timeout 8s bundle/meowo` 退出 124（正常超时）无崩溃，日志 `/tmp/opencode/meowo-alpha16-smoke.log` 仅 Impeller OpenGLESSDF 与 GTK 光标主题消息；**仅 8 秒冒烟，非完整人工交互验收**。
- **Android**：`dist/meowo-1.0.0-alpha.16-android-arm64.apk`，**32,694,042 B**，SHA256 **`f2a4b72ba435274d87fe05715aa35c5914ce13a5b4c3100d5e190054f7404df3`**；包名 `app.meowo`，versionCode **16** / versionName **1.0.0-alpha.16**，compileSdk 36 / minSdk 31 / targetSdk 36，仅 `arm64-v8a`；`.so`：`libapp.so` 8,389,512 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,673,400 B；Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`（SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`、MD5 `85c9628a7275923d0f30d6a55b812e63`）；`scripts/build_android_apk.sh --verify-only` 通过（仅静态校验；debug 签名内部测试，不能用于商店）；构建日志 `/tmp/opencode/alpha16-build-android.log`。**未安装运行**。

---

## 6. 完成状态、已知限制与交接

- **完成**：N/D/L/E 全部落地、独立审查 P3 修复与测试闭合、全量门禁/基准/压力/构建/静态校验通过；文档（README/AGENTS/docs/agent/计划/本报告/HANDOFF）同步；D-049 标为历史/已被取代，新增 D-050；本地分阶段提交，不 push、不发布。
- **未验证/残余**：
  - **Alpha.16 未在 Android 模拟器或真实 Android 设备运行**；真实 Android arm64 设备未验证（无设备）；`dist/` arm64 APK 仅构建+静态校验，未安装运行；Linux 仅 8 秒冒烟，未完整人工交互验收；Alpha.11 x86_64 审计模拟器 E2E 仅历史（`testing.md` §5.4），不覆盖 Alpha.16；Android 7 天清理 Kotlin 仍仅静态断言 + Dart 测试，未运行期验证。
  - **资料库片段**：仅基于 catalog `documents.search_text`（不打开页 DB、无来源页码/来源定位）；仅 ASCII `A`–`Z` 大小写折叠（非 ASCII 精确）、字面量匹配（`%`/`_`/`\` 非通配）；跳过标题回显；`search_text` >8 MiB 行不生成片段；每文档最多 1 条、总长 ≤160 标量/≤640 字节；查询 >1024 UTF-8 字节返回匹配但无片段；无 OCR；畸形片段响应 `bad_core`。
  - **PDF 页码标签**：仅未加密矢量 PDF（`vector=="svg"`、`book_source` 0<size≤128 MiB）且 ≤5000 页、每标签 trim 后 ≤128 UTF-8 字节；重复规范化标签、仅不可见字符标签、空/控制/畸形标签、异常或全部默认十进制回退数字；畸形/环/过深/过大 `/PageLabels` 树跳过自定义标签 `[]` 且不影响 reader info/outline；资料库卡片与数字跳转 1..N 保持数字；标签不持久化、不写 `.meowo`/settings；无新 ARB 键。
  - **导出范围**：新增 annotated/notes/bookmarked 范围仅 UI 选择与既有导出管线复用；PDF 仍静态压平无文本层；custom 范围沿用既有解析与错误文案；`_PdfRangeDialog` 移除由新对话框替代；估算/覆盖/取消/只读不变。
  - **保留限制**：Alpha.15 滚动文本选择仍仅单页锚点（跨页选择与手柄自动滚动延后）、搜索定位仅活动命中/25% 阅读线/空高亮回退页顶、`meowo-open`/Android staged 清理 best-effort 7 天/跨进程竞态/失败目录保留至 7 天/未运行期验证、文本框适应显式不改样式高度；Alpha.14 富 Markdown 无 WYSIWYG/可点击链接/任务/内嵌图片/网络/高亮/LaTeX/表格网格/PDF 文字层；阅读工作台/已存文本回退无 OCR/跨页匹配/高亮（回退）；无 Windows 工程；无覆盖率/fuzz/独立安全审计/完整 TalkBack/键盘审计；未包含完整 AGPL-3.0 文本与最终依赖许可证包。
- **交接**：见 `docs/agent/HANDOFF.md`、`docs/agent/plans/2026-12-21-alpha16-library-labels-export.md`、`docs/agent/testing.md`、`docs/agent/decisions.md`（D-050；D-049 历史）。
