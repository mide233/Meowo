import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/workspace_controller.dart';
import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/controls.dart';
import '../../ui/input_dialog.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import 'wiki_link_parser.dart';

enum ExcerptCaptureTab { memo, todo, note }

/// Sanitizes user-entered tag text so tags never clash with Markdown syntax
/// (`# Heading`, `_italic_`, `*bold*`, `~strike~`, `` `code` ``, brackets).
List<String> sanitizeMemoTagInputs(String raw) {
  final parts = raw.split(RegExp(r'[\s,，;；]+'));
  final result = <String>[];
  final seen = <String>{};
  for (final part in parts) {
    var cleaned = part.trim().replaceFirst(RegExp(r'^#+'), '');
    cleaned = cleaned.replaceAll(
      RegExp(r'[#*~_`\[\](){}<>\\|!?:;"\x27,.。！？：；]'),
      '',
    );
    cleaned = cleaned
        .replaceAll(RegExp(r'/+'), '/')
        .replaceAll(RegExp(r'^/|/$'), '');
    if (cleaned.isEmpty) continue;
    final key = cleaned.toLowerCase();
    if (seen.add(key)) result.add(cleaned);
  }
  return result;
}

/// Extracts a concise default To Do title from a potentially long excerpt
/// instead of stuffing an entire textbook paragraph into the title field.
String suggestTodoTitleFromExcerpt(String excerpt, {int maxRunes = 44}) {
  final collapsed = excerpt.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (collapsed.isEmpty) return '';
  final runes = collapsed.runes.toList(growable: false);
  if (runes.length <= maxRunes) return collapsed;

  // Prefer cutting at a natural sentence boundary within [8, maxRunes].
  const sentenceStops = {'。', '！', '？', '；', '!', '?', ';'};
  for (var i = 8; i < maxRunes && i < runes.length; i++) {
    final ch = String.fromCharCode(runes[i]);
    if (sentenceStops.contains(ch)) {
      return String.fromCharCodes(runes.sublist(0, i));
    }
    if (ch == '.' &&
        i + 1 < runes.length &&
        runes[i + 1] == 0x20) {
      return String.fromCharCodes(runes.sublist(0, i));
    }
  }
  return '${String.fromCharCodes(runes.sublist(0, maxRunes - 1)).trimRight()}…';
}

String _quoteLines(String raw) => raw
    .trim()
    .split('\n')
    .map((line) => '> ${line.trimRight()}')
    .join('\n');

sealed class ExcerptCaptureResult {
  const ExcerptCaptureResult();
}

class MemoCaptureResult extends ExcerptCaptureResult {
  const MemoCaptureResult({
    required this.basicMarkdown,
    required this.includeSourceRef,
  });

  final String basicMarkdown;
  final bool includeSourceRef;
}

class TodoCaptureResult extends ExcerptCaptureResult {
  const TodoCaptureResult({
    required this.title,
    required this.note,
    required this.listId,
    required this.inMyDay,
    required this.important,
    required this.dueDate,
    required this.includeSourceRef,
  });

  final String title;
  final String note;
  final String? listId;
  final bool inMyDay;
  final bool important;
  final String? dueDate;
  final bool includeSourceRef;
}

class NoteCaptureResult extends ExcerptCaptureResult {
  const NoteCaptureResult({
    required this.markdown,
    this.targetDocId,
    this.newDocumentTitle,
    this.newDocumentKind,
  });

  final String markdown;
  final String? targetDocId;
  final String? newDocumentTitle;
  final DocumentKind? newDocumentKind;
}

/// Remembers the user's last explicit destination document during this session.
String? _lastCapturedNoteDocId;

