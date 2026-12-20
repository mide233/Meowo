# 界面与交互（UX）

## 1. 视觉语言

- Material 3；暖纸底（`#F7F3EA` / `#FFFCF5` 纸张）、墨黑（`#2B2A27`）、琥珀橙强调（`#B4692A`）；深色模式使用低亮度暖灰背景，纸张保持浅色。
- 圆角卡片（18 px）、柔和描边、轻阴影；页面画布带轻微投影；克制动效。
- 主题令牌与主调色板集中在 `lib/ui/theme.dart`（`AppColors`/`MeowoTheme`，含画笔/高亮调色板）；页面/附件/选择框/对话框等专用绘制颜色保留在各自 painter/组件中并引用主题 scheme。
- 错误反馈统一 `showErrorSnackBar`：`errorContainer` 背景 + `onErrorContainer` 前景文字（浅/深色均可读）；底部弹层（附件/页面总览）内的错误用 `showMessageDialog` 避免被弹层遮挡。

## 2. 资料库

### 宽屏（≥900 px）
- 左侧 252 px 导航栏：品牌 + 全部/收藏/回收站、文件夹树（最多三级，含新建/打开/重命名/子文件夹/删除菜单）、底部设置。
- 主区域：位置标题 + 文档数（单复数正确：`1 document`/`N documents`）、搜索框、排序菜单（最近修改/最近打开 `Recently opened`/创建/标题）、多选、新建菜单（书页笔记/无极画布）、导入菜单（PDF/EPUB/Markdown）。
- 卡片网格（自适应 1–4 列，基础 170 px 高，随系统文字缩放增大主高度）：类型渐变封面 + 收藏星标 + 菜单；标题、类型/页数（`1 page`/`N pages`）、日期；书籍卡片显示作者（非空）与有效阅读进度（`Page X of Y` + 进度条；读取 `reading.<docId>`，缺失/损坏/非法索引或非书文档不显示假进度；0-based `pageIndex` 展示时转 1-based 并 clamp）；长按/多选进入选择模式。返回资料库/刷新时先应用当前已知进度再后台对账，避免首帧闪烁。
- 回收站右上角“清空回收站”（确认数量按**全部回收站文档**统计，不受当前搜索词影响）；选择栏提供批量收藏/移动/移入回收站或恢复/永久删除。

### 窄屏（<900 px）
- 顶栏：Logo、应用名、文件夹位置按钮（底部弹层导航）、设置。
- 使用 `CustomScrollView` slivers 整体滚动（横屏/空状态/200% 字体也可完整滚动到内容）；搜索框 + 横向筛选 chips（全部/收藏/回收站/当前文件夹）+ 位置/数量/排序/多选/新建/导入。
- 单列卡片；底部弹层文件夹列表；其余流程与宽屏一致。

### 交互细节
- 新建书页：标题（200 字符 / 500 UTF-8 字节输入限制）、纸张（A4/A5/B5/Letter/Legal）、横向开关、背景（空白/横线/方格/点阵）；在文件夹内新建文档自动继承当前文件夹。
- 文件夹/重命名：文本输入对话框校验空值（内联错误）、UTF-8 字节限制（标题 500、文件夹名 200 字节）、聚焦全选；错误用消息对话框/SnackBar 本地化显示。
- 导入：系统文件选择（Android 走 SAF `openDocument`，MainActivity 后台 1 MiB 流式复制到 app 缓存，不整文件进内存）→ PDF/EPUB 先探测（>500 页确认、密码输入重试）→ 全屏进度遮罩（阶段 + 页进度）→ 完成后自动打开；取消/失败清理缓存副本并 SnackBar 本地化错误。
- 重命名/导出/移动/回收站在卡片菜单；所有破坏性操作确认；导出 `.meowo`/PDF 在桌面覆盖前确认，Android SAF 使用实际 `DISPLAY_NAME`（重名时显示 `name (1).pdf` 等 provider 返回文件名）。
- 只读模式（第二实例）：顶部横幅说明；隐藏新建/导入/多选/清空回收站；卡片菜单只保留打开/导出（回收站卡片隐藏菜单）；设置仍可查看/临时切换语言主题（不持久化）。
- Alpha.12 异步目录加载（Alpha.13 保留）：空资料库首次加载显示 spinner；已有卡片时刷新/搜索/筛选/切换文件夹/排序期间保留旧卡片（不闪空、不显示空载 spinner），最新请求胜出且旧请求结果/错误被丢弃；加载失败保留旧卡片并显示错误，后续成功刷新恢复；返回资料库首帧阅读进度仍在已知数据上同步（既有逻辑）。
- 旧工作区归档提示：启动后 SnackBar 显示归档路径。
- 错误 SnackBar 对比度与空状态文案遵循主题；搜索框在从编辑器返回资料库后保持同步。

## 3. 编辑器

### 整体布局
- 顶部标签栏（存在打开文档时）：资料库按钮 + 可滚动标签（类型图标、标题、关闭），活动标签自动 `ensureVisible`。关闭活动标签先 flush，失败阻止关闭；导入中禁用切换/关闭/资料库按钮。**当前活动标签处于阅读模式时隐藏整个标签栏**（`MeowoShell` 监听活动编辑器 `readerMode`），退出阅读模式/返回资料库后恢复。
- 编辑器顶栏（最小 54 px，随文字缩放）：返回资料库、标题（点击重命名，只读禁用）、保存状态（云图标/进度/错误重试）、撤销、重做、图层开关、更多/导出菜单（书籍另有阅读工具入口，见下）。
- 书籍打开后**默认进入阅读模式**（工具为 hand；可由底栏/菜单 `Annotate`/`Tools` 退出到编辑布局并切换笔或只读 hand）；非书籍文档保持原编辑布局。
- 只读横幅（`Flexible` 文本防溢出）；阅读模式顶栏标题旁显示只读锁图标。
- 主区域：画布；宽屏（≥1120 px）右侧 268 px 图层侧栏（可关闭）；选中元素时底部选择上下文条（最小 46 px，横向滚动）；底部工具栏。
- 画布背景：`surfaceContainerLowest`；页面居中 fit；无限画布带图案背景；旋转/resize 时保持视图中心并重新居中（短横屏自适应减小页边距）。
- 系统返回/关闭：`PopScope` 在编辑器打开或导入中拦截退出；活动 tab 存在时返回先 flush 并回资料库，flush 失败阻止返回；导出进度对话框禁止返回/误关闭。
- 200% 文字缩放/360 px：顶栏、选择栏、底栏、工具栏、对话框使用最小高度/`Flexible`/`Expanded`/横向滚动/单行省略避免溢出。

