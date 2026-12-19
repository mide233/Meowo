# AGENTS.md — 给 AI 与协作者的快速指南

本文件只放长期有效的操作规则；详细事实见 `docs/agent/`。

## 开始前必读

1. `README.md`（项目 overview 与命令）
2. `docs/agent/README.md`（文档索引、当前状态、限制）
3. `docs/agent/HANDOFF.md`（Alpha.11 交接：分支、提交、契约、文件地图、限制与模拟器清理）
4. `docs/agent/architecture.md`（分层、并发/只读/发布/缓存策略）
5. `docs/agent/format.md`（schema v2、严格校验、不变量、原子发布、reading/bookmarks settings）
6. `docs/agent/protocol.md`（C ABI 6 函数与 JSON 操作/错误语义，含阅读只读 API）
7. `docs/agent/ux.md`（界面/阅读模式/快捷键/无障碍/本地化）
8. `docs/agent/testing.md`（门禁、最终验证/基准/产物、模拟器环境与真机清单）
9. 相关 `docs/agent/plans/` 与 `docs/agent/reports/`（当前 `2026-12-19-alpha11-reading-studio.md`；历史 `2026-12-19-parallel-audit-hardening.md` 等）

旧版 Q&A/规划文档已归档到 `docs/agent/archive/`，仅作历史参考，不得作为当前实现依据。

## 不可违反的规则

- **正确性优先**：用户数据不可静默丢失；保存失败必须保留待保存数据并阻止离开/关闭；不伪造“已保存”。删除文档文件失败必须保留 catalog/文件；严格校验 schema/字段/路径/UTF-8，不把非法输入静默降级。
- **原子发布与只读**：用户文件输出/快照/提取/PDF 目标先写临时文件并用 `publish_temp_file` 发布（`overwrite=false` 不覆盖；overwrite 仅替换普通文件；目录/符号链接/特殊文件拒绝且不触碰）。只读工作区/目录用只读连接 + `query_only`，仅在无 `-wal/-shm` 时 immutable 回退；`acquire_lock=false` worker 不创建/归档/清理。
- **用户文件永远走文件路径/流式 I/O**：不要把大资产、PDF 源文件、页面 PNG 读成 `std::string`、base64 或整块 SQLite bind。核心提供 `add_asset_file` / `extract_asset`，1 MiB 分块，`zeroblob` + `sqlite3_blob_*`；图片用文件流式解码（`ImmutableBuffer.fromFilePath`），不整文件 `readAsBytes`。
- **文档不回退**：现有 `.meowo`/workspace schema v2 不兼容旧 Alpha；旧工作区自动归档，不要偷偷改归档语义。Alpha.11 仍为 schema v2（无新表/列/FTS/迁移/持久缓存/sidecar）；`reading.<docId>`/`bookmarks.<docId>` 仅存 workspace settings，不在 `.meowo` 快照。保持文档与源码/测试同步（一次变更更新架构/格式/协议/测试/报告）；Alpha.11 最终验证/基准/构建/产物已记录，新 OpenCode 会话 `ses_d71373717ffeGYrLGlkRVwJGKl` 创建后已按用户“不开新窗口”要求立即中断，后续在当前会话继续推进（见 `docs/agent/HANDOFF.md`），不得编造。
- **不改生成文件**：`apps/meowo/lib/l10n/generated/` 由 `flutter gen-l10n` 从 ARB 生成；所有新 UI 文案同时加到 `app_en.arb` 与 `app_zh.arb`（键/占位符一致）。
- **不夸大验证**：Android 无真机时只能声称“构建 + 静态校验通过”，不能声称真机功能已验证；模拟器结果仅限 x86_64 审计临时 APK，不替代真实 Android 设备验收。Alpha.11 已在 x86_64 审计模拟器完成关键阅读流程 E2E（临时审计包，非真机/非 `dist/` arm64 APK），真实 Android 设备未验证，Linux 仅 8 秒冒烟；APK 为 debug 签名仅内部测试；未 push、未发布。
- **不 push、不发布**：除非负责人明确要求；发布签名密钥不在仓库/Agent 手中。

## 架构速记

