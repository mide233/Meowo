import 'dart:collection';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../../core/models.dart';
import '../../ui/theme.dart';
import 'book_raster.dart';
import 'ink_geometry.dart';
import 'ink_ribbon.dart';
import 'markdown_text.dart';

export 'markdown_text.dart' show plainTextFromMarkdown;

/// Common scene identity fields shared by canvas tiles, reader pages and spreads.
abstract class PageSceneKey {
  PageSceneKey({
    required this.kind,
    required this.paper,
    required this.brushes,
    required this.page,
    required this.raster,
    required this.rasterTile,
    required this.imageTokens,
    required this.readingTheme,
    required this.paperTone,
  });

  final DocumentKind kind;
  final PaperSpec paper;
  final BrushSettings brushes;
  final PageModel page;
  final BookRasterPage? raster;
  final BookRasterTile? rasterTile;
  final List<String> imageTokens;
  final ReadingTheme readingTheme;
  final PaperTone paperTone;

  bool baseEquals(PageSceneKey other) {
    return kind == other.kind &&
        readingTheme == other.readingTheme &&
        paperTone == other.paperTone &&
        identical(paper, other.paper) &&
        identical(brushes, other.brushes) &&
        identical(page, other.page) &&
        identical(raster, other.raster) &&
        identical(rasterTile, other.rasterTile) &&
        listEquals(imageTokens, other.imageTokens);
  }

  int get baseHash => Object.hash(
    kind,
    identityHashCode(paper),
    identityHashCode(brushes),
    identityHashCode(page),
    identityHashCode(raster),
    identityHashCode(rasterTile),
    Object.hashAll(imageTokens),
    readingTheme,
    paperTone,
  );
}

double _positiveModulo(double value, double modulus) {
  final result = value % modulus;
  return result < 0 ? result + modulus : result;
}

/// Paints the paper base and pattern in page-local coordinates.
///
/// [worldOffset] anchors the pattern when painting a cropped region of an
/// infinite canvas; for ordinary pages it is zero.
void paintPaperBackground(
  Canvas canvas,
  Rect rect,
  PageBackground background, {
  Offset worldOffset = Offset.zero,
  PaperTone paperTone = PaperTone.paper,
}) {
  canvas.drawRect(rect, Paint()..color = paperTone.fillColor);
  if (background == PageBackground.blank) return;
  final linePaint = Paint()
    ..color = paperTone.lineColor.withValues(
      alpha: paperTone.isDark ? 0.36 : 0.42,
    )
    ..strokeWidth = 0.7;

  if (background == PageBackground.ruled) {
    const spacing = 28.0;
    final first = spacing - _positiveModulo(worldOffset.dy, spacing);
    final coords = <double>[];
    for (double y = first; y < rect.height; y += spacing) {
      final py = rect.top + y;
      coords
        ..add(rect.left)
        ..add(py)
        ..add(rect.right)
        ..add(py);
    }
    if (coords.isNotEmpty) {
      canvas.drawRawPoints(
        ui.PointMode.lines,
        Float32List.fromList(coords),
        linePaint,
      );
    }
    return;
  }
  if (background == PageBackground.grid) {
    const spacing = 24.0;
    final firstY = spacing - _positiveModulo(worldOffset.dy, spacing);
    final firstX = spacing - _positiveModulo(worldOffset.dx, spacing);
    final coords = <double>[];
    for (double y = firstY; y < rect.height; y += spacing) {
      final py = rect.top + y;
      coords
        ..add(rect.left)
        ..add(py)
        ..add(rect.right)
        ..add(py);
    }
    for (double x = firstX; x < rect.width; x += spacing) {
      final px = rect.left + x;
      coords
        ..add(px)
        ..add(rect.top)
        ..add(px)
        ..add(rect.bottom);
    }
    if (coords.isNotEmpty) {
      canvas.drawRawPoints(
        ui.PointMode.lines,
        Float32List.fromList(coords),
        linePaint,
      );
    }
    return;
  }
  if (background == PageBackground.cornell) {
    final headerBottom = rect.top + math.min(72.0, rect.height * 0.11);
    final summaryTop = rect.bottom - math.min(120.0, rect.height * 0.16);
    final cueX = rect.left + math.min(180.0, rect.width * 0.28);
    final dividerPaint = Paint()
      ..color = AppColors.accent.withValues(alpha: 0.45)
      ..strokeWidth = 1.2;
    canvas.drawRect(
      Rect.fromLTRB(rect.left, rect.top, rect.right, headerBottom),
      Paint()..color = AppColors.ruledLine.withValues(alpha: 0.10),
    );
    canvas.drawRawPoints(
      ui.PointMode.lines,
      Float32List.fromList([
        rect.left, headerBottom, rect.right, headerBottom,
        rect.left, summaryTop, rect.right, summaryTop,
        cueX, headerBottom, cueX, summaryTop,
      ]),
      dividerPaint,
    );
    const spacing = 26.0;
    final coords = <double>[];
    for (double y = headerBottom + spacing; y < summaryTop - 4; y += spacing) {
      coords
        ..add(cueX + 10)
        ..add(y)
        ..add(rect.right - 16)
        ..add(y);
    }
    for (double y = summaryTop + spacing; y < rect.bottom - 10; y += spacing) {
      coords
        ..add(rect.left + 16)
        ..add(y)
        ..add(rect.right - 16)
        ..add(y);
    }
    if (coords.isNotEmpty) {
      canvas.drawRawPoints(
        ui.PointMode.lines,
        Float32List.fromList(coords),
        linePaint,
      );
    }
    return;
  }
  if (background == PageBackground.todo) {
    const spacing = 30.0;
    final boxPaint = Paint()
      ..color = AppColors.accent.withValues(alpha: 0.55)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    final first = spacing - _positiveModulo(worldOffset.dy, spacing);
    final coords = <double>[];
    final boxes = Path();
    for (double y = first; y < rect.height - 12; y += spacing) {
      final lineY = rect.top + y;
      coords
        ..add(rect.left + 48)
        ..add(lineY)
        ..add(rect.right - 20)
        ..add(lineY);
      boxes.addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(rect.left + 22, lineY - 14, 13, 13),
          const Radius.circular(2.5),
        ),
      );
    }
    if (coords.isNotEmpty) {
      canvas.drawRawPoints(
        ui.PointMode.lines,
        Float32List.fromList(coords),
        linePaint,
      );
      canvas.drawPath(boxes, boxPaint);
    }
    return;
  }
  if (background == PageBackground.music) {
    final staffPaint = Paint()
      ..color = paperTone.lineColor.withValues(alpha: paperTone.isDark ? 0.50 : 0.65)
      ..strokeWidth = 0.8;
    const lineGap = 6.5;
    const staffBlock = lineGap * 4 + 34.0;
    final marginX = math.min(36.0, rect.width * 0.07);
    final left = rect.left + marginX;
    final right = rect.right - marginX;
    if (right <= left) return;
    final first = 48.0 - _positiveModulo(worldOffset.dy, staffBlock);
    final coords = <double>[];
    for (double top = first; top + lineGap * 4 < rect.height - 20; top += staffBlock) {
      final y0 = rect.top + top;
      final y4 = y0 + lineGap * 4;
      for (var s = 0; s < 5; s++) {
        final y = y0 + s * lineGap;
        coords
          ..add(left)
          ..add(y)
          ..add(right)
          ..add(y);
      }
      coords
        ..add(left)
        ..add(y0)
        ..add(left)
        ..add(y4)
        ..add(right)
        ..add(y0)
        ..add(right)
        ..add(y4);
    }
    if (coords.isNotEmpty) {
      canvas.drawRawPoints(
        ui.PointMode.lines,
        Float32List.fromList(coords),
        staffPaint,
      );
    }
    return;
  }
  if (background == PageBackground.isometric) {
    const step = 28.0;
    const tan30 = 0.5773502691896257;
    final rowStep = 2.0 * step * tan30;
    final isoPaint = Paint()
      ..color = paperTone.lineColor.withValues(alpha: paperTone.isDark ? 0.30 : 0.36)
      ..strokeWidth = 0.65;
    final coords = <double>[];
    final firstX = _positiveModulo(-worldOffset.dx, step);
    for (double x = firstX; x <= rect.width + 0.5; x += step) {
      final px = rect.left + x;
      coords
        ..add(px)
        ..add(rect.top)
        ..add(px)
        ..add(rect.bottom);
    }
    final diagDy = rect.width * tan30;
    // World-anchored +30° diagonals: y_world - x_world * tan30 = k * rowStep.
    final anchorA = -worldOffset.dy + worldOffset.dx * tan30;
    final minA = -diagDy;
    final firstA = minA + _positiveModulo(anchorA - minA, rowStep);
    for (double y = firstA; y <= rect.height + 0.5; y += rowStep) {
      final py = rect.top + y;
      coords
        ..add(rect.left)
        ..add(py)
        ..add(rect.right)
        ..add(py + diagDy);
    }
    // World-anchored -30° diagonals: y_world + x_world * tan30 = k * rowStep.
    final anchorB = -worldOffset.dy - worldOffset.dx * tan30;
    final firstB = _positiveModulo(anchorB, rowStep);
    final maxB = rect.height + diagDy;
    for (double y = firstB; y <= maxB + 0.5; y += rowStep) {
      final py = rect.top + y;
      coords
        ..add(rect.left)
        ..add(py)
        ..add(rect.right)
        ..add(py - diagDy);
    }
    if (coords.isNotEmpty) {
      canvas.save();
      canvas.clipRect(rect);
      canvas.drawRawPoints(
        ui.PointMode.lines,
        Float32List.fromList(coords),
        isoPaint,
      );
      canvas.restore();
    }
    return;
  }
  const spacing = 24.0;
  final firstY = spacing - _positiveModulo(worldOffset.dy, spacing);
  final firstX = spacing - _positiveModulo(worldOffset.dx, spacing);
  final dotPaint = Paint()
    ..color = paperTone.lineColor.withValues(alpha: paperTone.isDark ? 0.45 : 0.55)
    ..strokeCap = StrokeCap.round
    ..strokeWidth = 1.8;
  final coords = <double>[];
  for (double y = firstY; y < rect.height; y += spacing) {
    final py = rect.top + y;
    for (double x = firstX; x < rect.width; x += spacing) {
      coords
        ..add(rect.left + x)
        ..add(py);
    }
  }
  if (coords.isNotEmpty) {
    canvas.drawRawPoints(
      ui.PointMode.points,
      Float32List.fromList(coords),
      dotPaint,
    );
  }
}

