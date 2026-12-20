# 2026-12-20 · Alpha.13 Stored-Text Search & Polish 交付报告

- 状态：`Delivered / Verified（Alpha.13 Delivered；最终门禁、基准、压力、构建、dist 覆盖与本地提交均已完成；未 push、未发布）`
- 分支：`feat/alpha11-reading-studio`（基线 Alpha.12 `f474fd4`；Alpha.12 链 `f79c07c` core、`409d2f2` app、`aeac5ca` docs、`f474fd4` release）
- 版本：**`1.0.0-alpha.13+13`**（核心 `1.0.0-alpha.13`）
- 本地提交：`ca65f51`（core：已存文本搜索回退与核心版本升级）、`e4a6d87`（app：Alpha.13 笔刷预设、最近颜色与异步附件）；docs/release 为随后分支 HEAD 本地提交（未 push、未发布）
- 目标：在不改变 schema v2 与原生 op/C ABI 的前提下，为非矢量书籍增加复用已保存源页文本的诚实书内搜索回退，加入内置笔刷预设与最近颜色持久化，并异步化/加固附件面板的列表与删除；同时保持真实 FFI/GTest、可复核的基准与诚实文档。目标已达成并完成最终验证与打包。
- 关键诚实声明：**Alpha.13 未在 Android 模拟器或真实 Android 设备运行**；真实 Android 设备未验证（无设备）；`dist/` 的 arm64 APK 仅构建 + 静态校验，未安装运行。Alpha.12/Alpha.11/Alpha.10 的测试、基准、模拟器与旧产物记录仅作历史参考（`testing.md` §5.4 等），不是 Alpha.13 结果。

---

## 1. 交付内容

### 1.1 原生核心（C++23；schema v2、协议 op/C ABI/错误码不变）

| 文件 | 状态 | 内容 |
|---|---|---|
| `src/common/util.h` | 修改 | `kCoreVersion = "1.0.0-alpha.13"`；schema 版本仍 2 |
| `src/book_ops.cpp` | 修改 | `search_book_text` 请求新增可选 `mode:"vector"|"auto"`（默认/省略 `"vector"` 完全保持旧行为/错误；其他/非字符串 `bad_request`），成功与取消响应新增 `mode:"vector"|"stored_text"`。`auto` 仅在 `prepare_reader_book` 元数据资格成立（未加密矢量 PDF `vector=="svg"`、`book_source` 0<size≤128 MiB）走向量路径且资格成立后源打开/渲染/搜索错误原样保留（不静默回退）；否则用已打开只读文档连接只 SELECT 非笔记源页 `text_content`（`is_note_page=0 AND source_index IS NOT NULL AND source_index>=0`，按 `source_index, page_index, id` 排序，跳过非整数/负/越界 `source_index`；`index` 为 0-based `source_index`；绝不读取源资产/不提取临时文件/不创建目录），NULL 当空、UTF-8 清理、按标量边界截断 256 KiB；Unicode 空白/控制符折叠单空格并 trim，仅 ASCII A–Z 小写折叠，字面量 KMP 页内不重叠匹配（`%`/`_`/正则按字面，仅页内可跨行不跨页）；snippet UTF-8 安全/无 NUL/≤160 标量且 ≤640 UTF-8 字节/居中以匹配为中心保留大小写；全局 200 命中（第 201 个 `truncated=true`）；扫描前/每页/折叠与匹配中（约每 4096 标量）检查 `cancelPath`，取消清空 matches 带实际 mode；无任何非空存储文本返回 `vector_unavailable`（消息 `Book has no stored searchable text`），有存储文本零命中成功空结果；确定性取消测试钩子仅内部 C++ 测试用（无 ABI/协议字段）；不搜笔记页/正文/标题/作者/附件名/批注/注释/表单，无 OCR/正则/通配/跨页 |
| `src/mupdf_reader.h` | 修改 | 增加内部空白/控制符折叠辅助声明（`is_fold_space_or_control`/`is_query_space_or_control` 集合）供已存文本归一复用；非公开 C ABI/协议变更 |
| `tests/book_reader_test.cpp` | 修改（+11 用例） | 已存文本回退（EPUB/加密删源资产/大文件/缺源、无临时文件）、无文本 `vector_unavailable`、排序/排除笔记页/跳过非法索引、折叠/字面/ASCII 大小写/脏 UTF-8/NUL/256 KiB 截断、snippet 边界、200 vs 201、auto 保留合格源错误、取消无临时残留、确定性折叠/匹配中取消、非法 `mode` 与旧默认行为、只读与 worker handle |

