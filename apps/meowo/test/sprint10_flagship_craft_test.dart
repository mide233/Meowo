import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/export_models.dart';
import 'package:meowo/features/editor/editor_bars.dart';
import 'package:meowo/features/editor/pdf_export_scope.dart';
import 'package:meowo/features/editor/reader_spread_view.dart';
import 'package:meowo/features/editor/reading_pace.dart';
import 'package:meowo/features/editor/stamp_library.dart';
import 'package:meowo/l10n/generated/app_localizations.dart';

import 'test_helpers.dart';

Widget _wrapApp(Widget child) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  group('Sprint 10 PDF Tape Mode, 2-Page Book Spread, Pace ETA & Vector Stamps', () {
    test('ReadingPaceTracker filters skims/idle pauses and computes accurate ETA', () {
      var now = DateTime(2026, 12, 22, 10, 0, 0);
      final tracker = ReadingPaceTracker(clock: () => now);
      tracker.onPageVisible(0);
      // Skim (< 3s) ignored
      now = now.add(const Duration(seconds: 1));
      tracker.onPageVisible(1);
      expect(tracker.sampleCount, 0);
      expect(tracker.estimatedMinutesRemaining(10), isNull);

      // Idle (> 120s) ignored
      now = now.add(const Duration(seconds: 200));
      tracker.onPageVisible(2);
      expect(tracker.sampleCount, 0);

      // Two valid 30s turns -> 30s/page -> 10 pages remaining = 5 min
      now = now.add(const Duration(seconds: 30));
      tracker.onPageVisible(3);
      expect(tracker.estimatedMinutesRemaining(10), isNull); // needs >=2 samples

      now = now.add(const Duration(seconds: 30));
      tracker.onPageVisible(4);
      expect(tracker.sampleCount, 2);
      expect(tracker.estimatedMinutesRemaining(10), 5);
      expect(tracker.estimatedMinutesRemaining(1), 0); // < 1 min left
      expect(tracker.estimatedMinutesRemaining(0), isNull);
    });

    test('ReaderSpreadView pairing handles solo cover, interior pairs, and spread turns', () {
      // 6-page book with solo cover: [null, 0], [1, 2], [3, 4], [5, null]
      expect(spreadPagesFor(0, 6, coverSolo: true), (left: null, right: 0));
      expect(spreadPagesFor(1, 6, coverSolo: true), (left: 1, right: 2));
      expect(spreadPagesFor(2, 6, coverSolo: true), (left: 1, right: 2));
      expect(spreadPagesFor(5, 6, coverSolo: true), (left: 5, right: null));

      expect(nextSpreadPageIndex(0, 6, coverSolo: true), 1);
      expect(nextSpreadPageIndex(1, 6, coverSolo: true), 3);
      expect(nextSpreadPageIndex(5, 6, coverSolo: true), isNull);
      expect(previousSpreadPageIndex(3, 6, coverSolo: true), 1);
      expect(previousSpreadPageIndex(1, 6, coverSolo: true), 0);
      expect(previousSpreadPageIndex(0, 6, coverSolo: true), isNull);

      // Codec roundtrip for ReaderLayout.spread
      expect(decodeReaderLayout(encodeReaderLayout(ReaderLayout.spread)), ReaderLayout.spread);
      expect(decodeReaderLayout('corrupt'), ReaderLayout.paged);
    });

    test('Vector stamps serialize defensively and enforce bounds', () {
      expect(builtInVectorStamps.length, 10);
      expect(decodeCustomStamps('not json'), isEmpty);
      expect(decodeCustomStamps('{}'), isEmpty);

      final sampleStroke = StrokeElement(
        id: 's1',
        color: const Color(0xFF1E3A8A),
        width: 3.0,
        highlighter: false,
        opacity: 1.0,
        brush: BrushKind.ballpoint,
        points: const [
          StrokePoint(Offset(10, 20), 0.8),
          StrokePoint(Offset(50, 80), 0.8),
          StrokePoint(Offset(90, 20), 0.8),
        ],
      );
      final stamp = stampFromSelectedStrokes(
        id: 'custom-1',
        name: 'My Check',
        strokes: [sampleStroke],
      );
      expect(stamp, isNotNull);
      final encoded = encodeCustomStamps([stamp!]);
      final decoded = decodeCustomStamps(encoded);
      expect(decoded.length, 1);
      expect(decoded.first.name, 'My Check');
      expect(decoded.first.strokes.first.points.length, 3);
    });

    testWidgets('EditorController inserts stamp atomically with Undo/Redo and saves custom stamp', (tester) async {
      final harness = await tester.runAsync(createHarness);
      addTearDown(() async {
        await tester.runAsync(harness!.dispose);
      });
      await tester.runAsync(() async {
        await harness!.workspace.createDocument(
          title: 'Stamp Lab',
          kind: DocumentKind.paged,
        );
      });
      final controller = harness!.workspace.activeTab!;
      expect(controller.page!.layers.first.elements, isEmpty);

      // Insert 8-stroke 2D Coordinate Axes in ONE atomic undoable action!
      final axes = builtInVectorStamps.firstWhere((s) => s.id == 'builtin-axes');
      expect(controller.insertStamp(axes), isTrue);
      expect(controller.page!.layers.first.elements.length, axes.strokes.length);
      expect(controller.selectedIds.length, axes.strokes.length);

      // Save selected strokes as a custom reusable stamp.
      expect(controller.saveSelectionAsStamp('Cartesian Grid'), isTrue);
      expect(controller.customStamps.length, 1);
      expect(controller.customStamps.first.name, 'Cartesian Grid');

      // Single undo removes ALL 8 strokes of the stamp atomically!
      controller.undo();
      expect(controller.page!.layers.first.elements, isEmpty);
      controller.redo();
      expect(controller.page!.layers.first.elements.length, axes.strokes.length);

      // Stamp tray widget inserts a stamp on tap cleanly.
      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showVectorStampTray(context, controller),
              child: const Text('Open Stamps'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Stamps'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('stamp-tile-builtin-star')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('stamp-tile-builtin-star')));
      await tester.pumpAndSettle();
      expect(controller.page!.layers.first.elements.length, axes.strokes.length + 1);
      await tester.runAsync(controller.flush);
    });

    testWidgets('ReaderSpreadView renders two pages side-by-side on wide tablet viewport', (tester) async {
      final harness = await tester.runAsync(createHarness);
      addTearDown(() async {
        await tester.runAsync(harness!.dispose);
      });
      await tester.runAsync(() async {
        await harness!.workspace.createDocument(
          title: 'Wide Spread Book',
          kind: DocumentKind.paged,
        );
        final ctrl = harness.workspace.activeTab!;
        ctrl.addPageAfterCurrent();
        ctrl.addPageAfterCurrent();
        await ctrl.jumpToPage(1);
        await ctrl.flush();
      });
      final controller = harness!.workspace.activeTab!;
      await tester.binding.setSurfaceSize(const Size(1024, 768));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        _wrapApp(
          ReaderSpreadView(
            controller: controller,
            onReaderChromeToggle: () {},
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('spread-page-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('spread-page-2')), findsOneWidget);
    });

    testWidgets('PdfExportScopeDialog returns selected StudyTapeExportMode', (tester) async {
      PdfExportOptionsResult? result;
      final pages = [
        const PdfExportPageSnapshot(
          id: 'p1',
          isNotePage: true,
          annotationCount: 2,
        ),
        const PdfExportPageSnapshot(
          id: 'p2',
          isNotePage: true,
          annotationCount: 0,
        ),
      ];
      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                result = await showPdfExportOptionsDialog(
                  context,
                  pages: pages,
                  currentIndex: 0,
                  showPreserveTextOption: false,
                  showStudyTapeOption: true,
                );
              },
              child: const Text('Export'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Export'));
      await tester.pumpAndSettle();
      expect(find.byKey(kPdfExportTapeModeKey), findsOneWidget);
      await tester.tap(find.text('Answer key'));
      await tester.pump();
      await tester.tap(find.byKey(kPdfExportSubmitKey));
      await tester.pumpAndSettle();
      expect(result, isNotNull);
      expect(result!.studyTapeMode, StudyTapeExportMode.revealed);
    });
  });
}
