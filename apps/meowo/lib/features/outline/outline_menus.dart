import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../ui/home_chrome.dart';
import 'outline_block_model.dart';
import 'outline_templates.dart';

class OutlineSlashItem {
  const OutlineSlashItem({
    required this.kind,
    required this.labelEn,
    required this.labelZh,
    required this.keywords,
    required this.icon,
    this.calloutVariant,
    this.isSpecialAction = false,
    this.specialId = '',
  });

  final OutlineBlockKind kind;
  final String labelEn;
  final String labelZh;
  final String keywords;
  final IconData icon;
  final CalloutVariant? calloutVariant;
  final bool isSpecialAction;
  final String specialId;

  String label(bool zh) => zh ? labelZh : labelEn;
}

const List<OutlineSlashItem> kOutlineSlashItems = [
  OutlineSlashItem(
    kind: OutlineBlockKind.paragraph,
    labelEn: 'Text',
    labelZh: '正文',
    keywords: 'text paragraph p plain zhengwen',
    icon: Icons.notes_rounded,
  ),
  OutlineSlashItem(
    kind: OutlineBlockKind.heading1,
    labelEn: 'Heading 1',
    labelZh: '一级标题',
    keywords: 'h1 heading title 1 biaoti',
    icon: Icons.looks_one_outlined,
  ),
  OutlineSlashItem(
    kind: OutlineBlockKind.heading2,
    labelEn: 'Heading 2',
    labelZh: '二级标题',
    keywords: 'h2 heading subtitle 2 biaoti',
    icon: Icons.looks_two_outlined,
  ),
  OutlineSlashItem(
    kind: OutlineBlockKind.heading3,
    labelEn: 'Heading 3',
    labelZh: '三级标题',
    keywords: 'h3 heading 3 biaoti',
    icon: Icons.looks_3_outlined,
  ),
  OutlineSlashItem(
    kind: OutlineBlockKind.heading4,
    labelEn: 'Heading 4',
    labelZh: '四级标题',
    keywords: 'h4 heading 4 biaoti',
    icon: Icons.looks_4_outlined,
  ),
  OutlineSlashItem(
    kind: OutlineBlockKind.bulletList,
    labelEn: 'Bullet List',
    labelZh: '无序列表',
    keywords: 'bullet list ul dot liebiao',
    icon: Icons.format_list_bulleted_rounded,
  ),
  OutlineSlashItem(
    kind: OutlineBlockKind.orderedList,
    labelEn: 'Numbered List',
    labelZh: '有序列表',
    keywords: 'number ordered list ol liebiao',
    icon: Icons.format_list_numbered_rounded,
  ),
  OutlineSlashItem(
    kind: OutlineBlockKind.todoList,
    labelEn: 'Checklist',
    labelZh: '待办清单',
    keywords: 'todo task checkbox check daiban',
    icon: Icons.check_box_outlined,
  ),
  OutlineSlashItem(
    kind: OutlineBlockKind.toggle,
    labelEn: 'Toggle',
    labelZh: '折叠块',
    keywords: 'toggle collapse details fold zhedie',
    icon: Icons.arrow_right_rounded,
  ),
  OutlineSlashItem(
    kind: OutlineBlockKind.blockquote,
    labelEn: 'Quote',
    labelZh: '引用',
    keywords: 'quote blockquote yinyong',
    icon: Icons.format_quote_rounded,
  ),
  OutlineSlashItem(
    kind: OutlineBlockKind.callout,
    calloutVariant: CalloutVariant.info,
    labelEn: 'Notice (Info)',
    labelZh: '提示块 (信息)',
    keywords: 'callout notice info tishi',
    icon: Icons.info_outline_rounded,
  ),
  OutlineSlashItem(
    kind: OutlineBlockKind.callout,
    calloutVariant: CalloutVariant.tip,
    labelEn: 'Notice (Tip)',
    labelZh: '提示块 (技巧)',
    keywords: 'callout notice tip success jiqiao',
    icon: Icons.lightbulb_outline_rounded,
  ),
  OutlineSlashItem(
    kind: OutlineBlockKind.callout,
    calloutVariant: CalloutVariant.warning,
    labelEn: 'Notice (Warning)',
    labelZh: '提示块 (警告)',
    keywords: 'callout notice warning warn jinggao',
    icon: Icons.warning_amber_rounded,
  ),
  OutlineSlashItem(
    kind: OutlineBlockKind.callout,
    calloutVariant: CalloutVariant.danger,
    labelEn: 'Notice (Danger)',
    labelZh: '提示块 (危险)',
    keywords: 'callout notice danger error weixian',
    icon: Icons.error_outline_rounded,
  ),
  OutlineSlashItem(
    kind: OutlineBlockKind.code,
    labelEn: 'Code Block',
    labelZh: '代码块',
    keywords: 'code snippet pre daima',
    icon: Icons.code_rounded,
  ),
  OutlineSlashItem(
    kind: OutlineBlockKind.table,
    labelEn: 'Table',
    labelZh: '表格',
    keywords: 'table grid biaoge',
    icon: Icons.table_chart_outlined,
  ),
  OutlineSlashItem(
    kind: OutlineBlockKind.math,
    labelEn: 'Math Formula',
    labelZh: '数学公式',
    keywords: 'math latex formula equation gongshi',
    icon: Icons.functions_rounded,
  ),
  OutlineSlashItem(
    kind: OutlineBlockKind.divider,
    labelEn: 'Divider',
    labelZh: '分割线',
    keywords: 'divider hr line separator fengexian',
    icon: Icons.horizontal_rule_rounded,
  ),
  OutlineSlashItem(
    kind: OutlineBlockKind.toc,
    labelEn: 'Table of Contents',
    labelZh: '页内目录',
    keywords: 'toc contents outline mulu',
    icon: Icons.toc_rounded,
  ),
  OutlineSlashItem(
    kind: OutlineBlockKind.image,
    isSpecialAction: true,
    specialId: 'image',
    labelEn: 'Image',
    labelZh: '图片',
    keywords: 'image picture photo tupian',
    icon: Icons.image_outlined,
  ),
  OutlineSlashItem(
    kind: OutlineBlockKind.attachment,
    isSpecialAction: true,
    specialId: 'attachment',
    labelEn: 'File Attachment',
    labelZh: '文件附件',
    keywords: 'file attachment upload fujian',
    icon: Icons.attach_file_rounded,
  ),
  OutlineSlashItem(
    kind: OutlineBlockKind.embed,
    isSpecialAction: true,
    specialId: 'subpage',
    labelEn: 'New Sub-Page',
    labelZh: '嵌入子页面',
    keywords: 'subpage embed child page ziye',
    icon: Icons.article_outlined,
  ),
];

