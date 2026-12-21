import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/study_board_logic.dart';

import 'test_helpers.dart';

void main() {
  group('Sprint 18 Liquid Study Board — Excerpt Pinning, Auto-Routing Connectors & Synthesis', () {
    test('buildConnectorArrowPoints generates smooth Bézier + arrowhead polyline', () {
      const a = Rect.fromLTWH(40, 40, 200, 80);
      const b = Rect.fromLTWH(340, 60, 200, 80);
      final pts = buildConnectorArrowPoints(a, b);
      // 21 Bézier curve samples + 3 arrowhead wing segments = 24 points.
      expect(pts.length, 24);
      expect(pts.first.offset.dx, closeTo(a.right + 8.0, 0.5));
      expect(pts[20].offset.dx, closeTo(b.left - 8.0, 0.5));
      for (final p in pts) {
        expect(p.offset.dx.isFinite, isTrue);
        expect(p.offset.dy.isFinite, isTrue);
      }
    });

    test('synthesizeCardsToMarkdown respects directed connector topological order & handles cycles', () {
      const cardA = TextElement(
        id: 'a',
        x: 400,
        y: 300,
        w: 200,
        h: 80,
        markdown: '[[Book#p1]]\n\n> Premise A',
        fontSize: 15,
        lineHeight: 1.4,
        color: Color(0xFF000000),
        align: TextAlignment.left,
        opacity: 1,
      );
      const cardB = TextElement(
        id: 'b',
        x: 40,
        y: 40,
        w: 200,
        h: 80,
        markdown: '[[Book#p2]]\n\n> Conclusion B',
        fontSize: 15,
        lineHeight: 1.4,
        color: Color(0xFF000000),
        align: TextAlignment.left,
        opacity: 1,
      );
      // Even though B is spatially above/left of A, connector A -> B puts A first!
      final conn = StrokeElement(
        id: 'c1',
        color: const Color(0xFF9A5218),
        width: 2.2,
        opacity: 1,
        highlighter: false,
        fromElementId: 'a',
        toElementId: 'b',
        points: buildConnectorArrowPoints(cardA.bounds, cardB.bounds),
      );
      final outline = synthesizeCardsToMarkdown([cardB, cardA], [conn]);
      expect(outline.indexOf('Premise A'), lessThan(outline.indexOf('Conclusion B')));

      // Cycle A -> B -> A never drops cards or loops infinitely.
      final backConn = conn.copyWith(fromElementId: 'b', toElementId: 'a');
      final cycleOutline = synthesizeCardsToMarkdown([cardA, cardB], [conn, backConn]);
      expect(cycleOutline, contains('Premise A'));
      expect(cycleOutline, contains('Conclusion B'));

      // Flashcard extraction handles linked excerpt cards cleanly.
      final pair = extractFlashcardPairFromTextCard(cardA);
      expect(pair, isNotNull);
      expect(pair!.front, 'Book · p.1');
      expect(pair.back, 'Premise A');
    });

    testWidgets(
      'pinExcerptToStudyBoard creates dot-grid Infinite Study Board, opens Split View on wide screens, connects & live-reroutes arrows across save/reload',
      (tester) async {
        final harness = await tester.runAsync(createHarness);
        addTearDown(() async {
          await tester.runAsync(harness!.dispose);
        });

        await tester.runAsync(() async {
          await harness!.workspace.createDocument(
            title: 'Color & Light',
            kind: DocumentKind.paged,
          );
          final sourceCtrl = harness.workspace.activeTab!;
          final sourceId = sourceCtrl.documentId;

          // 1. Pin first excerpt on wide viewport (>= 680dp) -> auto-creates
          // Infinite dot-grid Study Board & opens Split View!
          final res1 = await harness.workspace.pinExcerptToStudyBoard(
            sourceDocId: sourceId,
            sourceTitle: 'Color & Light',
            sourcePageIndex: 11,
            excerpt: 'Light reveals form through value planes.',
            viewportWidth: 1024,
          );
          expect(res1, isNotNull);
          expect(res1!.openedInSplit, isTrue);
          expect(res1.board.kind, DocumentKind.infinite);
          expect(harness.workspace.secondaryTab?.documentId, res1.board.documentId);

          // 2. Pin second excerpt -> reuses the SAME Study Board without overlap!
          final res2 = await harness.workspace.pinExcerptToStudyBoard(
            sourceDocId: sourceId,
            sourceTitle: 'Color & Light',
            sourcePageIndex: 14,
            excerpt: 'Warm light produces cool shadows.',
            viewportWidth: 1024,
          );
          expect(res2!.board.documentId, res1.board.documentId);

          final board = res1.board;
          final cards = board.page!.layers.first.elements
              .whereType<TextElement>()
              .toList();
          expect(cards.length, 2);
          expect(cards[0].bounds.overlaps(cards[1].bounds), isFalse);
          expect(cards[0].markdown, contains('[[Color & Light#p12]]'));
          expect(cards[1].markdown, contains('[[Color & Light#p15]]'));

          // 3. Connect both cards with an auto-routing connector arrow!
          board.selectAll();
          expect(board.selectedConnectableCount, 2);
          final created = board.connectSelectedCards();
          expect(created, 1);
          // Re-connecting the same pair is idempotent (no duplicate arrow).
          expect(board.connectSelectedCards(), 0);

          final connBefore = board.page!.layers.first.elements
              .whereType<StrokeElement>()
              .singleWhere((s) => s.isConnector);
          final startBefore = connBefore.points.first.offset;
          final endBefore = connBefore.points[20].offset;

          // 4. Move the second card -> connector arrow auto-reroutes live!
          board.clearSelection();
          expect(board.selectAt(cards[1].bounds.center), isTrue);
          board.beginSelectionTransform();
          board.updateSelectionTranslation(const Offset(0, 450));
          board.endSelectionTransform();

          final connAfterMove = board.page!.layers.first.elements
              .whereType<StrokeElement>()
              .singleWhere((s) => s.isConnector);
          expect(connAfterMove.points[20].offset.dy, greaterThan(endBefore.dy + 250));
          expect(connAfterMove.points.first.offset, isNot(equals(startBefore)));

          // 5. Flush & reload via MPK1 -> fromElementId / toElementId persist!
          expect(await board.flush(), isTrue);
          final reloadedPage = harness.workspace.repository.getPage(
            board.documentId,
            pageIndex: 0,
          );
          final reloadedConn = reloadedPage.layers.first.elements
              .whereType<StrokeElement>()
              .singleWhere((s) => s.isConnector);
          expect(reloadedConn.fromElementId, cards[0].id);
          expect(reloadedConn.toElementId, cards[1].id);

          // 6. Synthesis outline preserves topological order & deep wiki-links.
          board.selectAll();
          final outline = board.buildSelectedCardsOutline();
          expect(outline, contains('[[Color & Light#p12]]'));
          expect(outline, contains('[[Color & Light#p15]]'));
          expect(
            outline.indexOf('Light reveals form'),
            lessThan(outline.indexOf('Warm light produces')),
          );

          // 7. Scaling a connected cluster preserves connector bindings & stroke width.
          board.beginSelectionTransform();
          final startBounds = board.selectionBounds!;
          board.updateSelectionScale(
            Rect.fromLTWH(
              startBounds.left,
              startBounds.top,
              startBounds.width * 1.4,
              startBounds.height * 1.4,
            ),
          );
          board.endSelectionTransform();
          final scaledConn = board.page!.layers.first.elements
              .whereType<StrokeElement>()
              .singleWhere((s) => s.isConnector);
          expect(scaledConn.width, closeTo(2.2, 0.01));

          // 8. Duplicating a connected cluster rebinds the cloned connector to cloned cards!
          board.selectAll();
          board.duplicateSelection();
          final allConns = board.page!.layers.first.elements
              .whereType<StrokeElement>()
              .where((s) => s.isConnector)
              .toList();
          expect(allConns.length, 2);
          expect(allConns[1].fromElementId, isNot(equals(allConns[0].fromElementId)));
          expect(allConns[1].toElementId, isNot(equals(allConns[0].toElementId)));

          // 9. Deleting an endpoint card cascade-deletes its attached connector (undoable)!
          board.clearSelection();
          final firstCardId = allConns[0].fromElementId!;
          final firstCard = board.page!.elementById(firstCardId)!;
          expect(board.selectAt(firstCard.bounds.center), isTrue);
          board.deleteSelection();
          expect(
            board.page!.layers.first.elements
                .whereType<StrokeElement>()
                .where((s) => s.isConnector)
                .length,
            1,
          );
          board.undo();
          expect(
            board.page!.layers.first.elements
                .whereType<StrokeElement>()
                .where((s) => s.isConnector)
                .length,
            2,
          );

          // 10. Very long (>500B) source title fits cleanly and reuses the same Study Board!
          final longTitle = 'A' * 495;
          await harness.workspace.createDocument(
            title: longTitle,
            kind: DocumentKind.paged,
          );
          final longSrcId = harness.workspace.activeTab!.documentId;
          final p1 = await harness.workspace.pinExcerptToStudyBoard(
            sourceDocId: longSrcId,
            sourceTitle: longTitle,
            sourcePageIndex: 0,
            excerpt: 'First long title excerpt.',
            viewportWidth: 360,
          );
          final p2 = await harness.workspace.pinExcerptToStudyBoard(
            sourceDocId: longSrcId,
            sourceTitle: longTitle,
            sourcePageIndex: 0,
            excerpt: 'Second long title excerpt.',
            viewportWidth: 360,
          );
          expect(p1, isNotNull);
          expect(p1!.openedInSplit, isFalse);
          expect(p2!.board.documentId, p1.board.documentId);
        });
      },
    );
  });
}
