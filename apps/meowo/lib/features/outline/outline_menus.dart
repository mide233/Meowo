import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/home_chrome.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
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

  String labelFor(AppLocalizations l10n) {
    if (isSpecialAction) {
      return switch (specialId) {
        'image' => l10n.outlineSlashImage,
        'attachment' => l10n.outlineSlashAttachment,
        'subpage' => l10n.outlineSlashSubPage,
        _ => l10n.outlineSlashText,
      };
    }
    return switch (kind) {
      OutlineBlockKind.paragraph => l10n.outlineSlashText,
      OutlineBlockKind.heading1 => l10n.outlineSlashH1,
      OutlineBlockKind.heading2 => l10n.outlineSlashH2,
      OutlineBlockKind.heading3 => l10n.outlineSlashH3,
      OutlineBlockKind.heading4 => l10n.outlineSlashH4,
      OutlineBlockKind.heading5 => '${l10n.outlineSlashH4} (H5)',
      OutlineBlockKind.heading6 => '${l10n.outlineSlashH4} (H6)',
      OutlineBlockKind.bulletList => l10n.outlineSlashBulletList,
      OutlineBlockKind.orderedList => l10n.outlineSlashNumberedList,
      OutlineBlockKind.todoList => l10n.outlineSlashChecklist,
      OutlineBlockKind.toggle => l10n.outlineSlashToggle,
      OutlineBlockKind.blockquote => l10n.outlineSlashQuote,
      OutlineBlockKind.callout => switch (calloutVariant) {
        CalloutVariant.tip => l10n.outlineSlashNoticeTip,
        CalloutVariant.warning => l10n.outlineSlashNoticeWarning,
        CalloutVariant.danger => l10n.outlineSlashNoticeDanger,
        _ => l10n.outlineSlashNoticeInfo,
      },
      OutlineBlockKind.code => l10n.outlineSlashCodeBlock,
      OutlineBlockKind.table => l10n.outlineSlashTable,
      OutlineBlockKind.math => l10n.outlineSlashMath,
      OutlineBlockKind.divider => l10n.outlineSlashDivider,
      OutlineBlockKind.toc => l10n.outlineSlashToc,
      OutlineBlockKind.image => l10n.outlineSlashImage,
      OutlineBlockKind.attachment => l10n.outlineSlashAttachment,
      OutlineBlockKind.embed => l10n.outlineSlashSubPage,
    };
  }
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
    kind: OutlineBlockKind.heading5,
    labelEn: 'Heading 5',
    labelZh: '五级标题',
    keywords: 'h5 heading 5 biaoti',
    icon: Icons.looks_5_outlined,
  ),
  OutlineSlashItem(
    kind: OutlineBlockKind.heading6,
    labelEn: 'Heading 6',
    labelZh: '六级标题',
    keywords: 'h6 heading 6 biaoti',
    icon: Icons.looks_6_outlined,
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
    required this.onSelect,
    required this.onDismiss,
    this.selectedIndex = 0,
  });

  final String query;
  final ValueChanged<OutlineSlashItem> onSelect;
  final VoidCallback onDismiss;
  final int selectedIndex;

  @override
  Widget build(BuildContext context) {
    final items = filterSlashItems(query);
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    return Container(
      constraints: const BoxConstraints(maxWidth: 320, maxHeight: 300),
      decoration: BoxDecoration(
        color: MeowoSurface.floatingColor(scheme),
        borderRadius: BorderRadius.circular(MeowoRadius.md),
        border: MeowoSurface.hairlineBorder(context, strong: true),
        boxShadow: MeowoSurface.elevatedShadows(context, floating: true),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: items.isEmpty
            ? Padding(
                padding: const EdgeInsets.all(14),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      l10n.outlineNoMatchingCommands,
                      style: MeowoType.bodyStyle(scheme.onSurfaceVariant),
                    ),
                    const SizedBox(width: 12),
                    IconButton(
                      tooltip: l10n.close,
                      iconSize: MeowoIconSize.sm,
                      constraints: MeowoControl.toolbarIconConstraints,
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
                  final selected = i == selectedIndex.clamp(0, items.length - 1);
                  return InkWell(
                    onTap: () => onSelect(item),
                    child: Container(
                      color: selected
                          ? scheme.primaryContainer.withValues(alpha: 0.55)
                          : null,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            item.icon,
                            size: MeowoIconSize.sm,
                            color: selected
                                ? scheme.onPrimaryContainer
                                : scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              item.labelFor(l10n),
                              style: MeowoType.bodyStyle(
                                selected
                                    ? scheme.onPrimaryContainer
                                    : scheme.onSurface,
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
    required this.onSelect,
    required this.onCreate,
    this.selectedIndex = 0,
  });

  final String query;
  final List<OutlinePageSummary> pages;
  final ValueChanged<String> onSelect;
  final ValueChanged<String> onCreate;
  final int selectedIndex;

  @override
  Widget build(BuildContext context) {
    final q = query.trim().toLowerCase();
    final matches = [
      for (final p in pages)
        if (p.title.trim().isNotEmpty &&
            (q.isEmpty || p.title.toLowerCase().contains(q)))
          p,
    ].take(8).toList();
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final cleanQ = query.trim();
    final totalOptions = matches.length + (cleanQ.isNotEmpty ? 1 : 0);
    final safeSelected =
        totalOptions > 0 ? selectedIndex.clamp(0, totalOptions - 1) : -1;

    return Container(
      constraints: const BoxConstraints(maxWidth: 320, maxHeight: 260),
      decoration: BoxDecoration(
        color: MeowoSurface.floatingColor(scheme),
        borderRadius: BorderRadius.circular(MeowoRadius.md),
        border: MeowoSurface.hairlineBorder(context, strong: true),
        boxShadow: MeowoSurface.elevatedShadows(context, floating: true),
      ),
      clipBehavior: Clip.antiAlias,
      child: Material(
        type: MaterialType.transparency,
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.symmetric(vertical: 6),
          children: [
            for (var i = 0; i < matches.length; i++)
              InkWell(
                onTap: () => onSelect(matches[i].title),
                child: Container(
                  color: i == safeSelected
                      ? scheme.primaryContainer.withValues(alpha: 0.55)
                      : null,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  child: Row(
                    children: [
                      Text(
                        matches[i].icon.isEmpty ? '📄' : matches[i].icon,
                        style: const TextStyle(fontSize: 15),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          matches[i].title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeowoType.bodyStyle(
                            i == safeSelected
                                ? scheme.onPrimaryContainer
                                : scheme.onSurface,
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
                child: Container(
                  color: safeSelected == matches.length
                      ? scheme.primaryContainer.withValues(alpha: 0.55)
                      : null,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Icons.add_rounded,
                        size: MeowoIconSize.sm,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          l10n.outlineCreatePageQuoted(cleanQ),
                          style: MeowoType.bodyStyle(
                            scheme.primary,
                            weight: FontWeight.w500,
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
    this.canFormat = true,
    this.canIndent = true,
    this.canOutdent = true,
  });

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
  final bool canFormat;
  final bool canIndent;
  final bool canOutdent;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    return Focus(
      canRequestFocus: false,
      descendantsAreFocusable: false,
      child: Container(
        decoration: BoxDecoration(
          color: MeowoSurface.chromeColor(scheme),
          border: Border(
            top: BorderSide(color: MeowoSurface.dividerColor(scheme)),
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
                  tooltip: l10n.outlineInsertBlock,
                  onPressed: onInsertSlash,
                ),
                _ToolBtn(
                  icon: Icons.title_rounded,
                  tooltip: l10n.outlineBlockType,
                  onPressed: onPickBlockType,
                ),
                _ToolBtn(
                  icon: Icons.undo_rounded,
                  tooltip: l10n.undo,
                  onPressed: canUndo ? onUndo : null,
                ),
                _ToolBtn(
                  icon: Icons.redo_rounded,
                  tooltip: l10n.redo,
                  onPressed: canRedo ? onRedo : null,
                ),
                _ToolBtn(
                  icon: Icons.format_bold_rounded,
                  tooltip: l10n.outlineBold,
                  onPressed: canFormat ? () => onFormatMarker('**') : null,
                ),
                _ToolBtn(
                  icon: Icons.format_italic_rounded,
                  tooltip: l10n.outlineItalic,
                  onPressed: canFormat ? () => onFormatMarker('*') : null,
                ),
                _ToolBtn(
                  icon: Icons.format_strikethrough_rounded,
                  tooltip: l10n.outlineStrikethrough,
                  onPressed: canFormat ? () => onFormatMarker('~~') : null,
                ),
                _ToolBtn(
                  icon: Icons.highlight_rounded,
                  tooltip: l10n.outlineHighlight,
                  onPressed: canFormat ? () => onFormatMarker('==') : null,
                ),
                _ToolBtn(
                  icon: Icons.code_rounded,
                  tooltip: l10n.outlineInlineCode,
                  onPressed: canFormat ? () => onFormatMarker('`') : null,
                ),
                _ToolBtn(
                  icon: Icons.functions_rounded,
                  tooltip: l10n.outlineInlineMath,
                  onPressed: canFormat ? () => onFormatMarker(r'$') : null,
                ),
                _ToolBtn(
                  icon: Icons.link_rounded,
                  tooltip: l10n.outlineInsertLink,
                  onPressed: canFormat ? onInsertLink : null,
                ),
                _ToolBtn(
                  icon: Icons.format_indent_decrease_rounded,
                  tooltip: l10n.outlineOutdent,
                  onPressed: canOutdent ? onOutdent : null,
                ),
                _ToolBtn(
                  icon: Icons.format_indent_increase_rounded,
                  tooltip: l10n.outlineIndent,
                  onPressed: canIndent ? onIndent : null,
                ),
              ],
            ),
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
      iconSize: MeowoIconSize.md,
      tooltip: tooltip,
      onPressed: onPressed,
      constraints: MeowoControl.toolbarIconConstraints,
      padding: EdgeInsets.zero,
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

Future<String?> showOutlineEmojiPicker(BuildContext context) {
  return showMeowoAdaptiveSheet<String>(
    context: context,
    builder: (ctx, sc) {
      final l10n = ctx.l10n;
      final scheme = Theme.of(ctx).colorScheme;
      return Column(
        children: [
          MeowoSheetHeader(
            title: l10n.outlineChooseIcon,
            onClose: () => Navigator.of(ctx).pop(),
            action: TextButton(
              onPressed: () => Navigator.of(ctx).pop(''),
              child: Text(l10n.outlineRemove),
            ),
          ),
          Divider(height: 1, color: MeowoSurface.dividerColor(scheme)),
          Expanded(
            child: SingleChildScrollView(
              controller: sc,
              padding: const EdgeInsets.all(16),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final e in kOutlineEmojis)
                    InkWell(
                      borderRadius: BorderRadius.circular(MeowoRadius.sm),
                      onTap: () => Navigator.of(ctx).pop(e),
                      child: Container(
                        width: 48,
                        height: 48,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: MeowoSurface.blockColor(scheme),
                          borderRadius: BorderRadius.circular(MeowoRadius.sm),
                        ),
                        child: Text(e, style: const TextStyle(fontSize: 22)),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
}

Future<OutlineCover?> showOutlineCoverPicker(
  BuildContext context, {
  required VoidCallback onPickImage,
}) {
  return showMeowoAdaptiveSheet<OutlineCover>(
    context: context,
    builder: (ctx, sc) {
      final l10n = ctx.l10n;
      final scheme = Theme.of(ctx).colorScheme;
      return Column(
        children: [
          MeowoSheetHeader(
            title: l10n.outlinePageCover,
            onClose: () => Navigator.of(ctx).pop(),
            action: TextButton(
              onPressed: () => Navigator.of(ctx).pop(OutlineCover.none),
              child: Text(l10n.outlineRemoveCover),
            ),
          ),
          Divider(height: 1, color: MeowoSurface.dividerColor(scheme)),
          Expanded(
            child: SingleChildScrollView(
              controller: sc,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.outlineGradients,
                    style: MeowoType.labelStyle(
                      scheme.onSurfaceVariant,
                      weight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final g in OutlineCover.gradientPresets)
                        InkWell(
                          borderRadius: BorderRadius.circular(MeowoRadius.xs),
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
                              borderRadius:
                                  BorderRadius.circular(MeowoRadius.xs),
                              gradient: LinearGradient(colors: g.colors),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Text(
                    l10n.outlineColors,
                    style: MeowoType.labelStyle(
                      scheme.onSurfaceVariant,
                      weight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final hex in OutlineCover.colorPresets)
                        InkWell(
                          borderRadius: BorderRadius.circular(MeowoRadius.xs),
                          onTap: () => Navigator.of(ctx).pop(
                            OutlineCover(
                              type: OutlineCoverType.color,
                              value: hex,
                            ),
                          ),
                          child: Container(
                            width: 44,
                            height: 36,
                            decoration: BoxDecoration(
                              color: colorFromHex(hex),
                              borderRadius:
                                  BorderRadius.circular(MeowoRadius.xs),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    icon: const Icon(
                      Icons.photo_outlined,
                      size: MeowoIconSize.sm,
                    ),
                    label: Text(l10n.outlineChooseLocalImage),
                    onPressed: () {
                      Navigator.of(ctx).pop();
                      onPickImage();
                    },
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    },
  );
}

Future<OutlineStarterTemplate?> showOutlineTemplatePicker(
  BuildContext context,
) {
  return showMeowoAdaptiveSheet<OutlineStarterTemplate>(
    context: context,
    builder: (ctx, sc) {
      final l10n = ctx.l10n;
      final zh = Localizations.localeOf(ctx).languageCode == 'zh';
      final scheme = Theme.of(ctx).colorScheme;
      return Column(
        children: [
          MeowoSheetHeader(
            title: l10n.outlineNewFromTemplate,
            onClose: () => Navigator.of(ctx).pop(),
          ),
          Divider(height: 1, color: MeowoSurface.dividerColor(scheme)),
          Expanded(
            child: ListView(
              controller: sc,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              children: [
                for (final tpl in kOutlineStarterTemplates)
                  ListTile(
                    leading: Text(tpl.icon, style: const TextStyle(fontSize: 20)),
                    title: Text(tpl.titleFor(zh)),
                    onTap: () => Navigator.of(ctx).pop(tpl),
                  ),
              ],
            ),
          ),
        ],
      );
    },
  );
}

Future<({String? parentId})?> showOutlineMoveParentPicker(
  BuildContext context, {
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
    builder: (ctx, sc) {
      final l10n = ctx.l10n;
      final scheme = Theme.of(ctx).colorScheme;
      return Column(
        children: [
          MeowoSheetHeader(
            title: l10n.outlineMoveTo,
            onClose: () => Navigator.of(ctx).pop(),
          ),
          Divider(height: 1, color: MeowoSurface.dividerColor(scheme)),
          Expanded(
            child: ListView(
              controller: sc,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              children: [
                ListTile(
                  leading: const Icon(Icons.home_outlined),
                  title: Text(l10n.outlineTopLevelRoot),
                  onTap: () => Navigator.of(ctx).pop((parentId: null)),
                ),
                for (final p in candidates)
                  ListTile(
                    leading: Text(
                      p.icon.isEmpty ? '📄' : p.icon,
                      style: const TextStyle(fontSize: 18),
                    ),
                    title: Text(p.title.isEmpty ? l10n.untitled : p.title),
                    onTap: () => Navigator.of(ctx).pop((parentId: p.id)),
                  ),
              ],
            ),
          ),
        ],
      );
    },
  );
}
