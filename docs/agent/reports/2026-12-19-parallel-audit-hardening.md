# 2026-12-19 · 并行审计与加固报告（Alpha.10）

- 状态：`Fixes complete + Alpha.10 packaged + x86_64 模拟器关键项复测通过（历史报告：当时修复与 Alpha.10 打包已分阶段本地提交，未 push；当时最终门禁、基准、压力、Linux/Android 构建与 dist 静态校验通过；高亮/返回重开/附件/SAF 实际名已在 Alpha.10 x86_64 模拟器复测通过，未复测项与真机限制见 testing.md §5.3；**后续 Alpha.11 已覆盖 dist 并移除 Alpha.10 产物，当前状态见 Alpha.11 报告与 HANDOFF**）`
- 日期：2026-12-19
- 范围：在 Alpha.9 全面重写交付后，按 8 条并行审计线检查源码、测试、文档、打包与 Android 模拟器基线；修复后运行最终自动门禁、基准、压力与当前源码构建，并补充单测/静态校验。
- 不在本报告范围：正式签名、发布、push、真实 Android 设备验收。

---

## 1. 审计线与主要发现/修复

### 1.1 原生存储与工作区（SQLite / workspace / document_store）

- **工作区打开与并发**：`invoke_mutex_` 串行同一句柄上的并发 `meowo_invoke`；修复 `Database::backup_to`/目录处理；句柄 `shared_ptr` 与全异常路径 `noexcept` 错误设置。
- **三态探测与只读**：`probe_workspace_db` 区分 `Valid / InvalidFormat / Unavailable`；只读工作区与文档改为 SQLite 只读连接 + `query_only=ON`，在无 `-wal/-shm` 旁文件时可用 immutable URI 回退读取只读目录中的 WAL 文档；遇到 busy/locked/临时 I/O 错误返回 `workspace_unavailable`，不再误归档有效/忙碌工作区。
- **worker（`acquire_lock=false`）限制**：要求已有资料库目录与 `workspace.sqlite`，绝不创建、归档或执行启动扫描/清理；旧格式返回 `workspace_format_unsupported`，缺失返回 `workspace_unavailable`。
- **旧工作区归档**：纳入 `workspace.sqlite-journal`，移动失败时回滚已移动条目并清理空归档目录，返回 `workspace_archive_failed`。
- **严格 schema / 字段 / 路径**：文档 DB 校验全部表列与主键、必须恰有一行 `document`、元数据 JSON 严格解析、标题/元素有效 UTF-8 与字段类型/范围；页面尺寸上限 20000 pt；请求字段严格类型（整数范围、布尔、有限浮点、数组元素为字符串）；路径拒绝 NUL 与非法 UTF-8；源文件校验目录/FIFO/设备/普通文件，目标校验普通文件/目录/符号链接/特殊文件。
- **标题 UTF-8 截断**：`validate_title` 按完整 UTF-8 码点截断到 500 字节，避免截出非法 UTF-8 导致 catalog/资料库 JSON 序列化失败；Dart 输入框同步 200 字符 / 500 UTF-8 字节限制。
- **原子发布与删除**：新增 `publish_temp_file`（`renameat2(RENAME_NOREPLACE)`，回退 `link+unlink`；overwrite 仅替换普通文件，拒绝目录/符号链接/特殊文件，失败保留 temp 与已有目标）；创建/导入/Markdown/快照/PDF/extract/progress 走临时文件发布；`purge/empty_trash/bulk_purge` 先校验并删除文件（失败返回 `storage_failed`，保留 DB 行与文件），再提交 catalog 删除。
- **目录重建**：`reconcile_catalog` 对存在但暂时损坏/不可读的文档保留已有 catalog 行及文件夹/收藏/回收站元数据；仅清理确认不存在的文件行。
- **源页语义**：`book` 源页的几何/背景/来源字段及 `body`、`textContent` 均不可修改，源页不可增删/重排；但允许在源页图层上添加批注元素（笔迹/文本/图片/附件）。非 `book` 文档不允许笔记页。

### 1.2 MuPDF 导入/导出

