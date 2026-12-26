import 'dart:async';
import 'dart:collection';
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
import 'asset_cache.dart';
import 'editor_controller.dart';
import 'inline_text_editor.dart';
import 'ink_geometry.dart';
import 'ink_gestures.dart';
import 'ink_ribbon.dart';
import 'ink_smoother.dart';
import 'page_painter.dart';
import 'reader_overlays.dart';
import 'reader_scroll_view.dart';
import 'snap_guides.dart';
import 'spatial_minimap.dart';
import 'text_style_dialog.dart';

part 'canvas_view_painters.dart';
part 'canvas_view_viewport.dart';
part 'canvas_view_overlays.dart';
part 'canvas_view_gestures.dart';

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

class _PersistedStaticBackingEntry {
  _PersistedStaticBackingEntry({
    required this.documentId,
    required this.pageId,
    required this.sceneKey,
    required this.image,
    required this.scale,
    required this.pixelW,
    required this.pixelH,
    required this.pencilGrainVersion,
    required this.revealedTapeIds,
    required this.audioDimmedIds,
  });

  final String documentId;
  final String pageId;
  final _StaticSceneKey sceneKey;
  final ui.Image image;
  final double scale;
  final int pixelW;
  final int pixelH;
  final int pencilGrainVersion;
  final Set<String> revealedTapeIds;
  final Set<String> audioDimmedIds;
}

/// Bounded 2-entry LRU cache that preserves exact 1:1 native-DPI full-page
/// static backing images across `Note -> Home -> Note` shell transitions using
/// single-owner move semantics (no shared image handles, no double-dispose).
class _PersistedStaticBackingCache {
  static const int _maxEntries = 2;
  static final LinkedHashMap<String, _PersistedStaticBackingEntry> _entries =
      LinkedHashMap();

  static String _cacheId(String documentId, String pageId) =>
      '$documentId::$pageId';

  static void _retire(ui.Image image) {
    try {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        image.dispose();
      });
    } catch (_) {
      image.dispose();
    }
  }

  static void put(_PersistedStaticBackingEntry entry) {
    final id = _cacheId(entry.documentId, entry.pageId);
    final existing = _entries.remove(id);
    if (existing != null && !identical(existing.image, entry.image)) {
      _retire(existing.image);
    }
    _entries[id] = entry;
    while (_entries.length > _maxEntries) {
      final oldestKey = _entries.keys.first;
      final evicted = _entries.remove(oldestKey);
      if (evicted != null) {
        _retire(evicted.image);
      }
    }
  }

  static _PersistedStaticBackingEntry? takeIfMatching({
    required String documentId,
    required String pageId,
    required _StaticSceneKey sceneKey,
    required int pixelW,
    required int pixelH,
    required int pencilGrainVersion,
    required Set<String> revealedTapeIds,
    required Set<String> audioDimmedIds,
  }) {
    final id = _cacheId(documentId, pageId);
    final entry = _entries.remove(id);
    if (entry == null) return null;
    final matches =
        entry.pixelW == pixelW &&
        entry.pixelH == pixelH &&
        entry.pencilGrainVersion == pencilGrainVersion &&
        _sceneMatchesIgnoringPerViewVersions(entry.sceneKey, sceneKey) &&
        setEquals(entry.revealedTapeIds, revealedTapeIds) &&
        setEquals(entry.audioDimmedIds, audioDimmedIds);
    if (!matches) {
      _retire(entry.image);
      return null;
    }
    return entry;
  }

  static bool _sceneMatchesIgnoringPerViewVersions(
    _StaticSceneKey a,
    _StaticSceneKey b,
  ) {
    if (a.hiddenElementId != b.hiddenElementId ||
        a.hiddenElementsVersion != b.hiddenElementsVersion ||
        a.infiniteHeaderTitle != b.infiniteHeaderTitle ||
        a.infiniteCullRect != b.infiniteCullRect ||
        a.pagedCullRect != b.pagedCullRect) {
      return false;
    }
    return a.baseEquals(b);
  }

  static void clear({String? documentId}) {
    if (_entries.isEmpty) return;
    if (documentId == null) {
      final all = _entries.values.toList();
      _entries.clear();
      for (final entry in all) {
        _retire(entry.image);
      }
      return;
    }
    final prefix = '$documentId::';
    final keys = [
      for (final key in _entries.keys)
        if (key.startsWith(prefix)) key,
    ];
    for (final key in keys) {
      final entry = _entries.remove(key);
      if (entry != null) {
        _retire(entry.image);
      }
    }
  }

  @visibleForTesting
  static int get debugLength => _entries.length;
}

class CanvasView extends StatefulWidget {
  /// Evicts cached 1:1 native-DPI page backing images (either for a closed
  /// [documentId] or across all documents on OS memory pressure / shutdown).
  static void clearPersistedStaticBackings({String? documentId}) =>
      _PersistedStaticBackingCache.clear(documentId: documentId);

