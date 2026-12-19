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

当前工作树最终结果（2026-12-19，`scripts/verify.sh` exit 0，审计修复后）：

- CTest：**63/63** 通过（`meowo_core_tests` 单个可执行，7 个测试套件共 63 个 GTest 用例）
- `flutter analyze`：No issues found
- `flutter test`：**86/86** 通过
- `python3 scripts/check_android_bridge.py`：Android bridge static checks passed
- 全部 `scripts/*.sh`：`bash -n` 语法检查通过

> 最终门禁（Alpha.10 `1.0.0-alpha.10+10`）已通过，包含最新 Linux `openFileWithSystem` 对 `ProcessException` 的包装修复；`dist/` 已覆盖重建为 Alpha.10 产物（见 §3）。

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
| `helpers.cpp` | 测试 PDF/加密 PDF/PNG 夹具、MuPDF 渲染/文本/内容采样、流式资产比对、测试 DB 元数据/书籍 JSON 修改 |
| `bench.cpp` | 500 页打开/加载、20k 笔迹保存/加载、单元素保存平均耗时、64 MiB 资产写/读、峰值 RSS |
| `stress_pdf.cpp` | 大 PDF 导入/首屏/矢量渲染/导出耗时与峰值 RSS（配合 `scripts/stress_large_pdf.sh`） |

### 1.2 Dart 测试分布（`apps/meowo/test/`）

| 文件 | 覆盖 |
|---|---|
| `models_test.dart` | UUID/颜色、模型 JSON 往返、压力曲线、几何/命中/像素擦除、图片裁剪/旋转、无限画布包围盒、页码范围/文件名/估算、`SaveBatch`/`diffPage` |
| `core_integration_test.dart` | 真实 C ABI：资料库 CRUD/文件夹/批量/回收站/搜索、实体批次与快照、资产流式与引用、PDF/Markdown 导入、SVG、PDF 导出、只读第二实例 |
| `editor_controller_test.dart` | 笔画保存/撤销/重做、像素/整笔擦除、图层限制与持久化、选择移动/复制/粘贴/多边形/微移、文本/正文/图片/附件、页面增删复制与历史、书籍源页/笔记页、保存失败保留、重命名/压感曲线/只读守卫、插入页后缓存页索引修正 |
| `workspace_controller_test.dart` | 导入流程与状态复位、筛选/文件夹/排序/偏好/快照、只读工作区拒绝导入 |
| `pdf_export_job_test.dart` | 叠加层准备+矢量导出+进度+覆盖保护、取消、无限画布 region、页面/叠加层 PNG 编码 |
| `app_widget_test.dart` | 新建并打开编辑器（真实核心）、手机 360 px 无溢出、画笔拖动提交/撤销、选择移动/复制/删除/撤销、语言/主题切换、只读第二实例 UI、资料库多选/移入回收站/清空回收站 |
| `l10n_test.dart` | 中英 ARB 键集合一致、非空 |
| `audit_dart_fixes_test.dart`（14） | 编辑后删页 pending 清理与撤销、`SaveBatch.deletePage` 持久层清理、历史权重、goToPage 失败保持原页、实时擦除/选择变换跨页提交、页缓存 16 LRU、隐藏层显示后加载图片、只读仓库拦截 worker 写操作、disposed 编辑器拒绝修改/flush、超大页码/共线多边形/多片段擦除、无效模型 JSON 跳过/旋转视觉边界、`PageThumbnailCache` 错误与 epoch、`BookVectorCache` 恢复 retired、`PdfExportJob` 防重入/销毁 |
| `audit_ui_canvas_test.dart`（3） | 短横屏分页 fit 边距、笔/高亮 source-over 像素校验、旋转/resize 重新居中 |
| `audit_ui_dialog_test.dart`（5） | 文本输入空值校验/聚焦全选、UTF-8 字节限制、压感曲线横屏与键盘、Markdown 宽屏实时预览、图片编辑 200%/旋转 |
| `audit_ui_editor_test.dart`（6） | Tab 焦点遍历后快捷键可用、页总览无 Material 断言与单复数、200% 只读横幅、图层 tooltip/只读隐藏菜单、右键/多指不产生笔画、200% 底栏缩放/粗细 |
| `audit_ui_library_test.dart`（6） | 返回资料库搜索框同步、搜索时清空回收站计数、只读回收站隐藏清空/卡片操作、文件夹内新建继承文件夹、200% 竖/横屏空状态与创建弹窗、200% 卡片收藏/菜单不重叠与单复数 |
| `audit_ui_unit_test.dart`（5） | 新错误码映射/未知错误保留详情、PDF 中英文警告映射、单复数文案、`truncateUtf8`/输入格式化、ARB 键与占位符一致 |