- **导入元数据/路径**：元数据由固定 512 字节栈缓冲改为动态堆读取（每字段上限 64 KiB）并按 UTF-8 安全复制，避免长中文标题/作者被截断；支持 Unicode 路径/输出目录；识别 owner-only 加密（无用户密码但加密）并标记 `encrypted=true`、走 `raster`/`encrypted_pdf`。
- **内容探测**：`probe_book`/`import_book` 按内容识别 PDF（`%PDF-`）与 EPUB（zip 头 + `application/epub+zip`），不再依赖扩展名。
- **导入校验/清理**：源文件必须普通可读文件；目录/FIFO/设备/不可读返回 `file_unreadable`；Markdown ≤8 MiB 且必须有效 UTF-8；逐页 PNG 大小/存在校验；临时渲染目录与 `.import-*.meowo` 失败清理，发布使用 no-replace。
- **导出正确性**：源页通过 `fz_run_page` 重放页面内容与可见注释/表单外观，再由 flatten device 将文字转轮廓（去掉可交互/可搜索文本层与注释/表单对象）；保留页面盒、旋转、UserUnit、Group 等属性。
- **叠加层校验与警告**：`overlayDir/overlay-<pageIndex>.png` 校验普通文件/PNG 签名；空文件、缺失、非普通文件、读取/嵌入失败产生警告而非静默跳过；`export_pdf` 预检与 `build_book_pdf` 二次校验。
- **取消与临时文件**：取消检查贯穿导出开始、源 PDF 提取前后、每页、MuPDF 设备回调（10 ms 节流）、笔迹路径循环、页面写入与最终保存；取消/失败不覆盖已有目标，保存后取消会删除临时输出；`pdf_save_document` 结果与临时目标发布分离，修复 `pdf_device`/flatten 引用与重复导出缓冲泄漏。
- **回退原因**：明确 `source_open_failed`、`source_not_pdf`、`encrypted_pdf_no_password`、`missing_page_bitmap`、`source_unavailable`、`vector_render_failed` 等及 `detail`；损坏源 PDF 回退存储 PNG；fallback PNG 读取上限 64 MiB。
- **导出进度/警告文本**：进度为尽力而为；核心警告仍返回既有英文/中文兼容字符串，由 Dart `localizedPdfWarning` 识别已知模式本地化，未知警告原样保留（见 §4 仍未覆盖项）。

### 1.3 Dart 状态、保存与缓存

- **删除页 pending 修复**：`SaveBatch.deletePage` 记录/清理已持久层上的待写元素与顺序（`deletePageLayers`）；`EditorController` 删除/复制/插入页传递图层 ID，修复“编辑已有页后立即删页”导致保存外键失败。
- **历史权重**：`estimateDiffWeight` 计入同 ID 元素的原地修改、正文与图层属性变化，48 MiB / 100 步上限不再只对增删实体生效。
- **页面 LRU**：`_cachePage` 淘汰最旧非当前页，修复当前页为最旧项时缓存超过 16 页。
- **导航/手势/生命周期**：切换页/标签/导出/flush/撤销重做前提交未结束的擦除与选择变换；`goToPage` 加载失败保持原页与索引；`disposed` 后拒绝变更/flush；异步插入资产在销毁后回滚未引用资产；只读仓库在 Dart 侧对 `add_asset_file`/`import_book`/`import_markdown` 等 worker 写操作直接返回 `workspace_read_only`。
- **模型与几何**：严格解析点/元素，无效点或未知类型跳过（`CanvasElement.fromJson` 未知类型仍抛异常）；图片旋转使用视觉边界参与命中/缩放/无限画布包围盒；修复超大页码、共线多边形、擦除多片段被 64 段限制丢弃。
- **缓存/任务**：`AssetImageCache` 改用 `ImmutableBuffer.fromFilePath` + `ImageDescriptor` 流式解码，超大单图按像素上限降采样，引入 pin/lease 防止渲染期间被淘汰（48 张 / 128 MiB，延迟 800 ms 释放）；`BookVectorCache` 支持 desired/retired 恢复；`PageThumbnailCache` 增加错误/清空 epoch 保护（仍为 32 项 FIFO，见 §4）；`PdfExportJob` 防重入/销毁后使用并统一清理临时目录；`editor_controller` 图层隐藏后再显示会重新加载图片资产。
- **元数据/错误**：`error_text.dart` 扩展错误码映射，未知 `MeowoException` 保留原始 `message`；不友好/未识别错误不再被通用文案吞掉；`export_models` 大页码解析溢出转为格式错误。

