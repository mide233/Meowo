# Meowo 文档中心（当前事实来源）

- 当前分支/基线：`feat/alpha11-reading-studio`（基线 `bba0a2e` Alpha.10）；代码提交 `9cb3d9d`（core/native Alpha.11 阅读 API 与进度字段）、`5a3b3aa`（Dart/Flutter Reading Studio、阅读 UI、性能与测试）；文档/Alpha.11 打包提交 `cbea2ad`；最终交接回填提交为分支 HEAD 本地提交（不 push、不发布）
- 当前版本：**`1.0.0-alpha.11+11`**（核心 `1.0.0-alpha.11`）；`dist/` 已覆盖为 Alpha.11 产物，旧 Alpha.10 二进制已移除，`dist/SHA256SUMS` 已更新
- 覆盖平台：Android arm64-v8a（Android 12+）、Linux x64；Windows 工程未实现
- 状态：Alpha.11 原生只读阅读 API、Dart 模型/控制器/缓存/性能、阅读模式/文本选择/书内搜索/目录/Page Text/书签/页面重排/资料库进度已全部交付；独立 UI 审查（`ses_d716b6403ffeliCNKsw6H5jLSO`）全部 P1/P2/P3 已修复并集成，`reader_ui_test.dart` 新增 15 个聚焦测试（现 36 个）。最终 `scripts/verify.sh --bench` exit 0（Android bridge 静态校验、C++ Debug + CTest wrapper 1/1 / GTest **83/83、8 套件**、`flutter gen-l10n`、`flutter analyze` No issues found、Flutter **218/218** / 21 文件、脚本 `bash -n`）；Release 基准/压力均复跑 exit 0；Linux/Android release 构建成功且 Android `--verify-only` 静态校验通过。新 OpenCode 会话 `ses_d71373717ffeGYrLGlkRVwJGKl` 创建后已按用户要求立即中断，当前会话继续推进（见 [HANDOFF.md](HANDOFF.md)）
- Android/真机限制：**Alpha.11 已在 x86_64 审计模拟器用临时 x86_64 审计 APK 实测通过关键阅读流程**（阅读模式/chrome/点击翻页、搜索/高亮/跳转、嵌套目录、书签标签/过滤、文本选择复制、内部/外部链接安全弹窗、Page Text、Pages 导航/过滤/插入笔记页/复制/删除确认取消、进度恢复、最近打开排序、force-stop 持久化、同进程重开保持可写；证据见 `testing.md` §5.4）；**真实 Android 设备未验证（无设备），`dist` arm64 APK 仅构建+静态校验**；APK 为 Android Debug 证书签名（内部测试用，不能用于商店）；Linux release 仅 8 秒冒烟（exit 124 正常超时，无崩溃）；拖拽重排手势、200%/横屏人工回归、重名导出 UI、完整 SAF 取消/云盘/system viewer、压感/延迟/完整掌拒/arm64 性能/长时间稳定性、源页 PDF 回归未复测。两模拟器均已停止；AVD/系统镜像/临时目录保留（清理见 `testing.md` §5.2）；Alpha.10 历史复测仅适用于 Alpha.10
- 历史基线：Alpha.10 `1.0.0-alpha.10+10`（2026-12-19 并行审计加固后曾覆盖重建；当时 `verify.sh` exit 0：GTest 63/63、analyze 零问题、Flutter 86/86、Android bridge 静态校验通过；详见 [加固报告](reports/2026-12-19-parallel-audit-hardening.md) 与 [Alpha.10 打包/复测报告](reports/2026-12-19-alpha10-packaging-and-emulator-retest.md)；旧 Alpha.10 `dist/` 二进制已被 Alpha.11 替换）
- 旧版规划、访谈与 Alpha.1–Alpha.8 文档已归档到 `archive/`；原全面重写计划与历史报告作为历史快照保留在 `plans/`、`reports/`；当前执行/验收以本目录当前文档与 Alpha.11 报告为准

---

## 1. 阅读顺序

