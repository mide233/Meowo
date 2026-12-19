# AGENTS.md — 给 AI 与协作者的快速指南

本文件只放长期有效的操作规则；详细事实见 `docs/agent/`。

## 开始前必读

1. `README.md`（项目 overview、当前 Alpha.12 最终状态、命令与限制）
2. `docs/agent/README.md`（文档索引、当前状态、限制）
3. `docs/agent/HANDOFF.md`（Alpha.12 交接：分支/提交、契约、文件地图、最终验证/产物与限制）
4. `docs/agent/architecture.md`（分层、并发/只读/发布/异步/缓存策略）
5. `docs/agent/format.md`（schema v2、严格校验、不变量、原子发布、reading/bookmarks settings）
6. `docs/agent/protocol.md`（C ABI 6 函数、JSON 操作/错误语义、只读白名单、worker 只读回退）
7. `docs/agent/ux.md`（界面/形状/样式/多选/页面背景/阅读模式/快捷键/无障碍/本地化）
8. `docs/agent/testing.md`（门禁、最终验证/基准/压力/产物、历史 Alpha.11 证据、模拟器环境与真机清单）
9. 相关 `docs/agent/plans/` 与 `docs/agent/reports/`（Alpha.12 `plans/2026-12-19-alpha12-study-pro.md`、`reports/2026-12-20-alpha12-study-pro.md`；历史 Alpha.11/Alpha.10 文档）

旧版 Q&A/规划文档已归档到 `docs/agent/archive/`，仅作历史参考，不得作为当前实现依据。

## 不可违反的规则

- **正确性优先**：用户数据不可静默丢失；保存失败必须保留待保存数据并阻止离开/关闭；不伪造“已保存”。删除文档文件失败必须保留 catalog/文件；严格校验 schema/字段/路径/UTF-8，不把非法输入静默降级。
- **原子发布与只读**：用户文件输出/快照/提取/PDF 目标先写临时文件并用 `publish_temp_file` 发布（`overwrite=false` 不覆盖；overwrite 仅替换普通文件；目录/符号链接/特殊文件拒绝且不触碰）。只读工作区/目录用只读连接 + `query_only`，仅在无 `-wal/-shm` 时 immutable 回退；`acquire_lock=false` worker 不创建/归档/清理。Alpha.12 原生 worker（`take_lock=false`）在读写打开遇只读权限/FS 条件时回退严格只读连接（`readOnly=true`、写操作 `workspace_read_only`、不创建/归档/清理/加锁/写 sidecar；可写 worker 不变）；只读目录/文件带 `-wal/-shm` 旁文件时仍不能在 immutable 下读取，可能 `workspace_unavailable`，不得静默丢 WAL。
- **用户文件永远走文件路径/流式 I/O**：不要把大资产、PDF 源文件、页面 PNG 读成 `std::string`、base64 或整块 SQLite bind。核心提供 `add_asset_file` / `extract_asset`，1 MiB 分块，`zeroblob` + `sqlite3_blob_*`；图片用文件流式解码（`ImmutableBuffer.fromFilePath`），不整文件 `readAsBytes`。Alpha.12 的 `extractAssetAsync` 仅把 `extract_asset` 放入只读 worker isolate（不加入 `_workerWriteOps`，只读工作区允许；同步 `extractAsset` 保留）；`openAsset`/`openAttachment` 提取到唯一 `meowo-open/<docId>/<uuid>/<safeName>`（尚无自动清理策略）。
- **文档不回退**：现有 `.meowo`/workspace schema v2 不兼容旧 Alpha；旧工作区自动归档，不要偷偷改归档语义。**Alpha.11 与 Alpha.12 均为 schema v2**（无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind）；Alpha.12 形状为普通 `StrokeElement` 折线，文本/正文样式与页面背景使用既有字段，`diffPage` 元素索引 upsert 契约不变；`reading.<docId>`/`bookmarks.<docId>` 仅存 workspace settings，不在 `.meowo` 快照。保持文档与源码/测试同步（一次变更更新架构/格式/协议/测试/报告）；当前 Alpha.12 已交付并完成最终验证/基准/压力/构建/`dist/`，不得保留未填标记或复用 Alpha.11 数字冒充 Alpha.12 结果。
- **不改生成文件**：`apps/meowo/lib/l10n/generated/` 由 `flutter gen-l10n` 从 ARB 生成；所有新 UI 文案同时加到 `app_en.arb` 与 `app_zh.arb`（键与消息参数一致）。
- **不夸大验证**：Android 无真机时只能声称“构建 + 静态校验通过”，不能声称真机功能已验证；模拟器结果仅限 x86_64 审计临时 APK，不替代真实 Android 设备验收。**Alpha.12 已验证**：`scripts/verify.sh --bench` exit 0（Android bridge/脚本语法、C++ Debug、CTest wrapper 1/1、GTest 86/86/8 套件、`flutter gen-l10n`、`flutter analyze` No issues found、Flutter 278/278/23 文件）；Release 基准与压力复测通过；Linux/Android 构建成功且 `--verify-only` 静态校验通过。**Alpha.12 未在模拟器或真实 Android 设备运行**；真实 Android 设备未验证（无设备）；`dist/` 的 arm64 APK 仅构建+静态校验，未安装运行。Alpha.11/Alpha.10 的测试/基准/模拟器（如 `testing.md` §5.4）/产物仅作历史，不得当成 Alpha.12 结果。APK 为 debug 签名仅内部测试；未 push、未发布。
- **不 push、不发布**：除非负责人明确要求；发布签名密钥不在仓库/Agent 手中。