### 1.4 UI / UX / 无障碍

- **200% 字体与横屏**：资料库窄屏改用 `CustomScrollView` slivers，网格卡片高度随文字缩放增长；创建/设置/页总览/导出/输入/图片/压感曲线等对话框可滚动并约束宽度；编辑器顶栏/选择栏/底栏改为最小高度、横向滚动、文本省略；修复 360 px 宽/200% 字体/横屏截断与收藏星标/菜单重叠；增加单复数计数（1 document/page）。
- **返回与导出**：MeowoShell 使用 `PopScope`，有活动文档或导入中不直接退出；系统返回先 flush 并回资料库（失败阻止）；PDF 导出在进度对话框期间禁止返回/误关闭，导出互斥；SAF 复制期间保持进度阶段显示；PNG 桌面导出改为临时文件 + rename；导出/失败/取消 finally 清理目标或 SAF 文档。
- **快捷键与输入**：`CallbackShortcuts` 提升到整个编辑器，Tab 遍历后仍可用；增加方向键平移、`+/-` 缩放、`0` 适应页面；输入框支持空值校验、UTF-8 字节限制、聚焦全选；Markdown 宽屏预览随输入实时刷新；压感曲线对话框支持横屏滚动与键盘选点/±5% 调节及语义滑块；图片旋转预览按旋转后视觉比例适配；颜色选择有本地化色名与语义标签；错误 SnackBar 使用 `onErrorContainer` 对比度；底层弹层错误改用对话框提示；启动错误页支持深色主题、复制成功提示。
- **只读/语言/提示**：只读模式隐藏图层菜单/附件删除/清空回收站等入口；图层面板 tooltip 区分隐藏/显示、锁定/解锁；页面总览与资料库使用单复数文案；书籍提示更新为“源页内容与结构只读；可直接在源页批注，插入笔记页可编辑正文”；文件夹内新建文档继承当前文件夹；清空回收站确认计数按全部回收站文档（不受搜索过滤影响）；资料库搜索框返回后保持同步。
- **画布输入/渲染**：高亮笔由 `BlendMode.multiply` 改为普通 `source-over`（alpha 0.38×opacity）以规避 Android Impeller 基线卡死；活动非触摸指针（笔/鼠标）期间忽略 touch 指针（基础掌拒隔离），鼠标右键/非主键忽略；双指缩放第二指逻辑与剩余 touch 跟踪修复；视口旋转/resize 保持缩放中心并重新居中页面；页边距随视口自适应。
- **Android 文件桥**：`MainActivity` 新增 `openDocument`（SAF 选择后后台 1 MiB 流式复制到 `cacheDir/meowo-picked-*`）、SAF 显示名查询/回传（修复 `(1)` 重名文件显示）、`cancelCopy`/`deleteDocument`、后台线程 copy、Activity 销毁时终结异步结果并清理临时文件；FileProvider 仅暴露 `cacheDir/meowo-open/`，兼容旧 `code_cache` 路径时后台 staged 到 `meowo-open`；无可用 viewer 返回 `no_handler` 映射为本地化“不支持/无法打开”；Linux `openFileWithSystem` 捕获 `ProcessException`（最新小修复）。
- **Android 进程/Activity 生命周期**：新增 `MeowoApplication` 持有进程级单一 `FlutterEngine`，`MainActivity` 复用引擎并 `shouldDestroyEngineWithHost=false`；避免按返回键销毁 Activity 后同进程重开时新开工作区句柄落入只读，真实第二进程仍受原生 flock 限制。
- **Android 打包/静态校验**：`build.gradle.kts` 排除 `lib/armeabi-v7a/x86/x86_64/mips/mips64`；新增 `scripts/check_android_bridge.py` 校验 FileProvider 路径/authority、MethodChannel 方法、进程级引擎、脚本路径与 APK 校验逻辑；`build_android_apk.sh` 构建后/`--verify-only <apk>` 静态断言包名、版本、仅 arm64 条目与 `libapp.so/libdartjni.so/libflutter.so/libmeowo_core.so` 集合。