- 提交 `ca65f51`；未新增/修改 C ABI 函数、原生 op、只读白名单项、错误码或 schema v2；`list_assets` 已在只读白名单，`delete_asset` 为既有写 op。`search_book_text` 仅扩展可选请求/响应字段。
- 原生测试最终：**GTest 97/97、8 套件**（Workspace 21、DocumentStore 7、AssetStore 6、BookImport 11、BookExport 11、MupdfImport 3、MupdfExport 7、BookReader 31）；CTest wrapper **1/1**。无新增原生套件。

### 1.2 Dart 基础层（模型/偏好/仓库/控制器；提交 `e4a6d87`）

- **书内搜索模型/仓库**：
  - `core/reader_models.dart`：新增 `enum BookSearchMode { vector, storedText }`（wire `'vector'`/`'stored_text'`）；`BookSearchResult` 增加 `mode`（默认 `BookSearchMode.vector`）、`bool get textOnly`；`fromJson` 缺失/null `mode` 视为 vector、非法值/类型抛 `FormatException`；`toJson` 输出标准 `mode` 字符串；匹配 `quads` 可为空数组（回退路径合法）。
  - `data/repository.dart`：`searchBookText(documentId, query)` 请求固定发送 `'mode':'auto'`；其余签名/只读允许/错误传播不变。
  - `core/reading_preferences.dart`/`bookmarks` 未改变；`EditorController` 搜索 generation/结果/导航逻辑复用，空 quads 不影响匹配计数、源→文档页映射、活跃索引、跳转或保存失败阻止导航；空 quads 不触发高亮绘制/不崩溃。
- **内置笔刷预设**：
  - 新 `features/editor/brush_presets.dart`（**不由 `models.dart` 导出**）：`enum BrushPreset { fine, standard, bold, highlighter }`，扩展 getter `width`/`color`/`isHighlighter`：Fine 1.5 pt、Standard 2.5 pt、Bold 5.0 pt 用 `AppColors.ink`；Highlighter 14.0 pt 用 `AppColors.highlighterPalette.first`；`penBrushPresets = [fine, standard, bold]`、`highlighterBrushPresets = [highlighter]`。
  - `EditorController.applyBrushPreset(BrushPreset)`：只更新当前笔/荧光笔槽位的颜色与线宽；形状等工具激活时仍保持工具/`shapeKind`（只更新笔槽）；不改变压力曲线/透明度/选择/撤销历史/待保存/`SaveStatus`；不写最近颜色；`readOnly` 不写设置。
- **最近颜色**：
  - 新 `core/editor_preferences.dart`（由 `models.dart` 导出）：`editorRecentColorsKey = 'editor.recentColors'`、`maxRecentColors = 8`、`maxRecentColorsValueBytes = 256`；紧凑 JSON v1 `{"v":1,"colors":["#rrggbb",...]}`（小写不透明 hex，经 `colorToHex`）。`decodeRecentColors` 宽容解码缺失/损坏/超长/错误版本/类型错误/非法或非不透明 hex/重复项（保留首次按 `toARGB32()` 去重），最多 8，全无效为空；`encodeRecentColors` 对 >8/非不透明/重复/编码后 >256 UTF-8 字节返回 null。工作区全局设置，不加入 purge 清理，不写 `.meowo`。
  - `EditorController`：`List<Color> get recentColors` 返回不可变快照；`initialize()` try/catch 读取设置（只读允许，失败为空）；`setActiveColor` 在颜色生效后记录最近颜色（已在首位不写，否则移到最前/去重/截断 8），仅 `!readOnly` 时 `repository.setSetting` try/catch 持久化（失败吞掉，绝不影响颜色动作/notice/pending/历史/撤销/`SaveStatus`）；非不透明色在插入/持久化前跳过。
