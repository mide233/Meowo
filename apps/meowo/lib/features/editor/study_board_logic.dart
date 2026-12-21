import 'dart:math' as math;
import 'dart:ui';

import '../../core/models.dart';
import 'wiki_link_parser.dart';

/// Computes a smooth cubic Bézier connector curve with an integrated crisp
/// arrowhead polyline connecting [fromBounds] to [toBounds].
///
/// The resulting [StrokePoint] sequence renders identically across the 120Hz
/// Flutter canvas, thumbnails, PNG export, and native vector PDF export.
List<StrokePoint> buildConnectorArrowPoints(
  Rect fromBounds,
  Rect toBounds, {
  double margin = 8.0,
}) {
  final fc = fromBounds.center;
  final tc = toBounds.center;
  final dx = tc.dx - fc.dx;
  final dy = tc.dy - fc.dy;
  final horizontal = dx.abs() >= dy.abs();

  late final Offset start;
  late final Offset end;
  late final Offset startNormal;
  late final Offset endNormal;

  if (horizontal) {
    if (dx >= 0) {
      final gap = toBounds.left - fromBounds.right;
      final effMargin = gap > 2 * margin ? margin : math.max(0.0, gap * 0.25);
      start = Offset(fromBounds.right + effMargin, fc.dy);
      end = Offset(toBounds.left - effMargin, tc.dy);
      startNormal = const Offset(1, 0);
      endNormal = const Offset(-1, 0);
    } else {
      final gap = fromBounds.left - toBounds.right;
      final effMargin = gap > 2 * margin ? margin : math.max(0.0, gap * 0.25);
      start = Offset(fromBounds.left - effMargin, fc.dy);
      end = Offset(toBounds.right + effMargin, tc.dy);
      startNormal = const Offset(-1, 0);
      endNormal = const Offset(1, 0);
    }
  } else {
    if (dy >= 0) {
      final gap = toBounds.top - fromBounds.bottom;
      final effMargin = gap > 2 * margin ? margin : math.max(0.0, gap * 0.25);
      start = Offset(fc.dx, fromBounds.bottom + effMargin);
      end = Offset(tc.dx, toBounds.top - effMargin);
      startNormal = const Offset(0, 1);
      endNormal = const Offset(0, -1);
    } else {
      final gap = fromBounds.top - toBounds.bottom;
      final effMargin = gap > 2 * margin ? margin : math.max(0.0, gap * 0.25);
      start = Offset(fc.dx, fromBounds.top - effMargin);
      end = Offset(tc.dx, toBounds.bottom + effMargin);
      startNormal = const Offset(0, -1);
      endNormal = const Offset(0, 1);
    }
  }

  final rawDelta = end - start;
  final dist = rawDelta.distance;
  if (!dist.isFinite || dist < 4.0) {
    return [StrokePoint(fc, 0.5), StrokePoint(tc, 0.5)];
  }
  // If overlapping cards caused start/end to invert relative to normal, fall
  // back to direct center-to-center routing to avoid a backward S-loop.
  final inverted =
      (rawDelta.dx * startNormal.dx + rawDelta.dy * startNormal.dy) < 0;
  final effStart = inverted ? fc : start;
  final effEnd = inverted ? tc : end;
  final effDist = (effEnd - effStart).distance;
  if (!effDist.isFinite || effDist < 4.0) {
    return [StrokePoint(fc, 0.5), StrokePoint(tc, 0.5)];
  }
  final tension = inverted
      ? 0.0
      : (effDist * 0.36).clamp(math.min(22.0, effDist * 0.45), 110.0).toDouble();
  final c1 = effStart + startNormal * tension;
  final c2 = effEnd + endNormal * tension;

  const segments = 20;
  final pts = <StrokePoint>[];
  for (var i = 0; i <= segments; i++) {
    final t = i / segments;
    final mt = 1.0 - t;
    final x = mt * mt * mt * effStart.dx +
        3 * mt * mt * t * c1.dx +
        3 * mt * t * t * c2.dx +
        t * t * t * effEnd.dx;
    final y = mt * mt * mt * effStart.dy +
        3 * mt * mt * t * c1.dy +
        3 * mt * t * t * c2.dy +
        t * t * t * effEnd.dy;
    pts.add(StrokePoint(Offset(x, y), 0.52));
  }

  // Compute arrival tangent at the tip (t -> 1) for a crisp arrowhead barb.
  final prev = pts[pts.length - 2].offset;
  final angle = math.atan2(effEnd.dy - prev.dy, effEnd.dx - prev.dx);
  final headLen = (effDist * 0.16).clamp(8.5, 13.0).toDouble();
  const spread = 0.48; // ~27.5 degrees
  final leftWing = Offset(
    effEnd.dx - headLen * math.cos(angle - spread),
    effEnd.dy - headLen * math.sin(angle - spread),
  );
  final rightWing = Offset(
    effEnd.dx - headLen * math.cos(angle + spread),
    effEnd.dy - headLen * math.sin(angle + spread),
  );
  // Continuous polyline arrowhead (tip -> leftWing -> tip -> rightWing).
  pts
    ..add(StrokePoint(leftWing, 0.48))
    ..add(StrokePoint(effEnd, 0.55))
    ..add(StrokePoint(rightWing, 0.48));
  return List.unmodifiable(pts);
}

