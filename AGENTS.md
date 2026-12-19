# AGENTS.md — 给 AI 与协作者的快速指南

本文件只放长期有效的操作规则；详细事实见 `docs/agent/`。

## 开始前必读

1. `README.md`（项目 overview 与命令）
2. `docs/agent/README.md`（文档索引、当前状态、限制）
3. `docs/agent/architecture.md`（分层、并发/只读/发布/缓存策略）
4. `docs/agent/format.md`（schema v2、严格校验、不变量、原子发布）
5. `docs/agent/protocol.md`（C ABI 6 函数与 JSON 操作/错误语义）
6. `docs/agent/testing.md`（门禁、模拟器环境与真机清单）
7. 相关 `docs/agent/plans/` 与 `docs/agent/reports/`（包含 `2026-12-19-parallel-audit-hardening.md`）

旧版 Q&A/规划文档已归档到 `docs/agent/archive/`，仅作历史参考，不得作为当前实现依据。

## 不可违反的规则

- **正确性优先**：用户数据不可静默丢失；保存失败必须保留待保存数据并阻止离开/关闭；不伪造“已保存”。删除文档文件失败必须保留 catalog/文件；严格校验 schema/字段/路径/UTF-8，不把非法输入静默降级。
- **原子发布与只读**：用户文件输出/快照/提取/PDF 目标先写临时文件并用 `publish_temp_file` 发布（`overwrite=false` 不覆盖；overwrite 仅替换普通文件；目录/符号链接/特殊文件拒绝且不触碰）。只读工作区/目录用只读连接 + `query_only`，仅在无 `-wal/-shm` 时 immutable 回退；`acquire_lock=false` worker 不创建/归档/清理。
- **用户文件永远走文件路径/流式 I/O**：不要把大资产、PDF 源文件、页面 PNG 读成 `std::string`、base64 或整块 SQLite bind。核心提供 `add_asset_file` / `extract_asset`，1 MiB 分块，`zeroblob` + `sqlite3_blob_*`；图片用文件流式解码（`ImmutableBuffer.fromFilePath`），不整文件 `readAsBytes`。
- **文档不回退**：现有 `.meowo`/workspace schema v2 不兼容旧 Alpha；旧工作区自动归档，不要偷偷改归档语义。保持文档与源码/测试同步（一次变更更新架构/格式/协议/测试/报告）。
- **不改生成文件**：`apps/meowo/lib/l10n/generated/` 由 `flutter gen-l10n` 从 ARB 生成；所有新 UI 文案同时加到 `app_en.arb` 与 `app_zh.arb`（键/占位符一致）。
- **不夸大验证**：Android 无真机时只能声称“构建 + 静态校验通过”，不能声称真机功能已验证；修复后未复测的模拟器 E2E 项不得标记通过；`dist/` 未覆盖时不得用新结果描述旧产物。
- **不 push、不发布**：除非负责人明确要求；发布签名密钥不在仓库/Agent 手中。

## 架构速记

- Flutter **不直接碰 SQLite / MuPDF**；只通过 `apps/meowo/lib/core/meowo_core.dart`（C ABI JSON 调用）与 `data/repository.dart`。
- Dart 领域模型在 `lib/core/models.dart`：不可变、强类型；UI 不直接处理原始 `Map<String,dynamic>`（仅 JSON 解析边界）。
- 编辑：`EditorController` 持有当前页、选择、工具、命令历史与 `SaveBatch` 待保存批次。页面编辑用 `diffPage(before, after)` 生成最小实体级 batch；结构操作显式生成 `pageStructureBatch`（删页携带 `deletePageLayers` 清理持久层待写元素）。
- 自动保存：650 ms debounce，最长 3 s；切页/切标签/返回/导出/生命周期/退出前 `flush()`；切页/flush/撤销前提交实时擦除/选择变换；失败保留 pending 并设 `SaveStatus.failed`，阻止离开/关闭/导出。
- 缓存：页 LRU 16（淘汰最旧非当前页）；图片 LRU 48 张/128 MiB（文件流式解码、pin/lease、延迟 800 ms 释放）；书页 SVG 当前页+recently retired；`PageThumbnailCache` 为 32 项 FIFO；历史 100 步/48 MiB（权重含原地修改/正文/图层）。
- 核心模块：`workspace`（目录/锁/三态探测/只读/归档/文件夹/搜索）、`document_store`（严格 schema/批次/快照）、`asset_store`（流式 BLOB/事务引用保护）、`book_ops`（导入/PDF 导出/取消/发布）、`mupdf_*`（引擎细节）、`common`（SQLite RAII/只读回退、UTF-8/严格字段、原子发布）。
- 慢操作（导入、导出、快照、PDF 导出/渲染、添加资产）用 `Isolate.run` 打开独立短生命周期核心句柄（`acquireLock: false`）；这些 worker 不做目录扫描/归档/清理。Dart 仓库在只读工作区直接拦截 worker 写操作返回 `workspace_read_only`；`extract_asset` 目前仍同步在主线程。
- 第二实例：工作区 flock 失败时以 `readOnly` 打开；所有写操作（含导入）必须返回/显示 `workspace_read_only`。Android 进程级 `MeowoApplication` 复用单一 FlutterEngine，避免同进程重开误只读；真实第二进程仍由 flock 判定。
- 源页语义：`book` 源页结构/几何/正文 `body_json`/`text_content` 不可变，但允许在源页批注元素；可插入笔记页编辑正文；500 页上限仅限 `paged`。
- PDF 导出：Dart 逐页 300 DPI 透明/背景叠加层 + C++ MuPDF 源页矢量（`fz_run_page` 压平可见注释/表单外观、文字转轮廓、无文本层）；普通/笔记页叠加层在笔迹下，源页透明叠加层在笔迹上；取消检查点贯穿源提取/页/回调/保存；目标原子发布不覆盖已有目标。画布高亮用 source-over 0.38 透明度，PDF 导出仍用 0.32 透明度 + Multiply 路径。
- 错误：C++ 统一 JSON `{"code","message"}`（UTF-8 清理、嵌套/字段严格校验）；Dart `error_text.dart` 映射已知码/常见回退原因/已知警告兼容模式，未知错误保留原文，未知回退原因显示 unknown；核心部分警告仍为历史兼容字符串。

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