测试不依赖网络、真实用户目录或外部 PDF 生成器；`packages/meowo_core/native/tests/fixtures/sample.epub` 与 `apps/meowo/test/fixtures/encrypted.pdf` 为已提交的小 fixture；C++ 测试中加密/注释 PDF/PNG 夹具由 `helpers.cpp` 运行时生成，不提交大 fixture。

## 2. 基准与压力测试

> 以下为审计修复后的最终复测结果（Release，Linux x64，本机，2026-12-19）；`scripts/bench.sh` 与 `scripts/stress_large_pdf.sh` 均已重新运行通过。

### 2.1 核心基准：`scripts/bench.sh`

Release 构建 `meowo_core_bench`（尊重 `MEOWO_MUPDF_ROOT`/`MEOWO_BENCH_BUILD`），在临时资料库中执行并打印 JSON。审计修复后结果：

| 指标 | 结果 |
|---|---:|
| 创建 500 页（批量） | 20.27 ms |
| 打开 500 页文档 | 2.45 ms |
| 加载 500 页文档中的空页 | 0.37 ms |
| 保存 20k 笔迹页（批量） | 502.74 ms |
| 加载 20k 笔迹页 | 179.44 ms |
| 保存单条元素平均 | 5.41 ms |
| 写入 64 MiB 资产（流式） | 130.43 ms |
| 提取 64 MiB 资产（流式） | 25.84 ms |
| 500 页后 RSS | 11.83 MiB |
| 20k 笔迹后 / 峰值 RSS | 144.54 MiB（含 20k 笔迹 JSON 夹具） |

判读：20k 笔迹单页加载/保存与 64 MiB 资产流式在处理时间内完成；峰值 RSS 主要来自基准进程同时持有完整 JSON 测试数据，而非核心拷贝。Android 真机数值仍需实测。

### 2.2 大 PDF 压力：`scripts/stress_large_pdf.sh`

`gen_padded_pdf.py` 流式生成 2 页合法矢量 PDF（大注释填充），脚本总会重新构建 `meowo_stress_large_pdf` 并在独立临时资料库运行；审计修复后脚本退出码 0：

| 场景 | 源大小 | 导入 | 矢量/回退 | 导出 | 峰值 RSS |
|---|---:|---:|---|---|---:|
| 120 MiB | 125,830,077 B | 430.41 ms | 可用（2 页 SVG，226.51 ms） | 2 页矢量，226.49 ms，fallback 0 | 16.10 MiB |
| 329 MiB | 344,982,461 B | 1216.71 ms | 不可用（`raster` / `large_source_raster`） | 2 页 PNG 回退，8.82 ms | 16.27 MiB |

