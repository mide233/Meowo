import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/memo/memo_screen.dart';
import 'package:meowo/features/study/focus_timer.dart';
import 'package:meowo/l10n/generated/app_localizations.dart';

import 'test_helpers.dart';

Widget _wrapApp(Widget child) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  group('Sprint 8 Study Tape, Focus Timer & Memo Resurface', () {
    test('Study Tape persists through C++ core and peels/covers ephemerally without dirtying document', () async {
      final harness = await createHarness();
      addTearDown(harness.dispose);
      await harness.workspace.createDocument(
        title: 'Tape Study',
        kind: DocumentKind.paged,
      );
      final controller = harness.workspace.activeTab!;

      controller.addStroke(
        const [Offset(100, 120), Offset(260, 120)],
        const [1.0, 1.0],
        false,
        brush: BrushKind.tape,
      );
      await controller.flush();
      expect(controller.hasUnsavedChanges, isFalse);
      expect(controller.pageHasTapeStrokes, isTrue);
      expect(controller.allPageTapeRevealed, isFalse);

      // Tap middle of tape strip -> reveals without dirtying document
      expect(controller.tryToggleTapeAt(const Offset(180, 120)), isTrue);
      expect(controller.allPageTapeRevealed, isTrue);
      expect(controller.hasUnsavedChanges, isFalse);

      // Toggle all tape back to covered
      controller.toggleAllTapeVisibility();
      expect(controller.allPageTapeRevealed, isFalse);
      expect(controller.hasUnsavedChanges, isFalse);

      // Reload from disk to confirm C++ document_store persisted BrushKind.tape!
      final docId = controller.documentId;
      final reopened = harness.repository.openDocument(docId);
      final page = harness.repository.getPage(docId, pageId: reopened.pages.first.id);
      final stroke = page.layers.first.elements.whereType<StrokeElement>().single;
      expect(stroke.brush, BrushKind.tape);
    });

    testWidgets('FocusTimerController counts down and FocusTimerPill updates cleanly', (tester) async {
      final timer = FocusTimerController(clock: tester.binding.clock.now);
      addTearDown(timer.dispose);

      await tester.pumpWidget(_wrapApp(Center(child: FocusTimerPill(timer: timer))));
      expect(find.byKey(const ValueKey('focus-timer-btn')), findsOneWidget);

      timer.selectPresetMinutes(5);
      expect(timer.formattedTime, '05:00');
      timer.start();
      await tester.pump(const Duration(seconds: 2));
      expect(timer.remainingSeconds, 298);
      expect(find.byKey(const ValueKey('focus-timer-active-pill')), findsOneWidget);
      expect(find.text('04:58'), findsOneWidget);

      timer.pause();
      await tester.pump(const Duration(seconds: 2));
      expect(timer.remainingSeconds, 298);

      timer.reset();
      await tester.pump();
      expect(timer.formattedTime, '05:00');
      expect(find.byKey(const ValueKey('focus-timer-btn')), findsOneWidget);
    });

    testWidgets('MemoScreen shows Rediscover resurface card with >=3 memos and supports shuffle & dismiss', (tester) async {
      final harness = await tester.runAsync(createHarness);
      addTearDown(() async {
        await tester.runAsync(harness!.dispose);
      });
      await tester.runAsync(() async {
        harness!.repository.createMemo(basicMarkdown: 'First insight about calculus');
        harness.repository.createMemo(basicMarkdown: 'Second insight about optics');
        harness.repository.createMemo(basicMarkdown: 'Third insight about algorithms');
      });

      await tester.pumpWidget(
        _wrapApp(MemoScreen(workspace: harness!.workspace)),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('memo-rediscover-card')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('memo-rediscover-shuffle')));
      await tester.pump();
      expect(find.byKey(const ValueKey('memo-rediscover-card')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('memo-rediscover-close')));
      await tester.pump();
      expect(find.byKey(const ValueKey('memo-rediscover-card')), findsNothing);
    });
  });
}
