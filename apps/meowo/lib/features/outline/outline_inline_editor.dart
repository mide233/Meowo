import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import '../editor/math_text.dart';

/// Live-preview Markdown [TextEditingController] that preserves exact UTF-16
/// character offsets (100% CJK IME safe) while styling bold, italic, strike,
/// highlight, inline code, inline math, links, wiki-links, and Find matches.
class OutlineTextEditingController extends TextEditingController {
  OutlineTextEditingController({
    String? text,
    bool useLeadingSentinel = false,
  })  : _useLeadingSentinel = useLeadingSentinel,
        super(
          text: useLeadingSentinel
              ? '$leadingSentinel${text ?? ''}'
              : (text ?? ''),
        );

  /// Invisible leading sentinel used on Android/mobile soft keyboards so that
  /// pressing Backspace on an empty block or at logical offset 0 deletes this
  /// character and fires `onChanged` instead of being silently swallowed.
  static const String leadingSentinel = '\u200B';

  bool _useLeadingSentinel;
  bool get useLeadingSentinel => _useLeadingSentinel;

  int get sentinelOffset =>
      (_useLeadingSentinel && text.startsWith(leadingSentinel)) ? 1 : 0;

  String get logicalText =>
      _useLeadingSentinel ? text.replaceAll(leadingSentinel, '') : text;

  int toRawOffset(int logicalOffset) =>
      (logicalOffset + sentinelOffset).clamp(sentinelOffset, text.length);

  int toLogicalOffset(int rawOffset) =>
      (rawOffset - sentinelOffset).clamp(0, logicalText.length);

  TextEditingValue get logicalValue {
    final sOff = sentinelOffset;
    final body = logicalText;
    final maxLen = body.length;
    final sel = value.selection;
    final comp = value.composing;
    return TextEditingValue(
      text: body,
      selection: sel.isValid
          ? TextSelection(
              baseOffset: (sel.baseOffset - sOff).clamp(0, maxLen),
              extentOffset: (sel.extentOffset - sOff).clamp(0, maxLen),
              affinity: sel.affinity,
              isDirectional: sel.isDirectional,
            )
          : TextSelection.collapsed(offset: maxLen),
      composing: comp.isValid
          ? TextRange(
              start: (comp.start - sOff).clamp(0, maxLen),
              end: (comp.end - sOff).clamp(0, maxLen),
            )
          : TextRange.empty,
    );
  }

  void setLogicalValue(TextEditingValue logical) {
    if (!_useLeadingSentinel) {
      value = logical;
      return;
    }
    final clean = logical.text.replaceAll(leadingSentinel, '');
    final full = '$leadingSentinel$clean';
    final maxLen = full.length;
    final sel = logical.selection;
    final comp = logical.composing;
    super.value = TextEditingValue(
      text: full,
      selection: sel.isValid
          ? TextSelection(
              baseOffset: (sel.baseOffset + 1).clamp(1, maxLen),
              extentOffset: (sel.extentOffset + 1).clamp(1, maxLen),
              affinity: sel.affinity,
              isDirectional: sel.isDirectional,
            )
          : TextSelection.collapsed(offset: maxLen),
      composing: comp.isValid && !comp.isCollapsed
          ? TextRange(
              start: (comp.start + 1).clamp(1, maxLen),
              end: (comp.end + 1).clamp(1, maxLen),
            )
          : TextRange.empty,
    );
  }

  void setLogicalText(String newText, {int? collapsedOffset}) {
    final clean = _useLeadingSentinel
        ? newText.replaceAll(leadingSentinel, '')
        : newText;
    final off = (collapsedOffset ?? clean.length).clamp(0, clean.length);
    setLogicalValue(
      TextEditingValue(
        text: clean,
        selection: TextSelection.collapsed(offset: off),
      ),
    );
  }

  void setUseLeadingSentinel(bool enabled) {
    if (_useLeadingSentinel == enabled) return;
    final composing = value.composing.isValid && !value.composing.isCollapsed;
    final prev = logicalValue;
    _useLeadingSentinel = enabled;
    if (!composing) {
      setLogicalValue(prev);
    }
  }

