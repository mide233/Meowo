part of 'markdown_text.dart';

class _MarkdownModelBuilder {
  final List<MarkdownBlock> blocks = [];
  int _inlineSpanCount = 0;

  void _checkDepth(int depth) {
    if (depth > kMaxRichMarkdownNestingDepth) {
      throw const _MarkdownFallbackSignal(MarkdownFallbackReason.tooDeep);
    }
  }

  void _addBlock(MarkdownBlock block) {
    if (blocks.length >= kMaxRichMarkdownBlocks) {
      throw const _MarkdownFallbackSignal(MarkdownFallbackReason.tooManyBlocks);
    }
    blocks.add(block);
  }

  void addBlockNodes(
    List<md.Node> nodes, {
    required int quoteDepth,
    required int indentLevel,
    required int depth,
  }) {
    _checkDepth(depth);
    for (final node in nodes) {
      if (node is md.Text) {
        if (node.text.isEmpty) continue;
        _addBlock(
          MarkdownParagraphBlock(
            [MarkdownInline(node.text)],
            quoteDepth: quoteDepth,
            indentLevel: indentLevel,
          ),
        );
      } else if (node is md.Element) {
        addBlockElement(
          node,
          quoteDepth: quoteDepth,
          indentLevel: indentLevel,
          depth: depth,
        );
      }
    }
  }

  void addBlockElement(
    md.Element element, {
    required int quoteDepth,
    required int indentLevel,
    required int depth,
  }) {
    _checkDepth(depth);
    final children = element.children ?? const <md.Node>[];
    switch (element.tag) {
      case 'p':
        final rawText = element.textContent.trim();
        if (rawText.length > 4 &&
            rawText.startsWith(r'$$') &&
            rawText.endsWith(r'$$')) {
          final expr = rawText.substring(2, rawText.length - 2).trim();
          if (expr.isNotEmpty && !expr.contains(r'$$')) {
            _addBlock(
              MarkdownMathBlock(
                expr,
                quoteDepth: quoteDepth,
                indentLevel: indentLevel,
              ),
            );
            break;
          }
        }
        _addBlock(
          MarkdownParagraphBlock(
            _convertInlineNodes(children, depth: depth + 1),
            quoteDepth: quoteDepth,
            indentLevel: indentLevel,
          ),
        );
      case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
        final level = int.parse(element.tag.substring(1));
        _addBlock(
          MarkdownHeadingBlock(
            level: level,
            inlines: _convertInlineNodes(children, depth: depth + 1),
            quoteDepth: quoteDepth,
            indentLevel: indentLevel,
          ),
        );
      case 'pre':
        _addBlock(
          _codeBlockFromPre(
            element,
            quoteDepth: quoteDepth,
            indentLevel: indentLevel,
          ),
        );
      case 'blockquote':
        addBlockNodes(
          children,
          quoteDepth: quoteDepth + 1,
          indentLevel: indentLevel,
          depth: depth + 1,
        );
      case 'ul':
        _addList(
          element,
          ordered: false,
          quoteDepth: quoteDepth,
          indentLevel: indentLevel,
          depth: depth + 1,
        );
      case 'ol':
        _addList(
          element,
          ordered: true,
          quoteDepth: quoteDepth,
          indentLevel: indentLevel,
          depth: depth + 1,
        );
      case 'hr':
        _addBlock(
          MarkdownHorizontalRuleBlock(
            quoteDepth: quoteDepth,
            indentLevel: indentLevel,
          ),
        );
      case 'table':
        _addTable(
          element,
          quoteDepth: quoteDepth,
          indentLevel: indentLevel,
          depth: depth + 1,
        );
      default:
        if (children.any(
          (child) => child is md.Element && _blockTags.contains(child.tag),
        )) {
          addBlockNodes(
            children,
            quoteDepth: quoteDepth,
            indentLevel: indentLevel,
            depth: depth + 1,
          );
        } else {
          final text = element.textContent;
          if (text.isNotEmpty) {
            _addBlock(
              MarkdownParagraphBlock(
                [MarkdownInline(text)],
                quoteDepth: quoteDepth,
                indentLevel: indentLevel,
              ),
            );
          }
        }
    }
  }

