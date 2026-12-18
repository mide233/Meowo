# Meowo 1.0.0-alpha.9 构建产物

本目录中的二进制是 2026-12-19 在本机生成的 Alpha 构建，**不是正式发布包**。

## 最新：alpha.9（全面重写）

- Android：`meowo-1.0.0-alpha.9-android-arm64.apk`
  - 31,833,967 bytes；SHA256 `856a8d8f026dcbcb77fafb709ab1e741dc40d1d1f22f94111c713b681ce84783`
  - versionCode `9`，versionName `1.0.0-alpha.9`，minSdk 31 / targetSdk 36
  - 仅 `arm64-v8a`（`libapp.so` 7,537,544 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,472,960 B）
  - **Android Debug 证书签名**（`CN=Android Debug`，不能用于商店发布）
- Linux x64：`meowo-1.0.0-alpha.9-linux-x64.tar.gz`
  - 41,588,565 bytes；SHA256 `cfe675b554cac404e305f2c7558d6070e2eba0c893006152f9a1bf8523ccfb24`
  - 解压后运行 `meowo-1.0.0-alpha.9-linux-x64/bundle/meowo`
  - 静态链接 MuPDF 1.26.3；需要 GTK3、SQLite3 运行环境

`SHA256SUMS` 列出以上两个文件的校验和。alpha.8 产物已移除，避免与坏数据格式混淆。

## alpha.9 重写内容

- **数据格式 v2（不兼容旧 Alpha）**：规范化 SQLite 文档 schema；旧工作区自动归档到 `legacy-archive-<时间戳>/` 并在启动后提示。
- **低消耗**：
  - 资产/PDF/EPUB 源全部文件路径流式 1 MiB 分块读写；不再把整文件读入内存再 base64/BLOB 绑定。
  - 页面懒加载（LRU 16 页）+ 静态画面 `ui.Picture` 缓存 + 图片资产 LRU（48 张 / 128 MiB）。
  - 实体级增量保存（单条笔迹/元素批次）；撤销历史保存变更页模型引用（100 步 / 48 MiB）。
- **PDF/PDF 导出**：统一 MuPDF writer 导出；≤128 MiB PDF 源页矢量 + 笔迹/高亮矢量 + 文本/图片/附件 300 DPI 叠加层（方向/旋转/裁剪回归测试）；>128 MiB/加密/EPUB 自动 PNG 回退并报告。
- **可靠性**：保存失败保留 pending 并阻止离开/关闭/导出；切页/切标签/后台/退出前 flush；第二实例只读模式；生命周期退出拦截；旧文件/临时文件清理。
- **全新界面**：Material 3 暖纸视觉、响应式资料库（侧栏/移动筛选、卡片网格、多选/批量/回收站）、重做编辑器（画布工具栏、页面总览缩略图、图层面板/底部弹层、选择上下文条、属性/压感/图片/附件/导出对话框）；完整中英文本地化（ARB + gen-l10n）；只读横幅。
- **Android 文件桥**：MethodChannel + SAF `ACTION_CREATE_DOCUMENT` 保存导出；FileProvider 打开附件（以真机验证为准）。
- **可复现工程**：`scripts/verify.sh`、`bench.sh`、`stress_large_pdf.sh`、`build_mupdf.sh`；README/AGENTS/架构/格式/协议/UX/测试/决策文档重写；旧文档归档到 `docs/agent/archive/`。

## 验证摘要（2026-12-19，Linux x64 本机）

- CTest：**32/32** 通过；`flutter analyze` 零问题；`flutter test`：**47/47** 通过。
- `scripts/bench.sh`（Release）：创建 500 页 19 ms；打开 500 页 2.6 ms；保存 20k 笔迹 423 ms；加载 20k 笔迹 156 ms；单元素保存平均 5.2 ms；64 MiB 资产写 118 ms / 读 22 ms；基准进程峰值 RSS 139 MiB（含 20k 笔迹 JSON 夹具）。
- `scripts/stress_large_pdf.sh`：120 MiB PDF 导入 426 ms、SVG 214 ms、导出 2 页矢量 221 ms，峰值 RSS 16.4 MiB；329 MiB PDF 导入 1177 ms、PNG 回退导出 2 页 8 ms，峰值 RSS 16.4 MiB。
- Linux release bundle 8 秒冒烟启动退出码 124（正常超时），无崩溃。
- Android APK 构建成功并静态校验（包名/版本/ABI/签名）；**未在 Android 真机运行验证（当前无设备）**。

## 已知限制

- Android 真机导入/导出/SAF/附件打开/手写延迟/内存尚未实测；需按 `docs/agent/testing.md` 清单验收。
- Windows 工程与 Windows Ink 未实现；不在本轮范围。
- 书籍固定页模式不保留可搜索文本层/大纲/链接/OCR；加密 PDF、EPUB、>128 MiB PDF 使用 PNG 页面；>128 MiB 不进行源 PDF 矢量提取。
- Markdown 预览使用已停止维护的 `flutter_markdown`，无完整 LaTeX/代码高亮。
- 旧 Alpha `.meowo` 文档不做在线迁移（旧工作区归档保留）；新资料库不会列出归档文档。
- 页面拖拽重排、桌面拖放导入、系统打印等未实现。
- 未包含完整 AGPL-3.0 许可证文本与最终依赖许可证打包；MuPDF 为 AGPL 依赖，正式发布前必须完成合规清单。
- 未做正式覆盖率门禁、模糊测试或独立安全审计。
