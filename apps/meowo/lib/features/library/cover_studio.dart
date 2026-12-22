import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../l10n/l10n.dart';
import '../../ui/motion.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';

const String coverSettingKeyPrefix = 'cover.';

String coverSettingKey(String documentId) => '$coverSettingKeyPrefix$documentId';

enum DocumentCoverStyle {
  pagePreview,
  classic,
  band,
  linen,
  minimal,
  leather,
}

/// Curated warm-stationery cover palette (0 KB assets, high aesthetic craft,
/// all deep enough for crisp >=4.5:1 WCAG AA white-ink contrast).
const List<int> kCoverStudioPalette = [
  0xFF8C3E2F, // Terracotta
  0xFF285247, // Forest Pine
  0xFF254472, // Prussian Navy
  0xFF8C5F24, // Warm Ochre
  0xFF604366, // Plum Slate
  0xFF333B44, // Charcoal Ink
  0xFF386472, // Aegean Teal
  0xFF965143, // Dusty Rose
];

List<String> _coverColorNames(AppLocalizations l10n) => [
  l10n.coverColorTerracotta,
  l10n.coverColorForestPine,
  l10n.coverColorPrussianNavy,
  l10n.coverColorWarmOchre,
  l10n.coverColorPlumSlate,
  l10n.coverColorCharcoalInk,
  l10n.coverColorAegeanTeal,
  l10n.coverColorDustyRose,
];

/// Immutable notebook cover customization persisted per-document in workspace
/// settings (`cover.<docId>`). Zero schema migration, 0 KB binary assets.
class DocumentCoverTheme {
  const DocumentCoverTheme({
    required this.style,
    required this.colorArgb,
  });

  static const DocumentCoverTheme defaultPreview = DocumentCoverTheme(
    style: DocumentCoverStyle.pagePreview,
    colorArgb: 0xFF8C3E2F,
  );

  final DocumentCoverStyle style;
  final int colorArgb;

  Color get color => Color(colorArgb);
  bool get isCustom => style != DocumentCoverStyle.pagePreview;

  Map<String, dynamic> toJson() => {'style': style.name, 'color': colorArgb};

  static DocumentCoverTheme? decode(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    try {
      final map = jsonDecode(raw);
      if (map is! Map) return null;
      final styleName = map['style'];
      final colorVal = map['color'];
      if (styleName is! String || colorVal is! int) return null;
      final style = DocumentCoverStyle.values.firstWhere(
        (s) => s.name == styleName,
        orElse: () => DocumentCoverStyle.pagePreview,
      );
      if (style == DocumentCoverStyle.pagePreview) return null;
      return DocumentCoverTheme(
        style: style,
        colorArgb: colorVal | 0xFF000000,
      );
    } catch (_) {
      return null;
    }
  }

  String encode() => jsonEncode(toJson());
}

/// Lightweight pure-vector notebook cover widget (5 stationery binding styles,
/// 0 KB bitmap assets, crisp at any DPR, overflow-proof at miniature sizes).
class VectorNotebookCover extends StatelessWidget {
  const VectorNotebookCover({
    super.key,
    required this.theme,
    required this.title,
    this.compact = false,
  });

  final DocumentCoverTheme theme;
  final String title;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final base = theme.color;
    final hsl = HSLColor.fromColor(base);
    final lighter = hsl
        .withLightness((hsl.lightness + 0.06).clamp(0.0, 1.0))
        .toColor();
    // WCAG AA threshold (~0.22) evaluated on the lighter top-left gradient half.
    final onCover = lighter.computeLuminance() > 0.22
        ? const Color(0xFF1F1C18)
        : const Color(0xFFFFFCF7);

