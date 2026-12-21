import 'package:flutter/material.dart';

/// Shared surface, elevation, and neutral image-outline recipes.
///
/// Light mode uses layered ambient elevation shadows for depth; dark mode
/// replaces vanishing depth shadows with crisp pure-white hairline rims.
/// Content images receive pure black/white 1px inner outlines so palette tints
/// never bleed as colored fringes along artwork edges.
abstract final class MeowoSurface {
  static List<BoxShadow> elevatedShadows(
    BuildContext context, {
    bool floating = false,
  }) {
    final isLight = Theme.of(context).brightness == Brightness.light;
    if (!isLight) {
      return const [];
    }
    if (floating) {
      return [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.06),
          blurRadius: 1,
          spreadRadius: 0.5,
        ),
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.06),
          blurRadius: 4,
          offset: const Offset(0, 2),
        ),
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.08),
          blurRadius: 20,
          offset: const Offset(0, 6),
        ),
      ];
    }
    return [
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.05),
        blurRadius: 1,
        spreadRadius: 0.5,
      ),
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.05),
        blurRadius: 3,
        offset: const Offset(0, 1),
      ),
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.04),
        blurRadius: 8,
        offset: const Offset(0, 3),
      ),
    ];
  }

  static Border hairlineBorder(BuildContext context, {bool strong = false}) {
    final isLight = Theme.of(context).brightness == Brightness.light;
    if (isLight) {
      return Border.all(
        color: Colors.black.withValues(alpha: strong ? 0.10 : 0.07),
        width: 0.9,
      );
    }
    return Border.all(
      color: Colors.white.withValues(alpha: strong ? 0.14 : 0.09),
      width: 0.9,
    );
  }

  static BoxDecoration floatingGlassDecoration(
    BuildContext context, {
    required double radius,
    double lightAlpha = 0.86,
    double darkAlpha = 0.84,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final isLight = scheme.brightness == Brightness.light;
    return BoxDecoration(
      color: scheme.surfaceContainerLowest.withValues(
        alpha: isLight ? lightAlpha : darkAlpha,
      ),
      borderRadius: BorderRadius.circular(radius),
      border: hairlineBorder(context),
      boxShadow: elevatedShadows(context, floating: true),
    );
  }

  /// Pure neutral 1px inset outline for raster book covers and thumbnails.
  static Widget imageInnerOutline(
    BuildContext context, {
    required BorderRadius borderRadius,
  }) {
    final isLight = Theme.of(context).brightness == Brightness.light;
    return IgnorePointer(
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: borderRadius,
          border: Border.all(
            color: (isLight ? Colors.black : Colors.white).withValues(
              alpha: 0.10,
            ),
            width: 1.0,
          ),
        ),
      ),
    );
  }
}
