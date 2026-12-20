part of 'reader_scroll_view.dart';

class ReaderPageTile extends StatefulWidget {
  const ReaderPageTile({
    super.key,
    required this.controller,
    required this.index,
    required this.summary,
    required this.pageWidth,
    required this.pageHeight,
    required this.itemHeight,
    required this.pageLeft,
    required this.onTapBlank,
    required this.onTileMounted,
    required this.onTileDisposed,
    this.onExternalLinkTap,
    this.onSaveFailure,
    this.onFocusRequested,
    this.onTileIndexChanged,
    this.onStaticPictureRecorded,
    this.onTextSelectPointerDown,
    this.onTextSelectPointerMove,
    this.onTextSelectPointerUp,
    this.onTextSelectPointerCancel,
  });

  final EditorController controller;
  final int index;
  final PageSummary summary;
  final double pageWidth;
  final double pageHeight;
  final double itemHeight;
  final double pageLeft;
  final VoidCallback onTapBlank;
  final ValueChanged<BookLink>? onExternalLinkTap;
  final VoidCallback? onSaveFailure;
  final VoidCallback? onFocusRequested;
  final void Function(Object token, int index) onTileMounted;
  final void Function(Object token, int index)? onTileIndexChanged;
  final void Function(Object token) onTileDisposed;
  final VoidCallback? onStaticPictureRecorded;
  final void Function(
    int pointer,
    Offset pagePoint,
    double scale,
    PointerDeviceKind kind,
    int buttons,
  )? onTextSelectPointerDown;
  final void Function(int pointer, Offset pagePoint, bool outside)?
      onTextSelectPointerMove;
  final void Function(int pointer, Offset pagePoint, bool outside)?
      onTextSelectPointerUp;
  final void Function(int pointer)? onTextSelectPointerCancel;

  @override
  State<ReaderPageTile> createState() => ReaderPageTileState();
}

class ReaderPageTileState extends State<ReaderPageTile> {
  final Object _token = Object();
  PageModel? _model;
  bool _loading = false;
  bool _error = false;
  bool _disposed = false;
  ui.Picture? _staticPicture;
  _ReaderTileSceneKey? _staticKey;
  int _staticRecordCount = 0;
  PageModel? _imageIdsPage;
  List<String> _imageIds = const [];

  EditorController get controller => widget.controller;

  @visibleForTesting
  int get staticPictureRecordCount => _staticRecordCount;

  @visibleForTesting
  bool get debugHasStaticPicture => _staticPicture != null;

  @override
  void initState() {
    super.initState();
    widget.onTileMounted(_token, widget.index);
    _model = controller.peekReaderPage(widget.index);
    if (_model == null) _startLoad();
  }

  @override
  void didUpdateWidget(covariant ReaderPageTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      widget.onTileIndexChanged?.call(_token, widget.index);
    }
    if (oldWidget.controller != widget.controller ||
        oldWidget.summary.id != widget.summary.id) {
      _staticPicture?.dispose();
      _staticPicture = null;
      _staticKey = null;
      _imageIdsPage = null;
      _imageIds = const [];
      _model = controller.peekReaderPage(widget.index);
      _loading = false;
      _error = false;
      if (_model == null) _startLoad();
      return;
    }
    final model = controller.peekReaderPage(widget.index);
    if (model != null) {
      _model = model;
      _error = false;
      _loading = false;
    } else if (_model == null && !_loading && !_error) {
      _startLoad();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    widget.onTileDisposed(_token);
    _staticPicture?.dispose();
    _staticPicture = null;
    super.dispose();
  }

  void _startLoad() {
    if (_disposed) return;
    _loading = true;
    _error = false;
    final activeController = controller;
    final index = widget.index;
    final pageId = widget.summary.id;
    unawaited(
      activeController
          .loadReaderPageModel(
            index,
            shouldLoad: () =>
                mounted &&
                !_disposed &&
                widget.controller == activeController &&
                widget.summary.id == pageId,
          )
          .then((model) {
            if (!mounted || _disposed) return;
            if (widget.controller != activeController) return;
            if (model != null && model.id == pageId) {
              setState(() {
                _model = model;
                _loading = false;
                _error = false;
              });
            } else {
              setState(() {
                _loading = false;
                _error = true;
              });
            }
          })
          .catchError((_) {
            if (!mounted || _disposed) return;
            setState(() {
              _loading = false;
              _error = true;
            });
          }),
    );
  }

  void _retry() {
    if (_disposed || controller.isDisposed) return;
    setState(() {
      _error = false;
      _loading = true;
    });
    _startLoad();
  }

