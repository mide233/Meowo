import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/markdown_text.dart';
import 'package:meowo/features/editor/math_box_painter.dart';

import 'test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Sprint 5 Native 2D LaTeX Box Layout', () {
    test('lays out fractions, radicals, big operators, and matrices cleanly', () {
      const expressions = [
        r'\frac{-b \pm \sqrt{b^2 - 4ac}}{2a}',
        r'\sum_{i=1}^{n} \frac{1}{i^2} = \frac{\pi^2}{6}',
        r'\sqrt[3]{x + y}',
        r'\begin{pmatrix} 1 & 2 \\ 3 & 4 \end{pmatrix}',
        r'\int_{0}^{\infty} e^{-x^2} dx',
        r'\frac{\frac{\frac{1}{2}}{3}}{4}',
        // Malformed / unclosed input must degrade safely without throwing.
        r'\frac{1}{ \sqrt{ \begin{bmatrix} a & b',
      ];
      for (final expr in expressions) {
        final box = layoutMathBox(
          expr,
          fontSize: 18,
          color: const Color(0xFF222222),
          maxWidth: 320,
        );
        expect(box.width, greaterThan(0));
        expect(box.height, greaterThan(0));
        expect(box.baseline.isFinite, isTrue);
        final recorder = ui.PictureRecorder();
        final canvas = Canvas(recorder);
        box.paint(canvas, Offset.zero);
        final pic = recorder.endRecording();
        pic.dispose();
        box.dispose();
      }
    });

    test('parseMarkdownDocument recognizes standalone display math blocks', () {
      final doc = parseMarkdownDocument(
        'Intro paragraph\n\n'
        r'$$\frac{a}{b} + \sqrt{c}$$'
        '\n\nOutro paragraph',
      );
      expect(doc.isFallback, isFalse);
      expect(doc.blocks.whereType<MarkdownMathBlock>(), hasLength(1));
      final mathBlock = doc.blocks.whereType<MarkdownMathBlock>().single;
      expect(mathBlock.latex, r'\frac{a}{b} + \sqrt{c}');

      // Paints end-to-end without exceptions.
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      paintMarkdownText(
        canvas,
        rect: const Rect.fromLTWH(0, 0, 320, 240),
        markdown: 'Title\n\n' r'$$\sum_{k=1}^n k = \frac{n(n+1)}{2}$$',
        fontSize: 15,
        lineHeight: 1.4,
        color: const Color(0xFF1F2328),
        align: TextAlignment.left,
        opacity: 1.0,
      );
      final pic = recorder.endRecording();
      pic.dispose();
    });
  });

  group('Sprint 5 Interactive Canvas Checkboxes, Paper Studio & Bulk Pages', () {
    test('toggleMarkdownTaskAt toggles exact task and ignores fenced code', () {
      const md =
          '# Checklist\n'
          '```\n- [ ] code block task\n```\n'
          '- [ ] First real task\n'
          '- [x] Second real task\n';
      final afterFirst = toggleMarkdownTaskAt(md, 0);
      expect(afterFirst, contains('- [ ] code block task'));
      expect(afterFirst, contains('- [x] First real task'));
      expect(afterFirst, contains('- [x] Second real task'));

      final afterSecond = toggleMarkdownTaskAt(afterFirst, 1);
      expect(afterSecond, contains('- [ ] Second real task'));

      // Must NOT corrupt Markdown links like `- [x](https://example.com)`!
      const withLink = '- [x](https://example.com)\n- [ ] Real task';
      final toggled = toggleMarkdownTaskAt(withLink, 0);
      expect(toggled, contains('- [x](https://example.com)'));
      expect(toggled, contains('- [x] Real task'));

      // Two display math spans on one line must NOT merge into a single math block.
      final multiMath = parseMarkdownDocument(r'$$a$$ and $$b$$');
      expect(multiMath.blocks.whereType<MarkdownMathBlock>(), isEmpty);

      // UTF-8 rune-safe truncation never exceeds byte budget even on CJK/emoji.
      final cjk = '量子力学与广义相对论' * 40;
      final truncated = truncateUtf8Bytes(cjk, 120);
      expect(truncated.length, lessThan(cjk.length));
      expect(truncated.endsWith('…'), isTrue);
    });

    test('EditorController toggles canvas task checkbox with Undo/Redo', () async {
      final harness = await createHarness();
      addTearDown(harness.dispose);

      await harness.workspace.createDocument(
        title: 'Task Canvas',
        kind: DocumentKind.paged,
      );
      final controller = harness.workspace.activeTab!;
      controller.addTextBox(
        '- [ ] Ship Sprint 5\n- [x] Verify tests',
        center: const Offset(200, 180),
        infinite: false,
      );
      final textEl =
          controller.page!.layers.first.elements.whereType<TextElement>().single;
      // Tap directly on the first checkbox near the left edge of the text box.
      final toggled = controller.tryToggleTaskCheckboxAt(
        Offset(textEl.x + 8, textEl.y + 10),
      );
      expect(toggled, isTrue);
      final updatedEl =
          controller.page!.layers.first.elements.whereType<TextElement>().single;
      expect(updatedEl.markdown, contains('- [x] Ship Sprint 5'));

      // Full Undo restores unchecked state cleanly.
      controller.undo();
      final undoneEl =
          controller.page!.layers.first.elements.whereType<TextElement>().single;
      expect(undoneEl.markdown, contains('- [ ] Ship Sprint 5'));
      await controller.flush();
    });

    test('PaperTone persists and bulk page duplicate/delete protects min 1 page', () async {
      final harness = await createHarness();
      addTearDown(harness.dispose);

      await harness.workspace.createDocument(
        title: 'Studio Notebook',
        kind: DocumentKind.paged,
      );
      final controller = harness.workspace.activeTab!;
      expect(controller.paperTone, PaperTone.paper);
      controller.setPaperTone(PaperTone.ivory);
      expect(controller.paperTone, PaperTone.ivory);
      expect(harness.repository.getSetting(paperToneSettingKey), 'ivory');

      controller.setPaperTone(PaperTone.slate);
      expect(controller.paperTone.isDark, isTrue);

      // Duplicate 1st page twice, then bulk-duplicate 2 pages -> 5 total pages!
      controller.duplicateCurrentPage();
      controller.duplicateCurrentPage();
      expect(controller.pages.length, 3);
      final firstTwo = {controller.pages[0].id, controller.pages[1].id};
      final dupCount = await controller.bulkDuplicatePages(firstTwo);
      expect(dupCount, 2);
      expect(controller.pages.length, 5);

      // Attempting to bulk-delete ALL 5 pages cleanly deletes 4 and keeps 1!
      final allIds = {for (final p in controller.pages) p.id};
      final delCount = await controller.bulkDeletePages(allIds);
      expect(delCount, 4);
      expect(controller.pages.length, 1);
      await controller.flush();
    });
  });
}
