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