这些是 Linux x64 进程峰值内存（核心在同一进程内）；证明源文件体积与峰值内存解耦，但不替代 Android 真机验证。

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
- 包名 `app.meowo`；versionCode/versionName 与 `apps/meowo/pubspec.yaml`（`1.0.0-alpha.10+10`）一致；`minSdk 31`、`targetSdk 36`（构建环境 Flutter 配置）；debug 证书签名。
- `native-code` **仅 `arm64-v8a`**；APK 的 `lib/` 条目全部位于 `lib/arm64-v8a/`；精确 `.so` 集合为 `libapp.so`、`libdartjni.so`、`libflutter.so`、`libmeowo_core.so`。
- **`dist/meowo-1.0.0-alpha.10-android-arm64.apk`**：31,853,354 B，SHA256 `e57eb534d309e8a2b052cfb855dc0b6f0a5aab3ea546eaf90ed65d44865b771e`，已通过 `--verify-only` 静态校验（versionCode 10 / versionName 1.0.0-alpha.10、仅 `arm64-v8a`、精确 4 个 `.so`、debug 签名）；旧 Alpha.9 dist 二进制已移除。
- `scripts/check_android_bridge.py` 静态断言 FileProvider 仅暴露 `cache/meowo-open`、authority 匹配、MethodChannel 方法/签名、进程级 FlutterEngine、SAF 实际显示名、脚本参数与路径约束。**静态校验不声称真机运行通过。**

Alpha.10 发布产物（2026-12-19，已写入 `dist/`）：
- **Linux release bundle**：`dist/meowo-1.0.0-alpha.10-linux-x64.tar.gz`，41,669,160 B，SHA256 `83b22444119ca1d6fb18400b217491eb887535df0053aa8ac5dd0140e163fa6c`；解压 `meowo-1.0.0-alpha.10-linux-x64/bundle/meowo` 8 秒冒烟 `exit 124`（正常超时），无崩溃。
- **Android arm64 release APK**：`dist/meowo-1.0.0-alpha.10-android-arm64.apk`，31,853,354 B，SHA256 `e57eb534d309e8a2b052cfb855dc0b6f0a5aab3ea546eaf90ed65d44865b771e`；versionCode 10 / versionName 1.0.0-alpha.10，仅 `arm64-v8a`，debug 签名，`--verify-only` 静态校验通过。
- 构建中间产物位于 `apps/meowo/build/`；`dist/SHA256SUMS` 与 `dist/README.md` 已更新，旧 Alpha.9 二进制已删除。

## 4. 真机手工验收清单

当前环境没有连接 Android 设备（`adb devices` 为空）。以下场景必须由负责人/测试者在真实设备执行并记录设备型号、Android 版本、笔型号、文件信息与结果。

### Android（arm64，Android 12+）
1. 安装 `dist/meowo-1.0.0-alpha.10-android-arm64.apk`（或当前源码构建 APK；debug 签名，仅内部测试）；首次启动进入空资料库；切换中文/英文、浅色/深色，重启后保持（`adb install -r ...`）。
2. 新建书页（A4 横/竖、各背景）→ 手写笔书写、压感、橡皮（像素/整笔、当前/全部图层）、撤销/重做；检查笔迹延迟与断触（记录 P95 目标 <50 ms）；确认高亮笔书写/重开不卡死（source-over 修复后复测）。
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

### Linux x64
1. 运行 `dist/meowo-1.0.0-alpha.10-linux-x64.tar.gz` 解压后的 `bundle/meowo`（或当前构建产物 `apps/meowo/build/linux/x64/release/bundle/meowo`）；空资料库、设置语言/主题、重启保持。
2. 资料库新建/导入 PDF/EPUB/Markdown、文件夹、多选、回收站；搜索（标题/正文/附件/书籍提取文本）；导入进度。
3. 编辑器：鼠标/触屏/数位笔（若可用）绘制、高亮、橡皮、选择变换、复制粘贴、撤销重做、图层/页面管理、自动保存与切换；返回资料库系统返回/退出拦截；右键不绘制。
4. 导出 PDF/PNG/.meowo：保存位置选择、覆盖确认、进度取消、结果报告；用 `pdftotext`/MuPDF 确认源文字已转轮廓、注释外观保留为静态内容、笔迹矢量、方向正确、取消保留旧目标、PNG 覆盖写为临时文件+rename。
5. 附件：添加、引用保护、`xdg-open` 系统打开（缺少 xdg-open 时本地化错误）；移除引用后删除。
6. 两个实例同时打开：第二实例只读横幅、所有编辑/导入入口不可用；关闭第一实例后重开可写。只读目录下已有 WAL 文档可读（immutable 回退无旁文件场景）。
7. 旧 Alpha 工作区：放入旧 `workspace.sqlite`/`documents`/`.import`（含 `workspace.sqlite-journal`），启动后自动归档到 `legacy-archive-*` 并提示；归档失败不产生半归档；新资料库为空。
8. 异常/边界：非法字段类型、NUL 路径、目录/FIFO/设备当附件源、符号链接/目录当导出目标不被覆盖、保存失败阻止切页/关闭/导出。

