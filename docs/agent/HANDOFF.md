# HANDOFF · Alpha.12 Study Pro（交付/接手入口）

- 更新日期：2026-12-20
- 分支：`feat/alpha11-reading-studio`（基线 Alpha.11 `7fefdae`；本地提交，未 push、未发布）
- 工作目录：`/home/mide/local_playground/Meowo`
- 当前版本：**`1.0.0-alpha.12+12`**（核心 `1.0.0-alpha.12`）
- 代码提交：`f79c07c`（core：`add read-only worker fallback and bump core to Alpha.12`）、`409d2f2`（app：`deliver Alpha.12 study tools, async extraction and catalog refresh`）；docs/release 为随后分支 HEAD 本地提交（未 push、不发布）
- 交付状态：**Alpha.12 Delivered / Verified**。`scripts/verify.sh --bench` exit 0：Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **86/86（8 套件）**；`flutter gen-l10n`；`flutter analyze` **No issues found**；Flutter **278/278 All tests passed（23 个测试文件）**；Release 基准与压力复测 exit 0；Linux/Android release 构建成功，Android APK `--verify-only` 静态校验通过；`dist/` 已覆盖为 Alpha.12（旧 Alpha.11 二进制已移除，`SHA256SUMS` 更新且 `sha256sum -c` 通过，`dist/README.md` 已重写）。
- **Alpha.12 未在模拟器或真实 Android 设备运行**；真实 Android 设备未验证（无设备）；`dist/` arm64 APK 仅构建 + 静态校验，未安装运行。Alpha.11 x86_64 审计模拟器 E2E（`testing.md` §5.4）仅为历史证据，不覆盖 Alpha.12。不 push、不发布；本轮未创建会话/模拟器。

---

## 1. 接手前必读

1. `AGENTS.md`（规则、架构速记、测试约定、限制）
2. `README.md`（当前 Alpha.12 最终状态、功能、命令与限制）
3. `docs/agent/README.md`（文档索引/当前状态）
4. `docs/agent/plans/2026-12-19-alpha12-study-pro.md`（冻结契约 + 最终执行/偏差记录）
5. `docs/agent/reports/2026-12-20-alpha12-study-pro.md`（Alpha.12 交付报告：内容、最终验证/基准/压力/产物、偏差与限制）
6. 本文件（契约、文件地图、最终验证/产物、后续事项）
7. `docs/agent/architecture.md`、`format.md`、`protocol.md`、`ux.md`、`testing.md`、`decisions.md`（D-046）
8. 历史参考：`docs/agent/reports/2026-12-19-alpha11-reading-studio.md`（已交付历史，不是当前状态）

---

## 2. Alpha.12 交付契约与实现摘要

### 2.1 目标与约束

在 Alpha.11 阅读工作台上增加学习/批注工具与即时手感：形状绘制、文本/正文样式、多选/全选/对齐/分布/层级、页面背景；异步资产提取与精确缩略图失效；原生只读 worker 回退；异步资料库目录刷新。**schema v2 严格不变**（无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind）；**无新增原生 op/C ABI 变更**；形状用普通 `StrokeElement` 折线；不改变 `diffPage` 对元素索引变化 upsert 的既有契约；`reading.*`/`bookmarks.*` 仍仅在 workspace settings、不在 `.meowo` 快照。全部功能已落地、测试并随 `f79c07c`/`409d2f2` 提交。

### 2.2 Dart 基础层

