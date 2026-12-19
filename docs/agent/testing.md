# 测试与验收（Testing）

## 1. 自动化门禁

统一入口：

```bash
scripts/verify.sh          # 校验 Android 文件桥静态约束 + scripts/test_all.sh
scripts/verify.sh --bench  # 额外运行 Release 基准
```

`scripts/verify.sh` 只接受 `--bench`（未知参数报错退出），先运行 `python3 scripts/check_android_bridge.py`，再执行 `scripts/test_all.sh`：

1. `scripts/build_core_linux.sh Debug`（CMake + Ninja，需 `.tools/mupdf` 或 `MEOWO_MUPDF_ROOT`）
2. `ctest --test-dir packages/meowo_core/native/build --output-on-failure`
3. `flutter gen-l10n`
4. `flutter analyze`（必须零问题）
5. `MEOWO_CORE_LIB=... flutter test`

### 1.0 Alpha.12 最终结果（2026-12-20，`scripts/verify.sh --bench` exit 0，Linux x64 本机）

- Android bridge 静态校验（`python3 scripts/check_android_bridge.py`）与脚本 `bash -n` 通过。
- C++ Debug 构建成功；CTest wrapper **1/1** 通过；直接 GTest **86/86 tests、8 suites**：
  - Workspace **21**（Alpha.11 的 18 + Alpha.12 新增 3 个 worker 只读回退测试）
  - DocumentStore **7**、AssetStore **6**、BookImport **11**、BookExport **11**、MupdfImport **3**、MupdfExport **7**、BookReader **20**。
- `flutter gen-l10n` 成功；`flutter analyze` **No issues found**。
- Flutter **278/278 All tests passed，23 个测试文件**（基线 20 个 + Alpha.12 新增 `study_geometry_test.dart`、`study_controller_test.dart`、`study_ui_test.dart`）。
- 版本与提交：`1.0.0-alpha.12+12` / 核心 `1.0.0-alpha.12`；分支 `feat/alpha11-reading-studio`，基线 `7fefdae`；代码提交 `f79c07c`（core）、`409d2f2`（app）；docs/release 为随后分支 HEAD 本地提交（未 push、未发布）。
- **Alpha.12 未在 Android 模拟器或真实 Android 设备运行**；真实 Android 设备未验证（无设备）；`dist/` arm64 APK 仅构建+静态校验。Alpha.11 历史 x86_64 审计模拟器 E2E（§5.4）仅历史，不覆盖 Alpha.12。
- 测试分布说明：Widget 测试使用 `test_helpers.dart` 的 `SyncCatalogRepository`（及 UI 测试自定义子类）同步执行目录读取，避免 FakeAsync 与 `Isolate.run` 卡顿；生产代码仍走异步 worker，并由 `workspace_library_test`/`core_integration_test` 等覆盖。

**历史 Alpha.11 最终结果（2026-12-19，`scripts/verify.sh --bench` exit 0；不是 Alpha.12 结果）**：

- Android bridge 静态校验与脚本 `bash -n` 通过；C++ Debug 构建成功；CTest wrapper 1/1；GTest 83/83（8 套件，`book_reader_test` 20）。
- `flutter gen-l10n` 成功；`flutter analyze` No issues found；Flutter 218/218（实际 **20** 个测试文件；旧文档记录的“21 个测试文件”为历史误差；`reader_ui_test` 36，含 UI 审查收尾 15 个聚焦测试）。
- 独立 UI 审查 `ses_d716b6403ffeliCNKsw6H5jLSO` 全部 P1/P2/P3 修复已集成（详见 `ux.md` §3 与 Alpha.11 报告）。历史 Alpha.10（`1.0.0-alpha.10+10`，2026-12-19）`scripts/verify.sh` exit 0：GTest/CTest 63/63（7 套件）、analyze 零问题、Flutter 86/86、bridge 通过。

### 1.1 C++ 测试分布（`packages/meowo_core/native/tests/`；Alpha.12 最终 86 用例/8 套件）