## 架构速记

- Flutter **不直接碰 SQLite / MuPDF**；只通过 `apps/meowo/lib/core/meowo_core.dart`（C ABI JSON 调用）与 `data/repository.dart`。
- Dart 领域模型在 `lib/core/models.dart`（导出 `reader_models.dart`/`reading_preferences.dart`）：不可变、强类型；UI 不直接处理原始 `Map<String,dynamic>`（仅 JSON 解析边界）。`PageSummary.annotationCount` 随内存元素/撤销同步；`PageSummary.background` 可 `copyWith`；`SelectionAlign` 6 向；`PageModel.textContent` 只读、`toPageWriteJson` 不回写。
- 编辑：`EditorController` 持有当前页、选择、工具、命令历史与 `SaveBatch` 待保存批次。页面编辑用 `diffPage(before, after)`（identity/正文比较快路径）生成最小实体级 batch；结构操作显式生成 `pageStructureBatch`（删页携带 `deletePageLayers` 清理持久层待写元素）；页面重排仅生成 `pageOrder` batch（book 仅笔记页可移、源页相对顺序不变）；`save_batch` 对非有限/不可编码 JSON 相等比较保守返回 false。
- **Alpha.12 编辑能力**：
  - 形状：`ShapeKind{line,arrow,rectangle,ellipse}` + `ink_geometry.shapePolyline`（非有限/负参数拒绝；双轴均小于 `minimumExtent` 拒绝；线 2 点、箭头 5 点 retraced、矩形闭合 5 点、椭圆闭合采样）；`EditorTool.shape`、`shapeKind`/`setShapeKind`、`addShape` 创建普通 `StrokeElement`（`color=penColor`、`width=penWidth`、`opacity=1`、`highlighter=false`、压力 1.0）；荧光笔工具激活时仍用笔色/笔宽；只读/无页/层隐锁拒绝；支持 book 源页批注、撤销/重做/保存/导出；画布 live preview 不进入静态 Picture/导出；画布最小拖拽长度随缩放自适应（`max(2.0, 4.0/scale)`）且切页按 `PageModel` identity 取消预览/手势。形状无填充/端点/手柄/顶点编辑。
  - 样式：`updateTextElementStyle`/`updateBodyStyle` 更新既有 `fontSize/lineHeight/color/align/opacity`，保留 Markdown；控制器 clamp 字号 `4..200`（UI 滑杆 `8..72`）、行高 `1..3`、透明度 `0..1`（UI 0..1 百分比滑杆 20 档），非有限忽略；文本几何修复为有限、最小 `40×24`、限页界（infinite 用 `kInfiniteCanvasBounds`）；`updateBodyStyle` 对 book 源页/infinite 通知 `body_no_book_source` 且不写，无 body false；锁/隐藏层拒绝文本样式；单次历史；文本/正文对话框 await 后复核 mounted/disposed/只读/页面/元素或 body 身份（正文标题 `bodyTextStyle`）。
  - 多选/排列：`additiveSelection` 纯 UI 状态（初始化/离开选择工具重置）；`selectAt(...,{additive})` additive 点选切换、空白保留；`selectByPolygon(...,{additive})` additive 并集永不移除；`selectAll()` 选可见未锁元素且只读允许；`alignSelection`（≥2，visualBounds 联合边界，6 向）、`distributeSelection(horizontal:)`（≥3，保持两端等间隙）、`bringSelectionToFront`/`sendSelectionToBack`（仅所属可见未锁层内重排，保留相对顺序，仅 `elementOrder`，单次历史）；写操作 `_requireWritable`；不改变 `diffPage` 索引 upsert 契约，不污染 `pageOrder`/`layerOrder`。
  - 页面背景：`PageSummary.copyWith(background:)` + `canChangePageBackground`/`setPageBackground`；book 源页通知 `book_source_immutable` 不写；paged/infinite/book 笔记页可改，`_applyPageChange(label:'page_background')`，summary 同步、撤销/重做/保存/导出。
