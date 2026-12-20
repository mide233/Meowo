import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';

String pageBackgroundLabel(AppLocalizations l10n, PageBackground background) {
  return switch (background) {
    PageBackground.blank => l10n.bgBlank,
    PageBackground.ruled => l10n.bgRuled,
    PageBackground.grid => l10n.bgGrid,
    PageBackground.dotted => l10n.bgDotted,
    PageBackground.cornell => l10n.bgCornell,
    PageBackground.todo => l10n.bgTodo,
    PageBackground.music => l10n.bgMusic,
    PageBackground.isometric => l10n.bgIsometric,
  };
}

Future<PageBackground?> showPageBackgroundDialog(
  BuildContext context, {
  required PageBackground initial,
}) {
  return showDialog<PageBackground>(
    context: context,
    builder: (dialogContext) => _PageBackgroundDialog(initial: initial),
  );
}

class _PageBackgroundDialog extends StatefulWidget {
  const _PageBackgroundDialog({required this.initial});

  final PageBackground initial;

  @override
  State<_PageBackgroundDialog> createState() => _PageBackgroundDialogState();
}

class _PageBackgroundDialogState extends State<_PageBackgroundDialog> {
  late PageBackground _background = widget.initial;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final width = (screenWidth - 96).clamp(220.0, 320.0).toDouble();
    return AlertDialog(
      key: const ValueKey('page-background-dialog'),
      scrollable: true,
      title: Text(l10n.pageBackground),
      content: SizedBox(
        width: width,
        child: Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final background in PageBackground.values)
              ChoiceChip(
                key: ValueKey('page-bg-${background.name}'),
                label: Text(pageBackgroundLabel(l10n, background)),
                selected: _background == background,
                onSelected: (_) => setState(() => _background = background),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('page-background-apply'),
          onPressed: () => Navigator.of(context).pop(_background),
          child: Text(l10n.apply),
        ),
      ],
    );
  }
}
