import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/document_nav_sheet.dart';
import 'package:meowo/features/editor/reader_text_selection.dart';
import 'package:meowo/features/editor/study_dialogs.dart';
import 'package:meowo/l10n/generated/app_localizations.dart';

import 'test_helpers.dart';

PageTextLine _sampleLine({
  required String text,
  required double top,
  double left = 40,
  double charWidth = 10,
  double height = 14,
}) {
  final chars = <PageTextChar>[];
  for (var i = 0; i < text.length; i++) {
    final x0 = left + i * charWidth;
    final x1 = x0 + charWidth;
    chars.add(
      PageTextChar(
        c: text[i],
        quad: TextQuad(
          ul: Offset(x0, top),
          ur: Offset(x1, top),
          lr: Offset(x1, top + height),
          ll: Offset(x0, top + height),
        ),
      ),
    );
  }
  return PageTextLine(
    text: text,
    bbox: Rect.fromLTWH(left, top, text.length * charWidth, height),
    fontSize: height,
    chars: chars,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'Paged note and infinite canvas left sidebar remove annotations tab and add bookmarks tab',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 820);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() => tester.runAsync(harness.dispose));

      for (final kind in [DocumentKind.paged, DocumentKind.infinite]) {
        await tester.runAsync(() async {
          await harness.workspace.createDocument(
            title: kind == DocumentKind.paged ? 'Note doc' : 'Canvas doc',
            kind: kind,
          );
        });
        final controller = harness.workspace.activeTab!;
        expect(controller.toggleBookmark(controller.page!.id), isNull);

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: DocumentNavPanel(
                controller: controller,
                tab: DocumentNavTab.bookmarks,
                onTabChanged: (_) {},
                onClose: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('nav-tab-annotations')), findsNothing);
        expect(find.byKey(const ValueKey('nav-tab-bookmarks')), findsOneWidget);
        expect(find.byKey(const ValueKey('nav-tab-pages')), findsOneWidget);
        expect(find.byKey(const ValueKey('nav-tab-links')), findsOneWidget);
        expect(
          find.byKey(ValueKey('bookmark-item-${controller.page!.id}')),
          findsOneWidget,
        );
      }
    },
  );

  testWidgets(
    'Infinite canvas creation dialog offers background selector and applies chosen background',
    (tester) async {
      tester.view.physicalSize = const Size(412, 915);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() => tester.runAsync(harness.dispose));

      await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Add'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Infinite canvas'));
      await tester.pumpAndSettle();

      for (final bg in kInfinitePageBackgrounds) {
        expect(
          find.byKey(ValueKey('paper-template-${bg.name}')),
          findsOneWidget,
        );
      }
      await tester.tap(find.byKey(const ValueKey('paper-template-grid')));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Create'));
      await tester.runAsync(() async {
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (harness.workspace.activeTab == null &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pumpAndSettle();

      final active = harness.workspace.activeTab;
      expect(active, isNotNull);
      expect(active!.meta.isInfinite, isTrue);
      expect(active.page!.background, PageBackground.grid);
    },
  );

  test('nearestReaderTextGlyph snaps smoothly across line gaps and margins', () {
    final line1 = _sampleLine(text: 'Hello world', top: 40);
    final line2 = _sampleLine(text: 'Second line', top: 76);
    final glyphs = flattenReaderTextLines([line1, line2]);

    // Inside line gap slightly below 'o' on line 1.
    final gapHit = nearestReaderTextGlyph(glyphs, const Offset(85, 62));
    expect(gapHit, isNotNull);
    expect(glyphs[gapHit!].char.c, isNotEmpty);

    // Margin just right of line 1 snaps to end of line 1 ('d').
    final marginHit = nearestReaderTextGlyph(glyphs, const Offset(190, 47));
    expect(marginHit, isNotNull);
    expect(glyphs[marginHit!].lineIndex, 0);
    expect(glyphs[marginHit].char.c, 'd');
  });

  test('importFile with openAfterImport=false keeps Library home active', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);

    final md = File('${harness.dir.path}/batch.md')
      ..writeAsStringSync('# Batch Imported\n\nBody text.');
    final result = await harness.workspace.importFile(
      kind: ImportKind.markdown,
      path: md.path,
      openAfterImport: false,
    );
    expect(result.id, isNotEmpty);
    expect(harness.workspace.activeTab, isNull);
    expect(
      harness.workspace.allActiveDocuments.any((d) => d.id == result.id),
      isTrue,
    );
  });
}
