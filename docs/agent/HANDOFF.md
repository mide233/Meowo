# HANDOFF — 当前状态与交接

最后更新：2026-12-24 · 版本 `1.0.0-alpha.27` · 分支 `dev-agent`（**未 push**）

## 1. 状态一览

| 项 | 状态 |
|---|---|
| 存储 | Storage vNext：单 `workspace.sqlite`（schema v4）+ `blobs/` + ZIP vault；页面正文列已移除，不兼容旧库 |
| 平台 | Android arm64（主力）、Linux x64；Windows 工程就绪但未在真实 Windows 验证 |
| 门禁 | C++ GTest **151/151**；`flutter analyze` 无问题；Flutter **716/716**；arm64 Release APK **32.5 MB** |
| 设备 | Pixel 3 XL（Android 15）为自动化调试设备；用户平板/手机仅人工查看 |
| 同步 | 仅数据层就绪（HLC、`local_seq`、墓碑、blob 状态），无传输层/UI |

## 2. 分支

| 分支 | 说明 |
|---|---|
| `dev-agent` | 主开发线，包含 Todo/便签/无极画布/存储 vNext/性能与动效打磨 |
| `feat/study-and-command-palette` | 已剥离的 **记忆卡片 / 学习洞察 / 今日回响 / 知识图谱 / 闪电跳转与命令面板**；当前主线**不含**这些功能 |
| `feat/todo-and-memo`、`feat/storage-vnext-perf`、`feat/flagship-evolution`、`feat/alpha11-reading-studio` | 已合并回主线的历史功能分支 |

## 3. 近期重要变更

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
