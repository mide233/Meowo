# 测试与验收（Testing）

> 当前验收版本为 **Alpha.18（`1.0.0-alpha.18+18`，核心 `1.0.0-alpha.18`）**：`scripts/verify.sh --bench` exit 0（Android bridge 静态校验通过、C++23 零告警、CTest 1/1、GTest **126/126、9 套件**、`flutter analyze` No issues found、Flutter **532/532、33 文件**）；Release 基准 `save_single_element_avg_ms` 5.22 ms / 峰值 RSS 139.42 MiB，120 MiB PDF 零拷贝 SVG 渲染 195.29 ms / 峰值 RSS 13.51 MiB；Linux 8 秒 `xvfb-run` 冒烟 exit 124 无崩溃；已在 **Pixel 3 XL（Android 15 / API 35，arm64-v8a）** 安装精确 `dist/` APK 完成端到端验证且 logcat 零严重错误（详见 [Alpha.18 报告](reports/2026-12-20-alpha18-audit-refactor-upgrade.md)）。后续自 Alpha.19 起，将在 devcontainer 内依托已探明的 `/dev/kvm` 与 `sdkmanager`/`avdmanager` 引入 **Android 平板 AVD 审计流水线**（临时 x86_64 审计 APK，不改变 `dist/` 仅 arm64 契约），与 Pixel 3 XL 手机真机互补验证（见 D-054 与 [Alpha.19+ 路线图](plans/2026-12-20-alpha19-plus-master-roadmap.md)）。
>
> 历史基线记录（Alpha.17 及更早版本，保留参考）：Alpha.17（`1.0.0-alpha.17+17`）GTest 123/123、Flutter 513/513（31 文件）与 Pixel 3 XL 真机两轮 E2E（见 §7 与 [Alpha.17 真机验证报告](reports/2026-12-20-alpha17-real-device-verification.md)）；Alpha.16–Alpha.10 结果均标为历史。

## 1. 自动化门禁

统一入口：

```bash
scripts/verify.sh          # 校验 Android 文件桥静态约束 + scripts/test_all.sh
scripts/verify.sh --bench  # 额外运行 Release 基准
```

`scripts/verify.sh` 只接受 `--bench`（未知参数报错退出），先运行 `python3 scripts/check_android_bridge.py`，再执行 `scripts/test_all.sh`：

1. `scripts/build_core_linux.sh Debug`（CMake + Ninja，需 `.tools/mupdf` 或 `MEOWO_MUPDF_ROOT`）
2. `ctest --test-dir packages/meowo_core/native/build --output-on-failure`
3. `flutter gen-l10n`
4. `flutter analyze`（必须零问题）
5. `MEOWO_CORE_LIB=... flutter test`

### 1.0 Alpha.17 最终结果（2026-12-20，`scripts/verify.sh --bench` exit 0，Linux x64 本机）

- Android bridge 静态校验（`python3 scripts/check_android_bridge.py`，既有 staged 清理断言保持）与脚本 `bash -n` 通过；日志 `/tmp/opencode/alpha17-verify.log`。
- C++ Debug 构建成功；CTest wrapper **1/1** 通过；直接 GTest **123/123 tests、9 suites**（`998e4b7` 新增 `MarkdownExport` **15 用例**）：
  - Workspace **26**、DocumentStore **7**、AssetStore **6**、BookImport **11**、BookExport **11**、MupdfImport **3**、MupdfExport **7**、BookReader **37**、**MarkdownExport 15**。
  - Alpha.17 新增原生用例（`tests/markdown_export_test.cpp`，`MarkdownExport` 15）：分页文档确定性 Markdown 输出；最小空标题与 infinite 纯标题；目标安全/overwrite/错误与损坏清理；只读句柄与 worker 只读回退导出且不写资料库/文档/设置；多页流式输出字节数准确；独占临时打开保留预存文件（预存文件/符号链接/目录冲突不被删除）；严格 `body_json` 拒绝（空/数组/非字符串 markdown/畸形）并保留旧目标；畸形 `page_index` 拒绝（文本/实数/负/INT64_MAX/缺口/重复）；纯空白可见文本框计数但不输出；文本坐标缺失/null 默认 40 与非法类型拒绝；ABI 非法 UTF-8 请求字段拒绝；书籍元数据/围栏源文本/零标注源页省略；书笔记页与空白源文本确定性；书籍源文本 256 KiB UTF-8 边界截断；书籍元数据单数页数/EPUB 格式。覆盖 `overwrite=false` 目录/符号链接/FIFO 保留、预存临时路径保留、请求未知字段/缺失/错误类型/NUL/非法 ID `bad_request`、缺失文档 `document_not_found`、缺失父目录 `target_directory_missing`、发布失败保留旧目标等。
- `flutter gen-l10n` 成功（新增 2 键）；`flutter analyze` **No issues found**。
- Flutter **513/513 All tests passed，31 个测试文件**：
  - 新增 `bookmarks_markdown_test.dart`（6 用例：精确排序/去重/跳过孤儿输出、空/空白标题回退 `untitled`、空列表与仅孤儿返回 `''`、标点转义与 CR/LF/CRLF/U+2028/U+2029 规范化、空白标签省略后缀、同页索引稳定排序）；`export_markdown_test.dart`（2 用例：真实 FFI 异步 `exportMarkdown` 输出内容/覆盖/目标安全/缺失文档/缺失父目录/目录/符号链接拒绝，只读仓库导出且零写入）；`export_markdown_menu_test.dart`（1 用例：编辑器顶栏导出菜单与阅读器 More 菜单展示 `exportMarkdown` 入口）；`export_scope_test.dart` 追加 `notesMarkdownFileName` 标题净化/回退单测（文件内共 15 用例）；`l10n_test.dart` 覆盖 2 新键 en/zh 与生成一致（2 用例）。
  - 扩展 `reader_controller_test.dart`（Alpha.17 +1 覆盖，共 48 用例）；`reader_ui_test.dart`（**102 用例**）：BookSearchSheet 活动行打开/步进/同索引重选自动可见、无关通知/手动滚动不干扰、保存失败保留内联错误；`ReaderSearchMatchBar` 各状态文案/禁用/清除、面板打开隐藏、已存文本仅信息图标 + 单语义 + 成功 SnackBar 无可见重复、保存失败走保存失败提示/非保存失败通用错误、360×800@200% 与横屏/滚动模式/文本选择条共存/隐藏 chrome 焦点语义排除、SnackBar 边距不与搜索条重叠（典型与 200%）、只读零写入；分页 `revealPagePoint` 缩放 ≥2× 居中/静态 Picture 计数不变/不可用匹配不改视口/跨笔记页/滚动或非阅读不触发；书签复制 Markdown 成功/失败内联/空列表隐藏/只读零写入/编辑标签与删除后状态重置/200% 与横屏。
- 版本与提交：`1.0.0-alpha.17+17` / 核心 `1.0.0-alpha.17`；分支 `feat/alpha11-reading-studio`，基线 Alpha.16 `f1f1f4c`；代码提交 `998e4b7`（core：只读 Markdown 导出 + 版本，7 文件 +1,797/-3）、`eac1240`（app：搜索闭环/书签复制/Markdown 导出接线，23 文件 +2,754/-51）；docs `d868457`、release `7ca9ed9` 为随后分支 HEAD 本地提交（未 push、未发布）；真机验证在 `7ca9ed9` 后无源码/产物改动。
- **Alpha.17 已在 Google Pixel 3 XL（Android 15 / API 35，arm64-v8a）真实设备安装精确 `dist/` APK 并完成两轮（核心 + exhaustive）真机 E2E 验证及 PDF 自定义页码标签/资料库 Recently opened 排序/收藏/文件夹/回收站/设置语言主题补验**（第一轮：搜索闭环/持久条/分页定位/连续滚动选择/书签复制/`export_markdown` 与 Android SQLite JSON1 运行期/富 Markdown/手指笔迹矩形形状撤销重做与冷启动持久化/附件 FileProvider/1 页 PDF 导出/历史资料库片段；第二轮：内部/外部链接安全弹窗与复制、书签编辑/移除/空态、6-chip PDF 范围 UI/Current 页导出 18,818 B、PNG 10,826 B、`.meowo` 98,304 B SQLite v2、页面导航器跳转/过滤/插入笔记页/背景改点阵/复制/删除确认/笔记页拖拽重排、矩形/荧光笔/颜色预设/最近颜色/压感曲线设置对话框/橡皮擦除与撤销、文本框/正文/样式/适应文本框、200% 字体+横屏/竖屏人工回归；后续补验：受控 2 页 `/PageLabels` PDF `i`→`Ch.5`、Recently opened 3 文档排序与默认最近修改恢复、收藏 Favorites 过滤 1 文档、新建 `DeviceFolder`/移动/移入回收站/恢复（folder chip 0→1、Trash 空态/All 3 文档）、设置 English/Dark 即时切换与恢复跟随系统中文界面；证据本地 `/tmp/opencode/meowo-device/`，`shots/01..80.png`，详见 §7 与 [真机验证报告](reports/2026-12-20-alpha17-real-device-verification.md)）；**x86_64 Android 模拟器未运行 Alpha.17**；其它品牌/OEM/Android 版本（含 Android 16/API 36）未验证；真机未覆盖云盘/其它 SAF provider/系统分享/其它 viewer、PDF 重复名报告/取消、多页范围 custom/annotated/notes/bookmarked 子集提交、PDF 自定义页码标签非受控/畸形边界（仅自动测试）、书签复制失败路径、滚动选择反向/多行/手柄、附件未引用删除/竞态、压感主动笔/悬停/完整掌拒、资料库其它排序模式（最近创建/标题 A–Z）、文件夹重命名/删除、永久删除/清空回收站 purge、设置重启持久化及 locale/theme 组合、长时稳定性性能 PSS/发热及系统剪贴板原始内容独立读回等（见真机报告 §4）；已知次要观察（未修复）：200% 竖屏资料库双标签最右关闭按钮轻微裁切、正文样式自定义色块 a11y 命名；Android 7 天清理仅静态断言 + Dart 测试、Kotlin 未运行期验证；Linux 仅 8 秒冒烟（exit 124 无崩溃）。Alpha.16/Alpha.15/Alpha.14/Alpha.13/Alpha.12 历史均未在 Android 模拟器或真实 Android 设备运行；Alpha.11 x86_64 审计模拟器 E2E（§5.4）仅历史，不覆盖 Alpha.17。
- 测试分布说明：Widget 测试保持 `test_helpers.dart` 的 `SyncCatalogRepository` 同步目录读取、no-op `openTempSweep` 注入；Alpha.17 搜索/书签/导出测试使用严格 fake repository、真实临时文档/FFI 或合成控制器状态与剪贴板 mock，不新增网络或大文件夹具；真实 FFI `export_markdown`/只读导出路径由 `export_markdown_test.dart` 覆盖，原生目标/内容/安全边界由 `markdown_export_test.cpp` 覆盖。
- **独立审查/测试闭环（Alpha.17）**：独立只读 UI 审查（`ses_d6d7febb1ffeBxs7qEQdzRG8Go`）无 P0/P1；P2/P3 由 UI agent 修复并补测：SnackBar 与持久搜索条重叠（底部栈实测边距 + 几何测试）、书签复制状态在成功编辑标签/删除后重置（+ 测试）、`Tooltip(excludeFromSemantics: true)` 防止重复读屏语义、空白书签标签省略后缀；补充保存失败导航视口不变、跨笔记页跨页定位、滚动模式持久搜索条、复制状态重置与 200%/横屏布局测试。模态 sheet 内 SnackBar 位于 sheet 后方与既有 PageTextSheet 一致，保留为设计说明。独立原生审查（`ses_d6d7963bdffeYUhwbR6JY9ziBU`）无 P0/P1/P2；P3 由 native agent 修复并补测：临时文件清理所有权仅覆盖自身创建的临时文件（预存文件/符号链接/目录冲突保留）、严格 `body_json`（空/数组/非字符串/畸形拒绝且保留旧目标）、严格连续整数 `page_index`（拒绝 INT64_MAX/缺口/重复）、内存/空白文本框语义测试、非法 UTF-8 请求字段、`overwrite=false` 目录/符号链接/FIFO、256 KiB UTF-8 边界、单数/EPUB 元数据、x/y 默认与非法类型；最终原生 `MarkdownExport` 15 用例。最终全量 `513/513` 门禁通过，以 §1.0 与 §2/§3 为准。

### 1.0.1 历史 Alpha.16 最终结果（2026-12-21，`scripts/verify.sh --bench` exit 0，Linux x64 本机；历史，不覆盖 Alpha.17）

- Android bridge 静态校验（`python3 scripts/check_android_bridge.py`，既有 staged 清理断言保持）与脚本 `bash -n` 通过；日志 `/tmp/opencode/alpha16-verify.log`。
- C++ Debug 构建成功；CTest wrapper **1/1** 通过；直接 GTest **108/108 tests、8 suites**（`12c1d5d` 新增 11 用例）：
  - Workspace **26**（+5）、DocumentStore **7**、AssetStore **6**、BookImport **11**、BookExport **11**、MupdfImport **3**、MupdfExport **7**、BookReader **37**（+6）。
  - Alpha.16 新增原生用例覆盖：`includeSnippets` 默认 false/非法 bool（含空查询）`bad_request`、trim 查询/≤1024 字节/标题回显跳过/8 MiB 行/字面 ASCII 折叠与 LIKE 字面/标量空白折叠/无 NUL/UTF-8 清理/≤160 标量 ≤640 字节居中/只读与 worker、无 flag 省略键；`pageLabels` 合格矢量 PDF 读取/默认十进制→`[]`/异常或控制或超长回退/有界 `/PageLabels` 预检/畸形环深过大跳过/加密 EPUB raster 大源 `[]`/outline 语义不变/旧客户端兼容。
- `flutter gen-l10n` 成功（新增 4 键）；`flutter analyze` **No issues found**。
- Flutter **486/486 All tests passed，28 个测试文件**：
  - 新增 `export_scope_test.dart`（纯 `PdfExportScope`/`resolvePdfExportScope` 覆盖全部 6 范围、排序去重、越界忽略、空范围、custom 解析错误透传、对话框 6 chips 标签/计数/零计数禁用/custom 可用/选择输出/取消/空提交错误/不可变快照/readOnly/360×800@200%/横屏/语义/新 ARB 键）。
  - 扩展 `models_test.dart`（`DocumentSearchSnippet`/`DocumentSummary.snippets` 缺失/null、≤3、非空 match、不可变、序列化/严格拒绝畸形）、`core_integration_test.dart`（真实 FFI `includeSnippets`/只读/畸形响应 `bad_core`）、`workspace_library_test.dart`（`catalogQuery`/`snippetsActive`/陈旧/错误/加载/合并）、`library_ui_progress_test.dart`（片段 `Text.rich` 高亮/隐藏标题/非激活隐藏/网格 `snippetsActive` 高度/只读/360@200%/横屏）、`reader_models_test.dart`（`pageLabels` 缺失/null、长度 0 或 pageCount、>5000 拒绝、非字符串/畸形 `FormatException`、toJson）、`reader_controller_test.dart`（规范化/不成对 UTF-16/C0-C1 控制/空白/重复/不可见字符拒绝与可见内部空白/emoji ZWJ 保留/源到文档映射/笔记页/刷新/错误/unavailable/dispose/只读零额外调用/`maybeAutoLoadReaderInfo`/兼容旧无 labels）、`reader_integration_test.dart`（真实 FFI 合格 PDF PageLabels 自定义与默认回退）、`reader_ui_test.dart`（分页+滚动底栏页码 token、滚动 tile 语义、页面导航器视觉/语义、书签行、搜索分组、目录尾部、编辑器页码、Annotate/非阅读模式自动加载、只读、数字跳转/资料库保持数字、360×800@200%/横屏）、`l10n_test.dart`（4 新键 en/zh 一致与生成）。
- 版本与提交：`1.0.0-alpha.16+16` / 核心 `1.0.0-alpha.16`；分支 `feat/alpha11-reading-studio`，基线 Alpha.15 `9e5c794`；代码提交 `12c1d5d`（core：资料库搜索片段与 PDF 页码标签 + 版本，7 文件 +1,584/-5）、`1bd00ff`（app：片段 UI、页标签展示与导出范围，32 文件 +4,176/-206，新建 `reader_page_labels.dart`/`pdf_export_scope.dart`/`export_scope_test.dart`）；docs/release 为随后分支 HEAD 本地提交（未 push、未发布）。
- **Alpha.16 未在 Android 模拟器或真实 Android 设备运行**；真实 Android 设备未验证（无设备）；Android 7 天清理仅静态断言 + Dart 测试，Kotlin 清理未运行期验证；`dist/` arm64 APK 仅构建+静态校验，未安装运行。Alpha.15/Alpha.14/Alpha.13/Alpha.12 亦未在 Android 模拟器或真实设备运行；Alpha.11 x86_64 审计模拟器 E2E（§5.4）仅历史，不覆盖 Alpha.16/Alpha.17。
- 测试分布说明：Widget 测试保持 `test_helpers.dart` 的 `SyncCatalogRepository` 同步目录读取、no-op `openTempSweep` 注入；Alpha.16 片段/页标签/导出范围测试使用严格 fake repository/真实临时 PDF 夹具/合成页面摘要/Widget 测试，不新增网络或大文件夹具；真实 FFI 片段/页标签路径由 `core_integration_test.dart`/`reader_integration_test.dart` 覆盖。
- **独立审查/测试闭环（Alpha.16）**：独立只读审查未发现 P0/P1/P2，仅 P3 并全部修复：P3-1 `maybeAutoLoadReaderInfo` 去除 `readerMode` 条件，使 Annotate/非阅读模式页面导航器等也自动加载页码标签（`reader_ui_test` 增补 Annotate 模式回归）；P3-2 `normalizeReaderPageLabel` 增加 `_hasVisibleLabelRune` 拒绝仅不可见字符标签（空白/零宽/BOM/双向控制等）并保留可见内容内空白/emoji ZWJ（`reader_controller_test` 补测）；P3-3 资料库网格额外高度仅在 `snippetsActive` 时增加（`library_ui_progress_test` 补测）；文档小问题同轮修正。最终全量 `486/486` 门禁通过，以 §1.0 与 §2/§3 为准。

