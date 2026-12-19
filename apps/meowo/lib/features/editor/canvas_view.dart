import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import 'book_vector.dart';
import 'editor_controller.dart';
import 'ink_geometry.dart';
import 'page_painter.dart';

const double kInfiniteMinZoom = 0.1;
const double kInfiniteMaxZoom = 8.0;
const double kPagedMinZoom = 1.0;
const double kPagedMaxZoom = 8.0;
const double kPagedPageMargin = 36.0;
const double kPagedCenterPullStartZoom = 1.5;
const Offset kInfiniteOriginScreen = Offset(64, 64);
const Rect kInfiniteCanvasBounds = Rect.fromLTRB(-100000, -100000, 100000, 100000);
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

class CanvasView extends StatefulWidget {
  const CanvasView({super.key, required this.controller, this.zoomNotifier});

  final EditorController controller;
  final ValueNotifier<double>? zoomNotifier;

  @override
  State<CanvasView> createState() => CanvasViewState();
}

class CanvasViewState extends State<CanvasView> {
  final List<Offset> _points = [];
  final List<double> _pressures = [];
  final List<Offset> _lasso = [];
  bool _drawing = false;
  bool _erasing = false;
  Offset? _eraseLast;
  bool _drawingHighlighter = false;
  Color _drawingColor = const Color(0xFF2B2A27);
  double _drawingWidth = 2.5;
  int? _toolPointer;
  PointerDeviceKind? _toolKind;

  bool _selecting = false;
  String _selectGesture = '';
  Offset? _selectStart;
  int _scaleHandle = -1;
  Rect? _scaleStartBounds;

  bool _panning = false;
  Offset? _panLast;
  bool _middlePan = false;
  Offset? _middleLast;
  final Map<int, Offset> _touches = {};
  bool _viewGesture = false;
  double _baseZoom = 1.0;
  Offset _baseOffset = Offset.zero;
  Offset _baseCenter = Offset.zero;
  double _baseDistance = 1.0;
  bool? _pinchZoomingOut;

  bool _swipePending = false;
  bool _swiping = false;
  int _swipePointer = -1;
  Offset _swipeStart = Offset.zero;
  double _swipeDx = 0;
  final List<({double dx, Duration time})> _swipeSamples = [];

  double _zoom = 1.0;
  double _lastScale = 1.0;
  double _fitScale = 1.0;
  Offset _offset = Offset.zero;
  bool _needsFit = true;
  String? _fittedPageId;
  Size _viewportSize = Size.zero;
  Size _pageSize = Size.zero;

  bool _zoomPublishScheduled = false;
  ui.Picture? _staticPicture;
  _StaticSceneKey? _staticKey;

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

  Offset _toPage(Offset local) => (local - _offset) / _lastScale;

  /// Converts page/world coordinates to local canvas coordinates.
  Offset worldToScreen(Offset point) => _offset + point * _lastScale;