Float32List _infiniteBackdropBuf = Float32List(2048);

Float32List _ensureBackdropBuf(int floatsNeeded) {
  if (_infiniteBackdropBuf.length < floatsNeeded) {
    var next = _infiniteBackdropBuf.length * 2;
    while (next < floatsNeeded) {
      next *= 2;
    }
    _infiniteBackdropBuf = Float32List(next);
  }
  return _infiniteBackdropBuf;
}

/// Paints the OneNote-style infinite canvas backdrop in viewport coordinates:
/// - Origin `(originMinX, originMinY)` (default `(0, 0)`) forms a clean top-left
///   sheet corner extending infinitely into the positive 4th quadrant (right &
///   down), with a calm workbench margin outside the top/left edge.
/// - All dot/grid/ruled/isometric patterns render in a single GPU-batched
///   `drawRawPoints` call (reusing a scratch [Float32List] for zero per-frame
///   GC pressure and 120Hz smooth panning/zooming).
void paintInfiniteBackdrop(
  Canvas canvas,
  Size size,
  PageBackground background,
  Offset viewOffset,
  double scale, {
  PaperTone paperTone = PaperTone.paper,
  double originMinX = 0.0,
  double originMinY = 0.0,
}) {
  final screenOriginX = viewOffset.dx + originMinX * scale;
  final screenOriginY = viewOffset.dy + originMinY * scale;
  final sheetLeft = screenOriginX.clamp(0.0, size.width);
  final sheetTop = screenOriginY.clamp(0.0, size.height);
  final hasOuterMargin = sheetLeft > 0.5 || sheetTop > 0.5;

  if (hasOuterMargin) {
    final outerColor = paperTone.isDark
        ? Color.alphaBlend(
            const Color(0x2E000000),
            paperTone.fillColor,
          )
        : Color.alphaBlend(
            const Color(0x0E000000),
            paperTone.fillColor,
          );
    canvas.drawRect(Offset.zero & size, Paint()..color = outerColor);
    if (sheetLeft < size.width && sheetTop < size.height) {
      final sheetRect = Rect.fromLTRB(
        sheetLeft,
        sheetTop,
        size.width,
        size.height,
      );
      canvas.drawRect(sheetRect, Paint()..color = paperTone.fillColor);
    }
  } else {
    canvas.drawRect(Offset.zero & size, Paint()..color = paperTone.fillColor);
  }

  if (background != PageBackground.blank &&
      sheetLeft < size.width &&
      sheetTop < size.height) {
    final spacing =
        (background == PageBackground.ruled ||
                background == PageBackground.isometric)
            ? 28.0
            : 24.0;
    final step = spacing * scale;
    if (step >= 6.0) {
      final fade = ((step - 6.0) / 10.0).clamp(0.0, 1.0);
      final sheetRect = Rect.fromLTRB(
        sheetLeft,
        sheetTop,
        size.width,
        size.height,
      );
      canvas.save();
      canvas.clipRect(sheetRect);

      final firstX =
          sheetLeft + _positiveModulo(viewOffset.dx - sheetLeft, step);
      final firstY =
          sheetTop + _positiveModulo(viewOffset.dy - sheetTop, step);

      if (background == PageBackground.ruled) {
        final countY =
            firstY <= size.height ? ((size.height - firstY) / step).floor() + 1 : 0;
        if (countY > 0) {
          final buf = _ensureBackdropBuf(countY * 4);
          var ptr = 0;
          for (var idx = 0; idx < countY; idx++) {
            final y = firstY + idx * step;
            buf[ptr++] = sheetLeft;
            buf[ptr++] = y;
            buf[ptr++] = size.width;
            buf[ptr++] = y;
          }
          final linePaint = Paint()
            ..color = paperTone.lineColor.withValues(
              alpha: (paperTone.isDark ? 0.36 : 0.42) * fade,
            )
            ..strokeWidth = 0.7;
          canvas.drawRawPoints(
            ui.PointMode.lines,
            Float32List.sublistView(buf, 0, ptr),
            linePaint,
          );
        }
      } else if (background == PageBackground.grid) {
        final countY =
            firstY <= size.height ? ((size.height - firstY) / step).floor() + 1 : 0;
        final countX =
            firstX <= size.width ? ((size.width - firstX) / step).floor() + 1 : 0;
        final totalLines = countY + countX;
        if (totalLines > 0) {
          final buf = _ensureBackdropBuf(totalLines * 4);
          var ptr = 0;
          for (var idx = 0; idx < countY; idx++) {
            final y = firstY + idx * step;
            buf[ptr++] = sheetLeft;
            buf[ptr++] = y;
            buf[ptr++] = size.width;
            buf[ptr++] = y;
          }
          for (var idx = 0; idx < countX; idx++) {
            final x = firstX + idx * step;
            buf[ptr++] = x;
            buf[ptr++] = sheetTop;
            buf[ptr++] = x;
            buf[ptr++] = size.height;
          }
          final linePaint = Paint()
            ..color = paperTone.lineColor.withValues(
              alpha: (paperTone.isDark ? 0.36 : 0.42) * fade,
            )
            ..strokeWidth = 0.7;
          canvas.drawRawPoints(
            ui.PointMode.lines,
            Float32List.sublistView(buf, 0, ptr),
            linePaint,
          );
        }
      } else if (background == PageBackground.isometric) {
        const tan30 = 0.5773502691896257;
        final isoStepX = 28.0 * scale;
        final rowStep = 2.0 * isoStepX * tan30;
        if (isoStepX >= 6.0 && rowStep >= 6.0) {
          final isoFade = ((isoStepX - 6.0) / 10.0).clamp(0.0, 1.0);
          final sheetW = size.width - sheetLeft;
          final spanY = sheetW * tan30;
          final isoFirstX =
              sheetLeft + _positiveModulo(viewOffset.dx - sheetLeft, isoStepX);
          final countX = isoFirstX <= size.width + 0.5
              ? ((size.width + 0.5 - isoFirstX) / isoStepX).floor() + 1
              : 0;

          // World-anchored +30° diagonals: y_screen - x_screen * tan30 ==
          // (viewOffset.dy - viewOffset.dx * tan30) + k * rowStep.
          final anchorA = viewOffset.dy + (sheetLeft - viewOffset.dx) * tan30;
          final minA = sheetTop - spanY;
          final firstA = minA + _positiveModulo(anchorA - minA, rowStep);
          final countA = firstA <= size.height + 0.5
              ? ((size.height + 0.5 - firstA) / rowStep).floor() + 1
              : 0;

          // World-anchored -30° diagonals: y_screen + x_screen * tan30 ==
          // (viewOffset.dy + viewOffset.dx * tan30) + k * rowStep.
          final anchorB = viewOffset.dy - (sheetLeft - viewOffset.dx) * tan30;
          final minB = sheetTop;
          final firstB = minB + _positiveModulo(anchorB - minB, rowStep);
          final maxB = size.height + spanY;
          final countB = firstB <= maxB + 0.5
              ? ((maxB + 0.5 - firstB) / rowStep).floor() + 1
              : 0;

          final totalLines = countX + countA + countB;
          if (totalLines > 0) {
            final buf = _ensureBackdropBuf(totalLines * 4);
            var ptr = 0;
            for (var idx = 0; idx < countX; idx++) {
              final x = isoFirstX + idx * isoStepX;
              buf[ptr++] = x;
              buf[ptr++] = sheetTop;
              buf[ptr++] = x;
              buf[ptr++] = size.height;
            }
            for (var idx = 0; idx < countA; idx++) {
              final y = firstA + idx * rowStep;
              buf[ptr++] = sheetLeft;
              buf[ptr++] = y;
              buf[ptr++] = size.width;
              buf[ptr++] = y + spanY;
            }
            for (var idx = 0; idx < countB; idx++) {
              final y = firstB + idx * rowStep;
              buf[ptr++] = sheetLeft;
              buf[ptr++] = y;
              buf[ptr++] = size.width;
              buf[ptr++] = y - spanY;
            }
            final isoPaint = Paint()
              ..color = paperTone.lineColor.withValues(alpha: 0.36 * isoFade)
              ..strokeWidth = 0.65;
            canvas.drawRawPoints(
              ui.PointMode.lines,
              Float32List.sublistView(buf, 0, ptr),
              isoPaint,
            );
          }
        }
      } else {
        // PageBackground.dotted — 1 GPU batched drawRawPoints call instead of
        // thousands of individual drawCircle calls.
        final countY = ((size.height - firstY) / step).floor() + 1;
        final countX = ((size.width - firstX) / step).floor() + 1;
        if (countX > 0 && countY > 0) {
          final buf = _ensureBackdropBuf(countX * countY * 2);
          var ptr = 0;
          for (double y = firstY; y <= size.height; y += step) {
            for (double x = firstX; x <= size.width; x += step) {
              buf[ptr++] = x;
              buf[ptr++] = y;
            }
          }
          final dotPaint = Paint()
            ..color = paperTone.lineColor.withValues(
              alpha: (paperTone.isDark ? 0.48 : 0.58) * fade,
            )
            ..strokeWidth = (1.8 * math.min(scale, 1.35)).clamp(1.2, 2.4)
            ..strokeCap = StrokeCap.round;
          canvas.drawRawPoints(
            ui.PointMode.points,
            Float32List.sublistView(buf, 0, ptr),
            dotPaint,
          );
        }
      }
      canvas.restore();
    }
  }

  // Crisp subtle hairline along the OneNote top & left paper origin edges.
  if (hasOuterMargin && sheetLeft < size.width && sheetTop < size.height) {
    final edgePaint = Paint()
      ..color = paperTone.lineColor.withValues(
        alpha: paperTone.isDark ? 0.45 : 0.55,
      )
      ..strokeWidth = 1.0;
    if (sheetTop > 0.5) {
      canvas.drawLine(
        Offset(sheetLeft, sheetTop),
        Offset(size.width, sheetTop),
        edgePaint,
      );
    }
    if (sheetLeft > 0.5) {
      canvas.drawLine(
        Offset(sheetLeft, sheetTop),
        Offset(sheetLeft, size.height),
        edgePaint,
      );
    }
  }
}

