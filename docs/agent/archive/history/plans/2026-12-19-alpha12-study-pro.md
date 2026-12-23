# 2026-12-19 · Alpha.12 计划：学习/批注工具 Pro + 即时手感

- 状态：`Completed / Delivered（Alpha.12 Delivered，最终验证/基准/压力/构建/dist/本地提交均已完成；未 push、不发布）`
- 目标：把“能读能写”的阅读工作台推进到高效学习/批注工具：形状绘制、文本样式、多选/对齐/分布/层级、页面背景；同时把主线程同步资产提取和整页缩略图失效改为后台提取与按页精确失效。
- 约束：`.meowo`/workspace **schema v2 不变**（不加表/列/FTS/迁移/持久缓存/sidecar）；形状用 `StrokeElement` 折线表示，不新增元素 kind；不改变 `diffPage` 对元素索引变化 upsert 的既有契约；保持只读/原子发布/流式资产规则；所有新 UI 文案同时加 `app_en.arb` 与 `app_zh.arb` 并用 `flutter gen-l10n` 生成；真实 Android 设备仍未验证，模拟器结果仅限 x86_64 历史审计 APK。

## 1. 冻结契约（Dart 基础层）

### 1.1 形状工具
- `apps/meowo/lib/features/editor/ink_geometry.dart` 新增：
  - `enum ShapeKind { line, arrow, rectangle, ellipse }`
  - `List<Offset>? shapePolyline(ShapeKind kind, Offset start, Offset end, {double minimumExtent = 2.0, double arrowHeadLength = 12.0, int ellipseSegments = 64})`
  - 非有限坐标或宽高均小于 `minimumExtent` 返回 `null`；线段两点；箭头 retraced 折线（箭翼长度按长度/线宽 clamp）；矩形闭合 5 点；椭圆闭合采样点。
- `EditorTool` 新增 `shape`。`EditorController` 新增：`ShapeKind get shapeKind`、`void setShapeKind(ShapeKind kind)`、`bool addShape({required ShapeKind kind, required Offset start, required Offset end, double minimumExtent = 2.0})`。
- `addShape` 在只读/无当前页/当前层隐藏或锁定时不写并返回 `false`（只读沿用 `workspace_read_only` 通知）；退化拖拽返回 `false` 不产生历史/批次；成功创建单个 `StrokeElement`（`color = penColor`、`width = penWidth`、`opacity = 1`、`highlighter = false`、`pressures = 1.0`，一次 `_applyPageChange(label: 'shape')`），支持 book 源页批注、撤销/重做、保存与 PNG/PDF 导出。

### 1.2 文本样式
- `EditorController` 新增：
  - `bool updateTextElementStyle(String id, {double? fontSize, double? lineHeight, Color? color, TextAlignment? align, double? opacity})`
  - `bool updateBodyStyle({double? fontSize, double? lineHeight, Color? color, TextAlignment? align, double? opacity})`
- 归一化：fontSize clamp `4..200`（UI 8..72）、lineHeight clamp `1.0..3.0`、opacity clamp `0.0..1.0`；TextElement 保留 markdown 并修正 rect 有限/最小 `w40,h24`；BodyText 保留 markdown，仅当当前页有 body 且非 infinite/book 源页可改（否则沿用 `body_no_book_source` / 只读保护），一次历史/批次（label `text` / `body`）；无变化返回 `false`。

