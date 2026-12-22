import 'dart:collection';
import 'dart:math' as math;

import 'package:flutter/material.dart';

import 'math_text.dart';

// =============================================================================
// Lightweight Native 2D TeX Box Layout Engine (Zero External Dependencies)
// Supports: \frac, \sqrt[n]{x}, \sum/\prod/\int/\lim with stacked limits,
// true superscript/subscript boxes, matrices (\begin{pmatrix/bmatrix/vmatrix}),
// and Greek/operator symbols — shared across Canvas, Memos, and PDF Export.
// =============================================================================

const int _kMaxMathDepth = 10;
const int _kMaxMathAstCache = 64;
final LinkedHashMap<String, _MathNode> _mathAstCache = LinkedHashMap();

_MathNode _parseMathCached(String latex) {
  final hit = _mathAstCache.remove(latex);
  if (hit != null) {
    _mathAstCache[latex] = hit;
    return hit;
  }
  final parsed = _MathParser(latex).parse();
  _mathAstCache[latex] = parsed;
  while (_mathAstCache.length > _kMaxMathAstCache) {
    _mathAstCache.remove(_mathAstCache.keys.first);
  }
  return parsed;
}

sealed class _MathNode {
  const _MathNode();
}

final class _TextNode extends _MathNode {
  const _TextNode(this.text, {this.italic = false, this.bold = false});
  final String text;
  final bool italic;
  final bool bold;
}

final class _RowNode extends _MathNode {
  const _RowNode(this.children);
  final List<_MathNode> children;
}

final class _FracNode extends _MathNode {
  const _FracNode(this.numerator, this.denominator);
  final _MathNode numerator;
  final _MathNode denominator;
}

final class _SqrtNode extends _MathNode {
  const _SqrtNode(this.radicand, {this.index});
  final _MathNode radicand;
  final _MathNode? index;
}

final class _ScriptNode extends _MathNode {
  const _ScriptNode(this.base, {this.sup, this.sub});
  final _MathNode base;
  final _MathNode? sup;
  final _MathNode? sub;
}

final class _BigOpNode extends _MathNode {
  const _BigOpNode(this.symbol, {this.upper, this.lower});
  final String symbol;
  final _MathNode? upper;
  final _MathNode? lower;
}

final class _MatrixNode extends _MathNode {
  const _MatrixNode(this.rows, {this.leftDelim = '', this.rightDelim = ''});
  final List<List<_MathNode>> rows;
  final String leftDelim;
  final String rightDelim;
}

class _MathParser {
  _MathParser(this.input);
  final String input;
  int pos = 0;

  bool get atEnd => pos >= input.length;

  void _skipSpaces() {
    while (!atEnd && (input[pos] == ' ' || input[pos] == '\t' || input[pos] == '\n' || input[pos] == '\r')) {
      pos++;
    }
  }

  _MathNode parse({int depth = 0, String? stopAt}) {
    if (depth > _kMaxMathDepth) {
      return _TextNode(renderLatexToUnicode(input.substring(pos)));
    }
    final nodes = <_MathNode>[];
    while (!atEnd) {
      if (stopAt != null && input.startsWith(stopAt, pos)) {
        break;
      }
      final ch = input[pos];
      if (ch == '}') break;
      if (ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r') {
        pos++;
        continue;
      }
      if (ch == '^' || ch == '_') {
        final base = nodes.isNotEmpty ? nodes.removeLast() : const _TextNode('');
        nodes.add(_parseScripts(base, depth));
        continue;
      }
      var atom = _parseAtom(depth);
      _skipSpaces();
      if (!atEnd && (input[pos] == '^' || input[pos] == '_')) {
        atom = _parseScripts(atom, depth);
      }
      nodes.add(atom);
    }
    if (nodes.isEmpty) return const _TextNode('');
    if (nodes.length == 1) return nodes.first;
    return _RowNode(nodes);
  }

  _MathNode _parseScripts(_MathNode base, int depth) {
    _MathNode? sup;
    _MathNode? sub;
    while (!atEnd && (input[pos] == '^' || input[pos] == '_')) {
      final isSup = input[pos] == '^';
      pos++;
      _skipSpaces();
      final arg = _parseGroupOrSingle(depth + 1);
      if (isSup) {
        sup = arg;
      } else {
        sub = arg;
      }
      _skipSpaces();
    }
    if (base is _BigOpNode) {
      return _BigOpNode(
        base.symbol,
        upper: sup ?? base.upper,
        lower: sub ?? base.lower,
      );
    }
    return _ScriptNode(base, sup: sup, sub: sub);
  }