### 1.5 运行时对抗与构建脚本

- 畸形请求（非法 UTF-8/过深 JSON 嵌套/错误字段类型/NUL 路径/非法 pageIndex）返回稳定错误码；JSON 错误与响应文本经过 UTF-8 清理；发现并修复存储异常 JSON 时错误码误报 `bad_request`（改为 `internal_error`）。
- 路径边界：源/目标为目录、FIFO、设备、符号链接时的拒绝/保留行为；发布失败保留旧目标；只读目录 + WAL 文档可读；忙碌工作区探测不归档；worker 不创建/归档；并发 `delete_asset` 与写事务引用竞争（事务内扫描保证 `asset_in_use` 或串行化）。
- 脚本：所有脚本统一 `MEOWO_MUPDF_ROOT`/`MEOWO_MUPDF_CACHE_DIR` 处理、参数校验（未知参数报错）、`build_mupdf.sh --skip-android` 与 NDK 缺失显式失败、Linux bundle 递归复制非系统依赖并检查未解析库、stress 总是重新构建；`scripts/verify.sh` 首先运行 Android bridge 静态校验并拒绝未知参数。全部脚本 `bash -n` 通过。

### 1.6 文档一致性与本报告

- 同步 `architecture.md / format.md / protocol.md / ux.md / testing.md / decisions.md / README.md / AGENTS.md`：更正 C ABI 实际 6 个函数、源页“正文/结构只读但可批注”、严格字段/路径/错误码、原子发布/overwrite 语义、只读 immutable 回退、PDF 注解/表单外观压平、取消检查点、警告兼容字符串、PageThumbnailCache FIFO、资料库搜索含提取文本但无阅读器内文本层/搜索、文档标题 UTF-8 字节限制、ABI 打包校验、Alpha.10 x86_64 模拟器复测状态与未复测项。

### 1.7 Android 模拟器 E2E 基线（2026-12-19 基线 APK，修复前）

详见 `docs/agent/testing.md` §5.3 与 `/tmp/opencode/emulator-qa/FINDINGS.md`（模拟器基线产物）。主要基线问题均已做源码修复 + 单测/静态校验；**Alpha.10 x86_64 模拟器已复测高亮、返回重开、附件打开与 SAF 实际文件名为通过**（见 `testing.md` §5.3 与 `2026-12-19-alpha10-packaging-and-emulator-retest.md`）；真机未验证，其余未复测项如下：

1. 高亮笔在 Android Impeller/GLES 模拟器触发 raster 线程 100% CPU、画面冻结/重影，重开仍复现 → Flutter 画笔改为 source-over；PDF 导出仍为 Multiply 矢量路径；新增像素单测。
2. 附件“用系统应用打开”失败并显示通用错误 → FileProvider 收窄到 `cacheDir/meowo-open`、旧路径后台 staging、`no_handler`/`open_failed` 映射与预览文件校验；新增静态校验。
3. 返回键结束 Activity 后同进程重开误显示只读 → `MeowoApplication` 进程级 FlutterEngine 复用与 Activity 销毁异步清理；增加生命周期测试/静态检查。
4. 旋转/resize 后页面偏移或移出屏幕、200% 字体/横屏下弹窗与资料库内容截断、收藏星标与菜单重叠 → 画布缩放中心重算/重排、响应式滚动与 200% 布局修复 + widget 测试。
5. SAF 重名文件显示名不准确（实际为 `name (1).pdf`）→ 查询并回传 provider `DISPLAY_NAME`，复制完成后更新显示名；新增 Dart/静态检查。
6. 其他：页面总览复数文案、图层显隐/锁定 tooltip、源页提示与只读菜单、水印等；已修 + 单测。
7. 模拟器成功覆盖的基线流程（PDF/EPUB/加密 PDF/Markdown 导入与回退报告、SAF 导出/取消清理、PNG/PDF/.meowo 导出、搜索/文件夹/多选/回收站/设置持久化等）作为后续回归参考；当前模拟器已 `adb emu kill` 停止，AVD/系统镜像与临时目录保留，清理步骤见 `testing.md` §5.2。

