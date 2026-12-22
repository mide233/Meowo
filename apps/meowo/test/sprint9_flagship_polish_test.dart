import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/ink_geometry.dart';
import 'package:meowo/features/editor/page_painter.dart';

void main() {
  group('Sprint 9 Precision Shapes & Dark Auto-Ink', () {
    test('Shift-constrained shapePolyline snaps lines to 15° and locks rect/ellipse to 1:1', () {
      // Line near 45° snaps cleanly to exact 45°
      final line = shapePolyline(
        ShapeKind.line,
        const Offset(100, 100),
        const Offset(200, 206),
        constrain: true,
      )!;
      final dx = line.last.dx - line.first.dx;
      final dy = line.last.dy - line.first.dy;
      expect((dx - dy).abs(), lessThan(1e-3));

      // Rectangle locks to exact square
      final rectPts = shapePolyline(
        ShapeKind.rectangle,
        const Offset(50, 50),
        const Offset(190, 110),
        constrain: true,
      )!;
      final rb = boundsOfPoints(rectPts);
      expect(rb.width, closeTo(rb.height, 1e-3));
      expect(rb.width, closeTo(140.0, 1e-3));

      // Ellipse locks to perfect circle
      final circlePts = shapePolyline(
        ShapeKind.ellipse,
        const Offset(100, 100),
        const Offset(220, 140),
        constrain: true,
      )!;
      final cb = boundsOfPoints(circlePts);
      expect(cb.width, closeTo(cb.height, 1e-2));
    });

    test('Dark-surface Auto-Ink paints cleanly without mutating stored StrokeElement color', () {
      final stroke = StrokeElement(
        id: 's1',
        color: const Color(0xFF1F2328),
        width: 3.0,
        opacity: 1.0,
        highlighter: false,
        points: const [
          StrokePoint(Offset(10, 10), 1.0),
          StrokePoint(Offset(90, 40), 0.8),
        ],
      );
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      paintStroke(
        canvas,
        stroke,
        1.0,
        BrushSettings.defaults(),
        darkSurface: true,
      );
      final pic = recorder.endRecording();
      pic.dispose();
      // Stored stroke color remains untouched!
      expect(stroke.color, const Color(0xFF1F2328));
    });
  });
}
