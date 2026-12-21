import 'dart:ui' as ui;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';

class _ScratchStroke {
  _ScratchStroke({required this.colorIndex, required this.width});

  final int colorIndex;
  final double width;
  final List<Offset> points = <Offset>[];
  Path? cachedPath;

  Path buildPath() {
    final path = Path();
    if (points.isEmpty) return path;
    path.moveTo(points.first.dx, points.first.dy);
    for (var i = 1; i < points.length - 1; i++) {
      final p0 = points[i];
      final p1 = points[i + 1];
      path.quadraticBezierTo(
        p0.dx,
        p0.dy,
        (p0.dx + p1.dx) * 0.5,
        (p0.dy + p1.dy) * 0.5,
      );
    }
    if (points.length > 1) {
      path.lineTo(points.last.dx, points.last.dy);
    }
    return path;
  }

  void finalizePath() {
    if (points.length > 1) {
      cachedPath = buildPath();
    }
  }
}

/// Immediately wins the gesture arena for single-pointer drawing so vertical
/// ink strokes never trigger parent `ListView` scrolling, while cleanly
/// discarding canceled pointers (e.g. palm rejection or edge-back gesture).
class _ImmediateDrawGestureRecognizer extends OneSequenceGestureRecognizer {
  _ImmediateDrawGestureRecognizer({
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    required this.onCancel,
  });

  final ValueChanged<Offset> onStart;
  final ValueChanged<Offset> onUpdate;
  final VoidCallback onEnd;
  final VoidCallback onCancel;

  int? _activePointer;

  @override
  String get debugDescription => 'immediateDraw';

  @override
  void addAllowedPointer(PointerDownEvent event) {
    if (_activePointer != null) return;
    _activePointer = event.pointer;
    startTrackingPointer(event.pointer, event.transform);
    resolve(GestureDisposition.accepted);
    onStart(event.localPosition);
  }

  @override
  void handleEvent(PointerEvent event) {
    if (event.pointer != _activePointer) return;
    if (event is PointerMoveEvent) {
      onUpdate(event.localPosition);
    } else if (event is PointerUpEvent) {
      stopTrackingPointer(event.pointer);
      _activePointer = null;
      onEnd();
    } else if (event is PointerCancelEvent) {
      stopTrackingPointer(event.pointer);
      _activePointer = null;
      onCancel();
    }
  }

  @override
  void didStopTrackingLastPointer(int pointer) {}

  @override
  void dispose() {
    _activePointer = null;
    super.dispose();
  }
}

/// Collapsible 120Hz ephemeral ink scratchpad for active recall during
/// flashcard review.
///
/// Uses a [ValueNotifier] repaint trigger inside a [RepaintBoundary] with
/// cached committed stroke [Path]s and a static dot-grid layer so drawing runs
/// at full refresh rate with zero widget rebuilds, adapts live to Light/Dark
/// theme contrast, never touches disk, and clears whenever [turnKey] changes.
class StudyScratchpad extends StatefulWidget {
  const StudyScratchpad({
    super.key,
    required this.turnKey,
    this.height = 196,
  });

  /// Monotonic identity for the current card turn (e.g. `'<cardId>#<turn>'`).
  /// Whenever [turnKey] changes, all scratchpad ink is automatically cleared.
  final String turnKey;
  final double height;

  @override
  State<StudyScratchpad> createState() => StudyScratchpadState();
}

class StudyScratchpadState extends State<StudyScratchpad> {
  final List<_ScratchStroke> _strokes = <_ScratchStroke>[];
  _ScratchStroke? _activeStroke;
  final ValueNotifier<int> _repaintTick = ValueNotifier<int>(0);
  int _colorIndex = 0;

  /// Number of committed + in-progress strokes currently on the scratchpad.
  int get strokeCount => _strokes.length + (_activeStroke == null ? 0 : 1);

  /// Brightness-calibrated ink palette guaranteeing >= 3.5:1 non-text contrast
  /// in both Light and Dark themes.
  static List<Color> paletteFor(ColorScheme scheme) {
    if (scheme.brightness == Brightness.dark) {
      return <Color>[
        scheme.onSurface,
        const Color(0xFFF08A62), // Warm terracotta (5.6:1 on dark block)
        const Color(0xFF5CD690), // Vivid emerald (7.7:1 on dark block)
      ];
    }
    return <Color>[
      scheme.onSurface,
      const Color(0xFFC85A32), // Warm terracotta
      const Color(0xFF2E7D52), // Forest emerald
    ];
  }

