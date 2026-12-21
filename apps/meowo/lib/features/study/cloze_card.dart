import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../ui/motion.dart';
import '../../ui/tokens.dart';
import '../editor/math_box_painter.dart';
import '../editor/math_text.dart';
import '../editor/wiki_link_parser.dart';

/// A single segment inside a parsed Cloze flashcard.
sealed class ClozeSegment {
  const ClozeSegment();
}

/// Literal text outside `{{cN::...}}` blanks.
class ClozeTextSegment extends ClozeSegment {
  const ClozeTextSegment(this.text);

  final String text;
}

/// An Anki-compatible `{{cN::answer}}` or `{{cN::answer::hint}}` cloze blank.
class ClozeBlankSegment extends ClozeSegment {
  const ClozeBlankSegment({
    required this.clozeIndex,
    required this.blankOrdinal,
    required this.answer,
    this.hint,
  });

  /// 1-based Anki cloze group (`c1` -> 1, `c2` -> 2, ...).
  final int clozeIndex;

  /// 0-based sequential ordinal of this blank within the document.
  final int blankOrdinal;

  /// Hidden answer text (may contain inline `$...$` LaTeX or Markdown).
  final String answer;

  /// Optional hint displayed inside the unrevealed pill (`[hint]`).
  final String? hint;
}

/// Parsed representation of a Cloze flashcard front face.
class ParsedClozeDocument {
  const ParsedClozeDocument({
    required this.segments,
    required this.activeIndex,
    required this.distinctIndices,
    required this.bodyWithoutMarker,
  });

  final List<ClozeSegment> segments;
  final int activeIndex;
  final List<int> distinctIndices;
  final String bodyWithoutMarker;

  bool get hasCloze => distinctIndices.isNotEmpty;

  /// All active blanks matching [activeIndex].
  List<ClozeBlankSegment> get activeBlanks => [
    for (final s in segments)
      if (s is ClozeBlankSegment && s.clozeIndex == activeIndex) s,
  ];
}

final RegExp _activeMarkerRe = RegExp(r'^\s*<!--\s*c:([1-9]\d?)\s*-->\r?\n?');

/// Strips any leading `<!--c:N-->` active-cloze directive and returns its
/// 1-based index (if present) alongside the remaining body.
({int? markerIndex, String body}) stripClozeMarker(String markdown) {
  final match = _activeMarkerRe.firstMatch(markdown);
  if (match == null) return (markerIndex: null, body: markdown);
  final parsed = int.tryParse(match.group(1)!);
  return (markerIndex: parsed, body: markdown.substring(match.end));
}

/// Computes code-protected byte/character ranges (CommonMark fenced code blocks
/// and outer inline backtick spans) so literal `{{c1::...}}` inside code is
/// never falsely parsed as a Cloze blank.
List<({int start, int end})> _findCodeProtectedRanges(String text) {
  final ranges = <({int start, int end})>[];
  var i = 0;
  var atLineStart = true;
  while (i < text.length) {
    if (atLineStart) {
      var ws = i;
      while (ws < text.length && text[ws] == ' ' && ws - i < 3) {
        ws++;
      }
      if (ws + 2 < text.length &&
          (text[ws] == '`' || text[ws] == '~') &&
          text[ws + 1] == text[ws] &&
          text[ws + 2] == text[ws]) {
        final fenceCh = text[ws];
        var run = 0;
        while (ws + run < text.length && text[ws + run] == fenceCh) {
          run++;
        }
        final nl = text.indexOf('\n', ws + run);
        if (nl < 0) {
          ranges.add((start: i, end: text.length));
          break;
        }
        var scan = nl + 1;
        var closeEnd = text.length;
        while (scan < text.length) {
          final nextNl = text.indexOf('\n', scan);
          final lineEnd = nextNl < 0 ? text.length : nextNl;
          var line = text.substring(scan, lineEnd);
          if (line.endsWith('\r')) line = line.substring(0, line.length - 1);
          final trimmed = line.trimLeft();
          if (trimmed.startsWith(fenceCh * run)) {
            var cRun = 0;
            while (cRun < trimmed.length && trimmed[cRun] == fenceCh) {
              cRun++;
            }
            if (cRun >= run && trimmed.substring(cRun).trim().isEmpty) {
              closeEnd = nextNl < 0 ? text.length : nextNl + 1;
              break;
            }
          }
          if (nextNl < 0) break;
          scan = nextNl + 1;
        }
        ranges.add((start: i, end: closeEnd));
        i = closeEnd;
        atLineStart = true;
        continue;
      }
    }
    final ch = text[i];
    if (ch == r'\' && i + 1 < text.length) {
      i += 2;
      atLineStart = false;
      continue;
    }
    if (ch == '`') {
      var ticks = 0;
      while (i + ticks < text.length && text[i + ticks] == '`') {
        ticks++;
      }
      final closeMarker = '`' * ticks;
      final closeIdx = text.indexOf(closeMarker, i + ticks);
      if (closeIdx >= 0) {
        final end = closeIdx + ticks;
        ranges.add((start: i, end: end));
        i = end;
        atLineStart = false;
        continue;
      }
      i += ticks;
      atLineStart = false;
      continue;
    }
    atLineStart = ch == '\n';
    i++;
  }
  return ranges;
}

