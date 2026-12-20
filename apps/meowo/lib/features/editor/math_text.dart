/// Lightweight, zero-dependency LaTeX math-to-Unicode renderer for Meowo canvas
/// Markdown (`$...$` inline and `$$...$$` display blocks).
///
/// Original Markdown source is never modified; this formatter is strictly a
/// visual rendering pass used during rich Markdown block layout.
library;

const Map<String, String> _kLatexSymbols = {
  // Lowercase Greek
  'alpha': 'α', 'beta': 'β', 'gamma': 'γ', 'delta': 'δ', 'epsilon': 'ε',
  'varepsilon': 'ε', 'zeta': 'ζ', 'eta': 'η', 'theta': 'θ', 'vartheta': 'ϑ',
  'iota': 'ι', 'kappa': 'κ', 'lambda': 'λ', 'mu': 'μ', 'nu': 'ν', 'xi': 'ξ',
  'pi': 'π', 'varpi': 'ϖ', 'rho': 'ρ', 'sigma': 'σ', 'varsigma': 'ς',
  'tau': 'τ', 'upsilon': 'υ', 'phi': 'φ', 'varphi': 'φ', 'chi': 'χ',
  'psi': 'ψ', 'omega': 'ω',
  // Uppercase Greek
  'Gamma': 'Γ', 'Delta': 'Δ', 'Theta': 'Θ', 'Lambda': 'Λ', 'Xi': 'Ξ',
  'Pi': 'Π', 'Sigma': 'Σ', 'Upsilon': 'Υ', 'Phi': 'Φ', 'Psi': 'Ψ',
  'Omega': 'Ω',
  // Calculus & operators
  'sum': '∑', 'prod': '∏', 'coprod': '∐', 'int': '∫', 'iint': '∬',
  'iiint': '∭', 'oint': '∮', 'partial': '∂', 'nabla': '∇', 'infty': '∞',
  'pm': '±', 'mp': '∓', 'times': '×', 'div': '÷', 'cdot': '·', 'ast': '∗',
  'star': '⋆', 'circ': '∘', 'bullet': '•', 'oplus': '⊕', 'otimes': '⊗',
  // Relations
  'leq': '≤', 'le': '≤', 'geq': '≥', 'ge': '≥', 'neq': '≠', 'ne': '≠',
  'approx': '≈', 'equiv': '≡', 'sim': '∼', 'simeq': '≃', 'cong': '≅',
  'propto': '∝', 'll': '≪', 'gg': '≫', 'perp': '⊥', 'parallel': '∥',
  // Sets & logic
  'forall': '∀', 'exists': '∃', 'nexists': '∄', 'in': '∈', 'notin': '∉',
  'ni': '∋', 'subset': '⊂', 'subseteq': '⊆', 'supset': '⊃', 'supseteq': '⊇',
  'cup': '∪', 'cap': '∩', 'emptyset': '∅', 'varnothing': '∅', 'neg': '¬',
  'lnot': '¬', 'land': '∧', 'lor': '∨', 'implies': '⇒', 'iff': '⇔',
  'therefore': '∴', 'because': '∵',
  // Arrows
  'to': '→', 'rightarrow': '→', 'leftarrow': '←', 'leftrightarrow': '↔',
  'Rightarrow': '⇒', 'Leftarrow': '⇐', 'Leftrightarrow': '⇔', 'mapsto': '↦',
  'uparrow': '↑', 'downarrow': '↓',
  // Misc & spacing
  'cdots': '⋯', 'ldots': '…', 'dots': '…', 'vdots': '⋮', 'ddots': '⋱',
  'angle': '∠', 'degree': '°', 'hbar': 'ℏ', 'ell': 'ℓ', 'Re': 'ℜ', 'Im': 'ℑ',
  'aleph': 'ℵ', 'wp': '℘', 'quad': '  ', 'qquad': '    ',
  // Common functions (kept clean upright)
  'sin': 'sin', 'cos': 'cos', 'tan': 'tan', 'cot': 'cot', 'sec': 'sec',
  'csc': 'csc', 'arcsin': 'arcsin', 'arccos': 'arccos', 'arctan': 'arctan',
  'sinh': 'sinh', 'cosh': 'cosh', 'tanh': 'tanh', 'log': 'log', 'ln': 'ln',
  'exp': 'exp', 'lim': 'lim', 'max': 'max', 'min': 'min', 'sup': 'sup',
  'inf': 'inf', 'det': 'det', 'dim': 'dim', 'ker': 'ker', 'arg': 'arg',
};

