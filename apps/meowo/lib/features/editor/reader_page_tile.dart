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
    this.onOpenWikiLink,
    this.onSaveFailure,
    this.onFocusRequested,
    this.onTileIndexChanged,
    this.onStaticPictureRecorded,
    this.onTextSelectPointerDown,
    this.onTextSelectPointerMove,
    this.onTextSelectPointerUp,
    this.onTextSelectPointerCancel,
    this.onCommitScrollStroke,
    this.onEraseScrollSegment,
    this.onEraseScrollEnd,
    this.onDoubleTapZoom,
    this.onLongPressSelectText,
    this.onLongPressMoveText,
    this.onLongPressEndText,
    this.onTextHandleDragStart,
    this.onTextHandleDragUpdate,
    this.onTextHandleDragEnd,
    this.pinchActive = false,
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
  final ValueChanged<String>? onOpenWikiLink;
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
  final void Function(
    int pageIndex,
    List<Offset> points,
    List<double> pressures,
    bool highlighter,
    BrushKind brush,
  )? onCommitScrollStroke;
  final void Function(int pageIndex, Offset from, Offset to)?
      onEraseScrollSegment;
  final VoidCallback? onEraseScrollEnd;
  final ValueChanged<Offset>? onDoubleTapZoom;
  final void Function(
    int pageIndex,
    String pageId,
    Offset pagePoint,
  )? onLongPressSelectText;
  final void Function(
    int pageIndex,
    String pageId,
    Offset pagePoint,
  )? onLongPressMoveText;
  final VoidCallback? onLongPressEndText;
  final void Function(
    int pageIndex,
    String pageId,
    bool isStart,
    Offset pagePoint,
  )? onTextHandleDragStart;
  final void Function(Offset pagePoint)? onTextHandleDragUpdate;
  final VoidCallback? onTextHandleDragEnd;
  final bool pinchActive;

  @override
  State<ReaderPageTile> createState() => ReaderPageTileState();
}

class ReaderPageTileState extends State<ReaderPageTile> {
  final Object _token = Object();
  final GlobalKey _pageBoxKey = GlobalKey();
  PageModel? _model;
  bool _loading = false;
  bool _error = false;
  bool _disposed = false;
  ui.Picture? _staticPicture;
  _ReaderTileSceneKey? _staticKey;
  int _staticRecordCount = 0;
  final _pageImages = PageImageCache();
  final _TileLiveInk _liveInk = _TileLiveInk();
  final InkSmoother _smoother = InkSmoother();
  int _observedPageRevision = -1;
  BookRasterPage? _observedRaster;
  BookRasterTile? _observedZoomTile;
  bool _observedHasSelection = false;
  ui.Offset? _observedSelAnchor;
  ui.Offset? _observedSelFocus;
  int? _inkPointer;
  int? _activeHandlePointer;
  Offset _activeHandleGrabOffset = Offset.zero;
  bool _inkDrawing = false;
  bool _inkErasing = false;
  bool _inkHighlighter = false;
  BrushKind _inkBrush = BrushKind.ballpoint;
  Offset? _inkEraseLast;
  final List<Offset> _inkPoints = [];
  final List<double> _inkPressures = [];

  EditorController get controller => widget.controller;

  @visibleForTesting
  int get staticPictureRecordCount => _staticRecordCount;

  @visibleForTesting
  bool get debugHasStaticPicture => _staticPicture != null;

  @override
  void initState() {
    super.initState();
    widget.onTileMounted(_token, widget.index);
    controller.addListener(_onControllerChanged);
    _captureObservedState();
    _model = controller.peekReaderPage(widget.index);
    if (_model == null) _startLoad();
  }

  void _captureObservedState() {
    final id = widget.summary.id;
    _observedPageRevision = controller.pageModelRevision(id);
    _observedRaster = controller.readerRasterForPage(id);
    _observedZoomTile = controller.readerZoomTileForPage(id);
    final isSelPage = controller.pageIndex == widget.index;
    _observedHasSelection = isSelPage && controller.hasTextSelection;
    _observedSelAnchor = _observedHasSelection ? controller.selectionAnchor : null;
    _observedSelFocus = _observedHasSelection ? controller.selectionFocus : null;
  }

