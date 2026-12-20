# 测试与验收（Testing）

## 1. 自动化门禁

统一入口：

```bash
scripts/verify.sh          # 校验 Android 文件桥静态约束 + scripts/test_all.sh
scripts/verify.sh --bench  # 额外运行 Release 基准
```

`scripts/verify.sh` 只接受 `--bench`（未知参数报错退出），先运行 `python3 scripts/check_android_bridge.py`，再执行 `scripts/test_all.sh`：

1. `scripts/build_core_linux.sh Debug`（CMake + Ninja，需 `.tools/mupdf` 或 `MEOWO_MUPDF_ROOT`）
2. `ctest --test-dir packages/meowo_core/native/build --output-on-failure`
3. `flutter gen-l10n`
4. `flutter analyze`（必须零问题）
5. `MEOWO_CORE_LIB=... flutter test`

### 1.0 Alpha.13 最终结果（2026-12-20，`scripts/verify.sh --bench` exit 0，Linux x64 本机）

- Android bridge 静态校验（`python3 scripts/check_android_bridge.py`）与脚本 `bash -n` 通过；日志 `/tmp/opencode/alpha13-verify.log`。
- C++ Debug 构建成功；CTest wrapper **1/1** 通过；直接 GTest **97/97 tests、8 suites**：
  - Workspace **21**（Alpha.11 的 18 + Alpha.12 新增 3 个 worker 只读回退测试）
  - DocumentStore **7**、AssetStore **6**、BookImport **11**、BookExport **11**、MupdfImport **3**、MupdfExport **7**、BookReader **31**（Alpha.11 的 20 + Alpha.13 新增 11 个已存文本/`mode` 搜索回退测试）。
- `flutter gen-l10n` 成功；`flutter analyze` **No issues found**。
- Flutter **309/309 All tests passed，24 个测试文件**（Alpha.12 基线 23 个 + Alpha.13 新增 `editor_preferences_test.dart` 并扩展 `study_controller_test`、`study_ui_test`、`reader_controller_test`、`reader_integration_test`、`reader_models_test`、`reader_ui_test`、`core_integration_test`）。
- 版本与提交：`1.0.0-alpha.13+13` / 核心 `1.0.0-alpha.13`；分支 `feat/alpha11-reading-studio`，基线 Alpha.12 `f474fd4`（Alpha.12 链 `f79c07c` core、`409d2f2` app、`aeac5ca` docs、`f474fd4` release）；Alpha.13 代码提交 `ca65f51`（core）、`e4a6d87`（app）；docs/release 为随后分支 HEAD 本地提交（未 push、未发布）。
- **Alpha.13 未在 Android 模拟器或真实 Android 设备运行**；真实 Android 设备未验证（无设备）；`dist/` arm64 APK 仅构建+静态校验。Alpha.11 历史 x86_64 审计模拟器 E2E（§5.4）与 Alpha.12 历史验证仅历史，不覆盖 Alpha.13。
- 测试分布说明：Widget 测试使用 `test_helpers.dart` 的 `SyncCatalogRepository`（及 UI 测试自定义子类）同步执行目录读取，避免 FakeAsync 与 `Isolate.run` 卡顿；生产代码仍走异步 worker，并由 `workspace_library_test`/`core_integration_test` 等覆盖。Alpha.13 `AttachmentsSheet` widget 测试使用可控 fake repository/Completer 避免 FakeAsync 下 Isolate。

**历史 Alpha.12 最终结果（2026-12-20，`scripts/verify.sh --bench` exit 0；不是 Alpha.13 结果）**：

- Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper 1/1；GTest **86/86（8 套件：Workspace 21、BookReader 20）**；`flutter gen-l10n` 成功；`flutter analyze` No issues found；Flutter **278/278（23 个测试文件）**（含 `study_geometry_test`、`study_controller_test`、`study_ui_test`）；缓存/异步/目录等覆盖见下文历史行。Release 基准/压力/构建产物见历史报告 `reports/2026-12-20-alpha12-study-pro.md`。

**历史 Alpha.11 最终结果（2026-12-19，`scripts/verify.sh --bench` exit 0；不是 Alpha.13 结果）**：

- Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper 1/1；GTest 83/83（8 套件，`book_reader_test` 20）。
- `flutter gen-l10n` 成功；`flutter analyze` No issues found；Flutter 218/218（实际 **20** 个测试文件；旧文档记录的“21 个测试文件”为历史误差；`reader_ui_test` 36，含 UI 审查收尾 15 个聚焦测试）。
- 独立 UI 审查 `ses_d716b6403ffeliCNKsw6H5jLSO` 全部 P1/P2/P3 修复已集成（详见 `ux.md` §3 与 Alpha.11 报告）。历史 Alpha.10（`1.0.0-alpha.10+10`，2026-12-19）`scripts/verify.sh` exit 0：GTest/CTest 63/63（7 套件）、analyze 零问题、Flutter 86/86、bridge 通过。

### 1.1 C++ 测试分布（`packages/meowo_core/native/tests/`；Alpha.13 最终 97 用例/8 套件）

