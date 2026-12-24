# Meowo Agent 文档索引

当前版本 `1.0.0-alpha.27`（分支 `dev-agent`，未 push）。本目录只保留**与当前代码一致**的文档；历史材料在 [archive/](archive/README.md)。

| 文档 | 用途 | 何时更新 |
|---|---|---|
| [HANDOFF.md](HANDOFF.md) | 当前状态、近期变更、已知问题、下一步 | 每次交付/重要变更 |
| [architecture.md](architecture.md) | 分层、模块地图、worker、渲染/编辑模型、动效与主题 | 结构变化 |
| [format.md](format.md) | 磁盘布局、schema v4、FTS5、同步元数据、`.meowo`/vault 格式 | schema 或容器变化 |
| [protocol.md](protocol.md) | C ABI、JSON op、错误码、只读白名单、原子发布 | 增删/修改 op |
| [ux.md](ux.md) | 导航、各页面与编辑器交互、动效/明暗/无障碍规则 | 交互变化 |
| [testing.md](testing.md) | 门禁命令、已验证数字、设备策略、测试地图、缺口 | 门禁/数字变化 |
| [decisions.md](decisions.md) | 仍然有效的架构/产品决策（ADR） | 新的重要取舍 |

## 约定

- 文档、源码、测试在同一次变更里同步；不再为每个版本新增 plans/reports 文件，留痕并入 HANDOFF 或 decisions。
- 只写已核实的事实；验证结论必须对应实际跑过的命令/设备。
- 新增 UI 文案同时改 `app_en.arb` 与 `app_zh.arb`，不手改 `lib/l10n/generated/`。
- 仓库规则速览见根目录 [AGENTS.md](../../AGENTS.md)。
