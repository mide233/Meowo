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

part 'reader_scroll_sliver.dart';

part 'reader_scroll_metrics.dart';
part 'reader_page_tile.dart';
part 'reader_scroll_gestures.dart';
part 'reader_scroll_sync.dart';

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

class ReaderScrollViewState extends State<ReaderScrollView>
    with TickerProviderStateMixin {
  void _setState(VoidCallback fn) => setState(fn);

  late final AnimationController _zoomAnimController;
  double _zoomAnimStartZoom = 1.0;
  double _zoomAnimTargetZoom = 1.0;
  Offset? _zoomAnimFocal;
  bool _zoomAnimating = false;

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

  void _cancelZoomAnimation({bool snap = false}) {
    if (!_zoomAnimating) return;
    _zoomAnimating = false;
    _zoomAnimController.stop();
    final target = _zoomAnimTargetZoom;
    final focal = _zoomAnimFocal;
    _zoomAnimFocal = null;
    _pinchScale = 1.0;
    _pinchTranslation = Offset.zero;
    _pinchMatrixNotifier.value = Matrix4.identity();
    if (snap && !_disposed && mounted) {
      setScrollZoom(target, focalViewportPoint: focal);
    } else {
      _publishScrollZoom();
    }
  }

  void _onZoomAnimTick() {
    if (!_zoomAnimating || _disposed || !mounted) return;
    final t = MeowoMotion.standard.transform(_zoomAnimController.value);
    final currentZoom =
        ui.lerpDouble(_zoomAnimStartZoom, _zoomAnimTargetZoom, t) ??
        _zoomAnimTargetZoom;
    final ratio = currentZoom / math.max(0.0001, _scrollZoom);
    final viewport = _metrics?.viewport ?? context.size ?? Size.zero;
    final focus = _zoomAnimFocal ?? viewport.center(Offset.zero);
    final tx = focus.dx * (1.0 - ratio);
    final ty = focus.dy * (1.0 - ratio);
    _pinchScale = ratio;
    _pinchTranslation = _clampPinchTranslation(Offset(tx, ty), ratio);
    _updatePinchMatrix();
    _publishScrollZoom();
  }

  void _onZoomAnimStatus(AnimationStatus status) {
    if (status != AnimationStatus.completed || !_zoomAnimating) return;
    _zoomAnimating = false;
    final target = _zoomAnimTargetZoom;
    final focal = _zoomAnimFocal;
    _zoomAnimFocal = null;
    _pinchScale = 1.0;
    _pinchTranslation = Offset.zero;
    _pinchMatrixNotifier.value = Matrix4.identity();
    if (!_disposed && mounted) {
      setScrollZoom(target, focalViewportPoint: focal);
    }
  }

  void animateScrollZoomTo(
    double nextZoom, {
    Offset? focalViewportPoint,
  }) {
    if (_disposed || !mounted) return;
    final clamped = nextZoom.isFinite
        ? nextZoom.clamp(kReaderScrollMinZoom, kReaderScrollMaxZoom).toDouble()
        : 1.0;
    final snapped = (clamped - 1.0).abs() < 0.015 ? 1.0 : clamped;
    final currentEffective = scrollZoom;
    if ((snapped - currentEffective).abs() < 0.002) {
      _cancelZoomAnimation(snap: false);
      return;
    }
    if (MeowoMotion.reduce(context) || _metrics == null) {
      _cancelZoomAnimation(snap: false);
      setScrollZoom(snapped, focalViewportPoint: focalViewportPoint);
      return;
    }
    if (_zoomAnimating) {
      // Re-target seamlessly from current visual zoom.
      _zoomAnimController.stop();
      _zoomAnimStartZoom = currentEffective;
    } else {
      _haltActiveScrollActivities();
      _zoomAnimStartZoom = _scrollZoom;
    }
    _zoomAnimTargetZoom = snapped;
    _zoomAnimFocal = focalViewportPoint;
    _zoomAnimating = true;
    _zoomAnimController.forward(from: 0.0);
  }

  void zoomBy(double factor) {
    if (!factor.isFinite || factor <= 0) return;
    final base = _zoomAnimating ? _zoomAnimTargetZoom : _scrollZoom;
    animateScrollZoomTo(base * factor);
  }

  void resetZoom() {
    animateScrollZoomTo(1.0);
  }

  void toggleDoubleTapZoom(Offset globalPosition) {
    if (_disposed || !mounted || _scrollPinching) return;
    final box = context.findRenderObject() as RenderBox?;
    final local = box?.globalToLocal(globalPosition);
    final base = _zoomAnimating ? _zoomAnimTargetZoom : _scrollZoom;
    final targetZoom = base > 1.35 ? 1.0 : 2.0;
    unawaited(HapticFeedback.selectionClick());
    animateScrollZoomTo(targetZoom, focalViewportPoint: local);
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
    _zoomAnimController = AnimationController(
      vsync: this,
      duration: MeowoMotion.enterMedium,
    )
      ..addListener(_onZoomAnimTick)
      ..addStatusListener(_onZoomAnimStatus);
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
    _zoomAnimating = false;
    _zoomAnimController.removeListener(_onZoomAnimTick);
    _zoomAnimController.removeStatusListener(_onZoomAnimStatus);
    _zoomAnimController.dispose();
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

  bool get _isScrollTextSelectionActive =>
      !_disposed &&
      mounted &&
      !controller.isDisposed &&
      controller.meta.isBook &&
      controller.readerMode &&
      controller.readerLayout == ReaderLayout.scroll &&
      controller.tool == EditorTool.textSelect;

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
    final allowAnimate = animate && !MeowoMotion.reduce(context);
    try {
      if (allowAnimate && (offset - scrollController.position.pixels).abs() > 0.5) {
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
              onLongPressEndText: _onLongPressEndText,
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
                    ? Duration.zero
                    : MeowoMotion.enterFast,
                reverseDuration: reduced
                    ? Duration.zero
                    : MeowoMotion.exitFast,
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
                                            ? () => animateScrollZoomTo(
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
                                            ? () => animateScrollZoomTo(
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