  List<String> _cachedImageIds(PageModel page) {
    if (!identical(_imageIdsPage, page)) {
      _imageIdsPage = page;
      _imageIds = <String>[
        if (page.sourceAssetId != null) page.sourceAssetId!,
        for (final layer in page.layers)
          if (layer.visible)
            for (final element in layer.elements)
              if (element is ImageElement && element.assetId.isNotEmpty)
                element.assetId,
      ];
    }
    return _imageIds;
  }

  Map<String, ui.Image> _resolveImages(PageModel page) {
    final ids = _cachedImageIds(page);
    if (ids.isEmpty) return const {};
    final images = <String, ui.Image>{};
    for (final id in ids) {
      final image = controller.assetCache.peek(id);
      if (image != null) images[id] = image;
    }
    return images;
  }

  ui.Picture _pictureFor(
    DocumentMeta document,
    PageModel page,
    Map<String, ui.Image> images,
    BookVectorPage? vector,
  ) {
    final imageTokens = <String>[
      for (final entry in images.entries)
        '${entry.key}:${identityHashCode(entry.value)}',
    ]..sort();
    final key = _ReaderTileSceneKey(
      kind: document.kind,
      paper: document.paper,
      brushes: document.brushes,
      page: page,
      vector: vector,
      imageTokens: imageTokens,
    );
    if (_staticPicture != null && _staticKey == key) return _staticPicture!;
    _staticPicture?.dispose();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final sceneMeta = DocumentMeta(
      id: '',
      title: '',
      kind: document.kind,
      createdAt: 0,
      updatedAt: 0,
      paper: document.paper,
      brushes: document.brushes,
      book: null,
    );
    paintPagedContent(
      canvas,
      document: sceneMeta,
      page: page,
      images: images,
      vector: vector,
      paintBackground: true,
      paintStrokes: true,
    );
    _staticPicture = recorder.endRecording();
    _staticKey = key;
    _staticRecordCount++;
    widget.onStaticPictureRecorded?.call();
    return _staticPicture!;
  }

  List<ReaderSearchHighlight> _searchHighlightsFor(PageModel page) {
    final result = controller.bookSearchResult;
    final sourceIndex = page.isNotePage ? null : page.sourceIndex;
    if (result == null || sourceIndex == null) return const [];
    final active = controller.activeSearchMatchIndex;
    final highlights = <ReaderSearchHighlight>[];
    for (var i = 0; i < result.matches.length; i++) {
      final match = result.matches[i];
      if (match.pageIndex != sourceIndex) continue;
      final isActive = i == active;
      for (final quad in match.quads) {
        highlights.add(ReaderSearchHighlight(quad: quad, active: isActive));
      }
    }
    return highlights.isEmpty ? const [] : highlights;
  }

  void _handleTap(Offset localPosition, PageModel page) {
    widget.onFocusRequested?.call();
    final scale = widget.pageWidth <= 0 ? 1.0 : widget.pageWidth / page.width;
    if (!scale.isFinite || scale <= 0) {
      widget.onTapBlank();
      return;
    }
    if (localPosition.dx < widget.pageLeft ||
        localPosition.dx > widget.pageLeft + widget.pageWidth ||
        localPosition.dy < 0 ||
        localPosition.dy > widget.pageHeight) {
      widget.onTapBlank();
      return;
    }
    // The page box owns pointers in text-selection mode; taps inside it are
    // handled by the selection listener (links stay active for the hand tool).
    if (controller.tool == EditorTool.textSelect) return;
    final pagePoint = Offset(
      (localPosition.dx - widget.pageLeft) / scale,
      localPosition.dy / scale,
    );
    if (controller.meta.isBook && controller.readerMode) {
      final links = controller.readerLinksForDocumentPage(widget.index);
      if (links.isNotEmpty) {
        final tolerance = 4 / scale;
        for (final link in links.reversed) {
          if (!link.rect.isFinite || link.rect.isEmpty) continue;
          if (link.rect.inflate(tolerance).contains(pagePoint)) {
            _activateLink(link);
            return;
          }
        }
      }
    }
    widget.onTapBlank();
  }

