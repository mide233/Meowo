part of 'markdown_text.dart';

final class MarkdownTextMetrics {
  const MarkdownTextMetrics({
    required this.height,
    required this.overflow,
    required this.usedPlainFastPath,
    required this.usedFallback,
    required this.blockCount,
  });

  final double height;
  final bool overflow;
  final bool usedPlainFastPath;
  final bool usedFallback;
  final int blockCount;
}

class _MarkdownLayout {
  _MarkdownLayout.legacy(
    this.legacyPainter, {
    required this.height,
    required this.overflow,
    required this.usedPlainFastPath,
    required this.usedFallback,
    required this.blockCount,
  }) : blocks = const [];

  _MarkdownLayout.rich({
    required this.blocks,
    required this.height,
    required this.overflow,
    required this.usedPlainFastPath,
    required this.usedFallback,
    required this.blockCount,
  }) : legacyPainter = null;

  final TextPainter? legacyPainter;
  final List<_PlacedMarkdownBlock> blocks;
  final double height;
  final bool overflow;
  final bool usedPlainFastPath;
  final bool usedFallback;
  final int blockCount;

  void dispose() {
    legacyPainter?.dispose();
    for (final block in blocks) {
      block.dispose();
    }
  }
}

class _PlacedMarkdownBlock {
  _PlacedMarkdownBlock({
    required this.top,
    required this.height,
    required this.paint,
    required this.dispose,
    this.taskCheckboxRect,
    this.taskIndex,
    this.wikiLinks = const [],
  });

  final double top;
  final double height;
  final void Function(Canvas canvas) paint;
  final void Function() dispose;
  final Rect? taskCheckboxRect;
  final int? taskIndex;
  final List<({Rect rect, String target})> wikiLinks;
}

TextPainter _layoutLegacyText({
  required String text,
  required double fontSize,
  required double lineHeight,
  required Color color,
  required TextAlignment align,
  required double maxWidth,
  required double opacity,
  bool fillBlockWidth = false,
}) {
  final painter = TextPainter(
    text: TextSpan(
      text: text.isEmpty ? ' ' : text,
      style: TextStyle(
        color: color.withValues(alpha: (color.a * opacity).clamp(0.0, 1.0)),
        fontSize: fontSize,
        height: lineHeight,
      ),
    ),
    textAlign: _textAlignFor(align),
    textDirection: TextDirection.ltr,
    maxLines: null,
  );
  if (fillBlockWidth) {
    painter.layout(minWidth: maxWidth, maxWidth: maxWidth);
  } else {
    painter.layout(maxWidth: maxWidth);
  }
  return painter;
}

bool _isPlainFastPath(MarkdownDocument document, String markdown) {
  if (document.blocks.length != 1) return false;
  final block = document.blocks.single;
  if (block is! MarkdownParagraphBlock) return false;
  if (block.quoteDepth != 0 || block.indentLevel != 0) return false;
  if (!block.inlines.every((inline) => inline.isPlain)) return false;
  return block.plainText == plainTextFromMarkdown(markdown);
}