- Flutter **不直接碰 SQLite / MuPDF**；只通过 `apps/meowo/lib/core/meowo_core.dart`（C ABI JSON 调用）与 `data/repository.dart`。
- Dart 领域模型在 `lib/core/models.dart`（导出 `reader_models.dart`/`reading_preferences.dart`）：不可变、强类型；UI 不直接处理原始 `Map<String,dynamic>`（仅 JSON 解析边界）。`PageSummary.annotationCount` 随内存元素/撤销同步；`PageModel.textContent` 只读、`toPageWriteJson` 不回写。
- 编辑：`EditorController` 持有当前页、选择、工具、命令历史与 `SaveBatch` 待保存批次。页面编辑用 `diffPage(before, after)`（identity/正文比较快路径）生成最小实体级 batch；结构操作显式生成 `pageStructureBatch`（删页携带 `deletePageLayers` 清理持久层待写元素）；页面重排仅生成 `pageOrder` batch（book 仅笔记页可移、源页相对顺序不变）。
- 书籍阅读（Alpha.11）：book 默认 `readerMode=true` + hand，恢复 `reading.<docId>`（best-effort，只读不写）；`EditorTool.textSelect` 只读可选可复制但不写模型/历史/导出；reader info 懒加载去重/refresh；当前源页文本层+链接按源页 ±1 预取（bounded LRU 12、generation 防过期、当前页保护、失败不重试、`vector_unavailable` 静默不可用）；书内搜索 generation 防过期/UI 250 ms debounce、全局 200 匹配；目录内部跳源页、外部 URL 只显示/复制不自动打开；书签 40 条/标签 ≤40 标量 ≤120 B/整值 ≤4096 B，返回稳定错误码，删除页清理孤儿并 undo 恢复/redo 再清理；文本选择/搜索高亮/链接/手柄仅 live overlay。
- 阅读 UI 审查收尾（已修复并测试）：切换 tab/控制器重置缩放；分页平移/缩放 clamp 不离开视口；反向与点词选择手柄拖动正确；隐藏 chrome `ExcludeFocus` 退出键盘遍历；Space 仅在画布聚焦时翻页，导航键忽略按住重复且不覆盖已聚焦按钮；缩放后手型点击可切换 chrome/激活链接；`pageTileSemantic` 显式 ARB 占位符元数据；链接命中仅 `readerMode && book` 的可见区域；阅读保存失败显示 chip/SnackBar/重试且导航失败不撒谎；页面删除确认与插入笔记页背景选项（Blank/Ruled/Grid/Dotted）；Page Text 复制失败内联显示；深层目录缩进上限 6×16 px（360 px/200%）；单复数安全 `searchMatchCountText`/`annotationCountText`。
- 原生只读阅读 API（只读白名单，worker 可用）：`get_book_reader_info`、`get_book_page_reader_data`、`search_book_text`、`list_settings`（prefix/offset 分页，Dart `listSettings` 循环聚合且最多 1000 页）；`list_documents` 支持 `sort:"opened"`；`open_document` 摘要 `annotationCount`；`get_page` 返回 `textContent`，保存显式 `textContent` 须有效 UTF-8 ≤256 KiB 否则 `bad_request`。结构化阅读仅未加密矢量 PDF（`vector=="svg"`、`book_source` 0<size≤128 MiB），坐标 display 点不二次变换，源流式提取到临时目录 0600/0700 best-effort + `TempPath` 清理，不缓存/不落盘/不尝试密码；无 OCR/批注搜索/跨页匹配。
- 自动保存：650 ms debounce，最长 3 s；切页/切标签/返回/导出/生命周期/退出前 `flush()`；切页/flush/撤销前提交实时擦除/选择变换；失败保留 pending 并设 `SaveStatus.failed`，阻止离开/关闭/导出。
- 缓存：页 LRU 16（淘汰最旧非当前页）；阅读文本层 LRU 12；图片 LRU 48 张/128 MiB（文件流式解码、解码并发限 4、stale 丢弃、pin/lease、延迟 800 ms 释放、优雅 dispose）；书页 SVG 有界总 3 页（active+retired，500 ms retired grace 可恢复）；`PageThumbnailCache` 为 32 项真 LRU + per-key generation/epoch 失效；历史 100 步/48 MiB（权重含原地修改/正文/图层）；静态 Picture key 忽略 DocumentMeta 身份/标题/updatedAt，仅内容/向量/图片 token 失效。
- 核心模块：`workspace`（目录/锁/三态探测/只读/归档/文件夹/搜索/排序/设置分页）、`document_store`（严格 schema/批次/快照/annotationCount/textContent）、`asset_store`（流式 BLOB/事务引用保护）、`book_ops`（导入/PDF 导出/取消/发布/阅读器 op 编排）、`mupdf_*`（导入/导出/`mupdf_reader` 阅读提取、版本常量 `1.0.0-alpha.11`）、`common`（SQLite RAII/只读回退、UTF-8/严格字段、原子发布）。
- 慢操作（导入、导出、快照、PDF 导出/渲染、添加资产、阅读器 info/页文本/书内搜索/settings 分页）用 `Isolate.run` 打开独立短生命周期核心句柄（`acquireLock: false`）；这些 worker 不做目录扫描/归档/清理。Dart 仓库在只读工作区直接拦截 worker 写操作返回 `workspace_read_only`；`extract_asset` 目前仍同步在主线程。阅读只读 op 在只读工作区允许使用。
- 第二实例：工作区 flock 失败时以 `readOnly` 打开；所有写操作（含导入）必须返回/显示 `workspace_read_only`。Android 进程级 `MeowoApplication` 复用单一 FlutterEngine，避免同进程重开误只读；真实第二进程仍由 flock 判定。
- 源页语义：`book` 源页结构/几何/正文 `body_json`/`text_content` 不可变，但允许在源页批注元素；可插入笔记页编辑正文；500 页上限仅限 `paged`。
- PDF 导出：Dart 逐页 300 DPI 透明/背景叠加层 + C++ MuPDF 源页矢量（`fz_run_page` 压平可见注释/表单外观、文字转轮廓、无文本层）；普通/笔记页叠加层在笔迹下，源页透明叠加层在笔迹上；取消检查点贯穿源提取/页/回调/保存；目标原子发布不覆盖已有目标。画布高亮用 source-over 0.38 透明度，PDF 导出仍用 0.32 透明度 + Multiply 路径；文本选择/搜索高亮/链接只画 live overlay，不进入导出。
- 错误：C++ 统一 JSON `{"code","message"}`（UTF-8 清理、嵌套/字段严格校验）；Dart `error_text.dart` 映射已知码/常见回退原因/已知警告兼容模式（含书签与 `source_open_failed`/`source_unavailable`/`text_layer_too_large`/`page_reader_failed`/`outline_load_failed` 及 `workspace_read_only`/`storage_failed` 等），未知错误保留原文，未知回退原因显示 unknown；`count_text.dart` 提供 `searchMatchCountText`/`annotationCountText` 单复数；核心部分警告仍为历史兼容字符串。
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

