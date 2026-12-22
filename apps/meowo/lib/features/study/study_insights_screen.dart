import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/workspace_controller.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import '../editor/reader_ui.dart';
import 'study_activity_ledger.dart';
import 'study_review_screen.dart';

/// Offline Study & Reading Insights Studio — concentric daily goal rings,
/// 12-week interactive heatmap, active book reading pace & finish ETA,
/// FSRS-5 mastery + 7-day forecast + Audio Notes summary, and 1-tap weekly
/// Markdown export.
class StudyInsightsScreen extends StatefulWidget {
  const StudyInsightsScreen({
    super.key,
    required this.workspace,
    this.clock,
  });

  final WorkspaceController workspace;
  final DateTime Function()? clock;

  @override
  State<StudyInsightsScreen> createState() => _StudyInsightsScreenState();
}

class _StudyInsightsScreenState extends State<StudyInsightsScreen> {
  late StudyInsightsSnapshot _snapshot;
  late List<List<StudyHeatmapCell>> _heatmapCols;
  StudyHeatmapCell? _selectedCell;
  bool _openingBook = false;
  bool _showAllBooks = false;

  DateTime get _now => (widget.clock ?? DateTime.now)();

  @override
  void initState() {
    super.initState();
    widget.workspace.focusTimer.addCompletedListener(_onFocusCompleted);
    _reload();
  }

