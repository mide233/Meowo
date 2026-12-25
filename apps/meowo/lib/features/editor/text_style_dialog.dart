import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import '../../ui/controls.dart';
import '../../ui/motion.dart';
import '../../ui/theme.dart';
import 'markdown_text.dart';

/// Immutable text styling values edited by [showTextStyleDialog].
@immutable
class TextStyleSpec {
  const TextStyleSpec({
    this.fontSize = 16,
    this.lineHeight = 1.5,
    this.color = const Color(0xFF2B2A27),
    this.align = TextAlignment.left,
    this.opacity = 1,
  });

  final double fontSize;
  final double lineHeight;
  final Color color;
  final TextAlignment align;
  final double opacity;

  TextStyleSpec copyWith({
    double? fontSize,
    double? lineHeight,
    Color? color,
    TextAlignment? align,
    double? opacity,
  }) {
    return TextStyleSpec(
      fontSize: fontSize ?? this.fontSize,
      lineHeight: lineHeight ?? this.lineHeight,
      color: color ?? this.color,
      align: align ?? this.align,
      opacity: opacity ?? this.opacity,
    );
  }

  @override
  bool operator ==(Object other) {
    return other is TextStyleSpec &&
        other.fontSize == fontSize &&
        other.lineHeight == lineHeight &&
        other.color.toARGB32() == color.toARGB32() &&
        other.align == align &&
        other.opacity == opacity;
  }

  @override
  int get hashCode =>
      Object.hash(fontSize, lineHeight, color.toARGB32(), align, opacity);
}

/// Localized accessible name for a color swatch.
String localizedColorName(
  AppLocalizations l10n,
  Color color, {
  String? fallbackLabel,
}) {
  return switch (color.toARGB32()) {
    0xFF2B2A27 || 0xFF222222 => l10n.colorBlack,
    0xFFB3261E => l10n.colorRed,
    0xFFB4692A => l10n.colorOrange,
    0xFF2E6B4F => l10n.colorGreen,
    0xFF275D8C => l10n.colorBlue,
    0xFF6B4C9A => l10n.colorPurple,
    0xFFD8A21B || 0xFFF4D35E => l10n.colorYellow,
    0xFF767676 => l10n.colorGray,
    0xFFFFB4A2 => l10n.colorCoral,
    0xFFA8DADC => l10n.colorCyan,
    0xFFB9E4C9 => l10n.colorMint,
    0xFFD4B8E8 => l10n.colorLavender,
    0xFFFFD6A5 => l10n.colorPeach,
    _ => '${fallbackLabel ?? l10n.penColor} ${colorToHex(color).toUpperCase()}',
  };
}

Future<TextStyleSpec?> showTextStyleDialog(
  BuildContext context, {
  required TextStyleSpec initial,
  String? title,
  String? previewMarkdown,
  double? previewWidth,
  double? previewHeight,
}) {
  return showMeowoDialog<TextStyleSpec>(
    context: context,
    builder: (dialogContext) => _TextStyleDialog(
      initial: initial,
      title: title,
      previewMarkdown: previewMarkdown,
      previewWidth: previewWidth,
      previewHeight: previewHeight,
    ),
  );
}

class _TextStyleDialog extends StatefulWidget {
  const _TextStyleDialog({
    required this.initial,
    this.title,
    this.previewMarkdown,
    this.previewWidth,
    this.previewHeight,
  });

  final TextStyleSpec initial;
  final String? title;
  final String? previewMarkdown;
  final double? previewWidth;
  final double? previewHeight;

  @override
  State<_TextStyleDialog> createState() => _TextStyleDialogState();
}

class _TextStyleDialogState extends State<_TextStyleDialog> {
  late double _fontSize = widget.initial.fontSize.clamp(8.0, 72.0).toDouble();
  late double _lineHeight = widget.initial.lineHeight.clamp(1.0, 3.0).toDouble();
  late double _opacity = widget.initial.opacity.clamp(0.0, 1.0).toDouble();
  late Color _color = widget.initial.color;
  late TextAlignment _align = widget.initial.align;