- C++：`packages/meowo_core/native/tests/*_test.cpp`（GTest，Alpha.11 最终 **83/83 用例、8 套件**：workspace 18/document_store 7/asset_store 6/book_import 11/book_export 11/mupdf_import 3/mupdf_export 7/**book_reader 20**；`ctest` wrapper **1/1** 通过），`helpers.*` 提供 PDF/加密/PNG 夹具与像素检查；不提交大 fixture。
- Dart：`apps/meowo/test/`（21 个测试文件，最终 **218/218 All tests passed**）：`models_test`、`core_integration_test`（真实 FFI）、`editor_controller_test`、`workspace_controller_test`、`pdf_export_job_test`、`app_widget_test`（真实核心 Widget 测试）、`l10n_test`，`audit_*`（6 文件），Alpha.11 新增 `reader_models_test`（17）、`reader_controller_test`（25）、`reader_integration_test`（12）、`reader_ui_test`（**36**，含 UI 审查收尾 15 个聚焦测试）、`performance_foundation_test`（29）、`workspace_library_test`（8）、`library_ui_progress_test`（4）。
- 手工/真机清单与模拟器环境：`docs/agent/testing.md`（模拟器已停止，仅保留 AVD/镜像/临时目录；**Alpha.11 x86_64 审计模拟器关键阅读流程已按 §5.4 复测通过**，真实 Android 设备未验证；Alpha.10 历史复测见 §5.3；清理命令见 §5.2）。
- 当前状态：Alpha.11 `1.0.0-alpha.11+11`（核心 `1.0.0-alpha.11`）已完成并验证：`scripts/verify.sh --bench` exit 0、Release 基准与压力已复测、UI 审查（`ses_d716b6403ffeliCNKsw6H5jLSO`）全部 P1/P2/P3 已修复并集成、Linux/Android release 构建成功且 `dist/` 已覆盖为 Alpha.11（旧 Alpha.10 已移除）、`dist/SHA256SUMS` 已更新。代码提交 `9cb3d9d`、`5a3b3aa`；文档/Alpha.11 打包提交 `cbea2ad`；最终交接回填提交为分支 HEAD 本地提交；**未 push、未发布**。新 OpenCode 会话 `ses_d71373717ffeGYrLGlkRVwJGKl` 创建后已按用户要求立即中断，当前会话继续推进（见 `docs/agent/HANDOFF.md`）。

## 当前已知限制

- **产物与验证范围**：`dist/` 为 Alpha.11（Linux `meowo-1.0.0-alpha.11-linux-x64.tar.gz` 41,905,097 B，SHA256 `b1a7615b085bd4ecf66b12ec4ac9b8f6827bb663f4c64fc170861bf94ad79ea4`；Android `meowo-1.0.0-alpha.11-android-arm64.apk` 32,275,446 B，SHA256 `57b568ae419dfe18861e43bf14e3d1132445de758153276cf86d24484d1108d2`，versionCode 11/versionName 1.0.0-alpha.11，仅 `arm64-v8a`，debug 签名，`--verify-only` 静态校验通过）。旧 Alpha.10 二进制已移除（历史哈希/事实见历史报告）。**Alpha.11 已用同源码临时 x86_64 审计 APK 在 x86_64 模拟器完成关键阅读流程 E2E 复测（证据见 `testing.md` §5.4）；`dist/` arm64 APK 本身仅构建 + 静态校验，真实 Android 真机未验证**；Linux 仅 8 秒冒烟（exit 124 无崩溃）；APK 为 debug 签名仅内部测试，不能用于商店；两模拟器均已停止；不 push、不发布。
- Windows 工程与构建未实现；验收范围覆盖 Android arm64 与 Linux x64。
- Android 真机未验证（无设备）；Alpha.11 x86_64 审计模拟器关键阅读流程已复测通过（临时 x86_64 APK，非真机/非 `dist/` arm64；拖拽重排手势、200%/横屏人工回归、导出重名 UI、完整 SAF 取消/云盘/system viewer、压感/延迟/完整掌拒/arm64 性能/长时间稳定性、源页 PDF 回归未复测）；Alpha.10 x86_64 历史复测仅适用于 Alpha.10；两模拟器均已停止，AVD/镜像/临时目录保留；基础掌拒仅实现活动笔/鼠标忽略 touch。
- 阅读工作台：结构化目录/文本层/选择/书内搜索/链接仅未加密矢量 PDF（`vector=="svg"`、`book_source` 0<size≤128 MiB）；EPUB/加密/超大 PDF 走 PNG 并返回不可用 `reason`/`vector_unavailable`（不尝试密码），无 OCR/扫描文本/批注注释搜索/跨页匹配；外部 URL 仅显示/复制不自动打开；Page Text 仅显示导入存储的 `text_content`（可能为空；含 raster/EPUB 导入提取文本）。资料库搜索仍包含导入提取文本。
- 性能/缓存：`extract_asset` 仍同步主线程；缩略图 32 项真 LRU；高亮 source-over 未真机复测；核心部分警告/回退原因仍有兼容/历史字符串（已映射已知模式）；`reading.*`/`bookmarks.*` 存 workspace settings，不在 `.meowo` 快照，schema 仍 v2 无迁移。
- `.meowo` 与 workspace 为 v2，旧 Alpha 数据迁移通过归档保留，不做在线迁移。
- 详见 `docs/agent/README.md`、`docs/agent/HANDOFF.md`、`docs/agent/reports/2026-12-19-alpha11-reading-studio.md`、历史 `docs/agent/reports/2026-12-19-parallel-audit-hardening.md` 与 `docs/agent/reports/2026-12-19-alpha10-packaging-and-emulator-retest.md`。