### 1.1 历史版本最终结果（不是 Alpha.17 结果）

**历史 Alpha.16（2026-12-21，`scripts/verify.sh --bench` exit 0；已被 Alpha.17 取代）**：GTest 108/108（8 套件，新增 11 用例）、Flutter 486/486（28 文件，新增 `export_scope_test.dart` 并扩展 9 文件）、Android bridge/脚本通过、`flutter analyze` No issues found、Release 基准/压力 exit 0、Linux/Android 构建与 Android `--verify-only` 通过；产物 Alpha.16 Linux 42,099,227 B / Android 32,694,042 B；未在 Android 模拟器或真实设备运行。代码提交 `12c1d5d`（core，7 文件 +1,584/-5）、`1bd00ff`（app，32 文件 +4,176/-206），基线 Alpha.15 `9e5c794`；详见 [Alpha.16 报告](reports/2026-12-21-alpha16-library-labels-export.md) 与 [Alpha.16 计划](plans/2026-12-21-alpha16-library-labels-export.md)。

**历史 Alpha.15（2026-12-20，`scripts/verify.sh --bench` exit 0；已被 Alpha.16/Alpha.17 取代）**：

- Android bridge 静态校验（含新增 staged 清理断言）与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper 1/1；直接 GTest **97/97（8 套件：Workspace 21/DocumentStore 7/AssetStore 6/BookImport 11/BookExport 11/MupdfImport 3/MupdfExport 7/BookReader 31）**（Alpha.15 未改原生功能/测试，仅版本字符串）；`flutter gen-l10n`（仅 `fitTextBox`）；`flutter analyze` No issues found；Flutter **442/442（27 个测试文件，新增 `open_temp_cleanup_test.dart` 并扩展 reader/study/l10n/performance_foundation 测试）**；`dist/` 当时覆盖为 Alpha.15（Linux 42,075,501 B / Android 32,681,646 B）；**未在模拟器/真机运行**。代码提交 `f6af1f8`（core）、`e5f546f`（app，26 文件 +6,495/-122）；docs/release 为随后本地提交，仓库 HEAD 基线为 `9e5c794`，详见 [Alpha.15 报告](reports/2026-12-20-alpha15-scroll-polish.md) 与 [Alpha.15 计划](plans/2026-12-20-alpha15-scroll-polish.md)。历史数字不替代 Alpha.16。

**历史 Alpha.14（2026-12-20，`scripts/verify.sh --bench` exit 0）**：

- Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper 1/1；GTest **97/97（8 套件）**（Alpha.14 未改原生代码）；`flutter gen-l10n` 成功；`flutter analyze` No issues found；Flutter **393/393（26 个测试文件，新增 `markdown_text_test.dart`/`reader_scroll_test.dart` 并扩展 reader/audit_ui_dialog/l10n/performance_foundation 测试）**；Release 基准与压力复测 exit 0；Linux/Android 构建成功且 Android `--verify-only` 静态校验通过；旧 Alpha.13 二进制移除、`dist/` 当时覆盖为 Alpha.14（Linux 42,040,726 B / Android 32,616,106 B）；**未在模拟器/真机运行**。
- 代码提交 `62c6b49`（core：核心版本升级）、`1032985`（app：富 Markdown 渲染与连续滚动阅读，26 文件 +10,080/-137）；docs/release 提交 `fc4c628`/`80c48bb`。详细证据与产物见 [Alpha.14 报告](reports/2026-12-20-alpha14-rich-reader.md) 与 [Alpha.14 计划](plans/2026-12-20-alpha14-rich-reader.md)。
- Alpha.14 独立审查闭环：R（富 Markdown）修复病态输入解析/布局成本（预解析守卫 + 纯段落 O(n) + span 预算 + LRU）、列表单行 gutter/仅块列表父 marker/未引用 footnote 按字面保留、`StringBuffer` 合并/测试缺口/文本样式预览宽度溢出，R 聚焦回归 86 通过；S（连续滚动）修复远跳/初始恢复构造中间 tiles/整本页加载、短宽页最后页不可达/Next 振荡、自动重试循环/Retry 与直接加载缺资产、离开滚动未调度分页资源/向量/滚动中编辑快捷键/切 tab/dispose 丢锚点/系统返回仅 best-effort、滚动 API 守卫/进入前 flush 契约/竞态与 mounted 守卫，S 聚焦回归 155/155 通过；均 analyze 干净。历史 393/393 不替代 Alpha.15 442/442 或 Alpha.16 486/486。

**历史 Alpha.13（2026-12-20，`scripts/verify.sh --bench` exit 0）**：

- Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper 1/1；GTest **97/97（8 套件：Workspace 21、BookReader 31，Alpha.13 新增 11）**；`flutter gen-l10n` 成功；`flutter analyze` No issues found；Flutter **309/309（24 个测试文件，新增 `editor_preferences_test.dart` 并扩展 study/reader 测试）**；Release 基准与压力复测 exit 0；Linux/Android 构建成功且 Android `--verify-only` 静态校验通过；旧 Alpha.12 二进制移除、`dist/` 覆盖为 Alpha.13；**未在模拟器/真机运行**。
- 代码提交 `ca65f51`（core：已存文本搜索回退与核心版本升级）、`e4a6d87`（app：笔刷预设、最近颜色与异步附件）；docs/release 提交 `6e3f71b`/`7a3d064`。详细证据与产物见 [Alpha.13 报告](reports/2026-12-20-alpha13-search-polish.md) 与 [Alpha.13 计划](plans/2026-12-20-alpha13-search-polish.md)。

**历史 Alpha.12（2026-12-20，`scripts/verify.sh --bench` exit 0）**：

- bridge/脚本语法通过；C++ Debug；CTest wrapper 1/1；GTest **86/86（8 套件：Workspace 21、DocumentStore 7、AssetStore 6、BookImport 11、BookExport 11、MupdfImport 3、MupdfExport 7、BookReader 20）**；`flutter gen-l10n`；`flutter analyze` No issues found；Flutter **278/278（23 个测试文件，新增 study_geometry_test/study_controller_test/study_ui_test）**；基准/压力/产物见 [Alpha.12 报告](reports/2026-12-20-alpha12-study-pro.md)。

**历史 Alpha.11（2026-12-19，`scripts/verify.sh --bench` exit 0）**：

- bridge/脚本语法通过；C++ Debug；CTest wrapper 1/1；GTest **83/83（8 套件：Workspace 18、BookReader 20，新增 book_reader_test 20）**；`flutter gen-l10n`；`flutter analyze` No issues found；Flutter **218/218（实际 20 个测试文件；旧文档“21 文件”为历史记录误差）**；`reader_ui_test` 36（含 UI 审查收尾 15 个聚焦测试）；历史产物见 [Alpha.11 报告](reports/2026-12-19-alpha11-reading-studio.md)。

**历史 Alpha.10（2026-12-19）**：`scripts/verify.sh` exit 0：GTest/CTest 63/63（7 套件）、analyze 零问题、Flutter 86/86、bridge 通过；模拟器复测见 §5.3 与 [Alpha.10 报告](reports/2026-12-19-parallel-audit-hardening.md)/[打包复测报告](reports/2026-12-19-alpha10-packaging-and-emulator-retest.md)。

### 1.2 C++ 测试分布（`packages/meowo_core/native/tests/`；Alpha.17 最终 123 用例/9 套件）

| 文件（Alpha.17 用例数） | 覆盖 |
|---|---|
| `workspace_test.cpp`（**26**；Alpha.16 历史新增 5 用例，Alpha.15 历史 21） | 文档生命周期/文件夹/批量/回收站、设置/搜索/目录重建、标题 UTF-8 安全截断、只读第二实例、旧工作区归档、快照导出与覆盖保护、非法 UTF-8/深层 JSON/序列化错误码、严格字段类型与 NUL 路径、同句柄并发 invoke、忙碌探测不归档、worker 不创建/归档、归档含 journal 与失败回滚、purge/empty_trash 删除失败保留 catalog/文件、损坏文档保留 catalog 元数据、只读目录/WAL 文档读取、导出目标拒绝目录/符号链接与相对路径、发布失败保留旧目标与 no-replace；Alpha.12 历史新增 3：只读目录下 worker 回退严格只读（读取/提取可用、写操作 `workspace_read_only`、不改文件/不产生 `-wal/-shm`/不归档）、可写工作区 worker 仍可写、缺失/损坏/缺失 documents/被占用工作区保留错误码且不创建/归档；Alpha.16 历史新增 5（`includeSnippets`）：默认 false 无 `snippets` 键与非法非 bool（含空查询）`bad_request`、trim 查询非空 + ≤1024 字节生成居中片段（跳过 `title+"\\n"` 回显/8 MiB 行无片段/超长查询仍匹配无片段/LIKE 字面 `%`/`_`/`\\`、ASCII 折叠非 ASCII 精确、空白/控制折叠、FFFD/无 NUL、≤160 标量/≤640 字节、保留大小写）、无 flag 旧响应兼容、只读与 worker 可用且不建临时文件/打开页 DB |
| `document_store_test.cpp`（7） | 实体批次保存/更新/删除、顺序不变量、层上限、分页/无限页/非 book 禁笔记页、畸形请求、正文编辑与搜索、损坏 schema/元数据/行数拒绝、缺失顺序 ID 与严格类型批次原子拒绝（维度/索引/引用/点） |
| `asset_store_test.cpp`（6） | 5 MiB 流式写入/提取逐字节校验、引用保护（元素与 Markdown 链接）、512 MiB 超限拒绝、目录/FIFO/设备源拒绝与 0 字节文件、提取保留已有目标并拒绝特殊目标/损坏清理（`asset_corrupt` 正/负路径）、并发写引用与 delete_asset 原子性 |
| `book_import_test.cpp`（11） | PDF 探测/导入/搜索/SVG 渲染、5 MiB 源流式校验、>128 MiB 元数据回退、EPUB 固定页与源保留、Markdown 导入、书籍源页不可变/笔记页插入、加密 PDF 密码与回退、目录/FIFO/非法 UTF-8/错误字段类型拒绝、按内容识别 PDF/EPUB 与非法 pageIndexes、源页正文/textContent 拒绝但批注元素允许 |
| `book_export_test.cpp`（11） | 源页矢量几何与去文字层、矢量笔迹/高亮路径、旋转裁剪页叠加层/笔迹方向、普通页叠加层在笔迹下、PNG 回退方向、笔记页实际页码、无限画布 region 偏移、缺失叠加层警告、覆盖/取消/进度、非法范围、特殊目标拒绝/取消保留已有目标/参数校验/无效叠加层警告 |
| `mupdf_import_test.cpp`（3） | 长 UTF-8 标题/作者（>512 字节）不截断码点、owner-only 加密标记 encrypted 并回退 raster、Unicode 输出目录/进度文件 |
| `mupdf_export_test.cpp`（7） | 可见注释/表单外观压平、空叠加层警告（核心导出+直接 builder）、直接 builder 页内取消不产生目标、损坏源回退存储 PNG、最后一页取消不覆盖已有目标、重复矢量导出缓冲/堆增长回归（glibc） |
| `book_reader_test.cpp`（**37**；Alpha.16 历史新增 6 用例，Alpha.15 历史 31） | 既有 31（Alpha.11 20 + Alpha.13 11）：outline/文本层/链接/搜索回退/只读/worker 等全部保留；Alpha.16 历史新增 6（`pageLabels`）：合格未加密矢量 PDF 自定义 PDF 标签读取（与页数等长、保留大小写/有效 UTF-8）、全部默认十进制→`[]`、异常/空/控制/超长/仅畸形标签回退十进制、有界 `/PageLabels` 预检（深度/节点/Nums 上限、`(num,gen)` 环、`/S`/`/P`/`/St`/`/Limits`/键递增校验）与畸形/环/过深/过大跳过自定义标签 `[]`、加密/EPUB/raster/大源/缺失源返回 `[]` 且不提取/不尝试密码、outline 语义不变与旧客户端兼容 |
| `markdown_export_test.cpp`（**15**，Alpha.17 新增） | 分页文档确定性 Markdown 输出（标题/页标题/正文/可见文本框按 (y,x,id) 排序/空白跳过仍计数/可见计数行/隐藏层排除/锁定可见层包含）；空/空白标题回退 `Untitled` 与 infinite 纯标题头；目标安全（`overwrite=false` 已存在拒绝、目录/符号链接/FIFO 拒绝且不触碰、`overwrite=true` 仅替换普通文件、失败保留旧目标、损坏清理）；只读工作区句柄与 worker 只读回退导出且不写资料库/文档/设置；多页流式输出字节数准确；独占临时打开不删除预存文件/符号链接/目录；严格 `body_json`（空/数组/非字符串 markdown/畸形 JSON）拒绝并保留目标；畸形 `page_index`（文本/实数/负/INT64_MAX/缺口/重复）拒绝；纯空白可见文本框计入标注计数但不输出；文本坐标缺失/null 默认 40 与非法类型拒绝；ABI 非法 UTF-8 请求字段拒绝；请求未知字段/缺失/错误类型/NUL/非法 ID `bad_request`；书籍元数据（Author/Original title/Source 格式与单复数页数/EPUB）、带可见标注的源页围栏 `Source text:`（自适应反引号长度）、零标注源页省略、书笔记页 `(Note)` 与空白源文本处理、256 KiB UTF-8 边界截断、缺失文档 `document_not_found`、缺失父目录 `target_directory_missing` |
| `helpers.cpp` | 测试 PDF/加密 PDF/PNG 夹具、MuPDF 渲染/文本/内容采样、流式资产比对、测试 DB 元数据/书籍 JSON 修改 |
| `bench.cpp` | 500 页打开/加载、20k 笔迹保存/加载、单元素保存平均耗时、64 MiB 资产写/读、峰值 RSS |
| `stress_pdf.cpp` | 大 PDF 导入/首屏/矢量渲染/导出耗时与峰值 RSS（配合 `scripts/stress_large_pdf.sh`） |

> `meowo_core_tests` 单个可执行包含 **9 套件共 123 个 GTest 用例**（26+7+6+11+11+3+7+37+15）；`ctest` 通过 `meowo_core_tests` 包装器运行（wrapper 1/1 通过）。**Alpha.17 新增 15 个原生用例（MarkdownExport），123/123**；历史 Alpha.16 为 108/108（8 套件，Workspace +5、BookReader +6）、Alpha.15/Alpha.14/Alpha.13 为 97/97，Alpha.12 为 86/86（book_reader 20），Alpha.11 为 83/83（workspace 18、book_reader 20）。

### 1.3 Dart 测试分布（`apps/meowo/test/`；Alpha.17 最终 **513/513，31 个测试文件**）

> 31 个测试文件 = 28 个既有测试文件 + Alpha.17 新增 `bookmarks_markdown_test.dart`/`export_markdown_test.dart`/`export_markdown_menu_test.dart`（Alpha.17 还扩展了 `export_scope_test.dart`、`l10n_test.dart`、`reader_controller_test.dart`、`reader_ui_test.dart`）；测试框架/辅助文件 `test_helpers.dart` 不计入测试文件数，`fixtures/` 为夹具目录。

**Alpha.17 新增/扩展覆盖**：

| 文件 | Alpha.17 覆盖 |
|---|---|
| `bookmarks_markdown_test.dart`（新增，6 用例） | 精确输出（页序升序、重复页去重保留首次、跳过孤儿、页 token/kind/label 插值）；空/空白标题回退 `untitled`；空列表与仅孤儿返回 `''`；Markdown 标点反斜杠转义与 CR/LF/CRLF/U+2028/U+2029 折叠空格；空白标签省略后缀；同页索引保持原顺序稳定 |
| `export_markdown_test.dart`（新增，2 用例） | 真实 FFI `exportMarkdown` 异步 worker 写 Markdown 内容/字节数/path 原串；`overwrite=false` 拒绝既有目标、`overwrite=true` 替换普通文件；目录/符号链接目标与缺失父目录错误且不触碰旧目标；缺失文档 `document_not_found`；只读仓库 `exportMarkdown` 成功且零资料库/文档/设置写入 |
| `export_markdown_menu_test.dart`（新增，1 用例） | 编辑器顶栏导出菜单与阅读器 More 菜单均显示 `l10n.exportMarkdown` 入口（只读/可写菜单项存在） |
| `export_scope_test.dart`（扩展，共 15 用例） | 追加 `notesMarkdownFileName` 标题净化/空标题 fallback `Untitled`（原 Alpha.16 范围解析/对话框用例保留运行） |
| `l10n_test.dart`（扩展，2 用例） | 仅新增 `copyBookmarksMarkdown`（`Copy as Markdown`/`复制为 Markdown`）、`exportMarkdown`（`Export notes as Markdown`/`导出 Markdown 笔记`）en/zh 一致与生成；既有键回归 |
| `reader_controller_test.dart`（扩展，共 48 用例） | Alpha.17 +1 覆盖（搜索导航 generation/控制器侧行为回归；既有 Alpha.16/15/14/…覆盖保留） |
| `reader_ui_test.dart`（扩展，102 用例） | 搜索面板自动滚动（打开有效活动索引/步进/同索引重选可见；无关通知/手动滚动不干扰；保存失败内联错误保留）；持久搜索条各状态文案/禁用/清除、面板打开隐藏、已存文本仅信息图标 + 单语义 + SnackBar 无重复可见文案、保存失败保存通知/非保存失败通用错误、360×800@200% 与横屏/滚动模式/文本选择条共存/隐藏 chrome 排除、SnackBar 边距不与搜索条重叠；分页 reveal 缩放 ≥2× 居中/静态 Picture 不重录/不可用匹配与笔记页/清除/失败导航视口不变/跨笔记页/只读零写入；书签复制 Markdown 成功/失败内联/空列表隐藏/只读零写入/编辑标签与删除后复制状态重置/200% 横屏 |

**Alpha.16 历史新增/扩展覆盖（保留运行，历史 486/486、28 文件）**：

