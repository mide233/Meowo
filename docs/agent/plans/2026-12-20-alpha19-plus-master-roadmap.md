# Meowo Alpha.19–Alpha.22 总体架构与迭代路线图（已对齐决策 D-054）

- 制定日期：2026-12-20
- 决策依据：`docs/agent/decisions.md` **D-054**（负责人已确认 5 项核心方向与约束）
- 当前基线：**Alpha.18（`1.0.0-alpha.18+18`，核心 `1.0.0-alpha.18`，分支 `dev-agent`）**
- 战略目标：在保持**极致轻量本地优先（主包 `< 50 MB`、零强制云依赖）**的前提下，打造在手写体验、PDF/EPUB 精读批注、分屏排版生产力与 **Android（手机 + 平板）+ Linux + Windows（含 Windows Ink）三端矩阵**全面超越主流笔记/阅读软件（GoodNotes / OneNote / Notability）的本地优先知识工作台。

---

## 1. 当前整体架构全景（Alpha.18 基线）

```mermaid
flowchart TB
    subgraph UI["Flutter Material 3 UI（apps/meowo/lib/）"]
        Lib["LibraryScreen\n卡片网格/搜索片段/文件夹/收藏/回收站/设置"]
        Shell["MeowoShell\n响应式多标签栏/PopScope/7天临时目录清理"]
        Ed["EditorScreen\n工具栏/快捷键/图层/页面导航/附件/导出"]
        Canvas["CanvasView + _CanvasLiveInk\n120Hz 零 setState 实时墨水/QuickShape/手势"]
        Scroll["ReaderScrollView\n连续滚动视口窗口/单页选字/搜索定位"]
        Painter["page_painter + markdown_text + ink_geometry\n单路径贝塞尔荧光笔/解析橡皮/富 Markdown 共享绘制"]
    end

    subgraph State["状态与数据层"]
        WC["WorkspaceController\n多标签/异步目录/生命周期 flushSync"]
        EC["EditorController\n命令历史/增量 diffPage/SaveBatch/返回栈/选字高亮摘录"]
        Repo["MeowoRepository + 后台 Worker Isolate\n读写分离/_workerWriteOps/严格边界校验"]
    end

    subgraph Platform["平台桥接层"]
        Android["Android (Kotlin)\nMeowoApplication 后台清理 + MainActivity SAF 流式桥"]
        Linux["Linux (GTK/XDG)\n系统文件选择器 + xdg-open"]
        Win["Windows（Alpha.22 规划）\nWin32 文件桥 + Windows Ink 压感/倾角/尾端橡皮"]
    end

    subgraph Core["C++23 原生核心（packages/meowo_core/native/，6 函数 C ABI）"]
        ABI["core.cpp (JSON 调度 + 句柄并发)"]
        WS["Workspace + SQLite3 (WAL / 只读 / immutable 回退)"]
        DS["DocumentStore (增量实体保存 / schema v2 -> v3)"]
        AS["AssetStore (1 MiB 流式 BLOB 读写 / 引用保护)"]
        Mu["MuPDF 1.26.3 引擎\n零拷贝 sqlite3_blob_read 流 / SVG / 文本层 / 搜索 / 导出"]
        MD["MarkdownExport (只读流式导出)"]
    end

    UI --> State
    State --> Platform
    State -->|"dart:ffi (JSON)"| ABI
    ABI --> WS
    WS --> DS
    WS --> AS
    WS --> Mu
    WS --> MD
```

### 已验证的强健底座（Alpha.18）
- **数据安全**：元素级增量事务保存、崩溃一致原子发布（`O_EXCL|O_NOFOLLOW` + `fsync` + `publish_temp_file`）、同步 `flushSync()` 防丢编辑、只读工作区/只读 worker 回退。
- **性能与体量**：零拷贝 `sqlite3_blob_read` MuPDF 流（120 MiB PDF SVG 渲染 195 ms、0 临时文件、13.51 MiB 峰值 RSS）；120Hz 零 `setState` 实时墨水；APK 32.9 MB / Linux tar.gz 42.0 MB。
- **验证门禁**：GTest 126/126、Flutter 532/532、Pixel 3 XL Android 15 真机端到端通过（logcat 0 严重错误）。

---

## 2. 架构演进核心契约（Alpha.19+）

