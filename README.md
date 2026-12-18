# Meowo 喵记

本地优先的手写笔记、文档与 PDF/EPUB 阅读批注应用。  
Flutter（Material 3 UI）+ C++23 核心 + SQLite + MuPDF，支持 Android（arm64-v8a，Android 12+）与 Linux x64。

当前版本：**1.0.0-alpha.9**（2026-12-19，全面重写后的首个 Alpha 包）。

---

## 快速开始

```bash
# 1. 准备本地工具链（只需一次）
#    MuPDF 1.26.3 源码与静态库不入库，放到 .tools/mupdf/mupdf-1.26.3-source
scripts/build_mupdf.sh

# 2. 自动门禁：C++ 构建 + CTest + flutter analyze + flutter test
scripts/verify.sh

# 3. 可选基准与压力测试
scripts/bench.sh
scripts/stress_large_pdf.sh

# 4. 构建应用
scripts/build_linux_app.sh     # -> apps/meowo/build/linux/x64/release/bundle
scripts/build_android_apk.sh   # -> apps/meowo/build/app/outputs/flutter-apk/app-release.apk
```

### 前置依赖

- Flutter 3.47 / Dart 3.13（默认使用 `.tools/flutter`，也可设置 `FLUTTER=/path/to/flutter`）
- CMake ≥ 3.25、Ninja、C++23 编译器、pkg-config
- SQLite3 开发库、GoogleTest
- MuPDF 1.26.3 静态库（Linux 与 Android arm64）
- Android：SDK（`ANDROID_HOME` 或 `apps/meowo/android/local.properties`）、NDK `28.2.13676358`、JDK 17+（`JAVA_HOME` 或 PATH 中的 `java`）

构建脚本不再硬编码个人目录；缺少工具时会给出明确错误。

### 运行

```bash
# Linux：解压 dist 包后运行 bundle/meowo；开发时也可直接运行 release bundle
./apps/meowo/build/linux/x64/release/bundle/meowo

# 可选：用独立资料库目录做冒烟测试
MEOWO_LIBRARY=/tmp/meowo-demo ./apps/meowo/build/linux/x64/release/bundle/meowo

# Android：连接设备后安装
adb install -r dist/meowo-1.0.0-alpha.9-android-arm64.apk
```

---

## 功能概览

- **资料库**：响应式卡片网格、搜索、收藏、排序、文件夹（最多三级）、回收站与清空、多选批量操作、导入进度、设置（中/英文、浅/深/跟随系统）。
- **编辑器**：书页文档与无极画布；笔 / 荧光笔 / 像素与整笔橡皮 / 指针与矩形/自由套索选择 / 移动；文本框（Markdown 源码 + 预览）；页面正文；图片（裁剪、90° 旋转、翻转）；附件（引用保护、Linux/Android 系统打开）；图层（最多 5 层，显隐、锁定、透明度、排序）；页增删/复制。
- **PDF/EPUB**：MuPDF 导入为固定页书籍；≤128 MiB PDF 以按需 SVG 矢量显示，超过阈值或加密/EPUB 使用 PNG 页面；书籍源页只读，可插入笔记页并编辑。
- **导出**：`.meowo` 一致快照、当前页 PNG、压平 PDF（源页矢量 + 笔迹/荧光笔矢量 + 文本/图片/附件图标约 300 DPI 透明叠加）。Android 通过系统文件选择器（SAF）保存。
- **数据安全**：流式资产读写、元素级增量事务保存、命令级撤销（最多 100 步 / 48 MiB）、保存失败保留待保存批次并阻止离开、第二实例只读模式、崩溃一致的临时文件 + 原子重命名。

完整边界、协议与已知限制见 [docs/agent/README.md](docs/agent/README.md)。

---

## 仓库结构

```text
apps/meowo/                     Flutter 应用（Android + Linux）
  lib/
    main.dart                   启动与资料库打开
    app/                        应用外壳、主题、WorkspaceController
    core/                       FFI 绑定、错误、强类型模型、ID
    data/                       仓库层、增量 SaveBatch、导出模型
    features/library/           资料库界面与导入流程
    features/editor/            编辑器控制器、画布、绘制、导出任务、面板
    l10n/                       ARB（zh/en）与生成代码
    platform/                   Android SAF / 文件桥接
    ui/                         主题令牌、通用对话框
  test/                         Flutter 单元 / 集成 / Widget 测试
packages/meowo_core/native/     C++23 核心
  include/meowo_core.h          稳定 C ABI（JSON 命令）
  src/common/                   错误、SQLite RAII、工具
  src/workspace.*               工作区目录、锁、只读、文件夹、回收站、设置、搜索
  src/document_store.*          规范化文档 schema、批量事务、快照
  src/asset_store.*             流式 BLOB 读写与引用保护
  src/book_ops.cpp              PDF/EPUB 导入、SVG 渲染、统一 PDF 导出
  src/mupdf_import.cpp          MuPDF 页面渲染 / SVG
  src/mupdf_export.cpp          MuPDF PDF writer、矢量笔迹、压平设备
  tests/                        CTest、基准、大 PDF 压力工具
scripts/                        构建、验证、基准、压力、MuPDF 引导
docs/agent/                     当前架构/格式/协议/测试文档、计划与报告
dist/                           Alpha 打包产物与校验和
```

---

## 数据与兼容性

- 资料库：`workspace.sqlite` schema v2；文档：`documents/<id>.meowo` 单文件 SQLite schema v2。
- 大 PDF 导入/提取不整文件进内存；单资产上限 512 MiB。
- **不兼容旧 Alpha 工作区**：检测到旧/损坏工作区时自动移动到 `legacy-archive-<时间戳>/` 并新建资料库，启动后提示归档路径。
- 单文档 ≤500 页（书页）、每页 1–5 层、书籍源页顺序不可变。

详细 schema 与不变量见 [docs/agent/format.md](docs/agent/format.md)。

---

## 验证与已知限制

- 自动化：CTest 32 项 + Flutter 47 项 + `flutter analyze` 零问题；`scripts/bench.sh`、`scripts/stress_large_pdf.sh` 可复现。
- 120 MiB PDF：矢量页面 + 矢量导出；329 MiB PDF：自动 PNG 回退；Linux x64 压力测试峰值 RSS 约 16.4 MiB。
- 未在真实 Android 设备上运行验证（当前环境无设备）；安装包使用 debug 签名，仅用于内部测试。
- 其他限制（无 OCR/文本层、无 Windows 工程、附件打开仅 Linux/Android、无 PDF 文本搜索等）见 [docs/agent/README.md](docs/agent/README.md) 与交付报告。

---

## 许可证

项目采用 **GNU AGPL v3.0 或更高版本**（因为链接 AGPL 的 MuPDF）；正式发布前需补全完整许可证文本与依赖清单。详见 [LICENSE](LICENSE) 与 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