### 底部工具栏
- 第一行（页面/视图，最小 40 px，高度随文字缩放）：上一页、页码按钮（Tooltip“页面总览”，打开页面总览网格）、下一页、更多（插入页/复制当前页/删除当前页/适应页面）、缩放百分比（最小宽 46，文本省略）；宽屏（宽度≥520 且非紧凑）额外显示“适应页面”按钮与书籍源页提示；无限画布行：标签、回到原点、适应内容。
- 第二行（最小 58 px，横向滚动工具条）：
  - 工具：笔、荧光笔、橡皮、选择、**文本选择（`textSelect`，icon `text_fields`，与元素选择区分；只读可用）**、移动、**形状（Alpha.12，`toolShape`，只读禁用）**；只读时禁用绘制/擦除/形状工具（文本选择/选择/手型仍可用）。
  - 形状工具激活时在横向工具栏显示：形状类型菜单（key `shape-kind-menu`，tooltip `shapeKind`，选项 `shape-line/arrow/rectangle/ellipse` 对应 `shapeLine`/`shapeArrow`/`shapeRectangle`/`shapeEllipse`，当前项选中）、颜色按钮（复用笔调色板 + `penColor` tooltip/语义，显示当前笔色）、宽度按钮（`strokeWidth` tooltip，显示 `X pt`）；隐藏压力曲线按钮；默认笔/荧光笔仍只有唯一 `' pt'` 文本。360 px/200% 可横向滚动不溢出；只读隐藏/禁用形状子控件并显示禁用态。
  - 选择工具簇：矩形/自由套索切换；Alpha.12 新增 `selection-additive`（`additiveSelection`，`isSelected`/toggled 语义）与 `select-all`（`selectAll`，仅选择工具时显示；只读仍可用）按钮。
  - 选择栏：Alpha.12 单选 `TextElement` 时显示 `selection-text-style`（tooltip `textStyle`，只读禁用）；`selection-arrange` 菜单（tooltip `arrangeSelection`，横向滚动条内）含 6 个对齐项（`selection-arrange-alignLeft`/`alignHorizontalCenter`/`alignRight`/`alignTop`/`alignVerticalCenter`/`alignBottom`，选中数 ≥2 且非只读才可用）、2 个分布项（`distributeHorizontal`/`distributeVertical`，≥3 且非只读）、置顶/置底（`bringToFront`/`sendToBack`，≥1 且非只读）；禁用项仍显示并带禁用语义；`selectedCount` 位于可横向滚动区域，360 px/200% 不溢出；保留 `selection-edit`/copy/paste/delete/clearSelection 等既有唯一 tooltip/key。
  - 笔/荧光笔：当前颜色圆点（打开调色板对话框，带本地化色名与选中语义）、粗细（pt 按钮打开滑杆对话框）、压感曲线（曲线编辑器）。**Alpha.13 调色板/颜色对话框更新**：标题保持 `penColor`、`AlertDialog(scrollable: true)`，移除本地 `_colorName` 改用 `text_style_dialog.dart` 的 `localizedColorName`；内容按当前工具显示内置预设区（`brushPresets`）与条件最近颜色区（仅非空 `recentColors`）：笔工具显示 `penBrushPresets`（Fine/Standard/Bold，1.5/2.5/5.0 pt 墨色），荧光笔工具仅显示 `brushPresetHighlighter`（14 pt 高亮黄），形状工具仍显示笔预设（应用只更新笔槽位）；预设按钮 `ValueKey('brush-preset-<name>')`（`fine/standard/bold/highlighter`），色点 + 本地化名，Semantics 提供宽度 value（如 `1.5 pt`）而不新增可见 `pt` 文本（避免破坏唯一 `pt` 文本回归）；最近颜色区每色 `ValueKey('recent-color-<hex>')`，原调色板 `color-swatch-<hex>` key 不变；按钮/色块 48 px、`Wrap` 布局、360 px/200% 与横屏可滚动；选择后 await 前检查 mounted/disposed 再应用；只读可打开并查看颜色但变更不持久化（`setActiveColor` 仅 `!readOnly` 写设置）。
  - 橡皮：设置菜单（像素擦除/整笔擦除；仅当前图层/所有可见图层），使用 `CheckedPopupMenuItem` 勾选。
  - 选择：矩形选择/自由套索切换。
  - 插入菜单：文本框、图片、附件、页面正文（无极画布/书籍源页禁用正文）；Alpha.12 增加 `insert-body-style`（`bodyTextStyle`，仅非只读、非 infinite、非 book 源页且当前页有正文时启用），点击先打开文本样式对话框再 `updateBodyStyle`（保留 Markdown）；`selection-edit` 原 Markdown 编辑不变。
- 选择上下文条：已选数量、编辑（单文本/图片）、打开附件、复制、粘贴、删除、选择模式切换、清除选择；只读禁用编辑/粘贴/删除；Alpha.12 加文本样式与排列菜单（见上）。
- 图层侧栏/底部弹层：标题 + 新建图层（只读禁用）；列表自上而下（高层在前）：显隐（Tooltip 区分隐藏/显示）、锁定（锁定/解锁）、名称（点击选中）、菜单（重命名/上移/下移/删除；只读完全隐藏菜单）；活动层下方显示透明度滑杆（拖动结束提交一次，语义百分比）。页面总览：响应式 2–4 列缩略图网格（真 LRU 32 缩略图缓存，按 key 失效/epoch 作废在途结果），有书源页信息按钮弹对话框；页数使用单复数。
- 页面导航器（`PagePickerSheet`，Alpha.11 增强）：底部弹层打开当前页并滚动定位（`ValueKey(pageId)` 瓦片、打开后滚动到当前页）；顶部标题/关闭/书籍信息、页数、作者-标题行；输入页码跳转（仅数字、校验 1..总页数，内联本地化错误）；过滤 chips `All` / `Notes` / `Annotated` / `Bookmarked`（空过滤本地化）；瓦片显示缩略图/页码/笔记页标识/批注数/书签标记与语义标签（`pageTileSemantic` 显式 ARB 参数元数据 + `annotationCountText` 单复数）。拖拽重排：长按拖拽（仅 `canReorderPage` 为真时启用，只读禁用；书内仅笔记页可拖、源页不可移动，普通 paged 可重排所有页），`DragTarget` 落到瓦片/末尾落点（`page-drop-end`）并带边缘自动滚动；调用 `reorderPage`，失败显示本地化错误。每页菜单/操作含插入笔记页、复制（源页禁止）、删除（页面导航器内删除先弹确认对话框，确认按钮 key `page-delete-confirm`；执行前重新校验页身份/索引/导航/保存状态失败本地化错误）、切换书签/编辑标签。插入笔记页对话框：背景选择（`blank`/`ruled`/`grid`/`dotted`，chips key `insert-bg-<name>`，默认书籍 blank/普通页继承纸张背景）+ 位置 `After current` / `At end`（到末尾时先导航到最后一页再插入，`addPageAfterCurrent(background:)`）；插入/重排/删除失败显示错误。`book` 源页禁止复制/删除；500 页上限仅适用于非 `book` 文档（`paged`）；`book` 可继续插入笔记页。
- **Alpha.12 形状/样式/多选/背景交互（保留）**：
  - **形状工具**：选择形状类型后拖拽绘制直线/箭头/矩形/椭圆；拖动时在画布 live 预览折线（压力 1.0、非高亮、使用笔色/笔宽，即使之前激活的是荧光笔）；抬起提交一个普通 `StrokeElement`（保存/撤销/重做/PNG/PDF 导出与普通笔迹一致），不做填充/端点/手柄/顶点编辑。拖拽过小/非有限取消不写；右键/额外触点/pinch/切工具/取消/切页清空预览（切页按发起页 `PageModel` identity 复核，不向旧页提交；最小拖拽长度随缩放自适应为 `max(2.0, 4.0/scale)`）；形状工具激活时使用 `penColor`/`penWidth`（不随高亮颜色/宽度）；book 源页可批注形状；只读/锁定/隐藏层拒绝；无新元素 kind/schema。
  - **多选/全选/排列**：选择工具下开启 `selection-additive` 或按住 Shift/Ctrl/Meta 时，点击命中切换该元素成员（未命中保留已有选择），拖动套索/矩形为并集（只保留已有并加入命中，永不移除；空白套索保留，不启动移动/角柄缩放）；关闭 additive 保持原有点选/移动/缩放/套索行为。`select-all` 选择当前页所有可见未锁定图层元素（只读允许）。排列菜单：对齐 6 向按选中元素 `visualBounds` 联合边界（≥2）、水平/垂直等间隙分布（≥3，保持两端不变，重叠时为负间隙均匀分布）、置顶/置底仅在各自所属图层内重排并保持相对顺序（仅 `elementOrder` 变化，单次历史/撤销）；写操作只读禁用/控制器拒写并提示 `workspace_read_only`；保留选中元素。
  - **文本样式**：单选文本元素经 `selection-text-style` 打开 `text-style-dialog`（AlertDialog `scrollable`，360×800@200% 与横屏可滚动）：字号滑杆 8..72（`fontSize`，`X pt`，不 autofocus）、行高 1.0..3.0、透明度 0..1 百分比滑杆（`textOpacity`，20 档，0% 可往返）、色板圆形 48 px（`text-style-color-<hex>`，本地化色名/选中语义）、对齐按钮（`text-style-align-left/center/right`，tooltip `textAlignLeft/Center/Right`）、Markdown 预览与溢出提示 `pageTextOverflowHint`（key `text-style-overflow-hint`）、Cancel/Apply（`text-style-apply`）。Apply 前复核 mounted/未销毁/非只读/页面与元素身份，再调 `updateTextElementStyle`（控制器字号 clamp 4..200、行高 1..3、透明度 0..1，保留 Markdown，修复损坏几何），Cancel 不写；只读按钮禁用。
  - **正文样式**：Insert 菜单 `insert-body-style`（`bodyTextStyle`）打开同一对话框并传标题 `bodyTextStyle`，Apply 前复核页面/body 身份与可写条件，再调 `updateBodyStyle`；infinite/book 源页/无正文/只读禁用或拒绝（`body_no_book_source`），保留 Markdown/几何。
  - **页面背景**：paged/book 底部 More 菜单 `page-more-background`（`pageBackground`，仅非只读且非 book 源页启用）、infinite 页导航行 `page-background-button`（tooltip `pageBackground`，只读禁用）、页面导航器每页菜单 `background`（书内笔记页可用、源页禁用）；对话框 `page-background-dialog`（AlertDialog `scrollable`，4 个 `page-bg-blank/ruled/grid/dotted` ChoiceChip 复用 `bg*` 文案，Cancel/Apply `page-background-apply`）；Apply 前复核页面/可写状态再调 `setPageBackground`，同值不写；book 源页拒绝并提示 `book_source_immutable`；页面导航器内修改背景会刷新对应缩略图；不改变 `insert-bg-*` 既有插入笔记页背景行为。
  - **异步打开附件**：附件打开经 `openAsset`/`openAttachment` 异步提取到唯一 `meowo-open/<docId>/<uuid>/<safeName>` 后交给系统；繁忙守卫与销毁防护保留，只读可用；失败本地化。Alpha.13 附件面板进一步异步化与并发守卫见下。
