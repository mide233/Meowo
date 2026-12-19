# 决策记录（当前有效）

本文件记录 2026-12-18/19 全面重写的关键决策；旧决策与访谈归档在 `archive/`，不再作为当前实现依据。

## D-036 · 全面重写（v2），新格式不兼容旧 Alpha

- 状态：`Accepted`（负责人 2026-12-18 确认）
- 决策：对应用、核心、数据格式与界面做全面重写；保留产品定位与核心使用场景，不保留旧 Alpha 的 JSON payload/资产 schema 内部结构。
- 范围：Android arm64 + Linux x64；UI/交互完全重新设计；允许最大技术自由度；仅保证新格式。
- 旧数据：检测到旧/损坏工作区时自动移动到 `legacy-archive-<时间戳>/` 并新建空库，启动提示归档路径；旧 Alpha 文档不做在线迁移。

## D-037 · 规范化文档 schema v2 与实体级批次保存

- 状态：`Accepted`
- 决策：`.meowo` 使用 `document/pages/layers/elements/assets` 规范化表；保存以页/层/元素为实体做最小 diff 批次（单事务、连续性/上限/书源不变量校验），不再整篇 JSON 重写。
- 理由：大文档保存/撤销内存与耗时从整篇复制降为受影响实体；数据库可按页懒加载。
- 影响：`EditorController` 的 `diffPage`/`SaveBatch`；`document_store`；格式文档。

## D-038 · 用户文件只走路径/流式 I/O

- 状态：`Accepted`
- 决策：资产写入用 `zeroblob` + `sqlite3_blob_write`（1 MiB 分块）；读取/提取流式写临时文件；导入/导出/叠加层通过文件路径交换，不通过 FFI base64 或整文件字符串。
- 理由：329 MiB PDF OOM 的根因是整文件多份内存副本；图片/附件同样必须遵守。
- 影响：`asset_store`、`book_ops`、`MeowoRepository._worker`、`AssetImageCache`、`platform/export_target.dart`。

## D-039 · 统一 MuPDF PDF 导出，移除 Dart `pdf` 包

- 状态：`Accepted`
- 决策：所有 PDF 导出由 C++ `build_book_pdf` 完成：源 PDF 页矢量重建（文字转轮廓）+ 矢量笔迹/荧光笔路径 + Flutter 渲染的约 300 DPI 叠加层；普通页/笔记页叠加层（含纸张背景）在笔迹下，源页透明叠加层在笔迹上；Dart 逐页准备叠加层，C++ 逐页写入并支持取消/进度/回退报告。
- 影响：统一书籍/书页/无限画布导出；移除 `pdf` Dart 依赖与重复导出路径；方向回归测试覆盖旋转裁剪页。

## D-040 · 编辑器：懒加载页 + 不可变模型 + 命令级历史

- 状态：`Accepted`
- 决策：Dart 领域模型全部强类型不可变；只加载当前页（LRU 16 页）；历史保存变更前后页模型（共享未变元素），上限 100 步/48 MiB；自动保存 650 ms debounce + 3 s 最大延迟，失败保留 pending 并阻止离开。
- 影响：`core/models.dart`、`EditorController`、`SaveBatch`、`AssetImageCache`（48 张/128 MiB，延迟释放）。

## D-041 · 第二实例只读模式（取代旧独占拒绝实现）

- 状态：`Accepted`
- 决策：工作区写锁拿不到时以 `readOnly=true` 打开，允许浏览/导出；核心集中白名单校验写操作，UI 隐藏/禁用所有修改入口（含 worker 导入拦截）。
- 理由：原 Alpha.5 独占拒绝与基线只读约定不符；只读模式对用户更可用且避免双写风险。

## D-042 · 全新自适应 UI + 中英本地化 + Android SAF 文件桥

