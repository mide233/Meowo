# 2026-12-20 · Alpha.13「Stored-Text Search & Polish」计划与冻结契约

- 状态：`Completed / Delivered（Alpha.13 Delivered，最终验证/基准/压力/构建/dist/本地提交均已完成；未 push、不发布）`
- 分支：`feat/alpha11-reading-studio`（基线 Alpha.12 `f474fd4`，Alpha.12 链 `f79c07c` core / `409d2f2` app / `aeac5ca` docs / `f474fd4` release；本地提交，不 push）
- 版本：应用 `1.0.0-alpha.13+13`，核心 `1.0.0-alpha.13`
- 原则：schema v2 不变；不新增表/列/索引/FTS/迁移/sidecar/元素 kind/原生 op/C ABI/错误码；不 push、不发布、不新开会话/模拟器；不改生成 l10n（仅 `flutter gen-l10n`）；真实 Android 设备未验证，模拟器默认停止。

## 1. 非矢量书籍的已存文本书内搜索回退

### 原生契约 (`search_book_text`)
- 请求新增可选 `mode`: `"vector"`（默认/省略，完全保持旧行为与错误）或 `"auto"`；其他/非字符串 -> `bad_request`。Dart 生产路径固定发送 `"auto"`；旧默认模式由原生测试保留校验。
- 响应新增 `mode`: `"vector"` 或 `"stored_text"`（成功与取消都带）。成功向量结果 `{query, mode:"vector", matches:[{index,snippet,quads:[...]}], truncated}`；回退结果 `{query, mode:"stored_text", matches:[{index,snippet,quads:[]}], truncated}`；取消 `{cancelled:true, query, mode, matches:[], truncated:false}`。`quads` 回退时始终空数组非 null。
- `auto`：仅当现有 `prepare_reader_book` 元数据资格成立（未加密矢量 PDF `format=="pdf"`、`vector=="svg"`、`encrypted==false`、`book_source` 大小 0<size≤128 MiB）走向量路径；不满足则扫描已存源页 `text_content`，绝不读取源资产/不提取临时文件。**资格成立后的源打开/渲染失败保持原错误**（`source_open_failed`、`source_unavailable`、`text_layer_too_large`、`page_reader_failed` 等），不得静默回退。
- 查询校验先做且沿用 `validate_search_query`（trim 非空、UTF-8、无 NUL、≤1024 字节）；`not_a_book`/`document_not_found` 不变。
- 回退使用已打开只读文档连接（`open_document_db(path,true)`），只 SELECT `pages` 中 `is_note_page=0 AND source_index IS NOT NULL AND source_index>=0`，按 `source_index, page_index, id` 排序；跳过非整数/越界/负 `source_index`；不搜索笔记页、正文、标题/作者、资产名、批注。结果 `index` 为 0-based `source_index`。
- 文本归一：原存储 `text_content`（NULL 当空、UTF-8 清理、按标量 256 KiB 截断）；查询与页面各自折叠所有 Unicode 空白/控制字符（沿用原生 `mupdf_reader.h` 内部 `is_fold_space_or_control`/`is_query_space_or_control` 集合）为 ASCII 空格并去首尾；仅 ASCII A-Z 小写化（不做 Unicode casefold/fullwidth/变音符），字面量子串左到右不重叠匹配（KMP，`%`/`_`/正则字符按字面）；仅页内可跨换行，不跨页、仅页内不重叠。
- 无任何非空白存储文本：返回既有 `vector_unavailable`（消息 `Book has no stored searchable text`）；有存储文本但零命中：成功 `stored_text` + 空 matches + truncated false。
- 每命中 snippet：UTF-8 安全、控制/空白折叠、≤160 Unicode 标量（≤640 UTF-8 字节），围绕匹配的连续窗口；匹配更长时取匹配起点前 160；无 NUL。全局最多 200 命中，201 个时 `truncated=true` 停止，恰好 200 为 false。查询结果中的 `query` 仍为 trim 后原始查询。
- `cancelPath`：扫描前、每页、归一/匹配循环中（约每 4096 标量）、返回前检查；取消清空 matches 并带实际 mode；不创建/遗留临时文件（测试快照 `reader_temp_entries()` 不变）；确定性取消测试钩子内部 C++ 测试用（无 ABI/协议变更）。不新增原生 op/错误码/白名单条目。
- 测试：`book_reader_test.cpp` 覆盖 EPUB/加密（删除源资产也成功且无临时目录创建）/大文件/缺源资产回退、资格成立坏源仍原错误、无文本 `vector_unavailable`、非法查询/非法 mode、旧默认模式不变、源顺序/笔记页排除/source_index 跳过、200/201 截断、snippet 边界、UTF-8/NUL/非法原始文本、字面 `%_`、ASCII-only 大小写、页内跨行/不跨页、取消/临时目录无残留、只读与 worker handle。

