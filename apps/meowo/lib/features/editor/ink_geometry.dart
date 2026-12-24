import 'dart:math' as math;
import 'dart:ui';

import '../../core/ids.dart';
import '../../core/models.dart';

const Rect kInfiniteCanvasBounds = Rect.fromLTRB(-100000, -100000, 100000, 100000);
const Rect kInfiniteEmptyExportBounds = Rect.fromLTWH(0, 0, 1000, 700);

/// Geometric shape tools stored as ordinary polyline strokes (schema v2
/// unchanged).
enum ShapeKind {
  line,
  arrow,
  doubleArrow,
  rectangle,
  roundedRect,
  ellipse,
  diamond,
  triangle,
}

/// Builds the polyline points for a shape dragged from [start] to [end].
///
/// Returns null when any coordinate or extent is non-finite, when
/// [minimumExtent] or [arrowHeadLength] is negative, or when both the width
/// and height of the drag box are smaller than [minimumExtent]. Zero width or
/// height line/rectangle/ellipse shapes stay finite and degenerate safely.
/// Ellipses sample [ellipseSegments] segments and repeat the first point to
/// close the loop.
List<Offset>? shapePolyline(
  ShapeKind kind,
  Offset start,
  Offset end, {
  double minimumExtent = 2.0,
  double arrowHeadLength = 12.0,
  int ellipseSegments = 64,
  bool constrain = false,
}) {
  if (!start.dx.isFinite ||
      !start.dy.isFinite ||
      !end.dx.isFinite ||
      !end.dy.isFinite ||
      !minimumExtent.isFinite ||
      minimumExtent < 0 ||
      !arrowHeadLength.isFinite ||
      arrowHeadLength < 0) {
    return null;
  }
  var effectiveEnd = end;
  if (constrain) {
    final dx = end.dx - start.dx;
    final dy = end.dy - start.dy;
    if (kind == ShapeKind.line ||
        kind == ShapeKind.arrow ||
        kind == ShapeKind.doubleArrow) {
      final dist = math.sqrt(dx * dx + dy * dy);
      if (dist > 1e-6) {
        const step = math.pi / 12.0; // 15° increments
        final snapped = (math.atan2(dy, dx) / step).round() * step;
        effectiveEnd = Offset(
          start.dx + dist * math.cos(snapped),
          start.dy + dist * math.sin(snapped),
        );
      }
    } else if (kind == ShapeKind.triangle) {
      // Shift-constrain on triangle creates a true equilateral triangle.
      final side = math.max(dx.abs(), dy.abs());
      final eqHeight = side * math.sqrt(3) * 0.5;
      effectiveEnd = Offset(
        start.dx + (dx < 0 ? -side : side),
        start.dy + (dy < 0 ? -eqHeight : eqHeight),
      );
    } else {
      final side = math.max(dx.abs(), dy.abs());
      effectiveEnd = Offset(
        start.dx + (dx < 0 ? -side : side),
        start.dy + (dy < 0 ? -side : side),
      );
    }
  }
  final width = (effectiveEnd.dx - start.dx).abs();
  final height = (effectiveEnd.dy - start.dy).abs();
  if (!width.isFinite || !height.isFinite) return null;
  if (width < minimumExtent && height < minimumExtent) return null;

  switch (kind) {
    case ShapeKind.line:
      return [start, effectiveEnd];
    case ShapeKind.arrow:
      final delta = effectiveEnd - start;
      final distance = delta.distance;
      if (!distance.isFinite || distance <= 0) return null;
      final headLength = math.min(
        math.max(arrowHeadLength, distance * 0.22),
        distance * 0.45,
      );
      if (!headLength.isFinite || headLength <= 0) return null;
      final dirX = delta.dx / distance;
      final dirY = delta.dy / distance;
      final perpX = -dirY;
      final perpY = dirX;
      const wingAngle = 28 * math.pi / 180;
      final alongBack = headLength * math.cos(wingAngle);
      final side = headLength * math.sin(wingAngle);
      final wingA = Offset(
        effectiveEnd.dx - dirX * alongBack + perpX * side,
        effectiveEnd.dy - dirY * alongBack + perpY * side,
      );
      final wingB = Offset(
        effectiveEnd.dx - dirX * alongBack - perpX * side,
        effectiveEnd.dy - dirY * alongBack - perpY * side,
      );
      return [start, effectiveEnd, wingA, effectiveEnd, wingB];
    case ShapeKind.doubleArrow:
      final delta = effectiveEnd - start;
      final distance = delta.distance;
      if (!distance.isFinite || distance <= 0) return null;
      final headLength = math.min(
        math.max(arrowHeadLength, distance * 0.20),
        distance * 0.38,
      );
      if (!headLength.isFinite || headLength <= 0) return null;
      final dirX = delta.dx / distance;
      final dirY = delta.dy / distance;
      final perpX = -dirY;
      final perpY = dirX;
      const wingAngle = 28 * math.pi / 180;
      final along = headLength * math.cos(wingAngle);
      final side = headLength * math.sin(wingAngle);
      final sWingA = Offset(
        start.dx + dirX * along + perpX * side,
        start.dy + dirY * along + perpY * side,
      );
      final sWingB = Offset(
        start.dx + dirX * along - perpX * side,
        start.dy + dirY * along - perpY * side,
      );
      final eWingA = Offset(
        effectiveEnd.dx - dirX * along + perpX * side,
        effectiveEnd.dy - dirY * along + perpY * side,
      );
      final eWingB = Offset(
        effectiveEnd.dx - dirX * along - perpX * side,
        effectiveEnd.dy - dirY * along - perpY * side,
      );
      return [sWingA, start, sWingB, start, effectiveEnd, eWingA, effectiveEnd, eWingB];
    case ShapeKind.rectangle:
      final left = math.min(start.dx, effectiveEnd.dx);
      final top = math.min(start.dy, effectiveEnd.dy);
      final right = math.max(start.dx, effectiveEnd.dx);
      final bottom = math.max(start.dy, effectiveEnd.dy);
      final topLeft = Offset(left, top);
      return [
        topLeft,
        Offset(right, top),
        Offset(right, bottom),
        Offset(left, bottom),
        topLeft,
      ];
    case ShapeKind.roundedRect:
      final left = math.min(start.dx, effectiveEnd.dx);
      final top = math.min(start.dy, effectiveEnd.dy);
      final right = math.max(start.dx, effectiveEnd.dx);
      final bottom = math.max(start.dy, effectiveEnd.dy);
      final w = right - left;
      final h = bottom - top;
      final r = math.min(math.min(w, h) * 0.22, 24.0);
      if (r < 1.0) {
        final tl = Offset(left, top);
        return [tl, Offset(right, top), Offset(right, bottom), Offset(left, bottom), tl];
      }
      const segs = 6;
      final pts = <Offset>[];
      void addArc(double cx, double cy, double startRad, double endRad) {
        for (var i = 0; i <= segs; i++) {
          final a = startRad + (endRad - startRad) * (i / segs);
          pts.add(Offset(cx + r * math.cos(a), cy + r * math.sin(a)));
        }
      }
      addArc(right - r, top + r, -math.pi / 2, 0);
      addArc(right - r, bottom - r, 0, math.pi / 2);
      addArc(left + r, bottom - r, math.pi / 2, math.pi);
      addArc(left + r, top + r, math.pi, 3 * math.pi / 2);
      pts.add(pts.first);
      return pts;
    case ShapeKind.diamond:
      final left = math.min(start.dx, effectiveEnd.dx);
      final top = math.min(start.dy, effectiveEnd.dy);
      final right = math.max(start.dx, effectiveEnd.dx);
      final bottom = math.max(start.dy, effectiveEnd.dy);
      final cx = (left + right) * 0.5;
      final cy = (top + bottom) * 0.5;
      final topPt = Offset(cx, top);
      return [
        topPt,
        Offset(right, cy),
        Offset(cx, bottom),
        Offset(left, cy),
        topPt,
      ];
    case ShapeKind.triangle:
      final left = math.min(start.dx, effectiveEnd.dx);
      final top = math.min(start.dy, effectiveEnd.dy);
      final right = math.max(start.dx, effectiveEnd.dx);
      final bottom = math.max(start.dy, effectiveEnd.dy);
      final apex = Offset((left + right) * 0.5, top);
      return [
        apex,
        Offset(right, bottom),
        Offset(left, bottom),
        apex,
      ];
    case ShapeKind.ellipse:
      if (ellipseSegments < 3) return null;
      final left = math.min(start.dx, effectiveEnd.dx);
      final top = math.min(start.dy, effectiveEnd.dy);
      final right = math.max(start.dx, effectiveEnd.dx);
      final bottom = math.max(start.dy, effectiveEnd.dy);
      final centerX = left + (right - left) * 0.5;
      final centerY = top + (bottom - top) * 0.5;
      final rx = math.max(0.0, (right - left) * 0.5);
      final ry = math.max(0.0, (bottom - top) * 0.5);
      final points = <Offset>[];
      for (var i = 0; i < ellipseSegments; i++) {
        final angle = 2 * math.pi * i / ellipseSegments;
        points.add(
          Offset(
            centerX + rx * math.cos(angle),
            centerY + ry * math.sin(angle),
          ),
        );
      }
      points.add(points.first);
      return points;
  }
}

