# Meowo Alpha.14 构建产物（1.0.0-alpha.14+14）

- 版本：`1.0.0-alpha.14+14`（核心库 `1.0.0-alpha.14`）
- 日期：2026-12-20
- 分支：`feat/alpha11-reading-studio`（本地提交，未 push、未发布）
- 说明：Alpha.14 在 Alpha.13 基础之上新增富 Markdown 画布/导出渲染与书籍连续垂直滚动阅读。

## 产物与校验

| 产物 | 大小 | SHA256 |
|---|---:|---|
| `meowo-1.0.0-alpha.14-linux-x64.tar.gz` | 42,040,726 B | `ae3b4fb5f8a2a11e31fd4186f447321a1b164c866a3804d37690e7b3f4e2fbe2` |
| `meowo-1.0.0-alpha.14-android-arm64.apk` | 32,616,106 B | `4fe1a65174eb9b5657784ac622e675e391314cb89191da5cc2c5942de133fb60` |

- 旧 Alpha.13 二进制已从 `dist/` 移除；`SHA256SUMS` 已更新，`sha256sum -c SHA256SUMS` 通过。
- `dist/*.tar.gz` 与 `dist/*.apk` 按仓库既有 `.gitignore` 规则不入库；本地发布提交只跟踪 `dist/README.md` 与 `dist/SHA256SUMS`。

### Linux x64

- 包内顶层目录 `meowo-1.0.0-alpha.14-linux-x64/bundle/meowo`（另有 `.bin`、Flutter/Linux 运行库与启动包装脚本）。
- 解压后执行 `timeout 8s .../bundle/meowo`：退出码 `124`（正常超时），无崩溃；日志 `/tmp/opencode/meowo-alpha14-smoke.log` 仅见 Impeller OpenGLESSDF 提示与无害的 GTK 光标主题消息（`Unable to load  from the cursor theme`）。
- 仅做 8 秒冒烟与自动门禁，未做完整人工交互验收。

### Android arm64

