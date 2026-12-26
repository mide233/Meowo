import 'dart:collection';

import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../features/editor/math_box_painter.dart';
import '../features/editor/math_text.dart';
import '../features/editor/wiki_link_parser.dart';
import 'surfaces.dart';
import 'tokens.dart';

/// Unified flagship Markdown renderer shared across Memos, Memo Detail, and
/// Markdown Editor Preview:
/// - Renders `$$...$$` display math using Meowo's native 2D [MathBoxWidget]
///   (true fractions, radicals, stacked limits, matrices).
/// - Renders inline `$...$` expressions via [renderLatexToUnicode] outside
///   code spans and fenced code blocks.
/// - Renders interactive 1-tap `- [ ]` / `- [x]` checkboxes when
///   [onMarkdownChanged] is provided, persisting toggles via [toggleMarkdownTaskAt].
class MeowoRichMarkdownView extends StatelessWidget {
  const MeowoRichMarkdownView({
    super.key,
    required this.data,
    this.styleSheet,
    this.selectable = false,
    this.shrinkWrap = true,
    this.onMarkdownChanged,
    this.onWikiLinkTap,
    this.mathFontSize = 17.0,
  });

  final String data;
  final MarkdownStyleSheet? styleSheet;
  final bool selectable;
  final bool shrinkWrap;
  final ValueChanged<String>? onMarkdownChanged;
  final ValueChanged<String>? onWikiLinkTap;
  final double mathFontSize;

  void _handleLinkTap(String text, String? href, String title) {
    if (href == null || onWikiLinkTap == null) return;
    if (href.startsWith(_kWikiLinkScheme)) {
      final encoded = href.substring(_kWikiLinkScheme.length);
      try {
        final decoded = Uri.decodeComponent(encoded).trim();
        if (decoded.isNotEmpty) onWikiLinkTap!(decoded);
      } catch (_) {
        if (encoded.trim().isNotEmpty) onWikiLinkTap!(encoded.trim());
      }
    }
  }

  static final RegExp _kInteractiveTaskRe = RegExp(
    r'^[ \t]*(?:>[ \t]*)*(?:[-*+]|\d+[.)])[ \t]+\[[ xX]\][ \t]',
    multiLine: true,
  );

  /// Conservative O(L) scan that detects whether [text] may contain any
  /// Markdown/HTML/autolink construct. Pure plain text (most quick memos)
  /// bypasses `flutter_markdown` AST parsing entirely with identical styling.
  static bool _mayContainMarkdown(String text) {
    final len = text.length;
    var atLineStart = true;
    for (var i = 0; i < len; i++) {
      final c = text.codeUnitAt(i);
      if (c == 0x0A || c == 0x0D) {
        atLineStart = true;
        continue;
      }
      if (atLineStart && (c == 0x20 || c == 0x09)) {
        continue;
      }
      // Special inline/block Markdown markers: # * _ ` [ ] > ~ \ | < !
      if (c == 0x23 || // #
          c == 0x2A || // *
          c == 0x5F || // _
          c == 0x60 || // `
          c == 0x5B || // [
          c == 0x5D || // ]
          c == 0x3E || // >
          c == 0x7E || // ~
          c == 0x5C || // \
          c == 0x7C || // |
          c == 0x3C || // <
          c == 0x21) { // !
        return true;
      }
      if (atLineStart) {
        // Unordered list `- ` / `+ `, thematic break `---`, or ordered `1. `
        if ((c == 0x2D || c == 0x2B || c == 0x3D) &&
            i + 1 < len &&
            (text.codeUnitAt(i + 1) == 0x20 ||
                text.codeUnitAt(i + 1) == 0x09 ||
                text.codeUnitAt(i + 1) == c)) {
          return true;
        }
        if (c >= 0x30 && c <= 0x39) {
          var j = i + 1;
          while (j < len &&
              text.codeUnitAt(j) >= 0x30 &&
              text.codeUnitAt(j) <= 0x39) {
            j++;
          }
          if (j < len &&
              (text.codeUnitAt(j) == 0x2E || text.codeUnitAt(j) == 0x29)) {
            return true;
          }
        }
        atLineStart = false;
      }
      // Autolink URLs (`http://`, `https://`, `www.`)
      if ((c == 0x68 || c == 0x48) && i + 7 < len) {
        final sub = text.substring(i, i + 7).toLowerCase();
        if (sub == 'http://' || sub == 'https:/') return true;
      } else if ((c == 0x77 || c == 0x57) && i + 4 < len) {
        if (text.substring(i, i + 4).toLowerCase() == 'www.') return true;
      }
    }
    return false;
  }
  static const int _kSegmentCacheCapacity = 128;
  static final LinkedHashMap<
    ({String data, bool extractTasks, bool wikiLinks}),
    List<_RichSegment>
  > _segmentCache = LinkedHashMap();