  Widget _wrapTextSelection(Widget child, double scale) {
    // Eager recognition on the page box keeps selection drags from turning
    // into scroll drags while textSelect is active. Only the page box is
    // wrapped: tile gaps, padding, the scrollbar and the hand tool still
    // scroll normally, and switching Hand restores page drag scrolling.
    Offset toPagePoint(Offset local) =>
        Offset(local.dx / scale, local.dy / scale);
    bool isOutside(Offset local) =>
        local.dx < 0 ||
        local.dx > widget.pageWidth ||
        local.dy < 0 ||
        local.dy > widget.pageHeight;
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      child: RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: <Type, GestureRecognizerFactory>{
          EagerGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                () => EagerGestureRecognizer(),
                (_) {},
              ),
        },
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (event) {
            if (!scale.isFinite || scale <= 0) return;
            widget.onTextSelectPointerDown?.call(
              event.pointer,
              toPagePoint(event.localPosition),
              scale,
              event.kind,
              event.buttons,
            );
          },
          onPointerMove: (event) {
            if (!scale.isFinite || scale <= 0) return;
            widget.onTextSelectPointerMove?.call(
              event.pointer,
              toPagePoint(event.localPosition),
              isOutside(event.localPosition),
            );
          },
          onPointerUp: (event) {
            if (!scale.isFinite || scale <= 0) return;
            widget.onTextSelectPointerUp?.call(
              event.pointer,
              toPagePoint(event.localPosition),
              isOutside(event.localPosition),
            );
          },
          onPointerCancel: (event) {
            widget.onTextSelectPointerCancel?.call(event.pointer);
          },
          child: child,
        ),
      ),
    );
  }

  void _activateLink(BookLink link) {
    if (link.external) {
      widget.onExternalLinkTap?.call(link);
      return;
    }
    if (link.pageIndex == null) return;
    final activeController = controller;
    final onSaveFailure = widget.onSaveFailure;
    unawaited(() async {
      final navigated = await activeController.goToBookLink(link);
      if (!mounted || _disposed) return;
      if (!navigated && activeController.saveStatus == SaveStatus.failed) {
        onSaveFailure?.call();
      }
    }());
  }

  Widget _placeholder(BuildContext context, {required bool error}) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final maxWidth = math.max(80.0, widget.pageWidth - 24);
    return ColoredBox(
      color: error ? scheme.surfaceContainerLow : Colors.white,
      child: ClipRect(
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SizedBox(
              width: math.min(240, maxWidth),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      error ? Icons.error_outline : Icons.hourglass_empty,
                      size: 32,
                      color: error ? scheme.error : scheme.outline,
                    ),
                    if (error) ...[
                      const SizedBox(height: 8),
                      Text(
                        l10n.errorPageLoadFailed,
                        textAlign: TextAlign.center,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: scheme.onSurface),
                      ),
                      const SizedBox(height: 6),
                      OutlinedButton(
                        key: ValueKey(
                          'reader-page-retry-${widget.controller.documentId}-${widget.summary.id}',
                        ),
                        onPressed: _retry,
                        child: Text(l10n.retry),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final peeked = controller.peekReaderPage(widget.index);
    if (peeked != null) {
      _model = peeked;
      _error = false;
      _loading = false;
    }
    final model = _model;
    final pageLabel = widget.summary.isNotePage
        ? l10n.notePageLabel
        : l10n.sourcePageLabel;
    final pageToken = controller.pageLabelOrNumber(widget.index);
    final semanticsLabel =
        '${l10n.readingProgressFormat(pageToken, controller.pages.length)} · $pageLabel';
    final pageRect = Rect.fromLTWH(
      widget.pageLeft,
      0,
      widget.pageWidth,
      widget.pageHeight,
    );
    Widget pageChild;
    if (model == null) {
      pageChild = KeyedSubtree(
        key: ValueKey(
          _error
              ? 'reader-page-error-${controller.documentId}-${widget.summary.id}'
              : 'reader-page-loading-${controller.documentId}-${widget.summary.id}',
        ),
        child: _placeholder(context, error: _error),
      );
    } else {
      final document = controller.meta;
      final images = _resolveImages(model);
      final vector = controller.readerVectorForPage(model.id);
      final picture = _pictureFor(document, model, images, vector);
      final highlights = _searchHighlightsFor(model);
      final links = controller.meta.isBook && controller.readerMode
          ? controller.readerLinksForDocumentPage(widget.index)
          : const <BookLink>[];
      final scale = widget.pageWidth <= 0
          ? 1.0
          : widget.pageWidth / model.width;
      final isSelectionPage =
          widget.index == controller.pageIndex &&
          controller.page?.id == model.id;
      final hasSelection = isSelectionPage && controller.hasTextSelection;
      final selectionQuads = hasSelection
          ? controller.selectedTextQuads
          : const <TextQuad>[];
      final selectionStart = hasSelection ? controller.selectionStart : null;
      final selectionEnd = hasSelection ? controller.selectionEnd : null;
      pageChild = RepaintBoundary(
        child: Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(
              key: ValueKey(
                'reader-page-static-${controller.documentId}-${widget.summary.id}',
              ),
              painter: _ReaderStaticPagePainter(
                picture: picture,
                scale: scale,
              ),
            ),
            CustomPaint(
              key: ValueKey(
                'reader-page-overlay-${controller.documentId}-${widget.summary.id}',
              ),
              painter: _ReaderOverlayPainter(
                scale: scale,
                searchHighlights: highlights,
                bookLinks: links,
                showLinkOverlays:
                    controller.meta.isBook && controller.readerMode,
                textSelectionQuads: selectionQuads,
                textSelectionStart: selectionStart,
                textSelectionEnd: selectionEnd,
              ),
            ),
          ],
        ),
      );
      if (controller.tool == EditorTool.textSelect) {
        pageChild = _wrapTextSelection(pageChild, scale);
      }
    }

    return Semantics(
      container: true,
      label: semanticsLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (details) {
          widget.onFocusRequested?.call();
          if (model == null) {
            widget.onTapBlank();
          } else {
            _handleTap(details.localPosition, model);
          }
        },
        child: SizedBox(
          height: widget.itemHeight,
          width: double.infinity,
          child: Stack(
            children: [
              Positioned(
                left: pageRect.left,
                top: 0,
                width: pageRect.width,
                height: pageRect.height,
                child: pageChild,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReaderTileSceneKey {
  _ReaderTileSceneKey({
    required this.kind,
    required this.paper,
    required this.brushes,
    required this.page,
    required this.vector,
    required this.imageTokens,
  });

  final DocumentKind kind;
  final PaperSpec paper;
  final BrushSettings brushes;
  final PageModel page;
  final BookVectorPage? vector;
  final List<String> imageTokens;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! _ReaderTileSceneKey) return false;
    if (kind != other.kind ||
        !identical(paper, other.paper) ||
        !identical(brushes, other.brushes) ||
        !identical(page, other.page) ||
        !identical(vector, other.vector)) {
      return false;
    }
    if (imageTokens.length != other.imageTokens.length) return false;
    for (var i = 0; i < imageTokens.length; i++) {
      if (imageTokens[i] != other.imageTokens[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    kind,
    identityHashCode(paper),
    identityHashCode(brushes),
    identityHashCode(page),
    identityHashCode(vector),
    Object.hashAll(imageTokens),
  );
}

class _ReaderStaticPagePainter extends CustomPainter {
  const _ReaderStaticPagePainter({
    required this.picture,
    required this.scale,
  });

  final ui.Picture picture;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    if (scale <= 0 || !scale.isFinite) return;
    canvas.save();
    canvas.scale(scale);
    canvas.drawPicture(picture);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ReaderStaticPagePainter oldDelegate) =>
      !identical(picture, oldDelegate.picture) || scale != oldDelegate.scale;
}

class _ReaderOverlayPainter extends CustomPainter {
  const _ReaderOverlayPainter({
    required this.scale,
    required this.searchHighlights,
    required this.bookLinks,
    required this.showLinkOverlays,
    this.textSelectionQuads = const <TextQuad>[],
    this.textSelectionStart,
    this.textSelectionEnd,
  });

  final double scale;
  final List<ReaderSearchHighlight> searchHighlights;
  final List<BookLink> bookLinks;
  final bool showLinkOverlays;
  final List<TextQuad> textSelectionQuads;
  final Offset? textSelectionStart;
  final Offset? textSelectionEnd;

  @override
  void paint(Canvas canvas, Size size) {
    if (scale <= 0 || !scale.isFinite) return;
    canvas.save();
    canvas.scale(scale);
    paintReaderSearchHighlights(canvas, searchHighlights, scale: scale);
    paintReaderLinkOverlays(
      canvas,
      bookLinks,
      scale: scale,
      showLinkOverlays: showLinkOverlays,
    );
    paintReaderTextSelection(
      canvas,
      textSelectionQuads,
      scale: scale,
      startHandle: textSelectionStart,
      endHandle: textSelectionEnd,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ReaderOverlayPainter oldDelegate) {
    return scale != oldDelegate.scale ||
        showLinkOverlays != oldDelegate.showLinkOverlays ||
        !listEquals(searchHighlights, oldDelegate.searchHighlights) ||
        !listEquals(bookLinks, oldDelegate.bookLinks) ||
        !listEquals(textSelectionQuads, oldDelegate.textSelectionQuads) ||
        textSelectionStart != oldDelegate.textSelectionStart ||
        textSelectionEnd != oldDelegate.textSelectionEnd;
  }
}
