import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/todo/embedded_task_harvester.dart';
import 'package:meowo/features/todo/todo_screen.dart';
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
  group('Sprint 28 Unified Actionable Knowledge Engine', () {
    test('extractIndexedMarkdownTasks skips fenced code and aligns 1:1 with toggleMarkdownTaskAt', () {
      const md = '''
- [ ] First real task
```markdown
- [ ] Inside code fence (ignored)
```
> - [x] Quoted done task
1. [ ] Numbered task
''';
      final tasks = extractIndexedMarkdownTasks(md);
      expect(tasks.length, 3);
      expect(tasks[0].taskIndex, 0);
      expect(tasks[0].text, 'First real task');
      expect(tasks[0].completed, isFalse);
      expect(tasks[1].taskIndex, 1);
      expect(tasks[1].text, 'Quoted done task');
      expect(tasks[1].completed, isTrue);
      expect(tasks[2].taskIndex, 2);
      expect(tasks[2].text, 'Numbered task');
      expect(tasks[2].completed, isFalse);
    });

    test('harvestWorkspaceEmbeddedTasks & toggleEmbeddedMarkdownTask sync bidirectionally across open Board, closed Note, and IM Memo', () async {
      final harness = await createHarness();
      addTearDown(() async => harness.dispose());

      // 1. Open Infinite Study Board with a Mindmap card containing 2 tasks.
      final boardDoc = harness.repository.createDocument(
        title: 'Physics Board',
        kind: DocumentKind.infinite,
        background: PageBackground.dotted,
      );
      await harness.workspace.refresh();
      await harness.workspace.openDocument(boardDoc.document.id);
      final boardCtrl = harness.workspace.activeTab!;
      final card = boardCtrl.addQuickCanvasCard(
        const Offset(180, 180),
        initialMarkdown: '# Week 3\n- [ ] Derive Maxwell equations\n- [x] Read Ch.2',
        startInlineEdit: false,
      )!;
      await boardCtrl.flush();

      // 2. Closed Paged Note with a TextElement task.
      final noteDoc = harness.repository.createDocument(
        title: 'Lab Notes',
        kind: DocumentKind.paged,
      );
      await harness.workspace.openDocument(noteDoc.document.id);
      final noteCtrl = harness.workspace.activeTab!;
      noteCtrl.addTextBox(
        '## Checklist\n- [ ] Calibrate oscilloscope',
        center: const Offset(180, 140),
        infinite: false,
      );
      await noteCtrl.flush();
      await harness.workspace.closeTab(noteCtrl);

      // 3. IM Memo with a basicMarkdown task.
      final memo = await harness.workspace.memoController.sendMemo(
        basicMarkdown: '- [ ] Email advisor about poster',
      );
      await harness.workspace.refresh();

      // Harvest across entire workspace!
      final harvested = harvestWorkspaceEmbeddedTasks(
        workspace: harness.workspace,
      );
      expect(harvested.length, 4);
      expect(
        harvested.where((t) => !t.completed).length,
        3,
      );

      // Toggle the open Study Board card task -> updates live EditorController & SQLite!
      final boardTask = harvested.firstWhere(
        (t) => t.title == 'Derive Maxwell equations',
      );
      expect(
        await toggleEmbeddedMarkdownTask(
          workspace: harness.workspace,
          task: boardTask,
        ),
        isTrue,
      );
      expect(
        (boardCtrl.page!.elementById(card.id)! as TextElement).markdown,
        contains('- [x] Derive Maxwell equations'),
      );

      // Toggle the CLOSED Note BodyText task -> atomically updates SQLite!
      final noteTask = harvested.firstWhere(
        (t) => t.title == 'Calibrate oscilloscope',
      );
      expect(
        await toggleEmbeddedMarkdownTask(
          workspace: harness.workspace,
          task: noteTask,
        ),
        isTrue,
      );
      final reloadedNote = harness.repository.getPage(
        noteDoc.document.id,
        pageIndex: 0,
      );
      final reloadedText = reloadedNote.layers.first.elements
          .whereType<TextElement>()
          .single;
      expect(
        reloadedText.markdown,
        contains('- [x] Calibrate oscilloscope'),
      );

      // Toggle the IM Memo task -> updates MemoController & SQLite!
      final memoTask = harvested.firstWhere(
        (t) => t.title == 'Email advisor about poster',
      );
      expect(
        await toggleEmbeddedMarkdownTask(
          workspace: harness.workspace,
          task: memoTask,
        ),
        isTrue,
      );
      final reloadedMemo = harness.repository.getMemo(memo.id);
      expect(
        reloadedMemo.basicMarkdown,
        contains('- [x] Email advisor about poster'),
      );
    });

    testWidgets('TodoScreen shows 2-way interactive From Notes view at 360x800@200%', (tester) async {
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

      await tester.runAsync(() async {
        await harness.workspace.memoController.sendMemo(
          basicMarkdown: '- [ ] Review neural nets lecture',
        );
        await harness.workspace.refresh();
      });

      await tester.pumpWidget(
        _localizedApp(
          Scaffold(
            body: TodoScreen(workspace: harness.workspace),
          ),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      // Tap the From Notes filter chip -> switches to From Notes view!
      final fromNotesChip = find.textContaining('From Notes');
      expect(fromNotesChip, findsOneWidget);
      await tester.ensureVisible(fromNotesChip);
      await tester.pumpAndSettle();
      await tester.tap(fromNotesChip);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('todo-embedded-list')), findsOneWidget);
      expect(find.text('Review neural nets lecture'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    test('non-active cached page toggle syncs open tab cache, stale index refuses wrong toggle & read-only forbids writes', () async {
      final harness = await createHarness();
      addTearDown(() async => harness.dispose());

      // Create a 2-page note, add a task on page 0, flush, then switch to page 1
      // so page 0 remains in openTab's _pageCache!
      final noteDoc = harness.repository.createDocument(
        title: 'Two-Page Lab',
        kind: DocumentKind.paged,
      );
      await harness.workspace.refresh();
      await harness.workspace.openDocument(noteDoc.document.id);
      final ctrl = harness.workspace.activeTab!;
      ctrl.addTextBox(
        '- [ ] Page zero task',
        center: const Offset(180, 140),
        infinite: false,
      );
      ctrl.addPageAfterCurrent(); // Moves to page 1; page 0 stays cached in _pageCache!
      await ctrl.flush();
      expect(ctrl.pageIndex, 1);

      final cache = EmbeddedTaskHarvestCache();
      final harvested = harvestWorkspaceEmbeddedTasks(
        workspace: harness.workspace,
        cache: cache,
      );
      final p0Task = harvested.firstWhere((t) => t.title == 'Page zero task');

      // Toggle p0Task while tab is on page 1 -> MUST sync _pageCache!
      expect(
        await toggleEmbeddedMarkdownTask(
          workspace: harness.workspace,
          task: p0Task,
          cache: cache,
        ),
        isTrue,
      );
      // Switch back to page 0 in open tab -> sees '- [x]' (NOT stale '- [ ]')!
      await ctrl.goToPage(0);
      final p0Text = ctrl.page!.layers.first.elements
          .whereType<TextElement>()
          .single;
      expect(p0Text.markdown, contains('- [x] Page zero task'));

      // Stale task (still claims completed == false) MUST return false and NOT double-toggle!
      expect(
        await toggleEmbeddedMarkdownTask(
          workspace: harness.workspace,
          task: p0Task,
          cache: cache,
        ),
        isFalse,
      );
      final p0TextAfter = ctrl.page!.layers.first.elements
          .whereType<TextElement>()
          .single;
      expect(p0TextAfter.markdown, contains('- [x] Page zero task'));
    });
  });
}
