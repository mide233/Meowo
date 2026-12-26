# Meowo 测试与验证门禁

> 适用版本：`1.0.0-alpha.27`（分支 `dev-agent`）。旧版 Alpha.11–22 的测试/基准/真机记录已归档于 `docs/agent/archive/history/`（`legacy-specs/alpha22-testing.md`、`reports/`），**已过时，不得当作当前结果**。

## 1. 门禁脚本（`scripts/`）

| 脚本 | 作用 / 用法 |
|---|---|
| `verify.sh [--bench]` | 总门禁：先 `python3 scripts/check_android_bridge.py`，再 `test_all.sh`；`--bench` 额外跑 `bench.sh`。未知参数 exit 2。 |
| `test_all.sh` | ① `build_core_linux.sh Debug` 构建原生核心与 GTest；② `ctest --test-dir packages/meowo_core/native/build`；③ `cd apps/meowo` → `flutter gen-l10n` → `flutter analyze` → `flutter test`（`MEOWO_CORE_LIB=…/native/build/libmeowo_core.so`）。Flutter 取 `$FLUTTER`，否则 `.tools/flutter/bin/flutter`，否则 PATH。**注意**：脚本内 `flutter test` 未带 `-j 2`，内存紧张时请改为手动分步（见 §3）。 |
| `bench.sh` | 在 `native/build-release`（可用 `MEOWO_BENCH_BUILD` 覆盖）Release 构建并运行 `meowo_core_bench`（`tests/bench.cpp`）；需要 MuPDF 源（`MEOWO_MUPDF_ROOT`，默认 `.tools/mupdf/mupdf-1.26.3-source`）；`JOBS` 默认 2。 |
| `stress_large_pdf.sh` | 大 PDF 压力：用 `gen_padded_pdf.py` 生成大体积 PDF，驱动 `tests/stress_pdf.cpp`，验证流式导入/导出不整块读内存。 |
| `build_mupdf.sh` | 构建/准备 MuPDF 1.26.3 源码到 `.tools/mupdf/`。 |
| `build_core_linux.sh [Debug\|Release]` | CMake+Ninja 构建 `packages/meowo_core/native/build`（产出 `libmeowo_core.so`、`meowo_core_tests`）。 |
| `build_android_core.sh` | NDK（默认 `28.2.13676358`，`ANDROID_NDK_HOME` 覆盖）交叉编译 arm64-v8a（android-31，Release，`JOBS` 默认 2），strip 后**复制到已提交的预编译库** `apps/meowo/android/app/src/main/jniLibs/arm64-v8a/libmeowo_core.so`。需 `ANDROID_HOME` 或 `apps/meowo/android/local.properties` 的 `sdk.dir`。 |
| `build_android_apk.sh` | 先跑 `build_android_core.sh`，再 `flutter build apk --release --target-platform android-arm64 --split-debug-info=dist/android-symbols`，最后静态校验 APK：包名 `app.meowo`、versionName/Code 与 `pubspec.yaml` 一致、仅 `arm64-v8a`、`.so` 集合恰为 `libapp/libdartjni/libflutter/libmeowo_core`。`--verify-only <apk>` 只做校验。需 JDK 17+。 |
| `build_linux_app.sh` | Release 构建 Linux x64 并 `package_linux_bundle.sh` 打包（`dist/`）。 |
| `build_windows.ps1` | Windows 构建脚本（本仓库环境未验证）。 |
| `setup_tablet_avd.sh` | 安装 x86_64 API 35 镜像并创建 2560×1600 平板 AVD `meowo_tablet_api35`（仅 devcontainer 辅助，非必须）。 |
| `check_android_bridge.py` | 纯静态断言 Android 桥（`MainActivity.kt`、Manifest、Gradle、SAF/临时目录清理等）与脚本约定；不运行 Android。 |

## 2. 当前可担保的结果（alpha.27 / `fix/qa-hardening-curated`）

