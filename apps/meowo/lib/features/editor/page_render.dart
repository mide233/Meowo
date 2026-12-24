import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../core/models.dart';
import 'book_raster.dart';
import 'page_painter.dart';

bool pageHasRasterContent(PageModel page) {
  if (page.body != null) return true;
  for (final layer in page.layers) {
    if (!layer.visible || layer.opacity <= 0.01) continue;
    for (final element in layer.elements) {
      if (element is StrokeElement) continue;
      if (element.opacity > 0.01) return true;
    }
  }
  return false;
}

/// Whether the page needs a Flutter-rendered overlay for PDF export.
///
/// Normal and note pages always include their paper background. Source book
/// pages keep the PDF page as vector background, so they only need an overlay
/// when text, images or attachment cards are present.
bool pageNeedsOverlay(DocumentMeta document, PageModel page) {
  if (document.isBook && !page.isNotePage) return pageHasRasterContent(page);
  return true;
}

double _fitRatio({
  required double width,
  required double height,
  required double requested,
  required double maxDimension,
  required double maxPixels,
}) {
  var ratio = requested;
  ratio = math.min(ratio, maxDimension / math.max(1, width));
  ratio = math.min(ratio, maxDimension / math.max(1, height));
  ratio = math.min(ratio, math.sqrt(maxPixels / math.max(1, width * height)));
  return math.max(0.000001, ratio);
}

Future<Uint8List> _encodePicture(ui.Picture picture, int width, int height) async {
  final image = await picture.toImage(width, height);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    if (data == null) throw StateError('Unable to encode PNG');
    return data.buffer.asUint8List();
  } finally {
    image.dispose();
    picture.dispose();
  }
}

Future<Uint8List> _renderPagedContent({
  required DocumentMeta document,
  required PageModel page,
  required Map<String, ui.Image> images,
  BookRasterPage? raster,
  required double pixelRatio,
  required double maxDimension,
  required double maxPixels,
  required bool paintBackground,
  required bool paintStrokes,
}) {
  final totalW = page.expandedWidth;
  final totalH = page.expandedHeight;
  final ratio = _fitRatio(
    width: totalW,
    height: totalH,
    requested: pixelRatio,
    maxDimension: maxDimension,
    maxPixels: maxPixels,
  );
  final width = math.max(1, (totalW * ratio).round());
  final height = math.max(1, (totalH * ratio).round());
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.scale(ratio);
  if (!page.margins.isZero) {
    canvas.translate(page.margins.left, page.margins.top);
  }
  paintPagedContent(
    canvas,
    document: document,
    page: page,
    images: images,
    raster: raster,
    paintBackground: paintBackground,
    paintStrokes: paintStrokes,
  );
  return _encodePicture(recorder.endRecording(), width, height);
}

Future<Uint8List> renderPagedPagePng({
  required DocumentMeta document,
  required PageModel page,
  required Map<String, ui.Image> images,
  BookRasterPage? raster,
  required double pixelRatio,
  double maxDimension = 4096,
  double maxPixels = 12000000,
}) => _renderPagedContent(
  document: document,
  page: page,
  images: images,
  raster: raster,
  pixelRatio: pixelRatio,
  maxDimension: maxDimension,
  maxPixels: maxPixels,
  paintBackground: true,
  paintStrokes: true,
);

Future<Uint8List> renderInfiniteRegionPng({
  required DocumentMeta document,
  required PageModel page,
  required Map<String, ui.Image> images,
  required Rect region,
  double pixelRatio = 2,
  double maxDimension = 4096,
  double maxPixels = 12000000,
  bool paintStrokes = true,
  bool paintBackground = true,
}) async {
  final ratio = _fitRatio(
    width: region.width,
    height: region.height,
    requested: pixelRatio,
    maxDimension: maxDimension,
    maxPixels: maxPixels,
  );
  final width = math.max(1, (region.width * ratio).round());
  final height = math.max(1, (region.height * ratio).round());
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  canvas.scale(ratio);
  paintInfiniteRegionContent(
    canvas,
    document: document,
    page: page,
    images: images,
    region: region,
    paintBackground: paintBackground,
    paintStrokes: paintStrokes,
  );
  return _encodePicture(recorder.endRecording(), width, height);
}

/// Renders the non-stroke content used by vector PDF export.
///
/// Paged and note pages include the paper background; source book pages are
/// transparent and only contain text boxes, images and attachment icons.
Future<Uint8List> renderPageOverlayPng({
  required DocumentMeta document,
  required PageModel page,
  required Map<String, ui.Image> images,
  Rect? region,
  bool includeBackground = true,
  double dpi = 300,
}) async {
  final isMobile =
      defaultTargetPlatform == TargetPlatform.android ||
      defaultTargetPlatform == TargetPlatform.iOS;
  final double maxDim = isMobile ? 4096 : 8192;
  final double maxPx = isMobile ? 16000000 : 32000000;
  final requested = dpi / 72.0;
  if (document.isInfinite) {
    final area = region ?? Rect.fromLTWH(0, 0, page.width, page.height);
    return renderInfiniteRegionPng(
      document: document,
      page: page,
      images: images,
      region: area,
      pixelRatio: requested,
      maxDimension: maxDim,
      maxPixels: maxPx,
      paintStrokes: false,
      paintBackground: includeBackground,
    );
  }
  return _renderPagedContent(
    document: document,
    page: page,
    images: images,
    pixelRatio: requested,
    maxDimension: maxDim,
    maxPixels: maxPx,
    paintBackground: includeBackground,
    paintStrokes: false,
  );
}
