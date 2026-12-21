import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/workspace_controller.dart';
import '../../core/models.dart';
import '../../data/repository.dart';
import 'image_occlusion_card.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../ui/motion.dart';
import '../../ui/rich_markdown_view.dart';
import '../../ui/source_ref_chip.dart';
import '../../ui/surfaces.dart';
import '../../ui/text_limits.dart';
import '../../ui/tokens.dart';
import '../editor/math_composer_bar.dart';
import '../editor/wiki_link_helper.dart';
import 'flashcard_io.dart';
import 'focus_timer.dart';
import 'knowledge_graph_screen.dart';

/// Opens a crisp dialog to create a new SM-2 spaced-repetition flashcard,
/// optionally linked to a book page or memo via [sourceRef].
Future<FlashcardModel?> showCreateFlashcardDialog(
  BuildContext context, {
  required WorkspaceController workspace,
  String initialFront = '',
  String initialBack = '',
  String initialDeck = '',
  SourceRef? sourceRef,
}) {
  return showMeowoDialog<FlashcardModel>(
    context: context,
    builder: (ctx) => _CreateFlashcardDialog(
      workspace: workspace,
      initialFront: initialFront,
      initialBack: initialBack,
      initialDeck: initialDeck,
      sourceRef: sourceRef,
    ),
  );
}

class _CreateFlashcardDialog extends StatefulWidget {
  const _CreateFlashcardDialog({
    required this.workspace,
    required this.initialFront,
    required this.initialBack,
    required this.initialDeck,
    this.sourceRef,
  });

  final WorkspaceController workspace;
  final String initialFront;
  final String initialBack;
  final String initialDeck;
  final SourceRef? sourceRef;

  @override
  State<_CreateFlashcardDialog> createState() => _CreateFlashcardDialogState();
}

