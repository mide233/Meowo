import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'snap_guides.dart';

/// Points per millimeter in standard 72-DPI PDF/page coordinates (`72 / 25.4`).
const double kPointsPerMillimeter = 72.0 / 25.4;

/// Immutable geometry of the on-canvas precision straightedge / virtual ruler.
class CanvasRulerState {
  const CanvasRulerState({
    required this.center,
    this.angleRadians = 0.0,
    this.length = 420.0,
    this.thickness = 46.0,
  });

  final Offset center;
  final double angleRadians;
  final double length;
  final double thickness;

  double get halfLength => length * 0.5;
  double get halfThickness => thickness * 0.5;

  /// Unit vector along the ruler's length.
  Offset get axis => Offset(math.cos(angleRadians), math.sin(angleRadians));

  /// Unit vector perpendicular to the ruler (pointing toward the bottom edge).
  Offset get normal => Offset(-math.sin(angleRadians), math.cos(angleRadians));

  CanvasRulerState copyWith({
    Offset? center,
    double? angleRadians,
    double? length,
    double? thickness,
  }) => CanvasRulerState(
    center: center ?? this.center,
    angleRadians: angleRadians ?? this.angleRadians,
    length: length ?? this.length,
    thickness: thickness ?? this.thickness,
  );

  /// Converts a world-space [point] into ruler-local `(along, across)` coordinates.
  Offset toLocal(Offset point) {
    final dx = point.dx - center.dx;
    final dy = point.dy - center.dy;
    final c = math.cos(angleRadians);
    final s = math.sin(angleRadians);
    return Offset(dx * c + dy * s, -dx * s + dy * c);
  }

  /// Converts ruler-local `(along, across)` back to world-space coordinates.
  Offset toWorld(double along, double across) {
    final c = math.cos(angleRadians);
    final s = math.sin(angleRadians);
    return Offset(
      center.dx + along * c - across * s,
      center.dy + along * s + across * c,
    );
  }

  /// True when [point] lies inside the ruler body (for 1-finger drag).
  bool hitTestBody(Offset point, {double margin = 6.0}) {
    final local = toLocal(point);
    return local.dx.abs() <= halfLength + margin &&
        local.dy.abs() <= halfThickness + margin;
  }

  /// Returns `-1` (left end rotate knob), `+1` (right end rotate knob), or `0`.
  int hitTestRotateKnob(Offset point, {required double scale}) {
    final local = toLocal(point);
    final knobOffset = halfLength - 22.0;
    // Cap radius strictly inside halfThickness so edge-drawing near either end
    // of the ruler is never hijacked as a rotation drag at phone fit-scale.
    final radius = math.min(
      18.0 / math.max(scale, 0.25),
      math.max(10.0, halfThickness - 2.0),
    );
    if ((local - Offset(-knobOffset, 0)).distance <= radius) return -1;
    if ((local - Offset(knobOffset, 0)).distance <= radius) return 1;
    return 0;
  }

  /// Display angle normalized into `[-90°, 90°]` (clean straightedge reading).
  double get displayAngleDegrees {
    var deg = (angleRadians * 180.0 / math.pi) % 180.0;
    if (deg > 90.0) deg -= 180.0;
    if (deg <= -90.0) deg += 180.0;
    return deg == -0.0 ? 0.0 : deg;
  }

  /// Projects a drawing point onto the nearest straightedge (`-1` top edge or
  /// `+1` bottom edge) when within [snapMargin] of that edge.
  ///
  /// When [lockedEdgeSign] is non-zero (`-1` or `+1`), the stroke stays locked
  /// to that exact edge until pen-up (so drawing along the ruler feels crisp!).
  ({Offset projected, int edgeSign, bool snapped}) projectDrawingPoint(
    Offset point, {
    int lockedEdgeSign = 0,
    double snapMargin = 14.0,
    double penHalfWidth = 1.5,
  }) {
    final local = toLocal(point);
    if (lockedEdgeSign != 0) {
      final edgeY = lockedEdgeSign * (halfThickness + penHalfWidth);
      return (
        projected: toWorld(local.dx, edgeY),
        edgeSign: lockedEdgeSign,
        snapped: true,
      );
    }
    if (local.dx.abs() > halfLength + snapMargin) {
      return (projected: point, edgeSign: 0, snapped: false);
    }
    final distTop = (local.dy - (-halfThickness)).abs();
    final distBottom = (local.dy - halfThickness).abs();
    if (distTop <= snapMargin && distTop <= distBottom) {
      return (
        projected: toWorld(local.dx, -(halfThickness + penHalfWidth)),
        edgeSign: -1,
        snapped: true,
      );
    }
    if (distBottom <= snapMargin) {
      return (
        projected: toWorld(local.dx, halfThickness + penHalfWidth),
        edgeSign: 1,
        snapped: true,
      );
    }
    return (projected: point, edgeSign: 0, snapped: false);
  }

