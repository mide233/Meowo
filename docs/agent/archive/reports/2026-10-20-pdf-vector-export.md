# PDF 真矢量导出交付报告

- 状态：Completed（2026-10-20）
- 计划：[`pdf-vector-export.md`](../plans/pdf-vector-export.md)
- 关联：[`2026-10-20-pdf-vector-fidelity.md`](2026-10-20-pdf-vector-fidelity.md)、[`04-ux-interaction-spec.md`](../04-ux-interaction-spec.md)、[`09-decisions-and-open-questions.md`](../09-decisions-and-open-questions.md)、[`12-final-1.0-baseline.md`](../12-final-1.0-baseline.md)

## 1. 结果

喵书籍的 PDF 导出已从“整页 2× 位图”改为压平矢量 PDF：

- 原始 PDF 源页由 MuPDF PDF writer 重建，保留 MediaBox/CropBox/BleedBox/TrimBox/ArtBox/Rotate/UserUnit 与页面级 `/Group`；源内容中的文字通过自定义设备转为字形轮廓，因此输出**没有可选中文字层**，也不复制源注释。
- 笔迹与荧光笔写成 PDF 路径；荧光笔使用 `/BM /Multiply` 与 0.32×图层×元素透明度。
- 文本框/Markdown、图片、附件图标由 Flutter 渲染为透明 PNG（目标 300 DPI，单边 ≤8192 px、总像素 ≤3200 万），C++ 作为整页图像 XObject 叠加；附件内容不嵌入。
- 插入的 Meowo 笔记页使用书籍 `paper` 尺寸创建空白页，再写笔迹/叠加层；没有额外页边距。
- 逐页回退到已有 `book_page` PNG：加密 PDF、EPUB 固定页、缺少 `book_source` 的旧文档、源页索引损坏、字形无法轮廓化或单页写入失败都只影响该页，不中止整本。回退页按文档显示尺寸栅格化，旋转/裁切已烘焙进 PNG，视觉尺寸一致，但不再保留 PDF 级 CropBox/Rotate 元数据。
- 导出报告返回并展示 `exportedPages`、`vectorPages`、`fallbackPages`（页码 + 原因 + 详情）与 `warnings`。

## 2. 关键实现

### 2.1 C++ 核心

- 新增 `packages/meowo_core/native/src/mupdf_export.{h,cpp}` 与核心 op `export_book_pdf`。
- `build_book_pdf`：
  - 一次打开 `book_source` PDF，`pdf_create_document` 创建输出。
  - 每个源页用 `pdf_page_transform` 得到页面 CTM；用 `pdf_new_pdf_device`（topctm = 逆页 CTM）重放 `fz_run_page_contents`。
  - `FlattenDevice` 拦截 `fill_text`/`stroke_text`/`clip_text`，`fz_outline_glyph` 转路径；同时丢弃 structure/metatext，避免 `/ActualText` 重新引入文字层。
  - 复制页面盒/旋转/UserUnit 与 `/Group`；不复制源页面注释。
  - 追加笔迹/荧光笔 PDF 内容流；追加 Dart 叠加 PNG（`pdf_add_image`）。
  - 回退页按文档显示尺寸创建页面，先绘 PNG，再绘笔迹/叠加层。
  - 先写 `<target>.part-<random>`，成功后由 `core.cpp` 原子改名；失败/取消删除临时文件；目标已存在且未显式 `overwrite:true` 时拒绝。
- 进度/取消文件协议：每页写 `{phase, completed, total, pageNumber}`；每页开始检查取消文件。`phase` 包含 `exporting`、`saving`、`done`、`cancelled`。

### 2.2 Flutter

- 新增 `lib/pdf_export.dart`：文件名、范围解析/压缩、叠加层判定、估算、进度模型、回退原因文案。
- `lib/canvas_view.dart`：`MeowoCanvasPainter.overlayOnly` 跳过纸张/源页/笔迹/选择框；`renderBookOverlayPng` 以 300 DPI + 像素上限输出透明 PNG。
- `lib/app_state.dart`：`exportBookPdf` 在 `Isolate.run` 中调用核心，避免阻塞 UI。
- `lib/editor_page.dart`：
  - 喵书籍走新导出流程；书页/无极继续使用原 `pdf` 包栅格导出。
  - 导出前 `_flushSave`，确保核心读取到最新批注。
  - 整本（默认）/当前页/自定义范围；文件名 `<书名>-annotated-YYYYMMDD.pdf`；始终系统保存位置对话框；目标存在时二次确认覆盖。
  - 进度对话框：叠加层准备（root isolate 逐页）、核心写入、保存；取消按钮写取消文件。
  - >200 MB 或 >2 分钟软提示，可继续。
  - 完成对话框列出已导出页、PNG 回退页与原因、警告。

