# Meowo 喵记

本地优先的手写笔记、文档与 PDF/EPUB 阅读批注应用。  
Flutter（Material 3 UI）+ C++23 核心 + SQLite + MuPDF，支持 Android（arm64-v8a，Android 12+）与 Linux x64。

当前版本：**1.0.0-alpha.10**（2026-12-19，并行审计加固后覆盖重建；Alpha.9 为历史重写基线）。

> 说明：并行审计加固修复与 Alpha.10 打包已分阶段本地提交（不 push）。最终 `scripts/verify.sh`、基准、压力、Linux/Android 构建与 `dist/` 静态校验均已通过；`dist/` 已覆盖重建为 Alpha.10，旧 Alpha.9 二进制已移除。修复后模拟器复测见 [docs/agent/testing.md](docs/agent/testing.md) §5.3 与 [Alpha.10 打包/复测报告](docs/agent/reports/2026-12-19-alpha10-packaging-and-emulator-retest.md)；真实 Android 设备仍未验证。

---

## 快速开始

```bash
# 1. 准备本地工具链（只需一次）
#    MuPDF 1.26.3 源码与静态库不入库，放到 .tools/mupdf/mupdf-1.26.3-source（或设 MEOWO_MUPDF_ROOT）
#    默认同时要求 Android SDK/NDK；仅做 Linux 可加 --skip-android
scripts/build_mupdf.sh [--skip-android]

# 2. 自动门禁：Android 静态校验 + C++ 构建 + CTest + flutter gen-l10n/analyze/test
scripts/verify.sh

# 3. 可选基准与压力测试
scripts/bench.sh
scripts/stress_large_pdf.sh

# 4. 构建应用
scripts/build_linux_app.sh     # -> apps/meowo/build/linux/x64/release/bundle
scripts/build_android_apk.sh   # -> apps/meowo/build/app/outputs/flutter-apk/app-release.apk（构建后自动静态校验 APK）
scripts/build_android_apk.sh --verify-only <apk>   # 单独校验已有 APK
```

### 前置依赖

- Flutter 3.47 / Dart 3.13（默认使用 `.tools/flutter`，也可设置 `FLUTTER=/path/to/flutter`）
- CMake ≥ 3.25、Ninja、C++23 编译器、pkg-config、`python3`（Android 文件桥静态校验）
- SQLite3 开发库、GoogleTest；Linux 打包需 `readelf`（可选 `ldd`）
- MuPDF 1.26.3 静态库（Linux 与 Android arm64；`MEOWO_MUPDF_ROOT` / `MEOWO_MUPDF_CACHE_DIR` / `MEOWO_MUPDF_ARCHIVE` / 可选 `MEOWO_MUPDF_SHA256`）
- Android：SDK（`ANDROID_HOME` 或 `apps/meowo/android/local.properties`）、NDK `28.2.13676358`、JDK 17+（`JAVA_HOME` 或 PATH 中的 `java`）；APK 校验需 `aapt`、`unzip`
- 构建脚本不再硬编码个人目录；缺少工具时会给出明确错误；`verify.sh` 只接受 `--bench`

### 运行

```bash
# Linux：解压 dist/meowo-1.0.0-alpha.10-linux-x64.tar.gz 后运行 bundle/meowo
./apps/meowo/build/linux/x64/release/bundle/meowo

# 可选：用独立资料库目录做冒烟测试
MEOWO_LIBRARY=/tmp/meowo-demo ./apps/meowo/build/linux/x64/release/bundle/meowo

# Android：连接设备后安装 dist/meowo-1.0.0-alpha.10-android-arm64.apk
adb install -r apps/meowo/build/app/outputs/flutter-apk/app-release.apk
```

---

## 功能概览

