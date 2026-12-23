import 'dart:math' as math;
import 'dart:ui' show Offset;

import '../../core/models.dart';

/// A single flattened glyph in reading order across one page's text lines.
class ReaderTextGlyph {
  const ReaderTextGlyph({
    required this.lineIndex,
    required this.charIndex,
    required this.line,
    required this.char,
  });

  final int lineIndex;
  final int charIndex;
  final PageTextLine line;
  final PageTextChar char;
}

/// Flattens [lines] in reading order (line order, then character order).
List<ReaderTextGlyph> flattenReaderTextLines(List<PageTextLine> lines) {
  final flat = <ReaderTextGlyph>[];
  for (var lineIndex = 0; lineIndex < lines.length; lineIndex++) {
    final line = lines[lineIndex];
    for (var charIndex = 0; charIndex < line.chars.length; charIndex++) {
      flat.add(
        ReaderTextGlyph(
          lineIndex: lineIndex,
          charIndex: charIndex,
          line: line,
          char: line.chars[charIndex],
        ),
      );
    }
  }
  return flat;
}

/// Hit tolerance in page points shared by paged and continuous scroll text
/// selection: `max(6, line.fontSize * 0.8)`.
double readerTextHitTolerance(PageTextLine line) =>
    math.max(6.0, line.fontSize * 0.8);

/// Finds the closest glyph to [pagePoint] using the shared paged tolerance
/// and scoring: smallest normalized boundary distance first, then the closest
/// quad center as a tie-breaker.
int? hitTestReaderTextGlyphs(
  List<ReaderTextGlyph> glyphs,
  Offset pagePoint,
) {
  if (glyphs.isEmpty) return null;
  if (!pagePoint.dx.isFinite || !pagePoint.dy.isFinite) return null;
  int? bestIndex;
  var bestScore = double.infinity;
  var bestCenterDistance = double.infinity;
  for (var i = 0; i < glyphs.length; i++) {
    final item = glyphs[i];
    final quad = item.char.quad;
    final tolerance = readerTextHitTolerance(item.line);
    if (!tolerance.isFinite || tolerance <= 0) continue;
    final distance = quad.distanceTo(pagePoint);
    if (!distance.isFinite || distance > tolerance) continue;
    final centerDistance = (quad.center - pagePoint).distance;
    if (!centerDistance.isFinite) continue;
    final score = distance / tolerance;
    if (score < bestScore - 1e-9 ||
        (score <= bestScore + 1e-9 && centerDistance < bestCenterDistance)) {
      bestIndex = i;
      bestScore = score;
      bestCenterDistance = centerDistance;
    }
  }
  return bestIndex;
}

/// Convenience wrapper over [hitTestReaderTextLines] for page text lines.
int? hitTestReaderTextLines(
  List<PageTextLine> lines,
  Offset pagePoint,
) =>
    hitTestReaderTextGlyphs(flattenReaderTextLines(lines), pagePoint);

/// Finds the glyph hit directly by [hitTestReaderTextGlyphs], or falls back
/// to the nearest glyph within [maxDistance] (preferring the same vertical
/// line band) so dragging text selection handles glides smoothly across line
/// spacing, paragraph gaps, and margins without sticking.
int? nearestReaderTextGlyph(
  List<ReaderTextGlyph> glyphs,
  Offset pagePoint, {
  double maxDistance = 120.0,
}) {
  if (glyphs.isEmpty) return null;
  if (!pagePoint.dx.isFinite || !pagePoint.dy.isFinite) return null;
  final exact = hitTestReaderTextGlyphs(glyphs, pagePoint);
  if (exact != null) return exact;
  int? bestIndex;
  var bestScore = double.infinity;
  var bestDist = double.infinity;
  for (var i = 0; i < glyphs.length; i++) {
    final center = glyphs[i].char.quad.center;
    final dx = (center.dx - pagePoint.dx).abs();
    final dy = (center.dy - pagePoint.dy).abs();
    final dist = math.sqrt(dx * dx + dy * dy);
    if (!dist.isFinite || dist > maxDistance) continue;
    final weighted = dy * 2.5 + dx;
    if (weighted < bestScore - 1e-9 ||
        (weighted <= bestScore + 1e-9 && dist < bestDist)) {
      bestIndex = i;
      bestScore = weighted;
      bestDist = dist;
    }
  }
  return bestIndex;
}
