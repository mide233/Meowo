import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';

import '../features/editor/markdown_text.dart';
import '../features/editor/math_box_painter.dart';
import '../features/editor/math_text.dart';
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
    this.mathFontSize = 17.0,
  });

  final String data;
  final MarkdownStyleSheet? styleSheet;
  final bool selectable;
  final bool shrinkWrap;
  final ValueChanged<String>? onMarkdownChanged;
  final double mathFontSize;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final effectiveSheet = styleSheet ?? MarkdownStyleSheet.fromTheme(theme);

    final hasMath = data.contains(r'$');
    final hasInteractiveTasks =
        onMarkdownChanged != null &&
        RegExp(r'^[ \t]*[-*+][ \t]+\[[ xX]\][ \t]', multiLine: true)
            .hasMatch(data);

    // Zero-overhead fast path when plain Markdown without math or interactive tasks.
    if (!hasMath && !hasInteractiveTasks) {
      return MarkdownBody(
        data: data,
        shrinkWrap: shrinkWrap,
        selectable: selectable,
        softLineBreak: true,
        styleSheet: effectiveSheet,
      );
    }

    final segments = _splitRichSegments(
      data,
      extractTasks: hasInteractiveTasks,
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
            color: MeowoSurface.blockColor(scheme),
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
      case _TaskLineSegment(:final taskIndex, :final checked, :final label):
        final displayLabel = _replaceInlineMathOutsideCode(label);
        final textStyle = (sheet.p ?? MeowoType.bodyStyle(scheme.onSurface))
            .copyWith(
              color: checked
                  ? scheme.onSurfaceVariant.withValues(alpha: 0.72)
                  : (sheet.p?.color ?? scheme.onSurface),
              decoration: checked ? TextDecoration.lineThrough : null,
            );
        return InkWell(
          key: ValueKey('rich-md-task-$taskIndex'),
          borderRadius: BorderRadius.circular(MeowoRadius.xs),
          onTap: onMarkdownChanged == null
              ? null
              : () {
                  final next = toggleMarkdownTaskAt(data, taskIndex);
                  if (next != data) onMarkdownChanged!(next);
                },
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
                  child: Text(
                    displayLabel,
                    style: textStyle,
                  ),
                ),
              ],
            ),
          ),
        );
      case _MarkdownSegment(:final markdown):
        final rendered = _replaceInlineMathOutsideCode(markdown);
        return MarkdownBody(
          data: rendered,
          shrinkWrap: shrinkWrap,
          selectable: selectable,
          softLineBreak: true,
          styleSheet: sheet,
        );
    }
  }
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
    required this.checked,
    required this.label,
  });
  final int taskIndex;
  final bool checked;
  final String label;
}

final RegExp _kRichFenceRe = RegExp(r'^[ \t]{0,3}(`{3,}|~{3,})');
final RegExp _kRichTaskRe = RegExp(r'^([ \t]*[-*+][ \t]+)\[([ xX])\][ \t]+(.*)$');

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
    final fenceMatch = _kRichFenceRe.firstMatch(line);
    if (fenceMatch != null) {
      final token = fenceMatch.group(1)!;
      final ch = token[0];
      if (activeFenceChar == null) {
        activeFenceChar = ch;
        activeFenceLen = token.length;
      } else if (activeFenceChar == ch && token.length >= activeFenceLen) {
        activeFenceChar = null;
        activeFenceLen = 0;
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
          final label = tm.group(3) ?? '';
          segments.add(
            _TaskLineSegment(
              taskIndex: taskIndex++,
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
String _replaceInlineMathOutsideCode(String input) {
  if (!input.contains(r'$')) return input;
  final lines = input.split('\n');
  String? activeFenceChar;
  int activeFenceLen = 0;
  final out = <String>[];
  for (final line in lines) {
    final fm = _kRichFenceRe.firstMatch(line);
    if (fm != null) {
      final token = fm.group(1)!;
      final ch = token[0];
      if (activeFenceChar == null) {
        activeFenceChar = ch;
        activeFenceLen = token.length;
      } else if (activeFenceChar == ch && token.length >= activeFenceLen) {
        activeFenceChar = null;
        activeFenceLen = 0;
      }
      out.add(line);
      continue;
    }
    if (activeFenceChar != null || !line.contains(r'$')) {
      out.add(line);
      continue;
    }
    out.add(_replaceInlineMathInLine(line));
  }
  return out.join('\n');
}

String _replaceInlineMathInLine(String line) {
  final sb = StringBuffer();
  var i = 0;
  var inCode = false;
  while (i < line.length) {
    final ch = line[i];
    if (ch == '`') {
      inCode = !inCode;
      sb.write(ch);
      i++;
      continue;
    }
    if (!inCode && ch == r'$') {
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
      final close = line.indexOf(r'$', i + 1);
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