- **异步附件列表/删除**：
  - `data/repository.dart`：新增 `listAssetsAsync(documentId)`（`_worker('list_assets', ...)`，只读允许，**不加入 `_workerWriteOps`**）与 `deleteAssetAsync(documentId, assetId)`（`_worker('delete_asset', ...)`；`delete_asset` 加入 `_workerWriteOps`，只读仓库前置抛 `workspace_read_only`，原生 `require_writable` 与引用保护仍兜底）；同步 `listAssets`/`deleteAsset` 保留。
  - 顶层严格解析函数：`parseAssetListResponse(dynamic)`、`validateDeleteAssetResponse(dynamic, String assetId)`，畸形抛 `FormatException` → `bad_core`：`assets` 列表、条目字段类型/非负整数、唯一非空 id、引用规则 `referenced == references.isNotEmpty` 与 `referenceCount == references.length`、`references` 条目严格字段、可选可空 `pageId/pageIndex/elementId/layerId` 且 `pageIndex` 为非负整数；删除响应须为对象、id 匹配且 `deleted == true`。

### 1.3 UI/本地化与并发守卫

- **书内搜索面板**（`reader_sheets.dart`）：移除 `_buildBody` 早期 `readerInfo.available` 搜索门，非矢量书可输入搜索；无存储文本书仍走 `vector_unavailable`/不可用+OCR 说明；outline/目录面板仍仅矢量可用。结果 `BookSearchResult.textOnly`（`mode == storedText`）时显示内联提示 key `book-search-text-only-notice`（`searchTextOnlyNotice`），并在匹配导航（上一/下一/点击/跳转成功）时用 `showReaderSnack` 展示同一提示；保持匹配数/上一/下一/结果行/源页分组/跳转逻辑，空 `quads` 不绘制高亮/不崩溃；矢量搜索保持高亮且无此提示。中文/英文与 360 px/200% 可读。
- **颜色/笔刷对话框**（`editor_screen.dart` `_pickColor`）：标题保持 `l10n.penColor`、`scrollable: true`，移除本地 `_colorName` 改用 `text_style_dialog.dart` 的 `localizedColorName`；按工具显示预设区 `brushPresets`：笔工具显示 `penBrushPresets`（Fine/Standard/Bold）、荧光笔工具仅显示 `brushPresetHighlighter`、形状工具仍显示笔预设；按钮 key `brush-preset-{fine,standard,bold,highlighter}`（色点+本地化名，Semantics 宽度 value 如 `1.5 pt`，不新增可见 `pt` 文本）；最近颜色区仅非空显示 `recentColors` + 每色 key `recent-color-<hex>`；原调色板 `color-swatch-<hex>` key 保留；按钮/色块 48 px、`Wrap`、360/200% 与横屏可滚动；await 后复核 mounted/disposed 再应用。
- **附件面板**（`editor_panels.dart` `AttachmentsSheet`）：状态 `_assets/_error/_busy/_loading/_reloadGeneration/_openingIds`；mounted/controller 身份/docId/generation 守卫，dispose 递增 generation；`_reload` 非只读先 `controller.flush()`（可写且 `save_failed` 阻止读取陈旧元数据）再 `listAssetsAsync`，加载/错误/重试期间保留旧行；`_add` 校验 busy/readOnly/controller disposed/flush/reload/unmount 安全；`_delete` 校验 readOnly/referenced/busy/opening，确认对话框后复核当前资产仍存在且未引用、先 flush（失败中止）、`deleteAssetAsync` 成功后本地移除并 reload、失败保留行并本地化展示竞态错误（覆盖 `asset_in_use`/`asset_protected`/`asset_not_found`）；`_open` 每资产 opening 集合/busy 守卫、16 px 进度、失败恢复；key `attachment-add`、行 `attachment-<id>`、`attachment-delete-<id>`；保留既有错误 UI/本地化键（未新增附件 l10n）。
- **ARB/生成 l10n**：en/zh 同步新增实际键 `brushPresets`（Brush presets/笔刷预设）、`brushPresetFine`（Fine/细）、`brushPresetStandard`（Standard/标准）、`brushPresetBold`（Bold/粗）、`brushPresetHighlighter`（Highlighter/荧光笔）、`recentColors`（Recent colors/最近颜色）、`searchTextOnlyNotice`（en `Matches use saved page text. Highlights are not available for this book.` / zh `匹配来自已保存的页面文本，此书不支持页内高亮。`）。生成 `l10n/generated/` 仅由 `flutter gen-l10n` 产生。
- **明确延后**：`EditorController.openAsset`/`openAttachment` 的 `meowo-open/<docId>/<uuid>/<safeName>` 唯一临时目录仍无自动清理策略（外部 viewer 可能仍持有、Android 二次 staging、既有失败提取测试期望保留目录），记录为已知限制。只读工作区附件面板不允许添加/删除，打开仍可用。

