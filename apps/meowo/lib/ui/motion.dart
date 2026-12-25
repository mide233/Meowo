import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

/// Shared motion tokens, spring curves, and reusable primitives calibrated for
/// responsive, physically grounded interaction that honors system
/// reduced-motion settings.
abstract final class MeowoMotion {
  /// Critically damped ease-out curve (zero overshoot / bounce: 0).
  static const Curve standard = Cubic(0.2, 0.0, 0.0, 1.0);
  static const Curve exit = Curves.easeOut;

  /// Spring descriptions calibrated for tactile native feel.
  static final SpringDescription springSnappy =
      SpringDescription.withDampingRatio(mass: 1, stiffness: 420, ratio: 0.86);
  static final SpringDescription springFluid =
      SpringDescription.withDampingRatio(mass: 1, stiffness: 280, ratio: 0.82);
  static final SpringDescription springGentle =
      SpringDescription.withDampingRatio(mass: 1, stiffness: 220, ratio: 0.90);

  /// Curve adapter that evaluates [springSnappy] smoothly to an exact 1.0 end.
  static final Curve springCurve = MeowoSpringCurve(
    springSnappy,
    seconds: 0.28,
  );

  static const Duration enterFast = Duration(milliseconds: 160);
  static const Duration enterMedium = Duration(milliseconds: 240);
  static const Duration enterPanel = Duration(milliseconds: 300);

  /// Exits always run shorter and subtler than enters.
  static const Duration exitFast = Duration(milliseconds: 135);

  static const Duration pressDuration = Duration(milliseconds: 140);
  static const double pressScale = 0.96;

  /// Snappy popup menu transition so menus open crisply without sluggishness.
  static const AnimationStyle menuAnimationStyle = AnimationStyle(
    duration: Duration(milliseconds: 120),
    reverseDuration: Duration(milliseconds: 80),
    curve: Curves.easeOutCubic,
    reverseCurve: Curves.easeIn,
  );

  static bool reduce(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);
}

/// Evaluates a [SpringSimulation] over [seconds] and smoothly blends any tiny
/// tail residual so `transform(1.0)` always lands cleanly at `1.0`.
class MeowoSpringCurve extends Curve {
  MeowoSpringCurve(SpringDescription spring, {required this.seconds})
    : _simulation = SpringSimulation(spring, 0, 1, 0);

  final double seconds;
  final SpringSimulation _simulation;
  late final double _residual = 1.0 - _simulation.x(seconds);

  @override
  double transformInternal(double t) =>
      _simulation.x(t * seconds) + _residual * t;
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
  late final CurvedAnimation _curved;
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
    _curved = CurvedAnimation(
      parent: _controller,
      curve: MeowoMotion.standard,
      reverseCurve: MeowoMotion.exit,
    );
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
    _curved.dispose();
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
    Widget inner = activeChild;
    if (widget.slideOffset != Offset.zero) {
      inner = SlideTransition(
        position: Tween<Offset>(
          begin: widget.slideOffset,
          end: Offset.zero,
        ).animate(_curved),
        child: inner,
      );
    }
    inner = FadeTransition(opacity: _curved, child: inner);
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
        sizeFactor: _curved,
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

/// Two-phase Material 3 Fade-Through transition for switching peer views
/// (e.g., Library categories or folders) without muddy text-on-text overlap:
/// the outgoing child fades cleanly out in the first 30% of the timeline while
/// the incoming child fades in and lifts subtly (`0.96 -> 1.0`) across the
/// remaining 70%.
class MeowoFadeThrough extends StatelessWidget {
  const MeowoFadeThrough({
    super.key,
    required this.child,
    this.duration = const Duration(milliseconds: 220),
  });

  final Widget child;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final reduced = MeowoMotion.reduce(context);
    if (reduced) {
      return child;
    }
    return AnimatedSwitcher(
      duration: duration,
      reverseDuration: Duration(milliseconds: (duration.inMilliseconds * 0.7).round()),
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: Alignment.topCenter,
        fit: StackFit.passthrough,
        children: [
          ...previousChildren,
          ?currentChild,
        ],
      ),
      transitionBuilder: (widget, animation) {
        final isIncoming = widget.key == child.key;
        if (isIncoming) {
          final opacity = animation.drive(
            CurveTween(
              curve: const Interval(0.30, 1.0, curve: Curves.easeOutCubic),
            ),
          );
          final slide = animation.drive(
            Tween<Offset>(
              begin: const Offset(0, 0.02),
              end: Offset.zero,
            ).chain(
              CurveTween(
                curve: const Interval(0.30, 1.0, curve: MeowoMotion.standard),
              ),
            ),
          );
          return FadeTransition(
            opacity: opacity,
            child: SlideTransition(position: slide, child: widget),
          );
        }
        final outOpacity = animation.drive(
          CurveTween(
            curve: const Interval(0.68, 1.0, curve: Curves.easeInCubic),
          ),
        );
        return FadeTransition(opacity: outOpacity, child: widget);
      },
      child: child,
    );
  }
}