  MarkdownCodeBlock _codeBlockFromPre(
    md.Element pre, {
    required int quoteDepth,
    required int indentLevel,
  }) {
    var code = pre.textContent;
    String? language;
    final children = pre.children ?? const <md.Node>[];
    if (children.length == 1 && children.first is md.Element) {
      final codeElement = children.first as md.Element;
      if (codeElement.tag == 'code') {
        code = codeElement.textContent;
        final className = codeElement.attributes['class'];
        if (className != null && className.startsWith('language-')) {
          language = className.substring('language-'.length);
        }
      }
    }
    if (code.endsWith('\n')) {
      code = code.substring(0, code.length - 1);
    }
    return MarkdownCodeBlock(
      code: code,
      language: language,
      quoteDepth: quoteDepth,
      indentLevel: indentLevel,
    );
  }

  void _addTable(
    md.Element table, {
    required int quoteDepth,
    required int indentLevel,
    required int depth,
  }) {
    for (final child in table.children ?? const <md.Node>[]) {
      if (child is! md.Element) continue;
      if (child.tag == 'thead' || child.tag == 'tbody') {
        final header = child.tag == 'thead';
        for (final rowNode in child.children ?? const <md.Node>[]) {
          if (rowNode is md.Element && rowNode.tag == 'tr') {
            _addTableRow(
              rowNode,
              header: header,
              quoteDepth: quoteDepth,
              indentLevel: indentLevel,
              depth: depth + 1,
            );
          }
        }
      } else if (child.tag == 'tr') {
        _addTableRow(
          child,
          header: false,
          quoteDepth: quoteDepth,
          indentLevel: indentLevel,
          depth: depth + 1,
        );
      }
    }
  }

  void _addTableRow(
    md.Element row, {
    required bool header,
    required int quoteDepth,
    required int indentLevel,
    required int depth,
  }) {
    final cells = <List<MarkdownInline>>[];
    for (final cellNode in row.children ?? const <md.Node>[]) {
      if (cellNode is! md.Element) continue;
      if (cellNode.tag != 'th' && cellNode.tag != 'td') continue;
      final bold = header || cellNode.tag == 'th';
      cells.add(
        _convertInlineNodes(
          cellNode.children ?? const <md.Node>[],
          bold: bold,
          depth: depth + 1,
        ),
      );
    }
    if (cells.isEmpty) return;
    _addBlock(
      MarkdownTableRowBlock(
        cells: cells,
        header: header,
        quoteDepth: quoteDepth,
        indentLevel: indentLevel,
      ),
    );
  }

  void _addList(
    md.Element list, {
    required bool ordered,
    required int quoteDepth,
    required int indentLevel,
    required int depth,
  }) {
    final start = ordered
        ? (int.tryParse(list.attributes['start'] ?? '') ?? 1)
        : 1;
    var number = start;
    for (final child in list.children ?? const <md.Node>[]) {
      if (child is! md.Element || child.tag != 'li') continue;
      _addListItem(
        child,
        ordered: ordered,
        number: ordered ? number : null,
        quoteDepth: quoteDepth,
        indentLevel: indentLevel,
        depth: depth + 1,
      );
      if (ordered) number++;
    }
  }