- `python3 scripts/check_android_bridge.py`：通过。
- C++ GTest：**196/196**（构建目录 `packages/meowo_core/native/build`，二进制 `meowo_core_tests`，15 suites；含 Round-2 新增 `Round2FtsMapOutlineTrashPublishReadOnlyAndMemoCurrencyTag` 与 `Round2BookNotePageFullScanSearchAndEpubReflowRgba`；`meowo_core.map` 已补齐导出 `meowo_render_epub_reflow_rgba`）。
- `flutter analyze`：无问题。
- Flutter：**818/818**（`flutter test -j 2 --timeout=60s` 全量实测，含 `commonmark_gfm_conformance_test.dart` **652/652 CommonMark 0.31.2** + **30/30 GFM Extensions** + 682 编解码冒烟、`outline_upstream_parity_test.dart` 全过、`latex_katex_conformance_test.dart` **KaTeX expectPass 336/336、expectFail 153/153、tolerant(non-crash) 81** + 20 学术公式 × 2 模式 + 基线对齐渲染、`outline_test.dart`、以及平板 6 批次修复回归测试）。
- 社区 PDF / EPUB 语料库 E2E（44 份样本，真实 Dart FFI 驱动本地 `libmeowo_core.so`）：**43/43** 通过（16 份 `mozilla/pdf.js` + 600 页压测 PDF 导入 87 ms + 加密 PDF 正常拒绝 + 3 份畸形 PDF 拒绝；20 份 IDPF `epub3-samples` 含日文竖排/阿拉伯 RTL/MathML/FXL/SVG/混淆字体 + CJK EPUB2 均通过 `renderEpubReflowRgba` 1.5x 与 `bakeEpubToPdf` + 3 份畸形 EPUB 拒绝；批量后 `getWorkspaceHealthAsync` 返回 `ok=true`、`orphanDocumentFiles=0`）。已知上游限制：1 份 `bug_jpx.pdf`（OpenJPEG 2.5.4 生成的 HTJ2K）触发 MuPDF 1.26.3 内置 OpenJPEG 2.5.3 `ht_dec.c` 堆错误。
- arm64 release APK：**33.7 MB**（`scripts/build_android_apk.sh` 静态校验通过 `arm64-v8a` / `1.0.0-alpha.27+27`，Gradle daemon 已通过 `./gradlew --stop` 停止，预算 `< 50 MB`）。
- Xiaomi Pad 5（`4ade5150`，`nabu`，1600×2560 @ 360dpi，获负责人明确授权用于本轮调试）：已安装最新 Release APK（**33.7 MB**，`Success`），冷启动 **`1782 ms`**（`WaitTime: 1788`，`Status: ok`）；已实机截屏验收：① 横屏资料库 Hero Spotlight 卡片无重复且侧栏文件夹下可见「根目录」；② 待办快速添加无 `+` 图标、右侧独立拖拽手柄分离长按多选；③ 横屏便签去重分段且底部输入与发送按钮齐平；④ 横屏输入搜索词后展示「当前页/全局」切换；⑤ 大纲显示 `0 字 · 约 0 分钟` 且移除页面模板；⑥ 无限画布等距网格与「揭开全部胶带」浮标位于缩放条下方不遮挡；⑦ 多标签统一顶栏、编辑器顶栏不重复标题、分屏中缝干净且控制迁入顶栏；`app.meowo` (`PID=3848`) `logcat` 零 Flutter/Dart/原生异常。未在平板自动点击覆盖的路径：触控笔实时书写压感/延迟、双页左右滑翻页手势、大纲图片拖拽调宽与列表键盘保活、竖屏切换（已由 818 项单元/Widget 测试覆盖，待负责人手动体验确认）。
- Pixel 3 XL（`8AFY0K01A`，Android 15）：此前已实测 Outline 实时编辑与预览（冷启动 `721 ms`，`## ` 标题、行内 `$e^{i\pi}+1=0$` 实时 2D 预览胶囊、嵌套行内格式与明/暗主题行内公式基线对齐，`logcat` 0 异常）及 Round-2 冒烟。

以上数字是本分支最新实测确认结果。每次变更后请重跑并更新此节，不得沿用旧数字。

## 3. 内存（OOM）纪律

- 先 `free -h`，可用内存紧张时不要并行多个重任务（Flutter 测试、Gradle、NDK 编译）。
- 一律 `flutter test -j 2 --timeout=60s`；原生编译 `JOBS=2`（脚本默认）。
- 每次 APK/Gradle 构建后执行 `cd apps/meowo/android && ./gradlew --stop`，释放 daemon。
- 手动分步推荐：`scripts/build_core_linux.sh Debug` → `packages/meowo_core/native/build/meowo_core_tests` → `cd apps/meowo && flutter gen-l10n && flutter analyze && MEOWO_CORE_LIB=$PWD/../../packages/meowo_core/native/build/libmeowo_core.so flutter test -j 2 --timeout=60s`。

## 4. 原生库与版本（易漏）

- `apps/meowo/android/app/src/main/jniLibs/arm64-v8a/libmeowo_core.so` 是**提交进仓库的预编译产物**。修改任何原生代码后必须 `scripts/build_android_core.sh` 重编并一并提交，否则 APK 仍带旧核心。
- 版本字符串两处必须同时改：`packages/meowo_core/native/src/common/util.h` 的 `kCoreVersion`（当前 `1.0.0-alpha.27`）与 `apps/meowo/pubspec.yaml` 的 `version`（当前 `1.0.0-alpha.27+27`）。改后重编 Android 核心。