## 3. 测试与构建

### 3.1 C++

`ctest`：17 个 gtest 全部通过。新增/覆盖：

- `ExportBookPdfPreservesVectorGeometryAndDropsTextLayer`：400×300 MediaBox、CropBox [20 30 380 270]、Rotate 90；导出后页面盒/旋转一致；`stext` 提取不到 `GEOMETRY_SECRET`；资源无 `/Font`；内容流有路径；导出页与源页 72 dpi 渲染平均通道差 <3.0。
- `ExportBookPdfWritesInkAndHighlighterAsPaths`：内容流有颜色/路径/描边；ExtGState 有 `/BM /Multiply` 与约 0.32 alpha。
- `ExportBookPdfUsesPaperSizeForNotePagesAndHonorsRanges`：源页 + 笔记页 + 源页共 3 页；笔记页 MediaBox 等于书籍纸张；单页范围只输出第 2 源页；叠加 PNG 作为 XObject 嵌入并在页面中心渲染为红色。
- `ExportBookPdfFallsBackToPagePngAndReportsIt`：无 `bookSource` 的 `import_pdf_pages` 书籍输出 1 页 PNG，报告 `missing_book_source`，页面有 XObject。
- `ExportBookPdfFallsBackForEncryptedAndEpubSources`：`bookSource.encrypted=true` 返回 `encrypted_pdf_no_password`；EPUB 源返回 `epub_fixed_page`；两者都无 `vectorPages`。
- `ExportBookPdfRequiresExplicitOverwrite`：默认拒绝覆盖，显式 `overwrite:true` 成功；目标等于当前 `.meowo` 文件时即使 `overwrite:true` 也拒绝。
- `ExportBookPdfHonorsCancelAndWritesProgress`：取消文件返回 `cancelled` 且不产出文件；进度文件最终为 `done/1/1`。
- Dart `core_test.dart` 的加密 PDF 用例额外验证导出 `fallbackPages.reason == encrypted_pdf_no_password` 且无 `vectorPages`。

### 3.2 Flutter/Dart

`flutter analyze` clean；`flutter test` 95 个用例全部通过。新增：

- `test/pdf_export_test.dart`：
  - 文件名清理与日期；范围解析/排序/越界/空项；页码区间压缩。
  - 仅 text/image/attachment 触发栅格叠加；隐藏层不算。
  - 200 MB/2 分钟估算软提示。
  - 进度 JSON 防御性解析。
  - 叠加 PNG 在 144 dpi 下排除纸张与笔迹、包含文字；透明角落 alpha=0。
  - 真实核心集成：导入 PDF → 添加文本 → Dart 渲染 `overlay-0.png` → `export_book_pdf` → 输出包含 `/Subtype/Image` 且无回退。

### 3.3 构建

- Linux release：`scripts/build_linux_app.sh` 成功；10 秒冒烟 `exit 124`（超时正常），无崩溃/异常堆栈。
- Android arm64 release：`scripts/build_android_apk.sh` 成功；APK 32,342,981 bytes；SHA256 `c9bddf6c2775ee59c2d3900866498122403f8c5d492dc852d0c0c93e377d85b6`。（后续修复版见 §8。）

## 4. 限制与未完成

- 同一图层内“笔迹 ↔ 文本/图片”的交错 z 序不保证：该页栅格叠加层统一位于矢量笔迹之上。
- 取消按页生效；单页源页重放、单页叠加层渲染与最终 `pdf_save_document` 不可中断。UI 在取消后会等待当前页/保存完成。
- 300 DPI 叠加层必须由 Flutter root isolate 渲染（`dart:ui` 限制），因此叠加层准备阶段在 UI isolate 逐页执行；核心 PDF 组装在 worker isolate。进度与页间取消可用，但单页 PNG 编码仍可能造成短时卡顿。
- Type3 字体或无法由 FreeType 轮廓化的字形会使该页回退 PNG；不做 OCR，也不保留源文字。
- 源页 `/Group` 已复制，但极端 PDF 特性（滤镜、特殊混合/图案）仍可能因 MuPDF 重放产生细微差异；未做视觉差异自动检测。
- 未在真实 Android 设备验证大 PDF 内存、300 DPI 叠加耗时、SAF 保存路径与外部 PDF 查看器兼容性。需手工验收：
  - 500 页混合尺寸 PDF 整本导出；
  - 加密 PDF/EPUB/旧文档回退报告；
  - Android 保存到 SAF、覆盖确认；
  - 用系统 PDF 查看器检查旋转/crop、荧光笔 multiply、文字/图片叠加对齐。

