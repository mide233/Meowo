# Flagship Evolution Sprints 32–35 交付与验证报告

- **日期**：2026-12-22
- **分支**：`feat/flagship-evolution`（本地提交，未 push、未发布）
- **基线**：Sprint 31 (`6bb082f`) → Sprint 35（文档与工作区 Schema v3，零 Schema/C ABI 破坏，向后兼容只读 v2 `.meowo`）

---

## 1. 四大核心 Sprint 交付摘要

### Sprint 32（`626446b`）— Academic Citation Studio、Obsidian PKM 导出包 & 移动端伴随笔记速览
- **学术引用生成器**（`citation_formatter.dart`, `citation_sheet.dart`）：支持 **APA 7 / MLA 9 / IEEE / Chicago / BibTeX** 五大格式；单遍 BibTeX 安全转义（保留 DOI 下划线与合法多作者/历史年份 `citekey`）、自动提取 PDF 首页 DOI 与出版年、从阅读选中文本浮窗 1 键 `引用` 直达。
- **Obsidian PKM 笔记包**：扫描全书最多 80 个非空批注页，一键生成带 YAML Frontmatter 与 Callout 结构的 Markdown 笔记包。
- **移动端伴随白板速览（Companion Note Peek）**：手机端单屏阅读时无需切换标签即可上拉伴随白板速记并固定摘录，含防竞态 `pinned.board` 刷新与错误零草稿丢失保护。

### Sprint 33（`acf291a`）— 离线知识回响（Knowledge Digest）、今日回响 & 全局 `#标签` 工作室
- **全局知识收割与统一 `#标签` 解析**（`knowledge_digest_harvester.dart`, `knowledge_digest_screen.dart`）：离线跨文档/白板/便签收割高亮摘录、语义底色卡片与 `#标签`（支持中英文标签，严格过滤代码围栏、`#fff` 十六进制色值、LaTeX 公式、标题锚点与相对链接），挂载共享 `WorkspaceController.knowledgeDigestCache`。
- **今日回响（Today's Echoes）**：类 Readwise 的本地零云依赖知识回捞流，支持 1 键换一批、按 `#标签` 与 7 色语义底色（40×40 无障碍圆点）过滤、1 键跳回原页/原白板精确坐标（同步修复冷挂载白板 `pendingCanvasFocusPoint` 吞噬问题）、以及 1 键转为 FSRS-5 记忆卡（严格使用 `truncateUtf8` 字节截断守卫）。

### Sprint 34（`7c1251d`）— 离线语音笔记与笔迹时间轴同步（Audio Notes 1.0）
- **零外部依赖原生 Android 音频引擎**（`AudioNoteBridge.kt`, `MainActivity.kt`, `AndroidManifest.xml`）：基于 Android 原生 `MediaRecorder`（AAC-LC `.m4a` @ 64 kbps + 实时声波振幅采样）与异步 `MediaPlayer.prepareAsync()` + `AudioFocus` + `PlaybackParams`（0.75×–2.0× 倍速播放，专门规避 Android 暂停态调速自动开播陷阱）。
- **流式分块持久化与隐私安全**（`audio_notes.dart`, `attachments_sheet.dart`）：录制完毕经 1 MiB 异步 `addAssetFromFile` 写入 `.meowo` 文档资产，回放经 `extractAssetAsync` 并按会话缓存本地路径；`AttachmentsSheet` 自动保护音频笔记资产避免误删；返回/切标签/销毁前自动保存防丢；只读工作区完整支持回放与定位。
- **笔迹渐进点亮与点笔秒跳**（`page_painter.dart`, `canvas_view.dart`, `audio_notes_bar.dart`）：录音期间实时记录手写笔迹与卡片的 `(offsetMs, pageIndex, pageId, elementId)` 锚点；回放时晚于当前播放时间的笔迹自动非破坏性柔暗至 22% 透明度并随语音逐笔点亮，点击笔迹秒跳对应演讲瞬间；Monet 浮窗在 `360×800@200%` 中英文均零溢出并带删除确认弹窗。

### Sprint 35（本提交）— 学习与阅读洞察工作室（Study & Reading Insights Studio 1.0）
- **离线 365 天活动账本**（`study_activity_ledger.dart`）：将专注番茄（`FocusTimerController` 多监听完成回调）、FSRS-5 复习（`StudyReviewScreen`）、真实书籍翻页（按天/仓库/文档/页去重，屏蔽打开与缩放误记）与语音笔记时长统一聚合至 `study.activityLog.v1`（严格只读安全），并与原生 SQLite 84 天 FSRS 复习历史无缝融合。
- **可视化洞察工作室**（`study_insights_screen.dart`）：纯 Flutter `CustomPainter`（零第三方图表库，保住轻量包体）绘制三环嵌套今日目标圆环（专注/复习/阅读 + 实时暂停恢复番茄按钮 + 可定制每日目标预设）、12 周可交互点选热力图、在读书籍进度与完读 ETA 卡片（1 键直达续读）、FSRS-5 掌握度分层 + 7 天待复习预测柱图 + 语音笔记总览，以及 1 键复制 DST 安全转义的 Markdown 周报。

---

## 2. 里程碑全量验证（2026-12-22）

- **`scripts/verify.sh --bench`**：**EXIT 0**
  - `scripts/check_android_bridge.py`（新增 `AudioNoteBridge.kt` 全量不变量校验）：**PASS**
  - C++23 Debug 构建 & CTest wrapper：**1/1 PASS**（GTest **159/159 PASS**，零编译器警告）
  - `flutter gen-l10n` + `flutter analyze`：**No issues found!**
  - Flutter 全量测试套件：**737/737 PASS**（新增 `sprint32_citation_companion_test.dart`、`sprint33_knowledge_digest_test.dart`、`sprint34_audio_notes_test.dart`、`sprint35_study_insights_test.dart`）
  - Release 性能基准：
    - `open_500_page_doc_ms`：**3.94 ms**
    - `load_empty_page_in_500_doc_ms`：**0.38 ms**
    - `load_20k_strokes_packed_ms`：**76.10 ms**（`3.42 MB` MPK1）
    - `rss_after_500_pages_mib`：**12.37 MiB**
    - `save_single_element_avg_ms`：**5.43 ms**
- **Android `arm64-v8a` Release APK**：**37.1 MB**（低于 50 MB 红线 **12.9 MB**）
- **Pixel 3 XL（`8AFY0K01A`，Android 15）真机实测**：
  - 冷启动：**497–697 ms**
  - 实机验证：学术引用与移动端伴随速览（Sprint 32）、知识回响与 `#标签` 工作室（Sprint 33）、真实麦克风录音 + 2 笔迹实时同步 + 流式保存 + `MediaPlayer` 异步回放与 22% 渐进墨迹点亮（Sprint 34）、学习与阅读洞察工作室三环目标 + 12 周热力图 + 书籍进度 ETA（Sprint 35），Logcat 零异常。
