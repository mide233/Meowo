import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show immutable, visibleForTesting;
import 'package:flutter/painting.dart';
import 'package:flutter/rendering.dart' show CustomPainter;
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:markdown/markdown.dart' as md;

import '../../core/models.dart' show TextAlignment;
import 'math_box_painter.dart';
import 'math_text.dart';
import 'wiki_link_parser.dart';

part 'markdown_model_builder.dart';
part 'markdown_layout.dart';
part 'markdown_painter.dart';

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
