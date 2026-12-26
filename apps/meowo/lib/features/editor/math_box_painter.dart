import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'latex_parser.dart';

// =============================================================================
// Native 2D TeX Box Layout Engine (Zero External Dependencies)
// Driven by [parseLatex] (KaTeX-compatible AST).
// Supports display & inline modes, baseline-aligned inline embedding via
// LeafRenderObjectWidget, extensible delimiters, aligned/cases/array tables
// with \hline & vertical rules, accents, over/under braces, extensible arrows,
// colors, boxes, cancel slashes, phantom spacing, and 600+ symbols.
// =============================================================================

const int _kMaxMathAstCache = 128;
final LinkedHashMap<String, MathNode> _mathAstCache = LinkedHashMap();

MathNode _parseMathCached(String latex, bool displayMode) {
  final key = '${displayMode ? 'D' : 'T'}:$latex';
  final hit = _mathAstCache.remove(key);
  if (hit != null) {
    _mathAstCache[key] = hit;
    return hit;
  }
  final parsed = parseLatex(latex, strict: false, displayMode: displayMode);
  _mathAstCache[key] = parsed;
  while (_mathAstCache.length > _kMaxMathAstCache) {
    _mathAstCache.remove(_mathAstCache.keys.first);
  }
  return parsed;
}

/// Measured 2D mathematical box ready to paint at any Canvas origin.
class MathBoxLayout {
  MathBoxLayout._({
    required this.width,
    required this.height,
    required this.baseline,
    required this.paintFn,
    required this.disposeFn,
  });

  final double width;
  final double height;

  /// Distance from the top edge of this box to its mathematical baseline.
  final double baseline;
  final void Function(Canvas canvas, Offset origin) paintFn;
  final VoidCallback disposeFn;

  Size get size => Size(width, height);

  void paint(Canvas canvas, Offset origin) => paintFn(canvas, origin);

  void dispose() => disposeFn();
}

/// Parses and lays out [latex] into a true 2D vector/typography box tree.
/// Scales down uniformly if [maxWidth] is provided and narrower than natural width.
MathBoxLayout layoutMathBox(
  String latex, {
  required double fontSize,
  required Color color,
  double? maxWidth,
  bool displayMode = true,
}) {
  final root = _parseMathCached(latex.trim(), displayMode);
  final raw = _layoutNode(
    root,
    fontSize: fontSize,
    color: color,
    displayMode: displayMode,
    depth: 0,
  );
  if (maxWidth != null && maxWidth > 1 && raw.width > maxWidth) {
    final scale = (maxWidth / raw.width).clamp(0.42, 1.0);
    return MathBoxLayout._(
      width: raw.width * scale,
      height: raw.height * scale,
      baseline: raw.baseline * scale,
      paintFn: (canvas, origin) {
        canvas.save();
        canvas.translate(origin.dx, origin.dy);
        canvas.scale(scale, scale);
        raw.paint(canvas, Offset.zero);
        canvas.restore();
      },
      disposeFn: raw.dispose,
    );
  }
  return raw;
}

void _drawScalableDelim(
  Canvas canvas,
  String d,
  double x,
  double top,
  double bottom,
  double delimW,
  double strokeW,
  Color color,
  bool isLeft,
) {
  if (d.isEmpty) return;
  final paint = Paint()
    ..color = color
    ..style = PaintingStyle.stroke
    ..strokeWidth = strokeW
    ..strokeCap = StrokeCap.round
    ..strokeJoin = StrokeJoin.round;
  final midY = (top + bottom) * 0.5;
  final h = math.max(1.0, bottom - top);

  if (d == '[' || d == ']') {
    final tick = delimW * 0.45 * (isLeft ? 1 : -1);
    final bx = isLeft ? x + delimW * 0.3 : x + delimW * 0.7;
    final p = Path()
      ..moveTo(bx + tick, top)
      ..lineTo(bx, top)
      ..lineTo(bx, bottom)
      ..lineTo(bx + tick, bottom);
    canvas.drawPath(p, paint);
  } else if (d == '|' || d == '‖') {
    final bx = x + delimW * 0.5;
    canvas.drawLine(Offset(bx, top), Offset(bx, bottom), paint);
    if (d == '‖') {
      canvas.drawLine(
        Offset(bx + strokeW * 2.2, top),
        Offset(bx + strokeW * 2.2, bottom),
        paint,
      );
    }
  } else if (d == '⌊' || d == '⌋') {
    final tick = delimW * 0.48 * (d == '⌊' ? 1 : -1);
    final bx = d == '⌊' ? x + delimW * 0.3 : x + delimW * 0.7;
    final p = Path()
      ..moveTo(bx, top)
      ..lineTo(bx, bottom)
      ..lineTo(bx + tick, bottom);
    canvas.drawPath(p, paint);
  } else if (d == '⌈' || d == '⌉') {
    final tick = delimW * 0.48 * (d == '⌈' ? 1 : -1);
    final bx = d == '⌈' ? x + delimW * 0.3 : x + delimW * 0.7;
    final p = Path()
      ..moveTo(bx + tick, top)
      ..lineTo(bx, top)
      ..lineTo(bx, bottom);
    canvas.drawPath(p, paint);
  } else if (d == '⟨' || d == '⟩') {
    final edgeX = d == '⟨' ? x + delimW * 0.78 : x + delimW * 0.22;
    final apexX = d == '⟨' ? x + delimW * 0.18 : x + delimW * 0.82;
    final p = Path()
      ..moveTo(edgeX, top)
      ..lineTo(apexX, midY)
      ..lineTo(edgeX, bottom);
    canvas.drawPath(p, paint);
  } else if (d == '{' || d == '}') {
    final dir = d == '{' ? 1.0 : -1.0;
    final cx = x + delimW * 0.5;
    final r = math.min(delimW * 0.38, h * 0.18);
    final p = Path()
      ..moveTo(cx + dir * r, top)
      ..quadraticBezierTo(cx, top, cx, top + r)
      ..lineTo(cx, midY - r)
      ..quadraticBezierTo(cx, midY, cx - dir * r, midY)
      ..quadraticBezierTo(cx, midY, cx, midY + r)
      ..lineTo(cx, bottom - r)
      ..quadraticBezierTo(cx, bottom, cx + dir * r, bottom);
    canvas.drawPath(p, paint);
  } else if (d == '/') {
    canvas.drawLine(
      Offset(x + delimW * 0.18, bottom),
      Offset(x + delimW * 0.82, top),
      paint,
    );
  } else if (d == '\\') {
    canvas.drawLine(
      Offset(x + delimW * 0.18, top),
      Offset(x + delimW * 0.82, bottom),
      paint,
    );
  } else {
    // Parenthesis arc.
    final bx = isLeft ? x + delimW * 0.75 : x + delimW * 0.25;
    final ctrlX = isLeft ? x + delimW * 0.08 : x + delimW * 0.92;
    final p = Path()
      ..moveTo(bx, top)
      ..quadraticBezierTo(ctrlX, midY, bx, bottom);
    canvas.drawPath(p, paint);
  }
}

