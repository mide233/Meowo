import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/ids.dart';
import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../platform/export_target.dart';
import '../../ui/error_feedback.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import '../../ui/confirm_dialog.dart';
import '../editor/ink_geometry.dart';
import '../editor/ink_smoother.dart';
import '../editor/page_painter.dart';

/// Opens a fast, low-latency hand-drawn sketch pad directly from Memos.
///
/// Reuses Meowo's variable-width ribbon ink engine (`paintStrokeElement`),
/// velocity-simulated pressure (`InkSmoother`), and draw-and-hold `QuickShape`.
/// Exports a crisp 2× Retina PNG into a temporary `meowo-sketch-*` directory
/// returned as a [PickedFile] for immediate attachment staging.
Future<PickedFile?> showMemoSketchSheet(BuildContext context) {
  return showModalBottomSheet<PickedFile>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    enableDrag: false,
    showDragHandle: false,
    builder: (ctx) => const _MemoSketchSheet(),
  );
}

class _SketchStroke {
  const _SketchStroke({
    required this.points,
    required this.pressures,
    required this.color,
    required this.width,
    required this.brush,
  });

  final List<Offset> points;
  final List<double> pressures;
  final Color color;
  final double width;
  final BrushKind brush;
}

class _MemoSketchSheet extends StatefulWidget {
  const _MemoSketchSheet();

  @override
  State<_MemoSketchSheet> createState() => _MemoSketchSheetState();
}

class _MemoSketchSheetState extends State<_MemoSketchSheet> {
  static const List<Color> _palette = [
    Color(0xFF1F2421), // Deep ink
    Color(0xFFB45309), // Warm amber
    Color(0xFF1D4ED8), // Cobalt
    Color(0xFFDC2626), // Crimson
    Color(0xFF15803D), // Forest
  ];
  static const List<double> _widths = [2.2, 3.8, 6.2];

  final List<_SketchStroke> _strokes = [];
  final List<Offset> _livePoints = [];
  final List<double> _livePressures = [];
  final InkSmoother _smoother = InkSmoother();
  final ValueNotifier<int> _paintTick = ValueNotifier<int>(0);

  Color _color = _palette.first;
  double _width = _widths[1];
  BrushKind _brush = BrushKind.fountain;
  int? _activePointer;
  Timer? _quickShapeTimer;
  QuickShapeMatch? _quickShapeMatch;
  List<Offset>? _snappedPoints;
  Offset? _lastLocal;
  Size _canvasSize = const Size(360, 280);
  bool _exporting = false;

  @override
  void dispose() {
    _quickShapeTimer?.cancel();
    _paintTick.dispose();
    super.dispose();
  }

  void _bump() => _paintTick.value++;

  void _trySnapQuickShape() {
    _quickShapeTimer = null;
    if (!mounted || _activePointer == null || _livePoints.length < 4) return;
    final match = recognizeQuickShapeMatch(_livePoints);
    if (match == null || match.points.length < 2) return;
    _quickShapeMatch = match;
    _snappedPoints = match.points;
    _bump();
    unawaited(HapticFeedback.selectionClick());
  }

  void _onDown(PointerDownEvent e) {
    if (_activePointer != null || _exporting) return;
    _activePointer = e.pointer;
    _quickShapeMatch = null;
    _snappedPoints = null;
    _lastLocal = e.localPosition;
    _smoother.reset();
    final isNonStylus =
        e.kind == PointerDeviceKind.touch || e.kind == PointerDeviceKind.mouse;
    final rawP = (e.pressure.isFinite && e.pressure > 0)
        ? e.pressure.clamp(0.05, 1.0).toDouble()
        : 1.0;
    final first = _smoother.sample(
      e.localPosition,
      rawP,
      e.timeStamp,
      simulateVelocityPressure: _brush == BrushKind.fountain,
      forceVelocityPressure: isNonStylus,
    );
    _livePoints
      ..clear()
      ..add(first.point);
    _livePressures
      ..clear()
      ..add(first.pressure);
    _bump();
  }

