import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/library/library_screen.dart';
import 'package:meowo/features/memo/memo_screen.dart';
import 'package:meowo/features/todo/todo_screen.dart';

import 'test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  void setPortraitPhone(WidgetTester tester) {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  Future<void> seedDocuments(TestHarness harness, int count) async {
    for (var i = 0; i < count; i++) {
      harness.repository.createDocument(
        title: 'Note $i',
        kind: DocumentKind.paged,
        background: PageBackground.blank,
      );
    }
    await harness.workspace.refresh(awaitReadingProgress: false);
  }

  Future<void> seedTodos(TestHarness harness, int count) async {
    final todo = harness.workspace.todoController;
    for (var i = 0; i < count; i++) {
      todo.addTask(title: 'Task $i', myDayDate: todo.today);
    }
  }

  Future<void> seedMemos(TestHarness harness, int count) async {
    final memo = harness.workspace.memoController;
    for (var i = 0; i < count; i++) {
      await memo.sendMemo(basicMarkdown: 'Memo entry $i');
    }
  }

  bool isSearchCollapsed(WidgetTester tester) {
    final topBarRect = tester.getRect(
      find.byKey(const ValueKey('home-shared-top-bar')),
    );
    final searchRect = tester.getRect(
      find.byKey(const ValueKey('home-shared-search-bar')),
    );
    return searchRect.bottom <= topBarRect.bottom + 1.0;
  }

  bool isSearchExpanded(WidgetTester tester) {
    final topBarRect = tester.getRect(
      find.byKey(const ValueKey('home-shared-top-bar')),
    );
    final searchRect = tester.getRect(
      find.byKey(const ValueKey('home-shared-search-bar')),
    );
    return searchRect.top >= topBarRect.bottom - 1.0;
  }

  testWidgets(
    'Portrait Library, To Do, and Memo all extend behind floating nav bar while inputs float above it',
    (tester) async {
      setPortraitPhone(tester);
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() => tester.runAsync(harness.dispose));
      await tester.runAsync(() => seedDocuments(harness, 2));

      await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
      await tester.pumpAndSettle();

      final navRect = tester.getRect(find.byKey(const ValueKey('home-nav-bar')));
      final libRect = tester.getRect(find.byType(LibraryScreen));
      expect(libRect.bottom, equals(915.0));
      expect(navRect.top, lessThan(libRect.bottom));
      expect(navRect.height, lessThan(120.0));

      await tester.tap(find.text('To Do'));
      await tester.pumpAndSettle();
      final todoRect = tester.getRect(find.byType(TodoScreen));
      final quickAddRect = tester.getRect(
        find.byKey(const ValueKey('todo-quick-add-input')),
      );
      expect(todoRect.bottom, equals(915.0));
      expect(quickAddRect.bottom, lessThanOrEqualTo(navRect.top + 0.5));

      await tester.tap(find.text('Memos'));
      await tester.pumpAndSettle();
      final memoRect = tester.getRect(find.byType(MemoScreen));
      final composerRect = tester.getRect(
        find.byKey(const ValueKey('memo-composer-input')),
      );
      expect(memoRect.bottom, equals(915.0));
      expect(composerRect.bottom, lessThanOrEqualTo(navRect.top + 0.5));
    },
  );

  testWidgets(
    'Portrait search bar collapses on scroll down and expands on scroll up',
    (tester) async {
      setPortraitPhone(tester);
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() => tester.runAsync(harness.dispose));
      await tester.runAsync(() => seedDocuments(harness, 14));

      await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
      await tester.pumpAndSettle();

      expect(isSearchExpanded(tester), isTrue);

      final scrollView = find.descendant(
        of: find.byType(LibraryScreen),
        matching: find.byType(CustomScrollView),
      );
      expect(scrollView, findsOneWidget);

      await tester.drag(scrollView, const Offset(0, -260));
      await tester.pumpAndSettle();
      expect(isSearchCollapsed(tester), isTrue);

      final topBarRect = tester.getRect(
        find.byKey(const ValueKey('home-shared-top-bar')),
      );
      final libActionRect = tester.getRect(
        find.byKey(const ValueKey('library-heading-selector')),
      );
      expect(libActionRect.top, greaterThanOrEqualTo(topBarRect.bottom - 1.0));
      expect(libActionRect.top, lessThan(topBarRect.bottom + 24.0));

      await tester.drag(scrollView, const Offset(0, 200));
      await tester.pumpAndSettle();
      expect(isSearchExpanded(tester), isTrue);
    },
  );

  testWidgets(
    'Offstage To Do and Memo tabs never bounce collapsed Library search bar back open',
    (tester) async {
      setPortraitPhone(tester);
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() => tester.runAsync(harness.dispose));
      await tester.runAsync(() async {
        await seedDocuments(harness, 14);
      });

      await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
      await tester.pumpAndSettle();

      // Mount both To Do and Memos offstage inside IndexedStack first.
      await tester.tap(find.text('To Do'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Memos'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Library'));
      await tester.pumpAndSettle();

      final scrollView = find.descendant(
        of: find.byType(LibraryScreen),
        matching: find.byType(CustomScrollView),
      );
      await tester.drag(scrollView, const Offset(0, -300));
      await tester.pumpAndSettle();
      expect(isSearchCollapsed(tester), isTrue);

      // Extra settle frames confirm no offstage ScrollMetricsNotification bounces it.
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      expect(isSearchCollapsed(tester), isTrue);
    },
  );

  testWidgets(
    'Small upward nudge while collapsed respects deadzone; deliberate drag expands',
    (tester) async {
      setPortraitPhone(tester);
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() => tester.runAsync(harness.dispose));
      await tester.runAsync(() => seedDocuments(harness, 18));

      await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
      await tester.pumpAndSettle();

      final scrollView = find.descendant(
        of: find.byType(LibraryScreen),
        matching: find.byType(CustomScrollView),
      );
      // Scroll deep enough so pixels > _searchBarHeight even after nudging.
      await tester.drag(scrollView, const Offset(0, -400));
      await tester.pumpAndSettle();
      expect(isSearchCollapsed(tester), isTrue);

      // Tiny 12dp upward jitter stays stably collapsed.
      await tester.drag(scrollView, const Offset(0, 12));
      await tester.pumpAndSettle();
      expect(isSearchCollapsed(tester), isTrue);

      // Deliberate upward drag expands cleanly.
      await tester.drag(scrollView, const Offset(0, 160));
      await tester.pumpAndSettle();
      expect(isSearchExpanded(tester), isTrue);
    },
  );

  testWidgets(
    'Portrait To Do list scrolls smoothly with collapsible search bar',
    (tester) async {
      setPortraitPhone(tester);
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() => tester.runAsync(harness.dispose));
      await tester.runAsync(() => seedTodos(harness, 16));

      await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
      await tester.pumpAndSettle();

      await tester.tap(find.text('To Do'));
      await tester.pumpAndSettle();
      expect(isSearchExpanded(tester), isTrue);

      final scrollView = find.descendant(
        of: find.byType(TodoScreen),
        matching: find.byType(CustomScrollView),
      );
      expect(scrollView, findsOneWidget);

      await tester.drag(scrollView, const Offset(0, -280));
      await tester.pumpAndSettle();
      expect(isSearchCollapsed(tester), isTrue);

      final topBarRect = tester.getRect(
        find.byKey(const ValueKey('home-shared-top-bar')),
      );
      final todoActionRect = tester.getRect(
        find.byKey(const ValueKey('todo-heading-selector')),
      );
      expect(todoActionRect.top, greaterThanOrEqualTo(topBarRect.bottom - 1.0));
      expect(todoActionRect.top, lessThan(topBarRect.bottom + 24.0));

      await tester.drag(scrollView, const Offset(0, 200));
      await tester.pumpAndSettle();
      expect(isSearchExpanded(tester), isTrue);
    },
  );

  testWidgets(
    'Memo initial auto-scroll to bottom keeps portrait search bar expanded',
    (tester) async {
      setPortraitPhone(tester);
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() => tester.runAsync(harness.dispose));
      await tester.runAsync(() => seedMemos(harness, 16));

      await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Memos'));
      await tester.pumpAndSettle();
      expect(isSearchExpanded(tester), isTrue);
      expect(find.byKey(const ValueKey('memo-rediscover-card')), findsNothing);

      final listView = find.descendant(
        of: find.byType(MemoScreen),
        matching: find.byType(ListView),
      );
      await tester.drag(listView.first, const Offset(0, 260));
      await tester.pumpAndSettle();
      await tester.drag(listView.first, const Offset(0, -260));
      await tester.pumpAndSettle();
      expect(isSearchCollapsed(tester), isTrue);

      final topBarRect = tester.getRect(
        find.byKey(const ValueKey('home-shared-top-bar')),
      );
      final memoActionRect = tester.getRect(
        find.byKey(const ValueKey('memo-select-toggle')),
      );
      expect(memoActionRect.top, greaterThanOrEqualTo(topBarRect.bottom - 1.0));
      expect(memoActionRect.top, lessThan(topBarRect.bottom + 24.0));
    },
  );

  testWidgets(
    'Switching home sections automatically expands a collapsed search bar',
    (tester) async {
      setPortraitPhone(tester);
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() => tester.runAsync(harness.dispose));
      await tester.runAsync(() => seedDocuments(harness, 14));

      await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
      await tester.pumpAndSettle();

      final scrollView = find.descendant(
        of: find.byType(LibraryScreen),
        matching: find.byType(CustomScrollView),
      );
      await tester.drag(scrollView, const Offset(0, -260));
      await tester.pumpAndSettle();
      expect(isSearchCollapsed(tester), isTrue);

      await tester.tap(find.text('To Do'));
      await tester.pumpAndSettle();
      expect(isSearchExpanded(tester), isTrue);
    },
  );

  testWidgets(
    'Non-empty search query keeps portrait search bar expanded while scrolling',
    (tester) async {
      setPortraitPhone(tester);
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() => tester.runAsync(harness.dispose));
      await tester.runAsync(() => seedDocuments(harness, 14));

      await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
      await tester.pumpAndSettle();

      final searchField = find.descendant(
        of: find.byKey(const ValueKey('home-shared-search-bar')),
        matching: find.byType(TextField),
      );
      await tester.enterText(searchField, 'Note');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();

      final scrollView = find.descendant(
        of: find.byType(LibraryScreen),
        matching: find.byType(CustomScrollView),
      );
      await tester.drag(scrollView, const Offset(0, -260));
      await tester.pumpAndSettle();
      expect(isSearchExpanded(tester), isTrue);
    },
  );

  testWidgets(
    'Horizontal drag on To Do filter strip does not collapse search bar',
    (tester) async {
      setPortraitPhone(tester);
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() => tester.runAsync(harness.dispose));

      await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
      await tester.pumpAndSettle();

      await tester.tap(find.text('To Do'));
      await tester.pumpAndSettle();

      final horizontalList = find.descendant(
        of: find.byType(TodoScreen),
        matching: find.byWidgetPredicate(
          (w) => w is ListView && w.scrollDirection == Axis.horizontal,
        ),
      );
      expect(horizontalList, findsOneWidget);

      await tester.drag(horizontalList, const Offset(-200, 0));
      await tester.pumpAndSettle();
      expect(isSearchExpanded(tester), isTrue);
    },
  );

  testWidgets(
    'Memo items and scroll positions stay stable when entering and exiting multi-select',
    (tester) async {
      setPortraitPhone(tester);
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() => tester.runAsync(harness.dispose));
      await tester.runAsync(() async {
        final memo = harness.workspace.memoController;
        for (var i = 0; i < 8; i++) {
          await memo.sendMemo(basicMarkdown: 'Regular memo $i');
        }
        await memo.sendMemo(
          basicMarkdown: 'Checklist memo\n- [ ] First task\nSee [[Target]]',
        );
        await memo.sendMemo(basicMarkdown: 'Latest memo entry');
      });

      await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Memos'));
      await tester.pumpAndSettle();

      final memos = harness.workspace.memoController.memos;
      final beforeRects = <String, Rect>{};
      for (final m in memos) {
        final finder = find.byKey(ValueKey('memo-bubble-${m.id}'));
        if (finder.evaluate().isNotEmpty) {
          beforeRects[m.id] = tester.getRect(finder);
        }
      }
      expect(beforeRects.length, greaterThanOrEqualTo(3));

      await tester.tap(find.byKey(const ValueKey('memo-select-toggle')));
      // Verify the reveal animation is active mid-transition and the toggle
      // stays mounted (matching To Do / Library).
      await tester.pump(const Duration(milliseconds: 80));
      expect(
        find.byKey(const ValueKey('memo-selection-header')),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('memo-select-toggle')), findsOneWidget);

      await tester.pumpAndSettle();
      final headerRect = tester.getRect(
        find.byKey(const ValueKey('memo-selection-header')),
      );
      expect(headerRect.height, greaterThan(36.0));
      expect(find.byKey(const ValueKey('memo-batch-bar')), findsOneWidget);

      // With reverse: true bottom-anchored IM feed, revealing the selection
      // header at the top keeps visible bottom-anchored bubbles rock-steady
      // (zero vertical jump) while preserving every bubble's exact height.
      double? firstDelta;
      for (final entry in beforeRects.entries) {
        final afterRect = tester.getRect(
          find.byKey(ValueKey('memo-bubble-${entry.key}')),
        );
        expect(
          (afterRect.height - entry.value.height).abs(),
          lessThan(0.5),
          reason: 'Memo ${entry.key} height changed in selection mode',
        );
        final delta = afterRect.top - entry.value.top;
        firstDelta ??= delta;
        expect(
          delta.abs(),
          lessThan(2.0),
          reason: 'Memo ${entry.key} shifted unexpectedly in selection mode',
        );
        expect(
          (delta - firstDelta).abs(),
          lessThan(0.5),
          reason: 'Memo ${entry.key} shifted differently from sibling memos',
        );
      }

      await tester.tap(find.byKey(const ValueKey('memo-select-close')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('memo-selection-header')),
        findsNothing,
      );
      expect(
        find.byKey(const ValueKey('memo-composer-input')),
        findsOneWidget,
      );
      for (final entry in beforeRects.entries) {
        final restoredRect = tester.getRect(
          find.byKey(ValueKey('memo-bubble-${entry.key}')),
        );
        expect(
          (restoredRect.height - entry.value.height).abs(),
          lessThan(0.5),
        );
        expect(
          (restoredRect.top - entry.value.top).abs(),
          lessThan(2.0),
        );
      }
    },
  );

  testWidgets(
    'Portrait Settings opens as adaptive bottom sheet and closes cleanly',
    (tester) async {
      setPortraitPhone(tester);
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() => tester.runAsync(harness.dispose));

      await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Settings'));
      await tester.pumpAndSettle();

      expect(find.byType(DraggableScrollableSheet), findsOneWidget);
      expect(find.byType(AlertDialog), findsNothing);
      expect(find.text('Language'), findsOneWidget);
      expect(find.text('Theme'), findsOneWidget);
      expect(find.text('Gestures'), findsOneWidget);

      await tester.tap(
        find.descendant(
          of: find.byType(DraggableScrollableSheet),
          matching: find.byTooltip('Close'),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(DraggableScrollableSheet), findsNothing);
    },
  );

  testWidgets(
    'Rotating between portrait and wide keeps search fields in sync',
    (tester) async {
      setPortraitPhone(tester);
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() => tester.runAsync(harness.dispose));
      await tester.runAsync(() => seedDocuments(harness, 2));

      await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
      await tester.pumpAndSettle();

      final sharedField = find.descendant(
        of: find.byKey(const ValueKey('home-shared-search-bar')),
        matching: find.byType(TextField),
      );
      await tester.enterText(sharedField, 'Note');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(harness.workspace.query, 'Note');

      tester.view.physicalSize = const Size(1280, 900);
      await tester.pumpAndSettle();
      final localField = find.descendant(
        of: find.byType(LibraryScreen),
        matching: find.byType(TextField),
      );
      expect(localField, findsWidgets);
      expect(
        tester.widget<TextField>(localField.first).controller!.text,
        'Note',
      );

      await tester.enterText(localField.first, 'Note 1');
      await tester.pump(const Duration(milliseconds: 350));
      await tester.pumpAndSettle();
      expect(harness.workspace.query, 'Note 1');

      tester.view.physicalSize = const Size(412, 915);
      await tester.pumpAndSettle();
      final sharedAgain = find.descendant(
        of: find.byKey(const ValueKey('home-shared-search-bar')),
        matching: find.byType(TextField),
      );
      expect(
        tester.widget<TextField>(sharedAgain).controller!.text,
        'Note 1',
      );
    },
  );

  testWidgets(
    'Opening Memo tab with 120 memos lazily builds only bottom viewport slice and skips MarkdownBody for plain text',
    (tester) async {
      tester.view.physicalSize = const Size(1138, 711);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() => tester.runAsync(harness.dispose));
      await tester.runAsync(() async {
        for (var i = 1; i <= 120; i++) {
          harness.workspace.repository.createMemo(
            basicMarkdown: 'Plain memo item $i',
          );
        }
      });

      await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Memos'));
      await tester.pumpAndSettle();

      final memos = harness.workspace.memoController.memos;
      expect(memos.length, 120);
      // Latest memo is immediately visible at the bottom without laying out
      // all 120 memos in a single frame!
      expect(find.text('Plain memo item 120'), findsOneWidget);
      var builtCount = 0;
      for (final m in memos) {
        if (find.byKey(ValueKey('memo-bubble-${m.id}')).evaluate().isNotEmpty) {
          builtCount++;
        }
      }
      expect(builtCount, greaterThan(0));
      expect(builtCount, lessThan(28));
      // Plain text memos bypass MarkdownBody AST parsing completely.
      expect(find.byType(MarkdownBody), findsNothing);
    },
  );

  testWidgets(
    'Tablet portrait grid shows Hero Spotlight for updated/opened sort, hides in list/phone/title sort, and animates >8 cards',
    (tester) async {
      tester.view.physicalSize = const Size(711, 1138);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() => tester.runAsync(harness.dispose));
      await tester.runAsync(() async {
        for (var i = 1; i <= 14; i++) {
          harness.workspace.repository.createDocument(
            title: 'Portrait Doc $i',
            kind: DocumentKind.paged,
          );
        }
        await harness.workspace.refresh();
      });

      await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
      await tester.pump();
      // During the initial entrance wave on 711x1138 portrait tablet, cards
      // beyond index 8 (e.g. 10+ visible cards) must also receive FadeTransition
      // entrance animations instead of popping in statically at index >= 8.
      final entranceFades = find.descendant(
        of: find.byType(LibraryScreen),
        matching: find.byType(FadeTransition),
      );
      expect(entranceFades.evaluate().length, greaterThan(8));

      await tester.pumpAndSettle();

      // Tablet portrait grid (>= 600dp) shows Hero Spotlight by default.
      expect(find.byKey(const ValueKey('library-hero-spotlight')), findsOneWidget);

      // List view hides Hero Spotlight.
      await tester.tap(find.byKey(const ValueKey('library-view-toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('library-hero-spotlight')), findsNothing);

      // Back to grid restores Hero Spotlight.
      await tester.tap(find.byKey(const ValueKey('library-view-toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('library-hero-spotlight')), findsOneWidget);

      // Sorting by title hides Hero Spotlight.
      await tester.runAsync(() => harness.workspace.setSort(LibrarySort.title));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('library-hero-spotlight')), findsNothing);

      // Restoring updated sort restores Hero Spotlight on tablet portrait.
      await tester.runAsync(() => harness.workspace.setSort(LibrarySort.updated));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('library-hero-spotlight')), findsOneWidget);

      // Narrow phone portrait (< 600dp) hides Hero Spotlight.
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('library-hero-spotlight')), findsNothing);
    },
  );
}
