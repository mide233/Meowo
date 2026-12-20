# HANDOFF · Alpha.13 Stored-Text Search & Polish（交付/接手入口）

- 更新日期：2026-12-20
- 分支：`feat/alpha11-reading-studio`（基线 Alpha.12 `f474fd4`；Alpha.12 链 `f79c07c` core / `409d2f2` app / `aeac5ca` docs / `f474fd4` release；本地提交，未 push、未发布）
- 工作目录：`/home/mide/local_playground/Meowo`
- 当前版本：**`1.0.0-alpha.13+13`**（核心 `1.0.0-alpha.13`）
- 代码提交：`ca65f51`（core：`add stored-text search fallback and bump core to Alpha.13`）、`e4a6d87`（app：`add brush presets, recent colors and async attachments for Alpha.13`）；docs/release 为随后分支 HEAD 本地提交（未 push、不发布）
- 交付状态：**Alpha.13 Delivered / Verified**。`scripts/verify.sh --bench` exit 0：Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **97/97（8 套件）**；`flutter gen-l10n`；`flutter analyze` **No issues found**；Flutter **309/309 All tests passed（24 个测试文件）**；Release 基准与压力复测 exit 0；Linux/Android release 构建成功，Android APK `--verify-only` 静态校验通过；`dist/` 已覆盖为 Alpha.13（旧 Alpha.12 二进制已移除，`SHA256SUMS` 更新且 `sha256sum -c` 通过，`dist/README.md` 已重写；二进制被 `.gitignore` 忽略，发布提交只跟踪 `dist/README.md` 与 `dist/SHA256SUMS`）。
- **Alpha.13 未在模拟器或真实 Android 设备运行**；真实 Android 设备未验证（无设备）；`dist/` arm64 APK 仅构建 + 静态校验，未安装运行。Alpha.11 x86_64 审计模拟器 E2E（`testing.md` §5.4）与 Alpha.12 历史验证仅为历史证据，不覆盖 Alpha.13。不 push、不发布；本轮未创建会话/模拟器。

---

## 1. 接手前必读

1. `AGENTS.md`（规则、架构速记、测试约定、限制）
2. `README.md`（当前 Alpha.13 最终状态、功能、命令与限制）
3. `docs/agent/README.md`（文档索引/当前状态）
4. `docs/agent/plans/2026-12-20-alpha13-search-polish.md`（冻结契约 + 最终执行/偏差记录）
5. `docs/agent/reports/2026-12-20-alpha13-search-polish.md`（Alpha.13 交付报告：内容、最终验证/基准/压力/产物、偏差与限制）
6. 本文件（契约、文件地图、最终验证/产物、后续事项）
7. `docs/agent/architecture.md`、`format.md`、`protocol.md`、`ux.md`、`testing.md`、`decisions.md`（D-047）
8. 历史参考：`docs/agent/reports/2026-12-20-alpha12-study-pro.md`（Alpha.12 历史，不是当前状态）、`docs/agent/reports/2026-12-19-alpha11-reading-studio.md`（Alpha.11 历史）

---

## 2. Alpha.13 交付契约与实现摘要

### 2.1 目标与约束

在保持 **schema v2 严格不变**（无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind）与**无新增原生 op/C ABI 函数/错误码**的前提下：为无法走矢量 MuPDF 路径的书籍增加复用已保存源页文本的诚实书内搜索回退；加入内置笔/荧光笔预设与最近颜色持久化；将附件面板的列表/删除异步化并补齐严格解析与并发守卫。全部功能已落地、测试并随 `ca65f51`/`e4a6d87` 提交；docs/release 为随后本地提交，未 push/未发布。

### 2.2 原生核心（`ca65f51`）

