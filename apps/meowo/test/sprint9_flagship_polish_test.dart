import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/ink_geometry.dart';
import 'package:meowo/features/editor/page_painter.dart';
import 'package:meowo/features/study/flashcard_io.dart';
import 'package:meowo/features/study/focus_timer.dart';
import 'package:meowo/l10n/generated/app_localizations.dart';
import 'package:meowo/ui/command_palette.dart';

import 'test_helpers.dart';

Widget _wrapApp(Widget child) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  group('Sprint 9 Precision Shapes, Dark Auto-Ink, Anki TSV & Command Palette', () {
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

    test('Anki TSV export & import roundtrip preserves formulas, newlines, and decks safely', () {
      final cards = [
        const FlashcardModel(
          id: '1',
          frontMarkdown: 'Euler identity?',
          backMarkdown: 'Line 1\n\$\$e^{i\\pi} + 1 = 0\$\$',
          deck: 'Math',
          dueAt: 0,
          createdAt: 0,
          updatedAt: 0,
        ),
        const FlashcardModel(
          id: '2',
          frontMarkdown: 'ATP role?',
          backMarkdown: 'Cellular energy currency',
          deck: '',
          dueAt: 0,
          createdAt: 0,
          updatedAt: 0,
        ),
      ];
      final tsv = exportFlashcardsToTsv(cards);
      expect(tsv, contains('"'));

      final parsed = parseFlashcardsFromTsv('# comment\n\n$tsv\ninvalid-single-col');
      expect(parsed.length, 2);
      expect(parsed[0].front, 'Euler identity?');
      expect(parsed[0].back, contains('\n'));
      expect(parsed[0].deck, 'Math');
      expect(parsed[1].front, 'ATP role?');
      expect(parsed[1].deck, '');
    });

    test('Anki TSV preserves LaTeX \\neq/\\nabla, RFC quotes, bare CR and strips NUL', () {
      const latexFront = r'$$\nabla f \neq 0$$';
      const latexBack = 'Line 1\n"Quoted"\tTab\x00Clean';
      final cards = [
        const FlashcardModel(
          id: 'l1',
          deck: 'Physics',
          frontMarkdown: latexFront,
          backMarkdown: latexBack,
          dueAt: 0,
          intervalDays: 0,
          ease: 2.5,
          repetitions: 0,
          createdAt: 0,
          updatedAt: 0,
        ),
      ];
      final exported = exportFlashcardsToTsv(cards);
      final parsed = parseFlashcardsFromTsv(
        '${exported.replaceAll('\n', '\r')}\rUnquoted\\nLine2\t\\nu + \\natural',
      );
      expect(parsed.length, 2);
      expect(parsed[0].front, latexFront);
      expect(parsed[0].back, 'Line 1\n"Quoted"\tTabClean');
      expect(parsed[0].deck, 'Physics');
      expect(parsed[1].front, 'Unquoted\nLine2');
      expect(parsed[1].back, r'\nu + \natural');
    });

    test('FocusTimerController clamps backward wall-clock jumps to totalSeconds', () {
      var now = DateTime(2026, 12, 22, 12, 0, 0);
      final timer = FocusTimerController(clock: () => now);
      addTearDown(timer.dispose);
      timer.selectPresetMinutes(5);
      timer.start();
      // Simulate OS NTP backward jump by 1 hour.
      now = now.subtract(const Duration(hours: 1));
      timer.syncFromClock();
      expect(timer.remainingSeconds, 300);
    });

    testWidgets('Command Palette excludes Trash docs and matches active docs & todos', (tester) async {
      final harness = await tester.runAsync(createHarness);
      addTearDown(() async {
        await tester.runAsync(harness!.dispose);
      });
      await tester.runAsync(() async {
        await harness!.workspace.createDocument(
          title: 'Differential Geometry Notes',
          kind: DocumentKind.paged,
        );
        await harness.workspace.createDocument(
          title: 'Trashed Geometry Draft',
          kind: DocumentKind.paged,
        );
        final doomedId = harness.workspace.activeTab!.documentId;
        await harness.workspace.showLibrary();
        harness.repository.deleteDocument(doomedId);
        harness.repository.createTodoItem(title: 'Solve Differential Homework');
        harness.workspace.setFilter(LibraryFilter.trash);
      });

      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showMeowoCommandPalette(
                context,
                workspace: harness!.workspace,
              ),
              child: const Text('Palette'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Palette'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('command-palette-dialog')), findsOneWidget);
      await tester.enterText(
        find.byKey(const ValueKey('command-palette-input')),
        'Differential',
      );
      await tester.pump();
      expect(find.text('Differential Geometry Notes'), findsOneWidget);
      expect(find.text('Solve Differential Homework'), findsOneWidget);
      expect(find.text('Trashed Geometry Draft'), findsNothing);
    });
  });
}
