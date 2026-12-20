# Meowo Alpha.15 构建产物（1.0.0-alpha.15+15）

- 版本：`1.0.0-alpha.15+15`（核心库 `1.0.0-alpha.15`）
- 日期：2026-12-20
- 分支：`feat/alpha11-reading-studio`（本地提交，未 push、未发布）
- 说明：Alpha.15 在 Alpha.14 基础之上新增连续滚动内 PDF 文本选择/复制、页内搜索命中精确滚动定位、`meowo-open` 有界 7 天临时目录自动清理（Dart + Android）以及文本框“适应内容”高度操作。

## 产物与校验

| 产物 | 大小 | SHA256 |
|---|---:|---|
| `meowo-1.0.0-alpha.15-linux-x64.tar.gz` | 42,075,501 B | `9ed4913236af8899c794251eeb206f80fd45bdfce583f28937dba0ab6ff3ee73` |
| `meowo-1.0.0-alpha.15-android-arm64.apk` | 32,681,646 B | `b67b3c9c2fc0a91211358be9de48562e23e79e49e5fc71e647e2eb233f2d3279` |

- 旧 Alpha.14 二进制已从 `dist/` 移除；`SHA256SUMS` 已更新，`sha256sum -c SHA256SUMS` 通过。
- `dist/*.tar.gz` 与 `dist/*.apk` 按仓库既有 `.gitignore` 规则不入库；本地发布提交只跟踪 `dist/README.md` 与 `dist/SHA256SUMS`。

### Linux x64

- 包内顶层目录 `meowo-1.0.0-alpha.15-linux-x64/bundle/meowo`（另有 `.bin`、Flutter/Linux 运行库与启动包装脚本）。
- 解压后执行 `timeout 8s .../bundle/meowo`：退出码 `124`（正常超时），无崩溃；日志 `/tmp/opencode/meowo-alpha15-smoke.log` 仅见 Impeller OpenGLESSDF 提示与无害的 GTK 光标主题消息（`Unable to load  from the cursor theme`）。
- 仅做 8 秒冒烟与自动门禁，未做完整人工交互验收。

### Android arm64

- 包名 `app.meowo`，versionCode `15`，versionName `1.0.0-alpha.15`，compileSdk `36`，minSdk `31`，targetSdk `36`，仅 `arm64-v8a`（未包含其他 ABI）。
- `.so` 大小：`libapp.so` 8,389,512 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,661,000 B。
- 签名：Android Debug 证书，SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`（SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`）；`scripts/build_android_apk.sh --verify-only` 静态校验通过。
- **仅构建 + 静态校验 + debug 签名（内部测试用，不能用于商店发布）；未在模拟器或真实 Android 设备运行。**

## 已实测的自动门禁与性能

`scripts/verify.sh --bench` exit 0：

- Android bridge 静态校验与脚本语法检查通过（含 Alpha.15 清理相关静态断言）；C++ Debug 构建成功；CTest **1/1** 通过。
- 直接 GTest：**97/97 用例、8 套件**通过（Workspace 21、DocumentStore 7、AssetStore 6、BookImport 11、BookExport 11、MupdfImport 3、MupdfExport 7、BookReader 31；Alpha.15 未改原生功能/测试，仅核心版本字符串更新）。
- `flutter gen-l10n`、`flutter analyze` **No issues found!**、Flutter 测试 **442/442**（27 个测试文件）。
- Release 基准（Linux x64）：
  - `add_64mib_asset_ms` 115.102358
  - `create_500_pages_ms` 20.551986
  - `extract_64mib_asset_ms` 22.990748
  - `load_20k_strokes_ms` 175.572861
  - `load_empty_page_in_500_doc_ms` 0.27532
  - `open_500_page_doc_ms` 2.767018
  - `save_20k_strokes_ms` 498.921385
  - `save_single_element_avg_ms` 5.54751804
  - `peak_rss_mib` 144.49609375；`rss_after_20k_strokes_mib` 144.49609375；`rss_after_500_pages_mib` 11.859375
