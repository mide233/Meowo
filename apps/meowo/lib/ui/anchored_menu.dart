import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';

import 'motion.dart';
import 'surfaces.dart';
import 'tokens.dart';

/// Placement preference relative to the trigger button anchor.
enum MeowoMenuPlacement {
  /// Aligns the menu's trailing edge with the anchor button's trailing edge
  /// (ideal for top-right toolbar icons and card overflow buttons).
  belowEnd,

  /// Aligns the menu's leading edge with the anchor button's leading edge
  /// (ideal for leading buttons like `+ New`).
  belowStart,
}

/// Anchored spring-morphing popup menu button inspired by FlClash / Prism UI's
/// `AnchoredPopupRoute`: measures the exact trigger button rect and smoothly
/// morphs a floating continuous-superellipse platter directly out of the button
/// using real spring physics (`stiffness: 400, ratio: 0.78`), then contracts
/// smoothly back toward the anchor on dismiss.
///
/// Accepts standard Flutter [PopupMenuEntry] items (`PopupMenuItem`,
/// `CheckedPopupMenuItem`, `PopupMenuDivider`, or custom `PopupMenuEntry`) so
/// existing menu rows and accessibility/test semantics remain 100% intact.
class MeowoAnchoredMenuButton<T> extends StatefulWidget {
  const MeowoAnchoredMenuButton({
    super.key,
    required this.itemBuilder,
    this.onSelected,
    this.onCanceled,
    this.tooltip,
    this.icon,
    this.iconSize,
    this.padding,
    this.visualDensity,
    this.iconConstraints,
    this.child,
    this.enabled = true,
    this.constraints = const BoxConstraints(minWidth: 184, maxWidth: 280),
    this.placement = MeowoMenuPlacement.belowEnd,
  }) : assert(icon != null || child != null);

  final PopupMenuItemBuilder<T> itemBuilder;
  final PopupMenuItemSelected<T>? onSelected;
  final PopupMenuCanceled? onCanceled;
  final String? tooltip;
  final Widget? icon;
  final double? iconSize;
  final EdgeInsetsGeometry? padding;
  final VisualDensity? visualDensity;
  final BoxConstraints? iconConstraints;
  final Widget? child;
  final bool enabled;
  final BoxConstraints constraints;
  final MeowoMenuPlacement placement;

  @override
  State<MeowoAnchoredMenuButton<T>> createState() =>
      _MeowoAnchoredMenuButtonState<T>();
}

class _MeowoAnchoredMenuButtonState<T>
    extends State<MeowoAnchoredMenuButton<T>> {
  bool _opening = false;

  Future<void> _showMenu() async {
    if (!widget.enabled || _opening) return;
    final items = widget.itemBuilder(context);
    if (items.isEmpty) return;

    final box = context.findRenderObject() as RenderBox?;
    final overlay =
        Navigator.of(context).overlay?.context.findRenderObject() as RenderBox?;
    if (box == null || overlay == null || !box.hasSize) return;

    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlay);
    final anchor = topLeft & box.size;
    final barrierLabel = MaterialLocalizations.of(
      context,
    ).modalBarrierDismissLabel;

    _opening = true;
    T? result;
    try {
      result = await Navigator.of(context).push<T>(
        MeowoAnchoredMenuRoute<T>(
          anchor: anchor,
          items: items,
          constraints: widget.constraints,
          placement: widget.placement,
          barrierLabel: barrierLabel,
          reduced: MeowoMotion.reduce(context),
        ),
      );
    } finally {
      _opening = false;
    }
    if (!mounted || !widget.enabled) return;
    if (result != null) {
      widget.onSelected?.call(result);
    } else {
      widget.onCanceled?.call();
    }
  }

  @override
  Widget build(BuildContext context) {
    final child = widget.child;
    if (child != null) {
      Widget trigger = InkWell(
        onTap: widget.enabled ? _showMenu : null,
        customBorder: MeowoSurface.superellipse(14),
        child: child,
      );
      if (widget.tooltip != null && widget.tooltip!.isNotEmpty) {
        trigger = Tooltip(message: widget.tooltip!, child: trigger);
      }
      return trigger;
    }

    return IconButton(
      tooltip: widget.tooltip,
      icon: widget.icon!,
      iconSize: widget.iconSize ?? MeowoIconSize.md,
      padding: widget.padding ?? EdgeInsets.zero,
      constraints: widget.iconConstraints ?? MeowoControl.toolbarIconConstraints,
      visualDensity: widget.visualDensity ?? VisualDensity.compact,
      onPressed: widget.enabled ? _showMenu : null,
    );
  }
}

