import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/features/editor/ink_geometry.dart';

void main() {
  group('shapePolyline', () {
    test('line returns the drag endpoints and permits zero width/height', () {
      const start = Offset(10, 20);
      const end = Offset(80, 60);
      expect(shapePolyline(ShapeKind.line, start, end), [start, end]);

      final vertical = shapePolyline(
        ShapeKind.line,
        const Offset(5, 0),
        const Offset(5, 40),
      );
      expect(vertical, const [Offset(5, 0), Offset(5, 40)]);
      expect(vertical!.every((p) => p.dx.isFinite && p.dy.isFinite), isTrue);

      final horizontal = shapePolyline(
        ShapeKind.line,
        const Offset(0, 7),
        const Offset(30, 7),
      );
      expect(horizontal, const [Offset(0, 7), Offset(30, 7)]);
    });

    test('arrow retraces the head wings with clamped length and finite points', () {
      const start = Offset(0, 0);
      const end = Offset(100, 0);
      final arrow = shapePolyline(ShapeKind.arrow, start, end)!;
      expect(arrow.length, 5);
      expect(arrow[0], start);
      expect(arrow[1], end);
      expect(arrow[3], end);
      final wingA = arrow[2];
      final wingB = arrow[4];
      // For distance 100: head length = min(max(12, 22), 45) = 22.
      expect((wingA - end).distance, closeTo(22, 1e-6));
      expect((wingB - end).distance, closeTo(22, 1e-6));
      expect(wingA.dy, closeTo(-wingB.dy, 1e-6));
      expect(wingA.dx, closeTo(wingB.dx, 1e-6));
      final angle = math.atan2(wingA.dy.abs(), end.dx - wingA.dx);
      expect(angle * 180 / math.pi, closeTo(28, 1e-6));
      expect(arrow.every((p) => p.dx.isFinite && p.dy.isFinite), isTrue);

      // Short arrow clamps the head to 45% of the shaft.
      final short = shapePolyline(
        ShapeKind.arrow,
        const Offset(0, 0),
        const Offset(0, 20),
      )!;
      expect((short[2] - short[1]).distance, closeTo(9, 1e-6));
      expect((short[4] - short[1]).distance, closeTo(9, 1e-6));
      expect(short[2].dx, lessThan(0));
      expect(short[4].dx, greaterThan(0));

      // Huge requested head clamps to 45% as well.
      final clamped = shapePolyline(
        ShapeKind.arrow,
        const Offset(0, 0),
        const Offset(0, 20),
        arrowHeadLength: 999,
      )!;
      expect((clamped[2] - clamped[1]).distance, closeTo(9, 1e-6));

      // Reverse direction stays finite and points back along the shaft.
      final reverse = shapePolyline(
        ShapeKind.arrow,
        const Offset(100, 100),
        const Offset(40, 100),
      )!;
      expect(reverse[0], const Offset(100, 100));
      expect(reverse[1], const Offset(40, 100));
      expect((reverse[2] - reverse[1]).distance, closeTo(13.2, 1e-6));
    });

    test('rectangle is a closed five-point bbox in corner order', () {
      final rect = shapePolyline(
        ShapeKind.rectangle,
        const Offset(100, 80),
        const Offset(10, 0),
      )!;
      expect(rect, const [
        Offset(10, 0),
        Offset(100, 0),
        Offset(100, 80),
        Offset(10, 80),
        Offset(10, 0),
      ]);

      // Zero width and zero height remain finite closed loops.
      final vertical = shapePolyline(
        ShapeKind.rectangle,
        const Offset(5, 10),
        const Offset(5, 60),
      )!;
      expect(vertical.length, 5);
      expect(vertical.first, vertical.last);
      expect(vertical.every((p) => p.dx == 5 && p.dy.isFinite), isTrue);

      final horizontal = shapePolyline(
        ShapeKind.rectangle,
        const Offset(60, 10),
        const Offset(5, 10),
      )!;
      expect(horizontal.length, 5);
      expect(horizontal.first, horizontal.last);
      expect(horizontal.every((p) => p.dy == 10 && p.dx.isFinite), isTrue);
    });

    test('ellipse samples a closed bbox loop with safe zero radii', () {
      final ellipse = shapePolyline(
        ShapeKind.ellipse,
        const Offset(10, 20),
        const Offset(110, 80),
      )!;
      expect(ellipse.length, 65);
      expect(ellipse.first, ellipse.last);
      expect(ellipse.every((p) => p.dx.isFinite && p.dy.isFinite), isTrue);
      var minX = double.infinity, maxX = -double.infinity;
      var minY = double.infinity, maxY = -double.infinity;
      for (final point in ellipse.take(64)) {
        minX = math.min(minX, point.dx);
        maxX = math.max(maxX, point.dx);
        minY = math.min(minY, point.dy);
        maxY = math.max(maxY, point.dy);
      }
      expect(minX, closeTo(10, 1e-6));
      expect(maxX, closeTo(110, 1e-6));
      expect(minY, closeTo(20, 1e-6));
      expect(maxY, closeTo(80, 1e-6));

      final custom = shapePolyline(
        ShapeKind.ellipse,
        const Offset(0, 0),
        const Offset(20, 20),
        ellipseSegments: 8,
      )!;
      expect(custom.length, 9);
      expect(custom.first, custom.last);

      // Zero width/height degenerate safely without NaN.
      final vertical = shapePolyline(
        ShapeKind.ellipse,
        const Offset(30, 0),
        const Offset(30, 60),
      )!;
      expect(vertical.length, 65);
      expect(vertical.first, vertical.last);
      expect(vertical.every((p) => p.dx.isFinite && p.dy.isFinite), isTrue);
      expect(vertical.every((p) => (p.dx - 30).abs() < 1e-9), isTrue);
      expect(vertical.any((p) => (p.dy - 60).abs() < 1e-9), isTrue);
      expect(vertical.any((p) => p.dy.abs() < 1e-9), isTrue);

      final horizontal = shapePolyline(
        ShapeKind.ellipse,
        const Offset(0, 12),
        const Offset(40, 12),
      )!;
      expect(horizontal.every((p) => (p.dy - 12).abs() < 1e-9), isTrue);
      expect(horizontal.any((p) => (p.dx - 40).abs() < 1e-9), isTrue);
      expect(horizontal.any((p) => p.dx.abs() < 1e-9), isTrue);
    });

    test('rejects tiny, non-finite and invalid extents', () {
      for (final kind in ShapeKind.values) {
        expect(
          shapePolyline(kind, const Offset(0, 0), const Offset(1.5, 1.5)),
          isNull,
          reason: '$kind tiny drag must be rejected',
        );
        // One axis reaching minimumExtent is enough.
        expect(
          shapePolyline(kind, const Offset(0, 0), const Offset(2, 1)),
          isNotNull,
          reason: '$kind horizontal extent is enough',
        );
        expect(
          shapePolyline(kind, const Offset(0, 0), const Offset(1, 2)),
          isNotNull,
          reason: '$kind vertical extent is enough',
        );
      }

      expect(
        shapePolyline(ShapeKind.line, const Offset(0, 0), const Offset(5, 5)),
        isNotNull,
      );
      expect(
        shapePolyline(
          ShapeKind.line,
          const Offset(0, 0),
          const Offset(5, 5),
          minimumExtent: 6,
        ),
        isNull,
      );
      expect(
        shapePolyline(ShapeKind.line, const Offset(0, 0), const Offset(0, 0)),
        isNull,
      );

      for (final start in const [
        Offset(double.nan, 0),
        Offset(0, double.infinity),
        Offset(double.negativeInfinity, 0),
      ]) {
        expect(shapePolyline(ShapeKind.line, start, const Offset(10, 10)), isNull);
      }
      for (final end in const [
        Offset(double.nan, 0),
        Offset(0, double.infinity),
        Offset(0, double.negativeInfinity),
      ]) {
        expect(shapePolyline(ShapeKind.rectangle, const Offset(0, 0), end), isNull);
      }
      expect(
        shapePolyline(
          ShapeKind.ellipse,
          const Offset(0, 0),
          const Offset(20, 20),
          minimumExtent: double.nan,
        ),
        isNull,
      );
      expect(
        shapePolyline(
          ShapeKind.arrow,
          const Offset(0, 0),
          const Offset(20, 0),
          arrowHeadLength: double.infinity,
        ),
        isNull,
      );
      expect(
        shapePolyline(
          ShapeKind.arrow,
          const Offset(0, 0),
          const Offset(0, 20),
          arrowHeadLength: -1,
        ),
        isNull,
      );
      expect(
        shapePolyline(
          ShapeKind.ellipse,
          const Offset(0, 0),
          const Offset(20, 20),
          ellipseSegments: 2,
        ),
        isNull,
      );
    });
  });
}
