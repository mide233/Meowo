import 'dart:math' as math;

import '../../core/outline_models.dart';
import 'outline_block_model.dart';

final RegExp _kHeadingRe = RegExp(r'^(#{1,4})\s+(.*)$');
final RegExp _kFenceOpenRe = RegExp(r'^ {0,3}(`{3,}|~{3,})[ \t]*(.*)$');
final RegExp _kDividerRe = RegExp(r'^\s*(?:---+|\*\*\*+|___+)\s*$');
final RegExp _kTodoRe = RegExp(r'^([ \t]*)[-*+]\s+\[([ xX])\]\s?(.*)$');
final RegExp _kBulletRe = RegExp(r'^([ \t]*)[-*+]\s+(.*)$');
final RegExp _kOrderedRe = RegExp(r'^([ \t]*)\d+[.)]\s+(.*)$');
final RegExp _kCalloutOpenRe = RegExp(
  r'^:::\s*(info|tip|success|warning|warn|danger|error)\s*$',
  caseSensitive: false,
);
final RegExp _kEmbedOpenRe = RegExp(r'^:::\s*embed\s+(.+)$', caseSensitive: false);
final RegExp _kImageRe = RegExp(
  r'^!\[((?:\\.|[^\]])*)\]\((\S+?)(?:\s+"([^"]*)")?\)\s*$',
);
final RegExp _kAttachmentRe = RegExp(
  r'^\[attachment:((?:\\.|[^|\]])*)\|(\d+)\|([^\]]*)\]\(([^)]+)\)\s*$',
);
final RegExp _kEscapedBodyDelimiterRe = RegExp(r'^\\+(?::::|\+\+\+)$');
final RegExp _kDetailsOpenRe = RegExp(r'^<details\b[^>]*>\s*$', caseSensitive: false);
final RegExp _kSummaryRe = RegExp(
  r'^\s*<summary>(.*?)</summary>\s*$',
  caseSensitive: false,
);
final RegExp _kTableSeparatorCellRe = RegExp(r'^:?-{1,}:?$');
final RegExp _kCjkCharRe = RegExp(
  r'[\u3040-\u30ff\u3400-\u4dbf\u4e00-\u9fff\uf900-\ufaff\uac00-\ud7af]',
);
final RegExp _kLatinWordRe = RegExp(r"[A-Za-z0-9_']+");

int _indentLevel(String ws) {
  var spaces = 0;
  for (final code in ws.codeUnits) {
    spaces += (code == 9) ? 2 : 1;
  }
  return (spaces ~/ 2).clamp(0, 5);
}

List<String> _splitTableRow(String line) {
  var s = line.trim();
  if (s.startsWith('|')) s = s.substring(1);
  if (s.endsWith('|') && !s.endsWith(r'\|')) s = s.substring(0, s.length - 1);
  final cells = <String>[];
  final buf = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (s[i] == r'\' && i + 1 < s.length && s[i + 1] == '|') {
      buf.write('|');
      i++;
    } else if (s[i] == '|') {
      cells.add(buf.toString().trim());
      buf.clear();
    } else {
      buf.write(s[i]);
    }
  }
  cells.add(buf.toString().trim());
  return cells;
}

bool _isTableSeparatorLine(String line) {
  if (!line.contains('-')) return false;
  final cells = _splitTableRow(line);
  if (cells.isEmpty) return false;
  return cells.every((c) => _kTableSeparatorCellRe.hasMatch(c.replaceAll(' ', '')));
}

TableColumnAlign _parseColAlign(String cell) {
  final c = cell.replaceAll(' ', '');
  final left = c.startsWith(':');
  final right = c.endsWith(':');
  if (left && right) return TableColumnAlign.center;
  if (right) return TableColumnAlign.right;
  return TableColumnAlign.left;
}

String _serializeColAlign(TableColumnAlign align) => switch (align) {
  TableColumnAlign.left => ':---',
  TableColumnAlign.center => ':---:',
  TableColumnAlign.right => '---:',
};