int _skipProtectedRange(int pos, List<({int start, int end})> ranges) {
  for (final r in ranges) {
    if (pos >= r.start && pos < r.end) return r.end;
    if (r.start > pos) break;
  }
  return -1;
}

bool _hasMatchingUnescapedDollar(String s, int from) {
  var inTick = false;
  for (var i = from; i < s.length; i++) {
    final ch = s[i];
    if (ch == r'\' && i + 1 < s.length) {
      i++;
      continue;
    }
    if (ch == '`') {
      inTick = !inTick;
      continue;
    }
    if (!inTick && ch == r'$') {
      if (i + 1 < s.length && s[i + 1] == r'$') {
        i++;
        continue;
      }
      return true;
    }
  }
  return false;
}

/// Parses Anki-compatible `{{c1::answer}}` and `{{c1::answer::hint}}` syntax
/// using a brace-balanced, code-block-aware scanner so nested LaTeX braces,
/// inline backtick spans, display math `$$...$$`, and currency `$5` parse
/// cleanly without regex breakage.
ParsedClozeDocument parseClozeMarkdown(String markdown) {
  final stripped = stripClozeMarker(markdown);
  final body = stripped.body;
  if (!body.contains('{{c')) {
    return ParsedClozeDocument(
      segments: [if (body.isNotEmpty) ClozeTextSegment(body)],
      activeIndex: stripped.markerIndex ?? 1,
      distinctIndices: const [],
      bodyWithoutMarker: body,
    );
  }

  final protected = _findCodeProtectedRanges(body);
  final segments = <ClozeSegment>[];
  final indices = <int>{};
  var cursor = 0;
  var textStart = 0;
  var blankOrdinal = 0;

  while (cursor < body.length) {
    final open = body.indexOf('{{c', cursor);
    if (open < 0) break;

    final skipEnd = _skipProtectedRange(open, protected);
    if (skipEnd >= 0) {
      cursor = skipEnd;
      continue;
    }

    var i = open + 3;
    var digits = 0;
    var idxVal = 0;
    while (i < body.length && digits < 2) {
      final code = body.codeUnitAt(i);
      if (code >= 48 && code <= 57) {
        idxVal = idxVal * 10 + (code - 48);
        digits++;
        i++;
      } else {
        break;
      }
    }
    if (digits == 0 ||
        idxVal <= 0 ||
        i + 1 >= body.length ||
        body[i] != ':' ||
        body[i + 1] != ':') {
      cursor = open + 2;
      continue;
    }

    // Scan forward for matching closing `}}`, respecting nested `{...}` AND
    // inline backtick code spans (e.g. `` {{c1::`{`}} ``).
    final contentStart = i + 2;
    var j = contentStart;
    var braceDepth = 0;
    var closePos = -1;
    while (j < body.length) {
      final ch = body[j];
      if (ch == r'\' && j + 1 < body.length) {
        j += 2;
        continue;
      }
      if (ch == '`') {
        var ticks = 0;
        while (j + ticks < body.length && body[j + ticks] == '`') {
          ticks++;
        }
        final closeTick = body.indexOf('`' * ticks, j + ticks);
        if (closeTick >= 0) {
          j = closeTick + ticks;
          continue;
        }
        j += ticks;
        continue;
      }
      if (ch == '{') {
        braceDepth++;
        j++;
        continue;
      }
      if (ch == '}') {
        if (braceDepth > 0) {
          braceDepth--;
          j++;
          continue;
        }
        if (j + 1 < body.length && body[j + 1] == '}') {
          closePos = j;
          break;
        }
      }
      j++;
    }

    if (closePos < 0) {
      cursor = open + 2;
      continue;
    }

    final inner = body.substring(contentStart, closePos);
    // Split optional `::hint` at top-level (outside `{...}`, `$$...$$`,
    // paired `$...$`, and backtick code spans) using the LAST unescaped `::`.
    var splitPos = -1;
    var scanDepth = 0;
    var inInlineMath = false;
    var inDisplayMath = false;
    for (var k = 0; k < inner.length; k++) {
      final ch = inner[k];
      if (ch == r'\' && k + 1 < inner.length) {
        k++;
        continue;
      }
      if (ch == '`') {
        var ticks = 0;
        while (k + ticks < inner.length && inner[k + ticks] == '`') {
          ticks++;
        }
        final closeTick = inner.indexOf('`' * ticks, k + ticks);
        if (closeTick >= 0) {
          k = closeTick + ticks - 1;
          continue;
        }
        k += ticks - 1;
        continue;
      }
      if (ch == r'$') {
        if (k + 1 < inner.length && inner[k + 1] == r'$') {
          if (inDisplayMath) {
            inDisplayMath = false;
            k++;
            continue;
          } else if (!inInlineMath && inner.indexOf(r'$$', k + 2) >= 0) {
            inDisplayMath = true;
            k++;
            continue;
          }
        } else if (!inDisplayMath) {
          if (inInlineMath) {
            inInlineMath = false;
            continue;
          } else if (_hasMatchingUnescapedDollar(inner, k + 1)) {
            inInlineMath = true;
            continue;
          }
        }
      }
      if (inDisplayMath || inInlineMath) continue;
      if (ch == '{') {
        scanDepth++;
      } else if (ch == '}' && scanDepth > 0) {
        scanDepth--;
      } else if (scanDepth == 0 &&
          ch == ':' &&
          k + 1 < inner.length &&
          inner[k + 1] == ':') {
        splitPos = k;
        k++;
      }
    }

    String unescapeColons(String s) => s.replaceAll(r'\::', '::').trim();

    final String answer;
    final String? hint;
    if (splitPos >= 0) {
      answer = unescapeColons(inner.substring(0, splitPos));
      final rawHint = unescapeColons(inner.substring(splitPos + 2));
      hint = rawHint.isEmpty ? null : rawHint;
    } else {
      answer = unescapeColons(inner);
      hint = null;
    }

    if (answer.isEmpty) {
      cursor = closePos + 2;
      continue;
    }

    if (open > textStart) {
      segments.add(ClozeTextSegment(body.substring(textStart, open)));
    }
    segments.add(
      ClozeBlankSegment(
        clozeIndex: idxVal,
        blankOrdinal: blankOrdinal++,
        answer: answer,
        hint: hint,
      ),
    );
    indices.add(idxVal);
    cursor = closePos + 2;
    textStart = cursor;
  }

  if (textStart < body.length) {
    segments.add(ClozeTextSegment(body.substring(textStart)));
  }

  final sortedIndices = indices.toList()..sort();
  final activeIndex =
      (stripped.markerIndex != null && indices.contains(stripped.markerIndex))
      ? stripped.markerIndex!
      : (sortedIndices.isNotEmpty ? sortedIndices.first : 1);

  return ParsedClozeDocument(
    segments: List.unmodifiable(segments),
    activeIndex: activeIndex,
    distinctIndices: List.unmodifiable(sortedIndices),
    bodyWithoutMarker: body,
  );
}