- C++：`packages/meowo_core/native/tests/*_test.cpp`（GTest；63 用例/7 套件：workspace/document_store/asset_store/book_import/book_export/mupdf_import/mupdf_export），`helpers.*` 提供 PDF/加密/PNG 夹具与像素检查；不提交大 fixture。
- Dart：`apps/meowo/test/`：`models_test`、`core_integration_test`（真实 FFI）、`editor_controller_test`、`workspace_controller_test`、`pdf_export_job_test`、`app_widget_test`（真实核心 Widget 测试）、`l10n_test`，以及 `audit_dart_fixes_test`、`audit_ui_canvas_test`、`audit_ui_dialog_test`、`audit_ui_editor_test`、`audit_ui_library_test`、`audit_ui_unit_test`（当前共 86 项）。
- 手工/真机清单与模拟器环境：`docs/agent/testing.md`（当前模拟器已停止，仅保留 AVD/镜像/临时目录；Alpha.10 x86_64 关键项复测通过，未复测项见 testing.md §5.3）。
- 当前状态：并行审计加固修复与 Alpha.10 打包已分阶段本地提交（不 push）；最终 `scripts/verify.sh` exit 0（CTest 63/63、`flutter analyze` 零问题、`flutter test` 86/86、Android 文件桥静态校验、脚本 `bash -n`，含最新 Linux `openFileWithSystem` `ProcessException` 修复）；审计修复后 `bench.sh`/`stress_large_pdf.sh` 已复测；Alpha.10 `1.0.0-alpha.10+10` 已覆盖重建 `dist/`（Linux release bundle 8 秒冒烟无崩溃；Android `dist/meowo-1.0.0-alpha.10-android-arm64.apk` 31,853,354 B，versionCode 10 / versionName 1.0.0-alpha.10，静态校验通过）。

## 当前已知限制

- `dist/` 已覆盖重建为 Alpha.10：`dist/meowo-1.0.0-alpha.10-linux-x64.tar.gz`（41,669,160 B，SHA256 `83b22444119ca1d6fb18400b217491eb887535df0053aa8ac5dd0140e163fa6c`）与 `dist/meowo-1.0.0-alpha.10-android-arm64.apk`（31,853,354 B，SHA256 `e57eb534d309e8a2b052cfb855dc0b6f0a5aab3ea546eaf90ed65d44865b771e`，versionCode 10/versionName 1.0.0-alpha.10，仅 `arm64-v8a`，debug 签名，静态校验通过）；旧 Alpha.9 二进制已移除。后续如更新产物需同步哈希与说明并重跑校验/冒烟。
- Windows 工程与构建未实现；本轮验收覆盖 Android arm64 与 Linux x64。
- Android 真机未验证（无设备）；Alpha.10 x86_64 模拟器已复测高亮/返回重开/附件/SAF 实际名（通过），200%/横屏/源页 PDF 等未复测；复测后模拟器已停止，AVD/镜像/临时目录保留；基础掌拒仅实现活动笔/鼠标忽略 touch。
- 无 OCR、阅读器内 PDF 文本层/选择/书内搜索/大纲/链接；资料库搜索包含导入提取文本；EPUB/加密/超大 PDF 走 PNG 页面。
- `extract_asset` 仍同步主线程；`PageThumbnailCache` 为 FIFO 32；高亮 source-over 未真机复测；核心部分警告/回退原因仍有兼容/未映射文案。
- `.meowo` 与 workspace 为 v2，旧 Alpha 数据迁移通过归档保留，不做在线迁移。
- 详见 `docs/agent/README.md`、`docs/agent/reports/2026-12-19-parallel-audit-hardening.md` 与 `docs/agent/reports/2026-12-19-alpha10-packaging-and-emulator-retest.md`。
