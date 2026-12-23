import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/controls.dart';
import '../../ui/motion.dart';
import '../../ui/theme.dart';

/// Paper backgrounds natively rendered by `paintInfiniteBackdrop`.
const List<PageBackground> kInfinitePageBackgrounds = <PageBackground>[
  PageBackground.blank,
  PageBackground.ruled,
  PageBackground.grid,
  PageBackground.dotted,
  PageBackground.isometric,
];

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
  PaperTone? initialTone,
  ValueChanged<PaperTone>? onToneChanged,
  bool isInfinite = false,
}) {
  return showMeowoDialog<PageBackground>(
    context: context,
    builder: (dialogContext) => _PageBackgroundDialog(
      initial: initial,
      initialTone: initialTone,
      onToneChanged: onToneChanged,
      isInfinite: isInfinite,
    ),
  );
}

class _PageBackgroundDialog extends StatefulWidget {
  const _PageBackgroundDialog({
    required this.initial,
    this.initialTone,
    this.onToneChanged,
    this.isInfinite = false,
  });

  final PageBackground initial;
  final PaperTone? initialTone;
  final ValueChanged<PaperTone>? onToneChanged;
  final bool isInfinite;

  @override
  State<_PageBackgroundDialog> createState() => _PageBackgroundDialogState();
}

class _PageBackgroundDialogState extends State<_PageBackgroundDialog> {
  late PageBackground _background =
      widget.isInfinite && !kInfinitePageBackgrounds.contains(widget.initial)
          ? PageBackground.blank
          : widget.initial;
  late PaperTone _tone = widget.initialTone ?? PaperTone.paper;

  String _toneLabel(AppLocalizations l10n, PaperTone tone) => switch (tone) {
    PaperTone.paper => l10n.paperTonePaper,
    PaperTone.ivory => l10n.paperToneIvory,
    PaperTone.sage => l10n.paperToneSage,
    PaperTone.slate => l10n.paperToneSlate,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final width = (screenWidth - 48).clamp(240.0, 368.0).toDouble();
    return AlertDialog(
      key: const ValueKey('page-background-dialog'),
      scrollable: true,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 12),
      contentPadding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
      actionsPadding: const EdgeInsets.fromLTRB(22, 8, 22, 18),
      title: MeowoDialogHeader(
        icon: Icons.grid_on_rounded,
        title: l10n.pageBackground,
      ),
      content: SizedBox(
        width: width,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (widget.onToneChanged != null) ...[
              Text(
                l10n.paperTone,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (final tone in PaperTone.values) ...[
                    Tooltip(
                      message: _toneLabel(l10n, tone),
                      excludeFromSemantics: true,
                      child: Semantics(
                        button: true,
                        selected: _tone == tone,
                        label: _toneLabel(l10n, tone),
                        child: Material(
                          type: MaterialType.transparency,
                          child: InkWell(
                            key: ValueKey('paper-tone-${tone.name}'),
                            customBorder: const CircleBorder(),
                            onTap: () => setState(() => _tone = tone),
                            child: AnimatedContainer(
                              duration: MeowoMotion.reduce(context)
                                  ? Duration.zero
                                  : MeowoMotion.exitFast,
                              curve: Curves.easeOutCubic,
                              width: 34,
                              height: 34,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: tone.fillColor,
                                border: Border.all(
                                  color: _tone == tone
                                      ? scheme.primary
                                      : scheme.outlineVariant,
                                  width: _tone == tone ? 2.4 : 1.0,
                                ),
                              ),
                              child: _tone == tone
                                  ? Icon(
                                      Icons.check,
                                      size: 16,
                                      color: tone.isDark
                                          ? Colors.white
                                          : AppColors.ink,
                                    )
                                  : null,
                            ),
                          ),
                        ),
                      ),
                    ),
                    if (tone != PaperTone.values.last) const SizedBox(width: 10),
                  ],
                ],
              ),
              const SizedBox(height: 14),
            ],
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final background
                    in widget.isInfinite
                        ? kInfinitePageBackgrounds
                        : PageBackground.values)
                  ChoiceChip(
                    key: ValueKey('page-bg-${background.name}'),
                    visualDensity: VisualDensity.compact,
                    labelPadding: const EdgeInsets.symmetric(horizontal: 6),
                    label: Text(pageBackgroundLabel(l10n, background)),
                    selected: _background == background,
                    onSelected: (_) => setState(() => _background = background),
                  ),
              ],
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
          onPressed: () {
            widget.onToneChanged?.call(_tone);
            Navigator.of(context).pop(_background);
          },
          child: Text(l10n.apply),
        ),
      ],
    );
  }
}
