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
