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

**Alpha.11 最终结果（2026-12-19，`scripts/verify.sh --bench` exit 0，Linux x64 本机）**：

- Android bridge 静态校验（`python3 scripts/check_android_bridge.py`）与脚本 `bash -n` 通过。
- C++ Debug 构建成功；CTest wrapper **1/1** 通过；完整 GTest 直接运行 **83/83 tests、8 suites**（新增 `book_reader_test.cpp` 20 用例 + 原有 7 套件 63 用例）。
- `flutter gen-l10n` 成功。
- `flutter analyze`：**No issues found**。
- Flutter 测试：**218/218 All tests passed**（21 个测试文件；`reader_ui_test.dart` 36 用例，含 UI 审查收尾 15 个聚焦测试）。
- 独立 UI 审查 `ses_d716b6403ffeliCNKsw6H5jLSO` 已完成，全部 P1/P2/P3 修复已集成（详见 `ux.md` §3 与 Alpha.11 报告）。

**历史 Alpha.10（`1.0.0-alpha.10+10`，2026-12-19，`scripts/verify.sh` exit 0）**：GTest/CTest 63/63（7 套件）、`flutter analyze` 零问题、`flutter test` 86/86、Android bridge 静态校验通过、脚本 `bash -n` 通过；仅描述 Alpha.10，已被 Alpha.11 最终结果取代。

### 1.1 C++ 测试分布（`packages/meowo_core/native/tests/`）

| 文件（用例数） | 覆盖 |
|---|---|
| `workspace_test.cpp`（18） | 文档生命周期/文件夹/批量/回收站、设置/搜索/目录重建、标题 UTF-8 安全截断、只读第二实例、旧工作区归档、快照导出与覆盖保护、非法 UTF-8/深层 JSON/序列化错误码、严格字段类型与 NUL 路径、同句柄并发 invoke、忙碌探测不归档、worker 不创建/归档、归档含 journal 与失败回滚、purge/empty_trash 删除失败保留 catalog/文件、损坏文档保留 catalog 元数据、只读目录/WAL 文档读取、导出目标拒绝目录/符号链接与相对路径、发布失败保留旧目标与 no-replace |
| `document_store_test.cpp`（7） | 实体批次保存/更新/删除、顺序不变量、层上限、分页/无限页/非 book 禁笔记页、畸形请求、正文编辑与搜索、损坏 schema/元数据/行数拒绝、缺失顺序 ID 与严格类型批次原子拒绝（维度/索引/引用/点） |
| `asset_store_test.cpp`（6） | 5 MiB 流式写入/提取逐字节校验、引用保护（元素与 Markdown 链接）、512 MiB 超限拒绝、目录/FIFO/设备源拒绝与 0 字节文件、提取保留已有目标并拒绝特殊目标/损坏清理、并发写引用与 delete_asset 原子性 |
| `book_import_test.cpp`（11） | PDF 探测/导入/搜索/SVG 渲染、5 MiB 源流式校验、>128 MiB 元数据回退、EPUB 固定页与源保留、Markdown 导入、书籍源页不可变/笔记页插入、加密 PDF 密码与回退、目录/FIFO/非法 UTF-8/错误字段类型拒绝、按内容识别 PDF/EPUB 与非法 pageIndexes、源页正文/textContent 拒绝但批注元素允许 |
| `book_export_test.cpp`（11） | 源页矢量几何与去文字层、矢量笔迹/高亮路径、旋转裁剪页叠加层/笔迹方向、普通页叠加层在笔迹下、PNG 回退方向、笔记页实际页码、无限画布 region 偏移、缺失叠加层警告、覆盖/取消/进度、非法范围、特殊目标拒绝/取消保留已有目标/参数校验/无效叠加层警告 |
| `mupdf_import_test.cpp`（3） | 长 UTF-8 标题/作者（>512 字节）不截断码点、owner-only 加密标记 encrypted 并回退 raster、Unicode 输出目录/进度文件 |
| `mupdf_export_test.cpp`（7） | 可见注释/表单外观压平、空叠加层警告（核心导出+直接 builder）、直接 builder 页内取消不产生目标、损坏源回退存储 PNG、最后一页取消不覆盖已有目标、重复矢量导出缓冲/堆增长回归（glibc） |
| `book_reader_test.cpp`（20，Alpha.11） | 嵌套/中文 UTF-8/外部/无目标/有界 outline 与环检测/深度 32/节点上限、`outline_load_failed` 与真实无目录空数组；旋转+CropBox+UserUnit 文本 quad/链接 rect display 坐标顺序；EPUB/加密/大源/缺失/损坏源不可用原因且不尝试密码；阅读参数严格性（1..8 互异严格整数、bool/浮点/字符串/重复/越界/空/超 8、query UTF-8/NUL/空白/超长/缺省、offset/prefix、非法 book_json、textContent 类型/UTF-8/256 KiB/省略保留/读取防御）；页 JSON 4 MiB/字符/链接上限与 `text_layer_too_large`/`page_reader_failed` 失败继续；搜索跨行/大小写/全角/跨页不匹配/取消与临时清理/200 vs 201 截断/畸形内容流单页失败；`list_settings` prefix/offset/500/501/排序/严格类型；`sort=opened` 与 NULL/同值稳定序；`annotationCount`/`textContent` 读写；只读与 worker 模式成功且无工作区创建/脏数据 |
| `helpers.cpp` | 测试 PDF/加密 PDF/PNG 夹具、MuPDF 渲染/文本/内容采样、流式资产比对、测试 DB 元数据/书籍 JSON 修改 |
| `bench.cpp` | 500 页打开/加载、20k 笔迹保存/加载、单元素保存平均耗时、64 MiB 资产写/读、峰值 RSS |
| `stress_pdf.cpp` | 大 PDF 导入/首屏/矢量渲染/导出耗时与峰值 RSS（配合 `scripts/stress_large_pdf.sh`） |

> `meowo_core_tests` 单个可执行包含 **8 套件共 83 个 GTest 用例**（18+7+6+11+11+3+7+20）；`ctest` 通过 `meowo_core_tests` 包装器运行（wrapper 1/1 通过）。Alpha.11 完整 GTest 直接运行 **83/83** 通过。

