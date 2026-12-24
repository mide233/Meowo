import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/ink_geometry.dart';
import 'package:meowo/features/editor/inline_text_editor.dart';
import 'package:meowo/features/editor/math_box_painter.dart';
import 'package:meowo/features/memo/memo_sketch_sheet.dart';
import 'package:meowo/l10n/generated/app_localizations.dart';
import 'package:meowo/platform/export_target.dart';
import 'package:meowo/ui/rich_markdown_view.dart';

import 'test_helpers.dart';

Widget _wrapApp(Widget child) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  group('Sprint 6 Universal Rotation & Inverse-Rotated Hit Testing', () {
    test('TextElement, ImageElement, AttachmentElement roundtrip free-angle rotation and visualBounds', () {
      const text = TextElement(
        id: 't1',
        x: 100,
        y: 100,
        w: 200,
        h: 80,
        markdown: 'Hello',
        rotation: 37.5,
      );
      final restoredText = TextElement.fromJson(text.toJson());
      expect(restoredText.rotation, closeTo(37.5, 1e-6));
      expect(restoredText.visualBounds.width, greaterThan(text.w));
      expect(restoredText.visualBounds.height, greaterThan(text.h));

      const img = ImageElement(
        id: 'i1',
        x: 50,
        y: 50,
        w: 160,
        h: 100,
        assetId: 'a1',
        rotation: 45,
      );
      final restoredImg = ImageElement.fromJson(img.toJson());
      expect(restoredImg.rotation, closeTo(45, 1e-6));
      expect(restoredImg.toJson()['rotation'], 45);

      const att = AttachmentElement(
        id: 'f1',
        x: 20,
        y: 20,
        w: 180,
        h: 50,
        assetId: 'a2',
        name: 'paper.pdf',
        mime: 'application/pdf',
        size: 1024,
        rotation: 22.5,
      );
      final restoredAtt = AttachmentElement.fromJson(att.toJson());
      expect(restoredAtt.rotation, closeTo(22.5, 1e-6));

      // Inverse-rotated hit-test hits center and rejects corners of AABB outside the rotated box.
      const box = Rect.fromLTWH(100, 100, 200, 40);
      expect(rotatedRectContains(box, 45, box.center), isTrue);
      // Top-left corner of the expanded AABB is well outside a thin 45°-rotated bar.
      final aabb = text.copyWith(x: 100, y: 100, w: 200, h: 40, rotation: 45).visualBounds;
      expect(rotatedRectContains(box, 45, aabb.topLeft), isFalse);
    });

    test('EditorController rotates TextElement and ImageElement with Undo/Redo & reflows text width without changing fontSize', () async {
      final harness = await createHarness();
      addTearDown(harness.dispose);
      await harness.workspace.createDocument(
        title: 'Sprint 6 Craft',
        kind: DocumentKind.paged,
      );
      final controller = harness.workspace.activeTab!;

      controller.addTextBox(
        'A long paragraph that wraps cleanly when narrowed without changing font size.',
        center: const Offset(200, 200),
        infinite: false,
      );
      final textEl = controller.page!.layers.first.elements.single as TextElement;
      final origFontSize = textEl.fontSize;

      // Select & rotate by 30°
      expect(controller.selectAt(textEl.bounds.center), isTrue);
      controller.beginSelectionTransform();
      controller.updateSelectionRotation(math.pi / 6);
      controller.endSelectionTransform();
      final rotated = controller.page!.elementById(textEl.id)! as TextElement;
      expect(rotated.rotation, closeTo(30.0, 0.01));

      // Undo restores 0°
      controller.undo();
      final undone = controller.page!.elementById(textEl.id)! as TextElement;
      expect(undone.rotation, closeTo(0.0, 0.01));

      // Text side-reflow narrows width without altering fontSize
      expect(controller.selectAt(undone.bounds.center), isTrue);
      controller.beginSelectionTransform();
      controller.updateSelectionTextReflow(undone.x, undone.x + 110);
      controller.endSelectionTransform();
      final reflowed = controller.page!.elementById(textEl.id)! as TextElement;
      expect(reflowed.w, closeTo(110.0, 0.5));
      expect(reflowed.fontSize, closeTo(origFontSize, 1e-6));
    });
  });

  group('Sprint 6 QuickShape Live Hold-Drag Refinement', () {
    test('recognizeQuickShapeMatch + refineQuickShape updates line, arrow, and circle live', () {
      // Straight line that snaps to 45° when dragged near 45°
      final rawLine = [
        for (var i = 0; i <= 10; i++) Offset(10 + i * 12.0, 20 + i * 0.4),
      ];
      final lineMatch = recognizeQuickShapeMatch(rawLine);
      expect(lineMatch, isNotNull);
      expect(lineMatch!.kind, QuickShapeKind.line);
      final refined = refineQuickShape(lineMatch, const Offset(110, 121));
      expect(refined.length, 2);
      expect(refined.first, lineMatch.anchor);
      // Near 45° snaps cleanly to exact dx == dy
      final dx = refined.last.dx - refined.first.dx;
      final dy = refined.last.dy - refined.first.dy;
      expect((dx - dy).abs(), lessThan(1.0));

      // Circle resizes smoothly around center
      final rawCircle = [
        for (var i = 0; i <= 32; i++)
          Offset(
            200 + 50 * math.cos(2 * math.pi * i / 32),
            200 + 50 * math.sin(2 * math.pi * i / 32),
          ),
      ];
      final circleMatch = recognizeQuickShapeMatch(rawCircle);
      expect(circleMatch, isNotNull);
      expect(circleMatch!.kind, QuickShapeKind.ellipse);
      expect(circleMatch.isCircle, isTrue);
      final grown = refineQuickShape(circleMatch, const Offset(300, 200));
      final grownBounds = boundsOfPoints(grown);
      expect(grownBounds.width, closeTo(200, 4.0));
      expect(grownBounds.height, closeTo(200, 4.0));
    });
  });

  group('Sprint 6 Direct On-Canvas Inline Text Editing', () {
    testWidgets('InlineCanvasTextOverlay edits, formats, and commits atomically', (tester) async {
      final harness = await tester.runAsync(createHarness);
      expect(harness, isNotNull);
      addTearDown(() async {
        await tester.runAsync(harness!.dispose);
      });
      await tester.runAsync(
        () => harness!.workspace.createDocument(
          title: 'Inline Edit',
          kind: DocumentKind.paged,
        ),
      );
      final controller = harness!.workspace.activeTab!;

      controller.addTextBox('Draft', center: const Offset(200, 200), infinite: false);
      final el = controller.page!.layers.first.elements.single as TextElement;
      expect(controller.beginInlineEditText(el.id), isTrue);
      expect(controller.isInlineEditing, isTrue);

      await tester.pumpWidget(
        _wrapApp(
          SizedBox(
            width: 800,
            height: 600,
            child: InlineCanvasTextOverlay(
              controller: controller,
              element: el,
              canvasOffset: Offset.zero,
              scale: 1.0,
              viewport: const Size(800, 600),
            ),
          ),
        ),
      );
      await tester.pump();

      await tester.enterText(
        find.byKey(const ValueKey('inline-text-field')),
        'Updated inline note',
      );
      await tester.tap(find.byKey(const ValueKey('inline-fmt-done')));
      await tester.pump();

      expect(controller.isInlineEditing, isFalse);
      final committed = controller.page!.elementById(el.id)! as TextElement;
      expect(committed.markdown, 'Updated inline note');

      // Undo reverts back to Draft in one step
      controller.undo();
      final undone = controller.page!.elementById(el.id)! as TextElement;
      expect(undone.markdown, 'Draft');
      await tester.runAsync(controller.flush);
    });
  });

  group('Sprint 6 Unified 2D LaTeX Rich Markdown & Memo Sketch', () {
    testWidgets('MeowoRichMarkdownView renders 2D LaTeX display blocks and toggles interactive checkboxes', (tester) async {
      var latest = '# Formulas\n\n\$\$\n\\frac{-b \\pm \\sqrt{b^2 - 4ac}}{2a}\n\$\$\n\n- [ ] Review proof\n- [x] Done step\n1. [ ] Numbered step\n';
      await tester.pumpWidget(
        _wrapApp(
          StatefulBuilder(
            builder: (context, setState) => Padding(
              padding: const EdgeInsets.all(16),
              child: MeowoRichMarkdownView(
                data: latest,
                onMarkdownChanged: (next) => setState(() => latest = next),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(MathBoxWidget), findsOneWidget);
      expect(find.byKey(const ValueKey('rich-md-task-0')), findsOneWidget);
      expect(find.byKey(const ValueKey('rich-md-task-1')), findsOneWidget);
      expect(find.byKey(const ValueKey('rich-md-task-2')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('rich-md-task-0')));
      await tester.pump();
      expect(latest, contains('- [x] Review proof'));
      expect(latest, contains('- [x] Done step'));
      expect(latest, contains('1. [ ] Numbered step'));

      await tester.tap(find.byKey(const ValueKey('rich-md-task-2')));
      await tester.pump();
      expect(latest, contains('1. [x] Numbered step'));
    });

    testWidgets('showMemoSketchSheet draws strokes and exports a PNG PickedFile', (tester) async {
      PickedFile? exported;
      var sheetClosed = false;
      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                exported = await showMemoSketchSheet(context);
                sheetClosed = true;
              },
              child: const Text('Open Sketch'),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open Sketch'));
      await tester.pumpAndSettle();

      final canvasFinder = find.byKey(const ValueKey('memo-sketch-canvas'));
      expect(canvasFinder, findsOneWidget);

      // Draw a stroke across the sketch canvas
      final center = tester.getCenter(canvasFinder);
      final gesture = await tester.startGesture(center - const Offset(60, 20));
      await gesture.moveTo(center + const Offset(60, 20));
      await gesture.up();
      await tester.pump();

      await tester.tap(find.byKey(const ValueKey('memo-sketch-done')));
      for (var i = 0; i < 60 && !sheetClosed; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();

      expect(exported, isNotNull);
      expect(exported!.mime, 'image/png');
      final file = File(exported!.path);
      final exists = await tester.runAsync(file.exists);
      final len = await tester.runAsync(file.length);
      expect(exists, isTrue);
      expect(len, greaterThan(100));

      // Verify discardPickedFile cleans up the temp meowo-sketch-* dir on Linux too
      await tester.runAsync(() => discardPickedFile(exported!));
      expect(await tester.runAsync(file.exists), isFalse);
    });
  });
}
