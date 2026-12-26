import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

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
    } else if (brush == BrushKind.fountain) {
      // Subtle calligraphic nib-angle modulation so downstrokes read richer.
      final cross = (tx * chiselSin - ty * chiselCos).abs();
      r *= (0.72 + 0.36 * cross);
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
    if (edge < 4.0) {
      final minTaper = brush == BrushKind.brush ? 0.24 : 0.25;
      taper = minTaper + (1.0 - minTaper) * (edge / 4.0);
    }
  }
  final double w = switch (brush) {
    BrushKind.fountain => baseWidth * (0.20 + p * 1.38) * taper,
    BrushKind.brush => baseWidth * (0.24 + p * 1.48) * taper,
    BrushKind.marker => baseWidth * (0.95 + p * 0.45),
    BrushKind.pencil => baseWidth * (0.42 + p * 0.88),
    BrushKind.ballpoint => baseWidth * (0.90 + p * 0.16),
    BrushKind.dashed || BrushKind.tape => baseWidth * (0.45 + p * 0.85),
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

/// Incremental O(1)-per-sample builder for variable-width filled stroke ribbons
/// (`fountain`, `brush`, `marker`, `pencil`, variable-pressure `ballpoint`).
///
/// Commits finalized spine segments (`0 .. spineLen - 5`) into a persistent
/// [ui.Path] so 120Hz `PointerMoveEvent`s only tessellate the newly appended
/// segment and a tiny 4–6 point live tail instead of rebuilding `0..N-1`.
class IncrementalRibbonBuilder {
  IncrementalRibbonBuilder({
    required this.baseWidth,
    required this.brush,
  });

  final double baseWidth;
  final BrushKind brush;

  final List<ui.Offset> _pts = <ui.Offset>[];
  final List<double> _prs = <double>[];
  ui.Offset _lastRawPt = ui.Offset.zero;
  double _lastRawPr = 1.0;
  int _rawCount = 0;

  final List<ui.Offset> _spinePts = <ui.Offset>[];
  final List<double> _spinePrs = <double>[];
  int _nextInteriorIdx = 1;

  final ui.Path _committedPath = ui.Path();
  int _committedSpineCount = 0;
  double _prevTx = 1.0;
  double _prevTy = 0.0;
  ui.Offset _prevLeft = ui.Offset.zero;
  ui.Offset _prevRight = ui.Offset.zero;
  ui.Offset _firstLeft = ui.Offset.zero;
  ui.Offset _firstRight = ui.Offset.zero;
  double _firstRadius = 1.0;

  // Chisel nib unit vector (~35 deg) for anisotropic marker calligraphy.
  static const double _chiselCos = 0.8191520442889918;
  static const double _chiselSin = 0.573576436351046;

  int get rawCount => _rawCount;

  /// Appends one new live sample with already-curved [pressure].
  void addPoint(ui.Offset pt, double pressure) {
    _lastRawPt = pt;
    _lastRawPr = pressure;
    _rawCount++;

    if (_pts.isEmpty) {
      _pts.add(pt);
      _prs.add(pressure);
      _spinePts.add(pt);
      _spinePrs.add(pressure);
      return;
    }

    if ((pt - _pts.last).distanceSquared >= 0.0225) {
      _pts.add(pt);
      _prs.add(pressure);
      _advanceSpineAndCommit();
    }
  }

  void _advanceSpineAndCommit() {
    while (_nextInteriorIdx <= _pts.length - 2) {
      final i = _nextInteriorIdx++;
      final prev = _pts[i - 1];
      final curr = _pts[i];
      final next = _pts[i + 1];
      final m0 = ui.Offset((prev.dx + curr.dx) * 0.5, (prev.dy + curr.dy) * 0.5);
      final m1 = ui.Offset((curr.dx + next.dx) * 0.5, (curr.dy + next.dy) * 0.5);
      final p0 = (_prs[i - 1] + _prs[i]) * 0.5;
      final p1 = (_prs[i] + _prs[i + 1]) * 0.5;
      _spinePts.add(_quadAt(m0, curr, m1, 0.33));
      _spinePrs.add(p0 + (p1 - p0) * 0.33);
      _spinePts.add(_quadAt(m0, curr, m1, 0.72));
      _spinePrs.add(p0 + (p1 - p0) * 0.72);
    }

    // Hold back the last 4 spine points so tangent and 3-point end taper stay
    // exact. Once a spine point is >= 4 from the end and total spine count >= 7,
    // both its tangent and start/end taper are finalized forever.
    final safeCommitLimit = _spinePts.length >= 7 ? _spinePts.length - 4 : 0;
    while (_committedSpineCount < safeCommitLimit) {
      final j = _committedSpineCount;
      final p = _spinePts[j];
      final double dx, dy;
      if (j == 0) {
        dx = _spinePts[1].dx - _spinePts[0].dx;
        dy = _spinePts[1].dy - _spinePts[0].dy;
      } else {
        dx = _spinePts[j + 1].dx - _spinePts[j - 1].dx;
        dy = _spinePts[j + 1].dy - _spinePts[j - 1].dy;
      }
      final len = math.sqrt(dx * dx + dy * dy);
      final double tx, ty;
      if (len > 1e-5) {
        tx = dx / len;
        ty = dy / len;
        _prevTx = tx;
        _prevTy = ty;
      } else {
        tx = _prevTx;
        ty = _prevTy;
      }
      final nx = -ty;
      final ny = tx;

      // Pass synthetic count >= 10 with j far from end so start taper (j < 3)
      // matches final stroke exactly and end taper is 1.0.
      var r = _radiusFor(baseWidth, _spinePrs[j], brush, j, j + 10);
      if (brush == BrushKind.marker) {
        final cross = (tx * _chiselSin - ty * _chiselCos).abs();
        r *= (0.36 + 0.92 * cross);
      } else if (brush == BrushKind.fountain) {
        final cross = (tx * _chiselSin - ty * _chiselCos).abs();
        r *= (0.72 + 0.36 * cross);
      }
      r = math.max(0.30, r);

      final left = ui.Offset(p.dx + nx * r, p.dy + ny * r);
      final right = ui.Offset(p.dx - nx * r, p.dy - ny * r);

      if (j == 0) {
        _firstLeft = left;
        _firstRight = right;
        _firstRadius = r;
      } else if (j == 1) {
        // First committed quad + rounded semicircular start cap.
        _committedPath
          ..moveTo(_firstLeft.dx, _firstLeft.dy)
          ..lineTo(left.dx, left.dy)
          ..lineTo(right.dx, right.dy)
          ..lineTo(_firstRight.dx, _firstRight.dy);
        _appendCap(
          _committedPath,
          center: _spinePts[0],
          from: _firstRight,
          to: _firstLeft,
          radius: _firstRadius,
        );
        _committedPath.close();
      } else {
        _committedPath
          ..moveTo(_prevLeft.dx, _prevLeft.dy)
          ..lineTo(left.dx, left.dy)
          ..lineTo(right.dx, right.dy)
          ..lineTo(_prevRight.dx, _prevRight.dy)
          ..close();
      }
      _prevLeft = left;
      _prevRight = right;
      _committedSpineCount++;
    }
  }

  /// Paints the committed ribbon body + live tail onto [canvas] in O(1) work.
  void paint(ui.Canvas canvas, ui.Paint paint) {
    if (_rawCount <= 0 || baseWidth <= 0) return;

    // Short stroke (< 7 spine points): O(1) full ribbon build.
    if (_committedSpineCount < 2) {
      final count = _pts.length;
      final hasExtraTip =
          count > 0 && (_lastRawPt - _pts.last).distanceSquared >= 0.0025;
      final totalPts = hasExtraTip ? count + 1 : count;
      final path = buildVariableWidthRibbonPath(
        count: totalPts,
        pointAt: (i) => i < count ? _pts[i] : _lastRawPt,
        pressureAt: (i) {
          if (i < count) {
            return (!hasExtraTip && i == count - 1) ? _lastRawPr : _prs[i];
          }
          return _lastRawPr;
        },
        baseWidth: baseWidth,
        brush: brush,
      );
      canvas.drawPath(path, paint);
      return;
    }

    // 1. Committed body (single drawPath, already finalized).
    canvas.drawPath(_committedPath, paint);

    // 2. Tiny live tail (last 4–6 spine points + live tip + end cap).
    final startIdx = _committedSpineCount - 1;
    final tailPts = <ui.Offset>[];
    final tailPrs = <double>[];
    for (var i = startIdx; i < _spinePts.length; i++) {
      tailPts.add(_spinePts[i]);
      tailPrs.add(_spinePrs[i]);
    }
    if ((_pts.last - tailPts.last).distanceSquared >= 0.0025) {
      tailPts.add(_pts.last);
      tailPrs.add(_prs.last);
    }
    if ((_lastRawPt - tailPts.last).distanceSquared >= 0.0025) {
      tailPts.add(_lastRawPt);
      tailPrs.add(_lastRawPr);
    } else if (tailPrs.isNotEmpty) {
      tailPrs[tailPrs.length - 1] = _lastRawPr;
    }

    final m = tailPts.length;
    if (m < 2) return;
    final left = List<ui.Offset>.filled(m, ui.Offset.zero);
    final right = List<ui.Offset>.filled(m, ui.Offset.zero);
    final radii = List<double>.filled(m, 1.0);

    // Anchor vertex 0 seamlessly to the committed boundary edge.
    left[0] = _prevLeft;
    right[0] = _prevRight;
    radii[0] = (_prevLeft - _prevRight).distance * 0.5;

    final totalSpineEst = startIdx + m;
    var txPrev = _prevTx;
    var tyPrev = _prevTy;
    for (var k = 1; k < m; k++) {
      final double dx, dy;
      if (k == m - 1) {
        dx = tailPts[m - 1].dx - tailPts[m - 2].dx;
        dy = tailPts[m - 1].dy - tailPts[m - 2].dy;
      } else {
        dx = tailPts[k + 1].dx - tailPts[k - 1].dx;
        dy = tailPts[k + 1].dy - tailPts[k - 1].dy;
      }
      final len = math.sqrt(dx * dx + dy * dy);
      final double tx, ty;
      if (len > 1e-5) {
        tx = dx / len;
        ty = dy / len;
        txPrev = tx;
        tyPrev = ty;
      } else {
        tx = txPrev;
        ty = tyPrev;
      }
      final nx = -ty;
      final ny = tx;
      var r = _radiusFor(
        baseWidth,
        tailPrs[k],
        brush,
        startIdx + k,
        totalSpineEst,
      );
      if (brush == BrushKind.marker) {
        final cross = (tx * _chiselSin - ty * _chiselCos).abs();
        r *= (0.36 + 0.92 * cross);
      } else if (brush == BrushKind.fountain) {
        final cross = (tx * _chiselSin - ty * _chiselCos).abs();
        r *= (0.72 + 0.36 * cross);
      }
      r = math.max(0.30, r);
      radii[k] = r;
      final p = tailPts[k];
      left[k] = ui.Offset(p.dx + nx * r, p.dy + ny * r);
      right[k] = ui.Offset(p.dx - nx * r, p.dy - ny * r);
    }

    final tailPath = ui.Path()..moveTo(left[0].dx, left[0].dy);
    for (var k = 1; k < m; k++) {
      tailPath.lineTo(left[k].dx, left[k].dy);
    }
    _appendCap(
      tailPath,
      center: tailPts.last,
      from: left.last,
      to: right.last,
      radius: radii.last,
    );
    for (var k = m - 2; k >= 0; k--) {
      tailPath.lineTo(right[k].dx, right[k].dy);
    }
    tailPath.close();
    canvas.drawPath(tailPath, paint);
  }
}

/// Generates and caches tiny 64x64 pre-tinted procedural graphite paper-grain
/// textures (`ui.Image` + `ui.ImageShader`) so [BrushKind.pencil] strokes render
/// in a single direct hardware textured draw call with ZERO per-stroke
/// `ColorFilter` offscreen subpasses on Impeller.
abstract final class PencilGrainCache {
  static const int _grainSize = 64;
  static const int _maxTintedEntries = 24;
  static Uint8List? _alphaMask;
  static final Map<int, ({ui.Image image, ui.ImageShader shader})> _tinted =
      <int, ({ui.Image image, ui.ImageShader shader})>{};
  static final Set<int> _buildingKeys = <int>{};
  static final Float64List _tileMatrix = Float64List.fromList(const [
    0.55, 0, 0, 0,
    0, 0.55, 0, 0,
    0, 0, 1, 0,
    0, 0, 0, 1,
  ]);
  static final ValueNotifier<int> readyVersion = ValueNotifier<int>(0);

  static Uint8List _ensureAlphaMask() {
    final existing = _alphaMask;
    if (existing != null) return existing;
    const size = _grainSize;
    final mask = Uint8List(size * size);
    var seed = 0x5A17C3E1;
    for (var y = 0; y < size; y++) {
      for (var x = 0; x < size; x++) {
        // Deterministic LCG + subtle diagonal paper weave.
        seed = (seed * 1664525 + 1013904223) & 0xFFFFFFFF;
        final noise = ((seed >> 16) & 0xFF) / 255.0;
        final mediumSeed =
            ((x ~/ 2) * 374761393 + (y ~/ 2) * 668265263) & 0xFFFFFFFF;
        final mediumNoise =
            (((mediumSeed ^ (mediumSeed >> 13)) * 1274126177) & 0xFFFFFFFF) /
                4294967295.0;
        final weave =
            0.5 +
            0.25 * math.sin((x + y * 0.5) * 0.85) +
            0.25 * math.cos((x * 0.6 - y) * 0.95);
        final combined =
            (noise * 0.50 + mediumNoise * 0.25 + weave * 0.25).clamp(0.0, 1.0);
        // High-contrast graphite paper-tooth mask (0.25..0.95 alpha).
        mask[y * size + x] = (64 + (combined * combined) * 178)
            .round()
            .clamp(64, 242);
      }
    }
    _alphaMask = mask;
    return mask;
  }

  /// Returns a cached pre-tinted graphite [ui.ImageShader] for [color] and
  /// [alpha] (in `0..1`), eliminating per-stroke `ColorFilter` subpasses.
  /// On first request for a new color/alpha, kicks off an async 64x64 texture
  /// decode and notifies [readyVersion] on completion.
  static ui.ImageShader? tintedShaderFor(ui.Color color, double alpha) {
    final aByte = (alpha.clamp(0.0, 1.0) * 255.0).round();
    if (aByte <= 0) return null;
    // Quantize alpha to 64 steps (~1.5%) so animated/layer-opacity strokes hit
    // the cache without unbounded texture churn.
    final qAlpha = (aByte & 0xFC) == 0 ? math.min(aByte, 4) : (aByte & 0xFC);
    final rgb = color.toARGB32() & 0x00FFFFFF;
    final key = (qAlpha << 24) | rgb;
    final hit = _tinted.remove(key);
    if (hit != null) {
      _tinted[key] = hit;
      return hit.shader;
    }
    _bakeTinted(key, rgb, qAlpha);
    return null;
  }

  /// Backwards-compatible white grain shader lookup (returns pre-tinted opaque
  /// white grain when needed by legacy callers).
  static ui.ImageShader? shaderFor(ui.Color color) =>
      tintedShaderFor(color, 0.78);

  static void _bakeTinted(int key, int rgb, int alphaByte) {
    if (_buildingKeys.contains(key)) return;
    _buildingKeys.add(key);
    final mask = _ensureAlphaMask();
    const pixelCount = _grainSize * _grainSize;
    final rgba = Uint8List(pixelCount * 4);
    final r = (rgb >> 16) & 0xFF;
    final g = (rgb >> 8) & 0xFF;
    final b = rgb & 0xFF;
    for (var i = 0; i < pixelCount; i++) {
      final outAlpha = (mask[i] * alphaByte + 127) ~/ 255;
      final idx = i * 4;
      rgba[idx] = r;
      rgba[idx + 1] = g;
      rgba[idx + 2] = b;
      rgba[idx + 3] = outAlpha;
    }
    final completer = Completer<ui.Image>();
    ui.decodeImageFromPixels(
      rgba,
      _grainSize,
      _grainSize,
      ui.PixelFormat.rgba8888,
      completer.complete,
    );
    unawaited(
      completer.future.then((image) {
        _buildingKeys.remove(key);
        final shader = ui.ImageShader(
          image,
          ui.TileMode.repeated,
          ui.TileMode.repeated,
          _tileMatrix,
        );
        final prev = _tinted.remove(key);
        prev?.image.dispose();
        _tinted[key] = (image: image, shader: shader);
        while (_tinted.length > _maxTintedEntries) {
          final oldestKey = _tinted.keys.first;
          final evicted = _tinted.remove(oldestKey);
          evicted?.image.dispose();
        }
        readyVersion.value++;
      }),
    );
  }
}
