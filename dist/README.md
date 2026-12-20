# Meowo Alpha.16 构建产物（`1.0.0-alpha.16+16`）

- 版本：`1.0.0-alpha.16+16`（核心 `1.0.0-alpha.16`）
- 日期：2026-12-21
- 分支：`feat/alpha11-reading-studio`，基线 Alpha.15 `9e5c794`
- 说明：本目录只包含本地内部测试产物，不是正式发布；APK 使用 Android Debug 证书签名，不能用于商店发布。
- 二进制文件由 `.gitignore` 忽略（`dist/*.apk`、`dist/*.tar.gz`）；版本库只跟踪本说明与 `SHA256SUMS`。

## 产物与校验

| 产物 | 大小 | SHA256 |
|---|---:|---|
| `meowo-1.0.0-alpha.16-linux-x64.tar.gz` | 42,099,227 B | `22918bbde80f63f51481e24d8d96cb21e011652ec06075e11288c5ae563b8f32` |
| `meowo-1.0.0-alpha.16-android-arm64.apk` | 32,694,042 B | `f2a4b72ba435274d87fe05715aa35c5914ce13a5b4c3100d5e190054f7404df3` |

- 旧 Alpha.15 二进制已移除；`SHA256SUMS` 已更新，`sha256sum -c SHA256SUMS` 通过。
- Linux 包顶层目录 `meowo-1.0.0-alpha.16-linux-x64/bundle/meowo`；解压后 8 秒冒烟 `exit 124`（正常超时，无崩溃），日志 `/tmp/opencode/meowo-alpha16-smoke.log`，仅显示 Impeller OpenGLESSDF 与 GTK cursor theme 提示。
- Android APK：package `app.meowo`，versionCode `16`，versionName `1.0.0-alpha.16`，compileSdk 36，minSdk 31，targetSdk 36；仅 `arm64-v8a` 四个 `.so`：`libapp.so` 8,389,512 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,673,400 B；Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`（SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`，MD5 `85c9628a7275923d0f30d6a55b812e63`）；`scripts/build_android_apk.sh --verify-only` 静态校验通过。

## 验证与性能（2026-12-21 实测）

- `scripts/verify.sh --bench` exit 0（日志 `/tmp/opencode/alpha16-verify.log`）：
  - Android bridge 静态断言与脚本语法通过；C++ Debug 构建通过；CTest wrapper **1/1** 通过；
  - GTest **108/108 用例、8 套件**（workspace 26、book_reader 37，其余同 Alpha.15）；
  - `flutter gen-l10n` 通过；`flutter analyze` **No issues found**；Flutter **486/486、28 个测试文件**。
- Release 基准：`create_500_pages_ms` 20.652863、`open_500_page_doc_ms` 2.824902、`load_empty_page_in_500_doc_ms` 0.268145、`save_20k_strokes_ms` 496.493412、`load_20k_strokes_ms` 176.647902、`save_single_element_avg_ms` 5.9370731、`add_64mib_asset_ms` 116.809342、`extract_64mib_asset_ms` 22.949896、`peak_rss_mib` 144.62109375（500 页后 RSS 11.984375 MiB）。
- 压力测试 exit 0（日志 `/tmp/opencode/alpha16-stress.log`）：
  - 120 MiB 矢量 PDF：source 125,830,077 B，import 450.749348 ms，render_svg 213.073816 ms，get_page 0.23756 ms，export 210.684684 ms，2 页，fallback 0，输出 3,754 B，峰值 RSS 14.34765625 MiB，`vector` = `svg`；
  - 329 MiB PNG 回退 PDF：source 344,982,461 B，import 1165.968012 ms，render_svg 0，get_page 0.251163 ms，export 7.346929 ms，2 页，fallback 2，输出 12,697 B，峰值 RSS 14.484375 MiB，`vector` = `raster`（`large_source_raster`）。

## Alpha.16 主要变化（schema v2 不变）