  bool _previewOverflows(double layoutWidth) {
    final markdown = widget.previewMarkdown;
    if (markdown == null || markdown.trim().isEmpty || layoutWidth <= 0) {
      return false;
    }
    final threshold = widget.previewHeight ?? 84.0;
    final metrics = measureMarkdownText(
      markdown: markdown,
      maxWidth: layoutWidth,
      fontSize: _fontSize,
      lineHeight: _lineHeight,
      color: _color,
      align: _align,
      opacity: _opacity,
    );
    return metrics.height > threshold + 0.5;
  }

  Widget _sliderLabel(BuildContext context, String label, String value) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: Theme.of(context).textTheme.labelLarge,
          ),
        ),
        const SizedBox(width: 8),
        Text(
          value,
          maxLines: 1,
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }

  Widget _alignmentButton({
    required BuildContext context,
    required String keyName,
    required String label,
    required IconData icon,
    required TextAlignment align,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final selected = _align == align;
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Tooltip(
        message: label,
        excludeFromSemantics: true,
        child: IconButton(
          key: ValueKey(keyName),
          isSelected: selected,
          style: IconButton.styleFrom(
            backgroundColor: selected ? scheme.secondaryContainer : null,
          ),
          onPressed: () => setState(() => _align = align),
          icon: Icon(icon, size: 20),
        ),
      ),
    );
  }

  Widget _colorSwatch(BuildContext context, Color color) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final selected = _color.toARGB32() == color.toARGB32();
    final name = localizedColorName(
      l10n,
      color,
      fallbackLabel: l10n.textColor,
    );
    final checkColor = ThemeData.estimateBrightnessForColor(color) == Brightness.dark
        ? Colors.white
        : Colors.black;
    return Semantics(
      button: true,
      selected: selected,
      label: name,
      child: Tooltip(
        message: name,
        excludeFromSemantics: true,
        child: InkWell(
          key: ValueKey('text-style-color-${colorToHex(color)}'),
          customBorder: const CircleBorder(),
          onTap: () => setState(() => _color = color),
          child: AnimatedContainer(
            duration: MeowoMotion.reduce(context)
                ? Duration.zero
                : MeowoMotion.exitFast,
            curve: Curves.easeOutCubic,
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(
                color: selected ? scheme.primary : scheme.outlineVariant,
                width: selected ? 3 : 1,
              ),
            ),
            child: selected
                ? Icon(Icons.check, size: 18, color: checkColor)
                : null,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final dialogWidth = math.min(360.0, math.max(0.0, screenWidth - 48));
    final palette = <Color>[...AppColors.penPalette];
    if (!palette.any((c) => c.toARGB32() == widget.initial.color.toARGB32())) {
      palette.add(widget.initial.color);
    }
    if (!palette.any((c) => c.toARGB32() == _color.toARGB32())) {
      palette.add(_color);
    }
    final previewText = widget.previewMarkdown;
    final hasPreview = previewText != null && previewText.trim().isNotEmpty;
    const previewPadding = 8.0;
    final previewInnerWidth = math.max(0.0, dialogWidth - previewPadding * 2);
    final overflows = hasPreview && _previewOverflows(previewInnerWidth);
    final previewBoxHeight = ((widget.previewHeight ?? 96) * 0.6)
        .clamp(56.0, 100.0)
        .toDouble();
    return AlertDialog(
      key: const ValueKey('text-style-dialog'),
      scrollable: true,
      title: Text(widget.title ?? l10n.textStyle),
      content: SizedBox(
        width: dialogWidth,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _sliderLabel(context, l10n.fontSize, '${_fontSize.round()} pt'),
            MeowoExpressiveSlider(
              key: const ValueKey('text-style-font-size'),
              value: _fontSize.clamp(8.0, 72.0).toDouble(),
              min: 8,
              max: 72,
              divisions: 64,
              trackHeight: 8.0,
              thumbHeight: 22.0,
              semanticLabel: l10n.fontSize,
              semanticFormatterCallback: (value) => '${value.round()} pt',
              onChanged: (value) => setState(() => _fontSize = value),
            ),
            const SizedBox(height: 6),
            _sliderLabel(
              context,
              l10n.lineHeight,
              _lineHeight.toStringAsFixed(1),
            ),
            MeowoExpressiveSlider(
              key: const ValueKey('text-style-line-height'),
              value: _lineHeight.clamp(1.0, 3.0).toDouble(),
              min: 1,
              max: 3,
              divisions: 20,
              trackHeight: 8.0,
              thumbHeight: 22.0,
              semanticLabel: l10n.lineHeight,
              semanticFormatterCallback: (value) => value.toStringAsFixed(1),
              onChanged: (value) => setState(() => _lineHeight = value),
            ),
            const SizedBox(height: 6),
            _sliderLabel(
              context,
              l10n.textOpacity,
              '${(_opacity * 100).round()}%',
            ),
            MeowoExpressiveSlider(
              key: const ValueKey('text-style-opacity'),
              value: _opacity.clamp(0.0, 1.0).toDouble(),
              min: 0,
              max: 1,
              divisions: 20,
              trackHeight: 8.0,
              thumbHeight: 22.0,
              semanticLabel: l10n.textOpacity,
              semanticFormatterCallback: (value) =>
                  '${(value * 100).round()}%',
              onChanged: (value) => setState(() => _opacity = value),
            ),
            const SizedBox(height: 4),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                l10n.textColor,
                style: theme.textTheme.labelLarge,
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final color in palette) _colorSwatch(context, color),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 4,
              runSpacing: 4,
              children: [
                _alignmentButton(
                  context: context,
                  keyName: 'text-style-align-left',
                  label: l10n.textAlignLeft,
                  icon: Icons.format_align_left,
                  align: TextAlignment.left,
                ),
                _alignmentButton(
                  context: context,
                  keyName: 'text-style-align-center',
                  label: l10n.textAlignCenter,
                  icon: Icons.format_align_center,
                  align: TextAlignment.center,
                ),
                _alignmentButton(
                  context: context,
                  keyName: 'text-style-align-right',
                  label: l10n.textAlignRight,
                  icon: Icons.format_align_right,
                  align: TextAlignment.right,
                ),
              ],
            ),
            if (hasPreview) ...[
              const SizedBox(height: 10),
              Text(l10n.markdownPreview, style: theme.textTheme.labelMedium),
              const SizedBox(height: 4),
              Container(
                width: double.infinity,
                height: previewBoxHeight,
                clipBehavior: Clip.antiAlias,
                padding: const EdgeInsets.all(previewPadding),
                decoration: BoxDecoration(
                  color: _color.computeLuminance() > 0.6
                      ? const Color(0xFF1A1B1E)
                      : AppColors.paper,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Semantics(
                  label: plainTextForSemantics(previewText),
                  child: CustomPaint(
                    key: const ValueKey('text-style-preview'),
                    painter: MarkdownTextPainter(
                      markdown: previewText,
                      fontSize: _fontSize,
                      lineHeight: _lineHeight,
                      color: _color,
                      align: _align,
                      opacity: _opacity,
                      showOverflowMarker: false,
                      fillBlockWidth: true,
                    ),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
              if (overflows)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.warning_amber_outlined, size: 16, color: scheme.error),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          l10n.pageTextOverflowHint,
                          key: const ValueKey('text-style-overflow-hint'),
                          style: TextStyle(color: scheme.error, fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(l10n.cancel),
        ),
        FilledButton(
          key: const ValueKey('text-style-apply'),
          onPressed: () => Navigator.of(context).pop(
            TextStyleSpec(
              fontSize: _fontSize,
              lineHeight: _lineHeight,
              color: _color,
              align: _align,
              opacity: _opacity,
            ),
          ),
          child: Text(l10n.apply),
        ),
      ],
    );
  }
}