### 1.4 测试（最终）

- 原生新增 11 个 `book_reader_test` 用例，GTest 共 **97/97、8 套件**，CTest wrapper **1/1**。
- Dart 新增 `apps/meowo/test/editor_preferences_test.dart`（`editor.recentColors` 编解码/宽容解码/控制器加载/只读/失败吞掉/最近记录/非不透明跳过/预设应用不改工具曲线历史保存状态）；扩展：
  - `study_controller_test.dart`（笔刷预设/最近颜色与既有形状/样式/多选/背景/异步提取回归）
  - `study_ui_test.dart`（颜色对话框预设/最近/高亮与形状分支/语义/滚动/await 校验；附件面板异步加载/保留旧行/生成守卫/添加 busy/删除确认/引用禁用/竞态错误/flush 阻止/unmount/打开防重/错误恢复/temp 保留；既有回归）
  - `reader_models_test.dart`（`BookSearchMode`/`BookSearchResult.mode`/默认与非法/missing/null/`toJson`/空 quads）
  - `reader_controller_test.dart`（仓库发送 auto/`textOnly` 状态/映射/导航/空 quads/保存失败阻止；fake repo 新方法）
  - `reader_integration_test.dart`（真实 FFI 加密/非矢量 `mode:'auto'` 返回 `stored_text`/空 quads/只读/worker；矢量断言 `mode:'vector'`）
  - `reader_ui_test.dart`（搜索面板非矢量可搜/无存储文本不可用/内联 `book-search-text-only-notice`+导航 SnackBar/空 quads 无高亮无异常/矢量无提示且高亮/目录门保留/360@200%/ARB）
  - `core_integration_test.dart`（真实 FFI `listAssetsAsync` 引用标记、`deleteAssetAsync` 成功/`asset_in_use`/移除引用后删除/重复删除 `asset_not_found`/只读 list 成功 delete 拒绝且资产保留；严格解析错误矩阵 → `bad_core`）
- 最终 Flutter **309/309 All tests passed（24 个测试文件，新增 1 个 + 扩展 7 个）**（历史 Alpha.12：278/278、23 文件；Alpha.11：218/218、实际 20 文件，旧 21 文件记录为历史误差）。历史测试/模拟器记录见 `testing.md` 历史章节。

---

## 2. 最终验证与产物（2026-12-20，Linux x64 本机，已实测）

日志：`/tmp/opencode/alpha13-verify.log`、`/tmp/opencode/alpha13-stress.log`、`/tmp/opencode/alpha13-build-linux.log`、`/tmp/opencode/alpha13-build-android.log`、`/tmp/opencode/meowo-alpha13-smoke.log`；冒烟目录 `/tmp/opencode/meowo-alpha13-smoke`。

