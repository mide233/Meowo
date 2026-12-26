import 'package:flutter_test/flutter_test.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:meowo/features/outline/outline_block_model.dart';
import 'package:meowo/features/outline/outline_markdown_codec.dart';
import 'package:meowo/features/outline/outline_markdown_engine.dart';
import 'package:meowo/features/outline/outline_markdown_utils.dart';

List<md.Element> _findElements(List<md.Node> nodes, String tag) {
  final out = <md.Element>[];
  void walk(List<md.Node> list) {
    for (final n in list) {
      if (n is md.Element) {
        if (n.tag == tag) out.add(n);
        if (n.children != null) walk(n.children!);
      }
    }
  }
  walk(nodes);
  return out;
}

void main() {
  group('Outline normalizePastedMarkdown (shared/editor/lib/markdown/normalize.test.ts)', () {
    test('wraps standalone checkboxes with list item prefix', () {
      expect(normalizePastedMarkdown('[x] Task one'), '- [x] Task one');
      expect(normalizePastedMarkdown('[X] Task two'), '- [X] Task two');
      expect(normalizePastedMarkdown('[ ] Task three'), '- [ ] Task three');
      expect(normalizePastedMarkdown('[_] Task four'), '- [_] Task four');
      expect(normalizePastedMarkdown('[-] Task five'), '- [-] Task five');
      expect(
        normalizePastedMarkdown('[x] Task one\n[X] Task two\n[ ] Task three'),
        '- [x] Task one\n- [X] Task two\n- [ ] Task three',
      );
      expect(normalizePastedMarkdown(' [x] Task with spaces'), '- [x] Task with spaces');
      expect(normalizePastedMarkdown('- [x] Already in list'), '- [x] Already in list');
      expect(normalizePastedMarkdown('[x]'), '[x]');
      expect(normalizePastedMarkdown('[x] '), '- [x]');
      expect(normalizePastedMarkdown('  [x] Task'), '  [x] Task');
    });

    test('normalizes 3+ consecutive newlines to hard break', () {
      expect(normalizePastedMarkdown('Line one\n\n\nLine two'), 'Line one\n\n\\\nLine two');
      expect(normalizePastedMarkdown('Line one\n\n\n\nLine two'), 'Line one\n\n\\\nLine two');
      expect(normalizePastedMarkdown('Line one\n\n\n\n\nLine two'), 'Line one\n\n\\\nLine two');
      expect(normalizePastedMarkdown('Line one\nLine two'), 'Line one\nLine two');
      expect(normalizePastedMarkdown('Line one\n\nLine two'), 'Line one\n\nLine two');
      expect(
        normalizePastedMarkdown('Line one\n\n\nLine two\n\n\n\nLine three'),
        'Line one\n\n\\\nLine two\n\n\\\nLine three',
      );
    });

    test('combined normalization and edge cases', () {
      expect(
        normalizePastedMarkdown('[x] Task one\n\n\n[X] Task two'),
        '- [x] Task one\n\n- [X] Task two',
      );
      expect(
        normalizePastedMarkdown('Regular text\n\n\n[x] Checkbox task\n\n\nMore text'),
        'Regular text\n\n- [x] Checkbox task\n\n\\\nMore text',
      );
      expect(normalizePastedMarkdown('Text\n[x] Task'), 'Text\n- [x] Task');
      expect(normalizePastedMarkdown('Text one\n\n\nText two'), 'Text one\n\n\\\nText two');
      expect(normalizePastedMarkdown(''), '');
      expect(normalizePastedMarkdown('Just regular text'), 'Just regular text');
      expect(normalizePastedMarkdown('\n\n\n'), '\n\n\\\n');
    });
  });

  group('Outline isMarkdown (shared/editor/lib/isMarkdown.test.ts)', () {
    test('matches all 14 upstream detection assertions', () {
      expect(isMarkdown(''), isFalse);
      expect(isMarkdown('plain text'), isFalse);
      expect(isMarkdown('- item one\n- item two\n  - nested item'), isTrue);
      expect(isMarkdown('```javascript\nthis is code\n```'), isTrue);
      expect(isMarkdown(r'$i$'), isTrue);
      expect(isMarkdown('\$0.00\nrandom content\n\$1.00'), isFalse);
      expect(isMarkdown('-\$187.55\t-\$91.93'), isFalse);
      expect(isMarkdown('-\$187.55\t-\$91.93\n-\$2,222.97\t-\$4,109.98'), isFalse);
      expect(isMarkdown(r'It costs $10 or $20'), isFalse);
      expect(isMarkdown('```\nthis is not code\n'), isFalse);
      expect(isMarkdown('# Heading 1'), isTrue);
      expect(isMarkdown('## Heading 2'), isTrue);
      expect(isMarkdown('### Heading 3'), isTrue);
      expect(
        isMarkdown(
          '\n|NAME|TYPE|CLUSTER-IP|EXTERNAL-IP|PORT(S)|AGE|\n'
          '|-|-|-|-|-|-|\n'
          '|rancher-webhook|ClusterIP|10.43.198.97|<none>|443/TCP|258d|\n'
          '|rancher|ClusterIP|10.43.50.214|<none>|80/TCP,443/TCP|258d|\n',
        ),
        isTrue,
      );
      expect(
        isMarkdown(
          '\n| Product | Price (\$) | Inventory |\n'
          '|---------|----------:|----------:|\n'
          '| Laptop | 899.99 | 52 |\n'
          '| Wireless Mouse | 24.99 | 120 |',
        ),
        isTrue,
      );
      expect(isMarkdown('Test #hashtag'), isFalse);
      expect(isMarkdown(' #hashtag'), isFalse);
      expect(isMarkdown('[title](http://www.google.com)'), isTrue);
      expect(isMarkdown('[title](/doc/mydoc-234tnes)'), isTrue);
      expect(isMarkdown('![alt](/coolimage.png)'), isTrue);
      expect(isMarkdown('![alt](https://www.google.com/coolimage.png)'), isTrue);
    });
  });

  group('Outline headingToSlug (shared/editor/lib/headingToSlug.test.ts)', () {
    test('generates unique prefixed slugs', () {
      expect(headingToSlug('Getting Started'), 'h-getting-started');
      expect(headingToSlug('Notes', 2), 'h-notes-2');

      final s1 = OutlineHeadingSlugger();
      expect(['One', 'Two'].map(s1.slug).toList(), ['h-one', 'h-two']);

      final s2 = OutlineHeadingSlugger();
      expect(['Notes', 'Notes', 'Notes'].map(s2.slug).toList(), [
        'h-notes',
        'h-notes-1',
        'h-notes-2',
      ]);

      final s3 = OutlineHeadingSlugger();
      expect(['Setup', 'Setup', 'Setup 1'].map(s3.slug).toList(), [
        'h-setup',
        'h-setup-1',
        'h-setup-1-1',
      ]);

      final s4 = OutlineHeadingSlugger();
      expect(['Setup 1', 'Setup', 'Setup'].map(s4.slug).toList(), [
        'h-setup-1',
        'h-setup',
        'h-setup-2',
      ]);
    });
  });

  group('Outline math markdown rules (shared/editor/rules/math.test.ts)', () {
    test('parses inline math', () {
      final ast = OutlineMarkdownEngine.parseDocument(
        r'before $x + y$ after',
        mode: OutlineMarkdownMode.outline,
      );
      final maths = _findElements(ast, 'math');
      expect(maths, hasLength(1));
      expect(maths.first.textContent, 'x + y');
    });

    test('parses block math with standalone closing delimiter', () {
      final ast = OutlineMarkdownEngine.parseDocument(
        '\$\$\na = b\n\$\$\n\nparagraph after',
        mode: OutlineMarkdownMode.outline,
      );
      final blocks = _findElements(ast, 'math-block');
      expect(blocks, hasLength(1));
      expect(blocks.first.textContent, contains('a = b'));
      expect(_findElements(ast, 'p'), hasLength(1));
    });

    test('parses block math with closing delimiter at end of content line', () {
      final ast = OutlineMarkdownEngine.parseDocument(
        '\$\$\na = b\nc = d\$\$\n\nparagraph after',
        mode: OutlineMarkdownMode.outline,
      );
      final blocks = _findElements(ast, 'math-block');
      expect(blocks, hasLength(1));
      expect(blocks.first.textContent, contains('a = b'));
      expect(blocks.first.textContent, contains('c = d'));
      expect(blocks.first.textContent, isNot(contains('paragraph after')));
      expect(_findElements(ast, 'p'), hasLength(1));
    });

    test('leaves unclosed inline math / money as plain text', () {
      final ast = OutlineMarkdownEngine.parseDocument(
        r'price is $5 and rising',
        mode: OutlineMarkdownMode.outline,
      );
      expect(_findElements(ast, 'math'), isEmpty);
      expect(_findElements(ast, 'math-block'), isEmpty);
    });

    test('does not open block math when text follows opening delimiter', () {
      final ast = OutlineMarkdownEngine.parseDocument(
        '\$\$ signs mean money\n\n## Next\n\nmore',
        mode: OutlineMarkdownMode.outline,
      );
      expect(_findElements(ast, 'math-block'), isEmpty);
      expect(_findElements(ast, 'h2'), hasLength(1));
      expect(_findElements(ast, 'p'), hasLength(2));

      final blocks = parseOutlineMarkdown('\$\$ signs mean money\n\n## Next\n\nmore');
      expect(blocks.where((b) => b.kind == OutlineBlockKind.math), isEmpty);
      expect(blocks.where((b) => b.kind == OutlineBlockKind.heading2), hasLength(1));
    });

    test('does not open block math for inline math at start of line', () {
      final ast = OutlineMarkdownEngine.parseDocument(
        '\$\$a+b\$\$ is the formula\n\n## Next\n\nmore',
        mode: OutlineMarkdownMode.outline,
      );
      expect(_findElements(ast, 'math-block'), isEmpty);
      expect(_findElements(ast, 'h2'), hasLength(1));
      expect(_findElements(ast, 'p'), hasLength(2));
    });

    test('round-trips serialized block math', () {
      const mdText = '\$\$\na = b\nc = d\n\$\$\n\n## Next\n\nmore';
      final blocks = parseOutlineMarkdown(mdText);
      expect(blocks.where((b) => b.kind == OutlineBlockKind.math), hasLength(1));
      expect(blocks.first.text, 'a = b\nc = d');
      expect(serializeOutlineBlocks(blocks), mdText);
    });
  });

  group('Outline alpha lists, checkboxes, hardbreaks, mentions, images, tables', () {
    test('parses and formats lowercase/uppercase alpha lists and numeric lists', () {
      final lower = parseOutlineMarkdown('a. First item\nb. Second item');
      expect(lower.every((b) => b.kind == OutlineBlockKind.orderedList), isTrue);
      expect(lower.map((b) => b.listMarker).toList(), ['a', 'a']);
      final lowerNums = computeOrderedListNumbers(lower);
      expect(formatOrderedListMarker(lower[0], lowerNums[0]), 'a.');
      expect(formatOrderedListMarker(lower[1], lowerNums[1]), 'b.');

      final upper = parseOutlineMarkdown('A. First\nB. Second');
      expect(upper.map((b) => b.listMarker).toList(), ['A', 'A']);
      expect(formatOrderedListMarker(upper[0], 1), 'A.');
      expect(formatOrderedListMarker(upper[1], 2), 'B.');

      final numList = parseOutlineMarkdown('3. Third\n4. Fourth');
      expect(numList.first.listStart, 3);
      expect(computeOrderedListNumbers(numList), [3, 4]);
    });

    test('preserves mixed checkbox and nested bullet lists', () {
      const mixed = '- [x] Checked item\n- Regular item\n- [ ] Unchecked item';
      final blocks = parseOutlineMarkdown(mixed);
      expect(blocks, hasLength(3));
      expect(blocks[0].kind, OutlineBlockKind.todoList);
      expect(blocks[0].checked, isTrue);
      expect(blocks[1].kind, OutlineBlockKind.bulletList);
      expect(blocks[2].kind, OutlineBlockKind.todoList);
      expect(blocks[2].checked, isFalse);

      const nested =
          '- [x] Parent checkbox\n    - Nested bullet item\n    - Another nested item\n- [ ] Second checkbox';
      final nestedBlocks = parseOutlineMarkdown(nested);
      expect(nestedBlocks, hasLength(4));
      expect(nestedBlocks[0].kind, OutlineBlockKind.todoList);
      expect(nestedBlocks[1].kind, OutlineBlockKind.bulletList);
      expect(nestedBlocks[1].indent, greaterThan(0));
      expect(nestedBlocks[3].kind, OutlineBlockKind.todoList);
    });

    test('hard breaks round-trip with commonMark serialization', () {
      final blocks = [
        OutlineBlock(kind: OutlineBlockKind.paragraph, text: 'Line one\nLine two'),
      ];
      expect(serializeOutlineBlocks(blocks, commonMark: true), 'Line one  \nLine two');
      final ast = OutlineMarkdownEngine.parseDocument(
        'Line one  \nLine two',
        mode: OutlineMarkdownMode.commonMark,
      );
      expect(_findElements(ast, 'br'), hasLength(1));

      final bsAst = OutlineMarkdownEngine.parseDocument(
        'Line one\\\nLine two',
        mode: OutlineMarkdownMode.commonMark,
      );
      expect(_findElements(bsAst, 'br'), hasLength(1));
    });

    test('table pipes inside code spans, escaped pipes, and <br> cell breaks', () {
      const mdTable = '| Expr | Notes |\n| --- | --- |\n| `a|b` | line1<br>line2 |\n| x\\|y | ok |';
      final blocks = parseOutlineMarkdown(mdTable);
      expect(blocks, hasLength(1));
      expect(blocks.first.kind, OutlineBlockKind.table);
      expect(blocks.first.rows[1][0], '`a|b`');
      expect(blocks.first.rows[2][0], 'x|y');

      final inlineNodes = OutlineMarkdownEngine.parseInline(
        'line1<br>line2',
        mode: OutlineMarkdownMode.outline,
        allowTableBr: true,
      );
      expect(_findElements(inlineNodes, 'br'), hasLength(1));

      // `commonMark: true` serializes table cell newlines as `<br>`.
      final multiLineCell = OutlineBlock(
        kind: OutlineBlockKind.table,
        rows: const [
          ['Header'],
          ['Line 1\nLine 2'],
        ],
        alignments: const [TableColumnAlign.left],
      );
      expect(
        serializeOutlineBlocks([multiLineCell], commonMark: true),
        contains('Line 1<br>Line 2'),
      );
    });

    test('Outline mention rules exclude email addresses and parse mention/doc/url', () {
      final validMention = OutlineMarkdownEngine.parseInline(
        'Hello @[Alice](mention://1/user/2) and @[Doc](/doc/550e8400-e29b-41d4-a716-446655440000) and @[Site](https://example.com)',
        mode: OutlineMarkdownMode.outline,
      );
      expect(_findElements(validMention, 'mention'), hasLength(3));

      final emailFalsePos = OutlineMarkdownEngine.parseInline(
        'email@[invalid](https://example.com)',
        mode: OutlineMarkdownMode.outline,
      );
      expect(_findElements(emailFalsePos, 'mention'), isEmpty);
    });

    test('Outline image =WxH syntax round-trips cleanly', () {
      final blocks = parseOutlineMarkdown('![Diagram](https://example.com/a.png =200x100)');
      expect(blocks, hasLength(1));
      expect(blocks.first.kind, OutlineBlockKind.image);
      expect(blocks.first.imagePxWidth, 200);
      expect(blocks.first.imagePxHeight, 100);
      expect(
        serializeOutlineBlocks(blocks),
        '![Diagram](https://example.com/a.png =200x100)',
      );

      final inlineNodes = OutlineMarkdownEngine.parseInline(
        '![Logo](https://example.com/l.png =120x)',
        mode: OutlineMarkdownMode.outline,
      );
      final imgs = _findElements(inlineNodes, 'img');
      expect(imgs, hasLength(1));
      expect(imgs.first.attributes['width'], '120');
    });

    test('Outline emoji shortcodes and highlight/underline isolation', () {
      expect(lookupOutlineEmoji('rocket'), '🚀');
      expect(lookupOutlineEmoji(':+1:'), '👍');
      expect(lookupOutlineEmoji('not_a_real_emoji'), isNull);
      expect(replaceEmojiShortcodes('Ship :rocket: now!'), 'Ship 🚀 now!');

      // Outline mode: `__text__` is underline (`<u>`), `==mark==` is `<mark>`.
      final outlineHtml = OutlineMarkdownEngine.renderHtml(
        '__under__ and ==mark==',
        mode: OutlineMarkdownMode.outline,
      );
      expect(outlineHtml, contains('<u>under</u>'));
      expect(outlineHtml, contains('<mark>mark</mark>'));

      // CommonMark & GFM modes: `__text__` stays `<strong>` (strict isolation!).
      final cmHtml = OutlineMarkdownEngine.renderHtml(
        '__bold__ and ==plain==',
        mode: OutlineMarkdownMode.commonMark,
      );
      expect(cmHtml, contains('<strong>bold</strong>'));
      expect(cmHtml, isNot(contains('<u>')));
      expect(cmHtml, isNot(contains('<mark>')));
    });

    test('Outline rules disabling (shared/editor/lib/markdown/rules.test.ts)', () {
      const tableMd = '| a | b |\n| --- | --- |\n| 1 | 2 |';
      final withTable = OutlineMarkdownEngine.parseDocument(
        tableMd,
        mode: OutlineMarkdownMode.outline,
      );
      expect(_findElements(withTable, 'table'), hasLength(1));

      final withoutTable = OutlineMarkdownEngine.parseDocument(
        tableMd,
        mode: OutlineMarkdownMode.outline,
        disabledFeatures: const {'table'},
      );
      expect(_findElements(withoutTable, 'table'), isEmpty);

      final withoutCode = OutlineMarkdownEngine.parseDocument(
        '```\nfoo\n```\n',
        mode: OutlineMarkdownMode.outline,
        disabledFeatures: const {'code'},
      );
      expect(_findElements(withoutCode, 'pre'), isEmpty);
    });
  });
}