/// Computes the world-space axis-aligned bounding box of [element], taking
/// rotation (in degrees) into account for [TextElement] and [ImageElement].
Rect connectorElementBounds(CanvasElement element) {
  final raw = element.bounds;
  final double rotDeg = switch (element) {
    TextElement() => element.rotation,
    ImageElement() => element.rotation,
    _ => 0.0,
  };
  if (rotDeg.abs() < 1e-3) return raw;
  final rad = rotDeg * math.pi / 180.0;
  final cos = math.cos(rad);
  final sin = math.sin(rad);
  final c = raw.center;
  final corners = [raw.topLeft, raw.topRight, raw.bottomRight, raw.bottomLeft];
  var minX = double.infinity;
  var minY = double.infinity;
  var maxX = -double.infinity;
  var maxY = -double.infinity;
  for (final pt in corners) {
    final dx = pt.dx - c.dx;
    final dy = pt.dy - c.dy;
    final rx = c.dx + dx * cos - dy * sin;
    final ry = c.dy + dx * sin + dy * cos;
    if (rx < minX) minX = rx;
    if (ry < minY) minY = ry;
    if (rx > maxX) maxX = rx;
    if (ry > maxY) maxY = ry;
  }
  return Rect.fromLTRB(minX, minY, maxX, maxY);
}

/// Formats a linked study-board excerpt card embedding a clickable Sprint 17
/// `[[SourceTitle#pN]]` deep-link pill above the quoted passage.
String formatStudyBoardExcerptMarkdown({
  required String sourceTitle,
  required int sourcePageIndex,
  required String excerpt,
  bool isInfiniteSource = false,
}) {
  final link = formatPageWikiLink(
    sourceTitle,
    sourcePageIndex,
    isInfinite: isInfiniteSource,
  );
  final cleanExcerpt = excerpt.trim();
  final quoted = cleanExcerpt
      .split('\n')
      .map((line) => '> ${line.trimRight()}')
      .join('\n');
  if (link.isEmpty) return quoted;
  return '$link\n\n$quoted';
}

/// Picks a clean, non-overlapping masonry grid slot on [page] for a new
/// Study Board excerpt card so consecutive pins stay neatly organized.
Offset computeNextStudyBoardCardOrigin(
  PageModel page, {
  required double cardWidth,
  required double cardHeight,
  double originX = 48.0,
  double originY = 48.0,
  double gap = 28.0,
  int columns = 3,
}) {
  final existing = <Rect>[];
  for (final layer in page.layers) {
    if (!layer.visible) continue;
    for (final el in layer.elements) {
      if (el is TextElement || el is ImageElement || el is AttachmentElement) {
        existing.add(connectorElementBounds(el));
      }
    }
  }
  if (existing.isEmpty) return Offset(originX, originY);

  final colStep = cardWidth + gap;
  final colBottoms = List<double>.filled(columns, originY);
  for (final rect in existing) {
    for (var c = 0; c < columns; c++) {
      final colLeft = originX + c * colStep;
      final colRight = colLeft + cardWidth;
      final overlapsX = rect.right > colLeft - gap * 0.4 &&
          rect.left < colRight + gap * 0.4;
      if (overlapsX && rect.bottom + gap > colBottoms[c]) {
        colBottoms[c] = rect.bottom + gap;
      }
    }
  }
  var bestCol = 0;
  for (var c = 1; c < columns; c++) {
    if (colBottoms[c] < colBottoms[bestCol]) {
      bestCol = c;
    }
  }
  return Offset(originX + bestCol * colStep, colBottoms[bestCol]);
}

