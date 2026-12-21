import 'dart:async';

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

/// Smooth expand/collapse + directional glide + fade for contextual bars,
/// sheets, and inline controls (SelectionBar, ZoomWindow, JumpBack chip,
/// Layer opacity slider, Library bulk-action bar).
class MeowoReveal extends StatelessWidget {
  const MeowoReveal({
    super.key,
    required this.visible,
    required this.child,
    this.slideOffset = const Offset(0, 0.14),
    this.alignment = Alignment.bottomCenter,
  });

  final bool visible;
  final Widget child;
  final Offset slideOffset;
  final AlignmentGeometry alignment;

  @override
  Widget build(BuildContext context) {
    final reduced = MeowoMotion.reduce(context);
    final duration = visible ? MeowoMotion.enterMedium : MeowoMotion.exitFast;
    final curve = visible ? MeowoMotion.standard : MeowoMotion.exit;
    return ClipRect(
      child: AnimatedSize(
        duration: reduced ? Duration.zero : duration,
        curve: curve,
        alignment: alignment,
        child: AnimatedSlide(
          duration: reduced ? Duration.zero : duration,
          curve: curve,
          offset: (visible || reduced) ? Offset.zero : slideOffset,
          child: AnimatedOpacity(
            duration: reduced ? MeowoMotion.exitFast : duration,
            curve: curve,
            opacity: visible ? 1.0 : 0.0,
            child: visible ? child : const SizedBox.shrink(),
          ),
        ),
      ),
    );
  }
}

/// Directional ticker transition for changing numeric counters such as page
/// indicators (`18 / 91` -> `19 / 91`). Supports horizontal (left/right page
/// flow) and vertical slide axes.
class MeowoDirectionalTicker extends StatefulWidget {
  const MeowoDirectionalTicker({
    super.key,
    required this.valueKey,
    required this.numericOrder,
    required this.child,
    this.axis = Axis.vertical,
  });

  final Object valueKey;
  final int numericOrder;
  final Widget child;
  final Axis axis;

  @override
  State<MeowoDirectionalTicker> createState() => _MeowoDirectionalTickerState();
}

class _MeowoDirectionalTickerState extends State<MeowoDirectionalTicker> {
  int _lastOrder = 0;
  int _direction = 1;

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
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MeowoMotion.reduce(context);
    return ClipRect(
      child: AnimatedSwitcher(
        duration: reduced
            ? MeowoMotion.exitFast
            : const Duration(milliseconds: 175),
        reverseDuration: const Duration(milliseconds: 115),
        switchInCurve: MeowoMotion.standard,
        switchOutCurve: MeowoMotion.exit,
        transitionBuilder: (child, animation) {
          if (reduced) {
            return FadeTransition(opacity: animation, child: child);
          }
          final isIncoming = child.key == ValueKey(widget.valueKey);
          final delta = isIncoming
              ? (0.34 * _direction)
              : (-0.34 * _direction);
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

/// Staggered first-appearance entrance (`fade + 12px upward glide + 0.98->1.0
/// scale`) for curated cards and grid items. Caps stagger index at 8 so long
/// lists never feel sluggish, and renders immediately under reduced motion.
class MeowoStaggeredEntrance extends StatefulWidget {
  const MeowoStaggeredEntrance({
    super.key,
    required this.index,
    required this.child,
  });

  final int index;
  final Widget child;

  @override
  State<MeowoStaggeredEntrance> createState() => _MeowoStaggeredEntranceState();
}

class _MeowoStaggeredEntranceState extends State<MeowoStaggeredEntrance> {
  bool _shown = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    final delayMs = (widget.index.clamp(0, 8)) * 28;
    if (delayMs == 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() => _shown = true);
      });
    } else {
      _timer = Timer(Duration(milliseconds: delayMs), () {
        if (mounted) setState(() => _shown = true);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MeowoMotion.reduce(context)) {
      return widget.child;
    }
    return AnimatedOpacity(
      opacity: _shown ? 1.0 : 0.0,
      duration: MeowoMotion.enterMedium,
      curve: MeowoMotion.standard,
      child: AnimatedSlide(
        offset: _shown ? Offset.zero : const Offset(0, 0.045),
        duration: MeowoMotion.enterPanel,
        curve: MeowoMotion.standard,
        child: AnimatedScale(
          scale: _shown ? 1.0 : 0.98,
          duration: MeowoMotion.enterMedium,
          curve: MeowoMotion.standard,
          child: widget.child,
        ),
      ),
    );
  }
}
