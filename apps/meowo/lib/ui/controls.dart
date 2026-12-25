import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';

import 'motion.dart';
import 'spring_thumb.dart';
import 'surfaces.dart';
import 'tokens.dart';

/// Item descriptor for [MeowoSegmentedControl].
class MeowoSegment<T> {
  const MeowoSegment({
    required this.value,
    required this.label,
    this.icon,
    this.iconOnly = false,
    this.key,
  });

  final T value;
  final String label;
  final IconData? icon;
  final bool iconOnly;
  final Key? key;
}

/// Spring-driven fluid sliding segmented control supporting both taps and direct
/// horizontal finger dragging with subtle velocity-coupled stretch and haptic
/// segment ticks.
class MeowoSegmentedControl<T> extends StatefulWidget {
  const MeowoSegmentedControl({
    super.key,
    required this.segments,
    required this.value,
    required this.onChanged,
    this.height = 38,
    this.solidPrimaryThumb = false,
  });

  final List<MeowoSegment<T>> segments;
  final T value;
  final ValueChanged<T> onChanged;
  final double height;

  /// When true, renders the active pill in solid `primary` with `onPrimary`
  /// ink; when false, renders an elevated tonal paper pill (`cardColor`) with
  /// crisp `primary` icon and `onSurface` label.
  final bool solidPrimaryThumb;

  @override
  State<MeowoSegmentedControl<T>> createState() =>
      _MeowoSegmentedControlState<T>();
}

