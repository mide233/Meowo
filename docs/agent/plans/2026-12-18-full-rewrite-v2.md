# Meowo 全面重写计划（v2）

- 状态：`Complete`
- 日期：2026-12-18（执行与验收完成于 2026-12-19）
- 授权：负责人选择「全面重写 / Android + Linux / 仅保证新格式 / 最大自由度 / 完成重设计 UI / 自动门禁 + 基准 + 真机清单 / 分阶段提交 + 新 Alpha 包」
- 交付版本：`1.0.0-alpha.9+9`（Linux x64 + Android arm64），本地提交，不 push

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

- `scripts/verify.sh`：通过
  - CTest：32/32
  - `flutter analyze`：零问题
  - `flutter test`：47/47
- `scripts/bench.sh`（Release）：500 页创建 19 ms/打开 2.6 ms；20k 笔迹保存 423 ms/加载 156 ms；单元素保存平均 5.2 ms；64 MiB 资产写 118 ms/读 22 ms；峰值 RSS 139 MiB（含测试 JSON）。
- `scripts/stress_large_pdf.sh`：120 MiB PDF 矢量 SVG 2/2 + 矢量导出 2/2，峰值 RSS 16.4 MiB；329 MiB PDF 自动 `raster` 回退，PNG 导出 2/2，峰值 RSS 16.4 MiB。
- Linux release：构建成功，8 秒冒烟 `exit 124` 无崩溃。
- Android arm64 release：构建成功，versionCode 9 / alpha.9，仅 arm64-v8a，debug 签名；静态校验通过。**无真机运行验证（无连接设备）**。
- 打包：`dist/meowo-1.0.0-alpha.9-linux-x64.tar.gz`、`dist/meowo-1.0.0-alpha.9-android-arm64.apk`、`dist/SHA256SUMS`、`dist/README.md`。

---

## 3. 明确不在本轮范围（已记录为限制）

- Windows 工程与 Windows Ink（本机无工具链，仅验收 Android + Linux）。
- 旧 Alpha 数据的在线迁移（仅自动归档旧工作区）。
- OCR、PDF 可搜索文本层/大纲/内部链接、完整 Markdown/KaTeX 渲染、页面拖拽重排、桌面拖放、系统打印。
- 正式发布签名、完整 AGPL 许可证文本与依赖清单打包、独立安全审计/模糊测试/覆盖率门禁。

## 4. 提交与证据

- 实现提交：`05f02c2 refactor(core): rewrite normalized storage, streaming assets and unified PDF export`
- 应用提交：`5ca4ebb refactor(app): rebuild typed Flutter UI, localization and editor pipeline`
- 交付文档/脚本/打包提交紧随其后（见 `git log`）；未 push。
- 完整交付证据与手工验收清单：`docs/agent/reports/2026-12-19-full-rewrite-delivery.md`、`docs/agent/testing.md`。
