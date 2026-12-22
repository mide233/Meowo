import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app/workspace_controller.dart';
import '../../core/models.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../ui/home_chrome.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import 'citation_formatter.dart';
import 'editor_controller.dart';
import 'reader_ui.dart';

int _resolveLivePageIndex(
  EditorController controller, {
  int? pageIndexOverride,
  bool preferSelectionPage = false,
}) {
  if (pageIndexOverride != null &&
      pageIndexOverride >= 0 &&
      pageIndexOverride < controller.pages.length) {
    return pageIndexOverride;
  }
  if (!preferSelectionPage &&
      controller.readerMode &&
      controller.meta.isBook &&
      controller.readerLayout == ReaderLayout.scroll) {
    final anchor = controller.scrollAnchorIndex;
    if (anchor >= 0 && anchor < controller.pages.length) return anchor;
  }
  return controller.pageIndex;
}

/// Shows Meowo's Academic Citation & Obsidian PKM Bundle sheet (100% read-only
/// safe; never mutates the document or workspace database).
Future<void> showCitationSheet(
  BuildContext context, {
  required EditorController controller,
  String? quotedText,
  int? pageIndexOverride,
}) {
  final hasQuote = quotedText != null && quotedText.trim().isNotEmpty;
  final effectiveIdx = _resolveLivePageIndex(
    controller,
    pageIndexOverride: pageIndexOverride,
    preferSelectionPage: hasQuote,
  );
  final pageLabel = controller.pageLabelOrNumber(effectiveIdx);
  final sampleText =
      controller.peekReaderPage(effectiveIdx)?.textContent ??
      controller.page?.textContent ??
      '';
  String? coverText;
  if (controller.meta.isBook && effectiveIdx > 0) {
    coverText = controller.peekReaderPage(0)?.textContent;
    if (coverText == null || coverText.isEmpty) {
      try {
        coverText = controller.repository
            .getPage(controller.documentId, pageIndex: 0)
            .textContent;
      } catch (_) {}
    }
  }
  final initial = CitationMetadata.fromDocument(
    controller.meta,
    pageLabel: pageLabel,
    samplePageText: sampleText,
    coverPageText: coverText,
  );
  final wide = MediaQuery.sizeOf(context).width >= 600;
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    constraints: BoxConstraints(
      maxWidth: wide ? 560 : double.infinity,
      maxHeight: MediaQuery.sizeOf(context).height * 0.88,
    ),
    builder: (ctx) => _CitationSheetBody(
      controller: controller,
      initial: initial,
      quotedText: quotedText,
    ),
  );
}

class _CitationSheetBody extends StatefulWidget {
  const _CitationSheetBody({
    required this.controller,
    required this.initial,
    this.quotedText,
  });

  final EditorController controller;
  final CitationMetadata initial;
  final String? quotedText;

  @override
  State<_CitationSheetBody> createState() => _CitationSheetBodyState();
}

class _CitationSheetBodyState extends State<_CitationSheetBody> {
  CitationStyle _style = CitationStyle.bibtex;
  late final TextEditingController _authorCtrl;
  late final TextEditingController _yearCtrl;
  late final TextEditingController _pageCtrl;
  late final TextEditingController _doiCtrl;
  bool _copiedCitation = false;
  bool _copiedObsidian = false;
  bool _copyFailed = false;

  @override
  void initState() {
    super.initState();
    _authorCtrl = TextEditingController(text: widget.initial.author);
    _yearCtrl = TextEditingController(text: widget.initial.year);
    _pageCtrl = TextEditingController(text: widget.initial.pageLabel);
    _doiCtrl = TextEditingController(text: widget.initial.doi);
  }

  @override
  void dispose() {
    _authorCtrl.dispose();
    _yearCtrl.dispose();
    _pageCtrl.dispose();
    _doiCtrl.dispose();
    super.dispose();
  }

  void _onFieldEdited(String _) {
    setState(() {
      _copiedCitation = false;
      _copiedObsidian = false;
      _copyFailed = false;
    });
  }

  CitationMetadata get _currentMeta => widget.initial.copyWith(
    author: _authorCtrl.text,
    year: _yearCtrl.text,
    pageLabel: _pageCtrl.text,
    doi: _doiCtrl.text,
  );

  String get _formatted =>
      (widget.quotedText != null && widget.quotedText!.trim().isNotEmpty)
      ? formatQuotedCitation(widget.quotedText!, _currentMeta, _style)
      : formatCitation(_currentMeta, _style);

