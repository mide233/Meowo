# Meowo 喵记

本地优先的手写笔记、文档与 PDF/EPUB 阅读批注应用。  
Flutter（Material 3 UI）+ C++23 核心 + SQLite + MuPDF，支持 Android（手机 + 平板，`arm64-v8a`，Android 12+）、Linux x64 与 Windows x64（跨平台原生 `platform_fs` + Windows Ink）。

当前版本：**Flagship Evolution（Sprints 1–35，分支 `feat/flagship-evolution`；基线 Alpha.24，文档与工作区 Schema v3，向后兼容只读 v2 `.meowo`）**。在 Alpha.19–Alpha.24 基础上持续演进交付：
- **旗舰墨水与精密绘图（Pro Ink Studio 2.0）**：变宽丝带墨水引擎 + 钢笔/毛笔速度收尖、**GoodNotes 级涂抹擦除（Scribble-to-Erase）**与**荧光笔自动拉直**（统一覆盖主画布、放大书写窗与连续滚动 PDF/EPUB）、O(1) 增量 GPU 墨水缓存、学习胶带（`BrushKind.tape`）+ 3 模式 WYSIWYG 贝塞尔/丝带 PDF 导出、8 种矢量流程图/几何形状（含双向箭头/圆角矩形/菱形/等边三角形）、套索浮窗 1 键笔迹改色改粗细、120Hz 激光笔、磁吸对齐参考线 & 45° 角度 HUD、触感虚拟直尺（mm/cm 刻度与边锁绘图）、矢量印章库（内置 + 自定义）。
- **知识图谱、双向深链、Liquid Study Board 与导图演示工作室**：只读本地知识图谱与 1 跳局部星图、全编辑器 `[[Wiki-Link]]` 自动补全、画布圆角双链胶囊 + `rename_document` 原子重构、页码/区域深链（`[[Title#pN]]` / `[[Title#pN@l,t,r,b]]`）+ 玻璃态速览卡 + 1.8s 原位图表高亮回跳、阅读文本与 PDF/EPUB 2.5× 框选图表一键固定到学习白板、Book-to-Mindmap 一键零重叠导图合成与增量同步、交互式导图工作室 2.0（`−`/`+N` 折叠、`Tab`/`Enter` 建枝、一键重排）、**导图主动回忆演示工作室**（O(1) 聚光灯 + 100% 不透明费曼遮罩 + 一键生成 FSRS-5 测验卡）、空间画布引擎 2.0（7 色语义底色卡片、通用 `Ctrl+F` 搜索、实时交互 `SpatialMinimap`、120Hz 视口裁剪）。
- **次世代 FSRS-5 记忆复习与统一行动知识中心**：原生 C++23 19 权重 **FSRS-5 记忆引擎** + O(1) SQLite 牌组留存诊断、零新增依赖流式抗 ZIP-bomb 原子发布 **Anki `.apkg` 导入/导出**、学习胶带直生**图像遮挡记忆卡**、原生交互式**完形填空引擎**（`{{c1::answer::hint}}` + `Ctrl+Shift+C` + 多序数拆卡 + 2D LaTeX/双链）、120Hz 原位草稿板 + 5000 卡浏览器 + 考前冲刺、纯 Dart 2D LaTeX 盒式渲染 + 统一 STEM 5 分类公式栏、画布原位 Markdown 编辑、自适应双页阅读与阅读速度 ETA、**统一行动知识引擎**（Todo + IM 便签 + 跨笔记/白板/便签 `- [ ]` 双向同步「来自笔记」视图 + 今日学习驾驶舱）、**全端闪电命令面板 2.0**（顶栏 1 键 `⚡` + `Ctrl+K` 模糊跳查 `>` 命令/`#` 目录/`?` 记忆卡/`@` 待办）、番茄计时器、纯矢量 0 KB 笔记本封面工作室。
- **离线语音笔记与学术知识回响闭环（Sprints 32–35）**：零新增依赖 Android 原生 **Audio Notes 1.0**（AAC-LC `.m4a` 流式分块存储 + 实时声波 + 0.75×–2.0× 倍速 + 笔迹/卡片时间戳同步 + 回放渐进点亮与点笔秒跳）、**Academic Citation Studio**（APA 7/MLA 9/IEEE/Chicago/BibTeX + Obsidian YAML/Callout 导出 + 移动端伴随白板速览）、**离线知识回响与全局 `#标签` 工作室**（今日回响 + 跨库摘录收割 + 一键 FSRS-5 建卡）、以及**学习与阅读洞察工作室**（三环今日目标 + 12 周交互热力图 + 在读书籍进度 ETA + 1 键 Markdown 周报）。
- **本地存储健康与整库备份（`.meowo-vault`）**：只读事务型 SQLite 健康检查与存储占用统计、异步 WAL 压缩优化、零外部依赖 CRC32 校验流式整库备份与非破坏性原子恢复（恢复前自动归档当前资料库）。

> Flagship Evolution Sprints 1–35 最终验证（2026-12-22）：`scripts/verify.sh --bench` **exit 0**（Android bridge 含 `AudioNoteBridge` 静态校验通过、C++23 Linux & Android `arm64-v8a` 零警告、GTest **159/159**、`flutter analyze` **No issues found**、Flutter **737/737**；`open_500_page_doc_ms` **3.94 ms**、`load_20k_strokes_packed_ms` **76.10 ms**、`rss_after_500_pages_mib` **12.37 MiB**）、Android `arm64-v8a` Release APK **37.1 MB**（`< 50 MB`），Pixel 3 XL（Android 15）真机冷启动 **497–697 ms** 且全套新特性实拍与 Logcat 零异常。详见 [Sprints 1–13 交付报告](docs/agent/reports/2026-12-22-flagship-evolution-sprints-1-13.md)、[Sprints 14–20 交付报告](docs/agent/reports/2026-12-22-flagship-evolution-sprints-14-20.md)、[Sprints 21–27 交付报告](docs/agent/reports/2026-12-22-flagship-evolution-sprints-21-27.md)、[Sprints 28–31 交付报告](docs/agent/reports/2026-12-22-flagship-evolution-sprints-28-31.md)、[Sprints 32–35 交付报告](docs/agent/reports/2026-12-22-flagship-evolution-sprints-32-35.md) 与 D-058 / D-059 / D-060 / D-061 / D-062。

<details><summary>历史版本摘要（Alpha.19–Alpha.22）</summary>

当前版本：**1.0.0-alpha.22**（`1.0.0-alpha.22+22`，核心 `1.0.0-alpha.22`，文档 Schema **v3**，向后兼容只读 v2 `.meowo`；分支 `dev-agent`）。Alpha.19–Alpha.22 已按 [总体架构路线图](docs/agent/plans/2026-12-20-alpha19-plus-master-roadmap.md)（D-054/D-055）全量落地：
- **Alpha.19（旗舰手写引擎 + 平板 AVD）**：多笔型（圆珠笔/钢笔/毛笔/虚线）+ One-Euro 防抖平滑 + `BrushState` 状态切片 + 笔迹旋转/套索改色/改粗细/转图形 + GoodNotes 式局部放大书写窗 + 单路径/虚线 PDF 导出 + Devcontainer Android 15 2560×1600 Pixel Tablet AVD 验收基建。
- **Alpha.20（Schema v3 + 阅读与 PDF/EPUB 突破）**：Schema v2 → v3 原子无损在线自动迁移（只读 v2 零写入）+ 二进制 `"MPT1"` 紧凑笔迹点 BLOB + 坐标原点不变的 `margin_insets` 页面留白（支持 PDF 源页）+ 保留可选中文本层的 PDF 导出 + 零拷贝 SQLite BLOB 重排 EPUB 引擎（字号/4 种护眼主题）+ 连续滚动直接批注/橡皮/触控笔自动墨水/缩放。
- **Alpha.21（分屏对照 + 学术排版与模板）**：左右分屏对照（可拖拽分割线、自动创建康奈尔伴随笔记本、跨屏一键摘录）+ 纯 Dart 零依赖 LaTeX 数学公式（`$...$`/`$$...$$`）+ 网格边框 GFM 表格 + 4 套矢量纸张模板（康奈尔/清单/五线谱/等轴网格）。
- **Alpha.22（三端矩阵与 Windows Ink）**：跨平台原生 `platform_fs.h/.cpp`（POSIX/Win32 文件锁/独占写/原子发布统一封装）+ `MEOWO_API` DLL 导出 + Windows MSVC CMake / `scripts/build_windows.ps1` + Flutter Windows x64 Runner + Windows Ink / S-Pen 悬停笔尖预览 + 分屏局部宽度 `LayoutBuilder` 图层自适应。

