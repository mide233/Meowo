import 'package:flutter/material.dart';

import '../../core/models.dart';

/// Highlight quad emitted by book search for rendering in both paged and
/// continuous-scroll live overlays.
class ReaderSearchHighlight {
  const ReaderSearchHighlight({required this.quad, required this.active});

  final TextQuad quad;
  final bool active;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReaderSearchHighlight &&
          quad == other.quad &&
          active == other.active;

  @override
  int get hashCode => Object.hash(quad, active);
}

/// Collects search highlight quads for the page at [sourceIndex], marking
/// the match at [activeMatchIndex] as active.
List<ReaderSearchHighlight> collectSearchHighlights(
  BookSearchResult? result, {
  required int? sourceIndex,
  required int activeMatchIndex,
}) {
  if (result == null || sourceIndex == null) return const [];
  final highlights = <ReaderSearchHighlight>[];
  for (var i = 0; i < result.matches.length; i++) {
    final match = result.matches[i];
    if (match.pageIndex != sourceIndex) continue;
    final isActive = i == activeMatchIndex;
    for (final quad in match.quads) {
      highlights.add(ReaderSearchHighlight(quad: quad, active: isActive));
    }
  }
  return highlights.isEmpty ? const [] : highlights;
}

Path readerQuadPath(TextQuad quad) {
  return Path()
    ..moveTo(quad.ul.dx, quad.ul.dy)
    ..lineTo(quad.ur.dx, quad.ur.dy)
    ..lineTo(quad.lr.dx, quad.lr.dy)
    ..lineTo(quad.ll.dx, quad.ll.dy)
    ..close();
}

void paintReaderSearchHighlights(
  Canvas canvas,
  List<ReaderSearchHighlight> highlights, {
  required double scale,
}) {
  if (highlights.isEmpty || scale <= 0 || !scale.isFinite) return;
  final normalPaint = Paint()
    ..color = const Color(0xFFFFD54F).withValues(alpha: 0.42);
  final activePaint = Paint()
    ..color = const Color(0xFFFFA000).withValues(alpha: 0.58);
  final borderPaint = Paint()
    ..color = const Color(0xFFB4692A)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.3 / scale;
  for (final highlight in highlights) {
    final path = readerQuadPath(highlight.quad);
    canvas.drawPath(path, highlight.active ? activePaint : normalPaint);
    if (highlight.active) canvas.drawPath(path, borderPaint);
  }
}

void paintReaderLinkOverlays(
  Canvas canvas,
  List<BookLink> bookLinks, {
  required double scale,
  required bool showLinkOverlays,
}) {
  if (!showLinkOverlays || bookLinks.isEmpty || scale <= 0 || !scale.isFinite) {
    return;
  }
  final fill = Paint()
    ..color = const Color(0xFF275D8C).withValues(alpha: 0.06);
  final stroke = Paint()
    ..color = const Color(0xFF275D8C).withValues(alpha: 0.32)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.0 / scale;
  for (final link in bookLinks) {
    if (link.rect.isEmpty || !link.rect.isFinite) continue;
    final rrect = RRect.fromRectAndRadius(
      link.rect,
      Radius.circular(2 / scale),
    );
    canvas.drawRRect(rrect, fill);
    canvas.drawRRect(rrect, stroke);
  }
}

const double kReaderHandleRadiusPx = 7.5;
const double kReaderHandleDropPx = 10.0;
const double kReaderHandleSideOffsetPx = 6.0;

/// Computes the visual centers of the start and end selection handle circles
/// in page coordinates, offset slightly outward and below the baseline anchors
/// so the user's fingertip never covers the glyph being selected.
({Offset startCenter, Offset endCenter}) readerSelectionHandleCenters({
  required Offset startAnchor,
  required Offset endAnchor,
  required double scale,
}) {
  final safeScale = scale > 0.01 && scale.isFinite ? scale : 1.0;
  final side = kReaderHandleSideOffsetPx / safeScale;
  final drop = kReaderHandleDropPx / safeScale;
  return (
    startCenter: Offset(startAnchor.dx - side, startAnchor.dy + drop),
    endCenter: Offset(endAnchor.dx + side, endAnchor.dy + drop),
  );
}

void paintReaderTextSelection(
  Canvas canvas,
  List<TextQuad> quads, {
  required double scale,
  Offset? startHandle,
  Offset? endHandle,
}) {
  if (quads.isEmpty || scale <= 0 || !scale.isFinite) return;
  const accent = Color(0xFF275D8C);
  final fill = Paint()..color = accent.withValues(alpha: 0.26);
  for (final quad in quads) {
    canvas.drawPath(readerQuadPath(quad), fill);
  }
  final startBottom = quads.first.ll;
  final startTop = quads.first.ul;
  final endBottom = quads.last.lr;
  final endTop = quads.last.ur;
  final centers = readerSelectionHandleCenters(
    startAnchor: startBottom,
    endAnchor: endBottom,
    scale: scale,
  );
  final stemPaint = Paint()
    ..color = accent
    ..strokeWidth = 2.0 / scale
    ..strokeCap = StrokeCap.round;
  canvas.drawLine(startTop, startBottom, stemPaint);
  canvas.drawLine(startBottom, centers.startCenter, stemPaint);
  canvas.drawLine(endTop, endBottom, stemPaint);
  canvas.drawLine(endBottom, centers.endCenter, stemPaint);

  final radius = kReaderHandleRadiusPx / scale;
  final handleFill = Paint()..color = accent;
  final handleBorder = Paint()
    ..color = const Color(0xFFFFFCF5)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.4 / scale;
  for (final point in [centers.startCenter, centers.endCenter]) {
    canvas.drawCircle(point, radius, handleFill);
    canvas.drawCircle(point, radius, handleBorder);
  }
}
