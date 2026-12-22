import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/editor_controller.dart';
import 'package:meowo/features/editor/editor_screen.dart';
import 'package:meowo/features/editor/mindmap_presentation.dart';
import 'package:meowo/features/editor/mindmap_presentation_overlay.dart';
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

PageModel _sampleMindmapPage() {
  TextElement card(String id, double x, double y, String md) => TextElement(
    id: id,
    x: x,
    y: y,
    w: 240,
    h: 72,
    markdown: md,
    fontSize: 15,
    lineHeight: 1.4,
    color: const Color(0xFF1F1D1B),
    cardTint: CardTint.amber,
  );
  StrokeElement conn(String id, String from, String to) => StrokeElement(
    id: id,
    color: const Color(0xFFB4692A),
    width: 2.2,
    opacity: 0.85,
    highlighter: false,
    points: const [
      StrokePoint(Offset(0, 0), 0.5),
      StrokePoint(Offset(100, 0), 0.5),
    ],
    fromElementId: from,
    toElementId: to,
  );

  return PageModel(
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
        elements: [
          card('root', 50, 150, '# Thermodynamics\n\n[[Physics#p1]]'),
          card('law1', 380, 60, '## First Law\n\nEnergy is **conserved** in isolated systems.'),
          card('law2', 380, 220, '## Second Law\n\nTotal **entropy** never decreases.'),
          card('detail', 710, 60, 'Internal energy delta U = Q - W.'),
          conn('e1', 'root', 'law1'),
          conn('e2', 'root', 'law2'),
          conn('e3', 'law1', 'detail'),
          // Cycle edge to verify cycle-safe DFS!
          conn('e4', 'detail', 'root'),
        ],
      ),
    ],
  );
}

