/// Comprehensive KaTeX-compatible LaTeX symbol, operator, alphabet, delimiter,
/// and color tables for Meowo's zero-dependency 2D TeX layout engine.
library;

import 'package:flutter/material.dart';

/// Standard math symbols (Greek, Hebrew, operators, relations, negated
/// relations, arrows, sets, logic, delimiters, miscellaneous).
const Map<String, String> kLatexSymbols = {
  // Lowercase Greek
  'alpha': 'α', 'beta': 'β', 'gamma': 'γ', 'delta': 'δ', 'epsilon': 'ϵ',
  'varepsilon': 'ε', 'zeta': 'ζ', 'eta': 'η', 'theta': 'θ', 'vartheta': 'ϑ',
  'iota': 'ι', 'kappa': 'κ', 'varkappa': 'ϰ', 'lambda': 'λ', 'mu': 'μ',
  'nu': 'ν', 'xi': 'ξ', 'omicron': 'ο', 'pi': 'π', 'varpi': 'ϖ',
  'rho': 'ρ', 'varrho': 'ϱ', 'sigma': 'σ', 'varsigma': 'ς', 'tau': 'τ',
  'upsilon': 'υ', 'phi': 'ϕ', 'varphi': 'φ', 'chi': 'χ', 'psi': 'ψ',
  'omega': 'ω', 'digamma': 'ϝ',
  // Uppercase Greek
  'Gamma': 'Γ', 'Delta': 'Δ', 'Theta': 'Θ', 'Lambda': 'Λ', 'Xi': 'Ξ',
  'Pi': 'Π', 'Sigma': 'Σ', 'Upsilon': 'Υ', 'Phi': 'Φ', 'Psi': 'Ψ',
  'Omega': 'Ω',
  'varGamma': 'Γ', 'varDelta': 'Δ', 'varTheta': 'Θ', 'varLambda': 'Λ',
  'varXi': 'Ξ', 'varPi': 'Π', 'varSigma': 'Σ', 'varUpsilon': 'Υ',
  'varPhi': 'Φ', 'varPsi': 'Ψ', 'varOmega': 'Ω',
  // Hebrew
  'aleph': 'ℵ', 'beth': 'ℶ', 'gimel': 'ℷ', 'daleth': 'ℸ',
  // Letterlike & misc mathords
  'hbar': 'ℏ', 'hslash': 'ℏ', 'ell': 'ℓ', 'Re': 'ℜ', 'Im': 'ℑ',
  'wp': '℘', 'weierp': '℘', 'imath': 'ı', 'jmath': 'ȷ', 'mho': '℧',
  'Finv': 'Ⅎ', 'Game': '⅁', 'Bbbk': '𝕜', 'eth': 'ð', 'backprime': '‵',
  'prime': '′', 'emptyset': '∅', 'varnothing': '∅', 'nabla': '∇',
  'partial': '∂', 'infty': '∞', 'forall': '∀', 'exists': '∃', 'nexists': '∄',
  'complement': '∁', 'top': '⊤', 'bot': '⊥', 'angle': '∠',
  'measuredangle': '∡', 'sphericalangle': '∢', 'triangle': '△',
  'triangledown': '▽', 'bigtriangleup': '△', 'bigtriangledown': '▽',
  'square': '□', 'Box': '□', 'blacksquare': '■', 'lozenge': '◊',
  'blacklozenge': '⧫', 'diamond': '⋄', 'Diamond': '◊', 'clubsuit': '♣',
  'diamondsuit': '♢', 'heartsuit': '♡', 'spadesuit': '♠', 'flat': '♭',
  'natural': '♮', 'sharp': '♯', 'surd': '√', 'degree': '°', 'circ': '∘',
  'bullet': '•', 'textbullet': '•', 'checkmark': '✓', 'maltese': '✠',
  'yen': '¥', 'circledR': '®', 'circledS': 'Ⓢ', 'dag': '†', 'dagger': '†',
  'ddag': '‡', 'ddagger': '‡', 'P': '¶', 'S': '§', 'copyright': '©',
  'pounds': '£', 'sterling': '£', 'neg': '¬', 'lnot': '¬',
  // Binary operators
  'pm': '±', 'mp': '∓', 'times': '×', 'div': '÷', 'cdot': '·', 'cdotp': '·',
  'ast': '∗', 'star': '⋆', 'bigstar': '★', 'setminus': '∖', 'smallsetminus': '∖',
  'wr': '≀', 'oplus': '⊕', 'ominus': '⊖', 'otimes': '⊗', 'oslash': '⊘',
  'odot': '⊙', 'circledcirc': '⊚', 'circledast': '⊛', 'circleddash': '⊝',
  'boxplus': '⊞', 'boxminus': '⊟', 'boxtimes': '⊠', 'boxdot': '⊡',
  'cup': '∪', 'cap': '∩', 'uplus': '⊎', 'sqcap': '⊓', 'sqcup': '⊔',
  'vee': '∨', 'lor': '∨', 'wedge': '∧', 'land': '∧', 'Cup': '⋓', 'Cap': '⋒',
  'doublecup': '⋓', 'doublecap': '⋒', 'curlyvee': '⋎', 'curlywedge': '⋏',
  'barwedge': '⊼', 'veebar': '⊻', 'doublebarwedge': '⩞',
  'triangleleft': '◁', 'triangleright': '▷', 'lhd': '⊲', 'rhd': '⊳',
  'unlhd': '⊴', 'unrhd': '⊵', 'amalg': '⨿', 'dotplus': '∔', 'ltimes': '⋉',
  'rtimes': '⋊', 'leftthreetimes': '⋋', 'rightthreetimes': '⋌',
  'intercal': '⊺', 'divideontimes': '⋇', 'centerdot': '⋅', 'bmod': 'mod',
  'and': '∧', 'or': '∨',
  // Big operators (also recognized as bigOp in parser)
  'sum': '∑', 'prod': '∏', 'coprod': '∐', 'int': '∫', 'intop': '∫',
  'iint': '∬', 'iiint': '∭', 'iiiint': '⨌', 'oint': '∮', 'oiint': '∯',
  'oiiint': '∰', 'bigcup': '⋃', 'bigcap': '⋂', 'biguplus': '⨄',
  'bigsqcup': '⨆', 'bigvee': '⋁', 'bigwedge': '⋀', 'bigoplus': '⨁',
  'bigotimes': '⨂', 'bigodot': '⨀', 'smallint': '∫',
  // Relations
  'leq': '≤', 'le': '≤', 'geq': '≥', 'ge': '≥', 'leqslant': '⩽',
  'geqslant': '⩾', 'leqq': '≦', 'geqq': '≧', 'neq': '≠', 'ne': '≠',
  'equiv': '≡', 'sim': '∼', 'simeq': '≃', 'approx': '≈', 'approxeq': '≊',
  'cong': '≅', 'ncong': '≇', 'asymp': '≍', 'doteq': '≐', 'doteqdot': '≑',
  'fallingdotseq': '≒', 'risingdotseq': '≓', 'eqcirc': '≖', 'circeq': '≗',
  'triangleq': '≜', 'propto': '∝', 'varpropto': '∝', 'll': '≪', 'gg': '≫',
  'lll': '⋘', 'ggg': '⋙', 'lessdot': '⋖', 'gtrdot': '⋗', 'lesseqgtr': '⋚',
  'gtreqless': '⋛', 'lesseqqgtr': '⪋', 'gtreqqless': '⪌', 'lessgtr': '≶',
  'gtrless': '≷', 'prec': '≺', 'succ': '≻', 'preceq': '⪯', 'succeq': '⪰',
  'preccurlyeq': '≼', 'succcurlyeq': '≽', 'precsim': '≾', 'succsim': '≿',
  'in': '∈', 'notin': '∉', 'ni': '∋', 'owns': '∋', 'notni': '∌',
  'subset': '⊂', 'supset': '⊃', 'subseteq': '⊆', 'supseteq': '⊇',
  'subseteqq': '⫅', 'supseteqq': '⫆', 'Subset': '⋐', 'Supset': '⋑',
  'sqsubset': '⊏', 'sqsupset': '⊐', 'sqsubseteq': '⊑', 'sqsupseteq': '⊒',
  'nsubseteq': '⊈', 'nsupseteq': '⊉', 'subsetneq': '⊊', 'supsetneq': '⊋',
  'varsubsetneq': '⊊', 'varsupsetneq': '⊋', 'nless': '≮', 'ngtr': '≯',
  'nleq': '≰', 'ngeq': '≱', 'nleqslant': '≰', 'ngeqslant': '≱',
  'nsim': '≁', 'nmid': '∤', 'nparallel': '∦', 'nprec': '⊀', 'nsucc': '⊁',
  'nvdash': '⊬', 'nvDash': '⊭', 'nVdash': '⊮', 'nVDash': '⊯',
  'vdash': '⊢', 'dashv': '⊣', 'vDash': '⊨', 'Vdash': '⊩', 'Vvdash': '⊪',
  'VDash': '⊫', 'models': '⊨', 'perp': '⊥', 'parallel': '∥', 'mid': '∣',
  'shortmid': '∣', 'shortparallel': '∥', 'bowti': '⋈', 'bowtie': '⋈',
  'Join': '⋈', 'smile': '⌣', 'frown': '⌢', 'between': '≬', 'pitchfork': '⋔',
  'therefore': '∴', 'because': '∵', 'colon': ':', 'backepsilon': '϶',
  'thicksim': '∼', 'thickapprox': '≈', 'backsimeq': '⋍', 'bumpeq': '≏',
  'Bumpeq': '≎', 'eqsim': '≂', 'multimap': '⊸', 'coloneqq': '≔',
  'eqqcolon': '≕', 'Coloneqq': '⩴', 'dblcolon': '∷',
  'lessapprox': '⪅', 'gtrapprox': '⪆', 'lesssim': '≲', 'gtrsim': '≳',
  'precapprox': '⪷', 'succapprox': '⪸',
  // Arrows
  'to': '→', 'rightarrow': '→', 'gets': '←', 'leftarrow': '←',
  'leftrightarrow': '↔', 'Rightarrow': '⇒', 'Leftarrow': '⇐',
  'Leftrightarrow': '⇔', 'longrightarrow': '⟶', 'longleftarrow': '⟵',
  'longleftrightarrow': '⟷', 'Longrightarrow': '⟹', 'Longleftarrow': '⟸',
  'Longleftrightarrow': '⟺', 'implies': '⟹', 'impliedby': '⟸', 'iff': '⟺',
  'mapsto': '↦', 'longmapsto': '⟼', 'uparrow': '↑', 'downarrow': '↓',
  'updownarrow': '↕', 'Uparrow': '⇑', 'Downarrow': '⇓', 'Updownarrow': '⇕',
  'nearrow': '↗', 'searrow': '↘', 'swarrow': '↙', 'nwarrow': '↖',
  'hookrightarrow': '↪', 'hookleftarrow': '↩', 'rightharpoonup': '⇀',
  'rightharpoondown': '⇁', 'leftharpoonup': '↼', 'leftharpoondown': '↽',
  'rightleftharpoons': '⇌', 'leftrightharpoons': '⇋', 'leadsto': '⇝',
  'rightsquigarrow': '⇝', 'leftrightsquigarrow': '↭', 'nrightarrow': '↛',
  'nleftarrow': '↚', 'nleftrightarrow': '↮', 'nRightarrow': '⇏',
  'nLeftarrow': '⇍', 'nLeftrightarrow': '⇎', 'twoheadrightarrow': '↠',
  'twoheadleftarrow': '↞', 'rightarrowtail': '↣', 'leftarrowtail': '↢',
  'curvearrowright': '↷', 'curvearrowleft': '↶', 'circlearrowright': '↻',
  'circlearrowleft': '↺', 'upharpoonright': '↾', 'upharpoonleft': '↿',
  'downharpoonright': '⇂', 'downharpoonleft': '⇃', 'Rrightarrow': '⇛',
  'Lleftarrow': '⇚', 'looparrowright': 'loop', 'multimapboth': '⧟',
  'restriction': '↾', 'dashrightarrow': '⇢', 'dashleftarrow': '⇠',
  'Rsh': '↱', 'Lsh': '↰', 'drsh': '↳', 'dlsh': '↲',
  'rightleftarrows': '⇄', 'leftrightarrows': '⇆', 'upuparrows': '⇈',
  'downdownarrows': '⇊', 'rightrightarrows': '⇉', 'leftleftarrows': '⇇',
  // Delimiters
  'langle': '⟨', 'rangle': '⟩', 'lfloor': '⌊', 'rfloor': '⌋',
  'lceil': '⌈', 'rceil': '⌉', 'lbrace': '{', 'rbrace': '}',
  'lbrack': '[', 'rbrack': ']', 'vert': '|', 'Vert': '‖', 'lVert': '‖',
  'rVert': '‖', 'lvert': '|', 'rvert': '|', 'backslash': '\\',
  'ulcorner': '⌜', 'urcorner': '⌝', 'llcorner': '⌞', 'lrcorner': '⌟',
  'lmoustache': '⎰', 'rmoustache': '⎱', 'lgroup': '⟮', 'rgroup': '⟯',
  'bracevert': '⎪', 'arrowvert': '│', 'Arrowvert': '║',
  // Dots & punctuation
  'cdots': '⋯', 'ldots': '…', 'dots': '…', 'dotsb': '⋯', 'dotsc': '…',
  'dotsi': '⋯', 'dotsm': '⋯', 'dotso': '…', 'vdots': '⋮', 'ddots': '⋱',
  'iddots': '⋰', 'mathellipsis': '…', 'textellipsis': '…',
  // Standard named operators / functions
  'sin': 'sin', 'cos': 'cos', 'tan': 'tan', 'cot': 'cot', 'sec': 'sec',
  'csc': 'csc', 'arcsin': 'arcsin', 'arccos': 'arccos', 'arctan': 'arctan',
  'arccot': 'arccot', 'arcsec': 'arcsec', 'arccsc': 'arccsc',
  'sinh': 'sinh', 'cosh': 'cosh', 'tanh': 'tanh', 'coth': 'coth',
  'sech': 'sech', 'csch': 'csch', 'log': 'log', 'ln': 'ln', 'lg': 'lg',
  'exp': 'exp', 'lim': 'lim', 'limsup': 'lim sup', 'liminf': 'lim inf',
  'max': 'max', 'min': 'min', 'sup': 'sup', 'inf': 'inf', 'det': 'det',
  'dim': 'dim', 'ker': 'ker', 'arg': 'arg', 'deg': 'deg', 'gcd': 'gcd',
  'hom': 'hom', 'Pr': 'Pr', 'lcm': 'lcm', 'sgn': 'sgn', 'Tr': 'Tr',
  'tr': 'tr', 'rank': 'rank', 'diag': 'diag', 'span': 'span',
  'injlim': 'inj lim', 'projlim': 'proj lim', 'varinjlim': 'lim→',
  'varprojlim': 'lim←', 'varlimsup': 'lim sup', 'varliminf': 'lim inf',
  // Common spacing / escaped punctuation
  'quad': '  ', 'qquad': '    ', 'enspace': ' ', 'thinspace': ' ',
  'medspace': ' ', 'thickspace': ' ', 'negthinspace': '',
  'negmedspace': '', 'negthickspace': '', 'nobreakspace': ' ',
  'space': ' ', 'textasciitilde': '~', 'textasciicircum': '^',
  'textbackslash': '\\', 'textbar': '|', 'textless': '<',
  'textgreater': '>', 'textunderscore': '_', 'textquotedblleft': '“',
  'textquotedblright': '”', 'textquoteleft': '‘', 'textquoteright': '’',
  'textendash': '–', 'textemdash': '—', 'textdegree': '°',
  'textdollar': r'$', 'textsterling': '£', 'textregistered': '®',
  'texttrademark': '™', 'textcopyright': '©', 'texteuro': '€',
  'LaTeX': 'LaTeX', 'TeX': 'TeX', 'KaTeX': 'KaTeX',
  // Extra aliases
  'iff2': '⇔', 'implies2': '⇒', 'Alpha': 'Α', 'Beta': 'Β', 'Epsilon': 'Ε',
  'Zeta': 'Ζ', 'Eta': 'Η', 'Iota': 'Ι', 'Kappa': 'Κ', 'Mu': 'Μ', 'Nu': 'Ν',
  'Omicron': 'Ο', 'Rho': 'Ρ', 'Tau': 'Τ', 'Chi': 'Χ', 'micro': 'µ',
  'omicron2': 'ο', 'emptyset2': '∅', 'angstrom': 'Å', 'AA': 'Å',
  'o': 'ø', 'O': 'Ø', 'ae': 'æ', 'AE': 'Æ', 'oe': 'œ', 'OE': 'Œ',
  'ss': 'ß', 'i': 'ı', 'j': 'ȷ', 'l': 'ł', 'L': 'Ł',
  'lnot2': '¬', 'percent': '%', 'dollar': r'$', 'ampersand': '&',
  'numbersign': '#', 'underscore': '_',
  'bra': '⟨', 'ket': '⟩',
  // Logical / lattice extras
  'land2': '∧', 'lor2': '∨', 'xor': '⊕', 'nand': '⊼', 'nor': '⊽',
  'equiv2': '≡', 'nequiv': '≢',
  // Operators with limits
  'argmax': 'arg max', 'argmin': 'arg min',
  // KaTeX texvc / HTML aliases
  'lang': '⟨', 'rang': '⟩', 'alef': 'ℵ', 'alefsym': 'ℵ', 'empty': '∅',
  'exist': '∃', 'infin': '∞', 'isin': '∈', 'plusmn': '±', 'sdot': '⋅',
  'sub': '⊂', 'sube': '⊆', 'supe': '⊇', 'sect': '§', 'thetasym': 'ϑ',
  'clubs': '♣', 'diamonds': '♢', 'hearts': '♡', 'spades': '♠',
  'Dagger': '‡', 'image': 'ℑ', 'real': 'ℜ',
  'N': 'ℕ', 'natnums': 'ℕ', 'Z': 'ℤ', 'Q': 'ℚ', 'R': 'ℝ', 'reals': 'ℝ',
  'Reals': 'ℝ', 'C': 'ℂ', 'cnums': 'ℂ', 'Complex': 'ℂ',
  'darr': '↓', 'dArr': '⇓', 'Darr': '⇓',
  'uarr': '↑', 'uArr': '⇑', 'Uarr': '⇑',
  'larr': '←', 'lArr': '⇐', 'Larr': '⇐',
  'rarr': '→', 'rArr': '⇒', 'Rarr': '⇒',
  'harr': '↔', 'hArr': '⇔', 'Harr': '⇔',
  'lrarr': '↔', 'lrArr': '⇔', 'Lrarr': '⇔',
  'cents': '¢', 'bull': '•', 'sstarf': '⋆', 'diam': '⋄',
  'part': '∂', 'or2': '∨', 'subnE': '⫋', 'supnE': '⫌',
  'lne': '⪇', 'gne': '⪈', 'nexist': '∄', 'rarrap': '⥵',
  'ang': '∠', 'coprod2': '∐', 'doteq2': '≐',
  'vert2': '|', 'Vert2': '‖', 'ldotp': '.', 'sim2': '∼',
  'bold': '', 'mathstrut': '', 'strut': '',
  'textcircled': '○', 'textsection': '§', 'textparagraph': '¶',
  'textbardbl': '‖', 'textbraceleft': '{', 'textbraceright': '}',
  'textampersand': '&', 'textpercent': '%', 'textnumbersign': '#',
  'textvisiblespace': '␣',
  // Additional AMS negated / rare relations from KaTeX spec
  'gvertneqq': '≩', 'lvertneqq': '≨', 'ngeqq': '≧̸',
  'nleqq': '≦̸', 'nshortmid': '∤', 'nshortparallel': '∦',
  'varsubsetneqq': '⫋', 'varsupsetneqq': '⫌', 'origof': '⊶', 'imageof': '⊷',
  'dotminus': '∸', 'multimapdotbothA': '⊶',
  // Geometric / set extras
  'varnothing2': '∅', 'setminus2': '∖', 'setminus3': '∖',
  'circ2': '∘', 'odot2': '⊙', 'oplus2': '⊕', 'otimes2': '⊗',
};