| 文件（Alpha.12 用例数） | 覆盖 |
|---|---|
| `workspace_test.cpp`（**21**；Alpha.11 为 18） | 文档生命周期/文件夹/批量/回收站、设置/搜索/目录重建、标题 UTF-8 安全截断、只读第二实例、旧工作区归档、快照导出与覆盖保护、非法 UTF-8/深层 JSON/序列化错误码、严格字段类型与 NUL 路径、同句柄并发 invoke、忙碌探测不归档、worker 不创建/归档、归档含 journal 与失败回滚、purge/empty_trash 删除失败保留 catalog/文件、损坏文档保留 catalog 元数据、只读目录/WAL 文档读取、导出目标拒绝目录/符号链接与相对路径、发布失败保留旧目标与 no-replace；**Alpha.12 新增 3 用例**：只读目录下 worker 打开回退严格只读（读取/提取可用、写操作 `workspace_read_only`、不改文件/不产生 `-wal/-shm`/不归档）、可写工作区 worker 仍可写、缺失/损坏/缺失 documents/被占用工作区保留错误码且不创建/归档 |
| `document_store_test.cpp`（7） | 实体批次保存/更新/删除、顺序不变量、层上限、分页/无限页/非 book 禁笔记页、畸形请求、正文编辑与搜索、损坏 schema/元数据/行数拒绝、缺失顺序 ID 与严格类型批次原子拒绝（维度/索引/引用/点） |
| `asset_store_test.cpp`（6） | 5 MiB 流式写入/提取逐字节校验、引用保护（元素与 Markdown 链接）、512 MiB 超限拒绝、目录/FIFO/设备源拒绝与 0 字节文件、提取保留已有目标并拒绝特殊目标/损坏清理（`asset_corrupt` 正/负路径：正常提取与元数据不一致拒绝并保留旧目标、清理临时文件）、并发写引用与 delete_asset 原子性 |
| `book_import_test.cpp`（11） | PDF 探测/导入/搜索/SVG 渲染、5 MiB 源流式校验、>128 MiB 元数据回退、EPUB 固定页与源保留、Markdown 导入、书籍源页不可变/笔记页插入、加密 PDF 密码与回退、目录/FIFO/非法 UTF-8/错误字段类型拒绝、按内容识别 PDF/EPUB 与非法 pageIndexes、源页正文/textContent 拒绝但批注元素允许 |
| `book_export_test.cpp`（11） | 源页矢量几何与去文字层、矢量笔迹/高亮路径、旋转裁剪页叠加层/笔迹方向、普通页叠加层在笔迹下、PNG 回退方向、笔记页实际页码、无限画布 region 偏移、缺失叠加层警告、覆盖/取消/进度、非法范围、特殊目标拒绝/取消保留已有目标/参数校验/无效叠加层警告 |
| `mupdf_import_test.cpp`（3） | 长 UTF-8 标题/作者（>512 字节）不截断码点、owner-only 加密标记 encrypted 并回退 raster、Unicode 输出目录/进度文件 |
| `mupdf_export_test.cpp`（7） | 可见注释/表单外观压平、空叠加层警告（核心导出+直接 builder）、直接 builder 页内取消不产生目标、损坏源回退存储 PNG、最后一页取消不覆盖已有目标、重复矢量导出缓冲/堆增长回归（glibc） |
| `book_reader_test.cpp`（20，Alpha.11 新增，Alpha.12 保留） | 嵌套/中文 UTF-8/外部/无目标/有界 outline 与环检测/深度 32/节点上限、`outline_load_failed` 与真实无目录空数组；旋转+CropBox+UserUnit 文本 quad/链接 rect display 坐标顺序；EPUB/加密/大源/缺失/损坏源不可用原因且不尝试密码；阅读参数严格性（1..8 互异严格整数、bool/浮点/字符串/重复/越界/空/超 8、query UTF-8/NUL/空白/超长/缺省、offset/prefix、非法 book_json、textContent 类型/UTF-8/256 KiB/省略保留/读取防御）；页 JSON 4 MiB/字符/链接上限与 `text_layer_too_large`/`page_reader_failed` 失败继续；搜索跨行/大小写/全角/跨页不匹配/取消与临时清理/200 vs 201 截断/畸形内容流单页失败；`list_settings` prefix/offset/500/501/排序/严格类型；`sort=opened` 与 NULL/同值稳定序；`annotationCount`/`textContent` 读写；只读与 worker 模式成功且无工作区创建/脏数据 |
| `helpers.cpp` | 测试 PDF/加密 PDF/PNG 夹具、MuPDF 渲染/文本/内容采样、流式资产比对、测试 DB 元数据/书籍 JSON 修改 |
| `bench.cpp` | 500 页打开/加载、20k 笔迹保存/加载、单元素保存平均耗时、64 MiB 资产写/读、峰值 RSS |
| `stress_pdf.cpp` | 大 PDF 导入/首屏/矢量渲染/导出耗时与峰值 RSS（配合 `scripts/stress_large_pdf.sh`） |

> `meowo_core_tests` 单个可执行包含 **8 套件共 86 个 GTest 用例**（21+7+6+11+11+3+7+20）；`ctest` 通过 `meowo_core_tests` 包装器运行（wrapper 1/1 通过）。Alpha.12 最终 86/86；Alpha.11 历史为 83/83（18+7+6+11+11+3+7+20）。

### 1.2 Dart 测试分布（`apps/meowo/test/`；Alpha.12 最终 **278/278，23 个测试文件**）

**Alpha.12 新增/扩展覆盖**：