| 文件（Alpha.13 用例数） | 覆盖 |
|---|---|
| `workspace_test.cpp`（**21**；Alpha.12 新增 3，Alpha.11 为 18） | 文档生命周期/文件夹/批量/回收站、设置/搜索/目录重建、标题 UTF-8 安全截断、只读第二实例、旧工作区归档、快照导出与覆盖保护、非法 UTF-8/深层 JSON/序列化错误码、严格字段类型与 NUL 路径、同句柄并发 invoke、忙碌探测不归档、worker 不创建/归档、归档含 journal 与失败回滚、purge/empty_trash 删除失败保留 catalog/文件、损坏文档保留 catalog 元数据、只读目录/WAL 文档读取、导出目标拒绝目录/符号链接与相对路径、发布失败保留旧目标与 no-replace；**Alpha.12 新增 3 用例**：只读目录下 worker 打开回退严格只读（读取/提取可用、写操作 `workspace_read_only`、不改文件/不产生 `-wal/-shm`/不归档）、可写工作区 worker 仍可写、缺失/损坏/缺失 documents/被占用工作区保留错误码且不创建/归档 |
| `document_store_test.cpp`（7） | 实体批次保存/更新/删除、顺序不变量、层上限、分页/无限页/非 book 禁笔记页、畸形请求、正文编辑与搜索、损坏 schema/元数据/行数拒绝、缺失顺序 ID 与严格类型批次原子拒绝（维度/索引/引用/点） |
| `asset_store_test.cpp`（6） | 5 MiB 流式写入/提取逐字节校验、引用保护（元素与 Markdown 链接）、512 MiB 超限拒绝、目录/FIFO/设备源拒绝与 0 字节文件、提取保留已有目标并拒绝特殊目标/损坏清理（`asset_corrupt` 正/负路径：正常提取与元数据不一致拒绝并保留旧目标、清理临时文件）、并发写引用与 delete_asset 原子性 |
| `book_import_test.cpp`（11） | PDF 探测/导入/搜索/SVG 渲染、5 MiB 源流式校验、>128 MiB 元数据回退、EPUB 固定页与源保留、Markdown 导入、书籍源页不可变/笔记页插入、加密 PDF 密码与回退、目录/FIFO/非法 UTF-8/错误字段类型拒绝、按内容识别 PDF/EPUB 与非法 pageIndexes、源页正文/textContent 拒绝但批注元素允许 |
| `book_export_test.cpp`（11） | 源页矢量几何与去文字层、矢量笔迹/高亮路径、旋转裁剪页叠加层/笔迹方向、普通页叠加层在笔迹下、PNG 回退方向、笔记页实际页码、无限画布 region 偏移、缺失叠加层警告、覆盖/取消/进度、非法范围、特殊目标拒绝/取消保留已有目标/参数校验/无效叠加层警告 |
| `mupdf_import_test.cpp`（3） | 长 UTF-8 标题/作者（>512 字节）不截断码点、owner-only 加密标记 encrypted 并回退 raster、Unicode 输出目录/进度文件 |
| `mupdf_export_test.cpp`（7） | 可见注释/表单外观压平、空叠加层警告（核心导出+直接 builder）、直接 builder 页内取消不产生目标、损坏源回退存储 PNG、最后一页取消不覆盖已有目标、重复矢量导出缓冲/堆增长回归（glibc） |
| `book_reader_test.cpp`（**31**；Alpha.13 新增 11） | 既有 20（Alpha.11 新增，Alpha.12 保留）：嵌套/中文 UTF-8/外部/无目标/有界 outline 与环检测/深度 32/节点上限、`outline_load_failed` 与真实无目录空数组；旋转+CropBox+UserUnit 文本 quad/链接 rect display 坐标顺序；EPUB/加密/大源/缺失/损坏源不可用原因且不尝试密码；阅读参数严格性（1..8 互异严格整数、bool/浮点/字符串/重复/越界/空/超 8、query UTF-8/NUL/空白/超长/缺省、offset/prefix、非法 book_json、textContent 类型/UTF-8/256 KiB/省略保留/读取防御）；页 JSON 4 MiB/字符/链接上限与 `text_layer_too_large`/`page_reader_failed` 失败继续；搜索跨行/大小写/全角/跨页不匹配/取消与临时清理/200 vs 201 截断/畸形内容流单页失败；`list_settings` prefix/offset/500/501/排序/严格类型；`sort=opened` 与 NULL/同值稳定序；`annotationCount`/`textContent` 读写；只读与 worker 模式成功且无工作区创建/脏数据。**Alpha.13 新增 11**：`StoredTextSearchFallsBackForUnqualifiedSources`（EPUB/加密删除源资产仍成功且不创建临时目录、大文件/缺源回退、无文本 `vector_unavailable` 消息 `Book has no stored searchable text`）、`StoredTextSearchReportsUnavailableWithoutSearchableText`、`StoredTextSearchOrdersPagesExcludesNotesAndSkipsIndexes`（源顺序/排除笔记页/跳过非法负越界 `source_index`）、`StoredTextSearchFoldsLinesLiteralsCaseAndDirtyUtf8`（Unicode 空白/控制符折叠、ASCII-only 大小写、字面 `%`/`_`/正则、页内跨行不跨页、NULL/非法 UTF-8/256 KiB 截断）、`StoredTextSearchBuildsBoundedSnippets`（≤160 标量/≤640 B/居中保留大小写/无 NUL/UTF-8 安全）、`StoredTextSearchCapsMatchesAndDetectsTruncation`（200 vs 201）、`AutoSearchKeepsQualifiedSourceErrors`（元数据合格后源打开/渲染错误保留且不静默回退）、`StoredTextSearchCancelsAndLeavesNoTempFiles`（取消清空 matches 带 mode、无临时文件）、`StoredTextSearchCancelsMidFoldAndMidMatchDeterministically`（内部确定性取消钩子，折叠/匹配中检查）、`ValidatesSearchModeAndKeepsLegacyVectorBehavior`（非法 mode/默认 vector 行为不变/响应 mode）、`StoredTextSearchWorksInReadOnlyAndWorkerModes`（只读/worker 句柄） |
| `helpers.cpp` | 测试 PDF/加密 PDF/PNG 夹具、MuPDF 渲染/文本/内容采样、流式资产比对、测试 DB 元数据/书籍 JSON 修改 |
| `bench.cpp` | 500 页打开/加载、20k 笔迹保存/加载、单元素保存平均耗时、64 MiB 资产写/读、峰值 RSS |
| `stress_pdf.cpp` | 大 PDF 导入/首屏/矢量渲染/导出耗时与峰值 RSS（配合 `scripts/stress_large_pdf.sh`） |

> `meowo_core_tests` 单个可执行包含 **8 套件共 97 个 GTest 用例**（21+7+6+11+11+3+7+31）；`ctest` 通过 `meowo_core_tests` 包装器运行（wrapper 1/1 通过）。Alpha.13 最终 97/97；历史 Alpha.12 为 86/86（book_reader 20），Alpha.11 为 83/83（workspace 18、book_reader 20）。

### 1.2 Dart 测试分布（`apps/meowo/test/`；Alpha.13 最终 **309/309，24 个测试文件**）

**Alpha.13 新增/扩展覆盖**：

