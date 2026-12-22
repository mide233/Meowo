import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import 'ink_geometry.dart';

/// Live interactive Spatial Minimap for Infinite Study Boards & Mindmaps.
///
/// Renders color-tinted card footprints, connector curves, and the live camera
/// viewport frame. Tapping or dragging anywhere on the minimap immediately
/// centers the Infinite Canvas on that world coordinate!
class SpatialMinimap extends StatelessWidget {
  const SpatialMinimap({
    super.key,
    required this.page,
    required this.hiddenIds,
    required this.visibleWorldRect,
    required this.darkSurface,
    required this.onJumpToWorldPoint,
    required this.onClose,
  });

  final PageModel page;
  final Set<String> hiddenIds;
  final Rect visibleWorldRect;
  final bool darkSurface;
  final ValueChanged<Offset> onJumpToWorldPoint;
  final VoidCallback onClose;

  static const double _width = 152.0;
  static const double _height = 98.0;
  static const double _pad = 8.0;

  Rect _worldBounds() {
    var bounds = infiniteContentBounds(
      page,
      padding: 64,
      hiddenIds: hiddenIds,
    );
    if (visibleWorldRect.isFinite && !visibleWorldRect.isEmpty) {
      bounds = bounds.expandToInclude(visibleWorldRect);
    }
    return bounds;
  }