  void _addListItem(
    md.Element item, {
    required bool ordered,
    required int? number,
    required int quoteDepth,
    required int indentLevel,
    required int depth,
  }) {
    _checkDepth(depth);
    final rawChildren = item.children ?? const <md.Node>[];
    final children = <md.Node>[];
    bool? checked;
    var consumedLeadingInput = false;
    for (final node in rawChildren) {
      if (!consumedLeadingInput && _isTaskInput(node)) {
        checked = _isCheckedInput(node as md.Element);
        consumedLeadingInput = true;
        continue;
      }
      children.add(node);
    }
    if (checked == null && children.isNotEmpty) {
      final first = children.first;
      if (first is md.Element && first.tag == 'p') {
        final paragraphChildren = first.children;
        if (paragraphChildren != null &&
            paragraphChildren.isNotEmpty &&
            _isTaskInput(paragraphChildren.first)) {
          checked = _isCheckedInput(paragraphChildren.first as md.Element);
        }
      }
    }
    final kind = checked != null
        ? MarkdownListKind.task
        : (ordered ? MarkdownListKind.ordered : MarkdownListKind.unordered);
    final marker = switch (kind) {
      MarkdownListKind.task => checked! ? '[x]' : '[ ]',
      MarkdownListKind.ordered => '${number ?? 1}.',
      MarkdownListKind.unordered => '•',
    };
    var markerEmitted = false;
    final pending = <md.Node>[];

    void emitContent(List<MarkdownInline> inlines) {
      if (!markerEmitted) {
        markerEmitted = true;
        _addBlock(
          MarkdownListItemBlock(
            kind: kind,
            marker: marker,
            number: number,
            checked: checked,
            inlines: inlines,
            quoteDepth: quoteDepth,
            indentLevel: indentLevel,
          ),
        );
      } else {
        _addBlock(
          MarkdownParagraphBlock(
            inlines,
            quoteDepth: quoteDepth,
            indentLevel: indentLevel + 1,
          ),
        );
      }
    }

    void flushPending() {
      if (pending.isEmpty) return;
      final inlines = _convertInlineNodes(
        List<md.Node>.of(pending),
        depth: depth + 1,
      );
      pending.clear();
      if (inlines.isEmpty && markerEmitted) return;
      emitContent(inlines);
    }

    for (final child in children) {
      if (child is md.Element && _blockTags.contains(child.tag)) {
        flushPending();
        if (!markerEmitted && child.tag != 'p') {
          // Block-only list items keep their parent marker above child blocks.
          emitContent(const []);
        }
        switch (child.tag) {
          case 'p':
            var paragraphChildren = child.children ?? const <md.Node>[];
            if (paragraphChildren.isNotEmpty &&
                _isTaskInput(paragraphChildren.first)) {
              checked ??= _isCheckedInput(paragraphChildren.first as md.Element);
              paragraphChildren = paragraphChildren.sublist(1);
            }
            emitContent(
              _convertInlineNodes(paragraphChildren, depth: depth + 2),
            );
          case 'ul':
            _addList(
              child,
              ordered: false,
              quoteDepth: quoteDepth,
              indentLevel: indentLevel + 1,
              depth: depth + 1,
            );
          case 'ol':
            _addList(
              child,
              ordered: true,
              quoteDepth: quoteDepth,
              indentLevel: indentLevel + 1,
              depth: depth + 1,
            );
          case 'blockquote':
            addBlockNodes(
              child.children ?? const <md.Node>[],
              quoteDepth: quoteDepth + 1,
              indentLevel: indentLevel + 1,
              depth: depth + 1,
            );
          default:
            addBlockElement(
              child,
              quoteDepth: quoteDepth,
              indentLevel: indentLevel + 1,
              depth: depth + 1,
            );
        }
      } else {
        pending.add(child);
      }
    }
    flushPending();
    if (!markerEmitted) {
      emitContent(const []);
    }
  }