1. **资料库全文搜索片段**：原生 `list_documents` / `search` 新增可选布尔 `includeSnippets`（默认 false；非法类型 `bad_request`，即使 `search` 查询为空也校验）。仅当查询非空且匹配已有 `documents.search_text` 时按文档返回最多 1 条 `snippets:[{before,match,after}]`；匹配为字面量、仅 ASCII A–Z 大小写不敏感，跳过开头标题行；不打开 `.meowo` 页面库、不提取资产、不建临时文件；总长度 ≤160 Unicode 标量、UTF-8 安全、控制/空白折叠、无 NUL、保留匹配大小写；查询 >1024 UTF-8 字节仍返回匹配列表但不附片段；`search_text` 超过 8 MiB 的行仍可匹配但不附片段。Dart `DocumentSearchSnippet`/`DocumentSummary.snippets` 严格解析，畸形响应 `bad_core`；`WorkspaceController.catalogQuery/snippetsActive` 防陈旧/错误隐藏；资料库卡片下方显示 2 行高亮片段、语义标签 `searchMatchContext`、隐藏标题回声/空片段/非活动查询，并调整 360px/200% 搜索布局；只读与排序/筛选保持工作。
2. **PDF 自定义页码标签**：`get_book_reader_info` 新增 `pageLabels` 数组（不可用时始终 `[]`）。仅未加密、`vector=="svg"` 且 `book_source` 0<size≤128 MiB 的 PDF 返回长度等于源页数的标签（≤5000 页、每项有效 UTF-8 且 ≤128 字节）；通过 MuPDF `pdf_page_label` 在 `fz_try` 内读取，空值/异常/过长/控制字符回退十进制；全部为默认十进制时返回 `[]`。读取前对 `/PageLabels` 编号树做有界迭代预检（深度 ≤32、节点 ≤4096、`/Nums` 对 ≤4096、对象编号循环保护、合法 `/S` 与 `/St` 1..1,000,000），畸形/循环/超限直接跳过标签而不影响 outline 或 reader info；不新增 op/临时目录/错误码。Dart `BookReaderInfo.pageLabels` 严格解析；新 `reader_page_labels.dart` 归一化、拒绝控制/不可见字符、重复归一化标签全部回退数字页码；`EditorController` 缓存并随 refresh/error/dispose 清理，`customPageLabelForDocumentIndex`/`pageLabelOrNumber` 只读零额外调用；分页/滚动底部 chrome、滚动 tile 语义、页面导航缩略图与语义、书签行、搜索分组标题、目录尾随页码、编辑器页码指示使用可用自定义标签，笔记页/无标签/重复/非法回退数字；页面跳转输入与资料库卡片仍为数字；不新增 ARB 键。
3. **PDF 导出范围**：导出对话框扩展为六种范围：全部、当前页、自定义范围、有标注页面（`annotationCount>0`）、笔记页、已加书签页面；打开时快照页面与书签 ID，六项均显示数量，零项禁用并保留本地化空范围错误；新键 `exportAnnotatedPages`、`exportNotePages`、`exportBookmarkedPages`；原有估计、覆盖确认、进度/取消、原子发布与只读导出流程不变。
4. **新增 ARB 键（4 个，中英同步）**：`searchMatchContext`、`exportAnnotatedPages`、`exportNotePages`、`exportBookmarkedPages`；仅由 `flutter gen-l10n` 生成。
5. **保留 Alpha.15 能力**：滚动内单页文本选择/复制、连续滚动搜索命中精确滚动、`meowo-open` 7 天清理、文本框显式适应；以及富 Markdown、形状、文本样式、多选排列、页面背景、笔刷预设/最近颜色、异步附件与只读阅读工作台。

## 数据与兼容

- `.meowo` 与 workspace 仍为 **schema v2**；无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/设置键；`snippets` 与 `pageLabels` 都是只读协议临时字段，不落盘。
- `reading.*`/`bookmarks.*`/`editor.recentColors`/`reader.layout` 仍仅存 workspace settings，不在 `.meowo` 快照；Alpha.15 工作区可直接打开。
- 只读工作区与只读 worker 语义不变；所有新读取均可只读执行且零写入。
- 原始 Markdown、页面几何、导出管线与 `.meowo` 文件保持不变。

## 限制与未验证项

- **Alpha.16 未在 Android 模拟器或真实 Android 设备运行**；`dist/` arm64 APK 仅完成构建与静态校验，未安装运行；真实 Android arm64 设备未验证（无设备）。
- Linux 仅 8 秒无窗口冒烟，未做完整人工交互验收；屏幕阅读器/键盘完整审计、压感延迟、完整掌拒、SAF 云盘/系统 viewer/完整取消、长时间稳定性均未在真机验证。
- 搜索片段仅来自本地目录 `search_text`：不跨越/不定位到具体页面、不搜索未导入内容、不提供 OCR；仅 ASCII 大小写不敏感与字面量匹配；标题命中不显示片段；每文档最多 1 条 ≤160 标量片段；查询超过 1024 字节无片段。
- 页码标签仅适用于合格的未加密矢量 PDF；加密/EPUB/超大 raster 回退 `[]`；重复标签与不可见/过长标签回退数字；恶意 `/PageLabels` 树整体跳过自定义标签；页面跳转输入、资料库卡片进度仍显示数字。
- 导出范围只决定导出哪些既有页面，不改变 PDF 导出仍为静态压平（文字转轮廓、无文本层）的事实；单选导出/无匹配页面/取消/覆盖等既有约束保持。
- Alpha.15/14/13/12/11/10 的测试、基准、模拟器和产物均属历史记录，不代表 Alpha.16；模拟器保持停止，AVD/镜像/临时目录仍保留（清理见 `docs/agent/testing.md` §5.2）。
- 其它既有范围：无 OCR；结构化目录/文本层/链接仅矢量 PDF；`extract_asset` 同步 API 保留；Android 7 天临时清理的 Kotlin 路径仅静态断言与 Dart 单测；完整 AGPL-3.0 文本与最终依赖许可证包未包含；无 push、未发布。

历史记录见 `docs/agent/reports/2026-12-20-alpha15-scroll-polish.md`、`docs/agent/reports/2026-12-20-alpha14-rich-reader.md` 与 `docs/agent/reports/2026-12-21-alpha16-library-labels-export.md`（同步后）。