- **Alpha.13 异步附件面板（`AttachmentsSheet`）**：
  - 状态：`_assets`/`_error`/`_busy`/`_loading`/`_reloadGeneration`/`_openingIds`；mounted、controller 身份、docId 与 generation 在 await 后复核，dispose 递增 generation 丢弃陈旧结果。
  - 加载：`_reload` 非只读且可写时先 `controller.flush()`，失败（`save_failed`）显示本地化错误并阻止读取可能过期的元数据；flush 成功后调用 `listAssetsAsync`（只读仓库允许，worker 执行）并更新；加载中、错误、重试期间保留旧附件行（不闪空）；错误可重试。
  - 添加：`attachment-add`（只读禁用、busy 禁用）校验 busy/readOnly/controller disposed，flush/保存失败保护，`onAdd` 后重新加载；卸载（unmounted）时安全复位，不 `setState` 到已销毁树。
  - 删除：每行 `attachment-delete-<id>`（被引用/只读/busy/正在打开时禁用并带 Tooltip 说明）；点击弹确认对话框；确认后复核当前资产仍存在且未被引用、可写、busy/opening 状态；先 `controller.flush()`（失败中止并提示），成功后 `deleteAssetAsync`（`delete_asset` 加入 `_workerWriteOps`，只读仓库前置 `workspace_read_only`，原生仍做事务引用检查）；成功后立即从本地列表移除并 reload；失败保留行并本地化展示原生竞态错误（`asset_in_use`/`asset_protected`/`asset_not_found`/`workspace_read_only` 等）；仅 mounted 复位 busy。
  - 打开：每资产 `_openingIds` 集合防重复点击/busy 守卫，打开中显示 16 px 进度/禁用重复操作；错误仅在 mounted 时通过既有错误反馈本地化展示，可恢复。
  - key：行 `attachment-<id>`、添加 `attachment-add`、删除 `attachment-delete-<id>`；保留既有的加载/空/错误重试 UI 与本地化文案（未新增 ARB 键）。只读工作区不允许添加/删除，打开仍可用；`meowo-open` 临时目录自动清理仍延后。