- **资料库**：响应式卡片网格（200% 字体/横屏可滚动）、搜索（标题/正文/附件/书籍提取文本）、收藏、排序、文件夹（最多三级，新建自动进入当前文件夹）、回收站与清空、多选批量操作、导入进度、单复数文案、设置（中/英文、浅/深/跟随系统）。
- **编辑器**：书页文档与无极画布；笔 / 荧光笔（source-over 透明高亮）/ 像素与整笔橡皮 / 指针与矩形/自由套索选择 / 移动；文本框（Markdown 源码 + 实时预览）；页面正文；图片（裁剪、90° 旋转、翻转）；附件（引用保护、Linux/Android 系统打开）；图层（最多 5 层，显隐、锁定、透明度、排序）；页增删/复制（`book` 可 >500 页）；编辑器全局快捷键、方向键平移、缩放/适应页面。
- **PDF/EPUB**：MuPDF 按内容识别并导入为固定页书籍；≤128 MiB PDF 以按需 SVG 矢量显示，超过阈值、加密（含 owner-only）或 EPUB 使用 PNG 页面；普通文档/笔记页正文可编辑；书籍源页结构与正文/textContent 只读，可直接批注（手写/高亮/文本/图片/附件），可插入笔记页编辑正文。
- **导出**：`.meowo` 一致快照、当前页 PNG、压平 PDF（源页矢量 + 笔迹/荧光笔矢量 + 文本/图片/附件约 300 DPI 透明叠加；源页可见注释/表单外观压平、文字转轮廓）。桌面/Android 使用临时目标/SAF 流式复制与取消清理；Android `--verify-only` 校验 arm64-only 与精确 `.so` 集合。
- **数据安全**：流式资产读写、元素级增量事务保存、严格 schema/字段/路径/UTF-8 校验、标题 500 字节按码点截断、命令级撤销（最多 100 步 / 48 MiB，权重覆盖原地修改）、保存失败保留待保存批次并阻止离开、第二实例只读与只读目录 immutable 回退、崩溃一致原子发布（no-replace/普通文件覆盖/拒绝目录/符号链接）、Android 进程级引擎复用、SAF 流式文件桥。

完整边界、协议与已知限制见 [docs/agent/README.md](docs/agent/README.md) 与 [docs/agent/architecture.md](docs/agent/architecture.md)、[format.md](docs/agent/format.md)、[protocol.md](docs/agent/protocol.md)、[ux.md](docs/agent/ux.md)。

---

## 仓库结构

```text
apps/meowo/                     Flutter 应用（Android + Linux）
  lib/
    main.dart                   启动与资料库打开
    app/                        应用外壳、主题、WorkspaceController、PopScope 生命周期
    core/                       FFI 绑定、错误、强类型模型、ID
    data/                       仓库层、增量 SaveBatch、导出模型
    features/library/           资料库界面与导入流程（SAF 流式缓存、文件夹继承）
    features/editor/            编辑器控制器、画布、绘制、导出任务、面板
    l10n/                       ARB（zh/en）、error_text、count_text 与生成代码
    platform/                   Android SAF / 文件桥接（pick/open/copy/delete/附件）
    ui/                         主题令牌、文本字节限制、错误反馈、通用对话框
  android/                      Kotlin MainActivity/MeowoApplication 文件桥与进程级引擎
  test/                         Flutter 单元 / 集成 / Widget 测试（含 audit_*）
packages/meowo_core/native/     C++23 核心
  include/meowo_core.h          稳定 C ABI（6 个函数，JSON 命令）
  src/common/                   错误、SQLite RAII/只读回退、严格字段/UTF-8/原子发布
  src/workspace.*               工作区锁/只读/三态探测/归档/文件夹/回收站/设置/搜索
  src/document_store.*          规范化 schema v2、严格校验、批次事务、快照
  src/asset_store.*             流式 BLOB 写入/提取、512 MiB 上限、事务引用保护
  src/book_ops.cpp              PDF/EPUB/Markdown 导入、SVG 渲染、统一 PDF 导出
  src/mupdf_import.cpp          MuPDF 页面 PNG/文本、元数据、SVG
  src/mupdf_export.cpp          MuPDF PDF writer、注释/表单压平、矢量笔迹、取消
  tests/                        CTest（63 用例）、基准、大 PDF 压力工具
scripts/                        构建、验证、Android 静态校验、基准、压力、MuPDF 引导
docs/agent/                     架构/格式/协议/UX/测试、计划、交付与审计报告
dist/                           Alpha.10 打包产物与 SHA256SUMS（旧 Alpha.9 已移除）
```

---

## 数据与兼容性