- **形状**：`ink_geometry.dart` 的 `ShapeKind { line, arrow, rectangle, ellipse }`、`shapePolyline(kind, start, end, {minimumExtent=2.0, arrowHeadLength=12.0, ellipseSegments=64})`；非有限/负参数 null；宽高均 `< minimumExtent` null；线 2 点；箭头 5 点 retraced（28° 箭翼，头长 clamp `[max(arrowHeadLength, 0.22*d), 0.45*d]`）；矩形闭合 5 点；椭圆闭合 `segments+1` 点（`ellipseSegments>=3`）；零宽/高保持有限。
- `EditorTool.shape`；`shapeKind`/`setShapeKind`/`addShape({kind,start,end,minimumExtent=2.0})`；成功创建单个普通 `StrokeElement`（`color=penColor`、`width=penWidth`、`opacity=1`、`highlighter=false`、压力 1.0；label `shape`）；荧光笔工具激活时仍用笔色/笔宽；只读/无页/层隐藏/锁定拒绝；退化拖拽 false 无历史/批次；支持 book 源页批注、撤销/重做、保存、PNG/PDF 导出；画布 live preview 不进入静态缓存/导出；画布最小拖拽长度随缩放自适应（`max(2.0, 4.0/max(scale,0.001))`）且切页按发起页 `PageModel` identity 取消预览/手势、不向旧页提交。形状无填充/端点/手柄/顶点编辑。
- **文本/正文样式**：`updateTextElementStyle(id, {fontSize,lineHeight,color,align,opacity})`、`updateBodyStyle({...})`；非有限值忽略；fontSize clamp `4..200`（UI 滑杆 `8..72`）、lineHeight `1..3`、opacity `0..1`（UI 百分比滑杆 0..1、20 档，0% 可往返）；保留 markdown；文本几何损坏修复为有限、最小 `40×24` 且位于页面边界（infinite 用 `kInfiniteCanvasBounds`）；锁/隐藏层拒绝文本样式；只读 `workspace_read_only`；`updateBodyStyle` 在 infinite/book 源页通知 `body_no_book_source` 且不写，无 body false，book 笔记页可用；单次历史 label `text`/`body`；无变化 false；文本/正文/背景对话框 await 后复核 mounted/disposed/非只读/页面与元素或 body 身份/可写条件，正文对话框标题 `bodyTextStyle`。
- **多选/排列**：`SelectionAlign` 6 向；`additiveSelection` UI 状态（初始化/离开选择工具重置，不写文档/历史）；`selectAt(point,{additive})` additive 切换成员、空白保留（画布点击使用 pointer-down 点防抖动）；`selectByPolygon(polygon,rectangle,{additive})` additive 并集（永不移除）；`selectAll()` 选可见未锁元素且只读允许；`alignSelection`（≥2，按 `visualBounds` 联合边界，单次历史）；`distributeSelection(horizontal:)`（≥3，保持两端、等间隙，单次历史）；`bringSelectionToFront`/`sendSelectionToBack`（仅所属可见未锁图层内重排，保留相对顺序，仅 `elementOrder`，单次历史）；保留选中；不污染 `pageOrder`/`layerOrder`。
- **页面背景**：`PageSummary.copyWith(background:)`；`canChangePageBackground`（`!disposed && !readOnly && page != null && !isBookSourcePage`）；`setPageBackground` 同值/无页 false；book 源页通知 `book_source_immutable` 不写；paged/infinite/book 笔记页 `_applyPageChange(label:'page_background')`，更新 summary，支持撤销/重做/保存/导出。
- **异步提取与缓存**：`MeowoRepository.extractAssetAsync`（`_worker('extract_asset',...)`，**不在 `_workerWriteOps`**，只读允许，错误传播；同步 `extractAsset` 保留在主线程）；`AssetImageCache` 在 limiter 槽内 await 异步提取，保持 disposed/stale 检查、失败缓存仅非 stale、pin/lease、retire grace、dispose 立即完成 pending 并等 limiter idle 后清理目录；`EditorController.openAsset`/`openAttachment` 异步提取到唯一 `meowo-open/<docId>/<uuid>/<safeName>`（非法字符替换、空/`.`/`..` 回退 `asset`，提取前后 disposed 检查，只读允许，错误传播；`AttachmentsSheet` busy 守卫；当前尚无自动清理策略）；缩略图仅按受影响页 `invalidatePage`/`invalidateKeys`（结构增删/撤销失效新增/删除页；重排不失效），仅 dispose `clear()`。
- **异步资料库目录**：`listDocumentsAsync`/`listFoldersAsync` 复用只读 op，严格响应解析，只读允许，同步 API 不变；`WorkspaceController.refresh` 使用 `_catalogGeneration` latest-wins/dispose 失效、并行取 docs+folders 当前 generation 原子应用、loading 保留旧数据、错误保留旧数据并可恢复、合并打开 tab 较新元数据；`test_helpers.dart` 的 `SyncCatalogRepository` 仅测试用（生产走异步 worker）。

### 2.3 原生核心

