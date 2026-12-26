part of 'reader_scroll_view.dart';

extension _ReaderScrollGestures on ReaderScrollViewState {
  void _handleTapBlank() {
    if (_scrollPinching || _recentlyPinched) return;
    widget.onReaderChromeToggle?.call();
  }

  void _haltActiveScrollActivities() {
    final vCtrl = _scrollController;
    if (vCtrl != null && vCtrl.hasClients) {
      _programmaticScroll = true;
      try {
        vCtrl.jumpTo(vCtrl.position.pixels);
      } finally {
        _programmaticScroll = false;
      }
    }
    if (_horizontalController.hasClients) {
      _horizontalController.jumpTo(_horizontalController.position.pixels);
    }
  }

  void _applyZoomScrollTarget(double targetV, double targetH) {
    final vCtrl = _scrollController;
    if (vCtrl != null && vCtrl.hasClients) {
      // Update pixels directly BEFORE setState/layout so we never clamp against
      // the OLD zoom's maxScrollExtent (which caused rapid 0.4x -> 3.0x zoom on
      // deep pages to momentarily clamp onto an earlier page) and never fire
      // _onScrollChanged during the zoom transition.
      vCtrl.position.correctPixels(targetV);
    }
    if (_horizontalController.hasClients) {
      _horizontalController.position.correctPixels(targetH);
    }
    _pendingZoomScrollV = targetV;
    _pendingZoomScrollH = targetH;
    _pendingRestoreOffset = null;
    _pinnedAnchorIndex = null;
    _anchorTimer?.cancel();
    _anchorTimer = null;
    _scheduleZoomOffsetSync();
  }

  void _publishScrollZoom() {
    final z = scrollZoom;
    if ((_pinchZoomNotifier.value - z).abs() >= 0.005) {
      _pinchZoomNotifier.value = z;
    }
    final notifier = widget.zoomNotifier;
    if (notifier == null) return;
    if ((notifier.value - z).abs() >= 0.005) {
      notifier.value = z;
    }
  }

  void _updatePinchMatrix() {
    _pinchMatrixNotifier.value = Matrix4.identity()
      ..translateByDouble(_pinchTranslation.dx, _pinchTranslation.dy, 0.0, 1.0)
      ..scaleByDouble(_pinchScale, _pinchScale, 1.0, 1.0);
  }