  @override
  void didUpdateWidget(covariant StudyScratchpad oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.turnKey != widget.turnKey) {
      _clearStrokes(notifyState: false);
    }
  }

  @override
  void dispose() {
    _repaintTick.dispose();
    super.dispose();
  }

  void _clearStrokes({bool notifyState = true}) {
    _strokes.clear();
    _activeStroke = null;
    _repaintTick.value++;
    if (notifyState && mounted) {
      setState(() {});
    }
  }

  void _undo() {
    if (_activeStroke != null) {
      _activeStroke = null;
    } else if (_strokes.isNotEmpty) {
      _strokes.removeLast();
    } else {
      return;
    }
    _repaintTick.value++;
    setState(() {});
  }

  void _handleStart(Offset localPosition) {
    final wasEmpty = _strokes.isEmpty && _activeStroke == null;
    final stroke = _ScratchStroke(
      colorIndex: _colorIndex.clamp(0, 2),
      width: 2.6,
    )..points.add(localPosition);
    _activeStroke = stroke;
    _repaintTick.value++;
    if (wasEmpty && mounted) {
      // One-time rebuild only to hide the placeholder watermark and enable Undo/Clear.
      setState(() {});
    }
  }

  void _handleUpdate(Offset localPosition) {
    final active = _activeStroke;
    if (active == null) return;
    if (active.points.isNotEmpty &&
        (active.points.last - localPosition).distanceSquared < 1.5) {
      return;
    }
    if (active.points.length >= 2400) return;
    active.points.add(localPosition);
    _repaintTick.value++;
  }

  void _handleEnd() {
    final active = _activeStroke;
    if (active == null) return;
    active.finalizePath();
    if (_strokes.length >= 200) {
      _strokes.removeAt(0);
    }
    _strokes.add(active);
    _activeStroke = null;
    _repaintTick.value++;
  }

  void _handleCancel() {
    if (_activeStroke == null) return;
    _activeStroke = null;
    _repaintTick.value++;
    if (_strokes.isEmpty && mounted) {
      setState(() {});
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final colors = paletteFor(scheme);
    final hasInk = _strokes.isNotEmpty || _activeStroke != null;
    final colorNames = <String>[
      '${l10n.studyScratchpad} 1',
      '${l10n.studyScratchpad} 2',
      '${l10n.studyScratchpad} 3',
    ];

    return Container(
      key: const ValueKey('study-scratchpad'),
      decoration: BoxDecoration(
        color: MeowoSurface.blockColor(scheme),
        borderRadius: BorderRadius.circular(MeowoRadius.md),
        border: Border.all(
          color: MeowoSurface.dividerColor(scheme),
          width: 0.9,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 4, 8, 4),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 4,
              runSpacing: 2,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.draw_outlined,
                      size: 15,
                      color: scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        l10n.studyScratchpad,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.labelMedium
                            ?.copyWith(
                              color: scheme.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                      ),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < colors.length; i++)
                      Semantics(
                        button: true,
                        selected: _colorIndex == i,
                        label: colorNames[i],
                        child: Tooltip(
                          message: colorNames[i],
                          excludeFromSemantics: true,
                          child: InkWell(
                            key: ValueKey('study-scratchpad-color-$i'),
                            customBorder: const CircleBorder(),
                            onTap: () => setState(() => _colorIndex = i),
                            child: SizedBox(
                              width: 40,
                              height: 40,
                              child: Center(
                                child: Container(
                                  width: 24,
                                  height: 24,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    border: _colorIndex == i
                                        ? Border.all(
                                            color: scheme.primary,
                                            width: 2,
                                          )
                                        : null,
                                  ),
                                  child: Container(
                                    width: 14,
                                    height: 14,
                                    decoration: BoxDecoration(
                                      color: colors[i],
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      key: const ValueKey('study-scratchpad-undo'),
                      tooltip: l10n.undo,
                      constraints: const BoxConstraints(
                        minWidth: 40,
                        minHeight: 40,
                      ),
                      iconSize: 18,
                      onPressed: hasInk ? _undo : null,
                      icon: const Icon(Icons.undo_rounded),
                    ),
                    TextButton(
                      key: const ValueKey('study-scratchpad-clear'),
                      style: TextButton.styleFrom(
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        minimumSize: const Size(40, 40),
                      ),
                      onPressed: hasInk ? _clearStrokes : null,
                      child: Text(l10n.studyScratchpadClear),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Divider(
            height: 1,
            thickness: 0.7,
            color: MeowoSurface.dividerColor(scheme),
          ),
          ClipRRect(
            borderRadius: const BorderRadius.vertical(
              bottom: Radius.circular(MeowoRadius.md - 1),
            ),
            child: SizedBox(
              height: widget.height,
              width: double.infinity,
              child: RawGestureDetector(
                behavior: HitTestBehavior.opaque,
                gestures: <Type, GestureRecognizerFactory>{
                  _ImmediateDrawGestureRecognizer:
                      GestureRecognizerFactoryWithHandlers<
                        _ImmediateDrawGestureRecognizer
                      >(
                        () => _ImmediateDrawGestureRecognizer(
                          onStart: _handleStart,
                          onUpdate: _handleUpdate,
                          onEnd: _handleEnd,
                          onCancel: _handleCancel,
                        ),
                        (_) {},
                      ),
                },
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    RepaintBoundary(
                      child: CustomPaint(
                        painter: _DotGridPainter(
                          dotColor: scheme.onSurfaceVariant.withValues(
                            alpha: 0.14,
                          ),
                        ),
                      ),
                    ),
                    if (!hasInk)
                      Center(
                        child: IgnorePointer(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 16),
                            child: Text(
                              l10n.studyScratchpadHint,
                              textAlign: TextAlign.center,
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(
                                    color: scheme.onSurfaceVariant.withValues(
                                      alpha: 0.55,
                                    ),
                                  ),
                            ),
                          ),
                        ),
                      ),
                    RepaintBoundary(
                      child: CustomPaint(
                        key: const ValueKey('study-scratchpad-canvas'),
                        painter: _ScratchpadInkPainter(
                          strokes: _strokes,
                          activeStrokeGetter: () => _activeStroke,
                          palette: colors,
                          repaint: _repaintTick,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _DotGridPainter extends CustomPainter {
  const _DotGridPainter({required this.dotColor});

  final Color dotColor;

  @override
  void paint(Canvas canvas, Size size) {
    final points = <Offset>[];
    const step = 20.0;
    for (var y = step; y < size.height; y += step) {
      for (var x = step; x < size.width; x += step) {
        points.add(Offset(x, y));
      }
    }
    if (points.isEmpty) return;
    canvas.drawPoints(
      ui.PointMode.points,
      points,
      Paint()
        ..color = dotColor
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _DotGridPainter oldDelegate) =>
      oldDelegate.dotColor != dotColor;
}

class _ScratchpadInkPainter extends CustomPainter {
  _ScratchpadInkPainter({
    required this.strokes,
    required this.activeStrokeGetter,
    required this.palette,
    required super.repaint,
  });

  final List<_ScratchStroke> strokes;
  final _ScratchStroke? Function() activeStrokeGetter;
  final List<Color> palette;

  @override
  void paint(Canvas canvas, Size size) {
    void drawStroke(_ScratchStroke s) {
      if (s.points.isEmpty) return;
      final color = palette[s.colorIndex.clamp(0, palette.length - 1)];
      final paint = Paint()
        ..color = color
        ..strokeWidth = s.width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      if (s.points.length == 1) {
        canvas.drawCircle(
          s.points.first,
          s.width * 0.5,
          paint..style = PaintingStyle.fill,
        );
        return;
      }
      canvas.drawPath(s.cachedPath ?? s.buildPath(), paint);
    }

    for (final s in strokes) {
      drawStroke(s);
    }
    final active = activeStrokeGetter();
    if (active != null) {
      drawStroke(active);
    }
  }

  @override
  bool shouldRepaint(covariant _ScratchpadInkPainter oldDelegate) =>
      oldDelegate.palette != palette;
}
