import 'package:flutter/material.dart';

/// Shared motion tokens and reusable primitives calibrated for crisp,
/// zero-bounce tactile interaction that honors system reduced-motion settings.
abstract final class MeowoMotion {
  /// Critically damped ease-out curve (zero overshoot / bounce: 0).
  static const Curve standard = Cubic(0.2, 0.0, 0.0, 1.0);
  static const Curve exit = Curves.easeOut;

  static const Duration enterFast = Duration(milliseconds: 160);
  static const Duration enterMedium = Duration(milliseconds: 240);
  static const Duration enterPanel = Duration(milliseconds: 300);

  /// Exits always run shorter and subtler than enters.
  static const Duration exitFast = Duration(milliseconds: 140);

  static const Duration pressDuration = Duration(milliseconds: 150);
  static const double pressScale = 0.96;

  /// Snappy popup menu transition (95ms open / 70ms dismiss) so Flutter's
  /// internal staggered PopupMenuRoute opens immediately without sluggishness.
  static const AnimationStyle menuAnimationStyle = AnimationStyle(
    duration: Duration(milliseconds: 95),
    reverseDuration: Duration(milliseconds: 70),
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeIn,
  );

  static bool reduce(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);
}

/// Tactile press scale (`0.96` over `150ms` ease-out). Disabled controls never
/// scale, and system reduced-motion disables transform scaling automatically.
class MeowoPressScale extends StatefulWidget {
  const MeowoPressScale({
    super.key,
    required this.child,
    this.enabled = true,
  });

  final Widget child;
  final bool enabled;

  @override
  State<MeowoPressScale> createState() => _MeowoPressScaleState();
}

class _MeowoPressScaleState extends State<MeowoPressScale> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (!mounted || _pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  void didUpdateWidget(covariant MeowoPressScale oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && _pressed) {
      _pressed = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled || MeowoMotion.reduce(context)) {
      return widget.child;
    }
    return Listener(
      behavior: HitTestBehavior.translucent,
      onPointerDown: (_) => _setPressed(true),
      onPointerUp: (_) => _setPressed(false),
      onPointerCancel: (_) => _setPressed(false),
      child: AnimatedScale(
        scale: _pressed ? MeowoMotion.pressScale : 1.0,
        duration: MeowoMotion.pressDuration,
        curve: Curves.easeOut,
        child: widget.child,
      ),
    );
  }
}

/// Contextual icon cross-fade (`scale 0.25 -> 1.0` + `opacity 0 -> 1`, zero
/// bounce) for infrequent state toggles (bookmark, lock, visibility, layout,
/// focus mode). Falls back to pure opacity cross-fade under reduced motion.
class MeowoIconSwap extends StatelessWidget {
  const MeowoIconSwap({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final reduced = MeowoMotion.reduce(context);
    return AnimatedSwitcher(
      duration: reduced ? MeowoMotion.exitFast : MeowoMotion.enterMedium,
      reverseDuration: MeowoMotion.exitFast,
      switchInCurve: MeowoMotion.standard,
      switchOutCurve: MeowoMotion.exit,
      transitionBuilder: (widget, animation) {
        if (reduced) {
          return FadeTransition(opacity: animation, child: widget);
        }
        return FadeTransition(
          opacity: animation,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.25, end: 1.0).animate(animation),
            child: widget,
          ),
        );
      },
      child: child,
    );
  }
}

/// Smooth expand/collapse + subtle glide + fade for contextual bars, side
/// panels, and inline controls. Keeps the last visible child mounted until the
/// exit animation finishes so exits never collapse an empty blank hole.
class MeowoReveal extends StatefulWidget {
  const MeowoReveal({
    super.key,
    required this.visible,
    required this.child,
    this.axis = Axis.vertical,
    this.slideOffset = const Offset(0, 0.12),
    this.alignment = Alignment.bottomCenter,
    this.enterDuration = MeowoMotion.enterMedium,
    this.exitDuration = MeowoMotion.exitFast,
    this.animateSize = true,
  });

  final bool visible;
  final Widget child;
  final Axis axis;
  final Offset slideOffset;
  final AlignmentGeometry alignment;
  final Duration enterDuration;
  final Duration exitDuration;
  final bool animateSize;

  @override
  State<MeowoReveal> createState() => _MeowoRevealState();
}