### 1.3 多选、全选、对齐/分布/层级
- `SelectionAlign { left, centerHorizontal, right, top, centerVertical, bottom }`（置于 editor controller 或 models 并从 models 导出，供 UI 使用）。
- `EditorController`：`bool get additiveSelection`、`void setAdditiveSelection(bool value)`（仅 UI 状态，不写文档/历史）；`bool selectAt(Offset point, {bool additive = false})`、`void selectByPolygon(List<Offset> polygon, bool rectangle, {bool additive = false})`（非 additive 完全保持旧行为；additive 命中切换成员、空白保持已有集合）；`bool selectAll()`（选择当前页所有可见未锁层元素，只读允许）；`bool alignSelection(SelectionAlign align)`（≥2 个选中元素，按 `visualBounds` 联合边界对齐，单次历史）；`bool distributeSelection({required bool horizontal})`（≥3，按左/上排序并保持两端跨度均分间隙/等间距，单次历史）；`bool bringSelectionToFront()`、`bool sendSelectionToBack()`（仅在各自所属图层内重排，`elementOrder` 变化，保持相对顺序，单次历史）。写操作走 `_requireWritable`；保留当前选中元素；不改变 `diffPage` 对元素索引变化 upsert 的契约。

### 1.4 页面背景
- `PageSummary` 增加 `PageBackground background`（并在 `copyWith` 支持），`EditorController._updateSummaryForPage` 同步 page.background。
- `EditorController`：`bool get canChangePageBackground`（`!readOnly && page != null && !isBookSourcePage`）、`bool setPageBackground(PageBackground background)`（同值/无页返回 `false`；book 源页不写文档/历史并通知 `book_source_immutable`；paged/infinite/book 笔记页通过 `_applyPageChange(label: 'page_background')` 更新 page+summary，可撤销/重做/保存/导出）。

### 1.5 即时手感（异步提取与精确缩略图失效）
- `MeowoRepository` 保留同步 `extractAsset` 兼容 API；新增：
  - `Future<({String path, int size, String mime})> extractAssetAsync(String documentId, String assetId, String targetPath)`，经 `_worker('extract_asset', ...)` 在 `Isolate.run` 的 `acquireLock:false` 句柄执行；**不得把 `extract_asset` 加入 `_workerWriteOps`**（只读工作区允许提取）；保留原生错误码/消息与响应解析。
- `AssetImageCache._runLoad` 在并发 limiter 槽内改用 `await repository.extractAssetAsync`，在 await 前后保持 disposed/stale 检查、失败缓存、lease pin、destroy `whenIdle()` 后清理目录等既有语义。
- `EditorController.openAsset` / `openAttachment` 改用异步提取（只读允许），为每个资产/打开创建唯一临时子路径避免同名覆盖与外部 viewer 读取竞态，保持/补强 disposed 与错误传播；`AttachmentsSheet` / 打开调用按需适配异步及 busy 保护。
- 编辑、撤销/重做、结构变更不再无条件 `_thumbnails.clear()`：仅精确失效受影响 page id（结构变更失效新增/删除页；重排像素不变），依赖 `PageThumbnailCache` 既有 per-key generation 失效；仅 dispose 清空。

## 2. UI/UX 契约（仅 UI agent 改这些文件）