const Map<String, String> _kSuperscripts = {
  '0': '⁰', '1': '¹', '2': '²', '3': '³', '4': '⁴', '5': '⁵', '6': '⁶',
  '7': '⁷', '8': '⁸', '9': '⁹', '+': '⁺', '-': '⁻', '=': '⁼', '(': '⁽',
  ')': '⁾', 'a': 'ᵃ', 'b': 'ᵇ', 'c': 'ᶜ', 'd': 'ᵈ', 'e': 'ᵉ', 'f': 'ᶠ',
  'g': 'ᵍ', 'h': 'ʰ', 'i': 'ⁱ', 'j': 'ʲ', 'k': 'ᵏ', 'l': 'ˡ', 'm': 'ᵐ',
  'n': 'ⁿ', 'o': 'ᵒ', 'p': 'ᵖ', 'r': 'ʳ', 's': 'ˢ', 't': 'ᵗ', 'u': 'ᵘ',
  'v': 'ᵛ', 'w': 'ʷ', 'x': 'ˣ', 'y': 'ʸ', 'z': 'ᶻ', 'T': 'ᵀ',
};

const Map<String, String> _kSubscripts = {
  '0': '₀', '1': '₁', '2': '₂', '3': '₃', '4': '₄', '5': '₅', '6': '₆',
  '7': '₇', '8': '₈', '9': '₉', '+': '₊', '-': '₋', '=': '₌', '(': '₍',
  ')': '₎', 'a': 'ₐ', 'e': 'ₑ', 'h': 'ₕ', 'i': 'ᵢ', 'j': 'ⱼ', 'k': 'ₖ',
  'l': 'ₗ', 'm': 'ₘ', 'n': 'ₙ', 'o': 'ₒ', 'p': 'ₚ', 'r': 'ᵣ', 's': 'ₛ',
  't': 'ₜ', 'u': 'ᵤ', 'v': 'ᵥ', 'x': 'ₓ',
};

String _mapScript(String input, Map<String, String> table, String fallbackPrefix) {
  final out = StringBuffer();
  for (final rune in input.runes) {
    final ch = String.fromCharCode(rune);
    final mapped = table[ch];
    if (mapped == null) {
      return '$fallbackPrefix($input)';
    }
    out.write(mapped);
  }
  return out.toString();
}

({String group, int nextIndex}) _readBraceGroup(String s, int start) {
  var i = start;
  while (i < s.length && s[i] == ' ') {
    i++;
  }
  if (i >= s.length) return (group: '', nextIndex: i);
  if (s[i] != '{') {
    if (s[i] == r'\') {
      final cmdEnd = _readCommandEnd(s, i + 1);
      return (group: s.substring(i, cmdEnd), nextIndex: cmdEnd);
    }
    return (group: s[i], nextIndex: i + 1);
  }
  var depth = 0;
  final contentStart = i + 1;
  for (; i < s.length; i++) {
    if (s[i] == '{') {
      depth++;
    } else if (s[i] == '}') {
      depth--;
      if (depth == 0) {
        return (group: s.substring(contentStart, i), nextIndex: i + 1);
      }
    }
  }
  return (group: s.substring(contentStart), nextIndex: s.length);
}

int _readCommandEnd(String s, int start) {
  if (start >= s.length) return start;
  final first = s.codeUnitAt(start);
  final isAlpha = (first >= 0x41 && first <= 0x5A) || (first >= 0x61 && first <= 0x7A);
  if (!isAlpha) return start + 1;
  var i = start + 1;
  while (i < s.length) {
    final c = s.codeUnitAt(i);
    if ((c >= 0x41 && c <= 0x5A) || (c >= 0x61 && c <= 0x7A)) {
      i++;
    } else {
      break;
    }
  }
  return i;
}