/// Operator commands that stack limits vertically in display mode.
const Set<String> kBigOpCommands = {
  'sum', 'prod', 'coprod', 'int', 'intop', 'iint', 'iiint', 'iiiint',
  'oint', 'oiint', 'oiiint', 'bigcup', 'bigcap', 'biguplus', 'bigsqcup',
  'bigvee', 'bigwedge', 'bigoplus', 'bigotimes', 'bigodot',
  'lim', 'limsup', 'liminf', 'max', 'min', 'sup', 'inf', 'det', 'Pr', 'gcd',
  'argmax', 'argmin', 'varinjlim', 'varprojlim', 'varlimsup', 'varliminf',
};

/// Integral-style operators (side limits by default in display & inline mode).
const Set<String> kIntegralOps = {
  'int', 'intop', 'iint', 'iiint', 'iiiint', 'oint', 'oiint', 'oiiint',
  'smallint',
};

/// Binary operator symbols that receive thin surrounding spacing.
const Set<String> kBinaryOpGlyphs = {
  '+', '-', '=', '±', '∓', '×', '·', '÷', '≤', '≥', '≠', '≈', '≡', '≅', '≃',
  '∼', '∝', '≪', '≫', '→', '←', '↔', '⇒', '⇐', '⇔', '⟶', '⟵', '⟷', '⟹',
  '⟸', '⟺', '↦', '⟼', '∈', '∉', '∋', '⊂', '⊆', '⊃', '⊇', '⊊', '⊋', '∪', '∩',
  '⊕', '⊗', '⊖', '⊘', '⊙', '∧', '∨', '⊢', '⊨', '≺', '≻', '⪯', '⪰', '≔',
};

