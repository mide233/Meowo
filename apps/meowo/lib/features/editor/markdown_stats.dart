import 'package:flutter/widgets.dart';

/// A Markdown heading (`#`..`###`) extracted outside fenced code blocks with its
/// exact UTF-16 offset for instant cursor quick-jump.
class MarkdownHeadingEntry {
  const MarkdownHeadingEntry({
    required this.level,
    required this.title,
    required this.offset,
  });

  final int level;
  final String title;
  final int offset;
}

final RegExp _markdownHeadingRe = RegExp(r'^(#{1,3})\s+(.+?)\s*#*$');

/// Live CJK-aware word, character, reading-time, and heading statistics for
/// Markdown notes and memos.
class MarkdownStats {
  const MarkdownStats({
    required this.words,
    required this.characters,
    required this.cjkCharacters,
    required this.readingMinutes,
    required this.headings,
  });

  final int words;
  final int characters;
  final int cjkCharacters;
  final int readingMinutes;
  final List<MarkdownHeadingEntry> headings;
}

bool _isCjk(int rune) =>
    (rune >= 0x4E00 && rune <= 0x9FFF) ||
    (rune >= 0x3400 && rune <= 0x4DBF) ||
    (rune >= 0x3040 && rune <= 0x30FF) ||
    (rune >= 0xAC00 && rune <= 0xD7AF);

/// Computes CJK + Latin word count, non-whitespace character count, estimated
/// reading time (240 Latin wpm / 360 CJK chars per min), and `#`–`###` outline
/// ignoring fenced code blocks (` ``` ` / `~~~`).
MarkdownStats computeMarkdownStats(String markdown) {
  if (markdown.isEmpty) {
    return const MarkdownStats(
      words: 0,
      characters: 0,
      cjkCharacters: 0,
      readingMinutes: 0,
      headings: [],
    );
  }
  final headings = <MarkdownHeadingEntry>[];
  var inFence = false;
  var fenceChar = '';
  var offset = 0;
  final lines = markdown.split('\n');
  for (final line in lines) {
    final cleanLine = line.endsWith('\r')
        ? line.substring(0, line.length - 1)
        : line;
    final trimmed = cleanLine.trimLeft();
    if (trimmed.startsWith('```') || trimmed.startsWith('~~~')) {
      final ch = trimmed[0];
      if (!inFence) {
        inFence = true;
        fenceChar = ch;
      } else if (ch == fenceChar) {
        inFence = false;
        fenceChar = '';
      }
    } else if (!inFence) {
      final match = _markdownHeadingRe.firstMatch(trimmed);
      if (match != null) {
        final level = match.group(1)!.length;
        final title = match.group(2)!.trim();
        if (title.isNotEmpty) {
          headings.add(
            MarkdownHeadingEntry(level: level, title: title, offset: offset),
          );
        }
      }
    }
    offset += line.length + 1;
  }

  var nonSpaceChars = 0;
  var cjkCount = 0;
  var latinWords = 0;
  var inLatinWord = false;
  for (final rune in markdown.runes) {
    final isWs = rune == 0x20 || rune == 0x09 || rune == 0x0A || rune == 0x0D;
    if (!isWs) nonSpaceChars++;
    if (_isCjk(rune)) {
      cjkCount++;
      inLatinWord = false;
    } else {
      final isWordChar =
          (rune >= 0x30 && rune <= 0x39) ||
          (rune >= 0x41 && rune <= 0x5A) ||
          (rune >= 0x61 && rune <= 0x7A) ||
          rune == 0x27 ||
          rune == 0x5F;
      if (isWordChar) {
        if (!inLatinWord) {
          latinWords++;
          inLatinWord = true;
        }
      } else {
        inLatinWord = false;
      }
    }
  }

  final totalWords = cjkCount + latinWords;
  final minutesRaw = (latinWords / 240.0) + (cjkCount / 360.0);
  final readingMinutes = totalWords == 0 ? 0 : minutesRaw.ceil().clamp(1, 999);
  return MarkdownStats(
    words: totalWords,
    characters: nonSpaceChars,
    cjkCharacters: cjkCount,
    readingMinutes: readingMinutes,
    headings: List<MarkdownHeadingEntry>.unmodifiable(headings),
  );
}

