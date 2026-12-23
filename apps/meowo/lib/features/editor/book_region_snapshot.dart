import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../ui/controls.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';

/// Encodes raw RGBA8888 pixels returned by native MuPDF `renderBookPageRgba`
/// into PNG bytes while guaranteeing immediate GPU/image disposal.
Future<Uint8List?> rgbaPixelsToPngBytes(
  Uint8List rgba,
  int width,
  int height,
) async {
  if (width <= 0 || height <= 0 || rgba.length < width * height * 4) {
    return null;
  }
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    rgba,
    width,
    height,
    ui.PixelFormat.rgba8888,
    completer.complete,
  );
  final image = await completer.future;
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data?.buffer.asUint8List();
  } finally {
    image.dispose();
  }
}

/// Interactive PDF/EPUB visual region snapshot dialog allowing users to frame
/// any diagram, equation, chart, or scanned paragraph and pin a high-DPI crop
/// straight onto the companion Infinite Study Board.
///
/// Clones [pageImage] internally and disposes the ref-counted clone only when
/// the dialog route fully unmounts after its exit transition (preventing
/// use-after-dispose during dismiss animations).
///
/// Returns the selected normalized rectangle in `[0, 1] x [0, 1]` page space,
/// or `null` when dismissed.
Future<Rect?> showBookRegionSnapshotDialog(
  BuildContext context, {
  required ui.Image pageImage,
  required String pageLabel,
}) {
  final ownedClone = pageImage.clone();
  return showMeowoDialog<Rect>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.78),
    builder: (ctx) => _BookRegionSnapshotDialog(
      ownedPageImage: ownedClone,
      pageLabel: pageLabel,
    ),
  );
}

enum _CropDragMode {
  none,
  move,
  marquee,
  topLeft,
  topRight,
  bottomLeft,
  bottomRight,
}

class _BookRegionSnapshotDialog extends StatefulWidget {
  const _BookRegionSnapshotDialog({
    required this.ownedPageImage,
    required this.pageLabel,
  });

  final ui.Image ownedPageImage;
  final String pageLabel;

  @override
  State<_BookRegionSnapshotDialog> createState() =>
      _BookRegionSnapshotDialogState();
}

class _BookRegionSnapshotDialogState extends State<_BookRegionSnapshotDialog> {
  // Normalized [0..1] crop rect; starts framed neatly at center 68% x 36%.
  Rect _normRect = const Rect.fromLTRB(0.16, 0.24, 0.84, 0.60);
  _CropDragMode _dragMode = _CropDragMode.none;
  Offset _lastLocal = Offset.zero;
  Offset _marqueeAnchorNorm = Offset.zero;

  static const double _minNormSpan = 0.08;

  @override
  void dispose() {
    widget.ownedPageImage.dispose();
    super.dispose();
  }

  _CropDragMode _hitTestMode(Offset local, Rect imageRect) {
    final cropPx = Rect.fromLTRB(
      imageRect.left + _normRect.left * imageRect.width,
      imageRect.top + _normRect.top * imageRect.height,
      imageRect.left + _normRect.right * imageRect.width,
      imageRect.top + _normRect.bottom * imageRect.height,
    );
    const handleR = 26.0;
    // Pick the nearest corner handle within handleR so small crop boxes never
    // shadow opposite corners.
    final corners = [
      (mode: _CropDragMode.topLeft, pt: cropPx.topLeft),
      (mode: _CropDragMode.topRight, pt: cropPx.topRight),
      (mode: _CropDragMode.bottomLeft, pt: cropPx.bottomLeft),
      (mode: _CropDragMode.bottomRight, pt: cropPx.bottomRight),
    ];
    _CropDragMode? bestCorner;
    var bestDist = handleR;
    for (final c in corners) {
      final d = (local - c.pt).distance;
      if (d <= bestDist) {
        bestDist = d;
        bestCorner = c.mode;
      }
    }
    if (bestCorner != null) return bestCorner;
    if (cropPx.contains(local)) {
      return _CropDragMode.move;
    }
    if (imageRect.contains(local) && imageRect.width > 1 && imageRect.height > 1) {
      _marqueeAnchorNorm = Offset(
        ((local.dx - imageRect.left) / imageRect.width).clamp(0.0, 1.0),
        ((local.dy - imageRect.top) / imageRect.height).clamp(0.0, 1.0),
      );
      return _CropDragMode.marquee;
    }
    return _CropDragMode.none;
  }