/// Blackboard bold (`\mathbb`) mapping for ASCII letters and digits.
const Map<String, String> kBlackboardBold = {
  'A': '𝔸', 'B': '𝔹', 'C': 'ℂ', 'D': '𝔻', 'E': '𝔼', 'F': '𝔽', 'G': '𝔾',
  'H': 'ℍ', 'I': '𝕀', 'J': '𝕁', 'K': '𝕂', 'L': '𝕃', 'M': '𝕄', 'N': 'ℕ',
  'O': '𝕆', 'P': 'ℙ', 'Q': 'ℚ', 'R': 'ℝ', 'S': '𝕊', 'T': '𝕋', 'U': '𝕌',
  'V': '𝕍', 'W': '𝕎', 'X': '𝕏', 'Y': '𝕐', 'Z': 'ℤ',
  'k': '𝕜', '0': '𝟘', '1': '𝟙', '2': '𝟚', '3': '𝟛', '4': '𝟜', '5': '𝟝',
  '6': '𝟞', '7': '𝟟', '8': '𝟠', '9': '𝟡',
};

/// Calligraphic (`\mathcal`) mapping for uppercase ASCII letters.
const Map<String, String> kCalligraphic = {
  'A': '𝒜', 'B': 'ℬ', 'C': '𝒞', 'D': '𝒟', 'E': 'ℰ', 'F': 'ℱ', 'G': '𝒢',
  'H': 'ℋ', 'I': 'ℐ', 'J': '𝒥', 'K': '𝒦', 'L': 'ℒ', 'M': 'ℳ', 'N': '𝒩',
  'O': '𝒪', 'P': '𝒫', 'Q': '𝒬', 'R': 'ℛ', 'S': '𝒮', 'T': '𝒯', 'U': '𝒰',
  'V': '𝒱', 'W': '𝒲', 'X': '𝒳', 'Y': '𝒴', 'Z': '𝒵',
};

