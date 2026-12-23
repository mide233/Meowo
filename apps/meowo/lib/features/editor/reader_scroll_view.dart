import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/anchored_menu.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/theme.dart';
import 'book_raster.dart';
import 'editor_bars.dart';
import 'asset_cache.dart';
import 'editor_controller.dart';
import 'ink_gestures.dart';
import 'ink_smoother.dart';
import 'page_painter.dart';
import 'reader_overlays.dart';
import 'reader_text_selection.dart';
import 'reader_ui.dart';

part 'reader_scroll_metrics.dart';
part 'reader_page_tile.dart';

class ReaderScrollView extends StatefulWidget {
  const ReaderScrollView({
    super.key,
    required this.controller,
    this.onReaderChromeToggle,
    this.onExternalLinkTap,
    this.onOpenWikiLink,
    this.onSaveFailure,
    this.keyboardFocusNode,
    this.zoomNotifier,
    this.bottomOverlayInset = 104,
    this.readerChromeVisible = true,
  });

  final EditorController controller;
  final VoidCallback? onReaderChromeToggle;
  final ValueChanged<BookLink>? onExternalLinkTap;
  final ValueChanged<String>? onOpenWikiLink;
  final VoidCallback? onSaveFailure;
  final FocusNode? keyboardFocusNode;
  final ValueNotifier<double>? zoomNotifier;
  final double bottomOverlayInset;
  final bool readerChromeVisible;

  @override
  State<ReaderScrollView> createState() => ReaderScrollViewState();
}

class ReaderScrollViewState extends State<ReaderScrollView> {
  ScrollController? _scrollController;
  final ScrollController _horizontalController = ScrollController();
  ReaderScrollMetrics? _metrics;
  List<PageSummary>? _metricsPages;
  Size _metricsViewport = Size.zero;
  double _metricsZoom = 1.0;
  final ValueNotifier<Matrix4> _pinchMatrixNotifier = ValueNotifier<Matrix4>(
    Matrix4.identity(),
  );
  final ValueNotifier<double> _pinchZoomNotifier = ValueNotifier<double>(1.0);
  Timer? _anchorTimer;
  Timer? _windowTimer;
  DateTime? _lastWindowReportAt;
  int _scrollDirection = 1;
  double _lastScrollOffset = 0.0;
  bool _textHandleDragging = false;
  List<String> _pagesSignature = const [];
  int _observedControllerPageIndex = 0;
  String? _lastAnchorPageId;
  int _anchorIndex = 0;
  int _lastSyncedAnchorIndex = -1;
  List<int> _lastReportedWindow = const [];
  int _lastReportedAnchor = -1;
  bool _programmaticScroll = false;
  bool _syncingFromScroll = false;
  int? _pendingJumpPageIndex;
  int? _pendingControllerJumpIndex;
  String? _pendingRestoreAnchorId;
  double? _pendingRestoreOffset;
  bool _pendingActionScheduled = false;
  final Map<Object, int> _mountedTiles = {};
  int _staticPictureRecordCount = 0;
  bool _disposed = false;
  int? _pinnedAnchorIndex;
  int? _pendingResizeAnchorIndex;
  int _scrollSessionId = 0;
  bool _readerInfoLoadScheduled = false;
  int _debugTileBuildCount = 0;
  final Set<int> _debugBuiltPageIndexes = {};
  double _scrollZoom = 1.0;
  final Map<int, Offset> _pinchTouches = {};
  bool _scrollPinching = false;
  bool _pinchLockActive = false;
  double _pinchScale = 1.0;
  Offset _pinchTranslation = Offset.zero;
  Offset _pinchLastCenter = Offset.zero;
  double _pinchLastDistance = 1.0;
  double _trackpadBaseZoom = 1.0;
  DateTime? _lastPinchEndTime;
  double? _pendingZoomScrollV;
  double? _pendingZoomScrollH;
  bool _zoomSyncScheduled = false;
  double _devicePixelRatio = 1.0;

  double get scrollZoom => (_scrollZoom * _pinchScale)
      .clamp(kReaderScrollMinZoom, kReaderScrollMaxZoom)
      .toDouble();

  /// Read-only live anchor page index in continuous scroll mode (avoids
  /// flushing or mutating state when copying the current page link).
  int get currentAnchorIndex => _anchorIndex;

  bool get _recentlyPinched {
    final ended = _lastPinchEndTime;
    if (ended == null) return false;
    return DateTime.now().difference(ended) < const Duration(milliseconds: 220);
  }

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

  void setScrollZoom(
    double nextZoom, {
    Offset? focalViewportPoint,
    Offset panDelta = Offset.zero,
  }) {
    if (_disposed || !mounted) return;
    final clamped = nextZoom.isFinite
        ? nextZoom.clamp(kReaderScrollMinZoom, kReaderScrollMaxZoom).toDouble()
        : 1.0;
    final snapped = (clamped - 1.0).abs() < 0.015 ? 1.0 : clamped;
    final zoomChanged = (snapped - _scrollZoom).abs() >= 0.002;
    final hasPan = panDelta.distanceSquared > 0.25;
    if (!zoomChanged && !hasPan) return;

    _haltActiveScrollActivities();

    final oldMetrics = _metrics;
    final vCtrl = _scrollController;
    final pages = controller.pages;
    if (oldMetrics != null &&
        vCtrl != null &&
        vCtrl.hasClients &&
        pages.isNotEmpty &&
        oldMetrics.viewport.width > 0 &&
        oldMetrics.viewport.height > 0) {
      final viewport = oldMetrics.viewport;
      final focus = focalViewportPoint ?? viewport.center(Offset.zero);
      final baseMetrics = (oldMetrics.zoom - _scrollZoom).abs() < 0.0001
          ? oldMetrics
          : ReaderScrollMetrics(
              pages: pages,
              viewport: viewport,
              zoom: _scrollZoom,
            );
      final oldV = _pendingZoomScrollV ?? vCtrl.position.pixels;
      final oldH = _pendingZoomScrollH ??
          (_horizontalController.hasClients
              ? _horizontalController.position.pixels
              : 0.0);

      final contentY = oldV + focus.dy;
      final pageIndex = baseMetrics.pageAtScrollOffset(contentY);
      final oldPageTop = baseMetrics.offsetForPage(pageIndex);
      final oldPageHeight = math.max(1.0, baseMetrics.extentFor(pageIndex));
      final pageFracY = (contentY - oldPageTop) / oldPageHeight;

      final contentX = oldH + focus.dx;
      final oldPageWidth = math.max(1.0, baseMetrics.pageWidth);
      final pageFracX = (contentX - baseMetrics.pageLeft) / oldPageWidth;

      final newMetrics = ReaderScrollMetrics(
        pages: pages,
        viewport: viewport,
        zoom: snapped,
      );
      final targetV = (newMetrics.offsetForPage(pageIndex) +
              pageFracY * newMetrics.extentFor(pageIndex) -
              focus.dy -
              panDelta.dy)
          .clamp(0.0, newMetrics.maxScrollExtent)
          .toDouble();
      final maxH = math.max(0.0, newMetrics.contentWidth - viewport.width);
      final targetH = maxH <= 0.5
          ? 0.0
          : (newMetrics.pageLeft +
                  pageFracX * newMetrics.pageWidth -
                  focus.dx -
                  panDelta.dx)
              .clamp(0.0, maxH)
              .toDouble();
      _applyZoomScrollTarget(targetV, targetH);
    }

    if (zoomChanged) {
      setState(() => _scrollZoom = snapped);
      _publishScrollZoom();
    }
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

  void zoomBy(double factor) {
    if (!factor.isFinite || factor <= 0) return;
    setScrollZoom(_scrollZoom * factor);
  }

  void resetZoom() {
    setScrollZoom(1.0);
  }

  void toggleDoubleTapZoom(Offset globalPosition) {
    if (_disposed || !mounted || _scrollPinching) return;
    final box = context.findRenderObject() as RenderBox?;
    final local = box?.globalToLocal(globalPosition);
    final targetZoom = _scrollZoom > 1.35 ? 1.0 : 2.0;
    unawaited(HapticFeedback.selectionClick());
    setScrollZoom(targetZoom, focalViewportPoint: local);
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
    activeController.setSelectionHandle(start: false, pagePoint: pagePoint);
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
      setState(() => _textHandleDragging = true);
    }
    activeController.setSelectionHandle(start: isStart, pagePoint: pagePoint);
  }

  void _onTextHandleDragUpdate(bool isStart, Offset pagePoint) {
    if (_disposed || controller.isDisposed || !controller.hasTextSelection) {
      return;
    }
    controller.setSelectionHandle(start: isStart, pagePoint: pagePoint);
  }