| 文件 | Alpha.12 覆盖 |
|---|---|
| `study_geometry_test.dart`（新增） | `shapePolyline` 4 类精确点/闭合/箭头 retraced 与头长 clamp（短/长/反向/自定义命令行）；零宽高退化安全；双轴均小于最小 extent、非有限坐标、负/非法参数拒绝 |
| `study_controller_test.dart`（新增） | 形状作为普通 `StrokeElement` 持久化/撤销重做/退化拒绝/高亮激活时仍用笔色笔宽/只读/锁定隐藏层/book 源页批注；文本样式 clamp/非有限忽略/无变化/undo/只读/markdown 保留/损坏几何修复（页面与无限画布）；正文样式 clamp/guard（infinite、book 源页 `body_no_book_source`、book 笔记页可改、无 body、只读）；additive 点选切换/空白保留/套索并集/全选跳过隐藏锁定/只读；6 向对齐/旋转图片 visualBounds/3+ 分布（含重叠负间隙）/z-order 同层重排与撤销/只读/book 源页；页面背景同值/源页拒绝/笔记页/infinite/undo/summary 同步/只读；缩略图按页选择性失效与在途陈旧结果；`openAsset` 异步/唯一安全路径/错误传播/只读/dispose/并发；`extractAssetAsync` 未调用同步 API |
| `study_ui_test.dart`（新增） | 形状工具栏（kind 菜单/颜色/宽度/唯一 pt 文本/隐藏压力曲线/44dp 目标）、360@200% 与只读禁用、画布 live 预览 4 类 + 退化取消 + 右键/pinch/palm 取消 + 切页按页身份取消 + 缩放自适应最小长度；additive 按钮/Shift+Ctrl+Meta 点击/pointer-down 抖动/套索并集/全选；排列菜单计数禁用与执行/撤销；只读选择可用但写类禁用；文本样式对话框应用/取消/裁剪/只读/语义/滚动/横屏 200%/溢出提示/透明度 0..1 与 0% 往返；正文样式 Insert 菜单条件、标题 `bodyTextStyle` 与 book 源页/infinite 禁用/笔记页可用；页面背景入口（More/infinite/page tile）、对话框、源页/只读禁用、undo、页面瓦片缩略图刷新；对话框 await 后页面变化拒写；中文 smoke；Reader chrome 回归；SelectionBar 唯一 tooltip/360@200%；ARB 键存在断言 |
| `core_integration_test.dart`（扩展） | 真实 FFI `extractAssetAsync` 成功（字节/size/mime）、缺失 `asset_not_found`、目录/符号链接 `file_write_failed` 且不改目标；只读第二实例允许异步提取但写操作仍 `workspace_read_only` |
| `models_test.dart`（扩展） | `PageSummary.background` 解析/`copyWith(background:)`；`diffPage`/`estimateDiffWeight` 对非有限非法值保守 upsert/权重且 identity 零变更 |
| `performance_foundation_test.dart`（扩展） | `AssetImageCache` 在 limiter 槽内使用 `extractAssetAsync`（覆盖证明未调同步 `extractAsset`）、并发上限、stale 提取成功/失败不缓存不污染、dispose 等待在途提取后清理缓存目录 |
| `workspace_library_test.dart`（扩展） | 异步目录与同步结果一致（过滤/文件夹/查询/排序/回收站/收藏）；参数透传（trash/favorites/folderId/query/sort）；latest-wins 丢弃陈旧成功与错误；错误保留旧 docs/folders 并恢复；加载期间保留旧文档；只读工作区异步目录读取 |
| `library_ui_progress_test.dart`（扩展） | 空资料库首载显示 spinner；刷新期间保留旧卡片且不显示 spinner，完成后原子切换；`SyncCatalogRepository` 适配（保留 Alpha.11 的进度/排序/返回首帧测试） |
| `reader_controller_test.dart` / `test_helpers.dart`（扩展） | fake repository 补齐 `listDocumentsAsync`/`listFoldersAsync`/`extractAssetAsync`；`test_helpers.dart` 新增 `SyncCatalogRepository`（仅测试同步目录读取，生产异步 worker） |

**Alpha.11 历史测试文件（保留，Alpha.12 仍运行）**：`models_test`、`core_integration_test`、`editor_controller_test`、`workspace_controller_test`、`pdf_export_job_test`、`app_widget_test`、`l10n_test`、`audit_dart_fixes_test`、`audit_ui_canvas_test`、`audit_ui_dialog_test`、`audit_ui_editor_test`、`audit_ui_library_test`、`audit_ui_unit_test`、`reader_models_test`、`reader_controller_test`、`reader_integration_test`、`reader_ui_test`（Alpha.11 审查收尾 15 个聚焦测试，历史 36）、`performance_foundation_test`、`workspace_library_test`、`library_ui_progress_test`。Alpha.11 历史报告记录最终 **218/218 All tests passed**（实际 20 个测试文件；旧文档的“21 文件”为历史记录误差）。

测试不依赖网络、真实用户目录或外部 PDF 生成器；`packages/meowo_core/native/tests/fixtures/sample.epub` 与 `apps/meowo/test/fixtures/encrypted.pdf` 为已提交的小 fixture；C++ 测试中加密/注释 PDF/PNG 夹具由 `helpers.cpp` 运行时生成，不提交大 fixture。

## 2. 基准与压力测试

> 以下为 **Alpha.12 最终实测数据**（Release，Linux x64，本机，2026-12-20）；`scripts/verify.sh --bench` 与 `scripts/stress_large_pdf.sh` 均已运行且 exit 0。Linux 数值不替代 Android 真机性能验收。

### 2.1 核心基准：`scripts/verify.sh --bench` / `scripts/bench.sh`

Release 构建 `meowo_core_bench`（尊重 `MEOWO_MUPDF_ROOT`/`MEOWO_BENCH_BUILD`），在临时资料库中执行并打印 JSON。Alpha.12 最终结果：

| 指标（JSON 字段） | 结果 |
|---|---:|
| 创建 500 页（批量）`create_500_pages_ms` | 21.229504 ms |
| 打开 500 页文档 `open_500_page_doc_ms` | 2.806433 ms |
| 加载 500 页文档中的空页 `load_empty_page_in_500_doc_ms` | 0.271363 ms |
| 保存 20k 笔迹页（批量）`save_20k_strokes_ms` | 498.5224 ms |
| 加载 20k 笔迹页 `load_20k_strokes_ms` | 179.040113 ms |
| 保存单条元素平均 `save_single_element_avg_ms` | 5.96517038 ms |
| 写入 64 MiB 资产（流式）`add_64mib_asset_ms` | 131.469532 ms |
| 提取 64 MiB 资产（流式）`extract_64mib_asset_ms` | 26.465166 ms |
| 500 页后 RSS `rss_after_500_pages_mib` | 12.01171875 MiB |
| 20k 笔迹后 RSS `rss_after_20k_strokes_mib` / 峰值 `peak_rss_mib` | 144.5546875 MiB（含 20k 笔迹 JSON 夹具） |

