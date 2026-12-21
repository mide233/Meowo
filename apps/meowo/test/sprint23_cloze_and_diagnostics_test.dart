import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/study/cloze_card.dart';
import 'package:meowo/features/study/image_occlusion_card.dart';
import 'package:meowo/features/study/study_diagnostics.dart';
import 'package:meowo/features/study/study_review_screen.dart';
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

FlashcardModel _fakeCard({
  required String id,
  required double ease,
  required int intervalDays,
  required int repetitions,
  required int dueAt,
}) {
  return FlashcardModel(
    id: id,
    frontMarkdown: 'Q $id',
    backMarkdown: 'A $id',
    deck: 'Test',
    ease: ease,
    intervalDays: intervalDays,
    repetitions: repetitions,
    dueAt: dueAt,
    createdAt: 0,
    updatedAt: 0,
  );
}

void main() {
  group('Sprint 23 Cloze Engine pure parser & composer', () {
    test('parses nested LaTeX braces, hints, and <!--c:N--> active markers cleanly', () {
      const src =
          '<!--c:2-->\nEuler formula: {{c1::\$e^{i\\pi} + 1 = 0\$::identity}} '
          'links {{c2::\$\\frac{a}{b}\$::fraction}} and C++ {{c2::`std::vector`}}.';
      final parsed = parseClozeMarkdown(src);
      expect(parsed.hasCloze, isTrue);
      expect(parsed.activeIndex, 2);
      expect(parsed.distinctIndices, [1, 2]);
      expect(parsed.activeBlanks.length, 2);
      expect(parsed.activeBlanks[0].answer, r'$\frac{a}{b}$');
      expect(parsed.activeBlanks[0].hint, 'fraction');
      expect(parsed.activeBlanks[1].answer, '`std::vector`');
      expect(parsed.activeBlanks[1].hint, isNull);

      final summary = summarizeFlashcardFace(src, '');
      expect(summary.isOcclusion, isFalse);
      expect(summary.title, isNot(contains('<!--c:2-->')));
      expect(summary.title, contains(r'$e^{i\pi} + 1 = 0$'));
      expect(summary.title, contains('[fraction]'));
      expect(summary.title, contains('[…]'));
    });

    test(r'protects fenced code, inline backticks, currency $, display math, and escapes :: in formatClozeDeletion', () {
      // Code blocks & inline backticks must not be parsed as Cloze.
      const codeDoc = 'Use `{{c1::literal}}` or:\n```\n{{c1::code}}\n```';
      expect(parseClozeMarkdown(codeDoc).hasCloze, isFalse);

      // formatClozeDeletion escapes :: cleanly so C++ std::vector does not become hint!
      final formatted = formatClozeDeletion('std::vector');
      final parsedCpp = parseClozeMarkdown('Container: $formatted');
      expect(parsedCpp.hasCloze, isTrue);
      expect(parsedCpp.activeBlanks.single.answer, 'std::vector');
      expect(parsedCpp.activeBlanks.single.hint, isNull);

      // Currency $5 must not swallow ::hint, and display math $$a :: b$$ must not split.
      final parsedCurrency = parseClozeMarkdown(
        r'Item {{c1::costs $5::price}} and {{c1::$$a :: b$$}} and {{c1::`{`}}.',
      );
      expect(parsedCurrency.activeBlanks.length, 3);
      expect(parsedCurrency.activeBlanks[0].answer, r'costs $5');
      expect(parsedCurrency.activeBlanks[0].hint, 'price');
      expect(parsedCurrency.activeBlanks[1].answer, r'$$a :: b$$');
      expect(parsedCurrency.activeBlanks[1].hint, isNull);
      expect(parsedCurrency.activeBlanks[2].answer, '`{`');
    });

    test('wrapSelectionWithCloze auto-increments c1 -> c2 -> c3 and expandMultiClozeCards splits cards', () {
      var val = const TextEditingValue(
        text: 'The mitochondria produces ATP.',
        selection: TextSelection(baseOffset: 4, extentOffset: 16),
      );
      val = wrapSelectionWithCloze(val);
      expect(val.text, 'The {{c1::mitochondria}} produces ATP.');

      final atpStart = val.text.indexOf('ATP');
      val = val.copyWith(
        selection: TextSelection(baseOffset: atpStart, extentOffset: atpStart + 3),
      );
      val = wrapSelectionWithCloze(val);
      expect(val.text, 'The {{c1::mitochondria}} produces {{c2::ATP}}.');

      final expanded = expandMultiClozeCards(val.text, '');
      expect(expanded.length, 2);
      expect(expanded[0].front, startsWith('<!--c:1-->\n'));
      expect(expanded[0].back, 'mitochondria');
      expect(expanded[1].front, startsWith('<!--c:2-->\n'));
      expect(expanded[1].back, 'ATP');
    });
  });

  group('Sprint 23 Smart Retention Diagnostics & Targeted Cram', () {
    test('computes mastery tiers, 7-day due forecast, and weakest/dueSoon queues accurately', () {
      final now = DateTime(2026, 12, 22, 10, 0).millisecondsSinceEpoch;
      const dayMs = 86400000;
      final cards = [
        _fakeCard(
          id: 'mastered',
          ease: 2.7,
          intervalDays: 30,
          repetitions: 4,
          dueAt: now + 20 * dayMs,
        ),
        _fakeCard(
          id: 'learning_day2',
          ease: 2.4,
          intervalDays: 5,
          repetitions: 2,
          dueAt: now + 2 * dayMs,
        ),
        _fakeCard(
          id: 'weak_lapsed',
          ease: 1.5,
          intervalDays: 0,
          repetitions: 0,
          dueAt: now - 1000,
        ),
      ];

      final diag = computeStudyDiagnostics(cards, nowMs: now);
      expect(diag.totalCount, 3);
      expect(diag.masteredCount, 1);
      expect(diag.learningCount, 1);
      expect(diag.newOrLapsedCount, 1);
      expect(diag.forecast7Days[0], 1); // weak_lapsed overdue/today
      expect(diag.forecast7Days[2], 1); // learning_day2 in +2d

      final weakest = buildCramQueue(cards, CramFilter.weakest, nowMs: now);
      expect(weakest.map((c) => c.id).toList(), [
        'weak_lapsed',
        'learning_day2',
        'mastered',
      ]);

      final dueSoon = buildCramQueue(cards, CramFilter.dueSoon, nowMs: now);
      expect(dueSoon.map((c) => c.id).toList(), [
        'weak_lapsed',
        'learning_day2',
      ]);
    });
  });

  testWidgets(
    'Multi-Cloze composer generates K cards, ClozeCardView peeks/reveals in-place, and Targeted Cram + Diagnostics work cleanly',
    (tester) async {
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() async => harness.dispose());

      await tester.pumpWidget(
        _localizedApp(StudyReviewScreen(workspace: harness.workspace)),
      );
      await tester.pumpAndSettle();

      // Create a 2-cloze note via the New Card dialog leaving Back empty!
      await tester.tap(find.byKey(const ValueKey('study-new-card-btn')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const ValueKey('flashcard-front-input')),
        'The {{c1::heart::organ}} pumps {{c2::blood}}.',
      );
      await tester.pumpAndSettle();
      expect(find.text('Generates 2 cloze card(s)'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('flashcard-save-btn')));
      await tester.pumpAndSettle();

      // Verify 2 distinct cards were persisted in SQLite.
      final all = harness.repository.listFlashcards(dueOnly: false).flashcards;
      expect(all.length, 2);

      // Mastery bar & 7-day forecast are rendered cleanly inside heatmap card.
      expect(find.byKey(const ValueKey('study-mastery-bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('study-forecast-chart')), findsOneWidget);

      // ClozeCardView renders active blank as [ organ ] pill, non-active c2 as 'blood'.
      expect(find.byKey(const ValueKey('cloze-card-view')), findsOneWidget);
      expect(find.text('[ organ ]'), findsOneWidget);

      // Tapping the pill peeks 'heart' in-place even before full Show Answer!
      final pill = find.byKey(const ValueKey('cloze-pill-0'));
      await tester.ensureVisible(pill);
      await tester.pumpAndSettle();
      await tester.tap(pill);
      await tester.pumpAndSettle();
      expect(find.text('heart'), findsOneWidget);

      // Full reveal keeps in-place reveal cleanly without duplicating auto-summary back box.
      await tester.tap(find.byKey(const ValueKey('study-show-answer-btn')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('study-card-back-visible')), findsNothing);

      // Rate Good on card 1 (higher ease) and Again on card 2 (lower ease).
      await tester.tap(find.byKey(const ValueKey('study-rate-4')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('study-show-answer-btn')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('study-rate-1')));
      await tester.pumpAndSettle();

      // Enter Exam Cram Mode and switch to Weakest First!
      await tester.tap(find.byKey(const ValueKey('study-cram-toggle')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('study-cram-filter-weakest')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('study-cram-filter-weakest')));
      await tester.pumpAndSettle();
      // Card 2 (rated Again -> lowest ease) is served first -> shows '[ … ]' for c2::blood!
      expect(find.text('[ … ]'), findsOneWidget);

      // Verify editing Card 2 hides raw <!--c:2--> marker and preserves c2 on save!
      await tester.tap(find.byKey(const ValueKey('study-card-edit-btn')));
      await tester.pumpAndSettle();
      final frontField = tester.widget<TextField>(
        find.byKey(const ValueKey('flashcard-front-input')),
      );
      expect(frontField.controller!.text, isNot(contains('<!--c:2-->')));
      await tester.enterText(
        find.byKey(const ValueKey('flashcard-front-input')),
        'The {{c1::heart::organ}} pumps {{c2::oxygenated blood}}.',
      );
      await tester.tap(find.byKey(const ValueKey('flashcard-save-btn')));
      await tester.pumpAndSettle();
      final updatedAll = harness.repository
          .listFlashcards(dueOnly: false)
          .flashcards;
      final editedCard = updatedAll.firstWhere(
        (c) => c.frontMarkdown.contains('oxygenated blood'),
      );
      expect(editedCard.frontMarkdown, startsWith('<!--c:2-->\n'));
      expect(editedCard.backMarkdown, 'oxygenated blood');
    },
  );

  testWidgets(
    'ClozeCardView renders inline LaTeX/Wiki-Links cleanly and clears peeks when revealed flips back to false',
    (tester) async {
      final revealed = ValueNotifier<bool>(false);
      addTearDown(revealed.dispose);
      String? tappedLink;

      final parsed = parseClozeMarkdown(
        r'See [[Physics]] for {{c1::$\frac{a}{b}$::ratio}}.',
      );

      await tester.pumpWidget(
        _localizedApp(
          Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: revealed,
              builder: (_, rev, _) => ClozeCardView(
                parsed: parsed,
                revealed: rev,
                onWikiLinkTap: (t) => tappedLink = t,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Wiki-link pill outside the blank renders cleanly and triggers callback!
      expect(find.text('→ Physics'), findsOneWidget);
      await tester.tap(find.text('→ Physics'));
      await tester.pumpAndSettle();
      expect(tappedLink, 'Physics');

      // Peek blank -> shows MathBoxWidget, then reveal=true -> reveal=false clears peek!
      await tester.tap(find.byKey(const ValueKey('cloze-pill-0')));
      await tester.pumpAndSettle();
      expect(find.text('[ ratio ]'), findsNothing);

      revealed.value = true;
      await tester.pumpAndSettle();
      revealed.value = false;
      await tester.pumpAndSettle();
      expect(find.text('[ ratio ]'), findsOneWidget);
    },
  );

  testWidgets(
    'StudyReviewScreen diagnostics and ClozeCardView fit 360@200% without overflow',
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
        frontMarkdown: 'Formula: {{c1::\$E = mc^2\$::Einstein}}',
        backMarkdown: 'Mass-energy equivalence',
        deck: 'Physics',
      );

      await tester.pumpWidget(
        _localizedApp(StudyReviewScreen(workspace: harness.workspace)),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('study-mastery-bar')), findsOneWidget);
      expect(find.byKey(const ValueKey('cloze-card-view')), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
