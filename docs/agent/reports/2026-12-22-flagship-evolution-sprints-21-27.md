# Flagship Evolution 交付报告（Sprints 21–27：FSRS-5 记忆引擎、Anki `.apkg`、图像遮挡/原生完形填空、书籍一键导图、交互式导图工作室 2.0 与空间画布引擎 2.0）

- **日期**：2026-12-22
- **分支**：`feat/flagship-evolution`（基于 `feat/todo-and-memo`）
- **覆盖提交**：`591e25d`（Sprint 21）→ `23eec14`（Sprint 22）→ `35d1c7b`（Sprint 23）→ `aa875ef`（Sprint 24）→ `b044fea`（Sprint 25）→ `69e3172`（Sprint 26）→ `881860c`（Sprint 27）
- **架构与协议演进**：
  - Schema 保持 v3 兼容演进（向后兼容只读 v2 `.meowo`）；工作区 `flashcards` 表加性升级 FSRS-5 列（`fsrs_stability` / `fsrs_difficulty` / `fsrs_state`，可写打开自动迁移、只读安全回退）。
  - C ABI 6 函数不变；新增原生零依赖 Anki `.apkg` 流式导入/导出、FSRS-5 调度参数与 O(1) SQLite 牌组诊断（复用内置 MuPDF ZIP + SQLite3，零新增第三方依赖）。
  - `TextElement` 新增向后兼容加性 JSON 字段 `cardTint`（`none` 时省略，画布/缩略图/PNG/矢量 PDF 全链路 WYSIWYG）。

---

## 1. 核心交付一览

### Sprint 21 (`591e25d`) — 图像遮挡记忆卡（Image Occlusion）
- 从学习胶带（Study Tape）直接生成原生图像遮挡记忆卡，支持原位零闪烁揭示与完整 SM-2/FSRS-5 复习闭环。

### Sprint 22 (`23eec14`) — Study Hub 2.0：120Hz 原位草稿板、卡片浏览器与考前冲刺
- `apps/meowo/lib/features/study/study_scratchpad.dart`：120Hz 零 `setState` `ValueNotifier` 墨水草稿板（`RepaintBoundary`、缓存笔迹路径、点阵纸、即时手势抢占、明暗高对比度、`turnKey` 自动清空）。
- `apps/meowo/lib/features/study/study_review_screen.dart`：统一新建/编辑卡片弹窗（集成 `WikiLinkSuggestionBar` 与 `MathComposerBar`，严格 UTF-8 字节预算保护遮挡 JSON）、可搜索卡片浏览器（上限 5000）、零记忆状态变更的考前冲刺模式、焦点安全快捷键（`Space`/`Enter`/`1-4`）。

### Sprint 23 (`35d1c7b`) — 原生交互式完形填空引擎（Cloze `{{c1::answer::hint}}`）与留存诊断
- `apps/meowo/lib/features/study/cloze_card.dart`：括号平衡且免疫代码块/反引号/货币 `$`/块级数学公式的完形填空解析器、`Ctrl+Shift+C` 一键挖空、多序数自动拆卡（`expandMultiClozeCards`）、内置富 Markdown + 2D TeX `MathBoxWidget` + 可点击 `[[Wiki-Link]]` 胶囊 + 点击偷看/原地翠绿揭示。
- `apps/meowo/lib/features/study/study_diagnostics.dart`：DST 安全的熟练度分布条、7 日到期预测与弱项/临期冲刺筛选。

### Sprint 24 (`aa875ef`) — FSRS-5 次世代记忆算法、原生 Anki `.apkg` 互通与 O(1) SQLite 诊断
- `packages/meowo_core/native/src/fsrs.h/.cpp`：19 权重 FSRS-5 算法（`R(t, S)` 可提取度、80%–95% 目标留存率、SM-2 无损平滑接入），与 Dart `FlashcardModel` 1:1 数值一致。
- `packages/meowo_core/native/src/apkg_io.h/.cpp`：零新增依赖（MuPDF ZIP + SQLite3）`.apkg` 导入/导出：
  - 256 KiB 分块流式 `fz_open_archive_entry` 免疫 ZIP-bomb OOM；
  - `O_CREAT|O_EXCL|O_NOFOLLOW` `ExclusiveFile` + 自定义 `fz_output` + `sync_and_close` + `publish_temp_file` 原子发布（支持只读工作区导出）；
  - Anki HTML/实体/MathJax/Cloze/遮挡转换与 MuPDF 日志静音。
- `packages/meowo_core/native/src/flashcard_ops.cpp`：`get_study_heatmap` 内置 O(1) SQLite 诊断聚合（消除启动/复习时 5000 行全量 Markdown 扫描）。

