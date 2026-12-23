# 2026-12-20 · Alpha.12 Study Pro 交付报告

- 状态：`Delivered / Verified（Alpha.12 Delivered；最终门禁、基准、压力、构建、dist 覆盖与本地提交均已完成；未 push、未发布）`
- 分支：`feat/alpha11-reading-studio`（基线 Alpha.11 `7fefdae`）
- 版本：**`1.0.0-alpha.12+12`**（核心 `1.0.0-alpha.12`）
- 本地提交：`f79c07c`（core：只读 worker 回退与核心版本升级）、`409d2f2`（app：Alpha.12 学习工具、异步提取与目录刷新）；docs/release 为随后分支 HEAD 本地提交（未 push、未发布）
- 目标：把 Meowo 推进为学习/批注工具（形状、文本/正文样式、多选/对齐/分布/层级、页面背景）并改善即时手感（异步资产提取、精确缩略图失效、异步资料库目录、可写/只读 worker 边界），同时保持 **schema v2 不变**、无新原生协议 op、真实 FFI/GTest 与诚实文档。目标已达成并完成最终验证与打包。
- 关键诚实声明：**Alpha.12 未在 Android 模拟器或真实 Android 设备运行**；真实 Android 设备未验证（无设备）；`dist/` 的 arm64 APK 仅构建 + 静态校验，未安装运行。Alpha.11/Alpha.10 的测试、基准、模拟器与旧产物记录仅作历史参考（`testing.md` §5.4 等），不是 Alpha.12 结果。

---

## 1. 交付内容

### 1.1 原生核心（C++23；schema v2、协议 op 不变）

| 文件 | 状态 | 内容 |
|---|---|---|
| `src/common/util.h` | 修改 | `kCoreVersion = "1.0.0-alpha.12"`；schema 版本仍 2 |
| `src/workspace.{h,cpp}` | 修改 | `Workspace(take_lock=false)` 只读回退：读写打开遇到只读权限/FS 条件（`sqlite3_db_readonly != 0`，或 `storage_open_failed`/`storage_failed` 且 SQLite `READONLY`/`PERM`/`CANTOPEN`）时回退严格只读连接（`read_only_=true`、`query_only`、仅在无 `-wal/-shm` 时 immutable 回退）；worker 不创建/归档/清理/加锁/写 sidecar；写操作返回 `workspace_read_only`；可写 worker 仍可写；缺失/损坏/忙碌错误原样保留（`workspace_unavailable`/`workspace_format_unsupported`，不归档） |
| `tests/workspace_test.cpp` | 修改（+3 用例） | 只读目录 worker：读取允许、写拒绝 `workspace_read_only`、目录树/DB/文档字节不变、无 `-wal/-shm`、无归档；可写 worker 仍可写；缺失/损坏/缺失 documents/被占用工作区保留错误且不创建/归档文件 |

- 提交 `f79c07c`；未新增/修改任何原生 op、C ABI 函数或 schema；`list_documents`、`list_folders`、`extract_asset`、`list_settings` 与阅读只读 op 继续按既有只读白名单工作。
- 原生测试最终：**GTest 86/86、8 套件**（Workspace 21、DocumentStore 7、AssetStore 6、BookImport 11、BookExport 11、MupdfImport 3、MupdfExport 7、BookReader 20）；CTest wrapper **1/1**。无新增原生套件。

### 1.2 Dart 基础层（模型/几何/仓库/控制器/缓存；提交 `409d2f2`）

- **形状工具**（`ink_geometry.dart`、`editor_controller.dart`）：
  - `ShapeKind { line, arrow, rectangle, ellipse }`；`shapePolyline(kind, start, end, {minimumExtent = 2.0, arrowHeadLength = 12.0, ellipseSegments = 64})`：拒绝非有限/负参数；宽高均小于 `minimumExtent` 返回 `null`；线段 2 点；箭头 retraced 折线（5 点，箭翼 28°，头长 clamp `max(arrowHeadLength, 0.22*distance)..0.45*distance`）；矩形闭合 5 点；椭圆闭合采样（`ellipseSegments+1` 点，要求 ≥3）；零宽/零高保持有限退化。
  - `EditorTool.shape`；`EditorController.shapeKind`/`setShapeKind`/`addShape`；成功时创建单个普通 `StrokeElement`（`color=penColor`、`width=penWidth`、`opacity=1`、`highlighter=false`、每点 `pressure=1.0`，一次 `_applyPageChange(label:'shape')`）；即使荧光笔工具激活也使用笔颜色/宽度；只读/无页/层隐藏或锁定拒绝（只读沿用 `workspace_read_only` 通知）；退化拖拽返回 false 且不产生历史/批次；支持 book 源页批注、撤销/重做、保存与 PNG/PDF 导出；无新元素 kind。