- `kCoreVersion = "1.0.0-alpha.12"`；`Workspace(take_lock=false)` 读写打开遇到只读权限/FS 条件（`sqlite3_db_readonly!=0` 或 `storage_open_failed`/`storage_failed` 且 `SQLITE_READONLY/PERM/CANTOPEN`）回退严格只读连接（`read_only_=true`、`query_only`、仅在无 `-wal/-shm` 时 immutable 回退），worker 不创建/归档/清理/加锁/写 sidecar，写操作 `workspace_read_only`；可写 worker 仍可写；缺失/损坏/忙碌错误原样保留不归档。
- 只读白名单、其他 op 与 schema v2 均未改变；`extract_asset`/`list_documents`/`list_folders` 原本就在只读白名单。
- 原生测试：Workspace 21（新增 3 个 worker 回退测试）、DocumentStore 7、AssetStore 6、BookImport 11、BookExport 11、MupdfImport 3、MupdfExport 7、BookReader 20，共 **86/86、8 套件**；CTest wrapper **1/1**。
- 残余边界：只读目录/文件且存在 `-wal/-shm` 旁文件时仍不能 immutable 回退，可能返回 `workspace_unavailable`（绝不静默丢 WAL 帧，不触碰旁文件）。

### 2.4 UI/本地化

- 形状工具按钮/`shape-kind-menu`/颜色宽度控件（44dp 目标/语义，只读禁用，隐藏压力曲线）、画布 live preview/取消；选择工具 `selection-additive`/`select-all`、`selection-arrange` 菜单（6 对齐/2 分布/置顶置底，按数量与只读禁用但显示，`selection-arrange-<value>`）；`selection-text-style`（仅单选文本）、`text_style_dialog.dart`（`TextStyleSpec`/`showTextStyleDialog`，滚动/预览/溢出提示/语义/色板/对齐/0..1 透明度/Cancel/Apply）；Insert 菜单 `insert-body-style`（标题 `bodyTextStyle`）；页面背景入口（paged/book More 菜单 `page-more-background`、infinite `page-background-button`、页面导航瓦片 `background`）与 `study_dialogs.dart`（`page-background-dialog`、4 个 `page-bg-*` ChoiceChip、`page-background-apply`；页面瓦片改背景刷新对应缩略图）；保留 `insert-bg-*`。
- 新增 ARB 键（en/zh 一致，`flutter gen-l10n` 重生成，不手改 generated）：`toolShape, shapeKind, shapeLine, shapeArrow, shapeRectangle, shapeEllipse, textStyle, bodyTextStyle, fontSize, lineHeight, textColor, textOpacity, textAlignLeft, textAlignCenter, textAlignRight, additiveSelection, arrangeSelection, alignLeft, alignHorizontalCenter, alignRight, alignTop, alignVerticalCenter, alignBottom, distributeHorizontally, distributeVertically, bringToFront, sendToBack, pageBackground`。

---

## 3. 文件地图

### 3.1 新增源文件/文档

- Dart：`apps/meowo/lib/features/editor/text_style_dialog.dart`、`apps/meowo/lib/features/editor/study_dialogs.dart`
- 测试：`apps/meowo/test/study_geometry_test.dart`、`apps/meowo/test/study_controller_test.dart`、`apps/meowo/test/study_ui_test.dart`
- 文档：`docs/agent/plans/2026-12-19-alpha12-study-pro.md`、`docs/agent/reports/2026-12-20-alpha12-study-pro.md`、本文件；长期文档 `README.md`、`AGENTS.md`、`docs/agent/{README,architecture,format,protocol,ux,testing,decisions}.md` 已同步

### 3.2 修改文件（已包含在提交）