  void _onControllerChanged() {
    if (_disposed || !mounted || controller.isDisposed) return;
    final id = widget.summary.id;
    final rev = controller.pageModelRevision(id);
    final raster = controller.readerRasterForPage(id);
    final zoomTile = controller.readerZoomTileForPage(id);
    final isSelPage = controller.pageIndex == widget.index;
    final hasSel = isSelPage && controller.hasTextSelection;
    final selAnchor = hasSel ? controller.selectionAnchor : null;
    final selFocus = hasSel ? controller.selectionFocus : null;
    final changed =
        rev != _observedPageRevision ||
        !identical(raster, _observedRaster) ||
        !identical(zoomTile, _observedZoomTile) ||
        hasSel != _observedHasSelection ||
        selAnchor != _observedSelAnchor ||
        selFocus != _observedSelFocus;
    if (!changed) return;
    _observedPageRevision = rev;
    _observedRaster = raster;
    _observedZoomTile = zoomTile;
    _observedHasSelection = hasSel;
    _observedSelAnchor = selAnchor;
    _observedSelFocus = selFocus;
    final peeked = controller.peekReaderPage(widget.index);
    if (peeked != null) _model = peeked;
    setState(() {});
  }

  void _retireStaticPicture(ui.Picture? picture) {
    if (picture == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      picture.dispose();
    });
  }

  @override
  void didUpdateWidget(covariant ReaderPageTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.pinchActive && !oldWidget.pinchActive) {
      _cancelTileInk();
    }
    if (oldWidget.index != widget.index) {
      widget.onTileIndexChanged?.call(_token, widget.index);
    }
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
    }
    if (oldWidget.controller != widget.controller ||
        oldWidget.summary.id != widget.summary.id) {
      _retireStaticPicture(_staticPicture);
      _staticPicture = null;
      _staticKey = null;
      _pageImages.clear();
      _captureObservedState();
      _model = controller.peekReaderPage(widget.index);
      _loading = false;
      _error = false;
      if (_model == null) _startLoad();
      return;
    }
    _captureObservedState();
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
    controller.removeListener(_onControllerChanged);
    _cancelTileInk();
    if (_activeHandlePointer != null) {
      _activeHandlePointer = null;
      widget.onTextHandleDragEnd?.call();
    }
    widget.onTileDisposed(_token);
    _retireStaticPicture(_staticPicture);
    _staticPicture = null;
    _liveInk.dispose();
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
            if (widget.controller != activeController ||
                widget.summary.id != pageId) {
              return;
            }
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

  Map<String, ui.Image> _resolveImages(PageModel page) =>
      _pageImages.resolve(controller.assetCache, page);

  ui.Picture _pictureFor(
    DocumentMeta document,
    PageModel page,
    Map<String, ui.Image> images,
    BookRasterPage? raster,
    BookRasterTile? rasterTile,
  ) {
    final imageTokens = <String>[
      for (final entry in images.entries)
        '${entry.key}:${identityHashCode(entry.value)}',
    ]..sort();
    final revealedTapeIds = controller.revealedTapeIds;
    final revealedList = revealedTapeIds.toList()..sort();
    final revealedTapeToken = revealedList.join(',');
    final key = _ReaderTileSceneKey(
      kind: document.kind,
      paper: document.paper,
      brushes: document.brushes,
      page: page,
      raster: raster,
      rasterTile: rasterTile,
      imageTokens: imageTokens,
      readingTheme: controller.readingTheme,
      paperTone: controller.paperTone,
      revealedTapeToken: revealedTapeToken,
    );
    if (_staticPicture != null && _staticKey == key) return _staticPicture!;
    _retireStaticPicture(_staticPicture);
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
      raster: raster,
      rasterTile: rasterTile,
      paintBackground: true,
      paintStrokes: true,
      readingTheme: controller.readingTheme,
      paperTone: controller.paperTone,
      revealedTapeIds: revealedTapeIds,
    );
    _staticPicture = recorder.endRecording();
    _staticKey = key;
    _staticRecordCount++;
    widget.onStaticPictureRecorded?.call();
    return _staticPicture!;
  }

  List<ReaderSearchHighlight> _searchHighlightsFor(PageModel page) =>
      collectSearchHighlights(
        controller.bookSearchResult,
        sourceIndex: page.isNotePage ? null : page.sourceIndex,
        activeMatchIndex: controller.activeSearchMatchIndex,
      );

  DateTime? _lastBlankTapAt;
  Offset? _lastBlankTapGlobal;

  void _handleTap(Offset localPosition, Offset globalPosition, PageModel page) {
    widget.onFocusRequested?.call();
    if (controller.tool == EditorTool.hand && controller.hasTextSelection) {
      controller.clearTextSelection();
      return;
    }
    final scale = widget.pageWidth <= 0
        ? 1.0
        : widget.pageWidth / page.expandedWidth;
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
    // The page box owns pointers in text-selection or ink mode; taps inside it
    // are handled by the active tool listener.
    if (controller.tool == EditorTool.textSelect ||
        controller.tool == EditorTool.pen ||
        controller.tool == EditorTool.highlighter ||
        controller.tool == EditorTool.eraser) {
      return;
    }
    final pagePoint = Offset(
      (localPosition.dx - widget.pageLeft) / scale - page.margins.left,
      localPosition.dy / scale - page.margins.top,
    );
    if (controller.tryToggleTapeAt(pagePoint, targetPage: page)) {
      _lastBlankTapAt = null;
      _lastBlankTapGlobal = null;
      return;
    }
    if (controller.meta.isBook && controller.readerMode) {
      final links = controller.readerLinksForDocumentPage(widget.index);
      if (links.isNotEmpty) {
        final tolerance = 4 / scale;
        for (final link in links.reversed) {
          if (!link.rect.isFinite || link.rect.isEmpty) continue;
          if (link.rect.inflate(tolerance).contains(pagePoint)) {
            _lastBlankTapAt = null;
            _lastBlankTapGlobal = null;
            _activateLink(link);
            return;
          }
        }
      }
    }
    if (widget.onOpenWikiLink != null) {
      final wikiTarget = controller.hitTestWikiLinkAt(
        pagePoint,
        targetPage: page,
      );
      if (wikiTarget != null) {
        _lastBlankTapAt = null;
        _lastBlankTapGlobal = null;
        unawaited(HapticFeedback.selectionClick());
        widget.onOpenWikiLink!(wikiTarget);
        return;
      }
    }
    // Instant double-tap focal zoom in Hand mode without adding a 300ms
    // GestureDetector disambiguation delay to single taps.
    if (widget.onDoubleTapZoom != null &&
        controller.tool == EditorTool.hand &&
        !widget.pinchActive) {
      final now = DateTime.now();
      final prevAt = _lastBlankTapAt;
      final prevPos = _lastBlankTapGlobal;
      if (prevAt != null &&
          prevPos != null &&
          now.difference(prevAt) <= const Duration(milliseconds: 280) &&
          (globalPosition - prevPos).distance <= 36.0) {
        _lastBlankTapAt = null;
        _lastBlankTapGlobal = null;
        // Restore chrome visibility toggled by tap 1, then zoom cleanly.
        widget.onTapBlank();
        widget.onDoubleTapZoom!(globalPosition);
        return;
      }
      _lastBlankTapAt = now;
      _lastBlankTapGlobal = globalPosition;
    }
    widget.onTapBlank();
  }

  void _handleLongPress(Offset localPosition, PageModel page) {
    if (widget.pinchActive) return;
    if (controller.tool != EditorTool.hand) return;
    if (!controller.meta.isBook || !controller.readerMode || page.isNotePage) {
      return;
    }
    final scale = widget.pageWidth <= 0
        ? 1.0
        : widget.pageWidth / page.expandedWidth;
    if (!scale.isFinite || scale <= 0) return;
    if (localPosition.dx < widget.pageLeft ||
        localPosition.dx > widget.pageLeft + widget.pageWidth ||
        localPosition.dy < 0 ||
        localPosition.dy > widget.pageHeight) {
      return;
    }
    final pagePoint = Offset(
      (localPosition.dx - widget.pageLeft) / scale - page.margins.left,
      localPosition.dy / scale - page.margins.top,
    );
    widget.onLongPressSelectText?.call(widget.index, page.id, pagePoint);
  }

  Widget _wrapTextSelection(Widget child, PageModel model, double scale) {
    // Eager recognition on the page box keeps selection drags from turning
    // into scroll drags while textSelect is active. Only the page box is
    // wrapped: tile gaps, padding, the scrollbar and the hand tool still
    // scroll normally, and switching Hand restores page drag scrolling.
    Offset toPagePoint(Offset local) => Offset(
      local.dx / scale - model.margins.left,
      local.dy / scale - model.margins.top,
    );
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

  void _cancelTileInk() {
    if (_inkErasing) {
      _inkErasing = false;
      _inkEraseLast = null;
      _liveInk.eraserCursor = null;
      _liveInk.bump();
      widget.onEraseScrollEnd?.call();
    }
    if (_inkDrawing) {
      _inkDrawing = false;
      _inkPoints.clear();
      _inkPressures.clear();
      _liveInk.points = const [];
      _liveInk.pressures = const [];
      _liveInk.bump();
    }
    _inkPointer = null;
  }

  void _onTileInkDown(
    PointerDownEvent event,
    PageModel model,
    double scale, {
    required bool stylusOnly,
  }) {
    if (widget.pinchActive || controller.readOnly || !scale.isFinite || scale <= 0) return;
    final isStylus = event.kind == PointerDeviceKind.stylus;
    final isInvertedStylus = event.kind == PointerDeviceKind.invertedStylus;
    if (stylusOnly && !isStylus && !isInvertedStylus) return;
    if (_inkPointer != null) return;
    _inkPointer = event.pointer;
    widget.onFocusRequested?.call();
    final pt = Offset(
      event.localPosition.dx / scale - model.margins.left,
      event.localPosition.dy / scale - model.margins.top,
    );
    final eraseMode =
        isInvertedStylus || (!stylusOnly && controller.tool == EditorTool.eraser);
    if (eraseMode
        ? !controller.requestErasingAllowed()
        : !controller.requestDrawingAllowed()) {
      _inkPointer = null;
      return;
    }
    if (eraseMode) {
      _inkErasing = true;
      _inkEraseLast = pt;
      _liveInk.eraserCursor = pt;
      _liveInk.eraserRadius = controller.eraserRadius;
      _liveInk.bump();
      widget.onEraseScrollSegment?.call(widget.index, pt, pt);
      return;
    }
    final isHl = !stylusOnly && controller.tool == EditorTool.highlighter;
    _inkDrawing = true;
    _inkHighlighter = isHl;
    _inkBrush = isHl ? BrushKind.ballpoint : controller.brushState.penBrush;
    _smoother.smoothing = isHl ? 0.5 : controller.brushState.inkSmoothing;
    _smoother.reset();
    final rawP = event.pressure.isFinite && event.pressure > 0
        ? event.pressure.clamp(0.05, 1.0).toDouble()
        : 1.0;
    final filtered = _smoother.sample(
      pt,
      rawP,
      event.timeStamp,
      simulateVelocityPressure:
          !isStylus &&
          !isHl &&
          (_inkBrush == BrushKind.fountain ||
              _inkBrush == BrushKind.brush ||
              _inkBrush == BrushKind.pencil),
      forceVelocityPressure: !isStylus,
    );
    _inkPoints
      ..clear()
      ..add(filtered.point);
    _inkPressures
      ..clear()
      ..add(filtered.pressure);
    _liveInk
      ..points = _inkPoints
      ..pressures = _inkPressures
      ..color = isHl ? controller.highlighterColor : controller.penColor
      ..width = isHl ? controller.highlighterWidth : controller.penWidth
      ..highlighter = isHl
      ..brush = _inkBrush
      ..eraserCursor = null
      ..bump();
  }

  void _onTileInkMove(PointerMoveEvent event, PageModel model, double scale) {
    if (_inkPointer != event.pointer || !scale.isFinite || scale <= 0) return;
    final pt = Offset(
      event.localPosition.dx / scale - model.margins.left,
      event.localPosition.dy / scale - model.margins.top,
    );
    if (_inkErasing) {
      final prev = _inkEraseLast ?? pt;
      _inkEraseLast = pt;
      _liveInk.eraserCursor = pt;
      _liveInk.bump();
      widget.onEraseScrollSegment?.call(widget.index, prev, pt);
      return;
    }
    if (!_inkDrawing) return;
    final rawP = event.pressure.isFinite && event.pressure > 0
        ? event.pressure.clamp(0.05, 1.0).toDouble()
        : 1.0;
    final filtered = _smoother.sample(
      pt,
      rawP,
      event.timeStamp,
      simulateVelocityPressure:
          event.kind != PointerDeviceKind.stylus &&
          !_inkHighlighter &&
          (_inkBrush == BrushKind.fountain ||
              _inkBrush == BrushKind.brush ||
              _inkBrush == BrushKind.pencil),
      forceVelocityPressure: event.kind != PointerDeviceKind.stylus,
    );
    if (_inkPoints.isNotEmpty &&
        (filtered.point - _inkPoints.last).distance < 0.8 / scale) {
      return;
    }
    _inkPoints.add(filtered.point);
    _inkPressures.add(filtered.pressure);
    _liveInk.bump();
  }

  void _onTileInkUp(PointerUpEvent event) {
    if (_inkPointer != event.pointer) return;
    _inkPointer = null;
    if (_inkErasing) {
      _inkErasing = false;
      _inkEraseLast = null;
      _liveInk.eraserCursor = null;
      _liveInk.bump();
      widget.onEraseScrollEnd?.call();
      return;
    }
    if (!_inkDrawing) return;
    final pts = List<Offset>.from(_inkPoints);
    final pressures = List<double>.from(_inkPressures);
    final hl = _inkHighlighter;
    final brush = _inkBrush;
    _inkDrawing = false;
    _inkPoints.clear();
    _inkPressures.clear();
    _liveInk.points = const [];
    _liveInk.pressures = const [];
    _liveInk.bump();
    if (pts.isNotEmpty) {
      widget.onCommitScrollStroke?.call(
        widget.index,
        pts,
        pressures,
        hl,
        brush,
      );
    }
  }

  Widget _wrapInkAnnotation(Widget child, PageModel model, double scale) {
    return MouseRegion(
      cursor: SystemMouseCursors.precise,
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
          onPointerDown: (e) => _onTileInkDown(e, model, scale, stylusOnly: false),
          onPointerMove: (e) => _onTileInkMove(e, model, scale),
          onPointerUp: _onTileInkUp,
          onPointerCancel: (_) => _cancelTileInk(),
          child: child,
        ),
      ),
    );
  }

  Widget _wrapStylusAutoInk(Widget child, PageModel model, double scale) {
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (e) => _onTileInkDown(e, model, scale, stylusOnly: true),
      onPointerMove: (e) => _onTileInkMove(e, model, scale),
      onPointerUp: _onTileInkUp,
      onPointerCancel: (_) => _cancelTileInk(),
      child: child,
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

  Offset _pagePointFromGlobal(
    Offset globalPosition,
    Offset fallbackLocalInHandle,
    double fallbackLeft,
    double fallbackTop,
    PageModel model,
    double scale,
  ) {
    final renderObject = _pageBoxKey.currentContext?.findRenderObject();
    if (renderObject is RenderBox && renderObject.hasSize) {
      final localInPage = renderObject.globalToLocal(globalPosition);
      return Offset(
        localInPage.dx / scale - model.margins.left,
        localInPage.dy / scale - model.margins.top,
      );
    }
    return Offset(
      (fallbackLeft + fallbackLocalInHandle.dx) / scale - model.margins.left,
      (fallbackTop + fallbackLocalInHandle.dy) / scale - model.margins.top,
    );
  }

  Widget _buildHandleHitTarget({
    required Key key,
    required bool isStart,
    required Rect hitRect,
    required TextQuad anchorQuad,
    required PageModel model,
    required double scale,
  }) {
    final anchor = isStart ? anchorQuad.ll : anchorQuad.lr;
    return Positioned(
      left: hitRect.left,
      top: hitRect.top,
      width: hitRect.width,
      height: hitRect.height,
      child: RawGestureDetector(
        key: key,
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
          onPointerDown: (e) {
            if (!scale.isFinite || scale <= 0) return;
            _activeHandlePointer = e.pointer;
            final pagePt = _pagePointFromGlobal(
              e.position,
              e.localPosition,
              hitRect.left,
              hitRect.top,
              model,
              scale,
            );
            if (pagePt.dy > anchor.dy + 2 / scale) {
              final dy = (anchorQuad.center.dy - pagePt.dy)
                  .clamp(-28 / scale, 28 / scale)
                  .toDouble();
              _activeHandleGrabOffset = Offset(0, dy);
            } else {
              _activeHandleGrabOffset = Offset.zero;
            }
            widget.onTextHandleDragStart?.call(
              widget.index,
              model.id,
              isStart,
              pagePt + _activeHandleGrabOffset,
            );
          },
          onPointerMove: (e) {
            if (_activeHandlePointer != e.pointer ||
                !scale.isFinite ||
                scale <= 0) {
              return;
            }
            final pagePt = _pagePointFromGlobal(
              e.position,
              e.localPosition,
              hitRect.left,
              hitRect.top,
              model,
              scale,
            );
            widget.onTextHandleDragUpdate?.call(
              pagePt + _activeHandleGrabOffset,
            );
          },
          onPointerUp: (e) {
            if (_activeHandlePointer != e.pointer) return;
            _activeHandlePointer = null;
            _activeHandleGrabOffset = Offset.zero;
            widget.onTextHandleDragEnd?.call();
          },
          onPointerCancel: (e) {
            if (_activeHandlePointer != e.pointer) return;
            _activeHandlePointer = null;
            _activeHandleGrabOffset = Offset.zero;
            widget.onTextHandleDragEnd?.call();
          },
        ),
      ),
    );
  }

  Widget _placeholder(BuildContext context, {required bool error}) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final maxWidth = math.max(80.0, widget.pageWidth - 24);
    return ColoredBox(
      color: error
          ? scheme.surfaceContainerLow
          : controller.readingTheme.pageBackdropColor,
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
      final raster = controller.readerRasterForPage(model.id);
      final rasterTile = controller.readerZoomTileForPage(model.id);
      final picture = _pictureFor(
        document,
        model,
        images,
        raster,
        rasterTile,
      );
      final highlights = _searchHighlightsFor(model);
      final links = controller.meta.isBook && controller.readerMode
          ? controller.readerLinksForDocumentPage(widget.index)
          : const <BookLink>[];
      final scale = widget.pageWidth <= 0
          ? 1.0
          : widget.pageWidth / model.expandedWidth;
      final isSelectionPage =
          widget.index == controller.pageIndex &&
          controller.page?.id == model.id;
      final hasSelection = isSelectionPage && controller.hasTextSelection;
      final selectionQuads = hasSelection
          ? controller.selectedTextQuads
          : const <TextQuad>[];
      final selectionStart = hasSelection ? controller.selectionStart : null;
      final selectionEnd = hasSelection ? controller.selectionEnd : null;
      // Single RepaintBoundary isolating the static PDF/ink layer from live
      // overlay/ink paints (eliminates the redundant outer FBO on Adreno 630).
      pageChild = Stack(
        fit: StackFit.expand,
        clipBehavior: Clip.none,
        children: [
          RepaintBoundary(
            child: CustomPaint(
              key: ValueKey(
                'reader-page-static-${controller.documentId}-${widget.summary.id}',
              ),
              painter: _ReaderStaticPagePainter(
                picture: picture,
                scale: scale,
                margins: model.margins,
              ),
            ),
          ),
          RepaintBoundary(
            child: CustomPaint(
              key: ValueKey(
                'reader-page-overlay-${controller.documentId}-${widget.summary.id}',
              ),
              painter: _ReaderOverlayPainter(
                liveInk: _liveInk,
                brushes: document.brushes,
                scale: scale,
                margins: model.margins,
                searchHighlights: highlights,
                bookLinks: links,
                showLinkOverlays:
                    controller.meta.isBook && controller.readerMode,
                textSelectionQuads: selectionQuads,
                textSelectionStart: selectionStart,
                textSelectionEnd: selectionEnd,
                darkSurface: (controller.meta.isBook && !model.isNotePage)
                    ? controller.readingTheme.isDark
                    : controller.paperTone.isDark,
              ),
            ),
          ),
          if (hasSelection &&
              controller.meta.isBook &&
              controller.readerMode &&
              controller.tool == EditorTool.hand &&
              selectionQuads.isNotEmpty) ...() {
            final centers = readerSelectionHandleCenters(
              startAnchor: selectionQuads.first.ll,
              endAnchor: selectionQuads.last.lr,
              scale: scale,
            );
            final startScreen = Offset(
              (centers.startCenter.dx + model.margins.left) * scale,
              (centers.startCenter.dy + model.margins.top) * scale,
            );
            final endScreen = Offset(
              (centers.endCenter.dx + model.margins.left) * scale,
              (centers.endCenter.dy + model.margins.top) * scale,
            );
            const half = 24.0;
            var startRect = Rect.fromLTRB(
              startScreen.dx - half,
              startScreen.dy - half,
              startScreen.dx + half,
              startScreen.dy + half,
            );
            var endRect = Rect.fromLTRB(
              endScreen.dx - half,
              endScreen.dy - half,
              endScreen.dx + half,
              endScreen.dy + half,
            );
            if ((startScreen.dy - endScreen.dy).abs() < 40 &&
                startRect.right > endRect.left) {
              final midX = (startScreen.dx + endScreen.dx) * 0.5;
              startRect = Rect.fromLTRB(
                startScreen.dx - 32.0,
                startRect.top,
                midX,
                startRect.bottom,
              );
              endRect = Rect.fromLTRB(
                midX,
                endRect.top,
                endScreen.dx + 32.0,
                endRect.bottom,
              );
            }
            return [
              _buildHandleHitTarget(
                key: const ValueKey('reader-selection-handle-start'),
                isStart: true,
                hitRect: startRect,
                anchorQuad: selectionQuads.first,
                model: model,
                scale: scale,
              ),
              _buildHandleHitTarget(
                key: const ValueKey('reader-selection-handle-end'),
                isStart: false,
                hitRect: endRect,
                anchorQuad: selectionQuads.last,
                model: model,
                scale: scale,
              ),
            ];
          }(),
        ],
      );
      if (controller.tool == EditorTool.textSelect) {
        pageChild = _wrapTextSelection(pageChild, model, scale);
      } else if (!controller.readOnly &&
          (controller.tool == EditorTool.pen ||
              controller.tool == EditorTool.highlighter ||
              controller.tool == EditorTool.eraser)) {
        pageChild = _wrapInkAnnotation(pageChild, model, scale);
      } else if (!controller.readOnly && controller.tool == EditorTool.hand) {
        pageChild = _wrapStylusAutoInk(pageChild, model, scale);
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
            _handleTap(details.localPosition, details.globalPosition, model);
          }
        },
        onLongPressStart: model == null ||
                controller.tool != EditorTool.hand ||
                !controller.meta.isBook ||
                !controller.readerMode
            ? null
            : (details) => _handleLongPress(details.localPosition, model),
        onLongPressMoveUpdate: model == null ||
                controller.tool != EditorTool.hand ||
                !controller.meta.isBook ||
                !controller.readerMode
            ? null
            : (details) {
                final scale = widget.pageWidth <= 0
                    ? 1.0
                    : widget.pageWidth / model.expandedWidth;
                if (!scale.isFinite || scale <= 0) return;
                final pagePoint = Offset(
                  (details.localPosition.dx - widget.pageLeft) / scale -
                      model.margins.left,
                  details.localPosition.dy / scale - model.margins.top,
                );
                widget.onLongPressMoveText?.call(
                  widget.index,
                  model.id,
                  pagePoint,
                );
              },
        onLongPressEnd: model == null ||
                controller.tool != EditorTool.hand ||
                !controller.meta.isBook ||
                !controller.readerMode
            ? null
            : (_) => widget.onLongPressEndText?.call(),
        onLongPressCancel: model == null ||
                controller.tool != EditorTool.hand ||
                !controller.meta.isBook ||
                !controller.readerMode
            ? null
            : () => widget.onLongPressEndText?.call(),
        child: SizedBox(
          height: widget.itemHeight,
          width: double.infinity,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              Positioned(
                left: pageRect.left,
                top: 0,
                width: pageRect.width,
                height: pageRect.height,
                child: KeyedSubtree(key: _pageBoxKey, child: pageChild),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReaderTileSceneKey extends PageSceneKey {
  _ReaderTileSceneKey({
    required super.kind,
    required super.paper,
    required super.brushes,
    required super.page,
    required super.raster,
    required super.rasterTile,
    required super.imageTokens,
    super.readingTheme = ReadingTheme.paper,
    super.paperTone = PaperTone.paper,
    this.revealedTapeToken = '',
  });

  final String revealedTapeToken;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! _ReaderTileSceneKey) return false;
    if (revealedTapeToken != other.revealedTapeToken) return false;
    return baseEquals(other);
  }

  @override
  int get hashCode => Object.hash(baseHash, revealedTapeToken);
}