## 5. 实现提交

- `dd75251`（`feat(pdf): export books with true vector source pages`）。
- `265709b`（`fix(pdf): refuse to overwrite the active document`）：目标路径等于当前 `.meowo` 文件时拒绝导出，避免覆盖文档。

## 6. 复现命令

```bash
scripts/test_all.sh
scripts/build_linux_app.sh
timeout 10 apps/meowo/build/linux/x64/release/bundle/meowo
scripts/build_android_apk.sh
```

手工导出路径：打开喵书籍 → 右上角导出菜单 → “导出 PDF” → 选择范围 → 选择保存位置 → 查看进度/报告。

## 7. 2026-10-20 复检修复

本轮修复 owner 反馈的 13 项问题，主要变更：

- 导出方向：回退 PNG 与笔记页/EPUB 使用统一 Y 翻转；修复 PDF 源页叠加层、回退页、笔记页的上下颠倒。
- 导出正确性：笔记页 JSON `null` 字段安全读取；导出报告使用实际文档页码。
- 普通书页/无极画布：PDF 笔迹改为矢量绘制；文字、图片仍走栅格叠加层。
- 导入：取消 500 页硬限制，超过 500 页先提示；新增 `probe_book` 与导入进度文件；批量写资产、96 DPI 渲染、缩略图串行化。
- 背景与 UI：导入源页白底；工具栏图标更新；切文档时延迟释放 native 图像。

验证（本机临时 MuPDF 1.27 运行库；仓库内 Android 1.26.3 静态库需在完整构建环境复验）：

- CTest：22/22 通过（新增方向、笔记页、回退位图、probe 测试）。
- Flutter/Dart：95/95 通过；`flutter analyze` 无问题。
- Linux release 已重新构建；6 秒冒烟启动正常（超时退出，无崩溃）。
- 修复 Linux bundle 动态库加载：`scripts/package_linux_bundle.sh` 会把 MuPDF/gumbo/mujs 运行库放入 `bundle/lib`，并把启动器改为设置 `LD_LIBRARY_PATH` 的包装脚本；`build_linux_app.sh` 已自动调用。
- Android arm64 APK 未重新生成：当前 `.tools/mupdf` 的 1.26.3 源文件/arm64 静态库不完整；本次只能用临时 MuPDF 1.27 Linux 运行库验证。需恢复完整 MuPDF 1.26.3 arm64 构建后再产出 APK。（已于 §8 恢复并重新产出。）

## 8. 2026-10-20 旋转/裁切源页叠加层颠倒修复与 MuPDF arm64 恢复

### 8.1 问题与根因

Owner 反馈：导入 PDF 编辑后导出，源页背景方向正确，但绘制/放置在源页上的笔迹、荧光笔、文字/图片叠加层整体上下颠倒。

根因在 C++ 矢量导出路径的 CTM 假设：

- `pdf_new_pdf_device(..., inverse, ...)` 会把逆页 CTM 作为 `topctm` 写进内容流开头。
- 源内容重放时，MuPDF 会写一次 `page_ctm`；它与 `topctm` 相乘后，源页内容回到 PDF 用户空间，所以**背景**始终正确。
- 叠加层由 `append_page_overlays` 直接追加，使用 `outer = inverse × scale`，其前提是“当前 CTM 仍为 identity”。但真实 PDF 内容几乎都带 `q ... Q`；当 `CropBox` 小于 `MediaBox` 时 MuPDF 还会自动写一个裁切 `q ... Q`。`Q` 会把 CTM 恢复成内容流开头的 `topctm`（即 `inverse`）。
- 于是叠加层实际被应用了两次 `inverse`。未旋转页面的 `inverse` 是垂直翻转，故表现为“整体上下颠倒”；旋转页面则表现为旋转/翻转错位。空白旋转页（只有裁切 `q/Q`）也能复现。