  List<MarkdownInline> _convertInlineNodes(
    List<md.Node> nodes, {
    bool bold = false,
    bool italic = false,
    bool strikethrough = false,
    bool code = false,
    bool underline = false,
    int depth = 0,
    bool trackBudget = true,
  }) {
    _checkDepth(depth);
    final raw = <MarkdownInline>[];
    void add(String text, {bool isMath = false, String? wikiLinkTarget}) {
      if (text.isEmpty) return;
      if (raw.length >= kMaxRichMarkdownInlineSpans * 4) {
        throw const _MarkdownFallbackSignal(MarkdownFallbackReason.complexity);
      }
      raw.add(
        MarkdownInline(
          text,
          bold: bold,
          italic: italic || isMath,
          strikethrough: strikethrough,
          code: code,
          underline: underline,
          math: isMath,
          wikiLinkTarget: wikiLinkTarget,
        ),
      );
    }

    void addWithWikiLinksAndMath(String text) {
      if (code || (!text.contains('[[') && !text.contains(r'$'))) {
        add(text);
        return;
      }
      var i = 0;
      var plainStart = 0;
      while (i < text.length) {
        final ch = text[i];
        if (ch == r'\' && i + 1 < text.length) {
          i += 2;
          continue;
        }
        // Parse inline math ($...$ / $$...$$) before [[...]] so LaTeX brackets
        // like $f([[x]])$ stay intact math.
        if (ch == r'$') {
          final isDouble = i + 1 < text.length && text[i + 1] == r'$';
          final delim = isDouble ? r'$$' : r'$';
          final contentStart = i + delim.length;
          final close = text.indexOf(delim, contentStart);
          if (close > contentStart) {
            final expr = text.substring(contentStart, close);
            final validSingle =
                isDouble ||
                (!expr.startsWith(' ') &&
                    !expr.endsWith(' ') &&
                    !expr.contains('\n'));
            if (validSingle && expr.trim().isNotEmpty) {
              if (i > plainStart) add(text.substring(plainStart, i));
              add(renderLatexToUnicode(expr), isMath: true);
              i = close + delim.length;
              plainStart = i;
              continue;
            }
          }
        }
        if (ch == '[' && i + 1 < text.length && text[i + 1] == '[') {
          final close = text.indexOf(']]', i + 2);
          if (close > i + 2) {
            final nextOpen = text.indexOf('[[', i + 2);
            if (nextOpen == -1 || nextOpen > close) {
              final inner = text.substring(i + 2, close);
              if (!inner.contains('[') &&
                  !inner.contains(']') &&
                  !inner.contains('\n') &&
                  !inner.contains('\r')) {
                final bar = inner.indexOf('|');
                final target =
                    (bar >= 0 ? inner.substring(0, bar) : inner).trim();
                final alias = bar >= 0 ? inner.substring(bar + 1).trim() : null;
                if (target.isNotEmpty) {
                  if (i > plainStart) {
                    add(text.substring(plainStart, i));
                  }
                  final label = formatWikiLinkDisplayLabel(
                    target,
                    alias: alias,
                  );
                  add('→ $label', wikiLinkTarget: target);
                  i = close + 2;
                  plainStart = i;
                  continue;
                }
              }
            }
          }
        }
        i++;
      }
      if (plainStart < text.length) {
        add(text.substring(plainStart));
      }
    }

    final pendingText = StringBuffer();
    void flushPendingText() {
      if (pendingText.isEmpty) return;
      addWithWikiLinksAndMath(pendingText.toString());
      pendingText.clear();
    }

    for (final node in nodes) {
      if (node is md.Text) {
        pendingText.write(node.text);
      } else if (node is md.Element) {
        flushPendingText();
        final children = node.children ?? const <md.Node>[];
        switch (node.tag) {
          case 'strong':
            raw.addAll(
              _convertInlineNodes(
                children,
                bold: true,
                italic: italic,
                strikethrough: strikethrough,
                code: code,
                underline: underline,
                depth: depth + 1,
                trackBudget: false,
              ),
            );
          case 'em':
            raw.addAll(
              _convertInlineNodes(
                children,
                bold: bold,
                italic: true,
                strikethrough: strikethrough,
                code: code,
                underline: underline,
                depth: depth + 1,
                trackBudget: false,
              ),
            );
          case 'del' || 's' || 'strike':
            raw.addAll(
              _convertInlineNodes(
                children,
                bold: bold,
                italic: italic,
                strikethrough: true,
                code: code,
                underline: underline,
                depth: depth + 1,
                trackBudget: false,
              ),
            );
          case 'code':
            raw.addAll(
              _convertInlineNodes(
                children,
                bold: bold,
                italic: italic,
                strikethrough: strikethrough,
                code: true,
                underline: underline,
                depth: depth + 1,
                trackBudget: false,
              ),
            );
          case 'a':
            raw.addAll(
              _convertInlineNodes(
                children,
                bold: bold,
                italic: italic,
                strikethrough: strikethrough,
                code: code,
                underline: true,
                depth: depth + 1,
                trackBudget: false,
              ),
            );
          case 'img':
            add(node.attributes['alt'] ?? '');
          case 'br':
            add('\n');
          case 'input':
            add(_isCheckedInput(node) ? '[x]' : '[ ]');
          default:
            add(node.textContent);
        }
      }
    }
    flushPendingText();
    final merged = _mergeInlines(raw);
    if (trackBudget) {
      _inlineSpanCount += merged.length;
      if (_inlineSpanCount > kMaxRichMarkdownInlineSpans) {
        throw const _MarkdownFallbackSignal(MarkdownFallbackReason.complexity);
      }
    }
    return merged;
  }
}

