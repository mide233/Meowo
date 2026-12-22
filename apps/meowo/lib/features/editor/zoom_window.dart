import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/theme.dart';
import 'editor_controller.dart';
import 'ink_geometry.dart';
import 'ink_gestures.dart';
import 'ink_smoother.dart';
import 'page_painter.dart';

/// GoodNotes-style magnified writing strip anchored at the bottom of the editor.
///
/// Shares the exact same `InkSmoother`, `BrushKind`, `QuickShape`, swept
/// `eraseSegment`, and `page_painter.dart` rendering stack as `CanvasView`.
class ZoomWindowPanel extends StatefulWidget {
  const ZoomWindowPanel({super.key, required this.controller});

  final EditorController controller;

  @override
  State<ZoomWindowPanel> createState() => _ZoomWindowPanelState();
}

class _ZoomWindowPanelState extends State<ZoomWindowPanel> {
  final _ZoomLiveInk _liveInk = _ZoomLiveInk();
  final InkSmoother _smoother = InkSmoother();
  final List<Offset> _points = [];
  final List<double> _pressures = [];

  int? _activePointer;
  PointerDeviceKind? _activeKind;
  bool _drawing = false;
  bool _erasing = false;
  bool _drawingHighlighter = false;
  BrushKind _drawingBrush = BrushKind.ballpoint;
  Color _drawingColor = AppColors.ink;
  double _drawingWidth = 2.5;
  Offset? _eraseLast;
  Offset? _panLast;

  Timer? _quickShapeTimer;
  List<Offset>? _snappedPoints;
  QuickShapeMatch? _quickShapeMatch;
  Offset? _lastLocal;
  Timer? _autoAdvanceTimer;
  ui.Picture? _staticPicture;
  Object? _staticKey;

  EditorController get controller => widget.controller;

