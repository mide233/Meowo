import 'dart:math' as math;
import 'dart:ui' show Color, Offset, Rect;

import '../../core/models.dart';
import '../study/cloze_card.dart';
import '../../ui/text_limits.dart';

/// A text passage recovered by intersecting a visible highlighter stroke with
/// character-level PDF/EPUB `PageTextLine.chars` geometry.
class HarvestedHighlight {
  const HarvestedHighlight({
    required this.pageIndex,
    required this.pageLabel,
    required this.color,
    required this.text,
    required this.sourceRef,
  });

  final int pageIndex;
  final String pageLabel;
  final Color color;
  final String text;
  final SourceRef sourceRef;
}

/// An auto-generated Cloze / Q&A flashcard draft extracted either from a
/// Study Tape occlusion strip (occluding a key term inside its sentence) or
/// from a highlighted book passage.
class HarvestedFlashcardDraft {
  const HarvestedFlashcardDraft({
    required this.id,
    required this.pageIndex,
    required this.pageLabel,
    required this.frontPrompt,
    required this.backAnswer,
    required this.fromStudyTape,
    required this.color,
    required this.sourceRef,
  });

  final String id;
  final int pageIndex;
  final String pageLabel;
  final String frontPrompt;
  final String backAnswer;
  final bool fromStudyTape;
  final Color color;
  final SourceRef sourceRef;
}

bool _isCjkRune(int r) =>
    (r >= 0x4E00 && r <= 0x9FFF) ||
    (r >= 0x3400 && r <= 0x4DBF) ||
    (r >= 0x3040 && r <= 0x30FF) ||
    (r >= 0xAC00 && r <= 0xD7AF) ||
    (r >= 0xFF00 && r <= 0xFFEF);

bool _containsCjk(String s) {
  for (final r in s.runes) {
    if (_isCjkRune(r)) return true;
  }
  return false;
}

/// Joins two adjacent text segments cleanly without inserting bogus ASCII
/// spaces between East-Asian CJK ideographs.
String _joinSegments(String a, String b) {
  final left = a.trimRight();
  final right = b.trimLeft();
  if (left.isEmpty) return right;
  if (right.isEmpty) return left;
  final lastRune = left.runes.last;
  final firstRune = right.runes.first;
  if (_isCjkRune(lastRune) || _isCjkRune(firstRune)) {
    return '$left$right';
  }
  return '$left $right';
}

SourceRef _safeSourceRef({
  required String documentId,
  required String documentTitle,
  required int pageIndex,
  required String pageLabel,
  required String excerpt,
}) {
  final safeTitle = truncateUtf8(documentTitle.trim(), 256);
  final safeLabel = truncateUtf8(pageLabel.trim(), 64);
  final cleanExcerpt = excerpt.replaceAll(RegExp(r'\s+'), ' ').trim();
  final safeExcerpt = cleanExcerpt.isEmpty
      ? null
      : truncateUtf8Bytes(cleanExcerpt, 508);
  return SourceRef(
    documentId: documentId,
    documentTitle: safeTitle.isEmpty ? null : safeTitle,
    pageIndex: pageIndex,
    pageLabel: safeLabel.isEmpty ? null : safeLabel,
    excerpt: safeExcerpt,
  );
}

Rect _quadBounds(TextQuad q) {
  final minX = math.min(math.min(q.ul.dx, q.ur.dx), math.min(q.ll.dx, q.lr.dx));
  final maxX = math.max(math.max(q.ul.dx, q.ur.dx), math.max(q.ll.dx, q.lr.dx));
  final minY = math.min(math.min(q.ul.dy, q.ur.dy), math.min(q.ll.dy, q.lr.dy));
  final maxY = math.max(math.max(q.ul.dy, q.ur.dy), math.max(q.ll.dy, q.lr.dy));
  return Rect.fromLTRB(minX, minY, maxX, maxY);
}

