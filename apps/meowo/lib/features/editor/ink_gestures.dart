import 'dart:math' as math;
import 'dart:ui';

import '../../core/models.dart';

/// Declarative interaction policy for [CanvasView], isolating pointer input
/// structurally so presentation and reader modes can never leak ink mutations.
enum CanvasInteractionPolicy {
  /// Full authoring surface (drawing, erasing, selection, inline editing).
  annotate,

  /// Book reading mode (edge taps, swipes, text selection, chrome toggle).
  reader,

  /// Mindmap Active-Recall Presentation Mode (strictly pan & pinch only).
  presentation;

  bool get allowsInkMutation => this == CanvasInteractionPolicy.annotate;
  bool get allowsMultiFingerUndo => this == CanvasInteractionPolicy.annotate;
  bool get allowsStylusHover => this == CanvasInteractionPolicy.annotate;
  bool get allowsCanvasOverlays => this != CanvasInteractionPolicy.presentation;
}

/// Result returned when a completed pen stroke is recognized as an intentional
/// back-and-forth scribble-to-erase gesture.
class ScribbleEraseMatch {
  const ScribbleEraseMatch({
    required this.points,
    required this.bounds,
    required this.reversalCount,
  });

  final List<Offset> points;
  final Rect bounds;
  final int reversalCount;
}

bool _properSegsIntersect(Offset a, Offset b, Offset c, Offset d) {
  double cross(Offset o, Offset p, Offset q) =>
      (p.dx - o.dx) * (q.dy - o.dy) - (p.dy - o.dy) * (q.dx - o.dx);
  final d1 = cross(c, d, a);
  final d2 = cross(c, d, b);
  final d3 = cross(a, b, c);
  final d4 = cross(a, b, d);
  return ((d1 > 0 && d2 < 0) || (d1 < 0 && d2 > 0)) &&
      ((d3 > 0 && d4 < 0) || (d3 < 0 && d4 > 0));
}

bool _hasNonAdjacentSelfIntersection(List<Offset> rawPoints) {
  // Decimate to <= 80 vertices so worst-case pair checks stay < 3,200 ops (~0.05ms).
  final stride = math.max(1, (rawPoints.length / 80).ceil());
  final pts = <Offset>[];
  for (var i = 0; i < rawPoints.length; i += stride) {
    pts.add(rawPoints[i]);
  }
  if (pts.last != rawPoints.last) pts.add(rawPoints.last);
  final segCount = pts.length - 1;
  for (var i = 0; i < segCount; i++) {
    final a = pts[i];
    final b = pts[i + 1];
    for (var j = i + 2; j < segCount; j++) {
      if (_properSegsIntersect(a, b, pts[j], pts[j + 1])) return true;
    }
  }
  return false;
}

/// Returns unit direction vector stepping away from [vertexIdx] in [stepDir]
/// (`-1` backward, `+1` forward) until at least [minDist] is covered.
Offset? _localTangent(
  List<Offset> pts,
  int vertexIdx,
  int stepDir, {
  double minDist = 10.0,
}) {
  final origin = pts[vertexIdx];
  var cursor = vertexIdx + stepDir;
  Offset? chosen;
  while (cursor >= 0 && cursor < pts.length) {
    final delta = pts[cursor] - origin;
    if (delta.distance >= minDist) {
      chosen = delta;
      break;
    }
    cursor += stepDir;
  }
  if (chosen == null) {
    final fallbackIdx = (vertexIdx + stepDir).clamp(0, pts.length - 1);
    final delta = pts[fallbackIdx] - origin;
    if (delta.distance < 1e-3) return null;
    chosen = delta;
  }
  final d = chosen.distance;
  if (!d.isFinite || d < 1e-3) return null;
  return Offset(chosen.dx / d, chosen.dy / d);
}