- 状态：`Accepted`
- 决策：完全重做界面（暖纸 Material 3；宽屏侧栏/窄屏抽屉与横向工具条；页面总览/图层面板/选择上下文条）；Flutter 内置 gen-l10n + zh/en ARB 全量本地化；启动错误页双语；Android 导出/附件打开通过 MethodChannel `app.meowo/files` + SAF/FileProvider 实现，Linux 保持原生文件选择器/xdg-open。
- 理由：旧界面信息拥挤、无本地化且 Android `getSaveLocation` 实际未实现。

## D-043 · 验证门禁、基准与诚实声明

- 状态：`Accepted`
- 决策：`scripts/verify.sh` 作为唯一自动化门禁；`bench.sh`/`stress_large_pdf.sh` 提供可复现性能/内存数据；真机未验证项必须明确列为限制，不声称通过。
- 当前结果与手工清单见 `testing.md` 与交付报告。

## D-044 · 并行审计加固：严格校验/原子发布/源页语义/Android 生命周期/SAF 流式桥/高低亮安全渲染

- 状态：`Accepted`（2026-12-19；修复与 Alpha.10 打包已分阶段本地提交。**历史**：当时 `dist/` 覆盖为 Alpha.10；现已被 Alpha.11 替换，Alpha.10 产物已移除，见 D-045）
- 决策：
  - **并发/只读/探测**：每句柄 `invoke_mutex_` 串行化 `meowo_invoke`；工作区探测三态（valid/invalid/unavailable），busy/IO 错误不归档；只读句柄使用 SQLite 只读连接 + `query_only`，仅在没有 `-wal/-shm` 旁文件时回退 immutable URI 以支持只读目录/WAL 文档；worker（`acquire_lock=false`）不创建/归档工作区并跳过目录维护。
  - **严格校验与原子发布**：工作区/文档 schema 校验全部列/主键/单行/JSON 元数据，请求字段严格类型/范围/路径（NUL/非法 UTF-8 拒绝），页尺寸 ≤20000 pt，标题按 UTF-8 字符边界截断到 500 字节；`publish_temp_file` 统一发布（`overwrite=false` no-replace、`renameat2`/`link+unlink` 回退、overwrite 仅替换普通文件，拒绝目录/符号链接/特殊文件且不改已有目标）；删除文档文件失败保留 catalog/文件；旧工作区归档含 journal 并失败回滚。
  - **源页语义**：`book` 源页的几何/背景/来源字段、`body_json`、`text_content` 与结构不可改；允许在源页图层上批注元素（手写/高亮/文本/图片/附件）；UI 提示与 `format/protocol/ux/README` 统一。500 页上限仅适用于 `paged` 文档。
  - **Dart/缓存/历史**：删页清理持久层待写元素/顺序；历史权重计入原地修改/正文/图层变化；页 LRU 淘汰最旧非当前页；切页/导出/flush 前提交实时擦除/选择变换；`goToPage` 失败保持原页；`AssetImageCache` 改文件流式解码（`ImmutableBuffer.fromFilePath` + `ImageDescriptor`）、单图像素上限、pin/lease 与延迟释放；`PageThumbnailCache` 明确为 32 项 **FIFO**（非严格 LRU）；`extract_asset` **仍为同步/主线程**（未移入 worker）；`BookVectorCache` 支持 retired 恢复。
  - **PDF/MuPDF 语义**：导入元数据动态 UTF-8 安全读取；按内容识别 PDF/EPUB（不看扩展名）；导出源页通过 `fz_run_page` 压平可见注释/表单外观，文字转轮廓无文本层；叠加层校验/警告；取消检查点贯穿源提取/页/设备回调/笔迹循环/最终保存；取消/失败不覆盖已有目标；`fallbackPages` 增补原因/detail；警告仍为历史兼容字符串由 Dart 已知模式本地化。**无阅读器内 PDF 文本层/选择/书内搜索**，但导入提取文本（≤256 KiB/页）进入资料库 `search_text` 供搜索。
  - **界面/渲染/无障碍**：画布高亮改普通 `source-over`（0.38×透明度）规避 Impeller/GLES 卡死，PDF 仍用 Multiply 矢量路径（Alpha.10 x86_64 模拟器复测通过；真机未复测）；基础活动笔/鼠标忽略 touch 指针隔离（非完整掌拒）；200% 字体/横屏滚动/响应式网格与对话框；`PopScope` 返回/退出 flush 拦截；编辑器全范围快捷键与方向/缩放/适应页面；错误对比/未知错误保留详情；启动错误页主题与复制提示；颜色名/图层 tooltip/单复数/只读入口隐藏。
  - **Android 生命周期与 SAF 桥**：`MeowoApplication` 持有进程级单一 `FlutterEngine`，Activity 销毁重建不重复打开工作区句柄（真实第二进程仍只读）；MainActivity 后台线程 SAF `openDocument` 流式到 app 缓存（`meowo-picked-*`）、`copyFileToUri` 流式复制、`cancelCopy`/`deleteDocument` 取消清理、实际 `DISPLAY_NAME` 回传；FileProvider 仅暴露 `cacheDir/meowo-open/` 并兼容旧 temp staging；Activity 销毁终结未完成异步结果；打包排除非 arm64 ABI，构建/静态脚本校验精确 `.so` 集合。
  - **文档校正**：C ABI 实为 **6 个函数**；更正先前“源页只读/正文可改”矛盾为“正文/结构只读、可批注”；`PageThumbnailCache` FIFO；`extract_asset` 同步；搜索含提取文本但无阅读器文本层；`README/AGENTS/testing/report/plan/decisions` 同步。