enum MathSnippetCategory { common, calculus, algebra, greek, relations }

class MathQuickSnippet {
  const MathQuickSnippet({
    required this.id,
    required this.category,
    required this.label,
    required this.template,
    required this.cursorOffset,
    this.displayBlock = false,
  });

  final String id;
  final MathSnippetCategory category;
  final String label;
  final String template;
  final int cursorOffset;
  final bool displayBlock;
}

const List<MathQuickSnippet> mathQuickSnippets = [
  // Common
  MathQuickSnippet(
    id: 'frac',
    category: MathSnippetCategory.common,
    label: 'a/b',
    template: r'\frac{}{}',
    cursorOffset: 6,
  ),
  MathQuickSnippet(
    id: 'sqrt',
    category: MathSnippetCategory.common,
    label: '√x',
    template: r'\sqrt{}',
    cursorOffset: 6,
  ),
  MathQuickSnippet(
    id: 'pow',
    category: MathSnippetCategory.common,
    label: 'xⁿ',
    template: '^{}',
    cursorOffset: 2,
  ),
  MathQuickSnippet(
    id: 'sub',
    category: MathSnippetCategory.common,
    label: 'xₙ',
    template: '_{}',
    cursorOffset: 2,
  ),
  MathQuickSnippet(
    id: 'abs',
    category: MathSnippetCategory.common,
    label: '|x|',
    template: r'\left| \right|',
    cursorOffset: 7,
  ),
  // Calculus
  MathQuickSnippet(
    id: 'sum',
    category: MathSnippetCategory.calculus,
    label: '∑',
    template: r'\sum_{i=1}^{n} ',
    cursorOffset: 15,
  ),
  MathQuickSnippet(
    id: 'int',
    category: MathSnippetCategory.calculus,
    label: '∫',
    template: r'\int_{a}^{b}  \,dx',
    cursorOffset: 13,
  ),
  MathQuickSnippet(
    id: 'lim',
    category: MathSnippetCategory.calculus,
    label: 'lim',
    template: r'\lim_{x \to \infty} ',
    cursorOffset: 20,
  ),
  MathQuickSnippet(
    id: 'partial',
    category: MathSnippetCategory.calculus,
    label: '∂',
    template: r'\frac{\partial }{\partial x}',
    cursorOffset: 15,
  ),
  MathQuickSnippet(
    id: 'nabla',
    category: MathSnippetCategory.calculus,
    label: '∇',
    template: r'\nabla ',
    cursorOffset: 7,
  ),
  // Linear Algebra
  MathQuickSnippet(
    id: 'pmatrix',
    category: MathSnippetCategory.algebra,
    label: '[M]',
    template: r'\begin{pmatrix} a & b \\ c & d \end{pmatrix}',
    cursorOffset: 16,
    displayBlock: true,
  ),
  MathQuickSnippet(
    id: 'vec',
    category: MathSnippetCategory.algebra,
    label: 'v⃗',
    template: r'\vec{}',
    cursorOffset: 5,
  ),
  MathQuickSnippet(
    id: 'hat',
    category: MathSnippetCategory.algebra,
    label: 'x̂',
    template: r'\hat{}',
    cursorOffset: 5,
  ),
  MathQuickSnippet(
    id: 'cdot',
    category: MathSnippetCategory.algebra,
    label: '·',
    template: r'\cdot ',
    cursorOffset: 6,
  ),
  // Greek
  MathQuickSnippet(
    id: 'alpha',
    category: MathSnippetCategory.greek,
    label: 'α',
    template: r'\alpha',
    cursorOffset: 6,
  ),
  MathQuickSnippet(
    id: 'beta',
    category: MathSnippetCategory.greek,
    label: 'β',
    template: r'\beta',
    cursorOffset: 5,
  ),
  MathQuickSnippet(
    id: 'theta',
    category: MathSnippetCategory.greek,
    label: 'θ',
    template: r'\theta',
    cursorOffset: 6,
  ),
  MathQuickSnippet(
    id: 'lambda',
    category: MathSnippetCategory.greek,
    label: 'λ',
    template: r'\lambda',
    cursorOffset: 7,
  ),
  MathQuickSnippet(
    id: 'pi',
    category: MathSnippetCategory.greek,
    label: 'π',
    template: r'\pi',
    cursorOffset: 3,
  ),
  MathQuickSnippet(
    id: 'sigma',
    category: MathSnippetCategory.greek,
    label: 'σ',
    template: r'\sigma',
    cursorOffset: 6,
  ),
  MathQuickSnippet(
    id: 'delta',
    category: MathSnippetCategory.greek,
    label: 'Δ',
    template: r'\Delta',
    cursorOffset: 6,
  ),
  MathQuickSnippet(
    id: 'omega',
    category: MathSnippetCategory.greek,
    label: 'Ω',
    template: r'\Omega',
    cursorOffset: 6,
  ),
  // Relations & symbols
  MathQuickSnippet(
    id: 'leq',
    category: MathSnippetCategory.relations,
    label: '≤',
    template: r'\leq ',
    cursorOffset: 5,
  ),
  MathQuickSnippet(
    id: 'geq',
    category: MathSnippetCategory.relations,
    label: '≥',
    template: r'\geq ',
    cursorOffset: 5,
  ),
  MathQuickSnippet(
    id: 'neq',
    category: MathSnippetCategory.relations,
    label: '≠',
    template: r'\neq ',
    cursorOffset: 5,
  ),
  MathQuickSnippet(
    id: 'approx',
    category: MathSnippetCategory.relations,
    label: '≈',
    template: r'\approx ',
    cursorOffset: 8,
  ),
  MathQuickSnippet(
    id: 'implies',
    category: MathSnippetCategory.relations,
    label: '⇒',
    template: r'\Rightarrow ',
    cursorOffset: 12,
  ),
  MathQuickSnippet(
    id: 'infty',
    category: MathSnippetCategory.relations,
    label: '∞',
    template: r'\infty',
    cursorOffset: 6,
  ),
];

