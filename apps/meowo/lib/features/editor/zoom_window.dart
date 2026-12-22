import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/surfaces.dart';
import '../../ui/theme.dart';
import '../../ui/tokens.dart';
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
  double? _customHeight;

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

    final effectiveTool = controller.effectiveToolForPointer(event.kind);
    if (event.kind == PointerDeviceKind.invertedStylus ||
        effectiveTool == EditorTool.eraser) {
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

    if (effectiveTool == EditorTool.hand) {
      _activePointer = event.pointer;
      _activeKind = event.kind;
      _panLast = event.localPosition;
      return;
    }

    if (!controller.requestDrawingAllowed()) return;
    final pt = _localToPage(event.localPosition, box, scale);
    final isHighlighter = effectiveTool == EditorTool.highlighter;
    _activePointer = event.pointer;
    _activeKind = event.kind;
    _drawing = true;
    _drawingHighlighter = isHighlighter;
    _drawingBrush =
        isHighlighter ? BrushKind.ballpoint : controller.brushState.penBrush;
    _drawingColor = isHighlighter
        ? controller.highlighterColor
        : controller.penColor;
    _drawingWidth = isHighlighter
        ? controller.highlighterWidth
        : controller.penWidth;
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
    if (controller.brushState.quickShape &&
        (_lastLocal == null || (event.localPosition - _lastLocal!).distance > 6.0)) {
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
    final mediaSize = MediaQuery.sizeOf(context);
    final compact = mediaSize.height < 720;
    final wide = mediaSize.width >= 760;
    final minHeight = compact ? 148.0 : 172.0;
    final maxHeight = math.max(minHeight, math.min(360.0, mediaSize.height * 0.44));
    final defaultHeight = compact ? 184.0 : 244.0;
    final panelHeight = (_customHeight ?? defaultHeight)
        .clamp(minHeight, maxHeight)
        .toDouble();

    Widget controlPill({required List<Widget> children}) {
      return Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 2),
        decoration: BoxDecoration(
          color: MeowoSurface.floatingTileColor(scheme),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      );
    }

    Widget pillIcon({
      Key? key,
      required String tooltip,
      required IconData icon,
      double size = 17,
      required VoidCallback? onPressed,
    }) {
      return IconButton(
        key: key,
        tooltip: tooltip,
        visualDensity: VisualDensity.compact,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 30, minHeight: 28),
        onPressed: onPressed,
        icon: Icon(
          icon,
          size: size,
          color: onPressed == null
              ? scheme.onSurface.withValues(alpha: 0.32)
              : scheme.onSurfaceVariant,
        ),
      );
    }

    return ListenableBuilder(
      listenable: Listenable.merge([controller, controller.brushState]),
      builder: (context, _) {
        final page = controller.page;
        if (page == null) return const SizedBox.shrink();
        final pageSize = Size(page.width, page.height);
        final box = controller.brushState.zoomWindowBox;
        final images = _resolveImages(page);
        final zoomScale = controller.brushState.zoomWindowScale;
        final isLight = Theme.of(context).brightness == Brightness.light;

        return Padding(
          padding: EdgeInsets.fromLTRB(
            wide ? 14 : 8,
            0,
            wide ? 14 : 8,
            wide ? 8 : 4,
          ),
          child: Center(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: Container(
                key: const ValueKey('zoom-window-panel'),
                height: panelHeight,
                decoration: BoxDecoration(
                  color: MeowoSurface.floatingColor(scheme).withValues(
                    alpha: isLight ? 0.98 : 0.96,
                  ),
                  borderRadius: BorderRadius.circular(20),
                  border: MeowoSurface.hairlineBorder(context),
                  boxShadow: MeowoSurface.elevatedShadows(
                    context,
                    floating: true,
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Material(
                  type: MaterialType.transparency,
                  child: Column(
                    children: [
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragUpdate: (details) {
                          setState(() {
                            _customHeight = (panelHeight - details.delta.dy)
                                .clamp(minHeight, maxHeight)
                                .toDouble();
                          });
                        },
                        child: Container(
                          key: const ValueKey('zoom-window-resize-handle'),
                          height: 18,
                          width: double.infinity,
                          alignment: Alignment.center,
                          child: Container(
                            width: 36,
                            height: 4,
                            decoration: BoxDecoration(
                              color: scheme.outlineVariant.withValues(
                                alpha: 0.85,
                              ),
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                        ),
                      ),
                      Container(
                        height: 40,
                        padding: const EdgeInsets.fromLTRB(10, 0, 8, 4),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(
                              color: MeowoSurface.dividerColor(scheme),
                              width: 0.8,
                            ),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.zoom_in_map_outlined,
                              size: 16,
                              color: scheme.primary,
                            ),
                            const SizedBox(width: 6),
                            Flexible(
                              child: Text(
                                l10n.zoomWindow,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: MeowoType.labelStyle(
                                  scheme.onSurface,
                                  weight: FontWeight.w600,
                                ),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              flex: 2,
                              child: Align(
                                alignment: AlignmentDirectional.centerEnd,
                                child: MeowoHorizontalFade(
                                  fadeColor: MeowoSurface.floatingColor(scheme),
                                  leadingWidth: 12,
                                  trailingWidth: 12,
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      controlPill(
                                        children: [
                                          pillIcon(
                                            key: const ValueKey(
                                              'zoom-window-back',
                                            ),
                                            tooltip: l10n.zoomWindowBack,
                                            icon: Icons.chevron_left,
                                            size: 19,
                                            onPressed: () {
                                              unawaited(
                                                HapticFeedback.selectionClick(),
                                              );
                                              controller.brushState
                                                  .stepBackZoomWindow(pageSize);
                                            },
                                          ),
                                          pillIcon(
                                            key: const ValueKey(
                                              'zoom-window-advance',
                                            ),
                                            tooltip: l10n.zoomWindowAdvance,
                                            icon: Icons.chevron_right,
                                            size: 19,
                                            onPressed: () {
                                              unawaited(
                                                HapticFeedback.selectionClick(),
                                              );
                                              controller.brushState
                                                  .advanceZoomWindow(pageSize);
                                            },
                                          ),
                                          pillIcon(
                                            key: const ValueKey(
                                              'zoom-window-next-line',
                                            ),
                                            tooltip: l10n.zoomWindowNextLine,
                                            icon: Icons.keyboard_return,
                                            size: 16,
                                            onPressed: () {
                                              unawaited(
                                                HapticFeedback.selectionClick(),
                                              );
                                              controller.brushState
                                                  .nextLineZoomWindow(pageSize);
                                            },
                                          ),
                                        ],
                                      ),
                                      const SizedBox(width: 6),
                                      controlPill(
                                        children: [
                                          pillIcon(
                                            key: const ValueKey(
                                              'zoom-window-zoom-out',
                                            ),
                                            tooltip: '${l10n.zoom} -',
                                            icon: Icons.remove,
                                            size: 16,
                                            onPressed: zoomScale > 1.5
                                                ? () {
                                                    unawaited(
                                                      HapticFeedback.selectionClick(),
                                                    );
                                                    controller.brushState
                                                        .setZoomWindowScale(
                                                          zoomScale - 0.5,
                                                          pageSize: pageSize,
                                                        );
                                                  }
                                                : null,
                                          ),
                                          Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 3,
                                            ),
                                            child: Text(
                                              '${zoomScale.toStringAsFixed(1)}×',
                                              style: MeowoType.captionStyle(
                                                scheme.onSurface,
                                                weight: FontWeight.w600,
                                                tabularFigures: true,
                                              ),
                                            ),
                                          ),
                                          pillIcon(
                                            key: const ValueKey(
                                              'zoom-window-zoom-in',
                                            ),
                                            tooltip: '${l10n.zoom} +',
                                            icon: Icons.add,
                                            size: 16,
                                            onPressed: zoomScale < 6.0
                                                ? () {
                                                    unawaited(
                                                      HapticFeedback.selectionClick(),
                                                    );
                                                    controller.brushState
                                                        .setZoomWindowScale(
                                                          zoomScale + 0.5,
                                                          pageSize: pageSize,
                                                        );
                                                  }
                                                : null,
                                          ),
                                        ],
                                      ),
                                      const SizedBox(width: 4),
                                      IconButton(
                                        key: const ValueKey(
                                          'zoom-window-close',
                                        ),
                                        tooltip: l10n.close,
                                        visualDensity: VisualDensity.compact,
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(
                                          minWidth: 32,
                                          minHeight: 32,
                                        ),
                                        onPressed: () {
                                          unawaited(
                                            HapticFeedback.selectionClick(),
                                          );
                                          controller.brushState
                                              .setZoomWindowOpen(false);
                                        },
                                        icon: Icon(
                                          Icons.close_rounded,
                                          size: 18,
                                          color: scheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                ),
                              ),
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
                              box.left.clamp(
                                0.0,
                                math.max(0.0, page.width - boxW),
                              ),
                              box.top.clamp(
                                0.0,
                                math.max(0.0, page.height - boxH),
                              ),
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
                            );
                            return ClipRect(
                              child: Stack(
                                children: [
                                  Positioned.fill(
                                    child: Listener(
                                      behavior: HitTestBehavior.opaque,
                                      onPointerDown: (e) =>
                                          _onDown(e, syncedBox, scale),
                                      onPointerMove: (e) => _onMove(
                                        e,
                                        syncedBox,
                                        scale,
                                        pageSize,
                                      ),
                                      onPointerUp: (e) =>
                                          _onUp(e, syncedBox, scale, pageSize),
                                      onPointerCancel: (e) =>
                                          _onCancel(e.pointer),
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          RepaintBoundary(
                                            child: CustomPaint(
                                              size: viewSize,
                                              painter: _ZoomStaticPainter(
                                                staticPicture: staticPic,
                                                box: syncedBox,
                                                scale: scale,
                                                accentColor: scheme.primary,
                                              ),
                                            ),
                                          ),
                                          RepaintBoundary(
                                            child: CustomPaint(
                                              key: const ValueKey(
                                                'zoom-window-canvas',
                                              ),
                                              size: viewSize,
                                              painter: _ZoomLiveInkPainter(
                                                liveInk: _liveInk,
                                                document: controller.meta,
                                                box: syncedBox,
                                                scale: scale,
                                                darkSurface:
                                                    (controller.meta.isBook &&
                                                        !page.isNotePage)
                                                    ? controller.readingTheme.isDark
                                                    : controller.paperTone.isDark,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  Positioned(
                                    top: 8,
                                    right: 8,
                                    child: IgnorePointer(
                                      child: Icon(
                                        Icons.keyboard_double_arrow_right_rounded,
                                        size: 16,
                                        color: scheme.primary.withValues(
                                          alpha: 0.42,
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ZoomLiveInk extends ChangeNotifier {
  final IncrementalLiveStroke liveStroke = IncrementalLiveStroke();
  List<Offset> points = const [];
  List<double> pressures = const [];
  Color color = AppColors.ink;
  double width = 2.5;
  bool highlighter = false;
  BrushKind brush = BrushKind.ballpoint;
  Offset? eraserCursor;
  double eraserRadius = 14.0;

  void bump() {
    if (points.isEmpty) liveStroke.reset();
    notifyListeners();
  }
}

class _ZoomStaticPainter extends CustomPainter {
  _ZoomStaticPainter({
    required this.staticPicture,
    required this.box,
    required this.scale,
    required this.accentColor,
  });

  final ui.Picture staticPicture;
  final Rect box;
  final double scale;
  final Color accentColor;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(scale);
    canvas.translate(-box.left, -box.top);
    canvas.drawPicture(staticPicture);
    canvas.restore();

    // Soft auto-advance zone overlay on the rightmost 22% of the Zoom Window.
    final zoneLeft = size.width * 0.78;
    canvas.drawRect(
      Rect.fromLTRB(zoneLeft, 0, size.width, size.height),
      Paint()..color = accentColor.withValues(alpha: 0.055),
    );
    final dashPaint = Paint()
      ..color = accentColor.withValues(alpha: 0.34)
      ..strokeWidth = 1.1;
    const dashLen = 5.0;
    const gapLen = 4.0;
    for (var y = 6.0; y < size.height - 6.0; y += dashLen + gapLen) {
      canvas.drawLine(
        Offset(zoneLeft, y),
        Offset(zoneLeft, math.min(y + dashLen, size.height - 6.0)),
        dashPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ZoomStaticPainter oldDelegate) =>
      !identical(staticPicture, oldDelegate.staticPicture) ||
      box != oldDelegate.box ||
      scale != oldDelegate.scale ||
      accentColor != oldDelegate.accentColor;
}

class _ZoomLiveInkPainter extends CustomPainter {
  _ZoomLiveInkPainter({
    required this.liveInk,
    required this.document,
    required this.box,
    required this.scale,
    this.darkSurface = false,
  }) : super(repaint: liveInk);

  final _ZoomLiveInk liveInk;
  final DocumentMeta document;
  final Rect box;
  final double scale;
  final bool darkSurface;

  @override
  void paint(Canvas canvas, Size size) {
    if (liveInk.points.isEmpty && liveInk.eraserCursor == null) return;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.scale(scale);
    canvas.translate(-box.left, -box.top);

    if (liveInk.points.isNotEmpty) {
      liveInk.liveStroke.paint(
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
        Paint()
          ..color = darkSurface
              ? const Color(0x22F2EFE9)
              : const Color(0x1657534E),
      );
      canvas.drawCircle(
        liveInk.eraserCursor!,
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
  bool shouldRepaint(covariant _ZoomLiveInkPainter oldDelegate) =>
      !identical(liveInk, oldDelegate.liveInk) ||
      !identical(document, oldDelegate.document) ||
      box != oldDelegate.box ||
      scale != oldDelegate.scale ||
      darkSurface != oldDelegate.darkSurface;
}