/// Converts a bounded LaTeX math expression into clean Unicode mathematical
/// typography without throwing on malformed input.
String renderLatexToUnicode(String latex, {int depth = 0}) {
  if (latex.isEmpty || depth > 8) return latex;
  final s = latex.trim();
  final out = StringBuffer();
  var i = 0;
  while (i < s.length) {
    final ch = s[i];
    if (ch == r'\') {
      final end = _readCommandEnd(s, i + 1);
      final cmd = s.substring(i + 1, end);
      i = end;
      if (cmd == ',' || cmd == ';' || cmd == ':' || cmd == '!') {
        out.write(' ');
        continue;
      }
      if (cmd == 'left' || cmd == 'right') {
        continue;
      }
      if (cmd == 'frac' || cmd == 'dfrac' || cmd == 'tfrac') {
        final numG = _readBraceGroup(s, i);
        final denG = _readBraceGroup(s, numG.nextIndex);
        i = denG.nextIndex;
        final n = renderLatexToUnicode(numG.group, depth: depth + 1);
        final d = renderLatexToUnicode(denG.group, depth: depth + 1);
        if (n == '1' && d == '2') {
          out.write('½');
        } else if (n == '1' && d == '3') {
          out.write('⅓');
        } else if (n == '1' && d == '4') {
          out.write('¼');
        } else if (n == '3' && d == '4') {
          out.write('¾');
        } else {
          final nPart = n.length <= 2 ? n : '($n)';
          final dPart = d.length <= 2 ? d : '($d)';
          out.write('$nPart⁄$dPart');
        }
        continue;
      }
      if (cmd == 'sqrt') {
        final g = _readBraceGroup(s, i);
        i = g.nextIndex;
        final inner = renderLatexToUnicode(g.group, depth: depth + 1);
        out.write(inner.length <= 1 ? '√$inner' : '√($inner)');
        continue;
      }
      if (cmd == 'text' || cmd == 'mathrm' || cmd == 'mathbf' || cmd == 'mathbb') {
        final g = _readBraceGroup(s, i);
        i = g.nextIndex;
        out.write(g.group);
        continue;
      }
      if (cmd == 'bar' || cmd == 'overline') {
        final g = _readBraceGroup(s, i);
        i = g.nextIndex;
        final inner = renderLatexToUnicode(g.group, depth: depth + 1);
        out.write('$inner\u0304');
        continue;
      }
      if (cmd == 'hat') {
        final g = _readBraceGroup(s, i);
        i = g.nextIndex;
        final inner = renderLatexToUnicode(g.group, depth: depth + 1);
        out.write('$inner\u0302');
        continue;
      }
      if (cmd == 'vec') {
        final g = _readBraceGroup(s, i);
        i = g.nextIndex;
        final inner = renderLatexToUnicode(g.group, depth: depth + 1);
        out.write('$inner\u20D7');
        continue;
      }
      if (cmd == '{' || cmd == '}' || cmd == '%' || cmd == '_') {
        out.write(cmd);
        continue;
      }
      final sym = _kLatexSymbols[cmd];
      if (sym != null) {
        out.write(sym);
      } else {
        out.write(cmd);
      }
      continue;
    }
    if (ch == '^') {
      final g = _readBraceGroup(s, i + 1);
      i = g.nextIndex;
      final inner = renderLatexToUnicode(g.group, depth: depth + 1);
      out.write(_mapScript(inner, _kSuperscripts, '^'));
      continue;
    }
    if (ch == '_') {
      final g = _readBraceGroup(s, i + 1);
      i = g.nextIndex;
      final inner = renderLatexToUnicode(g.group, depth: depth + 1);
      out.write(_mapScript(inner, _kSubscripts, '_'));
      continue;
    }
    if (ch == '{' || ch == '}') {
      i++;
      continue;
    }
    out.write(ch);
    i++;
  }
  return out.toString().replaceAll(RegExp(r' {2,}'), ' ').trim();
}