- **阅读模式布局与手势（书籍默认；Alpha.14 可选连续滚动布局，默认仍分页）**：
  - 全屏画布 + 轻量 overlay：顶部 `reader-top-bar`（back、标题+只读锁、搜索、目录、当前页书签 toggle（只读禁用）、更多菜单：Page Text/Overview/Bookmarks/Select text/Hand/Annotate|Tools；**Alpha.14 书籍额外含 `reader-layout-toggle`：当前分页显示 `Continuous scroll`/连续滚动，当前连续滚动显示 `Paged view`/分页阅读，只读可切换查看但不持久化设置**）；底部 `reader-bottom-bar`（上一页、`Page X of Y` + 进度条（点击打开页面导航）、下一页、Annotate|Tools）；中央点击切换 chrome 显隐；隐藏 chrome 以 `ExcludeFocus` + `IgnorePointer` + `ExcludeSemantics` + 透明度 0 实现（退出键盘遍历、不能误触/被辅助技术读取）；底栏上方在有文本选择时显示 `text-selection-bar`。切换 tab/控制器时缩放重置（不泄漏到另一文档）；分页平移/缩放 clamp 页面不离开视口。
  - 分页书页/正文 Markdown 预览由 Alpha.14 共享富 Markdown 绘制渲染（见 §4 对话框），复用画布静态 Picture/缩略图/PNG/PDF 叠加层同一绘制路径。
  - 手型点击当前页链接区域：内部链接跳到对应 0-based 源页（经非笔记页映射）；外部链接不自动打开，弹安全对话框显示 URL（可选中）与 Copy（无 `url_launcher` 依赖）；仅 fit 缩放时点击左右边缘区域翻页（左右各约 18% 宽、clamp 64–120 px），中间点击切换 chrome；链接命中优先于边缘翻页且仅 `readerMode && book` 的可见区域生效；缩放状态下手型点击仍可切换 chrome/激活链接。
  - 缩放/滚动/翻页：双指 pinch 缩放平移；`Ctrl/Cmd+滚轮` 以指针为中心缩放；普通滚轮/触控板在 fit 页累计 24 px 且 280 ms 节流翻页，在已缩放/无限画布中平移；阅读模式跨页保留缩放（分页 1–8×）；编辑模式保留原拖动/惯性翻页与 fit 逻辑。
  - 键盘/快捷键：分页模式下 `PageUp`/`PageDown` 翻页（非 infinite）；阅读模式 `Space`/`Shift+Space` 翻页（Space 仅在画布获得焦点时生效）；导航键忽略按住重复且不覆盖已聚焦按钮；`+`/`=`/`-`/`0` 缩放/适应；书籍 `T` 文本选择工具、`H` 手型工具、`Ctrl/Cmd+F` 打开书内搜索；`Ctrl/Cmd+C` 文本选择优先复制文本，否则元素复制；`Esc` 清文本选择 / 清元素选择 / 清书内搜索 / 显示隐藏 chrome；系统返回/`handleBack` 按相同顺序消费（清文本选择→清书内搜索→显示 chrome→退出编辑器，退出前 flush）。
  - **Alpha.14 连续滚动布局交互**：仅书籍、仅阅读模式；默认 `paged` 不变。更多菜单 `reader-layout-toggle` 切到滚动前先 `flush()` 成功且无未保存变更，否则保持分页并显示既有保存失败提示；切回分页/Annotate/Select text/T/返回/目录/搜索/书签/Page Text/页面导航/前后翻/内部链接/切 tab 等页面相关操作前提交当前锚点（未缓存模型时等待异步锚点提交；失败且 `SaveStatus.failed` 阻止/提示，不谎称成功）。滚动呈现按宽度适配（内容最大宽 920 px、两侧 16 px、页间隙 20 px、顶部/底部 chrome 预留约 80 px），懒加载仅构建视口附近页 tiles；每页 `RepaintBoundary` + 静态 Picture 缓存，PNG 先显示、SVG 就绪后升级；加载失败显示错误占位与显式 Retry（不自动无限重试）。正常触摸拖拽、鼠标滚轮/触控板、滚动条滚动；**禁用**边缘点击翻页、横向滑动翻页、滚轮翻页、捏合/双击/滚轮缩放（`±/0` 被忽略）；空白点击切换 chrome，内部链接在原滚动视图跳目标（不切换分页），外部链接沿用安全复制弹窗；搜索高亮/当前命中/链接命中仅 live overlay 绘制（空 `quads` 回退匹配安全无高亮，仍可页面级跳转并显示既有 `searchTextOnlyNotice` 提示）。当前页由视口上方 25% 阅读线决定（短/宽页底部边界固定最后页，显式导航目标保持到用户真实滚动）；滚动停止/锚点去抖 120 ms 轻量同步（不产生文档保存 batch、不每次滚动 `flush()`，仅 best-effort 写 `reading.<docId>`），窗口变化去抖 60 ms 上报控制器更新有界资源窗口；系统返回若锚点未缓存会等待提交后再离开；文档页表变更（插入/删除笔记页）后重建布局并保持有效锚点。`Select Text` 菜单或按 `T` 先提交锚点并切回分页当前页再启用既有文本选择；按 `H` 在滚动中无额外缩放作用；`Annotate` 提交当前页并退出阅读模式到普通编辑器对应页。键盘方向键上下滚动（每次 ±120 px）、左右忽略，`PageUp`/`PageDown`/`Space`/`Shift+Space` 走既有翻页（先提交锚点），`Ctrl+F`/`Esc` 保持；滚动中 `Ctrl/Cmd+Z/Y/V/Delete/Backspace` 等编辑快捷键被禁用不修改文档；隐藏 chrome 仍从焦点/语义/指针排除；只读工作区可完整浏览/滚动/跳转/搜索（含已存文本回退）/链接/目录/Page Text，但不写 `reader.layout`/`reading.*`（布局仍可在会话内查看/切换，不持久化）。**延后**：滚动内缩放/平移/双击/捏合、横屏双页/spread、滚动内文本选择、连续标注/绘制/编辑、页内搜索命中精确滚动、分页/无限画布滚动、按文档独立布局/跨标签实时同步/自定义主题/重量级离屏预录；滚动流畅度/PSS 未在真机/模拟器测量。
  - 保存反馈：阅读模式/连续滚动保存失败显示状态 chip/SnackBar/重试；导航失败不假装成功，不丢数据；`reader.layout` 写入失败/只读被吞掉不影响当前阅读布局或文档保存；进入滚动失败阻止并保留分页；切回分页/`Annotate`/返回时未缓存锚点提交失败且保存失败会阻止离开并提示。
- **文本选择工具**：
  - 字符 quad 命中（最近字符，容差约 `max(6, fontSize*0.8)`），支持点按单词、拖动跨行、反向拖动；反向与点词选择的手柄拖动方向已修正；live overlay 绘制选择 quads、选中态和两端手柄；`text-selection-bar`（key 独立于元素 `selection-bar`，显示压缩预览、Copy、Clear）。
  - Copy/Ctrl+C 写入剪贴板并本地化提示（Copied/Copy failed）；`selectedText` 按行 `\n` 拼接；只读允许；不修改页面模型、不进入历史/自动保存/导出；切工具/翻页/退出阅读模式/dispose 清除。
- **阅读工具 sheets**：
  - **书内搜索（`BookSearchSheet`）**：全高底表，`book-search-field` autofocus，输入 250 ms debounce、Enter 立即搜索、取消/清空按钮；加载中/错误重试/空结果提示/不可用状态（展示 reason 本地化并明确“无文本层/图片页，不支持 OCR”）/结果按源页分组（当前页码+源页/笔记页标签、snippet 高亮查询、truncated 提示“Showing the first 200 matches”）；上一/下一匹配与点击结果导航并关闭底表，当前匹配高亮由 live overlay 绘制（不进入模型/导出）；导航失败显示保存/通用错误。**Alpha.13**：移除非矢量书籍的早期 `readerInfo.available` 搜索门（输入框对非矢量书可搜索；目录面板仍仅矢量可用），`vector_unavailable` 继续走既有不可用/无 OCR 说明（消息 `Book has no stored searchable text` 本地化/展示）；当结果为 `BookSearchMode.storedText`（`textOnly`）时在结果区显示内联提示 key `book-search-text-only-notice`（文案 `searchTextOnlyNotice`：en `Matches use saved page text. Highlights are not available for this book.` / zh `匹配来自已保存的页面文本，此书不支持页内高亮。`），并在匹配导航（上一/下一/点击/跳转成功）时用阅读器 SnackBar 展示同一提示；回退匹配 `quads: []` 不绘制页内高亮、不崩溃，仍保持匹配计数/分组/源→文档页映射/活跃索引/上一/下一与保存失败阻止导航逻辑；矢量搜索仍显示高亮且无此提示；目录/链接/实时文本层仍仅矢量可用。
  - **目录/大纲（`OutlineSheet`）**：打开时懒加载 reader info；加载中/错误+重试/不可用（显示 reason 说明）/空目录态；嵌套可展开（chevron）、当前源页高亮、可显示文档页码；深层目录缩进上限 6×16 px（360 px/200% 不挤出）；点击有内部目标跳转并关闭，无目标但有外部 URI 弹安全 URL 复制对话框（不自动打开）。
  - **页面文本（`PageTextSheet`）**：展示当前页 `textContent`（导入时提取文本，可选中，Copy all 并提示；复制失败在 sheet 内联显示，不被 sheet 遮挡）；空态说明“无可提取文本/可能是图片页，不支持 OCR”；只读可用；笔记页通常为空态。
  - **书签（`BookmarksSheet`）**：列表显示页面位置/源页或笔记页标签/自定义标签；点击跳转并关闭；Edit label 对话框（autofocus、最多 40 字符/120 UTF-8 字节、空白规范为空、非法显示本地化错误）；删除；只读隐藏/禁用编辑与删除；空态说明；上限 40 条与 `bookmark_limit_reached` 本地化。
