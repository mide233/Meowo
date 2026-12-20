# Meowo Alpha.13 构建产物（1.0.0-alpha.13+13）

- 版本：`1.0.0-alpha.13+13`（核心库 `1.0.0-alpha.13`）
- 日期：2026-12-20
- 分支：`feat/alpha11-reading-studio`（本地提交，未 push、未发布）
- 说明：Alpha.13 在 Alpha.12 学习工具与即时手感基础上新增：非矢量书籍的纯文本书内搜索回退（复用已保存源页 `text_content`，无坐标高亮）、内置笔/荧光笔预设与最近颜色持久化、异步附件列表/删除及附件面板并发保护。旧 Alpha.12 二进制已从 `dist/` 移除（历史哈希/证据见 `docs/agent/reports/2026-12-20-alpha12-study-pro.md` 与历史报告）。

## 产物与校验

| 产物 | 大小 | SHA256 |
|---|---:|---|
| `meowo-1.0.0-alpha.13-linux-x64.tar.gz` | 41,952,924 B | `ab3c959db34faba3f1129a89a2bc02bcc1e6c0c0b2e25bc6f256d07c26185818` |
| `meowo-1.0.0-alpha.13-android-arm64.apk` | 32,419,410 B | `f0314e462302b9b236c3b218ad44965fb7b70ce6720fb5b73e760ffe86d354af` |

`SHA256SUMS` 已更新并通过 `sha256sum -c SHA256SUMS`。说明：仓库 `.gitignore` 忽略 `dist/*.apk` / `dist/*.tar.gz`，二进制保留在本地产物目录，发布提交只跟踪 `dist/README.md` 与 `dist/SHA256SUMS`。

### Linux x64

- 包内顶层目录 `meowo-1.0.0-alpha.13-linux-x64/bundle/meowo`（另有 `.bin`、Flutter/Linux 运行库与启动包装脚本）。
- 解压后执行 `timeout 8s .../bundle/meowo`：退出码 `124`（正常超时），无崩溃；日志 `/tmp/opencode/meowo-alpha13-smoke.log` 仅见 Impeller OpenGLESSDF 提示与无害的 GTK 光标主题消息（`Unable to load  from the cursor theme`）。
- 仅做冒烟与自动门禁，未做完整人工交互验收。

### Android arm64

