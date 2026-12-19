import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../ui/theme.dart';
import 'book_vector.dart';
import 'ink_geometry.dart';

final RegExp _markdownHeadingPattern = RegExp(r'^#{1,6}\s*', multiLine: true);
final RegExp _markdownFencePattern = RegExp(r'```[^\n]*\n?');
final RegExp _markdownInlineCodePattern = RegExp(r'`([^`]*)`');
final RegExp _markdownLinkPattern = RegExp(r'\[([^\]]+)\]\([^)]+\)');

String plainTextFromMarkdown(String markdown) {
  var text = markdown;
  text = text.replaceAllMapped(_markdownHeadingPattern, (_) => '');
  text = text.replaceAllMapped(_markdownFencePattern, (_) => '');
  text = text.replaceAllMapped(_markdownInlineCodePattern, (m) => m[1] ?? '');
  text = text.replaceAll('**', '').replaceAll('__', '').replaceAll('~~', '');
  text = text.replaceAllMapped(_markdownLinkPattern, (m) => m[1] ?? '');
  return text;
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
}) {
  canvas.drawRect(rect, Paint()..color = AppColors.paper);
  if (background == PageBackground.blank) return;
  final linePaint = Paint()
    ..color = AppColors.ruledLine.withValues(alpha: 0.42)
    ..strokeWidth = 0.7;

  if (background == PageBackground.ruled) {
    const spacing = 28.0;
    final first = spacing - _positiveModulo(worldOffset.dy, spacing);
    for (double y = first; y < rect.height; y += spacing) {
      canvas.drawLine(Offset(rect.left, rect.top + y), Offset(rect.right, rect.top + y), linePaint);
    }
    return;
  }
  if (background == PageBackground.grid) {
    const spacing = 24.0;
    final firstY = spacing - _positiveModulo(worldOffset.dy, spacing);
    final firstX = spacing - _positiveModulo(worldOffset.dx, spacing);
    for (double y = firstY; y < rect.height; y += spacing) {
      canvas.drawLine(Offset(rect.left, rect.top + y), Offset(rect.right, rect.top + y), linePaint);
    }
    for (double x = firstX; x < rect.width; x += spacing) {
      canvas.drawLine(Offset(rect.left + x, rect.top), Offset(rect.left + x, rect.bottom), linePaint);
    }
    return;
  }
  const spacing = 24.0;
  final firstY = spacing - _positiveModulo(worldOffset.dy, spacing);
  final firstX = spacing - _positiveModulo(worldOffset.dx, spacing);
  final dot = Paint()..color = AppColors.ruledLine.withValues(alpha: 0.55);
  for (double y = firstY; y < rect.height; y += spacing) {
    for (double x = firstX; x < rect.width; x += spacing) {
      canvas.drawCircle(Offset(rect.left + x, rect.top + y), 0.9, dot);
    }
  }
}

/// Paints the infinite canvas backdrop in viewport coordinates.
void paintInfiniteBackdrop(
  Canvas canvas,
  Size size,
  PageBackground background,
  Offset viewOffset,
  double scale,
) {
  canvas.drawRect(Offset.zero & size, Paint()..color = AppColors.paper);
  if (background == PageBackground.blank) return;
  final spacing = background == PageBackground.ruled ? 28.0 : 24.0;
  final step = spacing * scale;
  if (step < 6) return;
  final fade = ((step - 6) / 10).clamp(0.0, 1.0);
  final linePaint = Paint()
    ..color = AppColors.ruledLine.withValues(alpha: 0.42 * fade)
    ..strokeWidth = 0.7;
  final startX = _positiveModulo(viewOffset.dx, step);
  final startY = _positiveModulo(viewOffset.dy, step);
  if (background == PageBackground.ruled) {
    for (double y = startY; y <= size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
    }
    return;
  }
  if (background == PageBackground.grid) {
    for (double y = startY; y <= size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), linePaint);
    }
    for (double x = startX; x <= size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), linePaint);
    }
    return;
  }
  final dot = Paint()..color = AppColors.ruledLine.withValues(alpha: 0.55 * fade);
  for (double y = startY; y <= size.height; y += step) {
    for (double x = startX; x <= size.width; x += step) {
      canvas.drawCircle(Offset(x, y), 0.9, dot);
    }
  }
}