### Dart 模型/仓库/UI
- `reader_models.dart`: 新增 `enum BookSearchMode { vector, storedText }`；`BookSearchResult` 增加 `mode`（默认 `vector`）与 `bool get textOnly`；`fromJson` 缺失/null 为 vector，非法值/类型抛 FormatException；`toJson` 输出标准字符串；无 quads 的匹配仍合法。
- `repository.dart`: `searchBookText(documentId, query)` 请求新增 `'mode':'auto'`，其余签名/只读允许不变。
- `editor_controller.dart`: 复用现有搜索 generation/结果/导航；空 quads 不影响匹配计数、源→文档页映射、活跃索引、跳转或保存失败阻止导航。
- `reader_sheets.dart` 搜索面板：移除 `_buildBody` 早期 `readerInfo.available` 门，使非矢量书籍可输入搜索；无存储文本书仍由 `vector_unavailable` 走现有不可用/OCR 说明；目录面板继续仅矢量可用。`BookSearchResult.textOnly` 时显示内联提示 `book-search-text-only-notice` 并在跳转成功时用 `showReaderSnack` 展示同一提示；保持 Bundle: match 数/上一下一/结果行/跳转逻辑，无高亮时 canvas 不绘制/不崩溃。
- 双 ARB + `flutter gen-l10n`：`searchTextOnlyNotice` en `Matches use saved page text. Highlights are not available for this book.` / zh `匹配来自已保存的页面文本，此书不支持页内高亮。`（复用现有不可用/OCR 文案）。
- 测试：`reader_models_test`、`reader_controller_test`、`reader_integration_test`（加密真实 FFI/search auto/只读）、`core_integration_test`（向量断言 mode）、`reader_ui_test`（向量无提示；加密/非矢量可搜并显示提示且跳转通知/空 quads 无高亮/无异常；无文本仍不可用；360/200% 与 canvas/static Picture 稳定）、`l10n_test` 键位一致。

## 2. 内置笔刷预设与最近颜色

- 新 `lib/features/editor/brush_presets.dart`: `enum BrushPreset { fine, standard, bold, highlighter }`，扩展 getter `isHighlighter/width/color`：细 1.5/标准 2.5/粗 5.0 用 `AppColors.ink`；荧光笔 14.0 用高亮黄色（`AppColors.highlighterPalette.first`）。`penBrushPresets=[fine,standard,bold]`、`highlighterBrushPresets=[highlighter]`；不由 `models.dart` 导出。
- 预设只修改当前颜色所属笔槽的 color/width，不切换 `EditorTool`（形状工具激活时应用笔预设仍保持 shape，只更新 pen 色彩/宽度）；不改变曲线/透明度/撤销/保存状态/选择/工具；不写最近颜色；readOnly 不写设置。
- 新 `lib/core/editor_preferences.dart`（由 `models.dart` export）：`editorRecentColorsKey='editor.recentColors'`、`maxRecentColors=8`、`maxRecentColorsValueBytes=256`；`decodeRecentColors(String? raw)` 宽容解码缺失/损坏/超长/版本错误/类型错误/非法 hex/重复取首次并按 `toARGB32()` 去重、最多 8；`encodeRecentColors` 紧凑 v1 JSON `{"v":1,"colors":["#rrggbb",...]}`，仅不透明色、去重、最多 8、≤256 UTF-8 字节，否则返回 null。工作区全局设置，不加入 purge 清理，不写 `.meowo`。
- `EditorController`: `List<Color> get recentColors`；`applyBrushPreset(BrushPreset)`；`setActiveColor` 同步记录最近颜色；`initialize()` try/catch 读取设置（失败空、只读可读）；`_recordRecentColor` 已首位不写，移到前端/去重/截断 8，仅 `!readOnly` 时 try/catch 持久化（失败吞掉，不影响颜色动作、notice、pending、SaveStatus、历史/计时器）；非不透明色在插入/持久化前跳过。
- `_pickColor` 对话框（`editor_screen.dart`，标题保持 `l10n.penColor`、`scrollable:true`、移除本地 `_colorName` 使用 `text_style_dialog.dart` 的本地化名称函数）：预设区 `brushPresets` + 按钮 key `brush-preset-fine/standard/bold/highlighter`（色点+本地化名，`Semantics(value:'1.5 pt' 等)`，不新增可见 ` pt` 文本以免破坏唯一性），最近颜色区仅非空显示 `recentColors` + swatch key `recent-color-<hex>`；原调色板 swatch `color-swatch-<hex>` 保留；按钮/色块 48 px、Wrap、360/200% 可滚动；await 后查 mounted/disposed 再应用。高亮工具对话框只显示 Highlighter 预设；形状颜色对话框显示笔预设。
- 双 ARB + gen-l10n：`brushPresets` (Brush presets/笔刷预设)、`brushPresetFine` (Fine/细)、`brushPresetStandard` (Standard/标准)、`brushPresetBold` (Bold/粗)、`brushPresetHighlighter` (Highlighter/荧光笔)、`recentColors` (Recent colors/最近颜色)。
- 测试：编解码、controller 加载/去重/最近写入/只读不写/设置失败不影响、工具与历史/保存状态不变；UI 对话框预设/最近/高亮与形状分支/重开保留/200% 无溢出/语义/键唯一性/ARB 一致。

