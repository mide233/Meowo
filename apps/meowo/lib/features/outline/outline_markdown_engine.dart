/// Unified CommonMark 0.31.2 + GFM 0.29 + Outline-dialect Markdown engine
/// built on top of `package:markdown` with zero extra external dependencies.
///
/// Three modes keep strict spec compliance completely isolated from Outline's
/// custom syntax extensions (e.g., `__underline__` never leaks into CommonMark
/// or GFM `__bold__`).
library;

import 'dart:convert';

import 'package:markdown/markdown.dart' as md;

import 'outline_markdown_utils.dart';

enum OutlineMarkdownMode {
  commonMark,
  gfm,
  outline,
}

/// Public entrypoint for parsing and rendering Markdown across CommonMark,
/// GFM, and Outline modes.
class OutlineMarkdownEngine {
  const OutlineMarkdownEngine._();

  static final md.ExtensionSet _commonMarkExtension = md.ExtensionSet(
    List<md.BlockSyntax>.unmodifiable(<md.BlockSyntax>[
      const md.FencedCodeBlockSyntax(),
    ]),
    List<md.InlineSyntax>.unmodifiable(<md.InlineSyntax>[
      _StrictDecodeHtmlSyntax(),
      _StrictInlineHtmlSyntax(),
    ]),
  );

  static final md.ExtensionSet _gfmExtension = md.ExtensionSet(
    List<md.BlockSyntax>.unmodifiable(<md.BlockSyntax>[
      const md.FencedCodeBlockSyntax(),
      const md.TableSyntax(),
      const md.UnorderedListWithCheckboxSyntax(),
      const md.OrderedListWithCheckboxSyntax(),
      const md.FootnoteDefSyntax(),
    ]),
    List<md.InlineSyntax>.unmodifiable(<md.InlineSyntax>[
      _StrictDecodeHtmlSyntax(),
      _StrictInlineHtmlSyntax(),
      _StrictGfmStrikethroughSyntax(),
      _StrictGfmAutolinkExtensionSyntax(),
    ]),
  );

  static final md.ExtensionSet _outlineExtension = md.ExtensionSet(
    List<md.BlockSyntax>.unmodifiable(<md.BlockSyntax>[
      const OutlineMathBlockSyntax(),
      const OutlineNoticeBlockSyntax(),
      const OutlineToggleBlockSyntax(),
      const OutlineEmbedBlockSyntax(),
      const OutlineTocBlockSyntax(),
      const md.FencedCodeBlockSyntax(),
      const md.TableSyntax(),
      const md.UnorderedListWithCheckboxSyntax(),
      const md.OrderedListWithCheckboxSyntax(),
      const md.FootnoteDefSyntax(),
    ]),
    List<md.InlineSyntax>.unmodifiable(<md.InlineSyntax>[
      _StrictDecodeHtmlSyntax(),
      _StrictInlineHtmlSyntax(),
      OutlineAttachmentInlineSyntax(),
      OutlineWikiLinkSyntax(),
      OutlineMentionInlineSyntax(),
      OutlineImageSizeSyntax(),
      OutlineMathInlineSyntax(),
      OutlineHighlightSyntax(),
      OutlineUnderlineInlineSyntax(),
      OutlineEmojiShortcodeSyntax(),
      _StrictGfmStrikethroughSyntax(),
      _StrictGfmAutolinkExtensionSyntax(),
    ]),
  );

  static md.ExtensionSet _extensionSetFor(OutlineMarkdownMode mode) =>
      switch (mode) {
        OutlineMarkdownMode.commonMark => _commonMarkExtension,
        OutlineMarkdownMode.gfm => _gfmExtension,
        OutlineMarkdownMode.outline => _outlineExtension,
      };

  static md.Document _createDocument(
    OutlineMarkdownMode mode, {
    bool encodeHtml = true,
    Set<String>? disabledFeatures,
  }) {
    final base = _extensionSetFor(mode);
    final disabled = disabledFeatures ?? const <String>{};
    final blockSyntaxes = <md.BlockSyntax>[
      for (final s in base.blockSyntaxes)
        if (!_isBlockDisabled(s, disabled)) s,
    ];
    final inlineSyntaxes = <md.InlineSyntax>[
      for (final s in base.inlineSyntaxes)
        if (!_isInlineDisabled(s, disabled)) s,
    ];
    return md.Document(
      blockSyntaxes: blockSyntaxes,
      inlineSyntaxes: inlineSyntaxes,
      encodeHtml: encodeHtml,
      withDefaultBlockSyntaxes: !disabled.contains('code'),
      withDefaultInlineSyntaxes: true,
    );
  }

  static bool _isBlockDisabled(md.BlockSyntax s, Set<String> disabled) {
    if (disabled.isEmpty) return false;
    if (disabled.contains('table') && s is md.TableSyntax) return true;
    if (disabled.contains('code') && s is md.FencedCodeBlockSyntax) return true;
    if (disabled.contains('math') && s is OutlineMathBlockSyntax) return true;
    if (disabled.contains('notice') && s is OutlineNoticeBlockSyntax) {
      return true;
    }
    if (disabled.contains('toggle') && s is OutlineToggleBlockSyntax) {
      return true;
    }
    return false;
  }

  static bool _isInlineDisabled(md.InlineSyntax s, Set<String> disabled) {
    if (disabled.isEmpty) return false;
    if (disabled.contains('math') && s is OutlineMathInlineSyntax) return true;
    if (disabled.contains('emoji') && s is OutlineEmojiShortcodeSyntax) {
      return true;
    }
    if (disabled.contains('mention') && s is OutlineMentionInlineSyntax) {
      return true;
    }
    if (disabled.contains('highlight') && s is OutlineHighlightSyntax) {
      return true;
    }
    if (disabled.contains('underline') && s is OutlineUnderlineInlineSyntax) {
      return true;
    }
    return false;
  }

  /// Parses a Markdown document into an AST.
  static List<md.Node> parseDocument(
    String markdown, {
    OutlineMarkdownMode mode = OutlineMarkdownMode.outline,
    bool encodeHtml = false,
    Set<String>? disabledFeatures,
  }) {
    final prep = _preprocessMarkdown(markdown, mode: mode);
    final doc = _createDocument(
      mode,
      encodeHtml: encodeHtml,
      disabledFeatures: disabledFeatures,
    );
    final nodes = doc.parse(prep.text);
    _restoreAstText(nodes, prep.restoreMap);
    return nodes;
  }