- 压力测试 `scripts/stress_large_pdf.sh` exit 0：
  - 120 MiB 矢量 PDF：`source_bytes` 125,830,077；导入 456.848561 ms；`render_svg` 221.998949 ms；`get_page` 0.24324 ms；导出 227.075557 ms；2 页、矢量 2 页、回退 0 页、输出 3,754 B、`peak_rss_mib` 14.13671875。
  - 329 MiB PDF（PNG 回退）：`source_bytes` 344,982,461；导入 1,168.459449 ms；`render_svg` 0 ms；`get_page` 0.258763 ms；导出 7.816466 ms；2 页、`large_source_raster` 回退 2 页、输出 12,697 B、`peak_rss_mib` 14.31640625。

## Alpha.15 主要变化

### 连续滚动内文本选择与复制（单页锚点）

- 新增共享纯命中辅助模块 `reader_text_selection.dart`（扁平化字形/quad、容差 `max(6, fontSize*0.8)`、边界优先/中心平分、有限值保护）；分页与滚动共享同一命中语义，分页行为不变。
- 滚动阅读模式下 `EditorTool.textSelect`/`Select Text`/`T` 保持在连续滚动布局中（不再静默切换到分页或改写 `reader.layout`）；仅允许 Hand/Text Select，其他工具被拒绝。已在 Text Select 时再次点击不会提交锚点/清除现有选择。
- 控制器新增 `readerTextLinesForDocumentPage` 与 `ensureReaderTextLinesForPageIndex`（单源页加载去重、复用当前 pending 批次、缓存提升、LRU 保护、失败/不可用集合、generation/dispose 守卫、只读允许）。布局切换、离开阅读模式、页面导航/结构调整/重排/撤销及文本不可用会清除选择。
- 滚动页内文本框指针选择：文本光标、手柄命中 `16/scale`、拖拽阈值 `2/scale`、点词/拖拽/反向/跨行/取消；非锚点可见页异步预检后在**不滚动**的情况下固定/同步当前页（模型确保、pin/anchor、`noteReaderScrollAnchor`、只读同步验证与窗口强制报告；失败回滚并恢复待提交锚点同步）。只读选择复制不写设置/文档。
- 选择只在 `_ReaderOverlayPainter` live overlay 绘制（强调色 `0xFF275D8C` alpha .26、手柄半径 `6.5/scale`、边框 `1.3/scale`），不进入静态 `ui.Picture` 或导出。实际用户滚动/间隙拖拽/滚轮/`scrollBy`/跳转/尺寸变化/工具/布局/控制器切换/销毁都会清除选择；无选择时滚动保持零通知。
- 明确延后：跨页选择、拖拽手柄自动滚动、连续在滚动画布上批注/编辑。在 Text Select 模式下页内拖拽用于选择文本而不会滚动页面；请使用 Hand 工具、页间隙/chrome、滚动条或键盘滚动。

### 页内搜索匹配精确滚动定位

- `ReaderScrollView` 观察当前搜索匹配、结果身份及新增单调 `EditorController.searchNavigationGeneration`（每次成功 `goToSearchMatch` 递增，含同索引重复选择与单结果 `nextSearchMatch` 回绕）；与控制器页面跳转合并。
- 有效 quad 中心映射到 `ReaderScrollMetrics.offsetForPagePointAtReadingLine`（25% 阅读线，有限值裁剪）；空/非法 quad（存储文本回退模式）回退页顶；清除选择；离开滚动/切布局/清搜索/销毁/人工滚动会清除待处理目标。普通页面/目录/书签/Pages/链接跳转仍回页顶。只读不写文档、不重建静态 Picture、不产生保存批次；同页/跨页重复选择当前活动匹配会重新定位。
- 新增纯辅助 `readerSearchMatchPagePoint` 与 `offsetForPagePointAtReadingLine`。进入滚动时已有活动匹配按页顶初始化（不自动跳转）。

### `meowo-open` 有界 7 天自动清理（Dart + Android）

