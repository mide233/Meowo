# Meowo 文档中心（当前事实来源）

- 当前版本：`1.0.0-alpha.10+10`（2026-12-19；并行审计加固后覆盖重建）
- 覆盖平台：Android arm64-v8a（Android 12+）、Linux x64；Windows 工程未实现
- 状态：全面重写基线 Alpha.9 已交付；并行审计加固修复已分阶段本地提交，Alpha.10（`1.0.0-alpha.10+10`）已覆盖重建 `dist/`。最终 `scripts/verify.sh` exit 0（CTest 63/63、`flutter analyze` 零问题、`flutter test` 86/86、Android 文件桥静态校验、脚本 `bash -n`），基准/压力已复测，Linux release bundle 8 秒冒烟无崩溃，Android arm64 APK 静态校验通过；详见 [加固报告](reports/2026-12-19-parallel-audit-hardening.md) 与 [Alpha.10 打包/复测报告](reports/2026-12-19-alpha10-packaging-and-emulator-retest.md)
- Android 真机未验证（无连接设备）；Alpha.10 x86_64 模拟器复测关键项通过（高亮、返回重开可写、附件 FileProvider 打开、SAF 同名实际文件名），200%/横屏、源页 PDF 等未复测（见 `testing.md` §5.3）；复测后模拟器已停止，AVD/镜像/临时目录保留
- 修复与 Alpha.10 打包已分阶段本地提交，不 push（提交记录见 `git log`）
- 旧版规划、访谈与 Alpha.1–Alpha.8 文档已归档到 `archive/`；原全面重写计划与交付报告作为历史快照保留在 `plans/`、`reports/`，当前执行/验收以本目录当前文档为准

---

## 1. 阅读顺序

| 顺序 | 文档 | 内容 |
|---:|---|---|
| 1 | [architecture.md](architecture.md) | 分层、模块职责、并发/只读/发布/保存/缓存/导出策略、进程与 worker |
| 2 | [format.md](format.md) | workspace 与 `.meowo` schema v2、严格校验、不变量、原子发布/归档 |
| 3 | [protocol.md](protocol.md) | C ABI（6 个函数）、严格请求/路径规则、全部核心操作与错误语义 |
| 4 | [ux.md](ux.md) | 全新界面结构、输入/快捷键、无障碍、本地化、Android 文件桥/进程 |
| 5 | [testing.md](testing.md) | 自动门禁、基准/压力、真机手工清单、模拟器环境与 E2E 基线 |
| 6 | [decisions.md](decisions.md) | 重写决策与审计校正记录（D-036 起） |
| 7 | [plans/2026-12-18-full-rewrite-v2.md](plans/2026-12-18-full-rewrite-v2.md) | 重写执行计划与 Alpha.9 交付快照 |
| 8 | [reports/2026-12-19-full-rewrite-delivery.md](reports/2026-12-19-full-rewrite-delivery.md) | Alpha.9 交付证据与历史快照；Alpha.10 打包与审计后状态见 §8 |
| 9 | [reports/2026-12-19-parallel-audit-hardening.md](reports/2026-12-19-parallel-audit-hardening.md) | 8 路并行审计发现、修复、最终门禁/基准/压力/构建结果与仍未复测项 |

## 2. 权威顺序

1. 负责人当前明确指令；
2. 本目录当前文档（`architecture/format/protocol/ux/testing/decisions`）；
3. 当前计划、交付与审计报告；
4. `archive/` 中的历史文档（不得作为当前实现依据）；
5. 代码注释。

发现冲突时先更新文档/决策并报告，不静默改变语义。

## 3. 仓库入口

- 构建/运行/依赖：[根目录 README](../../README.md)
- AI/协作者规则：[AGENTS.md](../../AGENTS.md)
- 第三方许可证清单：[THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md)
- 计划模板与历史计划：`plans/`、`archive/plans/`
- 交付报告：`reports/`（当前审计加固见 `reports/2026-12-19-parallel-audit-hardening.md`）

## 4. 常用命令

```bash
scripts/verify.sh                # Android 静态校验 + 核心 Debug + CTest + gen-l10n + analyze + Flutter tests
scripts/verify.sh --bench        # 再跑 Release 基准
python3 scripts/check_android_bridge.py  # Android 文件桥/打包静态校验（verify 已先执行）
scripts/bench.sh                 # 500 页 / 20k 笔迹 / 64 MiB 资产 / 峰值 RSS
scripts/stress_large_pdf.sh      # 120 MiB 矢量 + 329 MiB PNG 回退压力
scripts/build_mupdf.sh [--skip-android]   # 准备 MuPDF 1.26.3（Linux 库；默认要求 Android NDK）
scripts/build_linux_app.sh
scripts/build_android_apk.sh [--verify-only <apk>]
```

工具路径/环境变量：`FLUTTER`、`MEOWO_MUPDF_ROOT`、`MEOWO_MUPDF_CACHE_DIR`、`MEOWO_MUPDF_ARCHIVE`、`MEOWO_MUPDF_SHA256`、`ANDROID_HOME`/`ANDROID_SDK_ROOT`、`ANDROID_NDK_HOME`、`JAVA_HOME`、`JOBS`。

## 5. 当前限制摘要

- `dist/` 已覆盖重建为 Alpha.10：Linux `meowo-1.0.0-alpha.10-linux-x64.tar.gz`（41,669,160 B，SHA256 `83b22444119ca1d6fb18400b217491eb887535df0053aa8ac5dd0140e163fa6c`）与 Android `meowo-1.0.0-alpha.10-android-arm64.apk`（31,853,354 B，SHA256 `e57eb534d309e8a2b052cfb855dc0b6f0a5aab3ea546eaf90ed65d44865b771e`，versionCode 10/versionName 1.0.0-alpha.10，仅 `arm64-v8a`，debug 签名，静态校验通过）；旧 Alpha.9 二进制已移除。
- 无 Android 真机运行验证；APK 为 debug 签名，不能用于商店。Alpha.10 x86_64 模拟器复测关键项通过；200%/横屏、源页 PDF 等未复测（见 `testing.md` §5.3）；复测后模拟器已停止，AVD/镜像/临时目录保留；基础掌拒仅实现活动笔/鼠标期间忽略 touch 指针。
- Windows 工程与 Windows Ink 未实现；归档文档中的桌面承诺不代表已交付。
- 书籍以固定页呈现：加密 PDF（含 owner-only 加密）、EPUB 与 >128 MiB PDF 使用 PNG 页面；不保留阅读器内可搜索文本层/选择/大纲/链接/OCR，但**资料库搜索包含导入时提取的页文本**（≤256 KiB/页）。
- Markdown 预览使用已停止维护的 `flutter_markdown`；公式/代码高亮等未完整实现。
- `.meowo` 与 workspace 为 schema v2；旧 Alpha 资料库只自动归档，不做在线迁移；归档保留旧文档但新应用不会列出。
- `extract_asset` 仍同步执行（不在 worker）；`PageThumbnailCache` 为 32 项 FIFO（非严格 LRU）；高亮笔画布已改 source-over 并在 Alpha.10 x86_64 模拟器复测通过，真机待验证；核心部分警告仍是历史兼容字符串，Dart 只映射已知模式；未识别回退原因显示“Unknown reason”。
- 未包含完整 AGPL 许可证文本（仅 `LICENSE` 通知），正式发布前需补齐。
- 修复与 Alpha.10 打包已分阶段本地提交，不 push。
- 详细手工验收清单见 [testing.md](testing.md)；最新审计/修复见 [加固报告](reports/2026-12-19-parallel-audit-hardening.md)。
