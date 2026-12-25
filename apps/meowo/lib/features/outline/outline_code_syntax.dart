import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../l10n/l10n.dart';
import '../../ui/surfaces.dart';
import '../../ui/tokens.dart';

/// Lightweight syntax highlighter for Outline code blocks (zero external deps,
/// theme-aware light & dark palettes).
class OutlineCodeSyntax {
  static const List<String> commonLanguages = [
    '',
    'dart',
    'typescript',
    'javascript',
    'python',
    'cpp',
    'c',
    'rust',
    'go',
    'java',
    'kotlin',
    'swift',
    'sql',
    'bash',
    'json',
    'yaml',
    'markdown',
    'html',
    'css',
  ];

  static final Set<String> _keywords = {
    'abstract', 'as', 'async', 'await', 'bool', 'break', 'case', 'catch',
    'class', 'const', 'continue', 'def', 'default', 'do', 'double', 'else',
    'enum', 'export', 'extends', 'false', 'final', 'finally', 'float', 'fn',
    'for', 'from', 'func', 'function', 'if', 'impl', 'implements', 'import',
    'in', 'int', 'interface', 'is', 'late', 'let', 'match', 'namespace', 'new',
    'null', 'nullptr', 'override', 'package', 'private', 'pub', 'public',
    'required', 'return', 'select', 'static', 'struct', 'super', 'switch',
    'this', 'throw', 'true', 'try', 'type', 'typedef', 'using', 'val', 'var',
    'void', 'where', 'while', 'with', 'yield',
    'CREATE', 'TABLE', 'SELECT', 'FROM', 'WHERE', 'INSERT', 'INTO', 'UPDATE',
    'DELETE', 'JOIN', 'ON', 'AND', 'OR', 'NOT', 'NULL', 'PRIMARY', 'KEY',
  };

  static const Set<String> _hashCommentLangs = {
    'python', 'py', 'bash', 'sh', 'shell', 'zsh', 'yaml', 'yml', 'ruby', 'rb',
    'toml', 'perl', 'r',
  };

  static const Set<String> _dashCommentLangs = {
    'sql', 'lua', 'haskell', 'hs',
  };

  static final Map<int, RegExp> _tokenReCache = {};

  static RegExp _tokenReFor(String language) {
    final norm = language.trim().toLowerCase();
    final useHash = _hashCommentLangs.contains(norm);
    final useDash = _dashCommentLangs.contains(norm);
    final key = (useHash ? 1 : 0) | (useDash ? 2 : 0);
    return _tokenReCache.putIfAbsent(key, () {
      final comments = <String>[r'//[^\n]*'];
      if (useHash) comments.add(r'#[^\n]*');
      if (useDash) comments.add(r'--[^\n]*');
      return RegExp(
        '(${comments.join('|')})'
        r'|("(?:\\.|[^"\\])*"|' "'" r"(?:\\.|[^'\\])*'" r'|`(?:\\.|[^`\\])*`)'
        r'|(\b\d+(?:\.\d+)?\b)'
        r'|(\b[A-Za-z_][A-Za-z0-9_]*\b)',
      );
    });
  }

  static TextSpan highlight(
    String code,
    String language, {
    required bool dark,
    required TextStyle baseStyle,
  }) {
    final commentColor =
        dark ? const Color(0xFF7D8590) : const Color(0xFF6B7280);
    final stringColor =
        dark ? const Color(0xFFA5D6FF) : const Color(0xFF0F766E);
    final numberColor =
        dark ? const Color(0xFFF2CC60) : const Color(0xFFB45309);
    final keywordColor =
        dark ? const Color(0xFFFF7B72) : const Color(0xFF1D4ED8);

    final re = _tokenReFor(language);
    final spans = <InlineSpan>[];
    var cursor = 0;
    for (final m in re.allMatches(code)) {
      if (m.start > cursor) {
        spans.add(
          TextSpan(text: code.substring(cursor, m.start), style: baseStyle),
        );
      }
      final tok = m.group(0)!;
      if (m.group(1) != null) {
        spans.add(
          TextSpan(
            text: tok,
            style: baseStyle.copyWith(
              color: commentColor,
              fontStyle: FontStyle.italic,
            ),
          ),
        );
      } else if (m.group(2) != null) {
        spans.add(
          TextSpan(text: tok, style: baseStyle.copyWith(color: stringColor)),
        );
      } else if (m.group(3) != null) {
        spans.add(
          TextSpan(text: tok, style: baseStyle.copyWith(color: numberColor)),
        );
      } else if (m.group(4) != null && _keywords.contains(tok)) {
        spans.add(
          TextSpan(
            text: tok,
            style: baseStyle.copyWith(
              color: keywordColor,
              fontWeight: FontWeight.w600,
            ),
          ),
        );
      } else {
        spans.add(TextSpan(text: tok, style: baseStyle));
      }
      cursor = m.end;
    }
    if (cursor < code.length) {
      spans.add(TextSpan(text: code.substring(cursor), style: baseStyle));
    }
    return TextSpan(style: baseStyle, children: spans);
  }
}