/// Script (`\mathscr`) mapping (reusing Unicode mathematical script block).
const Map<String, String> kScript = kCalligraphic;

/// Fraktur (`\mathfrak`) mapping.
const Map<String, String> kFraktur = {
  'A': '𝔄', 'B': '𝔅', 'C': 'ℭ', 'D': '𝔇', 'E': '𝔈', 'F': '𝔉', 'G': '𝔊',
  'H': 'ℌ', 'I': 'ℑ', 'J': '𝔍', 'K': '𝔎', 'L': '𝔏', 'M': '𝔐', 'N': '𝔑',
  'O': '𝔒', 'P': '𝔓', 'Q': '𝔔', 'R': 'ℜ', 'S': '𝔖', 'T': '𝔗', 'U': '𝔘',
  'V': '𝔙', 'W': '𝔚', 'X': '𝔛', 'Y': '𝔜', 'Z': 'ℨ',
  'a': '𝔞', 'b': '𝔟', 'c': '𝔠', 'd': '𝔡', 'e': '𝔢', 'f': '𝔣', 'g': '𝔤',
  'h': '𝔥', 'i': '𝔦', 'j': '𝔧', 'k': '𝔨', 'l': '𝔩', 'm': '𝔪', 'n': '𝔫',
  'o': '𝔬', 'p': '𝔭', 'q': '𝔮', 'r': '𝔯', 's': '𝔰', 't': '𝔱', 'u': '𝔲',
  'v': '𝔳', 'w': '𝔴', 'x': '𝔵', 'y': '𝔶', 'z': '𝔷',
};