void main() {
  group('Sprint 29 Mindmap Active-Recall Presentation & FSRS-5 Quiz', () {
    test('buildMindmapTour creates cycle-safe DFS walkthrough with exact breadcrumbs', () {
      final page = _sampleMindmapPage();
      final steps = buildMindmapTour(page);
      expect(steps.map((s) => s.nodeId).toList(), [
        'root',
        'law1',
        'detail',
        'law2',
      ]);
      expect(steps[0].breadcrumb, ['Thermodynamics']);
      expect(steps[1].breadcrumb, ['Thermodynamics', 'First Law']);
      expect(steps[2].breadcrumb, [
        'Thermodynamics',
        'First Law',
        'Internal energy delta U = Q - W.',
      ]);
      expect(steps[0].childIds, ['law1', 'law2']);
      expect(steps[1].childIds, ['detail']);
    });

    test('MindmapPresentationController Feynman veil reveals children before advancing', () {
      final page = _sampleMindmapPage();
      final ctrl = MindmapPresentationController(
        steps: buildMindmapTour(page),
        recallVeilEnabled: true,
      );
      addTearDown(ctrl.dispose);

      expect(ctrl.currentIndex, 0);
      expect(ctrl.veiledChildIds, {'law1', 'law2'});
      expect(ctrl.hasUnrevealedChildren, isTrue);

      // Tapping a single child veil reveals just that child.
      ctrl.revealChild('law1');
      expect(ctrl.veiledChildIds, {'law2'});

      // revealOrAdvance reveals remaining child FIRST without advancing step!
      expect(ctrl.revealOrAdvance(), isFalse);
      expect(ctrl.currentIndex, 0);
      expect(ctrl.veiledChildIds, isEmpty);

      // Next revealOrAdvance moves to step 1 (law1) whose child 'detail' is veiled!
      expect(ctrl.revealOrAdvance(), isTrue);
      expect(ctrl.currentIndex, 1);
      expect(ctrl.veiledChildIds, {'detail'});

      // Disabling recall veil clears veils cleanly.
      ctrl.toggleRecallVeil();
      expect(ctrl.recallVeilEnabled, isFalse);
      expect(ctrl.veiledChildIds, isEmpty);
    });

    test('synthesizeMindmapQuizDrafts generates structural recall + bold Cloze cards and deduplicates idempotently', () {
      final page = _sampleMindmapPage();
      final drafts = synthesizeMindmapQuizDrafts(
        page,
        documentId: 'board-1',
        documentTitle: 'Thermodynamics Board',
      );
      // 2 structural recall cards (root -> law1/law2, law1 -> detail) + 2 Cloze cards (**conserved**, **entropy**)!
      expect(drafts.length, 4);
      expect(drafts.where((d) => d.isCloze).length, 2);
      expect(
        drafts.any((d) => d.frontMarkdown.contains('{{c1::conserved}}')),
        isTrue,
      );
      expect(
        drafts.any((d) => d.frontMarkdown.contains('{{c1::entropy}}')),
        isTrue,
      );

      // Re-synthesizing with existingFronts yields 0 duplicates!
      final deduped = synthesizeMindmapQuizDrafts(
        page,
        documentId: 'board-1',
        documentTitle: 'Thermodynamics Board',
        existingFronts: drafts.map((d) => d.frontMarkdown),
      );
      expect(deduped, isEmpty);
    });

    testWidgets('MindmapSpotlightVeilLayer & MindmapPresentationHud fit 360x800@200% and interactively reveal veils', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      final page = _sampleMindmapPage();
      final pres = MindmapPresentationController(
        steps: buildMindmapTour(page),
        recallVeilEnabled: true,
      );
      addTearDown(pres.dispose);

      var quizTapped = false;
      var exited = false;

      await tester.pumpWidget(
        _localizedApp(
          Scaffold(
            body: ListenableBuilder(
              listenable: pres,
              builder: (_, _) => Stack(
                children: [
                  Positioned.fill(
                    child: MindmapSpotlightVeilLayer(
                      page: page,
                      presentation: pres,
                      canvasOffset: const Offset(10, 120),
                      scale: 0.45,
                      viewport: const Size(360, 800),
                      darkSurface: false,
                    ),
                  ),
                  Positioned.fill(
                    child: MindmapPresentationHud(
                      presentation: pres,
                      readOnly: false,
                      onPrev: pres.previous,
                      onRevealOrNext: pres.revealOrAdvance,
                      onToggleVeil: pres.toggleRecallVeil,
                      onGenerateQuiz: () => quizTapped = true,
                      onExit: () => exited = true,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('mindmap-presentation-top')), findsOneWidget);
      expect(find.byKey(const ValueKey('mindmap-presentation-hud')), findsOneWidget);
      expect(find.byKey(const ValueKey('mindmap-veil-law1')), findsOneWidget);
      expect(find.text('1 / 4'), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Tap veil -> reveals law1 in place!
      await tester.tap(find.byKey(const ValueKey('mindmap-veil-law1')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mindmap-veil-law1')), findsNothing);

      // Tap Reveal button -> reveals law2, then Next advances to 2 / 4!
      await tester.tap(find.byKey(const ValueKey('mindmap-presentation-next')));
      await tester.pumpAndSettle();
      expect(find.text('1 / 4'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('mindmap-presentation-next')));
      await tester.pumpAndSettle();
      expect(find.text('2 / 4'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('mindmap-presentation-quiz')));
      expect(quizTapped, isTrue);

      await tester.tap(find.byKey(const ValueKey('mindmap-presentation-exit')));
      expect(exited, isTrue);
      expect(tester.takeException(), isNull);
    });

    test('Cloze synthesis skips code/LaTeX/wiki-links, uses c1 for all blanks, respects hiddenIds & leaf startRootId', () {
      TextElement card(String id, double x, double y, String md) => TextElement(
        id: id,
        x: x,
        y: y,
        w: 260,
        h: 90,
        markdown: md,
        fontSize: 15,
        lineHeight: 1.4,
        color: const Color(0xFF1F1D1B),
      );
      StrokeElement conn(String id, String from, String to) => StrokeElement(
        id: id,
        color: const Color(0xFFB4692A),
        width: 2.0,
        opacity: 0.85,
        highlighter: false,
        points: const [
          StrokePoint(Offset(0, 0), 0.5),
          StrokePoint(Offset(100, 0), 0.5),
        ],
        fromElementId: from,
        toElementId: to,
      );
      final page = PageModel(
        id: 'p-code',
        index: 2,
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
            elements: [
              card('root', 40, 120, '# Computation'),
              card(
                'leaf',
                360,
                120,
                'Uses **recursion** and **memoization**.\n\n```python\nx = a ** b + c ** d\n```\nInline `p ** q + r ** s` and \$x^{**} + y^{**}\$.',
              ),
              card('hiddenLeaf', 360, 280, 'Hidden **secret** branch.'),
              card('isolated', 720, 400, 'Random sticky note'),
              conn('c1', 'root', 'leaf'),
              conn('c2', 'root', 'hiddenLeaf'),
            ],
          ),
        ],
      );

      // Selecting an isolated or leaf card falls back to the full tour!
      final fullFromIsolated = buildMindmapTour(page, startRootId: 'isolated');
      expect(fullFromIsolated.map((s) => s.nodeId).toList(), [
        'root',
        'leaf',
        'hiddenLeaf',
      ]);
      final fullFromLeaf = buildMindmapTour(page, startRootId: 'leaf');
      expect(fullFromLeaf.length, 3);

      // Cloze synthesis protects code & LaTeX, uses c1 for all blanks,
      // respects hiddenIds, and records real pageIndex (2)!
      final drafts = synthesizeMindmapQuizDrafts(
        page,
        documentId: 'doc-c',
        documentTitle: 'Comp',
        hiddenIds: const {'hiddenLeaf'},
      );
      final cloze = drafts.where((d) => d.isCloze).toList();
      expect(cloze.length, 1);
      expect(cloze.first.sourceRef.pageIndex, 2);
      expect(cloze.first.frontMarkdown, contains('{{c1::recursion}}'));
      expect(cloze.first.frontMarkdown, contains('{{c1::memoization}}'));
      expect(cloze.first.frontMarkdown, isNot(contains('{{c2::')));
      expect(cloze.first.frontMarkdown, contains('a ** b + c ** d'));
      expect(cloze.first.frontMarkdown, contains(r'$x^{**} + y^{**}$'));
      expect(drafts.any((d) => d.frontMarkdown.contains('secret')), isFalse);
    });

    testWidgets('EditorScreen presentation isolates canvas pointer input, hides narrow chrome, and exits cleanly on first Escape/Back', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() async => tester.runAsync(harness.dispose));

      final setup = (await tester.runAsync(() async {
        final doc = harness.repository.createDocument(
          title: 'Live Board',
          kind: DocumentKind.infinite,
          background: PageBackground.dotted,
        );
        await harness.workspace.refresh();
        await harness.workspace.openDocument(doc.document.id);
        final c = harness.workspace.activeTab!;
        final root = c.addQuickCanvasCard(
          const Offset(100, 160),
          initialMarkdown: '# Root Concept',
          startInlineEdit: false,
        )!;
        final child = c.addMindmapChildCard(
          parentId: root.id,
          initialMarkdown: 'Key **insight** here',
          startInlineEdit: false,
        )!;
        c.setTool(EditorTool.pen);
        await c.flush();
        return (ctrl: c, child: child);
      }))!;
      final ctrl = setup.ctrl;
      final child = setup.child;
      expect(ctrl.pageHasMindmapConnectors, isTrue);
      final initialElementCount = ctrl.page!.layers.first.elements.length;

      final editorKey = GlobalKey<EditorScreenState>();
      await tester.pumpWidget(
        _localizedApp(
          Scaffold(
            body: EditorScreen(
              key: editorKey,
              workspace: harness.workspace,
              controller: ctrl,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Tap Present button on narrow bottom bar!
      final presentBtn = find.byKey(const ValueKey('infinite-present-mindmap'));
      expect(presentBtn, findsOneWidget);
      await tester.tap(presentBtn);
      await tester.pumpAndSettle();

      // Presentation HUD is visible; editor-focus-exit is NOT shown!
      expect(find.byKey(const ValueKey('mindmap-presentation-hud')), findsOneWidget);
      expect(find.byKey(const ValueKey('editor-focus-exit')), findsNothing);
      expect(find.byKey(ValueKey('mindmap-veil-${child.id}')), findsOneWidget);

      // Dragging across canvas while Pen tool is active MUST pan, NOT draw ink!
      final canvasFinder = find.byKey(const ValueKey('meowo-canvas'));
      await tester.drag(canvasFinder, const Offset(-60, -40));
      await tester.pumpAndSettle();
      expect(ctrl.page!.layers.first.elements.length, initialElementCount);

      // Escape exits presentation on the FIRST press!
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mindmap-presentation-hud')), findsNothing);

      // Re-enter presentation and verify Android handleBack() exits on FIRST call!
      await tester.tap(presentBtn);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mindmap-presentation-hud')), findsOneWidget);
      expect(editorKey.currentState!.handleBack(), isTrue);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('mindmap-presentation-hud')), findsNothing);

      await tester.runAsync(() => ctrl.flush());
    });
  });
}
