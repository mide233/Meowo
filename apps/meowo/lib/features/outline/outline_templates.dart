class OutlineStarterTemplate {
  const OutlineStarterTemplate({
    required this.id,
    required this.icon,
    required this.titleEn,
    required this.titleZh,
    required this.markdownEn,
    required this.markdownZh,
  });

  final String id;
  final String icon;
  final String titleEn;
  final String titleZh;
  final String markdownEn;
  final String markdownZh;

  String titleFor(bool zh) => zh ? titleZh : titleEn;
  String markdownFor(bool zh) => zh ? markdownZh : markdownEn;
}

const List<OutlineStarterTemplate> kOutlineStarterTemplates = [
  OutlineStarterTemplate(
    id: 'meeting',
    icon: '📝',
    titleEn: 'Meeting Notes',
    titleZh: '会议纪要',
    markdownEn: ''':::info
**Date:** · **Participants:** · **Goal:**
:::

## Agenda

- [ ] Review progress
- [ ] Unblock open issues
- [ ] Align on next milestone

## Discussion

+++ Detailed notes
Capture key decisions, trade-offs, and links to related docs.
+++

## Action Items

| Owner | Task | Due |
| :--- | :--- | :--- |
| | | |
''',
    markdownZh: ''':::info
**时间：** · **参会人：** · **目标：**
:::

## 议程

- [ ] 同步当前进展
- [ ] 讨论阻塞问题
- [ ] 对齐下一里程碑

## 讨论记录

+++ 详细笔记
记录关键结论、取舍理由以及关联文档链接。
+++

## 行动项

| 负责人 | 任务 | 截止日期 |
| :--- | :--- | :--- |
| | | |
''',
  ),
  OutlineStarterTemplate(
    id: 'spec',
    icon: '📐',
    titleEn: 'Project Spec',
    titleZh: '项目方案',
    markdownEn: '''[TOC]

## Background & Goal

Describe the problem we are solving and what success looks like.

:::tip
Keep scope explicit — list what is **out of scope** too.
:::

## Requirements

- [ ] Core requirement 1
- [ ] Core requirement 2

## Design Details

| Area | Decision | Trade-off |
| :--- | :--- | :--- |
| Data | | |
| UI | | |

## Risks & Open Questions

+++ Open questions
- Question 1?
+++
''',
    markdownZh: '''[TOC]

## 背景与目标

描述要解决的问题以及成功的衡量标准。

:::tip
明确边界 —— 同时列出**本期不做**的内容。
:::

## 需求清单

- [ ] 核心需求 1
- [ ] 核心需求 2

## 方案设计

| 模块 | 决策 | 取舍 |
| :--- | :--- | :--- |
| 数据 | | |
| 界面 | | |

## 风险与待确认

+++ 待确认问题
- 问题 1？
+++
''',
  ),
  OutlineStarterTemplate(
    id: 'rfc',
    icon: '⚙️',
    titleEn: 'Technical RFC',
    titleZh: '技术评审 (RFC)',
    markdownEn: '''[TOC]

:::warning
Status: **Draft** · Reviewers:
:::

## Context

Why do we need this change now?

## Proposal

```dart
// Example interface or schema snippet
```

## Alternatives Considered

| Option | Pros | Cons |
| :--- | :--- | :--- |
| A | | |
| B | | |

## Rollout Plan

- [ ] Implementation & unit tests
- [ ] Verification & benchmarks
- [ ] Release
''',
    markdownZh: '''[TOC]

:::warning
状态：**草稿** · 评审人：
:::

## 背景

为什么现在需要这项变更？

## 提案设计

```dart
// 示例接口或数据结构
```

## 备选方案对比

| 方案 | 优点 | 缺点 |
| :--- | :--- | :--- |
| 方案 A | | |
| 方案 B | | |

## 上线计划

- [ ] 实现与单元测试
- [ ] 验证与性能基准
- [ ] 发布
''',
  ),
  OutlineStarterTemplate(
    id: 'weekly',
    icon: '📅',
    titleEn: 'Weekly Plan',
    titleZh: '周计划',
    markdownEn: '''## Top Priorities

- [ ] Priority 1
- [ ] Priority 2
- [ ] Priority 3

## Schedule

| Day | Focus | Notes |
| :--- | :--- | :--- |
| Mon | | |
| Tue | | |
| Wed | | |
| Thu | | |
| Fri | | |

## Weekly Reflection

> What went well, and what should change next week?
''',
    markdownZh: '''## 本周重点

- [ ] 重点 1
- [ ] 重点 2
- [ ] 重点 3

## 日程安排

| 星期 | 聚焦事项 | 备注 |
| :--- | :--- | :--- |
| 周一 | | |
| 周二 | | |
| 周三 | | |
| 周四 | | |
| 周五 | | |

## 每周复盘

> 这周做得好的地方是什么？下周可以改进什么？
''',
  ),
];
