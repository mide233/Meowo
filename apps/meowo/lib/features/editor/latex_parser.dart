/// Comprehensive KaTeX-compatible recursive-descent LaTeX math parser producing
/// a strongly-typed [MathNode] AST with optional strict error diagnostics.
library;

import 'package:flutter/material.dart';

import 'latex_symbols.dart';

/// Exception thrown by [parseLatex] when `strict: true` encounters invalid TeX.
class LatexParseException implements Exception {
  const LatexParseException(this.message, {this.position = 0});
  final String message;
  final int position;

  @override
  String toString() => 'LatexParseException($position): $message';
}

/// Result returned by [parseLatexWithDiagnostics] for live editing previews.
class LatexParseResult {
  const LatexParseResult({required this.ast, this.error});
  final MathNode ast;
  final LatexParseException? error;
  bool get hasError => error != null;
}

enum MathDisplayStyle {
  display,
  text,
  script,
  scriptScript,
}

sealed class MathNode {
  const MathNode();
}

final class MathTextNode extends MathNode {
  const MathTextNode(
    this.text, {
    this.italic = false,
    this.bold = false,
    this.sans = false,
    this.mono = false,
    this.spacing = false,
  });
  final String text;
  final bool italic;
  final bool bold;
  final bool sans;
  final bool mono;
  final bool spacing;
}

final class MathRowNode extends MathNode {
  const MathRowNode(this.children);
  final List<MathNode> children;
}

final class MathFracNode extends MathNode {
  const MathFracNode(
    this.numerator,
    this.denominator, {
    this.hasBar = true,
    this.leftDelim = '',
    this.rightDelim = '',
    this.style,
    this.barThicknessPx,
  });
  final MathNode numerator;
  final MathNode denominator;
  final bool hasBar;
  final String leftDelim;
  final String rightDelim;
  final MathDisplayStyle? style;
  final double? barThicknessPx;
}

final class MathSqrtNode extends MathNode {
  const MathSqrtNode(this.radicand, {this.index});
  final MathNode radicand;
  final MathNode? index;
}

final class MathScriptNode extends MathNode {
  const MathScriptNode(
    this.base, {
    this.sup,
    this.sub,
    this.preSup,
    this.preSub,
  });
  final MathNode base;
  final MathNode? sup;
  final MathNode? sub;
  final MathNode? preSup;
  final MathNode? preSub;
}

final class MathBigOpNode extends MathNode {
  const MathBigOpNode(
    this.symbol, {
    this.upper,
    this.lower,
    this.isIntegral = false,
    this.forceLimits,
  });
  final String symbol;
  final MathNode? upper;
  final MathNode? lower;
  final bool isIntegral;
  /// `true` = `\limits`, `false` = `\nolimits`, `null` = display-mode default.
  final bool? forceLimits;
}

final class MathMatrixNode extends MathNode {
  const MathMatrixNode(
    this.rows, {
    this.leftDelim = '',
    this.rightDelim = '',
    this.colAligns = const [],
    this.vLines = const {},
    this.hLines = const {},
    this.isSmall = false,
    this.isAlign = false,
    this.rowTags = const {},
  });
  final List<List<MathNode>> rows;
  final String leftDelim;
  final String rightDelim;
  /// `'l'`, `'c'`, or `'r'` per column.
  final List<String> colAligns;
  /// Column indices (0..colCount) that have a vertical rule to their left.
  final Set<int> vLines;
  /// Row indices (0..rowCount) that have a horizontal rule above them.
  final Set<int> hLines;
  final bool isSmall;
  final bool isAlign;
  final Map<int, MathNode> rowTags;
}

final class MathDelimGroupNode extends MathNode {
  const MathDelimGroupNode(
    this.body, {
    required this.leftDelim,
    required this.rightDelim,
    this.fixedScale = 0.0,
  });
  final MathNode body;
  final String leftDelim;
  final String rightDelim;
  /// Non-zero for `\big`/`\Big`/`\bigg`/`\Bigg`.
  final double fixedScale;
}

final class MathAccentNode extends MathNode {
  const MathAccentNode(
    this.base, {
    required this.accent,
    this.isOver = true,
    this.isWide = false,
  });
  final MathNode base;
  final String accent;
  final bool isOver;
  final bool isWide;
}

final class MathOverUnderNode extends MathNode {
  const MathOverUnderNode(
    this.base, {
    this.over,
    this.under,
    this.braceOver = false,
    this.braceUnder = false,
    this.arrow,
  });
  final MathNode base;
  final MathNode? over;
  final MathNode? under;
  final bool braceOver;
  final bool braceUnder;
  final String? arrow;
}

final class MathStyleNode extends MathNode {
  const MathStyleNode(
    this.child, {
    this.scale = 1.0,
    this.displayStyle,
    this.italic,
    this.bold,
    this.mono,
    this.sans,
  });
  final MathNode child;
  final double scale;
  final MathDisplayStyle? displayStyle;
  final bool? italic;
  final bool? bold;
  final bool? mono;
  final bool? sans;
}

final class MathColorNode extends MathNode {
  const MathColorNode(
    this.child, {
    this.foreground,
    this.background,
    this.borderColor,
  });
  final MathNode child;
  final Color? foreground;
  final Color? background;
  final Color? borderColor;
}

final class MathPhantomNode extends MathNode {
  const MathPhantomNode(
    this.child, {
    this.hideWidth = false,
    this.hideHeight = false,
  });
  final MathNode child;
  final bool hideWidth;
  final bool hideHeight;
}

final class MathBoxedNode extends MathNode {
  const MathBoxedNode(this.child);
  final MathNode child;
}

final class MathCancelNode extends MathNode {
  const MathCancelNode(
    this.child, {
    this.slashUp = true,
    this.slashDown = false,
    this.strike = false,
  });
  final MathNode child;
  final bool slashUp;
  final bool slashDown;
  final bool strike;
}

final class MathSpaceNode extends MathNode {
  const MathSpaceNode(this.widthEm);
  final double widthEm;
}

final class MathRuleNode extends MathNode {
  const MathRuleNode({
    required this.widthPx,
    required this.heightPx,
    this.raisePx = 0.0,
  });
  final double widthPx;
  final double heightPx;
  final double raisePx;
}

final class MathSubstackNode extends MathNode {
  const MathSubstackNode(this.lines);
  final List<MathNode> lines;
}

final class MathRaiseNode extends MathNode {
  const MathRaiseNode(this.child, this.offsetPx);
  final MathNode child;
  final double offsetPx;
}

final class MathLapNode extends MathNode {
  const MathLapNode(this.child, {required this.align});
  final MathNode child;
  /// `'l'` (`\llap`), `'r'` (`\rlap`), `'c'` (`\clap`).
  final String align;
}

final class MathErrorNode extends MathNode {
  const MathErrorNode(this.raw, this.message);
  final String raw;
  final String message;
}

const int _kMaxDepth = 20;
const int _kMaxMacroExpansions = 1000;

/// Parses [latex] into a [MathNode] AST. When [strict] is `true`, throws
/// [LatexParseException] on invalid syntax (matching KaTeX strict error checks).
MathNode parseLatex(
  String latex, {
  bool strict = false,
  bool displayMode = true,
  Map<String, String>? macros,
}) {
  final parser = _LatexParser(
    latex,
    strict: strict,
    displayMode: displayMode,
    macros: macros,
  );
  final root = parser.parseDocument();
  return root;
}

/// Parses [latex] permissively for live preview while returning any strict
/// syntax diagnostic error alongside the best-effort AST.
LatexParseResult parseLatexWithDiagnostics(
  String latex, {
  bool displayMode = true,
  Map<String, String>? macros,
}) {
  LatexParseException? err;
  MathNode ast;
  try {
    ast = parseLatex(latex, strict: true, displayMode: displayMode, macros: macros);
  } on LatexParseException catch (e) {
    err = e;
    ast = parseLatex(latex, strict: false, displayMode: displayMode, macros: macros);
  }
  return LatexParseResult(ast: ast, error: err);
}

class _MacroDef {
  const _MacroDef(this.body, this.argCount);
  final String body;
  final int argCount;
}

