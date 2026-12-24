part of 'library_screen.dart';

/// GPU-composited directional Shared-Axis Y transition for switching between
/// Library sidebar destinations (All, Favorites, Trash, Folders).
///
/// Moving down the sidebar glides outgoing content slightly up and lifts the
/// incoming destination gently from below; moving up reverses the axis; layout
/// toggles (`direction == 0`) use a neutral fade-through with subtle scale lift.
class _LibraryDestinationSwitcher extends StatelessWidget {
  const _LibraryDestinationSwitcher({
    required this.direction,
    required this.child,
  });

  final int direction;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MeowoMotion.reduce(context)) {
      return child;
    }
    return ClipRect(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 210),
        reverseDuration: const Duration(milliseconds: 145),
        layoutBuilder: (currentChild, previousChildren) => Stack(
          alignment: Alignment.topCenter,
          fit: StackFit.expand,
          children: [
            ...previousChildren,
            ?currentChild,
          ],
        ),
        transitionBuilder: (widget, animation) {
          final isIncoming = widget.key == child.key;
          final dir = direction.toDouble();
          if (isIncoming) {
            final opacity = animation.drive(
              CurveTween(
                curve: const Interval(0.14, 1.0, curve: Curves.easeOutCubic),
              ),
            );
            final move = animation.drive(
              CurveTween(curve: Curves.easeOutCubic),
            );
            Widget inner = ScaleTransition(
              scale: Tween<double>(begin: 0.988, end: 1.0).animate(move),
              child: RepaintBoundary(child: widget),
            );
            if (dir != 0.0) {
              inner = SlideTransition(
                position: Tween<Offset>(
                  begin: Offset(0, 0.022 * dir),
                  end: Offset.zero,
                ).animate(move),
                child: inner,
              );
            }
            return FadeTransition(opacity: opacity, child: inner);
          }
          final outOpacity = animation.drive(
            CurveTween(
              curve: const Interval(0.45, 1.0, curve: Curves.easeInCubic),
            ),
          );
          Widget outInner = RepaintBoundary(child: widget);
          if (dir != 0.0) {
            outInner = SlideTransition(
              position: Tween<Offset>(
                begin: Offset(0, -0.014 * dir),
                end: Offset.zero,
              ).animate(
                animation.drive(CurveTween(curve: Curves.easeInCubic)),
              ),
              child: outInner,
            );
          }
          return IgnorePointer(
            child: FadeTransition(opacity: outOpacity, child: outInner),
          );
        },
        child: child,
      ),
    );
  }
}

/// Synchronized vertical axis transition for the Library header title + count
/// so the heading tracks the exact sidebar travel direction alongside the grid.
class _LibraryHeaderAxisSwitcher extends StatelessWidget {
  const _LibraryHeaderAxisSwitcher({
    required this.valueKey,
    required this.direction,
    required this.child,
  });

  final String valueKey;
  final int direction;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (MeowoMotion.reduce(context)) {
      return child;
    }
    final key = ValueKey(valueKey);
    return ClipRect(
      child: AnimatedSwitcher(
        duration: const Duration(milliseconds: 190),
        reverseDuration: const Duration(milliseconds: 130),
        layoutBuilder: (currentChild, previousChildren) => Stack(
          alignment: AlignmentDirectional.centerStart,
          children: [
            ...previousChildren,
            ?currentChild,
          ],
        ),
        transitionBuilder: (widget, animation) {
          final isIncoming = widget.key == key;
          final dir = direction == 0 ? 1.0 : direction.toDouble();
          if (isIncoming) {
            final curve = animation.drive(
              CurveTween(curve: Curves.easeOutCubic),
            );
            return FadeTransition(
              opacity: animation.drive(
                CurveTween(
                  curve: const Interval(0.15, 1.0, curve: Curves.easeOut),
                ),
              ),
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: Offset(0, 0.24 * dir),
                  end: Offset.zero,
                ).animate(curve),
                child: widget,
              ),
            );
          }
          return FadeTransition(
            opacity: animation.drive(
              CurveTween(
                curve: const Interval(0.45, 1.0, curve: Curves.easeIn),
              ),
            ),
            child: SlideTransition(
              position: Tween<Offset>(
                begin: Offset(0, -0.18 * dir),
                end: Offset.zero,
              ).animate(
                animation.drive(CurveTween(curve: Curves.easeInCubic)),
              ),
              child: widget,
            ),
          );
        },
        child: KeyedSubtree(key: key, child: child),
      ),
    );
  }
}

/// Tight GPU-composited micro-stagger wave for the top visible cards when a
/// Library destination mounts (initial launch or sidebar switch). Cards past
/// index 7 bypass this widget so scrolling stays 100% immediate.
class _LibraryCardEntrance extends StatefulWidget {
  const _LibraryCardEntrance({
    required this.index,
    required this.direction,
    required this.child,
  });

  final int index;
  final int direction;
  final Widget child;

  @override
  State<_LibraryCardEntrance> createState() => _LibraryCardEntranceState();
}

class _LibraryCardEntranceState extends State<_LibraryCardEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 175),
  );
  late final CurvedAnimation _curve = CurvedAnimation(
    parent: _controller,
    curve: Curves.easeOutCubic,
  );
  Timer? _delayTimer;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_started) return;
    _started = true;
    if (MeowoMotion.reduce(context)) {
      _controller.value = 1.0;
      return;
    }
    final delayMs = (widget.index * 16).clamp(0, 96);
    if (delayMs == 0) {
      _controller.forward();
    } else {
      _delayTimer = Timer(Duration(milliseconds: delayMs), () {
        if (mounted) _controller.forward();
      });
    }
  }

  @override
  void dispose() {
    _delayTimer?.cancel();
    _curve.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dir = widget.direction == 0 ? 1.0 : widget.direction.toDouble();
    return FadeTransition(
      opacity: _curve,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: Offset(0, 0.045 * dir),
          end: Offset.zero,
        ).animate(_curve),
        child: widget.child,
      ),
    );
  }
}

/// Gentle GPU-composited entrance for Library empty-state views so switching
/// into Favorites, Trash, or an empty Folder feels alive and deliberate.
class _LibraryEmptyEntrance extends StatefulWidget {
  const _LibraryEmptyEntrance({
    required this.direction,
    required this.child,
  });

  final int direction;
  final Widget child;

  @override
  State<_LibraryEmptyEntrance> createState() => _LibraryEmptyEntranceState();
}

class _LibraryEmptyEntranceState extends State<_LibraryEmptyEntrance>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 220),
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
    if (MeowoMotion.reduce(context)) {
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
    return FadeTransition(
      opacity: _curve,
      child: ScaleTransition(
        scale: Tween<double>(begin: 0.96, end: 1.0).animate(_curve),
        child: widget.child,
      ),
    );
  }
}

