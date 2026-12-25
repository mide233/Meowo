import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../l10n/l10n.dart';

/// Compact tappable backlink pill linking a Todo item or Memo back to its
/// origin PDF/EPUB page, Note, or Memo.
class SourceRefChip extends StatelessWidget {
  const SourceRefChip({
    super.key,
    required this.sourceRef,
    required this.onTap,
    this.compact = false,
  });

  final SourceRef sourceRef;
  final VoidCallback onTap;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final label = sourceRef.displayLabel(
      fallbackTitle: sourceRef.hasMemo ? l10n.navMemo : l10n.untitled,
      formatPage: (p) => l10n.pageShort(p),
    );
    final icon = sourceRef.hasDocument
        ? Icons.auto_stories_outlined
        : Icons.chat_bubble_outline_rounded;
    return Material(
      color: scheme.primaryContainer.withValues(alpha: 0.55),
      borderRadius: BorderRadius.circular(100),
      child: InkWell(
        key: const ValueKey('source-ref-chip'),
        borderRadius: BorderRadius.circular(100),
        onTap: () {
          unawaited(HapticFeedback.selectionClick());
          onTap();
        },
        child: Padding(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 8 : 10,
            vertical: compact ? 3 : 5,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: compact ? 12.5 : 14,
                color: scheme.primary,
              ),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 11.5 : 12.5,
                    fontWeight: FontWeight.w500,
                    color: scheme.onPrimaryContainer,
                  ),
                ),
              ),
              const SizedBox(width: 2),
              Icon(
                Icons.arrow_outward_rounded,
                size: compact ? 12 : 13.5,
                color: scheme.primary.withValues(alpha: 0.8),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