String applyMathAlphabet(String raw, Map<String, String> table) {
  final buf = StringBuffer();
  for (final rune in raw.runes) {
    final ch = String.fromCharCode(rune);
    buf.write(table[ch] ?? ch);
  }
  return buf.toString();
}

/// Named colors supported by KaTeX (`\color`, `\textcolor`, `\colorbox`,
/// `\fcolorbox`). Also parses `#RGB`, `#RRGGBB`, and `RGB`/`rgb` specs.
const Map<String, Color> kLatexColors = {
  'black': Color(0xFF000000),
  'white': Color(0xFFFFFFFF),
  'red': Color(0xFFDC2626),
  'green': Color(0xFF16A34A),
  'blue': Color(0xFF2563EB),
  'cyan': Color(0xFF06B6D4),
  'magenta': Color(0xFFD946EF),
  'yellow': Color(0xFFEAB308),
  'gray': Color(0xFF6B7280),
  'grey': Color(0xFF6B7280),
  'darkgray': Color(0xFF374151),
  'lightgray': Color(0xFFD1D5DB),
  'brown': Color(0xFF92400E),
  'lime': Color(0xFF84CC16),
  'olive': Color(0xFF65A30D),
  'orange': Color(0xFFEA580C),
  'pink': Color(0xFFEC4899),
  'purple': Color(0xFF9333EA),
  'teal': Color(0xFF0D9488),
  'violet': Color(0xFF7C3AED),
  'navy': Color(0xFF1E3A8A),
  'maroon': Color(0xFF7F1D1D),
  'aqua': Color(0xFF06B6D4),
  'fuchsia': Color(0xFFD946EF),
  'silver': Color(0xFF9CA3AF),
  'gold': Color(0xFFD97706),
  'indigo': Color(0xFF4F46E5),
  'crimson': Color(0xFFBE123C),
  'transparent': Color(0x00000000),
};

