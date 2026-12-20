# Meowo 文档中心（当前事实来源）

- 当前分支/基线：`feat/alpha11-reading-studio`（基线 Alpha.13 `7a3d064`；Alpha.13 链 `ca65f51` core、`e4a6d87` app、`6e3f71b` docs、`7a3d064` release）；Alpha.14 已完成并本地提交：`62c6b49`（core：核心版本升级到 Alpha.14）、`1032985`（app：富 Markdown 渲染与连续滚动阅读，26 文件 +10,080/-137）；docs/release 为随后分支 HEAD 本地提交（未 push、不发布）
- 当前版本：**`1.0.0-alpha.14+14`**（核心 `1.0.0-alpha.14`）；`dist/` 已覆盖为 Alpha.14 产物（旧 Alpha.13 二进制已移除，`dist/SHA256SUMS` 已更新且 `sha256sum -c` 通过，`dist/README.md` 已重写为 Alpha.14；二进制由 `.gitignore` 忽略，发布提交只跟踪 `dist/README.md` 与 `dist/SHA256SUMS`）
- 覆盖平台：Android arm64-v8a（Android 12+）、Linux x64；Windows 工程未实现
- 状态：**Alpha.14 Rich Markdown & Continuous Scroll 已交付并完成最终验证（`scripts/verify.sh --bench` exit 0）**。已交付：**富 Markdown 共享绘制**（新 `features/editor/markdown_text.dart` 纯 Dart/UI/painting，直接依赖 `markdown: ^7.3.1` 锁定 7.3.1 BSD-3-Clause、`THIRD_PARTY_NOTICES.md` 已更新；`package:markdown` GFM AST、`ExtensionSet.gitHubFlavored` 去 footnote definition 语法、`encodeHtml: false`；`paintMarkdownText`/`measureMarkdownText`/`MarkdownTextPainter` 由 `page_painter.dart` `paintTextBlock` 共享，画布静态 Picture/缩略图/当前页 PNG/无限区域 PNG/PDF 300 DPI 叠加层与文本样式对话框预览一致；`plainTextFromMarkdown` 仍导出且保留旧行为；支持段落/单换行、h1–h6 相对字号 1.6/1.4/1.25/1.15/1.08/1.0、粗/斜/粗斜/删除线、行内代码与围栏/缩进代码块（alpha 派生底色/圆角/内边距，无语法高亮）、有序/无序/嵌套列表单行 gutter 最宽 marker、静态任务 `[x]`/`[ ]`、引用缩进+alpha 竖线、水平线、仅下划线链接不导航、图片仅 alt 不取 URL、表格逐行 ` | ` 扁平表头加粗、原始 HTML/转义/未知内联字面、footnote definitions 按字面保留；装饰仅由有效文字颜色 alpha 派生、绝不用不透明白底；纯文本段落旧 TextPainter 像素兼容快路径；守卫 100,000 UTF-16 单元/嵌套 24/6000 块/内联 span 8192/预解析守卫（ASCII alnum run >2000、单行重复列表标记/缩进 >96、引用深度 >96、内联分隔符密度 >8192）/解析 LRU 24（>16000 单元不缓存）/O(n) 纯段落快路径，超限/过深/过复杂/异常回退旧 `plainTextFromMarkdown` 纯文本投影；raw Markdown/schema/几何不变；Markdown 对话框预览 `softLineBreak: true` 有意差异；不做 WYSIWYG/可点击链接/任务切换/Markdown 图片/网络/语法高亮/LaTeX/表格网格/PDF 文字层/自动适配/旋转）、**连续垂直滚动阅读**（书籍仅阅读模式 MVP；`core/reading_preferences.dart` `ReaderLayout { paged, scroll }`、`readerLayoutSettingKey='reader.layout'`、宽容 `decodeReaderLayout`（缺失/损坏/未知→`paged`）、规范 `encodeReaderLayout`；全局 workspace settings、不在 `.meowo` 快照、不加入 purge 清理、只读不写、写失败吞掉；默认 `paged`；More 菜单 `reader-layout-toggle` 仅书籍，en `Continuous scroll`/`Paged view`、zh `连续滚动`/`分页阅读`（唯一新增 ARB 键 `readerLayoutScroll`/`readerLayoutPaged`），进入滚动前必须 `flush()` 成功且无未保存变更；新 `features/editor/reader_scroll_view.dart` `ReaderScrollMetrics`（最大内容宽 920/边距 16/间隙 20/上下预留 80/25% 阅读线；前缀和+二分、有限/NaN/无穷/零守卫）+ 自定义 metrics sliver（`SliverMultiBoxAdaptorWidget`/`RenderSliverFixedExtentBoxAdaptor`）只构建视口附近 tiles、远跳/恢复不构造中间页；每页 `RepaintBoundary`+静态 `ui.Picture` 缓存按 page/vector/image token、PNG 立即显示并升级 SVG、错误占位+显式 Retry 不自动循环；搜索高亮/链接/当前命中仅 live overlay；内部链接原位滚动/外部链接沿用安全弹窗；空白点击切换 chrome；锚点去抖 120 ms、视口窗口 60 ms；控制器 `readerLayout`/`setReaderLayout`/`peekReaderPage`/`loadReaderPageModel`（去重可取消等待、LRU16）/`noteReaderScrollAnchor`/`syncReaderScrollPage`（不产生保存 batch/不每次滚动 flush/可写时 best-effort `reading.<docId>`/保存失败安全）/`updateReaderWindow`（资产 retain 联合与预取无新 lease、独立滚动 `BookVectorCache(maxEntries: 6)` active≤5 而分页仍 3、单次 ≤8 页 SVG 批合并单在飞、陈旧丢弃、非矢量/笔记页跳过、失败标记不可用不重试、不毒化其他页）/`readerVectorForPage`/`readerLinksForDocumentPage`；Select Text/T 提交并切回 paged 当前页启用选择；Annotate/切回分页/离开/系统返回前提交锚点（未缓存时异步等待）；隐藏 chrome 继续 `ExcludeFocus`/`ExcludeSemantics`/`IgnorePointer`；滚动中缩放 ±/0 和编辑快捷键 Ctrl/Cmd+Z/Y/V/Delete/Backspace 禁用，方向键滚动/PageUp/PageDown/Space/Shift+Space 翻页、Ctrl+F/Esc 保持；只读可完整浏览/搜索/链接/目录/Page Text 且不写设置；延后滚动缩放/平移/双页/滚动内选择/连续编辑/匹配精确滚动/分页无限滚动/按文档偏好/跨标签同步/自定义主题/离屏预录）。schema **仍为 v2**（无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind）；无新增原生 op/C ABI/错误码；Alpha.14 未改原生代码/测试（仅核心版本字符串 `1.0.0-alpha.14`）。保留 Alpha.13 已存文本搜索回退/笔刷预设与最近颜色/异步附件、Alpha.12 形状/样式/多选/背景/异步资产与目录、Alpha.11 阅读工作台。最终验证：Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **97/97、8 套件**（Workspace 21/DocumentStore 7/AssetStore 6/BookImport 11/BookExport 11/MupdfImport 3/MupdfExport 7/BookReader 31）；`flutter gen-l10n` 成功；`flutter analyze` **No issues found**；Flutter **393/393 All tests passed（26 个测试文件）**（新增 `markdown_text_test.dart`、`reader_scroll_test.dart`，扩展 `reader_controller_test`、`reader_integration_test`、`reader_ui_test`、`audit_ui_dialog_test`、`l10n_test`、`performance_foundation_test`）；Release 基准与压力复测 exit 0；Linux/Android 构建成功且 Android `--verify-only` 静态校验通过；核心与 UI 独立审查问题已修复（R 聚焦 86 测试通过；S 聚焦 155/155 通过；analyze 干净）。
- 最终产物（`dist/`，本地构建，未 push/未发布）：Linux `dist/meowo-1.0.0-alpha.14-linux-x64.tar.gz` 42,040,726 B，SHA256 `ae3b4fb5f8a2a11e31fd4186f447321a1b164c866a3804d37690e7b3f4e2fbe2`（顶层 `meowo-1.0.0-alpha.14-linux-x64/bundle/meowo`；解压 `/tmp/opencode/meowo-alpha14-smoke` 后 8 秒冒烟 exit 124 正常超时无崩溃，仅 Impeller OpenGLESSDF 与无害 GTK 光标主题消息，日志 `/tmp/opencode/meowo-alpha14-smoke.log`；非完整人工交互验收）；Android `dist/meowo-1.0.0-alpha.14-android-arm64.apk` 32,616,106 B，SHA256 `4fe1a65174eb9b5657784ac622e675e391314cb89191da5cc2c5942de133fb60`（包名 `app.meowo`，versionCode 14/versionName 1.0.0-alpha.14，minSdk 31/targetSdk 36/compileSdk 36，仅 `arm64-v8a`；`libapp.so` 8,323,976 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,661,000 B；Android Debug 证书 DN `C=US,O=Android,CN=Android Debug`、SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`、SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`、MD5 `85c9628a7275923d0f30d6a55b812e63`；`build_android_apk.sh --verify-only` 通过，**仅静态校验**）。旧 Alpha.13 tar/apk 已移除。
- Android/真机限制：**Alpha.14 未在 Android 模拟器或真实 Android 设备运行**；真实 Android 设备未验证（无设备）；`dist/` arm64 APK 仅构建+静态校验，未安装运行。**历史（仅 Alpha.11）**：Alpha.11 曾在 x86_64 审计模拟器用临时 x86_64 审计 APK 完成关键阅读流程 E2E（`testing.md` §5.4；非真机/非 `dist` arm64 APK）；Alpha.13/Alpha.12/Alpha.11/Alpha.10 的模拟器、测试、基准、产物记录均为历史，不得用作 Alpha.14 结果；两模拟器均已停止，AVD/镜像/临时目录保留（清理见 `testing.md` §5.2）。APK 为 debug 签名仅内部测试；不 push、不发布。
- 历史基线：Alpha.13 `1.0.0-alpha.13+13`（2026-12-20 交付并验证，提交 `ca65f51`、`e4a6d87`、`6e3f71b`、`7a3d064`；历史 GTest 97/97（8 套件）、Flutter 309/309（24 文件）；基准/压力/产物见 `reports/2026-12-20-alpha13-search-polish.md` 与 `testing.md` 历史章节）；Alpha.12 `1.0.0-alpha.12+12`（2026-12-20 交付并验证，提交 `f79c07c`、`409d2f2`、`aeac5ca`、`f474fd4`；历史 GTest 86/86（8 套件）、Flutter 278/278（23 文件）；报告与 `testing.md` 历史章节）；Alpha.11 `1.0.0-alpha.11+11`（2026-12-19 交付并验证，提交 `9cb3d9d`、`5a3b3aa`、`cbea2ad`；历史 GTest 83/83、Flutter 218/218（实际 20 个测试文件；旧 21 文件记录为历史误差，见 `testing.md` §1.2）、报告与 `testing.md` 历史章节）；Alpha.10 `1.0.0-alpha.10+10`（2026-12-19 并行审计加固；历史见 `reports/2026-12-19-parallel-audit-hardening.md` 与 `reports/2026-12-19-alpha10-packaging-and-emulator-retest.md`）。当前 `dist/` 已不含 Alpha.13/Alpha.12/Alpha.11/Alpha.10 二进制。
- 旧版规划、访谈与 Alpha.1–Alpha.8 文档已归档到 `archive/`；原全面重写计划与历史报告作为历史快照保留在 `plans/`、`reports/`；当前执行/验收以本目录当前文档与 Alpha.14 报告为准。