List<Offset> normalizePressureCurve(List<Offset> input) {
  final points = [
    for (final p in input) Offset(p.dx.clamp(0.0, 1.0), p.dy.clamp(0.0, 1.0)),
  ]..sort((a, b) => a.dx.compareTo(b.dx));
  if (points.length < 2) return BrushSettings.defaultCurve;
  points[0] = Offset(0, points.first.dy);
  points[points.length - 1] = Offset(1, points.last.dy);
  return points;
}

double applyPressureCurve(double pressure, List<Offset> curve) =>
    applyNormalizedPressureCurve(pressure, normalizePressureCurve(curve));

double applyNormalizedPressureCurve(double pressure, List<Offset> points) {
  final value = pressure.clamp(0.0, 1.0).toDouble();
  for (var i = 1; i < points.length; i++) {
    final a = points[i - 1];
    final b = points[i];
    if (value <= b.dx) {
      final span = b.dx - a.dx;
      if (span.abs() < 0.000001) return b.dy;
      final t = (value - a.dx) / span;
      return (a.dy + (b.dy - a.dy) * t).clamp(0.0, 1.0).toDouble();
    }
  }
  return points.last.dy.clamp(0.0, 1.0).toDouble();
}

double _distanceToSegmentSquared(Offset point, Offset a, Offset b) {
  final dx = b.dx - a.dx;
  final dy = b.dy - a.dy;
  final lengthSquared = dx * dx + dy * dy;
  if (lengthSquared < 0.000001) {
    final px = point.dx - a.dx;
    final py = point.dy - a.dy;
    return px * px + py * py;
  }
  final t = (((point.dx - a.dx) * dx + (point.dy - a.dy) * dy) / lengthSquared)
      .clamp(0.0, 1.0)
      .toDouble();
  final px = point.dx - (a.dx + dx * t);
  final py = point.dy - (a.dy + dy * t);
  return px * px + py * py;
}

double distanceToSegment(Offset point, Offset a, Offset b) =>
    math.sqrt(_distanceToSegmentSquared(point, a, b));

bool strokeTouches(StrokeElement stroke, Offset point, double radius) {
  final points = stroke.points;
  if (points.isEmpty || radius < 0) return false;
  final b = stroke.bounds;
  if (b.isFinite) {
    if (point.dx < b.left - radius ||
        point.dx > b.right + radius ||
        point.dy < b.top - radius ||
        point.dy > b.bottom + radius) {
      return false;
    }
  }
  final r2 = radius * radius;
  if (points.length == 1) {
    final d = points.first.offset - point;
    return d.distanceSquared <= r2;
  }
  for (var i = 1; i < points.length; i++) {
    final a = points[i - 1].offset;
    final c = points[i].offset;
    final segMinX = a.dx < c.dx ? a.dx : c.dx;
    final segMaxX = a.dx > c.dx ? a.dx : c.dx;
    if (point.dx < segMinX - radius || point.dx > segMaxX + radius) continue;
    final segMinY = a.dy < c.dy ? a.dy : c.dy;
    final segMaxY = a.dy > c.dy ? a.dy : c.dy;
    if (point.dy < segMinY - radius || point.dy > segMaxY + radius) continue;
    if (_distanceToSegmentSquared(point, a, c) <= r2) {
      return true;
    }
  }
  return false;
}