class _LatexParser {
  _LatexParser(
    String rawInput, {
    required this.strict,
    required this.displayMode,
    Map<String, String>? macros,
  }) : input = _stripComments(rawInput, strict: strict) {
    if (macros != null) {
      for (final e in macros.entries) {
        final name = e.key.startsWith(r'\') ? e.key.substring(1) : e.key;
        _macroScopes.last[name] = _MacroDef(e.value, _inferArgCount(e.value));
      }
    }
  }

  final String input;
  final bool strict;
  final bool displayMode;
  int pos = 0;
  int _expansions = 0;
  int _envDepth = 0;
  int _topLevelTags = 0;
  final List<Map<String, _MacroDef>> _macroScopes = [{}];

  bool get atEnd => pos >= input.length;

  static int _inferArgCount(String body) {
    var maxArg = 0;
    for (var i = 0; i < body.length - 1; i++) {
      if (body[i] == '#') {
        final d = body.codeUnitAt(i + 1) - 0x30;
        if (d >= 1 && d <= 9 && d > maxArg) maxArg = d;
      }
    }
    return maxArg;
  }

  static String _stripComments(String s, {bool strict = false}) {
    if (!s.contains('%')) return s;
    final out = StringBuffer();
    var i = 0;
    while (i < s.length) {
      final ch = s[i];
      if (ch == r'\' && i + 1 < s.length) {
        out.write(ch);
        out.write(s[i + 1]);
        i += 2;
        continue;
      }
      if (ch == '%') {
        while (i < s.length && s[i] != '\n') {
          i++;
        }
        if (strict && i >= s.length) {
          throw LatexParseException(
            'Comment has no terminating newline',
            position: i,
          );
        }
        continue;
      }
      out.write(ch);
      i++;
    }
    return out.toString();
  }

  void _fail(String msg) {
    if (strict) {
      throw LatexParseException(msg, position: pos);
    }
  }

  _MacroDef? _lookupMacro(String name) {
    for (var i = _macroScopes.length - 1; i >= 0; i--) {
      final m = _macroScopes[i][name];
      if (m != null) return m;
    }
    return null;
  }

  void _skipSpaces() {
    while (!atEnd &&
        (input[pos] == ' ' ||
            input[pos] == '\t' ||
            input[pos] == '\n' ||
            input[pos] == '\r')) {
      pos++;
    }
  }

  MathNode parseDocument() {
    final node = _parseExpression(depth: 0, allowTopLevelClose: false);
    _skipSpaces();
    if (_macroScopes.length > 1) {
      _fail(r'Expected \endgroup');
    }
    if (!atEnd) {
      if (input[pos] == '}') {
        _fail("Unexpected '}'");
      } else {
        _fail("Unexpected token '${input[pos]}'");
      }
    }
    return node;
  }

  MathNode _parseExpression({
    required int depth,
    bool allowTopLevelClose = true,
    bool stopAtRight = false,
    bool stopAtMiddle = false,
    bool stopAtEnd = false,
    String? stopEnv,
  }) {
    if (depth > _kMaxDepth) {
      _fail('Maximum nesting depth exceeded');
      return MathErrorNode(input.substring(pos), 'Max depth');
    }

    final nodes = <MathNode>[];
    String? infixCmd;
    double? infixThickness;
    List<MathNode>? infixLeft;

    while (!atEnd) {
      _skipSpaces();
      if (atEnd) break;

      final ch = input[pos];
      if (ch == '}') {
        if (allowTopLevelClose) break;
        _fail("Unexpected '}'");
        pos++;
        continue;
      }

      if (ch == '&') {
        if (strict && stopEnv == null) {
          _fail("Unexpected '&' outside alignment environment");
        }
        break;
      }

      // Peek backslash control sequences that terminate groups/environments.
      if (ch == r'\') {
        final peek = _peekCommandName(pos + 1);
        if (stopAtRight && peek == 'right') break;
        if (stopAtMiddle && peek == 'middle') break;
        if (stopAtEnd && peek == 'end') break;
        if (peek == 'endgroup') {
          if (_macroScopes.length > 1) {
            _macroScopes.removeLast();
          } else {
            _fail(r'Unexpected \endgroup');
          }
          pos += 1 + peek.length;
          continue;
        }
        if (peek == 'begingroup') {
          _macroScopes.add({});
          pos += 1 + peek.length;
          final inner = _parseExpression(depth: depth + 1, allowTopLevelClose: false);
          nodes.add(inner);
          continue;
        }
        if (peek == 'right') {
          _fail(r'Extra \right');
          pos += 1 + peek.length;
          _readDelimiterToken();
          continue;
        }
        if (peek == 'middle') {
          _fail(r'Unexpected \middle outside \left...\right');
          pos += 1 + peek.length;
          _readDelimiterToken();
          continue;
        }
        // Infix fraction commands: \over, \choose, \atop, \above.
        if (peek == 'over' ||
            peek == 'choose' ||
            peek == 'atop' ||
            peek == 'above' ||
            peek == 'brace' ||
            peek == 'brack') {
          if (infixCmd != null) {
            _fail('Multiple infix commands in one group');
          }
          pos += 1 + peek.length;
          infixCmd = peek;
          if (peek == 'above') {
            final lenRaw = _readDimension();
            infixThickness = parseLatexLengthPx(lenRaw) ?? 1.0;
          }
          infixLeft = List<MathNode>.of(nodes);
          nodes.clear();
          continue;
        }
        // Macro definitions (`\def`, `\gdef`, `\newcommand`, `\renewcommand`, `\providecommand`).
        if (peek == 'def' ||
            peek == 'gdef' ||
            peek == 'newcommand' ||
            peek == 'renewcommand' ||
            peek == 'providecommand') {
          pos += 1 + peek.length;
          _parseMacroDef(peek);
          continue;
        }
        // `\limits` / `\nolimits` / `\displaylimits`
        if (peek == 'limits' || peek == 'nolimits' || peek == 'displaylimits') {
          pos += 1 + peek.length;
          if (nodes.isEmpty || nodes.last is! MathBigOpNode) {
            _fail('Limit controls must follow a math operator');
          } else {
            final prev = nodes.removeLast() as MathBigOpNode;
            nodes.add(
              MathBigOpNode(
                prev.symbol,
                upper: prev.upper,
                lower: prev.lower,
                isIntegral: prev.isIntegral,
                forceLimits: peek == 'limits'
                    ? true
                    : (peek == 'nolimits' ? false : null),
              ),
            );
          }
          continue;
        }
        // `\color` or named color switch (`\red`, `\blue`, ...) applies to remaining items.
        if (peek == 'color' || (kLatexColors.containsKey(peek) && peek != 'transparent')) {
          pos += 1 + peek.length;
          final isMacroColor = peek != 'color';
          final rawColor = isMacroColor ? peek : _readRawBraceArg();
          final col = parseLatexColor(rawColor);
          if (col == null) {
            _fail("Invalid color: '$rawColor'");
          }
          if (isMacroColor) {
            _skipSpaces();
            if (atEnd) {
              _fail("Expected argument after '\\$peek'");
            }
            nodes.add(MathColorNode(_parseGroupOrSingle(depth + 1), foreground: col));
            continue;
          }
          final rest = _parseExpression(
            depth: depth + 1,
            allowTopLevelClose: allowTopLevelClose,
            stopAtRight: stopAtRight,
            stopAtMiddle: stopAtMiddle,
            stopAtEnd: stopAtEnd,
            stopEnv: stopEnv,
          );
          nodes.add(MathColorNode(rest, foreground: col));
          break;
        }
        // Style switches (`\displaystyle`, `\textstyle`, `\scriptstyle`, `\scriptscriptstyle`).
        final styleSwitch = _parseStyleSwitch(peek);
        if (styleSwitch != null) {
          pos += 1 + peek.length;
          final rest = _parseExpression(
            depth: depth + 1,
            allowTopLevelClose: allowTopLevelClose,
            stopAtRight: stopAtRight,
            stopAtMiddle: stopAtMiddle,
            stopAtEnd: stopAtEnd,
            stopEnv: stopEnv,
          );
          nodes.add(
            MathStyleNode(
              rest,
              displayStyle: styleSwitch,
              scale: switch (styleSwitch) {
                MathDisplayStyle.display => 1.0,
                MathDisplayStyle.text => 0.92,
                MathDisplayStyle.script => 0.72,
                MathDisplayStyle.scriptScript => 0.56,
              },
            ),
          );
          break;
        }
        // Size switches (`\tiny`, `\small`, `\normalsize`, `\large`, `\Large`, `\LARGE`, `\huge`, `\Huge`).
        final sizeScale = _sizeSwitchScale(peek);
        if (sizeScale != null) {
          pos += 1 + peek.length;
          final rest = _parseExpression(
            depth: depth + 1,
            allowTopLevelClose: allowTopLevelClose,
            stopAtRight: stopAtRight,
            stopAtMiddle: stopAtMiddle,
            stopAtEnd: stopAtEnd,
            stopEnv: stopEnv,
          );
          nodes.add(MathStyleNode(rest, scale: sizeScale));
          break;
        }
      }

      if (ch == '^' || ch == '_') {
        final base = nodes.isNotEmpty ? nodes.removeLast() : const MathTextNode('');
        nodes.add(_parseScripts(base, depth));
        continue;
      }

      if (ch == "'") {
        // Shorthand for `^{\prime}` (multiple primes accumulate).
        final base = nodes.isNotEmpty ? nodes.removeLast() : const MathTextNode('');
        var primeCount = 0;
        while (!atEnd && input[pos] == "'") {
          primeCount++;
          pos++;
        }
        final primeNode = MathTextNode('′' * primeCount);
        if (base is MathScriptNode) {
          if (base.sup != null && strict) {
            _fail('Double superscript');
          }
          final mergedSup = base.sup == null
              ? primeNode
              : MathRowNode([base.sup!, primeNode]);
          nodes.add(MathScriptNode(base.base, sup: mergedSup, sub: base.sub));
        } else {
          nodes.add(MathScriptNode(base, sup: primeNode));
        }
        continue;
      }

      var atom = _parseAtom(depth);
      _skipSpaces();
      while (!atEnd && (input[pos] == '^' || input[pos] == '_' || input[pos] == "'")) {
        if (input[pos] == "'") {
          var primeCount = 0;
          while (!atEnd && input[pos] == "'") {
            primeCount++;
            pos++;
          }
          final primeNode = MathTextNode('′' * primeCount);
          if (atom is MathScriptNode) {
            if (atom.sup != null && strict) {
              _fail('Double superscript');
            }
            final mergedSup = atom.sup == null
                ? primeNode
                : MathRowNode([atom.sup!, primeNode]);
            atom = MathScriptNode(atom.base, sup: mergedSup, sub: atom.sub);
          } else {
            atom = MathScriptNode(atom, sup: primeNode);
          }
        } else {
          atom = _parseScripts(atom, depth);
        }
        _skipSpaces();
      }
      nodes.add(atom);
    }

    if (infixCmd != null) {
      final numNode = _collapse(infixLeft ?? const []);
      final denNode = _collapse(nodes);
      return switch (infixCmd) {
        'over' => MathFracNode(numNode, denNode),
        'atop' => MathFracNode(numNode, denNode, hasBar: false),
        'choose' => MathFracNode(
          numNode,
          denNode,
          hasBar: false,
          leftDelim: '(',
          rightDelim: ')',
        ),
        'brace' => MathFracNode(
          numNode,
          denNode,
          hasBar: false,
          leftDelim: '{',
          rightDelim: '}',
        ),
        'brack' => MathFracNode(
          numNode,
          denNode,
          hasBar: false,
          leftDelim: '[',
          rightDelim: ']',
        ),
        'above' => MathFracNode(
          numNode,
          denNode,
          barThicknessPx: infixThickness,
        ),
        _ => MathFracNode(numNode, denNode),
      };
    }
    return _collapse(nodes);
  }

  MathNode _collapse(List<MathNode> nodes) {
    if (nodes.isEmpty) return const MathTextNode('');
    if (nodes.length == 1) return nodes.first;
    return MathRowNode(nodes);
  }

  String _peekCommandName(int start) {
    if (start >= input.length) return '';
    if (!_isAsciiLetter(input[start])) return input[start];
    var i = start;
    while (i < input.length && _isAsciiLetter(input[i])) {
      i++;
    }
    return input.substring(start, i);
  }

  MathNode _parseScripts(MathNode base, int depth) {
    MathNode? sup;
    MathNode? sub;
    if (base is MathScriptNode) {
      sup = base.sup;
      sub = base.sub;
    } else if (base is MathBigOpNode) {
      sup = base.upper;
      sub = base.lower;
    }

    while (!atEnd && (input[pos] == '^' || input[pos] == '_')) {
      final isSup = input[pos] == '^';
      pos++;
      _skipSpaces();
      if (isSup && sup != null) {
        _fail('Double superscript');
      }
      if (!isSup && sub != null) {
        _fail('Double subscript');
      }
      if (atEnd) {
        _fail("Expected group after '${isSup ? '^' : '_'}'");
        break;
      }
      final arg = _parseGroupOrSingle(depth + 1, inScript: true);
      if (isSup) {
        sup = arg;
      } else {
        sub = arg;
      }
      _skipSpaces();
    }

    if (base is MathBigOpNode) {
      return MathBigOpNode(
        base.symbol,
        upper: sup,
        lower: sub,
        isIntegral: base.isIntegral,
        forceLimits: base.forceLimits,
      );
    }
    if (base is MathScriptNode) {
      return MathScriptNode(
        base.base,
        sup: sup,
        sub: sub,
        preSup: base.preSup,
        preSub: base.preSub,
      );
    }
    return MathScriptNode(base, sup: sup, sub: sub);
  }

  MathNode _parseGroupOrSingle(int depth, {bool inScript = false}) {
    _skipSpaces();
    if (atEnd) {
      _fail('Expected argument');
      return const MathTextNode('');
    }
    final ch = input[pos];
    if (ch == '^' || ch == '_') {
      _fail("Unexpected script operator '$ch' as argument");
      pos++;
      return const MathTextNode('');
    }
    if (ch == '{') {
      pos++;
      final inner = _parseExpression(depth: depth + 1);
      if (atEnd || input[pos] != '}') {
        _fail("Expected '}'");
      } else {
        pos++;
      }
      return inner;
    }
    // In TeX, an unbraced digit argument consumes exactly ONE digit
    // (so `\frac12` parses as `\frac{1}{2}`, not `\frac{12}{}`).
    if (_isAsciiDigit(ch)) {
      pos++;
      return MathTextNode(ch);
    }
    if (inScript && ch == r'\') {
      final peek = _peekCommandName(pos + 1);
      if (strict && peek == 'sqrt') {
        _fail(r"Got function '\sqrt' with no arguments");
      }
    }
    return _parseAtom(depth + 1);
  }

  String _readRawBraceArg({bool required = true}) {
    _skipSpaces();
    if (atEnd) {
      if (required) _fail('Expected {argument}');
      return '';
    }
    if (input[pos] != '{') {
      if (required) {
        if (input[pos] == r'\') {
          final start = pos;
          pos++;
          final cmd = _peekCommandName(pos);
          pos += cmd.length;
          return input.substring(start, pos);
        }
        return input[pos++];
      }
      return '';
    }
    pos++;
    final start = pos;
    var depth = 1;
    while (!atEnd && depth > 0) {
      if (input[pos] == r'\' && pos + 1 < input.length) {
        pos += 2;
        continue;
      }
      if (input[pos] == '{') depth++;
      if (input[pos] == '}') depth--;
      if (depth > 0) pos++;
    }
    if (depth > 0) {
      _fail("Expected '}'");
    }
    final content = input.substring(start, pos);
    if (!atEnd && input[pos] == '}') pos++;
    return content;
  }

  String? _readOptionalBracketArg() {
    _skipSpaces();
    if (atEnd || input[pos] != '[') return null;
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

  String _readDelimiterToken() {
    _skipSpaces();
    if (atEnd) {
      _fail('Expected delimiter');
      return '';
    }
    if (input[pos] == r'\') {
      pos++;
      final name = _peekCommandName(pos);
      pos += name.length;
      return '\\$name';
    }
    return input[pos++];
  }

  String _readDimension() {
    _skipSpaces();
    final start = pos;
    while (!atEnd &&
        (input[pos] == '+' ||
            input[pos] == '-' ||
            input[pos] == '.' ||
            _isAsciiDigit(input[pos]) ||
            input[pos] == ' ')) {
      pos++;
    }
    while (!atEnd && _isAsciiLetter(input[pos])) {
      pos++;
    }
    return input.substring(start, pos).trim();
  }

  void _parseMacroDef(String kind) {
    _skipSpaces();
    String name;
    var argCount = 0;
    if (kind == 'def' || kind == 'gdef') {
      if (atEnd || input[pos] != r'\') {
        _fail(r'Expected macro name after \def');
        return;
      }
      pos++;
      name = _peekCommandName(pos);
      pos += name.length;
      final seenArgs = <int>[];
      while (!atEnd && input[pos] != '{') {
        if (input[pos] == ' ' || input[pos] == '\t' || input[pos] == '\n') {
          pos++;
          continue;
        }
        if (input[pos] == '#' && pos + 1 < input.length) {
          final nextCh = input[pos + 1];
          final d = nextCh.codeUnitAt(0) - 0x30;
          if (d < 1 || d > 9) {
            _fail("Invalid macro parameter '#$nextCh'");
            pos += 2;
            continue;
          }
          if (d != seenArgs.length + 1) {
            _fail('Macro parameters must be sequential starting at #1');
          }
          seenArgs.add(d);
          if (d > argCount) argCount = d;
          pos += 2;
        } else {
          // Delimited macro parameter syntax is unsupported in strict KaTeX.
          _fail("Unsupported macro parameter token '${input[pos]}'");
          pos++;
        }
      }
    } else {
      final rawName = _readRawBraceArg();
      name = rawName.startsWith(r'\')
          ? rawName.substring(1).trim()
          : rawName.trim();
      final optArgs = _readOptionalBracketArg();
      if (optArgs != null) {
        final parsed = int.tryParse(optArgs.trim());
        if (parsed == null || parsed < 0 || parsed > 9) {
          _fail("Invalid argument count '[$optArgs]' in \\$kind");
          argCount = 0;
        } else {
          argCount = parsed;
        }
      }
      if (strict && name.isNotEmpty) {
        final exists = _isKnownBuiltinCommand(name) || _lookupMacro(name) != null;
        if (kind == 'newcommand' && exists) {
          _fail("Attempting to redefine '$name' with \\newcommand");
        } else if (kind == 'renewcommand' && !exists) {
          _fail("Cannot redefine undefined command '$name'");
        }
      }
    }
    final body = _readRawBraceArg();
    if (name.isEmpty) return;
    if (kind == 'gdef') {
      _macroScopes.first[name] = _MacroDef(body, argCount);
    } else if (kind == 'providecommand' && _lookupMacro(name) != null) {
      return;
    } else {
      _macroScopes.last[name] = _MacroDef(body, argCount);
    }
  }

  static bool _isKnownBuiltinCommand(String name) =>
      kLatexSymbols.containsKey(name) ||
      kBigOpCommands.contains(name) ||
      kLatexColors.containsKey(name) ||
      const {
        'bar', 'frac', 'dfrac', 'tfrac', 'cfrac', 'sqrt', 'binom', 'dbinom',
        'tbinom', 'genfrac', 'text', 'textbf', 'textit', 'textrm', 'textsf',
        'texttt', 'textup', 'textnormal', 'mathrm', 'mathbf', 'mathit',
        'mathsf', 'mathtt', 'mathbb', 'mathcal', 'mathscr', 'mathfrak',
        'limits', 'nolimits', 'displaylimits', 'left', 'right', 'middle',
        'begin', 'end', 'over', 'choose', 'atop', 'above', 'color', 'textcolor',
        'colorbox', 'fcolorbox', 'boxed', 'fbox', 'hbox', 'mbox', 'raisebox',
        'rlap', 'llap', 'clap', 'mathrlap', 'mathllap', 'mathclap', 'rule',
        'tag', 'newline', 'reflectbox', 'mathreflectbox', 'sout', 'cancel',
        'bcancel', 'xcancel', 'hat', 'widehat', 'tilde', 'widetilde', 'vec',
        'overline', 'underline', 'underbar', 'overbrace', 'underbrace',
        'overset', 'underset', 'stackrel', 'operatorname', 'def', 'gdef',
        'newcommand', 'renewcommand', 'providecommand', 'begingroup',
        'endgroup', 'char', 'unicode', 'href', 'url', 'verb', 'kern', 'mkern',
        'hspace', 'phantom', 'hphantom', 'vphantom', 'smash', 'vcenter',
        'angl', 'phase', 'pmb', 'mathnormal', 'widecheck', 'substack',
        'prescript', 'mathchoice', 'textdollar',
      }.contains(name);

  MathNode _expandMacro(_MacroDef def, int depth) {
    if (++_expansions > _kMaxMacroExpansions) {
      _fail('Too many macro expansions');
      return const MathErrorNode('', 'Macro expansion limit');
    }
    final args = <String>[];
    for (var i = 0; i < def.argCount; i++) {
      args.add(_readRawBraceArg());
    }
    var expanded = def.body;
    for (var i = 0; i < args.length; i++) {
      expanded = expanded.replaceAll('#${i + 1}', args[i]);
    }
    final sub = _LatexParser(
      expanded,
      strict: strict,
      displayMode: displayMode,
    );
    sub._expansions = _expansions;
    sub._macroScopes
      ..clear()
      ..addAll(_macroScopes);
    final result = sub._parseExpression(depth: depth + 1, allowTopLevelClose: false);
    _expansions = sub._expansions;
    return result;
  }

  MathNode _parseAtom(int depth) {
    _skipSpaces();
    if (atEnd) return const MathTextNode('');
    final ch = input[pos];

    if (ch == '{') {
      pos++;
      final inner = _parseExpression(depth: depth + 1);
      if (atEnd || input[pos] != '}') {
        _fail("Expected '}'");
      } else {
        pos++;
      }
      return inner;
    }

    if (ch == r'\') {
      pos++;
      if (atEnd) {
        _fail('Unexpected trailing backslash');
        return const MathTextNode(r'\');
      }
      final cmd = _peekCommandName(pos);
      pos += cmd.length;

      // User/local macro expansion takes priority.
      final macro = _lookupMacro(cmd);
      if (macro != null) {
        return _expandMacro(macro, depth);
      }

      switch (cmd) {
        // Fractions & binomials
        case 'frac':
        case 'dfrac':
        case 'tfrac':
        case 'cfrac':
          final num = _parseGroupOrSingle(depth + 1);
          final den = _parseGroupOrSingle(depth + 1);
          final st = cmd == 'dfrac' || cmd == 'cfrac'
              ? MathDisplayStyle.display
              : (cmd == 'tfrac' ? MathDisplayStyle.text : null);
          return MathFracNode(num, den, style: st);
        case 'binom':
        case 'dbinom':
        case 'tbinom':
          final num = _parseGroupOrSingle(depth + 1);
          final den = _parseGroupOrSingle(depth + 1);
          return MathFracNode(
            num,
            den,
            hasBar: false,
            leftDelim: '(',
            rightDelim: ')',
            style: cmd == 'dbinom'
                ? MathDisplayStyle.display
                : (cmd == 'tbinom' ? MathDisplayStyle.text : null),
          );
        case 'genfrac':
          final ld = resolveDelimiterGlyph(_readRawBraceArg());
          final rd = resolveDelimiterGlyph(_readRawBraceArg());
          final barRaw = _readRawBraceArg().trim();
          final barPx = barRaw.isEmpty
              ? null
              : (parseLatexLengthPx(barRaw) ?? 0.0);
          final _ = _readRawBraceArg(); // style index 0..3
          final num = _parseGroupOrSingle(depth + 1);
          final den = _parseGroupOrSingle(depth + 1);
          return MathFracNode(
            num,
            den,
            hasBar: barPx == null || barPx > 0,
            barThicknessPx: barPx != null && barPx > 0 ? barPx : null,
            leftDelim: ld,
            rightDelim: rd,
          );

        // Roots
        case 'sqrt':
          MathNode? idx;
          final rawIdx = _readOptionalBracketArg();
          if (rawIdx != null) {
            idx = _LatexParser(
              rawIdx,
              strict: strict,
              displayMode: displayMode,
            )._parseExpression(depth: depth + 1, allowTopLevelClose: false);
          }
          final body = _parseGroupOrSingle(depth + 1);
          return MathSqrtNode(body, index: idx);

        // Left / right extensible delimiters
        case 'left':
          final leftTok = _readDelimiterToken();
          final leftGlyph = resolveDelimiterGlyph(leftTok);
          final innerParts = <MathNode>[];
          var closed = false;
          while (!atEnd) {
            final part = _parseExpression(
              depth: depth + 1,
              allowTopLevelClose: false,
              stopAtRight: true,
              stopAtMiddle: true,
            );
            innerParts.add(part);
            _skipSpaces();
            if (!atEnd && input[pos] == r'\') {
              final nextCmd = _peekCommandName(pos + 1);
              if (nextCmd == 'middle') {
                pos += 1 + nextCmd.length;
                final midGlyph = resolveDelimiterGlyph(_readDelimiterToken());
                innerParts.add(MathTextNode(midGlyph.isEmpty ? '|' : midGlyph));
                continue;
              }
              if (nextCmd == 'right') {
                pos += 1 + nextCmd.length;
                final rightGlyph = resolveDelimiterGlyph(_readDelimiterToken());
                closed = true;
                return MathDelimGroupNode(
                  _collapse(innerParts),
                  leftDelim: leftGlyph,
                  rightDelim: rightGlyph,
                );
              }
            }
            break;
          }
          if (!closed) {
            _fail(r'Missing \right');
          }
          return MathDelimGroupNode(
            _collapse(innerParts),
            leftDelim: leftGlyph,
            rightDelim: '',
          );

        // Manual delimiter sizing (`\big`, `\Big`, `\bigg`, `\Bigg` + l/r/m)
        case 'big':
        case 'bigl':
        case 'bigr':
        case 'bigm':
        case 'Big':
        case 'Bigl':
        case 'Bigr':
        case 'Bigm':
        case 'bigg':
        case 'biggl':
        case 'biggr':
        case 'biggm':
        case 'Bigg':
        case 'Biggl':
        case 'Biggr':
        case 'Biggm':
          final dTok = _readDelimiterToken();
          if (strict &&
              !const {
                '(', ')', '[', ']', '{', '}', r'\{', r'\}', '|', r'\|', '/',
                r'\backslash', r'\langle', r'\rangle', r'\lfloor', r'\rfloor',
                r'\lceil', r'\rceil', r'\vert', r'\Vert', r'\lvert', r'\rvert',
                r'\lVert', r'\rVert', r'\uparrow', r'\downarrow',
                r'\updownarrow', r'\Uparrow', r'\Downarrow', r'\Updownarrow',
                r'\lgroup', r'\rgroup', r'\lbrack', r'\rbrack', r'\lbrace',
                r'\rbrace', r'\ulcorner', r'\urcorner', r'\llcorner',
                r'\lrcorner', '.',
              }.contains(dTok)) {
            _fail("Invalid delimiter '$dTok'");
          }
          final d = resolveDelimiterGlyph(dTok);
          final scale = cmd.startsWith('Bigg')
              ? 2.2
              : (cmd.startsWith('bigg')
                    ? 1.8
                    : (cmd.startsWith('Big') ? 1.4 : 1.15));
          return MathDelimGroupNode(
            const MathTextNode(''),
            leftDelim: d,
            rightDelim: '',
            fixedScale: scale,
          );

        // Environments
        case 'begin':
          return _parseEnvironment(depth + 1);
        case 'end':
          _fail(r'Unexpected \end');
          _readRawBraceArg();
          return const MathTextNode('');

        // Operators
        case 'operatorname':
          var isStar = false;
          _skipSpaces();
          if (!atEnd && input[pos] == '*') {
            isStar = true;
            pos++;
          }
          final name = _readRawBraceArg();
          return MathBigOpNode(name, forceLimits: isStar ? true : false);
        case 'pmod':
          final arg = _parseGroupOrSingle(depth + 1);
          return MathRowNode([
            const MathSpaceNode(0.4),
            const MathTextNode('(mod '),
            arg,
            const MathTextNode(')'),
          ]);
        case 'pod':
          final arg = _parseGroupOrSingle(depth + 1);
          return MathRowNode([
            const MathSpaceNode(0.4),
            const MathTextNode('('),
            arg,
            const MathTextNode(')'),
          ]);
        case 'mod':
          final arg = _parseGroupOrSingle(depth + 1);
          return MathRowNode([
            const MathSpaceNode(0.4),
            const MathTextNode('mod '),
            arg,
          ]);

        // Accents & over/under
        case 'hat':
          return MathAccentNode(_parseGroupOrSingle(depth + 1), accent: 'ˆ');
        case 'widehat':
          return MathAccentNode(_parseGroupOrSingle(depth + 1), accent: 'ˆ', isWide: true);
        case 'widecheck':
          return MathAccentNode(_parseGroupOrSingle(depth + 1), accent: 'ˇ', isWide: true);
        case 'tilde':
          return MathAccentNode(_parseGroupOrSingle(depth + 1), accent: '˜');
        case 'widetilde':
          return MathAccentNode(_parseGroupOrSingle(depth + 1), accent: '˜', isWide: true);
        case 'bar':
          return MathAccentNode(_parseGroupOrSingle(depth + 1), accent: '¯');
        case 'overline':
        case 'overgroup':
        case 'overbracket':
          return MathAccentNode(_parseGroupOrSingle(depth + 1), accent: '¯', isWide: true);
        case 'underline':
        case 'underbar':
        case 'undergroup':
        case 'underbracket':
          return MathAccentNode(
            _parseGroupOrSingle(depth + 1),
            accent: '_',
            isOver: false,
            isWide: true,
          );
        case 'vec':
          return MathAccentNode(_parseGroupOrSingle(depth + 1), accent: '→');
        case 'overrightarrow':
          return MathAccentNode(_parseGroupOrSingle(depth + 1), accent: '→', isWide: true);
        case 'underrightarrow':
          return MathAccentNode(
            _parseGroupOrSingle(depth + 1),
            accent: '→',
            isOver: false,
            isWide: true,
          );
        case 'overleftarrow':
          return MathAccentNode(_parseGroupOrSingle(depth + 1), accent: '←', isWide: true);
        case 'underleftarrow':
          return MathAccentNode(
            _parseGroupOrSingle(depth + 1),
            accent: '←',
            isOver: false,
            isWide: true,
          );
        case 'overleftrightarrow':
          return MathAccentNode(_parseGroupOrSingle(depth + 1), accent: '↔', isWide: true);
        case 'underleftrightarrow':
          return MathAccentNode(
            _parseGroupOrSingle(depth + 1),
            accent: '↔',
            isOver: false,
            isWide: true,
          );
        case 'angl':
          return MathBoxedNode(_parseGroupOrSingle(depth + 1));
        case 'phase':
          return MathBoxedNode(_parseGroupOrSingle(depth + 1));
        case 'check':
          return MathAccentNode(_parseGroupOrSingle(depth + 1), accent: 'ˇ');
        case 'acute':
          return MathAccentNode(_parseGroupOrSingle(depth + 1), accent: '´');
        case 'grave':
          return MathAccentNode(_parseGroupOrSingle(depth + 1), accent: '`');
        case 'dot':
          return MathAccentNode(_parseGroupOrSingle(depth + 1), accent: '˙');
        case 'ddot':
          return MathAccentNode(_parseGroupOrSingle(depth + 1), accent: '¨');
        case 'dddot':
          return MathAccentNode(_parseGroupOrSingle(depth + 1), accent: '⋯');
        case 'breve':
          return MathAccentNode(_parseGroupOrSingle(depth + 1), accent: '˘');
        case 'mathring':
          return MathAccentNode(_parseGroupOrSingle(depth + 1), accent: '˚');
        case 'overbrace':
          return MathOverUnderNode(
            _parseGroupOrSingle(depth + 1),
            braceOver: true,
          );
        case 'underbrace':
          return MathOverUnderNode(
            _parseGroupOrSingle(depth + 1),
            braceUnder: true,
          );
        case 'overset':
        case 'stackrel':
          final top = _parseGroupOrSingle(depth + 1);
          final base = _parseGroupOrSingle(depth + 1);
          return MathOverUnderNode(base, over: top);
        case 'underset':
          final bot = _parseGroupOrSingle(depth + 1);
          final base = _parseGroupOrSingle(depth + 1);
          return MathOverUnderNode(base, under: bot);
        case 'xrightarrow':
        case 'xleftarrow':
        case 'xRightarrow':
        case 'xLeftarrow':
        case 'xleftrightarrow':
        case 'xmapsto':
          final underRaw = _readOptionalBracketArg();
          final over = _parseGroupOrSingle(depth + 1);
          final under = underRaw == null
              ? null
              : _LatexParser(underRaw, strict: strict, displayMode: displayMode)
                    ._parseExpression(depth: depth + 1, allowTopLevelClose: false);
          final arrow = switch (cmd) {
            'xleftarrow' => '←',
            'xRightarrow' => '⇒',
            'xLeftarrow' => '⇐',
            'xleftrightarrow' => '↔',
            'xmapsto' => '↦',
            _ => '→',
          };
          return MathOverUnderNode(
            MathTextNode(arrow),
            over: over,
            under: under,
            arrow: arrow,
          );

        // Boxes, cancel, phantom, lap, raisebox
        case 'boxed':
          return MathBoxedNode(_parseGroupOrSingle(depth + 1));
        case 'fbox':
          final txt = _readRawBraceArg();
          if (strict) _validateTextModeArg(txt, allowMathCmds: false);
          return MathBoxedNode(MathTextNode(txt, italic: false));
        case 'vcenter':
          return _parseGroupOrSingle(depth + 1);
        case 'cancel':
          return MathCancelNode(_parseGroupOrSingle(depth + 1));
        case 'bcancel':
          return MathCancelNode(
            _parseGroupOrSingle(depth + 1),
            slashUp: false,
            slashDown: true,
          );
        case 'xcancel':
          return MathCancelNode(
            _parseGroupOrSingle(depth + 1),
            slashUp: true,
            slashDown: true,
          );
        case 'sout':
          final txt = _readRawBraceArg();
          if (strict) _validateTextModeArg(txt, allowMathCmds: false);
          return MathCancelNode(
            MathTextNode(txt, italic: false),
            slashUp: false,
            strike: true,
          );
        case 'not':
          final target = _parseGroupOrSingle(depth + 1);
          return MathCancelNode(target, slashUp: true);
        case 'phantom':
          return MathPhantomNode(_parseGroupOrSingle(depth + 1));
        case 'hphantom':
          return MathPhantomNode(_parseGroupOrSingle(depth + 1), hideHeight: true);
        case 'vphantom':
          return MathPhantomNode(_parseGroupOrSingle(depth + 1), hideWidth: true);
        case 'smash':
          final _ = _readOptionalBracketArg();
          return _parseGroupOrSingle(depth + 1);
        case 'rlap':
          final txt = _readRawBraceArg();
          if (strict) _validateTextModeArg(txt, allowMathCmds: false);
          return MathLapNode(MathTextNode(txt, italic: false), align: 'r');
        case 'mathrlap':
          return MathLapNode(_parseGroupOrSingle(depth + 1), align: 'r');
        case 'llap':
          final txt = _readRawBraceArg();
          if (strict) _validateTextModeArg(txt, allowMathCmds: false);
          return MathLapNode(MathTextNode(txt, italic: false), align: 'l');
        case 'mathllap':
          return MathLapNode(_parseGroupOrSingle(depth + 1), align: 'l');
        case 'clap':
          final txt = _readRawBraceArg();
          if (strict) _validateTextModeArg(txt, allowMathCmds: false);
          return MathLapNode(MathTextNode(txt, italic: false), align: 'c');
        case 'mathclap':
          return MathLapNode(_parseGroupOrSingle(depth + 1), align: 'c');
        case 'raisebox':
          final rawOff = _readRawBraceArg();
          final px = parseLatexLengthPx(rawOff);
          if (px == null) _fail("Invalid length '$rawOff' in \\raisebox");
          final txt = _readRawBraceArg();
          if (strict) _validateTextModeArg(txt, allowMathCmds: false);
          return MathRaiseNode(MathTextNode(txt, italic: false), px ?? 0.0);
        case 'rule':
          final raiseRaw = _readOptionalBracketArg();
          double raisePx = 0.0;
          if (raiseRaw != null) {
            final parsed = parseLatexLengthPx(raiseRaw);
            if (parsed == null) {
              _fail("Invalid length '$raiseRaw' in \\rule");
            }
            raisePx = parsed ?? 0.0;
          }
          final wRaw = _readRawBraceArg();
          final hRaw = _readRawBraceArg();
          final w = parseLatexLengthPx(wRaw);
          final h = parseLatexLengthPx(hRaw);
          if (w == null || h == null) _fail('Invalid length in \\rule');
          return MathRuleNode(
            widthPx: (w ?? 4.0).clamp(0.0, 400.0),
            heightPx: (h ?? 4.0).clamp(0.0, 200.0),
            raisePx: raisePx,
          );

        // Colors
        case 'textcolor':
          final rawCol = _readRawBraceArg();
          final col = parseLatexColor(rawCol, requireHashForHex: strict);
          if (col == null) _fail("Invalid color '$rawCol'");
          return MathColorNode(_parseGroupOrSingle(depth + 1), foreground: col);
        case 'colorbox':
          final rawBg = _readRawBraceArg();
          final bg = parseLatexColor(rawBg);
          if (bg == null) _fail("Invalid color '$rawBg'");
          final txt = _readRawBraceArg();
          if (strict) _validateTextModeArg(txt, allowMathCmds: false);
          return MathColorNode(MathTextNode(txt, italic: false), background: bg);
        case 'fcolorbox':
          final rawBorder = _readRawBraceArg();
          final rawBg = _readRawBraceArg();
          final border = parseLatexColor(rawBorder);
          final bg = parseLatexColor(rawBg);
          if (border == null || bg == null) _fail('Invalid color in \\fcolorbox');
          final txt = _readRawBraceArg();
          if (strict) _validateTextModeArg(txt, allowMathCmds: false);
          return MathColorNode(
            MathTextNode(txt, italic: false),
            background: bg,
            borderColor: border,
          );

        // Text & font styles
        case 'text':
        case 'textrm':
        case 'textup':
        case 'textnormal':
        case 'hbox':
        case 'mbox':
          final txt = _readRawBraceArg();
          if (strict) {
            _validateTextModeArg(txt, allowMathCmds: false);
          }
          return MathTextNode(txt, italic: false);
        case 'mathrm':
          return MathTextNode(_readRawBraceArg(), italic: false);
        case 'tag':
          if (strict && !displayMode) {
            _fail(r'\tag is only allowed in display mode');
          }
          if (strict && _topLevelTags > 0) {
            _fail(r'Multiple \tag commands');
          }
          _topLevelTags++;
          final _ = _readOptionalBracketArg();
          final label = _readRawBraceArg();
          return MathTextNode('($label)', italic: false);
        case 'newline':
          _readOptionalBracketArg();
          return const MathTextNode(' ');
        case 'reflectbox':
          final txt = _readRawBraceArg();
          if (strict) _validateTextModeArg(txt, allowMathCmds: false);
          return MathTextNode(txt, italic: false);
        case 'mathreflectbox':
          return _parseGroupOrSingle(depth + 1);
        case 'textbf':
        case 'mathbf':
        case 'boldsymbol':
        case 'pmb':
        case 'bm':
          return MathStyleNode(_parseGroupOrSingle(depth + 1), bold: true, italic: false);
        case 'textit':
        case 'mathit':
        case 'mathnormal':
          return MathStyleNode(_parseGroupOrSingle(depth + 1), italic: true);
        case 'textsf':
        case 'mathsf':
          return MathStyleNode(_parseGroupOrSingle(depth + 1), sans: true, italic: false);
        case 'texttt':
        case 'mathtt':
          return MathStyleNode(_parseGroupOrSingle(depth + 1), mono: true, italic: false);
        case 'mathbb':
        case 'Bbb':
          final arg = _readRawBraceArg();
          if (strict && arg.startsWith(r'\')) {
            _fail(r'Unexpected command inside \mathbb');
          }
          return MathTextNode(applyMathAlphabet(arg, kBlackboardBold));
        case 'mathcal':
        case 'cal':
          return MathTextNode(applyMathAlphabet(_readRawBraceArg(), kCalligraphic));
        case 'mathscr':
          return MathTextNode(applyMathAlphabet(_readRawBraceArg(), kScript));
        case 'mathfrak':
        case 'frak':
          return MathTextNode(applyMathAlphabet(_readRawBraceArg(), kFraktur));

        // Substack, sideset, prescript, mathchoice
        case 'substack':
          final raw = _readRawBraceArg();
          final lines = [
            for (final line in raw.split(r'\\'))
              _LatexParser(line.trim(), strict: strict, displayMode: displayMode)
                  ._parseExpression(depth: depth + 1, allowTopLevelClose: false),
          ];
          return MathSubstackNode(lines);
        case 'prescript':
          final pSup = _parseGroupOrSingle(depth + 1);
          final pSub = _parseGroupOrSingle(depth + 1);
          final base = _parseGroupOrSingle(depth + 1);
          return MathScriptNode(base, preSup: pSup, preSub: pSub);
        case 'mathchoice':
          final d = _parseGroupOrSingle(depth + 1);
          final t = _parseGroupOrSingle(depth + 1);
          final _ = _parseGroupOrSingle(depth + 1);
          _parseGroupOrSingle(depth + 1);
          return displayMode ? d : t;

        // Atom class wrappers (transparent to layout)
        case 'mathord':
        case 'mathbin':
        case 'mathrel':
        case 'mathopen':
        case 'mathclose':
        case 'mathpunct':
        case 'mathinner':
        case 'mathop':
          return _parseGroupOrSingle(depth + 1);

        // Spaces & kerning
        case 'kern':
        case 'mkern':
        case 'hspace':
        case 'hskip':
          _skipSpaces();
          if (!atEnd && input[pos] == '*') pos++;
          final rawLen = (!atEnd && input[pos] == '{')
              ? _readRawBraceArg()
              : _readDimension();
          final px = parseLatexLengthPx(rawLen);
          if (px == null) _fail("Invalid length '$rawLen'");
          return MathSpaceNode((px ?? 0.0) / 16.0);
        case ',':
        case 'thinspace':
          return const MathSpaceNode(0.167);
        case ':':
        case '>':
        case 'medspace':
          return const MathSpaceNode(0.222);
        case ';':
        case 'thickspace':
          return const MathSpaceNode(0.278);
        case '!':
        case 'negthinspace':
          return const MathSpaceNode(-0.167);
        case 'negmedspace':
          return const MathSpaceNode(-0.222);
        case 'negthickspace':
          return const MathSpaceNode(-0.278);
        case ' ':
        case 'space':
        case 'enspace':
        case 'nobreakspace':
          return const MathSpaceNode(0.35);
        case 'quad':
          return const MathSpaceNode(1.0);
        case 'qquad':
          return const MathSpaceNode(2.0);

        // Escaped single-char literals
        case '{':
        case '}':
        case '%':
        case r'$':
        case '&':
        case '#':
        case '_':
          return MathTextNode(cmd);
        case r'\':
          // Line break outside environment.
          _readOptionalBracketArg();
          return const MathTextNode(' ');

        // Links, verb, char, unicode
        case 'href':
          final _ = _readRawBraceArg();
          return _parseGroupOrSingle(depth + 1);
        case 'url':
          return MathTextNode(_readRawBraceArg(), mono: true);
        case 'verb':
          if (atEnd) {
            _fail(r'Expected delimiter for \verb');
            return const MathTextNode('');
          }
          final delim = input[pos++];
          final end = input.indexOf(delim, pos);
          if (end < 0) {
            _fail(r'Unterminated \verb');
            final rest = input.substring(pos);
            pos = input.length;
            return MathTextNode(rest, mono: true);
          }
          final body = input.substring(pos, end);
          pos = end + 1;
          return MathTextNode(body, mono: true);
        case 'char':
        case 'unicode':
          final raw = (!atEnd && input[pos] == '{')
              ? _readRawBraceArg()
              : _readOptionalBracketArg() ?? '';
          final cleaned = raw.trim().toLowerCase();
          final cp = cleaned.startsWith('x') || cleaned.startsWith('"')
              ? int.tryParse(cleaned.substring(1), radix: 16)
              : (cleaned.startsWith('0x')
                    ? int.tryParse(cleaned.substring(2), radix: 16)
                    : int.tryParse(cleaned));
          if (cp != null && cp >= 0 && cp <= 0x10FFFF) {
            return MathTextNode(String.fromCharCode(cp));
          }
          _fail("Invalid code point in '\\$cmd': '$raw'");
          return MathTextNode(raw);

        // Ignored no-ops
        case 'displaystyle':
        case 'textstyle':
        case 'scriptstyle':
        case 'scriptscriptstyle':
        case 'nonumber':
        case 'notag':
        case 'relax':
          return const MathTextNode('');

        default:
          if (kBigOpCommands.contains(cmd)) {
            final sym = kLatexSymbols[cmd] ?? cmd;
            return MathBigOpNode(
              sym,
              isIntegral: kIntegralOps.contains(cmd),
            );
          }
          final sym = kLatexSymbols[cmd];
          if (sym != null) {
            final isBin = kBinaryOpGlyphs.contains(sym);
            return MathTextNode(
              isBin ? ' $sym ' : sym,
              spacing: isBin,
            );
          }
          _fail("Undefined control sequence '\\$cmd'");
          return MathErrorNode('\\$cmd', 'Unknown command \\$cmd');
      }
    }

    if (ch == r'$') {
      _fail(r"Can't use function '$' in math mode");
      pos++;
      return const MathTextNode(r'$');
    }
    if (ch == '+' || ch == '-' || ch == '=' || ch == '<' || ch == '>') {
      pos++;
      return MathTextNode(' $ch ', spacing: true);
    }
    if (ch == ',' || ch == ';') {
      pos++;
      return MathTextNode('$ch ');
    }
    if (_isAsciiDigit(ch)) {
      final start = pos;
      while (!atEnd && (_isAsciiDigit(input[pos]) || input[pos] == '.')) {
        pos++;
      }
      return MathTextNode(input.substring(start, pos));
    }
    if (_isAsciiLetter(ch)) {
      pos++;
      return MathTextNode(ch, italic: true);
    }
    pos++;
    return MathTextNode(ch);
  }

  MathNode _parseEnvironment(int depth) {
    final env = _readRawBraceArg().trim();
    final spec = kLatexEnvironments[env];
    if (spec == null) {
      _fail("No such environment: '$env'");
    }
    if (!displayMode &&
        const {
          'gather',
          'gather*',
          'align',
          'align*',
          'alignat',
          'alignat*',
          'equation',
          'equation*',
          'eqnarray',
          'eqnarray*',
          'CD',
        }.contains(env)) {
      throw LatexParseException(
        "Environment '$env' can only be used in display mode",
        position: pos,
      );
    }
    final colAligns = <String>[];
    final vLines = <int>{};
    if (spec?.isArray == true) {
      final rawSpec = _readRawBraceArg();
      var colIdx = 0;
      for (var i = 0; i < rawSpec.length; i++) {
        final c = rawSpec[i];
        if (c == '|') {
          vLines.add(colIdx);
        } else if (c == 'l' || c == 'c' || c == 'r') {
          colAligns.add(c);
          colIdx++;
        } else if (c == ':' || c == ' ') {
          continue;
        } else {
          _fail("Unknown column alignment: '$c'");
        }
      }
      if (env == 'subarray' && strict && colAligns.length > 1) {
        _fail("subarray allows at most one column");
      }
    } else if (env == 'alignedat' || env == 'alignat' || env == 'alignat*') {
      final rawCount = _readRawBraceArg(required: false).trim();
      final count = int.tryParse(rawCount);
      if (strict && (count == null || count <= 0)) {
        _fail("Expected positive integer column count in '$env'");
      }
    } else if (env.endsWith('*') && env.contains('matrix')) {
      final alignOpt = _readOptionalBracketArg();
      if (alignOpt != null) {
        if (alignOpt.trim().isEmpty) {
          _fail('Expected alignment specifier in matrix*');
        } else {
          for (var c = 0; c < 12; c++) {
            colAligns.add(alignOpt[0]);
          }
        }
      }
    }

    // Locate matching `\end{env}` accounting for nested environments.
    final bodyStart = pos;
    var nest = 1;
    var scan = pos;
    var bodyEnd = input.length;
    while (scan < input.length) {
      if (input.startsWith(r'\begin{', scan)) {
        final close = input.indexOf('}', scan + 7);
        if (close > scan) {
          nest++;
          scan = close + 1;
          continue;
        }
      } else if (input.startsWith(r'\end{', scan)) {
        final close = input.indexOf('}', scan + 5);
        if (close > scan) {
          final endName = input.substring(scan + 5, close).trim();
          nest--;
          if (nest == 0) {
            if (endName != env) {
              _fail("Mismatch: \\begin{$env} ended by \\end{$endName}");
            }
            bodyEnd = scan;
            pos = close + 1;
            break;
          }
          scan = close + 1;
          continue;
        }
      }
      scan++;
    }
    if (nest > 0) {
      _fail("Expected \\end{$env}");
      pos = input.length;
    }

    if (strict && env == 'split' && _envDepth == 0 && !displayMode) {
      throw LatexParseException(
        "Environment 'split' must be inside an outer math environment",
        position: pos,
      );
    }
    _envDepth++;
    final rawBody = input.substring(bodyStart, bodyEnd);
    final rawRows = _splitEnvRows(rawBody, strictEnv: strict ? env : null);
    final rows = <List<MathNode>>[];
    final hLines = <int>{};
    final rowTags = <int, MathNode>{};

    for (final rRaw in rawRows) {
      var rowStr = rRaw.trim();
      while (rowStr.startsWith(r'\hline') || rowStr.startsWith(r'\hdashline')) {
        hLines.add(rows.length);
        rowStr = rowStr
            .replaceFirst(RegExp(r'^\\h(?:dash)?line\s*'), '')
            .trimLeft();
      }
      if (rowStr.isEmpty) continue;
      if ((env == 'equation' || env == 'equation*') && strict) {
        if (rawRows.length > 1) {
          _fail("Multiple rows not allowed in '$env'");
        }
        // Check `&` only outside nested environments.
        final topCols = _splitEnvCols(rowStr);
        if (topCols.length > 1) {
          _fail("Unexpected '&' in '$env'");
        }
      }
      if (env == 'subarray' && strict && rowStr.contains('&')) {
        _fail("Too many columns in subarray");
      }
      // Extract optional `\tag{...}`.
      final tagMatches = RegExp(r'\\tag\*?\s*\{([^}]*)\}')
          .allMatches(rowStr)
          .toList();
      if (tagMatches.length > 1 && strict) {
        _fail(r'Multiple \tag commands in one row');
      }
      if (tagMatches.isNotEmpty) {
        final tagMatch = tagMatches.first;
        rowTags[rows.length] = MathTextNode('(${tagMatch.group(1)})');
        rowStr = rowStr.replaceRange(tagMatch.start, tagMatch.end, '').trim();
      }
      rowStr = rowStr.replaceAll(RegExp(r'\\(?:nonumber|notag)\b'), '').trim();
      final cols = _splitEnvCols(rowStr);
      if (env == 'split' && strict && cols.length > 2) {
        _fail("Too many '&' in split environment");
      }
      rows.add([
        for (final col in cols)
          () {
            final sub = _LatexParser(
              col.trim(),
              strict: strict,
              displayMode: displayMode,
            ).._envDepth = _envDepth;
            return sub._parseExpression(
              depth: depth + 1,
              allowTopLevelClose: false,
            );
          }(),
      ]);
    }
    _envDepth--;
    if (rows.isEmpty) return const MathTextNode('');

    final effLeft = spec?.left ?? '';
    final effRight = spec?.right ?? '';
    return MathMatrixNode(
      rows,
      leftDelim: effLeft,
      rightDelim: effRight,
      colAligns: colAligns,
      vLines: vLines,
      hLines: hLines,
      isSmall: env == 'smallmatrix',
      isAlign: spec?.isAlign ?? false,
      rowTags: rowTags,
    );
  }

  void _validateTextModeArg(String txt, {required bool allowMathCmds}) {
    var i = 0;
    while (i < txt.length) {
      final ch = txt[i];
      if (ch == r'\' && i + 1 < txt.length) {
        final next = txt[i + 1];
        if (next == r'$') {
          i += 2;
          continue;
        }
        if (next == '(') {
          final close = _findMatchingMathClose(txt, i + 2, r'\)');
          if (close < 0) _fail(r'Unclosed \( in text mode');
          i = close + 2;
          continue;
        }
        if (next == ')') {
          _fail(r'Unexpected \) in text mode');
        }
        final cmd = _peekCommandNameIn(txt, i + 1);
        if (cmd == 'text' ||
            cmd == 'textrm' ||
            cmd == 'textbf' ||
            cmd == 'textit' ||
            cmd == 'textup' ||
            cmd == 'textsf' ||
            cmd == 'texttt' ||
            cmd == 'hbox' ||
            cmd == 'mbox') {
          var j = i + 1 + cmd.length;
          while (j < txt.length && txt[j] == ' ') {
            j++;
          }
          if (j < txt.length && txt[j] == '{') {
            final end = _findMatchingBraceIn(txt, j);
            if (end > j) {
              _validateTextModeArg(
                txt.substring(j + 1, end),
                allowMathCmds: allowMathCmds,
              );
              i = end + 1;
              continue;
            }
          }
        }
        if (!allowMathCmds &&
            (cmd == 'frac' ||
                cmd == 'sqrt' ||
                cmd == 'alpha' ||
                cmd == 'beta' ||
                cmd == 'angl' ||
                cmd == 'phase' ||
                cmd == '@')) {
          _fail("Can't use '\\$cmd' in text mode");
        }
        i += 1 + cmd.length;
        continue;
      }
      if (ch == r'$') {
        final close = _findMatchingMathClose(txt, i + 1, r'$');
        if (close < 0) _fail(r'Unclosed $ in text mode');
        i = close + 1;
        continue;
      }
      if (!allowMathCmds && (ch == '_' || ch == '^')) {
        _fail("Can't use '$ch' in text mode");
      }
      i++;
    }
  }

  static String _peekCommandNameIn(String s, int start) {
    if (start >= s.length) return '';
    if (!_isAsciiLetter(s[start])) return s[start];
    var i = start;
    while (i < s.length && _isAsciiLetter(s[i])) {
      i++;
    }
    return s.substring(start, i);
  }

  static int _findMatchingBraceIn(String s, int openIdx) {
    var depth = 0;
    for (var i = openIdx; i < s.length; i++) {
      if (s[i] == r'\' && i + 1 < s.length) {
        i++;
        continue;
      }
      if (s[i] == '{') depth++;
      if (s[i] == '}') {
        depth--;
        if (depth == 0) return i;
      }
    }
    return -1;
  }

  /// Finds matching `$` or `\)` closing delimiter, properly recursing over
  /// nested `\text{...}` groups so `\text{hello \(x + \text{world $y$} + z\)}`
  /// parses cleanly while `\text{$x\)}` fails.
  int _findMatchingMathClose(String txt, int start, String closer) {
    var i = start;
    while (i < txt.length) {
      final ch = txt[i];
      if (ch == r'\' && i + 1 < txt.length) {
        if (closer == r'\)' && txt[i + 1] == ')') return i;
        if (closer == r'$' && txt[i + 1] == ')') {
          _fail(r'Mismatched \) inside $...$ in \text');
        }
        if (txt[i + 1] == '(') {
          _fail(r'Invalid nested math mode in \text');
        }
        final cmd = _peekCommandNameIn(txt, i + 1);
        if (cmd == 'text' ||
            cmd == 'textrm' ||
            cmd == 'textbf' ||
            cmd == 'textit') {
          var j = i + 1 + cmd.length;
          while (j < txt.length && txt[j] == ' ') {
            j++;
          }
          if (j < txt.length && txt[j] == '{') {
            final end = _findMatchingBraceIn(txt, j);
            if (end > j) {
              _validateTextModeArg(
                txt.substring(j + 1, end),
                allowMathCmds: false,
              );
              i = end + 1;
              continue;
            }
          }
        }
        i += 2;
        continue;
      }
      if (ch == r'$') {
        if (closer == r'$') return i;
        _fail(r'Mismatched $ inside \(...\) in \text');
      }
      i++;
    }
    return -1;
  }

  List<String> _splitEnvRows(String body, {String? strictEnv}) {
    final rows = <String>[];
    final buf = StringBuffer();
    var braceDepth = 0;
    var envDepth = 0;
    var i = 0;
    while (i < body.length) {
      if (body.startsWith(r'\begin{', i)) {
        envDepth++;
        buf.write(r'\begin{');
        i += 7;
        continue;
      }
      if (body.startsWith(r'\end{', i)) {
        if (envDepth > 0) envDepth--;
        buf.write(r'\end{');
        i += 5;
        continue;
      }
      if (body[i] == '{') {
        braceDepth++;
      } else if (body[i] == '}' && braceDepth > 0) {
        braceDepth--;
      }
      if (braceDepth == 0 && envDepth == 0) {
        if (body.startsWith(r'\\', i)) {
          rows.add(buf.toString());
          buf.clear();
          i += 2;
          // In LaTeX, `\\ [c]` (with whitespace between `\\` and `[`) treats
          // `[c]` as content of the next line, NOT as `\\[len]` spacing!
          if (i < body.length && body[i] == '[') {
            final end = body.indexOf(']', i);
            if (end > i) {
              final maybeLen = body.substring(i + 1, end).trim();
              if (kLatexLengthRe.hasMatch(maybeLen)) {
                i = end + 1;
              } else if (strictEnv == 'aligned' ||
                  strictEnv == 'align' ||
                  strictEnv == 'align*') {
                _fail("Invalid line break spacing '[$maybeLen]'");
              }
            }
          }
          continue;
        }
        if (body.startsWith(r'\cr', i) &&
            (i + 3 >= body.length || !_isAsciiLetter(body[i + 3]))) {
          rows.add(buf.toString());
          buf.clear();
          i += 3;
          continue;
        }
      }
      buf.write(body[i]);
      i++;
    }
    rows.add(buf.toString());
    return rows;
  }

  static List<String> _splitEnvCols(String row) {
    final cols = <String>[];
    final buf = StringBuffer();
    var braceDepth = 0;
    var envDepth = 0;
    var i = 0;
    while (i < row.length) {
      if (row[i] == r'\' && i + 1 < row.length && row[i + 1] == '&') {
        buf.write(r'\&');
        i += 2;
        continue;
      }
      if (row.startsWith(r'\begin{', i)) {
        envDepth++;
        buf.write(r'\begin{');
        i += 7;
        continue;
      }
      if (row.startsWith(r'\end{', i)) {
        if (envDepth > 0) envDepth--;
        buf.write(r'\end{');
        i += 5;
        continue;
      }
      if (row[i] == '{') {
        braceDepth++;
      } else if (row[i] == '}' && braceDepth > 0) {
        braceDepth--;
      }
      if (braceDepth == 0 && envDepth == 0 && row[i] == '&') {
        cols.add(buf.toString());
        buf.clear();
        i++;
        continue;
      }
      buf.write(row[i]);
      i++;
    }
    cols.add(buf.toString());
    return cols;
  }

  static MathDisplayStyle? _parseStyleSwitch(String cmd) => switch (cmd) {
    'displaystyle' => MathDisplayStyle.display,
    'textstyle' => MathDisplayStyle.text,
    'scriptstyle' => MathDisplayStyle.script,
    'scriptscriptstyle' => MathDisplayStyle.scriptScript,
    _ => null,
  };

  static double? _sizeSwitchScale(String cmd) => switch (cmd) {
    'tiny' => 0.55,
    'scriptsize' => 0.70,
    'footnotesize' => 0.80,
    'small' => 0.88,
    'normalsize' => 1.0,
    'large' => 1.15,
    'Large' => 1.32,
    'LARGE' => 1.52,
    'huge' => 1.75,
    'Huge' => 2.0,
    _ => null,
  };

  static bool _isAsciiLetter(String ch) {
    final c = ch.codeUnitAt(0);
    return (c >= 65 && c <= 90) || (c >= 97 && c <= 122);
  }

  static bool _isAsciiDigit(String ch) {
    final c = ch.codeUnitAt(0);
    return c >= 48 && c <= 57;
  }
}
