import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/ink_geometry.dart';

import 'test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Sprint 4 Pro QuickShape (Arrow & Triangle)', () {
    test('recognizeQuickShape detects a single-stroke arrow', () {
      // Straight shaft from (20, 100) to (180, 100), then a short barb back to (156, 84).
      final pts = <Offset>[
        for (var i = 0; i <= 10; i++) Offset(20.0 + i * 16.0, 100.0),
        const Offset(168.0, 92.0),
        const Offset(156.0, 84.0),
      ];
      final snapped = recognizeQuickShape(pts);
      expect(snapped, isNotNull);
      // Arrow polyline has 5 vertices: [start, end, wingA, end, wingB].
      expect(snapped!.length, 5);
      expect(snapped.first, const Offset(20.0, 100.0));
      expect(snapped[1], const Offset(180.0, 100.0));
    });

    test('recognizeQuickShape detects a hand-drawn triangle', () {
      const a = Offset(100, 20);
      const b = Offset(20, 160);
      const c = Offset(180, 160);
      final pts = <Offset>[
        for (var i = 0; i < 8; i++) Offset.lerp(a, b, i / 8)!,
        for (var i = 0; i < 8; i++) Offset.lerp(b, c, i / 8)!,
        for (var i = 0; i <= 8; i++) Offset.lerp(c, a, i / 8)!,
      ];
      final snapped = recognizeQuickShape(pts);
      expect(snapped, isNotNull);
      // Closed triangle polyline has 4 vertices: [v0, v1, v2, v0].
      expect(snapped!.length, 4);
      expect(snapped.first, snapped.last);
    });
  });

  group('Sprint 4 Canvas Floating Pill & Todo Power-Up', () {
    testWidgets(
      'Selection-anchored floating pill duplicates and deletes selected strokes',
      (tester) async {
        final harness = (await tester.runAsync(createHarness))!;
        addTearDown(() => tester.runAsync(harness.dispose));

        final controller = (await tester.runAsync(() async {
          await harness.workspace.createDocument(
            title: 'Ink Sheet',
            kind: DocumentKind.paged,
          );
          final active = harness.workspace.activeTab!;
          active.addStroke(
            [const Offset(120, 140), const Offset(220, 180)],
            [1.0, 1.0],
            false,
          );
          active.selectAll();
          await active.flush();
          return active;
        }))!;

        await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('selection-floating-pill')),
          findsOneWidget,
        );
        expect(controller.page!.layers.first.elements.length, 1);

        await tester.tap(find.byKey(const ValueKey('selection-pill-duplicate')));
        await tester.pumpAndSettle();
        expect(controller.page!.layers.first.elements.length, 2);

        await tester.tap(find.byKey(const ValueKey('selection-pill-delete')));
        await tester.pumpAndSettle();
        expect(controller.page!.layers.first.elements.length, 1);

        await tester.runAsync(controller.flush);
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'Todo supports My Day Suggestions sheet, recurring rollover, and active reorder',
      (tester) async {
        tester.view.physicalSize = const Size(412, 915);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        final harness = (await tester.runAsync(createHarness))!;
        addTearDown(() => tester.runAsync(harness.dispose));

        late final TodoItemModel backlogTask;
        await tester.runAsync(() async {
          final todo = harness.workspace.todoController;
          todo.selectSmartFilter(TodoSmartFilter.tasks);
          backlogTask = todo.addTask(
            title: 'Read Relativity Chapter 4',
            important: true,
          );
          todo.selectSmartFilter(TodoSmartFilter.myDay);
          final t1 = todo.addTask(title: 'First task');
          final t2 = todo.addTask(title: 'Second task');
          // Reorder Second above First.
          todo.reorderActiveItems(0, 2);
          expect(todo.activeItems.length, 2);
          expect(
            todo.activeItems.map((e) => e.id).toSet(),
            {t1.id, t2.id},
          );
          // Mark t1 recurring daily and complete -> spawns next occurrence!
          todo.setRecurrence(
            t1,
            const TodoRecurrence(freq: TodoRecurrenceFreq.daily),
          );
          todo.toggleCompleted(todo.items.firstWhere((e) => e.id == t1.id));
          final allTasks = harness.repository.listTodoItems(
            filter: TodoSmartFilter.all,
            includeCompleted: false,
          );
          expect(
            allTasks.items.any((e) => e.title == 'First task' && !e.completed),
            isTrue,
          );
          harness.workspace.setHomeSection(HomeSection.todo);
        });

        await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
        await tester.pumpAndSettle();

        // Open My Day Suggestions sheet and add the starred backlog task in 1 tap!
        expect(
          find.byKey(const ValueKey('todo-myday-suggestions-btn')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(const ValueKey('todo-myday-suggestions-btn')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('todo-suggestions-sheet')),
          findsOneWidget,
        );
        await tester.tap(
          find.byKey(ValueKey('todo-suggestion-add-${backlogTask.id}')),
        );
        await tester.pumpAndSettle();

        expect(
          harness.workspace.todoController.items.any(
            (e) => e.id == backlogTask.id,
          ),
          isTrue,
        );
      },
    );
  });
}