class _CreateFlashcardDialogState extends State<_CreateFlashcardDialog> {
  late final TextEditingController _front = TextEditingController(
    text: widget.initialFront,
  );
  late final TextEditingController _back = TextEditingController(
    text: widget.initialBack,
  );
  late final TextEditingController _deck = TextEditingController(
    text: widget.initialDeck,
  );
  final FocusNode _frontFocus = FocusNode();
  final FocusNode _backFocus = FocusNode();
  late TextEditingController _activeMathTarget =
      widget.initialFront.isEmpty ? _front : _back;
  bool _showMathBar = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _frontFocus.addListener(_onFrontFocus);
    _backFocus.addListener(_onBackFocus);
  }

  void _onFrontFocus() {
    if (_frontFocus.hasFocus && _activeMathTarget != _front && mounted) {
      setState(() => _activeMathTarget = _front);
    }
  }

  void _onBackFocus() {
    if (_backFocus.hasFocus && _activeMathTarget != _back && mounted) {
      setState(() => _activeMathTarget = _back);
    }
  }

  @override
  void dispose() {
    _frontFocus.removeListener(_onFrontFocus);
    _backFocus.removeListener(_onBackFocus);
    _frontFocus.dispose();
    _backFocus.dispose();
    _front.dispose();
    _back.dispose();
    _deck.dispose();
    super.dispose();
  }

  void _save() {
    final front = _front.text.trim();
    final back = _back.text.trim();
    if (front.isEmpty || back.isEmpty) {
      setState(() => _error = context.l10n.errorGeneric);
      return;
    }
    try {
      final created = widget.workspace.repository.createFlashcard(
        frontMarkdown: front,
        backMarkdown: back,
        deck: _deck.text.trim(),
        sourceRef: widget.sourceRef,
      );
      Navigator.of(context).pop(created);
    } catch (e) {
      setState(() => _error = describeError(context.l10n, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.studyNewCard),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              key: const ValueKey('flashcard-front-input'),
              controller: _front,
              focusNode: _frontFocus,
              autofocus: widget.initialFront.isEmpty,
              onTap: () {
                if (_activeMathTarget != _front) {
                  setState(() => _activeMathTarget = _front);
                }
              },
              minLines: 2,
              maxLines: 5,
              inputFormatters: const [Utf8ByteLimitTextInputFormatter(32768)],
              decoration: InputDecoration(
                labelText: l10n.studyCardFront,
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('flashcard-back-input'),
              controller: _back,
              focusNode: _backFocus,
              autofocus: widget.initialFront.isNotEmpty && widget.initialBack.isEmpty,
              onTap: () {
                if (_activeMathTarget != _back) {
                  setState(() => _activeMathTarget = _back);
                }
              },
              minLines: 2,
              maxLines: 6,
              inputFormatters: const [Utf8ByteLimitTextInputFormatter(65536)],
              decoration: InputDecoration(
                labelText: l10n.studyCardBack,
                alignLabelWithHint: true,
              ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: FilterChip(
                key: const ValueKey('flashcard-math-toggle'),
                visualDensity: VisualDensity.compact,
                showCheckmark: false,
                selected: _showMathBar,
                label: Text('∑ ${l10n.mathComposerToggle}'),
                onSelected: (v) => setState(() => _showMathBar = v),
              ),
            ),
            if (_showMathBar) ...[
              const SizedBox(height: 6),
              MathComposerBar(controller: _activeMathTarget),
            ],
            const SizedBox(height: 12),
            TextField(
              key: const ValueKey('flashcard-deck-input'),
              controller: _deck,
              inputFormatters: const [Utf8ByteLimitTextInputFormatter(64)],
              decoration: InputDecoration(
                labelText: l10n.studyCardDeck,
              ),
            ),
            if (widget.sourceRef != null) ...[
              const SizedBox(height: 10),
              Align(
                alignment: Alignment.centerLeft,
                child: SourceRefChip(sourceRef: widget.sourceRef!, onTap: () {}),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: 8),
              Text(
                _error!,
                style: TextStyle(color: scheme.error, fontSize: 12),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('flashcard-save-btn'),
          onPressed: _save,
          child: Text(l10n.save),
        ),
      ],
    );
  }
}

/// Offline SM-2 Spaced-Repetition Study Hub & 12-Week Study Activity Heatmap.
///
/// Renders native 2D LaTeX formulas on both card faces via [MeowoRichMarkdownView]
/// and jumps straight back to any linked PDF/EPUB page via [SourceRefChip].
class StudyReviewScreen extends StatefulWidget {
  const StudyReviewScreen({
    super.key,
    required this.workspace,
    this.initialDeck,
  });

  final WorkspaceController workspace;
  final String? initialDeck;

  @override
  State<StudyReviewScreen> createState() => _StudyReviewScreenState();
}

class _StudyReviewScreenState extends State<StudyReviewScreen> {
  late String? _selectedDeck = widget.initialDeck;
  bool _showAnswer = false;
  int _readOnlyIndex = 0;
  late FlashcardListResult _list;
  late StudyHeatmapModel _heatmap;

  bool get _readOnly => widget.workspace.readOnly;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  void _reload() {
    final repo = widget.workspace.repository;
    _list = repo.listFlashcards(deck: _selectedDeck, dueOnly: true);
    if (_selectedDeck != null &&
        !_list.decks.any((d) => d.deck == _selectedDeck)) {
      _selectedDeck = null;
      _list = repo.listFlashcards(dueOnly: true);
    }
    if (_list.flashcards.isEmpty) {
      _readOnlyIndex = 0;
    } else if (_readOnlyIndex >= _list.flashcards.length) {
      _readOnlyIndex = 0;
    }
    _heatmap = repo.getStudyHeatmap(days: 84);
  }

  void _selectDeck(String? deck) {
    setState(() {
      _selectedDeck = deck;
      _showAnswer = false;
      _readOnlyIndex = 0;
      _reload();
    });
  }

  Future<void> _addCard() async {
    if (_readOnly) return;
    final created = await showCreateFlashcardDialog(
      context,
      workspace: widget.workspace,
      initialDeck: _selectedDeck ?? '',
    );
    if (created == null || !mounted) return;
    unawaited(HapticFeedback.lightImpact());
    setState(() {
      _showAnswer = false;
      _reload();
    });
  }

  void _rate(FlashcardModel card, int rating) {
    if (_readOnly) return;
    try {
      widget.workspace.repository.reviewFlashcard(card.id, rating);
      unawaited(HapticFeedback.selectionClick());
      setState(() {
        _showAnswer = false;
        _reload();
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(describeError(context.l10n, e))));
    }
  }

  Future<void> _deleteCard(FlashcardModel card) async {
    if (_readOnly) return;
    try {
      widget.workspace.repository.deleteFlashcard(card.id);
      unawaited(HapticFeedback.mediumImpact());
      setState(() {
        _showAnswer = false;
        _reload();
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(describeError(context.l10n, e))));
    }
  }

  Future<void> _exportDeckTsv() async {
    try {
      final batch = widget.workspace.repository.listFlashcards(
        deck: _selectedDeck,
        dueOnly: false,
        limit: 5000,
      );
      final tsv = exportFlashcardsToTsv(batch.flashcards);
      if (tsv.isEmpty) {
        if (!mounted) return;
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(SnackBar(content: Text(context.l10n.studyNoCardsYet)));
        return;
      }
      await Clipboard.setData(ClipboardData(text: tsv));
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(context.l10n.copied)));
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(describeError(context.l10n, e))));
    }
  }

  Future<void> _importDeckTsv() async {
    if (_readOnly) return;
    final l10n = context.l10n;
    final raw = await showMeowoDialog<String>(
      context: context,
      builder: (_) => const _ImportTsvDialog(),
    );
    if (raw == null || !mounted) return;
    final drafts = parseFlashcardsFromTsv(raw);
    if (drafts.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(l10n.studyImportedCount(0))));
      return;
    }
    var count = 0;
    Object? lastError;
    for (final d in drafts) {
      try {
        widget.workspace.repository.createFlashcard(
          frontMarkdown: d.front,
          backMarkdown: d.back,
          deck: d.deck.isNotEmpty ? d.deck : (_selectedDeck ?? ''),
        );
        count++;
      } catch (e) {
        lastError = e;
      }
    }
    if (!mounted) return;
    setState(() {
      _showAnswer = false;
      _reload();
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            count == 0 && lastError != null
                ? describeError(l10n, lastError)
                : l10n.studyImportedCount(count),
          ),
        ),
      );
  }

  Future<void> _openSource(SourceRef ref) async {
    final ok = await widget.workspace.openSourceRef(ref);
    if (!mounted) return;
    if (ok) {
      Navigator.of(context).pop();
    } else {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text(context.l10n.sourceLinkOpenFailed)),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final dueCards = _list.flashcards;
    final currentCard = dueCards.isNotEmpty
        ? dueCards[_readOnly ? (_readOnlyIndex % dueCards.length) : 0]
        : null;
    final compactHeader = MediaQuery.sizeOf(context).width < 420 ||
        MediaQuery.textScalerOf(context).scale(14) > 18;

    return Scaffold(
      backgroundColor: MeowoSurface.pageColor(scheme),
      appBar: AppBar(
        backgroundColor: MeowoSurface.chromeColor(scheme),
        surfaceTintColor: Colors.transparent,
        title: Text(
          l10n.studyHubTitle,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          FocusTimerPill(timer: widget.workspace.focusTimer),
          if (!compactHeader)
            IconButton(
              key: const ValueKey('study-graph-btn'),
              tooltip: l10n.knowledgeGraphTitle,
              onPressed: () {
                Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        KnowledgeGraphScreen(workspace: widget.workspace),
                  ),
                );
              },
              icon: const Icon(Icons.hub_outlined, size: 20),
            ),
          PopupMenuButton<String>(
            key: const ValueKey('study-io-menu'),
            tooltip: l10n.more,
            onSelected: (val) {
              if (val == 'graph') {
                Navigator.of(context).push<void>(
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        KnowledgeGraphScreen(workspace: widget.workspace),
                  ),
                );
              }
              if (val == 'exportTsv') unawaited(_exportDeckTsv());
              if (val == 'importTsv') unawaited(_importDeckTsv());
            },
            itemBuilder: (context) => [
              if (compactHeader)
                PopupMenuItem(
                  value: 'graph',
                  child: Text(l10n.knowledgeGraphTitle),
                ),
              PopupMenuItem(
                value: 'exportTsv',
                enabled: _list.totalCount > 0,
                child: Text(l10n.studyExportTsv),
              ),
              if (!_readOnly)
                PopupMenuItem(
                  value: 'importTsv',
                  child: Text(l10n.studyImportTsv),
                ),
            ],
          ),
          if (!_readOnly)
            Padding(
              padding: const EdgeInsets.only(right: 10),
              child: compactHeader
                  ? IconButton.filledTonal(
                      key: const ValueKey('study-new-card-btn'),
                      tooltip: l10n.studyNewCard,
                      onPressed: _addCard,
                      icon: const Icon(Icons.add_rounded, size: 20),
                    )
                  : FilledButton.tonalIcon(
                      key: const ValueKey('study-new-card-btn'),
                      onPressed: _addCard,
                      icon: const Icon(Icons.add_rounded, size: 18),
                      label: Text(l10n.studyNewCard),
                    ),
            ),
        ],
      ),
      bottomNavigationBar: currentCard == null
          ? null
          : _StudyReviewActionBar(
              card: currentCard,
              showAnswer: _showAnswer,
              readOnly: _readOnly,
              onReveal: () => setState(() => _showAnswer = true),
              onRate: (rating) => _rate(currentCard, rating),
              onReadOnlyNext: dueCards.length > 1
                  ? () => setState(() {
                      _showAnswer = false;
                      _readOnlyIndex = (_readOnlyIndex + 1) % dueCards.length;
                    })
                  : null,
            ),
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final maxW = math.min(constraints.maxWidth, 720.0);
            return Align(
              alignment: Alignment.topCenter,
              child: SizedBox(
                width: maxW,
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
                  children: [
                    _StudyHeatmapCard(heatmap: _heatmap),
                    const SizedBox(height: 14),
                    if (_list.decks.isNotEmpty) ...[
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: FilterChip(
                                key: const ValueKey('study-deck-all'),
                                label: Text(
                                  '${l10n.studyAllDecks} (${_list.dueCount})',
                                ),
                                selected: _selectedDeck == null,
                                onSelected: (_) => _selectDeck(null),
                              ),
                            ),
                            for (final d in _list.decks)
                              Padding(
                                padding: const EdgeInsets.only(right: 8),
                                child: FilterChip(
                                  label: Text('${d.deck} (${d.due})'),
                                  selected: _selectedDeck == d.deck,
                                  onSelected: (_) => _selectDeck(
                                    _selectedDeck == d.deck ? null : d.deck,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                    ],
                    if (currentCard != null) ...[
                      _FlashcardReviewCard(
                        key: ValueKey('study-card-${currentCard.id}'),
                        card: currentCard,
                        repository: widget.workspace.repository,
                        showAnswer: _showAnswer,
                        readOnly: _readOnly,
                        remainingDue: dueCards.length,
                        onReveal: () => setState(() => _showAnswer = true),
                        onDelete: () => _deleteCard(currentCard),
                        onOpenSource: _openSource,
                        onWikiLinkTap: (target) => unawaited(
                          openOrCreateWikiLink(
                            context,
                            widget.workspace,
                            target,
                          ),
                        ),
                      ),
                    ] else ...[
                      Container(
                        key: const ValueKey('study-empty-state'),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 36,
                        ),
                        decoration: BoxDecoration(
                          color: MeowoSurface.cardColor(scheme),
                          borderRadius: BorderRadius.circular(MeowoRadius.lg),
                          border: MeowoSurface.hairlineBorder(context),
                        ),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              _list.totalCount > 0
                                  ? Icons.check_circle_outline_rounded
                                  : Icons.style_outlined,
                              size: 44,
                              color: scheme.primary,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              _list.totalCount > 0
                                  ? l10n.studyAllCaughtUp
                                  : l10n.studyHubTitle,
                              style: Theme.of(context).textTheme.titleMedium
                                  ?.copyWith(fontWeight: FontWeight.w600),
                              textAlign: TextAlign.center,
                            ),
                            if (_list.totalCount == 0) ...[
                              const SizedBox(height: 6),
                              Text(
                                l10n.studyNoCardsYet,
                                style: Theme.of(context).textTheme.bodyMedium
                                    ?.copyWith(color: scheme.onSurfaceVariant),
                                textAlign: TextAlign.center,
                              ),
                            ],
                            if (!_readOnly) ...[
                              const SizedBox(height: 16),
                              FilledButton.icon(
                                onPressed: _addCard,
                                icon: const Icon(Icons.add_rounded, size: 18),
                                label: Text(l10n.studyNewCard),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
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

class _StudyHeatmapCard extends StatelessWidget {
  const _StudyHeatmapCard({required this.heatmap});

  final StudyHeatmapModel heatmap;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return Container(
      key: const ValueKey('study-heatmap-card'),
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
      decoration: BoxDecoration(
        color: MeowoSurface.cardColor(scheme),
        borderRadius: BorderRadius.circular(MeowoRadius.md),
        border: MeowoSurface.hairlineBorder(context),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 6,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.local_fire_department_rounded,
                    size: 18,
                    color: scheme.primary,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    l10n.studyActivityHeatmap,
                    style: Theme.of(context).textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 4,
                children: [
                  _StatBadge(
                    label: l10n.studyStreakLabel(heatmap.streakDays),
                    highlight: heatmap.streakDays > 0,
                  ),
                  _StatBadge(
                    label: l10n.studyTotalReviews(heatmap.totalReviews),
                  ),
                  _StatBadge(
                    label: l10n.studyDueCount(heatmap.dueFlashcards),
                    highlight: heatmap.dueFlashcards > 0,
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 118,
            child: CustomPaint(
              key: const ValueKey('study-heatmap-grid'),
              painter: _HeatmapGridPainter(
                days: heatmap.days,
                emptyColor: scheme.surfaceContainerHighest,
                accentColor: scheme.primary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StatBadge extends StatelessWidget {
  const _StatBadge({required this.label, this.highlight = false});

  final String label;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: highlight
            ? scheme.primaryContainer
            : scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(MeowoRadius.pill),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: highlight ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _HeatmapGridPainter extends CustomPainter {
  const _HeatmapGridPainter({
    required this.days,
    required this.emptyColor,
    required this.accentColor,
  });

  final List<StudyDayActivity> days;
  final Color emptyColor;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    if (days.isEmpty) return;
    const rows = 7;
    final cols = (days.length / rows).ceil();
    const gap = 3.5;
    final cellW = math.min(
      22.0,
      (size.width - gap * (cols - 1)) / math.max(1, cols),
    );
    final cellH = math.min(
      cellW,
      (size.height - gap * (rows - 1)) / rows,
    );
    final cell = math.max(4.0, math.min(cellW, cellH));
    final totalW = cols * cell + (cols - 1) * gap;
    final startX = math.max(0.0, (size.width - totalW) * 0.5);
    final startY = math.max(0.0, (size.height - (rows * cell + (rows - 1) * gap)) * 0.5);
    final radius = Radius.circular(cell * 0.25);

    for (var i = 0; i < days.length; i++) {
      final col = i ~/ rows;
      final row = i % rows;
      final count = days[i].count;
      final Color fill;
      if (count <= 0) {
        fill = emptyColor;
      } else if (count == 1) {
        fill = accentColor.withValues(alpha: 0.30);
      } else if (count <= 3) {
        fill = accentColor.withValues(alpha: 0.55);
      } else if (count <= 6) {
        fill = accentColor.withValues(alpha: 0.80);
      } else {
        fill = accentColor;
      }
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(
          startX + col * (cell + gap),
          startY + row * (cell + gap),
          cell,
          cell,
        ),
        radius,
      );
      canvas.drawRRect(rect, Paint()..color = fill);
    }
  }

  @override
  bool shouldRepaint(covariant _HeatmapGridPainter oldDelegate) =>
      oldDelegate.days != days ||
      oldDelegate.emptyColor != emptyColor ||
      oldDelegate.accentColor != accentColor;
}

class _StudyReviewActionBar extends StatelessWidget {
  const _StudyReviewActionBar({
    required this.card,
    required this.showAnswer,
    required this.readOnly,
    required this.onReveal,
    required this.onRate,
    this.onReadOnlyNext,
  });

  final FlashcardModel card;
  final bool showAnswer;
  final bool readOnly;
  final VoidCallback onReveal;
  final ValueChanged<int> onRate;
  final VoidCallback? onReadOnlyNext;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final reduced = MeowoMotion.reduce(context);

    Widget rateBtn(int rating, String label, Color bg, Color fg) {
      return Expanded(
        child: FilledButton(
          key: ValueKey('study-rate-$rating'),
          style: FilledButton.styleFrom(
            backgroundColor: bg,
            foregroundColor: fg,
            minimumSize: const Size(0, 48),
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(MeowoRadius.sm),
            ),
          ),
          onPressed: readOnly ? null : () => onRate(rating),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                card.previewIntervalLabel(rating),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 11,
                  color: fg.withValues(alpha: 0.82),
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Material(
      color: MeowoSurface.chromeColor(scheme),
      elevation: 0,
      child: DecoratedBox(
        decoration: BoxDecoration(
          border: Border(
            top: BorderSide(
              color: MeowoSurface.dividerColor(scheme),
              width: 0.8,
            ),
          ),
        ),
        child: SafeArea(
          top: false,
          child: Align(
            heightFactor: 1,
            alignment: Alignment.center,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 720),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
                child: AnimatedSwitcher(
                  duration: reduced ? Duration.zero : MeowoMotion.enterFast,
                  switchInCurve: MeowoMotion.standard,
                  child: showAnswer
                      ? (readOnly
                            ? FilledButton.tonal(
                                key: const ValueKey('study-readonly-next-btn'),
                                onPressed: onReadOnlyNext,
                                style: FilledButton.styleFrom(
                                  minimumSize: const Size.fromHeight(48),
                                ),
                                child: Text(l10n.nextPage),
                              )
                            : Row(
                                key: const ValueKey('study-rating-row'),
                                children: [
                                  rateBtn(
                                    1,
                                    l10n.studyRateAgain,
                                    scheme.errorContainer,
                                    scheme.onErrorContainer,
                                  ),
                                  const SizedBox(width: 8),
                                  rateBtn(
                                    2,
                                    l10n.studyRateHard,
                                    scheme.surfaceContainerHighest,
                                    scheme.onSurface,
                                  ),
                                  const SizedBox(width: 8),
                                  rateBtn(
                                    3,
                                    l10n.studyRateGood,
                                    scheme.primaryContainer,
                                    scheme.onPrimaryContainer,
                                  ),
                                  const SizedBox(width: 8),
                                  rateBtn(
                                    4,
                                    l10n.studyRateEasy,
                                    scheme.primary,
                                    scheme.onPrimary,
                                  ),
                                ],
                              ))
                      : FilledButton(
                          key: const ValueKey('study-show-answer-btn'),
                          onPressed: onReveal,
                          style: FilledButton.styleFrom(
                            minimumSize: const Size.fromHeight(48),
                          ),
                          child: Text(l10n.studyShowAnswer),
                        ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FlashcardReviewCard extends StatelessWidget {
  const _FlashcardReviewCard({
    super.key,
    required this.card,
    required this.repository,
    required this.showAnswer,
    required this.readOnly,
    required this.remainingDue,
    required this.onReveal,
    required this.onDelete,
    required this.onOpenSource,
    this.onWikiLinkTap,
  });

  final FlashcardModel card;
  final MeowoRepository repository;
  final bool showAnswer;
  final bool readOnly;
  final int remainingDue;
  final VoidCallback onReveal;
  final VoidCallback onDelete;
  final ValueChanged<SourceRef> onOpenSource;
  final ValueChanged<String>? onWikiLinkTap;

  Widget _buildFaceContent(String markdown) {
    final parsed = parseImageOcclusionBlock(markdown);
    if (parsed.spec == null) {
      return MeowoRichMarkdownView(
        data: markdown,
        selectable: true,
        mathFontSize: 19,
        onWikiLinkTap: onWikiLinkTap,
      );
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: ImageOcclusionCardView(
            spec: parsed.spec!,
            repository: repository,
          ),
        ),
        if (parsed.remainingMarkdown.isNotEmpty) ...[
          const SizedBox(height: 10),
          MeowoRichMarkdownView(
            data: parsed.remainingMarkdown,
            selectable: true,
            mathFontSize: 16,
            onWikiLinkTap: onWikiLinkTap,
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final reduced = MeowoMotion.reduce(context);

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: MeowoSurface.cardColor(scheme),
        borderRadius: BorderRadius.circular(MeowoRadius.lg),
        border: MeowoSurface.hairlineBorder(context),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              if (card.deck.isNotEmpty)
                Flexible(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: scheme.secondaryContainer,
                      borderRadius: BorderRadius.circular(MeowoRadius.pill),
                    ),
                    child: Text(
                      card.deck,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSecondaryContainer,
                      ),
                    ),
                  ),
                )
              else
                const Spacer(),
              if (card.deck.isNotEmpty) const SizedBox(width: 8),
              if (card.deck.isNotEmpty) const Spacer(),
              Text(
                l10n.studyDueCount(remainingDue),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
              if (!readOnly) ...[
                const SizedBox(width: 4),
                IconButton(
                  tooltip: l10n.delete,
                  visualDensity: VisualDensity.compact,
                  onPressed: onDelete,
                  icon: Icon(
                    Icons.delete_outline_rounded,
                    size: 19,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),
          Builder(
            builder: (context) {
              final parsedFront = parseImageOcclusionBlock(card.frontMarkdown);
              final parsedBack = parseImageOcclusionBlock(card.backMarkdown);
              final inPlaceOcclusion =
                  parsedFront.spec != null &&
                  parsedBack.spec != null &&
                  parsedFront.spec!.docId == parsedBack.spec!.docId &&
                  parsedFront.spec!.assetId == parsedBack.spec!.assetId;
              final activeMarkdown = (inPlaceOcclusion && showAnswer)
                  ? card.backMarkdown
                  : card.frontMarkdown;
              final extraBackNotes = (inPlaceOcclusion &&
                      parsedBack.remainingMarkdown.isNotEmpty &&
                      parsedBack.remainingMarkdown !=
                          parsedFront.remainingMarkdown)
                  ? parsedBack.remainingMarkdown
                  : null;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  InkWell(
                    borderRadius: BorderRadius.circular(MeowoRadius.sm),
                    onTap: showAnswer ? null : onReveal,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 110),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: (inPlaceOcclusion && showAnswer)
                            ? scheme.primaryContainer.withValues(alpha: 0.18)
                            : MeowoSurface.blockColor(scheme),
                        borderRadius: BorderRadius.circular(MeowoRadius.md),
                        border: (inPlaceOcclusion && showAnswer)
                            ? Border.all(
                                color: scheme.primary.withValues(alpha: 0.28),
                              )
                            : null,
                      ),
                      alignment: Alignment.centerLeft,
                      child: _buildFaceContent(activeMarkdown),
                    ),
                  ),
                  if (card.sourceRef != null) ...[
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: SourceRefChip(
                        sourceRef: card.sourceRef!,
                        onTap: () => onOpenSource(card.sourceRef!),
                      ),
                    ),
                  ],
                  AnimatedSwitcher(
                    duration: reduced ? Duration.zero : MeowoMotion.enterMedium,
                    switchInCurve: MeowoMotion.standard,
                    child: (showAnswer && (!inPlaceOcclusion || extraBackNotes != null))
                        ? Column(
                            key: const ValueKey('study-card-back-visible'),
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              const SizedBox(height: 14),
                              Divider(color: MeowoSurface.dividerColor(scheme)),
                              const SizedBox(height: 12),
                              Container(
                                constraints: const BoxConstraints(minHeight: 80),
                                padding: const EdgeInsets.all(14),
                                decoration: BoxDecoration(
                                  color: scheme.primaryContainer
                                      .withValues(alpha: 0.24),
                                  borderRadius:
                                      BorderRadius.circular(MeowoRadius.md),
                                  border: Border.all(
                                    color: scheme.primary.withValues(alpha: 0.22),
                                  ),
                                ),
                                alignment: Alignment.centerLeft,
                                child: _buildFaceContent(
                                  extraBackNotes ?? card.backMarkdown,
                                ),
                              ),
                            ],
                          )
                        : const SizedBox.shrink(
                            key: ValueKey('study-card-back-hidden'),
                          ),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }
}

class _ImportTsvDialog extends StatefulWidget {
  const _ImportTsvDialog();

  @override
  State<_ImportTsvDialog> createState() => _ImportTsvDialogState();
}

class _ImportTsvDialogState extends State<_ImportTsvDialog> {
  final TextEditingController _input = TextEditingController();

  @override
  void dispose() {
    _input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      scrollable: true,
      title: Text(l10n.studyImportTsv),
      content: SizedBox(
        width: 440,
        child: TextField(
          key: const ValueKey('flashcard-tsv-input'),
          controller: _input,
          autofocus: true,
          minLines: 5,
          maxLines: 10,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 12.5),
          decoration: InputDecoration(
            hintText: l10n.studyImportTsvHint,
            alignLabelWithHint: true,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('flashcard-tsv-import-confirm'),
          onPressed: () => Navigator.of(context).pop(_input.text),
          child: Text(l10n.importFile),
        ),
      ],
    );
  }
}