  @override
  void didUpdateWidget(covariant StudyInsightsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.workspace != widget.workspace) {
      oldWidget.workspace.focusTimer.removeCompletedListener(_onFocusCompleted);
      widget.workspace.focusTimer.addCompletedListener(_onFocusCompleted);
      _reload();
    }
  }

  @override
  void dispose() {
    widget.workspace.focusTimer.removeCompletedListener(_onFocusCompleted);
    super.dispose();
  }

  void _onFocusCompleted() {
    if (!mounted) return;
    setState(_reload);
  }

  void _reload() {
    final ts = _now;
    _snapshot = computeStudyInsightsSnapshot(
      repository: widget.workspace.repository,
      documents: widget.workspace.allActiveDocuments,
      readingPositionFor: widget.workspace.readingPositionFor,
      now: ts,
    );
    _heatmapCols = _snapshot.ledger.buildHeatmapColumns(weeks: 12, now: ts);
    final prevKey = _selectedCell?.dayKey;
    StudyHeatmapCell? matched;
    StudyHeatmapCell? todayCell;
    for (final col in _heatmapCols) {
      for (final cell in col) {
        if (prevKey != null && cell.dayKey == prevKey) matched = cell;
        if (cell.isToday) todayCell = cell;
      }
    }
    _selectedCell = matched ?? todayCell;
  }

  void _selectGoal(StudyDailyGoal goal) {
    if (widget.workspace.readOnly) return;
    StudyActivityLedger.saveGoalTo(
      widget.workspace.repository,
      goal,
      readOnly: widget.workspace.readOnly,
    );
    unawaited(HapticFeedback.selectionClick());
    setState(_reload);
  }

  Future<void> _copyWeeklyReport() async {
    final l10n = context.l10n;
    final md = buildWeeklyInsightsMarkdown(_snapshot, now: _now);
    final ok = await copyTextToClipboard(md);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(ok ? l10n.insightsWeeklyReportCopied : l10n.copyFailed),
        ),
      );
  }

  Future<void> _openBook(String docId) async {
    if (_openingBook) return;
    _openingBook = true;
    final navigator = Navigator.of(context);
    try {
      await widget.workspace.openDocument(docId);
      if (mounted && widget.workspace.activeTab?.documentId == docId) {
        navigator.pop();
      }
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(describeError(context.l10n, error))),
        );
    } finally {
      _openingBook = false;
    }
  }

  Future<void> _openReview() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => StudyReviewScreen(workspace: widget.workspace),
      ),
    );
    if (mounted) setState(_reload);
  }

  bool _goalMatches(StudyDailyGoal a, StudyDailyGoal b) =>
      a.focusMinutes == b.focusMinutes &&
      a.reviewCards == b.reviewCards &&
      a.pagesRead == b.pagesRead;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final ts = _now;
    final today = _snapshot.ledger.bucketFor(ts);
    final streak = _snapshot.ledger.currentStreakDays(now: ts);
    final bestStreak = _snapshot.ledger.longestStreakDays();
    final goal = _snapshot.goal;

    return Scaffold(
      key: const ValueKey('study-insights-screen'),
      backgroundColor: MeowoSurface.pageColor(scheme),
      appBar: AppBar(
        title: Text(l10n.insightsTitle),
        backgroundColor: MeowoSurface.pageColor(scheme),
        surfaceTintColor: Colors.transparent,
        actions: [
          IconButton(
            key: const ValueKey('insights-copy-report-btn'),
            tooltip: l10n.insightsCopyWeeklyReport,
            onPressed: () => unawaited(_copyWeeklyReport()),
            icon: const Icon(Icons.ios_share_rounded),
          ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
          children: [
            _buildTodayRingsCard(
              context,
              l10n,
              scheme,
              today: today,
              goal: goal,
              streak: streak,
              bestStreak: bestStreak,
            ),
            const SizedBox(height: 14),
            _buildHeatmapCard(context, l10n, scheme),
            const SizedBox(height: 14),
            _buildBooksPaceCard(context, l10n, scheme),
            const SizedBox(height: 14),
            _buildRetentionAudioCard(context, l10n, scheme),
          ],
        ),
      ),
    );
  }

  Widget _buildTodayRingsCard(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme, {
    required StudyDayBucket today,
    required StudyDailyGoal goal,
    required int streak,
    required int bestStreak,
  }) {
    final focusColor = scheme.primary;
    const reviewColor = Color(0xFF2E7D5B);
    const pagesColor = Color(0xFF3A6EA5);

    final focusFrac = (today.focusMin / goal.focusMinutes).clamp(0.0, 1.0);
    final reviewFrac = (today.reviews / goal.reviewCards).clamp(0.0, 1.0);
    final pagesFrac = (today.pagesRead / goal.pagesRead).clamp(0.0, 1.0);
    final avgPct = ((focusFrac + reviewFrac + pagesFrac) / 3 * 100).round();

    Widget metricLine({
      required Color color,
      required String label,
      required String value,
    }) {
      return Row(
        children: [
          Container(
            width: 10,
            height: 10,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: 6),
          Text(
            value,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              fontWeight: FontWeight.w700,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ],
      );
    }

    String presetLine(StudyDailyGoal g) =>
        '${l10n.insightsFocusMinutes} ${g.focusMinutes}m · '
        '${l10n.insightsReviewsCount} ${g.reviewCards} · '
        '${l10n.insightsPagesRead} ${g.pagesRead}';

    return Container(
      key: const ValueKey('insights-rings-card'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: MeowoSurface.cardColor(scheme),
        borderRadius: BorderRadius.circular(MeowoRadius.lg),
        border: MeowoSurface.hairlineBorder(context),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 6,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.insightsTodayRings,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${l10n.insightsStreakDays(streak)} · ${l10n.insightsBestStreak(bestStreak)}',
                    key: const ValueKey('insights-streak-label'),
                    style: MeowoType.captionStyle(scheme.onSurfaceVariant),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 5,
                ),
                decoration: BoxDecoration(
                  color: scheme.primaryContainer,
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.local_fire_department_rounded,
                      size: 16,
                      color: scheme.onPrimaryContainer,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      '$streak',
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 13,
                        color: scheme.onPrimaryContainer,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final narrow =
                  constraints.maxWidth < 310 ||
                  MediaQuery.textScalerOf(context).scale(1.0) > 1.5;
              final ringWidget = Semantics(
                label:
                    '${l10n.insightsTodayRings} $avgPct%, '
                    '${l10n.insightsFocusMinutes} ${today.focusMin}/${goal.focusMinutes}, '
                    '${l10n.insightsReviewsCount} ${today.reviews}/${goal.reviewCards}, '
                    '${l10n.insightsPagesRead} ${today.pagesRead}/${goal.pagesRead}',
                excludeSemantics: true,
                child: SizedBox(
                  width: 112,
                  height: 112,
                  child: CustomPaint(
                    painter: _ConcentricRingsPainter(
                      rings: [
                        (progress: focusFrac, color: focusColor),
                        (progress: reviewFrac, color: reviewColor),
                        (progress: pagesFrac, color: pagesColor),
                      ],
                      trackColor: scheme.surfaceContainerHighest,
                    ),
                    child: Center(
                      child: Text(
                        '$avgPct%',
                        style: Theme.of(context).textTheme.titleSmall?.copyWith(
                          fontWeight: FontWeight.w800,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                ),
              );

              final legend = Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  metricLine(
                    color: focusColor,
                    label: l10n.insightsFocusMinutes,
                    value: '${today.focusMin}/${goal.focusMinutes}m',
                  ),
                  const SizedBox(height: 8),
                  metricLine(
                    color: reviewColor,
                    label: l10n.insightsReviewsCount,
                    value: '${today.reviews}/${goal.reviewCards}',
                  ),
                  const SizedBox(height: 8),
                  metricLine(
                    color: pagesColor,
                    label: l10n.insightsPagesRead,
                    value: '${today.pagesRead}/${goal.pagesRead}',
                  ),
                ],
              );

              if (narrow) {
                return Column(
                  children: [
                    ringWidget,
                    const SizedBox(height: 12),
                    legend,
                  ],
                );
              }
              return Row(
                children: [
                  ringWidget,
                  const SizedBox(width: 18),
                  Expanded(child: legend),
                ],
              );
            },
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              ListenableBuilder(
                listenable: widget.workspace.focusTimer,
                builder: (context, _) {
                  final ft = widget.workspace.focusTimer;
                  return FilledButton.tonalIcon(
                    key: const ValueKey('insights-start-focus-btn'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size(44, 44),
                    ),
                    onPressed: () {
                      ft.toggle();
                      unawaited(HapticFeedback.selectionClick());
                    },
                    icon: Icon(
                      ft.running
                          ? Icons.pause_rounded
                          : Icons.play_arrow_rounded,
                      size: 18,
                    ),
                    label: Text(
                      ft.running
                          ? '${l10n.focusTimerPause} · ${ft.formattedTime}'
                          : '${l10n.focusTimerStart} ${l10n.focusTimerTitle}',
                    ),
                  );
                },
              ),
              OutlinedButton.icon(
                key: const ValueKey('insights-open-review-btn'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size(44, 44),
                ),
                onPressed: () => unawaited(_openReview()),
                icon: const Icon(Icons.style_outlined, size: 18),
                label: Text(
                  _snapshot.diagnostics.forecast7Days.isNotEmpty &&
                          _snapshot.diagnostics.forecast7Days.first > 0
                      ? l10n.cockpitDueCards(
                          _snapshot.diagnostics.forecast7Days.first,
                        )
                      : l10n.cockpitReviewTitle,
                ),
              ),
              if (!widget.workspace.readOnly)
                PopupMenuButton<StudyDailyGoal>(
                  key: const ValueKey('insights-goal-preset-btn'),
                  tooltip: l10n.insightsDailyGoalPreset,
                  onSelected: _selectGoal,
                  itemBuilder: (_) => [
                    for (final preset in const [
                      StudyDailyGoal.light,
                      StudyDailyGoal.standard,
                      StudyDailyGoal.deep,
                    ])
                      PopupMenuItem(
                        value: preset,
                        child: Row(
                          children: [
                            Icon(
                              _goalMatches(goal, preset)
                                  ? Icons.check_rounded
                                  : Icons.radio_button_unchecked_rounded,
                              size: 18,
                              color: _goalMatches(goal, preset)
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 8),
                            Expanded(child: Text(presetLine(preset))),
                          ],
                        ),
                      ),
                  ],
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: scheme.outline.withValues(alpha: 0.6),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.tune_rounded,
                          size: 16,
                          color: scheme.primary,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          l10n.insightsDailyGoalPreset,
                          style: Theme.of(context).textTheme.labelLarge,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildHeatmapCard(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
  ) {
    final selected = _selectedCell;
    final detailLabel = selected != null
        ? '${selected.dayKey} · '
              '${l10n.insightsFocusMinutes} ${selected.bucket.focusMin}m · '
              '${l10n.insightsReviewsCount} ${selected.bucket.reviews} · '
              '${l10n.insightsPagesRead} ${selected.bucket.pagesRead} · '
              '${l10n.insightsAudioMinutes} ${selected.bucket.audioMin}m'
        : l10n.insightsHeatmapHint;

    return Container(
      key: const ValueKey('insights-heatmap-card'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: MeowoSurface.cardColor(scheme),
        borderRadius: BorderRadius.circular(MeowoRadius.lg),
        border: MeowoSurface.hairlineBorder(context),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.insightsHeatmapTitle,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              const cols = 12;
              const gap = 4.0;
              final cellSize = ((constraints.maxWidth - (cols - 1) * gap) / cols)
                  .clamp(10.0, 22.0);
              final gridW = cols * cellSize + (cols - 1) * gap;
              final gridH = 7 * cellSize + 6 * gap;

              return Center(
                child: Semantics(
                  label: '${l10n.insightsHeatmapTitle}, $detailLabel',
                  hint: l10n.insightsHeatmapHint,
                  child: GestureDetector(
                    key: const ValueKey('insights-heatmap-grid'),
                    onTapUp: (details) {
                      final dx = details.localPosition.dx;
                      final dy = details.localPosition.dy;
                      final col = (dx / (cellSize + gap)).floor();
                      final row = (dy / (cellSize + gap)).floor();
                      if (col >= 0 &&
                          col < _heatmapCols.length &&
                          row >= 0 &&
                          row < 7) {
                        final tapped = _heatmapCols[col][row];
                        if (!tapped.isFuture) {
                          unawaited(HapticFeedback.selectionClick());
                          setState(() => _selectedCell = tapped);
                        }
                      }
                    },
                    child: SizedBox(
                      width: gridW,
                      height: gridH,
                      child: CustomPaint(
                        painter: _HeatmapPainter(
                          columns: _heatmapCols,
                          selectedDayKey: selected?.dayKey,
                          cellSize: cellSize,
                          gap: gap,
                          emptyColor: scheme.surfaceContainerHighest,
                          accent: scheme.primary,
                          selectionBorder: scheme.onSurface,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 10),
          Text(
            detailLabel,
            key: const ValueKey('insights-heatmap-detail'),
            style: MeowoType.captionStyle(scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _buildBooksPaceCard(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
  ) {
    final books = _snapshot.books;
    final visibleCount = _showAllBooks ? books.length : math.min(5, books.length);

    return Container(
      key: const ValueKey('insights-books-card'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: MeowoSurface.cardColor(scheme),
        borderRadius: BorderRadius.circular(MeowoRadius.lg),
        border: MeowoSurface.hairlineBorder(context),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.insightsActiveBooks,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          if (books.isEmpty)
            Text(
              l10n.insightsNoBooks,
              style: MeowoType.captionStyle(scheme.onSurfaceVariant),
            )
          else ...[
            for (var i = 0; i < visibleCount; i++) ...[
              if (i > 0) const SizedBox(height: 10),
              _buildBookProgressRow(context, l10n, scheme, books[i]),
            ],
            if (books.length > 5 && !_showAllBooks) ...[
              const SizedBox(height: 6),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  onPressed: () => setState(() => _showAllBooks = true),
                  child: Text('+${books.length - 5}'),
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildBookProgressRow(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
    StudyBookProgress item,
  ) {
    final title = item.document.title.trim().isEmpty
        ? l10n.untitled
        : item.document.title.trim();
    final pct = (item.fraction * 100).round();

    return InkWell(
      key: ValueKey('insights-book-${item.document.id}'),
      borderRadius: BorderRadius.circular(MeowoRadius.md),
      onTap: () => unawaited(_openBook(item.document.id)),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelLarge?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '$pct%',
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: scheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 5),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: item.fraction,
                minHeight: 6,
                backgroundColor: scheme.surfaceContainerHighest,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              '${item.currentPage}/${item.totalPages} · '
              '${l10n.insightsPagesLeft(item.remainingPages, item.estimatedMinutesRemaining)}',
              style: MeowoType.captionStyle(scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildRetentionAudioCard(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
  ) {
    final diag = _snapshot.diagnostics;
    final total = diag.totalCount;
    final mastered = diag.masteredCount;
    final learning = diag.learningCount;
    final fresh = diag.newOrLapsedCount;
    final maxForecast = diag.maxForecastBucket;

    Widget tierDot(Color color, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(label, style: MeowoType.captionStyle(scheme.onSurfaceVariant)),
      ],
    );

    return Container(
      key: const ValueKey('insights-retention-card'),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: MeowoSurface.cardColor(scheme),
        borderRadius: BorderRadius.circular(MeowoRadius.lg),
        border: MeowoSurface.hairlineBorder(context),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            l10n.insightsKnowledgeAudio,
            style: Theme.of(
              context,
            ).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 10),
          if (total > 0) ...[
            ClipRRect(
              borderRadius: BorderRadius.circular(5),
              child: SizedBox(
                height: 10,
                child: Row(
                  children: [
                    if (mastered > 0)
                      Expanded(
                        flex: mastered,
                        child: Container(color: const Color(0xFF2E7D5B)),
                      ),
                    if (learning > 0)
                      Expanded(
                        flex: learning,
                        child: Container(color: scheme.primary),
                      ),
                    if (fresh > 0)
                      Expanded(
                        flex: fresh,
                        child: Container(color: scheme.surfaceContainerHighest),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                tierDot(const Color(0xFF2E7D5B), l10n.studyMasteredLabel(mastered)),
                tierDot(scheme.primary, l10n.studyLearningLabel(learning)),
                tierDot(
                  scheme.surfaceContainerHighest,
                  l10n.studyNewLabel(fresh),
                ),
              ],
            ),
            if (maxForecast > 0) ...[
              const SizedBox(height: 12),
              Text(
                l10n.studyForecast7d,
                style: MeowoType.captionStyle(
                  scheme.onSurfaceVariant,
                  weight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              SizedBox(
                height: 36,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (var i = 0; i < diag.forecast7Days.length; i++)
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: Tooltip(
                            message: '+${i}d: ${diag.forecast7Days[i]}',
                            child: Container(
                              height: math.max(
                                4.0,
                                (diag.forecast7Days[i] / maxForecast) * 32.0,
                              ),
                              decoration: BoxDecoration(
                                color: i == 0
                                    ? scheme.primary
                                    : scheme.primary.withValues(alpha: 0.45),
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 12),
          ],
          Row(
            children: [
              Icon(Icons.mic_none_rounded, size: 18, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.insightsAudioSummary(
                    _snapshot.totalAudioSessions,
                    _snapshot.totalAudioMinutes,
                  ),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ConcentricRingsPainter extends CustomPainter {
  const _ConcentricRingsPainter({
    required this.rings,
    required this.trackColor,
  });

  final List<({double progress, Color color})> rings;
  final Color trackColor;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    const strokeWidth = 9.0;
    const gap = 3.5;
    var radius = math.min(size.width, size.height) / 2 - strokeWidth / 2;

    for (final ring in rings) {
      if (radius <= 6) break;
      final trackPaint = Paint()
        ..color = trackColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth;
      canvas.drawCircle(center, radius, trackPaint);

      final sweep = (ring.progress.clamp(0.0, 1.0)) * math.pi * 2;
      if (sweep > 0.01) {
        final arcPaint = Paint()
          ..color = ring.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..strokeCap = StrokeCap.round;
        canvas.drawArc(
          Rect.fromCircle(center: center, radius: radius),
          -math.pi / 2,
          sweep,
          false,
          arcPaint,
        );
      }
      radius -= strokeWidth + gap;
    }
  }

  @override
  bool shouldRepaint(covariant _ConcentricRingsPainter oldDelegate) {
    if (trackColor != oldDelegate.trackColor ||
        rings.length != oldDelegate.rings.length) {
      return true;
    }
    for (var i = 0; i < rings.length; i++) {
      if (rings[i].progress != oldDelegate.rings[i].progress ||
          rings[i].color != oldDelegate.rings[i].color) {
        return true;
      }
    }
    return false;
  }
}

class _HeatmapPainter extends CustomPainter {
  const _HeatmapPainter({
    required this.columns,
    required this.selectedDayKey,
    required this.cellSize,
    required this.gap,
    required this.emptyColor,
    required this.accent,
    required this.selectionBorder,
  });

  final List<List<StudyHeatmapCell>> columns;
  final String? selectedDayKey;
  final double cellSize;
  final double gap;
  final Color emptyColor;
  final Color accent;
  final Color selectionBorder;

  Color _colorForLevel(int level) {
    return switch (level) {
      1 => accent.withValues(alpha: 0.28),
      2 => accent.withValues(alpha: 0.50),
      3 => accent.withValues(alpha: 0.76),
      4 => accent,
      _ => emptyColor,
    };
  }

  @override
  void paint(Canvas canvas, Size size) {
    final r = Radius.circular((cellSize * 0.24).clamp(2.0, 5.0));
    for (var c = 0; c < columns.length; c++) {
      final col = columns[c];
      for (var row = 0; row < col.length; row++) {
        final cell = col[row];
        if (cell.isFuture) continue;
        final rect = Rect.fromLTWH(
          c * (cellSize + gap),
          row * (cellSize + gap),
          cellSize,
          cellSize,
        );
        final rrect = RRect.fromRectAndRadius(rect, r);
        canvas.drawRRect(rrect, Paint()..color = _colorForLevel(cell.level));
        if (cell.dayKey == selectedDayKey) {
          canvas.drawRRect(
            rrect,
            Paint()
              ..color = selectionBorder
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.6,
          );
        }
      }
    }
  }

  @override
  bool shouldRepaint(covariant _HeatmapPainter oldDelegate) =>
      columns != oldDelegate.columns ||
      selectedDayKey != oldDelegate.selectedDayKey ||
      cellSize != oldDelegate.cellSize ||
      emptyColor != oldDelegate.emptyColor ||
      accent != oldDelegate.accent ||
      selectionBorder != oldDelegate.selectionBorder;
}
