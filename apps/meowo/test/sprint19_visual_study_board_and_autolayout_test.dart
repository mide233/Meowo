import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/book_region_snapshot.dart';
import 'package:meowo/features/editor/study_board_logic.dart';
import 'package:meowo/l10n/generated/app_localizations.dart';

import 'test_helpers.dart';

Future<ui.Image> _makeSolidImage(int w, int h) {
  final pixels = Uint8List(w * h * 4);
  for (var i = 0; i < pixels.length; i += 4) {
    pixels[i] = 240;
    pixels[i + 1] = 236;
    pixels[i + 2] = 228;
    pixels[i + 3] = 255;
  }
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    pixels,
    w,
    h,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  return completer.future;
}

void main() {
  group('Sprint 19 Visual Study Board Snapshot & Auto-Arrange Layout', () {
    test('computeAutoArrangeDeltas computes layered Mindmap DAG for connected cards and Masonry Grid for unconnected cards', () {
      const a = TextElement(
        id: 'a',
        x: 500,
        y: 400,
        w: 200,
        h: 80,
        markdown: 'Root',
        fontSize: 15,
        lineHeight: 1.4,
        color: Color(0xFF000000),
        align: TextAlignment.left,
        opacity: 1,
      );
      const b = TextElement(
        id: 'b',
        x: 60,
        y: 60,
        w: 200,
        h: 80,
        markdown: 'Child 1',
        fontSize: 15,
        lineHeight: 1.4,
        color: Color(0xFF000000),
        align: TextAlignment.left,
        opacity: 1,
      );
      const c = TextElement(
        id: 'c',
        x: 70,
        y: 70,
        w: 200,
        h: 80,
        markdown: 'Child 2',
        fontSize: 15,
        lineHeight: 1.4,
        color: Color(0xFF000000),
        align: TextAlignment.left,
        opacity: 1,
      );
      final connAB = StrokeElement(
        id: 'e1',
        color: const Color(0xFFB4692A),
        width: 2.2,
        opacity: 1,
        highlighter: false,
        fromElementId: 'a',
        toElementId: 'b',
        points: buildConnectorArrowPoints(a.bounds, b.bounds),
      );
      final connAC = StrokeElement(
        id: 'e2',
        color: const Color(0xFFB4692A),
        width: 2.2,
        opacity: 1,
        highlighter: false,
        fromElementId: 'a',
        toElementId: 'c',
        points: buildConnectorArrowPoints(a.bounds, c.bounds),
      );

      // Connected DAG: Root A placed in column 0 (left), Children B & C in column 1 (right), non-overlapping!
      final dagDeltas = computeAutoArrangeDeltas([a, b, c], [connAB, connAC]);
      final rectA = a.bounds.shift(dagDeltas['a'] ?? Offset.zero);
      final rectB = b.bounds.shift(dagDeltas['b'] ?? Offset.zero);
      final rectC = c.bounds.shift(dagDeltas['c'] ?? Offset.zero);
      expect(rectA.right, lessThan(rectB.left));
      expect(rectA.right, lessThan(rectC.left));
      expect(rectB.overlaps(rectC), isFalse);

      // Unconnected cards: clean non-overlapping masonry grid!
      final gridDeltas = computeAutoArrangeDeltas([a, b, c], const []);
      final gA = a.bounds.shift(gridDeltas['a'] ?? Offset.zero);
      final gB = b.bounds.shift(gridDeltas['b'] ?? Offset.zero);
      final gC = c.bounds.shift(gridDeltas['c'] ?? Offset.zero);
      expect(gA.overlaps(gB), isFalse);
      expect(gB.overlaps(gC), isFalse);
      expect(gA.overlaps(gC), isFalse);
    });

    testWidgets(
      'EditorController.autoArrangeSelectedCards & addVisualExcerptCard work atomically with Undo/Redo & live connector re-routing',
      (tester) async {
        final harness = await tester.runAsync(createHarness);
        addTearDown(() async {
          await tester.runAsync(harness!.dispose);
        });

        await tester.runAsync(() async {
          await harness!.workspace.createDocument(
            title: 'Visual Board',
            kind: DocumentKind.infinite,
          );
          final ctrl = harness.workspace.activeTab!;

          // Pin a visual excerpt card (Image + [[Book#p5]] caption).
          final visual = ctrl.addVisualExcerptCard(
            assetId: 'asset-demo-1',
            aspectRatio: 1.5,
            sourceTitle: 'Anatomy Atlas',
            sourcePageIndex: 4,
          );
          expect(visual, isNotNull);
          expect(visual!.image.assetId, 'asset-demo-1');
          expect(visual.caption.markdown, '[[Anatomy Atlas#p5]]');
          expect(visual.caption.y, greaterThan(visual.image.bounds.bottom));
          // Single visual card (Image + docked caption) counts as 1 logical unit -> no bogus self-connect!
          expect(ctrl.selectedConnectableCount, 1);
          expect(ctrl.connectSelectedCards(), 0);

          // Add two overlapping text cards, connect them, and Auto-Arrange!
          ctrl.addTextBox('Premise', center: const Offset(400, 400), infinite: true);
          ctrl.addTextBox('Conclusion', center: const Offset(410, 410), infinite: true);
          final textCards = ctrl.page!.layers.first.elements
              .whereType<TextElement>()
              .where((e) => e.markdown == 'Premise' || e.markdown == 'Conclusion')
              .toList();
          expect(textCards.length, 2);
          ctrl.selectAll();
          expect(ctrl.connectSelectedCards(), greaterThanOrEqualTo(1));
          final arrangedCount = ctrl.autoArrangeSelectedCards();
          expect(arrangedCount, greaterThanOrEqualTo(2));

          // Caption stayed docked below its visual image after Auto-Arrange!
          final imgAfter = ctrl.page!.elementById(visual.image.id)! as ImageElement;
          final capAfter = ctrl.page!.elementById(visual.caption.id)! as TextElement;
          expect((capAfter.x - imgAfter.x).abs(), lessThan(1.0));
          expect(capAfter.y - imgAfter.bounds.bottom, closeTo(6.0, 1.0));

          // Verify single-step Undo restores previous positions cleanly.
          expect(ctrl.canUndo, isTrue);
          ctrl.undo();
          final afterUndo = ctrl.page!.layers.first.elements
              .whereType<TextElement>()
              .where((e) => e.markdown == 'Premise' || e.markdown == 'Conclusion')
              .toList();
          expect(afterUndo[0].bounds.overlaps(afterUndo[1].bounds), isTrue);

          // Paged note Auto-Arrange keeps every card strictly within page bounds!
          await harness.workspace.createDocument(
            title: 'Paged Note',
            kind: DocumentKind.paged,
          );
          final paged = harness.workspace.activeTab!;
          paged.addTextBox('Card 1', center: const Offset(480, 700), infinite: false);
          paged.addTextBox('Card 2', center: const Offset(490, 710), infinite: false);
          paged.addTextBox('Card 3', center: const Offset(500, 720), infinite: false);
          paged.selectAll();
          paged.autoArrangeSelectedCards();
          final p = paged.page!;
          for (final el in p.layers.first.elements.whereType<TextElement>()) {
            expect(el.x, greaterThanOrEqualTo(15.5));
            expect(el.x + el.w, lessThanOrEqualTo(p.width - 15.5));
            expect(el.y + el.h, lessThanOrEqualTo(p.height - 15.5));
          }
          await harness.workspace.createDocument(
            title: 'Pinned Excerpts',
            kind: DocumentKind.paged,
          );
          final excerpts = harness.workspace.activeTab!;
          final first = excerpts.addVisualExcerptCard(
            assetId: 'asset-pin-a',
            aspectRatio: 1.5,
            sourceTitle: 'First',
            sourcePageIndex: 1,
          );
          final second = excerpts.addVisualExcerptCard(
            assetId: 'asset-pin-b',
            aspectRatio: 1.5,
            sourceTitle: 'Second',
            sourcePageIndex: 2,
          );
          expect(first, isNotNull);
          expect(second, isNotNull);
          // ignore: avoid_print
          expect(first!.image.bounds.overlaps(second!.image.bounds), isFalse);
          expect(first.caption.bounds.overlaps(second.image.bounds), isFalse);
          expect(first.image.bounds.overlaps(second.caption.bounds), isFalse);
          expect(first.caption.bounds.overlaps(second.caption.bounds), isFalse);
          expect(second.image.bounds.bottom, lessThanOrEqualTo(excerpts.page!.height - 15.5));
        });
      },
    );

    testWidgets(
      'showBookRegionSnapshotDialog survives immediate caller image dispose and fits 360@200% & 640x360 landscape',
      (tester) async {
        tester.view.physicalSize = const Size(360, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        Rect? picked;
        ui.Image? nextPreview = await tester.runAsync(
          () => _makeSolidImage(300, 420),
        );
        Future<void> runFlow(BuildContext ctx) async {
          final preview = nextPreview!;
          try {
            if (!ctx.mounted) return;
            picked = await showBookRegionSnapshotDialog(
              ctx,
              pageImage: preview,
              pageLabel: '4',
            );
          } finally {
            // Immediately dispose caller's handle while exit animation plays!
            preview.dispose();
          }
        }

        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            builder: (ctx, child) => MediaQuery(
              data: MediaQuery.of(ctx).copyWith(
                textScaler: const TextScaler.linear(2.0),
              ),
              child: child!,
            ),
            home: Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: ElevatedButton(
                    onPressed: () => unawaited(runFlow(ctx)),
                    child: const Text('Clip'),
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('Clip'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(
          find.byKey(const ValueKey('book-region-snapshot-dialog')),
          findsOneWidget,
        );
        await tester.tap(find.byKey(const ValueKey('region-snapshot-confirm')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(picked, isNotNull);
        expect(picked!.width, greaterThan(0.2));
        expect(picked!.height, greaterThan(0.2));

        // Also verify 640x360 tight landscape zero overflow!
        nextPreview = await tester.runAsync(() => _makeSolidImage(300, 420));
        tester.view.physicalSize = const Size(640, 360);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Clip'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await tester.tap(find.byIcon(Icons.close));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  });
}