### 1.2 Dart 测试分布（`apps/meowo/test/`，21 文件共 218 用例全部通过）

| 文件（用例数） | 覆盖 |
|---|---|
| `models_test.dart`（17） | UUID/颜色、模型 JSON 往返、`annotationCount` 摘要解析默认/防御、压力曲线、几何/命中/像素擦除、图片裁剪/旋转、无限画布包围盒、页码范围/文件名/估算、`SaveBatch`/`diffPage` |
| `core_integration_test.dart`（6） | 真实 C ABI：资料库 CRUD/文件夹/批量/回收站/搜索、实体批次与快照、资产流式与引用、PDF/Markdown 导入、SVG、PDF 导出、只读第二实例；阅读 ops/`annotationCount`/`textContent` 断言 |
| `editor_controller_test.dart`（10） | 笔画保存/撤销/重做、像素/整笔擦除、图层限制与持久化、选择移动/复制/粘贴/多边形/微移、文本/正文/图片/附件、页面增删复制与历史、书籍源页/笔记页（含默认阅读模式/手型工具）、保存失败保留、重命名/压感曲线/只读守卫、插入页后缓存页索引修正 |
| `workspace_controller_test.dart`（3） | 导入流程与状态复位、筛选/文件夹/排序/偏好/快照、只读工作区拒绝导入 |
| `pdf_export_job_test.dart`（4） | 叠加层准备+矢量导出+进度+覆盖保护、取消、无限画布 region、页面/叠加层 PNG 编码 |
| `app_widget_test.dart`（7） | 新建并打开编辑器（真实核心）、手机 360 px 无溢出、画笔拖动提交/撤销、选择移动/复制/删除/撤销、语言/主题切换、只读第二实例 UI、资料库多选/移入回收站/清空回收站 |
| `l10n_test.dart`（1） | 中英 ARB 键集合一致、非空 |
| `audit_dart_fixes_test.dart`（14） | 编辑后删页 pending 清理与撤销、`SaveBatch.deletePage` 持久层清理、历史权重、goToPage 失败保持原页、实时擦除/选择变换跨页提交、页缓存 16 LRU、隐藏层显示后加载图片、只读仓库拦截 worker 写操作、disposed 编辑器拒绝修改/flush、超大页码/共线多边形/多片段擦除、无效模型 JSON 跳过/旋转视觉边界、`PageThumbnailCache` 错误与 epoch、`BookVectorCache` 恢复 retired、`PdfExportJob` 防重入/销毁 |
| `audit_ui_canvas_test.dart`（3） | 短横屏分页 fit 边距、笔/高亮 source-over 像素校验、旋转/resize 重新居中 |
| `audit_ui_dialog_test.dart`（5） | 文本输入空值校验/聚焦全选、UTF-8 字节限制、压感曲线横屏与键盘、Markdown 宽屏实时预览、图片编辑 200%/旋转 |
| `audit_ui_editor_test.dart`（6） | Tab 焦点遍历后快捷键可用、页总览无 Material 断言与单复数、200% 只读横幅、图层 tooltip/只读隐藏菜单、右键/多指不产生笔画、200% 底栏缩放/粗细 |
| `audit_ui_library_test.dart`（6） | 返回资料库搜索框同步、搜索时清空回收站计数、只读回收站隐藏清空/卡片操作、文件夹内新建继承文件夹、200% 竖/横屏空状态与创建弹窗、200% 卡片收藏/菜单不重叠与单复数 |
| `audit_ui_unit_test.dart`（5） | 错误码映射/未知错误保留详情、PDF 中英文警告映射、单复数文案、`truncateUtf8`/输入格式化、ARB 键与占位符一致 |
| `reader_models_test.dart`（17，Alpha.11） | TextQuad 旋转/退化/共线几何与包含/距离、非法/非有限 JSON 拒绝；嵌套 outline/页文本/搜索结果往返与缺省默认、错误类型/越界拒绝、outline 深度与 5000 节点限制；`reading.<id>` 128 B/页索引/坏 JSON、书签 label 标量/字节限制、坏 JSON/重复/40 条上限/4096 B；`annotationCount` 缺省/解析/clamp/copyWith、`textContent` 解析/保留/不回写；`diffPage` body/identity 与零变更快路径 |
| `reader_controller_test.dart`（25，Alpha.11） | reader info 懒加载/去重/缓存/refresh/dispose；页文本±1 预取/过期 generation/失败记录/LRU 12/保护当前页/`vector_unavailable` 静默不可用；文本选择跨行/反向/清除/只读允许；书内搜索 generation/笔记页源页映射/导航/保存失败/非书/dispose；页面重排最小 pageOrder batch/undo-redo/保存失败/book 仅笔记页且源序保护/只读拒绝；书籍默认阅读模式+续读回退/写失败不阻塞/只读不写；书签损坏解码/cap 40/label 限制/失败回滚/孤儿清理/撤销恢复/readOnly 拒绝；实时擦除 annotationCount 同步/结构操作一致；异步 refresh 旧结果忽略；删书签页恢复 |
| `reader_integration_test.dart`（12，Alpha.11） | `collectListSettingsPages` 分页/offset/空页/单页/畸形/重复 key/不前进/上限 1000 页/错误传播；真实 FFI `listSettings` >500（505 条边界）与严格页边界；真实 FFI 阅读器 ops/settings/`annotationCount`/`textContent`；outline/链接解析；加密 raster 书稳定不可用错误；真实 FFI EditorController 阅读资源/选择/搜索/书签/续读；真实 FFI 页面重排持久化 |
| `reader_ui_test.dart`（**36**，Alpha.11） | 阅读错误码本地化（含 `outline_load_failed`/`source_open_failed`/`source_unavailable`/`text_layer_too_large`/`page_reader_failed`/书签码）；阅读模式隐藏 tabs/编辑栏、chrome 切换/边缘翻页/返回键恢复 chrome；文本选择独立 `text-selection-bar`/复制/Ctrl+C/清除；只读阅读选择/复制/搜索/目录可用但禁写；搜索底表 debounce/高亮/导航/空态/不可用说明不含 OCR；目录展开/导航/外部链接复制弹窗与画布链接安全；Page Text 复制全部/空态/复制失败内联；书签切换反馈/标签编辑/跳转/删除/上限错误；页面导航跳转/过滤/插入背景选项（Blank/Ruled/Grid/Dotted）/仅笔记页重排/只读禁用/删除确认/滚动到远页；静态 Picture 不因重命名/保存元数据重录且编辑会更新；Ctrl+滚轮缩放/缩放后滚轮平移/fit 翻页节流；阅读模式跨页保留缩放并禁用边缘翻页；键盘快捷键；书籍更多菜单；canvas dispose 清文本选择；ARB 键与 `pageTileSemantic` 占位符元数据；360 px/200% 适配；**UI 审查收尾 15 个聚焦测试**：切 tab/控制器重置缩放、paged 平移/缩放 clamp、反向/点词选择手柄拖动、隐藏 chrome `ExcludeFocus`、Space 仅画布焦点、导航键忽略重复/不覆盖聚焦按钮、缩放后手型点击 chrome/链接、链接命中仅 reader mode 书籍可见区、保存失败 chip/SnackBar/重试与失败导航不撒谎、删除确认、插入背景、Page Text 复制失败内联、深层目录缩进 6×16 px 上限、单复数安全语法、错误映射与 `pageTileSemantic` 占位符 |
| `performance_foundation_test.dart`（29，Alpha.11） | `PageThumbnailCache` 真 LRU/触摸/`clear` 在途结果/错误传播/非法容量/缺失 peek/并发去重/按键失效与 generation；`BookVectorCache` 容量边界/同 key 去重/dispose 丢弃/陈旧失败不污染重试/临时错误重试/retired 恢复；`AssetImageCache` 并发限流/load 重试保留/陈旧排队任务丢弃/优雅 dispose/临时目录清理/pin 跨淘汰/并发 lease/retired 计时器取消/真实失败缓存；`plainTextFromMarkdown` 正则提升输出保持一致；`paintStrokeElement`/`paintStroke` 边界与像素一致；信息性微基准（仅记录，不作门槛） |
| `workspace_library_test.dart`（8，Alpha.11） | `reading.*` 前缀加载/畸形跳过/读失败；只读工作区加载进度；`LibrarySort.opened` 经 search/filter/sort 映射与 `last_opened` 排序；重开/激活已有 tab 更新最近打开顺序而不替换控制器；`showLibrary` 在导航后刷新进度；purge 仅成功后清理 reading/bookmarks、trash/restore 保留；purge 清理设置失败仍成功；陈旧 in-flight 进度加载不复活已 purge 进度 |
| `library_ui_progress_test.dart`（4，Alpha.11） | 书籍卡片作者与有效进度显示、无效/缺失进度隐藏；长作者+进度在 360 px/200% 适配；排序菜单 Recently opened 且搜索保留排序；返回资料库首帧应用新鲜进度 |