  void _onTextHandleDragEnd() {
    if (!mounted || _disposed || !_textHandleDragging) return;
    setState(() => _textHandleDragging = false);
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
    setState(() {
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
          _cancelActiveTextGesture();
          // Immediately terminate any Finger-1 DragScrollActivity or fling so
          // scrolling never fights the 2-finger pinch.
          _haltActiveScrollActivities();
          _pinchScale = 1.0;
          _pinchTranslation = Offset.zero;
          _pinchMatrixNotifier.value = Matrix4.identity();
          setState(() {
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
        setState(() => _pinchLockActive = false);
      }
    } else if (_pinchTouches.isEmpty && _pinchLockActive) {
      _lastPinchEndTime = DateTime.now();
      setState(() => _pinchLockActive = false);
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

  // Search target observation and pending active-match jump.
  int? _pendingSearchTargetIndex;
  Offset? _pendingSearchTargetPagePoint;
  BookSearchResult? _observedSearchResult;
  int _observedActiveSearchMatchIndex = -1;
  int _observedSearchNavigationGeneration = 0;

  // Single-page continuous-scroll text selection gesture state.
  int? _textSelectPointer;
  double _textSelectPointerScale = 1.0;
  Offset? _textSelectStartPoint;
  Offset? _textSelectLastPoint;
  bool _textSelectOutside = false;
  bool _textSelectMoved = false;
  int _textSelectHandleIndex = -1;
  bool _textSelecting = false;
  bool _textSelectCreatedSelection = false;
  bool _textSelectPending = false;
  bool _textSelectReleased = false;
  int _textPrepGeneration = 0;
  bool _clearTextSelectionScheduled = false;

  EditorController get controller => widget.controller;

  @visibleForTesting
  ReaderScrollMetrics? get debugMetrics => _metrics;

  @visibleForTesting
  double get debugScrollOffset {
    final controller = _scrollController;
    if (controller != null && controller.hasClients) {
      return controller.position.pixels;
    }
    return 0;
  }

  @visibleForTesting
  int get debugAnchorIndex => _anchorIndex;

  @visibleForTesting
  int? get debugPinnedAnchorIndex => _pinnedAnchorIndex;

  @visibleForTesting
  int get debugStaticPictureRecordCount => _staticPictureRecordCount;

  @visibleForTesting
  int get debugMountedTileCount => _mountedTiles.length;

  @visibleForTesting
  int get debugTileBuildCount => _debugTileBuildCount;

  @visibleForTesting
  Set<int> get debugBuiltPageIndexes =>
      Set.unmodifiable(_debugBuiltPageIndexes);

  @visibleForTesting
  Set<int> get debugMountedPageIndexes =>
      Set.unmodifiable(_mountedTiles.values);

  @visibleForTesting
  ScrollController? get scrollController => _scrollController;

  @visibleForTesting
  int? get debugPendingSearchTargetIndex => _pendingSearchTargetIndex;

  @override
  void initState() {
    super.initState();
    _horizontalController.addListener(_onHorizontalScrollChanged);
    controller.addListener(_onControllerChanged);
    _pagesSignature = _signatureFor(controller.pages);
    _observedControllerPageIndex = controller.pageIndex;
    _anchorIndex = controller.pageIndex;
    _lastSyncedAnchorIndex = controller.pageIndex;
    _lastAnchorPageId = _pageIdAt(controller.pageIndex);
    _observedSearchResult = controller.bookSearchResult;
    _observedActiveSearchMatchIndex = controller.activeSearchMatchIndex;
    _observedSearchNavigationGeneration =
        controller.searchNavigationGeneration;
    _scheduleReaderInfoLoad();
  }

  @override
  void didUpdateWidget(covariant ReaderScrollView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      final outgoing = oldWidget.controller;
      final incoming = widget.controller;
      _resetTextSelectionGesture();
      _commitOutgoingAnchor(outgoing);
      outgoing.removeListener(_onControllerChanged);
      incoming.addListener(_onControllerChanged);
      _resetForNewController();
      scheduleMicrotask(() {
        if (!outgoing.isDisposed) outgoing.clearTextSelection();
        if (!incoming.isDisposed) incoming.clearTextSelection();
      });
      _scheduleReaderInfoLoad();
    }
  }

  bool get _shouldAutoLoadReaderInfo {
    final active = controller;
    return !active.isDisposed &&
        active.meta.isBook &&
        active.readerMode &&
        active.readerInfo == null &&
        !active.readerInfoLoading &&
        active.readerInfoError == null;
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

  @override
  void dispose() {
    final outgoing = controller;
    _resetTextSelectionGesture();
    _pendingSearchTargetIndex = null;
    _pendingSearchTargetPagePoint = null;
    if (!outgoing.isDisposed) {
      _commitOutgoingAnchor(outgoing);
    }
    _disposed = true;
    _anchorTimer?.cancel();
    _windowTimer?.cancel();
    controller.removeListener(_onControllerChanged);
    _scrollController?.removeListener(_onScrollChanged);
    _scrollController?.dispose();
    _horizontalController.removeListener(_onHorizontalScrollChanged);
    _horizontalController.dispose();
    _pinchMatrixNotifier.dispose();
    _pinchZoomNotifier.dispose();
    if (!outgoing.isDisposed) {
      scheduleMicrotask(() {
        if (!outgoing.isDisposed) outgoing.clearTextSelection();
      });
    }
    super.dispose();
  }

  List<String> _signatureFor(List<PageSummary> pages) =>
      [for (final page in pages) page.id];

  int _clampedIndex(int index) {
    final pages = controller.pages;
    if (pages.isEmpty) return 0;
    return index.clamp(0, pages.length - 1).toInt();
  }

  String? _pageIdAt(int index) {
    final pages = controller.pages;
    if (index < 0 || index >= pages.length) return null;
    return pages[index].id;
  }

  void _requestKeyboardFocus() {
    widget.keyboardFocusNode?.requestFocus();
  }

  void _onTileMounted(Object token, int index) {
    _mountedTiles[token] = index;
  }

  void _onTileIndexChanged(Object token, int index) {
    if (_mountedTiles.containsKey(token)) _mountedTiles[token] = index;
  }

  void _onTileDisposed(Object token) {
    _mountedTiles.remove(token);
  }

  void _onStaticPictureRecorded() {
    _staticPictureRecordCount++;
  }

  int _currentAnchorIndexFor([ReaderScrollMetrics? metrics]) {
    final activeMetrics = metrics ?? _metrics;
    if (activeMetrics == null || activeMetrics.pageCount == 0) {
      return _clampedIndex(controller.pageIndex);
    }
    final pinned = _pinnedAnchorIndex;
    if (pinned != null) {
      return pinned.clamp(0, activeMetrics.pageCount - 1).toInt();
    }
    return activeMetrics
        .anchorPageForScrollOffset(debugScrollOffset)
        .clamp(0, activeMetrics.pageCount - 1)
        .toInt();
  }

  void _clearPendingSearchTarget() {
    _pendingSearchTargetIndex = null;
    _pendingSearchTargetPagePoint = null;
  }

  int? _documentIndexForSourceIndex(int sourceIndex) {
    final pages = controller.pages;
    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      if (!page.isNotePage && page.sourceIndex == sourceIndex) return i;
    }
    return null;
  }

  bool get _isScrollTextSelectionActive =>
      !_disposed &&
      mounted &&
      !controller.isDisposed &&
      controller.meta.isBook &&
      controller.readerMode &&
      controller.readerLayout == ReaderLayout.scroll &&
      controller.tool == EditorTool.textSelect;

  void _resetTextSelectionGesture() {
    _textSelectPointer = null;
    _textSelectPointerScale = 1.0;
    _textSelectStartPoint = null;
    _textSelectLastPoint = null;
    _textSelectOutside = false;
    _textSelectMoved = false;
    _textSelectHandleIndex = -1;
    _textSelecting = false;
    _textSelectCreatedSelection = false;
    _textSelectPending = false;
    _textSelectReleased = false;
    _textPrepGeneration++;
  }

  void _clearTextSelectionForNavigation() {
    _resetTextSelectionGesture();
    if (!controller.isDisposed) controller.clearTextSelection();
  }

  void _pinCurrentPageForTextSelection(int index, String pageId) {
    _anchorTimer?.cancel();
    _anchorTimer = null;
    _pinnedAnchorIndex = index;
    _anchorIndex = index;
    _lastAnchorPageId = pageId;
    _lastSyncedAnchorIndex = index;
    controller.noteReaderScrollAnchor(index);
  }

  void _resumeAnchorSyncIfPending() {
    if (_disposed || controller.isDisposed) return;
    if (!controller.meta.isBook ||
        !controller.readerMode ||
        controller.readerLayout != ReaderLayout.scroll) {
      return;
    }
    final target = _clampedIndex(_anchorIndex);
    if (controller.pageIndex == target &&
        target == _lastSyncedAnchorIndex) {
      return;
    }
    _scheduleAnchorSync();
  }

  void _abortTextSelectionAttempt(EditorController activeController) {
    _resetTextSelectionGesture();
    if (!activeController.isDisposed) {
      activeController.clearTextSelection();
    }
    _resumeAnchorSyncIfPending();
  }

  void _cancelActiveTextGesture() {
    final created = _textSelecting && _textSelectCreatedSelection;
    final activeController = controller;
    _resetTextSelectionGesture();
    if (created && !activeController.isDisposed) {
      activeController.clearTextSelection();
    }
    _resumeAnchorSyncIfPending();
  }

  void _cancelTextSelectionForResize() {
    final activeController = controller;
    _resetTextSelectionGesture();
    if (_clearTextSelectionScheduled) return;
    _clearTextSelectionScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _clearTextSelectionScheduled = false;
      if (!mounted || _disposed) return;
      if (!activeController.isDisposed) activeController.clearTextSelection();
    });
  }

  int _hitTextSelectionHandle(Offset pagePoint, double scale) {
    final activeController = controller;
    if (!activeController.hasTextSelection) return -1;
    final start = activeController.selectionStart;
    final end = activeController.selectionEnd;
    if (start == null || end == null) return -1;
    final threshold = 28 / math.max(scale, 0.01);
    if ((pagePoint - end).distance <= threshold) return 1;
    if ((pagePoint - start).distance <= threshold) return 0;
    return -1;
  }

  void _onTextSelectPointerDown(
    int index,
    String pageId,
    int pointer,
    Offset pagePoint,
    double scale,
    PointerDeviceKind kind,
    int buttons,
  ) {
    if (!_isScrollTextSelectionActive) return;
    if (kind == PointerDeviceKind.mouse && (buttons & kPrimaryButton) == 0) {
      return;
    }
    if (!pagePoint.dx.isFinite ||
        !pagePoint.dy.isFinite ||
        !scale.isFinite ||
        scale <= 0) {
      return;
    }
    final activePointer = _textSelectPointer;
    if (activePointer != null) {
      if (activePointer == pointer) {
        // A second click with the same mouse pointer may arrive while the
        // previous async preflight is still waiting for released state.
        if (!_textSelectReleased) return;
        _resetTextSelectionGesture();
      } else if (_textSelectReleased) {
        _resetTextSelectionGesture();
      } else {
        // Another contact while the active gesture is down: keep the first
        // pointer (and ignore palm touches alongside a stylus/mouse).
        return;
      }
    }
    _anchorTimer?.cancel();
    _anchorTimer = null;
    _requestKeyboardFocus();
    final activeController = controller;
    final isCurrentSelectionPage =
        index == activeController.pageIndex &&
        index >= 0 &&
        index < activeController.pages.length &&
        activeController.pages[index].id == pageId &&
        activeController.page?.id == pageId;
    if (isCurrentSelectionPage && activeController.hasTextSelection) {
      final handle = _hitTextSelectionHandle(pagePoint, scale);
      if (handle >= 0) {
        _textSelectPointer = pointer;
        _textSelectPointerScale = scale;
        _textSelectHandleIndex = handle;
        _textSelectStartPoint = pagePoint;
        _textSelectLastPoint = pagePoint;
        _textSelectOutside = false;
        _textSelectMoved = false;
        _textSelecting = true;
        _textSelectCreatedSelection = false;
        _textSelectPending = false;
        _textSelectReleased = false;
        _textPrepGeneration++;
        _pinCurrentPageForTextSelection(index, pageId);
        return;
      }
    }
    _textSelectPointer = pointer;
    _textSelectPointerScale = scale;
    _textSelectHandleIndex = -1;
    _textSelectStartPoint = pagePoint;
    _textSelectLastPoint = pagePoint;
    _textSelectOutside = false;
    _textSelectMoved = false;
    _textSelecting = false;
    _textSelectCreatedSelection = false;
    _textSelectPending = true;
    _textSelectReleased = false;
    final generation = ++_textPrepGeneration;
    final lines = activeController.readerTextLinesForDocumentPage(index);
    if (isCurrentSelectionPage && lines.isNotEmpty) {
      _textSelectPending = false;
      final began = activeController.beginTextSelection(pagePoint);
      _textSelecting = began;
      _textSelectCreatedSelection = began;
      if (began) {
        // Keep the selected page as the anchor without scrolling or syncing:
        // a debounced scroll-anchor commit must not move the selection away.
        _pinCurrentPageForTextSelection(index, pageId);
      } else {
        _resetTextSelectionGesture();
        _resumeAnchorSyncIfPending();
      }
      return;
    }
    unawaited(
      _prepareTextSelection(
        generation: generation,
        pointer: pointer,
        index: index,
        pageId: pageId,
        downPoint: pagePoint,
      ),
    );
  }

  void _onTextSelectPointerMove(
    int pointer,
    Offset pagePoint,
    bool outside,
  ) {
    if (pointer != _textSelectPointer || _disposed) return;
    if (!_isScrollTextSelectionActive) {
      _resetTextSelectionGesture();
      return;
    }
    _textSelectLastPoint = pagePoint;
    _textSelectOutside = outside;
    final scale = _textSelectPointerScale;
    final start = _textSelectStartPoint;
    if (start != null &&
        scale.isFinite &&
        scale > 0 &&
        (pagePoint - start).distance > 2 / scale) {
      _textSelectMoved = true;
    }
    if (_textSelectPending || !_textSelecting) return;
    if (_textSelectHandleIndex == 0 || _textSelectHandleIndex == 1) {
      if (!outside) {
        controller.setSelectionHandle(
          start: _textSelectHandleIndex == 0,
          pagePoint: pagePoint,
        );
      }
      return;
    }
    if (!_textSelectMoved || outside) return;
    controller.extendTextSelection(pagePoint);
  }

  void _onTextSelectPointerUp(int pointer, Offset pagePoint, bool outside) {
    if (pointer != _textSelectPointer || _disposed) return;
    if (!_isScrollTextSelectionActive) {
      _resetTextSelectionGesture();
      return;
    }
    _textSelectLastPoint = pagePoint;
    _textSelectOutside = outside;
    final scale = _textSelectPointerScale;
    final start = _textSelectStartPoint;
    if (start != null &&
        scale.isFinite &&
        scale > 0 &&
        (pagePoint - start).distance > 2 / scale) {
      _textSelectMoved = true;
    }
    if (_textSelectPending) {
      _textSelectReleased = true;
      return;
    }
    if (!_textSelecting) {
      _resetTextSelectionGesture();
      return;
    }
    if (_textSelectHandleIndex == 0 || _textSelectHandleIndex == 1) {
      if (!outside) {
        controller.setSelectionHandle(
          start: _textSelectHandleIndex == 0,
          pagePoint: pagePoint,
        );
      }
    } else if (!_textSelectMoved) {
      controller.selectWordAt(outside ? (start ?? pagePoint) : pagePoint);
    } else if (!outside) {
      controller.extendTextSelection(pagePoint);
    }
    _resetTextSelectionGesture();
  }

  void _onTextSelectPointerCancel(int pointer) {
    if (pointer != _textSelectPointer || _disposed) return;
    _cancelActiveTextGesture();
  }

  Future<void> _prepareTextSelection({
    required int generation,
    required int pointer,
    required int index,
    required String pageId,
    required Offset downPoint,
  }) async {
    final activeController = controller;
    bool stillValid() =>
        mounted &&
        !_disposed &&
        generation == _textPrepGeneration &&
        _textSelectPointer == pointer &&
        identical(controller, activeController) &&
        !activeController.isDisposed &&
        _isScrollTextSelectionActive &&
        index >= 0 &&
        index < activeController.pages.length &&
        activeController.pages[index].id == pageId;
    if (!stillValid()) return;
    final lines = await activeController.ensureReaderTextLinesForPageIndex(index);
    if (!stillValid()) return;
    if (hitTestReaderTextLines(lines, downPoint) == null) {
      _abortTextSelectionAttempt(activeController);
      return;
    }
    if (index != activeController.pageIndex ||
        activeController.page?.id != pageId) {
      PageModel? model = activeController.peekReaderPage(index);
      if (model == null || model.id != pageId) {
        model = await activeController.loadReaderPageModel(
          index,
          shouldLoad: stillValid,
        );
        if (!stillValid()) return;
      }
      if (model == null || model.id != pageId) {
        _abortTextSelectionAttempt(activeController);
        return;
      }
      final pinned = _pinAnchorForTextSelection(index, pageId);
      if (!pinned) {
        _abortTextSelectionAttempt(activeController);
        return;
      }
      if (!stillValid()) return;
      if (activeController.pageIndex != index ||
          activeController.page?.id != pageId) {
        _abortTextSelectionAttempt(activeController);
        return;
      }
    }
    final began = activeController.beginTextSelection(downPoint);
    if (!began) {
      _abortTextSelectionAttempt(activeController);
      return;
    }
    if (generation != _textPrepGeneration || _textSelectPointer != pointer) {
      if (_isScrollTextSelectionActive) {
        activeController.clearTextSelection();
      }
      return;
    }
    _textSelectPending = false;
    _textSelecting = true;
    _textSelectCreatedSelection = true;
    final start = _textSelectStartPoint ?? downPoint;
    final last = _textSelectLastPoint ?? downPoint;
    final outside = _textSelectOutside;
    if (_textSelectReleased) {
      final moved = _textSelectMoved;
      _resetTextSelectionGesture();
      if (moved) {
        if (!outside) activeController.extendTextSelection(last);
      } else {
        activeController.selectWordAt(outside ? start : last);
      }
      return;
    }
    if (_textSelectMoved && !outside) {
      activeController.extendTextSelection(last);
    }
  }

  bool _pinAnchorForTextSelection(int index, String pageId) {
    final activeController = controller;
    if (activeController.isDisposed ||
        index < 0 ||
        index >= activeController.pages.length ||
        activeController.pages[index].id != pageId) {
      return false;
    }
    final previousPinned = _pinnedAnchorIndex;
    final previousAnchor = _anchorIndex;
    final previousAnchorId = _lastAnchorPageId;
    final previousSynced = _lastSyncedAnchorIndex;
    _anchorTimer?.cancel();
    _anchorTimer = null;
    _pinnedAnchorIndex = index;
    _anchorIndex = index;
    _lastAnchorPageId = pageId;
    activeController.noteReaderScrollAnchor(index);
    _syncingFromScroll = true;
    final ok = activeController.syncReaderScrollPage(index);
    _observedControllerPageIndex = _clampedIndex(activeController.pageIndex);
    _syncingFromScroll = false;
    if (!ok ||
        activeController.isDisposed ||
        activeController.pageIndex != index ||
        activeController.pages.length <= index ||
        activeController.pages[index].id != pageId ||
        activeController.page?.id != pageId) {
      _pinnedAnchorIndex = previousPinned;
      _anchorIndex = previousAnchor;
      _lastAnchorPageId = previousAnchorId;
      _lastSyncedAnchorIndex = previousSynced;
      if (!activeController.isDisposed) {
        activeController.noteReaderScrollAnchor(previousAnchor);
      }
      _resumeAnchorSyncIfPending();
      return false;
    }
    _lastSyncedAnchorIndex = index;
    _lastAnchorPageId = pageId;
    _scheduleWindowUpdate(force: true);
    return true;
  }

  void _onControllerChanged() {
    if (!mounted || _disposed || controller.isDisposed) return;
    _scheduleReaderInfoLoad();
    final activeScroll = controller.meta.isBook &&
        controller.readerMode &&
        controller.readerLayout == ReaderLayout.scroll;
    if (!activeScroll) {
      if (_textSelectPointer != null || _textSelectPending) {
        _resetTextSelectionGesture();
      }
      _clearPendingSearchTarget();
    } else if (controller.tool != EditorTool.textSelect) {
      if (_textSelectPointer != null || _textSelectPending) {
        _resetTextSelectionGesture();
        _resumeAnchorSyncIfPending();
      }
    }
    if (_textSelecting &&
        _textSelectPointer != null &&
        !_textSelectPending &&
        !controller.hasTextSelection) {
      _resetTextSelectionGesture();
    }
    final pages = controller.pages;
    final nextSignature = _signatureFor(pages);
    final pagesChanged = !listEquals(nextSignature, _pagesSignature);
    final controllerIndex = _clampedIndex(controller.pageIndex);
    final pageChanged = controllerIndex != _observedControllerPageIndex;
    final currentAnchor = _currentAnchorIndexFor();
    final previousAnchorId = pagesChanged
        ? (_lastAnchorPageId ?? _pageIdAt(currentAnchor))
        : (_pageIdAt(currentAnchor) ?? _lastAnchorPageId);
    if (pagesChanged) {
      _pagesSignature = nextSignature;
      _clearPendingSearchTarget();
      if (_textSelectPointer != null || _textSelectPending) {
        _resetTextSelectionGesture();
      }
      if (!pageChanged) {
        _pendingRestoreAnchorId = previousAnchorId;
        _pendingResizeAnchorIndex = null;
      }
    }
    if (pageChanged) {
      _observedControllerPageIndex = controllerIndex;
      if (_syncingFromScroll || controller.lastPageChangeWasScrollAnchor) {
        _lastSyncedAnchorIndex = controllerIndex;
        if (controllerIndex == currentAnchor) {
          _lastAnchorPageId = _pageIdAt(controllerIndex);
        } else {
          // A delayed async scroll-anchor load finished after the user already
          // moved/zoomed; never jump back to the stale page.
          _scheduleAnchorSync();
        }
      } else if (controllerIndex == currentAnchor) {
        // Completion of an asynchronous scroll anchor commit.
        _lastSyncedAnchorIndex = controllerIndex;
        _lastAnchorPageId = _pageIdAt(controllerIndex);
      } else if (controller.readerLayout == ReaderLayout.scroll) {
        _pendingControllerJumpIndex = controllerIndex;
        _pendingRestoreAnchorId = null;
        _pendingResizeAnchorIndex = null;
        _schedulePendingAction();
      }
      if (!_syncingFromScroll &&
          (_textSelectPointer != null || _textSelectPending)) {
        _resetTextSelectionGesture();
      }
    } else if (pagesChanged) {
      _schedulePendingAction();
    }
    final searchResult = controller.bookSearchResult;
    final activeMatch = controller.activeSearchMatchIndex;
    final searchNavigationGeneration = controller.searchNavigationGeneration;
    final searchChanged =
        !identical(searchResult, _observedSearchResult) ||
        activeMatch != _observedActiveSearchMatchIndex ||
        searchNavigationGeneration != _observedSearchNavigationGeneration;
    _observedSearchResult = searchResult;
    _observedActiveSearchMatchIndex = activeMatch;
    _observedSearchNavigationGeneration = searchNavigationGeneration;
    if (activeScroll && searchChanged) {
      if (searchResult == null ||
          activeMatch < 0 ||
          activeMatch >= searchResult.matches.length) {
        _clearPendingSearchTarget();
      } else {
        final match = searchResult.matches[activeMatch];
        final documentIndex = _documentIndexForSourceIndex(match.pageIndex);
        if (documentIndex == null) {
          _clearPendingSearchTarget();
        } else {
          _pendingSearchTargetIndex = documentIndex;
          _pendingSearchTargetPagePoint = readerSearchMatchPagePoint(match);
          _pendingControllerJumpIndex = null;
          _pendingJumpPageIndex = null;
          _pendingRestoreAnchorId = null;
          _pendingRestoreOffset = null;
          _pendingResizeAnchorIndex = null;
          _schedulePendingAction();
        }
      }
    }
  }

  void _schedulePendingAction() {
    if (_pendingActionScheduled) return;
    _pendingActionScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pendingActionScheduled = false;
      if (!mounted || _disposed) return;
      _applyPendingNavigation();
    });
  }

  void _applyPendingNavigation() {
    final metrics = _metrics;
    final scrollController = _scrollController;
    if (metrics == null ||
        scrollController == null ||
        !scrollController.hasClients ||
        controller.pages.isEmpty) {
      return;
    }
    var targetIndex = _pendingControllerJumpIndex;
    Offset? targetPagePoint;
    var isSearchTarget = false;
    var scheduleSync = false;
    var scheduleWindow = false;
    var pinTarget = false;
    if (_pendingSearchTargetIndex != null) {
      targetIndex = _pendingSearchTargetIndex;
      targetPagePoint = _pendingSearchTargetPagePoint;
      _pendingSearchTargetIndex = null;
      _pendingSearchTargetPagePoint = null;
      _pendingControllerJumpIndex = null;
      _pendingJumpPageIndex = null;
      _pendingRestoreAnchorId = null;
      _pendingRestoreOffset = null;
      _pendingResizeAnchorIndex = null;
      scheduleSync = true;
      scheduleWindow = true;
      pinTarget = true;
      isSearchTarget = true;
    } else if (targetIndex != null) {
      _pendingControllerJumpIndex = null;
      _pendingRestoreAnchorId = null;
      _pendingRestoreOffset = null;
      _pendingResizeAnchorIndex = null;
      pinTarget = true;
    } else if (_pendingRestoreAnchorId != null) {
      final id = _pendingRestoreAnchorId!;
      _pendingRestoreAnchorId = null;
      final found = controller.pages.indexWhere((page) => page.id == id);
      if (found >= 0) {
        targetIndex = found;
        scheduleSync = true;
        scheduleWindow = true;
        pinTarget = true;
      }
    } else if (_pendingJumpPageIndex != null) {
      targetIndex = _pendingJumpPageIndex;
      _pendingJumpPageIndex = null;
      scheduleSync = true;
      scheduleWindow = true;
      pinTarget = true;
    } else if (_pendingRestoreOffset != null) {
      final offset = _pendingRestoreOffset!;
      _pendingRestoreOffset = null;
      final resizeAnchor = _pendingResizeAnchorIndex;
      _pendingResizeAnchorIndex = null;
      _clearTextSelectionForNavigation();
      final clamped = offset.clamp(0.0, metrics.maxScrollExtent).toDouble();
      _programmaticScroll = true;
      try {
        scrollController.jumpTo(clamped);
      } finally {
        _programmaticScroll = false;
      }
      if (resizeAnchor != null) {
        final clampedAnchor = _clampedIndex(resizeAnchor);
        _pinnedAnchorIndex = clampedAnchor;
        _anchorIndex = clampedAnchor;
        if (controller.pageIndex != clampedAnchor &&
            controller.peekReaderPage(clampedAnchor) != null) {
          scheduleSync = true;
        }
      } else {
        _anchorIndex = _currentAnchorIndexFor(metrics);
      }
      _lastAnchorPageId = _pageIdAt(_anchorIndex);
      controller.noteReaderScrollAnchor(_anchorIndex);
      scheduleWindow = true;
    }
    if (targetIndex != null) {
      _clearTextSelectionForNavigation();
      final clampedIndex = _clampedIndex(targetIndex);
      final double offset;
      if (isSearchTarget && targetPagePoint != null) {
        offset = metrics.offsetForPagePointAtReadingLine(
          clampedIndex,
          targetPagePoint,
        );
      } else {
        offset = metrics
            .offsetForPage(clampedIndex)
            .clamp(0.0, metrics.maxScrollExtent)
            .toDouble();
      }
      _programmaticScroll = true;
      try {
        scrollController.jumpTo(offset);
      } finally {
        _programmaticScroll = false;
      }
      if (pinTarget) _pinnedAnchorIndex = clampedIndex;
      _anchorIndex = clampedIndex;
      _lastAnchorPageId = _pageIdAt(clampedIndex);
      controller.noteReaderScrollAnchor(clampedIndex);
      scheduleWindow = true;
      if (scheduleSync) {
        _scheduleAnchorSync();
        _lastSyncedAnchorIndex = controller.pageIndex == clampedIndex
            ? clampedIndex
            : _lastSyncedAnchorIndex;
      } else {
        _anchorTimer?.cancel();
        _anchorTimer = null;
        _lastSyncedAnchorIndex = controller.pageIndex == clampedIndex
            ? clampedIndex
            : _lastSyncedAnchorIndex;
      }
    }
    if (scheduleSync && targetIndex == null) {
      _scheduleAnchorSync();
    }
    if (scheduleWindow) {
      _scheduleWindowUpdate(force: true);
    }
  }

  void _onScrollChanged() {
    if (!mounted || _disposed) return;
    final metrics = _metrics;
    final scrollController = _scrollController;
    if (metrics == null ||
        scrollController == null ||
        !scrollController.hasClients) {
      return;
    }
    if (controller.isDisposed ||
        !controller.readerMode ||
        controller.readerLayout != ReaderLayout.scroll) {
      return;
    }
    if (_programmaticScroll ||
        _scrollPinching ||
        _pinchLockActive ||
        _textHandleDragging ||
        _zoomSyncScheduled) {
      return;
    }
    _pendingSearchTargetIndex = null;
    _pendingSearchTargetPagePoint = null;
    _resetTextSelectionGesture();
    if (!controller.isDisposed) controller.clearTextSelection();
    _pinnedAnchorIndex = null;
    final offset = scrollController.position.pixels;
    if (offset > _lastScrollOffset + 0.5) {
      _scrollDirection = 1;
    } else if (offset < _lastScrollOffset - 0.5) {
      _scrollDirection = -1;
    }
    _lastScrollOffset = offset;
    final anchor = _clampedIndex(
      metrics.anchorPageForScrollOffset(offset),
    );
    _anchorIndex = anchor;
    _lastAnchorPageId = _pageIdAt(anchor);
    controller.noteReaderScrollAnchor(anchor);
    _scheduleWindowUpdate();
    _scheduleAnchorSync();
    _scheduleScrollZoomTiles();
  }

  void _scheduleAnchorSync() {
    _anchorTimer?.cancel();
    _anchorTimer = Timer(const Duration(milliseconds: 120), () {
      _anchorTimer = null;
      if (!mounted || _disposed) return;
      _commitAnchorFromScroll();
    });
  }

  void _commitAnchorFromScroll() {
    if (controller.isDisposed) return;
    if (!controller.readerMode ||
        controller.readerLayout != ReaderLayout.scroll) {
      return;
    }
    final target = _clampedIndex(_anchorIndex);
    if (target == _lastSyncedAnchorIndex &&
        controller.pageIndex == target) {
      return;
    }
    _syncingFromScroll = true;
    final ok = controller.syncReaderScrollPage(target);
    _observedControllerPageIndex = _clampedIndex(controller.pageIndex);
    _syncingFromScroll = false;
    if (ok) {
      _lastSyncedAnchorIndex = target;
    }
  }

  /// Forces the current anchor page to the controller immediately. Used by
  /// the screen before page-dependent actions and layout/reader transitions.
  Future<bool> commitCurrentPage() async {
    _anchorTimer?.cancel();
    _anchorTimer = null;
    final activeController = controller;
    if (activeController.isDisposed || activeController.pages.isEmpty) {
      return false;
    }
    var target = _clampedIndex(
      _metrics == null
          ? activeController.pageIndex
          : _currentAnchorIndexFor(),
    );
    final targetPageId = activeController.pages[target].id;
    _anchorIndex = target;
    if (activeController.peekReaderPage(target) == null) {
      final model = await activeController.loadReaderPageModel(target);
      if (!mounted || _disposed) return false;
      if (activeController.isDisposed) return false;
      if (model == null || model.id != targetPageId) return false;
      final currentIndex = activeController.pages.indexWhere(
        (page) => page.id == targetPageId,
      );
      if (currentIndex < 0) return false;
      target = currentIndex;
      _anchorIndex = target;
    }
    if (activeController.isDisposed || target >= activeController.pages.length) {
      return false;
    }
    if (activeController.pages[target].id != targetPageId) return false;
    if (activeController.peekReaderPage(target) == null) return false;
    _syncingFromScroll = true;
    final ok = activeController.syncReaderScrollPage(target);
    _observedControllerPageIndex = _clampedIndex(activeController.pageIndex);
    _syncingFromScroll = false;
    if (ok) {
      _lastSyncedAnchorIndex = target;
      _lastAnchorPageId = _pageIdAt(target);
    }
    return ok;
  }

  /// Best-effort synchronous anchor commit for tests and legacy callers.
  @visibleForTesting
  bool commitCurrentPageSync() {
    _anchorTimer?.cancel();
    _anchorTimer = null;
    if (controller.isDisposed || controller.pages.isEmpty) return false;
    final target = _clampedIndex(
      _metrics == null ? controller.pageIndex : _currentAnchorIndexFor(),
    );
    _anchorIndex = target;
    _syncingFromScroll = true;
    final ok = controller.syncReaderScrollPage(target);
    _observedControllerPageIndex = _clampedIndex(controller.pageIndex);
    _syncingFromScroll = false;
    if (ok) {
      _lastSyncedAnchorIndex = target;
      _lastAnchorPageId = _pageIdAt(target);
    }
    return ok;
  }

  List<int> _desiredWindowFor(ReaderScrollMetrics metrics, double offset) {
    final count = metrics.pageCount;
    if (count == 0) return const [];
    final range = metrics.visibleRange(offset);
    int first;
    int last;
    if (range.first < 0) {
      first = last = metrics
          .anchorPageForScrollOffset(offset)
          .clamp(0, count - 1)
          .toInt();
    } else {
      first = range.first;
      last = range.last;
    }
    if (_scrollDirection >= 0) {
      first = math.max(0, first - 1);
      last = math.min(count - 1, last + 2);
    } else {
      first = math.max(0, first - 2);
      last = math.min(count - 1, last + 1);
    }
    return [for (var i = first; i <= last; i++) i];
  }

  void _scheduleWindowUpdate({bool force = false}) {
    if (controller.isDisposed ||
        !controller.readerMode ||
        controller.readerLayout != ReaderLayout.scroll) {
      return;
    }
    final now = DateTime.now();
    final last = _lastWindowReportAt;
    if (force ||
        last == null ||
        now.difference(last) >= const Duration(milliseconds: 40)) {
      _windowTimer?.cancel();
      _windowTimer = null;
      _lastWindowReportAt = now;
      _reportWindow();
      return;
    }
    if (_windowTimer != null) return;
    _windowTimer = Timer(const Duration(milliseconds: 40), () {
      _windowTimer = null;
      if (mounted && !_disposed) {
        _lastWindowReportAt = DateTime.now();
        _reportWindow();
      }
    });
  }

  void _reportWindow() {
    final metrics = _metrics;
    if (metrics == null || metrics.pageCount == 0) return;
    if (controller.isDisposed ||
        !controller.readerMode ||
        controller.readerLayout != ReaderLayout.scroll) {
      return;
    }
    final offset = debugScrollOffset;
    final window = _desiredWindowFor(metrics, offset);
    final anchor = _clampedIndex(
      _pinnedAnchorIndex ?? metrics.anchorPageForScrollOffset(offset),
    );
    if (!window.contains(anchor)) {
      final withAnchor = [...window, anchor]..sort();
      if (listEquals(withAnchor, _lastReportedWindow) &&
          anchor == _lastReportedAnchor) {
        return;
      }
      _lastReportedWindow = withAnchor;
      _lastReportedAnchor = anchor;
      controller.updateReaderWindow(withAnchor, anchorIndex: anchor);
      return;
    }
    if (listEquals(window, _lastReportedWindow) &&
        anchor == _lastReportedAnchor) {
      return;
    }
    _lastReportedWindow = window;
    _lastReportedAnchor = anchor;
    controller.updateReaderWindow(window, anchorIndex: anchor);
  }

  /// Scrolls the view to the top of [index]. Jumps exactly by default.
  Future<void> scrollToPage(int index, {bool animate = false}) async {
    if (controller.isDisposed || controller.pages.isEmpty) return;
    _pendingSearchTargetIndex = null;
    _pendingSearchTargetPagePoint = null;
    _clearTextSelectionForNavigation();
    final target = _clampedIndex(index);
    final metrics = _metrics;
    final scrollController = _scrollController;
    if (metrics == null ||
        scrollController == null ||
        !scrollController.hasClients) {
      _pendingJumpPageIndex = target;
      _pinnedAnchorIndex = target;
      _schedulePendingAction();
      return;
    }
    final offset = metrics
        .offsetForPage(target)
        .clamp(0.0, metrics.maxScrollExtent)
        .toDouble();
    _programmaticScroll = true;
    try {
      if (animate && (offset - scrollController.position.pixels).abs() > 0.5) {
        await scrollController.animateTo(
          offset,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      } else {
        scrollController.jumpTo(offset);
      }
    } finally {
      _programmaticScroll = false;
    }
    if (!mounted || _disposed) return;
    _pinnedAnchorIndex = target;
    _anchorIndex = target;
    _lastAnchorPageId = _pageIdAt(target);
    controller.noteReaderScrollAnchor(target);
    _scheduleWindowUpdate(force: true);
    _scheduleAnchorSync();
  }

  /// Scrolls by a screen-space delta (used by keyboard arrow navigation).
  void scrollBy(double delta) {
    if (!controller.isDisposed) {
      _pendingSearchTargetIndex = null;
      _pendingSearchTargetPagePoint = null;
      _clearTextSelectionForNavigation();
    }
    final scrollController = _scrollController;
    if (scrollController == null || !scrollController.hasClients) return;
    final position = scrollController.position;
    final target = (position.pixels + delta)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if ((target - position.pixels).abs() < 0.01) return;
    _pinnedAnchorIndex = null;
    _programmaticScroll = true;
    try {
      scrollController.jumpTo(target);
    } finally {
      _programmaticScroll = false;
    }
    final metrics = _metrics;
    _anchorIndex = _clampedIndex(
      metrics?.anchorPageForScrollOffset(target) ?? controller.pageIndex,
    );
    _lastAnchorPageId = _pageIdAt(_anchorIndex);
    controller.noteReaderScrollAnchor(_anchorIndex);
    _scheduleWindowUpdate();
    _scheduleAnchorSync();
  }

  void _handleResizeCapture(
    ReaderScrollMetrics oldMetrics,
    double oldOffset,
    int oldAnchor,
  ) {
    if (oldMetrics.pageCount == 0) return;
    final pageTop = oldMetrics.offsetForPage(oldAnchor);
    final pageHeight = oldMetrics.extentFor(oldAnchor);
    if (pageHeight <= 0) return;
    final line =
        oldOffset + oldMetrics.viewport.height * kReaderScrollReadingLineFraction;
    final fraction = ((line - pageTop) / pageHeight).clamp(0.0, 1.0).toDouble();
    _pendingRestoreOffset = null;
    _resizeRestoreAnchor = oldAnchor;
    _resizeRestoreFraction = fraction;
  }

  int? _resizeRestoreAnchor;
  double? _resizeRestoreFraction;

  @override
  Widget build(BuildContext context) {
    _devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
    final pages = controller.pages;
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = Size(
          constraints.maxWidth.isFinite ? constraints.maxWidth : 0,
          constraints.maxHeight.isFinite ? constraints.maxHeight : 0,
        );
        final oldMetrics = _metrics;
        if (oldMetrics != null && oldMetrics.viewport != viewport) {
          _cancelTextSelectionForResize();
        }
        var preserveAnchor = _resizeRestoreAnchor;
        var preserveFraction = _resizeRestoreFraction;
        _resizeRestoreAnchor = null;
        _resizeRestoreFraction = null;
        final scrollControllerBefore = _scrollController;
        if (scrollControllerBefore != null &&
            scrollControllerBefore.hasClients &&
            oldMetrics != null &&
            oldMetrics.viewport != viewport &&
            pages.isNotEmpty) {
          final oldOffset = scrollControllerBefore.position.pixels;
          final oldAnchor = _clampedIndex(
            oldMetrics.anchorPageForScrollOffset(oldOffset),
          );
          _handleResizeCapture(oldMetrics, oldOffset, oldAnchor);
          preserveAnchor = _resizeRestoreAnchor ?? oldAnchor;
          preserveFraction = _resizeRestoreFraction;
          _resizeRestoreAnchor = null;
          _resizeRestoreFraction = null;
        }
        final metrics = _metricsFor(pages, viewport, _scrollZoom);

        if (_scrollController == null) {
          final hasSearchTarget = _pendingSearchTargetIndex != null;
          final pendingIndex = _pendingSearchTargetIndex ??
              _pendingJumpPageIndex ??
              _pendingControllerJumpIndex;
          final pendingPagePoint = hasSearchTarget
              ? _pendingSearchTargetPagePoint
              : null;
          final initialIndex = _clampedIndex(
            pendingIndex ??
                (controller.pageIndex.clamp(0, math.max(0, pages.length - 1))
                    .toInt()),
          );
          _pendingSearchTargetIndex = null;
          _pendingSearchTargetPagePoint = null;
          _pendingJumpPageIndex = null;
          _pendingControllerJumpIndex = null;
          _pendingRestoreAnchorId = null;
          _pendingRestoreOffset = null;
          _pendingResizeAnchorIndex = null;
          final double initialOffset;
          if (pages.isEmpty) {
            initialOffset = 0.0;
          } else if (pendingPagePoint != null) {
            initialOffset = metrics.offsetForPagePointAtReadingLine(
              initialIndex,
              pendingPagePoint,
            );
          } else {
            initialOffset = metrics
                .offsetForPage(initialIndex)
                .clamp(0.0, metrics.maxScrollExtent)
                .toDouble();
          }
          _scrollController = ScrollController(
            initialScrollOffset: initialOffset,
            keepScrollOffset: false,
          )..addListener(_onScrollChanged);
          _anchorIndex = initialIndex;
          _pinnedAnchorIndex = initialIndex != 0 || hasSearchTarget
              ? initialIndex
              : null;
          _lastAnchorPageId = _pageIdAt(initialIndex);
          _lastSyncedAnchorIndex = _clampedIndex(controller.pageIndex);
          _observedControllerPageIndex = _clampedIndex(controller.pageIndex);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || _disposed) return;
            _reportWindow();
            _scheduleScrollZoomTiles();
          });
        } else if (preserveAnchor != null && preserveFraction != null) {
          final clampedAnchor = _clampedIndex(preserveAnchor);
          if (pages.isNotEmpty) {
            final newPageTop = metrics.offsetForPage(clampedAnchor);
            final newPageHeight = metrics.extentFor(clampedAnchor);
            final target =
                newPageTop +
                preserveFraction * newPageHeight -
                metrics.viewport.height * kReaderScrollReadingLineFraction;
            _pendingRestoreOffset =
                target.clamp(0.0, metrics.maxScrollExtent).toDouble();
            _pendingResizeAnchorIndex = clampedAnchor;
            _schedulePendingAction();
          }
        }
        if (_pendingRestoreAnchorId != null ||
            _pendingControllerJumpIndex != null ||
            _pendingJumpPageIndex != null ||
            _pendingRestoreOffset != null ||
            _pendingSearchTargetIndex != null) {
          _schedulePendingAction();
        }

        if (pages.isEmpty ||
            viewport.width <= 0 ||
            viewport.height <= 0 ||
            _scrollController == null) {
          return const SizedBox.expand();
        }

        final delegate = SliverChildBuilderDelegate(
          (context, index) {
            if (index < 0 || index >= pages.length) return null;
            _debugTileBuildCount++;
            _debugBuiltPageIndexes.add(index);
            final summary = pages[index];
            final pageHeight = metrics.extentFor(index);
            final itemHeight = metrics.itemExtentFor(index);
            return ReaderPageTile(
              key: ValueKey(
                'reader-page-${controller.documentId}-${summary.id}',
              ),
              controller: controller,
              index: index,
              summary: summary,
              pageWidth: metrics.pageWidth,
              pageHeight: pageHeight,
              itemHeight: itemHeight,
              pageLeft: metrics.pageLeft,
              onTapBlank: _handleTapBlank,
              onExternalLinkTap: widget.onExternalLinkTap,
              onOpenWikiLink: widget.onOpenWikiLink,
              onSaveFailure: widget.onSaveFailure,
              onFocusRequested: _requestKeyboardFocus,
              onTileMounted: _onTileMounted,
              onTileIndexChanged: _onTileIndexChanged,
              onTileDisposed: _onTileDisposed,
              onStaticPictureRecorded: _onStaticPictureRecorded,
              onTextSelectPointerDown:
                  (pointer, pagePoint, scale, kind, buttons) =>
                      _onTextSelectPointerDown(
                        index,
                        summary.id,
                        pointer,
                        pagePoint,
                        scale,
                        kind,
                        buttons,
                      ),
              onTextSelectPointerMove: _onTextSelectPointerMove,
              onTextSelectPointerUp: _onTextSelectPointerUp,
              onTextSelectPointerCancel: _onTextSelectPointerCancel,
              onCommitScrollStroke: _onCommitScrollStroke,
              onEraseScrollSegment: _onEraseScrollSegment,
              onEraseScrollEnd: _onEraseScrollEnd,
              onDoubleTapZoom: toggleDoubleTapZoom,
              onLongPressSelectText: (pageIndex, pageId, pagePoint) =>
                  unawaited(_onLongPressSelectText(pageIndex, pageId, pagePoint)),
              onLongPressMoveText: _onLongPressMoveText,
              onTextHandleDragStart: _onTextHandleDragStart,
              onTextHandleDragUpdate: _onTextHandleDragUpdate,
              onTextHandleDragEnd: _onTextHandleDragEnd,
              pinchActive: _scrollPinching,
            );
          },
          childCount: pages.length,
        );
        final verticalPhysics =
            (_scrollPinching || _pinchLockActive || _textHandleDragging)
            ? const NeverScrollableScrollPhysics()
            : const ClampingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              );
        final canHorizontalScroll =
            !_scrollPinching &&
            !_pinchLockActive &&
            !_textHandleDragging &&
            _scrollZoom > 1.01 &&
            metrics.contentWidth > viewport.width + 0.5;
        final horizontalPhysics = canHorizontalScroll
            ? const ClampingScrollPhysics()
            : const NeverScrollableScrollPhysics();
        Widget scrollBody = Scrollbar(
          key: const ValueKey('reader-scrollbar'),
          controller: _scrollController,
          interactive: true,
          child: KeyedSubtree(
            key: ValueKey(
              'reader-scroll-session-${controller.documentId}-$_scrollSessionId',
            ),
            child: CustomScrollView(
              key: const ValueKey('reader-scroll-list'),
              controller: _scrollController,
              physics: verticalPhysics,
              scrollCacheExtent: ScrollCacheExtent.pixels(
                math.max(viewport.height * 0.9, 640.0),
              ),
              slivers: [
                SliverPadding(
                  padding: EdgeInsets.only(
                    top: metrics.topPadding,
                    bottom: metrics.bottomPadding,
                  ),
                  sliver: _ReaderMetricsSliverList(
                    delegate: delegate,
                    metrics: metrics,
                  ),
                ),
              ],
            ),
          ),
        );
        scrollBody = Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: _onScrollPointerDown,
          onPointerMove: _onScrollPointerMove,
          onPointerUp: (event) => _onScrollPointerEnd(event.pointer),
          onPointerCancel: (event) => _onScrollPointerEnd(event.pointer),
          onPointerSignal: _onScrollPointerSignal,
          onPointerPanZoomStart: _onScrollPanZoomStart,
          onPointerPanZoomUpdate: _onScrollPanZoomUpdate,
          child: ClipRect(
            child: ValueListenableBuilder<Matrix4>(
              valueListenable: _pinchMatrixNotifier,
              builder: (context, matrix, child) => Transform(
                transform: matrix,
                alignment: Alignment.topLeft,
                child: child,
              ),
              child: IgnorePointer(
                ignoring: _scrollPinching || _pinchLockActive,
                child: SingleChildScrollView(
                  key: const ValueKey('reader-scroll-horizontal'),
                  controller: _horizontalController,
                  scrollDirection: Axis.horizontal,
                  physics: horizontalPhysics,
                  child: SizedBox(
                    width: metrics.contentWidth,
                    height: viewport.height,
                    child: scrollBody,
                  ),
                ),
              ),
            ),
          ),
        );
        final effectiveZoom = scrollZoom;
        final showInkBar =
            !controller.readOnly &&
            (controller.tool == EditorTool.pen ||
                controller.tool == EditorTool.highlighter ||
                controller.tool == EditorTool.eraser);
        final showZoomPill =
            !showInkBar &&
            !controller.hasTextSelection &&
            (widget.readerChromeVisible || (effectiveZoom - 1.0).abs() > 0.015);
        final showOverlayBar = showInkBar || showZoomPill;
        final scheme = Theme.of(context).colorScheme;
        final l10n = context.l10n;
        final zoomStepOut = _scrollZoom <= 1.0 ? 0.15 : 0.25;
        final zoomStepIn = _scrollZoom < 1.0 ? 0.15 : 0.25;
        final reduced = MeowoMotion.reduce(context);
        return Stack(
          children: [
            Positioned.fill(child: scrollBody),
            AnimatedPositionedDirectional(
              duration: reduced ? Duration.zero : MeowoMotion.exitFast,
              curve: MeowoMotion.standard,
              end: 14,
              bottom: widget.bottomOverlayInset,
              child: AnimatedSwitcher(
                duration: reduced
                    ? MeowoMotion.exitFast
                    : MeowoMotion.enterFast,
                reverseDuration: MeowoMotion.exitFast,
                switchInCurve: MeowoMotion.standard,
                switchOutCurve: MeowoMotion.exit,
                transitionBuilder: (child, animation) {
                  if (reduced) {
                    return FadeTransition(opacity: animation, child: child);
                  }
                  return FadeTransition(
                    opacity: animation,
                    child: ScaleTransition(
                      scale: Tween<double>(
                        begin: 0.96,
                        end: 1.0,
                      ).animate(animation),
                      alignment: AlignmentDirectional.bottomEnd.resolve(
                        Directionality.of(context),
                      ),
                      child: child,
                    ),
                  );
                },
                child: showOverlayBar
                    ? Container(
                        key: ValueKey(
                          showInkBar
                              ? 'reader-scroll-ink-bar'
                              : 'reader-scroll-zoom-bar',
                        ),
                        decoration: MeowoSurface.floatingGlassDecoration(
                          context,
                          radius: 24,
                          lightAlpha: 0.96,
                        ),
                        child: Material(
                          type: MaterialType.transparency,
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              maxWidth: math.max(120.0, viewport.width - 28.0),
                            ),
                            child: SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  if (showInkBar) ...[
                                    IconButton(
                                      key: const ValueKey('scroll-tool-hand'),
                                      tooltip: l10n.scrollBrowse,
                                      visualDensity: VisualDensity.compact,
                                      isSelected:
                                          controller.tool == EditorTool.hand,
                                      icon: const Icon(
                                        Icons.pan_tool_outlined,
                                        size: 18,
                                      ),
                                      onPressed: () {
                                        unawaited(
                                          HapticFeedback.selectionClick(),
                                        );
                                        controller.setTool(EditorTool.hand);
                                      },
                                    ),
                                    IconButton(
                                      key: const ValueKey('scroll-tool-pen'),
                                      tooltip: l10n.toolPen,
                                      visualDensity: VisualDensity.compact,
                                      isSelected:
                                          controller.tool == EditorTool.pen,
                                      icon: const Icon(
                                        Icons.edit_outlined,
                                        size: 18,
                                      ),
                                      onPressed: () {
                                        unawaited(
                                          HapticFeedback.selectionClick(),
                                        );
                                        controller.setTool(EditorTool.pen);
                                      },
                                    ),
                                    IconButton(
                                      key: const ValueKey(
                                        'scroll-tool-highlighter',
                                      ),
                                      tooltip: l10n.toolHighlighter,
                                      visualDensity: VisualDensity.compact,
                                      isSelected:
                                          controller.tool ==
                                          EditorTool.highlighter,
                                      icon: const Icon(
                                        Icons.border_color_outlined,
                                        size: 18,
                                      ),
                                      onPressed: () {
                                        unawaited(
                                          HapticFeedback.selectionClick(),
                                        );
                                        controller.setTool(
                                          EditorTool.highlighter,
                                        );
                                      },
                                    ),
                                    IconButton(
                                      key: const ValueKey('scroll-tool-eraser'),
                                      tooltip: l10n.toolEraser,
                                      visualDensity: VisualDensity.compact,
                                      isSelected:
                                          controller.tool == EditorTool.eraser,
                                      icon: const Icon(
                                        Icons.auto_fix_normal_outlined,
                                        size: 18,
                                      ),
                                      onPressed: () {
                                        unawaited(
                                          HapticFeedback.selectionClick(),
                                        );
                                        controller.setTool(EditorTool.eraser);
                                      },
                                    ),
                                    if (controller.tool == EditorTool.pen ||
                                        controller.tool ==
                                            EditorTool.highlighter)
                                      _ScrollInkColorButton(
                                        controller: controller,
                                      ),
                                    IconButton(
                                      key: const ValueKey('scroll-tool-undo'),
                                      tooltip: l10n.undo,
                                      visualDensity: VisualDensity.compact,
                                      icon: const Icon(Icons.undo, size: 18),
                                      onPressed: controller.canUndo
                                          ? controller.undo
                                          : null,
                                    ),
                                    IconButton(
                                      key: const ValueKey('scroll-tool-redo'),
                                      tooltip: l10n.redo,
                                      visualDensity: VisualDensity.compact,
                                      icon: const Icon(Icons.redo, size: 18),
                                      onPressed: controller.canRedo
                                          ? controller.redo
                                          : null,
                                    ),
                                  ],
                                  IconButton(
                                    key: const ValueKey('scroll-zoom-out'),
                                    tooltip: '${l10n.zoom} -',
                                    visualDensity: VisualDensity.compact,
                                    icon: const Icon(Icons.remove, size: 18),
                                    onPressed:
                                        effectiveZoom >
                                                kReaderScrollMinZoom + 0.01
                                            ? () => setScrollZoom(
                                                _scrollZoom - zoomStepOut,
                                              )
                                            : null,
                                  ),
                                  TextButton(
                                    key: const ValueKey('scroll-zoom-reset'),
                                    style: TextButton.styleFrom(
                                      minimumSize: const Size(48, 32),
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 6,
                                      ),
                                      visualDensity: VisualDensity.compact,
                                      foregroundColor: scheme.onSurface,
                                    ),
                                    onPressed:
                                        (effectiveZoom - 1.0).abs() > 0.015
                                            ? () {
                                                unawaited(
                                                  HapticFeedback.selectionClick(),
                                                );
                                                resetZoom();
                                              }
                                            : null,
                                    child: ValueListenableBuilder<double>(
                                      valueListenable: _pinchZoomNotifier,
                                      builder: (context, liveZoom, _) => Text(
                                        '${(liveZoom * 100).round()}%',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          fontFeatures: [
                                            ui.FontFeature.tabularFigures(),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    key: const ValueKey('scroll-zoom-in'),
                                    tooltip: '${l10n.zoom} +',
                                    visualDensity: VisualDensity.compact,
                                    icon: const Icon(Icons.add, size: 18),
                                    onPressed:
                                        effectiveZoom <
                                                kReaderScrollMaxZoom - 0.01
                                            ? () => setScrollZoom(
                                                _scrollZoom + zoomStepIn,
                                              )
                                            : null,
                                  ),
                                  IconButton(
                                    key: const ValueKey(
                                      'reader-zoom-doc-details-button',
                                    ),
                                    tooltip: l10n.documentDetails,
                                    visualDensity: VisualDensity.compact,
                                    icon: const Icon(
                                      Icons.info_outline,
                                      size: 18,
                                    ),
                                    onPressed: () => showDocumentDetailsDialog(
                                      context,
                                      controller,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _ReaderMetricsSliverList extends SliverMultiBoxAdaptorWidget {
  const _ReaderMetricsSliverList({
    required super.delegate,
    required this.metrics,
  });

  final ReaderScrollMetrics metrics;

  @override
  SliverMultiBoxAdaptorElement createElement() =>
      SliverMultiBoxAdaptorElement(this);

  @override
  RenderSliverMultiBoxAdaptor createRenderObject(BuildContext context) {
    final element = context as SliverMultiBoxAdaptorElement;
    return _RenderReaderMetricsSliverList(
      childManager: element,
      metrics: metrics,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderReaderMetricsSliverList renderObject,
  ) {
    renderObject.updateMetrics(metrics);
  }

  @override
  double? estimateMaxScrollOffset(
    SliverConstraints? constraints,
    int firstIndex,
    int lastIndex,
    double leadingScrollOffset,
    double trailingScrollOffset,
  ) => metrics.contentExtent;
}

class _RenderReaderMetricsSliverList extends RenderSliverFixedExtentBoxAdaptor {
  _RenderReaderMetricsSliverList({
    required super.childManager,
    required this.metrics,
  });

  ReaderScrollMetrics metrics;

  void updateMetrics(ReaderScrollMetrics value) {
    if (identical(metrics, value)) return;
    metrics = value;
    markNeedsLayout();
  }

  @override
  double? get itemExtent => null;

  @override
  ItemExtentBuilder get itemExtentBuilder => (index, dimensions) {
    if (index < 0 || index >= metrics.pageCount) return null;
    return metrics.itemExtentFor(index);
  };

  @override
  double indexToLayoutOffset(double itemExtent, int index) =>
      metrics.itemOffsetFor(index);

  @override
  int getMinChildIndexForScrollOffset(
    double scrollOffset,
    double itemExtent,
  ) => metrics.firstItemIndexForOffset(scrollOffset);

  @override
  int getMaxChildIndexForScrollOffset(
    double scrollOffset,
    double itemExtent,
  ) => metrics.lastItemIndexForOffset(scrollOffset);

  @override
  double computeMaxScrollOffset(
    SliverConstraints constraints,
    double itemExtent,
  ) => metrics.contentExtent;
}

class _ScrollInkColorButton extends StatelessWidget {
  const _ScrollInkColorButton({required this.controller});

  final EditorController controller;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final isHl = controller.tool == EditorTool.highlighter;
    final activeColor =
        isHl ? controller.highlighterColor : controller.penColor;
    final palette =
        isHl ? AppColors.highlighterPalette : AppColors.penPalette;
    return MeowoAnchoredMenuButton<Color>(
      key: const ValueKey('scroll-tool-color'),
      tooltip: l10n.penColor,
      visualDensity: VisualDensity.compact,
      constraints: const BoxConstraints(minWidth: 180, maxWidth: 260),
      icon: Container(
        width: 18,
        height: 18,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: activeColor,
          border: Border.all(
            color: scheme.onSurface.withValues(alpha: 0.35),
            width: 1.5,
          ),
        ),
      ),
      onSelected: (color) {
        unawaited(HapticFeedback.selectionClick());
        controller.setActiveColor(color);
      },
      itemBuilder: (context) => [
        PopupMenuItem<Color>(
          enabled: false,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final color in palette)
                InkWell(
                  customBorder: const CircleBorder(),
                  onTap: () => Navigator.of(context).pop(color),
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: color,
                      border: Border.all(
                        color: color == activeColor
                            ? scheme.primary
                            : scheme.outlineVariant,
                        width: color == activeColor ? 2.4 : 1.0,
                      ),
                    ),
                    child: color == activeColor
                        ? Icon(
                            Icons.check,
                            size: 14,
                            color: color.computeLuminance() > 0.55
                                ? Colors.black87
                                : Colors.white,
                          )
                        : null,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

