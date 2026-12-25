import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show setEquals;
import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/surfaces.dart';
import 'ink_geometry.dart';

/// Live interactive Spatial Minimap for Infinite Study Boards & Mindmaps.
///
/// Renders color-tinted card footprints, connector curves, and the live camera
/// viewport frame. Tapping or dragging anywhere on the minimap immediately
/// centers the Infinite Canvas on that world coordinate!
class SpatialMinimap extends StatefulWidget {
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

  @override
  State<SpatialMinimap> createState() => _SpatialMinimapState();
}

class _SpatialMinimapState extends State<SpatialMinimap> {
  PageModel? _boundsPage;
  Set<String> _boundsHidden = const {};
  Rect _cachedContentBounds = const Rect.fromLTWH(0, 0, 1000, 700);

  ui.Picture? _staticPicture;
  final List<ui.Picture> _retiredPictures = [];
  bool _retireScheduled = false;
  PageModel? _picPage;
  Set<String> _picHidden = const {};
  Rect _picWorldBounds = Rect.zero;
  bool _picDarkSurface = false;
  Color _picPrimary = const Color(0x00000000);
  Color _picStroke = const Color(0x00000000);

  void _retirePicture(ui.Picture? picture) {
    if (picture == null) return;
    _retiredPictures.add(picture);
    if (_retireScheduled) return;
    _retireScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _retireScheduled = false;
      for (final old in _retiredPictures) {
        old.dispose();
      }
      _retiredPictures.clear();
    });
  }

  @override
  void dispose() {
    _staticPicture?.dispose();
    _staticPicture = null;
    for (final old in _retiredPictures) {
      old.dispose();
    }
    _retiredPictures.clear();
    super.dispose();
  }

  Rect _worldBounds() {
    if (!identical(_boundsPage, widget.page) ||
        (!identical(_boundsHidden, widget.hiddenIds) &&
            !setEquals(_boundsHidden, widget.hiddenIds))) {
      _boundsPage = widget.page;
      _boundsHidden = Set<String>.unmodifiable(widget.hiddenIds);
      _cachedContentBounds = infiniteContentBounds(
        widget.page,
        padding: 64,
        hiddenIds: _boundsHidden,
      );
    }
    var bounds = _cachedContentBounds;
    final vis = widget.visibleWorldRect;
    if (vis.isFinite && !vis.isEmpty) {
      bounds = bounds.expandToInclude(vis);
    }
    return bounds;
  }

  ui.Picture _staticPictureFor({
    required Rect worldBounds,
    required Color primaryColor,
    required Color strokeColor,
  }) {
    final existing = _staticPicture;
    if (existing != null &&
        identical(_picPage, widget.page) &&
        (identical(_picHidden, widget.hiddenIds) ||
            setEquals(_picHidden, widget.hiddenIds)) &&
        _picWorldBounds == worldBounds &&
        _picDarkSurface == widget.darkSurface &&
        _picPrimary == primaryColor &&
        _picStroke == strokeColor) {
      return existing;
    }
    _staticPicture = null;
    _retirePicture(existing);
    const pad = SpatialMinimap._pad;
    const width = SpatialMinimap._width;
    const height = SpatialMinimap._height;
    final innerW = math.max(1.0, width - pad * 2);
    final innerH = math.max(1.0, height - pad * 2);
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

    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final connPaint = Paint()
      ..color = strokeColor.withValues(alpha: 0.42)
      ..strokeWidth = 0.9
      ..style = PaintingStyle.stroke;
    final itemPaint = Paint();

    var drawn = 0;
    for (final layer in widget.page.layers) {
      if (!layer.visible) continue;
      for (final el in layer.elements) {
        if (drawn > 400) break;
        if (widget.hiddenIds.contains(el.id)) continue;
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
              ? el.cardTint.borderColor(darkSurface: widget.darkSurface)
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

    final recorded = recorder.endRecording();
    _staticPicture = recorded;
    _picPage = widget.page;
    _picHidden = Set<String>.unmodifiable(widget.hiddenIds);
    _picWorldBounds = worldBounds;
    _picDarkSurface = widget.darkSurface;
    _picPrimary = primaryColor;
    _picStroke = strokeColor;
    return recorded;
  }

  void _handleLocalPointer(Offset local, Rect world) {
    final innerW = SpatialMinimap._width - SpatialMinimap._pad * 2;
    final innerH = SpatialMinimap._height - SpatialMinimap._pad * 2;
    final scale = math.min(
      innerW / math.max(1.0, world.width),
      innerH / math.max(1.0, world.height),
    );
    final drawnW = world.width * scale;
    final drawnH = world.height * scale;
    final originX = SpatialMinimap._pad + (innerW - drawnW) * 0.5;
    final originY = SpatialMinimap._pad + (innerH - drawnH) * 0.5;
    final wx = world.left + (local.dx - originX) / math.max(1e-6, scale);
    final wy = world.top + (local.dy - originY) / math.max(1e-6, scale);
    if (wx.isFinite && wy.isFinite) {
      widget.onJumpToWorldPoint(Offset(wx, wy));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final world = _worldBounds();
    final contentBounds = _cachedContentBounds;
    final staticPicture = _staticPictureFor(
      worldBounds: contentBounds,
      primaryColor: scheme.primary,
      strokeColor: scheme.onSurfaceVariant,
    );

    return Semantics(
      label: l10n.spatialMinimap,
      child: Material(
        key: const ValueKey('spatial-minimap'),
        color: MeowoSurface.floatingColor(scheme).withValues(alpha: 0.94),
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
          width: SpatialMinimap._width,
          height: SpatialMinimap._height,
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
                      staticPicture: staticPicture,
                      worldBounds: world,
                      contentBounds: contentBounds,
                      visibleWorldRect: widget.visibleWorldRect,
                      primaryColor: scheme.primary,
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
                    onTap: widget.onClose,
                    child: Container(
                      width: 28,
                      height: 28,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: MeowoSurface.floatingTileColor(scheme),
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
    required this.staticPicture,
    required this.worldBounds,
    required this.visibleWorldRect,
    required this.primaryColor,
    required this.contentBounds,
  });

  final ui.Picture staticPicture;
  final Rect worldBounds;
  final Rect visibleWorldRect;
  final Color primaryColor;
  final Rect contentBounds;

  @override
  void paint(Canvas canvas, Size size) {
    const pad = SpatialMinimap._pad;
    final innerW = math.max(1.0, size.width - pad * 2);
    final innerH = math.max(1.0, size.height - pad * 2);
    final scaleC = math.min(
      innerW / math.max(1.0, contentBounds.width),
      innerH / math.max(1.0, contentBounds.height),
    );
    final originCX = pad + (innerW - contentBounds.width * scaleC) * 0.5;
    final originCY = pad + (innerH - contentBounds.height * scaleC) * 0.5;
    final scaleF = math.min(
      innerW / math.max(1.0, worldBounds.width),
      innerH / math.max(1.0, worldBounds.height),
    );
    final originFX = pad + (innerW - worldBounds.width * scaleF) * 0.5;
    final originFY = pad + (innerH - worldBounds.height * scaleF) * 0.5;
    final ratio = scaleF / math.max(1e-6, scaleC);
    final tx = originFX +
        (contentBounds.left - worldBounds.left) * scaleF -
        originCX * ratio;
    final ty = originFY +
        (contentBounds.top - worldBounds.top) * scaleF -
        originCY * ratio;
    canvas.save();
    canvas.translate(tx, ty);
    canvas.scale(ratio);
    canvas.drawPicture(staticPicture);
    canvas.restore();

    // Live camera viewport frame!
    if (visibleWorldRect.isFinite && !visibleWorldRect.isEmpty) {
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

      final vr = Rect.fromLTRB(
        originX + (visibleWorldRect.left - worldBounds.left) * scale,
        originY + (visibleWorldRect.top - worldBounds.top) * scale,
        originX + (visibleWorldRect.right - worldBounds.left) * scale,
        originY + (visibleWorldRect.bottom - worldBounds.top) * scale,
      ).intersect(Offset.zero & size);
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
    return !identical(oldDelegate.staticPicture, staticPicture) ||
        oldDelegate.worldBounds != worldBounds ||
        oldDelegate.visibleWorldRect != visibleWorldRect ||
        oldDelegate.primaryColor != primaryColor ||
        oldDelegate.contentBounds != contentBounds;
  }
}
