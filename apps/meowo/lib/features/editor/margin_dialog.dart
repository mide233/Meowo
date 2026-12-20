import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/theme.dart';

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
  return showDialog<PageMargins>(
    context: context,
    builder: (context) => _PageMarginsDialog(initial: initial),
  );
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
      _top = m.top;
      _right = m.right;
      _bottom = m.bottom;
      _left = m.left;
    });
  }

  Widget _sliderRow(
    String label,
    double value,
    ValueChanged<double> onChanged,
    String keyName,
  ) {
    return Row(
      children: [
        SizedBox(
          width: 60,
          child: Text(label, style: const TextStyle(fontSize: 13)),
        ),
        Expanded(
          child: Slider(
            key: ValueKey('margin-slider-$keyName'),
            value: value,
            min: 0,
            max: 600,
            divisions: 30,
            label: '${value.round()} pt',
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 48,
          child: Text(
            '${value.round()} pt',
            textAlign: TextAlign.end,
            style: const TextStyle(fontSize: 12),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final m = _current;
    return AlertDialog(
      key: kPageMarginsDialogKey,
      title: Text(l10n.pageMargins),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Mini visual preview showing original page inside expanded margin.
              Center(
                child: Container(
                  width: 140,
                  height: 112,
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHighest,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  padding: const EdgeInsets.all(10),
                  child: Center(
                    child: AspectRatio(
                      aspectRatio: (595 + m.left + m.right) /
                          (842 + m.top + m.bottom),
                      child: Container(
                        decoration: BoxDecoration(
                          color: AppColors.paper,
                          border: Border.all(
                            color: scheme.outlineVariant,
                            width: 1,
                          ),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x18000000),
                              blurRadius: 4,
                              offset: Offset(0, 1),
                            ),
                          ],
                        ),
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
                                      color: Colors.white,
                                      border: Border.all(
                                        color: scheme.primary.withValues(
                                          alpha: 0.65,
                                        ),
                                        width: 1,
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
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  ChoiceChip(
                    key: const ValueKey('margin-preset-none'),
                    label: Text(l10n.marginsPresetNone),
                    selected: m.isZero,
                    onSelected: (_) => _applyPreset(PageMargins.zero),
                  ),
                  ChoiceChip(
                    key: const ValueKey('margin-preset-right'),
                    label: Text(l10n.marginsPresetRight),
                    selected: m == const PageMargins(right: 220),
                    onSelected: (_) =>
                        _applyPreset(const PageMargins(right: 220)),
                  ),
                  ChoiceChip(
                    key: const ValueKey('margin-preset-bottom'),
                    label: Text(l10n.marginsPresetBottom),
                    selected: m == const PageMargins(bottom: 160),
                    onSelected: (_) =>
                        _applyPreset(const PageMargins(bottom: 160)),
                  ),
                  ChoiceChip(
                    key: const ValueKey('margin-preset-wide'),
                    label: Text(l10n.marginsPresetWide),
                    selected: m ==
                        const PageMargins(
                          top: 80,
                          right: 160,
                          bottom: 120,
                          left: 80,
                        ),
                    onSelected: (_) => _applyPreset(
                      const PageMargins(
                        top: 80,
                        right: 160,
                        bottom: 120,
                        left: 80,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              _sliderRow(
                l10n.marginRight,
                _right,
                (v) => setState(() => _right = v),
                'right',
              ),
              _sliderRow(
                l10n.marginBottom,
                _bottom,
                (v) => setState(() => _bottom = v),
                'bottom',
              ),
              _sliderRow(
                l10n.marginLeft,
                _left,
                (v) => setState(() => _left = v),
                'left',
              ),
              _sliderRow(
                l10n.marginTop,
                _top,
                (v) => setState(() => _top = v),
                'top',
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: kPageMarginsApplyKey,
          onPressed: () => Navigator.pop(context, _current),
          child: Text(l10n.save),
        ),
      ],
    );
  }
}