/// Swept-capsule hit test so fast eraser drags never tunnel across thin strokes.
bool strokeTouchesSegment(
  StrokeElement stroke,
  Offset from,
  Offset to,
  double radius,
) {
  final points = stroke.points;
  if (points.isEmpty || radius < 0) return false;
  if ((to - from).distanceSquared < 1e-6) {
    return strokeTouches(stroke, to, radius);
  }
  final segMinX = (from.dx < to.dx ? from.dx : to.dx) - radius;
  final segMaxX = (from.dx > to.dx ? from.dx : to.dx) + radius;
  final segMinY = (from.dy < to.dy ? from.dy : to.dy) - radius;
  final segMaxY = (from.dy > to.dy ? from.dy : to.dy) + radius;
  final b = stroke.bounds;
  if (b.isFinite) {
    if (segMaxX < b.left ||
        segMinX > b.right ||
        segMaxY < b.top ||
        segMinY > b.bottom) {
      return false;
    }
  }
  final r2 = radius * radius;
  if (points.length == 1) {
    return _distanceToSegmentSquared(points.first.offset, from, to) <= r2;
  }
  for (var i = 1; i < points.length; i++) {
    final p0 = points[i - 1].offset;
    final p1 = points[i].offset;
    final aMinX = p0.dx < p1.dx ? p0.dx : p1.dx;
    final aMaxX = p0.dx > p1.dx ? p0.dx : p1.dx;
    if (aMaxX < segMinX || aMinX > segMaxX) continue;
    final aMinY = p0.dy < p1.dy ? p0.dy : p1.dy;
    final aMaxY = p0.dy > p1.dy ? p0.dy : p1.dy;
    if (aMaxY < segMinY || aMinY > segMaxY) continue;
    if (_segmentsIntersect(p0, p1, from, to)) return true;
    if (_distanceToSegmentSquared(p0, from, to) <= r2 ||
        _distanceToSegmentSquared(p1, from, to) <= r2 ||
        _distanceToSegmentSquared(from, p0, p1) <= r2 ||
        _distanceToSegmentSquared(to, p0, p1) <= r2) {
      return true;
    }
  }
  return false;
}

/// Minimum stroke count above which [StrokeSpatialGrid] builds a uniform cell
/// index instead of scanning linearly.
const int kStrokeSpatialGridThreshold = 64;

/// Lightweight uniform-grid spatial index for broad-phase stroke hit-testing
/// (eraser sweeps, tap selection, lasso queries) on dense ink pages (>64 strokes).
class StrokeSpatialGrid {
  StrokeSpatialGrid._(
    this._strokes,
    this._cellSize,
    this._cells,
  );

  final List<StrokeElement> _strokes;
  final double _cellSize;
  final Map<int, List<StrokeElement>>? _cells;

  /// Builds a spatial index for [strokes]. For small stroke sets
  /// (`<= kStrokeSpatialGridThreshold`), skips cell hashing and scans linearly
  /// with cached AABB rejection.
  factory StrokeSpatialGrid.build(
    Iterable<StrokeElement> strokes, {
    double cellSize = 96.0,
  }) {
    final list = strokes is List<StrokeElement>
        ? strokes
        : strokes.toList(growable: false);
    final safeCell = cellSize.isFinite && cellSize >= 8.0 ? cellSize : 96.0;
    if (list.length <= kStrokeSpatialGridThreshold) {
      return StrokeSpatialGrid._(list, safeCell, null);
    }
    final invCell = 1.0 / safeCell;
    final cells = <int, List<StrokeElement>>{};
    for (final stroke in list) {
      final b = stroke.bounds;
      if (!b.isFinite) continue;
      final minCx = (b.left * invCell).floor();
      final maxCx = (b.right * invCell).floor();
      final minCy = (b.top * invCell).floor();
      final maxCy = (b.bottom * invCell).floor();
      // Guard pathological gigantic strokes from exploding cell map size.
      final spanX = maxCx - minCx;
      final spanY = maxCy - minCy;
      if (spanX > 64 || spanY > 64) {
        (cells[_kOverflowKey] ??= <StrokeElement>[]).add(stroke);
        continue;
      }
      for (var cy = minCy; cy <= maxCy; cy++) {
        for (var cx = minCx; cx <= maxCx; cx++) {
          (cells[_cellKey(cx, cy)] ??= <StrokeElement>[]).add(stroke);
        }
      }
    }
    return StrokeSpatialGrid._(list, safeCell, cells);
  }

  static const int _kOverflowKey = 0x7FFFFFFF;

  static int _cellKey(int cx, int cy) => ((cx & 0x3FFFFFF) << 26) ^ (cy & 0x3FFFFFF);

  /// Returns candidate strokes whose cached AABB overlaps [rect].
  List<StrokeElement> queryRect(Rect rect) {
    if (!rect.isFinite) return const [];
    final cells = _cells;
    if (cells == null) {
      return [
        for (final s in _strokes)
          if (s.bounds.isFinite && s.bounds.overlaps(rect)) s,
      ];
    }
    final invCell = 1.0 / _cellSize;
    final minCx = (rect.left * invCell).floor();
    final maxCx = (rect.right * invCell).floor();
    final minCy = (rect.top * invCell).floor();
    final maxCy = (rect.bottom * invCell).floor();
    if ((maxCx - minCx) > 64 || (maxCy - minCy) > 64) {
      return [
        for (final s in _strokes)
          if (s.bounds.isFinite && s.bounds.overlaps(rect)) s,
      ];
    }
    final seen = <String>{};
    final out = <StrokeElement>[];
    void visitBucket(List<StrokeElement>? bucket) {
      if (bucket == null) return;
      for (final s in bucket) {
        if (s.bounds.overlaps(rect) && seen.add(s.id)) {
          out.add(s);
        }
      }
    }

    visitBucket(cells[_kOverflowKey]);
    for (var cy = minCy; cy <= maxCy; cy++) {
      for (var cx = minCx; cx <= maxCx; cx++) {
        visitBucket(cells[_cellKey(cx, cy)]);
      }
    }
    return out;
  }

