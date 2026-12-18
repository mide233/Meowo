# Meowo 文档中心（当前事实来源）

- 当前版本：`1.0.0-alpha.9+9`（2026-12-19）
- 覆盖平台：Android arm64-v8a（Android 12+）、Linux x64
- 状态：全面重写完成，自动门禁与 Linux 压力验证通过；Android 真机未验证（无连接设备）
- 旧版规划、访谈与 Alpha.1–Alpha.8 报告已归档到 `archive/`，仅作历史参考

---

## 1. 阅读顺序

| 顺序 | 文档 | 内容 |
|---:|---|---|
| 1 | [architecture.md](architecture.md) | 分层、模块职责、内存/并发/保存/导出策略 |
| 2 | [format.md](format.md) | workspace 与 `.meowo` schema v2、不变量、归档策略 |
| 3 | [protocol.md](protocol.md) | C ABI、错误 JSON、全部核心操作 |
| 4 | [ux.md](ux.md) | 全新界面结构、输入与快捷键、本地化、Android 文件桥 |
| 5 | [testing.md](testing.md) | 自动门禁、基准、压力测试、真机手工清单 |
| 6 | [decisions.md](decisions.md) | 本轮重写决策记录（D-036 起） |
| 7 | [plans/2026-12-18-full-rewrite-v2.md](plans/2026-12-18-full-rewrite-v2.md) | 本轮执行计划与结果 |
| 8 | [reports/2026-12-19-full-rewrite-delivery.md](reports/2026-12-19-full-rewrite-delivery.md) | 交付证据、产物哈希、限制与待验收项 |

## 2. 权威顺序

1. 负责人当前明确指令；
2. 本目录当前文档（`architecture/format/protocol/ux/testing/decisions`）；
3. 计划与报告；
4. `archive/` 中的历史文档（不得作为当前实现依据）；
5. 代码注释。

发现冲突时先更新文档/决策并报告，不静默改变语义。

## 3. 仓库入口

- 构建/运行/依赖：[根目录 README](../../README.md)
- AI/协作者规则：[AGENTS.md](../../AGENTS.md)
- 第三方许可证清单：[THIRD_PARTY_NOTICES.md](../../THIRD_PARTY_NOTICES.md)
- 计划模板与历史计划：`plans/`、`archive/plans/`
- 交付报告：`reports/`

## 4. 常用命令

```bash
scripts/verify.sh                # 核心 Debug + CTest + gen-l10n + analyze + Flutter tests
scripts/verify.sh --bench        # 再跑 Release 基准
scripts/bench.sh                 # 500 页 / 20k 笔迹 / 64 MiB 资产 / 峰值 RSS
scripts/stress_large_pdf.sh      # 120 MiB 矢量 + 329 MiB PNG 回退压力
scripts/build_linux_app.sh
ANDROID_HOME=... JAVA_HOME=... scripts/build_android_apk.sh
```

## 5. 当前限制摘要

- 无 Android 真机运行验证；APK 为 debug 签名，不能用于商店。
- Windows 工程与 Windows Ink 未实现；归档文档中的桌面承诺不代表已交付。
- 书籍以固定页呈现：加密 PDF、EPUB 与 >128 MiB PDF 使用 PNG 页面；不保留可搜索文本层/大纲/链接/OCR。
- Markdown 预览使用已停止维护的 `flutter_markdown`；公式/代码高亮等未完整实现。
- `.meowo` 与 workspace 为 schema v2；旧 Alpha 资料库只自动归档，不做在线迁移；归档保留旧文档但新应用不会列出。
- 未包含完整 AGPL 许可证文本（仅 `LICENSE` 通知），正式发布前需补齐。
- 详细真机验收清单见 [testing.md](testing.md)。