  /// Parses inline Markdown text (e.g., paragraph or table cell contents).
  static List<md.Node> parseInline(
    String text, {
    OutlineMarkdownMode mode = OutlineMarkdownMode.outline,
    bool encodeHtml = false,
    Map<String, md.LinkReference>? linkReferences,
    bool allowTableBr = false,
  }) {
    final brPrepped = allowTableBr
        ? text.replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\u001E')
        : text;
    final prep = _preprocessInlineCurrency(brPrepped);
    final doc = _createDocument(mode, encodeHtml: encodeHtml);
    if (linkReferences != null) {
      doc.linkReferences.addAll(linkReferences);
    }
    final nodes = doc.parseInline(prep.text);
    _restoreAstText(nodes, prep.restoreMap);
    if (allowTableBr) {
      _restoreHardBreakPlaceholders(nodes);
    }
    return nodes;
  }

  /// Renders Markdown to HTML with strict CommonMark 0.31.2 / GFM 0.29 parity.
  static String renderHtml(
    String markdown, {
    OutlineMarkdownMode mode = OutlineMarkdownMode.commonMark,
    bool encodeHtml = true,
    bool enableTagfilter = false,
    Set<String>? disabledFeatures,
  }) {
    final prep = _preprocessMarkdown(markdown, mode: mode);
    final doc = _createDocument(
      mode,
      encodeHtml: encodeHtml,
      disabledFeatures: disabledFeatures,
    );
    final nodes = doc.parse(prep.text);
    _restoreAstText(nodes, prep.restoreMap);
    final renderer = _StrictHtmlRenderer(
      mode: mode,
      enableTagfilter: enableTagfilter || mode == OutlineMarkdownMode.gfm,
      footnoteLabels: doc.footnoteLabels,
    );
    return '${renderer.render(nodes)}\n';
  }
}

// =============================================================================
// Reversible Pre/Post-Processors for CommonMark 0.31.2 Exact Parity
// =============================================================================

class _PreprocessResult {
  const _PreprocessResult(this.text, this.restoreMap);
  final String text;
  final Map<int, String> restoreMap;
}

// Unused Unicode punctuation chars in `DelimiterRun.unicodePunctuationPattern`
// used to temporarily represent Unicode `Sc` currency symbols so CommonMark
// 0.31.2 emphasis flanking treats `£`, `€`, `¥`, `¢`, etc. as punctuation.
const List<int> _kPunctPool = [
  0x2CF9, 0x2CFC, 0x2CFE, 0x2CFF, 0xA4FE, 0xA4FF, 0xA60D, 0xA60E,
  0xA60F, 0xA673, 0xA67E, 0xA6F2, 0xA6F3, 0xA6F4, 0xA6F5, 0xA6F6,
  0xA6F7, 0xA874, 0xA875, 0xA876, 0xA877, 0xA8CE, 0xA8CF, 0xA92E,
  0xA92F, 0xA95F, 0xAA5C, 0xAA5D, 0xAA5E, 0xAA5F, 0xAADE, 0xAADF,
];

bool _isUnicodeCurrencySc(int rune) =>
    (rune >= 0x00A2 && rune <= 0x00A5) || // ¢ £ ¤ ¥
    rune == 0x058F ||
    rune == 0x060B ||
    rune == 0x09F2 ||
    rune == 0x09F3 ||
    rune == 0x0AF1 ||
    rune == 0x0BF9 ||
    rune == 0x0E3F ||
    rune == 0x17DB ||
    (rune >= 0x20A0 && rune <= 0x20CF) || // € ₹ ₽ ₩ ₺ ₿ ...
    rune == 0xFFE0 ||
    rune == 0xFFE1 ||
    rune == 0xFFE5 ||
    rune == 0xFFE6;

_PreprocessResult _preprocessInlineCurrency(String input) {
  final restore = <int, String>{};
  final charToSlot = <int, int>{};
  final occupied = <int>{};
  var needsPass = false;
  for (final r in input.runes) {
    if (_isUnicodeCurrencySc(r)) {
      needsPass = true;
    } else if (_kPunctPool.contains(r)) {
      occupied.add(r);
    }
  }
  if (!needsPass) return _PreprocessResult(input, const {});
  var poolIdx = 0;
  final out = StringBuffer();
  for (final r in input.runes) {
    if (_isUnicodeCurrencySc(r)) {
      var slot = charToSlot[r];
      if (slot == null) {
        while (poolIdx < _kPunctPool.length && occupied.contains(_kPunctPool[poolIdx])) {
          poolIdx++;
        }
        if (poolIdx < _kPunctPool.length) {
          slot = _kPunctPool[poolIdx++];
          charToSlot[r] = slot;
          restore[slot] = String.fromCharCode(r);
        }
      }
      if (slot != null) {
        out.writeCharCode(slot);
        continue;
      }
    }
    out.writeCharCode(r);
  }
  return _PreprocessResult(out.toString(), restore);
}

final RegExp _kFenceLineRe = RegExp(r'^ {0,3}(`{3,}|~{3,})');
final RegExp _kSetextUnderlineRe = RegExp(r'^ {0,3}(=+|-+)[ \t]*$');