String _adaptiveFence(String code) {
  var longest = 0;
  var cur = 0;
  for (var i = 0; i < code.length; i++) {
    if (code.codeUnitAt(i) == 96) {
      cur++;
      if (cur > longest) longest = cur;
    } else {
      cur = 0;
    }
  }
  return '`' * math.max(3, longest + 1);
}

String _escapeBracketText(String raw) =>
    raw.replaceAll(r'\', r'\\').replaceAll(']', r'\]').replaceAll('|', r'\|');

String _unescapeBracketText(String raw) {
  final out = StringBuffer();
  for (var i = 0; i < raw.length; i++) {
    final ch = raw[i];
    if (ch == r'\' && i + 1 < raw.length) {
      final next = raw[i + 1];
      if (next == r'\' || next == ']' || next == '|') {
        out.write(next);
        i++;
        continue;
      }
    }
    out.write(ch);
  }
  return out.toString();
}

bool _isHorizontalWhitespace(int codeUnit) =>
    codeUnit == 0x20 || // space
    codeUnit == 0x09 || // tab
    codeUnit == 0x0B || // vertical tab
    codeUnit == 0x0C || // form feed
    codeUnit == 0xA0 || // NBSP
    codeUnit == 0x3000 || // ideographic space
    codeUnit == 0xFEFF; // BOM

String _escapeBodyLine(String line, String delimiter) {
  var start = 0;
  while (start < line.length && _isHorizontalWhitespace(line.codeUnitAt(start))) {
    start++;
  }
  var end = line.length;
  while (end > start && _isHorizontalWhitespace(line.codeUnitAt(end - 1))) {
    end--;
  }
  final core = line.substring(start, end);
  if (core == delimiter || _kEscapedBodyDelimiterRe.hasMatch(core)) {
    return '${line.substring(0, start)}\\${line.substring(start)}';
  }
  return line;
}

String _unescapeBodyLine(String line) {
  var start = 0;
  while (start < line.length && _isHorizontalWhitespace(line.codeUnitAt(start))) {
    start++;
  }
  var end = line.length;
  while (end > start && _isHorizontalWhitespace(line.codeUnitAt(end - 1))) {
    end--;
  }
  final core = line.substring(start, end);
  if (_kEscapedBodyDelimiterRe.hasMatch(core)) {
    return '${line.substring(0, start)}${core.substring(1)}${line.substring(end)}';
  }
  return line;
}

