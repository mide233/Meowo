import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show immutable, visibleForTesting;
import 'package:flutter/painting.dart';
import 'package:flutter/rendering.dart' show CustomPainter;
import 'package:markdown/markdown.dart' as md;

import '../../core/models.dart' show TextAlignment;
import 'math_box_painter.dart';
import 'math_text.dart';
import 'wiki_link_parser.dart';

/// Maximum UTF-16 code units rendered through the rich Markdown layout.
///
/// Larger inputs fall back to [plainTextFromMarkdown] in a single [TextPainter]
/// so pathological documents stay bounded and never lose text.
const int kMaxRichMarkdownCodeUnits = 100000;

/// Maximum block/inline nesting depth accepted by the rich model. Deeper
/// documents fall back to the legacy plain-text painter.
const int kMaxRichMarkdownNestingDepth = 24;

/// Maximum number of rendered blocks before falling back to legacy plain text.
const int kMaxRichMarkdownBlocks = 6000;

/// Maximum number of rich inline spans accepted across one document.
///
/// Documents with more spans fall back to the legacy single-[TextPainter]
/// path so pathological alternating styles stay bounded.
const int kMaxRichMarkdownInlineSpans = 8192;

/// Number of parsed documents kept in the in-memory parse LRU.
const int kMarkdownParseCacheCapacity = 256;

/// Number of rendered rich-Markdown card [ui.Picture]s kept in the in-memory LRU.
const int kMarkdownPictureCacheCapacity = 96;

/// Cheap pre-parse guard for blockquote/list nesting and indentation that could
/// exhaust the parser stack or spin in quadratic construct handling.
const int _kMaxPreParseQuoteNesting = 96;
const int _kMaxPreParseListMarkers = 96;
const int _kMaxPreParseLineIndent = 96 * 4;

/// Longest unbroken ASCII alphanumeric run sent through the Markdown parser.
const int _kMaxPlainAsciiAlnumRun = 2000;

/// Maximum inline emphasis/strike/code delimiter characters before falling
/// back; package:markdown 7.3.1 can degrade quadratically on repeated pairs.
const int _kMaxPreParseInlineDelimiters = 8192;

/// Longest raw Markdown document retained in the parse LRU.
const int _kMaxCachedMarkdownCodeUnits = 16000;

/// Matches `AppColors.accent` without importing UI widgets into this module.
const Color kMarkdownOverflowAccent = Color(0xFFB4692A);

/// GFM syntax set minus footnote definitions, which markdown 7.3.1 drops when
/// unreferenced. Literal footnote definitions are preserved by
/// [_LiteralFootnoteDefinitionSyntax] instead.
final md.ExtensionSet _richMarkdownExtensionSet = md.ExtensionSet(
  List<md.BlockSyntax>.unmodifiable(const <md.BlockSyntax>[
    md.FencedCodeBlockSyntax(),
    md.TableSyntax(),
    md.UnorderedListWithCheckboxSyntax(),
    md.OrderedListWithCheckboxSyntax(),
  ]),
  List<md.InlineSyntax>.unmodifiable(<md.InlineSyntax>[
    md.InlineHtmlSyntax(),
    md.StrikethroughSyntax(),
    md.AutolinkExtensionSyntax(),
  ]),
);

final RegExp _footnoteDefinitionPattern = RegExp(
  r'^ {0,3}\[\^[^\] \r\n\x00\t]+\]:',
);

/// Keeps unreferenced footnote definitions visible as literal paragraph text.
class _LiteralFootnoteDefinitionSyntax extends md.BlockSyntax {
  const _LiteralFootnoteDefinitionSyntax();

  @override
  RegExp get pattern => _footnoteDefinitionPattern;

  @override
  md.Node? parse(md.BlockParser parser) {
    final lines = <String>[parser.current.content];
    parser.advance();
    while (!parser.isDone) {
      final content = parser.current.content;
      if (content.startsWith('    ') || content.startsWith('\t')) {
        lines.add(content);
        parser.advance();
      } else {
        break;
      }
    }
    return md.Element('p', [md.Text(lines.join('\n'))]);
  }
}

final RegExp _markdownHeadingPattern = RegExp(
  r'^ {0,3}#{1,6}(?:[ \t]+|$)',
  multiLine: true,
);
final RegExp _markdownFencePattern = RegExp(r'```[^\n]*\n?');
final RegExp _markdownInlineCodePattern = RegExp(r'`([^`]*)`');
final RegExp _markdownLinkPattern = RegExp(r'\[([^\]]+)\]\([^)]+\)');

/// Legacy plain-text projection used for fallbacks and the plain fast path.
///
/// Its output and behavior are intentionally unchanged from Alpha.13.
String plainTextFromMarkdown(String markdown) {
  var text = markdown;
  text = text.replaceAllMapped(_markdownHeadingPattern, (_) => '');
  text = text.replaceAllMapped(_markdownFencePattern, (_) => '');
  text = text.replaceAllMapped(_markdownInlineCodePattern, (m) => m[1] ?? '');
  text = text.replaceAll('**', '').replaceAll('__', '').replaceAll('~~', '');
  text = text.replaceAllMapped(_markdownLinkPattern, (m) => m[1] ?? '');
  return text;
}

@immutable
class MarkdownInline {
  const MarkdownInline(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.strikethrough = false,
    this.code = false,
    this.underline = false,
    this.math = false,
    this.wikiLinkTarget,
  });

  final String text;
  final bool bold;
  final bool italic;
  final bool strikethrough;
  final bool code;
  final bool underline;
  final bool math;
  final String? wikiLinkTarget;

  bool get isWikiLink => wikiLinkTarget != null && wikiLinkTarget!.isNotEmpty;

  bool get isPlain =>
      !bold &&
      !italic &&
      !strikethrough &&
      !code &&
      !underline &&
      !math &&
      !isWikiLink;

  bool hasSameStyleAs(MarkdownInline other) =>
      bold == other.bold &&
      italic == other.italic &&
      strikethrough == other.strikethrough &&
      code == other.code &&
      underline == other.underline &&
      math == other.math &&
      wikiLinkTarget == other.wikiLinkTarget;

  @override
  bool operator ==(Object other) =>
      other is MarkdownInline &&
      other.text == text &&
      hasSameStyleAs(other);

  @override
  int get hashCode => Object.hash(
    text,
    bold,
    italic,
    strikethrough,
    code,
    underline,
    math,
    wikiLinkTarget,
  );

  @override
  String toString() {
    final flags = <String>[
      if (bold) 'bold',
      if (italic) 'italic',
      if (strikethrough) 'strike',
      if (code) 'code',
      if (underline) 'underline',
      if (math) 'math',
      if (isWikiLink) 'wikiLink($wikiLinkTarget)',
    ];
    return 'MarkdownInline(${flags.isEmpty ? 'plain' : flags.join('+')}: $text)';
  }
}

@immutable
sealed class MarkdownBlock {
  const MarkdownBlock({this.quoteDepth = 0, this.indentLevel = 0});

  /// Number of enclosing blockquote levels.
  final int quoteDepth;

  /// List nesting level (for list items, the marker's indent level).
  final int indentLevel;
}

final class MarkdownParagraphBlock extends MarkdownBlock {
  MarkdownParagraphBlock(
    List<MarkdownInline> inlines, {
    super.quoteDepth,
    super.indentLevel,
  }) : inlines = List.unmodifiable(inlines);

  final List<MarkdownInline> inlines;

  String get plainText => inlines.map((inline) => inline.text).join();
}

final class MarkdownHeadingBlock extends MarkdownBlock {
  MarkdownHeadingBlock({
    required this.level,
    required List<MarkdownInline> inlines,
    super.quoteDepth,
    super.indentLevel,
  }) : assert(level >= 1 && level <= 6),
       inlines = List.unmodifiable(inlines);

  final int level;
  final List<MarkdownInline> inlines;

  double get scale => switch (level) {
    1 => 1.6,
    2 => 1.4,
    3 => 1.25,
    4 => 1.15,
    5 => 1.08,
    _ => 1.0,
  };

  String get plainText => inlines.map((inline) => inline.text).join();
}

final class MarkdownCodeBlock extends MarkdownBlock {
  const MarkdownCodeBlock({
    required this.code,
    this.language,
    super.quoteDepth,
    super.indentLevel,
  });

  final String code;
  final String? language;
}

enum MarkdownListKind { unordered, ordered, task }

final class MarkdownListItemBlock extends MarkdownBlock {
  MarkdownListItemBlock({
    required this.kind,
    required this.marker,
    required List<MarkdownInline> inlines,
    this.number,
    this.checked,
    super.quoteDepth,
    super.indentLevel,
  }) : inlines = List.unmodifiable(inlines);

  final MarkdownListKind kind;
  final String marker;
  final int? number;
  final bool? checked;
  final List<MarkdownInline> inlines;

  String get plainText => inlines.map((inline) => inline.text).join();
}

final class MarkdownTableRowBlock extends MarkdownBlock {
  MarkdownTableRowBlock({
    required List<List<MarkdownInline>> cells,
    this.header = false,
    super.quoteDepth,
    super.indentLevel,
  }) : cells = List.unmodifiable(
         cells.map((cell) => List<MarkdownInline>.unmodifiable(cell)),
       );

  final List<List<MarkdownInline>> cells;
  final bool header;

  List<String> get cellTexts => [
    for (final cell in cells) cell.map((inline) => inline.text).join(),
  ];
}

final class MarkdownHorizontalRuleBlock extends MarkdownBlock {
  const MarkdownHorizontalRuleBlock({super.quoteDepth, super.indentLevel});
}

final class MarkdownMathBlock extends MarkdownBlock {
  const MarkdownMathBlock(
    this.latex, {
    super.quoteDepth,
    super.indentLevel,
  });

  final String latex;
}

enum MarkdownFallbackReason {
  empty,
  tooLarge,
  tooDeep,
  tooManyBlocks,
  parseError,
  complexity,
}