List<OutlineSlashItem> filterSlashItems(String query) {
  final q = query.trim().toLowerCase();
  if (q.isEmpty) return kOutlineSlashItems;
  return [
    for (final item in kOutlineSlashItems)
      if (item.labelEn.toLowerCase().contains(q) ||
          item.labelZh.toLowerCase().contains(q) ||
          item.keywords.contains(q))
        item,
  ];
}

class OutlineSlashPalette extends StatelessWidget {
  const OutlineSlashPalette({
    super.key,
    required this.query,
    required this.zh,
    required this.onSelect,
    required this.onDismiss,
  });

  final String query;
  final bool zh;
  final ValueChanged<OutlineSlashItem> onSelect;
  final VoidCallback onDismiss;

  @override
  Widget build(BuildContext context) {
    final items = filterSlashItems(query);
    final scheme = Theme.of(context).colorScheme;
    return Material(
      elevation: 8,
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320, maxHeight: 300),
        child: items.isEmpty
            ? Padding(
                padding: const EdgeInsets.all(16),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      zh ? '无匹配命令' : 'No matching commands',
                      style: TextStyle(color: scheme.onSurfaceVariant),
                    ),
                    const Spacer(),
                    IconButton(
                      iconSize: 18,
                      icon: const Icon(Icons.close_rounded),
                      onPressed: onDismiss,
                    ),
                  ],
                ),
              )
            : ListView.builder(
                shrinkWrap: true,
                padding: const EdgeInsets.symmetric(vertical: 6),
                itemCount: items.length,
                itemBuilder: (context, i) {
                  final item = items[i];
                  return InkWell(
                    onTap: () => onSelect(item),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            item.icon,
                            size: 18,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              item.label(zh),
                              style: TextStyle(
                                fontSize: 13.5,
                                color: scheme.onSurface,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
      ),
    );
  }
}

class OutlineWikiPopup extends StatelessWidget {
  const OutlineWikiPopup({
    super.key,
    required this.query,
    required this.pages,
    required this.zh,
    required this.onSelect,
    required this.onCreate,
  });

  final String query;
  final List<OutlinePageSummary> pages;
  final bool zh;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onCreate;