| 顺序 | 文档 | 内容 |
|---:|---|---|
| 1 | [HANDOFF.md](HANDOFF.md) | **交接入口**：分支/提交、已实现架构与 API 契约、文件地图、最终验证/产物、当前会话续推状态与模拟器清理 |
| 2 | [architecture.md](architecture.md) | 分层、模块职责、并发/只读/发布/保存/缓存/导出/阅读工作台策略、进程与 worker |
| 3 | [format.md](format.md) | workspace 与 `.meowo` schema v2（Alpha.11 不变）、严格校验、不变量、settings 中 `reading.*`/`bookmarks.*`、原子发布/归档 |
| 4 | [protocol.md](protocol.md) | C ABI（6 个函数）、严格请求/路径规则、全部核心操作（含 `get_book_reader_info`/`get_book_page_reader_data`/`search_book_text`/`list_settings`/sort `opened`/`annotationCount`/`textContent`）与错误语义 |
| 5 | [ux.md](ux.md) | 界面结构、阅读模式/文本选择/搜索/目录/书签/页面导航、UI 审查收尾、输入/快捷键、无障碍、本地化、Android 文件桥/进程 |
| 6 | [testing.md](testing.md) | 自动门禁、测试分布（最终 83/83 GTest、218/218 Flutter）、最终基准/压力/构建/产物、模拟器环境与真机清单 |
| 7 | [decisions.md](decisions.md) | 决策记录（D-036 起；D-045 Alpha.11 Reading Studio 已交付） |
| 8 | [plans/2026-12-19-alpha11-reading-studio.md](plans/2026-12-19-alpha11-reading-studio.md) | Alpha.11 冻结契约 + 最终执行状态/偏差/证据 |
| 9 | [reports/2026-12-19-alpha11-reading-studio.md](reports/2026-12-19-alpha11-reading-studio.md) | Alpha.11 交付报告：范围、UI 审查修复、最终门禁/基准/压力/产物、限制与交接 |
| 10 | [reports/2026-12-19-parallel-audit-hardening.md](reports/2026-12-19-parallel-audit-hardening.md) | 历史：8 路并行审计发现、修复、当时门禁/基准/压力/构建结果与未复测项 |
| 11 | [reports/2026-12-19-alpha10-packaging-and-emulator-retest.md](reports/2026-12-19-alpha10-packaging-and-emulator-retest.md) | 历史：Alpha.10 打包产物与 x86_64 模拟器复测记录（保留为历史；Alpha.10 二进制已被替换） |
| 12 | [plans/2026-12-18-full-rewrite-v2.md](plans/2026-12-18-full-rewrite-v2.md) / [reports/2026-12-19-full-rewrite-delivery.md](reports/2026-12-19-full-rewrite-delivery.md) | 历史：全面重写计划与 Alpha.9 交付证据 |

## 2. 权威顺序

1. 负责人当前明确指令；
2. 本目录当前文档（`architecture/format/protocol/ux/testing/decisions`）；
3. 当前计划、报告与 `HANDOFF.md`（与代码/实测冲突时先报告并修正，不编造结果）；
4. `archive/` 中的历史文档（不得作为当前实现依据）；
5. 代码注释。

发现冲突时先更新文档/决策并报告，不静默改变语义。

## 3. 仓库入口

- 构建/运行/依赖：[根目录 README](../../README.md)
- AI/协作者规则：[AGENTS.md](../../AGENTS.md)
- 第三方许可证清单：[THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md)
- 计划模板与历史计划：`plans/`、`archive/plans/`
- 交付报告：`reports/`（当前 Alpha.11 交付报告见 `reports/2026-12-19-alpha11-reading-studio.md`）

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