  /// Snaps raw ruler rotation with 15° or 45° magnetic detents.
  static RotationSnapResult snapAngle(
    double rawRadians, {
    bool strict15Deg = false,
  }) => computeRotationSnap(
    rawRadians,
    strict15Deg: strict15Deg,
    stepDegrees: 15.0,
    thresholdDegrees: 3.2,
  );
}

class _RulerStaticPictureCache {
  double _length = -1;
  double _thickness = -1;
  int _scaleBucket = -1;
  int _accentArgb = 0;
  bool _darkSurface = false;
  ui.Picture? _picture;

  ui.Picture pictureFor({
    required double length,
    required double thickness,
    required double scale,
    required Color accentColor,
    required bool darkSurface,
  }) {
    final safeScale = math.max(scale, 0.01);
    final scaleBucket = (safeScale * 20.0).round().clamp(1, 2000);
    final accentArgb = accentColor.toARGB32();
    final existing = _picture;
    if (existing != null &&
        _length == length &&
        _thickness == thickness &&
        _scaleBucket == scaleBucket &&
        _accentArgb == accentArgb &&
        _darkSurface == darkSurface) {
      return existing;
    }
    if (existing != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => existing.dispose());
    }
    final quantizedScale = scaleBucket / 20.0;
    final invScale = 1.0 / quantizedScale;
    final halfLength = length * 0.5;
    final halfThickness = thickness * 0.5;
    final rect = Rect.fromCenter(
      center: Offset.zero,
      width: length,
      height: thickness,
    );
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(6));

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);

    // Soft elevation shadow.
    canvas.drawRRect(
      rrect.shift(Offset(0, 2.5 * invScale)),
      Paint()
        ..color = Colors.black.withValues(alpha: darkSurface ? 0.34 : 0.14)
        ..maskFilter = MaskFilter.blur(BlurStyle.normal, 4.0 * invScale),
    );

    // Translucent brushed-glass body.
    final bodyColor = darkSurface
        ? const Color(0xD62A2D34)
        : const Color(0xDCF7F4EE);
    canvas.drawRRect(rrect, Paint()..color = bodyColor);

    // Crisp metallic hairline border.
    final borderColor = darkSurface
        ? const Color(0x99CBD5E1)
        : const Color(0x9957534E);
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0 * invScale,
    );

    // Metric millimeter & centimeter graduations along both edges.
    final tickColor = darkSurface
        ? const Color(0xCCE2E8F0)
        : const Color(0xCC3F3A34);
    final tickPaint = Paint()
      ..color = tickColor
      ..strokeWidth = 0.85 * invScale;
    final majorPaint = Paint()
      ..color = tickColor
      ..strokeWidth = 1.25 * invScale;

    final totalMm = (length / kPointsPerMillimeter).floor();
    final halfMm = totalMm ~/ 2;
    for (var mm = -halfMm + 2; mm <= halfMm - 2; mm++) {
      final x = mm * kPointsPerMillimeter;
      if (x.abs() > halfLength - 6) continue;
      final isCm = mm % 10 == 0;
      final isHalfCm = !isCm && mm % 5 == 0;
      final tickLen = isCm ? 11.0 : (isHalfCm ? 7.5 : 4.2);
      final p = isCm ? majorPaint : tickPaint;
      canvas.drawLine(
        Offset(x, -halfThickness),
        Offset(x, -halfThickness + tickLen),
        p,
      );
      canvas.drawLine(
        Offset(x, halfThickness),
        Offset(x, halfThickness - tickLen),
        p,
      );
    }

    // End-cap rotation handle dots (accessible for mouse/stylus rotation).
    final knobX = halfLength - 22.0;
    final knobStroke = Paint()
      ..color = accentColor.withValues(alpha: 0.72)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3 * invScale;
    final knobFill = Paint()..color = accentColor.withValues(alpha: 0.85);
    for (final sign in const [-1.0, 1.0]) {
      final c = Offset(sign * knobX, 0);
      canvas.drawCircle(c, 7.0, knobStroke);
      canvas.drawCircle(c, 2.2, knobFill);
    }

    final recorded = recorder.endRecording();
    _length = length;
    _thickness = thickness;
    _scaleBucket = scaleBucket;
    _accentArgb = accentArgb;
    _darkSurface = darkSurface;
    _picture = recorded;
    return recorded;
  }

  void clear() {
    _picture?.dispose();
    _picture = null;
    _length = -1;
  }
}