class OutlineCodeBlockWidget extends StatefulWidget {
  const OutlineCodeBlockWidget({
    super.key,
    required this.language,
    required this.code,
    required this.readOnly,
    required this.onLanguageChanged,
    required this.onCodeChanged,
    required this.onCopyFeedback,
    this.bufferVersion = 0,
    this.findQuery = '',
    this.isActiveFind = false,
  });

  final String language;
  final String code;
  final bool readOnly;
  final ValueChanged<String> onLanguageChanged;
  final ValueChanged<String> onCodeChanged;
  final VoidCallback onCopyFeedback;
  final int bufferVersion;
  final String findQuery;
  final bool isActiveFind;

  @override
  State<OutlineCodeBlockWidget> createState() => _OutlineCodeBlockWidgetState();
}

class _OutlineCodeBlockWidgetState extends State<OutlineCodeBlockWidget> {
  late final _CodeEditingController _controller;
  Timer? _copyTimer;
  bool _wrapLines = true;
  bool _copied = false;

  @override
  void initState() {
    super.initState();
    _controller = _CodeEditingController(
      text: widget.code,
      language: widget.language,
      findQuery: widget.findQuery,
      isActiveFind: widget.isActiveFind,
    );
  }

  @override
  void didUpdateWidget(covariant OutlineCodeBlockWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controller.language = widget.language;
    _controller.findQuery = widget.findQuery;
    _controller.isActiveFind = widget.isActiveFind;
    if (oldWidget.bufferVersion != widget.bufferVersion &&
        _controller.text != widget.code) {
      final prevOffset = _controller.selection.extentOffset;
      final clamped = prevOffset < 0
          ? widget.code.length
          : prevOffset.clamp(0, widget.code.length);
      _controller.value = TextEditingValue(
        text: widget.code,
        selection: TextSelection.collapsed(offset: clamped),
      );
    }
  }