### 8.2 修复

`packages/meowo_core/native/src/mupdf_export.cpp`：

- 源页重放先写入独立 `source_content` 缓冲区（其中仍含 `pdf_new_pdf_device` 写入的 `inverse`）。
- 最终页面内容改为 `q` + `source_content` + `Q`，再追加叠加层。
- 这样无论源内容内部有多少 `q/Q`，叠加层开始时 CTM 都确定是 identity；`outer = inverse × scale` 只把显示坐标转成 PDF 用户空间一次，笔迹和叠加 PNG 都保持显示方向。
- 源页背景的坐标链未改变，原有旋转/裁切视觉对比仍通过。

### 8.3 回归测试

新增 `Core.ExportBookPdfKeepsOverlayUprightOnRotatedCroppedPage`（`packages/meowo_core/native/tests/core_tests.cpp`）：

- fixture：400×300 MediaBox、CropBox `[20 30 380 270]`、`/Rotate 90`、`q/Q` 包裹的白色内容；显示尺寸 240×360。
- 叠加层：20×20 PNG，顶部 5 行品红、中间透明、底部 5 行绿色。
- 笔迹：显示坐标 `(40,180)→(200,180)` 蓝色 8pt。
- 导出后要求：无回退、顶部品红、底部绿色、`(60,180)` 蓝色、透明中带处源背景仍为白色。
- 修复前该测试失败（顶部采样为白、`(60,180)` 采到品红，说明叠加层被旋转/翻转）；修复后通过。
- 原有未旋转 `ExportBookPdfKeepsOverlayAndInkOrientation` 继续通过；`ExportBookPdfPreservesVectorGeometryAndDropsTextLayer` 的源页/导出页视觉平均通道差仍 < 3.0。

### 8.4 验证结果

```bash
cmake -S packages/meowo_core/native -B packages/meowo_core/native/build -G Ninja \
  -DCMAKE_BUILD_TYPE=Debug \
  -DMEOWO_MUPDF_ROOT="$PWD/.tools/mupdf/mupdf-1.26.3-source"
cmake --build packages/meowo_core/native/build -j 2
ctest --test-dir packages/meowo_core/native/build --output-on-failure
```

- CTest：24/24 gtest 通过（最终使用恢复后的 MuPDF 1.26.3 Linux 静态库）。
- Flutter：`flutter analyze` 无问题；`flutter test` 95/95 通过（`MEOWO_CORE_LIB` 指向本次构建；核心已静态链接 1.26.3，无需 `LD_LIBRARY_PATH`）。
- Linux release：`scripts/build_linux_app.sh` 成功；`libmeowo_core.so` 无 MuPDF 动态依赖、无 RUNPATH，bundle 不再需要 `libmupdf.so.27.0`/`libgumbo.so.3`/`libmujs.so.3`；8 秒冒烟 `exit 124`（超时正常），无崩溃。

### 8.5 MuPDF arm64 静态库为何不完整，以及如何恢复

检查 `.tools/mupdf/mupdf-1.26.3-source` 时它只有 **4.0 MB、0 个文件**：顶层 `include/`、`source/`、`thirdparty/`、`scripts/` 等目录存在，但 `Makefile`、头文件、源码、`generated/` 全缺失；`build/android/obj/local/arm64-v8a` 与 `build/release` 也是空目录。`.tools/` 被 `.gitignore` 忽略，因此无法从 Git 恢复。这是“只复制/保留了目录骨架，文件被清理”的不完整拷贝，不是可构建的 MuPDF 源码树；没有源码和静态库时 Android 核心无法链接。

本轮恢复了完整 1.26.3 并成功产出 arm64 APK：