| 文件 | Alpha.16 覆盖 |
|---|---|
| `export_scope_test.dart`（新增） | `PdfExportScope` 6 项纯解析（all/current/custom/annotated/notes/bookmarked、排序去重、范围外忽略、空列表/无匹配、currentIndex 空/越界、custom 字符串解析复用 `parsePageRange` 错误、customIndexes）、`PdfExportPageSnapshot` 不可变；`PdfExportScopeDialog` 挂载快照（后续外部变更不影响）、6 chips 计数文案/key/零计数禁用/custom 始终可用、默认 all、annotated/notes/bookmarked 选择输出、custom 错误内联与空提交 `exportRangeNoExportPages`/`no_pages` 不关闭、取消返回 null、无控制器修改、360×800@200% 与横屏可滚动、语义标签/tap 动作、ARB 4 新键 en/zh 生成一致 |
| `models_test.dart`（扩展） | `DocumentSearchSnippet` before/match/after/text/严格字段/非空 match/不可变；`DocumentSummary.snippets` 缺失与 null→`[]`、列表/非列表、最多 3、条目非 map/字段类型错/空 match→`FormatException`、不可变列表、`toJson` 输出、copy/元数据辅助保留 |
| `core_integration_test.dart`（扩展） | 真实 FFI `listDocuments`/`listDocumentsAsync` 在 trim 查询非空发送 `includeSnippets`、默认无 flag 无片段、只读句柄可用、畸形响应（snippets 非列表/字段错/数量>3）→`bad_core`、不含 NUL/无效 UTF-8 清理与命中场景 |
| `workspace_library_test.dart`（扩展） | `catalogQuery` 仅最新应用更新、`snippetsActive` 错误/加载/空白查询/与 catalogQuery 不等→false、陈旧结果不激活、旧卡片保留但隐藏陈旧片段、打开 tab 元数据合并保留 snippets |
| `library_ui_progress_test.dart`（扩展） | 卡片 `document-snippet-<id>` `Text.rich` before/match/after 与 match 高亮样式/普通字号行高、隐藏标题回显/空/非激活、只读显示、搜索清空/错误/加载隐藏、网格仅 `snippetsActive` 增 `36*textScale+10` 高度、360×800@200%/横屏/滚动不破版、语义 `searchMatchContext` + `ExcludeSemantics` |
| `reader_models_test.dart`（扩展） | `BookReaderInfo.pageLabels` 缺失/null→`[]`、缺失字段与长度 0/==pageCount、非列表/非字符串/长度不符/>5000→`FormatException`、不可变、`toJson` 输出 `pageLabels` |
| `reader_controller_test.dart`（扩展） | `reader_page_labels` 规范化（不成对 UTF-16/C0-C1 控制/trim 空/超 128 字节/仅不可见字符拒绝、可见内部空白/emoji ZWJ 保留、trim 保留）、重复规范化标签全不可用、源→文档映射与笔记页 null、`EditorController` 标签缓存 refresh/error/unavailable/dispose 清除、`customPageLabelForDocumentIndex`/`pageLabelOrNumber` 只读且不追加请求、`maybeAutoLoadReaderInfo` 仅书/未加载触发且不要求 `readerMode`、旧响应兼容 |
| `reader_integration_test.dart`（扩展） | 真实 FFI 合格矢量 PDF 自定义 PageLabels 读取/默认十进制回退/`[]`、`BookReaderInfo` 解析集成、只读不写设置 |
| `reader_ui_test.dart`（扩展） | 分页/滚动底栏 `pageLabelOrNumber` + `readingProgressFormat`、滚动 tile 语义、页面导航器视觉/语义、书签行、搜索分组、目录尾部、编辑器页码显示自定义标签；Annotate/非阅读模式页面导航器自动加载（P3-1 修复回归）；`maybeAutoLoadReaderInfo` 失败不无限重试；只读、数字跳转/资料库卡片保持数字、笔记页/无标签/重复/不可见标签回退、360×800@200%/横屏 |
| `l10n_test.dart`（扩展） | 仅新增 `searchMatchContext`/`exportAnnotatedPages`/`exportNotePages`/`exportBookmarkedPages` en/zh 一致与生成；既有键回归 |

**Alpha.15 历史新增/扩展覆盖（保留运行，历史 442/442、27 文件）**：

| 文件 | Alpha.15 覆盖 |
|---|---|
| `open_temp_cleanup_test.dart`（新增，15 用例） | 仅删除旧叶目录并保留 `meowo-open`/doc 父目录；保留近期/未来 clock 叶；`OpenTempRegistry` 与 `protectedPaths` 保护（含扫描开始后注册/删除前复核）；`protectOpenTempPath` 注册规范化路径；符号链接 root/doc/leaf 跳过且外部目标不动；特殊/未知项保留；缺失/读取失败/删除失败不中断其他叶；`maxEntries` 边界与多轮清空；路径规范化/重叠匹配；启动 post-frame single-flight/dispose 取消；异常吞掉并复位 single-flight；resume 节流遵守 `openTempResumeInterval`（6h） |
| `reader_controller_test.dart`（扩展） | 滚动中 `setTool` 仅允许 hand/textSelect、`Select Text`/`T` 保持 scroll 并设 textSelect/保留既有选择；`readerTextLinesForDocumentPage`；`ensureReaderTextLinesForPageIndex` 单源页一次加载/并发去重/缓存提升/复用当前在途当前页批次/越界与笔记页空/非书空/失败与 dispose 安全/陈旧 generation 丢弃/`vector_unavailable` 清选择并关闭重试；滚动选择只读零写入/无历史/无保存 batch；布局/阅读模式/结构变更清选择与手势；`searchNavigationGeneration` 仅成功命中递增（含同索引/单结果回绕）；`fitTextElementToContent` 测量/最小 24/clamp/无限边界/只读/隐藏/锁定/非文本/不存在/无变化/undo-redo/持久化/`updateTextElementStyle` 不改高/`openAsset` 注册保护 |
| `reader_scroll_test.dart`（扩展） | `offsetForPagePointAtReadingLine` 25% 阅读线定位/边界 clamp/非法输入回退页顶；`readerSearchMatchPagePoint` 首个有效 quad 中心/空与畸形/非有限 quads→null；`flattenReaderTextLines` 阅读顺序/分页容差 `max(6,fontSize*0.8)`/边界优先中心 tie-break/有限守卫 |
| `reader_integration_test.dart`（扩展） | 真实 FFI 滚动窗口/文本选择/只读会话不写设置/搜索回退/进度等集成回归 |
| `reader_ui_test.dart`（扩展） | 滚动文本选择 tap/拖拽/反向/多行/手柄/Copy/Clear/Esc/back、滚动拖拽不滚页面；非锚点可见页预检命中后 pin 不移动滚动/空白 miss 不改进度/同步或保存失败回滚/恢复锚点同步/避免陈旧选择；真实 gap 拖动与滚轮清选择/pending 搜索目标；当前页/手柄 pin 字段不滚动；pending `_anchorTimer` 被 pointer-down 取消；同指针预检期间再点击重置手势；控制器清选择时指针按下复位；选择在按住时消失复位手势；Select Text 保留既有选择；滚动/工具/布局/导航/搜索清选择；活动搜索命中同页/跨页 25% 定位/空 quads 页顶/同匹配重选重新定位/其他导航页顶/只读零写入/静态 Picture 不重录/无保存 batch；360×800@200%/横屏/笔记页/只读 |
| `study_controller_test.dart`（扩展） | `fitTextElementToContent` 富 Markdown 高度/最小 24/页界与无限画布界 clamp/保留 x/y/w/Markdown/样式/单次历史与 undo-redo/持久化/隐藏/锁定/只读/非文本/不存在/无变化 false；`updateTextElementStyle` 不改高度回归；`openAsset` 创建前注册保护路径/唯一目录/错误传播 |
| `study_ui_test.dart`（扩展） | `selection-fit-text` 仅单选 `TextElement` 显示（多选/其他元素/无选中不显示）；只读禁用；点击调用适应高度/撤销/持久化；360×800@200%/横屏可滚动/语义/44×44；`updateTextElementStyle` 不自动改高 |
| `l10n_test.dart`（扩展） | 仅新增 `fitTextBox` en `Fit text box`/zh `适应文本框`，键/占位符/生成一致性；既有键回归 |
| `performance_foundation_test.dart`（扩展） | 滚动选择/清理/文本适应性能与守卫探针（信息性，非设备帧率声明）与既有缓存/解析/窗口边界回归 |

**Alpha.14 历史新增/扩展覆盖（保留运行，历史 393/393、26 文件）**：

| 文件 | Alpha.14 覆盖 |
|---|---|
| `markdown_text_test.dart`（新增） | 解析块/内联样式/列表/引用/代码/表格/原始 HTML/Setext 标题/嵌套引用/松散列表/仅块列表项保留父 marker；转义/原始 HTML 字面/不可变集合；`plainTextFromMarkdown` 旧输出与 `page_painter.dart` 导出保持；确定性与短文档缓存；未引用 footnote definitions 按字面保留；`plainTextForSemantics` 去除富格式标记；超长/深嵌套/空/空白回退旧纯文布局；未闭合围栏安全；二次/病态输入走纯文本或受限回退路径；内联分隔符/span 预算有界；块预算超限回退；解析缓存 LRU 逐出且 >16000 单元不缓存；解析异常回退；纯文本快路径与旧布局全 RGBA 逐字节一致；富文本与纯文本像素不同且无原始标记；标题更高、对齐位移、代码块 alpha 圆角底色/内边距、列表/引用 gutter、单行 ordered/task marker 完整、仅块列表父 marker 绘制、嵌套引用双竖线、表头加粗、链接下划线/删除线/粗斜体像素差异、`MarkdownTextPainter.shouldRepaint` 全字段比较、水平线 alpha、透明度 0/0.5、溢出圆点仅在溢出时可隐藏、裁剪矩形与透明画布 alpha 0、1000 块安全；`paintBody` infinite 跳过；`renderPagedPagePng`/`renderInfiniteRegionPng`/`renderPageOverlayPng` 富文本与透明区域、`PdfExportJob` smoke |
| `reader_scroll_test.dart`（新增） | `ReaderLayout` 偏好编解码（`reader.layout` 非 `reading.`/`bookmarks.` 前缀、缺失/空/`SCROLL`/损坏→`paged`、`paged`/`scroll` 规范编码）；`ReaderScrollMetrics` fit-width 几何/间隙/chrome 预留/前缀和偏移、最大宽 920 居中横屏、可变页尺寸/逆映射、`visibleRange`/锚点短横屏/间隙/边界、1–2000 页确定性 O(log n) 查找、空页列表安全、短宽页底部锚点钳制与 binary-search tile item 映射、零/NaN/无穷/零维度不泄漏非有限 metrics |
| `reader_controller_test.dart`（扩展） | 偏好加载（合法/缺失/损坏/只读不写/写失败吞掉不破坏布局/非书始终分页）；进入滚动清选择/文本选择/变换/工具、generation/窗口/缓存清理；paged↔scroll 资源重调度；`setReaderLayout` 保存/只读/失败/保存失败拒绝；`loadReaderPageModel` 去重/可取消/越界/disposed/失败安全/LRU16/先让出事件循环；`syncReaderScrollPage` 不产生保存 batch/零文档保存/越界/disposed/保存失败安全/进度 best-effort/笔记页与源页映射；`updateReaderWindow` 资产 union/预取无新 lease（保留外部 lease）、滚动矢量缓存 active≤5/total 6 与分页 3 隔离、单在飞 ≤8 页批量/期望窗口合并/陈旧 generation 丢弃/非矢量与笔记页跳过/失败标记不可用不重试/不毒化其他页；`readerVectorForPage`/`readerLinksForDocumentPage`（含笔记页映射/空安全）；离开滚动/销毁提交 outgoing 锚点并调度分页资源；滚动中编辑快捷键 gated |
| `reader_integration_test.dart`（扩展） | 真实 FFI 矢量 PDF 连续滚动窗口：加载模型/批量向量/links/进度持久化/只读会话不写设置/恢复记忆；raster/加密 PDF 滚动仅 PNG 回退不请求 SVG；与既有阅读/搜索/书签/目录集成回归 |
| `reader_ui_test.dart`（扩展） | 布局菜单 `reader-layout-toggle` 仅书籍、双向切换/持久化/恢复/只读会话切换不写设置；进入滚动前 flush 失败保持分页；拖拽/滚轮更新锚点/进度/reading setting 且零文档保存；禁用边缘/滑动翻页与缩放键、tile 链接命中/外链安全弹窗、空白点击 chrome、搜索高亮/当前命中 live overlay 不污染静态 Picture；键盘滚动/翻页/Ctrl+F/Esc/隐藏 chrome 焦点排除/Annotate/Select Text/T；通过按钮/目录/书签/Page Picker 导航与笔记页插入/删除安全保持锚点；只读全流程无设置写；收藏错误/占位与显式 Retry 恢复；PNG 立即显示与 SVG 升级/失败安全；stored-text 搜索空 quads 安全跳转并显示 `searchTextOnlyNotice`；切 tab 重置滚动位置与计时器；360×800@200% 与短横屏 resize 保持页；短宽页底部锚点/首页末页导航稳定；编辑快捷键不修改文档；Annotate 调度当前页分页向量；页面加载/资产失败后 Retry 正常渲染；系统返回等待未缓存锚点提交后再离开；窗口资产 union 预取保留外部 lease；既有分页阅读/搜索/书签/页面导航/占位与唯一 key 回归 |
| `audit_ui_dialog_test.dart`（扩展） | Markdown 宽屏预览输入实时刷新；文本样式对话框预览使用共享富绘制（真实 painter 像素与纯文本不同、语义去标记、标题富测量高度/溢出检测、`ValueKey('text-style-preview')` 宽度溢出修复、360/200% 与横屏响应式）；既有对话框/key/无障碍回归 |
| `l10n_test.dart`（扩展） | 仅新增键 `readerLayoutScroll`/`readerLayoutPaged` 在 en/zh 存在且一致（en `Continuous scroll`/`Paged view`，zh `连续滚动`/`分页阅读`）；既有唯一 key/文案/单复数/元数据回归 |
| `performance_foundation_test.dart`（扩展） | 合成 500 页连续滚动只挂载近视口 tiles（<10）且窗口有界、单在飞批量/滚动缓存边界恢复；富 Markdown 性能探针（信息性 timing，不作为设备帧率声明）；纯文本 `plainTextFromMarkdown` 快路径与解析缓存守卫回归 |

**Alpha.13 历史测试文件（保留运行，历史最终 309/309、24 文件）**：`editor_preferences_test.dart`（新增）；扩展 `study_controller_test.dart`（笔刷预设/最近颜色/既有形状/样式/多选/背景/异步提取/缩略图）、`study_ui_test.dart`（调色板预设/最近颜色/只读/滚动/await 守卫、附件面板异步加载/错误重试/删除确认/竞态/打开守卫）、`reader_models_test.dart`（`BookSearchMode`/mode/textOnly/空 quads）、`reader_controller_test.dart`（`mode:'auto'`/回退结果/映射/保存失败）、`reader_integration_test.dart`（真实 FFI 回退搜索）、`reader_ui_test.dart`（搜索面板移除门/内联提示/SnackBar/空 quads/无存储文本说明/目录门）、`core_integration_test.dart`（真实 FFI `listAssetsAsync`/`deleteAssetAsync`/只读前置/畸形响应矩阵）。详见 [Alpha.13 报告](reports/2026-12-20-alpha13-search-polish.md)。

**Alpha.12 历史测试文件（保留运行，历史最终 278/278、23 文件）**：新增 `study_geometry_test.dart`、`study_controller_test.dart`、`study_ui_test.dart`；扩展 `core_integration_test.dart`/`models_test.dart`/`performance_foundation_test.dart`/`workspace_library_test.dart`/`library_ui_progress_test.dart`/`reader_controller_test.dart`/`test_helpers.dart`。详见 [Alpha.12 报告](reports/2026-12-20-alpha12-study-pro.md)。

**Alpha.11 历史测试文件（保留运行，历史最终 218/218、实际 20 文件）**：`models_test`、`core_integration_test`、`editor_controller_test`、`workspace_controller_test`、`pdf_export_job_test`、`app_widget_test`、`l10n_test`、`audit_dart_fixes_test`、`audit_ui_canvas_test`、`audit_ui_dialog_test`、`audit_ui_editor_test`、`audit_ui_library_test`、`audit_ui_unit_test`、`reader_models_test`、`reader_controller_test`、`reader_integration_test`、`reader_ui_test`（Alpha.11 审查收尾 15 个聚焦测试，历史 36）、`performance_foundation_test`、`workspace_library_test`、`library_ui_progress_test`。旧文档“21 文件”为历史记录误差。

测试不依赖网络、真实用户目录或外部 PDF 生成器；`packages/meowo_core/native/tests/fixtures/sample.epub` 与 `apps/meowo/test/fixtures/encrypted.pdf` 为已提交的小 fixture；C++ 测试中加密/注释 PDF/PNG 夹具由 `helpers.cpp` 运行时生成，不提交大 fixture；Alpha.14 富 Markdown/滚动测试、Alpha.15 滚动选择/搜索定位/清理/文本框适应测试与 Alpha.16 片段/页标签/导出范围测试全部使用合成数据、内存/临时目录注入与假件，不新增网络或大文件夹具；`test_helpers.dart` 注入 no-op `openTempSweep` 避免 widget 测试触碰真实 host 临时目录。

## 2. 基准与压力测试

> 以上 §2.1/§2.2 为 **Alpha.17 最终实测数据**（Release，Linux x64，本机，2026-12-20）；`scripts/verify.sh --bench` 与 `scripts/stress_large_pdf.sh` 均已运行且 exit 0（日志 `/tmp/opencode/alpha17-verify.log`、`/tmp/opencode/alpha17-stress.log`）。Linux 数值不替代 Android 真机性能验收；Alpha.17 搜索自动滚动/持久条/分页定位/书签复制/Markdown 导出未在设备上测量响应/滚动/帧率/PSS；Alpha.16 历史片段/页标签/导出范围与 Alpha.15 历史滚动选择/搜索定位/文本框适应/清理亦未在设备上测量。

### 2.1 核心基准：`scripts/verify.sh --bench` / `scripts/bench.sh`