/// Recognizes an intentional GoodNotes-style back-and-forth scribble gesture
/// at ANY orientation (horizontal, diagonal, or vertical) while strictly
/// rejecting cursive handwriting (`"mmmm"`, `"www"`), capital letters (`"M"`,
/// `"W"`, `"Z"`), double-circled words, spirals, figure-8s, underlines, and
/// short marks.
///
/// Callers should additionally verify that:
/// 1. The stroke is a non-highlighter, non-tape pen stroke.
/// 2. The scribble actually intersects >= 1 unlocked, non-connector, non-tape
///    stroke on the page (so freehand shading on blank paper is never lost).
ScribbleEraseMatch? detectScribbleToErase(List<Offset> rawPoints) {
  if (rawPoints.length < 10) return null;

  var totalLength = 0.0;
  var sumX = 0.0;
  var sumY = 0.0;
  var minX = double.infinity;
  var minY = double.infinity;
  var maxX = double.negativeInfinity;
  var maxY = double.negativeInfinity;

  for (var i = 0; i < rawPoints.length; i++) {
    final p = rawPoints[i];
    if (!p.dx.isFinite || !p.dy.isFinite) return null;
    sumX += p.dx;
    sumY += p.dy;
    if (p.dx < minX) minX = p.dx;
    if (p.dy < minY) minY = p.dy;
    if (p.dx > maxX) maxX = p.dx;
    if (p.dy > maxY) maxY = p.dy;
    if (i > 0) {
      totalLength += (p - rawPoints[i - 1]).distance;
    }
  }
  if (!totalLength.isFinite || totalLength < 90.0) return null;

  // Principal axis via 2x2 covariance eigenvector so diagonal & vertical
  // scribbles work identically to horizontal scribbles.
  final n = rawPoints.length;
  final meanX = sumX / n;
  final meanY = sumY / n;
  var cxx = 0.0;
  var cyy = 0.0;
  var cxy = 0.0;
  for (final p in rawPoints) {
    final dx = p.dx - meanX;
    final dy = p.dy - meanY;
    cxx += dx * dx;
    cyy += dy * dy;
    cxy += dx * dy;
  }
  final theta = 0.5 * math.atan2(2.0 * cxy, cxx - cyy);
  final majorX = math.cos(theta);
  final majorY = math.sin(theta);
  final minorX = -majorY;
  final minorY = majorX;

  var minMajor = double.infinity;
  var maxMajor = double.negativeInfinity;
  var minMinor = double.infinity;
  var maxMinor = double.negativeInfinity;
  final projMajor = List<double>.filled(n, 0.0);

  for (var i = 0; i < n; i++) {
    final dx = rawPoints[i].dx - meanX;
    final dy = rawPoints[i].dy - meanY;
    final u = dx * majorX + dy * majorY;
    final v = dx * minorX + dy * minorY;
    projMajor[i] = u;
    if (u < minMajor) minMajor = u;
    if (u > maxMajor) maxMajor = u;
    if (v < minMinor) minMinor = v;
    if (v > maxMinor) maxMinor = v;
  }

  final majorSpan = maxMajor - minMajor;
  final minorSpan = maxMinor - minMinor;
  if (majorSpan < 22.0) return null;
  // Tight compactness guard: reject tall/square letters ("W", "M") and wide blobs.
  if (minorSpan > math.min(95.0, majorSpan * 0.65)) return null;
  // Fold-density check: cursive "mmmm" progresses monotonically (ratio ~1.4),
  // while back-and-forth scribbling retraces the same span (>= 2.4x).
  if (totalLength / majorSpan < 2.4) return null;

  // Segment stroke into monotonic legs along the major axis with 14pt hysteresis
  // and record the raw vertex index of each turnaround peak.
  const minLegTravel = 14.0;
  var legStart = projMajor[0];
  var legExtreme = projMajor[0];
  var legExtremeIdx = 0;
  var direction = 0; // +1 increasing, -1 decreasing
  final legs = <({double lo, double hi})>[];
  final turnIndices = <int>[];

  for (var i = 1; i < n; i++) {
    final u = projMajor[i];
    if (direction == 0) {
      final delta = u - legStart;
      if (delta.abs() >= minLegTravel) {
        direction = delta > 0 ? 1 : -1;
        legExtreme = u;
        legExtremeIdx = i;
      }
      continue;
    }
    if (direction > 0) {
      if (u > legExtreme) {
        legExtreme = u;
        legExtremeIdx = i;
      } else if (legExtreme - u >= minLegTravel) {
        legs.add((lo: legStart, hi: legExtreme));
        turnIndices.add(legExtremeIdx);
        legStart = legExtreme;
        legExtreme = u;
        legExtremeIdx = i;
        direction = -1;
      }
    } else {
      if (u < legExtreme) {
        legExtreme = u;
        legExtremeIdx = i;
      } else if (u - legExtreme >= minLegTravel) {
        legs.add((lo: legExtreme, hi: legStart));
        turnIndices.add(legExtremeIdx);
        legStart = legExtreme;
        legExtreme = u;
        legExtremeIdx = i;
        direction = 1;
      }
    }
  }
  if (direction != 0 && (legExtreme - legStart).abs() >= minLegTravel) {
    legs.add((
      lo: math.min(legStart, legExtreme),
      hi: math.max(legStart, legExtreme),
    ));
  }

  final reversals = legs.length - 1;
  if (reversals < 3) return null;

  // Consecutive legs must overlap substantially along the major axis.
  var overlappingPairs = 0;
  for (var i = 1; i < legs.length; i++) {
    final a = legs[i - 1];
    final b = legs[i];
    final overlap = math.min(a.hi, b.hi) - math.max(a.lo, b.lo);
    final shorter = math.max(1.0, math.min(a.hi - a.lo, b.hi - b.lo));
    if (overlap / shorter >= 0.48) {
      overlappingPairs++;
    }
  }
  if (overlappingPairs < reversals - 1) return null;

  // Hairpin turnaround check: true back-and-forth scribbles reverse direction
  // sharply (incoming vs outgoing chords point nearly opposite: dot < -0.25,
  // turn > 104°), whereas circles, ellipses, spirals, and figure-8s curve
  // smoothly around their extremes!
  var sharpTurns = 0;
  for (final idx in turnIndices) {
    final back = _localTangent(rawPoints, idx, -1, minDist: 10.0);
    final fwd = _localTangent(rawPoints, idx, 1, minDist: 10.0);
    if (back == null || fwd == null) continue;
    // Incoming velocity points along (-back); outgoing velocity points along fwd.
    // Hairpin turnaround means (-back) · fwd < -0.25 <=> back · fwd > 0.25.
    final cosAngle = back.dx * fwd.dx + back.dy * fwd.dy;
    if (cosAngle > 0.25) {
      sharpTurns++;
    }
  }
  if (sharpTurns < reversals - 1) return null;

  // Distinguish 3-reversal letters (narrow "M"/"W"/"Z", 0 self-intersections)
  // from genuine scribbles: require >= 4 reversals (5 passes) OR a 3-reversal
  // stroke that actually self-intersects itself!
  if (reversals == 3 && !_hasNonAdjacentSelfIntersection(rawPoints)) {
    return null;
  }

  return ScribbleEraseMatch(
    points: List<Offset>.unmodifiable(rawPoints),
    bounds: Rect.fromLTRB(minX, minY, maxX, maxY),
    reversalCount: reversals,
  );
}

