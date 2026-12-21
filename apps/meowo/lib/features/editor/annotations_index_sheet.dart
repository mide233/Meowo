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
    required this.bodySnippet,
  });

  final int pageIndex;
  final String pageId;
  final List<Color> highlightColors;
  final int highlightCount;
  final int inkCount;
  final List<String> textSnippets;
  final String? bodySnippet;

  bool get isEmpty =>
      highlightCount == 0 &&
      inkCount == 0 &&
      textSnippets.isEmpty &&
      (bodySnippet == null || bodySnippet!.isEmpty);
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

class _AnnotationsIndexSheetState extends State<AnnotationsIndexSheet> {
  final Map<String, _PageAnnotationDigest> _digests = {};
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

  static _PageAnnotationDigest _digestPage(int pageIndex, PageModel page) {
    final highlightColors = <Color>[];
    var highlightCount = 0;
    var inkCount = 0;
    final textSnippets = <String>[];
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
          final cleaned = element.markdown
              .replaceAll(RegExp(r'\s+'), ' ')
              .trim();
          if (cleaned.isNotEmpty) {
            textSnippets.add(
              cleaned.length > 140 ? '${cleaned.substring(0, 140)}…' : cleaned,
            );
          }
        }
      }
    }
    final rawBody = page.body?.markdown.replaceAll(RegExp(r'\s+'), ' ').trim();
    final bodySnippet = (rawBody != null && rawBody.isNotEmpty)
        ? (rawBody.length > 140 ? '${rawBody.substring(0, 140)}…' : rawBody)
        : null;
    return _PageAnnotationDigest(
      pageIndex: pageIndex,
      pageId: page.id,
      highlightColors: highlightColors,
      highlightCount: highlightCount,
      inkCount: inkCount,
      textSnippets: textSnippets,
      bodySnippet: bodySnippet,
    );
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
    if (currentPage != null) {
      final idx = activeController.pageIndex;
      if (idx >= 0 && idx < pages.length && pages[idx].id == currentPage.id) {
        final d = _digestPage(idx, currentPage);
        if (!d.isEmpty) nextDigests[currentPage.id] = d;
      }
    }
    for (final idx in bounded) {
      final summary = pages[idx];
      if (nextDigests.containsKey(summary.id)) continue;
      final peeked = activeController.peekReaderPage(idx);
      if (peeked != null && peeked.id == summary.id) {
        final d = _digestPage(idx, peeked);
        if (!d.isEmpty) nextDigests[summary.id] = d;
      }
    }
    setState(() {
      _digests
        ..clear()
        ..addAll(nextDigests);
      _scanning = bounded.any((idx) => !nextDigests.containsKey(pages[idx].id));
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
        if (_digests.containsKey(summary.id)) continue;
        PageModel? model;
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
        if (_disposed ||
            !mounted ||
            gen != _scanGeneration ||
            !identical(controller, activeController)) {
          return;
        }
        if (model != null && model.id == summary.id) {
          final d = _digestPage(idx, model);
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
            bodySnippet: d.bodySnippet,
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
                    final primarySnippet = entry.textSnippets.isNotEmpty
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
                      subtitle: primarySnippet.isNotEmpty
                          ? Padding(
                              padding: const EdgeInsets.only(top: 5),
                              child: Text(
                                primarySnippet,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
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
              child: SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  key: const ValueKey('annotations-copy-markdown'),
                  onPressed: _copying ? null : () => _copyMarkdown(entries),
                  icon: const Icon(Icons.copy_all_outlined, size: 17),
                  label: Text(
                    _copied ? l10n.copied : l10n.copyAnnotationsMarkdown,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