  bool _samePageMetricsLayout(List<PageSummary> a, List<PageSummary> b) {
    if (identical(a, b)) return true;
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      final pa = a[i];
      final pb = b[i];
      if (identical(pa, pb)) continue;
      if (pa.id != pb.id ||
          pa.width != pb.width ||
          pa.height != pb.height ||
          pa.margins != pb.margins) {
        return false;
      }
    }
    return true;
  }

  ReaderScrollMetrics _metricsFor(
    List<PageSummary> pages,
    Size viewport,
    double zoom,
  ) {
    final existing = _metrics;
    final prevPages = _metricsPages;
    if (existing != null &&
        prevPages != null &&
        _metricsViewport == viewport &&
        _metricsZoom == zoom &&
        _samePageMetricsLayout(pages, prevPages)) {
      return existing;
    }
    final built = ReaderScrollMetrics(
      pages: pages,
      viewport: viewport,
      zoom: zoom,
    );
    _metrics = built;
    _metricsPages = List<PageSummary>.of(pages, growable: false);
    _metricsViewport = viewport;
    _metricsZoom = zoom;
    return built;
  }

  Future<void> _onLongPressSelectText(
    int index,
    String pageId,
    Offset pagePoint,
  ) async {
    final activeController = controller;
    if (_disposed ||
        !mounted ||
        activeController.isDisposed ||
        !activeController.meta.isBook ||
        !activeController.readerMode ||
        activeController.tool != EditorTool.hand) {
      return;
    }
    _anchorTimer?.cancel();
    _anchorTimer = null;
    _requestKeyboardFocus();
    final lines = await activeController.ensureReaderTextLinesForPageIndex(
      index,
    );
    if (_disposed ||
        !mounted ||
        !identical(controller, activeController) ||
        activeController.isDisposed ||
        index < 0 ||
        index >= activeController.pages.length ||
        activeController.pages[index].id != pageId) {
      return;
    }
    if (hitTestReaderTextLines(lines, pagePoint) == null) return;
    if (index != activeController.pageIndex ||
        activeController.page?.id != pageId) {
      var model = activeController.peekReaderPage(index);
      if (model == null || model.id != pageId) {
        model = await activeController.loadReaderPageModel(index);
        if (_disposed ||
            !mounted ||
            !identical(controller, activeController) ||
            activeController.isDisposed) {
          return;
        }
      }
      if (model == null || model.id != pageId) return;
      if (!_pinAnchorForTextSelection(index, pageId)) return;
    }
    if (activeController.selectWordAt(pagePoint)) {
      activeController.beginSelectionHandleDrag(isStart: false);
      unawaited(HapticFeedback.mediumImpact());
    }
  }

  void _onLongPressMoveText(int index, String pageId, Offset pagePoint) {
    final activeController = controller;
    if (_disposed ||
        !mounted ||
        activeController.isDisposed ||
        !activeController.meta.isBook ||
        !activeController.readerMode ||
        activeController.tool != EditorTool.hand ||
        !activeController.hasTextSelection ||
        activeController.pageIndex != index ||
        activeController.page?.id != pageId) {
      return;
    }
    activeController.updateSelectionHandleDrag(pagePoint);
  }

  void _onLongPressEndText() {
    if (_disposed || controller.isDisposed) return;
    controller.endSelectionHandleDrag();
  }

  void _onTextHandleDragStart(
    int index,
    String pageId,
    bool isStart,
    Offset pagePoint,
  ) {
    final activeController = controller;
    if (_disposed ||
        !mounted ||
        activeController.isDisposed ||
        !activeController.meta.isBook ||
        !activeController.readerMode ||
        !activeController.hasTextSelection) {
      return;
    }
    _anchorTimer?.cancel();
    _anchorTimer = null;
    _pinCurrentPageForTextSelection(index, pageId);
    if (!_textHandleDragging) {
      _setState(() => _textHandleDragging = true);
    }
    activeController.beginSelectionHandleDrag(isStart: isStart);
    activeController.updateSelectionHandleDrag(pagePoint);
  }

  void _onTextHandleDragUpdate(Offset pagePoint) {
    if (_disposed || controller.isDisposed || !controller.hasTextSelection) {
      return;
    }
    controller.updateSelectionHandleDrag(pagePoint);
  }

  void _onTextHandleDragEnd() {
    if (!_disposed && !controller.isDisposed) {
      controller.endSelectionHandleDrag();
    }
    if (!mounted || _disposed || !_textHandleDragging) return;
    _setState(() => _textHandleDragging = false);
  }

  void _scheduleZoomOffsetSync() {
    if (_zoomSyncScheduled || _disposed) return;
    _zoomSyncScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _zoomSyncScheduled = false;
      if (!mounted || _disposed) return;
      final targetV = _pendingZoomScrollV;
      final targetH = _pendingZoomScrollH;
      _pendingZoomScrollV = null;
      _pendingZoomScrollH = null;
      if (_scrollPinching) return;
      final vCtrl = _scrollController;
      if (targetV != null && vCtrl != null && vCtrl.hasClients) {
        final pos = vCtrl.position;
        final clampedV = targetV
            .clamp(pos.minScrollExtent, pos.maxScrollExtent)
            .toDouble();
        if ((clampedV - pos.pixels).abs() > 0.25) {
          _programmaticScroll = true;
          try {
            vCtrl.jumpTo(clampedV);
          } finally {
            _programmaticScroll = false;
          }
        }
        final metrics = _metrics;
        if (metrics != null && metrics.pageCount > 0) {
          final anchor = _clampedIndex(
            metrics.anchorPageForScrollOffset(clampedV),
          );
          _anchorIndex = anchor;
          _lastAnchorPageId = _pageIdAt(anchor);
          controller.noteReaderScrollAnchor(anchor);
          _scheduleWindowUpdate();
          _scheduleAnchorSync();
        }
      }
      if (targetH != null && _horizontalController.hasClients) {
        final pos = _horizontalController.position;
        final clampedH = targetH
            .clamp(pos.minScrollExtent, pos.maxScrollExtent)
            .toDouble();
        if ((clampedH - pos.pixels).abs() > 0.25) {
          _horizontalController.jumpTo(clampedH);
        }
      }
      _scheduleScrollZoomTiles();
    });
  }

  void _onHorizontalScrollChanged() {
    if (!mounted || _disposed || _scrollPinching || _pinchLockActive) return;
    _scheduleScrollZoomTiles();
  }

  void _scheduleScrollZoomTiles() {
    if (!mounted || _disposed || _scrollPinching || controller.isDisposed) {
      return;
    }
    if (!controller.meta.isBook ||
        !controller.readerMode ||
        controller.readerLayout != ReaderLayout.scroll) {
      return;
    }
    final metrics = _metrics;
    final vCtrl = _scrollController;
    if (metrics == null ||
        vCtrl == null ||
        !vCtrl.hasClients ||
        metrics.viewport.width <= 0 ||
        metrics.viewport.height <= 0) {
      return;
    }
    final viewport = metrics.viewport;
    final v0 = vCtrl.position.pixels;
    final h0 = _horizontalController.hasClients
        ? _horizontalController.position.pixels
        : 0.0;
    final visible = metrics.visibleRange(v0);
    if (visible.first < 0) {
      controller.updateScrollZoomTiles(const []);
      return;
    }
    final pages = controller.pages;
    final requests =
        <
          ({
            PageSummary summary,
            ui.Rect visiblePageRect,
            double effectiveScale,
          })
        >[];
    for (var i = visible.first; i <= visible.last && requests.length < 2; i++) {
      if (i < 0 || i >= pages.length) continue;
      final summary = pages[i];
      if (summary.isNotePage || summary.sourceIndex == null) continue;
      final scale = metrics.scaleFor(i);
      if (!scale.isFinite || scale <= 0) continue;
      final effectiveScale = scale * _devicePixelRatio;
      final pageTop = metrics.offsetForPage(i);
      final visLeft = (h0 - metrics.pageLeft) / scale - summary.margins.left;
      final visTop = (v0 - pageTop) / scale - summary.margins.top;
      final visRight =
          (h0 + viewport.width - metrics.pageLeft) / scale -
          summary.margins.left;
      final visBottom =
          (v0 + viewport.height - pageTop) / scale - summary.margins.top;
      final rect = ui.Rect.fromLTRB(visLeft, visTop, visRight, visBottom);
      if (rect.isEmpty) continue;
      requests.add((
        summary: summary,
        visiblePageRect: rect,
        effectiveScale: effectiveScale,
      ));
    }
    controller.updateScrollZoomTiles(requests);
  }

  Offset _clampPinchTranslation(Offset candidate, double scale) {
    final metrics = _metrics;
    final vCtrl = _scrollController;
    if (metrics == null ||
        vCtrl == null ||
        !vCtrl.hasClients ||
        metrics.viewport.width <= 0 ||
        metrics.viewport.height <= 0) {
      return candidate;
    }
    final viewport = metrics.viewport;
    final h0 = _pendingZoomScrollH ??
        (_horizontalController.hasClients
            ? _horizontalController.position.pixels
            : 0.0);
    final v0 = _pendingZoomScrollV ?? vCtrl.position.pixels;

    // Keep transformed page horizontally centered when narrower than viewport,
    // and strictly within [viewport.width - scaledPageWidth, 0] when wider so
    // releasing fingers never snaps horizontally.
    final pLeft = metrics.pageLeft - h0;
    final pRight = pLeft + metrics.pageWidth;
    final scaledPageWidth = metrics.pageWidth * scale;
    final double tx;
    if (scaledPageWidth <= viewport.width) {
      tx = viewport.width / 2 - scale * ((pLeft + pRight) / 2);
    } else {
      final minTx = viewport.width - scale * pRight;
      final maxTx = -scale * pLeft;
      tx = candidate.dx.clamp(minTx, maxTx).toDouble();
    }

    // Keep transformed scroll extent within BOTH document bounds and the
    // currently visible viewport span so vigorous pinch-in / pinch-out can
    // never drift far into off-screen pages and teleport on release.
    final scaledTotalH = metrics.totalExtent * scale;
    final double docMinTy;
    final double docMaxTy;
    if (scaledTotalH <= viewport.height) {
      docMinTy = scale * v0;
      docMaxTy = scale * v0;
    } else {
      docMinTy = viewport.height - scale * (metrics.totalExtent - v0);
      docMaxTy = scale * v0;
    }
    final double viewMinTy;
    final double viewMaxTy;
    if (scale >= 1.0) {
      viewMinTy = viewport.height * (1.0 - scale);
      viewMaxTy = 0.0;
    } else {
      viewMinTy = 0.0;
      viewMaxTy = viewport.height * (1.0 - scale);
    }
    final minTy = math.max(docMinTy, viewMinTy);
    final maxTy = math.min(docMaxTy, viewMaxTy);
    final double ty = minTy <= maxTy
        ? candidate.dy.clamp(minTy, maxTy).toDouble()
        : candidate.dy.clamp(docMinTy, docMaxTy).toDouble();
    return Offset(tx, ty);
  }

  void _commitScrollPinch() {
    final finalScale = _pinchScale;
    final finalTranslation = _pinchTranslation;
    final rawZoom = (_scrollZoom * finalScale)
        .clamp(kReaderScrollMinZoom, kReaderScrollMaxZoom)
        .toDouble();
    final targetZoom = (rawZoom - 1.0).abs() < 0.015 ? 1.0 : rawZoom;

    final oldMetrics = _metrics;
    final vCtrl = _scrollController;
    final pages = controller.pages;
    if (oldMetrics != null &&
        vCtrl != null &&
        vCtrl.hasClients &&
        pages.isNotEmpty &&
        oldMetrics.viewport.width > 0 &&
        oldMetrics.viewport.height > 0 &&
        finalScale > 0) {
      final viewport = oldMetrics.viewport;
      final focus = viewport.center(Offset.zero);
      final baseMetrics = (oldMetrics.zoom - _scrollZoom).abs() < 0.0001
          ? oldMetrics
          : ReaderScrollMetrics(
              pages: pages,
              viewport: viewport,
              zoom: _scrollZoom,
            );
      // Invert the live GPU transform at viewport center to find the exact
      // pre-pinch viewport point currently sitting at the center of the screen.
      final basePt = (focus - finalTranslation) / finalScale;
      final oldV = _pendingZoomScrollV ?? vCtrl.position.pixels;
      final oldH = _pendingZoomScrollH ??
          (_horizontalController.hasClients
              ? _horizontalController.position.pixels
              : 0.0);

      final contentY = oldV + basePt.dy;
      final pageIndex = baseMetrics.pageAtScrollOffset(contentY);
      final oldPageTop = baseMetrics.offsetForPage(pageIndex);
      final oldPageHeight = math.max(1.0, baseMetrics.extentFor(pageIndex));
      final pageFracY = (contentY - oldPageTop) / oldPageHeight;

      final contentX = oldH + basePt.dx;
      final oldPageWidth = math.max(1.0, baseMetrics.pageWidth);
      final pageFracX = (contentX - baseMetrics.pageLeft) / oldPageWidth;

      final newMetrics = ReaderScrollMetrics(
        pages: pages,
        viewport: viewport,
        zoom: targetZoom,
      );
      final targetV = (newMetrics.offsetForPage(pageIndex) +
              pageFracY * newMetrics.extentFor(pageIndex) -
              focus.dy)
          .clamp(0.0, newMetrics.maxScrollExtent)
          .toDouble();
      final maxH = math.max(0.0, newMetrics.contentWidth - viewport.width);
      final targetH = maxH <= 0.5
          ? 0.0
          : (newMetrics.pageLeft +
                  pageFracX * newMetrics.pageWidth -
                  focus.dx)
              .clamp(0.0, maxH)
              .toDouble();
      _applyZoomScrollTarget(targetV, targetH);
    }

    _pinchScale = 1.0;
    _pinchTranslation = Offset.zero;
    _pinchMatrixNotifier.value = Matrix4.identity();
    _setState(() {
      _scrollZoom = targetZoom;
      _scrollPinching = false;
    });
    _publishScrollZoom();
  }

  void _onScrollPointerDown(PointerDownEvent event) {
    _requestKeyboardFocus();
    if (event.kind == PointerDeviceKind.touch) {
      _pinchTouches[event.pointer] = event.localPosition;
      if (_pinchTouches.length >= 2) {
        final pts = _pinchTouches.values.take(2).toList(growable: false);
        _pinchLastCenter = (pts[0] + pts[1]) / 2;
        _pinchLastDistance = math.max(1.0, (pts[0] - pts[1]).distance);
        if (!_scrollPinching) {
          _cancelZoomAnimation(snap: false);
          _cancelActiveTextGesture();
          // Immediately terminate any Finger-1 DragScrollActivity or fling so
          // scrolling never fights the 2-finger pinch.
          _haltActiveScrollActivities();
          _pinchScale = 1.0;
          _pinchTranslation = Offset.zero;
          _pinchMatrixNotifier.value = Matrix4.identity();
          _setState(() {
            _scrollPinching = true;
            _pinchLockActive = true;
          });
        }
      }
    }
  }

  void _onScrollPointerMove(PointerMoveEvent event) {
    if (!_pinchTouches.containsKey(event.pointer)) return;
    _pinchTouches[event.pointer] = event.localPosition;
    if (!_scrollPinching || _pinchTouches.length < 2) return;
    final pts = _pinchTouches.values.take(2).toList(growable: false);
    final center = (pts[0] + pts[1]) / 2;
    final distance = math.max(1.0, (pts[0] - pts[1]).distance);
    final prevScale = _pinchScale;
    final ratio = distance / math.max(1.0, _pinchLastDistance);
    final nextEffectiveZoom = (_scrollZoom * prevScale * ratio)
        .clamp(kReaderScrollMinZoom, kReaderScrollMaxZoom)
        .toDouble();
    final nextScale = nextEffectiveZoom / _scrollZoom;
    final appliedRatio = nextScale / math.max(0.0001, prevScale);
    final nextTranslation = _clampPinchTranslation(
      (_pinchTranslation - _pinchLastCenter) * appliedRatio + center,
      nextScale,
    );
    _pinchLastCenter = center;
    _pinchLastDistance = distance;
    _pinchScale = nextScale;
    _pinchTranslation = nextTranslation;
    _updatePinchMatrix();
    _publishScrollZoom();
  }

  void _onScrollPointerEnd(int pointer) {
    if (_pinchTouches.remove(pointer) == null) return;
    if (_scrollPinching && _pinchTouches.length < 2) {
      _lastPinchEndTime = DateTime.now();
      _commitScrollPinch();
      if (_pinchTouches.isEmpty && _pinchLockActive) {
        _setState(() => _pinchLockActive = false);
      }
    } else if (_pinchTouches.isEmpty && _pinchLockActive) {
      _lastPinchEndTime = DateTime.now();
      _setState(() => _pinchLockActive = false);
    } else if (_pinchTouches.length >= 2) {
      final pts = _pinchTouches.values.take(2).toList(growable: false);
      _pinchLastCenter = (pts[0] + pts[1]) / 2;
      _pinchLastDistance = math.max(1.0, (pts[0] - pts[1]).distance);
    }
  }

  void _onScrollPointerSignal(PointerSignalEvent event) {
    _requestKeyboardFocus();
    if (event is PointerScrollEvent) {
      final kb = HardwareKeyboard.instance;
      if (kb.isControlPressed || kb.isMetaPressed) {
        final dy = event.scrollDelta.dy;
        if (dy == 0) return;
        _cancelZoomAnimation();
        final factor = dy < 0 ? 1.15 : (1 / 1.15);
        setScrollZoom(
          _scrollZoom * factor,
          focalViewportPoint: event.localPosition,
        );
      }
    }
  }

  void _onScrollPanZoomStart(PointerPanZoomStartEvent event) {
    _requestKeyboardFocus();
    _cancelZoomAnimation();
    _haltActiveScrollActivities();
    _trackpadBaseZoom = _scrollZoom;
  }

  void _onScrollPanZoomUpdate(PointerPanZoomUpdateEvent event) {
    if ((event.scale - 1.0).abs() > 0.005 || event.panDelta != Offset.zero) {
      final targetZoom = _trackpadBaseZoom * event.scale;
      setScrollZoom(
        targetZoom,
        focalViewportPoint: event.localPosition,
        panDelta: event.panDelta,
      );
    }
  }

  void _onCommitScrollStroke(
    int pageIndex,
    List<Offset> points,
    List<double> pressures,
    bool highlighter,
    BrushKind brush,
  ) {
    if (_disposed || controller.isDisposed || controller.readOnly) return;
    _syncingFromScroll = true;
    try {
      final processed = postProcessCompletedStroke(
        points: points,
        pressures: pressures,
        highlighter: highlighter,
        brush: brush,
        strokeWidth:
            highlighter ? controller.highlighterWidth : controller.penWidth,
        wasQuickShapeSnapped: false,
        wasRulerSnapped: false,
        scribbleToEraseEnabled: controller.brushState.scribbleToErase,
        smartStraightHighlighterEnabled:
            controller.brushState.smartStraightHighlighter,
        tryScribbleErase: (scribblePts, radius) =>
            controller.scribbleEraseScrollStrokes(
              pageIndex,
              scribblePts,
              extraRadius: radius,
            ),
      );
      if (processed.erasedCount > 0) {
        unawaited(HapticFeedback.mediumImpact());
        _observedControllerPageIndex = controller.pageIndex;
        _lastSyncedAnchorIndex = controller.pageIndex;
        return;
      }
      final ok = controller.addScrollStroke(
        pageIndex,
        processed.points,
        processed.pressures,
        highlighter,
        brush: brush,
      );
      if (ok) {
        _observedControllerPageIndex = controller.pageIndex;
        _lastSyncedAnchorIndex = controller.pageIndex;
      }
    } finally {
      _syncingFromScroll = false;
    }
  }

  void _onEraseScrollSegment(int pageIndex, Offset from, Offset to) {
    if (_disposed || controller.isDisposed || controller.readOnly) return;
    _syncingFromScroll = true;
    try {
      final ok = controller.eraseScrollSegment(pageIndex, from, to);
      if (ok) {
        _observedControllerPageIndex = controller.pageIndex;
        _lastSyncedAnchorIndex = controller.pageIndex;
      }
    } finally {
      _syncingFromScroll = false;
    }
  }

  void _onEraseScrollEnd() {
    if (_disposed || controller.isDisposed) return;
    _syncingFromScroll = true;
    try {
      controller.eraseScrollEnd();
    } finally {
      _syncingFromScroll = false;
    }
  }

  void _scheduleReaderInfoLoad() {
    if (_disposed || !mounted || _readerInfoLoadScheduled) return;
    if (!_shouldAutoLoadReaderInfo) return;
    _readerInfoLoadScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _readerInfoLoadScheduled = false;
      if (!mounted || _disposed) return;
      maybeAutoLoadReaderInfo(controller);
    });
  }

  int? _outgoingAnchorIndexFor(EditorController oldController) {
    if (oldController.pages.isEmpty) return null;
    final metrics = _metrics;
    final scrollController = _scrollController;
    int candidate;
    if (metrics != null && metrics.pageCount == oldController.pages.length) {
      if (_pinnedAnchorIndex != null) {
        candidate = _pinnedAnchorIndex!;
      } else if (scrollController != null && scrollController.hasClients) {
        candidate = metrics.anchorPageForScrollOffset(
          scrollController.position.pixels,
        );
      } else {
        candidate = _anchorIndex;
      }
      candidate = candidate.clamp(0, metrics.pageCount - 1).toInt();
    } else {
      candidate = oldController.pageIndex.clamp(
        0,
        oldController.pages.length - 1,
      );
    }
    return candidate;
  }

  void _commitOutgoingAnchor(EditorController oldController) {
    if (oldController.isDisposed) return;
    final target = _outgoingAnchorIndexFor(oldController);
    if (target == null) return;
    final pages = oldController.pages;
    final pageId = pages[target].id;
    if (oldController.peekReaderPage(target) != null) {
      oldController.syncReaderScrollPage(target, notify: false);
      return;
    }
    unawaited(() async {
      final model = await oldController.loadReaderPageModel(target);
      if (model == null || model.id != pageId || oldController.isDisposed) {
        return;
      }
      final index = oldController.pages.indexWhere((p) => p.id == pageId);
      if (index < 0) return;
      oldController.syncReaderScrollPage(index, notify: false);
    }());
  }

  void _resetForNewController() {
    _cancelZoomAnimation();
    _anchorTimer?.cancel();
    _anchorTimer = null;
    _windowTimer?.cancel();
    _windowTimer = null;
    final oldScrollController = _scrollController;
    _scrollController = null;
    if (oldScrollController != null) {
      oldScrollController.removeListener(_onScrollChanged);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        oldScrollController.dispose();
      });
    }
    _metrics = null;
    _pagesSignature = _signatureFor(controller.pages);
    _observedControllerPageIndex = controller.pageIndex;
    final clamped = _clampedIndex(controller.pageIndex);
    _anchorIndex = clamped;
    _lastSyncedAnchorIndex = clamped;
    _lastAnchorPageId = _pageIdAt(clamped);
    _lastReportedWindow = const [];
    _lastReportedAnchor = -1;
    _programmaticScroll = false;
    _syncingFromScroll = false;
    _pendingJumpPageIndex = null;
    _pendingControllerJumpIndex = null;
    _pendingSearchTargetIndex = null;
    _pendingSearchTargetPagePoint = null;
    _pendingRestoreAnchorId = null;
    _pendingRestoreOffset = null;
    _pendingResizeAnchorIndex = null;
    _pendingActionScheduled = false;
    _pinnedAnchorIndex = clamped != 0 ? clamped : null;
    _observedSearchResult = controller.bookSearchResult;
    _observedActiveSearchMatchIndex = controller.activeSearchMatchIndex;
    _observedSearchNavigationGeneration =
        controller.searchNavigationGeneration;
    _resetTextSelectionGesture();
    _textHandleDragging = false;
    _pinchTouches.clear();
    _scrollPinching = false;
    _pinchLockActive = false;
    _pinchScale = 1.0;
    _pinchTranslation = Offset.zero;
    _pinchMatrixNotifier.value = Matrix4.identity();
    _scrollZoom = 1.0;
    _metrics = null;
    _metricsPages = null;
    _publishScrollZoom();
    _pendingZoomScrollV = null;
    _pendingZoomScrollH = null;
    if (_horizontalController.hasClients) {
      _horizontalController.jumpTo(0);
    }
    _scrollSessionId++;
    _mountedTiles.clear();
    _staticPictureRecordCount = 0;
    _debugTileBuildCount = 0;
    _debugBuiltPageIndexes.clear();
  }
}
