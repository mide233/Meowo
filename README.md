# Meowo 喵记

本地优先的手写笔记、文档与 PDF/EPUB 阅读批注应用。  
Flutter（Material 3 UI）+ C++23 核心 + SQLite + MuPDF，支持 Android（arm64-v8a，Android 12+）与 Linux x64。

当前版本：**1.0.0-alpha.12**（`1.0.0-alpha.12+12`，核心 `1.0.0-alpha.12`；分支 `feat/alpha11-reading-studio`，基线 Alpha.11 `7fefdae`）。Alpha.12 Study Pro 已交付并验证：形状工具、文本/正文样式、多选/对齐/分布/层级、页面背景、异步资产提取、按页缩略图失效、原生 worker 只读回退与异步资料库目录刷新；**schema v2 严格不变**（无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind），无新增原生协议 op/C ABI 变更，形状以普通 `StrokeElement` 折线保存。
本地代码提交：`f79c07c`（core：只读 worker 回退与核心版本升级）、`409d2f2`（app：Alpha.12 学习工具、异步提取与目录刷新）；docs/release 为随后分支 HEAD 本地提交，**不 push、不发布**。`dist/` 已覆盖为 Alpha.12 产物（旧 Alpha.11 二进制已移除，`dist/SHA256SUMS` 已更新且 `sha256sum -c` 通过，`dist/README.md` 已重写为 Alpha.12）。

> 最终验证（2026-12-20，Linux x64 本机）：`scripts/verify.sh --bench` **exit 0**——Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **86/86（8 套件）**；`flutter gen-l10n` 成功；`flutter analyze` **No issues found**；Flutter **278/278 tests passed（23 个测试文件）**。Release 基准与压力测试已跑完并记录在 [testing.md](docs/agent/testing.md) §2 与 [Alpha.12 报告](docs/agent/reports/2026-12-20-alpha12-study-pro.md)；Linux 8 秒冒烟 `exit 124` 正常超时无崩溃。**Alpha.12 未在 Android 模拟器或真实 Android 设备运行**；真实 Android 设备未验证（无设备）；`dist/` 的 arm64 APK 仅构建 + 静态校验（Android Debug 签名，内部测试用，不能用于商店），未安装运行。Alpha.11 x86_64 审计模拟器 E2E 与 Alpha.11/Alpha.10 的其余记录均为历史，不覆盖 Alpha.12。详情与交接见 [docs/agent/HANDOFF.md](docs/agent/HANDOFF.md) 与 [Alpha.12 报告](docs/agent/reports/2026-12-20-alpha12-study-pro.md)。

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
# Linux：解压 dist/meowo-1.0.0-alpha.12-linux-x64.tar.gz 后运行 bundle/meowo
./apps/meowo/build/linux/x64/release/bundle/meowo

# 可选：用独立资料库目录做冒烟测试
MEOWO_LIBRARY=/tmp/meowo-demo ./apps/meowo/build/linux/x64/release/bundle/meowo