- 理由：并行审计发现多项可导致数据损坏、保存失败、只读误判、卡死/崩溃与验收误报的问题；以源码为准修正实现、测试与文档，优先数据安全与诚实验证。
- 影响（历史 Alpha.10 记录；当时结果，现已被 Alpha.11 替换）：最终 `scripts/verify.sh` exit 0（CTest 63/63、`flutter analyze` 零问题、`flutter test` 86/86、Android 静态校验与脚本 `bash -n` 通过，含最新 Linux `openFileWithSystem` `ProcessException` 修复）；`scripts/bench.sh` 与 `scripts/stress_large_pdf.sh` 当时已复测通过；Alpha.10 `1.0.0-alpha.10+10` 当时覆盖重建 `dist/`：Linux `meowo-1.0.0-alpha.10-linux-x64.tar.gz`（41,669,160 B，SHA256 `83b22444119ca1d6fb18400b217491eb887535df0053aa8ac5dd0140e163fa6c`，冒烟 `exit 124` 无崩溃）与 Android `meowo-1.0.0-alpha.10-android-arm64.apk`（31,853,354 B，SHA256 `e57eb534d309e8a2b052cfb855dc0b6f0a5aab3ea546eaf90ed65d44865b771e`，versionCode 10/versionName 1.0.0-alpha.10，仅 arm64-v8a，debug 签名，静态校验通过），旧 Alpha.9 二进制当时已移除；修复与打包当时已分阶段本地提交，不 push；模拟器复测结果见 `testing.md` §5.3。详见 `reports/2026-12-19-parallel-audit-hardening.md` 与 `reports/2026-12-19-alpha10-packaging-and-emulator-retest.md`。

## D-045 · Alpha.11 Reading Studio + Instant Ink（schema v2 不变）

