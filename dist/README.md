# Meowo Alpha.17 构建产物（`1.0.0-alpha.17+17`）

- 版本：`1.0.0-alpha.17+17`（核心 `1.0.0-alpha.17`）
- 日期：2026-12-20
- 分支：`feat/alpha11-reading-studio`，基线 Alpha.16 `f1f1f4c`
- 说明：本目录只包含本地内部测试产物，不是正式发布；APK 使用 Android Debug 证书签名，不能用于商店发布。
- 二进制文件由 `.gitignore` 忽略（`dist/*.apk`、`dist/*.tar.gz`）；版本库只跟踪本说明与 `SHA256SUMS`。

## 产物与校验

| 产物 | 大小 | SHA256 |
|---|---:|---|
| `meowo-1.0.0-alpha.17-linux-x64.tar.gz` | 42,144,264 B | `5a24719c8fa5cbce742605e8e81917eeaa78605a0ef83d0f350ca9b37335fd1d` |
| `meowo-1.0.0-alpha.17-android-arm64.apk` | 32,734,702 B | `a6e62026ed3beae86d2f5a3dcf5c97b6acb25cc19a2c4b54b785183df7723fdc` |

- 旧 Alpha.16 二进制已移除；`SHA256SUMS` 已更新，`sha256sum -c SHA256SUMS` 通过。
- Linux 包顶层目录 `meowo-1.0.0-alpha.17-linux-x64/bundle/meowo`；解压后 8 秒冒烟 `exit 124`（正常超时，无崩溃），日志 `/tmp/opencode/meowo-alpha17-smoke.log`，仅显示 Impeller OpenGLESSDF 与 GTK cursor theme 提示。
- Android APK：package `app.meowo`，versionCode `17`，versionName `1.0.0-alpha.17`，compileSdk 36，minSdk 31，targetSdk 36；仅 `arm64-v8a` 四个 `.so`：`libapp.so` 8,389,512 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,714,056 B；Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`（SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`，MD5 `85c9628a7275923d0f30d6a55b812e63`）；`scripts/build_android_apk.sh --verify-only` 静态校验通过。

## 验证与性能（2026-12-20 实测）

- `scripts/verify.sh --bench` exit 0（日志 `/tmp/opencode/alpha17-verify.log`）：
  - Android bridge 静态断言与脚本语法通过；C++ Debug 构建通过；CTest wrapper **1/1** 通过；
  - GTest **123/123 用例、9 套件**（此前 8 套件 108；新增 `MarkdownExport` 15 用例，workspace 26、book_reader 37 等其余保持）；
  - `flutter gen-l10n` 通过；`flutter analyze` **No issues found**；Flutter **513/513、31 个测试文件**。
- Release 基准：`create_500_pages_ms` 21.004229、`open_500_page_doc_ms` 2.967069、`load_empty_page_in_500_doc_ms` 0.299733、`save_20k_strokes_ms` 508.745772、`load_20k_strokes_ms` 182.169905、`save_single_element_avg_ms` 6.0493615200000015、`add_64mib_asset_ms` 133.476665、`extract_64mib_asset_ms` 25.693109、`peak_rss_mib` 144.72265625（500 页后 RSS 12.08984375 MiB）。
- 压力测试 exit 0（日志 `/tmp/opencode/alpha17-stress.log`）：
  - 120 MiB 矢量 PDF：source 125,830,077 B，import 476.145671 ms，render_svg 225.186724 ms，get_page 0.261628 ms，export 220.151507 ms，2 页，fallback 0，输出 3,754 B，峰值 RSS 14.55859375 MiB，`vector` = `svg`；
  - 329 MiB PNG 回退 PDF：source 344,982,461 B，import 1298.008133 ms，render_svg 0，get_page 0.246529 ms，export 7.599019 ms，2 页，fallback 2，输出 12,697 B，峰值 RSS 14.66796875 MiB，`vector` = `raster`（`large_source_raster`）。

## Alpha.17 主要变化（schema v2 与既有设置不变）