- **文本/正文样式**（`editor_controller.dart`、`text_style_dialog.dart`）：
  - `updateTextElementStyle(id, {fontSize, lineHeight, color, align, opacity})` 与 `updateBodyStyle({...})`。控制器归一化：非有限值忽略（不更新）；`fontSize` clamp `4..200`（UI 滑杆 `8..72`）、`lineHeight` `1..3`、`opacity` `0..1`；保留 `markdown`；文本几何损坏时修复（有限、最小 `40×24`、页边界内；无限画布使用 `kInfiniteCanvasBounds`），现有合法几何保持不变；锁/隐藏层拒绝文本样式并通知；单次历史（label `text`/`body`）；无变化返回 false。
  - `updateBodyStyle` 在只读时 `workspace_read_only`；对 infinite 或 book 源页返回 `body_no_book_source` 通知且不写；无 body 返回 false；book 笔记页可改；保留正文 Markdown 与几何。
  - UI：`TextStyleSpec`/`showTextStyleDialog`（滚动 `AlertDialog`、宽/横屏/200% 适配、预览与 `pageTextOverflowHint` 溢出提示、字号 8..72/行高 1..3/透明度 0..1 百分比滑杆（20 档，0% 可往返）、色板 `text-style-color-<hex>`、对齐 `text-style-align-*`、Cancel/Apply `text-style-apply`、`text-style-dialog`）；`SelectionBar` 仅单选 `TextElement` 显示 `selection-text-style`；Insert 菜单 `insert-body-style` 在 `!readOnly && !infinite && !book source && body != null` 时启用并传入 `title: l10n.bodyTextStyle`；应用前复核对话框 await 后 context/controller/页面/元素/body 仍有效且非只读。
- **多选/全选/对齐/分布/层级**：
  - `SelectionAlign { left, centerHorizontal, right, top, centerVertical, bottom }`（`models.dart` 导出）。
  - `additiveSelection`/`setAdditiveSelection` 仅 UI 状态（不写文档/历史；初始化/离开选择工具重置）；`selectAt(point, {additive})` additive 点选切换成员、未命中保留原集合；`selectByPolygon(polygon, rectangle, {additive})` additive 为并集（永不移除已有选中，空白保留）；`selectAll()` 选择当前页可见未锁定元素，只读允许；非 additive 保持原行为；画布 additive 点击使用 pointer-down 点避免抖动误判。
  - `alignSelection`（≥2，按 `visualBounds` 联合边界 6 向对齐，单次历史）；`distributeSelection(horizontal:)`（≥3，按左/上排序、保持两端、等间隙/含重叠负间隙，单次历史）；`bringSelectionToFront`/`sendSelectionToBack`（仅在所属可见未锁定图层内重排，保留相对顺序，仅 `elementOrder` 变化，单次历史）；写操作走 `_requireWritable`，保留选中元素；**不改变 `diffPage` 对元素索引变化 upsert 的既有契约**，不污染 `pageOrder`/`layerOrder`；book 源页批注也可 z-order。
  - UI：`selection-additive`、`select-all`、`selection-arrange` 菜单（key `selection-arrange-<value>`）：对齐 6 项（count≥2）、分布 H/V（count≥3）、置顶/置底（count≥1）；禁用项仍显示；`selectedCount` 在滚动区域避免 360/200% 溢出；保留既有唯一 tooltip/语义。