Release 构建 `meowo_core_bench`（尊重 `MEOWO_MUPDF_ROOT`/`MEOWO_BENCH_BUILD`），在临时资料库中执行并打印 JSON。Alpha.17 最终结果：

| 指标（JSON 字段） | 结果 |
|---|---:|
| 创建 500 页（批量）`create_500_pages_ms` | 21.004229 ms |
| 打开 500 页文档 `open_500_page_doc_ms` | 2.967069 ms |
| 加载 500 页文档中的空页 `load_empty_page_in_500_doc_ms` | 0.299733 ms |
| 保存 20k 笔迹页（批量）`save_20k_strokes_ms` | 508.745772 ms |
| 加载 20k 笔迹页 `load_20k_strokes_ms` | 182.169905 ms |
| 保存单条元素平均 `save_single_element_avg_ms` | 6.0493615200000015 ms |
| 写入 64 MiB 资产（流式）`add_64mib_asset_ms` | 133.476665 ms |
| 提取 64 MiB 资产（流式）`extract_64mib_asset_ms` | 25.693109 ms |
| 500 页后 RSS `rss_after_500_pages_mib` | 12.08984375 MiB |
| 20k 笔迹后 RSS `rss_after_20k_strokes_mib` / 峰值 `peak_rss_mib` | 144.72265625 MiB（含 20k 笔迹 JSON 夹具） |

判读：20k 笔迹单页加载/保存与 64 MiB 资产流式在处理时间内完成；峰值 RSS 主要来自基准进程同时持有完整 JSON 测试数据，而非核心拷贝。Alpha.17 新增只读 `export_markdown` 不在基准/压力路径（按需导出，单次只读事务、逐页有界内存）；未新增持久缓存或索引；Android 真机数值仍需实测。另有 `apps/meowo/test/performance_foundation_test.dart` 的单元/微基准与合成探针（信息性，非门禁阈值/非真机性能）。

### 2.2 大 PDF 压力：`scripts/stress_large_pdf.sh`（Release，exit 0）

`gen_padded_pdf.py` 流式生成 2 页合法矢量 PDF（大注释填充），脚本总会重新构建 `meowo_stress_large_pdf` 并在独立临时资料库运行。Alpha.17 Release 运行（日志 `/tmp/opencode/alpha17-stress.log`）：

| 场景 | 120 MiB 矢量 PDF | 329 MiB PDF（PNG 回退） |
|---|---:|---:|
| `source_bytes` | 125,830,077 | 344,982,461 |
| `import_ms` | 476.145671 | 1298.008133 |
| `render_svg_ms` | 225.186724 | 0 |
| `get_page_ms` | 0.261628 | 0.246529 |
| `export_ms` | 220.151507 | 7.599019 |
| `exported_pages` | 2 | 2 |
| `pages` | 2 | 2 |
| `vector` | `svg` | `raster` |
| `vector_pages` | 2 | 0 |
| `vector_fallback_reason` | —（`""`） | `large_source_raster` |
| `fallback_pages` | 0 | 2 |
| `svg_bytes` | 7,895 | 0 |
| `output_bytes` | 3,754 | 12,697 |
| `peak_rss_mib` | 14.55859375 | 14.66796875 |
| `vector_page_available` | true | false |

这些是 Linux x64 进程峰值内存（核心在同一进程内）；证明源文件体积与峰值内存解耦，但不替代 Android 真机验证，也不覆盖 Alpha.17/Alpha.16/Alpha.15 Dart 层搜索/书签/导出/片段/页标签渲染/滚动/选择/富 Markdown 的内存与帧率。

### 2.3 历史基准/压力（**不是 Alpha.17 结果**）

- **Alpha.16 历史（2026-12-21）**：`add_64mib_asset_ms` 116.809342、`create_500_pages_ms` 20.652863、`extract_64mib_asset_ms` 22.949896、`load_20k_strokes_ms` 176.647902、`load_empty_page_in_500_doc_ms` 0.268145、`open_500_page_doc_ms` 2.824902、`save_20k_strokes_ms` 496.493412、`save_single_element_avg_ms` 5.9370731、`rss_after_500_pages_mib` 11.984375、`rss_after_20k_strokes_mib`/`peak_rss_mib` 144.62109375 MiB；压力 120 MiB 导入 450.749348 ms/SVG 213.073816 ms/`get_page` 0.23756 ms/导出 210.684684 ms/峰值 14.34765625 MiB，329 MiB 导入 1165.968012 ms/`get_page` 0.251163 ms/导出 7.346929 ms/峰值 14.484375 MiB。详见 [Alpha.16 报告](reports/2026-12-21-alpha16-library-labels-export.md)。
- **Alpha.15 历史（2026-12-20）**：`add_64mib_asset_ms` 115.102358、`create_500_pages_ms` 20.551986、`extract_64mib_asset_ms` 22.990748、`load_20k_strokes_ms` 175.572861、`load_empty_page_in_500_doc_ms` 0.27532、`open_500_page_doc_ms` 2.767018、`save_20k_strokes_ms` 498.921385、`save_single_element_avg_ms` 5.54751804、`rss_after_500_pages_mib` 11.859375、`rss_after_20k_strokes_mib`/`peak_rss_mib` 144.49609375 MiB；压力 120 MiB 导入 456.848561 ms/SVG 渲染 221.998949 ms/`get_page` 0.24324 ms/导出 227.075557 ms/峰值 14.13671875 MiB，329 MiB 导入 1168.459449 ms/`get_page` 0.258763 ms/导出 7.816466 ms/峰值 14.31640625 MiB。详见 [Alpha.15 报告](reports/2026-12-20-alpha15-scroll-polish.md)。
- **Alpha.14 历史（2026-12-20）**：`add_64mib_asset_ms` 119.126458、`create_500_pages_ms` 21.625671、`extract_64mib_asset_ms` 23.294441、`load_20k_strokes_ms` 178.863053、`load_empty_page_in_500_doc_ms` 0.289863、`open_500_page_doc_ms` 2.893206、`save_20k_strokes_ms` 503.797379、`save_single_element_avg_ms` 5.85091046、`rss_after_500_pages_mib` 11.921875、`rss_after_20k_strokes_mib`/`peak_rss_mib` 144.55859375 MiB；压力 120 MiB 导入 432.152681 ms/SVG 渲染 204.992407 ms/`get_page` 0.240165 ms/导出 205.167895 ms/峰值 14.04296875 MiB，329 MiB 导入 1117.580803 ms/`get_page` 0.27092 ms/导出 7.502425 ms/峰值 14.26171875 MiB。详见 [Alpha.14 报告](reports/2026-12-20-alpha14-rich-reader.md)。
- **Alpha.13 历史（2026-12-20）**：`create_500_pages_ms` 20.768201、`open_500_page_doc_ms` 3.089816、`load_empty_page_in_500_doc_ms` 0.366227、`save_20k_strokes_ms` 508.003384、`load_20k_strokes_ms` 177.012646、`save_single_element_avg_ms` 5.9983761200000005、`add_64mib_asset_ms` 122.432726、`extract_64mib_asset_ms` 24.239996、`rss_after_500_pages_mib` 11.9296875、峰值 144.4453125 MiB；压力 120 MiB 导入 434.84242 ms/SVG 渲染 224.473351 ms/get_page 0.253928 ms/导出 213.767712 ms/峰值 14.1640625 MiB，329 MiB 导入 1,151.195197 ms/PNG 回退 7.485884 ms/峰值 14.2734375 MiB。详见 [Alpha.13 报告](reports/2026-12-20-alpha13-search-polish.md)。
- **Alpha.12 历史（2026-12-20）**：`create_500_pages_ms` 21.229504、`open_500_page_doc_ms` 2.806433、`load_empty_page_in_500_doc_ms` 0.271363、`save_20k_strokes_ms` 498.5224、`load_20k_strokes_ms` 179.040113、`save_single_element_avg_ms` 5.96517038、`add_64mib_asset_ms` 131.469532、`extract_64mib_asset_ms` 26.465166、`rss_after_500_pages_mib` 12.01171875、峰值 144.5546875 MiB；压力 120 MiB 导入 432.669085 ms/SVG 渲染 229.51688 ms/导出 221.438897 ms/峰值 14.1796875 MiB，329 MiB 导入 1,102.388142 ms/PNG 回退 7.5389 ms/峰值 14.296875 MiB。详见 [Alpha.12 报告](reports/2026-12-20-alpha12-study-pro.md)。
- **Alpha.11 历史（2026-12-19）**：`create_500_pages_ms` 21.51、`open_500_page_doc_ms` 2.96、`load_empty_page_in_500_doc_ms` 0.29、`save_20k_strokes_ms` 528.60、`load_20k_strokes_ms` 177.36、`save_single_element_avg_ms` 5.97、`add_64mib_asset_ms` 124.07、`extract_64mib_asset_ms` 24.21、`rss_after_500_pages_mib` 12.02、峰值 144.65 MiB；压力 120 MiB 导入 454.46 ms/导出 224.71 ms/峰值 14.21 MiB，329 MiB 导入 1,266.36 ms/PNG 回退 7.71 ms/峰值 14.28 MiB。详见 [Alpha.11 报告](reports/2026-12-19-alpha11-reading-studio.md)。
- 历史 Alpha.10 数据见 [Alpha.10 打包复测报告](reports/2026-12-19-alpha10-packaging-and-emulator-retest.md)。

## 3. 构建与静态校验

```bash
# 准备 MuPDF 1.26.3（Linux 静态库；默认需要 Android NDK，纯 Linux 可加 --skip-android）
scripts/build_mupdf.sh [--skip-android]
# 环境：MEOWO_MUPDF_ROOT（默认 .tools/mupdf/mupdf-1.26.3-source）、
#       MEOWO_MUPDF_CACHE_DIR / MEOWO_MUPDF_ARCHIVE / 可选 MEOWO_MUPDF_SHA256

# Linux
scripts/build_linux_app.sh      # 需 readelf；打包脚本递归复制非系统依赖并检查 ldd 未解析库
# 冒烟（超时退出 124 为正常）
SMOKE=$(mktemp -d); cd apps/meowo/build/linux/x64/release/bundle
MEOWO_LIBRARY="$SMOKE/library" timeout 8 ./meowo; echo $?

# Android arm64（需要 SDK/NDK 28.2.13676358/JDK 17+）
ANDROID_HOME=... JAVA_HOME=... scripts/build_android_apk.sh
# 或在构建后单独静态校验任一 APK：
ANDROID_HOME=... scripts/build_android_apk.sh --verify-only <apk>
# 脚本内部会执行 aapt dump badging + unzip 校验，不再手工只 head -5
```

Android APK 静态校验（`scripts/build_android_apk.sh` / `scripts/check_android_bridge.py`）检查：

- 包名 `app.meowo`；versionCode/versionName 与 `apps/meowo/pubspec.yaml` 一致（Alpha.17 实际为 versionCode `17` / versionName `1.0.0-alpha.17`）；`minSdk 31`、`targetSdk 36`、`compileSdk 36`（构建环境 Flutter 配置）；debug 证书签名。
- `native-code` **仅 `arm64-v8a`**；APK 的 `lib/` 条目全部位于 `lib/arm64-v8a/`；精确 `.so` 集合为 `libapp.so`、`libdartjni.so`、`libflutter.so`、`libmeowo_core.so`。
- `scripts/check_android_bridge.py` 静态断言 FileProvider 仅暴露 `cache/meowo-open`、authority 匹配、MethodChannel 方法/签名、进程级 FlutterEngine、SAF 实际显示名、脚本参数与路径约束；**Alpha.15 历史新增 staged 清理静态断言（Alpha.16 保持通过）**：`staged-<uuid>` 前缀/正则、7 天保留、未来/过新跳过、canonical containment（cacheDir/meowo-open 真实非符号链接 root）、符号链接/特殊项防护、root 保留、两阶段 NIO `Files.walkFileTree` 不 FOLLOW_LINKS、复制前注册 `openedStagedPaths`、单次 512/64 有界、`onCreate`/scheduler 接线、禁递归/root 删除、失败清理复用安全删除、`Files.delete` allowlist。**静态校验不声称真机/模拟器/Android 清理运行期通过。**

**当前 `dist/`（Alpha.17，本地构建，未 push/未发布；旧 Alpha.16 二进制已移除；二进制被 `.gitignore` 忽略，发布提交只跟踪 `dist/README.md` 与 `dist/SHA256SUMS`）**：

- **Linux release bundle**：`dist/meowo-1.0.0-alpha.17-linux-x64.tar.gz`，**42,144,264 B**，SHA256 **`5a24719c8fa5cbce742605e8e81917eeaa78605a0ef83d0f350ca9b37335fd1d`**；顶层 `meowo-1.0.0-alpha.17-linux-x64/bundle/meowo`；`scripts/build_linux_app.sh` 成功（日志 `/tmp/opencode/alpha17-build-linux.log`）；解压到 `/tmp/opencode/meowo-alpha17-smoke` 后 `timeout 8s bundle/meowo` 退出 124（正常超时）无崩溃，日志 `/tmp/opencode/meowo-alpha17-smoke.log` 仅见 Impeller OpenGLESSDF 后端提示与无害 GTK 光标主题消息；**非完整人工交互验收**。
- **Android arm64 release APK**：`dist/meowo-1.0.0-alpha.17-android-arm64.apk`，**32,734,702 B**，SHA256 **`a6e62026ed3beae86d2f5a3dcf5c97b6acb25cc19a2c4b54b785183df7723fdc`**；包名 `app.meowo`，versionCode `17` / versionName `1.0.0-alpha.17`，minSdk 31 / targetSdk 36 / compileSdk 36，仅 `arm64-v8a`；`.so`：`libapp.so` 8,389,512 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,714,056 B；Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`、SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`、MD5 `85c9628a7275923d0f30d6a55b812e63`；`scripts/build_android_apk.sh --verify-only` 通过（构建日志 `/tmp/opencode/alpha17-build-android.log`）。**构建 + 静态校验 + debug 签名（内部测试用，不能用于商店发布）；已在 Google Pixel 3 XL（Android 15 / API 35，arm64-v8a）真机安装精确 APK 并完成两轮（核心 + exhaustive）E2E 验证及 PDF 自定义页码标签/排序/收藏/文件夹/回收站/设置补验（见 §7 与真机报告）；验证后应用仍安装并存留测试数据（库 3 文档/书 5 页/标签 PDF/输出，未清理）；x86_64 Android 模拟器未运行 Alpha.17，其它 Android 设备/版本未验证；Android 7 天清理 Kotlin 未运行期验证；Android `export_markdown` SQLite JSON1 已在 Pixel 3 XL Android 15 运行期验证、其它版本未验证。**
- `dist/SHA256SUMS` 已更新为以上两项且 `sha256sum -c` 通过；`dist/README.md` 由 main 重写为 Alpha.17；旧 Alpha.16/Alpha.15/Alpha.14/Alpha.13/Alpha.12/Alpha.11/Alpha.10 二进制已移除（历史哈希/记录见对应历史报告）；构建中间产物位于 `apps/meowo/build/`。Alpha.14 新增直接依赖 `markdown ^7.3.1`（锁定 7.3.1，BSD-3-Clause，`THIRD_PARTY_NOTICES.md` 已更新）保留；Alpha.15/16/17 无新依赖。Linux 依赖 SQLite JSON1（Alpha.17 导出使用 `json_valid`/`json_type`/`json_extract`，Linux 与 Pixel 3 XL Android 15 真机运行期已验证，其它 Android 版本未验证）。

**历史 `dist/` 产物（不作为 Alpha.17 当前产物）**：Alpha.16 Linux `meowo-1.0.0-alpha.16-linux-x64.tar.gz`（42,099,227 B，SHA256 `22918bbde80f63f51481e24d8d96cb21e011652ec06075e11288c5ae563b8f32`）/ Android `meowo-1.0.0-alpha.16-android-arm64.apk`（32,694,042 B，SHA256 `f2a4b72ba435274d87fe05715aa35c5914ce13a5b4c3100d5e190054f7404df3`，versionCode 16，`.so` libapp 8,389,512 B/libdartjni 131,248 B/libflutter 11,747,864 B/libmeowo_core 11,673,400 B）；Alpha.15 Linux `meowo-1.0.0-alpha.15-linux-x64.tar.gz`（42,075,501 B，SHA256 `9ed4913236af8899c794251eeb206f80fd45bdfce583f28937dba0ab6ff3ee73`）/ Android `meowo-1.0.0-alpha.15-android-arm64.apk`（32,681,646 B，SHA256 `b67b3c9c2fc0a91211358be9de48562e23e79e49e5fc71e647e2eb233f2d3279`，versionCode 15，`.so` libapp 8,389,512 B/libdartjni 131,248 B/libflutter 11,747,864 B/libmeowo_core 11,661,000 B）；Alpha.14 Linux `meowo-1.0.0-alpha.14-linux-x64.tar.gz`（42,040,726 B，SHA256 `ae3b4fb5f8a2a11e31fd4186f447321a1b164c866a3804d37690e7b3f4e2fbe2`）/ Android `meowo-1.0.0-alpha.14-android-arm64.apk`（32,616,106 B，SHA256 `4fe1a65174eb9b5657784ac622e675e391314cb89191da5cc2c5942de133fb60`，versionCode 14，`.so` libapp 8,323,976 B/libdartjni 131,248 B/libflutter 11,747,864 B/libmeowo_core 11,661,000 B）；Alpha.13 Linux `meowo-1.0.0-alpha.13-linux-x64.tar.gz`（41,952,924 B，SHA256 `ab3c959db34faba3f1129a89a2bc02bcc1e6c0c0b2e25bc6f256d07c26185818`）/ Android `meowo-1.0.0-alpha.13-android-arm64.apk`（32,419,410 B，SHA256 `f0314e462302b9b236c3b218ad44965fb7b70ce6720fb5b73e760ffe86d354af`，versionCode 13，`.so` libapp 8,127,368 B/libdartjni 131,248 B/libflutter 11,747,864 B/libmeowo_core 11,661,000 B）；Alpha.12 为 Linux 41,932,542 B（SHA256 `e57f6a360d91812a811831e79217071fcf90f20d1073e57aeb953e16e8e75303`）/ Android 32,342,950 B（SHA256 `91b71264c9be102b4cdf055e3da271fc0aef7436a18d8d0dd4a34144cc3883b3`）；Alpha.11 为 Linux 41,905,097 B（SHA256 `b1a7615b085bd4ecf66b12ec4ac9b8f6827bb663f4c64fc170861bf94ad79ea4`）/ Android 32,275,446 B（SHA256 `57b568ae419dfe18861e43bf14e3d1132445de758153276cf86d24484d1108d2`）；均已从 `dist/` 移除，详见对应历史报告。