/// Snaps a nearly-horizontal or nearly-vertical freehand highlighter stroke
/// into a crisp, publication-grade straight highlight band on pen-lift.
///
/// Curved, circled, diagonal, or short highlighter marks return `null` so they
/// remain 100% freeform.
List<Offset>? trySnapStraightHighlighter(List<Offset> rawPoints) {
  if (rawPoints.length < 2) return null;
  var pathLength = 0.0;
  var minX = double.infinity;
  var maxX = double.negativeInfinity;
  var minY = double.infinity;
  var maxY = double.negativeInfinity;
  for (var i = 0; i < rawPoints.length; i++) {
    final p = rawPoints[i];
    if (!p.dx.isFinite || !p.dy.isFinite) return null;
    if (p.dx < minX) minX = p.dx;
    if (p.dx > maxX) maxX = p.dx;
    if (p.dy < minY) minY = p.dy;
    if (p.dy > maxY) maxY = p.dy;
    if (i > 0) {
      pathLength += (p - rawPoints[i - 1]).distance;
    }
  }
  final first = rawPoints.first;
  final last = rawPoints.last;
  final chord = (last - first).distance;
  if (!chord.isFinite || chord < 36.0) return null;
  if (pathLength / chord > 1.12) return null;

  final dx = last.dx - first.dx;
  final dy = last.dy - first.dy;
  final angleDeg = (math.atan2(dy, dx).abs() * 180.0 / math.pi);
  const axisToleranceDeg = 8.0;
  final isHorizontal =
      angleDeg <= axisToleranceDeg || (180.0 - angleDeg) <= axisToleranceDeg;
  final isVertical = (90.0 - angleDeg).abs() <= axisToleranceDeg;
  if (!isHorizontal && !isVertical) return null;

  final maxAllowedDev = math.max(9.0, chord * 0.08);
  if (isHorizontal) {
    final centerY = (minY + maxY) * 0.5;
    for (final p in rawPoints) {
      if ((p.dy - centerY).abs() > maxAllowedDev) return null;
    }
    return [Offset(first.dx, centerY), Offset(last.dx, centerY)];
  } else {
    final centerX = (minX + maxX) * 0.5;
    for (final p in rawPoints) {
      if ((p.dx - centerX).abs() > maxAllowedDev) return null;
    }
    return [Offset(centerX, first.dy), Offset(centerX, last.dy)];
  }
}