  /// Returns all strokes touching [point] within [radius].
  List<StrokeElement> queryPoint(Offset point, double radius) {
    if (radius < 0 || !point.dx.isFinite || !point.dy.isFinite) return const [];
    final candidates = queryRect(
      Rect.fromLTRB(
        point.dx - radius,
        point.dy - radius,
        point.dx + radius,
        point.dy + radius,
      ),
    );
    return [
      for (final s in candidates)
        if (strokeTouches(s, point, radius)) s,
    ];
  }

  /// Returns all strokes intersecting the swept capsule [from] -> [to] with [radius].
  List<StrokeElement> querySegment(Offset from, Offset to, double radius) {
    if (radius < 0) return const [];
    final rect = Rect.fromLTRB(
      math.min(from.dx, to.dx) - radius,
      math.min(from.dy, to.dy) - radius,
      math.max(from.dx, to.dx) + radius,
      math.max(from.dy, to.dy) + radius,
    );
    final candidates = queryRect(rect);
    return [
      for (final s in candidates)
        if (strokeTouchesSegment(s, from, to, radius)) s,
    ];
  }
}

/// Narrow-phase hit test for selecting strokes with a rectangle.
bool strokeIntersectsRect(StrokeElement stroke, Rect rect) {
  final points = stroke.points;
  if (points.isEmpty) return false;
  final pad = stroke.width * 0.5 + 2.0;
  final expanded = rect.inflate(pad);
  if (!stroke.visualBounds.overlaps(rect)) return false;
  for (final p in points) {
    if (expanded.contains(p.offset)) return true;
  }
  final corners = [
    expanded.topLeft,
    expanded.topRight,
    expanded.bottomRight,
    expanded.bottomLeft,
  ];
  for (var i = 1; i < points.length; i++) {
    final a = points[i - 1].offset;
    final b = points[i].offset;
    for (var j = 0; j < 4; j++) {
      if (_segmentsIntersect(a, b, corners[j], corners[(j + 1) % 4])) {
        return true;
      }
    }
  }
  return false;
}

/// Narrow-phase hit test for selecting strokes with a freehand lasso polygon.
bool strokeIntersectsPolygon(StrokeElement stroke, List<Offset> polygon) {
  final points = stroke.points;
  if (points.isEmpty || polygon.length < 3) return false;
  final polyBounds = boundsOfPoints(polygon);
  if (!stroke.visualBounds.overlaps(polyBounds)) return false;
  for (final p in points) {
    if (pointInPolygon(p.offset, polygon)) return true;
  }
  for (var i = 1; i < points.length; i++) {
    final a = points[i - 1].offset;
    final b = points[i].offset;
    for (var j = 0; j < polygon.length; j++) {
      if (_segmentsIntersect(a, b, polygon[j], polygon[(j + 1) % polygon.length])) {
        return true;
      }
    }
  }
  return false;
}

enum QuickShapeKind { line, arrow, rectangle, ellipse, triangle }

/// Structured QuickShape recognition result enabling live post-snap drag
/// refinement (endpoint/angle/scale) before lifting the pen.
class QuickShapeMatch {
  const QuickShapeMatch({
    required this.kind,
    required this.anchor,
    required this.handle,
    required this.points,
    this.isCircle = false,
    this.vertices,
  });

  final QuickShapeKind kind;
  final Offset anchor;
  final Offset handle;
  final List<Offset> points;
  final bool isCircle;
  final List<Offset>? vertices;
}

Offset _snapLineEndpoint(Offset anchor, Offset rawEnd) {
  final dx = rawEnd.dx - anchor.dx;
  final dy = rawEnd.dy - anchor.dy;
  final dist = math.sqrt(dx * dx + dy * dy);
  if (!dist.isFinite || dist < 1e-4) return rawEnd;
  final angle = math.atan2(dy, dx);
  const step = math.pi / 4.0; // 45° steps (0°, 45°, 90°, 135°, ...)
  final nearest = (angle / step).round() * step;
  const snapRad = 5.0 * math.pi / 180.0;
  if ((angle - nearest).abs() <= snapRad) {
    return Offset(
      anchor.dx + dist * math.cos(nearest),
      anchor.dy + dist * math.sin(nearest),
    );
  }
  return rawEnd;
}