  void _handleLocalPointer(Offset local, Rect world) {
    final innerW = _width - _pad * 2;
    final innerH = _height - _pad * 2;
    final scale = math.min(
      innerW / math.max(1.0, world.width),
      innerH / math.max(1.0, world.height),
    );
    final drawnW = world.width * scale;
    final drawnH = world.height * scale;
    final originX = _pad + (innerW - drawnW) * 0.5;
    final originY = _pad + (innerH - drawnH) * 0.5;
    final wx = world.left + (local.dx - originX) / math.max(1e-6, scale);
    final wy = world.top + (local.dy - originY) / math.max(1e-6, scale);
    if (wx.isFinite && wy.isFinite) {
      onJumpToWorldPoint(Offset(wx, wy));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final world = _worldBounds();

    return Semantics(
      label: l10n.spatialMinimap,
      child: Material(
        key: const ValueKey('spatial-minimap'),
        color: scheme.surfaceContainerHigh.withValues(alpha: 0.92),
        elevation: 4,
        shadowColor: scheme.shadow.withValues(alpha: 0.2),
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(
            color: scheme.outlineVariant.withValues(alpha: 0.7),
            width: 0.9,
          ),
        ),
        child: SizedBox(
          width: _width,
          height: _height,
          child: Stack(
            children: [
              Positioned.fill(
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapDown: (d) =>
                      _handleLocalPointer(d.localPosition, world),
                  onPanUpdate: (d) =>
                      _handleLocalPointer(d.localPosition, world),
                  child: CustomPaint(
                    painter: _SpatialMinimapPainter(
                      page: page,
                      hiddenIds: hiddenIds,
                      worldBounds: world,
                      visibleWorldRect: visibleWorldRect,
                      darkSurface: darkSurface,
                      primaryColor: scheme.primary,
                      strokeColor: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              Positioned(
                top: 2,
                right: 2,
                child: Semantics(
                  button: true,
                  label: l10n.close,
                  child: InkWell(
                    key: const ValueKey('spatial-minimap-close'),
                    customBorder: const CircleBorder(),
                    onTap: onClose,
                    child: Container(
                      width: 28,
                      height: 28,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHighest.withValues(
                          alpha: 0.88,
                        ),
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        Icons.close_rounded,
                        size: 14,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SpatialMinimapPainter extends CustomPainter {
  _SpatialMinimapPainter({
    required this.page,
    required this.hiddenIds,
    required this.worldBounds,
    required this.visibleWorldRect,
    required this.darkSurface,
    required this.primaryColor,
    required this.strokeColor,
  });

  final PageModel page;
  final Set<String> hiddenIds;
  final Rect worldBounds;
  final Rect visibleWorldRect;
  final bool darkSurface;
  final Color primaryColor;
  final Color strokeColor;

  @override
  void paint(Canvas canvas, Size size) {
    const pad = SpatialMinimap._pad;
    final innerW = math.max(1.0, size.width - pad * 2);
    final innerH = math.max(1.0, size.height - pad * 2);
    final scale = math.min(
      innerW / math.max(1.0, worldBounds.width),
      innerH / math.max(1.0, worldBounds.height),
    );
    final drawnW = worldBounds.width * scale;
    final drawnH = worldBounds.height * scale;
    final originX = pad + (innerW - drawnW) * 0.5;
    final originY = pad + (innerH - drawnH) * 0.5;

    Offset toLocal(Offset w) => Offset(
      originX + (w.dx - worldBounds.left) * scale,
      originY + (w.dy - worldBounds.top) * scale,
    );

    Rect toLocalRect(Rect r) => Rect.fromLTRB(
      originX + (r.left - worldBounds.left) * scale,
      originY + (r.top - worldBounds.top) * scale,
      originX + (r.right - worldBounds.left) * scale,
      originY + (r.bottom - worldBounds.top) * scale,
    );

    final connPaint = Paint()
      ..color = strokeColor.withValues(alpha: 0.42)
      ..strokeWidth = 0.9
      ..style = PaintingStyle.stroke;
    final itemPaint = Paint();

    var drawn = 0;
    for (final layer in page.layers) {
      if (!layer.visible) continue;
      for (final el in layer.elements) {
        if (drawn > 400) break;
        if (hiddenIds.contains(el.id)) continue;
        if (el is StrokeElement) {
          if (el.isConnector && el.points.length >= 2) {
            canvas.drawLine(
              toLocal(el.points.first.offset),
              toLocal(el.points.last.offset),
              connPaint,
            );
            drawn++;
          } else if (el.points.length >= 2) {
            final r = toLocalRect(el.bounds);
            itemPaint.color = el.color.withValues(alpha: 0.35);
            canvas.drawRect(r, itemPaint);
            drawn++;
          }
        } else if (el is TextElement) {
          final r = toLocalRect(el.visualBounds);
          final fill = el.cardTint != CardTint.none
              ? el.cardTint.borderColor(darkSurface: darkSurface)
              : primaryColor.withValues(alpha: 0.45);
          itemPaint.color = fill.withValues(alpha: 0.85);
          canvas.drawRRect(
            RRect.fromRectAndRadius(
              Rect.fromLTWH(
                r.left,
                r.top,
                math.max(3.0, r.width),
                math.max(2.5, r.height),
              ),
              const Radius.circular(1.5),
            ),
            itemPaint,
          );
          drawn++;
        } else {
          final r = toLocalRect(el.visualBounds);
          itemPaint.color = strokeColor.withValues(alpha: 0.5);
          canvas.drawRect(
            Rect.fromLTWH(
              r.left,
              r.top,
              math.max(3.0, r.width),
              math.max(2.5, r.height),
            ),
            itemPaint,
          );
          drawn++;
        }
      }
    }

    // Live camera viewport frame!
    if (visibleWorldRect.isFinite && !visibleWorldRect.isEmpty) {
      final vr = toLocalRect(visibleWorldRect).intersect(Offset.zero & size);
      if (!vr.isEmpty) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(vr, const Radius.circular(3)),
          Paint()..color = primaryColor.withValues(alpha: 0.14),
        );
        canvas.drawRRect(
          RRect.fromRectAndRadius(vr, const Radius.circular(3)),
          Paint()
            ..color = primaryColor.withValues(alpha: 0.88)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.4,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SpatialMinimapPainter oldDelegate) {
    return !identical(oldDelegate.page, page) ||
        oldDelegate.hiddenIds != hiddenIds ||
        oldDelegate.worldBounds != worldBounds ||
        oldDelegate.visibleWorldRect != visibleWorldRect ||
        oldDelegate.darkSurface != darkSurface ||
        oldDelegate.primaryColor != primaryColor;
  }
}