  /// Current page rectangle on screen for paged/book documents.
  Rect? get pagePixelRect => _isInfinite
      ? null
      : Rect.fromLTWH(_offset.dx, _offset.dy, _pageSize.width * _lastScale, _pageSize.height * _lastScale);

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
    _zoomAt(_viewportSize.center(Offset.zero), factor);
  }

  @override
  void didUpdateWidget(covariant CanvasView oldWidget) {
    super.didUpdateWidget(oldWidget);
    final page = controller.page;
    if (page == null) return;
    if (_fittedPageId != null && _fittedPageId != page.id) {
      _resetViewForNewPage();
    }
  }

  void resetToFit() {
    if (_viewportSize.isEmpty || controller.page == null) return;
    setState(() {
      _zoom = 1.0;
      _offset = _isInfinite
          ? _clampInfiniteOffset(kInfiniteOriginScreen, 1)
          : pagedCenteredOffset(_viewportSize, _pageSize, _fitScale);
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

  void _resetViewForNewPage() {
    _zoom = 1.0;
    _offset = Offset.zero;
    _needsFit = true;
    _fittedPageId = null;
    _panning = false;
    _middlePan = false;
    _viewGesture = false;
    _touches.clear();
    _swipePending = false;
    _swiping = false;
    _swipeDx = 0;
    _drawing = false;
    _erasing = false;
    _selecting = false;
    _toolPointer = null;
    _toolKind = null;
    _points.clear();
    _pressures.clear();
    _lasso.clear();
    _staticPicture?.dispose();
    _staticPicture = null;
    _staticKey = null;
  }

  void _fitInfiniteContent(Size viewport, PageModel page) {
    final content = infiniteContentBounds(page, padding: 48);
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
    final viewWidth = _viewportSize.width / scale;
    final viewHeight = _viewportSize.height / scale;
    final left = _clampInfiniteAxis(
      -candidate.dx / scale,
      kInfiniteCanvasBounds.left,
      kInfiniteCanvasBounds.right,
      viewWidth,
    );
    final top = _clampInfiniteAxis(
      -candidate.dy / scale,
      kInfiniteCanvasBounds.top,
      kInfiniteCanvasBounds.bottom,
      viewHeight,
    );
    return Offset(-left * scale, -top * scale);
  }

  double _clampInfiniteAxis(double worldStart, double min, double max, double viewSize) {
    if (viewSize >= max - min) return (min + max - viewSize) / 2;
    return worldStart.clamp(min, max - viewSize).toDouble();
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

  @override
  void dispose() {
    _staticPicture?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final page = controller.page;
    if (page == null) return const SizedBox.expand();
    if (_fittedPageId != null && _fittedPageId != page.id) {
      _resetViewForNewPage();
    }
    final document = controller.meta;
    final pageSize = Size(page.width, page.height);
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = Size(constraints.maxWidth, constraints.maxHeight);
        final previousViewport = _viewportSize;
        final previousPageSize = _pageSize;
        final previousOffset = _offset;
        final previousLastScale = _lastScale;
        final hadValidViewport = !previousViewport.isEmpty;
        final viewportChanged = previousViewport != viewport;
        final pageSizeChanged = previousPageSize != pageSize;
        _viewportSize = viewport;
        _pageSize = pageSize;
        if (_isInfinite) {
          _fitScale = 1.0;
          if (_needsFit || _fittedPageId != page.id) {
            _zoom = 1.0;
            _lastScale = 1.0;
            if (hasInfiniteContent(page)) {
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
          }
          _lastScale = _zoom.clamp(kInfiniteMinZoom, kInfiniteMaxZoom).toDouble();
          _zoom = _lastScale;
          _offset = _clampInfiniteOffset(_offset, _lastScale);
        } else {
          _fitScale = pagedFitScale(viewport, pageSize);
          if (_needsFit || _fittedPageId != page.id) {
            _zoom = 1.0;
            _offset = pagedCenteredOffset(viewport, pageSize, _fitScale);
            _needsFit = false;
            _fittedPageId = page.id;
          } else if (hadValidViewport &&
              (viewportChanged || pageSizeChanged) &&
              previousLastScale > 0) {
            if (_zoom <= 1.01) {
              _zoom = 1.0;
              _offset = pagedCenteredOffset(viewport, pageSize, _fitScale);
            } else {
              final nextScale = _fitScale * _zoom;
              final centerPage =
                  (previousViewport.center(Offset.zero) - previousOffset) / previousLastScale;
              var nextOffset = viewport.center(Offset.zero) - centerPage * nextScale;
              final pageWidth = pageSize.width * nextScale;
              final pageHeight = pageSize.height * nextScale;
              final viewCenter = viewport.center(Offset.zero);
              if (pageWidth <= viewport.width) {
                nextOffset = Offset((viewport.width - pageWidth) / 2, nextOffset.dy);
              } else {
                final dx =
                    nextOffset.dx.clamp(viewCenter.dx - pageWidth, viewCenter.dx).toDouble();
                nextOffset = Offset(dx, nextOffset.dy);
              }
              if (pageHeight <= viewport.height) {
                nextOffset = Offset(nextOffset.dx, (viewport.height - pageHeight) / 2);
              } else {
                final dy =
                    nextOffset.dy.clamp(viewCenter.dy - pageHeight, viewCenter.dy).toDouble();
                nextOffset = Offset(nextOffset.dx, dy);
              }
              _offset = nextOffset;
            }
          }
          _lastScale = _fitScale * _zoom;
        }
        _scheduleZoomPublish();

        final images = <String, ui.Image>{};
        final ids = <String>{
          if (page.sourceAssetId != null) page.sourceAssetId!,
          for (final layer in page.layers)
            if (layer.visible)
              for (final element in layer.elements)
                if (element is ImageElement) element.assetId,
        };
        for (final id in ids) {
          final image = controller.assetCache.peek(id);
          if (image != null) images[id] = image;
        }
        final vector = controller.currentVector;
        final picture = _pictureFor(document, page, images, vector);

        final cursor = switch (controller.tool) {
          EditorTool.hand => SystemMouseCursors.grab,
          EditorTool.select => SystemMouseCursors.basic,
          _ => SystemMouseCursors.precise,
        };
        return SizedBox(
          width: viewport.width,
          height: viewport.height,
          child: ClipRect(
            child: MouseRegion(
              cursor: cursor,
              child: Semantics(
                container: true,
                label: context.l10n.canvasLabel,
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerSignal: _onPointerSignal,
                  onPointerDown: _onDown,
                  onPointerMove: _onMove,
                  onPointerUp: _onUp,
                  onPointerCancel: (event) => _cancelPointer(event.pointer),
                  child: CustomPaint(
                    key: const ValueKey('meowo-canvas'),
                    size: viewport,
                    painter: _CanvasPainter(
                      document: document,
                      page: page,
                      isInfinite: _isInfinite,
                      offset: _offset,
                      scale: _lastScale,
                      swipeDx: _swipeDx,
                      staticPicture: picture,
                      inProgressPoints: List.of(_points),
                      inProgressPressures: List.of(_pressures),
                      inProgressColor: _drawingColor,
                      inProgressWidth: _drawingWidth,
                      inProgressHighlighter: _drawingHighlighter,
                      selectionBounds: controller.selectionBounds,
                      lassoPoints: List.of(_lasso),
                      lassoRectangle: controller.lassoRectangle,
                      brushes: document.brushes,
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  ui.Picture _pictureFor(
    DocumentMeta document,
    PageModel page,
    Map<String, ui.Image> images,
    BookVectorPage? vector,
  ) {
    final key = _StaticSceneKey(
      document: document,
      page: page,
      vector: vector,
      imageTokens: [
        for (final entry in images.entries) '${entry.key}:${identityHashCode(entry.value)}',
      ]..sort(),
    );
    if (_staticPicture != null && _staticKey == key) return _staticPicture!;
    _staticPicture?.dispose();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    if (_isInfinite) {
      paintPageLayers(
        canvas,
        document: document,
        page: page,
        images: images,
        paintStrokes: true,
      );
    } else {
      paintPagedContent(
        canvas,
        document: document,
        page: page,
        images: images,
        vector: vector,
        paintBackground: true,
        paintStrokes: true,
      );
    }
    _staticPicture = recorder.endRecording();
    _staticKey = key;
    return _staticPicture!;
  }

  // ---------------------------------------------------------------------------
  // View gestures
  // ---------------------------------------------------------------------------

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    final factor = math.exp(-event.scrollDelta.dy / 420);
    _zoomAt(event.localPosition, factor);
  }

  void _zoomAt(Offset focus, double factor) {
    final oldScale = _lastScale;
    if (oldScale <= 0) return;
    final pagePoint = (focus - _offset) / oldScale;
    final zoomingOut = factor < 1.0;
    final newZoom = _isInfinite
        ? (_zoom * factor).clamp(kInfiniteMinZoom, kInfiniteMaxZoom).toDouble()
        : (_zoom * factor).clamp(kPagedMinZoom, kPagedMaxZoom).toDouble();
    setState(() {
      _zoom = newZoom;
      final nextScale = _fitScale * _zoom;
      var nextOffset = focus - pagePoint * nextScale;
      if (zoomingOut && !_isInfinite) {
        nextOffset = _pagedOffsetForZoomOut(nextOffset, _zoom);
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
    final centered = pagedCenteredOffset(_viewportSize, _pageSize, _fitScale * zoom);
    if (pull >= 1) return centered;
    return Offset.lerp(focusOffset, centered, pull)!;
  }

  void _panBy(Offset delta) {
    setState(() {
      _offset = _isInfinite
          ? _clampInfiniteOffset(_offset + delta, _lastScale)
          : _offset + delta;
    });
  }

  void _startViewGesture() {
    _cancelActiveGesture();
    final points = _touches.values.take(2).toList();
    if (points.length < 2) return;
    _baseZoom = _zoom;
    _baseOffset = _offset;
    _baseCenter = (points[0] + points[1]) / 2;
    _baseDistance = math.max(1.0, (points[0] - points[1]).distance);
    _viewGesture = true;
    _pinchZoomingOut = null;
    _panning = false;
  }

  void _updateViewGesture() {
    final points = _touches.values.take(2).toList();
    if (points.length < 2) return;
    final center = (points[0] + points[1]) / 2;
    final distance = math.max(1.0, (points[0] - points[1]).distance);
    var nextZoom = _isInfinite
        ? (_baseZoom * distance / _baseDistance).clamp(kInfiniteMinZoom, kInfiniteMaxZoom).toDouble()
        : (_baseZoom * distance / _baseDistance).clamp(kPagedMinZoom, kPagedMaxZoom).toDouble();
    final intendedZoomOut = nextZoom < _zoom;
    var zoomingOut = intendedZoomOut;
    if (!_isInfinite && _pinchZoomingOut != null && intendedZoomOut != _pinchZoomingOut) {
      _baseZoom = _zoom;
      _baseOffset = _offset;
      _baseCenter = center;
      _baseDistance = distance;
      nextZoom = _zoom;
      zoomingOut = false;
    }
    _pinchZoomingOut = intendedZoomOut;
    final pagePoint = (_baseCenter - _baseOffset) / (_fitScale * _baseZoom);
    setState(() {
      _zoom = nextZoom;
      final nextScale = _fitScale * _zoom;
      var nextOffset = center - pagePoint * nextScale;
      if (zoomingOut) nextOffset = _pagedOffsetForZoomOut(nextOffset, nextZoom);
      _offset = nextOffset;
      if (_isInfinite) {
        _lastScale = nextScale;
        _offset = _clampInfiniteOffset(_offset, nextScale);
      }
    });
  }

  void _cancelActiveGesture() {
    if (_swipePending || _swiping) {
      _endSwipe(cancelled: true);
    }
    if (_drawing) {
      setState(() {
        _drawing = false;
        _points.clear();
        _pressures.clear();
      });
    }
    if (_erasing) {
      _erasing = false;
      _eraseLast = null;
      controller.eraseEnd();
    }
    if (_selecting) {
      if (_selectGesture == 'move' || _selectGesture == 'scale') {
        controller.endSelectionTransform();
      }
      _resetSelectionGesture();
    }
    if (_panning) {
      setState(() => _panning = false);
      _panLast = null;
      _middlePan = false;
      _middleLast = null;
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
      // gesture on the same canvas.
      if (_toolPointer != null && _toolKind != PointerDeviceKind.touch) {
        return;
      }
      _touches[event.pointer] = event.localPosition;
      if (_touches.length >= 2) {
        if (!_viewGesture) _startViewGesture();
        return;
      }
    }
    if (event.kind == PointerDeviceKind.mouse &&
        (event.buttons & kMiddleMouseButton) != 0) {
      _cancelActiveGesture();
      _middlePan = true;
      _middleLast = event.localPosition;
      return;
    }
    if (event.kind == PointerDeviceKind.mouse &&
        (event.buttons & kPrimaryButton) == 0) {
      return;
    }
    if (controller.tool == EditorTool.hand) {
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
    switch (controller.tool) {
      case EditorTool.select:
        _toolPointer = event.pointer;
        _toolKind = event.kind;
        _pointerSelectDown(point);
      case EditorTool.eraser:
        if (!controller.requestDrawingAllowed()) return;
        _toolPointer = event.pointer;
        _toolKind = event.kind;
        _erasing = true;
        _eraseLast = point;
        controller.eraseBegin();
        controller.eraseAt(point);
      case EditorTool.pen:
      case EditorTool.highlighter:
        if (!controller.requestDrawingAllowed()) return;
        _toolPointer = event.pointer;
        _toolKind = event.kind;
        setState(() {
          _drawing = true;
          _drawingHighlighter = controller.tool == EditorTool.highlighter;
          _drawingColor = controller.activeColor;
          _drawingWidth = controller.activeWidth;
          _points
            ..clear()
            ..add(point);
          _pressures
            ..clear()
            ..add(_pressureOf(event));
        });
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
    if (_swipePending || _swiping) {
      if (event.pointer != _swipePointer) return;
      final delta = event.localPosition - _swipeStart;
      if (_swipePending) {
        if (delta.distance < 8) return;
        if (delta.dx.abs() >= delta.dy.abs() * 1.15) {
          _swipePending = false;
          _swiping = true;
        } else {
          _swipePending = false;
          setState(() => _panning = true);
          _panLast = event.localPosition;
          return;
        }
      }
      _swipeSamples.add((dx: delta.dx, time: event.timeStamp));
      while (_swipeSamples.length > 2 &&
          event.timeStamp - _swipeSamples.first.time > const Duration(milliseconds: 120)) {
        _swipeSamples.removeAt(0);
      }
      setState(() => _swipeDx = delta.dx);
      return;
    }
    if (_panning) {
      final last = _panLast;
      if (last != null) _panBy(event.localPosition - last);
      _panLast = event.localPosition;
      return;
    }
    final point = _toPage(event.localPosition);
    switch (controller.tool) {
      case EditorTool.select:
        if (event.pointer != _toolPointer) return;
        _pointerSelectMove(point);
      case EditorTool.eraser:
        if (!_erasing || event.pointer != _toolPointer) return;
        if (_eraseLast == null || (point - _eraseLast!).distance > 2 / _lastScale) {
          _eraseLast = point;
          controller.eraseAt(point);
        }
      case EditorTool.pen:
      case EditorTool.highlighter:
        if (!_drawing || event.pointer != _toolPointer) return;
        setState(() {
          _points.add(point);
          _pressures.add(_pressureOf(event));
        });
      case EditorTool.hand:
        break;
    }
  }

  void _onUp(PointerUpEvent event) {
    if (_middlePan) {
      _middlePan = false;
      _middleLast = null;
      return;
    }
    _touches.remove(event.pointer);
    if (_viewGesture) {
      if (_touches.length < 2) {
        // Keep any remaining touch tracked so a subsequent second finger can
        // start a fresh pinch instead of being treated as a single-finger tool
        // gesture.
        _viewGesture = false;
      }
      return;
    }
    if (_swipePending || _swiping) {
      if (event.pointer == _swipePointer) {
        _swipePending = false;
        _finishSwipe(_toPageDelta(event.localPosition - _swipeStart), event.timeStamp);
      }
      return;
    }
    if (_panning) {
      setState(() => _panning = false);
      _panLast = null;
      return;
    }
    final point = _toPage(event.localPosition);
    switch (controller.tool) {
      case EditorTool.select:
        if (event.pointer != _toolPointer) return;
        _toolPointer = null;
        _toolKind = null;
        _pointerSelectUp(point);
      case EditorTool.eraser:
        if (event.pointer != _toolPointer) return;
        _toolPointer = null;
        _toolKind = null;
        if (_erasing) {
          _erasing = false;
          _eraseLast = null;
          controller.eraseEnd();
        }
      case EditorTool.pen:
      case EditorTool.highlighter:
        if (event.pointer != _toolPointer) return;
        _toolPointer = null;
        _toolKind = null;
        if (!_drawing) return;
        final points = List<Offset>.from(_points);
        final pressures = List<double>.from(_pressures);
        final highlighter = _drawingHighlighter;
        setState(() {
          _drawing = false;
          _points.clear();
          _pressures.clear();
        });
        if (points.isNotEmpty) controller.addStroke(points, pressures, highlighter);
      case EditorTool.hand:
        break;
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
      controller.turnPage(direction);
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
    if (_swipePending || _swiping) {
      _endSwipe(cancelled: true);
      return;
    }
    if (_viewGesture) {
      if (_touches.length < 2) {
        _viewGesture = false;
      }
      return;
    }
    if (_panning) {
      setState(() => _panning = false);
      _panLast = null;
      return;
    }
    if (_toolPointer != null && pointer != _toolPointer) return;
    _toolPointer = null;
    _toolKind = null;
    if (_erasing) {
      _erasing = false;
      _eraseLast = null;
      controller.eraseEnd();
    }
    if (_drawing) {
      setState(() {
        _drawing = false;
        _points.clear();
        _pressures.clear();
      });
    }
    if (_selecting) {
      if (_selectGesture == 'move' || _selectGesture == 'scale') {
        controller.endSelectionTransform();
      }
      _resetSelectionGesture();
    }
  }

  double _pressureOf(PointerEvent event) {
    final pressure = event.pressure;
    if (pressure.isNaN || pressure <= 0) return 1.0;
    return pressure.clamp(0.05, 1.0).toDouble();
  }

  // ---------------------------------------------------------------------------
  // Selection gestures
  // ---------------------------------------------------------------------------

  bool _beginSelectionTransform(Offset point) {
    final bounds = controller.selectionBounds;
    if (bounds == null || controller.readOnly) return false;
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
      setState(() {
        _selecting = true;
        _selectGesture = 'move';
        _selectStart = point;
      });
      return true;
    }
    return false;
  }

  void _pointerSelectDown(Offset point) {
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
  }

  void _pointerSelectMove(Offset point) {
    if (!_selecting) return;
    if (_selectGesture == 'move') {
      final start = _selectStart;
      if (start == null) return;
      controller.updateSelectionTranslation(point - start);
      return;
    }
    if (_selectGesture == 'scale') {
      final startBounds = _scaleStartBounds;
      if (startBounds == null) return;
      controller.updateSelectionScale(_resizedBounds(startBounds, _scaleHandle, point));
      return;
    }
    if (_selectGesture == 'lasso') {
      if (_lasso.isEmpty || (point - _lasso.last).distance > 1.5 / _lastScale) {
        setState(() => _lasso.add(point));
      }
    }
  }

  void _pointerSelectUp(Offset point) {
    if (!_selecting) return;
    if (_selectGesture == 'move' || _selectGesture == 'scale') {
      controller.endSelectionTransform();
      _resetSelectionGesture();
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
          controller.selectByPolygon(polygon, controller.lassoRectangle);
        }
      } else {
        controller.selectAt(point);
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
    required this.document,
    required this.page,
    required this.vector,
    required this.imageTokens,
  });

  final DocumentMeta document;
  final PageModel page;
  final BookVectorPage? vector;
  final List<String> imageTokens;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! _StaticSceneKey) return false;
    if (!identical(document, other.document) ||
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
    identityHashCode(document),
    identityHashCode(page),
    identityHashCode(vector),
    Object.hashAll(imageTokens),
  );
}

class _CanvasPainter extends CustomPainter {
  _CanvasPainter({
    required this.document,
    required this.page,
    required this.isInfinite,
    required this.offset,
    required this.scale,
    required this.swipeDx,
    required this.staticPicture,
    required this.inProgressPoints,
    required this.inProgressPressures,
    required this.inProgressColor,
    required this.inProgressWidth,
    required this.inProgressHighlighter,
    required this.selectionBounds,
    required this.lassoPoints,
    required this.lassoRectangle,
    required this.brushes,
  });

  final DocumentMeta document;
  final PageModel page;
  final bool isInfinite;
  final Offset offset;
  final double scale;
  final double swipeDx;
  final ui.Picture staticPicture;
  final List<Offset> inProgressPoints;
  final List<double> inProgressPressures;
  final Color inProgressColor;
  final double inProgressWidth;
  final bool inProgressHighlighter;
  final Rect? selectionBounds;
  final List<Offset> lassoPoints;
  final bool lassoRectangle;
  final BrushSettings brushes;

  @override
  void paint(Canvas canvas, Size size) {
    if (isInfinite) {
      paintInfiniteBackdrop(canvas, size, page.background, offset, scale);
      canvas.save();
      canvas.clipRect(Offset.zero & size);
      canvas.translate(offset.dx, offset.dy);
      canvas.scale(scale);
      canvas.drawPicture(staticPicture);
      _paintLiveOverlay(canvas);
      canvas.restore();
      return;
    }
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    final pageOffset = Offset(offset.dx + swipeDx * 0.35, offset.dy);
    final rect = Rect.fromLTWH(
      pageOffset.dx,
      pageOffset.dy,
      page.width * scale,
      page.height * scale,
    );
    canvas.drawShadow(Path()..addRect(rect), Colors.black, 12, false);
    canvas.translate(pageOffset.dx, pageOffset.dy);
    canvas.scale(scale);
    canvas.drawPicture(staticPicture);
    _paintLiveOverlay(canvas);
    canvas.restore();
  }

  void _paintLiveOverlay(Canvas canvas) {
    if (inProgressPoints.isNotEmpty) {
      paintStrokeElement(
        canvas,
        points: inProgressPoints,
        pressures: inProgressPressures,
        color: inProgressColor,
        width: inProgressWidth,
        highlighter: inProgressHighlighter,
        opacity: 1,
        curve: brushes.curveFor(inProgressHighlighter),
      );
    }
    _paintSelection(canvas);
  }

  void _paintSelection(Canvas canvas) {
    const accent = Color(0xFFB4692A);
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
  }

  @override
  bool shouldRepaint(covariant _CanvasPainter oldDelegate) => true;
}
