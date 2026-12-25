import 'package:flutter/material.dart';

import 'motion.dart';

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

  /// Rounded card/surface shape that hits Impeller's fast analytic RRect
  /// fill/clip/shadow shaders on both Vulkan and OpenGLES backends.
  static OutlinedBorder superellipse(
    double radius, {
    BorderSide side = BorderSide.none,
  }) => RoundedRectangleBorder(
    borderRadius: BorderRadius.all(Radius.circular(radius)),
    side: side,
  );

  /// Decoration shared by floating/card action bars and composers.
  static BoxDecoration actionBarDecoration(
    BuildContext context,
    ColorScheme scheme, {
    required bool floating,
    required double radius,
  }) {
    final isLight = scheme.brightness == Brightness.light;
    return BoxDecoration(
      color: floating
          ? floatingColor(scheme).withValues(alpha: isLight ? 0.94 : 0.92)
          : cardColor(scheme),
      borderRadius: BorderRadius.circular(radius),
      border: hairlineBorder(context, strong: true),
      boxShadow: elevatedShadows(context, floating: floating),
    );
  }

  /// Borderless, dense [InputDecoration] for inline editing surfaces.
  /// Leaves [contentPadding] null by default so callers inherit the theme's
  /// `inputDecorationTheme.contentPadding` unless they opt into [EdgeInsets.zero].
  static InputDecoration borderlessInputDecoration({
    String? hintText,
    TextStyle? hintStyle,
    int? hintMaxLines,
    EdgeInsetsGeometry? contentPadding,
  }) {
    return InputDecoration(
      hintText: hintText,
      hintStyle: hintStyle,
      hintMaxLines: hintMaxLines,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      disabledBorder: InputBorder.none,
      filled: false,
      isDense: true,
      contentPadding: contentPadding,
    );
  }

  static List<BoxShadow> elevatedShadows(
    BuildContext context, {
    bool floating = false,
  }) {
    final isLight = Theme.of(context).brightness == Brightness.light;
    if (!isLight) {
      return floating
          ? [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.30),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ]
          : const [];
    }
    if (floating) {
      return [
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.10),
          blurRadius: 12,
          offset: const Offset(0, 4),
        ),
      ];
    }
    return [
      BoxShadow(
        color: Colors.black.withValues(alpha: 0.065),
        blurRadius: 10,
        offset: const Offset(0, 3),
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

/// Zero-FBO, scroll-aware edge fade overlay for horizontal scroll strips so
/// clipped chips or buttons fade gracefully without washing out items already
/// seated flush against the start or end boundary.
class MeowoHorizontalFade extends StatefulWidget {
  const MeowoHorizontalFade({
    super.key,
    required this.fadeColor,
    required this.child,
    this.leadingWidth = 0,
    this.trailingWidth = 24,
  });

  final Color fadeColor;
  final Widget child;
  final double leadingWidth;
  final double trailingWidth;

  @override
  State<MeowoHorizontalFade> createState() => _MeowoHorizontalFadeState();
}

class _MeowoHorizontalFadeState extends State<MeowoHorizontalFade> {
  bool _canScrollStart = false;
  bool _canScrollEnd = true;

  void _updateMetrics(ScrollMetrics metrics) {
    if (metrics.axis != Axis.horizontal) return;
    final nextStart = metrics.pixels > 1.0;
    final nextEnd = (metrics.maxScrollExtent - metrics.pixels) > 1.0;
    if (nextStart != _canScrollStart || nextEnd != _canScrollEnd) {
      if (mounted) {
        setState(() {
          _canScrollStart = nextStart;
          _canScrollEnd = nextEnd;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final duration = reduced ? Duration.zero : MeowoMotion.exitFast;
    final transparent = widget.fadeColor.withValues(alpha: 0);
    return Stack(
      children: [
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (notification) {
            _updateMetrics(notification.metrics);
            return false;
          },
          child: NotificationListener<ScrollNotification>(
            onNotification: (notification) {
              _updateMetrics(notification.metrics);
              return false;
            },
            child: widget.child,
          ),
        ),
        if (widget.leadingWidth > 0)
          PositionedDirectional(
            start: 0,
            top: 0,
            bottom: 0,
            width: widget.leadingWidth,
            child: IgnorePointer(
              child: AnimatedContainer(
                duration: duration,
                curve: MeowoMotion.standard,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: AlignmentDirectional.centerStart,
                    end: AlignmentDirectional.centerEnd,
                    colors: [
                      _canScrollStart ? widget.fadeColor : transparent,
                      transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
        if (widget.trailingWidth > 0)
          PositionedDirectional(
            end: 0,
            top: 0,
            bottom: 0,
            width: widget.trailingWidth,
            child: IgnorePointer(
              child: AnimatedContainer(
                duration: duration,
                curve: MeowoMotion.standard,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: AlignmentDirectional.centerStart,
                    end: AlignmentDirectional.centerEnd,
                    colors: [
                      transparent,
                      _canScrollEnd ? widget.fadeColor : transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