- **阅读工具入口**：编辑顶栏更多菜单（书籍）：Search in book / Contents / Page text / Overview / Bookmarks / Bookmark toggle / Reading mode / 导出项；阅读模式顶栏直接提供搜索/目录/书签/更多（更多菜单含 Alpha.14 `reader-layout-toggle` 仅书籍：`Continuous scroll`/连续滚动 或 `Paged view`/分页阅读）；底栏 Annotate 返回编辑模式（只读显示 Tools）；Alpha.14 滚动中 `Select text`（或按 `T`）提交锚点并切回分页当前页启用文本选择，`Annotate` 提交锚点并退出阅读模式，打开搜索/目录/书签/Page Text/Overview/上下页/内部链接/切换 tab/返回前先提交锚点（未缓存时异步等待；失败且保存失败则阻止并提示）。顶栏书签 toggle 失败显示本地化错误 SnackBar，成功显示 Bookmark added/removed。
- 画布输入补充：`EditorTool.textSelect` 激活时鼠标指针为 text cursor，文本选择手势独立于元素选择套索；`CanvasViewState.dispose` 在控制器未销毁时安全清除文本选择。
- **Alpha.14 富 Markdown 渲染交互（非交互展示）**：
  - 文本元素与页面正文的已保存 Markdown 在画布、缩略图、当前页 PNG、无限区域 PNG、PDF 300 DPI 叠加层与文本样式对话框预览中统一以富布局呈现：段落/空行与单换行、标题 h1–h6（相对基础字号约 1.6/1.4/1.25/1.15/1.08/1.0）、粗体/斜体/粗斜体/删除线、行内代码轻底色、围栏/缩进代码块等宽+alpha 派生圆角底色/内边距（无语法高亮）、有序/无序/嵌套列表（单行 gutter 按最宽标记对齐）、静态任务 `[x]`/`[ ]`、引用缩进与 alpha 左竖线、水平线、链接仅下划线（不可点击/不导航）、图片仅显示 alt 文本（绝不访问 URL/网络/资产）、表格逐行扁平 ` | ` 分隔（表头加粗）、原始 HTML/转义/未知内联按字面文本、footnote definitions 按字面保留；装饰/底色仅由有效文字颜色 alpha 派生，不使用不透明白底；保留裁剪、透明度、对齐、几何与右下角溢出圆点；原始 Markdown 文本不被修改。
  - 纯文本段落走旧 TextPainter 快速路径保持像素兼容；极端大/深/复杂输入回退旧 `plainTextFromMarkdown` 纯文本投影，不崩溃；不做 WYSIWYG/光标编辑、可点击链接/任务切换、内嵌图片/资产/网络、语法高亮、LaTeX、表格网格、PDF 文字层/可选中文字、自动适配文本框、旋转文字；普通大段纯文本仍走旧布局。
  - Markdown 编辑/预览对话框仍为源码 + `flutter_markdown` 预览，预览使用 `softLineBreak: true` 以匹配画布单换行（有意差异）；文本样式对话框 `text-style-dialog` 预览改用共享富布局（key `text-style-preview`）并修复内部宽度溢出，保留既有滑杆/色板/对齐/溢出提示/语义/Cancel/Apply 与 await 后身份复核；`pageTextOverflowHint` 检测共享富测量高度。无新文案/新 ARB 键。
- 无障碍/焦点：阅读模式隐藏 chrome 使用 `ExcludeFocus(excluding: !visible)` + `ExcludeSemantics` + `IgnorePointer` + 透明度 0（隐藏时退出键盘遍历、不可聚焦/不误触/不被辅助技术读取）；画布使用显式 `_canvasFocusNode`、滚动布局使用 `_readerScrollFocusNode` 并在 dispose 释放；Space 仅在画布/滚动视图聚焦时翻页，导航键忽略按住重复且不覆盖已聚焦按钮；按钮 tooltip/语义、sheet 滚动与 200%/360 px 适配；`pageTileSemantic` 提供显式 ARB 参数元数据。UI 审查 `ses_d716b6403ffeliCNKsw6H5jLSO` 的全部 P1/P2/P3 已修复并由新增 15 个聚焦测试覆盖（`reader_ui_test.dart` 36 用例，Alpha.11 历史；Alpha.13/Alpha.14 继续扩展该文件）。**Alpha.14 滚动**：每页 tile 提供语义标签（页码范围/来源页/笔记页），错误占位与 Retry 本地化/可达；布局切换按钮 `reader-layout-toggle` 有明确标签与当前布局切换语义（en `Continuous scroll`/`Paged view`，zh `连续滚动`/`分页阅读`）；隐藏 chrome 继续排除焦点/语义/指针；360×800@200% 与横屏滚动/切换布局/重试/链接不改静态 Picture；只读布局切换不写设置。

### 画布输入
| 输入 | 行为 |
|---|---|
| 笔/高亮/橡皮工具 + 笔或鼠标左键 | 绘制/擦除（笔压 0.05–1.0；鼠标按 1.0）；实时预览；右键/非主键忽略。高亮画布使用普通 source-over（0.38 alpha，避免 Android Impeller multiply 卡顿） |
| 形状工具 + 笔或鼠标左键拖动 | live 预览折线（线/箭头/矩形/椭圆），抬起提交一个普通 `StrokeElement`（笔色/笔宽、压力 1.0、非高亮）；过小/非有限取消；右键/额外触点/pinch/切工具/取消/切页取消（切页按发起页 identity，最小拖拽长度随缩放 `max(2.0, 4.0/scale)`）；不改既有绘制/高亮/橡皮/选择手势 |
| 选择工具点击元素 | 选中并显示边框 + 四角手柄（按图片旋转后的视觉边界）；拖动选框移动；拖角缩放；空白拖动套索/矩形（由开关决定）；空白点击清除选择；Alpha.12 additive（开关或 Shift/Ctrl/Meta）点击切换成员、拖动套索并集、不启动移动/缩放 |
| 移动工具 | 单指/左键拖动平移；分页 fit 缩放下水平拖动翻页（阈值 25% 宽度或 72 px，或 ≥700 px/s 且 ≥40 px 甩动）；不存在上下页时回弹/取消 |
| 鼠标滚轮 | 以指针为中心缩放（分页 1–8 倍，最小为 fit；无限 0.1–8 倍；分页缩小时向中心缓拉） |
| 中键拖动 | 平移（所有工具） |
| 双指触摸 | 缩放 + 平移（任何工具下第二指落下都会取消当前笔画/擦除/选择手势；剩余一指抬起后保持跟踪以便再次双指 pinch） |
| 单指触摸 | 执行当前工具（手机/平板默认；可切到移动工具平移）；**活动 stylus/鼠标手势期间忽略 touch 指针**（基础掌拒隔离，非完整掌拒） |