## 4. 真机手工验收清单

Alpha.17 已于 2026-12-20 在 Google Pixel 3 XL（Android 15 / API 35，arm64-v8a）真实设备完成两轮（核心 + exhaustive）验收及 PDF 自定义页码标签/排序/收藏/文件夹/回收站/设置补验（实际结果与未覆盖项见 §7 与 [Alpha.17 真机验证报告](reports/2026-12-20-alpha17-real-device-verification.md)）；该设备仍连接/安装精确 `dist/` APK 并留存测试数据（All 3 文档、标签 PDF、输出）。其余 Android 设备/OEM/Android 版本及本清单未覆盖项仍需负责人/测试者执行并记录设备型号、Android 版本、笔型号、文件信息与结果。**x86_64 Android 模拟器未运行 Alpha.17；Alpha.16/Alpha.15/Alpha.14/Alpha.13/Alpha.12 亦未在 Android 模拟器或真实设备运行（历史）；Android 清理 Kotlin 未运行期验证（仅静态断言 + Dart 测试）；`export_markdown` 的 Android SQLite JSON1 已在 Pixel 3 XL Android 15 真机运行期验证，其它 Android 版本未验证；自动门禁/Widget 测试/静态校验不替代其它真机验收**。

### Android（arm64，Android 12+）

> 以下 1–12 为 Alpha.10 基线清单（仍适用于 Alpha.17 回归）；Alpha.11 历史阅读工作台补充清单见 `reports/2026-12-19-alpha11-reading-studio.md`/历史版本；Alpha.12/Alpha.13/Alpha.14/Alpha.15/Alpha.16 历史补充清单见下；**Alpha.17 补充清单见下**（Pixel 3 XL Android 15 已实测部分见 §7；其余及未覆盖项仍待验收/保持未验证）。
1. 安装 `dist/meowo-1.0.0-alpha.17-android-arm64.apk`（debug 签名仅内部测试；或当前源码构建 APK）；首次启动进入空资料库；切换中文/英文、浅色/深色，重启后保持（`adb install -r ...`）。
2. 新建书页（A4 横/竖、各背景）→ 手写笔书写、压感、橡皮（像素/整笔、当前/全部图层）、撤销/重做；检查笔迹延迟与断触（记录 P95 目标 <50 ms）；确认高亮笔书写/重开不卡死（source-over）。
3. 钢笔/荧光笔/选择/移动/形状工具；双指缩放平移、单指翻页；活动笔书写时手掌/其他触控不应打断笔画（基础活动笔隔离）；文本框（Markdown 源码/预览）、页面正文、图片（裁剪/旋转/翻转）、附件（添加、引用保护、系统应用打开、无可用应用提示）。
4. 图层：新建至 5 层、显隐、锁定、透明度、排序、删除；跨页操作与自动保存指示；切页/后台/杀进程后重开数据完整；切页/切换标签前进行中的擦除/选择变换不丢失。
5. 返回键/系统返回：编辑器内返回先保存回资料库，保存失败阻止返回；按返回结束 Activity 后同进程重开资料库应保持可写（不出现误读只读横幅）；导入中不能被返回打断。
6. 导入约 120 MiB PDF：进度显示、打开（矢量页）、翻页与缩放、批注、保存后重开；监视内存与临时空间（矢量渲染需提取源 PDF 到临时文件）；确认源页可批注但正文不可编辑。
7. 导入约 329 MiB PDF：导入成功不 OOM；首屏 PNG 显示；批注；导出 PDF 报告 PNG 回退且文件可在系统/外部 viewer 打开；损坏 PDF/目录或不支持类型被拒绝。
8. 导入 >500 页 PDF：确认提示、取消/继续；导入 EPUB：固定页 PNG、原文保留、导出 PDF 回退报告；加密 PDF（含 owner-only）：密码缺失/错误/正确流程；导入 Markdown（非法 UTF-8/超限提示）。
9. 导出：当前页 PNG、`.meowo` 快照、自定义页码范围 PDF（含旋转/裁剪源页、笔记页、文字/图片/附件叠加方向、源页注释/表单外观压平）；通过 SAF 保存到 Downloads/云盘并在外部应用打开检查；覆盖确认与取消/导出中取消（取消后不残留 SAF 目标/临时文件）；重名文件显示实际 `(1)` 后缀文件名。
10. 多选批量收藏/移动/移入回收站/恢复/永久删除/清空回收站（搜索时确认数量仍为全部回收站）；文件夹三级、重命名、删除；文件夹内新建继承文件夹；搜索标题/正文/附件名/书籍提取文本；异步目录加载期间旧卡片保留/错误恢复/只读工作区可用。
11. 第二实例/分屏/后台：应用切后台时保存；强制结束进程后已保存内容不丢（最多丢当前未提交笔画）；存储不足/只读目录失败提示（可选）；第二实例只读横幅且所有编辑入口禁用；只读目录/挂载下异步目录/提取仍可读但写被拒（如可构造）。
12. 无障碍/布局：系统字体放大 200% 不破版（资料库/编辑器/创建弹窗/图片/压感曲线/拉出菜单/文本样式、背景与调色板对话框可滚动）、横屏/旋转保持页面可见、TalkBack 主要按钮/颜色/页面缩略图可读、外接键盘 Tab 焦点与快捷键（含方向键/缩放/撤销）。

### Alpha.17 Search Follow-through, Bookmarks Markdown & Read-only Markdown Notes Export 补充手工验收（Pixel 3 XL Android 15 已执行范围见 §7；其余设备与未覆盖项未执行）

1. **搜索面板自动滚动与持久搜索条**：在未加密矢量 PDF 中搜索产生 30+ 命中（当前页/跨页、同页多个），打开搜索结果面板确认带有效活动索引打开时活动行居中可见（`alignment 0.5`）；用上一处/下一处步进、点击结果、重新选择同一活动匹配（同索引重选）时活动行保持可见；手动滚动结果列表后等待/触发无关重建不自动跳回；新搜索无活动匹配时回到顶部；保存失败步进仍显示内联保存错误且不关闭面板。关闭面板后书籍阅读模式底部出现 `reader-search-bar`（文本选择条上方/底栏上方、与底栏同 chrome 显隐）：验证 loading/error/无匹配/位置/计数文案，prev/next 在 loading/error/无匹配禁用、clear 始终可用且 44px；打开搜索面板时搜索条隐藏、关闭后恢复；360×800@200% 与横屏无溢出；隐藏 chrome（中央点击）时搜索条与底栏一起不可聚焦/不可点击/不读屏；与文本选择条同时显示不重叠；标准屏幕与 360×800@200% 下已存文本步进 SnackBar 不被搜索条/底栏遮挡；保存失败步进显示既有保存失败提示/重试，非保存失败显示通用错误；清除清空搜索/隐藏搜索条并归还阅读表面焦点、不写设置/不导航；只读第二实例全程可用且无设置/文档写入。
2. **已存文本回退搜索条**：打开非矢量/EPUB/加密/超大带存储文本书籍，搜索并命中：搜索条内仅显示信息图标 `reader-search-text-only`（Tooltip/单语义 `Matches use saved page text...`，无重复可见文本行）；成功上一处/下一处显示既有 `searchTextOnlyNotice` SnackBar；面板内保留原内联提示与导航 SnackBar；回退仍无页内高亮/quads；点击清除不产生错误。
3. **分页画布搜索命中定位**：书籍分页阅读模式搜索跨页/带笔记页的矢量书命中（同一源页命中位于页面中部/边缘，含跨笔记页场景）：选择/步进命中后视图至少 2.0× 并居中命中点（clamp 不越出视口），静态画面不闪烁/不重录，缩放发布更新；同一匹配再次选择（同索引重选）或命中变化重新定位；到 ≥2× 后确认既有缩放行为（`0`/适应页面前边缘点击/滑动翻页不可用，重置 fit 后恢复）；点击已存文本命中/空 quads、笔记页当前页、滚动布局、非阅读模式、清除搜索、保存失败导航时视口保持原样；滚动模式仍按既有 25% 阅读线定位；只读第二实例定位可用且零写入。
4. **书签“复制为 Markdown”**：书籍添加多个含空标签/标点/换行符/Unicode 标签/同页与重复页/孤儿页（构造不可见页）书签，打开 Bookmarks sheet：底部 `Copy as Markdown`（中文 `复制为 Markdown`）按文档页序生成正确输出（页 token 用当前自定义页码标签回退数字、`Source page`/`Note page` 类型、空标签无后缀、孤儿跳过、重复页保留首次、标题/标签 Markdown 标点被反斜杠转义、换行折叠空格）；点击成功复制到系统剪贴板、按钮显示 `Copied`（按钮态反馈；SnackBar 在模态 sheet 后方与既有 PageTextSheet 一致）；模拟/制造剪贴板失败显示内联 `Copy failed`；成功编辑标签或删除书签后按钮/错误状态重置；空书签列表/仅孤儿时按钮隐藏；只读可复制且零文件/设置/文档写入；360×800@200% 与横屏 sheet 按钮/错误可见可点不溢出。
5. **只读 Markdown 笔记导出 `export_markdown`**：准备包含多页（源页批注/笔记页/隐藏层/锁定可见层/空白文本框/图片/附件/笔迹/高亮/形状/空白正文/空文档）、且含书籍元数据（作者/原题/PDF 或 EPUB/单数与复数页数）的文档；在编辑器顶栏导出菜单与书籍阅读器 More 菜单确认 `Export notes as Markdown`/`导出 Markdown 笔记` 入口；点击先保存（有未保存变更时 flush；保存失败阻止并提示）；系统保存位置取消不导出；已存在目标弹覆盖确认，取消不覆盖，确认后覆盖普通文件（`overwrite=true`），目录/符号链接/FIFO 目标拒绝且不触碰；成功后 Snackbar 显示保存路径，打开生成文件验证：标题/元数据/`## Page N`（书籍 `(Source)`/`(Note)`）/原始正文/可见文本框按 (y,x,id) 排序/隐藏层排除/锁定可见包含/空白文本框跳过但计数/`Annotations:` 仅可见计数 >0/书籍源页仅在可见标注存在时输出 `Source text:` 自适应围栏（>256 KiB 按 UTF-8 边界截断）/不包含笔迹图片附件书签进度设置/空文档仅标题头/固定英文标题；无进度取消 UI（导出时菜单互斥防重入）；构造损坏 `body_json` 或非法 `page_index` 文档确认导出失败且旧目标保留；只读第二实例可导出且资料库/文档/设置零写入；验证 Android 随附 SQLite 支持 JSON1；360×800@200% 菜单可读；记录设备型号/Android 版本/APK SHA256/生成文件示例与结果。
6. **回归**：Alpha.16/Alpha.15/Alpha.14/Alpha.13/Alpha.12 历史补充清单与 Alpha.11/Alpha.10 既有阅读工作台、搜索、书签、页面导航、导入/导出、SAF、只读/第二实例、200%/横屏/无障碍流程全部复测；记录设备型号/Android 版本/构建 SHA256/结果；未实测项保持未验证，不用自动测试或历史模拟器结果替代真机验收。

### Alpha.16 Library Search Snippets, PDF Page Labels & Export Scopes 历史补充手工验收（真实 Android 设备与模拟器均未执行；Alpha.16 历史）

1. **资料库搜索片段**：创建含标题+正文/附件名搜索文本的多个文档（其中一篇让查询同时命中标题与正文、一篇仅标题命中、一篇正文含 `%`/`_`/`\` 字面量/多行空白/超长文本），在搜索框输入查询：卡片在标题下显示 `Text.rich` 片段（match 加粗+高亮色、其余普通 12 px、最多 2 行省略），`Semantics` 读屏提供“Match context: …”且不重复朗读富文本；仅标题命中/纯文本等于标题/空片段不显示；清空查询/切换排序/筛选/加载中/网络错误时旧片段隐藏且网格高度恢复，成功搜索后网格高度足够（360×800@200% 作者+进度+片段不溢出不重叠）；超长查询 >1024 UTF-8 字节仍返回匹配但无片段；只读第二实例搜索显示片段且零写入。
2. **PDF 页码标签**：导入带 `/PageLabels`（罗马数字前言+阿拉伯正文/自定义前缀/重复标签/控制或不可见字符）与无标签/普通 PDF，在分页与连续滚动底栏、滚动 tile 语义、页面导航器瓦片视觉+语义、书签行、搜索分组头、目录尾部、编辑器页码指示查看标签；Annotate 模式/非阅读模式打开页面导航器也自动加载标签；重复规范化标签/仅不可见字符/控制/超长/异常标签回退十进制页码；畸形/环/过深/过大 `/PageLabels` PDF 仍能打开阅读（reader info/outline 正常、标签数字回退或 `[]`，不崩溃）；数字跳转输入仍按 1..N 文档页号工作；资料库卡片作者/进度保持数字；只读会话不写设置、标签不持久化；切换/关闭/刷新文档缓存正确清除。
3. **PDF 导出范围**：打开多页含批注页/笔记页/书签页与四类混合的文档，点导出 PDF：>1 页弹出范围对话框（0 页不进入/报错，1 页直接沿用导出）；检查 6 个 chips 计数正确、零计数禁用、custom 始终可选；选 annotated/notes/bookmarked/custom/all/current 分别仅导出对应页（PDF 页序/1-based 页码/旋转/裁剪/叠加层方向/笔记页背景正确），空范围显示既有本地化错误且不关闭/不导出；`pdf-export-range-field` 错误内联（空项/倒序/越界等复用既有文案）；取消返回不产生任务/不改文档；360×800@200% 与横屏对话框可滚动；只读可导出且不写文档。
4. **回归**：Alpha.15 历史补充清单（滚动选择/搜索定位/文本框适应/`meowo-open` 与 Android staged 清理）、Alpha.14（富 Markdown/连续滚动）、Alpha.13（已存文本搜索回退/笔刷预设与最近颜色/异步附件）、Alpha.12（形状/样式/多选/背景/异步资产与目录）与 Alpha.11/Alpha.10 既有阅读工作台、搜索、书签、页面导航、导入/导出、SAF、只读/第二实例、200%/横屏/无障碍流程全部复测；记录设备型号/Android 版本/构建 SHA256/结果；未实测项保持未验证，不用自动测试或历史模拟器结果替代真机验收。

### Alpha.15 Scroll Text Selection, Search Focus, Cleanup & Text Fit 历史补充手工验收（真实 Android 设备与模拟器均未执行；Alpha.15 历史）

1. **滚动单页文本选择/复制（仅书籍阅读模式连续滚动）**：打开未加密矢量 PDF / raster EPUB，切到 `reader-layout-toggle` 连续滚动并确保 Search/Contents 可用；More 选 `Select Text` 或按 `T`：确认**保持滚动布局**（不切回分页）、工具切换仅 Hand/文本选择有效、再次选择保留现有选择；在页面文字上点按/拖动/反向跨行/拖手柄（触摸与鼠标）选中文本，显示 live overlay 高亮与手柄、底部 `text-selection-bar`，Copy/Ctrl+C 提示 `Copied` 且剪贴板内容正确，Esc/系统返回先清选择。
2. **滚动选择边界/竞态**：`textSelect` 下在页面矩形内拖拽只选择文本、不滚动；通过 Hand 工具/页间隙拖动/chrome/滚动条/键盘方向键滚动页面并确认清选择；滚轮/程序跳转/resize/切工具/布局/阅读模式/页面结构变更/控制器替换/dispose 后无残留选择/手柄；非锚点可见页点选文字先异步预检命中后 pin 为当前页（滚动位置不因 pin 跳动、空白点击不改进度仅清旧选择、只读进度与设置不写入、无文档保存批次/保存指示）；模拟同步/保存失败/页面消失回滚且不残留陈旧选择、锚点同步恢复；同指针预检期间再次点击、控制器清选择/选择消失时手势复位；笔记页/无文本层页安全忽略；360×800@200% 与横屏、只读第二实例可选可复制且零写入；**跨页选择与手柄自动滚动未实现（按限制）**。
3. **滚动活动搜索命中精确定位**：书内搜索 `vector` 书命中多个跨页/同页匹配，点击/上一/下一让活动命中约位于视口 25% 阅读线（不再只跳页顶）；同页/跨页重复选择同一活动匹配也重新定位；`stored_text` 回退书（无 quads）仍页面级跳转至页顶并显示既有 `searchTextOnlyNotice` 提示；进入滚动时若已有活动匹配仅初始化页顶（不自动跳转）；离开滚动/布局切换/清搜索/手动滚动/其他目录/书签/页面/链接/前后页导航仍表现符合页顶/既有行为；只读零写入、静态画面不重录、无保存批次。
4. **文本框显式适应**：编辑模式单选文本元素（含多行富 Markdown 大段文本），选择栏横向滚动区显示 `selection-fit-text`（44×44，tooltip 中英 `Fit text box`/`适应文本框`）；多选/图片/无选中不显示；只读禁用；点击后高度按内容测量更新（最小 24，不超页/无限画布界，x/y/w/Markdown/样式保留），单次撤销恢复旧高度，重开/保存保留新高度；`updateTextElementStyle`/字号行高等修改不自动改高度；文本框靠近页面底部时检查不越界与可读性；360×800@200% 与横屏按钮/选择栏可滚动可点；隐藏/锁定层拒绝并提示既有通知。
5. **`meowo-open` / Android staged 临时清理**：真机/模拟器构造 `cacheDir/meowo-open/staged-<uuid>`（>7 天、近期、未来、符号链接/特殊项/未知目录、当前进程打开中目录）与系统临时目录 `meowo-open/<docId>/<uuid>`（>7 天、近期、受保护当前打开）；重启/触发应用启动首帧与 `onCreate` 后确认旧真实目录被回收、root/doc 父目录/近期/未来/符号链接/特殊/未知/进程在用目录保留、外部目标不受影响；`openFile`/成功 staged 启动后机会式清理不破坏当前打开文件；`meowo-open` 清理不产生 UI/设置/文档写入；Dart 12h/resume 6h 节流按时间行为观察（可用录屏/日志辅助）；**Android Kotlin 清理运行期尚未在自动测试中执行，此项必须真机/模拟器实测并记录**。
6. **回归**：Alpha.14 历史补充清单（富 Markdown/连续滚动）、Alpha.13（已存文本搜索回退/笔刷预设与最近颜色/异步附件面板）、Alpha.12（形状/文本与正文样式/多选与排列/页面背景/异步资产与目录/缓存性能）与 Alpha.11/Alpha.10 既有阅读工作台、搜索、书签、页面导航、导入/导出、SAF、只读/第二实例、200%/横屏/无障碍流程全部复测；记录设备型号/Android 版本/构建 SHA256/结果；未实测项保持未验证，不用自动测试或 Alpha.14/Alpha.13/Alpha.12/Alpha.11 历史模拟器结果替代真机验收。

### Alpha.14 Rich Markdown & Continuous Scroll 历史补充手工验收（真实 Android 设备与模拟器均未执行；保留作回归参考）

1. **富 Markdown 渲染（画布/缩略图/PNG/PDF 叠加层/预览一致）**：在普通书页、笔记页、无限画布分别创建含段落+单换行、`#`–`######` 标题、`**粗**`/`*斜*`/`***粗斜***`/`~~删除~~`、行内 `` `code` ``、围栏/缩进代码块、有序/无序/嵌套列表、`- [x]`/`- [ ]` 任务项、`>` 引用（嵌套）、`---` 分隔线、`[链接](url)`（仅下划线、点击无导航）、`![alt](url)`（仅 alt 文本、无网络/图片读取）、表格（按行 ` | ` 扁平、表头加粗）、原始 HTML/转义/未知标记（字面显示）、footnote 定义（字面保留）的文本；确认画布静态画面、缩略图、当前页 PNG、无限区域 PNG 与 PDF 导出叠加层排版一致，宽度变化时重排正确，裁剪/溢出圆点/透明度/对齐保持；确认所有底色/代码/引用装饰仅随文字颜色 alpha 变化、不出现不透明白底，源页叠加层空白处仍透明；确认原始 Markdown 源码（编辑文本/正文）未被改写，重开文档仍保留原字符串；确认文本样式对话框预览与溢出提示使用富布局且 360×800@200%/横屏无溢出；确认 Chrome/页面滚动/大量文本仍可操作，纯文本页面保持旧布局；确认超长/超深/复杂输入回退为纯文本且不卡死/不崩溃；确认不支持项（WYSIWYG 编辑、可点击链接/勾选、内嵌图片/网络、语法高亮、LaTeX、表格网格列、PDF 文字层/可搜索/可选中、自动适配/旋转）行为符合限制。
2. **连续滚动阅读（仅书籍、仅阅读模式、默认分页；Alpha.14 历史行为）**：打开未加密矢量 PDF 与 raster/EPUB 书，默认仍为分页；书籍阅读模式 More 菜单出现 `reader-layout-toggle`（en `Continuous scroll`/`Paged view`，zh `连续滚动`/`分页阅读`），非书籍编辑/阅读不出现；切到连续滚动确认 fit-width 单列垂直排版、所有页（含长/短/宽页、笔记页、末页）可达、初始定位与分页当前页一致、TOC/书签/Pages/搜索/前后翻/内部链接跳转正确、保存后重开恢复布局与进度（只读第二实例不持久化 `reader.layout`/不写进度）；拖拽/滚轮/滚动条滚动时仅视口附近页被构建（观察大书远跳/初始恢复无明显全本加载/空白闪烁），滚动停止后进度与 `reading.<docId>` 更新且文档本身无保存批次/未出现保存指示；快速甩动/远跳/切 tab/关闭编辑器/系统返回/Annotate/Select text/T 时当前页锚点正确提交（未缓存页等待加载后离开，保存失败阻止离开并提示重试）；滚动中页面加载失败显示本地化错误占位 + 显式 Retry，点击后恢复且不自动无限重试；PNG 先显示、SVG 升级无闪烁，矢量失败回退 PNG、raster/加密源不请求 SVG；搜索高亮/当前命中/链接仅 live overlay（旋转/切页/隐藏 chrome 不进入静态/导出），`stored_text` 空 quads 搜索仍安全跳转并显示 `searchTextOnlyNotice`；隐藏 chrome 不可聚焦/不误触/不被 TalkBack 读取；空白点击切换 chrome；边缘点击/横向滑动/滚轮翻页/捏合与 `+`/`-`/`0` 缩放被禁用不产生副作用，方向键上下滚动、PageUp/PageDown/Space/Shift+Space 翻页、`Ctrl/Cmd+F`/`Esc` 保持；滚动中 `Ctrl/Cmd+Z/Y/V/Delete/Backspace` 不修改文档；**Alpha.14 当时** `Select Text` 或 `T` 切回分页当前页并启用原有文本选择流程（**Alpha.15 已改为保持滚动并激活文本选择，见上**）、`Annotate` 退出到编辑器当前页；Alpha.14 时无旋转双页/双栏、无滚动内标注/编辑/文本选择、无连续滚动缩放平移（Alpha.15 已增加单页选择/搜索定位，跨页/自动滚动仍延后）；360×800@200% 与横屏无溢出/异常。
3. **回归**：Alpha.13 历史补充清单（已存文本搜索回退/笔刷预设与最近颜色/异步附件面板）、Alpha.12 历史清单（形状/文本与正文样式/多选与排列/页面背景/异步资产与目录/缓存性能）与 Alpha.11/Alpha.10 既有阅读工作台、搜索、书签、页面导航、导入/导出、SAF、只读/第二实例、200%/横屏/无障碍流程全部复测；记录设备型号/Android 版本/构建 SHA256/结果；未实测项保持未验证，不用自动测试或 Alpha.13/Alpha.12/Alpha.11 历史模拟器结果替代真机验收。