> 合计 **218** 个 Flutter 用例（21 个测试文件，含 UI 审查新增 15 个）；最终 `scripts/verify.sh --bench` 中全部通过。

测试不依赖网络、真实用户目录或外部 PDF 生成器；`packages/meowo_core/native/tests/fixtures/sample.epub` 与 `apps/meowo/test/fixtures/encrypted.pdf` 为已提交的小 fixture；C++ 测试中加密/注释 PDF/PNG 夹具由 `helpers.cpp` 运行时生成，不提交大 fixture。

## 2. 基准与压力测试

> 以下为 **Alpha.11 最终实测数据**（Release，Linux x64，本机，2026-12-19）；`scripts/verify.sh --bench` 与 `scripts/stress_large_pdf.sh`（`MEOWO_STRESS_BUILD=$PWD/packages/meowo_core/native/build-stress MEOWO_STRESS_BUILD_TYPE=Release`）均已重新运行且 exit 0。Android 真机数值仍需实测；Linux 数值不替代真机性能验收。

### 2.1 核心基准：`scripts/verify.sh --bench` / `scripts/bench.sh`

Release 构建 `meowo_core_bench`（尊重 `MEOWO_MUPDF_ROOT`/`MEOWO_BENCH_BUILD`），在临时资料库中执行并打印 JSON。Alpha.11 最终结果：

| 指标（JSON 字段） | 结果 |
|---|---:|
| 创建 500 页（批量）`create_500_pages_ms` | 21.51 ms |
| 打开 500 页文档 `open_500_page_doc_ms` | 2.96 ms |
| 加载 500 页文档中的空页 `load_empty_page_in_500_doc_ms` | 0.29 ms |
| 保存 20k 笔迹页（批量）`save_20k_strokes_ms` | 528.60 ms |
| 加载 20k 笔迹页 `load_20k_strokes_ms` | 177.36 ms |
| 保存单条元素平均 `save_single_element_avg_ms` | 5.97 ms |
| 写入 64 MiB 资产（流式）`add_64mib_asset_ms` | 124.07 ms |
| 提取 64 MiB 资产（流式）`extract_64mib_asset_ms` | 24.21 ms |
| 500 页后 RSS `rss_after_500_pages_mib` | 12.02 MiB |
| 20k 笔迹后 RSS `rss_after_20k_strokes_mib` / 峰值 RSS | 144.65 MiB（含 20k 笔迹 JSON 夹具） |

判读：20k 笔迹单页加载/保存与 64 MiB 资产流式在处理时间内完成；峰值 RSS 主要来自基准进程同时持有完整 JSON 测试数据，而非核心拷贝。Android 真机数值仍需实测。另有 `apps/meowo/test/performance_foundation_test.dart` 的单元/微基准（信息性，非门禁阈值）。

### 2.2 大 PDF 压力：`scripts/stress_large_pdf.sh`

`gen_padded_pdf.py` 流式生成 2 页合法矢量 PDF（大注释填充），脚本总会重新构建 `meowo_stress_large_pdf` 并在独立临时资料库运行。Alpha.11 Release 重跑命令：`MEOWO_STRESS_BUILD=$PWD/packages/meowo_core/native/build-stress MEOWO_STRESS_BUILD_TYPE=Release scripts/stress_large_pdf.sh`（exit 0）：

