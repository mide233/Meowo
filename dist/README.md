# Meowo 1.0.0-alpha.10 构建产物

本目录中的二进制是 2026-12-19 在本机生成的 Alpha 构建（并行审计加固后），**不是正式发布包**。审计前的 Alpha.9 旧二进制已移除。

## 最新：alpha.10（1.0.0-alpha.10+10）

- Android：`meowo-1.0.0-alpha.10-android-arm64.apk`
  - 31,853,354 bytes；SHA256 `e57eb534d309e8a2b052cfb855dc0b6f0a5aab3ea546eaf90ed65d44865b771e`
  - versionCode `10`，versionName `1.0.0-alpha.10`，minSdk 31 / targetSdk 36
  - 仅 `arm64-v8a`：`libapp.so` 7,668,616 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,555,720 B
  - 通过 `scripts/build_android_apk.sh` 的 `--verify-only` 静态校验（包名/版本/ABI/精确 `.so` 集合/签名）
  - **Android Debug 证书签名**（`CN=Android Debug`，SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`），不能用于商店发布
- Linux x64：`meowo-1.0.0-alpha.10-linux-x64.tar.gz`
  - 41,669,160 bytes；SHA256 `83b22444119ca1d6fb18400b217491eb887535df0053aa8ac5dd0140e163fa6c`
  - 解压后运行 `meowo-1.0.0-alpha.10-linux-x64/bundle/meowo`
  - 静态链接 MuPDF 1.26.3；需要 GTK3、SQLite3 运行环境；8 秒冒烟 `exit 124`（正常超时）无崩溃

`SHA256SUMS` 列出以上两个文件的校验和。

## alpha.10 相对 Alpha.9 的加固

- **原生核心**：UTF-8 安全标题截断；严格 schema/字段/路径/整数范围校验；只读连接/无 sidecar immutable 回退；忙碌探测不归档；同句柄调用串行化；事务化资产引用删除；删除失败保留 catalog/文件；归档含 journal 并回滚；`publish_temp_file` 原子发布（no-replace/拒绝目录与符号链接/失败保留旧目标）；资产流式 1 MiB 分块与大小变化校验。
- **MuPDF/PDF**：修复 `pdf_device` 泄漏；元数据动态 UTF-8 安全读取；按内容识别 PDF/EPUB；owner-only 加密 PDF 判定；压平可见注释/表单外观；取消检查贯穿页内/保存/发布；损坏源回退 PNG；overlay 校验与警告；长/Unicode 路径与页码索引校验。
- **Dart/编辑器**：删已编辑页保存 FK 修复；实时擦除/选择变换在切页/flush/撤销前提交；页 LRU 16、历史权重含原地修改/正文/图层；隐藏层显图；只读 worker 写拦截；流式图片解码/pin lease；切页失败状态回滚；阻断重复导出/取消竞态；旋转图片视觉 bounds；套索几何。
- **界面**：修复页面总览 Material 断言、`BlendMode.multiply` 高亮卡死改 source-over、回收站搜索清空作用域、错误提示对比度/消息保真、200% 字体与横屏滚动、自适应创建对话框/卡片、返回键 `PopScope` 保存拦截、全编辑器快捷键、多标签可见性、无障碍语义与单复数。
- **Android**：`MeowoApplication` 进程级 FlutterEngine 修复返回退出重开误只读；SAF 后台流式打开/导出复制/取消/清理；实际 `OpenableColumns.DISPLAY_NAME` 回传；FileProvider 仅暴露 `cache/meowo-open` 并兼容旧 cache；排除非 arm64 jniLibs；版本/ABI/so 静态校验。
- **脚本**：`MEOWO_MUPDF_ROOT` 传递；MuPDF 下载/构建健壮性；Linux bundle 依赖检查；verify 参数/桥静态校验；压力脚本总是增量重建。

## 验证摘要（2026-12-19，Linux x64 本机）

- `scripts/verify.sh` exit 0：CTest **63/63**（7 套件）、`flutter analyze` 零问题、Flutter **86/86**、`python3 scripts/check_android_bridge.py` 通过、全部脚本 `bash -n` 通过。
- `scripts/bench.sh`（Release）：500 页创建 20.27 ms / 打开 2.45 ms；20k 笔迹保存 502.74 ms / 加载 179.44 ms；单元素保存平均 5.41 ms；64 MiB 资产写入 130.43 ms / 读取 25.84 ms；峰值 RSS 144.54 MiB（含测试 JSON 夹具）。
- `scripts/stress_large_pdf.sh`：120 MiB PDF 导入 430.41 ms、SVG 渲染 226.51 ms、矢量导出 2 页 226.49 ms、峰值 RSS 16.10 MiB；329 MiB PDF 导入 1216.71 ms、PNG 回退导出 2 页 8.82 ms、峰值 RSS 16.27 MiB。
- 修复后模拟器复测与限制见 `docs/agent/reports/2026-12-19-alpha10-packaging-and-emulator-retest.md` 与 `docs/agent/testing.md` §5.3；真实 Android 设备尚未验证。

## 已知限制

- 真实 Android 真机未验证（无设备）；APK 为 debug 签名；修复后模拟器复测不等同真机验收（压感延迟、完整掌拒、SAF 云盘、系统 viewer、长时间稳定性）。
- Windows 工程与 Windows Ink 未实现。
- 书籍固定页不保留阅读器内可搜索文本层/选择/大纲/链接/OCR；资料库搜索包含导入提取文本；EPUB/加密/超 128 MiB PDF 走 PNG 页面。
- Markdown 预览仍使用已停止维护的 `flutter_markdown`。
- `extract_asset` 仍同步执行；`PageThumbnailCache` 为 32 项 FIFO；核心部分警告仍是历史字符串（Dart 兼容映射已知模式，未知/未识别回退原因显示 unknown）；PDF 导出注释/表单仅作为静态外观压平。
- 旧 Alpha `.meowo` 不做在线迁移（旧工作区自动归档保留）。
- 未包含完整 AGPL-3.0 许可证文本与最终依赖许可证包；未做覆盖率门禁、fuzz、独立安全审计。
