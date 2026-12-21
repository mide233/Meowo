import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/backlinks_sheet.dart';
import 'package:meowo/features/editor/highlight_harvest.dart';
import 'package:meowo/features/editor/snap_guides.dart';
import 'package:meowo/l10n/generated/app_localizations.dart';

import 'test_helpers.dart';

Widget _wrapApp(Widget child) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

PageTextLine _makeLine(String text, {double y = 100, double x0 = 40}) {
  final chars = <PageTextChar>[];
  var x = x0;
  for (var i = 0; i < text.length; i++) {
    final ch = text[i];
    final w = ch == ' ' ? 5.0 : 9.0;
    chars.add(
      PageTextChar(
        c: ch,
        quad: TextQuad(
          ul: Offset(x, y),
          ur: Offset(x + w, y),
          ll: Offset(x, y + 14),
          lr: Offset(x + w, y + 14),
        ),
      ),
    );
    x += w;
  }
  return PageTextLine(
    text: text,
    bbox: Rect.fromLTRB(x0, y, x, y + 14),
    fontSize: 14,
    chars: chars,
  );
}

void main() {
  group('Sprint 11 Knowledge Backlinks, Highlight/Tape Harvest & Magnetic Snap Guides', () {
    test('computeTranslationSnap snaps to page center & sibling edges and axis-locks', () {
      const start = Rect.fromLTWH(100, 100, 80, 40);
      // Page width 600 -> center X = 300; moving center from 140 by +158 -> 298 (within 6pt of 300)
      final snap = computeTranslationSnap(
        startBounds: start,
        rawDelta: const Offset(158, 12),
        pageSize: const Size(600, 800),
        siblingBounds: const [Rect.fromLTWH(20, 110, 50, 40)],
        threshold: 6.0,
      );
      expect(snap.snappedX, isTrue);
      expect(snap.snappedY, isTrue);
      expect(snap.delta.dx, closeTo(160.0, 1e-6)); // center lands cleanly on 300
      expect(snap.delta.dy, closeTo(10.0, 1e-6)); // top aligns with sibling top 110
      expect(snap.guides.length, 2);

      // Shift axis lock constrains pure horizontal move even when a vertical target is within threshold!
      final locked = computeTranslationSnap(
        startBounds: start,
        rawDelta: const Offset(50, 8),
        pageSize: const Size(600, 240), // center Y = 120 matches start.center.dy!
        siblingBounds: const [Rect.fromLTWH(20, 102, 50, 40)],
        threshold: 6.0,
        axisLock: true,
      );
      expect(locked.delta.dy, 0.0);
      expect(locked.snappedY, isFalse);
    });

    test('computeRotationSnap snaps to 45° magnetic detents and strict 15° with Shift', () {
      final near45 = computeRotationSnap(43.0 * math.pi / 180.0);
      expect(near45.snapped, isTrue);
      expect(near45.displayDegrees, closeTo(45.0, 1e-6));

      final free = computeRotationSnap(22.0 * math.pi / 180.0);
      expect(free.snapped, isFalse);
      expect(free.displayDegrees, closeTo(22.0, 1e-6));

      final shift15 = computeRotationSnap(
        22.0 * math.pi / 180.0,
        strict15Deg: true,
      );
      expect(shift15.snapped, isTrue);
      expect(shift15.displayDegrees, closeTo(15.0, 1e-6));
    });

    test('harvestHighlightedPassages & harvestStudyTapeClozes extract exact text & cloze cards', () {
      final line = _makeLine('Energy equals mass times speed squared', y: 100, x0: 40);
      // "Energy equals" spans roughly x=40..150
      final hlStroke = StrokeElement(
        id: 'h1',
        color: const Color(0xFFFFD54F),
        width: 12,
        highlighter: true,
        opacity: 1,
        brush: BrushKind.ballpoint,
        points: const [
          StrokePoint(Offset(44, 107), 1),
          StrokePoint(Offset(145, 107), 1),
        ],
      );
      // "mass" starts at index 14 -> x = 40 + 13*9 + 5 = ~162..198
      final tapeStroke = StrokeElement(
        id: 't1',
        color: const Color(0xFFE6A100),
        width: 8,
        highlighter: false,
        opacity: 1,
        brush: BrushKind.tape,
        points: const [
          StrokePoint(Offset(162, 107), 1),
          StrokePoint(Offset(195, 107), 1),
        ],
      );
      final page = PageModel(
        id: 'p1',
        index: 0,
        width: 600,
        height: 800,
        background: PageBackground.blank,
        body: null,
        isNotePage: false,
        sourceAssetId: null,
        sourceIndex: 0,
        layers: [
          PageLayer(
            id: 'l1',
            name: 'Layer 1',
            index: 0,
            visible: true,
            locked: false,
            opacity: 1,
            elements: [hlStroke, tapeStroke],
          ),
        ],
      );

      final highlights = harvestHighlightedPassages(
        page: page,
        lines: [line],
        documentId: 'doc-1',
        documentTitle: 'Relativity',
        pageIndex: 0,
        pageLabel: '1',
      );
      expect(highlights, isNotEmpty);
      expect(highlights.first.text, contains('Energy'));
      final md = formatHighlightDigestMarkdown(
        documentTitle: 'Relativity',
        highlights: highlights,
      );
      expect(md, contains('# Relativity — Highlights'));
      expect(md, contains('> '));

      final clozes = harvestStudyTapeClozes(
        page: page,
        lines: [line],
        documentId: 'doc-1',
        documentTitle: 'Relativity',
        pageIndex: 0,
        pageLabel: '1',
      );
      expect(clozes.length, 1);
      expect(clozes.first.fromStudyTape, isTrue);
      expect(clozes.first.frontPrompt, contains('{{c1::'));
      expect(clozes.first.backAnswer, contains('mass'));
    });

    testWidgets('BacklinksInspectorTab aggregates linked Flashcards, Memos & Todos and filters by page', (tester) async {
      final harness = await tester.runAsync(createHarness);
      addTearDown(() async {
        await tester.runAsync(harness!.dispose);
      });
      late String docId;
      await tester.runAsync(() async {
        await harness!.workspace.createDocument(
          title: 'Neuroscience Guide',
          kind: DocumentKind.paged,
        );
        final ctrl = harness.workspace.activeTab!;
        docId = ctrl.documentId;
        ctrl.addPageAfterCurrent();
        await ctrl.jumpToPage(0);
        await ctrl.flush();

        harness.repository.createFlashcard(
          frontMarkdown: 'What is LTP?',
          backMarkdown: 'Long-term potentiation',
          sourceRef: SourceRef(documentId: docId, pageIndex: 0, pageLabel: '1'),
        );
        harness.repository.createMemo(
          basicMarkdown: 'Hippocampus consolidation note',
          sourceRef: SourceRef(documentId: docId, pageIndex: 1, pageLabel: '2'),
        );
        harness.repository.createTodoItem(
          title: 'Re-read synaptic plasticity chapter',
          sourceRef: SourceRef(documentId: docId, pageIndex: 0, pageLabel: '1'),
        );
      });

      final controller = harness!.workspace.activeTab!;
      await tester.pumpWidget(
        _wrapApp(
          SizedBox(
            width: 340,
            height: 600,
            child: BacklinksInspectorTab(controller: controller),
          ),
        ),
      );
      // Wait for async read-only worker isolate query to complete.
      for (var i = 0; i < 25; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
        if (find.text('What is LTP?').evaluate().isNotEmpty) break;
      }

      expect(find.text('What is LTP?'), findsOneWidget);
      expect(find.text('Hippocampus consolidation note'), findsOneWidget);
      expect(find.text('Re-read synaptic plasticity chapter'), findsOneWidget);

      // Filter to page 1 only -> hides page 2 memo!
      await tester.tap(find.byKey(const ValueKey('backlinks-filter-page')));
      await tester.pump();
      for (var i = 0; i < 25; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
        if (find.text('Hippocampus consolidation note').evaluate().isEmpty) break;
      }
      expect(find.text('What is LTP?'), findsOneWidget);
      expect(find.text('Re-read synaptic plasticity chapter'), findsOneWidget);
      expect(find.text('Hippocampus consolidation note'), findsNothing);
    });
  });
}