- **`search_book_text` 可选 `mode`**：请求 `mode?: "vector" | "auto"`；省略/`"vector"` 完全保持旧行为与错误；`"auto"` 其他值/非字符串 `bad_request`。查询校验先做且沿用原有规则（trim 非空、UTF-8、无 NUL、≤1024 字节；`not_a_book`/`document_not_found` 不变）。
- **响应新增 `mode`**：成功矢量 `{query, mode:"vector", matches:[{index,snippet,quads}], truncated}`；成功回退 `{query, mode:"stored_text", matches:[{index,snippet,quads:[]}], truncated}`；取消 `{cancelled:true, query, mode, matches:[], truncated:false}`。回退 `quads` 始终空数组。
- **`auto` 资格路由**：仅当 `prepare_reader_book` 元数据资格成立（未加密矢量 PDF `vector=="svg"`、`book_source` 0<size≤128 MiB、`format=="pdf"`、`encrypted==false`）走向量路径；**资格成立后的源打开/提取/渲染/搜索失败保持原错误**（`source_open_failed`/`source_unavailable`/`text_layer_too_large`/`page_reader_failed` 等），不静默回退。否则用已打开只读文档连接（`open_document_db(path,true)`）只 SELECT `pages` 中 `is_note_page=0 AND source_index IS NOT NULL AND source_index>=0`，按 `source_index, page_index, id` 排序，跳过非整数/负/越界 `source_index`；`index` 为 0-based `source_index`；**不读取/提取源资产、不创建临时文件/目录**；不搜索笔记页/正文/标题/作者/附件名/批注/注释/表单。
- **回退文本归一与匹配**：原 `text_content` NULL 当空、UTF-8 清理、按标量边界截断 256 KiB；查询与页面将 Unicode 空白/控制符（内部 `mupdf_reader.h` 集合）折叠为单个 ASCII 空格并 trim；仅 ASCII `A`–`Z` 小写折叠（不做 Unicode/全角/变音符）；字面量 KMP 页内不重叠匹配（`%`/`_`/正则字符按字面，仅页内可跨换行，不跨页）。snippet UTF-8 安全/无 NUL/控制空白折叠/≤160 Unicode 标量且 ≤640 UTF-8 字节、居中以匹配为中心保留大小写；全局最多 200 匹配，第 201 个 `truncated=true`（恰好 200 为 false）；`query` 为 trim 后原始查询。
- **空文本/取消**：无任何非空存储文本返回 `vector_unavailable`（消息 `Book has no stored searchable text`）；有文本零命中成功 `stored_text` + 空 matches + `truncated=false`。`cancelPath` 在扫描前/每页/折叠与匹配中（约每 4096 标量）检查；取消清空 matches 带实际 `mode`；确定性取消测试钩子仅 C++ 测试内部（无 ABI/协议变更）；取消不创建/残留临时文件。无 OCR/批注/跨页/正则/通配。
- `kCoreVersion = "1.0.0-alpha.13"`；未改 schema、只读白名单、worker 只读回退、C ABI、错误码。
- 测试：`book_reader_test.cpp` 新增 11 个用例（stored-text 回退覆盖 EPUB/加密删源资产/大文件/缺源、无文本不可用、排序/排除笔记/跳过索引、折叠未知字面/脏 UTF-8、snippet、200 vs 201、auto 保留合格源错误、取消无临时残留、确定性折叠/匹配中取消、mode 校验与旧默认行为、只读/worker），总计 **BookReader 31、GTest 97/97、8 套件**。

### 2.3 Dart 基础层（`e4a6d87`）

