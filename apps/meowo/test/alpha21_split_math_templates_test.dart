import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/editor_screen.dart';
import 'package:meowo/features/editor/markdown_text.dart';
import 'package:meowo/features/editor/math_text.dart';
import 'package:meowo/features/editor/page_painter.dart';

import 'test_helpers.dart';

void main() {
  test('renderLatexToUnicode formats common academic formulas safely', () {
    expect(renderLatexToUnicode(r'E = mc^2'), 'E = mc²');
    expect(
      renderLatexToUnicode(r'\alpha + \beta \leq \gamma'),
      'α + β ≤ γ',
    );
    expect(renderLatexToUnicode(r'\frac{1}{2} + \sqrt{\pi}'), '½ + √π');
    expect(
      renderLatexToUnicode(r'\sum_{i=0}^{n} x_i = \infty'),
      '∑ᵢ₌₀ⁿ xᵢ = ∞',
    );
    // Malformed / unclosed braces never throw.
    expect(renderLatexToUnicode(r'\frac{a{b'), isNotEmpty);
  });

  test('Markdown parser renders inline/block math and grid-bordered tables', () {
    const src = '''
# Physics & Table

Energy is \$E = mc^2\$ and \$\$\\alpha + \\beta = \\pi\$\$.

| Variable | Meaning |
| --- | --- |
| \$m\$ | Mass |
| \$c\$ | Speed of light |
''';
    final doc = parseMarkdownDocument(src);
    expect(doc.isFallback, isFalse);
    final paragraphs = doc.blocks.whereType<MarkdownParagraphBlock>().toList();
    expect(paragraphs, isNotEmpty);
    expect(paragraphs.first.inlines.any((i) => i.math && i.text == 'E = mc²'), isTrue);
    expect(paragraphs.first.inlines.any((i) => i.math && i.text == 'α + β = π'), isTrue);

    final tableRows = doc.blocks.whereType<MarkdownTableRowBlock>().toList();
    expect(tableRows, hasLength(3));
    expect(tableRows.first.header, isTrue);

    // Painting into a PictureRecorder exercises both math spans and grid table cells.
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    paintMarkdownText(
      canvas,
      rect: const Rect.fromLTWH(0, 0, 420, 300),
      markdown: src,
      fontSize: 15,
      lineHeight: 1.4,
      color: const Color(0xFF222222),
      align: TextAlignment.left,
      opacity: 1,
    );
    final picture = recorder.endRecording();
    picture.dispose();
  });

  test('Extended vector paper templates paint cleanly without error', () {
    for (final bg in PageBackground.values) {
      final recorder = ui.PictureRecorder();
      final canvas = Canvas(recorder);
      paintPaperBackground(canvas, const Rect.fromLTWH(0, 0, 595, 842), bg);
      recorder.endRecording().dispose();
    }
  });

  testWidgets(
    'Split-screen creates linked Cornell companion notebook, renders dual panes, and supports cross-pane quote',
    (tester) async {
      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() async => harness.dispose());

      await tester.runAsync(
        () => harness.workspace.createDocument(
          title: 'Quantum Mechanics',
          kind: DocumentKind.paged,
        ),
      );

      setTestSurface(tester, const Size(1280, 800));
      await pumpMeowoApp(tester, harness);

      // Single pane initially; split toggle button is visible on tablet/desktop width.
      expect(find.byType(EditorScreen), findsOneWidget);
      final splitBtn = find.byKey(const ValueKey('tabs-split-toggle'));
      expect(splitBtn, findsOneWidget);

      await tester.tap(splitBtn);
      await tester.pumpAndSettle();

      // Opens split screen with the Library picker in the empty right pane
      // (no silent auto-creation of a Cornell note).
      expect(harness.workspace.isSplitScreen, isTrue);
      expect(harness.workspace.secondaryTab, isNull);
      expect(find.byKey(const ValueKey('meowo-split-view')), findsOneWidget);
      expect(find.byKey(const ValueKey('split-screen-divider')), findsOneWidget);
      expect(find.byKey(const ValueKey('split-library-picker-pane')), findsOneWidget);

      // Explicitly tap '+ New companion note' in the right split picker.
      await tester.tap(find.byKey(const ValueKey('split-create-companion-btn')));
      await tester.pumpAndSettle();
      expect(harness.workspace.secondaryTab, isNotNull);
      expect(
        harness.workspace.secondaryTab!.page!.background,
        PageBackground.cornell,
      );
      expect(find.byType(EditorScreen), findsNWidgets(2));

      // Cross-pane quote appends formatted blockquote into companion notebook.
      final companion = harness.workspace.secondaryTab!;
      expect(
        companion.appendQuotedText(
          'Wave-particle duality',
          sourceLabel: 'Quantum Mechanics · p.1',
        ),
        isTrue,
      );
      final quotes = companion.page!.layers.first.elements
          .whereType<TextElement>()
          .toList();
      expect(quotes, hasLength(1));
      expect(quotes.first.markdown, contains('> Wave-particle duality'));
      expect(quotes.first.markdown, contains('Quantum Mechanics · p.1'));

      // Swap panes and resize split ratio cleanly.
      final leftBefore = harness.workspace.activeTab;
      await tester.tap(find.byKey(const ValueKey('tabs-split-swap')));
      await tester.pumpAndSettle();
      expect(harness.workspace.secondaryTab, same(leftBefore));

      harness.workspace.setSplitRatio(0.6);
      expect(harness.workspace.splitRatio, closeTo(0.6, 0.001));

      // Close split screen cleanly.
      await tester.tap(find.byKey(const ValueKey('tabs-split-toggle')));
      await tester.pumpAndSettle();
      expect(harness.workspace.isSplitScreen, isFalse);
      expect(find.byType(EditorScreen), findsOneWidget);
    },
  );
}
