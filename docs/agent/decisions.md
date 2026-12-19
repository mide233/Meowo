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

- 状态：`Accepted`（2026-12-19；修复与 Alpha.10 打包已分阶段本地提交；`dist/` 已覆盖重建为 Alpha.10，不 push）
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
- 影响：最终 `scripts/verify.sh` exit 0（CTest 63/63、`flutter analyze` 零问题、`flutter test` 86/86、Android 静态校验与脚本 `bash -n` 通过，含最新 Linux `openFileWithSystem` `ProcessException` 修复）；`scripts/bench.sh` 与 `scripts/stress_large_pdf.sh` 已复测通过；Alpha.10 `1.0.0-alpha.10+10` 已覆盖重建 `dist/`：Linux `meowo-1.0.0-alpha.10-linux-x64.tar.gz`（41,669,160 B，SHA256 `83b22444119ca1d6fb18400b217491eb887535df0053aa8ac5dd0140e163fa6c`，冒烟 `exit 124` 无崩溃）与 Android `meowo-1.0.0-alpha.10-android-arm64.apk`（31,853,354 B，SHA256 `e57eb534d309e8a2b052cfb855dc0b6f0a5aab3ea546eaf90ed65d44865b771e`，versionCode 10/versionName 1.0.0-alpha.10，仅 arm64-v8a，debug 签名，静态校验通过），旧 Alpha.9 二进制已移除；修复与打包已分阶段本地提交，不 push；模拟器复测结果见 `testing.md` §5.3。详见 `reports/2026-12-19-parallel-audit-hardening.md` 与 `reports/2026-12-19-alpha10-packaging-and-emulator-retest.md`。