- 形状：`EditorBottomBar` 在 Hand 后加一个 `_ToolButton`（tooltip `toolShape`，仅 `!readOnly` 可用）；形状工具激活时在横向工具栏显示 `PopupMenuButton<String>` key `shape-kind-menu` tooltip `shapeKind`（选项 tooltip/label `shapeLine`/`shapeArrow`/`shapeRectangle`/`shapeEllipse`，当前项选中态）、颜色按钮（复用 palette + `penColor` tooltip/Semantics）和宽度按钮（`strokeWidth` tooltip，文本 `'X pt'`；默认 pen 下仍只有唯一 `' pt'`）；隐藏压力曲线。Canvas 支持按下/拖动实时预览折线、抬起 `addShape`；右键/额外触点/取消/切工具/切页清空预览；支持 palm/第二指进入 pinch 取消绘制；拖拽过小取消；不改既有 freehand/高亮/橡皮/选择手势。
- 选择：Select 工具簇新增 `IconButton` key `selection-additive`（tooltip `additiveSelection`，`isSelected` 语义）和 `select-all`（tooltip `selectAll`，仅当 select 工具时或直接 Tooltip？保持唯一）；SelectionBar 在既有按钮后（横向滚动内）加 `PopupMenuButton<String>` key `selection-arrange` tooltip `arrangeSelection`，菜单项：对齐 6 项（count>=2 && !readOnly 可用）、分布水平/垂直（count>=3 && !readOnly）、置顶/置底（count>=1 && !readOnly），禁用项仍显示并带 disabled 语义；菜单文本不与其他唯一 tooltip 冲突；`selectedCount` 放入可滚动区域避免 360px/200% 溢出；保持 `copy`/`paste`/`delete`/`clearSelection` 等既有唯一性。
- Canvas additive 逻辑：`controller.additiveSelection || HardwareKeyboard Shift/Ctrl/Meta`；additive 下不启动移动/手柄缩放，走点选切换/套索并集；保持既有非 additive 点选/移动/缩放/套索行为与取消路径。
- 文本样式：新 `apps/meowo/lib/features/editor/text_style_dialog.dart`（`TextStyleSpec` + `showTextStyleDialog`，或名字一致的等价公共 API），AlertDialog `scrollable: true` + SingleChildScrollView/Wrap 适配 360x800@200% 与横屏；字号滑杆 8..72（语义 label + `X pt`，不 autofocus）、行高 1.0..3.0、透明度 0..1（百分比语义）、对齐 `text-style-align-left/center/right` tooltip `textAlignLeft/Center/Right`、色板 `text-style-color-<hex>` 48px 圆形 + Semantics button/selected/color name、Cancel/Apply key `text-style-apply`、溢出提示 `pageTextOverflowHint`；SelectionBar 仅单选 TextElement 时显示 key `selection-text-style` tooltip `textStyle`（只读禁用）；底部 Insert 菜单加 `bodyStyle`（label `bodyTextStyle`，`!readOnly && !infinite && !book source && body != null`）先打开对话框再 `updateBodyStyle`，保留 markdown；保持 `selection-edit` 原 markdown 编辑不受影响。
- 页面背景：底部页 More 菜单（paged/book）加 `background` value（label `pageBackground`，enabled `!readOnly && !isBookSourcePage`）；infinite 行加 key `page-background-button` tooltip `pageBackground`（只读禁用）；对话框 key `page-background-dialog`（AlertDialog scrollable，Wrap 4 个 ChoiceChip keys `page-bg-blank/ruled/grid/dotted`，标签复用 `bg*`，Cancel/Apply key `page-background-apply`）；不改 insert-note 对话框 `insert-bg-*` 既有行为与测试。
- 所有新增图标按钮 Tooltip + Semantics（label/enabled/selected/toggled），触控目标尽量 44–48dp，禁用不隐藏；360px/200% 无 overflow；不要增加 Reader chrome 图标；不要给只读 LayersPanel 添加 `PopupMenuButton<String>`；生成 l10n 只通过 `flutter gen-l10n`，中英 ARB 键与消息参数一致。
- 新增 en/zh ARB 键（建议）：`toolShape, shapeKind, shapeLine, shapeArrow, shapeRectangle, shapeEllipse, textStyle, textStyleTitle, bodyTextStyle, fontSize, lineHeight, textColor, textOpacity, textAlignLeft, textAlignCenter, textAlignRight, additiveSelection, arrangeSelection, alignLeft, alignCenterH, alignRight, alignTop, alignCenterV, alignBottom, distributeHorizontal, distributeVertical, bringToFront, sendToBack, pageBackground`（复用已有 `selectAll/apply/cancel/bg*/layerOpacity/pageTextOverflowHint/penColor/strokeWidth/paperBackground` 等；实际采用键名见 §3）。

## 3. 测试与验收（最终结果）

