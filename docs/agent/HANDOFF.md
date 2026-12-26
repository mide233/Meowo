# HANDOFF — 当前状态与交接

最后更新：2026-12-25 · 版本 `1.0.0-alpha.27` · 分支 `fix/qa-hardening-curated`（基于 `feat/outline-notebook` `16c83ba` 精选并修复审计项，**未 push**）

## 1. 状态一览

| 项 | 状态 |
|---|---|
| 存储 | Storage vNext：单 `workspace.sqlite`（schema v5，自动无损迁移 v4）+ `blobs/` + ZIP vault；新增 `outline_pages` 与 `outline_page_blobs` |
| 平台 | Android arm64（主力）、Linux x64；Windows 工程就绪但未在真实 Windows 验证 |
| 门禁 | C++ GTest **196/196**（15 suites）；`flutter analyze` 无问题；Flutter **807/808**（含 CommonMark 0.31.2 **652/652**、GFM **30/30**、Outline 上游对标、KaTeX **570/570** 分类测试；唯一失败为原有未提交平板标签栏 `meowo_tabs_bar.dart` 与 `audit_hardening_test.dart:208` 按钮宽度断言冲突，详见下）；`check_android_bridge.py` 通过；arm64 Release APK **33.7 MB**（`arm64-v8a` / `1.0.0-alpha.27+27` 静态校验通过） |
| 设备 | Pixel 3 XL（`8AFY0K01A`，Android 15）已安装最新 Release APK（**33.7 MB**，冷启动 **`721 ms`**）并实测 Outline 实时编辑与预览（H2 输入规则、行内 `$e^{i\pi}+1=0$` 实时 2D 预览胶囊、嵌套 `**bold *it***`/`==mark==`、阅读态明暗主题基线对齐 2D 行内公式 `$\frac{-b\pm\sqrt{b^2-4ac}}{2a}$`、`logcat` 0 异常）；此前已通过 Round-2 全栈冒烟；用户平板/手机仅人工查看 |
| 同步 | 仅数据层就绪（HLC、`local_seq`、墓碑、blob 状态），无传输层/UI |

## 2. 分支

| 分支 | 说明 |
|---|---|
| `dev-agent` | 主开发线，包含 Todo/便签/无极画布/存储 vNext/性能与动效打磨 |
| `fix/qa-hardening-curated` | 从 `qa/audit-hardening-20261224` 精选的干净加固分支（剔除 30 个二进制/文档计数刷屏提交，修复审计 P0/P1 缺陷并一次性重编 `libmeowo_core.so`） |
| `feat/outline-notebook` | Outline 大纲笔记本功能与 4 批次审计基线（`16c83ba`） |
| `feat/study-and-command-palette` | 已剥离的 **记忆卡片 / 学习洞察 / 今日回响 / 知识图谱 / 闪电跳转与命令面板**；当前主线**不含**这些功能 |
| `feat/todo-and-memo`、`feat/storage-vnext-perf`、`feat/flagship-evolution`、`feat/alpha11-reading-studio` | 已合并回主线的历史功能分支 |

## 3. 近期重要变更

### fix/qa-hardening-curated（基于 `16c83ba`）