/// Opens the unified, lightweight Excerpt Capture sheet allowing users to
/// review, annotate, attach/detach a plain-Markdown `[[Title#pN]]` link, and
/// send selected text to Memos, To Do, or any chosen Note / Infinite Canvas.
Future<ExcerptCaptureResult?> showExcerptCaptureSheet(
  BuildContext context, {
  required WorkspaceController workspace,
  required String sourceDocId,
  required String sourceTitle,
  required int sourcePageIndex,
  required bool isInfiniteSource,
  required String excerpt,
  required ExcerptCaptureTab initialTab,
  String? splitCompanionDocId,
}) async {
  final cleanExcerpt = excerpt.trim();
  if (cleanExcerpt.isEmpty) return null;

  final wide = MediaQuery.sizeOf(context).width >= 680;
  final resolvedTitle = sourceTitle.trim().isNotEmpty
      ? sourceTitle.trim()
      : context.l10n.untitled;
  final widget = _ExcerptCaptureDialogBody(
    workspace: workspace,
    sourceDocId: sourceDocId,
    sourceTitle: resolvedTitle,
    sourcePageIndex: sourcePageIndex,
    isInfiniteSource: isInfiniteSource,
    excerpt: cleanExcerpt,
    initialTab: initialTab,
    splitCompanionDocId: splitCompanionDocId,
    isDialog: wide,
  );

  if (wide) {
    return showMeowoDialog<ExcerptCaptureResult>(
      context: context,
      builder: (_) => Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540, maxHeight: 680),
          child: widget,
        ),
      ),
    );
  }

  return showModalBottomSheet<ExcerptCaptureResult>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: true,
    builder: (sheetCtx) => Padding(
      padding: EdgeInsets.only(
        bottom: MediaQuery.viewInsetsOf(sheetCtx).bottom,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(sheetCtx).height * 0.86,
        ),
        child: widget,
      ),
    ),
  );
}

class _ExcerptCaptureDialogBody extends StatefulWidget {
  const _ExcerptCaptureDialogBody({
    required this.workspace,
    required this.sourceDocId,
    required this.sourceTitle,
    required this.sourcePageIndex,
    required this.isInfiniteSource,
    required this.excerpt,
    required this.initialTab,
    required this.splitCompanionDocId,
    required this.isDialog,
  });

  final WorkspaceController workspace;
  final String sourceDocId;
  final String sourceTitle;
  final int sourcePageIndex;
  final bool isInfiniteSource;
  final String excerpt;
  final ExcerptCaptureTab initialTab;
  final String? splitCompanionDocId;
  final bool isDialog;

  @override
  State<_ExcerptCaptureDialogBody> createState() =>
      _ExcerptCaptureDialogBodyState();
}

class _ExcerptCaptureDialogBodyState extends State<_ExcerptCaptureDialogBody> {
  late ExcerptCaptureTab _tab;
  bool _includeLink = true;
  late final String _wikiLink;

  // Memo state
  bool _memoQuoteFormat = true;
  late final TextEditingController _memoController;
  final TextEditingController _tagInputController = TextEditingController();
  final List<String> _selectedTags = [];

  // Todo state
  late final TextEditingController _todoTitleController;
  late final TextEditingController _todoNoteController;
  String? _todoListId;
  bool _todoMyDay = true;
  bool _todoImportant = false;
  String? _todoDueDate;

  // Note/Canvas state
  late final TextEditingController _noteBodyController;
  late final List<DocumentSummary> _candidateNotes;
  String? _selectedNoteDocId;
  String? _pendingNewNoteTitle;
  DocumentKind? _pendingNewNoteKind;

  @override
  void initState() {
    super.initState();
    _tab = widget.initialTab;
    _wikiLink = formatPageWikiLink(
      widget.sourceTitle.trim().isNotEmpty ? widget.sourceTitle : 'Untitled',
      widget.sourcePageIndex,
      isInfinite: widget.isInfiniteSource,
    );

    // Ensure todo lists & memo tags are available for pickers.
    final todoCtrl = widget.workspace.todoController;
    if (!todoCtrl.initialized) {
      todoCtrl.refresh();
    }
    final memoCtrl = widget.workspace.memoController;
    if (!memoCtrl.initialized) {
      memoCtrl.refresh();
    }

    _memoController = TextEditingController(
      text: _buildInitialMemoText(quote: _memoQuoteFormat, includeLink: true),
    );
    _todoTitleController = TextEditingController(
      text: suggestTodoTitleFromExcerpt(widget.excerpt),
    );
    _todoNoteController = TextEditingController(
      text: _buildInitialNoteText(includeLink: true),
    );
    _noteBodyController = TextEditingController(
      text: _buildInitialNoteText(includeLink: true),
    );

    final docs = widget.workspace.allActiveDocuments
        .where(
          (d) =>
              d.kind != DocumentKind.book &&
              !d.isDeleted &&
              d.id != widget.sourceDocId,
        )
        .toList();
    docs.sort((a, b) {
      if (a.id == widget.splitCompanionDocId) return -1;
      if (b.id == widget.splitCompanionDocId) return 1;
      if (a.id == _lastCapturedNoteDocId) return -1;
      if (b.id == _lastCapturedNoteDocId) return 1;
      return b.updatedAt.compareTo(a.updatedAt);
    });
    _candidateNotes = docs;

    if (widget.splitCompanionDocId != null &&
        docs.any((d) => d.id == widget.splitCompanionDocId)) {
      _selectedNoteDocId = widget.splitCompanionDocId;
    } else if (_lastCapturedNoteDocId != null &&
        docs.any((d) => d.id == _lastCapturedNoteDocId)) {
      _selectedNoteDocId = _lastCapturedNoteDocId;
    } else if (docs.isNotEmpty) {
      _selectedNoteDocId = docs.first.id;
    }
  }