Color? parseLatexColor(String raw, {bool requireHashForHex = false}) {
  final c = raw.trim();
  if (c.isEmpty) return null;
  final named = kLatexColors[c.toLowerCase()];
  if (named != null) return named;
  if (requireHashForHex && !c.startsWith('#')) return null;
  final hex = c.startsWith('#') ? c.substring(1) : c;
  if (RegExp(r'^[0-9a-fA-F]{3}$').hasMatch(hex)) {
    final r = '${hex[0]}${hex[0]}';
    final g = '${hex[1]}${hex[1]}';
    final b = '${hex[2]}${hex[2]}';
    final v = int.tryParse('FF$r$g$b', radix: 16);
    return v == null ? null : Color(v);
  }
  if (RegExp(r'^[0-9a-fA-F]{6}$').hasMatch(hex)) {
    final v = int.tryParse('FF$hex', radix: 16);
    return v == null ? null : Color(v);
  }
  return null;
}

/// Supported LaTeX environments and their delimiter pairs.
const Map<String, ({String left, String right, bool isAlign, bool isArray})>
kLatexEnvironments = {
  'matrix': (left: '', right: '', isAlign: false, isArray: false),
  'pmatrix': (left: '(', right: ')', isAlign: false, isArray: false),
  'bmatrix': (left: '[', right: ']', isAlign: false, isArray: false),
  'Bmatrix': (left: '{', right: '}', isAlign: false, isArray: false),
  'vmatrix': (left: '|', right: '|', isAlign: false, isArray: false),
  'Vmatrix': (left: '‖', right: '‖', isAlign: false, isArray: false),
  'smallmatrix': (left: '', right: '', isAlign: false, isArray: false),
  'matrix*': (left: '', right: '', isAlign: false, isArray: false),
  'pmatrix*': (left: '(', right: ')', isAlign: false, isArray: false),
  'bmatrix*': (left: '[', right: ']', isAlign: false, isArray: false),
  'Bmatrix*': (left: '{', right: '}', isAlign: false, isArray: false),
  'vmatrix*': (left: '|', right: '|', isAlign: false, isArray: false),
  'Vmatrix*': (left: '‖', right: '‖', isAlign: false, isArray: false),
  'cases': (left: '{', right: '', isAlign: true, isArray: false),
  'dcases': (left: '{', right: '', isAlign: true, isArray: false),
  'rcases': (left: '', right: '}', isAlign: true, isArray: false),
  'drcases': (left: '', right: '}', isAlign: true, isArray: false),
  'aligned': (left: '', right: '', isAlign: true, isArray: false),
  'align': (left: '', right: '', isAlign: true, isArray: false),
  'align*': (left: '', right: '', isAlign: true, isArray: false),
  'alignedat': (left: '', right: '', isAlign: true, isArray: false),
  'alignat': (left: '', right: '', isAlign: true, isArray: false),
  'alignat*': (left: '', right: '', isAlign: true, isArray: false),
  'gathered': (left: '', right: '', isAlign: false, isArray: false),
  'gather': (left: '', right: '', isAlign: false, isArray: false),
  'gather*': (left: '', right: '', isAlign: false, isArray: false),
  'equation': (left: '', right: '', isAlign: false, isArray: false),
  'equation*': (left: '', right: '', isAlign: false, isArray: false),
  'split': (left: '', right: '', isAlign: true, isArray: false),
  'eqnarray': (left: '', right: '', isAlign: true, isArray: false),
  'eqnarray*': (left: '', right: '', isAlign: true, isArray: false),
  'array': (left: '', right: '', isAlign: false, isArray: true),
  'subarray': (left: '', right: '', isAlign: false, isArray: true),
  'CD': (left: '', right: '', isAlign: false, isArray: false),
};