| 场景 | 源大小 | 导入 | SVG 渲染 | 导出 | 输出 / 页 / 矢量 | 回退 | 峰值 RSS |
|---|---:|---:|---:|---:|---|---|---:|
| 120 MiB | 125,830,077 B | 454.46 ms | 232.43 ms | 224.71 ms | 3,754 B / 2 页 / `svg`、`vector_pages=2` | 0 | 14.21 MiB |
| 329 MiB | 344,982,461 B | 1,266.36 ms | 0 | 7.71 ms | 12,697 B / 2 页 / `raster`、`vector_pages=0` | `fallback_reason=large_source_raster`，`fallback_pages=2` | 14.28 MiB |

这些是 Linux x64 进程峰值内存（核心在同一进程内）；证明源文件体积与峰值内存解耦，但不替代 Android 真机验证。

**历史 Alpha.10 基准/压力（2026-12-19，已被上表取代）**：create 500 pages 20.27 ms；open 2.45 ms；load empty 0.37 ms；save 20k strokes 502.74 ms；load 20k 179.44 ms；save single avg 5.41 ms；add 64 MiB 130.43 ms；extract 64 MiB 25.84 ms；RSS 500 pages 11.83 MiB；20k strokes / peak 144.54 MiB；120 MiB 压力导入 430.41 ms/导出 226.49 ms/RSS 16.10 MiB；329 MiB 导入 1216.71 ms/PNG 回退 8.82 ms/RSS 16.27 MiB。详见历史加固报告。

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
- 包名 `app.meowo`；versionCode/versionName 与 `apps/meowo/pubspec.yaml`（Alpha.11 为 `1.0.0-alpha.11+11`）一致；`minSdk 31`、`targetSdk 36`（构建环境 Flutter 配置）；debug 证书签名。
- `native-code` **仅 `arm64-v8a`**；APK 的 `lib/` 条目全部位于 `lib/arm64-v8a/`；精确 `.so` 集合为 `libapp.so`、`libdartjni.so`、`libflutter.so`、`libmeowo_core.so`。
- `scripts/check_android_bridge.py` 静态断言 FileProvider 仅暴露 `cache/meowo-open`、authority 匹配、MethodChannel 方法/签名、进程级 FlutterEngine、SAF 实际显示名、脚本参数与路径约束。**静态校验不声称真机/模拟器运行通过。**

**当前 `dist/`（Alpha.11，本地构建，未发布/未 push；旧 Alpha.10 二进制已移除）**：