| 文件 | Alpha.13 覆盖 |
|---|---|
| `editor_preferences_test.dart`（新增） | `editor.recentColors` 紧凑 JSON v1 编解码（`colorToHex` 小写、最大 8、≤256 字节、非不透明/重复/超限拒绝返回 null）；宽容解码 NULL/损坏/错误版本/类型/非法 hex/重复保留首次/截断 8；控制器初始化加载 best-effort（只读允许、错误忽略）；`setActiveColor` 记录移到最前/去重/截断 8、已首位不重复写、只读不写、设置写失败吞掉不影响颜色生效/保存状态/pending/历史/undo/notice；非不透明颜色不插入/不持久化；`applyBrushPreset` 只更新槽位颜色宽度、不切工具/shapeKind、保留压力曲线/待保存/历史/保存状态、不写最近颜色 |
| `study_controller_test.dart`（扩展） | 笔刷预设（笔/荧光笔/形状槽位语义、不切工具、不改曲线/历史/pending/SaveStatus）、最近颜色（初始化加载/只读/持久化失败/去重/8 色上限/非不透明忽略）、既有形状/样式/多选/排列/背景/异步提取/缩略图回归 |
| `study_ui_test.dart`（扩展） | 调色板对话框（标题 `penColor`、按工具显示笔/荧光笔/形状预设、`brush-preset-*` key、最近颜色区与 `recent-color-<hex>`、原 `color-swatch-<hex>` 保留、无新增可见 `pt` 文本/语义宽度、本地化色名、48 px/Wrap/360@200% 滚动/横屏、await 后 mounted/disposed、只读不持久化）；异步附件面板（初始加载/保留旧行/错误重试/生成丢弃陈旧/添加 busy+unmount/删除确认取消/引用禁用/成功刷新/`asset_in_use` 保留/`save_failed` 阻止/flush 后删除/重复点击/打开重复守卫/错误恢复/`meowo-open` 临时目录保留）；既有形状/样式/多选/背景/唯一 tooltip/key 回归 |
| `reader_models_test.dart`（扩展） | `BookSearchMode` wire `vector`/`stored_text`、`BookSearchResult.mode` 默认 vector/缺失/null 视为 vector/非法值抛异常/`textOnly`/`toJson` 输出 `mode`、空 quads 匹配合法解析 |
| `reader_controller_test.dart`（扩展） | 仓库 `searchBookText` 发送 `mode:'auto'`；`textOnly` 结果状态/匹配计数/源页映射/活跃索引/上一/下一/跳转/保存失败阻止导航；空 quads 不影响匹配计数/映射/导航/不抛异常；既有伪仓库补 `listAssetsAsync`/`deleteAssetAsync` |
| `reader_integration_test.dart`（扩展） | 真实 FFI 加密/非矢量搜索回退（`mode:'auto'` 返回 `mode:'stored_text'`/空 quads）、只读工作区/worker 搜索、既有矢量搜索断言 `mode:'vector'` |
| `reader_ui_test.dart`（扩展） | 搜索面板非矢量书可输入（移除早期 `readerInfo.available` 门）；`stored_text` 内联 `book-search-text-only-notice` 提示与导航 SnackBar `searchTextOnlyNotice`；空 quads 不绘制高亮/不异常；矢量搜索无提示且保持高亮；无存储文本仍走不可用+OCR 说明；目录面板仍仅矢量可用；360/200% 与 canvas/static Picture 稳定；ARB 键一致性 |
| `core_integration_test.dart`（扩展） | 真实 FFI `listAssetsAsync`（引用标记/列表）、`deleteAssetAsync`（被引用 `asset_in_use`/移除元素后删除/重复删除 `asset_not_found`）、只读第二实例 list 成功/delete 前置 `workspace_read_only` 且资产保留；畸形响应解析矩阵（`parseAssetListResponse`/`validateDeleteAssetResponse` → `bad_core` 并映射，覆盖重复 id/类型/引用计数/可选字段/pageIndex/删除 id/deleted 标志）；既有提取/目录测试回归 |

**Alpha.12 历史测试文件（保留运行）**：新增 `study_geometry_test.dart`、`study_controller_test.dart`、`study_ui_test.dart`；扩展 `core_integration_test.dart`（`extractAssetAsync`）、`models_test.dart`、`performance_foundation_test.dart`、`workspace_library_test.dart`、`library_ui_progress_test.dart`、`reader_controller_test.dart`/`test_helpers.dart`。Alpha.12 历史最终 **278/278 All tests passed（23 个测试文件）**。

**Alpha.11 历史测试文件（保留运行）**：`models_test`、`core_integration_test`、`editor_controller_test`、`workspace_controller_test`、`pdf_export_job_test`、`app_widget_test`、`l10n_test`、`audit_dart_fixes_test`、`audit_ui_canvas_test`、`audit_ui_dialog_test`、`audit_ui_editor_test`、`audit_ui_library_test`、`audit_ui_unit_test`、`reader_models_test`、`reader_controller_test`、`reader_integration_test`、`reader_ui_test`（Alpha.11 审查收尾 15 个聚焦测试，历史 36）、`performance_foundation_test`、`workspace_library_test`、`library_ui_progress_test`。Alpha.11 历史报告记录最终 **218/218 All tests passed**（实际 20 个测试文件；旧文档的“21 文件”为历史记录误差）。

测试不依赖网络、真实用户目录或外部 PDF 生成器；`packages/meowo_core/native/tests/fixtures/sample.epub` 与 `apps/meowo/test/fixtures/encrypted.pdf` 为已提交的小 fixture；C++ 测试中加密/注释 PDF/PNG 夹具由 `helpers.cpp` 运行时生成，不提交大 fixture。

## 2. 基准与压力测试

> 以下为 **Alpha.13 最终实测数据**（Release，Linux x64，本机，2026-12-20）；`scripts/verify.sh --bench` 与 `scripts/stress_large_pdf.sh` 均已运行且 exit 0（日志 `/tmp/opencode/alpha13-verify.log`、`/tmp/opencode/alpha13-stress.log`）。Linux 数值不替代 Android 真机性能验收。

### 2.1 核心基准：`scripts/verify.sh --bench` / `scripts/bench.sh`

Release 构建 `meowo_core_bench`（尊重 `MEOWO_MUPDF_ROOT`/`MEOWO_BENCH_BUILD`），在临时资料库中执行并打印 JSON。Alpha.13 最终结果：

| 指标（JSON 字段） | 结果 |
|---|---:|
| 创建 500 页（批量）`create_500_pages_ms` | 20.768201 ms |
| 打开 500 页文档 `open_500_page_doc_ms` | 3.089816 ms |
| 加载 500 页文档中的空页 `load_empty_page_in_500_doc_ms` | 0.366227 ms |
| 保存 20k 笔迹页（批量）`save_20k_strokes_ms` | 508.003384 ms |
| 加载 20k 笔迹页 `load_20k_strokes_ms` | 177.012646 ms |
| 保存单条元素平均 `save_single_element_avg_ms` | 5.9983761200000005 ms |
| 写入 64 MiB 资产（流式）`add_64mib_asset_ms` | 122.432726 ms |
| 提取 64 MiB 资产（流式）`extract_64mib_asset_ms` | 24.239996 ms |
| 500 页后 RSS `rss_after_500_pages_mib` | 11.9296875 MiB |
| 20k 笔迹后 RSS `rss_after_20k_strokes_mib` / 峰值 `peak_rss_mib` | 144.4453125 MiB（含 20k 笔迹 JSON 夹具） |

判读：20k 笔迹单页加载/保存与 64 MiB 资产流式在处理时间内完成；峰值 RSS 主要来自基准进程同时持有完整 JSON 测试数据，而非核心拷贝。Android 真机数值仍需实测。另有 `apps/meowo/test/performance_foundation_test.dart` 的单元/微基准（信息性，非门禁阈值）。

### 2.2 大 PDF 压力：`scripts/stress_large_pdf.sh`