- 状态：`Accepted / Delivered（分支 feat/alpha11-reading-studio，基线 bba0a2e；版本 1.0.0-alpha.11+11，核心 1.0.0-alpha.11）`；代码提交 `9cb3d9d`（core/native 阅读 API 与进度字段）、`5a3b3aa`（Dart/Flutter Reading Studio、UI、性能与测试）；文档/Alpha.11 打包提交 `cbea2ad`；最终交接回填提交为分支 HEAD 本地提交，不 push、不发布。独立 UI 审查 `ses_d716b6403ffeliCNKsw6H5jLSO` 全部 P1/P2/P3 已修复并集成（`reader_ui_test.dart` 新增 15 个聚焦测试，现 36 个）；最终 `scripts/verify.sh --bench` exit 0、Release 基准/压力复测 exit 0、`flutter analyze` No issues found、GTest 83/83（8 套件）、Flutter 218/218（21 文件）；`dist/` 已覆盖为 Alpha.11（旧 Alpha.10 二进制已移除）。新 OpenCode 会话 `ses_d71373717ffeGYrLGlkRVwJGKl` 与遗留 QA 会话 `ses_d7133847fffdreEVI1o7N0RIiI` 均已按用户“不开新窗口”要求中断，当前会话继续推进（见 `docs/agent/HANDOFF.md`）；Alpha.11 已在 x86_64 审计模拟器用临时 x86_64 APK 完成关键阅读流程 E2E（证据见 `testing.md` §5.4），真实 Android 真机未验证。
- 决策：
  - **原生只读阅读 API（保持 schema v2）**：新增并加入只读白名单的 `get_book_reader_info`、`get_book_page_reader_data`、`search_book_text`、`list_settings`（`list_documents` 支持 `sort:"opened"`；`open_document` 页摘要加 `annotationCount`；`get_page` 加 `textContent`）。不新增表/列/FTS/迁移/持久缓存/sidecar；源 PDF 仍经 1 MiB 流式 `extract_asset_to_file` 到系统临时目录（目录 0700、文件 0600 best-effort，`TempPath` 清理，不返回路径）。
  - **资格与语义**：结构化阅读（outline/文本层/选择/搜索）仅对未加密 PDF 矢量书（`vector=="svg"`、`book_source` 0<size≤128 MiB）按需可用；EPUB/加密/大源/缺失/打开失败返回稳定 `reason` 或 `vector_unavailable`/`source_unavailable`/`source_open_failed`，不尝试密码、不抽取；outline 上限 5000 节点/深度 32/标题 1024 B/URI 2048 B + 环检测，内部目标为 0-based 源页，真正失败抛 `outline_load_failed`，真正无目录返回 available+空数组；文本层坐标均为 MuPDF display 点坐标（左上原点，不二次变换），每页 ≤20,000 chars、≤2,000 links、页 JSON ≤4 MiB/批，超限单页记 `failures` 不返回半页；搜索 query UTF-8/无 NUL/trim 后 1–1024 字节且至少一个可见字符，MuPDF `fz_search_stext_page_cb` 语义，全局最多 200 匹配（201 时 `truncated=true`）、每匹配 ≤64 quads/snippet ≤160 标量、`cancelPath` 协作取消并清理临时目录，单页/超限失败稳定错误，不支持注释/OCR/扫描图/跨页匹配；`list_settings` prefix 空或 ≤64 B `[A-Za-z0-9_.-]`、offset 严格 int 0..INT32_MAX（契约补充分页扩展），按 key 升序 `LIMIT 501 OFFSET ?`，返回最多 500 项 + `truncated`。严格 `textContent` 保存（显式 ≤256 KiB 合法 UTF-8；省略保留原值）与更严格 `book_json` 校验。
  - **阅读状态与偏好**：`reading.<docId>`（紧凑 JSON v1，≤128 B）与 `bookmarks.<docId>`（紧凑 JSON v1，≤40 条、整值 ≤4096 B、label trim 后 ≤40 Unicode 标量且 ≤120 UTF-8 B；损坏宽容解码为空/跳过）存于工作区 `settings`，**不进入 `.meowo` 快照**；book 默认阅读模式+手型工具并恢复阅读位置（不阻塞阅读/只读只读不写，写失败 best-effort）；书签增删改返回稳定错误码（`bookmark_limit_reached`/`invalid_bookmark_label`/`bookmark_not_found`/`workspace_read_only`/`storage_failed`/`page_not_found`）且失败不改内存；删除/结构变更清理孤儿书签并 best-effort 写回，undo/redo 恢复/再清理；purge 后 best-effort 清理 settings（失败不影响成功 purge），trash/restore 保留；`listSettings` Dart 分页聚合（严格校验重复/截断空页/offset 不前进/最多 1000 页）。
  - **编辑器与性能**：`EditorTool.textSelect`（只读可选中/复制，不进入模型/历史/导出/静态 Picture）；懒加载 reader info/当前源页文本层与链接（±1 预取，bounded LRU 12、generation 防护、当前页防淘汰、失败记录不重试/`vector_unavailable` 静默不可用），源页↔文档页按非笔记页 `sourceIndex` 动态映射；书内搜索 generation 防过期、UI 250 ms debounce、Enter、按当前页高亮（live overlay）；目录/内部链接导航、外部 URL 只展示/复制不自动打开；页面重排仅生成最小 `pageOrder` batch、book 仅笔记页可移动且源页相对顺序不可变、undo/redo 保持当前页 ID/图层/选择；`diffPage`/`estimateDiffWeight` identity/body 比较 fast path，`_pruneSelection` early return，资源 ID identity cache，擦除增量摘要计数；`PageThumbnailCache` 改真 LRU 32 + 按键 generation 失效/epoch、`BookVectorCache` 有界总 3 页（active+retired LRU、500 ms retired grace 恢复）、`AssetImageCache` 解码并发限 4/stale 丢弃/pin+lease/800 ms 延迟淘汰与优雅 dispose；画布静态 Picture key 排除 DocumentMeta identity/title/updatedAt，仅由 page 内容身份/向量/图片 token 等失效，`shouldRepaint` 精确比较；文本选择/搜索高亮/链接手柄只在 live overlay 绘制；`page_painter` 提升正则并减少描边临时列表。
  - **UI/UX 与审查收尾**：书籍阅读模式隐藏 app tabs/编辑顶底栏，轻量 SafeArea chrome（back/标题/搜索/目录/书签/更多/页面文本/导航/上下页/进度/Annotate）与隐藏时 `ExcludeFocus`+`ExcludeSemantics`+`IgnorePointer`；边缘点击翻页、中间切换 chrome、pinch/Ctrl/Cmd+wheel 缩放、普通 wheel 平移或 fit 节流翻页、键盘 PageUp/PageDown/Space/Shift+Space/+/−/0/Ctrl+F/Esc 等（Space 仅画布聚焦；导航键忽略按住重复且不覆盖聚焦按钮）；阅读模式跨页保留缩放、切换 tab/控制器重置缩放、paged 平移/缩放 clamp 不离开视口；`text-selection-bar` 独立于 `selection-bar`（反向与点词选择手柄拖动修复）；搜索/目录/Page Text/书签/页面导航底表（autofocus/加载/空/错误重试/不可用说明/200%/360px 适配）；Page Text 复制失败内联显示、深目录缩进上限 6×16 px；缩放后手型点击切换 chrome/激活链接、链接命中仅 reader mode 书籍可见区；页面导航支持跳页、All/Notes/Annotated/Bookmarked、笔记页拖拽重排+边缘自动滚动+末尾落点、插入笔记页（位置 + 背景选项 Blank/Ruled/Grid/Dotted）、页面导航器删除确认；阅读保存失败显示 chip/SnackBar/重试且失败导航不撒谎；资料库书籍卡片显示作者与有效阅读进度（0-based 转 1-based、进度条、损坏隐藏）、排序 Recently opened（`opened`）与在返回资料库刷新；EN/ZH ARB 同步新增 key（含单复数 `oneSearchMatch`/`oneAnnotation`、`pageTileSemantic` 显式占位符元数据与 `errorOutlineLoadFailed`）并 `flutter gen-l10n`（不手改 generated）；`error_text.dart` 映射 `outline_load_failed`/`source_open_failed`/`source_unavailable`/`text_layer_too_large`/`page_reader_failed`、书签错误与 `workspace_read_only`/`storage_failed` 等；`count_text.dart` 提供 `searchMatchCountText`/`annotationCountText`。独立 UI 审查 `ses_d716b6403ffeliCNKsw6H5jLSO` 全部 P1/P2/P3 已修复并集成，新增 15 个聚焦测试。
  - **验证与文档**：新增 `book_reader_test.cpp`（20 用例）使核心 GTest 共 83/83 用例、8 套件（CTest wrapper 1/1）；Dart 新增 `reader_models_test`、`reader_controller_test`、`reader_integration_test`、`reader_ui_test`（36 用例，含 15 个审查收尾测试）、`performance_foundation_test`、`workspace_library_test`、`library_ui_progress_test` 并改既有测试，总计 Flutter **218/218**（21 文件）；最终 `scripts/verify.sh --bench` exit 0、`flutter analyze` No issues found、`flutter gen-l10n`、Android bridge 静态校验与脚本 `bash -n` 通过；Release 基准：create_500_pages 21.51 ms、open 2.96 ms、load empty 0.29 ms、save 20k 528.60 ms、load 20k 177.36 ms、save single 5.97 ms、add 64 MiB 124.07 ms、extract 64 MiB 24.21 ms、RSS 500 pages 12.02 MiB、20k/peak 144.65 MiB；压力 exit 0（120 MiB 导入 454.46 ms/导出 2 页 224.71 ms/RSS 14.21 MiB；329 MiB 导入 1,266.36 ms/PNG 回退 2 页 7.71 ms/RSS 14.28 MiB）；更新架构/格式/协议/UX/测试/决策/README/AGENTS/报告/HANDOFF；Alpha.11 已在 x86_64 审计模拟器完成关键阅读流程 E2E（临时 x86_64 审计包，非 `dist` arm64/非真机）；真实 Android 真机仍未验证，`dist` arm64 APK 仅构建+静态校验；两模拟器均已停止，AVD/镜像/临时目录保留；`extract_asset` 仍同步主线程。