- 控制器/模型/几何：形状 4 类折线精确点、退化/非有限拒绝、只读/锁定层/book 源页批注/撤销重做/持久化；文本样式 clamp/无变化/undo/只读/body guard/markdown 保留；additive 点选集合切换/空白保留/套索并集/selectAll 跳过隐藏锁定/6 向对齐/3+ 分布/置顶置底按层单次历史/elementOrder 不污染 pageOrder/layerOrder/只读；背景 setter 同值/源页拒绝/笔记页/infinite/undo/summary 同步；`extractAssetAsync` 字节与错误（缺失/目录/symlink；原生 `asset_corrupt` 正/负提取由原生 GTest 覆盖）、只读第二实例允许提取且仍拒写、AssetImageCache stale/disposed/lease/并发、openAsset 唯一路径与并发、缩略图仅受影响页面失效。
- Widget/UI：`study_ui_test.dart` 覆盖形状工具选择/菜单/绘制各 kind/退化取消/缩放自适应最小长度/切页按页身份取消/只读禁用/360@200%/44dp 语义；多选按钮/Shift+Ctrl+Meta 点击/pointer-down 抖动/additive 套索/全选/对齐菜单禁用与执行/撤销；文本样式单选入口与 body 菜单（标题 `bodyTextStyle`）、透明度 0..1 与 0% 往返、应用/取消/禁用/横屏 200% 滚动/语义/await 后页面变化拒写；页面背景菜单/对话框/源页与只读禁用/undo/页面瓦片缩略图刷新；唯一 tooltip/key 回归（copy/clearSelection/100%/pt/reader chrome/readOnly LayersPanel/隐藏 chrome focus）。
- 文档/发布（最终）：版本 `1.0.0-alpha.12+12`，核心 `1.0.0-alpha.12`；分支 `feat/alpha11-reading-studio`，基线 `7fefdae`；代码提交 `f79c07c`（core）、`409d2f2`（app），docs/release 为随后分支 HEAD 本地提交（未 push、未发布）。最终 `scripts/verify.sh --bench` exit 0：Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **86/86（8 套件：workspace 21、document_store 7、asset_store 6、book_import 11、book_export 11、mupdf_import 3、mupdf_export 7、book_reader 20）**；`flutter gen-l10n`；`flutter analyze` **No issues found**；Flutter **278/278 All tests passed（23 个测试文件）**。Release 基准与压力复测 exit 0；Linux/Android 构建成功且 Android `--verify-only` 静态校验通过；`dist/` 已覆盖 Alpha.12（Linux 41,932,542 B / SHA256 `e57f6a360d91812a811831e79217071fcf90f20d1073e57aeb953e16e8e75303`、Android 32,342,950 B / SHA256 `91b71264c9be102b4cdf055e3da271fc0aef7436a18d8d0dd4a34144cc3883b3`），旧 Alpha.11 二进制已移除，`SHA256SUMS` 更新且 `sha256sum -c` 通过，`dist/README.md` 重写。Alpha.12 未在模拟器或真实 Android 设备运行；真实设备未验证；不 push、不发布。详见 `docs/agent/reports/2026-12-20-alpha12-study-pro.md` 与 `testing.md`。

---

## 执行跟踪（最终，2026-12-20）

- 分支/基线：`feat/alpha11-reading-studio` @ `7fefdae`（Alpha.11 `1.0.0-alpha.11+11`）。代码提交：`f79c07c`（core：只读 worker 回退与核心版本升级）、`409d2f2`（app：Alpha.12 学习工具、异步提取与目录刷新）；docs/release 为随后分支 HEAD 本地提交；未 push、不发布。
- 实现（并行代理完成后已整合）：
  - Foundation A（`ses_d71144be3ffestbFnFENt6793e`）：`ink_geometry.dart`、`editor_controller.dart`、`asset_cache.dart`、`page_thumbnail_cache.dart`、`core/models.dart`、`data/repository.dart`、`save_batch.dart` 及模型/控制器/集成/性能测试。
  - UI B（`ses_d7111c868ffebKjNGd3mJLLgDg`）：形状/文本样式/多选对齐分布/背景 UI、双 ARB + `flutter gen-l10n`、`study_ui_test.dart`；后续收尾审查修复（透明度 0..1、正文标题 `bodyTextStyle`、形状缩放最小长度与切页取消、await 后复核、additive pointer-down 抖动）已整合并由测试覆盖。
  - Static review（`ses_d70fce557ffeVWxFD0MEzwGx5x`）、Native C（`ses_d70fb5d18ffeHqlefCEsntZX7K`：只读 worker 回退 + 3 workspace 用例）、Library D（`ses_d70faf7d6ffeAhMDYnE3KebP2x`：异步目录 + latest-wins/旧结果保留）、docs synchronizer（`ses_d70fa6996ffeJfSEkH1XG673c7`）均已完成。
