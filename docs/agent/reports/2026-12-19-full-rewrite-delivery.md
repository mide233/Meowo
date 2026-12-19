# 2026-12-19 · 全面重写交付报告（Alpha.9）

- 状态：`Delivered（Alpha.9 基线交付快照；交付后并行审计修复的最终门禁、基准、压力与当前源码构建已通过；dist 仍为审计前旧包未覆盖，修复后 E2E 未复测；工作树未提交）`
- 版本：`1.0.0-alpha.9+9`
- 负责人决策（2026-12-18）：全面重写 + Android/Linux + 仅保证新格式 + 最大技术自由度 + 完全重设计 UI + 自动门禁/基准/真机清单 + 分阶段提交 + 新 Alpha 包（不 push）
- 结论（Alpha.9 交付时）：核心、应用、界面、格式与文档已全面重写；交付时 C++ 32 项、Flutter 47 项测试与静态分析全部通过；Linux 压力/冒烟通过；Android arm64 APK 成功构建并静态校验；真机场景仍需按清单人工验收。交付后审计修复的最终 `scripts/verify.sh`（含最新 Linux `openFileWithSystem` `ProcessException` 包装修复）、基准、压力与当前源码 Linux/Android 构建均已通过（§8）；`dist/` 两个产物仍是**审计前旧二进制**，哈希/大小保持原值，未被覆盖。

---

## 1. 交付物（Alpha.9 历史产物，**dist 未被覆盖**）

| 产物 | 路径 | 大小 | SHA256 |
|---|---|---:|---|
| Linux x64 包 | `dist/meowo-1.0.0-alpha.9-linux-x64.tar.gz` | 41,588,565 B | `cfe675b554cac404e305f2c7558d6070e2eba0c893006152f9a1bf8523ccfb24` |
| Android arm64 APK | `dist/meowo-1.0.0-alpha.9-android-arm64.apk` | 31,833,967 B | `856a8d8f026dcbcb77fafb709ab1e741dc40d1d1f22f94111c713b681ce84783` |

> 以上两文件是 2026-12-19 交付时（审计修复前）的构建，哈希/大小**未变**；当前工作树审计修复后的构建位于 `apps/meowo/build/`（见 §4.4/§8），未覆盖 `dist/`。后续如覆盖 `dist/`，必须用 `scripts/build_android_apk.sh --verify-only` 重新校验并更新哈希，不得复用旧哈希描述新源码。