/// Returns true when [offset] inside [text] is already inside an unclosed
/// inline `$...$` (single-line) or display `$$...$$` math span outside code.
bool isCursorInsideMath(String text, int offset) {
  final clamped = offset.clamp(0, text.length);
  var inInline = false;
  var inDisplay = false;
  var inFence = false;
  var fenceChar = '';
  var inlineCodeTicks = 0;

  var i = 0;
  var atLineStart = true;
  while (i < clamped) {
    final ch = text[i];
    if (ch == '\n') {
      inInline = false;
      inlineCodeTicks = 0;
      atLineStart = true;
      i++;
      continue;
    }
    if (atLineStart && (ch == ' ' || ch == '\t')) {
      i++;
      continue;
    }
    if (atLineStart &&
        !inDisplay &&
        inlineCodeTicks == 0 &&
        i + 2 < text.length &&
        ((text[i] == '`' && text[i + 1] == '`' && text[i + 2] == '`') ||
            (text[i] == '~' && text[i + 1] == '~' && text[i + 2] == '~'))) {
      final fc = text[i];
      if (!inFence) {
        inFence = true;
        fenceChar = fc;
      } else if (fc == fenceChar) {
        inFence = false;
        fenceChar = '';
      }
      atLineStart = false;
      i += 3;
      continue;
    }
    atLineStart = false;
    if (inFence) {
      i++;
      continue;
    }
    if (!inInline && !inDisplay && ch == '`') {
      var ticks = 0;
      while (i + ticks < text.length && text[i + ticks] == '`') {
        ticks++;
      }
      if (inlineCodeTicks == 0) {
        inlineCodeTicks = ticks;
      } else if (inlineCodeTicks == ticks) {
        inlineCodeTicks = 0;
      }
      i += ticks;
      continue;
    }
    if (inlineCodeTicks > 0) {
      i++;
      continue;
    }
    if (ch == r'\') {
      i += 2;
      continue;
    }
    if (ch == r'$') {
      final isDouble = i + 1 < text.length && text[i + 1] == r'$';
      if (isDouble && !inInline) {
        if (i + 1 < clamped) {
          inDisplay = !inDisplay;
          i += 2;
          continue;
        }
        // Cursor sits right between two `$` characters of `$$`: not inside math.
        return false;
      } else if (!inDisplay) {
        if (!inInline) {
          // Avoid treating lone currency amounts like "$5 " on a line without a
          // closing `$` as math when there is whitespace right after `$`.
          final nextCh = i + 1 < text.length ? text[i + 1] : '';
          if (nextCh == ' ' || nextCh == '\t') {
            i++;
            continue;
          }
          // If `$` is followed by a digit and there is no second `$` on this
          // line before `\n`, treat as currency (e.g. "$50 total").
          if (nextCh.isNotEmpty &&
              nextCh.codeUnitAt(0) >= 0x30 &&
              nextCh.codeUnitAt(0) <= 0x39) {
            final nl = text.indexOf('\n', i + 1);
            final lineEnd = nl == -1 ? text.length : nl;
            final nextDollar = text.indexOf(r'$', i + 1);
            if (nextDollar == -1 || nextDollar >= lineEnd) {
              i++;
              continue;
            }
          }
          inInline = true;
        } else {
          inInline = false;
        }
      }
    }
    i++;
  }
  return inInline || inDisplay;
}