### Alpha.13 历史补充手工验收（真实 Android 设备与模拟器均未执行；保留作回归参考）
1. **已存文本搜索回退**：导入非矢量/EPUB、加密 PDF（含 owner-only）或超大（>128 MiB）带文本的书籍（或构造仅有存储文本/清空源资产后仍可搜的情形），进入阅读模式打开书内搜索，确认搜索面板可输入（不再被早期 `readerInfo.available` 门阻挡）；搜索命中按源页分组并显示内联提示 `book-search-text-only-notice`（文案“匹配来自已保存的页面文本，此书不支持页内高亮。”），点击/上一/下一跳转成功时显示同一提示 SnackBar，画布无页内高亮/无崩溃；确认中文/英文与 360 px/200% 可读；搜索 NULL/损坏文本、空书/无存储文本仍显示不可用说明（消息 `Book has no stored searchable text` 本地化，保留无 OCR 说明）；验证不搜笔记页/正文/标题/作者/批注、不跨页、`%`/`_` 按字面、仅 ASCII 大小写折叠、无正则/OCR；带文本零命中显示空结果而非不可用；取消（如可触发）不返回部分结果；确认合格矢量 PDF 仍走原 MuPDF 搜索/高亮/错误语义（坏源不静默回退）；目录/链接/文本选择仍仅矢量书可用。
2. **笔刷预设与最近颜色**：打开笔工具颜色对话框（标题仍为颜色/`penColor`），确认显示 Brush presets（Fine/Standard/Bold）与原有调色板；选择预设更新笔颜色与线宽（1.5/2.5/5.0 pt），当前工具不变，压力曲线/撤销历史/未保存状态不受影响，确认不把预设写入最近颜色；切到荧光笔工具打开颜色对话框仅显示 Highlighter（14 pt 高亮黄）；形状工具激活时打开颜色对话框显示笔预设且应用后仍保持形状工具；选择若干颜色后最近颜色区按最近使用排序、去重、最多 8 个，关闭重开编辑器/重启应用后保留（工作区全局 `editor.recentColors`）；验证损坏/超长设置值宽容清空且不崩溃；只读第二实例可查看/选择但不写设置，写设置失败（如只读或异常）不影响绘制/保存/历史/通知；360 px/200% 与横屏对话框可滚动、48 px 目标、无新增可见 `pt` 文本干扰既有断言。
3. **异步附件面板**：打开附件面板确认加载期间保留旧行/空态/错误可重试；添加附件时按钮 busy 防重复，只读工作区禁用添加/删除，添加完成刷新列表；被引用附件删除按钮禁用并有提示；删除未引用附件弹确认，取消不变，确认后先提交待保存内容再异步删除并刷新，保存失败时阻止删除并提示；通过并发添加引用/移除元素模拟删除竞态，确认 `asset_in_use`/`asset_protected`/`asset_not_found` 错误本地化且行保留；快速切换文档/关闭面板（销毁）不出现 setState 异常或陈旧结果覆盖；点击附件打开有防重复与进度，失败可恢复，打开后 `meowo-open` 唯一临时目录（Alpha.13 当时无自动清理；**Alpha.15 已增加 7 天有界清理，见上**）。
4. **回归**：Alpha.12 历史补充清单（形状/文本与正文样式/多选与排列/页面背景/异步资产与目录/缓存性能回归）与 Alpha.11/Alpha.10 既有阅读工作台、搜索、书签、页面导航、导入/导出、SAF、只读/第二实例、200%/横屏/无障碍流程全部复测；记录设备型号/Android 版本/构建 SHA256/结果；未实测项保持未验证，不用自动测试或 Alpha.12/Alpha.11 历史模拟器结果替代真机验收。

### Alpha.12 历史补充手工验收（真实 Android 设备与模拟器均未执行；保留作回归参考）
1. 形状工具：激活 Shape，验证 kind 菜单 4 项/颜色/宽度显示，荧光笔工具激活时仍用笔色/笔宽；拖拽绘制直线/箭头/矩形/椭圆有 live 预览；过小拖拽取消（缩放自适应最小长度）；右键/额外触点/pinch/palm 取消；切工具/切页取消（切页按发起页身份，不向旧页提交）；只读禁用；book 源页可批注形状；保存/重开/撤销重做/PNG/PDF 导出形状方向正确；360 px/200% 工具栏可滚动且无溢出、44dp 目标/语义。
2. 文本/正文样式：单选文本出现 `selection-text-style`；对话框字号/行高/透明度（0..1 百分比）/颜色/对齐/预览/溢出提示/语义与 360@200%/横屏滚动；Apply 保留 Markdown 并保存/撤销，Cancel 不写；损坏几何修复不越页；只读/锁定/隐藏层拒绝；正文样式 Insert 菜单在 paged/book 笔记页有 body 时可用（标题 `bodyTextStyle`），infinite/book 源页禁用并提示 `body_no_book_source`；验证对话框打开期间切换页面/元素后不误写。
3. 多选与排列：Shift/Ctrl/Meta 与 additive 开关点选切换/空白保留；additive 套索并集不移除；全选跳过隐藏/锁定层、只读可全选；对齐 6 向（≥2，旋转图片按 visualBounds）、分布水平/垂直（≥3）、置顶/置底（仅同层，保留相对顺序，只读禁用）；撤销一次恢复整次排列；导出/重开保持顺序；不污染页面/图层顺序。
4. 页面背景：paged/book 笔记页 More 菜单、infinite 行按钮、页面导航瓦片菜单打开对话框并应用；book 源页禁用/拒绝 `book_source_immutable`；只读禁用；撤销/重做/保存/导出背景图案正确；不破坏插入笔记页 `insert-bg-*` 行为。
5. 异步资产/附件：图片并发加载/翻页不阻塞 UI；打开附件/文件选择无同名竞态，busy 防重复，失败本地化；只读工作区可打开附件/提取但写被拒。
6. 异步资料库目录：大资料库/搜索/筛选/排序/切文件夹/刷新不卡 UI；空库 spinner；已有卡片加载期间保留不闪空；快速连续操作只应用最后一次，旧成功/错误被丢弃；失败保留旧卡片并可刷新恢复；只读第二实例目录可用。
7. 缓存/性能：编辑/撤销/增删页后只刷新受影响页缩略图，其他页不闪；快速滚动缩略图不陈旧；导出/高亮/阅读工作台回归。
8. 记录设备型号/Android 版本/构建 SHA256/结果；未实测项保持未验证，不用自动测试或 Alpha.11 历史模拟器结果替代真机验收。

### Linux x64
1. 运行 `dist/meowo-1.0.0-alpha.17-linux-x64.tar.gz` 解压后的 `bundle/meowo`（或 `apps/meowo/build/linux/x64/release/bundle/meowo`）；空资料库、设置语言/主题、重启保持。**当前仅做 8 秒无崩溃冒烟（exit 124 正常超时），完整交互验收未执行。**
2. 资料库异步加载/搜索（Alpha.16 历史卡片 `document-snippet-*` 高亮/隐藏标题/清空与错误隐藏/网格高度/只读）/筛选/排序/文件夹/多选/回收站；空库 spinner/刷新保留/错误恢复。
3. 编辑器：**Alpha.17 书内搜索闭环与导出**（不等于只读书签/导出验证全部人工完成，当前仅自动测试覆盖）：打开矢量 PDF 搜索 30+ 命中，验证 BookSearchSheet 活动行自动居中/步进/同索引重选/手动滚动不被无关刷新打断/保存失败内联错误；关闭面板后底部 `reader-search-bar` 各状态（位置/计数/加载/错误/无结果）与 prev/next/clear 禁用规则、已存文本仅信息图标 + 步进 SnackBar 无重复可见文案、SnackBar 不与搜索条/底栏重叠（常规 + 360×800@200%）、搜索面板打开时隐藏、文本选择条共存、隐藏 chrome 焦点语义排除、清除不写设置；分页命中定位 ≥2× 居中、静态画面不重录、空/无效/笔记页/滚动/清除/失败导航不动视口、≥2× 缩放副作用与重置恢复；书签 sheet 复制 Markdown 成功/失败内联/空列表隐藏/状态编辑删除后重置/剪贴板内容精确/只读零写入/200% 横屏；编辑器顶栏与阅读器 More 菜单 `Export notes as Markdown`/`导出 Markdown 笔记`：flush/保存位置/覆盖确认/目标安全/生成文件内容（标题/元数据/页源笔记标记/正文/文本框排序与隐藏排除/计数/源页 fence 回退/空文档仅标题/不含笔迹图片附件书签进度设置）/损坏 body_json 或 page_index 拒绝且旧目标保留/只读零资料库写入/无进度取消 UI；另：形状 4 类与预览/取消、文本/正文样式对话框（Alpha.14 富 Markdown 预览）、**Alpha.15 文本框适应按钮 `selection-fit-text`**、Alpha.16 历史 PDF 页码标签（合格矢量 PDF 自定义标签显示于底栏/tile/导航器/书签/搜索分组/目录/编辑器页码，畸形/重复/不可见/超长回退数字，资料库卡片与数字跳转保持数字）、additive/套索并集/全选/对齐/分布/置顶置底、页面背景入口与撤销、图层/页面管理、自动保存与切换；返回资料库系统返回/退出拦截；右键不绘制；Alpha.13 颜色对话框笔刷预设/最近颜色/只读不写/重启保留、附件面板异步加载/错误重试/删除确认与竞态。
4. **Alpha.14 富 Markdown（历史保留回归）**：在普通页/笔记页/无限画布输入多类 Markdown（标题/粗斜/代码/列表/任务/引用/表格/链接/图片 alt/HTML/脚注），检查画布、缩略图、单页 PNG、无限区域 PNG、PDF 导出叠加层与文本样式预览一致；装饰 alpha 派生、透明源页叠加层透明、裁剪/透明/溢出点/对齐/旋转图片/几何正确；原始 Markdown 源码不变；360 px/200% 与横屏对话框无溢出；纯文本/极端输入回退纯文本不崩溃；确认不支持项符合限制。
5. **Alpha.14 连续滚动阅读 + Alpha.15 选择/搜索定位回归**：打开矢量 PDF/raster EPUB 书籍确认默认分页、More 菜单 `reader-layout-toggle`（中英切换）仅书籍可用；切连续滚动验证单列 fit-width 纵向布局、全部页/笔记页/末页可达、初始定位/目录/书签/Pages/搜索/前后翻/内部链接跳转、滚动/滚轮/滚动条/方向键/PageUp/PageDown/Space、隐藏 chrome 焦点与语义、空白点击 chrome、边缘/横向滑动/滚轮翻页/缩放键禁用、空白/外链安全弹窗、搜索高亮/链接 live overlay 不入静态/导出、PNG→SVG 升级/失败 PNG fallback、页面错误占位 + 显式 Retry、大书远跳只建近页与单在飞批量/滚动缓存边界（结合日志/调试计数）、进度与 `reader.layout` 重启恢复、滚动零文档保存、切 tab/关闭/返回/Annotate/锚点提交与保存失败阻止/提示（含系统返回等待未缓存锚点）、只读会话切换布局/滚动/搜索/链接/Page Text 不写设置；360×800@200% 与短横屏 resize 保持页。**Alpha.15**：`Select Text`/`T` 保持滚动并启用文本选择、单页 tap/拖拽/反向/手柄/Copy/Clear/Esc/返回、页面内拖拽不滚动、间隙/滚动条/Hand/键盘滚动、非锚点页预检命中 pin 不改滚动/空白 miss 不变更、滚动/工具/布局/导航/清搜索/resize/dispose 清选择、只读零写入/无保存批次/静态不重录、活动搜索命中 25% 阅读线/空 quads 页顶/同匹配重选/其他导航页顶。
6. 异步资产/附件打开：图片并发、附件系统打开 busy 与错误；唯一临时目录无同名覆盖；**Alpha.15** 验证 `meowo-open` 7 天有界清理（旧 `<docId>/<uuid>` 叶删除、近期/受保护/符号链接/特殊/未知保留、root/doc 父目录保留、首帧/12h/resume 6h 节流与错误吞掉、无 UI/设置写；Android Kotlin staged 清理需真机/模拟器。
7. 只读目录/文件下的 worker：资料库目录与资产提取可读/可用，写操作提示只读；含 `-wal/-shm` 旁文件的只读目录按既有行为可能不可用（不得丢 WAL）；只读工作区 `listAssetsAsync` 可读/`deleteAssetAsync` 拒绝且资产保留。
8. 导出 PDF/PNG/.meowo/Markdown：保存位置选择、Alpha.16 历史 PDF 范围对话框（6 chips 计数/零计数禁用/custom 可用/annotated/notes/bookmarked 子集输出/空范围错误/取消/只读/360@200% 与横屏）、覆盖确认、进度取消、结果报告；**Alpha.17** Markdown 输出文件内容/覆盖/拒绝目录/符号链接/缺失父目录/只读；确认形状作为矢量笔迹导出、源文字转轮廓、注释外观保留、方向正确、取消保留旧目标、Alpha.14 富 Markdown 仅在叠加层 PNG 呈现（PDF 仍无文本层）。（Linux 冒烟仅 `timeout 8s` exit 124 无崩溃，未做完整人工交互验收。）
9. 旧 Alpha 工作区自动归档提示；异常/边界字段、NUL 路径、符号链接/目录目标拒绝；保存失败阻止离开。
10. 阅读工作台回归（Alpha.11 历史清单仍适用）：打开未加密矢量 PDF 默认阅读模式、chrome/焦点、边缘点击与键盘/滚轮翻页、缩放重置/clamp、文本选择复制、书内搜索、目录/链接安全、Page Text、书签、页面导航/重排/删除确认/插入背景、资料库进度/Recently opened、360 px/200%；Alpha.13 非矢量/EPUB/加密/超大书搜索回退（提示/无高亮/空 quads/无存储文本不可用）与矢量搜索回归。