- 书籍阅读（Alpha.11，Alpha.12 保留）：book 默认 `readerMode=true` + hand，恢复 `reading.<docId>`（best-effort，只读不写）；`EditorTool.textSelect` 只读可选可复制但不写模型/历史/导出；reader info 懒加载去重/refresh；当前源页文本层+链接按源页 ±1 预取（bounded LRU 12、generation 防过期、当前页保护、失败不重试、`vector_unavailable` 静默不可用）；书内搜索 generation 防过期/UI 250 ms debounce、全局 200 匹配；目录内部跳源页、外部 URL 只显示/复制不自动打开；书签 40 条/标签 ≤40 标量 ≤120 B/整值 ≤4096 B，返回稳定错误码，删除页清理孤儿并 undo 恢复/redo 再清理；文本选择/搜索高亮/链接/手柄仅 live overlay；文本选择/搜索高亮/链接/手柄不进入静态 Picture/导出。
- 阅读 UI 审查收尾（Alpha.11 历史修复并保留测试）：切换 tab/控制器重置缩放；分页平移/缩放 clamp 不离开视口；反向与点词选择手柄拖动正确；隐藏 chrome `ExcludeFocus` 退出键盘遍历；Space 仅在画布聚焦时翻页，导航键忽略按住重复且不覆盖已聚焦按钮；缩放后手型点击可切换 chrome/激活链接；`pageTileSemantic` 显式 ARB 参数元数据；链接命中仅 `readerMode && book` 的可见区域；阅读保存失败显示 chip/SnackBar/重试且导航失败不撒谎；页面删除确认与插入笔记页背景选项（Blank/Ruled/Grid/Dotted）；Page Text 复制失败内联显示；深层目录缩进上限 6×16 px（360 px/200%）；单复数安全 `searchMatchCountText`/`annotationCountText`。
- 原生只读阅读 API（只读白名单，worker 可用）：`get_book_reader_info`、`get_book_page_reader_data`、`search_book_text`、`list_settings`（prefix/offset 分页，Dart `listSettings` 循环聚合且最多 1000 页）；`list_documents` 支持 `sort:"opened"`；`open_document` 摘要 `annotationCount`；`get_page` 返回 `textContent`，保存显式 `textContent` 须有效 UTF-8 ≤256 KiB 否则 `bad_request`。结构化阅读仅未加密矢量 PDF（`vector=="svg"`、`book_source` 0<size≤128 MiB），坐标 display 点不二次变换，源流式提取到临时目录 0600/0700 best-effort + `TempPath` 清理，不缓存/不落盘/不尝试密码；无 OCR/批注搜索/跨页匹配。Alpha.12 未新增原生 op。
- 自动保存：650 ms debounce，最长 3 s；切页/切标签/返回/导出/生命周期/退出前 `flush()`；切页/flush/撤销前提交实时擦除/选择变换；失败保留 pending 并设 `SaveStatus.failed`，阻止离开/关闭/导出。
- 缓存：页 LRU 16（淘汰最旧非当前页）；阅读文本层 LRU 12；图片 LRU 48 张/128 MiB（文件流式解码、解码并发限 4、stale 丢弃、pin/lease、延迟 800 ms 释放、优雅 dispose）；书页 SVG 有界总 3 页（active+retired，500 ms retired grace 可恢复）；`PageThumbnailCache` 为 32 项真 LRU + per-key generation/epoch 失效；历史 100 步/48 MiB（权重含原地修改/正文/图层）；静态 Picture key 忽略 DocumentMeta 身份/标题/updatedAt，仅内容/向量/图片 token 失效。**Alpha.12**：`AssetImageCache` 在 limiter 槽内 `await extractAssetAsync`，保持 disposed/stale/失败/lease/retire，dispose 立即完成 pending 并等 limiter idle 后清临时目录；缩略图按受影响页精确失效（增删页失效对应新增/删除 ID，重排不失效），仅 dispose `clear()`。
- 异步资料库目录（Alpha.12）：`MeowoRepository.listDocumentsAsync`/`listFoldersAsync` 经只读 worker 复用 `list_documents`/`list_folders`（不在 `_workerWriteOps`，只读允许；同步 API 保留；异步严格响应解析）；`WorkspaceController.refresh` 用 `_catalogGeneration` latest-wins/dispose 失效、并行取 docs+folders 当前 generation 原子应用、loading 保留旧数据、错误保留旧数据可恢复、合并打开 tab 较新元数据；widget 测试 `SyncCatalogRepository` 仅测试同步目录读取（生产仍异步 worker）。
- 原生 worker 语义（Alpha.12 更新）：`acquire_lock=false` worker 打开要求已有资料库目录与 `workspace.sqlite`，不创建/归档/清理/目录扫描；缺失目录/库 `workspace_unavailable`，旧/无效格式 `workspace_format_unsupported`；读写打开遇只读权限/FS 条件（`sqlite3_db_readonly != 0`、`storage_open_failed` 或 `storage_failed` 带 `SQLITE_READONLY/PERM/CANTOPEN`）回退严格只读连接（`readOnly=true`、`query_only`、仅无 `-wal/-shm` 时 immutable），写操作 `workspace_read_only`，不产生 sidecar/归档/锁；可写 worker 不变；busy/损坏错误保留；只读旁文件组合残余见规则。Dart `_workerWriteOps` 仍仅 `add_asset_file`/`import_book`/`import_markdown`（只读仓库直接拦截）；`extract_asset`/`list_documents`/`list_folders`/`list_settings`/阅读只读 op 在只读仓库允许 worker。`extractAssetAsync`/`listDocumentsAsync`/`listFoldersAsync` 新增 worker 方法；`extract_asset` 同步 API 仍在主线程保留。
- 第二实例：工作区 flock 失败时以 `readOnly` 打开；所有写操作（含导入）必须返回/显示 `workspace_read_only`。Android 进程级 `MeowoApplication` 复用单一 FlutterEngine，避免同进程重开误只读；真实第二进程仍由 flock 判定。
- 源页语义：`book` 源页结构/几何/背景/正文 `body_json`/`text_content` 不可变，但允许在源页批注元素（手写/高亮/文本/图片/附件/形状）；可插入笔记页编辑正文与背景；500 页上限仅限 `paged`。
- PDF 导出：Dart 逐页 300 DPI 透明/背景叠加层 + C++ MuPDF 源页矢量（`fz_run_page` 压平可见注释/表单外观、文字转轮廓、无文本层）；普通/笔记页叠加层在笔迹下，源页透明叠加层在笔迹上；形状是普通矢量笔迹路径随导出；取消检查点贯穿源提取/页/回调/保存；目标原子发布不覆盖已有目标。画布高亮用 source-over 0.38 透明度，PDF 导出仍用 0.32 透明度 + Multiply 路径；文本选择/搜索高亮/链接/形状 preview 只画 live overlay，不进入导出。
- 错误：C++ 统一 JSON `{"code","message"}`（UTF-8 清理、嵌套/字段严格校验）；Dart `error_text.dart` 映射已知码/常见回退原因/已知警告兼容模式（含书签与 `source_open_failed`/`source_unavailable`/`text_layer_too_large`/`page_reader_failed`/`outline_load_failed` 及 `workspace_read_only`/`storage_failed` 等），未知错误保留原文，未知回退原因显示 unknown；`count_text.dart` 提供 `searchMatchCountText`/`annotationCountText` 单复数；核心部分警告仍为历史兼容字符串。Alpha.12 控制器通知码 `body_no_book_source`/`book_source_immutable`/`layer_locked`/`layer_hidden`/`workspace_read_only` 等沿用既有通知机制（非新增原生 op 错误）。
- 资料库阅读进度：`WorkspaceController` 通过 `listSettings(prefix:'reading.')` 加载（worker 分页 + generation 防陈旧），返回资料库首帧先同步已知进度再对账；书籍卡片作者 + 有效进度（Page X of Y + bar；0-based 转 1-based、损坏隐藏）；排序 `Recently opened`→`opened`；purge 成功后 best-effort 删除 `reading.*`/`bookmarks.*`（失败不影响 purge），trash/restore 保留。