  @override
  set value(TextEditingValue newValue) {
    var adjusted = newValue;
    final composing =
        newValue.composing.isValid && !newValue.composing.isCollapsed;
    final shouldClamp =
        _useLeadingSentinel &&
        newValue.text.startsWith(leadingSentinel) &&
        newValue.selection.isValid &&
        (newValue.selection.baseOffset == 0 ||
            newValue.selection.extentOffset == 0) &&
        (!newValue.selection.isCollapsed ||
            !composing ||
            newValue.composing.start >= 1);
    if (shouldClamp) {
      final maxLen = newValue.text.length;
      adjusted = newValue.copyWith(
        selection: TextSelection(
          baseOffset: newValue.selection.baseOffset.clamp(1, maxLen),
          extentOffset: newValue.selection.extentOffset.clamp(1, maxLen),
          affinity: newValue.selection.affinity,
          isDirectional: newValue.selection.isDirectional,
        ),
      );
    }
    super.value = adjusted;
  }

  String _highlightQuery = '';
  bool _isActiveFindBlock = false;
  TextSpan? _cachedSpan;
  Object? _cachedKey;

  void setFindHighlight(String query, {bool isActiveBlock = false}) {
    final q = query.trim();
    if (_highlightQuery == q && _isActiveFindBlock == isActiveBlock) return;
    _highlightQuery = q;
    _isActiveFindBlock = isActiveBlock;
    _cachedKey = null;
    notifyListeners();
  }

  static final RegExp _kTokenRe = RegExp(
    r'(`[^`\n]+`)'
    r'|(\$\$[^$\n]+\$\$|(?<!\\)\$(?!\s)(?:[^$\n]*?[^\s\\])\$(?!\d))'
    r'|(\*\*[^*\n]+\*\*|__[^_\n]+__)'
    r'|(\*[^*\n]+\*|(?<![A-Za-z0-9_])_[^_\n]+_(?![A-Za-z0-9_]))'
    r'|(~~[^~\n]+~~)'
    r'|(==[^=\n]+==)'
    r'|(\[\[[^\]\n]+\]\])'
    r'|(\[[^\]\n]+\]\([^)\n]+\))',
  );

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final base = style ?? DefaultTextStyle.of(context).style;
    final scheme = Theme.of(context).colorScheme;
    final markerStyle = base.copyWith(
      color: (base.color ?? scheme.onSurface).withValues(alpha: 0.34),
      fontWeight: FontWeight.w400,
    );
    final raw = text;
    final hasSentinel =
        _useLeadingSentinel && raw.startsWith(leadingSentinel);
    if (raw.isEmpty) return TextSpan(style: base, text: '');
    if (hasSentinel && raw.length == 1) {
      return TextSpan(style: base, text: leadingSentinel);
    }

    final composingValid =
        withComposing && value.composing.isValid && !value.composing.isCollapsed;
    final key = (
      raw,
      hasSentinel,
      composingValid ? value.composing : TextRange.empty,
      _highlightQuery,
      _isActiveFindBlock,
      base,
      scheme.brightness,
      scheme.primary,
    );
    if (_cachedSpan != null && _cachedKey == key) {
      return _cachedSpan!;
    }

    final children = <InlineSpan>[];
    final body = hasSentinel ? raw.substring(1) : raw;
    if (hasSentinel) {
      children.add(TextSpan(text: leadingSentinel, style: base));
    }
    if (composingValid) {
      final shift = hasSentinel ? 1 : 0;
      final cStart = (value.composing.start - shift).clamp(0, body.length);
      final cEnd = (value.composing.end - shift).clamp(cStart, body.length);
      if (cStart > 0) {
        _appendStyledRange(
          children,
          body.substring(0, cStart),
          base,
          markerStyle,
          scheme,
        );
      }
      if (cEnd > cStart) {
        children.add(
          TextSpan(
            text: body.substring(cStart, cEnd),
            style: base.copyWith(decoration: TextDecoration.underline),
          ),
        );
      }
      if (cEnd < body.length) {
        _appendStyledRange(
          children,
          body.substring(cEnd),
          base,
          markerStyle,
          scheme,
        );
      }
      final res = TextSpan(style: base, children: children);
      _cachedKey = key;
      _cachedSpan = res;
      return res;
    }