  static List<_RichSegment> _cachedSegments(
    String data, {
    required bool extractTasks,
    required bool wikiLinks,
  }) {
    final key = (data: data, extractTasks: extractTasks, wikiLinks: wikiLinks);
    final hit = _segmentCache.remove(key);
    if (hit != null) {
      _segmentCache[key] = hit;
      return hit;
    }
    final rawSegments = _splitRichSegments(
      data,
      extractTasks: extractTasks,
    );
    final prepared = List<_RichSegment>.unmodifiable([
      for (final seg in rawSegments)
        switch (seg) {
          _MathBlockSegment() => seg,
          _TaskLineSegment(
            :final taskIndex,
            :final lineIndex,
            :final checked,
            :final label,
          ) =>
            () {
              final displayLabel = _replaceInlineMathOutsideCode(label);
              final wikiLabel = (wikiLinks && displayLabel.contains('[['))
                  ? replaceWikiLinksForDisplay(displayLabel)
                  : null;
              return _TaskLineSegment(
                taskIndex: taskIndex,
                lineIndex: lineIndex,
                checked: checked,
                label: label,
                displayLabel: displayLabel,
                wikiLabel: wikiLabel,
              );
            }(),
          _MarkdownSegment(:final markdown) => () {
            var rendered = markdown;
            if (wikiLinks && rendered.contains('[[')) {
              rendered = replaceWikiLinksForDisplay(rendered);
            }
            rendered = _replaceInlineMathOutsideCode(rendered);
            return _MarkdownSegment(rendered);
          }(),
        },
    ]);
    _segmentCache[key] = prepared;
    if (_segmentCache.length > _kSegmentCacheCapacity) {
      _segmentCache.remove(_segmentCache.keys.first);
    }
    return prepared;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final effectiveSheet = styleSheet ?? MarkdownStyleSheet.fromTheme(theme);

    final hasMath = data.contains(r'$');
    final hasWikiLinks = onWikiLinkTap != null && data.contains('[[');
    final hasInteractiveTasks =
        onMarkdownChanged != null && _kInteractiveTaskRe.hasMatch(data);

    // Zero-overhead fast path for plain text without any Markdown syntax,
    // math, wiki-links, or interactive tasks (skips flutter_markdown AST).
    if (!hasMath && !hasWikiLinks && !hasInteractiveTasks) {
      if (!_mayContainMarkdown(data)) {
        final trimmed = data.trim();
        if (trimmed.isEmpty) return const SizedBox.shrink();
        final pStyle = effectiveSheet.p ?? theme.textTheme.bodyMedium;
        return selectable
            ? SelectableText(trimmed, style: pStyle)
            : Text(trimmed, style: pStyle);
      }
      return MarkdownBody(
        data: data,
        shrinkWrap: shrinkWrap,
        selectable: selectable,
        softLineBreak: true,
        styleSheet: effectiveSheet,
      );
    }

    final segments = _cachedSegments(
      data,
      extractTasks: hasInteractiveTasks,
      wikiLinks: onWikiLinkTap != null,
    );
    if (segments.isEmpty) {
      return const SizedBox.shrink();
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < segments.length; i++) ...[
          if (i > 0) const SizedBox(height: 6),
          _buildSegment(context, segments[i], scheme, effectiveSheet),
        ],
      ],
    );
  }

  Widget _buildSegment(
    BuildContext context,
    _RichSegment segment,
    ColorScheme scheme,
    MarkdownStyleSheet sheet,
  ) {
    switch (segment) {
      case _MathBlockSegment(:final latex):
        return Container(
          key: const ValueKey('rich-md-math-block'),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: scheme.brightness == Brightness.dark
                ? MeowoSurface.floatingTileColor(scheme)
                : MeowoSurface.blockColor(scheme),
            borderRadius: BorderRadius.circular(MeowoRadius.sm),
            border: Border.all(
              color: MeowoSurface.dividerColor(scheme),
              width: 0.75,
            ),
          ),
          alignment: Alignment.center,
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: MathBoxWidget(
              latex: latex,
              fontSize: mathFontSize,
              color: scheme.onSurface,
            ),
          ),
        );
      case _TaskLineSegment(
          :final taskIndex,
          :final lineIndex,
          :final checked,
          :final label,
          :final displayLabel,
          :final wikiLabel,
        ):
        final effectiveDisplayLabel =
            displayLabel ?? _replaceInlineMathOutsideCode(label);
        final textStyle = (sheet.p ?? MeowoType.bodyStyle(scheme.onSurface))
            .copyWith(
              color: checked
                  ? scheme.onSurfaceVariant.withValues(alpha: 0.72)
                  : (sheet.p?.color ?? scheme.onSurface),
              decoration: checked ? TextDecoration.lineThrough : null,
            );
        final onTap = onMarkdownChanged == null
            ? null
            : () {
                final next = _toggleTaskAtExactLine(data, lineIndex);
                if (next != data) onMarkdownChanged!(next);
              };
        return Semantics(
          button: onTap != null,
          checked: checked,
          label: effectiveDisplayLabel,
          onTap: onTap,
          excludeSemantics: true,
          child: InkWell(
            key: ValueKey('rich-md-task-$taskIndex'),
            borderRadius: BorderRadius.circular(MeowoRadius.xs),
            onTap: onTap,
            child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 3, horizontal: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 1, right: 8),
                  child: Icon(
                    checked
                        ? Icons.check_box_rounded
                        : Icons.check_box_outline_blank_rounded,
                    size: 19,
                    color: checked ? scheme.primary : scheme.onSurfaceVariant,
                  ),
                ),
                Expanded(
                  child: (onWikiLinkTap != null && wikiLabel != null)
                      ? MarkdownBody(
                          data: wikiLabel,
                          shrinkWrap: true,
                          selectable: false,
                          softLineBreak: true,
                          styleSheet: sheet.copyWith(p: textStyle),
                          onTapLink: _handleLinkTap,
                        )
                      : Text(effectiveDisplayLabel, style: textStyle),
                ),
              ],
            ),
          ),
        ),
        );
      case _MarkdownSegment(:final markdown):
        return MarkdownBody(
          data: markdown,
          shrinkWrap: shrinkWrap,
          selectable: selectable,
          softLineBreak: true,
          styleSheet: sheet,
          onTapLink: onWikiLinkTap != null ? _handleLinkTap : null,
        );
    }
  }
}