@immutable
class MarkdownDocument {
  MarkdownDocument({List<MarkdownBlock> blocks = const []})
    : blocks = List.unmodifiable(blocks),
      fallbackReason = null;

  const MarkdownDocument.fallback(this.fallbackReason) : blocks = const [];

  final List<MarkdownBlock> blocks;
  final MarkdownFallbackReason? fallbackReason;

  bool get isFallback => fallbackReason != null;
  bool get isEmpty => blocks.isEmpty;
}

final LinkedHashMap<String, MarkdownDocument> _parseCache = LinkedHashMap();

class _MarkdownFallbackSignal implements Exception {
  const _MarkdownFallbackSignal(this.reason);

  final MarkdownFallbackReason reason;
}

/// Parses [markdown] into the deterministic rich model.
///
/// Pathological input (oversized, deeply nested, too many blocks, too many
/// spans, too complex, empty, or parser exceptions) returns a
/// [MarkdownDocument] with [MarkdownDocument.isFallback] set so callers use
/// the legacy plain-text path.
///
/// [parseOverride] is a test-only injection seam to exercise parser exception
/// fallback. It bypasses the parse cache.
MarkdownDocument parseMarkdownDocument(
  String markdown, {
  @visibleForTesting MarkdownDocument Function(String markdown)? parseOverride,
}) {
  if (markdown.trim().isEmpty) {
    return const MarkdownDocument.fallback(MarkdownFallbackReason.empty);
  }
  if (markdown.length > kMaxRichMarkdownCodeUnits) {
    return const MarkdownDocument.fallback(MarkdownFallbackReason.tooLarge);
  }
  if (parseOverride == null) {
    final cached = _parseCache.remove(markdown);
    if (cached != null) {
      _parseCache[markdown] = cached;
      return cached;
    }
  }
  MarkdownDocument document;
  try {
    document = parseOverride != null
        ? parseOverride(markdown)
        : _parseMarkdown(markdown);
  } on _MarkdownFallbackSignal catch (signal) {
    document = MarkdownDocument.fallback(signal.reason);
  } catch (_) {
    document = const MarkdownDocument.fallback(MarkdownFallbackReason.parseError);
  }
  if (parseOverride == null &&
      markdown.length <= _kMaxCachedMarkdownCodeUnits) {
    _parseCache[markdown] = document;
    while (_parseCache.length > kMarkdownParseCacheCapacity) {
      _parseCache.remove(_parseCache.keys.first);
    }
  }
  return document;
}

MarkdownDocument _parseMarkdown(String markdown) {
  final fastPlain = _tryFastPlainParagraph(markdown);
  if (fastPlain != null) return fastPlain;
  if (_exceedsPreParseStructuralGuard(markdown)) {
    throw const _MarkdownFallbackSignal(MarkdownFallbackReason.tooDeep);
  }
  if (_hasLongAsciiAlnumRun(markdown) ||
      _exceedsInlineDelimiterGuard(markdown)) {
    throw const _MarkdownFallbackSignal(MarkdownFallbackReason.complexity);
  }
  final document = md.Document(
    extensionSet: _richMarkdownExtensionSet,
    blockSyntaxes: const <md.BlockSyntax>[
      _LiteralFootnoteDefinitionSyntax(),
    ],
    encodeHtml: false,
  );
  final nodes = document.parse(markdown);
  final builder = _MarkdownModelBuilder();
  builder.addBlockNodes(nodes, quoteDepth: 0, indentLevel: 0, depth: 0);
  if (builder.blocks.isEmpty) {
    throw const _MarkdownFallbackSignal(MarkdownFallbackReason.empty);
  }
  return MarkdownDocument(blocks: builder.blocks);
}

/// Fast path for a single plain paragraph without Markdown constructs,
/// entities, escapes, URLs or blank lines.
///
/// This avoids package:markdown's quadratic ASCII run handling for large plain
/// notes while preserving the exact plain-text fast path in layout.
MarkdownDocument? _tryFastPlainParagraph(String markdown) {
  if (markdown.isEmpty) return null;
  var lineStart = true;
  var lineLength = 0;
  for (var i = 0; i < markdown.length; i++) {
    final code = markdown.codeUnitAt(i);
    if (code == 0x0A) {
      if (lineLength == 0) return null;
      lineStart = true;
      lineLength = 0;
      continue;
    }
    if (code == 0x20) {
      if (lineStart) return null;
      lineLength++;
      continue;
    }
    final isAsciiDigit = code >= 0x30 && code <= 0x39;
    final isAsciiUpper = code >= 0x41 && code <= 0x5A;
    final isAsciiLower = code >= 0x61 && code <= 0x7A;
    if (isAsciiDigit || isAsciiUpper || isAsciiLower || code >= 0x80) {
      lineStart = false;
      lineLength++;
      continue;
    }
    return null;
  }
  if (lineLength == 0) return null;
  return MarkdownDocument(
    blocks: [
      MarkdownParagraphBlock([MarkdownInline(markdown)]),
    ],
  );
}

bool _hasLongAsciiAlnumRun(String markdown) {
  var run = 0;
  for (var i = 0; i < markdown.length; i++) {
    final code = markdown.codeUnitAt(i);
    final isAlnum =
        (code >= 0x30 && code <= 0x39) ||
        (code >= 0x41 && code <= 0x5A) ||
        (code >= 0x61 && code <= 0x7A);
    if (isAlnum) {
      run++;
      if (run > _kMaxPlainAsciiAlnumRun) return true;
    } else {
      run = 0;
    }
  }
  return false;
}

bool _exceedsInlineDelimiterGuard(String markdown) {
  var delimiters = 0;
  for (var i = 0; i < markdown.length; i++) {
    final code = markdown.codeUnitAt(i);
    if (code == 0x2A || // *
        code == 0x5F || // _
        code == 0x7E || // ~
        code == 0x60) {
      // `
      delimiters++;
      if (delimiters > _kMaxPreParseInlineDelimiters) return true;
    }
  }
  return false;
}

bool _exceedsPreParseStructuralGuard(String markdown) {
  final length = markdown.length;
  var lineStart = 0;
  while (lineStart <= length) {
    var lineEnd = markdown.indexOf('\n', lineStart);
    if (lineEnd < 0) lineEnd = length;
    if (_lineExceedsPreParseGuard(markdown, lineStart, lineEnd)) {
      return true;
    }
    if (lineEnd == length) break;
    lineStart = lineEnd + 1;
  }
  return false;
}

bool _lineExceedsPreParseGuard(String text, int start, int end) {
  var index = start;
  var quotes = 0;
  while (index < end) {
    final code = text.codeUnitAt(index);
    if (code == 0x20 || code == 0x09) {
      index++;
      continue;
    }
    if (code == 0x3E) {
      quotes++;
      index++;
      continue;
    }
    break;
  }
  if (quotes > _kMaxPreParseQuoteNesting) return true;

  var indent = 0;
  for (var i = start; i < end; i++) {
    final code = text.codeUnitAt(i);
    if (code == 0x20) {
      indent++;
    } else if (code == 0x09) {
      indent += 4;
    } else {
      break;
    }
  }
  if (indent > _kMaxPreParseLineIndent) return true;

  var cursor = start;
  var listMarkers = 0;
  while (cursor < end) {
    var j = cursor;
    while (j < end) {
      final code = text.codeUnitAt(j);
      if (code == 0x20 || code == 0x09) {
        j++;
      } else {
        break;
      }
    }
    while (j < end && text.codeUnitAt(j) == 0x3E) {
      j++;
    }
    while (j < end) {
      final code = text.codeUnitAt(j);
      if (code == 0x20 || code == 0x09) {
        j++;
      } else {
        break;
      }
    }
    if (j >= end) break;
    final code = text.codeUnitAt(j);
    var consumed = false;
    if (code == 0x2D || code == 0x2A || code == 0x2B) {
      final next = j + 1;
      if (next < end) {
        final nextCode = text.codeUnitAt(next);
        if (nextCode == 0x20 || nextCode == 0x09) {
          listMarkers++;
          if (listMarkers > _kMaxPreParseListMarkers) return true;
          cursor = next + 1;
          consumed = true;
        }
      }
    } else if (code >= 0x30 && code <= 0x39) {
      var k = j;
      while (k < end && k - j < 9) {
        final digit = text.codeUnitAt(k);
        if (digit < 0x30 || digit > 0x39) break;
        k++;
      }
      if (k < end) {
        final delimiter = text.codeUnitAt(k);
        if (delimiter == 0x2E || delimiter == 0x29) {
          final next = k + 1;
          if (next < end) {
            final nextCode = text.codeUnitAt(next);
            if (nextCode == 0x20 || nextCode == 0x09) {
              listMarkers++;
              if (listMarkers > _kMaxPreParseListMarkers) return true;
              cursor = next + 1;
              consumed = true;
            }
          }
        }
      }
    }
    if (!consumed) break;
  }
  return false;
}

const Set<String> _blockTags = {
  'p',
  'h1',
  'h2',
  'h3',
  'h4',
  'h5',
  'h6',
  'pre',
  'blockquote',
  'ul',
  'ol',
  'hr',
  'table',
};

class _MarkdownModelBuilder {
  final List<MarkdownBlock> blocks = [];
  int _inlineSpanCount = 0;

  void _checkDepth(int depth) {
    if (depth > kMaxRichMarkdownNestingDepth) {
      throw const _MarkdownFallbackSignal(MarkdownFallbackReason.tooDeep);
    }
  }

  void _addBlock(MarkdownBlock block) {
    if (blocks.length >= kMaxRichMarkdownBlocks) {
      throw const _MarkdownFallbackSignal(MarkdownFallbackReason.tooManyBlocks);
    }
    blocks.add(block);
  }

