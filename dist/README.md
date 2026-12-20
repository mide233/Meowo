# Meowo Alpha.18 构建产物（`1.0.0-alpha.18+18`）

- 版本：`1.0.0-alpha.18+18`（核心 `1.0.0-alpha.18`）
- 日期：2026-12-20
- 分支：`dev-agent`（基线 Alpha.17 `c3c9a3b`）
- 说明：本目录只包含本地内部测试产物，不是正式发布；APK 使用 Android Debug 证书签名，不能用于商店发布。
- 二进制文件由 `.gitignore` 忽略（`dist/*.apk`、`dist/*.tar.gz`）；版本库只跟踪本说明与 `SHA256SUMS`。

## 产物与校验

| 产物 | 大小 | SHA256 |
|---|---:|---|
| `meowo-1.0.0-alpha.18-linux-x64.tar.gz` | 41,978,824 B | `dd4a87dbe5241b958ff3726dc0d5a541b4abeda3daeeccde56ee1f95166d05f5` |
| `meowo-1.0.0-alpha.18-android-arm64.apk` | 32,915,830 B | `64e9a369f02e70b2960f7a4b5406b7652a1a9a5b74b177a0ec16c3684c2275eb` |

- 旧 Alpha.17 二进制已移除；`SHA256SUMS` 已更新，`sha256sum -c SHA256SUMS` 通过。
- Linux 包顶层目录 `bundle/meowo`；8 秒 `xvfb-run` 冒烟 `exit 124`（正常超时无崩溃）。
- Android APK：package `app.meowo`，versionCode `18`，versionName `1.0.0-alpha.18`，compileSdk 36，minSdk 31，targetSdk 36；仅 `arm64-v8a` 四个 `.so`：`libapp.so` 8,520,584 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,747,560 B；`scripts/build_android_apk.sh --verify-only` 静态校验通过。

## 验证与性能（2026-12-20 实测）

- `scripts/verify.sh --bench` exit 0：
  - Android bridge 静态断言与脚本语法通过；C++23 Debug 构建零告警；CTest wrapper **1/1** 通过；
  - GTest **126/126 用例、9 套件**；
  - `flutter gen-l10n` 通过；`flutter analyze` **No issues found**；Flutter **532/532、33 个测试文件**。
- Release 基准：`create_500_pages_ms` 43.77、`open_500_page_doc_ms` 3.70、`load_empty_page_in_500_doc_ms` 0.33、`save_20k_strokes_ms` 605.85、`load_20k_strokes_ms` 200.26、`save_single_element_avg_ms` **5.22**、`add_64mib_asset_ms` 241.97、`extract_64mib_asset_ms` 62.76、`peak_rss_mib` **139.42 MiB**（500 页后 RSS 11.93 MiB）。
- Release 压力测试 exit 0：
  - 120 MiB 矢量 PDF（125,830,077 B）：import 656.03 ms，render_svg **195.29 ms**（零拷贝 BLOB 流，0 临时文件，RSS 增量 0.00 MiB），get_page 0.29 ms，export 339.92 ms，峰值 RSS **13.51 MiB**，`vector=svg`；
  - 329 MiB PNG 回退 PDF（344,982,461 B）：import 1684.06 ms，export 9.29 ms，峰值 RSS **14.06 MiB**，`vector=raster`（`large_source_raster`）。

## Alpha.18 主要变化（schema v2 与 C ABI 严格不变）

1. **原生核心修复与零拷贝流化（`ab543c7`）**：修复 `fz_document_writer` SVG 渲染内存泄漏；新增 `sqlite3_blob_read` 零拷贝 MuPDF `fz_stream` 消除最高 128 MiB 临时文件提取；修复单实例只读工作区打开与 `bulk_purge_documents`/`empty_trash` 部分失败目录一致性；优化保存/加载/引用扫描/Markdown 导出/搜索预检热路径并消除全部 C++ 警告。
2. **生命周期、Android SAF 桥与正确性/无障碍加固（`102d09c`）**：`flushSync()` 防止 `dispose()` 静默丢失编辑；`MeowoApplication` 承接后台清理执行器与 24h picked-cache 清理，移出主线程 SAF 删除；修复失败批次合并顺序、手势提交、移动端 `LayersPanel` 冻结、阅读模式快捷键隔离，并彻底闭环 Alpha.17 真机两条观察（200% 竖屏双标签零裁切、正文样式自定义色块 a11y 命名）。
3. **模块化重构与 120Hz 零 `setState` 实时墨水（`8c053a4`）**：`_CanvasLiveInk` 解耦实时重绘；抽取 `reader_overlays.dart`；拆分 `editor_panels`、`reader_sheets`、`reader_scroll_view` 为职责清晰的子模块。
4. **专业墨水引擎、QuickShape、触控笔/多指手势与无摩擦阅读（`ebbc912`）**：单路径二次贝塞尔渲染消除荧光笔接头结珠；解析交点 `splitStroke` + 防穿隧扫描胶囊橡皮 + 实时橡皮圆环 + 仅擦除荧光笔 + 小/中/大尺寸；Draw-and-Hold QuickShape（直线/水平垂直吸附/矩形/圆椭圆）；`invertedStylus` 自动橡皮、120 ms 掌压抢占、双指撤销/三指重做、双击缩放；移动模式长按选词一键高亮/摘录、目录即时筛选、导航返回栈（`返回 X`）、进度条水平拖拽速览、笔迹 4 枚单点快速选色圆点、Markdown 快捷格式条；中英同步新增 11 个 ARB 键。

## 真机验证（Pixel 3 XL / Android 15 / API 35 / arm64-v8a）

- 已安装精确产物 `dist/meowo-1.0.0-alpha.18-android-arm64.apk`（`versionCode 18 / 1.0.0-alpha.18`）并在 Pixel 3 XL 完成端到端验证：冷启动 1483 ms、移动端 `LayersPanel` 实时新增图层、Markdown 格式条与正文样式对话框（观察 #2 修复）、快速选色圆点/零结珠荧光笔/橡皮选项菜单（仅擦除荧光笔+三档尺寸）、200% 字体竖屏双标签零裁切（观察 #1 修复，两关闭按钮均为 168×168 px、右边界 1433/1440 px）、零拷贝 SAF 导入 3 页 PDF、目录筛选 `Quantum` 自动展开与跳转、`返回 1` 返回栈胶囊、进度条水平拖拽速览、移动模式长按文本一键高亮与摘录；全程 logcat 零 FATAL/ANR/E/flutter/SIGSEGV。
- 详见 [Alpha.18 全量审计、重构与体验升级交付报告](../docs/agent/reports/2026-12-20-alpha18-audit-refactor-upgrade.md)。