_PreprocessResult _preprocessMarkdown(
  String markdown, {
  required OutlineMarkdownMode mode,
}) {
  final normalized = markdown.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final lines = normalized.split('\n');
  final out = <String>[];

  String? activeFenceChar;
  var activeFenceLen = 0;

  for (var i = 0; i < lines.length; i++) {
    var line = lines[i];

    // Track fenced code blocks so we never alter lines inside them.
    final fm = _kFenceLineRe.firstMatch(line);
    if (fm != null) {
      final marker = fm.group(1)!;
      if (activeFenceChar == null) {
        activeFenceChar = marker[0];
        activeFenceLen = marker.length;
      } else if (marker[0] == activeFenceChar &&
          marker.length >= activeFenceLen &&
          line.trim().substring(marker.length).trim().isEmpty) {
        activeFenceChar = null;
        activeFenceLen = 0;
      }
      out.add(line);
      continue;
    }

    if (activeFenceChar != null) {
      out.add(line);
      continue;
    }

    // CommonMark 0.31.2 Ex 6: expand leading tab(s) immediately following `>`
    // according to exact 4-column tab stops.
    if (line.contains('>') && line.contains('\t')) {
      line = _expandBlockquoteTabs(line);
    }

    out.add(line);
  }

  // CommonMark 0.31.2 Ex 82 & 84: strip leading spaces/tabs on setext heading
  // content lines directly above `===` or `---`.
  activeFenceChar = null;
  activeFenceLen = 0;
  for (var i = 1; i < out.length; i++) {
    final fm = _kFenceLineRe.firstMatch(out[i]);
    if (fm != null) {
      final marker = fm.group(1)!;
      if (activeFenceChar == null) {
        activeFenceChar = marker[0];
        activeFenceLen = marker.length;
      } else if (marker[0] == activeFenceChar &&
          marker.length >= activeFenceLen &&
          out[i].trim().substring(marker.length).trim().isEmpty) {
        activeFenceChar = null;
        activeFenceLen = 0;
      }
      continue;
    }
    if (activeFenceChar != null) continue;
    if (_kSetextUnderlineRe.hasMatch(out[i])) {
      // Walk backward through contiguous non-blank paragraph lines.
      // Never strip indentation if the block contains indented code (4+ spaces)
      // or immediately follows a list marker line (e.g. CM Ex 115 & Ex 278).
      var j = i - 1;
      var hasContent = false;
      var skipStrip = false;
      while (j >= 0 && out[j].trim().isNotEmpty) {
        final t = out[j].trimLeft();
        if (t.startsWith('#') ||
            t.startsWith('>') ||
            _kSetextUnderlineRe.hasMatch(out[j])) {
          skipStrip = true;
          break;
        }
        if (RegExp(r'^(?:    |\t)').hasMatch(out[j])) {
          skipStrip = true;
          break;
        }
        hasContent = true;
        j--;
      }
      if (hasContent && !skipStrip) {
        for (var k = j + 1; k < i; k++) {
          final m = RegExp(r'^[ ]{1,3}').firstMatch(out[k]);
          if (m != null) {
            out[k] = out[k].substring(m.end);
          }
        }
      }
    }
  }

  return _preprocessInlineCurrency(out.join('\n'));
}

String _expandBlockquoteTabs(String line) {
  var col = 0;
  var i = 0;
  while (i < line.length) {
    final cu = line.codeUnitAt(i);
    if (cu == 0x20) {
      col++;
      i++;
    } else if (cu == 0x09) {
      final w = 4 - (col % 4);
      col += w;
      i++;
    } else {
      break;
    }
  }
  if (i >= line.length || line.codeUnitAt(i) != 0x3E /* > */) return line;
  final buf = StringBuffer(line.substring(0, i + 1));
  i++;
  col++;
  if (i < line.length && line.codeUnitAt(i) == 0x09) {
    // Expand tab right after `>` to the next multiple of 4 columns, plus any
    // consecutive tabs directly following it.
    while (i < line.length && line.codeUnitAt(i) == 0x09) {
      final w = 4 - (col % 4);
      buf.write(' ' * w);
      col += w;
      i++;
    }
    buf.write(line.substring(i));
    return buf.toString();
  }
  return line;
}

void _restoreAstText(List<md.Node> nodes, Map<int, String> restoreMap) {
  if (restoreMap.isEmpty) return;
  String restoreStr(String s) {
    final buf = StringBuffer();
    var changed = false;
    for (final r in s.runes) {
      final orig = restoreMap[r];
      if (orig != null) {
        buf.write(orig);
        changed = true;
      } else {
        buf.writeCharCode(r);
      }
    }
    return changed ? buf.toString() : s;
  }

  for (var i = 0; i < nodes.length; i++) {
    final n = nodes[i];
    if (n is md.Text) {
      final r = restoreStr(n.text);
      if (!identical(r, n.text)) nodes[i] = md.Text(r);
    } else if (n is md.Element) {
      if (n.attributes.isNotEmpty) {
        for (final k in n.attributes.keys.toList()) {
          n.attributes[k] = restoreStr(n.attributes[k]!);
        }
      }
      if (n.children != null) _restoreAstText(n.children!, restoreMap);
    }
  }
}

void _restoreHardBreakPlaceholders(List<md.Node> nodes) {
  for (var i = 0; i < nodes.length; i++) {
    final node = nodes[i];
    if (node is md.Text && node.text.contains('\u001E')) {
      final parts = node.text.split('\u001E');
      final replacement = <md.Node>[];
      for (var p = 0; p < parts.length; p++) {
        if (parts[p].isNotEmpty) replacement.add(md.Text(parts[p]));
        if (p + 1 < parts.length) replacement.add(md.Element.empty('br'));
      }
      nodes.removeAt(i);
      nodes.insertAll(i, replacement);
      i += replacement.length - 1;
    } else if (node is md.Element && node.children != null) {
      _restoreHardBreakPlaceholders(node.children!);
    }
  }
}

// =============================================================================
// CommonMark 0.31.2 Strict Inline Fixes
// =============================================================================

/// Sentinel marking entity-decoded leading whitespace so HtmlRenderer does not
/// trimLeft `&nbsp;` or `&#9;` at paragraph/line starts (fixes Ex 25 & 40).
const String _kDecodedWsSentinel = '\uE000';

class _StrictDecodeHtmlSyntax extends md.DecodeHtmlSyntax {
  @override
  bool tryMatch(md.InlineParser parser, [int? startMatchPos]) {
    if (parser.pos > 0 && parser.charAt(parser.pos - 1) == 0x60 /* ` */) {
      return false;
    }
    final match = pattern.matchAsPrefix(parser.source, parser.pos);
    if (match == null) return false;
    final raw = match.group(0)!;
    if (raw == '&nbsp;' ||
        raw == '&#9;' ||
        raw == '&#09;' ||
        raw == '&#x9;' ||
        raw == '&#x09;' ||
        raw == '&#160;' ||
        raw == '&#xA0;' ||
        raw == '&#xa0;') {
      parser.writeText();
      final decoded = switch (raw) {
        '&nbsp;' || '&#160;' || '&#xA0;' || '&#xa0;' => '\u00A0',
        _ => '\t',
      };
      parser.addNode(md.Text('$_kDecodedWsSentinel$decoded'));
      parser.consume(raw.length);
      return true;
    }
    return super.tryMatch(parser, startMatchPos);
  }
}

/// Supports HTML5 comments including `<!-->`, `<!--->`, and interior `--`
/// sequences (fixes CommonMark 0.31.2 Ex 625 & 626).
class _StrictInlineHtmlSyntax extends md.TextSyntax {
  static const _namedTag =
      r'<[a-zA-Z][a-zA-Z0-9-]*'
      r'(?:\s+[a-zA-Z_:][a-zA-Z0-9._:-]*'
      r'''(?:\s*=\s*(?:[^\s"'=<>`]+?|'[^']*?'|"[^"]*?"))?)*'''
      r'\s*/?>'
      r'|</[a-zA-Z][a-zA-Z0-9-]*\s*>';

