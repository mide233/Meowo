import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/controls.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';
import 'ink_geometry.dart';
import 'page_painter.dart';

class ImageEditResult {
  const ImageEditResult({
    required this.crop,
    required this.rotation,
    required this.flipH,
    required this.flipV,
  });

  final Rect crop;
  final int rotation;
  final bool flipH;
  final bool flipV;
}

Future<ImageEditResult?> showImageEditorDialog(
  BuildContext context, {
  required ui.Image image,
  required ImageElement element,
}) {
  return showMeowoDialog<ImageEditResult>(
    context: context,
    builder: (context) => _ImageEditDialog(image: image, element: element),
  );
}

class _ImageEditDialog extends StatefulWidget {
  const _ImageEditDialog({required this.image, required this.element});
  final ui.Image image;
  final ImageElement element;

  @override
  State<_ImageEditDialog> createState() => _ImageEditDialogState();
}

class _ImageEditDialogState extends State<_ImageEditDialog> {
  late double _left = widget.element.cropLeft;
  late double _top = widget.element.cropTop;
  late double _right = widget.element.cropRight;
  late double _bottom = widget.element.cropBottom;
  late int _rotation = normalizeImageRotation(widget.element.rotation.round());
  late bool _flipH = widget.element.flipH;
  late bool _flipV = widget.element.flipV;

  static const double _minFraction = 0.05;

  void _reset() {
    setState(() {
      _left = 0;
      _top = 0;
      _right = 1;
      _bottom = 1;
      _rotation = 0;
      _flipH = false;
      _flipV = false;
    });
  }

  void _setLeft(double value) {
    setState(() => _left = value.clamp(0.0, _right - _minFraction).toDouble());
  }

  void _setRight(double value) {
    setState(() => _right = value.clamp(_left + _minFraction, 1.0).toDouble());
  }

  void _setTop(double value) {
    setState(() => _top = value.clamp(0.0, _bottom - _minFraction).toDouble());
  }

  void _setBottom(double value) {
    setState(() => _bottom = value.clamp(_top + _minFraction, 1.0).toDouble());
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    return AlertDialog(
      titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 12),
      contentPadding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
      actionsPadding: const EdgeInsets.fromLTRB(22, 8, 22, 18),
      title: MeowoDialogHeader(
        icon: Icons.crop_rotate_rounded,
        title: l10n.imageEditTitle,
      ),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                height: 220,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: MeowoSurface.cardColor(scheme),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: CustomPaint(
                  painter: _PreviewPainter(
                    image: widget.image,
                    crop: Rect.fromLTRB(_left, _top, _right, _bottom),
                    rotation: _rotation,
                    flipH: _flipH,
                    flipV: _flipV,
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                alignment: WrapAlignment.center,
                children: [
                  IconButton(
                    tooltip: l10n.rotateLeft,
                    onPressed: () => setState(() => _rotation = (_rotation + 270) % 360),
                    icon: const Icon(Icons.rotate_left),
                  ),
                  IconButton(
                    tooltip: l10n.rotateRight,
                    onPressed: () => setState(() => _rotation = (_rotation + 90) % 360),
                    icon: const Icon(Icons.rotate_right),
                  ),
                  IconButton(
                    tooltip: l10n.flipHorizontal,
                    isSelected: _flipH,
                    style: IconButton.styleFrom(
                      backgroundColor: _flipH ? scheme.secondaryContainer : null,
                    ),
                    onPressed: () => setState(() => _flipH = !_flipH),
                    icon: const Icon(Icons.flip),
                  ),
                  IconButton(
                    tooltip: l10n.flipVertical,
                    isSelected: _flipV,
                    style: IconButton.styleFrom(
                      backgroundColor: _flipV ? scheme.secondaryContainer : null,
                    ),
                    onPressed: () => setState(() => _flipV = !_flipV),
                    icon: const Icon(Icons.flip_camera_android),
                  ),
                  IconButton(
                    tooltip: l10n.reset,
                    onPressed: _reset,
                    icon: const Icon(Icons.restart_alt_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _CropSlider(label: l10n.cropLeft, value: _left, onChanged: _setLeft),
              _CropSlider(label: l10n.cropRight, value: _right, onChanged: _setRight),
              _CropSlider(label: l10n.cropTop, value: _top, onChanged: _setTop),
              _CropSlider(label: l10n.cropBottom, value: _bottom, onChanged: _setBottom),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: Text(l10n.cancel)),
        FilledButton(
          onPressed: () => Navigator.pop(
            context,
            ImageEditResult(
              crop: Rect.fromLTRB(_left, _top, _right, _bottom),
              rotation: _rotation,
              flipH: _flipH,
              flipV: _flipV,
            ),
          ),
          child: Text(l10n.apply),
        ),
      ],
    );
  }
}

class _CropSlider extends StatelessWidget {
  const _CropSlider({required this.label, required this.value, required this.onChanged});
  final String label;
  final double value;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final pct = (value * 100).round();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 64,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: MeowoType.captionStyle(scheme.onSurface),
            ),
          ),
          Expanded(
            child: MeowoExpressiveSlider(
              value: value.clamp(0.0, 1.0),
              min: 0,
              max: 1,
              trackHeight: 8.0,
              thumbHeight: 22.0,
              semanticLabel: '$label $pct%',
              onChanged: onChanged,
            ),
          ),
          SizedBox(
            width: 52,
            child: Text(
              '$pct%',
              textAlign: TextAlign.end,
              maxLines: 1,
              style: MeowoType.captionStyle(
                pct > 0 ? scheme.primary : scheme.onSurfaceVariant,
                tabularFigures: true,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PreviewPainter extends CustomPainter {
  _PreviewPainter({
    required this.image,
    required this.crop,
    required this.rotation,
    required this.flipH,
    required this.flipV,
  });

  final ui.Image image;
  final Rect crop;
  final int rotation;
  final bool flipH;
  final bool flipV;

  @override
  void paint(Canvas canvas, Size size) {
    final sourceAspect = crop.width * image.width / (crop.height * image.height);
    final normalizedRotation = normalizeImageRotation(rotation);
    final rotated = normalizedRotation == 90 || normalizedRotation == 270;
    final maxWidth = size.width * 0.86;
    final maxHeight = size.height * 0.86;
    double width;
    double height;
    if (!rotated) {
      width = maxWidth;
      height = width / sourceAspect;
      if (height > maxHeight) {
        height = maxHeight;
        width = height * sourceAspect;
      }
    } else {
      // paintImageElementContent draws into a width x height target and then
      // rotates it around the center, so the visual box becomes height x width.
      // Solve for a destination whose rotated box fits inside maxWidth/maxHeight.
      height = maxWidth;
      width = height * sourceAspect;
      if (width > maxHeight) {
        width = maxHeight;
        height = width / sourceAspect;
      }
    }
    final destination = Rect.fromCenter(center: size.center(Offset.zero), width: width, height: height);
    paintImageElementContent(
      canvas,
      destination,
      image,
      crop: crop,
      rotation: rotation,
      flipH: flipH,
      flipV: flipV,
      opacity: 1,
    );
  }

  @override
  bool shouldRepaint(covariant _PreviewPainter oldDelegate) =>
      oldDelegate.image != image ||
      oldDelegate.crop != crop ||
      oldDelegate.rotation != rotation ||
      oldDelegate.flipH != flipH ||
      oldDelegate.flipV != flipV;
}