### Sprint 25 (`b044fea`) — Book-to-Mindmap 书籍一键思维导图合成
- `apps/meowo/lib/features/editor/book_mindmap_synthesizer.dart`：将 PDF/EPUB 多级目录（深度 ≤3 / ≤80 节点，无目录自动按 10 页聚类）与全书高亮/批注/学习胶带自动合成为零重叠从左到右 DAG 导图 + 水平自动路由贝塞尔箭头，支持仅保留有批注章节、非破坏性增量去重同步（同名跨章消歧、多行标题清洗、深色纸面高对比色板、无限画布专属保护与相机自动聚焦）。

### Sprint 26 (`69e3172`) — 交互式导图工作室 2.0（Interactive Mindmap Studio 2.0）
- `apps/meowo/lib/features/editor/mindmap_tree_logic.dart`：有向连线图分析、环安全 BFS、非破坏性分支折叠/展开（`−` / `+N` 贴合箭头出射点胶囊 + 顶部“展开全部导图分支”）、整支选中联动拖拽、一键水平树重排（跳过锁定图层、携带折叠子树、单步撤销）。
- 活体导图创作：选中卡片浮动胶囊与焦点安全 `Tab`/`Enter` 一键创建子节点/同级节点并即时原位编辑（取消空卡片自动回滚消除幽灵卡片与悬空箭头）、无限画布双击空白快速建卡。

### Sprint 27 (`881860c`) — 空间画布引擎 2.0（Spatial Canvas Engine 2.0）
- **语义化底色卡片（`CardTint`）**：`none`/`paper`/`amber`/`sage`/`sky`/`lavender`/`rose` 7 色圆角卡片（明暗纸面自适应、单点浮窗切换、单步撤销、导图按层级与高亮色自动着色、`cardTextContentRect` 统一绘制/双链点击/任务复选框/原位编辑/自适应高度坐标系）。
- **全文档通用 `Ctrl+F` 搜索**：打通笔记与无限学习白板的跨页文本/卡片搜索（`NoteSearchBar`、`document_text_search.dart`、自动展开折叠导图分支并飞至目标坐标、防抖与代数防竞态、同步修复 `CallbackShortcuts` 在输入框聚焦时吞噬单键工具快捷键的历史问题）。
- **实时空间缩略地图（`SpatialMinimap`）与 120Hz 视口裁剪**：支持无限白板右下角缩略图点击/拖拽瞬移视角，宽屏浮动角标与手机底栏双入口；超过 48 元素的大型白板启用 120Hz 缓冲视口裁剪静态 `ui.Picture`（含缩放回缩重裁）。

---

## 2. 权威验证证据（2026-12-22）

| 验证项 | 结果 | 详情 |
| --- | --- | --- |
| `scripts/verify.sh --bench` | **PASS (exit 0)** | Android 桥接静态断言 PASS；C++23 Linux & Android `arm64-v8a` **0 警告**；CTest **1/1** / GTest **159/159 PASS**；`flutter gen-l10n` + `flutter analyze` **0 issues**；Flutter **701/701 PASS** |
| Release 性能基准 | **PASS** | `open_500_page_doc_ms` **4.17 ms**；`load_empty_page_in_500_doc_ms` **0.33 ms**；`load_20k_strokes_packed_ms` **77.64 ms**；`extract_64mib_asset_ms` **68.01 ms**；`rss_after_500_pages_mib` **12.25 MiB**；`save_single_element_avg_ms` **5.06 ms** |
| Android Release APK | **36.6 MB**（`< 50 MB`） | `apps/meowo/build/app/outputs/flutter-apk/app-release.apk`（`arm64-v8a`，静态校验通过，距 50 MB 上限余量 13.4 MB） |
| Pixel 3 XL 真机实测（`8AFY0K01A`, Android 15） | **PASS（零 Logcat 异常）** | 冷启动 **453–646 ms**；实拍验证 FSRS-5 复习/设置、Cloze 交互、Study Hub 2.0 120Hz 草稿板、331 页书籍目录/批注导图合成、导图分支折叠（`−` → `+1` + 展开全部）、7 色卡片底色浮窗与持久化、实时空间缩略地图、以及 `NoteSearchBar` 输入 `Chapter` 精准命中 `1/2` 并自动缩放定位（截图 `/tmp/s22_*.png` ~ `/tmp/s27_*.png`） |

> 说明：本阶段全部为本地分支 `feat/flagship-evolution` 提交，未 push、未发布；仅在 Google Pixel 3 XL（Android 15, arm64-v8a）完成真机实测，未覆盖其他 OEM / Android 版本或真机 Windows/Linux 全流程人工验收。
