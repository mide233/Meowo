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
import '../../platform/export_target.dart';
import '../../ui/motion.dart';
import '../../ui/rich_markdown_view.dart';
import '../../ui/source_ref_chip.dart';
import '../../ui/surfaces.dart';
import '../../ui/text_limits.dart';
import '../../ui/tokens.dart';
import '../editor/math_composer_bar.dart';
import '../editor/wiki_link_helper.dart';
import 'cloze_card.dart';
import 'flashcard_io.dart';
import 'focus_timer.dart';
import 'knowledge_graph_screen.dart';
import 'study_activity_ledger.dart';
import 'study_diagnostics.dart';
import 'study_scratchpad.dart';

/// Opens a crisp dialog to create one or more SM-2 spaced-repetition
/// flashcards (expanding multi-cloze `c1..cK` notes automatically), returning
/// all created cards or `null` if canceled.
Future<List<FlashcardModel>?> showCreateFlashcardsDialog(
  BuildContext context, {
  required WorkspaceController workspace,
  String initialFront = '',
  String initialBack = '',
  String initialDeck = '',
  SourceRef? sourceRef,
}) {
  return showMeowoDialog<List<FlashcardModel>>(
    context: context,
    builder: (ctx) => _FlashcardEditorDialog(
      workspace: workspace,
      initialFront: initialFront,
      initialBack: initialBack,
      initialDeck: initialDeck,
      sourceRef: sourceRef,
    ),
  );
}

/// Opens a crisp dialog to create a new SM-2 spaced-repetition flashcard,
/// optionally linked to a book page or memo via [sourceRef].
Future<FlashcardModel?> showCreateFlashcardDialog(
  BuildContext context, {
  required WorkspaceController workspace,
  String initialFront = '',
  String initialBack = '',
  String initialDeck = '',
  SourceRef? sourceRef,
}) async {
  final created = await showCreateFlashcardsDialog(
    context,
    workspace: workspace,
    initialFront: initialFront,
    initialBack: initialBack,
    initialDeck: initialDeck,
    sourceRef: sourceRef,
  );
  return (created != null && created.isNotEmpty) ? created.first : null;
}

/// Opens an editor dialog for an existing [flashcard].
///
/// For Image-Occlusion flashcards, preserves the raw `meowo-occlusion` JSON
/// block verbatim and lets the user edit the caption/notes and deck safely.
/// For Multi-Cloze flashcards, hides and preserves the `<!--c:N-->` directive.
Future<FlashcardModel?> showEditFlashcardDialog(
  BuildContext context, {
  required WorkspaceController workspace,
  required FlashcardModel flashcard,
}) async {
  final updated = await showMeowoDialog<List<FlashcardModel>>(
    context: context,
    builder: (ctx) => _FlashcardEditorDialog(
      workspace: workspace,
      existing: flashcard,
      initialFront: flashcard.frontMarkdown,
      initialBack: flashcard.backMarkdown,
      initialDeck: flashcard.deck,
      sourceRef: flashcard.sourceRef,
    ),
  );
  return (updated != null && updated.isNotEmpty) ? updated.first : null;
}

class _FlashcardEditorDialog extends StatefulWidget {
  const _FlashcardEditorDialog({
    required this.workspace,
    required this.initialFront,
    required this.initialBack,
    required this.initialDeck,
    this.existing,
    this.sourceRef,
  });

  final WorkspaceController workspace;
  final FlashcardModel? existing;
  final String initialFront;
  final String initialBack;
  final String initialDeck;
  final SourceRef? sourceRef;

  @override
  State<_FlashcardEditorDialog> createState() => _FlashcardEditorDialogState();
}

class _FlashcardEditorDialogState extends State<_FlashcardEditorDialog> {
  late final ({ImageOcclusionSpec? spec, String remainingMarkdown})?
  _frontParsed = widget.existing != null
      ? parseImageOcclusionBlock(widget.initialFront)
      : null;
  late final ({ImageOcclusionSpec? spec, String remainingMarkdown})?
  _backParsed = widget.existing != null
      ? parseImageOcclusionBlock(widget.initialBack)
      : null;
  late final ({int? markerIndex, String body})? _initialClozeStripped =
      (widget.existing != null && _frontParsed?.spec == null)
      ? stripClozeMarker(widget.initialFront)
      : null;
  late final int? _preservedClozeIndex = _initialClozeStripped?.markerIndex;
  late final ParsedClozeDocument? _initialClozeDoc =
      (widget.existing != null && _frontParsed?.spec == null)
      ? parseClozeMarkdown(widget.initialFront)
      : null;

  ImageOcclusionSpec? get _frontOcclusion => _frontParsed?.spec;
  ImageOcclusionSpec? get _backOcclusion => _backParsed?.spec;

  int get _frontByteLimit {
    if (_frontOcclusion != null) {
      return math.max(
        0,
        32768 - imageOcclusionFenceByteLength(_frontOcclusion!) - 4,
      );
    }
    return _preservedClozeIndex != null ? 32752 : 32768;
  }

  int get _backByteLimit => _backOcclusion == null
      ? 65536
      : math.max(0, 65536 - imageOcclusionFenceByteLength(_backOcclusion!) - 4);

  String _initialFrontText() {
    if (_frontOcclusion != null) return _frontParsed!.remainingMarkdown;
    if (_initialClozeStripped != null) return _initialClozeStripped.body;
    return widget.initialFront;
  }

  String _initialBackText() {
    if (_backOcclusion != null) return _backParsed!.remainingMarkdown;
    if (_initialClozeDoc != null && _initialClozeDoc.hasCloze) {
      final autoSummary = clozeAnswerSummaryForIndex(
        _initialClozeDoc,
        _initialClozeDoc.activeIndex,
      );
      if (widget.initialBack.trim() == autoSummary) {
        return '';
      }
    }
    return widget.initialBack;
  }

  late final TextEditingController _front = TextEditingController(
    text: _initialFrontText(),
  );
  late final TextEditingController _back = TextEditingController(
    text: _initialBackText(),
  );
  late final TextEditingController _deck = TextEditingController(
    text: widget.initialDeck,
  );
  final FocusNode _frontFocus = FocusNode();
  final FocusNode _backFocus = FocusNode();
  late TextEditingController _activeMathTarget =
      _front.text.isEmpty ? _front : _back;
  bool _showMathBar = false;
  String? _error;

  bool get _isEdit => widget.existing != null;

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

  void _insertCloze() {
    if (_frontOcclusion != null) return;
    _front.value = wrapSelectionWithCloze(_front.value);
    _frontFocus.requestFocus();
  }

  void _swapFrontAndBack() {
    if (_frontOcclusion != null || _backOcclusion != null) return;
    final tmp = _front.text;
    _front.value = TextEditingValue(
      text: _back.text,
      selection: TextSelection.collapsed(offset: _back.text.length),
    );
    _back.value = TextEditingValue(
      text: tmp,
      selection: TextSelection.collapsed(offset: tmp.length),
    );
    _frontFocus.requestFocus();
  }