---

## 1. 阅读顺序

| 顺序 | 文档 | 内容 |
|---:|---|---|
| 1 | [HANDOFF.md](HANDOFF.md) | **交接入口**：分支/提交、Alpha.14 契约与已落地修复、文件地图、最终验证/产物、限制与模拟器清理 |
| 2 | [architecture.md](architecture.md) | 分层、模块职责、并发/只读/worker 只读回退、异步资产/目录/缓存、保存/导出/阅读工作台、富 Markdown 共享绘制与连续滚动资源窗口 |
| 3 | [format.md](format.md) | workspace 与 `.meowo` schema v2（Alpha.14 不变）、严格校验、不变量、形状/样式/背景的既有字段表示、settings `reading.*`/`bookmarks.*`/`editor.recentColors`/`reader.layout`、原子发布/归档 |
| 4 | [protocol.md](protocol.md) | C ABI（6 个函数）、严格请求/路径规则、只读白名单、`meowo_workspace_open_ex` worker 只读回退、全部核心操作与错误语义（Alpha.14 无原生/协议变更；`search_book_text` `mode` 为 Alpha.13 扩展） |
| 5 | [ux.md](ux.md) | 界面结构、Alpha.14 富 Markdown/连续滚动阅读/布局切换、Alpha.13 笔刷预设/最近颜色/附件面板/书内搜索回退、Alpha.12 形状/样式/多选与排列/页面背景、阅读模式、输入/快捷键、无障碍、本地化、Android 文件桥/进程 |
| 6 | [testing.md](testing.md) | 自动门禁、Alpha.14 最终验证结果、测试覆盖（97 GTest / 393 Flutter）、最终基准/压力/产物、历史 Alpha.13/Alpha.12/Alpha.11 数据、模拟器环境与真机清单 |
| 7 | [decisions.md](decisions.md) | 决策记录（D-036 起；**D-048 Alpha.14 Rich Markdown & Continuous Scroll 已交付**；D-047 Alpha.13、D-046 Alpha.12 与 D-045 Alpha.11 为历史已交付决策） |
| 8 | [plans/2026-12-20-alpha14-rich-reader.md](plans/2026-12-20-alpha14-rich-reader.md) | Alpha.14 冻结契约 + 最终执行跟踪/偏差与审查修复记录 |
| 9 | [reports/2026-12-20-alpha14-rich-reader.md](reports/2026-12-20-alpha14-rich-reader.md) | Alpha.14 交付报告：交付内容、最终门禁/基准/压力/产物、审查修复、偏差与限制 |
| 10 | [plans/2026-12-20-alpha13-search-polish.md](plans/2026-12-20-alpha13-search-polish.md) / [reports/2026-12-20-alpha13-search-polish.md](reports/2026-12-20-alpha13-search-polish.md) | 历史：Alpha.13 冻结计划与交付报告 |
| 11 | [plans/2026-12-19-alpha12-study-pro.md](plans/2026-12-19-alpha12-study-pro.md) / [reports/2026-12-20-alpha12-study-pro.md](reports/2026-12-20-alpha12-study-pro.md) | 历史：Alpha.12 冻结计划与交付报告 |
| 12 | [plans/2026-12-19-alpha11-reading-studio.md](plans/2026-12-19-alpha11-reading-studio.md) / [reports/2026-12-19-alpha11-reading-studio.md](reports/2026-12-19-alpha11-reading-studio.md) | 历史：Alpha.11 冻结计划与交付报告（含 x86_64 模拟器 E2E 记录） |
| 13 | [reports/2026-12-19-parallel-audit-hardening.md](reports/2026-12-19-parallel-audit-hardening.md) | 历史：8 路并行审计发现、修复、当时门禁/基准/压力/构建结果与未复测项 |
| 14 | [reports/2026-12-19-alpha10-packaging-and-emulator-retest.md](reports/2026-12-19-alpha10-packaging-and-emulator-retest.md) | 历史：Alpha.10 打包产物与 x86_64 模拟器复测记录 |
| 15 | [plans/2026-12-18-full-rewrite-v2.md](plans/2026-12-18-full-rewrite-v2.md) / [reports/2026-12-19-full-rewrite-delivery.md](reports/2026-12-19-full-rewrite-delivery.md) | 历史：全面重写计划与 Alpha.9 交付证据 |