- 原生：`packages/meowo_core/native/src/common/util.h`（版本）、`src/workspace.{h,cpp}`（只读 worker 回退）、`tests/workspace_test.cpp`（+3 用例）
- Dart：`apps/meowo/pubspec.yaml`（`1.0.0-alpha.12+12`）、`lib/core/models.dart`（`SelectionAlign`、`PageSummary.copyWith(background)`）、`lib/data/repository.dart`（`extractAssetAsync`/`listDocumentsAsync`/`listFoldersAsync`、严格解析）、`lib/data/save_batch.dart`（非有限 JSON 相等保守回退）、`lib/app/workspace_controller.dart`（异步目录 latest-wins/保留/合并）、`lib/features/editor/{ink_geometry,editor_controller,asset_cache,canvas_view,editor_bars,editor_panels,editor_screen}.dart`、`lib/l10n/{app_en,app_zh}.arb` 与 `lib/l10n/generated/*`（由 `flutter gen-l10n` 生成，不手改）
- 测试：`apps/meowo/test/{core_integration_test,models_test,performance_foundation_test,reader_controller_test,test_helpers,workspace_library_test,library_ui_progress_test}.dart`
- 文档（本轮同步）：见 §3.1
- 产物（不在文档编辑范围；已由 main 真实构建并更新）：`dist/meowo-1.0.0-alpha.12-linux-x64.tar.gz`、`dist/meowo-1.0.0-alpha.12-android-arm64.apk`、`dist/SHA256SUMS`、`dist/README.md`；旧 Alpha.11 tar/apk 已移除。

### 3.3 关键参考位置

- 几何/控制器：`lib/features/editor/ink_geometry.dart`（`shapePolyline`）、`editor_controller.dart`（`addShape`/`updateTextElementStyle`/`updateBodyStyle`/additive/align/distribute/z-order/`setPageBackground`/`openAsset`/缩略图失效）、`asset_cache.dart`（异步提取）、`workspace_controller.dart`（异步目录）。
- 仓库：`lib/data/repository.dart`（异步 worker 方法、`_workerWriteOps` 仍仅 `add_asset_file`/`import_book`/`import_markdown`）。
- 原生：`packages/meowo_core/native/src/workspace.cpp`（`open_readonly_workspace_db`/`open_or_create_workspace_db` 回退）、`tests/workspace_test.cpp` 新增 3 用例。
- UI：`editor_bars.dart`/`editor_panels.dart`/`editor_screen.dart`/`canvas_view.dart`/`text_style_dialog.dart`/`study_dialogs.dart`。
- 测试说明/覆盖：`docs/agent/testing.md` §1–§3；交付报告 §1–§3。

---

## 4. 最终验证与产物（2026-12-20，已实测）

### 4.1 门禁与测试

- `scripts/verify.sh --bench` **exit 0**：Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **86/86 tests、8 suites**（Workspace 21、DocumentStore 7、AssetStore 6、BookImport 11、BookExport 11、MupdfImport 3、MupdfExport 7、BookReader 20）；`flutter gen-l10n`；`flutter analyze` **No issues found**；Flutter **278/278 All tests passed（23 个测试文件）**（含 `study_geometry_test`、`study_controller_test`、`study_ui_test`）。
- 历史 Alpha.11 为 GTest 83/83、Flutter 218/218（实际 20 个测试文件；旧 21 文件记录为历史误差）；不得作为 Alpha.12 结果。

### 4.2 Release 基准（`scripts/verify.sh --bench` / `scripts/bench.sh`，Release，Linux x64）

`create_500_pages_ms` 21.229504；`open_500_page_doc_ms` 2.806433；`load_empty_page_in_500_doc_ms` 0.271363；`save_20k_strokes_ms` 498.5224；`load_20k_strokes_ms` 179.040113；`save_single_element_avg_ms` 5.96517038；`add_64mib_asset_ms` 131.469532；`extract_64mib_asset_ms` 26.465166；`rss_after_500_pages_mib` 12.01171875；`rss_after_20k_strokes_mib` / `peak_rss_mib` 144.5546875 MiB（含测试 JSON 夹具）。

### 4.3 Release 压力（`scripts/stress_large_pdf.sh`，exit 0）

- 120 MiB 源（`source_bytes` 125,830,077）：`import_ms` 432.669085、`render_svg_ms` 229.51688、`get_page_ms` 0.342246、`export_ms` 221.438897、`exported_pages` 2、`fallback_pages` 0、`output_bytes` 3,754、`pages` 2、`peak_rss_mib` 14.1796875（`rss_after_import`/`rss_after_svg` 同）、`svg_bytes` 7,895、`vector` `svg`、`vector_pages` 2。
- 329 MiB 源（`source_bytes` 344,982,461）：`import_ms` 1,102.388142、`render_svg_ms` 0、`get_page_ms` 0.240273、`export_ms` 7.5389、`exported_pages` 2、`fallback_pages` 2、`output_bytes` 12,697、`pages` 2、`peak_rss_mib` 14.296875、`vector` `raster`、`vector_fallback_reason` `large_source_raster`、`vector_page_available` false、`vector_pages` 0。

