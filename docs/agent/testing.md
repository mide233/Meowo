# 测试与验收（Testing）

## 1. 自动化门禁

统一入口：

```bash
scripts/verify.sh          # = scripts/test_all.sh
scripts/verify.sh --bench  # 额外运行 Release 基准
```

`scripts/test_all.sh` 执行：
1. `scripts/build_core_linux.sh Debug`（CMake + Ninja，需 `.tools/mupdf` 或 `MEOWO_MUPDF_ROOT`）
2. `ctest --test-dir packages/meowo_core/native/build --output-on-failure`
3. `flutter gen-l10n`
4. `flutter analyze`（必须零问题）
5. `MEOWO_CORE_LIB=... flutter test`

当前基线结果（2026-12-19）：
- CTest：**32/32** 通过（1 个测试可执行，含 32 个 GTest 用例）
- `flutter analyze`：No issues found
- `flutter test`：**47/47** 通过

### 1.1 C++ 测试分布（`packages/meowo_core/native/tests/`）

| 文件 | 覆盖 |
|---|---|
| `workspace_test.cpp` | 文档生命周期/文件夹/批量/回收站、设置/搜索/目录重建、只读第二实例、旧工作区归档、快照导出与覆盖保护 |
| `document_store_test.cpp` | 实体批次保存/更新/删除、顺序不变量、层上限、分页/无限页约束、畸形请求、正文编辑与搜索 |
| `asset_store_test.cpp` | 5 MiB 流式写入/提取逐字节校验、引用保护（元素与 Markdown 链接）、512 MiB 超限拒绝 |
| `book_import_test.cpp` | PDF 探测/导入/搜索/SVG 渲染、5 MiB 源流式校验、>128 MiB 元数据回退、EPUB 固定页与源保留、Markdown 导入、书籍源页不可变/笔记页插入、加密 PDF 密码与回退 |
| `book_export_test.cpp` | 源页矢量几何与去文字层、矢量笔迹/高亮 blend、旋转裁剪页叠加层/笔迹方向、普通页叠加层在笔迹下、PNG 回退方向、笔记页实际页码、无限画布 region 偏移、缺失叠加层警告、覆盖/取消/进度、非法范围 |
| `helpers.cpp` | 测试 PDF/加密 PDF/PNG 夹具、MuPDF 渲染像素采样、流式资产比对、测试 DB 元数据/书籍 JSON 修改 |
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

测试不依赖网络、真实用户目录或外部 PDF 生成器；大文件用内存/流式生成或临时文件，不提交大 fixture（`tests/fixtures/sample.epub`、加密 PDF 在测试运行时生成）。

## 2. 基准与压力测试

### 2.1 核心基准：`scripts/bench.sh`

Release 构建 `meowo_core_bench`，在临时资料库中执行并打印 JSON。当前参考结果（Linux x64，本机）：

| 指标 | 结果 |
|---|---:|
| 创建 500 页（批量） | 19.4 ms |
| 打开 500 页文档 | 2.6 ms |
| 加载 500 页文档中的空页 | 0.3 ms |
| 保存 20k 笔迹页（批量） | 423 ms |
| 加载 20k 笔迹页 | 156 ms |
| 保存单条元素平均 | 5.19 ms |
| 写入 64 MiB 资产（流式） | 118 ms |
| 提取 64 MiB 资产（流式） | 22 ms |
| 500 页后 RSS | 11.8 MiB |
| 基准进程峰值 RSS | 139 MiB（含 20k 笔迹 JSON 夹具） |

判读：20k 笔迹单页加载/保存与 64 MiB 资产流式在处理时间内完成；峰值 RSS 主要来自基准进程同时持有完整 JSON 测试数据，而非核心拷贝。Android 真机数值仍需实测。

### 2.2 大 PDF 压力：`scripts/stress_large_pdf.sh`

`gen_padded_pdf.py` 流式生成 2 页合法矢量 PDF（大注释填充），在独立临时资料库中运行 `meowo_stress_large_pdf`：

| 场景 | 源大小 | 导入 | 矢量页 | 导出 | 峰值 RSS |
|---|---:|---:|---|---|---:|
| 120 MiB | 125,830,077 B | 426 ms | 可用（2 页 SVG，214 ms） | 2 页矢量，221 ms，无回退 | 16.4 MiB |
| 329 MiB | 344,982,461 B | 1177 ms | 不可用（`raster` / `large_source_raster`） | 2 页 PNG 回退，8 ms | 16.4 MiB |

这些是 Linux x64 进程峰值内存（核心在同一进程内）；证明源文件体积与峰值内存解耦，但不替代 Android 真机验证。

## 3. 构建与静态校验

