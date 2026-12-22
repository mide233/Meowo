import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/l10n/l10n.dart';
import 'package:meowo/ui/command_palette.dart';
import 'package:meowo/ui/command_palette_engine.dart';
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
  group('Sprint 31 Command Palette 2.0 — Fuzzy Ranking & Prefix Engine', () {
    test('parsePaletteQuery detects >, #, ?, @ prefixes cleanly', () {
      expect(
        parsePaletteQuery('> ruler'),
        (mode: PaletteFilterMode.commands, query: 'ruler'),
      );
      expect(
        parsePaletteQuery('# chapter 2'),
        (mode: PaletteFilterMode.outline, query: 'chapter 2'),
      );
      expect(
        parsePaletteQuery('? entropy'),
        (mode: PaletteFilterMode.flashcards, query: 'entropy'),
      );
      expect(
        parsePaletteQuery('@ buy milk'),
        (mode: PaletteFilterMode.tasks, query: 'buy milk'),
      );
      expect(
        parsePaletteQuery('physics', explicitMode: PaletteFilterMode.tasks),
        (mode: PaletteFilterMode.tasks, query: 'physics'),
      );
    });

    test('fuzzyMatchScore ranks exact > prefix > boundary > subsequence and supports CJK', () {
      final exact = fuzzyMatchScore('ruler', 'Ruler');
      final prefix = fuzzyMatchScore('ruler', 'Ruler Toggle');
      final boundary = fuzzyMatchScore('ruler', 'Virtual Ruler');
      final subseq = fuzzyMatchScore('vr', 'Virtual Ruler');
      final miss = fuzzyMatchScore('xyz', 'Virtual Ruler');

      expect(exact, greaterThan(prefix));
      expect(prefix, greaterThan(boundary));
      expect(boundary, greaterThan(subseq));
      expect(subseq, greaterThan(0));
      expect(miss, -1);

      // Multi-token AND match & CJK subsequence match!
      expect(fuzzyMatchScore('study board', 'Physics — Study Board'), greaterThan(0));
      expect(fuzzyMatchScore('导图', '一键重排导图'), greaterThan(0));
      // Turkish dotted İ expands in UTF-16 under toLowerCase(); must NEVER throw RangeError!
      expect(fuzzyMatchScore('isb', 'İstanbul Notes'), greaterThan(0));
      // Cross-field multi-token query matches deck + prompt!
      expect(
        fuzzyScoreEntry(
          'physics heisenberg',
          title: 'What is the Heisenberg uncertainty principle?',
          subtitle: 'Flashcard · Physics',
          keywords: 'Physics',
        ),
        greaterThan(0),
      );
      // Orphan '#' without active document does not lock into hidden outline mode.
      expect(
        parsePaletteQuery('# intro', hasActiveDocument: false).mode,
        PaletteFilterMode.all,
      );
    });
  });

  group('Sprint 31 Command Palette 2.0 — Multi-Source & Context-Aware UI', () {
    testWidgets('Command Palette surfaces active-doc actions, FSRS-5 cards, embedded note tasks, and fits 360x800@200%', (tester) async {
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
          title: 'Quantum Mechanics Board',
          kind: DocumentKind.infinite,
          background: PageBackground.dotted,
        );
        harness.repository.createFlashcard(
          frontMarkdown: 'What is the **Heisenberg** uncertainty principle?',
          backMarkdown: 'dx * dp >= hbar / 2',
          deck: 'Physics',
        );
        harness.repository.createTodoItem(
          title: 'Submit lab report',
        );
        await harness.workspace.refresh();
        await harness.workspace.openDocument(doc.document.id);
        final ctrl = harness.workspace.activeTab!;
        ctrl.addQuickCanvasCard(
          const Offset(80, 80),
          initialMarkdown: '- [ ] Derive Schrodinger equation',
          startInlineEdit: false,
        );
        await ctrl.flush();
      });

      await tester.pumpWidget(
        _localizedApp(
          Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () =>
                    showMeowoCommandPalette(ctx, workspace: harness.workspace),
                child: const Text('Open Palette'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Palette'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('command-palette-dialog')), findsOneWidget);
      expect(find.byKey(const ValueKey('palette-mode-commands')), findsOneWidget);
      expect(find.byKey(const ValueKey('palette-mode-outline')), findsOneWidget);
      expect(find.byKey(const ValueKey('palette-mode-flashcards')), findsOneWidget);
      expect(find.byKey(const ValueKey('palette-mode-tasks')), findsOneWidget);
      // Context-aware active Infinite Board action is surfaced!
      expect(find.byKey(const ValueKey('palette-item-ctx-infinite-fit')), findsOneWidget);
      expect(tester.takeException(), isNull);

      // Tap `? Cards` chip -> surfaces FSRS-5 flashcard!
      final cardsChip = find.byKey(const ValueKey('palette-mode-flashcards'));
      await tester.ensureVisible(cardsChip);
      await tester.pumpAndSettle();
      await tester.tap(cardsChip);
      await tester.pumpAndSettle();
      expect(find.textContaining('Heisenberg'), findsOneWidget);

      // Tap `@ Tasks` chip -> surfaces BOTH native To Do AND Sprint 28 embedded note task!
      final tasksChip = find.byKey(const ValueKey('palette-mode-tasks'));
      await tester.ensureVisible(tasksChip);
      await tester.pumpAndSettle();
      await tester.tap(tasksChip);
      await tester.pumpAndSettle();
      expect(find.text('Submit lab report'), findsOneWidget);
      expect(find.text('Derive Schrodinger equation'), findsOneWidget);

      // Type `> ruler` -> fuzzy filters to Toggle Virtual Ruler command!
      await tester.enterText(
        find.byKey(const ValueKey('command-palette-input')),
        '> ruler',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('palette-item-ctx-toggle-ruler')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