### 2.1 自动门禁：`scripts/verify.sh --bench` **exit 0**

- Android bridge 静态校验（`python3 scripts/check_android_bridge.py`）与脚本 `bash -n` 通过。
- C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **97/97 tests、8 suites**（Workspace 21、DocumentStore 7、AssetStore 6、BookImport 11、BookExport 11、MupdfImport 3、MupdfExport 7、BookReader 31）。
- `flutter gen-l10n` 成功；`flutter analyze` **No issues found**；Flutter **309/309 All tests passed（24 个测试文件）**。

### 2.2 Release 基准（`scripts/verify.sh --bench` / `scripts/bench.sh`，Release，Linux x64）

| 指标 | 结果 |
|---|---:|
| `add_64mib_asset_ms` | 122.432726 ms |
| `create_500_pages_ms` | 20.768201 ms |
| `extract_64mib_asset_ms` | 24.239996 ms |
| `load_20k_strokes_ms` | 177.012646 ms |
| `load_empty_page_in_500_doc_ms` | 0.366227 ms |
| `open_500_page_doc_ms` | 3.089816 ms |
| `save_20k_strokes_ms` | 508.003384 ms |
| `save_single_element_avg_ms` | 5.9983761200000005 ms |
| `rss_after_500_pages_mib` | 11.9296875 MiB |
| `rss_after_20k_strokes_mib` / `peak_rss_mib` | 144.4453125 MiB（含测试 JSON 夹具） |

### 2.3 Release 压力：`scripts/stress_large_pdf.sh` **exit 0**

| 指标 | 120 MiB 矢量 PDF | 329 MiB PDF |
|---|---:|---:|
| `source_bytes` | 125,830,077 | 344,982,461 |
| `import_ms` | 434.84242 | 1151.195197 |
| `render_svg_ms` | 224.473351 | 0 |
| `get_page_ms` | 0.253928 | 0.243266 |
| `export_ms` | 213.767712 | 7.485884 |
| `exported_pages` | 2 | 2 |
| `pages` | 2 | 2 |
| `vector` | `svg` | `raster` |
| `vector_pages` | 2 | 0 |
| `vector_fallback_reason` | — | `large_source_raster` |
| `vector_page_available` | true | false |
| `fallback_pages` | 0 | 2 |
| `svg_bytes` | 7,895 | 0 |
| `output_bytes` | 3,754 | 12,697 |
| `peak_rss_mib`（`rss_after_import`/`rss_after_svg` 同） | 14.1640625 | 14.2734375 |

### 2.4 发布产物（`dist/`，本地构建；未 push/未发布）

- 版本 `1.0.0-alpha.13+13`，core `1.0.0-alpha.13`；旧 Alpha.12 tar/apk 已移除；`dist/SHA256SUMS` 已更新且 `sha256sum -c` 通过；`dist/README.md` 已重写为 Alpha.13；二进制被 `.gitignore` 忽略（`dist/*.apk`、`dist/*.tar.gz`），发布提交只跟踪 `dist/README.md` 与 `dist/SHA256SUMS`。
- **Linux**：`dist/meowo-1.0.0-alpha.13-linux-x64.tar.gz`，**41,952,924 B**，SHA256 **`ab3c959db34faba3f1129a89a2bc02bcc1e6c0c0b2e25bc6f256d07c26185818`**；顶层 `meowo-1.0.0-alpha.13-linux-x64/bundle/meowo`；`scripts/build_linux_app.sh` 成功；解压到 `/tmp/opencode/meowo-alpha13-smoke` 后 8 秒冒烟 `timeout 8s bundle/meowo` 退出 124（正常超时）无崩溃，日志仅 Impeller OpenGLESSDF 后端提示与无害 GTK 光标主题消息；**非完整人工交互验收**。
- **Android**：`dist/meowo-1.0.0-alpha.13-android-arm64.apk`，**32,419,410 B**，SHA256 **`f0314e462302b9b236c3b218ad44965fb7b70ce6720fb5b73e760ffe86d354af`**；包名 `app.meowo`，versionCode 13 / versionName 1.0.0-alpha.13，minSdk 31 / targetSdk 36 / compileSdk 36，仅 `arm64-v8a`；`libapp.so` 8,127,368 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,661,000 B；Android Debug 证书 DN `C=US,O=Android,CN=Android Debug`，SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`、SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`；`scripts/build_android_apk.sh --verify-only` 通过（**仅静态校验；未安装运行；debug 签名内部测试，不能用于商店**）。
- **未验证范围**：真实 Android arm64 设备未验证（无设备）；Alpha.13 未在模拟器运行；`dist/` arm64 APK 仅构建+静态校验，未安装运行；Linux 仅 8 秒冒烟；Alpha.11 x86_64 审计模拟器 E2E 与 Alpha.12 历史验证仅历史（`testing.md` §5.4），不覆盖 Alpha.13。