---

## 2. 验证结果（最终复跑）

最终 `scripts/verify.sh` 退出码 0（2026-12-19，审计修复工作树，已包含最新 Linux `openFileWithSystem` 的 `ProcessException` 包装修复）：

- **CTest：63/63 通过**（7 个测试套件：`Workspace` 18、`DocumentStore` 7、`AssetStore` 6、`BookImport` 11、`BookExport` 11、`MupdfImport` 3、`MupdfExport` 7；单可执行 `meowo_core_tests`）
- **`flutter analyze`：No issues found**
- **`flutter test`：86/86 通过**（原 47 项 + 新增 `audit_dart_fixes_test.dart` / `audit_ui_canvas_test.dart` / `audit_ui_dialog_test.dart` / `audit_ui_editor_test.dart` / `audit_ui_library_test.dart` / `audit_ui_unit_test.dart` 共 39 项）
- **Android bridge 静态校验通过**（`python3 scripts/check_android_bridge.py`）
- **脚本语法校验通过**（`bash -n scripts/*.sh`）

### 2.1 基准（审计修复后，Release，Linux x64，`scripts/bench.sh`）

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
| 20k 笔迹后 / 峰值 RSS | 144.54 MiB（含测试 JSON 夹具） |

### 2.2 大 PDF 压力（审计修复后，`scripts/stress_large_pdf.sh` exit 0，Linux x64）

| 场景 | 源大小 | 导入 | 矢量/回退 | 导出 | 峰值 RSS |
|---|---:|---:|---|---|---:|
| 120 MiB | 125,830,077 B | 430.41 ms | SVG 可用（2 页渲染 226.51 ms） | 2 页矢量，226.49 ms，fallback 0 | 16.10 MiB |
| 329 MiB | 344,982,461 B | 1216.71 ms | `raster` / `large_source_raster` | 2 页 PNG 回退，8.82 ms | 16.27 MiB |

### 2.3 Alpha.10 构建与打包（2026-12-19）

- **Linux release bundle**：`scripts/build_linux_app.sh` 构建成功；`apps/meowo/build/linux/x64/release/bundle/meowo` 8 秒冒烟 `exit 124`（正常超时），无崩溃；已打包为 `dist/meowo-1.0.0-alpha.10-linux-x64.tar.gz`（41,669,160 B，SHA256 `83b22444119ca1d6fb18400b217491eb887535df0053aa8ac5dd0140e163fa6c`）。
- **Android arm64 release APK**：`scripts/build_android_apk.sh` 构建成功；`apps/meowo/build/app/outputs/flutter-apk/app-release.apk`，31,853,354 B，脚本静态校验 `arm64-v8a, 1.0.0-alpha.10+10`，versionCode 10 / versionName 1.0.0-alpha.10，debug 签名；仅 `lib/arm64-v8a/` 四个 `.so`（libapp 7,668,616 B、libdartjni 131,248 B、libflutter 11,747,864 B、libmeowo_core 11,555,720 B）；已复制为 `dist/meowo-1.0.0-alpha.10-android-arm64.apk`（31,853,354 B，SHA256 `e57eb534d309e8a2b052cfb855dc0b6f0a5aab3ea546eaf90ed65d44865b771e`）。
- `scripts/verify.sh`（Alpha.10）exit 0：CTest 63/63、flutter analyze 零问题、Flutter 86/86、Android bridge static checks passed、bash -n 全部通过。

---

## 3. 产物与打包状态

