# Meowo 文档中心（当前事实来源）

- 当前分支/基线：`feat/alpha11-reading-studio`（基线 Alpha.12 `f474fd4`；Alpha.12 链 `f79c07c` core、`409d2f2` app、`aeac5ca` docs、`f474fd4` release）；Alpha.13 已完成并本地提交：`ca65f51`（core：已存文本搜索回退与核心版本升级）、`e4a6d87`（app：Alpha.13 笔刷预设、最近颜色与异步附件）；docs/release 为随后分支 HEAD 本地提交（未 push、不发布）
- 当前版本：**`1.0.0-alpha.13+13`**（核心 `1.0.0-alpha.13`）；`dist/` 已覆盖为 Alpha.13 产物（旧 Alpha.12 二进制已移除，`dist/SHA256SUMS` 已更新且 `sha256sum -c` 通过，`dist/README.md` 已重写为 Alpha.13；二进制由 `.gitignore` 忽略，发布提交只跟踪 `dist/README.md` 与 `dist/SHA256SUMS`）
- 覆盖平台：Android arm64-v8a（Android 12+）、Linux x64；Windows 工程未实现
- 状态：**Alpha.13 Stored-Text Search & Polish 已交付并完成最终验证（`scripts/verify.sh --bench` exit 0）**。已交付：非矢量书籍已存文本书内搜索回退（`search_book_text` 可选 `mode:"vector"|"auto"`，`auto` 资格成立走向量路径并保留原错误，否则只读已打开源 DB 扫描非笔记源页 `text_content`；ASCII A–Z 折叠/Unicode 空白控制符折叠/KMP 字面量页内不重叠/256 KiB 截断/≤160 标量 ≤640 B snippet/200 命中 201 截断/取消不返回部分命中/无存储文本 `vector_unavailable`；响应成功与取消带 `mode`；不提取源资产/不建临时文件；Dart `BookSearchMode{vector,storedText}`、`BookSearchResult.mode`/`textOnly`/`toJson`、仓库发送 `mode:"auto"`；UI 移除搜索面板早期 `readerInfo.available` 门，内联 key `book-search-text-only-notice` + 导航 SnackBar `searchTextOnlyNotice`，空 quads 安全）、内置笔/荧光笔预设 `BrushPreset{fine,standard,bold,highlighter}` 与最近颜色 `core/editor_preferences.dart`（`editor.recentColors` 工作区全局设置，最多 8 个不透明色/≤256 UTF-8 字节紧凑 JSON v1，宽容解码/去重/截断，只读不写/设置失败吞掉不影响保存，颜色对话框按工具显示预设与最近颜色、48 px/Wrap/可滚动/await 后复核）、异步附件 `listAssetsAsync`/`deleteAssetAsync` 与严格响应解析 `parseAssetListResponse`/`validateDeleteAssetResponse`（`list_assets` 只读允许，`delete_asset` 加入 `_workerWriteOps` 只读仓库前置拒绝，原生仍校验；`AttachmentsSheet` generation/mounted/disposed/busy/opening 守卫、旧行保留、`save_failed` 阻止读取陈旧元数据、删除确认/复核/flush/竞态错误本地化；`meowo-open` 临时目录清理明确延后）。最终验证：Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **97/97、8 套件**（Workspace 21/DocumentStore 7/AssetStore 6/BookImport 11/BookExport 11/MupdfImport 3/MupdfExport 7/BookReader 31）；`flutter gen-l10n` 成功；`flutter analyze` **No issues found**；Flutter **309/309 All tests passed（24 个测试文件）**（新增 `editor_preferences_test`，扩展 study/reader 等测试）；Release 基准与压力复测 exit 0；Linux/Android 构建成功且 Android `--verify-only` 静态校验通过。schema **仍为 v2**（无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind）；无新增原生 op/C ABI/错误码；形状是普通 stroke 折线；`diffPage` 索引 upsert 契约不变；`reading.*`/`bookmarks.*`/`editor.recentColors` 在 workspace settings、不在 `.meowo` 快照（`editor.recentColors` 不加入 purge 清理）。
- 最终产物（`dist/`，本地构建，未 push/未发布）：Linux `dist/meowo-1.0.0-alpha.13-linux-x64.tar.gz` 41,952,924 B，SHA256 `ab3c959db34faba3f1129a89a2bc02bcc1e6c0c0b2e25bc6f256d07c26185818`（顶层 `meowo-1.0.0-alpha.13-linux-x64/bundle/meowo`；解压 `/tmp/opencode/meowo-alpha13-smoke` 后 8 秒冒烟 exit 124 正常超时无崩溃，仅 Impeller OpenGLESSDF 与无害 GTK 光标主题消息，日志 `/tmp/opencode/meowo-alpha13-smoke.log`；非完整人工交互验收）；Android `dist/meowo-1.0.0-alpha.13-android-arm64.apk` 32,419,410 B，SHA256 `f0314e462302b9b236c3b218ad44965fb7b70ce6720fb5b73e760ffe86d354af`（包名 `app.meowo`，versionCode 13/versionName 1.0.0-alpha.13，minSdk 31/targetSdk 36/compileSdk 36，仅 `arm64-v8a`；`libapp.so` 8,127,368 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,661,000 B；Android Debug 证书 DN `C=US,O=Android,CN=Android Debug`、SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`、SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`；`build_android_apk.sh --verify-only` 通过，**仅静态校验**）。旧 Alpha.12 tar/apk 已移除。
- Android/真机限制：**Alpha.13 未在 Android 模拟器或真实 Android 设备运行**；真实 Android 设备未验证（无设备）；`dist/` arm64 APK 仅构建+静态校验，未安装运行。**历史（仅 Alpha.11）**：Alpha.11 曾在 x86_64 审计模拟器用临时 x86_64 审计 APK 完成关键阅读流程 E2E（`testing.md` §5.4；非真机/非 `dist` arm64 APK）；Alpha.12/Alpha.11/Alpha.10 的模拟器、测试、基准、产物记录均为历史，不得用作 Alpha.13 结果；两模拟器均已停止，AVD/镜像/临时目录保留（清理见 `testing.md` §5.2）。APK 为 debug 签名仅内部测试；不 push、不发布。
- 历史基线：Alpha.12 `1.0.0-alpha.12+12`（2026-12-20 交付并验证，提交 `f79c07c`、`409d2f2`、`aeac5ca`、`f474fd4`；历史 GTest 86/86（8 套件）、Flutter 278/278（23 文件）；其基准/压力/产物见 `reports/2026-12-20-alpha12-study-pro.md` 与 `testing.md` 历史章节）；Alpha.11 `1.0.0-alpha.11+11`（2026-12-19 交付并验证，提交 `9cb3d9d`、`5a3b3aa`、`cbea2ad`；历史 GTest 83/83、Flutter 218/218（实际 20 个测试文件；旧 21 文件记录为历史误差，见 `testing.md` §1.2）、基准/压力/产物见 `reports/2026-12-19-alpha11-reading-studio.md` 与 `testing.md` 历史章节）；Alpha.10 `1.0.0-alpha.10+10`（2026-12-19 并行审计加固；历史见 `reports/2026-12-19-parallel-audit-hardening.md` 与 `reports/2026-12-19-alpha10-packaging-and-emulator-retest.md`）。当前 `dist/` 已不含 Alpha.12/Alpha.11/Alpha.10 二进制。
- 旧版规划、访谈与 Alpha.1–Alpha.8 文档已归档到 `archive/`；原全面重写计划与历史报告作为历史快照保留在 `plans/`、`reports/`；当前执行/验收以本目录当前文档与 Alpha.13 报告为准。