- **Outline 实时编辑与预览 + 社区规范对标（未提交工作区，保留此前 13 个平板/分割线修复文件）**：
  - 新增 `outline_markdown_engine.dart`（三模式隔离：`commonMark` / `gfm` / `outline`），修平 `package:markdown 7.3.1` 全部已知差异，达成 **CommonMark 0.31.2: 652/652**、**GFM 0.29 Extensions: 30/30**（Ex 20 `<IGNORE>` 崩溃防护通过）。
  - 新增 `outline_markdown_utils.dart`（移植 Outline `normalizePastedMarkdown`、`isMarkdown`、`headingToSlug`/`OutlineHeadingSlugger`、emoji 短代码表）。
  - 升级 `outline_block_model.dart` / `outline_markdown_codec.dart` / `outline_menus.dart`（新增 H5/H6、`listStart`/`listMarker` 自定义起始编号与字母列表、`quoteDepth` 嵌套引用、`=WxH` 图片尺寸、表格 `<br>` 与 `commonMark: true` 硬换行往返）。
  - 新增 `latex_symbols.dart`（600+ 符号、字母表、命名色、环境表）与 `latex_parser.dart`（完整 KaTeX 风格 AST 解析器 + `strict` 错误诊断、宏展开、`\frac12` 单数字参数、嵌套 `\text` 校验、AMS 仅 displayMode 环境、`\newcommand`/`\renewcommand`/`\gdef` 校验）；重写 `math_box_painter.dart`（`displayMode` + `LeafRenderObjectWidget` 真实基线报告）并让 `math_text.dart` 复用 `latex_symbols.dart`。
  - 重写 `outline_inline_editor.dart`（UTF-16 偏移守恒嵌套行内高亮 + `activeInlineMathAtCursor` + 基于 `OutlineMarkdownEngine` 的 `OutlineInlineDisplay` 真基线对齐 2D 行内公式）；升级 `outline_block_widgets.dart`（聚焦行内 `$...$` 实时 2D 预览胶囊与错误提示、块级公式诊断、折叠块失焦富渲染）、`outline_table_block.dart`（失焦/只读 `OutlineInlineDisplay` + 聚焦 `OutlineTextEditingController`）、`outline_controller_editing.dart`（扩展实时输入规则 + `isMarkdown` 智能多行粘贴与单步 Undo）。
  - 新增测试夹具与 3 套对标测试：`commonmark_gfm_conformance_test.dart`（6/6）、`outline_upstream_parity_test.dart`（全过）、`latex_katex_conformance_test.dart`（KaTeX `expectPass 336/336`、`expectFail 153/153`、`tolerant(non-crash) 81` + 20 学术公式 × 2 模式 + 明暗主题基线 widget 测试），并扩充 `outline_test.dart`（42/42）。
  - 已知待确认冲突：全量 `flutter test` **807/808**，唯一失败 `audit_hardening_test.dart:208` 要求标签关闭按钮宽度 `>= 40dp`，与原有未提交平板标签栏修复 `meowo_tabs_bar.dart` / `alpha24_md3_ui_test.dart:1098`（要求 `<= 34dp`）冲突，未擅自改动。

