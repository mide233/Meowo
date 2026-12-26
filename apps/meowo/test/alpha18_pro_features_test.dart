import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/editor_controller.dart';
import 'package:meowo/features/editor/ink_geometry.dart';
import 'package:meowo/features/editor/markdown_dialog.dart';
import 'package:meowo/l10n/l10n.dart';
import 'package:meowo/ui/theme.dart';

import 'test_helpers.dart';

void _writeTwoPageOutlinePdf(File file) {
  const s1 = 'BT /F1 24 Tf 72 700 Td (Hello Quantum World) Tj ET';
  const s2 = 'BT /F1 24 Tf 72 700 Td (Second Page Notes) Tj ET';
  final objects = <String>[
    '1 0 obj\n<< /Type /Catalog /Pages 2 0 R /Outlines 7 0 R >>\nendobj\n',
    '2 0 obj\n<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 >>\nendobj\n',
    '3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800] /Resources << /Font << /F1 4 0 R >> >> /Contents 6 0 R >>\nendobj\n',
    '4 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n',
    '5 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800] /Resources << /Font << /F1 4 0 R >> >> /Contents 10 0 R >>\nendobj\n',
    '6 0 obj\n<< /Length ${s1.length} >>\nstream\n$s1\nendstream\nendobj\n',
    '7 0 obj\n<< /Type /Outlines /First 8 0 R /Last 8 0 R /Count 2 >>\nendobj\n',
    '8 0 obj\n<< /Title (Chapter One) /Parent 7 0 R /First 9 0 R /Last 9 0 R /Count 1 /Dest [3 0 R /Fit] >>\nendobj\n',
    '9 0 obj\n<< /Title (Quantum Section) /Parent 8 0 R /Dest [5 0 R /Fit] >>\nendobj\n',
    '10 0 obj\n<< /Length ${s2.length} >>\nstream\n$s2\nendstream\nendobj\n',
  ];
  final buffer = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[0];
  for (final obj in objects) {
    offsets.add(buffer.length);
    buffer.write(obj);
  }
  final xrefOffset = buffer.length;
  buffer.write('xref\n0 ${objects.length + 1}\n');
  buffer.write('0000000000 65535 f \n');
  for (var i = 1; i < offsets.length; i++) {
    buffer.write('${offsets[i].toString().padLeft(10, '0')} 00000 n \n');
  }
  buffer.write(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n'
    'startxref\n$xrefOffset\n%%EOF\n',
  );
  file.writeAsStringSync(buffer.toString());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Alpha.18 ink geometry & QuickShape', () {
    test('recognizeQuickShape snaps nearly-horizontal line and respects lineOnly', () {
      final raw = [
        for (var i = 0; i <= 12; i++)
          Offset(20.0 + i * 12.0, 100.0 + (i.isEven ? 1.5 : -1.0) + i * 0.2),
      ];
      final snapped = recognizeQuickShape(raw);
      expect(snapped, isNotNull);
      expect(snapped!.length, 2);
      // Should snap strictly horizontal (within 5° tolerance).
      expect(snapped.first.dy, closeTo(snapped.last.dy, 0.01));

      // Rectangle is recognized when lineOnly=false, rejected when lineOnly=true.
      final rectPoints = <Offset>[
        for (var i = 0; i <= 6; i++) Offset(20.0 + i * 20.0, 20.0),
        for (var i = 1; i <= 6; i++) Offset(140.0, 20.0 + i * 15.0),
        for (var i = 1; i <= 6; i++) Offset(140.0 - i * 20.0, 110.0),
        for (var i = 1; i <= 6; i++) Offset(20.0, 110.0 - i * 15.0),
      ];
      final snappedRect = recognizeQuickShape(rectPoints);
      expect(snappedRect, isNotNull);
      expect(snappedRect!.length, 5);
      expect(recognizeQuickShape(rectPoints, lineOnly: true), isNull);

      // Circle/ellipse is recognized cleanly.
      final circlePoints = <Offset>[
        for (var i = 0; i <= 24; i++)
          Offset(
            150 + 60 * math.cos(2 * math.pi * i / 24),
            150 + 50 * math.sin(2 * math.pi * i / 24),
          ),
      ];
      final snappedCircle = recognizeQuickShape(circlePoints);
      expect(snappedCircle, isNotNull);
      expect(snappedCircle!.length, greaterThanOrEqualTo(33));
    });

    test('analytical splitStroke cuts a 2-point straight line without point explosion', () {
      final stroke = StrokeElement(
        id: 'line-1',
        color: AppColors.ink,
        width: 3,
        opacity: 1,
        highlighter: false,
        points: [
          StrokePoint(Offset(0, 0), 1),
          StrokePoint(Offset(200, 0), 1),
        ],
      );
      final parts = splitStroke(stroke, const Offset(100, 0), 15);
      expect(parts.length, 2);
      // Each split piece should stay minimal (2 vertices), not 60+ resampled points!
      expect(parts[0].points.length, 2);
      expect(parts[1].points.length, 2);
      expect(parts[0].points.last.offset.dx, closeTo(85, 0.2));
      expect(parts[1].points.first.offset.dx, closeTo(115, 0.2));
    });

    test('swept capsule eraser never tunnels across a perpendicular stroke', () {
      final vertical = StrokeElement(
        id: 'v-1',
        color: AppColors.ink,
        width: 2,
        opacity: 1,
        highlighter: false,
        points: [
          StrokePoint(Offset(100, 0), 1),
          StrokePoint(Offset(100, 200), 1),
        ],
      );
      // Fast drag jumps straight from x=50 to x=150 across x=100!
      expect(
        strokeTouchesSegment(vertical, const Offset(50, 100), const Offset(150, 100), 10),
        isTrue,
      );
      final parts = splitStrokeBySegment(
        vertical,
        const Offset(50, 100),
        const Offset(150, 100),
        10,
      );
      expect(parts.length, 2);
    });

    test('narrow-phase strokeIntersectsRect ignores empty corner of diagonal stroke', () {
      final diag = StrokeElement(
        id: 'd-1',
        color: AppColors.ink,
        width: 3,
        opacity: 1,
        highlighter: false,
        points: [
          StrokePoint(Offset(0, 0), 1),
          StrokePoint(Offset(200, 200), 1),
        ],
      );
      // Top-right corner is inside diag.visualBounds but far from the line.
      expect(
        strokeIntersectsRect(diag, const Rect.fromLTWH(150, 0, 40, 40)),
        isFalse,
      );
      // Center intersects the diagonal cleanly.
      expect(
        strokeIntersectsRect(diag, const Rect.fromLTWH(90, 90, 20, 20)),
        isTrue,
      );
    });
    test('splitStroke detaches connector endpoints on split fragments', () {
      final stroke = StrokeElement(
        id: 'conn',
        color: const Color(0xFF000000),
        width: 2,
        opacity: 1,
        highlighter: false,
        fromElementId: 'card-a',
        toElementId: 'card-b',
        points: const [
          StrokePoint(Offset(0, 0), 1),
          StrokePoint(Offset(200, 0), 1),
        ],
      );
      final parts = splitStroke(stroke, const Offset(100, 0), 10);
      expect(parts, isNotEmpty);
      for (final part in parts) {
        expect(part.fromElementId, isNull);
        expect(part.toElementId, isNull);
      }
    });

    test('short eraser segment splits around both swept endpoints', () {
      final stroke = StrokeElement(
        id: 'short-sweep',
        color: const Color(0xFF000000),
        width: 2,
        opacity: 1,
        highlighter: false,
        points: const [
          StrokePoint(Offset(0, 0), 1),
          StrokePoint(Offset(200, 0), 1),
        ],
      );
      const radius = 10.0;
      final from = const Offset(97, 0);
      final to = const Offset(100, 0);
      final parts = splitStrokeBySegment(stroke, from, to, radius);
      expect(parts, isNotEmpty);
      for (final part in parts) {
        for (final point in part.points) {
          final dFrom = (point.offset - from).distance;
          final dTo = (point.offset - to).distance;
          expect(
            dFrom >= radius - 0.01 || dTo >= radius - 0.01,
            isTrue,
            reason: 'point ${point.offset} remains inside the swept eraser',
          );
        }
      }
    });
  });

  group('Alpha.18 controller pro features', () {
    test('eraserHighlighterOnly protects ink strokes and erases highlighter only', () async {
      final harness = await createHarness();
      addTearDown(harness.dispose);
      await harness.workspace.createDocument(title: 'InkTest', kind: DocumentKind.paged);
      final controller = harness.workspace.activeTab!;

      controller.addStroke(
        const [Offset(10, 50), Offset(150, 50)],
        const [1, 1],
        false,
      );
      controller.addStroke(
        const [Offset(10, 50), Offset(150, 50)],
        const [1, 1],
        true,
      );
      expect(controller.page!.layers.first.elements.length, 2);

      controller.setEraserMode(EraserMode.stroke);
      controller.setEraserHighlighterOnly(true);
      controller.eraseBegin();
      controller.eraseSegment(const Offset(60, 10), const Offset(60, 90));
      controller.eraseEnd();

      final remaining = controller.page!.layers.first.elements;
      expect(remaining.length, 1);
      expect((remaining.first as StrokeElement).highlighter, isFalse);
    });

    test('jumpToPage & jumpBack maintain bounded stack without push loops', () async {
      final harness = await createHarness();
      addTearDown(harness.dispose);
      await harness.workspace.createDocument(title: 'Jumps', kind: DocumentKind.paged);
      final controller = harness.workspace.activeTab!;
      controller.addPageAfterCurrent();
      controller.addPageAfterCurrent();
      await controller.goToPage(0);
      expect(controller.canJumpBack, isFalse);

      expect(await controller.jumpToPage(2), isTrue);
      expect(controller.pageIndex, 2);
      expect(controller.canJumpBack, isTrue);
      expect(controller.jumpBackPageIndex, 0);

      expect(await controller.jumpBack(), isTrue);
      expect(controller.pageIndex, 0);
      expect(controller.canJumpBack, isFalse);
    });
  });

  group('Alpha.18 UI & Reader integration', () {
    testWidgets(
      'PDF text selection supports one-tap Highlight and Quote-to-Note',
      (tester) async {
        final harness = (await tester.runAsync(createHarness))!;
        addTearDown(() async => harness.dispose());
        final pdfFile = File('${harness.dir.path}/sample.pdf');
        _writeTwoPageOutlinePdf(pdfFile);
        final controller = (await tester.runAsync(() async {
          final imported = await harness.repository.importBook(pdfFile.path);
          await harness.workspace.refresh();
          await harness.workspace.openDocument(imported.id);
          final active = harness.workspace.activeTab!;
          await active.loadReaderInfo();
          await active.loadCurrentPageReaderData();
          return active;
        }))!;
        await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
        await tester.pumpAndSettle();
        expect(controller.currentTextLines, isNotEmpty);

        final firstQuad = controller.currentTextLines.first.chars.first.quad;
        expect(controller.selectWordAt(firstQuad.bounds.center), isTrue);
        await tester.pumpAndSettle();

        // Highlight button appears in TextSelectionBar; excerpt-to-page button
        // has been intentionally removed from the selection bar.
        expect(find.byKey(const ValueKey('text-selection-highlight')), findsOneWidget);
        expect(find.byKey(const ValueKey('text-selection-quote')), findsNothing);

        await tester.tap(find.byKey(const ValueKey('text-selection-highlight')));
        await tester.pumpAndSettle();
        final afterHighlight = controller.page!.layers.first.elements;
        expect(afterHighlight.whereType<StrokeElement>().any((s) => s.highlighter), isTrue);
        // Selection stays active after highlighting so users can chain capture/copy.
        expect(controller.hasTextSelection, isTrue);
        controller.clearTextSelection();
        controller.flush();
        await tester.pumpAndSettle();
      },
    );

    testWidgets('OutlineSheet instant filter expands matching subchapters and records jump-back', (tester) async {
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() async => harness.dispose());
      final pdfFile = File('${harness.dir.path}/outline.pdf');
      _writeTwoPageOutlinePdf(pdfFile);
      final controller = (await tester.runAsync(() async {
        final imported = await harness.repository.importBook(pdfFile.path);
        await harness.workspace.refresh();
        await harness.workspace.openDocument(imported.id);
        final active = harness.workspace.activeTab!;
        await active.loadReaderInfo();
        await active.loadCurrentPageReaderData();
        return active;
      }))!;
      await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('reader-outline')));
      await tester.pumpAndSettle();
      // Left sidebar defaults to remembered tab (Pages); switch to Outline tab.
      await tester.tap(find.byKey(const ValueKey('nav-tab-outline')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('outline-filter-field')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('outline-filter-field')),
        'Quantum',
      );
      await tester.pumpAndSettle();
      // Nested child is auto-expanded when matching filter!
      expect(find.text('Quantum Section'), findsOneWidget);
      await tester.tap(find.text('Quantum Section'));
      await tester.pumpAndSettle();

      expect(controller.pageIndex, 1);
      expect(controller.canJumpBack, isTrue);
      expect(find.byKey(const ValueKey('reader-jump-back')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('reader-jump-back')));
      await tester.pumpAndSettle();
      expect(controller.pageIndex, 0);
      expect(find.byKey(const ValueKey('reader-jump-back')), findsNothing);
    });

    testWidgets('EditorBottomBar quick-color dots and eraser menu work in 1 tap', (tester) async {
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() async => harness.dispose());
      await tester.runAsync(
        () => harness.workspace.createDocument(title: 'QuickColors', kind: DocumentKind.paged),
      );
      await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
      await tester.pumpAndSettle();

      final controller = harness.workspace.activeTab!;
      final redColor = AppColors.penPalette[1];
      final redKey = ValueKey(
        'quick-color-${redColor.toARGB32().toRadixString(16).padLeft(8, '0')}',
      );
      expect(find.byKey(redKey), findsOneWidget);
      await tester.tap(find.byKey(redKey));
      await tester.pumpAndSettle();
      expect(controller.penColor.toARGB32(), redColor.toARGB32());

      // Switch to eraser and toggle highlighter-only & Large size.
      controller.setTool(EditorTool.eraser);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('eraser-options-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('eraser-highlighter-only')));
      await tester.pumpAndSettle();
      expect(controller.eraserHighlighterOnly, isTrue);

      await tester.tap(find.byKey(const ValueKey('eraser-options-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('eraser-size-large')));
      await tester.pumpAndSettle();
      expect(controller.eraserRadius, 24.0);
    });

    testWidgets('MarkdownEditorDialog formatting toolbar inserts bold and heading syntax', (tester) async {
      String? result;
      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Builder(
            builder: (context) => Scaffold(
              body: ElevatedButton(
                onPressed: () async {
                  result = await showMarkdownEditor(
                    context,
                    initial: 'hello',
                    title: 'Markdown',
                  );
                },
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('markdown-format-bar')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('md-fmt-h1')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('md-fmt-bold')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Apply'));
      await tester.pumpAndSettle();
      expect(result, startsWith('# '));
      expect(result, contains('**bold**'));
    });

    testWidgets(
      'Batch 4 (READER-06, READER-02): text selection un-highlight removes highlight with Undo, and spread swipe turns pages',
      (tester) async {
        tester.view.physicalSize = const Size(1280, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final harness = (await tester.runAsync(createHarness))!;
        addTearDown(() async => tester.runAsync(harness.dispose));

        final pdfPath = '${harness.dir.path}/batch4_reader.pdf';
        _writeTwoPageOutlinePdf(File(pdfPath));
        final doc = (await tester.runAsync(
          () => harness.repository.importBook(pdfPath, title: 'Batch4 Book'),
        ))!;
        await tester.runAsync(() async {
          await harness.workspace.refresh();
          await harness.workspace.openDocument(doc.id);
        });
        final controller = harness.workspace.activeTab!;
        controller.setReaderLayout(ReaderLayout.paged);

        await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
        await tester.pumpAndSettle();

        await tester.runAsync(() => controller.loadCurrentPageReaderData());
        final lines = controller.currentTextLines;
        expect(lines, isNotEmpty);
        final firstPt = lines.first.chars.first.quad.bounds.center;
        final lastPt = lines.first.chars.last.quad.bounds.center;
        controller.beginTextSelection(firstPt);
        controller.extendTextSelection(lastPt);
        await tester.pumpAndSettle();

        expect(controller.selectedTextHasHighlight, isFalse);
        expect(find.byKey(const ValueKey('text-selection-unhighlight')), findsNothing);

        // Highlight selection -> un-highlight button appears!
        await tester.tap(find.byKey(const ValueKey('text-selection-highlight')));
        await tester.pumpAndSettle();
        expect(controller.selectedTextHasHighlight, isTrue);
        expect(
          find.byKey(const ValueKey('text-selection-unhighlight')),
          findsOneWidget,
        );

        // Tap un-highlight -> highlight removed!
        await tester.tap(find.byKey(const ValueKey('text-selection-unhighlight')));
        await tester.pumpAndSettle();
        expect(controller.selectedTextHasHighlight, isFalse);
        expect(
          find.byKey(const ValueKey('text-selection-unhighlight')),
          findsNothing,
        );

        // Undo restores the highlight cleanly!
        controller.undo();
        await tester.pumpAndSettle();
        expect(controller.selectedTextHasHighlight, isTrue);

        // READER-02: Switch to spread layout and swipe left to turn page!
        controller.clearTextSelection();
        controller.setReaderLayout(ReaderLayout.spread);
        await tester.pumpAndSettle();
        expect(controller.pageIndex, 0);

        final spreadRect = tester.getRect(
          find.byKey(const ValueKey('reader-spread-viewer')),
        );
        await tester.flingFrom(
          spreadRect.center + const Offset(180, 0),
          const Offset(-360, 0),
          900,
        );
        await tester.pumpAndSettle();
        expect(controller.pageIndex, greaterThan(0));
      },
    );
  });
}