  void _save() {
    final frontText = _front.text.trim();
    final backText = _back.text.trim();
    final parsedCloze = _frontOcclusion == null
        ? parseClozeMarkdown(frontText)
        : null;
    final isCloze = parsedCloze != null && parsedCloze.hasCloze;

    if ((_frontOcclusion == null && frontText.isEmpty) ||
        (_backOcclusion == null && !isCloze && backText.isEmpty)) {
      setState(() => _error = context.l10n.errorGeneric);
      return;
    }

    try {
      if (_isEdit) {
        final String finalFront;
        if (_frontOcclusion != null) {
          finalFront = encodeImageOcclusionMarkdown(
            _frontOcclusion!,
            captionMarkdown: frontText,
            maxCaptionBytes: _frontByteLimit,
          );
        } else if (isCloze &&
            _preservedClozeIndex != null &&
            parsedCloze.distinctIndices.length > 1 &&
            parsedCloze.distinctIndices.contains(_preservedClozeIndex) &&
            stripClozeMarker(frontText).markerIndex == null) {
          finalFront = '<!--c:$_preservedClozeIndex-->\n$frontText';
        } else {
          finalFront = frontText;
        }
        final activeIdx =
            (isCloze &&
                _preservedClozeIndex != null &&
                parsedCloze.distinctIndices.contains(_preservedClozeIndex))
            ? _preservedClozeIndex
            : parsedCloze?.activeIndex ?? 1;
        final finalBack = _backOcclusion != null
            ? encodeImageOcclusionMarkdown(
                _backOcclusion!,
                captionMarkdown: backText,
                maxCaptionBytes: _backByteLimit,
              )
            : (isCloze && backText.isEmpty
                  ? clozeAnswerSummaryForIndex(parsedCloze, activeIdx)
                  : backText);
        final saved = widget.workspace.repository.updateFlashcard(
          id: widget.existing!.id,
          frontMarkdown: finalFront,
          backMarkdown: finalBack,
          deck: _deck.text.trim(),
        );
        Navigator.of(context).pop(<FlashcardModel>[saved]);
        return;
      }

      if (isCloze) {
        final expanded = expandMultiClozeCards(frontText, backText);
        final prepared = <({String front, String back})>[];
        for (final entry in expanded) {
          final safeFront = truncateUtf8Bytes(entry.front, 32768).trim();
          final safeBack = truncateUtf8Bytes(entry.back, 65536).trim();
          if (safeFront.isEmpty || safeBack.isEmpty) {
            setState(() => _error = context.l10n.errorGeneric);
            return;
          }
          prepared.add((front: safeFront, back: safeBack));
        }
        final createdAll = <FlashcardModel>[];
        for (final entry in prepared) {
          final created = widget.workspace.repository.createFlashcard(
            frontMarkdown: entry.front,
            backMarkdown: entry.back,
            deck: _deck.text.trim(),
            sourceRef: widget.sourceRef,
          );
          createdAll.add(created);
        }
        Navigator.of(context).pop(createdAll);
        return;
      }

      final created = widget.workspace.repository.createFlashcard(
        frontMarkdown: frontText,
        backMarkdown: backText,
        deck: _deck.text.trim(),
        sourceRef: widget.sourceRef,
      );
      Navigator.of(context).pop(<FlashcardModel>[created]);
    } catch (e) {
      setState(() => _error = describeError(context.l10n, e));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final frontLabel = _frontOcclusion != null
        ? '${l10n.studyCardFront} · ${l10n.studyOcclusionCaptionHint}'
        : l10n.studyCardFront;
    return AlertDialog(
      scrollable: true,
      title: Text(_isEdit ? l10n.studyEditCard : l10n.studyNewCard),
      content: SizedBox(
        width: 440,
        child: ValueListenableBuilder<TextEditingValue>(
          valueListenable: _front,
          builder: (context, frontValue, _) {
            final parsedCloze = _frontOcclusion == null
                ? parseClozeMarkdown(frontValue.text)
                : null;
            final isCloze = parsedCloze != null && parsedCloze.hasCloze;
            final nextClozeIdx = parsedCloze == null ||
                    parsedCloze.distinctIndices.isEmpty
                ? 1
                : math.min(99, parsedCloze.distinctIndices.last + 1);
            final backLabel = _backOcclusion != null
                ? '${l10n.studyCardBack} · ${l10n.studyOcclusionCaptionHint}'
                : (isCloze ? l10n.studyClozeExtraBackHint : l10n.studyCardBack);

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WikiLinkSuggestionBar(
                  controller: _activeMathTarget,
                  documents: widget.workspace.allActiveDocuments,
                ),
                CallbackShortcuts(
                  bindings: <ShortcutActivator, VoidCallback>{
                    const SingleActivator(
                      LogicalKeyboardKey.keyC,
                      control: true,
                      shift: true,
                    ): _insertCloze,
                  },
                  child: TextField(
                    key: const ValueKey('flashcard-front-input'),
                    controller: _front,
                    focusNode: _frontFocus,
                    autofocus: !_isEdit && widget.initialFront.isEmpty,
                    onTap: () {
                      if (_activeMathTarget != _front) {
                        setState(() => _activeMathTarget = _front);
                      }
                    },
                    minLines: 2,
                    maxLines: 5,
                    inputFormatters: [
                      Utf8ByteLimitTextInputFormatter(_frontByteLimit),
                    ],
                    decoration: InputDecoration(
                      labelText: frontLabel,
                      alignLabelWithHint: true,
                    ),
                  ),
                ),
                if (!_isEdit && isCloze) ...[
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: _StatBadge(
                      label: l10n.studyClozeCountBadge(
                        parsedCloze.distinctIndices.length,
                      ),
                      highlight: true,
                    ),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  key: const ValueKey('flashcard-back-input'),
                  controller: _back,
                  focusNode: _backFocus,
                  autofocus:
                      !_isEdit &&
                      widget.initialFront.isNotEmpty &&
                      widget.initialBack.isEmpty,
                  onTap: () {
                    if (_activeMathTarget != _back) {
                      setState(() => _activeMathTarget = _back);
                    }
                  },
                  minLines: 2,
                  maxLines: 6,
                  inputFormatters: [
                    Utf8ByteLimitTextInputFormatter(_backByteLimit),
                  ],
                  decoration: InputDecoration(
                    labelText: backLabel,
                    alignLabelWithHint: true,
                  ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    if (_frontOcclusion == null)
                      ActionChip(
                        key: const ValueKey('flashcard-cloze-btn'),
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(Icons.short_text_rounded, size: 16),
                        label: Text(
                          '{{c$nextClozeIdx}} ${l10n.studyClozeButton}',
                        ),
                        onPressed: _insertCloze,
                      ),
                    if (_frontOcclusion == null && _backOcclusion == null)
                      ActionChip(
                        key: const ValueKey('flashcard-swap-btn'),
                        visualDensity: VisualDensity.compact,
                        avatar: const Icon(Icons.swap_vert_rounded, size: 16),
                        label: Text(l10n.studySwapFrontBack),
                        onPressed: _swapFrontAndBack,
                      ),
                    FilterChip(
                      key: const ValueKey('flashcard-math-toggle'),
                      visualDensity: VisualDensity.compact,
                      showCheckmark: false,
                      selected: _showMathBar,
                      label: Text('∑ ${l10n.mathComposerToggle}'),
                      onSelected: (v) => setState(() => _showMathBar = v),
                    ),
                  ],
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
                  decoration: InputDecoration(labelText: l10n.studyCardDeck),
                ),
                if (widget.sourceRef != null) ...[
                  const SizedBox(height: 10),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: SourceRefChip(
                      sourceRef: widget.sourceRef!,
                      onTap: () {},
                    ),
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
            );
          },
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

const String _kStudySchedulerKey = 'study.scheduler';
const String _kStudyRetentionKey = 'study.desiredRetention';

class _StudyReviewScreenState extends State<StudyReviewScreen> {
  late String? _selectedDeck = widget.initialDeck;
  bool _showAnswer = false;
  bool _scratchpadOpen = false;
  bool _cramMode = false;
  bool _apkgBusy = false;
  String _scheduler = 'fsrs';
  double _desiredRetention = 0.90;
  CramFilter _cramFilter = CramFilter.all;
  List<FlashcardModel> _cramQueue = <FlashcardModel>[];
  int _cramPracticed = 0;
  int _cramTotal = 0;
  int _cardTurn = 0;
  int _readOnlyIndex = 0;
  late FlashcardListResult _list;
  late StudyHeatmapModel _heatmap;
  final FocusNode _screenFocusNode = FocusNode(debugLabel: 'study-review-keys');

  bool get _readOnly => widget.workspace.readOnly;
  bool get _useFsrs => _scheduler == 'fsrs';

  StudyHeatmapDiagnostics get _diagnostics =>
      _heatmap.diagnostics ??
      const StudyHeatmapDiagnostics(
        totalCount: 0,
        masteredCount: 0,
        learningCount: 0,
        newOrLapsedCount: 0,
        forecast7Days: <int>[0, 0, 0, 0, 0, 0, 0],
      );

  @override
  void initState() {
    super.initState();
    _loadSchedulerSettings();
    _reload();
  }

  void _loadSchedulerSettings() {
    try {
      final rawSched = widget.workspace.repository.getSetting(
        _kStudySchedulerKey,
      );
      if (rawSched == 'sm2' || rawSched == 'fsrs') {
        _scheduler = rawSched!;
      }
      final rawRet = widget.workspace.repository.getSetting(
        _kStudyRetentionKey,
      );
      final parsedRet = rawRet == null ? null : double.tryParse(rawRet);
      if (parsedRet != null && parsedRet.isFinite) {
        _desiredRetention = parsedRet.clamp(0.80, 0.95);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _screenFocusNode.dispose();
    super.dispose();
  }

  void _reload() {
    final repo = widget.workspace.repository;
    // Fetch only due cards + O(1) SQLite diagnostics (zero 5,000-row scan!).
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
    _heatmap = repo.getStudyHeatmap(
      days: 84,
      deck: _selectedDeck,
      tzOffsetMinutes: DateTime.now().timeZoneOffset.inMinutes,
    );
  }

  Future<void> _openSchedulerSettings() async {
    final res = await showMeowoDialog<({String scheduler, double retention})>(
      context: context,
      builder: (_) => _StudySchedulerDialog(
        initialScheduler: _scheduler,
        initialRetention: _desiredRetention,
        readOnly: _readOnly,
      ),
    );
    if (res == null || !mounted) return;
    setState(() {
      _scheduler = res.scheduler;
      _desiredRetention = res.retention;
    });
    if (!_readOnly) {
      try {
        widget.workspace.repository.setSetting(
          _kStudySchedulerKey,
          res.scheduler,
        );
        widget.workspace.repository.setSetting(
          _kStudyRetentionKey,
          res.retention.toStringAsFixed(2),
        );
      } catch (_) {}
    }
  }

  Future<void> _exportDeckApkg() async {
    if (_apkgBusy) return;
    setState(() => _apkgBusy = true);
    ExportDestination? destination;
    var committed = false;
    try {
      final rawDeck = (_selectedDeck ?? '').trim();
      final sanitized = rawDeck
          .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1f]+'), '_')
          .replaceAll(RegExp(r'^_+|_+$'), '');
      final baseName = sanitized.isEmpty ? 'meowo-flashcards' : sanitized;
      destination = await chooseExportDestination(
        suggestedName: '$baseName.apkg',
        mime: 'application/octet-stream',
      );
      if (destination == null || !mounted) return;
      if (!destination.usesSaf && destination.exists) {
        final confirmed = await showMeowoDialog<bool>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(ctx.l10n.exportOverwriteTitle),
            content: SelectableText(
              ctx.l10n.exportOverwriteBody(destination!.filePath),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(false),
                child: Text(ctx.l10n.cancel),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(true),
                child: Text(ctx.l10n.replace),
              ),
            ],
          ),
        );
        if (confirmed != true || !mounted) return;
      }
      final res = await widget.workspace.repository.exportApkgAsync(
        destination.filePath,
        deck: _selectedDeck,
        overwrite: destination.exists || destination.usesSaf,
      );
      await commitExportDestination(destination);
      committed = true;
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(context.l10n.studyExportApkgSuccess(res.exportedCount)),
          ),
        );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(describeError(context.l10n, e))));
    } finally {
      if (destination != null && !committed) {
        await discardExportDestination(destination);
      }
      if (mounted) setState(() => _apkgBusy = false);
    }
  }