- **页面背景**：`PageSummary.copyWith(background:)`；`_updateSummaryForPage` 同步 `background`；`canChangePageBackground`（`!disposed && !readOnly && page != null && !isBookSourcePage`）；`setPageBackground` 同值/无页 false；book 源页通知 `book_source_immutable` 且不写；paged/infinite/book 笔记页经 `_applyPageChange(label:'page_background')` 更新页模型与摘要，支持撤销/重做/保存/导出。
- **即时手感（异步提取 + 精确缩略图失效）**：
  - `MeowoRepository.extractAssetAsync` 经 `_worker('extract_asset', ...)` 复用现有只读 op（**不加入 `_workerWriteOps`**，只读工作区允许）；同步 `extractAsset` 保留在主线程；错误码/消息原样传播；`listDocumentsAsync`/`listFoldersAsync` 同理复用只读 op 并做严格响应解析（`_parseResponse`：`items` 非列表/条目非对象 -> `bad_core`），同步 `listDocuments`/`listFolders` 保留。
  - `AssetImageCache._runLoad` 在并发 limiter 槽内使用 `await repository.extractAssetAsync`；await 前后保持 disposed/stale 检查、失败缓存仅对非 stale/非 disposed、pin/lease、retired grace、dispose 立即完成 pending future 并等待 limiter idle 后清理缓存目录；stale 失败不污染重试。
  - `EditorController.openAsset`/`openAttachment` 异步提取到唯一临时目录 `meowo-open/<docId>/<uuid>/<safeName>`（非法文件名替换、空/`.`/`..` 回退 `asset`；提取前/后检查 disposed；只读允许；错误传播）；无同名覆盖/外部 viewer 读取竞态；`AttachmentsSheet` 保留/调用 busy 守卫；当前尚无自动清理策略。
  - 缩略图：页面编辑/实时手势提交/撤销重做仅 `invalidatePage(after.id)`；结构增删/复制/撤销仅失效新增/删除页 ID（`invalidateKeys`）；重排像素不变不失效；仅 dispose `clear()`；依赖 `PageThumbnailCache` per-key generation/epoch 使在途陈旧结果返回 null 不缓存。
- **异步资料库目录**：
  - `MeowoRepository.listDocumentsAsync`/`listFoldersAsync` 通过只读 worker 执行既有 `list_documents`/`list_folders`（不在 `_workerWriteOps`，只读工作区允许）；同步 API 不变。
  - `WorkspaceController.refresh` 使用 `_catalogGeneration` latest-wins + `dispose` 失效；并行拉取文档与文件夹并在当前 generation 完成时原子应用；加载时置 `loading=true`；已有文档/文件夹在 loading 期间保留（不闪空）；错误保留旧条目并设 `error`，后续刷新可恢复；文档结果与打开 tab 的较新元数据合并（`_mergeOpenDocumentMeta`）；`setFolder` 同值 no-op；只读工作区仍可加载。
- **其他**：`save_batch.dart` 的 JSON 相等比较对非有限/不可编码值保守回退 false（不改 `diffPage` 索引 upsert 契约）；测试 `test_helpers.dart` 提供 `SyncCatalogRepository` 让 widget 测试同步执行目录读取（避免 FakeAsync 与 `Isolate.run` 卡顿；生产仍走异步 worker）。

### 1.3 UI/本地化与收尾审查修复