- **Linux release bundle**：`dist/meowo-1.0.0-alpha.11-linux-x64.tar.gz`，**41,905,097 B**，SHA256 **`b1a7615b085bd4ecf66b12ec4ac9b8f6827bb663f4c64fc170861bf94ad79ea4`**；顶层 `meowo-1.0.0-alpha.11-linux-x64/bundle/meowo`；`scripts/build_linux_app.sh` 成功；解压 bundle 8 秒冒烟 `exit 124`（正常超时）无崩溃，日志仅 Impeller OpenGLESSDF 后端提示与无害 GTK cursor theme 提示。
- **Android arm64 release APK**：`dist/meowo-1.0.0-alpha.11-android-arm64.apk`，**32,275,446 B**，SHA256 **`57b568ae419dfe18861e43bf14e3d1132445de758153276cf86d24484d1108d2`**；包名 `app.meowo`，versionCode `11` / versionName `1.0.0-alpha.11`，minSdk 31 / targetSdk 36，仅 `arm64-v8a`；`.so`：`libapp.so` 7,996,296 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,649,320 B；Android Debug 证书 SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`；`scripts/build_android_apk.sh --verify-only` 静态校验通过。**对 `dist` arm64 APK 仅构建 + 静态校验 + debug 签名（内部测试用，不能用于商店发布）；未在真实 Android 设备运行。另用同源码构建的临时 x86_64 审计 APK 在 x86_64 模拟器完成关键阅读流程 E2E（见 §5.4），非本 arm64 APK/非真机。**
- `dist/SHA256SUMS` 已更新为以上两项；`dist/README.md` 已更新为 Alpha.11；构建中间产物位于 `apps/meowo/build/`。文档/Alpha.11 打包提交 `cbea2ad`；最终交接回填提交为分支 HEAD 本地提交，不 push。

**历史 Alpha.10 产物（已被 Alpha.11 替换并移除）**：`dist/meowo-1.0.0-alpha.10-linux-x64.tar.gz`（41,669,160 B，SHA256 `83b22444119ca1d6fb18400b217491eb887535df0053aa8ac5dd0140e163fa6c`）与 `dist/meowo-1.0.0-alpha.10-android-arm64.apk`（31,853,354 B，SHA256 `e57eb534d309e8a2b052cfb855dc0b6f0a5aab3ea546eaf90ed65d44865b771e`，versionCode 10/versionName 1.0.0-alpha.10）；历史记录见 Alpha.10 报告。

## 4. 真机手工验收清单

当前环境没有连接 Android 设备（`adb devices` 为空）。以下场景必须由负责人/测试者在真实设备执行并记录设备型号、Android 版本、笔型号、文件信息与结果。**Alpha.11 已完成 x86_64 审计模拟器关键阅读流程 E2E（§5.4），但真实 Android 设备未运行/未验证**；自动门禁/UI widget 测试/静态校验不替代真机验收。

### Android（arm64，Android 12+）
> 以下 1–12 为 Alpha.10 基线清单（仍适用于 Alpha.11 回归）；Alpha.11 阅读工作台另见紧接其后的补充清单。当前真实设备未验证。
1. 安装 `dist/meowo-1.0.0-alpha.11-android-arm64.apk`（debug 签名，仅内部测试；或当前源码构建 APK）；首次启动进入空资料库；切换中文/英文、浅色/深色，重启后保持（`adb install -r ...`）。
2. 新建书页（A4 横/竖、各背景）→ 手写笔书写、压感、橡皮（像素/整笔、当前/全部图层）、撤销/重做；检查笔迹延迟与断触（记录 P95 目标 <50 ms）；确认高亮笔书写/重开不卡死（source-over）。
3. 钢笔/荧光笔/选择/移动工具；双指缩放平移、单指翻页；活动笔书写时手掌/其他触控不应打断笔画（基础活动笔隔离）；文本框（Markdown 源码/预览）、页面正文、图片（裁剪/旋转/翻转）、附件（添加、引用保护、系统应用打开、无可用应用提示）。
4. 图层：新建至 5 层、显隐、锁定、透明度、排序、删除；跨页操作与自动保存指示；切页/后台/杀进程后重开数据完整；切页/切换标签前进行中的擦除/选择变换不丢失。
5. 返回键/系统返回：编辑器内返回先保存回资料库，保存失败阻止返回；按返回结束 Activity 后同进程重开资料库应保持可写（不出现误读只读横幅）；导入中不能被返回打断。
6. 导入约 120 MiB PDF：进度显示、打开（矢量页）、翻页与缩放、批注、保存后重开；监视内存与临时空间（矢量渲染需提取源 PDF 到临时文件）；确认源页可批注但正文不可编辑。
7. 导入约 329 MiB PDF：导入成功不 OOM；首屏 PNG 显示；批注；导出 PDF 报告 PNG 回退且文件可在系统/外部 viewer 打开；损坏 PDF/目录或不支持类型被拒绝。
8. 导入 >500 页 PDF：确认提示、取消/继续；导入 EPUB：固定页 PNG、原文保留、导出 PDF 回退报告；加密 PDF（含 owner-only）：密码缺失/错误/正确流程；导入 Markdown（非法 UTF-8/超限提示）。
9. 导出：当前页 PNG、`.meowo` 快照、自定义页码范围 PDF（含旋转/裁剪源页、笔记页、文字/图片/附件叠加方向、源页注释/表单外观压平）；通过 SAF 保存到 Downloads/云盘并在外部应用打开检查；覆盖确认与取消/导出中取消（取消后不残留 SAF 目标/临时文件）；重名文件显示实际 `(1)` 后缀文件名。
10. 多选批量收藏/移动/移入回收站/恢复/永久删除/清空回收站（搜索时确认数量仍为全部回收站）；文件夹三级、重命名、删除；文件夹内新建继承文件夹；搜索标题/正文/附件名/书籍提取文本。
11. 第二实例/分屏/后台：应用切后台时保存；强制结束进程后已保存内容不丢（最多丢当前未提交笔画）；存储不足/只读目录失败提示（可选）；第二实例只读横幅且所有编辑入口禁用。
12. 无障碍/布局：系统字体放大 200% 不破版（资料库/编辑器/创建弹窗/图片/压感曲线/拉出菜单可滚动）、横屏/旋转保持页面可见、TalkBack 主要按钮/颜色/页面缩略图可读、外接键盘 Tab 焦点与快捷键（含方向键/缩放/撤销）。

### Alpha.11 阅读工作台补充手工验收（真实 Android 设备未执行；x86_64 审计模拟器关键流程见 §5.4）
1. 打开未加密矢量 PDF 书籍默认进入阅读模式（标签栏/app 顶栏隐藏），上下左右 chrome 安全区/返回/搜索/目录/书签/更多/翻页/进度/Annotate 可见；隐藏 chrome 后 `ExcludeFocus` 不参与键盘 Tab 遍历、点击/TalkBack 不误触、不被辅助技术读取；系统返回依次清文本选择、清搜索、恢复 chrome、退出并 flush。
2. 阅读手势与缩放：fit 页左右边缘点击翻页、中间点击切换 chrome、已缩放时禁用边缘翻页并保留跨页缩放；切换 tab/打开另一书籍时缩放重置不泄漏到另一文档；分页平移/缩放 clamp 页面不离开视口；双指 pinch 缩放/平移、`Ctrl/Cmd+滚轮` 指针处缩放、普通滚轮 fit 翻页节流/缩放后平移；缩放后手型点击仍可切换 chrome/激活链接；Space 仅在画布聚焦时翻页，PageUp/PageDown 等导航键忽略按住重复且不覆盖聚焦按钮；键盘 +/−/0/Ctrl+F/T/H/Esc；横屏/200% 布局不溢出。
3. 文本选择：书籍切 textSelect，点词/拖动跨行/反向选择、反向与点词手柄拖动方向正确、手柄/高亮只在 live overlay；`text-selection-bar` 预览+Copy/Clear，Ctrl+C 复制文本优先并提示；只读工作区可选可复制但不可编辑/写位置；翻页/切工具清除选择；导出（`.meowo`/PNG/PDF）不含选择/搜索/链接覆盖层。
4. 书内搜索：底表 autofocus，250 ms debounce/Enter、loading/空/错误重试/截断提示（超过 200）、按源页分组和笔记页页码映射、单复数安全；点击/上下条导航跳页并仅 live 高亮；无结果/不可用书明确说明不支持 OCR/扫描图；取消/快速切换查询无过期结果回写；保存失败时导航失败不假装成功。
5. 目录与链接：嵌套展开、当前页高亮、内部目标跳转（跨笔记页偏移正确）、深目录 360 px/200% 缩进上限 6×16 px、外部 URI 只显示 URL 并可复制（不自动启动外部应用）、无目录/加载失败/不可用原因状态；链接命中仅 reader mode 书籍可见区域；缩放后手型点击命中正确。
6. Page Text：有提取文本的书页可选中查看并 Copy all；复制失败在 sheet 内联显示（不藏在 sheet 后）；空页/图片页/笔记页显示空态说明不支持 OCR；只读可用。
7. 书签：toggle 有反馈，列表跳转/编辑标签/删除；40 条上限/标签 40 字符或 120 UTF-8 bytes 拒绝并本地化错误；删除带书签的笔记页后书签清理、撤销恢复、重做清理；只读禁用编辑/删除/新增；`reading.*`/`bookmarks.*` 不随 `.meowo` 快照导出，purge 成功后清理（模拟清理失败不影响 purge），trash/restore 保留。
8. 续读与保存反馈：打开书籍恢复上次页（含插入笔记页后的映射/缺失 pageId 回退 pageIndex；损坏 settings 回退第 0 页），切页/返回资料库/重开后保持；只读会话不写进度；设置写失败不阻塞阅读；阅读模式保存失败显示 chip/SnackBar/重试且离开被阻止、导航失败不丢数据。
9. 页面导航器：跳页校验、All/Notes/Annotated/Bookmarked 过滤、书签/批注数/笔记页标记、语义标签（`pageTileSemantic` 显式 ARB 占位符元数据 + 单复数）、360 px/200% 可滚动；长按拖拽重排仅允许页（书内仅笔记页、源页顺序不变）、边缘自动滚动、末尾落点、只读禁用；插入笔记页位置与背景选项（Blank/Ruled/Grid/Dotted，`insert-bg-*`）、页面导航器内删除确认（`page-delete-confirm`）；重新排序后保存/撤销/重做/切页状态一致。
10. 资料库：书籍卡片作者与有效进度（Page X of Y + 进度条；0-based 转 1-based，损坏/缺失不显示）；Recently opened 排序与搜索保持排序；返回资料库首帧进度不闪回旧值；重开/激活 tab 更新最近打开顺序。
11. 性能/回归：快速翻页（PNG/SVG 缓存 retired 恢复不闪/不崩）、缩略图网格快速滚动不陈旧、图片多张并发解码/切页无陈旧图、重命名/保存元数据不导致画布整页重录（视觉测试/帧时间观察），长按选择/文本选择流畅；旧导出/附件/只读/SAF/高亮回归。
12. 记录设备型号/Android 版本/构建 SHA256/结果；未实测项保持未验证，不用自动测试替代真机验收。

### Linux x64
1. 运行 `dist/meowo-1.0.0-alpha.11-linux-x64.tar.gz` 解压后的 `bundle/meowo`（或当前构建产物 `apps/meowo/build/linux/x64/release/bundle/meowo`）；空资料库、设置语言/主题、重启保持。当前仅做 8 秒无崩溃冒烟，完整交互验收未执行。
2. 资料库新建/导入 PDF/EPUB/Markdown、文件夹、多选、回收站；搜索（标题/正文/附件/书籍提取文本）；导入进度。
3. 编辑器：鼠标/触屏/数位笔（若可用）绘制、高亮、橡皮、选择变换、复制粘贴、撤销重做、图层/页面管理、自动保存与切换；返回资料库系统返回/退出拦截；右键不绘制。
4. 导出 PDF/PNG/.meowo：保存位置选择、覆盖确认、进度取消、结果报告；用 `pdftotext`/MuPDF 确认源文字已转轮廓、注释外观保留为静态内容、笔迹矢量、方向正确、取消保留旧目标、PNG 覆盖写为临时文件+rename。
5. 附件：添加、引用保护、`xdg-open` 系统打开（缺少 xdg-open 时本地化错误）；移除引用后删除。
6. 两个实例同时打开：第二实例只读横幅、所有编辑/导入入口不可用；关闭第一实例后重开可写。只读目录下已有 WAL 文档可读（immutable 回退无旁文件场景）。
7. 旧 Alpha 工作区：放入旧 `workspace.sqlite`/`documents`/`.import`（含 `workspace.sqlite-journal`），启动后自动归档到 `legacy-archive-*` 并提示；归档失败不产生半归档；新资料库为空。
8. 异常/边界：非法字段类型、NUL 路径、目录/FIFO/设备当附件源、符号链接/目录当导出目标不被覆盖、保存失败阻止切页/关闭/导出。
9. 阅读工作台：打开未加密矢量 PDF 默认阅读模式，验证 chrome 显隐/焦点、边缘点击与键盘/滚轮翻页、缩放重置/clamp、文本选择与复制、书内搜索、目录/链接安全、Page Text、书签、页面导航重排/删除确认/插入背景、资料库进度/Recently opened、360 px/200% 与多文档缩放隔离（Linux 尚未人工完整验收）。

## 5. 本机临时 Android 模拟器审计环境（2026-12-19 批准部署，可清理）

负责人于 2026-12-19 批准在本机部署 Android 模拟器用于并行审计与测试。以下资源均为**临时审计设施**，不属于产品依赖，审计/修复完成后可按本节清理；模拟器结果**不替代真实 Android 设备验收**。

**当前状态（2026-12-19 审计/交付记录）**：Alpha.10 已按 §5.3 用临时 x86_64 审计 APK 复测关键项；随后 Alpha.11 用由同源码构建的临时 x86_64 审计 APK `/tmp/opencode/meowo-emulator/meowo-alpha11-emulator-x86_64.apk`（46,118,247 B，SHA256 `e100527c917340cf62082250b29e8d2ce9f768a5236ab05a51946997190368fa`，versionCode 11 / versionName 1.0.0-alpha.11，**不在 `dist/`**）在保留 AVD `meowo-audit` 完成关键阅读流程 E2E（§5.4，证据 `/tmp/opencode/meowo-emulator/alpha11-shots/` 01..38）。两模拟器均已停止：主 `emulator-5554` 与中断的后台 QA 会话 `ses_d7133847fffdreEVI1o7N0RIiI` 启动的第二个 `emulator-5556`（AVD `meowo-audit-b`，`ANDROID_AVD_HOME=/tmp/opencode/alpha11-avd`）；对应残留 shell/adb 进程已清理，`adb devices` 为空，确认无 qemu/flutter_tester 残留。AVD 目录、系统镜像与 `/tmp/opencode` 下临时审计目录（含 `/tmp/opencode/{alpha11-avd,alpha11-qa}`）**仍保留**，可按 §5.2 清理。源码在最终验证/打包后未变更，`dist/` Alpha.11 不受影响。

### 5.1 部署内容

| 项目 | 位置 / 值 |
|---|---|
| Android SDK / Emulator | `/home/mide/Android/Sdk`（Emulator 37.2.12，KVM `/dev/kvm` 可用） |
| 新增系统镜像 | `system-images;android-36;google_apis;x86_64`（约 4.3 GiB，位于 `$ANDROID_HOME/system-images/android-36/google_apis/x86_64`） |
| AVD 名称 | `meowo-audit`（Pixel 5 profile，Android 16 / API 36，x86_64） |
| AVD 根目录（仓库内 gitignored） | `/home/mide/local_playground/Meowo/.tools/android-avd`（`meowo-audit.ini` + `meowo-audit.avd/`，userdata 约 1.6 GiB） |
| ADB 设备 / 端口 | `emulator-5554`（console 5554，adb 5555）；1080×2340，440 dpi |
| 运行方式 | 无窗口、软件 GPU（`-gpu swiftshader`）、4 核 / 4 GiB RAM、`-no-snapshot` |
| 临时审计 APK | `/tmp/opencode/meowo-emulator/meowo-alpha9-emulator-x86_64.apk`（历史基线旧构建，不能用于验证修复后行为）；`/tmp/opencode/meowo-emulator/meowo-alpha10-emulator-x86_64.apk`（与 Alpha.10 源码一致，已安装并完成 §5.3 复测；versionCode 10 / versionName 1.0.0-alpha.10；仅本地模拟器验证，不在 `dist/`；x86_64 三库 `libapp.so` 7,930,760 B、`libflutter.so` 13,051,424 B、`libmeowo_core.so` 12,032,944 B） |
| 日志/截图/PID | `/tmp/opencode/meowo-emulator/`（`emulator.log`、`emulator.pid`、`shots/`）与 `/tmp/opencode/emulator-qa/`（含 `FINDINGS.md` 与截图/日志） |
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

清理判定：无 `qemu-system-*` 进程、AVD 目录与系统镜像已删除、`/tmp/opencode` 审计临时文件已删除；SDK 中仅保留原有的 `emulator`/`platform-tools`/`build-tools`/`platforms`/`ndk`。若清理系统镜像时提示其他 AVD 正在使用，先确认没有其他 AVD 依赖该镜像。

### 5.3 模拟器 E2E 基线与 Alpha.10 x86_64 复测结果（历史；Alpha.10 复测）

2026-12-19 先用审计前 x86_64 基线 APK 跑 E2E（历史证据 `/tmp/opencode/emulator-qa/FINDINGS.md`），发现高亮笔卡死、附件打开失败、返回重开误只读、200%/横屏布局截断、SAF 重名显示旧名、复数/tooltip/源页提示等问题。修复后使用由 Alpha.10 源码构建的 x86_64 审计 APK `/tmp/opencode/meowo-emulator/meowo-alpha10-emulator-x86_64.apk`（versionCode 10 / versionName 1.0.0-alpha.10）在保留 AVD `meowo-audit` 复测；截图/XML 证据在 `/tmp/opencode/meowo-emulator/alpha10-shots/`（01..25）。

| 基线问题 | 源码修复与自动测试 | Alpha.10 x86_64 模拟器复测 |
|---|---|---|
| 高亮笔卡死/重影，重开仍卡死（raster ~100% CPU） | 画布/PNG 高亮改 `source-over`（0.38×透明度）；像素测试 | **通过**：Highlighter 14.0 pt 绘制黄色像素 12,976、bbox (240,1186)-(708,1213)（绘制前 0）；app 0% CPU，无重影/卡死，logcat 无 FATAL/ANR；保存后返回退出、同进程重开及 force-stop 后打开文档，像素与 bbox 完全一致 |
| 附件“Open with system app”失败/通用错误 | FileProvider 仅 `cache/meowo-open`，旧 cache staging；错误本地化 | **通过**：Export→Attachments→Add attachment 经 SAF 选 `/sdcard/Download/meowo-audit-note.txt`，面板显示 `44 B · Unused`；点击附件行进入 Android 系统 chooser（Chrome/HTML Viewer），无 `Unable to open attachment`/Unexpected error；返回正常；logcat 无错误 |
| 返回退出后同进程重开误只读 | `MeowoApplication` 进程级 FlutterEngine 复用 | **通过**：资料库返回退出到 launcher 后 PID 3539 仍存活；同进程 monkey 重开无只读横幅，`All · 1 document`、Select/New/Import 可用；force-stop 后新 PID 4086 重开文档仍在且可写 |
| 旋转/200%/横屏布局与无障碍细节 | 画布自适应/中心保持、滚动/响应式卡片/对话框、语义/快捷键等 + widget 测试 | **未在修复后模拟器复测**（由 widget/unit tests 覆盖；真实设备仍需验收） |
| SAF 重名实际文件名 | createDocument/copy 查询 `DISPLAY_NAME`；`.meowo` Snackbar/PDF 报告使用 `userVisiblePath` | **通过（文件与实际名 UI）**：PNG 连续导出落盘 `Untitled note-page-1.png` 与 `Untitled note-page-1 (1).png`（各 28,150 B；PNG Snackbar 按设计仅显示 `PNG exported`）；`.meowo` 连续导出落盘 `Untitled note.meowo` 与 `Untitled note (1).meowo`（各 61,440 B），第二次 Snackbar 显示 `Exported to Untitled note (1).meowo`；PDF 重名报告 UI 未单独重跑（代码同用 `userVisiblePath`） |
| 复数/tooltip/只读入口/源页提示 | l10n/只读/提示修复 + widget 测试 | 未在修复后模拟器逐项复测（widget 测试覆盖；源页 PDF 批注/导出回归未重跑） |

- 复测后模拟器已 `adb -s emulator-5554 emu kill` 停止（日志 `/tmp/opencode/meowo-emulator/kill-alpha10.log`），无 qemu/emulator/flutter_tester 残留；AVD/系统镜像/临时目录保留，按 §5.2 清理。
- **Alpha.10 未复测/未验证**：200% 字体与横屏布局、源页 PDF 批注/导出回归、PDF 重名报告 UI、完整 SAF 取消/云盘/系统 viewer、压感/延迟/完整掌拒；真实 Android arm64 真机未验证。
- **Alpha.11**：x86_64 审计模拟器关键阅读流程 E2E 已完成，见 §5.4；真实 Android 设备仍未运行/验证；自动测试/静态校验不替代真机验收。


### 5.4 Alpha.11 x86_64 审计模拟器 E2E（2026-12-19，非真机）

- 环境：保留 AVD `meowo-audit`（Android 16 / API 36，x86_64，1080×2340）；临时审计 APK `/tmp/opencode/meowo-emulator/meowo-alpha11-emulator-x86_64.apk`（46,118,247 B，SHA256 `e100527c917340cf62082250b29e8d2ce9f768a5236ab05a51946997190368fa`，versionCode 11 / versionName 1.0.0-alpha.11，由 Alpha.11 同源码构建，**不在 `dist/`**）；证据 `/tmp/opencode/meowo-emulator/alpha11-shots/`（01..38 png/xml）；受控测试 PDF `/tmp/opencode/meowo-emulator/alpha11-reader-test.pdf`（3 源页、文本、内部/外部链接、嵌套目录）；停止日志 `kill-alpha11.log`（主模拟器）与 `kill-alpha11-b.log`（第二个 AVD）。
- **实测通过的关键流程**（真实 UI 操作，logcat 无 FATAL/ANR/SIGSEGV/E/flutter/E/AndroidRuntime）：
  - PDF 导入后直接进入阅读模式，隐藏 tabs 与上下编辑栏；中心点击显隐 chrome，右侧边缘点击翻页。
  - 书内搜索 `Quantum` 显示 3 个命中并按页分组（`Page 1/2/3 of 3 · Source`）、可点击结果关闭 sheet 并跳转，页面显示黄色 live 高亮。
  - Contents 显示 `Chapter One`、`Chapter Two` 与嵌套 `Nested Section` 并可跳转；书签切换 Add/Remove、编辑标签保存 `Reading Start`、Bookmarked 过滤仅显示页 1。
  - Annotate 模式显示 Text select 工具；选中单词 `selectable` 显示蓝色选择高亮与手柄、`text-selection-bar`（Copy/Clear）；Copy 后应用显示 `Copied` SnackBar 且 Android 剪贴板浮层显示 `selectable`。
  - Page Text 显示提取文本与 `Copy all`；Reading tools 菜单包含 Search in book/Contents/Page text/Pages/Remove bookmark/Bookmarks/Reading mode/Export PDF/PNG/.meowo/Attachments/Pressure curve。
  - Pages 导航显示源页只读提示、跳转 Go、过滤 All/Notes/Annotated/Bookmarked、每页计数、Insert note page；页面操作菜单有 Remove bookmark/Edit bookmark label/Insert note page；插入笔记页对话框提供 Blank/Ruled/Grid/Dotted 背景与 After current/At end of document，选择 Ruled + At end of document 生成第 4 页；Duplicate 生成第 5 页；Delete page 显示确认对话框 `Delete page / Delete this page and its contents?` 后取消。
  - 第 1 页内部链接点击跳转第 2 页；第 2 页外部链接点击打开应用内安全弹窗（未启动浏览器，top activity 仍 `app.meowo/.MainActivity`）：`External link`、说明 `This link points outside the book and will not open automatically. Copy the address if you want to open it yourself.`、URL `https://example.com/reader`、Close/Copy；Copy 后按钮标签变为 `Copied`。
  - 返回资料库后卡片显示 `alpha11-reader-test | Book · 5 pages` 与 `Continue reading: Page 2 of 5`；Sort 菜单包含 Recently updated/Recently opened/Recently created/Title A–Z，Recently opened 可用。
  - force-stop 后冷启动（PID 5628，`am start -W` TotalTime 900ms）保留 5 页与 `Continue reading: Page 5 of 5`；点击卡片直接恢复阅读模式第 5 页；从 launcher monkey 同进程重开仍为 PID 5628、无只读横幅、`All · 1 document`、New/Import 可用且进度保留。