/// Parses Outline-flavored Markdown into a list of immutable [OutlineBlock]s.
List<OutlineBlock> parseOutlineMarkdown(String markdown) {
  if (markdown.isEmpty) {
    return [OutlineBlock(kind: OutlineBlockKind.paragraph)];
  }
  final lines = markdown.replaceAll('\r\n', '\n').replaceAll('\r', '\n').split('\n');
  final blocks = <OutlineBlock>[];
  var i = 0;

  while (i < lines.length) {
    final line = lines[i];
    final trimmed = line.trim();

    if (trimmed.isEmpty) {
      i++;
      continue;
    }

    // 1. Fenced code block (CommonMark: <=3 leading spaces, no backticks in backtick info string)
    final fenceMatch = _kFenceOpenRe.firstMatch(line);
    if (fenceMatch != null &&
        !(fenceMatch.group(1)!.startsWith('`') &&
            (fenceMatch.group(2) ?? '').contains('`'))) {
      final marker = fenceMatch.group(1)!;
      final lang = (fenceMatch.group(2) ?? '').trim();
      final body = <String>[];
      i++;
      while (i < lines.length) {
        final lt = lines[i].trim();
        if (lt.startsWith(marker[0] * marker.length) && lt.replaceAll(marker[0], '').isEmpty) {
          i++;
          break;
        }
        body.add(lines[i]);
        i++;
      }
      blocks.add(
        OutlineBlock(
          kind: OutlineBlockKind.code,
          language: lang,
          text: body.join('\n'),
        ),
      );
      continue;
    }

    // 2. Display math block ($$ ... $$)
    if (trimmed.startsWith(r'$$')) {
      if (trimmed.length >= 4 && trimmed.endsWith(r'$$')) {
        blocks.add(
          OutlineBlock(
            kind: OutlineBlockKind.math,
            text: trimmed.substring(2, trimmed.length - 2).trim(),
          ),
        );
        i++;
        continue;
      }
      final body = <String>[];
      final afterOpen = trimmed.substring(2).trim();
      if (afterOpen.isNotEmpty) body.add(afterOpen);
      i++;
      while (i < lines.length) {
        final lt = lines[i].trim();
        if (lt == r'$$') {
          i++;
          break;
        }
        if (lt.endsWith(r'$$')) {
          final beforeClose = lt.substring(0, lt.length - 2).trim();
          if (beforeClose.isNotEmpty) body.add(beforeClose);
          i++;
          break;
        }
        body.add(lines[i]);
        i++;
      }
      blocks.add(OutlineBlock(kind: OutlineBlockKind.math, text: body.join('\n')));
      continue;
    }

    // 3. Inline Table of Contents
    if (trimmed.toUpperCase() == '[TOC]') {
      blocks.add(OutlineBlock(kind: OutlineBlockKind.toc));
      i++;
      continue;
    }

    // 4. Embed card (`:::embed <target>` ... `:::`)
    final embedMatch = _kEmbedOpenRe.firstMatch(trimmed);
    if (embedMatch != null) {
      final target = embedMatch.group(1)!.trim();
      final body = <String>[];
      i++;
      while (i < lines.length && lines[i].trim() != ':::') {
        body.add(lines[i]);
        i++;
      }
      if (i < lines.length && lines[i].trim() == ':::') i++;
      final cleanBody = body.map(_unescapeBodyLine).toList();
      blocks.add(
        OutlineBlock(
          kind: OutlineBlockKind.embed,
          url: target,
          metaName: cleanBody.isNotEmpty ? cleanBody.first.trim() : '',
          text: cleanBody.length > 1
              ? cleanBody.sublist(1).join('\n').trim()
              : '',
        ),
      );
      continue;
    }

    // 5. Callout notice (`:::info|tip|warning|danger` ... `:::`)
    final calloutMatch = _kCalloutOpenRe.firstMatch(trimmed);
    if (calloutMatch != null) {
      final variant = CalloutVariant.parse(calloutMatch.group(1));
      final body = <String>[];
      i++;
      while (i < lines.length && lines[i].trim() != ':::') {
        body.add(lines[i]);
        i++;
      }
      if (i < lines.length && lines[i].trim() == ':::') i++;
      blocks.add(
        OutlineBlock(
          kind: OutlineBlockKind.callout,
          calloutVariant: variant,
          text: body.map(_unescapeBodyLine).join('\n'),
        ),
      );
      continue;
    }

    // 6. Collapsible toggle (`+++ Summary` ... `+++`)
    if (trimmed.startsWith('+++')) {
      final summary = trimmed.substring(3).trim();
      final body = <String>[];
      i++;
      while (i < lines.length && lines[i].trim() != '+++') {
        body.add(lines[i]);
        i++;
      }
      if (i < lines.length && lines[i].trim() == '+++') i++;
      blocks.add(
        OutlineBlock(
          kind: OutlineBlockKind.toggle,
          text: summary,
          secondaryText: body.map(_unescapeBodyLine).join('\n'),
          collapsed: false,
        ),
      );
      continue;
    }

    // 6b. HTML `<details><summary>...</summary>...</details>` toggle import compatibility
    if (_kDetailsOpenRe.hasMatch(trimmed)) {
      var summary = '';
      final body = <String>[];
      i++;
      while (i < lines.length && !lines[i].trim().toLowerCase().startsWith('</details')) {
        final sm = _kSummaryRe.firstMatch(lines[i]);
        if (sm != null && summary.isEmpty) {
          summary = sm.group(1)!.trim();
        } else {
          body.add(lines[i]);
        }
        i++;
      }
      if (i < lines.length) i++;
      blocks.add(
        OutlineBlock(
          kind: OutlineBlockKind.toggle,
          text: summary,
          secondaryText: body.join('\n').trim(),
          collapsed: true,
        ),
      );
      continue;
    }

    // 7. Divider
    if (_kDividerRe.hasMatch(line)) {
      blocks.add(OutlineBlock(kind: OutlineBlockKind.divider));
      i++;
      continue;
    }

    // 8. GFM Table
    if (line.contains('|') &&
        i + 1 < lines.length &&
        _isTableSeparatorLine(lines[i + 1])) {
      final header = _splitTableRow(line);
      final sepCells = _splitTableRow(lines[i + 1]);
      final cols = math.max(header.length, sepCells.length);
      final aligns = List<TableColumnAlign>.generate(
        cols,
        (c) => c < sepCells.length ? _parseColAlign(sepCells[c]) : TableColumnAlign.left,
      );
      List<String> pad(List<String> row) => List<String>.generate(
        cols,
        (c) => c < row.length ? row[c] : '',
      );
      final rows = <List<String>>[pad(header)];
      i += 2;
      while (i < lines.length && lines[i].trim().isNotEmpty && lines[i].contains('|')) {
        rows.add(pad(_splitTableRow(lines[i])));
        i++;
      }
      blocks.add(
        OutlineBlock(
          kind: OutlineBlockKind.table,
          rows: rows,
          alignments: aligns,
        ),
      );
      continue;
    }

    // 9. Image block
    final imgMatch = _kImageRe.firstMatch(trimmed);
    if (imgMatch != null) {
      final caption = _unescapeBracketText(imgMatch.group(1) ?? '');
      final url = imgMatch.group(2) ?? '';
      final opts = imgMatch.group(3) ?? '';
      var width = ImageWidthPreset.medium;
      var align = 'center';
      for (final part in opts.split(';')) {
        final kv = part.split('=');
        if (kv.length != 2) continue;
        final k = kv[0].trim();
        final v = kv[1].trim();
        if (k == 'w') width = ImageWidthPreset.parse(v);
        if (k == 'align' && (v == 'left' || v == 'center' || v == 'right')) {
          align = v;
        }
      }
      blocks.add(
        OutlineBlock(
          kind: OutlineBlockKind.image,
          text: caption,
          url: url,
          imageWidth: width,
          imageAlign: align,
        ),
      );
      i++;
      continue;
    }

    // 10. Attachment block
    final attMatch = _kAttachmentRe.firstMatch(trimmed);
    if (attMatch != null) {
      blocks.add(
        OutlineBlock(
          kind: OutlineBlockKind.attachment,
          metaName: _unescapeBracketText(attMatch.group(1) ?? 'file'),
          metaSize: int.tryParse(attMatch.group(2) ?? '0') ?? 0,
          metaMime: attMatch.group(3) ?? 'application/octet-stream',
          url: attMatch.group(4) ?? '',
        ),
      );
      i++;
      continue;
    }

    // 11. Heading (H1..H4)
    final headingMatch = _kHeadingRe.firstMatch(line);
    if (headingMatch != null) {
      final level = headingMatch.group(1)!.length;
      final kind = switch (level) {
        1 => OutlineBlockKind.heading1,
        2 => OutlineBlockKind.heading2,
        3 => OutlineBlockKind.heading3,
        _ => OutlineBlockKind.heading4,
      };
      blocks.add(OutlineBlock(kind: kind, text: headingMatch.group(2) ?? ''));
      i++;
      continue;
    }

    // 12. Todo checklist item (must check before bullet list!)
    final todoMatch = _kTodoRe.firstMatch(line);
    if (todoMatch != null) {
      blocks.add(
        OutlineBlock(
          kind: OutlineBlockKind.todoList,
          indent: _indentLevel(todoMatch.group(1) ?? ''),
          checked: todoMatch.group(2)!.toLowerCase() == 'x',
          text: todoMatch.group(3) ?? '',
        ),
      );
      i++;
      continue;
    }

    // 13. Bullet list item
    final bulletMatch = _kBulletRe.firstMatch(line);
    if (bulletMatch != null) {
      blocks.add(
        OutlineBlock(
          kind: OutlineBlockKind.bulletList,
          indent: _indentLevel(bulletMatch.group(1) ?? ''),
          text: bulletMatch.group(2) ?? '',
        ),
      );
      i++;
      continue;
    }

    // 14. Ordered list item
    final ordMatch = _kOrderedRe.firstMatch(line);
    if (ordMatch != null) {
      blocks.add(
        OutlineBlock(
          kind: OutlineBlockKind.orderedList,
          indent: _indentLevel(ordMatch.group(1) ?? ''),
          text: ordMatch.group(2) ?? '',
        ),
      );
      i++;
      continue;
    }

    // 15. Blockquote (collapse contiguous `>` lines into one block)
    if (trimmed.startsWith('>')) {
      final quoteLines = <String>[];
      while (i < lines.length && lines[i].trim().startsWith('>')) {
        var ql = lines[i].trim().substring(1);
        if (ql.startsWith(' ')) ql = ql.substring(1);
        quoteLines.add(ql);
        i++;
      }
      blocks.add(
        OutlineBlock(
          kind: OutlineBlockKind.blockquote,
          text: quoteLines.join('\n'),
        ),
      );
      continue;
    }

    // 16. Paragraph (keep consecutive plain text lines in one paragraph block)
    final para = <String>[line];
    i++;
    while (i < lines.length) {
      final next = lines[i];
      final nt = next.trim();
      if (nt.isEmpty ||
          _kHeadingRe.hasMatch(next) ||
          _kFenceOpenRe.hasMatch(nt) ||
          _kDividerRe.hasMatch(next) ||
          _kTodoRe.hasMatch(next) ||
          _kBulletRe.hasMatch(next) ||
          _kOrderedRe.hasMatch(next) ||
          _kCalloutOpenRe.hasMatch(nt) ||
          _kEmbedOpenRe.hasMatch(nt) ||
          _kDetailsOpenRe.hasMatch(nt) ||
          _kImageRe.hasMatch(nt) ||
          _kAttachmentRe.hasMatch(nt) ||
          nt.startsWith('>') ||
          nt.startsWith(r'$$') ||
          nt.startsWith('+++') ||
          nt.toUpperCase() == '[TOC]') {
        break;
      }
      if (next.contains('|') &&
          i + 1 < lines.length &&
          _isTableSeparatorLine(lines[i + 1])) {
        break;
      }
      para.add(next);
      i++;
    }
    blocks.add(
      OutlineBlock(kind: OutlineBlockKind.paragraph, text: para.join('\n')),
    );
  }

  return blocks.isEmpty ? [OutlineBlock(kind: OutlineBlockKind.paragraph)] : blocks;
}