/// Custom [PopupRoute] that morphs a continuous-superellipse menu platter
/// directly out of [anchor] via spring physics and contracts back into [anchor]
/// on dismiss.
class MeowoAnchoredMenuRoute<T> extends PopupRoute<T> {
  MeowoAnchoredMenuRoute({
    required this.anchor,
    required this.items,
    required this.constraints,
    required this.placement,
    required this.barrierLabel,
    this.reduced = false,
  });

  final Rect anchor;
  final List<PopupMenuEntry<T>> items;
  final BoxConstraints constraints;
  final MeowoMenuPlacement placement;
  final bool reduced;

  @override
  final String? barrierLabel;

  @override
  Color? get barrierColor => Colors.transparent;

  @override
  bool get barrierDismissible => true;

  @override
  Duration get transitionDuration =>
      reduced ? Duration.zero : const Duration(milliseconds: 220);

  @override
  Duration get reverseTransitionDuration =>
      reduced ? Duration.zero : const Duration(milliseconds: 130);

  // Crisp critically-near-damped spring: snappy arrival without 20+ frames of
  // sub-pixel settling tail on 60Hz OpenGLES GPUs.
  static final SpringSimulation _openSpring = SpringSimulation(
    SpringDescription.withDampingRatio(mass: 1, stiffness: 580, ratio: 0.88),
    0,
    1,
    0,
  );
  static const double _openSeconds = 0.22;
  static const double _menuRadius = 20.0;
  static const double _screenMargin = 12.0;
  static const double _anchorGap = 4.0;

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    final scheme = Theme.of(context).colorScheme;
    final isLight = scheme.brightness == Brightness.light;
    final menuBody = ConstrainedBox(
      constraints: constraints,
      child: IntrinsicWidth(
        stepWidth: 48.0,
        child: Semantics(
          scopesRoute: true,
          namesRoute: true,
          explicitChildNodes: true,
          role: SemanticsRole.menu,
          label: MaterialLocalizations.of(context).popupMenuLabel,
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: ListBody(children: items),
          ),
        ),
      ),
    );

    final safeInsets = MediaQuery.paddingOf(context);
    return MediaQuery.removePadding(
      context: context,
      removeTop: true,
      removeBottom: true,
      removeLeft: true,
      removeRight: true,
      child: Builder(
        builder: (context) {
          final textDirection = Directionality.of(context);
          final reduced = MeowoMotion.reduce(context);
          return CustomSingleChildLayout(
            delegate: _AnchoredMenuLayoutDelegate(
              anchor: anchor,
              safeInsets: safeInsets,
              placement: placement,
              textDirection: textDirection,
              screenMargin: _screenMargin,
              anchorGap: _anchorGap,
            ),
            child: _SpringMorphMenuPlatter(
              anchor: anchor,
              placement: placement,
              animation: animation,
              reduced: reduced,
              openSpring: _openSpring,
              openSeconds: _openSeconds,
              menuRadius: _menuRadius,
              surfaceColor: MeowoSurface.floatingColor(scheme),
              borderSide: isLight
                  ? BorderSide(
                      color: Colors.black.withValues(alpha: 0.07),
                      width: 0.85,
                    )
                  : BorderSide(
                      color: Colors.white.withValues(alpha: 0.10),
                      width: 0.85,
                    ),
              shadows: MeowoSurface.elevatedShadows(context, floating: true),
              child: Material(
                type: MaterialType.transparency,
                child: menuBody,
              ),
            ),
          );
        },
      ),
    );
  }
}

class _AnchoredMenuLayoutDelegate extends SingleChildLayoutDelegate {
  _AnchoredMenuLayoutDelegate({
    required this.anchor,
    required this.safeInsets,
    required this.placement,
    required this.textDirection,
    required this.screenMargin,
    required this.anchorGap,
  });

