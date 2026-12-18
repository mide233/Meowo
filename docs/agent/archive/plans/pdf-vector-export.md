# PDF 真矢量导出计划

- 状态：Completed（2026-10-20）
- 目标：喵书籍导出的 PDF 不再把整页渲染为 2× 位图。源 PDF 页、笔迹与荧光笔保持矢量；文本框/Markdown、图片、附件图标以约 300 DPI 透明叠加层栅格化；逐页回退 PNG 并在报告中列出。
- 关联：[`pdf-vector-fidelity.md`](pdf-vector-fidelity.md)、[`02-technical-architecture.md`](../02-technical-architecture.md)、[`03-document-format.md`](../03-document-format.md)、[`04-ux-interaction-spec.md`](../04-ux-interaction-spec.md)、[`12-final-1.0-baseline.md`](../12-final-1.0-baseline.md)。

## 1. 背景与约束

画布已使用 MuPDF 按需 SVG 作为显示桥（`render_book_pages_svg`），但 SVG 不适合作为 PDF 导出中间格式：它丢失 PDF 页面盒/旋转元数据，也不能直接复用 MuPDF PDF writer。导出必须：

- 压平、静态，不生成可编辑 PDF 注释，不保留可选中源文字层；
- 源页、笔迹、荧光笔矢量；文本/图片/附件图标可栅格；
- 保留源页 MediaBox/CropBox/Rotate/UserUnit；笔记页使用书籍纸张尺寸；无额外边距；
- 默认整本书，可选当前页/自定义范围；
- 逐页回退，不因单页失败中止整本；
- 后台执行、进度、页间取消、软容量/时间提示；
- 文件名 `<书名>-annotated-YYYYMMDD.pdf`，始终弹保存位置，显式覆盖确认。

## 2. 设计

### 2.1 分层

```text
Dart/Flutter                         C++/MuPDF
────────────                         ─────────
range/filename/save/overwrite  ──▶  export_book_pdf
render overlay PNG (300 DPI)   ──▶  - 打开 book_source PDF
progress/cancel files          ◀──▶  - 源页：文本转轮廓 + 绘制路径/图像
report dialog                  ◀──  - 写入笔迹/荧光笔 PDF 路径
                                     - 叠加透明 PNG
                                     - 逐页 PNG 回退
                                     - pdf_save_document
```

### 2.2 C++：源页矢量重建

- `pdf_create_document` 创建目标 PDF。
- 对每个源页：
  - `fz_load_page` + `pdf_page_transform` 取得 cropbox 与显示 CTM。
  - 用 `pdf_new_pdf_device`（topctm = 逆页 CTM）把 `fz_run_page_contents` 重放进内容流。
  - 通过自定义 `FlattenDevice` 拦截 `fill_text` / `stroke_text` / `clip_text`：用 `fz_outline_glyph` 将每个字形转为路径，再转发给 PDF device。这样文字仍是矢量，但不产生字体/文本对象，也不保留 `/ActualText`。
  - 复制源页 MediaBox/CropBox/BleedBox/TrimBox/ArtBox/Rotate/UserUnit 到新页；内容/资源使用重建结果，不复制源注释。
  - 追加笔迹/荧光笔：在页面显示坐标写入 PDF 路径，外层 `cm = 逆页CTM × 页面缩放`；荧光笔使用 `/BM /Multiply` 与 `ca=0.32×layer×element`。
  - 追加 Dart 生成的透明 PNG：作为图像 XObject，按整页显示矩形放置。
- 笔记页：按书籍 `paper.width/height` 创建空白页，写笔迹 + 叠加 PNG。
- 回退页：按文档页显示尺寸创建页面，先绘已有 `book_page` PNG，再绘笔迹 + 叠加 PNG。旋转/裁切已烘焙进 PNG，视觉尺寸一致，但不保留 PDF 级 CropBox/Rotate 元数据。
- 单页失败：丢弃未插入的页，改用回退路径；报告原因。
- 输出先写临时文件，成功后由 `core.cpp` 原子改名到目标；失败/取消删除临时文件。

### 2.3 取消与进度

C ABI 同步，采用文件协议：