/// Applies a natural calligraphic exit taper to the tail samples of Fountain
/// and Brush pen strokes so fast flicks end in crisp, expressive tips instead
/// of blunt round caps.
List<double> applyCalligraphicTailTaper(
  List<Offset> points,
  List<double> pressures,
  BrushKind brush,
) {
  if ((brush != BrushKind.fountain && brush != BrushKind.brush) ||
      points.length < 6 ||
      pressures.length != points.length) {
    return pressures;
  }
  final lastSeg = (points.last - points[points.length - 2]).distance;
  if (!lastSeg.isFinite || lastSeg < 1.2) {
    return pressures;
  }
  final out = List<double>.from(pressures);
  final taperCount = (points.length ~/ 6).clamp(3, 6);
  final startIdx = points.length - taperCount;
  // Slightly stronger taper on fast brush flicks than subtle fountain lift.
  final minFactor = brush == BrushKind.brush ? 0.22 : 0.34;
  for (var i = 0; i < taperCount; i++) {
    final idx = startIdx + i;
    final base = out[idx].isFinite ? out[idx] : 0.5;
    final t = (i + 1) / taperCount; // (0, 1]
    // Quadratic ease-out taper toward the tip.
    final factor = 1.0 - (1.0 - minFactor) * (t * t);
    out[idx] = (base * factor).clamp(0.12, 1.0).toDouble();
  }
  return out;
}

/// Shared post-processing pipeline for a completed ink/highlighter stroke
/// across `CanvasView`, `ZoomWindowPanel`, and `ReaderScrollView`.
({
  int erasedCount,
  List<Offset> points,
  List<double> pressures,
}) postProcessCompletedStroke({
  required List<Offset> points,
  required List<double> pressures,
  required bool highlighter,
  required BrushKind brush,
  required double strokeWidth,
  required bool wasQuickShapeSnapped,
  required bool wasRulerSnapped,
  required bool scribbleToEraseEnabled,
  required bool smartStraightHighlighterEnabled,
  required int Function(List<Offset> scribblePoints, double extraRadius)
      tryScribbleErase,
}) {
  if (points.isEmpty) {
    return (erasedCount: 0, points: points, pressures: pressures);
  }
  // 1. Scribble-to-Erase: strictly non-highlighter, non-tape pen gesture.
  if (!highlighter &&
      !wasQuickShapeSnapped &&
      !wasRulerSnapped &&
      brush != BrushKind.tape &&
      scribbleToEraseEnabled) {
    final scribble = detectScribbleToErase(points);
    if (scribble != null) {
      final erased = tryScribbleErase(
        scribble.points,
        math.max(4.0, strokeWidth * 0.65),
      );
      if (erased > 0) {
        return (erasedCount: erased, points: const [], pressures: const []);
      }
    }
  }
  // 2. Smart Straight-Line Highlighter.
  var outPoints = points;
  var outPressures = pressures;
  if (highlighter &&
      !wasQuickShapeSnapped &&
      !wasRulerSnapped &&
      smartStraightHighlighterEnabled) {
    final straight = trySnapStraightHighlighter(outPoints);
    if (straight != null) {
      outPoints = straight;
      outPressures = List<double>.filled(straight.length, 1.0);
    }
  }
  // 3. Calligraphic tail taper on Fountain & Brush pens.
  if (!highlighter && !wasQuickShapeSnapped && !wasRulerSnapped) {
    outPressures = applyCalligraphicTailTaper(outPoints, outPressures, brush);
  }
  return (erasedCount: 0, points: outPoints, pressures: outPressures);
}
