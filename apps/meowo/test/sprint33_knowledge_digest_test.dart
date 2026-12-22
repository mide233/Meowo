import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/study/knowledge_digest_harvester.dart';
import 'package:meowo/features/study/knowledge_digest_screen.dart';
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
  group('Sprint 33 Offline Knowledge Digest & Unified #Tag Harvester', () {
    test('extractMarkdownTags parses ASCII & CJK tags while rejecting code, URLs, hex colors, headings & #pN anchors', () {
      const sample = '''
# Chapter Title #Physics
Color harmony depends on light temperature #color-theory #物理 #study/optics and **#important**.
See [[Color Book#p78]], [Jump](#section-1), https://example.com/guide#section-2 and `#fake-code-tag`.
Math \$\$\\#S = 1\$\$ and \$\\#x\$ plus hex #FFAA00, #fff, #1F1D1B80 and numbers #2026 or #p12 are NOT tags.
```python
# not_a_tag_in_code
x = "#also_ignored"
```
Repeated #physics should deduplicate case-insensitively!
''';
      final tags = extractMarkdownTags(sample);
      expect(tags, ['Physics', 'color-theory', '物理', 'study/optics', 'important']);
    });

    test('pickDailyEchoes is deterministic per day and changes on shuffleSalt', () {
      final items = [
        for (var i = 0; i < 12; i++)
          KnowledgeDigestItem(
            id: 'item-$i',
            sourceKind: DigestSourceKind.canvasCard,
            bodyMarkdown: 'Insight #$i',
            plainPreview: 'Insight $i',
            tags: const ['study'],
            cardTint: CardTint.amber,
            sourceTitle: 'Board',
            updatedAt: i,
          ),
      ];
      final dayA = pickDailyEchoes(items, day: DateTime(2026, 12, 22), count: 5);
      final dayARepeat = pickDailyEchoes(items, day: DateTime(2026, 12, 22), count: 5);
      final dayAShuffled = pickDailyEchoes(
        items,
        day: DateTime(2026, 12, 22),
        count: 5,
        shuffleSalt: 1,
      );
      expect(dayA.length, 5);
      expect(dayA.map((e) => e.id).toList(), dayARepeat.map((e) => e.id).toList());
      expect(
        dayA.map((e) => e.id).toList(),
        isNot(dayAShuffled.map((e) => e.id).toList()),
      );
    });

    testWidgets('KnowledgeDigestScreen resurfaces echoes, filters by #tag & CardTint, creates FSRS-5 card, and fits 360x800@200%', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() async => tester.runAsync(harness.dispose));

      await tester.runAsync(() async {
        final doc = harness.repository.createDocument(
          title: 'Optics Study Board',
          kind: DocumentKind.infinite,
          background: PageBackground.dotted,
        );
        await harness.workspace.refresh();
        await harness.workspace.openDocument(doc.document.id);
        final ctrl = harness.workspace.activeTab!;
        ctrl.addQuickCanvasCard(
          const Offset(80, 80),
          initialMarkdown: 'Warm light creates cool shadows #color #物理',
          startInlineEdit: false,
        );
        ctrl.setSelectedCardTint(CardTint.amber);
        ctrl.addQuickCanvasCard(
          const Offset(80, 240),
          initialMarkdown: 'Fresnel reflection increases at grazing angles #physics',
          startInlineEdit: false,
        );
        ctrl.setSelectedCardTint(CardTint.sky);
        await ctrl.flush();

        harness.workspace.memoController.sendMemo(
          basicMarkdown: 'Remember to practice chromatic grays #color',
        );
      });

      await tester.pumpWidget(
        _localizedApp(KnowledgeDigestScreen(workspace: harness.workspace)),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('knowledge-digest-screen')), findsOneWidget);
      expect(find.byKey(const ValueKey('digest-daily-echo-card')), findsOneWidget);
      expect(find.byKey(const ValueKey('digest-tag-color')), findsOneWidget);
      expect(find.byKey(const ValueKey('digest-tag-物理')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Create FSRS-5 flashcard from Today's Echoes hero card first (while unfiltered)!
      await tester.tap(find.byKey(const ValueKey('digest-echo-flashcard')));
      await tester.pumpAndSettle();
      final cards = harness.repository.listFlashcards(limit: 50).flashcards;
      expect(cards.length, 1);

      // Filter by #physics -> Today's Echoes hides and ONLY Fresnel card remains!
      final physicsChip = find.byKey(const ValueKey('digest-tag-physics'));
      await tester.ensureVisible(physicsChip);
      await tester.pumpAndSettle();
      await tester.tap(physicsChip);
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('digest-daily-echo-card')), findsNothing);
      expect(find.textContaining('Fresnel reflection'), findsOneWidget);
      expect(find.textContaining('chromatic grays'), findsNothing);

      // Clear tag filter and filter by CardTint.amber!
      await tester.tap(find.byKey(const ValueKey('digest-tag-all')));
      await tester.pumpAndSettle();
      final amberDot = find.byKey(const ValueKey('digest-tint-amber'));
      await tester.ensureVisible(amberDot);
      await tester.pumpAndSettle();
      await tester.tap(amberDot);
      await tester.pumpAndSettle();
      expect(find.textContaining('Warm light creates cool shadows'), findsOneWidget);
      expect(find.textContaining('Fresnel reflection'), findsNothing);
      expect(tester.takeException(), isNull);
    });
  });
}