class _TileLiveInk extends LiveInkState {}

class _ReaderStaticPagePainter extends CustomPainter {
  const _ReaderStaticPagePainter({
    required this.picture,
    required this.scale,
    this.margins = PageMargins.zero,
  });

  final ui.Picture picture;
  final double scale;
  final PageMargins margins;

  @override
  void paint(Canvas canvas, Size size) {
    if (scale <= 0 || !scale.isFinite) return;
    canvas.save();
    canvas.scale(scale);
    if (!margins.isZero) {
      canvas.translate(margins.left, margins.top);
    }
    canvas.drawPicture(picture);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ReaderStaticPagePainter oldDelegate) =>
      !identical(picture, oldDelegate.picture) ||
      scale != oldDelegate.scale ||
      margins != oldDelegate.margins;
}

class _ReaderOverlayPainter extends CustomPainter {
  const _ReaderOverlayPainter({
    required this.liveInk,
    required this.brushes,
    required this.scale,
    this.margins = PageMargins.zero,
    required this.searchHighlights,
    required this.bookLinks,
    required this.showLinkOverlays,
    this.textSelectionQuads = const <TextQuad>[],
    this.textSelectionStart,
    this.textSelectionEnd,
    this.darkSurface = false,
  }) : super(repaint: liveInk);