- 实际实现与冻结计划的偏差/补充：
  1. ARB 实际键名：`alignHorizontalCenter`/`alignVerticalCenter`/`distributeHorizontally`/`distributeVertically`，无 `textStyleTitle`（对话框默认 `textStyle`，正文传 `bodyTextStyle`）；en/zh 一致，`flutter gen-l10n` 生成代码。
  2. 原生 worker 只读回退提前交付 Phase 2：`Workspace(take_lock=false)` 在只读权限/FS 条件下回退严格只读（`readOnly=true`、`query_only`、无旁文件才 immutable、不创建/归档/清理/锁/sidecar、写操作 `workspace_read_only`；可写 worker 不变）；残余边界为只读目录/文件带 `-wal/-shm` 时仍可能 `workspace_unavailable`（不丢 WAL 帧）。
  3. 异步资料库目录提前交付 Phase 2：`listDocumentsAsync`/`listFoldersAsync`、`WorkspaceController` latest-wins/保留旧数据/错误恢复/合并打开 tab 元数据；widget 测试用 `SyncCatalogRepository`，生产仍异步 worker。
  4. 形状几何细节：`shapePolyline` 拒绝非有限/负参数，宽高均小于 min extent 才拒绝（单轴非零有效），箭头 5 点 retraced 且头长 clamp `[max(arrowHeadLength,0.22*d), 0.45*d]`，矩形/椭圆闭合首尾同点，零宽高有限；`addShape` 用笔色/笔宽，固定 `opacity=1`/`highlighter=false`/压力 1.0。
  5. schema v2 未变：无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind；无新增原生 op/C ABI 变更；形状是普通 `StrokeElement` 折线；`diffPage` 索引 upsert 契约未变。
- Phase 2 backlog 状态：
  - 已提前交付：异步资料库目录刷新（剩余仅大资料库/搜索延迟基准可选）；原生只读 worker 回退；`openAsset`/`openAttachment` 唯一临时路径。
  - 仍待后续（未包含在 Alpha.12）：`listAssetsAsync`/`deleteAssetAsync` 与 `_workerWriteOps`/原生只读守卫、`AttachmentsSheet` 生成/卸载守卫、`meowo-open` 临时目录清理策略；保持 schema v2，无协议/schema 变更。
- 最终验证/产物（已回填）：`scripts/verify.sh --bench` exit 0；GTest 86/86（8 套件）、CTest 1/1、Flutter 278/278（23 文件）、`flutter analyze` No issues found；Release 基准（create_500_pages 21.229504 ms、save 20k 498.5224 ms、load 20k 179.040113 ms、extract 64 MiB 26.465166 ms、峰值 RSS 144.5546875 MiB 等）与压力 exit 0；Linux/Android 构建成功，Android `--verify-only` 静态校验通过；`dist/` 已覆盖 Alpha.12（旧 Alpha.11 tar/apk 已移除，`SHA256SUMS` 校验通过，`dist/README.md` 已重写）。Alpha.12 未在模拟器或真实 Android 设备运行；真实 Android 设备未验证；Alpha.11 x86_64 模拟器 E2E 仅历史（`testing.md` §5.4）；不 push、不发布。
