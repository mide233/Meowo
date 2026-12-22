import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/book_mindmap_synthesizer.dart';
import 'package:meowo/features/editor/reader_sheets.dart';
import 'package:meowo/l10n/l10n.dart';
import 'package:meowo/ui/theme.dart';

import 'test_helpers.dart';

PageModel _emptyBoardPage([List<CanvasElement> elements = const []]) {
  return PageModel(
    id: 'board-p1',
    index: 0,
    width: 1200,
    height: 900,
    body: null,
    isNotePage: true,
    sourceAssetId: '',
    sourceIndex: null,
    background: PageBackground.dotted,
    layers: [
      PageLayer(
        id: 'layer-1',
        index: 0,
        name: 'Notes',
        visible: true,
        locked: false,
        opacity: 1,
        elements: elements,
      ),
    ],
  );
}

Widget _localizedApp(Widget home) {
  return MaterialApp(
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    theme: MeowoTheme.light(),
    home: home,
  );
}

void main() {
  group('Sprint 25 Book-to-Mindmap pure synthesizer & incremental sync', () {
    test('maps nested TOC chapters, produces zero-overlap DAG layout & live Bézier connectors', () {
      final outline = [
        BookOutlineNode(
          title: 'Chapter 1: Light & Form',
          pageIndex: 0,
          children: [
            BookOutlineNode(title: '1.1 Form Principle', pageIndex: 2),
            BookOutlineNode(title: '1.2 Cast Shadows', pageIndex: 6),
          ],
        ),
        BookOutlineNode(title: 'Chapter 2: Color Wheel', pageIndex: 12),
        BookOutlineNode(title: 'Chapter 3: Empty Appendix', pageIndex: 25),
      ];
      final excerpts = [
        const MindmapExcerptInput(
          pageIndex: 3,
          pageLabel: '4',
          text: 'Terminator separates light side from shadow side.',
        ),
        const MindmapExcerptInput(
          pageIndex: 14,
          pageLabel: '15',
          text: 'Complementary colors sit opposite on the wheel.',
        ),
      ];

      // populatedChaptersOnly: true skips Chapter 3 and 1.2 while keeping Chapter 1 -> 1.1 & Chapter 2!
      final plan = synthesizeBookMindmapPlan(
        boardPage: _emptyBoardPage(),
        bookTitle: 'Color and Light',
        bookAuthor: 'James Gurney',
        outline: outline,
        sourceToDocIndex: {for (var i = 0; i < 30; i++) i: i},
        excerpts: excerpts,
        populatedChaptersOnly: true,
      );

      expect(plan.chaptersAdded, 3); // Ch 1, 1.1, Ch 2
      expect(plan.excerptsAdded, 2);
      expect(plan.newCards.length, 6); // Root + 3 chapters + 2 excerpts
      expect(plan.newConnectors.length, 5); // Tree with 6 nodes -> 5 directed edges!

      // Verify ZERO pairwise overlap between synthesized cards!
      for (var i = 0; i < plan.newCards.length; i++) {
        for (var j = i + 1; j < plan.newCards.length; j++) {
          expect(
            plan.newCards[i].bounds.overlaps(plan.newCards[j].bounds),
            isFalse,
            reason:
                'Cards $i and $j overlapped: ${plan.newCards[i].bounds} vs ${plan.newCards[j].bounds}',
          );
        }
      }

      // Every connector references valid card IDs and has arrowhead polyline points.
      final cardIds = plan.newCards.map((c) => c.id).toSet();
      for (final conn in plan.newConnectors) {
        expect(cardIds.contains(conn.fromElementId), isTrue);
        expect(cardIds.contains(conn.toElementId), isTrue);
        expect(conn.points.length, greaterThan(10));
      }

      // Incremental sync on the populated board skips duplicates and appends ONLY new excerpts!
      final populatedBoard = _emptyBoardPage([
        ...plan.newConnectors,
        ...plan.newCards,
      ]);
      final syncPlan = synthesizeBookMindmapPlan(
        boardPage: populatedBoard,
        bookTitle: 'Color and Light',
        bookAuthor: 'James Gurney',
        outline: outline,
        sourceToDocIndex: {for (var i = 0; i < 30; i++) i: i},
        excerpts: [
          ...excerpts,
          const MindmapExcerptInput(
            pageIndex: 16,
            pageLabel: '17',
            text: 'Gamut masking restricts saturation deliberately.',
          ),
        ],
        populatedChaptersOnly: true,
      );

      expect(syncPlan.skippedDuplicates, 2);
      expect(syncPlan.chaptersAdded, 0);
      expect(syncPlan.excerptsAdded, 1);
      expect(syncPlan.newCards.length, 1);
      expect(syncPlan.newConnectors.length, 1);
      // Connector links straight from existing Chapter 2 card!
      final ch2Card = plan.newCards.firstWhere(
        (c) => c.markdown.contains('Chapter 2: Color Wheel'),
      );
      expect(syncPlan.newConnectors.single.fromElementId, ch2Card.id);
      expect(
        syncPlan.newConnectors.single.toElementId,
        syncPlan.newCards.single.id,
      );
    });

    test('falls back cleanly to page-group branches when book has no TOC outline', () {
      final plan = synthesizeBookMindmapPlan(
        boardPage: _emptyBoardPage(),
        bookTitle: 'Scanned Paper',
        outline: const [],
        sourceToDocIndex: const {},
        excerpts: const [
          MindmapExcerptInput(pageIndex: 1, pageLabel: '2', text: 'Intro claim'),
          MindmapExcerptInput(pageIndex: 12, pageLabel: '13', text: 'Proof step'),
        ],
      );
      expect(plan.chaptersAdded, 2); // Pages 1-10, Pages 11-20
      expect(plan.excerptsAdded, 2);
      expect(
        plan.newCards.any((c) => c.markdown.contains('Pages 1–10')),
        isTrue,
      );
      expect(
        plan.newCards.any((c) => c.markdown.contains('Pages 11–20')),
        isTrue,
      );
    });

    test('disambiguates duplicate subsection titles across chapters, dark paper inks, horizontal arrows & long shared-prefix excerpts', () {
      final outline = [
        BookOutlineNode(
          title: 'Chapter 1\nFoundations',
          pageIndex: 0,
          children: [
            BookOutlineNode(title: 'Exercises', pageIndex: 4),
          ],
        ),
        BookOutlineNode(
          title: 'Chapter 2: Advanced',
          pageIndex: 10,
          children: [
            BookOutlineNode(title: 'Exercises', pageIndex: 18),
          ],
        ),
      ];
      final sharedPrefix =
          'Theorem 1 (Fundamental Continuity Lemma for Compact Metric Spaces in R^n): ';
      final excerpts = [
        MindmapExcerptInput(
          pageIndex: 5,
          pageLabel: '6',
          text: '${sharedPrefix}Part A proves uniform continuity.',
        ),
        MindmapExcerptInput(
          pageIndex: 5,
          pageLabel: '6',
          text: '${sharedPrefix}Part B proves boundedness on compact sets.',
        ),
        const MindmapExcerptInput(
          pageIndex: 19,
          pageLabel: '20',
          text: 'Chapter 2 exercise proof.',
        ),
      ];

      final plan = synthesizeBookMindmapPlan(
        boardPage: _emptyBoardPage(),
        bookTitle: 'Real Analysis',
        outline: outline,
        sourceToDocIndex: {for (var i = 0; i < 30; i++) i: i},
        excerpts: excerpts,
        populatedChaptersOnly: false,
        darkPaper: true,
      );

      // 2 distinct "Exercises" cards (one under Ch1, one under Ch2) + both shared-prefix excerpts kept!
      final exerciseCards = plan.newCards
          .where((c) => c.markdown.contains('### Exercises'))
          .toList();
      expect(exerciseCards.length, 2);
      expect(plan.excerptsAdded, 3);

      // Zero pairwise overlaps across all synthesized cards.
      for (var i = 0; i < plan.newCards.length; i++) {
        for (var j = i + 1; j < plan.newCards.length; j++) {
          expect(
            plan.newCards[i].bounds.overlaps(plan.newCards[j].bounds),
            isFalse,
          );
        }
      }

      // Dark paper: every card uses high-luminance text ink (> 0.35)!
      for (final card in plan.newCards) {
        expect(card.color.computeLuminance(), greaterThan(0.35));
      }

      // Incremental re-sync adds 0 cards (multi-line title + duplicate Exercises + shared prefix all matched!).
      final populated = _emptyBoardPage([...plan.newConnectors, ...plan.newCards]);
      final resync = synthesizeBookMindmapPlan(
        boardPage: populated,
        bookTitle: 'Real Analysis',
        outline: outline,
        sourceToDocIndex: {for (var i = 0; i < 30; i++) i: i},
        excerpts: excerpts,
        populatedChaptersOnly: false,
        darkPaper: true,
      );
      expect(resync.isEmpty, isTrue);
      expect(resync.skippedDuplicates, 3);
    });
  });

  test('WorkspaceController.synthesizeBookMindmap never hijacks a paged note & never creates orphan board on empty input', () async {
    final harness = await createHarness();
    addTearDown(() async => harness.dispose());

    final pdfFile = File(
      '${harness.dir.path}/mindmap-guard-${DateTime.now().microsecondsSinceEpoch}.pdf',
    );
    writeTestPdf(pdfFile);
    final imported = await harness.repository.importBook(pdfFile.path);
    final pagedNote = harness.repository.createDocument(
      title: 'Regular Paged Note',
      kind: DocumentKind.paged,
    );
    await harness.workspace.refresh();
    await harness.workspace.openDocument(imported.id);
    final bookCtrl = harness.workspace.activeTab!;
    await harness.workspace.openDocument(pagedNote.document.id);
    await harness.workspace.openDocument(imported.id);
    harness.workspace.secondaryTab = harness.workspace.tabs
        .firstWhere((t) => t.documentId == pagedNote.document.id);

    // 1. Empty synthesis (0 TOC, 0 excerpts) creates NO orphan Study Board!
    final beforeDocCount = harness.repository.listDocuments(trash: false).length;
    final emptyRes = await harness.workspace.synthesizeBookMindmap(
      bookController: bookCtrl,
      excerpts: const [],
      viewportWidth: 1000,
    );
    expect(emptyRes, isNull);
    expect(
      harness.repository.listDocuments(trash: false).length,
      beforeDocCount,
    );

    // 2. Non-empty synthesis creates a dedicated Infinite Study Board instead of hijacking the paged note!
    final res = await harness.workspace.synthesizeBookMindmap(
      bookController: bookCtrl,
      excerpts: const [
        MindmapExcerptInput(
          pageIndex: 0,
          pageLabel: '1',
          text: 'Must land on infinite board',
        ),
      ],
      viewportWidth: 1000,
    );
    expect(res, isNotNull);
    expect(res!.board.meta.isInfinite, isTrue);
    expect(res.board.documentId, isNot(pagedNote.document.id));
  });

  test('WorkspaceController.synthesizeBookMindmap creates Infinite Study Board in Split View with 1-step Undo', () async {
    final harness = await createHarness();
    addTearDown(() async => harness.dispose());

    final pdfFile = File(
      '${harness.dir.path}/mindmap-book-${DateTime.now().microsecondsSinceEpoch}.pdf',
    );
    writeTestPdf(pdfFile);
    final imported = await harness.repository.importBook(pdfFile.path);
    await harness.workspace.refresh();
    await harness.workspace.openDocument(imported.id);
    final bookCtrl = harness.workspace.activeTab!;

    final res = await harness.workspace.synthesizeBookMindmap(
      bookController: bookCtrl,
      excerpts: const [
        MindmapExcerptInput(
          pageIndex: 0,
          pageLabel: '1',
          text: 'Key theorem on page 1',
        ),
      ],
      populatedChaptersOnly: true,
      viewportWidth: 1000,
    );
    expect(res, isNotNull);
    expect(res!.openedInSplit, isTrue);
    expect(res.board.meta.isInfinite, isTrue);
    expect(res.excerptsAdded, 1);
    expect(harness.workspace.secondaryTab, same(res.board));

    // All synthesized cards & connectors undo cleanly in 1 step!
    final beforeUndoCount = res.board.page!.layers.first.elements.length;
    expect(beforeUndoCount, greaterThanOrEqualTo(4));
    res.board.undo();
    expect(res.board.page!.layers.first.elements.length, 0);
  });

  testWidgets(
    'AnnotationsIndexSheet Synthesize Mindmap dialog fits 360@200% and triggers callback',
    (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() async => harness.dispose());

      final bookCtrl = (await tester.runAsync(() async {
        final pdfFile = File(
          '${harness.dir.path}/sheet-book-${DateTime.now().microsecondsSinceEpoch}.pdf',
        );
        writeTestPdf(pdfFile);
        final imported = await harness.repository.importBook(pdfFile.path);
        await harness.workspace.refresh();
        await harness.workspace.openDocument(imported.id);
        final ctrl = harness.workspace.activeTab!;
        await ctrl.loadReaderInfo();
        ctrl.addTextBox(
          'Margin insight',
          center: const Offset(120, 120),
          infinite: false,
        );
        return ctrl;
      }))!;

      var callbackCalled = false;
      await tester.pumpWidget(
        _localizedApp(
          Scaffold(
            body: AnnotationsIndexSheet(
              controller: bookCtrl,
              embedded: true,
              onSynthesizeMindmap: ({
                required List<MindmapExcerptInput> excerpts,
                required bool populatedChaptersOnly,
              }) async {
                callbackCalled = true;
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final btn = find.byKey(const ValueKey('annotations-synthesize-mindmap'));
      expect(btn, findsOneWidget);
      await tester.tap(btn);
      await tester.pumpAndSettle();

      expect(
        find.byKey(const ValueKey('synthesize-mindmap-dialog')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      await tester.tap(find.byKey(const ValueKey('mindmap-confirm-btn')));
      await tester.pumpAndSettle();
      expect(callbackCalled, isTrue);
    },
  );
}
