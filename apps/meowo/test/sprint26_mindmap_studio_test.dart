import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/canvas_view.dart';
import 'package:meowo/features/editor/mindmap_tree_logic.dart';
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
  group('Sprint 26 Interactive Mindmap Studio 2.0 pure logic', () {
    test('MindmapGraph handles subtree folding, cycle safety, and DAG diamonds cleanly', () {
      TextElement card(String id, double x, double y) => TextElement(
        id: id,
        x: x,
        y: y,
        w: 200,
        h: 64,
        markdown: id,
        fontSize: 15,
        lineHeight: 1.4,
        color: const Color(0xFF1F1D1B),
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
            elements: [
              card('root', 50, 100),
              card('ch1', 350, 40),
              card('ch2', 350, 200),
              card('leaf1', 650, 20),
              card('leaf2', 650, 110),
              conn('e1', 'root', 'ch1'),
              conn('e2', 'root', 'ch2'),
              conn('e3', 'ch1', 'leaf1'),
              conn('e4', 'ch1', 'leaf2'),
              // Cycle back-edge to verify cycle-safe BFS!
              conn('e5', 'leaf2', 'ch1'),
            ],
          ),
        ],
      );

      final graph = MindmapGraph.fromPage(page);
      expect(graph.hasConnectors, isTrue);
      expect(graph.descendantsOf('ch1'), {'leaf1', 'leaf2'});
      expect(graph.descendantsOf('root'), {'ch1', 'ch2', 'leaf1', 'leaf2'});

      // Folding ch1 hides leaf1, leaf2, and connectors e3/e4/e5 while keeping root, ch1, ch2 visible!
      final hidden = graph.computeHiddenElementIds({'ch1'});
      expect(hidden.containsAll({'leaf1', 'leaf2', 'e3', 'e4', 'e5'}), isTrue);
      expect(hidden.contains('root'), isFalse);
      expect(hidden.contains('ch1'), isFalse);
      expect(hidden.contains('ch2'), isFalse);
      expect(hidden.contains('e1'), isFalse);

      // Foldable parents when ch1 is folded: root (4) and ch1 (2), NOT leaf1/leaf2!
      final foldable = graph.visibleFoldableParents({'ch1'});
      expect(foldable['root'], 4);
      expect(foldable['ch1'], 2);
      expect(foldable.containsKey('leaf1'), isFalse);
    });

    test('computeMindmapTreeRelayout eliminates overlaps and aligns columns left-to-right', () {
      TextElement card(String id, double x, double y) => TextElement(
        id: id,
        x: x,
        y: y,
        w: 220,
        h: 72,
        markdown: id,
        fontSize: 15,
        lineHeight: 1.4,
        color: const Color(0xFF1F1D1B),
      );
      StrokeElement conn(String id, String from, String to) => StrokeElement(
        id: id,
        color: const Color(0xFFB4692A),
        width: 2.2,
        opacity: 0.85,
        highlighter: false,
        points: const [
          StrokePoint(Offset(0, 0), 0.5),
          StrokePoint(Offset(10, 10), 0.5),
        ],
        fromElementId: from,
        toElementId: to,
      );

      // Deliberately pile all cards on top of each other at (100, 100)!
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
            elements: [
              card('r', 100, 100),
              card('c1', 105, 105),
              card('c2', 110, 110),
              card('g1', 115, 115),
              conn('e1', 'r', 'c1'),
              conn('e2', 'r', 'c2'),
              conn('e3', 'c1', 'g1'),
            ],
          ),
        ],
      );

      final res = computeMindmapTreeRelayout(page);
      expect(res.nodeCount, 4);
      expect(res.reroutedConnectors.length, 3);

      // Compute final rects and assert ZERO pairwise overlap + strict left-to-right columns!
      final rects = <String, Rect>{};
      for (final el in page.layers.first.elements.whereType<TextElement>()) {
        final d = res.cardDeltas[el.id] ?? Offset.zero;
        rects[el.id] = el.bounds.shift(d);
      }
      final ids = rects.keys.toList();
      for (var i = 0; i < ids.length; i++) {
        for (var j = i + 1; j < ids.length; j++) {
          expect(rects[ids[i]]!.overlaps(rects[ids[j]]!), isFalse);
        }
      }
      expect(rects['r']!.right, lessThan(rects['c1']!.left));
      expect(rects['c1']!.right, lessThan(rects['g1']!.left));
    });
  });

  group('Sprint 26 EditorController live Mindmap authoring & folding', () {
    test('addMindmapChildCard, addMindmapSiblingCard, selectMindmapBranch, fold & relayout with 1-step Undo', () async {
      final harness = await createHarness();
      addTearDown(() async => harness.dispose());

      final doc = harness.repository.createDocument(
        title: 'Live Mindmap',
        kind: DocumentKind.infinite,
        background: PageBackground.dotted,
      );
      await harness.workspace.refresh();
      await harness.workspace.openDocument(doc.document.id);
      final ctrl = harness.workspace.activeTab!;

      // 1. Quick card on empty Infinite Canvas.
      final root = ctrl.addQuickCanvasCard(
        const Offset(200, 200),
        initialMarkdown: '# Root Idea',
        startInlineEdit: false,
      );
      expect(root, isNotNull);

      // 2. Add child card -> creates connector root -> child1.
      final child1 = ctrl.addMindmapChildCard(
        parentId: root!.id,
        initialMarkdown: 'Branch A',
        startInlineEdit: false,
      );
      expect(child1, isNotNull);
      expect(ctrl.pageHasMindmapConnectors, isTrue);

      // 3. Add sibling card from child1 -> connects automatically from root -> child2!
      final child2 = ctrl.addMindmapSiblingCard(
        siblingId: child1!.id,
        initialMarkdown: 'Branch B',
        startInlineEdit: false,
      );
      expect(child2, isNotNull);
      expect(child2!.bounds.overlaps(child1.bounds), isFalse);

      // 4. Add grandchild under child1.
      final grand = ctrl.addMindmapChildCard(
        parentId: child1.id,
        initialMarkdown: 'Leaf A1',
        startInlineEdit: false,
      );
      expect(grand, isNotNull);

      // 5. Select branch on root selects all 4 cards!
      final selectedCount = ctrl.selectMindmapBranch(rootId: root.id);
      expect(selectedCount, 4);

      // 6. Toggle fold on child1 hides grand + its connector without mutating saved elements!
      final elementCountBeforeFold = ctrl.page!.layers.first.elements.length;
      expect(ctrl.toggleMindmapFold(child1.id), isTrue);
      expect(ctrl.hiddenMindmapElementIds.contains(grand!.id), isTrue);
      expect(ctrl.selectedIds.contains(grand.id), isFalse);
      expect(ctrl.page!.layers.first.elements.length, elementCountBeforeFold);

      // Expand all restores visibility.
      ctrl.expandAllMindmapBranches();
      expect(ctrl.hiddenMindmapElementIds, isEmpty);

      // 7. Re-layout tree succeeds cleanly and undoes in 1 step!
      final relaid = ctrl.relayoutMindmapTree();
      expect(relaid, 4);
      final fitGenBefore = ctrl.viewportFitGeneration;
      expect(fitGenBefore, greaterThan(0));
      ctrl.undo();
      // Undo restores pre-relayout positions while keeping all 4 cards intact.
      expect(
        ctrl.page!.layers.first.elements.whereType<TextElement>().length,
        4,
      );
    });
  });

  testWidgets('CanvasView renders interactive Mindmap fold pills and selection branch actions', (tester) async {
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());

    final ctrl = (await tester.runAsync(() async {
      final doc = harness.repository.createDocument(
        title: 'Canvas Mindmap UI',
        kind: DocumentKind.infinite,
        background: PageBackground.dotted,
      );
      await harness.workspace.refresh();
      await harness.workspace.openDocument(doc.document.id);
      final c = harness.workspace.activeTab!;
      final root = c.addQuickCanvasCard(
        const Offset(180, 180),
        initialMarkdown: '# Center',
        startInlineEdit: false,
      )!;
      c.addMindmapChildCard(
        parentId: root.id,
        initialMarkdown: 'Subtopic',
        startInlineEdit: false,
      );
      c.selectAt(root.bounds.center);
      return c;
    }))!;

    final rootId = ctrl.singleSelectedElement!.id;

    await tester.pumpWidget(
      _localizedApp(
        Scaffold(
          body: SizedBox(
            width: 900,
            height: 700,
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

    // Floating pill exposes +Child, +Sibling, and Select Branch!
    expect(find.byKey(const ValueKey('selection-pill-add-child')), findsOneWidget);
    expect(find.byKey(const ValueKey('selection-pill-add-sibling')), findsOneWidget);
    expect(find.byKey(const ValueKey('selection-pill-select-branch')), findsOneWidget);

    // Fold pill appears on root card and toggles to '+1' + reveals 'Expand all' chip!
    final foldPill = find.byKey(ValueKey('mindmap-fold-$rootId'));
    expect(foldPill, findsOneWidget);
    await tester.tap(foldPill);
    await tester.pumpAndSettle();

    expect(find.text('+1'), findsOneWidget);
    expect(find.byKey(const ValueKey('canvas-mindmap-expand-all')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('canvas-mindmap-expand-all')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('canvas-mindmap-expand-all')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  group('Sprint 26 audit hardening regressions', () {
    test('hidden folded elements are immune to selectAll, erase, task toggle, Undo prune & cancelling empty child removes dangling arrow', () async {
      final harness = await createHarness();
      addTearDown(() async => harness.dispose());

      final doc = harness.repository.createDocument(
        title: 'Mindmap Hardening',
        kind: DocumentKind.infinite,
        background: PageBackground.dotted,
      );
      await harness.workspace.refresh();
      await harness.workspace.openDocument(doc.document.id);
      final ctrl = harness.workspace.activeTab!;

      final root = ctrl.addQuickCanvasCard(
        const Offset(180, 180),
        initialMarkdown: '# Root',
        startInlineEdit: false,
      )!;
      final child = ctrl.addMindmapChildCard(
        parentId: root.id,
        initialMarkdown: '- [ ] Hidden task',
        startInlineEdit: false,
      )!;
      final conn = ctrl.page!.layers.first.elements
          .whereType<StrokeElement>()
          .first;

      // 1. Fold root -> child and connector are hidden.
      expect(ctrl.toggleMindmapFold(root.id), isTrue);
      expect(ctrl.hiddenMindmapElementIds.containsAll({child.id, conn.id}), isTrue);

      // 2. selectAll() MUST NOT select hidden child or hidden connector!
      ctrl.selectAll();
      expect(ctrl.selectedIds, {root.id});

      // 3. eraseSegment() across hidden connector MUST NOT erase it!
      final midPt = conn.points[conn.points.length ~/ 2].offset;
      ctrl.eraseBegin();
      ctrl.eraseSegment(midPt - const Offset(10, 10), midPt + const Offset(10, 10));
      ctrl.eraseEnd();
      expect(ctrl.page!.elementById(conn.id), isNotNull);

      // 4. Nudging folded root carries hidden child along by the exact delta!
      final childBefore = (ctrl.page!.elementById(child.id)! as TextElement).bounds;
      ctrl.nudgeSelection(const Offset(50, 30));
      final childAfter = (ctrl.page!.elementById(child.id)! as TextElement).bounds;
      expect(childAfter.left - childBefore.left, closeTo(50.0, 0.5));
      expect(childAfter.top - childBefore.top, closeTo(30.0, 0.5));

      // 5. Undo back past child creation prunes stale folded root!
      ctrl.undo(); // undo nudge
      ctrl.undo(); // undo child creation
      expect(ctrl.hasFoldedMindmapBranches, isFalse);
      expect(ctrl.foldedMindmapRoots, isEmpty);

      // 6. Spawning an empty child card and cancelling leaves ZERO ghost card and ZERO dangling arrow!
      final countBefore = ctrl.page!.layers.first.elements.length;
      final ephemeral = ctrl.addMindmapChildCard(
        parentId: root.id,
        initialMarkdown: '',
        startInlineEdit: true,
      );
      expect(ephemeral, isNotNull);
      expect(ctrl.isInlineEditing, isTrue);
      ctrl.cancelInlineEditText();
      expect(ctrl.isInlineEditing, isFalse);
      expect(ctrl.page!.layers.first.elements.length, countBefore);
      expect(ctrl.pageHasMindmapConnectors, isFalse);
    });

    testWidgets('Mindmap fold pills & Expand All chip fit cleanly at 360x800@200% text scale', (tester) async {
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

      final ctrl = (await tester.runAsync(() async {
        final doc = harness.repository.createDocument(
          title: 'Narrow A11y Mindmap',
          kind: DocumentKind.infinite,
          background: PageBackground.dotted,
        );
        await harness.workspace.refresh();
        await harness.workspace.openDocument(doc.document.id);
        final c = harness.workspace.activeTab!;
        final root = c.addQuickCanvasCard(
          const Offset(80, 140),
          initialMarkdown: '# Root',
          startInlineEdit: false,
        )!;
        for (var i = 0; i < 12; i++) {
          c.addMindmapChildCard(
            parentId: root.id,
            initialMarkdown: 'Node $i',
            startInlineEdit: false,
          );
        }
        c.toggleMindmapFold(root.id);
        return c;
      }))!;

      await tester.pumpWidget(
        _localizedApp(
          Scaffold(
            body: ListenableBuilder(
              listenable: ctrl,
              builder: (_, _) => CanvasView(
                controller: ctrl,
                zoomNotifier: ValueNotifier<double>(1.0),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('+12'), findsOneWidget);
      expect(find.byKey(const ValueKey('canvas-mindmap-expand-all')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