  void addBlockNodes(
    List<md.Node> nodes, {
    required int quoteDepth,
    required int indentLevel,
    required int depth,
  }) {
    _checkDepth(depth);
    for (final node in nodes) {
      if (node is md.Text) {
        if (node.text.isEmpty) continue;
        _addBlock(
          MarkdownParagraphBlock(
            [MarkdownInline(node.text)],
            quoteDepth: quoteDepth,
            indentLevel: indentLevel,
          ),
        );
      } else if (node is md.Element) {
        addBlockElement(
          node,
          quoteDepth: quoteDepth,
          indentLevel: indentLevel,
          depth: depth,
        );
      }
    }
  }

  void addBlockElement(
    md.Element element, {
    required int quoteDepth,
    required int indentLevel,
    required int depth,
  }) {
    _checkDepth(depth);
    final children = element.children ?? const <md.Node>[];
    switch (element.tag) {
      case 'p':
        final rawText = element.textContent.trim();
        if (rawText.length > 4 &&
            rawText.startsWith(r'$$') &&
            rawText.endsWith(r'$$')) {
          final expr = rawText.substring(2, rawText.length - 2).trim();
          if (expr.isNotEmpty && !expr.contains(r'$$')) {
            _addBlock(
              MarkdownMathBlock(
                expr,
                quoteDepth: quoteDepth,
                indentLevel: indentLevel,
              ),
            );
            break;
          }
        }
        _addBlock(
          MarkdownParagraphBlock(
            _convertInlineNodes(children, depth: depth + 1),
            quoteDepth: quoteDepth,
            indentLevel: indentLevel,
          ),
        );
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        final level = int.parse(element.tag.substring(1));
        _addBlock(
          MarkdownHeadingBlock(
            level: level,
            inlines: _convertInlineNodes(children, depth: depth + 1),
            quoteDepth: quoteDepth,
            indentLevel: indentLevel,
          ),
        );
      case 'pre':
        _addBlock(
          _codeBlockFromPre(
            element,
            quoteDepth: quoteDepth,
            indentLevel: indentLevel,
          ),
        );
      case 'blockquote':
        addBlockNodes(
          children,
          quoteDepth: quoteDepth + 1,
          indentLevel: indentLevel,
          depth: depth + 1,
        );
      case 'ul':
        _addList(
          element,
          ordered: false,
          quoteDepth: quoteDepth,
          indentLevel: indentLevel,
          depth: depth + 1,
        );
      case 'ol':
        _addList(
          element,
          ordered: true,
          quoteDepth: quoteDepth,
          indentLevel: indentLevel,
          depth: depth + 1,
        );
      case 'hr':
        _addBlock(
          MarkdownHorizontalRuleBlock(
            quoteDepth: quoteDepth,
            indentLevel: indentLevel,
          ),
        );
      case 'table':
        _addTable(
          element,
          quoteDepth: quoteDepth,
          indentLevel: indentLevel,
          depth: depth + 1,
        );
      default:
        if (children.any(
          (child) => child is md.Element && _blockTags.contains(child.tag),
        )) {
          addBlockNodes(
            children,
            quoteDepth: quoteDepth,
            indentLevel: indentLevel,
            depth: depth + 1,
          );
        } else {
          final text = element.textContent;
          if (text.isNotEmpty) {
            _addBlock(
              MarkdownParagraphBlock(
                [MarkdownInline(text)],
                quoteDepth: quoteDepth,
                indentLevel: indentLevel,
              ),
            );
          }
        }
    }
  }

  MarkdownCodeBlock _codeBlockFromPre(
    md.Element pre, {
    required int quoteDepth,
    required int indentLevel,
  }) {
    var code = pre.textContent;
    String? language;
    final children = pre.children ?? const <md.Node>[];
    if (children.length == 1 && children.first is md.Element) {
      final codeElement = children.first as md.Element;
      if (codeElement.tag == 'code') {
        code = codeElement.textContent;
        final className = codeElement.attributes['class'];
        if (className != null && className.startsWith('language-')) {
          language = className.substring('language-'.length);
        }
      }
    }
    if (code.endsWith('\n')) {
      code = code.substring(0, code.length - 1);
    }
    return MarkdownCodeBlock(
      code: code,
      language: language,
      quoteDepth: quoteDepth,
      indentLevel: indentLevel,
    );
  }

  void _addTable(
    md.Element table, {
    required int quoteDepth,
    required int indentLevel,
    required int depth,
  }) {
    for (final child in table.children ?? const <md.Node>[]) {
      if (child is! md.Element) continue;
      if (child.tag == 'thead' || child.tag == 'tbody') {
        final header = child.tag == 'thead';
        for (final rowNode in child.children ?? const <md.Node>[]) {
          if (rowNode is md.Element && rowNode.tag == 'tr') {
            _addTableRow(
              rowNode,
              header: header,
              quoteDepth: quoteDepth,
              indentLevel: indentLevel,
              depth: depth + 1,
            );
          }
        }
      } else if (child.tag == 'tr') {
        _addTableRow(
          child,
          header: false,
          quoteDepth: quoteDepth,
          indentLevel: indentLevel,
          depth: depth + 1,
        );
      }
    }
  }

  void _addTableRow(
    md.Element row, {
    required bool header,
    required int quoteDepth,
    required int indentLevel,
    required int depth,
  }) {
    final cells = <List<MarkdownInline>>[];
    for (final cellNode in row.children ?? const <md.Node>[]) {
      if (cellNode is! md.Element) continue;
      if (cellNode.tag != 'th' && cellNode.tag != 'td') continue;
      final bold = header || cellNode.tag == 'th';
      cells.add(
        _convertInlineNodes(
          cellNode.children ?? const <md.Node>[],
          bold: bold,
          depth: depth + 1,
        ),
      );
    }
    if (cells.isEmpty) return;
    _addBlock(
      MarkdownTableRowBlock(
        cells: cells,
        header: header,
        quoteDepth: quoteDepth,
        indentLevel: indentLevel,
      ),
    );
  }

  void _addList(
    md.Element list, {
    required bool ordered,
    required int quoteDepth,
    required int indentLevel,
    required int depth,
  }) {
    final start = ordered
        ? (int.tryParse(list.attributes['start'] ?? '') ?? 1)
        : 1;
    var number = start;
    for (final child in list.children ?? const <md.Node>[]) {
      if (child is! md.Element || child.tag != 'li') continue;
      _addListItem(
        child,
        ordered: ordered,
        number: ordered ? number : null,
        quoteDepth: quoteDepth,
        indentLevel: indentLevel,
        depth: depth + 1,
      );
      if (ordered) number++;
    }
  }

  void _addListItem(
    md.Element item, {
    required bool ordered,
    required int? number,
    required int quoteDepth,
    required int indentLevel,
    required int depth,
  }) {
    _checkDepth(depth);
    final rawChildren = item.children ?? const <md.Node>[];
    final children = <md.Node>[];
    bool? checked;
    var consumedLeadingInput = false;
    for (final node in rawChildren) {
      if (!consumedLeadingInput && _isTaskInput(node)) {
        checked = _isCheckedInput(node as md.Element);
        consumedLeadingInput = true;
        continue;
      }
      children.add(node);
    }
    if (checked == null && children.isNotEmpty) {
      final first = children.first;
      if (first is md.Element && first.tag == 'p') {
        final paragraphChildren = first.children;
        if (paragraphChildren != null &&
            paragraphChildren.isNotEmpty &&
            _isTaskInput(paragraphChildren.first)) {
          checked = _isCheckedInput(paragraphChildren.first as md.Element);
        }
      }
    }
    final kind = checked != null
        ? MarkdownListKind.task
        : (ordered ? MarkdownListKind.ordered : MarkdownListKind.unordered);
    final marker = switch (kind) {
      MarkdownListKind.task => checked! ? '[x]' : '[ ]',
      MarkdownListKind.ordered => '${number ?? 1}.',
      MarkdownListKind.unordered => '•',
    };
    var markerEmitted = false;
    final pending = <md.Node>[];

    void emitContent(List<MarkdownInline> inlines) {
      if (!markerEmitted) {
        markerEmitted = true;
        _addBlock(
          MarkdownListItemBlock(
            kind: kind,
            marker: marker,
            number: number,
            checked: checked,
            inlines: inlines,
            quoteDepth: quoteDepth,
            indentLevel: indentLevel,
          ),
        );
      } else {
        _addBlock(
          MarkdownParagraphBlock(
            inlines,
            quoteDepth: quoteDepth,
            indentLevel: indentLevel + 1,
          ),
        );
      }
    }

    void flushPending() {
      if (pending.isEmpty) return;
      final inlines = _convertInlineNodes(
        List<md.Node>.of(pending),
        depth: depth + 1,
      );
      pending.clear();
      if (inlines.isEmpty && markerEmitted) return;
      emitContent(inlines);
    }

    for (final child in children) {
      if (child is md.Element && _blockTags.contains(child.tag)) {
        flushPending();
        if (!markerEmitted && child.tag != 'p') {
          // Block-only list items keep their parent marker above child blocks.
          emitContent(const []);
        }
        switch (child.tag) {
          case 'p':
            var paragraphChildren = child.children ?? const <md.Node>[];
            if (paragraphChildren.isNotEmpty &&
                _isTaskInput(paragraphChildren.first)) {
              checked ??= _isCheckedInput(paragraphChildren.first as md.Element);
              paragraphChildren = paragraphChildren.sublist(1);
            }
            emitContent(
              _convertInlineNodes(paragraphChildren, depth: depth + 2),
            );
          case 'ul':
            _addList(
              child,
              ordered: false,
              quoteDepth: quoteDepth,
              indentLevel: indentLevel + 1,
              depth: depth + 1,
            );
          case 'ol':
            _addList(
              child,
              ordered: true,
              quoteDepth: quoteDepth,
              indentLevel: indentLevel + 1,
              depth: depth + 1,
            );
          case 'blockquote':
            addBlockNodes(
              child.children ?? const <md.Node>[],
              quoteDepth: quoteDepth + 1,
              indentLevel: indentLevel + 1,
              depth: depth + 1,
            );
          default:
            addBlockElement(
              child,
              quoteDepth: quoteDepth,
              indentLevel: indentLevel + 1,
              depth: depth + 1,
            );
        }
      } else {
        pending.add(child);
      }
    }
    flushPending();
    if (!markerEmitted) {
      emitContent(const []);
    }
  }