  @visibleForTesting
  static int get debugPersistedStaticBackingCount =>
      _PersistedStaticBackingCache.debugLength;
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
    this.floatingCornerPillsVisible = false,
    this.onMinimapVisibilityChanged,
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
  final bool floatingCornerPillsVisible;
  final ValueChanged<bool>? onMinimapVisibilityChanged;
  final bool Function(String elementId)? onAudioSeekElementTap;

  @override
  State<CanvasView> createState() => CanvasViewState();
}

class CanvasViewState extends State<CanvasView>
    with TickerProviderStateMixin {
  void _setState(VoidCallback fn) => setState(fn);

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
  Offset? _liveRawTip;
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
  double _rotateBaseRadians = 0;
  double _scaleBaseRadians = 0;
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
  Offset _textHandleGrabOffset = Offset.zero;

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
  int _cachedComplexity = 0;
  Rect _cachedEffectiveInfiniteBounds = kInfiniteCanvasBounds;
  List<StrokeElement> _staticDeltaStrokes = const [];
  double _staticDeltaOpacity = 1.0;
  _StaticSceneKey? _staticLatestKey;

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
  final _pageImages = PageImageCache();

  int _observedSearchNavigationGeneration = 0;
  int _observedViewportFitGeneration = 0;
  int _observedCanvasFocusGeneration = 0;
  bool _tintPickerExpanded = false;
  bool _strokeStylePickerExpanded = false;
  bool _minimapVisible = false;
  Rect? _cachedInfiniteCullWorld;
  Rect? _cachedPagedCullWorld;
  String? _cachedPagedCullPageId;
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
    PencilGrainCache.readyVersion.addListener(_onPencilGrainReady);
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
      _pageImages.clear();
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

  int _observedRegionFocusGeneration = 0;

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
    _stopZoomAnimation();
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
    _stopZoomAnimation();
    if (!hasInfiniteContent(page)) {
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

  @visibleForTesting
  String? get debugInfiniteHeaderTitle => _staticKey?.infiniteHeaderTitle;

  final List<ui.Image> _retiredBackingImages = <ui.Image>[];
  final List<ui.Picture> _retiredStaticPictures = <ui.Picture>[];
  bool _backingDisposeScheduled = false;

  CanvasInteractionPolicy get _interactionPolicy {
    if (controller.readerMode) return CanvasInteractionPolicy.reader;
    return CanvasInteractionPolicy.annotate;
  }

  bool get minimapVisible => _minimapVisible;

  void toggleMinimap() {
    if (!mounted || !_isInfinite) return;
    setState(() => _minimapVisible = !_minimapVisible);
    widget.onMinimapVisibilityChanged?.call(_minimapVisible);
  }

  /// Smoothly frames [worldRect] inside the Infinite Canvas viewport,
  /// respecting top/bottom HUD & system safe areas and clamping zoom.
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

  void _onPencilGrainReady() {
    if (!mounted) return;
    _PersistedStaticBackingCache.clear();
    _retireStaticPicture(_staticPicture);
    _staticPicture = null;
    _staticKey = null;
    _staticLatestKey = null;
    _staticDeltaStrokes = const [];
    _staticDeltaOpacity = 1.0;
    _clearStaticBacking();
    setState(() {});
  }

  @override
  void dispose() {
    PencilGrainCache.readyVersion.removeListener(_onPencilGrainReady);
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
    final latestKey = _staticLatestKey ?? _staticKey;
    final currentPage = controller.isDisposed ? null : controller.page;
    final canPersistBacking =
        _staticBackingImage != null &&
        _staticBackingImageKey != null &&
        latestKey != null &&
        _staticBackingImageKey == latestKey &&
        !_isInfinite &&
        currentPage != null &&
        !(controller.meta.isBook && !currentPage.isNotePage) &&
        latestKey.pagedCullRect == null &&
        !controller.isDisposed;
    if (canPersistBacking) {
      final img = _staticBackingImage!;
      final key = _staticBackingImageKey!;
      final scale = _staticBackingScale;
      _staticBackingImage = null;
      _staticBackingImageKey = null;
      _staticBackingScale = 0;
      _PersistedStaticBackingCache.put(
        _PersistedStaticBackingEntry(
          documentId: controller.documentId,
          pageId: currentPage.id,
          sceneKey: key,
          image: img,
          scale: scale,
          pixelW: img.width,
          pixelH: img.height,
          pencilGrainVersion: PencilGrainCache.readyVersion.value,
          revealedTapeIds: Set<String>.of(controller.revealedTapeIds),
          audioDimmedIds: Set<String>.of(controller.audioDimmedElementIds),
        ),
      );
    }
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

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: controller,
      builder: (context, _) => _buildCanvas(context),
    );
  }

  // ---------------------------------------------------------------------------
  // View gestures
  // ---------------------------------------------------------------------------

  // ---------------------------------------------------------------------------
  // Pointer handling
  // ---------------------------------------------------------------------------

  // ---------------------------------------------------------------------------
  // Text selection gestures
  // ---------------------------------------------------------------------------

  // ---------------------------------------------------------------------------
  // Selection gestures
  // ---------------------------------------------------------------------------

}