- 包名 `app.meowo`，versionCode `14`，versionName `1.0.0-alpha.14`，compileSdk `36`，minSdk `31`，targetSdk `36`，仅 `arm64-v8a`（未包含其他 ABI）。
- `.so` 大小：`libapp.so` 8,323,976 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,661,000 B。
- 签名：Android Debug 证书，SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`；`scripts/build_android_apk.sh --verify-only` 静态校验通过。
- **仅构建 + 静态校验 + debug 签名（内部测试用，不能用于商店发布）；未在模拟器或真实 Android 设备运行。**

## 已实测的自动门禁与性能

`scripts/verify.sh --bench` exit 0：

- Android bridge 静态校验与脚本语法检查通过；C++ Debug 构建成功；CTest **1/1** 通过。
- 直接 GTest：**97/97 用例、8 套件**通过（Workspace 21、DocumentStore 7、AssetStore 6、BookImport 11、BookExport 11、MupdfImport 3、MupdfExport 7、BookReader 31）。
- `flutter gen-l10n`、`flutter analyze` **No issues found!**、Flutter 测试 **393/393**（26 个测试文件）。
- Release 基准（Linux x64）：
  - `add_64mib_asset_ms` 119.126458
  - `create_500_pages_ms` 21.625671
  - `extract_64mib_asset_ms` 23.294441
  - `load_20k_strokes_ms` 178.863053
  - `load_empty_page_in_500_doc_ms` 0.289863
  - `open_500_page_doc_ms` 2.893206
  - `save_20k_strokes_ms` 503.797379
  - `save_single_element_avg_ms` 5.85091046
  - `peak_rss_mib` 144.55859375；`rss_after_20k_strokes_mib` 144.55859375；`rss_after_500_pages_mib` 11.921875
- 压力测试 `scripts/stress_large_pdf.sh` exit 0：
  - 120 MiB 矢量 PDF：`source_bytes` 125,830,077；导入 432.152681 ms；`render_svg` 204.992407 ms；`get_page` 0.240165 ms；导出 205.167895 ms；2 页、矢量 2 页、回退 0 页、输出 3,754 B、`peak_rss_mib` 14.04296875。
  - 329 MiB PDF（PNG 回退）：`source_bytes` 344,982,461；导入 1,117.580803 ms；`render_svg` 0 ms；`get_page` 0.27092 ms；导出 7.502425 ms；2 页、`large_source_raster` 回退 2 页、输出 12,697 B、`peak_rss_mib` 14.26171875。

## Alpha.14 主要变化

### 富 Markdown 渲染（画布 / 缩略图 / PNG / PDF 叠加层）

- 新增直接依赖 `package:markdown`（`7.3.1`，BSD-3-Clause，GFM AST，`encodeHtml: false`）与共享纯绘制模块 `markdown_text.dart`；保存的原始 Markdown 字符串与 schema v2 完全不变，属于展示层渲染。
- 支持段落与单换行、标题 h1–h6、粗体/斜体/粗斜体/删除线、行内代码、围栏/缩进代码块、有序/无序/嵌套列表与静态任务标记 `[x]`/`[ ]`、引用、分隔线、下划线链接（不导航）、图片仅显示 alt 文本（不访问 URL）、表格按行扁平化（` | ` 分隔、表头加粗）、原始 HTML/转义/未知内联按字面文本显示。
- 普通文本走旧版单 `TextPainter` 快速路径并保持旧像素行为；超过 100k 代码单元、嵌套/块/内联复杂度/跨度预算或解析异常时回退旧 `plainTextFromMarkdown` 纯文本路径；解析缓存为有界 LRU。
- 装饰与代码底色均由文本颜色按透明度派生，不引入不透明白底，保留源页叠加透明性；裁剪、溢出提示点、透明度、对齐、无限画布区域与 Paged/Overlay/PDF 导出保持一致；Markdown 对话框预览 `softLineBreak: true` 与画布单换行行为一致；文本样式对话框共享富测量与裁剪预览（`ValueKey('text-style-preview')`）。
- 超出范围：WYSIWYG 光标编辑、可点击链接/任务勾选、内嵌 Markdown 图片/资产、网络请求、语法高亮、LaTeX、表格网格列、PDF 矢量/可选中文字、自动适配文本框、文字旋转。

### 连续垂直滚动阅读（书籍阅读模式 MVP）

- 新增全局工作区设置 `reader.layout`（`ReaderLayout { paged, scroll }`，默认 `paged`）：仅存 workspace settings、不写入 `.meowo`、不加入 `reading.*`/`bookmarks.*` 清理、只读不写、损坏/未知值回退分页；书籍阅读模式“更多”菜单新增 `reader-layout-toggle`（`Continuous scroll` / `Paged view`，中文 `连续滚动` / `分页阅读`）。
- 新增 `ReaderScrollView` 与 `ReaderScrollMetrics`：仅书籍、仅阅读模式、按宽度适配的懒加载纵向滚动；精确前缀和布局与自定义 sliver 只构造视口附近页，支持 1–2000 页、可变页面尺寸、初始定位、跳转、阅读进度锚点（25% 阅读线；短/宽页底部锚点最后页；显式导航目标保持）。
- 每页独立 `RepaintBoundary` 与静态 `ui.Picture` 缓存（按页/矢量/图片 token，释放旧 picture）+ PNG 回退后升级 SVG；搜索高亮、链接命中与加载/错误占位仅在 live overlay，不进入静态缓存或导出；错误页保留错误并需显式重试，不会自动循环重试。
- 控制器资源窗口有界：页模型 LRU 16、资产缓存 48 张/128 MiB、阅读文本/链接 LRU 12；滚动矢量缓存独立最大 6 页（活跃期望 ≤5），分页路径仍保持原总 3 页；单次最多 8 页 SVG 批量合并、单飞/期望窗口合并、陈旧 generation 丢弃、非矢量/笔记页跳过。进入滚动要求成功 `flush()`；滚动锚点同步不写文档、不触发实体保存；离开阅读模式/切回分页会调度分页资源与矢量。
- 交互：正常触摸/鼠标滚轮/触控板/滚动条滚动；无边缘点击/滑动翻页/滚轮缩放；内部链接原位滚动跳转，外部链接沿用安全复制弹窗；页面空白点击切换 chrome；键盘方向键滚动、PageUp/PageDown/Space/Shift+Space 翻页、Ctrl+F/Esc 保持；隐藏 chrome 继续从焦点/语义/指针排除；只读会话可完整浏览/搜索/链接/目录/Page Text 且不写设置。
- 明确延后：双页/横屏 spread、滚动内缩放/平移/双击、滚动内文本选择（选择文字或按 `T` 会切回分页当前页并启用原有选择）、连续在滚动画布上批注/编辑、页内搜索匹配精确滚动、分页/无限画布滚动、按文档独立布局偏好/跨标签实时同步、自定义主题、重型离屏预录制。
- 进入滚动时/系统返回前若保存失败会保留分页或阻止离开并提示既有错误；仅当当前页缓存可直接提交时同步返回做轻量提交，其他页面相关操作等待异步锚点提交。

### 保留 Alpha.13 / Alpha.12 / Alpha.11 能力

- Alpha.13：非矢量书籍的源页 `text_content` 书内搜索回退（`mode: "auto"`，无坐标高亮、`searchTextOnlyNotice`、ASCII-only 折叠、字面量 KMP、200 上限、取消无残留）；内置笔刷预设（细/标准/粗/荧光笔）与最近颜色（`editor.recentColors` ≤8 个不透明色/≤256 B）；异步附件读取/删除（`listAssetsAsync`/`deleteAssetAsync`、严格解析、只读保护、面板并发与错误保护）。
- Alpha.12：形状工具（线/箭头/矩形/椭圆，普通 `StrokeElement` 折线）、文本/正文样式、多选/全选/加选套索并集、6 向对齐、水平/垂直分布、层内前后排列、页面背景编辑、异步资产提取、精确缩略图失效、异步资料库目录刷新、原生只读 worker 回退。
- Alpha.11：阅读模式、文本选择复制、书内搜索高亮、目录、Page Text、书签、Pages 导航与笔记页、链接导航/安全复制弹窗、阅读进度与最近打开排序。

## 数据与兼容

- `.meowo` 文档与 workspace 仍为 **schema v2**；Alpha.14 **无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind**，无新增原生 op/错误码或 C ABI 变更。
- 旧 Alpha 工作区继续自动归档（`legacy-archive-*`），不做在线迁移；旧 `.meowo` 不兼容。
- `reading.<docId>`、`bookmarks.<docId>`、`editor.recentColors`、`reader.layout` 仅存 workspace settings，不写入 `.meowo` 快照；`editor.recentColors`/`reader.layout` 为全局键、不加入 purge 清理。
- 源页结构/几何/背景/正文/提取文本不可变（允许批注）；笔记页可编辑正文/背景；`body_no_book_source`、`book_source_immutable`、`workspace_read_only` 等错误提示已本地化。

## 已知限制与未验证项

- **真实 Android arm64 设备未验证（无设备）；Alpha.14 未在 Android 模拟器或真实设备运行**。Alpha.11 x86_64 审计模拟器复测（`docs/agent/testing.md` §5.4）仅属历史，不覆盖 Alpha.12/13/14；Alpha.13 也未在模拟器或真机运行。拖拽重排手势、200%/横屏人工回归、重名导出 UI、完整 SAF 取消/云盘/系统 viewer、压感/延迟/完整掌拒/arm64 性能/长时间稳定性、源页 PDF 批注/导出回归均未在 Alpha.14 上实测。
- `dist` 的 arm64 APK 仅构建 + 静态校验，未安装运行；APK 为 debug 签名，仅内部测试，不能用于商店。
- Linux release 仅 8 秒冒烟，非完整人工验收；连续滚动的真实滚动流畅度/内存 PSS 未在模拟器/真机测量（仅有合成页数/离屏构造/单飞批量的自动测试与性能探针，不代表设备滚动帧率）。
- Windows 工程/Windows Ink 未实现。
- 富 Markdown：仅展示层子集渲染；超长/病态嵌套或极端内联密度会回退旧纯文本投影；普通文本为保持与旧像素完全一致仍由单个 `TextPainter` 排版大段文本；HTML 仅字面文本；图片不加载；链接/任务框不可交互；脚注定义按字面显示；表格无网格；不生成可选中/矢量 PDF 文本；`softLineBreak` 是有意的预览与画布一致行为；WYSIWYG/光标编辑/自动适配/旋转不在范围。
- 连续滚动：仅书籍阅读模式的 fit-width 只读呈现；不支持缩放/平移/双击、双页/横屏 spread、滚动内文本选择（会切回分页）、连续批注/编辑、页内搜索匹配精确滚动、分页/无限画布滚动、按文档布局偏好/跨标签实时同步；系统返回时若锚点模型未缓存会等待异步提交，失败则保留当前阅读界面并提示；矢量缓存独立 maxEntries 6（活跃期望 ≤5），分页仍 3；切页/滚动期间不保存实体，仅进入滚动和离开/切回等页面相关动作确保 flush/锚点提交。
- 既有已知限制：结构化目录/实时文本层/选择/链接仅未加密矢量 PDF；存储文本回退搜索无坐标/高亮、无 OCR/跨页/批注搜索；外部 URL 只显示/复制；形状无填充/端点/手柄/顶点编辑/分组；`editor.recentColors` 固定 4 个预设、工作区全局、非实时跨标签；`meowo-open` 临时目录尚无自动清理策略；只读 worker 在带 `-wal/-shm` 的只读目录/文件场景可能返回 `workspace_unavailable`；核心部分警告/回退原因仍兼容历史字符串；无覆盖率/fuzz/独立安全审计；未包含完整 AGPL-3.0 文本与最终依赖许可证包；Markdown 预览基础渲染；掌拒仅活动笔/鼠标期间忽略 touch；无完整 TalkBack/键盘人工审计。

详见仓库根 `README.md`、`docs/agent/README.md`、`docs/agent/HANDOFF.md`、`THIRD_PARTY_NOTICES.md` 与 `docs/agent/reports/2026-12-20-alpha14-rich-reader.md`。
