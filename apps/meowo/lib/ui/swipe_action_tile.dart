import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';

import 'motion.dart';
import 'tokens.dart';

/// Descriptor for one horizontal swipe action revealed beside a rounded card.
class MeowoSwipeAction {
  const MeowoSwipeAction({
    required this.icon,
    required this.label,
    required this.backgroundColor,
    required this.foregroundColor,
    required this.onTriggered,
  });

  final IconData icon;
  final String label;
  final Color backgroundColor;
  final Color foregroundColor;
  final FutureOr<void> Function() onTriggered;
}

/// Tactile horizontal swipe wrapper for rounded cards (To Do items, Memo
/// bubbles) that reveals an independent, fully rounded action pill separated
/// from the sliding card by a clean [gap] — avoiding the half-rounded,
/// half-straight clipping seam produced by stock [Dismissible].
class MeowoSwipeActionTile extends StatefulWidget {
  const MeowoSwipeActionTile({
    super.key,
    required this.child,
    this.startAction,
    this.endAction,
    this.actionRadius = MeowoRadius.md,
    this.gap = 8.0,
    this.triggerExtent = 76.0,
    this.maxExtent = 124.0,
  });

  final Widget child;
  final MeowoSwipeAction? startAction;
  final MeowoSwipeAction? endAction;
  final double actionRadius;
  final double gap;
  final double triggerExtent;
  final double maxExtent;

  @override
  State<MeowoSwipeActionTile> createState() => _MeowoSwipeActionTileState();
}