- **版本/产物（Alpha.11，本地构建，未发布/未 push）**：`dist/meowo-1.0.0-alpha.11-linux-x64.tar.gz`（41,905,097 B，SHA256 `b1a7615b085bd4ecf66b12ec4ac9b8f6827bb663f4c64fc170861bf94ad79ea4`；解压顶层 `meowo-1.0.0-alpha.11-linux-x64/bundle/meowo`；`build_linux_app.sh` 成功，8 秒冒烟 `exit 124` 正常超时无崩溃，仅 Impeller OpenGLESSDF 与无害 GTK cursor theme 日志）与 `dist/meowo-1.0.0-alpha.11-android-arm64.apk`（32,275,446 B，SHA256 `57b568ae419dfe18861e43bf14e3d1132445de758153276cf86d24484d1108d2`；包名 `app.meowo`，versionCode 11 / versionName 1.0.0-alpha.11，minSdk 31 / targetSdk 36，仅 `arm64-v8a`，`libapp.so` 7,996,296 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,649,320 B；Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`；`build_android_apk.sh --verify-only` 静态校验通过）。旧 Alpha.10 二进制已移除。
- **验证**：`scripts/verify.sh --bench` exit 0；GTest 83/83（8 套件，CTest wrapper 1/1）、Flutter 218/218（21 文件）、`flutter analyze` 零问题、`flutter gen-l10n` 与 Android bridge 静态校验/`bash -n` 通过；Release 基准/压力数据见 `testing.md` §2。
- **Android 真机未验证、Alpha.11 模拟器关键流程已验证**：Alpha.11 已在 x86_64 审计模拟器用临时 x86_64 APK 实测关键阅读流程（证据见 `testing.md` §5.4）；真实 Android 设备未验证、`dist` arm64 APK 仅静态校验；APK 为 debug 签名，仅内部测试，不能用于商店；Linux 仅 8 秒冒烟；拖拽重排手势/200%/横屏人工回归/完整 SAF/压感延迟/长时间稳定性等未复测。两模拟器均已停止，AVD/镜像/临时目录保留；基础掌拒仅实现活动笔/鼠标忽略 touch。
- **Windows** 工程与 Windows Ink 未实现；归档文档中的桌面承诺不代表已交付。
- **阅读工作台范围**：结构化文本层/选择/书内搜索/目录/链接仅支持未加密矢量 PDF（`vector=svg`、`book_source` 0<size≤128 MiB）；EPUB、加密 PDF（含 owner-only）、>128 MiB PDF 使用 PNG 页面并返回 `vector_unavailable` 或不可用 `reason`，不尝试密码；**无 OCR**（扫描/图片页无文本层/搜索命中/选择）；不搜索批注/注释/表单、无跨页匹配；external URL 只显示/复制不自动打开。Page Text 显示导入时存储的 `text_content`（≤256 KiB/页，可能为空；含 raster/EPUB 导入提取文本，但不会提供实时文本层/书内搜索/目录）。
- **数据格式**：`.meowo` 与 workspace schema **仍为 v2**（无新表/列/FTS/迁移/持久缓存/sidecar）；阅读进度与书签存于 workspace `settings` 的 `reading.<docId>`/`bookmarks.<docId>`，不在 `.meowo` 快照中；损坏值宽容处理；只读不写；purge 后 best-effort 清理，trash/restore 保留。旧 Alpha 工作区只自动归档，不做在线迁移；归档保留旧文档但新应用不会列出。
- **性能/缓存**：页 LRU 16；阅读文本层 LRU 12；缩略图真 LRU 32（按 key 失效）；矢量页缓存有界总 3（active+retired，500 ms grace）；图片 LRU 48/128 MiB、解码并发限 4、lease pin、800 ms 延迟释放、优雅 dispose；`extract_asset` 仍同步执行（不在 worker）。
- **其他**：Markdown 预览使用 `flutter_markdown` 基础渲染；高亮画布 source-over 已在 Alpha.10 x86_64 模拟器复测通过（真机未复测）；核心部分警告仍为历史兼容字符串，Dart 映射已知模式（含阅读/书签错误码与 `outline_load_failed` 等），未识别回退原因显示“Unknown reason”；阅读 UI 审查修复已集成并有 15 个新测试；未包含完整 AGPL 许可证文本（仅 `LICENSE` 通知），正式发布前需补齐；未做覆盖率/fuzz/独立安全审计；新 OpenCode 会话 `ses_d71373717ffeGYrLGlkRVwJGKl` 创建后已按用户要求立即中断，当前会话继续推进（见 `HANDOFF.md`）。
- 详细手工验收清单见 [testing.md](testing.md)；Alpha.11 交付/交接见 [HANDOFF.md](HANDOFF.md) 与 [Alpha.11 报告](reports/2026-12-19-alpha11-reading-studio.md)。