  List<MarkdownInline> _convertInlineNodes(
    List<md.Node> nodes, {
    bool bold = false,
    bool italic = false,
    bool strikethrough = false,
    bool code = false,
    bool underline = false,
    int depth = 0,
    bool trackBudget = true,
  }) {
    _checkDepth(depth);
    final raw = <MarkdownInline>[];
    void add(String text, {bool isMath = false, String? wikiLinkTarget}) {
      if (text.isEmpty) return;
      if (raw.length >= kMaxRichMarkdownInlineSpans * 4) {
        throw const _MarkdownFallbackSignal(MarkdownFallbackReason.complexity);
      }
      raw.add(
        MarkdownInline(
          text,
          bold: bold,
          italic: italic || isMath,
          strikethrough: strikethrough,
          code: code,
          underline: underline,
          math: isMath,
          wikiLinkTarget: wikiLinkTarget,
        ),
      );
    }

    void addWithWikiLinksAndMath(String text) {
      if (code || (!text.contains('[[') && !text.contains(r'$'))) {
        add(text);
        return;
      }
      var i = 0;
      var plainStart = 0;
      while (i < text.length) {
        final ch = text[i];
        if (ch == r'\' && i + 1 < text.length) {
          i += 2;
          continue;
        }
        // Parse inline math ($...$ / $$...$$) before [[...]] so LaTeX brackets
        // like $f([[x]])$ stay intact math.
        if (ch == r'$') {
          final isDouble = i + 1 < text.length && text[i + 1] == r'$';
          final delim = isDouble ? r'$$' : r'$';
          final contentStart = i + delim.length;
          final close = text.indexOf(delim, contentStart);
          if (close > contentStart) {
            final expr = text.substring(contentStart, close);
            final validSingle =
                isDouble ||
                (!expr.startsWith(' ') &&
                    !expr.endsWith(' ') &&
                    !expr.contains('\n'));
            if (validSingle && expr.trim().isNotEmpty) {
              if (i > plainStart) add(text.substring(plainStart, i));
              add(renderLatexToUnicode(expr), isMath: true);
              i = close + delim.length;
              plainStart = i;
              continue;
            }
          }
        }
        if (ch == '[' && i + 1 < text.length && text[i + 1] == '[') {
          final close = text.indexOf(']]', i + 2);
          if (close > i + 2) {
            final nextOpen = text.indexOf('[[', i + 2);
            if (nextOpen == -1 || nextOpen > close) {
              final inner = text.substring(i + 2, close);
              if (!inner.contains('[') &&
                  !inner.contains(']') &&
                  !inner.contains('\n') &&
                  !inner.contains('\r')) {
                final bar = inner.indexOf('|');
                final target =
                    (bar >= 0 ? inner.substring(0, bar) : inner).trim();
                final alias = bar >= 0 ? inner.substring(bar + 1).trim() : null;
                if (target.isNotEmpty) {
                  if (i > plainStart) {
                    add(text.substring(plainStart, i));
                  }
                  final label = formatWikiLinkDisplayLabel(
                    target,
                    alias: alias,
                  );
                  add('→ $label', wikiLinkTarget: target);
                  i = close + 2;
                  plainStart = i;
                  continue;
                }
              }
            }
          }
        }
        i++;
      }
      if (plainStart < text.length) {
        add(text.substring(plainStart));
      }
    }

    final pendingText = StringBuffer();
    void flushPendingText() {
      if (pendingText.isEmpty) return;
      addWithWikiLinksAndMath(pendingText.toString());
      pendingText.clear();
    }

    for (final node in nodes) {
      if (node is md.Text) {
        pendingText.write(node.text);
      } else if (node is md.Element) {
        flushPendingText();
        final children = node.children ?? const <md.Node>[];
        switch (node.tag) {
          case 'strong':
            raw.addAll(
              _convertInlineNodes(
                children,
                bold: true,
                italic: italic,
                strikethrough: strikethrough,
                code: code,
                underline: underline,
                depth: depth + 1,
                trackBudget: false,
              ),
            );
          case 'em':
            raw.addAll(
              _convertInlineNodes(
                children,
                bold: bold,
                italic: true,
                strikethrough: strikethrough,
                code: code,
                underline: underline,
                depth: depth + 1,
                trackBudget: false,
              ),
            );
          case 'del' || 's' || 'strike':
            raw.addAll(
              _convertInlineNodes(
                children,
                bold: bold,
                italic: italic,
                strikethrough: true,
                code: code,
                underline: underline,
                depth: depth + 1,
                trackBudget: false,
              ),
            );
          case 'code':
            raw.addAll(
              _convertInlineNodes(
                children,
                bold: bold,
                italic: italic,
                strikethrough: strikethrough,
                code: true,
                underline: underline,
                depth: depth + 1,
                trackBudget: false,
              ),
            );
          case 'a':
            raw.addAll(
              _convertInlineNodes(
                children,
                bold: bold,
                italic: italic,
                strikethrough: strikethrough,
                code: code,
                underline: true,
                depth: depth + 1,
                trackBudget: false,
              ),
            );
          case 'img':
            add(node.attributes['alt'] ?? '');
          case 'br':
            add('\n');
          case 'input':
            add(_isCheckedInput(node) ? '[x]' : '[ ]');
          default:
            add(node.textContent);
        }
      }
    }
    flushPendingText();
    final merged = _mergeInlines(raw);
    if (trackBudget) {
      _inlineSpanCount += merged.length;
      if (_inlineSpanCount > kMaxRichMarkdownInlineSpans) {
        throw const _MarkdownFallbackSignal(MarkdownFallbackReason.complexity);
      }
    }
    return merged;
  }
}

List<MarkdownInline> _mergeInlines(List<MarkdownInline> raw) {
  final merged = <MarkdownInline>[];
  StringBuffer? buffer;

  void flush(MarkdownInline style) {
    final current = buffer;
    if (current == null) return;
    merged.add(
      MarkdownInline(
        current.toString(),
        bold: style.bold,
        italic: style.italic,
        strikethrough: style.strikethrough,
        code: style.code,
        underline: style.underline,
        math: style.math,
        wikiLinkTarget: style.wikiLinkTarget,
      ),
    );
    buffer = null;
  }

  MarkdownInline? activeStyle;
  for (final inline in raw) {
    if (inline.text.isEmpty) continue;
    if (activeStyle != null && activeStyle.hasSameStyleAs(inline)) {
      buffer!.write(inline.text);
    } else {
      if (activeStyle != null) flush(activeStyle);
      activeStyle = inline;
      buffer = StringBuffer()..write(inline.text);
    }
  }
  if (activeStyle != null) flush(activeStyle);
  return List.unmodifiable(merged);
}

/// Plain-text semantics projection derived from the rich Markdown model.
///
/// Unlike [plainTextFromMarkdown], inline emphasis/strikethrough/code markers
/// are removed from parsed rich text while fallback inputs keep the legacy
/// projection.
String plainTextForSemantics(String markdown) {
  final document = parseMarkdownDocument(markdown);
  if (document.isFallback) return plainTextFromMarkdown(markdown);
  final parts = <String>[];
  for (final block in document.blocks) {
    final text = switch (block) {
      MarkdownParagraphBlock() => block.plainText,
      MarkdownHeadingBlock() => block.plainText,
      MarkdownListItemBlock() =>
        '${block.marker} ${block.plainText}'.trim(),
      MarkdownCodeBlock() => block.code,
      MarkdownTableRowBlock() => block.cellTexts.join(' | '),
      MarkdownHorizontalRuleBlock() => '',
      MarkdownMathBlock() => renderLatexToUnicode(block.latex),
    };
    if (text.isNotEmpty) parts.add(text);
  }
  return parts.join('\n');
}

bool _isTaskInput(md.Node node) {
  if (node is! md.Element || node.tag != 'input') return false;
  return node.attributes['type'] == 'checkbox';
}

bool _isCheckedInput(md.Element input) {
  final checked = input.attributes['checked'];
  return checked != null && checked != 'false';
}

TextAlign _textAlignFor(TextAlignment align) => switch (align) {
  TextAlignment.center => TextAlign.center,
  TextAlignment.right => TextAlign.right,
  TextAlignment.left => TextAlign.left,
};

final class MarkdownTextMetrics {
  const MarkdownTextMetrics({
    required this.height,
    required this.overflow,
    required this.usedPlainFastPath,
    required this.usedFallback,
    required this.blockCount,
  });

  final double height;
  final bool overflow;
  final bool usedPlainFastPath;
  final bool usedFallback;
  final int blockCount;
}

class _MarkdownLayout {
  _MarkdownLayout.legacy(
    this.legacyPainter, {
    required this.height,
    required this.overflow,
    required this.usedPlainFastPath,
    required this.usedFallback,
    required this.blockCount,
  }) : blocks = const [];

  _MarkdownLayout.rich({
    required this.blocks,
    required this.height,
    required this.overflow,
    required this.usedPlainFastPath,
    required this.usedFallback,
    required this.blockCount,
  }) : legacyPainter = null;

  final TextPainter? legacyPainter;
  final List<_PlacedMarkdownBlock> blocks;
  final double height;
  final bool overflow;
  final bool usedPlainFastPath;
  final bool usedFallback;
  final int blockCount;

  void dispose() {
    legacyPainter?.dispose();
    for (final block in blocks) {
      block.dispose();
    }
  }
}

class _PlacedMarkdownBlock {
  _PlacedMarkdownBlock({
    required this.top,
    required this.height,
    required this.paint,
    required this.dispose,
    this.taskCheckboxRect,
    this.taskIndex,
    this.wikiLinks = const [],
  });

  final double top;
  final double height;
  final void Function(Canvas canvas) paint;
  final void Function() dispose;
  final Rect? taskCheckboxRect;
  final int? taskIndex;
  final List<({Rect rect, String target})> wikiLinks;
}

