import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/wiki_link_helper.dart';
import 'package:meowo/l10n/generated/app_localizations.dart';

import 'test_helpers.dart';

void main() {
  group('Sprint 20 Bidirectional Exact-Region Back-Jump & Focus Halo', () {
    test('wiki_link_parser roundtrips #pN@l,t,r,b region anchors and hides raw coords from display label', () {
      const crop = Rect.fromLTRB(0.16, 0.24, 0.84, 0.60);
      final formatted = formatPageWikiLink(
        'Color & Light',
        77,
        normalizedRegion: crop,
      );
      expect(formatted, '[[Color & Light#p78@16,24,84,60]]');

      final parsed = parseWikiLinkTarget('Color & Light#p78@16,24,84,60');
      expect(parsed.title, 'Color & Light');
      expect(parsed.pageIndex, 77);
      expect(parsed.pageLabel, 'p.78');
      expect(parsed.hasRegionAnchor, isTrue);
      expect(parsed.normalizedRegion!.left, closeTo(0.16, 1e-6));
      expect(parsed.normalizedRegion!.top, closeTo(0.24, 1e-6));
      expect(parsed.normalizedRegion!.right, closeTo(0.84, 1e-6));
      expect(parsed.normalizedRegion!.bottom, closeTo(0.60, 1e-6));

      // Display label stays crisp without leaking @16,24,84,60!
      expect(
        formatWikiLinkDisplayLabel('Color & Light#p78@16,24,84,60'),
        'Color & Light · p.78',
      );
      expect(
        formatWikiLinkDisplayLabel('Color & Light#p78@16,24,84,60', alias: 'Color Wheel'),
        'Color Wheel',
      );

      // Malformed region anchors (inverted or >100) are safely rejected as literal titles.
      expect(parseWikiLinkTarget('Book#p2@80,20,10,50').hasRegionAnchor, isFalse);
      expect(parseWikiLinkTarget('Book#p2@0,0,120,50').hasRegionAnchor, isFalse);
    });

    testWidgets(
      'openOrCreateWikiLink jumps to exact page and pulses transient regionFocusHalo that auto-clears cleanly',
      (tester) async {
        final harness = await tester.runAsync(createHarness);
        addTearDown(() async {
          await tester.runAsync(harness!.dispose);
        });

        late String bookId;
        await tester.runAsync(() async {
          await harness!.workspace.createDocument(
            title: 'Physics Atlas',
            kind: DocumentKind.paged,
          );
          final bookCtrl = harness.workspace.activeTab!;
          bookId = bookCtrl.documentId;
          bookCtrl.addPageAfterCurrent();
          bookCtrl.addTextBox('Diagram on page 2', center: const Offset(160, 120), infinite: false);
          expect(await bookCtrl.flush(), isTrue);

          await harness.workspace.createDocument(
            title: 'Study Board',
            kind: DocumentKind.infinite,
          );
          final board = harness.workspace.activeTab!;
          final visual = board.addVisualExcerptCard(
            assetId: 'asset-fig-1',
            aspectRatio: 1.5,
            sourceTitle: 'Physics Atlas',
            sourcePageIndex: 1,
            normalizedRegion: const Rect.fromLTRB(0.20, 0.30, 0.70, 0.65),
          );
          expect(visual!.caption.markdown, '[[Physics Atlas#p2@20,30,70,65]]');
          await harness.workspace.refresh();
        });

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => openOrCreateWikiLink(
                    ctx,
                    harness!.workspace,
                    'Physics Atlas#p2@20,30,70,65',
                  ),
                  child: const Text('Jump'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Jump'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 50));

        final active = harness!.workspace.activeTab!;
        expect(active.documentId, bookId);
        expect(active.pageIndex, 1);
        expect(active.regionFocusHalo, isNotNull);
        expect(active.regionFocusHalo!.pageIndex, 1);
        expect(active.regionFocusHalo!.normalizedRect.left, closeTo(0.20, 1e-6));
        expect(active.regionFocusHalo!.normalizedRect.bottom, closeTo(0.65, 1e-6));

        // Halo auto-clears cleanly after 1.8s without mutating document state!
        expect(active.hasUnsavedChanges, isFalse);
        await tester.pump(const Duration(milliseconds: 1900));
        expect(active.regionFocusHalo, isNull);
      },
    );
  });
}