bool _strokeIntersectsRect(StrokeElement stroke, Rect target, double pad) {
  if (stroke.points.isEmpty) return false;
  final expanded = target.inflate(pad);
  final sb = stroke.bounds;
  if (!sb.inflate(pad).overlaps(expanded)) return false;
  for (var i = 0; i < stroke.points.length; i++) {
    final a = stroke.points[i].offset;
    if (expanded.contains(a)) return true;
    if (i + 1 < stroke.points.length) {
      final b = stroke.points[i + 1].offset;
      final segRect = Rect.fromPoints(a, b);
      if (segRect.overlaps(expanded)) {
        final mid = Offset((a.dx + b.dx) * 0.5, (a.dy + b.dy) * 0.5);
        if (expanded.contains(mid)) return true;
        final cx = target.center;
        final dx = b.dx - a.dx;
        final dy = b.dy - a.dy;
        final lenSq = dx * dx + dy * dy;
        if (lenSq > 1e-4) {
          final t = (((cx.dx - a.dx) * dx + (cx.dy - a.dy) * dy) / lenSq)
              .clamp(0.0, 1.0);
          final proj = Offset(a.dx + dx * t, a.dy + dy * t);
          if (expanded.contains(proj)) return true;
        }
      }
    }
  }
  return false;
}

/// Recovers clean highlighted text passages from visible `highlighter` strokes
/// on [page] using character-level [lines] geometry.
List<HarvestedHighlight> harvestHighlightedPassages({
  required PageModel page,
  required List<PageTextLine> lines,
  required String documentId,
  required String documentTitle,
  required int pageIndex,
  required String pageLabel,
}) {
  if (lines.isEmpty) return const [];
  final highlighters = <StrokeElement>[];
  for (final layer in page.layers) {
    if (!layer.visible) continue;
    for (final el in layer.elements) {
      if (el is StrokeElement && el.highlighter && el.points.isNotEmpty) {
        highlighters.add(el);
      }
    }
  }
  if (highlighters.isEmpty) return const [];

  final passages = <HarvestedHighlight>[];
  Color? currentColor;
  var currentText = '';

  void flush() {
    final cleaned = currentText.replaceAll(RegExp(r'\s+'), ' ').trim();
    final valid = cleaned.length >= 2 || (cleaned.isNotEmpty && _containsCjk(cleaned));
    if (valid && currentColor != null) {
      passages.add(
        HarvestedHighlight(
          pageIndex: pageIndex,
          pageLabel: pageLabel,
          color: currentColor!,
          text: cleaned,
          sourceRef: _safeSourceRef(
            documentId: documentId,
            documentTitle: documentTitle,
            pageIndex: pageIndex,
            pageLabel: pageLabel,
            excerpt: cleaned,
          ),
        ),
      );
    }
    currentText = '';
    currentColor = null;
  }

  for (final line in lines) {
    if (line.chars.isEmpty) {
      flush();
      continue;
    }
    var lineHasHit = false;
    final lineBuf = StringBuffer();
    Color? lineColor;
    for (final ch in line.chars) {
      final rect = _quadBounds(ch.quad);
      if (rect.isEmpty) continue;
      StrokeElement? hit;
      for (final stroke in highlighters) {
        final pad = math.max(3.0, stroke.width * 0.45);
        if (_strokeIntersectsRect(stroke, rect, pad)) {
          hit = stroke;
          break;
        }
      }
      if (hit != null) {
        lineHasHit = true;
        if (lineColor != null && lineColor.toARGB32() != hit.color.toARGB32()) {
          if (currentColor != null &&
              currentColor!.toARGB32() != lineColor.toARGB32()) {
            flush();
          }
          currentColor ??= lineColor;
          currentText = _joinSegments(currentText, lineBuf.toString());
          lineBuf.clear();
          flush();
        }
        lineColor = hit.color;
        lineBuf.write(ch.c);
      } else if (lineBuf.isNotEmpty) {
        if (ch.c.trim().isEmpty) {
          lineBuf.write(' ');
        } else {
          if (currentColor != null &&
              lineColor != null &&
              currentColor!.toARGB32() != lineColor.toARGB32()) {
            flush();
          }
          currentColor ??= lineColor;
          currentText = _joinSegments(currentText, lineBuf.toString());
          lineBuf.clear();
          lineColor = null;
          flush();
        }
      }
    }
    if (lineHasHit && lineBuf.isNotEmpty) {
      if (currentColor != null &&
          lineColor != null &&
          currentColor!.toARGB32() != lineColor.toARGB32()) {
        flush();
      }
      currentColor ??= lineColor;
      currentText = _joinSegments(currentText, lineBuf.toString());
    } else if (!lineHasHit) {
      flush();
    }
  }
  flush();
  return passages;
}