## 2. 权威顺序

1. 负责人当前明确指令；
2. 本目录当前文档（`architecture/format/protocol/ux/testing/decisions`）；
3. 当前计划、报告与 `HANDOFF.md`（与代码/实测冲突时先报告并修正，不编造结果）；
4. `archive/` 中的历史文档与 Alpha.13/Alpha.12/Alpha.11/Alpha.10 历史报告（不得作为 Alpha.14 当前实现/验证依据）；
5. 代码注释。

发现冲突时先更新文档/决策并报告，不静默改变语义。

## 3. 仓库入口

- 构建/运行/依赖：[根目录 README](../../README.md)
- AI/协作者规则：[AGENTS.md](../../AGENTS.md)
- 第三方许可证清单：[THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md)（Alpha.14 已把 `markdown` 标为直接依赖 rich layout/preview）
- 计划模板与历史计划：`plans/`、`archive/plans/`
- 交付报告：`reports/`（当前 Alpha.14 报告见 `reports/2026-12-20-alpha14-rich-reader.md`）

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

- **版本/产物/验证（Alpha.14 已交付，未 push/未发布）**：版本 `1.0.0-alpha.14+14`（核心 `1.0.0-alpha.14`）；`dist/` 已覆盖为 Alpha.14（`meowo-1.0.0-alpha.14-linux-x64.tar.gz` 42,040,726 B / SHA256 `ae3b4fb5f8a2a11e31fd4186f447321a1b164c866a3804d37690e7b3f4e2fbe2`；`meowo-1.0.0-alpha.14-android-arm64.apk` 32,616,106 B / SHA256 `4fe1a65174eb9b5657784ac622e675e391314cb89191da5cc2c5942de133fb60`；旧 Alpha.13 tar/apk 已移除，`SHA256SUMS` 更新且校验通过，`dist/README.md` 已重写；二进制 gitignored，发布提交跟踪 README+SHA 仅此）；`scripts/verify.sh --bench` exit 0：Android bridge/脚本语法通过、C++ Debug、CTest wrapper **1/1**、GTest **97/97、8 套件**、`flutter gen-l10n`、`flutter analyze` No issues found、Flutter **393/393（26 文件）**；Release 基准与压力 exit 0；Linux 8 秒冒烟 exit 124 无崩溃；Android APK 仅构建+静态校验（debug 签名，内部测试）。**Alpha.14 未在模拟器或真实 Android 设备运行**，真实 Android 设备未验证。Alpha.13 历史最终结果（2026-12-20：GTest 97/97、Flutter 309/309/24 文件、产物 41,952,924 B/32,419,410 B）、Alpha.12 历史结果（GTest 86/86、Flutter 278/278/23 文件、产物 41,932,542 B/32,342,950 B）与 Alpha.11 历史结果（GTest 83/83、Flutter 218/218/实际 20 文件；旧 21 文件记录为历史误差）仅作历史保留在 `testing.md` 历史章节/报告，不能作为 Alpha.14 结果。
- **Android/真机**：真实 Android 设备未验证；Alpha.14 未模拟器运行；`dist/` arm64 APK 仅构建+静态校验，未安装运行；APK 为 debug 签名仅内部测试，不能用于商店；Alpha.11 x86_64 审计模拟器关键阅读流程 E2E 仅历史（`testing.md` §5.4）；两模拟器均已停止，AVD/镜像/临时目录保留；基础掌拒仅活动笔/鼠标忽略 touch。
- **Windows** 工程与 Windows Ink 未实现；归档文档中的桌面承诺不代表已交付。
- **富 Markdown 渲染（Alpha.14）**：仅展示层，不支持 WYSIWYG/光标编辑、可点击链接/任务勾选、Markdown 图片/嵌入资产/网络、语法高亮、LaTeX、表格网格列、PDF 矢量/可选中文字层、自动适配文本框、旋转文字；普通大段纯文本仍走旧单 TextPainter 布局，极端内联/病态输入（>100k UTF-16 单元、深度 24、6000 块、span 8192、预解析守卫、解析异常）回退旧 `plainTextFromMarkdown` 纯文本；解析缓存进程内有界 LRU 24（>16000 单元不缓存）；Markdown 对话框预览 `softLineBreak: true` 有意差异；表格按行 ` | ` 扁平文本；原始 Markdown/几何/schema 不变；无新 l10n 文案；无真机/模拟器渲染性能测量。
- **连续滚动阅读（Alpha.14）**：仅书籍阅读模式、按宽度适配、只读呈现；无滚动缩放/平移/双击/捏合（缩放快捷键忽略）、无横屏双页/spread、无滚动内文本选择（Select Text/T 切回分页当前页）、无连续标注/编辑/绘制、无页内搜索命中精确滚动、无分页/无限画布滚动、无按文档独立布局/跨标签同步/自定义主题/离屏预录；锚点去抖 120 ms、窗口 60 ms，未缓存锚点返回/Annotate/切回分页需等待提交；`reader.layout` 仅全局 workspace settings（`paged`/`scroll`，缺失/损坏/未知→`paged`，不在 `.meowo` 快照/不加入 purge 清理/只读不写/写失败吞掉；受通用设置 ≤4096 字节约束）；默认分页不变；滚动独立矢量缓存 maxEntries 6/active≤5，分页仍 3；滚动流畅度/PSS 未在真机/模拟器测量。
- **阅读工作台/书内搜索（Alpha.11–Alpha.13 保留）**：结构化目录/实时文本层/选择/链接仅支持未加密矢量 PDF（`vector=svg`、`book_source` 0<size≤128 MiB）；EPUB、加密 PDF（含 owner-only）、>128 MiB PDF 使用 PNG 页面并返回 `vector_unavailable` 或不可用 `reason`，不尝试密码；**无 OCR**（扫描/图片页无文本层/搜索命中/选择）；不搜索批注/注释/表单、无跨页匹配；external URL 只显示/复制不自动打开。已存文本搜索回退仅扫描导入时保存的非笔记源页 `text_content`（≤256 KiB/页，NULL/非法 UTF-8 清理截断），仅 ASCII A–Z 大小写折叠、Unicode 空白/控制符折叠单空格、字面量 KMP 页内不重叠，不跨页、无正则/通配、不搜笔记页/正文/标题/作者/附件名/批注/注释/表单；回退 `quads: []` 无坐标/页内高亮；有文本零命中成功空结果，无存储文本 `vector_unavailable`（消息 `Book has no stored searchable text`）；矢量合格源打开/渲染失败保持原错误不静默回退；取消不返回部分命中。Page Text 显示导入时存储的 `text_content`（≤256 KiB/页，可能为空；含 raster/EPUB 导入提取文本，但不提供实时文本层/目录/链接）。
- **笔刷预设/最近颜色/异步附件（Alpha.13 保留）**：内置 4 个固定预设无自定义编辑；应用预设只改当前笔/荧光笔槽位 color/width，不切工具/曲线/历史/保存、不写最近颜色；`editor.recentColors` 工作区全局设置（≤8 个不透明色/≤256 B 紧凑 JSON v1），损坏宽容清空、只读不写、设置失败吞掉且不影响绘制/保存/历史/通知、非不透明色不记录/不持久化、不实时跨标签同步、不加入 purge 清理、不在 `.meowo` 快照；`openAsset` 临时目录 `meowo-open/<docId>/<uuid>/<safeName>` 无自动清理策略（明确延后）；附件面板只读不允许添加/删除；`listAssetsAsync` 只读 worker 允许，`deleteAssetAsync` 读只读前置拒绝；畸形资产响应 `bad_core`；`extractAssetAsync` 只读 worker 允许，同步 API 保留。
- **形状/样式/多选/背景（Alpha.12 保留）**：形状为普通折线 `StrokeElement`，无填充、无端点/手柄/顶点编辑、无虚线/阴影，箭头 retraced 折线；画布最小拖拽长度随缩放自适应（`max(2.0, 4.0/scale)`）且切页按页面身份取消预览/手势；文本字号控制器 clamp `4..200`、UI 滑杆 `8..72`；行高 `1..3`、透明度控制器与 UI 均 `0..1`（UI 百分比滑杆 20 档）；正文样式不支持 book 源页与 infinite（`body_no_book_source`）；book 源页背景不可改（`book_source_immutable`），仅笔记页可改；additive 套索并集（仅点选切换成员）；对齐 ≥2、分布 ≥3、z-order 仅所属图层内；无跨页多选/编组。
- **数据格式**：`.meowo` 与 workspace schema **仍为 v2**（无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind）；Alpha.12 形状/样式/背景均用既有字段；阅读进度与书签存于 workspace `settings` 的 `reading.<docId>`/`bookmarks.<docId>`，`editor.recentColors` 与 `reader.layout` 为全局设置键，均不在 `.meowo` 快照；损坏值宽容处理；只读不写；purge 后 best-effort 清理 `reading.*`/`bookmarks.*`，trash/restore 保留；`editor.recentColors`/`reader.layout` 不加入 purge 清理。旧 Alpha 工作区只自动归档，不做在线迁移；归档保留旧文档但新应用不会列出。
- **异步/缓存/只读**：页 LRU 16；阅读文本层 LRU 12；缩略图真 LRU 32（按页精确失效，仅 dispose 全清）；分页矢量页缓存有界总 3（active+retired，500 ms grace）；Alpha.14 滚动独立矢量缓存 maxEntries 6（active 期望 ≤5）；富 Markdown 解析 LRU 24（>16000 单元不缓存）；图片 LRU 48/128 MiB、解码并发限 4、lease pin、800 ms 延迟释放、优雅 dispose；`extractAssetAsync` 经只读 worker 复用 `extract_asset`（只读工作区允许；同步 `extractAsset` 保留在主线程）；`openAsset` 唯一 `meowo-open/<docId>/<uuid>/<safeName>` 尚无清理策略；原生 `asset_corrupt` 提取正/负路径由原生 GTest 覆盖（保留已有目标、清理临时文件），Dart 集成覆盖缺失/目录/符号链接/只读提取，未单独构造损坏 BLOB；原生 worker 只读回退在只读目录/文件带 `-wal/-shm` 旁文件时可能 `workspace_unavailable`（不丢 WAL 帧、不触碰 sidecar）；异步资料库目录 widget 测试用 `SyncCatalogRepository` 同步读取（生产为 worker）；`_workerWriteOps` 为 `add_asset_file`/`import_book`/`import_markdown`/`delete_asset`。
- **其他**：Markdown 对话框使用 `flutter_markdown`（`softLineBreak: true`），画布/导出/样式预览用 Alpha.14 共享富绘制；高亮画布 source-over 仅 Alpha.10 x86_64 模拟器历史复测（真机未复测）；核心部分警告/回退原因仍为历史兼容字符串，Dart 映射已知模式（含阅读/书签错误码与 `outline_load_failed` 等），未识别回退原因显示“Unknown reason”；未包含完整 AGPL 许可证文本（仅 `LICENSE` 通知），正式发布前需补齐；未做覆盖率/fuzz/独立安全审计；未做完整 TalkBack/键盘审计；不 push、不发布、不新开会话/模拟器。
- 详细手工验收清单见 [testing.md](testing.md)；Alpha.14 交接见 [HANDOFF.md](HANDOFF.md) 与 [Alpha.14 报告](reports/2026-12-20-alpha14-rich-reader.md)；Alpha.14 计划见 [plans/2026-12-20-alpha14-rich-reader.md](plans/2026-12-20-alpha14-rich-reader.md)；历史 Alpha.13 报告见 [Alpha.13 报告](reports/2026-12-20-alpha13-search-polish.md)；Alpha.12 历史报告见 [Alpha.12 报告](reports/2026-12-20-alpha12-study-pro.md)；Alpha.11 历史见 [Alpha.11 报告](reports/2026-12-19-alpha11-reading-studio.md)。