    _appendStyledRange(children, body, base, markerStyle, scheme);
    final res = TextSpan(style: base, children: children);
    _cachedKey = key;
    _cachedSpan = res;
    return res;
  }

  void _appendStyledRange(
    List<InlineSpan> children,
    String raw,
    TextStyle base,
    TextStyle markerStyle,
    ColorScheme scheme,
  ) {
    var cursor = 0;

    void appendPlain(String slice) {
      if (slice.isEmpty) return;
      if (_highlightQuery.isEmpty) {
        children.add(TextSpan(text: slice, style: base));
        return;
      }
      _appendWithFindHighlight(
        children,
        slice,
        base,
        _highlightQuery,
        scheme,
        _isActiveFindBlock,
      );
    }

    void appendStyled(String slice, TextStyle s) {
      if (slice.isEmpty) return;
      if (_highlightQuery.isEmpty) {
        children.add(TextSpan(text: slice, style: s));
        return;
      }
      _appendWithFindHighlight(
        children,
        slice,
        s,
        _highlightQuery,
        scheme,
        _isActiveFindBlock,
      );
    }

    for (final m in _kTokenRe.allMatches(raw)) {
      if (m.start > cursor) {
        appendPlain(raw.substring(cursor, m.start));
      }
      final token = m.group(0)!;
      if (m.group(1) != null) {
        // Inline code
        children.add(TextSpan(text: '`', style: markerStyle));
        appendStyled(
          token.substring(1, token.length - 1),
          base.copyWith(
            fontFamily: 'monospace',
            fontSize: (base.fontSize ?? 15.5) * 0.9,
            backgroundColor: scheme.surfaceContainerHighest.withValues(alpha: 0.72),
          ),
        );
        children.add(TextSpan(text: '`', style: markerStyle));
      } else if (m.group(2) != null) {
        // Inline math
        final delim = token.startsWith(r'$$') ? r'$$' : r'$';
        final inner = token.substring(delim.length, token.length - delim.length);
        children.add(TextSpan(text: delim, style: markerStyle));
        appendStyled(
          inner,
          base.copyWith(
            fontFamily: 'monospace',
            color: scheme.primary,
            backgroundColor: scheme.primaryContainer.withValues(alpha: 0.35),
          ),
        );
        children.add(TextSpan(text: delim, style: markerStyle));
      } else if (m.group(3) != null) {
        // Bold
        final delim = token.substring(0, 2);
        children.add(TextSpan(text: delim, style: markerStyle));
        appendStyled(
          token.substring(2, token.length - 2),
          base.copyWith(fontWeight: FontWeight.w700),
        );
        children.add(TextSpan(text: delim, style: markerStyle));
      } else if (m.group(4) != null) {
        // Italic
        final delim = token[0];
        children.add(TextSpan(text: delim, style: markerStyle));
        appendStyled(
          token.substring(1, token.length - 1),
          base.copyWith(fontStyle: FontStyle.italic),
        );
        children.add(TextSpan(text: delim, style: markerStyle));
      } else if (m.group(5) != null) {
        // Strikethrough
        children.add(TextSpan(text: '~~', style: markerStyle));
        appendStyled(
          token.substring(2, token.length - 2),
          base.copyWith(
            decoration: TextDecoration.lineThrough,
            color: (base.color ?? scheme.onSurface).withValues(alpha: 0.62),
          ),
        );
        children.add(TextSpan(text: '~~', style: markerStyle));
      } else if (m.group(6) != null) {
        // Highlight (WCAG AA contrast in both light & dark modes)
        final dark = scheme.brightness == Brightness.dark;
        children.add(TextSpan(text: '==', style: markerStyle));
        appendStyled(
          token.substring(2, token.length - 2),
          base.copyWith(
            backgroundColor:
                dark ? const Color(0xFF854D0E) : const Color(0xFFFDE68A),
            color: dark ? const Color(0xFFFEF9C3) : const Color(0xFF1F2937),
          ),
        );
        children.add(TextSpan(text: '==', style: markerStyle));
      } else if (m.group(7) != null) {
        // Wiki-link
        children.add(TextSpan(text: '[[', style: markerStyle));
        appendStyled(
          token.substring(2, token.length - 2),
          base.copyWith(
            color: scheme.primary,
            decoration: TextDecoration.underline,
            decorationColor: scheme.primary.withValues(alpha: 0.45),
          ),
        );
        children.add(TextSpan(text: ']]', style: markerStyle));
      } else if (m.group(8) != null) {
        // Link [label](url)
        final sep = token.indexOf('](');
        final label = token.substring(1, sep);
        final urlPart = token.substring(sep + 2, token.length - 1);
        children.add(TextSpan(text: '[', style: markerStyle));
        appendStyled(
          label,
          base.copyWith(
            color: scheme.primary,
            decoration: TextDecoration.underline,
            decorationColor: scheme.primary.withValues(alpha: 0.55),
          ),
        );
        children.add(TextSpan(text: ']($urlPart)', style: markerStyle));
      }
      cursor = m.end;
    }
    if (cursor < raw.length) {
      appendPlain(raw.substring(cursor));
    }
  }
}