/// Recovers Cloze flashcards from visible `BrushKind.tape` occlusion strips on
/// [page], wrapping the exact tape-covered words with native interactive
/// `{{c1::...}}` Cloze syntax inside their enclosing context line without
/// corrupting CJK word spacing!
List<HarvestedFlashcardDraft> harvestStudyTapeClozes({
  required PageModel page,
  required List<PageTextLine> lines,
  required String documentId,
  required String documentTitle,
  required int pageIndex,
  required String pageLabel,
}) {
  if (lines.isEmpty) return const [];
  final tapes = <StrokeElement>[];
  for (final layer in page.layers) {
    if (!layer.visible) continue;
    for (final el in layer.elements) {
      if (el is StrokeElement &&
          !el.highlighter &&
          el.brush == BrushKind.tape &&
          el.points.isNotEmpty) {
        tapes.add(el);
      }
    }
  }
  if (tapes.isEmpty) return const [];

  final drafts = <HarvestedFlashcardDraft>[];
  for (final tape in tapes) {
    final pad = math.max(6.0, tape.width * 1.25);
    final promptParts = <String>[];
    final answerParts = <String>[];
    final fullContextParts = <String>[];

    for (final line in lines) {
      if (line.chars.isEmpty) continue;
      final hitIndexes = <int>[];
      for (var i = 0; i < line.chars.length; i++) {
        final rect = _quadBounds(line.chars[i].quad);
        if (!rect.isEmpty && _strokeIntersectsRect(tape, rect, pad)) {
          hitIndexes.add(i);
        }
      }
      if (hitIndexes.isEmpty) continue;
      final start = hitIndexes.first;
      final end = hitIndexes.last;
      final before = line.chars
          .sublist(0, start)
          .map((c) => c.c)
          .join()
          .trimRight();
      final covered = line.chars
          .sublist(start, end + 1)
          .map((c) => c.c)
          .join()
          .trim();
      final after = line.chars
          .sublist(end + 1)
          .map((c) => c.c)
          .join()
          .trimLeft();
      if (covered.isEmpty) continue;
      final fullLine = _joinSegments(_joinSegments(before, covered), after)
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      final clozeLine = _joinSegments(
        _joinSegments(before, formatClozeDeletion(covered)),
        after,
      ).replaceAll(RegExp(r'\s+'), ' ').trim();
      promptParts.add(clozeLine);
      answerParts.add(covered);
      fullContextParts.add(fullLine);
    }

    var answer = '';
    for (final p in answerParts) {
      answer = _joinSegments(answer, p);
    }
    answer = answer.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (answer.isEmpty) continue;
    final front = truncateUtf8Bytes(
      promptParts.isEmpty
          ? '${formatClozeDeletion(answer)} (p. $pageLabel)'
          : promptParts.join('\n').trim(),
      32000,
    );
    final fullCtx = fullContextParts.join('\n').trim();
    final back = truncateUtf8Bytes('**$answer**\n\n> $fullCtx', 64000);
    drafts.add(
      HarvestedFlashcardDraft(
        id: 'tape-$pageIndex-${tape.id}',
        pageIndex: pageIndex,
        pageLabel: pageLabel,
        frontPrompt: front,
        backAnswer: back,
        fromStudyTape: true,
        color: tape.color,
        sourceRef: _safeSourceRef(
          documentId: documentId,
          documentTitle: documentTitle,
          pageIndex: pageIndex,
          pageLabel: pageLabel,
          excerpt: fullCtx,
        ),
      ),
    );
  }
  return drafts;
}

/// Formats harvested highlights into a clean Readwise-style Markdown digest.
String formatHighlightDigestMarkdown({
  required String documentTitle,
  required List<HarvestedHighlight> highlights,
}) {
  if (highlights.isEmpty) return '';
  final buf = StringBuffer()..writeln('# $documentTitle — Highlights');
  int? lastPage;
  for (final h in highlights) {
    if (lastPage != h.pageIndex) {
      lastPage = h.pageIndex;
      buf
        ..writeln()
        ..writeln('## Page ${h.pageLabel}');
    }
    buf.writeln('> ${h.text}');
    buf.writeln();
  }
  return buf.toString().trimRight();
}