`gen_padded_pdf.py` 流式生成 2 页合法矢量 PDF（大注释填充），脚本总会重新构建 `meowo_stress_large_pdf` 并在独立临时资料库运行。Alpha.13 Release 运行（exit 0，日志 `/tmp/opencode/alpha13-stress.log`）：

| 场景 | 120 MiB 矢量 PDF | 329 MiB PDF |
|---|---:|---:|
| `source_bytes` | 125,830,077 | 344,982,461 |
| `import_ms` | 434.84242 | 1151.195197 |
| `render_svg_ms` | 224.473351 | 0 |
| `get_page_ms` | 0.253928 | 0.243266 |
| `export_ms` | 213.767712 | 7.485884 |
| `exported_pages` | 2 | 2 |
| `pages` | 2 | 2 |
| `vector` | `svg` | `raster` |
| `vector_pages` | 2 | 0 |
| `vector_fallback_reason` | — | `large_source_raster` |
| `vector_page_available` | true（矢量页可用） | false |
| `fallback_pages` | 0 | 2 |
| `svg_bytes` | 7,895 | 0 |
| `output_bytes` | 3,754 | 12,697 |
| `peak_rss_mib`（`rss_after_import`/`rss_after_svg` 同） | 14.1640625 | 14.2734375 |

这些是 Linux x64 进程峰值内存（核心在同一进程内）；证明源文件体积与峰值内存解耦，但不替代 Android 真机验证。

### 2.3 历史基准/压力（**不是 Alpha.13 结果**）

- **Alpha.12 历史（2026-12-20）**：`create_500_pages_ms` 21.229504、`open_500_page_doc_ms` 2.806433、`load_empty_page_in_500_doc_ms` 0.271363、`save_20k_strokes_ms` 498.5224、`load_20k_strokes_ms` 179.040113、`save_single_element_avg_ms` 5.96517038、`add_64mib_asset_ms` 131.469532、`extract_64mib_asset_ms` 26.465166、`rss_after_500_pages_mib` 12.01171875、峰值 RSS 144.5546875 MiB；压力 120 MiB 导入 432.669085 ms/SVG 渲染 229.51688 ms/导出 221.438897 ms/峰值 14.1796875 MiB，329 MiB 导入 1,102.388142 ms/PNG 回退 7.5389 ms/峰值 14.296875 MiB。详见 [Alpha.12 报告](reports/2026-12-20-alpha12-study-pro.md)。
- **Alpha.11 历史（2026-12-19）**：`create_500_pages_ms` 21.51、`open_500_page_doc_ms` 2.96、`load_empty_page_in_500_doc_ms` 0.29、`save_20k_strokes_ms` 528.60、`load_20k_strokes_ms` 177.36、`save_single_element_avg_ms` 5.97、`add_64mib_asset_ms` 124.07、`extract_64mib_asset_ms` 24.21、`rss_after_500_pages_mib` 12.02、峰值 RSS 144.65 MiB；压力 120 MiB 导入 454.46 ms/导出 224.71 ms/峰值 14.21 MiB，329 MiB 导入 1,266.36 ms/PNG 回退 7.71 ms/峰值 14.28 MiB。历史 Alpha.10 数据见历史报告。详见 [Alpha.11 报告](reports/2026-12-19-alpha11-reading-studio.md)。

## 3. 构建与静态校验

```bash
# 准备 MuPDF 1.26.3（Linux 静态库；默认需要 Android NDK，纯 Linux 可加 --skip-android）
scripts/build_mupdf.sh [--skip-android]
# 环境：MEOWO_MUPDF_ROOT（默认 .tools/mupdf/mupdf-1.26.3-source）、
#       MEOWO_MUPDF_CACHE_DIR / MEOWO_MUPDF_ARCHIVE / 可选 MEOWO_MUPDF_SHA256

# Linux
scripts/build_linux_app.sh      # 需 readelf；打包脚本递归复制非系统依赖并检查 ldd 未解析库
# 冒烟（超时退出 124 为正常）
SMOKE=$(mktemp -d); cd apps/meowo/build/linux/x64/release/bundle
MEOWO_LIBRARY="$SMOKE/library" timeout 8 ./meowo; echo $?

# Android arm64（需要 SDK/NDK 28.2.13676358/JDK 17+）
ANDROID_HOME=... JAVA_HOME=... scripts/build_android_apk.sh
# 或在构建后单独静态校验任一 APK：
ANDROID_HOME=... scripts/build_android_apk.sh --verify-only <apk>
# 脚本内部会执行 aapt dump badging + unzip 校验，不再手工只 head -5
```

Android APK 静态校验（`scripts/build_android_apk.sh` / `scripts/check_android_bridge.py`）检查：

- 包名 `app.meowo`；versionCode/versionName 与 `apps/meowo/pubspec.yaml` 一致（Alpha.13 实际为 versionCode `13` / versionName `1.0.0-alpha.13`）；`minSdk 31`、`targetSdk 36`、`compileSdk 36`（构建环境 Flutter 配置）；debug 证书签名。
- `native-code` **仅 `arm64-v8a`**；APK 的 `lib/` 条目全部位于 `lib/arm64-v8a/`；精确 `.so` 集合为 `libapp.so`、`libdartjni.so`、`libflutter.so`、`libmeowo_core.so`。
- `scripts/check_android_bridge.py` 静态断言 FileProvider 仅暴露 `cache/meowo-open`、authority 匹配、MethodChannel 方法/签名、进程级 FlutterEngine、SAF 实际显示名、脚本参数与路径约束。**静态校验不声称真机/模拟器运行通过。**

**当前 `dist/`（Alpha.13，本地构建，未 push/未发布；旧 Alpha.12/Alpha.11 二进制已移除；二进制被 `.gitignore` 忽略，发布提交只跟踪 `dist/README.md` 与 `dist/SHA256SUMS`）**：