  @override
  void didUpdateWidget(covariant ZoomWindowPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      _quickShapeTimer?.cancel();
      _quickShapeTimer = null;
      _autoAdvanceTimer?.cancel();
      _autoAdvanceTimer = null;
      _activePointer = null;
      _activeKind = null;
      _drawing = false;
      _erasing = false;
      _eraseLast = null;
      _panLast = null;
      _points.clear();
      _pressures.clear();
      _snappedPoints = null;
      _quickShapeMatch = null;
      _lastLocal = null;
      _staticPicture?.dispose();
      _staticPicture = null;
      _staticKey = null;
      _syncLiveInk();
    }
  }

  @override
  void dispose() {
    _quickShapeTimer?.cancel();
    _autoAdvanceTimer?.cancel();
    _staticPicture?.dispose();
    _staticPicture = null;
    _liveInk.dispose();
    super.dispose();
  }

  ui.Picture _staticPictureFor(
    DocumentMeta document,
    PageModel page,
    Map<String, ui.Image> images,
    dynamic raster,
    dynamic rasterTile,
    dynamic vector,
  ) {
    final imageSig = Object.hashAll([
      for (final e in images.entries) Object.hash(e.key, identityHashCode(e.value)),
    ]);
    final revealedTapeIds = controller.revealedTapeIds;
    final revealedSig = Object.hashAllUnordered(revealedTapeIds);
    final key = Object.hash(
      identityHashCode(document.paper),
      identityHashCode(document.brushes),
      identityHashCode(page),
      identityHashCode(raster),
      identityHashCode(rasterTile),
      identityHashCode(vector),
      imageSig,
      controller.readingTheme,
      controller.paperTone,
      revealedSig,
    );
    if (_staticPicture != null && _staticKey == key) return _staticPicture!;
    _staticPicture?.dispose();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    paintPagedContent(
      canvas,
      document: document,
      page: page,
      images: images,
      raster: raster,
      rasterTile: rasterTile,
      vector: vector,
      paintBackground: true,
      paintStrokes: true,
      readingTheme: controller.readingTheme,
      paperTone: controller.paperTone,
      revealedTapeIds: revealedTapeIds,
    );
    _staticPicture = recorder.endRecording();
    _staticKey = key;
    return _staticPicture!;
  }

  void _cancelTimers() {
    _quickShapeTimer?.cancel();
    _quickShapeTimer = null;
    _autoAdvanceTimer?.cancel();
    _autoAdvanceTimer = null;
  }

  double _pressureOf(PointerEvent event) {
    final p = event.pressure;
    if (p.isNaN || p <= 0) return 1.0;
    return p.clamp(0.05, 1.0).toDouble();
  }

  Offset _localToPage(Offset local, Rect box, double scale) {
    return Offset(box.left + local.dx / scale, box.top + local.dy / scale);
  }

  void _syncLiveInk() {
    final active = _snappedPoints ?? _points;
    _liveInk
      ..points = active
      ..pressures = _snappedPoints != null
          ? List<double>.filled(active.length, 1.0)
          : _pressures
      ..color = _drawingColor
      ..width = _drawingWidth
      ..highlighter = _drawingHighlighter
      ..brush = _drawingBrush
      ..eraserCursor = _erasing ? _eraseLast : null
      ..eraserRadius = controller.eraserRadius;
    _liveInk.bump();
  }

  void _trySnapQuickShape() {
    _quickShapeTimer = null;
    if (!mounted || !_drawing || _points.length < 4) return;
    final match = recognizeQuickShapeMatch(
      _points,
      lineOnly: _drawingHighlighter,
    );
    if (match == null || match.points.length < 2) return;
    _quickShapeMatch = match;
    _snappedPoints = match.points;
    _syncLiveInk();
    unawaited(HapticFeedback.selectionClick());
  }

  void _onDown(PointerDownEvent event, Rect box, double scale) {
    if (_activePointer != null) {
      // Never let a stray touch interrupt an active stylus stroke.
      if (event.kind == PointerDeviceKind.touch &&
          _activeKind != PointerDeviceKind.touch) {
        return;
      }
      return;
    }
    _autoAdvanceTimer?.cancel();
    _autoAdvanceTimer = null;

    if (event.kind == PointerDeviceKind.invertedStylus ||
        controller.tool == EditorTool.eraser) {
      if (!controller.requestDrawingAllowed()) return;
      final pt = _localToPage(event.localPosition, box, scale);
      _activePointer = event.pointer;
      _activeKind = event.kind;
      _erasing = true;
      _eraseLast = pt;
      controller.eraseBegin();
      controller.eraseAt(pt);
      _syncLiveInk();
      return;
    }

    if (controller.tool == EditorTool.hand) {
      _activePointer = event.pointer;
      _activeKind = event.kind;
      _panLast = event.localPosition;
      return;
    }

    if (!controller.requestDrawingAllowed()) return;
    final pt = _localToPage(event.localPosition, box, scale);
    final isHighlighter = controller.tool == EditorTool.highlighter;
    _activePointer = event.pointer;
    _activeKind = event.kind;
    _drawing = true;
    _drawingHighlighter = isHighlighter;
    _drawingBrush =
        isHighlighter ? BrushKind.ballpoint : controller.brushState.penBrush;
    _drawingColor = controller.activeColor;
    _drawingWidth = controller.activeWidth;
    _snappedPoints = null;
    _quickShapeMatch = null;
    _lastLocal = event.localPosition;
    _smoother.smoothing = controller.brushState.inkSmoothing;
    _smoother.reset();
    final isNonStylus =
        event.kind == PointerDeviceKind.touch ||
        event.kind == PointerDeviceKind.mouse;
    final first = _smoother.sample(
      pt,
      _pressureOf(event),
      event.timeStamp,
      simulateVelocityPressure:
          !isHighlighter &&
          (_drawingBrush == BrushKind.fountain ||
              _drawingBrush == BrushKind.brush ||
              _drawingBrush == BrushKind.pencil),
      forceVelocityPressure: isNonStylus,
    );
    _points
      ..clear()
      ..add(first.point);
    _pressures
      ..clear()
      ..add(first.pressure);
    _syncLiveInk();
  }

  void _onMove(PointerMoveEvent event, Rect box, double scale, Size pageSize) {
    if (event.pointer != _activePointer) return;
    if (_panLast != null) {
      final delta = (event.localPosition - _panLast!) / math.max(scale, 0.01);
      _panLast = event.localPosition;
      controller.brushState.moveZoomWindowBy(-delta, pageSize: pageSize);
      return;
    }
    final pt = _localToPage(event.localPosition, box, scale);
    if (_erasing) {
      final prev = _eraseLast ?? pt;
      if ((pt - prev).distance > 1.0 / math.max(scale, 0.01)) {
        _eraseLast = pt;
        controller.eraseSegment(prev, pt);
      }
      _syncLiveInk();
      return;
    }
    if (!_drawing) return;
    if (_quickShapeMatch != null) {
      _snappedPoints = refineQuickShape(_quickShapeMatch!, pt);
      _syncLiveInk();
      return;
    }
    final isNonStylus =
        event.kind == PointerDeviceKind.touch ||
        event.kind == PointerDeviceKind.mouse;
    final filtered = _smoother.sample(
      pt,
      _pressureOf(event),
      event.timeStamp,
      simulateVelocityPressure:
          !_drawingHighlighter &&
          (_drawingBrush == BrushKind.fountain ||
              _drawingBrush == BrushKind.brush ||
              _drawingBrush == BrushKind.pencil),
      forceVelocityPressure: isNonStylus,
    );
    _points.add(filtered.point);
    _pressures.add(filtered.pressure);
    if (_lastLocal == null || (event.localPosition - _lastLocal!).distance > 6.0) {
      _lastLocal = event.localPosition;
      _quickShapeTimer?.cancel();
      _quickShapeTimer = Timer(
        const Duration(milliseconds: 420),
        _trySnapQuickShape,
      );
    }
    _syncLiveInk();
  }

  void _onUp(PointerUpEvent event, Rect box, double scale, Size pageSize) {
    if (event.pointer != _activePointer) return;
    _activePointer = null;
    _activeKind = null;
    _panLast = null;
    _quickShapeTimer?.cancel();
    _quickShapeTimer = null;

    if (_erasing) {
      _erasing = false;
      _eraseLast = null;
      _syncLiveInk();
      controller.eraseEnd();
      return;
    }
    if (!_drawing) return;
    final snapped = _snappedPoints;
    final committedPoints = snapped != null
        ? List<Offset>.from(snapped)
        : List<Offset>.from(_points);
    final committedPressures = snapped != null
        ? List<double>.filled(snapped.length, 1.0)
        : List<double>.from(_pressures);
    final highlighter = _drawingHighlighter;
    final brush = _drawingBrush;
    _drawing = false;
    _points.clear();
    _pressures.clear();
    _snappedPoints = null;
    _quickShapeMatch = null;
    _lastLocal = null;
    _syncLiveInk();

    if (committedPoints.isNotEmpty) {
      final processed = postProcessCompletedStroke(
        points: committedPoints,
        pressures: committedPressures,
        highlighter: highlighter,
        brush: brush,
        strokeWidth: _drawingWidth,
        wasQuickShapeSnapped: snapped != null,
        wasRulerSnapped: false,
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
        return;
      }
      controller.addStroke(
        processed.points,
        processed.pressures,
        highlighter,
        brush: brush,
      );
      // Auto-advance if the stroke finished inside the rightmost 22% zone.
      final advanceThresholdX = box.left + box.width * 0.78;
      if (processed.points.last.dx >= advanceThresholdX) {
        _autoAdvanceTimer?.cancel();
        _autoAdvanceTimer = Timer(const Duration(milliseconds: 650), () {
          if (!mounted || controller.isDisposed) return;
          if (!controller.brushState.zoomWindowOpen) return;
          controller.brushState.advanceZoomWindow(pageSize);
        });
      }
    }
  }

  void _onCancel(int pointer) {
    if (pointer != _activePointer) return;
    _activePointer = null;
    _activeKind = null;
    _panLast = null;
    _cancelTimers();
    if (_erasing) {
      _erasing = false;
      _eraseLast = null;
      controller.eraseEnd();
    }
    _drawing = false;
    _points.clear();
    _pressures.clear();
    _snappedPoints = null;
    _quickShapeMatch = null;
    _syncLiveInk();
  }

  Map<String, ui.Image> _resolveImages(PageModel page) {
    final images = <String, ui.Image>{};
    if (page.sourceAssetId != null) {
      final img = controller.assetCache.peek(page.sourceAssetId!);
      if (img != null) images[page.sourceAssetId!] = img;
    }
    for (final layer in page.layers) {
      if (!layer.visible) continue;
      for (final element in layer.elements) {
        if (element is ImageElement && element.assetId.isNotEmpty) {
          final img = controller.assetCache.peek(element.assetId);
          if (img != null) images[element.assetId] = img;
        }
      }
    }
    return images;
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final compact = MediaQuery.sizeOf(context).height < 720;
    final panelHeight = compact ? 184.0 : 256.0;

    return ListenableBuilder(
      listenable: Listenable.merge([controller, controller.brushState]),
      builder: (context, _) {
        final page = controller.page;
        if (page == null) return const SizedBox.shrink();
        final pageSize = Size(page.width, page.height);
        final box = controller.brushState.zoomWindowBox;
        final images = _resolveImages(page);

        return Material(
          key: const ValueKey('zoom-window-panel'),
          elevation: 6,
          color: scheme.surfaceContainerHigh,
          child: SizedBox(
            height: panelHeight,
            child: Column(
              children: [
                Container(
                  height: 36,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    border: Border(
                      top: BorderSide(color: scheme.primary, width: 2),
                      bottom: BorderSide(color: scheme.outlineVariant),
                    ),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.zoom_in_map_outlined, size: 16),
                      const SizedBox(width: 6),
                      Text(
                        l10n.zoomWindow,
                        style: Theme.of(context).textTheme.labelMedium,
                      ),
                      const Spacer(),
                      IconButton(
                        key: const ValueKey('zoom-window-back'),
                        tooltip: l10n.zoomWindowBack,
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                        onPressed: () =>
                            controller.brushState.stepBackZoomWindow(pageSize),
                        icon: const Icon(Icons.chevron_left, size: 20),
                      ),
                      IconButton(
                        key: const ValueKey('zoom-window-advance'),
                        tooltip: l10n.zoomWindowAdvance,
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                        onPressed: () =>
                            controller.brushState.advanceZoomWindow(pageSize),
                        icon: const Icon(Icons.chevron_right, size: 20),
                      ),
                      IconButton(
                        key: const ValueKey('zoom-window-next-line'),
                        tooltip: l10n.zoomWindowNextLine,
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                        onPressed: () =>
                            controller.brushState.nextLineZoomWindow(pageSize),
                        icon: const Icon(Icons.keyboard_return, size: 18),
                      ),
                      IconButton(
                        key: const ValueKey('zoom-window-zoom-out'),
                        tooltip: '-',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 30, minHeight: 34),
                        onPressed: () => controller.brushState.setZoomWindowScale(
                          controller.brushState.zoomWindowScale - 0.5,
                          pageSize: pageSize,
                        ),
                        icon: const Icon(Icons.remove, size: 16),
                      ),
                      Text(
                        '${controller.brushState.zoomWindowScale.toStringAsFixed(1)}×',
                        style: Theme.of(context).textTheme.labelSmall,
                      ),
                      IconButton(
                        key: const ValueKey('zoom-window-zoom-in'),
                        tooltip: '+',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 30, minHeight: 34),
                        onPressed: () => controller.brushState.setZoomWindowScale(
                          controller.brushState.zoomWindowScale + 0.5,
                          pageSize: pageSize,
                        ),
                        icon: const Icon(Icons.add, size: 16),
                      ),
                      IconButton(
                        key: const ValueKey('zoom-window-close'),
                        tooltip: l10n.close,
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                        onPressed: () =>
                            controller.brushState.setZoomWindowOpen(false),
                        icon: const Icon(Icons.close, size: 18),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final viewSize = Size(
                        constraints.maxWidth,
                        constraints.maxHeight,
                      );
                      final requestedScale =
                          controller.brushState.zoomWindowScale;
                      final maxW = math.max(80.0, page.width - 16.0);
                      final maxH = math.max(48.0, page.height - 16.0);
                      // Derive box width & height from the real viewport and
                      // magnification factor so the overview box on CanvasView
                      // always matches the Zoom Window 1:1 on phones, split
                      // panes, and wide landscape tablets alike.
                      var scale = requestedScale;
                      var boxW = viewSize.width / math.max(0.5, scale);
                      var boxH = viewSize.height / math.max(0.5, scale);
                      if (boxW > maxW) {
                        boxW = maxW;
                        scale = viewSize.width / math.max(1.0, boxW);
                        boxH = viewSize.height / math.max(0.5, scale);
                      }
                      if (boxH > maxH) {
                        boxH = maxH;
                        scale = viewSize.height / math.max(1.0, boxH);
                        boxW = (viewSize.width / math.max(0.5, scale))
                            .clamp(80.0, maxW)
                            .toDouble();
                      }
                      final syncedBox = Rect.fromLTWH(
                        box.left.clamp(0.0, math.max(0.0, page.width - boxW)),
                        box.top.clamp(0.0, math.max(0.0, page.height - boxH)),
                        boxW,
                        boxH,
                      );
                      if ((box.width - syncedBox.width).abs() >= 1.0 ||
                          (box.height - syncedBox.height).abs() >= 1.0 ||
                          (box.left - syncedBox.left).abs() >= 1.0 ||
                          (box.top - syncedBox.top).abs() >= 1.0) {
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          if (!mounted || controller.isDisposed) return;
                          controller.brushState.syncZoomWindowGeometry(
                            syncedBox.width,
                            syncedBox.height,
                            pageSize: pageSize,
                          );
                        });
                      }
                      final staticPic = _staticPictureFor(
                        controller.meta,
                        page,
                        images,
                        controller.currentRaster,
                        controller.currentZoomTile,
                        controller.currentVector,
                      );
                      return ClipRect(
                        child: Listener(
                          behavior: HitTestBehavior.opaque,
                          onPointerDown: (e) => _onDown(e, syncedBox, scale),
                          onPointerMove: (e) =>
                              _onMove(e, syncedBox, scale, pageSize),
                          onPointerUp: (e) =>
                              _onUp(e, syncedBox, scale, pageSize),
                          onPointerCancel: (e) => _onCancel(e.pointer),
                          child: CustomPaint(
                            key: const ValueKey('zoom-window-canvas'),
                            size: viewSize,
                            painter: _ZoomWindowPainter(
                              liveInk: _liveInk,
                              document: controller.meta,
                              staticPicture: staticPic,
                              box: syncedBox,
                              scale: scale,
                              accentColor: scheme.primary,
                              darkSurface:
                                  (controller.meta.isBook && !page.isNotePage)
                                  ? controller.readingTheme.isDark
                                  : controller.paperTone.isDark,
                            ),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ZoomLiveInk extends ChangeNotifier {
  List<Offset> points = const [];
  List<double> pressures = const [];
  Color color = AppColors.ink;
  double width = 2.5;
  bool highlighter = false;
  BrushKind brush = BrushKind.ballpoint;
  Offset? eraserCursor;
  double eraserRadius = 14.0;

  void bump() => notifyListeners();
}

class _ZoomWindowPainter extends CustomPainter {
  _ZoomWindowPainter({
    required this.liveInk,
    required this.document,
    required this.staticPicture,
    required this.box,
    required this.scale,
    required this.accentColor,
    this.darkSurface = false,
  }) : super(repaint: liveInk);

  final _ZoomLiveInk liveInk;
  final DocumentMeta document;
  final ui.Picture staticPicture;
  final Rect box;
  final double scale;
  final Color accentColor;
  final bool darkSurface;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(scale);
    canvas.translate(-box.left, -box.top);
    canvas.drawPicture(staticPicture);

    if (liveInk.points.isNotEmpty) {
      paintStrokeElement(
        canvas,
        points: liveInk.points,
        pressures: liveInk.pressures,
        color: liveInk.color,
        width: liveInk.width,
        highlighter: liveInk.highlighter,
        opacity: 1,
        curve: document.brushes.curveFor(liveInk.highlighter),
        brush: liveInk.brush,
        darkSurface: darkSurface,
      );
    }

    if (liveInk.eraserCursor != null) {
      canvas.drawCircle(
        liveInk.eraserCursor!,
        liveInk.eraserRadius,
        Paint()..color = const Color(0x1657534E),
      );
      canvas.drawCircle(
        liveInk.eraserCursor!,
        liveInk.eraserRadius,
        Paint()
          ..color = const Color(0xCC57534E)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5 / math.max(scale, 0.01),
      );
    }
    canvas.restore();

    // Auto-advance zone overlay on the rightmost 22% of the Zoom Window.
    final zoneLeft = size.width * 0.78;
    canvas.drawRect(
      Rect.fromLTRB(zoneLeft, 0, size.width, size.height),
      Paint()..color = accentColor.withValues(alpha: 0.09),
    );
    canvas.drawLine(
      Offset(zoneLeft, 0),
      Offset(zoneLeft, size.height),
      Paint()
        ..color = accentColor.withValues(alpha: 0.45)
        ..strokeWidth = 1.2,
    );
  }

  @override
  bool shouldRepaint(covariant _ZoomWindowPainter oldDelegate) =>
      !identical(staticPicture, oldDelegate.staticPicture) ||
      !identical(document, oldDelegate.document) ||
      box != oldDelegate.box ||
      scale != oldDelegate.scale ||
      accentColor != oldDelegate.accentColor ||
      darkSurface != oldDelegate.darkSurface;
}