- 新增 `open_temp_cleanup.dart`：仅遍历系统临时目录下 `meowo-open` -> 安全文档目录 -> 严格 UUID 叶子真实目录，仅删除早于 7 天的叶子目录（`modified<=now` 且时间差 ≥ 7 天），跳过未来/stat 失败/符号链接/特殊文件/根与文档父目录/未预期条目；检查前与删除前均复检进程内保护注册表；每轮有界（扫描最多 512 项、删除最多 64 个叶子），错误吞掉；不触碰 `meowo-assets-*` 或原生临时目录。
- `MeowoApp`/`MeowoShell` 首帧后触发，12 小时间隔定时、恢复前台至少间隔 6 小时、单飞、销毁取消定时器；`protectOpenTempPath` 在 `EditorController.openAsset` 创建唯一 `meowo-open/<docId>/<uuid>/<safeName>` 前注册叶子路径；测试通过 `createHarness`/`pumpMeowoApp` 注入 no-op 清理避免触碰宿主临时目录。
- Android `MainActivity.kt` 在现有 `ioExecutor` 上后台清理：验证 `cacheDir/meowo-open` 规范路径位于缓存目录内且为真实非符号链接目录；仅匹配 `staged-<uuid>` 直接叶子真实目录且超过 7 天；进程内 `openedStagedPaths` 保护在复制前登记、仅在创建/启动失败且安全删除成功后移除、成功启动保持进程生命周期保护；两遍 NIO `Files.walkFileTree` 不跟随符号链接且有界；失败清理复用安全 `deleteStagedDirSafely`；不改变 FileProvider/Manifest/MethodChannel 契约。`scripts/check_android_bridge.py` 增加相应静态断言。
- 局限：清理为 best-effort，不是原子删除事务；跨进程/重启竞态与外部查看器持有超过 7 天的旧文件不可保证；Android 清理仅静态断言 + Dart 清理单测，未在真机/模拟器运行验证；点击查看不会立即删除文件（失败提取目录在本次保持既有保留语义）。

### 文本框适应内容（Fit text box）

- `EditorController.fitTextElementToContent(id)` 使用共享 `measureMarkdownText` 按当前 Markdown/宽度/字号/行高/颜色/对齐/透明度测量，设置 `h=max(24, ceil(measured.height))` 并裁剪到页面/无限画布边界；保留 x/y/w/Markdown/样式，修复非有限几何；仅可写、页面存在、可见未锁层、存在的文本元素；单次 `'text'` 历史并正常保存/导出。`updateTextElementStyle` 保持不自动改高度。
- SelectionBar 新增 44×44 图标按钮 key `selection-fit-text`，tooltip `fitTextBox`（英文 `Fit text box`、中文 `适应文本框`），仅在单选文本元素时显示，只读禁用；操作 await 后复核 mounted/disposed/只读/页面/元素身份。边界情况：若文本框靠近页底，可能保守修复 y 以保留最小 24 高度。
- 新增 l10n 键：`fitTextBox`（中英 ARB + `flutter gen-l10n` 生成文件）。

### 保留 Alpha.14 / Alpha.13 / Alpha.12 / Alpha.11 能力

- Alpha.14：共享富 Markdown 画布/缩略图/PNG/PDF 叠加层渲染（直接依赖 `markdown` 7.3.1，展示层子集与有界回退）、书籍连续垂直滚动阅读 MVP（`reader.layout` / `ReaderLayout { paged, scroll }`、懒加载自定义 sliver、独立滚动矢量缓存 6 页/活跃 ≤5、PNG 回退后升级 SVG、错误显式重试）。
- Alpha.13：非矢量书籍源页 `text_content` 书内搜索回退（`mode:"auto"`、无坐标高亮、`searchTextOnlyNotice`、ASCII-only 折叠、字面量 KMP、200 上限、取消无残留）；笔刷预设与最近颜色（`editor.recentColors` ≤8 个不透明色/≤256 B）；异步附件列表/删除（`listAssetsAsync`/`deleteAssetAsync`、严格解析、只读保护、并发与错误守卫）。
- Alpha.12：形状工具（线/箭头/矩形/椭圆，普通 `StrokeElement` 折线）、文本/正文样式、多选/全选/加选套索并集、6 向对齐、水平/垂直分布、层内前后排列、页面背景编辑、异步资产提取、精确缩略图失效、异步资料库目录刷新、原生只读 worker 回退。
- Alpha.11：阅读模式、文本选择复制、书内搜索高亮、目录、Page Text、书签、Pages 导航与笔记页、链接导航/安全复制弹窗、阅读进度与最近打开排序。

## 数据与兼容