## 5. 本机临时 Android 模拟器审计环境（2026-12-19 批准部署，可清理）

负责人于 2026-12-19 批准在本机部署 Android 模拟器用于并行审计与测试。以下资源均为**临时审计设施**，不属于产品依赖，审计/修复完成后可按本节清理；模拟器结果**不替代真实 Android 设备验收**。

**当前状态（2026-12-20）**：**Alpha.17 使用一台真实 Pixel 3 XL Android 15 设备完成两轮（核心 + exhaustive）验收及 PDF 自定义页码标签/排序/收藏/文件夹/回收站/设置补验（非模拟器；见 §7 与真机报告），仍未使用任何 Android 模拟器**（Alpha.16/Alpha.15/Alpha.14/Alpha.13/Alpha.12 亦未使用）；Alpha.11 交付后两模拟器均已停止（主 `emulator-5554` 与中断后台 QA 会话 `ses_d7133847fffdreEVI1o7N0RIiI` 启动的第二个 `emulator-5556` AVD `meowo-audit-b`，`ANDROID_AVD_HOME=/tmp/opencode/alpha11-avd`），模拟器 `adb devices` 无在线模拟器（Pixel 3 XL 真机已连接），无 qemu/flutter_tester 残留。**2026-12-20 已按负责人要求清理宿主机模拟器设施（见 §5.2 清理记录）：删除 AVD 目录 `.tools/android-avd`、SDK `system-images;android-36;google_apis;x86_64` 与 `emulator` 包、`.tools/mupdf/mupdf-1.26.3-source/build/android-x86_64`、`/tmp/opencode/{meowo-emulator,emulator-qa,alpha11-qa}` 与 `~/.android` 模拟器状态文件；宿主机不再有可启动的 AVD/模拟器镜像（SDK 仅保留 platform-tools/build-tools/platforms/cmake/ndk/cmdline-tools/sources），历史模拟器证据目录已删除（下方历史路径仅作记录）；物理 Pixel 3 XL `8AFY0K01A` 仍连接且未清理。** **§5.4 的 Alpha.11 x86_64 审计模拟器 E2E 仅为历史记录，不是 Alpha.17/Alpha.16/Alpha.15/Alpha.14/Alpha.13/Alpha.12 模拟器结果；Alpha.17 未运行 x86_64 模拟器，仅一台 Pixel 3 XL 真机验证，其它设备/版本未验证；历史 Alpha.16/Alpha.15/Alpha.14/Alpha.13/Alpha.12 未在模拟器或真机运行。**

### 5.1 部署内容

| 项目 | 位置 / 值 |
|---|---|
| Android SDK / Emulator | `/home/mide/Android/Sdk`（Emulator 37.2.12，KVM `/dev/kvm` 可用） |
| 新增系统镜像 | `system-images;android-36;google_apis;x86_64`（约 4.3 GiB，位于 `$ANDROID_HOME/system-images/android-36/google_apis/x86_64`） |
| AVD 名称 | `meowo-audit`（Pixel 5 profile，Android 16 / API 36，x86_64） |
| AVD 根目录（仓库内 gitignored） | `/home/mide/local_playground/Meowo/.tools/android-avd`（`meowo-audit.ini` + `meowo-audit.avd/`，userdata 约 1.6 GiB） |
| ADB 设备 / 端口 | `emulator-5554`（console 5554，adb 5555）；1080×2340，440 dpi |
| 运行方式 | 无窗口、软件 GPU（`-gpu swiftshader`）、4 核 / 4 GiB RAM、`-no-snapshot` |
| 历史临时审计 APK | `/tmp/opencode/meowo-emulator/meowo-alpha9-emulator-x86_64.apk`、`meowo-alpha10-emulator-x86_64.apk`、`meowo-alpha11-emulator-x86_64.apk`（历史构建，不能用于验证 Alpha.17/Alpha.16/Alpha.15/Alpha.14/Alpha.13/Alpha.12）；**无 Alpha.17/Alpha.16/Alpha.15/Alpha.14/Alpha.13/Alpha.12 模拟器 APK** |
| 日志/截图/PID | `/tmp/opencode/meowo-emulator/`（`emulator.log`、`emulator.pid`、`shots/`、`alpha10-shots/`、`alpha11-shots/`）与 `/tmp/opencode/emulator-qa/`（含 `FINDINGS.md` 与截图/日志） |
| Alpha.17 真机证据（本地，不提交） | `/tmp/opencode/meowo-device/`（`shots/01..29.png`、`shots/29-library-search-snippet.xml`、`alpha17-device-test-notes.md`、`device-notes-notes.md`、`device-notes-annotated.md`、`device-notes-annotated-20261220.pdf`、`logcat-after-cold-relaunch.log`、`d.py`）；Pixel 3 XL Android 15 / API 35 arm64，精确 `dist` APK（SHA256 `a6e62026...`）已安装留存 |
| Alpha.17 本机日志 | `/tmp/opencode/alpha17-verify.log`、`alpha17-stress.log`、`alpha17-build-linux.log`、`alpha17-build-android.log`、`meowo-alpha17-smoke.log`；冒烟目录 `/tmp/opencode/meowo-alpha17-smoke` |
| Alpha.16 历史日志（保留可清） | `/tmp/opencode/alpha16-verify.log`、`alpha16-stress.log`、`alpha16-build-linux.log`、`alpha16-build-android.log`、`meowo-alpha16-smoke.log`；冒烟目录 `/tmp/opencode/meowo-alpha16-smoke` |
| Alpha.15 历史日志（保留可清） | `/tmp/opencode/alpha15-verify.log`、`alpha15-stress.log`、`alpha15-build-linux.log`、`alpha15-build-android.log`、`meowo-alpha15-smoke.log`；冒烟目录 `/tmp/opencode/meowo-alpha15-smoke` |
| 历史 Alpha.14 本机日志（保留可清） | `/tmp/opencode/alpha14-verify.log`、`alpha14-stress.log`、`alpha14-build-linux.log`、`alpha14-build-android.log`、`meowo-alpha14-smoke.log`；冒烟目录 `/tmp/opencode/meowo-alpha14-smoke` |
| 历史 Alpha.13 本机日志（保留可清） | `/tmp/opencode/alpha13-verify.log`、`alpha13-stress.log`、`alpha13-build-linux.log`、`alpha13-build-android.log`、`meowo-alpha13-smoke.log`；冒烟目录 `/tmp/opencode/meowo-alpha13-smoke` |
| 并行审计临时产物 | `/tmp/opencode/audit-*/`（各审计子任务临时探针） |
| 额外本地构建产物 | `.tools/mupdf/mupdf-1.26.3-source/build/android-x86_64/obj/local/x86_64/*.a` 与 `/tmp/opencode/meowo-emulator/{core-x86_64,app-src}` |

启动命令（复现/重启用）：

```bash
export ANDROID_HOME=/home/mide/Android/Sdk JAVA_HOME=/usr/local/android-studio/jbr
export ANDROID_AVD_HOME=/home/mide/local_playground/Meowo/.tools/android-avd
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
mkdir -p /tmp/opencode/meowo-emulator
nohup emulator -avd meowo-audit -no-window -no-audio -no-boot-anim -no-snapshot \
  -gpu swiftshader -memory 4096 -cores 4 -netdelay none -netspeed full \
  > /tmp/opencode/meowo-emulator/emulator.log 2>&1 &
echo $! > /tmp/opencode/meowo-emulator/emulator.pid
adb wait-for-device
adb shell getprop sys.boot_completed   # 等待返回 1
```

### 5.2 清理步骤（审计完成后执行，仍有效）

```bash
export ANDROID_HOME=/home/mide/Android/Sdk JAVA_HOME=/usr/local/android-studio/jbr
export ANDROID_AVD_HOME=/home/mide/local_playground/Meowo/.tools/android-avd
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"

adb -s emulator-5554 emu kill || kill "$(cat /tmp/opencode/meowo-emulator/emulator.pid 2>/dev/null)" 2>/dev/null || true
sleep 2
avdmanager delete avd -n meowo-audit || true
rm -rf "$ANDROID_AVD_HOME"
sdkmanager --uninstall "system-images;android-36;google_apis;x86_64"
rm -rf /tmp/opencode/meowo-emulator /tmp/opencode/emulator-qa /tmp/opencode/audit-* /tmp/opencode/alpha11-avd /tmp/opencode/alpha11-qa
rm -rf /home/mide/local_playground/Meowo/.tools/mupdf/mupdf-1.26.3-source/build/android-x86_64
rm -f ~/.android/modem-nv-ram-5554 ~/.android/emu-last-feature-flags.protobuf ~/.android/emu-update-last-check.ini
# 可选：无其他模拟器时停止 adb
# adb kill-server
pgrep -af qemu-system || true
```

清理判定：无 `qemu-system-*` 进程、AVD 目录与系统镜像已删除、`/tmp/opencode` 审计临时文件已删除；SDK 中仅保留原有的 `emulator`/`platform-tools`/`build-tools`/`platforms`/`ndk`。若清理系统镜像时提示其他 AVD 正在使用，先确认没有其他 AVD 依赖该镜像。不要误删 `dist/`、构建产物或仓库文件。Alpha.17/Alpha.16/Alpha.15/Alpha.14/Alpha.13 日志与冒烟目录确认不再需要后可单独清理，不影响本清单。

**清理记录（2026-12-20，已执行）**：按负责人要求完整清理宿主机 Android 虚拟机设施：删除 AVD 目录 `/home/mide/local_playground/Meowo/.tools/android-avd`（含 `meowo-audit.avd`，约 2.1 GiB）、SDK `system-images;android-36;google_apis;x86_64`（约 4.3 GiB）与 `emulator` 包（37.2.12，约 863 MiB）、`.tools/mupdf/mupdf-1.26.3-source/build/android-x86_64`（约 265 MiB）、`/tmp/opencode/{meowo-emulator,emulator-qa,alpha11-qa}`（约 804 MiB）及 `~/.android` 的 `modem-nv-ram-5554`/`modem-nv-ram-5556`/`emu-last-feature-flags.protobuf`/`emu-update-last-check.ini` 与空 `avd/`；保留 `platform-tools`（adb）、`build-tools`、`platforms`、`cmake`、`ndk`、`cmdline-tools`、`sources`、`~/.android/adbkey` 与 `debug.keystore`。清理后 `sdkmanager --list_installed` 不含 `emulator` 与 `system-images`，无 emulator/qemu/flutter_tester 进程，`adb devices` 仅列出物理 Pixel 3 XL `8AFY0K01A`（未触碰真机及其数据）；根分区可用空间 66 GiB → 73 GiB。历史模拟器 APK/截图/日志目录已随清理移除；如需重建，按 §5.1/§5.2 重新安装 `emulator` 与系统镜像并重建 AVD。

### 5.3 模拟器 E2E 基线与 Alpha.10 x86_64 复测结果（历史；Alpha.10）

2026-12-19 先用审计前 x86_64 基线 APK 跑 E2E（历史证据 `/tmp/opencode/emulator-qa/FINDINGS.md`），发现高亮笔卡死、附件打开失败、返回重开误只读、200%/横屏布局截断、SAF 重名显示旧名、复数/tooltip/源页提示等问题。修复后使用由 Alpha.10 源码构建的 x86_64 审计 APK（versionCode 10 / versionName 1.0.0-alpha.10）在保留 AVD `meowo-audit` 复测；截图/XML 证据在 `/tmp/opencode/meowo-emulator/alpha10-shots/`（01..25）。关键通过：高亮 source-over 绘制/重开/force-stop 像素一致；附件 FileProvider 打开系统 chooser；返回后同进程重开保持可写；SAF 连续同名文件实际名 `... (1).png`/`.meowo`。未在修复后模拟器复测：旋转/200%/横屏、复数/tooltip/只读入口/源页提示、PDF 重名报告 UI、完整 SAF 取消/云盘/system viewer、压感/延迟/完整掌拒、源页 PDF 批注/导出回归。复测后模拟器已停止，无残留。**仅历史 Alpha.10，不适用于 Alpha.14/Alpha.13/Alpha.12/Alpha.11。**

### 5.4 Alpha.11 x86_64 审计模拟器 E2E（2026-12-19；历史，非 Alpha.17/Alpha.16/Alpha.15/Alpha.14/Alpha.13/Alpha.12 证据）

- 环境：保留 AVD `meowo-audit`（Android 16 / API 36，x86_64，1080×2340）；临时审计 APK `/tmp/opencode/meowo-emulator/meowo-alpha11-emulator-x86_64.apk`（46,118,247 B，SHA256 `e100527c917340cf62082250b29e8d2ce9f768a5236ab05a51946997190368fa`，versionCode 11 / versionName 1.0.0-alpha.11，由 Alpha.11 同源码构建，**不在 `dist/`**）；证据 `/tmp/opencode/meowo-emulator/alpha11-shots/`（01..38 png/xml）；受控测试 PDF `/tmp/opencode/meowo-emulator/alpha11-reader-test.pdf`（3 源页、文本、内部/外部链接、嵌套目录）；停止日志 `kill-alpha11.log`（主模拟器）与 `kill-alpha11-b.log`（第二个 AVD）。
- **实测通过的关键流程（Alpha.11 历史）**：PDF 导入后直接进入阅读模式（隐藏 tabs/编辑栏），中心点击显隐 chrome，右侧边缘点击翻页；书内搜索 `Quantum` 显示 3 个命中分组并可跳转/黄色 live 高亮；目录 `Chapter One`/`Chapter Two`/`Nested Section` 导航；书签 Add/Remove、编辑标签保存 `Reading Start`、Bookmarked 过滤；Annotate 中 Text select 选中 `selectable` 显示高亮/手柄/Copy 条，Copy 后显示 `Copied` 且系统剪贴板含 `selectable`；Page Text 显示提取文本与 `Copy all`；Pages 导航跳转/过滤/计数/插入笔记页（Ruled + At end 生成第 4 页）、Duplicate 第 5 页、Delete page 确认对话框后取消；第 1 页内部链接跳第 2 页；第 2 页外部链接打开应用内安全弹窗（不启动浏览器）并可 Copy；返回资料库显示作者/`Continue reading: Page 2 of 5`；Sort 菜单含 Recently updated/opened/created/Title A–Z；force-stop 冷启动保留 5 页与进度 `Page 5 of 5`，点击卡片恢复阅读模式第 5 页；从 launcher monkey 同进程重开仍可写/无只读横幅/进度保留；logcat 无 FATAL/ANR/SIGSEGV/E/flutter/E/AndroidRuntime。
- **历史未复测项**：真实 Android arm64 真机（无设备）；`dist/` arm64 APK 仅构建+静态校验；拖拽重排手势（仅验证插入/复制/删除确认取消/过滤）、200%/横屏人工回归、PDF/PNG/.meowo 重名导出 UI、完整 SAF 取消/云盘/system viewer、压感/延迟/完整掌拒/arm64 性能/长时间稳定性、源页 PDF 批注/导出回归；Linux 仅 8 秒冒烟；无 OCR。
- **停止与清理**：主 `emulator-5554` 与后台中断会话启动的第二个 `emulator-5556`（AVD `meowo-audit-b`）均已停止；`adb devices` 为空，无 qemu/flutter_tester/QA 脚本残留；AVD/系统镜像/临时目录保留（清理见 §5.2）。
- **上述所有内容仅适用于 Alpha.11**；Alpha.17 已在一台 Pixel 3 XL Android 15 真机完成两轮（核心 + exhaustive）验证及 PDF 自定义页码标签/排序/收藏/文件夹/回收站/设置补验（未在模拟器执行，见 §7 与真机报告），其余未覆盖项/其它设备仍待验收；Alpha.16 历史片段/页标签/导出范围、Alpha.15 滚动选择/搜索定位/文本框适应/清理、Alpha.14 富 Markdown/连续滚动与 Alpha.13/Alpha.12 的新功能（形状/样式/多选/背景/异步目录/只读 worker/已存文本搜索/笔刷预设与最近颜色/异步附件）均未在模拟器执行。

## 6. 发布验收门槛与当前状态