  void _onMove(PointerMoveEvent e) {
    if (e.pointer != _activePointer) return;
    if (_quickShapeMatch != null) {
      _snappedPoints = refineQuickShape(_quickShapeMatch!, e.localPosition);
      _bump();
      return;
    }
    final isNonStylus =
        e.kind == PointerDeviceKind.touch || e.kind == PointerDeviceKind.mouse;
    final rawP = (e.pressure.isFinite && e.pressure > 0)
        ? e.pressure.clamp(0.05, 1.0).toDouble()
        : 1.0;
    final sample = _smoother.sample(
      e.localPosition,
      rawP,
      e.timeStamp,
      simulateVelocityPressure: _brush == BrushKind.fountain,
      forceVelocityPressure: isNonStylus,
    );
    _livePoints.add(sample.point);
    _livePressures.add(sample.pressure);
    if (_lastLocal == null ||
        (e.localPosition - _lastLocal!).distance > 6.0) {
      _lastLocal = e.localPosition;
      _quickShapeTimer?.cancel();
      _quickShapeTimer = Timer(
        const Duration(milliseconds: 420),
        _trySnapQuickShape,
      );
    }
    _bump();
  }

  void _onUp(PointerUpEvent e) {
    if (e.pointer != _activePointer) return;
    _activePointer = null;
    _quickShapeTimer?.cancel();
    _quickShapeTimer = null;
    final pts = _snappedPoints != null
        ? List<Offset>.from(_snappedPoints!)
        : List<Offset>.from(_livePoints);
    final prs = _snappedPoints != null
        ? List<double>.filled(pts.length, 1.0)
        : List<double>.from(_livePressures);
    _livePoints.clear();
    _livePressures.clear();
    _quickShapeMatch = null;
    _snappedPoints = null;
    if (pts.isNotEmpty) {
      setState(() {
        _strokes.add(
          _SketchStroke(
            points: pts,
            pressures: prs,
            color: _color,
            width: _width,
            brush: _brush,
          ),
        );
      });
    }
    _bump();
  }

  void _onCancel(PointerCancelEvent e) {
    if (e.pointer != _activePointer) return;
    _activePointer = null;
    _quickShapeTimer?.cancel();
    _quickShapeTimer = null;
    _livePoints.clear();
    _livePressures.clear();
    _quickShapeMatch = null;
    _snappedPoints = null;
    _bump();
  }