  final _TileLiveInk liveInk;
  final BrushSettings brushes;
  final double scale;
  final PageMargins margins;
  final List<ReaderSearchHighlight> searchHighlights;
  final List<BookLink> bookLinks;
  final bool showLinkOverlays;
  final List<TextQuad> textSelectionQuads;
  final Offset? textSelectionStart;
  final Offset? textSelectionEnd;
  final bool darkSurface;

  @override
  void paint(Canvas canvas, Size size) {
    if (scale <= 0 || !scale.isFinite) return;
    canvas.save();
    canvas.scale(scale);
    if (!margins.isZero) {
      canvas.translate(margins.left, margins.top);
    }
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
    liveInk.paintLive(canvas, brushes, darkSurface: darkSurface);
    if (liveInk.eraserCursor != null) {
      final center = liveInk.eraserCursor!;
      canvas.drawCircle(
        center,
        liveInk.eraserRadius,
        Paint()
          ..color = darkSurface
              ? const Color(0x22F2EFE9)
              : const Color(0x1657534E),
      );
      canvas.drawCircle(
        center,
        liveInk.eraserRadius,
        Paint()
          ..color = darkSurface
              ? const Color(0xCCF2EFE9)
              : const Color(0xCC57534E)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5 / math.max(scale, 0.01),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ReaderOverlayPainter oldDelegate) {
    return scale != oldDelegate.scale ||
        margins != oldDelegate.margins ||
        !identical(liveInk, oldDelegate.liveInk) ||
        !identical(brushes, oldDelegate.brushes) ||
        showLinkOverlays != oldDelegate.showLinkOverlays ||
        !listEquals(searchHighlights, oldDelegate.searchHighlights) ||
        !listEquals(bookLinks, oldDelegate.bookLinks) ||
        !listEquals(textSelectionQuads, oldDelegate.textSelectionQuads) ||
        textSelectionStart != oldDelegate.textSelectionStart ||
        textSelectionEnd != oldDelegate.textSelectionEnd ||
        darkSurface != oldDelegate.darkSurface;
  }
}