## 5. 本地化（l10n）

编辑 `apps/meowo/lib/l10n/app_en.arb` 与 `app_zh.arb`（键与占位符一致）→ `cd apps/meowo && flutter gen-l10n`。**永远不要手改** `lib/l10n/generated/`。`l10n_test.dart` 校验两语言键一致。

## 6. 设备策略

- 自动化/调试设备只有 **Pixel 3 XL（Android 15，arm64）**，debug 构建。
- 负责人的其他手机/平板仅**人工查看**，只允许 `adb install -r` 与启动，Agent **绝不**对其发送自动点击或改动用户数据。
- 只声称有证据的验证：无真机运行记录就只说“构建 + 静态校验 + 单测通过”；模拟器（x86_64 AVD）结果不等于真机。本文档不声称任何 alpha.27 真机功能已验证；其它品牌/OEM/Android 版本均未验证。
- 不 push、不发布，除非负责人明确要求。

## 7. 测试文件地图

### C++（`packages/meowo_core/native/tests/`，14 个 .cpp，含辅助）
- 工作区/存储：`workspace_test.cpp`、`storage_vnext_test.cpp`（schema v4、FTS、健康检查）、`document_store_test.cpp`、`asset_store_test.cpp`
- 书籍导入/阅读/导出：`book_import_test.cpp`、`book_reader_test.cpp`、`book_export_test.cpp`、`mupdf_import_test.cpp`、`mupdf_export_test.cpp`
- Markdown 导出：`markdown_export_test.cpp`
- 待办/备忘：`todo_memo_test.cpp`
- 导入/渲染/传输综合：`alpha23_overhaul_test.cpp`（历史名）
- 非测试：`helpers.{h,cpp}`、`bench.cpp`、`stress_pdf.cpp`；夹具 `fixtures/`（`encrypted.pdf`、`sample.epub`）

### Dart（`apps/meowo/test/`，约 70 个；`sprintNN_*`、`alphaNN_*` 为历史冲刺/版本命名，**文件名不代表当前功能边界**）
- 核心/模型/仓库：`core_integration`、`models`、`reader_models`、`editor_preferences`、`workspace_controller`、`workspace_library`、`performance_foundation`、`startup_error_app`、`l10n`、`test_helpers`（辅助）
- 编辑器/画布/墨水：`editor_controller`、`ink_ribbon`、`alpha19_ink_and_zoom`、`sprint30_pro_ink_studio`、`sprint6_editor_craft`、`sprint27_spatial_canvas`、`sprint2_reader_experience`、`sprint4_pro_features`、`alpha18_pro_features`、`alpha21_split_math_templates`、`alpha20_margins_scroll_epub`、`audit_ui_canvas`、`audit_ui_editor`
- 阅读器/搜索/书签：`reader_controller`、`reader_integration`、`reader_ui`、`reader_scroll`、`bookmarks_markdown`、`markdown_text`、`sprint5_markdown_math_studio`
- 导出：`export_scope`、`export_markdown`、`export_markdown_menu`、`pdf_export_job`、`open_temp_cleanup`
- 资料库/首页/对话框 UI：`library_ui_progress`、`home_portrait_chrome`、`audit_ui_library`、`audit_ui_dialog`、`audit_ui_unit`、`alpha24_md3_ui`、`app_widget`、`tablet_batch2_fixes`、`tablet_feedback_fixes`、`sprint8…12`（旗舰打磨系列）
- 待办/备忘：`todo_memo`
- 加固/审计：`audit_hardening`、`audit_dart_fixes`、`alpha23_pipeline`
- 历史文件（部分对应已迁出分支的功能：学习卡片、知识图谱、Wikilink、引用、语音笔记等）：`sprint3/7/13–20/28/32/34`、`study_controller`、`study_geometry`、`study_ui`。这些文件仍在本分支树内，按当前通过数计入 716；**清理前请先确认被测代码是否仍存在**，不要据此推断功能仍属本分支范围。

## 8. 已知缺口（如实）

- 无 alpha.27 真机/模拟器功能验收证据记录；Android `MainActivity` 清理逻辑等仅静态断言 + Dart 测试。
- `test_all.sh` 不带 `-j 2`；`bench.sh`/`stress_large_pdf.sh` 结果未随本次文档重跑。
- Windows 构建、平板 AVD 脚本未在当前环境验证。
- Linux 无完整人工交互验收；APK 为 debug/内部签名，发布签名密钥不在仓库。
- 部分旧测试文件命名与内容不符、部分测试针对已迁出功能，维护成本见 §7。