TextPainter _layoutLegacyText({
  required String text,
  required double fontSize,
  required double lineHeight,
  required Color color,
  required TextAlignment align,
  required double maxWidth,
  required double opacity,
  bool fillBlockWidth = false,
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
    textAlign: _textAlignFor(align),
    textDirection: TextDirection.ltr,
    maxLines: null,
  );
  if (fillBlockWidth) {
    painter.layout(minWidth: maxWidth, maxWidth: maxWidth);
  } else {
    painter.layout(maxWidth: maxWidth);
  }
  return painter;
}

bool _isPlainFastPath(MarkdownDocument document, String markdown) {
  if (document.blocks.length != 1) return false;
  final block = document.blocks.single;
  if (block is! MarkdownParagraphBlock) return false;
  if (block.quoteDepth != 0 || block.indentLevel != 0) return false;
  if (!block.inlines.every((inline) => inline.isPlain)) return false;
  return block.plainText == plainTextFromMarkdown(markdown);
}

_MarkdownLayout _layoutMarkdown({
  required String markdown,
  required double maxWidth,
  required double fontSize,
  required double lineHeight,
  required Color color,
  required TextAlignment align,
  required double opacity,
  double? maxHeight,
  bool fillBlockWidth = false,
}) {
  final document = parseMarkdownDocument(markdown);
  if (document.isFallback) {
    final painter = _layoutLegacyText(
      text: plainTextFromMarkdown(markdown),
      fontSize: fontSize,
      lineHeight: lineHeight,
      color: color,
      align: align,
      maxWidth: maxWidth,
      opacity: opacity,
      fillBlockWidth: fillBlockWidth,
    );
    return _MarkdownLayout.legacy(
      painter,
      height: painter.height,
      overflow: maxHeight != null && painter.height > maxHeight + 0.5,
      usedPlainFastPath: false,
      usedFallback: true,
      blockCount: 0,
    );
  }
  if (_isPlainFastPath(document, markdown)) {
    final painter = _layoutLegacyText(
      text: plainTextFromMarkdown(markdown),
      fontSize: fontSize,
      lineHeight: lineHeight,
      color: color,
      align: align,
      maxWidth: maxWidth,
      opacity: opacity,
      fillBlockWidth: fillBlockWidth,
    );
    return _MarkdownLayout.legacy(
      painter,
      height: painter.height,
      overflow: maxHeight != null && painter.height > maxHeight + 0.5,
      usedPlainFastPath: true,
      usedFallback: false,
      blockCount: 1,
    );
  }
  final effectiveColor = color.withValues(
    alpha: (color.a * opacity).clamp(0.0, 1.0),
  );
  return _layoutRichDocument(
    document: document,
    maxWidth: maxWidth,
    fontSize: fontSize,
    lineHeight: lineHeight,
    effectiveColor: effectiveColor,
    align: align,
    maxHeight: maxHeight,
  );
}