  Future<void> _importDeckApkg() async {
    if (_apkgBusy || _readOnly) return;
    setState(() => _apkgBusy = true);
    PickedFile? picked;
    try {
      picked = await pickFileForImport(
        extensions: const ['apkg'],
        mimeTypes: const ['application/octet-stream', 'application/zip'],
      );
      if (picked == null || !mounted) return;
      final res = await widget.workspace.repository.importApkgAsync(
        picked.path,
        defaultDeck: _selectedDeck,
      );
      if (!mounted) return;
      setState(() {
        if (_selectedDeck != null &&
            res.importedCount > 0 &&
            !res.deckNames.contains(_selectedDeck)) {
          _selectedDeck = res.deckNames.isNotEmpty ? res.deckNames.first : null;
        }
        _showAnswer = false;
        _cardTurn++;
        _reload();
        if (_cramMode) {
          final batch = widget.workspace.repository.listFlashcards(
            deck: _selectedDeck,
            dueOnly: false,
            limit: 5000,
          );
          _cramQueue = buildCramQueue(batch.flashcards, _cramFilter);
          _cramPracticed = 0;
          _cramTotal = _cramQueue.length;
        }
      });
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            content: Text(context.l10n.studyImportedCount(res.importedCount)),
          ),
        );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(describeError(context.l10n, e))));
    } finally {
      if (picked != null) {
        await discardPickedFile(picked);
      }
      if (mounted) setState(() => _apkgBusy = false);
    }
  }

  void _exitCramIfEmpty() {
    if (_cramMode && _list.totalCount == 0) {
      _cramMode = false;
      _cramQueue = <FlashcardModel>[];
      _cramPracticed = 0;
      _cramTotal = 0;
    }
  }

  void _startCram({CramFilter? filter}) {
    final nextFilter = filter ?? _cramFilter;
    final batch = widget.workspace.repository.listFlashcards(
      deck: _selectedDeck,
      dueOnly: false,
      limit: 5000,
    );
    if (batch.flashcards.isEmpty) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(context.l10n.studyNoCardsYet)));
      return;
    }
    final queue = buildCramQueue(batch.flashcards, nextFilter);
    unawaited(HapticFeedback.lightImpact());
    setState(() {
      _cramMode = true;
      _cramFilter = nextFilter;
      _cramQueue = queue;
      _cramPracticed = 0;
      _cramTotal = queue.length;
      _cardTurn++;
      _showAnswer = false;
    });
  }

  void _setCramFilter(CramFilter filter) {
    if (!_cramMode) return;
    _startCram(filter: filter);
  }

  void _exitCram() {
    setState(() {
      _cramMode = false;
      _cramQueue = <FlashcardModel>[];
      _cramPracticed = 0;
      _cramTotal = 0;
      _cardTurn++;
      _showAnswer = false;
      _reload();
    });
  }

  void _cramAgain() {
    if (!_cramMode || _cramQueue.isEmpty) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      final first = _cramQueue.removeAt(0);
      _cramQueue.add(first);
      _cardTurn++;
      _showAnswer = false;
    });
  }

  void _cramGotIt() {
    if (!_cramMode || _cramQueue.isEmpty) return;
    unawaited(HapticFeedback.selectionClick());
    setState(() {
      _cramQueue.removeAt(0);
      _cramPracticed++;
      _cardTurn++;
      _showAnswer = false;
    });
  }

  void _selectDeck(String? deck) {
    setState(() {
      _selectedDeck = deck;
      _showAnswer = false;
      _readOnlyIndex = 0;
      _cardTurn++;
      _reload();
      if (_cramMode) {
        final batch = widget.workspace.repository.listFlashcards(
          deck: _selectedDeck,
          dueOnly: false,
          limit: 5000,
        );
        if (batch.flashcards.isEmpty) {
          _cramMode = false;
          _cramQueue = <FlashcardModel>[];
          _cramPracticed = 0;
          _cramTotal = 0;
        } else {
          final queue = buildCramQueue(batch.flashcards, _cramFilter);
          _cramQueue = queue;
          _cramPracticed = 0;
          _cramTotal = queue.length;
        }
      }
    });
  }

  Future<void> _addCard() async {
    if (_readOnly || _apkgBusy) return;
    final createdList = await showCreateFlashcardsDialog(
      context,
      workspace: widget.workspace,
      initialDeck: _selectedDeck ?? '',
    );
    if (createdList == null || createdList.isEmpty || !mounted) return;
    unawaited(HapticFeedback.lightImpact());
    setState(() {
      final prevCardId = _activeCard?.id;
      _reload();
      if (_cramMode) {
        for (final created in createdList) {
          if (_selectedDeck == null || created.deck == _selectedDeck) {
            _cramQueue.add(created);
            _cramTotal++;
          }
        }
      }
      if (_activeCard?.id != prevCardId) {
        _showAnswer = false;
        _cardTurn++;
      }
    });
  }

  Future<void> _editCard(FlashcardModel card) async {
    if (_readOnly || _apkgBusy) return;
    final updated = await showEditFlashcardDialog(
      context,
      workspace: widget.workspace,
      flashcard: card,
    );
    if (updated == null || !mounted) return;
    unawaited(HapticFeedback.lightImpact());
    setState(() {
      final prevCardId = _activeCard?.id;
      _reload();
      if (_cramMode) {
        final idx = _cramQueue.indexWhere((c) => c.id == updated.id);
        if (idx >= 0) {
          if (_selectedDeck != null && updated.deck != _selectedDeck) {
            _cramQueue.removeAt(idx);
            _cramTotal = math.max(_cramPracticed, _cramTotal - 1);
          } else {
            _cramQueue[idx] = updated;
          }
        }
        _exitCramIfEmpty();
      }
      if (_activeCard?.id != prevCardId) {
        _showAnswer = false;
        _cardTurn++;
      }
    });
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(context.l10n.studyCardUpdated)));
  }

  void _rate(FlashcardModel card, int rating) {
    if (_readOnly || _apkgBusy) return;
    try {
      widget.workspace.repository.reviewFlashcard(
        card.id,
        rating,
        scheduler: _scheduler,
        desiredRetention: _desiredRetention,
      );
      StudyActivityLedger.recordReview(
        widget.workspace.repository,
        readOnly: _readOnly,
      );
      unawaited(HapticFeedback.selectionClick());
      setState(() {
        _showAnswer = false;
        _cardTurn++;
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
    if (_readOnly || _apkgBusy) return;
    try {
      widget.workspace.repository.deleteFlashcard(card.id);
      unawaited(HapticFeedback.mediumImpact());
      setState(() {
        _showAnswer = false;
        _cardTurn++;
        _reload();
        if (_cramMode) {
          final beforeLen = _cramQueue.length;
          _cramQueue.removeWhere((c) => c.id == card.id);
          if (_cramQueue.length < beforeLen) {
            _cramTotal = math.max(_cramPracticed, _cramTotal - 1);
          }
          _exitCramIfEmpty();
        }
      });
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(describeError(context.l10n, e))));
    }
  }

  Future<void> _openBrowser() async {
    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (ctx) => _FlashcardBrowserSheet(
        workspace: widget.workspace,
        deck: _selectedDeck,
        readOnly: _readOnly,
        onChanged: () {
          if (!mounted) return;
          setState(() {
            final prevCardId = _activeCard?.id;
            _reload();
            if (_cramMode) {
              final all = widget.workspace.repository.listFlashcards(
                deck: _selectedDeck,
                dueOnly: false,
                limit: 5000,
              );
              final byId = <String, FlashcardModel>{
                for (final c in all.flashcards) c.id: c,
              };
              final nextQueue = <FlashcardModel>[];
              for (final queued in _cramQueue) {
                final fresh = byId[queued.id];
                if (fresh != null) nextQueue.add(fresh);
              }
              final removed = _cramQueue.length - nextQueue.length;
              _cramQueue = nextQueue;
              if (removed > 0) {
                _cramTotal = math.max(_cramPracticed, _cramTotal - removed);
              }
              _exitCramIfEmpty();
            }
            if (_activeCard?.id != prevCardId) {
              _showAnswer = false;
              _cardTurn++;
            }
          });
        },
        onOpenSource: (ref) {
          Navigator.of(ctx).pop();
          unawaited(_openSource(ref));
        },
      ),
    );
  }

  FlashcardModel? get _activeCard {
    if (_cramMode) {
      return _cramQueue.isNotEmpty ? _cramQueue.first : null;
    }
    final dueCards = _list.flashcards;
    if (dueCards.isEmpty) return null;
    return dueCards[_readOnly ? (_readOnlyIndex % dueCards.length) : 0];
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    if (ModalRoute.of(context)?.isCurrent != true) {
      return KeyEventResult.ignored;
    }
    final hw = HardwareKeyboard.instance;
    if (hw.isControlPressed ||
        hw.isMetaPressed ||
        hw.isAltPressed ||
        hw.isShiftPressed) {
      return KeyEventResult.ignored;
    }
    final primary = FocusManager.instance.primaryFocus;
    final primaryWidget = primary?.context?.widget;
    // Never steal typing keys from writable text inputs.
    if (primaryWidget is EditableText && !primaryWidget.readOnly) {
      return KeyEventResult.ignored;
    }
    // Let Space/Enter/Arrow keys activate any focused interactive child control
    // (buttons, chips, menus) instead of hijacking keyboard navigation.
    final childControlFocused =
        primary != null &&
        primary != _screenFocusNode &&
        primary is! FocusScopeNode &&
        !(primaryWidget is EditableText && primaryWidget.readOnly);

    final card = _activeCard;
    if (card == null) return KeyEventResult.ignored;
    final key = event.logicalKey;
    final isActivateKey =
        key == LogicalKeyboardKey.space ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter;

    if (!_showAnswer) {
      if (isActivateKey && !childControlFocused) {
        setState(() => _showAnswer = true);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (_cramMode) {
      if (key == LogicalKeyboardKey.digit1 ||
          key == LogicalKeyboardKey.numpad1) {
        _cramAgain();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.digit2 ||
          key == LogicalKeyboardKey.numpad2 ||
          key == LogicalKeyboardKey.digit3 ||
          key == LogicalKeyboardKey.numpad3 ||
          key == LogicalKeyboardKey.digit4 ||
          key == LogicalKeyboardKey.numpad4 ||
          (isActivateKey && !childControlFocused)) {
        _cramGotIt();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (_readOnly) {
      if (((key == LogicalKeyboardKey.space ||
                  key == LogicalKeyboardKey.arrowRight) &&
              !childControlFocused) &&
          _list.flashcards.length > 1) {
        setState(() {
          _showAnswer = false;
          _cardTurn++;
          _readOnlyIndex = (_readOnlyIndex + 1) % _list.flashcards.length;
        });
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.digit1 || key == LogicalKeyboardKey.numpad1) {
      _rate(card, 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.digit2 || key == LogicalKeyboardKey.numpad2) {
      _rate(card, 2);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.digit3 || key == LogicalKeyboardKey.numpad3) {
      _rate(card, 3);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.digit4 || key == LogicalKeyboardKey.numpad4) {
      _rate(card, 4);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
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
    final createdCards = <FlashcardModel>[];
    Object? lastError;
    for (final d in drafts) {
      try {
        final created = widget.workspace.repository.createFlashcard(
          frontMarkdown: d.front,
          backMarkdown: d.back,
          deck: d.deck.isNotEmpty ? d.deck : (_selectedDeck ?? ''),
        );
        createdCards.add(created);
      } catch (e) {
        lastError = e;
      }
    }
    final count = createdCards.length;
    if (!mounted) return;
    setState(() {
      final prevCardId = _activeCard?.id;
      _reload();
      if (_cramMode) {
        for (final c in createdCards) {
          if (_selectedDeck == null || c.deck == _selectedDeck) {
            _cramQueue.add(c);
            _cramTotal++;
          }
        }
      }
      if (_activeCard?.id != prevCardId) {
        _showAnswer = false;
        _cardTurn++;
      }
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
    final currentCard = _activeCard;
    final compactHeader = MediaQuery.sizeOf(context).width < 420 ||
        MediaQuery.textScalerOf(context).scale(14) > 18;

    return PopScope(
      canPop: !_apkgBusy,
      child: Focus(
        focusNode: _screenFocusNode,
        autofocus: true,
        onKeyEvent: _handleKeyEvent,
        child: Scaffold(
          backgroundColor: MeowoSurface.pageColor(scheme),
          appBar: AppBar(
            backgroundColor: MeowoSurface.chromeColor(scheme),
            surfaceTintColor: Colors.transparent,
            bottom: _apkgBusy
                ? const PreferredSize(
                    preferredSize: Size.fromHeight(2),
                    child: LinearProgressIndicator(minHeight: 2),
                  )
                : null,
            title: Text(
              l10n.studyHubTitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          actions: [
            FocusTimerPill(timer: widget.workspace.focusTimer),
            if (!compactHeader && _list.totalCount > 0)
              IconButton(
                key: const ValueKey('study-browse-btn'),
                tooltip: l10n.studyBrowseCards,
                onPressed: _openBrowser,
                icon: const Icon(Icons.list_alt_rounded, size: 20),
              ),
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
                if (val == 'browse') unawaited(_openBrowser());
                if (val == 'scheduler') unawaited(_openSchedulerSettings());
                if (val == 'cram') {
                  if (_cramMode) {
                    _exitCram();
                  } else {
                    _startCram();
                  }
                }
                if (val == 'graph') {
                  Navigator.of(context).push<void>(
                    MaterialPageRoute<void>(
                      builder: (_) =>
                          KnowledgeGraphScreen(workspace: widget.workspace),
                    ),
                  );
                }
                if (val == 'exportApkg') unawaited(_exportDeckApkg());
                if (val == 'importApkg') unawaited(_importDeckApkg());
                if (val == 'exportTsv') unawaited(_exportDeckTsv());
                if (val == 'importTsv') unawaited(_importDeckTsv());
              },
              itemBuilder: (context) => [
                if (compactHeader && _list.totalCount > 0)
                  PopupMenuItem(
                    value: 'browse',
                    child: Text(l10n.studyBrowseCards),
                  ),
                PopupMenuItem(
                  key: const ValueKey('study-scheduler-menu-item'),
                  value: 'scheduler',
                  child: Text(
                    '${l10n.studySchedulerSettings} (${_useFsrs ? 'FSRS-5' : 'SM-2'})',
                  ),
                ),
                if (_list.totalCount > 0)
                  PopupMenuItem(
                    value: 'cram',
                    child: Text(
                      _cramMode ? l10n.studyCramExit : l10n.studyCramMode,
                    ),
                  ),
                if (compactHeader)
                  PopupMenuItem(
                    value: 'graph',
                    child: Text(l10n.knowledgeGraphTitle),
                  ),
                const PopupMenuDivider(),
                PopupMenuItem(
                  key: const ValueKey('study-export-apkg-item'),
                  value: 'exportApkg',
                  enabled: _list.totalCount > 0 && !_apkgBusy,
                  child: Text(l10n.studyExportApkg),
                ),
                if (!_readOnly)
                  PopupMenuItem(
                    key: const ValueKey('study-import-apkg-item'),
                    value: 'importApkg',
                    enabled: !_apkgBusy,
                    child: Text(l10n.studyImportApkg),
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
                cramMode: _cramMode,
                useFsrs: _useFsrs,
                desiredRetention: _desiredRetention,
                onReveal: () => setState(() => _showAnswer = true),
                onRate: (rating) => _rate(currentCard, rating),
                onCramAgain: _cramAgain,
                onCramGotIt: _cramGotIt,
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
                      _StudyHeatmapCard(
                        heatmap: _heatmap,
                        diagnostics: _diagnostics,
                      ),
                      const SizedBox(height: 14),
                      if (_list.decks.isNotEmpty || _list.totalCount > 0) ...[
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              if (_list.totalCount > 0)
                                Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: FilterChip(
                                    key: const ValueKey('study-cram-toggle'),
                                    avatar: Icon(
                                      _cramMode
                                          ? Icons.bolt_rounded
                                          : Icons.bolt_outlined,
                                      size: 16,
                                    ),
                                    label: Text(
                                      _cramMode
                                          ? l10n.studyCramExit
                                          : l10n.studyCramMode,
                                    ),
                                    selected: _cramMode,
                                    onSelected: (selected) {
                                      if (selected) {
                                        _startCram();
                                      } else {
                                        _exitCram();
                                      }
                                    },
                                  ),
                                ),
                              if (_list.decks.isNotEmpty) ...[
                                Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: FilterChip(
                                    key: const ValueKey('study-deck-all'),
                                    label: Text(
                                      '${l10n.studyAllDecks} (${_cramMode ? _list.totalCount : _list.dueCount})',
                                    ),
                                    selected: _selectedDeck == null,
                                    onSelected: (_) => _selectDeck(null),
                                  ),
                                ),
                                for (final d in _list.decks)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 8),
                                    child: FilterChip(
                                      label: Text(
                                        '${d.deck} (${_cramMode ? d.total : d.due})',
                                      ),
                                      selected: _selectedDeck == d.deck,
                                      onSelected: (_) => _selectDeck(
                                        _selectedDeck == d.deck ? null : d.deck,
                                      ),
                                    ),
                                  ),
                              ],
                            ],
                          ),
                        ),
                        if (_cramMode) ...[
                          const SizedBox(height: 8),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: ChoiceChip(
                                    key: const ValueKey(
                                      'study-cram-filter-all',
                                    ),
                                    label: Text(l10n.studyCramFilterAll),
                                    selected: _cramFilter == CramFilter.all,
                                    onSelected: (_) =>
                                        _setCramFilter(CramFilter.all),
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.only(right: 8),
                                  child: ChoiceChip(
                                    key: const ValueKey(
                                      'study-cram-filter-weakest',
                                    ),
                                    label: Text(l10n.studyCramFilterWeakest),
                                    selected: _cramFilter == CramFilter.weakest,
                                    onSelected: (_) =>
                                        _setCramFilter(CramFilter.weakest),
                                  ),
                                ),
                                ChoiceChip(
                                  key: const ValueKey(
                                    'study-cram-filter-dueSoon',
                                  ),
                                  label: Text(l10n.studyCramFilterDueSoon),
                                  selected: _cramFilter == CramFilter.dueSoon,
                                  onSelected: (_) =>
                                      _setCramFilter(CramFilter.dueSoon),
                                ),
                              ],
                            ),
                          ),
                        ],
                        const SizedBox(height: 14),
                      ],
                      if (currentCard != null) ...[
                        _FlashcardReviewCard(
                          key: ValueKey('study-card-${currentCard.id}'),
                          card: currentCard,
                          scratchpadTurnKey: '${currentCard.id}#$_cardTurn',
                          repository: widget.workspace.repository,
                          showAnswer: _showAnswer,
                          readOnly: _readOnly,
                          useFsrs: _useFsrs,
                          cramMode: _cramMode,
                          cramPracticed: _cramPracticed,
                          cramTotal: _cramTotal,
                          scratchpadOpen: _scratchpadOpen,
                          remainingDue: dueCards.length,
                          onToggleScratchpad: () => setState(
                            () => _scratchpadOpen = !_scratchpadOpen,
                          ),
                          onEdit: () => _editCard(currentCard),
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
                                _cramMode && _cramTotal == 0
                                    ? Icons.filter_alt_off_outlined
                                    : (_cramMode || _list.totalCount > 0
                                          ? Icons.check_circle_outline_rounded
                                          : Icons.style_outlined),
                                size: 44,
                                color: scheme.primary,
                              ),
                              const SizedBox(height: 12),
                              Text(
                                _cramMode
                                    ? (_cramTotal == 0
                                          ? l10n.studyCramFilterEmpty
                                          : l10n.studyCramProgress(
                                              _cramPracticed,
                                              _cramTotal,
                                            ))
                                    : (_list.totalCount > 0
                                          ? l10n.studyAllCaughtUp
                                          : l10n.studyHubTitle),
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
                              const SizedBox(height: 16),
                              Wrap(
                                spacing: 10,
                                runSpacing: 10,
                                alignment: WrapAlignment.center,
                                children: [
                                  if (_cramMode) ...[
                                    if (_cramTotal == 0)
                                      FilledButton.icon(
                                        key: const ValueKey(
                                          'study-cram-show-all',
                                        ),
                                        onPressed: () =>
                                            _setCramFilter(CramFilter.all),
                                        icon: const Icon(
                                          Icons.bolt_rounded,
                                          size: 18,
                                        ),
                                        label: Text(l10n.studyCramFilterAll),
                                      )
                                    else
                                      FilledButton.icon(
                                        key: const ValueKey(
                                          'study-cram-restart',
                                        ),
                                        onPressed: _startCram,
                                        icon: const Icon(
                                          Icons.bolt_rounded,
                                          size: 18,
                                        ),
                                        label: Text(l10n.studyCramMode),
                                      ),
                                    OutlinedButton(
                                      key: const ValueKey(
                                        'study-cram-exit-empty',
                                      ),
                                      onPressed: _exitCram,
                                      child: Text(l10n.studyCramExit),
                                    ),
                                  ] else ...[
                                    if (_list.totalCount > 0)
                                      FilledButton.tonalIcon(
                                        key: const ValueKey(
                                          'study-empty-cram-btn',
                                        ),
                                        onPressed: _startCram,
                                        icon: const Icon(
                                          Icons.bolt_rounded,
                                          size: 18,
                                        ),
                                        label: Text(l10n.studyCramMode),
                                      ),
                                    if (_list.totalCount > 0)
                                      OutlinedButton.icon(
                                        key: const ValueKey(
                                          'study-empty-browse-btn',
                                        ),
                                        onPressed: _openBrowser,
                                        icon: const Icon(
                                          Icons.list_alt_rounded,
                                          size: 18,
                                        ),
                                        label: Text(l10n.studyBrowseCards),
                                      ),
                                    if (!_readOnly)
                                      FilledButton.icon(
                                        onPressed: _addCard,
                                        icon: const Icon(
                                          Icons.add_rounded,
                                          size: 18,
                                        ),
                                        label: Text(l10n.studyNewCard),
                                      ),
                                  ],
                                ],
                              ),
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
      ),
    ),
    );
  }
}

class _StudyHeatmapCard extends StatelessWidget {
  const _StudyHeatmapCard({
    required this.heatmap,
    required this.diagnostics,
  });

  final StudyHeatmapModel heatmap;
  final StudyHeatmapDiagnostics diagnostics;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final masteredColor = isDark
        ? const Color(0xFF5CD690)
        : const Color(0xFF2E7D52);
    final learningColor = scheme.primary;
    final newColor = scheme.surfaceContainerHighest;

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
                  Flexible(
                    child: Text(
                      l10n.studyActivityHeatmap,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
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
          const SizedBox(height: 10),
          SizedBox(
            height: 82,
            child: CustomPaint(
              key: const ValueKey('study-heatmap-grid'),
              painter: _HeatmapGridPainter(
                days: heatmap.days,
                emptyColor: scheme.surfaceContainerHighest,
                accentColor: scheme.primary,
              ),
            ),
          ),
          if (diagnostics.totalCount > 0) ...[
            const SizedBox(height: 10),
            Divider(height: 1, color: MeowoSurface.dividerColor(scheme)),
            const SizedBox(height: 8),
            ClipRRect(
              key: const ValueKey('study-mastery-bar'),
              borderRadius: BorderRadius.circular(MeowoRadius.pill),
              child: SizedBox(
                height: 6,
                child: Row(
                  children: [
                    if (diagnostics.masteredCount > 0)
                      Expanded(
                        flex: diagnostics.masteredCount,
                        child: ColoredBox(color: masteredColor),
                      ),
                    if (diagnostics.learningCount > 0)
                      Expanded(
                        flex: diagnostics.learningCount,
                        child: ColoredBox(color: learningColor),
                      ),
                    if (diagnostics.newOrLapsedCount > 0)
                      Expanded(
                        flex: diagnostics.newOrLapsedCount,
                        child: ColoredBox(color: newColor),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _LegendDot(
                  color: masteredColor,
                  label: l10n.studyMasteredLabel(diagnostics.masteredCount),
                ),
                _LegendDot(
                  color: learningColor,
                  label: l10n.studyLearningLabel(diagnostics.learningCount),
                ),
                _LegendDot(
                  color: scheme.outline,
                  label: l10n.studyNewLabel(diagnostics.newOrLapsedCount),
                ),
                if (diagnostics.avgRetrievability != null)
                  _StatBadge(
                    label: l10n.studyAvgRetention(
                      diagnostics.avgRetrievability!,
                    ),
                    highlight: diagnostics.avgRetrievability! >= 85,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Flexible(
                  child: Text(
                    l10n.studyForecast7d,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              key: const ValueKey('study-forecast-chart'),
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                for (var d = 0; d < diagnostics.forecast7Days.length; d++)
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.only(right: d == 6 ? 0 : 4),
                      child: Tooltip(
                        message:
                            '${d == 0 ? '0d' : '+${d}d'}: ${l10n.studyDueCount(diagnostics.forecast7Days[d])}',
                        child: Semantics(
                          label:
                              '${d == 0 ? '0d' : '+${d}d'}: ${l10n.studyDueCount(diagnostics.forecast7Days[d])}',
                          excludeSemantics: true,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              SizedBox(
                                height: 22,
                                child: Align(
                                  alignment: Alignment.bottomCenter,
                                  child: FractionallySizedBox(
                                    heightFactor:
                                        diagnostics.maxForecastBucket == 0
                                        ? 0.14
                                        : math.max(
                                            0.14,
                                            diagnostics.forecast7Days[d] /
                                                diagnostics.maxForecastBucket,
                                          ),
                                    widthFactor: 0.72,
                                    child: DecoratedBox(
                                      decoration: BoxDecoration(
                                        color: diagnostics.forecast7Days[d] > 0
                                            ? (d == 0
                                                  ? scheme.primary
                                                  : scheme.primary.withValues(
                                                      alpha: 0.48,
                                                    ))
                                            : scheme.surfaceContainerHighest,
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                d == 0 ? '0d' : '+${d}d',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: Theme.of(context).textTheme.labelSmall?.copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ],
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
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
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
    required this.cramMode,
    required this.useFsrs,
    required this.desiredRetention,
    required this.onReveal,
    required this.onRate,
    required this.onCramAgain,
    required this.onCramGotIt,
    this.onReadOnlyNext,
  });

  final FlashcardModel card;
  final bool showAnswer;
  final bool readOnly;
  final bool cramMode;
  final bool useFsrs;
  final double desiredRetention;
  final VoidCallback onReveal;
  final ValueChanged<int> onRate;
  final VoidCallback onCramAgain;
  final VoidCallback onCramGotIt;
  final VoidCallback? onReadOnlyNext;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final reduced = MeowoMotion.reduce(context);

    Widget rateBtn(int rating, String label, Color bg, Color fg) {
      final intervalLabel = useFsrs
          ? card.previewFsrsIntervalLabel(
              rating,
              desiredRetention: desiredRetention,
            )
          : card.previewIntervalLabel(rating);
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
                intervalLabel,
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

    Widget buildRevealedActions() {
      if (cramMode) {
        return Row(
          key: const ValueKey('study-cram-action-row'),
          children: [
            Expanded(
              child: FilledButton.tonalIcon(
                key: const ValueKey('study-cram-again'),
                style: FilledButton.styleFrom(
                  backgroundColor: scheme.errorContainer,
                  foregroundColor: scheme.onErrorContainer,
                  minimumSize: const Size(0, 48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(MeowoRadius.sm),
                  ),
                ),
                onPressed: onCramAgain,
                icon: const Icon(Icons.replay_rounded, size: 18),
                label: Text(
                  l10n.studyCramAgain,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: FilledButton.icon(
                key: const ValueKey('study-cram-got-it'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(0, 48),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(MeowoRadius.sm),
                  ),
                ),
                onPressed: onCramGotIt,
                icon: const Icon(Icons.check_rounded, size: 18),
                label: Text(
                  l10n.studyCramGotIt,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
          ],
        );
      }
      if (readOnly) {
        return FilledButton.tonal(
          key: const ValueKey('study-readonly-next-btn'),
          onPressed: onReadOnlyNext,
          style: FilledButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
          ),
          child: Text(l10n.nextPage),
        );
      }
      return Row(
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
                      ? buildRevealedActions()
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
    required this.scratchpadTurnKey,
    required this.repository,
    required this.showAnswer,
    required this.readOnly,
    required this.useFsrs,
    required this.cramMode,
    required this.cramPracticed,
    required this.cramTotal,
    required this.scratchpadOpen,
    required this.remainingDue,
    required this.onToggleScratchpad,
    required this.onEdit,
    required this.onReveal,
    required this.onDelete,
    required this.onOpenSource,
    this.onWikiLinkTap,
  });

  final FlashcardModel card;
  final String scratchpadTurnKey;
  final MeowoRepository repository;
  final bool showAnswer;
  final bool readOnly;
  final bool useFsrs;
  final bool cramMode;
  final int cramPracticed;
  final int cramTotal;
  final bool scratchpadOpen;
  final int remainingDue;
  final VoidCallback onToggleScratchpad;
  final VoidCallback onEdit;
  final VoidCallback onReveal;
  final VoidCallback onDelete;
  final ValueChanged<SourceRef> onOpenSource;
  final ValueChanged<String>? onWikiLinkTap;

  Widget _buildOcclusionWithCaption(
    ImageOcclusionSpec spec,
    String captionMarkdown,
  ) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(
          child: ImageOcclusionCardView(spec: spec, repository: repository),
        ),
        if (captionMarkdown.isNotEmpty) ...[
          const SizedBox(height: 10),
          MeowoRichMarkdownView(
            data: captionMarkdown,
            selectable: true,
            mathFontSize: 16,
            onWikiLinkTap: onWikiLinkTap,
          ),
        ],
      ],
    );
  }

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
    return _buildOcclusionWithCaption(parsed.spec!, parsed.remainingMarkdown);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final reduced = MeowoMotion.reduce(context);
    final headerActions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            cramMode
                ? l10n.studyCramProgress(cramPracticed, cramTotal)
                : l10n.studyDueCount(remainingDue),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: cramMode ? scheme.primary : scheme.onSurfaceVariant,
              fontWeight: cramMode ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
        const SizedBox(width: 4),
        IconButton(
          key: const ValueKey('study-scratchpad-toggle'),
          tooltip: l10n.studyScratchpad,
          visualDensity: VisualDensity.compact,
          isSelected: scratchpadOpen,
          onPressed: onToggleScratchpad,
          icon: Icon(
            scratchpadOpen ? Icons.draw_rounded : Icons.draw_outlined,
            size: 19,
            color: scratchpadOpen ? scheme.primary : scheme.onSurfaceVariant,
          ),
        ),
        if (!readOnly) ...[
          IconButton(
            key: const ValueKey('study-card-edit-btn'),
            tooltip: l10n.studyEditCard,
            visualDensity: VisualDensity.compact,
            onPressed: onEdit,
            icon: Icon(
              Icons.edit_outlined,
              size: 18,
              color: scheme.onSurfaceVariant,
            ),
          ),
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
    );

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
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              Builder(
                builder: (context) {
                  final ret = useFsrs ? card.retrievabilityAt() : null;
                  if (card.deck.isEmpty && ret == null) {
                    return const SizedBox.shrink();
                  }
                  final retPct = ret == null ? 0 : (ret * 100).round();
                  final stabStr = card.effectiveStability >= 10
                      ? '${card.effectiveStability.round()}d'
                      : '${card.effectiveStability.toStringAsFixed(1)}d';
                  return Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (card.deck.isNotEmpty)
                        Container(
                          constraints: const BoxConstraints(maxWidth: 185),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.secondaryContainer,
                            borderRadius: BorderRadius.circular(
                              MeowoRadius.pill,
                            ),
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
                      if (ret != null)
                        Semantics(
                          label: '${l10n.studyAvgRetention(retPct)}, $stabStr',
                          excludeSemantics: true,
                          child: _StatBadge(
                            label: 'R $retPct% · S $stabStr',
                          ),
                        ),
                    ],
                  );
                },
              ),
              headerActions,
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
              final parsedCloze = (!inPlaceOcclusion && parsedFront.spec == null)
                  ? parseClozeMarkdown(card.frontMarkdown)
                  : null;
              final isInPlaceCloze = parsedCloze != null && parsedCloze.hasCloze;
              final inPlaceReveal = inPlaceOcclusion || isInPlaceCloze;

              final String? extraBackNotes;
              if (inPlaceOcclusion) {
                extraBackNotes = (parsedBack.remainingMarkdown.isNotEmpty &&
                        parsedBack.remainingMarkdown !=
                            parsedFront.remainingMarkdown)
                    ? parsedBack.remainingMarkdown
                    : null;
              } else if (isInPlaceCloze) {
                final autoSummary = clozeAnswerSummaryForIndex(
                  parsedCloze,
                  parsedCloze.activeIndex,
                );
                final trimmedBack = card.backMarkdown.trim();
                extraBackNotes =
                    (trimmedBack.isNotEmpty && trimmedBack != autoSummary)
                    ? trimmedBack
                    : null;
              } else {
                extraBackNotes = null;
              }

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
                        color: (inPlaceReveal && showAnswer)
                            ? scheme.primaryContainer.withValues(alpha: 0.18)
                            : MeowoSurface.blockColor(scheme),
                        borderRadius: BorderRadius.circular(MeowoRadius.md),
                        border: (inPlaceReveal && showAnswer)
                            ? Border.all(
                                color: scheme.primary.withValues(alpha: 0.28),
                              )
                            : null,
                      ),
                      alignment: Alignment.centerLeft,
                      child: inPlaceOcclusion
                          ? _buildOcclusionWithCaption(
                              showAnswer
                                  ? parsedBack.spec!
                                  : parsedFront.spec!,
                              parsedFront.remainingMarkdown,
                            )
                          : (isInPlaceCloze
                                ? ClozeCardView(
                                    parsed: parsedCloze,
                                    revealed: showAnswer,
                                    onWikiLinkTap: onWikiLinkTap,
                                  )
                                : _buildFaceContent(card.frontMarkdown)),
                    ),
                  ),
                  AnimatedSize(
                    duration: reduced ? Duration.zero : MeowoMotion.enterMedium,
                    curve: MeowoMotion.standard,
                    alignment: Alignment.topCenter,
                    child: Offstage(
                      offstage: !scratchpadOpen,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 12),
                        child: StudyScratchpad(turnKey: scratchpadTurnKey),
                      ),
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
                    child: (showAnswer && (!inPlaceReveal || extraBackNotes != null))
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

class _FlashcardBrowserSheet extends StatefulWidget {
  const _FlashcardBrowserSheet({
    required this.workspace,
    required this.deck,
    required this.readOnly,
    required this.onChanged,
    required this.onOpenSource,
  });

  final WorkspaceController workspace;
  final String? deck;
  final bool readOnly;
  final VoidCallback onChanged;
  final ValueChanged<SourceRef> onOpenSource;

  @override
  State<_FlashcardBrowserSheet> createState() => _FlashcardBrowserSheetState();
}

class _FlashcardBrowserSheetState extends State<_FlashcardBrowserSheet> {
  final TextEditingController _search = TextEditingController();
  late String? _activeDeck = widget.deck;
  late List<FlashcardModel> _allCards;
  int _totalAvailable = 0;
  String _query = '';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _load() {
    var batch = widget.workspace.repository.listFlashcards(
      deck: _activeDeck,
      dueOnly: false,
      limit: 5000,
    );
    if (_activeDeck != null &&
        !batch.decks.any((d) => d.deck == _activeDeck)) {
      _activeDeck = null;
      batch = widget.workspace.repository.listFlashcards(
        dueOnly: false,
        limit: 5000,
      );
    }
    _allCards = batch.flashcards;
    if (_activeDeck == null) {
      _totalAvailable = batch.totalCount;
    } else {
      final match = batch.decks.where((d) => d.deck == _activeDeck);
      _totalAvailable = match.isNotEmpty
          ? match.first.total
          : _allCards.length;
    }
  }

  List<FlashcardModel> get _filtered {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return _allCards;
    return _allCards
        .where((c) {
          final parsedFront = parseImageOcclusionBlock(c.frontMarkdown);
          final parsedBack = parseImageOcclusionBlock(c.backMarkdown);
          final summary = summarizeFlashcardFace(
            c.frontMarkdown,
            c.backMarkdown,
          );
          if (summary.title.toLowerCase().contains(q) ||
              summary.subtitle.toLowerCase().contains(q)) {
            return true;
          }
          if (parsedFront.remainingMarkdown.toLowerCase().contains(q) ||
              parsedBack.remainingMarkdown.toLowerCase().contains(q)) {
            return true;
          }
          if (c.deck.toLowerCase().contains(q)) return true;
          final docTitle = c.sourceRef?.documentTitle?.toLowerCase() ?? '';
          return docTitle.contains(q);
        })
        .toList(growable: false);
  }

  Future<void> _edit(FlashcardModel card) async {
    if (widget.readOnly) return;
    final updated = await showEditFlashcardDialog(
      context,
      workspace: widget.workspace,
      flashcard: card,
    );
    if (updated == null || !mounted) return;
    setState(_load);
    widget.onChanged();
  }

  Future<void> _delete(FlashcardModel card) async {
    if (widget.readOnly) return;
    final l10n = context.l10n;
    final summary = summarizeFlashcardFace(card.frontMarkdown, card.backMarkdown);
    final confirmed = await showMeowoDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(l10n.delete),
        content: Text(
          summary.title.isEmpty ? l10n.studyEditCard : summary.title,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(l10n.cancel),
          ),
          FilledButton(
            key: const ValueKey('study-browse-delete-confirm'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(l10n.delete),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      widget.workspace.repository.deleteFlashcard(card.id);
      unawaited(HapticFeedback.mediumImpact());
      setState(_load);
      widget.onChanged();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(describeError(context.l10n, e))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final items = _filtered;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final mq = MediaQuery.of(context);
    final keyboardInset = mq.viewInsets.bottom;
    final availableHeight = math.max(200.0, mq.size.height - keyboardInset);
    final sheetHeight = math.min(availableHeight * 0.85, mq.size.height * 0.82);
    final countLabel = _allCards.length < _totalAvailable
        ? '${_allCards.length} / $_totalAvailable'
        : '${_allCards.length}';

    return Padding(
      padding: EdgeInsets.only(bottom: keyboardInset),
      child: SizedBox(
        key: const ValueKey('study-browser-sheet'),
        height: sheetHeight,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 10),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      _activeDeck == null
                          ? '${l10n.studyBrowseCards} ($countLabel)'
                          : '$_activeDeck ($countLabel)',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: TextField(
                key: const ValueKey('study-browse-search'),
                controller: _search,
                onChanged: (v) => setState(() => _query = v),
                decoration: InputDecoration(
                  prefixIcon: const Icon(Icons.search_rounded, size: 20),
                  suffixIcon: _query.isNotEmpty
                      ? IconButton(
                          tooltip: l10n.studyScratchpadClear,
                          onPressed: () {
                            _search.clear();
                            setState(() => _query = '');
                          },
                          icon: const Icon(Icons.close_rounded, size: 18),
                        )
                      : null,
                  hintText: l10n.studyBrowseSearchHint,
                  isDense: true,
                ),
              ),
            ),
            Expanded(
              child: items.isEmpty
                  ? Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(
                          _allCards.isEmpty && _query.trim().isEmpty
                              ? l10n.studyNoCardsYet
                              : l10n.searchNoResults,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(color: scheme.onSurfaceVariant),
                        ),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                      itemCount: items.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 8),
                      itemBuilder: (context, index) {
                        final card = items[index];
                        final summary = summarizeFlashcardFace(
                          card.frontMarkdown,
                          card.backMarkdown,
                        );
                        final isDue = card.dueAt <= nowMs;
                        final statusLabel = isDue
                            ? l10n.studyDueCount(1)
                            : (card.intervalDays <= 0
                                  ? '< 1d'
                                  : '${card.intervalDays}d');
                        return Container(
                          key: ValueKey('study-browse-item-${card.id}'),
                          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                          decoration: BoxDecoration(
                            color: MeowoSurface.cardColor(scheme),
                            borderRadius: BorderRadius.circular(MeowoRadius.md),
                            border: MeowoSurface.hairlineBorder(context),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Icon(
                                  summary.isOcclusion
                                      ? Icons.visibility_off_outlined
                                      : Icons.style_outlined,
                                  size: 18,
                                  color: scheme.primary,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      summary.title.isEmpty
                                          ? '—'
                                          : summary.title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodyMedium
                                          ?.copyWith(
                                            fontWeight: FontWeight.w600,
                                          ),
                                    ),
                                    if (summary.subtitle.isNotEmpty) ...[
                                      const SizedBox(height: 2),
                                      Text(
                                        summary.subtitle,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              color: scheme.onSurfaceVariant,
                                            ),
                                      ),
                                    ],
                                    const SizedBox(height: 6),
                                    Wrap(
                                      spacing: 6,
                                      runSpacing: 4,
                                      children: [
                                        if (card.deck.isNotEmpty)
                                          _StatBadge(label: card.deck),
                                        _StatBadge(
                                          label: statusLabel,
                                          highlight: isDue,
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                              if (card.sourceRef != null)
                                IconButton(
                                  tooltip: card.sourceRef!.displayLabel(
                                    fallbackTitle: card.sourceRef!.hasMemo
                                        ? l10n.navMemo
                                        : l10n.untitled,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () =>
                                      widget.onOpenSource(card.sourceRef!),
                                  icon: Icon(
                                    Icons.open_in_new_rounded,
                                    size: 18,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              if (!widget.readOnly) ...[
                                IconButton(
                                  key: ValueKey('study-browse-edit-${card.id}'),
                                  tooltip: l10n.studyEditCard,
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => _edit(card),
                                  icon: Icon(
                                    Icons.edit_outlined,
                                    size: 18,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                                IconButton(
                                  key: ValueKey(
                                    'study-browse-delete-${card.id}',
                                  ),
                                  tooltip: l10n.delete,
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () => _delete(card),
                                  icon: Icon(
                                    Icons.delete_outline_rounded,
                                    size: 18,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }
}

class _StudySchedulerDialog extends StatefulWidget {
  const _StudySchedulerDialog({
    required this.initialScheduler,
    required this.initialRetention,
    required this.readOnly,
  });

  final String initialScheduler;
  final double initialRetention;
  final bool readOnly;

  @override
  State<_StudySchedulerDialog> createState() => _StudySchedulerDialogState();
}

class _StudySchedulerDialogState extends State<_StudySchedulerDialog> {
  late String _scheduler = widget.initialScheduler;
  late double _retention = widget.initialRetention;

  Widget _buildOption({
    required String value,
    required String label,
    required ColorScheme scheme,
  }) {
    final selected = _scheduler == value;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        key: ValueKey('study-scheduler-opt-$value'),
        borderRadius: BorderRadius.circular(MeowoRadius.md),
        onTap: () => setState(() => _scheduler = value),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: selected
                ? scheme.primaryContainer.withValues(alpha: 0.65)
                : MeowoSurface.blockColor(scheme),
            borderRadius: BorderRadius.circular(MeowoRadius.md),
            border: Border.all(
              color: selected
                  ? scheme.primary
                  : MeowoSurface.dividerColor(scheme),
              width: selected ? 1.5 : 0.9,
            ),
          ),
          child: Row(
            children: [
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                size: 20,
                color: selected ? scheme.primary : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
                    color: selected
                        ? scheme.onPrimaryContainer
                        : scheme.onSurface,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final pct = (_retention * 100).round();
    return AlertDialog(
      key: const ValueKey('study-scheduler-dialog'),
      scrollable: true,
      title: Text(l10n.studySchedulerSettings),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildOption(
              value: 'fsrs',
              label: l10n.studySchedulerFsrs,
              scheme: scheme,
            ),
            const SizedBox(height: 8),
            _buildOption(
              value: 'sm2',
              label: l10n.studySchedulerSm2,
              scheme: scheme,
            ),
            const SizedBox(height: 12),
            Text(
              l10n.studyFsrsDescription,
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
            if (_scheduler == 'fsrs') ...[
              const SizedBox(height: 14),
              Text(
                l10n.studyDesiredRetention(pct),
                style: Theme.of(context).textTheme.labelLarge?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              Slider(
                key: const ValueKey('study-retention-slider'),
                min: 0.80,
                max: 0.95,
                divisions: 15,
                value: _retention.clamp(0.80, 0.95),
                label: '$pct%',
                onChanged: (v) => setState(
                  () => _retention = double.parse(v.toStringAsFixed(2)),
                ),
              ),
            ],
            if (widget.readOnly) ...[
              const SizedBox(height: 8),
              Text(
                l10n.studySchedulerReadOnlyHint,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  color: scheme.onSurfaceVariant,
                  fontStyle: FontStyle.italic,
                ),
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
          key: const ValueKey('study-scheduler-save'),
          onPressed: () => Navigator.of(
            context,
          ).pop((scheduler: _scheduler, retention: _retention)),
          child: Text(l10n.save),
        ),
      ],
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
