import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/document_nav_sheet.dart';
import 'package:meowo/l10n/l10n.dart';
import 'package:meowo/ui/theme.dart';

import 'test_helpers.dart';

void _writeTwoPagePdf(File file) {
  const s1 = 'BT /F1 24 Tf 72 700 Td (Quantum Field Theory) Tj ET';
  const s2 = 'BT /F1 24 Tf 72 700 Td (Second Chapter Summary) Tj ET';
  final objects = <String>[
    '1 0 obj\n<< /Type /Catalog /Pages 2 0 R /Outlines 7 0 R >>\nendobj\n',
    '2 0 obj\n<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 >>\nendobj\n',
    '3 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800] /Resources << /Font << /F1 4 0 R >> >> /Contents 6 0 R >>\nendobj\n',
    '4 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n',
    '5 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 600 800] /Resources << /Font << /F1 4 0 R >> >> /Contents 10 0 R >>\nendobj\n',
    '6 0 obj\n<< /Length ${s1.length} >>\nstream\n$s1\nendstream\nendobj\n',
    '7 0 obj\n<< /Type /Outlines /First 8 0 R /Last 8 0 R /Count 1 >>\nendobj\n',
    '8 0 obj\n<< /Title (Intro) /Parent 7 0 R /Dest [3 0 R /Fit] >>\nendobj\n',
    '9 0 obj\n<< /Title (Summary) /Parent 7 0 R /Dest [5 0 R /Fit] >>\nendobj\n',
    '10 0 obj\n<< /Length ${s2.length} >>\nstream\n$s2\nendstream\nendobj\n',
  ];
  final buffer = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[0];
  for (final obj in objects) {
    offsets.add(buffer.length);
    buffer.write(obj);
  }
  final xrefOffset = buffer.length;
  buffer.write('xref\n0 ${objects.length + 1}\n');
  buffer.write('0000000000 65535 f \n');
  for (var i = 1; i < offsets.length; i++) {
    buffer.write('${offsets[i].toString().padLeft(10, '0')} 00000 n \n');
  }
  buffer.write(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n'
    'startxref\n$xrefOffset\n%%EOF\n',
  );
  file.writeAsStringSync(buffer.toString());
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ReadingTheme preferences & zero-FBO filters', () {
    test('encode/decode roundtrip and safe fallbacks', () {
      for (final theme in ReadingTheme.values) {
        expect(decodeReadingTheme(encodeReadingTheme(theme)), theme);
      }
      expect(decodeReadingTheme(null), ReadingTheme.paper);
      expect(decodeReadingTheme(''), ReadingTheme.paper);
      expect(decodeReadingTheme('invalid-theme'), ReadingTheme.paper);
    });

    test('paper has null filter; sepia/mint/dark return non-null ColorFilter', () {
      expect(ReadingTheme.paper.pageColorFilter, isNull);
      expect(ReadingTheme.sepia.pageColorFilter, isNotNull);
      expect(ReadingTheme.mint.pageColorFilter, isNotNull);
      expect(ReadingTheme.dark.pageColorFilter, isNotNull);
      expect(ReadingTheme.dark.isDark, isTrue);
      expect(ReadingTheme.sepia.isDark, isFalse);
    });
  });

  group('Sprint 2 reader experience', () {
    testWidgets('ReadingTheme persists and 4-color highlight bar applies exact swatch color', (tester) async {
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() => tester.runAsync(harness.dispose));

      final pdf = File('${harness.dir.path}/theme_hl.pdf');
      _writeTwoPagePdf(pdf);
      final controller = (await tester.runAsync(() async {
        final imported = await harness.repository.importBook(pdf.path);
        await harness.workspace.refresh();
        await harness.workspace.openDocument(imported.id);
        final active = harness.workspace.activeTab!;
        await active.loadReaderInfo();
        await active.loadCurrentPageReaderData();
        return active;
      }))!;

      // Switch reading theme and verify persisted setting.
      controller.setReadingTheme(ReadingTheme.sepia);
      expect(controller.readingTheme, ReadingTheme.sepia);
      expect(
        harness.repository.getSetting(readerThemeSettingKey),
        'sepia',
      );
      controller.setReadingTheme(ReadingTheme.dark);
      expect(
        harness.repository.getSetting(readerThemeSettingKey),
        'dark',
      );

      await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
      await tester.pumpAndSettle();

      // Select first word and highlight with 2nd swatch (Coral).
      final firstQuad = controller.currentTextLines.first.chars.first.quad;
      expect(controller.selectWordAt(firstQuad.bounds.center), isTrue);
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('text-selection-highlight')), findsOneWidget);
      expect(find.byKey(const ValueKey('text-selection-hl-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('text-selection-hl-2')), findsOneWidget);
      expect(find.byKey(const ValueKey('text-selection-hl-3')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('text-selection-hl-1')));
      await tester.pumpAndSettle();

      final hlStrokes = controller.page!.layers.first.elements
          .whereType<StrokeElement>()
          .where((s) => s.highlighter)
          .toList();
      expect(hlStrokes, isNotEmpty);
      expect(hlStrokes.last.color, AppColors.highlighterPalette[1]);
      await tester.runAsync(controller.flush);
      await tester.pumpAndSettle();
    });

    testWidgets('DocumentNavPanel exposes 4 study tabs and lists page annotations', (tester) async {
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() => tester.runAsync(harness.dispose));

      final pdf = File('${harness.dir.path}/inspector.pdf');
      _writeTwoPagePdf(pdf);
      final controller = (await tester.runAsync(() async {
        final imported = await harness.repository.importBook(pdf.path);
        await harness.workspace.refresh();
        await harness.workspace.openDocument(imported.id);
        final active = harness.workspace.activeTab!;
        await active.loadReaderInfo();
        await active.loadCurrentPageReaderData();
        final quad = active.currentTextLines.first.chars.first.quad;
        active.selectWordAt(quad.bounds.center);
        active.highlightSelectedText(color: AppColors.highlighterPalette[2]);
        active.addTextBox(
          'Key theorem note',
          center: const Offset(100, 120),
          infinite: false,
        );
        await active.flush();
        return active;
      }))!;

      var currentTab = DocumentNavTab.pages;
      int? jumpedPage;
      await tester.pumpWidget(
        MaterialApp(
          theme: MeowoTheme.light(),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: StatefulBuilder(
              builder: (context, setState) => SizedBox(
                width: 312,
                height: 600,
                child: DocumentNavPanel(
                  controller: controller,
                  tab: currentTab,
                  docked: true,
                  onTabChanged: (next) => setState(() => currentTab = next),
                  onSelectPage: (idx) => jumpedPage = idx,
                  onClose: () {},
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('nav-tab-pages')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav-tab-outline')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav-tab-bookmarks')), findsOneWidget);
      expect(find.byKey(const ValueKey('nav-tab-annotations')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('nav-tab-annotations')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('annotations-index-sheet')), findsOneWidget);
      expect(find.textContaining('Key theorem note'), findsOneWidget);
      expect(find.byKey(const ValueKey('annotations-copy-markdown')), findsOneWidget);

      await tester.tap(find.byKey(ValueKey('annotation-page-${controller.pages.first.id}')));
      await tester.pumpAndSettle();
      expect(jumpedPage, 0);
    });
  });
}
