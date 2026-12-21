import '../../core/models.dart';

/// Pure Anki-compatible RFC-4180 TSV (`Front\tBack[\tDeck]`) serializer &
/// parser for zero-dependency flashcard interoperability with Anki Desktop,
/// Obsidian, and spreadsheets while keeping LaTeX commands (`\neq`, `\nabla`)
/// 100% intact.
String exportFlashcardsToTsv(Iterable<FlashcardModel> cards) {
  final lines = <String>[];
  String encodeCell(String raw) {
    final clean = raw
        .replaceAll('\x00', '')
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .trim();
    if (clean.contains('\t') ||
        clean.contains('\n') ||
        clean.contains('"')) {
      return '"${clean.replaceAll('"', '""')}"';
    }
    return clean;
  }

  for (final card in cards) {
    final front = encodeCell(card.frontMarkdown);
    final back = encodeCell(card.backMarkdown);
    final deck = encodeCell(card.deck.replaceAll('\n', ' '));
    if (front.isEmpty || back.isEmpty) continue;
    lines.add(deck.isEmpty ? '$front\t$back' : '$front\t$back\t$deck');
  }
  return lines.join('\n');
}

/// Parses RFC-4180 tab-separated records (`Front\tBack[\tDeck]`) into validated
/// drafts. Supports quoted multi-line cells (`"..."` with `""` escapes), skips
/// blank lines and `#` comment headers, normalizes CRLF/CR, strips NUL bytes,
/// and never mangles LaTeX macros such as `\neq` or `\nabla`.
List<({String front, String back, String deck})> parseFlashcardsFromTsv(
  String raw,
) {
  final src = raw
      .replaceAll('\x00', '')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n');
  final records = <List<({String text, bool quoted})>>[];
  var row = <({String text, bool quoted})>[];
  final buf = StringBuffer();
  var inQuotes = false;
  var fieldQuoted = false;
  var atFieldStart = true;

  void finishField() {
    row.add((text: buf.toString(), quoted: fieldQuoted));
    buf.clear();
    inQuotes = false;
    fieldQuoted = false;
    atFieldStart = true;
  }

  void finishRow() {
    if (row.isNotEmpty || buf.isNotEmpty || fieldQuoted) {
      finishField();
      records.add(row);
      row = <({String text, bool quoted})>[];
    }
  }

  for (var i = 0; i < src.length; i++) {
    final ch = src[i];
    if (inQuotes) {
      if (ch == '"') {
        if (i + 1 < src.length && src[i + 1] == '"') {
          buf.write('"');
          i++;
        } else {
          inQuotes = false;
        }
      } else {
        buf.write(ch);
      }
      continue;
    }
    if (atFieldStart && ch == '"') {
      inQuotes = true;
      fieldQuoted = true;
      atFieldStart = false;
      continue;
    }
    if (ch == '\t') {
      finishField();
      continue;
    }
    if (ch == '\n') {
      finishRow();
      continue;
    }
    atFieldStart = false;
    buf.write(ch);
  }
  finishRow();

  final out = <({String front, String back, String deck})>[];
  for (final rec in records) {
    if (rec.isEmpty) continue;
    final firstTrimmed = rec.first.text.trim();
    if (!rec.first.quoted &&
        (firstTrimmed.isEmpty && rec.length == 1 ||
            firstTrimmed.startsWith('#'))) {
      continue;
    }
    if (rec.length < 2) continue;
    final front = truncateUtf8Bytes(
      _decodeCell(rec[0]).trim(),
      32000,
    );
    final back = truncateUtf8Bytes(
      _decodeCell(rec[1]).trim(),
      64000,
    );
    final deck = rec.length >= 3
        ? truncateUtf8Bytes(
            _decodeCell(rec[2]).replaceAll('\n', ' ').trim(),
            60,
            suffix: '',
          )
        : '';
    if (front.isEmpty || back.isEmpty) continue;
    out.add((front: front, back: back, deck: deck));
  }
  return out;
}

String _decodeCell(({String text, bool quoted}) cell) {
  if (cell.quoted) return cell.text;
  // For unquoted hand-typed TSV lines, decode standalone `\n` escapes while
  // preserving LaTeX commands (`\neq`, `\nabla`, `\nu`, `\not`, etc.).
  final s = cell.text;
  if (!s.contains(r'\n')) return s;
  final out = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (s[i] == r'\' && i + 1 < s.length && s[i + 1] == 'n') {
      final nextIsLowerLatex =
          i + 2 < s.length && _isLowerAscii(s.codeUnitAt(i + 2));
      if (!nextIsLowerLatex) {
        out.write('\n');
        i++;
        continue;
      }
    }
    out.write(s[i]);
  }
  return out.toString();
}

bool _isLowerAscii(int code) => code >= 0x61 && code <= 0x7A;
