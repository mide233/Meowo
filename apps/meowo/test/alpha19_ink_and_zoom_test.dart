import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/brush_state.dart';
import 'package:meowo/features/editor/editor_controller.dart';
import 'package:meowo/features/editor/ink_geometry.dart';
import 'package:meowo/features/editor/ink_smoother.dart';
import 'package:meowo/ui/theme.dart';

import 'test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Alpha.19 InkSmoother & BrushKind geometry', () {
    test('InkSmoother dampens jitter when enabled and passes raw points at smoothing=0', () {
      final rawSmoother = InkSmoother(smoothing: 0.0);
      final p0 = rawSmoother.sample(
        const Offset(10, 20),
        0.8,
        const Duration(milliseconds: 10),
      );
      final p1 = rawSmoother.sample(
        const Offset(15, 28),
        0.8,
        const Duration(milliseconds: 26),
      );
      expect(p0.point, const Offset(10, 20));
      expect(p1.point, const Offset(15, 28));

      final filtered = InkSmoother(smoothing: 0.7);
      filtered.sample(const Offset(0, 100), 1.0, const Duration(milliseconds: 0));
      final jittered = filtered.sample(
        const Offset(2, 112),
        1.0,
        const Duration(milliseconds: 16),
      );
      // Y spike of +12px should be noticeably damped.
      expect(jittered.point.dy, lessThan(110));
      expect(jittered.point.dy, greaterThan(100));

      // Velocity-simulated fountain pressure drops on fast movement.
      final fountain = InkSmoother(smoothing: 0.35);
      fountain.sample(
        const Offset(0, 0),
        1.0,
        const Duration(milliseconds: 0),
        simulateVelocityPressure: true,
      );
      final fast = fountain.sample(
        const Offset(40, 0),
        1.0,
        const Duration(milliseconds: 16),
        simulateVelocityPressure: true,
      );
      expect(fast.pressure, lessThan(0.9));
    });

    test('StrokeElement.brush round-trips cleanly and stays v2-compatible for default ballpoint', () {
      final ballpoint = StrokeElement(
        id: 's1',
        color: AppColors.ink,
        width: 2.5,
        opacity: 1,
        highlighter: false,
        points: const [StrokePoint(Offset(0, 0)), StrokePoint(Offset(10, 10))],
      );
      expect(ballpoint.toJson().containsKey('brush'), isFalse);
      expect(StrokeElement.fromJson(ballpoint.toJson()).brush, BrushKind.ballpoint);

      final dashed = ballpoint.copyWith(brush: BrushKind.dashed);
      expect(dashed.toJson()['brush'], 'dashed');
      expect(StrokeElement.fromJson(dashed.toJson()).brush, BrushKind.dashed);

      // Splitting preserves brush kind.
      final longDashed = StrokeElement(
        id: 's2',
        color: AppColors.ink,
        width: 3,
        opacity: 1,
        highlighter: false,
        brush: BrushKind.dashed,
        points: const [StrokePoint(Offset(0, 0)), StrokePoint(Offset(100, 0))],
      );
      final parts = splitStroke(longDashed, const Offset(50, 0), 10);
      expect(parts, hasLength(2));
      expect(parts[0].brush, BrushKind.dashed);
      expect(parts[1].brush, BrushKind.dashed);
    });

    test('StrokeElement.rotated rotates points accurately around pivot', () {
      final stroke = StrokeElement(
        id: 'rot',
        color: AppColors.ink,
        width: 2,
        opacity: 1,
        highlighter: false,
        brush: BrushKind.fountain,
        points: const [StrokePoint(Offset(100, 50)), StrokePoint(Offset(150, 50))],
      );
      final rotated = stroke.rotated(const Offset(100, 50), math.pi / 2);
      expect(rotated.brush, BrushKind.fountain);
      expect(rotated.points[0].offset.dx, closeTo(100, 0.01));
      expect(rotated.points[0].offset.dy, closeTo(50, 0.01));
      expect(rotated.points[1].offset.dx, closeTo(100, 0.01));
      expect(rotated.points[1].offset.dy, closeTo(100, 0.01));
    });

    test('BrushState Zoom Window advances right and wraps cleanly to next line', () {
      final state = BrushState();
      const page = Size(600, 800);
      state.setZoomWindowOpen(true, pageSize: page);
      state.setZoomWindowBox(
        const Rect.fromLTWH(40, 100, 240, 100),
        pageSize: page,
        updateLineStart: true,
      );
      state.advanceZoomWindow(page);
      expect(state.zoomWindowBox.left, greaterThan(40));
      expect(state.zoomWindowBox.top, closeTo(100, 0.01));

      // Advance past right edge -> wraps down to remembered x=40.
      state.advanceZoomWindow(page);
      state.advanceZoomWindow(page);
      expect(state.zoomWindowBox.top, greaterThan(100));
      expect(state.zoomWindowBox.left, closeTo(40, 0.01));
    });

    test('BrushState syncZoomWindowGeometry matches wide tablet viewport aspect ratio', () {
      final state = BrushState();
      const page = Size(595.276, 841.89);
      state.setZoomWindowOpen(true, pageSize: page);
      // Simulate wide landscape tablet (1238x220 dp at 2.5x -> 495.2 x 88.0 pt).
      state.syncZoomWindowGeometry(495.2, 88.0, pageSize: page);
      expect(state.zoomWindowBox.width, closeTo(495.2, 0.5));
      expect(state.zoomWindowBox.height, closeTo(88.0, 0.5));
      expect(state.zoomWindowBox.right, lessThanOrEqualTo(page.width));
      expect(state.zoomWindowBox.bottom, lessThanOrEqualTo(page.height));
    });
  });

  group('Alpha.19 EditorController post-edit & multi-brush', () {
    test('recolor, re-width, re-brush, rotate and convert-to-shape work and undo cleanly', () async {
      final harness = await createHarness();
      addTearDown(harness.dispose);
      await harness.workspace.createDocument(title: 'PostEdit', kind: DocumentKind.paged);
      final controller = harness.workspace.activeTab!;

      controller.brushState.setPenBrush(BrushKind.fountain);
      final wobblyLine = [
        for (var i = 0; i <= 10; i++) Offset(20.0 + i * 16.0, 100.0 + (i.isEven ? 1.0 : -1.0)),
      ];
      controller.addStroke(
        wobblyLine,
        List<double>.filled(wobblyLine.length, 0.8),
        false,
      );
      final added = controller.page!.layers.first.elements.first as StrokeElement;
      expect(added.brush, BrushKind.fountain);

      expect(controller.selectAt(const Offset(100, 100)), isTrue);
      expect(controller.hasSelectedStroke, isTrue);

      // Batch recolor
      final blue = AppColors.penPalette[4];
      expect(controller.recolorSelectedStrokes(blue), isTrue);
      expect((controller.page!.elementById(added.id)! as StrokeElement).color.toARGB32(), blue.toARGB32());

      // Batch re-width & re-brush
      expect(controller.setSelectedStrokesWidth(5.0), isTrue);
      expect((controller.page!.elementById(added.id)! as StrokeElement).width, 5.0);
      expect(controller.setSelectedStrokesBrush(BrushKind.dashed), isTrue);
      expect((controller.page!.elementById(added.id)! as StrokeElement).brush, BrushKind.dashed);

      // Convert to QuickShape
      expect(controller.convertSelectedStrokesToShapes(), isTrue);
      final snapped = controller.page!.elementById(added.id)! as StrokeElement;
      expect(snapped.points.length, 2);

      // Live rotation around center
      controller.beginSelectionTransform();
      controller.updateSelectionRotation(math.pi / 2);
      controller.endSelectionTransform();
      final rotated = controller.page!.elementById(added.id)! as StrokeElement;
      // Originally horizontal -> after 90° rotation, vertical (dx ~ 0, dy ~ 160).
      expect((rotated.points.first.offset.dx - rotated.points.last.offset.dx).abs(), lessThan(2.0));
      expect((rotated.points.first.offset.dy - rotated.points.last.offset.dy).abs(), greaterThan(120.0));

      // Undo reverts rotation cleanly.
      controller.undo();
      final unrotated = controller.page!.elementById(added.id)! as StrokeElement;
      expect((unrotated.points.first.offset.dx - unrotated.points.last.offset.dx).abs(), greaterThan(120.0));
    });
  });

  group('Alpha.19 UI integration', () {
    testWidgets('re-tapping active Pen opens quick brush sheet; Zoom Window draws strokes', (tester) async {
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() async => harness.dispose());
      await tester.runAsync(
        () => harness.workspace.createDocument(title: 'ZoomUI', kind: DocumentKind.paged),
      );
      await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
      await tester.pumpAndSettle();

      final controller = harness.workspace.activeTab!;
      expect(controller.tool, EditorTool.pen);

      // Tap active Pen nib once with stylus (or twice with finger, since finger
      // defaults to Hand) -> opens quick brush studio with live ink preview.
      await tester.tap(find.byKey(const ValueKey('tool-pen')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('tool-pen')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('brush-quick-sheet')), findsOneWidget);
      expect(find.byKey(const ValueKey('brush-live-preview')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('quick-brush-fountain')));
      await tester.pumpAndSettle();
      expect(controller.brushState.penBrush, BrushKind.fountain);

      // Dismiss quick sheet
      await tester.tapAt(const Offset(20, 20));
      await tester.pumpAndSettle();

      // Open Zoom Window via toolbar toggle
      await tester.tap(find.byKey(const ValueKey('tool-zoom-window')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('zoom-window-panel')), findsOneWidget);

      // Draw a stroke inside Zoom Window canvas -> commits stroke onto page!
      final zoomCanvas = find.byKey(const ValueKey('zoom-window-canvas'));
      final center = tester.getCenter(zoomCanvas);
      final gesture = await tester.startGesture(center - const Offset(40, 0));
      await gesture.moveTo(center + const Offset(40, 10));
      await gesture.up();
      await tester.pumpAndSettle();

      expect(controller.page!.layers.first.elements.whereType<StrokeElement>(), isNotEmpty);
      expect(
        (controller.page!.layers.first.elements.first as StrokeElement).brush,
        BrushKind.fountain,
      );

      // Close Zoom Window cleanly
      await tester.tap(find.byKey(const ValueKey('zoom-window-close')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('zoom-window-panel')), findsNothing);
    });
  });
}