List<Offset> _normalizeStrokeCurve(List<Offset> curve) {
  if (identical(curve, BrushSettings.defaultCurve)) {
    return BrushSettings.defaultCurve;
  }
  return normalizePressureCurve(curve);
}

double _applyNormalizedPressureCurve(double pressure, List<Offset> points) {
  final value = pressure.clamp(0.0, 1.0).toDouble();
  for (var i = 1; i < points.length; i++) {
    final a = points[i - 1];
    final b = points[i];
    if (value <= b.dx) {
      final span = b.dx - a.dx;
      if (span.abs() < 0.000001) return b.dy;
      final t = (value - a.dx) / span;
      return (a.dy + (b.dy - a.dy) * t).clamp(0.0, 1.0).toDouble();
    }
  }
  return points.last.dy.clamp(0.0, 1.0).toDouble();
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
}) {
  if (count <= 0 || opacity <= 0 || width <= 0) return;
  // Use plain source-over compositing for highlighters as well. Per-segment
  // BlendMode.multiply paths caused severe rasterizer stalls/ghosting on
  // Android GLES/Impeller; a translucent source-over stroke keeps highlighting
  // readable across platforms.
  final paint = Paint()
    ..color = highlighter
        ? color.withValues(alpha: (0.38 * opacity).clamp(0.0, 1.0))
        : color.withValues(alpha: opacity.clamp(0.0, 1.0))
    ..style = PaintingStyle.stroke
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  final normalizedCurve = _normalizeStrokeCurve(curve);
  if (count == 1) {
    final raw = strokePoints != null
        ? strokePoints.first.pressure
        : (pressures!.isNotEmpty ? pressures.first : 1.0);
    final pressure = _applyNormalizedPressureCurve(raw, normalizedCurve);
    final first = strokePoints != null
        ? strokePoints.first.offset
        : points!.first;
    canvas.drawCircle(
      first,
      width * (0.45 + pressure * 0.85) * 0.5,
      paint..style = PaintingStyle.fill,
    );
    return;
  }
  for (var i = 1; i < count; i++) {
    final double p;
    final double start;
    if (strokePoints != null) {
      p = strokePoints[i].pressure;
      start = strokePoints[i - 1].pressure;
    } else {
      final pressuresList = pressures!;
      final pressuresLength = pressuresList.length;
      p = pressuresLength > i ? pressuresList[i] : 1.0;
      start = pressuresLength > i - 1 ? pressuresList[i - 1] : p;
    }
    final pressure =
        ((_applyNormalizedPressureCurve(p, normalizedCurve) +
                    _applyNormalizedPressureCurve(start, normalizedCurve)) /
                2)
            .clamp(0.05, 1.0)
            .toDouble();
    paint.strokeWidth = width * (0.45 + pressure * 0.85);
    final previous = strokePoints != null
        ? strokePoints[i - 1].offset
        : points![i - 1];
    final current = strokePoints != null ? strokePoints[i].offset : points![i];
    canvas.drawLine(previous, current, paint);
  }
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
  );
}

void paintStroke(
  Canvas canvas,
  StrokeElement element,
  double layerOpacity,
  BrushSettings brushes,
) {
  _paintStrokeData(
    canvas,
    count: element.points.length,
    strokePoints: element.points,
    points: null,
    pressures: null,
    color: element.color,
    width: element.width,
    highlighter: element.highlighter,
    opacity: layerOpacity * element.opacity,
    curve: brushes.curveFor(element.highlighter),
  );
}

TextPainter _layoutText({
  required String text,
  required double fontSize,
  required double lineHeight,
  required Color color,
  required TextAlignment align,
  required double maxWidth,
  double opacity = 1,
}) {
  final painter = TextPainter(
    text: TextSpan(
      text: text.isEmpty ? ' ' : text,
      style: TextStyle(
        color: color.withValues(alpha: (color.a * opacity).clamp(0.0, 1.0)),
        fontSize: fontSize,
        height: lineHeight,
      ),
    ),
    textAlign: switch (align) {
      TextAlignment.center => TextAlign.center,
      TextAlignment.right => TextAlign.right,
      TextAlignment.left => TextAlign.left,
    },
    textDirection: TextDirection.ltr,
    maxLines: null,
  );
  painter.layout(maxWidth: maxWidth);
  return painter;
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
}) {
  if (rect.width <= 0 || rect.height <= 0) return;
  final painter = _layoutText(
    text: plainTextFromMarkdown(markdown),
    fontSize: fontSize,
    lineHeight: lineHeight,
    color: color,
    align: align,
    maxWidth: rect.width,
    opacity: opacity,
  );
  canvas.save();
  canvas.clipRect(rect);
  painter.paint(canvas, rect.topLeft);
  canvas.restore();
  if (showOverflowMarker && painter.height > rect.height + 0.5) {
    final marker = Paint()..color = AppColors.accent.withValues(alpha: opacity.clamp(0.0, 1.0));
    canvas.drawCircle(Offset(rect.right - 5, rect.bottom - 5), 3.5, marker);
  }
}

