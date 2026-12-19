# Meowo 喵记

本地优先的手写笔记、文档与 PDF/EPUB 阅读批注应用。  
Flutter（Material 3 UI）+ C++23 核心 + SQLite + MuPDF，支持 Android（arm64-v8a，Android 12+）与 Linux x64。

当前版本：**1.0.0-alpha.11**（`1.0.0-alpha.11+11`，核心 `1.0.0-alpha.11`；2026-12-19 在分支 `feat/alpha11-reading-studio` 完成 Alpha.11 Reading Studio，基线 Alpha.10 `bba0a2e`）。
本地代码提交：`9cb3d9d`（core/native 阅读只读 API 与进度字段）、`5a3b3aa`（Dart/Flutter Reading Studio、阅读 UI、性能与测试）；文档/Alpha.11 打包提交 `cbea2ad`（最终交接回填提交为分支 HEAD 本地提交），**不 push、不发布**。`dist/` 已覆盖为 Alpha.11 产物（旧 Alpha.10 二进制已移除）。

> 说明：独立 UI 审查（`ses_d716b6403ffeliCNKsw6H5jLSO`）已完成，全部 P1/P2/P3 发现已修复并集成，`reader_ui_test.dart` 新增 15 个聚焦测试（现 36 个）。最终 `scripts/verify.sh --bench` exit 0（Android bridge 静态校验、C++ Debug + CTest wrapper 1/1 / GTest 83/83、8 套件、`flutter gen-l10n`、`flutter analyze` No issues found、Flutter **218/218** / 21 个测试文件、脚本 `bash -n`）；Release 基准与压力测试已复跑（详见 [testing.md](docs/agent/testing.md) §2 与 [Alpha.11 报告](docs/agent/reports/2026-12-19-alpha11-reading-studio.md)）。**Alpha.11 已在 x86_64 审计模拟器完成关键阅读流程 E2E 复测（临时 x86_64 审计 APK，非 dist arm64 APK/非真机）**；`dist/` 的 Android arm64 APK 仅构建 + 静态校验（debug 签名，内部测试用），Linux release 仅 8 秒冒烟（`exit 124` 正常超时，无崩溃）；真实 Android 设备未验证。新 OpenCode 会话已尝试创建（`ses_d71373717ffeGYrLGlkRVwJGKl`）但按用户“不开新窗口，始终保持继续推进”要求立即中断，后续在当前会话继续推进（见 [docs/agent/HANDOFF.md](docs/agent/HANDOFF.md)）。详情与交接见 [docs/agent/HANDOFF.md](docs/agent/HANDOFF.md) 与 [Alpha.11 报告](docs/agent/reports/2026-12-19-alpha11-reading-studio.md)。

---

## 快速开始

```bash
# 1. 准备本地工具链（只需一次）
#    MuPDF 1.26.3 源码与静态库不入库，放到 .tools/mupdf/mupdf-1.26.3-source（或设 MEOWO_MUPDF_ROOT）
#    默认同时要求 Android SDK/NDK；仅做 Linux 可加 --skip-android
scripts/build_mupdf.sh [--skip-android]

# 2. 自动门禁：Android 静态校验 + C++ 构建 + CTest + flutter gen-l10n/analyze/test
scripts/verify.sh
scripts/verify.sh --bench     # 再跑 Release 基准

# 3. 压力测试（可选）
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
# Linux：解压 dist/meowo-1.0.0-alpha.11-linux-x64.tar.gz 后运行 bundle/meowo
./apps/meowo/build/linux/x64/release/bundle/meowo

# 可选：用独立资料库目录做冒烟测试
MEOWO_LIBRARY=/tmp/meowo-demo ./apps/meowo/build/linux/x64/release/bundle/meowo

# Android：连接设备后安装 dist/meowo-1.0.0-alpha.11-android-arm64.apk
adb install -r apps/meowo/build/app/outputs/flutter-apk/app-release.apk
```

---

## 功能概览