- 形状工具按钮 `toolShape`（只读禁用），激活时显示 `shape-kind-menu`（4 种 kind，选中态）、笔颜色按钮（复用调色板/`penColor`）与宽度按钮（`strokeWidth`，`X pt`），隐藏压力曲线；画布拖动实时预览（live overlay），抬起调用 `addShape`，右键/额外触点/pinch/切工具/取消清空预览，过小拖拽取消；形状预览在手势发起页变化时按 `PageModel` identity 取消（`_shapePage` 在 build/move/up 复核），最小拖拽长度缩放自适应为 `max(2.0, 4.0/max(scale,0.001))`，高缩放下不会因微小抖动误成像；不改既有 freehand/高亮/橡皮/选择手势；形状不进入静态 Picture/导出以外的 live 状态。
- 多选/选择栏/排列菜单、文本样式对话框与正文样式入口、页面背景对话框与入口（底部 More 菜单 `page-more-background`、无限画布 `page-background-button`、页面导航瓦片菜单 `background`）如 §1.2；页面背景/样式应用前同样复核 await 后页面/页身份/可写条件；页面导航瓦片背景修改后刷新对应缩略图。
- UI 收尾审查修复全部落地并测试：透明度 0..1（20 档百分比、0% 往返）、正文样式对话框标题 `bodyTextStyle`、文本/正文/背景对话框 await 后复核 mounted/controller 未销毁/非只读/页面与元素或 body 身份/可写条件、形状缩放自适应最小长度与切页按页身份取消、additive 点击 pointer-down 点；新增按钮/菜单/对话框带 Tooltip + Semantics（label/enabled/selected/toggled）与 44dp 触控目标、禁用不隐藏、360×800@200% 与横屏回归；不增加 Reader chrome 图标、只读 LayersPanel 无菜单。
- 新增 en/zh ARB 键（两文件键与消息参数一致，生成 `l10n/generated/` 仅由 `flutter gen-l10n` 产生）：
  `toolShape, shapeKind, shapeLine, shapeArrow, shapeRectangle, shapeEllipse, textStyle, bodyTextStyle, fontSize, lineHeight, textColor, textOpacity, textAlignLeft, textAlignCenter, textAlignRight, additiveSelection, arrangeSelection, alignLeft, alignHorizontalCenter, alignRight, alignTop, alignVerticalCenter, alignBottom, distributeHorizontally, distributeVertically, bringToFront, sendToBack, pageBackground`。
  实际键名与计划建议的差异（无 `textStyleTitle`，中心键名为 `alignHorizontalCenter`/`alignVerticalCenter`，分布键名为 `distributeHorizontally`/`distributeVertically`）已在测试断言；`bodyTextStyle` 用作正文样式对话框标题。

### 1.4 测试（最终）

- 原生新增 3 个 workspace 用例，GTest 共 **86/86、8 套件**，CTest wrapper **1/1**。
- Dart 新增 `apps/meowo/test/study_geometry_test.dart`（`shapePolyline` 4 类、退化/非有限/参数拒绝）、`study_controller_test.dart`（形状持久化/源页/只读/高亮颜色；文本与正文样式 clamp/几何修复/无限画布/撤销/守卫；additive/全选/对齐/分布/z-order/只读；背景；缩略图选择性失效；`openAsset` 唯一路径/async/错误/只读/dispose）、`study_ui_test.dart`（形状工具栏/画布预览与取消/缩放自适应最小长度/切页身份取消/只读/360@200%/44dp 语义；多选/全选/套索并集/pointer-down 抖动/排列菜单/只读；文本/正文样式（含透明度 0..1、0% 往返、正文标题）与背景；对话框滚动/语义/溢出/await 后页面变化拒写；页面瓦片缩略图刷新；中英 smoke；reader chrome 回归；ARB 键断言）。
- 扩展：`core_integration_test.dart`（`extractAssetAsync` 成功/缺失/目录/符号链接错误与只读第二实例允许提取）、`models_test.dart`（`PageSummary.background`/`copyWith`、非有限 `diffPage` 保守处理）、`performance_foundation_test.dart`（`AssetImageCache` 异步提取进入 limiter、stale/disposed、失败不污染、等待提取后清理目录）、`workspace_library_test.dart`（异步目录与同步结果一致、参数透传、latest-wins/陈旧成功与错误丢弃、错误保留与恢复、加载保留旧文档、只读工作区异步目录）、`library_ui_progress_test.dart`（空加载 spinner、刷新保留旧卡片、`SyncCatalogRepository`）、`reader_controller_test.dart`/`test_helpers.dart`（fake repo 覆盖新方法、测试辅助同步目录）。
- 最终 Flutter **278/278 All tests passed（23 个测试文件）**（历史 Alpha.11：218/218、实际 20 文件；旧 21 文件记录为历史误差）。历史 Alpha.11 测试/模拟器记录见 `testing.md` 历史章节。

---

## 2. 最终验证与产物（2026-12-20，Linux x64 本机，已实测）

### 2.1 自动门禁：`scripts/verify.sh --bench` **exit 0**