---

## 1. 阅读顺序

| 顺序 | 文档 | 内容 |
|---:|---|---|
| 1 | [HANDOFF.md](HANDOFF.md) | **交接入口**：分支/提交、Alpha.13 契约与已落地修复、文件地图、最终验证/产物、限制与模拟器清理 |
| 2 | [architecture.md](architecture.md) | 分层、模块职责、并发/只读/worker 只读回退、异步资产/目录/缓存、保存/导出/阅读工作台与已存文本搜索 |
| 3 | [format.md](format.md) | workspace 与 `.meowo` schema v2（Alpha.13 不变）、严格校验、不变量、形状/样式/背景的既有字段表示、settings `reading.*`/`bookmarks.*`/`editor.recentColors`、原子发布/归档 |
| 4 | [protocol.md](protocol.md) | C ABI（6 个函数）、严格请求/路径规则、只读白名单、`meowo_workspace_open_ex` worker 只读回退、全部核心操作与错误语义（无新增 op；`search_book_text` `mode`） |
| 5 | [ux.md](ux.md) | 界面结构、Alpha.13 笔刷预设/最近颜色/附件面板/书内搜索回退、Alpha.12 形状/样式/多选与排列/页面背景、阅读模式、输入/快捷键、无障碍、本地化、Android 文件桥/进程 |
| 6 | [testing.md](testing.md) | 自动门禁、Alpha.13 最终验证结果、测试覆盖（97 GTest / 309 Flutter）、最终基准/压力/产物、历史 Alpha.12/Alpha.11 数据、模拟器环境与真机清单 |
| 7 | [decisions.md](decisions.md) | 决策记录（D-036 起；**D-047 Alpha.13 Stored-Text Search & Polish 已交付**；D-046 Alpha.12 与 D-045 Alpha.11 为历史已交付决策） |
| 8 | [plans/2026-12-20-alpha13-search-polish.md](plans/2026-12-20-alpha13-search-polish.md) | Alpha.13 冻结契约 + 最终执行跟踪/偏差记录 |
| 9 | [reports/2026-12-20-alpha13-search-polish.md](reports/2026-12-20-alpha13-search-polish.md) | Alpha.13 交付报告：交付内容、最终门禁/基准/压力/产物、偏差与限制 |
| 10 | [plans/2026-12-19-alpha12-study-pro.md](plans/2026-12-19-alpha12-study-pro.md) / [reports/2026-12-20-alpha12-study-pro.md](reports/2026-12-20-alpha12-study-pro.md) | 历史：Alpha.12 冻结计划与交付报告 |
| 11 | [plans/2026-12-19-alpha11-reading-studio.md](plans/2026-12-19-alpha11-reading-studio.md) / [reports/2026-12-19-alpha11-reading-studio.md](reports/2026-12-19-alpha11-reading-studio.md) | 历史：Alpha.11 冻结计划与交付报告（含 x86_64 模拟器 E2E 记录） |
| 12 | [reports/2026-12-19-parallel-audit-hardening.md](reports/2026-12-19-parallel-audit-hardening.md) | 历史：8 路并行审计发现、修复、当时门禁/基准/压力/构建结果与未复测项 |
| 13 | [reports/2026-12-19-alpha10-packaging-and-emulator-retest.md](reports/2026-12-19-alpha10-packaging-and-emulator-retest.md) | 历史：Alpha.10 打包产物与 x86_64 模拟器复测记录 |
| 14 | [plans/2026-12-18-full-rewrite-v2.md](plans/2026-12-18-full-rewrite-v2.md) / [reports/2026-12-19-full-rewrite-delivery.md](reports/2026-12-19-full-rewrite-delivery.md) | 历史：全面重写计划与 Alpha.9 交付证据 |