final _RulerStaticPictureCache _rulerStaticCache = _RulerStaticPictureCache();

/// Releases the cached static ruler [ui.Picture].
@visibleForTesting
void clearCanvasRulerPictureCache() => _rulerStaticCache.clear();

/// Paints the tactile translucent brushed-glass straightedge with metric ticks,
/// center angle pill, end-cap rotation affordances, and live edge-lock glow.
void paintCanvasRuler(
  Canvas canvas, {
  required CanvasRulerState ruler,
  required double scale,
  required Color accentColor,
  required bool darkSurface,
  int activeEdgeSign = 0,
  double? activeLengthMm,
}) {
  final invScale = 1.0 / math.max(scale, 0.01);
  final staticPicture = _rulerStaticCache.pictureFor(
    length: ruler.length,
    thickness: ruler.thickness,
    scale: scale,
    accentColor: accentColor,
    darkSurface: darkSurface,
  );

  canvas.save();
  canvas.translate(ruler.center.dx, ruler.center.dy);
  canvas.rotate(ruler.angleRadians);

  canvas.drawPicture(staticPicture);

  // Active straightedge magnetic glow when pen is locked onto top/bottom edge.
  if (activeEdgeSign != 0) {
    final edgeY = activeEdgeSign * ruler.halfThickness;
    canvas.drawLine(
      Offset(-ruler.halfLength, edgeY),
      Offset(ruler.halfLength, edgeY),
      Paint()
        ..color = accentColor.withValues(alpha: 0.92)
        ..strokeWidth = 2.4 * invScale
        ..strokeCap = StrokeCap.round,
    );
  }

  final borderColor = darkSurface
      ? const Color(0x99CBD5E1)
      : const Color(0x9957534E);

  // Center angle / stroke-length HUD pill (upright even when flipped past ±90°).
  final flipped = math.cos(ruler.angleRadians) < 0;
  if (flipped) {
    canvas.save();
    canvas.rotate(math.pi);
  }
  final deg = ruler.displayAngleDegrees.round();
  final hudText = (activeLengthMm != null && activeLengthMm > 0.5)
      ? '${(activeLengthMm / 10.0).toStringAsFixed(1)} cm · $deg°'
      : '$deg°';
  final tp = TextPainter(
    text: TextSpan(
      text: hudText,
      style: TextStyle(
        color: darkSurface ? const Color(0xFFF8FAFC) : const Color(0xFF1F1C18),
        fontSize: 10.5,
        fontWeight: FontWeight.w700,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  final pillRect = RRect.fromRectAndRadius(
    Rect.fromCenter(
      center: Offset.zero,
      width: tp.width + 14,
      height: tp.height + 6,
    ),
    const Radius.circular(999),
  );
  canvas.drawRRect(
    pillRect,
    Paint()
      ..color = activeEdgeSign != 0
          ? accentColor.withValues(alpha: 0.22)
          : (darkSurface
                ? const Color(0xCC1B1D22)
                : const Color(0xE6FFFFFF)),
  );
  canvas.drawRRect(
    pillRect,
    Paint()
      ..color = activeEdgeSign != 0
          ? accentColor.withValues(alpha: 0.75)
          : borderColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8 * invScale,
  );
  tp.paint(canvas, Offset(-tp.width * 0.5, -tp.height * 0.5));
  tp.dispose();
  if (flipped) {
    canvas.restore();
  }

  canvas.restore();
}