  Future<void> _exportAndClose() async {
    if (_exporting || _strokes.isEmpty) return;
    setState(() => _exporting = true);
    Directory? dir;
    var delivered = false;
    try {
      const pixelRatio = 2.0;
      final w = math.max(240, (_canvasSize.width * pixelRatio).round());
      final h = math.max(180, (_canvasSize.height * pixelRatio).round());
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      canvas.scale(pixelRatio);
      canvas.drawRect(
        Offset.zero & _canvasSize,
        Paint()..color = const Color(0xFFFFFCF7),
      );
      for (final s in _strokes) {
        paintStrokeElement(
          canvas,
          points: s.points,
          pressures: s.pressures,
          color: s.color,
          width: s.width,
          highlighter: false,
          opacity: 1,
          curve: BrushSettings.defaultCurve,
          brush: s.brush,
        );
      }
      final pic = recorder.endRecording();
      ui.Image? img;
      ByteData? bytes;
      try {
        img = await pic.toImage(w, h);
        bytes = await img.toByteData(format: ui.ImageByteFormat.png);
      } finally {
        img?.dispose();
        pic.dispose();
      }
      if (bytes == null || !mounted) return;
      dir = Directory(
        '${Directory.systemTemp.path}${Platform.pathSeparator}'
        'meowo-sketch-${IdGenerator.next()}',
      );
      await dir.create(recursive: true);
      final name = 'sketch-${DateTime.now().millisecondsSinceEpoch}.png';
      final file = File('${dir.path}${Platform.pathSeparator}$name');
      final rawBytes = bytes.buffer.asUint8List();
      await file.writeAsBytes(rawBytes, flush: true);
      if (!mounted) return;
      delivered = true;
      Navigator.of(context).pop(
        PickedFile(
          path: file.path,
          name: name,
          mime: 'image/png',
          size: rawBytes.length,
        ),
      );
    } catch (error) {
      if (mounted) showPlainErrorSnackBar(context, error);
    } finally {
      if (!delivered && dir != null) {
        try {
          await dir.delete(recursive: true);
        } catch (_) {}
      }
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _requestClose() async {
    if (_exporting) return;
    if (_strokes.isEmpty) {
      Navigator.of(context).pop();
      return;
    }
    final l10n = context.l10n;
    final discard = await showConfirmDialog(
      context,
      title: l10n.memoDiscardTitle,
      content: Text(l10n.memoDiscardBody),
      confirmLabel: l10n.memoDiscard,
      destructive: true,
    );
    if (discard && mounted && !_exporting) {
      Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final media = MediaQuery.sizeOf(context);
    final padHeight = (media.height * 0.42).clamp(240.0, 400.0);

    return PopScope(
      canPop: _strokes.isEmpty && !_exporting,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_exporting && _strokes.isNotEmpty) {
          unawaited(_requestClose());
        }
      },
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          16,
          12,
          16,
          16 + MediaQuery.paddingOf(context).bottom,
        ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                key: const ValueKey('memo-sketch-close'),
                tooltip: l10n.close,
                visualDensity: VisualDensity.compact,
                onPressed: _exporting ? null : () => unawaited(_requestClose()),
                icon: const Icon(Icons.close, size: 20),
              ),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  l10n.memoSketchTitle,
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              IconButton(
                key: const ValueKey('memo-sketch-undo'),
                tooltip: l10n.undo,
                onPressed: _strokes.isEmpty
                    ? null
                    : () {
                        setState(() => _strokes.removeLast());
                        _bump();
                      },
                icon: const Icon(Icons.undo_rounded, size: 20),
              ),
              TextButton(
                key: const ValueKey('memo-sketch-clear'),
                onPressed: _strokes.isEmpty
                    ? null
                    : () {
                        setState(_strokes.clear);
                        _bump();
                      },
                child: Text(l10n.memoSketchClear),
              ),
              const SizedBox(width: 4),
              FilledButton(
                key: const ValueKey('memo-sketch-done'),
                onPressed: (_strokes.isEmpty || _exporting)
                    ? null
                    : _exportAndClose,
                child: Text(l10n.memoSketchDone),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            height: padHeight,
            decoration: BoxDecoration(
              color: const Color(0xFFFFFCF7),
              borderRadius: BorderRadius.circular(MeowoRadius.md),
              border: Border.all(color: scheme.outlineVariant),
            ),
            clipBehavior: Clip.antiAlias,
            child: LayoutBuilder(
              builder: (context, constraints) {
                _canvasSize = Size(constraints.maxWidth, constraints.maxHeight);
                return Listener(
                  key: const ValueKey('memo-sketch-canvas'),
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: _onDown,
                  onPointerMove: _onMove,
                  onPointerUp: _onUp,
                  onPointerCancel: _onCancel,
                  child: CustomPaint(
                    size: _canvasSize,
                    painter: _MemoSketchPainter(
                      repaint: _paintTick,
                      strokes: _strokes,
                      livePoints: () => _snappedPoints ?? _livePoints,
                      livePressures: () => _snappedPoints != null
                          ? List<double>.filled(_snappedPoints!.length, 1.0)
                          : _livePressures,
                      liveColor: () => _color,
                      liveWidth: () => _width,
                      liveBrush: () => _brush,
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          MeowoHorizontalFade(
            fadeColor: MeowoSurface.floatingColor(scheme),
            leadingWidth: 12,
            trailingWidth: 16,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (var idx = 0; idx < _palette.length; idx++)
                    Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Semantics(
                        button: true,
                        selected: _color == _palette[idx],
                        label: [
                          l10n.colorBlack,
                          l10n.colorOrange,
                          l10n.colorBlue,
                          l10n.colorRed,
                          l10n.colorGreen,
                        ][idx],
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => setState(() => _color = _palette[idx]),
                          child: AnimatedContainer(
                            duration: MeowoMotion.reduce(context)
                                ? Duration.zero
                                : MeowoMotion.exitFast,
                            curve: Curves.easeOutCubic,
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: _palette[idx],
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: _color == _palette[idx]
                                    ? scheme.primary
                                    : (scheme.brightness == Brightness.dark
                                          ? Colors.white.withValues(alpha: 0.24)
                                          : scheme.outlineVariant),
                                width: _color == _palette[idx] ? 2.5 : 1,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(width: 6),
                  for (var i = 0; i < _widths.length; i++)
                    Padding(
                      padding: const EdgeInsets.only(left: 5),
                      child: Semantics(
                        button: true,
                        selected: _width == _widths[i],
                        label: '${l10n.strokeWidth} ${i + 1}',
                        child: InkWell(
                          customBorder: const CircleBorder(),
                          onTap: () => setState(() => _width = _widths[i]),
                          child: AnimatedContainer(
                            duration: MeowoMotion.reduce(context)
                                ? Duration.zero
                                : MeowoMotion.exitFast,
                            curve: Curves.easeOutCubic,
                            width: 34,
                            height: 34,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: _width == _widths[i]
                                  ? scheme.primaryContainer
                                  : MeowoSurface.floatingTileColor(scheme),
                              shape: BoxShape.circle,
                            ),
                            child: Container(
                              width: 4 + i * 3.5,
                              height: 4 + i * 3.5,
                              decoration: BoxDecoration(
                                color: _width == _widths[i]
                                    ? scheme.onPrimaryContainer
                                    : scheme.onSurfaceVariant,
                                shape: BoxShape.circle,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  const SizedBox(width: 6),
                  IconButton.filledTonal(
                    tooltip: _brush == BrushKind.fountain
                        ? l10n.brushFountain
                        : l10n.brushBallpoint,
                    style: const ButtonStyle(
                      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                    constraints: const BoxConstraints(
                      minWidth: 38,
                      minHeight: 38,
                    ),
                    padding: EdgeInsets.zero,
                    onPressed: () => setState(() {
                      _brush = _brush == BrushKind.fountain
                          ? BrushKind.ballpoint
                          : BrushKind.fountain;
                    }),
                    icon: MeowoIconSwap(
                      child: Icon(
                        _brush == BrushKind.fountain
                            ? Icons.brush_rounded
                            : Icons.edit_rounded,
                        key: ValueKey(_brush),
                        size: 18,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      ),
    );
  }
}

class _MemoSketchPainter extends CustomPainter {
  _MemoSketchPainter({
    required Listenable repaint,
    required this.strokes,
    required this.livePoints,
    required this.livePressures,
    required this.liveColor,
    required this.liveWidth,
    required this.liveBrush,
  }) : super(repaint: repaint);

  final List<_SketchStroke> strokes;
  final List<Offset> Function() livePoints;
  final List<double> Function() livePressures;
  final Color Function() liveColor;
  final double Function() liveWidth;
  final BrushKind Function() liveBrush;

  @override
  void paint(Canvas canvas, Size size) {
    // Subtle dot grid guide on sketch pad.
    final dotPaint = Paint()..color = const Color(0xFFD6CEC2);
    for (double y = 20; y < size.height; y += 22) {
      for (double x = 20; x < size.width; x += 22) {
        canvas.drawCircle(Offset(x, y), 0.9, dotPaint);
      }
    }
    for (final s in strokes) {
      paintStrokeElement(
        canvas,
        points: s.points,
        pressures: s.pressures,
        color: s.color,
        width: s.width,
        highlighter: false,
        opacity: 1,
        curve: BrushSettings.defaultCurve,
        brush: s.brush,
      );
    }
    final pts = livePoints();
    if (pts.isNotEmpty) {
      paintStrokeElement(
        canvas,
        points: pts,
        pressures: livePressures(),
        color: liveColor(),
        width: liveWidth(),
        highlighter: false,
        opacity: 1,
        curve: BrushSettings.defaultCurve,
        brush: liveBrush(),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MemoSketchPainter oldDelegate) => true;
}