- 请求可带 `progressPath`、`cancelPath`。
- C++ 每页开始/结束原子写 `{phase, completed, total, pageNumber}`。
- 每页开始检查取消文件；取消后返回 `{cancelled:true}` 并删除临时输出。
- Dart 在 worker isolate 调用核心，主 isolate 每 200 ms 轮询进度文件；叠加层准备阶段在 UI isolate 逐页渲染并检查取消标志。
- 诚实限制：单页内部与最终 `pdf_save_document` 不可中断。

### 2.4 Flutter：叠加层与交互

- `renderBookOverlayPng`：透明背景，只画可见图层的 text/image/attachment（以及 body 文本），不画纸张、源页、笔迹、选择框。目标 300 DPI；单边 ≤8192 px、总像素 ≤3200 万。
- 按页加载所需图片资产，渲染后立即释放 `ui.Image`，避免 500 页整本驻留内存。
- 导出范围：全部（默认）/ 当前页 / 自定义 `1-3, 5`；解析后排序去重并校验。
- 文件名：`annotatedPdfFileName`；保存位置始终由系统对话框选择；已存在时额外弹覆盖确认。
- 估算：源 PDF 大小按选中源页比例 + 1.5 MB/页叠加层；>200 MB 或 >2 分钟仅软提示。
- 结果对话框列出已导出页码（压缩为区间）、PNG 回退页与原因、警告。

## 3. 请求/响应（不进入持久化格式）

```json
{
  "op": "export_book_pdf",
  "documentId": "doc_...",
  "targetPath": "/path/out.pdf",
  "pageIndexes": [0, 1, 2],
  "overlayDir": "/tmp/meowo-pdf-export-.../",
  "progressPath": "/tmp/.../progress.json",
  "cancelPath": "/tmp/.../cancel.flag",
  "overwrite": true
}
```

```json
{
  "path": "/path/out.pdf",
  "exportedPages": [1, 2, 3],
  "vectorPages": [1, 3],
  "fallbackPages": [
    {"pageNumber": 2, "reason": "missing_book_source", "detail": "..."}
  ],
  "warnings": [],
  "bytes": 123456,
  "cancelled": false
}
```

`overlayDir` 中按文档页索引命名 `overlay-<documentPageIndex>.png`；不存在则跳过。

## 4. 回退原因

| reason | 场景 |
|---|---|
| `missing_book_source` | 旧文档/资产缺失，没有可用原始 PDF |
| `epub_fixed_page` | EPUB 固定页（导入快照为 PNG） |
| `encrypted_pdf_no_password` | 加密 PDF，密码未持久化 |
| `source_not_pdf` | bookSource 不是 PDF |
| `source_page_out_of_range` / `missing_source_index` | 页面映射损坏 |
| `vector_render_failed` | 源页重放/字形轮廓化失败 |
| `missing_page_bitmap` | 连 PNG 回退也不可用（仍输出空白页并警告） |

## 5. 验收

- C++：源页几何/旋转/crop 保留；输出无可选中文字；视觉与源页逐像素近似；笔迹/荧光笔路径与 multiply ExtGState；页码范围；笔记页纸张尺寸；PNG 回退报告；取消/进度。
- Dart：文件名、范围解析、报告压缩、叠加层仅含栅格元素、估算软提示、进度解析、FFI 导出集成、加密回退。
- `scripts/test_all.sh`、Linux release、Android arm64 构建。
- 更新 `04`、`09`、`12` 与交付报告。

## 6. 已知限制（首版）

- 同一图层内“笔迹 → 文本/图片”的原始交错 z 序不保证；栅格叠加层统一位于该页矢量笔迹之上。
- 源页文字转轮廓后文件可能变大；>200 MB 只提示不阻止。
- Type3/无法轮廓化的字形使该页回退 PNG。
- 取消仅按页生效；最终保存不可中断。
- 需真机验证大 PDF 内存、300 DPI 叠加层耗时与 Android SAF 保存路径。

## 7. 2026-10-20 复检修复（owner issues #6–#13）