> Alpha.22 最终验证（2026-12-21）：`scripts/verify.sh --bench` **exit 0**（Android bridge 静态校验、C++23 零警告、CTest **1/1**、GTest **132/132**、`flutter gen-l10n`、`flutter analyze` **No issues found**、Flutter **547/547**；Release 基准 `load_20k_strokes_ms` **169.45 ms**、`save_single_element_avg_ms` **4.77 ms**、峰值 RSS **139.07 MiB**）；`scripts/stress_large_pdf.sh` exit 0（120 MiB SVG 187.37 ms / 16.39 MiB 峰值 RSS）；产物均 `< 50 MB`（Android arm64 APK **33.1 MB**、Linux x64 **42.1 MB**；Linux 8s 冒烟 `exit 124` 无崩溃）；Pixel 3 XL 真机已实测 Alpha.19/Alpha.20（含既有 v2 PDF 自动升级 v3 + 右留白 + 滚动批注），2560×1600 Pixel Tablet AVD 已实测 Alpha.19/Alpha.22（等轴网格 + 一键分屏康奈尔伴随笔记本 + 双屏独立手写）；Windows x64 尚未在真实 Windows 主机编译运行。详见 [Alpha.19–Alpha.22 交付报告](docs/agent/reports/2026-12-21-alpha19-to-alpha22-delivery.md)。

</details>

<details><summary>历史版本摘要（Alpha.18）</summary>

Alpha.18（`1.0.0-alpha.18+18`）：**原生核心修复与零拷贝流化**（修复 `fz_document_writer` SVG 渲染内存泄漏、零拷贝 `sqlite3_blob_read` MuPDF `fz_stream` 消除最高 128 MiB 临时文件提取、修复单实例只读工作区打开与 purge 部分失败目录一致性、保存/加载/导出/搜索热路径优化与零编译警告，提交 `ab543c7`）、**生命周期与 Android SAF 桥加固**（同步 `flushSync()` 防丢编辑、`MeowoApplication` 承接后台清理与 24h picked-cache 清理、修复移动端 `LayersPanel` 冻结与阅读模式快捷键隔离、彻底修复 Alpha.17 真机两条观察：200% 竖屏双标签零裁切与正文自定义色块 a11y 命名，提交 `102d09c`）、**模块化重构与 120Hz 零 `setState` 实时墨水**（`_CanvasLiveInk` 解耦重绘、共享 `reader_overlays.dart`、拆分大面板/弹窗/滚动视图，提交 `8c053a4`）、**专业笔迹引擎与无摩擦阅读**（单路径贝塞尔消除荧光笔接头结珠、解析交点切割 + 防穿隧扫描胶囊橡皮 + 实时橡皮环 + 仅擦除荧光笔 + 三档尺寸、Draw-and-Hold QuickShape、`invertedStylus`/120 ms 掌压抢占/双指撤销/三指重做/双击缩放、移动模式长按 PDF 文本一键高亮与摘录、目录即时筛选、导航返回栈 `返回 X`、进度条水平拖拽速览、笔迹 4 枚单点快速选色圆点、Markdown 快捷格式条；新增 11 个中英同步 ARB 键，提交 `ebbc912`）。详见 [Alpha.18 报告](docs/agent/reports/2026-12-20-alpha18-audit-refactor-upgrade.md)。

</details>

历史版本（Alpha.17）：**1.0.0-alpha.17**（`1.0.0-alpha.17+17`，核心 `1.0.0-alpha.17`；分支 `dev-agent`，已合并 `feat/alpha11-reading-studio`，基线 Alpha.16 `f1f1f4c`）。Alpha.17 已交付并验证：**书内搜索闭环**（搜索结果面板活动行自动滚动；阅读器持久搜索命中条 `ReaderSearchMatchBar` 状态/上一处/下一处/清除与已存文本信息图标 + SnackBar 边距适配；分页画布 `revealPagePoint` 按活动命中 ≥2× 居中缩放且不重录静态 Picture）、**书签“复制为 Markdown”**（文档页序、跳过孤儿、重复保留首次、Markdown 转义/换行规范化、成功/失败内联状态与编辑/删除后重置）、**只读 Markdown 笔记导出 `export_markdown`**（原生加性只读 op，加入只读白名单但不在 Dart `_workerWriteOps`；严格请求/目标安全/独占临时文件+原子发布；确定性 Markdown v1 仅投影标题、书籍元数据、每页可见正文/文本框/标注计数与带可见标注的书籍源页已存文本；Dart worker/仓库/控制器/顶部与阅读器菜单/保存流程接入）。**schema v2 与既有设置严格不变**（无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/文档字段/设置键），**无新增 C ABI 函数/错误码/worker 方法**，原生仅新增只读 op `export_markdown` 并升级核心版本 `1.0.0-alpha.17`，新增 ARB 仅 2 键 `copyBookmarksMarkdown`、`exportMarkdown`。Alpha.16 的资料库搜索片段/PDF 页码标签/导出范围、Alpha.15 的滚动单页文本选择/搜索定位/`meowo-open` 与 Android staged 有界 7 天清理/文本框适应、Alpha.14 富 Markdown 共享绘制与连续滚动、Alpha.13 已存文本搜索回退/笔刷预设与最近颜色/异步附件、Alpha.12 形状/样式/多选/背景/异步资产与目录、Alpha.11 阅读工作台均作为历史交付保留并回归。
本地代码提交：`998e4b7`（core：`feat(core): add read-only Markdown notes export and bump core to Alpha.17`，7 文件 +1,797/-3，新建 `markdown_export.h/.cpp` 与 `tests/markdown_export_test.cpp`）、`eac1240`（app：`feat(app): complete Alpha.17 search follow-through and Markdown export`，23 文件 +2,754/-51，新建 `bookmarks_markdown.dart`/`bookmarks_markdown_test.dart`/`export_markdown_test.dart`/`export_markdown_menu_test.dart`）；docs/release 为随后分支 HEAD 本地提交，**不 push、不发布**。`dist/` 已覆盖为 Alpha.17 产物（旧 Alpha.16 二进制已移除，`dist/SHA256SUMS` 已更新且 `sha256sum -c` 通过，`dist/README.md` 由 main 重写为 Alpha.17；二进制被 `.gitignore` 忽略，发布提交只跟踪 `dist/README.md` 与 `dist/SHA256SUMS`）。