/// Lightweight one-shot GPU entrance (`FadeTransition` + `SlideTransition`)
/// used when mode-specific toolbar action clusters swap in while keeping the
/// shared leading tabs & navigation buttons anchored in place.
class MeowoEntranceFadeSlide extends StatefulWidget {
  const MeowoEntranceFadeSlide({
    super.key,
    required this.child,
    this.enabled = true,
    this.offset = const Offset(0.06, 0),
    this.duration = const Duration(milliseconds: 185),
  });

  final Widget child;
  final bool enabled;
  final Offset offset;
  final Duration duration;

  @override
  State<MeowoEntranceFadeSlide> createState() => _MeowoEntranceFadeSlideState();
}

class _MeowoEntranceFadeSlideState extends State<MeowoEntranceFadeSlide>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: widget.duration,
  );
  late final CurvedAnimation _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (!widget.enabled || MeowoMotion.reduce(context)) {
      _controller.value = 1.0;
    } else {
      _controller.forward();
    }
  }

  @override
  void dispose() {
    _curve.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.enabled) return widget.child;
    return FadeTransition(
      opacity: _curve,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: widget.offset,
          end: Offset.zero,
        ).animate(_curve),
        child: widget.child,
      ),
    );
  }
}

/// Unified MD3 dialog route with smooth fade + subtle vertical slide (180ms
/// enter / 120ms exit) and strictly unit scale (`1.0`) so Impeller's CJK
/// glyph atlas stays 100% cache-hit across every animation frame. Includes
/// automatic `IgnorePointer` during reverse dismissal so double-tapping a
/// dialog action button can never accidentally pop the root route.
Future<T?> showMeowoDialog<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  bool useRootNavigator = true,
  Color? barrierColor,
}) {
  final reduced = MeowoMotion.reduce(context);
  return Navigator.of(context, rootNavigator: useRootNavigator).push<T>(
    _MeowoDialogRoute<T>(
      builder: builder,
      barrierDismissible: barrierDismissible,
      barrierLabel: barrierDismissible
          ? MaterialLocalizations.of(context).modalBarrierDismissLabel
          : null,
      barrierColor: barrierColor ?? Colors.black.withValues(alpha: 0.36),
      reduced: reduced,
    ),
  );
}

class _MeowoDialogRoute<T> extends PopupRoute<T> {
  _MeowoDialogRoute({
    required this.builder,
    required this.barrierDismissible,
    required this.barrierLabel,
    required this.barrierColor,
    required this.reduced,
  });

  final WidgetBuilder builder;
  final bool reduced;

  @override
  final bool barrierDismissible;

  @override
  final String? barrierLabel;

  @override
  final Color? barrierColor;

  @override
  Duration get transitionDuration =>
      reduced ? Duration.zero : const Duration(milliseconds: 180);

  @override
  Duration get reverseTransitionDuration =>
      reduced ? Duration.zero : const Duration(milliseconds: 120);

  @override
  Widget buildPage(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
  ) {
    return RepaintBoundary(child: builder(context));
  }

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final isReversing = animation.status == AnimationStatus.reverse;
    final guarded = IgnorePointer(ignoring: isReversing, child: child);
    if (reduced) {
      return guarded;
    }
    final curved = animation.drive(
      CurveTween(
        curve: isReversing ? Curves.easeInCubic : Curves.easeOutCubic,
      ),
    );
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: Offset(0, isReversing ? 0.02 : 0.03),
          end: Offset.zero,
        ).animate(curved),
        child: guarded,
      ),
    );
  }
}

/// Compact size + fade + scale switcher intended **only** for small toolbar
/// icon controls (never for large dialogs or CJK text surfaces, to avoid
/// Impeller glyph-atlas jitter).
class MeowoScaleSwitcher extends StatelessWidget {
  const MeowoScaleSwitcher({
    super.key,
    required this.child,
    required this.scaleBegin,
    this.sizeDuration = MeowoMotion.enterFast,
    this.sizeReverseDuration,
  });

  final Widget child;
  final double scaleBegin;
  final Duration sizeDuration;
  final Duration? sizeReverseDuration;

  @override
  Widget build(BuildContext context) {
    final reduced = MeowoMotion.reduce(context);
    final reverse = sizeReverseDuration;
    return AnimatedSize(
      duration: reduced ? Duration.zero : sizeDuration,
      reverseDuration: reverse == null
          ? null
          : (reduced ? Duration.zero : reverse),
      curve: MeowoMotion.standard,
      alignment: AlignmentDirectional.centerEnd,
      child: AnimatedSwitcher(
        duration: reduced ? Duration.zero : MeowoMotion.enterFast,
        reverseDuration: reduced ? Duration.zero : MeowoMotion.exitFast,
        switchInCurve: MeowoMotion.standard,
        switchOutCurve: MeowoMotion.exit,
        transitionBuilder: (child, anim) => FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween<double>(begin: scaleBegin, end: 1.0).animate(anim),
            child: child,
          ),
        ),
        child: child,
      ),
    );
  }
}
