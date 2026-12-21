import 'dart:math' as math;
import 'dart:ui' show Offset, Rect, Size;

enum SnapGuideKind { center, edge }

/// A single hairline visual guide rendered on the 120Hz canvas overlay while
/// dragging elements into magnetic alignment.
class SnapGuideLine {
  const SnapGuideLine({
    required this.start,
    required this.end,
    required this.kind,
  });

  final Offset start;
  final Offset end;
  final SnapGuideKind kind;

  @override
  bool operator ==(Object other) =>
      other is SnapGuideLine &&
      start == other.start &&
      end == other.end &&
      kind == other.kind;

  @override
  int get hashCode => Object.hash(start, end, kind);
}

class TranslationSnapResult {
  const TranslationSnapResult({
    required this.delta,
    required this.guides,
    required this.snappedX,
    required this.snappedY,
  });

  final Offset delta;
  final List<SnapGuideLine> guides;
  final bool snappedX;
  final bool snappedY;

  bool get snapped => snappedX || snappedY;
}

class RotationSnapResult {
  const RotationSnapResult({
    required this.radians,
    required this.displayDegrees,
    required this.snapped,
  });

  final double radians;
  final double displayDegrees;
  final bool snapped;
}

/// Computes magnetic X/Y translation snapping against page centerlines and
/// visible sibling element edges/centers. Pure geometry with zero allocations
/// outside the active drag gesture.
TranslationSnapResult computeTranslationSnap({
  required Rect startBounds,
  required Offset rawDelta,
  Size? pageSize,
  required List<Rect> siblingBounds,
  required double threshold,
  bool axisLock = false,
}) {
  var dx = rawDelta.dx;
  var dy = rawDelta.dy;
  var lockX = false;
  var lockY = false;
  if (axisLock) {
    if (dx.abs() >= dy.abs()) {
      dy = 0.0;
      lockY = true;
    } else {
      dx = 0.0;
      lockX = true;
    }
  }
  if (!threshold.isFinite || threshold <= 0) {
    return TranslationSnapResult(
      delta: Offset(dx, dy),
      guides: const [],
      snappedX: false,
      snappedY: false,
    );
  }

  final moving = startBounds.shift(Offset(dx, dy));
  final movingXs = [moving.left, moving.center.dx, moving.right];
  final movingYs = [moving.top, moving.center.dy, moving.bottom];

  double? bestDx;
  double bestDistX = threshold;
  double? guideX;
  double guideXTargetTop = moving.top;
  double guideXTargetBottom = moving.bottom;
  SnapGuideKind guideXKind = SnapGuideKind.edge;

  double? bestDy;
  double bestDistY = threshold;
  double? guideY;
  double guideYTargetLeft = moving.left;
  double guideYTargetRight = moving.right;
  SnapGuideKind guideYKind = SnapGuideKind.edge;

  void testX(
    double targetX,
    double spanTop,
    double spanBottom,
    SnapGuideKind kind,
  ) {
    if (lockX) return;
    for (final mx in movingXs) {
      final diff = targetX - mx;
      final dist = diff.abs();
      if (bestDx == null ? dist <= bestDistX : dist < bestDistX) {
        bestDistX = dist;
        bestDx = diff;
        guideX = targetX;
        guideXTargetTop = spanTop;
        guideXTargetBottom = spanBottom;
        guideXKind = kind;
      }
    }
  }

  void testY(
    double targetY,
    double spanLeft,
    double spanRight,
    SnapGuideKind kind,
  ) {
    if (lockY) return;
    for (final my in movingYs) {
      final diff = targetY - my;
      final dist = diff.abs();
      if (bestDy == null ? dist <= bestDistY : dist < bestDistY) {
        bestDistY = dist;
        bestDy = diff;
        guideY = targetY;
        guideYTargetLeft = spanLeft;
        guideYTargetRight = spanRight;
        guideYKind = kind;
      }
    }
  }

  // Test page centerlines FIRST so strict `<` preserves centerline priority on ties.
  if (pageSize != null && pageSize.width > 0 && pageSize.height > 0) {
    testX(pageSize.width * 0.5, 0.0, pageSize.height, SnapGuideKind.center);
    testY(pageSize.height * 0.5, 0.0, pageSize.width, SnapGuideKind.center);
  }

  for (final sib in siblingBounds) {
    if (sib.isEmpty || !sib.isFinite) continue;
    testX(sib.left, sib.top, sib.bottom, SnapGuideKind.edge);
    testX(sib.center.dx, sib.top, sib.bottom, SnapGuideKind.center);
    testX(sib.right, sib.top, sib.bottom, SnapGuideKind.edge);

    testY(sib.top, sib.left, sib.right, SnapGuideKind.edge);
    testY(sib.center.dy, sib.left, sib.right, SnapGuideKind.center);
    testY(sib.bottom, sib.left, sib.right, SnapGuideKind.edge);
  }

  if (bestDx != null) dx += bestDx!;
  if (bestDy != null) dy += bestDy!;
  final snappedRect = startBounds.shift(Offset(dx, dy));

  final guides = <SnapGuideLine>[];
  if (bestDx != null && guideX != null) {
    final top = math.min(snappedRect.top, guideXTargetTop);
    final bottom = math.max(snappedRect.bottom, guideXTargetBottom);
    guides.add(
      SnapGuideLine(
        start: Offset(guideX!, top - 10.0),
        end: Offset(guideX!, bottom + 10.0),
        kind: guideXKind,
      ),
    );
  }
  if (bestDy != null && guideY != null) {
    final left = math.min(snappedRect.left, guideYTargetLeft);
    final right = math.max(snappedRect.right, guideYTargetRight);
    guides.add(
      SnapGuideLine(
        start: Offset(left - 10.0, guideY!),
        end: Offset(right + 10.0, guideY!),
        kind: guideYKind,
      ),
    );
  }

  return TranslationSnapResult(
    delta: Offset(dx, dy),
    guides: guides,
    snappedX: bestDx != null,
    snappedY: bestDy != null,
  );
}