- **Linux release bundle**：`dist/meowo-1.0.0-alpha.13-linux-x64.tar.gz`，**41,952,924 B**，SHA256 **`ab3c959db34faba3f1129a89a2bc02bcc1e6c0c0b2e25bc6f256d07c26185818`**；顶层 `meowo-1.0.0-alpha.13-linux-x64/bundle/meowo`；`scripts/build_linux_app.sh` 成功（日志 `/tmp/opencode/alpha13-build-linux.log`）；解压到 `/tmp/opencode/meowo-alpha13-smoke` 后 `timeout 8s bundle/meowo` 退出 124（正常超时）无崩溃，日志 `/tmp/opencode/meowo-alpha13-smoke.log` 仅见 Impeller OpenGLESSDF 后端提示与无害 GTK 光标主题消息（`Unable to load  from the cursor theme`）；**非完整人工交互验收**。
- **Android arm64 release APK**：`dist/meowo-1.0.0-alpha.13-android-arm64.apk`，**32,419,410 B**，SHA256 **`f0314e462302b9b236c3b218ad44965fb7b70ce6720fb5b73e760ffe86d354af`**；包名 `app.meowo`，versionCode `13` / versionName `1.0.0-alpha.13`，minSdk 31 / targetSdk 36 / compileSdk 36，仅 `arm64-v8a`；`.so`：`libapp.so` 8,127,368 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,661,000 B；Android Debug 证书 DN `C=US,O=Android,CN=Android Debug`，SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`、SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`；`scripts/build_android_apk.sh --verify-only` 通过（构建日志 `/tmp/opencode/alpha13-build-android.log`）。**仅构建 + 静态校验 + debug 签名（内部测试用，不能用于商店发布）；未安装运行；未在真实 Android 设备运行。**
- `dist/SHA256SUMS` 已更新为以上两项且 `sha256sum -c` 通过；`dist/README.md` 已重写为 Alpha.13；旧 Alpha.12/Alpha.11/Alpha.10 二进制已移除（历史哈希/记录见 Alpha.12/Alpha.11/Alpha.10 历史报告）；构建中间产物位于 `apps/meowo/build/`。

## 4. 真机手工验收清单

当前环境没有连接 Android 设备（`adb devices` 为空）。以下场景必须由负责人/测试者在真实设备执行并记录设备型号、Android 版本、笔型号、文件信息与结果。**Alpha.13 未在模拟器或真实 Android 设备运行；自动门禁/Widget 测试/静态校验不替代真机验收**。

### Android（arm64，Android 12+）
> 以下 1–12 为 Alpha.10 基线清单（仍适用于 Alpha.13 回归）；Alpha.11 历史阅读工作台补充清单见 `reports/2026-12-19-alpha11-reading-studio.md`/历史版本；Alpha.12 历史补充清单见下；Alpha.13 补充清单见下。当前真实设备未验证。
1. 安装 `dist/meowo-1.0.0-alpha.13-android-arm64.apk`（debug 签名仅内部测试；或当前源码构建 APK）；首次启动进入空资料库；切换中文/英文、浅色/深色，重启后保持（`adb install -r ...`）。
2. 新建书页（A4 横/竖、各背景）→ 手写笔书写、压感、橡皮（像素/整笔、当前/全部图层）、撤销/重做；检查笔迹延迟与断触（记录 P95 目标 <50 ms）；确认高亮笔书写/重开不卡死（source-over）。
3. 钢笔/荧光笔/选择/移动/形状工具；双指缩放平移、单指翻页；活动笔书写时手掌/其他触控不应打断笔画（基础活动笔隔离）；文本框（Markdown 源码/预览）、页面正文、图片（裁剪/旋转/翻转）、附件（添加、引用保护、系统应用打开、无可用应用提示）。
4. 图层：新建至 5 层、显隐、锁定、透明度、排序、删除；跨页操作与自动保存指示；切页/后台/杀进程后重开数据完整；切页/切换标签前进行中的擦除/选择变换不丢失。
5. 返回键/系统返回：编辑器内返回先保存回资料库，保存失败阻止返回；按返回结束 Activity 后同进程重开资料库应保持可写（不出现误读只读横幅）；导入中不能被返回打断。
6. 导入约 120 MiB PDF：进度显示、打开（矢量页）、翻页与缩放、批注、保存后重开；监视内存与临时空间（矢量渲染需提取源 PDF 到临时文件）；确认源页可批注但正文不可编辑。
7. 导入约 329 MiB PDF：导入成功不 OOM；首屏 PNG 显示；批注；导出 PDF 报告 PNG 回退且文件可在系统/外部 viewer 打开；损坏 PDF/目录或不支持类型被拒绝。
8. 导入 >500 页 PDF：确认提示、取消/继续；导入 EPUB：固定页 PNG、原文保留、导出 PDF 回退报告；加密 PDF（含 owner-only）：密码缺失/错误/正确流程；导入 Markdown（非法 UTF-8/超限提示）。
9. 导出：当前页 PNG、`.meowo` 快照、自定义页码范围 PDF（含旋转/裁剪源页、笔记页、文字/图片/附件叠加方向、源页注释/表单外观压平）；通过 SAF 保存到 Downloads/云盘并在外部应用打开检查；覆盖确认与取消/导出中取消（取消后不残留 SAF 目标/临时文件）；重名文件显示实际 `(1)` 后缀文件名。
10. 多选批量收藏/移动/移入回收站/恢复/永久删除/清空回收站（搜索时确认数量仍为全部回收站）；文件夹三级、重命名、删除；文件夹内新建继承文件夹；搜索标题/正文/附件名/书籍提取文本；Alpha.12 异步目录加载期间旧卡片保留/错误恢复/只读工作区可用。
11. 第二实例/分屏/后台：应用切后台时保存；强制结束进程后已保存内容不丢（最多丢当前未提交笔画）；存储不足/只读目录失败提示（可选）；第二实例只读横幅且所有编辑入口禁用；只读目录/挂载下异步目录/提取仍可读但写被拒（如可构造）。
12. 无障碍/布局：系统字体放大 200% 不破版（资料库/编辑器/创建弹窗/图片/压感曲线/拉出菜单/新文本样式、背景与调色板对话框可滚动）、横屏/旋转保持页面可见、TalkBack 主要按钮/颜色/页面缩略图可读、外接键盘 Tab 焦点与快捷键（含方向键/缩放/撤销）。