MathBoxLayout _layoutNode(
  MathNode node, {
  required double fontSize,
  required Color color,
  required bool displayMode,
  required int depth,
  bool forceBold = false,
  bool? forceItalic,
  bool forceMono = false,
  bool forceSans = false,
}) {
  final effectiveSize = math.max(7.5, fontSize);
  if (depth > 24) {
    return _layoutText(
      '…',
      effectiveSize,
      color,
      italic: false,
      bold: false,
    );
  }

  switch (node) {
    case MathTextNode():
      return _layoutText(
        node.text,
        effectiveSize,
        color,
        italic: forceItalic ?? node.italic,
        bold: forceBold || node.bold,
        mono: forceMono || node.mono,
        sans: forceSans || node.sans,
      );

    case MathErrorNode():
      return _layoutText(
        node.raw,
        effectiveSize * 0.92,
        const Color(0xFFDC2626),
        italic: false,
        bold: false,
        mono: true,
      );

    case MathSpaceNode():
      final w = node.widthEm * effectiveSize;
      return MathBoxLayout._(
        width: w,
        height: 1.0,
        baseline: 0.0,
        paintFn: (_, _) {},
        disposeFn: () {},
      );

    case MathRuleNode():
      return MathBoxLayout._(
        width: node.widthPx,
        height: node.heightPx,
        baseline: node.heightPx + node.raisePx,
        paintFn: (canvas, origin) {
          canvas.drawRect(
            Rect.fromLTWH(origin.dx, origin.dy, node.widthPx, node.heightPx),
            Paint()..color = color,
          );
        },
        disposeFn: () {},
      );

    case MathRowNode():
      final boxes = [
        for (final child in node.children)
          _layoutNode(
            child,
            fontSize: effectiveSize,
            color: color,
            displayMode: displayMode,
            depth: depth + 1,
            forceBold: forceBold,
            forceItalic: forceItalic,
            forceMono: forceMono,
            forceSans: forceSans,
          ),
      ];
      var maxAscent = 0.0;
      var maxDescent = 0.0;
      var totalW = 0.0;
      for (final b in boxes) {
        maxAscent = math.max(maxAscent, b.baseline);
        maxDescent = math.max(maxDescent, b.height - b.baseline);
        totalW += b.width;
      }
      totalW = math.max(0.0, totalW);
      final h = math.max(effectiveSize, maxAscent + maxDescent);
      return MathBoxLayout._(
        width: totalW,
        height: h,
        baseline: maxAscent,
        paintFn: (canvas, origin) {
          var x = origin.dx;
          for (final b in boxes) {
            b.paint(canvas, Offset(x, origin.dy + maxAscent - b.baseline));
            x += b.width;
          }
        },
        disposeFn: () {
          for (final b in boxes) {
            b.dispose();
          }
        },
      );

    case MathFracNode():
      final childDisplay = node.style == MathDisplayStyle.display
          ? true
          : (node.style == MathDisplayStyle.text ? false : false);
      final childScale = node.style == MathDisplayStyle.display
          ? 0.96
          : (displayMode ? 0.84 : 0.76);
      final childSize = effectiveSize * childScale;
      final numBox = _layoutNode(
        node.numerator,
        fontSize: childSize,
        color: color,
        displayMode: childDisplay,
        depth: depth + 1,
      );
      final denBox = _layoutNode(
        node.denominator,
        fontSize: childSize,
        color: color,
        displayMode: childDisplay,
        depth: depth + 1,
      );
      final padX = effectiveSize * 0.16;
      final barGap = node.hasBar
          ? math.max(1.8, effectiveSize * 0.13)
          : math.max(2.0, effectiveSize * 0.16);
      final barThickness = node.hasBar
          ? (node.barThicknessPx ?? math.max(1.0, effectiveSize * 0.065))
          : 0.0;
      final barW = math.max(numBox.width, denBox.width) + padX * 2;
      final delimW = (node.leftDelim.isNotEmpty || node.rightDelim.isNotEmpty)
          ? math.max(7.5, effectiveSize * 0.48)
          : 0.0;
      final totalW = barW + delimW * 2 + (delimW > 0 ? 2.0 : padX * 0.5);
      final barY = numBox.height + barGap;
      final totalH = barY + barThickness + barGap + denBox.height;
      final axisShift = effectiveSize * 0.28;
      final baseline = barY + barThickness * 0.5 + axisShift;
      final strokeW = math.max(1.0, effectiveSize * 0.065);
      return MathBoxLayout._(
        width: totalW,
        height: totalH,
        baseline: baseline,
        paintFn: (canvas, origin) {
          if (node.leftDelim.isNotEmpty) {
            _drawScalableDelim(
              canvas,
              node.leftDelim,
              origin.dx,
              origin.dy + 1.0,
              origin.dy + totalH - 1.0,
              delimW,
              strokeW,
              color,
              true,
            );
          }
          final barLeft = origin.dx + delimW + (delimW > 0 ? 1.0 : padX * 0.25);
          numBox.paint(
            canvas,
            Offset(barLeft + (barW - numBox.width) * 0.5, origin.dy),
          );
          if (node.hasBar && barThickness > 0) {
            canvas.drawRect(
              Rect.fromLTWH(barLeft, origin.dy + barY, barW, barThickness),
              Paint()..color = color,
            );
          }
          denBox.paint(
            canvas,
            Offset(
              barLeft + (barW - denBox.width) * 0.5,
              origin.dy + barY + barThickness + barGap,
            ),
          );
          if (node.rightDelim.isNotEmpty) {
            _drawScalableDelim(
              canvas,
              node.rightDelim,
              origin.dx + totalW - delimW,
              origin.dy + 1.0,
              origin.dy + totalH - 1.0,
              delimW,
              strokeW,
              color,
              false,
            );
          }
        },
        disposeFn: () {
          numBox.dispose();
          denBox.dispose();
        },
      );

    case MathSqrtNode():
      final bodyBox = _layoutNode(
        node.radicand,
        fontSize: effectiveSize,
        color: color,
        displayMode: displayMode,
        depth: depth + 1,
      );
      final idxBox = node.index != null
          ? _layoutNode(
              node.index!,
              fontSize: effectiveSize * 0.56,
              color: color,
              displayMode: false,
              depth: depth + 1,
            )
          : null;
      final strokeW = math.max(1.0, effectiveSize * 0.065);
      final topPad = math.max(2.2, effectiveSize * 0.15);
      final hookW = math.max(8.0, effectiveSize * 0.52);
      final leftExtra = idxBox != null
          ? math.max(0.0, idxBox.width - hookW * 0.35)
          : 0.0;
      final padRight = effectiveSize * 0.12;
      final totalW = leftExtra + hookW + bodyBox.width + padRight;
      final totalH = bodyBox.height + topPad;
      final baseline = bodyBox.baseline + topPad;
      return MathBoxLayout._(
        width: totalW,
        height: totalH,
        baseline: baseline,
        paintFn: (canvas, origin) {
          final radLeft = origin.dx + leftExtra;
          final barTop = origin.dy + strokeW;
          final bottomY = origin.dy + totalH - strokeW;
          final midY = origin.dy + totalH * 0.58;
          final path = Path()
            ..moveTo(radLeft, midY)
            ..lineTo(radLeft + hookW * 0.25, midY - effectiveSize * 0.08)
            ..lineTo(radLeft + hookW * 0.52, bottomY)
            ..lineTo(radLeft + hookW, barTop)
            ..lineTo(origin.dx + totalW - padRight * 0.3, barTop);
          canvas.drawPath(
            path,
            Paint()
              ..color = color
              ..style = PaintingStyle.stroke
              ..strokeWidth = strokeW
              ..strokeJoin = StrokeJoin.miter
              ..strokeCap = StrokeCap.round,
          );
          if (idxBox != null) {
            idxBox.paint(
              canvas,
              Offset(origin.dx, math.max(origin.dy, midY - idxBox.height - 2.0)),
            );
          }
          bodyBox.paint(canvas, Offset(radLeft + hookW, origin.dy + topPad));
        },
        disposeFn: () {
          bodyBox.dispose();
          idxBox?.dispose();
        },
      );

    case MathScriptNode():
      final baseBox = _layoutNode(
        node.base,
        fontSize: effectiveSize,
        color: color,
        displayMode: displayMode,
        depth: depth + 1,
        forceBold: forceBold,
        forceItalic: forceItalic,
      );
      final scriptSize = effectiveSize * 0.68;
      final supBox = node.sup != null
          ? _layoutNode(node.sup!, fontSize: scriptSize, color: color, displayMode: false, depth: depth + 1)
          : null;
      final subBox = node.sub != null
          ? _layoutNode(node.sub!, fontSize: scriptSize, color: color, displayMode: false, depth: depth + 1)
          : null;
      final preSupBox = node.preSup != null
          ? _layoutNode(node.preSup!, fontSize: scriptSize, color: color, displayMode: false, depth: depth + 1)
          : null;
      final preSubBox = node.preSub != null
          ? _layoutNode(node.preSub!, fontSize: scriptSize, color: color, displayMode: false, depth: depth + 1)
          : null;
      final supRise = effectiveSize * 0.42;
      final subDrop = effectiveSize * 0.24;
      final maxSupH = math.max(supBox?.height ?? 0.0, preSupBox?.height ?? 0.0);
      final topOverflow = maxSupH > 0
          ? math.max(0.0, maxSupH - (baseBox.baseline - supRise))
          : 0.0;
      final baseTop = topOverflow;
      final baseline = baseTop + baseBox.baseline;
      final supTop = supBox != null ? baseline - supRise - supBox.height * 0.62 : 0.0;
      final preSupTop = preSupBox != null ? baseline - supRise - preSupBox.height * 0.62 : 0.0;
      final subTop = subBox != null ? baseline + subDrop - subBox.baseline * 0.58 : 0.0;
      final preSubTop = preSubBox != null ? baseline + subDrop - preSubBox.baseline * 0.58 : 0.0;
      var totalH = baseTop + baseBox.height;
      if (subBox != null) totalH = math.max(totalH, subTop + subBox.height);
      if (preSubBox != null) totalH = math.max(totalH, preSubTop + preSubBox.height);
      final preW = math.max(preSupBox?.width ?? 0.0, preSubBox?.width ?? 0.0);
      final postW = math.max(supBox?.width ?? 0.0, subBox?.width ?? 0.0);
      final totalW = (preW > 0 ? preW + 1.0 : 0.0) +
          baseBox.width +
          (postW > 0 ? postW + 1.0 : 0.0);
      final baseX = preW > 0 ? preW + 1.0 : 0.0;
      return MathBoxLayout._(
        width: totalW,
        height: totalH,
        baseline: baseline,
        paintFn: (canvas, origin) {
          if (preSupBox != null) {
            preSupBox.paint(
              canvas,
              Offset(origin.dx + preW - preSupBox.width, origin.dy + math.max(0.0, preSupTop)),
            );
          }
          if (preSubBox != null) {
            preSubBox.paint(
              canvas,
              Offset(origin.dx + preW - preSubBox.width, origin.dy + preSubTop),
            );
          }
          baseBox.paint(canvas, Offset(origin.dx + baseX, origin.dy + baseTop));
          final sx = origin.dx + baseX + baseBox.width + 0.8;
          if (supBox != null) {
            supBox.paint(canvas, Offset(sx, origin.dy + math.max(0.0, supTop)));
          }
          if (subBox != null) {
            subBox.paint(canvas, Offset(sx, origin.dy + subTop));
          }
        },
        disposeFn: () {
          baseBox.dispose();
          supBox?.dispose();
          subBox?.dispose();
          preSupBox?.dispose();
          preSubBox?.dispose();
        },
      );

    case MathBigOpNode():
      final stackLimits =
          node.forceLimits ?? (displayMode && !node.isIntegral);
      final isWord = node.symbol.length > 2;
      final opSize = isWord
          ? effectiveSize * 1.02
          : (displayMode ? effectiveSize * 1.62 : effectiveSize * 1.24);
      final opTp = TextPainter(
        text: TextSpan(
          text: node.symbol,
          style: TextStyle(
            color: color,
            fontSize: opSize,
            fontFamily: 'serif',
            height: 1.05,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      final limitSize = effectiveSize * 0.64;
      final upperBox = node.upper != null
          ? _layoutNode(node.upper!, fontSize: limitSize, color: color, displayMode: false, depth: depth + 1)
          : null;
      final lowerBox = node.lower != null
          ? _layoutNode(node.lower!, fontSize: limitSize, color: color, displayMode: false, depth: depth + 1)
          : null;
      if (stackLimits) {
        const vGap = 1.5;
        final colW = math.max(
          opTp.width,
          math.max(upperBox?.width ?? 0.0, lowerBox?.width ?? 0.0),
        );
        final opTop = upperBox != null ? upperBox.height + vGap : 0.0;
        final lowerTop = opTop + opTp.height + (lowerBox != null ? vGap : 0.0);
        final totalH = lowerTop + (lowerBox?.height ?? 0.0);
        final baseline = opTop + opTp.height * 0.62;
        final totalW = colW + effectiveSize * 0.22;
        return MathBoxLayout._(
          width: totalW,
          height: totalH,
          baseline: baseline,
          paintFn: (canvas, origin) {
            final cx = origin.dx + totalW * 0.5;
            if (upperBox != null) {
              upperBox.paint(canvas, Offset(cx - upperBox.width * 0.5, origin.dy));
            }
            opTp.paint(canvas, Offset(cx - opTp.width * 0.5, origin.dy + opTop));
            if (lowerBox != null) {
              lowerBox.paint(canvas, Offset(cx - lowerBox.width * 0.5, origin.dy + lowerTop));
            }
          },
          disposeFn: () {
            opTp.dispose();
            upperBox?.dispose();
            lowerBox?.dispose();
          },
        );
      }
      // Side limits (integral or inline mode).
      final limW = math.max(upperBox?.width ?? 0.0, lowerBox?.width ?? 0.0);
      final totalW = opTp.width + (limW > 0 ? limW + 2.0 : 0.0) + effectiveSize * 0.1;
      final opAscent = opTp.height * 0.62;
      final upperTop = upperBox != null ? 0.0 : 0.0;
      final opTop = upperBox != null ? math.max(0.0, upperBox.height * 0.35) : 0.0;
      final lowerTop = lowerBox != null ? opTop + opTp.height - lowerBox.height * 0.55 : 0.0;
      final totalH = math.max(
        opTop + opTp.height,
        lowerBox != null ? lowerTop + lowerBox.height : 0.0,
      );
      return MathBoxLayout._(
        width: totalW,
        height: totalH,
        baseline: opTop + opAscent,
        paintFn: (canvas, origin) {
          opTp.paint(canvas, Offset(origin.dx, origin.dy + opTop));
          final lx = origin.dx + opTp.width + 1.5;
          if (upperBox != null) {
            upperBox.paint(canvas, Offset(lx, origin.dy + upperTop));
          }
          if (lowerBox != null) {
            lowerBox.paint(canvas, Offset(lx, origin.dy + lowerTop));
          }
        },
        disposeFn: () {
          opTp.dispose();
          upperBox?.dispose();
          lowerBox?.dispose();
        },
      );

    case MathDelimGroupNode():
      final strokeW = math.max(1.0, effectiveSize * 0.065);
      final delimW = math.max(7.5, effectiveSize * 0.50);
      if (node.fixedScale > 0) {
        final h = effectiveSize * node.fixedScale;
        return MathBoxLayout._(
          width: delimW,
          height: h,
          baseline: h * 0.5 + effectiveSize * 0.28,
          paintFn: (canvas, origin) {
            _drawScalableDelim(
              canvas,
              node.leftDelim,
              origin.dx,
              origin.dy + 1.0,
              origin.dy + h - 1.0,
              delimW,
              strokeW,
              color,
              true,
            );
          },
          disposeFn: () {},
        );
      }
      final body = _layoutNode(
        node.body,
        fontSize: effectiveSize,
        color: color,
        displayMode: displayMode,
        depth: depth + 1,
      );
      final lw = node.leftDelim.isNotEmpty ? delimW : 0.0;
      final rw = node.rightDelim.isNotEmpty ? delimW : 0.0;
      final h = math.max(effectiveSize * 1.15, body.height + 2.0);
      final totalW = lw + body.width + rw;
      final bodyTop = (h - body.height) * 0.5;
      return MathBoxLayout._(
        width: totalW,
        height: h,
        baseline: bodyTop + body.baseline,
        paintFn: (canvas, origin) {
          if (lw > 0) {
            _drawScalableDelim(
              canvas,
              node.leftDelim,
              origin.dx,
              origin.dy + 1.0,
              origin.dy + h - 1.0,
              lw,
              strokeW,
              color,
              true,
            );
          }
          body.paint(canvas, Offset(origin.dx + lw, origin.dy + bodyTop));
          if (rw > 0) {
            _drawScalableDelim(
              canvas,
              node.rightDelim,
              origin.dx + lw + body.width,
              origin.dy + 1.0,
              origin.dy + h - 1.0,
              rw,
              strokeW,
              color,
              false,
            );
          }
        },
        disposeFn: body.dispose,
      );

    case MathAccentNode():
      final base = _layoutNode(
        node.base,
        fontSize: effectiveSize,
        color: color,
        displayMode: displayMode,
        depth: depth + 1,
      );
      final accentPad = effectiveSize * 0.28;
      final strokeW = math.max(1.0, effectiveSize * 0.06);
      final w = math.max(base.width, effectiveSize * 0.55);
      final totalH = base.height + accentPad;
      final baseTop = node.isOver ? accentPad : 0.0;
      final baseline = baseTop + base.baseline;
      return MathBoxLayout._(
        width: w,
        height: totalH,
        baseline: baseline,
        paintFn: (canvas, origin) {
          base.paint(canvas, Offset(origin.dx + (w - base.width) * 0.5, origin.dy + baseTop));
          final paint = Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeW
            ..strokeCap = StrokeCap.round;
          if (node.accent == '¯' || node.accent == '_') {
            final y = node.isOver
                ? origin.dy + accentPad * 0.5
                : origin.dy + base.height + accentPad * 0.45;
            canvas.drawLine(Offset(origin.dx, y), Offset(origin.dx + w, y), paint);
          } else if (node.isWide && (node.accent == 'ˆ' || node.accent == '˜')) {
            final y = origin.dy + accentPad * 0.72;
            final p = Path()..moveTo(origin.dx, y);
            if (node.accent == 'ˆ') {
              p.lineTo(origin.dx + w * 0.5, origin.dy + 1.0);
              p.lineTo(origin.dx + w, y);
            } else {
              p.cubicTo(
                origin.dx + w * 0.33,
                origin.dy - 1.0,
                origin.dx + w * 0.67,
                y + 2.0,
                origin.dx + w,
                y * 0.92,
              );
            }
            canvas.drawPath(p, paint);
          } else {
            final tp = TextPainter(
              text: TextSpan(
                text: node.accent,
                style: TextStyle(color: color, fontSize: effectiveSize * 0.72, height: 1.0),
              ),
              textDirection: TextDirection.ltr,
            )..layout();
            tp.paint(
              canvas,
              Offset(origin.dx + (w - tp.width) * 0.5, origin.dy - effectiveSize * 0.08),
            );
            tp.dispose();
          }
        },
        disposeFn: base.dispose,
      );

    case MathOverUnderNode():
      final base = node.arrow != null
          ? null
          : _layoutNode(node.base, fontSize: effectiveSize, color: color, displayMode: displayMode, depth: depth + 1);
      final overBox = node.over != null
          ? _layoutNode(node.over!, fontSize: effectiveSize * 0.65, color: color, displayMode: false, depth: depth + 1)
          : null;
      final underBox = node.under != null
          ? _layoutNode(node.under!, fontSize: effectiveSize * 0.65, color: color, displayMode: false, depth: depth + 1)
          : null;
      final braceH = (node.braceOver || node.braceUnder) ? effectiveSize * 0.36 : 0.0;
      final gap = 1.5;
      final w = math.max(
        node.arrow != null ? effectiveSize * 1.4 : base!.width,
        math.max(overBox?.width ?? 0.0, underBox?.width ?? 0.0),
      ) + (node.arrow != null ? effectiveSize * 0.45 : 0.0);
      final arrowH = node.arrow != null ? effectiveSize * 0.55 : 0.0;
      final midH = node.arrow != null ? arrowH : base!.height;
      final overH = (overBox != null ? overBox.height + gap : 0.0) + (node.braceOver ? braceH : 0.0);
      final underH = (underBox != null ? underBox.height + gap : 0.0) + (node.braceUnder ? braceH : 0.0);
      final totalH = overH + midH + underH;
      final baseline = overH + (node.arrow != null ? arrowH * 0.5 + effectiveSize * 0.28 : base!.baseline);
      final strokeW = math.max(1.0, effectiveSize * 0.06);
      return MathBoxLayout._(
        width: w,
        height: totalH,
        baseline: baseline,
        paintFn: (canvas, origin) {
          final cx = origin.dx + w * 0.5;
          if (overBox != null) {
            overBox.paint(canvas, Offset(cx - overBox.width * 0.5, origin.dy));
          }
          final p = Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeW
            ..strokeCap = StrokeCap.round;
          if (node.braceOver) {
            final by = origin.dy + (overBox != null ? overBox.height + gap : 0.0) + braceH;
            final path = Path()
              ..moveTo(origin.dx + 1, by)
              ..quadraticBezierTo(origin.dx + w * 0.25, by - braceH, cx, by - braceH)
              ..quadraticBezierTo(origin.dx + w * 0.75, by - braceH, origin.dx + w - 1, by);
            canvas.drawPath(path, p);
          }
          if (node.arrow != null) {
            final ay = origin.dy + overH + arrowH * 0.5;
            final left = origin.dx + 2.0;
            final right = origin.dx + w - 2.0;
            canvas.drawLine(Offset(left, ay), Offset(right, ay), p);
            final a = node.arrow!;
            if (a == '→' || a == '↔' || a == '⇒' || a == '↦') {
              canvas.drawLine(Offset(right - 5, ay - 3.5), Offset(right, ay), p);
              canvas.drawLine(Offset(right - 5, ay + 3.5), Offset(right, ay), p);
            }
            if (a == '←' || a == '↔' || a == '⇐') {
              canvas.drawLine(Offset(left + 5, ay - 3.5), Offset(left, ay), p);
              canvas.drawLine(Offset(left + 5, ay + 3.5), Offset(left, ay), p);
            }
            if (a == '↦') {
              canvas.drawLine(Offset(left, ay - 4), Offset(left, ay + 4), p);
            }
          } else {
            base!.paint(canvas, Offset(cx - base.width * 0.5, origin.dy + overH));
          }
          if (node.braceUnder) {
            final by = origin.dy + overH + midH;
            final path = Path()
              ..moveTo(origin.dx + 1, by)
              ..quadraticBezierTo(origin.dx + w * 0.25, by + braceH, cx, by + braceH)
              ..quadraticBezierTo(origin.dx + w * 0.75, by + braceH, origin.dx + w - 1, by);
            canvas.drawPath(path, p);
          }
          if (underBox != null) {
            underBox.paint(
              canvas,
              Offset(cx - underBox.width * 0.5, origin.dy + overH + midH + (node.braceUnder ? braceH : 0.0) + gap),
            );
          }
        },
        disposeFn: () {
          base?.dispose();
          overBox?.dispose();
          underBox?.dispose();
        },
      );

    case MathStyleNode():
      return _layoutNode(
        node.child,
        fontSize: effectiveSize * node.scale,
        color: color,
        displayMode: node.displayStyle != null
            ? node.displayStyle == MathDisplayStyle.display
            : displayMode,
        depth: depth + 1,
        forceBold: node.bold ?? forceBold,
        forceItalic: node.italic ?? forceItalic,
        forceMono: node.mono ?? forceMono,
        forceSans: node.sans ?? forceSans,
      );

    case MathColorNode():
      final inner = _layoutNode(
        node.child,
        fontSize: effectiveSize,
        color: node.foreground ?? color,
        displayMode: displayMode,
        depth: depth + 1,
        forceBold: forceBold,
        forceItalic: forceItalic,
      );
      final pad = (node.background != null || node.borderColor != null) ? 3.0 : 0.0;
      return MathBoxLayout._(
        width: inner.width + pad * 2,
        height: inner.height + pad * 2,
        baseline: inner.baseline + pad,
        paintFn: (canvas, origin) {
          final rect = Rect.fromLTWH(
            origin.dx,
            origin.dy,
            inner.width + pad * 2,
            inner.height + pad * 2,
          );
          if (node.background != null) {
            canvas.drawRect(rect, Paint()..color = node.background!);
          }
          if (node.borderColor != null) {
            canvas.drawRect(
              rect,
              Paint()
                ..color = node.borderColor!
                ..style = PaintingStyle.stroke
                ..strokeWidth = 1.0,
            );
          }
          inner.paint(canvas, Offset(origin.dx + pad, origin.dy + pad));
        },
        disposeFn: inner.dispose,
      );

    case MathPhantomNode():
      final inner = _layoutNode(
        node.child,
        fontSize: effectiveSize,
        color: color,
        displayMode: displayMode,
        depth: depth + 1,
      );
      return MathBoxLayout._(
        width: node.hideWidth ? 0.0 : inner.width,
        height: node.hideHeight ? 0.0 : inner.height,
        baseline: node.hideHeight ? 0.0 : inner.baseline,
        paintFn: (_, _) {},
        disposeFn: inner.dispose,
      );

    case MathBoxedNode():
      final inner = _layoutNode(
        node.child,
        fontSize: effectiveSize,
        color: color,
        displayMode: displayMode,
        depth: depth + 1,
      );
      const pad = 4.0;
      return MathBoxLayout._(
        width: inner.width + pad * 2,
        height: inner.height + pad * 2,
        baseline: inner.baseline + pad,
        paintFn: (canvas, origin) {
          canvas.drawRect(
            Rect.fromLTWH(origin.dx, origin.dy, inner.width + pad * 2, inner.height + pad * 2),
            Paint()
              ..color = color
              ..style = PaintingStyle.stroke
              ..strokeWidth = math.max(1.0, effectiveSize * 0.06),
          );
          inner.paint(canvas, Offset(origin.dx + pad, origin.dy + pad));
        },
        disposeFn: inner.dispose,
      );

    case MathCancelNode():
      final inner = _layoutNode(
        node.child,
        fontSize: effectiveSize,
        color: color,
        displayMode: displayMode,
        depth: depth + 1,
      );
      return MathBoxLayout._(
        width: inner.width,
        height: inner.height,
        baseline: inner.baseline,
        paintFn: (canvas, origin) {
          inner.paint(canvas, origin);
          final p = Paint()
            ..color = color.withValues(alpha: 0.85)
            ..strokeWidth = math.max(1.0, effectiveSize * 0.065)
            ..strokeCap = StrokeCap.round;
          if (node.slashUp) {
            canvas.drawLine(
              Offset(origin.dx, origin.dy + inner.height),
              Offset(origin.dx + inner.width, origin.dy),
              p,
            );
          }
          if (node.slashDown) {
            canvas.drawLine(
              origin,
              Offset(origin.dx + inner.width, origin.dy + inner.height),
              p,
            );
          }
          if (node.strike) {
            final my = origin.dy + inner.height * 0.52;
            canvas.drawLine(
              Offset(origin.dx, my),
              Offset(origin.dx + inner.width, my),
              p,
            );
          }
        },
        disposeFn: inner.dispose,
      );

    case MathSubstackNode():
      final lines = [
        for (final l in node.lines)
          _layoutNode(l, fontSize: effectiveSize * 0.85, color: color, displayMode: false, depth: depth + 1),
      ];
      final w = lines.fold<double>(0.0, (m, b) => math.max(m, b.width));
      const vGap = 1.0;
      final totalH =
          lines.fold<double>(0.0, (s, b) => s + b.height) +
          math.max(0, lines.length - 1) * vGap;
      return MathBoxLayout._(
        width: w,
        height: totalH,
        baseline: totalH * 0.5 + effectiveSize * 0.22,
        paintFn: (canvas, origin) {
          var y = origin.dy;
          for (final l in lines) {
            l.paint(canvas, Offset(origin.dx + (w - l.width) * 0.5, y));
            y += l.height + vGap;
          }
        },
        disposeFn: () {
          for (final l in lines) {
            l.dispose();
          }
        },
      );

    case MathRaiseNode():
      final inner = _layoutNode(
        node.child,
        fontSize: effectiveSize,
        color: color,
        displayMode: displayMode,
        depth: depth + 1,
      );
      return MathBoxLayout._(
        width: inner.width,
        height: inner.height,
        baseline: inner.baseline + node.offsetPx,
        paintFn: (canvas, origin) =>
            inner.paint(canvas, Offset(origin.dx, origin.dy - node.offsetPx)),
        disposeFn: inner.dispose,
      );

    case MathLapNode():
      final inner = _layoutNode(
        node.child,
        fontSize: effectiveSize,
        color: color,
        displayMode: displayMode,
        depth: depth + 1,
      );
      return MathBoxLayout._(
        width: 0.0,
        height: inner.height,
        baseline: inner.baseline,
        paintFn: (canvas, origin) {
          final dx = switch (node.align) {
            'l' => -inner.width,
            'c' => -inner.width * 0.5,
            _ => 0.0,
          };
          inner.paint(canvas, Offset(origin.dx + dx, origin.dy));
        },
        disposeFn: inner.dispose,
      );

    case MathMatrixNode():
      final cellSize = node.isSmall ? effectiveSize * 0.70 : effectiveSize * 0.90;
      final laidRows = <List<MathBoxLayout>>[
        for (final row in node.rows)
          [
            for (final cell in row)
              _layoutNode(
                cell,
                fontSize: cellSize,
                color: color,
                displayMode: node.isAlign,
                depth: depth + 1,
              ),
          ],
      ];
      final tagBoxes = <int, MathBoxLayout>{
        for (final e in node.rowTags.entries)
          e.key: _layoutNode(
            e.value,
            fontSize: cellSize,
            color: color,
            displayMode: false,
            depth: depth + 1,
          ),
      };
      final colCount = laidRows.fold<int>(0, (m, r) => math.max(m, r.length));
      final colWidths = List<double>.filled(colCount, 0.0);
      final rowHeights = List<double>.filled(laidRows.length, 0.0);
      for (var r = 0; r < laidRows.length; r++) {
        for (var c = 0; c < laidRows[r].length; c++) {
          final box = laidRows[r][c];
          if (box.width > colWidths[c]) colWidths[c] = box.width;
          if (box.height > rowHeights[r]) rowHeights[r] = box.height;
        }
      }
      final colGap = node.isAlign
          ? effectiveSize * 0.35
          : (node.isSmall ? effectiveSize * 0.35 : effectiveSize * 0.65);
      final rowGap = node.isSmall ? effectiveSize * 0.16 : effectiveSize * 0.30;
      final tagW = tagBoxes.values.fold<double>(0.0, (m, b) => math.max(m, b.width));
      final innerW =
          colWidths.fold<double>(0.0, (a, b) => a + b) +
          math.max(0, colCount - 1) * colGap;
      final innerH =
          rowHeights.fold<double>(0.0, (a, b) => a + b) +
          math.max(0, laidRows.length - 1) * rowGap;
      final delimW = (node.leftDelim.isNotEmpty || node.rightDelim.isNotEmpty)
          ? math.max(8.0, effectiveSize * 0.52)
          : 0.0;
      final totalW = innerW + delimW * 2 + 4.0 + (tagW > 0 ? tagW + 14.0 : 0.0);
      final totalH = math.max(effectiveSize, innerH + 6.0);
      final baseline = totalH * 0.5 + effectiveSize * 0.28;
      final strokeW = math.max(1.0, effectiveSize * 0.065);
      return MathBoxLayout._(
        width: totalW,
        height: totalH,
        baseline: baseline,
        paintFn: (canvas, origin) {
          _drawScalableDelim(
            canvas,
            node.leftDelim,
            origin.dx + 1.0,
            origin.dy + 2.0,
            origin.dy + totalH - 2.0,
            delimW,
            strokeW,
            color,
            true,
          );
          _drawScalableDelim(
            canvas,
            node.rightDelim,
            origin.dx + totalW - delimW - 1.0 - (tagW > 0 ? tagW + 14.0 : 0.0),
            origin.dy + 2.0,
            origin.dy + totalH - 2.0,
            delimW,
            strokeW,
            color,
            false,
          );

          final rulePaint = Paint()
            ..color = color.withValues(alpha: 0.72)
            ..strokeWidth = math.max(0.8, strokeW * 0.8);
          final gridLeft = origin.dx + delimW + 2.0;
          final gridRight = gridLeft + innerW;
          var y = origin.dy + 3.0;
          for (var r = 0; r < laidRows.length; r++) {
            if (node.hLines.contains(r)) {
              canvas.drawLine(
                Offset(gridLeft - 2.0, y - rowGap * 0.5),
                Offset(gridRight + 2.0, y - rowGap * 0.5),
                rulePaint,
              );
            }
            var x = gridLeft;
            for (var c = 0; c < laidRows[r].length; c++) {
              final cell = laidRows[r][c];
              final align = c < node.colAligns.length
                  ? node.colAligns[c]
                  : (node.isAlign ? (c.isEven ? 'r' : 'l') : 'c');
              final dx = switch (align) {
                'l' => 0.0,
                'r' => colWidths[c] - cell.width,
                _ => (colWidths[c] - cell.width) * 0.5,
              };
              cell.paint(
                canvas,
                Offset(x + dx, y + (rowHeights[r] - cell.height) * 0.5),
              );
              x += colWidths[c] + colGap;
            }
            final tag = tagBoxes[r];
            if (tag != null) {
              tag.paint(
                canvas,
                Offset(gridRight + delimW + 14.0, y + (rowHeights[r] - tag.height) * 0.5),
              );
            }
            y += rowHeights[r] + rowGap;
          }
          if (node.hLines.contains(laidRows.length)) {
            canvas.drawLine(
              Offset(gridLeft - 2.0, y - rowGap * 0.5),
              Offset(gridRight + 2.0, y - rowGap * 0.5),
              rulePaint,
            );
          }
          // Vertical array rules.
          for (final vc in node.vLines) {
            var vx = gridLeft;
            for (var c = 0; c < vc && c < colCount; c++) {
              vx += colWidths[c] + colGap;
            }
            final adjX = vc == 0 ? vx - 2.0 : (vc >= colCount ? gridRight + 2.0 : vx - colGap * 0.5);
            canvas.drawLine(
              Offset(adjX, origin.dy + 2.0),
              Offset(adjX, origin.dy + totalH - 2.0),
              rulePaint,
            );
          }
        },
        disposeFn: () {
          for (final row in laidRows) {
            for (final cell in row) {
              cell.dispose();
            }
          }
          for (final t in tagBoxes.values) {
            t.dispose();
          }
        },
      );
  }
}

MathBoxLayout _layoutText(
  String text,
  double effectiveSize,
  Color color, {
  required bool italic,
  required bool bold,
  bool mono = false,
  bool sans = false,
}) {
  final tp = TextPainter(
    text: TextSpan(
      text: text.isEmpty ? ' ' : text,
      style: TextStyle(
        color: color,
        fontSize: effectiveSize,
        fontFamily: mono ? 'monospace' : (sans ? null : 'serif'),
        fontStyle: italic ? FontStyle.italic : FontStyle.normal,
        fontWeight: bold ? FontWeight.w700 : FontWeight.w400,
        height: 1.15,
      ),
    ),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();
  final base = tp.computeDistanceToActualBaseline(TextBaseline.alphabetic);
  return MathBoxLayout._(
    width: text.isEmpty ? 0 : tp.width,
    height: tp.height,
    baseline: base.isFinite && base > 0 ? base : tp.height * 0.78,
    paintFn: (canvas, origin) {
      if (text.isNotEmpty) tp.paint(canvas, origin);
    },
    disposeFn: tp.dispose,
  );
}

/// Reusable Flutter widget for painting native 2D LaTeX boxes with true
/// alphabetic baseline reporting (safe inside inline `WidgetSpan`!).
class MathBoxWidget extends StatelessWidget {
  const MathBoxWidget({
    super.key,
    required this.latex,
    this.fontSize = 18.0,
    this.color,
    this.displayMode = true,
  });

  final String latex;
  final double fontSize;
  final Color? color;
  final bool displayMode;

  @override
  Widget build(BuildContext context) {
    final effectiveColor = color ?? Theme.of(context).colorScheme.onSurface;
    return _MathBoxLeaf(
      latex: latex,
      fontSize: fontSize,
      color: effectiveColor,
      displayMode: displayMode,
    );
  }
}

class _MathBoxLeaf extends LeafRenderObjectWidget {
  const _MathBoxLeaf({
    required this.latex,
    required this.fontSize,
    required this.color,
    required this.displayMode,
  });

  final String latex;
  final double fontSize;
  final Color color;
  final bool displayMode;

  @override
  _RenderMathBox createRenderObject(BuildContext context) => _RenderMathBox(
    latex: latex,
    fontSize: fontSize,
    color: color,
    displayMode: displayMode,
  );

  @override
  void updateRenderObject(BuildContext context, _RenderMathBox renderObject) {
    renderObject
      ..latex = latex
      ..fontSize = fontSize
      ..color = color
      ..displayMode = displayMode;
  }
}

class _RenderMathBox extends RenderBox {
  _RenderMathBox({
    required this._latex,
    required this._fontSize,
    required this._color,
    required this._displayMode,
  });

  String _latex;
  double _fontSize;
  Color _color;
  bool _displayMode;
  MathBoxLayout? _layout;
  double? _cachedMaxW;

  set latex(String v) {
    if (_latex == v) return;
    _latex = v;
    _invalidate();
  }

  set fontSize(double v) {
    if (_fontSize == v) return;
    _fontSize = v;
    _invalidate();
  }

  set color(Color v) {
    if (_color == v) return;
    _color = v;
    _invalidate();
  }

  set displayMode(bool v) {
    if (_displayMode == v) return;
    _displayMode = v;
    _invalidate();
  }

  void _invalidate() {
    _layout?.dispose();
    _layout = null;
    _cachedMaxW = null;
    markNeedsLayout();
  }

  MathBoxLayout _ensureLayout(double? maxW) {
    if (_layout != null && _cachedMaxW == maxW) return _layout!;
    _layout?.dispose();
    final built = layoutMathBox(
      _latex,
      fontSize: _fontSize,
      color: _color,
      maxWidth: maxW,
      displayMode: _displayMode,
    );
    _layout = built;
    _cachedMaxW = maxW;
    return built;
  }

  @override
  void performLayout() {
    final maxW = constraints.maxWidth.isFinite ? constraints.maxWidth : null;
    final box = _ensureLayout(maxW);
    size = constraints.constrain(box.size);
  }

  @override
  double? computeDistanceToActualBaseline(TextBaseline baseline) {
    final b = _layout?.baseline;
    if (b == null || !b.isFinite || b < 0) return size.height * 0.78;
    return b;
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final box = _layout;
    if (box == null) return;
    box.paint(
      context.canvas,
      Offset(
        offset.dx + math.max(0.0, (size.width - box.width) * 0.5),
        offset.dy + math.max(0.0, (size.height - box.height) * 0.5),
      ),
    );
  }

  @override
  void dispose() {
    _layout?.dispose();
    _layout = null;
    super.dispose();
  }
}