APK 静态信息（旧 dist 包实测；当前源码打包/校验见 §8）：
- package `app.meowo`，versionCode `9`，versionName `1.0.0-alpha.9`，minSdk 31，targetSdk 36
- `lib/arm64-v8a/`：`libapp.so` 7,537,544 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,472,960 B、`libdartjni.so` 131,248 B；**旧包同时还包含 `lib/armeabi-v7a/libdartjni.so` 与 `lib/x86_64/libdartjni.so`**，因此“唯一 ABI=仅 arm64-v8a”只对主运行库成立，APK 内含非 arm64 条目。审计后 `build.gradle.kts` 已排除其他 ABI；当前源码构建的 `app-release.apk` 已通过新版静态校验（§8），但未覆盖本旧包。
- 签名：Android Debug 证书（`CN=Android Debug`，SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`；旧 dist 包实测记录）
- Linux bundle 静态链接 MuPDF；8 秒冒烟启动 `exit 124`（正常超时），日志仅 Impeller/光标主题提示，无崩溃。

---

## 2. 重写架构摘要

### 2.1 原生核心（`packages/meowo_core/native`）

- 拆分 `core.cpp`（句柄表与 C ABI）、`common/{error,sqlite,util}`、`workspace.*`（目录/锁/只读/归档/文件夹/回收站/设置/搜索/资产入口）、`document_store.*`（schema v2 + 实体批次 + 不变量）、`asset_store.*`（流式 BLOB）、`book_ops.cpp`（导入/导出编排）、`mupdf_import.cpp` / `mupdf_export.cpp`。
- 统一错误 JSON `{"code","message"}`；C ABI 捕获全部异常；句柄表用 `shared_ptr` 避免 close/invoke 竞态。
- 工作区 `flock` 失败时以只读模式打开（取代旧独占拒绝）；只读白名单集中控制。
- 旧/损坏工作区自动归档到 `legacy-archive-<时间戳>/`，记录路径到 `workspace_info.legacyBackup`。

### 2.2 数据格式 v2（不兼容旧 Alpha）

- `workspace.sqlite`：`folders/documents/settings`；文档目录是可重建索引（启动 `reconcile_catalog` 修复/清理）。
- `.meowo`：`document/pages/layers/elements/assets` 规范化表；页/层/元素级增量 `save_document` 批次事务，校验索引连续、1–5 层、`paged` 1–500 页（500 上限不适用于 `book`）、无限画布单页、书籍源页几何/结构/正文不可变但可批注/源页顺序不可变。
- 资产：`zeroblob` + `sqlite3_blob_open/write/read` 1 MiB 分块；512 MiB 上限；引用保护扫描元素/正文 Markdown/书籍源；快照导出使用 SQLite backup 生成单文件。

### 2.3 Dart 应用

- 强类型不可变模型（`core/models.dart`），FFI 客户端解析错误 JSON 为 `MeowoException(code,message)`。
- `MeowoRepository`：本地快操作同步；导入/导出/快照/PDF 渲染/添加资产走 `Isolate.run` 短生命周期 worker（`acquireLock=false`，不扫描/清理目录）。
- `SaveBatch` + `diffPage` 最小 diff；`EditorController` 懒加载当前页（LRU 16）、命令式历史（前后页模型引用；≤100 步 / 48 MiB）、650 ms debounce + 3 s 上限、失败保留 pending 并阻止离开。
- 图片资产提取到临时文件后流式解码（`ImmutableBuffer.fromFilePath` + `ImageDescriptor`，审计后）：LRU 48 张 / 128 MiB，pin/lease 保护，淘汰延迟释放；书页 SVG 解析按当前页保留。
- 画布：原始指针事件（鼠标/触控/笔）；双指缩放平移、滚轮缩放、中键平移、手型拖动翻页、选择移动/缩放/套索、像素擦除切分笔迹；整页/无限画布静态画面 `ui.Picture` 缓存；画布、缩略图、PNG 与 PDF 叠加层共用 `page_painter.dart`。
- 统一 PDF 导出：Dart 逐页渲染 ~300 DPI 非笔迹叠加层（普通页含纸张背景、源页透明），C++ MuPDF 逐页写入（源页矢量 + 叠加层/矢量笔迹方向一次变换；普通页叠加层在笔迹下）；支持进度文件、取消、覆盖保护、PNG 回退报告、无限画布 region 偏移。
- Android 文件桥：`MainActivity.kt` MethodChannel `app.meowo/files`；SAF `ACTION_CREATE_DOCUMENT` 选择目标，流式 `copyFileToUri` 写入；`FileProvider` 打开附件。Linux 保持 `file_selector` 保存位置 + `xdg-open`。

### 2.4 界面与本地化

- 全新 Material 3 暖纸设计（主题令牌 `lib/ui/theme.dart`）。
- 资料库：宽屏侧栏 + 卡片网格；窄屏筛选 + 弹层；搜索/排序/文件夹/收藏/回收站/多选批量/导入进度/设置。
- 编辑器：标签栏、顶栏（保存状态/撤销/重做/图层/导出菜单）、响应式画布工具栏、页面总览缩略图网格、图层侧栏/底部弹层、选择上下文条、Markdown 源码/预览、图片编辑、压感曲线、附件面板、PDF 范围/覆盖/估算/进度/报告对话框、只读横幅、键盘快捷键。
- 本地化：`flutter_localizations` + `gen-l10n`，`app_en.arb` / `app_zh.arb` 键集一致（`l10n_test`）；审计后错误码/常见回退原因/已知导出警告兼容模式已扩展中英映射，未识别错误保留原文、未识别回退原因显示 unknown（见 §8）。启动错误页按系统语言显示并支持深浅主题。

---

## 3. 针对原痛点的对应修复

| 痛点 | 处理 |
|---|---|
| 329 MB / 120 MB PDF OOM | 源文件、页面 PNG、附件文件路径流式读写；按路径 MuPDF 探测/渲染；>128 MiB 自动 `raster` 且不提取源 BLOB；图片缓存改为 `ImmutableBuffer.fromFilePath` 流式解码（审计后）；页面/历史/缓存有上限 |
| 附件/图片内存 | `add_asset_file` worker + 流式写入；`extract_asset` 流式提取（仍同步在主线程，见 §8 限制）；图片文件流式解码 + LRU/lease；无 base64 |
| 保存与恢复可靠性 | 实体级事务保存；失败保留 pending + 状态栏重试 + 阻止切页/关闭/导出；生命周期 flush/退出拦截；崩溃后已提交批次保留、临时文档原子 no-replace 发布（审计后增强）；第二实例只读；只读目录 immutable 回退（审计后） |
| 手写/翻页/缩放流畅度 | 静态画面 Picture 缓存 + 实时叠加；懒加载页面；有界撤销（审计后修正字节权重）；滚动/缩略图串行缓存（缩略图 FIFO 32）；翻页滑动/阈值/回弹；高亮改 source-over 修 Impeller 卡死（未复测） |
| PDF/EPUB 批注与导出 | 统一 MuPDF 矢量导出、源页旋转/裁剪方向修复、笔记页、PNG 回退原因/细节、加密 PDF 密码流程、导出进度/取消检查点/原子覆盖/报告、压平可见注释/表单外观、叠加层/目标校验（审计后） |
| 界面易用性与本地化 | 全新自适应界面、中英全量本地化、统一主题、Tooltip/快捷键（编辑器全局+方向/缩放）、200% 字体/横屏滚动、错误对比度、空状态/错误反馈、只读 UI/进程级 Android 引擎（审计后） |
| 构建与文档可复现 | 脚本去除个人路径、`build_mupdf.sh`、`verify.sh` + `check_android_bridge.py`、APK 精确静态校验、`bench.sh`、`stress_large_pdf.sh`、根 README/AGENTS、新文档集、旧文档归档、审计报告 |

---

## 4. 验证证据

### 4.1 自动门禁（`scripts/verify.sh`，Alpha.9 交付时与当前工作树最终复跑）

> 下述 32/47 为 **Alpha.9 交付时**记录；审计加固后的当前最终源码门禁为 **CTest 63/63、Flutter 86/86**，`scripts/verify.sh` 退出码 0（含最新 Linux `openFileWithSystem` `ProcessException` 包装修复），见 §8 与 `2026-12-19-parallel-audit-hardening.md`。

```text
交付时：CTest 32/32；flutter analyze 零问题；flutter test 47/47
当前最终：verify.sh exit 0；CTest 63/63；flutter analyze 零问题；flutter test 86/86；Android bridge static checks passed；scripts bash -n 通过
```

覆盖重点：工作区/目录重建/只读/归档、schema 与批次不变量、流式资产逐字节、引用保护、矢量/加密/EPUB/Markdown 导入、旋转裁剪页矢量导出方向、PNG 回退方向、无限画布区域导出、取消/覆盖/进度、编辑器撤销重做/擦除/选择/图层/页面结构/保存失败、PDF 导出 Job、Widget 新建/手机布局/画笔/选择/多选/回收站/只读/语言主题。

### 4.2 基准（`scripts/bench.sh`，Release，Linux x64；审计修复后复测）

| 指标 | 结果 |
|---|---:|
| 创建 500 页（批量） | 20.27 ms |
| 打开 500 页文档 | 2.45 ms |
| 加载 500 页中空页 | 0.37 ms |
| 保存 20k 笔迹页 | 502.74 ms |
| 加载 20k 笔迹页 | 179.44 ms |
| 保存单元素平均 | 5.41 ms |
| 写入 64 MiB 资产（流式） | 130.43 ms |
| 提取 64 MiB 资产（流式） | 25.84 ms |
| 500 页后 RSS | 11.83 MiB |
| 20k 笔迹后 / 峰值 RSS | 144.54 MiB（含测试 JSON 夹具） |

### 4.3 大 PDF 压力（`scripts/stress_large_pdf.sh`，Linux x64；审计修复后复测，exit 0）

| 场景 | 源大小 | 导入 | 矢量/回退 | 导出 | 峰值 RSS |
|---|---:|---:|---|---|---:|
| 120 MiB | 125,830,077 B | 430.41 ms | SVG 可用，2 页渲染 226.51 ms | 2 页矢量，226.49 ms，fallback 0 | 16.10 MiB |
| 329 MiB | 344,982,461 B | 1216.71 ms | `raster` / `large_source_raster` | 2 页 PNG 回退，8.82 ms | 16.27 MiB |

（Linux 进程峰值；Android 真机仍需验证内存/临时磁盘行为。）

### 4.4 构建

- Linux release：`scripts/build_linux_app.sh` 构建成功；当前源码 bundle `apps/meowo/build/linux/x64/release/bundle/meowo`，8 秒冒烟 `exit 124`（正常超时），无崩溃。
- Android release：`scripts/build_android_apk.sh` 构建成功；当前源码 APK `apps/meowo/build/app/outputs/flutter-apk/app-release.apk`，31,853,350 B，脚本静态校验 `arm64-v8a, 1.0.0-alpha.9+9`，debug 签名。该产物位于 `apps/meowo/build/`，未覆盖 `dist/`（§1）。
- 未 push；未发布 GitHub Release；无正式签名。

---

## 5. 提交记录

```text
05f02c2 refactor(core): rewrite normalized storage, streaming assets and unified PDF export
5ca4ebb refactor(app): rebuild typed Flutter UI, localization and editor pipeline
d78ab65 docs: document rewrite architecture, verification and alpha.9 packaging
```

以上为 Alpha.9 交付时已有提交记录；交付后并行审计修复目前位于未提交工作树，等待/随后由负责人本地提交，不 push（当前提交记录参见 `git log`）。

---

## 6. 仍需人工验收（未完成项）

当前环境 `adb devices` 无设备，因此以下项目**未验证**，必须在真实 Android 设备 + Linux 桌面上按 `docs/agent/testing.md` §4 清单执行：

1. Android 安装/启动、中文/英文切换与持久化、浅/深色。
2. 真机手写压感、延迟 P95（目标 <50 ms）、基础掌拒（活动笔期间忽略触摸，非完整掌拒）/双指/翻页手势；高亮笔复测。
3. 120 MiB / 329 MiB PDF 真机导入、翻页、批注、导出、内存与临时磁盘；>500 页确认；EPUB/加密 PDF/Markdown 流程。
4. Android SAF 保存（Downloads/云盘）、附件系统打开；Linux 导出位置/覆盖确认/xdg-open。
5. 强杀进程恢复、第二实例只读、旧工作区归档提示。
6. 200% 字体/无障碍扫描/键盘焦点；外接键盘快捷键。
7. Linux 真实数位板/触屏（若具备）与 xdg-open 附件。

---

## 7. 已知限制（必须随发布说明披露）

- Windows 工程与 Windows Ink 未实现；本轮只交付 Android arm64 + Linux x64。
- Android APK 使用 debug 签名；不能用于商店/正式分发。
- 无 OCR、阅读器内 PDF 文本层/选择/书内搜索/大纲/内部链接；资料库搜索**包含导入时提取的页文本**（≤256 KiB/页）；EPUB/加密/超 128 MiB PDF 固定页 PNG；Markdown 预览为已停止维护的 `flutter_markdown`（无完整 LaTeX/代码高亮）。
- 书籍固定页不提供可重排/文本重排；源页不可删/重排，源页几何/结构/正文/textContent 不可改，但可在源页批注与插入笔记页；500 页上限仅适用于 `paged` 文档。
- 未实现页面拖拽重排、桌面拖放导入、系统打印、双页/连续视图、选区内旋转/翻转/对齐/编组等。
- 旧 Alpha `.meowo` 不做在线迁移；旧工作区自动归档但新资料库不会列出归档文档。
- 完整 AGPL-3.0 文本与最终依赖许可证包未入库/未随包分发；正式发布前必须补齐（见 `LICENSE`、`THIRD_PARTY_NOTICES.md`）。
- 未建立正式覆盖率门禁、fuzz、长时间稳定性（2 小时课堂日）与独立安全审计；搜索使用 LIKE 子串而非 FTS5。

---

## 8. 交付后并行审计修复与当前状态（工作树未提交；dist 未覆盖）

> 详见 `docs/agent/reports/2026-12-19-parallel-audit-hardening.md`；本节纠正上文已过时的当前状态，同时保留 §1 历史产物与交付时快照。

- **当前源码验证（最终）**：`scripts/verify.sh` 退出码 0（含最新 Linux `openFileWithSystem` 的 `ProcessException` 包装修复）；CTest **63/63**（7 suites）、`flutter analyze` 零问题、`flutter test` **86/86**（原 47 项含在 86 内，新增 6 个 `audit_*` 测试文件共 39 项）、`python3 scripts/check_android_bridge.py` 通过、全部脚本 `bash -n` 通过。
- **审计修复后基准与压力**：`scripts/bench.sh`（Release，Linux x64）：创建 500 页 20.27 ms、打开 500 页文档 2.45 ms、加载空页 0.37 ms、保存 20k 笔迹 502.74 ms、加载 20k 笔迹 179.44 ms、保存单元素平均 5.41 ms、写入 64 MiB 资产 130.43 ms、提取 64 MiB 资产 25.84 ms、500 页后 RSS 11.83 MiB、20k 笔迹后/峰值 RSS 144.54 MiB（含测试 JSON 夹具）。`scripts/stress_large_pdf.sh` exit 0：120 MiB PDF（125,830,077 B）导入 430.41 ms、SVG 渲染 226.51 ms、2 页矢量导出 226.49 ms、fallback 0、峰值 RSS 16.10 MiB；329 MiB PDF（344,982,461 B）导入 1216.71 ms、2 页 PNG 回退导出 8.82 ms、`raster`/`large_source_raster`、峰值 RSS 16.27 MiB。
- **当前源码构建**：Linux release bundle `apps/meowo/build/linux/x64/release/bundle/meowo` 构建成功，8 秒冒烟 `exit 124`（正常超时）无崩溃；Android arm64 release APK `apps/meowo/build/app/outputs/flutter-apk/app-release.apk` 31,853,350 B，脚本静态校验 `arm64-v8a, 1.0.0-alpha.9+9`，debug 签名。构建产物位于 `apps/meowo/build/`，未复制到 `dist/`。
- **dist 未覆盖**：§1 两个产物仍是审计前 Alpha.9 旧二进制，哈希/大小保持原值；旧 APK 含非 arm64 `libdartjni.so` 切片且不含新修复，不能作为新源码验收证据。新源码的 `build_android_apk.sh` 已排除非 arm64 ABI 并校验精确 `.so` 集合；当前源码 APK 位于 `apps/meowo/build/`，后续如覆盖 `dist/` 需更新哈希与说明并重跑校验/冒烟。
- **工作树状态**：改动尚未提交，等待/随后由负责人本地提交，不 push（提交记录参见 `git log`）；未发布；无正式签名。
- **主要源码修复**：每句柄 invoke mutex；三态工作区探测/忙碌不归档；只读只读连接 + 无旁文件 immutable 回退；worker 不创建/归档/清理；严格 schema/字段/路径/UTF-8 标题 500 字节；原子 `publish_temp_file`（no-replace/普通文件覆盖/拒绝目录与符号链接/保留已有目标）；归档含 journal 并回滚；删除文件失败保留 catalog；源页正文/textContent 不可改但元素可批注；删页 pending 清理、历史权重、页缓存 LRU 16、流式图片解码/lease；PageThumbnailCache 为 32 项 FIFO；`extract_asset` 仍同步；MuPDF 长元数据 UTF-8、owner-only 加密识别、内容识别 PDF/EPUB、注释/表单外观压平、叠加层校验/警告、取消检查点、失败保留目标、泄漏修复；Dart/Android 进程级 FlutterEngine、SAF open/copy/delete/cancel 与实际显示名、FileProvider 仅 `cache/meowo-open`；UI 200%/横屏滚动、PopScope 返回、整编辑器快捷键、错误对比度、高亮笔 source-over、活动笔/touch 隔离、单复数/只读入口。
- **模拟器 E2E 基线与待办**：2026-12-19 在临时 x86_64 模拟器（现已 `adb emu kill` 停止，AVD/镜像/临时目录保留）跑基线，发现高亮笔 Impeller 卡死、附件打开失败、返回重开误只读、旋转/200% 截断、SAF 重名文件名、复数/tooltip/源页提示等问题；均已在源码修复并有单测/静态校验，当前源码 APK 已构建并通过静态校验，但**未在 Android 真机或修复后模拟器安装复测**，不得声称已通过。
- **仍未实现/限制**：完整掌拒（仅基础活动笔/touch 隔离）、阅读器内 PDF 文本层/选择/书内搜索；`extract_asset` 主线程同步；PageThumbnailCache FIFO；核心警告历史兼容字符串（Dart 只映射已知模式、未识别回退原因显示 unknown）；高亮 source-over 与 Android 进程/SAF 修复在真机/修复后模拟器未复测；Windows/正式签名/AGPL 完整文本/覆盖率/fuzz/独立审计未完成。