## 3. 附件异步元数据与删除 (`AttachmentsSheet`)

- `repository.dart`: 新增 `Future<List<AssetInfo>> listAssetsAsync(String documentId)`（`_worker('list_assets', {'documentId':...})`，严格解析，只读允许且**不**加入 `_workerWriteOps`）；新增 `Future<void> deleteAssetAsync(String documentId, String assetId)`（`_worker('delete_asset', ...)`，严格解析；将 `'delete_asset'` 加入 `_workerWriteOps` 使只读仓库先抛 `workspace_read_only`，原生仍校验）。保留同步 API；无原生/协议改动。
- 严格解析顶层函数可测试：`parseAssetListResponse`、`validateDeleteAssetResponse`，校验 `assets` 列表、字段类型/非负整数、引用关系一致性、重复 id；`FormatException` 映射 `bad_core`；delete 响应 id 必须匹配且 `deleted==true`。
- `AttachmentsSheet` 状态：`_assets`、`_error`、`_busy`、`_loading`、`_reloadGeneration`、`_openingIds`; dispose 递增 generation；捕获 controller/docId/generation 并在 await 后校验 mounted、generation、未 disposed、controller/document 一致。
- `_reload`: generation 丢弃陈旧；保留旧资产显示 loading；非只读先 `controller.flush()`，失败显示 `save_failed` 不读取过期元数据；异步 `listAssetsAsync`；错误保留/显示可重试。
- `_add`: busy/readOnly/disposed 守卫，busy 状态+错误清理，onAdd 后 reload，仅 mounted 时 finally 复位/处理错误。
- `_delete`: readOnly/referenced/busy/opening 守卫，确认对话框后重新检查仍存在/未引用；capture id/name；busy；先 `controller.flush()` 失败中止；`deleteAssetAsync` 成功立即从本地列表移除并 reload；失败保留行并本地化展示（覆盖 `asset_in_use`/`asset_protected`/`asset_not_found` 并发）；仅 mounted 复位。
- `_open`: busy/同 id opening/disposed 守卫；`_openingIds` 防重复；16 px 进度；错误仅在 mounted 展示；保留 `controller.openAsset` 行为。
- UI keys：`attachment-add`、`attachment-delete-<id>`、行 `attachment-<id>`；busy/opening 时禁用对应点击/操作并显示进度；复用现有文案/错误键，不新增 l10n（除非必要）。临时目录清理**明确延后**（外部 viewer 可能仍持有、Android 二次 staging、现有失败测试期望保留目录）；保持现状并记录限制。
- 测试：真实 FFI `listAssetsAsync`/引用标记/删除 `asset_in_use`/移除元素后删除/重复删除 `asset_not_found`/只读仓库 list 成功 delete 拒绝且资产保留；解析错误矩阵；可选原生 worker 只读 list_assets/delete_asset 行为；widget 用可控 fake repo+Completer（避免 FakeAsync 下 Isolate）：加载初始/陈旧丢弃/错误重试/添加 busy+unmount/删除确认取消/引用禁用/成功刷新/asset_in_use 错误保留/刷新失败阻止/重复点击/打开重复守卫/错误恢复/temp 保留；更新 `reader_controller_test.dart` 的 `_FakeRepository` 实现新方法。