- **搜索模型/仓库**：`reader_models.dart` 新增 `BookSearchMode { vector, storedText }`（wire `vector`/`stored_text`）；`BookSearchResult.mode` 默认 `vector`、`bool get textOnly`、`toJson` 输出 `mode`；`fromJson` 缺失/null 为 vector、非法值/类型抛 `FormatException`；匹配 `quads` 可为空。`repository.dart` 的 `searchBookText` 固定发送 `'mode': 'auto'`。
- **笔刷预设**：`features/editor/brush_presets.dart`（不由 `models.dart` 导出）：`enum BrushPreset { fine, standard, bold, highlighter }`，宽度 1.5/2.5/5.0/14.0；笔预设 `AppColors.ink`、高亮预设 `AppColors.highlighterPalette.first`；`penBrushPresets`/`highlighterBrushPresets`。`EditorController.applyBrushPreset` 只更新当前笔或荧光笔槽位颜色/宽度，不切工具/`shapeKind`，保留压力曲线/待保存/历史/`SaveStatus`/选择/透明度，不写最近颜色。
- **最近颜色**：`core/editor_preferences.dart`（由 `models.dart` 导出）`editorRecentColorsKey='editor.recentColors'`、`maxRecentColors=8`、`maxRecentColorsValueBytes=256`；`decodeRecentColors` 宽容解码缺失/损坏/错误版本/类型/非法或非不透明 hex/重复（保留首次按 `toARGB32()`）、截断 8；`encodeRecentColors` 输出紧凑 v1 `{"v":1,"colors":["#rrggbb",...]}`（小写不透明 hex `colorToHex`），拒绝 >8/非不透明/重复/编码后 >256 B 返回 null。`EditorController.recentColors` 不可变快照；`initialize` best-effort 读取（只读允许、失败吞掉）；`setActiveColor` 记录最近（已在首位不写，否则移到最前/去重/截断 8），仅 `!readOnly` 时 `repository.setSetting` try/catch 持久化（失败吞掉，不影响颜色生效/通知/pending/历史/undo/`SaveStatus`）；非不透明色在插入/持久化前跳过。
- **异步附件仓库**：`listAssetsAsync`（`_worker('list_assets', ...)`，只读允许，**不加入 `_workerWriteOps`**）；`deleteAssetAsync`（`_worker('delete_asset', ...)`，`delete_asset` 加入 `_workerWriteOps` 使只读仓库前置 `workspace_read_only`，原生 `require_writable` 仍兜底）；同步 `listAssets`/`deleteAsset` 保留。顶层严格解析 `parseAssetListResponse`/`validateDeleteAssetResponse`（唯一非空 id、严格字段/引用规则、`referenced == references.isNotEmpty`、`referenceCount == references.length`、可选可空 `pageId/pageIndex/elementId/layerId`、`pageIndex` 非负整数；删除 id 匹配且 `deleted == true`；畸形响应抛 `bad_core`）。

### 2.4 UI/本地化（`e4a6d87`）

- **书内搜索面板**（`reader_sheets.dart`）：移除非矢量书早期 `readerInfo.available` 搜索门（目录面板仍仅矢量可用），保留 `vector_unavailable`/不可用+OCR 说明与 outline 门；`BookSearchResult.textOnly` 时显示内联 `book-search-text-only-notice`（`searchTextOnlyNotice`）并在匹配导航（上一/下一/点击/跳转成功）时 `showReaderSnack` 展示同一提示；空 `quads` 不绘制高亮/不崩溃，匹配计数/分组/源→文档页映射/活跃索引/跳转/保存失败阻止导航保持不变；矢量搜索保持高亮且无提示。
- **颜色对话框**（`editor_screen.dart` `_pickColor`）：标题保持 `penColor`、`scrollable: true`；移除本地 `_colorName` 改用 `text_style_dialog.dart` 的 `localizedColorName`；按工具显示预设（笔工具 `penBrushPresets`、荧光笔仅 `highlighterBrushPreset`、形状工具仍显示笔预设）：按钮 key `brush-preset-{fine,standard,bold,highlighter}`（色点+本地化名，Semantics 宽度 value 如 `1.5 pt`，不新增可见 `pt` 文本）；非空最近颜色区 `recentColors` + 每色 key `recent-color-<hex>`；原色板 `color-swatch-<hex>` 不变；48 px 目标/Wrap/360 px/200% 与横屏可滚动；await 后复核 mounted/disposed。
- **附件面板**（`editor_panels.dart` `AttachmentsSheet`）：`_assets/_error/_busy/_loading/_reloadGeneration/_openingIds`，mounted/controller 身份/docId/generation 守卫、dispose 失效；`_reload` 先 `controller.flush()`（可写且 `save_failed` 阻止读取陈旧元数据）再异步 list，加载/错误/重试保留旧行；`_add` busy/readOnly/disposed/flush/reload/unmount；`_delete` readOnly/referenced/busy/opening 守卫 + 确认对话框 + 复核资产存在/未引用 + flush/save_failed 阻止 + `deleteAssetAsync` + 本地移除/reload，竞态错误本地化；`_open` 每资产 opening 集合/busy 守卫与 16 px 进度；key `attachment-add`/行 `attachment-<id>`/`attachment-delete-<id>`；保留既有错误 UI/本地化文案。
- **ARB**：en/zh 同步新增实际键 `brushPresets`（Brush presets/笔刷预设）、`brushPresetFine`（Fine/细）、`brushPresetStandard`（Standard/标准）、`brushPresetBold`（Bold/粗）、`brushPresetHighlighter`（Highlighter/荧光笔）、`recentColors`（Recent colors/最近颜色）、`searchTextOnlyNotice`（en `Matches use saved page text. Highlights are not available for this book.` / zh `匹配来自已保存的页面文本，此书不支持页内高亮。`）；生成代码仅由 `flutter gen-l10n` 产生，不手改。
- **明确延后**：`openAsset`/`openAttachment` 的 `meowo-open/<docId>/<uuid>/<safeName>` 临时目录自动清理仍不实现（外部 viewer 可能仍持有、Android 二次 staging、既有失败测试期望保留目录），记录为已知限制。
- **schema v2 不变**：无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind；`editor.recentColors` 为工作区全局设置（不在 `.meowo` 快照、不加入 purge 清理、只读不写）；`reading.*`/`bookmarks.*` 不变。