- Android bridge 静态校验（`python3 scripts/check_android_bridge.py`）与脚本 `bash -n` 通过。
- C++ Debug 构建成功；CTest wrapper **1/1**；直接 GTest **86/86 tests、8 suites**（Workspace 21、DocumentStore 7、AssetStore 6、BookImport 11、BookExport 11、MupdfImport 3、MupdfExport 7、BookReader 20）。
- `flutter gen-l10n` 成功；`flutter analyze` **No issues found**；Flutter **278/278 All tests passed（23 个测试文件）**。

### 2.2 Release 基准（`scripts/verify.sh --bench` / `scripts/bench.sh`，Release，Linux x64）

| 指标 | 结果 |
|---|---:|
| `add_64mib_asset_ms` | 131.469532 ms |
| `create_500_pages_ms` | 21.229504 ms |
| `extract_64mib_asset_ms` | 26.465166 ms |
| `load_20k_strokes_ms` | 179.040113 ms |
| `load_empty_page_in_500_doc_ms` | 0.271363 ms |
| `open_500_page_doc_ms` | 2.806433 ms |
| `save_20k_strokes_ms` | 498.5224 ms |
| `save_single_element_avg_ms` | 5.96517038 ms |
| `rss_after_500_pages_mib` | 12.01171875 MiB |
| `rss_after_20k_strokes_mib` / `peak_rss_mib` | 144.5546875 MiB（含测试 JSON 夹具） |

### 2.3 Release 压力：`scripts/stress_large_pdf.sh` **exit 0**

| 指标 | 120 MiB 矢量 PDF | 329 MiB PDF |
|---|---:|---:|
| `source_bytes` | 125,830,077 | 344,982,461 |
| `import_ms` | 432.669085 | 1,102.388142 |
| `render_svg_ms` | 229.51688 | 0 |
| `get_page_ms` | 0.342246 | 0.240273 |
| `export_ms` | 221.438897 | 7.5389 |
| `exported_pages` | 2 | 2 |
| `pages` | 2 | 2 |
| `vector` | `svg` | `raster` |
| `vector_pages` | 2 | 0 |
| `vector_fallback_reason` | — | `large_source_raster` |
| `vector_page_available` | true | false |
| `fallback_pages` | 0 | 2 |
| `svg_bytes` | 7,895 | 0 |
| `output_bytes` | 3,754 | 12,697 |
| `peak_rss_mib`（`rss_after_import`/`rss_after_svg` 同） | 14.1796875 | 14.296875 |

### 2.4 发布产物（`dist/`，本地构建；未 push/未发布）

