import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/canvas_view.dart';
import 'package:meowo/features/editor/editor_bars.dart';
import 'package:meowo/features/editor/ink_geometry.dart';
import 'package:meowo/features/editor/ink_gestures.dart';
import 'package:meowo/l10n/l10n.dart';
import 'package:meowo/ui/theme.dart';

import 'test_helpers.dart';

Widget _localizedApp(Widget home) {
  return MaterialApp(
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    theme: MeowoTheme.light(),
    home: home,
  );
}

List<Offset> _horizontalScribble({
  double x0 = 100,
  double x1 = 190,
  double y0 = 100,
  double dyPerPass = 5,
  int passes = 5,
}) {
  final pts = <Offset>[];
  for (var p = 0; p < passes; p++) {
    final startX = p.isEven ? x0 : x1;
    final endX = p.isEven ? x1 : x0;
    final yStart = y0 + p * dyPerPass;
    final yEnd = y0 + (p + 0.7) * dyPerPass;
    for (var s = 0; s <= 5; s++) {
      final t = s / 5;
      pts.add(Offset(startX + (endX - startX) * t, yStart + (yEnd - yStart) * t));
    }
  }
  return pts;
}

List<Offset> _diagonalScribble() {
  final base = _horizontalScribble();
  const angle = math.pi / 4;
  final c = math.cos(angle);
  final s = math.sin(angle);
  return [
    for (final p in base) Offset(p.dx * c - p.dy * s + 200, p.dx * s + p.dy * c),
  ];
}

List<Offset> _cursiveMmmm() {
  // Continuous left-to-right cursive "mmmm" wave: lots of vertical up/down
  // oscillations, but monotonic horizontal progression (zero overlap backtracks).
  final pts = <Offset>[];
  for (var i = 0; i <= 48; i++) {
    final x = 40.0 + i * 5.0; // 40..280 monotonically right
    final y = 120.0 + 14.0 * math.sin(i * math.pi / 4.0);
    pts.add(Offset(x, y));
  }
  return pts;
}

