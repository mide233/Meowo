import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/models.dart';

import 'test_helpers.dart';

void _writeSamplePdf(File file) {
  const s1 = 'BT /F1 24 Tf 72 700 Td (Relativity Chapter One) Tj ET';
  const s2 = 'BT /F1 24 Tf 72 700 Td (Spacetime Curvature Proof) Tj ET';
  final objects = <String>[
    '1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n',
    '2 0 obj\n<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 >>\nendobj\n',
    '3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800] /Resources << /Font << /F1 4 0 R >> >> /Contents 6 0 R >>\nendobj\n',
    '4 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n',
    '5 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800] /Resources << /Font << /F1 4 0 R >> >> /Contents 7 0 R >>\nendobj\n',
    '6 0 obj\n<< /Length ${s1.length} >>\nstream\n$s1\nendstream\nendobj\n',
    '7 0 obj\n<< /Length ${s2.length} >>\nstream\n$s2\nendstream\nendobj\n',
  ];
  final buffer = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[0];
  for (final obj in objects) {
    offsets.add(buffer.length);
    buffer.write(obj);
  }
  final xrefOffset = buffer.length;
  buffer.write('xref\n0 ${objects.length + 1}\n');
  buffer.write('0000000000 65535 f \n');
  for (var i = 1; i < offsets.length; i++) {
    buffer.write('${offsets[i].toString().padLeft(10, '0')} 00000 n \n');
  }
  buffer.write(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n'
    'startxref\n$xrefOffset\n%%EOF\n',
  );
  file.writeAsStringSync(buffer.toString());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Sprint 3 cross-feature ecosystem', () {
    test('extractMarkdownChecklistItems parses unchecked and checked tasks', () {
      final items = extractMarkdownChecklistItems(
        'Project plan:\n- [ ] Draft architecture\n* [x] Write C++ tests\n- Not a task\n  + [X] Verify Pixel',
      );
      expect(items.length, 3);
      expect(items[0].title, 'Draft architecture');
      expect(items[0].completed, isFalse);
      expect(items[1].title, 'Write C++ tests');
      expect(items[1].completed, isTrue);
      expect(items[2].title, 'Verify Pixel');
      expect(items[2].completed, isTrue);
    });

    testWidgets(
      'Reader selection saves to Memo and To Do with deep-link back to exact page',
      (tester) async {
        final harness = (await tester.runAsync(createHarness))!;
        addTearDown(() => tester.runAsync(harness.dispose));

        final pdf = File('${harness.dir.path}/relativity.pdf');
        _writeSamplePdf(pdf);
        final controller = (await tester.runAsync(() async {
          final imported = await harness.repository.importBook(pdf.path);
          await harness.workspace.refresh();
          await harness.workspace.openDocument(imported.id);
          final active = harness.workspace.activeTab!;
          await active.goToPage(1);
          await active.loadReaderInfo();
          await active.loadCurrentPageReaderData();
          return active;
        }))!;

        await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
        await tester.pumpAndSettle();

        // Select word on Page 2 and tap "Save to Memo".
        final quad = controller.currentTextLines.first.chars.first.quad;
        expect(controller.selectWordAt(quad.bounds.center), isTrue);
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('text-selection-capture')), findsOneWidget);
        expect(find.byKey(const ValueKey('text-selection-memo')), findsNothing);
        expect(find.byKey(const ValueKey('text-selection-todo')), findsNothing);

        await tester.tap(find.byKey(const ValueKey('text-selection-capture')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('excerpt-capture-submit')));
        await tester.pumpAndSettle();

        final memos = harness.workspace.memoController.memos;
        expect(memos.length, 1);
        expect(memos.first.sourceRef, isNotNull);
        expect(memos.first.sourceRef!.documentId, controller.documentId);
        expect(memos.first.sourceRef!.pageIndex, 1);
        expect(memos.first.basicMarkdown, contains('[['));

        // Select again, open capture sheet, switch to To Do tab, and submit.
        expect(controller.selectWordAt(quad.bounds.center), isTrue);
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('text-selection-capture')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('To Do'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('excerpt-capture-submit')));
        await tester.pumpAndSettle();

        final todos = harness.workspace.todoController.items;
        expect(todos.length, 1);
        expect(todos.first.sourceRef, isNotNull);
        expect(todos.first.sourceRef!.pageIndex, 1);

        // Navigate back to page 0, close to library, then jump via openSourceRef -> page 1!
        await tester.runAsync(() async {
          await controller.goToPage(0);
          await harness.workspace.showLibrary();
          final ok = await harness.workspace.openSourceRef(
            todos.first.sourceRef!,
          );
          expect(ok, isTrue);
        });
        expect(harness.workspace.activeTab?.pageIndex, 1);
      },
    );

    testWidgets(
      'Flomo #tags filter strip, Memo -> To Do substep extraction, and Unified All-Workspace Search',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final harness = (await tester.runAsync(createHarness))!;
        addTearDown(() => tester.runAsync(harness.dispose));

        await tester.runAsync(() async {
          await harness.workspace.createDocument(
            title: 'Photonics Handbook',
            kind: DocumentKind.paged,
          );
          await harness.workspace.showLibrary();
          final memo = await harness.workspace.memoController.sendMemo(
            basicMarkdown:
                'Photonics study plan #science/optics\n- [ ] Read chapter 2\n- [x] Setup lab',
          );
          await harness.workspace.memoController.sendMemo(
            basicMarkdown: 'Grocery list #daily',
          );
          // Convert memo with checkboxes into To Do task with substeps.
          final task = harness.workspace.todoController.createTaskFromMemo(
            memo,
            fallbackTitle: 'Memo',
          );
          expect(task.steps.length, 2);
          expect(task.steps[0].title, 'Read chapter 2');
          expect(task.steps[1].completed, isTrue);
          expect(task.sourceRef?.memoId, memo.id);
        });

        await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
        await tester.pumpAndSettle();

        // Switch to Memos tab and verify #tag filter chips work!
        harness.workspace.setHomeSection(HomeSection.memo);
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('memo-tag-filter-strip')), findsOneWidget);
        final opticsChip = find.byKey(
          const ValueKey('memo-tag-chip-science/optics'),
        );
        expect(opticsChip, findsOneWidget);
        await tester.ensureVisible(opticsChip);
        await tester.pumpAndSettle();
        await tester.tap(opticsChip);
        await tester.pumpAndSettle();
        expect(harness.workspace.memoController.memos.length, 1);
        await tester.drag(
          find.byKey(const ValueKey('memo-tag-filter-strip')),
          const Offset(300, 0),
        );
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('memo-tag-all')));
        await tester.pumpAndSettle();
        expect(harness.workspace.memoController.memos.length, 2);

        // Unified All-Workspace Search across Documents, To Do, and Memos!
        final searchField = find.descendant(
          of: find.byKey(const ValueKey('home-shared-search-bar')),
          matching: find.byType(TextField),
        );
        await tester.enterText(searchField, 'Photonics');
        await tester.pump(const Duration(milliseconds: 300));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('search-scope-all')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('search-scope-all')));
        await tester.pump();
        for (var i = 0; i < 10; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 60)),
          );
          await tester.pump(const Duration(milliseconds: 50));
          if (find
              .byKey(const ValueKey('global-search-results'))
              .evaluate()
              .isNotEmpty) {
            break;
          }
        }
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('global-search-results')),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('global-search-results')),
            matching: find.text('Photonics Handbook'),
          ),
          findsWidgets,
        );
        expect(
          find.descendant(
            of: find.byKey(const ValueKey('global-search-results')),
            matching: find.textContaining('Photonics study plan'),
          ),
          findsWidgets,
        );
      },
    );
  });
}