---

## 3. 与冻结计划的偏差/补充与最终实现说明

1. **无契约偏差**：`search_book_text` 的 `mode`/响应 `mode`（成功与取消）、查询校验顺序、auto 资格与错误保留、回退扫描/归一/匹配/snippet/200 截断/取消/无存储文本错误语义均按计划实现；Dart `BookSearchMode` wire `vector`/`stored_text`、`BookSearchResult.mode`/`textOnly`/`toJson`/空 quads、仓库固定 `mode:'auto'`、UI 移除早期 `readerInfo.available` 搜索门并显示内联与导航 SnackBar 提示均落地。ARB 实际键与计划一致：`brushPresets, brushPresetFine, brushPresetStandard, brushPresetBold, brushPresetHighlighter, recentColors, searchTextOnlyNotice`，en/zh 键与参数一致，生成代码由 `flutter gen-l10n` 产生。
2. **确定性取消测试钩子仅内部 C++**：`book_reader_test` 用内部测试钩子覆盖折叠中/匹配中的确定性取消；无 ABI、请求/响应字段或协议变更，外部 `cancelPath` 行为与临时文件清理不变。
3. **附件面板行 key 实际为 `attachment-<id>`**（`ValueKey('attachment-${asset.id}')`），另有 `attachment-add` 与 `attachment-delete-<id>`；计划文字中的 `attachment-row` 为概念名。
4. **`meowo-open` 临时目录自动清理明确延后**：`openAsset`/`openAttachment` 仍每次创建唯一 `meowo-open/<docId>/<uuid>/<safeName>`；外部 viewer 可能仍在使用、Android 会二次 staging、既有失败测试期望保留失败提取目录，因此本轮不实现自动清理并记录为限制。
5. **只读工作区边界**：`listAssetsAsync` 复用只读白名单 `list_assets`（不加入 `_workerWriteOps`，只读允许）；`deleteAssetAsync` 将 `delete_asset` 加入 Dart `_workerWriteOps` 使只读仓库前置抛 `workspace_read_only`，原生写事务 `require_writable` 与引用保护仍兜底；同步 `listAssets`/`deleteAsset` 保留。
6. **测试计数**：GTest 97/97（8 套件，BookReader 31；Alpha.12 为 86/86、BookReader 20）；Flutter 309/309、24 文件（Alpha.12 为 278/278、23 文件）；历史 Alpha.11 218/218 实际 20 文件（旧 21 文件记录为历史误差）保持历史。
7. **schema v2 未变**：无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind/原生 op/C ABI/错误码；`editor.recentColors` 是唯一新增设置键（工作区全局，≤8 个不透明色/≤256 字节紧凑 JSON v1，损坏宽容清空，只读不写，设置失败吞掉且不影响颜色动作/保存/历史/通知，不加入 purge 清理，不在 `.meowo` 快照）；`reading.*`/`bookmarks.*` 与 `diffPage` 索引 upsert 契约不变。
8. **未改变既有语义**：形状/样式/多选/背景（Alpha.12）、阅读工作台/书签/页面导航（Alpha.11）、原子发布/流式 I/O/只读 worker 回退/旧工作区自动归档不迁移均保持不变。

