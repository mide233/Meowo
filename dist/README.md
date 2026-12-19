# Meowo Alpha.12 构建产物（1.0.0-alpha.12+12）

- 版本：`1.0.0-alpha.12+12`（核心库 `1.0.0-alpha.12`）
- 日期：2026-12-20
- 分支：`feat/alpha11-reading-studio`（本地提交，未 push、未发布）
- 说明：Alpha.12 在 Alpha.11 阅读工作台基础上新增形状工具、文本/正文样式、多选/对齐/分布/层内前后排列、页面背景编辑、异步资产提取、精确缩略图失效、异步资料库目录刷新与原生只读 worker 回退。旧 Alpha.11 二进制已从 `dist/` 移除（历史哈希/证据见 `docs/agent/reports/2026-12-19-alpha11-reading-studio.md` 与历史报告）。

## 产物与校验

| 产物 | 大小 | SHA256 |
|---|---:|---|
| `meowo-1.0.0-alpha.12-linux-x64.tar.gz` | 41,932,542 B | `e57f6a360d91812a811831e79217071fcf90f20d1073e57aeb953e16e8e75303` |
| `meowo-1.0.0-alpha.12-android-arm64.apk` | 32,342,950 B | `91b71264c9be102b4cdf055e3da271fc0aef7436a18d8d0dd4a34144cc3883b3` |

`SHA256SUMS` 已更新并通过 `sha256sum -c SHA256SUMS`。

### Linux x64

- 包内顶层目录 `meowo-1.0.0-alpha.12-linux-x64/bundle/meowo`（另有 `.bin`、Flutter/Linux 运行库与启动包装脚本）。
- 解压后执行 `timeout 8s .../bundle/meowo`：退出码 `124`（正常超时），无崩溃；日志 `/tmp/opencode/meowo-alpha12-smoke.log` 仅见 Impeller OpenGLESSDF 提示与无害的 GTK 光标主题消息（`Unable to load  from the cursor theme`）。
- 仅做冒烟与自动门禁，未做完整人工交互验收。

### Android arm64