- 包名 `app.meowo`，versionCode `13`，versionName `1.0.0-alpha.13`，compileSdk `36`，minSdk `31`，targetSdk `36`，仅 `arm64-v8a`（未包含其他 ABI）。
- `.so` 大小：`libapp.so` 8,127,368 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,661,000 B。
- 签名：Android Debug 证书，SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`（SHA-1 `ba4d91a38a1ea8eb2bed9c4191f57ad434ef8aa8`）；`scripts/build_android_apk.sh --verify-only` 静态校验通过。
- **仅构建 + 静态校验 + debug 签名（内部测试用，不能用于商店发布）；未在模拟器或真实 Android 设备运行。**

## 已实测的自动门禁与性能

`scripts/verify.sh --bench` exit 0：

- Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest **1/1** 通过。
- 直接 GTest：**97/97 用例、8 套件**通过（workspace 21、document_store 7、asset_store 6、book_import 11、book_export 11、mupdf_import 3、mupdf_export 7、book_reader 31）；Alpha.13 新增 10 个 stored-text/auto 搜索回退原生用例与 1 个确定性扫描中取消用例。
- `flutter gen-l10n`、`flutter analyze` **No issues found!**、Flutter 测试 **309/309**（24 个测试文件）。
- Release 基准（Linux x64）：
  - `add_64mib_asset_ms` 122.432726
  - `create_500_pages_ms` 20.768201
  - `extract_64mib_asset_ms` 24.239996
  - `load_20k_strokes_ms` 177.012646
  - `load_empty_page_in_500_doc_ms` 0.366227
  - `open_500_page_doc_ms` 3.089816
  - `save_20k_strokes_ms` 508.003384
  - `save_single_element_avg_ms` 5.9983761200000005
  - `peak_rss_mib` 144.4453125；`rss_after_20k_strokes_mib` 144.4453125；`rss_after_500_pages_mib` 11.9296875
- 压力测试 `scripts/stress_large_pdf.sh` exit 0：
  - 120 MiB 矢量 PDF：`source_bytes` 125,830,077；导入 434.84242 ms；`render_svg` 224.473351 ms；`get_page` 0.253928 ms；导出 213.767712 ms；2 页、矢量 2 页、输出 3,754 B、`peak_rss_mib` 14.1640625。
  - 329 MiB PDF（PNG 回退）：`source_bytes` 344,982,461；导入 1,151.195197 ms；`render_svg` 0 ms；`get_page` 0.243266 ms；导出 7.485884 ms；2 页、`large_source_raster` 回退 2 页、输出 12,697 B、`peak_rss_mib` 14.2734375。

## Alpha.13 主要变化

- **非矢量书籍纯文本书内搜索回退**：`search_book_text` 新增可选 `mode: "vector" | "auto"`。省略/`vector` 完全保持旧行为与错误语义；Dart 发送 `auto`。仅当书籍未满足矢量 PDF 资格（EPUB、加密 PDF、超大 PDF、缺失源资产等）时改为扫描只读文档库中已保存的源页 `text_content`，**不提取源资产、不写临时文件**。响应统一带 `mode: "vector"` 或 `"stored_text"`；回退匹配 `quads: []` 不含坐标，不支持页内高亮；返回空文本时沿用 `vector_unavailable`（提示无可搜索文本）。匹配为 Unicode 空白/控制符折叠后 ASCII 大小写不敏感的逐页字面子串（不区分全角/非 ASCII 大小写、不跨页、不搜笔记页/正文/标题/批注/注释），每页 256 KiB / 全局 200 命中上限、`truncated`、snippet ≤160 标量（≤640 B UTF-8）、取消不返回部分命中。搜索面板对非矢量书籍开放输入并显示“匹配来自已保存的页面文本，此书不支持页内高亮。”提示；无存储文本仍显示原有不可用/无 OCR 提示；目录/链接/实时文本层仍仅矢量 PDF。无新增原生 op、错误码、schema/table/index/FTS。
- **形状/样式/多选/背景（Alpha.12 保留）**：线/箭头/矩形/椭圆折线（`StrokeElement`，无新 kind）、文本/正文样式（控制器字号 4..200、UI 滑杆 8..72；行高 1..3；透明度 0..1；Markdown 保留；非法矩形修复；book 源页/infinite 正文保护）、加选/套索并集/全选/6 向对齐/水平垂直分布/同层置前居后、页面背景（book 源页只读，笔记页可改）。
- **笔刷预设与最近颜色**：新增 `BrushPreset { fine, standard, bold, highlighter }`（Fine 1.5 pt 墨色、Standard 2.5 pt 墨色、Bold 5.0 pt 墨色、Highlighter 14 pt 黄色）。选择预设只更新当前笔或荧光笔槽位的颜色/线宽，不切换工具（形状工具下仍更新笔槽）、不改压力曲线、不进撤销/保存状态。最近颜色保存在 workspace settings `editor.recentColors`（紧凑 JSON v1，最多 8 个不透明 `#RRGGBB`、≤256 B）；损坏值宽容清空；只读会话不写设置；设置写失败被吞掉、不影响当前绘制/保存/通知。颜色对话框改为可滚动并显示预设与最近颜色，保留调色板与无障碍语义。
- **异步附件元数据/删除与附件面板稳健性**：新增 `listAssetsAsync`（只读 worker 允许）与 `deleteAssetAsync`（`delete_asset` 加入 Dart worker 写操作前置只读保护并复用原生 `require_writable`；同步 API 保留）；严格校验响应结构和引用计数（`asset_in_use`/`asset_protected`/`asset_not_found` 保持）。附件面板异步加载（保留旧列表/错误重试）、添加/删除/打开忙碌与防重复、删除前确认与 flush 保障、读提交后防止陈旧失败回写、请求 generation/mounted/disposed 检查；引用中的附件仍不可删。`openAsset` 的唯一临时目录策略暂不自动清理（外部查看器可能仍在使用）。
- **即时手感与只读增强（Alpha.12 保留）**：`extractAssetAsync` 只读 worker 流式提取、缩略图按页精确失效、`listDocumentsAsync`/`listFoldersAsync` 异步资料库目录（latest-wins、保留旧数据、失败可恢复、生产路径真实异步）、原生 `Workspace(take_lock=false)` 只读目录/文件系统回退严格只读连接（写操作返回 `workspace_read_only`，不创建文件/归档/清理/sidecar）。只读目录若带 `-wal/-shm` 旁文件仍可能 `workspace_unavailable`（不丢 WAL、不触碰 sidecar）。
- **阅读工作台（Alpha.11 保留）**：默认阅读模式、chrome/点击翻页、书内搜索高亮与跳转（矢量 PDF 仍用 MuPDF 语义与文本层高亮；Alpha.13 非矢量回退用保存文本无高亮）、嵌套目录、Page Text、书签/标签/过滤、Pages 导航与插入笔记页、内部链接跳转、外部链接安全复制弹窗（不自动打开）、阅读进度恢复、最近打开排序与作者/进度卡片。