### Alpha.13 Stored-Text Search & Polish 补充手工验收（真实 Android 设备与模拟器均未执行）
1. **已存文本搜索回退**：导入非矢量/EPUB、加密 PDF（含 owner-only）或超大（>128 MiB）带文本的书籍（或构造仅有存储文本/清空源资产后仍可搜的情形），进入阅读模式打开书内搜索，确认搜索面板可输入（不再被早期 `readerInfo.available` 门阻挡）；搜索命中按源页分组并显示内联提示 `book-search-text-only-notice`（文案“匹配来自已保存的页面文本，此书不支持页内高亮。”），点击/上一/下一跳转成功时显示同一提示 SnackBar，画布无页内高亮/无崩溃；确认中文/英文与 360 px/200% 可读；搜索 NULL/损坏文本、空书/无存储文本仍显示不可用说明（消息 `Book has no stored searchable text` 本地化，保留无 OCR 说明）；验证不搜笔记页/正文/标题/作者/批注、不跨页、`%`/`_` 按字面、仅 ASCII 大小写折叠、无正则/OCR；带文本零命中显示空结果而非不可用；取消（如可触发）不返回部分结果；确认合格矢量 PDF 仍走原 MuPDF 搜索/高亮/错误语义（坏源不静默回退）；目录/链接/文本选择仍仅矢量书可用。
2. **笔刷预设与最近颜色**：打开笔工具颜色对话框（标题仍为颜色/`penColor`），确认显示 Brush presets（Fine/Standard/Bold）与原有调色板；选择预设更新笔颜色与线宽（1.5/2.5/5.0 pt），当前工具不变，压力曲线/撤销历史/未保存状态不受影响，确认不把预设写入最近颜色；切到荧光笔工具打开颜色对话框仅显示 Highlighter（14 pt 高亮黄）；形状工具激活时打开颜色对话框显示笔预设且应用后仍保持形状工具；选择若干颜色后最近颜色区按最近使用排序、去重、最多 8 个，关闭重开编辑器/重启应用后保留（工作区全局 `editor.recentColors`）；验证损坏/超长设置值宽容清空且不崩溃；只读第二实例可查看/选择但不写设置，写设置失败（如只读或异常）不影响绘制/保存/历史/通知；360 px/200% 与横屏对话框可滚动、48 px 目标、无新增可见 `pt` 文本干扰既有断言。
3. **异步附件面板**：打开附件面板确认加载期间保留旧行/空态/错误可重试；添加附件时按钮 busy 防重复，只读工作区禁用添加/删除，添加完成刷新列表；被引用附件删除按钮禁用并有提示；删除未引用附件弹确认，取消不变，确认后先提交待保存内容再异步删除并刷新，保存失败时阻止删除并提示；通过并发添加引用/移除元素模拟删除竞态，确认 `asset_in_use`/`asset_protected`/`asset_not_found` 错误本地化且行保留；快速切换文档/关闭面板（销毁）不出现 setState 异常或陈旧结果覆盖；点击附件打开有防重复与进度，失败可恢复，打开后 `meowo-open` 唯一临时目录（外部应用二次 staging/清理延后行为符合已知限制）。
4. **回归**：Alpha.12 历史补充清单（形状/文本与正文样式/多选与排列/页面背景/异步资产与目录/缓存性能回归）与 Alpha.11/Alpha.10 既有阅读工作台、搜索、书签、页面导航、导入/导出、SAF、只读/第二实例、200%/横屏/无障碍流程全部复测；记录设备型号/Android 版本/构建 SHA256/结果；未实测项保持未验证，不用自动测试或 Alpha.12/Alpha.11 历史模拟器结果替代真机验收。

### Alpha.12 历史补充手工验收（真实 Android 设备与模拟器均未执行；保留作回归参考）
1. 形状工具：激活 Shape，验证 kind 菜单 4 项/颜色/宽度显示，荧光笔工具激活时仍用笔色/笔宽；拖拽绘制直线/箭头/矩形/椭圆有 live 预览；过小拖拽取消（缩放自适应最小长度）；右键/额外触点/pinch/palm 取消；切工具/切页取消（切页按发起页身份，不向旧页提交）；只读禁用；book 源页可批注形状；保存/重开/撤销重做/PNG/PDF 导出形状方向正确；360 px/200% 工具栏可滚动且无溢出、44dp 目标/语义。
2. 文本/正文样式：单选文本出现 `selection-text-style`；对话框字号/行高/透明度（0..1 百分比）/颜色/对齐/预览/溢出提示/语义与 360@200%/横屏滚动；Apply 保留 Markdown 并保存/撤销，Cancel 不写；损坏几何修复不越页；只读/锁定/隐藏层拒绝；正文样式 Insert 菜单在 paged/book 笔记页有 body 时可用（标题 `bodyTextStyle`），infinite/book 源页禁用并提示 `body_no_book_source`；验证对话框打开期间切换页面/元素后不误写。
3. 多选与排列：Shift/Ctrl/Meta 与 additive 开关点选切换/空白保留；additive 套索并集不移除；全选跳过隐藏/锁定层、只读可全选；对齐 6 向（≥2，旋转图片按 visualBounds）、分布水平/垂直（≥3）、置顶/置底（仅同层，保留相对顺序，只读禁用）；撤销一次恢复整次排列；导出/重开保持顺序；不污染页面/图层顺序。
4. 页面背景：paged/book 笔记页 More 菜单、infinite 行按钮、页面导航瓦片菜单打开对话框并应用；book 源页禁用/拒绝 `book_source_immutable`；只读禁用；撤销/重做/保存/导出背景图案正确；不破坏插入笔记页 `insert-bg-*` 行为。
5. 异步资产/附件：图片并发加载/翻页不阻塞 UI；打开附件/文件选择无同名竞态，busy 防重复，失败本地化；只读工作区可打开附件/提取但写被拒。
6. 异步资料库目录：大资料库/搜索/筛选/排序/切文件夹/刷新不卡 UI；空库 spinner；已有卡片加载期间保留不闪空；快速连续操作只应用最后一次，旧成功/错误被丢弃；失败保留旧卡片并可刷新恢复；只读第二实例目录可用。
7. 缓存/性能：编辑/撤销/增删页后只刷新受影响页缩略图，其他页不闪；快速滚动缩略图不陈旧；导出/高亮/阅读工作台回归。
8. 记录设备型号/Android 版本/构建 SHA256/结果；未实测项保持未验证，不用自动测试或 Alpha.11 历史模拟器结果替代真机验收。

### Linux x64
1. 运行 `dist/meowo-1.0.0-alpha.13-linux-x64.tar.gz` 解压后的 `bundle/meowo`（或 `apps/meowo/build/linux/x64/release/bundle/meowo`）；空资料库、设置语言/主题、重启保持。当前仅做 8 秒无崩溃冒烟，完整交互验收未执行。
2. 资料库异步加载/搜索/筛选/排序/文件夹/多选/回收站；空库 spinner/刷新保留/错误恢复。
3. 编辑器：形状 4 类与预览/取消、文本/正文样式对话框、additive/套索并集/全选/对齐/分布/置顶置底、页面背景入口与撤销、图层/页面管理、自动保存与切换；返回资料库系统返回/退出拦截；右键不绘制；Alpha.13 颜色对话框笔刷预设/最近颜色/只读不写/重启保留、附件面板异步加载/错误重试/删除确认与竞态。
4. 异步资产/附件打开：图片并发、附件系统打开 busy 与错误；唯一临时目录无同名覆盖（注意目前无自动清理）。
5. 只读目录/文件下的 worker：资料库目录与资产提取可读/可用，写操作提示只读；含 `-wal/-shm` 旁文件的只读目录按既有行为可能不可用（不得丢 WAL）；只读工作区 `listAssetsAsync` 可读/`deleteAssetAsync` 拒绝且资产保留。
6. 导出 PDF/PNG/.meowo：保存位置选择、覆盖确认、进度取消、结果报告；确认形状作为矢量笔迹导出、源文字转轮廓、注释外观保留、方向正确、取消保留旧目标。
7. 旧 Alpha 工作区自动归档提示；异常/边界字段、NUL 路径、符号链接/目录目标拒绝；保存失败阻止离开。
8. 阅读工作台回归（Alpha.11 历史清单仍适用）：打开未加密矢量 PDF 默认阅读模式、chrome/焦点、边缘点击与键盘/滚轮翻页、缩放重置/clamp、文本选择复制、书内搜索、目录/链接安全、Page Text、书签、页面导航/重排/删除确认/插入背景、资料库进度/Recently opened、360 px/200%；Alpha.13 非矢量/EPUB/加密/超大书搜索回退（提示/无高亮/空 quads/无存储文本不可用）与矢量搜索回归。

