import 'package:flutter/material.dart';

/// Shared tonal surface hierarchy, continuous superellipse shapes, and
/// neutral image-outline recipes.
///
/// Structure comes from calibrated lightness steps (`page -> card -> block ->
/// inset`) rather than wireframe borders; color is reserved for active state
/// and primary actions. Light mode alternates soft neutral page with crisp
/// paper cards; dark mode only steps lighter so nested layers never read as
/// holes.
abstract final class MeowoSurface {
  /// Scaffold/page canvas level.
  static Color pageColor(ColorScheme scheme) =>
      scheme.brightness == Brightness.dark
      ? scheme.surface
      : scheme.surfaceContainer;

  /// Elevated card / grouped list surface level.
  static Color cardColor(ColorScheme scheme) =>
      scheme.brightness == Brightness.dark
      ? scheme.surfaceContainer
      : scheme.surfaceContainerLowest;

  /// Nested block / well / unselected chip surface inside a card or sidebar.
  static Color blockColor(ColorScheme scheme) =>
      scheme.brightness == Brightness.dark
      ? scheme.surfaceContainerHigh
      : scheme.surfaceContainerLow;

  /// Inset track / small badge well level.
  static Color insetColor(ColorScheme scheme) => scheme.surfaceContainerHighest;

  /// Window chrome (persistent navigation rail / sidebar / docked inspector).
  static Color chromeColor(ColorScheme scheme) =>
      scheme.brightness == Brightness.dark
      ? scheme.surfaceContainerLow
      : scheme.surface;

  /// Floating menus, popovers, corner pills, and tool docks.
  static Color floatingColor(ColorScheme scheme) =>
      scheme.brightness == Brightness.dark
      ? scheme.surfaceContainerHigh
      : scheme.surfaceContainerLowest;

  /// Nested tile / pill surface inside a floating menu or dock. Steps lighter
  /// in dark mode so nested tiles never sink into recessed holes.
  static Color floatingTileColor(ColorScheme scheme) =>
      scheme.brightness == Brightness.dark
      ? scheme.surfaceContainerHighest
      : scheme.surfaceContainerLow;

  /// Translucent neutral divider that maintains equal perceived contrast on
  /// every surface and under every Monet wallpaper hue.
  static Color dividerColor(ColorScheme scheme) => scheme.onSurface.withValues(
    alpha: scheme.brightness == Brightness.dark ? 0.12 : 0.10,
  );

  static RoundedSuperellipseBorder superellipse(
    double radius, {
    BorderSide side = BorderSide.none,
  }) => RoundedSuperellipseBorder(
    borderRadius: BorderRadius.all(Radius.circular(radius)),
    side: side,
  );

  static List<BoxShadow> elevatedShadows(
    BuildContext context, {
    bool floating = false,
  }) {
    final isLight = Theme.of(context).brightness == Brightness.light;
    if (!isLight) {
      return floating
          ? [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.36),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ]
          : const [];
    }
    if (floating) {
      return [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.05),
          blurRadius: 2,
          offset: const Offset(0, 1),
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
        color: Colors.black.withValues(alpha: 0.04),
        blurRadius: 4,
        offset: const Offset(0, 1),
      ),
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.05),
        blurRadius: 14,
        offset: const Offset(0, 4),
      ),
    ];
  }

  static Border hairlineBorder(BuildContext context, {bool strong = false}) {
    final isLight = Theme.of(context).brightness == Brightness.light;
    if (isLight) {
      return Border.all(
        color: Colors.black.withValues(alpha: strong ? 0.10 : 0.06),
        width: 0.85,
      );
    }
    return Border.all(
      color: Colors.white.withValues(alpha: strong ? 0.14 : 0.09),
      width: 0.85,
    );
  }

  static BoxDecoration floatingGlassDecoration(
    BuildContext context, {
    required double radius,
    double lightAlpha = 0.88,
    double darkAlpha = 0.86,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final isLight = scheme.brightness == Brightness.light;
    return BoxDecoration(
      color: floatingColor(scheme).withValues(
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
              alpha: 0.09,
            ),
            width: 0.9,
          ),
        ),
      ),
    );
  }
}