---

## 4. 已知限制（Alpha.13）

- **验证范围**：真实 Android 设备未验证（无设备）；Alpha.13 未在模拟器运行；`dist/` arm64 APK 仅构建 + 静态校验，未安装运行；Linux 仅 8 秒冒烟，未做完整交互验收；不 push、不发布；APK 仅 debug 签名内部测试，不能用于商店。
- **书内搜索/阅读工作台**：结构化目录/实时文本层/选择/链接仍仅未加密矢量 PDF 且源 ≤128 MiB（`vector=="svg"`、`book_source` 0<size≤128 MiB）；EPUB/加密（含 owner-only）/超大 PDF 走 PNG 并返回不可用 `reason`/`vector_unavailable`（不尝试密码）。Alpha.13 已存文本回退仅扫描导入时保存的非笔记源页 `text_content`（≤256 KiB/页，NULL/非法 UTF-8 清理截断），仅 ASCII A–Z 大小写折叠（不做 Unicode/全角/变音符折叠），Unicode 空白/控制符折叠单空格并 trim，字面量 KMP 页内不重叠匹配（`%`/`_`/正则按字面）；不跨页、不搜笔记页/正文/标题/作者/附件名/批注/注释/表单；回退匹配 `quads: []` 无坐标/页内高亮，Dart `BookSearchMode.storedText` + UI 内联/SnackBar 提示 `searchTextOnlyNotice`；有存储文本零命中成功空结果，无任何存储文本 `vector_unavailable`（消息 `Book has no stored searchable text`）；矢量合格源打开/渲染失败保持原错误不静默回退；取消不返回部分命中；**无 OCR**；外部链接仅显示/复制不自动打开；Page Text 仅显示导入存储的 `text_content`（可能为空；含 raster/EPUB 导入文本，非 OCR/实时文本层）；资料库搜索仍包含导入提取文本。Alpha.12/Alpha.11 历史模拟器/验证不覆盖 Alpha.13。
- **笔刷预设/最近颜色**：固定 4 个内置预设（Fine 1.5 pt/Standard 2.5 pt/Bold 5.0 pt 墨色、Highlighter 14 pt 高亮黄），无自定义预设编辑；应用预设只更新当前槽位 color/width，不切工具/`shapeKind`、不改压力曲线/透明度/历史/待保存/`SaveStatus`、不写最近颜色；`editor.recentColors` 为工作区全局设置（最多 8 个不透明色/≤256 B 紧凑 JSON v1 `{"v":1,"colors":["#rrggbb",...]}`），损坏宽容清空、只读不写、设置读写失败吞掉且不影响颜色动作/绘制/保存/通知，非不透明色不记录/不持久化，跨已打开标签不实时同步，不加入 purge 清理，不在 `.meowo` 快照；颜色对话框按工具仅显示相应预设（笔/荧光笔/形状用笔槽位），不新增可见 `pt` 文本（宽度在 Semantics value），48 px 目标/Wrap/360@200% 可滚动。
- **异步附件/面板**：`listAssetsAsync` 只读 worker 允许（不在 `_workerWriteOps`），`deleteAssetAsync`/`delete_asset` 在 `_workerWriteOps` 只读仓库前置拒绝、原生仍校验；同步 API 保留；畸形响应 `bad_core`；附件面板加载/错误/重试保留旧行、`save_failed` 阻止读取陈旧元数据、删除确认/复核/flush/竞态错误本地化、busy/opening 禁用与 16 px 进度、unmount/dispose 安全；只读工作区不允许添加/删除；`openAsset`/`openAttachment` 每次唯一 `meowo-open/<docId>/<uuid>/<safeName>` 尚无自动清理策略（外部 viewer 可能仍持有/Android 二次 staging/既有失败测试期望保留目录，明确延后）。
- **形状/样式/多选/背景（Alpha.12 保留）**：形状是普通折线 `StrokeElement`，**无填充、无端点/手柄/顶点编辑、无虚线/阴影**（箭头靠 retraced 折线）；画布最小拖拽长度随缩放自适应（`max(2.0, 4.0/scale)`）且切页按页面身份取消预览/手势；文本/正文样式控制器字号 clamp `4..200`、UI 滑杆 `8..72`，行高 `1..3`、透明度控制器与 UI 均 `0..1`（UI 百分比滑杆 20 档）；正文样式不支持 book 源页与 infinite（`body_no_book_source`）；book 源页背景不可改（`book_source_immutable`），仅笔记页可改；additive 套索为并集（仅点选切换成员）；对齐需 ≥2、分布需 ≥3、z-order 仅所属图层内；不支持跨页多选/编组；文本/正文/背景对话框 await 后复核页面/元素/body 身份与可写状态。
- **数据/兼容**：`.meowo` 与 workspace 仍 schema v2，无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind；`reading.*`/`bookmarks.*`/`editor.recentColors` 仅存 workspace settings，不在 `.meowo` 快照；`reading.*`/`bookmarks.*` purge 后 best-effort 清理、trash/restore 保留；`editor.recentColors` 不加入 purge 清理；只读不写；损坏设置宽容处理；旧 Alpha 工作区自动归档不迁移。
- **异步/缓存/性能**：`extractAssetAsync` 复用只读 `extract_asset` worker（只读允许，同步 `extractAsset` 保留在主线程）；缩略图按页精确失效，仅 dispose 全清；原生 `asset_corrupt` 提取正/负路径由原生 GTest 覆盖（保留已有目标、清理临时文件），Dart `extractAssetAsync` 集成覆盖缺失/目录/符号链接目标/只读提取，未单独构造损坏 BLOB；只读 worker 回退在只读目录/文件带 `-wal/-shm` 旁文件时仍可能 `workspace_unavailable`（不丢 WAL 帧、不触碰 sidecar）；widget 测试用 `SyncCatalogRepository` 同步目录读取，生产异步路径由 repository/workspace 测试覆盖。
- **其他**：无 Windows 工程/Windows Ink；Markdown 预览 `flutter_markdown` 基础渲染；高亮 source-over 仅 Alpha.10 模拟器历史复测、真机未复测；基础掌拒仅活动笔/鼠标忽略 touch；核心部分警告/回退原因仍为历史兼容字符串（已映射已知模式）；无覆盖率/fuzz/独立安全审计；未包含完整 AGPL-3.0 文本与最终依赖许可证包；未做完整 TalkBack/键盘审计；拖拽重排手势等真机验收项仍待真实设备。

---

## 5. 交接（详见 `HANDOFF.md`）

- 代码提交 `ca65f51`（core）、`e4a6d87`（app）；docs/release 为随后分支 HEAD 本地提交；未 push、不发布；`dist/` 已为 Alpha.13，旧 Alpha.12 二进制已移除（历史哈希保留在历史报告），`dist/README.md` 与 `dist/SHA256SUMS` 已更新，二进制被 `.gitignore` 忽略。
- 后续可选工作（保持 schema v2）：真实 Android 设备按 `testing.md` §4 执行验收（未执行项保持未验证）；`meowo-open` 临时目录清理策略；已存文本搜索语义增强评估（Unicode 折叠/高亮需单独立项，当前明确不做）；大资料库/搜索延迟基准；形状填充/端点/顶点编辑、选区编组/旋转/翻转；覆盖率/fuzz/独立安全审计、完整 AGPL 文本与最终许可证包。
- 未验证项不得标记通过；Alpha.12/Alpha.11 历史报告/模拟器证据仅在历史章节保留；不新开会话/模拟器；不修改生成 l10n。
