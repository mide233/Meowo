# Meowo 喵记

本地优先的笔记 / PDF·EPUB 阅读器 / 待办 / 便签应用。Flutter UI + C++23 核心（SQLite + MuPDF），无强制云依赖。

- **当前版本**：`1.0.0-alpha.26`（`apps/meowo/pubspec.yaml` 与核心 `kCoreVersion` 同步），分支 `dev-agent`
- **平台**：Android（`arm64-v8a`，主力）、Linux x64；Windows 工程与脚本已就绪但**未在真实 Windows 主机验证**
- **存储**：Storage vNext —— 单个 `workspace.sqlite`（schema **v4**）+ 内容寻址 `blobs/` + ZIP 容器 `.meowo-vault` 备份；v4 为干净起点，**不兼容旧版（v1–v3）资料库**，旧库打开失败时启动错误页提供「导出数据 / 清空数据并重试」
- **体积预算**：arm64 Release APK `< 50 MB`（当前 34.2 MB）

> 本仓库为预发布；**不 push、不发布**（除非负责人明确要求），APK 为 debug 签名仅内部测试。

## 功能

| 模块 | 内容 |
|---|---|
| 资料库 | 笔记 / 无极画布 / PDF·EPUB；文件夹、收藏、回收站、多选批量操作；PDF/EPUB 可批量导入（完成后停留在资料库）；全局搜索（FTS5 trigram，中日韩可用） |
| 书籍阅读 | MuPDF 原生 RGBA 切片，分页 / 连续滚动 / 对页；目录、书签、页码标签、全文搜索、文本选择（句柄可拖）、高亮与批注、EPUB 重排 |
| 笔记与批注 | 矢量笔迹（压感、平滑、形状识别）、图层、文本框、富 Markdown / 数学、图片与附件、页面背景与留白、放大书写窗、录音笔记、`[[双链]]` / 反链 |
| 无极画布 | 一个画布内多张「画纸」，原点在左上角向右下无限延展；画纸可切换、重命名、列表查看；创建时可选背景 |
| 待办 | 类 Microsoft To Do：我的一天、步骤、重复、多选、左右滑动操作 |
| 便签 | 聊天式输入创建，点击气泡进入详情（Markdown + 图片/附件）；右划置顶、左划删除；多选 |
| 导出 / 备份 | 带标注 PDF、Markdown 笔记、`.meowo` 单文档包、`.meowo-vault` 整库备份 / 恢复 |
| 体验 | Material 3 + 莫奈取色、明暗主题、中英双语、平板/横屏分栏与分屏、竖屏沉浸式底栏与可折叠搜索栏 |

## 快速开始

```bash
# 一次性：MuPDF 1.26.3 源码放到 .tools/mupdf/mupdf-1.26.3-source（或设 MEOWO_MUPDF_ROOT）
scripts/build_mupdf.sh [--skip-android]

scripts/verify.sh [--bench]      # Android 桥静态校验 + C++ 构建/GTest + gen-l10n + analyze + flutter test
scripts/build_linux_app.sh       # -> apps/meowo/build/linux/x64/release/bundle
scripts/build_android_core.sh    # 重编 jniLibs 里提交的 libmeowo_core.so（改 C++ 或版本号后必做）
scripts/build_android_apk.sh     # -> apps/meowo/build/app/outputs/flutter-apk/app-release.apk
adb install -r apps/meowo/build/app/outputs/flutter-apk/app-release.apk
```

前置：Flutter 3.47 / Dart 3.13（默认 `.tools/flutter`）、CMake ≥ 3.25 + Ninja + C++23、`python3`、Android SDK + NDK `28.2.13676358` + JDK 17+。详细门禁、内存注意事项与设备策略见 [testing.md](docs/agent/testing.md)；可选开发容器见 [.devcontainer/README.md](.devcontainer/README.md)。

## 仓库结构

```text
apps/meowo/                 Flutter 应用（android/ linux/ windows/ lib/ test/）
  lib/app, core, data       外壳与 WorkspaceController / FFI 与强类型模型 / 仓库与 worker isolate
  lib/features/*            editor, library, memo, todo, settings
  lib/ui, platform, l10n    设计令牌与通用控件 / Android·桌面桥接 / ARB（generated 勿手改）
packages/meowo_core/native/ C++23 核心（src/ 实现，tests/ GTest，include/ 稳定 C ABI）
scripts/                    构建、验证、基准、压力、Android 桥静态校验
third_party/                SQLite amalgamation、nlohmann/json 等
docs/agent/                 当前文档（见下）；历史资料在 docs/agent/archive/
dist/                       本地内部测试产物说明与校验和（二进制被 gitignore）
```

## 文档

入口：[docs/agent/README.md](docs/agent/README.md)。

| 文档 | 内容 |
|---|---|
| [architecture.md](docs/agent/architecture.md) | 分层、模块、worker、渲染与编辑模型、动效/主题体系 |
| [format.md](docs/agent/format.md) | 磁盘布局、schema v4、FTS5、同步元数据、`.meowo` / vault 格式 |
| [protocol.md](docs/agent/protocol.md) | C ABI、JSON op、错误码、只读白名单、原子发布 |
| [ux.md](docs/agent/ux.md) | 界面与交互规范 |
| [testing.md](docs/agent/testing.md) | 门禁命令、已验证数字、设备策略、已知缺口 |
| [decisions.md](docs/agent/decisions.md) | 仍然有效的架构决策 |
| [HANDOFF.md](docs/agent/HANDOFF.md) | 当前状态、近期变更、待办与注意事项 |

## 已知限制

- 真机验证仅限 Google Pixel 3 XL（Android 15）；其它品牌 / Android 版本、云盘等 SAF provider、多选文件选择器、压感主动笔等未做系统性验证。
- Windows 与 x86_64 Android 模拟器本轮未运行。
- MuPDF 为 AGPL-3.0，分发二进制需遵守其条款（见 [THIRD_PARTY_NOTICES.md](THIRD_PARTY_NOTICES.md)）。
- 多端同步仅完成数据层准备（HLC、`local_seq`、墓碑、blob 状态），尚无传输层与 UI。