- `scripts/verify.sh --bench` 全绿（含 `python3 scripts/check_android_bridge.py`）；Release 基准与 `scripts/stress_large_pdf.sh` 结果记录在 §2 与 Alpha.17 报告；Linux release 构建成功且 8 秒冒烟无崩溃；Android arm64 APK 构建成功并通过 `--verify-only` 静态校验（精确 arm64 `.so` 集合）；真机清单中标注“已验证”的项有设备/构建/SHA256/结果记录（Alpha.17 Pixel 3 XL Android 15 两轮及标签/排序补验见 §7 与真机报告），未验证项明确列为限制，不得宣称完成；交付文档（计划、架构/格式/协议/UX/测试、README、AGENTS、报告、交接、决策）已与代码/实测同步。
- 当前状态（2026-12-20）：**Alpha.17 `dev-agent`（已合并 `feat/alpha11-reading-studio`）基于 Alpha.16 `f1f1f4c`；版本 `1.0.0-alpha.17+17` / core `1.0.0-alpha.17`；已本地提交 `998e4b7`（core：只读 Markdown 导出与版本，7 文件 +1,797/-3）、`eac1240`（app：搜索闭环/书签复制/Markdown 导出接线，23 文件 +2,754/-51）、`d868457`（docs）、`7ca9ed9`（release），未 push、未发布**。`scripts/verify.sh --bench` exit 0（GTest 123/123、9 套件；Flutter 513/513、31 文件；`flutter analyze` 零问题；bridge/脚本检查通过）；Release 基准/压力已复测 exit 0；Linux 8 秒冒烟 exit 124 无崩溃；Android arm64 debug 签名 APK（versionCode 17）已构建并通过 `--verify-only` 静态校验；`dist/` 已覆盖为 Alpha.17 且 `SHA256SUMS` 校验通过（旧 Alpha.16 二进制已移除）。**已验证**：Alpha.17 在 Pixel 3 XL Android 15 / API 35 arm64 真机安装精确 APK 并完成两轮（核心 + exhaustive）E2E 及 PDF 自定义页码标签/排序/收藏/文件夹/回收站/设置补验（§7；验证后源码/产物未改、哈希不变）。**未验证/限制**：x86_64 Android 模拟器未运行 Alpha.17、其它 Android 设备/OEM/Android 版本（含 Android 16/API 36）、Android 临时清理 Kotlin 运行期、Linux 完整人工交互验收、真机未覆盖的云盘/其它 SAF provider/系统分享/其它 viewer、PDF 重复名报告/取消、多页范围 custom/annotated/notes/bookmarked 子集提交、PDF 自定义页码标签非受控/畸形边界、书签复制失败路径、滚动选择反向/多行/手柄、附件未引用删除/竞态、压感主动笔/悬停/完整掌拒、资料库其它排序模式（最近创建/标题 A–Z）、文件夹重命名/删除、永久删除/清空回收站 purge、设置重启持久化及 locale/theme 组合、长时稳定性与 PSS/发热、系统剪贴板原始内容独立读回，以及 200% 竖屏资料库双标签最右关闭按钮轻微裁切和正文样式自定义色块 a11y 命名两条次要观察（未修复）；Linux/模拟器性能与手感测量仍有限。

## 7. Alpha.17 真实 Android 设备验证（2026-12-20，Pixel 3 XL / Android 15）

- 设备：Google Pixel 3 XL（`crosshatch`），Android 15 / API 35，arm64-v8a，1440×2960 @ 560 dpi，USB 连接（初始低电量 1%→3% 慢充，最终约 7% USB 充电，屏幕可能休眠；无活动触控笔）；此前未安装 `app.meowo`；文档不记录设备序列号。最终状态（补验结束）：字体缩放 1.0、竖屏/自动旋转恢复；应用仍安装/运行于资料库，All 3 文档（`alpha17-labels-test` 2 页自定义标签、已恢复并位于 `DeviceFolder`；`alpha17-device-test` 5 页进度第 4/5；`device-notes` 1 页含笔迹/附件），设置恢复 Theme 跟随系统/Language 跟随系统（中文界面）；测试数据与输出留存，未卸载/清数据。
- 构建/安装：`dist/meowo-1.0.0-alpha.17-android-arm64.apk`（**32,734,702 B**，SHA256 `a6e62026ed3beae86d2f5a3dcf5c97b6acb25cc19a2c4b54b785183df7723fdc`，versionCode 17 / versionName 1.0.0-alpha.17，Android Debug 证书 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`）；`adb install -r` **Success**。首次冷启动 1397 ms；force-stop 冷启动（PID 7792）375 ms。logcat 检查 `app.meowo` 无 `FATAL EXCEPTION`/ANR/SIGSEGV/`E/flutter`/`FileUriExposed`/`SecurityException`；仅一条无关系统 GMS（PID 3048，`com.google.android.gms` `FirstPartyBroadcaster`/`GoogleCertificatesRslt`）的 `SecurityException` 系统消息，非 `app.meowo`。
- 证据（本地，不提交）：`/tmp/opencode/meowo-device/shots/01..29.png` 与 `29-library-search-snippet.xml`（第一轮）、`30..74.png`（第二轮 exhaustive）、`75-page-labels-reader.png`/`76-page-label-ch5.png`（受控标签）、`77-library-sort-opened.png`/`78-final-library-3docs.png`（排序与资料库）、`79-library-favorites.png`（收藏过滤）、`80-settings-dark.png`（深色主题）；受控标签 fixture `/tmp/opencode/meowo-device/labels-test.pdf`（2 页 `/PageLabels << /Nums [0 << /S /r >> 1 << /S /D /St 5 /P (Ch.) >>] >>`）；拉取输出 `alpha17-device-test-notes.md`（48 B）、`device-notes-notes.md`（223 B）、`device-notes-annotated.md`（294 B）、`device-notes-annotated-20261220.pdf`（106,943 B，1 页 A4 PDF 1.7 无文本层）、`alpha17-device-test-annotated-20261220.pdf`（18,818 B，1 页 300×400 pts 未加密）、`alpha17-device-test-page-2.png`（10,826 B，600×800 RGBA）、`alpha17-device-test.meowo`（98,304 B，SQLite v2）；`logcat-after-cold-relaunch.log`。

**实测通过（核心 E2E）**：

1. **SAF PDF 导入/阅读 chrome/目录/书签**：Downloads 的 3 页受控 PDF `alpha17-device-test.pdf` 经 SAF 导入后直接进入阅读模式 `第 1 / 3 页`，顶部/底部 chrome 正常，中央点击隐藏/恢复 chrome；第 2 页加书签显示 `已添加书签` 且 tooltip 变为移除；目录 sheet `Chapter One`/`Chapter Two`，点 Chapter One 跳 `第 1 / 3 页`。
2. **Alpha.17 搜索闭环**：书内搜索 `Quantum` `3 处匹配`（Page 1/3/2/3/3/3 Source）；点 Page 2 结果关闭 sheet、跳 `第 2 / 3 页` 并自动缩放到约 ≥2× 黄色 `Quantum` 高亮居中，底部持久搜索条 `第 2 / 3 个` + 上一处/下一处/清除；下一处→`第 3 / 3 页`/`第 3 / 3 个`，上一处→`第 2 / 3 页`/`第 2 / 3 个`，清除→条消失且停留 `第 2 / 3 页`，未与底栏重叠。
3. **连续滚动/滚动文本选择**：切 `连续滚动`，上滑两次到 `第 2 / 3 页`、`第 3 / 3 页`（下一页禁用）；`选择文本` 点击单词显示选择预览（`Three’`）+ `复制`/`取消`，点 `复制` 显示 `已复制` SnackBar，取消后切回 `分页阅读`。未独立读回系统剪贴板原始内容。
4. **书签复制 Markdown**：书签 sheet 底部 `复制为 Markdown`，点击后按钮变 `已复制`；未独立读回系统剪贴板原始内容；只读/空列表等由自动测试覆盖。
5. **`export_markdown` 与 SAF/JSON1**：阅读器 More 菜单含 `导出 Markdown 笔记`；未批注 PDF 导出 SAF 建议名 `alpha17-device-test-notes.md`，SnackBar `已导出到 alpha17-device-test-notes.md`，设备文件 48 B，拉取内容精确 `# alpha17-device-test\n\n> Source: PDF · 3 pages\n`（源页无可见标注/正文省略）；**真实 Android 15 运行期 SQLite JSON1/只读导出通过**。导入 `device-notes.md`（富 Markdown fixture）后编辑器导出 `device-notes-notes.md`（223 B），内容为 `# device-notes\n\n## Page 1\n\n` + 原始 Markdown 正文逐字节保留；加 1 笔后导出 `device-notes-notes (1).md`（294 B），末尾 `Annotations: 1 stroke(s), 0 text box(es), 0 image(s), 0 attachment(s)`；SAF 同名重命名实际名在 SnackBar 显示正确。
6. **富 Markdown/编辑/形状/撤销重做/持久化**：真机富渲染 H1/粗斜体/行内 code/列表/静态任务/引用/等宽底色代码块/表格扁平 `A | B`；手指笔迹绘制 + 形状矩形 + 撤销两次/重做一次；force-stop 冷启动 375 ms 后资料库 2 文档、`alpha17-device-test` 进度 `继续阅读: 第 3 / 3 页`，重开 `device-notes` 笔迹存在且矩形按撤销状态不存在。
7. **附件/FileProvider/外部 viewer**：添加 `device-attachment.txt`（23 B）显示 `使用中 · 第 1 页`，删除禁用；点击行打开 Android 15 chooser，选 `HTML 查看程序` 外部 HTMLViewer 显示 `device attachment text`；无 FileUriExposed/SecurityException。
8. **PDF 导出（1 页）**：编辑器 `导出 PDF` 因 1 页直接 SAF 保存（无 6-chip 范围对话框），建议名 `device-notes-annotated-20261220.pdf`，完成对话框 `已导出页面：1`；设备文件 106,943 B，`pdfinfo` 1 页 595.276×841.89 pts A4 PDF 1.7 未加密，`pdftotext` 无文本（静态压平/转轮廓符合设计）。
9. **Alpha.16 历史资料库片段回归**：资料库搜索 `Quantum` 过滤到 `alpha17-device-test`，语义文本 `匹配上下文：b’Alpha Reading Studio’ b’Quantum notes and Zephyr search marker.’ ...`（截图/XML 29）。

**第二轮 exhaustive 补充通过**（截图 30–74）：

10. **内部/外部链接**：第 1 页内部链接跳 `第 2 / 3 页`（既有书签保留）；第 2 页外部链接显示应用内 `外部链接` 安全弹窗（不自动打开浏览器，`关闭`/`复制`，点击复制变 `已复制`，未独立读回剪贴板）。
11. **书签编辑/移除/复制**：编辑标签 `ReadingStart`（计数 `还可输入 40 个字符`→28 保存）、复制变 `已复制`、移除后空态 `还没有书签`/副文案且复制按钮隐藏。
12. **Alpha.16 6-chip PDF 范围 + Current 页导出**：书籍 `阅读工具` → `导出 PDF` 显示 6 chips：`全部（3 页）`/`当前页（2）`/`自定义范围` 可用，`有标注的页面（0）`/`笔记页（0）`/`已加书签的页面（0）` 禁用；选当前页导出 SAF 建议名 `alpha17-device-test-annotated-20261220.pdf`，结果 `PDF 导出完成`/`已导出页面：2`，18,818 B，`pdfinfo` 1 页 300×400 pts 未加密。
13. **PNG/.meowo 导出**：当前页 PNG SAF `alpha17-device-test-page-2.png` 10,826 B、600×800 RGBA；`.meowo` 副本 `alpha17-device-test.meowo` 98,304 B SQLite 3 application id 1296387927/user_version 2/24 pages。
14. **页面导航器**：非法/空页码本地化 `请输入 1 到 3 之间的页码。`，输入 3 跳第 3/3 页；`笔记`/`有批注` 过滤显示笔记页 `第 4 / 4 页，3 处批注`，`全部` 恢复；插入笔记页（`方格`/`在文档末尾`）得 4 页；页面背景改 `点阵` 持久化；复制当前页（5 页）；删除确认 `删除此页及其内容？` 取消/确认；原始 motion events 拖拽笔记页成功重排（5/5→4/5）。
15. **形状/画笔/橡皮/颜色/压感曲线对话框**：手指笔迹、矩形形状（菜单直线/箭头/矩形/椭圆）、撤销两次/重做一次；黄色半透明荧光笔；颜色对话框 `笔迹颜色` + 笔刷预设 `细 1.5 pt/标准 2.5 pt/粗 5.0 pt` + 8 色板，选红后出现 `最近颜色` 且选中红/`5.0 pt`；压感曲线对话框 `笔压感曲线` 图表/重置/取消/应用（手指操作）；橡皮将红笔迹擦成两段，撤销恢复。
16. **文本框/正文与样式/适应文本框**：插入文本框 `Device **Text** Box`、文本样式 30 pt/行高 2.0/100%/蓝/居中实时预览并渲染换行富粗体、`适应文本框` 收缩贴合；添加页面正文 `Page **body** note`、页面正文样式 24 pt/绿/居中渲染；次要 a11y 观察：正文样式颜色对话框自定义当前色块 content-desc 为 `笔迹颜色` 而非具体颜色名（未修复）。
17. **200% 字体 + 横屏回归**：`font_scale=2.0` 下资料库/编辑器/阅读器/搜索（3 命中与持久条 `第 1 / 3 个`→`第 2 / 3 个`）/页面导航器无溢出条纹或崩溃；横屏 200% 阅读器 chrome/资料库页签关闭按钮完整/页面导航器 3 列可滚动。次要 P3 观察（未修复）：200% 竖屏资料库双文档标签时最右 `alpha17-device-test` 标签及关闭按钮被右缘裁切约 8 px（`[1432,171][1440,311]`），横屏正常；事后恢复 `font_scale 1.0`/自动旋转/竖屏。

**后续补验通过**（截图 75–80）：

18. **PDF 自定义页码标签**：受控 2 页 `/PageLabels` fixture 推 `/sdcard/Download/alpha17-labels-test.pdf` 经 SAF 导入，阅读器底栏立即显示 `第 i / 2 页`，下一页显示 `第 Ch.5 / 2 页`；无崩溃/无 `E/flutter` 错误（仅该受控 fixture，其它 malformed/边界仍自动测试）。
19. **资料库 Recently opened 排序**：3 文档下排序菜单 `最近修改`/`最近打开`/`最近创建`/`标题 A–Z`，选 `最近打开` 顺序 `alpha17-labels-test`、`alpha17-device-test`、`device-notes`；恢复默认 `最近修改` 后显示 3 文档。
20. **收藏/Favorites 过滤**：卡片菜单含 `打开`/`导出 .meowo 副本`/`重命名`/`收藏`/`移动到文件夹`/`移到回收站`；对 `alpha17-labels-test` 点 `收藏` 后 Favorites chip 显示 `收藏 · 1 个文档` 且仅该书（截图 79；更早空收藏过滤也曾验证）。
21. **文件夹新建/移动**：顶部文件夹 sheet 列出 `全部`/`收藏`/`回收站` + 文件夹列表与 `新建文件夹`；创建对话框标题 `新建文件夹`、计数 `还可输入 80 个字符`，创建 `DeviceFolder`；卡片 `移动到文件夹` 对话框列出 `未分类`/`DeviceFolder`；将 `alpha17-labels-test` 移入后 folder chip 显示 `DeviceFolder · 1 个文档` 且仅该书；移入回收站后 folder chip 保留在顶部显示 0 文档、恢复后回到 1 文档；无崩溃。文件夹重命名/删除未测。
22. **回收站移入/恢复**：卡片菜单 `移到回收站` → 确认 `移到回收站`/`将 1 个文档移到回收站。`/`取消`/`确定`；确认后 folder 变 0；Trash chip 显示 `回收站 · 1 个文档`，卡片 `alpha17-labels-test`，头部 `清空回收站`；卡片 more 菜单 `恢复`/`永久删除`；点 `恢复` 后回收站空态 `回收站是空的`（0 文档）、All 恢复 3 文档；无崩溃。永久删除/清空回收站 purge 未测。
23. **设置语言/主题**：齿轮对话框标题 `设置`，语言 `跟随系统`/`简体中文`/`English`，主题 `跟随系统`/`浅色`/`深色`，资料库位置 `/data/user/0/app.meowo/files/library`，`版本 · 1.0.0-alpha.17`；点 English 后对话框/资料库标签立即切英文（`Settings`/`Language`/`Theme`/`System/Light/Dark`/`Library location`/`Version · 1.0.0-alpha.17`/`Close`）；点 Dark 应用深色主题（截图 80）；恢复 Theme 跟随系统、Language 跟随系统后回中文界面并关闭对话框。未测重启持久化及其它 locale/theme 组合。最终设备状态：资料库 All 3 文档（`alpha17-labels-test` 恢复且位于 `DeviceFolder`），设置恢复跟随系统/中文，字体 1.0/竖屏，应用仍安装/运行，测试数据未清理。

**真机未覆盖/仍属限制**（详见 [真机验证报告](reports/2026-12-20-alpha17-real-device-verification.md) §4）：仅 Pixel 3 XL Android 15 / API 35 单设备单系统，其它 OEM/Android 16/API 36/平板未验证；无主动触控笔（压感/侧键/悬停未测）、完整掌拒/多指误触未系统化测试；PDF 自定义页码标签仅受控 fixture，复杂/畸形/重复/超长/控制字符边界仅自动测试；云盘/其它 SAF provider、系统分享/其它 viewer（仅 chooser→HTMLViewer）、PDF 重复名报告/取消路径、多页范围 custom/annotated/notes/bookmarked 子集提交未测；书签复制失败路径、滚动选择反向/多行/手柄、附件未引用删除/竞态、资料库其它排序模式（最近创建/标题 A–Z）、文件夹重命名/删除、永久删除/清空回收站 purge、设置重启持久化及其它 locale/theme 组合、系统剪贴板原始内容独立读回未测；Android 7 天清理 Kotlin 与原生 `meowo-open` 清理路径仍未运行期验证；未做长时稳定性/性能 PSS/发热；200% 竖屏多标签关闭按钮轻微裁切与正文自定义色块 a11y 命名两条次要观察已记录未修复；x86_64 模拟器 Alpha.17 未运行；历史 Alpha.11 x86_64 模拟器 E2E 不覆盖 Alpha.17。
