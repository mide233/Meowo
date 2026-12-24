# AGENTS.md — 给 AI 与协作者的快速指南

只放长期有效的操作规则；详细事实见 `docs/agent/`。当前版本 `1.0.0-alpha.27`，分支 `dev-agent`。

## 开始前必读

1. `README.md` — 概览、命令、限制
2. `docs/agent/README.md` — 文档索引
3. `docs/agent/HANDOFF.md` — 当前状态、近期变更、注意事项
4. 按需：`architecture.md`（分层/模块）、`format.md`（磁盘与 schema v4）、`protocol.md`（C ABI/op/错误码）、`ux.md`（界面交互）、`testing.md`（门禁/设备）、`decisions.md`（仍有效的决策）

`docs/agent/archive/` 是历史资料（旧 schema v1–v3、各 Alpha 计划与报告），**不得作为当前实现依据**。

## 不可违反的规则

- **正确性优先**：用户数据不可静默丢失；保存失败必须保留待保存数据并阻止离开/关闭，不伪造"已保存"；删除文件失败必须保留目录项与文件；严格校验 schema/字段/路径/UTF-8，不把非法输入静默降级；原始 Markdown 不因富渲染或导出被改写。
- **原子发布与只读**：任何用户可见输出（导出、备份、提取、PDF、Markdown）先写临时文件，再用核心的 `publish_temp_file` 原子发布；`overwrite=false` 不覆盖，目录/符号链接/特殊文件一律拒绝且不触碰。只读工作区用只读连接，不创建/归档/清理/写旁文件。
- **大文件走路径与流式 I/O**：不要把 PDF/EPUB/图片/附件读成整块字符串、base64 或整块 SQLite bind；核心按 1 MiB 分块写入内容寻址 `blobs/`；图片用文件流式解码。
- **Flutter 不直接碰 SQLite/MuPDF**：只通过 `apps/meowo/lib/core/meowo_core.dart`（C ABI JSON）与 `data/repository.dart`；UI 不处理原始 `Map<String,dynamic>`（仅 JSON 解析边界）。
- **存储为 schema v4 干净起点**：不兼容旧 v1–v3 资料库；打开失败走启动错误页（导出数据 / 清空并重试）。任何 schema 变更必须同步 `workspace_schema.cpp`、`format.md`、测试，并保证事务性与可回滚。
- **不改生成文件**：`apps/meowo/lib/l10n/generated/` 由 `flutter gen-l10n` 生成；所有 UI 文案同时加到 `app_en.arb` 与 `app_zh.arb`（键与参数一致）。
- **版本号两处同步**：`apps/meowo/pubspec.yaml` 与 `packages/meowo_core/native/src/common/util.h` 的 `kCoreVersion`；`apps/meowo/android/app/src/main/jniLibs/arm64-v8a/libmeowo_core.so` 是**提交进仓库的预编译库**，改 C++/版本号后必须 `scripts/build_android_core.sh` 重编再构建 APK，否则设置页仍显示旧版本。
- **Android 桥只做加性扩展**：`scripts/check_android_bridge.py` 校验 `MainActivity.kt` 的精确签名；新增能力用新方法名（如 `openDocuments`），不要改旧方法。
- **性能与动效**：大弹窗不用分数缩放（Impeller CJK 字形图集抖动），高大的手机弹窗用 `showMeowoAdaptiveSheet`；动效时长与曲线只用 `ui/motion.dart`；颜色/圆角/间距用 `ui/tokens.dart`、`theme.dart`、`surfaces.dart`，保证明暗主题都可读。
- **不夸大验证**：只声称实际跑过的内容。Pixel 3 XL（Android 15，arm64）是唯一自动化调试设备；用户的其它手机/平板仅供人工查看，只允许 `adb install -r` 与启动，**绝不**对其发送自动点击或改动用户数据。真机未覆盖的路径要如实写明。APK 为 debug 签名，仅内部测试。
- **不 push、不发布**：除非负责人明确要求；发布密钥不在仓库。
- **内存纪律**：重任务前看 `free -h`；`flutter test -j 2`；每次 APK 构建后 `./gradlew --stop`。

## 工作方式

- 改动后至少跑：`python3 scripts/check_android_bridge.py`、`flutter analyze`、相关或全量 `flutter test -j 2 --timeout=60s`；动 C++ 再跑 `packages/meowo_core/native/build` 下的 `meowo_core_tests`。完整门禁见 `docs/agent/testing.md`。
- 文档与源码/测试同步更新：协议变更改 `protocol.md`，格式变更改 `format.md`，交互变更改 `ux.md`，重要取舍追加到 `decisions.md`，状态变化更新 `HANDOFF.md`。
- 不要新增逐版本的计划/报告文件堆积；需要留痕的内容并入 `HANDOFF.md` 或 `decisions.md`。
- 提交信息用 `type: summary`（feat/fix/perf/ui/chore/docs）。
