import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/controls.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import 'ink_geometry.dart';

Future<List<Offset>?> showPressureCurveDialog(
  BuildContext context, {
  required List<Offset> curve,
  required Color color,
  required String title,
}) {
  return showMeowoDialog<List<Offset>>(
    context: context,
    builder: (context) => _PressureCurveDialog(curve: curve, color: color, title: title),
  );
}

class _PressureCurveDialog extends StatefulWidget {
  const _PressureCurveDialog({required this.curve, required this.color, required this.title});
  final List<Offset> curve;
  final Color color;
  final String title;

  @override
  State<_PressureCurveDialog> createState() => _PressureCurveDialogState();
}

class _PressureCurveDialogState extends State<_PressureCurveDialog> {
  static const double _plotPad = 14.0;
  late List<Offset> _points = normalizePressureCurve(widget.curve);
  final FocusNode _chartFocus = FocusNode();
  int _dragging = -1;
  int _focusedPoint = 1;

  Rect _plotRect(Size size) => Rect.fromLTWH(
    _plotPad,
    _plotPad,
    math.max(1.0, size.width - _plotPad * 2),
    math.max(1.0, size.height - _plotPad * 2),
  );

  @override
  void dispose() {
    _chartFocus.dispose();
    super.dispose();
  }

  void _reset() {
    setState(() {
      _points = List<Offset>.from(BrushSettings.defaultCurve);
      _dragging = -1;
      _focusedPoint = 1;
    });
  }

