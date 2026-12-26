import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/errors.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/features/library/library_screen.dart';
import 'package:meowo/features/memo/memo_controller.dart';
import 'package:meowo/features/memo/memo_detail_screen.dart';
import 'package:meowo/platform/export_target.dart';

void main() {
  late Directory tempDir;
  late WorkspaceController workspace;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('meowo_todo_memo_test_');
    final core = await MeowoCore.open(tempDir.path);
    final repo = MeowoRepository(core: core, libraryRoot: tempDir.path);
    workspace = WorkspaceController(repository: repo);
    await workspace.initialize();
  });

  tearDown(() async {
    workspace.dispose();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('TodoController supports Microsoft To Do lists, smart views, steps, and dates', () {
    final todo = workspace.todoController;
    todo.refresh();
    expect(todo.items, isEmpty);

    final workList = todo.createList(name: 'Work', color: 0xFF3B82F6);
    expect(todo.lists.length, 1);

    final task = todo.addTask(
      title: 'Prepare design review',
      listId: workList.id,
      important: true,
      myDayDate: todo.today,
      dueDate: todo.today,
      note: 'Include architecture diagram',
    );
    expect(task.important, isTrue);
    expect(task.isInMyDay(todo.today), isTrue);

    final withStep = todo.addStep(task, 'Export PDF slides');
    expect(withStep.steps.length, 1);
    final doneStep = todo.toggleStep(withStep, withStep.steps.first.id);
    expect(doneStep.completedStepCount, 1);

    todo.selectSmartFilter(TodoSmartFilter.myDay);
    expect(todo.items.length, 1);
    expect(todo.counts.myDay, 1);
    expect(todo.counts.important, 1);
    expect(todo.counts.planned, 1);

    todo.toggleCompleted(doneStep);
    expect(todo.completedItems.length, 1);
    expect(todo.activeItems, isEmpty);
    expect(todo.counts.myDay, 0);

    // Deleting list with deleteItems=false preserves the task in default Tasks.
    todo.deleteList(workList.id, deleteItems: false);
    todo.selectSmartFilter(TodoSmartFilter.tasks);
    expect(todo.items.length, 1);
  });

  test('MemoController sends IM memos with attachments, edits detail, and promotes to note', () async {
    final memoCtrl = workspace.memoController;
    memoCtrl.refresh();
    expect(memoCtrl.memos, isEmpty);

    final sampleFile = File('${tempDir.path}/note.txt');
    await sampleFile.writeAsString('attached sample');

    final sent = await memoCtrl.sendMemo(
      basicMarkdown: 'Quick **idea** from coffee shop',
      attachments: [
        StagedMemoAttachment(
          picked: PickedFile(
            path: sampleFile.path,
            name: 'note.txt',
            mime: 'text/plain',
            size: 15,
          ),
          isImage: false,
        ),
      ],
    );
    expect(sent.basicMarkdown, 'Quick **idea** from coffee shop');
    expect(sent.basicAssets.length, 1);
    expect(workspace.repository.listDocuments(), isEmpty);

    final detailUpdated = memoCtrl.updateMemo(
      id: sent.id,
      detailMarkdown: '## Full Plan\n- [ ] Prototype UI\n- [ ] Test on phone',
      pinned: true,
    );
    expect(detailUpdated.hasDetail, isTrue);
    expect(detailUpdated.pinned, isTrue);

    final promoted = memoCtrl.promoteMemoToNote(sent.id, title: 'Coffee Idea');
    expect(promoted.id, isNotEmpty);
    final docs = workspace.repository.listDocuments();
    expect(docs.length, 1);
    expect(docs.first.id, promoted.id);
    expect(docs.first.title, 'Coffee Idea');
  });

  testWidgets('Todo & IM Memo UI end-to-end flow on phone layout', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();

    // Switch to To Do tab via bottom NavigationBar.
    expect(find.byKey(const ValueKey('home-nav-bar')), findsOneWidget);
    await tester.tap(find.text('To Do'));
    await tester.pumpAndSettle();

    // Quick-add a task and toggle completion.
    await tester.enterText(
      find.byKey(const ValueKey('todo-quick-add-input')),
      'Buy milk',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('todo-quick-add-submit')));
    await tester.pumpAndSettle();
    expect(find.text('Buy milk'), findsOneWidget);

    // Switch to Memos tab.
    await tester.tap(find.text('Memos'));
    await tester.pumpAndSettle();

    // Send a chat memo bubble.
    await tester.enterText(
      find.byKey(const ValueKey('memo-composer-input')),
      'Hello **self** memo',
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('memo-composer-send')));
    await tester.pumpAndSettle();

    expect(workspace.memoController.memos.length, 1);
    final bubbleId = workspace.memoController.memos.first.id;
    expect(find.byKey(ValueKey('memo-bubble-$bubbleId')), findsOneWidget);

    // Tap the bubble to open MemoDetailScreen and edit detail text.
    await tester.tap(find.byKey(ValueKey('memo-bubble-$bubbleId')));
    await tester.pumpAndSettle();
    expect(find.byType(MemoDetailScreen), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('memo-detail-body-input')),
      '## Expanded Detail\n- Item 1',
    );
    await tester.pump(const Duration(milliseconds: 650));
    await tester.pumpAndSettle();

    final saved = workspace.repository.getMemo(bubbleId);
    expect(saved.detailMarkdown, contains('Expanded Detail'));
  });

  test('Completing a due-today task in My Day retains it in My Day completed', () {
    final todo = workspace.todoController;
    todo.selectSmartFilter(TodoSmartFilter.tasks);
    final dueTodayOnly = todo.addTask(
      title: 'Pay utility bill',
      dueDate: todo.today,
    );
    expect(dueTodayOnly.myDayDate, isNull);

    todo.selectSmartFilter(TodoSmartFilter.myDay);
    expect(todo.activeItems.map((i) => i.id), contains(dueTodayOnly.id));

    todo.toggleCompleted(dueTodayOnly);
    expect(todo.completedItems.map((i) => i.id), contains(dueTodayOnly.id));
  });

  test('Memo referenced assets are protected from canvas deleteAsset', () async {
    final memoCtrl = workspace.memoController;
    final sampleFile = File('${tempDir.path}/attached.txt');
    await sampleFile.writeAsString('memo protected payload');

    final sent = await memoCtrl.sendMemo(
      basicMarkdown: 'Keep this file safe',
      attachments: [
        StagedMemoAttachment(
          picked: PickedFile(
            path: sampleFile.path,
            name: 'attached.txt',
            mime: 'text/plain',
            size: 22,
          ),
          isImage: false,
        ),
      ],
    );
    final assetId = sent.basicAssets.first.assetId;
    expect(assetId, isNotEmpty);
    expect(
      () => workspace.repository.deleteAsset(sent.documentId, assetId),
      throwsA(
        isA<MeowoException>().having((e) => e.code, 'code', 'asset_in_use'),
      ),
    );
  });

  testWidgets('Tablet layout with open document tab switches Library/To Do/Memos without duplicate GlobalKey', (tester) async {
    tester.view.physicalSize = const Size(1024, 768);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.runAsync(() async {
      await workspace.createDocument(
        title: 'Open Tab Note',
        kind: DocumentKind.paged,
      );
      workspace.showLibrary();
    });

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('home-nav-rail')), findsOneWidget);
    // Switch to To Do and Memos while the open-document top tab bar is active.
    await tester.tap(find.text('To Do'));
    await tester.pumpAndSettle();
    expect(workspace.homeSection, HomeSection.todo);

    await tester.tap(find.text('Memos'));
    await tester.pumpAndSettle();
    expect(workspace.homeSection, HomeSection.memo);

    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    expect(workspace.homeSection, HomeSection.library);
  });

  testWidgets('Phone layout hides bottom NavigationBar when soft keyboard is visible', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('home-nav-bar')), findsOneWidget);

    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-nav-bar')), findsNothing);

    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-nav-bar')), findsOneWidget);
  });

  testWidgets('Portrait To Do uses adaptive Lists sheet with zero sidebar drawer', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();

    await tester.tap(find.text('To Do'));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('todo-drawer-button')), findsNothing);
    expect(find.byType(Drawer), findsNothing);
    expect(find.byKey(const ValueKey('todo-heading-selector')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('todo-heading-selector')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('todo-sheet-new-list')), findsOneWidget);
  });

  testWidgets('Returning from To Do or Memos to Library preserves LibraryScreen state without remount flashing', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();

    expect(find.byType(Drawer), findsNothing);
    final initialLibState = tester.state(find.byType(LibraryScreen));
    final sharedTopBarElement = tester.element(
      find.byKey(const ValueKey('home-shared-top-bar')),
    );
    final sharedSearchElement = tester.element(
      find.byKey(const ValueKey('home-shared-search-bar')),
    );

    await tester.tap(find.text('To Do'));
    await tester.pumpAndSettle();
    expect(
      identical(
        tester.element(find.byKey(const ValueKey('home-shared-top-bar'))),
        sharedTopBarElement,
      ),
      isTrue,
    );
    expect(
      identical(
        tester.element(find.byKey(const ValueKey('home-shared-search-bar'))),
        sharedSearchElement,
      ),
      isTrue,
    );
    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    expect(
      identical(tester.state(find.byType(LibraryScreen)), initialLibState),
      isTrue,
    );

    await tester.tap(find.text('Memos'));
    await tester.pumpAndSettle();
    expect(
      identical(
        tester.element(find.byKey(const ValueKey('home-shared-top-bar'))),
        sharedTopBarElement,
      ),
      isTrue,
    );
    expect(
      identical(
        tester.element(find.byKey(const ValueKey('home-shared-search-bar'))),
        sharedSearchElement,
      ),
      isTrue,
    );
    await tester.tap(find.text('Library'));
    await tester.pumpAndSettle();
    expect(
      identical(tester.state(find.byType(LibraryScreen)), initialLibState),
      isTrue,
    );
  });

  test('MemoController.setFilter notifies once atomically', () {
    final memo = workspace.memoController;
    memo.refresh();
    var notifies = 0;
    memo.addListener(() => notifies++);
    memo.setFilter(tag: 'alpha', pinnedOnly: true);
    expect(memo.selectedTag, 'alpha');
    expect(memo.pinnedOnly, isTrue);
    expect(notifies, 1);
    memo.setFilter(clearTag: true, pinnedOnly: false);
    expect(memo.selectedTag, isNull);
    expect(memo.pinnedOnly, isFalse);
    expect(notifies, 2);
  });

  test(
    'Round-2: MemoController.allTotal, SourceRef.formatPage, Todo opt-out, and tab rename shell notify',
    () async {
      // 1. MemoController.allTotal stays unfiltered when filtering by tag/pin.
      final memo = workspace.memoController;
      workspace.repository.createMemo(basicMarkdown: 'First #alpha');
      workspace.repository.createMemo(basicMarkdown: 'Second #beta');
      memo.refresh();
      expect(memo.allTotal, 2);
      memo.setFilter(tag: 'alpha');
      expect(memo.total, 1);
      expect(memo.allTotal, 2);
      memo.setFilter(clearTag: true);

      // 2. SourceRef.displayLabel supports localized formatPage callback.
      const sref = SourceRef(
        documentId: 'd1',
        documentTitle: 'Book',
        pageIndex: 4,
      );
      expect(sref.displayLabel(), 'Book · p.5');
      expect(
        sref.displayLabel(formatPage: (p) => '第 $p 页'),
        'Book · 第 5 页',
      );

      // 3. TodoController.addTask allows opting out of My Day / Important.
      final todo = workspace.todoController;
      todo.selectSmartFilter(TodoSmartFilter.myDay);
      final optedOut = todo.addTask(title: 'Not My Day', myDayDate: '');
      expect(optedOut.myDayDate, isNull);
      todo.selectSmartFilter(TodoSmartFilter.important);
      final notImp = todo.addTask(title: 'Not Important', important: false);
      expect(notImp.important, isFalse);

      // 4. Renaming an open document emits shellListenable so _TabsBar updates.
      await workspace.createDocument(
        title: 'Old Tab Title',
        kind: DocumentKind.paged,
      );
      final docId = workspace.activeTab!.documentId;
      var shellNotifies = 0;
      void onShell() => shellNotifies++;
      workspace.shellListenable.addListener(onShell);
      try {
        await workspace.renameDocument(docId, 'New Tab Title');
        expect(shellNotifies, greaterThan(0));
        expect(workspace.activeTab!.meta.title, 'New Tab Title');
      } finally {
        workspace.shellListenable.removeListener(onShell);
      }
    },
  );

  testWidgets(
    'Batch 4 (TODO-07, TODO-08, TODO-03, MEMO-01): long-press multi-select in My Day, empty title editing, no + icon, and flush memo composer',
    (tester) async {
      tester.view.physicalSize = const Size(1280, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final todo = workspace.todoController;
      todo.selectSmartFilter(TodoSmartFilter.myDay);
      final t1 = todo.addTask(title: 'First My Day Task', myDayDate: todo.today);
      todo.addTask(title: 'Second My Day Task', myDayDate: todo.today);

      await tester.pumpWidget(MeowoApp(workspace: workspace));
      await tester.pumpAndSettle();

      // Switch to To Do section.
      workspace.setHomeSection(HomeSection.todo);
      await tester.pumpAndSettle();

      // TODO-03: quick-add bar no longer renders misleading add_circle_outline icon.
      expect(find.byIcon(Icons.add_circle_outline), findsNothing);

      // TODO-07: long-pressing an item in My Day (even with >1 items) enters multi-select!
      await tester.longPress(find.byKey(ValueKey('todo-item-${t1.id}')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('todo-selection-header')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('todo-select-close')));
      await tester.pumpAndSettle();

      // TODO-08: clearing task title in detail panel stays empty during debounce,
      // and only restores original title on close!
      await tester.tap(find.byKey(ValueKey('todo-item-${t1.id}')));
      await tester.pumpAndSettle();
      final detailPanel = find.byKey(ValueKey('todo-detail-${t1.id}'));
      expect(detailPanel, findsOneWidget);
      final titleField = find
          .descendant(of: detailPanel, matching: find.byType(TextField))
          .first;
      await tester.enterText(titleField, '');
      await tester.pump(const Duration(milliseconds: 650));
      final ctrlText =
          tester.widget<TextField>(titleField).controller?.text ?? '';
      expect(ctrlText, isEmpty);

      // Closing restores / preserves original non-empty title in repository.
      await tester.tap(
        find
            .descendant(of: detailPanel, matching: find.byIcon(Icons.close))
            .first,
      );
      await tester.pumpAndSettle();
      expect(
        todo.items.firstWhere((i) => i.id == t1.id).title,
        'First My Day Task',
      );

      // MEMO-01: switch to Memo and verify composer input and send button bottoms align cleanly.
      workspace.setHomeSection(HomeSection.memo);
      await tester.pumpAndSettle();
      final inputBox = tester.getRect(
        find.byKey(const ValueKey('memo-composer-input')),
      );
      final sendBox = tester.getRect(
        find.byKey(const ValueKey('memo-composer-send')),
      );
      expect((inputBox.bottom - sendBox.bottom).abs(), lessThanOrEqualTo(3.0));
    },
  );
}
