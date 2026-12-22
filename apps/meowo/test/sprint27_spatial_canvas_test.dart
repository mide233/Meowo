import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/book_mindmap_synthesizer.dart';
import 'package:meowo/features/editor/canvas_view.dart';
import 'package:meowo/features/editor/document_text_search.dart';
import 'package:meowo/features/editor/spatial_minimap.dart';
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

void main() {
  group('Sprint 27 Semantic Styled Cards (CardTint)', () {
    test('CardTint round-trips cleanly through TextElement JSON and omits cardTint when none', () {
      const plain = TextElement(
        id: 't1',
        x: 10,
        y: 20,
        w: 200,
        h: 80,
        markdown: 'Plain',
      );
      expect(plain.toJson().containsKey('cardTint'), isFalse);
      expect(TextElement.fromJson(plain.toJson()).cardTint, CardTint.none);

      const tinted = TextElement(
        id: 't2',
        x: 10,
        y: 20,
        w: 200,
        h: 80,
        markdown: 'Amber card',
        cardTint: CardTint.amber,
      );
      expect(tinted.toJson()['cardTint'], 'amber');
      expect(TextElement.fromJson(tinted.toJson()).cardTint, CardTint.amber);

      // Unknown tint degrades safely to CardTint.none.
      expect(CardTint.parse('unknown_future_tint'), CardTint.none);
    });

    test('EditorController.setSelectedCardTint updates cards in 1 undoable step and persists across save/reload', () async {
      final harness = await createHarness();
      addTearDown(() async => harness.dispose());

      final doc = harness.repository.createDocument(
        title: 'Styled Board',
        kind: DocumentKind.infinite,
        background: PageBackground.dotted,
      );
      await harness.workspace.refresh();
      await harness.workspace.openDocument(doc.document.id);
      final ctrl = harness.workspace.activeTab!;

      final card = ctrl.addQuickCanvasCard(
        const Offset(180, 180),
        initialMarkdown: 'Theorem 1',
        startInlineEdit: false,
      )!;
      expect(card.cardTint, CardTint.none);

      expect(ctrl.setSelectedCardTint(CardTint.sage), 1);
      final updated = ctrl.page!.elementById(card.id)! as TextElement;
      expect(updated.cardTint, CardTint.sage);

      // Persists across SQLite save & reload!
      expect(await ctrl.flush(), isTrue);
      final reloaded = harness.repository.getPage(ctrl.documentId, pageIndex: 0);
      expect((reloaded.elementById(card.id)! as TextElement).cardTint, CardTint.sage);

      // Undo reverts back to none cleanly!
      ctrl.undo();
      expect((ctrl.page!.elementById(card.id)! as TextElement).cardTint, CardTint.none);
    });

    test('BookMindmapSynthesizer auto-tints root, chapters, and highlight-colored excerpts', () {
      final emptyPage = PageModel(
        id: 'b1',
        index: 0,
        width: 1200,
        height: 900,
        background: PageBackground.dotted,
        isNotePage: true,
        sourceIndex: null,
        sourceAssetId: '',
        body: null,
        layers: [
          PageLayer(
            id: 'l1',
            index: 0,
            name: 'Notes',
            visible: true,
            locked: false,
            opacity: 1,
            elements: const [],
          ),
        ],
      );
      final plan = synthesizeBookMindmapPlan(
        boardPage: emptyPage,
        bookTitle: 'Optics',
        outline: [
          BookOutlineNode(
            title: 'Chapter 1',
            pageIndex: 0,
            children: [BookOutlineNode(title: '1.1 Refraction', pageIndex: 1)],
          ),
        ],
        sourceToDocIndex: const {0: 0, 1: 1},
        excerpts: const [
          MindmapExcerptInput(
            pageIndex: 1,
            pageLabel: '2',
            text: 'Snell law governs refraction.',
            accentColor: Color(0xFF4CAF50), // Green -> sage!
          ),
        ],
      );
      expect(plan.newCards.first.cardTint, CardTint.amber); // Root
      expect(plan.newCards.any((c) => c.cardTint == CardTint.sage), isTrue);
    });
  });

  group('Sprint 27 Universal In-Document Search & Spatial Minimap', () {
    test('searchDocumentText finds multi-page notes & folded Mindmap cards, and expandAncestorsOf reveals hidden hit', () async {
      final harness = await createHarness();
      addTearDown(() async => harness.dispose());

      final doc = harness.repository.createDocument(
        title: 'Searchable Mindmap',
        kind: DocumentKind.infinite,
        background: PageBackground.dotted,
      );
      await harness.workspace.refresh();
      await harness.workspace.openDocument(doc.document.id);
      final ctrl = harness.workspace.activeTab!;

      final root = ctrl.addQuickCanvasCard(
        const Offset(100, 100),
        initialMarkdown: '# Quantum Mechanics',
        startInlineEdit: false,
      )!;
      final child = ctrl.addMindmapChildCard(
        parentId: root.id,
        initialMarkdown: 'Eigenvalues of Hermitian operators are real.',
        startInlineEdit: false,
      )!;
      ctrl.toggleMindmapFold(root.id);
      expect(ctrl.hiddenMindmapElementIds.contains(child.id), isTrue);

      final hits = ctrl.searchDocumentText('hermitian');
      expect(hits.length, 1);
      expect(hits.single.elementId, child.id);
      expect(hits.single.inFoldedBranch, isTrue);

      // Jumping expands the folded ancestor automatically!
      expect(ctrl.expandAncestorsOf(child.id), isTrue);
      expect(ctrl.hiddenMindmapElementIds, isEmpty);
    });

    testWidgets('NoteSearchBar & SpatialMinimap fit cleanly at 360x800@200% and trigger callbacks', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      final searchCtrl = TextEditingController(text: 'Euler');
      final searchFocus = FocusNode();
      addTearDown(() {
        searchCtrl.dispose();
        searchFocus.dispose();
      });
      var nextCount = 0;
      Offset? jumped;

      final page = PageModel(
        id: 'p1',
        index: 0,
        width: 1200,
        height: 900,
        background: PageBackground.dotted,
        isNotePage: true,
        sourceIndex: null,
        sourceAssetId: '',
        body: null,
        layers: [
          PageLayer(
            id: 'l1',
            index: 0,
            name: 'Notes',
            visible: true,
            locked: false,
            opacity: 1,
            elements: const [
              TextElement(
                id: 'c1',
                x: 50,
                y: 50,
                w: 220,
                h: 80,
                markdown: 'Euler identity',
                cardTint: CardTint.sky,
              ),
            ],
          ),
        ],
      );

      await tester.pumpWidget(
        _localizedApp(
          Scaffold(
            body: Stack(
              children: [
                Positioned(
                  top: 12,
                  left: 12,
                  right: 12,
                  child: NoteSearchBar(
                    controller: searchCtrl,
                    focusNode: searchFocus,
                    hitCount: 3,
                    activeIndex: 0,
                    searching: false,
                    onQueryChanged: (_) {},
                    onPrev: () {},
                    onNext: () => nextCount++,
                    onClose: () {},
                  ),
                ),
                Positioned(
                  right: 12,
                  bottom: 12,
                  child: SpatialMinimap(
                    page: page,
                    hiddenIds: const {},
                    visibleWorldRect: const Rect.fromLTWH(0, 0, 400, 300),
                    darkSurface: false,
                    onJumpToWorldPoint: (pt) => jumped = pt,
                    onClose: () {},
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('note-search-bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('spatial-minimap')), findsOneWidget);
      expect(find.text('1/3'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('note-search-next')));
      expect(nextCount, 1);

      await tester.tap(find.byKey(const ValueKey('spatial-minimap')));
      expect(jumped, isNotNull);
      expect(tester.takeException(), isNull);
    });

    testWidgets('CanvasView selection floating pill exposes 1-tap Card Tint palette and toggles SpatialMinimap', (tester) async {
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() async => harness.dispose());

      final ctrl = (await tester.runAsync(() async {
        final doc = harness.repository.createDocument(
          title: 'Card Tint UI',
          kind: DocumentKind.infinite,
          background: PageBackground.dotted,
        );
        await harness.workspace.refresh();
        await harness.workspace.openDocument(doc.document.id);
        final c = harness.workspace.activeTab!;
        c.addQuickCanvasCard(
          const Offset(240, 220),
          initialMarkdown: 'Styled card',
          startInlineEdit: false,
        );
        return c;
      }))!;

      final canvasKey = GlobalKey<CanvasViewState>();
      await tester.pumpWidget(
        _localizedApp(
          Scaffold(
            body: SizedBox(
              width: 900,
              height: 700,
              child: ListenableBuilder(
                listenable: ctrl,
                builder: (_, _) => CanvasView(
                  key: canvasKey,
                  controller: ctrl,
                  zoomNotifier: ValueNotifier<double>(1.0),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('selection-pill-card-tint')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('selection-card-tint-bar')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('card-tint-rose')));
      await tester.pumpAndSettle();
      expect(ctrl.selectedTextElements.single.cardTint, CardTint.rose);

      // Toggle Spatial Minimap on and verify it mounts cleanly!
      canvasKey.currentState!.toggleMinimap();
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('spatial-minimap')), findsOneWidget);
      await tester.runAsync(() => ctrl.flush());
      expect(tester.takeException(), isNull);
    });

    test('cardTextContentRect synchronizes tinted card Wiki-Link & checkbox hit-testing', () async {
      final harness = await createHarness();
      addTearDown(() async => harness.dispose());

      final doc = harness.repository.createDocument(
        title: 'Tinted HitTest',
        kind: DocumentKind.infinite,
        background: PageBackground.dotted,
      );
      await harness.workspace.refresh();
      await harness.workspace.openDocument(doc.document.id);
      final ctrl = harness.workspace.activeTab!;

      final created = ctrl.addQuickCanvasCard(
        const Offset(240, 200),
        initialMarkdown: '- [ ] Read [[Color and Light#p12]]',
        startInlineEdit: false,
      )!;
      expect(created.cardTint, CardTint.none);
      expect(ctrl.setSelectedCardTint(CardTint.paper), 1);
      final card = ctrl.page!.elementById(created.id)! as TextElement;
      expect(card.cardTint, CardTint.paper);
      final content = cardTextContentRect(card.bounds, card.cardTint);
      expect(content.left, closeTo(card.bounds.left + 10.0, 0.01));
      expect(content.top, closeTo(card.bounds.top + 8.0, 0.01));

      // Tapping the padded checkbox position toggles it accurately!
      final toggled = ctrl.tryToggleTaskCheckboxAt(
        Offset(content.left + 8.0, content.top + 10.0),
      );
      expect(toggled, isTrue);
      expect(
        (ctrl.page!.elementById(card.id)! as TextElement).markdown,
        contains('- [x]'),
      );
    });
  });
}