  void _applyDrag(Offset local, Offset deltaPx, Rect imageRect) {
    if (imageRect.width <= 1 || imageRect.height <= 1) return;
    if (_dragMode == _CropDragMode.marquee) {
      final curX =
          ((local.dx - imageRect.left) / imageRect.width).clamp(0.0, 1.0);
      final curY =
          ((local.dy - imageRect.top) / imageRect.height).clamp(0.0, 1.0);
      var l = math.min(_marqueeAnchorNorm.dx, curX);
      var r = math.max(_marqueeAnchorNorm.dx, curX);
      var t = math.min(_marqueeAnchorNorm.dy, curY);
      var b = math.max(_marqueeAnchorNorm.dy, curY);
      if (r - l < _minNormSpan) {
        r = math.min(1.0, l + _minNormSpan);
        l = math.max(0.0, r - _minNormSpan);
      }
      if (b - t < _minNormSpan) {
        b = math.min(1.0, t + _minNormSpan);
        t = math.max(0.0, b - _minNormSpan);
      }
      setState(() => _normRect = Rect.fromLTRB(l, t, r, b));
      return;
    }
    final dx = deltaPx.dx / imageRect.width;
    final dy = deltaPx.dy / imageRect.height;
    var l = _normRect.left;
    var t = _normRect.top;
    var r = _normRect.right;
    var b = _normRect.bottom;
    switch (_dragMode) {
      case _CropDragMode.none:
      case _CropDragMode.marquee:
        return;
      case _CropDragMode.move:
        final w = r - l;
        final h = b - t;
        l = (l + dx).clamp(0.0, 1.0 - w);
        t = (t + dy).clamp(0.0, 1.0 - h);
        r = l + w;
        b = t + h;
      case _CropDragMode.topLeft:
        l = (l + dx).clamp(0.0, r - _minNormSpan);
        t = (t + dy).clamp(0.0, b - _minNormSpan);
      case _CropDragMode.topRight:
        r = (r + dx).clamp(l + _minNormSpan, 1.0);
        t = (t + dy).clamp(0.0, b - _minNormSpan);
      case _CropDragMode.bottomLeft:
        l = (l + dx).clamp(0.0, r - _minNormSpan);
        b = (b + dy).clamp(t + _minNormSpan, 1.0);
      case _CropDragMode.bottomRight:
        r = (r + dx).clamp(l + _minNormSpan, 1.0);
        b = (b + dy).clamp(t + _minNormSpan, 1.0);
    }
    setState(() {
      _normRect = Rect.fromLTRB(l, t, r, b);
    });
  }