void _appendWithFindHighlight(
  List<InlineSpan> out,
  String text,
  TextStyle style,
  String query,
  ColorScheme scheme,
  bool isActive, {
  GestureRecognizer? recognizer,
}) {
  final pattern = RegExp(RegExp.escape(query), caseSensitive: false);
  final dark = scheme.brightness == Brightness.dark;
  var idx = 0;
  for (final match in pattern.allMatches(text)) {
    if (match.start == match.end) continue;
    if (match.start > idx) {
      out.add(TextSpan(
        text: text.substring(idx, match.start),
        style: style,
        recognizer: recognizer,
      ));
    }
    out.add(
      TextSpan(
        text: text.substring(match.start, match.end),
        recognizer: recognizer,
        style: style.copyWith(
          backgroundColor: isActive
              ? const Color(0xFFF59E0B)
              : (dark ? const Color(0xFF713F12) : const Color(0xFFFDE68A)),
          color: isActive
              ? const Color(0xFF111827)
              : (dark ? const Color(0xFFFEF08A) : const Color(0xFF1F2937)),
        ),
      ),
    );
    idx = match.end;
  }
  if (idx < text.length) {
    out.add(TextSpan(
      text: text.substring(idx),
      style: style,
      recognizer: recognizer,
    ));
  }
}

/// Clean WYSIWYG inline display used when a block is unfocused or in Read Mode.
/// Renders clickable links, clickable `[[wikilinks]]`, inline LaTeX math,
/// inline code chips, bold/italic/strike/highlight without visible markers.
class OutlineInlineDisplay extends StatefulWidget {
  const OutlineInlineDisplay({
    super.key,
    required this.text,
    required this.style,
    this.placeholder = '',
    this.highlightQuery = '',
    this.isActiveFindBlock = false,
    this.onWikiLinkTap,
    this.onLinkTap,
    this.maxLines,
    this.overflow,
  });

  final String text;
  final TextStyle style;
  final String placeholder;
  final String highlightQuery;
  final bool isActiveFindBlock;
  final ValueChanged<String>? onWikiLinkTap;
  final ValueChanged<String>? onLinkTap;
  final int? maxLines;
  final TextOverflow? overflow;

  @override
  State<OutlineInlineDisplay> createState() => _OutlineInlineDisplayState();
}

class _OutlineInlineDisplayState extends State<OutlineInlineDisplay> {
  final List<TapGestureRecognizer> _recognizers = [];
  List<InlineSpan>? _cachedSpans;
  Object? _cachedKey;

  @override
  void dispose() {
    _resetRecognizers();
    super.dispose();
  }

