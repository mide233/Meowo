import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/backlinks_sheet.dart';
import 'package:meowo/features/study/knowledge_graph_screen.dart';
import 'package:meowo/l10n/generated/app_localizations.dart';
import 'package:meowo/ui/rich_markdown_view.dart';

import 'test_helpers.dart';

Widget _wrapApp(Widget child) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  group('Sprint 15 Bidirectional [[Wiki-Links]] & 1-Hop Local Ego-Graph', () {
    test('replaceWikiLinksForDisplay converts links outside code and preserves code spans', () {
      const md = r'''
See [[Linear Algebra]], [[Calculus (2026)]], [[my_note_v2]], and [[Eigenvalues|eigen]]!
Inline `[[NotALink]]` and $f([[x]])$ stay raw; escaped \` still allows [[AfterEscaped]].
```dart
final x = "[[AlsoNotALink]]";
```
''';
      final out = replaceWikiLinksForDisplay(md);
      expect(out, contains('[↗ Linear Algebra](meowo-wiki://Linear%20Algebra)'));
      expect(out, contains('[↗ Calculus (2026)](meowo-wiki://Calculus%20%282026%29)'));
      expect(out, contains(r'[↗ my\_note\_v2](meowo-wiki://my_note_v2)'));
      expect(out, contains('[↗ eigen](meowo-wiki://Eigenvalues)'));
      expect(out, contains('[↗ AfterEscaped](meowo-wiki://AfterEscaped)'));
      expect(out, contains('`[[NotALink]]`'));
      expect(out, contains(r'$f([[x]])$'));
      expect(out, contains('"[[AlsoNotALink]]"'));
    });

    testWidgets('MeowoRichMarkdownView supports clickable [[Wiki-Link]] inside interactive task lines', (tester) async {
      String? tapped;
      await tester.pumpWidget(
        _wrapApp(
          MeowoRichMarkdownView(
            data: '- [ ] Review [[Calculus (2026)]]',
            onMarkdownChanged: (_) {},
            onWikiLinkTap: (target) => tapped = target,
          ),
        ),
      );
      expect(find.textContaining('↗ Calculus (2026)'), findsOneWidget);
      await tester.tap(find.textContaining('↗ Calculus (2026)'));
      await tester.pump();
      expect(tapped, 'Calculus (2026)');
    });

    testWidgets('MeowoRichMarkdownView renders clickable [[Wiki-Link]] and fires decoded target', (tester) async {
      String? tapped;
      await tester.pumpWidget(
        _wrapApp(
          MeowoRichMarkdownView(
            data: 'Jump to [[Quantum Mechanics|QM]] now.',
            onWikiLinkTap: (target) => tapped = target,
          ),
        ),
      );
      expect(find.textContaining('↗ QM'), findsOneWidget);
      await tester.tap(find.textContaining('↗ QM'));
      await tester.pump();
      expect(tapped, 'Quantum Mechanics');
    });

    testWidgets('BacklinksInspectorTab renders inbound [[Wiki-Link]] memo & local graph button', (tester) async {
      final harness = await tester.runAsync(createHarness);
      addTearDown(() async {
        await tester.runAsync(harness!.dispose);
      });
      await tester.runAsync(() async {
        await harness!.workspace.createDocument(
          title: 'Topology',
          kind: DocumentKind.paged,
        );
        // Create a memo mentioning [[Topology]] WITHOUT sourceRef!
        harness.workspace.repository.createMemo(
          basicMarkdown: 'Compactness theorem in [[Topology]]',
        );
      });

      var openedGraph = false;
      final ctrl = harness!.workspace.activeTab!;
      await tester.pumpWidget(
        _wrapApp(
          BacklinksInspectorTab(
            controller: ctrl,
            onOpenLocalGraph: () => openedGraph = true,
          ),
        ),
      );
      for (var i = 0; i < 25; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        if (find.textContaining('Compactness theorem').evaluate().isNotEmpty) {
          break;
        }
      }
      expect(find.textContaining('Compactness theorem'), findsOneWidget);
      expect(find.byKey(const ValueKey('backlinks-local-graph-btn')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('backlinks-local-graph-btn')));
      expect(openedGraph, isTrue);
    });

    testWidgets('KnowledgeGraphScreen supports initialLocalOnly 1-hop ego-graph toggle', (tester) async {
      final harness = await tester.runAsync(createHarness);
      addTearDown(() async {
        await tester.runAsync(harness!.dispose);
      });
      late String docId;
      await tester.runAsync(() async {
        await harness!.workspace.createDocument(
          title: 'Anchor Note',
          kind: DocumentKind.paged,
        );
        docId = harness.workspace.activeTab!.documentId;
        harness.workspace.repository.createMemo(
          basicMarkdown: 'Note about [[Anchor Note]] #core',
        );
        await harness.workspace.showLibrary();
      });

      await tester.pumpWidget(
        _wrapApp(
          KnowledgeGraphScreen(
            workspace: harness!.workspace,
            initialFocusNodeId: 'doc:$docId',
            initialLocalOnly: true,
          ),
        ),
      );
      for (var i = 0; i < 25; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
        if (find.byKey(const ValueKey('graph-filter-local')).evaluate().isNotEmpty) {
          break;
        }
      }
      expect(find.byKey(const ValueKey('graph-filter-local')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('graph-filter-local')));
      await tester.pump();
      expect(tester.takeException(), isNull);
    });
  });
}
