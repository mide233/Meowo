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
  bool forceHorizontal = false,
}) {
  final fc = fromBounds.center;
  final tc = toBounds.center;
  final dx = tc.dx - fc.dx;
  final dy = tc.dy - fc.dy;
  final horizontal = forceHorizontal || dx.abs() >= dy.abs();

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
    AttachmentElement() => element.rotation,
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

/// Detects tightly docked `(ImageElement, caption TextElement)` visual excerpt
/// pairs so Auto-Arrange keeps each caption attached below its image and
/// Connect never draws a self-arrow from a clipped figure to its own caption.
///
/// Returns a map from `caption.id -> image.id`.
Map<String, String> detectVisualExcerptCaptionPairs(
  Iterable<CanvasElement> elements,
  Iterable<StrokeElement> connectors,
) {
  final images = <ImageElement>[];
  final texts = <TextElement>[];
  final connectedIds = <String>{};
  for (final c in connectors) {
    if (c.isConnector) {
      connectedIds.add(c.fromElementId!);
      connectedIds.add(c.toElementId!);
    }
  }
  for (final el in elements) {
    if (el is ImageElement) {
      images.add(el);
    } else if (el is TextElement) {
      texts.add(el);
    }
  }
  if (images.isEmpty || texts.isEmpty) return const {};

  final pairs = <String, String>{};
  final usedImages = <String>{};
  for (final txt in texts) {
    if (connectedIds.contains(txt.id)) continue;
    final md = txt.markdown.trim();
    if (!md.startsWith('[[') || !md.endsWith(']]') || md.contains('\n')) {
      continue;
    }
    final tb = connectorElementBounds(txt);
    ImageElement? bestImg;
    var bestGap = 22.0;
    for (final img in images) {
      if (usedImages.contains(img.id)) continue;
      final ib = connectorElementBounds(img);
      final verticalGap = tb.top - ib.bottom;
      final leftDelta = (tb.left - ib.left).abs();
      if (verticalGap >= -2.0 &&
          verticalGap <= bestGap &&
          leftDelta <= 10.0) {
        bestGap = verticalGap;
        bestImg = img;
      }
    }
    if (bestImg != null) {
      pairs[txt.id] = bestImg.id;
      usedImages.add(bestImg.id);
    }
  }
  return pairs;
}

class _LayoutUnit {
  _LayoutUnit({
    required this.id,
    required this.memberIds,
    required this.bounds,
  });

  final String id;
  final List<String> memberIds;
  final Rect bounds;
}

/// Computes per-element translation deltas to neatly auto-arrange [cards]:
/// - Tightly docked visual excerpt `(ImageElement, [[Book#pN]] caption)` pairs
///   move as ONE cohesive unit (never ripping captions off their figures).
/// - When directed [connectors] exist among units, computes a clean layered
///   Mindmap / DAG layout (left-to-right topological columns, vertically
///   centered around the tallest column; degree-0 isolated cards sit neatly
///   below the DAG).
/// - Otherwise computes a crisp non-overlapping masonry grid anchored to the
///   selection's original top-left corner.
/// - When [pageBounds] is provided (paged notes), caps columns and shifts/clamps
///   units cleanly inside [pageBounds] so nothing clips off-page.
Map<String, Offset> computeAutoArrangeDeltas(
  List<CanvasElement> cards,
  List<StrokeElement> connectors, {
  double colGap = 64.0,
  double rowGap = 28.0,
  Rect? pageBounds,
}) {
  if (cards.length < 2) return const {};
  final captionToImage = detectVisualExcerptCaptionPairs(cards, connectors);
  final imageToCaption = <String, String>{
    for (final e in captionToImage.entries) e.value: e.key,
  };
  final byElementId = {for (final c in cards) c.id: c};

  final units = <_LayoutUnit>[];
  final elementToUnitId = <String, String>{};
  for (final c in cards) {
    if (captionToImage.containsKey(c.id)) continue;
    var b = connectorElementBounds(c);
    final members = <String>[c.id];
    final capId = imageToCaption[c.id];
    if (capId != null && byElementId.containsKey(capId)) {
      b = b.expandToInclude(connectorElementBounds(byElementId[capId]!));
      members.add(capId);
    }
    units.add(_LayoutUnit(id: c.id, memberIds: members, bounds: b));
    for (final mid in members) {
      elementToUnitId[mid] = c.id;
    }
  }
  if (units.length < 2) return const {};

  int unitReadingOrder(_LayoutUnit a, _LayoutUnit b) {
    final rowCmp = (a.bounds.top ~/ 48).compareTo(b.bounds.top ~/ 48);
    if (rowCmp != 0) return rowCmp;
    final xCmp = a.bounds.left.compareTo(b.bounds.left);
    if (xCmp != 0) return xCmp;
    return a.id.compareTo(b.id);
  }

  var anchorX = double.infinity;
  var anchorY = double.infinity;
  for (final u in units) {
    if (u.bounds.left < anchorX) anchorX = u.bounds.left;
    if (u.bounds.top < anchorY) anchorY = u.bounds.top;
  }
  if (!anchorX.isFinite || !anchorY.isFinite) return const {};
  if (pageBounds != null) {
    anchorX = anchorX.clamp(pageBounds.left, pageBounds.right).toDouble();
    anchorY = anchorY.clamp(pageBounds.top, pageBounds.bottom).toDouble();
  }

  final unitById = {for (final u in units) u.id: u};
  final indegree = <String, int>{for (final u in units) u.id: 0};
  final outdegree = <String, int>{for (final u in units) u.id: 0};
  final outgoing = <String, List<String>>{for (final u in units) u.id: []};
  final seenEdges = <String>{};
  var edgeCount = 0;
  for (final conn in connectors) {
    if (!conn.isConnector) continue;
    final fromU = elementToUnitId[conn.fromElementId!];
    final toU = elementToUnitId[conn.toElementId!];
    if (fromU == null || toU == null || fromU == toU) continue;
    if (seenEdges.add('$fromU->$toU')) {
      outgoing[fromU]!.add(toU);
      indegree[toU] = (indegree[toU] ?? 0) + 1;
      outdegree[fromU] = (outdegree[fromU] ?? 0) + 1;
      edgeCount++;
    }
  }

  final targetTopLeftByUnit = <String, Offset>{};
  if (edgeCount > 0) {
    // Separate connected DAG units from isolated degree-0 units so isolated
    // cards never clutter the root column.
    final connectedUnits = <_LayoutUnit>[];
    final isolatedUnits = <_LayoutUnit>[];
    for (final u in units) {
      if ((indegree[u.id] ?? 0) > 0 || (outdegree[u.id] ?? 0) > 0) {
        connectedUnits.add(u);
      } else {
        isolatedUnits.add(u);
      }
    }

    final levelById = <String, int>{};
    final ready = [
      for (final u in connectedUnits)
        if ((indegree[u.id] ?? 0) == 0) u,
    ]..sort(unitReadingOrder);
    final queue = <_LayoutUnit>[...ready];
    for (final u in ready) {
      levelById[u.id] = 0;
    }
    final visited = <String>{};
    while (queue.isNotEmpty) {
      final cur = queue.removeAt(0);
      if (!visited.add(cur.id)) continue;
      final curLevel = levelById[cur.id] ?? 0;
      for (final nextId in outgoing[cur.id] ?? const <String>[]) {
        final proposed = curLevel + 1;
        if ((levelById[nextId] ?? -1) < proposed) {
          levelById[nextId] = proposed;
        }
        final rem = (indegree[nextId] ?? 1) - 1;
        indegree[nextId] = rem;
        if (rem == 0 && !visited.contains(nextId)) {
          queue.add(unitById[nextId]!);
        }
      }
    }
    var maxLevel = 0;
    for (final lvl in levelById.values) {
      if (lvl > maxLevel) maxLevel = lvl;
    }
    final remainingCycle = [
      for (final u in connectedUnits)
        if (!levelById.containsKey(u.id)) u,
    ]..sort(unitReadingOrder);
    for (var i = 0; i < remainingCycle.length; i++) {
      // Spread pure cycles horizontally across distinct levels instead of collapsing.
      levelById[remainingCycle[i].id] = visited.isEmpty ? i : maxLevel + 1;
    }

    final columns = <int, List<_LayoutUnit>>{};
    for (final u in (List<_LayoutUnit>.of(connectedUnits)..sort(unitReadingOrder))) {
      final lvl = levelById[u.id] ?? 0;
      (columns[lvl] ??= []).add(u);
    }
    final sortedLevels = columns.keys.toList()..sort();
    final colHeights = <int, double>{};
    final colWidths = <int, double>{};
    var maxColHeight = 0.0;
    for (final lvl in sortedLevels) {
      final colUnits = columns[lvl]!;
      var w = 0.0;
      var h = 0.0;
      for (var i = 0; i < colUnits.length; i++) {
        final b = colUnits[i].bounds;
        if (b.width > w) w = b.width;
        h += b.height + (i > 0 ? rowGap : 0.0);
      }
      colWidths[lvl] = w;
      colHeights[lvl] = h;
      if (h > maxColHeight) maxColHeight = h;
    }

    var curX = anchorX;
    for (final lvl in sortedLevels) {
      final colUnits = columns[lvl]!;
      var curY = anchorY + (maxColHeight - colHeights[lvl]!) * 0.5;
      for (final u in colUnits) {
        targetTopLeftByUnit[u.id] = Offset(curX, curY);
        curY += u.bounds.height + rowGap;
      }
      curX += colWidths[lvl]! + colGap;
    }

    // Lay out any isolated degree-0 cards neatly in a row below the DAG.
    if (isolatedUnits.isNotEmpty) {
      isolatedUnits.sort(unitReadingOrder);
      var isoX = anchorX;
      final isoY = anchorY + maxColHeight + rowGap * 1.5;
      for (final u in isolatedUnits) {
        targetTopLeftByUnit[u.id] = Offset(isoX, isoY);
        isoX += u.bounds.width + rowGap;
      }
    }
  } else {
    final ordered = List<_LayoutUnit>.of(units)..sort(unitReadingOrder);
    var colCount = math.min(3, math.max(2, math.sqrt(ordered.length).ceil()));
    if (pageBounds != null) {
      final maxCardW = ordered.fold<double>(
        0.0,
        (acc, u) => math.max(acc, u.bounds.width),
      );
      final fittingCols = ((pageBounds.width + rowGap) / math.max(1.0, maxCardW + rowGap)).floor();
      colCount = fittingCols.clamp(1, colCount);
    }
    final colWidths = List<double>.filled(colCount, 0.0);
    for (var i = 0; i < ordered.length; i++) {
      final c = i % colCount;
      final w = ordered[i].bounds.width;
      if (w > colWidths[c]) colWidths[c] = w;
    }
    final colX = List<double>.filled(colCount, anchorX);
    for (var c = 1; c < colCount; c++) {
      colX[c] = colX[c - 1] + colWidths[c - 1] + rowGap;
    }
    final colY = List<double>.filled(colCount, anchorY);
    for (final u in ordered) {
      var bestCol = 0;
      for (var c = 1; c < colCount; c++) {
        if (colY[c] < colY[bestCol]) bestCol = c;
      }
      targetTopLeftByUnit[u.id] = Offset(colX[bestCol], colY[bestCol]);
      colY[bestCol] += u.bounds.height + rowGap;
    }
  }

  // On paged notes, shift the arranged group back inside pageBounds and clamp
  // individual units so no card is clipped outside the page.
  if (pageBounds != null && targetTopLeftByUnit.isNotEmpty) {
    var maxRight = -double.infinity;
    var maxBottom = -double.infinity;
    for (final u in units) {
      final tl = targetTopLeftByUnit[u.id]!;
      maxRight = math.max(maxRight, tl.dx + u.bounds.width);
      maxBottom = math.max(maxBottom, tl.dy + u.bounds.height);
    }
    final shiftX = maxRight > pageBounds.right
        ? -(maxRight - pageBounds.right)
        : 0.0;
    final shiftY = maxBottom > pageBounds.bottom
        ? -(maxBottom - pageBounds.bottom)
        : 0.0;
    for (final u in units) {
      final tl = targetTopLeftByUnit[u.id]!;
      final maxX = math.max(pageBounds.left, pageBounds.right - u.bounds.width);
      final maxY = math.max(pageBounds.top, pageBounds.bottom - u.bounds.height);
      targetTopLeftByUnit[u.id] = Offset(
        (tl.dx + shiftX).clamp(pageBounds.left, maxX).toDouble(),
        (tl.dy + shiftY).clamp(pageBounds.top, maxY).toDouble(),
      );
    }
  }

  final deltas = <String, Offset>{};
  for (final u in units) {
    final targetTopLeft = targetTopLeftByUnit[u.id];
    if (targetTopLeft == null) continue;
    final delta = Offset(
      targetTopLeft.dx - u.bounds.left,
      targetTopLeft.dy - u.bounds.top,
    );
    if (delta.distanceSquared > 0.25) {
      for (final memberId in u.memberIds) {
        deltas[memberId] = delta;
      }
    }
  }
  return deltas;
}