## 数据与兼容

- `.meowo` 文档与 workspace 仍为 **schema v2**；Alpha.13 无新表/列/索引/FTS/迁移/持久缓存/sidecar/元素 kind。
- 旧 Alpha 工作区继续自动归档（`legacy-archive-*`），不做在线迁移；旧 `.meowo` 不兼容。
- `reading.<docId>`、`bookmarks.<docId>` 与 `editor.recentColors` 仅存 workspace settings，不写入 `.meowo` 快照。
- 源页结构/几何/背景/正文/提取文本不可变（允许批注元素）；笔记页可编辑正文/背景；`body_no_book_source`、`book_source_immutable`、`workspace_read_only` 等通知/错误已本地化。

## 已知限制与未验证项

- **真实 Android arm64 设备未验证（无设备）；Alpha.13 未在 Android 模拟器或真实设备运行**。Alpha.11 x86_64 模拟器 E2E 与 Alpha.10/Alpha.12 的历史验证（`docs/agent/testing.md` §5）仅属历史，不覆盖 Alpha.13。拖拽重排手势、200%/横屏人工回归、重名导出 UI、完整 SAF 取消/云盘/system viewer、压感/延迟/完整掌拒/arm64 性能/长时间稳定性、源页 PDF 批注/导出回归均未在 Alpha.13 上实测。
- `dist` 的 arm64 APK 仅构建 + 静态校验 + debug 签名，未安装运行；Alpha.13 未在模拟器/真机验证；Linux release 仅 8 秒冒烟，非完整人工验收；Windows 未实现。
- 非矢量书内搜索仅扫描导入时保存的源页 `text_content`（每页 ≤256 KiB），无 OCR/扫描图片识别；ASCII-only 大小写折叠、字面子串、不跨页、不搜索笔记页/标题/作者/批注/注释；完全不返回坐标，不能页内高亮；无存储文本时仍显示不可用提示；矢量合格源若损坏仍返回原错误，不静默回退。目录、链接与实时文本层仍仅未加密矢量 PDF。
- 笔刷预设固定内置，不改压力曲线、不切换工具、不进最近颜色；最近颜色为工作区全局设置（最多 8 个不透明颜色），跨标签页不实时同步，仅初始化加载一次。
- `openAsset`/`openAttachment` 使用唯一临时子目录 `meowo-open/<docId>/<uuid>/<safeName>`，尚无自动清理策略（可能累积）；Android `MainActivity` 仍会为外部 viewer 另存缓存副本；附件面板在只读工作区不允许添加/删除。
- 形状无填充/端点/手柄/顶点编辑/虚线/阴影/跨页多选/编组；正文样式不支持 book 源页与 infinite；文本样式控制器字号 4..200 与 UI 滑杆 8..72 不同；`diffPage` 索引 upsert 契约未变。
- 核心部分警告/回退原因仍兼容历史字符串；无覆盖率/fuzz/独立安全审计；未包含完整 AGPL-3.0 文本与最终依赖许可证包；Markdown 预览使用 `flutter_markdown` 基础渲染；掌拒仅实现活动笔/鼠标期间忽略 touch 指针。

详见仓库根 `README.md`、`docs/agent/README.md`、`docs/agent/HANDOFF.md` 与 `docs/agent/reports/2026-12-20-alpha13-search-polish.md`。