  static const _pattern =
      '(?:$_namedTag)'
      r'|<!--(?:>|->|[\s\S]*?-->)'
      r'|<\?[\s\S]*?\?>'
      r'|<![a-zA-Z]+[\s\S]*?>'
      r'|<!\[CDATA\[[\s\S]*?\]\]>';

  _StrictInlineHtmlSyntax()
    : super(_pattern, startCharacter: 0x3C /* < */, caseSensitive: true);
}

// =============================================================================
// GFM 0.29 Strict Inline Fixes
// =============================================================================

/// Strict GFM strikethrough (fixes Ex 18 & Ex 26):
/// - Allows 1 or 2 `~` delimiters only; opener and closer lengths must match.
/// - Runs of 3+ `~` remain literal text.
/// - Parses inner content recursively so autolinks, emphasis, and code work
///   inside `~~...~~` (e.g. `~~www.google.com~~`).
class _StrictGfmStrikethroughSyntax extends md.InlineSyntax {
  _StrictGfmStrikethroughSyntax() : super(r'~+', startCharacter: 0x7E /* ~ */);

  @override
  bool tryMatch(md.InlineParser parser, [int? startMatchPos]) {
    final start = startMatchPos ?? parser.pos;
    final src = parser.source;
    if (start >= src.length || src.codeUnitAt(start) != 0x7E) return false;
    var runEnd = start;
    while (runEnd < src.length && src.codeUnitAt(runEnd) == 0x7E) {
      runEnd++;
    }
    final len = runEnd - start;
    if (len > 2) {
      parser.writeText();
      parser.addNode(md.Text(src.substring(start, runEnd)));
      parser.consume(len);
      return true;
    }
    // Opener must be left-flanking (not followed by whitespace).
    if (runEnd >= src.length ||
        md.DelimiterRun.unicodeWhitespace.contains(src[runEnd])) {
      return false;
    }
    // Find matching closer run of the exact same length `len`.
    var scan = runEnd;
    var closeStart = -1;
    var backticks = 0;
    while (scan < src.length) {
      final ch = src.codeUnitAt(scan);
      if (ch == 0x5C /* \ */ && scan + 1 < src.length) {
        scan += 2;
        continue;
      }
      if (ch == 0x60 /* ` */) {
        var btEnd = scan;
        while (btEnd < src.length && src.codeUnitAt(btEnd) == 0x60) {
          btEnd++;
        }
        final btLen = btEnd - scan;
        if (backticks == 0) {
          backticks = btLen;
        } else if (backticks == btLen) {
          backticks = 0;
        }
        scan = btEnd;
        continue;
      }
      if (backticks == 0 && ch == 0x7E) {
        var cEnd = scan;
        while (cEnd < src.length && src.codeUnitAt(cEnd) == 0x7E) {
          cEnd++;
        }
        final cLen = cEnd - scan;
        final prevChar = src[scan - 1];
        final canClose =
            cLen == len && !md.DelimiterRun.unicodeWhitespace.contains(prevChar);
        if (canClose && scan > runEnd) {
          closeStart = scan;
          break;
        }
        scan = cEnd;
        continue;
      }
      scan++;
    }
    if (closeStart == -1) return false;
    final inner = src.substring(runEnd, closeStart);
    parser.writeText();
    final children = md.InlineParser(inner, parser.document).parse();
    parser
      ..addNode(md.Element('del', children))
      ..consume(closeStart + len - start);
    return true;
  }

  @override
  bool onMatch(md.InlineParser parser, Match match) => false;
}

/// Strict GFM extended autolink syntax (fixes Ex 19).
class _StrictGfmAutolinkExtensionSyntax extends md.InlineSyntax {
  static const _urlPart =
      r'(?:(?:https?|ftp):\/\/(?:[-_a-z0-9\u00a0-\uffff\ud800-\udfff]+\.?)+|www\.(?:[-_a-z0-9\u00a0-\uffff\ud800-\udfff]+\.)+[-_a-z0-9\u00a0-\uffff\ud800-\udfff]+)'
      r'[^\s<]*';
  static const _protocolEmailPart =
      r'(?:mailto:|xmpp:)[-_.+a-z0-9]+@(?:[-_a-z0-9]+\.)+[-_a-z0-9]*[a-z0-9](?:\/[^\s<]*)?';
  static const _emailPart =
      r'[-_.+a-z0-9]+@(?:[-_a-z0-9]+\.)+[-_a-z0-9]*[a-z0-9]';

  _StrictGfmAutolinkExtensionSyntax()
    : super(
        '($_urlPart)|($_protocolEmailPart)|($_emailPart)',
        caseSensitive: false,
      );

  static bool _hasValidDomain(String url) {
    var rest = url;
    final hasScheme = rest.contains('://');
    if (hasScheme) {
      rest = rest.substring(rest.indexOf('://') + 3);
    }
    final slash = rest.indexOf(RegExp(r'[/?#]'));
    final host = slash >= 0 ? rest.substring(0, slash) : rest;
    final cleanHost = host.split(':').first;
    final parts = cleanHost.split('.');
    if (parts.any((p) => p.isEmpty)) return false;
    if (!hasScheme && parts.length < 2) return false;
    if (parts.isEmpty) return false;
    if (parts.length >= 2 &&
        (parts[parts.length - 1].contains('_') ||
            parts[parts.length - 2].contains('_'))) {
      return false;
    }
    return true;
  }

  static String _percentEncodeNonAscii(String url) {
    final buf = StringBuffer();
    for (final rune in url.runes) {
      if (rune < 0x80) {
        buf.writeCharCode(rune);
      } else {
        for (final b in utf8.encode(String.fromCharCode(rune))) {
          buf.write('%${b.toRadixString(16).toUpperCase().padLeft(2, '0')}');
        }
      }
    }
    return buf.toString();
  }

  static String _trimTrailing(String raw) {
    var s = raw;
    while (s.isNotEmpty) {
      final last = s[s.length - 1];
      if ('?!.,:*_~\'"'.contains(last)) {
        s = s.substring(0, s.length - 1);
        continue;
      }
      if (last == ')') {
        var open = 0;
        var close = 0;
        for (var i = 0; i < s.length; i++) {
          if (s[i] == '(') open++;
          if (s[i] == ')') close++;
        }
        if (close > open) {
          s = s.substring(0, s.length - 1);
          continue;
        }
      }
      if (last == ';') {
        final ent = RegExp(r'&[0-9a-zA-Z]+;$').firstMatch(s);
        if (ent != null) {
          s = s.substring(0, ent.start);
          continue;
        }
      }
      break;
    }
    return s;
  }

