# Meowo Alpha.24 构建产物（`1.0.0-alpha.24+24`）

- 版本：`1.0.0-alpha.24+24`（核心 `1.0.0-alpha.23`，文档 Schema **v3**，向后兼容读取 v2 `.meowo`）
- 日期：2026-12-21
- 分支：`dev-agent`（基线 Alpha.23 `0bbb0cf`）
- 说明：本目录只包含本地内部测试产物，不是正式发布；APK 使用 Android Debug 证书签名，不能用于商店发布。
- 二进制文件由 `.gitignore` 忽略（`dist/*.apk`、`dist/*.tar.gz`）；版本库只跟踪本说明与 `SHA256SUMS`。

## 产物与校验（均 `< 50 MB`）

| 产物 | 大小 | SHA256 |
|---|---:|---|
| `meowo-1.0.0-alpha.24-linux-x64.tar.gz` | 42,207,770 B (42.2 MB) | `d716de32ea0a26a5ce0f3accaa259bc4d6c546def03111e0c58a74cf4e2a3ee3` |
| `meowo-1.0.0-alpha.24-android-arm64.apk` | 33,311,138 B (33.3 MB) | `517d4257b139baa3e4bd035cf26cf54676a9d37da0b1b8f20f9d3e4482e710ba` |

- 旧 Alpha.23 二进制已移除；`SHA256SUMS` 已更新，`sha256sum -c SHA256SUMS` 通过。
- Android APK：`scripts/build_android_apk.sh --verify-only` 通过（`arm64-v8a`，`1.0.0-alpha.24+24`），且已在 **Google Pixel 3 XL（Android 15）** 真机实测全套新版 MD3 UI 并核验 Logcat 零异常。

## Alpha.24 核心升级（旗舰级 Material Design 3 UI 重构）

1. **校调后的 MD3 暖石纸面色阶体系（`theme.dart`）**：去除 `ColorScheme.fromSeed` 自动派生的肉粉/肤色偏调，采用 `#FAF8F4` 暖纸底 + `#FFFFFF` 纯净卡片 + `#F4F1EB` 中性暖石色阶与 `#B4692A` 焦糖琥珀点缀，同步更新亮/暗色 MD3 卡片、弹窗、菜单、BottomSheet 与等宽数字排版。
2. **资料库书架重构（`library_screen.dart` + `document_cover_cache.dart`）**：
   - 手机端升级为 **2 列竖向真实封面书架**（平板/桌面自适应 3–5 列；200% 大字号或搜索片段时自动单列防裁切）+ 一键 **网格 / 紧凑列表视图切换**；
   - 接入有界 LRU `DocumentCoverCache`：PDF/EPUB 复用原生 MuPDF RGBA 引擎直出首页封面，手写笔记实时渲染第 1 页纸张模板与真实笔迹缩略图；
   - 优化元信息文案与微徽章（`PDF` / `EPUB` 徽章 + `书籍`/`笔记`/`无限画布`）。
3. **编辑页沉浸空间与墨水色感知工具栏（`meowo_app.dart` + `editor_bars.dart`）**：
   - 手机窄屏单文档编辑时自动隐藏冗余标签栏（消除重复文档标题，多标签/分屏/大屏保持完整标签切换）；
   - 笔/荧光笔图标新增实时**墨水色条指示**；将 **4 枚高频快捷色点 + 44dp `pt` 粗细 MD3 色调胶囊** 前置至首屏零滑动直达，并为横向工具栏增加尾部渐隐溢出提示。
4. **EPUB 重排 MD3 `Aa` 排版与主题弹窗（`epub_reflow_view.dart`）**：
   - 顶栏精简为 `原版页面` + `Aa · 15pt` 胶囊按钮 + `复制`（360dp 窄屏零裁切），点击展开 28dp 圆角 MD3 Modal Bottom Sheet（含 `A-`/`A+` 色调按钮、字号 `Slider` 与 4 张真实底色护眼主题预览卡片）。