### 4.4 发布产物（`dist/`，本地构建；未 push/未发布）

- 版本：`1.0.0-alpha.12+12`，core `1.0.0-alpha.12`；旧 Alpha.11 tar/apk 已移除；`dist/SHA256SUMS` 已更新且 `sha256sum -c` 通过；`dist/README.md` 已重写为 Alpha.12。
- Linux：`dist/meowo-1.0.0-alpha.12-linux-x64.tar.gz`，**41,932,542 B**，SHA256 **`e57f6a360d91812a811831e79217071fcf90f20d1073e57aeb953e16e8e75303`**；顶层 `meowo-1.0.0-alpha.12-linux-x64/bundle/meowo`；`scripts/build_linux_app.sh` 成功；解压后 `timeout 8s bundle/meowo` 退出 124（正常超时）无崩溃，仅 Impeller OpenGLESSDF 后端提示与无害 GTK 光标主题消息；**非完整人工交互验收**。
- Android：`dist/meowo-1.0.0-alpha.12-android-arm64.apk`，**32,342,950 B**，SHA256 **`91b71264c9be102b4cdf055e3da271fc0aef7436a18d8d0dd4a34144cc3883b3`**；包名 `app.meowo`，versionCode 12 / versionName 1.0.0-alpha.12，minSdk 31 / targetSdk 36 / compileSdk 36，仅 `arm64-v8a`；`libapp.so` 8,061,832 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,650,072 B（区别于 Alpha.11 的 11,649,320 B）；Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`；`scripts/build_android_apk.sh --verify-only` 通过（仅静态校验；未安装运行；debug 签名内部测试）。
- **未验证范围**：真实 Android arm64 设备未验证（无设备）；Alpha.12 未在模拟器运行；`dist/` arm64 APK 仅构建+静态校验；Linux 仅 8 秒冒烟；Alpha.11 x86_64 审计模拟器 E2E 仅历史（`testing.md` §5.4）。

---

## 5. 后续事项（Phase 2 backlog，保持 schema v2）

1. 真实 Android 设备验收：连接真机按 `docs/agent/testing.md` §4 执行（含 Alpha.12 形状/样式/多选/背景/异步目录/只读 worker 检查及既有 Alpha.10/Alpha.11 回归清单）；未执行项保持未验证，不用自动测试或历史模拟器结果替代。
2. 异步附件/清理扩展（未包含在 Alpha.12）：`listAssetsAsync`/`deleteAssetAsync` 与 `_workerWriteOps`/原生只读守卫、`AttachmentsSheet` 生成/卸载守卫、`meowo-open` 临时目录清理策略。
3. 其他可选增强：大资料库/搜索延迟基准、形状填充/端点/顶点编辑、选区编组/旋转/翻转、真实设备长时间稳定性与压感/延迟/完整掌拒、覆盖率/fuzz/独立安全审计、完整 AGPL 文本与许可证包。
4. 不新开会话/模拟器；不 push、不发布；不改生成 l10n；schema v2 不变。

---

## 6. 模拟器状态与清理（未在本轮执行）

- Alpha.12 未启动/使用任何模拟器；当前模拟器均停止（Alpha.11 交付后主 `emulator-5554` 与第二个 AVD `meowo-audit-b` 已停止，`adb devices` 为空，无 qemu/flutter_tester 残留；AVD `meowo-audit`、系统镜像与 `/tmp/opencode/{meowo-emulator,emulator-qa,audit-*,alpha11-avd,alpha11-qa}` 保留）。
- Alpha.11 x86_64 审计模拟器 E2E（`testing.md` §5.4，证据 `/tmp/opencode/meowo-emulator/alpha11-shots/`）仅为 Alpha.11 历史，**不是 Alpha.12 结果**。
- 如需清理按 `docs/agent/testing.md` §5.2；不要误删 `dist/`、真实构建产物或仓库文件；清理前确认无其他 AVD 使用同一镜像。

---

## 7. 已知限制与风险

- **验证/产物**：真实 Android 设备未验证；Alpha.12 未模拟器运行；`dist/` arm64 APK 仅构建+静态校验，未安装运行；Linux 仅 8 秒冒烟；APK debug 签名内部测试不能用于商店；不 push/不发布。
- **阅读工作台**：结构化目录/文本层/选择/书内搜索/链接仅未加密矢量 PDF 且源 ≤128 MiB（`vector=="svg"`、`book_source` 0<size≤128 MiB）；EPUB、加密（含 owner-only）、>128 MiB PDF 走 PNG 并返回不可用 `reason`/`vector_unavailable`（不尝试密码）；**无 OCR**、扫描图文本/批注注释搜索/跨页匹配；外部链接仅显示/复制不自动打开；Page Text 仅显示导入存储的 `text_content`（可能为空）。
- **数据/兼容**：`.meowo` 与 workspace 仍 schema v2，无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind；形状为普通 `StrokeElement` 折线；文本/正文样式与页面背景用既有字段；`reading.*`/`bookmarks.*` 仅 workspace settings，不在 `.meowo` 快照；只读不写；purge best-effort 清理、trash/restore 保留；损坏设置宽容处理；旧 Alpha 工作区自动归档不迁移。
- **形状/样式/背景**：形状无填充、无端点/手柄/顶点编辑/虚线/阴影，箭头靠 retraced 折线；画布最小拖拽长度随缩放自适应且切页按页面身份取消；控制器字号 `4..200` 而 UI 滑杆 `8..72`，行高 `1..3`、透明度控制器与 UI 均 `0..1`（UI 百分比滑杆 20 档）；正文样式不支持 book 源页/infinite（`body_no_book_source`）；book 源页背景不可改（`book_source_immutable`），仅笔记页可改；additive 套索并集（仅点选切换成员）；对齐 ≥2、分布 ≥3、z-order 仅同层。
- **异步/缓存**：`extractAssetAsync` 复用只读 `extract_asset` worker（只读允许；同步 `extractAsset` 保留在主线程）；`openAsset` 每次创建唯一 `meowo-open/<docId>/<uuid>/<safeName>`，尚无清理策略；缩略图按页失效仅 dispose 全清；原生 `asset_corrupt` 提取正/负路径由原生 GTest 覆盖（保留已有目标、清理临时文件），Dart `extractAssetAsync` 集成覆盖缺失/目录/符号链接目标/只读提取，未单独构造损坏 BLOB；只读 worker 回退在只读目录/文件带 `-wal/-shm` 旁文件时仍可能 `workspace_unavailable`（不丢 WAL 帧、不触碰 sidecar）；widget 测试用 `SyncCatalogRepository` 同步目录读取，生产异步路径由 repository/workspace 测试覆盖。
- **其他**：`extract_asset` 同步 API 仍留在主线程（UI 路径已异步）；Windows 未实现；Markdown `flutter_markdown` 基础渲染；高亮 source-over 仅 Alpha.10 模拟器历史复测，真机未复测；基础掌拒仅活动笔/鼠标忽略 touch；无覆盖率/fuzz/独立安全审计；未包含完整 AGPL-3.0 文本/最终依赖许可证包；核心部分警告/回退原因仍历史兼容字符串。

---

## 8. 新窗口/接手开始清单

1. `git status --short`（本次文档同步改动待 docs/release 本地提交；`dist/` 已为 Alpha.12，不修改旧哈希记录）、`git branch --show-current`（`feat/alpha11-reading-studio`）、`git log --oneline -5`（应见 `409d2f2`、`f79c07c`、`7fefdae` 及后续 docs/release 提交）。
2. 检查 README.md、AGENTS.md、docs/agent 下 Alpha.12 状态/计数/产物/提交一致，且无未填的 Alpha.12 标记。
3. 阅读 `README.md`、`AGENTS.md`、本文件、`docs/agent/reports/2026-12-20-alpha12-study-pro.md`、`docs/agent/plans/2026-12-19-alpha12-study-pro.md`、`docs/agent/testing.md` §1–§6。
4. 不把 Alpha.11/Alpha.10 历史数字、模拟器 E2E、旧 dist 哈希当作 Alpha.12 结果；不 push/不发布；不新开窗口/模拟器；不改生成 l10n；schema v2 不变。