/// Refines a snapped [QuickShapeMatch] live as the user drags after holding.
List<Offset> refineQuickShape(QuickShapeMatch match, Offset dragged) {
  if (!dragged.dx.isFinite || !dragged.dy.isFinite) return match.points;
  // Ignore tiny post-snap hand tremor (< 4pt from hold point) so the snapped
  // shape never jumps abruptly before the user intentionally drags.
  if ((dragged - match.handle).distance < 4.0) return match.points;
  switch (match.kind) {
    case QuickShapeKind.line:
      final end = _snapLineEndpoint(match.anchor, dragged);
      if ((end - match.anchor).distance < 6.0) return match.points;
      return [match.anchor, end];
    case QuickShapeKind.arrow:
      final end = _snapLineEndpoint(match.anchor, dragged);
      if ((end - match.anchor).distance < 12.0) return match.points;
      return shapePolyline(ShapeKind.arrow, match.anchor, end) ?? match.points;
    case QuickShapeKind.rectangle:
      final origBounds = boundsOfPoints(match.points);
      final origDist = math.max(8.0, (match.handle - match.anchor).distance);
      final curDist = math.max(8.0, (dragged - match.anchor).distance);
      final scale = (curDist / origDist).clamp(0.25, 4.0);
      final halfW = math.max(8.0, origBounds.width * 0.5 * scale);
      final halfH = math.max(8.0, origBounds.height * 0.5 * scale);
      final cx = match.anchor.dx;
      final cy = match.anchor.dy;
      return shapePolyline(
            ShapeKind.rectangle,
            Offset(cx - halfW, cy - halfH),
            Offset(cx + halfW, cy + halfH),
          ) ??
          match.points;
    case QuickShapeKind.ellipse:
      final cx = match.anchor.dx;
      final cy = match.anchor.dy;
      if (match.isCircle) {
        final r = math.max(8.0, (dragged - match.anchor).distance);
        return shapePolyline(
              ShapeKind.ellipse,
              Offset(cx - r, cy - r),
              Offset(cx + r, cy + r),
            ) ??
            match.points;
      }
      final origBounds = boundsOfPoints(match.points);
      final origDist = math.max(8.0, (match.handle - match.anchor).distance);
      final curDist = math.max(8.0, (dragged - match.anchor).distance);
      final scale = (curDist / origDist).clamp(0.25, 4.0);
      final rx = math.max(8.0, origBounds.width * 0.5 * scale);
      final ry = math.max(8.0, origBounds.height * 0.5 * scale);
      return shapePolyline(
            ShapeKind.ellipse,
            Offset(cx - rx, cy - ry),
            Offset(cx + rx, cy + ry),
          ) ??
          match.points;
    case QuickShapeKind.triangle:
      final verts = match.vertices;
      if (verts == null || verts.length != 3) return match.points;
      final origVec = match.handle - match.anchor;
      final curVec = dragged - match.anchor;
      final origLen = origVec.distance;
      final curLen = curVec.distance;
      if (origLen < 4.0 || curLen < 8.0) return match.points;
      final scale = (curLen / origLen).clamp(0.25, 4.0);
      final deltaAngle =
          math.atan2(curVec.dy, curVec.dx) - math.atan2(origVec.dy, origVec.dx);
      final cosA = math.cos(deltaAngle);
      final sinA = math.sin(deltaAngle);
      Offset xform(Offset v) {
        final dx = (v.dx - match.anchor.dx) * scale;
        final dy = (v.dy - match.anchor.dy) * scale;
        return Offset(
          match.anchor.dx + dx * cosA - dy * sinA,
          match.anchor.dy + dx * sinA + dy * cosA,
        );
      }
      final a = xform(verts[0]);
      final b = xform(verts[1]);
      final c = xform(verts[2]);
      return [a, b, c, a];
  }
}