## 5. 本机临时 Android 模拟器审计环境（2026-12-19 批准部署，可清理）

负责人于 2026-12-19 批准在本机部署 Android 模拟器用于并行审计与测试。以下资源均为**临时审计设施**，不属于产品依赖，审计/修复完成后可按本节清理；模拟器结果**不替代真实 Android 设备验收**。

**当前状态（2026-12-20）**：**Alpha.13 未使用模拟器**（Alpha.12 亦未使用）；Alpha.11 交付后两模拟器均已停止（主 `emulator-5554` 与中断后台 QA 会话 `ses_d7133847fffdreEVI1o7N0RIiI` 启动的第二个 `emulator-5556` AVD `meowo-audit-b`，`ANDROID_AVD_HOME=/tmp/opencode/alpha11-avd`），`adb devices` 为空，无 qemu/flutter_tester 残留。AVD 目录、系统镜像与 `/tmp/opencode` 下临时审计目录保留，可按 §5.2 清理。**§5.4 的 Alpha.11 x86_64 审计模拟器 E2E 仅为历史记录，不是 Alpha.13/Alpha.12 结果；Alpha.13 与历史 Alpha.12 均无模拟器/真机运行结果。**

### 5.1 部署内容

| 项目 | 位置 / 值 |
|---|---|
| Android SDK / Emulator | `/home/mide/Android/Sdk`（Emulator 37.2.12，KVM `/dev/kvm` 可用） |
| 新增系统镜像 | `system-images;android-36;google_apis;x86_64`（约 4.3 GiB，位于 `$ANDROID_HOME/system-images/android-36/google_apis/x86_64`） |
| AVD 名称 | `meowo-audit`（Pixel 5 profile，Android 16 / API 36，x86_64） |
| AVD 根目录（仓库内 gitignored） | `/home/mide/local_playground/Meowo/.tools/android-avd`（`meowo-audit.ini` + `meowo-audit.avd/`，userdata 约 1.6 GiB） |
| ADB 设备 / 端口 | `emulator-5554`（console 5554，adb 5555）；1080×2340，440 dpi |
| 运行方式 | 无窗口、软件 GPU（`-gpu swiftshader`）、4 核 / 4 GiB RAM、`-no-snapshot` |
| 历史临时审计 APK | `/tmp/opencode/meowo-emulator/meowo-alpha9-emulator-x86_64.apk`、`meowo-alpha10-emulator-x86_64.apk`、`meowo-alpha11-emulator-x86_64.apk`（历史构建，不能用于验证 Alpha.13/Alpha.12）；**无 Alpha.12/Alpha.13 模拟器 APK** |
| 日志/截图/PID | `/tmp/opencode/meowo-emulator/`（`emulator.log`、`emulator.pid`、`shots/`、`alpha10-shots/`、`alpha11-shots/`）与 `/tmp/opencode/emulator-qa/`（含 `FINDINGS.md` 与截图/日志） |
| Alpha.13 本机日志 | `/tmp/opencode/alpha13-verify.log`、`alpha13-stress.log`、`alpha13-build-linux.log`、`alpha13-build-android.log`、`meowo-alpha13-smoke.log`；冒烟目录 `/tmp/opencode/meowo-alpha13-smoke` |
| 并行审计临时产物 | `/tmp/opencode/audit-*/`（各审计子任务临时探针） |
| 额外本地构建产物 | `.tools/mupdf/mupdf-1.26.3-source/build/android-x86_64/obj/local/x86_64/*.a` 与 `/tmp/opencode/meowo-emulator/{core-x86_64,app-src}` |

启动命令（复现/重启用）：

```bash
export ANDROID_HOME=/home/mide/Android/Sdk JAVA_HOME=/usr/local/android-studio/jbr
export ANDROID_AVD_HOME=/home/mide/local_playground/Meowo/.tools/android-avd
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
mkdir -p /tmp/opencode/meowo-emulator
nohup emulator -avd meowo-audit -no-window -no-audio -no-boot-anim -no-snapshot \
  -gpu swiftshader -memory 4096 -cores 4 -netdelay none -netspeed full \
  > /tmp/opencode/meowo-emulator/emulator.log 2>&1 &
echo $! > /tmp/opencode/meowo-emulator/emulator.pid
adb wait-for-device
adb shell getprop sys.boot_completed   # 等待返回 1
```

### 5.2 清理步骤（审计完成后执行，仍有效）

```bash
export ANDROID_HOME=/home/mide/Android/Sdk JAVA_HOME=/usr/local/android-studio/jbr
export ANDROID_AVD_HOME=/home/mide/local_playground/Meowo/.tools/android-avd
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"

adb -s emulator-5554 emu kill || kill "$(cat /tmp/opencode/meowo-emulator/emulator.pid 2>/dev/null)" 2>/dev/null || true
sleep 2
avdmanager delete avd -n meowo-audit || true
rm -rf "$ANDROID_AVD_HOME"
sdkmanager --uninstall "system-images;android-36;google_apis;x86_64"
rm -rf /tmp/opencode/meowo-emulator /tmp/opencode/emulator-qa /tmp/opencode/audit-* /tmp/opencode/alpha11-avd /tmp/opencode/alpha11-qa
rm -rf /home/mide/local_playground/Meowo/.tools/mupdf/mupdf-1.26.3-source/build/android-x86_64
rm -f ~/.android/modem-nv-ram-5554 ~/.android/emu-last-feature-flags.protobuf ~/.android/emu-update-last-check.ini
# 可选：无其他模拟器时停止 adb
# adb kill-server
pgrep -af qemu-system || true
```

清理判定：无 `qemu-system-*` 进程、AVD 目录与系统镜像已删除、`/tmp/opencode` 审计临时文件已删除；SDK 中仅保留原有的 `emulator`/`platform-tools`/`build-tools`/`platforms`/`ndk`。若清理系统镜像时提示其他 AVD 正在使用，先确认没有其他 AVD 依赖该镜像。不要误删 `dist/`、构建产物或仓库文件。Alpha.13 日志与冒烟目录确认不再需要后可单独清理，不影响本清单。