/// Sanitizes an answer string before wrapping inside `{{cN::...}}` so `}}`,
/// unescaped `::` (outside backticks), and trailing backslashes never corrupt
/// the cloze delimiter.
String _escapeClozePayload(String raw) {
  final out = StringBuffer();
  var i = 0;
  while (i < raw.length) {
    final ch = raw[i];
    if (ch == '`') {
      var ticks = 0;
      while (i + ticks < raw.length && raw[i + ticks] == '`') {
        ticks++;
      }
      final closeTick = raw.indexOf('`' * ticks, i + ticks);
      if (closeTick >= 0) {
        final end = closeTick + ticks;
        out.write(raw.substring(i, end).replaceAll('}}', '} }'));
        i = end;
        continue;
      }
      out.write(raw.substring(i, i + ticks));
      i += ticks;
      continue;
    }
    if (ch == '}' && i + 1 < raw.length && raw[i + 1] == '}') {
      out.write('} }');
      i += 2;
      continue;
    }
    if (ch == ':' && i + 1 < raw.length && raw[i + 1] == ':') {
      final alreadyEscaped = i > 0 && raw[i - 1] == r'\';
      out.write(alreadyEscaped ? '::' : r'\::');
      i += 2;
      continue;
    }
    out.write(ch);
    i++;
  }
  var res = out.toString();
  if (res.endsWith(r'\')) {
    res = '$res ';
  }
  return res;
}

/// Wraps the current selection in [value] with the next available `{{cN::...}}`
/// cloze deletion tag (auto-incrementing `c1`, `c2`, ...).
TextEditingValue wrapSelectionWithCloze(
  TextEditingValue value, {
  String? hint,
}) {
  final parsed = parseClozeMarkdown(value.text);
  final nextIdx = parsed.distinctIndices.isEmpty
      ? 1
      : math.min(99, parsed.distinctIndices.last + 1);
  final suffix = (hint != null && hint.trim().isNotEmpty)
      ? '::${_escapeClozePayload(hint.trim())}}}'
      : '}}';
  final prefix = '{{c$nextIdx::';

  final text = value.text;
  final sel = value.selection;
  final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
  final end = sel.isValid ? sel.end.clamp(start, text.length) : text.length;
  final selected = text.substring(start, end);
  final safeSelected = selected.isEmpty ? '' : _escapeClozePayload(selected);
  final inserted = '$prefix$safeSelected$suffix';
  final nextText =
      '${text.substring(0, start)}$inserted${text.substring(end)}';
  final nextOffset = selected.isEmpty
      ? start + prefix.length
      : start + inserted.length;
  return TextEditingValue(
    text: nextText,
    selection: TextSelection.collapsed(offset: nextOffset),
  );
}

/// Builds a deterministic plain-text answer summary for the active cloze index.
String clozeAnswerSummaryForIndex(ParsedClozeDocument parsed, int index) {
  final answers = <String>[
    for (final s in parsed.segments)
      if (s is ClozeBlankSegment && s.clozeIndex == index) s.answer,
  ];
  return answers.join(' · ');
}

/// Expands a front/back draft containing 1 or more Cloze indices (`c1..cK`)
/// into `K` individual flashcard payloads ready for SQLite storage.
List<({String front, String back})> expandMultiClozeCards(
  String frontMarkdown,
  String backMarkdown,
) {
  final parsed = parseClozeMarkdown(frontMarkdown);
  if (!parsed.hasCloze) {
    return [(front: frontMarkdown.trim(), back: backMarkdown.trim())];
  }
  final cleanBody = parsed.bodyWithoutMarker.trim();
  final extraBack = backMarkdown.trim();
  if (parsed.distinctIndices.length == 1) {
    final idx = parsed.distinctIndices.first;
    final back = extraBack.isNotEmpty
        ? extraBack
        : clozeAnswerSummaryForIndex(parsed, idx);
    return [(front: cleanBody, back: back)];
  }
  return [
    for (final idx in parsed.distinctIndices)
      (
        front: '<!--c:$idx-->\n$cleanBody',
        back: extraBack.isNotEmpty
            ? extraBack
            : clozeAnswerSummaryForIndex(parsed, idx),
      ),
  ];
}

/// Clean human-readable single-line preview for Cloze cards in the Flashcard
/// Browser, Backlinks Inspector, and Harvest dialog.
({String title, String subtitle}) summarizeClozeCard(
  ParsedClozeDocument parsed,
  String backMarkdown,
) {
  final buf = StringBuffer();
  for (final seg in parsed.segments) {
    switch (seg) {
      case ClozeTextSegment(:final text):
        buf.write(text);
      case ClozeBlankSegment(:final clozeIndex, :final answer, :final hint):
        if (clozeIndex == parsed.activeIndex) {
          buf.write(hint != null ? '[$hint]' : '[…]');
        } else {
          buf.write(answer);
        }
    }
  }
  final title = buf.toString().replaceAll(RegExp(r'\s+'), ' ').trim();
  final answerSummary = clozeAnswerSummaryForIndex(parsed, parsed.activeIndex);
  final backClean = backMarkdown.replaceAll(RegExp(r'\s+'), ' ').trim();
  final subtitle = backClean.isNotEmpty ? backClean : answerSummary;
  return (title: title, subtitle: subtitle);
}

/// Formats a harvested text span into a safe `{{c1::covered}}` Cloze tag.
String formatClozeDeletion(String covered, {int index = 1}) {
  final safe = _escapeClozePayload(covered.trim());
  return '{{c$index::$safe}}';
}

/// Builds inline rich [InlineSpan]s supporting `$$...$$` 2D TeX boxes,
/// `$...$` inline LaTeX, `[[Wiki-Links]]`, `` `code` ``, `**bold**`,
/// `*italic*`, and `~~strike~~` with tight intrinsic width (safe inside
/// inline pills and `Text.rich`).
List<InlineSpan> _buildRichInlineSpans(
  BuildContext context,
  String text,
  TextStyle baseStyle, {
  ValueChanged<String>? onWikiLinkTap,
  bool inheritTextColor = false,
}) {
  if (text.isEmpty) return const [];
  final scheme = Theme.of(context).colorScheme;
  final isDark = scheme.brightness == Brightness.dark;
  final spans = <InlineSpan>[];
  final buf = StringBuffer();

  void flushText() {
    if (buf.isEmpty) return;
    spans.add(TextSpan(text: buf.toString(), style: baseStyle));
    buf.clear();
  }

  var i = 0;
  while (i < text.length) {
    final ch = text[i];

    // Escaped punctuation
    if (ch == r'\' && i + 1 < text.length) {
      buf.write(text[i + 1]);
      i += 2;
      continue;
    }

    // Inline code `...`
    if (ch == '`') {
      final close = text.indexOf('`', i + 1);
      if (close > i + 1) {
        flushText();
        final code = text.substring(i + 1, close);
        spans.add(
          TextSpan(
            text: code,
            style: baseStyle.copyWith(
              fontFamily: 'monospace',
              fontSize: (baseStyle.fontSize ?? 16) * 0.9,
              backgroundColor: inheritTextColor
                  ? baseStyle.color?.withValues(alpha: 0.14)
                  : scheme.surfaceContainerHighest,
            ),
          ),
        );
        i = close + 1;
        continue;
      }
    }

    // Display math $$...$$ -> intrinsic 2D TeX MathBoxWidget
    if (ch == r'$' && i + 1 < text.length && text[i + 1] == r'$') {
      final close = text.indexOf(r'$$', i + 2);
      if (close > i + 2) {
        flushText();
        final latex = text.substring(i + 2, close).trim();
        spans.add(
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 2),
              child: MathBoxWidget(
                latex: latex,
                fontSize: (baseStyle.fontSize ?? 16) * 0.95,
                color: baseStyle.color ?? scheme.onSurface,
              ),
            ),
          ),
        );
        i = close + 2;
        continue;
      }
    }

    // Inline math $...$ -> Unicode LaTeX or 2D MathBoxWidget for fractions/radicals
    if (ch == r'$') {
      final close = text.indexOf(r'$', i + 1);
      if (close > i + 1) {
        final latex = text.substring(i + 1, close).trim();
        if (latex.isNotEmpty && !latex.contains('\n')) {
          flushText();
          final needs2dBox =
              latex.contains(r'\frac') ||
              latex.contains(r'\sqrt') ||
              latex.contains(r'\sum') ||
              latex.contains(r'\int') ||
              latex.contains(r'\begin{');
          if (needs2dBox) {
            spans.add(
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 2),
                  child: MathBoxWidget(
                    latex: latex,
                    fontSize: (baseStyle.fontSize ?? 16) * 0.95,
                    color: baseStyle.color ?? scheme.onSurface,
                  ),
                ),
              ),
            );
          } else {
            spans.add(
              TextSpan(
                text: renderLatexToUnicode(latex),
                style: baseStyle.copyWith(fontStyle: FontStyle.italic),
              ),
            );
          }
          i = close + 1;
          continue;
        }
      }
    }

    // Wiki-Link [[Target]] or [[Target|Alias]]
    if (ch == '[' && i + 1 < text.length && text[i + 1] == '[') {
      final close = text.indexOf(']]', i + 2);
      if (close > i + 2) {
        final inner = text.substring(i + 2, close);
        if (!inner.contains('[') && !inner.contains('\n')) {
          flushText();
          final pipe = inner.indexOf('|');
          final rawTarget = (pipe >= 0 ? inner.substring(0, pipe) : inner)
              .trim();
          final label = pipe >= 0 && inner.substring(pipe + 1).trim().isNotEmpty
              ? inner.substring(pipe + 1).trim()
              : formatWikiLinkDisplayLabel(rawTarget);
          final accent = isDark
              ? const Color(0xFFE6A96C)
              : const Color(0xFF9C5518);
          final bg = isDark
              ? const Color(0xFF3E2D1D)
              : const Color(0xFFF6E7D7);
          spans.add(
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: GestureDetector(
                onTap: onWikiLinkTap == null
                    ? null
                    : () => onWikiLinkTap(rawTarget),
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 1.5,
                  ),
                  decoration: BoxDecoration(
                    color: bg,
                    borderRadius: BorderRadius.circular(MeowoRadius.xs),
                  ),
                  child: Text(
                    '→ $label',
                    style: TextStyle(
                      fontSize: (baseStyle.fontSize ?? 16) * 0.88,
                      fontWeight: FontWeight.w600,
                      color: accent,
                      height: 1.25,
                    ),
                  ),
                ),
              ),
            ),
          );
          i = close + 2;
          continue;
        }
      }
    }

    // Bold **...**
    if (ch == '*' && i + 1 < text.length && text[i + 1] == '*') {
      final close = text.indexOf('**', i + 2);
      if (close > i + 2) {
        flushText();
        spans.addAll(
          _buildRichInlineSpans(
            context,
            text.substring(i + 2, close),
            baseStyle.copyWith(fontWeight: FontWeight.w700),
            onWikiLinkTap: onWikiLinkTap,
            inheritTextColor: inheritTextColor,
          ),
        );
        i = close + 2;
        continue;
      }
    }

    // Strikethrough ~~...~~
    if (ch == '~' && i + 1 < text.length && text[i + 1] == '~') {
      final close = text.indexOf('~~', i + 2);
      if (close > i + 2) {
        flushText();
        spans.addAll(
          _buildRichInlineSpans(
            context,
            text.substring(i + 2, close),
            baseStyle.copyWith(decoration: TextDecoration.lineThrough),
            onWikiLinkTap: onWikiLinkTap,
            inheritTextColor: inheritTextColor,
          ),
        );
        i = close + 2;
        continue;
      }
    }

    // Italic *...*
    if (ch == '*') {
      final close = text.indexOf('*', i + 1);
      if (close > i + 1 && text[i + 1] != ' ') {
        flushText();
        spans.addAll(
          _buildRichInlineSpans(
            context,
            text.substring(i + 1, close),
            baseStyle.copyWith(fontStyle: FontStyle.italic),
            onWikiLinkTap: onWikiLinkTap,
            inheritTextColor: inheritTextColor,
          ),
        );
        i = close + 1;
        continue;
      }
    }

    buf.write(ch);
    i++;
  }

  flushText();
  return spans;
}