```bash
# 1) 官方源码（64,525,703 bytes）
curl -L -o /tmp/opencode/mupdf-src/mupdf-1.26.3-source.tar.gz \
  https://mupdf.com/downloads/archive/mupdf-1.26.3-source.tar.gz
tar -xzf /tmp/opencode/mupdf-src/mupdf-1.26.3-source.tar.gz -C /tmp/opencode/mupdf-src
cd /tmp/opencode/mupdf-src/mupdf-1.26.3-source

# 2) 生成字体/CMap 等资源
make generate

# 3) NDK 28.2.13676358 构建 arm64 静态库（仅应用需要的模块）
NDK=/home/mide/Android/Sdk/ndk/28.2.13676358
$NDK/ndk-build -j6 \
  APP_BUILD_SCRIPT=platform/java/Android.mk \
  APP_PROJECT_PATH=$PWD/build/android \
  APP_PLATFORM=android-31 APP_OPTIM=release APP_ABI=arm64-v8a \
  APP_MODULES="mupdf_core \
    mupdf_thirdparty_freetype mupdf_thirdparty_gumbo \
    mupdf_thirdparty_harfbuzz mupdf_thirdparty_jbig2dec \
    mupdf_thirdparty_lcms2 mupdf_thirdparty_libjpeg \
    mupdf_thirdparty_mujs mupdf_thirdparty_openjpeg \
    mupdf_thirdparty_extract mupdf_thirdparty_brotli"

# 4) 安装回项目本地工具目录（.tools 不入库）
cp -a /tmp/opencode/mupdf-src/mupdf-1.26.3-source/. \
  /path/to/Meowo/.tools/mupdf/mupdf-1.26.3-source/

# 5) Linux 静态库（必须 -fPIC 才能链进 libmeowo_core.so）
make -j6 build=release XCFLAGS=-fPIC libs
```

产物：`build/android/obj/local/arm64-v8a/libmupdf_core.a`（29 MB）及 10 个 `libmupdf_thirdparty_*.a`（含 82 MB harfbuzz）；Linux `build/release/libmupdf.a`（53 MB）与 `libmupdf-third.a`（9.5 MB）。

### 8.6 Android arm64 构建

```bash
scripts/build_android_apk.sh
```

- `libmeowo_core.so`：ARM aarch64、Android 31、NDK r28c、已 strip，11,309,816 bytes。
- APK：`apps/meowo/build/app/outputs/flutter-apk/app-release.apk`
  - 大小：32,507,169 bytes
  - SHA256：`a3ecc50ce744a21907a81e0a9ed0c8989006b925d0a0c4d867b5eedc9f3b1c1e`
  - ABI：仅 `arm64-v8a`（`libapp.so`、`libdartjni.so`、`libflutter.so`、`libmeowo_core.so`）
  - 版本：1.0.0-alpha.7+7，debug 签名（Flutter 默认 release 签名配置）。
- 未复制到 `dist/`，未改 `dist/SHA256SUMS`。

### 8.7 仍未完成/需手工验收

- 当前无 Android 设备连接（`adb devices` 为空），APK 未安装运行；需在真实 arm64 平板上验证：
  - 导入旋转/裁切 PDF，添加笔迹、荧光笔、文字和图片，导出后用系统 PDF 查看器检查叠加层方向与对齐；
  - 验证 SAF 保存、覆盖确认、大 PDF 内存与 300 DPI 叠加耗时。
- `.tools/mupdf` 仍被 Git 忽略；本轮已在本机恢复完整 1.26.3 源码、arm64 静态库和 Linux PIC 静态库，但干净 checkout 仍需按 §8.5 重新下载/构建 MuPDF 1.26.3 才能构建核心。

## 9. 2026-10-20 大 PDF 导入/打开 OOM 修复

### 9.1 根因

Owner 反馈导入 329 MB 与 120 MB PDF 时 OOM、应用闪退。代码路径确认了三处整文件驻留：

1. `import_book` 用 `read_file` 把源 PDF 读成 `std::string`，再以 `SQLITE_TRANSIENT` 绑定 BLOB；SQLite 写入时再复制一份。随后同一份源字节又传给 `render_pdf_pages_svg`（`fz_open_memory`）做第一页矢量探测。329 MB 文件因此需要多份数百 MB 的堆副本。
2. 页面 PNG 虽逐页保存，但仍然是 `read_file` + `SQLITE_TRANSIENT`，每页多一份完整副本。
3. `render_book_pages_svg` / `export_book_pdf` 通过 `read_asset_bytes` 一次读取完整 `book_source`；即使导入成功，打开或导出大书仍会 OOM。
4. 矢量标记只来自内存探测，没有路径式探测或大文件阈值。

### 9.2 实现

