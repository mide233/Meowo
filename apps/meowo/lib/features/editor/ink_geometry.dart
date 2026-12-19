import 'dart:math' as math;
import 'dart:ui';

import '../../core/ids.dart';
import '../../core/models.dart';

const Rect kInfiniteCanvasBounds = Rect.fromLTRB(-100000, -100000, 100000, 100000);
const Rect kInfiniteEmptyExportBounds = Rect.fromLTWH(0, 0, 1000, 700);

/// Geometric shape tools stored as ordinary polyline strokes (schema v2
/// unchanged).
enum ShapeKind { line, arrow, rectangle, ellipse }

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
  final width = (end.dx - start.dx).abs();
  final height = (end.dy - start.dy).abs();
  if (!width.isFinite || !height.isFinite) return null;
  if (width < minimumExtent && height < minimumExtent) return null;

  switch (kind) {
    case ShapeKind.line:
      return [start, end];
    case ShapeKind.arrow:
      final delta = end - start;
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
        end.dx - dirX * alongBack + perpX * side,
        end.dy - dirY * alongBack + perpY * side,
      );
      final wingB = Offset(
        end.dx - dirX * alongBack - perpX * side,
        end.dy - dirY * alongBack - perpY * side,
      );
      return [start, end, wingA, end, wingB];
    case ShapeKind.rectangle:
      final left = math.min(start.dx, end.dx);
      final top = math.min(start.dy, end.dy);
      final right = math.max(start.dx, end.dx);
      final bottom = math.max(start.dy, end.dy);
      final topLeft = Offset(left, top);
      return [
        topLeft,
        Offset(right, top),
        Offset(right, bottom),
        Offset(left, bottom),
        topLeft,
      ];
    case ShapeKind.ellipse:
      if (ellipseSegments < 3) return null;
      final left = math.min(start.dx, end.dx);
      final top = math.min(start.dy, end.dy);
      final right = math.max(start.dx, end.dx);
      final bottom = math.max(start.dy, end.dy);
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

double applyPressureCurve(double pressure, List<Offset> curve) {
  final points = normalizePressureCurve(curve);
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

double distanceToSegment(Offset point, Offset a, Offset b) {
  final dx = b.dx - a.dx;
  final dy = b.dy - a.dy;
  final lengthSquared = dx * dx + dy * dy;
  if (lengthSquared < 0.000001) return (point - a).distance;
  final t = (((point.dx - a.dx) * dx + (point.dy - a.dy) * dy) / lengthSquared)
      .clamp(0.0, 1.0)
      .toDouble();
  return (point - Offset(a.dx + dx * t, a.dy + dy * t)).distance;
}

bool strokeTouches(StrokeElement stroke, Offset point, double radius) {
  final points = stroke.points;
  if (points.isEmpty) return false;
  if (points.length == 1) {
    return (points.first.offset - point).distance <= radius;
  }
  for (var i = 1; i < points.length; i++) {
    if (distanceToSegment(point, points[i - 1].offset, points[i].offset) <= radius) {
      return true;
    }
  }
  return false;
}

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

/// Removes the disk around [point] from a stroke, returning the remaining
/// zero, one or many stroke pieces. Keeps pressure and style attributes.
List<StrokeElement> splitStroke(StrokeElement stroke, Offset point, double radius) {
  final samples = <StrokePoint>[];
  final rawPoints = stroke.points;
  if (rawPoints.length == 1) {
    samples.add(rawPoints.first);
  } else {
    for (var i = 1; i < rawPoints.length; i++) {
      final a = rawPoints[i - 1];
      final b = rawPoints[i];
      final length = (b.offset - a.offset).distance;
      final steps = math.max(1, (length / 1.5).ceil()).clamp(1, 4000);
      for (var step = 0; step < steps; step++) {
        final t = step / steps;
        samples.add(
          StrokePoint(
            Offset.lerp(a.offset, b.offset, t)!,
            a.pressure + (b.pressure - a.pressure) * t,
          ),
        );
      }
    }
    samples.add(rawPoints.last);
  }

  final segments = <List<StrokePoint>>[];
  var current = <StrokePoint>[];
  final radiusSquared = radius * radius;
  for (final sample in samples) {
    final dx = sample.offset.dx - point.dx;
    final dy = sample.offset.dy - point.dy;
    if (dx * dx + dy * dy <= radiusSquared) {
      if (current.isNotEmpty) {
        segments.add(current);
        current = <StrokePoint>[];
      }
    } else {
      current.add(sample);
    }
  }
  if (current.isNotEmpty) segments.add(current);
  return [
    for (final segment in segments)
      StrokeElement(
        id: IdGenerator.next(),
        color: stroke.color,
        width: stroke.width,
        opacity: stroke.opacity,
        highlighter: stroke.highlighter,
        points: segment,
      ),
  ];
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

bool hasInfiniteContent(PageModel page) {
  for (final layer in page.layers) {
    if (!layer.visible) continue;
    if (layer.elements.isNotEmpty) return true;
  }
  return false;
}

/// Visible content bounds of an infinite canvas, padded and converted to a
/// sane fallback box when the canvas is empty.
Rect infiniteContentBounds(PageModel page, {double padding = 32}) {
  Rect? result;
  void include(Rect bounds) {
    result = result == null ? bounds : result!.expandToInclude(bounds);
  }

  for (final layer in page.layers) {
    if (!layer.visible) continue;
    for (final element in layer.elements) {
      include(visualElementBounds(element));
    }
  }
  if (result == null) return const Rect.fromLTWH(0, 0, 1000, 700);
  return result!.inflate(padding);
}

/// Visible bounds after element transforms (e.g. 90° rotated images).
Rect visualElementBounds(CanvasElement element) => element.visualBounds;
