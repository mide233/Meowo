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
    this.harvestedHighlights = const [],
    this.pendingTextHarvest = false,
  });

  final int pageIndex;
  final String pageId;
  final List<Color> highlightColors;
  final int highlightCount;
  final int inkCount;
  final List<String> textSnippets;
  final List<String> fullTextNotes;
  final List<HarvestedHighlight> harvestedHighlights;
  final bool pendingTextHarvest;

  bool get isEmpty =>
      highlightCount == 0 &&
      inkCount == 0 &&
      textSnippets.isEmpty &&
      harvestedHighlights.isEmpty;
}

class AnnotationsIndexSheet extends StatefulWidget {
  const AnnotationsIndexSheet({
    super.key,
    required this.controller,
    this.embedded = true,
    this.keepOpenOnNavigate = false,
    this.onSelectPage,
  });

  final EditorController controller;
  final bool embedded;
  final bool keepOpenOnNavigate;
  final ValueChanged<int>? onSelectPage;

  @override
  State<AnnotationsIndexSheet> createState() => _AnnotationsIndexSheetState();
}

final RegExp _annotationWhitespaceRe = RegExp(r'\s+');

class _AnnotationsIndexSheetState extends State<AnnotationsIndexSheet> {
  final Map<String, _PageAnnotationDigest> _digests = {};
  final Map<String, int> _digestAnnotationCounts = {};
  final Map<String, int> _digestModelRevisions = {};
  int _scanGeneration = 0;
  bool _scanning = false;
  bool _copied = false;
  bool _copying = false;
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
      _digestAnnotationCounts.clear();
      _digestModelRevisions.clear();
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
        hash = Object.hash(
          hash,
          p.id,
          p.annotationCount,
          controller.pageModelRevision(p.id),
        );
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
          final cleaned = rawFull.replaceAll(_annotationWhitespaceRe, ' ').trim();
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
    var harvestedHighlights = const <HarvestedHighlight>[];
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
      harvestedHighlights: harvestedHighlights,
      pendingTextHarvest: controller.meta.isBook &&
          !page.isNotePage &&
          _pageNeedsTextHarvest(page) &&
          controller.readerTextLinesForDocumentPage(pageIndex).isEmpty,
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
    final nextCounts = <String, int>{};
    final nextRevisions = <String, int>{};
    final needsTextLoad = <int, PageModel>{};
    // Reuse cached digests for unchanged non-active pages whose annotations
    // did not change and whose reader-text harvest is not still pending.
    final activeId = currentPage?.id;
    for (final boundedIdx in bounded) {
      final summary = pages[boundedIdx];
      if (summary.id == activeId) continue;
      final cached = _digests[summary.id];
      if (cached == null || cached.pendingTextHarvest) continue;
      if (_digestAnnotationCounts[summary.id] != summary.annotationCount) {
        continue;
      }
      final cachedRevision = _digestModelRevisions[summary.id];
      if (cachedRevision == null ||
          cachedRevision != activeController.pageModelRevision(summary.id)) {
        continue;
      }
      nextDigests[summary.id] = cached;
      nextCounts[summary.id] = summary.annotationCount;
      nextRevisions[summary.id] = cachedRevision;
    }
    if (currentPage != null) {
      final idx = activeController.pageIndex;
      if (idx >= 0 && idx < pages.length && pages[idx].id == currentPage.id) {
        final d = _digestPage(activeController, idx, currentPage);
        if (!d.isEmpty) {
          nextDigests[currentPage.id] = d;
          nextCounts[currentPage.id] = pages[idx].annotationCount;
          nextRevisions[currentPage.id] = activeController.pageModelRevision(
            currentPage.id,
          );
        }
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
        if (!d.isEmpty) {
          nextDigests[summary.id] = d;
          nextCounts[summary.id] = summary.annotationCount;
          nextRevisions[summary.id] = activeController.pageModelRevision(
            summary.id,
          );
        }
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
      _digestAnnotationCounts
        ..clear()
        ..addAll(nextCounts);
      _digestModelRevisions
        ..clear()
        ..addAll(nextRevisions);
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
            setState(() {
              _digests[summary.id] = d;
              _digestAnnotationCounts[summary.id] = summary.annotationCount;
              _digestModelRevisions[summary.id] = activeController
                  .pageModelRevision(summary.id);
            });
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
            harvestedHighlights: d.harvestedHighlights,
            pendingTextHarvest: d.pendingTextHarvest,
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
                        : '';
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
                                    : MeowoSurface.floatingTileColor(scheme),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Text(
                                l10n.pageShort(pageToken),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context)
                                    .textTheme
                                    .labelSmall
                                    ?.copyWith(
                                      fontWeight: FontWeight.w600,
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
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
