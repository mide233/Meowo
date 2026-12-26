import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:markdown/markdown.dart' as md;

import '../editor/math_box_painter.dart';
import 'outline_markdown_engine.dart';

/// Returns the LaTeX expression inside an inline `$...$` span containing
/// (or directly adjacent to) [cursorOffset], or `null` if the caret is outside
/// any inline math expression. Currency values like `$10 or $20` are ignored.
String? activeInlineMathAtCursor(String text, int cursorOffset) {
  if (text.isEmpty || !text.contains(r'$')) return null;
  final pos = cursorOffset.clamp(0, text.length);
  var i = 0;
  while (i < text.length) {
    if (text.codeUnitAt(i) == 0x5C /* \ */) {
      i += 2;
      continue;
    }
    if (text.codeUnitAt(i) == 0x60 /* ` */) {
      var btEnd = i;
      while (btEnd < text.length && text.codeUnitAt(btEnd) == 0x60) {
        btEnd++;
      }
      final btLen = btEnd - i;
      var scan = btEnd;
      while (scan < text.length) {
        if (text.codeUnitAt(scan) == 0x60) {
          var cEnd = scan;
          while (cEnd < text.length && text.codeUnitAt(cEnd) == 0x60) {
            cEnd++;
          }
          if (cEnd - scan == btLen) {
            scan = cEnd;
            break;
          }
          scan = cEnd;
          continue;
        }
        scan++;
      }
      i = scan;
      continue;
    }
    if (text.codeUnitAt(i) == 0x24 /* $ */) {
      final isDouble = i + 1 < text.length && text.codeUnitAt(i + 1) == 0x24;
      final delim = isDouble ? r'$$' : r'$';
      final bodyStart = i + delim.length;
      if (!isDouble) {
        final next = bodyStart < text.length ? text.codeUnitAt(bodyStart) : -1;
        if (next == 0x20 || next == 0x09 || next == -1) {
          i++;
          continue;
        }
      }
      var close = bodyStart;
      while (close < text.length) {
        final found = text.indexOf(delim, close);
        if (found == -1) {
          close = -1;
          break;
        }
        var bs = found - 1;
        while (bs >= 0 && text.codeUnitAt(bs) == 0x5C) {
          bs--;
        }
        if ((found - bs) % 2 == 1) {
          close = found;
          break;
        }
        close = found + 1;
      }
      if (close == -1 || close == bodyStart) {
        i = bodyStart;
        continue;
      }
      final spanEnd = close + delim.length;
      final expr = text.substring(bodyStart, close);
      if (expr.contains('\n')) {
        i = spanEnd;
        continue;
      }
      if (!isDouble) {
        final prevClose = text.codeUnitAt(close - 1);
        final nextClose = spanEnd < text.length ? text.codeUnitAt(spanEnd) : -1;
        if (prevClose == 0x20 ||
            prevClose == 0x09 ||
            (nextClose >= 0x30 && nextClose <= 0x39)) {
          i++;
          continue;
        }
      }
      if (pos >= i && pos <= spanEnd) {
        return expr.trim().isEmpty ? null : expr.trim();
      }
      i = spanEnd;
      continue;
    }
    i++;
  }
  return null;
}

/// Live-preview Markdown [TextEditingController] that preserves exact UTF-16
/// character offsets (100% CJK IME safe) while styling nested bold/italic,
/// strike, highlight, underline, inline code (multi-backtick safe), inline
/// math (currency-safe), links, wiki-links, mentions, emoji shortcodes,
/// backslash escapes, and Find matches.
class OutlineTextEditingController extends TextEditingController {
  OutlineTextEditingController({
    String? text,
    bool useLeadingSentinel = false,
  }) : _useLeadingSentinel = useLeadingSentinel,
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
        _appendEditingSpans(
          children,
          body.substring(0, cStart),
          base,
          markerStyle,
          scheme,
          _highlightQuery,
          _isActiveFindBlock,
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
        _appendEditingSpans(
          children,
          body.substring(cEnd),
          base,
          markerStyle,
          scheme,
          _highlightQuery,
          _isActiveFindBlock,
        );
      }
      final res = TextSpan(style: base, children: children);
      _cachedKey = key;
      _cachedSpan = res;
      return res;
    }

    _appendEditingSpans(
      children,
      body,
      base,
      markerStyle,
      scheme,
      _highlightQuery,
      _isActiveFindBlock,
    );
    final res = TextSpan(style: base, children: children);
    _cachedKey = key;
    _cachedSpan = res;
    return res;
  }
}

