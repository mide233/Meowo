import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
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

  double searchBarHeight(WidgetTester tester) {
    final searchFinder = find.byKey(const ValueKey('home-shared-search-bar'));
    final clipFinder = find.ancestor(
      of: searchFinder,
      matching: find.byType(ClipRect),
    );
    return tester.getSize(clipFinder.first).height;
  }

  testWidgets(
    'Portrait Library extends behind floating nav bar while To Do and Memo sit above it',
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
      expect(todoRect.bottom, lessThanOrEqualTo(navRect.top + 0.5));

      await tester.tap(find.text('Memos'));
      await tester.pumpAndSettle();
      final memoRect = tester.getRect(find.byType(MemoScreen));
      expect(memoRect.bottom, lessThanOrEqualTo(navRect.top + 0.5));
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

      final initialHeight = searchBarHeight(tester);
      expect(initialHeight, greaterThan(40.0));

      final scrollView = find.descendant(
        of: find.byType(LibraryScreen),
        matching: find.byType(CustomScrollView),
      );
      expect(scrollView, findsOneWidget);

      await tester.drag(scrollView, const Offset(0, -260));
      await tester.pumpAndSettle();
      expect(searchBarHeight(tester), lessThan(1.0));

      await tester.drag(scrollView, const Offset(0, 200));
      await tester.pumpAndSettle();
      expect(searchBarHeight(tester), closeTo(initialHeight, 1.0));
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

      final initialHeight = searchBarHeight(tester);
      final scrollView = find.descendant(
        of: find.byType(LibraryScreen),
        matching: find.byType(CustomScrollView),
      );
      await tester.drag(scrollView, const Offset(0, -260));
      await tester.pumpAndSettle();
      expect(searchBarHeight(tester), lessThan(1.0));

      await tester.tap(find.text('To Do'));
      await tester.pumpAndSettle();
      expect(searchBarHeight(tester), closeTo(initialHeight, 1.0));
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

      final initialHeight = searchBarHeight(tester);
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
      expect(searchBarHeight(tester), closeTo(initialHeight, 1.0));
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

      final initialHeight = searchBarHeight(tester);
      final horizontalList = find.descendant(
        of: find.byType(TodoScreen),
        matching: find.byWidgetPredicate(
          (w) => w is ListView && w.scrollDirection == Axis.horizontal,
        ),
      );
      expect(horizontalList, findsOneWidget);

      await tester.drag(horizontalList, const Offset(-200, 0));
      await tester.pumpAndSettle();
      expect(searchBarHeight(tester), closeTo(initialHeight, 1.0));
    },
  );
}
