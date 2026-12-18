import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import 'ink_geometry.dart';

Future<List<Offset>?> showPressureCurveDialog(
  BuildContext context, {
  required List<Offset> curve,
  required Color color,
  required String title,
}) {
  return showDialog<List<Offset>>(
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
  late List<Offset> _points = normalizePressureCurve(widget.curve);
  int _dragging = -1;

  void _reset() {
    setState(() {
      _points = List<Offset>.from(BrushSettings.defaultCurve);
      _dragging = -1;
    });
  }

  void _updatePoint(Offset local, Size size) {
    if (_dragging < 0) return;
    final x = (local.dx / size.width).clamp(0.0, 1.0).toDouble();
    final y = (1 - local.dy / size.height).clamp(0.0, 1.0).toDouble();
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
    var nearest = -1;
    var best = double.infinity;
    for (var i = 0; i < _points.length; i++) {
      final p = Offset(_points[i].dx * size.width, (1 - _points[i].dy) * size.height);
      final distance = (p - local).distance;
      if (distance < best) {
        best = distance;
        nearest = i;
      }
    }
    if (best <= 28) {
      setState(() => _dragging = nearest);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(l10n.pressureCurveBody, style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 13)),
            const SizedBox(height: 14),
            AspectRatio(
              aspectRatio: 1.7,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final size = Size(constraints.maxWidth, constraints.maxHeight);
                  return GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onPanStart: (details) {
                      _pickPoint(details.localPosition, size);
                      if (_dragging >= 0) _updatePoint(details.localPosition, size);
                    },
                    onPanUpdate: (details) => _updatePoint(details.localPosition, size),
                    onPanEnd: (_) => setState(() => _dragging = -1),
                    onTapDown: (details) {
                      _pickPoint(details.localPosition, size);
                      if (_dragging >= 0) _updatePoint(details.localPosition, size);
                    },
                    child: CustomPaint(
                      size: size,
                      painter: _CurvePainter(points: _points, color: widget.color, scheme: scheme),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 14),
            Align(
              alignment: Alignment.centerRight,
              child: TextButton(onPressed: _reset, child: Text(l10n.reset)),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(
          onPressed: () => Navigator.pop(context, normalizePressureCurve(_points)),
          child: Text(l10n.apply),
        ),
      ],
    );
  }
}

class _CurvePainter extends CustomPainter {
  _CurvePainter({required this.points, required this.color, required this.scheme});
  final List<Offset> points;
  final Color color;
  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    final bg = RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(14));
    canvas.drawRRect(bg, Paint()..color = scheme.surfaceContainerLowest);
    canvas.drawRRect(
      bg,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = scheme.outlineVariant,
    );
    final grid = Paint()
      ..color = scheme.outlineVariant.withValues(alpha: 0.5)
      ..strokeWidth = 1;
    for (var i = 1; i < 4; i++) {
      final x = size.width * i / 4;
      final y = size.height * i / 4;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), grid);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), grid);
    }
    final path = Path();
    for (var i = 0; i < points.length; i++) {
      final x = points[i].dx * size.width;
      final y = (1 - points[i].dy) * size.height;
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, stroke);
    for (var i = 0; i < points.length; i++) {
      final center = Offset(points[i].dx * size.width, (1 - points[i].dy) * size.height);
      canvas.drawCircle(center, 8, Paint()..color = scheme.surface);
      canvas.drawCircle(center, 8, stroke);
      canvas.drawCircle(center, 3.5, Paint()..color = color);
    }
  }

  @override
  bool shouldRepaint(covariant _CurvePainter oldDelegate) =>
      oldDelegate.points != points || oldDelegate.color != color || oldDelegate.scheme != scheme;
}