  final Rect anchor;
  final EdgeInsets safeInsets;
  final MeowoMenuPlacement placement;
  final TextDirection textDirection;
  final double screenMargin;
  final double anchorGap;

  @override
  BoxConstraints getConstraintsForChild(BoxConstraints constraints) {
    final maxWidth = math.max(
      120.0,
      constraints.maxWidth - safeInsets.horizontal - screenMargin * 2,
    );
    final maxHeight = math.max(
      120.0,
      constraints.maxHeight - safeInsets.vertical - screenMargin * 2,
    );
    return BoxConstraints(maxWidth: maxWidth, maxHeight: maxHeight);
  }

  @override
  Offset getPositionForChild(Size size, Size childSize) {
    final minX = safeInsets.left + screenMargin;
    final maxX = math.max(
      minX,
      size.width - safeInsets.right - screenMargin - childSize.width,
    );
    final minY = safeInsets.top + screenMargin;
    final maxY = math.max(
      minY,
      size.height - safeInsets.bottom - screenMargin - childSize.height,
    );

    final alignRight = switch ((placement, textDirection)) {
      (MeowoMenuPlacement.belowEnd, TextDirection.ltr) => true,
      (MeowoMenuPlacement.belowStart, TextDirection.rtl) => true,
      _ => false,
    };

    double x = alignRight ? anchor.right - childSize.width : anchor.left;
    x = x.clamp(minX, maxX);

    final belowY = anchor.bottom + anchorGap;
    final aboveY = anchor.top - anchorGap - childSize.height;
    double y;
    if (belowY + childSize.height <= size.height - safeInsets.bottom - screenMargin) {
      y = belowY;
    } else if (aboveY >= minY) {
      y = aboveY;
    } else {
      y = belowY.clamp(minY, maxY);
    }

    return Offset(x, y);
  }

  @override
  bool shouldRelayout(covariant _AnchoredMenuLayoutDelegate oldDelegate) =>
      oldDelegate.anchor != anchor ||
      oldDelegate.safeInsets != safeInsets ||
      oldDelegate.placement != placement ||
      oldDelegate.textDirection != textDirection;
}

class _SpringMorphMenuPlatter extends StatefulWidget {
  const _SpringMorphMenuPlatter({
    required this.anchor,
    required this.placement,
    required this.animation,
    required this.reduced,
    required this.openSpring,
    required this.openSeconds,
    required this.menuRadius,
    required this.surfaceColor,
    required this.borderSide,
    required this.shadows,
    required this.child,
  });

  final Rect anchor;
  final MeowoMenuPlacement placement;
  final Animation<double> animation;
  final bool reduced;
  final SpringSimulation openSpring;
  final double openSeconds;
  final double menuRadius;
  final Color surfaceColor;
  final BorderSide borderSide;
  final List<BoxShadow> shadows;
  final Widget child;

  @override
  State<_SpringMorphMenuPlatter> createState() =>
      _SpringMorphMenuPlatterState();
}