# Android：连接设备后安装 dist/meowo-1.0.0-alpha.12-android-arm64.apk（debug 签名，内部测试用）
adb install -r apps/meowo/build/app/outputs/flutter-apk/app-release.apk
```

---

## 功能概览

- **资料库**：响应式卡片网格（200% 字体/横屏可滚动）、搜索（标题/正文/附件/书籍提取文本）、收藏、排序（修改/最近打开/创建/标题）、文件夹（最多三级，新建自动进入当前文件夹）、回收站与清空、多选批量操作、导入进度、单复数文案、设置（中/英文/浅/深/跟随系统）；书籍卡片显示作者与有效阅读进度（`Page X of Y` + 进度条，损坏/缺失隐藏）。**Async 目录（Alpha.12）**：`listDocumentsAsync`/`listFoldersAsync` 在只读 worker isolate 中执行既有 `list_documents`/`list_folders`（只读工作区允许，同步 API 保留）；刷新与搜索/筛选/排序/切文件夹使用 latest-wins generation 防陈旧，docs+folders 原子应用；加载期间保留旧卡片（空库才显示 spinner），失败保留旧卡片并显示错误、后续刷新可恢复；打开 tab 的较新元数据不被旧快照覆盖。
- **编辑器（Alpha.12 增补）**：
  - **形状工具**：直线 / 箭头 / 矩形 / 椭圆，以普通 `StrokeElement` 折线保存（`ShapeKind` + `shapePolyline`；无新元素 kind/schema）；使用笔颜色与笔宽（即使荧光笔工具激活）；拖拽实时预览仅画布 live，不进入静态缓存/导出；最小拖拽长度随缩放自适应（`max(2.0, 4.0/scale)`）且切页按页面身份取消预览/手势；退化/非有限拖拽拒绝且不产生历史/批次；只读/锁定/隐藏层拒绝；支持 book 源页批注、撤销/重做、持久化与 PNG/PDF 导出；形状为折线，**无填充、无端点/手柄/顶点编辑、箭头靠 retraced 折线**。
  - **文本与正文样式**：`updateTextElementStyle` / `updateBodyStyle` 更新既有字段（字号、行高、颜色、对齐、透明度），保留 Markdown；控制器归一化字号 `4..200`（UI 滑杆 `8..72`）、行高 `1..3`、透明度 `0..1`（UI 百分比滑杆 0..1、20 档），非有限输入忽略；损坏文本几何修复为有限且最小 `40×24`、位于页面边界（无限画布用无限边界）；单次历史/撤销。正文样式对话框标题使用 `bodyTextStyle`；不支持 book 源页与无限画布（`body_no_book_source` 通知），book 笔记页可用。
  - **多选/排列**：`additiveSelection` 工具开关（纯 UI 状态）+ 画布 Shift/Ctrl/Meta 临时 additive；additive 点选切换成员、空白保留集合（画布点击用 pointer-down 点防抖动），套索为并集（不移除已有选中），全选选择当前页可见未锁元素且只读允许；对齐 6 向（≥2，按 visualBounds 联合边界）、水平/垂直等间隙分布（≥3）、置顶/置底（仅所属图层内重排，保留相对顺序，仅 `elementOrder` 变化，单次历史）；不改变 `diffPage` 对元素索引变化 upsert 的既有契约；只读允许选择但写类排列禁用/拒写。
  - **页面背景**：`PageSummary.copyWith(background:)` + `setPageBackground`；paged/infinite/book 笔记页可改，book 源页拒绝并通知 `book_source_immutable`；支持撤销/重做/保存/导出；页面导航器内改背景会刷新对应缩略图。
  - 编辑器既有能力保留：笔 / 荧光笔（source-over 高亮）/ 像素与整笔橡皮 / 指针与矩形/自由套索选择 / 移动 / 文本选择；文本框（Markdown 源码 + 实时预览）；页面正文；图片（裁剪、90° 旋转、翻转）；附件（引用保护、Linux/Android 系统打开）；图层（最多 5 层，显隐、锁定、透明度、排序）；页增删/复制、笔记页插入、页面重排（书内仅笔记页可移动、源页顺序固定）；全局快捷键、方向键平移、缩放/适应页面。
- **阅读工作台（Alpha.11 引入，Alpha.12 保留）**：书籍默认进入阅读模式（隐藏 app tabs/编辑栏；轻量 chrome：返回/标题/搜索/目录/书签/更多/页面文本/页面导航/上下页与进度/Annotate）；边缘点击或键盘/滚轮翻页、pinch/Ctrl+滚轮缩放、跨页保留缩放（切换 tab/控制器重置缩放，分页平移/缩放 clamp 不离开视口）、中央点击切换 chrome；文本选择工具（跨行/反向/单词、端点/手柄拖动、独立复制条、Ctrl+C 文本优先、只读可复制）；书内搜索（250 ms debounce、结果分组、200 匹配截断、取消/过期防护、无 OCR 说明）；目录/内部链接跳转（外部链接仅显示/复制不自动打开；深层目录在 360 px/200% 下缩进上限 6×16 px）；Page Text（导入提取文本可选择/复制，复制失败内联显示）；书签列表/标签/40 条上限/只读禁用；页面导航器跳页、All/Notes/Annotated/Bookmarked 过滤、缩略图瓦片、长按拖拽重排与末尾落点、删除确认、插入笔记页位置与背景选项；续读位置/书签存于工作区 settings（不进入 `.meowo` 快照）。Alpha.11 的 UI 审查收尾修复均保留并回归。
- **即时手感 / 性能（Alpha.12 增补）**：
  - `MeowoRepository.extractAssetAsync` 经只读 `extract_asset` worker 执行（不加入 Dart `_workerWriteOps`，只读工作区允许；同步 `extractAsset` 保留兼容）；`AssetImageCache` 在并发 limiter 槽内异步提取，保持 disposed/stale、失败缓存不污染、pin/lease、延迟释放与 dispose 等待 limiter idle 后清理目录；`EditorController.openAsset`/`openAttachment` 异步提取到唯一临时目录 `meowo-open/<docId>/<uuid>/<safeName>`（避免同名覆盖与外部 viewer 读取竞态，含 busy/销毁防护；尚无自动清理策略）。
  - 编辑/撤销/结构操作不再整页清空缩略图：仅按受影响 page id 失效（结构增删/撤销失效新增/删除页，重排像素不变不失效），仅 dispose 全清；`PageThumbnailCache` 既有 per-key generation/epoch 使陈旧在途结果不缓存。
  - 原生 worker（`take_lock=false`）在只读权限/文件系统条件下回退严格只读连接（`readOnly=true`、`query_only`，仅无 `-wal/-shm` 时 immutable 回退；不创建/归档/清理/加锁/写 sidecar；写操作返回 `workspace_read_only`；可写 worker 行为不变）。
  - 既有缓存/快路径保持：页 LRU 16、阅读文本层 LRU 12、图片 LRU 48/128 MiB（解码并发 4、lease/pin、800 ms retired grace）、矢量页缓存 3 页（500 ms grace）、缩略图 32 项真 LRU、历史 100 步/48 MiB、静态 Picture key 排除 DocumentMeta 元数据、`diffPage` 快速比较与 `SaveBatch` 最小批次。
- **PDF/EPUB**：MuPDF 按内容识别并导入为固定页书籍；≤128 MiB 未加密 PDF 以按需 SVG 矢量显示，超过阈值、加密（含 owner-only）或 EPUB 使用 PNG 页面；普通文档/笔记页正文可编辑；书籍源页结构与正文/textContent/背景只读，可直接批注（手写/高亮/文本/图片/附件/形状），可插入笔记页编辑正文与背景。**结构化阅读 API（目录/实时文本层/书内搜索/链接）仅适用于未加密矢量 PDF 且源 ≤128 MiB**；EPUB/加密/大源返回明确不可用原因（不尝试密码），无 OCR/扫描文本/批注搜索、无跨页匹配。
- **导出**：`.meowo` 一致快照、当前页 PNG、压平 PDF（源页矢量 + 笔迹/荧光笔/形状折线矢量 + 文本/图片/附件约 300 DPI 透明叠加；源页可见注释/表单外观压平、文字转轮廓）。桌面/Android 使用临时目标/SAF 流式复制与取消清理；Android `--verify-only` 校验 arm64-only 与精确 `.so` 集合。
- **数据安全**：流式资产读写、元素级增量事务保存、严格 schema/字段/路径/UTF-8 校验（含 `textContent` ≤256 KiB 与更严格 `book_json`）、标题 500 字节按码点截断、命令级撤销（最多 100 步 / 48 MiB）、保存失败保留待保存批次并阻止离开、第二实例只读与只读目录 immutable 回退、崩溃一致原子发布（no-replace/普通文件覆盖/拒绝目录/符号链接）、Android 进程级引擎复用、SAF 流式文件桥；**Alpha.12 仍为 schema v2，无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind**；形状为普通 stroke、样式/背景用既有字段；`reading.*`/`bookmarks.*` 仅存 workspace settings，不在 `.meowo` 快照。
- **本地化/无障碍（Alpha.12 增补）**：新增 en/zh ARB 键（形状、样式、多选/排列、页面背景等；键与消息参数一致，生成 l10n 仅由 `flutter gen-l10n` 产生）；新增按钮/菜单/对话框均提供 Tooltip + Semantics（label/enabled/selected/toggled），禁用项仍显示，360 px/200% 与横屏滚动适配；不增加 Reader chrome 图标，只读 LayersPanel 无菜单；既有唯一 tooltip/key 回归保留。

完整边界、协议与已知限制见 [docs/agent/README.md](docs/agent/README.md) 与 [docs/agent/architecture.md](docs/agent/architecture.md)、[format.md](docs/agent/format.md)、[protocol.md](docs/agent/protocol.md)、[ux.md](docs/agent/ux.md)。

---

## 仓库结构

```text
apps/meowo/                     Flutter 应用（Android + Linux）
  lib/
    main.dart                   启动与资料库打开
    app/                        应用外壳、主题、WorkspaceController（Alpha.12 异步目录）、PopScope 生命周期
    core/                       FFI 绑定、错误、强类型模型（含 reader_models/reading_preferences；Alpha.12 SelectionAlign/PageSummary.background）
    data/                       仓库层（Alpha.12 extractAssetAsync/listDocumentsAsync/listFoldersAsync）、增量 SaveBatch、导出模型
    features/library/           资料库界面与导入流程（SAF 流式缓存、文件夹继承、阅读进度/Recently opened、加载/刷新保留）
    features/editor/            编辑器控制器、画布、绘制、导出任务、面板、reader_ui/reader_sheets、Alpha.12 形状/样式/背景对话框
    l10n/                       ARB（zh/en）、error_text、count_text 与生成代码（generated 不手改）
    platform/                   Android SAF / 文件桥接（pick/open/copy/delete/附件）
    ui/                         主题令牌、文本字节限制、错误反馈、通用对话框
  android/                      Kotlin MainActivity/MeowoApplication 文件桥与进程级引擎
  test/                         Flutter 单元/集成/Widget 测试（23 个文件 278 用例，含 study_geometry/study_controller/study_ui）