### 键盘快捷键（整个编辑器焦点内，桌面）
`Ctrl+Z` 撤销；`Ctrl+Shift+Z`/`Ctrl+Y` 重做；`Ctrl+C/V` 复制/粘贴（存在文本选择时 `Ctrl+C` 优先复制文本）；`Delete`/`Backspace` 删除选中；`Esc` 清文本选择/清选择/清书内搜索/显示隐藏阅读 chrome；`Ctrl+S` 立即保存；`P/E/V/T/H` 切换笔/橡皮/选择/文本选择（书籍）/移动；`PageUp`/`PageDown` 翻页；阅读模式 `Space`/`Shift+Space` 翻页；`Ctrl/Cmd+F` 打开书内搜索（书籍）；方向键平移 40 px；`+`/`=` 放大、`-` 缩小、`0` 适应页面。文本输入框/对话框获得焦点时不触发画布快捷键；按 Tab 遍历工具栏后快捷键仍绑定在整个编辑器；只读模式下写类快捷键被忽略或仅保留选择/文本选择/手型。**Alpha.14 连续滚动激活时**：编辑类快捷键 `Ctrl/Cmd+Z`/`Y`/`V`/`Delete`/`Backspace` 等全部禁用（不修改文档/不触发保存）；方向键上下滚动（±120 px），左右忽略；`PageUp`/`PageDown`/`Space`/`Shift+Space` 经锚点提交后按既有翻页路径跳页；`+`/`=`/`-`/`0`/缩放手势被忽略；`Ctrl/Cmd+F`/`Esc` 保持；`T` 或菜单 Select Text 切回分页当前页并启用文本选择，`Annotate` 提交锚点并退出阅读模式。