List<Offset> _normalizeStrokeCurve(List<Offset> curve) {
  if (identical(curve, BrushSettings.defaultCurve)) {
    return BrushSettings.defaultCurve;
  }
  return normalizePressureCurve(curve);
}


void _paintStrokeData(
  Canvas canvas, {
  required int count,
  required List<StrokePoint>? strokePoints,
  required List<Offset>? points,
  required List<double>? pressures,
  required Color color,
  required double width,
  required bool highlighter,
  required double opacity,
  required List<Offset> curve,
  BrushKind brush = BrushKind.ballpoint,
  bool darkSurface = false,
  bool tapeRevealed = false,
  bool useMultiplyHighlighter = true,
}) {
  if (count <= 0 || opacity <= 0 || width <= 0) return;
  final effectiveAlpha = highlighter
      ? (0.38 * opacity).clamp(0.0, 1.0)
      : opacity.clamp(0.0, 1.0);
  if (effectiveAlpha <= 0) return;

  Offset pointAt(int index) =>
      strokePoints != null ? strokePoints[index].offset : points![index];
  double rawPressureAt(int index) {
    if (strokePoints != null) return strokePoints[index].pressure;
    final list = pressures!;
    return list.length > index ? list[index] : 1.0;
  }

  final normalizedCurve = _normalizeStrokeCurve(curve);
  double curvedPressureAt(int index) =>
      applyNormalizedPressureCurve(rawPressureAt(index), normalizedCurve);

  // Dark-surface auto-ink (display-only, never mutates stored stroke color):
  // near-black ink adapts to warm ivory on Slate paper / Dark reading theme.
  final isTape = !highlighter && brush == BrushKind.tape;
  final displayColor =
      (darkSurface && !highlighter && !isTape && color.computeLuminance() < 0.08)
          ? const Color(0xFFECEAE4)
          : color;

  if (count == 1) {
    if (isTape) {
      final r = math.max(12.0, width * 2.6) * 0.5;
      if (tapeRevealed) {
        canvas.drawCircle(
          pointAt(0),
          r,
          Paint()
            ..color = displayColor.withValues(
              alpha: (effectiveAlpha * 0.16).clamp(0.0, 1.0),
            )
            ..style = PaintingStyle.fill,
        );
        canvas.drawCircle(
          pointAt(0),
          r,
          Paint()
            ..color = displayColor.withValues(
              alpha: (effectiveAlpha * 0.65).clamp(0.0, 1.0),
            )
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4,
        );
      } else {
        canvas.drawCircle(
          pointAt(0),
          r,
          Paint()
            ..color = displayColor.withValues(alpha: effectiveAlpha)
            ..style = PaintingStyle.fill,
        );
      }
      return;
    }
    final pressure = curvedPressureAt(0);
    final paint = Paint()
      ..color = displayColor.withValues(alpha: effectiveAlpha)
      ..style = PaintingStyle.fill;
    if (highlighter && !darkSurface && useMultiplyHighlighter) {
      paint.blendMode = BlendMode.multiply;
    }
    canvas.drawCircle(
      pointAt(0),
      width * (0.45 + pressure * 0.85) * 0.5,
      paint,
    );
    return;
  }

  final isDashed = !highlighter && brush == BrushKind.dashed;
  if (isTape) {
    final tapeWidth = math.max(12.0, width * 2.6);
    final basePath = _smoothStrokePath(count, pointAt);
    if (tapeRevealed) {
      canvas.drawPath(
        basePath,
        Paint()
          ..color = displayColor.withValues(alpha: (effectiveAlpha * 0.16).clamp(0.0, 1.0))
          ..style = PaintingStyle.stroke
          ..strokeWidth = tapeWidth
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      canvas.drawPath(
        _dashPath(basePath, math.max(2.0, tapeWidth * 0.18)),
        Paint()
          ..color = displayColor.withValues(alpha: (effectiveAlpha * 0.65).clamp(0.0, 1.0))
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4
          ..strokeCap = StrokeCap.round,
      );
    } else {
      // Opaque masking tape strip with crisp subtle diagonal hatch sheen.
      canvas.drawPath(
        basePath,
        Paint()
          ..color = displayColor.withValues(alpha: effectiveAlpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = tapeWidth
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      final sheenColor = displayColor.computeLuminance() > 0.55
          ? const Color(0x28000000)
          : const Color(0x30FFFFFF);
      canvas.drawPath(
        _dashPath(basePath, math.max(3.0, tapeWidth * 0.25)),
        Paint()
          ..color = sheenColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = tapeWidth * 0.62
          ..strokeCap = StrokeCap.butt,
      );
    }
    return;
  }
  final isRibbonBrush =
      !highlighter &&
      count > 5 &&
      (brush == BrushKind.fountain ||
          brush == BrushKind.brush ||
          brush == BrushKind.marker ||
          brush == BrushKind.pencil);

  // Check whether stroke width is effectively uniform (always true for
  // highlighters, dashed lines, shapes, mouse/finger ballpoint strokes, and
  // steady stylus strokes).
  var minWidth = double.infinity;
  var maxWidth = -double.infinity;
  if (!highlighter && !isDashed && !isRibbonBrush) {
    for (var i = 0; i < count; i++) {
      final p = curvedPressureAt(i).clamp(0.05, 1.0).toDouble();
      final w = width * (0.90 + p * 0.16);
      if (w < minWidth) minWidth = w;
      if (w > maxWidth) maxWidth = w;
      if (maxWidth - minWidth > 0.35) break;
    }
  }
  final uniform =
      highlighter ||
      isDashed ||
      (!isRibbonBrush && (maxWidth - minWidth <= 0.35));

  if (uniform) {
    final p0 = curvedPressureAt(0).clamp(0.05, 1.0).toDouble();
    final strokeWidth = (highlighter || isDashed)
        ? width * (0.45 + p0 * 0.85)
        : width;
    final basePath = _smoothStrokePath(count, pointAt);
    final path = isDashed ? _dashPath(basePath, strokeWidth) : basePath;
    final paint = Paint()
      ..color = displayColor.withValues(alpha: effectiveAlpha)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (highlighter && !darkSurface && useMultiplyHighlighter) {
      // Multiply blend keeps underlying PDF/note ink razor-sharp instead of
      // washing black text into grey (matches PDF export /BM /Multiply).
      // On dark reading themes, srcOver keeps highlights softly glowing.
      paint.blendMode = BlendMode.multiply;
    }
    canvas.drawPath(path, paint);
    return;
  }

  // Single-contour filled variable-width ribbon (1 drawPath call per stroke,
  // zero round-cap scalloping, zero saveLayer self-overlap artifacts).
  final ribbon = buildVariableWidthRibbonPath(
    count: count,
    pointAt: pointAt,
    pressureAt: curvedPressureAt,
    baseWidth: width,
    brush: brush,
  );
  final paint = Paint()
    ..color = displayColor.withValues(alpha: effectiveAlpha)
    ..style = PaintingStyle.fill
    ..isAntiAlias = true;
  if (brush == BrushKind.pencil) {
    final grain = PencilGrainCache.tintedShaderFor(
      displayColor,
      (effectiveAlpha * 0.78).clamp(0.0, 1.0),
    );
    if (grain != null) {
      paint
        ..color = const Color(0xFFFFFFFF)
        ..shader = grain;
    } else {
      paint.color = displayColor.withValues(
        alpha: (effectiveAlpha * 0.74).clamp(0.0, 1.0),
      );
    }
  }
  canvas.drawPath(ribbon, paint);
}

Path _dashPath(Path source, double strokeWidth) {
  final dashLength = math.max(4.0, strokeWidth * 2.8);
  final gapLength = math.max(3.5, strokeWidth * 2.0);
  final out = Path();
  for (final metric in source.computeMetrics()) {
    var distance = 0.0;
    while (distance < metric.length) {
      final end = math.min(distance + dashLength, metric.length);
      out.addPath(metric.extractPath(distance, end), Offset.zero);
      distance = end + gapLength;
    }
  }
  return out;
}

/// Builds a smooth quadratic-midpoint Bezier path through [count] >= 2 points.
/// Sharp corners on geometric shapes (e.g. 5-point rectangles, arrows) keep
/// crisp vertices when segment lengths are long and point count is small.
Path _smoothStrokePath(int count, Offset Function(int index) pointAt) {
  final path = Path();
  final first = pointAt(0);
  path.moveTo(first.dx, first.dy);
  if (count == 2) {
    final second = pointAt(1);
    path.lineTo(second.dx, second.dy);
    return path;
  }
  // Preserve crisp polygon corners for synthetic geometric shapes (3-5 vertex
  // rectangles/triangles/arrows, and 6-8 vertex double-arrows with sharp
  // wing reversals).
  var crispPolygon = count <= 5;
  if (!crispPolygon && count <= 8) {
    for (var i = 1; i < count - 1; i++) {
      final a = pointAt(i - 1);
      final b = pointAt(i);
      final c = pointAt(i + 1);
      final v1 = b - a;
      final v2 = c - b;
      final m = v1.distance * v2.distance;
      if (m > 1e-4 && (v1.dx * v2.dx + v1.dy * v2.dy) / m < -0.25) {
        crispPolygon = true;
        break;
      }
    }
  }
  if (crispPolygon) {
    for (var i = 1; i < count; i++) {
      final p = pointAt(i);
      path.lineTo(p.dx, p.dy);
    }
    return path;
  }
  for (var i = 1; i < count - 1; i++) {
    final curr = pointAt(i);
    final next = pointAt(i + 1);
    final midX = (curr.dx + next.dx) * 0.5;
    final midY = (curr.dy + next.dy) * 0.5;
    path.quadraticBezierTo(curr.dx, curr.dy, midX, midY);
  }
  final last = pointAt(count - 1);
  path.lineTo(last.dx, last.dy);
  return path;
}

/// Shared live preview state for canvas, reader page, and zoom overlays.
abstract class LiveInkState extends ChangeNotifier {
  LiveInkState({this.color = Colors.black});

  final IncrementalLiveStroke liveStroke = IncrementalLiveStroke();
  List<Offset> points = const [];
  List<double> pressures = const [];
  Offset? liveTip;
  Color color;
  double width = 2.5;
  bool highlighter = false;
  BrushKind brush = BrushKind.ballpoint;
  Offset? eraserCursor;
  double eraserRadius = 14.0;

  void bump() {
    if (points.isEmpty) liveStroke.reset();
    notifyListeners();
  }

  void paintLive(
    Canvas canvas,
    BrushSettings brushes, {
    bool darkSurface = false,
    bool useMultiplyHighlighter = true,
  }) {
    if (points.isEmpty) return;
    liveStroke.paint(
      canvas,
      points: points,
      pressures: pressures,
      liveTip: liveTip,
      color: color,
      width: width,
      highlighter: highlighter,
      opacity: 1,
      curve: brushes.curveFor(highlighter),
      brush: brush,
      darkSurface: darkSurface,
      useMultiplyHighlighter: useMultiplyHighlighter,
    );
  }
}

/// Incremental O(1)-per-sample live stroke renderer shared by `_CanvasLiveInk`,
/// `_ZoomLiveInk`, and `_TileLiveInk`.
///
/// Extends committed path / dashed-arc / ribbon geometry from the last synced
/// sample instead of rebuilding `0..N-1` on every 120Hz `PointerMoveEvent`,
/// while keeping visual output identical across all brush types (`ballpoint`,
/// `fountain`, `pencil`, `brush`, `marker`, `highlighter`, `dashed`, `tape`).
class IncrementalLiveStroke {
  int _syncedCount = 0;
  Offset? _firstPoint;
  Color _color = const Color(0xFF000000);
  double _width = 0;
  bool _highlighter = false;
  BrushKind _brush = BrushKind.ballpoint;
  List<Offset>? _curveRef;
  List<Offset> _normalizedCurve = BrushSettings.defaultCurve;

  // Incremental smooth path for uniform strokes (`ballpoint` uniform,
  // `highlighter`, `dashed`, `tape`).
  ui.Path _smoothPath = ui.Path();
  Offset _smoothLastMid = Offset.zero;
  bool _smoothInitialized = false;
  double _minWidth = double.infinity;
  double _maxWidth = -double.infinity;
  double _firstCurvedPressure = 1.0;

  // Incremental arc-length dashing state for `dashed` and `tape` sheen.
  ui.Path _dashCommittedPath = ui.Path();
  ui.Path _dashInProgressPath = ui.Path();
  bool _dashDrawing = true;
  double _dashRemaining = 0.0;
  double _dashLength = 0.0;
  double _gapLength = 0.0;
  bool _dashEnabled = false;

  // Incremental variable-width ribbon builder for `fountain`, `brush`,
  // `marker`, `pencil`, and variable-pressure `ballpoint`.
  IncrementalRibbonBuilder? _ribbon;

  void reset() {
    _syncedCount = 0;
    _firstPoint = null;
    _smoothPath = ui.Path();
    _smoothLastMid = Offset.zero;
    _smoothInitialized = false;
    _minWidth = double.infinity;
    _maxWidth = -double.infinity;
    _firstCurvedPressure = 1.0;
    _dashCommittedPath = ui.Path();
    _dashInProgressPath = ui.Path();
    _dashDrawing = true;
    _dashRemaining = 0.0;
    _dashLength = 0.0;
    _gapLength = 0.0;
    _dashEnabled = false;
    _ribbon = null;
  }

  double _curvedPressureAt(List<double> pressures, int index) {
    final raw = pressures.length > index ? pressures[index] : 1.0;
    return applyNormalizedPressureCurve(raw, _normalizedCurve);
  }

  void _initDashState(double dashWidth) {
    _dashLength = math.max(4.0, dashWidth * 2.8);
    _gapLength = math.max(3.5, dashWidth * 2.0);
    _dashCommittedPath = ui.Path();
    _dashInProgressPath = ui.Path();
    _dashDrawing = true;
    _dashRemaining = _dashLength;
    _dashEnabled = true;
  }

  void _advanceDashAlongSegment(ui.Path segmentPath) {
    for (final metric in segmentPath.computeMetrics()) {
      final len = metric.length;
      if (len <= 1e-6) continue;
      var cursor = 0.0;
      while (cursor < len - 1e-6) {
        final step = math.min(_dashRemaining, len - cursor);
        if (_dashDrawing) {
          _dashInProgressPath.addPath(
            metric.extractPath(cursor, cursor + step),
            Offset.zero,
          );
        }
        cursor += step;
        _dashRemaining -= step;
        if (_dashRemaining <= 1e-5) {
          if (_dashDrawing) {
            _dashCommittedPath.addPath(_dashInProgressPath, Offset.zero);
            _dashInProgressPath = ui.Path();
            _dashDrawing = false;
            _dashRemaining = _gapLength;
          } else {
            _dashDrawing = true;
            _dashRemaining = _dashLength;
          }
        }
      }
    }
  }

  void _paintDashedTail(
    Canvas canvas,
    Offset from,
    Offset to,
    Paint paint,
  ) {
    if (_dashCommittedPath.getBounds() != Rect.zero ||
        _syncedCount >= 6) {
      canvas.drawPath(_dashCommittedPath, paint);
    }
    final tailPath = ui.Path.from(_dashInProgressPath);
    if ((to - from).distanceSquared > 1e-6) {
      final seg = ui.Path()
        ..moveTo(from.dx, from.dy)
        ..lineTo(to.dx, to.dy);
      var drawing = _dashDrawing;
      var remaining = _dashRemaining;
      for (final metric in seg.computeMetrics()) {
        final len = metric.length;
        var cursor = 0.0;
        while (cursor < len - 1e-6) {
          final step = math.min(remaining, len - cursor);
          if (drawing) {
            tailPath.addPath(
              metric.extractPath(cursor, cursor + step),
              Offset.zero,
            );
          }
          cursor += step;
          remaining -= step;
          if (remaining <= 1e-5) {
            drawing = !drawing;
            remaining = drawing ? _dashLength : _gapLength;
          }
        }
      }
    }
    canvas.drawPath(tailPath, paint);
  }

  void _syncSmoothAndDashUpTo(
    List<Offset> points,
    List<double> pressures,
    double width,
    bool highlighter,
    BrushKind brush,
  ) {
    final count = points.length;
    final isTape = !highlighter && brush == BrushKind.tape;
    final isDashed = !highlighter && brush == BrushKind.dashed;
    final isRibbonBrush =
        !highlighter &&
        count > 5 &&
        (brush == BrushKind.fountain ||
            brush == BrushKind.brush ||
            brush == BrushKind.marker ||
            brush == BrushKind.pencil);

    if (isRibbonBrush) {
      _ribbon ??= IncrementalRibbonBuilder(baseWidth: width, brush: brush);
      for (var i = _syncedCount; i < count; i++) {
        _ribbon!.addPoint(points[i], _curvedPressureAt(pressures, i));
      }
      _syncedCount = count;
      return;
    }

    // Track pressure spread for ballpoint so a variable-pressure stylus stroke
    // upgrades once to the incremental ribbon builder.
    if (!highlighter && !isDashed && !isTape) {
      if (_ribbon != null) {
        for (var i = _syncedCount; i < count; i++) {
          _ribbon!.addPoint(points[i], _curvedPressureAt(pressures, i));
        }
        _syncedCount = count;
        return;
      }
      for (var i = _syncedCount; i < count; i++) {
        final p = _curvedPressureAt(pressures, i).clamp(0.05, 1.0).toDouble();
        if (i == 0) _firstCurvedPressure = p;
        final w = width * (0.90 + p * 0.16);
        if (w < _minWidth) _minWidth = w;
        if (w > _maxWidth) _maxWidth = w;
      }
      if (_maxWidth - _minWidth > 0.35) {
        final rb = IncrementalRibbonBuilder(baseWidth: width, brush: brush);
        for (var i = 0; i < count; i++) {
          rb.addPoint(points[i], _curvedPressureAt(pressures, i));
        }
        _ribbon = rb;
        _syncedCount = count;
        return;
      }
    } else if (_syncedCount == 0 && count > 0) {
      _firstCurvedPressure =
          _curvedPressureAt(pressures, 0).clamp(0.05, 1.0).toDouble();
    }

    if (count < 6) {
      _syncedCount = count;
      return;
    }

    if (!_smoothInitialized) {
      _smoothPath = ui.Path()..moveTo(points[0].dx, points[0].dy);
      if (isDashed) {
        final sw = width * (0.45 + _firstCurvedPressure * 0.85);
        _initDashState(sw);
      } else if (isTape) {
        final tapeWidth = math.max(12.0, width * 2.6);
        _initDashState(math.max(3.0, tapeWidth * 0.25));
      }
      var prevAnchor = points[0];
      for (var i = 1; i < count - 1; i++) {
        final curr = points[i];
        final next = points[i + 1];
        final mid = Offset((curr.dx + next.dx) * 0.5, (curr.dy + next.dy) * 0.5);
        _smoothPath.quadraticBezierTo(curr.dx, curr.dy, mid.dx, mid.dy);
        if (_dashEnabled) {
          final seg = ui.Path()
            ..moveTo(prevAnchor.dx, prevAnchor.dy)
            ..quadraticBezierTo(curr.dx, curr.dy, mid.dx, mid.dy);
          _advanceDashAlongSegment(seg);
        }
        prevAnchor = mid;
      }
      _smoothLastMid = prevAnchor;
      _smoothInitialized = true;
      _syncedCount = count;
      return;
    }

    // Incremental O(1) extension: only append newly finalized midpoint curves.
    var prevAnchor = _smoothLastMid;
    final startIdx = math.max(1, _syncedCount - 1);
    for (var i = startIdx; i < count - 1; i++) {
      final curr = points[i];
      final next = points[i + 1];
      final mid = Offset((curr.dx + next.dx) * 0.5, (curr.dy + next.dy) * 0.5);
      _smoothPath.quadraticBezierTo(curr.dx, curr.dy, mid.dx, mid.dy);
      if (_dashEnabled) {
        final seg = ui.Path()
          ..moveTo(prevAnchor.dx, prevAnchor.dy)
          ..quadraticBezierTo(curr.dx, curr.dy, mid.dx, mid.dy);
        _advanceDashAlongSegment(seg);
      }
      prevAnchor = mid;
    }
    _smoothLastMid = prevAnchor;
    _syncedCount = count;
  }

  /// Syncs any newly appended points and paints the live stroke onto [canvas].
  void paint(
    Canvas canvas, {
    required List<Offset> points,
    required List<double> pressures,
    Offset? liveTip,
    required Color color,
    required double width,
    required bool highlighter,
    required double opacity,
    required List<Offset> curve,
    BrushKind brush = BrushKind.ballpoint,
    bool darkSurface = false,
    bool tapeRevealed = false,
    bool useMultiplyHighlighter = true,
  }) {
    final count = points.length;
    if (count <= 0 || opacity <= 0 || width <= 0) {
      if (_syncedCount > 0) reset();
      return;
    }

    // Detect stroke replacement (new stroke, QuickShape snap, style change).
    final needsReset =
        count < _syncedCount ||
        _firstPoint == null ||
        points.first != _firstPoint ||
        _color != color ||
        _width != width ||
        _highlighter != highlighter ||
        _brush != brush ||
        !identical(_curveRef, curve);
    if (needsReset) {
      reset();
      _firstPoint = points.first;
      _color = color;
      _width = width;
      _highlighter = highlighter;
      _brush = brush;
      _curveRef = curve;
      _normalizedCurve = _normalizeStrokeCurve(curve);
    }

    // Single-point dot or tiny geometric shape (count <= 5) is already O(1).
    if (count <= 5) {
      _syncSmoothAndDashUpTo(points, pressures, width, highlighter, brush);
      paintStrokeElement(
        canvas,
        points: points,
        pressures: pressures,
        color: color,
        width: width,
        highlighter: highlighter,
        opacity: opacity,
        curve: curve,
        brush: brush,
        darkSurface: darkSurface,
        tapeRevealed: tapeRevealed,
        useMultiplyHighlighter: useMultiplyHighlighter,
      );
      return;
    }

    _syncSmoothAndDashUpTo(points, pressures, width, highlighter, brush);

    final effectiveAlpha = highlighter
        ? (0.38 * opacity).clamp(0.0, 1.0)
        : opacity.clamp(0.0, 1.0);
    if (effectiveAlpha <= 0) return;

    final isTape = !highlighter && brush == BrushKind.tape;
    final displayColor =
        (darkSurface &&
                !highlighter &&
                !isTape &&
                color.computeLuminance() < 0.08)
            ? const Color(0xFFECEAE4)
            : color;

    // 1. Variable-width ribbon brushes (`fountain`, `brush`, `marker`,
    //    `pencil`, variable-pressure `ballpoint`).
    final ribbon = _ribbon;
    if (ribbon != null) {
      final paint = Paint()
        ..color = displayColor.withValues(alpha: effectiveAlpha)
        ..style = PaintingStyle.fill
        ..isAntiAlias = true;
      if (brush == BrushKind.pencil) {
        final grain = PencilGrainCache.tintedShaderFor(
          displayColor,
          (effectiveAlpha * 0.78).clamp(0.0, 1.0),
        );
        if (grain != null) {
          paint
            ..color = const Color(0xFFFFFFFF)
            ..shader = grain;
        } else {
          paint.color = displayColor.withValues(
            alpha: (effectiveAlpha * 0.74).clamp(0.0, 1.0),
          );
        }
      }
      ribbon.paint(canvas, paint);
      if (liveTip != null && (liveTip - points.last).distanceSquared > 0.25) {
        final tipWidth = math.max(
          0.6,
          width * (0.45 + _curvedPressureAt(pressures, count - 1) * 0.65),
        );
        canvas.drawLine(
          points.last,
          liveTip,
          Paint()
            ..color = paint.color
            ..shader = paint.shader
            ..colorFilter = paint.colorFilter
            ..style = PaintingStyle.stroke
            ..strokeWidth = tipWidth
            ..strokeCap = StrokeCap.round,
        );
      }
      return;
    }

    final last = (liveTip != null &&
            (liveTip - points.last).distanceSquared > 0.25)
        ? liveTip
        : points.last;

    // 2. Study Tape (`BrushKind.tape`).
    if (isTape) {
      final tapeWidth = math.max(12.0, width * 2.6);
      if (tapeRevealed) {
        final fullPath = ui.Path.from(_smoothPath)..lineTo(last.dx, last.dy);
        canvas.drawPath(
          fullPath,
          Paint()
            ..color = displayColor.withValues(
              alpha: (effectiveAlpha * 0.16).clamp(0.0, 1.0),
            )
            ..style = PaintingStyle.stroke
            ..strokeWidth = tapeWidth
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round,
        );
        canvas.drawPath(
          _dashPath(fullPath, math.max(2.0, tapeWidth * 0.18)),
          Paint()
            ..color = displayColor.withValues(
              alpha: (effectiveAlpha * 0.65).clamp(0.0, 1.0),
            )
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4
            ..strokeCap = StrokeCap.round,
        );
      } else {
        final basePaint = Paint()
          ..color = displayColor.withValues(alpha: effectiveAlpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = tapeWidth
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round;
        if (effectiveAlpha >= 0.999) {
          canvas.drawPath(_smoothPath, basePaint);
          canvas.drawLine(_smoothLastMid, last, basePaint);
        } else {
          final fullPath = ui.Path.from(_smoothPath)..lineTo(last.dx, last.dy);
          canvas.drawPath(fullPath, basePaint);
        }
        final sheenColor = displayColor.computeLuminance() > 0.55
            ? const Color(0x28000000)
            : const Color(0x30FFFFFF);
        final sheenPaint = Paint()
          ..color = sheenColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = tapeWidth * 0.62
          ..strokeCap = StrokeCap.butt;
        _paintDashedTail(canvas, _smoothLastMid, last, sheenPaint);
      }
      return;
    }

    // 3. Dashed stroke (`BrushKind.dashed`).
    final isDashed = !highlighter && brush == BrushKind.dashed;
    if (isDashed) {
      final strokeWidth = width * (0.45 + _firstCurvedPressure * 0.85);
      final paint = Paint()
        ..color = displayColor.withValues(alpha: effectiveAlpha)
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round;
      _paintDashedTail(canvas, _smoothLastMid, last, paint);
      return;
    }

    // 4. Uniform smooth stroke (`ballpoint` uniform or `highlighter`).
    final strokeWidth = highlighter
        ? width * (0.45 + _firstCurvedPressure * 0.85)
        : width;
    final paint = Paint()
      ..color = displayColor.withValues(alpha: effectiveAlpha)
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (highlighter && !darkSurface && useMultiplyHighlighter) {
      paint.blendMode = BlendMode.multiply;
    }
    if (!highlighter && effectiveAlpha >= 0.999) {
      // Strictly O(1) with zero path copy for opaque uniform ballpoint ink.
      canvas.drawPath(_smoothPath, paint);
      canvas.drawLine(_smoothLastMid, last, paint);
    } else {
      // Single-contour path for translucent highlighters -> zero beading at join.
      final drawPath = ui.Path.from(_smoothPath)..lineTo(last.dx, last.dy);
      canvas.drawPath(drawPath, paint);
    }
  }
}

class _CompiledStrokeGeometry {
  _CompiledStrokeGeometry({
    required this.strokeRef,
    required this.curveRef,
    required this.path,
    required this.filled,
    required this.strokeWidth,
    this.sheenPath,
    this.sheenWidth = 0,
    this.isTape = false,
    this.tapeRevealed = false,
  });

  final WeakReference<StrokeElement> strokeRef;
  final List<Offset> curveRef;
  final ui.Path path;
  final bool filled;
  final double strokeWidth;
  final ui.Path? sheenPath;
  final double sheenWidth;
  final bool isTape;
  final bool tapeRevealed;
}

/// Bounded LRU cache of compiled immutable [StrokeElement] paths so re-recording
/// a page or chunk never re-tessellates ribbon polygons or dashed metrics.
abstract final class _StrokeGeometryCache {
  static const int _maxEntries = 12000;
  static final LinkedHashMap<int, _CompiledStrokeGeometry> _cache =
      LinkedHashMap<int, _CompiledStrokeGeometry>();

  static _CompiledStrokeGeometry? get(
    StrokeElement element,
    List<Offset> curve,
    bool tapeRevealed,
  ) {
    final key = _keyFor(element, curve, tapeRevealed);
    final entry = _cache.remove(key);
    if (entry == null) return null;
    if (!identical(entry.strokeRef.target, element) ||
        !identical(entry.curveRef, curve) ||
        entry.tapeRevealed != tapeRevealed) {
      return null;
    }
    _cache[key] = entry;
    return entry;
  }

  static void put(
    StrokeElement element,
    List<Offset> curve,
    bool tapeRevealed,
    _CompiledStrokeGeometry geometry,
  ) {
    final key = _keyFor(element, curve, tapeRevealed);
    _cache.remove(key);
    _cache[key] = geometry;
    while (_cache.length > _maxEntries) {
      _cache.remove(_cache.keys.first);
    }
  }

  static int _keyFor(
    StrokeElement element,
    List<Offset> curve,
    bool tapeRevealed,
  ) => Object.hash(
    identityHashCode(element),
    element.points.length,
    identityHashCode(curve),
    tapeRevealed,
  );
}

class _StrokeChunkEntry {
  _StrokeChunkEntry({
    required this.strokes,
    required this.grainVersion,
    required this.picture,
    required this.bounds,
  });

  final List<WeakReference<StrokeElement>> strokes;
  final int grainVersion;
  final ui.Picture picture;
  final Rect bounds;
}

/// Bounded LRU cache of 64-stroke pre-recorded [ui.Picture] chunks with union
/// bounding boxes. Enables O(N/64) chunk culling and 1 GPU replay call per
/// 64 immutable strokes (with batched single-pass multiply highlighters).
abstract final class _StrokeChunkCache {
  static const int chunkSize = 64;
  static const int _maxChunks = 384; // 24,576 strokes
  static final LinkedHashMap<Object, _StrokeChunkEntry> _cache =
      LinkedHashMap<Object, _StrokeChunkEntry>();
  static final List<ui.Picture> _retired = <ui.Picture>[];
  static bool _flushScheduled = false;

  static void _retire(ui.Picture picture) {
    _retired.add(picture);
    if (_flushScheduled) return;
    _flushScheduled = true;
    try {
      SchedulerBinding.instance.addPostFrameCallback((_) {
        _flushScheduled = false;
        for (final p in _retired) {
          p.dispose();
        }
        _retired.clear();
      });
    } catch (_) {
      _flushScheduled = false;
      for (final p in _retired) {
        p.dispose();
      }
      _retired.clear();
    }
  }

  static _StrokeChunkEntry? get(
    Object key,
    List<CanvasElement> elements,
    int startIndex,
    int grainVersion,
  ) {
    final entry = _cache.remove(key);
    if (entry == null) return null;
    if (entry.grainVersion != grainVersion ||
        entry.strokes.length != chunkSize) {
      _retire(entry.picture);
      return null;
    }
    for (var k = 0; k < chunkSize; k++) {
      if (!identical(entry.strokes[k].target, elements[startIndex + k])) {
        _retire(entry.picture);
        return null;
      }
    }
    _cache[key] = entry;
    return entry;
  }

  static void put(Object key, _StrokeChunkEntry entry) {
    final prev = _cache.remove(key);
    if (prev != null) _retire(prev.picture);
    _cache[key] = entry;
    while (_cache.length > _maxChunks) {
      final evicted = _cache.remove(_cache.keys.first);
      if (evicted != null) _retire(evicted.picture);
    }
  }
}

_CompiledStrokeGeometry? _compileStrokeGeometry(
  StrokeElement element,
  List<Offset> curve,
  bool tapeRevealed,
) {
  final count = element.points.length;
  if (count <= 1 || element.width <= 0) return null;
  final cached = _StrokeGeometryCache.get(element, curve, tapeRevealed);
  if (cached != null) return cached;

  final strokePoints = element.points;
  Offset pointAt(int index) => strokePoints[index].offset;
  final normalizedCurve = _normalizeStrokeCurve(curve);
  double curvedPressureAt(int index) =>
      applyNormalizedPressureCurve(strokePoints[index].pressure, normalizedCurve);

  final highlighter = element.highlighter;
  final brush = element.brush;
  final width = element.width;
  final isTape = !highlighter && brush == BrushKind.tape;
  final isDashed = !highlighter && brush == BrushKind.dashed;

  _CompiledStrokeGeometry built;
  if (isTape) {
    final tapeWidth = math.max(12.0, width * 2.6);
    final basePath = _smoothStrokePath(count, pointAt);
    final sheen = tapeRevealed
        ? _dashPath(basePath, math.max(2.0, tapeWidth * 0.18))
        : _dashPath(basePath, math.max(3.0, tapeWidth * 0.25));
    built = _CompiledStrokeGeometry(
      strokeRef: WeakReference(element),
      curveRef: curve,
      path: basePath,
      filled: false,
      strokeWidth: tapeWidth,
      sheenPath: sheen,
      sheenWidth: tapeRevealed ? 1.4 : tapeWidth * 0.62,
      isTape: true,
      tapeRevealed: tapeRevealed,
    );
  } else {
    final isRibbonBrush =
        !highlighter &&
        count > 5 &&
        (brush == BrushKind.fountain ||
            brush == BrushKind.brush ||
            brush == BrushKind.marker ||
            brush == BrushKind.pencil);
    var minWidth = double.infinity;
    var maxWidth = -double.infinity;
    if (!highlighter && !isDashed && !isRibbonBrush) {
      for (var i = 0; i < count; i++) {
        final p = curvedPressureAt(i).clamp(0.05, 1.0).toDouble();
        final w = width * (0.90 + p * 0.16);
        if (w < minWidth) minWidth = w;
        if (w > maxWidth) maxWidth = w;
        if (maxWidth - minWidth > 0.35) break;
      }
    }
    final uniform =
        highlighter ||
        isDashed ||
        (!isRibbonBrush && (maxWidth - minWidth <= 0.35));
    if (uniform) {
      final p0 = curvedPressureAt(0).clamp(0.05, 1.0).toDouble();
      final strokeWidth = (highlighter || isDashed)
          ? width * (0.45 + p0 * 0.85)
          : width;
      final basePath = _smoothStrokePath(count, pointAt);
      final path = isDashed ? _dashPath(basePath, strokeWidth) : basePath;
      built = _CompiledStrokeGeometry(
        strokeRef: WeakReference(element),
        curveRef: curve,
        path: path,
        filled: false,
        strokeWidth: strokeWidth,
      );
    } else {
      final ribbon = buildVariableWidthRibbonPath(
        count: count,
        pointAt: pointAt,
        pressureAt: curvedPressureAt,
        baseWidth: width,
        brush: brush,
      );
      built = _CompiledStrokeGeometry(
        strokeRef: WeakReference(element),
        curveRef: curve,
        path: ribbon,
        filled: true,
        strokeWidth: width,
      );
    }
  }
  _StrokeGeometryCache.put(element, curve, tapeRevealed, built);
  return built;
}

void paintStrokeElement(
  Canvas canvas, {
  required List<Offset> points,
  required List<double> pressures,
  required Color color,
  required double width,
  required bool highlighter,
  required double opacity,
  required List<Offset> curve,
  BrushKind brush = BrushKind.ballpoint,
  bool darkSurface = false,
  bool tapeRevealed = false,
  bool useMultiplyHighlighter = true,
}) {
  _paintStrokeData(
    canvas,
    count: points.length,
    strokePoints: null,
    points: points,
    pressures: pressures,
    color: color,
    width: width,
    highlighter: highlighter,
    opacity: opacity,
    curve: curve,
    brush: brush,
    darkSurface: darkSurface,
    tapeRevealed: tapeRevealed,
    useMultiplyHighlighter: useMultiplyHighlighter,
  );
}

void paintStroke(
  Canvas canvas,
  StrokeElement element,
  double layerOpacity,
  BrushSettings brushes, {
  bool darkSurface = false,
  bool tapeRevealed = false,
  bool useMultiplyHighlighter = true,
}) {
  final opacity = layerOpacity * element.opacity;
  final count = element.points.length;
  if (count <= 0 || opacity <= 0 || element.width <= 0) return;
  if (count == 1) {
    _paintStrokeData(
      canvas,
      count: 1,
      strokePoints: element.points,
      points: null,
      pressures: null,
      color: element.color,
      width: element.width,
      highlighter: element.highlighter,
      opacity: opacity,
      curve: brushes.curveFor(element.highlighter),
      brush: element.brush,
      darkSurface: darkSurface,
      tapeRevealed: tapeRevealed,
      useMultiplyHighlighter: useMultiplyHighlighter,
    );
    return;
  }

  final effectiveAlpha = element.highlighter
      ? (0.38 * opacity).clamp(0.0, 1.0)
      : opacity.clamp(0.0, 1.0);
  if (effectiveAlpha <= 0) return;

  final curve = brushes.curveFor(element.highlighter);
  final geom = _compileStrokeGeometry(element, curve, tapeRevealed);
  if (geom == null) return;

  final isTape = geom.isTape;
  final displayColor =
      (darkSurface &&
              !element.highlighter &&
              !isTape &&
              element.color.computeLuminance() < 0.08)
          ? const Color(0xFFECEAE4)
          : element.color;

  if (isTape) {
    if (tapeRevealed) {
      canvas.drawPath(
        geom.path,
        Paint()
          ..color = displayColor.withValues(
            alpha: (effectiveAlpha * 0.16).clamp(0.0, 1.0),
          )
          ..style = PaintingStyle.stroke
          ..strokeWidth = geom.strokeWidth
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      if (geom.sheenPath != null) {
        canvas.drawPath(
          geom.sheenPath!,
          Paint()
            ..color = displayColor.withValues(
              alpha: (effectiveAlpha * 0.65).clamp(0.0, 1.0),
            )
            ..style = PaintingStyle.stroke
            ..strokeWidth = geom.sheenWidth
            ..strokeCap = StrokeCap.round,
        );
      }
    } else {
      canvas.drawPath(
        geom.path,
        Paint()
          ..color = displayColor.withValues(alpha: effectiveAlpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = geom.strokeWidth
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
      if (geom.sheenPath != null) {
        final sheenColor = displayColor.computeLuminance() > 0.55
            ? const Color(0x28000000)
            : const Color(0x30FFFFFF);
        canvas.drawPath(
          geom.sheenPath!,
          Paint()
            ..color = sheenColor
            ..style = PaintingStyle.stroke
            ..strokeWidth = geom.sheenWidth
            ..strokeCap = StrokeCap.butt,
        );
      }
    }
    return;
  }

  if (!geom.filled) {
    final paint = Paint()
      ..color = displayColor.withValues(alpha: effectiveAlpha)
      ..style = PaintingStyle.stroke
      ..strokeWidth = geom.strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    if (element.highlighter && !darkSurface && useMultiplyHighlighter) {
      paint.blendMode = BlendMode.multiply;
    }
    canvas.drawPath(geom.path, paint);
    return;
  }

  final paint = Paint()
    ..color = displayColor.withValues(alpha: effectiveAlpha)
    ..style = PaintingStyle.fill
    ..isAntiAlias = true;
  if (element.brush == BrushKind.pencil) {
    final grain = PencilGrainCache.tintedShaderFor(
      displayColor,
      (effectiveAlpha * 0.78).clamp(0.0, 1.0),
    );
    if (grain != null) {
      paint
        ..color = const Color(0xFFFFFFFF)
        ..shader = grain;
    } else {
      paint.color = displayColor.withValues(
        alpha: (effectiveAlpha * 0.74).clamp(0.0, 1.0),
      );
    }
  }
  canvas.drawPath(geom.path, paint);
}

void paintTextBlock(
  Canvas canvas, {
  required Rect rect,
  required String markdown,
  required double fontSize,
  required double lineHeight,
  required Color color,
  required TextAlignment align,
  required double opacity,
  bool showOverflowMarker = true,
  CardTint cardTint = CardTint.none,
  bool darkSurface = false,
}) {
  var textRect = rect;
  if (cardTint != CardTint.none && rect.width > 12 && rect.height > 12) {
    final effOpacity = opacity.clamp(0.0, 1.0).toDouble();
    final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(10.0));
    // Crisp soft elevation shadow beneath semantic card surface.
    canvas.drawRRect(
      rrect.shift(const Offset(0, 1.5)),
      Paint()
        ..color = (darkSurface ? const Color(0xFF000000) : const Color(0xFF2B2218))
            .withValues(alpha: (darkSurface ? 0.24 : 0.06) * effOpacity),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = cardTint
            .fillColor(darkSurface: darkSurface)
            .withValues(alpha: effOpacity),
    );
    canvas.drawRRect(
      rrect,
      Paint()
        ..color = cardTint
            .borderColor(darkSurface: darkSurface)
            .withValues(alpha: effOpacity)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.05,
    );
    textRect = cardTextContentRect(rect, cardTint);
  }
  final effectiveSurface = cardTint != CardTint.none
      ? cardTint.fillColor(darkSurface: darkSurface)
      : (darkSurface ? const Color(0xFF1A1B1E) : const Color(0xFFFFFDF8));
  final effectiveSurfaceDark = effectiveSurface.computeLuminance() < 0.4;
  final effectiveColor = (effectiveSurfaceDark && color.computeLuminance() < 0.35)
      ? const Color(0xFFE8E6E1)
      : (!effectiveSurfaceDark && color.computeLuminance() > 0.72)
          ? const Color(0xFF2B2A27)
          : color;
  paintMarkdownText(
    canvas,
    rect: textRect,
    markdown: markdown,
    fontSize: fontSize,
    lineHeight: lineHeight,
    color: effectiveColor,
    align: align,
    opacity: opacity,
    showOverflowMarker: showOverflowMarker,
    markerColor: AppColors.accent,
  );
}

void paintImageElementContent(
  Canvas canvas,
  Rect destination,
  ui.Image image, {
  required Rect crop,
  required num rotation,
  required bool flipH,
  required bool flipV,
  required double opacity,
}) {
  final source = Rect.fromLTRB(
    crop.left * image.width,
    crop.top * image.height,
    crop.right * image.width,
    crop.bottom * image.height,
  );
  if (source.isEmpty || source.width <= 0 || source.height <= 0) return;
  final normalizedRotation = normalizeElementRotation(rotation.toDouble());
  final paint = Paint()
    ..filterQuality = FilterQuality.medium
    ..color = Color.fromRGBO(255, 255, 255, opacity.clamp(0.0, 1.0));
  canvas.save();
  canvas.translate(destination.center.dx, destination.center.dy);
  if (normalizedRotation > 1e-4 && (360.0 - normalizedRotation) > 1e-4) {
    canvas.rotate(normalizedRotation * math.pi / 180);
  }
  if (flipH || flipV) {
    canvas.scale(flipH ? -1.0 : 1.0, flipV ? -1.0 : 1.0);
  }
  final target = Rect.fromCenter(
    center: Offset.zero,
    width: destination.width,
    height: destination.height,
  );
  canvas.drawImageRect(image, source, target, paint);
  canvas.restore();
}

void _paintMissingImage(Canvas canvas, Rect rect, double opacity) {
  final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(8));
  canvas.drawRRect(rrect, Paint()..color = const Color(0xFFF0E8DC).withValues(alpha: opacity));
  final border = Paint()
    ..color = const Color(0xFFC9BBA8).withValues(alpha: opacity)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1;
  canvas.drawRRect(rrect, border);
  final iconPaint = Paint()
    ..color = const Color(0xFF9A8977).withValues(alpha: opacity)
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2
    ..strokeJoin = StrokeJoin.round;
  final center = rect.center;
  final size = math.min(rect.width, rect.height) * 0.3;
  if (size < 4) return;
  final box = Rect.fromCenter(center: center, width: size * 1.3, height: size);
  canvas.drawRRect(RRect.fromRectAndRadius(box, const Radius.circular(3)), iconPaint);
  final path = Path()
    ..moveTo(box.left + 4, box.bottom - 4)
    ..lineTo(center.dx - size * 0.12, center.dy)
    ..lineTo(center.dx + size * 0.1, box.bottom - size * 0.35)
    ..lineTo(center.dx + size * 0.25, center.dy + size * 0.1)
    ..lineTo(box.right - 4, box.bottom - 4);
  canvas.drawPath(path, iconPaint);
  canvas.drawCircle(Offset(box.right - size * 0.25, box.top + size * 0.25), size * 0.08, iconPaint);
}

void paintImageElement(
  Canvas canvas,
  ImageElement element,
  ui.Image? image,
  double layerOpacity,
) {
  final rect = element.bounds;
  final opacity = (layerOpacity * element.opacity).clamp(0.0, 1.0);
  if (image == null) {
    final rot = normalizeElementRotation(element.rotation);
    if (rot > 1e-4 && (360.0 - rot) > 1e-4) {
      canvas.save();
      canvas.translate(rect.center.dx, rect.center.dy);
      canvas.rotate(rot * math.pi / 180);
      _paintMissingImage(
        canvas,
        Rect.fromCenter(center: Offset.zero, width: rect.width, height: rect.height),
        opacity,
      );
      canvas.restore();
    } else {
      _paintMissingImage(canvas, rect, opacity);
    }
    return;
  }
  paintImageElementContent(
    canvas,
    rect,
    image,
    crop: normalizeImageCrop(element),
    rotation: element.rotation,
    flipH: element.flipH,
    flipV: element.flipV,
    opacity: opacity,
  );
}

void paintAttachmentElement(
  Canvas canvas,
  AttachmentElement element,
  double layerOpacity,
) {
  final opacity = (layerOpacity * element.opacity).clamp(0.0, 1.0);
  final rawRect = element.bounds;
  if (rawRect.width <= 0 || rawRect.height <= 0) return;
  final rot = normalizeElementRotation(element.rotation);
  final rotated = rot > 1e-4 && (360.0 - rot) > 1e-4;
  final rect = rotated
      ? Rect.fromCenter(center: Offset.zero, width: rawRect.width, height: rawRect.height)
      : rawRect;
  if (rotated) {
    canvas.save();
    canvas.translate(rawRect.center.dx, rawRect.center.dy);
    canvas.rotate(rot * math.pi / 180);
  }
  final rrect = RRect.fromRectAndRadius(rect, const Radius.circular(10));
  canvas.drawRRect(rrect, Paint()..color = const Color(0xFFF1E6D6).withValues(alpha: opacity));
  canvas.drawRRect(
    rrect,
    Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.8
      ..color = const Color(0xFFB9A58C).withValues(alpha: opacity),
  );
  final iconRect = Rect.fromLTWH(rect.left + 10, rect.top + (rect.height - 20) / 2, 16, 20);
  if (iconRect.width > 4) {
    final stroke = Paint()
      ..color = const Color(0xFF8A6E4F).withValues(alpha: opacity)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..strokeJoin = StrokeJoin.round;
    final path = Path()
      ..moveTo(iconRect.left + 2, iconRect.top)
      ..lineTo(iconRect.right - 5, iconRect.top)
      ..lineTo(iconRect.right, iconRect.top + 5)
      ..lineTo(iconRect.right, iconRect.bottom)
      ..lineTo(iconRect.left + 2, iconRect.bottom)
      ..close();
    canvas.drawPath(path, stroke);
  }
  final textPainter = TextPainter(
    text: TextSpan(
      text: element.name,
      style: TextStyle(
        color: const Color(0xFF5D4A35).withValues(alpha: opacity),
        fontSize: 12,
        height: 1.25,
      ),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 2,
    ellipsis: '…',
  )..layout(maxWidth: math.max(8, rect.width - 40));
  textPainter.paint(
    canvas,
    Offset(rect.left + 32, rect.top + (rect.height - textPainter.height) / 2),
  );
  textPainter.dispose();
  if (rotated) canvas.restore();
}

/// Paints a contiguous run of non-tape [StrokeElement]s while batching
/// light-surface multiply highlighters into a SINGLE tightly-bounded
/// `saveLayer(BlendMode.multiply)` pass instead of issuing one full-screen
/// `AdvancedBlend` framebuffer readback per highlighter stroke on Impeller.
void _paintBatchedStrokeRun(
  Canvas canvas,
  List<({StrokeElement stroke, double layerOpacity})> run,
  BrushSettings brushes, {
  required bool darkSurface,
  Rect? visibleWorld,
}) {
  if (run.isEmpty) return;
  if (darkSurface) {
    for (final item in run) {
      paintStroke(
        canvas,
        item.stroke,
        item.layerOpacity,
        brushes,
        darkSurface: true,
      );
    }
    return;
  }
  var hlCount = 0;
  Rect? hlUnion;
  for (final item in run) {
    if (!item.stroke.highlighter) continue;
    hlCount++;
    final b = item.stroke.bounds;
    if (!b.isEmpty) {
      hlUnion = hlUnion == null ? b : hlUnion.expandToInclude(b);
    }
  }
  if (hlCount < 2 || hlUnion == null || hlUnion.isEmpty) {
    for (final item in run) {
      paintStroke(
        canvas,
        item.stroke,
        item.layerOpacity,
        brushes,
        darkSurface: false,
      );
    }
    return;
  }
  var layerBounds = hlUnion.inflate(2.0);
  if (visibleWorld != null) {
    layerBounds = layerBounds.intersect(visibleWorld.inflate(8.0));
  }
  if (!layerBounds.isEmpty) {
    canvas.saveLayer(
      layerBounds,
      Paint()..blendMode = BlendMode.multiply,
    );
    for (final item in run) {
      if (!item.stroke.highlighter) continue;
      paintStroke(
        canvas,
        item.stroke,
        item.layerOpacity,
        brushes,
        darkSurface: false,
        useMultiplyHighlighter: false,
      );
    }
    canvas.restore();
  }
  for (final item in run) {
    if (item.stroke.highlighter) continue;
    paintStroke(
      canvas,
      item.stroke,
      item.layerOpacity,
      brushes,
      darkSurface: false,
    );
  }
}

void paintPageLayers(
  Canvas canvas, {
  required DocumentMeta document,
  required PageModel page,
  required Map<String, ui.Image> images,
  required bool paintStrokes,
  Rect? visibleWorld,
  bool darkSurface = false,
  String? hiddenElementId,
  Set<String> hiddenElementIds = const {},
  Set<String> revealedTapeIds = const {},
  Set<String> audioDimmedElementIds = const {},
}) {
  final hasDynamicMasks =
      hiddenElementId != null ||
      hiddenElementIds.isNotEmpty ||
      audioDimmedElementIds.isNotEmpty;
  final grainVersion = PencilGrainCache.readyVersion.value;
  final pendingRun = <({StrokeElement stroke, double layerOpacity})>[];
  void flushPendingRun() {
    if (pendingRun.isEmpty) return;
    _paintBatchedStrokeRun(
      canvas,
      pendingRun,
      document.brushes,
      darkSurface: darkSurface,
      visibleWorld: visibleWorld,
    );
    pendingRun.clear();
  }

  for (final layer in page.layers) {
    if (!layer.visible || layer.opacity <= 0.01) continue;
    final elements = layer.elements;
    final total = elements.length;
    var i = 0;
    while (i < total) {
      if (paintStrokes &&
          total - i >= _StrokeChunkCache.chunkSize &&
          elements[i] is StrokeElement &&
          elements[i + _StrokeChunkCache.chunkSize - 1] is StrokeElement) {
        final chunkEnd = i + _StrokeChunkCache.chunkSize;
        var allStrokes = true;
        for (var k = i; k < chunkEnd; k++) {
          final el = elements[k];
          if (el is! StrokeElement ||
              el.brush == BrushKind.tape ||
              (hasDynamicMasks &&
                  (el.id == hiddenElementId ||
                      hiddenElementIds.contains(el.id) ||
                      audioDimmedElementIds.contains(el.id)))) {
            allStrokes = false;
            break;
          }
        }
        if (allStrokes) {
          flushPendingRun();
          final first = elements[i] as StrokeElement;
          final last = elements[chunkEnd - 1] as StrokeElement;
          final chunkKey = (
            layer.id,
            i,
            first.id,
            last.id,
            _StrokeChunkCache.chunkSize,
            identityHashCode(document.brushes),
            darkSurface,
            (layer.opacity * 1000).round(),
          );
          var entry = _StrokeChunkCache.get(
            chunkKey,
            elements,
            i,
            grainVersion,
          );
          if (entry == null) {
            Rect? union;
            final rec = ui.PictureRecorder();
            final chunkCanvas = Canvas(rec);
            final refs = <WeakReference<StrokeElement>>[];
            final chunkRun = <({StrokeElement stroke, double layerOpacity})>[];
            for (var k = i; k < chunkEnd; k++) {
              final stroke = elements[k] as StrokeElement;
              refs.add(WeakReference(stroke));
              final b = stroke.bounds;
              if (!b.isEmpty) {
                union = union == null ? b : union.expandToInclude(b);
              }
              chunkRun.add((stroke: stroke, layerOpacity: layer.opacity));
            }
            _paintBatchedStrokeRun(
              chunkCanvas,
              chunkRun,
              document.brushes,
              darkSurface: darkSurface,
            );
            entry = _StrokeChunkEntry(
              strokes: refs,
              grainVersion: grainVersion,
              picture: rec.endRecording(),
              bounds: union ?? Rect.zero,
            );
            _StrokeChunkCache.put(chunkKey, entry);
          }
          if (visibleWorld == null ||
              entry.bounds.inflate(24).overlaps(visibleWorld)) {
            canvas.drawPicture(entry.picture);
          }
          i = chunkEnd;
          continue;
        }
      }

      final element = elements[i++];
      if (hiddenElementId != null && element.id == hiddenElementId) continue;
      if (hiddenElementIds.isNotEmpty &&
          hiddenElementIds.contains(element.id)) {
        continue;
      }
      if (visibleWorld != null) {
        final bounds = visualElementBounds(element);
        if (!bounds.inflate(24).overlaps(visibleWorld)) continue;
      }
      final dimFactor =
          audioDimmedElementIds.isNotEmpty &&
              audioDimmedElementIds.contains(element.id)
          ? 0.22
          : 1.0;
      if (element is StrokeElement) {
        if (!paintStrokes) continue;
        if (!element.highlighter && element.brush == BrushKind.tape) {
          flushPendingRun();
          paintStroke(
            canvas,
            element,
            layer.opacity * dimFactor,
            document.brushes,
            darkSurface: darkSurface,
            tapeRevealed: revealedTapeIds.contains(element.id),
          );
        } else {
          pendingRun.add((
            stroke: element,
            layerOpacity: layer.opacity * dimFactor,
          ));
        }
        continue;
      }
      flushPendingRun();
      switch (element) {
        case StrokeElement():
          break;
        case TextElement():
          final rot = normalizeElementRotation(element.rotation);
          if (rot > 1e-4 && (360.0 - rot) > 1e-4) {
            final b = element.bounds;
            canvas.save();
            canvas.translate(b.center.dx, b.center.dy);
            canvas.rotate(rot * math.pi / 180);
            paintTextBlock(
              canvas,
              rect: Rect.fromCenter(center: Offset.zero, width: b.width, height: b.height),
              markdown: element.markdown,
              fontSize: element.fontSize,
              lineHeight: element.lineHeight,
              color: element.color,
              align: element.align,
              opacity: layer.opacity * element.opacity * dimFactor,
              cardTint: element.cardTint,
              darkSurface: darkSurface,
            );
            canvas.restore();
          } else {
            paintTextBlock(
              canvas,
              rect: element.bounds,
              markdown: element.markdown,
              fontSize: element.fontSize,
              lineHeight: element.lineHeight,
              color: element.color,
              align: element.align,
              opacity: layer.opacity * element.opacity * dimFactor,
              cardTint: element.cardTint,
              darkSurface: darkSurface,
            );
          }
        case ImageElement():
          paintImageElement(canvas, element, images[element.assetId], layer.opacity);
        case AttachmentElement():
          paintAttachmentElement(canvas, element, layer.opacity);
      }
    }
    flushPendingRun();
  }
}

/// Paints a complete paged or book page in page-point coordinates.
void paintPagedContent(
  Canvas canvas, {
  required DocumentMeta document,
  required PageModel page,
  required Map<String, ui.Image> images,
  BookRasterPage? raster,
  BookRasterTile? rasterTile,
  required bool paintBackground,
  required bool paintStrokes,
  Rect? visibleWorld,
  ReadingTheme readingTheme = ReadingTheme.paper,
  PaperTone paperTone = PaperTone.paper,
  String? hiddenElementId,
  Set<String> hiddenElementIds = const {},
  Set<String> revealedTapeIds = const {},
  Set<String> audioDimmedElementIds = const {},
}) {
  final pageRect = Rect.fromLTWH(0, 0, page.width, page.height);
  final expandedRect = page.expandedRect;
  final isBookSource = document.isBook && !page.isNotePage;
  final activeTheme = isBookSource ? readingTheme : ReadingTheme.paper;
  canvas.save();
  canvas.clipRect(expandedRect);
  if (paintBackground) {
    if (isBookSource) {
      if (!page.margins.isZero) {
        canvas.drawRect(
          expandedRect,
          Paint()..color = activeTheme.marginBackdropColor,
        );
      }
      canvas.drawRect(
        pageRect,
        Paint()..color = activeTheme.pageBackdropColor,
      );
      final cf = activeTheme.pageColorFilter;
      if (raster != null && !raster.isDisposed) {
        paintBookRaster(
          canvas,
          pageRect,
          raster,
          tile: rasterTile,
          colorFilter: cf,
        );
      } else if (page.sourceAssetId != null && images[page.sourceAssetId] != null) {
        final imgPaint = Paint()..filterQuality = FilterQuality.medium;
        if (cf != null) imgPaint.colorFilter = cf;
        canvas.drawImageRect(
          images[page.sourceAssetId]!,
          Rect.fromLTWH(
            0,
            0,
            images[page.sourceAssetId]!.width.toDouble(),
            images[page.sourceAssetId]!.height.toDouble(),
          ),
          pageRect,
          imgPaint,
        );
      }
      if (!page.margins.isZero) {
        canvas.drawRect(
          pageRect,
          Paint()
            ..color = (activeTheme.isDark
                    ? const Color(0xFFFFFFFF)
                    : AppColors.ruledLine)
                .withValues(alpha: activeTheme.isDark ? 0.16 : 0.55)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 0.75,
        );
      }
    } else {
      paintPaperBackground(
        canvas,
        expandedRect,
        page.background,
        worldOffset: expandedRect.topLeft,
        paperTone: paperTone,
      );
    }
  }
  paintPageLayers(
    canvas,
    document: document,
    page: page,
    images: images,
    paintStrokes: paintStrokes,
    visibleWorld: visibleWorld,
    darkSurface: isBookSource ? activeTheme.isDark : paperTone.isDark,
    hiddenElementId: hiddenElementId,
    hiddenElementIds: hiddenElementIds,
    revealedTapeIds: revealedTapeIds,
    audioDimmedElementIds: audioDimmedElementIds,
  );
  canvas.restore();
}

/// Paints a cropped world region of an infinite canvas (export/thumbnail).
void paintInfiniteRegionContent(
  Canvas canvas, {
  required DocumentMeta document,
  required PageModel page,
  required Map<String, ui.Image> images,
  required Rect region,
  required bool paintBackground,
  required bool paintStrokes,
}) {
  final local = Rect.fromLTWH(0, 0, region.width, region.height);
  canvas.save();
  canvas.clipRect(local);
  if (paintBackground) {
    paintPaperBackground(canvas, local, page.background, worldOffset: region.topLeft);
  }
  canvas.save();
  canvas.translate(-region.left, -region.top);
  paintPageLayers(
    canvas,
    document: document,
    page: page,
    images: images,
    paintStrokes: paintStrokes,
    visibleWorld: region,
  );
  canvas.restore();
  canvas.restore();
}
