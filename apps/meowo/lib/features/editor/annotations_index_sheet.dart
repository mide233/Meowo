part of 'reader_sheets.dart';

// Unified Annotations Index (Highlights, Text Notes, Ink Summary)
// ---------------------------------------------------------------------------

class _PageAnnotationDigest {
  const _PageAnnotationDigest({
    required this.pageIndex,
    required this.pageId,
    required this.highlightColors,
    required this.highlightCount,
    required this.inkCount,
    required this.textSnippets,
    required this.fullTextNotes,
    required this.bodySnippet,
    required this.fullBodyNote,
    this.harvestedHighlights = const [],
    this.harvestedClozes = const [],
  });

  final int pageIndex;
  final String pageId;
  final List<Color> highlightColors;
  final int highlightCount;
  final int inkCount;
  final List<String> textSnippets;
  final List<String> fullTextNotes;
  final String? bodySnippet;
  final String? fullBodyNote;
  final List<HarvestedHighlight> harvestedHighlights;
  final List<HarvestedFlashcardDraft> harvestedClozes;

  bool get isEmpty =>
      highlightCount == 0 &&
      inkCount == 0 &&
      textSnippets.isEmpty &&
      harvestedHighlights.isEmpty &&
      harvestedClozes.isEmpty &&
      (bodySnippet == null || bodySnippet!.isEmpty);
}

List<MindmapExcerptInput> _excerptsFromDigests(
  EditorController controller,
  List<_PageAnnotationDigest> entries,
) {
  final excerpts = <MindmapExcerptInput>[];
  for (final entry in entries) {
    final pageLabel = controller.pageLabelOrNumber(entry.pageIndex);
    for (final h in entry.harvestedHighlights) {
      if (h.text.trim().isNotEmpty) {
        excerpts.add(
          MindmapExcerptInput(
            pageIndex: entry.pageIndex,
            pageLabel: pageLabel,
            text: h.text.trim(),
            accentColor: h.color,
          ),
        );
      }
    }
    for (final c in entry.harvestedClozes) {
      final raw = c.sourceRef.excerpt?.trim() ?? '';
      if (raw.isNotEmpty) {
        excerpts.add(
          MindmapExcerptInput(
            pageIndex: entry.pageIndex,
            pageLabel: pageLabel,
            text: raw,
            accentColor: c.color,
          ),
        );
      }
    }
    for (final note in entry.fullTextNotes) {
      if (note.trim().isNotEmpty) {
        excerpts.add(
          MindmapExcerptInput(
            pageIndex: entry.pageIndex,
            pageLabel: pageLabel,
            text: note.trim(),
            isNote: true,
          ),
        );
      }
    }
    if (entry.fullBodyNote != null && entry.fullBodyNote!.trim().isNotEmpty) {
      excerpts.add(
        MindmapExcerptInput(
          pageIndex: entry.pageIndex,
          pageLabel: pageLabel,
          text: entry.fullBodyNote!.trim(),
          isNote: true,
        ),
      );
    }
  }
  return excerpts;
}