## 常用命令

```bash
scripts/build_mupdf.sh [--skip-android] # 准备 MuPDF 1.26.3（默认要求 Android NDK；纯 Linux 加 --skip-android）
scripts/verify.sh                      # check_android_bridge + C++ Debug + CTest + gen-l10n + analyze + flutter test
scripts/verify.sh --bench              # 再跑 Release 基准
python3 scripts/check_android_bridge.py
scripts/bench.sh                       # 核心基准（500 页 / 20k 笔迹 / 64 MiB 资产）
scripts/stress_large_pdf.sh            # 120 MiB 矢量 + 329 MiB PNG 回退压力（总会重新构建）
scripts/build_linux_app.sh
ANDROID_HOME=... JAVA_HOME=... scripts/build_android_apk.sh [--verify-only <apk>]
```

工具路径：`FLUTTER`、`MEOWO_MUPDF_ROOT`、`MEOWO_MUPDF_CACHE_DIR`、`MEOWO_MUPDF_ARCHIVE`、`MEOWO_MUPDF_SHA256`、`ANDROID_HOME`/`ANDROID_SDK_ROOT`、`ANDROID_NDK_HOME`、`JAVA_HOME`、`JOBS`。

## 测试约定

- C++：`packages/meowo_core/native/tests/*_test.cpp`（GTest，Alpha.12 最终 **86/86 用例、8 套件**：workspace 21/document_store 7/asset_store 6/book_import 11/book_export 11/mupdf_import 3/mupdf_export 7/**book_reader 20**；`ctest` wrapper **1/1** 通过），`helpers.*` 提供 PDF/加密/PNG 夹具与像素检查；不提交大 fixture。Alpha.11 历史为 83/83、workspace 18；Alpha.12 新增 3 个 worker 只读回退 workspace 用例。
- Dart：`apps/meowo/test/`（Alpha.12 最终 **278/278 All tests passed、23 个测试文件**：新增 `study_geometry_test.dart`、`study_controller_test.dart`、`study_ui_test.dart`；扩展 `core_integration_test`、`models_test`、`performance_foundation_test`、`reader_controller_test`、`workspace_library_test`、`library_ui_progress_test`、`test_helpers`）。历史 Alpha.11 为 218/218、实际 20 个测试文件（旧 21 文件记录为历史误差）；不得用 Alpha.11 数字当作 Alpha.12 结果。测试辅助 `SyncCatalogRepository` 仅用于 widget 测试同步目录读取（避免 FakeAsync/Isolate.run 卡顿）；生产路径由 repository/workspace 测试覆盖。
- 手工/真机清单与模拟器环境：`docs/agent/testing.md`（**Alpha.12 未在模拟器或真机运行**；Alpha.11 x86_64 审计模拟器关键阅读流程 E2E 仅历史见 §5.4；真实 Android 设备未验证；模拟器均已停止；清理命令见 §5.2）。
- 当前状态：**Alpha.12 `1.0.0-alpha.12+12`（核心 `1.0.0-alpha.12`）已交付并最终验证**（分支 `feat/alpha11-reading-studio`，基线 `7fefdae`；代码提交 `f79c07c`（core）、`409d2f2`（app），docs/release 为随后分支 HEAD 本地提交；未 push、未发布）。`scripts/verify.sh --bench` exit 0：Android bridge/脚本语法通过、C++ Debug、CTest wrapper 1/1、GTest 86/86（8 套件）、`flutter gen-l10n`、`flutter analyze` No issues found、Flutter 278/278（23 文件）；Release 基准与压力复测 exit 0；Linux（41,932,542 B，SHA256 `e57f6a360d91812a811831e79217071fcf90f20d1073e57aeb953e16e8e75303`，8 秒冒烟 exit 124 无崩溃）与 Android arm64 APK（32,342,950 B，SHA256 `91b71264c9be102b4cdf055e3da271fc0aef7436a18d8d0dd4a34144cc3883b3`，versionCode 12/versionName 1.0.0-alpha.12，仅 arm64-v8a，debug 签名，`--verify-only` 静态校验通过）已构建并覆盖 `dist/`（旧 Alpha.11 二进制已移除，`dist/SHA256SUMS` 已更新且 `sha256sum -c` 通过，`dist/README.md` 已重写）。**Alpha.12 未在模拟器/真实 Android 设备运行**，真实 Android 设备未验证；不 push、不发布、不新开会话/模拟器；不改生成 l10n。

## 当前已知限制

- **验证与产物**：`dist/` 为 Alpha.12（Linux 41,932,542 B / Android 32,342,950 B，哈希见上）；`dist` arm64 APK 仅构建+静态校验，未安装运行；**Alpha.12 未在模拟器或真实 Android 设备运行**；真实 Android 设备未验证（无设备）；Linux 仅 8 秒冒烟，未做完整交互验收；APK 仅 debug 签名内部测试，不能用于商店；不 push、不发布。
- Windows 工程与构建未实现；验收范围覆盖 Android arm64 与 Linux x64。
- **阅读工作台**：结构化目录/文本层/选择/书内搜索/链接仅未加密矢量 PDF（`vector=="svg"`、`book_source` 0<size≤128 MiB）；EPUB/加密（含 owner-only）/超大 PDF 走 PNG 并返回不可用 `reason`/`vector_unavailable`（不尝试密码）；**无 OCR**（扫描/图片页无文本层/搜索命中/选择）；不搜索批注/注释/表单、无跨页匹配；外部 URL 只显示/复制不自动打开；Page Text 仅显示导入存储的 `text_content`（可能为空；含 raster/EPUB 导入提取文本，非 OCR/实时文本层）；资料库搜索仍包含导入提取文本。Alpha.11 x86_64 审计模拟器结果仅历史（`testing.md` §5.4），不覆盖 Alpha.12。
- **形状/样式/多选/背景**：形状是普通折线 `StrokeElement`，无填充、无端点/手柄/顶点编辑、无虚线/阴影，箭头靠 retraced 折线；画布最小拖拽长度随缩放自适应（`max(2.0, 4.0/scale)`）且切页按页面身份取消；文本样式控制器字号 `4..200` 与 UI 滑杆 `8..72` 不同，行高 `1..3`、透明度控制器与 UI 均 `0..1`；正文样式不支持 book 源页与 infinite（`body_no_book_source`），book 源页背景不可改（`book_source_immutable`）仅笔记页可改；additive 套索并集、仅点选切换；对齐 ≥2、分布 ≥3、z-order 仅同层；无跨页多选/编组；文本/正文/背景对话框 await 后复核页面/元素身份与可写状态。
- **异步/缓存/只读**：`extractAssetAsync` 复用只读 `extract_asset` worker（只读允许，同步 `extractAsset` 保留）；`openAsset` 每次唯一 `meowo-open/<docId>/<uuid>/<safeName>` 尚无清理策略（可能累积）；缩略图按页失效仅 dispose 全清；原生 `asset_corrupt` 提取正/负路径由原生 GTest 覆盖（保留已有目标、清理临时文件），Dart `extractAssetAsync` 集成覆盖缺失/目录/符号链接目标/只读提取，未单独构造损坏 BLOB；只读 worker 回退在只读目录/文件带 `-wal/-shm` 时仍可能 `workspace_unavailable`（不丢 WAL 帧、不触碰 sidecar）；widget 测试用 `SyncCatalogRepository` 同步目录读取，生产异步路径由 repository/workspace 测试覆盖；高亮 source-over 仅在 Alpha.10 模拟器历史复测，真机未复测；核心部分警告/回退原因仍有兼容/历史字符串（已映射已知模式）。
- **数据/兼容**：`.meowo` 与 workspace 为 schema v2，无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind；旧 Alpha 数据迁移通过归档保留，不做在线迁移；`reading.*`/`bookmarks.*` 存 workspace settings，不在 `.meowo` 快照；只读不写；purge 后 best-effort 清理，trash/restore 保留；损坏值宽容处理。
- **其他**：Markdown 预览 `flutter_markdown` 基础渲染；基础掌拒仅活动笔/鼠标忽略 touch；无覆盖率/fuzz/独立安全审计；未包含完整 AGPL-3.0 文本与最终依赖许可证包；未做完整 TalkBack/键盘审计。
- 详见 `docs/agent/README.md`、`docs/agent/HANDOFF.md`、`docs/agent/reports/2026-12-20-alpha12-study-pro.md` 与历史 `docs/agent/reports/2026-12-19-alpha11-reading-studio.md`、`docs/agent/reports/2026-12-19-parallel-audit-hardening.md`、`docs/agent/reports/2026-12-19-alpha10-packaging-and-emulator-retest.md`。