判读：20k 笔迹单页加载/保存与 64 MiB 资产流式在处理时间内完成；峰值 RSS 主要来自基准进程同时持有完整 JSON 测试数据，而非核心拷贝。Android 真机数值仍需实测。另有 `apps/meowo/test/performance_foundation_test.dart` 的单元/微基准（信息性，非门禁阈值）。

### 2.2 大 PDF 压力：`scripts/stress_large_pdf.sh`

`gen_padded_pdf.py` 流式生成 2 页合法矢量 PDF（大注释填充），脚本总会重新构建 `meowo_stress_large_pdf` 并在独立临时资料库运行。Alpha.12 Release 运行（exit 0）：

| 场景 | 120 MiB 矢量 PDF | 329 MiB PDF |
|---|---:|---:|
| `source_bytes` | 125,830,077 | 344,982,461 |
| `import_ms` | 432.669085 | 1,102.388142 |
| `render_svg_ms` | 229.51688 | 0 |
| `get_page_ms` | 0.342246 | 0.240273 |
| `export_ms` | 221.438897 | 7.5389 |
| `exported_pages` | 2 | 2 |
| `pages` | 2 | 2 |
| `vector` | `svg` | `raster` |
| `vector_pages` | 2 | 0 |
| `vector_fallback_reason` | — | `large_source_raster` |
| `vector_page_available` | true（矢量页可用） | false |
| `fallback_pages` | 0 | 2 |
| `svg_bytes` | 7,895 | 0 |
| `output_bytes` | 3,754 | 12,697 |
| `peak_rss_mib`（`rss_after_import`/`rss_after_svg` 同） | 14.1796875 | 14.296875 |

这些是 Linux x64 进程峰值内存（核心在同一进程内）；证明源文件体积与峰值内存解耦，但不替代 Android 真机验证。

### 2.3 历史基准/压力（Alpha.11，2026-12-19，**不是 Alpha.12 结果**）

Alpha.11 历史：`create_500_pages_ms` 21.51、`open_500_page_doc_ms` 2.96、`load_empty_page_in_500_doc_ms` 0.29、`save_20k_strokes_ms` 528.60、`load_20k_strokes_ms` 177.36、`save_single_element_avg_ms` 5.97、`add_64mib_asset_ms` 124.07、`extract_64mib_asset_ms` 24.21、`rss_after_500_pages_mib` 12.02、峰值 RSS 144.65 MiB；压力 120 MiB 导入 454.46 ms/导出 224.71 ms/峰值 14.21 MiB，329 MiB 导入 1,266.36 ms/PNG 回退 7.71 ms/峰值 14.28 MiB。历史 Alpha.10 数据见历史报告。详见 [Alpha.11 报告](reports/2026-12-19-alpha11-reading-studio.md)。

## 3. 构建与静态校验

```bash
# 准备 MuPDF 1.26.3（Linux 静态库；默认需要 Android NDK，纯 Linux 可加 --skip-android）
scripts/build_mupdf.sh [--skip-android]
# 环境：MEOWO_MUPDF_ROOT（默认 .tools/mupdf/mupdf-1.26.3-source）、
#       MEOWO_MUPDF_CACHE_DIR / MEOWO_MUPDF_ARCHIVE / 可选 MEOWO_MUPDF_SHA256

# Linux
scripts/build_linux_app.sh      # 需 readelf；打包脚本递归复制非系统依赖并检查 ldd 未解析库
# 冒烟（超时退出 124 为正常）
SMOKE=$(mktemp -d); cd apps/meowo/build/linux/x64/release/bundle
MEOWO_LIBRARY="$SMOKE/library" timeout 8 ./meowo; echo $?

# Android arm64（需要 SDK/NDK 28.2.13676358/JDK 17+）
ANDROID_HOME=... JAVA_HOME=... scripts/build_android_apk.sh
# 或在构建后单独静态校验任一 APK：
ANDROID_HOME=... scripts/build_android_apk.sh --verify-only <apk>
# 脚本内部会执行 aapt dump badging + unzip 校验，不再手工只 head -5
```

Android APK 静态校验（`scripts/build_android_apk.sh` / `scripts/check_android_bridge.py`）检查：

- 包名 `app.meowo`；versionCode/versionName 与 `apps/meowo/pubspec.yaml` 一致（Alpha.12 实际为 versionCode `12` / versionName `1.0.0-alpha.12`）；`minSdk 31`、`targetSdk 36`、`compileSdk 36`（构建环境 Flutter 配置）；debug 证书签名。
- `native-code` **仅 `arm64-v8a`**；APK 的 `lib/` 条目全部位于 `lib/arm64-v8a/`；精确 `.so` 集合为 `libapp.so`、`libdartjni.so`、`libflutter.so`、`libmeowo_core.so`。
- `scripts/check_android_bridge.py` 静态断言 FileProvider 仅暴露 `cache/meowo-open`、authority 匹配、MethodChannel 方法/签名、进程级 FlutterEngine、SAF 实际显示名、脚本参数与路径约束。**静态校验不声称真机/模拟器运行通过。**

**当前 `dist/`（Alpha.12，本地构建，未 push/未发布；旧 Alpha.11 tar/apk 已移除）**：