```bash
# Linux
scripts/build_linux_app.sh
# 冒烟（超时退出 124 为正常）
SMOKE=$(mktemp -d); cd apps/meowo/build/linux/x64/release/bundle
MEOWO_LIBRARY="$SMOKE/library" timeout 8 ./meowo; echo $?

# Android arm64（需要 SDK/NDK/JDK）
ANDROID_HOME=... JAVA_HOME=... scripts/build_android_apk.sh
AAPT=$(find "$ANDROID_HOME/build-tools" -name aapt | sort -V | tail -1)
"$AAPT" dump badging apps/meowo/build/app/outputs/flutter-apk/app-release.apk | head -5
```

Android APK 静态检查：包名 `app.meowo`、versionCode 9、versionName `1.0.0-alpha.9`、minSdk 31、targetSdk 36、仅 `lib/arm64-v8a`（`libapp.so`/`libflutter.so`/`libmeowo_core.so`）、debug 证书签名。**不声称真机运行通过。**

## 4. 真机手工验收清单

当前环境没有连接 Android 设备（`adb devices` 为空）。以下场景必须由负责人/测试者在真实设备执行并记录设备型号、Android 版本、笔型号、文件信息与结果。

### Android（arm64，Android 12+）
1. 安装 APK；首次启动进入空资料库；切换中文/英文、浅色/深色，重启后保持（`adb install -r ...`）。
2. 新建书页（A4 横/竖、各背景）→ 手写笔书写、压感、橡皮（像素/整笔、当前/全部图层）、撤销/重做；检查笔迹延迟与断触（记录 P95 目标 <50 ms）。
3. 钢笔/荧光笔/选择/移动工具；双指缩放平移、单指翻页；文本框（Markdown 源码/预览）、页面正文、图片（裁剪/旋转/翻转）、附件（添加、引用保护、系统应用打开）。
4. 图层：新建至 5 层、显隐、锁定、透明度、排序、删除；跨页操作与自动保存指示；切页/后台/杀进程后重开数据完整。
5. 导入约 120 MiB PDF：进度显示、打开（矢量页）、翻页与缩放、批注、保存后重开；监视内存与临时空间（矢量渲染需提取源 PDF 到临时文件）。
6. 导入约 329 MiB PDF：导入成功不 OOM；首屏 PNG 显示；批注；导出 PDF 报告 PNG 回退且文件可在系统/外部 viewer 打开。
7. 导入 >500 页 PDF：确认提示、取消/继续；导入 EPUB：固定页 PNG、原文保留、导出 PDF 回退报告；加密 PDF：密码缺失/错误/正确流程；导入 Markdown。
8. 导出：当前页 PNG、`.meowo` 快照、自定义页码范围 PDF（含旋转/裁剪源页、笔记页、文字/图片/附件叠加方向）；通过 SAF 保存到 Downloads/云盘并在外部应用打开检查；覆盖确认与取消/导出中取消。
9. 多选批量收藏/移动/移入回收站/恢复/永久删除/清空回收站；文件夹三级、重命名、删除；搜索标题/正文/附件名。
10. 第二实例/分屏/后台：应用切后台时保存；强制结束进程后已保存内容不丢（最多丢当前未提交笔画）；存储不足/只读目录失败提示（可选）。
11. 无障碍基础：系统字体放大 200% 不破版、TalkBack 主要按钮可读、键盘（外接）Tab 焦点。

### Linux x64
1. 解压 dist 包运行 `bundle/meowo`；空资料库、设置语言/主题、重启保持。
2. 资料库新建/导入 PDF/EPUB/Markdown、文件夹、多选、回收站；搜索；导入进度。
3. 编辑器：鼠标/触屏/数位笔（若可用）绘制、橡皮、选择变换、复制粘贴、撤销重做、图层/页面管理、自动保存与切换。
4. 导出 PDF/PNG/.meowo：保存位置选择、覆盖确认、进度取消、结果报告；用 `pdftotext` 或 MuPDF 确认源文字已转轮廓、笔迹矢量、方向正确。
5. 附件：添加、引用保护、`xdg-open` 系统打开；移除引用后删除。
6. 两个实例同时打开：第二实例只读横幅、所有编辑/导入入口不可用；关闭第一实例后重开可写。
7. 旧 Alpha 工作区：放入旧 `workspace.sqlite`/`documents`，启动后自动归档到 `legacy-archive-*` 并提示；新资料库为空。

## 5. 发布验收门槛

- `scripts/verify.sh` 全绿；`scripts/bench.sh` 与 `scripts/stress_large_pdf.sh` 结果记录在交付报告。
- Linux release 构建成功且 8 秒冒烟无崩溃；Android arm64 APK 构建成功且静态校验通过。
- 真机清单中标注“已验证”的项有设备/构建/SHA256/结果记录；未验证项明确列为限制，不得宣称完成。
- 交付文档（计划、架构/格式/协议/UX/测试、报告、README）同步更新；dist 产物与 `SHA256SUMS` 一致。
