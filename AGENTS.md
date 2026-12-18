# AGENTS.md — 给 AI 与协作者的快速指南

本文件只放长期有效的操作规则；详细事实见 `docs/agent/`。

## 开始前必读

1. `README.md`（这篇的项目 overview 与命令）
2. `docs/agent/README.md`（文档索引、当前状态、限制）
3. `docs/agent/architecture.md`（分层、内存与并发策略）
4. `docs/agent/format.md`（新格式 schema 与不变量）
5. `docs/agent/protocol.md`（C ABI 与 JSON 操作）
6. `docs/agent/testing.md`（门禁与真机清单）
7. 相关 `docs/agent/plans/` 与 `docs/agent/reports/`

旧版 Q&A/规划文档已归档到 `docs/agent/archive/`，仅作历史参考，不得作为当前实现依据。

## 不可违反的规则

- **正确性优先**：用户数据不可静默丢失；保存失败必须保留待保存数据并阻止离开/关闭；不伪造“已保存”。
- **用户文件永远走文件路径/流式 I/O**：不要把大资产、PDF 源文件、页面 PNG 读成 `std::string`、base64 或整块 SQLite bind。核心提供 `add_asset_file` / `extract_asset`，1 MiB 分块，`zeroblob` + `sqlite3_blob_*`。
- **文档不回退**：现有 `.meowo`/workspace schema v2 不兼容旧 Alpha；旧工作区自动归档，不要偷偷改归档语义。
- **不改生成文件**：`apps/meowo/lib/l10n/generated/` 由 `flutter gen-l10n` 从 ARB 生成；所有新 UI 文案同时加到 `app_en.arb` 与 `app_zh.arb`。
- **不夸大验证**：Android 无真机时只能声称“构建 + 静态校验通过”，不能声称真机功能已验证。
- **不 push、不发布**：除非负责人明确要求；发布签名密钥不在仓库/Agent 手中。
- **一次变更一个目标**：改协议/格式/行为时，同一次变更更新对应文档、测试和报告。
- **提交前跑门禁**：`scripts/verify.sh`（可加 `--bench`）；需要大 PDF 证据时跑 `scripts/stress_large_pdf.sh`。

## 架构速记

- Flutter **不直接碰 SQLite / MuPDF**；只通过 `apps/meowo/lib/core/meowo_core.dart`（C ABI JSON 调用）与 `data/repository.dart`。
- Dart 领域模型在 `lib/core/models.dart`：不可变、强类型；UI 不直接处理原始 `Map<String,dynamic>`（仅 JSON 解析边界）。
- 编辑：`EditorController` 持有当前页、选择、工具、命令历史与 `SaveBatch` 待保存批次。页面编辑用 `diffPage(before, after)` 生成最小实体级 batch；结构操作显式生成 `pageStructureBatch`。
- 自动保存：650 ms debounce，最长 3 s；`flush()` 在切页/切标签/返回/导出/生命周期时强制提交；失败保留 pending 并设 `SaveStatus.failed`。
- 核心模块：`workspace`（目录/锁/文件夹/搜索）、`document_store`（文档 DB）、`asset_store`（流式 BLOB）、`book_ops`（导入/PDF 导出编排）、`mupdf_*`（引擎细节）、`common`（SQLite RAII、错误、ID、工具）。
- 慢操作（导入、导出、快照、PDF 导出/渲染、添加资产）用 `Isolate.run` 打开独立只读/短生命周期核心句柄（`acquireLock: false`）；这些 worker 不做目录扫描/清理。
- 第二实例：工作区 flock 失败时以 `readOnly` 打开；所有写操作（含导入）必须返回/显示 `workspace_read_only`。

## 常用命令

```bash
scripts/verify.sh              # C++ Debug + CTest + gen-l10n + flutter analyze + flutter test
scripts/verify.sh --bench      # 再跑 Release 基准
scripts/bench.sh               # 核心基准（500 页 / 20k 笔迹 / 64 MiB 资产）
scripts/stress_large_pdf.sh    # 120 MiB 矢量 + 329 MiB PNG 回退压力
scripts/build_linux_app.sh
ANDROID_HOME=... JAVA_HOME=... scripts/build_android_apk.sh
```

工具路径：`FLUTTER`、`MEOWO_MUPDF_ROOT`、`ANDROID_HOME`/`ANDROID_SDK_ROOT`、`ANDROID_NDK_HOME`、`JAVA_HOME`。

## 测试约定

- C++：`packages/meowo_core/native/tests/*_test.cpp`（GTest；按模块拆分），`helpers.*` 提供 PDF/加密/PNG 夹具与像素检查；不提交大 fixture。
- Dart：`apps/meowo/test/`：`models_test`、`core_integration_test`（真实 FFI）、`editor_controller_test`、`workspace_controller_test`、`pdf_export_job_test`、`app_widget_test`（真实核心 Widget 测试）、`l10n_test`。
- 手工/真机清单：`docs/agent/testing.md`。

## 当前已知限制

- Windows 工程与构建未实现；本轮验收覆盖 Android arm64 与 Linux x64。
- Android 真机未验证（无设备）；APK 为 debug 签名。
- 无 OCR、无 PDF 文本层/搜索/大纲/链接；EPUB/加密 PDF/超大 PDF 走 PNG 页面。
- `.meowo` 与 workspace 为 v2，旧 Alpha 数据迁移通过归档保留，不做在线迁移。
- 详见 `docs/agent/README.md`。