/// Resolves a delimiter token (e.g. `(`, `\{`, `\langle`, `.`) to its display
/// character (empty string for `.`).
String resolveDelimiterGlyph(String token) {
  final t = token.trim();
  if (t.isEmpty || t == '.') return '';
  if (t == r'\{' || t == '{') return '{';
  if (t == r'\}' || t == '}') return '}';
  if (t == r'\|' || t == 'Vert' || t == r'\Vert' || t == r'\lVert' || t == r'\rVert') {
    return '‖';
  }
  if (t == r'\vert' || t == r'\lvert' || t == r'\rvert' || t == '|') return '|';
  if (t == r'\langle' || t == 'langle') return '⟨';
  if (t == r'\rangle' || t == 'rangle') return '⟩';
  if (t == r'\lfloor' || t == 'lfloor') return '⌊';
  if (t == r'\rfloor' || t == 'rfloor') return '⌋';
  if (t == r'\lceil' || t == 'lceil') return '⌈';
  if (t == r'\rceil' || t == 'rceil') return '⌉';
  if (t == r'\backslash' || t == 'backslash') return '\\';
  if (t == r'\uparrow' || t == 'uparrow') return '↑';
  if (t == r'\downarrow' || t == 'downarrow') return '↓';
  if (t == r'\updownarrow' || t == 'updownarrow') return '↕';
  if (t == r'\Uparrow' || t == 'Uparrow') return '⇑';
  if (t == r'\Downarrow' || t == 'Downarrow') return '⇓';
  if (t == r'\Updownarrow' || t == 'Updownarrow') return '⇕';
  if (t == r'\lgroup' || t == 'lgroup') return '(';
  if (t == r'\rgroup' || t == 'rgroup') return ')';
  if (t == r'\lbrack' || t == 'lbrack') return '[';
  if (t == r'\rbrack' || t == 'rbrack') return ']';
  if (t == r'\lbrace' || t == 'lbrace') return '{';
  if (t == r'\rbrace' || t == 'rbrace') return '}';
  if (t == r'\ulcorner') return '⌜';
  if (t == r'\urcorner') return '⌝';
  if (t == r'\llcorner') return '⌞';
  if (t == r'\lrcorner') return '⌟';
  return t;
}

