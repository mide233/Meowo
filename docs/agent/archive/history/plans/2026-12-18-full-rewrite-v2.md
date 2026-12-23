# Meowo 全面重写计划（v2）

- 状态：`Complete（Alpha.9 基线 → Alpha.10 审计加固；历史计划快照）`；并行审计修复与 Alpha.10 打包当时已分阶段本地提交（不 push），最终门禁、基准、压力、构建与 `dist/` 覆盖重建完成（见 `reports/2026-12-19-parallel-audit-hardening.md`、`reports/2026-12-19-alpha10-packaging-and-emulator-retest.md`）。**历史说明**：`dist/` 现已被 Alpha.11 `1.0.0-alpha.11+11` 覆盖（旧 Alpha.10 二进制已移除），见 `reports/2026-12-19-alpha11-reading-studio.md` 与 `HANDOFF.md`。
- 日期：2026-12-18（执行与验收完成于 2026-12-19）
- 授权：负责人选择「全面重写 / Android + Linux / 仅保证新格式 / 最大自由度 / 完成重设计 UI / 自动门禁 + 基准 + 真机清单 / 分阶段提交 + 新 Alpha 包」
- 交付版本：Alpha.9 基线 `1.0.0-alpha.9+9`；并行审计修复后 Alpha.10 `1.0.0-alpha.10+10`（Linux x64 + Android arm64），本地提交，不 push

---

## 1. 最终结果

| 阶段 | 计划内容 | 结果 |
|---|---|---|
| P0 | 归档旧文档、写新计划/架构/格式/协议 | 完成；旧文档移至 `docs/agent/archive/`，当前文档索引重写 |
| P1 | 原生核心重写：规范化文档 schema、流式资产、统一 PDF 导出、只读第二实例 | 完成；文件拆分到 `common/`、`workspace.*`、`document_store.*`、`asset_store.*`、`book_ops.cpp`、`mupdf_*` |
| P2 | Dart 强类型基础、仓库、增量保存、HTTP 无关本地化 | 完成；`core/models.dart`、`data/save_batch.dart`、`data/repository.dart`、ARB zh/en、主题令牌 |
| P3 | 资料库、设置、导入进度/密码、多选/回收站/文件夹 | 完成；响应式宽/窄布局，卡片网格，批量操作，启动/错误页 |
| P4 | 编辑器：画布、工具、选择、撤销、自动保存、图层/页面、文本/图片/附件、只读 | 完成；`EditorController` + `CanvasView` + 共享 painter + 面板/对话框 |
| P5 | 导出/导入：`.meowo` 快照、PNG、统一 PDF 导出、进度/取消/报告、Android SAF | 完成；Dart 逐页叠加层 + C++ MuPDF 统一写入；Android MethodChannel 文件桥 |
| P6 | 基准、压力测试、文档、新 Alpha 打包、验收清单 | 完成；见 `reports/2026-12-19-full-rewrite-delivery.md` |

---

## 2. 验收门禁结果

### 2.1 Alpha.9 交付时快照

- `scripts/verify.sh`：通过（CTest 32/32、`flutter analyze` 零问题、`flutter test` 47/47）。
- `scripts/bench.sh` 与 `scripts/stress_large_pdf.sh`：交付时均已运行通过（历史数值不再复列，见审计修复后最终复测 §2.2）。
- Linux release：构建成功，8 秒冒烟 `exit 124` 无崩溃。
- 交付时 Android arm64 release：构建成功，versionCode 9 / alpha.9，debug 签名；旧 APK 主库在 `lib/arm64-v8a`，但实际还包含 `armeabi-v7a`/`x86_64` 的 `libdartjni.so`。**无真机运行验证（无连接设备）**。
- 打包（审计前 Alpha.9 历史快照；已从 `dist/` 移除）：`meowo-1.0.0-alpha.9-linux-x64.tar.gz`（41,588,565 B，SHA256 `cfe675b554cac404e305f2c7558d6070e2eba0c893006152f9a1bf8523ccfb24`）、`meowo-1.0.0-alpha.9-android-arm64.apk`（31,833,967 B，SHA256 `856a8d8f026dcbcb77fafb709ab1e741dc40d1d1f22f94111c713b681ce84783`）。当时 Alpha.10 产物见 §2.2（历史；现 `dist/` 已由 Alpha.11 覆盖）。

