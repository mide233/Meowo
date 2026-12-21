# Meowo Alpha.19–Alpha.22 交付与验证报告（`1.0.0-alpha.22+22`）

- 日期：2026-12-21
- 分支：`dev-agent`（基线 Alpha.18 `4f6f6b7`）
- 目标版本：**1.0.0-alpha.22**（`1.0.0-alpha.22+22`，原生核心 `1.0.0-alpha.22`，文档数据库 Schema **v3**（无损自动迁移并向后兼容只读 v2 `.meowo`））
- 发布状态：本地提交 + 内部测试产物（`dist/`）；**未 push、未发布**。

---

## 1. 本地提交总览（按里程碑原子划分）

| 提交 | 里程碑 | 核心内容 |
|---|---|---|
| `a01f97e` / `97e5236` | 路线图 & 架构反思 | 记录 D-053/D-054 与 Alpha.19–Alpha.22 总体路线图及 4 项架构自省对策 |
| `63598fe` / `37eee6a` / `136c0c0` | **Alpha.19** | 多笔型（圆珠笔/钢笔/毛笔/虚线）+ One-Euro 防抖平滑 + `BrushState` 状态切片 + 笔迹旋转/套索改色/改粗细/转图形 + GoodNotes 式局部放大书写窗 + 单路径/虚线 PDF 矢量导出 + 容器内 Android 15 2560×1600 Pixel Tablet AVD 基建 |
| `cf509be` / `f548c71` / `f085a4b` | **Alpha.20** | **Schema v2 → v3 原子无损在线自动迁移**（只读 v2 零写入）+ **二进制 `"MPT1"` 紧凑笔迹点 BLOB** + **坐标原点不变的 `margin_insets` 页面留白扩展**（支持 PDF 源页）+ **保留可选中文本层的 PDF 导出** + **零拷贝 SQLite BLOB 重排 EPUB 引擎（字号/护眼主题）** + **连续滚动直接批注/橡皮/触控笔自动墨水/缩放** |
| `717a0bc` / `718a707` | **Alpha.21** | **左右分屏对照（Split-Screen）**（可拖拽分割线、自动创建康奈尔伴随笔记本、跨屏一键摘录）+ **纯 Dart 零依赖 LaTeX 数学公式渲染（`$...$`/`$$...$$`）** + **网格边框 GFM 表格绘制** + **4 套矢量纸张模板（康奈尔/清单/五线谱/等轴网格）** |
| `0afd3ff` / `e04bffb` | **Alpha.22** | **跨平台原生 `platform_fs.h/.cpp`**（全部 POSIX/Win32 文件锁/独占写/原子发布收敛单模块，`MEOWO_API` DLL 导出，Windows MSVC CMake + `scripts/build_windows.ps1`）+ **Flutter Windows x64 Runner**（`apps/meowo/windows/`）+ **Windows Ink / S-Pen 悬停笔尖预览** + **分屏局部宽度 `LayoutBuilder` 自适应图层面板** |

---

## 2. 自动化门禁、性能基准与大文件压力测试（2026-12-21 实测）

- **`scripts/verify.sh --bench`**（exit 0）：
  - Android bridge 静态断言与脚本语法：PASSED
  - C++23 Debug/Release 构建：零警告（`-Wall -Wextra -Wpedantic`）
  - CTest wrapper：**1/1**；GTest：**132 / 132 用例、9 套件**（新增多笔型、Schema v2→v3 迁移与只读零改写、`"MPT1"` 二进制笔迹与留白校验、保留文本层与留白 PDF 导出、重排 EPUB 动态字号、8 模板校验等）
  - `flutter gen-l10n`：通过；`flutter analyze`：**No issues found**
  - Flutter 测试：**547 / 547 用例全部通过**（覆盖 Alpha.19/20/21/22 新特性及全量回归）