class _SpringMorphMenuPlatterState extends State<_SpringMorphMenuPlatter> {
  late final ValueNotifier<Alignment> _origin = ValueNotifier<Alignment>(
    widget.placement == MeowoMenuPlacement.belowStart
        ? Alignment.topLeft
        : Alignment.topRight,
  );
  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    _origin.dispose();
    super.dispose();
  }

  void _updateOrigin(Alignment next) {
    if (_disposed || !mounted) return;
    _origin.value = next;
  }

  @override
  Widget build(BuildContext context) {
    final border = widget.borderSide == BorderSide.none
        ? null
        : Border.fromBorderSide(widget.borderSide);
    final borderRadius = BorderRadius.circular(widget.menuRadius);
    if (widget.reduced) {
      return ListenableBuilder(
        listenable: widget.animation,
        builder: (context, child) => IgnorePointer(
          ignoring: widget.animation.status == AnimationStatus.reverse,
          child: FadeTransition(opacity: widget.animation, child: child),
        ),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: widget.surfaceColor,
            borderRadius: borderRadius,
            border: border,
            boxShadow: widget.shadows,
          ),
          child: ClipRRect(
            borderRadius: borderRadius,
            child: widget.child,
          ),
        ),
      );
    }

    // Use BoxDecoration with BorderRadius + lightweight shadow so Impeller
    // OpenGLES hits its fast analytic RRect shader without per-frame stencil
    // ClipRRect passes during scale animation.
    final menuShadows = widget.shadows
        .map(
          (s) => BoxShadow(
            color: s.color,
            blurRadius: math.min(s.blurRadius, 7.0),
            offset: s.offset,
          ),
        )
        .toList(growable: false);
    final platter = RepaintBoundary(
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: widget.surfaceColor,
          borderRadius: borderRadius,
          border: border,
          boxShadow: menuShadows,
        ),
        child: widget.child,
      ),
    );
    return _AnchorOriginMeasurer(
      anchor: widget.anchor,
      currentOrigin: () => _origin.value,
      onOrigin: _updateOrigin,
      child: AnimatedBuilder(
        animation: Listenable.merge([widget.animation, _origin]),
        child: platter,
        builder: (context, cachedPlatter) {
          final rawT = widget.animation.value.clamp(0.0, 1.0);
          final isReversing =
              widget.animation.status == AnimationStatus.reverse;

          final double scale;
          final double platterOpacity;

          if (!isReversing) {
            final springVal = rawT >= 1.0
                ? 1.0
                : widget.openSpring.x(rawT * widget.openSeconds);
            scale = lerpDouble(0.84, 1.0, springVal)!.clamp(0.80, 1.02);
            platterOpacity = (rawT / 0.18).clamp(0.0, 1.0);
          } else {
            final dismissT = Curves.easeOutCubic.transform(rawT);
            scale = lerpDouble(0.88, 1.0, dismissT)!;
            platterOpacity = (dismissT / 0.45).clamp(0.0, 1.0);
          }

          Widget scaled = Transform.scale(
            scale: scale,
            alignment: _origin.value,
            child: cachedPlatter,
          );
          if (platterOpacity < 0.999) {
            scaled = FadeTransition(
              opacity: AlwaysStoppedAnimation<double>(platterOpacity),
              child: scaled,
            );
          }
          return IgnorePointer(
            ignoring: isReversing,
            child: scaled,
          );
        },
      ),
    );
  }
}

class _AnchorOriginMeasurer extends SingleChildRenderObjectWidget {
  const _AnchorOriginMeasurer({
    required this.anchor,
    required this.currentOrigin,
    required this.onOrigin,
    required super.child,
  });

  final Rect anchor;
  final ValueGetter<Alignment> currentOrigin;
  final ValueChanged<Alignment> onOrigin;

  @override
  _RenderAnchorOriginMeasurer createRenderObject(BuildContext context) =>
      _RenderAnchorOriginMeasurer(
        anchor: anchor,
        currentOrigin: currentOrigin,
        onOrigin: onOrigin,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderAnchorOriginMeasurer renderObject,
  ) {
    renderObject
      ..anchor = anchor
      ..currentOrigin = currentOrigin
      ..onOrigin = onOrigin;
  }
}

class _RenderAnchorOriginMeasurer extends RenderProxyBox {
  _RenderAnchorOriginMeasurer({
    required this.anchor,
    required this.currentOrigin,
    required this.onOrigin,
  });

  Rect anchor;
  ValueGetter<Alignment> currentOrigin;
  ValueChanged<Alignment> onOrigin;

  @override
  void paint(PaintingContext context, Offset offset) {
    if (hasSize && size.width > 0 && size.height > 0) {
      final localAnchor = anchor.center - offset;
      final ax = ((localAnchor.dx / size.width) * 2.0 - 1.0).clamp(-1.0, 1.0);
      final ay = ((localAnchor.dy / size.height) * 2.0 - 1.0).clamp(-1.0, 1.0);
      final next = Alignment(ax, ay);
      final prev = currentOrigin();
      if ((next.x - prev.x).abs() > 0.01 || (next.y - prev.y).abs() > 0.01) {
        WidgetsBinding.instance.addPostFrameCallback((_) => onOrigin(next));
      }
    }
    super.paint(context, offset);
  }
}