1. **书内搜索面板活动行自动滚动**：结果改为有界 `SingleChildScrollView` + `Column`（全局最多 200 条），每个匹配行稳定 `GlobalKey`；打开带有效活动命中、活动索引变化与 `searchNavigationGeneration` 变化（同索引重选）后 post-frame `ensureVisible(alignment: 0.5, duration: zero)`；仅在 mounted/未释放/控制器一致/索引有效时执行，不干扰无关刷新与手动滚动；保存失败内联错误与已存文本提示逻辑保持。
2. **阅读器持久搜索命中条**：`ReaderSearchMatchBar`（key `reader-search-bar`）位于文本选择条之后、与 `ReaderBottomChrome` 同处 chrome 可见性包装（隐藏时 `ExcludeFocus`/`ExcludeSemantics`/`IgnorePointer`）；显示 `searchMatchPosition`/`searchMatchCountText`/`searchLoading`/`errorCodeText`/`searchNoResults`；上一处/下一处（loading/error/无匹配禁用）与清除（始终可用）按钮 key `reader-search-prev`/`reader-search-next`/`reader-search-clear`，44px 触控；打开搜索面板时隐藏；已存文本回退仅显示信息图标 `reader-search-text-only`（单一显式语义 + `Tooltip(excludeFromSemantics: true)`），步进成功显示既有 SnackBar，且按底部栈实际高度提升 SnackBar 边距避免遮挡；只读零写入。
3. **分页画布搜索命中定位**：`CanvasViewState` 观察 `searchNavigationGeneration`，仅在书籍阅读模式/分页布局/源页匹配/有效 quad 点且 post-frame 复核通过时调用 `revealPagePoint`（最小 2.0×、居中并 clamp、只更新 zoom/scale/offset/fit 标记）；不重建静态 Picture/不进入导出；无效或空 quads（含已存文本）、笔记页、滚动模式、清空搜索、保存失败导航保持视口不动；滚动模式既有命中精确滚动逻辑保持不变。
4. **书签“复制为 Markdown”**：`BookmarksSheet` 新增纯生成按钮 `bookmarks-copy-markdown`，按文档页序、跳过孤儿、重复页去重保留首次、稳定排序；标题回退 `untitled`；行/标题转义 Markdown 标点并折叠换行分隔符；空白标签不追加后缀；成功复制到系统剪贴板、失败内联 `bookmarks-copy-error`；编辑标签或删除书签后复制状态重置；仅剪贴板、无文档/设置/文件写入，只读可用。
5. **只读原生 Markdown 笔记导出 `export_markdown`**：请求 `{documentId,targetPath,overwrite?}` → 响应 `{path,size}`；加入 `kAllowedWhenReadOnly` 白名单、未加入 Dart `_workerWriteOps`，可只读/worker 执行；复用严格请求校验、导出目标验证与 `publish_temp_file` 原子发布（缺失父目录/已有目标/目录/符号链接/特殊文件安全拒绝且不触碰旧目标，占位临时文件仅在独占创建成功后纳入清理）；单个只读延迟事务快照；仅投影正文/可见文本元素/计数，不读取笔迹/图片/附件 `data_json`、不提取源资产、不调用 MuPDF/OCR。确定性的笔记 Markdown v1 输出：净化单行标题、书籍作者/原题/格式与页数元数据引用、按页 `## Page N`（书籍附 `(Source)`/`(Note)`）、原始正文 Markdown、可见图层文本框按 `(y,x,id)` 排序（隐藏层排除、锁定可见层包含、纯空白框输出跳过但仍计入标注计数）、可见标注计数行、仅当书籍源页存在可见标注时附带存储 `text_content` 的自适应反引号围栏（≤256 KiB、UTF-8 边界截断、空白省略）；不包含书签/阅读进度/设置/笔迹转储。严格校验损坏 `body_json` 与 `page_index`（非负连续整数），SQLite JSON1 依赖；每页仅持有一页正文与当前页文本框向量。Dart 仓库/控制器异步导出接线，顶部菜单与阅读器 More 菜单入口 `exportMarkdown`，建议文件名 `<title>-notes.md`，复用保存 flush、系统保存位置选择、覆盖确认、提交/丢弃与成功/失败 Snackbar，只读可导出。
6. **新增 ARB 键（2 个，中英同步）**：`copyBookmarksMarkdown`（`Copy as Markdown`/`复制为 Markdown`）、`exportMarkdown`（`Export notes as Markdown`/`导出 Markdown 笔记`）；仅由 `flutter gen-l10n` 生成。
7. **保留既有能力**：Alpha.16 搜索片段/PDF 页码标签/导出范围，Alpha.15 滚动选择/搜索精确滚动/`meowo-open` 清理/文本框适应，以及富 Markdown、形状、样式、多选、背景、笔刷预设与最近颜色、异步附件、只读阅读工作台。

