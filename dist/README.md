# Meowo 1.0.0-alpha.11 构建产物

本目录中的二进制是 2026-12-19 在本机生成的 Alpha.11 构建（Reading Studio），**不是正式发布包**，也未推送或发布。Alpha.10 旧二进制已移除；本轮产物是唯一保留的本地构建。

## 最新：alpha.11（1.0.0-alpha.11+11）

- Android：`meowo-1.0.0-alpha.11-android-arm64.apk`
  - 32,275,446 bytes；SHA256 `57b568ae419dfe18861e43bf14e3d1132445de758153276cf86d24484d1108d2`
  - versionCode `11`，versionName `1.0.0-alpha.11`，minSdk 31 / targetSdk 36，包名 `app.meowo`
  - 仅 `arm64-v8a`：`libapp.so` 7,996,296 B、`libdartjni.so` 131,248 B、`libflutter.so` 11,747,864 B、`libmeowo_core.so` 11,649,320 B
  - 通过 `scripts/build_android_apk.sh --verify-only` 静态校验（包名/版本/ABI/精确 `.so` 集合/签名）
  - **Android Debug 证书签名**（`CN=Android Debug`，SHA-256 `3b9e7636a502f6f22b4679362ea712ed4b3fc4e1a82f5907712f96541fd5c87d`），仅内部测试，不能用于商店发布
  - **`dist` arm64 APK 仅完成构建与静态校验（debug 签名，内部测试用）；未在真实 Android 设备运行**；另以同源码构建的临时 x86_64 审计 APK（不在 `dist/`）在 x86_64 审计模拟器完成 Alpha.11 关键阅读流程 E2E（见下）
- Linux x64：`meowo-1.0.0-alpha.11-linux-x64.tar.gz`
  - 41,905,097 bytes；SHA256 `b1a7615b085bd4ecf66b12ec4ac9b8f6827bb663f4c64fc170861bf94ad79ea4`
  - 解压后运行 `meowo-1.0.0-alpha.11-linux-x64/bundle/meowo`
  - 静态链接 MuPDF 1.26.3；需要 GTK3、SQLite3 运行环境
  - 解压后 8 秒冒烟 `exit 124`（正常超时）无崩溃；日志仅有 Impeller OpenGLESSDF 后端提示与无光标主题的 GTK 提示
- `SHA256SUMS` 列出以上两个文件的校验和；可用 `sha256sum -c SHA256SUMS` 复核。

## alpha.11（Reading Studio）主要变化