packages/meowo_core/native/     C++23 核心
  include/meowo_core.h          稳定 C ABI（6 个函数，JSON 命令）
  src/common/                   错误、SQLite RAII/只读回退、严格字段/UTF-8/原子发布
  src/workspace.*               工作区锁/只读/三态探测/归档/文件夹/回收站/设置（分页）/搜索/排序（含 Alpha.12 worker 只读回退）
  src/document_store.*          规范化 schema v2、严格校验、批次事务、快照
  src/asset_store.*             流式 BLOB 写入/提取、512 MiB 上限、事务引用保护
  src/book_ops.cpp              PDF/EPUB/Markdown 导入、SVG 渲染、统一 PDF 导出、阅读器只读 op 编排
  src/mupdf_import.cpp          MuPDF 页面 PNG/文本、元数据、SVG
  src/mupdf_export.cpp          MuPDF PDF writer、注释/表单压平、矢量笔迹、取消
  src/mupdf_reader.*            阅读器 outline/结构化文本/链接/搜索只读提取
  tests/                        GTest 86 用例/8 套件（Workspace 21 含 Alpha.12 +3），CTest wrapper 1/1；基准、大 PDF 压力工具
scripts/                        构建、验证、Android 静态校验、基准、压力、MuPDF 引导
docs/agent/                     架构/格式/协议/UX/测试、计划、交付/审计报告、HANDOFF/决策
dist/                           Alpha.12 打包产物与 SHA256SUMS（旧 Alpha.10/Alpha.11 二进制已移除；见 dist/README.md）
```

---

## 数据与兼容性

- 资料库：`workspace.sqlite` schema v2；文档：`documents/<id>.meowo` 单文件 SQLite schema v2；均校验全部表列/主键与严格 JSON 元数据。Alpha.11/Alpha.12 均不改变 schema。
- 大 PDF 导入/提取不整文件进内存；单资产上限 512 MiB；源拒绝目录/FIFO/设备（源符号链接按目标校验），输出/提取目标拒绝目录/符号链接/特殊文件；覆盖导出不损坏已有目标。Alpha.12 的 `extractAssetAsync` 复用同一原生流式实现与错误语义（目标目录/符号链接 `file_write_failed`、BLOB 不一致 `asset_corrupt` 保留旧目标并清理临时文件、父目录按需创建）。
- 单文档 `paged` 1–500 页（500 页上限不适用于 `book`）；`infinite` 恰好 1 页；每页 1–5 层；页面尺寸 ≤20000 pt；`book` 源页顺序/结构/正文/背景不可变、可在源页批注元素（含形状）；book 笔记页可编辑正文与背景。
- Alpha.12 新功能的数据表示：形状 = 普通 `stroke` 元素折线（箭头 retraced、矩形/椭圆闭合首尾同点，无新 kind）；文本/正文样式 = 既有元素/正文 JSON 的 `fontSize/lineHeight/color/align/opacity` 字段；页面背景 = 既有 `pages.background`；`additiveSelection` 为纯 UI 状态不落盘；无新 schema 字段/迁移/缓存/sidecar。
- **不兼容旧 Alpha 工作区**：检测到旧/损坏工作区时自动归档 `workspace.sqlite*`（含 journal）、`documents/`、`.import/` 到 `legacy-archive-<时间戳>/`（失败回滚）并新建资料库，启动后提示归档路径；归档保留旧数据但新应用不会列出。
- 搜索：资料库搜索使用缓存每文档搜索文本，包含导入 PDF/EPUB 提取文本（≤256 KiB/页）与正文/文本元素/附件名；**书内搜索**按需通过原生 MuPDF 对未加密矢量 PDF 提取文本搜索（不落盘索引，最多 200 匹配，无 OCR/批注/注释搜索/跨页匹配）。资料库目录刷新由异步 worker 执行，结果语义与同步 API 一致。
- 阅读状态：`reading.<docId>`（≤128 B）与 `bookmarks.<docId>`（≤40 条/≤4096 B）存于 workspace `settings`，不包含在 `.meowo` 快照中；只读不写；purge 后 best-effort 清理，trash/restore 保留；损坏值宽容处理。

详细 schema 与不变量见 [docs/agent/format.md](docs/agent/format.md)，协议与 worker 语义见 [docs/agent/protocol.md](docs/agent/protocol.md)。

---

## 验证与已知限制

**Alpha.12 最终验证（2026-12-20，Linux x64 本机）**

- `scripts/verify.sh --bench` **exit 0**：Android bridge 静态校验（`python3 scripts/check_android_bridge.py`）与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper **1/1** 通过；直接 GTest **86/86 tests、8 suites**（Workspace 21/DocumentStore 7/AssetStore 6/BookImport 11/BookExport 11/MupdfImport 3/MupdfExport 7/BookReader 20）；`flutter gen-l10n` 成功；`flutter analyze` **No issues found**；Flutter **278/278 All tests passed（23 个测试文件）**（含新增 `study_geometry_test`、`study_controller_test`、`study_ui_test`）。
- **Release 基准（Release，Linux x64）**：`add_64mib_asset_ms` 131.469532、`create_500_pages_ms` 21.229504、`extract_64mib_asset_ms` 26.465166、`load_20k_strokes_ms` 179.040113、`load_empty_page_in_500_doc_ms` 0.271363、`open_500_page_doc_ms` 2.806433、`save_20k_strokes_ms` 498.5224、`save_single_element_avg_ms` 5.96517038、`rss_after_500_pages_mib` 12.01171875、`rss_after_20k_strokes_mib` / `peak_rss_mib` 144.5546875。
- **Release 压力（`scripts/stress_large_pdf.sh` exit 0）**：120 MiB 矢量 PDF（125,830,077 B）导入 432.669085 ms、SVG 渲染 229.51688 ms、get_page 0.342246 ms、导出 221.438897 ms、输出 3,754 B / 2 页 / `vector=svg` / `vector_pages=2` / fallback 0 / `svg_bytes=7895`、峰值 RSS 14.1796875 MiB；329 MiB PDF（344,982,461 B）导入 1102.388142 ms、SVG 0、get_page 0.240273 ms、导出 7.5389 ms、输出 12,697 B / 2 页 / `vector=raster` / `large_source_raster` / `fallback_pages=2` / `vector_pages=0` / `vector_page_available=false`、峰值 RSS 14.296875 MiB。
- **发布产物（`dist/`，本地构建，未 push/未发布）**：
  - Linux：`dist/meowo-1.0.0-alpha.12-linux-x64.tar.gz`，**41,932,542 B**，SHA256 **`e57f6a360d91812a811831e79217071fcf90f20d1073e57aeb953e16e8e75303`**；顶层 `meowo-1.0.0-alpha.12-linux-x64/bundle/meowo`；解压后 8 秒冒烟 `timeout 8s bundle/meowo` 退出 124（正常超时）无崩溃，仅 Impeller OpenGLESSDF 与无害 GTK 光标主题提示；非完整人工交互验收。
  - Android：`dist/meowo-1.0.0-alpha.12-android-arm64.apk`，**32,342,950 B**，SHA256 **`91b71264c9be102b4cdf055e3da271fc0aef7436a18d8d0dd4a34144cc3883b3`**；包名 `app.meowo`，versionCode `12` / versionName `1.0.0-alpha.12`，minSdk 31 / targetSdk 36 / compileSdk 36，仅 `arm64-v8a`；`libapp.so` 8,061,832 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,650,072 B（区别于 Alpha.11 的 11,649,320 B）；Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`；`scripts/build_android_apk.sh --verify-only` 通过（仅静态校验；debug 签名内部测试）。
  - 旧 Alpha.11 tar/apk 已移除；`dist/SHA256SUMS` 已更新且 `sha256sum -c` 通过；`dist/README.md` 已重写为 Alpha.12。历史 Alpha.11/Alpha.10 验证与产物记录仅作历史参考，见 [Alpha.11 报告](docs/agent/reports/2026-12-19-alpha11-reading-studio.md) 等。