/// Valid TeX length unit pattern (`pt`, `em`, `ex`, `px`, `mm`, `cm`, `in`, `mu`).
final RegExp kLatexLengthRe = RegExp(
  r'^[+-]?(?:\d+\.?\d*|\.\d+)\s*(?:pt|pc|in|bp|cm|mm|dd|cc|sp|px|em|ex|mu)$',
);

/// Converts a valid TeX length string to approximate logical pixels (`em` base).
double? parseLatexLengthPx(String raw, {double emPx = 16.0}) {
  final s = raw.trim();
  final m = RegExp(
    r'^([+-]?(?:\d+\.?\d*|\.\d+))\s*(pt|pc|in|bp|cm|mm|dd|cc|sp|px|em|ex|mu)$',
  ).firstMatch(s);
  if (m == null) return null;
  final val = double.tryParse(m.group(1)!) ?? 0.0;
  return switch (m.group(2)!) {
    'em' => val * emPx,
    'ex' => val * emPx * 0.45,
    'mu' => val * emPx / 18.0,
    'px' => val,
    'pt' => val * 1.333,
    'pc' => val * 16.0,
    'bp' => val * 1.333,
    'in' => val * 96.0,
    'cm' => val * 37.795,
    'mm' => val * 3.7795,
    'dd' => val * 1.422,
    'cc' => val * 17.07,
    'sp' => val / 49152.0,
    _ => val,
  };
}