  _MathNode _parseGroupOrSingle(int depth) {
    _skipSpaces();
    if (atEnd) return const _TextNode('');
    if (input[pos] == '{') {
      pos++;
      final inner = parse(depth: depth + 1);
      if (!atEnd && input[pos] == '}') pos++;
      return inner;
    }
    return _parseAtom(depth + 1);
  }

  String _readBracketGroup() {
    _skipSpaces();
    if (atEnd || input[pos] != '[') return '';
    pos++;
    final start = pos;
    var depth = 1;
    while (!atEnd && depth > 0) {
      if (input[pos] == '[') depth++;
      if (input[pos] == ']') depth--;
      if (depth > 0) pos++;
    }
    final content = input.substring(start, pos);
    if (!atEnd && input[pos] == ']') pos++;
    return content;
  }

  String _readRawBraceString() {
    _skipSpaces();
    if (atEnd || input[pos] != '{') return '';
    pos++;
    final start = pos;
    var depth = 1;
    while (!atEnd && depth > 0) {
      if (input[pos] == '{') depth++;
      if (input[pos] == '}') depth--;
      if (depth > 0) pos++;
    }
    final content = input.substring(start, pos);
    if (!atEnd && input[pos] == '}') pos++;
    return content;
  }

  _MathNode _parseAtom(int depth) {
    _skipSpaces();
    if (atEnd) return const _TextNode('');
    final ch = input[pos];
    if (ch == '{') {
      pos++;
      final inner = parse(depth: depth + 1);
      if (!atEnd && input[pos] == '}') pos++;
      return inner;
    }
    if (ch == r'\') {
      pos++;
      if (atEnd) return const _TextNode(r'\');
      final cmdStart = pos;
      if (_isAsciiLetter(input[pos])) {
        while (!atEnd && _isAsciiLetter(input[pos])) {
          pos++;
        }
      } else {
        pos++;
      }
      final cmd = input.substring(cmdStart, pos);
      switch (cmd) {
        case 'frac':
        case 'dfrac':
        case 'tfrac':
          final num = _parseGroupOrSingle(depth + 1);
          final den = _parseGroupOrSingle(depth + 1);
          return _FracNode(num, den);
        case 'sqrt':
          _MathNode? idx;
          _skipSpaces();
          if (!atEnd && input[pos] == '[') {
            final idxRaw = _readBracketGroup();
            idx = _MathParser(idxRaw).parse(depth: depth + 1);
          }
          final body = _parseGroupOrSingle(depth + 1);
          return _SqrtNode(body, index: idx);
        case 'sum':
          return const _BigOpNode('∑');
        case 'prod':
          return const _BigOpNode('∏');
        case 'int':
          return const _BigOpNode('∫');
        case 'iint':
          return const _BigOpNode('∬');
        case 'oint':
          return const _BigOpNode('∮');
        case 'lim':
          return const _BigOpNode('lim');
        case 'begin':
          return _parseEnvironment(depth + 1);
        case 'text':
        case 'mathrm':
        case 'operatorname':
          final raw = _readRawBraceString();
          return _TextNode(raw, italic: false);
        case 'mathbf':
        case 'boldsymbol':
          final raw = _readRawBraceString();
          return _TextNode(renderLatexToUnicode(raw), bold: true);
        case 'left':
        case 'right':
          _skipSpaces();
          if (!atEnd) {
            final d = input[pos];
            if (d == '.') {
              pos++;
              return const _TextNode('');
            }
            if (d == r'\') {
              return _parseAtom(depth + 1);
            }
            pos++;
            return _TextNode(d);
          }
          return const _TextNode('');
        case ',':
        case ';':
        case ':':
        case 'quad':
          return const _TextNode(' ');
        case 'qquad':
          return const _TextNode('  ');
        case '!':
          return const _TextNode('');
        case '{':
          return const _TextNode('{');
        case '}':
          return const _TextNode('}');
        case '%':
          return const _TextNode('%');
        case ' ':
          return const _TextNode(' ');
        default:
          final unicode = renderLatexToUnicode('\\$cmd');
          final isBinaryOp = const {
            '+', '-', '=', '±', '∓', '×', '·', '÷', '≤', '≥', '≠', '≈', '≡',
            '→', '←', '↔', '⇒', '⇐', '⇔', '∈', '∉', '⊂', '⊆', '∪', '∩',
          }.contains(unicode);
          return _TextNode(isBinaryOp ? ' $unicode ' : unicode);
      }
    }
    // Operators get gentle breathing room; digits & ASCII letters cluster cleanly.
    if (ch == '+' || ch == '-' || ch == '=' || ch == '<' || ch == '>') {
      pos++;
      return _TextNode(' $ch ');
    }
    if (ch == ',' || ch == ';') {
      pos++;
      return _TextNode('$ch ');
    }
    if (_isAsciiDigit(ch)) {
      final start = pos;
      while (!atEnd && (_isAsciiDigit(input[pos]) || input[pos] == '.')) {
        pos++;
      }
      return _TextNode(input.substring(start, pos));
    }
    if (_isAsciiLetter(ch)) {
      pos++;
      return _TextNode(ch, italic: true);
    }
    pos++;
    return _TextNode(ch);
  }

  _MathNode _parseEnvironment(int depth) {
    final env = _readRawBraceString().trim();
    final endTag = '\\end{$env}';
    final endIdx = input.indexOf(endTag, pos);
    final body = endIdx >= 0
        ? input.substring(pos, endIdx)
        : input.substring(pos);
    pos = endIdx >= 0 ? endIdx + endTag.length : input.length;

    final (leftD, rightD) = switch (env) {
      'pmatrix' => ('(', ')'),
      'bmatrix' => ('[', ']'),
      'Bmatrix' => ('{', '}'),
      'vmatrix' => ('|', '|'),
      'Vmatrix' => ('‖', '‖'),
      'cases' => ('{', ''),
      _ => ('', ''),
    };
    final rawRows = body.split(r'\\');
    final rows = <List<_MathNode>>[];
    for (final rawRow in rawRows) {
      if (rawRow.trim().isEmpty && rows.isNotEmpty) continue;
      final cols = rawRow.split('&');
      rows.add([
        for (final col in cols)
          _MathParser(col.trim()).parse(depth: depth + 1),
      ]);
    }
    if (rows.isEmpty) return const _TextNode('');
    return _MatrixNode(rows, leftDelim: leftD, rightDelim: rightD);
  }

  static bool _isAsciiLetter(String ch) {
    final c = ch.codeUnitAt(0);
    return (c >= 65 && c <= 90) || (c >= 97 && c <= 122);
  }

  static bool _isAsciiDigit(String ch) {
    final c = ch.codeUnitAt(0);
    return c >= 48 && c <= 57;
  }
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
}) {
  final root = _parseMathCached(latex.trim());
  final raw = _layoutNode(root, fontSize: fontSize, color: color, depth: 0);
  if (maxWidth != null && maxWidth > 1 && raw.width > maxWidth) {
    final scale = (maxWidth / raw.width).clamp(0.45, 1.0);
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

MathBoxLayout _layoutNode(
  _MathNode node, {
  required double fontSize,
  required Color color,
  required int depth,
}) {
  final effectiveSize = math.max(8.5, fontSize);
  switch (node) {
    case _TextNode():
      final tp = TextPainter(
        text: TextSpan(
          text: node.text.isEmpty ? ' ' : node.text,
          style: TextStyle(
            color: color,
            fontSize: effectiveSize,
            fontFamily: 'serif',
            fontStyle: node.italic ? FontStyle.italic : FontStyle.normal,
            fontWeight: node.bold ? FontWeight.w700 : FontWeight.w400,
            height: 1.15,
          ),
        ),
        textDirection: TextDirection.ltr,
        maxLines: 1,
      )..layout();
      final base = tp.computeDistanceToActualBaseline(TextBaseline.alphabetic);
      return MathBoxLayout._(
        width: node.text.isEmpty ? 0 : tp.width,
        height: tp.height,
        baseline: base.isFinite && base > 0 ? base : tp.height * 0.78,
        paintFn: (canvas, origin) {
          if (node.text.isNotEmpty) tp.paint(canvas, origin);
        },
        disposeFn: tp.dispose,
      );

    case _RowNode():
      final boxes = [
        for (final child in node.children)
          _layoutNode(child, fontSize: effectiveSize, color: color, depth: depth + 1),
      ];
      var maxAscent = 0.0;
      var maxDescent = 0.0;
      var totalW = 0.0;
      for (final b in boxes) {
        maxAscent = math.max(maxAscent, b.baseline);
        maxDescent = math.max(maxDescent, b.height - b.baseline);
        totalW += b.width;
      }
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

    case _FracNode():
      final childSize = effectiveSize * 0.82;
      final numBox = _layoutNode(
        node.numerator,
        fontSize: childSize,
        color: color,
        depth: depth + 1,
      );
      final denBox = _layoutNode(
        node.denominator,
        fontSize: childSize,
        color: color,
        depth: depth + 1,
      );
      final padX = effectiveSize * 0.18;
      final barGap = math.max(2.0, effectiveSize * 0.14);
      final barThickness = math.max(1.0, effectiveSize * 0.065);
      final barW = math.max(numBox.width, denBox.width) + padX * 2;
      final totalW = barW + padX;
      final barY = numBox.height + barGap;
      final totalH = barY + barThickness + barGap + denBox.height;
      // Align fraction bar with the math axis (~32% above alphabetic baseline).
      final axisShift = effectiveSize * 0.30;
      final baseline = barY + barThickness * 0.5 + axisShift;
      return MathBoxLayout._(
        width: totalW,
        height: totalH,
        baseline: baseline,
        paintFn: (canvas, origin) {
          final barLeft = origin.dx + padX * 0.5;
          numBox.paint(
            canvas,
            Offset(barLeft + (barW - numBox.width) * 0.5, origin.dy),
          );
          canvas.drawRect(
            Rect.fromLTWH(barLeft, origin.dy + barY, barW, barThickness),
            Paint()..color = color,
          );
          denBox.paint(
            canvas,
            Offset(
              barLeft + (barW - denBox.width) * 0.5,
              origin.dy + barY + barThickness + barGap,
            ),
          );
        },
        disposeFn: () {
          numBox.dispose();
          denBox.dispose();
        },
      );

    case _SqrtNode():
      final bodyBox = _layoutNode(
        node.radicand,
        fontSize: effectiveSize,
        color: color,
        depth: depth + 1,
      );
      final idxBox = node.index != null
          ? _layoutNode(
              node.index!,
              fontSize: effectiveSize * 0.58,
              color: color,
              depth: depth + 1,
            )
          : null;
      final strokeW = math.max(1.0, effectiveSize * 0.065);
      final topPad = math.max(2.5, effectiveSize * 0.16);
      final hookW = math.max(9.0, effectiveSize * 0.55);
      final leftExtra = idxBox != null
          ? math.max(0.0, idxBox.width - hookW * 0.35)
          : 0.0;
      final padRight = effectiveSize * 0.14;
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
              Offset(
                origin.dx,
                math.max(origin.dy, midY - idxBox.height - 2.0),
              ),
            );
          }
          bodyBox.paint(canvas, Offset(radLeft + hookW, origin.dy + topPad));
        },
        disposeFn: () {
          bodyBox.dispose();
          idxBox?.dispose();
        },
      );

    case _ScriptNode():
      final baseBox = _layoutNode(
        node.base,
        fontSize: effectiveSize,
        color: color,
        depth: depth + 1,
      );
      final scriptSize = effectiveSize * 0.68;
      final supBox = node.sup != null
          ? _layoutNode(
              node.sup!,
              fontSize: scriptSize,
              color: color,
              depth: depth + 1,
            )
          : null;
      final subBox = node.sub != null
          ? _layoutNode(
              node.sub!,
              fontSize: scriptSize,
              color: color,
              depth: depth + 1,
            )
          : null;
      final supRise = effectiveSize * 0.42;
      final subDrop = effectiveSize * 0.24;
      final topOverflow = supBox != null
          ? math.max(0.0, supBox.height - (baseBox.baseline - supRise))
          : 0.0;
      final baseTop = topOverflow;
      final baseline = baseTop + baseBox.baseline;
      final supTop = supBox != null ? baseline - supRise - supBox.height * 0.65 : 0.0;
      final subTop = subBox != null ? baseline + subDrop - subBox.baseline * 0.6 : 0.0;
      var totalH = baseTop + baseBox.height;
      if (subBox != null) totalH = math.max(totalH, subTop + subBox.height);
      final scriptW = math.max(supBox?.width ?? 0.0, subBox?.width ?? 0.0);
      final totalW = baseBox.width + (scriptW > 0 ? scriptW + 1.0 : 0.0);
      return MathBoxLayout._(
        width: totalW,
        height: totalH,
        baseline: baseline,
        paintFn: (canvas, origin) {
          baseBox.paint(canvas, Offset(origin.dx, origin.dy + baseTop));
          final sx = origin.dx + baseBox.width + 0.8;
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
        },
      );

    case _BigOpNode():
      final isWord = node.symbol.length > 1;
      final opSize = isWord ? effectiveSize * 1.05 : effectiveSize * 1.65;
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
      final limitSize = effectiveSize * 0.66;
      final upperBox = node.upper != null
          ? _layoutNode(
              node.upper!,
              fontSize: limitSize,
              color: color,
              depth: depth + 1,
            )
          : null;
      final lowerBox = node.lower != null
          ? _layoutNode(
              node.lower!,
              fontSize: limitSize,
              color: color,
              depth: depth + 1,
            )
          : null;
      const vGap = 1.5;
      final colW = math.max(
        opTp.width,
        math.max(upperBox?.width ?? 0.0, lowerBox?.width ?? 0.0),
      );
      final opTop = upperBox != null ? upperBox.height + vGap : 0.0;
      final lowerTop = opTop + opTp.height + (lowerBox != null ? vGap : 0.0);
      final totalH = lowerTop + (lowerBox?.height ?? 0.0);
      final baseline = opTop + opTp.height * 0.62;
      final totalW = colW + effectiveSize * 0.24;
      return MathBoxLayout._(
        width: totalW,
        height: totalH,
        baseline: baseline,
        paintFn: (canvas, origin) {
          final cx = origin.dx + totalW * 0.5;
          if (upperBox != null) {
            upperBox.paint(
              canvas,
              Offset(cx - upperBox.width * 0.5, origin.dy),
            );
          }
          opTp.paint(canvas, Offset(cx - opTp.width * 0.5, origin.dy + opTop));
          if (lowerBox != null) {
            lowerBox.paint(
              canvas,
              Offset(cx - lowerBox.width * 0.5, origin.dy + lowerTop),
            );
          }
        },
        disposeFn: () {
          opTp.dispose();
          upperBox?.dispose();
          lowerBox?.dispose();
        },
      );

    case _MatrixNode():
      final cellSize = effectiveSize * 0.90;
      final laidRows = <List<MathBoxLayout>>[
        for (final row in node.rows)
          [
            for (final cell in row)
              _layoutNode(cell, fontSize: cellSize, color: color, depth: depth + 1),
          ],
      ];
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
      final colGap = effectiveSize * 0.65;
      final rowGap = effectiveSize * 0.30;
      final innerW = colWidths.fold<double>(0.0, (a, b) => a + b) +
          math.max(0, colCount - 1) * colGap;
      final innerH = rowHeights.fold<double>(0.0, (a, b) => a + b) +
          math.max(0, laidRows.length - 1) * rowGap;
      final delimW = (node.leftDelim.isNotEmpty || node.rightDelim.isNotEmpty)
          ? math.max(8.0, effectiveSize * 0.52)
          : 0.0;
      final totalW = innerW + delimW * 2 + 4.0;
      final totalH = math.max(effectiveSize, innerH + 6.0);
      final baseline = totalH * 0.5 + effectiveSize * 0.30;
      final strokeW = math.max(1.1, effectiveSize * 0.07);
      return MathBoxLayout._(
        width: totalW,
        height: totalH,
        baseline: baseline,
        paintFn: (canvas, origin) {
          final delimPaint = Paint()
            ..color = color
            ..style = PaintingStyle.stroke
            ..strokeWidth = strokeW
            ..strokeCap = StrokeCap.round;
          void drawDelim(String d, double x, bool isLeft) {
            if (d.isEmpty) return;
            final top = origin.dy + 2.0;
            final bottom = origin.dy + totalH - 2.0;
            final midY = (top + bottom) * 0.5;
            if (d == '[' || d == ']') {
              final tick = delimW * 0.45 * (isLeft ? 1 : -1);
              final bx = isLeft ? x + delimW * 0.3 : x + delimW * 0.7;
              final p = Path()
                ..moveTo(bx + tick, top)
                ..lineTo(bx, top)
                ..lineTo(bx, bottom)
                ..lineTo(bx + tick, bottom);
              canvas.drawPath(p, delimPaint);
            } else if (d == '|' || d == '‖') {
              final bx = x + delimW * 0.5;
              canvas.drawLine(Offset(bx, top), Offset(bx, bottom), delimPaint);
              if (d == '‖') {
                canvas.drawLine(
                  Offset(bx + strokeW * 2.2, top),
                  Offset(bx + strokeW * 2.2, bottom),
                  delimPaint,
                );
              }
            } else {
              // Curved parenthesis / brace arc
              final bx = isLeft ? x + delimW * 0.75 : x + delimW * 0.25;
              final ctrlX = isLeft ? x + delimW * 0.1 : x + delimW * 0.9;
              final p = Path()
                ..moveTo(bx, top)
                ..quadraticBezierTo(ctrlX, midY, bx, bottom);
              canvas.drawPath(p, delimPaint);
            }
          }

          drawDelim(node.leftDelim, origin.dx + 1.0, true);
          drawDelim(node.rightDelim, origin.dx + totalW - delimW - 1.0, false);

          var y = origin.dy + 3.0;
          for (var r = 0; r < laidRows.length; r++) {
            var x = origin.dx + delimW + 2.0;
            for (var c = 0; c < laidRows[r].length; c++) {
              final cell = laidRows[r][c];
              cell.paint(
                canvas,
                Offset(
                  x + (colWidths[c] - cell.width) * 0.5,
                  y + (rowHeights[r] - cell.height) * 0.5,
                ),
              );
              x += colWidths[c] + colGap;
            }
            y += rowHeights[r] + rowGap;
          }
        },
        disposeFn: () {
          for (final row in laidRows) {
            for (final cell in row) {
              cell.dispose();
            }
          }
        },
      );
  }
}

