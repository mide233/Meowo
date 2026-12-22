import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/controls.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';

const ValueKey<String> kPageMarginsDialogKey = ValueKey<String>(
  'page-margins-dialog',
);
const ValueKey<String> kPageMarginsApplyKey = ValueKey<String>(
  'page-margins-apply',
);

/// Opens the origin-invariant Page Margins dialog.
///
/// Expanding margins never shifts existing source PDF content or annotations;
/// it adds writable paper around `[0, width] x [0, height]`.
Future<PageMargins?> showPageMarginsDialog(
  BuildContext context, {
  required PageMargins initial,
}) {
  return showMeowoDialog<PageMargins>(
    context: context,
    builder: (dialogContext) => _PageMarginsDialog(initial: initial),
  );
}

class _PageMarginsTween extends Tween<PageMargins> {
  _PageMarginsTween({super.end});

  @override
  PageMargins lerp(double t) {
    final a = begin ?? PageMargins.zero;
    final b = end ?? PageMargins.zero;
    return PageMargins(
      top: lerpDouble(a.top, b.top, t) ?? b.top,
      right: lerpDouble(a.right, b.right, t) ?? b.right,
      bottom: lerpDouble(a.bottom, b.bottom, t) ?? b.bottom,
      left: lerpDouble(a.left, b.left, t) ?? b.left,
    );
  }
}

class _PageMarginsDialog extends StatefulWidget {
  const _PageMarginsDialog({required this.initial});

  final PageMargins initial;

  @override
  State<_PageMarginsDialog> createState() => _PageMarginsDialogState();
}

class _PageMarginsDialogState extends State<_PageMarginsDialog> {
  late double _top;
  late double _right;
  late double _bottom;
  late double _left;
  bool _draggingSlider = false;

  @override
  void initState() {
    super.initState();
    _top = widget.initial.top.clamp(0, 600).toDouble();
    _right = widget.initial.right.clamp(0, 600).toDouble();
    _bottom = widget.initial.bottom.clamp(0, 600).toDouble();
    _left = widget.initial.left.clamp(0, 600).toDouble();
  }

  PageMargins get _current => PageMargins(
    top: _top.roundToDouble(),
    right: _right.roundToDouble(),
    bottom: _bottom.roundToDouble(),
    left: _left.roundToDouble(),
  );

  void _applyPreset(PageMargins m) {
    setState(() {
      _draggingSlider = false;
      _top = m.top;
      _right = m.right;
      _bottom = m.bottom;
      _left = m.left;
    });
  }