/// Interactive zero-flicker Cloze flashcard renderer.
///
/// Active blanks render as tactile rounded pills (`[…]` or `[hint]`) that can
/// be individually tapped to peek before full reveal, and smoothly morph
/// in-place into highlighted answers (with inline Markdown, 2D LaTeX boxes,
/// and clickable `[[Wiki-Links]]`!) when [revealed] turns true.
class ClozeCardView extends StatefulWidget {
  const ClozeCardView({
    super.key,
    required this.parsed,
    required this.revealed,
    this.onWikiLinkTap,
  });

  final ParsedClozeDocument parsed;
  final bool revealed;
  final ValueChanged<String>? onWikiLinkTap;

  @override
  State<ClozeCardView> createState() => _ClozeCardViewState();
}

class _ClozeCardViewState extends State<ClozeCardView> {
  final Set<int> _peekedOrdinals = <int>{};

  @override
  void didUpdateWidget(covariant ClozeCardView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.parsed.bodyWithoutMarker != widget.parsed.bodyWithoutMarker ||
        oldWidget.parsed.activeIndex != widget.parsed.activeIndex ||
        (oldWidget.revealed && !widget.revealed)) {
      _peekedOrdinals.clear();
    }
  }

  void _togglePeek(int ordinal) {
    if (widget.revealed) return;
    setState(() {
      if (!_peekedOrdinals.remove(ordinal)) {
        _peekedOrdinals.add(ordinal);
      }
    });
  }

  Widget _buildPill(
    BuildContext context,
    ClozeBlankSegment blank,
    bool isShown,
  ) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final isDark = scheme.brightness == Brightness.dark;
    final reduced = MeowoMotion.reduce(context);

    final bgColor = isShown
        ? (isDark ? const Color(0xFF1F4D37) : const Color(0xFFDFF4E8))
        : scheme.primaryContainer.withValues(alpha: isDark ? 0.55 : 0.72);
    final borderColor = isShown
        ? (isDark ? const Color(0xFF5CD690) : const Color(0xFF2E7D52))
        : scheme.primary.withValues(alpha: 0.65);
    final fgColor = isShown
        ? (isDark ? const Color(0xFFE4FAEC) : const Color(0xFF15452B))
        : scheme.onPrimaryContainer;

    final hiddenLabel = blank.hint != null ? '[ ${blank.hint} ]' : '[ … ]';
    final pillTextStyle = TextStyle(
      fontSize: 16,
      fontWeight: FontWeight.w700,
      color: fgColor,
      height: 1.3,
    );

    return Semantics(
      button: !widget.revealed,
      excludeSemantics: !isShown,
      label: isShown
          ? null
          : (blank.hint != null
                ? l10n.studyClozeBlankHint(blank.hint!)
                : l10n.studyClozeHiddenBlank),
      child: MouseRegion(
        cursor: widget.revealed ? MouseCursor.defer : SystemMouseCursors.click,
        child: GestureDetector(
          key: ValueKey('cloze-pill-${blank.blankOrdinal}'),
          onTap: widget.revealed ? null : () => _togglePeek(blank.blankOrdinal),
          child: AnimatedContainer(
            duration: reduced ? Duration.zero : MeowoMotion.enterFast,
            curve: MeowoMotion.standard,
            margin: const EdgeInsets.symmetric(horizontal: 2, vertical: 1),
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(MeowoRadius.xs),
              border: Border.all(color: borderColor, width: 1.15),
            ),
            child: isShown
                ? Text.rich(
                    TextSpan(
                      children: _buildRichInlineSpans(
                        context,
                        blank.answer,
                        pillTextStyle,
                        onWikiLinkTap: widget.onWikiLinkTap,
                        inheritTextColor: true,
                      ),
                    ),
                  )
                : Text(hiddenLabel, style: pillTextStyle),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final baseStyle =
        Theme.of(context).textTheme.bodyLarge?.copyWith(
          fontSize: 17,
          height: 1.55,
          color: scheme.onSurface,
        ) ??
        TextStyle(fontSize: 17, height: 1.55, color: scheme.onSurface);

    final spans = <InlineSpan>[];
    for (final seg in widget.parsed.segments) {
      switch (seg) {
        case ClozeTextSegment(:final text):
          spans.addAll(
            _buildRichInlineSpans(
              context,
              text,
              baseStyle,
              onWikiLinkTap: widget.onWikiLinkTap,
            ),
          );
        case ClozeBlankSegment():
          if (seg.clozeIndex == widget.parsed.activeIndex) {
            final isShown =
                widget.revealed || _peekedOrdinals.contains(seg.blankOrdinal);
            spans.add(
              WidgetSpan(
                alignment: PlaceholderAlignment.middle,
                child: _buildPill(context, seg, isShown),
              ),
            );
          } else {
            spans.addAll(
              _buildRichInlineSpans(
                context,
                seg.answer,
                baseStyle,
                onWikiLinkTap: widget.onWikiLinkTap,
              ),
            );
          }
      }
    }

    return Text.rich(
      TextSpan(children: spans),
      key: const ValueKey('cloze-card-view'),
    );
  }
}
