import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import 'markdown_stats.dart';

/// Collapsible 1-tap STEM LaTeX formula composer bar shared across the
/// Markdown Note Editor, Memo Detail Editor, and Flashcard Creator.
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

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final visible = mathQuickSnippets
        .where((s) => s.category == _category)
        .toList(growable: false);

    return Container(
      key: const ValueKey('math-composer-bar'),
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.fromLTRB(8, 6, 8, 6),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(MeowoRadius.md),
        border: Border.all(
          color: MeowoSurface.dividerColor(scheme),
          width: 0.8,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (final cat in MathSnippetCategory.values)
                  Padding(
                    padding: const EdgeInsets.only(right: 4),
                    child: ChoiceChip(
                      key: ValueKey('math-cat-${cat.name}'),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      label: Text(
                        _categoryLabel(l10n, cat),
                        style: const TextStyle(fontSize: 11.5),
                      ),
                      selected: _category == cat,
                      onSelected: (_) => setState(() => _category = cat),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 6),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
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
        ],
      ),
    );
  }
}