- `dist/` 当时已按 **Alpha.10（`1.0.0-alpha.10+10`）** 覆盖重建：旧 Alpha.9 二进制已移除，新 `SHA256SUMS`/`dist/README.md` 已同步（**历史记录；现 `dist/` 已被 Alpha.11 `1.0.0-alpha.11+11` 覆盖，Alpha.10 产物已移除**）。
- Linux x64：`dist/meowo-1.0.0-alpha.10-linux-x64.tar.gz`，41,669,160 B，SHA256 `83b22444119ca1d6fb18400b217491eb887535df0053aa8ac5dd0140e163fa6c`；解压 `meowo-1.0.0-alpha.10-linux-x64/bundle/meowo`，8 秒冒烟 `exit 124`（正常超时）无崩溃。
- Android arm64 APK：`dist/meowo-1.0.0-alpha.10-android-arm64.apk`，31,853,354 B，SHA256 `e57eb534d309e8a2b052cfb855dc0b6f0a5aab3ea546eaf90ed65d44865b771e`；versionCode `10` / versionName `1.0.0-alpha.10`，仅 `arm64-v8a`，debug 签名；`--verify-only` 静态校验通过。
- 本轮未 push、未发布、未改签名；阶段改动已本地提交（提交记录见 `git log`），Alpha.10 打包与模拟器复测记录见 `docs/agent/reports/2026-12-19-alpha10-packaging-and-emulator-retest.md`。

---

## 4. 仍未覆盖 / 已知限制（必须随交付披露）

1. **修复后 E2E 范围**：Alpha.10 x86_64 模拟器已复测通过高亮笔绘制/保存/跨同进程重开与 force-stop 持久化无卡顿、返回退出同进程重开保持可写、force-stop 持久化、附件 SAF 添加与 FileProvider 系统 chooser 打开、SAF 同名导出落盘 `(1)` 且 `.meowo` SnackBar 显示实际 `(1)` 名（见 `testing.md` §5.3 与 `2026-12-19-alpha10-packaging-and-emulator-retest.md`）；未在修复后模拟器复测：200%/横屏布局、源页 PDF 批注导出回归、PDF 重名报告 UI、完整 SAF 取消/云盘/系统 viewer、压感/延迟/完整掌拒。真实 Android 设备未验证；复测后模拟器已停止，AVD/镜像/临时目录保留。
2. **真实 Android 设备未验证**（当前无设备）：压感延迟 P95、掌拒、SAF 云盘/Downloads、系统 viewer、长时间稳定性等仍按 `testing.md` §4 手工清单验收；掌拒目前仅实现“活动笔/鼠标非触摸指针期间忽略 touch 指针”的基础隔离，不是完整掌拒。
3. **高亮笔**：画布 source-over 已在 Alpha.10 x86_64 模拟器复测通过（无卡顿/重影/高 CPU）；真机 Impeller 下实际观感/性能与 PDF 导出/画布颜色差异仍需真机确认。
4. **警告/错误本地化**：核心历史兼容警告字符串仍存在（Dart 兼容映射已知英文/中文模式，未知原样显示）；`fallbackReasonText` 未识别的回退原因显示 `Unknown reason`（如部分新 `source_open_failed` 场景），后续应让核心直接发稳定 code。
5. **`extract_asset` 仍同步执行**：大附件/图片提取仍可能在 UI 线程耗时；`AssetImageCache` 已改为流式解码+lease，但 `extract_asset` 未移入 worker。
6. **`PageThumbnailCache`**：32 项上限为 FIFO（带 epoch 清理），非严格 LRU；文档已如实说明。
7. **PDF/搜索边界**：无阅读器内 PDF 文本层/选择/书内搜索/大纲/链接/OCR；资料库搜索包含导入时提取的 PDF/EPUB 文本（≤256 KiB/页，总搜索文本 ≤8 MiB）。
8. **无协议级已有 PDF 重建/重签名、无注释编辑**；PDF 导出仅压平静态页面外观。
9. **其余范围外**：Windows、正式签名/AGPL 完整文本、覆盖率门禁、fuzz、独立安全审计、正式发布均未做。