- **资料库**：响应式卡片网格（200% 字体/横屏可滚动）、搜索（标题/正文/附件/书籍提取文本）、收藏、排序（修改/最近打开/创建/标题）、文件夹（最多三级，新建自动进入当前文件夹）、回收站与清空、多选批量操作、导入进度、单复数文案、设置（中/英文/浅/深/跟随系统）；书籍卡片显示作者与有效阅读进度（`Page X of Y` + 进度条，损坏/缺失隐藏）。
- **编辑器**：书页文档与无极画布；笔 / 荧光笔（source-over 透明高亮）/ 像素与整笔橡皮 / 指针与矩形/自由套索选择 / 移动 / 文本选择；文本框（Markdown 源码 + 实时预览）；页面正文；图片（裁剪、90° 旋转、翻转）；附件（引用保护、Linux/Android 系统打开）；图层（最多 5 层，显隐、锁定、透明度、排序）；页增删/复制、笔记页插入、页面重排（书内仅笔记页可移动、源页顺序固定）；编辑器全局快捷键、方向键平移、缩放/适应页面。
- **阅读工作台（Alpha.11）**：书籍默认进入阅读模式（隐藏 app tabs/编辑栏；轻量 chrome：返回/标题/搜索/目录/书签/更多/页面文本/页面导航/上下页与进度/Annotate）；边缘点击或键盘/滚轮翻页、pinch/Ctrl+滚轮缩放、跨页保留缩放（切换 tab/控制器重置缩放，分页平移/缩放 clamp 不离开视口）、中央点击切换 chrome；文本选择工具（跨行/反向/单词、端点/手柄拖动修复、独立复制条、Ctrl+C 文本优先、只读可复制）；书内搜索（250 ms debounce、结果分组、200 匹配截断、取消/过期防护、无 OCR 说明）；目录/内部链接跳转（外部链接仅显示/复制不自动打开；深层目录在 360 px/200% 下缩进上限 6×16 px）；Page Text（导入提取文本可选择/复制，复制失败内联显示）；书签列表/标签/40 条上限/只读禁用；页面导航器跳页、All/Notes/Annotated/Bookmarked 过滤、缩略图瓦片、长按拖拽重排与末尾落点、删除确认、插入笔记页位置与背景选项；续读位置/书签存于工作区 settings（不进入 `.meowo` 快照）。
- **阅读可访问性与保存反馈**：隐藏 chrome 退出焦点遍历（`ExcludeFocus`）且不被辅助技术读取；Space 仅在画布获得焦点时翻页，导航键忽略按住重复且不覆盖已聚焦按钮；缩放后手型点击仍可切换 chrome/激活链接，仅 reader mode 书籍启用可见链接命中；阅读模式保存失败显示状态 chip/SnackBar/重试，导航失败不假装成功；搜索/批注数单复数安全文案（`searchMatchCountText`/`annotationCountText` + ARB 占位符元数据）。
- **PDF/EPUB**：MuPDF 按内容识别并导入为固定页书籍；≤128 MiB 未加密 PDF 以按需 SVG 矢量显示，超过阈值、加密（含 owner-only）或 EPUB 使用 PNG 页面；普通文档/笔记页正文可编辑；书籍源页结构与正文/textContent 只读，可直接批注（手写/高亮/文本/图片/附件），可插入笔记页编辑正文。**结构化阅读 API（目录/实时文本层/书内搜索/链接）仅适用于未加密矢量 PDF 且源 ≤128 MiB**；EPUB/加密/大源返回明确不可用原因（不尝试密码），无 OCR/扫描文本/批注搜索、无跨页匹配。
- **导出**：`.meowo` 一致快照、当前页 PNG、压平 PDF（源页矢量 + 笔迹/荧光笔矢量 + 文本/图片/附件约 300 DPI 透明叠加；源页可见注释/表单外观压平、文字转轮廓）。桌面/Android 使用临时目标/SAF 流式复制与取消清理；Android `--verify-only` 校验 arm64-only 与精确 `.so` 集合。
- **数据安全**：流式资产读写、元素级增量事务保存、严格 schema/字段/路径/UTF-8 校验（含 `textContent` ≤256 KiB 与更严格 `book_json`）、标题 500 字节按码点截断、命令级撤销（最多 100 步 / 48 MiB，权重覆盖原地修改）、保存失败保留待保存批次并阻止离开、第二实例只读与只读目录 immutable 回退、崩溃一致原子发布（no-replace/普通文件覆盖/拒绝目录/符号链接）、Android 进程级引擎复用、SAF 流式文件桥；schema 仍为 v2，无新表/FTS/迁移/持久缓存/sidecar。

