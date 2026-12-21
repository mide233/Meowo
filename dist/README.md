# Meowo Alpha.22 构建产物（`1.0.0-alpha.22+22`）

- 版本：`1.0.0-alpha.22+22`（核心 `1.0.0-alpha.22`，文档 Schema **v3**，向后兼容读取 v2 `.meowo`）
- 日期：2026-12-21
- 分支：`dev-agent`（基线 Alpha.18 `4f6f6b7`）
- 说明：本目录只包含本地内部测试产物，不是正式发布；APK 使用 Android Debug 证书签名，不能用于商店发布。
- 二进制文件由 `.gitignore` 忽略（`dist/*.apk`、`dist/*.tar.gz`）；版本库只跟踪本说明与 `SHA256SUMS`。

## 产物与校验（均 `< 50 MB`）

| 产物 | 大小 | SHA256 |
|---|---:|---|
| `meowo-1.0.0-alpha.22-linux-x64.tar.gz` | 42,106,853 B (42.1 MB) | `f9391e77876617c4d43894139817a7e31928d4ecabd6a94e8144ed4d295ec4c6` |
| `meowo-1.0.0-alpha.22-android-arm64.apk` | 33,149,834 B (33.1 MB) | `b872beb76496b2b6999d13154878207d94fd7e5e4f0e736d3c60314ebf5061dc` |

- 旧 Alpha.18 二进制已移除；`SHA256SUMS` 已更新，`sha256sum -c SHA256SUMS` 通过。
- Linux 包顶层目录 `bundle/meowo`；8 秒 `xvfb-run` 冒烟 `exit 124`（正常超时无崩溃）。
- Android APK：`scripts/build_android_apk.sh --verify-only` 通过（`arm64-v8a`，`1.0.0-alpha.22+22`）。

## Alpha.19–Alpha.22 主要变化

- **Alpha.19**：多笔型（圆珠笔/钢笔/毛笔/虚线）+ One-Euro 防抖平滑 + `BrushState` 状态切片 + 笔迹旋转/套索改色/改粗细/转图形 + GoodNotes 式局部放大书写窗 + 单路径/虚线 PDF 矢量导出 + 容器内 Android 15 2560×1600 Pixel Tablet AVD 验收基建。
- **Alpha.20**：Schema v2 → v3 原子无损在线自动迁移（只读 v2 零写入）+ 二进制 `"MPT1"` 紧凑笔迹点 BLOB + 坐标原点不变的 `margin_insets` 页面留白（支持 PDF 源页）+ 保留可选中文本层的 PDF 导出 + 零拷贝 SQLite BLOB 重排 EPUB 引擎（字号/4 种护眼主题）+ 连续滚动直接批注/橡皮/触控笔自动墨水/缩放。
- **Alpha.21**：左右分屏对照（可拖拽分割线、自动创建康奈尔伴随笔记本、跨屏一键摘录）+ 纯 Dart 零依赖 LaTeX 数学公式（`$...$`/`$$...$$`）+ 网格边框 GFM 表格 + 4 套矢量纸张模板（康奈尔/清单/五线谱/等轴网格）。
- **Alpha.22**：跨平台原生 `platform_fs.h/.cpp`（POSIX/Win32 文件锁/独占写/原子发布统一封装）+ `MEOWO_API` DLL 导出 + Windows MSVC CMake / `scripts/build_windows.ps1` + Flutter Windows x64 Runner + Windows Ink / S-Pen 悬停笔尖预览 + 分屏局部宽度 `LayoutBuilder` 图层自适应。

详见 [Alpha.19–Alpha.22 交付与验证报告](../docs/agent/reports/2026-12-21-alpha19-to-alpha22-delivery.md)。