## 2. 权威顺序

1. 负责人当前明确指令；
2. 本目录当前文档（`architecture/format/protocol/ux/testing/decisions`）；
3. 当前计划、报告与 `HANDOFF.md`（与代码/实测冲突时先报告并修正，不编造结果）；
4. `archive/` 中的历史文档与 Alpha.12/Alpha.11/Alpha.10 历史报告（不得作为 Alpha.13 当前实现/验证依据）；
5. 代码注释。

发现冲突时先更新文档/决策并报告，不静默改变语义。

## 3. 仓库入口

- 构建/运行/依赖：[根目录 README](../../README.md)
- AI/协作者规则：[AGENTS.md](../../AGENTS.md)
- 第三方许可证清单：[THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md)
- 计划模板与历史计划：`plans/`、`archive/plans/`
- 交付报告：`reports/`（当前 Alpha.13 报告见 `reports/2026-12-20-alpha13-search-polish.md`）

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

- **版本/产物/验证（Alpha.13 已交付，未 push/未发布）**：版本 `1.0.0-alpha.13+13`（核心 `1.0.0-alpha.13`）；`dist/` 已覆盖为 Alpha.13（`meowo-1.0.0-alpha.13-linux-x64.tar.gz` 41,952,924 B / SHA256 `ab3c959db34faba3f1129a89a2bc02bcc1e6c0c0b2e25bc6f256d07c26185818`；`meowo-1.0.0-alpha.13-android-arm64.apk` 32,419,410 B / SHA256 `f0314e462302b9b236c3b218ad44965fb7b70ce6720fb5b73e760ffe86d354af`；旧 Alpha.12 tar/apk 已移除，`SHA256SUMS` 更新且校验通过，`dist/README.md` 已重写；二进制 gitignored，发布提交跟踪 README+SHA 仅此）；`scripts/verify.sh --bench` exit 0：Android bridge/脚本语法通过、C++ Debug、CTest wrapper **1/1**、GTest **97/97、8 套件**、`flutter gen-l10n`、`flutter analyze` No issues found、Flutter **309/309（24 文件）**；Release 基准与压力 exit 0；Linux 8 秒冒烟 exit 124 无崩溃；Android APK 仅构建+静态校验（debug 签名，内部测试）。**Alpha.13 未在模拟器或真实 Android 设备运行**，真实 Android 设备未验证。Alpha.12 历史最终结果（2026-12-20：GTest 86/86、Flutter 278/278/23 文件、基准/压力/产物 41,932,542 B/32,342,950 B）与 Alpha.11 历史最终结果（2026-12-19：GTest 83/83、Flutter 218/218/实际 20 文件；旧 21 文件记录为历史误差）仅作历史保留在 `testing.md` 历史章节/报告，不能作为 Alpha.13 结果。
- **Android/真机**：真实 Android 设备未验证；Alpha.13 未模拟器运行；`dist/` arm64 APK 仅构建+静态校验，未安装运行；APK 为 debug 签名仅内部测试，不能用于商店；Alpha.11 x86_64 审计模拟器关键阅读流程 E2E 仅历史（`testing.md` §5.4）；两模拟器均已停止，AVD/镜像/临时目录保留；基础掌拒仅活动笔/鼠标忽略 touch。
- **Windows** 工程与 Windows Ink 未实现；归档文档中的桌面承诺不代表已交付。
- **阅读工作台/书内搜索**：结构化目录/实时文本层/选择/链接仅支持未加密矢量 PDF（`vector=svg`、`book_source` 0<size≤128 MiB）；EPUB、加密 PDF（含 owner-only）、>128 MiB PDF 使用 PNG 页面并返回 `vector_unavailable` 或不可用 `reason`，不尝试密码；**无 OCR**（扫描/图片页无文本层/搜索命中/选择）；不搜索批注/注释/表单、无跨页匹配；external URL 只显示/复制不自动打开。Alpha.13 **已存文本搜索回退**仅用于搜索引擎无法走矢量路径的书籍：扫描导入时保存的非笔记源页 `text_content`（≤256 KiB/页，NULL/非法 UTF-8 清理截断），仅 ASCII A–Z 大小写折叠、Unicode 空白/控制符折叠单空格、字面量 KMP 页内不重叠，不跨页、无正则/通配、不搜笔记页/正文/标题/作者/附件名/批注/注释/表单；回退 `quads: []` 无坐标/页内高亮；有文本零命中成功空结果，无存储文本 `vector_unavailable`（消息 `Book has no stored searchable text`）；矢量合格源打开/渲染失败保持原错误不静默回退；取消不返回部分命中。Page Text 显示导入时存储的 `text_content`（≤256 KiB/页，可能为空；含 raster/EPUB 导入提取文本，但不提供实时文本层/目录/链接）。
- **笔刷预设/最近颜色/异步附件（Alpha.13）**：内置 4 个固定预设无自定义编辑；应用预设只改当前笔/荧光笔槽位 color/width，不切工具/曲线/历史/保存、不写最近颜色；`editor.recentColors` 工作区全局设置（≤8 个不透明色/≤256 B 紧凑 JSON v1），损坏宽容清空、只读不写、设置失败吞掉且不影响绘制/保存/历史/通知、非不透明色不记录/不持久化、不实时跨标签同步、不加入 purge 清理、不在 `.meowo` 快照；`openAsset` 临时目录 `meowo-open/<docId>/<uuid>/<safeName>` 无自动清理策略（明确延后）；附件面板只读不允许添加/删除；`listAssetsAsync` 只读 worker 允许，`deleteAssetAsync` 读只读前置拒绝；畸形资产响应 `bad_core`；`extractAssetAsync` 只读 worker 允许，同步 API 保留。
- **形状/样式/多选/背景（Alpha.12 保留）**：形状为普通折线 `StrokeElement`，无填充、无端点/手柄/顶点编辑、无虚线/阴影，箭头 retraced 折线；画布最小拖拽长度随缩放自适应（`max(2.0, 4.0/scale)`）且切页按页面身份取消预览/手势；文本字号控制器 clamp `4..200`、UI 滑杆 `8..72`；行高 `1..3`、透明度控制器与 UI 均 `0..1`（UI 百分比滑杆 20 档）；正文样式不支持 book 源页与 infinite（`body_no_book_source`）；book 源页背景不可改（`book_source_immutable`），仅笔记页可改；additive 套索并集（仅点选切换成员）；对齐 ≥2、分布 ≥3、z-order 仅所属图层内；无跨页多选/编组。
- **数据格式**：`.meowo` 与 workspace schema **仍为 v2**（无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind）；Alpha.12 形状/样式/背景均用既有字段；阅读进度与书签存于 workspace `settings` 的 `reading.<docId>`/`bookmarks.<docId>`，Alpha.13 `editor.recentColors` 为全局设置键，均不在 `.meowo` 快照；损坏值宽容处理；只读不写；purge 后 best-effort 清理 `reading.*`/`bookmarks.*`，trash/restore 保留；`editor.recentColors` 不加入 purge 清理。旧 Alpha 工作区只自动归档，不做在线迁移；归档保留旧文档但新应用不会列出。
- **异步/缓存/只读**：页 LRU 16；阅读文本层 LRU 12；缩略图真 LRU 32（按页精确失效，仅 dispose 全清）；矢量页缓存有界总 3（active+retired，500 ms grace）；图片 LRU 48/128 MiB、解码并发限 4、lease pin、800 ms 延迟释放、优雅 dispose；`extractAssetAsync` 经只读 worker 复用 `extract_asset`（只读工作区允许；同步 `extractAsset` 保留在主线程）；`openAsset` 唯一 `meowo-open/<docId>/<uuid>/<safeName>` 尚无清理策略；原生 `asset_corrupt` 提取正/负路径由原生 GTest 覆盖（保留已有目标、清理临时文件），Dart 集成覆盖缺失/目录/符号链接/只读提取，未单独构造损坏 BLOB；原生 worker 只读回退在只读目录/文件带 `-wal/-shm` 旁文件时可能 `workspace_unavailable`（不丢 WAL 帧、不触碰 sidecar）；异步资料库目录 widget 测试用 `SyncCatalogRepository` 同步读取（生产为 worker）。
- **其他**：Markdown 预览使用 `flutter_markdown` 基础渲染；高亮画布 source-over 仅 Alpha.10 x86_64 模拟器历史复测（真机未复测）；核心部分警告/回退原因仍为历史兼容字符串，Dart 映射已知模式（含阅读/书签错误码与 `outline_load_failed` 等），未识别回退原因显示“Unknown reason”；未包含完整 AGPL 许可证文本（仅 `LICENSE` 通知），正式发布前需补齐；未做覆盖率/fuzz/独立安全审计；未做完整 TalkBack/键盘审计；不 push、不发布、不新开会话/模拟器。
- 详细手工验收清单见 [testing.md](testing.md)；Alpha.13 交接见 [HANDOFF.md](HANDOFF.md) 与 [Alpha.13 报告](reports/2026-12-20-alpha13-search-polish.md)；Alpha.13 计划见 [plans/2026-12-20-alpha13-search-polish.md](plans/2026-12-20-alpha13-search-polish.md)；历史 Alpha.12 报告见 [Alpha.12 报告](reports/2026-12-20-alpha12-study-pro.md)；Alpha.11 历史见 [Alpha.11 报告](reports/2026-12-19-alpha11-reading-studio.md)。