### 2.1 Schema v2 → v3 无损演进契约（D-054 + 首席工程师架构修正）
- **升级策略**：允许在 Alpha.20 正式升级至 **schema v3**，取代早期“旧工作区归档”做法：
  1. **在线无损自动迁移**：首次可写打开 v2 工作区或 `.meowo` 文档时，先执行事务内原子迁移（附带迁移前安全备份/回滚保护，失败不损原文件）。
  2. **严格向后兼容读取 v2 `.meowo`**：只读工作区与 `.meowo` 导入/导出始终可无损读取既有 v2 文件（缺失 v3 字段按规范默认值补齐，不改写只读文件）。
  3. **v3 必须一次做对的四大底层支柱**：
     - **紧凑二进制笔迹点流（Packed Stroke BLOB）**：替代纯文本 JSON 坐标数组（体积缩小 5–8×、解析提速 10×），从根源支撑 120Hz/240Hz 多笔型 + 压感 + 倾角 + 速度数据；v2 JSON 点数组保持无缝读取兼容。
     - **原点不变的 `margin_insets` 留白坐标系**：源 PDF 左上角永远锚定 `(0, 0)`，`margin_insets { top, right, bottom, left }` 只扩展逻辑画布区间到 `[-left, width + right] × [-top, height + bottom]`（允许负坐标画在左/上留白区），增减留白 O(1) 零坐标迁移、导出直接扩展 MediaBox。
     - **EPUB 文本锚定批注 vs 版面自由墨水分离**：文本高亮/下划线/摘录/评论绑定到 EPUB CFI / 章节字符区间 `(chapterId, startOffset, endOffset)`，任意调整字号/行距重排永不漂移；自由手写绑定固定版面或分屏关联笔记并双向跳转。
     - **保留原文本流的 PDF 导出（`/Form` 透明 XObject + 标准注释）**：直接复用原 PDF 页面内容流保留 100% 可选可搜文本与字体，高精度矢量墨水/富 Markdown 作为独立 `/Form` XObject 叠加保证跨阅读器 100% 视觉一致，高亮附带标准 `/Highlight` 注释（含 `/AP` 外观流），同时提供压平归档开关。
- **应用层架构防腐契约（伴随 Alpha.19–Alpha.21 渐进落地）**：
  - **拆分 `EditorController` God Object**：按职责抽离独立 `ChangeNotifier` 切片（`BrushState`、`SelectionState`、`SearchState`、`NavigationState`），终结全页面 `notifyListeners()` 广播风暴，为分屏双文档与 Zoom Window 铺路。
  - **统一交互内核**：抽象容器无关的笔迹平滑（One-Euro 滤波）、多笔型渲染、QuickShape、扫描橡皮与选区变换原语，供分页画布、Zoom Window、Alpha.20 连续滚动批注与 Alpha.21 双页/分屏共享同一套引擎。
  - **消除模式墙与手机端工具栏横滑摩擦**：精简手机端一级高频工具栏、点击已选工具弹出属性浮层、修复阅读模式摘录后残留选区框，并为 QuickShape/多指撤销提供克制的微反馈。
  - **C++ 跨平台文件层 `platform_fs` + 后台写入队列**：在 Alpha.22 Windows 移植前先把 POSIX 原子发布/文件锁收敛到统一 `platform_fs.{h,cpp}`，避免满屏 `#ifdef _WIN32`。
- **C ABI 稳定性**：维持既有 6 函数 C ABI 稳定，按需在 v3 补充轻量二进制缓冲通道减少高吞吐 JSON 拷贝。

### 2.2 极致轻量与可选扩展边界
- 主安装包目标严格控制在 **`< 50 MB`**（Android arm64 APK / Linux bundle / Windows 安装包）。
- 零强制云账号、零重型云 SDK、零内嵌大型 AI/OCR 权重；未来离线 OCR 等大体积能力以可选按需下载包形式解耦。
- 正式商店发布前再补齐完整 AGPL-3.0 / 第三方许可文本与正式 Release 签名密钥流水线。