class _MeowoSwipeActionTileState extends State<MeowoSwipeActionTile>
    with SingleTickerProviderStateMixin {
  late final AnimationController _settleCtrl;
  double _dx = 0.0;
  double _rawDrag = 0.0;
  double _settleStartDx = 0.0;
  bool _armed = false;
  bool _triggering = false;

  @override
  void initState() {
    super.initState();
    _settleCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    )..addListener(_onSettleTick);
  }

  @override
  void didUpdateWidget(covariant MeowoSwipeActionTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    final noActions = widget.startAction == null && widget.endAction == null;
    if (noActions && (_dx != 0.0 || _armed || _settleCtrl.isAnimating)) {
      _settleCtrl.stop();
      _dx = 0.0;
      _rawDrag = 0.0;
      _armed = false;
    }
  }

  @override
  void dispose() {
    _settleCtrl
      ..removeListener(_onSettleTick)
      ..dispose();
    super.dispose();
  }

  void _onSettleTick() {
    if (!mounted) return;
    final t = Curves.easeOutCubic.transform(_settleCtrl.value);
    setState(() {
      _dx = _settleStartDx * (1.0 - t);
    });
  }

  double _applyResistance(double raw) {
    final abs = raw.abs();
    if (abs <= widget.triggerExtent) return raw;
    final excess = abs - widget.triggerExtent;
    final resisted =
        (widget.triggerExtent + excess * 0.28).clamp(0.0, widget.maxExtent);
    return raw.isNegative ? -resisted : resisted;
  }

  void _onDragStart(DragStartDetails details) {
    if (widget.startAction == null && widget.endAction == null) return;
    _settleCtrl.stop();
    _rawDrag = _dx;
    _armed = _dx.abs() >= widget.triggerExtent;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final logicalDelta = isRtl ? -details.delta.dx : details.delta.dx;
    var nextRaw = _rawDrag + logicalDelta;
    if (nextRaw > 0 && widget.startAction == null) nextRaw = 0;
    if (nextRaw < 0 && widget.endAction == null) nextRaw = 0;
    _rawDrag = nextRaw;
    final nextDx = _applyResistance(nextRaw);
    final nextArmed = nextDx.abs() >= widget.triggerExtent;
    if (nextArmed && !_armed) {
      unawaited(HapticFeedback.selectionClick());
    }
    _armed = nextArmed;
    if ((nextDx - _dx).abs() > 0.2) {
      setState(() => _dx = nextDx);
    }
  }

  void _onDragEnd(DragEndDetails details) {
    final triggeredAction = _armed
        ? (_dx > 0 ? widget.startAction : widget.endAction)
        : null;
    _armed = false;
    _rawDrag = 0.0;
    _animateBack();
    if (triggeredAction != null && !_triggering) {
      _triggering = true;
      unawaited(
        Future<void>.sync(triggeredAction.onTriggered).whenComplete(() {
          _triggering = false;
        }),
      );
    }
  }

  void _onDragCancel() {
    _armed = false;
    _rawDrag = 0.0;
    _animateBack();
  }

  void _animateBack() {
    if (_dx.abs() < 0.5) {
      if (_dx != 0.0) setState(() => _dx = 0.0);
      return;
    }
    if (MeowoMotion.reduce(context)) {
      setState(() => _dx = 0.0);
      return;
    }
    _settleStartDx = _dx;
    _settleCtrl.forward(from: 0.0);
  }

  Widget _buildActionPill(
    MeowoSwipeAction action, {
    required double availableWidth,
    required bool isStart,
  }) {
    final width = availableWidth.clamp(0.0, widget.maxExtent - widget.gap);
    if (width <= 1.0) return const SizedBox.shrink();
    final opacity = (width / 30.0).clamp(0.0, 1.0);
    // Keep all 4 corners symmetrically rounded even while narrow so there is
    // never a half-rounded / half-square clipping edge.
    final effectiveRadius = math.min(widget.actionRadius, width / 2.0);
    final showLabel = width >= 82.0;
    final reduced = MeowoMotion.reduce(context);
    final bgColor = action.backgroundColor.withValues(
      alpha: action.backgroundColor.a * opacity,
    );
    final fgColor = action.foregroundColor.withValues(
      alpha: action.foregroundColor.a * opacity,
    );

    return AnimatedScale(
      scale: (_armed && !reduced) ? 1.04 : 1.0,
      duration: reduced ? Duration.zero : MeowoMotion.exitFast,
      curve: Curves.easeOut,
      child: Container(
        width: width,
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: BorderRadius.circular(effectiveRadius),
        ),
        clipBehavior: Clip.antiAlias,
        alignment: Alignment.center,
        padding: EdgeInsets.symmetric(horizontal: showLabel ? 10 : 4),
        child: showLabel
            ? Row(
                mainAxisSize: MainAxisSize.min,
                children: isStart
                    ? [
                        Icon(
                          action.icon,
                          size: MeowoIconSize.sm,
                          color: fgColor,
                        ),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            action.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeowoType.captionStyle(
                              fgColor,
                              weight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ]
                    : [
                        Flexible(
                          child: Text(
                            action.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: MeowoType.captionStyle(
                              fgColor,
                              weight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 5),
                        Icon(
                          action.icon,
                          size: MeowoIconSize.sm,
                          color: fgColor,
                        ),
                      ],
              )
            : Icon(
                action.icon,
                size: MeowoIconSize.sm,
                color: fgColor,
              ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasAnyAction = widget.startAction != null || widget.endAction != null;
    if (!hasAnyAction) return widget.child;

    final isRtl = Directionality.of(context) == TextDirection.rtl;
    final visualDx = isRtl ? -_dx : _dx;
    final revealStart = _dx > widget.gap && widget.startAction != null;
    final revealEnd = _dx < -widget.gap && widget.endAction != null;

    final customActions = <CustomSemanticsAction, VoidCallback>{
      if (widget.startAction != null)
        CustomSemanticsAction(label: widget.startAction!.label): () =>
            unawaited(Future<void>.sync(widget.startAction!.onTriggered)),
      if (widget.endAction != null)
        CustomSemanticsAction(label: widget.endAction!.label): () =>
            unawaited(Future<void>.sync(widget.endAction!.onTriggered)),
    };

    return Semantics(
      customSemanticsActions: customActions.isEmpty ? null : customActions,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragStart: _onDragStart,
        onHorizontalDragUpdate: _onDragUpdate,
        onHorizontalDragEnd: _onDragEnd,
        onHorizontalDragCancel: _onDragCancel,
        child: ClipRect(
          clipBehavior: _dx.abs() > 0.5 ? Clip.hardEdge : Clip.none,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              if (revealStart)
                PositionedDirectional(
                  start: 0,
                  top: 0,
                  bottom: 0,
                  child: _buildActionPill(
                    widget.startAction!,
                    availableWidth: _dx - widget.gap,
                    isStart: true,
                  ),
                ),
              if (revealEnd)
                PositionedDirectional(
                  end: 0,
                  top: 0,
                  bottom: 0,
                  child: _buildActionPill(
                    widget.endAction!,
                    availableWidth: -_dx - widget.gap,
                    isStart: false,
                  ),
                ),
              Transform.translate(
                offset: Offset(visualDx, 0),
                child: widget.child,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