List<MarkdownInline> _mergeInlines(List<MarkdownInline> raw) {
  final merged = <MarkdownInline>[];
  StringBuffer? buffer;

  void flush(MarkdownInline style) {
    final current = buffer;
    if (current == null) return;
    merged.add(
      MarkdownInline(
        current.toString(),
        bold: style.bold,
        italic: style.italic,
        strikethrough: style.strikethrough,
        code: style.code,
        underline: style.underline,
        math: style.math,
        wikiLinkTarget: style.wikiLinkTarget,
      ),
    );
    buffer = null;
  }

  MarkdownInline? activeStyle;
  for (final inline in raw) {
    if (inline.text.isEmpty) continue;
    if (activeStyle != null && activeStyle.hasSameStyleAs(inline)) {
      buffer!.write(inline.text);
    } else {
      if (activeStyle != null) flush(activeStyle);
      activeStyle = inline;
      buffer = StringBuffer()..write(inline.text);
    }
  }
  if (activeStyle != null) flush(activeStyle);
  return List.unmodifiable(merged);
}

/// Plain-text semantics projection derived from the rich Markdown model.
///
/// Unlike [plainTextFromMarkdown], inline emphasis/strikethrough/code markers
/// are removed from parsed rich text while fallback inputs keep the legacy
/// projection.
String plainTextForSemantics(String markdown) {
  final document = parseMarkdownDocument(markdown);
  if (document.isFallback) return plainTextFromMarkdown(markdown);
  final parts = <String>[];
  for (final block in document.blocks) {
    final text = switch (block) {
      MarkdownParagraphBlock() => block.plainText,
      MarkdownHeadingBlock() => block.plainText,
      MarkdownListItemBlock() =>
        '${block.marker} ${block.plainText}'.trim(),
      MarkdownCodeBlock() => block.code,
      MarkdownTableRowBlock() => block.cellTexts.join(' | '),
      MarkdownHorizontalRuleBlock() => '',
      MarkdownMathBlock() => renderLatexToUnicode(block.latex),
    };
    if (text.isNotEmpty) parts.add(text);
  }
  return parts.join('\n');
}

bool _isTaskInput(md.Node node) {
  if (node is! md.Element || node.tag != 'input') return false;
  return node.attributes['type'] == 'checkbox';
}

bool _isCheckedInput(md.Element input) {
  final checked = input.attributes['checked'];
  return checked != null && checked != 'false';
}

TextAlign _textAlignFor(TextAlignment align) => switch (align) {
  TextAlignment.center => TextAlign.center,
  TextAlignment.right => TextAlign.right,
  TextAlignment.left => TextAlign.left,
};

