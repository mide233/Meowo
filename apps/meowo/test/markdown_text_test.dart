import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/painting.dart'
    show TextAlign, TextDirection, TextPainter, TextSpan, TextStyle;
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/save_batch.dart';
import 'package:meowo/features/editor/asset_cache.dart';
import 'package:meowo/features/editor/markdown_text.dart';
import 'package:meowo/features/editor/page_painter.dart';
import 'package:meowo/features/editor/page_render.dart';
import 'package:meowo/features/editor/pdf_export_job.dart';
import 'package:meowo/ui/theme.dart';

import 'test_helpers.dart';

const int _kTestCachedMarkdownCodeUnits = 16000;

Future<Uint8List> _renderPixels({
  required ui.Size size,
  required void Function(ui.Canvas canvas) paint,
  ui.Color? background,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  if (background != null) {
    canvas.drawRect(ui.Offset.zero & size, ui.Paint()..color = background);
  }
  paint(canvas);
  final picture = recorder.endRecording();
  final image = await picture.toImage(size.width.round(), size.height.round());
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    return Uint8List.fromList(data!.buffer.asUint8List());
  } finally {
    image.dispose();
    picture.dispose();
  }
}

Future<Uint8List> _decodePngRgba(Uint8List png) async {
  final codec = await ui.instantiateImageCodec(png);
  try {
    final frame = await codec.getNextFrame();
    final image = frame.image;
    try {
      final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      return Uint8List.fromList(data!.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

TextAlign _legacyTextAlign(TextAlignment align) => switch (align) {
  TextAlignment.center => TextAlign.center,
  TextAlignment.right => TextAlign.right,
  TextAlignment.left => TextAlign.left,
};

TextPainter _referenceLegacyLayout({
  required String text,
  required double fontSize,
  required double lineHeight,
  required ui.Color color,
  required TextAlignment align,
  required double maxWidth,
  double opacity = 1,
}) {
  final painter = TextPainter(
    text: TextSpan(
      text: text.isEmpty ? ' ' : text,
      style: TextStyle(
        color: color.withValues(alpha: (color.a * opacity).clamp(0.0, 1.0)),
        fontSize: fontSize,
        height: lineHeight,
      ),
    ),
    textAlign: _legacyTextAlign(align),
    textDirection: TextDirection.ltr,
    maxLines: null,
  );
  painter.layout(maxWidth: maxWidth);
  return painter;
}

void _referenceLegacyPaintTextBlock(
  ui.Canvas canvas, {
  required ui.Rect rect,
  required String markdown,
  required double fontSize,
  required double lineHeight,
  required ui.Color color,
  required TextAlignment align,
  required double opacity,
  bool showOverflowMarker = true,
}) {
  if (rect.width <= 0 || rect.height <= 0) return;
  final painter = _referenceLegacyLayout(
    text: plainTextFromMarkdown(markdown),
    fontSize: fontSize,
    lineHeight: lineHeight,
    color: color,
    align: align,
    maxWidth: rect.width,
    opacity: opacity,
  );
  canvas.save();
  canvas.clipRect(rect);
  painter.paint(canvas, rect.topLeft);
  canvas.restore();
  if (showOverflowMarker && painter.height > rect.height + 0.5) {
    final marker = ui.Paint()
      ..color = AppColors.accent.withValues(alpha: opacity.clamp(0.0, 1.0));
    canvas.drawCircle(
      ui.Offset(rect.right - 5, rect.bottom - 5),
      3.5,
      marker,
    );
  }
  painter.dispose();
}

Future<Uint8List> _renderTextBlock({
  required String markdown,
  required ui.Size size,
  required ui.Rect rect,
  bool legacy = false,
  required double fontSize,
  required double lineHeight,
  required ui.Color color,
  required TextAlignment align,
  required double opacity,
  bool showOverflowMarker = true,
  ui.Color? background,
}) {
  return _renderPixels(
    size: size,
    background: background,
    paint: (canvas) {
      if (legacy) {
        _referenceLegacyPaintTextBlock(
          canvas,
          rect: rect,
          markdown: markdown,
          fontSize: fontSize,
          lineHeight: lineHeight,
          color: color,
          align: align,
          opacity: opacity,
          showOverflowMarker: showOverflowMarker,
        );
      } else {
        paintTextBlock(
          canvas,
          rect: rect,
          markdown: markdown,
          fontSize: fontSize,
          lineHeight: lineHeight,
          color: color,
          align: align,
          opacity: opacity,
          showOverflowMarker: showOverflowMarker,
        );
      }
    },
  );
}

Future<Uint8List> _paintRich(
  String markdown, {
  ui.Size size = const ui.Size(220, 120),
  ui.Rect? rect,
  double fontSize = 16,
  double lineHeight = 1.5,
  ui.Color color = const ui.Color(0xFF222222),
  TextAlignment align = TextAlignment.left,
  double opacity = 1,
  bool showOverflowMarker = false,
  ui.Color? background,
}) {
  return _renderTextBlock(
    markdown: markdown,
    size: size,
    rect: rect ?? (ui.Offset.zero & size),
    fontSize: fontSize,
    lineHeight: lineHeight,
    color: color,
    align: align,
    opacity: opacity,
    showOverflowMarker: showOverflowMarker,
    background: background,
  );
}

bool _allTransparent(Uint8List rgba) {
  for (var i = 3; i < rgba.length; i += 4) {
    if (rgba[i] != 0) return false;
  }
  return true;
}

int _inkCount(Uint8List rgba, {int threshold = 8}) {
  var count = 0;
  for (var i = 3; i < rgba.length; i += 4) {
    if (rgba[i] >= threshold) count++;
  }
  return count;
}

int _alphaAt(Uint8List rgba, int width, int x, int y) =>
    rgba[(y * width + x) * 4 + 3];

int _redAt(Uint8List rgba, int width, int x, int y) =>
    rgba[(y * width + x) * 4];

int _greenAt(Uint8List rgba, int width, int x, int y) =>
    rgba[(y * width + x) * 4 + 1];

int _blueAt(Uint8List rgba, int width, int x, int y) =>
    rgba[(y * width + x) * 4 + 2];

({int minX, int minY, int maxX, int maxY, int count}) _inkBounds(
  Uint8List rgba,
  int width,
  int height, {
  int threshold = 8,
}) {
  var minX = width;
  var minY = height;
  var maxX = -1;
  var maxY = -1;
  var count = 0;
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      if (_alphaAt(rgba, width, x, y) >= threshold) {
        count++;
        if (x < minX) minX = x;
        if (y < minY) minY = y;
        if (x > maxX) maxX = x;
        if (y > maxY) maxY = y;
      }
    }
  }
  return (minX: minX, minY: minY, maxX: maxX, maxY: maxY, count: count);
}

DocumentMeta _testDocument({
  required DocumentKind kind,
  String id = 'doc',
}) {
  return DocumentMeta(
    id: id,
    title: 'Rich text',
    kind: kind,
    createdAt: 1,
    updatedAt: 1,
    paper: PaperSpec.forRequest(preset: 'A4', background: PageBackground.blank),
    brushes: BrushSettings.defaults(),
    book: null,
  );
}

PageModel _testPage({
  required String markdown,
  double width = 200,
  double height = 160,
  double textX = 20,
  double textY = 20,
  double textW = 160,
  double textH = 120,
}) {
  return PageModel(
    id: 'page',
    index: 0,
    width: width,
    height: height,
    background: PageBackground.blank,
    isNotePage: false,
    sourceIndex: null,
    sourceAssetId: null,
    body: null,
    layers: [
      PageLayer(
        id: 'layer',
        index: 0,
        name: 'Layer',
        visible: true,
        locked: false,
        opacity: 1,
        elements: [
          TextElement(
            id: 'text',
            x: textX,
            y: textY,
            w: textW,
            h: textH,
            markdown: markdown,
            fontSize: 16,
            lineHeight: 1.5,
            color: const ui.Color(0xFF222222),
            align: TextAlignment.left,
            opacity: 1,
          ),
        ],
      ),
    ],
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('model parsing', () {
    test('parses blocks, inline styles, lists, quotes, code, tables and raw HTML', () {
      const markdown = r'''
# Heading *one*

Paragraph line1
line2 with **strong**, *em*, ***both***, ~~strike~~, `code`, [link](https://example.com/a), ![alt text](https://example.com/img.png), and <b>raw</b>.

- bullet
  - nested
- [x] done
- [ ] todo

5. five
6. six

> quoted **text**

```dart
final **not** parsed;
```

    indented code

---

| Name | Value |
|:-----|------:|
| **A** | 1 |
''';
      final doc = parseMarkdownDocument(markdown);
      expect(doc.isFallback, isFalse);
      expect(doc.blocks, isNotEmpty);

      final heading = doc.blocks.whereType<MarkdownHeadingBlock>().first;
      expect(heading.level, 1);
      expect(heading.plainText, 'Heading one');
      expect(heading.inlines.last.italic, isTrue);

      final paragraph = doc.blocks.whereType<MarkdownParagraphBlock>().first;
      expect(paragraph.plainText, contains('Paragraph line1\nline2 with strong'));
      final strong = paragraph.inlines.firstWhere((i) => i.text == 'strong');
      expect(strong.bold, isTrue);
      expect(strong.italic, isFalse);
      final em = paragraph.inlines.firstWhere((i) => i.text == 'em');
      expect(em.italic, isTrue);
      final both = paragraph.inlines.firstWhere((i) => i.text == 'both');
      expect(both.bold, isTrue);
      expect(both.italic, isTrue);
      final strike = paragraph.inlines.firstWhere((i) => i.text == 'strike');
      expect(strike.strikethrough, isTrue);
      final code = paragraph.inlines.firstWhere((i) => i.text == 'code');
      expect(code.code, isTrue);
      final link = paragraph.inlines.firstWhere((i) => i.text == 'link');
      expect(link.underline, isTrue);
      expect(paragraph.plainText, contains('alt text'));
      expect(paragraph.plainText, contains('<b>raw</b>'));
      expect(
        doc.blocks.whereType<MarkdownParagraphBlock>().map((b) => b.plainText).join('\n'),
        isNot(contains('https://')),
      );

      final listItems = doc.blocks.whereType<MarkdownListItemBlock>().toList();
      expect(listItems.where((i) => i.kind == MarkdownListKind.unordered).length, 2);
      final nested = listItems.firstWhere((i) => i.plainText == 'nested');
      expect(nested.indentLevel, 1);
      expect(nested.marker, '•');
      final done = listItems.firstWhere((i) => i.plainText == 'done');
      expect(done.kind, MarkdownListKind.task);
      expect(done.marker, '[x]');
      expect(done.checked, isTrue);
      final todo = listItems.firstWhere((i) => i.plainText == 'todo');
      expect(todo.kind, MarkdownListKind.task);
      expect(todo.marker, '[ ]');
      expect(todo.checked, isFalse);
      final ordered = listItems.where((i) => i.kind == MarkdownListKind.ordered).toList();
      expect(ordered.map((i) => i.marker).toList(), ['5.', '6.']);
      expect(ordered.map((i) => i.number).toList(), [5, 6]);
      expect(ordered.map((i) => i.plainText).toList(), ['five', 'six']);

      final quoteParagraph = doc.blocks
          .whereType<MarkdownParagraphBlock>()
          .firstWhere((b) => b.plainText == 'quoted text');
      expect(quoteParagraph.quoteDepth, 1);
      expect(quoteParagraph.inlines.map((i) => i.text).join(), 'quoted text');
      expect(quoteParagraph.inlines.last.bold, isTrue);

      final codeBlocks = doc.blocks.whereType<MarkdownCodeBlock>().toList();
      expect(codeBlocks, hasLength(2));
      expect(codeBlocks.first.language, 'dart');
      expect(codeBlocks.first.code, 'final **not** parsed;');
      expect(codeBlocks.last.code, 'indented code');

      expect(doc.blocks.whereType<MarkdownHorizontalRuleBlock>(), hasLength(1));

      final rows = doc.blocks.whereType<MarkdownTableRowBlock>().toList();
      expect(rows, hasLength(2));
      expect(rows.first.header, isTrue);
      expect(rows.first.cellTexts, ['Name', 'Value']);
      expect(rows.first.cells.every((cell) => cell.every((i) => i.bold)), isTrue);
      expect(rows.last.header, isFalse);
      expect(rows.last.cellTexts, ['A', '1']);
      expect(rows.last.cells.first.single.bold, isTrue);
      expect(rows.last.cells.last.single.bold, isFalse);
    });

    test('preserves escapes, raw HTML literals and immutable collections', () {
      final escaped = parseMarkdownDocument(r'a\*b &amp; c');
      expect(escaped.isFallback, isFalse);
      final paragraph = escaped.blocks.single as MarkdownParagraphBlock;
      expect(paragraph.plainText, 'a*b & c');

      final rawHtml = parseMarkdownDocument('<div>hello **world**</div>');
      expect(rawHtml.isFallback, isFalse);
      final rawParagraph = rawHtml.blocks.single as MarkdownParagraphBlock;
      expect(rawParagraph.plainText, '<div>hello **world**</div>');

      final doc = parseMarkdownDocument('# One\n\ntwo');
      expect(
        () => doc.blocks.add(const MarkdownHorizontalRuleBlock()),
        throwsUnsupportedError,
      );
      final heading = doc.blocks.first as MarkdownHeadingBlock;
      expect(
        () => heading.inlines.add(const MarkdownInline('x')),
        throwsUnsupportedError,
      );
    });

    test('plainTextFromMarkdown legacy output and page_painter export are unchanged', () {
      expect(
        plainTextFromMarkdown(
          '# Heading\n**bold** __u__ ~~s~~ `code` [label](https://example.com)',
        ),
        'Heading\nbold u s code label',
      );
      expect(plainTextFromMarkdown('a\n```dart\nb'), 'a\nb');
      expect(plainTextFromMarkdown('# One\ntext\n### Three'), 'One\ntext\nThree');
      expect(plainTextFromMarkdown('`a` and `b`'), 'a and b');
      expect(plainTextFromMarkdown('before\n```dart'), 'before\n');
      expect(plainTextFromMarkdown('before\n```'), 'before\n');
    });

    test('same input parses deterministically and caches short documents', () {
      const markdown = '**A** *b*';
      final first = parseMarkdownDocument(markdown);
      final second = parseMarkdownDocument(markdown);
      expect(identical(first, second), isTrue);
      final other = parseMarkdownDocument(markdown);
      expect(other.blocks.length, first.blocks.length);
      expect(
        (other.blocks.single as MarkdownParagraphBlock).inlines,
        (first.blocks.single as MarkdownParagraphBlock).inlines,
      );
    });

    test('unreferenced footnote definitions stay literal', () {
      final withParagraph = parseMarkdownDocument('hello\n\n[^1]: hidden note');
      expect(withParagraph.isFallback, isFalse);
      expect(
        withParagraph.blocks
            .whereType<MarkdownParagraphBlock>()
            .map((b) => b.plainText)
            .toList(),
        ['hello', '[^1]: hidden note'],
      );

      final standalone = parseMarkdownDocument('[^1]: hidden note');
      expect(standalone.isFallback, isFalse);
      expect(
        (standalone.blocks.single as MarkdownParagraphBlock).plainText,
        '[^1]: hidden note',
      );

      final singleWord = parseMarkdownDocument('[^1]: single');
      expect(singleWord.isFallback, isFalse);
      expect(
        (singleWord.blocks.single as MarkdownParagraphBlock).plainText,
        '[^1]: single',
      );
    });

    test('setext headings, nested blockquotes and loose list continuations parse', () {
      final setext = parseMarkdownDocument('Title\n=====\n\nSub\n---');
      expect(setext.isFallback, isFalse);
      final headings = setext.blocks.whereType<MarkdownHeadingBlock>().toList();
      expect(headings.map((h) => h.level).toList(), [1, 2]);
      expect(headings.map((h) => h.plainText).toList(), ['Title', 'Sub']);

      final quote = parseMarkdownDocument('> > nested');
      expect(quote.isFallback, isFalse);
      final quoteParagraph = quote.blocks.single as MarkdownParagraphBlock;
      expect(quoteParagraph.plainText, 'nested');
      expect(quoteParagraph.quoteDepth, 2);

      final loose = parseMarkdownDocument('- item\n\n  continuation');
      expect(loose.isFallback, isFalse);
      expect(loose.blocks, hasLength(2));
      final item = loose.blocks[0] as MarkdownListItemBlock;
      expect(item.plainText, 'item');
      expect(item.indentLevel, 0);
      final continuation = loose.blocks[1] as MarkdownParagraphBlock;
      expect(continuation.plainText, 'continuation');
      expect(continuation.indentLevel, 1);
    });

    test('block-only list items keep the parent marker before child blocks', () {
      for (final source in ['- - nested', '-\n  - nested']) {
        final doc = parseMarkdownDocument(source);
        expect(doc.isFallback, isFalse, reason: source);
        expect(doc.blocks, hasLength(2), reason: source);
        final parent = doc.blocks[0] as MarkdownListItemBlock;
        final nested = doc.blocks[1] as MarkdownListItemBlock;
        expect(parent.marker, '•');
        expect(parent.plainText, '');
        expect(parent.indentLevel, 0);
        expect(nested.plainText, 'nested');
        expect(nested.indentLevel, 1);
      }

      final quote = parseMarkdownDocument('- > quote');
      expect(quote.blocks[0], isA<MarkdownListItemBlock>());
      expect((quote.blocks[0] as MarkdownListItemBlock).plainText, '');
      final quoteParagraph = quote.blocks[1] as MarkdownParagraphBlock;
      expect(quoteParagraph.plainText, 'quote');
      expect(quoteParagraph.quoteDepth, 1);
      expect(quoteParagraph.indentLevel, 1);

      final heading = parseMarkdownDocument('- # heading');
      expect(heading.blocks[0], isA<MarkdownListItemBlock>());
      expect((heading.blocks[0] as MarkdownListItemBlock).plainText, '');
      final headingBlock = heading.blocks[1] as MarkdownHeadingBlock;
      expect(headingBlock.level, 1);
      expect(headingBlock.plainText, 'heading');
      expect(headingBlock.indentLevel, 1);
    });

    test('semantic plain text drops rich formatting markers', () {
      expect(
        plainTextForSemantics('# Title\n\n**Bold** *em* ~~strike~~ `code`'),
        'Title\nBold em strike code',
      );
      expect(
        plainTextForSemantics('[link](https://example.com)'),
        'link',
      );
      expect(plainTextForSemantics('![alt](img.png)'), 'alt');
      expect(plainTextForSemantics('- [x] done'), '[x] done');
      expect(plainTextForSemantics('- item'), '• item');
      expect(plainTextForSemantics('> quote'), 'quote');
    });
  });

  group('pathological guards and plain fast path', () {
    test('oversized, deeply nested, empty and whitespace inputs fall back to legacy plain layout', () async {
      final huge = 'a' * (kMaxRichMarkdownCodeUnits + 1);
      final hugeDoc = parseMarkdownDocument(huge);
      expect(hugeDoc.isFallback, isTrue);
      expect(hugeDoc.fallbackReason, MarkdownFallbackReason.tooLarge);

      final deep = '${List.filled(kMaxRichMarkdownNestingDepth + 4, '>').join(' ')} deep';
      final deepDoc = parseMarkdownDocument(deep);
      expect(deepDoc.isFallback, isTrue);
      expect(deepDoc.fallbackReason, MarkdownFallbackReason.tooDeep);

      for (final source in ['', '   ', ' \n\t ']) {
        final doc = parseMarkdownDocument(source);
        expect(doc.isFallback, isTrue);
        expect(doc.fallbackReason, MarkdownFallbackReason.empty);
      }

      const size = ui.Size(160, 60);
      const rect = ui.Rect.fromLTWH(0, 0, 140, 40);
      final cases = [
        (huge, 0.9, true),
        (deep, 0.8, true),
        ('', 0.7, false),
        ('   ', 0.6, false),
      ];
      for (final (markdown, opacity, marker) in cases) {
        final metrics = measureMarkdownText(
          markdown: markdown,
          maxWidth: rect.width,
          fontSize: 16,
          lineHeight: 1.5,
          color: const ui.Color(0xFF275D8C),
          align: TextAlignment.left,
          opacity: opacity,
        );
        expect(metrics.usedFallback, isTrue, reason: markdown);
        expect(metrics.usedPlainFastPath, isFalse, reason: markdown);
        final actual = await _renderTextBlock(
          markdown: markdown,
          size: size,
          rect: rect,
          fontSize: 16,
          lineHeight: 1.5,
          color: const ui.Color(0xFF275D8C),
          align: TextAlignment.left,
          opacity: opacity,
          showOverflowMarker: marker,
        );
        final expected = await _renderTextBlock(
          markdown: markdown,
          size: size,
          rect: rect,
          legacy: true,
          fontSize: 16,
          lineHeight: 1.5,
          color: const ui.Color(0xFF275D8C),
          align: TextAlignment.left,
          opacity: opacity,
          showOverflowMarker: marker,
        );
        expect(listEquals(actual, expected), isTrue, reason: markdown);
      }
    });

    test('unclosed/malformed fences stay safe without losing content', () {
      final doc = parseMarkdownDocument('```dart\n**not closed');
      expect(doc.isFallback, isFalse);
      final code = doc.blocks.whereType<MarkdownCodeBlock>().single;
      expect(code.code, contains('**not closed'));
    });

    test('quadratic parser inputs take fast plain or bounded fallback paths', () async {
      final watch = Stopwatch()..start();
      final asciiLetters = parseMarkdownDocument('a' * 99999);
      expect(watch.elapsedMilliseconds, lessThan(1000));
      expect(asciiLetters.isFallback, isFalse);
      final paragraph = asciiLetters.blocks.single as MarkdownParagraphBlock;
      expect(paragraph.plainText.length, 99999);

      watch.reset();
      final asciiDigits = parseMarkdownDocument('1' * 50000);
      expect(watch.elapsedMilliseconds, lessThan(1000));
      expect(asciiDigits.isFallback, isFalse);
      expect((asciiDigits.blocks.single as MarkdownParagraphBlock).plainText.length, 50000);

      watch.reset();
      final nestedList = parseMarkdownDocument('${'- ' * 20000}x');
      expect(watch.elapsedMilliseconds, lessThan(1000));
      expect(nestedList.isFallback, isTrue);
      expect(nestedList.fallbackReason, MarkdownFallbackReason.tooDeep);

      watch.reset();
      final mixedLongRun = parseMarkdownDocument('${'a' * 5000} **b**');
      expect(watch.elapsedMilliseconds, lessThan(1000));
      expect(mixedLongRun.isFallback, isTrue);
      expect(mixedLongRun.fallbackReason, MarkdownFallbackReason.complexity);

      // Near-threshold measure/paint smoke: exercises the legacy single
      // TextPainter fallback/fast path without hanging.
      final metrics = measureMarkdownText(
        markdown: 'a' * 99999,
        maxWidth: 300,
        fontSize: 16,
        lineHeight: 1.5,
        color: const ui.Color(0xFF222222),
        align: TextAlignment.left,
      );
      expect(metrics.usedPlainFastPath, isTrue);
      expect(metrics.height, greaterThan(0));
      final pixels = await _paintRich(
        '1' * 50000,
        size: const ui.Size(120, 40),
        rect: const ui.Rect.fromLTWH(0, 0, 100, 30),
        showOverflowMarker: true,
      );
      expect(_inkCount(pixels), greaterThan(0));
    });

    test('inline delimiter and span budgets stay bounded', () {
      final watch = Stopwatch()..start();
      final mergedBold = parseMarkdownDocument('***a***' * 100);
      expect(watch.elapsedMilliseconds, lessThan(1000));
      expect(mergedBold.isFallback, isFalse);
      final mergedParagraph = mergedBold.blocks.single as MarkdownParagraphBlock;
      expect(mergedParagraph.plainText, 'a' * 100);
      expect(mergedParagraph.inlines, hasLength(1));
      expect(mergedParagraph.inlines.single.bold, isTrue);
      expect(mergedParagraph.inlines.single.italic, isTrue);

      watch.reset();
      final repeatedBelow = parseMarkdownDocument('**a**' * 1000);
      expect(watch.elapsedMilliseconds, lessThan(1000));
      expect(repeatedBelow.isFallback, isFalse);

      watch.reset();
      final repeatedAbove = parseMarkdownDocument('**a**' * 3000);
      expect(watch.elapsedMilliseconds, lessThan(1000));
      expect(repeatedAbove.isFallback, isTrue);
      expect(repeatedAbove.fallbackReason, MarkdownFallbackReason.complexity);

      watch.reset();
      final alternatingBelow = parseMarkdownDocument('**a** *b* ' * 1000);
      expect(watch.elapsedMilliseconds, lessThan(1000));
      expect(alternatingBelow.isFallback, isFalse);

      watch.reset();
      final alternatingAbove = parseMarkdownDocument('**a** *b* ' * 2000);
      expect(watch.elapsedMilliseconds, lessThan(1000));
      expect(alternatingAbove.isFallback, isTrue);
      expect(alternatingAbove.fallbackReason, MarkdownFallbackReason.complexity);

      watch.reset();
      final linkSpans = parseMarkdownDocument(
        '[a](b) ' * (kMaxRichMarkdownInlineSpans ~/ 2 + 10),
      );
      expect(watch.elapsedMilliseconds, lessThan(1000));
      expect(linkSpans.isFallback, isTrue);
      expect(linkSpans.fallbackReason, MarkdownFallbackReason.complexity);
    });

    test('over block budget falls back to legacy plain layout', () {
      final markdown = List.filled(kMaxRichMarkdownBlocks + 1, 'p').join('\n\n');
      final watch = Stopwatch()..start();
      final doc = parseMarkdownDocument(markdown);
      expect(watch.elapsedMilliseconds, lessThan(2000));
      expect(doc.isFallback, isTrue);
      expect(doc.fallbackReason, MarkdownFallbackReason.tooManyBlocks);
    });

    test('parse cache evicts LRU entries and skips documents over 16000 code units', () {
      final originals = <MarkdownDocument>[];
      for (var i = 0; i < kMarkdownParseCacheCapacity + 2; i++) {
        originals.add(parseMarkdownDocument('lru paragraph $i'));
      }
      final evicted = parseMarkdownDocument('lru paragraph 0');
      expect(identical(evicted, originals[0]), isFalse);
      final stillCached = parseMarkdownDocument(
        'lru paragraph ${kMarkdownParseCacheCapacity + 1}',
      );
      expect(
        identical(stillCached, originals[kMarkdownParseCacheCapacity + 1]),
        isTrue,
      );

      final longSource = 'a' * (_kTestCachedMarkdownCodeUnits + 1);
      final firstLong = parseMarkdownDocument(longSource);
      final secondLong = parseMarkdownDocument(longSource);
      expect(identical(firstLong, secondLong), isFalse);

      final cachedSource = 'b' * _kTestCachedMarkdownCodeUnits;
      expect(
        identical(
          parseMarkdownDocument(cachedSource),
          parseMarkdownDocument(cachedSource),
        ),
        isTrue,
      );
    });

    test('parser exceptions fall back to legacy plain layout', () {
      final failed = parseMarkdownDocument(
        'failing **markdown**',
        parseOverride: (_) => throw StateError('boom'),
      );
      expect(failed.isFallback, isTrue);
      expect(failed.fallbackReason, MarkdownFallbackReason.parseError);
      final normal = parseMarkdownDocument('failing **markdown**');
      expect(normal.isFallback, isFalse);
      expect(normal.blocks, hasLength(1));
    });

    test('plain fast path is full-RGBA identical to legacy layout', () async {
      const size = ui.Size(180, 80);
      const cases = <({
        String markdown,
        ui.Rect rect,
        double fontSize,
        double lineHeight,
        ui.Color color,
        TextAlignment align,
        double opacity,
        bool marker,
        bool fastPath,
      })>[
        (
          markdown: 'Hello\nworld',
          rect: ui.Rect.fromLTWH(6, 8, 120, 60),
          fontSize: 16,
          lineHeight: 1.5,
          color: ui.Color(0xFF222222),
          align: TextAlignment.left,
          opacity: 1,
          marker: true,
          fastPath: true,
        ),
        (
          markdown: 'Hello\nworld',
          rect: ui.Rect.fromLTWH(6, 8, 120, 60),
          fontSize: 16,
          lineHeight: 1.5,
          color: ui.Color(0xFF222222),
          align: TextAlignment.center,
          opacity: 1,
          marker: true,
          fastPath: true,
        ),
        (
          markdown: 'Hello\nworld',
          rect: ui.Rect.fromLTWH(6, 8, 120, 60),
          fontSize: 16,
          lineHeight: 1.5,
          color: ui.Color(0xFF222222),
          align: TextAlignment.right,
          opacity: 1,
          marker: true,
          fastPath: true,
        ),
        (
          markdown: 'The quick brown fox\njumps over the lazy dog',
          rect: ui.Rect.fromLTWH(4, 6, 150, 68),
          fontSize: 14,
          lineHeight: 1.4,
          color: ui.Color(0x80275D8C),
          align: TextAlignment.center,
          opacity: 0.6,
          marker: true,
          fastPath: true,
        ),
        (
          markdown: '',
          rect: ui.Rect.fromLTWH(0, 0, 120, 40),
          fontSize: 16,
          lineHeight: 1.5,
          color: ui.Color(0xFF222222),
          align: TextAlignment.left,
          opacity: 0.8,
          marker: false,
          fastPath: false,
        ),
        (
          markdown: '   ',
          rect: ui.Rect.fromLTWH(0, 0, 120, 40),
          fontSize: 16,
          lineHeight: 1.5,
          color: ui.Color(0xFF222222),
          align: TextAlignment.right,
          opacity: 0.8,
          marker: false,
          fastPath: false,
        ),
        (
          markdown: 'line one\nline two\nline three',
          rect: ui.Rect.fromLTWH(10, 10, 80, 20),
          fontSize: 16,
          lineHeight: 1.5,
          color: ui.Color(0xFF222222),
          align: TextAlignment.left,
          opacity: 0.9,
          marker: true,
          fastPath: true,
        ),
        (
          markdown: 'line one\nline two\nline three',
          rect: ui.Rect.fromLTWH(10, 10, 80, 20),
          fontSize: 16,
          lineHeight: 1.5,
          color: ui.Color(0xFF222222),
          align: TextAlignment.left,
          opacity: 0.9,
          marker: false,
          fastPath: true,
        ),
      ];
      for (final c in cases) {
        final metrics = measureMarkdownText(
          markdown: c.markdown,
          maxWidth: c.rect.width,
          fontSize: c.fontSize,
          lineHeight: c.lineHeight,
          color: c.color,
          align: c.align,
          opacity: c.opacity,
        );
        expect(metrics.usedPlainFastPath, c.fastPath, reason: c.markdown);
        final actual = await _renderTextBlock(
          markdown: c.markdown,
          size: size,
          rect: c.rect,
          fontSize: c.fontSize,
          lineHeight: c.lineHeight,
          color: c.color,
          align: c.align,
          opacity: c.opacity,
          showOverflowMarker: c.marker,
        );
        final expected = await _renderTextBlock(
          markdown: c.markdown,
          size: size,
          rect: c.rect,
          legacy: true,
          fontSize: c.fontSize,
          lineHeight: c.lineHeight,
          color: c.color,
          align: c.align,
          opacity: c.opacity,
          showOverflowMarker: c.marker,
        );
        expect(listEquals(actual, expected), isTrue, reason: c.markdown);
      }
    });
  });

  group('rich painting', () {
    test('formatted text differs from plain and literal markers without raw markup', () async {
      const size = ui.Size(220, 80);
      final rich = await _paintRich('**bold** text', size: size);
      final plain = await _paintRich('bold text', size: size);
      final literal = await _renderPixels(
        size: size,
        paint: (canvas) {
          final painter = _referenceLegacyLayout(
            text: '**bold** text',
            fontSize: 16,
            lineHeight: 1.5,
            color: const ui.Color(0xFF222222),
            align: TextAlignment.left,
            maxWidth: 220,
          );
          painter.paint(canvas, ui.Offset.zero);
          painter.dispose();
        },
      );
      expect(listEquals(rich, plain), isFalse);
      expect(listEquals(rich, literal), isFalse);
      expect(_inkCount(rich), greaterThan(_inkCount(plain)));
      final doc = parseMarkdownDocument('**bold** text');
      final inlines = (doc.blocks.single as MarkdownParagraphBlock).inlines;
      expect(inlines.map((i) => i.text).join(), 'bold text');
      expect(inlines.map((i) => i.text).join(), isNot(contains('**')));

      final em = await _paintRich('*em*', size: const ui.Size(120, 60));
      final plainEm = await _paintRich('em', size: const ui.Size(120, 60));
      expect(listEquals(em, plainEm), isFalse);
      final code = await _paintRich('`code`', size: const ui.Size(120, 60));
      final plainCode = await _paintRich('code', size: const ui.Size(120, 60));
      expect(listEquals(code, plainCode), isFalse);
    });

    test('headings are taller and draw more ink than plain paragraphs', () async {
      const width = 260.0;
      final headingMetrics = measureMarkdownText(
        markdown: '# Heading',
        maxWidth: width,
        fontSize: 16,
        lineHeight: 1.5,
        color: const ui.Color(0xFF222222),
        align: TextAlignment.left,
      );
      final plainMetrics = measureMarkdownText(
        markdown: 'Heading',
        maxWidth: width,
        fontSize: 16,
        lineHeight: 1.5,
        color: const ui.Color(0xFF222222),
        align: TextAlignment.left,
      );
      expect(headingMetrics.usedPlainFastPath, isFalse);
      expect(plainMetrics.usedPlainFastPath, isTrue);
      expect(headingMetrics.height, greaterThan(plainMetrics.height));

      final heading = await _paintRich(
        '# Heading',
        size: const ui.Size(260, 120),
      );
      final plain = await _paintRich(
        'Heading',
        size: const ui.Size(260, 120),
      );
      expect(listEquals(heading, plain), isFalse);
      expect(_inkCount(heading), greaterThan(_inkCount(plain)));
      final headingBounds = _inkBounds(heading, 260, 120);
      final plainBounds = _inkBounds(plain, 260, 120);
      expect(
        headingBounds.maxY - headingBounds.minY,
        greaterThan(plainBounds.maxY - plainBounds.minY),
      );
    });

    test('alignment shifts formatted text bounding boxes', () async {
      const width = 200;
      const height = 60;
      final left = await _paintRich(
        '**Hello**',
        size: const ui.Size(200, 60),
        align: TextAlignment.left,
      );
      final center = await _paintRich(
        '**Hello**',
        size: const ui.Size(200, 60),
        align: TextAlignment.center,
      );
      final right = await _paintRich(
        '**Hello**',
        size: const ui.Size(200, 60),
        align: TextAlignment.right,
      );
      final leftBounds = _inkBounds(left, width, height);
      final centerBounds = _inkBounds(center, width, height);
      final rightBounds = _inkBounds(right, width, height);
      expect(leftBounds.count, greaterThan(0));
      expect(centerBounds.minX, greaterThan(leftBounds.minX));
      expect(rightBounds.minX, greaterThan(centerBounds.minX));
      expect(rightBounds.maxX, greaterThan(centerBounds.maxX));
    });

    test('code blocks draw a subtle rounded alpha tint with padding', () async {
      const size = ui.Size(240, 80);
      final codePixels = await _paintRich(
        '```\nconst x = 1;\n```',
        size: size,
      );
      // Background spans the block width with padding above the first glyph.
      expect(_alphaAt(codePixels, 240, 200, 2), greaterThan(0));
      expect(_alphaAt(codePixels, 240, 200, 2), lessThan(120));
      expect(_redAt(codePixels, 240, 200, 2), lessThan(120));
      expect(_greenAt(codePixels, 240, 200, 2), lessThan(120));
      expect(_blueAt(codePixels, 240, 200, 2), lessThan(120));
      // Rounded corner stays transparent.
      expect(_alphaAt(codePixels, 240, 0, 0), 0);
      // The tint is transparent-friendly: no opaque white fill anywhere.
      for (var i = 0; i < codePixels.length; i += 4) {
        final a = codePixels[i + 3];
        final r = codePixels[i];
        final g = codePixels[i + 1];
        final b = codePixels[i + 2];
        expect(a == 255 && r > 240 && g > 240 && b > 240, isFalse);
      }
      // Padding means ink starts below the top edge.
      final textInk = _inkCount(codePixels);
      expect(textInk, greaterThan(0));
      final plainPixels = await _paintRich('text', size: size);
      expect(_alphaAt(plainPixels, 240, 200, 2), 0);
      final inlineCode = await _paintRich('`code`', size: const ui.Size(140, 60));
      final plainCode = await _paintRich('code', size: const ui.Size(140, 60));
      expect(listEquals(inlineCode, plainCode), isFalse);
    });

    test('list and quote markers draw in the gutter', () async {
      const width = 200;
      const height = 60;
      final listPixels = await _paintRich('- item', size: const ui.Size(200, 60));
      var gutterInk = 0;
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < 14; x++) {
          if (_alphaAt(listPixels, width, x, y) >= 8) gutterInk++;
        }
      }
      expect(gutterInk, greaterThan(0));
      final listBounds = _inkBounds(listPixels, width, height);
      expect(listBounds.minX, lessThan(14));
      expect(listBounds.maxX, greaterThan(28));

      final orderedPixels = await _paintRich('5. five', size: const ui.Size(200, 60));
      final orderedBounds = _inkBounds(orderedPixels, width, height);
      expect(orderedBounds.minX, lessThan(14));
      expect(orderedBounds.maxX, greaterThan(28));

      final quotePixels = await _paintRich('> quote', size: const ui.Size(200, 60));
      var bestCoverage = 0;
      for (var x = 0; x < 13; x++) {
        var coverage = 0;
        for (var y = 0; y < 24; y++) {
          if (_alphaAt(quotePixels, width, x, y) >= 8) coverage++;
        }
        if (coverage > bestCoverage) bestCoverage = coverage;
      }
      expect(bestCoverage, greaterThanOrEqualTo(18));
      final quoteBounds = _inkBounds(quotePixels, width, height);
      expect(quoteBounds.maxX, greaterThan(14));
    });

    test('ordered and task markers stay single-line and fully painted', () async {
      double measureHeight(String markdown) {
        return measureMarkdownText(
          markdown: markdown,
          maxWidth: 260,
          fontSize: 16,
          lineHeight: 1.5,
          color: const ui.Color(0xFF222222),
          align: TextAlignment.left,
        ).height;
      }

      expect(measureHeight('item'), closeTo(24, 0.01));
      for (final marker in ['5.', '100.', '1000.', '100000.']) {
        expect(measureHeight('$marker item'), closeTo(24, 0.01), reason: marker);
      }
      for (final markdown in ['- [x] done', '- [ ] todo']) {
        expect(measureHeight(markdown), closeTo(24, 0.01), reason: markdown);
      }

      final pixels = await _paintRich(
        '100000. item',
        size: const ui.Size(260, 60),
      );
      final bounds = _inkBounds(pixels, 260, 60);
      expect(bounds.minX, lessThan(3));
      expect(bounds.maxX, greaterThan(65));
      expect(bounds.maxY, lessThan(24));
      var markerInk = 0;
      for (var y = 0; y < 24; y++) {
        for (var x = 30; x < 58; x++) {
          if (_alphaAt(pixels, 260, x, y) >= 8) markerInk++;
        }
      }
      expect(markerInk, greaterThan(0));

      final aligned = await _paintRich(
        '100000. item\n\n        continuation',
        size: const ui.Size(260, 100),
      );
      var lowerMinX = 260;
      for (var y = 30; y < 80; y++) {
        for (var x = 0; x < 260; x++) {
          if (_alphaAt(aligned, 260, x, y) >= 8 && x < lowerMinX) {
            lowerMinX = x;
          }
        }
      }
      expect(lowerMinX, greaterThan(100));
      expect(lowerMinX, lessThan(140));
    });

    test('block-only list items paint parent markers above child blocks', () async {
      final quotePixels = await _paintRich(
        '- > quote',
        size: const ui.Size(220, 120),
      );
      var parentInk = 0;
      for (var y = 0; y < 24; y++) {
        for (var x = 0; x < 14; x++) {
          if (_alphaAt(quotePixels, 220, x, y) >= 8) parentInk++;
        }
      }
      expect(parentInk, greaterThan(0));
      expect(_alphaAt(quotePixels, 220, 5, 28), 0);
      var quoteBarBelow = 0;
      for (var y = 30; y < 80; y++) {
        for (var x = 0; x < 12; x++) {
          if (_alphaAt(quotePixels, 220, x, y) >= 8) quoteBarBelow++;
        }
      }
      expect(quoteBarBelow, greaterThan(0));

      final headingPixels = await _paintRich(
        '- # heading',
        size: const ui.Size(220, 120),
      );
      var topMarkerInk = 0;
      for (var y = 0; y < 24; y++) {
        for (var x = 0; x < 14; x++) {
          if (_alphaAt(headingPixels, 220, x, y) >= 8) topMarkerInk++;
        }
      }
      var headingInkBelow = 0;
      for (var y = 28; y < 100; y++) {
        for (var x = 16; x < 220; x++) {
          if (_alphaAt(headingPixels, 220, x, y) >= 8) headingInkBelow++;
        }
      }
      expect(topMarkerInk, greaterThan(0));
      expect(headingInkBelow, greaterThan(0));

      final nestedPixels = await _paintRich(
        '- - nested',
        size: const ui.Size(220, 120),
      );
      // Nested marker/text sits below the parent marker line.
      var nestedBelow = 0;
      for (var y = 24; y < 80; y++) {
        for (var x = 20; x < 180; x++) {
          if (_alphaAt(nestedPixels, 220, x, y) >= 8) nestedBelow++;
        }
      }
      expect(nestedBelow, greaterThan(0));
    });

    test('nested blockquote depth two paints two gutter bars', () async {
      int maxCoverageInRange(Uint8List pixels, int startX, int endX) {
        var best = 0;
        for (var x = startX; x < endX; x++) {
          var coverage = 0;
          for (var y = 0; y < 24; y++) {
            if (_alphaAt(pixels, 220, x, y) >= 8) coverage++;
          }
          if (coverage > best) best = coverage;
        }
        return best;
      }

      final pixels = await _paintRich(
        '> > nested',
        size: const ui.Size(220, 60),
      );
      expect(maxCoverageInRange(pixels, 0, 12), greaterThanOrEqualTo(18));
      expect(maxCoverageInRange(pixels, 14, 26), greaterThanOrEqualTo(18));
    });

    test('table header is bolder than body row in painted output', () async {
      const markdown = '| W |\n|---|\n| W |';
      final doc = parseMarkdownDocument(markdown);
      final rows = doc.blocks.whereType<MarkdownTableRowBlock>().toList();
      expect(rows, hasLength(2));
      expect(rows.first.header, isTrue);
      expect(rows.last.header, isFalse);
      expect(rows.first.cells.single.single.bold, isTrue);
      expect(rows.last.cells.single.single.bold, isFalse);

      final pixels = await _paintRich(
        markdown,
        size: const ui.Size(160, 80),
      );
      var headerInk = 0;
      var bodyInk = 0;
      for (var y = 0; y < 24; y++) {
        for (var x = 0; x < 160; x++) {
          if (_alphaAt(pixels, 160, x, y) >= 8) headerInk++;
        }
      }
      for (var y = 27; y < 51; y++) {
        for (var x = 0; x < 160; x++) {
          if (_alphaAt(pixels, 160, x, y) >= 8) bodyInk++;
        }
      }
      expect(headerInk, greaterThan(0));
      expect(headerInk, greaterThan(bodyInk));
    });

    test('link underline, strikethrough and bold+italic paint distinctly', () async {
      final link = await _paintRich(
        '[link](https://example.com)',
        size: const ui.Size(140, 60),
      );
      final plainLink = await _paintRich(
        'link',
        size: const ui.Size(140, 60),
      );
      expect(listEquals(link, plainLink), isFalse);
      final linkBounds = _inkBounds(link, 140, 60);
      final plainLinkBounds = _inkBounds(plainLink, 140, 60);
      expect(linkBounds.maxY, greaterThan(plainLinkBounds.maxY));

      // Spaces in "a b" leave a gap in Ahem blocks where the line shows.
      final strike = await _paintRich(
        '~~a b~~',
        size: const ui.Size(140, 60),
      );
      final plainStrike = await _paintRich(
        'a b',
        size: const ui.Size(140, 60),
      );
      expect(listEquals(strike, plainStrike), isFalse);
      expect(_inkCount(strike), greaterThan(_inkCount(plainStrike)));

      final both = await _paintRich(
        '***both***',
        size: const ui.Size(140, 60),
      );
      final bold = await _paintRich(
        '**both**',
        size: const ui.Size(140, 60),
      );
      final italic = await _paintRich(
        '*both*',
        size: const ui.Size(140, 60),
      );
      expect(listEquals(both, bold), isFalse);
      expect(listEquals(both, italic), isFalse);
      expect(listEquals(bold, italic), isFalse);
    });

    test('paintBody skips infinite canvases with a non-null body', () async {
      const body = BodyText(
        x: 10,
        y: 10,
        w: 180,
        h: 80,
        markdown: '# Heading\n\n**bold**',
      );
      final page = PageModel(
        id: 'body-page',
        index: 0,
        width: 200,
        height: 120,
        background: PageBackground.blank,
        isNotePage: false,
        sourceIndex: null,
        sourceAssetId: null,
        body: body,
        layers: const [],
      );
      final infiniteDoc = _testDocument(kind: DocumentKind.infinite, id: 'inf');
      final pagedDoc = _testDocument(kind: DocumentKind.paged, id: 'paged');
      final infinitePixels = await _renderPixels(
        size: const ui.Size(200, 120),
        paint: (canvas) => paintBody(canvas, page, infiniteDoc),
      );
      expect(_allTransparent(infinitePixels), isTrue);
      final pagedPixels = await _renderPixels(
        size: const ui.Size(200, 120),
        paint: (canvas) => paintBody(canvas, page, pagedDoc),
      );
      expect(_inkCount(pagedPixels), greaterThan(0));
    });

    test('MarkdownTextPainter.shouldRepaint compares all visual fields', () {
      const base = MarkdownTextPainter(
        markdown: '**a**',
        fontSize: 16,
        lineHeight: 1.5,
        color: ui.Color(0xFF222222),
        align: TextAlignment.left,
      );
      const same = MarkdownTextPainter(
        markdown: '**a**',
        fontSize: 16,
        lineHeight: 1.5,
        color: ui.Color(0xFF222222),
        align: TextAlignment.left,
      );
      expect(base.shouldRepaint(same), isFalse);
      expect(
        base.shouldRepaint(
          const MarkdownTextPainter(
            markdown: '**b**',
            fontSize: 16,
            lineHeight: 1.5,
            color: ui.Color(0xFF222222),
            align: TextAlignment.left,
          ),
        ),
        isTrue,
      );
      expect(
        base.shouldRepaint(
          const MarkdownTextPainter(
            markdown: '**a**',
            fontSize: 18,
            lineHeight: 1.5,
            color: ui.Color(0xFF222222),
            align: TextAlignment.left,
          ),
        ),
        isTrue,
      );
      expect(
        base.shouldRepaint(
          const MarkdownTextPainter(
            markdown: '**a**',
            fontSize: 16,
            lineHeight: 1.8,
            color: ui.Color(0xFF222222),
            align: TextAlignment.left,
          ),
        ),
        isTrue,
      );
      expect(
        base.shouldRepaint(
          const MarkdownTextPainter(
            markdown: '**a**',
            fontSize: 16,
            lineHeight: 1.5,
            color: ui.Color(0xFFB3261E),
            align: TextAlignment.left,
          ),
        ),
        isTrue,
      );
      expect(
        base.shouldRepaint(
          const MarkdownTextPainter(
            markdown: '**a**',
            fontSize: 16,
            lineHeight: 1.5,
            color: ui.Color(0xFF222222),
            align: TextAlignment.center,
          ),
        ),
        isTrue,
      );
      expect(
        base.shouldRepaint(
          const MarkdownTextPainter(
            markdown: '**a**',
            fontSize: 16,
            lineHeight: 1.5,
            color: ui.Color(0xFF222222),
            align: TextAlignment.left,
            opacity: 0.5,
          ),
        ),
        isTrue,
      );
      expect(
        base.shouldRepaint(
          const MarkdownTextPainter(
            markdown: '**a**',
            fontSize: 16,
            lineHeight: 1.5,
            color: ui.Color(0xFF222222),
            align: TextAlignment.left,
            showOverflowMarker: true,
          ),
        ),
        isTrue,
      );
      expect(
        base.shouldRepaint(
          const MarkdownTextPainter(
            markdown: '**a**',
            fontSize: 16,
            lineHeight: 1.5,
            color: ui.Color(0xFF222222),
            align: TextAlignment.left,
            fillBlockWidth: true,
          ),
        ),
        isTrue,
      );
    });

    test('horizontal rule draws an alpha-derived line across the block', () async {
      final pixels = await _paintRich('---', size: const ui.Size(140, 40));
      expect(_inkCount(pixels), greaterThan(80));
      final bounds = _inkBounds(pixels, 140, 40);
      expect(bounds.maxX - bounds.minX, greaterThan(120));
      expect(bounds.minY, greaterThan(0));
    });

    test('opacity zero leaves canvas unchanged and half opacity scales alpha', () async {
      const markdown = '- *em* item\n\n> quote';
      final zero = await _paintRich(markdown, opacity: 0, size: const ui.Size(220, 120));
      expect(_allTransparent(zero), isTrue);

      final full = await _paintRich(markdown, opacity: 1, size: const ui.Size(220, 120));
      final half = await _paintRich(markdown, opacity: 0.5, size: const ui.Size(220, 120));
      var maxFull = 0;
      var maxHalf = 0;
      for (var i = 3; i < full.length; i += 4) {
        if (full[i] > maxFull) maxFull = full[i];
        if (half[i] > maxHalf) maxHalf = half[i];
      }
      expect(maxFull, 255);
      expect(maxHalf, inInclusiveRange(120, 136));
      // Code tint also scales with opacity and stays translucent.
      final codeFull = await _paintRich(
        '```\ncode\n```',
        size: const ui.Size(220, 60),
        opacity: 1,
      );
      final codeHalf = await _paintRich(
        '```\ncode\n```',
        size: const ui.Size(220, 60),
        opacity: 0.5,
      );
      final tintFull = _alphaAt(codeFull, 220, 200, 2);
      final tintHalf = _alphaAt(codeHalf, 220, 200, 2);
      expect(tintFull, greaterThan(0));
      expect(tintHalf, greaterThan(0));
      expect(
        tintHalf,
        inInclusiveRange((tintFull * 0.4).floor(), (tintFull * 0.65).ceil()),
      );
    });

    test('overflow dot appears only when overflowed and can be hidden', () async {
      const markdown = '**x**';
      const width = 100;
      const height = 20;
      final rect = ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble());
      final overflow = await _paintRich(
        markdown,
        size: ui.Size(width.toDouble(), height.toDouble()),
        rect: rect,
        showOverflowMarker: true,
        opacity: 0.5,
      );
      final dotX = (rect.right - 5).round();
      final dotY = (rect.bottom - 5).round();
      final dotAlpha = _alphaAt(overflow, width, dotX, dotY);
      expect(dotAlpha, inInclusiveRange(118, 136));
      // ImageByteFormat.rawRgba is premultiplied.
      final rScale = dotAlpha / 255.0;
      expect(
        _redAt(overflow, width, dotX, dotY),
        inInclusiveRange((180 * rScale).round() - 3, (180 * rScale).round() + 3),
      );
      expect(
        _greenAt(overflow, width, dotX, dotY),
        inInclusiveRange((105 * rScale).round() - 3, (105 * rScale).round() + 3),
      );
      expect(
        _blueAt(overflow, width, dotX, dotY),
        inInclusiveRange((42 * rScale).round() - 3, (42 * rScale).round() + 3),
      );

      final hidden = await _paintRich(
        markdown,
        size: ui.Size(width.toDouble(), height.toDouble()),
        rect: rect,
        showOverflowMarker: false,
      );
      expect(_alphaAt(hidden, width, dotX, dotY), 0);

      final zeroOpacity = await _paintRich(
        markdown,
        size: ui.Size(width.toDouble(), height.toDouble()),
        rect: rect,
        showOverflowMarker: true,
        opacity: 0,
      );
      expect(_allTransparent(zeroOpacity), isTrue);

      final tallRect = ui.Rect.fromLTWH(0, 0, width.toDouble(), 220);
      final noOverflow = await _paintRich(
        markdown,
        size: const ui.Size(100, 220),
        rect: tallRect,
        showOverflowMarker: true,
      );
      expect(_alphaAt(noOverflow, width, dotX, 215), 0);
    });

    test('rich rendering clips to rect and keeps transparent canvas alpha zero', () async {
      const width = 160;
      const height = 100;
      final rect = ui.Rect.fromLTWH(20, 20, 80, 30);
      final pixels = await _paintRich(
        '# Heading\n\n**bold** `code`\n\n> quote\n\n- item',
        size: const ui.Size(160, 100),
        rect: rect,
        showOverflowMarker: true,
      );
      for (var y = 0; y < height; y++) {
        for (var x = 0; x < width; x++) {
          final inside =
              x >= rect.left &&
              x < rect.right &&
              y >= rect.top &&
              y < rect.bottom;
          if (!inside) {
            expect(_alphaAt(pixels, width, x, y), 0, reason: '($x,$y)');
          }
        }
      }
      var insideInk = 0;
      for (var y = rect.top.round(); y < rect.bottom.round(); y++) {
        for (var x = rect.left.round(); x < rect.right.round(); x++) {
          if (_alphaAt(pixels, width, x, y) >= 8) insideInk++;
        }
      }
      expect(insideInk, greaterThan(0));

      // Rich decoration blocks also stay transparent outside their box.
      final codePixels = await _paintRich(
        '```\ncode\n```',
        size: const ui.Size(180, 80),
        rect: ui.Rect.fromLTWH(10, 10, 100, 40),
      );
      expect(_alphaAt(codePixels, 180, 0, 0), 0);
      expect(_alphaAt(codePixels, 180, 170, 70), 0);
      expect(_alphaAt(codePixels, 180, 20, 40), greaterThan(0));
    });

    test('one thousand blocks lay out fully and paint safely', () {
      final markdown = List.generate(
        1000,
        (i) => 'Paragraph $i with **bold** and `code`',
      ).join('\n\n');
      final doc = parseMarkdownDocument(markdown);
      expect(doc.isFallback, isFalse);
      expect(doc.blocks, hasLength(1000));
      final metrics = measureMarkdownText(
        markdown: markdown,
        maxWidth: 180,
        fontSize: 16,
        lineHeight: 1.5,
        color: const ui.Color(0xFF222222),
        align: TextAlignment.left,
      );
      expect(metrics.blockCount, 1000);
      expect(metrics.overflow, isFalse);
      expect(metrics.height, greaterThan(1000 * 24.0));
      expect(metrics.usedPlainFastPath, isFalse);
      expect(
        () => paintTextBlock(
          ui.Canvas(ui.PictureRecorder()),
          rect: const ui.Rect.fromLTWH(0, 0, 180, 100),
          markdown: markdown,
          fontSize: 16,
          lineHeight: 1.5,
          color: const ui.Color(0xFF222222),
          align: TextAlignment.left,
          opacity: 1,
        ),
        returnsNormally,
      );
    });
  });

  group('export parity', () {
    test('paged PNG and PDF overlay PNG match RGBA for rich text pages', () async {
      final doc = _testDocument(kind: DocumentKind.paged);
      final page = _testPage(
        markdown: '# Title\n\n**bold** *em* `code`\n\n- item\n\n> quote',
      );
      final pagedPng = await renderPagedPagePng(
        document: doc,
        page: page,
        images: const {},
        pixelRatio: 1,
      );
      final overlayPng = await renderPageOverlayPng(
        document: doc,
        page: page,
        images: const {},
        includeBackground: true,
        dpi: 72,
      );
      final pagedRgba = await _decodePngRgba(pagedPng);
      final overlayRgba = await _decodePngRgba(overlayPng);
      expect(listEquals(pagedRgba, overlayRgba), isTrue);
    });

    test('formatted export differs from plain and transparent overlay stays transparent outside text', () async {
      final doc = _testDocument(kind: DocumentKind.paged);
      final richPage = _testPage(markdown: '**bold**');
      final plainPage = _testPage(markdown: 'bold');
      final richPng = await renderPageOverlayPng(
        document: doc,
        page: richPage,
        images: const {},
        includeBackground: false,
        dpi: 72,
      );
      final plainPng = await renderPageOverlayPng(
        document: doc,
        page: plainPage,
        images: const {},
        includeBackground: false,
        dpi: 72,
      );
      final richRgba = await _decodePngRgba(richPng);
      final plainRgba = await _decodePngRgba(plainPng);
      expect(listEquals(richRgba, plainRgba), isFalse);
      // Outside the text element box the overlay is fully transparent.
      expect(_alphaAt(richRgba, 200, 0, 0), 0);
      expect(_alphaAt(richRgba, 200, 199, 159), 0);
      expect(_alphaAt(richRgba, 200, 180, 20), 0);
      var textAlpha = 0;
      for (var i = 3; i < richRgba.length; i += 4) {
        if (richRgba[i] > textAlpha) textAlpha = richRgba[i];
      }
      expect(textAlpha, greaterThan(200));

      final codePage = _testPage(markdown: '```\ncode\n```');
      final codePng = await renderPageOverlayPng(
        document: doc,
        page: codePage,
        images: const {},
        includeBackground: false,
        dpi: 72,
      );
      final codeRgba = await _decodePngRgba(codePng);
      expect(_alphaAt(codeRgba, 200, 0, 0), 0);
      // Decoration is translucent rather than an opaque white block.
      var translucent = false;
      for (var i = 3; i < codeRgba.length; i += 4) {
        if (codeRgba[i] > 0 && codeRgba[i] < 80) translucent = true;
        final r = codeRgba[i - 3];
        final g = codeRgba[i - 2];
        final b = codeRgba[i - 1];
        expect(codeRgba[i] == 255 && r > 240 && g > 240 && b > 240, isFalse);
      }
      expect(translucent, isTrue);
    });

    test('infinite region export keeps rich text offset and transparent outside', () async {
      final doc = _testDocument(kind: DocumentKind.infinite);
      final page = PageModel(
        id: 'page',
        index: 0,
        width: 600,
        height: 400,
        background: PageBackground.blank,
        isNotePage: false,
        sourceIndex: null,
        sourceAssetId: null,
        body: null,
        layers: [
          PageLayer(
            id: 'layer',
            index: 0,
            name: 'Layer',
            visible: true,
            locked: false,
            opacity: 1,
            elements: const [
              TextElement(
                id: 'text',
                x: 100,
                y: 100,
                w: 200,
                h: 100,
                markdown: '# **Rich**\n\nbody',
              ),
            ],
          ),
        ],
      );
      final regionPng = await renderInfiniteRegionPng(
        document: doc,
        page: page,
        images: const {},
        region: const ui.Rect.fromLTWH(100, 100, 200, 100),
        pixelRatio: 1,
        paintBackground: false,
      );
      final shiftedPng = await renderInfiniteRegionPng(
        document: doc,
        page: page,
        images: const {},
        region: const ui.Rect.fromLTWH(90, 100, 200, 100),
        pixelRatio: 1,
        paintBackground: false,
      );
      final emptyPng = await renderInfiniteRegionPng(
        document: doc,
        page: page,
        images: const {},
        region: const ui.Rect.fromLTWH(0, 0, 80, 80),
        pixelRatio: 1,
        paintBackground: false,
      );
      final regionRgba = await _decodePngRgba(regionPng);
      final shiftedRgba = await _decodePngRgba(shiftedPng);
      final emptyRgba = await _decodePngRgba(emptyPng);
      expect(_allTransparent(emptyRgba), isTrue);
      final regionBounds = _inkBounds(regionRgba, 200, 100);
      final shiftedBounds = _inkBounds(shiftedRgba, 200, 100);
      expect(regionBounds.count, greaterThan(0));
      expect(shiftedBounds.count, greaterThan(0));
      expect(shiftedBounds.minX - regionBounds.minX, inInclusiveRange(8, 12));
      // Overlay export matches the region renderer at 72 DPI.
      final overlayPng = await renderPageOverlayPng(
        document: doc,
        page: page,
        images: const {},
        region: const ui.Rect.fromLTWH(100, 100, 200, 100),
        includeBackground: false,
        dpi: 72,
      );
      final overlayRgba = await _decodePngRgba(overlayPng);
      expect(listEquals(overlayRgba, regionRgba), isTrue);
    });

    test('PdfExportJob renders rich markdown text successfully', () async {
      final harness = await createHarness();
      addTearDown(harness.dispose);
      final repo = harness.repository;
      final created = repo.createDocument(title: 'Rich export', kind: DocumentKind.paged);
      final docId = created.document.id;
      final page = repo.getPage(docId, pageId: created.pages.single.id);
      final layer = page.layers.single.id;
      repo.saveDocument(
        docId,
        SaveBatch()
          ..upsertElement(
            layer,
            0,
            const TextElement(
              id: 'rich-text',
              x: 60,
              y: 80,
              w: 260,
              h: 80,
              markdown: 'Export **test**',
            ),
          ),
      );
      final opened = repo.openDocument(docId);
      final cache = AssetImageCache(repository: repo, documentId: docId);
      addTearDown(cache.dispose);
      final target = File('${harness.dir.path}/rich-out.pdf');
      final job = PdfExportJob(
        repository: repo,
        documentId: docId,
        meta: opened.document,
        pages: opened.pages,
        pageIndexes: const [0],
        targetPath: target.path,
        overwrite: false,
        assetCache: cache,
      );
      addTearDown(job.dispose);
      final result = await job.run();
      expect(result.ok, isTrue);
      expect(result.cancelled, isFalse);
      expect(result.exportedPages, [1]);
      expect(result.warnings, isEmpty);
      expect(target.existsSync(), isTrue);
      expect(target.lengthSync(), greaterThan(1000));
    });
  });
}