- **未在该构建上复测/未验证**：真实 Android arm64 真机（无设备）；`dist/` arm64 APK 仅构建 + 静态校验；拖拽重排手势（仅验证插入/复制/删除确认取消/过滤）、200%/横屏人工回归、PDF/PNG/.meowo 重名导出 UI、完整 SAF 取消/云盘/system viewer、压感/延迟/完整掌拒/arm64 性能/长时间稳定性、源页 PDF 批注/导出回归；Linux 仅 8 秒冒烟；无 OCR。
- **停止与清理**：主 `emulator-5554` 与后台中断会话启动的第二个 `emulator-5556`（AVD `meowo-audit-b`）均已停止；`adb devices` 为空，无 qemu/flutter_tester/QA 脚本残留。AVD `meowo-audit`、系统镜像与临时目录保留；额外 `/tmp/opencode/alpha11-avd`、`/tmp/opencode/alpha11-qa` 可一并按 §5.2 清理。

## 6. 发布验收门槛与当前状态

- `scripts/verify.sh` 全绿（含 `python3 scripts/check_android_bridge.py`）；`scripts/verify.sh --bench` 与 `scripts/stress_large_pdf.sh` 结果已记录在 §1–§2 与 Alpha.11 报告。
- Linux release 构建成功且 8 秒冒烟无崩溃；Android arm64 APK 构建成功并通过新版静态校验（精确 arm64 `.so` 集合）。
- 真机清单中标注“已验证”的项有设备/构建/SHA256/结果记录；未验证项明确列为限制，不得宣称完成。
- 交付文档（计划、架构/格式/协议/UX/测试、报告、README、AGENTS）同步更新；`dist/` 与源码/提交关系明确（**当前 `dist/` 为 Alpha.11 `1.0.0-alpha.11+11` 本地构建，旧 Alpha.10 二进制已移除；见 §3 与 `dist/SHA256SUMS`**）。