class _MeowoRevealState extends State<MeowoReveal>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Widget? _cachedChild;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: widget.enterDuration,
      reverseDuration: widget.exitDuration,
      value: widget.visible ? 1.0 : 0.0,
    )..addStatusListener(_onStatus);
    if (widget.visible) {
      _cachedChild = widget.child;
    }
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && !widget.visible) {
      if (_cachedChild != null && mounted) {
        setState(() => _cachedChild = null);
      }
    }
  }

  @override
  void didUpdateWidget(covariant MeowoReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controller.duration = widget.enterDuration;
    _controller.reverseDuration = widget.exitDuration;
    if (widget.visible) {
      _cachedChild = widget.child;
      if (!oldWidget.visible) {
        if (MeowoMotion.reduce(context)) {
          _controller.value = 1.0;
        } else {
          _controller.forward();
        }
      }
    } else if (oldWidget.visible) {
      if (MeowoMotion.reduce(context)) {
        _controller.value = 0.0;
        _cachedChild = null;
      } else {
        _controller.reverse();
      }
    }
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_onStatus);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final activeChild = widget.visible ? widget.child : _cachedChild;
    if (activeChild == null ||
        (!widget.visible && _controller.isDismissed)) {
      return const SizedBox.shrink();
    }
    final reduced = MeowoMotion.reduce(context);
    if (reduced) {
      return widget.visible ? activeChild : const SizedBox.shrink();
    }
    final curved = CurvedAnimation(
      parent: _controller,
      curve: MeowoMotion.standard,
      reverseCurve: MeowoMotion.exit,
    );
    Widget inner = activeChild;
    if (widget.slideOffset != Offset.zero) {
      inner = SlideTransition(
        position: Tween<Offset>(
          begin: widget.slideOffset,
          end: Offset.zero,
        ).animate(curved),
        child: inner,
      );
    }
    inner = FadeTransition(opacity: curved, child: inner);
    if (!widget.visible) {
      inner = ExcludeFocus(
        excluding: true,
        child: ExcludeSemantics(
          excluding: true,
          child: IgnorePointer(ignoring: true, child: inner),
        ),
      );
    }
    if (!widget.animateSize) {
      return inner;
    }
    return ClipRect(
      child: SizeTransition(
        sizeFactor: curved,
        axis: widget.axis,
        alignment: widget.alignment,
        child: inner,
      ),
    );
  }
}

/// Directional ticker transition for changing numeric counters such as page
/// indicators (`18 / 91` -> `19 / 91`). Set [animate] to false while dragging
/// a continuous scrubber to prevent overlapping ghost frames.
class MeowoDirectionalTicker extends StatefulWidget {
  const MeowoDirectionalTicker({
    super.key,
    required this.valueKey,
    required this.numericOrder,
    required this.child,
    this.axis = Axis.horizontal,
    this.animate = true,
  });

  final Object valueKey;
  final int numericOrder;
  final Widget child;
  final Axis axis;
  final bool animate;

  @override
  State<MeowoDirectionalTicker> createState() => _MeowoDirectionalTickerState();
}

class _MeowoDirectionalTickerState extends State<MeowoDirectionalTicker> {
  int _lastOrder = 0;
  int _direction = 1;
  bool _orderChanged = false;

  @override
  void initState() {
    super.initState();
    _lastOrder = widget.numericOrder;
  }

  @override
  void didUpdateWidget(covariant MeowoDirectionalTicker oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.numericOrder != _lastOrder) {
      _direction = widget.numericOrder > _lastOrder ? 1 : -1;
      _lastOrder = widget.numericOrder;
      _orderChanged = true;
    } else if (widget.valueKey != oldWidget.valueKey) {
      _orderChanged = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MeowoMotion.reduce(context);
    if (!widget.animate || reduced) {
      return widget.child;
    }
    final useSlide = _orderChanged;
    return ClipRect(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 160),
        reverseDuration: const Duration(milliseconds: 105),
        switchInCurve: MeowoMotion.standard,
        switchOutCurve: MeowoMotion.exit,
        transitionBuilder: (child, animation) {
          if (!useSlide) {
            return FadeTransition(opacity: animation, child: child);
          }
          final isIncoming = child.key == ValueKey(widget.valueKey);
          final delta = isIncoming
              ? (0.18 * _direction)
              : (-0.18 * _direction);
          final beginOffset = widget.axis == Axis.horizontal
              ? Offset(delta, 0)
              : Offset(0, delta);
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: beginOffset,
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          );
        },
        child: KeyedSubtree(
          key: ValueKey(widget.valueKey),
          child: widget.child,
        ),
      ),
    );
  }
}