/// Scans up to 80 annotated pages of [controller] to collect untruncated
/// highlights, study-tape excerpts, and margin notes for Mindmap synthesis.
Future<List<MindmapExcerptInput>> collectBookMindmapExcerpts(
  EditorController controller,
) async {
  if (controller.isDisposed || !controller.meta.isBook) return const [];
  final pages = List<PageSummary>.of(controller.pages);
  final activePage = controller.page;
  final candidateIndexes = <int>[];
  for (var i = 0; i < pages.length; i++) {
    final p = pages[i];
    if (p.annotationCount > 0 || p.id == activePage?.id) {
      candidateIndexes.add(i);
    }
  }
  final bounded = candidateIndexes.length > 80
      ? candidateIndexes.sublist(0, 80)
      : candidateIndexes;
  final digests = <_PageAnnotationDigest>[];
  for (final idx in bounded) {
    if (controller.isDisposed) return const [];
    final summary = pages[idx];
    PageModel? model;
    if (activePage != null &&
        idx == controller.pageIndex &&
        activePage.id == summary.id) {
      model = activePage;
    } else {
      model = controller.peekReaderPage(idx);
    }
    if (model == null) {
      try {
        model = await controller.loadReaderPageModel(
          idx,
          shouldLoad: () => !controller.isDisposed,
        );
      } catch (_) {
        model = null;
      }
    }
    if (model == null || controller.isDisposed) continue;
    if (!model.isNotePage &&
        _AnnotationsIndexSheetState._pageNeedsTextHarvest(model) &&
        controller.readerTextLinesForDocumentPage(idx).isEmpty) {
      try {
        await controller.ensureReaderTextLinesForPageIndex(idx);
      } catch (_) {}
    }
    if (controller.isDisposed) return const [];
    final digest = _AnnotationsIndexSheetState._digestPage(
      controller,
      idx,
      model,
    );
    if (!digest.isEmpty) digests.add(digest);
  }
  digests.sort((a, b) => a.pageIndex.compareTo(b.pageIndex));
  return _excerptsFromDigests(controller, digests);
}

typedef SynthesizeMindmapCallback =
    Future<void> Function({
      required List<MindmapExcerptInput> excerpts,
      required bool populatedChaptersOnly,
    });

class AnnotationsIndexSheet extends StatefulWidget {
  const AnnotationsIndexSheet({
    super.key,
    required this.controller,
    this.embedded = true,
    this.keepOpenOnNavigate = false,
    this.onSelectPage,
    this.onSynthesizeMindmap,
  });

  final EditorController controller;
  final bool embedded;
  final bool keepOpenOnNavigate;
  final ValueChanged<int>? onSelectPage;
  final SynthesizeMindmapCallback? onSynthesizeMindmap;

  @override
  State<AnnotationsIndexSheet> createState() => _AnnotationsIndexSheetState();
}

class _AnnotationsIndexSheetState extends State<AnnotationsIndexSheet> {
  final Map<String, _PageAnnotationDigest> _digests = {};
  int _scanGeneration = 0;
  bool _scanning = false;
  bool _copied = false;
  bool _copying = false;
  bool _synthesizing = false;
  bool _disposed = false;
  int _lastPagesSignature = 0;