当前状态（2026-12-19）：Alpha.11 `feat/alpha11-reading-studio` 基于 Alpha.10 `bba0a2e`；代码提交 `9cb3d9d`、`5a3b3aa`；文档/Alpha.11 打包提交 `cbea2ad`；最终交接回填提交为分支 HEAD 本地提交，**不 push、不发布**。`scripts/verify.sh --bench` exit 0（GTest 83/83、8 套件；Flutter 218/218；21 文件；`flutter analyze` 零问题；bridge/脚本检查通过），Release 基准/压力已复测，Linux 冒烟 `exit 124` 无崩溃，Android arm64 debug 签名 APK 构建并 `--verify-only` 静态校验通过；UI 审查（`ses_d716b6403ffeliCNKsw6H5jLSO`）关闭；`dist/` 已覆盖为 Alpha.11。**Alpha.11 验证补充**：已用同源码临时 x86_64 审计 APK 在 x86_64 模拟器完成关键阅读流程 E2E（§5.4，证据 `/tmp/opencode/meowo-emulator/alpha11-shots/` 01..38）；两模拟器均已停止，无残留。**未验证**：真实 Android 真机、`dist/` arm64 APK 实机运行、Linux 完整人工交互验收。新 OpenCode 会话 `ses_d71373717ffeGYrLGlkRVwJGKl` 与遗留 QA 会话 `ses_d7133847fffdreEVI1o7N0RIiI` 均已按用户“不开新窗口”要求中断，当前会话继续推进（见 `HANDOFF.md`）。