- **核心存储、同步与阅读器加固**：精选 107 笔有效修复/架构提交，覆盖同步表补全（bookmarks/progress/annotations/todo_lists/settings/memo 附件与标签）、流式包导入导出、跨文档 ID 归属校验、blob 哈希校验与回滚清理、强制只读 worker 句柄、书籍搜索空白归一化与提取失败检测、EPUB 重排后固定版式恢复、Outline 跨字段查找替换与往返转义、Worker/缓存/音频/分屏/待办/便签生命周期与无障碍加固。
- **审计 P0/P1 缺陷清零**：修复 `sync_engine.cpp` 与 `blob_store.cpp` 2 处 `SQLITE_STATIC` 悬垂引用 UAF、64 位 ARGB 同步截断、文件夹两阶段同步与可选外键校验、便签/大纲墓碑防复活冲突副本与远端删除清理、`package_io.cpp` 去重 blob 回滚误删、事务回滚 `SyncMetaState` 失同步、`document_store.cpp` 移入空图层与非 `pageOrder` 页序号派生索引刷新、`BookSessionCache` 重排失败状态重置；修复 Flutter 侧 `OutlineController` 跨页异步保存覆盖竞态、Unicode 大小写折叠查找越界、Worker 启动中止孤儿句柄清理、音频保存失败返回可放弃与滚动锚点提交、`SpatialMinimap` 延后帧释放 `ui.Picture`、目录计数刷新及 Android SAF 取消状态码。
- **审计 P2 缺陷清理与真机冒烟**：收紧 `package_io.cpp` `blobs_meta` 校验、去重保留 blob 具体 `kind`/`mime`；修复 `AudioNoteBridge.kt` `MediaRecorder.stop()` 异常返回残片与 `MediaPlayer` 泄漏、`home_workspace_host.dart` 监听引用安全释放与搜索范围栏 `setState`、`open_temp_cleanup.dart` `isProtectedAt` 纯查询与清理周期联动、备份恢复失败状态恢复与 tab 切换 `flush` 后二次校验；修复 Outline 查找保焦/自动展开折叠块/`replaceAllMatches` 无操作 undo 保护/控制器归属校验/制表符分隔符转义、宽屏 Todo 详情切换重置与离开前 flush、全局搜索异步跳 Todo 与便签缩略图刷新重试；补充 C++/Flutter 回归测试。注：`sync_engine.cpp` 增量局部 FTS 重建（审计 #20）留待同步传输层里程碑处理。Pixel 3 XL（`8AFY0K01A`）实测 Release APK 冷启动 **392 ms**、主 tab 切换、大纲及页内查找、设置页底部 `版本 · 1.0.0-alpha.27` 正常，logcat 0 异常。
- **审计 P3 细节打磨**：C++ 侧修复远端大纲附件 `kind` 识别、文件夹/大纲 256 步环检测 `reached_root`、`package_io.cpp` 溢出安全长度校验/`bookFormat`/层项类型/`epubAnnotations.style`/无效书签过滤与 `std::move`、`blob_store.h` 去重 `#include` 与 `adopt_temp_file` 本地回滚保护、`platform_fs.cpp` `weakly_canonical` 回退与 Win32 大小写无关比较、`mupdf_reader.cpp` 缩进、`book_ops.cpp` `stored_text` 跳过多余 FTS 扫描、`todo_memo_ops.cpp` 反链 `pageIndex` 前置过滤、`workspace_schema.cpp`/`workspace.cpp` 围栏 0–3 空格与尾随字符规则。Flutter 侧实现 POSIX 单步原子 `rename`、补齐 `clipboard_unsupported`/`invalid_path`/`storage_migration_failed` 错误码映射、分屏拖拽条 `onHorizontalDragCancel`、双页 `_loadErrors` 无条件清理、`_pageModelRevisionBase` 单调基准、空涂鸦弹窗允许系统返回与 Outline 格式化快捷键避让查找框；补充 C++/Flutter 回归测试。
- **Outline 软键盘退格删除空白行（`c67dfa8`）**：引入透明前导 `\u200B` 哨兵（`OutlineTextEditingController.useLeadingSentinel`），解决 Android 软键盘在空行/行首退格不触发 `onChanged` 或 `KeyDownEvent` 导致无法删行/合并的问题；同时允许删除多块页面首行的空白块，保持 CJK IME composing 偏移 1:1 映射且不向文档或格式化/链接写入哨兵字符。Pixel 3 XL 实测点击 Gboard 真实退格键两次，顺利将 3 块（`hello` + 2 空行）删回 1 块（`hello`），composing 下划线正常、logcat 0 异常。
- **4 波全栈 Round-2 QA 加固（`01ea242` / `083972f` / `1c2f1a1` / `5fe3e0b` / `5dbf3b1`，无新功能）**：
  - **Wave 1 — C++ 核心 / Workers / Android 桥（`01ea242`）**：修复插页书籍全文搜索失败（`resolve_book_source_locked` 仅计源页、`BookSessionCache` 使用 `s->page_count`）；`clear_outline_doc_derived_indexes` 改经 `search_fts_map` 删除防 rowid 复用错删；`save_document_in_db` 补齐 `non_append_layers` 防跨层移动绕过连续性校验，并以 `search_fts_map` 约束 `UPDATE search_fts SET page_index`；新增 `meowo_render_epub_reflow_rgba` C ABI 与 worker/repository 通道；修复 MuPDF `*_drop` 抛错双重释放与 `fz_try` 内 C++ 对象/临时变量生命周期 UB、补充 `render_page_png_bytes` 像素上限；`publish_temp_file` 放开只读导出并严校外部常规非符号链接 `tempPath`；`apply_sync_delta` 补齐图层与源图层重排、`sync_pack_delta` 读实时 `local_meta`；`build_fts5_trigram_query` 忽略 `\0` 计数、`extract_memo_tags` 修复孤立货币 `$`、`promote_memo_to_note` 索引非图附件、`index_book_pages_step` 自锁；`NativeDbWorker.reset()` 等待孤儿清理；`MainActivity.copyImageToClipboard` 加锁防并发误删与泄漏、`AudioNoteBridge` 修复音频焦点申请/异常释放。
  - **Wave 2 — Outline（`083972f`）**：修复反向链接/嵌入待办打开未加载大纲导致无限转圈；级联安全 `archivePage`/`trashPage`/`purgePage`（后代活跃时先 flush 并切离）；移动端侧栏搜索刷新 `treeNotifier`；多行粘贴拆块与 CRLF 清理；单列表格往返与行/列上界校验；非文本编辑器撤销不跳顶并补齐 Toggle 正文工具栏焦点；块转换保留 Toggle 正文/清 void 残词/Callout 单步撤销/`insertSlashTrigger` 复用空段；斜杠/双链弹窗键盘上下选与回车；目录树导出覆盖确认；反链展示关联待办；查找自动滚至首项、TOC 重复点击与快捷键作用域隔离；外部图片单次回退与 `meowo-outline-blobs` 清理；新增 `outlinePageLoadFailed` 双语文案。
  - **Wave 3 — Editor & Reader（`1c2f1a1` / `5dbf3b1`）**：EPUB 重排直出 `renderEpubReflowRgba` 并修复 `< 436dp` 高度无限重试循环；修复连续滚动切页/回前台白页死锁（重置 `_scrollVectorInFlight`/`_scrollVectorRequestId` 并恢复前景窗口）；连续滚动/未缓存书籍 PNG 导出先提交锚点并按需补光栅；修复双指轻点撤销回归（`preserveMultiTouchTap`）；内联文本框仅在几何变化时同步；触控笔形状/激光笔/选字独立判定并在切工具时立即取消预览；图章同步双端工具；无限画布缩略图按内容包围盒渲染；`splitStroke` 断开连接线防复活；修复搜索栏双顶距、双页视图键盘缩放、`discardPendingRecording` 清除 `record_interrupted`、缩放重置取消动画、亮色文本预览暗底对比度与移除全屏缩放抖动。
  - **Wave 4 — Shell / Library / To Do / Memo / UI（`5fe3e0b`）**：打开文档重命名即时通知 `_shellNotifier` 同步标签；宽屏选择切换复用 `_startSelection/_clearSelection` 保持返回键一致；分屏副窗接入 `PopScope` 返回分发；移除 `useTabletFadeThrough` 与 `_LibraryEmptyEntrance` 分数缩放；待办详情清空标题恢复原标题防困死弹窗并补齐非停靠底栏安全区；随手画补齐底栏安全区；便签长列表二分定位；待办快速添加支持显式取消「我的一天」/「重要」；修复设置 `资料库位置`、浮动便签输入框/工具条/渐变边、浮动待办选项胶囊、我的一天建议卡片、纸张模板、封面预览及暗色数学块对比度；`MemoController.allTotal` 维护未筛选总数；统一多处动画为 `MeowoMotion` 令牌；`SourceRef.displayLabel` 支持 `l10n.pageShort` 本地化。