const String _kWikiLinkScheme = 'meowo-wiki://';

/// Applies [transform] to each line outside fenced code blocks when the line
/// contains [needle], leaving fenced code unchanged.
String _transformLinesOutsideFences(
  String input,
  String needle,
  String Function(String line) transform,
) {
  if (!input.contains(needle)) return input;
  final lines = input.split('\n');
  String? activeFenceChar;
  int activeFenceLen = 0;
  final out = <String>[];
  for (final line in lines) {
    if (activeFenceChar == null) {
      final fm = _kRichFenceOpenRe.firstMatch(line);
      if (fm != null) {
        final token = fm.group(1)!;
        final rest = line.substring(fm.end);
        if (token[0] != '`' || !rest.contains('`')) {
          activeFenceChar = token[0];
          activeFenceLen = token.length;
          out.add(line);
          continue;
        }
      }
    } else {
      final cm = _kRichFenceCloseRe.firstMatch(line);
      if (cm != null) {
        final token = cm.group(1)!;
        if (token[0] == activeFenceChar && token.length >= activeFenceLen) {
          activeFenceChar = null;
          activeFenceLen = 0;
        }
      }
      out.add(line);
      continue;
    }
    out.add(line.contains(needle) ? transform(line) : line);
  }
  return out.join('\n');
}