_MarkdownLayout _layoutMarkdown({
  required String markdown,
  required double maxWidth,
  required double fontSize,
  required double lineHeight,
  required Color color,
  required TextAlignment align,
  required double opacity,
  double? maxHeight,
  bool fillBlockWidth = false,
}) {
  final document = parseMarkdownDocument(markdown);
  if (document.isFallback) {
    final painter = _layoutLegacyText(
      text: plainTextFromMarkdown(markdown),
      fontSize: fontSize,
      lineHeight: lineHeight,
      color: color,
      align: align,
      maxWidth: maxWidth,
      opacity: opacity,
      fillBlockWidth: fillBlockWidth,
    );
    return _MarkdownLayout.legacy(
      painter,
      height: painter.height,
      overflow: maxHeight != null && painter.height > maxHeight + 0.5,
      usedPlainFastPath: false,
      usedFallback: true,
      blockCount: 0,
    );
  }
  if (_isPlainFastPath(document, markdown)) {
    final painter = _layoutLegacyText(
      text: plainTextFromMarkdown(markdown),
      fontSize: fontSize,
      lineHeight: lineHeight,
      color: color,
      align: align,
      maxWidth: maxWidth,
      opacity: opacity,
      fillBlockWidth: fillBlockWidth,
    );
    return _MarkdownLayout.legacy(
      painter,
      height: painter.height,
      overflow: maxHeight != null && painter.height > maxHeight + 0.5,
      usedPlainFastPath: true,
      usedFallback: false,
      blockCount: 1,
    );
  }
  final effectiveColor = color.withValues(
    alpha: (color.a * opacity).clamp(0.0, 1.0),
  );
  return _layoutRichDocument(
    document: document,
    maxWidth: maxWidth,
    fontSize: fontSize,
    lineHeight: lineHeight,
    effectiveColor: effectiveColor,
    align: align,
    maxHeight: maxHeight,
  );
}