- **原生只读阅读 API（schema v2 不变）**：新增只读白名单操作 `get_book_reader_info`、`get_book_page_reader_data`、`search_book_text`、`list_settings`（prefix/offset 分页）。读取未加密矢量 PDF 的源资产时流式提取到临时目录（0600/0700 best-effort，`TempPath` 清理），不缓存、不落盘、不尝试密码、不跨线程共享 MuPDF 对象；返回 display 点坐标的结构化文本行/字符 quad、链接与目录，不二次变换。输出有字符/链接/JSON 字节/匹配数/嵌套深度/字符串大小上限，支持 `cancelPath` 取消并访问 UTF-8 清理。EPUB/加密/超 128 MiB/源缺失书籍返回不可用原因，不提取源。全局搜索匹配 200 个上限并显式 `truncated`；无 OCR、无批注/扫描文本、无跨页匹配。
- **Dart 模型/仓库/控制器**：新增严格解析的 `reader_models.dart` 与 `reading_preferences.dart`；`listSettings` worker 自动分页聚合（去重、最多 1000 页，兼容 500+ 设置）；阅读信息懒加载去重；页文本层按源页 ±1 预取，bounded LRU 12 并保护当前页/generation 防过期；文本选择端点归一化与拖动手柄；书内搜索 250 ms 防抖/generation/200 匹配/源页与文档页映射；目录/链接导航；书签 CRUD（40 条、单标签 40 标量且 ≤120 UTF-8 字节、整值 4096 bytes，稳定错误码，删除页清理孤儿并撤销恢复）；页面重排仅生成 `pageOrder` 最小 batch（book 只允许移动笔记页，源页相对顺序不变，撤销/重做保留当前页）；书籍默认阅读模式 + hand 工具并 best-effort 恢复 `reading.<docId>`（只读不写）；新增可选 `PageSummary.annotationCount`、只读 `PageModel.textContent`（不回写）、`get_page` 返回 `textContent`（显式保存须有效 UTF-8 ≤256 KiB 否则 `bad_request`）与 `list_documents sort:"opened"`。
- **阅读交互/UI**：书籍打开进入无干扰阅读模式（隐藏 app tabs/顶栏/底栏，安全区轻量 chrome，无障碍导航时 chrome 常显；中心/左右边缘点击翻页，缩放手势、滚轮/Ctrl+滚轮、键盘导航与 Ctrl+F）；阅读进度恢复；文本选择工具（只读可用）与复制/Ctrl+C，选择栏与元素选择栏互斥；搜索面板（防抖、Enter 立即、结果分组高亮、截断声明、navigation 尊重保存失败）；目录嵌套展开与外部 URL 仅显示/复制；Page Text 面板可选中/复制全部并声明无 OCR；书签列表/标签编辑/删除；页面总览滚动到当前页、跳页验证、All/Notes/Annotated/Bookmarked 筛选、缩略图、屏蔽源页拖动并支持笔记页拖拽重排与边缘自动滚动、插入笔记页位置（当前后/书末）与背景选项、删除确认；资料库书籍卡片显示作者与有效进度，新增 Recently opened 排序，tab 切回刷新最近打开；新建 UI 文案同时提供英文/简体中文 ARB 并由 `flutter gen-l10n` 生成。
- **即时手感/性能**：画布静态 `Picture` key 忽略 `DocumentMeta` 身份/标题/updatedAt，仅内容/纸张/笔刷/kind/源页/向量/图片 token 失效；文本选择/搜索高亮/链接/手柄只绘于 live overlay，不进入静态缓存或导出；重绘判定精确化；按页缓存图片资产扫描；paged 平移/缩放 clamp；图片缓存流式解码并发上限 4、stale 丢弃、pin/lease 与 dispose；`PageThumbnailCache` 改 32 项真 LRU + 按 key/epoch 失效；`BookVectorCache` 全局有界 3 页并保留 500 ms retired grace；笔迹绘制定点快路径、Markdown 正则提升；`SaveBatch` identity/正文/元素快速比较；缩略图仍按页 ID 内容复用。
- **资料库/设置**：`WorkspaceController` 分页读取 `reading.*`（generation/过期防护、失败静默退化、切回资料库先同步已知进度）；purge 成功后 best-effort 清理 `reading.*`/`bookmarks.*`，trash/restore 保留；损坏设置防御式忽略；`reading.*`/`bookmarks.*` 存在 workspace settings，不在 `.meowo` 快照中。
- **错误/本地化**：映射书签错误与 `source_open_failed`/`source_unavailable`/`text_layer_too_large`/`page_reader_failed`/`outline_load_failed`；搜索匹配数/标注数提供单复数文本 key；隐藏 chrome 不参与焦点遍历、Space 仅画布焦点且不覆盖按钮、键盘翻页忽略按住重复；200% 字体/360 px 窄屏/横屏滚动与布局、深目录缩进上限 6×16 px、删除确认与门控。

## 验证摘要（2026-12-19，Linux x64 本机）