- **Release 基准**（Schema v3 二进制 `"MPT1"` 笔迹）：
  - `load_20k_strokes_ms`: **169.45 ms**（较 Alpha.18 的 200.26 ms 提速 ~15%）
  - `save_single_element_avg_ms`: **4.77 ms**（较 Alpha.18 的 5.22 ms 提速 ~9%）
  - `open_500_page_doc_ms`: **3.94 ms**；`load_empty_page_in_500_doc_ms`: **0.33 ms**
  - `create_500_pages_ms`: **40.03 ms**；`add_64mib_asset_ms`: **244.46 ms**；`extract_64mib_asset_ms`: **61.23 ms**
  - `peak_rss_mib`: **139.07 MiB**（500 页后 RSS 11.59 MiB）
- **`scripts/stress_large_pdf.sh`**（exit 0）：
  - 120 MiB 矢量 PDF（125,830,077 B）：import 642.78 ms，render_svg **187.37 ms**，export 333.64 ms，峰值 RSS **16.39 MiB**，`vector=svg`
  - 329 MiB PNG 回退 PDF（344,982,461 B）：import 1690.68 ms，export 9.99 ms，峰值 RSS **16.47 MiB**，`vector=raster`（`large_source_raster`）
- **Linux 冒烟**：8 秒 `xvfb-run` 启动 `apps/meowo/build/linux/x64/release/bundle/meowo` 返回 `exit 124`（正常超时无崩溃）。

---

## 3. 轻量化产物（均 `< 50 MB`）

| 产物 | 大小 | SHA256 |
|---|---:|---|
| `dist/meowo-1.0.0-alpha.22-android-arm64.apk` | **33,149,834 B (33.1 MB)** | `b872beb76496b2b6999d13154878207d94fd7e5e4f0e736d3c60314ebf5061dc` |
| `dist/meowo-1.0.0-alpha.22-linux-x64.tar.gz` | **42,106,853 B (42.1 MB)** | `f9391e77876617c4d43894139817a7e31928d4ecabd6a94e8144ed4d295ec4c6` |

- `scripts/build_android_apk.sh --verify-only` 与 `sha256sum -c dist/SHA256SUMS` 均通过。

---

## 4. 真机与平板 AVD 实测记录与诚实边界

1. **Google Pixel 3 XL 真机（Android 15 / API 35，arm64-v8a）**：
   - Alpha.19 实测通过（冷启动 426 ms、快速笔型面板、虚线笔迹、放大书写窗书写/自动推进/换行，logcat 零异常）。
   - Alpha.20 实测通过（冷启动 366 ms、在线打开既有 Alpha.18 Schema v2 PDF 书籍 `alpha18_test` 自动无损迁移至 Schema v3、页面留白弹窗切换「右侧笔记栏 +220pt」后原高亮/摘录零漂移、连续滚动模式直接进入滚动批注并在扩展右留白手写墨水 + 悬浮工具胶囊无遮挡，logcat 零异常）。
   - 注：服务器重启后 USB ADB 需设备端重新点按授权，故 Alpha.21/Alpha.22 尚未在 Pixel 3 XL 真机重跑（仅在 2560×1600 Pixel Tablet AVD 验证）。
2. **Devcontainer 2560×1600 Android 15 Pixel Tablet AVD（`meowo_tablet_api35`，直接运行精确 `arm64-v8a` APK）**：
   - Alpha.19 实测通过（平板侧边栏 + 停靠图层面板 + 放大书写窗 + 钢笔，logcat 零异常）。
   - Alpha.22 实测通过（新建「等轴网格」纸张 + 顶部标签栏一键「分屏对照」自动创建并打开右侧「康奈尔」伴随笔记本 + 左右双屏独立手写 + `LayoutBuilder` 分屏自动收起停靠图层释放全宽画布，logcat 零异常）。
3. **尚未实测的环境与限制（如实标注）**：
   - **Windows x64**：当前 devcontainer 为 Linux，已完成跨平台 `platform_fs.h/.cpp`、`MEOWO_API` DLL 导出、Windows CMake/PowerShell 脚本、`apps/meowo/windows/` Runner 与 Windows Ink 悬停笔尖预览，但**尚未在真实 Windows 机器上编译或运行验证**。
   - **真实主动压感笔（Surface Pen / S-Pen）**：悬停/尾端橡皮/压感曲线已在代码与单元测试中实现，尚未接真实硬件压感笔实测手感。
   - **APK 签名**：`dist/` APK 仍为 debug 签名，仅限内部测试，不可直接上架发布。