---

## 3. 文件地图

### 3.1 新增源文件/文档

- Dart：`apps/meowo/lib/core/editor_preferences.dart`、`apps/meowo/lib/features/editor/brush_presets.dart`
- 测试：`apps/meowo/test/editor_preferences_test.dart`
- 文档：`docs/agent/plans/2026-12-20-alpha13-search-polish.md`（由未完成计划更新为 Completed/Delivered）、`docs/agent/reports/2026-12-20-alpha13-search-polish.md`、本文件；长期文档 `README.md`、`AGENTS.md`、`docs/agent/{README,architecture,format,protocol,ux,testing,decisions}.md` 已同步

### 3.2 修改文件（已包含在提交）

- 原生（`ca65f51`）：`packages/meowo_core/native/src/common/util.h`（版本）、`src/book_ops.cpp`（`mode`/已存文本回退/折叠/KMP/snippet/取消）、`src/mupdf_reader.h`（内部折叠辅助声明）、`tests/book_reader_test.cpp`（+11 用例）
- Dart（`e4a6d87`）：`apps/meowo/pubspec.yaml`（`1.0.0-alpha.13+13`）、`apps/meowo/android/app/src/main/jniLibs/arm64-v8a/libmeowo_core.so`（重新构建的核心库）、`lib/core/models.dart`（导出 `editor_preferences.dart`）、`lib/core/reader_models.dart`（`BookSearchMode`/`mode`/`textOnly`）、`lib/data/repository.dart`（`searchBookText` mode、`listAssetsAsync`/`deleteAssetAsync`、严格解析、`_workerWriteOps` 加 `delete_asset`）、`lib/features/editor/{brush_presets,editor_controller,editor_panels,editor_screen,reader_sheets}.dart`、`lib/l10n/{app_en,app_zh}.arb` 与 `lib/l10n/generated/*`（由 `flutter gen-l10n` 生成，不手改）
- 测试：`apps/meowo/test/{core_integration_test,editor_preferences_test,reader_controller_test,reader_integration_test,reader_models_test,reader_ui_test,study_controller_test,study_ui_test}.dart`
- 文档（本轮同步）：见 §3.1
- 产物（不在文档编辑范围；已由 main 真实构建并更新）：`dist/meowo-1.0.0-alpha.13-linux-x64.tar.gz`、`dist/meowo-1.0.0-alpha.13-android-arm64.apk`、`dist/SHA256SUMS`、`dist/README.md`；旧 Alpha.12 tar/apk 已移除；二进制被 `.gitignore` 忽略。