/// Rewrites `[[Target]]` and `[[Target|Alias]]` outside fenced code blocks and
/// inline backticks into interactive `meowo-wiki://` Markdown links.
String replaceWikiLinksForDisplay(String input) =>
    _transformLinesOutsideFences(input, '[[', _replaceWikiLinksInLine);

String _escapeMdLinkLabel(String s) {
  final sb = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    final c = s[i];
    if (c == r'\' ||
        c == '*' ||
        c == '_' ||
        c == '~' ||
        c == '`' ||
        c == '[' ||
        c == ']' ||
        c == '<' ||
        c == '>') {
      sb.write(r'\');
    }
    sb.write(c);
  }
  return sb.toString();
}

String _replaceWikiLinksInLine(String line) {
  final sb = StringBuffer();
  var i = 0;
  var codeBacktickLen = 0;
  var inInlineMath = false;
  while (i < line.length) {
    final ch = line[i];
    // Respect backslash escapes outside code spans (e.g. \` or \[[raw]]).
    if (codeBacktickLen == 0 && ch == r'\' && i + 1 < line.length) {
      sb.write(ch);
      sb.write(line[i + 1]);
      i += 2;
      continue;
    }
    if (!inInlineMath && ch == '`') {
      var run = 0;
      while (i + run < line.length && line[i + run] == '`') {
        run++;
      }
      if (codeBacktickLen == 0) {
        // Only enter code span if a matching closing backtick run exists on this line.
        final needle = '`' * run;
        if (line.indexOf(needle, i + run) != -1) {
          codeBacktickLen = run;
        }
      } else if (codeBacktickLen == run) {
        codeBacktickLen = 0;
      }
      sb.write(line.substring(i, i + run));
      i += run;
      continue;
    }
    if (codeBacktickLen == 0 && ch == r'$') {
      if (i + 1 < line.length && line[i + 1] == r'$') {
        sb.write(r'$$');
        i += 2;
        continue;
      }
      if (!inInlineMath) {
        // Check if there is a closing unescaped $ on this line so currency "$5" doesn't swallow links.
        var j = i + 1;
        var hasClose = false;
        while (j < line.length) {
          if (line[j] == '`') break;
          if (line[j] == r'\' && j + 1 < line.length) {
            j += 2;
            continue;
          }
          if (line[j] == r'$') {
            hasClose = j > i + 1 && line[i + 1] != ' ' && line[j - 1] != ' ';
            break;
          }
          j++;
        }
        if (hasClose) inInlineMath = true;
      } else {
        inInlineMath = false;
      }
      sb.write(ch);
      i++;
      continue;
    }
    if (codeBacktickLen == 0 &&
        !inInlineMath &&
        ch == '[' &&
        i + 1 < line.length &&
        line[i + 1] == '[') {
      final close = line.indexOf(']]', i + 2);
      if (close > i + 2) {
        final nextOpen = line.indexOf('[[', i + 2);
        if (nextOpen == -1 || nextOpen > close) {
          final inner = line.substring(i + 2, close);
          if (!inner.contains('[') && !inner.contains(']') && !inner.contains('`')) {
            final bar = inner.indexOf('|');
            final target =
                (bar >= 0 ? inner.substring(0, bar) : inner).trim();
            final alias = bar >= 0 ? inner.substring(bar + 1).trim() : null;
            if (target.isNotEmpty) {
              final label = _escapeMdLinkLabel(
                formatWikiLinkDisplayLabel(target, alias: alias),
              );
              // RFC 3986 leaves '(' and ')' unencoded in Uri.encodeComponent;
              // percent-encode them so Markdown link destination parsing never breaks.
              final encoded = Uri.encodeComponent(target)
                  .replaceAll('(', '%28')
                  .replaceAll(')', '%29');
              sb.write('[→ $label]($_kWikiLinkScheme$encoded)');
              i = close + 2;
              continue;
            }
          }
        }
      }
    }
    sb.write(ch);
    i++;
  }
  return sb.toString();
}