    return ClipRRect(
      borderRadius: BorderRadius.circular(MeowoRadius.sm),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isTiny =
              compact ||
              constraints.maxWidth < 76 ||
              constraints.maxHeight < 92;
          final rightPad =
              theme.style == DocumentCoverStyle.leather ? 22.0 : 12.0;
          return Stack(
            fit: StackFit.expand,
            children: [
              CustomPaint(
                painter: _NotebookCoverPainter(
                  style: theme.style,
                  baseColor: base,
                ),
                child: const SizedBox.expand(),
              ),
              if (!isTiny)
                MediaQuery.withClampedTextScaling(
                  minScaleFactor: 0.9,
                  maxScaleFactor: 1.0,
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(16, 14, rightPad, 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (theme.style == DocumentCoverStyle.band)
                          const Spacer(flex: 2)
                        else
                          const SizedBox(height: 4),
                        Flexible(
                          flex: 4,
                          child: Container(
                            padding: theme.style == DocumentCoverStyle.band
                                ? const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 5,
                                  )
                                : EdgeInsets.zero,
                            decoration: theme.style == DocumentCoverStyle.band
                                ? BoxDecoration(
                                    color: const Color(0xF5FFFDF8),
                                    borderRadius: BorderRadius.circular(4),
                                  )
                                : null,
                            child: Text(
                              title.trim().isEmpty ? 'Meowo' : title.trim(),
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                height: 1.24,
                                fontWeight: FontWeight.w700,
                                color: theme.style == DocumentCoverStyle.band
                                    ? const Color(0xFF1F1C18)
                                    : onCover,
                              ),
                            ),
                          ),
                        ),
                        const Spacer(flex: 2),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

class _NotebookCoverPainter extends CustomPainter {
  const _NotebookCoverPainter({
    required this.style,
    required this.baseColor,
  });

  final DocumentCoverStyle style;
  final Color baseColor;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final hsl = HSLColor.fromColor(baseColor);
    final darker = hsl.withLightness((hsl.lightness - 0.10).clamp(0.0, 1.0)).toColor();
    final lighter = hsl.withLightness((hsl.lightness + 0.06).clamp(0.0, 1.0)).toColor();

    // Base cover gradient.
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [lighter, baseColor, darker],
        ).createShader(rect),
    );

    // Subtle book spine crease on the left edge.
    canvas.drawRect(
      Rect.fromLTWH(0, 0, 8, size.height),
      Paint()..color = Colors.black.withValues(alpha: 0.16),
    );
    canvas.drawLine(
      Offset(9.5, 0),
      Offset(9.5, size.height),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.18)
        ..strokeWidth = 1.0,
    );

    switch (style) {
      case DocumentCoverStyle.pagePreview:
      case DocumentCoverStyle.minimal:
        break;
      case DocumentCoverStyle.classic:
        // Gold-foil inset frame.
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTRB(14, 10, size.width - 8, size.height - 10),
            const Radius.circular(4),
          ),
          Paint()
            ..color = Colors.white.withValues(alpha: 0.28)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.0,
        );
      case DocumentCoverStyle.band:
        // Horizontal cream stationery belly-band.
        final bandTop = size.height * 0.28;
        final bandH = size.height * 0.36;
        canvas.drawRect(
          Rect.fromLTWH(0, bandTop, size.width, bandH),
          Paint()..color = const Color(0xECFFFDF7),
        );
      case DocumentCoverStyle.linen:
        // Subtle woven cross-hatch texture.
        final hatch = Paint()
          ..color = Colors.white.withValues(alpha: 0.08)
          ..strokeWidth = 0.8;
        for (double x = 12; x < size.width; x += 6) {
          canvas.drawLine(Offset(x, 0), Offset(x, size.height), hatch);
        }
        for (double y = 0; y < size.height; y += 6) {
          canvas.drawLine(Offset(10, y), Offset(size.width, y), hatch);
        }
      case DocumentCoverStyle.leather:
        // Elastic notebook strap on right + stitched border.
        final strapX = size.width - 16;
        canvas.drawRect(
          Rect.fromLTWH(strapX, 0, 6, size.height),
          Paint()..color = Colors.black.withValues(alpha: 0.26),
        );
        final stitch = Paint()
          ..color = Colors.white.withValues(alpha: 0.25)
          ..strokeWidth = 1.0;
        for (double y = 10; y < size.height - 10; y += 7) {
          canvas.drawLine(Offset(14, y), Offset(14, math.min(y + 3.5, size.height - 10)), stitch);
        }
    }
  }

  @override
  bool shouldRepaint(covariant _NotebookCoverPainter old) =>
      old.style != style || old.baseColor != baseColor;
}

/// Interactive Cover Studio bottom sheet to customize a notebook's stationery cover.
Future<DocumentCoverTheme?> showCoverStudioSheet(
  BuildContext context, {
  required String documentTitle,
  DocumentCoverTheme? initial,
}) {
  return showModalBottomSheet<DocumentCoverTheme>(
    context: context,
    showDragHandle: true,
    useSafeArea: true,
    isScrollControlled: true,
    builder: (_) => _CoverStudioSheet(
      documentTitle: documentTitle,
      initial: initial ?? DocumentCoverTheme.defaultPreview,
    ),
  );
}

class _CoverStudioSheet extends StatefulWidget {
  const _CoverStudioSheet({
    required this.documentTitle,
    required this.initial,
  });

  final String documentTitle;
  final DocumentCoverTheme initial;

  @override
  State<_CoverStudioSheet> createState() => _CoverStudioSheetState();
}

class _CoverStudioSheetState extends State<_CoverStudioSheet> {
  late DocumentCoverStyle _style = widget.initial.style;
  late int _colorArgb = widget.initial.colorArgb;

