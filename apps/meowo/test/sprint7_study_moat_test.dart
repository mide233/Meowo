import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/math_box_painter.dart';
import 'package:meowo/features/study/study_review_screen.dart';
import 'package:meowo/l10n/generated/app_localizations.dart';

import 'test_helpers.dart';

Widget _wrapApp(Widget child) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: child,
  );
}

void main() {
  group('Sprint 7 SM-2 Flashcards & Study Activity Heatmap', () {
    test('Repository SM-2 lifecycle, deck filtering, SourceRef & heatmap work end-to-end', () async {
      final harness = await createHarness();
      addTearDown(harness.dispose);
      final repo = harness.repository;

      final opened = repo.createDocument(title: 'Quantum Mechanics', kind: DocumentKind.paged);
      final ref = SourceRef(
        documentId: opened.document.id,
        documentTitle: 'Quantum Mechanics',
        pageIndex: 2,
        excerpt: 'Schrodinger equation',
      );
      final card = repo.createFlashcard(
        frontMarkdown: 'Write the time-dependent Schrodinger equation',
        backMarkdown: r'$$i\hbar\frac{\partial \psi}{\partial t} = \hat{H}\psi$$',
        deck: 'Physics',
        sourceRef: ref,
      );
      expect(card.deck, 'Physics');
      expect(card.repetitions, 0);
      expect(card.previewIntervalLabel(1), '10m');
      expect(card.previewIntervalLabel(3), '1d');
      expect(card.previewIntervalLabel(4), '4d');
      expect(card.sourceRef?.documentId, opened.document.id);

      final listed = repo.listFlashcards(deck: 'Physics', dueOnly: true);
      expect(listed.flashcards.length, 1);
      expect(listed.dueCount, 1);
      expect(listed.decks.single.deck, 'Physics');

      const t0 = 1767225600000;
      final reviewed = repo.reviewFlashcard(card.id, 3, nowMs: t0);
      expect(reviewed.flashcard.intervalDays, 1);
      expect(reviewed.flashcard.repetitions, 1);
      expect(reviewed.dueCount, 0);

      final heatmap = repo.getStudyHeatmap(days: 84, nowMs: t0);
      expect(heatmap.days.length, 84);
      expect(heatmap.totalReviews, 1);
      expect(heatmap.streakDays, greaterThanOrEqualTo(1));
      expect(heatmap.totalFlashcards, 1);
    });

    testWidgets('StudyReviewScreen renders 12-week heatmap, 2D LaTeX flip card, and SM-2 rating flow', (tester) async {
      final harness = await tester.runAsync(createHarness);
      addTearDown(() async {
        await tester.runAsync(harness!.dispose);
      });
      await tester.runAsync(() async {
        harness!.repository.createFlashcard(
          frontMarkdown: 'Quadratic formula?',
          backMarkdown: r'$$\frac{-b \pm \sqrt{b^2 - 4ac}}{2a}$$',
          deck: 'Algebra',
        );
      });

      await tester.pumpWidget(
        _wrapApp(StudyReviewScreen(workspace: harness!.workspace)),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('study-heatmap-card')), findsOneWidget);
      expect(find.text('Quadratic formula?'), findsOneWidget);
      expect(find.byKey(const ValueKey('study-show-answer-btn')), findsOneWidget);

      // Reveal back & verify native 2D LaTeX MathBoxWidget renders
      await tester.tap(find.byKey(const ValueKey('study-show-answer-btn')));
      await tester.pumpAndSettle();
      expect(find.byType(MathBoxWidget), findsOneWidget);
      expect(find.byKey(const ValueKey('study-rate-3')), findsOneWidget);

      // Rate Good -> queue becomes caught up
      await tester.tap(find.byKey(const ValueKey('study-rate-3')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('study-empty-state')), findsOneWidget);
    });

    test('Sprint 6-7 audit regressions: rotation epsilon, SM-2 3650d preview cap', () {
      expect(normalizeElementRotation(-1e-16), 0.0);
      expect(normalizeElementRotation(360.0), 0.0);
      expect(normalizeElementRotation(-90.0), 270.0);
      const hugeCard = FlashcardModel(
        id: 'c1',
        frontMarkdown: 'Q',
        backMarkdown: 'A',
        ease: 3.5,
        intervalDays: 3000,
        repetitions: 10,
        dueAt: 0,
        createdAt: 0,
        updatedAt: 0,
      );
      expect(hugeCard.previewIntervalLabel(4), '10.0y');
    });
  });
}
