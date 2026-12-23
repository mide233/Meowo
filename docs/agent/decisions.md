# Meowo 决策记录（ADR，仅现行有效）

> 版本 `1.0.0-alpha.26`，分支 `dev-agent`。已被取代的决策不再收录；完整旧记录见 `docs/agent/archive/history/legacy-specs/alpha22-decisions.md`（过时，仅供考古）。

**A-01 单一 SQLite 工作区 + 内容寻址 `blobs/`**：结构化数据、笔迹（`MPT1`）、FTS5 与同步元数据放在单一 `workspace.sqlite`，二进制资产（PDF/EPUB/图/音/附件）按 SHA-256 存为 `blobs/<sha256[0..1]>/<sha256>` 不可变文件并在 `blobs` 表登记。原因：ACID 事务一致、全局去重、MuPDF 零拷贝直读。后果：Flutter 不直接碰 SQLite/MuPDF，所有读写经原生核心 C ABI。

**A-02 Schema v4 干净断代**：`kWorkspaceSchemaVNext = 4`，不提供旧版本（v1–v3）在线迁移；遇旧/不兼容/损坏库进入“恢复/导出”界面，让用户先导出数据而不是静默丢弃或改写。原因：避免迁移代码长期负担并保证不损原文件。后果：升级 schema 必须同样给出恢复路径，只读打开不改写。

**A-03 离线优先、零强制云依赖**：无账号、无必需网络服务，重模型（如 OCR）只能按需扩展。原因：本地优先与轻量。后果：arm64 release APK 预算 `< 50 MB`（当前 34.2 MB）。

**A-04 MuPDF（AGPL-3.0）**：PDF/EPUB 渲染、导入、导出统一用 MuPDF 1.26.3（源码在 `.tools/mupdf/`，不入库）；移除 Dart `pdf` 包。后果：分发二进制须遵守 AGPL，声明见 `THIRD_PARTY_NOTICES.md`。

**A-05 用户文件永远走路径/流式 I/O**：大资产与书籍经路径传给核心，按 `1 MiB` 分块流式计算 SHA-256 写入 `blobs/`（天然去重）；图片流式解码。原因：避免大块内存与 OOM。后果：禁止把大文件读成整块 `std::string`/base64/整块 SQLite bind。

**A-06 原子发布**：任何用户可见输出先写临时文件，再 `publish_temp_file` 发布；`overwrite=false` 不覆盖，目录/符号链接/特殊文件拒绝；失败保留旧目标。后果：新增导出必须复用该路径与既有错误码。

**A-07 正确性优先，不伪造保存**：保存失败保留待保存数据并阻止离开；删除文件失败保留 catalog；严格校验 schema/字段/路径/UTF-8，不静默降级。原始 Markdown 不因渲染/导出被改写。

**A-08 只读/只读回退**：只读工作区用只读连接 + `query_only`；`acquire_lock=false` worker 不创建/归档/清理；只读白名单显式维护。后果：新增只读 op 必须入白名单且不入 Dart `_workerWriteOps`。

**A-09 实体级批次保存与不可变模型**：编辑器用 `diffPage` 生成最小实体级 `SaveBatch`；Dart 领域模型不可变强类型，UI 不处理原始 Map。后果：UI 不直接解析 JSON 边界以外的数据。

**A-10 生成文件不手改，双语同步**：`lib/l10n/generated/` 仅由 `flutter gen-l10n` 生成；新文案必须同时加 `app_en.arb` 与 `app_zh.arb`。

**A-11 不 push、不发布**：除非负责人明确要求；发布签名密钥不在仓库/Agent 手中；APK 仅 debug/内部。Agent 只对 Pixel 3 XL 做自动化，负责人的其它设备仅人工查看；不夸大验证。

**A-12 原生库预编译提交 + 版本同步**：`jniLibs/arm64-v8a/libmeowo_core.so` 提交入库，改原生后须 `scripts/build_android_core.sh` 重编；`kCoreVersion` 与 `pubspec.yaml` version 同步提升。原因：Android 构建不重编核心，防止版本/行为漂移。

**A-13 Impeller 对话框/渲染规则**：`DialogThemeData` 与 `BottomSheetThemeData` 设 `elevation: 0`；大弹窗禁止分数 `ScaleTransition`（防 Impeller CJK 字形图集缓存抖动），紧凑弹窗统一走单位缩放淡入 + 轻微位移（`showMeowoDialog` / `_MeowoDialogRoute`）；横向渐隐用零 FBO 控件；GPU 资源延迟释放防竞态；主题实时切换不冻结自适应 sheet。后果：新增 dialog/sheet 遵循 `ui/motion.dart` 与 `ui/surfaces.dart`。

**A-14 自适应 sheet**：手机高模态用自适应 bottom sheet，宽屏/横屏用对话框或侧窗；统一 `Meowo*` 控件（分段控件、菜单行、胶囊等）与表面令牌。后果：新增模态先复用这些组件。

**A-15 竖屏沉浸式 chrome**：竖屏底部导航与顶部搜索栏随滚动 1:1 跟手折叠（按 Tab 隔离状态），真正边到边 SafeArea；待办/备忘输入沉浸式；多选模式动画与高度/滚动位置保持稳定。

**A-16 学习卡片/洞察/回响/知识图谱/命令面板迁出本分支**：记忆卡片（闪卡）、学习洞察、今日回响、知识图谱、闪电跳转与命令面板已剥离至独立分支 `feat/study-and-command-palette`（`[[双链]]`/反链与 `#标签` 仍保留在 `dev-agent`）。原因：控制主线范围与复杂度。后果：主线不得依赖上述 5 项功能；测试树里的相关历史文件见 `testing.md` §7。

**A-17 引文与 Obsidian 导出移除**：不再提供学术引用伴随与 Obsidian/Vault 风格导出；保留的导出为 PDF（MuPDF，静态压平）与只读 Markdown（`export_markdown`，确定性 v1，只投影正文/文本框/计数，不含笔迹/资产）。

**A-18 按输入设备映射工具**：手写笔、手指、鼠标各自有独立当前工具槽（如手指工具 `_fingerTool`），笔迹/橡皮/选择按输入类型分流，支持掌拒与多指手势。后果：改工具逻辑要保持每输入类型独立。

**A-19 无限画布 = 单画布内的多张“纸”**：无限画布以 sheets 形式在同一画布内排布（模板/复制/背景选择），而不是独立文档类型或页面链。后果：页面与画布共享渲染/保存路径。

**A-20 派生 FTS5 索引自动修复**：`search_fts`（trigram）是派生数据，工作区健康检查发现不一致时自动重建，不视为用户数据损坏；<3 字符查询回退 LIKE。原因：索引可由源数据再生，避免打扰用户。后果：搜索层不得把 FTS 当唯一事实来源。

**A-21 连续滚动与分页阅读只读呈现**：阅读布局为全局设置（损坏回退分页），不改变文档数据；阅读进度与书签在 schema v4 升格为一等外键表 `reading_progress` / `bookmarks`（删文档自动级联清理，`reading.*`/`bookmarks.*` 设置键透明路由至这两张表）。