### 2.3 测试矩阵升级：Devcontainer Android 平板模拟器 + Pixel 3 XL 手机真机
- 现已探测确认当前 devcontainer 具备 **`/dev/kvm`**、**`sdkmanager`/`avdmanager`** 与 **69 GB 可用空间**。
- 在 Alpha.19 起引入**容器内 Android 平板 AVD 审计流水线**（`emulator` + `system-images;android-35;google_apis;x86_64` + 11" 平板横竖屏配置 + 临时 x86_64 审计 APK 构建脚本），专门覆盖：
  - 平板宽屏布局、分屏对照、双页并排、局部放大书写窗、工具栏横向密度；
  - 模拟触控笔（`TOOL_TYPE_STYLUS` / `BUTTON_STYLUS` / 压感事件注入）与大屏 200% 字体无障碍回归；
  - 正式 `dist/` 产物仍严格维持 **arm64-v8a only** 并在真实 **Pixel 3 XL** 上做手机端实机验证。

---

## 3. 分阶段迭代路线图（Alpha.19 → Alpha.22）

### Alpha.19 · 旗舰手写引擎、局部放大书写窗与 Android 平板模拟器基建
> **目标**：手写手感与后编辑能力正面超越 GoodNotes / Notability，并打通平板端自动化/交互验证环境。
> **Schema**：可在 v2 `data_json` 加性字段先行验证，或与 v3 预备模型对齐。

1. **多笔型渲染引擎（`page_painter.dart` + `brush_presets.dart`）**：
   - **钢笔（Fountain）**：压感 + 书写速度联合调制线宽，带起笔/收笔自然笔锋锥度；
   - **圆珠笔（Ballpoint）**：稳定均匀出墨，低压力敏感、适合精细笔记与图表；
   - **毛笔/柔笔（Brush）**：宽动态压感变化与柔顺拐角过渡；
   - **虚线/点线笔（Dashed）**：支持标注下划线、辅助线与几何虚线，兼容 QuickShape。
2. **书写防抖与低延迟预测**：
   - 引入 One-Euro 滤波 / 自适应移动平均平滑（可调节平滑强度），在保持高速响应的同时消除手指与低采样率笔的锯齿。
   - 120Hz `_CanvasLiveInk` 增量局部段追加与收尾提交。
3. **笔迹深度后编辑（SelectionBar + CanvasView）**：
   - 选择框增加**旋转手柄**（支持自由旋转与 15°/45° 吸附）；
   - 套索/框选后一键**批量改色、改粗细、改笔型**，以及“自由笔迹转 QuickShape”。
4. **GoodNotes 式局部放大书写窗（Zoom Window）**：
   - 画布底部弹出可调缩放比（2×–4×）的放大书写视口 + 主画布高亮同步取景框；
   - 写到右侧推进区自动平滑右移与换行，极大提升手机及平板小字书写效率。
5. **Devcontainer Android 平板模拟器基建**：
   - 新增 `scripts/setup_tablet_avd.sh` 与 `scripts/build_android_x86_64_audit_apk.sh`（使用 `/dev/kvm`，不污染 `dist/` arm64 契约），在 11" 平板 AVD 上完成 Alpha.19 宽屏/横屏/Zoom Window 验收。

---

### Alpha.20 · Schema v3 无损迁移与终极 PDF/EPUB 阅读批注工作台
> **目标**：打破“连续滚动只读”、“PDF 导出压平无文字层”、“EPUB 只能固定光栅图”三大阅读体验天花板。

1. **Schema v3 无损在线迁移（C++ 核心）**：
   - `document_store` / `workspace` 支持 v2 → v3 自动事务迁移（保留 v2 `.meowo` 完整向后兼容读取与单测矩阵）。
   - 新增页面 `margin_insets`（四向扩展留白，给紧密排版的论文/教材 PDF 留出右侧/底部批注栏）、元素旋转/笔型字段与 EPUB 重排状态。
2. **连续滚动模式升级为可交互批注画布（`reader_scroll_view.dart`）**：
   - 在连续垂直滚动中支持**捏合缩放、缩放后平移**，并允许**直接切换笔/荧光笔/橡皮/套索/形状/长按高亮摘录**进行无缝跨页批注（共享 `_CanvasLiveInk` 与增量静态 Picture 缓存，不重建非编辑页）。
3. **保留原 PDF 文本层与原生批注的高保真 PDF 导出（`mupdf_export.cpp`）**：
   - 导出未加密矢量 PDF 时**保留源 PDF 原始文本流与字体**（不再将整页文字转轮廓压平，导出后在任意 PDF 阅读器仍可搜索、复制文本）；
   - 荧光笔/手写/文本框按需输出标准 PDF Annotation（`/Highlight`、`/Ink`、`/FreeText` + 兼容外观流 `/AP`），同时保留“压平归档导出”开关供用户选择。