完整边界、协议与已知限制见 [docs/agent/README.md](docs/agent/README.md) 与 [docs/agent/architecture.md](docs/agent/architecture.md)、[format.md](docs/agent/format.md)、[protocol.md](docs/agent/protocol.md)、[ux.md](docs/agent/ux.md)。

---

## 仓库结构

```text
apps/meowo/                     Flutter 应用（Android + Linux）
  lib/
    main.dart                   启动与资料库打开
    app/                        应用外壳、主题、WorkspaceController、PopScope 生命周期
    core/                       FFI 绑定、错误、强类型模型（含 reader_models/reading_preferences）、ID
    data/                       仓库层（含阅读器 worker 接口）、增量 SaveBatch、导出模型
    features/library/           资料库界面与导入流程（SAF 流式缓存、文件夹继承、阅读进度/Recently opened）
    features/editor/            编辑器控制器、画布、绘制、导出任务、面板、reader_ui/reader_sheets 阅读工作台
    l10n/                       ARB（zh/en）、error_text、count_text 与生成代码
    platform/                   Android SAF / 文件桥接（pick/open/copy/delete/附件）
    ui/                         主题令牌、文本字节限制、错误反馈、通用对话框
  android/                      Kotlin MainActivity/MeowoApplication 文件桥与进程级引擎
  test/                         Flutter 单元 / 集成 / Widget 测试（21 文件 218 用例，含 reader_*、performance_foundation、workspace_library、library_ui_progress）
packages/meowo_core/native/     C++23 核心
  include/meowo_core.h          稳定 C ABI（6 个函数，JSON 命令）
  src/common/                   错误、SQLite RAII/只读回退、严格字段/UTF-8/原子发布
  src/workspace.*               工作区锁/只读/三态探测/归档/文件夹/回收站/设置（分页）/搜索/排序
  src/document_store.*          规范化 schema v2、严格校验、批次事务、快照
  src/asset_store.*             流式 BLOB 写入/提取、512 MiB 上限、事务引用保护
  src/book_ops.cpp              PDF/EPUB/Markdown 导入、SVG 渲染、统一 PDF 导出、阅读器只读 op 编排
  src/mupdf_import.cpp          MuPDF 页面 PNG/文本、元数据、SVG
  src/mupdf_export.cpp          MuPDF PDF writer、注释/表单压平、矢量笔迹、取消
  src/mupdf_reader.*            阅读器 outline/结构化文本/链接/搜索只读提取
  tests/                        GTest 83 用例/8 套件（含 book_reader_test 20 用例），CTest wrapper 1/1；基准、大 PDF 压力工具
scripts/                        构建、验证、Android 静态校验、基准、压力、MuPDF 引导
docs/agent/                     架构/格式/协议/UX/测试、计划、交付/审计报告、HANDOFF/决策
dist/                           Alpha.11 打包产物与 SHA256SUMS（旧 Alpha.10 二进制已移除）
```

---

## 数据与兼容性

- 资料库：`workspace.sqlite` schema v2；文档：`documents/<id>.meowo` 单文件 SQLite schema v2；均校验全部表列/主键与严格 JSON 元数据。
- 大 PDF 导入/提取不整文件进内存；单资产上限 512 MiB；源拒绝目录/FIFO/设备（源符号链接按目标校验），输出/提取目标拒绝目录/符号链接/特殊文件；覆盖导出不损坏已有目标。
- 单文档 `paged` 1–500 页（500 页上限不适用于 `book`）；`infinite` 恰好 1 页；每页 1–5 层；页面尺寸 ≤20000 pt；`book` 源页顺序/结构/正文不可变、可在源页批注。
- **不兼容旧 Alpha 工作区**：检测到旧/损坏工作区时自动归档 `workspace.sqlite*`（含 journal）、`documents/`、`.import/` 到 `legacy-archive-<时间戳>/`（失败回滚）并新建资料库，启动后提示归档路径；归档保留旧数据但新应用不会列出。
- 搜索：资料库搜索使用缓存每文档搜索文本，包含导入 PDF/EPUB 提取文本（≤256 KiB/页）与正文/文本元素/附件名；**书内搜索**按需通过原生 MuPDF 对未加密矢量 PDF 提取文本搜索（不落盘索引，最多 200 匹配，无 OCR/批注/注释搜索/跨页匹配）。
- 阅读状态：`reading.<docId>`（≤128 B）与 `bookmarks.<docId>`（≤40 条/≤4096 B）存于 workspace `settings`，不包含在 `.meowo` 快照中；只读不写；purge 后 best-effort 清理，trash/restore 保留；损坏值宽容处理。