  void _resetRecognizers() {
    for (final r in _recognizers) {
      r.dispose();
    }
    _recognizers.clear();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final raw = widget.text;
    if (raw.isEmpty) {
      if (_cachedSpans != null) {
        _resetRecognizers();
        _cachedSpans = null;
        _cachedKey = null;
      }
      if (widget.placeholder.isEmpty) {
        return const SizedBox(width: double.infinity, height: 24);
      }
      return Text(
        widget.placeholder,
        style: widget.style.copyWith(
          color: scheme.onSurfaceVariant.withValues(alpha: 0.45),
        ),
      );
    }

    final base = widget.style;
    final q = widget.highlightQuery.trim();
    final key = (
      raw,
      base,
      q,
      widget.isActiveFindBlock,
      scheme.brightness,
      scheme.primary,
      widget.onWikiLinkTap != null,
      widget.onLinkTap != null,
    );
    if (_cachedSpans != null && _cachedKey == key) {
      return Text.rich(
        TextSpan(style: base, children: _cachedSpans),
        maxLines: widget.maxLines,
        overflow: widget.overflow,
      );
    }
    _resetRecognizers();
    final spans = <InlineSpan>[];
    var cursor = 0;

    void pushStyled(String slice, TextStyle s, {GestureRecognizer? rec}) {
      if (slice.isEmpty) return;
      if (q.isEmpty) {
        spans.add(TextSpan(text: slice, style: s, recognizer: rec));
        return;
      }
      _appendWithFindHighlight(
        spans,
        slice,
        s,
        q,
        scheme,
        widget.isActiveFindBlock,
        recognizer: rec,
      );
    }

    for (final m in OutlineTextEditingController._kTokenRe.allMatches(raw)) {
      if (m.start > cursor) {
        pushStyled(raw.substring(cursor, m.start), base);
      }
      final token = m.group(0)!;
      if (m.group(1) != null) {
        pushStyled(
          token.substring(1, token.length - 1),
          base.copyWith(
            fontFamily: 'monospace',
            fontSize: (base.fontSize ?? 15.5) * 0.88,
            backgroundColor: scheme.surfaceContainerHighest.withValues(alpha: 0.82),
          ),
        );
      } else if (m.group(2) != null) {
        final delim = token.startsWith(r'$$') ? 2 : 1;
        final expr = token.substring(delim, token.length - delim);
        pushStyled(
          renderLatexToUnicode(expr),
          base.copyWith(
            fontStyle: FontStyle.italic,
            color: scheme.primary,
          ),
        );
      } else if (m.group(3) != null) {
        pushStyled(
          token.substring(2, token.length - 2),
          base.copyWith(fontWeight: FontWeight.w700),
        );
      } else if (m.group(4) != null) {
        pushStyled(
          token.substring(1, token.length - 1),
          base.copyWith(fontStyle: FontStyle.italic),
        );
      } else if (m.group(5) != null) {
        pushStyled(
          token.substring(2, token.length - 2),
          base.copyWith(
            decoration: TextDecoration.lineThrough,
            color: (base.color ?? scheme.onSurface).withValues(alpha: 0.58),
          ),
        );
      } else if (m.group(6) != null) {
        final dark = scheme.brightness == Brightness.dark;
        pushStyled(
          token.substring(2, token.length - 2),
          base.copyWith(
            backgroundColor:
                dark ? const Color(0xFF854D0E) : const Color(0xFFFDE68A),
            color: dark ? const Color(0xFFFEF9C3) : const Color(0xFF1F2937),
          ),
        );
      } else if (m.group(7) != null) {
        final inner = token.substring(2, token.length - 2);
        final pipe = inner.indexOf('|');
        final target = pipe >= 0 ? inner.substring(0, pipe).trim() : inner.trim();
        final label = pipe >= 0 ? inner.substring(pipe + 1).trim() : target;
        final rec = TapGestureRecognizer()
          ..onTap = widget.onWikiLinkTap == null
              ? null
              : () => widget.onWikiLinkTap!(target);
        _recognizers.add(rec);
        pushStyled(
          label,
          base.copyWith(
            color: scheme.primary,
            fontWeight: FontWeight.w500,
            decoration: TextDecoration.underline,
            decorationColor: scheme.primary.withValues(alpha: 0.45),
          ),
          rec: widget.onWikiLinkTap != null ? rec : null,
        );
      } else if (m.group(8) != null) {
        final sep = token.indexOf('](');
        final label = token.substring(1, sep);
        final href = token.substring(sep + 2, token.length - 1).trim();
        final rec = TapGestureRecognizer()
          ..onTap = widget.onLinkTap == null ? null : () => widget.onLinkTap!(href);
        _recognizers.add(rec);
        pushStyled(
          label,
          base.copyWith(
            color: scheme.primary,
            decoration: TextDecoration.underline,
            decorationColor: scheme.primary.withValues(alpha: 0.55),
          ),
          rec: widget.onLinkTap != null ? rec : null,
        );
      }
      cursor = m.end;
    }
    if (cursor < raw.length) {
      pushStyled(raw.substring(cursor), base);
    }
    _cachedKey = key;
    _cachedSpans = spans;
    return Text.rich(
      TextSpan(style: base, children: spans),
      maxLines: widget.maxLines,
      overflow: widget.overflow,
    );
  }
}