/// Reusable Flutter widget for painting native 2D LaTeX boxes in Memos or dialogs.
class MathBoxWidget extends StatefulWidget {
  const MathBoxWidget({
    super.key,
    required this.latex,
    this.fontSize = 18.0,
    this.color,
  });

  final String latex;
  final double fontSize;
  final Color? color;

  @override
  State<MathBoxWidget> createState() => _MathBoxWidgetState();
}

class _MathBoxWidgetState extends State<MathBoxWidget> {
  MathBoxLayout? _layout;
  String? _latex;
  double? _fontSize;
  Color? _color;
  double? _maxWidth;

  MathBoxLayout _layoutFor(Color effectiveColor, double? maxW) {
    final existing = _layout;
    if (existing != null &&
        _latex == widget.latex &&
        _fontSize == widget.fontSize &&
        _color == effectiveColor &&
        _maxWidth == maxW) {
      return existing;
    }
    existing?.dispose();
    final built = layoutMathBox(
      widget.latex,
      fontSize: widget.fontSize,
      color: effectiveColor,
      maxWidth: maxW,
    );
    _layout = built;
    _latex = widget.latex;
    _fontSize = widget.fontSize;
    _color = effectiveColor;
    _maxWidth = maxW;
    return built;
  }

  @override
  void dispose() {
    _layout?.dispose();
    _layout = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final effectiveColor = widget.color ?? Theme.of(context).colorScheme.onSurface;
    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth.isFinite ? constraints.maxWidth : null;
        final layout = _layoutFor(effectiveColor, maxW);
        return CustomPaint(
          size: layout.size,
          painter: _MathBoxCustomPainter(layout: layout),
        );
      },
    );
  }
}

class _MathBoxCustomPainter extends CustomPainter {
  const _MathBoxCustomPainter({required this.layout});

  final MathBoxLayout layout;

  @override
  void paint(Canvas canvas, Size size) {
    layout.paint(
      canvas,
      Offset(
        math.max(0.0, (size.width - layout.width) * 0.5),
        math.max(0.0, (size.height - layout.height) * 0.5),
      ),
    );
  }

  @override
  bool shouldRepaint(covariant _MathBoxCustomPainter oldDelegate) =>
      !identical(oldDelegate.layout, layout);
}