  @override
  void dispose() {
    _memoController.dispose();
    _tagInputController.dispose();
    _todoTitleController.dispose();
    _todoNoteController.dispose();
    _noteBodyController.dispose();
    super.dispose();
  }

  String _buildInitialMemoText({
    required bool quote,
    required bool includeLink,
  }) {
    final body = quote ? _quoteLines(widget.excerpt) : widget.excerpt;
    if (!includeLink || _wikiLink.isEmpty) return body;
    return '$body\n\n$_wikiLink';
  }

  String _buildInitialNoteText({required bool includeLink}) {
    final body = _quoteLines(widget.excerpt);
    if (!includeLink || _wikiLink.isEmpty) return body;
    return '$_wikiLink\n\n$body';
  }

  void _syncLinkInController(
    TextEditingController ctrl, {
    required bool include,
    required bool prepend,
  }) {
    if (_wikiLink.isEmpty) return;
    final current = ctrl.text;
    if (include) {
      if (current.contains(_wikiLink)) return;
      final trimmed = current.trim();
      ctrl.text = trimmed.isEmpty
          ? _wikiLink
          : (prepend ? '$_wikiLink\n\n$trimmed' : '$trimmed\n\n$_wikiLink');
    } else {
      if (!current.contains(_wikiLink)) return;
      final next = current
          .replaceAll('$_wikiLink\n\n', '')
          .replaceAll('\n\n$_wikiLink', '')
          .replaceAll(_wikiLink, '')
          .trim();
      ctrl.text = next;
    }
  }

  void _toggleIncludeLink(bool next) {
    setState(() => _includeLink = next);
    _syncLinkInController(_memoController, include: next, prepend: false);
    _syncLinkInController(_todoNoteController, include: next, prepend: true);
    _syncLinkInController(_noteBodyController, include: next, prepend: true);
  }

  void _toggleMemoQuoteFormat(bool quote) {
    if (_memoQuoteFormat == quote) return;
    setState(() => _memoQuoteFormat = quote);
    final oldQuote = _quoteLines(widget.excerpt);
    final raw = widget.excerpt;
    final text = _memoController.text;
    if (quote && text.contains(raw) && !text.contains(oldQuote)) {
      _memoController.text = text.replaceFirst(raw, oldQuote);
    } else if (!quote && text.contains(oldQuote)) {
      _memoController.text = text.replaceFirst(oldQuote, raw);
    }
  }

  void _commitTagInput() {
    final raw = _tagInputController.text;
    if (raw.trim().isEmpty) return;
    final added = sanitizeMemoTagInputs(raw);
    if (added.isEmpty) {
      _tagInputController.clear();
      return;
    }
    setState(() {
      for (final tag in added) {
        final exists = _selectedTags.any(
          (t) => t.toLowerCase() == tag.toLowerCase(),
        );
        if (!exists) _selectedTags.add(tag);
      }
      _tagInputController.clear();
    });
  }