## 4. 收尾与验证

- 先跑聚焦测试/analyze，最终 `scripts/verify.sh --bench`、`scripts/stress_large_pdf.sh`。
- 版本升 `apps/meowo/pubspec.yaml` `1.0.0-alpha.13+13`、`packages/meowo_core/native/src/common/util.h` `kCoreVersion="1.0.0-alpha.13"`；构建 Linux/Android，覆盖 `dist/` Alpha.13（旧 Alpha.12 移除，真实哈希/README/SHA256SUMS，Linux 8s 冒烟，APK 静态校验/versionCode 13/versionName 1.0.0-alpha.13/仅 arm64-v8a/debug 签名）。
- 更新全部长期文档、报告、HANDOFF、计划、AGENTS/README/testing/decisions（D-047）与占位符（真实数据回填后才提交）；本地分阶段提交，不 push/不发布。
- 真实 Android 设备与 Alpha.13 模拟器未运行不得宣称通过；dist arm64 APK 仅构建+静态校验；Alpha.12/11 证据仅历史。

---

## 执行跟踪（最终，2026-12-20）

- 分支/基线：`feat/alpha11-reading-studio` @ `f474fd4`（Alpha.12 `1.0.0-alpha.12+12`，其链为 `f79c07c` core / `409d2f2` app / `aeac5ca` docs / `f474fd4` release）。Alpha.13 代码提交：`ca65f51`（core：`add stored-text search fallback and bump core to Alpha.13`）、`e4a6d87`（app：`add brush presets, recent colors and async attachments for Alpha.13`）；docs/release 为随后分支 HEAD 本地提交；未 push、不发布。
- 已完成实现：
  1. 原生 `book_ops.cpp`/`mupdf_reader.h`/`common/util.h` 与 `book_reader_test.cpp` 新增 11 个已存文本/`mode` 用例（BookReader 31）。
  2. Dart/Flutter `editor_preferences.dart`、`brush_presets.dart`、`models.dart`（导出）、`reader_models.dart`（`BookSearchMode`/`mode`/`textOnly`）、`repository.dart`（`searchBookText` auto、`listAssetsAsync`/`deleteAssetAsync`、`parseAssetListResponse`/`validateDeleteAssetResponse`、`_workerWriteOps` 加 `delete_asset`）、`editor_controller.dart`（`applyBrushPreset`/最近颜色）、`editor_panels.dart`（`AttachmentsSheet` 异步/守卫）、`editor_screen.dart`（调色板对话框）、`reader_sheets.dart`（搜索面板 gate/提示/导航 SnackBar）、`app_en.arb`/`app_zh.arb` 与 `flutter gen-l10n` 生成代码；新增 `editor_preferences_test.dart` 并扩展 `study_controller_test`、`study_ui_test`、`reader_models_test`、`reader_controller_test`、`reader_integration_test`、`reader_ui_test`、`core_integration_test`。
  3. 文档/报告/交接同步（本计划更新为 Completed/Delivered，新增交付报告与 D-047）。
- 与冻结计划的偏差/补充：
  1. **无契约偏差**：ARB 实际键名与计划一致（`brushPresets/brushPresetFine/brushPresetStandard/brushPresetBold/brushPresetHighlighter/recentColors/searchTextOnlyNotice`）；`search_book_text` `mode`/响应 `mode`、错误语义、`BookSearchMode` wire `vector`/`stored_text`、strict parser 名与删除加入 `_workerWriteOps`、UI keys `attachment-add`/`attachment-<id>`/`attachment-delete-<id>` 均按计划落地；`schema v2`、原生 op/C ABI/白名单/错误码未变。
  2. **确定性取消测试钩子**：`book_reader_test` 使用仅 C++ 测试可见的内部钩子（无 ABI/协议字段）覆盖折叠中/匹配中取消；外部 `cancelPath` 行为不变。
  3. **附件行 key 实际为 `attachment-<id>`**（计划文字亦写作 `attachment-row` 概念；实现/测试按 `ValueKey('attachment-${asset.id}')` + `attachment-delete-${asset.id}` + `attachment-add`）。
  4. **`meowo-open` 临时目录清理明确延后**：不实现自动清理，保留 `meowo-open/<docId>/<uuid>/<safeName>`（外部 viewer 可能仍持有、Android 二次 staging、既有失败测试期望保留目录），记录为已知限制。
  5. **测试文件数**：Flutter 最终 24 个测试文件/309 用例（Alpha.12 为 23/278）；GTest 最终 97/97（Alpha.12 为 86/86）。