- `scripts/verify.sh --bench` exit 0：Android bridge 静态校验（`scripts/check_android_bridge.py`）与脚本 `bash -n` 通过；C++ Debug + CTest wrapper 1/1 通过（完整 GTest **83/83，8 套件**，含新 `book_reader_test` 20 用例）；`flutter gen-l10n`；`flutter analyze` **No issues found**；Flutter **218/218 All tests passed**（21 个测试文件）。
- Release 基准：500 页文档创建 21.51 ms / 打开 2.96 ms、空页加载 0.29 ms；20k 笔迹保存 528.60 ms / 加载 177.36 ms；单元素保存平均 5.97 ms；64 MiB 资产写入 124.07 ms / 读取 24.21 ms；峰值 RSS 144.65 MiB（含测试 JSON 夹具），500 页后 RSS 12.02 MiB。
- 压力测试（Release，exit 0）：120 MiB PDF 导入 454.46 ms、SVG 渲染 232.43 ms、矢量导出 2 页 224.71 ms、峰值 RSS 14.21 MiB；329 MiB PDF 导入 1,266.36 ms、PNG 回退导出 2 页 7.71 ms、峰值 RSS 14.28 MiB。
- 已用 `scripts/build_linux_app.sh` 与 `scripts/build_android_apk.sh` 重新构建，产物即本目录所列；Linux 包 8 秒冒烟正常超时（124）无崩溃。
- **Alpha.11 模拟器验证范围与限制**：2026-12-19 用由 Alpha.11 同源码构建的临时 x86_64 审计 APK（`/tmp/opencode/meowo-emulator/meowo-alpha11-emulator-x86_64.apk`，46,118,247 B，SHA256 `e100527c917340cf62082250b29e8d2ce9f768a5236ab05a51946997190368fa`，不在 `dist/`）在保留 AVD `meowo-audit` 实测通过关键阅读流程——默认阅读模式/chrome/点击翻页、书内搜索与高亮跳转、嵌套目录、书签标签与过滤、文本选择复制到系统剪贴板、内部链接、外部链接安全复制弹窗（不自动打开）、Page Text、Pages 导航/过滤/插入笔记页（Ruled + 文档末尾）/复制/删除确认取消、进度恢复、最近打开排序、force-stop 持久化、同进程重开保持可写；证据 `/tmp/opencode/meowo-emulator/alpha11-shots/`（01..38）与 `docs/agent/testing.md` §5.4。**`dist` 的 arm64 APK 本身仅构建 + 静态校验，未安装运行；真实 Android arm64 真机仍未验证（无设备）**；拖拽重排手势、200%/横屏人工回归、PDF/PNG/.meowo 重名导出 UI、完整 SAF 取消/云盘/system viewer、压感/延迟/完整掌拒/arm64 性能/长时间稳定性、源页 PDF 批注/导出回归未在该构建上复测。两模拟器均已停止（含中断的后台 QA 会话启动的第二个 AVD `meowo-audit-b`），无 qemu/flutter_tester 残留；AVD/系统镜像/临时目录保留待清理，详见 `docs/agent/testing.md` §5。

## 已知限制

- 真实 Android 真机未验证（无设备）；APK 为 debug 签名，仅内部测试；Alpha.11 已在 x86_64 审计模拟器用临时 x86_64 APK 验证关键阅读流程，但 `dist` arm64 APK 未运行，压感/延迟、完整掌拒、SAF 云盘、系统 viewer、长时间稳定性均待真机验收。
- Windows 工程与 Windows Ink 未实现。
- 阅读工作台的结构化目录/文本层/选择/书内搜索/链接仅支持未加密矢量 PDF（`vector=="svg"`、`book_source` 0<size≤128 MiB）；EPUB、加密 PDF、超 128 MiB PDF 走 PNG 页面并返回不可用原因/`vector_unavailable`（不尝试密码）。无 OCR、扫描文本、批注/注释搜索、跨页匹配；外部 URL 仅显示/复制，不自动打开（无 url_launcher 依赖）；Page Text 仅显示导入时存储的 `text_content`，可能为空（含 raster/EPUB 导入提取文本）；资料库搜索仍包含导入提取文本。
- `reading.*`/`bookmarks.*` 仅存 workspace settings，不在 `.meowo` 快照；`.meowo`/workspace schema 仍为 v2（无新表/列/FTS/迁移/持久缓存/sidecar），旧 Alpha 工作区自动归档保留，不做事先迁移。
- `extract_asset` 仍同步执行于主线程；缩放/翻页为现有按页模式，无连续滚动/双页模式；笔迹压力/高亮 source-over 仍需真机确认。
- Markdown 预览仍使用已停止维护的 `flutter_markdown`；核心部分警告/回退原因仍为历史字符串（Dart 兼容映射已知模式，未知/未识别原因显示 unknown）；PDF 导出注释/表单仅作为静态外观压平，文字转轮廓无文本层，画布高亮 source-over 与 PDF Multiply 路径存在透明度差异。
- 未包含完整 AGPL-3.0 许可证文本与最终依赖许可证包；未做覆盖率门禁、fuzz、独立安全审计。
- 损坏/无效 workspace 设置防御式忽略；阅读进度写入失败不阻塞阅读（仅一次本地化提示）。