  String _tomorrowDateString() {
    final now = DateTime.now().add(const Duration(days: 1));
    final y = now.year.toString().padLeft(4, '0');
    final m = now.month.toString().padLeft(2, '0');
    final d = now.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  Future<void> _promptNewTargetDocument(DocumentKind kind) async {
    final l10n = context.l10n;
    final kindLabel = kind == DocumentKind.infinite
        ? l10n.captureNewBoard
        : l10n.captureNewNote;
    final defaultTitle = widget.sourceTitle.trim().isNotEmpty
        ? '${widget.sourceTitle.trim()} · $kindLabel'
        : kindLabel;
    final name = await showTextInputDialog(
      context,
      title: kindLabel,
      initialValue: defaultTitle,
      labelText: kindLabel,
      maxLength: 80,
      emptyErrorText: l10n.titleRequired,
      confirmLabel: l10n.create,
      selectAllOnFocus: true,
    );
    if (name == null || name.trim().isEmpty || !mounted) return;
    setState(() {
      _pendingNewNoteTitle = name.trim();
      _pendingNewNoteKind = kind;
      _selectedNoteDocId = null;
    });
  }

  bool get _canSubmit {
    switch (_tab) {
      case ExcerptCaptureTab.memo:
        return _memoController.text.trim().isNotEmpty;
      case ExcerptCaptureTab.todo:
        return _todoTitleController.text.trim().isNotEmpty;
      case ExcerptCaptureTab.note:
        return _noteBodyController.text.trim().isNotEmpty &&
            (_selectedNoteDocId != null ||
                (_pendingNewNoteTitle != null &&
                    _pendingNewNoteTitle!.trim().isNotEmpty));
    }
  }

  void _submit() {
    if (!_canSubmit) return;
    unawaited(HapticFeedback.selectionClick());
    switch (_tab) {
      case ExcerptCaptureTab.memo:
        _commitTagInput();
        var md = _memoController.text.trim();
        if (_selectedTags.isNotEmpty) {
          final existingLower = md.toLowerCase();
          final toAppend = <String>[];
          for (final tag in _selectedTags) {
            final token = '#$tag';
            if (!existingLower.contains(token.toLowerCase())) {
              toAppend.add(token);
            }
          }
          if (toAppend.isNotEmpty) {
            md = '$md\n\n${toAppend.join(' ')}';
          }
        }
        Navigator.of(context).pop(
          MemoCaptureResult(
            basicMarkdown: md,
            includeSourceRef: _includeLink,
          ),
        );
      case ExcerptCaptureTab.todo:
        Navigator.of(context).pop(
          TodoCaptureResult(
            title: _todoTitleController.text.trim(),
            note: _todoNoteController.text.trim(),
            listId: _todoListId,
            inMyDay: _todoMyDay,
            important: _todoImportant,
            dueDate: _todoDueDate,
            includeSourceRef: _includeLink,
          ),
        );
      case ExcerptCaptureTab.note:
        if (_selectedNoteDocId != null) {
          _lastCapturedNoteDocId = _selectedNoteDocId;
        }
        Navigator.of(context).pop(
          NoteCaptureResult(
            markdown: _noteBodyController.text.trim(),
            targetDocId: _selectedNoteDocId,
            newDocumentTitle: _pendingNewNoteTitle,
            newDocumentKind: _pendingNewNoteKind,
          ),
        );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final existingTags = widget.workspace.memoController.tags;
    final todoLists = widget.workspace.todoController.lists;
    final today = widget.workspace.todoController.today;
    final tomorrow = _tomorrowDateString();

    return Padding(
      padding: EdgeInsets.fromLTRB(
        18,
        widget.isDialog ? 16 : 4,
        18,
        16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Top Segmented Tab Switcher (Memo / To Do / Note & Canvas)
          Row(
            children: [
              Expanded(
                child: MeowoSegmentedControl<ExcerptCaptureTab>(
                  key: const ValueKey('capture-tab-switcher'),
                  value: _tab,
                  onChanged: (tab) => setState(() => _tab = tab),
                  segments: [
                    MeowoSegment(
                      value: ExcerptCaptureTab.memo,
                      icon: Icons.chat_bubble_outline_rounded,
                      label: l10n.captureTabMemo,
                    ),
                    MeowoSegment(
                      value: ExcerptCaptureTab.todo,
                      icon: Icons.add_task_rounded,
                      label: l10n.captureTabTodo,
                    ),
                    MeowoSegment(
                      value: ExcerptCaptureTab.note,
                      icon: Icons.note_add_outlined,
                      label: l10n.captureTabNote,
                    ),
                  ],
                ),
              ),
              if (widget.isDialog) ...[
                const SizedBox(width: 6),
                IconButton(
                  tooltip: l10n.close,
                  visualDensity: VisualDensity.compact,
                  onPressed: () => Navigator.of(context).pop(),
                  icon: const Icon(Icons.close, size: 20),
                ),
              ],
            ],
          ),
          const SizedBox(height: 10),
          // Simple, user-controllable plain-Markdown bi-directional link toggle
          if (_wikiLink.isNotEmpty)
            Wrap(
              spacing: 8,
              runSpacing: 6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                FilterChip(
                  key: const ValueKey('capture-link-toggle'),
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  selectedColor: scheme.primaryContainer,
                  side: BorderSide(
                    color: _includeLink
                        ? scheme.primary.withValues(alpha: 0.55)
                        : MeowoSurface.dividerColor(scheme),
                  ),
                  avatar: Icon(
                    Icons.link_rounded,
                    size: 15,
                    color: _includeLink
                        ? scheme.onPrimaryContainer
                        : scheme.onSurfaceVariant,
                  ),
                  label: Text(
                    l10n.captureIncludeLink(_wikiLink),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: _includeLink
                          ? scheme.onPrimaryContainer
                          : scheme.onSurface,
                    ),
                  ),
                  selected: _includeLink,
                  onSelected: _toggleIncludeLink,
                ),
                if (_tab == ExcerptCaptureTab.memo)
                  FilterChip(
                    key: const ValueKey('capture-quote-toggle'),
                    showCheckmark: false,
                    visualDensity: VisualDensity.compact,
                    selectedColor: scheme.primaryContainer,
                    side: BorderSide(
                      color: _memoQuoteFormat
                          ? scheme.primary.withValues(alpha: 0.55)
                          : MeowoSurface.dividerColor(scheme),
                    ),
                    avatar: Icon(
                      Icons.format_quote_rounded,
                      size: 15,
                      color: _memoQuoteFormat
                          ? scheme.onPrimaryContainer
                          : scheme.onSurfaceVariant,
                    ),
                    label: Text(
                      l10n.captureQuoteFormat,
                      style: TextStyle(
                        color: _memoQuoteFormat
                            ? scheme.onPrimaryContainer
                            : scheme.onSurface,
                      ),
                    ),
                    selected: _memoQuoteFormat,
                    onSelected: _toggleMemoQuoteFormat,
                  ),
              ],
            ),
          const SizedBox(height: 10),
          Flexible(
            child: SingleChildScrollView(
              child: MeowoFadeThrough(
                duration: MeowoMotion.enterFast,
                child: KeyedSubtree(
                  key: ValueKey(_tab),
                  child: switch (_tab) {
                    ExcerptCaptureTab.memo => _buildMemoTab(
                      context,
                      l10n,
                      scheme,
                      existingTags,
                    ),
                    ExcerptCaptureTab.todo => _buildTodoTab(
                      context,
                      l10n,
                      scheme,
                      todoLists,
                      today,
                      tomorrow,
                    ),
                    ExcerptCaptureTab.note => _buildNoteTab(
                      context,
                      l10n,
                      scheme,
                    ),
                  },
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: Text(l10n.cancel),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                key: const ValueKey('excerpt-capture-submit'),
                onPressed: _canSubmit ? _submit : null,
                icon: MeowoIconSwap(
                  child: Icon(
                    switch (_tab) {
                      ExcerptCaptureTab.memo => Icons.send_rounded,
                      ExcerptCaptureTab.todo => Icons.check_rounded,
                      ExcerptCaptureTab.note => Icons.arrow_forward_rounded,
                    },
                    key: ValueKey(_tab),
                    size: 17,
                  ),
                ),
                label: Text(l10n.captureSendButton),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMemoTab(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
    List<MemoTagCount> existingTags,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('capture-memo-field'),
          controller: _memoController,
          minLines: 4,
          maxLines: 8,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: l10n.captureMemoHint,
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: TextField(
                key: const ValueKey('capture-tag-input'),
                controller: _tagInputController,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => _commitTagInput(),
                decoration: InputDecoration(
                  isDense: true,
                  prefixText: '#',
                  hintText: l10n.captureTagHint,
                  contentPadding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                ),
              ),
            ),
            const SizedBox(width: 6),
            ValueListenableBuilder<TextEditingValue>(
              valueListenable: _tagInputController,
              builder: (context, value, _) {
                final hasTag = value.text.trim().isNotEmpty;
                return IconButton.filledTonal(
                  tooltip: l10n.create,
                  visualDensity: VisualDensity.compact,
                  onPressed: hasTag ? _commitTagInput : null,
                  icon: const Icon(Icons.add, size: 18),
                );
              },
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          l10n.captureTagConflictHint,
          style: MeowoType.captionStyle(scheme.onSurfaceVariant),
        ),
        if (_selectedTags.isNotEmpty || existingTags.isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final tag in _selectedTags)
                InputChip(
                  visualDensity: VisualDensity.compact,
                  label: Text('#$tag'),
                  onDeleted: () => setState(() => _selectedTags.remove(tag)),
                ),
              for (final entry in existingTags.take(8))
                if (!_selectedTags.any(
                  (t) => t.toLowerCase() == entry.tag.toLowerCase(),
                ))
                  ActionChip(
                    visualDensity: VisualDensity.compact,
                    label: Text('#${entry.tag}'),
                    onPressed: () {
                      final safe = sanitizeMemoTagInputs(entry.tag);
                      if (safe.isEmpty) return;
                      setState(() => _selectedTags.add(safe.first));
                    },
                  ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildTodoTab(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
    List<TodoListModel> lists,
    String today,
    String tomorrow,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          key: const ValueKey('capture-todo-title'),
          controller: _todoTitleController,
          textInputAction: TextInputAction.next,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: l10n.captureTodoTitleLabel,
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          key: const ValueKey('capture-todo-note'),
          controller: _todoNoteController,
          minLines: 3,
          maxLines: 6,
          decoration: InputDecoration(
            labelText: l10n.captureTodoNoteLabel,
            alignLabelWithHint: true,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            FilterChip(
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              selectedColor: scheme.primaryContainer,
              side: BorderSide(
                color: _todoMyDay
                    ? scheme.primary.withValues(alpha: 0.55)
                    : MeowoSurface.dividerColor(scheme),
              ),
              avatar: Icon(
                Icons.wb_sunny_outlined,
                size: 15,
                color: _todoMyDay
                    ? scheme.onPrimaryContainer
                    : scheme.onSurfaceVariant,
              ),
              label: Text(l10n.todoMyDay),
              selected: _todoMyDay,
              onSelected: (v) => setState(() => _todoMyDay = v),
            ),
            FilterChip(
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              selectedColor: scheme.primaryContainer,
              side: BorderSide(
                color: _todoImportant
                    ? scheme.primary.withValues(alpha: 0.55)
                    : MeowoSurface.dividerColor(scheme),
              ),
              avatar: Icon(
                _todoImportant ? Icons.star : Icons.star_border,
                size: 15,
                color: _todoImportant
                    ? scheme.onPrimaryContainer
                    : scheme.onSurfaceVariant,
              ),
              label: Text(l10n.todoImportant),
              selected: _todoImportant,
              onSelected: (v) => setState(() => _todoImportant = v),
            ),
            ChoiceChip(
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              selectedColor: scheme.primaryContainer,
              label: Text(l10n.captureDueNone),
              selected: _todoDueDate == null,
              onSelected: (_) => setState(() => _todoDueDate = null),
            ),
            ChoiceChip(
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              selectedColor: scheme.primaryContainer,
              label: Text(l10n.todoDueToday),
              selected: _todoDueDate == today,
              onSelected: (_) => setState(() => _todoDueDate = today),
            ),
            ChoiceChip(
              showCheckmark: false,
              visualDensity: VisualDensity.compact,
              selectedColor: scheme.primaryContainer,
              label: Text(l10n.captureDueTomorrow),
              selected: _todoDueDate == tomorrow,
              onSelected: (_) => setState(() => _todoDueDate = tomorrow),
            ),
          ],
        ),
        if (lists.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            l10n.captureTodoListLabel,
            style: MeowoType.captionStyle(
              scheme.onSurfaceVariant,
              weight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              ChoiceChip(
                showCheckmark: false,
                visualDensity: VisualDensity.compact,
                selectedColor: scheme.primaryContainer,
                label: Text(l10n.todoTasks),
                selected: _todoListId == null,
                onSelected: (_) => setState(() => _todoListId = null),
              ),
              for (final list in lists)
                ChoiceChip(
                  showCheckmark: false,
                  visualDensity: VisualDensity.compact,
                  selectedColor: scheme.primaryContainer,
                  label: Text(list.name),
                  selected: _todoListId == list.id,
                  onSelected: (_) => setState(() => _todoListId = list.id),
                ),
            ],
          ),
        ],
      ],
    );
  }

  Widget _buildNoteTab(
    BuildContext context,
    AppLocalizations l10n,
    ColorScheme scheme,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 8,
          runSpacing: 4,
          children: [
            Text(
              l10n.captureTargetDocLabel,
              style: MeowoType.captionStyle(
                scheme.onSurfaceVariant,
                weight: FontWeight.w600,
              ),
            ),
            Wrap(
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton.icon(
                  key: const ValueKey('capture-new-note-btn'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                  ),
                  onPressed: () =>
                      _promptNewTargetDocument(DocumentKind.paged),
                  icon: const Icon(Icons.description_outlined, size: 15),
                  label: Text(l10n.captureNewNote),
                ),
                TextButton.icon(
                  key: const ValueKey('capture-new-board-btn'),
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 4,
                    ),
                  ),
                  onPressed: () =>
                      _promptNewTargetDocument(DocumentKind.infinite),
                  icon: const Icon(Icons.dashboard_outlined, size: 15),
                  label: Text(l10n.captureNewBoard),
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 4),
        if (_pendingNewNoteTitle != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Align(
              alignment: AlignmentDirectional.centerStart,
              child: InputChip(
                showCheckmark: false,
                selectedColor: scheme.primaryContainer,
                selected: _selectedNoteDocId == null,
                avatar: Icon(
                  _pendingNewNoteKind == DocumentKind.infinite
                      ? Icons.dashboard_outlined
                      : Icons.description_outlined,
                  size: 16,
                  color: scheme.onPrimaryContainer,
                ),
                label: Text(_pendingNewNoteTitle!),
                onDeleted: () => setState(() {
                  _pendingNewNoteTitle = null;
                  _pendingNewNoteKind = null;
                  if (_candidateNotes.isNotEmpty) {
                    _selectedNoteDocId = _candidateNotes.first.id;
                  }
                }),
              ),
            ),
          ),
        if (_candidateNotes.isEmpty && _pendingNewNoteTitle == null)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: MeowoSurface.floatingTileColor(scheme),
              borderRadius: BorderRadius.circular(MeowoRadius.md),
            ),
            child: Text(
              l10n.captureNoNotesYet,
              style: MeowoType.captionStyle(scheme.onSurfaceVariant),
            ),
          )
        else if (_candidateNotes.isNotEmpty)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (var i = 0; i < _candidateNotes.length; i++) ...[
                  if (i > 0) const SizedBox(width: 6),
                  Builder(
                    builder: (context) {
                      final doc = _candidateNotes[i];
                      final isSplit = doc.id == widget.splitCompanionDocId;
                      final selected = _selectedNoteDocId == doc.id;
                      final title = doc.title.trim().isNotEmpty
                          ? doc.title
                          : l10n.untitled;
                      return ChoiceChip(
                        key: ValueKey('capture-target-doc-${doc.id}'),
                        showCheckmark: false,
                        visualDensity: VisualDensity.compact,
                        selectedColor: scheme.primaryContainer,
                        side: BorderSide(
                          color: selected
                              ? scheme.primary.withValues(alpha: 0.55)
                              : MeowoSurface.dividerColor(scheme),
                        ),
                        avatar: Icon(
                          doc.kind == DocumentKind.infinite
                              ? Icons.dashboard_outlined
                              : Icons.description_outlined,
                          size: 15,
                          color: selected
                              ? scheme.onPrimaryContainer
                              : scheme.onSurfaceVariant,
                        ),
                        label: Text(
                          isSplit
                              ? '$title · ${l10n.captureCurrentSplitBadge}'
                              : title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: selected
                                ? scheme.onPrimaryContainer
                                : scheme.onSurface,
                          ),
                        ),
                        selected: selected,
                        onSelected: (_) => setState(() {
                          _selectedNoteDocId = doc.id;
                          _pendingNewNoteTitle = null;
                          _pendingNewNoteKind = null;
                        }),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
        const SizedBox(height: 10),
        TextField(
          key: const ValueKey('capture-note-body'),
          controller: _noteBodyController,
          minLines: 4,
          maxLines: 8,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            labelText: l10n.captureNoteBodyLabel,
            alignLabelWithHint: true,
          ),
        ),
      ],
    );
  }
}