  String _styleLabel(AppLocalizations l10n, DocumentCoverStyle style) =>
      switch (style) {
        DocumentCoverStyle.pagePreview => l10n.coverStylePagePreview,
        DocumentCoverStyle.classic => l10n.coverStyleClassic,
        DocumentCoverStyle.band => l10n.coverStyleBand,
        DocumentCoverStyle.linen => l10n.coverStyleLinen,
        DocumentCoverStyle.minimal => l10n.coverStyleMinimal,
        DocumentCoverStyle.leather => l10n.coverStyleLeather,
      };

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final current = DocumentCoverTheme(style: _style, colorArgb: _colorArgb);

    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Icon(Icons.palette_outlined, size: 20, color: scheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    l10n.coverStudioTitle,
                    style: Theme.of(context).textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                FilledButton(
                  key: const ValueKey('cover-studio-save'),
                  onPressed: () => Navigator.of(context).pop(current),
                  child: Text(l10n.save),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Center(
              child: SizedBox(
                width: 112,
                height: 148,
                child: MeowoFadeThrough(
                  duration: MeowoMotion.enterFast,
                  child: KeyedSubtree(
                    key: ValueKey(_style),
                    child: _style == DocumentCoverStyle.pagePreview
                        ? Container(
                            decoration: BoxDecoration(
                              color: MeowoSurface.cardColor(scheme),
                              borderRadius: BorderRadius.circular(MeowoRadius.sm),
                              border: Border.all(
                                color: MeowoSurface.dividerColor(scheme),
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.description_outlined,
                                  size: 28,
                                  color: scheme.onSurfaceVariant,
                                ),
                                const SizedBox(height: 6),
                                Text(
                                  l10n.coverStylePagePreview,
                                  style: Theme.of(context).textTheme.labelSmall,
                                ),
                              ],
                            ),
                          )
                        : VectorNotebookCover(
                            theme: current,
                            title: widget.documentTitle,
                          ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final style in DocumentCoverStyle.values)
                  ChoiceChip(
                    key: ValueKey('cover-style-${style.name}'),
                    label: Text(_styleLabel(l10n, style)),
                    selected: _style == style,
                    onSelected: (_) => setState(() => _style = style),
                  ),
              ],
            ),
            MeowoReveal(
              visible: _style != DocumentCoverStyle.pagePreview,
              slideOffset: const Offset(0, -0.08),
              alignment: Alignment.topCenter,
              child: Padding(
                padding: const EdgeInsets.only(top: 14),
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    Widget swatch(int i) => Semantics(
                      button: true,
                      selected: _colorArgb == kCoverStudioPalette[i],
                      label: _coverColorNames(l10n)[i],
                      child: Tooltip(
                        message: _coverColorNames(l10n)[i],
                        excludeFromSemantics: true,
                        child: Material(
                          type: MaterialType.transparency,
                          child: InkWell(
                            key: ValueKey(
                              'cover-color-${kCoverStudioPalette[i].toRadixString(16)}',
                            ),
                            customBorder: const CircleBorder(),
                            onTap: () => setState(
                              () => _colorArgb = kCoverStudioPalette[i],
                            ),
                            child: SizedBox(
                              width: 44,
                              height: 44,
                              child: Center(
                                child: AnimatedContainer(
                                  duration: MeowoMotion.reduce(context)
                                      ? Duration.zero
                                      : MeowoMotion.exitFast,
                                  curve: Curves.easeOutCubic,
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    color: Color(kCoverStudioPalette[i]),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color:
                                          _colorArgb == kCoverStudioPalette[i]
                                          ? scheme.primary
                                          : (scheme.brightness ==
                                                    Brightness.light
                                                ? Colors.black.withValues(
                                                    alpha: 0.18,
                                                  )
                                                : Colors.white.withValues(
                                                    alpha: 0.24,
                                                  )),
                                      width:
                                          _colorArgb == kCoverStudioPalette[i]
                                          ? 3.0
                                          : 1.0,
                                    ),
                                  ),
                                  child: _colorArgb == kCoverStudioPalette[i]
                                      ? const Icon(
                                          Icons.check,
                                          size: 17,
                                          color: Colors.white,
                                        )
                                      : null,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                    if (constraints.maxWidth >= 384) {
                      return Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          for (var i = 0; i < kCoverStudioPalette.length; i++)
                            swatch(i),
                        ],
                      );
                    }
                    return Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [for (var i = 0; i < 4; i++) swatch(i)],
                        ),
                        const SizedBox(height: 6),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                          children: [
                            for (var i = 4; i < kCoverStudioPalette.length; i++)
                              swatch(i),
                          ],
                        ),
                      ],
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