/// Serializes [blocks] into clean, human-readable Outline-flavored Markdown.
String serializeOutlineBlocks(List<OutlineBlock> blocks) {
  if (blocks.isEmpty) return '';
  final out = StringBuffer();
  final orderedNumbers = computeOrderedListNumbers(blocks);

  for (var i = 0; i < blocks.length; i++) {
    final b = blocks[i];
    final prev = i > 0 ? blocks[i - 1] : null;
    if (prev != null) {
      // Compact spacing between consecutive list items; blank line otherwise.
      if (prev.isList && b.isList && prev.kind == b.kind) {
        out.write('\n');
      } else {
        out.write('\n\n');
      }
    }

    switch (b.kind) {
      case OutlineBlockKind.paragraph:
        out.write(b.text);
      case OutlineBlockKind.heading1:
        out.write('# ${b.text}');
      case OutlineBlockKind.heading2:
        out.write('## ${b.text}');
      case OutlineBlockKind.heading3:
        out.write('### ${b.text}');
      case OutlineBlockKind.heading4:
        out.write('#### ${b.text}');
      case OutlineBlockKind.bulletList:
        out.write('${'  ' * b.indent}- ${b.text}');
      case OutlineBlockKind.orderedList:
        final n = orderedNumbers[i] > 0 ? orderedNumbers[i] : 1;
        out.write('${'  ' * b.indent}$n. ${b.text}');
      case OutlineBlockKind.todoList:
        out.write('${'  ' * b.indent}- [${b.checked ? 'x' : ' '}] ${b.text}');
      case OutlineBlockKind.blockquote:
        final lines = b.text.split('\n');
        out.write(lines.map((l) => '> $l').join('\n'));
      case OutlineBlockKind.callout:
        final body = b.text
            .split('\n')
            .map((l) => _escapeBodyLine(l, ':::'))
            .join('\n');
        out.write(':::${b.calloutVariant.name}\n$body\n:::');
      case OutlineBlockKind.toggle:
        final body = b.secondaryText
            .split('\n')
            .map((l) => _escapeBodyLine(l, '+++'))
            .join('\n');
        out.write('+++ ${b.text}\n$body\n+++');
      case OutlineBlockKind.code:
        final fence = _adaptiveFence(b.text);
        out.write('$fence${b.language}\n${b.text}\n$fence');
      case OutlineBlockKind.table:
        final rows = b.rows.isEmpty
            ? [
                ['Column 1', 'Column 2'],
                ['', ''],
              ]
            : b.rows;
        final cols = rows.fold<int>(1, (m, r) => math.max(m, r.length));
        String fmtCell(String c) => c
            .replaceAll('|', r'\|')
            .replaceAll(RegExp(r'\r\n|\r|\n'), ' ');
        out.write('| ');
        out.write(
          List.generate(cols, (c) => fmtCell(c < rows[0].length ? rows[0][c] : '')).join(' | '),
        );
        out.write(' |\n| ');
        out.write(
          List.generate(
            cols,
            (c) => _serializeColAlign(
              c < b.alignments.length ? b.alignments[c] : TableColumnAlign.left,
            ),
          ).join(' | '),
        );
        out.write(' |');
        for (var r = 1; r < rows.length; r++) {
          out.write('\n| ');
          out.write(
            List.generate(cols, (c) => fmtCell(c < rows[r].length ? rows[r][c] : '')).join(' | '),
          );
          out.write(' |');
        }
      case OutlineBlockKind.divider:
        out.write('---');
      case OutlineBlockKind.math:
        out.write('\$\$\n${b.text}\n\$\$');
      case OutlineBlockKind.image:
        final opts = 'w=${b.imageWidth.name};align=${b.imageAlign}';
        out.write('![${_escapeBracketText(b.text)}](${b.url} "$opts")');
      case OutlineBlockKind.attachment:
        final safeName = _escapeBracketText(b.metaName);
        out.write('[attachment:$safeName|${b.metaSize}|${b.metaMime}](${b.url})');
      case OutlineBlockKind.toc:
        out.write('[TOC]');
      case OutlineBlockKind.embed:
        final meta = b.metaName
            .split('\n')
            .map((l) => _escapeBodyLine(l, ':::'))
            .join('\n');
        final body = b.text
            .split('\n')
            .map((l) => _escapeBodyLine(l, ':::'))
            .join('\n');
        out.write(':::embed ${b.url}');
        if (meta.isNotEmpty) out.write('\n$meta');
        if (body.isNotEmpty) out.write('\n$body');
        out.write('\n:::');
    }
  }
  return out.toString().replaceAll('\u200B', '');
}

List<OutlineHeadingAnchor> extractOutlineHeadings(List<OutlineBlock> blocks) {
  final headings = <OutlineHeadingAnchor>[];
  for (var i = 0; i < blocks.length; i++) {
    final b = blocks[i];
    if (!b.kind.isHeading) continue;
    final text = b.text.trim();
    if (text.isEmpty) continue;
    headings.add(
      OutlineHeadingAnchor(
        blockId: b.id,
        blockIndex: i,
        level: b.kind.headingLevel,
        text: text,
      ),
    );
  }
  return headings;
}

/// CJK-aware word counter matching the C++ core count semantics.
int countOutlineWords(List<OutlineBlock> blocks) {
  var total = 0;
  for (final b in blocks) {
    final text = b.plainTextForSearch;
    if (text.isEmpty) continue;
    total += _kCjkCharRe.allMatches(text).length;
    total += _kLatinWordRe.allMatches(text).length;
  }
  return total;
}
