import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';

/// Compact "Today's Study Cockpit" strip mounted at the top of My Day in
/// [TodoScreen], unifying FSRS-5 due flashcards, harvested Note/Memo `- [ ]`
/// tasks, and Continue Reading progress into one 1-tap glanceable command strip.
class TodayStudyCockpit extends StatelessWidget {
  const TodayStudyCockpit({
    super.key,
    required this.dueFlashcards,
    required this.streakDays,
    required this.openEmbeddedTasks,
    this.recentBook,
    this.recentBookProgress,
    required this.onOpenReview,
    required this.onOpenEmbeddedTasks,
    this.onOpenRecentBook,
    this.onOpenDigest,
    this.onOpenInsights,
  });

  final int dueFlashcards;
  final int streakDays;
  final int openEmbeddedTasks;
  final DocumentSummary? recentBook;
  final double? recentBookProgress;
  final VoidCallback onOpenReview;
  final VoidCallback onOpenEmbeddedTasks;
  final VoidCallback? onOpenRecentBook;
  final VoidCallback? onOpenDigest;
  final VoidCallback? onOpenInsights;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final textScale = MediaQuery.textScalerOf(context).scale(1.0).clamp(1.0, 1.38);
    final cardWidth = (172.0 * textScale).roundToDouble();

    Widget cockpitCard({
      required Key key,
      required IconData icon,
      required Color accent,
      required String title,
      required String subtitle,
      String? badge,
      required VoidCallback onTap,
    }) {
      final semanticText = badge != null
          ? '$title, $subtitle, $badge'
          : '$title, $subtitle';
      return Semantics(
        button: true,
        excludeSemantics: true,
        label: semanticText,
        child: Material(
          key: key,
          color: MeowoSurface.cardColor(scheme),
          borderRadius: BorderRadius.circular(MeowoRadius.md),
          child: InkWell(
            borderRadius: BorderRadius.circular(MeowoRadius.md),
            onTap: onTap,
            child: Container(
              width: cardWidth,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(MeowoRadius.md),
                border: MeowoSurface.hairlineBorder(context),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(icon, size: 15, color: accent),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: MeowoType.captionStyle(
                            scheme.onSurfaceVariant,
                            weight: FontWeight.w600,
                          ),
                        ),
                      ),
                      if (badge != null) ...[
                        const SizedBox(width: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            badge,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: accent,
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: MeowoType.labelStyle(
                      scheme.onSurface,
                      weight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }

    final pct = recentBookProgress != null
        ? '${(recentBookProgress!.clamp(0.0, 1.0) * 100).round()}%'
        : null;

    return Padding(
      key: const ValueKey('today-study-cockpit'),
      padding: const EdgeInsets.only(bottom: 12),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            cockpitCard(
              key: const ValueKey('study-cockpit-review'),
              icon: Icons.style_outlined,
              accent: scheme.primary,
              title: l10n.cockpitReviewTitle,
              subtitle: dueFlashcards > 0
                  ? l10n.cockpitDueCards(dueFlashcards)
                  : l10n.cockpitAllCaughtUp,
              badge: streakDays > 0 ? '${streakDays}d' : null,
              onTap: onOpenReview,
            ),
            const SizedBox(width: 8),
            cockpitCard(
              key: const ValueKey('study-cockpit-embedded'),
              icon: Icons.checklist_rtl_rounded,
              accent: const Color(0xFF2E7D5B),
              title: l10n.cockpitNoteTasksTitle,
              subtitle: openEmbeddedTasks > 0
                  ? l10n.cockpitOpenCount(openEmbeddedTasks)
                  : l10n.cockpitAllCaughtUp,
              onTap: onOpenEmbeddedTasks,
            ),
            if (onOpenDigest != null) ...[
              const SizedBox(width: 8),
              cockpitCard(
                key: const ValueKey('study-cockpit-digest'),
                icon: Icons.auto_awesome_outlined,
                accent: const Color(0xFF9353D3),
                title: l10n.digestCockpitTitle,
                subtitle: l10n.digestCockpitSubtitle,
                onTap: onOpenDigest!,
              ),
            ],
            if (onOpenInsights != null) ...[
              const SizedBox(width: 8),
              cockpitCard(
                key: const ValueKey('study-cockpit-insights'),
                icon: Icons.insights_rounded,
                accent: const Color(0xFFD97706),
                title: l10n.insightsCockpitTitle,
                subtitle: l10n.insightsCockpitSubtitle,
                badge: streakDays > 0 ? '${streakDays}d' : null,
                onTap: onOpenInsights!,
              ),
            ],
            if (recentBook != null && onOpenRecentBook != null) ...[
              const SizedBox(width: 8),
              cockpitCard(
                key: const ValueKey('study-cockpit-continue-reading'),
                icon: Icons.menu_book_outlined,
                accent: const Color(0xFF3A6EA5),
                title: l10n.cockpitContinueReading,
                subtitle: recentBook!.title.trim().isEmpty
                    ? l10n.untitled
                    : recentBook!.title.trim(),
                badge: pct,
                onTap: onOpenRecentBook!,
              ),
            ],
          ],
        ),
      ),
    );
  }
}