  @override
  void dispose() {
    _copyTimer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: _controller.text));
    if (!mounted) return;
    _copyTimer?.cancel();
    setState(() => _copied = true);
    widget.onCopyFeedback();
    _copyTimer = Timer(const Duration(seconds: 2), () {
      _copyTimer = null;
      if (mounted) setState(() => _copied = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final l10n = context.l10n;
    final dark = scheme.brightness == Brightness.dark;
    final bg = MeowoSurface.blockColor(scheme);
    final headerBg = MeowoSurface.insetColor(scheme);
    final knownLangs = OutlineCodeSyntax.commonLanguages.contains(widget.language)
        ? OutlineCodeSyntax.commonLanguages
        : [...OutlineCodeSyntax.commonLanguages, widget.language];

    return Container(
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(MeowoRadius.sm),
        border: Border.all(color: MeowoSurface.dividerColor(scheme)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Container(
            constraints: const BoxConstraints(minHeight: 36),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
            color: headerBg,
            child: Row(
              children: [
                if (!widget.readOnly)
                  DropdownButtonHideUnderline(
                    child: DropdownButton<String>(
                      value: widget.language,
                      isDense: true,
                      style: TextStyle(
                        fontSize: MeowoType.caption,
                        fontFamily: 'monospace',
                        color: scheme.onSurfaceVariant,
                      ),
                      items: [
                        for (final lang in knownLangs)
                          DropdownMenuItem(
                            value: lang,
                            child: Text(
                              lang.isEmpty ? l10n.outlineCodePlainText : lang,
                            ),
                          ),
                      ],
                      onChanged: (v) => widget.onLanguageChanged(v ?? ''),
                    ),
                  )
                else
                  Text(
                    widget.language.isEmpty
                        ? l10n.outlineCodePlainText
                        : widget.language,
                    style: TextStyle(
                      fontSize: MeowoType.caption,
                      fontFamily: 'monospace',
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                const Spacer(),
                IconButton(
                  iconSize: MeowoIconSize.xs,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  tooltip: _wrapLines
                      ? l10n.outlineCodeNoWrap
                      : l10n.outlineCodeWrapLines,
                  icon: Icon(
                    _wrapLines ? Icons.wrap_text_rounded : Icons.notes_rounded,
                    color: scheme.onSurfaceVariant,
                  ),
                  onPressed: () => setState(() => _wrapLines = !_wrapLines),
                ),
                IconButton(
                  iconSize: MeowoIconSize.xs,
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                  tooltip: l10n.outlineCodeCopy,
                  icon: Icon(
                    _copied ? Icons.check_rounded : Icons.content_copy_rounded,
                    color: _copied ? scheme.primary : scheme.onSurfaceVariant,
                  ),
                  onPressed: _copy,
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: _wrapLines
                ? _buildEditor(dark, scheme, l10n)
                : LayoutBuilder(
                    builder: (context, constraints) {
                      final longestLine = widget.code
                          .split('\n')
                          .fold<int>(0, (m, l) => l.length > m ? l.length : m);
                      final estimatedW = (longestLine * 8.6 + 32.0)
                          .clamp(constraints.maxWidth, 2400.0);
                      return SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: SizedBox(
                          width: estimatedW,
                          child: _buildEditor(dark, scheme, l10n),
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildEditor(bool dark, ColorScheme scheme, AppLocalizations l10n) {
    final style = TextStyle(
      fontFamily: 'monospace',
      fontSize: 13.5,
      height: 1.55,
      color: scheme.onSurface,
    );
    if (widget.readOnly) {
      final baseSpan = OutlineCodeSyntax.highlight(
        widget.code,
        widget.language,
        dark: dark,
        baseStyle: style,
      );
      return SelectableText.rich(
        _applyFindHighlightToSpan(
          baseSpan,
          widget.findQuery,
          scheme,
          widget.isActiveFind,
        ),
      );
    }
    return TextField(
      controller: _controller,
      maxLines: null,
      style: style,
      keyboardType: TextInputType.multiline,
      decoration: MeowoSurface.borderlessInputDecoration(
        hintText: l10n.outlineCodeHint,
        contentPadding: EdgeInsets.zero,
      ),
      onChanged: widget.onCodeChanged,
    );
  }
}

TextSpan _applyFindHighlightToSpan(
  TextSpan root,
  String query,
  ColorScheme scheme,
  bool isActiveBlock,
) {
  final q = query.trim();
  if (q.isEmpty) return root;
  final pattern = RegExp(RegExp.escape(q), caseSensitive: false);
  final bg = isActiveBlock
      ? scheme.tertiary.withValues(alpha: 0.42)
      : scheme.tertiaryContainer.withValues(alpha: 0.65);

  TextSpan transform(TextSpan node, TextStyle? inherited) {
    final effective = inherited?.merge(node.style) ?? node.style;
    final text = node.text;
    final children = node.children;
    if (text != null && text.isNotEmpty) {
      final matches = pattern.allMatches(text);
      if (matches.isEmpty && children == null) return node;
      final out = <InlineSpan>[];
      var pos = 0;
      for (final m in matches) {
        if (m.start == m.end) continue;
        if (m.start > pos) {
          out.add(TextSpan(text: text.substring(pos, m.start), style: node.style));
        }
        out.add(
          TextSpan(
            text: text.substring(m.start, m.end),
            style: (effective ?? const TextStyle()).copyWith(backgroundColor: bg),
          ),
        );
        pos = m.end;
      }
      if (pos < text.length) {
        out.add(TextSpan(text: text.substring(pos), style: node.style));
      }
      if (children != null) {
        for (final c in children) {
          out.add(c is TextSpan ? transform(c, effective) : c);
        }
      }
      return TextSpan(style: node.style, children: out);
    }
    if (children == null || children.isEmpty) return node;
    return TextSpan(
      style: node.style,
      children: [
        for (final c in children) c is TextSpan ? transform(c, effective) : c,
      ],
    );
  }

  return transform(root, root.style);
}

class _CodeEditingController extends TextEditingController {
  _CodeEditingController({
    super.text,
    required this.language,
    this.findQuery = '',
    this.isActiveFind = false,
  });
  String language;
  String findQuery;
  bool isActiveFind;
  TextSpan? _cachedSpan;
  Object? _cachedKey;

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final base = style ?? const TextStyle(fontFamily: 'monospace', fontSize: 13.5);
    final raw = text;
    final composingValid =
        withComposing && value.composing.isValid && !value.composing.isCollapsed;
    final q = findQuery.trim();
    final key = (
      raw,
      composingValid ? value.composing : TextRange.empty,
      language,
      dark,
      base,
      q,
      isActiveFind,
    );
    if (_cachedSpan != null && _cachedKey == key) {
      return _cachedSpan!;
    }
    final TextSpan rawRes;
    if (composingValid && raw.isNotEmpty) {
      final cStart = value.composing.start.clamp(0, raw.length);
      final cEnd = value.composing.end.clamp(cStart, raw.length);
      rawRes = TextSpan(
        style: base,
        children: [
          if (cStart > 0)
            OutlineCodeSyntax.highlight(
              raw.substring(0, cStart),
              language,
              dark: dark,
              baseStyle: base,
            ),
          if (cEnd > cStart)
            TextSpan(
              text: raw.substring(cStart, cEnd),
              style: base.copyWith(decoration: TextDecoration.underline),
            ),
          if (cEnd < raw.length)
            OutlineCodeSyntax.highlight(
              raw.substring(cEnd),
              language,
              dark: dark,
              baseStyle: base,
            ),
        ],
      );
    } else {
      rawRes = OutlineCodeSyntax.highlight(
        raw,
        language,
        dark: dark,
        baseStyle: base,
      );
    }
    final res = q.isEmpty
        ? rawRes
        : _applyFindHighlightToSpan(rawRes, q, scheme, isActiveFind);
    _cachedKey = key;
    _cachedSpan = res;
    return res;
  }
}
