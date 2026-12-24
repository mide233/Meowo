import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/backlinks_sheet.dart';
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
  group('Sprint 15 Bidirectional [[Wiki-Links]]', () {
    test('replaceWikiLinksForDisplay converts links outside code and preserves code spans', () {
      const md = r'''
See [[Linear Algebra]], [[Calculus (2026)]], [[my_note_v2]], and [[Eigenvalues|eigen]]!
Inline `[[NotALink]]` and $f([[x]])$ stay raw; escaped \` still allows [[AfterEscaped]].
```dart
final x = "[[AlsoNotALink]]";
```
''';
      final out = replaceWikiLinksForDisplay(md);
      expect(out, contains('[→ Linear Algebra](meowo-wiki://Linear%20Algebra)'));
      expect(out, contains('[→ Calculus (2026)](meowo-wiki://Calculus%20%282026%29)'));
      expect(out, contains(r'[→ my\_note\_v2](meowo-wiki://my_note_v2)'));
      expect(out, contains('[→ eigen](meowo-wiki://Eigenvalues)'));
      expect(out, contains('[→ AfterEscaped](meowo-wiki://AfterEscaped)'));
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
      expect(find.textContaining('→ Calculus (2026)'), findsOneWidget);
      await tester.tap(find.textContaining('→ Calculus (2026)'));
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
      expect(find.textContaining('→ QM'), findsOneWidget);
      await tester.tap(find.textContaining('→ QM'));
      await tester.pump();
      expect(tapped, 'Quantum Mechanics');
    });

    testWidgets('BacklinksInspectorTab renders inbound [[Wiki-Link]] memo', (tester) async {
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

      final ctrl = harness!.workspace.activeTab!;
      await tester.pumpWidget(
        _wrapApp(
          BacklinksInspectorTab(
            controller: ctrl,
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
    });

    testWidgets('BacklinksInspectorTab uses onToggleTodo callback and reloads', (
      tester,
    ) async {
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() async {
        await tester.runAsync(harness.dispose);
      });
      await tester.runAsync(() async {
        await harness.workspace.createDocument(
          title: 'Linked Tasks',
          kind: DocumentKind.paged,
        );
      });
      final ctrl = harness.workspace.activeTab!;
      final todo = harness.repository.createTodoItem(
        title: 'Follow up linked doc',
        sourceRef: SourceRef(
          documentId: ctrl.documentId,
          documentTitle: ctrl.meta.title,
        ),
      );
      TodoItemModel? callbackTodo;
      await tester.pumpWidget(
        _wrapApp(
          BacklinksInspectorTab(
            controller: ctrl,
            onToggleTodo: (todo) {
              callbackTodo = todo;
              ctrl.repository.updateTodoItem(
                id: todo.id,
                completed: !todo.completed,
              );
            },
          ),
        ),
      );
      final row = find.byKey(ValueKey('backlink-todo-${todo.id}'));
      for (var i = 0; i < 25 && row.evaluate().isEmpty; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
        await tester.pump();
      }
      expect(row, findsOneWidget);
      expect(find.byType(Checkbox), findsOneWidget);
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isFalse);
      await tester.tap(find.byType(Checkbox));
      await tester.pump();
      for (var i = 0; i < 15; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 40)),
        );
        await tester.pump();
        if (callbackTodo != null &&
            tester.widget<Checkbox>(find.byType(Checkbox)).value == true) {
          break;
        }
      }
      expect(callbackTodo?.id, todo.id);
      expect(tester.widget<Checkbox>(find.byType(Checkbox)).value, isTrue);
      final items = harness.repository.listTodoItems().items;
      expect(items.firstWhere((item) => item.id == todo.id).completed, isTrue);
    });
  });
}