bool _selectionCrossesMathDelimiter(String text, int start, int end) {
  for (var i = start; i < end; i++) {
    if (text[i] == r'\') {
      i++;
      continue;
    }
    if (text[i] == r'$') return true;
  }
  return false;
}

/// Smartly inserts [snippet] at the cursor in [value], auto-wrapping in
/// `$...$` (or `$$\n...\n$$` on its own lines for matrices) when the cursor is
/// outside math mode, and places the caret inside the snippet's first `{}`!
TextEditingValue insertMathSnippet(
  TextEditingValue value,
  MathQuickSnippet snippet,
) {
  final text = value.text;
  final sel = value.selection;
  final start = sel.isValid ? sel.start.clamp(0, text.length) : text.length;
  final end = sel.isValid ? sel.end.clamp(start, text.length) : text.length;
  final insideMath =
      start == end
          ? isCursorInsideMath(text, start)
          : (isCursorInsideMath(text, start) &&
              isCursorInsideMath(text, end) &&
              !_selectionCrossesMathDelimiter(text, start, end));

  final String inserted;
  final int caretDelta;
  if (insideMath) {
    inserted = snippet.template;
    caretDelta = snippet.cursorOffset;
  } else if (snippet.displayBlock) {
    final leadNl = (start > 0 && text[start - 1] != '\n') ? '\n' : '';
    final trailNl = (end < text.length && text[end] != '\n') ? '\n' : '';
    inserted = '$leadNl\$\$\n${snippet.template}\n\$\$$trailNl';
    caretDelta = leadNl.length + 3 + snippet.cursorOffset;
  } else {
    inserted = '\$${snippet.template}\$';
    caretDelta = 1 + snippet.cursorOffset;
  }
  final nextText =
      '${text.substring(0, start)}$inserted${text.substring(end)}';
  final nextOffset = (start + caretDelta).clamp(0, nextText.length);
  return TextEditingValue(
    text: nextText,
    selection: TextSelection.collapsed(offset: nextOffset),
  );
}