/// Recognizes a hand-drawn straight line, arrow, triangle, rectangle, or
/// circle/ellipse when the user pauses at the end of a pen or highlighter
/// stroke (QuickShape). Returns structured anchor/handle geometry for live
/// post-snap drag refinement.
QuickShapeMatch? recognizeQuickShapeMatch(
  List<Offset> rawPoints, {
  bool lineOnly = false,
}) {
  if (rawPoints.length < 4) return null;
  var pathLength = 0.0;
  for (var i = 1; i < rawPoints.length; i++) {
    final seg = (rawPoints[i] - rawPoints[i - 1]).distance;
    if (!seg.isFinite) return null;
    pathLength += seg;
  }
  if (pathLength < 24.0) return null;

  final first = rawPoints.first;
  final last = rawPoints.last;
  final chord = (last - first).distance;
  final bounds = boundsOfPoints(rawPoints);
  final maxDim = math.max(bounds.width, bounds.height);

  // 1. Straight line recognition.
  if (chord >= 24.0) {
    var maxDev = 0.0;
    for (final p in rawPoints) {
      final dev = distanceToSegment(p, first, last);
      if (dev > maxDev) maxDev = dev;
    }
    final tol = lineOnly
        ? math.max(12.0, chord * 0.14)
        : math.max(8.0, chord * 0.09);
    final lengthRatio = lineOnly ? 1.35 : 1.22;
    if (maxDev <= tol && pathLength <= chord * lengthRatio) {
      var snappedEnd = last;
      final dx = (last.dx - first.dx).abs();
      final dy = (last.dy - first.dy).abs();
      final angle = math.atan2(dy, dx);
      const snapRad = 5.0 * math.pi / 180.0;
      if (angle <= snapRad) {
        snappedEnd = Offset(last.dx, first.dy);
      } else if ((math.pi / 2 - angle).abs() <= snapRad) {
        snappedEnd = Offset(first.dx, last.dy);
      }
      return QuickShapeMatch(
        kind: QuickShapeKind.line,
        anchor: first,
        handle: snappedEnd,
        points: [first, snappedEnd],
      );
    }
  }
  if (lineOnly) return null;

  // 1b. Single-stroke arrow recognition: straight shaft up to the furthest
  // apex from `first`, followed by a short hooked barb back at 12°-72°.
  if (rawPoints.length >= 6 && maxDim >= 36.0) {
    var apexIndex = 0;
    var apexDist = 0.0;
    for (var i = 1; i < rawPoints.length; i++) {
      final d = (rawPoints[i] - first).distance;
      if (d > apexDist) {
        apexDist = d;
        apexIndex = i;
      }
    }
    final tailLen = (last - rawPoints[apexIndex]).distance;
    if (apexIndex >= 2 &&
        apexIndex <= rawPoints.length - 2 &&
        apexDist >= 32.0 &&
        tailLen >= 10.0 &&
        tailLen <= apexDist * 0.45) {
      final apex = rawPoints[apexIndex];
      var shaftMaxDev = 0.0;
      var shaftPathLen = 0.0;
      for (var i = 1; i <= apexIndex; i++) {
        shaftPathLen += (rawPoints[i] - rawPoints[i - 1]).distance;
        final dev = distanceToSegment(rawPoints[i], first, apex);
        if (dev > shaftMaxDev) shaftMaxDev = dev;
      }
      if (shaftMaxDev <= math.max(9.0, apexDist * 0.10) &&
          shaftPathLen <= apexDist * 1.22) {
        final shaftDir = (apex - first) / apexDist;
        final barbVec = last - apex;
        final barbLen = barbVec.distance;
        if (barbLen > 0) {
          final barbDir = barbVec / barbLen;
          final cosA = (-(shaftDir.dx * barbDir.dx + shaftDir.dy * barbDir.dy))
              .clamp(-1.0, 1.0);
          final barbAngleDeg = math.acos(cosA) * 180.0 / math.pi;
          if (barbAngleDeg >= 12.0 && barbAngleDeg <= 72.0) {
            final pts = shapePolyline(ShapeKind.arrow, first, apex);
            if (pts != null) {
              return QuickShapeMatch(
                kind: QuickShapeKind.arrow,
                anchor: first,
                handle: apex,
                points: pts,
              );
            }
          }
        }
      }
    }
  }

  // 2. Closed shape recognition (triangle, rectangle, or circle/ellipse).
  if (bounds.width < 20.0 || bounds.height < 20.0) return null;
  final closeTolerance = math.max(28.0, maxDim * 0.35);
  if (chord > closeTolerance) return null;

  final cx = bounds.center.dx;
  final cy = bounds.center.dy;
  final rx = bounds.width * 0.5;
  final ry = bounds.height * 0.5;
  if (rx <= 1e-3 || ry <= 1e-3) return null;

  // Candidate 3-vertex triangle via furthest-point triangulation.
  var v0 = rawPoints.first;
  var bestD0 = -1.0;
  for (final p in rawPoints) {
    final d = (p - bounds.center).distanceSquared;
    if (d > bestD0) {
      bestD0 = d;
      v0 = p;
    }
  }
  var v1 = v0;
  var bestD1 = -1.0;
  for (final p in rawPoints) {
    final d = (p - v0).distanceSquared;
    if (d > bestD1) {
      bestD1 = d;
      v1 = p;
    }
  }
  var v2 = v1;
  var bestArea = -1.0;
  for (final p in rawPoints) {
    final area =
        ((v1.dx - v0.dx) * (p.dy - v0.dy) - (v1.dy - v0.dy) * (p.dx - v0.dx))
            .abs();
    if (area > bestArea) {
      bestArea = area;
      v2 = p;
    }
  }
  double normTriErr = double.infinity;
  if (bestArea > bounds.width * bounds.height * 0.35) {
    var triErrSum = 0.0;
    for (final p in rawPoints) {
      final d0 = distanceToSegment(p, v0, v1);
      final d1 = distanceToSegment(p, v1, v2);
      final d2 = distanceToSegment(p, v2, v0);
      triErrSum += math.min(d0, math.min(d1, d2));
    }
    final minDimTri = math.min(bounds.width, bounds.height);
    normTriErr = (triErrSum / rawPoints.length) / (minDimTri * 0.5);
  }

  var rectErrSum = 0.0;
  var ellipseErrSum = 0.0;
  for (final p in rawPoints) {
    final dLeft = (p.dx - bounds.left).abs();
    final dRight = (p.dx - bounds.right).abs();
    final dTop = (p.dy - bounds.top).abs();
    final dBottom = (p.dy - bounds.bottom).abs();
    final dRect = math.min(math.min(dLeft, dRight), math.min(dTop, dBottom));
    rectErrSum += dRect;

    final nx = (p.dx - cx) / rx;
    final ny = (p.dy - cy) / ry;
    final radial = math.sqrt(nx * nx + ny * ny);
    ellipseErrSum += (radial - 1.0).abs();
  }
  final avgRectErr = rectErrSum / rawPoints.length;
  final avgEllipseErr = ellipseErrSum / rawPoints.length;
  final minDim = math.min(bounds.width, bounds.height);
  final normRectErr = avgRectErr / (minDim * 0.5);

  if (normTriErr < normRectErr * 0.85 &&
      normTriErr < avgEllipseErr * 0.85 &&
      normTriErr <= 0.22) {
    final centroid = Offset(
      (v0.dx + v1.dx + v2.dx) / 3.0,
      (v0.dy + v1.dy + v2.dy) / 3.0,
    );
    return QuickShapeMatch(
      kind: QuickShapeKind.triangle,
      anchor: centroid,
      handle: last,
      points: [v0, v1, v2, v0],
      vertices: [v0, v1, v2],
    );
  }
  if (normRectErr <= avgEllipseErr && normRectErr <= 0.24) {
    final pts = shapePolyline(ShapeKind.rectangle, bounds.topLeft, bounds.bottomRight);
    if (pts != null) {
      return QuickShapeMatch(
        kind: QuickShapeKind.rectangle,
        anchor: bounds.center,
        handle: last,
        points: pts,
      );
    }
  }
  if (avgEllipseErr <= 0.24) {
    final aspect = bounds.width / bounds.height;
    if (aspect >= 0.85 && aspect <= 1.18) {
      final r = (rx + ry) * 0.5;
      final pts = shapePolyline(
        ShapeKind.ellipse,
        Offset(cx - r, cy - r),
        Offset(cx + r, cy + r),
      );
      if (pts != null) {
        return QuickShapeMatch(
          kind: QuickShapeKind.ellipse,
          anchor: bounds.center,
          handle: last,
          points: pts,
          isCircle: true,
        );
      }
    }
    final pts = shapePolyline(ShapeKind.ellipse, bounds.topLeft, bounds.bottomRight);
    if (pts != null) {
      return QuickShapeMatch(
        kind: QuickShapeKind.ellipse,
        anchor: bounds.center,
        handle: last,
        points: pts,
      );
    }
  }
  return null;
}

/// Recognizes a hand-drawn straight line, arrow, triangle, rectangle, or
/// circle/ellipse when the user pauses at the end of a pen or highlighter
/// stroke (QuickShape).
List<Offset>? recognizeQuickShape(
  List<Offset> rawPoints, {
  bool lineOnly = false,
}) => recognizeQuickShapeMatch(rawPoints, lineOnly: lineOnly)?.points;

Rect boundsOfPoints(Iterable<Offset> points) {
  var minX = double.infinity, minY = double.infinity;
  var maxX = -double.infinity, maxY = -double.infinity;
  for (final point in points) {
    minX = math.min(minX, point.dx);
    minY = math.min(minY, point.dy);
    maxX = math.max(maxX, point.dx);
    maxY = math.max(maxY, point.dy);
  }
  if (!minX.isFinite) return Rect.zero;
  return Rect.fromLTRB(minX, minY, maxX, maxY);
}

bool pointInPolygon(Offset point, List<Offset> polygon) {
  if (polygon.length < 3) return false;
  var inside = false;
  for (var i = 0, j = polygon.length - 1; i < polygon.length; j = i++) {
    final a = polygon[i];
    final b = polygon[j];
    final intersects =
        ((a.dy > point.dy) != (b.dy > point.dy)) &&
        (point.dx < (b.dx - a.dx) * (point.dy - a.dy) / (b.dy - a.dy) + a.dx);
    if (intersects) inside = !inside;
  }
  return inside;
}