_MarkdownLayout _layoutRichDocument({
  required MarkdownDocument document,
  required double maxWidth,
  required double fontSize,
  required double lineHeight,
  required Color effectiveColor,
  required TextAlignment align,
  double? maxHeight,
}) {
  final lineUnit = fontSize * lineHeight;
  final quoteGutter = fontSize * 0.85;
  final listBaseGutter = fontSize * 1.75;
  final markerGap = fontSize * 0.4;
  final quoteBarWidth = (fontSize * 0.14).clamp(2.0, 4.0).toDouble();
  final markerWidthsByDepth = <int, double>{};
  final markerWidthCache = <String, double>{};
  var maxListIndentLevel = 0;
  for (final block in document.blocks) {
    if (block.indentLevel > maxListIndentLevel) {
      maxListIndentLevel = block.indentLevel;
    }
    if (block is! MarkdownListItemBlock) continue;
    final markerWidth = markerWidthCache.putIfAbsent(block.marker, () {
      final painter = TextPainter(
        text: TextSpan(
          text: block.marker,
          style: TextStyle(fontSize: fontSize, height: lineHeight),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    });
    final existing = markerWidthsByDepth[block.indentLevel];
    if (existing == null || markerWidth > existing) {
      markerWidthsByDepth[block.indentLevel] = markerWidth;
    }
  }
  final gutterByDepth = <double>[
    for (var depth = 0; depth <= maxListIndentLevel; depth++)
      math.max(
        listBaseGutter,
        (markerWidthsByDepth[depth] ?? 0) + markerGap,
      ),
  ];
  final listIndentPrefix = <double>[0];
  for (final gutter in gutterByDepth) {
    listIndentPrefix.add(listIndentPrefix.last + gutter);
  }
  final placed = <_PlacedMarkdownBlock>[];
  var y = 0.0;
  var overflow = false;
  var taskCounter = 0;
  MarkdownBlock? previous;

  for (final block in document.blocks) {
    final spacing = _spacingBefore(block, previous, lineUnit);
    if (maxHeight != null && y + spacing > maxHeight + 0.5) {
      overflow = true;
      break;
    }
    final blockTop = y + spacing;
    final currentTaskIndex =
        block is MarkdownListItemBlock && block.kind == MarkdownListKind.task
        ? taskCounter++
        : null;
    final placedBlock = _layoutRichBlock(
      block: block,
      top: blockTop,
      maxWidth: maxWidth,
      baseFontSize: fontSize,
      lineHeight: lineHeight,
      effectiveColor: effectiveColor,
      align: align,
      quoteGutter: quoteGutter,
      listBaseGutter: listBaseGutter,
      listIndentPrefix: listIndentPrefix,
      quoteBarWidth: quoteBarWidth,
      taskIndex: currentTaskIndex,
    );
    if (placedBlock == null) {
      previous = block;
      continue;
    }
    placed.add(placedBlock);
    y = blockTop + placedBlock.height;
    previous = block;
    if (maxHeight != null && y > maxHeight + 0.5) {
      overflow = true;
      break;
    }
  }
  if (!overflow && maxHeight != null && y > maxHeight + 0.5) {
    overflow = true;
  }
  return _MarkdownLayout.rich(
    blocks: placed,
    height: y,
    overflow: overflow,
    usedPlainFastPath: false,
    usedFallback: false,
    blockCount: document.blocks.length,
  );
}

double _spacingBefore(
  MarkdownBlock current,
  MarkdownBlock? previous,
  double lineUnit,
) {
  if (previous == null) return 0;
  if (current is MarkdownHorizontalRuleBlock) return lineUnit * 0.55;
  if (current is MarkdownHeadingBlock) return lineUnit * 0.55;
  if (current is MarkdownCodeBlock) return lineUnit * 0.45;
  if (current is MarkdownMathBlock) return lineUnit * 0.5;
  if (current is MarkdownTableRowBlock && previous is MarkdownTableRowBlock) {
    return 0;
  }
  if (current is MarkdownListItemBlock &&
      previous is MarkdownListItemBlock) {
    return lineUnit * 0.18;
  }
  if (current is MarkdownListItemBlock) return lineUnit * 0.35;
  return lineUnit * 0.35;
}

Color _wikiLinkAccentFor(Color textColor) {
  final base = textColor.computeLuminance() > 0.5
      ? const Color(0xFFE9B380)
      : const Color(0xFF9A5218);
  return base.withValues(alpha: textColor.a);
}

TextStyle _inlineTextStyle(
  MarkdownInline inline, {
  required double fontSize,
  required double lineHeight,
  required Color color,
  required bool forceBold,
}) {
  final linkAccent = _wikiLinkAccentFor(color);
  return TextStyle(
    color: inline.isWikiLink ? linkAccent : color,
    fontSize: inline.math ? fontSize * 1.04 : fontSize,
    height: lineHeight,
    fontWeight: (inline.bold || forceBold)
        ? FontWeight.w700
        : (inline.isWikiLink ? FontWeight.w600 : null),
    fontStyle: (inline.italic || inline.math) ? FontStyle.italic : null,
    fontFamily: inline.code ? 'monospace' : (inline.math ? 'serif' : null),
    backgroundColor: inline.isWikiLink
        ? null
        : (inline.code
              ? color.withValues(alpha: (color.a * 0.12).clamp(0.0, 1.0))
              : (inline.math
                    ? color.withValues(alpha: (color.a * 0.06).clamp(0.0, 1.0))
                    : null)),
  );
}

class _InlineDecoration {
  const _InlineDecoration({
    required this.left,
    required this.right,
    required this.y,
    required this.thickness,
    required this.color,
  });

  final double left;
  final double right;
  final double y;
  final double thickness;
  final Color color;
}

class _InlineTextLayout {
  _InlineTextLayout({
    required this.painter,
    required this.decorations,
    this.wikiLinks = const [],
    this.wikiLinkPillColor,
  });

  final TextPainter painter;
  final List<_InlineDecoration> decorations;
  final List<({Rect rect, String target})> wikiLinks;
  final Color? wikiLinkPillColor;

  List<({Rect rect, String target})> shiftedWikiLinks(double dx, double dy) {
    if (wikiLinks.isEmpty) return const [];
    return [
      for (final w in wikiLinks)
        (rect: w.rect.shift(Offset(dx, dy)), target: w.target),
    ];
  }

  double get height => painter.height;

  void paint(Canvas canvas, Offset offset) {
    if (wikiLinks.isNotEmpty && wikiLinkPillColor != null) {
      final pillPaint = Paint()..color = wikiLinkPillColor!;
      final borderPaint = Paint()
        ..color = wikiLinkPillColor!.withValues(
          alpha: (wikiLinkPillColor!.a * 2.2).clamp(0.0, 1.0),
        )
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.75;
      for (final w in wikiLinks) {
        final pill = RRect.fromRectAndRadius(
          Rect.fromLTRB(
            w.rect.left + offset.dx - 2.5,
            w.rect.top + offset.dy - 0.5,
            w.rect.right + offset.dx + 2.5,
            w.rect.bottom + offset.dy + 0.5,
          ),
          const Radius.circular(4.5),
        );
        canvas.drawRRect(pill, pillPaint);
        canvas.drawRRect(pill, borderPaint);
      }
    }
    painter.paint(canvas, offset);
    if (decorations.isEmpty) return;
    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.butt;
    for (final decoration in decorations) {
      paint
        ..color = decoration.color
        ..strokeWidth = decoration.thickness;
      canvas.drawLine(
        offset + Offset(decoration.left, decoration.y),
        offset + Offset(decoration.right, decoration.y),
        paint,
      );
    }
  }

  void dispose() => painter.dispose();
}

_InlineTextLayout _layoutInlinePainter({
  required List<MarkdownInline> inlines,
  required double maxWidth,
  required double fontSize,
  required double lineHeight,
  required Color color,
  required TextAlignment align,
  bool forceBold = false,
}) {
  final TextSpan span;
  if (inlines.isEmpty) {
    span = TextSpan(
      text: ' ',
      style: TextStyle(color: color, fontSize: fontSize, height: lineHeight),
    );
  } else {
    span = TextSpan(
      children: [
        for (final inline in inlines)
          TextSpan(
            text: inline.text,
            style: _inlineTextStyle(
              inline,
              fontSize: fontSize,
              lineHeight: lineHeight,
              color: color,
              forceBold: forceBold,
            ),
          ),
      ],
    );
  }
  final painter = TextPainter(
    text: span,
    textAlign: _textAlignFor(align),
    textDirection: TextDirection.ltr,
    maxLines: null,
  );
  painter.layout(minWidth: maxWidth, maxWidth: maxWidth);
  final decorations = <_InlineDecoration>[];
  final wikiLinks = <({Rect rect, String target})>[];
  if (inlines.isNotEmpty) {
    final thickness = math.max(1.0, fontSize * 0.07);
    final linkColor = _wikiLinkAccentFor(color);
    var start = 0;
    for (final inline in inlines) {
      final end = start + inline.text.length;
      if (end > start &&
          (inline.underline || inline.strikethrough || inline.isWikiLink)) {
        final boxes = painter.getBoxesForSelection(
          TextSelection(baseOffset: start, extentOffset: end),
        );
        final inlineLinkBoxes = <Rect>[];
        for (final box in boxes) {
          if (box.right <= box.left || box.bottom <= box.top) continue;
          if (inline.isWikiLink) {
            final rect = Rect.fromLTRB(box.left, box.top, box.right, box.bottom);
            // Merge adjacent font-fallback TextBoxes on the same visual line
            // (e.g. '→' + CJK/Latin label) into one seamless rounded pill.
            if (inlineLinkBoxes.isNotEmpty) {
              final prev = inlineLinkBoxes.last;
              final overlap =
                  math.min(prev.bottom, rect.bottom) - math.max(prev.top, rect.top);
              final minH = math.min(prev.height, rect.height);
              if (minH > 0 && overlap >= minH * 0.45) {
                inlineLinkBoxes[inlineLinkBoxes.length - 1] =
                    prev.expandToInclude(rect);
              } else {
                inlineLinkBoxes.add(rect);
              }
            } else {
              inlineLinkBoxes.add(rect);
            }
          }
          if (inline.underline) {
            decorations.add(
              _InlineDecoration(
                left: box.left,
                right: box.right,
                y: box.bottom + thickness * 0.75,
                thickness: thickness,
                color: inline.isWikiLink ? linkColor : color,
              ),
            );
          }
          if (inline.strikethrough) {
            decorations.add(
              _InlineDecoration(
                left: box.left,
                right: box.right,
                y: box.top + (box.bottom - box.top) * 0.55,
                thickness: thickness,
                color: color,
              ),
            );
          }
        }
        for (final mergedRect in inlineLinkBoxes) {
          wikiLinks.add((rect: mergedRect, target: inline.wikiLinkTarget!));
        }
      }
      start = end;
    }
  }
  return _InlineTextLayout(
    painter: painter,
    decorations: decorations,
    wikiLinks: wikiLinks,
    wikiLinkPillColor: wikiLinks.isEmpty
        ? null
        : _wikiLinkAccentFor(color).withValues(
            alpha: (color.a * 0.13).clamp(0.0, 1.0),
          ),
  );
}

_PlacedMarkdownBlock? _layoutRichBlock({
  required MarkdownBlock block,
  required double top,
  required double maxWidth,
  required double baseFontSize,
  required double lineHeight,
  required Color effectiveColor,
  required TextAlignment align,
  required double quoteGutter,
  required double listBaseGutter,
  required List<double> listIndentPrefix,
  required double quoteBarWidth,
  int? taskIndex,
}) {
  final quoteIndent = block.quoteDepth * quoteGutter;

  double listIndentFor(int level) {
    if (level <= 0) return 0;
    if (level < listIndentPrefix.length) return listIndentPrefix[level];
    return listIndentPrefix.last +
        (level - (listIndentPrefix.length - 1)) * listBaseGutter;
  }

  void paintQuoteBars(Canvas canvas, double height) {
    if (block.quoteDepth <= 0) return;
    final barColor = effectiveColor.withValues(
      alpha: (effectiveColor.a * 0.35).clamp(0.0, 1.0),
    );
    final paint = Paint()..color = barColor;
    for (var level = 1; level <= block.quoteDepth; level++) {
      final x = (level - 1) * quoteGutter + quoteGutter * 0.35;
      canvas.drawRect(Rect.fromLTWH(x, 0, quoteBarWidth, height), paint);
    }
  }

  if (block is MarkdownListItemBlock) {
    final markerLeft =
        quoteIndent + listIndentFor(block.indentLevel);
    final contentLeft =
        quoteIndent + listIndentFor(block.indentLevel + 1);
    final contentWidth = maxWidth - contentLeft;
    if (contentWidth <= 0) return null;
    if (block.kind == MarkdownListKind.task) {
      final isChecked = block.checked ?? false;
      final itemColor = isChecked
          ? effectiveColor.withValues(alpha: (effectiveColor.a * 0.58).clamp(0.0, 1.0))
          : effectiveColor;
      final inlines = isChecked
          ? [
              for (final span in block.inlines)
                MarkdownInline(
                  span.text,
                  bold: span.bold,
                  italic: span.italic,
                  strikethrough: true,
                  code: span.code,
                  underline: span.underline,
                  math: span.math,
                  wikiLinkTarget: span.wikiLinkTarget,
                ),
            ]
          : block.inlines;
      final contentPainter = _layoutInlinePainter(
        inlines: inlines,
        maxWidth: contentWidth,
        fontSize: baseFontSize,
        lineHeight: lineHeight,
        color: itemColor,
        align: align,
      );
      final boxSize = (baseFontSize * 0.88).clamp(11.0, 22.0).toDouble();
      final boxTop = math.max(0.0, (baseFontSize * lineHeight - boxSize) * 0.46);
      final boxRect = Rect.fromLTWH(markerLeft, boxTop, boxSize, boxSize);
      final height = math.max(contentPainter.height, boxTop + boxSize + 2.0);
      return _PlacedMarkdownBlock(
        top: top,
        height: height,
        taskCheckboxRect: boxRect,
        taskIndex: taskIndex,
        wikiLinks: contentPainter.shiftedWikiLinks(contentLeft, 0),
        paint: (canvas) {
          paintQuoteBars(canvas, height);
          final rrect = RRect.fromRectAndRadius(
            boxRect,
            Radius.circular(boxSize * 0.24),
          );
          if (isChecked) {
            canvas.drawRRect(
              rrect,
              Paint()..color = kMarkdownOverflowAccent,
            );
            final check = Path()
              ..moveTo(boxRect.left + boxSize * 0.24, boxRect.top + boxSize * 0.53)
              ..lineTo(boxRect.left + boxSize * 0.44, boxRect.top + boxSize * 0.72)
              ..lineTo(boxRect.left + boxSize * 0.77, boxRect.top + boxSize * 0.30);
            canvas.drawPath(
              check,
              Paint()
                ..color = const Color(0xFFFFFFFF)
                ..style = PaintingStyle.stroke
                ..strokeWidth = math.max(1.5, boxSize * 0.14)
                ..strokeCap = StrokeCap.round
                ..strokeJoin = StrokeJoin.round,
            );
          } else {
            canvas.drawRRect(
              rrect,
              Paint()
                ..color = effectiveColor.withValues(
                  alpha: (effectiveColor.a * 0.55).clamp(0.0, 1.0),
                )
                ..style = PaintingStyle.stroke
                ..strokeWidth = math.max(1.2, boxSize * 0.10),
            );
          }
          contentPainter.paint(canvas, Offset(contentLeft, 0));
        },
        dispose: contentPainter.dispose,
      );
    }
    final markerPainter = TextPainter(
      text: TextSpan(
        text: block.marker,
        style: TextStyle(
          color: effectiveColor,
          fontSize: baseFontSize,
          height: lineHeight,
        ),
      ),
      textDirection: TextDirection.ltr,
      maxLines: 1,
    )..layout();
    final contentPainter = _layoutInlinePainter(
      inlines: block.inlines,
      maxWidth: contentWidth,
      fontSize: baseFontSize,
      lineHeight: lineHeight,
      color: effectiveColor,
      align: align,
    );
    final height = math.max(contentPainter.height, markerPainter.height);
    return _PlacedMarkdownBlock(
      top: top,
      height: height,
      wikiLinks: contentPainter.shiftedWikiLinks(contentLeft, 0),
      paint: (canvas) {
        paintQuoteBars(canvas, height);
        markerPainter.paint(canvas, Offset(markerLeft, 0));
        contentPainter.paint(canvas, Offset(contentLeft, 0));
      },
      dispose: () {
        markerPainter.dispose();
        contentPainter.dispose();
      },
    );
  }

  if (block is MarkdownMathBlock) {
    final contentLeft = quoteIndent + listIndentFor(block.indentLevel);
    final contentWidth = maxWidth - contentLeft;
    if (contentWidth <= 0) return null;
    final padX = baseFontSize * 0.65;
    final padY = baseFontSize * 0.45;
    final innerWidth = math.max(16.0, contentWidth - padX * 2);
    final mathBox = layoutMathBox(
      block.latex,
      fontSize: baseFontSize * 1.12,
      color: effectiveColor,
      maxWidth: innerWidth,
    );
    final height = mathBox.height + padY * 2;
    final radius = math.min(8.0, baseFontSize * 0.4);
    final bg = RRect.fromRectAndRadius(
      Rect.fromLTWH(contentLeft, 0, contentWidth, height),
      Radius.circular(radius),
    );
    final bgPaint = Paint()
      ..color = effectiveColor.withValues(
        alpha: (effectiveColor.a * 0.06).clamp(0.0, 1.0),
      );
    return _PlacedMarkdownBlock(
      top: top,
      height: height,
      paint: (canvas) {
        paintQuoteBars(canvas, height);
        canvas.drawRRect(bg, bgPaint);
        final drawX = contentLeft +
            padX +
            math.max(0.0, (innerWidth - mathBox.width) * 0.5);
        mathBox.paint(canvas, Offset(drawX, padY));
      },
      dispose: mathBox.dispose,
    );
  }

  if (block is MarkdownHorizontalRuleBlock) {
    final contentLeft = quoteIndent + listIndentFor(block.indentLevel);
    final contentWidth = maxWidth - contentLeft;
    if (contentWidth <= 0) return null;
    final height = baseFontSize * lineHeight * 0.5;
    final strokeWidth = (baseFontSize * 0.08).clamp(0.75, 1.5).toDouble();
    final linePaint = Paint()
      ..color = effectiveColor.withValues(
        alpha: (effectiveColor.a * 0.45).clamp(0.0, 1.0),
      )
      ..strokeWidth = strokeWidth
      ..style = PaintingStyle.stroke;
    return _PlacedMarkdownBlock(
      top: top,
      height: height,
      paint: (canvas) {
        paintQuoteBars(canvas, height);
        final lineY = height / 2;
        canvas.drawLine(
          Offset(contentLeft, lineY),
          Offset(maxWidth, lineY),
          linePaint,
        );
      },
      dispose: () {},
    );
  }

  if (block is MarkdownCodeBlock) {
    final contentLeft = quoteIndent + listIndentFor(block.indentLevel);
    final contentWidth = maxWidth - contentLeft;
    if (contentWidth <= 0) return null;
    final horizontalPadding = baseFontSize * 0.5;
    final verticalPadding = baseFontSize * 0.35;
    final innerWidth = math.max(1.0, contentWidth - horizontalPadding * 2);
    final painter = TextPainter(
      text: TextSpan(
        text: block.code.isEmpty ? ' ' : block.code,
        style: TextStyle(
          color: effectiveColor,
          fontSize: baseFontSize,
          height: lineHeight,
          fontFamily: 'monospace',
        ),
      ),
      textAlign: _textAlignFor(align),
      textDirection: TextDirection.ltr,
      maxLines: null,
    )..layout(minWidth: innerWidth, maxWidth: innerWidth);
    final height = painter.height + verticalPadding * 2;
    final radius = math.min(6.0, baseFontSize * 0.35);
    final backgroundPaint = Paint()
      ..color = effectiveColor.withValues(
        alpha: (effectiveColor.a * 0.10).clamp(0.0, 1.0),
      );
    final background = RRect.fromRectAndRadius(
      Rect.fromLTWH(contentLeft, 0, contentWidth, height),
      Radius.circular(radius),
    );
    return _PlacedMarkdownBlock(
      top: top,
      height: height,
      paint: (canvas) {
        canvas.drawRRect(background, backgroundPaint);
        paintQuoteBars(canvas, height);
        painter.paint(
          canvas,
          Offset(contentLeft + horizontalPadding, verticalPadding),
        );
      },
      dispose: painter.dispose,
    );
  }

  if (block is MarkdownTableRowBlock) {
    final contentLeft = quoteIndent + listIndentFor(block.indentLevel);
    final contentWidth = maxWidth - contentLeft;
    if (contentWidth <= 0 || block.cells.isEmpty) return null;
    final colCount = block.cells.length;
    final cellWidth = contentWidth / colCount;
    const padX = 6.0;
    const padY = 4.0;
    final innerWidth = math.max(8.0, cellWidth - padX * 2);
    final cellLayouts = <_InlineTextLayout>[];
    var maxCellHeight = baseFontSize * lineHeight;
    for (final cell in block.cells) {
      final layout = _layoutInlinePainter(
        inlines: cell,
        maxWidth: innerWidth,
        fontSize: baseFontSize * 0.94,
        lineHeight: lineHeight,
        color: effectiveColor,
        align: align,
        forceBold: block.header,
      );
      if (layout.height > maxCellHeight) maxCellHeight = layout.height;
      cellLayouts.add(layout);
    }
    final rowHeight = maxCellHeight + padY * 2;
    final borderColor = effectiveColor.withValues(
      alpha: (effectiveColor.a * 0.24).clamp(0.0, 1.0),
    );
    final headerFill = effectiveColor.withValues(
      alpha: (effectiveColor.a * 0.075).clamp(0.0, 1.0),
    );
    final rowWikiLinks = <({Rect rect, String target})>[
      for (var i = 0; i < cellLayouts.length; i++)
        ...cellLayouts[i].shiftedWikiLinks(contentLeft + i * cellWidth + padX, padY),
    ];
    return _PlacedMarkdownBlock(
      top: top,
      height: rowHeight,
      wikiLinks: rowWikiLinks,
      paint: (canvas) {
        paintQuoteBars(canvas, rowHeight);
        final rowRect = Rect.fromLTWH(contentLeft, 0, contentWidth, rowHeight);
        if (block.header) {
          canvas.drawRect(rowRect, Paint()..color = headerFill);
        }
        final borderPaint = Paint()
          ..color = borderColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = 0.8;
        canvas.drawRect(rowRect, borderPaint);
        for (var i = 0; i < cellLayouts.length; i++) {
          final colLeft = contentLeft + i * cellWidth;
          if (i > 0) {
            canvas.drawLine(
              Offset(colLeft, 0),
              Offset(colLeft, rowHeight),
              borderPaint,
            );
          }
          cellLayouts[i].paint(canvas, Offset(colLeft + padX, padY));
        }
      },
      dispose: () {
        for (final layout in cellLayouts) {
          layout.dispose();
        }
      },
    );
  }

  _PlacedMarkdownBlock? layoutInlineBlock({
    required List<MarkdownInline> inlines,
    required double fontSize,
    bool forceBold = false,
  }) {
    final contentLeft = quoteIndent + listIndentFor(block.indentLevel);
    final contentWidth = maxWidth - contentLeft;
    if (contentWidth <= 0) return null;
    if (inlines.isEmpty) return null;
    final painter = _layoutInlinePainter(
      inlines: inlines,
      maxWidth: contentWidth,
      fontSize: fontSize,
      lineHeight: lineHeight,
      color: effectiveColor,
      align: align,
      forceBold: forceBold,
    );
    final height = painter.height;
    return _PlacedMarkdownBlock(
      top: top,
      height: height,
      wikiLinks: painter.shiftedWikiLinks(contentLeft, 0),
      paint: (canvas) {
        paintQuoteBars(canvas, height);
        painter.paint(canvas, Offset(contentLeft, 0));
      },
      dispose: painter.dispose,
    );
  }

  if (block is MarkdownHeadingBlock) {
    return layoutInlineBlock(
      inlines: block.inlines,
      fontSize: baseFontSize * block.scale,
      forceBold: true,
    );
  }

  if (block is MarkdownParagraphBlock) {
    return layoutInlineBlock(
      inlines: block.inlines,
      fontSize: baseFontSize,
    );
  }

  return null;
}

/// Measures [markdown] using the shared rich layout.
MarkdownTextMetrics measureMarkdownText({
  required String markdown,
  required double maxWidth,
  required double fontSize,
  required double lineHeight,
  required Color color,
  required TextAlignment align,
  double opacity = 1,
  double? maxHeight,
}) {
  if (maxWidth <= 0) {
    return const MarkdownTextMetrics(
      height: 0,
      overflow: false,
      usedPlainFastPath: false,
      usedFallback: false,
      blockCount: 0,
    );
  }
  final layout = _layoutMarkdown(
    markdown: markdown,
    maxWidth: maxWidth,
    fontSize: fontSize,
    lineHeight: lineHeight,
    color: color,
    align: align,
    opacity: opacity,
    maxHeight: maxHeight,
  );
  try {
    return MarkdownTextMetrics(
      height: layout.height,
      overflow: layout.overflow,
      usedPlainFastPath: layout.usedPlainFastPath,
      usedFallback: layout.usedFallback,
      blockCount: layout.blockCount,
    );
  } finally {
    layout.dispose();
  }
}