  EditorController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    controller.addListener(_onControllerChanged);
    _scheduleScan();
  }

  @override
  void didUpdateWidget(covariant AnnotationsIndexSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      controller.addListener(_onControllerChanged);
      _digests.clear();
      _copied = false;
      _lastPagesSignature = 0;
      _scheduleScan();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    controller.removeListener(_onControllerChanged);
    super.dispose();
  }

  int _computeSignature() {
    final pages = controller.pages;
    final activePage = controller.page;
    var hash = pages.length;
    for (var i = 0; i < pages.length; i++) {
      final p = pages[i];
      if (p.annotationCount > 0 || p.id == activePage?.id) {
        hash = Object.hash(hash, p.id, p.annotationCount);
      }
    }
    if (activePage != null) {
      hash = Object.hash(hash, identityHashCode(activePage));
      if (controller.meta.isBook && !activePage.isNotePage) {
        final lines = controller.readerTextLinesForDocumentPage(
          controller.pageIndex,
        );
        hash = Object.hash(hash, lines.length);
      }
    }
    return hash;
  }

  void _onControllerChanged() {
    if (_disposed || !mounted) return;
    final sig = _computeSignature();
    if (sig != _lastPagesSignature) {
      _copied = false;
      _scheduleScan();
    }
  }

  static _PageAnnotationDigest _digestPage(
    EditorController controller,
    int pageIndex,
    PageModel page,
  ) {
    final highlightColors = <Color>[];
    var highlightCount = 0;
    var inkCount = 0;
    final textSnippets = <String>[];
    final fullTextNotes = <String>[];
    for (final layer in page.layers) {
      if (!layer.visible) continue;
      for (final element in layer.elements) {
        if (element is StrokeElement) {
          if (element.highlighter) {
            highlightCount++;
            if (!highlightColors.contains(element.color) &&
                highlightColors.length < 4) {
              highlightColors.add(element.color);
            }
          } else {
            inkCount++;
          }
        } else if (element is TextElement) {
          final rawFull = element.markdown.trim();
          final cleaned = rawFull.replaceAll(RegExp(r'\s+'), ' ').trim();
          if (cleaned.isNotEmpty) {
            textSnippets.add(
              cleaned.length > 140 ? '${cleaned.substring(0, 140)}…' : cleaned,
            );
            fullTextNotes.add(
              rawFull.length > 2000 ? '${rawFull.substring(0, 2000)}…' : rawFull,
            );
          }
        }
      }
    }
    final rawBodyFull = page.body?.markdown.trim();
    final rawBody = rawBodyFull?.replaceAll(RegExp(r'\s+'), ' ').trim();
    final bodySnippet = (rawBody != null && rawBody.isNotEmpty)
        ? (rawBody.length > 140 ? '${rawBody.substring(0, 140)}…' : rawBody)
        : null;
    final fullBodyNote = (rawBodyFull != null && rawBodyFull.isNotEmpty)
        ? (rawBodyFull.length > 2000
              ? '${rawBodyFull.substring(0, 2000)}…'
              : rawBodyFull)
        : null;
    var harvestedHighlights = const <HarvestedHighlight>[];
    var harvestedClozes = const <HarvestedFlashcardDraft>[];
    if (controller.meta.isBook && !page.isNotePage) {
      final lines = controller.readerTextLinesForDocumentPage(pageIndex);
      if (lines.isNotEmpty) {
        final label = controller.pageLabelOrNumber(pageIndex);
        harvestedHighlights = harvestHighlightedPassages(
          page: page,
          lines: lines,
          documentId: controller.documentId,
          documentTitle: controller.meta.title,
          pageIndex: pageIndex,
          pageLabel: label,
        );
        harvestedClozes = harvestStudyTapeClozes(
          page: page,
          lines: lines,
          documentId: controller.documentId,
          documentTitle: controller.meta.title,
          pageIndex: pageIndex,
          pageLabel: label,
        );
      }
    }
    return _PageAnnotationDigest(
      pageIndex: pageIndex,
      pageId: page.id,
      highlightColors: highlightColors,
      highlightCount: highlightCount,
      inkCount: inkCount,
      textSnippets: textSnippets,
      fullTextNotes: fullTextNotes,
      bodySnippet: bodySnippet,
      fullBodyNote: fullBodyNote,
      harvestedHighlights: harvestedHighlights,
      harvestedClozes: harvestedClozes,
    );
  }

  static bool _pageNeedsTextHarvest(PageModel page) {
    for (final layer in page.layers) {
      if (!layer.visible) continue;
      for (final el in layer.elements) {
        if (el is StrokeElement &&
            (el.highlighter || el.brush == BrushKind.tape)) {
          return true;
        }
      }
    }
    return false;
  }

  void _scheduleScan() {
    if (_disposed || controller.isDisposed) return;
    _lastPagesSignature = _computeSignature();
    final gen = ++_scanGeneration;
    final activeController = controller;
    final pages = List<PageSummary>.of(activeController.pages);
    final candidateIndexes = <int>[];
    final currentPage = activeController.page;
    for (var i = 0; i < pages.length; i++) {
      final p = pages[i];
      if (p.annotationCount > 0 || p.id == currentPage?.id) {
        candidateIndexes.add(i);
      }
    }
    // Cap scan to first 120 annotated pages to keep memory & I/O strictly bounded.
    final bounded = candidateIndexes.length > 120
        ? candidateIndexes.sublist(0, 120)
        : candidateIndexes;
    // Immediately digest the in-memory active page so the UI feels instant.
    final nextDigests = <String, _PageAnnotationDigest>{};
    final needsTextLoad = <int, PageModel>{};
    if (currentPage != null) {
      final idx = activeController.pageIndex;
      if (idx >= 0 && idx < pages.length && pages[idx].id == currentPage.id) {
        final d = _digestPage(activeController, idx, currentPage);
        if (!d.isEmpty) nextDigests[currentPage.id] = d;
        if (activeController.meta.isBook &&
            !currentPage.isNotePage &&
            _pageNeedsTextHarvest(currentPage) &&
            activeController.readerTextLinesForDocumentPage(idx).isEmpty) {
          needsTextLoad[idx] = currentPage;
        }
      }
    }
    for (final idx in bounded) {
      final summary = pages[idx];
      if (nextDigests.containsKey(summary.id)) continue;
      final peeked = activeController.peekReaderPage(idx);
      if (peeked != null && peeked.id == summary.id) {
        final d = _digestPage(activeController, idx, peeked);
        if (!d.isEmpty) nextDigests[summary.id] = d;
        if (activeController.meta.isBook &&
            !peeked.isNotePage &&
            _pageNeedsTextHarvest(peeked) &&
            activeController.readerTextLinesForDocumentPage(idx).isEmpty) {
          needsTextLoad[idx] = peeked;
        }
      }
    }
    setState(() {
      _digests
        ..clear()
        ..addAll(nextDigests);
      _scanning =
          needsTextLoad.isNotEmpty ||
          bounded.any((idx) => !nextDigests.containsKey(pages[idx].id));
    });
    if (!_scanning) return;

    unawaited(() async {
      for (final idx in bounded) {
        if (_disposed ||
            !mounted ||
            gen != _scanGeneration ||
            !identical(controller, activeController) ||
            activeController.isDisposed) {
          return;
        }
        final summary = pages[idx];
        PageModel? model = needsTextLoad[idx];
        final alreadyDigested = _digests.containsKey(summary.id);
        if (alreadyDigested && model == null) continue;
        if (model == null) {
          try {
            model = await activeController.loadReaderPageModel(
              idx,
              shouldLoad: () =>
                  mounted &&
                  !_disposed &&
                  gen == _scanGeneration &&
                  identical(controller, activeController),
            );
          } catch (_) {
            model = null;
          }
        }
        if (_disposed ||
            !mounted ||
            gen != _scanGeneration ||
            !identical(controller, activeController)) {
          return;
        }
        if (model != null && model.id == summary.id) {
          if (activeController.meta.isBook &&
              !model.isNotePage &&
              _pageNeedsTextHarvest(model) &&
              activeController.readerTextLinesForDocumentPage(idx).isEmpty) {
            try {
              await activeController.ensureReaderTextLinesForPageIndex(idx);
            } catch (_) {}
            if (_disposed ||
                !mounted ||
                gen != _scanGeneration ||
                !identical(controller, activeController)) {
              return;
            }
          }
          final d = _digestPage(activeController, idx, model);
          if (!d.isEmpty) {
            setState(() => _digests[summary.id] = d);
          }
        }
      }
      if (!_disposed && mounted && gen == _scanGeneration) {
        setState(() => _scanning = false);
      }
    }());
  }

  List<_PageAnnotationDigest> _orderedDigests() {
    final pages = controller.pages;
    final list = <_PageAnnotationDigest>[];
    for (var i = 0; i < pages.length; i++) {
      final d = _digests[pages[i].id];
      if (d != null && !d.isEmpty) {
        list.add(
          _PageAnnotationDigest(
            pageIndex: i,
            pageId: d.pageId,
            highlightColors: d.highlightColors,
            highlightCount: d.highlightCount,
            inkCount: d.inkCount,
            textSnippets: d.textSnippets,
            fullTextNotes: d.fullTextNotes,
            bodySnippet: d.bodySnippet,
            fullBodyNote: d.fullBodyNote,
            harvestedHighlights: d.harvestedHighlights,
            harvestedClozes: d.harvestedClozes,
          ),
        );
      }
    }
    return list;
  }

  String _buildMarkdown(
    AppLocalizations l10n,
    List<_PageAnnotationDigest> entries,
  ) {
    if (entries.isEmpty) return '';
    final title = controller.meta.title.trim().isEmpty
        ? l10n.untitled
        : controller.meta.title.trim();
    final buf = StringBuffer('# $title — ${l10n.navTabAnnotations}\n');
    for (final entry in entries) {
      final token = controller.pageLabelOrNumber(entry.pageIndex);
      buf.writeln('\n## p.$token');
      if (entry.bodySnippet != null && entry.bodySnippet!.isNotEmpty) {
        buf.writeln(entry.bodySnippet);
      }
      for (final h in entry.harvestedHighlights) {
        buf.writeln('> ${h.text}');
      }
      for (final snippet in entry.textSnippets) {
        buf.writeln('- $snippet');
      }
      if (entry.highlightCount > 0 || entry.inkCount > 0) {
        final parts = <String>[];
        if (entry.highlightCount > 0) {
          parts.add('${entry.highlightCount} highlight(s)');
        }
        if (entry.inkCount > 0) {
          parts.add('${entry.inkCount} ink stroke(s)');
        }
        buf.writeln('_${parts.join(' · ')}_');
      }
    }
    return buf.toString().trimRight();
  }

  Future<void> _copyMarkdown(List<_PageAnnotationDigest> entries) async {
    if (_copying || entries.isEmpty) return;
    final md = _buildMarkdown(context.l10n, entries);
    if (md.isEmpty) return;
    setState(() => _copying = true);
    final ok = await copyTextToClipboard(md);
    if (!mounted || _disposed) return;
    setState(() {
      _copying = false;
      _copied = ok;
    });
    showReaderSnack(
      context,
      ok ? context.l10n.copied : context.l10n.copyFailed,
    );
  }

  Future<void> _openSynthesizeMindmap(
    List<_PageAnnotationDigest> entries,
  ) async {
    final cb = widget.onSynthesizeMindmap;
    if (_synthesizing ||
        _scanning ||
        cb == null ||
        controller.readOnly ||
        !controller.meta.isBook) {
      return;
    }
    setState(() => _synthesizing = true);
    try {
      final excerpts = _excerptsFromDigests(controller, entries);
      await controller.loadReaderInfo();
      if (!mounted || controller.isDisposed) return;
      final outlineCount = countMindmapOutlineNodes(
        controller.readerInfo?.outline ?? const [],
      );
      final populatedOnly = await showMeowoDialog<bool>(
        context: context,
        builder: (_) => _SynthesizeMindmapDialog(
          chapterCount: outlineCount,
          excerptCount: excerpts.length,
          initialPopulatedOnly: excerpts.isNotEmpty && outlineCount > 0,
        ),
      );
      if (populatedOnly == null || !mounted || controller.isDisposed) return;
      await cb(excerpts: excerpts, populatedChaptersOnly: populatedOnly);
    } finally {
      if (mounted) setState(() => _synthesizing = false);
    }
  }

  Future<void> _openHarvestFlashcards(
    List<_PageAnnotationDigest> entries,
  ) async {
    if (controller.readOnly) return;
    final l10n = context.l10n;
    final drafts = <HarvestedFlashcardDraft>[];
    for (final entry in entries) {
      drafts.addAll(entry.harvestedClozes);
      for (var i = 0; i < entry.harvestedHighlights.length; i++) {
        final h = entry.harvestedHighlights[i];
        drafts.add(
          HarvestedFlashcardDraft(
            id: 'hl-${entry.pageIndex}-$i',
            pageIndex: h.pageIndex,
            pageLabel: h.pageLabel,
            frontPrompt:
                '${controller.meta.title} (p.${h.pageLabel}) — Key quote:',
            backAnswer: '> ${h.text}',
            fromStudyTape: false,
            color: h.color,
            sourceRef: h.sourceRef,
          ),
        );
      }
    }
    if (drafts.isEmpty) {
      showReaderSnack(context, l10n.harvestEmpty);
      return;
    }
    final picked = await showMeowoDialog<List<HarvestedFlashcardDraft>>(
      context: context,
      builder: (_) => _HarvestFlashcardsDialog(drafts: drafts),
    );
    if (picked == null || picked.isEmpty || !mounted) return;
    var created = 0;
    Object? lastError;
    final deck = truncateUtf8(controller.meta.title.trim(), 64);
    for (final d in picked) {
      try {
        controller.repository.createFlashcard(
          frontMarkdown: truncateUtf8(d.frontPrompt, 32000),
          backMarkdown: truncateUtf8(d.backAnswer, 64000),
          deck: deck,
          sourceRef: d.sourceRef,
        );
        created++;
      } catch (e) {
        lastError = e;
      }
    }
    if (!mounted) return;
    showReaderSnack(
      context,
      created == 0 && lastError != null
          ? describeError(l10n, lastError)
          : l10n.harvestCreatedCount(created),
    );
  }

  void _jumpToPage(int pageIndex) {
    if (widget.onSelectPage != null) {
      widget.onSelectPage!(pageIndex);
      if (!widget.keepOpenOnNavigate && mounted) {
        Navigator.of(context).maybePop(pageIndex);
      }
    } else {
      Navigator.of(context).pop(pageIndex);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final entries = _orderedDigests();

    return Column(
      key: const ValueKey('annotations-index-sheet'),
      children: [
        if (_scanning)
          const LinearProgressIndicator(minHeight: 2),
        Expanded(
          child: entries.isEmpty && !_scanning
              ? _centeredState(
                  icon: Icons.draw_outlined,
                  iconColor: scheme.outline,
                  title: l10n.annotationsEmptyTitle,
                  body: l10n.annotationsEmptyBody,
                )
              : ListView.separated(
                  key: const ValueKey('annotations-index-list'),
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  itemCount: entries.length,
                  separatorBuilder: (_, _) =>
                      const Divider(height: 1, indent: 16),
                  itemBuilder: (context, index) {
                    final entry = entries[index];
                    final pageToken = controller.pageLabelOrNumber(
                      entry.pageIndex,
                    );
                    final isCurrent = entry.pageIndex == controller.pageIndex;
                    final highlightQuote = entry.harvestedHighlights.isNotEmpty
                        ? entry.harvestedHighlights.first
                        : null;
                    final noteSnippet = entry.textSnippets.isNotEmpty
                        ? entry.textSnippets.first
                        : (entry.bodySnippet ?? '');
                    return ListTile(
                      key: ValueKey('annotation-page-${entry.pageId}'),
                      selected: isCurrent,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 4,
                      ),
                      title: Row(
                        children: [
                          Flexible(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 7,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: isCurrent
                                    ? scheme.primaryContainer
                                    : scheme.surfaceContainerHigh,
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                'p.$pageToken',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .labelSmall
                                    ?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      color: isCurrent
                                          ? scheme.onPrimaryContainer
                                          : scheme.onSurfaceVariant,
                                    ),
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          for (final c in entry.highlightColors) ...[
                            Container(
                              width: 10,
                              height: 10,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: c,
                                border: Border.all(
                                  color: scheme.outlineVariant,
                                  width: 0.8,
                                ),
                              ),
                            ),
                            const SizedBox(width: 4),
                          ],
                          const SizedBox(width: 4),
                          if (entry.highlightCount > 0)
                            Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.border_color_outlined,
                                    size: 13,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 2),
                                  Text(
                                    '${entry.highlightCount}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                          if (entry.inkCount > 0)
                            Padding(
                              padding: const EdgeInsets.only(left: 6),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.edit_outlined,
                                    size: 13,
                                    color: scheme.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 2),
                                  Text(
                                    '${entry.inkCount}',
                                    style: Theme.of(context)
                                        .textTheme
                                        .labelSmall
                                        ?.copyWith(
                                          color: scheme.onSurfaceVariant,
                                        ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                      subtitle: (highlightQuote != null ||
                              noteSnippet.isNotEmpty)
                          ? Padding(
                              padding: const EdgeInsets.only(top: 5),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (highlightQuote != null)
                                    Container(
                                      margin: EdgeInsets.only(
                                        bottom: noteSnippet.isNotEmpty ? 4 : 0,
                                      ),
                                      padding: const EdgeInsets.only(left: 7),
                                      decoration: BoxDecoration(
                                        border: Border(
                                          left: BorderSide(
                                            color: highlightQuote.color,
                                            width: 2.5,
                                          ),
                                        ),
                                      ),
                                      child: Text(
                                        highlightQuote.text,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodySmall
                                            ?.copyWith(
                                              color: scheme.onSurfaceVariant,
                                            ),
                                      ),
                                    ),
                                  if (noteSnippet.isNotEmpty)
                                    Text(
                                      noteSnippet,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(context)
                                          .textTheme
                                          .bodySmall,
                                    ),
                                ],
                              ),
                            )
                          : null,
                      onTap: () => _jumpToPage(entry.pageIndex),
                    );
                  },
                ),
        ),
        if (entries.isNotEmpty)
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (controller.meta.isBook &&
                      !controller.readOnly &&
                      widget.onSynthesizeMindmap != null) ...[
                    FilledButton.icon(
                      key: const ValueKey('annotations-synthesize-mindmap'),
                      onPressed: (_scanning || _synthesizing)
                          ? null
                          : () => unawaited(_openSynthesizeMindmap(entries)),
                      icon: _scanning
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.account_tree_outlined, size: 17),
                      label: Text(
                        l10n.synthesizeMindmap,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(height: 6),
                  ],
                  if (controller.meta.isBook && !controller.readOnly)
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            key: const ValueKey('annotations-harvest-flashcards'),
                            onPressed: _scanning
                                ? null
                                : () => unawaited(_openHarvestFlashcards(entries)),
                            icon: const Icon(Icons.style_outlined, size: 16),
                            label: Text(
                              l10n.harvestFlashcards,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: FilledButton.tonalIcon(
                            key: const ValueKey('annotations-copy-markdown'),
                            onPressed:
                                _copying ? null : () => _copyMarkdown(entries),
                            icon: const Icon(Icons.copy_all_outlined, size: 16),
                            label: Text(
                              _copied
                                  ? l10n.copied
                                  : l10n.copyAnnotationsMarkdown,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ),
                      ],
                    )
                  else
                    FilledButton.tonalIcon(
                      key: const ValueKey('annotations-copy-markdown'),
                      onPressed: _copying ? null : () => _copyMarkdown(entries),
                      icon: const Icon(Icons.copy_all_outlined, size: 17),
                      label: Text(
                        _copied ? l10n.copied : l10n.copyAnnotationsMarkdown,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _SynthesizeMindmapDialog extends StatefulWidget {
  const _SynthesizeMindmapDialog({
    required this.chapterCount,
    required this.excerptCount,
    required this.initialPopulatedOnly,
  });

  final int chapterCount;
  final int excerptCount;
  final bool initialPopulatedOnly;

  @override
  State<_SynthesizeMindmapDialog> createState() =>
      _SynthesizeMindmapDialogState();
}

class _SynthesizeMindmapDialogState extends State<_SynthesizeMindmapDialog> {
  late bool _populatedOnly = widget.initialPopulatedOnly;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final isEmpty = widget.chapterCount == 0 && widget.excerptCount == 0;
    final canTogglePopulated =
        widget.chapterCount > 0 && widget.excerptCount > 0;
    final summaryText = isEmpty
        ? l10n.synthesizeMindmapEmptyNotice
        : (widget.chapterCount == 0
              ? l10n.synthesizeMindmapPageGroupedSummary(widget.excerptCount)
              : l10n.synthesizeMindmapSummary(
                  widget.chapterCount,
                  widget.excerptCount,
                ));
    return AlertDialog(
      key: const ValueKey('synthesize-mindmap-dialog'),
      scrollable: true,
      title: Text(l10n.synthesizeMindmapTitle),
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              summaryText,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                color: isEmpty ? scheme.error : scheme.onSurfaceVariant,
              ),
            ),
            if (canTogglePopulated) ...[
              const SizedBox(height: 12),
              SwitchListTile.adaptive(
                key: const ValueKey('mindmap-populated-only-switch'),
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.synthesizeMindmapPopulatedOnly),
                subtitle: Text(
                  l10n.synthesizeMindmapPopulatedOnlyHint,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                value: _populatedOnly,
                onChanged: (v) => setState(() => _populatedOnly = v),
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
        FilledButton.icon(
          key: const ValueKey('mindmap-confirm-btn'),
          onPressed: isEmpty
              ? null
              : () => Navigator.of(
                  context,
                ).pop(canTogglePopulated ? _populatedOnly : false),
          icon: const Icon(Icons.account_tree_outlined, size: 18),
          label: Text(l10n.synthesizeMindmap),
        ),
      ],
    );
  }
}

class _HarvestFlashcardsDialog extends StatefulWidget {
  const _HarvestFlashcardsDialog({required this.drafts});
  final List<HarvestedFlashcardDraft> drafts;

  @override
  State<_HarvestFlashcardsDialog> createState() =>
      _HarvestFlashcardsDialogState();
}

class _HarvestFlashcardsDialogState extends State<_HarvestFlashcardsDialog> {
  late final Set<String> _selected = {
    for (final d in widget.drafts) d.id,
  };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final maxH = (MediaQuery.sizeOf(context).height * 0.48).clamp(160.0, 360.0);
    return AlertDialog(
      title: Text(l10n.harvestDialogTitle),
      content: SizedBox(
        width: 440,
        height: maxH,
        child: ListView.separated(
          itemCount: widget.drafts.length,
          separatorBuilder: (_, _) => const Divider(height: 1),
          itemBuilder: (context, index) {
            final d = widget.drafts[index];
            final checked = _selected.contains(d.id);
            return CheckboxListTile(
              key: ValueKey('harvest-draft-${d.id}'),
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: checked,
              onChanged: (v) {
                setState(() {
                  if (v == true) {
                    _selected.add(d.id);
                  } else {
                    _selected.remove(d.id);
                  }
                });
              },
              title: Text(
                summarizeFlashcardFace(d.frontPrompt, d.backAnswer).title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              subtitle: Row(
                children: [
                  Container(
                    width: 8,
                    height: 8,
                    decoration: BoxDecoration(
                      color: d.color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      '${d.fromStudyTape ? l10n.harvestBadgeTape : l10n.harvestBadgeHighlight} · p.${d.pageLabel}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelSmall?.copyWith(
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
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
          key: const ValueKey('harvest-confirm-btn'),
          onPressed: _selected.isEmpty
              ? null
              : () => Navigator.of(context).pop(
                  widget.drafts
                      .where((d) => _selected.contains(d.id))
                      .toList(growable: false),
                ),
          child: Text(l10n.harvestCreateSelected(_selected.length)),
        ),
      ],
    );
  }
}