double _cross(Offset p, Offset q, Offset r) =>
    (q.dx - p.dx) * (r.dy - p.dy) - (q.dy - p.dy) * (r.dx - p.dx);

bool _approximatelyZero(double value) => value.abs() <= 1e-9;

bool _onSegment(Offset a, Offset b, Offset point) {
  const epsilon = 1e-9;
  return point.dx >= math.min(a.dx, b.dx) - epsilon &&
      point.dx <= math.max(a.dx, b.dx) + epsilon &&
      point.dy >= math.min(a.dy, b.dy) - epsilon &&
      point.dy <= math.max(a.dy, b.dy) + epsilon &&
      _approximatelyZero(_cross(a, b, point));
}

bool _segmentsIntersect(Offset a, Offset b, Offset c, Offset d) {
  final d1 = _cross(a, b, c);
  final d2 = _cross(a, b, d);
  final d3 = _cross(c, d, a);
  final d4 = _cross(c, d, b);
  if (_approximatelyZero(d1) && _onSegment(a, b, c)) return true;
  if (_approximatelyZero(d2) && _onSegment(a, b, d)) return true;
  if (_approximatelyZero(d3) && _onSegment(c, d, a)) return true;
  if (_approximatelyZero(d4) && _onSegment(c, d, b)) return true;
  return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) &&
      ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0));
}

bool rectIntersectsPolygon(Rect rect, List<Offset> polygon) {
  if (polygon.isEmpty) return false;
  final corners = [rect.topLeft, rect.topRight, rect.bottomRight, rect.bottomLeft];
  for (final point in polygon) {
    if (rect.contains(point)) return true;
  }
  for (final corner in corners) {
    if (pointInPolygon(corner, polygon)) return true;
  }
  for (var i = 0; i < polygon.length; i++) {
    final a = polygon[i];
    final b = polygon[(i + 1) % polygon.length];
    for (var j = 0; j < 4; j++) {
      if (_segmentsIntersect(a, b, corners[j], corners[(j + 1) % 4])) return true;
    }
  }
  return false;
}

/// Removes the disk around [point] from a stroke using exact analytical
/// segment-circle intersections, returning the remaining zero, one, or many
/// stroke pieces without inflating point counts. Keeps pressure and style.
List<StrokeElement> splitStroke(StrokeElement stroke, Offset point, double radius) {
  final rawPoints = stroke.points;
  if (rawPoints.isEmpty) return const [];
  final r2 = radius * radius;
  bool inside(Offset o) {
    final dx = o.dx - point.dx;
    final dy = o.dy - point.dy;
    return dx * dx + dy * dy <= r2;
  }

  if (rawPoints.length == 1) {
    if (inside(rawPoints.first.offset)) return const [];
    return [
      StrokeElement(
        id: IdGenerator.next(),
        color: stroke.color,
        width: stroke.width,
        opacity: stroke.opacity,
        highlighter: stroke.highlighter,
        brush: stroke.brush,
        fromElementId: stroke.fromElementId,
        toElementId: stroke.toElementId,
        points: rawPoints,
      ),
    ];
  }

  StrokePoint lerpPoint(StrokePoint a, StrokePoint b, double t) => StrokePoint(
    Offset.lerp(a.offset, b.offset, t)!,
    a.pressure + (b.pressure - a.pressure) * t,
  );

  final segments = <List<StrokePoint>>[];
  var current = <StrokePoint>[];

  void appendPoint(StrokePoint p) {
    if (current.isEmpty || (current.last.offset - p.offset).distanceSquared > 1e-6) {
      current.add(p);
    }
  }

  void flushSegment() {
    if (current.isNotEmpty) {
      segments.add(current);
      current = <StrokePoint>[];
    }
  }

  for (var i = 1; i < rawPoints.length; i++) {
    final a = rawPoints[i - 1];
    final b = rawPoints[i];
    final ax = a.offset.dx - point.dx;
    final ay = a.offset.dy - point.dy;
    final dx = b.offset.dx - a.offset.dx;
    final dy = b.offset.dy - a.offset.dy;
    final qa = dx * dx + dy * dy;

    if (qa < 1e-9) {
      if (!inside(a.offset)) {
        appendPoint(a);
      } else {
        flushSegment();
      }
      continue;
    }

    final qb = 2.0 * (ax * dx + ay * dy);
    final qc = ax * ax + ay * ay - r2;
    final disc = qb * qb - 4.0 * qa * qc;

    if (disc <= 0) {
      // Segment never enters the eraser disk.
      appendPoint(a);
      appendPoint(b);
      continue;
    }

    final sqrtDisc = math.sqrt(disc);
    final t1 = (-qb - sqrtDisc) / (2.0 * qa);
    final t2 = (-qb + sqrtDisc) / (2.0 * qa);

    if (t2 <= 0.0 || t1 >= 1.0) {
      // Intersection lies completely outside [0, 1].
      appendPoint(a);
      appendPoint(b);
      continue;
    }

    if (t1 <= 0.0 && t2 >= 1.0) {
      // Entire segment is inside the eraser disk.
      flushSegment();
      continue;
    }

    if (t1 > 0.0 && t1 < 1.0) {
      // Segment enters the disk at t1.
      appendPoint(a);
      appendPoint(lerpPoint(a, b, t1));
      flushSegment();
    } else {
      // Starts inside the disk.
      flushSegment();
    }

    if (t2 > 0.0 && t2 < 1.0) {
      // Segment exits the disk at t2.
      appendPoint(lerpPoint(a, b, t2));
      appendPoint(b);
    }
  }
  flushSegment();

  return [
    for (final segment in segments)
      if (segment.length >= 2 ||
          (segment.length == 1 && !inside(segment.first.offset)))
        StrokeElement(
          id: IdGenerator.next(),
          color: stroke.color,
          width: stroke.width,
          opacity: stroke.opacity,
          highlighter: stroke.highlighter,
          brush: stroke.brush,
          fromElementId: stroke.fromElementId,
          toElementId: stroke.toElementId,
          points: segment,
        ),
  ];
}