  @override
  Widget build(BuildContext context) {
    final q = query.trim().toLowerCase();
    final matches = [
      for (final p in pages)
        if (q.isEmpty || p.title.toLowerCase().contains(q)) p,
    ].take(8).toList();
    final scheme = Theme.of(context).colorScheme;
    final cleanQ = query.trim();

    return Material(
      elevation: 8,
      color: scheme.surfaceContainerLow,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 320, maxHeight: 260),
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 6),
          children: [
            for (final p in matches)
              InkWell(
                onTap: () => onSelect(p.title.isEmpty ? 'Untitled' : p.title),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  child: Row(
                    children: [
                      Text(
                        p.icon.isEmpty ? '📄' : p.icon,
                        style: const TextStyle(fontSize: 15),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          p.title.isEmpty ? (zh ? '无标题' : 'Untitled') : p.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13.5,
                            color: scheme.onSurface,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            if (cleanQ.isNotEmpty)
              InkWell(
                onTap: () => onCreate(cleanQ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.add_rounded, size: 18, color: scheme.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          zh ? '新建页面 "$cleanQ"' : 'Create "$cleanQ"',
                          style: TextStyle(
                            fontSize: 13.5,
                            color: scheme.primary,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Compact formatting toolbar docked above the keyboard (mobile) or on demand.
class OutlineFormatToolbar extends StatelessWidget {
  const OutlineFormatToolbar({
    super.key,
    required this.zh,
    required this.canUndo,
    required this.canRedo,
    required this.onUndo,
    required this.onRedo,
    required this.onInsertSlash,
    required this.onFormatMarker,
    required this.onInsertLink,
    required this.onIndent,
    required this.onOutdent,
    required this.onPickBlockType,
  });

  final bool zh;
  final bool canUndo;
  final bool canRedo;
  final VoidCallback onUndo;
  final VoidCallback onRedo;
  final VoidCallback onInsertSlash;
  final ValueChanged<String> onFormatMarker;
  final VoidCallback onInsertLink;
  final VoidCallback onIndent;
  final VoidCallback onOutdent;
  final VoidCallback onPickBlockType;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainerLow,
        border: Border(
          top: BorderSide(color: scheme.outlineVariant.withValues(alpha: 0.45)),
        ),
      ),
      child: SafeArea(
        top: false,
        left: false,
        right: false,
        bottom: true,
        child: SizedBox(
          height: 41,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            children: [
              _ToolBtn(
                icon: Icons.add_circle_outline_rounded,
                tooltip: zh ? '插入块 (/)' : 'Insert block (/)',
                onPressed: onInsertSlash,
              ),
              _ToolBtn(
                icon: Icons.title_rounded,
                tooltip: zh ? '块类型' : 'Block type',
                onPressed: onPickBlockType,
              ),
              _ToolBtn(
                icon: Icons.format_bold_rounded,
                tooltip: zh ? '加粗' : 'Bold',
                onPressed: () => onFormatMarker('**'),
              ),
              _ToolBtn(
                icon: Icons.format_italic_rounded,
                tooltip: zh ? '斜体' : 'Italic',
                onPressed: () => onFormatMarker('*'),
              ),
              _ToolBtn(
                icon: Icons.format_strikethrough_rounded,
                tooltip: zh ? '删除线' : 'Strikethrough',
                onPressed: () => onFormatMarker('~~'),
              ),
              _ToolBtn(
                icon: Icons.highlight_rounded,
                tooltip: zh ? '高亮' : 'Highlight',
                onPressed: () => onFormatMarker('=='),
              ),
              _ToolBtn(
                icon: Icons.code_rounded,
                tooltip: zh ? '行内代码' : 'Inline code',
                onPressed: () => onFormatMarker('`'),
              ),
              _ToolBtn(
                icon: Icons.functions_rounded,
                tooltip: zh ? '行内公式' : 'Inline math',
                onPressed: () => onFormatMarker(r'$'),
              ),
              _ToolBtn(
                icon: Icons.link_rounded,
                tooltip: zh ? '插入链接' : 'Insert link',
                onPressed: onInsertLink,
              ),
              _ToolBtn(
                icon: Icons.format_indent_decrease_rounded,
                tooltip: zh ? '减少缩进' : 'Outdent',
                onPressed: onOutdent,
              ),
              _ToolBtn(
                icon: Icons.format_indent_increase_rounded,
                tooltip: zh ? '增加缩进' : 'Indent',
                onPressed: onIndent,
              ),
              _ToolBtn(
                icon: Icons.undo_rounded,
                tooltip: zh ? '撤销' : 'Undo',
                onPressed: canUndo ? onUndo : null,
              ),
              _ToolBtn(
                icon: Icons.redo_rounded,
                tooltip: zh ? '重做' : 'Redo',
                onPressed: canRedo ? onRedo : null,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ToolBtn extends StatelessWidget {
  const _ToolBtn({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      iconSize: 19,
      tooltip: tooltip,
      onPressed: onPressed,
      constraints: const BoxConstraints(minWidth: 36, minHeight: 36),
      icon: Icon(icon),
    );
  }
}

const List<String> kOutlineEmojis = [
  '📄', '📝', '📚', '📖', '💡', '🔥', '🚀', '⭐',
  '🎯', '🧭', '🗂️', '📁', '🏗️', '⚙️', '🧪', '🔬',
  '📊', '📈', '📅', '✅', '🧠', '💬', '🔒', '🔑',
  '🌍', '🎨', '🎵', '📌', '⚡', '🛠️', '🌱', '💎',
];

Future<String?> showOutlineEmojiPicker(BuildContext context, {required bool zh}) {
  return showMeowoAdaptiveSheet<String>(
    context: context,
    builder: (ctx, _) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  zh ? '选择页面图标' : 'Choose page icon',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
                const Spacer(),
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(''),
                  child: Text(zh ? '移除' : 'Remove'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final e in kOutlineEmojis)
                  InkWell(
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => Navigator.of(ctx).pop(e),
                    child: Container(
                      width: 44,
                      height: 44,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: Theme.of(ctx).colorScheme.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Text(e, style: const TextStyle(fontSize: 22)),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
  );
}

Future<OutlineCover?> showOutlineCoverPicker(
  BuildContext context, {
  required bool zh,
  required VoidCallback onPickImage,
}) {
  return showMeowoAdaptiveSheet<OutlineCover>(
    context: context,
    builder: (ctx, _) => SafeArea(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  zh ? '设置封面' : 'Page cover',
                  style: Theme.of(ctx).textTheme.titleMedium,
                ),
                const Spacer(),
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(OutlineCover.none),
                  child: Text(zh ? '移除封面' : 'Remove'),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Text(
              zh ? '渐变' : 'Gradients',
              style: Theme.of(ctx).textTheme.labelMedium,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final g in OutlineCover.gradientPresets)
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => Navigator.of(ctx).pop(
                      OutlineCover(
                        type: OutlineCoverType.gradient,
                        value: g.id,
                      ),
                    ),
                    child: Container(
                      width: 72,
                      height: 36,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        gradient: LinearGradient(colors: g.colors),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              zh ? '纯色' : 'Colors',
              style: Theme.of(ctx).textTheme.labelMedium,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final hex in OutlineCover.colorPresets)
                  InkWell(
                    borderRadius: BorderRadius.circular(8),
                    onTap: () => Navigator.of(ctx).pop(
                      OutlineCover(type: OutlineCoverType.color, value: hex),
                    ),
                    child: Container(
                      width: 40,
                      height: 36,
                      decoration: BoxDecoration(
                        color: colorFromHex(hex),
                        borderRadius: BorderRadius.circular(8),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              icon: const Icon(Icons.photo_outlined, size: 18),
              label: Text(zh ? '从本地选择图片' : 'Choose local image'),
              onPressed: () {
                Navigator.of(ctx).pop();
                onPickImage();
              },
            ),
          ],
        ),
      ),
    ),
  );
}

Future<OutlineStarterTemplate?> showOutlineTemplatePicker(
  BuildContext context, {
  required bool zh,
}) {
  return showMeowoAdaptiveSheet<OutlineStarterTemplate>(
    context: context,
    builder: (ctx, _) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            zh ? '从模板新建页面' : 'New page from template',
            style: Theme.of(ctx).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          for (final tpl in kOutlineStarterTemplates)
            ListTile(
              leading: Text(tpl.icon, style: const TextStyle(fontSize: 20)),
              title: Text(tpl.titleFor(zh)),
              onTap: () => Navigator.of(ctx).pop(tpl),
            ),
        ],
      ),
    ),
  );
}

Future<({String? parentId})?> showOutlineMoveParentPicker(
  BuildContext context, {
  required bool zh,
  required List<OutlinePageSummary> pages,
  required String movingPageId,
}) {
  final disallowed = <String>{movingPageId};
  bool added = true;
  while (added) {
    added = false;
    for (final p in pages) {
      if (p.parentId != null &&
          disallowed.contains(p.parentId!) &&
          disallowed.add(p.id)) {
        added = true;
      }
    }
  }
  final candidates = pages.where((p) => !disallowed.contains(p.id)).toList();

  return showMeowoAdaptiveSheet<({String? parentId})>(
    context: context,
    builder: (ctx, _) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            zh ? '移动到...' : 'Move to...',
            style: Theme.of(ctx).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          ListTile(
            leading: const Icon(Icons.home_outlined),
            title: Text(zh ? '顶层（根目录）' : 'Top level (root)'),
            onTap: () => Navigator.of(ctx).pop((parentId: null)),
          ),
          for (final p in candidates)
            ListTile(
              leading: Text(
                p.icon.isEmpty ? '📄' : p.icon,
                style: const TextStyle(fontSize: 18),
              ),
              title: Text(p.title.isEmpty ? (zh ? '无标题' : 'Untitled') : p.title),
              onTap: () => Navigator.of(ctx).pop((parentId: p.id)),
            ),
        ],
      ),
    ),
  );
}