- **验证范围与未验证项**：**Alpha.12 未在 Android 模拟器或真实 Android 设备运行**；真实 Android arm64 设备未验证（无设备）；`dist/` arm64 APK 仅构建 + 静态校验，未安装运行；Linux 仅 8 秒冒烟（exit 124，非完整交互验收）；Alpha.11 x86_64 审计模拟器 E2E（[testing.md](docs/agent/testing.md) §5.4）仅为历史，不覆盖 Alpha.12 新功能；Alpha.10/Alpha.11 模拟器复测未执行项仍属历史。不 push、不发布。

**已知限制（Alpha.12）**

- **验证/产物**：真实 Android 设备未验证（无设备）；Alpha.12 未在模拟器运行；Linux 未做完整人工交互验收；`dist/` arm64 APK 仅构建+静态校验，debug 签名内部测试不能用于商店；不 push、不发布。
- **阅读工作台**：结构化目录/实时文本层/选择/书内搜索/链接仅未加密矢量 PDF 且源 ≤128 MiB（`vector=="svg"`、`book_source` 0<size≤128 MiB）；EPUB、加密（含 owner-only）、>128 MiB PDF 走 PNG 并返回不可用 `reason`/`vector_unavailable`（不尝试密码）；**无 OCR/扫描图文本层**、无批注/注释搜索、无跨页匹配；外部链接仅显示/复制不自动打开；Page Text 仅显示导入时存储的 `text_content`（可能为空，非 OCR/实时文本层）。
- **形状/样式/多选/背景**：形状是普通折线 `StrokeElement`，无填充、无端点/手柄/顶点编辑、无虚线/阴影，箭头靠 retraced 折线；画布最小拖拽长度随缩放自适应且切页按页面身份取消；文本样式控制器字号 clamp `4..200`、UI 滑杆 `8..72`，行高 `1..3`、透明度 `0..1`（UI 百分比滑杆 20 档）；正文样式不支持 book 源页与 infinite（`body_no_book_source`）；book 源页背景不可改（`book_source_immutable`），仅笔记页可改；additive 套索是并集（只有点选切换成员），对齐需 ≥2、分布需 ≥3、z-order 仅在所属图层内，不支持跨页多选/编组；无完整键盘/屏幕阅读器审计。
- **数据/兼容**：`.meowo` 与 workspace 仍 schema v2，无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind；`reading.*`/`bookmarks.*` 只存 workspace settings，不在 `.meowo` 快照；只读不写；purge best-effort 清理、trash/restore 保留；损坏设置宽容处理；旧 Alpha 工作区仅自动归档不迁移；无 Windows 工程。
- **异步/缓存/性能**：`extractAssetAsync` 复用只读 `extract_asset` worker（只读工作区允许；同步 `extractAsset` 仍保留在主线）；`openAsset`/`openAttachment` 每次创建唯一 `meowo-open/<docId>/<uuid>/<safeName>` 且尚无自动清理策略；缩略图按页失效仅 dispose 全清；原生 `asset_corrupt` 提取正/负路径在原生 GTest 覆盖（保留已有目标、清理临时文件），Dart `extractAssetAsync` 集成测试覆盖缺失/目录/符号链接目标/只读提取，未单独构造损坏 BLOB；只读 worker 回退在只读目录/文件且存在 `-wal/-shm` 旁文件时仍受只读打开限制（可能 `workspace_unavailable`，绝不丢 WAL 帧）；`extract_asset` 同步 API 仍在主线程；widget 测试用 `SyncCatalogRepository` 同步目录读取，生产异步目录路径由 repository/workspace 测试覆盖。
- **其他**：Markdown 预览为 `flutter_markdown` 基础渲染；高亮 source-over 仅在 Alpha.10 模拟器历史复测、真机未复测；基础掌拒仅活动笔/鼠标忽略 touch；核心部分警告/回退原因仍为历史兼容字符串（已映射已知模式）；无覆盖率/fuzz/独立安全审计；未包含完整 AGPL-3.0 文本与最终依赖许可证包。详见 [docs/agent/README.md](docs/agent/README.md)、[HANDOFF.md](docs/agent/HANDOFF.md) 与 [Alpha.12 报告](docs/agent/reports/2026-12-20-alpha12-study-pro.md)。

---

## 许可证

项目采用 **GNU AGPL v3.0 或更高版本**（因为链接 AGPL 的 MuPDF）；正式发布前需补全完整许可证文本与依赖清单。详见 [LICENSE](LICENSE) 与 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)。