- **4 波全栈 QA 加固（`86517ed` / `5a3d24d` / `e1ef442` / `9829455` / `16d510d`，无新功能）**：
  - **Wave 1 — Outline（`86517ed`）**：`flush()` 并发编辑时循环落盘、`onChanged` 读取实时块文本、IME 组合态选区哨兵防拷贝泄漏与防御性剥离 `\u200B`、`bufferVersion` 同步不再丢外部变更、`onPickBlockType` 预存 `targetBlockId`、`insertSlashTrigger`/`applyTextReplacement` 同步 `_textCtrl`、分割线/`[TOC]` 自动补尾段、撤销恢复焦点、硬件 Enter 选区删除与斜杠/双链守卫、公式实时预览与 `$$ ` / ```` ```  ```` 尾空格触发、损坏图片 `evictCachedBlob(markFailed: true)` 防死循环、`OutlineInlineDisplay` 缓存保留 `maxLines/overflow`、代码块查找高亮与可取消复制计时器、稳定 `Stack` 拓扑防重建断 IME、`_toggleBodyCtrl` 懒分配、移动上下边界禁用、弹窗 `IgnorePointer`/视口约束、`_blockKeys` 回收、标题禁换行与侧栏搜索清理。
  - **Wave 2 — Editor & Reader（`5a3d24d`）**：内联文本框拖拽/调宽保留编辑态不覆写文字、连续滚动 `ReaderPageTile` 按需订阅 `_notifyCanvasOnly()`、`anchorTimer` 切换前提交橡皮擦、中断选字句柄/卸载图块防滚动永久锁死、语音笔记销毁/切页静默清理防 build-phase 通知、`record_interrupted` 录音恢复/丢弃提示、PNG 导出改用核心原子 `publish_temp_file` 与延迟读 `currentRaster`、无限画布多画纸按页 `regionsByPage` 导出、长按选字与模态编辑异步竞态/图像租约保护、暗亮色纸张/着色卡片文字对比度自适应、`CanvasView` 移出 `build()` 重置并清理指针取消/静态烘焙标记、`EpubReflowView` 统一裁剪尺寸、退出阅读清理滚动画布图块、`_undoBytes` 扣除、双页视图兄弟页缓存同步与居中缩放、`ui.Picture` 延后帧释放及硬编码色值收敛。
  - **Wave 3 — Shell / Library / To Do / Memo / UI（`e1ef442`）**：根 `PopScope` 收敛至 `MeowoShell`（消除嵌套双重返回与后台拦截）、移出 `LibraryScreen` 与 `_HomeWorkspaceHost` 的 `build()` 通知变更、全局搜索保留最新 20 条便签并清空旧错误、健康检查弹窗防忙时误关与窄屏 `Wrap` 页脚、随手画弹窗有笔迹返回丢弃确认、分屏创建防重入与标题 UTF-8 截断、`MeowoSegmentedControl` 大字体滑块居中对齐、待办暗色移动列表 chip/浮层阶梯对比度与 `MeowoHorizontalFade` 边缘色修复、移除大面积 `ScaleTransition` 避开 Impeller CJK 抖动、资料库选择栏计数与筛选切换自动清选、`MemoController.setFilter` 原子单次刷新、便签总计数/错误处理/标签筛选宽度缩放与 `MeowoSwipeActionTile` 动作清空重置。
  - **Wave 4 — C++ 核心 / Workers / Android 桥（`9829455`）**：`next_sync_stamp` 在 `BEGIN IMMEDIATE` 内合并 `local_meta` 实现多句柄 `local_seq`/HLC 单调递增（`workspace_info`/`sync_status` 直读实时值）；新增 `search_fts_map` 索引侧表（写入打开既有 v5 自动创建回填，只读不强求）将 FTS5 增删改从全表扫描降为 `O(log N)`；`BlobStore::stage_file_to_temp` 把大文件流式复制/哈希/`fsync` 移出写锁；在线 `optimize_workspace` 引入 5 分钟孤儿宽限期与 1 小时 `tmp/` 清理阈值；新增 `publish_temp_file` op 与 `export_pdf` 按页 `regionsByPage`（含 `page_reg->x/y` 偏移修正）；导出查询加 `l.page_id = ? AND e.page_id = l.page_id`；`BookReaderInfo`/`book.pageCount`/`book_index_jobs.total_pages` 统一使用非笔记源页数；清除便签全部附件即时回收孤儿 blob；`mupdf_export.cpp` 移除 `fz_try` 内 C++ 容器、释放 `item_ref`/流对象并在 graft 回退时删除半嫁接页；笔画元数据键转义、跨层移动标记 `non_append_layers`、`restore_workspace_backup` 校验 checkpoint busy、`zip_stream`/`book_ops`/`book_session_cache`/`list_settings` 边界安全；Flutter `db_worker`/`render_worker` 修复重复 `readyPort.first`、`disposeAndWait`/`reset` 关机、`unlockBookSession`/`evictBookSession` 覆盖 `_bgDbWorker`、`bulkDocumentAction` 读取 `affected`；Android `MainActivity`/`AudioNoteBridge`/`MeowoApplication` 增加活跃 Activity owner token 防旧实例覆盖共享引擎通道、`copyImageToClipboard` 异步化与私有路径校验、有界清理线程池与符号链接/数量上限。同步重编 arm64 `libmeowo_core.so`（`16d510d`）。

### feat/outline-notebook（基于 alpha.27）

- **第三种笔记本类型：Outline 大纲笔记（`kind='outline'`）**：Collection + 无限层级嵌套文档树（置顶、拖拽重排/嵌套、Emoji 图标、封面、模板、归档、回收站），原生 Flutter 19 种块级 WYSIWYG Markdown 编辑器（标题 H1–H4、嵌套无序/有序/待办清单、引用、4 种 Callout 提示块、可折叠 Toggle + `<details>` 兼容导入、语法高亮代码块 + 复制、交互式表格 + 列对齐、分割线、2D LaTeX 公式块、流式图片 + 缩放灯箱、文件附件、页内 `[TOC]`、嵌入子页面卡片）。
- **编辑与知识库体验**：实时 Markdown 输入规则、`/` 斜杠命令面板（中英搜索）、`[[双链]]` 自动补全与反链、移动端键盘上方格式化工具栏、页内查找与替换、可读宽/全宽切换、单文件及整棵 Markdown 目录树原子导入/导出；左侧边栏统一复用书页/无极的 `DocumentNavPanel` 与窄屏 `showDocumentNavigationSideSheet`（页面树 / 目录 TOC / 反链三页签）。
- **Schema v5 自动无损迁移**：扩展 `documents.kind`、`wikilinks`、`embedded_tasks`，新增 `outline_pages` 与 `outline_page_blobs`（纳入 blob GC 保护、`.meowo` ZIP64 与同步 delta 冲突副本）；已有 v4 资料库可写打开时自动事务升级，只读打开同时兼容 v4 与 v5。
- **4 批次全分支审计修复**：
  - Batch 1（安全/IME/同步）：修复 `PRAGMA foreign_key_check` 提交前校验、`SQLITE_STATIC` 悬垂引用、导出目录越界/符号链接/覆盖保护、树环与孤儿导出；异步加载代次串行化、保存失败保留、CJK IME composing/焦点/软键盘拆块、内嵌任务实时采集与双向同步。
  - Batch 2（UI/动效/本地化统一）：补齐 134 个 ARB 键（中英同步）、合并 48dp 顶栏标签槽位、`EditorSaveIndicator`、只读横幅与锁标、`MeowoAnchoredMenuButton`、自适应底部弹窗与 `MeowoPillSearchField`、深色对比度修复与统一图标/动效。
  - Batch 3（性能）：新增 `word_count`/`excerpt` 缓存列与 `outline_pages_doc_parent_idx` 索引、按脏字段门控索引重建、流式导出与批量删除；Flutter 侧粒度通知器、`TextSpan`/正则缓存、异步 Worker FFI、`ResizeImage` 流式路径缓存与稳定表格键。
  - Batch 4（集成/编解码/文档）：`bulk_document_action`/`rename_document`/`list_assets` 接入 Outline、`save_document` 拒绝 Outline、只读 v4 库上报真实 `user_version=4`、`frac_index` 边界保护、重排同步 HLC/local_seq、模板/回收站树不变量、自反链排除与跨文档 `openOutlinePage` 跳转、行内 `_`/货币/代码语言感知高亮/GFM 单短横表格与 CommonMark 围栏修正、死代码清理及 `format.md`/`protocol.md` 同步。

### alpha.26 → alpha.27

- **代码瘦身与模块化**：合入 `refactor/lean-modular`（72 提交），去重共享组件与辅助函数，拆分超长 Dart 单文件为 `part` 扩展，剔除 Release APK 中无用的调试探针与许可文件（34.2 MB → **32.5 MB**）。
- **功能精简**：移除竖屏添加按钮旁冗余的「导入」按钮；跨 C++/Dart/schema/l10n 彻底移除**页面正文**（`pages.body_markdown`/`body_style_json` 与 `page_body` 引用）与**思维导图**功能及对应测试。
- **阅读器选区修复**：修复分页与连续滚动阅读模式下长按选字后的句柄拖动（防止重建中断、跨越端点不折叠、水滴句柄外扩偏移与就近吸附、连续滚动 `RenderBox` 坐标稳定与防裁剪）。

### alpha.25 → alpha.26

- **导入**：PDF/EPUB 批量导入（Android 新增加性桥方法 `openDocuments`，Dart `pickFilesForImport`）；批量期间用 `beginImportBatch/endImportBatch` 保持遮罩，完成后停留资料库、不自动打开。
- **阅读器**：连续滚动按方向预取（前 2 / 后 1）并每页光栅化完成即刷新；长按选字后可拖动起止句柄（最近字形吸附）。
- **笔记/无极画布**：左栏改为 `页面 / 书签 / 链接`（移除批注页签）；所有文档类型支持书签；无极画布创建时可选背景。
- **便签**：多选进入/退出动效与待办、资料库统一，条目高度在选择态保持不变。
- **性能**：弹窗改单位缩放淡入 + 轻微位移（`_MeowoDialogRoute`）；高大手机弹窗（设置、新建、健康检查）改 `showMeowoAdaptiveSheet`；纸张预览批量绘制。
- **健壮性**：启动错误页支持深色模式，并提供「导出数据 (.tar.gz)」「清空数据并重试」「复制详情」；`get_workspace_health` 发现仅 FTS5 索引不一致时自动重建派生表（返回 `repairedSearchIndex`）。
- **版本显示**：`libmeowo_core.so` 为提交进仓库的预编译库，版本字符串来自 `kCoreVersion`；alpha.26 起已重编。

## 4. 关键注意事项

1. **改 C++ 或版本号后必须** `scripts/build_android_core.sh`，再构建 APK（否则设置页仍显示旧版本）。版本号需同步 `pubspec.yaml` 与 `util.h`。
2. `scripts/check_android_bridge.py` 静态校验 `MainActivity.kt` 精确签名，桥能力只做加性扩展。
3. Impeller 上大弹窗禁止分数 `ScaleTransition`；动效参数只用 `ui/motion.dart`。
4. 滚动阅读缓存上限由测试约束（active ≤ 5、total ≤ 6、500 页文档挂载 tile < 10）；调预取窗口要同步跑 `performance_foundation_test` / `reader_*` 测试。
5. 便签/待办中的 `#` 既是标签又是 Markdown 标题，规则见 `ux.md`。
6. 重任务前查看内存（`free -h`），`flutter test -j 2`，APK 构建后 `./gradlew --stop`。
7. 仓库 `dist/` 里的 alpha.24 二进制已过期，见 `dist/README.md`。

## 5. 已知缺口 / 下一步建议

- 批量导入（系统多选器）、阅读器句柄触摸拖动、滚动预取的**真机交互**尚无自动化覆盖，需人工在设备上确认；FTS5 索引损坏的真实根因未能复现（压力测试均通过），自动修复为兜底，如再次出现请保留报错原文。
- 其它品牌/Android 版本、云盘 SAF provider、压感主动笔、长时稳定性与功耗未系统验证。
- 同步传输层（WebDAV / S3 / 自建）与加密、blob 按需下载与 LRU 淘汰 UI 尚未实现。
- Windows 真机编译运行未验证；`flutter_markdown` 上游已停止维护，稳定版前应替换。
- 历史 Sprint/Alpha 测试文件名（`sprintNN_*`、`alphaNN_*`）仅为历史命名，见 `testing.md` 的测试地图。