### 2.2 审计修复后最终复测（2026-12-19）

- `scripts/verify.sh` exit 0：CTest **63/63**（7 suites）、`flutter analyze` 零问题、`flutter test` **86/86**、`python3 scripts/check_android_bridge.py` 通过、全部脚本 `bash -n` 通过；包含最新 Linux `openFileWithSystem` 的 `ProcessException` 包装修复。
- `scripts/bench.sh`（Release，Linux x64）：create 500 pages 20.27 ms；open 500-page doc 2.45 ms；load empty page 0.37 ms；save 20k strokes 502.74 ms；load 20k strokes 179.44 ms；save single element avg 5.41 ms；add 64 MiB asset 130.43 ms；extract 64 MiB asset 25.84 ms；RSS after 500 pages 11.83 MiB；RSS after 20k strokes / peak 144.54 MiB（含测试 JSON 夹具）。
- `scripts/stress_large_pdf.sh` exit 0：120 MiB PDF（125,830,077 B）import 430.41 ms、SVG render 226.51 ms、export 2 vector pages 226.49 ms、fallback 0、peak RSS 16.10 MiB；329 MiB PDF（344,982,461 B）import 1216.71 ms、export 2 PNG fallback pages 8.82 ms、`raster`/`large_source_raster`、peak RSS 16.27 MiB。
- Alpha.10 发布产物（2026-12-19，**历史**；现已被 Alpha.11 覆盖并从 `dist/` 移除）：Linux `dist/meowo-1.0.0-alpha.10-linux-x64.tar.gz`（41,669,160 B，SHA256 `83b22444119ca1d6fb18400b217491eb887535df0053aa8ac5dd0140e163fa6c`，冒烟 `exit 124` 无崩溃）；Android `dist/meowo-1.0.0-alpha.10-android-arm64.apk`（31,853,354 B，SHA256 `e57eb534d309e8a2b052cfb855dc0b6f0a5aab3ea546eaf90ed65d44865b771e`，versionCode 10 / versionName 1.0.0-alpha.10，仅 arm64-v8a，静态校验通过）。旧 Alpha.9 二进制当时已移除。
- 并行审计修复与 Alpha.10 打包当时已分阶段本地提交，不 push；修复后模拟器复测见 `testing.md` §5.3 与打包/复测报告；真实 Android 设备未验证。后续 Alpha.11 交付与当前 `dist/` 状态见 `reports/2026-12-19-alpha11-reading-studio.md`、`testing.md` 与 `HANDOFF.md`。

---

## 3. 明确不在本轮范围（已记录为限制）

- Windows 工程与 Windows Ink（本机无工具链，仅验收 Android + Linux）。
- 旧 Alpha 数据的在线迁移（仅自动归档旧工作区）。
- OCR、阅读器内 PDF 文本层/选择/书内搜索/大纲/内部链接（资料库搜索包含导入提取文本）、完整 Markdown/KaTeX 渲染、页面拖拽重排、桌面拖放、系统打印。
- 正式发布签名、完整 AGPL 许可证文本与依赖清单打包、独立安全审计/模糊测试/覆盖率门禁。

## 4. 提交与证据

- 实现提交：`05f02c2 refactor(core): rewrite normalized storage, streaming assets and unified PDF export`
- 应用提交：`5ca4ebb refactor(app): rebuild typed Flutter UI, localization and editor pipeline`
- 交付文档/脚本/打包提交紧随其后（见 `git log`）；未 push。
- 完整交付证据与手工验收清单：`docs/agent/reports/2026-12-19-full-rewrite-delivery.md`、`docs/agent/testing.md`（Alpha.9 交付快照与审计后复测）；交付后并行修复/门禁/基准/压力：`docs/agent/reports/2026-12-19-parallel-audit-hardening.md`；Alpha.10 打包与模拟器复测：`docs/agent/reports/2026-12-19-alpha10-packaging-and-emulator-retest.md`。并行审计修复与 Alpha.10 打包已分阶段本地提交，不 push（提交记录见 `git log`）。