- **Linux release bundle**：`dist/meowo-1.0.0-alpha.12-linux-x64.tar.gz`，**41,932,542 B**，SHA256 **`e57f6a360d91812a811831e79217071fcf90f20d1073e57aeb953e16e8e75303`**；顶层 `meowo-1.0.0-alpha.12-linux-x64/bundle/meowo`；`scripts/build_linux_app.sh` 成功；解压后 `timeout 8s bundle/meowo` 退出 124（正常超时）无崩溃，仅 Impeller OpenGLESSDF 后端提示与无害 GTK 光标主题消息；**非完整人工交互验收**。
- **Android arm64 release APK**：`dist/meowo-1.0.0-alpha.12-android-arm64.apk`，**32,342,950 B**，SHA256 **`91b71264c9be102b4cdf055e3da271fc0aef7436a18d8d0dd4a34144cc3883b3`**；包名 `app.meowo`，versionCode `12` / versionName `1.0.0-alpha.12`，minSdk 31 / targetSdk 36 / compileSdk 36，仅 `arm64-v8a`；`.so`：`libapp.so` 8,061,832 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,650,072 B（区别于 Alpha.11 的 11,649,320 B）；Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`；`scripts/build_android_apk.sh --verify-only` 通过。**仅构建 + 静态校验 + debug 签名（内部测试用，不能用于商店发布）；未安装运行；未在真实 Android 设备运行。**
- `dist/SHA256SUMS` 已更新为以上两项且 `sha256sum -c` 通过；`dist/README.md` 已重写为 Alpha.12；旧 Alpha.11/Alpha.10 二进制已移除（历史哈希/记录见 Alpha.11/Alpha.10 历史报告）；构建中间产物位于 `apps/meowo/build/`。

## 4. 真机手工验收清单

当前环境没有连接 Android 设备（`adb devices` 为空）。以下场景必须由负责人/测试者在真实设备执行并记录设备型号、Android 版本、笔型号、文件信息与结果。**Alpha.12 未在模拟器或真实 Android 设备运行；自动门禁/Widget 测试/静态校验不替代真机验收**。

### Android（arm64，Android 12+）
> 以下 1–12 为 Alpha.10 基线清单（仍适用于 Alpha.12 回归）；Alpha.11 历史阅读工作台补充清单见 `reports/2026-12-19-alpha11-reading-studio.md`/历史版本；Alpha.12 新功能补充清单见下。当前真实设备未验证。
1. 安装 `dist/meowo-1.0.0-alpha.12-android-arm64.apk`（debug 签名仅内部测试；或当前源码构建 APK）；首次启动进入空资料库；切换中文/英文、浅色/深色，重启后保持（`adb install -r ...`）。
2. 新建书页（A4 横/竖、各背景）→ 手写笔书写、压感、橡皮（像素/整笔、当前/全部图层）、撤销/重做；检查笔迹延迟与断触（记录 P95 目标 <50 ms）；确认高亮笔书写/重开不卡死（source-over）。
3. 钢笔/荧光笔/选择/移动/形状工具；双指缩放平移、单指翻页；活动笔书写时手掌/其他触控不应打断笔画（基础活动笔隔离）；文本框（Markdown 源码/预览）、页面正文、图片（裁剪/旋转/翻转）、附件（添加、引用保护、系统应用打开、无可用应用提示）。
4. 图层：新建至 5 层、显隐、锁定、透明度、排序、删除；跨页操作与自动保存指示；切页/后台/杀进程后重开数据完整；切页/切换标签前进行中的擦除/选择变换不丢失。
5. 返回键/系统返回：编辑器内返回先保存回资料库，保存失败阻止返回；按返回结束 Activity 后同进程重开资料库应保持可写（不出现误读只读横幅）；导入中不能被返回打断。
6. 导入约 120 MiB PDF：进度显示、打开（矢量页）、翻页与缩放、批注、保存后重开；监视内存与临时空间（矢量渲染需提取源 PDF 到临时文件）；确认源页可批注但正文不可编辑。
7. 导入约 329 MiB PDF：导入成功不 OOM；首屏 PNG 显示；批注；导出 PDF 报告 PNG 回退且文件可在系统/外部 viewer 打开；损坏 PDF/目录或不支持类型被拒绝。
8. 导入 >500 页 PDF：确认提示、取消/继续；导入 EPUB：固定页 PNG、原文保留、导出 PDF 回退报告；加密 PDF（含 owner-only）：密码缺失/错误/正确流程；导入 Markdown（非法 UTF-8/超限提示）。
9. 导出：当前页 PNG、`.meowo` 快照、自定义页码范围 PDF（含旋转/裁剪源页、笔记页、文字/图片/附件叠加方向、源页注释/表单外观压平）；通过 SAF 保存到 Downloads/云盘并在外部应用打开检查；覆盖确认与取消/导出中取消（取消后不残留 SAF 目标/临时文件）；重名文件显示实际 `(1)` 后缀文件名。
10. 多选批量收藏/移动/移入回收站/恢复/永久删除/清空回收站（搜索时确认数量仍为全部回收站）；文件夹三级、重命名、删除；文件夹内新建继承文件夹；搜索标题/正文/附件名/书籍提取文本；Alpha.12 异步目录加载期间旧卡片保留/错误恢复/只读工作区可用。
11. 第二实例/分屏/后台：应用切后台时保存；强制结束进程后已保存内容不丢（最多丢当前未提交笔画）；存储不足/只读目录失败提示（可选）；第二实例只读横幅且所有编辑入口禁用；只读目录/挂载下异步目录/提取仍可读但写被拒（如可构造）。
12. 无障碍/布局：系统字体放大 200% 不破版（资料库/编辑器/创建弹窗/图片/压感曲线/拉出菜单/新文本样式与背景对话框可滚动）、横屏/旋转保持页面可见、TalkBack 主要按钮/颜色/页面缩略图可读、外接键盘 Tab 焦点与快捷键（含方向键/缩放/撤销）。

### Alpha.12 Study Pro 补充手工验收（真实 Android 设备与模拟器均未执行）
1. 形状工具：激活 Shape，验证 kind 菜单 4 项/颜色/宽度显示，荧光笔工具激活时仍用笔色/笔宽；拖拽绘制直线/箭头/矩形/椭圆有 live 预览；过小拖拽取消（缩放自适应最小长度）；右键/额外触点/pinch/palm 取消；切工具/切页取消（切页按发起页身份，不向旧页提交）；只读禁用；book 源页可批注形状；保存/重开/撤销重做/PNG/PDF 导出形状方向正确；360 px/200% 工具栏可滚动且无溢出、44dp 目标/语义。
2. 文本/正文样式：单选文本出现 `selection-text-style`；对话框字号/行高/透明度（0..1 百分比）/颜色/对齐/预览/溢出提示/语义与 360@200%/横屏滚动；Apply 保留 Markdown 并保存/撤销，Cancel 不写；损坏几何修复不越页；只读/锁定/隐藏层拒绝；正文样式 Insert 菜单在 paged/book 笔记页有 body 时可用（标题 `bodyTextStyle`），infinite/book 源页禁用并提示 `body_no_book_source`；验证对话框打开期间切换页面/元素后不误写。
3. 多选与排列：Shift/Ctrl/Meta 与 additive 开关点选切换/空白保留；additive 套索并集不移除；全选跳过隐藏/锁定层、只读可全选；对齐 6 向（≥2，旋转图片按 visualBounds）、分布水平/垂直（≥3）、置顶/置底（仅同层，保留相对顺序，只读禁用）；撤销一次恢复整次排列；导出/重开保持顺序；不污染页面/图层顺序。
4. 页面背景：paged/book 笔记页 More 菜单、infinite 行按钮、页面导航瓦片菜单打开对话框并应用；book 源页禁用/拒绝 `book_source_immutable`；只读禁用；撤销/重做/保存/导出背景图案正确；不破坏插入笔记页 `insert-bg-*` 行为。
5. 异步资产/附件：图片并发加载/翻页不阻塞 UI；打开附件/文件选择无同名竞态，busy 防重复，失败本地化；只读工作区可打开附件/提取但写被拒。
6. 异步资料库目录：大资料库/搜索/筛选/排序/切文件夹/刷新不卡 UI；空库 spinner；已有卡片加载期间保留不闪空；快速连续操作只应用最后一次，旧成功/错误被丢弃；失败保留旧卡片并可刷新恢复；只读第二实例目录可用。
7. 缓存/性能：编辑/撤销/增删页后只刷新受影响页缩略图，其他页不闪；快速滚动缩略图不陈旧；导出/高亮/阅读工作台回归。
8. 记录设备型号/Android 版本/构建 SHA256/结果；未实测项保持未验证，不用自动测试或 Alpha.11 历史模拟器结果替代真机验收。

### Linux x64
1. 运行 `dist/meowo-1.0.0-alpha.12-linux-x64.tar.gz` 解压后的 `bundle/meowo`（或 `apps/meowo/build/linux/x64/release/bundle/meowo`）；空资料库、设置语言/主题、重启保持。当前仅做 8 秒无崩溃冒烟，完整交互验收未执行。
2. 资料库异步加载/搜索/筛选/排序/文件夹/多选/回收站；空库 spinner/刷新保留/错误恢复。
3. 编辑器：形状 4 类与预览/取消、文本/正文样式对话框、additive/套索并集/全选/对齐/分布/置顶置底、页面背景入口与撤销、图层/页面管理、自动保存与切换；返回资料库系统返回/退出拦截；右键不绘制。
4. 异步资产/附件打开：图片并发、附件系统打开 busy 与错误；唯一临时目录无同名覆盖（注意目前无自动清理）。
5. 只读目录/文件下的 worker：资料库目录与资产提取可读/可用，写操作提示只读；含 `-wal/-shm` 旁文件的只读目录按既有行为可能不可用（不得丢 WAL）。
6. 导出 PDF/PNG/.meowo：保存位置选择、覆盖确认、进度取消、结果报告；确认形状作为矢量笔迹导出、源文字转轮廓、注释外观保留、方向正确、取消保留旧目标。
7. 旧 Alpha 工作区自动归档提示；异常/边界字段、NUL 路径、符号链接/目录目标拒绝；保存失败阻止离开。
8. 阅读工作台回归（Alpha.11 历史清单仍适用）：打开未加密矢量 PDF 默认阅读模式、chrome/焦点、边缘点击与键盘/滚轮翻页、缩放重置/clamp、文本选择复制、书内搜索、目录/链接安全、Page Text、书签、页面导航/重排/删除确认/插入背景、资料库进度/Recently opened、360 px/200%。

## 5. 本机临时 Android 模拟器审计环境（2026-12-19 批准部署，可清理）

负责人于 2026-12-19 批准在本机部署 Android 模拟器用于并行审计与测试。以下资源均为**临时审计设施**，不属于产品依赖，审计/修复完成后可按本节清理；模拟器结果**不替代真实 Android 设备验收**。

**当前状态（2026-12-20）**：**Alpha.12 未使用模拟器**；Alpha.11 交付后两模拟器均已停止（主 `emulator-5554` 与中断后台 QA 会话 `ses_d7133847fffdreEVI1o7N0RIiI` 启动的第二个 `emulator-5556` AVD `meowo-audit-b`，`ANDROID_AVD_HOME=/tmp/opencode/alpha11-avd`），`adb devices` 为空，无 qemu/flutter_tester 残留。AVD 目录、系统镜像与 `/tmp/opencode` 下临时审计目录保留，可按 §5.2 清理。**§5.4 的 Alpha.11 x86_64 审计模拟器 E2E 仅为历史记录，不是 Alpha.12 结果；Alpha.12 无模拟器/真机运行结果。**

### 5.1 部署内容

| 项目 | 位置 / 值 |
|---|---|
| Android SDK / Emulator | `/home/mide/Android/Sdk`（Emulator 37.2.12，KVM `/dev/kvm` 可用） |
| 新增系统镜像 | `system-images;android-36;google_apis;x86_64`（约 4.3 GiB，位于 `$ANDROID_HOME/system-images/android-36/google_apis/x86_64`） |
| AVD 名称 | `meowo-audit`（Pixel 5 profile，Android 16 / API 36，x86_64） |
| AVD 根目录（仓库内 gitignored） | `/home/mide/local_playground/Meowo/.tools/android-avd`（`meowo-audit.ini` + `meowo-audit.avd/`，userdata 约 1.6 GiB） |
| ADB 设备 / 端口 | `emulator-5554`（console 5554，adb 5555）；1080×2340，440 dpi |
| 运行方式 | 无窗口、软件 GPU（`-gpu swiftshader`）、4 核 / 4 GiB RAM、`-no-snapshot` |
| 历史临时审计 APK | `/tmp/opencode/meowo-emulator/meowo-alpha9-emulator-x86_64.apk`、`meowo-alpha10-emulator-x86_64.apk`、`meowo-alpha11-emulator-x86_64.apk`（历史构建，不能用于验证 Alpha.12）；**无 Alpha.12 模拟器 APK** |
| 日志/截图/PID | `/tmp/opencode/meowo-emulator/`（`emulator.log`、`emulator.pid`、`shots/`、`alpha10-shots/`、`alpha11-shots/`）与 `/tmp/opencode/emulator-qa/`（含 `FINDINGS.md` 与截图/日志） |
| 并行审计临时产物 | `/tmp/opencode/audit-*/`（各审计子任务临时探针） |
| 额外本地构建产物 | `.tools/mupdf/mupdf-1.26.3-source/build/android-x86_64/obj/local/x86_64/*.a` 与 `/tmp/opencode/meowo-emulator/{core-x86_64,app-src}` |

启动命令（复现/重启用）：

```bash
export ANDROID_HOME=/home/mide/Android/Sdk JAVA_HOME=/usr/local/android-studio/jbr
export ANDROID_AVD_HOME=/home/mide/local_playground/Meowo/.tools/android-avd
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/emulator:$PATH"
mkdir -p /tmp/opencode/meowo-emulator
nohup emulator -avd meowo-audit -no-window -no-audio -no-boot-anim -no-snapshot \
  -gpu swiftshader -memory 4096 -cores 4 -netdelay none -netspeed full \
  > /tmp/opencode/meowo-emulator/emulator.log 2>&1 &
echo $! > /tmp/opencode/meowo-emulator/emulator.pid
adb wait-for-device
adb shell getprop sys.boot_completed   # 等待返回 1
```

### 5.2 清理步骤（审计完成后执行，仍有效）

```bash
export ANDROID_HOME=/home/mide/Android/Sdk JAVA_HOME=/usr/local/android-studio/jbr
export ANDROID_AVD_HOME=/home/mide/local_playground/Meowo/.tools/android-avd
export PATH="$ANDROID_HOME/platform-tools:$ANDROID_HOME/cmdline-tools/latest/bin:$PATH"

adb -s emulator-5554 emu kill || kill "$(cat /tmp/opencode/meowo-emulator/emulator.pid 2>/dev/null)" 2>/dev/null || true
sleep 2
avdmanager delete avd -n meowo-audit || true
rm -rf "$ANDROID_AVD_HOME"
sdkmanager --uninstall "system-images;android-36;google_apis;x86_64"
rm -rf /tmp/opencode/meowo-emulator /tmp/opencode/emulator-qa /tmp/opencode/audit-* /tmp/opencode/alpha11-avd /tmp/opencode/alpha11-qa
rm -rf /home/mide/local_playground/Meowo/.tools/mupdf/mupdf-1.26.3-source/build/android-x86_64
rm -f ~/.android/modem-nv-ram-5554 ~/.android/emu-last-feature-flags.protobuf ~/.android/emu-update-last-check.ini
# 可选：无其他模拟器时停止 adb
# adb kill-server
pgrep -af qemu-system || true
```

清理判定：无 `qemu-system-*` 进程、AVD 目录与系统镜像已删除、`/tmp/opencode` 审计临时文件已删除；SDK 中仅保留原有的 `emulator`/`platform-tools`/`build-tools`/`platforms`/`ndk`。若清理系统镜像时提示其他 AVD 正在使用，先确认没有其他 AVD 依赖该镜像。不要误删 `dist/`、构建产物或仓库文件。

### 5.3 模拟器 E2E 基线与 Alpha.10 x86_64 复测结果（历史；Alpha.10）

2026-12-19 先用审计前 x86_64 基线 APK 跑 E2E（历史证据 `/tmp/opencode/emulator-qa/FINDINGS.md`），发现高亮笔卡死、附件打开失败、返回重开误只读、200%/横屏布局截断、SAF 重名显示旧名、复数/tooltip/源页提示等问题。修复后使用由 Alpha.10 源码构建的 x86_64 审计 APK（versionCode 10 / versionName 1.0.0-alpha.10）在保留 AVD `meowo-audit` 复测；截图/XML 证据在 `/tmp/opencode/meowo-emulator/alpha10-shots/`（01..25）。关键通过：高亮 source-over 绘制/重开/force-stop 像素一致；附件 FileProvider 打开系统 chooser；返回后同进程重开保持可写；SAF 连续同名文件实际名 `... (1).png`/`.meowo`。未在修复后模拟器复测：旋转/200%/横屏、复数/tooltip/只读入口/源页提示、PDF 重名报告 UI、完整 SAF 取消/云盘/system viewer、压感/延迟/完整掌拒、源页 PDF 批注/导出回归。复测后模拟器已停止，无残留。**仅历史 Alpha.10，不适用于 Alpha.11/Alpha.12。**

### 5.4 Alpha.11 x86_64 审计模拟器 E2E（2026-12-19；历史，非 Alpha.12 证据）

- 环境：保留 AVD `meowo-audit`（Android 16 / API 36，x86_64，1080×2340）；临时审计 APK `/tmp/opencode/meowo-emulator/meowo-alpha11-emulator-x86_64.apk`（46,118,247 B，SHA256 `e100527c917340cf62082250b29e8d2ce9f768a5236ab05a51946997190368fa`，versionCode 11 / versionName 1.0.0-alpha.11，由 Alpha.11 同源码构建，**不在 `dist/`**）；证据 `/tmp/opencode/meowo-emulator/alpha11-shots/`（01..38 png/xml）；受控测试 PDF `/tmp/opencode/meowo-emulator/alpha11-reader-test.pdf`（3 源页、文本、内部/外部链接、嵌套目录）；停止日志 `kill-alpha11.log`（主模拟器）与 `kill-alpha11-b.log`（第二个 AVD）。
- **实测通过的关键流程（Alpha.11 历史）**：PDF 导入后直接进入阅读模式（隐藏 tabs/编辑栏），中心点击显隐 chrome，右侧边缘点击翻页；书内搜索 `Quantum` 显示 3 个命中分组并可跳转/黄色 live 高亮；目录 `Chapter One`/`Chapter Two`/`Nested Section` 导航；书签 Add/Remove、编辑标签保存 `Reading Start`、Bookmarked 过滤；Annotate 中 Text select 选中 `selectable` 显示高亮/手柄/Copy 条，Copy 后显示 `Copied` 且系统剪贴板含 `selectable`；Page Text 显示提取文本与 `Copy all`；Pages 导航跳转/过滤/计数/插入笔记页（Ruled + At end 生成第 4 页）、Duplicate 第 5 页、Delete page 确认对话框后取消；第 1 页内部链接跳第 2 页；第 2 页外部链接打开应用内安全弹窗（不启动浏览器）并可 Copy；返回资料库显示作者/`Continue reading: Page 2 of 5`；Sort 菜单含 Recently updated/opened/created/Title A–Z；force-stop 冷启动保留 5 页与进度 `Page 5 of 5`，点击卡片恢复阅读模式第 5 页；从 launcher monkey 同进程重开仍可写/无只读横幅/进度保留；logcat 无 FATAL/ANR/SIGSEGV/E/flutter/E/AndroidRuntime。
- **历史未复测项**：真实 Android arm64 真机（无设备）；`dist/` arm64 APK 仅构建+静态校验；拖拽重排手势（仅验证插入/复制/删除确认取消/过滤）、200%/横屏人工回归、PDF/PNG/.meowo 重名导出 UI、完整 SAF 取消/云盘/system viewer、压感/延迟/完整掌拒/arm64 性能/长时间稳定性、源页 PDF 批注/导出回归；Linux 仅 8 秒冒烟；无 OCR。
- **停止与清理**：主 `emulator-5554` 与后台中断会话启动的第二个 `emulator-5556`（AVD `meowo-audit-b`）均已停止；`adb devices` 为空，无 qemu/flutter_tester/QA 脚本残留；AVD/系统镜像/临时目录保留（清理见 §5.2）。
- **上述所有内容仅适用于 Alpha.11**；Alpha.12 的新形状/样式/多选/背景/异步目录/只读 worker 均未在模拟器或真机执行。

## 6. 发布验收门槛与当前状态

- `scripts/verify.sh --bench` 全绿（含 `python3 scripts/check_android_bridge.py`）；Release 基准与 `scripts/stress_large_pdf.sh` 结果记录在 §2 与 Alpha.12 报告；Linux release 构建成功且 8 秒冒烟无崩溃；Android arm64 APK 构建成功并通过 `--verify-only` 静态校验（精确 arm64 `.so` 集合）；真机清单中标注“已验证”的项有设备/构建/SHA256/结果记录，未验证项明确列为限制，不得宣称完成；交付文档（计划、架构/格式/协议/UX/测试、README、AGENTS、报告、交接）已与代码/实测同步。
- 当前状态（2026-12-20）：**Alpha.12 `feat/alpha11-reading-studio` 基于 Alpha.11 `7fefdae`；版本 `1.0.0-alpha.12+12` / core `1.0.0-alpha.12`；已本地提交 `f79c07c`（core）、`409d2f2`（app），docs/release 为随后分支 HEAD 本地提交（未 push、未发布）**。`scripts/verify.sh --bench` exit 0（GTest 86/86、8 套件；Flutter 278/278、23 文件；`flutter analyze` 零问题；bridge/脚本检查通过）；Release 基准/压力已复测 exit 0；Linux 8 秒冒烟 exit 124 无崩溃；Android arm64 debug 签名 APK 已构建并通过 `--verify-only` 静态校验；`dist/` 已覆盖为 Alpha.12 且 `SHA256SUMS` 校验通过。**未验证**：真实 Android 真机、Alpha.12 模拟器、`dist/` arm64 APK 实机运行、Linux 完整人工交互验收。
