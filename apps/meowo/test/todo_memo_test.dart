import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';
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
    expect(promoted.id, sent.documentId);
    expect(memoCtrl.memos, isEmpty);
    final docs = workspace.repository.listDocuments();
    expect(docs.length, 1);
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
}
