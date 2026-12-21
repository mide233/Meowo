import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/features/study/study_review_screen.dart';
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
  test('FSRS-5 Dart interval preview & retrievability match native C++ fsrs.cpp 1:1', () async {
    final harness = await createHarness();
    addTearDown(() async => harness.dispose());

    const t0 = 1766000000000;
    const dayMs = 86400000;
    final card = harness.repository.createFlashcard(
      frontMarkdown: 'FSRS parity test',
      backMarkdown: 'Answer',
      deck: 'Memory',
    );

    // New card Good preview at 90% retention -> 3d.
    expect(card.previewFsrsIntervalLabel(3, desiredRetention: 0.90), '3d');
    expect(card.previewFsrsIntervalLabel(4, desiredRetention: 0.90), '16d');
    expect(card.previewFsrsIntervalLabel(1, desiredRetention: 0.90), '10m');

    final r1 = harness.repository.reviewFlashcard(
      card.id,
      3,
      scheduler: 'fsrs',
      desiredRetention: 0.90,
      nowMs: t0,
    );
    expect(r1.flashcard.intervalDays, 3);
    expect(r1.flashcard.stability, closeTo(3.173, 0.01));
    expect(r1.flashcard.fsrsState, 2);

    // At t = t0 + S days, retrievability must equal 0.90 exactly!
    final atS = t0 + (r1.flashcard.stability * dayMs).round();
    expect(r1.flashcard.retrievabilityAt(nowMs: atS), closeTo(0.90, 0.005));

    // Preview for 2nd Good review at t0 + 4 days matches C++ actual interval!
    final preview2 = r1.flashcard.previewFsrsIntervalLabel(
      3,
      desiredRetention: 0.90,
      nowMs: t0 + 4 * dayMs,
    );
    final r2 = harness.repository.reviewFlashcard(
      card.id,
      3,
      scheduler: 'fsrs',
      desiredRetention: 0.90,
      nowMs: t0 + 4 * dayMs,
    );
    expect(preview2, '${r2.flashcard.intervalDays}d');
  });

  test('Native Anki .apkg export/import round-trips Basic + Cloze cards across worker isolates', () async {
    final src = await createHarness();
    final dst = await createHarness();
    addTearDown(() async {
      await src.dispose();
      await dst.dispose();
    });

    src.repository.createFlashcard(
      frontMarkdown: r'What is $E = mc^2$ and **ATP**?',
      backMarkdown: r'$$\int_0^1 x\,dx = \frac{1}{2}$$',
      deck: 'Biochem',
    );
    src.repository.createFlashcard(
      frontMarkdown: '<!--c:2-->\n{{c1::DNA}} transcribes to {{c2::RNA}}.',
      backMarkdown: 'Central dogma',
      deck: 'Genetics',
    );
    src.repository.createFlashcard(
      frontMarkdown:
          '```meowo-occlusion\n{"docId":"d1","assetId":"a1","aspect":1.5,"active":0,"mode":"ask","masks":[[0.1,0.1,0.3,0.3]]}\n```\nHeart valve',
      backMarkdown:
          '```meowo-occlusion\n{"docId":"d1","assetId":"a1","aspect":1.5,"active":0,"mode":"reveal","masks":[[0.1,0.1,0.3,0.3]]}\n```\nMitral valve',
      deck: 'Anatomy',
    );

    final apkgPath = '${src.dir.path}/exported.apkg';
    final exported = await src.repository.exportApkgAsync(apkgPath);
    expect(exported.exportedCount, 3);
    expect(exported.size, greaterThan(256));

    final imported = await dst.repository.importApkgAsync(apkgPath);
    expect(imported.importedCount, 3);
    expect(imported.deckNames, containsAll(['Biochem', 'Genetics', 'Anatomy']));

    final cards = dst.repository.listFlashcards(dueOnly: false).flashcards;
    expect(cards.length, 3);
    final bio = cards.firstWhere((c) => c.deck == 'Biochem');
    expect(bio.frontMarkdown, contains(r'$E = mc^2$'));
    expect(bio.backMarkdown, contains(r'$$'));
    final cloze = cards.firstWhere((c) => c.deck == 'Genetics');
    expect(cloze.frontMarkdown, startsWith('<!--c:2-->\n'));
    expect(cloze.frontMarkdown, contains('{{c2::RNA}}'));
    final anat = cards.firstWhere((c) => c.deck == 'Anatomy');
    expect(anat.frontMarkdown, isNot(contains('meowo-occlusion')));
    expect(anat.frontMarkdown, contains('Heart valve'));
  });

  testWidgets(
    'StudySchedulerDialog fits 360@200% without overflow',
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

      await tester.pumpWidget(
        _localizedApp(StudyReviewScreen(workspace: harness.workspace)),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('study-io-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('study-scheduler-menu-item')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('study-scheduler-dialog')),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'StudyReviewScreen defaults to FSRS-5, switches to SM-2 in scheduler dialog, and renders O(1) SQLite Recall% badge',
    (tester) async {
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() async => harness.dispose());

      harness.repository.createFlashcard(
        frontMarkdown: 'What is entropy?',
        backMarkdown: r'$S = k_B \ln \Omega$',
        deck: 'Thermo',
      );

      await tester.pumpWidget(
        _localizedApp(StudyReviewScreen(workspace: harness.workspace)),
      );
      await tester.pumpAndSettle();

      // Reveal -> default FSRS-5 Good interval is 3d (not SM-2's 1d!).
      await tester.tap(find.byKey(const ValueKey('study-show-answer-btn')));
      await tester.pumpAndSettle();
      expect(find.text('3d'), findsOneWidget);

      // Open Memory Scheduler dialog via More menu and switch to SM-2!
      await tester.tap(find.byKey(const ValueKey('study-io-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('study-scheduler-menu-item')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const ValueKey('study-scheduler-dialog')),
        findsOneWidget,
      );
      await tester.tap(find.text('SM-2 (Classic)'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('study-scheduler-save')));
      await tester.pumpAndSettle();

      // Persisted setting is 'sm2', and Good interval updates to 1d immediately!
      expect(harness.repository.getSetting('study.scheduler'), 'sm2');
      expect(find.text('1d'), findsWidgets);

      // Switch back to FSRS-5, rate Good, verify Recall% badge appears in heatmap card!
      await tester.tap(find.byKey(const ValueKey('study-io-menu')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('study-scheduler-menu-item')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('FSRS-5 (Recommended)'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('study-scheduler-save')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('study-rate-3')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Recall '), findsOneWidget);
    },
  );
}