  @override
  bool tryMatch(md.InlineParser parser, [int? startMatchPos]) {
    startMatchPos ??= parser.pos;
    final match = pattern.matchAsPrefix(parser.source, startMatchPos);
    if (match == null) return false;

    final isUrl = match.group(1) != null;
    final isProtoEmail = match.group(2) != null;
    final isEmail = match.group(3) != null;

    if (isUrl) {
      if (startMatchPos > 0) {
        final prev = parser.source[startMatchPos - 1];
        const validPrev = {'\n', ' ', '\t', '*', '_', '~', '(', '>', '"', "'", ':'};
        if (!validPrev.contains(prev)) return false;
      }
      final trimmed = _trimTrailing(match.group(1)!);
      if (trimmed.isEmpty || !_hasValidDomain(trimmed)) return false;
      parser.writeText();
      var href = trimmed;
      if (href.toLowerCase().startsWith('www.')) href = 'http://$href';
      href = _percentEncodeNonAscii(href);
      final display = parser.encodeHtml ? _escapeText(trimmed) : trimmed;
      final el = md.Element.text('a', display)..attributes['href'] = href;
      parser
        ..addNode(el)
        ..consume(trimmed.length);
      return true;
    }

    if (isProtoEmail) {
      final raw = match.group(2)!;
      if (startMatchPos > 0) {
        final prev = parser.source.codeUnitAt(startMatchPos - 1);
        final isAlphaNum =
            (prev >= 0x41 && prev <= 0x5A) ||
            (prev >= 0x61 && prev <= 0x7A) ||
            (prev >= 0x30 && prev <= 0x39);
        if (isAlphaNum) return false;
      }
      var trimmed = _trimTrailing(raw);
      if (trimmed.toLowerCase().startsWith('mailto:')) {
        final slash = trimmed.indexOf('/');
        if (slash >= 0) trimmed = trimmed.substring(0, slash);
      }
      final el = md.Element.text(
        'a',
        parser.encodeHtml ? _escapeText(trimmed) : trimmed,
      )..attributes['href'] = trimmed;
      parser.writeText();
      parser
        ..addNode(el)
        ..consume(trimmed.length);
      return true;
    }

    if (isEmail) {
      final raw = match.group(3)!;
      if (match.end < parser.source.length) {
        final next = parser.source[match.end];
        if (next == '_' || next == '-') return false;
      }
      if (startMatchPos > 0 && parser.source[startMatchPos - 1] == '@') {
        return false;
      }
      // Do not consume trailing '.' or '/' that belong to surrounding sentence
      // or separate email.
      final trimmed = _trimTrailing(raw);
      parser.writeText();
      final display = parser.encodeHtml ? _escapeText(trimmed) : trimmed;
      final el = md.Element.text('a', display)
        ..attributes['href'] = 'mailto:$trimmed';
      parser
        ..addNode(el)
        ..consume(trimmed.length);
      return true;
    }

    return false;
  }

  @override
  bool onMatch(md.InlineParser parser, Match match) => false;

  static String _escapeText(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');
}

// =============================================================================
// Outline Dialect Extensions (active ONLY in OutlineMarkdownMode.outline)
// =============================================================================

/// Inline LaTeX math (`$...$`), faithfully matching Outline's `rules/math.ts`
/// currency-safe delimiter rules.
class OutlineMathInlineSyntax extends md.InlineSyntax {
  OutlineMathInlineSyntax() : super(r'\$', startCharacter: 0x24 /* $ */);

  static ({bool canOpen, bool canClose}) _checkDelimiter(String src, int pos) {
    var canOpen = true;
    var canClose = true;
    final prev = pos > 0 ? src.codeUnitAt(pos - 1) : -1;
    final next = pos + 1 < src.length ? src.codeUnitAt(pos + 1) : -1;
    if (prev == 0x20 || prev == 0x09 || (next >= 0x30 && next <= 0x39)) {
      canClose = false;
    }
    if (next == 0x20 || next == 0x09 || next == -1) {
      canOpen = false;
    }
    return (canOpen: canOpen, canClose: canClose);
  }

  @override
  bool tryMatch(md.InlineParser parser, [int? startMatchPos]) {
    final start = startMatchPos ?? parser.pos;
    final src = parser.source;
    if (start >= src.length || src.codeUnitAt(start) != 0x24) return false;
    if (start + 1 < src.length && src.codeUnitAt(start + 1) == 0x24) {
      final close = src.indexOf(r'$$', start + 2);
      if (close > start + 2 && !src.substring(start + 2, close).contains('\n')) {
        parser.writeText();
        final expr = src.substring(start + 2, close);
        final el = md.Element.text('math', expr)
          ..attributes['data-display'] = 'true';
        parser
          ..addNode(el)
          ..consume(close - start + 2);
        return true;
      }
      return false;
    }
    final openRes = _checkDelimiter(src, start);
    if (!openRes.canOpen) return false;
    final bodyStart = start + 1;
    var pos = bodyStart;
    while ((pos = src.indexOf(r'$', pos)) != -1) {
      var bs = pos - 1;
      while (bs >= 0 && src.codeUnitAt(bs) == 0x5C) {
        bs--;
      }
      if ((pos - bs) % 2 == 1) break;
      pos++;
    }
    if (pos == -1 || pos == bodyStart) return false;
    final expr = src.substring(bodyStart, pos);
    if (expr.contains('\n')) return false;
    final closeRes = _checkDelimiter(src, pos);
    if (!closeRes.canClose) return false;
    parser.writeText();
    final el = md.Element.text('math', expr)
      ..attributes['data-display'] = 'false';
    parser
      ..addNode(el)
      ..consume(pos - start + 1);
    return true;
  }

  @override
  bool onMatch(md.InlineParser parser, Match match) => false;
}

/// Block LaTeX math (`$$...$$`), matching Outline's `rules/math.ts`.
class OutlineMathBlockSyntax extends md.BlockSyntax {
  const OutlineMathBlockSyntax();

  @override
  RegExp get pattern => RegExp(r'^[ ]{0,3}\$\$');