### 3.3 关键参考位置

- 已存文本搜索：`packages/meowo_core/native/src/book_ops.cpp`（`fold_stored_text` 附近与 `search_book_text` 分发/响应）、`src/mupdf_reader.h`（内部折叠辅助）、`tests/book_reader_test.cpp`（新增 11 用例）；Dart `lib/core/reader_models.dart`、`lib/data/repository.dart`（`searchBookText` 发送 auto）、`lib/features/editor/reader_sheets.dart`（移除早期门、提示/导航 SnackBar）、`lib/features/editor/editor_controller.dart`（空 quads 路径）。
- 笔刷预设/最近颜色：`lib/features/editor/brush_presets.dart`、`lib/core/editor_preferences.dart`、`editor_controller.dart`（`applyBrushPreset`/`recentColors`/`setActiveColor`/`initialize`）、`editor_screen.dart`（`_pickColor`）。
- 异步附件：`lib/data/repository.dart`（`parseAssetListResponse`/`validateDeleteAssetResponse`、`listAssetsAsync`/`deleteAssetAsync`、`_workerWriteOps`）、`lib/features/editor/editor_panels.dart`（`AttachmentsSheet` 状态/守卫/keys）。
- 仓库：`lib/data/repository.dart` 的 `_workerWriteOps` 现为 `add_asset_file`/`import_book`/`import_markdown`/`delete_asset`。
- 原生只读/worker 回退（Alpha.12 保留）：`packages/meowo_core/native/src/workspace.cpp`、`tests/workspace_test.cpp`。
- UI/控制器保留：`editor_bars.dart`/`editor_panels.dart`/`editor_screen.dart`/`canvas_view.dart`/`text_style_dialog.dart`/`study_dialogs.dart`、`app/workspace_controller.dart`、`features/editor/asset_cache.dart`。
- 测试说明/覆盖：`docs/agent/testing.md` §1–§3；交付报告 §1–§3。

---

## 4. 最终验证与产物（2026-12-20，已实测）

日志：`/tmp/opencode/alpha13-verify.log`、`/tmp/opencode/alpha13-stress.log`、`/tmp/opencode/alpha13-build-linux.log`、`/tmp/opencode/alpha13-build-android.log`、`/tmp/opencode/meowo-alpha13-smoke.log`；冒烟目录 `/tmp/opencode/meowo-alpha13-smoke`。

### 4.1 门禁与测试

- `scripts/verify.sh --bench` **exit 0**：Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **97/97 tests、8 suites**（Workspace 21、DocumentStore 7、AssetStore 6、BookImport 11、BookExport 11、MupdfImport 3、MupdfExport 7、BookReader 31）；`flutter gen-l10n`；`flutter analyze` **No issues found**；Flutter **309/309 All tests passed（24 个测试文件）**（新增 `editor_preferences_test.dart`，扩展 `study_controller_test`、`study_ui_test`、`reader_controller_test`、`reader_integration_test`、`reader_models_test`、`reader_ui_test`、`core_integration_test`）。
- 历史 Alpha.12 为 GTest 86/86、Flutter 278/278（23 文件）；Alpha.11 为 GTest 83/83、Flutter 218/218（实际 20 个测试文件；旧 21 文件记录为历史误差）；不得作为 Alpha.13 结果。

### 4.2 Release 基准（`scripts/verify.sh --bench` / `scripts/bench.sh`，Release，Linux x64）

`create_500_pages_ms` 20.768201；`open_500_page_doc_ms` 3.089816；`load_empty_page_in_500_doc_ms` 0.366227；`save_20k_strokes_ms` 508.003384；`load_20k_strokes_ms` 177.012646；`save_single_element_avg_ms` 5.9983761200000005；`add_64mib_asset_ms` 122.432726；`extract_64mib_asset_ms` 24.239996；`rss_after_500_pages_mib` 11.9296875；`rss_after_20k_strokes_mib` / `peak_rss_mib` 144.4453125 MiB（含测试 JSON 夹具）。