sealed class _RichSegment {
  const _RichSegment();
}

final class _MarkdownSegment extends _RichSegment {
  const _MarkdownSegment(this.markdown);
  final String markdown;
}

final class _MathBlockSegment extends _RichSegment {
  const _MathBlockSegment(this.latex);
  final String latex;
}

final class _TaskLineSegment extends _RichSegment {
  const _TaskLineSegment({
    required this.taskIndex,
    required this.lineIndex,
    required this.checked,
    required this.label,
    this.displayLabel,
    this.wikiLabel,
  });
  final int taskIndex;
  final int lineIndex;
  final bool checked;
  final String label;
  final String? displayLabel;
  final String? wikiLabel;
}

final RegExp _kRichFenceOpenRe = RegExp(r'^[ \t]{0,3}(`{3,}|~{3,})');
final RegExp _kRichFenceCloseRe = RegExp(r'^[ \t]{0,3}(`{3,}|~{3,})[ \t]*$');
final RegExp _kRichTaskRe = RegExp(
  r'^([ \t]*(?:>[ \t]*)*(?:[-*+]|\d+[.)])[ \t]+)\[([ xX])\]([ \t]+.*)$',
);

String _toggleTaskAtExactLine(String raw, int lineIndex) {
  final lines = raw.split('\n');
  if (lineIndex < 0 || lineIndex >= lines.length) return raw;
  final line = lines[lineIndex];
  final m = _kRichTaskRe.firstMatch(line);
  if (m == null) return raw;
  final nextMark = m.group(2)!.toLowerCase() == 'x' ? ' ' : 'x';
  lines[lineIndex] = '${m.group(1)}[$nextMark]${m.group(3)}';
  return lines.join('\n');
}