_MarkdownLayout _layoutRichDocument({
  required MarkdownDocument document,
  required double maxWidth,
  required double fontSize,
  required double lineHeight,
  required Color effectiveColor,
  required TextAlignment align,
  double? maxHeight,
}) {
  final lineUnit = fontSize * lineHeight;
  final quoteGutter = fontSize * 0.85;
  final listBaseGutter = fontSize * 1.75;
  final markerGap = fontSize * 0.4;
  final quoteBarWidth = (fontSize * 0.14).clamp(2.0, 4.0).toDouble();
  final markerWidthsByDepth = <int, double>{};
  final markerWidthCache = <String, double>{};
  var maxListIndentLevel = 0;
  for (final block in document.blocks) {
    if (block.indentLevel > maxListIndentLevel) {
      maxListIndentLevel = block.indentLevel;
    }
    if (block is! MarkdownListItemBlock) continue;
    final markerWidth = markerWidthCache.putIfAbsent(block.marker, () {
      final painter = TextPainter(
        text: TextSpan(
          text: block.marker,
          style: TextStyle(fontSize: fontSize, height: lineHeight),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    });
    final existing = markerWidthsByDepth[block.indentLevel];
    if (existing == null || markerWidth > existing) {
      markerWidthsByDepth[block.indentLevel] = markerWidth;
    }
  }
  final gutterByDepth = <double>[
    for (var depth = 0; depth <= maxListIndentLevel; depth++)
      math.max(
        listBaseGutter,
        (markerWidthsByDepth[depth] ?? 0) + markerGap,
      ),
  ];
  final listIndentPrefix = <double>[0];
  for (final gutter in gutterByDepth) {
    listIndentPrefix.add(listIndentPrefix.last + gutter);
  }
  final placed = <_PlacedMarkdownBlock>[];
  var y = 0.0;
  var overflow = false;
  var taskCounter = 0;
  MarkdownBlock? previous;

  for (final block in document.blocks) {
    final spacing = _spacingBefore(block, previous, lineUnit);
    if (maxHeight != null && y + spacing > maxHeight + 0.5) {
      overflow = true;
      break;
    }
    final blockTop = y + spacing;
    final currentTaskIndex =
        block is MarkdownListItemBlock && block.kind == MarkdownListKind.task
        ? taskCounter++
        : null;
    final placedBlock = _layoutRichBlock(
      block: block,
      top: blockTop,
      maxWidth: maxWidth,
      baseFontSize: fontSize,
      lineHeight: lineHeight,
      effectiveColor: effectiveColor,
      align: align,
      quoteGutter: quoteGutter,
      listBaseGutter: listBaseGutter,
      listIndentPrefix: listIndentPrefix,
      quoteBarWidth: quoteBarWidth,
      taskIndex: currentTaskIndex,
    );
    if (placedBlock == null) {
      previous = block;
      continue;
    }
    placed.add(placedBlock);
    y = blockTop + placedBlock.height;
    previous = block;
    if (maxHeight != null && y > maxHeight + 0.5) {
      overflow = true;
      break;
    }
  }
  if (!overflow && maxHeight != null && y > maxHeight + 0.5) {
    overflow = true;
  }
  return _MarkdownLayout.rich(
    blocks: placed,
    height: y,
    overflow: overflow,
    usedPlainFastPath: false,
    usedFallback: false,
    blockCount: document.blocks.length,
  );
}

double _spacingBefore(
  MarkdownBlock current,
  MarkdownBlock? previous,
  double lineUnit,
) {
  if (previous == null) return 0;
  if (current is MarkdownHorizontalRuleBlock) return lineUnit * 0.55;
  if (current is MarkdownHeadingBlock) return lineUnit * 0.55;
  if (current is MarkdownCodeBlock) return lineUnit * 0.45;
  if (current is MarkdownMathBlock) return lineUnit * 0.5;
  if (current is MarkdownTableRowBlock && previous is MarkdownTableRowBlock) {
    return 0;
  }
  if (current is MarkdownListItemBlock &&
      previous is MarkdownListItemBlock) {
    return lineUnit * 0.18;
  }
  if (current is MarkdownListItemBlock) return lineUnit * 0.35;
  return lineUnit * 0.35;
}

Color _wikiLinkAccentFor(Color textColor) {
  final base = textColor.computeLuminance() > 0.5
      ? const Color(0xFFE9B380)
      : const Color(0xFF9A5218);
  return base.withValues(alpha: textColor.a);
}

TextStyle _inlineTextStyle(
  MarkdownInline inline, {
  required double fontSize,
  required double lineHeight,
  required Color color,
  required bool forceBold,
}) {
  final linkAccent = _wikiLinkAccentFor(color);
  return TextStyle(
    color: inline.isWikiLink ? linkAccent : color,
    fontSize: inline.math ? fontSize * 1.04 : fontSize,
    height: lineHeight,
    fontWeight: (inline.bold || forceBold)
        ? FontWeight.w700
        : (inline.isWikiLink ? FontWeight.w600 : null),
    fontStyle: (inline.italic || inline.math) ? FontStyle.italic : null,
    fontFamily: inline.code ? 'monospace' : (inline.math ? 'serif' : null),
    backgroundColor: inline.isWikiLink
        ? null
        : (inline.code
              ? color.withValues(alpha: (color.a * 0.12).clamp(0.0, 1.0))
              : (inline.math
                    ? color.withValues(alpha: (color.a * 0.06).clamp(0.0, 1.0))
                    : null)),
  );
}

class _InlineDecoration {
  const _InlineDecoration({
    required this.left,
    required this.right,
    required this.y,
    required this.thickness,
    required this.color,
  });

  final double left;
  final double right;
  final double y;
  final double thickness;
  final Color color;
}

class _InlineTextLayout {
  _InlineTextLayout({
    required this.painter,
    required this.decorations,
    this.wikiLinks = const [],
    this.wikiLinkPillColor,
  });

  final TextPainter painter;
  final List<_InlineDecoration> decorations;
  final List<({Rect rect, String target})> wikiLinks;
  final Color? wikiLinkPillColor;

  List<({Rect rect, String target})> shiftedWikiLinks(double dx, double dy) {
    if (wikiLinks.isEmpty) return const [];
    return [
      for (final w in wikiLinks)
        (rect: w.rect.shift(Offset(dx, dy)), target: w.target),
    ];
  }

  double get height => painter.height;

  void paint(Canvas canvas, Offset offset) {
    if (wikiLinks.isNotEmpty && wikiLinkPillColor != null) {
      final pillPaint = Paint()..color = wikiLinkPillColor!;
      final borderPaint = Paint()
        ..color = wikiLinkPillColor!.withValues(
          alpha: (wikiLinkPillColor!.a * 2.2).clamp(0.0, 1.0),
        )
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.75;
      for (final w in wikiLinks) {
        final pill = RRect.fromRectAndRadius(
          Rect.fromLTRB(
            w.rect.left + offset.dx - 2.5,
            w.rect.top + offset.dy - 0.5,
            w.rect.right + offset.dx + 2.5,
            w.rect.bottom + offset.dy + 0.5,
          ),
          const Radius.circular(4.5),
        );
        canvas.drawRRect(pill, pillPaint);
        canvas.drawRRect(pill, borderPaint);
      }
    }
    painter.paint(canvas, offset);
    if (decorations.isEmpty) return;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.butt;
    for (final decoration in decorations) {
      paint
        ..color = decoration.color
        ..strokeWidth = decoration.thickness;
      canvas.drawLine(
        offset + Offset(decoration.left, decoration.y),
        offset + Offset(decoration.right, decoration.y),
        paint,
      );
    }
  }

  void dispose() => painter.dispose();
}

_InlineTextLayout _layoutInlinePainter({
  required List<MarkdownInline> inlines,
  required double maxWidth,
  required double fontSize,
  required double lineHeight,
  required Color color,
  required TextAlignment align,
  bool forceBold = false,
}) {
  final TextSpan span;
  if (inlines.isEmpty) {
    span = TextSpan(
      text: ' ',
      style: TextStyle(color: color, fontSize: fontSize, height: lineHeight),
    );
  } else {
    span = TextSpan(
      children: [
        for (final inline in inlines)
          TextSpan(
            text: inline.text,
            style: _inlineTextStyle(
              inline,
              fontSize: fontSize,
              lineHeight: lineHeight,
              color: color,
              forceBold: forceBold,
            ),
          ),
      ],
    );
  }
  final painter = TextPainter(
    text: span,
    textAlign: _textAlignFor(align),
    textDirection: TextDirection.ltr,
    maxLines: null,
  );
  painter.layout(minWidth: maxWidth, maxWidth: maxWidth);
  final decorations = <_InlineDecoration>[];
  final wikiLinks = <({Rect rect, String target})>[];
  if (inlines.isNotEmpty) {
    final thickness = math.max(1.0, fontSize * 0.07);
    final linkColor = _wikiLinkAccentFor(color);
    var start = 0;
    for (final inline in inlines) {
      final end = start + inline.text.length;
      if (end > start &&
          (inline.underline || inline.strikethrough || inline.isWikiLink)) {
        final boxes = painter.getBoxesForSelection(
          TextSelection(baseOffset: start, extentOffset: end),
        );
        final inlineLinkBoxes = <Rect>[];
        for (final box in boxes) {
          if (box.right <= box.left || box.bottom <= box.top) continue;
          if (inline.isWikiLink) {
            final rect = Rect.fromLTRB(box.left, box.top, box.right, box.bottom);
            // Merge adjacent font-fallback TextBoxes on the same visual line
            // (e.g. '→' + CJK/Latin label) into one seamless rounded pill.
            if (inlineLinkBoxes.isNotEmpty) {
              final prev = inlineLinkBoxes.last;
              final overlap =
                  math.min(prev.bottom, rect.bottom) - math.max(prev.top, rect.top);
              final minH = math.min(prev.height, rect.height);
              if (minH > 0 && overlap >= minH * 0.45) {
                inlineLinkBoxes[inlineLinkBoxes.length - 1] =
                    prev.expandToInclude(rect);
              } else {
                inlineLinkBoxes.add(rect);
              }
            } else {
              inlineLinkBoxes.add(rect);
            }
          }
          if (inline.underline) {
            decorations.add(
              _InlineDecoration(
                left: box.left,
                right: box.right,
                y: box.bottom + thickness * 0.75,
                thickness: thickness,
                color: inline.isWikiLink ? linkColor : color,
              ),
            );
          }
          if (inline.strikethrough) {
            decorations.add(
              _InlineDecoration(
                left: box.left,
                right: box.right,
                y: box.top + (box.bottom - box.top) * 0.55,
                thickness: thickness,
                color: color,
              ),
            );
          }
        }
        for (final mergedRect in inlineLinkBoxes) {
          wikiLinks.add((rect: mergedRect, target: inline.wikiLinkTarget!));
        }
      }
      start = end;
    }
  }
  return _InlineTextLayout(
    painter: painter,
    decorations: decorations,
    wikiLinks: wikiLinks,
    wikiLinkPillColor: wikiLinks.isEmpty
        ? null
        : _wikiLinkAccentFor(color).withValues(
            alpha: (color.a * 0.13).clamp(0.0, 1.0),
          ),
  );
}

_PlacedMarkdownBlock? _layoutRichBlock({
  required MarkdownBlock block,
  required double top,
  required double maxWidth,
  required double baseFontSize,
  required double lineHeight,
  required Color effectiveColor,
  required TextAlignment align,
  required double quoteGutter,
  required double listBaseGutter,
  required List<double> listIndentPrefix,
  required double quoteBarWidth,
  int? taskIndex,
}) {
  final quoteIndent = block.quoteDepth * quoteGutter;

  double listIndentFor(int level) {
    if (level <= 0) return 0;
    if (level < listIndentPrefix.length) return listIndentPrefix[level];
    return listIndentPrefix.last +
        (level - (listIndentPrefix.length - 1)) * listBaseGutter;
  }

  void paintQuoteBars(Canvas canvas, double height) {
    if (block.quoteDepth <= 0) return;
    final barColor = effectiveColor.withValues(
      alpha: (effectiveColor.a * 0.35).clamp(0.0, 1.0),
    );
    final paint = Paint()..color = barColor;
    for (var level = 1; level <= block.quoteDepth; level++) {
      final x = (level - 1) * quoteGutter + quoteGutter * 0.35;
      canvas.drawRect(Rect.fromLTWH(x, 0, quoteBarWidth, height), paint);
    }
  }

  if (block is MarkdownListItemBlock) {
    final markerLeft =
        quoteIndent + listIndentFor(block.indentLevel);
    final contentLeft =
        quoteIndent + listIndentFor(block.indentLevel + 1);
    final contentWidth = maxWidth - contentLeft;
    if (contentWidth <= 0) return null;
    if (block.kind == MarkdownListKind.task) {
      final isChecked = block.checked ?? false;
      final itemColor = isChecked
          ? effectiveColor.withValues(alpha: (effectiveColor.a * 0.58).clamp(0.0, 1.0))
          : effectiveColor;
      final inlines = isChecked
          ? [
              for (final span in block.inlines)
                MarkdownInline(
                  span.text,
                  bold: span.bold,
                  italic: span.italic,
                  strikethrough: true,
                  code: span.code,
                  underline: span.underline,
                  math: span.math,
                  wikiLinkTarget: span.wikiLinkTarget,
                ),
            ]
          : block.inlines;
      final contentPainter = _layoutInlinePainter(
        inlines: inlines,
        maxWidth: contentWidth,
        fontSize: baseFontSize,
        lineHeight: lineHeight,
        color: itemColor,
        align: align,
      );
      final boxSize = (baseFontSize * 0.88).clamp(11.0, 22.0).toDouble();
      final boxTop = math.max(0.0, (baseFontSize * lineHeight - boxSize) * 0.46);
      final boxRect = Rect.fromLTWH(markerLeft, boxTop, boxSize, boxSize);
      final height = math.max(contentPainter.height, boxTop + boxSize + 2.0);
      return _PlacedMarkdownBlock(
        top: top,
        height: height,
        taskCheckboxRect: boxRect,
        taskIndex: taskIndex,
        wikiLinks: contentPainter.shiftedWikiLinks(contentLeft, 0),
        paint: (canvas) {
          paintQuoteBars(canvas, height);
          final rrect = RRect.fromRectAndRadius(
            boxRect,
            Radius.circular(boxSize * 0.24),
          );
          if (isChecked) {
            canvas.drawRRect(
              rrect,
              Paint()..color = kMarkdownOverflowAccent,
            );
            final check = Path()
              ..moveTo(boxRect.left + boxSize * 0.24, boxRect.top + boxSize * 0.53)
              ..lineTo(boxRect.left + boxSize * 0.44, boxRect.top + boxSize * 0.72)
              ..lineTo(boxRect.left + boxSize * 0.77, boxRect.top + boxSize * 0.30);
            canvas.drawPath(
              check,
              Paint()
                ..color = const Color(0xFFFFFFFF)
                ..style = PaintingStyle.stroke
                ..strokeWidth = math.max(1.5, boxSize * 0.14)
                ..strokeCap = StrokeCap.round
                ..strokeJoin = StrokeJoin.round,
            );
          } else {
            canvas.drawRRect(
              rrect,
              Paint()
                ..color = effectiveColor.withValues(
                  alpha: (effectiveColor.a * 0.55).clamp(0.0, 1.0),
                )
                ..style = PaintingStyle.stroke
                ..strokeWidth = math.max(1.2, boxSize * 0.10),
            );
          }
          contentPainter.paint(canvas, Offset(contentLeft, 0));
        },
        dispose: contentPainter.dispose,
      );
    }
    final markerPainter = TextPainter(
      text: TextSpan(
        text: block.marker,
        style: TextStyle(
          color: effectiveColor,
          fontSize: baseFontSize,
          height: lineHeight,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final contentPainter = _layoutInlinePainter(
      inlines: block.inlines,
      maxWidth: contentWidth,
      fontSize: baseFontSize,
      lineHeight: lineHeight,
      color: effectiveColor,
      align: align,
    );
    final height = math.max(contentPainter.height, markerPainter.height);
    return _PlacedMarkdownBlock(
      top: top,
      height: height,
      wikiLinks: contentPainter.shiftedWikiLinks(contentLeft, 0),
      paint: (canvas) {
        paintQuoteBars(canvas, height);
        markerPainter.paint(canvas, Offset(markerLeft, 0));
        contentPainter.paint(canvas, Offset(contentLeft, 0));
      },
      dispose: () {
        markerPainter.dispose();
        contentPainter.dispose();
      },
    );
  }

  if (block is MarkdownMathBlock) {
    final contentLeft = quoteIndent + listIndentFor(block.indentLevel);
    final contentWidth = maxWidth - contentLeft;
    if (contentWidth <= 0) return null;
    final padX = baseFontSize * 0.65;
    final padY = baseFontSize * 0.45;
    final innerWidth = math.max(16.0, contentWidth - padX * 2);
    final mathBox = layoutMathBox(
      block.latex,
      fontSize: baseFontSize * 1.12,
      color: effectiveColor,
      maxWidth: innerWidth,
    );
    final height = mathBox.height + padY * 2;
    final radius = math.min(8.0, baseFontSize * 0.4);
    final bg = RRect.fromRectAndRadius(
      Rect.fromLTWH(contentLeft, 0, contentWidth, height),
      Radius.circular(radius),
    );
    final bgPaint = Paint()
      ..color = effectiveColor.withValues(
        alpha: (effectiveColor.a * 0.06).clamp(0.0, 1.0),
      );
    return _PlacedMarkdownBlock(
      top: top,
      height: height,
      paint: (canvas) {
        paintQuoteBars(canvas, height);
        canvas.drawRRect(bg, bgPaint);
        final drawX = contentLeft +
            padX +
            math.max(0.0, (innerWidth - mathBox.width) * 0.5);
        mathBox.paint(canvas, Offset(drawX, padY));
      },
      dispose: mathBox.dispose,
    );
  }

  if (block is MarkdownHorizontalRuleBlock) {
    final contentLeft = quoteIndent + listIndentFor(block.indentLevel);
    final contentWidth = maxWidth - contentLeft;
    if (contentWidth <= 0) return null;
    final height = baseFontSize * lineHeight * 0.5;
    final strokeWidth = (baseFontSize * 0.08).clamp(0.75, 1.5).toDouble();
    final linePaint = Paint()
      ..color = effectiveColor.withValues(
        alpha: (effectiveColor.a * 0.45).clamp(0.0, 1.0),
      )
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;
    return _PlacedMarkdownBlock(
      top: top,
      height: height,
      paint: (canvas) {
        paintQuoteBars(canvas, height);
        final lineY = height / 2;
        canvas.drawLine(
          Offset(contentLeft, lineY),
          Offset(maxWidth, lineY),
          linePaint,
        );
      },
      dispose: () {},
    );
  }

  if (block is MarkdownCodeBlock) {
    final contentLeft = quoteIndent + listIndentFor(block.indentLevel);
    final contentWidth = maxWidth - contentLeft;
    if (contentWidth <= 0) return null;
    final horizontalPadding = baseFontSize * 0.5;
    final verticalPadding = baseFontSize * 0.35;
    final innerWidth = math.max(1.0, contentWidth - horizontalPadding * 2);
    final painter = TextPainter(
      text: TextSpan(
        text: block.code.isEmpty ? ' ' : block.code,
        style: TextStyle(
          color: effectiveColor,
          fontSize: baseFontSize,
          height: lineHeight,
          fontFamily: 'monospace',
        ),
      ),
      textAlign: _textAlignFor(align),
      textDirection: TextDirection.ltr,
      maxLines: null,
    )..layout(minWidth: innerWidth, maxWidth: innerWidth);
    final height = painter.height + verticalPadding * 2;
    final radius = math.min(6.0, baseFontSize * 0.35);
    final backgroundPaint = Paint()
      ..color = effectiveColor.withValues(
        alpha: (effectiveColor.a * 0.10).clamp(0.0, 1.0),
      );
    final background = RRect.fromRectAndRadius(
      Rect.fromLTWH(contentLeft, 0, contentWidth, height),
      Radius.circular(radius),
    );
    return _PlacedMarkdownBlock(
      top: top,
      height: height,
      paint: (canvas) {
        canvas.drawRRect(background, backgroundPaint);
        paintQuoteBars(canvas, height);
        painter.paint(
          canvas,
          Offset(contentLeft + horizontalPadding, verticalPadding),
        );
      },
      dispose: painter.dispose,
    );
  }

  if (block is MarkdownTableRowBlock) {
    final contentLeft = quoteIndent + listIndentFor(block.indentLevel);
    final contentWidth = maxWidth - contentLeft;
    if (contentWidth <= 0 || block.cells.isEmpty) return null;
    final colCount = block.cells.length;
    final cellWidth = contentWidth / colCount;
    const padX = 6.0;
    const padY = 4.0;
    final innerWidth = math.max(8.0, cellWidth - padX * 2);
    final cellLayouts = <_InlineTextLayout>[];
    var maxCellHeight = baseFontSize * lineHeight;
    for (final cell in block.cells) {
      final layout = _layoutInlinePainter(
        inlines: cell,
        maxWidth: innerWidth,
        fontSize: baseFontSize * 0.94,
        lineHeight: lineHeight,
        color: effectiveColor,
        align: align,
        forceBold: block.header,
      );
      if (layout.height > maxCellHeight) maxCellHeight = layout.height;
      cellLayouts.add(layout);
    }
    final rowHeight = maxCellHeight + padY * 2;
    final borderColor = effectiveColor.withValues(
      alpha: (effectiveColor.a * 0.24).clamp(0.0, 1.0),
    );
    final headerFill = effectiveColor.withValues(
      alpha: (effectiveColor.a * 0.075).clamp(0.0, 1.0),
    );
    final rowWikiLinks = <({Rect rect, String target})>[
      for (var i = 0; i < cellLayouts.length; i++)
        ...cellLayouts[i].shiftedWikiLinks(contentLeft + i * cellWidth + padX, padY),
    ];
    return _PlacedMarkdownBlock(
      top: top,
      height: rowHeight,
      wikiLinks: rowWikiLinks,
      paint: (canvas) {
        paintQuoteBars(canvas, rowHeight);
        final rowRect = Rect.fromLTWH(contentLeft, 0, contentWidth, rowHeight);
        if (block.header) {
          canvas.drawRect(rowRect, Paint()..color = headerFill);
        }
        final borderPaint = Paint()
          ..color = borderColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8;
        canvas.drawRect(rowRect, borderPaint);
        for (var i = 0; i < cellLayouts.length; i++) {
          final colLeft = contentLeft + i * cellWidth;
          if (i > 0) {
            canvas.drawLine(
              Offset(colLeft, 0),
              Offset(colLeft, rowHeight),
              borderPaint,
            );
          }
          cellLayouts[i].paint(canvas, Offset(colLeft + padX, padY));
        }
      },
      dispose: () {
        for (final layout in cellLayouts) {
          layout.dispose();
        }
      },
    );
  }

  if (block is MarkdownHeadingBlock) {
    final contentLeft = quoteIndent + listIndentFor(block.indentLevel);
    final contentWidth = maxWidth - contentLeft;
    if (contentWidth <= 0) return null;
    if (block.inlines.isEmpty) return null;
    final sized = baseFontSize * block.scale;
    final painter = _layoutInlinePainter(
      inlines: block.inlines,
      maxWidth: contentWidth,
      fontSize: sized,
      lineHeight: lineHeight,
      color: effectiveColor,
      align: align,
      forceBold: true,
    );
    final height = painter.height;
    return _PlacedMarkdownBlock(
      top: top,
      height: height,
      wikiLinks: painter.shiftedWikiLinks(contentLeft, 0),
      paint: (canvas) {
        paintQuoteBars(canvas, height);
        painter.paint(canvas, Offset(contentLeft, 0));
      },
      dispose: painter.dispose,
    );
  }

  if (block is MarkdownParagraphBlock) {
    final contentLeft = quoteIndent + listIndentFor(block.indentLevel);
    final contentWidth = maxWidth - contentLeft;
    if (contentWidth <= 0) return null;
    if (block.inlines.isEmpty) return null;
    final painter = _layoutInlinePainter(
      inlines: block.inlines,
      maxWidth: contentWidth,
      fontSize: baseFontSize,
      lineHeight: lineHeight,
      color: effectiveColor,
      align: align,
    );
    final height = painter.height;
    return _PlacedMarkdownBlock(
      top: top,
      height: height,
      wikiLinks: painter.shiftedWikiLinks(contentLeft, 0),
      paint: (canvas) {
        paintQuoteBars(canvas, height);
        painter.paint(canvas, Offset(contentLeft, 0));
      },
      dispose: painter.dispose,
    );
  }

  return null;
}

/// Measures [markdown] using the shared rich layout.
MarkdownTextMetrics measureMarkdownText({
  required String markdown,
  required double maxWidth,
  required double fontSize,
  required double lineHeight,
  required Color color,
  required TextAlignment align,
  double opacity = 1,
  double? maxHeight,
}) {
  if (maxWidth <= 0) {
    return const MarkdownTextMetrics(
      height: 0,
      overflow: false,
      usedPlainFastPath: false,
      usedFallback: false,
      blockCount: 0,
    );
  }
  final layout = _layoutMarkdown(
    markdown: markdown,
    maxWidth: maxWidth,
    fontSize: fontSize,
    lineHeight: lineHeight,
    color: color,
    align: align,
    opacity: opacity,
    maxHeight: maxHeight,
  );
  try {
    return MarkdownTextMetrics(
      height: layout.height,
      overflow: layout.overflow,
      usedPlainFastPath: layout.usedPlainFastPath,
      usedFallback: layout.usedFallback,
      blockCount: layout.blockCount,
    );
  } finally {
    layout.dispose();
  }
}

@immutable
class _MarkdownPictureCacheKey {
  const _MarkdownPictureCacheKey({
    required this.markdown,
    required this.width,
    required this.height,
    required this.fontSize,
    required this.lineHeight,
    required this.colorArgb,
    required this.align,
    required this.opacity,
    required this.showOverflowMarker,
    required this.markerColorArgb,
    required this.fillBlockWidth,
  });

  final String markdown;
  final double width;
  final double height;
  final double fontSize;
  final double lineHeight;
  final int colorArgb;
  final TextAlignment align;
  final double opacity;
  final bool showOverflowMarker;
  final int markerColorArgb;
  final bool fillBlockWidth;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is _MarkdownPictureCacheKey &&
          markdown == other.markdown &&
          width == other.width &&
          height == other.height &&
          fontSize == other.fontSize &&
          lineHeight == other.lineHeight &&
          colorArgb == other.colorArgb &&
          align == other.align &&
          opacity == other.opacity &&
          showOverflowMarker == other.showOverflowMarker &&
          markerColorArgb == other.markerColorArgb &&
          fillBlockWidth == other.fillBlockWidth;

  @override
  int get hashCode => Object.hash(
    markdown,
    width,
    height,
    fontSize,
    lineHeight,
    colorArgb,
    align,
    opacity,
    showOverflowMarker,
    markerColorArgb,
    fillBlockWidth,
  );
}

final LinkedHashMap<_MarkdownPictureCacheKey, ui.Picture> _markdownPictureCache =
    LinkedHashMap<_MarkdownPictureCacheKey, ui.Picture>();

/// Disposes and clears all cached Markdown card [ui.Picture]s.
@visibleForTesting
void clearMarkdownPictureCache() {
  for (final pic in _markdownPictureCache.values) {
    pic.dispose();
  }
  _markdownPictureCache.clear();
}

void _paintMarkdownDirect(
  Canvas canvas, {
  required Rect rect,
  required String markdown,
  required double fontSize,
  required double lineHeight,
  required Color color,
  required TextAlignment align,
  required double opacity,
  required bool showOverflowMarker,
  required Color markerColor,
  required bool fillBlockWidth,
}) {
  final layout = _layoutMarkdown(
    markdown: markdown,
    maxWidth: rect.width,
    fontSize: fontSize,
    lineHeight: lineHeight,
    color: color,
    align: align,
    opacity: opacity,
    maxHeight: rect.height,
    fillBlockWidth: fillBlockWidth,
  );
  try {
    canvas.save();
    canvas.clipRect(rect);
    final legacy = layout.legacyPainter;
    if (legacy != null) {
      legacy.paint(canvas, rect.topLeft);
    } else {
      canvas.save();
      canvas.translate(rect.left, rect.top);
      for (final block in layout.blocks) {
        canvas.save();
        canvas.translate(0, block.top);
        block.paint(canvas);
        canvas.restore();
      }
      canvas.restore();
    }
    canvas.restore();
    if (showOverflowMarker && layout.overflow) {
      final marker = Paint()
        ..color = markerColor.withValues(alpha: opacity.clamp(0.0, 1.0));
      canvas.drawCircle(Offset(rect.right - 5, rect.bottom - 5), 3.5, marker);
    }
  } finally {
    layout.dispose();
  }
}

/// Paints [markdown] inside [rect] with deterministic rich formatting.
void paintMarkdownText(
  Canvas canvas, {
  required Rect rect,
  required String markdown,
  required double fontSize,
  required double lineHeight,
  required Color color,
  required TextAlignment align,
  required double opacity,
  bool showOverflowMarker = true,
  Color markerColor = kMarkdownOverflowAccent,
  bool fillBlockWidth = false,
}) {
  if (rect.width <= 0 || rect.height <= 0) return;
  if (markdown.isEmpty ||
      markdown.length > _kMaxCachedMarkdownCodeUnits ||
      !rect.width.isFinite ||
      !rect.height.isFinite ||
      !fontSize.isFinite ||
      !lineHeight.isFinite ||
      !opacity.isFinite) {
    _paintMarkdownDirect(
      canvas,
      rect: rect,
      markdown: markdown,
      fontSize: fontSize,
      lineHeight: lineHeight,
      color: color,
      align: align,
      opacity: opacity,
      showOverflowMarker: showOverflowMarker,
      markerColor: markerColor,
      fillBlockWidth: fillBlockWidth,
    );
    return;
  }

  final key = _MarkdownPictureCacheKey(
    markdown: markdown,
    width: rect.width,
    height: rect.height,
    fontSize: fontSize,
    lineHeight: lineHeight,
    colorArgb: color.toARGB32(),
    align: align,
    opacity: opacity,
    showOverflowMarker: showOverflowMarker,
    markerColorArgb: markerColor.toARGB32(),
    fillBlockWidth: fillBlockWidth,
  );
  var picture = _markdownPictureCache.remove(key);
  if (picture == null) {
    final recorder = ui.PictureRecorder();
    final picCanvas = Canvas(recorder);
    _paintMarkdownDirect(
      picCanvas,
      rect: Offset.zero & rect.size,
      markdown: markdown,
      fontSize: fontSize,
      lineHeight: lineHeight,
      color: color,
      align: align,
      opacity: opacity,
      showOverflowMarker: showOverflowMarker,
      markerColor: markerColor,
      fillBlockWidth: fillBlockWidth,
    );
    picture = recorder.endRecording();
  }
  _markdownPictureCache[key] = picture;
  while (_markdownPictureCache.length > kMarkdownPictureCacheCapacity) {
    final oldestKey = _markdownPictureCache.keys.first;
    _markdownPictureCache.remove(oldestKey)?.dispose();
  }
  canvas.save();
  canvas.translate(rect.left, rect.top);
  canvas.drawPicture(picture);
  canvas.restore();
}

/// Returns the target document title if [point] hits a rendered `[[Wiki-Link]]`
/// pill inside [rect], or `null` otherwise.
String? hitTestMarkdownWikiLink({
  required Rect rect,
  required String markdown,
  required double fontSize,
  required double lineHeight,
  required TextAlignment align,
  required Offset point,
  double hitPadding = 4.0,
}) {
  if (!markdown.contains('[[') ||
      !rect.contains(point) ||
      rect.width <= 0 ||
      rect.height <= 0) {
    return null;
  }
  final layout = _layoutMarkdown(
    markdown: markdown,
    maxWidth: rect.width,
    fontSize: fontSize,
    lineHeight: lineHeight,
    color: const Color(0xFF000000),
    align: align,
    opacity: 1.0,
    maxHeight: rect.height,
  );
  try {
    final local = point - rect.topLeft;
    for (final block in layout.blocks) {
      for (final link in block.wikiLinks) {
        final shifted = link.rect.shift(Offset(0, block.top)).inflate(hitPadding);
        if (shifted.contains(local)) return link.target;
      }
    }
    return null;
  } finally {
    layout.dispose();
  }
}

/// Returns the 0-based task item index if [point] hits a rendered Markdown task
/// checkbox inside [rect], or `null` otherwise.
int? hitTestMarkdownTaskCheckbox({
  required Rect rect,
  required String markdown,
  required double fontSize,
  required double lineHeight,
  required TextAlignment align,
  required Offset point,
  double hitPadding = 8.0,
}) {
  if (!rect.contains(point) || rect.width <= 0 || rect.height <= 0) return null;
  final layout = _layoutMarkdown(
    markdown: markdown,
    maxWidth: rect.width,
    fontSize: fontSize,
    lineHeight: lineHeight,
    color: const Color(0xFF000000),
    align: align,
    opacity: 1.0,
    maxHeight: rect.height,
  );
  try {
    final local = point - rect.topLeft;
    for (final block in layout.blocks) {
      final box = block.taskCheckboxRect;
      final idx = block.taskIndex;
      if (box == null || idx == null) continue;
      final shifted = box.shift(Offset(0, block.top)).inflate(hitPadding);
      if (shifted.contains(local)) return idx;
    }
    return null;
  } finally {
    layout.dispose();
  }
}

/// Deterministically flips the [taskIndex]-th GFM task list checkbox (`[ ]` <-> `[x]`)
/// in [markdown] while preserving all other bytes, indentation, and formatting.
String toggleMarkdownTaskAt(String markdown, int taskIndex) {
  if (taskIndex < 0) return markdown;
  final lines = markdown.split('\n');
  final regex = RegExp(
    r'^(\s*(?:>\s*)*(?:[-*+]|\d+[.)])\s+\[)([ xX])(\](?=[ \t]))',
  );
  var seen = 0;
  String? activeFence;
  for (var i = 0; i < lines.length; i++) {
    final trimmed = lines[i].trimLeft();
    if (activeFence == null) {
      if (trimmed.startsWith('```')) {
        activeFence = '```';
        continue;
      }
      if (trimmed.startsWith('~~~')) {
        activeFence = '~~~';
        continue;
      }
    } else {
      if (trimmed.startsWith(activeFence)) activeFence = null;
      continue;
    }
    final match = regex.firstMatch(lines[i]);
    if (match == null) continue;
    if (seen == taskIndex) {
      final checked = match.group(2)!.toLowerCase() == 'x';
      final nextMark = checked ? ' ' : 'x';
      lines[i] =
          '${match.group(1)}$nextMark${match.group(3)}${lines[i].substring(match.end)}';
      return lines.join('\n');
    }
    seen++;
  }
  return markdown;
}

/// A reusable [CustomPainter] for dialogs/previews of rich Markdown.
class MarkdownTextPainter extends CustomPainter {
  const MarkdownTextPainter({
    required this.markdown,
    required this.fontSize,
    required this.lineHeight,
    required this.color,
    required this.align,
    this.opacity = 1,
    this.showOverflowMarker = false,
    this.fillBlockWidth = false,
  });

  final String markdown;
  final double fontSize;
  final double lineHeight;
  final Color color;
  final TextAlignment align;
  final double opacity;
  final bool showOverflowMarker;
  final bool fillBlockWidth;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    paintMarkdownText(
      canvas,
      rect: Offset.zero & size,
      markdown: markdown,
      fontSize: fontSize,
      lineHeight: lineHeight,
      color: color,
      align: align,
      opacity: opacity,
      showOverflowMarker: showOverflowMarker,
      fillBlockWidth: fillBlockWidth,
    );
  }

  @override
  bool shouldRepaint(covariant MarkdownTextPainter oldDelegate) {
    return oldDelegate.markdown != markdown ||
        oldDelegate.fontSize != fontSize ||
        oldDelegate.lineHeight != lineHeight ||
        oldDelegate.color != color ||
        oldDelegate.align != align ||
        oldDelegate.opacity != opacity ||
        oldDelegate.showOverflowMarker != showOverflowMarker ||
        oldDelegate.fillBlockWidth != fillBlockWidth;
  }
}
