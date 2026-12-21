import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import '../../core/models.dart';

/// Builds a single closed filled ribbon [ui.Path] for variable-width strokes
/// (`fountain`, `brush`, `marker`, variable-pressure `ballpoint`/`pencil`).
///
/// Rendering a single closed polygon path reduces GPU draw calls from `O(N)`
/// per stroke (one `drawPath` per segment) down to **1 `drawPath` per stroke**,
/// eliminates round-cap scalloping/beading on Adreno 630 Impeller OpenGLES,
/// and avoids `saveLayer` self-overlap artifacts for translucent ink.
ui.Path buildVariableWidthRibbonPath({
  required int count,
  required ui.Offset Function(int index) pointAt,
  required double Function(int index) pressureAt,
  required double baseWidth,
  required BrushKind brush,
}) {
  final path = ui.Path();
  if (count <= 0 || baseWidth <= 0) return path;

  if (count == 1) {
    final r = math.max(0.35, _radiusFor(baseWidth, pressureAt(0), brush, 0, 1));
    final c = pointAt(0);
    path.addOval(ui.Rect.fromCircle(center: c, radius: r));
    return path;
  }

  // Filter out near-duplicate consecutive samples (< 0.15pt) while preserving
  // start and end anchors so normals never degenerate.
  final pts = <ui.Offset>[];
  final prs = <double>[];
  pts.add(pointAt(0));
  prs.add(pressureAt(0));
  for (var i = 1; i < count - 1; i++) {
    final p = pointAt(i);
    if ((p - pts.last).distanceSquared >= 0.0225) {
      pts.add(p);
      prs.add(pressureAt(i));
    }
  }
  final lastPt = pointAt(count - 1);
  if ((lastPt - pts.last).distanceSquared >= 0.0025 || pts.length == 1) {
    pts.add(lastPt);
    prs.add(pressureAt(count - 1));
  } else {
    prs[prs.length - 1] = pressureAt(count - 1);
  }

  if (pts.length == 1 || (pts.length == 2 && (pts[1] - pts[0]).distance < 0.05)) {
    final r = math.max(0.35, _radiusFor(baseWidth, prs.first, brush, 0, 1));
    path.addOval(ui.Rect.fromCircle(center: pts.first, radius: r));
    return path;
  }

  // Smooth the polyline via quadratic midpoint subdivision so sharp digitizer
  // corners become fluid curves without allocating extra Path objects.
  final spinePts = <ui.Offset>[];
  final spinePrs = <double>[];
  spinePts.add(pts.first);
  spinePrs.add(prs.first);
  for (var i = 1; i < pts.length - 1; i++) {
    final prev = pts[i - 1];
    final curr = pts[i];
    final next = pts[i + 1];
    final m0 = ui.Offset((prev.dx + curr.dx) * 0.5, (prev.dy + curr.dy) * 0.5);
    final m1 = ui.Offset((curr.dx + next.dx) * 0.5, (curr.dy + next.dy) * 0.5);
    final p0 = (prs[i - 1] + prs[i]) * 0.5;
    final p1 = (prs[i] + prs[i + 1]) * 0.5;
    // Emit 2 subdivisions along the quadratic curve m0 -> curr -> m1.
    spinePts.add(_quadAt(m0, curr, m1, 0.33));
    spinePrs.add(p0 + (p1 - p0) * 0.33);
    spinePts.add(_quadAt(m0, curr, m1, 0.72));
    spinePrs.add(p0 + (p1 - p0) * 0.72);
  }
  spinePts.add(pts.last);
  spinePrs.add(prs.last);

  final n = spinePts.length;
  final left = List<ui.Offset>.filled(n, ui.Offset.zero);
  final right = List<ui.Offset>.filled(n, ui.Offset.zero);
  final radii = List<double>.filled(n, 1.0);

  // Chisel nib unit vector (~35 deg) for anisotropic marker calligraphy.
  const double chiselCos = 0.8191520442889918;
  const double chiselSin = 0.573576436351046;

  var prevTx = 1.0;
  var prevTy = 0.0;
  for (var i = 0; i < n; i++) {
    double dx, dy;
    if (i == 0) {
      dx = spinePts[1].dx - spinePts[0].dx;
      dy = spinePts[1].dy - spinePts[0].dy;
    } else if (i == n - 1) {
      dx = spinePts[n - 1].dx - spinePts[n - 2].dx;
      dy = spinePts[n - 1].dy - spinePts[n - 2].dy;
    } else {
      dx = spinePts[i + 1].dx - spinePts[i - 1].dx;
      dy = spinePts[i + 1].dy - spinePts[i - 1].dy;
    }
    final len = math.sqrt(dx * dx + dy * dy);
    final double tx, ty;
    if (len > 1e-5) {
      tx = dx / len;
      ty = dy / len;
      prevTx = tx;
      prevTy = ty;
    } else {
      tx = prevTx;
      ty = prevTy;
    }
    // Left perpendicular normal (-ty, tx).
    final nx = -ty;
    final ny = tx;

    var r = _radiusFor(baseWidth, spinePrs[i], brush, i, n);
    if (brush == BrushKind.marker) {
      // Broad when moving perpendicular to chisel edge, thin along chisel axis.
      final cross = (tx * chiselSin - ty * chiselCos).abs();
      r *= (0.36 + 0.92 * cross);
    }
    r = math.max(0.30, r);
    radii[i] = r;

    final p = spinePts[i];
    left[i] = ui.Offset(p.dx + nx * r, p.dy + ny * r);
    right[i] = ui.Offset(p.dx - nx * r, p.dy - ny * r);
  }

  // Forward along left edge.
  path.moveTo(left[0].dx, left[0].dy);
  for (var i = 1; i < n; i++) {
    path.lineTo(left[i].dx, left[i].dy);
  }

  // Rounded semicircular end cap around spinePts.last.
  _appendCap(
    path,
    center: spinePts.last,
    from: left.last,
    to: right.last,
    radius: radii.last,
  );

  // Backward along right edge.
  for (var i = n - 2; i >= 0; i--) {
    path.lineTo(right[i].dx, right[i].dy);
  }

  // Rounded semicircular start cap around spinePts.first.
  _appendCap(
    path,
    center: spinePts.first,
    from: right.first,
    to: left.first,
    radius: radii.first,
  );

  path.close();
  return path;
}

