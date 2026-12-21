import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/wiki_link_helper.dart';
import 'package:meowo/features/study/knowledge_graph_screen.dart';
import 'package:meowo/l10n/generated/app_localizations.dart';

import 'test_helpers.dart';

Widget _wrapApp(Widget child) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: child,
  );
}

void main() {
  group('Sprint 14 Knowledge Graph & [[Wiki-Link]] Autocomplete', () {
    test('detectActiveWikiLinkQuery ignores code blocks and completes [[Title]] cleanly', () {
      // Active unclosed [[query.
      final q = detectActiveWikiLinkQuery('Compare with [[Lin', 18);
      expect(q, isNotNull);
      expect(q!.start, 13);
      expect(q.query, 'Lin');

      final completed = applyWikiLinkCompletion(
        const TextEditingValue(
          text: 'Compare with [[Lin',
          selection: TextSelection.collapsed(offset: 18),
        ),
        q,
        'Linear Algebra',
      );
      expect(completed.text, 'Compare with [[Linear Algebra]] ');
      expect(completed.selection.baseOffset, completed.text.length);

      // Already closed [[Link]] or alias [[Target|alias returns null.
      expect(detectActiveWikiLinkQuery('See [[Done]] here', 17), isNull);
      expect(detectActiveWikiLinkQuery('See [[Target|al', 15), isNull);

      // Inside inline code or fenced code block returns null.
      expect(detectActiveWikiLinkQuery('Use `[[Code` here', 11), isNull);
      expect(detectActiveWikiLinkQuery('```\n[[InFence\n', 13), isNull);
    });

    test('KnowledgeGraphPhysics settles cleanly with finite node positions', () {
      const model = KnowledgeGraphModel(
        nodes: [
          KnowledgeGraphNode(
            id: 'doc:1',
            entityId: '1',
            kind: KnowledgeGraphNodeKind.book,
            label: 'Linear Algebra',
            weight: 10,
            degree: 2,
          ),
          KnowledgeGraphNode(
            id: 'memo:1',
            entityId: 'm1',
            kind: KnowledgeGraphNodeKind.memo,
            label: 'Eigenvalue note',
            weight: 1,
            degree: 2,
          ),
          KnowledgeGraphNode(
            id: 'tag:math',
            entityId: 'math',
            kind: KnowledgeGraphNodeKind.tag,
            label: '#math',
            weight: 1,
            degree: 1,
          ),
        ],
        edges: [
          KnowledgeGraphEdge(
            source: 'memo:1',
            target: 'doc:1',
            kind: KnowledgeGraphEdgeKind.wikilink,
          ),
          KnowledgeGraphEdge(
            source: 'memo:1',
            target: 'tag:math',
            kind: KnowledgeGraphEdgeKind.tag,
          ),
        ],
        truncated: false,
      );
      final physics = KnowledgeGraphPhysics(model);
      for (var i = 0; i < 200; i++) {
        physics.step();
        if (physics.settled) break;
      }
      expect(physics.settled, isTrue);
      for (final p in physics.positions) {
        expect(p.dx.isFinite && p.dy.isFinite, isTrue);
      }
      expect(physics.contentBounds().width, greaterThan(0));
    });

    testWidgets('WikiLinkSuggestionBar suggests matching notes and inserts on tap', (tester) async {
      final ctrl = TextEditingController(text: 'Ref [[Cal');
      ctrl.selection = const TextSelection.collapsed(offset: 9);
      addTearDown(ctrl.dispose);

      final docs = [
        DocumentSummary(
          id: 'd1',
          title: 'Calculus II',
          kind: DocumentKind.paged,
          createdAt: 0,
          updatedAt: 0,
          pageCount: 1,
          favorite: false,
          folderId: null,
          deletedAt: null,
          author: '',
          bookFormat: null,
          lastOpened: null,
        ),
        DocumentSummary(
          id: 'd2',
          title: 'History Notes',
          kind: DocumentKind.paged,
          createdAt: 0,
          updatedAt: 0,
          pageCount: 1,
          favorite: false,
          folderId: null,
          deletedAt: null,
          author: '',
          bookFormat: null,
          lastOpened: null,
        ),
      ];

      await tester.pumpWidget(
        _wrapApp(
          Scaffold(
            body: WikiLinkSuggestionBar(controller: ctrl, documents: docs),
          ),
        ),
      );
      expect(find.byKey(const ValueKey('wikilink-suggestion-bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('wikilink-opt-d1')), findsOneWidget);
      expect(find.byKey(const ValueKey('wikilink-opt-d2')), findsNothing);

      await tester.tap(find.byKey(const ValueKey('wikilink-opt-d1')));
      await tester.pump();
      expect(ctrl.text, 'Ref [[Calculus II]] ');
    });

    testWidgets('KnowledgeGraphScreen renders native graph and filters nodes cleanly', (tester) async {
      final harness = await tester.runAsync(createHarness);
      addTearDown(() async {
        await tester.runAsync(harness!.dispose);
      });
      await tester.runAsync(() async {
        await harness!.workspace.createDocument(
          title: 'Quantum Mechanics',
          kind: DocumentKind.paged,
        );
        final docId = harness.workspace.activeTab!.documentId;
        harness.workspace.repository.createMemo(
          basicMarkdown: 'See [[Quantum Mechanics]] #physics',
          sourceRef: SourceRef(
            documentId: docId,
            documentTitle: 'Quantum Mechanics',
          ),
        );
        await harness.workspace.showLibrary();
      });

      await tester.pumpWidget(
        _wrapApp(KnowledgeGraphScreen(workspace: harness!.workspace)),
      );
      for (var i = 0; i < 25; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        if (find.byKey(const ValueKey('knowledge-graph-canvas'))
            .evaluate()
            .isNotEmpty) {
          break;
        }
      }
      expect(find.byKey(const ValueKey('knowledge-graph-canvas')), findsOneWidget);

      // Filter to #Tags chip and back to All cleanly.
      await tester.tap(find.byKey(const ValueKey('graph-filter-tag')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('graph-filter-all')));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });
}