- 资料库：`workspace.sqlite` schema v2；文档：`documents/<id>.meowo` 单文件 SQLite schema v2；均校验全部表列/主键与严格 JSON 元数据。
- 大 PDF 导入/提取不整文件进内存；单资产上限 512 MiB；源拒绝目录/FIFO/设备（源符号链接按目标校验），输出/提取目标拒绝目录/符号链接/特殊文件；覆盖导出不损坏已有目标。
- 单文档 `paged` 1–500 页（500 页上限不适用于 `book`）；`infinite` 恰好 1 页；每页 1–5 层；页面尺寸 ≤20000 pt；`book` 源页顺序/结构/正文不可变、可在源页批注。
- **不兼容旧 Alpha 工作区**：检测到旧/损坏工作区时自动归档 `workspace.sqlite*`（含 journal）、`documents/`、`.import/` 到 `legacy-archive-<时间戳>/`（失败回滚）并新建资料库，启动后提示归档路径；归档保留旧数据但新应用不会列出。
- 搜索：缓存每文档搜索文本，包含导入 PDF/EPUB 提取文本（≤256 KiB/页）与正文/文本元素/附件名；**无阅读器内文本层/选择/书内搜索**。

详细 schema 与不变量见 [docs/agent/format.md](docs/agent/format.md)。

---

## 验证与已知限制

- 最终 `scripts/verify.sh` exit 0：**CTest 63/63（7 套件）+ Flutter 86/86 + `flutter analyze` 零问题 + Android 文件桥静态校验 + 脚本 `bash -n`**；该次运行包含最新 Linux `openFileWithSystem` 的 `ProcessException` 包装修复。
- 审计修复后基准（Release，Linux x64，`scripts/bench.sh`）：create 500 pages 20.27 ms；open 500-page doc 2.45 ms；load empty page 0.37 ms；save 20k strokes 502.74 ms；load 20k strokes 179.44 ms；save single element avg 5.41 ms；add 64 MiB asset 130.43 ms；extract 64 MiB asset 25.84 ms；RSS after 500 pages 11.83 MiB；RSS after 20k strokes / peak 144.54 MiB（含测试 JSON 夹具）。
- 审计修复后压力（`scripts/stress_large_pdf.sh` exit 0）：120 MiB PDF（125,830,077 B）import 430.41 ms、SVG render 226.51 ms、export 2 vector pages 226.49 ms、fallback 0、peak RSS 16.10 MiB；329 MiB PDF（344,982,461 B）import 1216.71 ms、export 2 PNG fallback pages 8.82 ms、`raster`/`large_source_raster`、peak RSS 16.27 MiB。
- Alpha.10 发布产物（`dist/`，已覆盖重建）：Linux `meowo-1.0.0-alpha.10-linux-x64.tar.gz` 41,669,160 B，SHA256 `83b22444119ca1d6fb18400b217491eb887535df0053aa8ac5dd0140e163fa6c`（解压 8 秒冒烟 `exit 124` 正常超时无崩溃）；Android `meowo-1.0.0-alpha.10-android-arm64.apk` 31,853,354 B，SHA256 `e57eb534d309e8a2b052cfb855dc0b6f0a5aab3ea546eaf90ed65d44865b771e`（versionCode 10 / versionName 1.0.0-alpha.10，仅 `arm64-v8a`，debug 签名，`--verify-only` 静态校验通过）。旧 Alpha.9 二进制已移除。
- Android 真机未验证（当前无设备）；APK 为 debug 签名，仅用于内部测试。修复后模拟器复测结果见 `docs/agent/testing.md` §5.3 与 Alpha.10 打包/复测报告；未通过真机验收的项保持未验证。
- 修复与 Alpha.10 打包已分阶段本地提交，不 push（提交记录见 `git log`）。
- 其他限制：高亮笔 source-over 待 Impeller/真机确认；掌拒仅实现活动笔/鼠标期间忽略 touch 指针（非完整掌拒）；`extract_asset` 仍同步主线程；`PageThumbnailCache` 为 32 项 FIFO；核心警告为历史兼容字符串（已映射已知模式，未知/未识别回退原因原样/unknown）；无 OCR、阅读器内 PDF 文本层/搜索/大纲/链接、Windows 工程；Markdown 预览为 `flutter_markdown` 基础渲染；详见 [docs/agent/README.md](docs/agent/README.md) 与审计加固报告。

---

## 许可证

项目采用 **GNU AGPL v3.0 或更高版本**（因为链接 AGPL 的 MuPDF）；正式发布前需补全完整许可证文本与依赖清单。详见 [LICENSE](LICENSE) 与 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