  Widget _presetPill({
    required Key key,
    required String label,
    required bool selected,
    required VoidCallback onTap,
    required ColorScheme scheme,
    required bool reduced,
  }) {
    final shape = MeowoSurface.superellipse(12);
    return MeowoPressScale(
      child: AnimatedContainer(
        duration: reduced ? Duration.zero : MeowoMotion.exitFast,
        curve: Curves.easeOutCubic,
        decoration: ShapeDecoration(
          color: selected
              ? scheme.primaryContainer
              : MeowoSurface.floatingTileColor(scheme),
          shape: MeowoSurface.superellipse(
            12,
            side: BorderSide(
              color: selected
                  ? scheme.primary.withValues(alpha: 0.45)
                  : MeowoSurface.dividerColor(scheme),
              width: selected ? 1.1 : 0.8,
            ),
          ),
        ),
        child: Material(
          type: MaterialType.transparency,
          child: InkWell(
            key: key,
            customBorder: shape,
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Center(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: MeowoType.labelStyle(
                    selected ? scheme.onPrimaryContainer : scheme.onSurface,
                    weight: selected ? FontWeight.w600 : FontWeight.w500,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _sliderRow({
    required String label,
    required double value,
    required ValueChanged<double> onChanged,
    required String keyName,
    required ColorScheme scheme,
  }) {
    final rounded = value.round();
    final active = rounded > 0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          SizedBox(
            width: 56,
            child: Text(
              label,
              style: MeowoType.labelStyle(
                scheme.onSurface,
                weight: FontWeight.w500,
              ),
            ),
          ),
          Expanded(
            child: MeowoExpressiveSlider(
              key: ValueKey('margin-slider-$keyName'),
              value: value,
              min: 0,
              max: 600,
              divisions: 30,
              trackHeight: 8.0,
              thumbHeight: 22.0,
              semanticLabel: '$label $rounded pt',
              onChanged: (v) {
                if (!_draggingSlider) _draggingSlider = true;
                onChanged(v);
              },
              onChangeEnd: (_) {
                if (_draggingSlider) {
                  setState(() => _draggingSlider = false);
                }
              },
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 48,
            child: Text(
              '$rounded pt',
              textAlign: TextAlign.end,
              style: MeowoType.captionStyle(
                active ? scheme.primary : scheme.onSurfaceVariant,
                weight: active ? FontWeight.w600 : FontWeight.w400,
                tabularFigures: true,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPreview(
    BuildContext context,
    PageMargins m,
    ColorScheme scheme,
  ) {
    final isLight = Theme.of(context).brightness == Brightness.light;
    final expandedPaperColor = isLight
        ? Color.alphaBlend(
            scheme.primary.withValues(alpha: 0.08),
            scheme.surfaceContainerLowest,
          )
        : Color.alphaBlend(
            scheme.primary.withValues(alpha: 0.14),
            scheme.surfaceContainerHigh,
          );
    final sourcePageColor = isLight
        ? const Color(0xFFFFFFFF)
        : MeowoSurface.cardColor(scheme);
    final lineColor = scheme.onSurface.withValues(alpha: isLight ? 0.14 : 0.22);

    return Container(
      height: 132,
      decoration: ShapeDecoration(
        color: scheme.brightness == Brightness.dark
            ? scheme.surfaceContainer
            : MeowoSurface.blockColor(scheme),
        shape: MeowoSurface.superellipse(
          16,
          side: BorderSide(
            color: MeowoSurface.dividerColor(scheme),
            width: 0.8,
          ),
        ),
      ),
      padding: const EdgeInsets.all(14),
      child: Center(
        child: AspectRatio(
          aspectRatio: (595 + m.left + m.right) / (842 + m.top + m.bottom),
          child: Container(
            decoration: BoxDecoration(
              color: expandedPaperColor,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(
                color: m.isZero
                    ? scheme.outlineVariant
                    : scheme.primary.withValues(alpha: 0.45),
                width: 1,
              ),
              boxShadow: MeowoSurface.elevatedShadows(context),
            ),
            clipBehavior: Clip.antiAlias,
            child: LayoutBuilder(
              builder: (context, c) {
                final sx = c.maxWidth / (595 + m.left + m.right);
                final sy = c.maxHeight / (842 + m.top + m.bottom);
                return Stack(
                  children: [
                    Positioned(
                      left: m.left * sx,
                      top: m.top * sy,
                      width: 595 * sx,
                      height: 842 * sy,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: sourcePageColor,
                          border: Border.all(
                            color: scheme.primary.withValues(alpha: 0.72),
                            width: 1,
                          ),
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 6,
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: [
                              FractionallySizedBox(
                                widthFactor: 0.65,
                                child: Container(height: 2, color: lineColor),
                              ),
                              FractionallySizedBox(
                                widthFactor: 0.92,
                                child: Container(height: 1.5, color: lineColor),
                              ),
                              FractionallySizedBox(
                                widthFactor: 0.84,
                                child: Container(height: 1.5, color: lineColor),
                              ),
                              FractionallySizedBox(
                                widthFactor: 0.72,
                                child: Container(height: 1.5, color: lineColor),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final reduced = MeowoMotion.reduce(context);
    final m = _current;

    return AlertDialog(
      key: kPageMarginsDialogKey,
      insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      titlePadding: const EdgeInsets.fromLTRB(22, 20, 22, 12),
      contentPadding: const EdgeInsets.fromLTRB(22, 0, 22, 8),
      actionsPadding: const EdgeInsets.fromLTRB(22, 8, 22, 18),
      title: MeowoDialogHeader(
        icon: Icons.crop_free,
        title: l10n.pageMargins,
      ),
      content: SizedBox(
        width: 388,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TweenAnimationBuilder<PageMargins>(
                tween: _PageMarginsTween(end: m),
                duration: (_draggingSlider || reduced)
                    ? Duration.zero
                    : const Duration(milliseconds: 210),
                curve: Curves.easeOutCubic,
                builder: (context, animMargins, _) =>
                    _buildPreview(context, animMargins, scheme),
              ),
              const SizedBox(height: 14),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: _presetPill(
                          key: const ValueKey('margin-preset-none'),
                          label: l10n.marginsPresetNone,
                          selected: m.isZero,
                          onTap: () => _applyPreset(PageMargins.zero),
                          scheme: scheme,
                          reduced: reduced,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _presetPill(
                          key: const ValueKey('margin-preset-right'),
                          label: l10n.marginsPresetRight,
                          selected: m == const PageMargins(right: 220),
                          onTap: () =>
                              _applyPreset(const PageMargins(right: 220)),
                          scheme: scheme,
                          reduced: reduced,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: _presetPill(
                          key: const ValueKey('margin-preset-bottom'),
                          label: l10n.marginsPresetBottom,
                          selected: m == const PageMargins(bottom: 160),
                          onTap: () =>
                              _applyPreset(const PageMargins(bottom: 160)),
                          scheme: scheme,
                          reduced: reduced,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _presetPill(
                          key: const ValueKey('margin-preset-wide'),
                          label: l10n.marginsPresetWide,
                          selected:
                              m ==
                              const PageMargins(
                                top: 80,
                                right: 160,
                                bottom: 120,
                                left: 80,
                              ),
                          onTap: () => _applyPreset(
                            const PageMargins(
                              top: 80,
                              right: 160,
                              bottom: 120,
                              left: 80,
                            ),
                          ),
                          scheme: scheme,
                          reduced: reduced,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                decoration: ShapeDecoration(
                  color: scheme.brightness == Brightness.dark
                      ? scheme.surfaceContainer
                      : MeowoSurface.blockColor(scheme),
                  shape: MeowoSurface.superellipse(
                    16,
                    side: BorderSide(
                      color: MeowoSurface.dividerColor(scheme),
                      width: 0.8,
                    ),
                  ),
                ),
                padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _sliderRow(
                      label: l10n.marginRight,
                      value: _right,
                      onChanged: (v) => setState(() => _right = v),
                      keyName: 'right',
                      scheme: scheme,
                    ),
                    _sliderRow(
                      label: l10n.marginBottom,
                      value: _bottom,
                      onChanged: (v) => setState(() => _bottom = v),
                      keyName: 'bottom',
                      scheme: scheme,
                    ),
                    _sliderRow(
                      label: l10n.marginLeft,
                      value: _left,
                      onChanged: (v) => setState(() => _left = v),
                      keyName: 'left',
                      scheme: scheme,
                    ),
                    _sliderRow(
                      label: l10n.marginTop,
                      value: _top,
                      onChanged: (v) => setState(() => _top = v),
                      keyName: 'top',
                      scheme: scheme,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () {
            if (ModalRoute.of(context)?.isCurrent ?? false) {
              Navigator.pop(context);
            }
          },
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: kPageMarginsApplyKey,
          onPressed: () {
            if (ModalRoute.of(context)?.isCurrent ?? false) {
              Navigator.pop(context, _current);
            }
          },
          child: Text(l10n.save),
        ),
      ],
    );
  }
}