/// Sorts [cards] topologically following directed [connectors] (breaking ties
/// by natural top-to-bottom, left-to-right reading order) and synthesizes them
/// into a clean Markdown outline preserving all `[[Title#pN]]` citations.
String synthesizeCardsToMarkdown(
  List<TextElement> cards,
  List<StrokeElement> connectors,
) {
  if (cards.isEmpty) return '';
  final byId = {for (final c in cards) c.id: c};
  int readingOrder(TextElement a, TextElement b) {
    final rowCmp = (a.y ~/ 48).compareTo(b.y ~/ 48);
    if (rowCmp != 0) return rowCmp;
    final xCmp = a.x.compareTo(b.x);
    if (xCmp != 0) return xCmp;
    return a.id.compareTo(b.id);
  }

  final indegree = <String, int>{for (final c in cards) c.id: 0};
  final outgoing = <String, List<String>>{for (final c in cards) c.id: []};
  final seenEdges = <String>{};
  for (final conn in connectors) {
    if (!conn.isConnector) continue;
    final from = conn.fromElementId!;
    final to = conn.toElementId!;
    if (from == to || !byId.containsKey(from) || !byId.containsKey(to)) {
      continue;
    }
    if (seenEdges.add('$from->$to')) {
      outgoing[from]!.add(to);
      indegree[to] = (indegree[to] ?? 0) + 1;
    }
  }

  // Kahn's topological sort with deterministic reading-order tie-breaking.
  final ready = <TextElement>[
    for (final c in cards)
      if ((indegree[c.id] ?? 0) == 0) c,
  ]..sort(readingOrder);

  final ordered = <TextElement>[];
  final placed = <String>{};
  while (ready.isNotEmpty) {
    final current = ready.removeAt(0);
    if (!placed.add(current.id)) continue;
    ordered.add(current);
    final nextIds = outgoing[current.id] ?? const [];
    for (final nextId in nextIds) {
      final rem = (indegree[nextId] ?? 1) - 1;
      indegree[nextId] = rem;
      if (rem == 0 && !placed.contains(nextId)) {
        ready.add(byId[nextId]!);
        ready.sort(readingOrder);
      }
    }
  }

  // Append any remaining cards involved in cycles in deterministic reading order.
  if (ordered.length < cards.length) {
    final rest = [
      for (final c in cards)
        if (!placed.contains(c.id)) c,
    ]..sort(readingOrder);
    ordered.addAll(rest);
  }

  final sections = <String>[];
  for (final card in ordered) {
    final md = card.markdown.trim();
    if (md.isEmpty) continue;
    sections.add(md);
  }
  return sections.join('\n\n---\n\n');
}

/// Extracts a clean `(front, back)` flashcard pair from a Study Board [card],
/// gracefully handling `[[Title#pN]]` excerpt cards, headings, and plain notes.
({String front, String back})? extractFlashcardPairFromTextCard(
  TextElement card,
) {
  final raw = card.markdown.trim();
  if (raw.isEmpty) return null;
  final lines = raw
      .split('\n')
      .map((l) => l.trim())
      .where((l) => l.isNotEmpty)
      .toList();
  if (lines.isEmpty) return null;

  String stripQuote(String line) =>
      line.replaceFirst(RegExp(r'^>+\s*'), '').trim();
  String stripHeading(String line) =>
      line.replaceFirst(RegExp(r'^#{1,6}\s*'), '').trim();

  // Case 1: Linked excerpt card starting with a single [[Title#pN]] + quoted body.
  final first = lines.first;
  if (first.startsWith('[[') && first.endsWith(']]') && lines.length >= 2) {
    final inner = first.substring(2, first.length - 2);
    if (!inner.contains(']]') && !inner.contains('[[')) {
      final bar = inner.indexOf('|');
      final target = (bar >= 0 ? inner.substring(0, bar) : inner).trim();
      final label = formatWikiLinkDisplayLabel(target);
      final bodyLines = lines
          .sublist(1)
          .map(stripQuote)
          .where((l) => l.isNotEmpty)
          .toList();
      if (bodyLines.isEmpty) return null;
      final front = label.isNotEmpty ? label : bodyLines.first;
      final back = bodyLines.join('\n');
      return (front: front, back: back);
    }
  }

  // Case 2: Multi-line note/heading card -> first line as prompt, rest as answer.
  if (lines.length >= 2) {
    final front = stripHeading(stripQuote(lines.first));
    final back = lines.sublist(1).map(stripQuote).join('\n').trim();
    if (front.isNotEmpty && back.isNotEmpty) {
      return (front: front, back: back);
    }
  }

  // Case 3: Single-line card -> use as both recall prompt and answer.
  final single = stripHeading(stripQuote(lines.first));
  if (single.isEmpty) return null;
  return (front: single, back: single);
}

/// Deterministic spatial sort helper for connecting selected cards left-to-right,
/// top-to-bottom.
List<CanvasElement> sortCardsInReadingOrder(Iterable<CanvasElement> elements) {
  final list = List<CanvasElement>.of(elements);
  list.sort((a, b) {
    final ab = connectorElementBounds(a);
    final bb = connectorElementBounds(b);
    final rowCmp = (ab.top ~/ 48).compareTo(bb.top ~/ 48);
    if (rowCmp != 0) return rowCmp;
    final xCmp = ab.left.compareTo(bb.left);
    if (xCmp != 0) return xCmp;
    return a.id.compareTo(b.id);
  });
  return list;
}