### 4.3 Release 压力（`scripts/stress_large_pdf.sh`，exit 0）

- 120 MiB 源（`source_bytes` 125,830,077）：`import_ms` 434.84242、`render_svg_ms` 224.473351、`get_page_ms` 0.253928、`export_ms` 213.767712、`exported_pages` 2、`fallback_pages` 0、`output_bytes` 3,754、`pages` 2、`peak_rss_mib` 14.1640625、`svg_bytes` 7,895、`vector` `svg`、`vector_pages` 2。
- 329 MiB 源（`source_bytes` 344,982,461）：`import_ms` 1151.195197、`render_svg_ms` 0、`get_page_ms` 0.243266、`export_ms` 7.485884、`exported_pages` 2、`fallback_pages` 2、`output_bytes` 12,697、`pages` 2、`peak_rss_mib` 14.2734375、`vector` `raster`、`vector_fallback_reason` `large_source_raster`、`vector_pages` 0。

### 4.4 发布产物（`dist/`，本地构建；未 push/未发布）

- 版本：`1.0.0-alpha.13+13`，core `1.0.0-alpha.13`；旧 Alpha.12 tar/apk 已移除；`dist/SHA256SUMS` 已更新且 `sha256sum -c` 通过；`dist/README.md` 已重写为 Alpha.13；二进制由 `.gitignore` 忽略，发布提交只跟踪 README+SHA。
- Linux：`dist/meowo-1.0.0-alpha.13-linux-x64.tar.gz`，**41,952,924 B**，SHA256 **`ab3c959db34faba3f1129a89a2bc02bcc1e6c0c0b2e25bc6f256d07c26185818`**；顶层 `meowo-1.0.0-alpha.13-linux-x64/bundle/meowo`；`scripts/build_linux_app.sh` 成功；解压到 `/tmp/opencode/meowo-alpha13-smoke` 后 `timeout 8s bundle/meowo` 退出 124（正常超时）无崩溃，日志仅 Impeller OpenGLESSDF 后端提示与无害 GTK 光标主题消息；**非完整人工交互验收**。
- Android：`dist/meowo-1.0.0-alpha.13-android-arm64.apk`，**32,419,410 B**，SHA256 **`f0314e462302b9b236c3b218ad44965fb7b70ce6720fb5b73e760ffe86d354af`**；包名 `app.meowo`，versionCode 13 / versionName 1.0.0-alpha.13，minSdk 31 / targetSdk 36 / compileSdk 36，仅 `arm64-v8a`；`libapp.so` 8,127,368 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,661,000 B；Android Debug 证书 DN `C=US,O=Android,CN=Android Debug`，SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`、SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`；`scripts/build_android_apk.sh --verify-only` 通过（仅静态校验；未安装运行；debug 签名内部测试）。
- **未验证范围**：真实 Android arm64 设备未验证（无设备）；Alpha.13 未在模拟器运行；`dist/` arm64 APK 仅构建+静态校验；Linux 仅 8 秒冒烟；Alpha.11 x86_64 审计模拟器 E2E 与 Alpha.12 历史验证仅历史（`testing.md` §5.4）。

---

## 5. 后续事项（Phase 2 backlog，保持 schema v2）

1. 真实 Android 设备验收：连接真机按 `docs/agent/testing.md` §4 执行（含 Alpha.13 已存文本搜索回退/笔刷预设与最近颜色/异步附件面板检查，及 Alpha.12/Alpha.11/Alpha.10 既有回归清单）；未执行项保持未验证，不用自动测试或历史模拟器结果替代。
2. `meowo-open` 临时目录清理策略（Alpha.13 明确延后：外部 viewer 可能仍持有、Android 二次 staging、既有失败提取测试期望保留；需评估安全回收时机与引用保护）。
3. 其他可选增强：已存文本搜索语义增强（如 Unicode 大小写折叠/多语言/是否高亮——需评估与矢量语义差异与 schema/协议影响，当前明确不做）、大资料库/搜索延迟基准、形状填充/端点/顶点编辑、选区编组/旋转/翻转、真实设备长时间稳定性与压感/延迟/完整掌拒、覆盖率/fuzz/独立安全审计、完整 AGPL 文本与许可证包。
4. 不新开会话/模拟器；不 push、不发布；不改生成 l10n；schema v2 不变。