  Future<void> _copyCitation() async {
    final ok = await copyTextToClipboard(_formatted);
    if (!mounted) return;
    if (ok) unawaited(HapticFeedback.selectionClick());
    setState(() {
      _copiedCitation = ok;
      _copiedObsidian = false;
      _copyFailed = !ok;
    });
  }

  Future<void> _copyObsidianBundle() async {
    final ctrl = widget.controller;
    final pages = <ResearchPageInput>[];
    const maxNonEmptyPages = 80;
    for (var i = 0; i < ctrl.pages.length; i++) {
      if (pages.length >= maxNonEmptyPages) break;
      final summary = ctrl.pages[i];
      final cached = ctrl.peekReaderPage(i);
      final shouldLoad =
          summary.hasBody ||
          summary.annotationCount > 0 ||
          summary.isNotePage ||
          !ctrl.meta.isBook;
      if (cached == null && !shouldLoad) continue;
      PageModel? pageModel = cached;
      if (pageModel == null) {
        try {
          pageModel = ctrl.repository.getPage(ctrl.documentId, pageIndex: i);
        } catch (_) {}
      }
      if (pageModel == null) continue;
      final boxes = <String>[];
      for (final layer in pageModel.layers) {
        if (!layer.visible) continue;
        for (final el in layer.elements) {
          if (el is TextElement && el.markdown.trim().isNotEmpty) {
            boxes.add(el.markdown.trim());
          }
        }
      }
      final body = pageModel.body?.markdown ?? '';
      if (body.trim().isEmpty &&
          boxes.isEmpty &&
          summary.annotationCount == 0) {
        continue;
      }
      pages.add(
        ResearchPageInput(
          pageIndex: i,
          pageLabel: ctrl.pageLabelOrNumber(i),
          isNotePage: pageModel.isNotePage,
          bodyMarkdown: body,
          textBoxes: boxes,
          sourceExcerpt: pageModel.textContent,
          annotationCount: summary.annotationCount,
        ),
      );
    }

    final bookmarks = <({int pageIndex, String pageLabel, String label})>[];
    for (final b in ctrl.bookmarks) {
      final idx = ctrl.pages.indexWhere((p) => p.id == b.pageId);
      if (idx < 0) continue;
      bookmarks.add((
        pageIndex: idx,
        pageLabel: ctrl.pageLabelOrNumber(idx),
        label: b.label,
      ));
    }

    final md = buildObsidianResearchMarkdown(
      meta: ctrl.meta,
      citation: _currentMeta,
      pages: pages,
      bookmarks: bookmarks,
      citationStyle: _style,
    );
    final ok = await copyTextToClipboard(md);
    if (!mounted) return;
    if (ok) unawaited(HapticFeedback.selectionClick());
    setState(() {
      _copiedObsidian = ok;
      _copiedCitation = false;
      _copyFailed = !ok;
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;

    const styles = <(CitationStyle, String)>[
      (CitationStyle.bibtex, 'BibTeX'),
      (CitationStyle.apa7, 'APA 7'),
      (CitationStyle.mla9, 'MLA 9'),
      (CitationStyle.ieee, 'IEEE'),
      (CitationStyle.chicago, 'Chicago'),
    ];

    // Pin header + style chips above and action buttons below the scroll body
    // so style switching & copying remain 1-tap reachable even at 200% scale or
    // when the mobile soft keyboard is open!
    return Padding(
      key: const ValueKey('citation-sheet'),
      padding: EdgeInsets.fromLTRB(18, 0, 18, 14 + bottomInset),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.format_quote_rounded, color: scheme.primary),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  l10n.citationStudioTitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.35,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final (style, label) in styles) ...[
                    ChoiceChip(
                      key: ValueKey('citation-style-${style.name}'),
                      label: Text(label),
                      selected: _style == style,
                      showCheckmark: false,
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      onSelected: (_) => setState(() {
                        _style = style;
                        _copiedCitation = false;
                        _copyFailed = false;
                      }),
                    ),
                    const SizedBox(width: 6),
                  ],
                ],
              ),
            ),
          ),
          const SizedBox(height: 10),
          Flexible(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    key: const ValueKey('citation-preview-box'),
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: scheme.surfaceContainerHighest.withValues(
                        alpha: 0.55,
                      ),
                      borderRadius: BorderRadius.circular(MeowoRadius.md),
                      border: Border.all(
                        color: scheme.outlineVariant.withValues(alpha: 0.6),
                      ),
                    ),
                    child: SelectableText(
                      _formatted,
                      style: TextStyle(
                        fontFamily: _style == CitationStyle.bibtex
                            ? 'monospace'
                            : null,
                        fontSize: 13,
                        height: 1.45,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextField(
                          key: const ValueKey('citation-author-field'),
                          controller: _authorCtrl,
                          onChanged: _onFieldEdited,
                          decoration: InputDecoration(
                            labelText: l10n.citationAuthor,
                            isDense: true,
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: TextField(
                          key: const ValueKey('citation-year-field'),
                          controller: _yearCtrl,
                          keyboardType: TextInputType.number,
                          onChanged: _onFieldEdited,
                          decoration: InputDecoration(
                            labelText: l10n.citationYear,
                            isDense: true,
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          key: const ValueKey('citation-page-field'),
                          controller: _pageCtrl,
                          onChanged: _onFieldEdited,
                          decoration: InputDecoration(
                            labelText: l10n.citationPage,
                            isDense: true,
                            border: const OutlineInputBorder(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        flex: 2,
                        child: TextField(
                          key: const ValueKey('citation-doi-field'),
                          controller: _doiCtrl,
                          onChanged: _onFieldEdited,
                          decoration: const InputDecoration(
                            labelText: 'DOI',
                            hintText: '10.xxxx/...',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          if (_copyFailed) ...[
            const SizedBox(height: 8),
            Text(
              l10n.copyFailed,
              key: const ValueKey('citation-copy-error'),
              style: TextStyle(color: scheme.error, fontSize: 12),
            ),
          ],
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('citation-copy-obsidian-btn'),
                onPressed: () => unawaited(_copyObsidianBundle()),
                icon: Icon(
                  _copiedObsidian ? Icons.check_rounded : Icons.hub_outlined,
                  size: 18,
                ),
                label: Text(
                  _copiedObsidian ? l10n.copied : l10n.copyObsidianBundle,
                ),
              ),
              FilledButton.icon(
                key: const ValueKey('citation-copy-btn'),
                onPressed: () => unawaited(_copyCitation()),
                icon: Icon(
                  _copiedCitation ? Icons.check_rounded : Icons.copy_rounded,
                  size: 18,
                ),
                label: Text(_copiedCitation ? l10n.copied : l10n.copyCitation),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 1-Tap Mobile Reader↔Note Companion Peek Sheet for phones & narrow viewports
/// (`< 680dp`), letting readers stay on their book page while viewing &
/// appending deep-linked (`[[Book#pN]]`) notes to their companion Study Board.
Future<void> showMobileCompanionPeekSheet(
  BuildContext context, {
  required WorkspaceController workspace,
  required EditorController bookController,
  int? pageIndexOverride,
}) {
  final effectiveIdx = _resolveLivePageIndex(
    bookController,
    pageIndexOverride: pageIndexOverride,
  );
  final boardSuffix = context.l10n.studyBoardSuffix;
  return showModalBottomSheet<void>(
    context: context,
    useSafeArea: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _MobileCompanionPeekSheet(
      workspace: workspace,
      bookController: bookController,
      pageIndex: effectiveIdx,
      boardSuffix: boardSuffix,
    ),
  );
}

class _MobileCompanionPeekSheet extends StatefulWidget {
  const _MobileCompanionPeekSheet({
    required this.workspace,
    required this.bookController,
    required this.pageIndex,
    required this.boardSuffix,
  });

  final WorkspaceController workspace;
  final EditorController bookController;
  final int pageIndex;
  final String boardSuffix;

  @override
  State<_MobileCompanionPeekSheet> createState() =>
      _MobileCompanionPeekSheetState();
}

class _MobileCompanionPeekSheetState extends State<_MobileCompanionPeekSheet> {
  final TextEditingController _composer = TextEditingController();
  bool _saving = false;
  String? _errorMessage;
  String? _companionDocId;
  String? _companionTitle;
  List<String> _recentCards = const [];

  @override
  void initState() {
    super.initState();
    _loadCompanionSnapshot();
  }

  @override
  void dispose() {
    _composer.dispose();
    super.dispose();
  }

  void _extractCardsFromPage(PageModel page) {
    final cards = <String>[];
    if (page.body != null && page.body!.markdown.trim().isNotEmpty) {
      cards.add(page.body!.markdown.trim());
    }
    outer:
    for (final layer in page.layers) {
      if (!layer.visible) continue;
      for (final el in layer.elements.reversed) {
        if (el is TextElement && el.markdown.trim().isNotEmpty) {
          cards.add(el.markdown.trim());
          if (cards.length >= 20) break outer;
        }
      }
    }
    _recentCards = List.unmodifiable(cards);
  }

  void _loadCompanionSnapshot({EditorController? preferredBoard}) {
    if (preferredBoard != null && !preferredBoard.isDisposed) {
      _companionDocId = preferredBoard.documentId;
      _companionTitle = preferredBoard.meta.title;
      final page = preferredBoard.page;
      if (page != null) {
        _extractCardsFromPage(page);
        return;
      }
    }

    final ws = widget.workspace;
    final book = widget.bookController;
    final rawBase = book.meta.title.trim().isEmpty
        ? 'Notes'
        : book.meta.title.trim();
    final canonicalTitle = '$rawBase — ${widget.boardSuffix}';
    final canonicalLower = canonicalTitle.toLowerCase();
    final prefixLower = '$rawBase —'.toLowerCase();

    // 1. Check active split-screen companion or open tabs first (instant, zero race).
    EditorController? openBoard = ws.companionTabFor(book);
    if (openBoard != null &&
        (openBoard.isDisposed ||
            openBoard.meta.isBook ||
            openBoard.documentId == book.documentId)) {
      openBoard = null;
    }
    openBoard ??= ws.tabs.where((t) {
      if (t.isDisposed || t.meta.isBook || t.documentId == book.documentId) {
        return false;
      }
      final lower = t.meta.title.trim().toLowerCase();
      return lower == canonicalLower || lower.startsWith(prefixLower);
    }).firstOrNull;

    if (openBoard != null && openBoard.page != null) {
      _companionDocId = openBoard.documentId;
      _companionTitle = openBoard.meta.title;
      _extractCardsFromPage(openBoard.page!);
      return;
    }

    // 2. Fall back to workspace catalog: exact canonical title first, then `base —`.
    DocumentSummary? found;
    DocumentSummary? prefixMatch;
    for (final doc in ws.allActiveDocuments) {
      if (doc.id == book.documentId || doc.kind == DocumentKind.book) continue;
      final lower = doc.title.trim().toLowerCase();
      if (lower == canonicalLower) {
        found = doc;
        break;
      }
      if (prefixMatch == null && lower.startsWith(prefixLower)) {
        prefixMatch = doc;
      }
    }
    found ??= prefixMatch;
    if (found == null) {
      _companionDocId = null;
      _companionTitle = null;
      _recentCards = const [];
      return;
    }
    _companionDocId = found.id;
    _companionTitle = found.title;
    try {
      final page = ws.repository.getPage(found.id, pageIndex: 0);
      _extractCardsFromPage(page);
    } catch (_) {
      _recentCards = const [];
    }
  }

  Future<void> _submitQuickNote() async {
    final text = _composer.text.trim();
    if (text.isEmpty || _saving || widget.workspace.readOnly) return;
    setState(() {
      _saving = true;
      _errorMessage = null;
    });
    try {
      final book = widget.bookController;
      // Pass real viewport width only when Split Screen is already open (so an
      // active companion pane is reused), otherwise pass 360.0 to stay cleanly
      // on the Book page without forcing a split!
      final effectiveWidth = widget.workspace.isSplitScreen
          ? MediaQuery.sizeOf(context).width
          : 360.0;
      final pinned = await widget.workspace.pinExcerptToStudyBoard(
        sourceDocId: book.documentId,
        sourceTitle: book.meta.title,
        sourcePageIndex: widget.pageIndex,
        excerpt: text,
        viewportWidth: effectiveWidth,
        isInfiniteSource: book.meta.isInfinite,
        boardSuffix: widget.boardSuffix,
      );
      if (!mounted) return;
      if (pinned == null) {
        // Never discard user input or fake "saved" when pinning did not commit!
        setState(() => _errorMessage = context.l10n.errorGeneric);
        return;
      }
      _composer.clear();
      unawaited(HapticFeedback.selectionClick());
      setState(() {
        _errorMessage = null;
        _loadCompanionSnapshot(preferredBoard: pinned.board);
      });
    } catch (error) {
      if (!mounted) return;
      setState(() => _errorMessage = describeError(context.l10n, error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _openFullBoard(BuildContext sheetContext) async {
    final id = _companionDocId;
    if (id == null) return;
    final messenger = ScaffoldMessenger.maybeOf(sheetContext);
    final l10n = sheetContext.l10n;
    Navigator.of(sheetContext).pop();
    try {
      await widget.workspace.openDocument(id);
    } catch (error) {
      messenger
        ?..hideCurrentSnackBar()
        ..showSnackBar(SnackBar(content: Text(describeError(l10n, error))));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final pageLabel = widget.bookController.pageLabelOrNumber(widget.pageIndex);

    return Padding(
      padding: EdgeInsets.only(bottom: bottomInset),
      child: DraggableScrollableSheet(
        initialChildSize: 0.56,
        minChildSize: 0.34,
        maxChildSize: 0.90,
        expand: false,
        builder: (context, scrollController) {
          return Material(
            key: const ValueKey('mobile-companion-peek-sheet'),
            color: MeowoSurface.cardColor(scheme),
            borderRadius: const BorderRadius.vertical(
              top: Radius.circular(MeowoRadius.xl),
            ),
            elevation: 10,
            child: Column(
              children: [
                const MeowoSheetHandle(),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 10, 8),
                  child: Row(
                    children: [
                      Icon(
                        Icons.sticky_note_2_outlined,
                        size: 20,
                        color: scheme.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              _companionTitle ?? l10n.companionPeekTitle,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.titleSmall
                                  ?.copyWith(fontWeight: FontWeight.w700),
                            ),
                            Text(
                              '${widget.bookController.meta.title} · p. $pageLabel',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MeowoType.captionStyle(
                                scheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (_companionDocId != null)
                        TextButton(
                          key: const ValueKey('companion-peek-open-full'),
                          onPressed: () => unawaited(_openFullBoard(context)),
                          child: Text(l10n.companionPeekOpenFull),
                        ),
                    ],
                  ),
                ),
                Divider(height: 1, color: MeowoSurface.dividerColor(scheme)),
                Expanded(
                  child: _recentCards.isEmpty
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Text(
                              widget.workspace.readOnly
                                  ? l10n.readOnlyBanner
                                  : l10n.companionPeekEmpty,
                              textAlign: TextAlign.center,
                              style: MeowoType.captionStyle(
                                scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        )
                      : ListView.separated(
                          controller: scrollController,
                          padding: const EdgeInsets.all(14),
                          itemCount: _recentCards.length,
                          separatorBuilder: (_, _) => const SizedBox(height: 8),
                          itemBuilder: (context, idx) {
                            return Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: scheme.surfaceContainerHigh.withValues(
                                  alpha: 0.7,
                                ),
                                borderRadius: BorderRadius.circular(
                                  MeowoRadius.md,
                                ),
                                border: Border.all(
                                  color: scheme.outlineVariant.withValues(
                                    alpha: 0.45,
                                  ),
                                ),
                              ),
                              child: SelectableText(
                                _recentCards[idx],
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                            );
                          },
                        ),
                ),
                if (_errorMessage != null)
                  Container(
                    key: const ValueKey('companion-peek-error'),
                    width: double.infinity,
                    color: scheme.errorContainer,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 6,
                    ),
                    child: Text(
                      _errorMessage!,
                      style: TextStyle(
                        color: scheme.onErrorContainer,
                        fontSize: 12,
                      ),
                    ),
                  ),
                if (!widget.workspace.readOnly) ...[
                  Divider(height: 1, color: MeowoSurface.dividerColor(scheme)),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                    child: Row(
                      children: [
                        Expanded(
                          child: TextField(
                            key: const ValueKey('companion-peek-input'),
                            controller: _composer,
                            minLines: 1,
                            maxLines: 3,
                            textInputAction: TextInputAction.send,
                            onSubmitted: (_) => unawaited(_submitQuickNote()),
                            decoration: InputDecoration(
                              hintText: l10n.companionPeekInputHint(pageLabel),
                              isDense: true,
                              filled: true,
                              fillColor: scheme.surfaceContainerHighest
                                  .withValues(alpha: 0.55),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(20),
                                borderSide: BorderSide.none,
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        IconButton.filled(
                          key: const ValueKey('companion-peek-send'),
                          tooltip: l10n.companionPeekSave,
                          onPressed: _saving
                              ? null
                              : () => unawaited(_submitQuickNote()),
                          icon: _saving
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(
                                  Icons.arrow_upward_rounded,
                                  size: 18,
                                ),
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          );
        },
      ),
    );
  }
}