> 最终验证（2026-12-20，Linux x64 本机）：`scripts/verify.sh --bench` **exit 0**（日志 `/tmp/opencode/alpha17-verify.log`）——Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **123/123（9 套件）**（Workspace 26/DocumentStore 7/AssetStore 6/BookImport 11/BookExport 11/MupdfImport 3/MupdfExport 7/BookReader 37/**MarkdownExport 15**）；`flutter gen-l10n` 成功；`flutter analyze` **No issues found**；Flutter **513/513 tests passed（31 个测试文件）**（新增 `bookmarks_markdown_test.dart`/`export_markdown_test.dart`/`export_markdown_menu_test.dart`，扩展 `export_scope_test.dart`/`l10n_test.dart`/`reader_controller_test.dart`/`reader_ui_test.dart`）。Release 基准与压力测试已跑完并记录在 [testing.md](docs/agent/testing.md) §2 与 [Alpha.17 报告](docs/agent/reports/2026-12-20-alpha17-search-followthrough.md)；Linux 8 秒冒烟 `exit 124` 正常超时无崩溃。**Alpha.17 已在 Google Pixel 3 XL（Android 15 / API 35，arm64-v8a）真实设备安装 `dist/` 的 arm64 APK 并完成两轮真机 E2E 验证及后续补验**（第一轮核心：搜索闭环/持久搜索条/分页定位/连续滚动选择/书签复制/`export_markdown` 与 Android SQLite JSON1 运行期/富 Markdown/笔迹矩形形状撤销重做与冷启动持久化/附件 FileProvider/1 页 PDF 导出/历史资料库片段；第二轮 exhaustive：内部/外部链接与安全复制弹窗、书签编辑/移除/空态、6-chip PDF 导出范围 UI 与 Current 页导出、PNG/.meowo 导出、页面导航器跳转/过滤/插入笔记页/背景/复制/删除确认/笔记页拖拽重排、矩形/荧光笔/颜色预设/最近颜色/压感曲线设置对话框/橡皮擦除与撤销、文本框与正文插入/样式/适应文本框、200% 字体+横屏/竖屏人工回归；后续补验：受控 2 页 `/PageLabels` PDF 自定义页码标签 `i`→`Ch.5`、资料库 Recently opened 3 文档排序与默认最近修改恢复、收藏 `alpha17-labels-test` 后 Favorites 过滤 `收藏 · 1 个文档`、新建 `DeviceFolder` 并移动文档/回收站移入与恢复（folder chip 0→1、Trash `回收站 · 1 个文档` 与空态、All 3 文档）、设置 English/Dark 即时切换并恢复跟随系统中文界面；证据见 [真机验证报告](docs/agent/reports/2026-12-20-alpha17-real-device-verification.md)）；**x86_64 Android 模拟器未运行 Alpha.17**（Alpha.11 模拟器 E2E 仅历史）；其它品牌/OEM/Android 版本（含 Android 16/API 36）**未验证**；Android 端 7 天清理 Kotlin 仍仅静态校验 + Dart 侧测试、未运行期验证；`dist/` arm64 APK 为 Android Debug 签名（内部测试用，不能用于商店），真机验证后仍安装并留存测试数据；Linux 仅 8 秒冒烟，非完整人工交互验收。Alpha.16 历史为 GTest 108/108（8 套件）、Flutter 486/486（28 文件）；Alpha.15 历史为 97/97、442/442（27 文件）；Alpha.14 历史为 393/393、26 文件；Alpha.13 为 309/309、24 文件；Alpha.12 为 278/278、23 文件；Alpha.11 为 218/218、实际 20 文件；历史记录不覆盖 Alpha.17。仍保留的未验证项与两条次要观察（200% 竖屏资料库双标签最右关闭按钮轻微裁切、正文样式自定义色块 a11y 命名）见 [真机验证报告](docs/agent/reports/2026-12-20-alpha17-real-device-verification.md) §2.1/§4。详情与交接见 [docs/agent/HANDOFF.md](docs/agent/HANDOFF.md) 与 [Alpha.17 报告](docs/agent/reports/2026-12-20-alpha17-search-followthrough.md)。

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

### 开发容器（可选）

仓库提供 `.devcontainer/`（Ubuntu 24.04，uid/gid 1000）：zsh + Oh My Zsh（`af-magic` 主题与常用插件，历史持久化在 `.devcontainer/.zsh_history`）、Flutter 3.47.7 / Dart 3.13.5、GCC 14 / CMake / Ninja / SQLite3 / GTest、Java 21 + Android SDK（平台 35/36、build-tools 36.0.0）/ NDK 28.2.13676358、MuPDF 1.26.3（Linux 与 Android arm64 静态库）、Node 24.21.0 + OpenCode 2.6.4。宿主机 Docker 可用时在仓库根目录：

```bash
bash .devcontainer/scripts/generate-local-override.sh
bash .devcontainer/scripts/probe-host-tools.sh
docker compose -f .devcontainer/docker-compose.yml \
  -f .devcontainer/.generated/docker-compose.local.override.yml build
docker compose -f .devcontainer/docker-compose.yml \
  -f .devcontainer/.generated/docker-compose.local.override.yml up -d
docker compose -f .devcontainer/docker-compose.yml \
  -f .devcontainer/.generated/docker-compose.local.override.yml \
  exec meowo-develop zsh
```

VS Code Dev Containers 会自动运行 `initializeCommand` 与 `postCreateCommand`。挂载、首次容器初始化、Android `local.properties` 生成与限制见 [.devcontainer/README.md](.devcontainer/README.md) 和 [开发容器环境报告](docs/agent/reports/2026-12-20-devcontainer-environment.md)。

### 前置依赖

- Flutter 3.47 / Dart 3.13（默认使用 `.tools/flutter`，也可设置 `FLUTTER=/path/to/flutter`）
- CMake ≥ 3.25、Ninja、C++23 编译器、pkg-config、`python3`（Android 文件桥静态校验）
- SQLite3 开发库（含 JSON1；Linux 已验证，Pixel 3 XL Android 15 真机运行期已验证，其它 Android 版本未验证）、GoogleTest；Linux 打包需 `readelf`（可选 `ldd`）
- MuPDF 1.26.3 静态库（Linux 与 Android arm64；`MEOWO_MUPDF_ROOT` / `MEOWO_MUPDF_CACHE_DIR` / `MEOWO_MUPDF_ARCHIVE` / 可选 `MEOWO_MUPDF_SHA256`）
- Android：SDK（`ANDROID_HOME` 或 `apps/meowo/android/local.properties`）、NDK `28.2.13676358`、JDK 17+（`JAVA_HOME` 或 PATH 中的 `java`）；APK 校验需 `aapt`、`unzip`
- Dart 包：`markdown ^7.3.1`（Alpha.14 新增直接依赖，锁定 7.3.1，发布包内解析；离线构建需预置 pub cache）；Alpha.17 无新依赖
- 构建脚本不再硬编码个人目录；缺少工具时会给出明确错误；`verify.sh` 只接受 `--bench`

### 运行

```bash
# Linux：解压 dist/meowo-1.0.0-alpha.17-linux-x64.tar.gz 后运行 bundle/meowo
./apps/meowo/build/linux/x64/release/bundle/meowo

# 可选：用独立资料库目录做冒烟测试
MEOWO_LIBRARY=/tmp/meowo-demo ./apps/meowo/build/linux/x64/release/bundle/meowo

# Android：连接设备后安装 dist/meowo-1.0.0-alpha.17-android-arm64.apk（debug 签名，内部测试用）
adb install -r apps/meowo/build/app/outputs/flutter-apk/app-release.apk
```

---

## 功能概览

- **资料库**：响应式卡片网格（200% 字体/横屏可滚动）、搜索（标题/正文/附件/书籍提取文本；Alpha.16 历史搜索片段：`includeSnippets` 仅基于 catalog `search_text`、字面 ASCII 大小写折叠、每文档最多 1 条、≤160 Unicode 标量/≤640 字节、卡片 `document-snippet-<id>` 高亮、严格解析、陈旧/错误/非激活隐藏、只读可用）、收藏、排序（修改/最近打开/创建/标题）、文件夹（最多三级，新建自动进入当前文件夹）、回收站与清空、多选批量操作、导入进度、单复数文案、设置（中/英文/浅/深/跟随系统）；书籍卡片显示作者与有效阅读进度（`Page X of Y` + 进度条，损坏/缺失隐藏；Alpha.16 历史自定义页码标签仅在阅读器显示，资料库卡片保持数字）。异步目录（Alpha.12 引入，Alpha.13–Alpha.17 保留）：`listDocumentsAsync`/`listFoldersAsync` 在只读 worker isolate 中执行既有 `list_documents`/`list_folders`（只读工作区允许，同步 API 保留）；latest-wins generation 防陈旧，docs+folders 原子应用；加载期间保留旧卡片，失败保留旧卡片并显示错误、后续刷新可恢复；打开 tab 的较新元数据不被旧快照覆盖。
- **编辑器**：
  - **书内搜索闭环与书签复制（Alpha.17 新增，Dart/UI）**：见下文“阅读工作台”。
  - **富 Markdown 渲染（Alpha.14 历史交付，展示层；schema/原始 Markdown 不变）**：`features/editor/markdown_text.dart`（纯 Dart/ui/painting）经 `package:markdown` GFM AST 渲染，`page_painter.dart` 的 `paintTextBlock` 委托共享 `paintMarkdownText`/`measureMarkdownText`/`MarkdownTextPainter`，画布静态 Picture、缩略图、当前页 PNG、无限区域 PNG、PDF 300 DPI 叠加层一致；`plainTextFromMarkdown` 仍导出且旧纯文本行为/性能断言保留。支持段落/空行与单换行、ATX/Setext 标题 h1–h6、粗体/斜体/粗斜体/删除线、行内代码与围栏/缩进代码块、有序/无序/嵌套列表、静态任务、引用缩进与竖线、水平线、下划线链接（不可点击）、图片仅 alt 文本（绝不访问 URL/网络/资产）、表格按行扁平 ` | `、原始 HTML/转义/未知按字面、footnote definitions 按字面；所有装饰/底色只从有效文字颜色 alpha 派生、绝不用不透明白底；保留裁剪/透明度/对齐/几何/溢出圆点；文本样式对话框共享富测量/裁剪预览（key `text-style-preview`）；Markdown 对话框预览 `softLineBreak: true`（有意差异）。纯文本段落走旧布局等价快速路径；保护上限 100,000 UTF-16 单元、嵌套 24、块 6000、span 8192、预解析守卫、解析缓存 LRU 24、纯段落 O(n)；超限/异常回退 `plainTextFromMarkdown` 单 TextPainter，不改原始 Markdown。**明确不做**：WYSIWYG 编辑、可点击链接/任务勾选、Markdown 内嵌图片/资产/网络、语法高亮、LaTeX、表格网格列、PDF 矢量/可选中文字层、自动适配文本框（Alpha.15 仅显式 `fitTextBox`）、旋转文字。
  - **连续垂直滚动阅读（Alpha.14 引入，Alpha.15 扩展；历史交付，保留）**：`core/reading_preferences.dart` `ReaderLayout { paged, scroll }`、`readerLayoutSettingKey='reader.layout'`、宽容解码/规范编码；全局工作区 settings，不在 `.meowo` 快照、不加入 purge 清理、只读不写、写失败吞掉；默认 `paged`。更多菜单 `reader-layout-toggle`（仅书籍；en `Continuous scroll`/`Paged view`，zh `连续滚动`/`分页阅读`）；进入滚动前必须 `flush()` 成功且无未保存变更；切回分页/Annotate/Select Text/T/系统返回/页面相关操作前提交滚动锚点。`reader_scroll_view.dart`：`ReaderScrollMetrics` fit-width 布局（最大内容宽 920、边距 16、页间隙 20、上下预留 80、25% 阅读线、二分查找、有限守卫）；自定义 metrics sliver 只构建视口附近 tiles；每页 `RepaintBoundary` + 静态 `ui.Picture` 缓存、PNG 先显示后升级 SVG、错误占位 + 显式 Retry；live overlay 仅绘搜索高亮/链接/当前命中/Alpha.15 文本选择；内部链接原位跳转、外部链接安全弹窗；锚点去抖 120 ms、窗口 60 ms；隐藏 chrome `ExcludeFocus`/`ExcludeSemantics`/`IgnorePointer`；键盘方向键滚动、PageUp/PageDown/Space/Shift+Space 翻页、Ctrl+F/Esc 保持、缩放 ±/0 被忽略；**Alpha.15 滚动内单页文本选择/搜索定位**：`setTool` 仅允许 hand/textSelect，`Select Text`/`T` 保持滚动；共享 `reader_text_selection.dart` 扁平 glyph 命中与分页共用；`ReaderPageTile` 仅 page box 捕获指针，支持点词/拖拽/反向/多行/手柄/取消；非锚点可见页异步预检命中后 pin 为当前页（失败回滚恢复锚点同步）；选择仅 `_ReaderOverlayPainter` live 绘制不入静态/导出；真实滚动/间隙/滚轮/程序跳转/resize/工具/布局/模式/页面结构/控制器替换/dispose 清选择；只读零写入；活动搜索命中按首个有效 quad 中心定位 25% 阅读线（空/非法 quads 回退页顶），同活动匹配重选经 `searchNavigationGeneration` 重新定位；**跨页选择与手柄自动滚动明确延后**。
  - **持久搜索条与分页命中定位（Alpha.17 新增）**：`ReaderSearchMatchBar`（`reader_ui.dart`，key `reader-search-bar`）在书籍阅读模式下与底栏同处 chrome 可见性包装、位于文本选择条之后；状态文案复用既有本地化（位置/计数/加载/错误/无结果）；`reader-search-prev`/`reader-search-next`（loading/error/无匹配禁用）与 `reader-search-clear`（始终可用）44 px；打开搜索面板时隐藏；已存文本回退仅显示信息图标 `reader-search-text-only`（Tooltip 排除语义 + 单一显式 Semantics）且步进成功显示既有 SnackBar；SnackBar 底边距按底部栈实测高度/文本缩放提升避免遮挡；保存失败走既有保存失败提示/通用错误；清除清空搜索并请求焦点，不写设置/不导航；只读零写入。分页 `CanvasViewState` 新增 `kPagedSearchRevealMinZoom=2.0`/`revealPagePoint`，观察 `searchNavigationGeneration` 并在 post-frame 复核后对书籍 `readerMode`+分页+源页有效 quad 点缩放 ≥2× 居中 clamp，仅更新 zoom/scale/offset/fit 标记并发布、绝不重建静态 Picture；无效/空 quads（含已存文本）、笔记页、滚动模式、非阅读模式、清除/失败导航不改视口；保留既有 ≥2× 缩放副作用（重置 fit 前边缘点击/滑动翻页不可用）；滚动定位不变。`BookSearchSheet` 结果区改为有界 `SingleChildScrollView`+`Column`（≤200 匹配），每行稳定 `GlobalKey`，打开有效活动索引/活动变化/`searchNavigationGeneration` 变化后 `ensureVisible(alignment: 0.5, duration: zero)`，新结果无活动匹配回顶部，无关通知/手动滚动不干扰，保存失败内联错误保持。
  - **笔刷预设与最近颜色（Alpha.13 历史交付，保留）**：`BrushPreset { fine, standard, bold, highlighter }`（1.5/2.5/5.0 pt 墨色、14.0 pt 高亮黄；`penBrushPresets`/`highlighterBrushPresets`）在颜色对话框按工具显示；应用预设只更新当前笔/荧光笔槽位的颜色与线宽，不切换工具、不改压力曲线/历史/保存状态/选择、不写最近颜色。`core/editor_preferences.dart`（由 `models.dart` 导出）：`editor.recentColors` 存工作区全局 settings，紧凑 JSON v1 `{"v":1,"colors":["#rrggbb",...]}`，最多 8 个不透明颜色、≤256 UTF-8 字节；损坏宽容解码为空、去重保留首次；编码拒绝超 8/非不透明/重复/超限。`EditorController.recentColors` 不可变快照；初始化 best-effort；`setActiveColor` 记录且仅非只读持久化并吞掉错误；颜色对话框预设按钮 key `brush-preset-{fine,standard,bold,highlighter}`、最近颜色 `recent-color-<hex>`、原色板 `color-swatch-<hex>` 保留，48 px/Wrap，360×800@200% 可滚动。
  - **异步附件（Alpha.13 历史交付，保留）**：`listAssetsAsync` 经只读 `list_assets` worker（不在 `_workerWriteOps`）；`deleteAssetAsync` 经 `delete_asset` worker 且该 op 在 `_workerWriteOps`，只读前置 `workspace_read_only`；同步 API 保留。顶层严格解析（畸形 `bad_core`）。`AttachmentsSheet` 状态/generation/mounted/disposed/busy/opening 守卫；加载/错误/重试保留旧行；`save_failed` 阻止读取陈旧元数据；删除确认后复核+flush+异步删除+本地移除/reload，竞态错误本地化；`openAsset`/`openAttachment` 唯一临时目录 `meowo-open/<docId>/<uuid>/<safeName>` 由 Alpha.15 有界 7 天清理回收（见下）。
  - **形状工具（Alpha.12 历史交付，保留）**：直线/箭头/矩形/椭圆以普通 `StrokeElement` 折线保存（`ShapeKind` + `shapePolyline`，无新 kind/schema）；使用笔颜色与笔宽；live 预览不入静态/导出；最小拖拽长度 `max(2.0, 4.0/scale)` 且切页按页面身份取消；只读/锁定/隐藏层拒绝；无填充/端点/手柄/顶点编辑。
  - **文本与正文样式（Alpha.12 历史交付，保留）**：`updateTextElementStyle`/`updateBodyStyle` 更新既有字号/行高/颜色/对齐/透明度并保留 Markdown；字号 clamp `4..200`（UI `8..72`）、行高 `1..3`、透明度 `0..1`（UI 20 档）；损坏几何修复 `40×24` 限界；正文样式不支持 book 源页/infinite（`body_no_book_source`）；单次历史。**Alpha.15 文本框显式适应**：`fitTextElementToContent(id)` 共享 `measureMarkdownText`，`h=max(24, ceil(height))` clamp，保留 x/y/w/Markdown/样式，单次历史 `'text'`；选择栏单选 `TextElement` 显示 `selection-fit-text`（tooltip `fitTextBox`，44×44，只读禁用）；`updateTextElementStyle` 不自动改高。
  - **多选/排列与页面背景（Alpha.12 历史交付，保留）**：`additiveSelection` + Shift/Ctrl/Meta additive，套索并集，全选可见未锁元素（只读允许）；对齐 6 向（≥2）、等间隙分布（≥3）、置顶/置底（仅同层内，单次历史）；`PageSummary.copyWith(background:)` + `setPageBackground`，book 源页 `book_source_immutable`，paged/infinite/book 笔记页可改；撤销/重做/保存/导出。
  - **Alpha.16 历史 PDF 导出范围**：`PdfExportScope { all, current, custom, annotated, notes, bookmarked }`、`PdfExportPageSnapshot`、`resolvePdfExportScope`；6 chips（key `pdf-export-scope-{all,current,custom,annotated,notes,bookmarked}`，零计数禁用、custom 始终可用）；0 页报错/1 页直接/>1 页选择；估算/取消/发布/覆盖/只读不变，PDF 仍静态压平无文本层。
  - **Alpha.16 历史 PDF 页码标签**：`get_book_reader_info` 的 `pageLabels`（合格未加密矢量 PDF ≤5000 页、每标签 ≤128 字节；异常/重复/不可见标签回退数字；有界 `/PageLabels` 预检）；分页/滚动底栏、tile 语义、页面导航器、书签、搜索分组、目录、编辑器页码显示；资料库卡片与数字跳转保持数字；无新 ARB 键。
  - 编辑器既有能力保留：笔/荧光笔/橡皮/选择/移动/文本选择；文本框（Markdown 源码+预览）；页面正文；图片（裁剪/旋转/翻转）；附件（引用保护/系统打开）；图层（最多 5 层）；页增删/复制、笔记页插入、页面重排（书内仅笔记页可移、源页顺序固定）；全局快捷键、方向键平移、缩放/适应页面。
- **阅读工作台（Alpha.11 引入；Alpha.12–Alpha.17 历史保留并增强）**：书籍默认进入阅读模式（隐藏 app tabs/编辑栏；轻量 chrome：返回/标题/搜索/目录/书签/更多/页面文本/页面导航/上下页与进度/Annotate）；分页模式边缘点击或键盘/滚轮翻页、pinch/Ctrl+滚轮缩放、跨页保留缩放（切换 tab/控制器重置缩放、平移/缩放 clamp）、中央点击切 chrome；文本选择工具（跨行/反向/逐词/手柄拖动/复制条/Ctrl+C 文本优先/只读可复制）；书内搜索（250 ms debounce、结果分组、200 匹配截断、取消/过期防护、无 OCR 说明）；**Alpha.13 已存文本回退**：`search_book_text` 可选 `mode`（`"vector"` 默认/省略或 `"auto"`；非法/非字符串 `bad_request`），响应/取消带 `mode`；`auto` 仅资格成立（未加密矢量 PDF、`vector=="svg"`、`book_source` 0<size≤128 MiB）走向量并保留源打开/渲染错误；否则只读扫描非笔记源页 `text_content`（`source_index` 非空且 ≥0，按 `source_index,page_index,id` 排序；NULL/非法 UTF-8 清理 + 256 KiB 截断；控制/空白折叠单空格+trim；仅 ASCII A–Z 大小写折叠；字面量 KMP 页内不重叠；≤200 命中/201 `truncated=true`；`quads: []` 无高亮/坐标；无存储文本 `vector_unavailable` 消息 `Book has no stored searchable text`；不提取源资产/不建临时文件）；Dart `BookSearchMode { vector, storedText }`、`BookSearchResult.mode`、`textOnly`、空 quads 安全；`searchBookText` 固定发送 `mode:'auto'`；面板移除早期 `readerInfo.available` 门，`textOnly` 显示内联 `book-search-text-only-notice`（`searchTextOnlyNotice`）并在导航成功时显示 SnackBar；目录/内部链接跳转、外部链接仅显示/复制不自动打开；Page Text；书签 40 条/标签 ≤40 标量 ≤120 B/整值 ≤4096 B；页面导航器 All/Notes/Annotated/Bookmarked、缩略图、拖拽重排（书内仅笔记页）、删除确认、插入笔记页位置与背景；续读位置/书签存 workspace settings；**Alpha.17 新增**：持久搜索条/搜索面板自动滚动/分页命中缩放定位/书签复制为 Markdown（见上）；**导出菜单**新增 `exportMarkdown` 入口（编辑器顶栏导出菜单与阅读器 More 菜单）。
- **即时手感 / 性能（Alpha.12 引入，Alpha.13–Alpha.17 保留）**：
  - **Alpha.15 `meowo-open` 有界自动清理（Dart + Android）**：`platform/open_temp_cleanup.dart`（7 天保留、12h 定时、resume ≥6h 节流、单次 ≤512 扫描/≤64 删除、`OpenTempRegistry`/`protectOpenTempPath`、仅真实目录/严格结构、跳过符号链接/特殊项、保留 root/doc 父目录、错误吞掉、不触碰 `meowo-assets-*`/native TempPath）；`MeowoApp`/`MeowoShell` 首帧/定时/resume、single-flight、dispose 取消；`EditorController.openAsset` 先注册保护。Android `MainActivity.kt` 在既有 `ioExecutor` 上机会式清理 `cacheDir/meowo-open/staged-<uuid>`：canonical 根校验、严格前缀正则、真实非符号链接目录 >7 天、两阶段 NIO `Files.walkFileTree` 不 FOLLOW_LINKS、有界 512/64、`openedStagedPaths` 保护、`deleteStagedDirSafely`；`check_android_bridge.py` 静态断言；**Android 清理运行期未验证**。
  - `extractAssetAsync` 经只读 `extract_asset` worker（同步 API 保留）；`AssetImageCache` 在 limiter 槽内异步提取，保持 disposed/stale/lease/retire/dispose 清理；`openAsset`/`openAttachment` 唯一临时目录 + 7 天清理。
  - 缩略图按受影响页 id 精确失效（增删页失效对应 ID，重排不失效），仅 dispose 全清；`PageThumbnailCache` 32 项真 LRU + generation/epoch。
  - 原生 worker 只读回退（`readOnly=true`、`query_only`、仅无 `-wal/-shm` 时 immutable；不创建/归档/清理/加锁/写 sidecar；写操作 `workspace_read_only`；可写 worker 不变）。
  - 既有缓存：页 LRU 16、阅读文本层 LRU 12、图片 LRU 48/128 MiB（解码并发 4、lease/pin、800 ms retired grace）、分页矢量缓存总 3（500 ms grace）、滚动独立 `BookVectorCache(maxEntries: 6)` active≤5、历史 100 步/48 MiB、静态 Picture key 排除 DocumentMeta 元数据、富 Markdown 解析 LRU 24。
- **PDF/EPUB**：MuPDF 按内容识别并导入为固定页书籍；≤128 MiB 未加密 PDF 为按需 SVG 矢量，超过阈值、加密（含 owner-only）或 EPUB 使用 PNG 页面；普通文档/笔记页正文可编辑；书籍源页结构与正文/textContent/背景只读，可直接批注（手写/高亮/文本/图片/附件/形状），可插入笔记页编辑正文与背景。**富 Markdown（Alpha.14 历史）** 为展示层，原始 Markdown/schema/源文字转轮廓无文本层不变。**结构化阅读 API（目录/实时文本层/链接）仅适用于未加密矢量 PDF 且源 ≤128 MiB**；无 OCR；**Alpha.16 历史页码标签**仅阅读 UI 显示、不持久化；**书内搜索**矢量合格走 MuPDF 文本层（quads 高亮），非矢量/不合格在存在存储文本时走已存文本回退（无 quads/高亮）；**Alpha.16 历史资料库搜索片段**仅 catalog `search_text` 派生响应字段。
- **导出**：`.meowo` 一致快照、当前页 PNG、压平 PDF（源页矢量 + 笔迹/高亮/形状折线矢量 + 文本/图片/附件约 300 DPI 透明叠加；源页可见注释/表单外观压平、文字转轮廓；富 Markdown 叠加排布；Alpha.16 历史导出范围/计数；PDF 仍静态无文本层）、**Alpha.17 只读 Markdown 笔记导出**（顶部导出菜单/阅读器 More 菜单 `exportMarkdown`；保存前 flush，系统保存位置，覆盖确认，`_runExport` busy 防重入，worker 执行 `export_markdown`，完成后原子发布；建议文件名 `<sanitized title>-notes.md`，MIME `text/markdown`；成功 SnackBar 复用 `exportMeowoSuccess(userVisiblePath)`；仅保存笔记/可见文本与书籍源页存储文本，不含笔迹/图片/附件/书签/进度/设置，无 OCR/MuPDF/实时文本提取，固定英文结构标题，无进度/取消 UI；只读工作区可导出且零资料库写入；损坏 `body_json`/`page_index` 拒绝导出；依赖 SQLite JSON1）。桌面/Android 使用临时目标/SAF 流式复制与取消清理；Android `--verify-only` 校验 arm64-only 与精确 `.so` 集合。
- **数据安全**：流式资产读写、元素级增量事务保存、严格 schema/字段/路径/UTF-8 校验（含 `textContent` ≤256 KiB 与更严格 `book_json`）、标题 500 字节按码点截断、命令级撤销（最多 100 步 / 48 MiB）、保存失败保留待保存批次并阻止离开、第二实例只读与只读目录 immutable 回退、崩溃一致原子发布（no-replace/普通文件覆盖/拒绝目录/符号链接/FIFO）、Android 进程级引擎复用、SAF 流式文件桥；**Alpha.17 仍为 schema v2，无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/设置键**；原生只新增只读 op `export_markdown`；输出 Markdown 目标先写独占临时文件（`O_CREAT|O_EXCL|O_NOFOLLOW`）并由 `publish_temp_file` 原子发布，仅创建成功后武装清理，旧目标失败时保留；`reading.*`/`bookmarks.*`/`editor.recentColors`/`reader.layout` 仅存 workspace settings，不在 `.meowo` 快照；`meowo-open` 清理只动 OS 临时目录。
- **本地化/无障碍**：Alpha.17 新增 2 个 en/zh 同步 ARB 键：`copyBookmarksMarkdown`（`Copy as Markdown`/`复制为 Markdown`）、`exportMarkdown`（`Export notes as Markdown`/`导出 Markdown 笔记`），其余复用既有键（`searchMatchPosition`/`searchMatchCountText`/`searchLoading`/`searchNoResults`/`previousMatch`/`nextMatch`/`searchClear`/`searchTextOnlyNotice`/`copied`/`copyFailed`/`exportMeowoSuccess` 等）；Alpha.16 历史 4 键 `searchMatchContext`/`exportAnnotatedPages`/`exportNotePages`/`exportBookmarkedPages`、Alpha.15 历史 `fitTextBox`、Alpha.14 历史 `readerLayoutScroll`/`readerLayoutPaged`、Alpha.13 历史 `brushPresets` 等与 `searchTextOnlyNotice` 保留；键与消息参数一致，生成 l10n 仅由 `flutter gen-l10n` 产生。Alpha.17 搜索条已存文本图标提供单一显式 Semantics 并排除 Tooltip 重复朗读；搜索条/按钮 44 px 目标、状态文本 maxLines 2 省略；书签复制失败内联 `copyFailed`；360×800@200% 与横屏回归；隐藏 chrome 仍焦点/语义/指针排除。

完整边界、协议与已知限制见 [docs/agent/README.md](docs/agent/README.md) 与 [docs/agent/architecture.md](docs/agent/architecture.md)、[format.md](docs/agent/format.md)、[protocol.md](docs/agent/protocol.md)、[ux.md](docs/agent/ux.md)。

---

## 仓库结构

```text
apps/meowo/                     Flutter 应用（Android + Linux）
  lib/
    main.dart                   启动与资料库打开
    app/                        应用外壳、主题、WorkspaceController（Alpha.17 exportMarkdown 转发；Alpha.12 异步目录；Alpha.16 snippets 历史）、PopScope 生命周期
    core/                       FFI 绑定、错误、强类型模型（含 reader_models/reading_preferences；Alpha.16 历史 DocumentSearchSnippet/snippets、BookReaderInfo.pageLabels；Alpha.14 ReaderLayout/reader.layout；Alpha.13 editor_preferences、BookSearchMode）
    data/                       仓库层（Alpha.17 exportMarkdown worker + 严格响应解析、export_models notesMarkdownFileName；Alpha.16 历史 includeSnippets/PdfExportScope；Alpha.13/12 异步资产/目录）、增量 SaveBatch
    features/library/           资料库界面与导入流程（Alpha.16 历史搜索片段卡片；SAF 流式缓存、文件夹继承、阅读进度/Recently opened、加载/刷新保留）
    features/editor/            编辑器控制器、画布（Alpha.17 分页搜索命中定位）、导出任务、面板、reader_ui/reader_sheets（Alpha.17 持久搜索条/搜索自动滚动/书签复制 Markdown）、Alpha.17 bookmarks_markdown、Alpha.16 历史 reader_page_labels/pdf_export_scope、Alpha.15 历史 reader_text_selection/fit、Alpha.14 历史 markdown_text/reader_scroll_view、Alpha.13 历史 brush_presets/颜色对话框/AttachmentsSheet 守卫、Alpha.12 形状/样式/背景对话框
    l10n/                       ARB（zh/en，Alpha.17 新增 2 键）、error_text、count_text 与生成代码（generated 不手改）
    platform/                   Android SAF / 文件桥接（pick/open/copy/delete/附件）、Alpha.15 open_temp_cleanup（meowo-open 7 天有界清理）
    ui/                         主题令牌、文本字节限制、错误反馈、通用对话框
  android/                      Kotlin MainActivity（Alpha.15 staged-* 有界 7 天清理）/MeowoApplication 文件桥与进程级引擎
  test/                         Flutter 单元/集成/Widget 测试（31 个文件 513 用例；Alpha.17 新增 bookmarks_markdown_test/export_markdown_test/export_markdown_menu_test 并扩展 export_scope/l10n/reader_controller/reader_ui）
packages/meowo_core/native/     C++23 核心
  include/meowo_core.h          稳定 C ABI（6 个函数，JSON 命令）
  src/common/                   错误、SQLite RAII/只读回退、严格字段/UTF-8/原子发布
  src/workspace.*               工作区锁/只读/三态探测/归档/文件夹/回收站/设置（分页）/搜索（Alpha.16 历史 includeSnippets）/排序/Alpha.17 export_markdown 入口与发布（worker 只读回退）
  src/document_store.*          规范化 schema v2、严格校验、批次事务、快照
  src/asset_store.*             流式 BLOB 写入/提取、512 MiB 上限、事务引用保护
  src/markdown_export.*         Alpha.17 只读 Markdown 笔记导出（单次读事务、投影可见文本/计数、严格 body_json/page_index、独占临时文件流式写）
  src/book_ops.cpp              PDF/EPUB/Markdown 导入、SVG 渲染、统一 PDF 导出、阅读器只读 op 编排（Alpha.16 历史 pageLabels 输出）与 Alpha.13 已存文本搜索回退
  src/mupdf_import.cpp          MuPDF 页面 PNG/文本、元数据、SVG
  src/mupdf_export.cpp          MuPDF PDF writer、注释/表单压平、矢量笔迹、取消
  src/mupdf_reader.*            阅读器 outline/结构化文本/链接/搜索只读提取（Alpha.16 历史 PDF 页码标签与有界 /PageLabels 预检）
  tests/                        GTest 123 用例/9 套件（Alpha.17 新增 MarkdownExport 15；Workspace 26/BookReader 37；CTest wrapper 1/1）；基准、大 PDF 压力工具
scripts/                        构建、验证、Android 静态校验（含 staged 清理断言）、基准、压力、MuPDF 引导
.devcontainer/                  Ubuntu 24.04 开发容器（Dockerfile、compose、zsh/Oh My Zsh、宿主机挂载与工具版本对齐脚本）
docs/agent/                     架构/格式/协议/UX/测试、计划、交付/审计报告、HANDOFF/决策
dist/                           Alpha.17 打包产物与 SHA256SUMS（旧 Alpha.16 二进制已移除；见 dist/README.md）
```

---

## 数据与兼容性

- 资料库：`workspace.sqlite` schema v2；文档：`documents/<id>.meowo` 单文件 SQLite schema v2；均校验全部表列/主键与严格 JSON 元数据。Alpha.11–Alpha.17 均不改变 schema。
- 大 PDF 导入/提取不整文件进内存；单资产上限 512 MiB；源拒绝目录/FIFO/设备（源符号链接按目标校验），输出/提取目标拒绝目录/符号链接/特殊文件；覆盖导出不损坏已有目标。`extractAssetAsync` 复用同一原生流式实现与错误语义（目标目录/符号链接 `file_write_failed`、BLOB 不一致 `asset_corrupt` 保留旧目标并清理临时文件、父目录按需创建）；`listAssetsAsync` 复用 `list_assets`（只读允许），`deleteAssetAsync` 复用 `delete_asset` 并做只读前置拦截与引用保护。Alpha.14/Alpha.15 无原生功能变更；Alpha.16 历史为原生加性只读响应/请求字段（`pageLabels`/`includeSnippets`）；**Alpha.17 为原生加性只读 op `export_markdown`（白名单允许、非 Dart 写 op）+ 核心版本 `1.0.0-alpha.17`，无新错误码/表/索引/设置键**。`export_markdown` 输出不写回文档/资料库，目标 Markdown 文件写入沿用原子发布规则（`overwrite=false` 不覆盖、仅覆盖普通文件、目录/符号链接/FIFO 拒绝且不触碰、失败保留旧目标）。
- 单文档 `paged` 1–500 页（500 页上限不适用于 `book`）；`infinite` 恰好 1 页；每页 1–5 层；页面尺寸 ≤20000 pt；`book` 源页顺序/结构/正文/背景不可变、可在源页批注元素（含形状）；book 笔记页可编辑正文与背景。
- 新功能的数据表示：形状 = 普通 `stroke` 元素折线；文本/正文样式 = 既有元素/正文 JSON 的 `fontSize/lineHeight/color/align/opacity`；页面背景 = 既有 `pages.background`；`additiveSelection` 为纯 UI 状态不落盘；Alpha.14 富 Markdown 与连续滚动、Alpha.15 滚动文本选择/搜索定位/文本框显式适应/临时目录清理、Alpha.16 资料库片段/PDF 页码标签/导出范围、Alpha.17 搜索自动滚动/持久搜索条/分页定位/书签复制/Markdown 导出均不新增文档字段/元素 kind/表/列/索引/FTS/迁移/持久缓存/sidecar/设置键；原始 Markdown 字符串保持原样，`reader.layout` 仅工作区全局设置。
- 工作区全局持久设置：`editor.recentColors`（紧凑 JSON v1，最多 8 个不透明颜色/≤256 字节，不进入 `.meowo` 快照、不加入 purge 清理）、`reader.layout`（`paged` 或 `scroll`，不进入 `.meowo` 快照、不加入 purge 清理）；均只读不写、损坏宽容回退、设置失败吞掉不影响操作。Alpha.17 未新增设置键。
- **不兼容旧 Alpha 工作区**：检测到旧/损坏工作区时自动归档 `workspace.sqlite*`（含 journal）、`documents/`、`.import/` 到 `legacy-archive-<时间戳>/`（失败回滚）并新建资料库，启动后提示归档路径；归档保留旧数据但新应用不会列出。
- 搜索：资料库搜索使用缓存每文档搜索文本（含导入提取文本与正文/文本元素/附件名；Alpha.16 历史可选 `includeSnippets` 仅基于既有 catalog `search_text`，不打开页 DB、不建临时文件/索引）；书内搜索按需 MuPDF 文本层（不落盘索引、≤200 匹配、无 OCR/批注/注释/跨页）或已存文本回退（只读扫描源页 `text_content`、无临时文件/新表/索引、仅 ASCII 折叠/页内字面、无 quads/高亮）；Alpha.17 复用既有搜索结果，不改变搜索协议/匹配语义；`get_book_reader_info` 的 `pageLabels`（Alpha.16 历史）不持久化。
- 阅读状态：`reading.<docId>`（≤128 B）与 `bookmarks.<docId>`（≤40 条/≤4096 B）存于 workspace `settings`，不包含在 `.meowo` 快照中；只读不写；purge 后 best-effort 清理，trash/restore 保留；`editor.recentColors` 与 `reader.layout` 为工作区全局设置（非按文档），只读不写，设置写失败被吞掉，不参与 purge 清理；Alpha.16/17 未新增设置键；页码标签/搜索片段/导出范围/书签复制/搜索条状态均不持久化。
- Markdown 导出（Alpha.17）输出为独立用户 `.md` 文件（不进入资料库/文档 schema）：确定性 v1；标题净化单行（fallback `Untitled`）；书籍可选 `> Author`/`> Original title`/`> Source: PDF|EPUB · N page(s)`；按 `page_index` 连续升序（要求 SQLite 整数 0..N-1）输出非空页 `## Page N`（书籍附 ` (Source)`/` (Note)`）；正文原始 Markdown；可见层文本框按 `(y,x,id)` 排序、隐藏层排除、锁定可见层包含、纯空白跳过但计数；`Annotations:` 仅可见计数 >0；书籍源页仅存在可见标注且存储文本非空白时输出 `Source text:` + 自适应反引号围栏（≤256 KiB UTF-8 边界截断）；空文档仅标题头；不包含书签/阅读进度/设置/笔迹/图片/附件；无 OCR/MuPDF/实时文本提取。

详细 schema 与不变量见 [docs/agent/format.md](docs/agent/format.md)，协议与 worker 语义见 [docs/agent/protocol.md](docs/agent/protocol.md)。

---

## 验证与已知限制

**Alpha.17 最终验证（2026-12-20，Linux x64 本机）**

- `scripts/verify.sh --bench` **exit 0**（日志 `/tmp/opencode/alpha17-verify.log`）：Android bridge 静态校验（`python3 scripts/check_android_bridge.py`）与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper **1/1** 通过；直接 GTest **123/123 tests、9 suites**（Workspace 26/DocumentStore 7/AssetStore 6/BookImport 11/BookExport 11/MupdfImport 3/MupdfExport 7/BookReader 37/MarkdownExport 15；Alpha.17 新增 `MarkdownExport` 15 用例）；`flutter gen-l10n` 成功（新增 2 键）；`flutter analyze` **No issues found**；Flutter **513/513 All tests passed（31 个测试文件）**（新增 `bookmarks_markdown_test.dart`/`export_markdown_test.dart`/`export_markdown_menu_test.dart`，扩展 `export_scope_test.dart`/`l10n_test.dart`/`reader_controller_test.dart`/`reader_ui_test.dart`）。
- **Release 基准（Release，Linux x64）**：`add_64mib_asset_ms` 133.476665、`create_500_pages_ms` 21.004229、`extract_64mib_asset_ms` 25.693109、`load_20k_strokes_ms` 182.169905、`load_empty_page_in_500_doc_ms` 0.299733、`open_500_page_doc_ms` 2.967069、`save_20k_strokes_ms` 508.745772、`save_single_element_avg_ms` 6.0493615200000015、`rss_after_500_pages_mib` 12.08984375、`rss_after_20k_strokes_mib`/`peak_rss_mib` 144.72265625 MiB（峰值含 20k 笔迹 JSON 夹具）。
- **Release 压力（`scripts/stress_large_pdf.sh` exit 0，日志 `/tmp/opencode/alpha17-stress.log`）**：120 MiB 矢量 PDF（`source_bytes` 125,830,077 B）导入 476.145671 ms、SVG 225.186724 ms、`get_page` 0.261628 ms、导出 220.151507 ms、输出 3,754 B / 2 页 / `vector=svg` / `vector_pages=2` / fallback 0 / `svg_bytes=7,895` / 峰值 RSS 14.55859375 MiB；329 MiB PDF（`source_bytes` 344,982,461 B）导入 1298.008133 ms、SVG 0、`get_page` 0.246529 ms、导出 7.599019 ms、输出 12,697 B / 2 页 / `vector=raster` / `vector_fallback_reason=large_source_raster` / `fallback_pages=2` / `vector_pages=0` / 峰值 RSS 14.66796875 MiB。
- **发布产物（`dist/`，本地构建，未 push/未发布；二进制被 `.gitignore` 忽略，发布提交只跟踪 `dist/README.md` 与 `dist/SHA256SUMS`）**：
  - Linux：`dist/meowo-1.0.0-alpha.17-linux-x64.tar.gz`，**42,144,264 B**，SHA256 **`5a24719c8fa5cbce742605e8e81917eeaa78605a0ef83d0f350ca9b37335fd1d`**；顶层 `meowo-1.0.0-alpha.17-linux-x64/bundle/meowo`；解压到 `/tmp/opencode/meowo-alpha17-smoke` 后 8 秒冒烟 `timeout 8s bundle/meowo` 退出 124（正常超时）无崩溃，日志 `/tmp/opencode/meowo-alpha17-smoke.log` 仅 Impeller OpenGLESSDF 与 GTK cursor theme 提示；非完整人工交互验收。构建日志 `/tmp/opencode/alpha17-build-linux.log`。
  - Android：`dist/meowo-1.0.0-alpha.17-android-arm64.apk`，**32,734,702 B**，SHA256 **`a6e62026ed3beae86d2f5a3dcf5c97b6acb25cc19a2c4b54b785183df7723fdc`**；包名 `app.meowo`，versionCode `17` / versionName `1.0.0-alpha.17`，minSdk 31 / targetSdk 36 / compileSdk 36，仅 `arm64-v8a`；`libapp.so` 8,389,512 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,714,056 B；Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`、SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`、MD5 `85c9628a7275923d0f30d6a55b812e63`；`scripts/build_android_apk.sh --verify-only` 通过（仅静态校验；debug 签名内部测试）。构建日志 `/tmp/opencode/alpha17-build-android.log`。
  - 旧 Alpha.16 二进制已移除；`dist/SHA256SUMS` 已更新且 `sha256sum -c` 通过；`dist/README.md` 由 main 重写为 Alpha.17。历史 Alpha.16（GTest 108/108/8 套件、Flutter 486/486/28 文件、Linux 42,099,227 B SHA256 `22918bbde80f63f51481e24d8d96cb21e011652ec06075e11288c5ae563b8f32`、Android 32,694,042 B SHA256 `f2a4b72ba435274d87fe05715aa35c5914ce13a5b4c3100d5e190054f7404df3`）、Alpha.15 及更早版本记录仅历史，见 [Alpha.16 报告](docs/agent/reports/2026-12-21-alpha16-library-labels-export.md)、[Alpha.15 报告](docs/agent/reports/2026-12-20-alpha15-scroll-polish.md) 等，不覆盖 Alpha.17。
  - **验证范围与未验证项**：**Alpha.17 已在 Google Pixel 3 XL（Android 15 / API 35，arm64-v8a）真实设备安装精确 `dist/` APK 并完成两轮（核心 + exhaustive）真机 E2E 验证**（详见 [真机验证报告](docs/agent/reports/2026-12-20-alpha17-real-device-verification.md)）；第二轮已覆盖内部/外部链接与安全复制弹窗、书签编辑/移除/空态、6-chip PDF 范围对话框（All/Current 可用，零计数 annotated/notes/bookmarked 禁用；提交 Current page 得 18,818 B PDF）、PNG 导出（10,826 B）、`.meowo` 快照导出（98,304 B，SQLite v2）、页面导航器数字跳转/过滤/插入笔记页/背景改点阵/复制/删除确认/拖拽重排、矩形/高亮/红笔/笔刷预设/最近颜色/压感曲线设置对话框/橡皮擦除与撤销、文本框与页面正文插入/样式/适应文本框、200% 字体+横屏/竖屏人工回归；补验受控 2 页 PDF 自定义页码标签（底栏 `i`→`Ch.5`，仅受控 fixture）、资料库 Recently opened 3 文档排序（顺序 `alpha17-labels-test`、`alpha17-device-test`、`device-notes`）及默认最近修改恢复、收藏 `alpha17-labels-test` 后 Favorites `收藏 · 1 个文档`（截图 79）、新建 `DeviceFolder`/移动文档（folder chip 1 文档，移入回收站时保留 0、恢复后 1）、回收站移入确认/过滤 `回收站 · 1 个文档`/恢复空态 `回收站是空的` 与 All 3 文档、设置 English/Dark 即时切换（截图 80）后恢复跟随系统中文；**x86_64 Android 模拟器未运行 Alpha.17**；其它品牌/OEM/Android 版本（含 Android 16/API 36）未验证；仍未在真机验证：云盘/其它 SAF provider、系统其它 viewer/分享、PDF 重复名报告/取消路径、多页 custom/annotated/notes/bookmarked 子集提交、PDF 自定义页码标签非受控/畸形边界（仅自动测试）、书签复制失败路径、滚动选择反向/多行/手柄、附件未引用删除/竞态、压感主动笔/主动笔悬停/完整掌拒、资料库其它排序模式（最近创建/标题 A–Z）、文件夹重命名/删除、永久删除/清空回收站 purge、设置重启持久化及其它 locale/theme 组合、长时间稳定性/性能 PSS/发热；系统剪贴板原始内容未独立读回（书签复制/滚动复制/外链复制仅 UI `已复制` 反馈）；已知次要观察（未修复）：200% 竖屏资料库两文档标签时最右标签关闭按钮被右缘裁切约 8 px，正文样式颜色对话框自定义当前色块 content-desc 为 `笔迹颜色` 而非具体颜色名；Linux 仅 8 秒冒烟（exit 124，非完整交互验收）；Android 端 7 天清理仍仅静态断言 + Dart 测试、Kotlin 运行期未验证；`export_markdown` 的 SQLite JSON1 已在 Pixel 3 XL Android 15 真机运行期验证，其它 Android 版本未验证；Alpha.11 x86_64 审计模拟器 E2E（[testing.md](docs/agent/testing.md) §5.4）与 Alpha.16/Alpha.15/Alpha.14/Alpha.13/Alpha.12 历史验证（含其真机未验证记录）仅为历史，不覆盖 Alpha.17；不 push、不发布。

**已知限制（Alpha.17）**

- **验证/产物**：Alpha.17 已在 Pixel 3 XL Android 15（API 35）arm64 真机完成两轮（核心 + exhaustive）验证及后续补验（受控 PDF 自定义页码标签、Recently opened 排序、收藏/文件夹/回收站、设置语言/主题；证据本地 `/tmp/opencode/meowo-device/`，`shots/01..80.png`）；其它 Android 设备/OEM/Android 版本（含 Android 16/API 36）仍属未验证，x86_64 模拟器未运行 Alpha.17；剩余未覆盖项与次要观察见上；`dist/` arm64 APK 为 debug 签名内部测试（不能用于商店），验证后仍安装并运行于资料库 All 3 文档（`alpha17-labels-test` 恢复并位于 `DeviceFolder`，设置恢复跟随系统/中文界面）并存留测试数据（书 5 页、标签 PDF、`/sdcard/Download/` 输出，未清理；清理由负责人决定）；Linux 仅 8 秒冒烟、未做完整人工交互验收；Android 清理 Kotlin 运行期未测试；不 push、不发布。
- **只读 Markdown 笔记导出（Alpha.17）**：仅保存的笔记/可见文本与书籍源页存储文本；不导出笔迹/图片/附件/书签/阅读进度/设置；不调用 MuPDF/OCR/实时文本提取；固定英文结构标题（`#`/`>`/`##`/`Annotations:`/`Source text:`）；正文/文本框 Markdown 原文保留（仅无效 UTF-8 清理），文本框按 `(y,x,id)` 排序；隐藏层排除、锁定可见层包含、纯空白文本框跳过但仍计入标注计数；书籍源页存储文本仅在存在可见标注且非空白时附带（≤256 KiB UTF-8 边界截断、自适应反引号围栏）；空文档仅标题头；严格 `body_json`（SQL NULL 仅表示缺失，非 NULL 必须有效 JSON 对象且 `$.markdown` 文本）与连续整数 `page_index`（拒绝文本/实数/负/INT64_MAX/缺口/重复），损坏拒绝导出；依赖 SQLite JSON1；每页仅一页正文+当前页可见文本框+源文本内存；无进度/取消 UI（仅 busy 防重入 + worker，完成后原子发布）；目标安全经独占临时文件+`publish_temp_file`（缺失父目录/已存在/目录/符号链接/FIFO 安全拒绝且不触碰旧目标、失败保留旧目标）；只读可导出且零资料库写入；无书签/页码映射/进度；不改变页面来源信息。
- **搜索闭环/书签复制（Alpha.17）**：搜索面板有界（≤200 匹配），活动行 `ensureVisible` 仅在打开/活动索引/generation 变化时触发；持久搜索条仅在书籍阅读模式且搜索面板关闭时显示，面板打开时隐藏；已存文本回退仍无 quads/页内高亮（条内仅信息图标 + 成功步进 SnackBar，面板内保留原内联提示与导航 SnackBar），保存失败显示既有保存失败/通用错误；SnackBar 底边距按底部栈实测高度提升（典型与 360×800@200% 已测）；模态 sheet 内 SnackBar 位于 sheet 后方（与既有 PageTextSheet 设计一致）；分页命中定位最小 2.0× 并居中 clamp，≥2× 后沿用既有缩放约束（重置 fit 前边缘点击/滑动翻页不可用），无效/空 quads（含已存文本）、笔记页、滚动模式、非阅读模式、清除/失败导航不改视口，静态 Picture 不重录；滚动模式定位不变；清除搜索不写设置/不导航；只读零写入；书签复制仅剪贴板、无文件/设置/文档写入，空列表隐藏按钮，成功/失败状态在成功编辑标签/删除书签后重置，无批量导出/粘贴导入/自定义模板/标签排序；360×800@200% 与横屏已测；无新设置键/文档字段。
- **保留限制（Alpha.16 及更早历史交付）**：Alpha.16 资料库片段仅 catalog `search_text`（不打开页 DB、无来源定位、仅 ASCII 折叠/字面、跳过标题回显、>8 MiB 行/查询 >1024 字节无片段、每文档最多 1 条 ≤160 标量/≤640 字节、无 OCR、畸形 `bad_core`、陈旧/错误/非激活隐藏且网格高度仅 `snippetsActive` 扩展）；PDF 页码标签仅合格未加密矢量 PDF ≤5000 页/≤128 字节、异常/空/控制/超长/重复/仅不可见字符回退数字、畸形 `/PageLabels` 树跳过且不失败 reader info/outline、全默认 `[]`、资料库卡片与数字跳转保持数字、不持久化/无新设置/无新 ARB 键；PDF 导出范围仅 UI 快照选择/计数（all/current/custom/annotated/notes/bookmarked，零计数禁用、custom 始终可用、空范围既有错误、旧私有 `_PdfRangeDialog` 已移除），底层管线/取消/估算/覆盖/只读与静态压平无文本层不变、无跨文档合并。Alpha.15 滚动文本选择仅单页锚点归属、跨页选择与手柄自动滚动延后、`textSelect` 页面矩形内拖拽选择不滚动、非锚点页先预检命中并 pin、选择仅 live overlay 不入静态/导出、只读零写入；连续滚动仅书籍阅读模式 fit-width 只读呈现，无滚动内缩放/平移/双击/双页/连续编辑，活动搜索命中取首个有效 quad 中心定位 25% 阅读线、空 quads 回退页顶；`meowo-open`/Android `staged-*` 清理 best-effort 7 天（跨进程/重启竞态、外部 viewer 7 天后旧文件可能失败、失败目录保留至 7 天清理、Android Kotlin 未运行期验证）；文本框适应仅显式 `fitTextElementToContent`/`selection-fit-text`（`updateTextElementStyle` 不改高、页底可能保守修复 y）；富 Markdown 仅展示层（无 WYSIWYG/可点击链接/任务/内嵌图片/网络/高亮/LaTeX/表格网格/PDF 文字层）；阅读工作台/已存文本回退无 OCR/跨页匹配/高亮（回退 quads 空）；形状无填充/端点/手柄/顶点编辑；无 Windows 工程；无覆盖率/fuzz/独立安全审计/完整 TalkBack/键盘审计；未包含完整 AGPL-3.0 文本与最终依赖许可证包（Alpha.14 `markdown` 已是直接依赖）；`extractAssetAsync` 异步而 `extract_asset` 同步 API 保留；结构化目录/文本层/链接仅未加密矢量 PDF。