- `.meowo` 文档与 workspace 仍为 **schema v2**；Alpha.15 **无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind**，无新增原生 op/错误码或 C ABI/协议变更（仅核心版本字符串更新）。
- 旧 Alpha 工作区继续自动归档（`legacy-archive-*`），不做在线迁移；旧 `.meowo` 不兼容。
- `reading.<docId>`、`bookmarks.<docId>`、`editor.recentColors`、`reader.layout` 仅存 workspace settings，不写入 `.meowo` 快照；`editor.recentColors`/`reader.layout` 为全局键、不加入 purge 清理；只读不写。
- 源页结构/几何/背景/正文/提取文本不可变（允许批注）；笔记页可编辑正文/背景；`body_no_book_source`、`book_source_immutable`、`workspace_read_only` 等错误提示已本地化。
- 删除页清理书签孤儿并支持 undo 恢复/redo 再清理；purge 成功后 best-effort 清理 `reading.*`/`bookmarks.*`（失败不影响 purge），trash/restore 保留。

## 已知限制与未验证项

- **真实 Android arm64 设备未验证（无设备）；Alpha.15 未在 Android 模拟器或真实设备运行**。Alpha.11 x86_64 审计模拟器 E2E（`docs/agent/testing.md` §5.4）仅属历史，不覆盖 Alpha.12/13/14/15；Alpha.12/13/14 也未运行 Alpha.15 能力。拖拽重排手势、200%/横屏人工回归、重名导出 UI、完整 SAF 取消/云盘/系统 viewer、压感/延迟/完整掌拒/arm64 性能/长时间稳定性、源页 PDF 批注/导出回归均未在 Alpha.15 上实测。
- `dist` 的 arm64 APK 仅构建 + 静态校验，未安装运行；APK 为 debug 签名，仅内部测试，不能用于商店。
- Linux release 仅 8 秒冒烟，非完整人工验收；连续滚动的真实滚动流畅度/内存 PSS 未在模拟器/真机测量（仅有合成页数/离屏构造/单飞批量的自动测试与性能探针，不代表设备滚动帧率）。
- Windows 工程/Windows Ink 未实现。
- 连续滚动 Alpha.15 选择限制：选择为单页锚点所有，未实现跨页选择/自动滚动；Text Select 模式页内拖拽被用于选择而不滚动（需要 Hand/间隙/chrome/滚动条/键盘滚动）；选择只在 live overlay，不进入静态缓存/导出；非锚点异步预检期间有竞态守卫但仍依赖单页文本加载成功；待提交锚点同步回滚后仅做单次去抖重试。
- 连续滚动既有 MVP 限制：仅书籍阅读模式的 fit-width 只读呈现；不支持缩放/平移/双击、双页/横屏 spread、连续在滚动画布上批注/编辑、分页/无限画布滚动、按文档布局偏好/跨标签实时同步；矢量缓存独立 maxEntries 6（活跃期望 ≤5），分页仍 3；切页/滚动期间不保存实体，仅进入滚动和离开/切回等页面相关动作确保 flush/锚点提交。
- 搜索/文本层限制：结构化目录/实时文本层/选择/链接仅未加密矢量 PDF（`vector=="svg"`、`book_source` 0<size≤128 MiB）；存储文本回退搜索无坐标/高亮、无 OCR/跨页/批注搜索；搜索定位使用第一个有效 quad 中心，空 quad 回退页顶；外部 URL 只显示/复制；Page Text 仅显示导入存储的 `text_content`。
- 富 Markdown 限制：仅展示层子集渲染；超长/病态嵌套或极端内联密度回退旧纯文本投影；HTML 仅字面文本；图片不加载；链接/任务框不可交互；脚注定义按字面显示；表格无网格；不生成可选中/矢量 PDF 文本；`softLineBreak: true` 是有意的预览与画布一致行为。
- 其他既有约束：形状无填充/端点/手柄/顶点编辑/分组；`editor.recentColors` 固定 4 个预设、工作区全局、非实时跨标签；`meowo-open` 清理为 best-effort 7 天年龄策略，仅叶子目录、跳过符号链接/特殊文件，Android 仅静态校验，外部 viewer 持有旧文件可能失败；只读 worker 在带 `-wal/-shm` 的只读目录/文件场景可能返回 `workspace_unavailable`；核心部分警告/回退原因仍兼容历史字符串；无覆盖率/fuzz/独立安全审计；未包含完整 AGPL-3.0 文本与最终依赖许可证包；Markdown 预览基础渲染；掌拒仅活动笔/鼠标期间忽略 touch；无完整 TalkBack/键盘人工审计。

详见仓库根 `README.md`、`docs/agent/README.md`、`docs/agent/HANDOFF.md`、`THIRD_PARTY_NOTICES.md` 与 `docs/agent/reports/2026-12-20-alpha15-scroll-polish.md`。