/// Computes magnetic angle detents during selection rotation.
///
/// Snaps gently within [thresholdDegrees] of 45° multiples (`0°, ±45°, ±90°,
/// ±135°, 180°`), or locks strictly to 15° steps when [strict15Deg] is true.
RotationSnapResult computeRotationSnap(
  double rawRadians, {
  bool strict15Deg = false,
  double stepDegrees = 45.0,
  double thresholdDegrees = 4.5,
}) {
  if (!rawRadians.isFinite) {
    return const RotationSnapResult(
      radians: 0.0,
      displayDegrees: 0.0,
      snapped: false,
    );
  }
  final rawDeg = rawRadians * 180.0 / math.pi;
  if (strict15Deg) {
    final snappedDeg = (rawDeg / 15.0).round() * 15.0;
    return RotationSnapResult(
      radians: snappedDeg * math.pi / 180.0,
      displayDegrees: _normalizeDegrees(snappedDeg),
      snapped: true,
    );
  }
  final nearestDeg = (rawDeg / stepDegrees).round() * stepDegrees;
  if ((rawDeg - nearestDeg).abs() <= thresholdDegrees) {
    return RotationSnapResult(
      radians: nearestDeg * math.pi / 180.0,
      displayDegrees: _normalizeDegrees(nearestDeg),
      snapped: true,
    );
  }
  return RotationSnapResult(
    radians: rawRadians,
    displayDegrees: _normalizeDegrees(rawDeg),
    snapped: false,
  );
}

double _normalizeDegrees(double deg) {
  var d = deg % 360.0;
  if (d > 180.0) d -= 360.0;
  if (d <= -180.0) d += 360.0;
  return d == -0.0 ? 0.0 : d;
}