### 5.3 模拟器 E2E 基线与 Alpha.10 x86_64 复测结果（历史；Alpha.10）

2026-12-19 先用审计前 x86_64 基线 APK 跑 E2E（历史证据 `/tmp/opencode/emulator-qa/FINDINGS.md`），发现高亮笔卡死、附件打开失败、返回重开误只读、200%/横屏布局截断、SAF 重名显示旧名、复数/tooltip/源页提示等问题。修复后使用由 Alpha.10 源码构建的 x86_64 审计 APK（versionCode 10 / versionName 1.0.0-alpha.10）在保留 AVD `meowo-audit` 复测；截图/XML 证据在 `/tmp/opencode/meowo-emulator/alpha10-shots/`（01..25）。关键通过：高亮 source-over 绘制/重开/force-stop 像素一致；附件 FileProvider 打开系统 chooser；返回后同进程重开保持可写；SAF 连续同名文件实际名 `... (1).png`/`.meowo`。未在修复后模拟器复测：旋转/200%/横屏、复数/tooltip/只读入口/源页提示、PDF 重名报告 UI、完整 SAF 取消/云盘/system viewer、压感/延迟/完整掌拒、源页 PDF 批注/导出回归。复测后模拟器已停止，无残留。**仅历史 Alpha.10，不适用于 Alpha.13/Alpha.12/Alpha.11。**

### 5.4 Alpha.11 x86_64 审计模拟器 E2E（2026-12-19；历史，非 Alpha.13/Alpha.12 证据）

- 环境：保留 AVD `meowo-audit`（Android 16 / API 36，x86_64，1080×2340）；临时审计 APK `/tmp/opencode/meowo-emulator/meowo-alpha11-emulator-x86_64.apk`（46,118,247 B，SHA256 `e100527c917340cf62082250b29e8d2ce9f768a5236ab05a51946997190368fa`，versionCode 11 / versionName 1.0.0-alpha.11，由 Alpha.11 同源码构建，**不在 `dist/`**）；证据 `/tmp/opencode/meowo-emulator/alpha11-shots/`（01..38 png/xml）；受控测试 PDF `/tmp/opencode/meowo-emulator/alpha11-reader-test.pdf`（3 源页、文本、内部/外部链接、嵌套目录）；停止日志 `kill-alpha11.log`（主模拟器）与 `kill-alpha11-b.log`（第二个 AVD）。
- **实测通过的关键流程（Alpha.11 历史）**：PDF 导入后直接进入阅读模式（隐藏 tabs/编辑栏），中心点击显隐 chrome，右侧边缘点击翻页；书内搜索 `Quantum` 显示 3 个命中分组并可跳转/黄色 live 高亮；目录 `Chapter One`/`Chapter Two`/`Nested Section` 导航；书签 Add/Remove、编辑标签保存 `Reading Start`、Bookmarked 过滤；Annotate 中 Text select 选中 `selectable` 显示高亮/手柄/Copy 条，Copy 后显示 `Copied` 且系统剪贴板含 `selectable`；Page Text 显示提取文本与 `Copy all`；Pages 导航跳转/过滤/计数/插入笔记页（Ruled + At end 生成第 4 页）、Duplicate 第 5 页、Delete page 确认对话框后取消；第 1 页内部链接跳第 2 页；第 2 页外部链接打开应用内安全弹窗（不启动浏览器）并可 Copy；返回资料库显示作者/`Continue reading: Page 2 of 5`；Sort 菜单含 Recently updated/opened/created/Title A–Z；force-stop 冷启动保留 5 页与进度 `Page 5 of 5`，点击卡片恢复阅读模式第 5 页；从 launcher monkey 同进程重开仍可写/无只读横幅/进度保留；logcat 无 FATAL/ANR/SIGSEGV/E/flutter/E/AndroidRuntime。
- **历史未复测项**：真实 Android arm64 真机（无设备）；`dist/` arm64 APK 仅构建+静态校验；拖拽重排手势（仅验证插入/复制/删除确认取消/过滤）、200%/横屏人工回归、PDF/PNG/.meowo 重名导出 UI、完整 SAF 取消/云盘/system viewer、压感/延迟/完整掌拒/arm64 性能/长时间稳定性、源页 PDF 批注/导出回归；Linux 仅 8 秒冒烟；无 OCR。
- **停止与清理**：主 `emulator-5554` 与后台中断会话启动的第二个 `emulator-5556`（AVD `meowo-audit-b`）均已停止；`adb devices` 为空，无 qemu/flutter_tester/QA 脚本残留；AVD/系统镜像/临时目录保留（清理见 §5.2）。
- **上述所有内容仅适用于 Alpha.11**；Alpha.12 与 Alpha.13 的新功能（形状/样式/多选/背景/异步目录/只读 worker/已存文本搜索/笔刷预设与最近颜色/异步附件）均未在模拟器或真机执行。

## 6. 发布验收门槛与当前状态

- `scripts/verify.sh --bench` 全绿（含 `python3 scripts/check_android_bridge.py`）；Release 基准与 `scripts/stress_large_pdf.sh` 结果记录在 §2 与 Alpha.13 报告；Linux release 构建成功且 8 秒冒烟无崩溃；Android arm64 APK 构建成功并通过 `--verify-only` 静态校验（精确 arm64 `.so` 集合）；真机清单中标注“已验证”的项有设备/构建/SHA256/结果记录，未验证项明确列为限制，不得宣称完成；交付文档（计划、架构/格式/协议/UX/测试、README、AGENTS、报告、交接）已与代码/实测同步。
- 当前状态（2026-12-20）：**Alpha.13 `feat/alpha11-reading-studio` 基于 Alpha.12 `f474fd4`（Alpha.12 链 `f79c07c`/`409d2f2`/`aeac5ca`/`f474fd4`）；版本 `1.0.0-alpha.13+13` / core `1.0.0-alpha.13`；已本地提交 `ca65f51`（core）、`e4a6d87`（app），docs/release 为随后分支 HEAD 本地提交（未 push、未发布）**。`scripts/verify.sh --bench` exit 0（GTest 97/97、8 套件；Flutter 309/309、24 文件；`flutter analyze` 零问题；bridge/脚本检查通过）；Release 基准/压力已复测 exit 0；Linux 8 秒冒烟 exit 124 无崩溃；Android arm64 debug 签名 APK 已构建并通过 `--verify-only` 静态校验；`dist/` 已覆盖为 Alpha.13 且 `SHA256SUMS` 校验通过（旧 Alpha.12 二进制已移除）。**未验证**：真实 Android 真机、Alpha.13 模拟器、`dist/` arm64 APK 实机运行、Linux 完整人工交互验收。