  @override
  bool canParse(md.BlockParser parser) {
    final line = parser.current.content.trimLeft();
    if (!line.startsWith(r'$$')) return false;
    final after = line.substring(2).trim();
    if (after.isEmpty) return true;
    return after.endsWith(r'$$') && after.length >= 2;
  }

  @override
  md.Node parse(md.BlockParser parser) {
    final firstTrim = parser.current.content.trim();
    parser.advance();
    if (firstTrim.length >= 4 && firstTrim.endsWith(r'$$')) {
      final expr = firstTrim.substring(2, firstTrim.length - 2).trim();
      return md.Element.text('math-block', expr);
    }
    final body = <String>[];
    while (!parser.isDone) {
      final raw = parser.current.content;
      final t = raw.trim();
      parser.advance();
      if (t == r'$$') break;
      if (t.endsWith(r'$$')) {
        final before = t.substring(0, t.length - 2).trimRight();
        if (before.isNotEmpty) body.add(before);
        break;
      }
      body.add(raw);
    }
    return md.Element.text('math-block', body.join('\n'));
  }
}

/// Outline callout notice block (`:::info|tip|success|warning|warn|danger|error`).
class OutlineNoticeBlockSyntax extends md.BlockSyntax {
  const OutlineNoticeBlockSyntax();

  @override
  RegExp get pattern => RegExp(
    r'^[ ]{0,3}:::\s*(info|tip|success|warning|warn|danger|error)\s*$',
    caseSensitive: false,
  );

  @override
  md.Node parse(md.BlockParser parser) {
    final match = pattern.firstMatch(parser.current.content)!;
    final variant = match.group(1)!.toLowerCase();
    parser.advance();
    final lines = <md.Line>[];
    while (!parser.isDone && parser.current.content.trim() != ':::') {
      lines.add(parser.current);
      parser.advance();
    }
    if (!parser.isDone) parser.advance();
    final children = md.BlockParser(lines, parser.document).parseLines();
    return md.Element('notice', children)..attributes['data-variant'] = variant;
  }
}

/// Outline collapsible toggle block (`+++ Summary` ... `+++`).
class OutlineToggleBlockSyntax extends md.BlockSyntax {
  const OutlineToggleBlockSyntax();

  @override
  RegExp get pattern => RegExp(r'^[ ]{0,3}\+\+\+(.*)$');

  @override
  md.Node parse(md.BlockParser parser) {
    final match = pattern.firstMatch(parser.current.content)!;
    final summary = (match.group(1) ?? '').trim();
    parser.advance();
    final lines = <md.Line>[];
    while (!parser.isDone && parser.current.content.trim() != '+++') {
      lines.add(parser.current);
      parser.advance();
    }
    if (!parser.isDone) parser.advance();
    final children = md.BlockParser(lines, parser.document).parseLines();
    return md.Element('toggle', children)..attributes['data-summary'] = summary;
  }
}

/// Outline embed block (`:::embed <target>` ... `:::`).
class OutlineEmbedBlockSyntax extends md.BlockSyntax {
  const OutlineEmbedBlockSyntax();

  @override
  RegExp get pattern =>
      RegExp(r'^[ ]{0,3}:::\s*embed\s+(.+)$', caseSensitive: false);

  @override
  md.Node parse(md.BlockParser parser) {
    final match = pattern.firstMatch(parser.current.content)!;
    final url = match.group(1)!.trim();
    parser.advance();
    final body = <String>[];
    while (!parser.isDone && parser.current.content.trim() != ':::') {
      body.add(parser.current.content);
      parser.advance();
    }
    if (!parser.isDone) parser.advance();
    return md.Element.text('embed', body.join('\n'))..attributes['data-url'] = url;
  }
}

/// Outline inline table of contents (`[TOC]`).
class OutlineTocBlockSyntax extends md.BlockSyntax {
  const OutlineTocBlockSyntax();

  @override
  RegExp get pattern => RegExp(r'^[ ]{0,3}\[TOC\]\s*$', caseSensitive: false);

  @override
  md.Node parse(md.BlockParser parser) {
    parser.advance();
    return md.Element.empty('toc');
  }
}

/// Outline highlight syntax (`==text==`).
class OutlineHighlightSyntax extends md.InlineSyntax {
  OutlineHighlightSyntax() : super(r'==', startCharacter: 0x3D /* = */);

  @override
  bool tryMatch(md.InlineParser parser, [int? startMatchPos]) {
    final start = startMatchPos ?? parser.pos;
    final src = parser.source;
    if (start + 4 > src.length) return false;
    if (src.codeUnitAt(start) != 0x3D || src.codeUnitAt(start + 1) != 0x3D) {
      return false;
    }
    if (src.codeUnitAt(start + 2) == 0x3D) return false;
    final close = src.indexOf('==', start + 2);
    if (close <= start + 2) return false;
    if (src.substring(start + 2, close).contains('\n')) return false;
    if (close + 2 < src.length && src.codeUnitAt(close + 2) == 0x3D) {
      return false;
    }
    parser.writeText();
    final inner = src.substring(start + 2, close);
    final children = md.InlineParser(inner, parser.document).parse();
    parser
      ..addNode(md.Element('mark', children))
      ..consume(close - start + 2);
    return true;
  }

  @override
  bool onMatch(md.InlineParser parser, Match match) => false;
}

/// Outline underline syntax (`__text__` -> `<u>text</u>`), enabled strictly
/// in [OutlineMarkdownMode.outline].
class OutlineUnderlineInlineSyntax extends md.InlineSyntax {
  OutlineUnderlineInlineSyntax() : super(r'__', startCharacter: 0x5F /* _ */);

  @override
  bool tryMatch(md.InlineParser parser, [int? startMatchPos]) {
    final start = startMatchPos ?? parser.pos;
    final src = parser.source;
    if (start + 4 > src.length) return false;
    if (src.codeUnitAt(start) != 0x5F || src.codeUnitAt(start + 1) != 0x5F) {
      return false;
    }
    if (src.codeUnitAt(start + 2) == 0x5F ||
        md.DelimiterRun.unicodeWhitespace.contains(src[start + 2])) {
      return false;
    }
    // Disallow intraword opener.
    if (start > 0) {
      final prev = src.codeUnitAt(start - 1);
      final isWord =
          (prev >= 0x41 && prev <= 0x5A) ||
          (prev >= 0x61 && prev <= 0x7A) ||
          (prev >= 0x30 && prev <= 0x39);
      if (isWord) return false;
    }
    final close = src.indexOf('__', start + 2);
    if (close <= start + 2) return false;
    if (src.substring(start + 2, close).contains('\n')) return false;
    if (md.DelimiterRun.unicodeWhitespace.contains(src[close - 1])) return false;
    if (close + 2 < src.length) {
      final next = src.codeUnitAt(close + 2);
      final isWord =
          next == 0x5F ||
          (next >= 0x41 && next <= 0x5A) ||
          (next >= 0x61 && next <= 0x7A) ||
          (next >= 0x30 && next <= 0x39);
      if (isWord) return false;
    }
    parser.writeText();
    final inner = src.substring(start + 2, close);
    final children = md.InlineParser(inner, parser.document).parse();
    parser
      ..addNode(md.Element('u', children))
      ..consume(close - start + 2);
    return true;
  }