class _MeowoSegmentedControlState<T> extends State<MeowoSegmentedControl<T>>
    with SingleTickerProviderStateMixin, SpringThumbMixin {
  static const double _inset = 3.0;
  static const SpringThumbConfig _springConfig = SpringThumbConfig(
    inset: _inset,
    slideK: 280.0,
    slideC: 28.0,
    followK: 540.0,
    followC: 42.0,
    stretchK: 165.0,
    stretchC: 10.5,
    stretchGain: 1.0e-4,
    reach: 8.0,
  );

  @override
  SpringThumbConfig get springConfig => _springConfig;

  @override
  int get springItemCount => widget.segments.length;

  @override
  void initState() {
    super.initState();
    initSpringThumb(_indexOf(widget.value));
  }

  int _indexOf(T value) =>
      widget.segments.indexWhere((segment) => segment.value == value);

  @override
  void didUpdateWidget(covariant MeowoSegmentedControl<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (isSpringDragging) return;
    final next = _indexOf(widget.value);
    setSpringTarget(next, animate: next >= 0);
  }

  @override
  void dispose() {
    disposeSpringThumb();
    super.dispose();
  }

  double _effectiveHeight = 36.0;

  Rect get _thumbRect {
    final stretch = springStretch.clamp(0.88, 1.18);
    final h = _effectiveHeight;
    final thumbHeight = math.max(12.0, h - _inset * 2);
    final width = math.max(8.0, springSlotWidth * stretch);
    final height = thumbHeight / math.sqrt(stretch);
    return Rect.fromCenter(
      center: Offset(springX, h / 2),
      width: width,
      height: height,
    );
  }

  void _finishDrag([int? index]) {
    final clamped = finishSpringDrag(index);
    final chosen = widget.segments[clamped].value;
    if (chosen != widget.value) {
      widget.onChanged(chosen);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isLight = scheme.brightness == Brightness.light;
    springReduced = MeowoMotion.reduce(context);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final count = widget.segments.length;
    if (count == 0) return const SizedBox.shrink();

    final trackColor = isLight
        ? scheme.surfaceContainerHigh
        : scheme.surfaceContainerLow;
    final thumbColor = widget.solidPrimaryThumb
        ? scheme.primary
        : (isLight
              ? MeowoSurface.cardColor(scheme)
              : scheme.surfaceContainerHighest);

    final textScaler = MediaQuery.textScalerOf(context);
    final effectiveHeight = math.max(
      widget.height,
      textScaler.scale(MeowoType.label) * 1.35 + _inset * 2 + 8.0,
    );
    _effectiveHeight = effectiveHeight;
    return SizedBox(
      height: effectiveHeight,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final width = constraints.maxWidth;
          final segWidth = math.max(1.0, (width - _inset * 2) / count);
          syncSpringGeometry(width: width, slotWidth: segWidth, rtl: rtl);
          return GestureDetector(
            behavior: HitTestBehavior.translucent,
            dragStartBehavior: DragStartBehavior.down,
            onHorizontalDragStart: onSpringDragStart,
            onHorizontalDragUpdate: onSpringDragUpdate,
            onHorizontalDragEnd: (_) => _finishDrag(),
            onHorizontalDragCancel: () =>
                _finishDrag(_indexOf(widget.value)),
            child: DecoratedBox(
              decoration: BoxDecoration(
                color: trackColor,
                borderRadius: BorderRadius.circular(100),
              ),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  if (springTargetIndex >= 0)
                    ListenableBuilder(
                      listenable: springRepaint,
                      builder: (context, child) {
                        final rect = _thumbRect;
                        return Positioned.fromRect(
                          rect: rect,
                          child: child!,
                        );
                      },
                      child: IgnorePointer(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: thumbColor,
                            borderRadius: BorderRadius.circular(100),
                            border: (!isLight && !widget.solidPrimaryThumb)
                                ? MeowoSurface.hairlineBorder(context)
                                : null,
                            boxShadow: isLight && !widget.solidPrimaryThumb
                                ? [
                                    BoxShadow(
                                      color: Colors.black.withValues(
                                        alpha: 0.08,
                                      ),
                                      blurRadius: 6,
                                      offset: const Offset(0, 1.5),
                                    ),
                                  ]
                                : const [],
                          ),
                        ),
                      ),
                    ),
                  Padding(
                    padding: const EdgeInsets.all(_inset),
                    child: Row(
                      children: [
                        for (var i = 0; i < count; i++)
                          Expanded(
                            child: _SegmentItem<T>(
                              segment: widget.segments[i],
                              selected: widget.segments[i].value == widget.value,
                              solidPrimaryThumb: widget.solidPrimaryThumb,
                              onTap: () {
                                if (widget.segments[i].value != widget.value) {
                                  unawaited(HapticFeedback.selectionClick());
                                  widget.onChanged(widget.segments[i].value);
                                }
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _SegmentItem<T> extends StatelessWidget {
  const _SegmentItem({
    required this.segment,
    required this.selected,
    required this.solidPrimaryThumb,
    required this.onTap,
  });

  final MeowoSegment<T> segment;
  final bool selected;
  final bool solidPrimaryThumb;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reduced = MeowoMotion.reduce(context);
    final iconColor = selected
        ? (solidPrimaryThumb ? scheme.onPrimary : scheme.primary)
        : scheme.onSurfaceVariant;
    final textColor = selected
        ? (solidPrimaryThumb ? scheme.onPrimary : scheme.onSurface)
        : scheme.onSurfaceVariant;

    return Semantics(
      button: true,
      selected: selected,
      label: segment.label,
      child: Material(
        color: Colors.transparent,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          key: segment.key,
          onTap: onTap,
          splashFactory: NoSplash.splashFactory,
          highlightColor: scheme.onSurface.withValues(alpha: 0.05),
          child: Center(
            child: segment.iconOnly && segment.icon != null
                ? Tooltip(
                    message: segment.label,
                    excludeFromSemantics: true,
                    child: Icon(
                      segment.icon,
                      size: MeowoIconSize.sm,
                      color: iconColor,
                    ),
                  )
                : Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (segment.icon != null) ...[
                          Icon(
                            segment.icon,
                            size: MeowoIconSize.xs,
                            color: iconColor,
                          ),
                          const SizedBox(width: 5),
                        ],
                        Flexible(
                          child: ExcludeSemantics(
                            child: AnimatedDefaultTextStyle(
                              duration: reduced
                                  ? Duration.zero
                                  : MeowoMotion.exitFast,
                              style: MeowoType.labelStyle(
                                textColor,
                                weight: selected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                              ),
                              child: Text(
                                segment.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
          ),
        ),
      ),
    );
  }
}

/// Material 3 Expressive gapped-track superellipse slider with a vertical
/// capsule bar thumb that subtly sharpens while active.
class MeowoExpressiveSlider extends StatefulWidget {
  const MeowoExpressiveSlider({
    super.key,
    required this.value,
    required this.onChanged,
    this.onChangeEnd,
    this.min = 0.0,
    this.max = 1.0,
    this.divisions,
    this.semanticLabel,
    this.semanticFormatterCallback,
    this.trackHeight = 10.0,
    this.thumbHeight = 28.0,
  });

  final double value;
  final ValueChanged<double>? onChanged;
  final ValueChanged<double>? onChangeEnd;
  final double min;
  final double max;
  final int? divisions;
  final String? semanticLabel;
  final String Function(double)? semanticFormatterCallback;
  final double trackHeight;
  final double thumbHeight;

  @override
  State<MeowoExpressiveSlider> createState() => _MeowoExpressiveSliderState();
}

class _MeowoExpressiveSliderState extends State<MeowoExpressiveSlider>
    with SingleTickerProviderStateMixin {
  late final AnimationController _activation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 110),
  );
  double? _dragValue;

  bool get _enabled => widget.onChanged != null;
  double get _range => widget.max - widget.min;
  double get _normalized =>
      _range <= 0 ? 0.0 : ((widget.value - widget.min) / _range).clamp(0.0, 1.0);

  @override
  void dispose() {
    _activation.dispose();
    super.dispose();
  }

  double _snap(double normalized) {
    final clamped = normalized.clamp(0.0, 1.0);
    final divisions = widget.divisions;
    final snapped = divisions == null || divisions <= 0
        ? clamped
        : (clamped * divisions).round() / divisions;
    return widget.min + snapped * _range;
  }

  double _normalizedAt(Offset local, double width) {
    const inset = 4.0;
    final span = width - inset * 2;
    if (span <= 0) return 0.0;
    final t = ((local.dx - inset) / span).clamp(0.0, 1.0);
    return Directionality.of(context) == TextDirection.rtl ? 1.0 - t : t;
  }

  void _update(double normalized) {
    final next = _snap(normalized);
    _dragValue = next;
    if (next != widget.value) {
      widget.onChanged?.call(next);
    }
  }

  void _start(Offset local, double width) {
    if (MeowoMotion.reduce(context)) {
      _activation.value = 1.0;
    } else {
      _activation.forward();
    }
    _update(_normalizedAt(local, width));
  }

  void _end() {
    if (MeowoMotion.reduce(context)) {
      _activation.value = 0.0;
    } else {
      _activation.reverse();
    }
    final value = _dragValue;
    _dragValue = null;
    if (value != null) {
      widget.onChangeEnd?.call(value);
    }
  }

  void _step(int direction) {
    if (!_enabled) return;
    final delta = 1.0 / (widget.divisions ?? 10);
    final next = _snap(_normalized + delta * direction);
    if (next != widget.value) {
      widget.onChanged?.call(next);
      widget.onChangeEnd?.call(next);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final textDirection = Directionality.of(context);
    final step = 1.0 / (widget.divisions ?? 10);
    String formatValue(double raw) {
      if (widget.semanticFormatterCallback != null) {
        return widget.semanticFormatterCallback!(raw);
      }
      final pct = _range <= 0
          ? 0
          : (((raw - widget.min) / _range).clamp(0.0, 1.0) * 100).round();
      return '$pct%';
    }

    final formatted = formatValue(widget.value);
    final increased = formatValue(_snap(_normalized + step));
    final decreased = formatValue(_snap(_normalized - step));

    return Semantics(
      slider: true,
      enabled: _enabled,
      label: widget.semanticLabel,
      value: formatted,
      increasedValue: increased,
      decreasedValue: decreased,
      onIncrease: _enabled ? () => _step(1) : null,
      onDecrease: _enabled ? () => _step(-1) : null,
      child: FocusableActionDetector(
        enabled: _enabled,
        mouseCursor: _enabled ? SystemMouseCursors.click : MouseCursor.defer,
        shortcuts: {
          const SingleActivator(LogicalKeyboardKey.arrowRight):
              _SliderStepIntent(textDirection == TextDirection.ltr ? 1 : -1),
          const SingleActivator(LogicalKeyboardKey.arrowLeft):
              _SliderStepIntent(textDirection == TextDirection.ltr ? -1 : 1),
        },
        actions: {
          _SliderStepIntent: CallbackAction<_SliderStepIntent>(
            onInvoke: (intent) {
              _step(intent.direction);
              return null;
            },
          ),
        },
        child: SizedBox(
          height: math.max(widget.thumbHeight + 8, 36),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = constraints.maxWidth;
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                excludeFromSemantics: true,
                dragStartBehavior: DragStartBehavior.down,
                onHorizontalDragStart: _enabled
                    ? (d) => _start(d.localPosition, width)
                    : null,
                onHorizontalDragUpdate: _enabled
                    ? (d) => _update(_normalizedAt(d.localPosition, width))
                    : null,
                onHorizontalDragEnd: _enabled ? (_) => _end() : null,
                onHorizontalDragCancel: _enabled ? _end : null,
                onTapDown: _enabled
                    ? (d) => _start(d.localPosition, width)
                    : null,
                onTapUp: _enabled ? (_) => _end() : null,
                onTapCancel: _enabled ? _end : null,
                child: RepaintBoundary(
                  child: CustomPaint(
                    size: Size(width, math.max(widget.thumbHeight + 8, 36)),
                    painter: MeowoGappedTrackPainter(
                      value: _normalized,
                      activation: _activation,
                      activeColor: _enabled
                          ? scheme.primary
                          : scheme.onSurface.withValues(alpha: 0.34),
                      inactiveColor: _enabled
                          ? scheme.surfaceContainerHighest
                          : scheme.onSurface.withValues(alpha: 0.12),
                      thumbColor: _enabled
                          ? scheme.primary
                          : scheme.onSurface.withValues(alpha: 0.38),
                      textDirection: textDirection,
                      trackHeight: widget.trackHeight,
                      thumbHeight: widget.thumbHeight,
                      divisions: widget.divisions,
                      tickActiveColor: scheme.onPrimary.withValues(alpha: 0.7),
                      tickInactiveColor: scheme.onSurfaceVariant.withValues(
                        alpha: 0.45,
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _SliderStepIntent extends Intent {
  const _SliderStepIntent(this.direction);
  final int direction;
}

/// Shared custom painter for M3 Expressive gapped superellipse tracks +
/// sharpening vertical-bar thumbs (used by both [MeowoExpressiveSlider] and
/// the Reader page progress scrubber).
class MeowoGappedTrackPainter extends CustomPainter {
  MeowoGappedTrackPainter({
    required this.value,
    required this.activation,
    required this.activeColor,
    required this.inactiveColor,
    required this.thumbColor,
    required this.textDirection,
    this.trackHeight = 10.0,
    this.thumbHeight = 28.0,
    this.gap = 5.0,
    this.divisions,
    this.tickActiveColor,
    this.tickInactiveColor,
  }) : super(repaint: activation);

  final double value;
  final Animation<double> activation;
  final Color activeColor;
  final Color inactiveColor;
  final Color thumbColor;
  final TextDirection textDirection;
  final double trackHeight;
  final double thumbHeight;
  final double gap;
  final int? divisions;
  final Color? tickActiveColor;
  final Color? tickInactiveColor;

  static const double _restThumbWidth = 4.0;
  static const double _activeThumbWidth = 2.4;

  void _paintTrackSegment(
    Canvas canvas,
    Rect rect,
    Color color, {
    required bool roundLeft,
    required bool roundRight,
  }) {
    if (rect.width <= 0.5) return;
    final outerRadius = Radius.circular(trackHeight / 2);
    const innerRadius = Radius.circular(2.0);
    canvas.drawRSuperellipse(
      RSuperellipse.fromRectAndCorners(
        rect,
        topLeft: roundLeft ? outerRadius : innerRadius,
        bottomLeft: roundLeft ? outerRadius : innerRadius,
        topRight: roundRight ? outerRadius : innerRadius,
        bottomRight: roundRight ? outerRadius : innerRadius,
      ),
      Paint()..color = color,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    final ltr = textDirection == TextDirection.ltr;
    final act = activation.value.clamp(0.0, 1.0);
    final effectiveTrackHeight = trackHeight + act * 2.0;
    final top = (size.height - effectiveTrackHeight) / 2;
    final bottom = top + effectiveTrackHeight;
    const inset = _restThumbWidth / 2 + 1.0;
    final travel = math.max(0.0, size.width - inset * 2);
    final t = value.clamp(0.0, 1.0);
    final x = inset + travel * (ltr ? t : 1.0 - t);

    final thumbWidth = lerpDouble(_restThumbWidth, _activeThumbWidth, act)!;
    final effectiveThumbHeight = thumbHeight + act * 3.0;
    final leftEnd = x - thumbWidth / 2 - gap;
    final rightStart = x + thumbWidth / 2 + gap;

    final leftColor = ltr ? activeColor : inactiveColor;
    final rightColor = ltr ? inactiveColor : activeColor;

    _paintTrackSegment(
      canvas,
      Rect.fromLTRB(0, top, leftEnd, bottom),
      leftColor,
      roundLeft: true,
      roundRight: false,
    );
    _paintTrackSegment(
      canvas,
      Rect.fromLTRB(rightStart, top, size.width, bottom),
      rightColor,
      roundLeft: false,
      roundRight: true,
    );

    if (divisions != null && divisions! > 0 && divisions! <= 20) {
      final activeTickPaint = tickActiveColor != null
          ? (Paint()..color = tickActiveColor!)
          : null;
      final inactiveTickPaint = tickInactiveColor != null
          ? (Paint()..color = tickInactiveColor!)
          : null;
      for (var i = 0; i <= divisions!; i++) {
        final tickX = inset + travel * (i / divisions!);
        if (tickX > leftEnd - 2 && tickX < rightStart + 2) continue;
        final isActive = (tickX < x) == ltr;
        final paint = isActive ? activeTickPaint : inactiveTickPaint;
        if (paint != null) {
          canvas.drawCircle(Offset(tickX, size.height / 2), 1.6, paint);
        }
      }
    }

    canvas.drawRSuperellipse(
      RSuperellipse.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(x, size.height / 2),
          width: thumbWidth,
          height: effectiveThumbHeight,
        ),
        const Radius.circular(100),
      ),
      Paint()..color = thumbColor,
    );
  }

  @override
  bool shouldRepaint(covariant MeowoGappedTrackPainter oldDelegate) =>
      oldDelegate.value != value ||
      oldDelegate.activeColor != activeColor ||
      oldDelegate.inactiveColor != inactiveColor ||
      oldDelegate.thumbColor != thumbColor ||
      oldDelegate.tickActiveColor != tickActiveColor ||
      oldDelegate.tickInactiveColor != tickInactiveColor ||
      oldDelegate.activation != activation ||
      oldDelegate.textDirection != textDirection ||
      oldDelegate.trackHeight != trackHeight ||
      oldDelegate.thumbHeight != thumbHeight ||
      oldDelegate.gap != gap ||
      oldDelegate.divisions != divisions;
}

/// Borderless filled-pill search field inspired by Prism UI's SearchField:
/// relies on clean surface lightness separation rather than a gray outline
/// border, and smoothly reveals a circular clear button while non-empty.
class MeowoPillSearchField extends StatelessWidget {
  const MeowoPillSearchField({
    super.key,
    this.fieldKey,
    this.focusNode,
    required this.controller,
    required this.hintText,
    required this.clearTooltip,
    required this.onChanged,
    required this.onClear,
    this.fillColor,
    this.height = MeowoControl.standardHeight,
    this.fontSize = MeowoType.body,
    this.clearButtonKey,
  });

  final Key? fieldKey;
  final FocusNode? focusNode;
  final TextEditingController controller;
  final String hintText;
  final String clearTooltip;
  final ValueChanged<String> onChanged;
  final VoidCallback onClear;
  final Color? fillColor;
  final double height;
  final double fontSize;
  final Key? clearButtonKey;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reduced = MeowoMotion.reduce(context);
    final fill = fillColor ?? MeowoSurface.cardColor(scheme);
    final pillBorder = OutlineInputBorder(
      borderRadius: BorderRadius.circular(100),
      borderSide: BorderSide.none,
    );

    return TextField(
      key: fieldKey,
      focusNode: focusNode,
      controller: controller,
      textInputAction: TextInputAction.search,
      textAlignVertical: TextAlignVertical.center,
      style: TextStyle(fontSize: fontSize, color: scheme.onSurface),
      onChanged: onChanged,
      decoration: InputDecoration(
        isDense: true,
        filled: true,
        fillColor: fill,
        hintText: hintText,
        hintStyle: TextStyle(
          fontSize: fontSize,
          color: scheme.onSurfaceVariant,
        ),
        constraints: BoxConstraints(minHeight: height),
        contentPadding: const EdgeInsetsDirectional.only(
          start: 4,
          end: 10,
          top: 9,
          bottom: 9,
        ),
        border: pillBorder,
        enabledBorder: pillBorder,
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(100),
          borderSide: BorderSide(
            color: scheme.primary.withValues(alpha: 0.72),
            width: 1.5,
          ),
        ),
        prefixIcon: Padding(
          padding: const EdgeInsetsDirectional.only(start: 12, end: 6),
          child: Icon(
            Icons.search,
            size: MeowoIconSize.sm,
            color: scheme.onSurfaceVariant,
          ),
        ),
        prefixIconConstraints: const BoxConstraints(minWidth: 36, minHeight: 36),
        suffixIcon: ValueListenableBuilder<TextEditingValue>(
          valueListenable: controller,
          builder: (context, value, _) {
            final hasText = value.text.isNotEmpty;
            return AnimatedSwitcher(
              duration: reduced ? Duration.zero : MeowoMotion.exitFast,
              child: !hasText
                  ? const SizedBox.shrink(key: ValueKey('pill-search-empty'))
                  : IconButton(
                      key: clearButtonKey,
                      tooltip: clearTooltip,
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 34,
                        minHeight: 34,
                      ),
                      icon: Icon(
                        Icons.close,
                        size: MeowoIconSize.xs,
                        color: scheme.onSurfaceVariant,
                      ),
                      onPressed: onClear,
                    ),
            );
          },
        ),
      ),
    );
  }
}

/// Consistent MD3 dialog header pairing a `34x34` Monet primaryContainer
/// superellipse icon badge with a calibrated `titleLarge` heading.
class MeowoDialogHeader extends StatelessWidget {
  const MeowoDialogHeader({
    super.key,
    required this.icon,
    required this.title,
  });

  final IconData icon;
  final String title;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      children: [
        Container(
          width: 34,
          height: 34,
          decoration: ShapeDecoration(
            color: scheme.primaryContainer,
            shape: MeowoSurface.superellipse(10),
          ),
          child: Icon(
            icon,
            size: MeowoIconSize.sm,
            color: scheme.onPrimaryContainer,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            title,
            style: Theme.of(
              context,
            ).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w600),
          ),
        ),
      ],
    );
  }
}

/// Stretching-edge vertical rail indicator for primary sidebar destinations.
/// When switching rows, the leading edge races ahead (`easeOutCubic`) while
/// the trailing edge chases behind (`easeInOutCubic`), creating a liquid
/// stretch-and-snap transition.
class MeowoSidebarIndicator extends StatefulWidget {
  const MeowoSidebarIndicator({
    super.key,
    required this.selectedIndex,
    required this.stride,
    this.startInset = 4.0,
    this.indicatorWidth = 3.0,
    this.indicatorHeight = 18.0,
    this.color,
  });

  /// Active destination index, or negative when hidden (e.g. a nested folder
  /// below the primary destinations is active).
  final int selectedIndex;
  final double stride;
  final double startInset;
  final double indicatorWidth;
  final double indicatorHeight;
  final Color? color;

  @override
  State<MeowoSidebarIndicator> createState() => _MeowoSidebarIndicatorState();
}

class _MeowoSidebarIndicatorState extends State<MeowoSidebarIndicator>
    with SingleTickerProviderStateMixin {
  static const _duration = Duration(milliseconds: 230);

  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: _duration,
    value: 1.0,
  );
  late int _fromIndex = widget.selectedIndex >= 0 ? widget.selectedIndex : 0;
  late int _lastVisibleIndex =
      widget.selectedIndex >= 0 ? widget.selectedIndex : 0;

  @override
  void didUpdateWidget(covariant MeowoSidebarIndicator oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex) {
      if (oldWidget.selectedIndex >= 0 && widget.selectedIndex >= 0) {
        _fromIndex = oldWidget.selectedIndex;
        _lastVisibleIndex = widget.selectedIndex;
        if (MeowoMotion.reduce(context)) {
          _controller.value = 1.0;
        } else {
          _controller.forward(from: 0.0);
        }
      } else if (widget.selectedIndex >= 0) {
        _fromIndex = widget.selectedIndex;
        _lastVisibleIndex = widget.selectedIndex;
        _controller.value = 1.0;
      } else {
        _fromIndex = _lastVisibleIndex;
        _controller.value = 1.0;
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double _topOf(int index) =>
      index * widget.stride + (widget.stride - widget.indicatorHeight) / 2;

  @override
  Widget build(BuildContext context) {
    final visible = widget.selectedIndex >= 0;
    final reduced = MeowoMotion.reduce(context);
    final color = widget.color ?? Theme.of(context).colorScheme.primary;
    final targetIndex = visible ? widget.selectedIndex : _lastVisibleIndex;
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        final t = _controller.value;
        final from = _topOf(_fromIndex);
        final to = _topOf(targetIndex);
        final lead = Curves.easeOutCubic.transform(math.min(1.0, t / 0.60));
        final trail = Curves.easeInOutCubic.transform(
          math.max(0.0, (t - 0.32) / 0.68),
        );
        final double top;
        final double bottom;
        if (to >= from) {
          top = lerpDouble(from, to, trail)!;
          bottom = lerpDouble(from, to, lead)!;
        } else {
          top = lerpDouble(from, to, lead)!;
          bottom = lerpDouble(from, to, trail)!;
        }
        return PositionedDirectional(
          start: widget.startInset,
          top: top,
          width: widget.indicatorWidth,
          height: math.max(
            widget.indicatorHeight,
            bottom - top + widget.indicatorHeight,
          ),
          child: child!,
        );
      },
      child: IgnorePointer(
        child: AnimatedScale(
          scale: visible ? 1.0 : 0.35,
          duration:
              reduced ? Duration.zero : const Duration(milliseconds: 160),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration:
                reduced ? Duration.zero : const Duration(milliseconds: 150),
            curve: Curves.easeOutCubic,
            decoration: ShapeDecoration(
              color: color.withValues(alpha: visible ? 1.0 : 0.0),
              shape: const StadiumBorder(),
            ),
          ),
        ),
      ),
    );
  }
}

/// Reports layout height changes of [child] via a post-frame callback without
/// triggering extra rebuilds when height stays within `0.5px`.
class MeowoHeightReporter extends SingleChildRenderObjectWidget {
  const MeowoHeightReporter({
    super.key,
    required this.onHeightChanged,
    required super.child,
  });

  final ValueChanged<double> onHeightChanged;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeowoHeightReporter(onHeightChanged);

  @override
  void updateRenderObject(
    BuildContext context,
    covariant RenderObject renderObject,
  ) {
    (renderObject as _RenderMeowoHeightReporter).onHeightChanged =
        onHeightChanged;
  }
}

class _RenderMeowoHeightReporter extends RenderProxyBox {
  _RenderMeowoHeightReporter(this._onHeightChanged);

  ValueChanged<double> _onHeightChanged;
  double _lastReportedHeight = -1.0;
  bool _callbackScheduled = false;

  set onHeightChanged(ValueChanged<double> value) {
    _onHeightChanged = value;
  }

  @override
  void performLayout() {
    super.performLayout();
    final h = size.height;
    if ((h - _lastReportedHeight).abs() > 0.5 && !_callbackScheduled) {
      _callbackScheduled = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _callbackScheduled = false;
        if (!attached) return;
        final next = size.height;
        if ((next - _lastReportedHeight).abs() > 0.5) {
          _lastReportedHeight = next;
          _onHeightChanged(next);
        }
      });
    }
  }
}
