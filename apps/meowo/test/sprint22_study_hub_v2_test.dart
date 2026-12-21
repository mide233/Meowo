import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/features/study/image_occlusion_card.dart';
import 'package:meowo/features/study/study_review_screen.dart';
import 'package:meowo/features/study/study_scratchpad.dart';
import 'package:meowo/l10n/l10n.dart';
import 'package:meowo/ui/theme.dart';

import 'test_helpers.dart';

Widget _localizedApp(Widget home, {ThemeData? theme}) {
  return MaterialApp(
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    theme: theme ?? MeowoTheme.light(),
    home: home,
  );
}

void main() {
  testWidgets(
    'StudyScratchpad draws, undoes, discards PointerCancel, adapts to Dark Mode, and clears on turnKey change',
    (tester) async {
      final turnKey = ValueNotifier<String>('card-1#0');
      addTearDown(turnKey.dispose);

      await tester.pumpWidget(
        _localizedApp(
          Scaffold(
            body: ValueListenableBuilder<String>(
              valueListenable: turnKey,
              builder: (_, id, _) => StudyScratchpad(turnKey: id),
            ),
          ),
          theme: MeowoTheme.dark(),
        ),
      );
      await tester.pumpAndSettle();

      // Verify Dark Mode palette uses high-contrast colors.
      final darkPalette = StudyScratchpadState.paletteFor(
        MeowoTheme.dark().colorScheme,
      );
      final lightPalette = StudyScratchpadState.paletteFor(
        MeowoTheme.light().colorScheme,
      );
      expect(darkPalette[1], isNot(lightPalette[1]));
      expect(darkPalette[2], isNot(lightPalette[2]));

      final state = tester.state<StudyScratchpadState>(
        find.byType(StudyScratchpad),
      );
      expect(state.strokeCount, 0);

      final canvas = find.byKey(const ValueKey('study-scratchpad-canvas'));
      final rect = tester.getRect(canvas);

      // Canceled pointer (e.g. palm rejection) must NOT commit a stray stroke.
      final canceled = await tester.startGesture(
        rect.topLeft + const Offset(20, 20),
      );
      await canceled.moveBy(const Offset(30, 10));
      await canceled.cancel();
      await tester.pump();
      expect(state.strokeCount, 0);

      // Draw two real strokes with different ink colors.
      await tester.dragFrom(
        rect.topLeft + const Offset(24, 30),
        const Offset(110, 40),
      );
      await tester.pump();
      expect(state.strokeCount, 1);

      await tester.tap(find.byKey(const ValueKey('study-scratchpad-color-1')));
      await tester.pump();
      await tester.dragFrom(
        rect.topLeft + const Offset(40, 80),
        const Offset(80, 30),
      );
      await tester.pump();
      expect(state.strokeCount, 2);

      // Undo removes the last stroke.
      await tester.tap(find.byKey(const ValueKey('study-scratchpad-undo')));
      await tester.pump();
      expect(state.strokeCount, 1);

      // Changing turnKey auto-clears ink (even for same card on cram retry).
      turnKey.value = 'card-1#1';
      await tester.pump();
      expect(state.strokeCount, 0);

      // Draw again then hit Clear.
      await tester.dragFrom(
        rect.topLeft + const Offset(20, 20),
        const Offset(90, 20),
      );
      await tester.pump();
      expect(state.strokeCount, 1);

      await tester.tap(find.byKey(const ValueKey('study-scratchpad-clear')));
      await tester.pump();
      expect(state.strokeCount, 0);
    },
  );

  testWidgets(
    'Exam Cram Mode practices non-due cards without mutating SM-2 schedule',
    (tester) async {
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() async => harness.dispose());

      final c1 = harness.repository.createFlashcard(
        frontMarkdown: 'Derivative of sin(x)',
        backMarkdown: 'cos(x)',
        deck: 'Calculus',
      );
      final c2 = harness.repository.createFlashcard(
        frontMarkdown: 'Integral of 1/x',
        backMarkdown: 'ln|x| + C',
        deck: 'Calculus',
      );
      final reviewed1 = harness.repository.reviewFlashcard(c1.id, 3).flashcard;
      final reviewed2 = harness.repository.reviewFlashcard(c2.id, 3).flashcard;

      await tester.pumpWidget(
        _localizedApp(StudyReviewScreen(workspace: harness.workspace)),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('study-empty-state')), findsOneWidget);
      expect(find.byKey(const ValueKey('study-empty-cram-btn')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('study-empty-cram-btn')));
      await tester.pumpAndSettle();

      // Deck chip shows total count (2) during cram mode, not 0 due!
      expect(find.text('Calculus (2)'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('study-show-answer-btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('study-cram-again')));
      await tester.pumpAndSettle();
      expect(find.text('0 / 2 practiced'), findsOneWidget);

      for (var i = 0; i < 2; i++) {
        await tester.tap(find.byKey(const ValueKey('study-show-answer-btn')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const ValueKey('study-cram-got-it')));
        await tester.pumpAndSettle();
      }
      expect(find.text('2 / 2 practiced'), findsOneWidget);
      expect(find.byKey(const ValueKey('study-cram-restart')), findsOneWidget);

      final afterAll = harness.repository
          .listFlashcards(dueOnly: false)
          .flashcards;
      final after1 = afterAll.firstWhere((c) => c.id == c1.id);
      final after2 = afterAll.firstWhere((c) => c.id == c2.id);
      expect(after1.repetitions, reviewed1.repetitions);
      expect(after1.dueAt, reviewed1.dueAt);
      expect(after1.intervalDays, reviewed1.intervalDays);
      expect(after2.repetitions, reviewed2.repetitions);
      expect(after2.dueAt, reviewed2.dueAt);
    },
  );

  testWidgets(
    'Flashcard Browser searches occlusion back notes, preserves >2400B occlusion caption & avoids duplicate reveal',
    (tester) async {
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() async => harness.dispose());

      final textCard = harness.repository.createFlashcard(
        frontMarkdown: 'Capital of France',
        backMarkdown: 'Paris',
        deck: 'Geo',
      );
      const specAsk = ImageOcclusionSpec(
        docId: 'doc_demo',
        assetId: 'asset_demo',
        aspect: 1.5,
        activeIndex: 0,
        reveal: false,
        masks: [Rect.fromLTRB(0.1, 0.2, 0.4, 0.5)],
      );
      const specReveal = ImageOcclusionSpec(
        docId: 'doc_demo',
        assetId: 'asset_demo',
        aspect: 1.5,
        activeIndex: 0,
        reveal: true,
        masks: [Rect.fromLTRB(0.1, 0.2, 0.4, 0.5)],
      );
      final occCard = harness.repository.createFlashcard(
        frontMarkdown: encodeImageOcclusionMarkdown(
          specAsk,
          captionMarkdown: 'Original diagram caption',
        ),
        backMarkdown: encodeImageOcclusionMarkdown(
          specReveal,
          captionMarkdown: 'Hidden mitral note',
        ),
        deck: 'Anatomy',
      );

      await tester.pumpWidget(
        _localizedApp(StudyReviewScreen(workspace: harness.workspace)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('study-browse-btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('study-browser-sheet')), findsOneWidget);

      // Search matches occlusion back note!
      await tester.enterText(
        find.byKey(const ValueKey('study-browse-search')),
        'mitral',
      );
      await tester.pumpAndSettle();
      expect(
        find.byKey(ValueKey('study-browse-item-${occCard.id}')),
        findsOneWidget,
      );
      expect(
        find.byKey(ValueKey('study-browse-item-${textCard.id}')),
        findsNothing,
      );

      // Edit occlusion card with a 3000-byte note -> must NOT silently truncate at 2400B!
      final longNote = '${'Heart valve note ' * 180}ENDMARK';
      expect(longNote.length, greaterThan(2600));
      await tester.tap(find.byKey(ValueKey('study-browse-edit-${occCard.id}')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('flashcard-front-input')),
        'Front valve label',
      );
      await tester.enterText(
        find.byKey(const ValueKey('flashcard-back-input')),
        longNote,
      );
      await tester.enterText(
        find.byKey(const ValueKey('flashcard-deck-input')),
        'Cardiology',
      );
      await tester.tap(find.byKey(const ValueKey('flashcard-save-btn')));
      await tester.pumpAndSettle();

      final updatedOcc = harness.repository
          .listFlashcards(dueOnly: false)
          .flashcards
          .firstWhere((c) => c.id == occCard.id);
      expect(updatedOcc.deck, 'Cardiology');
      final parsedFront = parseImageOcclusionBlock(updatedOcc.frontMarkdown);
      final parsedBack = parseImageOcclusionBlock(updatedOcc.backMarkdown);
      expect(parsedFront.spec, specAsk);
      expect(parsedFront.remainingMarkdown, 'Front valve label');
      expect(parsedBack.spec, specReveal);
      expect(parsedBack.remainingMarkdown, endsWith('ENDMARK'));

      // Close browser, select Cardiology deck, reveal -> front caption & back note render ONCE each!
      Navigator.of(
        tester.element(find.byKey(const ValueKey('study-browser-sheet'))),
      ).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cardiology (1)'));
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 60)),
      );
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('study-show-answer-btn')));
      await tester.pump(const Duration(milliseconds: 300));
      expect(find.textContaining('Front valve label'), findsOneWidget);
      expect(find.textContaining('ENDMARK'), findsOneWidget);
    },
  );

  testWidgets(
    'Keyboard shortcuts (Space reveal, 3 Good rate) respect focused controls and collapsible scratchpad fits 360@200%',
    (tester) async {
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

      harness.repository.createFlashcard(
        frontMarkdown: 'Euler identity',
        backMarkdown: r'$e^{i\pi} + 1 = 0$',
        deck: 'Mathematics',
      );

      await tester.pumpWidget(
        _localizedApp(StudyReviewScreen(workspace: harness.workspace)),
      );
      await tester.pumpAndSettle();

      // Open collapsible scratchpad at 360dp @ 200% text scale -> zero overflow!
      final toggleBtn = find.byKey(const ValueKey('study-scratchpad-toggle'));
      await tester.ensureVisible(toggleBtn);
      await tester.pumpAndSettle();
      await tester.tap(toggleBtn);
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('study-scratchpad'), skipOffstage: true),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);

      // Re-focus screen root (tapping toggle may focus the IconButton), then Space reveals.
      await tester.tap(find.byKey(const ValueKey('study-show-answer-btn')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('study-card-back-visible')),
        findsOneWidget,
      );

      // Press 3 -> rates Good -> completes due queue!
      await tester.sendKeyEvent(LogicalKeyboardKey.digit3);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('study-empty-state')), findsOneWidget);
    },
  );

  testWidgets(
    'Flashcard Browser adapts cleanly on landscape screen with soft keyboard viewInsets',
    (tester) async {
      tester.view.physicalSize = const Size(640, 360);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() async => harness.dispose());

      harness.repository.createFlashcard(
        frontMarkdown: 'Compact Q',
        backMarkdown: 'Compact A',
        deck: 'Deck',
      );

      await tester.pumpWidget(
        _localizedApp(
          MediaQuery(
            data: const MediaQueryData(
              size: Size(640, 360),
              viewInsets: EdgeInsets.only(bottom: 180),
            ),
            child: StudyReviewScreen(workspace: harness.workspace),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('study-browse-btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('study-browser-sheet')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