  @override
  bool onMatch(md.InlineParser parser, Match match) => false;
}

/// Outline wiki-link (`[[Target]]` or `[[Target|Alias]]`).
class OutlineWikiLinkSyntax extends md.InlineSyntax {
  OutlineWikiLinkSyntax()
    : super(r'\[\[([^\]\n]+)\]\]', startCharacter: 0x5B /* [ */);

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final inner = match.group(1)!;
    final pipe = inner.indexOf('|');
    final target = pipe >= 0 ? inner.substring(0, pipe).trim() : inner.trim();
    final label = pipe >= 0 ? inner.substring(pipe + 1).trim() : target;
    final el = md.Element.text('wikilink', label)
      ..attributes['data-target'] = target;
    parser.addNode(el);
    return true;
  }
}

/// Outline attachment syntax (`[attachment:name|size|mime](url)`).
class OutlineAttachmentInlineSyntax extends md.InlineSyntax {
  OutlineAttachmentInlineSyntax()
    : super(
        r'\[attachment:((?:\\.|[^|\]])*)\|(\d+)\|([^\]]*)\]\(([^)]+)\)',
        startCharacter: 0x5B /* [ */,
      );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final el = md.Element.text('attachment', match.group(1) ?? 'file')
      ..attributes['data-size'] = match.group(2) ?? '0'
      ..attributes['data-mime'] = match.group(3) ?? 'application/octet-stream'
      ..attributes['href'] = match.group(4) ?? '';
    parser.addNode(el);
    return true;
  }
}

/// Outline mention syntax (`@[Name](mention://...)`, `@[Doc](/doc/uuid)`,
/// `@[Title](https://...)`).
class OutlineMentionInlineSyntax extends md.InlineSyntax {
  OutlineMentionInlineSyntax()
    : super(
        r'@\[([^\]\n]+)\]\(([^)\n]+)\)',
        startCharacter: 0x40 /* @ */,
      );

  @override
  bool tryMatch(md.InlineParser parser, [int? startMatchPos]) {
    final start = startMatchPos ?? parser.pos;
    final src = parser.source;
    if (start > 0) {
      final prev = src.codeUnitAt(start - 1);
      final isWord =
          (prev >= 0x41 && prev <= 0x5A) ||
          (prev >= 0x61 && prev <= 0x7A) ||
          (prev >= 0x30 && prev <= 0x39) ||
          prev == 0x2E ||
          prev == 0x5F;
      if (isWord) return false;
    }
    return super.tryMatch(parser, startMatchPos);
  }

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final label = match.group(1)!;
    final href = match.group(2)!.trim();
    final isMention = href.startsWith('mention://') ||
        href.startsWith('/doc/') ||
        href.startsWith('/collection/') ||
        href.startsWith('http://') ||
        href.startsWith('https://');
    if (!isMention) return false;
    final el = md.Element.text('mention', label)..attributes['href'] = href;
    parser.addNode(el);
    return true;
  }
}

/// Outline emoji shortcode syntax (`:rocket:`, `:+1:`, etc.).
class OutlineEmojiShortcodeSyntax extends md.InlineSyntax {
  OutlineEmojiShortcodeSyntax()
    : super(r':([a-zA-Z0-9_+\-]+):', startCharacter: 0x3A /* : */);

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final emoji = lookupOutlineEmoji(match.group(1)!);
    parser.addNode(md.Text(emoji ?? match.group(0)!));
    return true;
  }
}

/// Outline image syntax supporting `![alt](url =200x100)` / `=200x` / `=x100`.
class OutlineImageSizeSyntax extends md.InlineSyntax {
  OutlineImageSizeSyntax()
    : super(
        r'!\[((?:\\.|[^\]])*)\]\((\S+?)\s+=(\d*)x(\d*)\)',
        startCharacter: 0x21 /* ! */,
      );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final el = md.Element.empty('img')
      ..attributes['alt'] = match.group(1) ?? ''
      ..attributes['src'] = match.group(2) ?? '';
    final w = match.group(3) ?? '';
    final h = match.group(4) ?? '';
    if (w.isNotEmpty) el.attributes['width'] = w;
    if (h.isNotEmpty) el.attributes['height'] = h;
    parser.addNode(el);
    return true;
  }
}

// =============================================================================
// Strict CommonMark / GFM HTML Renderer
// =============================================================================

const _kBlockTags = {
  'blockquote', 'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'hr', 'li', 'ol', 'p',
  'pre', 'ul', 'address', 'article', 'aside', 'details', 'dd', 'div', 'dl',
  'dt', 'figcaption', 'figure', 'footer', 'header', 'hgroup', 'main', 'nav',
  'section', 'table', 'thead', 'tbody', 'th', 'tr', 'td',
};

final RegExp _kTagfilterRe = RegExp(
  r'<(/?(?:title|textarea|style|xmp|iframe|noembed|noframes|script|plaintext))(?=\s|/|>|$)',
  caseSensitive: false,
);

class _StrictHtmlRenderer implements md.NodeVisitor {
  _StrictHtmlRenderer({
    required this.mode,
    required this.enableTagfilter,
    required this.footnoteLabels,
  });

  final OutlineMarkdownMode mode;
  final bool enableTagfilter;
  final List<String> footnoteLabels;

  late StringBuffer _buf;
  final _stack = <md.Element>[];
  String? _lastTag;
  int _inFootnoteSection = 0;

  String render(List<md.Node> nodes) {
    _buf = StringBuffer();
    _lastTag = null;
    for (final n in nodes) {
      if (mode == OutlineMarkdownMode.gfm &&
          n is md.Element &&
          n.tag == 'section' &&
          n.attributes['class'] == 'footnotes') {
        _renderFootnoteSection(n);
      } else {
        n.accept(this);
      }
    }
    return _buf.toString();
  }