---

## 6. 模拟器状态与清理（未在本轮执行）

- Alpha.13 未启动/使用任何模拟器（Alpha.12 亦未使用）；当前模拟器均停止（Alpha.11 交付后主 `emulator-5554` 与第二个 AVD `meowo-audit-b` 已停止，`adb devices` 为空，无 qemu/flutter_tester 残留；AVD `meowo-audit`、系统镜像与 `/tmp/opencode/{meowo-emulator,emulator-qa,audit-*,alpha11-avd,alpha11-qa}` 保留）。
- Alpha.11 x86_64 审计模拟器 E2E（`testing.md` §5.4，证据 `/tmp/opencode/meowo-emulator/alpha11-shots/`）仅为 Alpha.11 历史，**不是 Alpha.13 结果**。
- 如需清理按 `docs/agent/testing.md` §5.2；不要误删 `dist/`、真实构建产物或仓库文件；清理前确认无其他 AVD 使用同一镜像。

---

## 7. 已知限制与风险

- **验证/产物**：真实 Android 设备未验证；Alpha.13 未模拟器运行；`dist/` arm64 APK 仅构建+静态校验，未安装运行；Linux 仅 8 秒冒烟；APK debug 签名内部测试不能用于商店；不 push/不发布。
- **阅读工作台/已存文本搜索回退**：结构化目录/实时文本层/选择/链接仍仅未加密矢量 PDF 且源 ≤128 MiB（`vector=="svg"`、`book_source` 0<size≤128 MiB）；EPUB、加密（含 owner-only）、>128 MiB PDF 走 PNG 并返回不可用 `reason`/`vector_unavailable`（不尝试密码）。**Alpha.13 回退**仅读导入时保存的非笔记源页 `text_content`（每页 ≤256 KiB，NULL/非法 UTF-8 清理截断），仅 ASCII A–Z 大小写折叠、Unicode 空白/控制符折叠单空格/trim、字面量 KMP 页内不重叠；无坐标/highlight（`quads: []`）、不跨页、不搜笔记页/正文/标题/作者/附件名/批注/注释/表单、无正则/通配/OCR；没有存储文本返回 `vector_unavailable`（`Book has no stored searchable text`），有存储文本零命中成功空结果；矢量合格源打开/渲染失败保持原错误不静默回退；取消不返回部分命中；**无 OCR**、外部链接仅显示/复制不自动打开、Page Text 仅显示导入存储 `text_content`（可能为空）。
- **笔刷预设/最近颜色**：固定内置 4 项（无自定义预设编辑）；应用预设只改当前笔/荧光笔槽位 color/width，不切工具/shapeKind、不改压力曲线/透明度/历史/保存状态、不写最近颜色；`editor.recentColors` 为工作区全局设置（≤8 个不透明色/≤256 B 紧凑 JSON v1），损坏宽容清空、只读不写、设置失败吞掉且不影响绘制/保存/历史/通知，非不透明色不记录/不持久化，不跨已打开标签实时同步，不加入 purge 清理，不在 `.meowo` 快照；对话框按工具仅显示相应预设（笔/荧光笔），不新增可见 `pt` 文本（宽度在语义 value）。
- **异步附件/面板**：`listAssetsAsync` 只读 worker 允许（不在 `_workerWriteOps`），`deleteAssetAsync`/`delete_asset` 在 `_workerWriteOps` 只读仓库前置拒绝、原生仍校验；同步 API 保留；畸形响应 `bad_core`；附件面板加载/错误/重试保留旧行、`save_failed` 阻止读取陈旧元数据、删除确认/复核/flush/竞态错误本地化、busy/opening 禁用与进度；`openAsset` 每次唯一 `meowo-open/<docId>/<uuid>/<safeName>` 尚无清理策略（外部 viewer 可能仍持有/Android 二次 staging/既有测试期望保留失败目录，明确延后）。
- **数据/兼容**：`.meowo` 与 workspace 仍 schema v2，无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind；无新原生 op/C ABI/错误码；`reading.*`/`bookmarks.*`/`editor.recentColors` 仅 workspace settings，不在 `.meowo` 快照；`reading.*`/`bookmarks.*` purge 后 best-effort 清理、trash/restore 保留；`editor.recentColors` 不加入 purge 清理；损坏设置宽容处理；旧 Alpha 工作区自动归档不迁移。
- **形状/样式/背景（Alpha.12 保留）**：形状无填充、无端点/手柄/顶点编辑/虚线/阴影，箭头靠 retraced 折线；画布最小拖拽长度随缩放自适应（`max(2.0, 4.0/scale)`）且切页按页面身份取消；控制器字号 `4..200` 而 UI 滑杆 `8..72`，行高 `1..3`、透明度控制器与 UI 均 `0..1`（UI 百分比滑杆 20 档）；正文样式不支持 book 源页/infinite（`body_no_book_source`）；book 源页背景不可改（`book_source_immutable`），仅笔记页可改；additive 套索并集（仅点选切换成员）；对齐 ≥2、分布 ≥3、z-order 仅同层；无跨页多选/编组。
- **异步/缓存**：`extractAssetAsync` 复用只读 `extract_asset` worker（只读允许；同步 `extractAsset` 保留在主线程）；`openAsset` 唯一临时目录尚无清理策略；缩略图按页失效仅 dispose 全清；原生 `asset_corrupt` 提取正/负路径由原生 GTest 覆盖（保留已有目标、清理临时文件），Dart `extractAssetAsync` 集成覆盖缺失/目录/符号链接目标/只读提取，未单独构造损坏 BLOB；只读 worker 回退在只读目录/文件带 `-wal/-shm` 旁文件时仍可能 `workspace_unavailable`（不丢 WAL 帧、不触碰 sidecar）；widget 测试用 `SyncCatalogRepository` 同步目录读取，生产异步路径由 repository/workspace 测试覆盖。
- **其他**：`extract_asset` 同步 API 仍留在主线程（UI 路径已异步）；Windows 未实现；Markdown `flutter_markdown` 基础渲染；高亮 source-over 仅 Alpha.10 模拟器历史复测，真机未复测；基础掌拒仅活动笔/鼠标忽略 touch；无覆盖率/fuzz/独立安全审计；未包含完整 AGPL-3.0 文本/最终依赖许可证包；核心部分警告/回退原因仍历史兼容字符串。

---

## 8. 新窗口/接手开始清单

1. `git status --short`（本次文档同步改动待 docs/release 本地提交；`dist/` 已为 Alpha.13，不修改旧哈希记录）、`git branch --show-current`（`feat/alpha11-reading-studio`）、`git log --oneline -8`（应见 `e4a6d87`、`ca65f51`、`f474fd4`、`aeac5ca`、`409d2f2`、`f79c07c`、`7fefdae` 及后续 docs/release 提交）。
2. 检查 README.md、AGENTS.md、docs/agent 下 Alpha.13 状态/计数/产物/提交一致，且无未填的 Alpha.13 标记。
3. 阅读 `README.md`、`AGENTS.md`、本文件、`docs/agent/reports/2026-12-20-alpha13-search-polish.md`、`docs/agent/plans/2026-12-20-alpha13-search-polish.md`、`docs/agent/testing.md` §1–§6。
4. 不把 Alpha.12/Alpha.11/Alpha.10 历史数字、模拟器 E2E、旧 dist 哈希当作 Alpha.13 结果；不 push/不发布；不新开窗口/模拟器；不改生成 l10n；schema v2 不变。