- 最终验证（已实测）：`scripts/verify.sh --bench` exit 0——Android bridge 静态校验/脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper 1/1；直接 GTest 97/97、8 套件（Workspace 21、DocumentStore 7、AssetStore 6、BookImport 11、BookExport 11、MupdfImport 3、MupdfExport 7、BookReader 31）；`flutter gen-l10n`；`flutter analyze` No issues found；Flutter 309/309 All tests passed（24 文件）。Release 基准：`create_500_pages_ms` 20.768201、`open_500_page_doc_ms` 3.089816、`load_empty_page_in_500_doc_ms` 0.366227、`save_20k_strokes_ms` 508.003384、`load_20k_strokes_ms` 177.012646、`save_single_element_avg_ms` 5.9983761200000005、`add_64mib_asset_ms` 122.432726、`extract_64mib_asset_ms` 24.239996、`rss_after_500_pages_mib` 11.9296875 MiB、`rss_after_20k_strokes_mib`/`peak_rss_mib` 144.4453125 MiB。压力 `scripts/stress_large_pdf.sh` exit 0：120 MiB 矢量（125,830,077 B）导入 434.84242 ms/渲染 224.473351 ms/get_page 0.253928 ms/导出 213.767712 ms/输出 3,754 B/峰值 14.1640625 MiB/`vector=svg`/`vector_pages=2`/`svg_bytes=7895`；329 MiB（344,982,461 B）导入 1151.195197 ms/渲染 0/get_page 0.243266 ms/导出 7.485884 ms/输出 12,697 B/回退 2 页/峰值 14.2734375 MiB/`vector=raster`/`large_source_raster`/`vector_pages=0`。日志见 `/tmp/opencode/alpha13-*.log` 与 `meowo-alpha13-smoke.log`。
- 产物（已构建，二进制被 `.gitignore` 忽略；发布提交只跟踪 `dist/README.md` + `dist/SHA256SUMS`）：Linux `dist/meowo-1.0.0-alpha.13-linux-x64.tar.gz` 41,952,924 B，SHA256 `ab3c959db34faba3f1129a89a2bc02bcc1e6c0c0b2e25bc6f256d07c26185818`（8 秒冒烟 exit 124 无崩溃，仅 Impeller OpenGLESSDF 与无害 GTK 光标主题消息；非完整人工交互验收）；Android `dist/meowo-1.0.0-alpha.13-android-arm64.apk` 32,419,410 B，SHA256 `f0314e462302b9b236c3b218ad44965fb7b70ce6720fb5b73e760ffe86d354af`（`app.meowo`，versionCode 13/versionName 1.0.0-alpha.13，minSdk 31/targetSdk 36/compileSdk 36，仅 `arm64-v8a`；`libapp.so` 8,127,368 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,661,000 B；Android Debug 证书 DN `C=US,O=Android,CN=Android Debug`、SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`、SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`；`--verify-only` 静态校验通过，仅构建+静态校验）。旧 Alpha.12 二进制已移除，`SHA256SUMS` 已更新且 `sha256sum -c` 通过，`dist/README.md` 已重写。
- 未验证与限制：**Alpha.13 未在 Android 模拟器或真实 Android 设备运行**；真实 Android 设备未验证（无设备）；`dist/` arm64 APK 仅构建+静态校验，未安装运行；Linux 仅 8 秒冒烟非完整人工验收；APK debug 签名内部测试不能用于商店；Alpha.12/Alpha.11 历史证据仅历史。已存文本搜索仅 ASCII 大小写折叠/字面 KMP/页内不跨页/无 quads 高亮/无 OCR、不搜笔记页/正文/标题/作者/批注/注释/表单；矢量合格源错误不静默回退；无存储文本 `vector_unavailable`。笔刷预设固定 4 项、不改曲线/工具/历史/保存、不写最近颜色；`editor.recentColors` 全局设置≤8 色/≤256 B、损坏清空、只读不写、设置失败吞掉、不加入 purge 清理；附件面板只读不允许添加/删除；`meowo-open` 临时目录清理延后。不 push、不发布。
