import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import 'markdown_stats.dart';

/// Collapsible 1-tap STEM LaTeX formula composer bar shared across the
/// Markdown Note Editor and Memo Detail Editor.
class MathComposerBar extends StatefulWidget {
  const MathComposerBar({
    super.key,
    required this.controller,
    this.onInserted,
  });

  final TextEditingController controller;
  final VoidCallback? onInserted;

  @override
  State<MathComposerBar> createState() => _MathComposerBarState();
}

class _MathComposerBarState extends State<MathComposerBar> {
  MathSnippetCategory _category = MathSnippetCategory.common;

  String _categoryLabel(AppLocalizations l10n, MathSnippetCategory cat) =>
      switch (cat) {
        MathSnippetCategory.common => l10n.mathCatCommon,
        MathSnippetCategory.calculus => l10n.mathCatCalculus,
        MathSnippetCategory.algebra => l10n.mathCatAlgebra,
        MathSnippetCategory.greek => l10n.mathCatGreek,
        MathSnippetCategory.relations => l10n.mathCatRelations,
      };

  Widget _fadedHorizontalRow(Color bg, Widget scrollView) {
    return Stack(
      children: [
        scrollView,
        PositionedDirectional(
          end: 0,
          top: 0,
          bottom: 0,
          width: 18,
          child: IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: AlignmentDirectional.centerStart,
                  end: AlignmentDirectional.centerEnd,
                  colors: [bg.withValues(alpha: 0), bg],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final barBg = scheme.surfaceContainerHigh;
    final visible = mathQuickSnippets
        .where((s) => s.category == _category)
        .toList(growable: false);

    return Container(
      key: const ValueKey('math-composer-bar'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      decoration: BoxDecoration(
        color: barBg,
        borderRadius: BorderRadius.circular(MeowoRadius.md),
        border: MeowoSurface.hairlineBorder(context),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _fadedHorizontalRow(
            barBg,
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsetsDirectional.only(end: 14),
              child: Row(
                children: [
                  for (final cat in MathSnippetCategory.values)
                    Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: ChoiceChip(
                        key: ValueKey('math-cat-${cat.name}'),
                        showCheckmark: false,
                        side: BorderSide.none,
                        backgroundColor: MeowoSurface.cardColor(scheme),
                        selectedColor: scheme.primaryContainer,
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        label: Text(
                          _categoryLabel(l10n, cat),
                          style: TextStyle(
                            fontSize: 11.5,
                            color: _category == cat
                                ? scheme.onPrimaryContainer
                                : scheme.onSurfaceVariant,
                            fontWeight: _category == cat
                                ? FontWeight.w600
                                : FontWeight.w500,
                          ),
                        ),
                        selected: _category == cat,
                        onSelected: (_) => setState(() => _category = cat),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          _fadedHorizontalRow(
            barBg,
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsetsDirectional.only(end: 14),
              child: Row(
                children: [
                  for (final snippet in visible)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: ActionChip(
                        key: ValueKey('math-snippet-${snippet.id}'),
                        visualDensity: VisualDensity.compact,
                        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        backgroundColor: MeowoSurface.cardColor(scheme),
                        label: Text(
                          snippet.label,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w600,
                            color: scheme.primary,
                          ),
                        ),
                        onPressed: () {
                          widget.controller.value = insertMathSnippet(
                            widget.controller.value,
                            snippet,
                          );
                          widget.onInserted?.call();
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
