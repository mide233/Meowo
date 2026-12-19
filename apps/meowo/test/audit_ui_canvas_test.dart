import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/canvas_view.dart';
import 'package:meowo/features/editor/page_painter.dart';

import 'test_helpers.dart';

void _setSurface(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  test('paged fit uses smaller margins on short landscape viewports', () {
    const page = ui.Size(595.276, 841.89);
    const shortViewport = ui.Size(800, 147);
    final shortScale = pagedFitScale(shortViewport, page);
    final shortMargin = pagedPageMargin(shortViewport);
    expect(shortMargin, lessThan(36));
    expect(page.height * shortScale, closeTo(shortViewport.height - shortMargin * 2, 0.5));
    expect(page.height * shortScale, greaterThan(110));
    expect(pagedPageMargin(const ui.Size(800, 600)), closeTo(36, 0.01));
  });

  test('pen and highlighter strokes render with plain source-over pixels', () async {
    Future<ui.Image> renderStroke({
      required ui.Color color,
      required double width,
      required bool highlighter,
    }) async {
      final recorder = ui.PictureRecorder();
      final canvas = ui.Canvas(recorder);
      canvas.drawRect(
        const ui.Rect.fromLTWH(0, 0, 100, 50),
        ui.Paint()..color = const ui.Color(0xFFFFFFFF),
      );
      paintStrokeElement(
        canvas,
        points: const [ui.Offset(10, 25), ui.Offset(90, 25)],
        pressures: const [1, 1],
        color: color,
        width: width,
        highlighter: highlighter,
        opacity: 1,
        curve: BrushSettings.defaultCurve,
      );
      return recorder.endRecording().toImage(100, 50);
    }

    final highlight = await renderStroke(
      color: const ui.Color(0xFFFFEB3B),
      width: 20,
      highlighter: true,
    );
    final highlightData = await highlight.toByteData(format: ui.ImageByteFormat.rawRgba);
    expect(highlightData, isNotNull);
    final highlightPixel = (25 * 100 + 50) * 4;
    expect(highlightData!.getUint8(highlightPixel), greaterThan(200));
    expect(highlightData.getUint8(highlightPixel + 2), lessThan(240));
    highlight.dispose();

    final pen = await renderStroke(
      color: const ui.Color(0xFF000000),
      width: 4,
      highlighter: false,
    );
    final penData = await pen.toByteData(format: ui.ImageByteFormat.rawRgba);
    expect(penData, isNotNull);
    final penPixel = (25 * 100 + 50) * 4;
    expect(penData!.getUint8(penPixel), lessThan(60));
    expect(penData.getUint8(penPixel + 1), lessThan(60));
    expect(penData.getUint8(penPixel + 2), lessThan(60));
    pen.dispose();
  });

  testWidgets('paged canvas centers initially and recenters across rotation/resize', (tester) async {
    _setSurface(tester, const Size(360, 800));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    await tester.runAsync(() async {
      await harness.workspace.createDocument(title: 'Fit', kind: DocumentKind.paged);
    });
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));

    void expectCenteredVisible() {
      final viewport = tester.getSize(find.byType(CanvasView));
      final rect = state.pagePixelRect!;
      expect(rect.center.dx, closeTo(viewport.width / 2, 1.5));
      expect(rect.center.dy, closeTo(viewport.height / 2, 1.5));
      expect(rect.left, greaterThanOrEqualTo(-0.5));
      expect(rect.top, greaterThanOrEqualTo(-0.5));
      expect(rect.right, lessThanOrEqualTo(viewport.width + 0.5));
      expect(rect.bottom, lessThanOrEqualTo(viewport.height + 0.5));
    }

    expectCenteredVisible();

    tester.view.physicalSize = const Size(800, 340);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expectCenteredVisible();
    final landscapeViewport = tester.getSize(find.byType(CanvasView));
    expect(state.pagePixelRect!.height / landscapeViewport.height, greaterThan(0.6));

    tester.view.physicalSize = const Size(360, 800);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expectCenteredVisible();
  });
}