List<_RichSegment> _splitRichSegments(
  String raw, {
  required bool extractTasks,
}) {
  final lines = raw.split('\n');
  final segments = <_RichSegment>[];
  final mdBuf = <String>[];
  String? activeFenceChar;
  int activeFenceLen = 0;
  var taskIndex = 0;

  void flushMd() {
    if (mdBuf.isEmpty) return;
    final joined = mdBuf.join('\n');
    mdBuf.clear();
    if (joined.trim().isNotEmpty) {
      segments.add(_MarkdownSegment(joined));
    }
  }

  var i = 0;
  while (i < lines.length) {
    final line = lines[i];
    if (activeFenceChar == null) {
      final openMatch = _kRichFenceOpenRe.firstMatch(line);
      if (openMatch != null) {
        final token = openMatch.group(1)!;
        final rest = line.substring(openMatch.end);
        // Backtick info strings may not contain backticks (CommonMark spec).
        if (token[0] != '`' || !rest.contains('`')) {
          activeFenceChar = token[0];
          activeFenceLen = token.length;
          mdBuf.add(line);
          i++;
          continue;
        }
      }
    } else {
      final closeMatch = _kRichFenceCloseRe.firstMatch(line);
      if (closeMatch != null) {
        final token = closeMatch.group(1)!;
        if (token[0] == activeFenceChar && token.length >= activeFenceLen) {
          activeFenceChar = null;
          activeFenceLen = 0;
        }
      }
      mdBuf.add(line);
      i++;
      continue;
    }

    if (activeFenceChar == null) {
      final trimmed = line.trim();
      // Single-line display math: $$expr$$
      if (trimmed.startsWith(r'$$') &&
          trimmed.endsWith(r'$$') &&
          trimmed.length > 4) {
        final expr = trimmed.substring(2, trimmed.length - 2).trim();
        if (expr.isNotEmpty && !expr.contains(r'$$')) {
          flushMd();
          segments.add(_MathBlockSegment(expr));
          i++;
          continue;
        }
      }
      // Multi-line display math: $$ ... $$
      if (trimmed == r'$$') {
        final mathLines = <String>[];
        var j = i + 1;
        var closed = false;
        while (j < lines.length) {
          if (lines[j].trim() == r'$$') {
            closed = true;
            break;
          }
          mathLines.add(lines[j]);
          j++;
        }
        if (closed && mathLines.join('\n').trim().isNotEmpty) {
          flushMd();
          segments.add(_MathBlockSegment(mathLines.join('\n').trim()));
          i = j + 1;
          continue;
        }
      }
      // Interactive task list item outside code fences.
      if (extractTasks) {
        final tm = _kRichTaskRe.firstMatch(line);
        if (tm != null) {
          flushMd();
          final checked = tm.group(2)!.toLowerCase() == 'x';
          final label = (tm.group(3) ?? '').trimLeft();
          segments.add(
            _TaskLineSegment(
              taskIndex: taskIndex++,
              lineIndex: i,
              checked: checked,
              label: label,
            ),
          );
          i++;
          continue;
        }
      }
    }

    mdBuf.add(line);
    i++;
  }
  flushMd();
  return segments;
}

/// Converts inline `$...$` LaTeX expressions to crisp Unicode math while
/// leaving inline `` `code` `` spans and fenced code blocks untouched.
String _replaceInlineMathOutsideCode(String input) =>
    _transformLinesOutsideFences(input, r'$', _replaceInlineMathInLine);

String _replaceInlineMathInLine(String line) {
  final sb = StringBuffer();
  var i = 0;
  var codeBacktickLen = 0;
  while (i < line.length) {
    final ch = line[i];
    if (ch == '`') {
      var run = 0;
      while (i + run < line.length && line[i + run] == '`') {
        run++;
      }
      if (codeBacktickLen == 0) {
        codeBacktickLen = run;
      } else if (codeBacktickLen == run) {
        codeBacktickLen = 0;
      }
      sb.write(line.substring(i, i + run));
      i += run;
      continue;
    }
    if (codeBacktickLen == 0 && ch == r'$') {
      // Ignore escaped \$ or double $$
      if (i > 0 && line[i - 1] == r'\') {
        sb.write(ch);
        i++;
        continue;
      }
      if (i + 1 < line.length && line[i + 1] == r'$') {
        sb.write(r'$$');
        i += 2;
        continue;
      }
      // Scan forward for closing unescaped $ without crossing backticks.
      var j = i + 1;
      var close = -1;
      while (j < line.length) {
        if (line[j] == '`') break;
        if (line[j] == r'\' && j + 1 < line.length) {
          j += 2;
          continue;
        }
        if (line[j] == r'$') {
          close = j;
          break;
        }
        j++;
      }
      if (close > i + 1) {
        final expr = line.substring(i + 1, close);
        if (!expr.startsWith(' ') && !expr.endsWith(' ')) {
          sb.write(renderLatexToUnicode(expr));
          i = close + 1;
          continue;
        }
      }
    }
    sb.write(ch);
    i++;
  }
  return sb.toString();
}