void main() {
  group('Sprint 30 Pro Ink Studio 2.0 — Pure Gesture & Shape Geometry', () {
    test('detectScribbleToErase recognizes horizontal & diagonal scribbles and rejects cursive/underlines/short marks', () {
      final horiz = detectScribbleToErase(_horizontalScribble());
      expect(horiz, isNotNull);
      expect(horiz!.reversalCount, greaterThanOrEqualTo(3));

      final diag = detectScribbleToErase(_diagonalScribble());
      expect(diag, isNotNull);
      expect(diag!.reversalCount, greaterThanOrEqualTo(3));

      // Cursive "mmmm" MUST NOT trigger scribble-to-erase!
      expect(detectScribbleToErase(_cursiveMmmm()), isNull);

      // Straight underline MUST NOT trigger scribble-to-erase!
      final underline = [
        for (var i = 0; i <= 16; i++) Offset(20.0 + i * 12.0, 100.0 + (i.isEven ? 1.0 : -1.0)),
      ];
      expect(detectScribbleToErase(underline), isNull);

      // Short stroke MUST NOT trigger!
      expect(
        detectScribbleToErase(const [Offset(0, 0), Offset(20, 0), Offset(0, 4)]),
        isNull,
      );

      // Capital "W" and "M" (3 vertical reversals, 0 self-intersections) MUST NOT trigger!
      List<Offset> interpPoly(List<Offset> verts) {
        final out = <Offset>[];
        for (var i = 0; i < verts.length - 1; i++) {
          for (var s = 0; s < 5; s++) {
            out.add(Offset.lerp(verts[i], verts[i + 1], s / 5)!);
          }
        }
        out.add(verts.last);
        return out;
      }

      final capitalW = interpPoly(const [
        Offset(0, 0),
        Offset(7, 40),
        Offset(14, 0),
        Offset(21, 40),
        Offset(28, 0),
      ]);
      expect(detectScribbleToErase(capitalW), isNull);

      final narrowCapitalM = interpPoly(const [
        Offset(0, 40),
        Offset(3, 0),
        Offset(6, 40),
        Offset(9, 0),
        Offset(12, 40),
      ]);
      expect(detectScribbleToErase(narrowCapitalM), isNull);

      // Double-circling a 100x30pt phrase (smooth oval, no hairpin turns) MUST NOT trigger!
      final doubleCircle = [
        for (var i = 0; i <= 64; i++)
          Offset(
            100 + 50 * math.cos(i * 4 * math.pi / 64),
            100 + 15 * math.sin(i * 4 * math.pi / 64),
          ),
      ];
      expect(detectScribbleToErase(doubleCircle), isNull);

      // Figure-8 / spiral MUST NOT trigger!
      final figure8 = [
        for (var i = 0; i <= 48; i++)
          Offset(
            100 + 40 * math.sin(i * 2 * math.pi / 48),
            100 + 18 * math.sin(i * 4 * math.pi / 48),
          ),
      ];
      expect(detectScribbleToErase(figure8), isNull);

      // Highlighter MUST NEVER invoke scribble-to-erase via postProcessCompletedStroke!
      var eraseCalled = false;
      final hlResult = postProcessCompletedStroke(
        points: _horizontalScribble(),
        pressures: List<double>.filled(30, 0.8),
        highlighter: true,
        brush: BrushKind.ballpoint,
        strokeWidth: 18,
        wasQuickShapeSnapped: false,
        wasRulerSnapped: false,
        scribbleToEraseEnabled: true,
        smartStraightHighlighterEnabled: true,
        tryScribbleErase: (_, _) {
          eraseCalled = true;
          return 1;
        },
      );
      expect(eraseCalled, isFalse);
      expect(hlResult.erasedCount, 0);
    });

    test('trySnapStraightHighlighter snaps near-horizontal & near-vertical lines and preserves curves/diagonals', () {
      // Slightly wobbly horizontal highlight -> snaps razor flat!
      final wobblyHoriz = [
        for (var i = 0; i <= 12; i++)
          Offset(40.0 + i * 16.0, 200.0 + 3.5 * math.sin(i * 0.7)),
      ];
      final snappedH = trySnapStraightHighlighter(wobblyHoriz);
      expect(snappedH, isNotNull);
      expect(snappedH!.length, 2);
      expect(snappedH[0].dy, closeTo(snappedH[1].dy, 1e-6));
      expect(snappedH[0].dx, 40.0);
      expect(snappedH[1].dx, 232.0);

      // Slightly wobbly vertical highlight -> snaps vertically!
      final wobblyVert = [
        for (var i = 0; i <= 10; i++)
          Offset(150.0 + 2.5 * math.cos(i * 0.6), 60.0 + i * 14.0),
      ];
      final snappedV = trySnapStraightHighlighter(wobblyVert);
      expect(snappedV, isNotNull);
      expect(snappedV!.length, 2);
      expect(snappedV[0].dx, closeTo(snappedV[1].dx, 1e-6));

      // Fast 2-point horizontal flick ALSO snaps cleanly!
      final fastTwoPt = trySnapStraightHighlighter(const [
        Offset(20, 100),
        Offset(180, 106),
      ]);
      expect(fastTwoPt, isNotNull);
      expect(fastTwoPt![0].dy, closeTo(103.0, 1e-6));
      expect(fastTwoPt[1].dy, closeTo(103.0, 1e-6));

      // 45-degree diagonal stays freeform!
      final diag = [
        for (var i = 0; i <= 10; i++) Offset(40.0 + i * 12.0, 40.0 + i * 12.0),
      ];
      expect(trySnapStraightHighlighter(diag), isNull);

      // Circle/loop highlight stays freeform!
      final loop = [
        for (var i = 0; i <= 16; i++)
          Offset(
            120 + 40 * math.cos(i * 2 * math.pi / 16),
            120 + 40 * math.sin(i * 2 * math.pi / 16),
          ),
      ];
      expect(trySnapStraightHighlighter(loop), isNull);
    });

    test('applyCalligraphicTailTaper tapers Fountain & Brush tips monotonically and leaves Ballpoint untouched', () {
      final pts = [for (var i = 0; i < 18; i++) Offset(i * 6.0, 50.0)];
      final pressures = List<double>.filled(18, 0.8);

      final ballpoint = applyCalligraphicTailTaper(pts, pressures, BrushKind.ballpoint);
      expect(ballpoint, pressures);

      final fountain = applyCalligraphicTailTaper(pts, pressures, BrushKind.fountain);
      expect(fountain.first, 0.8);
      expect(fountain.last, lessThan(0.35));
      expect(fountain[17], lessThan(fountain[16]));
      expect(fountain[16], lessThan(fountain[15]));

      final brush = applyCalligraphicTailTaper(pts, pressures, BrushKind.brush);
      expect(brush.last, lessThan(fountain.last));
    });

    test('ShapeKind supports doubleArrow, roundedRect, diamond, and triangle with Shift-constrain', () {
      for (final kind in const [
        ShapeKind.doubleArrow,
        ShapeKind.roundedRect,
        ShapeKind.diamond,
        ShapeKind.triangle,
      ]) {
        final poly = shapePolyline(kind, const Offset(20, 30), const Offset(180, 110));
        expect(poly, isNotNull, reason: 'shapePolyline($kind)');
        expect(poly!.length, greaterThanOrEqualTo(4));
        for (final p in poly) {
          expect(p.dx.isFinite && p.dy.isFinite, isTrue);
        }
        if (kind != ShapeKind.doubleArrow) {
          expect(poly.first, poly.last, reason: '$kind should close cleanly');
        }
      }

      // Shift-constrain on diamond makes width == height!
      final sqDiamond = shapePolyline(
        ShapeKind.diamond,
        const Offset(10, 10),
        const Offset(110, 40),
        constrain: true,
      )!;
      final b = boundsOfPoints(sqDiamond);
      expect(b.width, closeTo(b.height, 1e-6));

      // Shift-constrain on triangle creates a true equilateral triangle!
      final eqTri = shapePolyline(
        ShapeKind.triangle,
        const Offset(10, 10),
        const Offset(110, 30),
        constrain: true,
      )!;
      final tb = boundsOfPoints(eqTri);
      expect(tb.height, closeTo(tb.width * math.sqrt(3) * 0.5, 1e-3));
    });
  });

  group('Sprint 30 Pro Ink Studio 2.0 — Controller & UI Integration', () {
    test('scribbleEraseIntersectingStrokes erases hit ink atomically, protects connectors, and Undo restores', () async {
      final harness = await createHarness();
      addTearDown(() async => harness.dispose());

      final doc = harness.repository.createDocument(
        title: 'Ink Studio',
        kind: DocumentKind.infinite,
        background: PageBackground.dotted,
      );
      await harness.workspace.refresh();
      await harness.workspace.openDocument(doc.document.id);
      final ctrl = harness.workspace.activeTab!;

      // Create two connected cards (with connector edge) and 2 freehand strokes!
      final root = ctrl.addQuickCanvasCard(
        const Offset(10, 10),
        initialMarkdown: 'Root',
        startInlineEdit: false,
      )!;
      final child = ctrl.addQuickCanvasCard(
        const Offset(320, 10),
        initialMarkdown: 'Child',
        startInlineEdit: false,
      )!;
      ctrl.selectByPolygon([
        const Offset(0, 0),
        const Offset(700, 0),
        const Offset(700, 120),
        const Offset(0, 120),
      ], true);
      expect(ctrl.selectedIds.containsAll([root.id, child.id]), isTrue);
      expect(ctrl.connectSelectedCards(), greaterThanOrEqualTo(1));
      ctrl.addStroke(
        const [Offset(110, 110), Offset(180, 110)],
        const [0.6, 0.6],
        false,
      );
      ctrl.addStroke(
        const [Offset(110, 120), Offset(180, 120)],
        const [0.6, 0.6],
        false,
      );
      // Study Tape occlusion strip right underneath MUST be protected!
      ctrl.addStroke(
        const [Offset(110, 115), Offset(180, 115)],
        const [1.0, 1.0],
        false,
        brush: BrushKind.tape,
      );
      final beforeCount = ctrl.page!.layers.first.elements.length;

      // Scribbling over empty space returns 0 (does not erase anything!).
      expect(
        ctrl.scribbleEraseIntersectingStrokes(
          _horizontalScribble(x0: 500, x1: 590, y0: 500),
        ),
        0,
      );

      // Scribbling across the 2 freehand strokes erases both in ONE undoable step!
      final erased = ctrl.scribbleEraseIntersectingStrokes(_horizontalScribble());
      expect(erased, 2);
      expect(ctrl.page!.layers.first.elements.length, beforeCount - 2);
      // Connector AND Study Tape strip are completely untouched!
      expect(
        ctrl.page!.layers.first.elements.any(
          (e) => e is StrokeElement && e.isConnector,
        ),
        isTrue,
      );
      expect(ctrl.pageHasTapeStrokes, isTrue);

      // Single Undo restores both strokes instantaneously!
      ctrl.undo();
      expect(ctrl.page!.layers.first.elements.length, beforeCount);

      // Ink gesture preference persistence round-trip!
      ctrl.setScribbleToErase(false);
      ctrl.setSmartStraightHighlighter(false);
      expect(ctrl.brushState.scribbleToErase, isFalse);
      expect(ctrl.brushState.smartStraightHighlighter, isFalse);
      await ctrl.flush();
    });

    testWidgets('Selection floating pill recolors & resizes selected strokes in 1 tap and persists', (tester) async {
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() async => tester.runAsync(harness.dispose));

      final ctrl = (await tester.runAsync(() async {
        final doc = harness.repository.createDocument(
          title: 'Recolor Test',
          kind: DocumentKind.paged,
          background: PageBackground.ruled,
        );
        await harness.workspace.refresh();
        await harness.workspace.openDocument(doc.document.id);
        final c = harness.workspace.activeTab!;
        c.addStroke(
          const [Offset(100, 150), Offset(260, 150)],
          const [0.7, 0.7],
          false,
        );
        c.selectAll();
        await c.flush();
        return c;
      }))!;

      await tester.pumpWidget(
        _localizedApp(
          Scaffold(
            body: SizedBox(
              width: 800,
              height: 640,
              child: ListenableBuilder(
                listenable: ctrl,
                builder: (_, _) => CanvasView(
                  controller: ctrl,
                  zoomNotifier: ValueNotifier<double>(1.0),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Open 1-tap stroke style bar!
      await tester.tap(find.byKey(const ValueKey('selection-pill-stroke-style')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('selection-stroke-style-bar')), findsOneWidget);

      // Tap second pen palette color & 5.5pt bold width!
      await tester.tap(find.byKey(const ValueKey('stroke-recolor-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('stroke-width-5.5')));
      await tester.pumpAndSettle();

      final stroke = ctrl.firstSelectedStroke!;
      expect(stroke.color.toARGB32(), AppColors.penPalette[1].toARGB32());
      expect(stroke.width, 5.5);

      await tester.runAsync(() => ctrl.flush());
      expect(tester.takeException(), isNull);
    });

    testWidgets('Brush settings sheet exposes scribble-to-erase & smart highlighter switches', (tester) async {
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() async => tester.runAsync(harness.dispose));

      final ctrl = (await tester.runAsync(() async {
        final doc = harness.repository.createDocument(
          title: 'Brush Sheet',
          kind: DocumentKind.paged,
          background: PageBackground.blank,
        );
        await harness.workspace.refresh();
        await harness.workspace.openDocument(doc.document.id);
        return harness.workspace.activeTab!;
      }))!;

      await tester.pumpWidget(
        _localizedApp(
          Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showQuickBrushSheet(ctx, ctrl),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      final scribbleSwitch = find.byKey(const ValueKey('scribble-to-erase-switch'));
      expect(scribbleSwitch, findsOneWidget);
      expect(find.byKey(const ValueKey('smart-highlighter-switch')), findsOneWidget);
      await tester.ensureVisible(scribbleSwitch);
      await tester.pumpAndSettle();
      await tester.tap(scribbleSwitch);
      await tester.pumpAndSettle();
      expect(ctrl.brushState.scribbleToErase, isFalse);
      expect(tester.takeException(), isNull);
    });
  });
}