/// Sweeps a circular eraser along segment [from] -> [to] and returns the
/// remaining stroke pieces without tunneling on fast drags.
List<StrokeElement> splitStrokeBySegment(
  StrokeElement stroke,
  Offset from,
  Offset to,
  double radius,
) {
  final dist = (to - from).distance;
  if (!dist.isFinite || radius <= 0) {
    return splitStroke(stroke, to, radius);
  }
  final steps = dist <= radius * 0.35
      ? 1
      : (dist / math.max(1.0, radius * 0.45)).ceil().clamp(1, 64);
  var pieces = <StrokeElement>[stroke];
  for (var step = 1; step <= steps && pieces.isNotEmpty; step++) {
    final center = Offset.lerp(from, to, step / steps)!;
    final next = <StrokeElement>[];
    for (final piece in pieces) {
      if (strokeTouches(piece, center, radius)) {
        next.addAll(splitStroke(piece, center, radius));
      } else {
        next.add(piece);
      }
    }
    pieces = next;
  }
  if (dist <= radius * 0.35 && pieces.isNotEmpty) {
    // A very short drag still sweeps the disk across both endpoints.
    final next = <StrokeElement>[];
    for (final piece in pieces) {
      if (strokeTouches(piece, from, radius)) {
        next.addAll(splitStroke(piece, from, radius));
      } else {
        next.add(piece);
      }
    }
    pieces = next;
  }
  return pieces;
}

Rect normalizeImageCrop(ImageElement element) {
  var left = element.cropLeft.clamp(0.0, 1.0).toDouble();
  var top = element.cropTop.clamp(0.0, 1.0).toDouble();
  var right = element.cropRight.clamp(0.0, 1.0).toDouble();
  var bottom = element.cropBottom.clamp(0.0, 1.0).toDouble();
  const minFraction = 0.05;
  if (right - left < minFraction) {
    if (left > 1 - minFraction) {
      left = 1 - minFraction;
      right = 1;
    } else {
      right = left + minFraction;
    }
  }
  if (bottom - top < minFraction) {
    if (top > 1 - minFraction) {
      top = 1 - minFraction;
      bottom = 1;
    } else {
      bottom = top + minFraction;
    }
  }
  return Rect.fromLTRB(left, top, right, bottom);
}

int normalizeImageRotation(int degrees) {
  final turns = (degrees / 90).round();
  return ((turns % 4) + 4) % 4 * 90;
}

/// Inverse-rotated hit-test for rotated rectangular canvas elements (text,
/// image, attachment). Transforms [point] into the element's unrotated local
/// box around [rect.center].
bool rotatedRectContains(
  Rect rect,
  double rotationDegrees,
  Offset point, {
  double inflate = 0,
}) {
  final norm = normalizeElementRotation(rotationDegrees);
  if (norm < 1e-4 || (360.0 - norm) < 1e-4) {
    return rect.inflate(inflate).contains(point);
  }
  final rad = -norm * math.pi / 180.0;
  final cosA = math.cos(rad);
  final sinA = math.sin(rad);
  final c = rect.center;
  final dx = point.dx - c.dx;
  final dy = point.dy - c.dy;
  final local = Offset(
    c.dx + dx * cosA - dy * sinA,
    c.dy + dx * sinA + dy * cosA,
  );
  return rect.inflate(inflate).contains(local);
}

/// Returns the 4 world-space corners of [rect] rotated by [rotationDegrees]
/// around its center.
List<Offset> rotatedRectCorners(Rect rect, double rotationDegrees) {
  final norm = normalizeElementRotation(rotationDegrees);
  if (norm < 1e-4 || (360.0 - norm) < 1e-4) {
    return [rect.topLeft, rect.topRight, rect.bottomRight, rect.bottomLeft];
  }
  final rad = norm * math.pi / 180.0;
  final cosA = math.cos(rad);
  final sinA = math.sin(rad);
  final c = rect.center;
  Offset rot(Offset o) {
    final dx = o.dx - c.dx;
    final dy = o.dy - c.dy;
    return Offset(c.dx + dx * cosA - dy * sinA, c.dy + dx * sinA + dy * cosA);
  }
  return [
    rot(rect.topLeft),
    rot(rect.topRight),
    rot(rect.bottomRight),
    rot(rect.bottomLeft),
  ];
}

bool rotatedRectIntersectsPolygon(
  Rect rect,
  double rotationDegrees,
  List<Offset> polygon,
) {
  if (polygon.isEmpty) return false;
  final corners = rotatedRectCorners(rect, rotationDegrees);
  for (final p in polygon) {
    if (rotatedRectContains(rect, rotationDegrees, p)) return true;
  }
  for (final corner in corners) {
    if (pointInPolygon(corner, polygon)) return true;
  }
  for (var i = 0; i < polygon.length; i++) {
    final a = polygon[i];
    final b = polygon[(i + 1) % polygon.length];
    for (var j = 0; j < 4; j++) {
      if (_segmentsIntersect(a, b, corners[j], corners[(j + 1) % 4])) return true;
    }
  }
  return false;
}

bool hasInfiniteContent(PageModel page, {Set<String> hiddenIds = const {}}) {
  for (final layer in page.layers) {
    if (!layer.visible) continue;
    for (final element in layer.elements) {
      if (hiddenIds.isEmpty || !hiddenIds.contains(element.id)) return true;
    }
  }
  return false;
}

/// Visible content bounds of an infinite canvas, padded and converted to a
/// sane fallback box when the canvas is empty.
Rect infiniteContentBounds(
  PageModel page, {
  double padding = 32,
  Set<String> hiddenIds = const {},
}) {
  Rect? result;
  void include(Rect bounds) {
    result = result == null ? bounds : result!.expandToInclude(bounds);
  }

  for (final layer in page.layers) {
    if (!layer.visible) continue;
    for (final element in layer.elements) {
      if (hiddenIds.isNotEmpty && hiddenIds.contains(element.id)) continue;
      final b = visualElementBounds(element);
      if (b.isFinite) include(b);
    }
  }
  if (result == null) return const Rect.fromLTWH(0, 0, 1000, 700);
  return result!.inflate(padding);
}

/// Visible bounds after element transforms (e.g. 90° rotated images).
Rect visualElementBounds(CanvasElement element) => element.visualBounds;