- `save_asset_from_file`：`INSERT ... zeroblob(?)` 后使用 `sqlite3_blob_open` + 1 MiB `sqlite3_blob_write` 从原文件流式写入；页面 PNG 与 `book_source` 都走该路径。资产 schema 不变。
- `stream_asset_to_file`：`sqlite3_blob_open` + 1 MiB `sqlite3_blob_read`，把源 BLOB 提取到 `.import/source-<random>.pdf`，调用结束删除。
- `render_pdf_pages_svg_from_path`：MuPDF 直接 `fz_open_document(path)`；导入探针使用原文件路径，不再创建字节副本。
- `kMaxVectorSourceBytes = 128 MiB`：
  - ≤128 MiB：流式提取临时文件后继续矢量 SVG 显示与矢量 PDF 导出。
  - >128 MiB：导入标记 `bookSource.vector = "raster"` 与 `vectorFallbackReason = "large_source_raster"`；显示直接使用导入的 PNG 快照。导出不读取源 BLOB，逐页 PNG 回退并报告 `large_source_raster`。
- `BookExportRequest` 的 `sourcePdf` 字节改为 `sourcePath` 临时路径，`build_book_pdf` 通过 `fz_open_document` 打开。
- 保留 512 MiB 单资产上限；流式 I/O 降低峰值内存，但超大 PDF 仍需要数据库空间与（≤128 MiB 时）临时文件空间。

### 9.3 回归测试

新增 C++ 用例：

- `Core.LargePdfSourceStreamsAndStillRendersVectorPages`：生成约 5 MiB、跨多个 1 MiB 分块的 PDF；导入后用 SQLite 增量 BLOB 读取逐字节比对源资产；验证 2 页矢量 SVG 与整本矢量导出。
- `Core.OversizedPdfSourceFallsBackToPagePngWithoutReadingBlob`：仅把资产 `size` 元数据放大到 200 MiB（不生成大 fixture），验证矢量请求被拒绝、导出 2 页 PNG 回退且原因均为 `large_source_raster`。
- 既有导入进度、无 500 页硬限制、多选/回收站、旋转/裁切叠加层方向、加密/EPUB 回退与覆盖保护测试全部保留。

结果：

```text
CTest: 26/26 passed (339 ms)
flutter analyze: No issues found
flutter test: 95/95 passed
```

### 9.4 大文件本机压力验证（Linux x64，非 Android 运行时）

用同一份核心代码生成本机临时 PDF（测试后删除，不提交 fixture）：

| 场景 | 源文件 | 结果 | 峰值 RSS |
|---|---:|---|---:|
| 120 MiB（< 阈值） | 125,830,042 B | 导入成功；矢量 SVG 2/2；矢量导出 2/2，无回退 | 25.2 MiB |
| 329 MiB（> 阈值） | 344,982,426 B | 导入成功；`vector=raster`；PNG 导出 2/2，回退原因 `large_source_raster` | 25.6 MiB |

峰值 RSS 由 `/usr/bin/time -v` 测得，包含 Python ctypes 宿主进程；核心调用在同一进程内完成。该结果证明源文件大小与峰值内存已解耦，但不替代 Android 真机验证。

### 9.5 构建

- Linux release：`scripts/build_linux_app.sh` 成功；8 秒冒烟 `exit 124`（超时正常），无崩溃。
- Android arm64 release：`scripts/build_android_apk.sh` 成功。
  - `libmeowo_core.so`：ARM aarch64、Android 31、NDK r28c、已 strip，11,318,624 bytes。
  - APK：`apps/meowo/build/app/outputs/flutter-apk/app-release.apk`
    - 大小：32,507,169 bytes
    - SHA256：`c1258aa7dd062cc2c92a9809d0e81e79e0dbecc01aea243c25c9a97d380485ea`
    - 版本：1.0.0-alpha.8+8，debug 签名。
  - **未复制到 `dist/`，未改 `dist/SHA256SUMS`**，Alpha.8 已发布产物保持原样。

### 9.6 提交与剩余验证

- 实现提交：`4dd1c89`（`fix(pdf): stream large book sources to prevent import OOM`）。
- 未 push。
- 仍需 Android 真机/平板验证：
  - 实际导入 329 MB 与 120 MB PDF，观察系统内存与是否闪退；
  - 120 MB 级 PDF 的矢量翻页耗时与 `.import` 临时文件磁盘占用；
  - 329 MB PDF 的 PNG 翻页、批注与 PNG 回退导出；
  - SAF 保存路径与系统 PDF 查看器兼容性。
