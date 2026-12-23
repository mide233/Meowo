import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/theme.dart';
import 'book_raster.dart';
import 'canvas_ruler.dart';
import 'editor_controller.dart';
import 'inline_text_editor.dart';
import 'ink_geometry.dart';
import 'ink_gestures.dart';
import 'ink_smoother.dart';
import 'mindmap_presentation.dart';
import 'mindmap_presentation_overlay.dart';
import 'page_painter.dart';
import 'reader_overlays.dart';
import 'reader_scroll_view.dart';
import 'snap_guides.dart';
import 'spatial_minimap.dart';
import 'study_board_logic.dart';
import 'text_style_dialog.dart';

const double kInfiniteMinZoom = 0.1;
const double kInfiniteMaxZoom = 8.0;
const double kPagedMinZoom = 1.0;
const double kPagedMaxZoom = 8.0;
const double kPagedSearchRevealMinZoom = 2.0;
const double kPagedPageMargin = 36.0;
const double kPagedCenterPullStartZoom = 1.5;
const Offset kInfiniteOriginScreen = Offset(32, 32);
const Rect kInfiniteCanvasBounds = Rect.fromLTRB(0, 0, 100000, 100000);
const Rect kInfiniteEmptyExportBounds = Rect.fromLTWH(0, 0, 1000, 700);

double pagedPageMargin(Size viewport) {
  final minSide = math.min(viewport.width, viewport.height);
  return (minSide * 0.06).clamp(4.0, kPagedPageMargin).toDouble();
}

double pagedFitScale(Size viewport, Size pageSize) {
  final margin = pagedPageMargin(viewport);
  final availableWidth = math.max(1.0, viewport.width - margin * 2);
  final availableHeight = math.max(1.0, viewport.height - margin * 2);
  return math
      .min(availableWidth / pageSize.width, availableHeight / pageSize.height)
      .clamp(0.05, 4.0)
      .toDouble();
}

Offset pagedCenteredOffset(Size viewport, Size pageSize, double scale) {
  return Offset(
    (viewport.width - pageSize.width * scale) / 2,
    (viewport.height - pageSize.height * scale) / 2,
  );
}

double pagedCenterPull(double zoom) {
  if (zoom >= kPagedCenterPullStartZoom) return 0;
  if (zoom <= kPagedMinZoom) return 1;
  return (kPagedCenterPullStartZoom - zoom) /
      (kPagedCenterPullStartZoom - kPagedMinZoom);
}

({Offset start, Offset end})? _textSelectionHandlePositions(
  List<TextQuad> quads,
) {
  if (quads.isEmpty) return null;
  return (start: quads.first.ll, end: quads.last.lr);
}

class CanvasView extends StatefulWidget {
  const CanvasView({
    super.key,
    required this.controller,
    this.zoomNotifier,
    this.onReaderChromeToggle,
    this.onExternalLinkTap,
    this.onOpenWikiLink,
    this.onCopySelectionOutline,
    this.onSaveFailure,
    this.minimapBottomInset = 12.0,
    this.onMinimapVisibilityChanged,
    this.presentation,
    this.onAudioSeekElementTap,
  });

  final EditorController controller;
  final ValueNotifier<double>? zoomNotifier;
  final VoidCallback? onReaderChromeToggle;
  final ValueChanged<BookLink>? onExternalLinkTap;
  final ValueChanged<String>? onOpenWikiLink;
  final VoidCallback? onCopySelectionOutline;
  final VoidCallback? onSaveFailure;
  final double minimapBottomInset;
  final ValueChanged<bool>? onMinimapVisibilityChanged;
  final MindmapPresentationController? presentation;
  final bool Function(String elementId)? onAudioSeekElementTap;

  @override
  State<CanvasView> createState() => CanvasViewState();
}