### 自动保存与反馈
- 650 ms debounce，最长 3 s；顶栏显示保存中/已保存/失败（点击重试）。切换页面/标签/返回资料库/导出/App 暂停或退出前 flush；切页/切换/flush/撤销前会提交进行中的擦除/选择变换；失败时保留 pending 并阻止离开/关闭/导出。
- 通知 SnackBar：图层锁定/隐藏、层数/页数上下限、书籍源页不可改、源页正文禁用、当前平台不支持打开附件、保存失败、页面加载失败等。Alpha.13 笔刷预设应用与最近颜色持久化不产生通知（设置写失败静默忽略）；书内已存文本搜索命中导航显示 `searchTextOnlyNotice` SnackBar。**Alpha.14**：`reader.layout`/`reading.<docId>` 持久化失败/只读静默忽略不产生通知；进入滚动 `flush()` 失败、离开/切回分页/Annotate/返回锚点提交失败且 `SaveStatus.failed` 时复用既有保存失败 SnackBar/重试；滚动 tile 加载失败在 tile 内显示本地化错误 + 显式 Retry（不自动重试循环），失败不毒化其他页。
- 只读模式下允许浏览/缩放/选择/文本选择与复制/书内搜索（含已存文本回退）/查看目录与 Page Text/导出/**Alpha.14 连续滚动完整浏览与布局切换（会话内，不持久化）**；所有编辑入口（工具、插入、图层菜单、附件添加/删除、页面结构、书签增删改、导出压感曲线等）在 UI 禁用并在控制器/仓库/核心层二次校验；`reading.*`/`bookmarks.*`/`editor.recentColors`/`reader.layout` 不写回；颜色对话框可查看预设/最近颜色但只读不持久化最近颜色；滚动布局只读查看/切换不写 `reader.layout`。
- 导出互斥：导出进行中禁止二次导出；PDF 进度对话框在 `cancelling`/`saving`/`done` 阶段禁用取消按钮，完成后在 SAF 复制期间保持进度对话框，复制成功/失败后才关闭；失败/取消清理临时文件/SAF 目标。
- 导出提示：桌面 PNG/`.meowo` 使用临时文件+rename/原子发布；覆盖已有普通文件前确认；Android SAF 取消/失败调用 `cancelCopy`+`deleteDocument` 清理已创建目标，取消复制显示“导出已取消”。

## 4. 对话框

- 文本输入：支持空值内联校验、UTF-8 字节限制（标题 500 字节/200 字符；文件夹 200 字节/80 字符）、聚焦全选；错误 SnackBar 采用匹配前景色。
- 文本框/页面正文/编辑文本：Markdown 源码 + 预览；宽屏并排，窄屏分段切换；宽屏与窄屏预览随输入实时刷新；应用即提交。**Alpha.14**：预览 `MarkdownBody` 设置 `softLineBreak: true`（单换行与画布/导出富布局一致，为有意差异）；画布/缩略图/PNG/PDF 叠加层与文本样式对话框预览改用共享富 Markdown 绘制；无新文案键。
- Alpha.13 调色板对话框（`editor_screen.dart`）：滚动 `AlertDialog`，标题保持 `penColor`；按工具显示内置笔刷预设（`brushPresets`，笔工具 Fine/Standard/Bold、荧光笔 Highlighter、形状工具仍显示笔预设）按 key `brush-preset-fine/standard/bold/highlighter`，每项色点+本地化名、宽度仅语义 value（无新增可见 `pt` 文本）；条件显示最近颜色区（`recentColors` 仅非空显示，swatch key `recent-color-<hex>`）；保留原调色板 `color-swatch-<hex>`；沿用 `localizedColorName`；48 px 目标、Wrap、360/200% 可滚动；await 后复核 mounted/disposed 再应用。
- Alpha.12 文本/正文样式对话框（`text_style_dialog.dart`，`showTextStyleDialog`/`TextStyleSpec`）：滚动 `AlertDialog`（`text-style-dialog`）、字号 8..72、行高 1..3、透明度 0..1 百分比滑杆（20 档）、颜色圆形色板 48 px（语义 button/selected/color name）、对齐 3 项、Markdown 预览与溢出提示（`pageTextOverflowHint`）、Cancel/Apply；360@200% 与横屏可滚动；用于单选文本（`selection-text-style`）与 Insert 菜单正文样式（`insert-body-style`，标题 `bodyTextStyle`）；保留 `selection-edit` 原 Markdown 编辑；调用方 await 后复核页面/元素或 body 身份与可写状态。**Alpha.14**：预览/溢出检测改用共享 `measureMarkdownText` + `MarkdownTextPainter`（`ValueKey('text-style-preview')`，内部宽度溢出修复），支持富 Markdown 显示但保留全部既有键/语义/滑杆/色板/对齐/溢出提示/按钮与只读禁用行为。
- Alpha.12 页面背景对话框（`study_dialogs.dart`，`showPageBackgroundDialog`）：`page-background-dialog` 滚动 AlertDialog + `Wrap` 4 个 ChoiceChip（`page-bg-blank/ruled/grid/dotted`，复用 `bg*` 文案）+ Cancel/Apply（`page-background-apply`）；用于底部 More 菜单、infinite 按钮与页面导航瓦片菜单；不改变插入笔记页对话框 `insert-bg-*`。
- 图片编辑：裁剪四边滑杆（最小 5% 可见区）+ 左/右旋转 90° + 水平/垂直翻转 + 重置；旋转后预览按视觉宽高比适配；应用后非破坏性保存参数。
- 压感曲线：可滚动（横屏不溢出）；拖动控制点（0..1 归一化，端点 x 固定）或键盘方向键选择控制点/上下调节 ±5%，实时预览，重置/应用；带语义 slider 标签/增减动作。
- PDF 导出：页面范围（全部/当前页/自定义如 `1-3, 5`，溢出/空项/倒序/越界内联本地化）、覆盖确认、大文件/耗时软提示（>200 MB 或 >120 s 估算）、进度对话框（阶段/页数/取消、`PopScope` 禁止误关闭）、结果报告（保存位置、实际页码、PNG 回退原因/细节、警告按兼容模式本地化）。
- 附件面板：底部弹层，Alpha.13 异步加载旧行保留/错误+重试；显示资产名称、大小、引用状态/页码；添加附件（`attachment-add`，同时放入当前页）busy/只读保护并刷新；未引用可删除（`attachment-delete-<id>`；引用中/只读/busy/打开中禁用并 Tooltip 说明），删除确认后复核存在/未引用/flush 后异步删除，竞态错误本地化；点击用系统应用打开（每资产防重复/打开中进度/错误恢复），失败用消息对话框本地化显示（无可用应用显示“不支持/无法打开”）。
- 设置：语言（跟随系统/简体中文/English）、主题（跟随系统/浅色/深色）、资料库路径、版本号；只读模式说明。启动错误页支持系统深色/浅色主题、系统语言中英文案、复制详情成功提示。

## 5. 本地化与无障碍基础

- `flutter_localizations` + ARB（`lib/l10n/app_en.arb` 双语模板、`app_zh.arb` 中文；键与消息参数集合一致）；`flutter gen-l10n` 生成 `lib/l10n/generated/`（不手改生成目录）。UI 文案、已知核心/平台错误码（含 `source_open_failed`/`source_unavailable`/`text_layer_too_large`/`page_reader_failed`/`outline_load_failed` 与书签码 `bookmark_limit_reached`/`invalid_bookmark_label`/`bookmark_not_found`、`workspace_read_only`/`storage_failed` 等）、常见回退/不可用原因（含 `source_open_failed` fallback）、已知核心导出警告兼容模式、颜色名、单复数（`count_text.dart` 的 `pageCountText`/`searchMatchCountText`/`annotationCountText` 等，ARB `oneSearchMatch`/`oneAnnotation`）、对话框按钮均本地化；未知错误保留原始详情，未知警告/回退原因原样显示或显示“Unknown reason”。Alpha.11 新增阅读模式/搜索/目录/Page Text/书签/页面导航/资料库进度文案键；`pageTileSemantic` 含显式参数元数据；Alpha.11 历史最终验证为 Flutter 218/218（实际 20 个测试文件；旧 21 文件记录为历史误差），仅历史。**Alpha.12 历史新增键**：`toolShape, shapeKind, shapeLine, shapeArrow, shapeRectangle, shapeEllipse, textStyle, bodyTextStyle, fontSize, lineHeight, textColor, textOpacity, textAlignLeft, textAlignCenter, textAlignRight, additiveSelection, arrangeSelection, alignLeft, alignHorizontalCenter, alignRight, alignTop, alignVerticalCenter, alignBottom, distributeHorizontally, distributeVertically, bringToFront, sendToBack, pageBackground`（Alpha.12 历史 Flutter 278/278、23 文件）。**Alpha.13 新增键（历史交付，保留；en/zh 同步，`flutter gen-l10n` 生成，不手改）**：`brushPresets`（Brush presets/笔刷预设）、`brushPresetFine`（Fine/细）、`brushPresetStandard`（Standard/标准）、`brushPresetBold`（Bold/粗）、`brushPresetHighlighter`（Highlighter/荧光笔）、`recentColors`（Recent colors/最近颜色）、`searchTextOnlyNotice`（en `Matches use saved page text. Highlights are not available for this book.` / zh `匹配来自已保存的页面文本，此书不支持页内高亮。`）；Alpha.13 历史最终为 Flutter **309/309**、24 个测试文件。**Alpha.14 新增键（仅 2 个，en/zh 同步，`flutter gen-l10n` 生成，不手改）**：`readerLayoutScroll`（Continuous scroll/连续滚动）、`readerLayoutPaged`（Paged view/分页阅读）；无新增对话框标题/提示/错误文案（Markdown 复用既有文案，滚动错误/重试复用 `retry`/既有本地化错误，tile 语义复用既有页码/来源页文案辅助）；Alpha.14 最终 `flutter analyze` No issues found，Flutter **393/393**、26 个测试文件通过（新增 `markdown_text_test.dart`、`reader_scroll_test.dart`，扩展 reader/audit_ui_dialog/l10n/performance_foundation 测试）。Alpha.13/Alpha.12/Alpha.11 新增键与测试数字均为历史/保留，不作为 Alpha.14 当前验证结果。
- 启动错误页在本地化加载前按系统语言选择中/英中文案，显示错误与堆栈详情、复制按钮与复制成功提示。
- 所有图标按钮带 Tooltip/Semantics 标签；颜色选择/图层显隐/锁定/透明度/滑块/画布/标签/页面 tile 提供语义标签与选中状态；错误 SnackBar 满足对比度；支持系统文字缩放至 200%（资料库/编辑器/对话框可滚动、卡片高度增长、文本省略/Flexible；手机 360 px 与横屏有回归测试）。Alpha.12 新增形状按钮/类型菜单/颜色/宽度、选择 additive/全选/排列菜单、文本样式对话框（滑杆/色板/对齐）、页面背景入口/对话框均提供 Tooltip + Semantics（label/enabled/selected/toggled），禁用不隐藏；`selection-additive` 带 toggled/selected；`selectedCount` 移入可滚动区避免 360/200% 溢出；不增加 Reader chrome 图标、只读 LayersPanel 无 `PopupMenuButton`；新增 ARB 键有 l10n 一致性断言。Alpha.13 调色板预设按钮提供语义 label/宽度 value，最近颜色与既有色板保持唯一 key/语义；搜索回退内联提示与 SnackBar 本地化、360/200% 与 canvas/live overlay 稳定；新增 ARB 键一致。
- 可访问性仅做基础语义/布局保障，未声称通过完整屏幕阅读器/键盘审计；无完整 TalkBack 真机验收。

## 6. Android 文件桥与进程

MethodChannel `app.meowo/files`（`MainActivity.kt`，后台 `ExecutorService`）：
- `createDocument(name, mime)` → 启动 `ACTION_CREATE_DOCUMENT`（SAF），名称经 UTF-8 安全截断/清理（≤200 字节），返回 `{uri, displayName}` 或取消 null；`displayName` 查询 `OpenableColumns.DISPLAY_NAME`（包含 provider 重名后的实际名）。UI 先创建本地临时文件，再 `copyFileToUri` 后台 1 MiB 流式复制并更新实际显示名。
- `openDocument(mimeTypes, extensions)` → 启动 `ACTION_OPEN_DOCUMENT`，后台 1 MiB 流式复制选中内容到 `cacheDir/meowo-picked-<uuid>/`，返回 `{path,name,mime,size}`；Dart `discardPickedFile` 消费后/失败删除缓存。
- `copyFileToUri(uri, path)` → 后台线程 1 MiB 流式复制临时文件到 URI（支持取消/Activity 销毁清理）；`cancelCopy(uri)` 标记取消；`deleteDocument(uri)` 通过 `DocumentsContract.deleteDocument`/`ContentResolver.delete` 删除取消/失败产生的 SAF 目标；失败/取消回调前清理目标文件。
- `openFile(path, mime)` → 仅允许 app-private 文件；直接共享 `cacheDir/meowo-open/` 或把旧 `cacheDir`/`codeCache` 源后台复制到 `cacheDir/meowo-open/staged-<uuid>/`，经 FileProvider（authority `${applicationId}.fileprovider`，`res/xml/file_paths.xml` **仅暴露** `cache-path` `meowo-open/`）授予临时读权限并用系统 chooser 打开；预检查可按 MIME/包可见性返回 `no_handler`（Dart 显示“不支持打开附件”），其他错误 `open_failed` 显示本地化详情。
- Dart `platform/export_target.dart`：Android 导出先写临时文件再复制到 SAF URI，失败/取消 `discardExportDestination` 调用 `cancelSafCopy` + 删除 SAF 文档并删除临时目录；Linux 使用 `file_selector.getSaveLocation` + 桌面临时文件/rename（PNG/.meowo/PDF）；附件打开 Linux 用 `xdg-open`，进程启动失败 `ProcessException` 与退出码非 0 都映射为 `attachment_open_failed`。
- Android 进程级引擎：`MeowoApplication` 持有单一 `FlutterEngine`，`MainActivity` 复用（`shouldDestroyEngineWithHost=false`、不恢复/保存 Activity 状态）；按返回键销毁 Activity 后同进程重新打开会重新附着同一 Dart isolate/工作区句柄，保持可写而非误判只读；真实第二进程仍由原生 flock 判定只读。Activity 销毁时未完成的方法通道结果返回 `activity_destroyed` 并清理临时文件。

## 7. 已知界面限制

- 阅读工作台结构化能力（目录、实时文本层选择、链接显示、矢量书内搜索）仅适用于未加密矢量 PDF 且源 ≤128 MiB；EPUB/加密/超大 PDF 使用 PNG 页面，搜索可回退已保存源页 `text_content`（仅 ASCII 大小写折叠的字面页内匹配、`quads: []` 无页内高亮/坐标、不跨页、不搜笔记页/正文/标题/作者/批注/注释/表单，无正则/通配/OCR；无存储文本显示不可用原因与无 OCR 说明），目录/链接仍显示不可用原因；Page Text 仅显示导入时存储的提取文本（可能为空）。Alpha.13/Alpha.14 未改变无 OCR/无跨页匹配/外部链接仅显示复制不自动打开的限制；Alpha.14 连续滚动仅改变呈现布局，不改变上述阅读 API 资格/搜索语义。
- 书页源页不可重排；页面导航器仅可移动书内笔记页（源页顺序固定），`infinite` 不支持分页/重排/书内搜索。
- 尚未实现书籍源文件替换、编辑模式横屏双页/双栏、选区编组/整体旋转/翻转/裁剪框、形状填充/线端样式/顶点编辑等高级编辑（Alpha.12 已实现多选对齐/分布/层内 z-order，无跨层移动/跨页多选；Alpha.14 已提供书籍阅读模式单列连续垂直滚动 MVP，但无缩放/双页/滚动内编辑）。
- Markdown 对话框预览仍为 `flutter_markdown` 基础渲染（设置 `softLineBreak: true`），不含 LaTeX/代码高亮等完整能力；画布/导出/文本样式预览使用 Alpha.14 共享富 Markdown 绘制（同样无 LaTeX/语法高亮/图片/可点击链接/表格网格）。
- 桌面系统级文件拖放/剪贴板文件粘贴未接入；图片/附件通过文件选择器添加。
- 无全屏/专注模式；动画仅页面过渡与标准 Material 动效。
- **Alpha.14 限制**：连续滚动仅书籍阅读模式、按宽度适配、只读呈现；无滚动内缩放/平移/双击/捏合（缩放键忽略）、无横屏双页/spread、无滚动内文本选择（Select Text/T 切回分页当前页）、无连续标注/编辑/绘制、无页内搜索命中精确滚动、无分页/无限画布滚动、无按文档独立布局/跨标签实时同步/自定义主题/重量级离屏预录；锚点去抖 120 ms/窗口 60 ms，未缓存锚点返回/Annotate/切回分页需等待异步提交；保存失败/未保存变更拒绝进入滚动，离开失败提示并保留当前页；`reader.layout` 仅工作区全局设置（`paged`/`scroll`，缺失/损坏/未知→`paged`，不在 `.meowo` 快照/不加入 purge 清理/只读不写/写失败吞掉）；滚动矢量缓存独立 maxEntries 6 active≤5、分页仍 3；滚动流畅度/PSS 未在真机/模拟器测量。富 Markdown 不支持 WYSIWYG/光标编辑、可点击链接/任务切换、Markdown 图片/嵌入资产/网络、语法高亮、LaTeX、表格网格列、PDF 矢量/可选中文字层、自动适配文本框、旋转文字；普通大段纯文本仍走旧单 TextPainter，极端输入回退 `plainTextFromMarkdown` 纯文本；解析缓存进程内有界 LRU 24（>16000 单元不缓存）；对话框预览 `softLineBreak: true` 有意差异；表格按 ` | ` 行扁平显示；无渲染真机/模拟器性能测量。Alpha.14 未在模拟器或真实 Android 设备运行，Alpha.13/Alpha.12 亦未运行；真实 Android 设备未验证（无设备）。
- **Alpha.13 历史限制（保留）**：已存文本搜索回退只读导入时保存的源页 `text_content`（≤256 KiB/页，NULL/非法 UTF-8 清理截断），ASCII-only 折叠与字面匹配，无高亮/quads/跨页/批注/正则/OCR；无存储文本 `vector_unavailable`；合格矢量源错误保留不静默回退。笔刷预设固定内置 4 项不可编辑，只改笔槽位颜色/宽度，不切工具/形状、不改压力曲线/历史/保存、不写最近颜色；`editor.recentColors` 为全局设置（≤8 个不透明色/≤256 字节），损坏清空、只读不写、设置失败吞掉、非不透明色不记录、不跨标签实时同步、不加入 purge 清理；颜色对话框以语义 value 暴露宽度、无新增可见 `pt` 文本。附件面板异步加载/删除/打开守卫，畸形响应 `bad_core`，只读不允许添加/删除；`meowo-open` 临时目录清理延后。
- **历史/保留限制**：Alpha.13 书内搜索回退/笔刷预设/最近颜色/异步附件面板、Alpha.12 形状/样式/多选/背景/异步资产提取/异步目录加载**均未在模拟器或真实 Android 设备验证**；真实 Android 设备未验证（无设备）；`openAsset` 唯一临时目录无自动清理；`extract_asset` 同步 API 保留（UI 提取已异步）；body 样式不支持 book 源页/infinite；形状为折线（无填充/端点/手柄/顶点编辑），最小拖拽长度随缩放自适应且切页按页面身份取消；文本样式控制器字号 4..200/UI 8..72，透明度 0..1；async 目录 widget 测试使用 `SyncCatalogRepository` 同步读取（生产 path 为 worker）。**历史**：Alpha.10 x86_64 模拟器高亮 source-over 复测、Alpha.11 x86_64 审计模拟器阅读工作台 E2E（`testing.md` §5.4）与 Alpha.12/Alpha.13 历史验证仅历史，不覆盖 Alpha.14；基础掌拒仅活动笔/鼠标忽略 touch；核心警告仅已知模式本地化。