  void _nudgeFocused(double dy) {
    if (_points.isEmpty) return;
    final index = _focusedPoint.clamp(0, _points.length - 1).toInt();
    setState(() {
      final next = List<Offset>.from(_points);
      final point = next[index];
      next[index] = Offset(point.dx, (point.dy + dy).clamp(0.0, 1.0).toDouble());
      _points = next;
    });
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp) {
      _nudgeFocused(0.05);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _nudgeFocused(-0.05);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      setState(
        () => _focusedPoint = (_focusedPoint - 1).clamp(0, _points.length - 1).toInt(),
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      setState(
        () => _focusedPoint = (_focusedPoint + 1).clamp(0, _points.length - 1).toInt(),
      );
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _updatePoint(Offset local, Size size) {
    if (_dragging < 0) return;
    final rect = _plotRect(size);
    final x = ((local.dx - rect.left) / rect.width).clamp(0.0, 1.0).toDouble();
    final y = (1 - (local.dy - rect.top) / rect.height)
        .clamp(0.0, 1.0)
        .toDouble();
    final points = List<Offset>.from(_points);
    final index = _dragging;
    final low = index == 0 ? 0.0 : points[index - 1].dx + 0.02;
    final high = index == points.length - 1 ? 1.0 : points[index + 1].dx - 0.02;
    final nextX = index == 0
        ? 0.0
        : index == points.length - 1
        ? 1.0
        : x.clamp(low, high).toDouble();
    points[index] = Offset(nextX, y);
    setState(() => _points = points);
  }

  void _pickPoint(Offset local, Size size) {
    final rect = _plotRect(size);
    var nearest = -1;
    var best = double.infinity;
    for (var i = 0; i < _points.length; i++) {
      final p = Offset(
        rect.left + _points[i].dx * rect.width,
        rect.top + (1 - _points[i].dy) * rect.height,
      );
      final distance = (p - local).distance;
      if (distance < best) {
        best = distance;
        nearest = i;
      }
    }
    if (best <= 28) {
      setState(() => _dragging = nearest);
    } else if (_dragging != -1) {
      setState(() => _dragging = -1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final focusedIndex = _focusedPoint.clamp(0, _points.length - 1).toInt();
    final focused = _points[focusedIndex];
    String strength(double value) => '${(value * 100).round()}%';
    final valueText = '${focusedIndex + 1}/${_points.length} ${strength(focused.dy)}';
    final increasedText = '${focusedIndex + 1}/${_points.length} ${strength((focused.dy + 0.05).clamp(0.0, 1.0))}';
    final decreasedText = '${focusedIndex + 1}/${_points.length} ${strength((focused.dy - 0.05).clamp(0.0, 1.0))}';
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 12),
      contentPadding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
      actionsPadding: const EdgeInsets.fromLTRB(22, 8, 22, 18),
      title: MeowoDialogHeader(
        icon: Icons.show_chart_rounded,
        title: widget.title,
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(l10n.pressureCurveBody, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
              const SizedBox(height: 14),
              Semantics(
                container: true,
                slider: true,
                label: widget.title,
                value: valueText,
                increasedValue: increasedText,
                decreasedValue: decreasedText,
                onIncrease: () => _nudgeFocused(0.05),
                onDecrease: () => _nudgeFocused(-0.05),
                child: Focus(
                  focusNode: _chartFocus,
                  autofocus: true,
                  onKeyEvent: _handleKey,
                  child: AspectRatio(
                    aspectRatio: 1.7,
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final size = Size(constraints.maxWidth, constraints.maxHeight);
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onPanStart: (details) {
                            _chartFocus.requestFocus();
                            _pickPoint(details.localPosition, size);
                            if (_dragging >= 0) {
                              _focusedPoint = _dragging;
                              _updatePoint(details.localPosition, size);
                            }
                          },
                          onPanUpdate: (details) => _updatePoint(details.localPosition, size),
                          onPanEnd: (_) => setState(() => _dragging = -1),
                          onPanCancel: () => setState(() => _dragging = -1),
                          onTapDown: (details) {
                            _chartFocus.requestFocus();
                            _pickPoint(details.localPosition, size);
                            if (_dragging >= 0) {
                              _focusedPoint = _dragging;
                              _updatePoint(details.localPosition, size);
                            }
                          },
                          onTapUp: (_) => setState(() => _dragging = -1),
                          onTapCancel: () => setState(() => _dragging = -1),
                          child: CustomPaint(
                            size: size,
                            painter: _CurvePainter(
                              points: _points,
                              focusedIndex: focusedIndex,
                              color: widget.color,
                              scheme: scheme,
                              pad: _plotPad,
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 5,
                    ),
                    decoration: BoxDecoration(
                      color: MeowoSurface.floatingTileColor(scheme),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      valueText,
                      style: MeowoType.captionStyle(
                        scheme.onSurfaceVariant,
                        weight: FontWeight.w600,
                        tabularFigures: true,
                      ),
                    ),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: _reset,
                    icon: const Icon(Icons.restart_alt_rounded, size: 16),
                    label: Text(l10n.reset),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            if (ModalRoute.of(context)?.isCurrent ?? false) {
              Navigator.pop(context);
            }
          },
          child: Text(l10n.cancel),
        ),
        FilledButton(
          onPressed: () {
            if (ModalRoute.of(context)?.isCurrent ?? false) {
              Navigator.pop(context, normalizePressureCurve(_points));
            }
          },
          child: Text(l10n.apply),
        ),
      ],
    );
  }
}

class _CurvePainter extends CustomPainter {
  _CurvePainter({
    required this.points,
    required this.focusedIndex,
    required this.color,
    required this.scheme,
    this.pad = 14.0,
  });
  final List<Offset> points;
  final int focusedIndex;
  final Color color;
  final ColorScheme scheme;
  final double pad;

  @override
  void paint(Canvas canvas, Size size) {
    final bg = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(14));
    final isDark = scheme.brightness == Brightness.dark;
    canvas.drawRRect(
      bg,
      Paint()
        ..color = isDark
            ? scheme.surfaceContainer
            : MeowoSurface.blockColor(scheme),
    );
    canvas.drawRRect(
      bg,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = MeowoSurface.dividerColor(scheme),
    );
    final plot = Rect.fromLTWH(
      pad,
      pad,
      math.max(1.0, size.width - pad * 2),
      math.max(1.0, size.height - pad * 2),
    );
    final grid = Paint()
      ..color = scheme.outlineVariant.withValues(alpha: 0.45)
      ..strokeWidth = 1;
    canvas.drawRect(
      plot,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = scheme.outlineVariant.withValues(alpha: 0.35)
        ..strokeWidth = 1,
    );
    for (var i = 1; i < 4; i++) {
      final x = plot.left + plot.width * i / 4;
      final y = plot.top + plot.height * i / 4;
      canvas.drawLine(Offset(x, plot.top), Offset(x, plot.bottom), grid);
      canvas.drawLine(Offset(plot.left, y), Offset(plot.right, y), grid);
    }
    final curveColor =
        (isDark && color.computeLuminance() < 0.25) ? scheme.primary : color;
    final path = Path();
    for (var i = 0; i < points.length; i++) {
      final x = plot.left + points[i].dx * plot.width;
      final y = plot.top + (1 - points[i].dy) * plot.height;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    final stroke = Paint()
      ..color = curveColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, stroke);
    for (var i = 0; i < points.length; i++) {
      final center = Offset(
        plot.left + points[i].dx * plot.width,
        plot.top + (1 - points[i].dy) * plot.height,
      );
      if (i == focusedIndex) {
        canvas.drawCircle(
          center,
          12,
          Paint()
            ..color = scheme.primary.withValues(alpha: 0.28)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5,
        );
      }
      canvas.drawCircle(center, 8, Paint()..color = scheme.surface);
      canvas.drawCircle(center, 8, stroke);
      canvas.drawCircle(center, 3.5, Paint()..color = curveColor);
    }
  }

  @override
  bool shouldRepaint(covariant _CurvePainter oldDelegate) =>
      oldDelegate.points != points ||
      oldDelegate.focusedIndex != focusedIndex ||
      oldDelegate.color != color ||
      oldDelegate.scheme != scheme ||
      oldDelegate.pad != pad;
}