double _radiusFor(
  double baseWidth,
  double pressure,
  BrushKind brush,
  int index,
  int count,
) {
  final p = pressure.clamp(0.05, 1.0).toDouble();
  var taper = 1.0;
  if (count >= 6 &&
      (brush == BrushKind.fountain || brush == BrushKind.brush)) {
    final edge = math.min(index, count - 1 - index).toDouble();
    if (edge < 3.0) {
      final minTaper = brush == BrushKind.brush ? 0.30 : 0.42;
      taper = minTaper + (1.0 - minTaper) * (edge / 3.0);
    }
  }
  final double w = switch (brush) {
    BrushKind.fountain => baseWidth * (0.38 + p * 0.98) * taper,
    BrushKind.brush => baseWidth * (0.24 + p * 1.48) * taper,
    BrushKind.marker => baseWidth * (0.95 + p * 0.45),
    BrushKind.pencil => baseWidth * (0.45 + p * 0.80),
    BrushKind.ballpoint || BrushKind.dashed => baseWidth * (0.45 + p * 0.85),
  };
  return w * 0.5;
}

ui.Offset _quadAt(ui.Offset a, ui.Offset b, ui.Offset c, double t) {
  final u = 1.0 - t;
  return ui.Offset(
    u * u * a.dx + 2 * u * t * b.dx + t * t * c.dx,
    u * u * a.dy + 2 * u * t * b.dy + t * t * c.dy,
  );
}

void _appendCap(
  ui.Path path, {
  required ui.Offset center,
  required ui.Offset from,
  required ui.Offset to,
  required double radius,
}) {
  final a0 = math.atan2(from.dy - center.dy, from.dx - center.dx);
  var a1 = math.atan2(to.dy - center.dy, to.dx - center.dx);
  // Sweep across the exterior (+PI direction).
  var delta = a1 - a0;
  while (delta <= -math.pi) {
    delta += math.pi * 2;
  }
  while (delta > math.pi) {
    delta -= math.pi * 2;
  }
  // Flip if sweep is near zero or backwards.
  final sweep = delta < 0 ? delta : (delta > 0 ? delta - math.pi * 2 : -math.pi);
  const steps = 4;
  for (var s = 1; s < steps; s++) {
    final angle = a0 + sweep * (s / steps);
    path.lineTo(
      center.dx + math.cos(angle) * radius,
      center.dy + math.sin(angle) * radius,
    );
  }
  path.lineTo(to.dx, to.dy);
}

/// Generates and caches a tiny 64x64 procedural graphite paper-grain mask
/// (`ui.Image`) so [BrushKind.pencil] strokes have authentic tactile texture
/// with zero bundled asset weight and zero per-frame allocations.
abstract final class PencilGrainCache {
  static ui.Image? _grainImage;
  static bool _building = false;
  static final Map<int, ui.ImageShader> _shaders = {};

  /// Returns a tinted graphite [ui.ImageShader] when ready, or kicks off an
  /// async 1-time 64x64 texture bake and returns null on the very first frame.
  static ui.ImageShader? shaderFor(ui.Color color) {
    final img = _grainImage;
    if (img == null) {
      _ensureBaked();
      return null;
    }
    return _shaders.putIfAbsent(
      color.toARGB32(),
      () => ui.ImageShader(
        img,
        ui.TileMode.repeated,
        ui.TileMode.repeated,
        Float64List.fromList(const [
          0.55, 0, 0, 0,
          0, 0.55, 0, 0,
          0, 0, 1, 0,
          0, 0, 0, 1,
        ]),
      ),
    );
  }

  static void _ensureBaked() {
    if (_building || _grainImage != null) return;
    _building = true;
    const size = 64;
    final rgba = Uint8List(size * size * 4);
    var seed = 0x5A17C3E1;
    for (var y = 0; y < size; y++) {
      for (var x = 0; x < size; x++) {
        // Deterministic LCG + subtle diagonal paper weave.
        seed = (seed * 1664525 + 1013904223) & 0xFFFFFFFF;
        final noise = ((seed >> 16) & 0xFF) / 255.0;
        final weave =
            0.5 +
            0.25 * math.sin((x + y * 0.5) * 0.85) +
            0.25 * math.cos((x * 0.6 - y) * 0.95);
        final combined = (noise * 0.68 + weave * 0.32).clamp(0.0, 1.0);
        // Sculpted graphite alpha: crisp dark speckles + fine tooth gaps.
        final alpha = combined < 0.28
            ? 55
            : (55 + ((combined - 0.28) / 0.72) * 195).round().clamp(55, 250);
        final idx = (y * size + x) * 4;
        rgba[idx] = 255;
        rgba[idx + 1] = 255;
        rgba[idx + 2] = 255;
        rgba[idx + 3] = alpha;
      }
    }
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      rgba,
      size,
      size,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    unawaited(
      completer.future.then((image) {
        _grainImage = image;
        _building = false;
      }),
    );
  }
}