## 数据与兼容

- `.meowo` 与 workspace 仍为 **schema v2**；无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/设置键；`export_markdown` 是加性只读原生 op，响应与错误复用既有协议/错误码；输出仅写入用户选择的 Markdown 目标。
- `reading.*`/`bookmarks.*`/`editor.recentColors`/`reader.layout` 仍仅存 workspace settings，不在 `.meowo` 快照；Alpha.16 工作区可直接打开。
- 只读工作区、只读 worker 回退语义与只读白名单保持；Alpha.17 导出在只读工作区可执行且不修改资料库/文档。
- 原始 Markdown、页面几何、PDF/PNG/`.meowo` 导出管线与 `.meowo` 文件保持不变。

## 真机验证（Pixel 3 XL / Android 15 / API 35 / arm64-v8a）

- **已验证**：`dist/meowo-1.0.0-alpha.17-android-arm64.apk` 通过 `adb install -r` 安装到真实 Pixel 3 XL（Android 15 / API 35 / arm64-v8a / 1440×2960），安装后 `versionCode 17 / versionName 1.0.0-alpha.17`，并完成两轮真机 E2E（证据 `/tmp/opencode/meowo-device/shots/` 01..74；日志 `/tmp/opencode/meowo-device/logcat-after-cold-relaunch.log`）。测试用手机系统为 Pixel 3 XL 原始 Android 15，应用为 Debug 签名内部测试包；测试数据与 APK 留在设备。
- **第一轮核心**：冷启动 1397 ms（后续 force-stop 冷启动 PID 7792 / 375 ms）；PDF 导入进入阅读模式，目录/书签/高亮搜索 `Quantum` 3 处匹配、分页命中 ≥2× 居中、持久搜索条步进/清除；连续滚动、滚动内文本选择复制（成功状态）、书签复制 Markdown；Markdown 笔记导出真实 SAF 保存（48 B / 223 B / 294 B，真实设备 SQLite JSON1 运行期通过，同名系统重命名 `device-notes-notes (1).md` 且 Snackbar 实际名）；富 Markdown 导入渲染；手指笔迹 + 形状矩形 + 撤销/重做 + force-stop 重开持久化；附件 SAF 添加、系统 chooser、HTML 查看程序真实打开 `device-attachment.txt`；1 页 PDF 导出（106,943 B，A4，文字轮廓化无文本层）；资料库搜索 `Quantum` 片段。
- **第二轮补充**：内部链接 page1→page2、外部链接安全弹窗（不自动打开浏览器）与复制；书签改名 `ReadingStart`、移除后空态与复制按钮隐藏；**6-chip PDF 导出范围对话框**（全部 3 / 当前 2 / 自定义启用，有标注/笔记/有书签 0 禁用）→ 当前页导出 18,818 B / 300×400 pt 1 页 PDF；PNG 导出 10,826 B / 600×800 RGBA 非空；`.meowo` 导出 98,304 B / SQLite v2（app id 0x4D454F57）；页面导航器数字跳转（空输入本地化错误、输入 3 跳 page3）、笔记/有批注筛选、插入方格笔记页、页面背景改点阵、复制页、删除页确认与取消/确认、长按拖拽重排笔记页（当前页边框 5/5→4/5 验证）；文本框插入 `Device **Text** Box`、文本样式 30 pt/行高 2.0/蓝色/居中、适应文本框；页面正文 `Page **body** note`、正文样式 24 pt/绿色/居中；矩形/高亮/红笔/橡皮分割 + 撤销/重做、颜色预设与最近颜色、压感曲线对话框；**自定义 PDF 页码标签**（受控 2 页 PDF `/PageLabels`：`/S /r` 显示 `第 i / 2 页`，`/P (Ch.) /St 5` 显示 `第 Ch.5 / 2 页`，截图 75/76）；资料库排序 `最近打开` 按最近访问重排 3 个文档（截图 77）；资料库收藏切换 + 收藏筛选（1 文档，截图 79）、新建 `DeviceFolder` 文件夹 + 移动文档 + 文件夹过滤（1 文档）、移入回收站确认 + 回收站卡片恢复 + 空回收站状态（All 恢复 3 文档）、设置对话框语言切换 English 即时生效、主题切换深色（截图 80）并恢复 `跟随系统`/中文（版本显示 `1.0.0-alpha.17`）；**200% 字体与横屏**下资料库/编辑器/阅读模式/搜索面板/持久搜索条/页面导航器均可用，恢复字体 1.0 与竖屏。
- **明确限制/未验证**：仅单台 Pixel 3 XL Android 15 真机验证；其它 OEM/设备/Android 版本（含 Android 16/API 36）未验证；**x86_64 Android 模拟器未运行 Alpha.17**（Alpha.11 历史 x86_64 E2E 仅历史）；无触控笔压感/悬浮/按键与完整掌拒（仅手指+adb 输入），未测 SAF 云盘/provider/system viewer 其它选项/PDF 重名报告 UI/多页自定义范围提交/书签复制失败强制路径/附件未引用删除与竞态/滚动选择反向多行手柄/资料库其它排序模式（最近创建、标题 A–Z）/文件夹重命名与删除/永久删除与清空回收站/语言主题重启保持/Android 7 天清理 Kotlin 运行期/长时间稳定性与 PSS/发热。200% 字体竖屏资料库在多文档标签时最右标签关闭按钮被屏幕边缘部分裁剪（界面无崩溃；横屏 200% 可完整显示）为已观察 P3 版式项；正文样式当前自定义色块的无障碍标签为 `笔迹颜色`（非特定色名）为已观察 P3 命名项。剪贴板只验证成功 UI 状态（`已复制`），未独立读取文本内容；logcat 无 `app.meowo` FATAL/ANR/SIGSEGV/E/flutter；系统 GMS 有一条无关 `FirstPartyBroadcaster` SecurityException。
- Linux 仅 8 秒无窗口冒烟，未做完整人工交互验收；屏幕阅读器/键盘完整审计、长时间稳定性均未在真机完整验证。
- Markdown 笔记导出：仅保存的笔记/可见文本与 book 源页已存文本，不导出笔迹/图片/附件/书签/进度/设置、无 OCR/MuPDF 实时提取；结构标题为固定英文；不提供进度/取消（`_runExport` 仅互斥防重入，导出在 worker 执行，完成后原子发布）；正文/文本框只逐页排序输出、不做语义重排；损坏 `body_json`/`page_index` 拒绝导出；依赖构建时 SQLite JSON1（Pixel 3 XL Android 15 已验证，其它 Android 版本未验证）；空白文本框不计入正文但仍计入标注计数。原始数据文件不改写。
- 滚动内文本选择仍只支持单页，跨页/自动滚动延后；滚动布局仍无缩放/平移/双页；分页搜索定位到 ≥2× 后沿用既有缩放约束（重置 fit 前边缘点击/滑动翻页禁用）；PDF 导出仍为静态压平、无文本层。
- Alpha.16/15/14/13/12/11/10 的测试、基准、模拟器和产物均属历史记录，不代表 Alpha.17；模拟器保持停止，AVD/镜像/临时目录仍保留（清理见 `docs/agent/testing.md` §5.2）。
- 其它既有范围：无 OCR；结构化目录/文本层/链接仅矢量 PDF；`extract_asset` 同步 API 保留；Android 7 天临时清理 Kotlin 路径仅静态断言与 Dart 单测；完整 AGPL-3.0 文本与最终依赖许可证包未包含；无 push、未发布。

历史记录见 `docs/agent/reports/2026-12-21-alpha16-library-labels-export.md`、`docs/agent/reports/2026-12-20-alpha15-scroll-polish.md`、`docs/agent/reports/2026-12-20-alpha14-rich-reader.md` 与 `docs/agent/reports/2026-12-20-alpha17-search-followthrough.md`（同步后）。