/// Wraps or unwraps the active selection with symmetric Markdown [marker]
/// (`**`, `*`, `~~`, `==`, `` ` ``, `$`).
TextEditingValue toggleInlineMarker(TextEditingValue value, String marker) {
  final text = value.text;
  final sel = value.selection;
  if (!sel.isValid) return value;
  final start = sel.start.clamp(0, text.length);
  final end = sel.end.clamp(0, text.length);
  final mLen = marker.length;

  if (start == end) {
    final next = '${text.substring(0, start)}$marker$marker${text.substring(end)}';
    return TextEditingValue(
      text: next,
      selection: TextSelection.collapsed(offset: start + mLen),
    );
  }
  final selected = text.substring(start, end);
  // Unwrap if markers surround selection.
  if (start >= mLen &&
      end + mLen <= text.length &&
      text.substring(start - mLen, start) == marker &&
      text.substring(end, end + mLen) == marker) {
    final next =
        '${text.substring(0, start - mLen)}$selected${text.substring(end + mLen)}';
    return TextEditingValue(
      text: next,
      selection: TextSelection(
        baseOffset: start - mLen,
        extentOffset: end - mLen,
      ),
    );
  }
  // Unwrap if selection itself includes markers.
  if (selected.length >= mLen * 2 &&
      selected.startsWith(marker) &&
      selected.endsWith(marker)) {
    final inner = selected.substring(mLen, selected.length - mLen);
    final next = '${text.substring(0, start)}$inner${text.substring(end)}';
    return TextEditingValue(
      text: next,
      selection: TextSelection(
        baseOffset: start,
        extentOffset: start + inner.length,
      ),
    );
  }
  final next =
      '${text.substring(0, start)}$marker$selected$marker${text.substring(end)}';
  return TextEditingValue(
    text: next,
    selection: TextSelection(
      baseOffset: start + mLen,
      extentOffset: end + mLen,
    ),
  );
}

TextEditingValue applyInlineLink(
  TextEditingValue value,
  String url, {
  String? fallbackLabel,
}) {
  final text = value.text;
  final sel = value.selection.isValid
      ? value.selection
      : TextSelection.collapsed(offset: text.length);
  final start = sel.start.clamp(0, text.length);
  final end = sel.end.clamp(0, text.length);
  final label = start == end ? (fallbackLabel ?? url) : text.substring(start, end);
  final insert = '[$label]($url)';
  final next = '${text.substring(0, start)}$insert${text.substring(end)}';
  return TextEditingValue(
    text: next,
    selection: TextSelection.collapsed(offset: start + insert.length),
  );
}

TextEditingValue applyWikiLink(TextEditingValue value, String target) {
  final text = value.text;
  final sel = value.selection.isValid
      ? value.selection
      : TextSelection.collapsed(offset: text.length);
  final start = sel.start.clamp(0, text.length);
  final end = sel.end.clamp(0, text.length);
  final insert = '[[$target]]';
  final next = '${text.substring(0, start)}$insert${text.substring(end)}';
  return TextEditingValue(
    text: next,
    selection: TextSelection.collapsed(offset: start + insert.length),
  );
}