- 修复笔记页导出：`sourceIndex` / `sourceAssetId` 为 JSON `null` 时不再触发 nlohmann `type must be string`；导出报告页码改为文档实际页码（如导出 80–82 显示 80–82，而不是 1–3）。
- 修复方向：回退 PNG 背景、笔记页笔迹、EPUB 固定页统一使用“显示坐标左上角 → PDF 左下角”的翻转；回退位图不再单独使用负高度矩阵。
- 普通书页（`paged`）与无极画布（`infinite`）改用 Dart PDF 矢量层：纸张/文字/图片仍栅格化，笔迹与荧光笔写入 PDF 路径；无极画布按内容区域裁切并平移。
- 导入：移除 500 页硬限制；超过 500 页在导入前提示确认；导入核心写进度 JSON，库页显示确定进度条；页面 PNG 改为逐页写入 SQLite 批量事务，避免整本 PNG 常驻内存；PNG 渲染 96 DPI。
- 预览：缩略图渲染串行化（一次一张）、目标最长边 160 px，并在栅格化前让出一帧，降低页选择器卡顿。
- 背景：导入 PDF/EPUB 的源页改用白色底，不再透出笔记纸纹理；插入笔记页仍使用书籍纸张背景。
- 稳定性：`EditorPage` 按文档 ID 加 key；切页时旧 `ui.Image` 延迟 600 ms 释放，避免 native peer 已被回收后仍被 painter 访问。
- 工具栏：框选改为 `select_all`，荧光笔改为 `border_color_outlined`，橡皮改为 `cleaning_services_outlined`。

## 8. 2026-10-20 大 PDF 导入/打开 OOM 修复

### 8.1 根因

1. `import_book` 先用 `read_file` 把整个源 PDF 读成 `std::string`，再以 `SQLITE_TRANSIENT` 绑定为 BLOB；SQLite 会再复制一份。随后同一份源字节又被 `render_pdf_pages_svg` 通过 `fz_open_memory` 用于矢量探测。329 MB PDF 在 Android 进程堆上产生多份接近/超过 300 MB 的副本，直接 OOM。
2. 页面 PNG 虽然逐页写入，但仍用 `read_file` + `SQLITE_TRANSIENT`，每页多一次完整副本。
3. `render_book_pages_svg` 与 `export_book_pdf` 通过 `read_asset_bytes` 读取整个 `book_source`；即使导入成功，打开/导出大书仍会 OOM。
4. 矢量标记来自内存探测，没有大文件阈值与路径式探测。

### 8.2 设计

- 新增 `save_asset_from_file`：`INSERT ... zeroblob(?)` 分配 BLOB，随后 `sqlite3_blob_open` + 1 MiB 分块 `sqlite3_blob_write` 从原文件写入；不构造完整 `std::string`。页面 PNG 与 `book_source` 都使用该路径。
- 新增 `stream_asset_to_file`：`sqlite3_blob_open` + 分块 `sqlite3_blob_read`，把源 BLOB 提取到 `.import/source-<random>.pdf`；调用结束即删除。
- `render_pdf_pages_svg` 改为 `render_pdf_pages_svg_from_path`，直接 `fz_open_document(path)`；导入矢量探测使用原文件路径，不再读入内存。
- 矢量显示/导出阈值 `kMaxVectorSourceBytes = 128 MiB`：
  - ≤128 MiB：提取临时文件后用 MuPDF 路径 API 渲染 SVG / 矢量导出，保持现有功能。
  - >128 MiB：导入时 `bookSource.vector = "raster"` 并记录 `vectorFallbackReason = "large_source_raster"`；显示直接使用 PNG 快照。导出不读取源 BLOB，逐页 PNG 回退并在报告中标明 `large_source_raster`。
- `export_book_pdf` 的 `BookExportRequest` 从内嵌 `sourcePdf` 字节改为临时 `sourcePath`；`build_book_pdf` 用 `fz_open_document` 打开路径。
- 512 MiB 单资产上限保留；流式 I/O 只降低峰值内存，不改变资产 schema 或兼容性。

### 8.3 验收

- 新增 C++ 回归：约 5 MiB PDF（跨多个 1 MiB 分块）导入后源资产逐字节等于原文件；矢量 SVG 渲染与矢量导出仍成功。
- 新增超大源回归：仅把资产 `size` 元数据放大到 200 MiB（不生成大 fixture），验证矢量请求被拒绝、导出逐页 PNG 回退且报告 `large_source_raster`。
- 保持现有导入进度、无 500 页硬限制、多选/回收站、旋转/裁切叠加层方向与导出测试。