  void _renderFootnoteSection(md.Element section) {
    if (_buf.isNotEmpty) _buf.writeln();
    _buf.writeln('<section class="footnotes" data-footnotes>');
    _buf.writeln('<ol>');
    _inFootnoteSection++;
    final ol = section.children?.firstOrNull;
    final items = (ol is md.Element) ? (ol.children ?? const <md.Node>[]) : const <md.Node>[];
    for (var i = 0; i < items.length; i++) {
      final item = items[i];
      if (item is! md.Element) continue;
      final id = item.attributes['id'] ?? '';
      final rawId = id.startsWith('fn-') ? id.substring(3) : id;
      final unescapedId = rawId.replaceAll('%2F', '/').replaceAll('%2f', '/');
      final fnIdx = i + 1;
      _buf.writeln('<li id="fn-$unescapedId">');
      final sub = _StrictHtmlRenderer(
        mode: mode,
        enableTagfilter: enableTagfilter,
        footnoteLabels: const [],
      );
      var inner = sub.render(item.children ?? const []);
      // Rewrite package:markdown backref anchors to cmark-gfm format.
      inner = inner.replaceAllMapped(
        RegExp(
          r'<a href="#(fnref-[^"]+)" class="footnote-backref">↩(?:<sup class="footnote-ref">(\d+)</sup>)?</a>',
        ),
        (m) {
          final rawHref = m.group(1)!.replaceAll('%2F', '/').replaceAll('%2f', '/');
          final sup = m.group(2);
          final label = sup == null
              ? 'Back to reference $fnIdx'
              : 'Back to reference $fnIdx-$sup';
          final supHtml = sup == null ? '' : '<sup class="footnote-ref">$sup</sup>';
          return '<a href="#$rawHref" class="footnote-backref" data-footnote-backref data-footnote-backref-idx="$fnIdx${sup == null ? '' : '-$sup'}" aria-label="$label">↩$supHtml</a>';
        },
      );
      // Move backref out of closing `</code></pre>` when last child is a code block.
      inner = inner.replaceAllMapped(
        RegExp(
          r'(</code>)\s*(<a href="#fnref-[^"]+" class="footnote-backref"[^>]*>.*?</a>)(</pre>)',
        ),
        (m) => '${m.group(1)}${m.group(3)}\n${m.group(2)}',
      );
      _buf.writeln(inner);
      _buf.writeln('</li>');
    }
    _inFootnoteSection--;
    _buf.writeln('</ol>');
    _buf.write('</section>');
  }

  @override
  void visitText(md.Text text) {
    var content = text.textContent;
    final hasWsSentinel = content.contains(_kDecodedWsSentinel);
    if (hasWsSentinel) {
      content = content.replaceAll(_kDecodedWsSentinel, '');
    }
    if (enableTagfilter &&
        (_stack.isEmpty ||
            (_stack.last.tag != 'code' && _stack.last.tag != 'pre'))) {
      content = content.replaceAllMapped(_kTagfilterRe, (m) => '&lt;${m.group(1)}');
    }
    if (!hasWsSentinel && const ['br', 'p', 'li'].contains(_lastTag)) {
      final lines = LineSplitter.split(content);
      content = content.contains('<pre>')
          ? lines.join('\n')
          : lines.map((line) => line.trimLeft()).join('\n');
      if (text.textContent.endsWith('\n')) {
        content = '$content\n';
      }
    }
    _buf.write(content);
    _lastTag = null;
  }

  @override
  bool visitElementBefore(md.Element element) {
    if (mode == OutlineMarkdownMode.commonMark) {
      if (element.tag == 'pre') {
        element.attributes.remove('data-metadata');
      }
    } else if (mode == OutlineMarkdownMode.gfm) {
      if ((element.tag == 'ul' || element.tag == 'ol') &&
          element.attributes['class'] == 'contains-task-list') {
        element.attributes.remove('class');
      }
      if (element.tag == 'li' &&
          element.attributes['class'] == 'task-list-item') {
        element.attributes.remove('class');
      }
      if (element.tag == 'input' && element.attributes['type'] == 'checkbox') {
        final checked = element.attributes.containsKey('checked');
        element.attributes.clear();
        element.attributes['type'] = 'checkbox';
        if (checked) element.attributes['checked'] = '';
        element.attributes['disabled'] = '';
        // Emit self-closing HTML5 checkbox directly (package:markdown treats
        // Element.withTag('input') as non-empty `<input></input>`).
        _buf.write('<input type="checkbox"${checked ? ' checked=""' : ''} disabled="" /> ');
        _lastTag = 'input';
        return false;
      }
      if (element.tag == 'a' &&
          _inFootnoteSection == 0 &&
          (element.attributes['id']?.startsWith('fnref-') ?? false)) {
        element.attributes['href'] =
            (element.attributes['href'] ?? '').replaceAll('%2F', '/').replaceAll('%2f', '/');
        element.attributes['id'] =
            (element.attributes['id'] ?? '').replaceAll('%2F', '/').replaceAll('%2f', '/');
        element.attributes['data-footnote-ref'] = '';
      }
      if (element.tag == 'pre') {
        element.attributes.remove('data-metadata');
      }
    }

    if (_buf.isNotEmpty && _kBlockTags.contains(element.tag)) {
      _buf.writeln();
    }
    _buf.write('<${element.tag}');
    for (final entry in element.attributes.entries) {
      if (entry.key == 'data-footnote-ref') {
        _buf.write(' data-footnote-ref');
      } else {
        _buf.write(' ${entry.key}="${entry.value}"');
      }
    }
    _lastTag = element.tag;
    if (element.isEmpty) {
      _buf.write(' />');
      if (element.tag == 'br') _buf.write('\n');
      return false;
    }
    _stack.add(element);
    _buf.write('>');
    return true;
  }

  @override
  void visitElementAfter(md.Element element) {
    if (mode == OutlineMarkdownMode.gfm &&
        element.tag == 'input' &&
        element.attributes['type'] == 'checkbox') {
      return;
    }
    if (element.children != null &&
        element.children!.isNotEmpty &&
        _kBlockTags.contains(_lastTag) &&
        _kBlockTags.contains(element.tag)) {
      _buf.writeln();
    } else if (element.tag == 'blockquote') {
      _buf.writeln();
    }
    _buf.write('</${element.tag}>');
    _lastTag = _stack.removeLast().tag;
  }
}