class CanvasViewState extends State<CanvasView>
    with TickerProviderStateMixin {
  late final AnimationController _zoomAnimController;
  late final AnimationController _pageTurnAnimController;
  int _lastAnimatedPageIndex = -1;
  String? _lastAnimatedPageId;
  int _pageTurnDirection = 1;
  double _animStartZoom = 1.0;
  double _animEndZoom = 1.0;
  Offset _animStartOffset = Offset.zero;
  Offset _animEndOffset = Offset.zero;
  final List<Offset> _points = [];
  final List<double> _pressures = [];
  final List<Offset> _lasso = [];
  bool _drawing = false;
  final ValueNotifier<bool> _drawingNotifier = ValueNotifier<bool>(false);
  bool _erasing = false;
  bool _invertedEraser = false;
  Offset? _eraseLast;
  Offset? _eraserCursor;
  Offset? _hoverCursor;
  bool _hoverEraser = false;
  bool _drawingHighlighter = false;
  BrushKind _drawingBrush = BrushKind.ballpoint;
  Color _drawingColor = const Color(0xFF2B2A27);
  double _drawingWidth = 2.5;
  int? _toolPointer;
  PointerDeviceKind? _toolKind;
  EditorTool? _activePointerTool;
  final InkSmoother _smoother = InkSmoother();

  // Ephemeral non-blocking gesture feedback pill (QuickShape / 2-finger Undo / 3-finger Redo).
  final ValueNotifier<String?> _feedbackBadge = ValueNotifier<String?>(null);
  Timer? _feedbackTimer;

  // Selection rotation state.
  Offset? _rotatePivot;
  double _rotateStartAngle = 0;
  double? _rotateLiveDegrees;
  Rect? _moveStartBounds;
  List<Rect> _moveSiblingBounds = const [];
  List<SnapGuideLine> _snapGuides = const [];
  bool _wasSnappedX = false;
  bool _wasSnappedY = false;
  bool _wasRotateSnapped = false;

  // Text side-reflow handle state (0 = left, 1 = right).
  int _textReflowHandle = -1;
  Rect? _textReflowStartBounds;

  // Double-tap on TextElement to launch inline editing.
  DateTime? _lastSelectTapTime;
  Offset? _lastSelectTapPos;
  String? _lastSelectTapId;
  DateTime? _lastEmptyCanvasTapTime;
  Offset? _lastEmptyCanvasTapPos;

  // Zoom Window target box drag state.
  bool _draggingZoomBox = false;
  Offset? _zoomBoxDragLast;
  // On-canvas Virtual Ruler interaction state (120Hz zero-rebuild via _liveInk).
  int _rulerPointer = -1;
  PointerDeviceKind? _rulerPointerKind;
  String _rulerGesture = ''; // 'move' | 'rotate'
  Offset? _rulerDragLast;
  double _rulerRotateStartAngle = 0;
  double _rulerStartAngleRadians = 0;
  bool _rulerWasSnapped = false;
  int _rulerStrokeEdgeSign = 0;
  Offset? _rulerStrokeOrigin;

  // Ephemeral 120Hz Laser Pointer fading trail (0% CPU when idle).
  Ticker? _laserTicker;
  final List<({Offset point, int timeMs, int strokeId})> _laserTrail = [];
  int _laserStrokeGen = 0;
  bool _laserDrawing = false;
  static const int _kLaserFadeMs = 1100;

  // Draw-and-hold QuickShape state (with live post-snap drag refinement).
  Timer? _quickShapeTimer;
  List<Offset>? _snappedShapePoints;
  QuickShapeMatch? _quickShapeMatch;
  Offset? _quickShapeLastLocal;

  // Palm-before-stylus preemption & multi-finger tap Undo/Redo.
  DateTime? _touchStrokeStartTime;
  DateTime? _touchTapDownTime;
  final Map<int, Offset> _touchTapStarts = {};
  int _touchTapMaxCount = 0;
  bool _touchTapMoved = false;

  // Hand-mode long-press PDF text selection & double-tap zoom.
  Timer? _handLongPressTimer;
  bool _handLongPressTriggered = false;
  DateTime? _lastHandTapTime;
  Offset? _lastHandTapPos;

  bool _shaping = false;
  Offset? _shapeStart;
  ShapeKind? _shapeKind;
  List<Offset> _shapePreview = const [];
  PageModel? _shapePage;
  double _shapeMinimumExtent = 2.0;

  bool _selecting = false;
  String _selectGesture = '';
  Offset? _selectStart;
  int _scaleHandle = -1;
  Rect? _scaleStartBounds;
  bool _selectAdditive = false;

  bool _textSelecting = false;
  bool _textSelectMoved = false;
  bool _textSelectCreatedSelection = false;
  int _textHandleIndex = -1;
  Offset? _textSelectStart;

  bool _panning = false;
  Offset? _panLast;
  bool _middlePan = false;
  int _middlePanPointer = -1;
  Offset? _middleLast;
  int _handPointer = -1;
  Offset? _handDownLocal;
  bool _handMovedEnough = false;
  final Map<int, Offset> _touches = {};
  bool _viewGesture = false;
  Offset _pinchLastCenter = Offset.zero;
  double _pinchLastDistance = 1.0;
  bool? _pinchZoomingOut;

  bool _swipePending = false;
  bool _swiping = false;
  int _swipePointer = -1;
  Offset _swipeStart = Offset.zero;
  double _swipeDx = 0;
  final List<({double dx, Duration time})> _swipeSamples = [];

  double _wheelPageAccumulator = 0;
  DateTime? _lastWheelTurn;
  double _trackpadScale = 1.0;

  double _zoom = 1.0;
  double _lastScale = 1.0;
  PageModel? _cachedMetaPage;
  int _cachedElementCount = 0;
  Rect _cachedEffectiveInfiniteBounds = kInfiniteCanvasBounds;
  List<StrokeElement> _infiniteDeltaStrokes = const [];

  void _syncCachedPageMetrics(PageModel page) {
    if (identical(_cachedMetaPage, page)) return;
    _cachedMetaPage = page;
    var count = 0;
    var minX = 0.0;
    var minY = 0.0;
    for (final layer in page.layers) {
      if (!layer.visible) continue;
      count += layer.elements.length;
      if (_isInfinite) {
        for (final el in layer.elements) {
          final b = visualElementBounds(el);
          if (b.left.isFinite && b.left < minX) minX = b.left;
          if (b.top.isFinite && b.top < minY) minY = b.top;
        }
      }
    }
    _cachedElementCount = count;
    // Default OneNote 4th quadrant [0, 100000] x [0, 100000], smoothly
    // expanding negatively only when genuine legacy centered-board elements
    // sit well into negative coordinates (never due to stroke-width padding or
    // slight touches near the (0, 0) top-left paper corner).
    _cachedEffectiveInfiniteBounds = Rect.fromLTRB(
      minX < -48.0 ? math.max(-100000.0, minX - 48.0) : 0.0,
      minY < -48.0 ? math.max(-100000.0, minY - 48.0) : 0.0,
      kInfiniteCanvasBounds.right,
      kInfiniteCanvasBounds.bottom,
    );
  }
  double _fitScale = 1.0;
  Offset _offset = Offset.zero;
  bool _needsFit = true;
  String? _fittedPageId;
  Size _viewportSize = Size.zero;
  Size _pageSize = Size.zero;
  PageMargins _pageMargins = PageMargins.zero;

  final _CanvasLiveInk _liveInk = _CanvasLiveInk();

  bool _zoomPublishScheduled = false;
  ui.Picture? _staticPicture;
  _StaticSceneKey? _staticKey;
  ui.Image? _staticBackingImage;
  _StaticSceneKey? _staticBackingImageKey;
  _StaticSceneKey? _staticPendingBakeKey;
  double _staticBackingScale = 0;
  int _staticBakeGeneration = 0;
  bool _staticBakePending = false;
  Timer? _staticBakeTimer;
  int _staticRecordCount = 0;
  PageModel? _imageIdsPage;
  List<String> _imageIds = const [];

  int _observedSearchNavigationGeneration = 0;
  int _observedViewportFitGeneration = 0;
  int _observedCanvasFocusGeneration = 0;
  bool _tintPickerExpanded = false;
  bool _strokeStylePickerExpanded = false;
  bool _minimapVisible = false;
  Rect? _cachedInfiniteCullWorld;
  Rect? _cachedPagedCullWorld;
  String? _cachedPagedCullPageId;
  int _hiddenMindmapVersion = 0;
  Set<String> _lastHiddenMindmapIds = const {};
  int _revealedTapeVersion = 0;
  Set<String> _lastRevealedTapeIds = const {};
  int _audioDimmedVersion = 0;
  Set<String> _lastAudioDimmedIds = const {};
  bool _searchRevealScheduled = false;
  EditorController? _pendingSearchRevealController;
  String? _pendingSearchRevealPageId;
  int? _pendingSearchRevealGeneration;
  int? _pendingSearchRevealActiveIndex;

  EditorController get controller => widget.controller;
  bool get _isInfinite => controller.kind == DocumentKind.infinite;
  bool get _atFitZoom => !_needsFit && (_zoom - 1.0).abs() < 0.02;
  double get zoom => _zoom;
  Offset get visibleWorldCenter {
    if (_viewportSize.isEmpty || _lastScale <= 0) return Offset.zero;
    return Offset(
      (_viewportSize.width / 2 - _offset.dx) / _lastScale,
      (_viewportSize.height / 2 - _offset.dy) / _lastScale,
    );
  }

  /// Number of times the static scene picture has been re-recorded. Exposed
  /// for regression tests that guard static picture invalidation.
  @visibleForTesting
  int get staticPictureRecordCount => _staticRecordCount;

  @visibleForTesting
  List<String> get debugImageTokens => _staticKey?.imageTokens ?? const [];

  @visibleForTesting
  bool get debugShaping => _shaping;

  @visibleForTesting
  List<Offset> get debugShapePreview => List.unmodifiable(_shapePreview);

  static const Object _unsetSceneInput = Object();

  /// Compares a candidate scene against the currently recorded static scene
  /// key. Any omitted argument keeps the current value; passing `raster: null`
  /// explicitly simulates raster eviction. Exposed only for cache-key tests.
  @visibleForTesting
  bool debugStaticSceneKeyWouldMatch({
    DocumentKind? kind,
    PaperSpec? paper,
    BrushSettings? brushes,
    PageModel? page,
    Object? raster = _unsetSceneInput,
    List<String>? imageTokens,
  }) {
    final current = _staticKey;
    if (current == null) return false;
    final candidate = _StaticSceneKey(
      kind: kind ?? current.kind,
      paper: paper ?? current.paper,
      brushes: brushes ?? current.brushes,
      page: page ?? current.page,
      raster: identical(raster, _unsetSceneInput)
          ? current.raster
          : raster as BookRasterPage?,
      rasterTile: current.rasterTile,
      imageTokens: imageTokens ?? current.imageTokens,
      readingTheme: current.readingTheme,
      paperTone: current.paperTone,
      hiddenElementId: current.hiddenElementId,
      hiddenElementsVersion: current.hiddenElementsVersion,
      revealedTapeVersion: current.revealedTapeVersion,
      audioDimmedVersion: current.audioDimmedVersion,
      infiniteCullRect: current.infiniteCullRect,
      pagedCullRect: current.pagedCullRect,
    );
    return candidate == current;
  }

  Offset _toPage(Offset local) => (local - _offset) / _lastScale;

  /// Converts page/world coordinates to local canvas coordinates.
  Offset worldToScreen(Offset point) => _offset + point * _lastScale;

  /// Current page rectangle on screen for paged/book documents.
  Rect? get pagePixelRect => _isInfinite
      ? null
      : Rect.fromLTWH(
          _offset.dx,
          _offset.dy,
          _pageSize.width * _lastScale,
          _pageSize.height * _lastScale,
        );

  /// Absolute world-to-screen scale currently in use.
  double get currentScale => _lastScale;

  /// Pans the view by a screen-space delta (used by keyboard navigation).
  void panByScreen(Offset delta) {
    if (_viewportSize.isEmpty) return;
    _panBy(delta);
  }

  /// Zooms around the viewport center by [factor] (used by keyboard shortcuts).
  void zoomBy(double factor) {
    if (_viewportSize.isEmpty || _lastScale <= 0) return;
    _animateZoomAt(_viewportSize.center(Offset.zero), factor);
  }

  /// Animates smoothly to an explicit [targetZoom] around the viewport center.
  void animateZoomTo(double targetZoom) {
    if (_viewportSize.isEmpty || _lastScale <= 0 || _zoom <= 0) return;
    final clamped = _isInfinite
        ? targetZoom.clamp(kInfiniteMinZoom, kInfiniteMaxZoom).toDouble()
        : targetZoom.clamp(kPagedMinZoom, kPagedMaxZoom).toDouble();
    if ((clamped - _zoom).abs() < 0.001) return;
    _animateZoomAt(_viewportSize.center(Offset.zero), clamped / _zoom);
  }

  @override
  void initState() {
    super.initState();
    _zoomAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 260),
    )..addListener(_onZoomAnimTick);
    _pageTurnAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 210),
      value: 1.0,
    );
    _lastAnimatedPageIndex = controller.pageIndex;
    _lastAnimatedPageId = controller.page?.id;
    controller.addListener(_onControllerChanged);
    controller.brushState.addListener(_onBrushStateChanged);
    _observedSearchNavigationGeneration =
        controller.searchNavigationGeneration;
    _observedViewportFitGeneration = controller.viewportFitGeneration;
    _observedCanvasFocusGeneration = controller.pendingCanvasFocusPoint != null
        ? 0
        : controller.canvasFocusGeneration;
    _scheduleRegionFocusIfNeeded();
    if (controller.pendingCanvasFocusPoint != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || controller.isDisposed) return;
        final pt = controller.pendingCanvasFocusPoint;
        if (pt != null &&
            controller.canvasFocusGeneration != _observedCanvasFocusGeneration) {
          _observedCanvasFocusGeneration = controller.canvasFocusGeneration;
          centerOnWorldPoint(pt, minZoom: _isInfinite ? 0.9 : 1.4);
        }
      });
    }
  }

  void _stopZoomAnimation() {
    if (_zoomAnimController.isAnimating) {
      _zoomAnimController.stop();
    }
  }

  void _onZoomAnimTick() {
    if (!mounted || _viewportSize.isEmpty) return;
    final t = MeowoMotion.standard.transform(_zoomAnimController.value);
    final nextZoom = ui.lerpDouble(_animStartZoom, _animEndZoom, t) ?? _animEndZoom;
    final nextScale = _fitScale * nextZoom;
    final rawOffset = Offset.lerp(_animStartOffset, _animEndOffset, t) ?? _animEndOffset;
    final clamped = _isInfinite
        ? _clampInfiniteOffset(rawOffset, nextScale)
        : _pagedClampedOffset(rawOffset, nextZoom);
    setState(() {
      _zoom = nextZoom;
      _lastScale = nextScale;
      _offset = clamped;
      _needsFit = false;
    });
    _scheduleZoomPublish();
  }

  void _animateZoomAt(Offset focus, double factor) {
    if (MeowoMotion.reduce(context)) {
      _zoomAt(focus, factor);
      return;
    }
    final oldScale = _lastScale;
    if (oldScale <= 0 || _viewportSize.isEmpty) return;
    final pagePoint = (focus - _offset) / oldScale;
    final newZoom = _isInfinite
        ? (_zoom * factor).clamp(kInfiniteMinZoom, kInfiniteMaxZoom).toDouble()
        : (_zoom * factor).clamp(kPagedMinZoom, kPagedMaxZoom).toDouble();
    final nextScale = _fitScale * newZoom;
    var nextOffset = focus - pagePoint * nextScale;
    if (!_isInfinite) {
      nextOffset = _pagedClampedOffset(nextOffset, newZoom);
    } else {
      nextOffset = _clampInfiniteOffset(nextOffset, nextScale);
    }
    _animStartZoom = _zoom;
    _animEndZoom = newZoom;
    _animStartOffset = _offset;
    _animEndOffset = nextOffset;
    _zoomAnimController.forward(from: 0);
  }

  void animateResetToFit() {
    if (MeowoMotion.reduce(context)) {
      resetToFit();
      return;
    }
    if (_viewportSize.isEmpty || controller.page == null) return;
    final targetOffset = _isInfinite
        ? _clampInfiniteOffset(kInfiniteOriginScreen, 1)
        : _centeredPageOrigin(_viewportSize, _pageSize, _fitScale);
    _animStartZoom = _zoom;
    _animEndZoom = 1.0;
    _animStartOffset = _offset;
    _animEndOffset = targetOffset;
    _fittedPageId = controller.page!.id;
    _zoomAnimController.forward(from: 0);
  }

  /// Non-destructively zooms & centers onto the printed PDF/book text bounding
  /// box (stripping wide academic margins without touching document data).
  /// Calling again when already cropped smoothly resets to fit-page.
  bool smartCropToTextBounds() {
    if (_isInfinite ||
        _viewportSize.width <= 24 ||
        _viewportSize.height <= 24 ||
        controller.page == null) {
      return false;
    }
    if (_zoom > 1.04) {
      animateResetToFit();
      return true;
    }
    final page = controller.page!;
    if (!page.width.isFinite ||
        !page.height.isFinite ||
        page.width <= 0 ||
        page.height <= 0) {
      return false;
    }
    final lines = controller.currentTextLines;
    if (lines.isEmpty) return false;
    Rect? union;
    for (final line in lines) {
      if (line.text.trim().isEmpty) continue;
      final b = line.bbox;
      if (!b.left.isFinite ||
          !b.top.isFinite ||
          !b.right.isFinite ||
          !b.bottom.isFinite ||
          b.width <= 0 ||
          b.height <= 0) {
        continue;
      }
      union = union == null ? b : union.expandToInclude(b);
    }
    if (union == null || union.width < 20 || union.height < 10) return false;
    final left = math.max(0.0, union.left - 14.0);
    final top = math.max(0.0, union.top - 18.0);
    final right = math.min(page.width, union.right + 14.0);
    final bottom = math.min(page.height, union.bottom + 18.0);
    if (right - left <= 1.0 || bottom - top <= 1.0) return false;
    final padded = Rect.fromLTRB(left, top, right, bottom);
    if (_fitScale <= 0) return false;
    final targetScale = (_viewportSize.width - 16.0) / padded.width;
    final rawZoom = targetScale / _fitScale;
    if (!rawZoom.isFinite || rawZoom <= 1.04) return false;
    final targetZoom = rawZoom.clamp(1.06, 4.5).toDouble();
    final finalScale = _fitScale * targetZoom;
    final desiredOffset = Offset(
      _viewportSize.width * 0.5 - padded.center.dx * finalScale,
      16.0 - padded.top * finalScale,
    );
    final clamped = _clampPagedOffset(
      desiredOffset,
      _viewportSize,
      _pageSize,
      finalScale,
    );
    if (MeowoMotion.reduce(context)) {
      setState(() {
        _zoom = targetZoom;
        _lastScale = finalScale;
        _offset = clamped;
        _needsFit = false;
        _fittedPageId = page.id;
      });
      _scheduleZoomPublish();
    } else {
      _animStartZoom = _zoom;
      _animEndZoom = targetZoom;
      _animStartOffset = _offset;
      _animEndOffset = clamped;
      _fittedPageId = page.id;
      _zoomAnimController.forward(from: 0);
    }
    return true;
  }

  void _onBrushStateChanged() {
    if (!mounted) return;
    _notifyLiveInk();
  }

  void _showFeedbackBadge(String message) {
    if (!mounted) return;
    _feedbackTimer?.cancel();
    _feedbackBadge.value = message;
    _feedbackTimer = Timer(const Duration(milliseconds: 1100), () {
      if (mounted) _feedbackBadge.value = null;
    });
  }

  @override
  void didUpdateWidget(covariant CanvasView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      oldWidget.controller.brushState.removeListener(_onBrushStateChanged);
      widget.controller.addListener(_onControllerChanged);
      widget.controller.brushState.addListener(_onBrushStateChanged);
      _observedSearchNavigationGeneration =
          widget.controller.searchNavigationGeneration;
      _observedViewportFitGeneration = widget.controller.viewportFitGeneration;
      _observedCanvasFocusGeneration =
          widget.controller.pendingCanvasFocusPoint != null
          ? 0
          : widget.controller.canvasFocusGeneration;
      _tintPickerExpanded = false;
      _strokeStylePickerExpanded = false;
      _cachedInfiniteCullWorld = null;
      _clearPendingSearchReveal();
      // Switching tabs/controllers is a different reading session: never leak
      // the previous document's zoom, pan or wheel throttling state.
      _resetViewForNewPage(keepZoom: false);
      _resetWheelState();
      _resetRulerGesture();
      _imageIdsPage = null;
      _imageIds = const [];
      _lastAnimatedPageId = widget.controller.page?.id;
      _lastAnimatedPageIndex = widget.controller.pageIndex;
      _pageTurnAnimController.value = 1.0;
      _observedRegionFocusGeneration = 0;
      _scheduleRegionFocusIfNeeded();
      if (widget.controller.pendingCanvasFocusPoint != null) {
        final targetCtrl = widget.controller;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || targetCtrl.isDisposed || targetCtrl != controller) {
            return;
          }
          final pt = targetCtrl.pendingCanvasFocusPoint;
          if (pt != null &&
              targetCtrl.canvasFocusGeneration !=
                  _observedCanvasFocusGeneration) {
            _observedCanvasFocusGeneration = targetCtrl.canvasFocusGeneration;
            centerOnWorldPoint(pt, minZoom: _isInfinite ? 0.9 : 1.4);
          }
        });
      }
      return;
    }
    if (oldWidget.presentation == null && widget.presentation != null) {
      _cancelActiveGesture();
      _hoverCursor = null;
      _tintPickerExpanded = false;
      _strokeStylePickerExpanded = false;
      _notifyLiveInk();
    }
    _scheduleRegionFocusIfNeeded();
    final page = controller.page;
    if (page == null) return;
    if (_fittedPageId != null && _fittedPageId != page.id) {
      _resetViewForNewPage(keepZoom: controller.readerMode);
    }
    final currentIdx = controller.pageIndex;
    if (!_isInfinite &&
        _lastAnimatedPageId != null &&
        page.id != _lastAnimatedPageId) {
      _pageTurnDirection = currentIdx >= _lastAnimatedPageIndex ? 1 : -1;
      _lastAnimatedPageId = page.id;
      _lastAnimatedPageIndex = currentIdx;
      if (!MeowoMotion.reduce(context)) {
        _pageTurnAnimController.forward(from: 0.0);
      }
    } else {
      _lastAnimatedPageId = page.id;
      _lastAnimatedPageIndex = currentIdx;
    }
  }

  void _clearPendingSearchReveal() {
    _pendingSearchRevealController = null;
    _pendingSearchRevealPageId = null;
    _pendingSearchRevealGeneration = null;
    _pendingSearchRevealActiveIndex = null;
  }

  int _observedRegionFocusGeneration = 0;

  void _scheduleRegionFocusIfNeeded() {
    if (!mounted) return;
    final halo = controller.regionFocusHalo;
    if (halo == null ||
        halo.generation == _observedRegionFocusGeneration ||
        halo.pageIndex != controller.pageIndex) {
      return;
    }
    _observedRegionFocusGeneration = halo.generation;
    final expectedGen = halo.generation;
    final expectedController = controller;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted ||
          !identical(controller, expectedController) ||
          controller.isDisposed) {
        return;
      }
      final current = controller.regionFocusHalo;
      final page = controller.page;
      if (current == null ||
          current.generation != expectedGen ||
          page == null ||
          current.pageIndex != controller.pageIndex) {
        return;
      }
      final nr = current.normalizedRect;
      final center = Offset(
        nr.center.dx * page.width,
        nr.center.dy * page.height,
      );
      revealPagePoint(center, minZoom: 1.8);
    });
  }

  void _onControllerChanged() {
    if (!mounted) return;
    if ((_tintPickerExpanded || _strokeStylePickerExpanded) &&
        !controller.hasSelection) {
      _tintPickerExpanded = false;
      _strokeStylePickerExpanded = false;
    }
    _scheduleRegionFocusIfNeeded();
    final fitGen = controller.viewportFitGeneration;
    if (fitGen != _observedViewportFitGeneration) {
      _observedViewportFitGeneration = fitGen;
      if (_isInfinite) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || controller.isDisposed || !_isInfinite) return;
          final page = controller.page;
          if (page == null || _viewportSize.isEmpty) return;
          setState(() {
            if (hasInfiniteContent(
              page,
              hiddenIds: controller.hiddenMindmapElementIds,
            )) {
              _fitInfiniteContent(_viewportSize, page);
            } else {
              _zoom = 1.0;
              _lastScale = 1.0;
              _offset = _clampInfiniteOffset(kInfiniteOriginScreen, 1);
            }
            _needsFit = false;
            _fittedPageId = page.id;
          });
          _scheduleZoomPublish();
        });
      }
    }
    final focusGen = controller.canvasFocusGeneration;
    if (focusGen != _observedCanvasFocusGeneration) {
      _observedCanvasFocusGeneration = focusGen;
      final pt = controller.pendingCanvasFocusPoint;
      final minZoom = controller.pendingCanvasFocusMinZoom;
      if (pt != null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || controller.isDisposed) return;
          centerOnWorldPoint(pt, minZoom: minZoom);
        });
      }
    }
    final generation = controller.searchNavigationGeneration;
    if (generation == _observedSearchNavigationGeneration) return;
    _observedSearchNavigationGeneration = generation;
    _pendingSearchRevealController = controller;
    _pendingSearchRevealPageId = controller.page?.id;
    _pendingSearchRevealGeneration = generation;
    _pendingSearchRevealActiveIndex = controller.activeSearchMatchIndex;
    if (_searchRevealScheduled) return;
    _searchRevealScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _searchRevealScheduled = false;
      if (!mounted) return;
      _runPendingSearchReveal();
    });
  }

  void _runPendingSearchReveal() {
    final expectedController = _pendingSearchRevealController;
    final expectedPageId = _pendingSearchRevealPageId;
    final expectedGeneration = _pendingSearchRevealGeneration;
    final expectedActiveIndex = _pendingSearchRevealActiveIndex;
    _clearPendingSearchReveal();
    if (!mounted || expectedController == null) return;
    final active = controller;
    if (!identical(active, expectedController) || active.isDisposed) return;
    if (active.page?.id != expectedPageId) return;
    if (active.searchNavigationGeneration != expectedGeneration) return;
    if (active.activeSearchMatchIndex != expectedActiveIndex) return;
    if (!active.meta.isBook || !active.readerMode) return;
    if (active.readerLayout != ReaderLayout.paged) return;
    final result = active.bookSearchResult;
    final activeIndex = active.activeSearchMatchIndex;
    if (result == null ||
        activeIndex < 0 ||
        activeIndex >= result.matches.length) {
      return;
    }
    final match = result.matches[activeIndex];
    final page = active.page;
    if (page == null || page.isNotePage || page.sourceIndex == null) return;
    if (match.pageIndex != page.sourceIndex) return;
    final point = readerSearchMatchPagePoint(match);
    if (point == null) return;
    revealPagePoint(point);
  }

  /// Centers [pagePoint] in paged mode, zooming to at least [minZoom].
  ///
  /// Only valid paged geometry updates the transform. The static scene picture
  /// is never invalidated or re-recorded. Returns true when the view changed.
  bool revealPagePoint(
    Offset pagePoint, {
    double minZoom = kPagedSearchRevealMinZoom,
  }) {
    if (!mounted || controller.isDisposed) return false;
    if (_isInfinite) return false;
    final page = controller.page;
    if (page == null) return false;
    if (!pagePoint.dx.isFinite || !pagePoint.dy.isFinite) return false;
    if (!minZoom.isFinite) return false;
    if (!_zoom.isFinite || !_fitScale.isFinite || _fitScale <= 0) return false;
    if (!_viewportSize.width.isFinite ||
        !_viewportSize.height.isFinite ||
        _viewportSize.isEmpty ||
        !_pageSize.width.isFinite ||
        !_pageSize.height.isFinite ||
        _pageSize.isEmpty) {
      return false;
    }
    final targetZoom =
        math.max(_zoom, minZoom).clamp(kPagedMinZoom, kPagedMaxZoom).toDouble();
    final scale = _fitScale * targetZoom;
    if (!scale.isFinite || scale <= 0) return false;
    final center = _viewportSize.center(Offset.zero);
    final candidate = center - pagePoint * scale;
    final offset = _clampPagedOffset(candidate, _viewportSize, _pageSize, scale);
    if (!offset.dx.isFinite || !offset.dy.isFinite) return false;
    setState(() {
      _zoom = targetZoom;
      _lastScale = scale;
      _offset = offset;
      _needsFit = false;
      _fittedPageId = page.id;
    });
    _scheduleZoomPublish();
    return true;
  }

  void resetToFit() {
    _stopZoomAnimation();
    if (_viewportSize.isEmpty || controller.page == null) return;
    setState(() {
      _zoom = 1.0;
      _offset = _isInfinite
          ? _clampInfiniteOffset(kInfiniteOriginScreen, 1)
          : _centeredPageOrigin(_viewportSize, _pageSize, _fitScale);
      _needsFit = false;
      _fittedPageId = controller.page!.id;
    });
  }

  void resetInfiniteOrigin() {
    if (!_isInfinite || _viewportSize.isEmpty) return;
    setState(() {
      _zoom = 1.0;
      _offset = _clampInfiniteOffset(kInfiniteOriginScreen, 1);
      _needsFit = false;
      _fittedPageId = controller.page!.id;
    });
  }

  bool fitInfiniteContent() {
    final page = controller.page;
    if (!_isInfinite || _viewportSize.isEmpty || page == null) return false;
    if (!hasInfiniteContent(
      page,
      hiddenIds: controller.hiddenMindmapElementIds,
    )) {
      resetInfiniteOrigin();
      return false;
    }
    setState(() {
      _fitInfiniteContent(_viewportSize, page);
      _needsFit = false;
      _fittedPageId = page.id;
    });
    return true;
  }

  void _resetViewForNewPage({bool keepZoom = false}) {
    if (!keepZoom) {
      _zoom = 1.0;
      _offset = Offset.zero;
    }
    _needsFit = true;
    _fittedPageId = null;
    _tintPickerExpanded = false;
    _strokeStylePickerExpanded = false;
    _cachedInfiniteCullWorld = null;
    _cachedPagedCullWorld = null;
    _cachedPagedCullPageId = null;
    _panning = false;
    _middlePan = false;
    _viewGesture = false;
    _touches.clear();
    _swipePending = false;
    _swiping = false;
    _swipeDx = 0;
    _swipePointer = -1;
    _swipeSamples.clear();
    _drawing = false;
    _drawingNotifier.value = false;
    _erasing = false;
    _invertedEraser = false;
    _eraserCursor = null;
    _cancelQuickShapeTimer();
    _snappedShapePoints = null;
    _quickShapeMatch = null;
    _quickShapeLastLocal = null;
    _clearLaserTrail();
    _touchStrokeStartTime = null;
    _selecting = false;
    _selectAdditive = false;
    _toolPointer = null;
    _toolKind = null;
    _points.clear();
    _pressures.clear();
    _lasso.clear();
    _clearShapeGesture();
    _resetTextSelectionGesture();
    _resetHandGesture();
    _wheelPageAccumulator = 0;
    _trackpadScale = 1.0;
    _retireStaticPicture(_staticPicture);
    _staticPicture = null;
    _staticKey = null;
    _infiniteDeltaStrokes = const [];
    _cachedMetaPage = null;
    _clearStaticBacking();
  }

  @visibleForTesting
  String? get debugInfiniteHeaderTitle => _staticKey?.infiniteHeaderTitle;

  final List<ui.Image> _retiredBackingImages = <ui.Image>[];
  final List<ui.Picture> _retiredStaticPictures = <ui.Picture>[];
  bool _backingDisposeScheduled = false;

  void _retireStaticPicture(ui.Picture? picture, {bool immediate = false}) {
    if (picture == null) return;
    if (immediate) {
      picture.dispose();
      return;
    }
    _retiredStaticPictures.add(picture);
    if (!_backingDisposeScheduled) {
      _backingDisposeScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _backingDisposeScheduled = false;
        _flushRetiredBackingImages();
      });
    }
  }

  void _retireStaticBackingImage(ui.Image? image, {bool immediate = false}) {
    if (image == null) return;
    if (immediate) {
      image.dispose();
      return;
    }
    _retiredBackingImages.add(image);
    if (!_backingDisposeScheduled) {
      _backingDisposeScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _backingDisposeScheduled = false;
        _flushRetiredBackingImages();
      });
    }
  }

  void _flushRetiredBackingImages() {
    for (final img in _retiredBackingImages) {
      img.dispose();
    }
    _retiredBackingImages.clear();
    for (final pic in _retiredStaticPictures) {
      pic.dispose();
    }
    _retiredStaticPictures.clear();
  }

  void _clearStaticBacking({bool immediate = false}) {
    _staticBakeGeneration++;
    _staticBakePending = false;
    _staticBakeTimer?.cancel();
    _staticBakeTimer = null;
    final old = _staticBackingImage;
    _staticBackingImage = null;
    _staticBackingImageKey = null;
    _staticPendingBakeKey = null;
    _staticBackingScale = 0;
    _retireStaticBackingImage(old, immediate: immediate);
  }

  void _maybeBakeStaticBacking(
    ui.Picture picture,
    _StaticSceneKey key,
    PageModel page,
    double screenScale,
    double dpr,
  ) {
    if (_isInfinite || !mounted || screenScale <= 0 || !screenScale.isFinite) {
      return;
    }
    // Skip async raster-thread texture baking under headless widget tests so
    // FakeAsync pumpAndSettle stays deterministic and never leaks pending tasks.
    if (WidgetsBinding.instance is! WidgetsFlutterBinding) return;
    final margins = page.margins;
    final totalW = page.width + margins.left + margins.right;
    final totalH = page.height + margins.top + margins.bottom;
    if (totalW <= 0 || totalH <= 0) return;

    var bakeScale = screenScale * dpr;
    final maxDim = math.max(totalW, totalH);
    if (maxDim * bakeScale > 2048.0) {
      bakeScale = 2048.0 / maxDim;
    }
    if (!bakeScale.isFinite || bakeScale <= 0) return;

    if (_staticBackingImageKey == key &&
        _staticBackingImage != null &&
        (_staticBackingScale - bakeScale).abs() <= bakeScale * 0.15) {
      return;
    }
    if (_staticBakePending && _staticPendingBakeKey == key) return;

    final pixelW = (totalW * bakeScale).round().clamp(1, 2048);
    final pixelH = (totalH * bakeScale).round().clamp(1, 2048);
    final generation = ++_staticBakeGeneration;
    _staticBakePending = true;
    _staticPendingBakeKey = key;
    _staticBakeTimer?.cancel();
    // Defer GPU texture baking by 250ms so entry slide transitions and rapid
    // consecutive ink strokes never contend with picture.toImage() on the
    // raster thread.
    _staticBakeTimer = Timer(const Duration(milliseconds: 250), () {
      _staticBakeTimer = null;
      if (!mounted ||
          generation != _staticBakeGeneration ||
          _staticKey != key ||
          _staticPicture == null) {
        return;
      }
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      final prevImage = _staticBackingImage;
      final prevKey = _staticBackingImageKey;
      final appended = _appendedTopStrokes(
        prevKey: prevKey,
        nextKey: key,
        prevScale: _staticBackingScale,
        nextScale: bakeScale,
      );
      if (prevImage != null && appended != null && appended.isNotEmpty) {
        // O(k) incremental ink backing update: blit previous backing texture
        // and paint only the newly committed delta strokes on top.
        final isBookSource = controller.meta.isBook && !page.isNotePage;
        final isDarkSurface = isBookSource
            ? controller.readingTheme.isDark
            : controller.paperTone.isDark;
        final revealedTapeIds = controller.revealedTapeIds;
        canvas.drawImage(prevImage, Offset.zero, Paint());
        canvas.save();
        canvas.translate(margins.left * bakeScale, margins.top * bakeScale);
        canvas.scale(bakeScale, bakeScale);
        for (final stroke in appended) {
          paintStroke(
            canvas,
            stroke,
            1.0,
            controller.meta.brushes,
            darkSurface: isDarkSurface,
            tapeRevealed:
                stroke.brush == BrushKind.tape &&
                revealedTapeIds.contains(stroke.id),
          );
        }
        canvas.restore();
      } else {
        canvas.translate(margins.left * bakeScale, margins.top * bakeScale);
        canvas.scale(bakeScale, bakeScale);
        canvas.drawPicture(_staticPicture!);
      }
      final scaledPicture = recorder.endRecording();

      unawaited(() async {
        ui.Image? baked;
        try {
          baked = await scaledPicture.toImage(pixelW, pixelH);
        } catch (_) {
          baked = null;
        } finally {
          scaledPicture.dispose();
        }
        if (!mounted ||
            generation != _staticBakeGeneration ||
            _staticKey != key) {
          baked?.dispose();
          return;
        }
        _staticBakePending = false;
        _staticPendingBakeKey = null;
        if (baked == null) return;
        final previous = _staticBackingImage;
        _staticBackingImage = baked;
        _staticBackingImageKey = key;
        _staticBackingScale = bakeScale;
        _retireStaticBackingImage(previous);
        setState(() {});
      }());
    });
  }

  /// Detects the continuous handwriting hot path: [nextKey] differs from
  /// [prevKey] ONLY by `1..64` newly appended [StrokeElement]s on the topmost
  /// visible layer, enabling O(k) incremental overlay & GPU backing blits
  /// without ever disposing `_staticBackingImage` while writing continuously.
  List<StrokeElement>? _appendedTopStrokes({
    required _StaticSceneKey? prevKey,
    required _StaticSceneKey nextKey,
    required double prevScale,
    required double nextScale,
  }) {
    if (prevKey == null) return null;
    if ((prevScale - nextScale).abs() > 1e-4) return null;
    if (prevKey.kind != nextKey.kind ||
        prevKey.readingTheme != nextKey.readingTheme ||
        prevKey.paperTone != nextKey.paperTone ||
        prevKey.hiddenElementId != nextKey.hiddenElementId ||
        prevKey.hiddenElementsVersion != nextKey.hiddenElementsVersion ||
        prevKey.revealedTapeVersion != nextKey.revealedTapeVersion ||
        prevKey.audioDimmedVersion != nextKey.audioDimmedVersion ||
        prevKey.infiniteHeaderTitle != nextKey.infiniteHeaderTitle ||
        prevKey.infiniteCullRect != nextKey.infiniteCullRect ||
        prevKey.pagedCullRect != nextKey.pagedCullRect ||
        !identical(prevKey.paper, nextKey.paper) ||
        !identical(prevKey.brushes, nextKey.brushes) ||
        !identical(prevKey.raster, nextKey.raster) ||
        !identical(prevKey.rasterTile, nextKey.rasterTile) ||
        !listEquals(prevKey.imageTokens, nextKey.imageTokens)) {
      return null;
    }
    final oldPage = prevKey.page;
    final newPage = nextKey.page;
    if (oldPage.id != newPage.id ||
        oldPage.width != newPage.width ||
        oldPage.height != newPage.height ||
        oldPage.margins != newPage.margins ||
        oldPage.background != newPage.background ||
        !identical(oldPage.body, newPage.body) ||
        oldPage.layers.length != newPage.layers.length) {
      return null;
    }
    int? changedLayer;
    for (var i = 0; i < oldPage.layers.length; i++) {
      final a = oldPage.layers[i];
      final b = newPage.layers[i];
      if (identical(a, b)) continue;
      if (changedLayer != null) return null;
      if (a.id != b.id ||
          a.visible != b.visible ||
          !b.visible ||
          (a.opacity - b.opacity).abs() > 1e-4 ||
          b.opacity < 0.999) {
        return null;
      }
      changedLayer = i;
    }
    if (changedLayer == null) return null;
    for (var i = changedLayer + 1; i < newPage.layers.length; i++) {
      final above = newPage.layers[i];
      if (above.visible && above.elements.isNotEmpty) return null;
    }
    final oldElems = oldPage.layers[changedLayer].elements;
    final newElems = newPage.layers[changedLayer].elements;
    final deltaCount = newElems.length - oldElems.length;
    if (deltaCount < 1 || deltaCount > 64) return null;
    for (var i = 0; i < oldElems.length; i++) {
      if (!identical(oldElems[i], newElems[i])) return null;
    }
    final added = <StrokeElement>[];
    for (var i = oldElems.length; i < newElems.length; i++) {
      final el = newElems[i];
      if (el is! StrokeElement) return null;
      added.add(el);
    }
    return added;
  }

  void _resetWheelState() {
    _wheelPageAccumulator = 0;
    _lastWheelTurn = null;
    _trackpadScale = 1.0;
  }

  void _resetHandGesture() {
    _cancelHandLongPress();
    _handLongPressTriggered = false;
    _handPointer = -1;
    _handDownLocal = null;
    _handMovedEnough = false;
    _panLast = null;
  }

  void _cancelQuickShapeTimer() {
    _quickShapeTimer?.cancel();
    _quickShapeTimer = null;
  }

  void _cancelHandLongPress() {
    _handLongPressTimer?.cancel();
    _handLongPressTimer = null;
  }

  void _scheduleQuickShapeTimer() {
    _cancelQuickShapeTimer();
    if (!controller.brushState.quickShape) return;
    if (_rulerStrokeEdgeSign != 0) return;
    _quickShapeTimer = Timer(const Duration(milliseconds: 420), _trySnapQuickShape);
  }

  void _trySnapQuickShape() {
    _quickShapeTimer = null;
    if (!mounted || !_drawing || _rulerStrokeEdgeSign != 0 || _points.length < 4) {
      return;
    }
    final match = recognizeQuickShapeMatch(
      _points,
      lineOnly: _drawingHighlighter,
    );
    if (match == null || match.points.length < 2) return;
    _quickShapeMatch = match;
    _snappedShapePoints = match.points;
    _notifyLiveInk();
    unawaited(HapticFeedback.selectionClick());
    _showFeedbackBadge(context.l10n.quickShapeSnapped);
  }

  void _onHandLongPress(Offset localPosition) {
    _handLongPressTimer = null;
    if (!mounted || controller.isDisposed) return;
    if (controller.tool != EditorTool.hand ||
        !controller.readerMode ||
        !controller.meta.isBook ||
        _handMovedEnough ||
        _viewGesture ||
        _swiping) {
      return;
    }
    _handLongPressTriggered = true;
    _swipePending = false;
    if (_panning) setState(() => _panning = false);
    final pagePoint = _toPage(localPosition);
    if (controller.currentTextLines.isNotEmpty) {
      if (controller.selectWordAt(pagePoint)) {
        unawaited(HapticFeedback.selectionClick());
        _promoteHandPointerToSelectionDrag(pagePoint);
      }
      return;
    }
    unawaited(_loadAndSelectWordAt(pagePoint));
  }

  void _promoteHandPointerToSelectionDrag(Offset pagePoint) {
    final pointer = _handPointer;
    if (pointer == -1) return;
    _swipePending = false;
    _swiping = false;
    _handLongPressTriggered = false;
    _handPointer = -1;
    if (_panning) setState(() => _panning = false);
    _toolPointer = pointer;
    _toolKind = PointerDeviceKind.touch;
    _activePointerTool = EditorTool.textSelect;
    _textSelecting = true;
    _textHandleIndex = 1;
    _textSelectCreatedSelection = false;
    _textSelectStart = pagePoint;
    _textSelectMoved = true;
  }

  Future<void> _loadAndSelectWordAt(Offset pagePoint) async {
    await controller.loadCurrentPageReaderData();
    if (!mounted || controller.isDisposed) return;
    if (controller.tool != EditorTool.hand || !controller.readerMode) return;
    if (controller.selectWordAt(pagePoint)) {
      unawaited(HapticFeedback.selectionClick());
      _promoteHandPointerToSelectionDrag(pagePoint);
    }
  }

  void _clearShapeGesture() {
    _shaping = false;
    _shapeStart = null;
    _shapeKind = null;
    _shapePreview = const [];
    _shapePage = null;
    _shapeMinimumExtent = 2.0;
  }

  double _shapeMinExtentForScale(double scale) =>
      math.max(2.0, 4.0 / math.max(scale, 0.001));

  bool _isAdditiveSelectionPressed() {
    final keyboard = HardwareKeyboard.instance;
    return controller.additiveSelection ||
        keyboard.isShiftPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed;
  }

  CanvasInteractionPolicy get _interactionPolicy {
    if (widget.presentation != null) return CanvasInteractionPolicy.presentation;
    if (controller.readerMode) return CanvasInteractionPolicy.reader;
    return CanvasInteractionPolicy.annotate;
  }

  bool get _isPresenting =>
      _interactionPolicy == CanvasInteractionPolicy.presentation;

  bool get minimapVisible => _minimapVisible;

  void toggleMinimap() {
    if (!mounted || !_isInfinite) return;
    setState(() => _minimapVisible = !_minimapVisible);
    widget.onMinimapVisibilityChanged?.call(_minimapVisible);
  }

  /// Smoothly frames [worldRect] inside the Infinite Canvas viewport (used by
  /// Sprint 29 Mindmap Presentation Mode), respecting top/bottom HUD & system
  /// safe areas and clamping zoom so small cards stay legible while mega-trees
  /// still fit cleanly.
  void focusWorldRect(Rect worldRect, {double padding = 76.0}) {
    if (!mounted || !_isInfinite || _viewportSize.isEmpty || !worldRect.isFinite) {
      return;
    }
    final mediaPad = MediaQuery.paddingOf(context);
    final topSafe = mediaPad.top + 68.0;
    final bottomSafe = mediaPad.bottom + 82.0;
    final padded = worldRect.inflate(padding);
    final availW = math.max(40.0, _viewportSize.width - 48.0);
    final availH = math.max(40.0, _viewportSize.height - topSafe - bottomSafe);
    final targetZoom = math
        .min(
          availW / math.max(1.0, padded.width),
          availH / math.max(1.0, padded.height),
        )
        .clamp(0.15, 1.65)
        .toDouble();
    final safeCenter = Offset(
      _viewportSize.width / 2,
      topSafe + availH / 2,
    );
    final targetOffset = _clampInfiniteOffset(
      safeCenter - padded.center * targetZoom,
      targetZoom,
    );
    if ((targetZoom - _zoom).abs() < 0.005 &&
        (targetOffset - _offset).distance < 0.5) {
      return;
    }
    if (MeowoMotion.reduce(context)) {
      _stopZoomAnimation();
      setState(() {
        _zoom = targetZoom;
        _lastScale = targetZoom;
        _offset = targetOffset;
        _needsFit = false;
      });
      _scheduleZoomPublish();
      return;
    }
    _animStartZoom = _zoom;
    _animEndZoom = targetZoom;
    _animStartOffset = _offset;
    _animEndOffset = targetOffset;
    _zoomAnimController.forward(from: 0.0);
  }

  /// Centers the Infinite or Paged canvas smoothly onto [worldPoint].
  void centerOnWorldPoint(Offset worldPoint, {double? minZoom}) {
    if (!mounted ||
        _viewportSize.isEmpty ||
        !worldPoint.dx.isFinite ||
        !worldPoint.dy.isFinite) {
      return;
    }
    if (_isInfinite) {
      final targetZoom = (minZoom != null ? math.max(_zoom, minZoom) : _zoom)
          .clamp(kInfiniteMinZoom, kInfiniteMaxZoom)
          .toDouble();
      final nextOffset = _clampInfiniteOffset(
        _viewportSize.center(Offset.zero) - worldPoint * targetZoom,
        targetZoom,
      );
      setState(() {
        _zoom = targetZoom;
        _lastScale = targetZoom;
        _offset = nextOffset;
        _needsFit = false;
      });
      _scheduleZoomPublish();
    } else {
      revealPagePoint(worldPoint, minZoom: minZoom ?? 1.4);
    }
  }

  void _fitInfiniteContent(Size viewport, PageModel page) {
    final content = infiniteContentBounds(
      page,
      padding: 48,
      hiddenIds: controller.hiddenMindmapElementIds,
    );
    final availableWidth = math.max(1.0, viewport.width - 96);
    final availableHeight = math.max(1.0, viewport.height - 96);
    final fitted = math
        .min(
          availableWidth / math.max(1.0, content.width),
          availableHeight / math.max(1.0, content.height),
        )
        .clamp(kInfiniteMinZoom, kInfiniteMaxZoom)
        .toDouble();
    _zoom = fitted;
    _lastScale = fitted;
    _offset = viewport.center(Offset.zero) - content.center * fitted;
    _offset = _clampInfiniteOffset(_offset, fitted);
  }

  Offset _clampInfiniteOffset(Offset candidate, double scale) {
    if (!_isInfinite || scale <= 0 || _viewportSize.isEmpty) return candidate;
    final page = controller.page;
    if (page != null) _syncCachedPageMetrics(page);
    final bounds = _cachedEffectiveInfiniteBounds;
    final viewWidth = _viewportSize.width / scale;
    final viewHeight = _viewportSize.height / scale;
    // Keep a gentle 32px top-left workbench breathing margin so the OneNote
    // sheet origin corner (0, 0) stays clearly visible without drifting into
    // unbounded negative void.
    final marginWorld = kInfiniteOriginScreen.dx / scale;
    final minLeft = bounds.left - marginWorld;
    final minTop = bounds.top - marginWorld;
    final left = _clampInfiniteAxis(
      -candidate.dx / scale,
      minLeft,
      bounds.right,
      viewWidth,
    );
    final top = _clampInfiniteAxis(
      -candidate.dy / scale,
      minTop,
      bounds.bottom,
      viewHeight,
    );
    return Offset(-left * scale, -top * scale);
  }

  double _clampInfiniteAxis(double worldStart, double min, double max, double viewSize) {
    if (viewSize >= max - min) return (min + max - viewSize) / 2;
    return worldStart.clamp(min, max - viewSize).toDouble();
  }

  Offset _centeredPageOrigin(Size viewport, Size expandedSize, double scale) {
    final topLeft = pagedCenteredOffset(viewport, expandedSize, scale);
    return Offset(
      topLeft.dx + _pageMargins.left * scale,
      topLeft.dy + _pageMargins.top * scale,
    );
  }

  Offset _clampPagedOffset(Offset offset, Size viewport, Size pageSize, double scale) {
    final pageWidth = pageSize.width * scale;
    final pageHeight = pageSize.height * scale;
    final viewCenter = viewport.center(Offset.zero);
    final leftShift = _pageMargins.left * scale;
    final topShift = _pageMargins.top * scale;
    double dx;
    double dy;
    final overflowX = pageWidth - viewport.width;
    if (overflowX <= 0) {
      dx = (viewport.width - pageWidth) / 2 + leftShift;
    } else {
      // Ramp overscroll slack smoothly from 0 at pageWidth == viewport.width
      // up to viewCenter.dx so crossing viewport width during mid-zoom never
      // jumps horizontally, while zoomed views still allow centering edge hits.
      final slackX = math.min(viewCenter.dx, overflowX);
      dx = offset.dx
          .clamp(
            viewport.width - pageWidth - slackX + leftShift,
            slackX + leftShift,
          )
          .toDouble();
    }
    final overflowY = pageHeight - viewport.height;
    if (overflowY <= 0) {
      dy = (viewport.height - pageHeight) / 2 + topShift;
    } else {
      final slackY = math.min(viewCenter.dy, overflowY);
      dy = offset.dy
          .clamp(
            viewport.height - pageHeight - slackY + topShift,
            slackY + topShift,
          )
          .toDouble();
    }
    return Offset(dx, dy);
  }

  void _scheduleZoomPublish() {
    final notifier = widget.zoomNotifier;
    if (notifier == null) return;
    if ((notifier.value - _zoom).abs() < 0.000001) return;
    if (_zoomPublishScheduled) return;
    _zoomPublishScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _zoomPublishScheduled = false;
      if (!mounted) return;
      widget.zoomNotifier?.value = _zoom;
    });
  }

  void _syncLiveInkFields() {
    final activePoints = _shaping
        ? _shapePreview
        : (_snappedShapePoints ?? _points);
    _liveInk.points = activePoints;
    _liveInk.pressures = (_shaping || _snappedShapePoints != null)
        ? List<double>.filled(activePoints.length, 1.0)
        : _pressures;
    _liveInk.color = _drawingColor;
    _liveInk.width = _drawingWidth;
    _liveInk.highlighter = _shaping ? false : _drawingHighlighter;
    _liveInk.brush = _shaping
        ? (controller.brushState.penBrush == BrushKind.dashed
              ? BrushKind.dashed
              : BrushKind.ballpoint)
        : (_drawingHighlighter ? BrushKind.ballpoint : _drawingBrush);
    _liveInk.lasso = _lasso;
    _liveInk.eraserCursor = _eraserCursor;
    _liveInk.eraserRadius = controller.eraserRadius;
    _liveInk.hoverCursor = _hoverCursor;
    final hoverStylusTool = controller.stylusTool;
    _liveInk.hoverRadius = _hoverEraser
        ? controller.eraserRadius
        : math.max(
            2.0,
            (hoverStylusTool == EditorTool.highlighter
                    ? controller.highlighterWidth
                    : controller.penWidth) *
                0.55,
          );
    _liveInk.hoverColor = _hoverEraser
        ? const Color(0x9957534E)
        : (hoverStylusTool == EditorTool.highlighter
              ? controller.highlighterColor.withValues(alpha: 0.7)
              : controller.penColor.withValues(alpha: 0.85));
    _liveInk.zoomWindowBox =
        (!_isInfinite &&
                _interactionPolicy.allowsInkMutation &&
                controller.brushState.zoomWindowOpen)
            ? controller.brushState.zoomWindowBox
            : null;
    _liveInk.rulerState =
        (_interactionPolicy.allowsInkMutation &&
                !controller.readOnly &&
                controller.brushState.rulerOpen)
            ? controller.brushState.rulerState
            : null;
    _liveInk.laserTrail = List.of(_laserTrail);
    _liveInk.laserNowMs = DateTime.now().millisecondsSinceEpoch;
  }

  void _ensureLaserTicker() {
    _laserTicker ??= createTicker(_onLaserTick);
    if (!_laserTicker!.isActive) {
      _laserTicker!.start();
    }
  }

  void _onLaserTick(Duration _) {
    final now = DateTime.now().millisecondsSinceEpoch;
    _laserTrail.removeWhere((p) => now - p.timeMs > _kLaserFadeMs);
    if (_laserTrail.isEmpty && !_laserDrawing) {
      _laserTicker?.stop();
    }
    _notifyLiveInk();
  }

  void _clearLaserTrail() {
    final had = _laserTrail.isNotEmpty || _laserDrawing;
    _laserDrawing = false;
    _laserTrail.clear();
    _laserTicker?.stop();
    if (had) _notifyLiveInk();
  }

  void _notifyLiveInk() {
    _syncLiveInkFields();
    _liveInk.bump();
  }

  @override
  void dispose() {
    _zoomAnimController.dispose();
    _pageTurnAnimController.dispose();
    _laserTicker?.dispose();
    _laserTicker = null;
    _cancelQuickShapeTimer();
    _cancelHandLongPress();
    _feedbackTimer?.cancel();
    _feedbackBadge.dispose();
    _drawingNotifier.dispose();
    _liveInk.dispose();
    _staticPicture?.dispose();
    _clearStaticBacking(immediate: true);
    _flushRetiredBackingImages();
    controller.removeListener(_onControllerChanged);
    controller.brushState.removeListener(_onBrushStateChanged);
    _clearPendingSearchReveal();
    final disposedController = controller;
    if (!disposedController.isDisposed) {
      scheduleMicrotask(() {
        if (!disposedController.isDisposed) disposedController.clearTextSelection();
      });
    }
    super.dispose();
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

  List<ReaderSearchHighlight> _searchHighlightsFor(PageModel page) {
    final result = controller.bookSearchResult;
    final sourceIndex = controller.currentSourceIndex;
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

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => _buildCanvas(context),
    );
  }

  Widget _buildCanvas(BuildContext context) {
    final page = controller.page;
    if (page == null) return const SizedBox.expand();
    if (_fittedPageId != null && _fittedPageId != page.id) {
      _resetViewForNewPage(keepZoom: controller.readerMode);
    }
    if (controller.tool != EditorTool.textSelect && _textSelecting) {
      _resetTextSelectionGesture();
      _toolPointer = null;
      _toolKind = null;
    }
    if (controller.tool != EditorTool.shape && _shaping) {
      _clearShapeGesture();
      _toolPointer = null;
      _toolKind = null;
    }
    if (controller.tool != EditorTool.laser &&
        (_laserDrawing || _laserTrail.isNotEmpty)) {
      _clearLaserTrail();
      _toolPointer = null;
      _toolKind = null;
    }
    if (_shaping && !identical(_shapePage, controller.page)) {
      _clearShapeGesture();
      _toolPointer = null;
      _toolKind = null;
    }
    final document = controller.meta;
    final pageSize = page.expandedSize;
    final pageMargins = page.margins;
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = Size(constraints.maxWidth, constraints.maxHeight);
        final previousViewport = _viewportSize;
        final previousPageSize = _pageSize;
        final previousMargins = _pageMargins;
        final previousOffset = _offset;
        final previousLastScale = _lastScale;
        final hadValidViewport = !previousViewport.isEmpty;
        final viewportChanged = previousViewport != viewport;
        final pageSizeChanged =
            previousPageSize != pageSize || previousMargins != pageMargins;
        _viewportSize = viewport;
        _pageSize = pageSize;
        _pageMargins = pageMargins;
        if (_isInfinite) {
          _fitScale = 1.0;
          if (_needsFit || _fittedPageId != page.id) {
            _zoom = 1.0;
            _lastScale = 1.0;
            if (hasInfiniteContent(
              page,
              hiddenIds: controller.hiddenMindmapElementIds,
            )) {
              _fitInfiniteContent(viewport, page);
            } else {
              _offset = _clampInfiniteOffset(kInfiniteOriginScreen, 1);
            }
            _needsFit = false;
            _fittedPageId = page.id;
          } else if (hadValidViewport && viewportChanged && previousLastScale > 0) {
            final centerWorld =
                (previousViewport.center(Offset.zero) - previousOffset) / previousLastScale;
            final nextScale = _zoom.clamp(kInfiniteMinZoom, kInfiniteMaxZoom).toDouble();
            _offset = viewport.center(Offset.zero) - centerWorld * nextScale;
            if (_isPresenting) {
              final pres = widget.presentation!;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && widget.presentation == pres) {
                  focusWorldRect(pres.currentCameraTarget);
                }
              });
            }
          }
          _lastScale = _zoom.clamp(kInfiniteMinZoom, kInfiniteMaxZoom).toDouble();
          _zoom = _lastScale;
          _offset = _clampInfiniteOffset(_offset, _lastScale);
        } else {
          _fitScale = pagedFitScale(viewport, pageSize);
          if (_needsFit || _fittedPageId != page.id) {
            if (controller.readerMode && _zoom > 1.01) {
              _zoom = _zoom.clamp(kPagedMinZoom, kPagedMaxZoom).toDouble();
              final nextScale = _fitScale * _zoom;
              _offset = _clampPagedOffset(
                _centeredPageOrigin(viewport, pageSize, nextScale),
                viewport,
                pageSize,
                nextScale,
              );
            } else {
              _zoom = 1.0;
              _offset = _centeredPageOrigin(viewport, pageSize, _fitScale);
            }
            _needsFit = false;
            _fittedPageId = page.id;
          } else if (hadValidViewport &&
              (viewportChanged || pageSizeChanged) &&
              previousLastScale > 0) {
            if (_zoom <= 1.01) {
              _zoom = 1.0;
              _offset = _centeredPageOrigin(viewport, pageSize, _fitScale);
            } else {
              final nextScale = _fitScale * _zoom;
              final centerPage =
                  (previousViewport.center(Offset.zero) - previousOffset) / previousLastScale;
              final nextOffset = viewport.center(Offset.zero) - centerPage * nextScale;
              _offset = _clampPagedOffset(nextOffset, viewport, pageSize, nextScale);
            }
          }
          _lastScale = _fitScale * _zoom;
        }
        _scheduleZoomPublish();

        if (!_isInfinite &&
            document.isBook &&
            !page.isNotePage &&
            _lastScale > 0 &&
            !viewport.isEmpty) {
          final dpr = MediaQuery.devicePixelRatioOf(context);
          final effectiveScale = _lastScale * dpr;
          final topLeft = _toPage(Offset.zero);
          final bottomRight = _toPage(Offset(viewport.width, viewport.height));
          controller.requestZoomTile(
            page,
            Rect.fromLTRB(topLeft.dx, topLeft.dy, bottomRight.dx, bottomRight.dy),
            effectiveScale,
          );
        }
        final images = _resolveImages(page);
        final raster = controller.currentRaster;
        final rasterTile = controller.currentZoomTile;
        final picture = _pictureFor(
          document.kind,
          document.paper,
          document.brushes,
          page,
          images,
          raster,
          rasterTile,
        );
        if (!_isInfinite &&
            _zoom <= 1.35 &&
            _staticKey != null &&
            !_zoomAnimController.isAnimating &&
            !_panning &&
            !_viewGesture) {
          final hasComplexStaticContent =
              page.background != PageBackground.blank ||
              (page.body?.markdown.trim().isNotEmpty ?? false) ||
              page.layers.any((l) => l.visible && l.elements.isNotEmpty) ||
              raster != null;
          if (hasComplexStaticContent) {
            _maybeBakeStaticBacking(
              picture,
              _staticKey!,
              page,
              _lastScale,
              MediaQuery.devicePixelRatioOf(context),
            );
          }
        }

        final cursor = _isPresenting
            ? SystemMouseCursors.grab
            : switch (controller.tool) {
                EditorTool.hand => SystemMouseCursors.grab,
                EditorTool.select => SystemMouseCursors.basic,
                EditorTool.textSelect => SystemMouseCursors.text,
                EditorTool.pen ||
                EditorTool.highlighter ||
                EditorTool.eraser ||
                EditorTool.shape ||
                EditorTool.laser => SystemMouseCursors.precise,
              };
        final searchHighlights = _searchHighlightsFor(page);
        final halo = controller.regionFocusHalo;
        final Rect? regionFocusRect =
            (!_isInfinite && halo != null && halo.pageIndex == controller.pageIndex)
                ? Rect.fromLTRB(
                    halo.normalizedRect.left * page.width,
                    halo.normalizedRect.top * page.height,
                    halo.normalizedRect.right * page.width,
                    halo.normalizedRect.bottom * page.height,
                  )
                : null;
        final textSelectionQuads = controller.selectedTextQuads;
        final textSelectionStart = controller.selectionStart;
        final textSelectionEnd = controller.selectionEnd;
        final bookLinks = controller.currentBookLinks;
        _syncLiveInkFields();
        final isDarkSurface =
            (controller.meta.isBook && !page.isNotePage)
                ? controller.readingTheme.isDark
                : controller.paperTone.isDark;
        ui.Image? usableBacking;
        List<StrokeElement> backingDeltaStrokes = const [];
        if (!_isInfinite &&
            _zoom <= 1.35 &&
            _staticBackingImage != null &&
            _staticKey != null) {
          if (_staticBackingImageKey == _staticKey) {
            usableBacking = _staticBackingImage;
          } else {
            final delta = _appendedTopStrokes(
              prevKey: _staticBackingImageKey,
              nextKey: _staticKey!,
              prevScale: _staticBackingScale,
              nextScale: _staticBackingScale,
            );
            if (delta != null) {
              usableBacking = _staticBackingImage;
              backingDeltaStrokes = delta;
            }
          }
        }
        final activeDeltaStrokes = _isInfinite
            ? _infiniteDeltaStrokes
            : backingDeltaStrokes;
        final revealedTapeSnapshot = activeDeltaStrokes.isEmpty
            ? const <String>{}
            : Set<String>.of(controller.revealedTapeIds);
        if (_isInfinite) _syncCachedPageMetrics(page);
        final infiniteBounds = _cachedEffectiveInfiniteBounds;
        return SizedBox(
          width: viewport.width,
          height: viewport.height,
          child: ClipRect(
            child: Stack(
              children: [
                Positioned.fill(
                  child: AnimatedBuilder(
                    animation: _pageTurnAnimController,
                    builder: (context, child) {
                      final t = MeowoMotion.standard.transform(
                        _pageTurnAnimController.value,
                      );
                      final dx = _pageTurnAnimController.isCompleted
                          ? 0.0
                          : (1.0 - t) * 28.0 * _pageTurnDirection;
                      return Transform.translate(
                        offset: Offset(dx, 0),
                        child: child,
                      );
                    },
                    child: MouseRegion(
                    cursor: cursor,
                    onExit: (_) {
                      if (_hoverCursor != null) {
                        _hoverCursor = null;
                        _notifyLiveInk();
                      }
                    },
                    child: Semantics(
                      container: true,
                      label: context.l10n.canvasLabel,
                      child: Listener(
                        behavior: HitTestBehavior.opaque,
                        onPointerHover: _onPointerHover,
                        onPointerSignal: _onPointerSignal,
                        onPointerPanZoomStart: _onPointerPanZoomStart,
                        onPointerPanZoomUpdate: _onPointerPanZoomUpdate,
                        onPointerDown: _onDown,
                        onPointerMove: _onMove,
                        onPointerUp: _onUp,
                        onPointerCancel: (event) => _cancelPointer(event.pointer),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            RepaintBoundary(
                              child: CustomPaint(
                                size: viewport,
                                painter: _CanvasStaticPainter(
                                  page: page,
                                  isInfinite: _isInfinite,
                                  offset: _offset,
                                  scale: _lastScale,
                                  staticPicture: picture,
                                  paperTone: controller.paperTone,
                                  staticBackingImage: usableBacking,
                                  staticBackingDeltaStrokes: activeDeltaStrokes,
                                  brushes: document.brushes,
                                  darkSurface: isDarkSurface,
                                  revealedTapeIds: revealedTapeSnapshot,
                                  originMinX: infiniteBounds.left,
                                  originMinY: infiniteBounds.top,
                                ),
                              ),
                            ),
                            RepaintBoundary(
                              child: CustomPaint(
                                key: const ValueKey('meowo-canvas'),
                                size: viewport,
                                painter: _CanvasPainter(
                                  liveInk: _liveInk,
                                  page: page,
                                  isInfinite: _isInfinite,
                                  offset: _offset,
                                  scale: _lastScale,
                                  swipeDx: 0,
                                  selectionBounds: controller.isInlineEditing
                                      ? null
                                      : controller.selectionBounds,
                                  accentColor:
                                      Theme.of(context).colorScheme.primary,
                                  showRotateHandle:
                                      !controller.readOnly &&
                                      !controller.isInlineEditing &&
                                      controller.hasSelection,
                                  showTextReflowHandles:
                                      !controller.readOnly &&
                                      !controller.isInlineEditing &&
                                      controller.singleSelectedElement
                                          is TextElement &&
                                      normalizeElementRotation(
                                            (controller.singleSelectedElement!
                                                    as TextElement)
                                                .rotation,
                                          ) <
                                          1e-3,
                                  rotateLiveDegrees: _rotateLiveDegrees,
                                  snapGuides: _snapGuides,
                                  lassoRectangle: controller.lassoRectangle,
                                  brushes: document.brushes,
                                  textSelectionQuads: textSelectionQuads,
                                  textSelectionStart: textSelectionStart,
                                  textSelectionEnd: textSelectionEnd,
                                  searchHighlights: searchHighlights,
                                  regionFocusRect: regionFocusRect,
                                  bookLinks: bookLinks,
                                  showLinkOverlays:
                                      controller.meta.isBook &&
                                      controller.readerMode,
                                  darkSurface: isDarkSurface,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                ),
                if (widget.presentation != null && _isInfinite)
                  Positioned.fill(
                    child: ListenableBuilder(
                      listenable: widget.presentation!,
                      builder: (context, _) => MindmapSpotlightVeilLayer(
                        page: page,
                        presentation: widget.presentation!,
                        canvasOffset: _offset,
                        scale: _lastScale,
                        viewport: viewport,
                        darkSurface: controller.paperTone.isDark,
                      ),
                    ),
                  ),
                if (_interactionPolicy.allowsInkMutation &&
                    !controller.isInlineEditing &&
                    _isInfinite &&
                    controller.pageHasMindmapConnectors &&
                    _lasso.isEmpty &&
                    _toolPointer == null)
                  Positioned.fill(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _drawingNotifier,
                      builder: (context, drawing, _) {
                        if (drawing) return const SizedBox.shrink();
                        return Stack(
                          fit: StackFit.expand,
                          children: _buildMindmapFoldPills(
                            context,
                            page: page,
                            viewport: viewport,
                          ),
                        );
                      },
                    ),
                  ),
                if (_interactionPolicy.allowsInkMutation &&
                    !controller.readOnly &&
                    !controller.isInlineEditing &&
                    controller.hasSelection &&
                    controller.selectionBounds != null &&
                    _lasso.isEmpty &&
                    _toolPointer == null)
                  Positioned.fill(
                    child: ValueListenableBuilder<bool>(
                      valueListenable: _drawingNotifier,
                      builder: (context, drawing, _) {
                        if (drawing) return const SizedBox.shrink();
                        return Stack(
                          fit: StackFit.expand,
                          children: [
                            _buildSelectionFloatingPill(
                              context,
                              bounds: controller.selectionBounds!,
                              viewport: viewport,
                            ),
                          ],
                        );
                      },
                    ),
                  ),
                if (_interactionPolicy.allowsInkMutation &&
                    !controller.readOnly &&
                    controller.inlineEditingElementId != null &&
                    page.elementById(controller.inlineEditingElementId!)
                        is TextElement)
                  InlineCanvasTextOverlay(
                    controller: controller,
                    element:
                        page.elementById(controller.inlineEditingElementId!)!
                            as TextElement,
                    canvasOffset: _offset,
                    scale: _lastScale,
                    viewport: viewport,
                  ),
                if (_interactionPolicy.allowsCanvasOverlays &&
                    (controller.pageHasTapeStrokes ||
                        (_isInfinite && controller.hasFoldedMindmapBranches)) &&
                    !controller.isInlineEditing)
                  Positioned(
                    top: 12,
                    right: 12,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: math.max(120.0, viewport.width - 24.0),
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          if (controller.pageHasTapeStrokes)
                            ActionChip(
                              key: const ValueKey('canvas-tape-toggle-pill'),
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              avatar: Icon(
                                controller.allPageTapeRevealed
                                    ? Icons.visibility_off_outlined
                                    : Icons.visibility_outlined,
                                size: 16,
                              ),
                              label: Text(
                                controller.allPageTapeRevealed
                                    ? context.l10n.tapeCoverAll
                                    : context.l10n.tapeRevealAll,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              onPressed: () {
                                unawaited(HapticFeedback.selectionClick());
                                controller.toggleAllTapeVisibility();
                              },
                            ),
                          if (_isInfinite &&
                              controller.hasFoldedMindmapBranches) ...[
                            if (controller.pageHasTapeStrokes)
                              const SizedBox(height: 6),
                            ActionChip(
                              key: const ValueKey('canvas-mindmap-expand-all'),
                              visualDensity: VisualDensity.compact,
                              materialTapTargetSize:
                                  MaterialTapTargetSize.shrinkWrap,
                              avatar: const Icon(
                                Icons.unfold_more_rounded,
                                size: 16,
                              ),
                              label: Text(
                                context.l10n.mindmapExpandAll,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              onPressed: () {
                                unawaited(HapticFeedback.selectionClick());
                                controller.expandAllMindmapBranches();
                              },
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                if (_interactionPolicy.allowsCanvasOverlays &&
                    _isInfinite &&
                    _minimapVisible &&
                    !controller.isInlineEditing &&
                    hasInfiniteContent(
                      page,
                      hiddenIds: controller.hiddenMindmapElementIds,
                    ))
                  Positioned(
                    right: 12,
                    bottom: widget.minimapBottomInset,
                    child: SpatialMinimap(
                      page: page,
                      hiddenIds: controller.hiddenMindmapElementIds,
                      visibleWorldRect: (_lastScale > 0 && !_viewportSize.isEmpty)
                          ? Rect.fromLTWH(
                              -_offset.dx / _lastScale,
                              -_offset.dy / _lastScale,
                              _viewportSize.width / _lastScale,
                              _viewportSize.height / _lastScale,
                            )
                          : Rect.zero,
                      darkSurface: controller.paperTone.isDark,
                      onJumpToWorldPoint: (pt) => centerOnWorldPoint(pt),
                      onClose: () {
                        setState(() => _minimapVisible = false);
                        widget.onMinimapVisibilityChanged?.call(false);
                      },
                    ),
                  ),
                Positioned(
                  top: 12,
                  left: 0,
                  right: 0,
                  child: IgnorePointer(
                    child: ValueListenableBuilder<String?>(
                      valueListenable: _feedbackBadge,
                      builder: (context, label, _) {
                        final scheme = Theme.of(context).colorScheme;
                        final reduced = MeowoMotion.reduce(context);
                        return AnimatedSwitcher(
                          duration: reduced
                              ? MeowoMotion.exitFast
                              : MeowoMotion.enterFast,
                          reverseDuration: MeowoMotion.exitFast,
                          switchInCurve: MeowoMotion.standard,
                          switchOutCurve: MeowoMotion.exit,
                          transitionBuilder: (child, anim) {
                            if (reduced) {
                              return FadeTransition(opacity: anim, child: child);
                            }
                            return FadeTransition(
                              opacity: anim,
                              child: ScaleTransition(
                                scale: Tween<double>(
                                  begin: 0.94,
                                  end: 1.0,
                                ).animate(anim),
                                child: SlideTransition(
                                  position: Tween<Offset>(
                                    begin: const Offset(0, -0.18),
                                    end: Offset.zero,
                                  ).animate(anim),
                                  child: child,
                                ),
                              ),
                            );
                          },
                          child: label == null
                              ? const SizedBox.shrink()
                              : Center(
                                  key: ValueKey('canvas-feedback-$label'),
                                  child: Container(
                                    key: const ValueKey('canvas-feedback-badge'),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 14,
                                      vertical: 6,
                                    ),
                                    decoration: BoxDecoration(
                                      color: scheme.inverseSurface
                                          .withValues(alpha: 0.90),
                                      borderRadius: BorderRadius.circular(999),
                                    ),
                                    child: Text(
                                      label,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: scheme.onInverseSurface,
                                        fontWeight: FontWeight.w500,
                                      ),
                                    ),
                                  ),
                                ),
                        );
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  int _syncSetVersion(
    Set<String> current,
    Set<String> cached,
    int version,
    void Function(Set<String> next, int nextVersion) commit,
  ) {
    if (identical(current, cached)) return version;
    if (current.length == cached.length &&
        (current.isEmpty || setEquals(current, cached))) {
      return version;
    }
    final nextVersion = version + 1;
    commit(
      current.isEmpty ? const <String>{} : Set<String>.unmodifiable(current),
      nextVersion,
    );
    return nextVersion;
  }

  ui.Picture _pictureFor(
    DocumentKind kind,
    PaperSpec paper,
    BrushSettings brushes,
    PageModel page,
    Map<String, ui.Image> images,
    BookRasterPage? raster,
    BookRasterTile? rasterTile,
  ) {
    final imageTokens = images.isEmpty
        ? const <String>[]
        : (<String>[
            for (final entry in images.entries)
              '${entry.key}:${identityHashCode(entry.value)}',
          ]..sort());
    final hiddenElementId =
        (!controller.readOnly && !controller.readerMode)
            ? controller.inlineEditingElementId
            : null;
    final hiddenMindmapIds = controller.hiddenMindmapElementIds;
    final hiddenMindmapVersion = _syncSetVersion(
      hiddenMindmapIds,
      _lastHiddenMindmapIds,
      _hiddenMindmapVersion,
      (next, ver) {
        _lastHiddenMindmapIds = next;
        _hiddenMindmapVersion = ver;
      },
    );
    final revealedTapeIds = controller.revealedTapeIds;
    final revealedTapeVersion = _syncSetVersion(
      revealedTapeIds,
      _lastRevealedTapeIds,
      _revealedTapeVersion,
      (next, ver) {
        _lastRevealedTapeIds = next;
        _revealedTapeVersion = ver;
      },
    );
    final audioDimmedIds = controller.audioDimmedElementIds;
    final audioDimmedVersion = _syncSetVersion(
      audioDimmedIds,
      _lastAudioDimmedIds,
      _audioDimmedVersion,
      (next, ver) {
        _lastAudioDimmedIds = next;
        _audioDimmedVersion = ver;
      },
    );
    // 120Hz viewport-culled static picture on mega Infinite Boards (>48 items)
    // and zoomed paged/book pages (>1.35× with >48 items): records a generous
    // padded chunk around the visible world so panning stays 120Hz with zero
    // pop-in while skipping offscreen strokes and cards.
    Rect? infiniteCullWorld;
    Rect? pagedCullWorld;
    _syncCachedPageMetrics(page);
    if (_isInfinite && _lastScale > 0 && !_viewportSize.isEmpty) {
      _cachedPagedCullWorld = null;
      _cachedPagedCullPageId = null;
      if (_cachedElementCount > 16) {
        final liveWorld = Rect.fromLTWH(
          -_offset.dx / _lastScale,
          -_offset.dy / _lastScale,
          _viewportSize.width / _lastScale,
          _viewportSize.height / _lastScale,
        );
        final cached = _cachedInfiniteCullWorld;
        if (cached != null &&
            cached.contains(liveWorld.topLeft) &&
            cached.contains(liveWorld.bottomRight) &&
            cached.width <= liveWorld.width * 5.0 &&
            cached.height <= liveWorld.height * 5.0) {
          infiniteCullWorld = cached;
        } else {
          final margin = math.max(liveWorld.width, liveWorld.height) * 0.85;
          infiniteCullWorld = liveWorld.inflate(margin);
          _cachedInfiniteCullWorld = infiniteCullWorld;
        }
      } else {
        _cachedInfiniteCullWorld = null;
      }
    } else if (!_isInfinite &&
        _zoom > 1.35 &&
        _lastScale > 0 &&
        !_viewportSize.isEmpty) {
      _cachedInfiniteCullWorld = null;
      if (_cachedElementCount > 48) {
        final liveWorld = Rect.fromLTWH(
          -_offset.dx / _lastScale,
          -_offset.dy / _lastScale,
          _viewportSize.width / _lastScale,
          _viewportSize.height / _lastScale,
        );
        final cached =
            _cachedPagedCullPageId == page.id ? _cachedPagedCullWorld : null;
        if (cached != null &&
            cached.contains(liveWorld.topLeft) &&
            cached.contains(liveWorld.bottomRight) &&
            cached.width <= liveWorld.width * 4.0 &&
            cached.height <= liveWorld.height * 4.0) {
          pagedCullWorld = cached;
        } else {
          final margin = math.max(liveWorld.width, liveWorld.height) * 0.85;
          pagedCullWorld = liveWorld.inflate(margin);
          _cachedPagedCullWorld = pagedCullWorld;
          _cachedPagedCullPageId = page.id;
        }
      } else {
        _cachedPagedCullWorld = null;
        _cachedPagedCullPageId = null;
      }
    } else {
      _cachedInfiniteCullWorld = null;
      _cachedPagedCullWorld = null;
      _cachedPagedCullPageId = null;
    }
    final infiniteHeaderTitle = _isInfinite
        ? (page.title.trim().isNotEmpty
            ? page.title.trim()
            : context.l10n.infiniteSheetDefaultName(controller.pageIndex + 1))
        : '';
    final key = _StaticSceneKey(
      kind: kind,
      paper: paper,
      brushes: brushes,
      page: page,
      raster: raster,
      rasterTile: rasterTile,
      imageTokens: imageTokens,
      readingTheme: controller.readingTheme,
      paperTone: controller.paperTone,
      hiddenElementId: hiddenElementId,
      hiddenElementsVersion: hiddenMindmapVersion,
      revealedTapeVersion: revealedTapeVersion,
      audioDimmedVersion: audioDimmedVersion,
      infiniteHeaderTitle: infiniteHeaderTitle,
      infiniteCullRect: infiniteCullWorld,
      pagedCullRect: pagedCullWorld,
    );
    if (_staticPicture != null && _staticKey == key) {
      _infiniteDeltaStrokes = const [];
      return _staticPicture!;
    }
    // O(1) incremental handwriting hot path on Infinite Canvas: when only
    // 1..24 strokes were appended to the topmost visible layer and the cull
    // window did not move, keep the recorded base ui.Picture intact and draw
    // only the delta strokes on top instead of re-recording O(N) strokes.
    if (_isInfinite && _staticPicture != null && _staticKey != null) {
      final delta = _appendedTopStrokes(
        prevKey: _staticKey,
        nextKey: key,
        prevScale: 1.0,
        nextScale: 1.0,
      );
      if (delta != null && delta.isNotEmpty && delta.length <= 24) {
        _infiniteDeltaStrokes = delta;
        return _staticPicture!;
      }
    }
    _infiniteDeltaStrokes = const [];
    _retireStaticPicture(_staticPicture);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    // paintPageLayers/paintPagedContent read the document kind, brushes and
    // page. Build a minimal scene document only when recording so meta updates
    // (title/updatedAt) never invalidate this cache.
    final sceneMeta = DocumentMeta(
      id: '',
      title: '',
      kind: kind,
      createdAt: 0,
      updatedAt: 0,
      paper: paper,
      brushes: brushes,
      book: null,
    );
    if (_isInfinite) {
      _paintOneNotePageHeader(
        canvas,
        title: infiniteHeaderTitle,
        createdAtMs: controller.meta.createdAt,
        page: page,
        darkSurface: controller.paperTone.isDark,
      );
      paintPageLayers(
        canvas,
        document: sceneMeta,
        page: page,
        images: images,
        paintStrokes: true,
        visibleWorld: infiniteCullWorld,
        hiddenElementId: hiddenElementId,
        hiddenElementIds: hiddenMindmapIds,
        revealedTapeIds: revealedTapeIds,
        audioDimmedElementIds: audioDimmedIds,
        darkSurface: controller.paperTone.isDark,
      );
    } else {
      paintPagedContent(
        canvas,
        document: sceneMeta,
        page: page,
        images: images,
        raster: raster,
        rasterTile: rasterTile,
        paintBackground: true,
        paintStrokes: true,
        visibleWorld: pagedCullWorld,
        readingTheme: controller.readingTheme,
        paperTone: controller.paperTone,
        hiddenElementId: hiddenElementId,
        hiddenElementIds: hiddenMindmapIds,
        revealedTapeIds: revealedTapeIds,
        audioDimmedElementIds: audioDimmedIds,
      );
    }
    _staticPicture = recorder.endRecording();
    final canIncrement = _appendedTopStrokes(
          prevKey: _staticBackingImageKey,
          nextKey: key,
          prevScale: _staticBackingScale,
          nextScale: _staticBackingScale,
        ) !=
        null;
    _staticKey = key;
    _staticRecordCount++;
    if (!canIncrement) {
      _clearStaticBacking();
    }
    return _staticPicture!;
  }

  List<Widget> _buildMindmapFoldPills(
    BuildContext context, {
    required PageModel page,
    required Size viewport,
  }) {
    final parents = controller.foldableMindmapParents;
    if (parents.isEmpty || _lastScale < 0.14) return const [];
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final folded = controller.foldedMindmapRoots;
    final pills = <Widget>[];
    for (final entry in parents.entries) {
      if (pills.length >= 40) break; // Bound overlay count for 120Hz fluidity.
      final el = page.elementById(entry.key);
      if (el == null) continue;
      final b = connectorElementBounds(el);
      final rightPx = _offset.dx + b.right * _lastScale;
      final centerYPx = _offset.dy + b.center.dy * _lastScale;
      if (rightPx < -24 ||
          rightPx > viewport.width + 24 ||
          centerYPx < -24 ||
          centerYPx > viewport.height + 24) {
        continue;
      }
      final isFolded = folded.contains(entry.key);
      final isSelected = controller.selectedIds.contains(entry.key);
      final count = entry.value;
      // Center the 44dp touch target right on the arrow exit port (`rightPx`)
      // so expanded `-` dots NEVER drift onto the next column's text at low
      // zoom, while still clearing the right text-reflow handle when selected!
      final anchorX = rightPx + (isFolded ? 12.0 : (isSelected ? 14.0 : 2.0));
      pills.add(
        Positioned(
          left: anchorX - 22.0,
          top: centerYPx - 22.0,
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.4,
            child: Semantics(
              button: true,
              label: isFolded
                  ? l10n.mindmapExpandBranch(count)
                  : l10n.mindmapCollapseBranch(count),
              child: GestureDetector(
                key: ValueKey('mindmap-fold-${entry.key}'),
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  unawaited(HapticFeedback.selectionClick());
                  controller.toggleMindmapFold(entry.key);
                },
                child: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 44,
                    minHeight: 44,
                  ),
                  child: Center(
                    child: AnimatedContainer(
                      duration: MeowoMotion.reduce(context)
                          ? Duration.zero
                          : MeowoMotion.exitFast,
                      constraints: BoxConstraints(
                        minWidth: isFolded ? 22 : 16,
                        minHeight: isFolded ? 18 : 16,
                      ),
                      padding: EdgeInsets.symmetric(
                        horizontal: isFolded ? 5 : 3,
                        vertical: isFolded ? 1.5 : 0.5,
                      ),
                      decoration: BoxDecoration(
                        color: isFolded
                            ? scheme.primaryContainer
                            : MeowoSurface.floatingColor(scheme).withValues(
                                alpha: 0.92,
                              ),
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(
                          color: isFolded
                              ? scheme.primary
                              : scheme.outlineVariant.withValues(alpha: 0.85),
                          width: 0.9,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: scheme.shadow.withValues(alpha: 0.12),
                            blurRadius: 2.5,
                            offset: const Offset(0, 1),
                          ),
                        ],
                      ),
                      child: Text(
                        isFolded ? '+$count' : '−',
                        textAlign: TextAlign.center,
                        maxLines: 1,
                        softWrap: false,
                        style: TextStyle(
                          fontSize: isFolded ? 10.5 : 10,
                          height: 1.1,
                          fontWeight: FontWeight.w700,
                          color: isFolded
                              ? scheme.onPrimaryContainer
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
    }
    return pills;
  }

  Widget _buildSelectionFloatingPill(
    BuildContext context, {
    required Rect bounds,
    required Size viewport,
  }) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final leftPx = _offset.dx + bounds.left * _lastScale;
    final rightPx = _offset.dx + bounds.right * _lastScale;
    final topPx = _offset.dy + bounds.top * _lastScale;
    final bottomPx = _offset.dy + bounds.bottom * _lastScale;
    final centerX = (leftPx + rightPx) * 0.5;
    final singleEl = controller.singleSelectedElement;
    final hasTextEdit = singleEl is TextElement;
    final singleCardId =
        (singleEl is TextElement ||
            singleEl is ImageElement ||
            singleEl is AttachmentElement)
        ? singleEl!.id
        : null;
    final showMindmapBranchActions = _isInfinite && singleCardId != null;
    final showSelectBranch =
        showMindmapBranchActions &&
        controller.hasMindmapDescendants(singleCardId);
    final canConnect = controller.selectedConnectableCount >= 2;
    final hasSelectedTextCards = controller.selectedTextElements.isNotEmpty;
    final hasSelectedStrokes = controller.selectionHasStrokes;
    final showOutline =
        hasSelectedTextCards && widget.onCopySelectionOutline != null;
    final actionCount =
        3 + // duplicate + bringToFront + delete
        (hasTextEdit ? 1 : 0) +
        (hasSelectedTextCards ? 1 : 0) + // semantic card tint picker
        (hasSelectedStrokes ? 1 : 0) + // 1-tap stroke color & width
        (showMindmapBranchActions ? 2 : 0) + // +child +sibling
        (showSelectBranch ? 1 : 0) +
        (canConnect ? 2 : 0) + // connect + auto-arrange
        (showOutline ? 1 : 0);
    if (!hasSelectedTextCards && _tintPickerExpanded) {
      _tintPickerExpanded = false;
    }
    if (!hasSelectedStrokes && _strokeStylePickerExpanded) {
      _strokeStylePickerExpanded = false;
    }
    final maxPillWidth = math.max(144.0, viewport.width - 24.0);
    final pillEstWidth = math.min(maxPillWidth, actionCount * 40.0 + 16.0);
    const pillHeight = 40.0;
    final hasExpandedBar =
        (_tintPickerExpanded && hasSelectedTextCards) ||
        (_strokeStylePickerExpanded && hasSelectedStrokes);
    final totalOverlayHeight = hasExpandedBar ? pillHeight + 58.0 : pillHeight;
    final clampedLeft = (centerX - pillEstWidth * 0.5)
        .clamp(12.0, math.max(12.0, viewport.width - pillEstWidth - 12.0))
        .toDouble();
    final preferAbove = topPx - totalOverlayHeight - 28.0;
    final top = preferAbove >= 10.0
        ? preferAbove
        : (bottomPx + 14.0)
              .clamp(
                10.0,
                math.max(10.0, viewport.height - totalOverlayHeight - 10.0),
              )
              .toDouble();

    Widget pillAction({
      required Key key,
      required String semanticLabel,
      required IconData icon,
      required VoidCallback onTap,
      Color? color,
    }) {
      return Semantics(
        button: true,
        label: semanticLabel,
        child: InkWell(
          key: key,
          customBorder: const CircleBorder(),
          onTap: onTap,
          child: SizedBox(
            width: 38,
            height: 38,
            child: Icon(
              icon,
              size: 18,
              color: color ?? scheme.onSurface,
            ),
          ),
        ),
      );
    }

    return Positioned(
      left: clampedLeft,
      top: top,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxPillWidth),
            child: Material(
              key: const ValueKey('selection-floating-pill'),
              color: MeowoSurface.cardColor(scheme).withValues(alpha: 0.96),
              elevation: 4,
              shadowColor: scheme.shadow.withValues(alpha: 0.16),
              clipBehavior: Clip.antiAlias,
              shape: StadiumBorder(
                side: BorderSide(
                  color: MeowoSurface.dividerColor(scheme),
                  width: 0.85,
                ),
              ),
              child: SizedBox(
                height: pillHeight,
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(width: 4),
                      if (hasTextEdit)
                        pillAction(
                          key: const ValueKey('selection-pill-edit'),
                          semanticLabel: l10n.textEditorEditTitle,
                          icon: Icons.edit_outlined,
                          onTap: () {
                            unawaited(HapticFeedback.selectionClick());
                            controller.beginInlineEditText(singleEl.id);
                          },
                        ),
                      if (hasSelectedTextCards)
                        pillAction(
                          key: const ValueKey('selection-pill-card-tint'),
                          semanticLabel: l10n.cardTintAction,
                          icon: _tintPickerExpanded
                              ? Icons.palette
                              : Icons.palette_outlined,
                          color: _tintPickerExpanded ? scheme.primary : null,
                          onTap: () {
                            unawaited(HapticFeedback.selectionClick());
                            setState(() {
                              _tintPickerExpanded = !_tintPickerExpanded;
                              if (_tintPickerExpanded) {
                                _strokeStylePickerExpanded = false;
                              }
                            });
                          },
                        ),
                      if (hasSelectedStrokes)
                        pillAction(
                          key: const ValueKey('selection-pill-stroke-style'),
                          semanticLabel: l10n.strokeStyleAction,
                          icon: _strokeStylePickerExpanded
                              ? Icons.brush
                              : Icons.brush_outlined,
                          color: _strokeStylePickerExpanded
                              ? scheme.primary
                              : null,
                          onTap: () {
                            unawaited(HapticFeedback.selectionClick());
                            setState(() {
                              _strokeStylePickerExpanded =
                                  !_strokeStylePickerExpanded;
                              if (_strokeStylePickerExpanded) {
                                _tintPickerExpanded = false;
                              }
                            });
                          },
                        ),
                  if (showMindmapBranchActions) ...[
                    pillAction(
                      key: const ValueKey('selection-pill-add-child'),
                      semanticLabel: l10n.mindmapAddChild,
                      icon: Icons.subdirectory_arrow_right_rounded,
                      color: scheme.primary,
                      onTap: () {
                        unawaited(HapticFeedback.selectionClick());
                        controller.addMindmapChildCard(parentId: singleCardId);
                      },
                    ),
                    pillAction(
                      key: const ValueKey('selection-pill-add-sibling'),
                      semanticLabel: l10n.mindmapAddSibling,
                      icon: Icons.add_box_outlined,
                      onTap: () {
                        unawaited(HapticFeedback.selectionClick());
                        controller.addMindmapSiblingCard(
                          siblingId: singleCardId,
                        );
                      },
                    ),
                  ],
                  if (showSelectBranch)
                    pillAction(
                      key: const ValueKey('selection-pill-select-branch'),
                      semanticLabel: l10n.mindmapSelectBranch,
                      icon: Icons.account_tree_outlined,
                      onTap: () {
                        unawaited(HapticFeedback.selectionClick());
                        final count = controller.selectMindmapBranch(
                          rootId: singleCardId,
                        );
                        if (count > 1) {
                          _showFeedbackBadge(l10n.mindmapBranchSelected(count));
                        }
                      },
                    ),
                  if (canConnect) ...[
                    pillAction(
                      key: const ValueKey('selection-pill-connect'),
                      semanticLabel: l10n.connectSelectedCards,
                      icon: Icons.hub_outlined,
                      color: scheme.primary,
                      onTap: () {
                        unawaited(HapticFeedback.selectionClick());
                        final n = controller.connectSelectedCards(
                          color: const Color(0xFFB4692A),
                        );
                        if (n > 0) {
                          _showFeedbackBadge(l10n.connectedCardsNotice(n));
                        }
                      },
                    ),
                    pillAction(
                      key: const ValueKey('selection-pill-auto-arrange'),
                      semanticLabel: l10n.autoArrangeCards,
                      icon: Icons.auto_awesome_mosaic_outlined,
                      onTap: () {
                        unawaited(HapticFeedback.selectionClick());
                        final n = controller.autoArrangeSelectedCards();
                        if (n > 0) {
                          _showFeedbackBadge(l10n.autoArrangedNotice(n));
                        }
                      },
                    ),
                  ],
                  if (showOutline)
                    pillAction(
                      key: const ValueKey('selection-pill-outline'),
                      semanticLabel: l10n.copySelectionOutline,
                      icon: Icons.summarize_outlined,
                      onTap: () {
                        unawaited(HapticFeedback.selectionClick());
                        widget.onCopySelectionOutline?.call();
                      },
                    ),
                  pillAction(
                    key: const ValueKey('selection-pill-duplicate'),
                    semanticLabel: '${l10n.copy} + ${l10n.paste}',
                    icon: Icons.content_copy_rounded,
                    onTap: () {
                      unawaited(HapticFeedback.selectionClick());
                      controller.duplicateSelection();
                    },
                  ),
                  pillAction(
                    key: const ValueKey('selection-pill-front'),
                    semanticLabel: l10n.bringToFront,
                    icon: Icons.layers_outlined,
                    onTap: () {
                      unawaited(HapticFeedback.selectionClick());
                      controller.bringSelectionToFront();
                    },
                  ),
                  pillAction(
                    key: const ValueKey('selection-pill-delete'),
                    semanticLabel: l10n.delete,
                    icon: Icons.delete_forever_outlined,
                    color: scheme.error,
                    onTap: () {
                      unawaited(HapticFeedback.mediumImpact());
                      controller.deleteSelection();
                    },
                  ),
                  const SizedBox(width: 4),
                ],
              ),
            ),
          ),
        ),
      ),
      if (_tintPickerExpanded && hasSelectedTextCards) ...[
        const SizedBox(height: 6),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxPillWidth),
          child: Material(
            key: const ValueKey('selection-card-tint-bar'),
            color: MeowoSurface.floatingColor(scheme).withValues(alpha: 0.97),
            elevation: 6,
            shadowColor: scheme.shadow.withValues(alpha: 0.22),
            clipBehavior: Clip.antiAlias,
            shape: StadiumBorder(
              side: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.6),
                width: 0.8,
              ),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (final tint in CardTint.values)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: Semantics(
                        button: true,
                        label: switch (tint) {
                          CardTint.none => l10n.cardTintNone,
                          CardTint.paper => l10n.cardTintPaper,
                          CardTint.amber => l10n.cardTintAmber,
                          CardTint.sage => l10n.cardTintSage,
                          CardTint.sky => l10n.cardTintSky,
                          CardTint.lavender => l10n.cardTintLavender,
                          CardTint.rose => l10n.cardTintRose,
                        },
                        child: InkWell(
                          key: ValueKey('card-tint-${tint.name}'),
                          customBorder: const CircleBorder(),
                          onTap: () {
                            unawaited(HapticFeedback.selectionClick());
                            controller.setSelectedCardTint(tint);
                            setState(() => _tintPickerExpanded = false);
                          },
                          child: Container(
                            width: 28,
                            height: 28,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: tint == CardTint.none
                                  ? scheme.surface
                                  : tint.fillColor(
                                      darkSurface: controller.paperTone.isDark,
                                    ),
                              border: Border.all(
                                color: tint == CardTint.none
                                    ? scheme.outline
                                    : tint.borderColor(
                                        darkSurface:
                                            controller.paperTone.isDark,
                                      ),
                                width: 1.8,
                              ),
                            ),
                            child: tint == CardTint.none
                                ? Icon(
                                    Icons.block_rounded,
                                    size: 14,
                                    color: scheme.onSurfaceVariant,
                                  )
                                : null,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ],
      if (_strokeStylePickerExpanded && hasSelectedStrokes) ...[
        const SizedBox(height: 6),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxPillWidth),
          child: Material(
            key: const ValueKey('selection-stroke-style-bar'),
            color: MeowoSurface.floatingColor(scheme).withValues(alpha: 0.97),
            elevation: 6,
            shadowColor: scheme.shadow.withValues(alpha: 0.22),
            clipBehavior: Clip.antiAlias,
            shape: StadiumBorder(
              side: BorderSide(
                color: scheme.outlineVariant.withValues(alpha: 0.6),
                width: 0.8,
              ),
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
              child: Builder(
                builder: (context) {
                  final sample = controller.firstSelectedStroke;
                  final isHl = sample?.highlighter ?? false;
                  final palette = isHl
                      ? AppColors.highlighterPalette
                      : AppColors.penPalette.take(6).toList(growable: false);
                  final widths = isHl
                      ? const [12.0, 18.0, 26.0]
                      : const [1.5, 3.0, 5.5];
                  return Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (var i = 0; i < palette.length; i++)
                        Builder(
                          builder: (context) {
                            final color = palette[i];
                            final colorLabel = localizedColorName(l10n, color);
                            final selected =
                                sample != null &&
                                sample.color.toARGB32() == color.toARGB32();
                            return Tooltip(
                              message: colorLabel,
                              excludeFromSemantics: true,
                              child: Semantics(
                                button: true,
                                selected: selected,
                                label: colorLabel,
                                child: InkWell(
                                  key: ValueKey('stroke-recolor-$i'),
                                  customBorder: const CircleBorder(),
                                  onTap: () {
                                    unawaited(HapticFeedback.selectionClick());
                                    controller.recolorSelectedStrokes(
                                      color,
                                      highlighterOnly: isHl,
                                    );
                                  },
                                  child: SizedBox(
                                    width: 40,
                                    height: 40,
                                    child: Center(
                                      child: Container(
                                        width: 26,
                                        height: 26,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: color,
                                          border: Border.all(
                                            color: selected
                                                ? scheme.primary
                                                : scheme.outline
                                                      .withValues(alpha: 0.4),
                                            width: selected ? 2.2 : 1.0,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 4),
                        child: Container(
                          width: 1,
                          height: 20,
                          color: scheme.outlineVariant,
                        ),
                      ),
                      for (final w in widths)
                        Builder(
                          builder: (context) {
                            final selected =
                                sample != null && (sample.width - w).abs() < 0.35;
                            final label =
                                '${w == w.roundToDouble() ? w.round() : w}pt';
                            return Tooltip(
                              message: label,
                              excludeFromSemantics: true,
                              child: Semantics(
                                button: true,
                                selected: selected,
                                label: label,
                                child: InkWell(
                                  key: ValueKey(
                                    'stroke-width-${w.toStringAsFixed(1)}',
                                  ),
                                  borderRadius: BorderRadius.circular(18),
                                  onTap: () {
                                    unawaited(HapticFeedback.selectionClick());
                                    controller.setSelectedStrokesWidth(
                                      w,
                                      highlighterOnly: isHl,
                                    );
                                  },
                                  child: ConstrainedBox(
                                    constraints: const BoxConstraints(
                                      minWidth: 44,
                                      minHeight: 36,
                                    ),
                                    child: Container(
                                      alignment: Alignment.center,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(18),
                                        color: selected
                                            ? scheme.primaryContainer
                                            : Colors.transparent,
                                      ),
                                      child: Text(
                                        label,
                                        maxLines: 1,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: selected
                                              ? scheme.onPrimaryContainer
                                              : scheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                    ],
                  );
                },
              ),
            ),
          ),
        ),
      ],
    ],
  ),
    );
  }

  // ---------------------------------------------------------------------------
  // View gestures
  // ---------------------------------------------------------------------------

  void _onPointerHover(PointerHoverEvent event) {
    if (!_interactionPolicy.allowsStylusHover ||
        controller.isDisposed ||
        controller.readOnly) {
      if (_hoverCursor != null) {
        _hoverCursor = null;
        _notifyLiveInk();
      }
      return;
    }
    final isStylus = event.kind == PointerDeviceKind.stylus;
    final isInverted = event.kind == PointerDeviceKind.invertedStylus;
    if (!isStylus && !isInverted) {
      if (_hoverCursor != null) {
        _hoverCursor = null;
        _notifyLiveInk();
      }
      return;
    }
    final pt = _toPage(event.localPosition);
    _hoverCursor = pt;
    _hoverEraser = isInverted || controller.stylusTool == EditorTool.eraser;
    _notifyLiveInk();
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final keyboard = HardwareKeyboard.instance;
    final zoomModifier = keyboard.isControlPressed || keyboard.isMetaPressed;
    if (zoomModifier) {
      final delta = event.scrollDelta.dy != 0
          ? event.scrollDelta.dy
          : event.scrollDelta.dx;
      if (delta == 0) return;
      _zoomAt(event.localPosition, math.exp(-delta / 420));
      return;
    }
    final delta = event.scrollDelta;
    if (delta == Offset.zero) return;
    if (_isInfinite || !_atFitZoom) {
      _panBy(-delta);
      return;
    }
    _handleWheelPageTurn(delta);
  }

  void _onPointerPanZoomStart(PointerPanZoomStartEvent event) {
    _trackpadScale = 1.0;
  }

  void _onPointerPanZoomUpdate(PointerPanZoomUpdateEvent event) {
    if (event.scale > 0 && (event.scale - _trackpadScale).abs() > 0.0001) {
      final factor = event.scale / _trackpadScale;
      _trackpadScale = event.scale;
      _zoomAt(event.localPosition, factor);
    }
    if (event.panDelta != Offset.zero) {
      final keyboard = HardwareKeyboard.instance;
      if (_isInfinite ||
          !_atFitZoom ||
          keyboard.isControlPressed ||
          keyboard.isMetaPressed) {
        _panBy(-event.panDelta);
      } else {
        _handleWheelPageTurn(event.panDelta);
      }
    }
  }

  void _handleWheelPageTurn(Offset delta) {
    if (_viewportSize.isEmpty) return;
    final primary = delta.dy.abs() >= delta.dx.abs() ? delta.dy : delta.dx;
    if (primary == 0) return;
    final now = DateTime.now();
    final last = _lastWheelTurn;
    if (last != null &&
        now.difference(last) < const Duration(milliseconds: 280)) {
      return;
    }
    _wheelPageAccumulator += primary;
    if (_wheelPageAccumulator.abs() < 24) return;
    final direction = _wheelPageAccumulator > 0 ? 1 : -1;
    _wheelPageAccumulator = 0;
    _lastWheelTurn = now;
    final canTurn = direction == 1
        ? controller.nextSummary != null
        : controller.previousSummary != null;
    if (canTurn) unawaited(_turnPageFromCanvas(direction));
  }

  Future<void> _turnPageFromCanvas(int direction) async {
    final navigated = await controller.turnPage(direction);
    if (!navigated && controller.saveStatus == SaveStatus.failed) {
      widget.onSaveFailure?.call();
    }
  }

  Offset _pagedClampedOffset(Offset candidate, double zoom) {
    if (_viewportSize.isEmpty || _pageSize.isEmpty) return candidate;
    if (zoom <= 1.0001) {
      return _centeredPageOrigin(_viewportSize, _pageSize, _fitScale);
    }
    final scale = _fitScale * zoom.clamp(kPagedMinZoom, kPagedMaxZoom);
    return _clampPagedOffset(candidate, _viewportSize, _pageSize, scale);
  }

  void _zoomAt(Offset focus, double factor) {
    _stopZoomAnimation();
    final oldScale = _lastScale;
    if (oldScale <= 0) return;
    final pagePoint = (focus - _offset) / oldScale;
    final zoomingOut = factor < 1.0;
    var newZoom = _isInfinite
        ? (_zoom * factor).clamp(kInfiniteMinZoom, kInfiniteMaxZoom).toDouble()
        : (_zoom * factor).clamp(kPagedMinZoom, kPagedMaxZoom).toDouble();
    setState(() {
      if (!_isInfinite && newZoom <= 1.0001) {
        newZoom = 1.0;
        _zoom = 1.0;
        _offset = _pagedClampedOffset(Offset.zero, 1.0);
        _lastScale = _fitScale;
        return;
      }
      _zoom = newZoom;
      final nextScale = _fitScale * _zoom;
      var nextOffset = focus - pagePoint * nextScale;
      if (zoomingOut && !_isInfinite) {
        nextOffset = _pagedOffsetForZoomOut(nextOffset, _zoom);
      }
      if (!_isInfinite) {
        nextOffset = _pagedClampedOffset(nextOffset, _zoom);
        _lastScale = nextScale;
      }
      _offset = nextOffset;
      if (_isInfinite) {
        _lastScale = nextScale;
        _offset = _clampInfiniteOffset(_offset, nextScale);
      }
    });
  }

  Offset _pagedOffsetForZoomOut(Offset focusOffset, double zoom) {
    if (_isInfinite || _viewportSize.isEmpty || _pageSize.isEmpty) return focusOffset;
    final pull = pagedCenterPull(zoom);
    if (pull <= 0) return focusOffset;
    final centered = _centeredPageOrigin(_viewportSize, _pageSize, _fitScale * zoom);
    if (pull >= 1) return centered;
    return Offset.lerp(focusOffset, centered, pull)!;
  }

  void _panBy(Offset delta) {
    _stopZoomAnimation();
    setState(() {
      if (_isInfinite) {
        _offset = _clampInfiniteOffset(_offset + delta, _lastScale);
        return;
      }
      if (_zoom <= 1.0001) {
        _zoom = 1.0;
        _lastScale = _fitScale;
        _offset = _pagedClampedOffset(Offset.zero, 1.0);
        return;
      }
      _offset = _pagedClampedOffset(_offset + delta, _zoom);
    });
  }

  void _startViewGesture() {
    _stopZoomAnimation();
    _cancelActiveGesture();
    final points = _touches.values.take(2).toList();
    if (points.length < 2) return;
    _pinchLastCenter = (points[0] + points[1]) / 2;
    _pinchLastDistance = math.max(1.0, (points[0] - points[1]).distance);
    _viewGesture = true;
    _pinchZoomingOut = null;
    _panning = false;
  }

  void _updateViewGesture() {
    final points = _touches.values.take(2).toList();
    if (points.length < 2) return;
    final center = (points[0] + points[1]) / 2;
    final distance = math.max(1.0, (points[0] - points[1]).distance);
    final prevScale = _lastScale;
    if (prevScale <= 0) {
      _pinchLastCenter = center;
      _pinchLastDistance = distance;
      return;
    }
    final ratio = distance / math.max(1.0, _pinchLastDistance);
    final nextZoom = _isInfinite
        ? (_zoom * ratio).clamp(kInfiniteMinZoom, kInfiniteMaxZoom).toDouble()
        : (_zoom * ratio).clamp(kPagedMinZoom, kPagedMaxZoom).toDouble();
    final zoomDelta = nextZoom - _zoom;
    final intendedZoomOut = zoomDelta < -0.008
        ? true
        : (zoomDelta > 0.008 ? false : (_pinchZoomingOut ?? false));
    if (zoomDelta.abs() > 0.008) {
      _pinchZoomingOut = intendedZoomOut;
    }
    final zoomingOut = intendedZoomOut && zoomDelta < -0.001;
    // Anchor incrementally to the actual visible offset on the previous frame
    // so clamping never builds hidden drift or jumps when pageWidth crosses
    // viewport.width mid-pinch.
    final pagePoint = (_pinchLastCenter - _offset) / prevScale;
    _pinchLastCenter = center;
    _pinchLastDistance = distance;
    setState(() {
      if (!_isInfinite && nextZoom <= 1.0001) {
        _zoom = 1.0;
        _lastScale = _fitScale;
        _offset = _pagedClampedOffset(Offset.zero, 1.0);
        return;
      }
      _zoom = nextZoom;
      final nextScale = _fitScale * _zoom;
      var nextOffset = center - pagePoint * nextScale;
      if (zoomingOut) nextOffset = _pagedOffsetForZoomOut(nextOffset, nextZoom);
      if (!_isInfinite) {
        nextOffset = _pagedClampedOffset(nextOffset, _zoom);
        _lastScale = nextScale;
      }
      _offset = nextOffset;
      if (_isInfinite) {
        _lastScale = nextScale;
        _offset = _clampInfiniteOffset(_offset, nextScale);
      }
    });
  }

  void _resetTextSelectionGesture() {
    _textSelecting = false;
    _textSelectMoved = false;
    _textSelectCreatedSelection = false;
    _textHandleIndex = -1;
    _textSelectStart = null;
  }

  void _resetRulerGesture({bool clearStroke = true}) {
    final hadLive =
        _liveInk.rulerActiveEdge != 0 || _liveInk.rulerStrokeLengthMm != null;
    _rulerPointer = -1;
    _rulerPointerKind = null;
    _rulerGesture = '';
    _rulerDragLast = null;
    if (clearStroke) {
      _rulerStrokeEdgeSign = 0;
      _rulerStrokeOrigin = null;
      _liveInk.rulerActiveEdge = 0;
      _liveInk.rulerStrokeLengthMm = null;
      if (hadLive) _notifyLiveInk();
    }
  }

  bool _tryStartRulerPointer(PointerDownEvent event, Offset point) {
    if (controller.readerMode ||
        controller.readOnly ||
        !controller.brushState.rulerOpen) {
      return false;
    }
    final ruler = controller.brushState.rulerState;
    final knob = ruler.hitTestRotateKnob(point, scale: _lastScale);
    if (knob != 0) {
      _rulerPointer = event.pointer;
      _rulerPointerKind = event.kind;
      _rulerGesture = 'rotate';
      _rulerRotateStartAngle = math.atan2(
        point.dy - ruler.center.dy,
        point.dx - ruler.center.dx,
      );
      _rulerStartAngleRadians = ruler.angleRadians;
      _rulerWasSnapped = true;
      return true;
    }
    final pointerTool = controller.effectiveToolForPointer(event.kind);
    final isDrawingTool =
        pointerTool == EditorTool.pen ||
        pointerTool == EditorTool.highlighter;
    if (ruler.hitTestBody(point, margin: isDrawingTool ? -6.0 : 6.0)) {
      _rulerPointer = event.pointer;
      _rulerPointerKind = event.kind;
      _rulerGesture = 'move';
      _rulerDragLast = point;
      return true;
    }
    return false;
  }

  void _cancelActiveGesture() {
    _cancelQuickShapeTimer();
    _cancelHandLongPress();
    _clearLaserTrail();
    _resetRulerGesture();
    _snappedShapePoints = null;
    _quickShapeMatch = null;
    _quickShapeLastLocal = null;
    _touchStrokeStartTime = null;
    _draggingZoomBox = false;
    _zoomBoxDragLast = null;
    if (_swipePending || _swiping) {
      _endSwipe(cancelled: true);
      _resetHandGesture();
    }
    if (_drawing) {
      _drawing = false;
      _points.clear();
      _pressures.clear();
      _drawingNotifier.value = false;
      _notifyLiveInk();
    }
    if (_shaping) {
      setState(_clearShapeGesture);
    }
    if (_erasing) {
      _erasing = false;
      _invertedEraser = false;
      _eraseLast = null;
      _eraserCursor = null;
      _notifyLiveInk();
      controller.eraseEnd();
    }
    if (_selecting) {
      if (_selectGesture == 'move' ||
          _selectGesture == 'scale' ||
          _selectGesture == 'rotate' ||
          _selectGesture == 'reflow') {
        controller.endSelectionTransform();
      }
      _resetSelectionGesture();
    }
    if (_textSelecting) {
      if (_textSelectCreatedSelection && !controller.isDisposed) {
        controller.clearTextSelection();
      }
      _resetTextSelectionGesture();
    }
    if (_panning) {
      setState(() => _panning = false);
      _panLast = null;
      _middlePan = false;
      _middlePanPointer = -1;
      _middleLast = null;
      _resetHandGesture();
    }
    _toolPointer = null;
    _toolKind = null;
  }

  // ---------------------------------------------------------------------------
  // Pointer handling
  // ---------------------------------------------------------------------------

  void _onDown(PointerDownEvent event) {
    Focus.maybeOf(context)?.requestFocus();
    if (event.kind == PointerDeviceKind.touch) {
      // Do not let a palm/finger contact interrupt an active stylus or mouse
      // gesture on the same canvas (including stylus ruler repositioning).
      if ((_toolPointer != null && _toolKind != PointerDeviceKind.touch) ||
          (_rulerPointer != -1 &&
              _rulerPointerKind != null &&
              _rulerPointerKind != PointerDeviceKind.touch)) {
        return;
      }
      _touches[event.pointer] = event.localPosition;
      if (_touches.length == 1) {
        _touchTapDownTime = DateTime.now();
        _touchTapStarts
          ..clear()
          ..[event.pointer] = event.localPosition;
        _touchTapMaxCount = 1;
        _touchTapMoved = false;
      } else {
        _touchTapStarts[event.pointer] = event.localPosition;
        if (_touches.length > _touchTapMaxCount) {
          _touchTapMaxCount = _touches.length;
        }
      }
      if (_touches.length >= 2) {
        if (!_viewGesture) _startViewGesture();
        return;
      }
    }
    // Palm-before-stylus preemption: if a stylus touches down within 120ms of
    // a stray touch stroke, cancel the stray touch stroke cleanly.
    if ((event.kind == PointerDeviceKind.stylus ||
            event.kind == PointerDeviceKind.invertedStylus) &&
        _drawing &&
        _toolKind == PointerDeviceKind.touch &&
        _touchStrokeStartTime != null &&
        DateTime.now().difference(_touchStrokeStartTime!) <=
            const Duration(milliseconds: 120)) {
      _cancelQuickShapeTimer();
      _drawing = false;
      _drawingNotifier.value = false;
      _points.clear();
      _pressures.clear();
      _snappedShapePoints = null;
      _quickShapeMatch = null;
      _quickShapeLastLocal = null;
      _touchStrokeStartTime = null;
      _toolPointer = null;
      _toolKind = null;
      _touches.clear();
      _resetRulerGesture();
      _notifyLiveInk();
    }
    if (event.kind == PointerDeviceKind.mouse &&
        (event.buttons & kMiddleMouseButton) != 0) {
      _cancelActiveGesture();
      _middlePan = true;
      _middlePanPointer = event.pointer;
      _middleLast = event.localPosition;
      return;
    }
    if (event.kind == PointerDeviceKind.mouse &&
        (event.buttons & kPrimaryButton) == 0) {
      if (_shaping) {
        setState(_clearShapeGesture);
        _toolPointer = null;
        _toolKind = null;
      }
      return;
    }
    // Presentation Mode enforces strict pan/pinch isolation: no ink, erasing,
    // shapes, card moves, checkbox mutations, ruler drags, or double-tap edits.
    if (_isPresenting) {
      _stopZoomAnimation();
      _handPointer = event.pointer;
      _handDownLocal = event.localPosition;
      _handMovedEnough = false;
      _panLast = event.localPosition;
      setState(() => _panning = true);
      return;
    }
    // Inverted stylus end acts as a temporary eraser without changing tool.
    final effectiveTool = controller.effectiveToolForPointer(event.kind);
    if (event.kind == PointerDeviceKind.invertedStylus &&
        effectiveTool != EditorTool.eraser &&
        _interactionPolicy.allowsInkMutation) {
      if (!controller.requestDrawingAllowed()) return;
      final point = _toPage(event.localPosition);
      _toolPointer = event.pointer;
      _toolKind = event.kind;
      _invertedEraser = true;
      _erasing = true;
      _eraseLast = point;
      _eraserCursor = point;
      controller.eraseBegin();
      controller.eraseAt(point);
      _notifyLiveInk();
      return;
    }
    _activePointerTool = effectiveTool;
    if (effectiveTool == EditorTool.hand) {
      final handPagePt = _toPage(event.localPosition);
      if (controller.readerMode &&
          controller.meta.isBook &&
          controller.hasTextSelection) {
        final handle = _hitTextHandle(handPagePt);
        if (handle >= 0) {
          _cancelHandLongPress();
          _handLongPressTriggered = false;
          _toolPointer = event.pointer;
          _toolKind = event.kind;
          _activePointerTool = EditorTool.textSelect;
          _textSelecting = true;
          _textHandleIndex = handle;
          _textSelectCreatedSelection = false;
          _textSelectStart = handPagePt;
          _textSelectMoved = false;
          return;
        }
      }
      if (_tryStartRulerPointer(event, handPagePt)) {
        return;
      }
      // Allow dragging the Zoom Window target box directly on the main canvas.
      if (!_isInfinite &&
          _interactionPolicy.allowsInkMutation &&
          controller.brushState.zoomWindowOpen) {
        if (controller.brushState.zoomWindowBox.inflate(10 / math.max(_lastScale, 0.25)).contains(handPagePt)) {
          _draggingZoomBox = true;
          _zoomBoxDragLast = handPagePt;
          _handPointer = event.pointer;
          return;
        }
      }
      _cancelHandLongPress();
      _handLongPressTriggered = false;
      _handPointer = event.pointer;
      _handDownLocal = event.localPosition;
      _handMovedEnough = false;
      if (controller.readerMode &&
          controller.meta.isBook &&
          controller.currentSourceIndex != null) {
        final downPos = event.localPosition;
        _handLongPressTimer = Timer(
          const Duration(milliseconds: 450),
          () => _onHandLongPress(downPos),
        );
      }
      if (_canSwipePage(event)) {
        _swipePending = true;
        _swiping = false;
        _swipePointer = event.pointer;
        _swipeStart = event.localPosition;
        _swipeDx = 0;
        _swipeSamples
          ..clear()
          ..add((dx: 0, time: event.timeStamp));
        return;
      }
      setState(() => _panning = true);
      _panLast = event.localPosition;
      return;
    }
    final point = _toPage(event.localPosition);
    if (_tryStartRulerPointer(event, point)) {
      return;
    }
    switch (effectiveTool) {
      case EditorTool.select:
        _toolPointer = event.pointer;
        _toolKind = event.kind;
        _pointerSelectDown(point);
      case EditorTool.textSelect:
        _toolPointer = event.pointer;
        _toolKind = event.kind;
        _pointerTextSelectDown(point);
      case EditorTool.eraser:
        if (!controller.requestDrawingAllowed()) return;
        _toolPointer = event.pointer;
        _toolKind = event.kind;
        _invertedEraser = false;
        _erasing = true;
        _eraseLast = point;
        _eraserCursor = point;
        controller.eraseBegin();
        controller.eraseAt(point);
        _notifyLiveInk();
      case EditorTool.pen:
      case EditorTool.highlighter:
        if (!controller.requestDrawingAllowed()) return;
        _toolPointer = event.pointer;
        _toolKind = event.kind;
        _cancelQuickShapeTimer();
        _snappedShapePoints = null;
        _quickShapeMatch = null;
        _quickShapeLastLocal = event.localPosition;
        _touchStrokeStartTime =
            event.kind == PointerDeviceKind.touch ? DateTime.now() : null;
        final isHighlighter = effectiveTool == EditorTool.highlighter;
        final strokeColor = isHighlighter
            ? controller.highlighterColor
            : controller.penColor;
        final strokeWidth = isHighlighter
            ? controller.highlighterWidth
            : controller.penWidth;
        final activeBrush = isHighlighter
            ? BrushKind.ballpoint
            : controller.brushState.penBrush;
        _smoother.smoothing = controller.brushState.inkSmoothing;
        _smoother.reset();
        final isNonStylus =
            event.kind == PointerDeviceKind.touch ||
            event.kind == PointerDeviceKind.mouse;
        var strokeStartPt = point;
        _rulerStrokeEdgeSign = 0;
        _rulerStrokeOrigin = null;
        if (!controller.readerMode && controller.brushState.rulerOpen) {
          final ruler = controller.brushState.rulerState;
          final proj = ruler.projectDrawingPoint(
            point,
            snapMargin: 16.0 / math.max(_lastScale, 0.25),
            penHalfWidth: strokeWidth * 0.5 + 1.0,
          );
          if (proj.snapped) {
            strokeStartPt = proj.projected;
            _rulerStrokeEdgeSign = proj.edgeSign;
            _rulerStrokeOrigin = proj.projected;
            _liveInk.rulerActiveEdge = proj.edgeSign;
            _liveInk.rulerStrokeLengthMm = 0.0;
            unawaited(HapticFeedback.selectionClick());
          }
        }
        final firstSample = _smoother.sample(
          strokeStartPt,
          _pressureOf(event),
          event.timeStamp,
          simulateVelocityPressure:
              !isHighlighter &&
              (activeBrush == BrushKind.fountain ||
                  activeBrush == BrushKind.brush ||
                  activeBrush == BrushKind.pencil),
          forceVelocityPressure: isNonStylus,
        );
        _drawing = true;
        _drawingHighlighter = isHighlighter;
        _drawingBrush = activeBrush;
        _drawingColor = strokeColor;
        _drawingWidth = strokeWidth;
        _points
          ..clear()
          ..add(firstSample.point);
        _pressures
          ..clear()
          ..add(firstSample.pressure);
        _drawingNotifier.value = true;
        _notifyLiveInk();
      case EditorTool.shape:
        if (!controller.requestDrawingAllowed()) return;
        final page = controller.page;
        if (page == null) return;
        _toolPointer = event.pointer;
        _toolKind = event.kind;
        setState(() {
          _shaping = true;
          _shapeStart = point;
          _shapeKind = controller.shapeKind;
          _shapePreview = const [];
          _shapePage = page;
          _shapeMinimumExtent = _shapeMinExtentForScale(_lastScale);
          _drawingColor = controller.penColor;
          _drawingWidth = controller.penWidth;
          _drawingHighlighter = false;
        });
      case EditorTool.laser:
        _toolPointer = event.pointer;
        _toolKind = event.kind;
        _laserDrawing = true;
        _laserStrokeGen++;
        _laserTrail.add((
          point: point,
          timeMs: DateTime.now().millisecondsSinceEpoch,
          strokeId: _laserStrokeGen,
        ));
        _ensureLaserTicker();
        _notifyLiveInk();
      case EditorTool.hand:
        break;
    }
  }

  bool _canSwipePage(PointerDownEvent event) {
    if (_isInfinite || !_atFitZoom) return false;
    if (event.kind == PointerDeviceKind.touch ||
        event.kind == PointerDeviceKind.stylus ||
        event.kind == PointerDeviceKind.invertedStylus) {
      return true;
    }
    return (event.buttons & kPrimaryButton) != 0;
  }

  void _onMove(PointerMoveEvent event) {
    if (_touches.containsKey(event.pointer)) {
      _touches[event.pointer] = event.localPosition;
      final startPos = _touchTapStarts[event.pointer];
      if (startPos != null &&
          (event.localPosition - startPos).distance > 14.0) {
        _touchTapMoved = true;
      }
    }
    if (_middlePan) {
      final last = _middleLast;
      if (last != null) _panBy(event.localPosition - last);
      _middleLast = event.localPosition;
      return;
    }
    if (_viewGesture) {
      if (_touches.containsKey(event.pointer)) {
        _updateViewGesture();
      }
      return;
    }
    if (_invertedEraser) {
      if (!_erasing || event.pointer != _toolPointer) return;
      final point = _toPage(event.localPosition);
      final prev = _eraseLast ?? point;
      if ((point - prev).distance > 1.0 / math.max(_lastScale, 0.01)) {
        _eraseLast = point;
        controller.eraseSegment(prev, point);
      }
      _eraserCursor = point;
      _notifyLiveInk();
      return;
    }
    if (_draggingZoomBox && event.pointer == _handPointer) {
      final pagePt = _toPage(event.localPosition);
      final prev = _zoomBoxDragLast;
      if (prev != null) {
        controller.brushState.moveZoomWindowBy(
          pagePt - prev,
          pageSize: _pageSize,
        );
      }
      _zoomBoxDragLast = pagePt;
      return;
    }
    if (_swipePending || _swiping) {
      if (event.pointer != _swipePointer) return;
      final delta = event.localPosition - _swipeStart;
      if (_swipePending) {
        if (delta.distance < 8) return;
        _cancelHandLongPress();
        _handMovedEnough = true;
        if (delta.dx.abs() >= delta.dy.abs() * 1.15) {
          _swipePending = false;
          _swiping = true;
        } else {
          _swipePending = false;
          _panLast = event.localPosition;
          setState(() => _panning = true);
          return;
        }
      }
      _swipeSamples.add((dx: delta.dx, time: event.timeStamp));
      while (_swipeSamples.length > 2 &&
          event.timeStamp - _swipeSamples.first.time > const Duration(milliseconds: 120)) {
        _swipeSamples.removeAt(0);
      }
      _swipeDx = delta.dx;
      return;
    }
    if (_panning) {
      if (_handPointer != -1 && event.pointer != _handPointer) return;
      final down = _handDownLocal;
      if (!_handMovedEnough) {
        if (down != null && (event.localPosition - down).distance <= 8) {
          return;
        }
        _cancelHandLongPress();
        _handMovedEnough = true;
        _panLast = down ?? _panLast;
      }
      final last = _panLast;
      if (last != null) _panBy(event.localPosition - last);
      _panLast = event.localPosition;
      return;
    }
    final point = _toPage(event.localPosition);
    if (_rulerPointer != -1 && event.pointer == _rulerPointer) {
      final ruler = controller.brushState.rulerState;
      if (_rulerGesture == 'move') {
        final last = _rulerDragLast;
        if (last != null) {
          final next = ruler.copyWith(center: ruler.center + (point - last));
          controller.brushState.setRulerState(next);
        }
        _rulerDragLast = point;
      } else if (_rulerGesture == 'rotate') {
        final currAngle = math.atan2(
          point.dy - ruler.center.dy,
          point.dx - ruler.center.dx,
        );
        final rawAngle =
            _rulerStartAngleRadians + (currAngle - _rulerRotateStartAngle);
        final snap = CanvasRulerState.snapAngle(
          rawAngle,
          strict15Deg: HardwareKeyboard.instance.isShiftPressed,
        );
        if (snap.snapped && !_rulerWasSnapped) {
          unawaited(HapticFeedback.selectionClick());
        }
        _rulerWasSnapped = snap.snapped;
        final next = ruler.copyWith(angleRadians: snap.radians);
        controller.brushState.setRulerState(next);
      }
      return;
    }
    final activeTool = _activePointerTool ?? controller.tool;
    switch (activeTool) {
      case EditorTool.select:
        if (event.pointer != _toolPointer) return;
        _pointerSelectMove(point);
      case EditorTool.textSelect:
        if (event.pointer != _toolPointer) return;
        _pointerTextSelectMove(point, event.localPosition);
      case EditorTool.eraser:
        if (!_erasing || event.pointer != _toolPointer) return;
        final prev = _eraseLast ?? point;
        if ((point - prev).distance > 1.0 / math.max(_lastScale, 0.01)) {
          _eraseLast = point;
          controller.eraseSegment(prev, point);
        }
        _eraserCursor = point;
        _notifyLiveInk();
      case EditorTool.pen:
      case EditorTool.highlighter:
        if (!_drawing || event.pointer != _toolPointer) return;
        if (_quickShapeMatch != null) {
          _snappedShapePoints = refineQuickShape(_quickShapeMatch!, point);
          _notifyLiveInk();
          return;
        }
        final isNonStylus =
            event.kind == PointerDeviceKind.touch ||
            event.kind == PointerDeviceKind.mouse;
        var sampleInput = point;
        if (_rulerStrokeEdgeSign != 0 && controller.brushState.rulerOpen) {
          final ruler = controller.brushState.rulerState;
          final proj = ruler.projectDrawingPoint(
            point,
            lockedEdgeSign: _rulerStrokeEdgeSign,
            penHalfWidth: _drawingWidth * 0.5 + 1.0,
          );
          sampleInput = proj.projected;
          if (_rulerStrokeOrigin != null) {
            _liveInk.rulerStrokeLengthMm =
                (sampleInput - _rulerStrokeOrigin!).distance /
                kPointsPerMillimeter;
          }
        }
        final sample = _smoother.sample(
          sampleInput,
          _pressureOf(event),
          event.timeStamp,
          simulateVelocityPressure:
              !_drawingHighlighter &&
              (_drawingBrush == BrushKind.fountain ||
                  _drawingBrush == BrushKind.brush ||
                  _drawingBrush == BrushKind.pencil),
          forceVelocityPressure: isNonStylus,
        );
        _points.add(sample.point);
        _pressures.add(sample.pressure);
        if (_quickShapeLastLocal == null ||
            (event.localPosition - _quickShapeLastLocal!).distance > 6.0) {
          _quickShapeLastLocal = event.localPosition;
          _scheduleQuickShapeTimer();
        }
        _notifyLiveInk();
      case EditorTool.shape:
        if (!_shaping || event.pointer != _toolPointer) return;
        if (!identical(_shapePage, controller.page)) {
          _clearShapeGesture();
          _toolPointer = null;
          _toolKind = null;
          _notifyLiveInk();
          return;
        }
        final start = _shapeStart;
        if (start == null) return;
        final kind = _shapeKind ?? controller.shapeKind;
        _shapePreview = shapePolyline(
              kind,
              start,
              point,
              minimumExtent: _shapeMinimumExtent,
              constrain: HardwareKeyboard.instance.isShiftPressed,
            ) ??
            const <Offset>[];
        _notifyLiveInk();
      case EditorTool.laser:
        if (!_laserDrawing || event.pointer != _toolPointer) return;
        _laserTrail.add((
          point: point,
          timeMs: DateTime.now().millisecondsSinceEpoch,
          strokeId: _laserStrokeGen,
        ));
        if (_laserTrail.length > 180) {
          _laserTrail.removeRange(0, _laserTrail.length - 180);
        }
        _ensureLaserTicker();
        _notifyLiveInk();
      case EditorTool.hand:
        break;
    }
  }

  void _onUp(PointerUpEvent event) {
    if (_middlePan &&
        (_middlePanPointer == -1 || event.pointer == _middlePanPointer)) {
      _middlePan = false;
      _middlePanPointer = -1;
      _middleLast = null;
      return;
    }
    final wasTouch = _touches.remove(event.pointer) != null;
    if (_viewGesture) {
      if (_touches.length < 2) {
        // Keep any remaining touch tracked so a subsequent second finger can
        // start a fresh pinch instead of being treated as a single-finger tool
        // gesture.
        _viewGesture = false;
      }
      if (wasTouch && _touches.isEmpty) {
        _maybeHandleMultiFingerTap();
      }
      return;
    }
    if (wasTouch && _touches.isEmpty) {
      _maybeHandleMultiFingerTap();
    }
    if (_draggingZoomBox && event.pointer == _handPointer) {
      _draggingZoomBox = false;
      _zoomBoxDragLast = null;
      _handPointer = -1;
      return;
    }
    if (_rulerPointer != -1 && event.pointer == _rulerPointer) {
      _resetRulerGesture(clearStroke: false);
      return;
    }
    if (_invertedEraser && event.pointer == _toolPointer) {
      _toolPointer = null;
      _toolKind = null;
      _invertedEraser = false;
      if (_erasing) {
        _erasing = false;
        _eraseLast = null;
        _eraserCursor = null;
        _notifyLiveInk();
        controller.eraseEnd();
      }
      return;
    }
    if (_swipePending || _swiping) {
      if (event.pointer == _swipePointer) {
        final suppressed = _handLongPressTriggered;
        if (_swipePending) {
          final isHand =
              (_activePointerTool ?? controller.tool) == EditorTool.hand;
          final localPosition = event.localPosition;
          _endSwipe(cancelled: true);
          _resetHandGesture();
          _activePointerTool = null;
          if (isHand && !suppressed) _handleHandTap(localPosition);
        } else {
          _swipePending = false;
          _finishSwipe(_toPageDelta(event.localPosition - _swipeStart), event.timeStamp);
          _resetHandGesture();
          _activePointerTool = null;
        }
      }
      return;
    }
    if (_panning) {
      final suppressed = _handLongPressTriggered;
      final wasTap = !_handMovedEnough &&
          !suppressed &&
          (_handPointer == -1 || event.pointer == _handPointer);
      final localPosition = event.localPosition;
      final isHand =
          (_activePointerTool ?? controller.tool) == EditorTool.hand;
      setState(() => _panning = false);
      _resetHandGesture();
      _activePointerTool = null;
      if (wasTap && !_isPresenting && isHand) {
        _handleHandTap(localPosition);
      }
      return;
    }
    if (_handLongPressTriggered && event.pointer == _handPointer) {
      _resetHandGesture();
      _activePointerTool = null;
      return;
    }
    final point = _toPage(event.localPosition);
    final activeTool = _activePointerTool ?? controller.tool;
    if (event.pointer == _toolPointer) {
      _activePointerTool = null;
    }
    switch (activeTool) {
      case EditorTool.select:
        if (event.pointer != _toolPointer) return;
        _toolPointer = null;
        _toolKind = null;
        _pointerSelectUp(point);
      case EditorTool.textSelect:
        if (event.pointer != _toolPointer) return;
        _toolPointer = null;
        _toolKind = null;
        _pointerTextSelectUp(point);
      case EditorTool.eraser:
        if (event.pointer != _toolPointer) return;
        _toolPointer = null;
        _toolKind = null;
        if (_erasing) {
          _erasing = false;
          _eraseLast = null;
          _eraserCursor = null;
          _notifyLiveInk();
          controller.eraseEnd();
        }
      case EditorTool.pen:
      case EditorTool.highlighter:
        if (event.pointer != _toolPointer) return;
        _toolPointer = null;
        _toolKind = null;
        _cancelQuickShapeTimer();
        _touchStrokeStartTime = null;
        if (!_drawing) return;
        final snapped = _snappedShapePoints;
        final wasRulerSnapped = _rulerStrokeEdgeSign != 0;
        var points = snapped != null
            ? List<Offset>.from(snapped)
            : List<Offset>.from(_points);
        var pressures = snapped != null
            ? List<double>.filled(snapped.length, 1.0)
            : List<double>.from(_pressures);
        final highlighter = _drawingHighlighter;
        final brush = _drawingBrush;
        final strokeWidth = _drawingWidth;
        _snappedShapePoints = null;
        _quickShapeMatch = null;
        _quickShapeLastLocal = null;
        _rulerStrokeEdgeSign = 0;
        _rulerStrokeOrigin = null;
        _liveInk.rulerActiveEdge = 0;
        _liveInk.rulerStrokeLengthMm = null;
        _drawing = false;
        _points.clear();
        _pressures.clear();
        _drawingNotifier.value = false;
        _notifyLiveInk();
        if (points.isNotEmpty) {
          final processed = postProcessCompletedStroke(
            points: points,
            pressures: pressures,
            highlighter: highlighter,
            brush: brush,
            strokeWidth: strokeWidth,
            wasQuickShapeSnapped: snapped != null,
            wasRulerSnapped: wasRulerSnapped,
            scribbleToEraseEnabled: controller.brushState.scribbleToErase,
            smartStraightHighlighterEnabled:
                controller.brushState.smartStraightHighlighter,
            tryScribbleErase: (scribblePts, radius) =>
                controller.scribbleEraseIntersectingStrokes(
                  scribblePts,
                  extraRadius: radius,
                ),
          );
          if (processed.erasedCount > 0) {
            unawaited(HapticFeedback.mediumImpact());
            _showFeedbackBadge(
              context.l10n.scribbleErased(processed.erasedCount),
            );
            break;
          }
          controller.addStroke(
            processed.points,
            processed.pressures,
            highlighter,
            brush: brush,
          );
        }
      case EditorTool.shape:
        if (event.pointer != _toolPointer) return;
        _toolPointer = null;
        _toolKind = null;
        if (!_shaping) return;
        final start = _shapeStart;
        final kind = _shapeKind ?? controller.shapeKind;
        final page = _shapePage;
        final minimumExtent = _shapeMinimumExtent;
        final currentPage = controller.page;
        setState(_clearShapeGesture);
        if (start != null &&
            !controller.isDisposed &&
            currentPage != null &&
            identical(page, currentPage)) {
          controller.addShape(
            kind: kind,
            start: start,
            end: point,
            minimumExtent: minimumExtent,
            constrain: HardwareKeyboard.instance.isShiftPressed,
          );
        }
      case EditorTool.laser:
        if (event.pointer != _toolPointer) return;
        _toolPointer = null;
        _toolKind = null;
        _laserDrawing = false;
      case EditorTool.hand:
        break;
    }
  }

  void _maybeHandleMultiFingerTap() {
    final downAt = _touchTapDownTime;
    final maxCount = _touchTapMaxCount;
    final moved = _touchTapMoved;
    _touchTapDownTime = null;
    _touchTapMaxCount = 0;
    _touchTapMoved = false;
    _touchTapStarts.clear();
    if (moved || downAt == null || maxCount < 2 || maxCount > 3) return;
    if (!controller.brushState.multiFingerGestures ||
        !_interactionPolicy.allowsMultiFingerUndo ||
        controller.isDisposed ||
        controller.readOnly) {
      return;
    }
    if (DateTime.now().difference(downAt) > const Duration(milliseconds: 260)) {
      return;
    }
    if (maxCount == 2 && controller.canUndo) {
      controller.undo();
      unawaited(HapticFeedback.selectionClick());
      _showFeedbackBadge(context.l10n.undo);
    } else if (maxCount == 3 && controller.canRedo) {
      controller.redo();
      unawaited(HapticFeedback.selectionClick());
      _showFeedbackBadge(context.l10n.redo);
    }
  }

  void _handleHandTap(Offset localPosition) {
    if ((_activePointerTool ?? controller.tool) != EditorTool.hand) return;
    if (controller.hasTextSelection) {
      controller.clearTextSelection();
      return;
    }
    final pagePoint = _toPage(localPosition);
    // Ephemeral Study Tape peel/cover works in BOTH Annotate and Reader modes.
    if (controller.pageHasTapeStrokes && controller.tryToggleTapeAt(pagePoint)) {
      unawaited(HapticFeedback.selectionClick());
      return;
    }
    if (controller.meta.isBook && controller.readerMode) {
      final links = controller.currentBookLinks;
      if (links.isNotEmpty) {
        final tolerance = 4 / math.max(_lastScale, 0.01);
        for (final link in links.reversed) {
          if (link.rect.inflate(tolerance).contains(pagePoint)) {
            _activateBookLink(link);
            return;
          }
        }
      }
    }
    if (widget.onOpenWikiLink != null) {
      final wikiTarget = controller.hitTestWikiLinkAt(pagePoint);
      if (wikiTarget != null) {
        unawaited(HapticFeedback.selectionClick());
        widget.onOpenWikiLink!(wikiTarget);
        return;
      }
    }
    if (!controller.readerMode &&
        !controller.readOnly &&
        controller.tryToggleTaskCheckboxAt(pagePoint)) {
      unawaited(HapticFeedback.selectionClick());
      return;
    }
    // Tap-Stroke-to-Seek during active Audio Note playback/review!
    if (widget.onAudioSeekElementTap != null) {
      final page = controller.page;
      if (page != null) {
        final hiddenIds = controller.hiddenMindmapElementIds;
        final hitTol = math.max(10.0, 14.0 / math.max(_lastScale, 0.25));
        for (final layer in page.layers.reversed) {
          if (!layer.visible) continue;
          for (final el in layer.elements.reversed) {
            if (hiddenIds.isNotEmpty && hiddenIds.contains(el.id)) continue;
            if (el is StrokeElement &&
                strokeTouches(el, pagePoint, hitTol + el.width * 0.5)) {
              if (widget.onAudioSeekElementTap!(el.id)) {
                unawaited(HapticFeedback.selectionClick());
                return;
              }
            } else if (el is TextElement &&
                rotatedRectContains(el.bounds, el.rotation, pagePoint)) {
              if (widget.onAudioSeekElementTap!(el.id)) {
                unawaited(HapticFeedback.selectionClick());
                return;
              }
            }
          }
        }
      }
    }
    if (!controller.readerMode) {
      final now = DateTime.now();
      final prevTime = _lastHandTapTime;
      final prevPos = _lastHandTapPos;
      if (prevTime != null &&
          prevPos != null &&
          now.difference(prevTime) <= const Duration(milliseconds: 280) &&
          (localPosition - prevPos).distance <= 24.0) {
        _lastHandTapTime = null;
        _lastHandTapPos = null;
        // Double-tap on a TextElement in Hand mode opens direct inline editing!
        if (!controller.readOnly) {
          final page = controller.page;
          if (page != null) {
            final hiddenIds = controller.hiddenMindmapElementIds;
            for (final layer in page.layers.reversed) {
              if (!layer.visible || layer.locked) continue;
              for (final el in layer.elements.reversed) {
                if (hiddenIds.contains(el.id)) continue;
                if (el is TextElement &&
                    rotatedRectContains(el.bounds, el.rotation, pagePoint, inflate: 4)) {
                  unawaited(HapticFeedback.selectionClick());
                  controller.beginInlineEditText(el.id);
                  return;
                }
              }
            }
          }
        }
        if (_isInfinite && !controller.readOnly) {
          unawaited(HapticFeedback.selectionClick());
          controller.addQuickCanvasCard(pagePoint);
          return;
        }
        unawaited(HapticFeedback.selectionClick());
        if (_atFitZoom) {
          _animateZoomAt(localPosition, 2.2);
        } else {
          animateResetToFit();
        }
        return;
      }
      _lastHandTapTime = now;
      _lastHandTapPos = localPosition;
      return;
    }
    if (_isInfinite) return;
    final width = _viewportSize.width;
    if (width > 0) {
      final edge = (width * 0.18).clamp(64.0, 120.0).toDouble();
      if (_atFitZoom) {
        if (localPosition.dx <= edge) {
          if (controller.previousSummary != null) {
            unawaited(_turnPageFromCanvas(-1));
          }
          return;
        }
        if (localPosition.dx >= width - edge) {
          if (controller.nextSummary != null) {
            unawaited(_turnPageFromCanvas(1));
          }
          return;
        }
      }
    }
    widget.onReaderChromeToggle?.call();
  }

  void _activateBookLink(BookLink link) {
    if (link.external) {
      // External links are never opened automatically; let the UI show a safe
      // dialog with the URL and a copy action.
      widget.onExternalLinkTap?.call(link);
      return;
    }
    if (link.pageIndex == null) return;
    unawaited(_followInternalBookLink(link));
  }

  Future<void> _followInternalBookLink(BookLink link) async {
    final navigated = await controller.goToBookLink(link);
    if (!navigated && controller.saveStatus == SaveStatus.failed) {
      widget.onSaveFailure?.call();
    }
  }

  Offset _toPageDelta(Offset delta) => delta / _lastScale;

  void _finishSwipe(Offset pageDelta, Duration timeStamp) {
    final dx = _swipeDx;
    final cutoff = timeStamp - const Duration(milliseconds: 120);
    _swipeSamples.removeWhere((sample) => sample.time < cutoff);
    final velocity = _swipeVelocity();
    setState(() {
      _swiping = false;
      _swipePointer = -1;
      _swipeDx = 0;
    });
    final threshold = math.max(72.0, _viewportSize.width * 0.25);
    final isFling = velocity.abs() >= 700 && dx.abs() >= 40;
    final direction = dx < 0 ? 1 : -1;
    final flingMatches = (direction == 1 && velocity < 0) || (direction == -1 && velocity > 0);
    final targetAvailable = direction == 1
        ? controller.nextSummary != null
        : controller.previousSummary != null;
    if ((dx.abs() >= threshold || (isFling && flingMatches)) && targetAvailable) {
      unawaited(_turnPageFromCanvas(direction));
    }
    _swipeSamples.clear();
  }

  void _endSwipe({required bool cancelled}) {
    _swipePending = false;
    _swiping = false;
    _swipePointer = -1;
    _swipeSamples.clear();
    if (_swipeDx != 0) setState(() => _swipeDx = 0);
  }

  double _swipeVelocity() {
    if (_swipeSamples.length < 2) return 0;
    final first = _swipeSamples.first;
    final last = _swipeSamples.last;
    final micros = (last.time - first.time).inMicroseconds;
    if (micros < 1000) return 0;
    return (last.dx - first.dx) * 1000000 / micros;
  }

  void _cancelPointer(int pointer) {
    _touches.remove(pointer);
    if (_middlePan &&
        (_middlePanPointer == -1 || pointer == _middlePanPointer)) {
      _middlePan = false;
      _middlePanPointer = -1;
      _middleLast = null;
      return;
    }
    if ((_swipePending || _swiping) && pointer == _swipePointer) {
      _endSwipe(cancelled: true);
      _resetHandGesture();
      return;
    }
    if (_viewGesture) {
      if (_touches.length < 2) {
        _viewGesture = false;
      }
      return;
    }
    if (_rulerPointer != -1 && pointer == _rulerPointer) {
      _resetRulerGesture(clearStroke: false);
      return;
    }
    if (_panning && (_handPointer == -1 || pointer == _handPointer)) {
      setState(() => _panning = false);
      _resetHandGesture();
      return;
    }
    if (_toolPointer != null && pointer != _toolPointer) return;
    _toolPointer = null;
    _toolKind = null;
    _cancelQuickShapeTimer();
    _resetRulerGesture();
    _snappedShapePoints = null;
    _quickShapeMatch = null;
    _quickShapeLastLocal = null;
    _clearLaserTrail();
    _touchStrokeStartTime = null;
    if (_erasing) {
      _erasing = false;
      _invertedEraser = false;
      _eraseLast = null;
      _eraserCursor = null;
      _notifyLiveInk();
      controller.eraseEnd();
    }
    if (_drawing) {
      _drawing = false;
      _points.clear();
      _pressures.clear();
      _drawingNotifier.value = false;
      _notifyLiveInk();
    }
    if (_shaping) {
      setState(_clearShapeGesture);
    }
    if (_selecting) {
      if (_selectGesture == 'move' ||
          _selectGesture == 'scale' ||
          _selectGesture == 'rotate' ||
          _selectGesture == 'reflow') {
        controller.endSelectionTransform();
      }
      _resetSelectionGesture();
    }
    if (_textSelecting) {
      if (_textSelectCreatedSelection && !controller.isDisposed) {
        controller.clearTextSelection();
      }
      _resetTextSelectionGesture();
    }
  }

  double _pressureOf(PointerEvent event) {
    final pressure = event.pressure;
    if (pressure.isNaN || pressure <= 0) return 1.0;
    return pressure.clamp(0.05, 1.0).toDouble();
  }

  // ---------------------------------------------------------------------------
  // Text selection gestures
  // ---------------------------------------------------------------------------

  int _hitTextHandle(Offset pagePoint) {
    final start = controller.selectionStart;
    final end = controller.selectionEnd;
    if (start == null || end == null) return -1;
    final threshold = 28 / math.max(_lastScale, 0.01);
    if ((pagePoint - end).distance <= threshold) return 1;
    if ((pagePoint - start).distance <= threshold) return 0;
    return -1;
  }

  void _pointerTextSelectDown(Offset point) {
    final handle = _hitTextHandle(point);
    _textSelectStart = point;
    _textSelectMoved = false;
    if (handle >= 0) {
      _textSelecting = true;
      _textHandleIndex = handle;
      _textSelectCreatedSelection = false;
      return;
    }
    _textHandleIndex = -1;
    final began = controller.beginTextSelection(point);
    _textSelecting = began;
    _textSelectCreatedSelection = began;
  }

  void _pointerTextSelectMove(Offset point, Offset localPosition) {
    if (!_textSelecting) return;
    if (_textHandleIndex == 0 || _textHandleIndex == 1) {
      controller.setSelectionHandle(start: _textHandleIndex == 0, pagePoint: point);
      _textSelectMoved = true;
      return;
    }
    final start = _textSelectStart;
    if (start != null && (point - start).distance > 2 / math.max(_lastScale, 0.01)) {
      _textSelectMoved = true;
    }
    if (_textSelectMoved) controller.extendTextSelection(point);
  }

  void _pointerTextSelectUp(Offset point) {
    if (!_textSelecting) {
      _resetTextSelectionGesture();
      return;
    }
    if (_textHandleIndex == 0 || _textHandleIndex == 1) {
      controller.setSelectionHandle(start: _textHandleIndex == 0, pagePoint: point);
    } else if (!_textSelectMoved) {
      controller.selectWordAt(point);
    } else {
      controller.extendTextSelection(point);
    }
    _resetTextSelectionGesture();
  }

  // ---------------------------------------------------------------------------
  // Selection gestures
  // ---------------------------------------------------------------------------

  bool _hitRotateHandle(Offset point, Rect bounds) {
    if (!controller.hasSelection || controller.isInlineEditing) return false;
    final center = Offset(bounds.center.dx, bounds.top - 24 / math.max(_lastScale, 0.01));
    final threshold = 16 / math.max(_lastScale, 0.01);
    return (point - center).distance <= threshold;
  }

  int _hitTextReflowHandle(Offset point, Rect bounds) {
    final single = controller.singleSelectedElement;
    if (single is! TextElement ||
        controller.isInlineEditing ||
        normalizeElementRotation(single.rotation) >= 1e-3) {
      return -1;
    }
    final threshold = 14 / math.max(_lastScale, 0.01);
    if ((point - bounds.centerLeft).distance <= threshold) return 0;
    if ((point - bounds.centerRight).distance <= threshold) return 1;
    return -1;
  }

  bool _beginSelectionTransform(Offset point) {
    final bounds = controller.selectionBounds;
    if (bounds == null || controller.readOnly) return false;
    if (_hitRotateHandle(point, bounds)) {
      controller.beginSelectionTransform();
      final pivot = bounds.center;
      setState(() {
        _selecting = true;
        _selectGesture = 'rotate';
        _rotatePivot = pivot;
        _rotateStartAngle = math.atan2(point.dy - pivot.dy, point.dx - pivot.dx);
        _rotateLiveDegrees = 0;
        _wasRotateSnapped = true;
        _liveInk.rotateLiveDegrees = 0;
      });
      _liveInk.bump();
      return true;
    }
    final reflowHandle = _hitTextReflowHandle(point, bounds);
    if (reflowHandle >= 0) {
      controller.beginSelectionTransform();
      setState(() {
        _selecting = true;
        _selectGesture = 'reflow';
        _textReflowHandle = reflowHandle;
        _textReflowStartBounds = bounds;
      });
      return true;
    }
    final handle = _hitHandle(point, bounds);
    if (handle >= 0) {
      controller.beginSelectionTransform();
      setState(() {
        _selecting = true;
        _selectGesture = 'scale';
        _scaleHandle = handle;
        _scaleStartBounds = bounds;
      });
      return true;
    }
    final tolerance = 8 / _lastScale;
    if (bounds.inflate(tolerance).contains(point)) {
      controller.beginSelectionTransform();
      final siblings = <Rect>[];
      final page = controller.page;
      if (page != null) {
        final selected = controller.selectedIds;
        final hiddenIds = controller.hiddenMindmapElementIds;
        for (final layer in page.layers) {
          if (!layer.visible) continue;
          for (final el in layer.elements) {
            if (!selected.contains(el.id) && !hiddenIds.contains(el.id)) {
              final b = el.visualBounds;
              if (!b.isEmpty && b.isFinite) siblings.add(b);
            }
          }
        }
      }
      setState(() {
        _selecting = true;
        _selectGesture = 'move';
        _selectStart = point;
        _moveStartBounds = bounds;
        _moveSiblingBounds = siblings;
        _snapGuides = const [];
        _wasSnappedX = false;
        _wasSnappedY = false;
      });
      return true;
    }
    return false;
  }

  void _pointerSelectDown(Offset point) {
    final additive = _isAdditiveSelectionPressed();
    _selectAdditive = additive;
    if (!additive) {
      if (_beginSelectionTransform(point)) return;
      final hit = controller.selectAt(point);
      if (hit && !controller.readOnly && _beginSelectionTransform(point)) return;
      setState(() {
        _selecting = true;
        _selectGesture = hit ? 'move-noop' : 'lasso';
        _selectStart = point;
        _lasso
          ..clear()
          ..add(point);
      });
      return;
    }
    // Additive gestures never start a move or handle scale; they toggle on a
    // click and union with a lasso on a drag.
    setState(() {
      _selecting = true;
      _selectGesture = 'lasso';
      _selectStart = point;
      _lasso
        ..clear()
        ..add(point);
    });
  }

  void _pointerSelectMove(Offset point) {
    if (!_selecting) return;
    if (_selectGesture == 'move') {
      final start = _selectStart;
      if (start == null) return;
      final rawDelta = point - start;
      final startBounds = _moveStartBounds;
      if (startBounds != null) {
        final page = controller.page;
        final snap = computeTranslationSnap(
          startBounds: startBounds,
          rawDelta: rawDelta,
          pageSize: (!_isInfinite && page != null)
              ? Size(page.width, page.height)
              : null,
          siblingBounds: _moveSiblingBounds,
          threshold: 6.0 / math.max(_lastScale, 0.25),
          axisLock: HardwareKeyboard.instance.isShiftPressed,
        );
        if ((snap.snappedX && !_wasSnappedX) ||
            (snap.snappedY && !_wasSnappedY)) {
          unawaited(HapticFeedback.selectionClick());
        }
        _wasSnappedX = snap.snappedX;
        _wasSnappedY = snap.snappedY;
        _snapGuides = snap.guides;
        _liveInk.snapGuides = snap.guides;
        _liveInk.bump();
        controller.updateSelectionTranslation(snap.delta);
      } else {
        controller.updateSelectionTranslation(rawDelta);
      }
      return;
    }
    if (_selectGesture == 'scale') {
      final startBounds = _scaleStartBounds;
      if (startBounds == null) return;
      controller.updateSelectionScale(_resizedBounds(startBounds, _scaleHandle, point));
      return;
    }
    if (_selectGesture == 'reflow') {
      final startBounds = _textReflowStartBounds;
      if (startBounds == null) return;
      const minW = 60.0;
      var left = startBounds.left;
      var right = startBounds.right;
      if (_textReflowHandle == 0) {
        left = math.min(point.dx, right - minW);
      } else {
        right = math.max(point.dx, left + minW);
      }
      controller.updateSelectionTextReflow(left, right);
      return;
    }
    if (_selectGesture == 'rotate') {
      final pivot = _rotatePivot;
      if (pivot == null) return;
      final rawDelta =
          math.atan2(point.dy - pivot.dy, point.dx - pivot.dx) -
          _rotateStartAngle;
      final snap = computeRotationSnap(
        rawDelta,
        strict15Deg: HardwareKeyboard.instance.isShiftPressed,
      );
      if (snap.snapped && !_wasRotateSnapped) {
        unawaited(HapticFeedback.selectionClick());
      }
      _wasRotateSnapped = snap.snapped;
      _rotateLiveDegrees = normalizeElementRotation(snap.displayDegrees);
      _liveInk.rotateLiveDegrees = _rotateLiveDegrees;
      _liveInk.bump();
      controller.updateSelectionRotation(snap.radians);
      return;
    }
    if (_selectGesture == 'lasso') {
      if (_lasso.isEmpty || (point - _lasso.last).distance > 1.5 / _lastScale) {
        _lasso.add(point);
        _notifyLiveInk();
      }
    }
  }

  void _pointerSelectUp(Offset point) {
    if (!_selecting) return;
    if (_selectGesture == 'move' ||
        _selectGesture == 'scale' ||
        _selectGesture == 'rotate' ||
        _selectGesture == 'reflow') {
      final wasTapMove =
          _selectGesture == 'move' &&
          _selectStart != null &&
          (point - _selectStart!).distance <= 6 / math.max(_lastScale, 0.25);
      controller.endSelectionTransform();
      _resetSelectionGesture();
      if (wasTapMove && !controller.readOnly && !controller.readerMode) {
        final single = controller.singleSelectedElement;
        if (single is TextElement) {
          final now = DateTime.now();
          if (_lastSelectTapId == single.id &&
              _lastSelectTapTime != null &&
              _lastSelectTapPos != null &&
              now.difference(_lastSelectTapTime!) <=
                  const Duration(milliseconds: 340) &&
              (point - _lastSelectTapPos!).distance <=
                  20 / math.max(_lastScale, 0.25)) {
            _lastSelectTapId = null;
            _lastSelectTapTime = null;
            _lastSelectTapPos = null;
            controller.beginInlineEditText(single.id);
          } else {
            _lastSelectTapId = single.id;
            _lastSelectTapTime = now;
            _lastSelectTapPos = point;
          }
        }
      }
      return;
    }
    if (_selectGesture == 'lasso') {
      if (_lasso.isEmpty || (point - _lasso.last).distance > 1.5 / _lastScale) {
        _lasso.add(point);
      }
      final start = _selectStart;
      final moved = start != null && (point - start).distance > 4 / _lastScale;
      if (start != null && moved && _lasso.length >= 2) {
        final polygon = controller.lassoRectangle
            ? [
                Rect.fromPoints(start, point).topLeft,
                Rect.fromPoints(start, point).topRight,
                Rect.fromPoints(start, point).bottomRight,
                Rect.fromPoints(start, point).bottomLeft,
              ]
            : List<Offset>.from(_lasso);
        if (polygon.length >= 3) {
          if (_selectAdditive) {
            controller.selectByPolygon(polygon, controller.lassoRectangle, additive: true);
          } else {
            controller.selectByPolygon(polygon, controller.lassoRectangle);
          }
        }
      } else if (_selectAdditive) {
        controller.selectAt(start ?? point, additive: true);
      } else {
        final hit = controller.selectAt(point);
        if (!hit &&
            _isInfinite &&
            !controller.readOnly &&
            !controller.readerMode) {
          final now = DateTime.now();
          if (_lastEmptyCanvasTapTime != null &&
              _lastEmptyCanvasTapPos != null &&
              now.difference(_lastEmptyCanvasTapTime!) <=
                  const Duration(milliseconds: 360) &&
              (point - _lastEmptyCanvasTapPos!).distance <=
                  24 / math.max(_lastScale, 0.25)) {
            _lastEmptyCanvasTapTime = null;
            _lastEmptyCanvasTapPos = null;
            unawaited(HapticFeedback.selectionClick());
            controller.addQuickCanvasCard(point);
          } else {
            _lastEmptyCanvasTapTime = now;
            _lastEmptyCanvasTapPos = point;
          }
        } else {
          _lastEmptyCanvasTapTime = null;
          _lastEmptyCanvasTapPos = null;
        }
      }
    }
    _resetSelectionGesture();
  }

  void _resetSelectionGesture() {
    if (!mounted) return;
    setState(() {
      _selecting = false;
      _selectGesture = '';
      _selectStart = null;
      _scaleHandle = -1;
      _scaleStartBounds = null;
      _rotatePivot = null;
      _rotateStartAngle = 0;
      _rotateLiveDegrees = null;
      _moveStartBounds = null;
      _moveSiblingBounds = const [];
      _snapGuides = const [];
      _wasSnappedX = false;
      _wasSnappedY = false;
      _wasRotateSnapped = false;
      _liveInk.snapGuides = const [];
      _liveInk.rotateLiveDegrees = null;
      _liveInk.bump();
      _textReflowHandle = -1;
      _textReflowStartBounds = null;
      _selectAdditive = false;
      _lasso.clear();
    });
  }

  int _hitHandle(Offset point, Rect bounds) {
    final corners = [
      bounds.topLeft,
      bounds.topRight,
      bounds.bottomRight,
      bounds.bottomLeft,
    ];
    final threshold = 14 / _lastScale;
    for (var i = 0; i < corners.length; i++) {
      if ((point - corners[i]).distance <= threshold) return i;
    }
    return -1;
  }

  Rect _resizedBounds(Rect start, int handle, Offset point) {
    var left = start.left;
    var top = start.top;
    var right = start.right;
    var bottom = start.bottom;
    switch (handle) {
      case 0:
        left = point.dx;
        top = point.dy;
      case 1:
        right = point.dx;
        top = point.dy;
      case 2:
        right = point.dx;
        bottom = point.dy;
      case 3:
        left = point.dx;
        bottom = point.dy;
    }
    const minimum = 16.0;
    if ((right - left).abs() < minimum) {
      if (handle == 0 || handle == 3) {
        left = right - minimum;
      } else {
        right = left + minimum;
      }
    }
    if ((bottom - top).abs() < minimum) {
      if (handle == 0 || handle == 1) {
        top = bottom - minimum;
      } else {
        bottom = top + minimum;
      }
    }
    return Rect.fromLTRB(
      math.min(left, right),
      math.min(top, bottom),
      math.max(left, right),
      math.max(top, bottom),
    );
  }
}

class _StaticSceneKey {
  _StaticSceneKey({
    required this.kind,
    required this.paper,
    required this.brushes,
    required this.page,
    required this.raster,
    required this.rasterTile,
    required this.imageTokens,
    this.readingTheme = ReadingTheme.paper,
    this.paperTone = PaperTone.paper,
    this.hiddenElementId,
    this.hiddenElementsVersion = 0,
    this.revealedTapeVersion = 0,
    this.audioDimmedVersion = 0,
    this.infiniteHeaderTitle = '',
    this.infiniteCullRect,
    this.pagedCullRect,
  });

  final DocumentKind kind;
  final PaperSpec paper;
  final BrushSettings brushes;
  final PageModel page;
  final BookRasterPage? raster;
  final BookRasterTile? rasterTile;
  final List<String> imageTokens;
  final ReadingTheme readingTheme;
  final PaperTone paperTone;
  final String? hiddenElementId;
  final int hiddenElementsVersion;
  final int revealedTapeVersion;
  final int audioDimmedVersion;
  final String infiniteHeaderTitle;
  final Rect? infiniteCullRect;
  final Rect? pagedCullRect;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! _StaticSceneKey) return false;
    if (kind != other.kind ||
        readingTheme != other.readingTheme ||
        paperTone != other.paperTone ||
        hiddenElementId != other.hiddenElementId ||
        hiddenElementsVersion != other.hiddenElementsVersion ||
        revealedTapeVersion != other.revealedTapeVersion ||
        audioDimmedVersion != other.audioDimmedVersion ||
        infiniteHeaderTitle != other.infiniteHeaderTitle ||
        infiniteCullRect != other.infiniteCullRect ||
        pagedCullRect != other.pagedCullRect ||
        !identical(paper, other.paper) ||
        !identical(brushes, other.brushes) ||
        !identical(page, other.page) ||
        !identical(raster, other.raster) ||
        !identical(rasterTile, other.rasterTile)) {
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
    identityHashCode(raster),
    identityHashCode(rasterTile),
    Object.hashAll(imageTokens),
    readingTheme,
    paperTone,
    hiddenElementId,
    hiddenElementsVersion,
    revealedTapeVersion,
    audioDimmedVersion,
    infiniteHeaderTitle,
    infiniteCullRect,
    pagedCullRect,
  );
}

class _CanvasLiveInk extends ChangeNotifier {
  final IncrementalLiveStroke liveStroke = IncrementalLiveStroke();
  List<Offset> points = const [];
  List<double> pressures = const [];
  Color color = Colors.black;
  double width = 2.5;
  bool highlighter = false;
  BrushKind brush = BrushKind.ballpoint;
  List<Offset> lasso = const [];
  Offset? eraserCursor;
  double eraserRadius = 14.0;
  Offset? hoverCursor;
  double hoverRadius = 3.0;
  Color hoverColor = const Color(0xCC2B2A27);
  Rect? zoomWindowBox;
  List<({Offset point, int timeMs, int strokeId})> laserTrail = const [];
  int laserNowMs = 0;
  List<SnapGuideLine> snapGuides = const [];
  double? rotateLiveDegrees;
  CanvasRulerState? rulerState;
  int rulerActiveEdge = 0;
  double? rulerStrokeLengthMm;

  void bump() {
    if (points.isEmpty) liveStroke.reset();
    notifyListeners();
  }
}

class _CanvasPainter extends CustomPainter {
  _CanvasPainter({
    required this.liveInk,
    required this.page,
    required this.isInfinite,
    required this.offset,
    required this.scale,
    required this.swipeDx,
    required this.selectionBounds,
    required this.accentColor,
    this.showRotateHandle = false,
    this.showTextReflowHandles = false,
    this.rotateLiveDegrees,
    this.snapGuides = const [],
    required this.lassoRectangle,
    required this.brushes,
    required this.textSelectionQuads,
    required this.textSelectionStart,
    required this.textSelectionEnd,
    required this.searchHighlights,
    this.regionFocusRect,
    required this.bookLinks,
    required this.showLinkOverlays,
    this.darkSurface = false,
  }) : super(repaint: liveInk);

  final _CanvasLiveInk liveInk;
  final PageModel page;
  final bool isInfinite;
  final Offset offset;
  final double scale;
  final double swipeDx;
  final Rect? selectionBounds;
  final Color accentColor;
  final bool showRotateHandle;
  final bool showTextReflowHandles;
  final double? rotateLiveDegrees;
  final List<SnapGuideLine> snapGuides;
  final bool lassoRectangle;
  final BrushSettings brushes;
  final List<TextQuad> textSelectionQuads;
  final Offset? textSelectionStart;
  final Offset? textSelectionEnd;
  final List<ReaderSearchHighlight> searchHighlights;
  final Rect? regionFocusRect;
  final List<BookLink> bookLinks;
  final bool showLinkOverlays;
  final bool darkSurface;

  @override
  void paint(Canvas canvas, Size size) {
    if (isInfinite) {
      canvas.save();
      canvas.clipRect(Offset.zero & size);
      canvas.translate(offset.dx, offset.dy);
      canvas.scale(scale);
      _paintLiveOverlay(canvas);
      canvas.restore();
      return;
    }
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final pageOffset = Offset(offset.dx + swipeDx * 0.35, offset.dy);
    canvas.translate(pageOffset.dx, pageOffset.dy);
    canvas.scale(scale);
    _paintLiveOverlay(canvas);
    canvas.restore();
  }

  void _paintLiveOverlay(Canvas canvas) {
    paintReaderSearchHighlights(canvas, searchHighlights, scale: scale);
    if (regionFocusRect != null && !regionFocusRect!.isEmpty) {
      final haloRRect = RRect.fromRectAndRadius(
        regionFocusRect!,
        Radius.circular(6.0 / math.max(scale, 0.5)),
      );
      canvas.drawRRect(
        haloRRect,
        Paint()..color = const Color(0xFFB4692A).withValues(alpha: 0.16),
      );
      canvas.drawRRect(
        haloRRect,
        Paint()
          ..color = const Color(0xFFB4692A).withValues(alpha: 0.92)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.6 / math.max(scale, 0.5),
      );
    }
    paintReaderLinkOverlays(
      canvas,
      bookLinks,
      scale: scale,
      showLinkOverlays: showLinkOverlays,
    );
    if (liveInk.points.isNotEmpty) {
      liveInk.liveStroke.paint(
        canvas,
        points: liveInk.points,
        pressures: liveInk.pressures,
        color: liveInk.color,
        width: liveInk.width,
        highlighter: liveInk.highlighter,
        opacity: 1,
        curve: brushes.curveFor(liveInk.highlighter),
        brush: liveInk.brush,
        darkSurface: darkSurface,
      );
    }
    if (liveInk.laserTrail.isNotEmpty) {
      final invScale = 1.0 / math.max(scale, 0.25);
      final trail = liveInk.laserTrail;
      final nowMs = liveInk.laserNowMs;
      final glowPaint = Paint()..strokeCap = StrokeCap.round;
      final corePaint = Paint()..strokeCap = StrokeCap.round;
      for (var i = 1; i < trail.length; i++) {
        final a = trail[i - 1];
        final b = trail[i];
        if (a.strokeId != b.strokeId) continue;
        final age = (nowMs - b.timeMs).clamp(0, 1100);
        final life = 1.0 - age / 1100.0;
        if (life <= 0.01) continue;
        glowPaint
          ..color = const Color(0xFFEF4444).withValues(alpha: 0.36 * life)
          ..strokeWidth = (10.0 * life + 3.0) * invScale;
        canvas.drawLine(a.point, b.point, glowPaint);
        corePaint
          ..color = const Color(0xFFFFF5F5).withValues(alpha: 0.92 * life)
          ..strokeWidth = (3.0 * life + 1.0) * invScale;
        canvas.drawLine(a.point, b.point, corePaint);
      }
      final tip = trail.last;
      final tipLife = 1.0 - (nowMs - tip.timeMs).clamp(0, 1100) / 1100.0;
      if (tipLife > 0.02) {
        final dotPaint = Paint();
        dotPaint.color = const Color(0xFFEF4444).withValues(alpha: 0.34 * tipLife);
        canvas.drawCircle(tip.point, 10.0 * invScale, dotPaint);
        dotPaint.color = const Color(0xFFDC2626).withValues(alpha: 0.95 * tipLife);
        canvas.drawCircle(tip.point, 4.2 * invScale, dotPaint);
        dotPaint.color = Colors.white.withValues(alpha: tipLife);
        canvas.drawCircle(tip.point, 1.8 * invScale, dotPaint);
      }
    }
    if (liveInk.zoomWindowBox != null) {
      final box = liveInk.zoomWindowBox!;
      final accent = accentColor;
      canvas.drawRect(
        box,
        Paint()..color = accent.withValues(alpha: 0.08),
      );
      canvas.drawRect(
        box,
        Paint()
          ..color = accent.withValues(alpha: 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0 / math.max(scale, 0.01),
      );
    }
    if (liveInk.eraserCursor != null) {
      final center = liveInk.eraserCursor!;
      final radius = liveInk.eraserRadius;
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = darkSurface
              ? const Color(0x22F2EFE9)
              : const Color(0x1657534E),
      );
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = darkSurface
              ? const Color(0xCCF2EFE9)
              : const Color(0xCC57534E)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5 / math.max(scale, 0.01),
      );
    } else if (liveInk.hoverCursor != null && liveInk.points.isEmpty) {
      final center = liveInk.hoverCursor!;
      final radius = math.max(liveInk.hoverRadius, 2.5 / math.max(scale, 0.01));
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = liveInk.hoverColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.25 / math.max(scale, 0.01),
      );
      canvas.drawCircle(
        center,
        1.2 / math.max(scale, 0.01),
        Paint()..color = liveInk.hoverColor,
      );
    }
    _paintSelection(canvas);
    final handles = textSelectionStart != null && textSelectionEnd != null
        ? (start: textSelectionStart!, end: textSelectionEnd!)
        : _textSelectionHandlePositions(textSelectionQuads);
    paintReaderTextSelection(
      canvas,
      textSelectionQuads,
      scale: scale,
      startHandle: handles?.start,
      endHandle: handles?.end,
    );
  }

  void _paintSelection(Canvas canvas) {
    final accent = accentColor;
    final lassoPoints = liveInk.lasso;
    if (lassoPoints.length >= 2) {
      final path = Path()..moveTo(lassoPoints.first.dx, lassoPoints.first.dy);
      if (lassoRectangle) {
        final rect = Rect.fromPoints(lassoPoints.first, lassoPoints.last);
        path
          ..reset()
          ..addRect(rect);
      } else {
        for (final point in lassoPoints.skip(1)) {
          path.lineTo(point.dx, point.dy);
        }
        path.close();
      }
      canvas.drawPath(path, Paint()..color = accent.withValues(alpha: 0.08));
      canvas.drawPath(
        path,
        Paint()
          ..color = accent.withValues(alpha: 0.8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.2 / scale,
      );
    }
    final activeGuides =
        liveInk.snapGuides.isNotEmpty ? liveInk.snapGuides : snapGuides;
    if (activeGuides.isNotEmpty) {
      final invScale = 1.0 / math.max(scale, 0.01);
      final guidePaint = Paint()..style = PaintingStyle.stroke;
      for (final guide in activeGuides) {
        final isCenter = guide.kind == SnapGuideKind.center;
        guidePaint
          ..color = accent.withValues(alpha: isCenter ? 0.85 : 0.62)
          ..strokeWidth = (isCenter ? 1.15 : 0.9) * invScale;
        canvas.drawLine(guide.start, guide.end, guidePaint);
      }
    }
    final activeRuler = liveInk.rulerState;
    if (activeRuler != null) {
      paintCanvasRuler(
        canvas,
        ruler: activeRuler,
        scale: scale,
        accentColor: accent,
        darkSurface: darkSurface,
        activeEdgeSign: liveInk.rulerActiveEdge,
        activeLengthMm: liveInk.rulerStrokeLengthMm,
      );
    }
    final bounds = selectionBounds;
    if (bounds == null) return;
    final paint = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5 / scale;
    canvas.drawRect(bounds, paint);
    final handleSize = 9 / scale;
    final fill = Paint()..color = const Color(0xFFFFFCF5);
    for (final corner in [
      bounds.topLeft,
      bounds.topRight,
      bounds.bottomRight,
      bounds.bottomLeft,
    ]) {
      final handle = Rect.fromCenter(center: corner, width: handleSize, height: handleSize);
      canvas.drawRect(handle, fill);
      canvas.drawRect(handle, paint);
    }
    if (showTextReflowHandles) {
      final pillW = 4.5 / math.max(scale, 0.01);
      final pillH = math.min(bounds.height * 0.45, 22 / math.max(scale, 0.01));
      final pillRadius = Radius.circular(pillW * 0.5);
      for (final edgeCenter in [bounds.centerLeft, bounds.centerRight]) {
        final pill = RRect.fromRectAndRadius(
          Rect.fromCenter(center: edgeCenter, width: pillW, height: pillH),
          pillRadius,
        );
        canvas.drawRRect(pill, fill);
        canvas.drawRRect(pill, paint);
      }
    }
    if (showRotateHandle) {
      final invScale = 1.0 / math.max(scale, 0.01);
      final topCenter = bounds.topCenter;
      final rotCenter = Offset(topCenter.dx, topCenter.dy - 24 * invScale);
      canvas.drawLine(topCenter, rotCenter, paint);
      final r = 5.5 * invScale;
      canvas.drawCircle(rotCenter, r, fill);
      canvas.drawCircle(rotCenter, r, paint);
      final liveDeg = liveInk.rotateLiveDegrees ?? rotateLiveDegrees;
      if (liveDeg != null) {
        final label = '${liveDeg.round()}°';
        final tp = TextPainter(
          text: TextSpan(
            text: label,
            style: TextStyle(
              color: const Color(0xFFFFFCF5),
              fontSize: 11 * invScale,
              fontWeight: FontWeight.w600,
            ),
          ),
          textDirection: TextDirection.ltr,
        )..layout();
        final padX = 6 * invScale;
        final padY = 2.5 * invScale;
        final badge = RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(rotCenter.dx, rotCenter.dy - 18 * invScale),
            width: tp.width + padX * 2,
            height: tp.height + padY * 2,
          ),
          Radius.circular(10 * invScale),
        );
        canvas.drawRRect(badge, Paint()..color = accent);
        tp.paint(
          canvas,
          Offset(badge.left + padX, badge.top + padY),
        );
        tp.dispose();
      }
    }
  }

  @override
  bool shouldRepaint(covariant _CanvasPainter oldDelegate) {
    if (isInfinite != oldDelegate.isInfinite ||
        offset != oldDelegate.offset ||
        scale != oldDelegate.scale ||
        swipeDx != oldDelegate.swipeDx) {
      return true;
    }
    if (!identical(page, oldDelegate.page) ||
        !identical(brushes, oldDelegate.brushes) ||
        !identical(liveInk, oldDelegate.liveInk)) {
      return true;
    }
    if (selectionBounds != oldDelegate.selectionBounds ||
        accentColor != oldDelegate.accentColor ||
        showRotateHandle != oldDelegate.showRotateHandle ||
        showTextReflowHandles != oldDelegate.showTextReflowHandles ||
        rotateLiveDegrees != oldDelegate.rotateLiveDegrees ||
        !listEquals(snapGuides, oldDelegate.snapGuides) ||
        lassoRectangle != oldDelegate.lassoRectangle) {
      return true;
    }
    if (!listEquals(textSelectionQuads, oldDelegate.textSelectionQuads) ||
        textSelectionStart != oldDelegate.textSelectionStart ||
        textSelectionEnd != oldDelegate.textSelectionEnd ||
        !listEquals(searchHighlights, oldDelegate.searchHighlights) ||
        regionFocusRect != oldDelegate.regionFocusRect ||
        !listEquals(bookLinks, oldDelegate.bookLinks) ||
        showLinkOverlays != oldDelegate.showLinkOverlays ||
        darkSurface != oldDelegate.darkSurface) {
      return true;
    }
    return false;
  }
}

/// RepaintBoundary-isolated static page painter (drop shadow + cached PDF/ink
/// `ui.Picture`). Decoupled from 144Hz live stylus hover/ink repaints so
/// active drawing never re-rasterizes the full page or blur shadow.
class _CanvasStaticPainter extends CustomPainter {
  _CanvasStaticPainter({
    required this.page,
    required this.isInfinite,
    required this.offset,
    required this.scale,
    required this.staticPicture,
    this.paperTone = PaperTone.paper,
    this.staticBackingImage,
    this.staticBackingDeltaStrokes = const [],
    this.brushes,
    this.darkSurface = false,
    this.revealedTapeIds = const {},
    this.originMinX = 0.0,
    this.originMinY = 0.0,
  });

  final PageModel page;
  final bool isInfinite;
  final Offset offset;
  final double scale;
  final ui.Picture staticPicture;
  final PaperTone paperTone;
  final ui.Image? staticBackingImage;
  final List<StrokeElement> staticBackingDeltaStrokes;
  final BrushSettings? brushes;
  final bool darkSurface;
  final Set<String> revealedTapeIds;
  final double originMinX;
  final double originMinY;

  @override
  void paint(Canvas canvas, Size size) {
    if (isInfinite) {
      paintInfiniteBackdrop(
        canvas,
        size,
        page.background,
        offset,
        scale,
        paperTone: paperTone,
        originMinX: originMinX,
        originMinY: originMinY,
      );
      canvas.save();
      canvas.clipRect(Offset.zero & size);
      canvas.translate(offset.dx, offset.dy);
      canvas.scale(scale);
      canvas.drawPicture(staticPicture);
      if (staticBackingDeltaStrokes.isNotEmpty) {
        final activeBrushes = brushes ?? BrushSettings.defaults();
        for (final stroke in staticBackingDeltaStrokes) {
          paintStroke(
            canvas,
            stroke,
            1.0,
            activeBrushes,
            darkSurface: darkSurface,
            tapeRevealed:
                stroke.brush == BrushKind.tape &&
                revealedTapeIds.contains(stroke.id),
          );
        }
      }
      canvas.restore();
      return;
    }
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final margins = page.margins;
    final rect = Rect.fromLTRB(
      offset.dx - margins.left * scale,
      offset.dy - margins.top * scale,
      offset.dx + (page.width + margins.right) * scale,
      offset.dy + (page.height + margins.bottom) * scale,
    );
    // Use analytic RRect blur instead of canvas.drawShadow(Path) so Impeller
    // OpenGLES hits its 1-pass RRectBlur shader rather than allocating a
    // full-page offscreen path shadow FBO every frame.
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        rect.shift(const Offset(0, 4)),
        const Radius.circular(2),
      ),
      Paint()
        ..color = const Color(0x1E000000)
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10),
    );
    final backing = staticBackingImage;
    if (backing != null) {
      // Single GPU textured quad — eliminates per-frame path tessellation,
      // saveLayer highlighters, and markdown glyph redraw on Impeller OpenGLES.
      canvas.drawImageRect(
        backing,
        Rect.fromLTWH(
          0,
          0,
          backing.width.toDouble(),
          backing.height.toDouble(),
        ),
        rect,
        Paint()..filterQuality = FilterQuality.low,
      );
      if (staticBackingDeltaStrokes.isNotEmpty) {
        final activeBrushes = brushes ?? BrushSettings.defaults();
        canvas.save();
        canvas.clipRect(rect);
        canvas.translate(offset.dx, offset.dy);
        canvas.scale(scale);
        for (final stroke in staticBackingDeltaStrokes) {
          paintStroke(
            canvas,
            stroke,
            1.0,
            activeBrushes,
            darkSurface: darkSurface,
            tapeRevealed:
                stroke.brush == BrushKind.tape &&
                revealedTapeIds.contains(stroke.id),
          );
        }
        canvas.restore();
      }
    } else {
      canvas.translate(offset.dx, offset.dy);
      canvas.scale(scale);
      canvas.drawPicture(staticPicture);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _CanvasStaticPainter oldDelegate) =>
      isInfinite != oldDelegate.isInfinite ||
      paperTone != oldDelegate.paperTone ||
      offset != oldDelegate.offset ||
      scale != oldDelegate.scale ||
      darkSurface != oldDelegate.darkSurface ||
      originMinX != oldDelegate.originMinX ||
      originMinY != oldDelegate.originMinY ||
      !identical(page, oldDelegate.page) ||
      !identical(staticPicture, oldDelegate.staticPicture) ||
      !identical(staticBackingImage, oldDelegate.staticBackingImage) ||
      !listEquals(
        staticBackingDeltaStrokes,
        oldDelegate.staticBackingDeltaStrokes,
      ) ||
      (staticBackingDeltaStrokes.isNotEmpty &&
          (!identical(brushes, oldDelegate.brushes) ||
              !setEquals(revealedTapeIds, oldDelegate.revealedTapeIds)));
}

/// Paints a clean OneNote-style sheet title + subtle hairline + date anchor at
/// world origin `(0, 0)` on Infinite Canvas documents. Painted underneath user
/// ink and elements so it never vanishes unexpectedly while writing.
void _paintOneNotePageHeader(
  Canvas canvas, {
  required String title,
  required int createdAtMs,
  required PageModel page,
  required bool darkSurface,
}) {
  final displayTitle = title.trim();
  if (displayTitle.isEmpty) return;
  const origin = Offset(28, 22);
  final primaryInk = darkSurface
      ? const Color(0xFFEAE4DC)
      : const Color(0xFF2B241E);
  final secondaryInk = darkSurface
      ? const Color(0xFFA69E95)
      : const Color(0xFF7D746B);
  final ruleColor = darkSurface
      ? const Color(0x33FFFFFF)
      : const Color(0x222B241E);

  final titlePainter = TextPainter(
    text: TextSpan(
      text: displayTitle,
      style: TextStyle(
        color: primaryInk,
        fontSize: 26,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.3,
        height: 1.2,
      ),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
    ellipsis: '…',
  )..layout(maxWidth: 440);
  titlePainter.paint(canvas, origin);

  final lineY = origin.dy + titlePainter.height + 8;
  canvas.drawLine(
    Offset(origin.dx, lineY),
    Offset(origin.dx + math.max(240.0, titlePainter.width + 24.0), lineY),
    Paint()
      ..color = ruleColor
      ..strokeWidth = 1.0,
  );
  titlePainter.dispose();

  if (createdAtMs > 0) {
    final dt = DateTime.fromMillisecondsSinceEpoch(createdAtMs);
    final dateStr =
        '${dt.year}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')} '
        '${dt.hour.toString().padLeft(2, '0')}:${dt.minute.toString().padLeft(2, '0')}';
    final datePainter = TextPainter(
      text: TextSpan(
        text: dateStr,
        style: TextStyle(
          color: secondaryInk,
          fontSize: 12,
          fontWeight: FontWeight.w400,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout(maxWidth: 320);
    datePainter.paint(canvas, Offset(origin.dx, lineY + 6));
    datePainter.dispose();
  }
}