void paintBody(Canvas canvas, PageModel page, DocumentMeta document) {
  final body = page.body;
  if (body == null || document.isInfinite) return;
  final rect = Rect.fromLTWH(body.x, body.y, body.w, body.h);
  paintTextBlock(
    canvas,
    rect: rect,
    markdown: body.markdown,
    fontSize: body.fontSize,
    lineHeight: body.lineHeight,
    color: body.color,
    align: body.align,
    opacity: body.opacity,
  );
}

void paintImageElementContent(
  Canvas canvas,
  Rect destination,
  ui.Image image, {
  required Rect crop,
  required int rotation,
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
  final normalizedRotation = normalizeImageRotation(rotation);
  final paint = Paint()
    ..filterQuality = FilterQuality.medium
    ..color = Color.fromRGBO(255, 255, 255, opacity.clamp(0.0, 1.0));
  canvas.save();
  canvas.translate(destination.center.dx, destination.center.dy);
  if (normalizedRotation != 0) {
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
    _paintMissingImage(canvas, rect, opacity);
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
  final rect = element.bounds;
  if (rect.width <= 0 || rect.height <= 0) return;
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
}

void paintPageLayers(
  Canvas canvas, {
  required DocumentMeta document,
  required PageModel page,
  required Map<String, ui.Image> images,
  required bool paintStrokes,
  Rect? visibleWorld,
}) {
  if (!document.isInfinite) paintBody(canvas, page, document);
  for (final layer in page.layers) {
    if (!layer.visible || layer.opacity <= 0.01) continue;
    for (final element in layer.elements) {
      if (visibleWorld != null) {
        final bounds = visualElementBounds(element);
        if (!bounds.inflate(24).overlaps(visibleWorld)) continue;
      }
      switch (element) {
        case StrokeElement():
          if (paintStrokes) {
            paintStroke(canvas, element, layer.opacity, document.brushes);
          }
        case TextElement():
          paintTextBlock(
            canvas,
            rect: element.bounds,
            markdown: element.markdown,
            fontSize: element.fontSize,
            lineHeight: element.lineHeight,
            color: element.color,
            align: element.align,
            opacity: layer.opacity * element.opacity,
          );
        case ImageElement():
          paintImageElement(canvas, element, images[element.assetId], layer.opacity);
        case AttachmentElement():
          paintAttachmentElement(canvas, element, layer.opacity);
      }
    }
  }
}

/// Paints a complete paged or book page in page-point coordinates.
void paintPagedContent(
  Canvas canvas, {
  required DocumentMeta document,
  required PageModel page,
  required Map<String, ui.Image> images,
  BookVectorPage? vector,
  required bool paintBackground,
  required bool paintStrokes,
}) {
  final pageRect = Rect.fromLTWH(0, 0, page.width, page.height);
  canvas.save();
  canvas.clipRect(pageRect);
  if (paintBackground) {
    if (document.isBook && !page.isNotePage) {
      canvas.drawRect(pageRect, Paint()..color = Colors.white);
      if (vector != null) {
        paintBookVector(canvas, pageRect, vector);
      } else if (page.sourceAssetId != null && images[page.sourceAssetId] != null) {
        canvas.drawImageRect(
          images[page.sourceAssetId]!,
          Rect.fromLTWH(
            0,
            0,
            images[page.sourceAssetId]!.width.toDouble(),
            images[page.sourceAssetId]!.height.toDouble(),
          ),
          pageRect,
          Paint()..filterQuality = FilterQuality.medium,
        );
      }
    } else {
      paintPaperBackground(canvas, pageRect, page.background);
    }
  }
  paintPageLayers(
    canvas,
    document: document,
    page: page,
    images: images,
    paintStrokes: paintStrokes,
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