- 版本 `1.0.0-alpha.12+12`，core `1.0.0-alpha.12`；旧 Alpha.11 tar/apk 已移除；`dist/SHA256SUMS` 已更新且 `sha256sum -c` 通过；`dist/README.md` 已重写为 Alpha.12。
- **Linux**：`dist/meowo-1.0.0-alpha.12-linux-x64.tar.gz`，**41,932,542 B**，SHA256 **`e57f6a360d91812a811831e79217071fcf90f20d1073e57aeb953e16e8e75303`**；顶层 `meowo-1.0.0-alpha.12-linux-x64/bundle/meowo`；`scripts/build_linux_app.sh` 成功；解压 bundle 8 秒冒烟 `timeout 8s bundle/meowo` 退出 124（正常超时）无崩溃，仅 Impeller OpenGLESSDF 后端提示与无害 GTK 光标主题消息；**非完整人工交互验收**。
- **Android**：`dist/meowo-1.0.0-alpha.12-android-arm64.apk`，**32,342,950 B**，SHA256 **`91b71264c9be102b4cdf055e3da271fc0aef7436a18d8d0dd4a34144cc3883b3`**；包名 `app.meowo`，versionCode 12 / versionName 1.0.0-alpha.12，minSdk 31 / targetSdk 36 / compileSdk 36，仅 `arm64-v8a`；`libapp.so` 8,061,832 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,650,072 B（区别于 Alpha.11 的 11,649,320 B）；Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`；`scripts/build_android_apk.sh --verify-only` 通过（**仅静态校验；未安装运行；debug 签名内部测试，不能用于商店**）。
- **未验证范围**：真实 Android arm64 设备未验证（无设备）；Alpha.12 未在模拟器运行；`dist/` arm64 APK 仅构建+静态校验，未安装运行；Linux 仅 8 秒冒烟；Alpha.11 x86_64 审计模拟器 E2E 仅历史（`testing.md` §5.4），不覆盖 Alpha.12。

---

## 3. 与冻结计划的偏差/补充与最终实现说明

1. **ARB 键名与建议不同**：采用实际键 `alignHorizontalCenter`/`alignVerticalCenter`/`distributeHorizontally`/`distributeVertically`；未添加 `textStyleTitle`（对话框默认 `textStyle`，正文样式标题 `bodyTextStyle`）。en/zh 键与消息参数一致，`flutter gen-l10n` 生成文件由工具产生。
2. **原生 worker 只读回退提前落地**：计划 Phase 2 backlog 的“只读目录/挂载下 `take_lock=false` 严格只读回退”已在 Alpha.12 实现并加 3 个 workspace GTest 用例；残余边界：只读目录/文件且存在 `-wal/-shm` 旁文件时沿用 `open_readonly`（无旁文件才尝试 immutable），极端组合仍可能报 `workspace_unavailable`，保证不静默丢 WAL 帧，不创建/修改/清理 sidecar。可写 worker 路径不变。
3. **异步资料库目录刷新提前落地**：计划 Phase 2 backlog 的 `listDocumentsAsync`/`listFoldersAsync` 与 `WorkspaceController` latest-wins/旧结果保留已实现；widget 测试通过 `SyncCatalogRepository` 注入同步目录读取避免 FakeAsync/Isolate 卡顿，生产路径仍为 worker。最终计数见 §2.1。
4. **形状几何细节**：`shapePolyline` 对非有限/负参数返回 null，宽高均小于 minimumExtent 才拒绝（单轴非零有效），箭头 5 点 retraced、头长 clamp `[max(arrowHeadLength, 0.22*d), 0.45*d]`，矩形/椭圆闭合（首尾同点），零宽/零高保持有限；`addShape` 样式固定 `opacity=1`/`highlighter=false`/压力 1.0，使用笔颜色/笔宽（即使荧光笔工具激活）。形状仍是无填充、无端点/手柄/顶点编辑的普通折线 StrokeElement。
5. **UI 收尾审查修复已落地**：`text_style_dialog.dart` 透明度 `0..1`（20 档、百分比语义，0% 可往返）；正文样式对话框传入 `title: l10n.bodyTextStyle`；`CanvasView` 形状最小拖拽长度按缩放计算 `max(2.0, 4.0 / max(scale, 0.001))`，形状手势绑定发起页 `PageModel` identity 并在 build/move/up 复核切页取消；`_openTextStyle`/`_openBodyStyle`/`_pickPageBackground`/PagePicker `background` 在 await 后复核 mounted/controller 未销毁/非只读/页面与元素或 body 身份/可写条件；additive 点击使用 pointer-down 点避免抖动误判；`study_ui_test.dart` 新增对应回归（缩放最小长度、切页取消、对话框页面变化拒写、页面瓦片缩略图刷新、44dp 目标等）。
6. **测试辅助**：`SyncCatalogRepository` 已落在 `test_helpers.dart`，`library_ui_progress_test.dart` 用 `_SyncCatalogRepository`/`_UiCatalogRepository`；生产代码未加同步回退。
7. **`meowo-open` 唯一临时目录**：`openAsset`/`openAttachment` 每次打开创建新 UUID 子目录避免同名覆盖；尚无自动清理策略（Phase 2 backlog），系统临时目录可能累积旧副本。
8. **未改变既有语义**：schema v2、原生 op/C ABI、`diffPage` 索引 upsert 契约、只读白名单、原子发布/流式 I/O、`reading.*`/`bookmarks.*` 仅 workspace settings（不在 `.meowo` 快照）、旧工作区自动归档不迁移均保持不变。

---

## 4. 已知限制（Alpha.12）

- **验证范围**：真实 Android 设备未验证（无设备）；Alpha.12 未在模拟器运行；`dist/` arm64 APK 仅构建 + 静态校验，未安装运行；Linux 仅 8 秒冒烟，未做完整交互验收；不 push、不发布；APK 仅 debug 签名内部测试，不能用于商店。
- **阅读工作台**：结构化目录/实时文本层/选择/书内搜索/链接仅未加密矢量 PDF 且源 ≤128 MiB（`vector=="svg"`、`book_source` 0<size≤128 MiB）；EPUB/加密（含 owner-only）/超大 PDF 走 PNG 并显示不可用 `reason`/`vector_unavailable`（不尝试密码）；**无 OCR**；无扫描/图片页文本层；不搜索批注/注释/表单；不跨页匹配；外部链接仅显示/复制不自动打开；Page Text 仅显示导入存储的 `text_content`（可能为空，非 OCR/实时文本层）。`reading.*`/`bookmarks.*` 仅存 workspace settings，不在 `.meowo` 快照，只读不写，purge best-effort 清理，trash/restore 保留。
- **形状/样式/背景范围**：形状是普通 `StrokeElement` 折线，**无填充、无端点/手柄/顶点编辑、无独立箭头/线端样式、虚线或阴影（箭头靠 retraced 折线）**；画布最小拖拽长度随缩放自适应（`max(2.0, 4.0/scale)`）且切页按页面身份取消预览/手势；文本/正文样式更新既有字段，控制器字号 clamp `4..200`、UI 滑杆 `8..72`，行高 `1..3`、透明度控制器与 UI 均 `0..1`（UI 20 档百分比语义）；正文样式不支持 book 源页与 infinite（`body_no_book_source`）；book 源页背景不可改（`book_source_immutable`），仅笔记页可改。
- **多选/排列**：additive 套索为并集（不会切掉已选），点选才切换成员；对齐需 ≥2 个可见未锁层选中元素，分布需 ≥3；z-order 仅在所属图层内重排（不跨层移动），保持相对顺序；不支持跨页多选/编组；只读允许全选/选择/复制但写类排列操作被禁用并拒写。
- **异步/缓存边界**：`extractAssetAsync` 复用 `extract_asset` worker（只读工作区允许），同步 `extractAsset` API 仍保留在主线程；`openAsset` 唯一临时目录无自动清理策略；缩略图按页精确失效，仅 dispose 全清；原生 `asset_corrupt` 提取路径（校验 `sqlite3_blob_bytes == size`、保留已有目标、清理临时文件）在原生 `asset_store_test` 覆盖（正/负向：正常提取与损坏元数据拒绝并保留旧目标），Dart `extractAssetAsync` 集成错误用例覆盖缺失资产、目录/符号链接目标与只读提取，未单独在 Dart 构造损坏 BLOB；只读 worker 回退的只读文件/目录旁文件残余边界见 §3 第 2 条。
- **其他**：无 Windows 工程/Windows Ink；Markdown 预览为 `flutter_markdown` 基础渲染；高亮 source-over 仅 Alpha.10 模拟器历史复测，真机未复测；基础掌拒仅活动笔/鼠标忽略 touch；核心部分警告/回退原因仍为历史兼容字符串（已映射已知模式）；无覆盖率/fuzz/独立安全审计；未包含完整 AGPL-3.0 文本与最终依赖许可证包；未做完整 TalkBack/键盘审计；拖拽重排手势等真机验收项仍待真实设备。

---

## 5. 交接（详见 `HANDOFF.md`）

- 代码提交 `f79c07c`（core）、`409d2f2`（app）；docs/release 为随后分支 HEAD 本地提交；未 push、不发布。
- 后续可选工作（保持 schema v2）：真实 Android 设备按 `testing.md` §4 执行验收（未执行项保持未验证）；Phase 2 附件异步元数据/删除包装、`AttachmentsSheet` 生成/卸载守卫、`meowo-open` 临时目录清理策略；大资料库/搜索延迟基准；形状填充/端点/顶点编辑、选区编组/旋转/翻转；覆盖率/fuzz/独立安全审计、完整 AGPL 文本与最终许可证包。
- 未验证项不得标记通过；Alpha.11 历史报告/模拟器证据仅在历史章节保留；不新开会话/模拟器；不修改生成 l10n；`dist/` 已为 Alpha.12，旧 Alpha.11 二进制已移除（历史哈希保留在历史报告）。