4. **EPUB 真正重排排版引擎（原生 + Flutter）**：
   - 支持动态调整**字号、字体家族、行距、页边距与主题（米白/护眼绿/深色）**；
   - 基于 MuPDF `fz_layout_document` 按视口与排版参数实时重排分页，并保持目录/搜索/书签/留白批注联动。

---

### Alpha.21 · 分屏对照、画布原位 Markdown、LaTeX/表格与模板生态
> **目标**：融合 OneNote 排版生产力与 GoodNotes 分屏精读工作流，打造平板与桌面端无敌的学术/工作学习台。

1. **分屏对照阅读与双页并排（Split-Screen & Spread）**：
   - 支持**左右分屏打开两个独立标签页**（如左侧精读 PDF 教材，右侧独立笔记本做结构化笔记，支持直接把左侧 PDF 选中文字一键“摘录到右侧分屏笔记”并带回跳锚点）；
   - 书籍阅读器横屏支持**双页并排（Two-Page Spread）**与封面单页选项。
2. **画布原位 Markdown 编辑（In-Place Editing）**：
   - 点击画布中的文本框/页面正文可直接原位聚焦输入与实时富文本预览，保留独立全屏 Markdown 编辑器作为长文模式。
3. **学术排版增强（LaTeX 公式 & 原生表格）**：
   - `markdown_text.dart` 扩展支持行内/块级 **LaTeX 数学公式**（轻量纯 Dart 渲染，零 WebView/重体积）与**结构化 Markdown 表格网格渲染**（带列宽自适应与表头样式），画布/缩略图/PDF 导出一致。
4. **模板库与贴纸管理**：
   - 内置轻量矢量纸张模板（康奈尔笔记、艾森豪威尔四象限、周/月计划本、点阵/网格/乐谱）与自定义封面；
   - 支持本地贴纸收藏夹（将常用图形/图片元素一键存为贴纸复用）。

---

### Alpha.22 · Windows 桌面端（含 Windows Ink）与三端矩阵收官
> **目标**：补齐 Windows 平台，形成 **Android（手机 + 平板）+ Linux x64 + Windows x64** 三端一致的本地优先体验。

1. **Windows 原生核心与构建流水线**：
   - C++23 核心适配 MSVC / Clang-CL（补齐 POSIX 原子发布/文件锁在 Win32 `CreateFileW` / `ReplaceFileW` / `LockFileEx` 的等价严格安全实现，保持与 Linux/Android 同等级崩溃一致性与符号链接/重解析点防护）；
   - 补齐 MuPDF 1.26.3 Windows 静态库构建脚本与 `scripts/build_windows_app.ps1`。
2. **Flutter Windows Runner 与 Windows Ink 深度适配**：
   - 完整支持 `PointerDeviceKind.stylus` / `invertedStylus`、压感（`pressure`）、倾角（`tilt`）、侧键与手掌防误触；
   - 原生 Win32 文件打开/保存对话框、高 DPI 缩放、桌面快捷键（含分屏/多窗/系统菜单）。
3. **发布工程化收口（发布前检查清单）**：
   - 补齐完整 AGPL-3.0 与全部第三方依赖许可证包；
   - 三端（Android Release 签名、Linux AppImage/tar.gz、Windows MSIX/portable zip）体量验收（均 `< 50 MB`）与跨端 `.meowo` 互导回归。

---

## 4. 下一步立即执行建议

建议优先启动 **Alpha.19**：
1. 先在 devcontainer 配置并验证 **Android 平板 AVD**（利用已确认的 `/dev/kvm` 与 `sdkmanager`/`avdmanager`），同步建立平板 + Pixel 3 XL 手机双端验收基线；
2. 同步推进 **多笔型（钢笔/圆珠笔/毛笔/虚线）+ 书写防抖 + 笔迹旋转/套索改色改粗细 + Zoom Window 局部放大书写窗**；
3. 如你希望提前把 **Windows 平台脚手架** 与 Alpha.19 并行启动，也可在 Alpha.19 末尾先落地跨平台文件/锁抽象层（`platform_fs_win32.cpp` 预备接口），为 Alpha.22 铺平道路。