final RegExp _kAutolinkHintRe = RegExp(
  r'^(?:https?://|www\.)[^\s<>()]+',
  caseSensitive: false,
);
final RegExp _kEmojiHintRe = RegExp(r'^:[a-zA-Z0-9_+\-]+:');

/// Offset-preserving recursive scanner for live-preview editing.
/// INVARIANT: the concatenation of all emitted [TextSpan.text] values equals
/// [raw] verbatim (100% UTF-16 offset preservation for IME composing & caret).
void _appendEditingSpans(
  List<InlineSpan> out,
  String raw,
  TextStyle style,
  TextStyle markerStyle,
  ColorScheme scheme,
  String query,
  bool isActiveFind, {
  int depth = 0,
}) {
  if (raw.isEmpty) return;
  if (depth > 8) {
    _emitPlainOrFind(out, raw, style, query, scheme, isActiveFind);
    return;
  }
  final dark = scheme.brightness == Brightness.dark;
  var plainStart = 0;
  var i = 0;

  void flushPlain(int end) {
    if (end > plainStart) {
      _emitPlainOrFind(
        out,
        raw.substring(plainStart, end),
        style,
        query,
        scheme,
        isActiveFind,
      );
    }
    plainStart = end;
  }

  while (i < raw.length) {
    final ch = raw.codeUnitAt(i);

    // 1. Backslash escape `\*`, `\$`, etc.
    if (ch == 0x5C /* \ */ && i + 1 < raw.length) {
      final next = raw.codeUnitAt(i + 1);
      final isAsciiPunct =
          (next >= 0x21 && next <= 0x2F) ||
          (next >= 0x3A && next <= 0x40) ||
          (next >= 0x5B && next <= 0x60) ||
          (next >= 0x7B && next <= 0x7E);
      if (isAsciiPunct) {
        flushPlain(i);
        out.add(TextSpan(text: r'\', style: markerStyle));
        _emitPlainOrFind(out, raw[i + 1], style, query, scheme, isActiveFind);
        i += 2;
        plainStart = i;
        continue;
      }
    }

    // 2. Multi-backtick inline code span `` `code` `` or `` ``a`b`` ``
    if (ch == 0x60 /* ` */) {
      var btEnd = i;
      while (btEnd < raw.length && raw.codeUnitAt(btEnd) == 0x60) {
        btEnd++;
      }
      final btLen = btEnd - i;
      var scan = btEnd;
      var closeStart = -1;
      while (scan < raw.length) {
        if (raw.codeUnitAt(scan) == 0x60) {
          var cEnd = scan;
          while (cEnd < raw.length && raw.codeUnitAt(cEnd) == 0x60) {
            cEnd++;
          }
          if (cEnd - scan == btLen) {
            closeStart = scan;
            break;
          }
          scan = cEnd;
          continue;
        }
        scan++;
      }
      if (closeStart > btEnd) {
        flushPlain(i);
        final delim = raw.substring(i, btEnd);
        final codeStyle = style.copyWith(
          fontFamily: 'monospace',
          fontSize: (style.fontSize ?? 15.5) * 0.9,
          backgroundColor: scheme.surfaceContainerHighest.withValues(alpha: 0.72),
        );
        out.add(TextSpan(text: delim, style: markerStyle));
        _emitPlainOrFind(
          out,
          raw.substring(btEnd, closeStart),
          codeStyle,
          query,
          scheme,
          isActiveFind,
        );
        out.add(TextSpan(text: delim, style: markerStyle));
        i = closeStart + btLen;
        plainStart = i;
        continue;
      }
      i = btEnd;
      continue;
    }

    // 3. Currency-safe inline math `$...$` or `$$...$$`
    if (ch == 0x24 /* $ */) {
      final isDouble = i + 1 < raw.length && raw.codeUnitAt(i + 1) == 0x24;
      final delim = isDouble ? r'$$' : r'$';
      final bodyStart = i + delim.length;
      final validOpen =
          isDouble ||
          (bodyStart < raw.length &&
              raw.codeUnitAt(bodyStart) != 0x20 &&
              raw.codeUnitAt(bodyStart) != 0x09);
      if (validOpen) {
        var close = -1;
        var scan = bodyStart;
        while (scan < raw.length) {
          final found = raw.indexOf(delim, scan);
          if (found == -1) break;
          var bs = found - 1;
          while (bs >= 0 && raw.codeUnitAt(bs) == 0x5C) {
            bs--;
          }
          if ((found - bs) % 2 == 1) {
            close = found;
            break;
          }
          scan = found + 1;
        }
        if (close > bodyStart && !raw.substring(bodyStart, close).contains('\n')) {
          final spanEnd = close + delim.length;
          final validClose =
              isDouble ||
              (raw.codeUnitAt(close - 1) != 0x20 &&
                  raw.codeUnitAt(close - 1) != 0x09 &&
                  !(spanEnd < raw.length &&
                      raw.codeUnitAt(spanEnd) >= 0x30 &&
                      raw.codeUnitAt(spanEnd) <= 0x39));
          if (validClose) {
            flushPlain(i);
            out.add(TextSpan(text: delim, style: markerStyle));
            _emitPlainOrFind(
              out,
              raw.substring(bodyStart, close),
              style.copyWith(
                fontFamily: 'monospace',
                color: scheme.primary,
                backgroundColor: scheme.primaryContainer.withValues(alpha: 0.35),
              ),
              query,
              scheme,
              isActiveFind,
            );
            out.add(TextSpan(text: delim, style: markerStyle));
            i = spanEnd;
            plainStart = i;
            continue;
          }
        }
      }
      i++;
      continue;
    }

    // 4. Bold+Italic `***...***`, Bold `**...**`, Italic `*...*`
    if (ch == 0x2A /* * */) {
      var runEnd = i;
      while (runEnd < raw.length && raw.codeUnitAt(runEnd) == 0x2A) {
        runEnd++;
      }
      final runLen = runEnd - i;
      if (runLen >= 3) {
        final close = _findSymmetricCloser(raw, runEnd, '***');
        if (close > runEnd) {
          flushPlain(i);
          out.add(TextSpan(text: '***', style: markerStyle));
          _appendEditingSpans(
            out,
            raw.substring(runEnd, close),
            style.copyWith(fontWeight: FontWeight.w700, fontStyle: FontStyle.italic),
            markerStyle,
            scheme,
            query,
            isActiveFind,
            depth: depth + 1,
          );
          out.add(TextSpan(text: '***', style: markerStyle));
          i = close + 3;
          plainStart = i;
          continue;
        }
      }
      if (runLen >= 2) {
        final close = _findSymmetricCloser(raw, i + 2, '**');
        if (close > i + 2) {
          flushPlain(i);
          out.add(TextSpan(text: '**', style: markerStyle));
          _appendEditingSpans(
            out,
            raw.substring(i + 2, close),
            style.copyWith(fontWeight: FontWeight.w700),
            markerStyle,
            scheme,
            query,
            isActiveFind,
            depth: depth + 1,
          );
          out.add(TextSpan(text: '**', style: markerStyle));
          i = close + 2;
          plainStart = i;
          continue;
        }
      }
      if (runLen == 1) {
        final close = _findSymmetricCloser(raw, i + 1, '*');
        if (close > i + 1 && raw.codeUnitAt(i + 1) != 0x20) {
          flushPlain(i);
          out.add(TextSpan(text: '*', style: markerStyle));
          _appendEditingSpans(
            out,
            raw.substring(i + 1, close),
            style.copyWith(fontStyle: FontStyle.italic),
            markerStyle,
            scheme,
            query,
            isActiveFind,
            depth: depth + 1,
          );
          out.add(TextSpan(text: '*', style: markerStyle));
          i = close + 1;
          plainStart = i;
          continue;
        }
      }
      i++;
      continue;
    }

    // 5. Underline `__...__` or Italic `_..._` (Outline dialect)
    if (ch == 0x5F /* _ */) {
      final isWordPrev =
          i > 0 && _isAsciiWord(raw.codeUnitAt(i - 1));
      if (!isWordPrev) {
        if (i + 1 < raw.length && raw.codeUnitAt(i + 1) == 0x5F) {
          final close = _findSymmetricCloser(raw, i + 2, '__');
          if (close > i + 2 &&
              raw.codeUnitAt(i + 2) != 0x20 &&
              raw.codeUnitAt(close - 1) != 0x20 &&
              (close + 2 >= raw.length || !_isAsciiWord(raw.codeUnitAt(close + 2)))) {
            flushPlain(i);
            out.add(TextSpan(text: '__', style: markerStyle));
            _appendEditingSpans(
              out,
              raw.substring(i + 2, close),
              style.copyWith(decoration: TextDecoration.underline),
              markerStyle,
              scheme,
              query,
              isActiveFind,
              depth: depth + 1,
            );
            out.add(TextSpan(text: '__', style: markerStyle));
            i = close + 2;
            plainStart = i;
            continue;
          }
        } else if (i + 1 < raw.length && raw.codeUnitAt(i + 1) != 0x20) {
          final close = _findSymmetricCloser(raw, i + 1, '_');
          if (close > i + 1 &&
              raw.codeUnitAt(close - 1) != 0x20 &&
              (close + 1 >= raw.length || !_isAsciiWord(raw.codeUnitAt(close + 1)))) {
            flushPlain(i);
            out.add(TextSpan(text: '_', style: markerStyle));
            _appendEditingSpans(
              out,
              raw.substring(i + 1, close),
              style.copyWith(fontStyle: FontStyle.italic),
              markerStyle,
              scheme,
              query,
              isActiveFind,
              depth: depth + 1,
            );
            out.add(TextSpan(text: '_', style: markerStyle));
            i = close + 1;
            plainStart = i;
            continue;
          }
        }
      }
      i++;
      continue;
    }

    // 6. Strikethrough `~~...~~`
    if (ch == 0x7E /* ~ */ && i + 1 < raw.length && raw.codeUnitAt(i + 1) == 0x7E) {
      final close = _findSymmetricCloser(raw, i + 2, '~~');
      if (close > i + 2 &&
          (i + 2 >= raw.length || raw.codeUnitAt(i + 2) != 0x7E)) {
        flushPlain(i);
        out.add(TextSpan(text: '~~', style: markerStyle));
        _appendEditingSpans(
          out,
          raw.substring(i + 2, close),
          style.copyWith(
            decoration: TextDecoration.lineThrough,
            color: (style.color ?? scheme.onSurface).withValues(alpha: 0.62),
          ),
          markerStyle,
          scheme,
          query,
          isActiveFind,
          depth: depth + 1,
        );
        out.add(TextSpan(text: '~~', style: markerStyle));
        i = close + 2;
        plainStart = i;
        continue;
      }
    }

    // 7. Highlight `==...==`
    if (ch == 0x3D /* = */ && i + 1 < raw.length && raw.codeUnitAt(i + 1) == 0x3D) {
      final close = _findSymmetricCloser(raw, i + 2, '==');
      if (close > i + 2 &&
          raw.codeUnitAt(i + 2) != 0x3D &&
          (close + 2 >= raw.length || raw.codeUnitAt(close + 2) != 0x3D)) {
        flushPlain(i);
        out.add(TextSpan(text: '==', style: markerStyle));
        _appendEditingSpans(
          out,
          raw.substring(i + 2, close),
          style.copyWith(
            backgroundColor:
                dark ? const Color(0xFF854D0E) : const Color(0xFFFDE68A),
            color: dark ? const Color(0xFFFEF9C3) : const Color(0xFF1F2937),
          ),
          markerStyle,
          scheme,
          query,
          isActiveFind,
          depth: depth + 1,
        );
        out.add(TextSpan(text: '==', style: markerStyle));
        i = close + 2;
        plainStart = i;
        continue;
      }
    }

    // 8. Wiki-link `[[...]]`
    if (ch == 0x5B /* [ */ && i + 1 < raw.length && raw.codeUnitAt(i + 1) == 0x5B) {
      final close = raw.indexOf(']]', i + 2);
      if (close > i + 2 && !raw.substring(i + 2, close).contains('\n')) {
        flushPlain(i);
        out.add(TextSpan(text: '[[', style: markerStyle));
        _emitPlainOrFind(
          out,
          raw.substring(i + 2, close),
          style.copyWith(
            color: scheme.primary,
            decoration: TextDecoration.underline,
            decorationColor: scheme.primary.withValues(alpha: 0.45),
          ),
          query,
          scheme,
          isActiveFind,
        );
        out.add(TextSpan(text: ']]', style: markerStyle));
        i = close + 2;
        plainStart = i;
        continue;
      }
    }

    // 9. Mention `@[Label](href)`
    if (ch == 0x40 /* @ */ && i + 1 < raw.length && raw.codeUnitAt(i + 1) == 0x5B) {
      final sep = raw.indexOf('](', i + 2);
      if (sep > i + 2) {
        final close = raw.indexOf(')', sep + 2);
        if (close > sep + 2 && !raw.substring(i + 2, close).contains('\n')) {
          flushPlain(i);
          out.add(TextSpan(text: '@[', style: markerStyle));
          _emitPlainOrFind(
            out,
            raw.substring(i + 2, sep),
            style.copyWith(
              color: scheme.primary,
              fontWeight: FontWeight.w500,
              backgroundColor: scheme.primaryContainer.withValues(alpha: 0.35),
            ),
            query,
            scheme,
            isActiveFind,
          );
          out.add(TextSpan(text: raw.substring(sep, close + 1), style: markerStyle));
          i = close + 1;
          plainStart = i;
          continue;
        }
      }
    }

    // 10. Link `[label](url)`
    if (ch == 0x5B /* [ */) {
      final sep = raw.indexOf('](', i + 1);
      if (sep > i + 1 && !raw.substring(i + 1, sep).contains('\n')) {
        final close = raw.indexOf(')', sep + 2);
        if (close > sep + 2 && !raw.substring(sep + 2, close).contains('\n')) {
          flushPlain(i);
          out.add(TextSpan(text: '[', style: markerStyle));
          _appendEditingSpans(
            out,
            raw.substring(i + 1, sep),
            style.copyWith(
              color: scheme.primary,
              decoration: TextDecoration.underline,
              decorationColor: scheme.primary.withValues(alpha: 0.55),
            ),
            markerStyle,
            scheme,
            query,
            isActiveFind,
            depth: depth + 1,
          );
          out.add(TextSpan(text: raw.substring(sep, close + 1), style: markerStyle));
          i = close + 1;
          plainStart = i;
          continue;
        }
      }
    }

    // 11. Emoji shortcode `:name:`
    if (ch == 0x3A /* : */) {
      final em = _kEmojiHintRe.matchAsPrefix(raw, i);
      if (em != null) {
        flushPlain(i);
        _emitPlainOrFind(
          out,
          em.group(0)!,
          style.copyWith(color: scheme.tertiary),
          query,
          scheme,
          isActiveFind,
        );
        i = em.end;
        plainStart = i;
        continue;
      }
    }

    // 12. Autolink `https://...` / `www....`
    if (ch == 0x68 /* h */ || ch == 0x77 /* w */) {
      final am = _kAutolinkHintRe.matchAsPrefix(raw, i);
      if (am != null && (i == 0 || raw.codeUnitAt(i - 1) <= 0x20)) {
        flushPlain(i);
        _emitPlainOrFind(
          out,
          am.group(0)!,
          style.copyWith(
            color: scheme.primary,
            decoration: TextDecoration.underline,
            decorationColor: scheme.primary.withValues(alpha: 0.45),
          ),
          query,
          scheme,
          isActiveFind,
        );
        i = am.end;
        plainStart = i;
        continue;
      }
    }

    i++;
  }
  flushPlain(raw.length);
}

bool _isAsciiWord(int cu) =>
    (cu >= 0x41 && cu <= 0x5A) ||
    (cu >= 0x61 && cu <= 0x7A) ||
    (cu >= 0x30 && cu <= 0x39) ||
    cu == 0x5F;

int _findSymmetricCloser(String s, int from, String delim) {
  var pos = from;
  while (pos <= s.length - delim.length) {
    final idx = s.indexOf(delim, pos);
    if (idx == -1) return -1;
    var bs = idx - 1;
    while (bs >= 0 && s.codeUnitAt(bs) == 0x5C) {
      bs--;
    }
    if ((idx - bs) % 2 == 1) {
      // Skip newline crossings.
      if (s.substring(from, idx).contains('\n')) return -1;
      return idx;
    }
    pos = idx + 1;
  }
  return -1;
}

void _emitPlainOrFind(
  List<InlineSpan> out,
  String text,
  TextStyle style,
  String query,
  ColorScheme scheme,
  bool isActive, {
  GestureRecognizer? recognizer,
}) {
  if (text.isEmpty) return;
  if (query.isEmpty) {
    out.add(TextSpan(text: text, style: style, recognizer: recognizer));
    return;
  }
  final pattern = RegExp(RegExp.escape(query), caseSensitive: false);
  final dark = scheme.brightness == Brightness.dark;
  var idx = 0;
  for (final match in pattern.allMatches(text)) {
    if (match.start == match.end) continue;
    if (match.start > idx) {
      out.add(
        TextSpan(
          text: text.substring(idx, match.start),
          style: style,
          recognizer: recognizer,
        ),
      );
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
    out.add(
      TextSpan(
        text: text.substring(idx),
        style: style,
        recognizer: recognizer,
      ),
    );
  }
}

/// True WYSIWYG inline display used when a block is unfocused or in Read Mode.
/// Powered by [OutlineMarkdownEngine.parseInline] (Outline mode), rendering
/// arbitrary nested bold/italic/strike/highlight/underline, clickable links &
/// `[[wikilinks]]`, `@mentions`, `:emoji:`, `<br>` table line breaks, inline
/// code chips, and true baseline-aligned 2D [MathBoxWidget] inline formulas.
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
    this.textAlign = TextAlign.start,
    this.allowTableBr = false,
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
  final TextAlign textAlign;
  final bool allowTableBr;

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
        textAlign: widget.textAlign,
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
      widget.allowTableBr,
    );
    if (_cachedSpans != null && _cachedKey == key) {
      return Text.rich(
        TextSpan(style: base, children: _cachedSpans),
        textAlign: widget.textAlign,
        maxLines: widget.maxLines,
        overflow: widget.overflow,
      );
    }
    _resetRecognizers();
    final ast = OutlineMarkdownEngine.parseInline(
      raw,
      mode: OutlineMarkdownMode.outline,
      encodeHtml: false,
      allowTableBr: widget.allowTableBr,
    );
    final spans = <InlineSpan>[];
    _renderNodes(ast, spans, base, scheme, q);
    _cachedKey = key;
    _cachedSpans = spans;
    return Text.rich(
      TextSpan(style: base, children: spans),
      textAlign: widget.textAlign,
      maxLines: widget.maxLines,
      overflow: widget.overflow,
    );
  }

  void _renderNodes(
    List<md.Node> nodes,
    List<InlineSpan> out,
    TextStyle style,
    ColorScheme scheme,
    String query, {
    GestureRecognizer? recognizer,
  }) {
    final dark = scheme.brightness == Brightness.dark;
    for (final node in nodes) {
      if (node is md.Text) {
        _emitPlainOrFind(
          out,
          node.text,
          style,
          query,
          scheme,
          widget.isActiveFindBlock,
          recognizer: recognizer,
        );
        continue;
      }
      if (node is! md.Element) continue;
      final children = node.children ?? const <md.Node>[];
      switch (node.tag) {
        case 'strong':
          _renderNodes(
            children,
            out,
            style.copyWith(fontWeight: FontWeight.w700),
            scheme,
            query,
            recognizer: recognizer,
          );
        case 'em':
          _renderNodes(
            children,
            out,
            style.copyWith(fontStyle: FontStyle.italic),
            scheme,
            query,
            recognizer: recognizer,
          );
        case 'del':
          _renderNodes(
            children,
            out,
            style.copyWith(
              decoration: TextDecoration.lineThrough,
              color: (style.color ?? scheme.onSurface).withValues(alpha: 0.58),
            ),
            scheme,
            query,
            recognizer: recognizer,
          );
        case 'u':
          _renderNodes(
            children,
            out,
            style.copyWith(decoration: TextDecoration.underline),
            scheme,
            query,
            recognizer: recognizer,
          );
        case 'mark':
          _renderNodes(
            children,
            out,
            style.copyWith(
              backgroundColor:
                  dark ? const Color(0xFF854D0E) : const Color(0xFFFDE68A),
              color: dark ? const Color(0xFFFEF9C3) : const Color(0xFF1F2937),
            ),
            scheme,
            query,
            recognizer: recognizer,
          );
        case 'code':
          _emitPlainOrFind(
            out,
            node.textContent,
            style.copyWith(
              fontFamily: 'monospace',
              fontSize: (style.fontSize ?? 15.5) * 0.88,
              backgroundColor: scheme.surfaceContainerHighest.withValues(alpha: 0.82),
            ),
            query,
            scheme,
            widget.isActiveFindBlock,
            recognizer: recognizer,
          );
        case 'math':
          final expr = node.textContent.trim();
          final isDisplay = node.attributes['data-display'] == 'true';
          if (expr.isNotEmpty) {
            final fontSize = (style.fontSize ?? 15.5) * (isDisplay ? 1.08 : 0.98);
            out.add(
              WidgetSpan(
                alignment: PlaceholderAlignment.baseline,
                baseline: TextBaseline.alphabetic,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 1.5),
                  child: MathBoxWidget(
                    latex: expr,
                    fontSize: fontSize,
                    color: style.color ?? scheme.onSurface,
                    displayMode: isDisplay,
                  ),
                ),
              ),
            );
          }
        case 'wikilink':
          final target = node.attributes['data-target'] ?? node.textContent;
          TapGestureRecognizer? rec;
          if (widget.onWikiLinkTap != null) {
            rec = TapGestureRecognizer()
              ..onTap = () => widget.onWikiLinkTap!(target);
            _recognizers.add(rec);
          }
          _emitPlainOrFind(
            out,
            node.textContent,
            style.copyWith(
              color: scheme.primary,
              fontWeight: FontWeight.w500,
              decoration: TextDecoration.underline,
              decorationColor: scheme.primary.withValues(alpha: 0.45),
            ),
            query,
            scheme,
            widget.isActiveFindBlock,
            recognizer: rec,
          );
        case 'mention':
          final href = node.attributes['href'] ?? '';
          TapGestureRecognizer? rec;
          if (widget.onLinkTap != null && href.isNotEmpty) {
            rec = TapGestureRecognizer()..onTap = () => widget.onLinkTap!(href);
            _recognizers.add(rec);
          }
          _emitPlainOrFind(
            out,
            '@${node.textContent}',
            style.copyWith(
              color: scheme.primary,
              fontWeight: FontWeight.w500,
              backgroundColor: scheme.primaryContainer.withValues(alpha: 0.38),
            ),
            query,
            scheme,
            widget.isActiveFindBlock,
            recognizer: rec,
          );
        case 'a':
          final href = node.attributes['href'] ?? '';
          TapGestureRecognizer? rec;
          if (widget.onLinkTap != null && href.isNotEmpty) {
            rec = TapGestureRecognizer()..onTap = () => widget.onLinkTap!(href);
            _recognizers.add(rec);
          }
          _renderNodes(
            children,
            out,
            style.copyWith(
              color: scheme.primary,
              decoration: TextDecoration.underline,
              decorationColor: scheme.primary.withValues(alpha: 0.55),
            ),
            scheme,
            query,
            recognizer: rec,
          );
        case 'br':
          out.add(const TextSpan(text: '\n'));
        case 'img':
          final alt = node.attributes['alt'] ?? '';
          if (alt.isNotEmpty) {
            _emitPlainOrFind(
              out,
              '[$alt]',
              style.copyWith(color: scheme.onSurfaceVariant),
              query,
              scheme,
              widget.isActiveFindBlock,
            );
          }
        case 'sup':
          _renderNodes(
            children,
            out,
            style.copyWith(
              fontSize: (style.fontSize ?? 15.5) * 0.72,
              color: scheme.primary,
            ),
            scheme,
            query,
            recognizer: recognizer,
          );
        default:
          if (children.isNotEmpty) {
            _renderNodes(
              children,
              out,
              style,
              scheme,
              query,
              recognizer: recognizer,
            );
          } else {
            _emitPlainOrFind(
              out,
              node.textContent,
              style,
              query,
              scheme,
              widget.isActiveFindBlock,
              recognizer: recognizer,
            );
          }
      }
    }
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