- 包名 `app.meowo`，versionCode `12`，versionName `1.0.0-alpha.12`，minSdk `31`，targetSdk `36`，仅 `arm64-v8a`（未包含其他 ABI）。
- `.so` 大小：`libapp.so` 8,061,832 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,650,072 B。
- 签名：Android Debug 证书，SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`；`scripts/build_android_apk.sh --verify-only` 静态校验通过。
- **仅构建 + 静态校验 + debug 签名（内部测试用，不能用于商店发布）；未在模拟器或真实 Android 设备运行。**

## 已实测的自动门禁与性能

`scripts/verify.sh --bench` exit 0：

- Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest **1/1** 通过。
- 直接 GTest：**86/86 用例、8 套件**通过（workspace 21、document_store 7、asset_store 6、book_import 11、book_export 11、mupdf_import 3、mupdf_export 7、book_reader 20），较 Alpha.11 新增 3 个只读 worker 回退相关 workspace 用例。
- `flutter gen-l10n`、`flutter analyze` **No issues found!**、Flutter 测试 **278/278**（23 个测试文件）。
- Release 基准（Linux x64）：
  - `add_64mib_asset_ms` 131.469532
  - `create_500_pages_ms` 21.229504
  - `extract_64mib_asset_ms` 26.465166
  - `load_20k_strokes_ms` 179.040113
  - `load_empty_page_in_500_doc_ms` 0.271363
  - `open_500_page_doc_ms` 2.806433
  - `save_20k_strokes_ms` 498.5224
  - `save_single_element_avg_ms` 5.96517038
  - `peak_rss_mib` 144.5546875；`rss_after_20k_strokes_mib` 144.5546875；`rss_after_500_pages_mib` 12.01171875
- 压力测试 `scripts/stress_large_pdf.sh` exit 0：
  - 120 MiB 矢量 PDF：`source_bytes` 125,830,077；导入 432.669085 ms；`render_svg` 229.51688 ms；`get_page` 0.342246 ms；导出 221.438897 ms；2 页、矢量 2 页、输出 3,754 B、`peak_rss_mib` 14.1796875。
  - 329 MiB PDF（PNG 回退）：`source_bytes` 344,982,461；导入 1,102.388142 ms；`render_svg` 0 ms；`get_page` 0.240273 ms；导出 7.5389 ms；2 页、`large_source_raster` 回退 2 页、输出 12,697 B、`peak_rss_mib` 14.296875。

## Alpha.12 主要变化

- **形状工具**：线、箭头、矩形、椭圆以普通 `StrokeElement` 折线保存（不新增元素 kind/schema），支持颜色/线宽、撤销/重做、保存/重开/导出、源页批注；实时预览仅画在 live overlay，不进入静态 Picture 或导出。
- **文本与正文样式**：选中文本或编辑正文可调字号、行高、对齐、颜色与透明度（控制器字号 4..200、UI 滑杆 8..72；行高 1..3；透明度 0..1）；保留 Markdown；非法/越界/非有限矩形自动修复/限制；book 源页与 infinite 正文修改仍受 `body_no_book_source` 保护。
- **多选与排列**：选择工具支持多选开关、全选、Shift/Ctrl/Meta 加选、加选套索并集（不移除已选）、6 向对齐、水平/垂直分布、同层内置前/置后；只读可复制/清除/全选但不写。
- **页面背景**：paged、infinite 与 book 笔记页可切换 Blank/Ruled/Grid/Dotted 背景并可撤销/重做/保存；book 源页仍拒绝 `book_source_immutable`。
- **即时手感与只读增强**：`extractAssetAsync` 经只读 worker 流式提取（同步 `extractAsset` 保留；不在 `_workerWriteOps`），图片缓存提取在并发 limiter 槽内执行并保持 stale/dispose/lease 语义；手动打开附件/资产使用唯一临时子目录 `meowo-open/<docId>/<uuid>/<safeName>`；缩略图改为按受影响页精确失效而非每次编辑全清；资料库目录刷新改走只读 worker（`listDocumentsAsync`/`listFoldersAsync`），generation latest-wins、保留旧列表、失败可恢复；原生 `Workspace(take_lock=false)` 在只读目录/文件系统条件下回退严格只读连接，写操作返回 `workspace_read_only` 且不产生归档/新库/sidecar 文件。
- **保留 Alpha.11 阅读工作台**：默认阅读模式、chrome/点击翻页、书内搜索高亮与跳转、嵌套目录、Page Text、书签/标签/过滤、Pages 导航与插入笔记页、内部链接跳转、外部链接安全复制弹窗（不自动打开）、阅读进度恢复与最近打开排序。

## 数据与兼容

- `.meowo` 文档与 workspace 仍为 **schema v2**；Alpha.12 无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind。
- 旧 Alpha 工作区继续自动归档（`legacy-archive-*`），不做在线迁移；旧 `.meowo` 不兼容。
- `reading.<docId>` / `bookmarks.<docId>` 仅存 workspace settings，不写入 `.meowo` 快照。
- 源页结构/几何/背景/正文/提取文本不可变（允许批注）；笔记页可编辑正文/背景；`body_no_book_source`、`book_source_immutable`、`workspace_read_only` 等错误提示已本地化。

## 已知限制与未验证项

- **真实 Android arm64 设备未验证（无设备）；Alpha.12 未在 Android 模拟器或真实设备运行**。Alpha.11 x86_64 审计模拟器复测（`docs/agent/testing.md` §5.4）仅属历史，不覆盖 Alpha.12。拖拽重排手势、200%/横屏人工回归、重名导出 UI、完整 SAF 取消/云盘/system viewer、压感/延迟/完整掌拒/arm64 性能/长时间稳定性、源页 PDF 批注/导出回归均未在 Alpha.12 上实测。
- `dist` 的 arm64 APK 未安装运行；模拟器与真机均未验证本包；APK 为 debug 签名，仅内部测试。
- Linux release 仅 8 秒冒烟，非完整人工验收。
- Windows 工程/Windows Ink 未实现。
- 形状无填充、无端点/手柄/顶点编辑、无虚线/阴影；箭头为 retraced 折线；无缝/自由曲线之外的额外形状。
- 文本样式控制器字号范围 4..200 与 UI 滑杆 8..72 不同；正文样式不支持 book 源页与 infinite；无跨页多选/编组；页内图层最多 5 层上限未变。
- `openAsset` 临时子目录尚无自动清理策略（可能累积）；`extractAssetAsync` 未在 Dart 侧直接构造损坏 BLOB 测试（原生 `asset_store_test.cpp` 已覆盖并保留正/负路径）；只读 worker 在只读目录/文件带 `-wal/-shm` 旁文件时仍可能返回 `workspace_unavailable`（不丢 WAL、不触碰 sidecar）。
- 阅读工作台结构化能力仅未加密矢量 PDF；EPUB/加密/超大 PDF 走 PNG，无 OCR/扫描文本/批注注释搜索/跨页匹配；外部 URL 只显示/复制不自动打开。
- 核心部分警告/回退原因仍兼容历史字符串；无覆盖率/fuzz/独立安全审计；未包含完整 AGPL-3.0 文本与最终依赖许可证包；Markdown 预览使用 `flutter_markdown` 基础渲染；掌拒仅实现活动笔/鼠标期间忽略 touch 指针。

详见仓库根 `README.md`、`docs/agent/README.md`、`docs/agent/HANDOFF.md` 与 `docs/agent/reports/2026-12-20-alpha12-study-pro.md`。