  Rect _fittedImageRect(Size box) {
    if (box.width <= 0 || box.height <= 0) return Rect.zero;
    final imgW = math.max(1, widget.ownedPageImage.width).toDouble();
    final imgH = math.max(1, widget.ownedPageImage.height).toDouble();
    final scale = math.min(box.width / imgW, box.height / imgH);
    final w = imgW * scale;
    final h = imgH * scale;
    return Rect.fromLTWH((box.width - w) * 0.5, (box.height - h) * 0.5, w, h);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final tt = Theme.of(context).textTheme;
    final pctW = (_normRect.width * 100).round();
    final pctH = (_normRect.height * 100).round();
    return Dialog(
      key: const ValueKey('book-region-snapshot-dialog'),
      insetPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
      backgroundColor: MeowoSurface.floatingColor(scheme),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(22),
        side: BorderSide(
          color: MeowoSurface.dividerColor(scheme),
          width: 0.85,
        ),
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 780),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Expanded(
                    child: MeowoDialogHeader(
                      icon: Icons.crop_free_rounded,
                      title:
                          '${l10n.regionSnapshotTitle} · ${widget.pageLabel}',
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    tooltip: l10n.cancel,
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.of(context).pop(),
                    icon: const Icon(Icons.close, size: 20),
                  ),
                ],
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    l10n.regionSnapshotHint,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: tt.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ),
              ),
              Expanded(
                child: LayoutBuilder(
                  builder: (ctx, constraints) {
                    final box = Size(
                      math.max(1.0, constraints.maxWidth),
                      math.max(1.0, constraints.maxHeight),
                    );
                    final imageRect = _fittedImageRect(box);
                    return Semantics(
                      label: '${l10n.regionSnapshotTitle} $pctW% × $pctH%',
                      child: ClipRect(
                        child: GestureDetector(
                          onPanStart: (details) {
                            _dragMode = _hitTestMode(
                              details.localPosition,
                              imageRect,
                            );
                            _lastLocal = details.localPosition;
                          },
                          onPanUpdate: (details) {
                            final delta = details.localPosition - _lastLocal;
                            _lastLocal = details.localPosition;
                            _applyDrag(details.localPosition, delta, imageRect);
                          },
                          onPanEnd: (_) => _dragMode = _CropDragMode.none,
                          onPanCancel: () => _dragMode = _CropDragMode.none,
                          child: CustomPaint(
                            size: box,
                            painter: _RegionCropPainter(
                              image: widget.ownedPageImage,
                              imageRect: imageRect,
                              normRect: _normRect,
                              accent: scheme.primary,
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: Wrap(
                  alignment: WrapAlignment.end,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(l10n.cancel),
                    ),
                    FilledButton.icon(
                      key: const ValueKey('region-snapshot-confirm'),
                      onPressed: () => Navigator.of(context).pop(_normRect),
                      icon: const Icon(Icons.copy_rounded, size: 18),
                      label: Text(
                        l10n.copy,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RegionCropPainter extends CustomPainter {
  const _RegionCropPainter({
    required this.image,
    required this.imageRect,
    required this.normRect,
    required this.accent,
  });

  final ui.Image image;
  final Rect imageRect;
  final Rect normRect;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    if (imageRect.isEmpty) return;
    final src = Rect.fromLTWH(
      0,
      0,
      image.width.toDouble(),
      image.height.toDouble(),
    );
    canvas.drawImageRect(
      image,
      src,
      imageRect,
      Paint()..filterQuality = FilterQuality.medium,
    );

    final crop = Rect.fromLTRB(
      imageRect.left + normRect.left * imageRect.width,
      imageRect.top + normRect.top * imageRect.height,
      imageRect.left + normRect.right * imageRect.width,
      imageRect.top + normRect.bottom * imageRect.height,
    );

    // Dimmed scrim outside the selected crop region using even-odd path.
    final scrimPath = Path()
      ..addRect(imageRect)
      ..addRect(crop)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(
      scrimPath,
      Paint()..color = Colors.black.withValues(alpha: 0.48),
    );

    // Crisp crop border.
    canvas.drawRect(
      crop,
      Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2,
    );

    // Subtle rule-of-thirds guides inside crop box.
    final guidePaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.35)
      ..strokeWidth = 0.8;
    for (var i = 1; i <= 2; i++) {
      final gx = crop.left + crop.width * (i / 3);
      final gy = crop.top + crop.height * (i / 3);
      canvas.drawLine(Offset(gx, crop.top), Offset(gx, crop.bottom), guidePaint);
      canvas.drawLine(Offset(crop.left, gy), Offset(crop.right, gy), guidePaint);
    }

    // 4 circular corner drag handles.
    final handleFill = Paint()..color = Colors.white;
    final handleStroke = Paint()
      ..color = accent
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.6;
    for (final corner in [
      crop.topLeft,
      crop.topRight,
      crop.bottomLeft,
      crop.bottomRight,
    ]) {
      canvas.drawCircle(corner, 8.5, handleFill);
      canvas.drawCircle(corner, 8.5, handleStroke);
    }
  }

  @override
  bool shouldRepaint(covariant _RegionCropPainter old) =>
      old.image != image ||
      old.imageRect != imageRect ||
      old.normRect != normRect ||
      old.accent != accent;
}
