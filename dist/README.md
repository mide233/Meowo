# Meowo Alpha.23 构建产物（`1.0.0-alpha.23+23`）

- 版本：`1.0.0-alpha.23+23`（核心 `1.0.0-alpha.23`，文档 Schema **v3**，向后兼容读取 v2 `.meowo`）
- 日期：2026-12-21
- 分支：`dev-agent`（基线 Alpha.22 `d78cf08`）
- 说明：本目录只包含本地内部测试产物，不是正式发布；APK 使用 Android Debug 证书签名，不能用于商店发布。
- 二进制文件由 `.gitignore` 忽略（`dist/*.apk`、`dist/*.tar.gz`）；版本库只跟踪本说明与 `SHA256SUMS`。

## 产物与校验（均 `< 50 MB`）

| 产物 | 大小 | SHA256 |
|---|---:|---|
| `meowo-1.0.0-alpha.23-linux-x64.tar.gz` | 42,194,252 B (42.2 MB) | `ea3ce5362623dc5f393fb80289823b1c145d0c3132705627703caed142f5df63` |
| `meowo-1.0.0-alpha.23-android-arm64.apk` | 33,311,014 B (33.3 MB) | `0ecfb5abe2d9e4244462a8ba20ee6aff3f8554477fedde1cff99248c8402c2ca` |

- 旧 Alpha.22 二进制已移除；`SHA256SUMS` 已更新，`sha256sum -c SHA256SUMS` 通过。
- Linux 包顶层目录 `bundle/meowo`；8 秒 `xvfb-run` 冒烟 `exit 124`（正常超时无崩溃）。
- Android APK：`scripts/build_android_apk.sh --verify-only` 通过（`arm64-v8a`，`1.0.0-alpha.23+23`）。

## Alpha.23 核心架构升级（导入、渲染与跨 ABI 传输重构）

1. **Native MuPDF 直出 RGBA 分块渲染引擎（`meowo_render_book_page_rgba` + `BookSessionCache` + `BookRasterCache`）**：
   - 彻底摆脱 PDF 渲染的「MuPDF → SVG XML 字符串 → JSON IPC → Dart XML 编译」瓶颈，原生 MuPDF DisplayList LRU（8 页/会话）+ 瞬态零锁 SQLite BLOB 流直出 RGBA8888 像素，经持久化 `NativeRenderWorker` + `TransferableTypedData` 零拷贝送入 Flutter `ui.decodeImageFromPixels`。
   - 支持任意缩放倍率（2×–8×）下的视口裁剪高清瓦片叠加（`BookRasterTile`），突破旧 128 MiB 矢量上限（支持至 512 MiB），100% 还原 PDF 混合模式/遮罩/渐变/复杂字体。
   - 会话在调用间保持 0 打开文件句柄与 0 SQLite 读锁，彻底避免 WAL 写入竞争与 Windows 文件占用问题。
2. **PDF 秒级懒导入（去导入期全量预渲染 PNG）**：
   - 未加密 PDF 导入走 `inspect_pdf_for_lazy_import` + 单事务写入元数据与全文索引，零 `book_page` PNG 快照存储（`sourceAssetId = null`, `renderMode = "native_lazy"`），大幅缩减导入耗时与 `.meowo` 体积（加密 PDF 与 EPUB 固定页快照不受影响，`export_pdf` 兜底轨支持从 `book_source` BLOB 按需渲染）。
3. **跨 C ABI 二进制笔迹传输（`MPK1`：`meowo_get_page_packed` / `meowo_save_document_packed`）**：
   - 直接在 SQLite `MPT1` `points_blob` 与 Flutter `ByteData` 间传输紧凑 little-endian `float32[3]` 点列，彻底消除 20,000 笔巨型笔记页的 JSON 数组序列化/反序列化；Release 实测 20k 笔加载由 `179.75 ms` 降至 **`69.72 ms`（2.58× 加速）**。
4. **EPUB 重排 Native 布局会话缓存**：
   - 复用 `BookSessionCache` 缓存已排版 `fz_document*`，同视口/字号翻页跳过全书 `fz_layout_document` 重排。
5. **`.meowo` 笔记包完整反向导入闭环（`import_document`）与资产临时目录自动清理**：
   - 新增只读校验 → SQLite 在线拷贝 → v2→v3 自动迁移 → 分配新 ID → 原子发布并同步搜索索引的 `import_document` 与资料库导入 UI；启动/恢复时自动回收过期 `meowo-assets-*` 临时目录。