- 理由：把 Meowo 从批注画布升级为阅读/笔记工作台，同时以只读 API、流式临时文件、有界缓存、最小 batch 与 schema v2 不变控制数据安全/内存/兼容风险；UI 审查与最终门禁实测后再标记交付，不以未验证结果充当完成。
- 影响：代码提交 `9cb3d9d`、`5a3b3aa` 涉及 `packages/meowo_core/native/src/{mupdf_reader.*,book_ops.cpp,workspace.*,document_store.cpp,common/util.h}`、`packages/meowo_core/native/tests/book_reader_test.cpp`、`apps/meowo/lib/{core/reader_models.dart,core/reading_preferences.dart,core/models.dart,data/repository.dart,data/save_batch.dart,features/editor/*,features/library/library_screen.dart,app/workspace_controller.dart,app/meowo_app.dart,l10n/error_text.dart,l10n/count_text.dart,l10n/*.arb}` 与测试；产物：`dist/meowo-1.0.0-alpha.11-linux-x64.tar.gz`（41,905,097 B，SHA256 `b1a7615b085bd4ecf66b12ec4ac9b8f6827bb663f4c64fc170861bf94ad79ea4`）、`dist/meowo-1.0.0-alpha.11-android-arm64.apk`（32,275,446 B，SHA256 `57b568ae419dfe18861e43bf14e3d1132445de758153276cf86d24484d1108d2`，versionCode 11/versionName 1.0.0-alpha.11，仅 arm64-v8a，debug 签名，仅构建+静态校验）；旧 Alpha.10 二进制已移除；`dist/SHA256SUMS` 已更新。文档/Alpha.11 打包提交 `cbea2ad`；最终交接回填提交为分支 HEAD 本地提交，不 push、不发布；交接与限制见 `docs/agent/HANDOFF.md` 与 `docs/agent/reports/2026-12-19-alpha11-reading-studio.md`。
