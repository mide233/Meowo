import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/study/image_occlusion_card.dart';
import 'package:meowo/features/study/study_review_screen.dart';
import 'package:meowo/l10n/generated/app_localizations.dart';

import 'test_helpers.dart';

void main() {
  group('Sprint 21 Native Image-Occlusion Flashcards (Study Tape -> SM-2)', () {
    test('ImageOcclusionSpec roundtrips Markdown block and rejects malformed specs', () {
      const spec = ImageOcclusionSpec(
        docId: 'doc-1',
        assetId: 'asset-42',
        aspect: 1.5,
        activeIndex: 1,
        reveal: false,
        masks: [
          Rect.fromLTRB(0.10, 0.20, 0.40, 0.30),
          Rect.fromLTRB(0.55, 0.45, 0.85, 0.60),
        ],
      );
      final encoded = encodeImageOcclusionMarkdown(
        spec,
        captionMarkdown: '[[Anatomy Atlas#p12]]',
      );
      final parsed = parseImageOcclusionBlock(encoded);
      expect(parsed.spec, isNotNull);
      expect(parsed.spec!.docId, 'doc-1');
      expect(parsed.spec!.assetId, 'asset-42');
      expect(parsed.spec!.activeIndex, 1);
      expect(parsed.spec!.reveal, isFalse);
      expect(parsed.spec!.masks.length, 2);
      expect(parsed.remainingMarkdown, '[[Anatomy Atlas#p12]]');

      // Crop & flip roundtrip cleanly, and value equality holds!
      const croppedSpec = ImageOcclusionSpec(
        docId: 'doc-1',
        assetId: 'asset-42',
        aspect: 1.5,
        activeIndex: 0,
        reveal: true,
        crop: Rect.fromLTRB(0.1, 0.2, 0.9, 0.8),
        flipH: true,
        flipV: false,
        masks: [Rect.fromLTRB(0.15, 0.25, 0.45, 0.35)],
      );
      final parsedCropped = parseImageOcclusionBlock(
        encodeImageOcclusionMarkdown(
          croppedSpec,
          captionMarkdown: 'A' * 4000, // Long caption truncates BEFORE fence without breaking JSON!
        ),
      );
      expect(parsedCropped.spec, equals(croppedSpec));
      expect(parsedCropped.spec!.flipH, isTrue);
      expect(parsedCropped.spec!.crop.left, closeTo(0.1, 1e-4));

      // Summary helper hides raw JSON fence for Backlinks & Browser lists!
      final summary = summarizeFlashcardFace(encoded, encoded);
      expect(summary.isOcclusion, isTrue);
      expect(summary.title, '[[Anatomy Atlas#p12]]');
      expect(summary.title, isNot(contains('meowo-occlusion')));
      expect(summary.subtitle, contains('#2/2'));

      // Malformed / out-of-range active index falls back gracefully to null.
      final bad = parseImageOcclusionBlock(
        '```meowo-occlusion\n{"docId":"d","assetId":"a","aspect":1,"active":9,"mode":"ask","masks":[[0.1,0.1,0.3,0.3]]}\n```',
      );
      expect(bad.spec, isNull);
    });

    testWidgets(
      'Study Tape strokes drawn over an ImageElement generate N occlusion SM-2 flashcards and render cleanly in StudyReviewScreen',
      (tester) async {
        final harness = await tester.runAsync(createHarness);
        addTearDown(() async {
          await tester.runAsync(harness!.dispose);
        });

        late String docId;
        late String assetId;
        await tester.runAsync(() async {
          await harness!.workspace.createDocument(
            title: 'Anatomy Board',
            kind: DocumentKind.infinite,
          );
          final board = harness.workspace.activeTab!;
          docId = board.documentId;

          // Write a valid tiny 1x1 PNG asset into the Study Board document.
          final pngFile = File('${harness.dir.path}/diagram.png');
          await pngFile.writeAsBytes(const <int>[
            0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
            0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
            0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
            0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4,
            0x89, 0x00, 0x00, 0x00, 0x0D, 0x49, 0x44, 0x41,
            0x54, 0x78, 0x9C, 0x63, 0xF8, 0xCF, 0xC0, 0xF0,
            0x1F, 0x00, 0x05, 0x00, 0x01, 0xFF, 0x89, 0x99,
            0x3D, 0x1D, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45,
            0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
          ]);
          final asset = await harness.workspace.repository.addAssetFromFile(
            docId,
            pngFile.path,
            name: 'diagram.png',
            mime: 'image/png',
            kind: 'image',
          );
          assetId = asset.id;

          final visual = board.addVisualExcerptCard(
            assetId: assetId,
            aspectRatio: 1.5,
            sourceTitle: 'Anatomy Atlas',
            sourcePageIndex: 11,
          );
          expect(visual, isNotNull);
          final img = visual!.image;

          // Draw 2 Study Tape strokes across two different labels on the diagram.
          board.addStroke(
            [
              Offset(img.x + 30, img.y + 40),
              Offset(img.x + 110, img.y + 40),
            ],
            [0.5, 0.5],
            false,
            brush: BrushKind.tape,
          );
          board.addStroke(
            [
              Offset(img.x + 140, img.y + 120),
              Offset(img.x + 240, img.y + 120),
            ],
            [0.5, 0.5],
            false,
            brush: BrushKind.tape,
          );
          expect(await board.flush(), isTrue);

          // Select the image -> selectedOcclusionImages finds it and generates 2 SM-2 cards!
          board.selectAll();
          expect(board.selectedOcclusionImages.length, 1);
          final extracted = extractImageOcclusionCards(
            documentId: docId,
            page: board.page!,
            images: board.selectedOcclusionImages,
          );
          expect(extracted.cards.length, 2);
          expect(extracted.consumedCaptionIds, contains(visual.caption.id));

          // Save both generated occlusion flashcards into SQLite SM-2 store.
          for (final card in extracted.cards) {
            harness.workspace.repository.createFlashcard(
              frontMarkdown: card.front,
              backMarkdown: card.back,
              deck: 'Anatomy',
            );
          }
        });

        // Open StudyReviewScreen and verify ask + reveal occlusion views render cleanly!
        await tester.pumpWidget(
          MaterialApp(
            localizationsDelegates: AppLocalizations.localizationsDelegates,
            supportedLocales: AppLocalizations.supportedLocales,
            home: StudyReviewScreen(workspace: harness!.workspace),
          ),
        );
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 250)),
        );
        await tester.pump();
        expect(find.byKey(const ValueKey('occlusion-view-ask-0')), findsOneWidget);

        // Reveal answer -> shows peeled-open reveal occlusion view!
        await tester.tap(find.byKey(const ValueKey('study-show-answer-btn')));
        await tester.pump();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 250)),
        );
        await tester.pump();
        expect(find.byKey(const ValueKey('occlusion-view-reveal-0')), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
    );
  });
}