## 5. 本机临时 Android 模拟器审计环境（2026-12-19 批准部署，可清理）

负责人于 2026-12-19 批准在本机部署 Android 模拟器用于并行审计与测试。以下资源均为**临时审计设施**，不属于产品依赖，审计/修复完成后可按本节清理；模拟器结果**不替代真实 Android 设备验收**。

**当前状态（2026-12-19 审计记录）**：已用由 Alpha.10 源码构建的 x86_64 临时审计 APK 重新启动保留的 AVD 并按 §5.3 复测关键项；复测后已执行 `adb -s emulator-5554 emu kill` 停止模拟器，确认无 qemu/flutter_tester 残留。AVD 目录、系统镜像与 `/tmp/opencode` 下临时审计目录**仍保留**，可按 §5.2 清理。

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
rm -rf /tmp/opencode/meowo-emulator /tmp/opencode/emulator-qa /tmp/opencode/audit-*
rm -rf /home/mide/local_playground/Meowo/.tools/mupdf/mupdf-1.26.3-source/build/android-x86_64
rm -f ~/.android/modem-nv-ram-5554 ~/.android/emu-last-feature-flags.protobuf ~/.android/emu-update-last-check.ini
# 可选：无其他模拟器时停止 adb
# adb kill-server
pgrep -af qemu-system || true
```

清理判定：无 `qemu-system-*` 进程、AVD 目录与系统镜像已删除、`/tmp/opencode` 审计临时文件已删除；SDK 中仅保留原有的 `emulator`/`platform-tools`/`build-tools`/`platforms`/`ndk`。若清理系统镜像时提示其他 AVD 正在使用，先确认没有其他 AVD 依赖该镜像。

### 5.3 模拟器 E2E 基线与 Alpha.10 x86_64 复测结果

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
- **未复测/未验证**：200% 字体与横屏布局、源页 PDF 批注/导出回归、PDF 重名报告 UI、完整 SAF 取消/云盘/系统 viewer、压感/延迟/完整掌拒；真实 Android arm64 真机未验证。自动门禁通过不替代真机验收。

## 6. 发布验收门槛

- `scripts/verify.sh` 全绿（含 `python3 scripts/check_android_bridge.py`）；`scripts/bench.sh` 与 `scripts/stress_large_pdf.sh` 结果记录在交付报告/后续复测报告。
- Linux release 构建成功且 8 秒冒烟无崩溃；Android arm64 APK 构建成功并通过新版静态校验（精确 arm64 `.so` 集合）。
- 真机清单中标注“已验证”的项有设备/构建/SHA256/结果记录；未验证项明确列为限制，不得宣称完成。
- 交付文档（计划、架构/格式/协议/UX/测试、报告、README）同步更新；`dist/` 与源码的关系明确（当前 `dist/` 为 Alpha.10 覆盖重建产物，哈希见 `dist/SHA256SUMS`）。

当前状态（2026-12-19）：Alpha.10 最终 `verify.sh`、基准、压力、Linux release bundle 冒烟与 Android `app-release.apk` 构建/静态校验均已通过；修复与 Alpha.10 打包已分阶段本地提交（不 push）；`dist/` 已覆盖重建为 Alpha.10；Android 真机未验证，修复后模拟器复测结果见 §5.3。