详细 schema 与不变量见 [docs/agent/format.md](docs/agent/format.md)。

---

## 验证与已知限制

**Alpha.11 最终验证（2026-12-19，Linux x64 本机）**

- `scripts/verify.sh --bench` exit 0：Android bridge 静态校验（`python3 scripts/check_android_bridge.py`）与脚本 `bash -n` 通过；C++ Debug 构建 + CTest wrapper **1/1** 通过（完整 GTest 直跑 **83/83 用例、8 套件**，含新 `book_reader_test.cpp` 20 用例）；`flutter gen-l10n`；`flutter analyze` **No issues found**；Flutter **218/218 All tests passed**（21 个测试文件；`reader_ui_test.dart` 36 用例，含 UI 审查收尾 15 个聚焦测试）。
- 独立 UI 审查（`ses_d716b6403ffeliCNKsw6H5jLSO`）全部 P1/P2/P3 已修复并集成：切换 tab/控制器重置缩放、分页平移/缩放 clamp 不离开视口、反向与点词选择手柄拖动修复、隐藏 chrome `ExcludeFocus`、Space 仅画布聚焦且导航键忽略重复/不覆盖已聚焦按钮、缩放后手型点击切换 chrome/激活链接、`pageTileSemantic` ARB 占位符元数据、链接命中仅 reader mode 书籍可见区、保存失败 chip/SnackBar/重试与导航失败不撒谎、页面导航删除确认、插入笔记页背景选项（Blank/Ruled/Grid/Dotted）、Page Text 复制失败内联显示、深层目录缩进 6×16 px 上限、单复数安全 `searchMatchCountText`/`annotationCountText`、错误映射含 `outline_load_failed`/`source_open_failed`/`source_unavailable`/`text_layer_too_large`/`page_reader_failed` 与书签/只读/存储码。
- Release 基准（`scripts/verify.sh --bench`）：`add_64mib_asset_ms` 124.07、`create_500_pages_ms` 21.51、`extract_64mib_asset_ms` 24.21、`load_20k_strokes_ms` 177.36、`load_empty_page_in_500_doc_ms` 0.29、`open_500_page_doc_ms` 2.96、`save_20k_strokes_ms` 528.60、`save_single_element_avg_ms` 5.97；`rss_after_500_pages_mib` 12.02、`rss_after_20k_strokes_mib` / 峰值 RSS 144.65 MiB（含测试 JSON 夹具）。
- Release 压力（`stress_large_pdf.sh` exit 0）：120 MiB PDF（125,830,077 B）导入 454.46 ms、SVG 渲染 232.43 ms、矢量导出 224.71 ms / 2 页 / `vector_pages=2` / fallback 0 / 输出 3,754 B、峰值 RSS 14.21 MiB；329 MiB PDF（344,982,461 B）导入 1,266.36 ms、PNG 回退导出 7.71 ms / 2 页 / `raster` + `large_source_raster` / `fallback_pages=2` / 输出 12,697 B、峰值 RSS 14.28 MiB。
- **发布产物（`dist/`，本地构建，未发布/未 push）**：
  - Linux：`dist/meowo-1.0.0-alpha.11-linux-x64.tar.gz`，41,905,097 B，SHA256 `b1a7615b085bd4ecf66b12ec4ac9b8f6827bb663f4c64fc170861bf94ad79ea4`；解压顶层 `meowo-1.0.0-alpha.11-linux-x64/bundle/meowo`；`scripts/build_linux_app.sh` 成功；解压后 8 秒冒烟 `exit 124`（正常超时）无崩溃，日志仅 Impeller OpenGLESSDF 后端提示与无害 GTK cursor theme 提示。
  - Android：`dist/meowo-1.0.0-alpha.11-android-arm64.apk`，32,275,446 B，SHA256 `57b568ae419dfe18861e43bf14e3d1132445de758153276cf86d24484d1108d2`；包名 `app.meowo`，versionCode 11 / versionName 1.0.0-alpha.11，minSdk 31 / targetSdk 36，仅 `arm64-v8a`；`.so`：`libapp.so` 7,996,296 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,649,320 B；Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`；`scripts/build_android_apk.sh --verify-only` 静态校验通过。**仅构建 + 静态校验 + debug 签名（内部测试用），不能用于商店发布。**
  - `dist/SHA256SUMS` 已更新为以上两项；旧 Alpha.10 tar/apk 已移除。文档/Alpha.11 打包提交 `cbea2ad`；最终交接回填提交为分支 HEAD 本地提交，不 push。
- **验证范围与未验证项**：Alpha.11 已在保留的 x86_64 审计模拟器 `meowo-audit` 用临时 x86_64 审计 APK（`meowo-alpha11-emulator-x86_64.apk`，非 `dist/` 的 arm64 APK）实测通过关键阅读流程——默认阅读模式与 chrome 显隐/点击翻页、书内搜索命中/高亮/跳转、嵌套目录导航、书签添加/改标签/过滤、Page Text、文本选择与系统剪贴板复制、内部链接跳转、外部链接安全复制弹窗（不自动打开）、Pages 导航/过滤/插入笔记页（Ruled + 文档末尾）/复制/删除确认取消、阅读进度持久化与 force-stop 后恢复、最近打开排序、同进程重开保持可写且无只读横幅；证据 `/tmp/opencode/meowo-emulator/alpha11-shots/`（01..38）与 `testing.md` §5.4。**真实 Android arm64 真机仍未验证（无设备）**；`dist/` arm64 APK 仅构建 + 静态校验 + debug 签名；Linux 仅 8 秒冒烟（非完整交互验收）；拖拽重排手势、200%/横屏人工回归、PDF/PNG/.meowo 重名导出 UI、完整 SAF 取消/云盘/system viewer、压感/延迟/完整掌拒/arm64 性能/长时间稳定性、源页 PDF 批注/导出回归均未在该构建上复测。Alpha.10 x86_64 模拟器历史复测与未复测项仅适用于 Alpha.10，见 [testing.md](docs/agent/testing.md) §5.3 与历史报告。

**历史 Alpha.10（`1.0.0-alpha.10+10`，2026-12-19 并行审计加固）**：原产物 `meowo-1.0.0-alpha.10-linux-x64.tar.gz`（41,669,160 B，SHA256 `83b22444119ca1d6fb18400b217491eb887535df0053aa8ac5dd0140e163fa6c`）与 `meowo-1.0.0-alpha.10-android-arm64.apk`（31,853,354 B，SHA256 `e57eb534d309e8a2b052cfb855dc0b6f0a5aab3ea546eaf90ed65d44865b771e`，versionCode 10/versionName 1.0.0-alpha.10）已从 `dist/` 移除；历史门禁/基准/压力/模拟器复测记录见 [加固报告](docs/agent/reports/2026-12-19-parallel-audit-hardening.md)、[Alpha.10 报告](docs/agent/reports/2026-12-19-alpha10-packaging-and-emulator-retest.md) 与 [testing.md](docs/agent/testing.md) §5.3。

**已知限制**：无 OCR/扫描图文本/批注注释搜索/跨页搜索；EPUB/加密/>128 MiB PDF 无目录/实时文本层/书内搜索（显示不可用原因；Page Text 仅显示导入提取文本，可能为空）；外部链接不自动打开；高亮笔 source-over 已在模拟器验证、真机待确认；掌拒仅实现活动笔/鼠标期间忽略 touch 指针（非完整掌拒）；`extract_asset` 仍同步主线程；核心部分警告为历史兼容字符串（已映射已知模式，未知/未识别回退原因原样/unknown）；Windows 工程未实现；Markdown 预览为 `flutter_markdown` 基础渲染；未包含完整 AGPL 文本与最终依赖许可证包；未做覆盖率/fuzz/独立安全审计；新 OpenCode 会话 `ses_d71373717ffeGYrLGlkRVwJGKl` 创建后已按用户要求立即中断，当前会话继续推进（见 `docs/agent/HANDOFF.md`）。详见 [docs/agent/README.md](docs/agent/README.md)、`docs/agent/HANDOFF.md` 与 [Alpha.11 报告](docs/agent/reports/2026-12-19-alpha11-reading-studio.md)。

---

## 许可证

项目采用 **GNU AGPL v3.0 或更高版本**（因为链接 AGPL 的 MuPDF）；正式发布前需补全完整许可证文本与依赖清单。详见 [LICENSE](LICENSE) 与 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
