import '../../core/models.dart';

/// Markdown punctuation escaped in bookmark export fields so titles, labels
/// and generated tokens cannot inject formatting or new lines.
const String _markdownEscapes = r'\`*_{}[]()#+-.!|>~<';

/// Normalizes line separators (CRLF, CR, LF, U+2028, U+2029) to single
/// spaces and backslash-escapes Markdown punctuation.
String escapeBookmarksMarkdown(String value) {
  final buffer = StringBuffer();
  final runes = value.runes.toList(growable: false);
  for (var i = 0; i < runes.length; i++) {
    final rune = runes[i];
    if (rune == 0x0D || rune == 0x0A || rune == 0x2028 || rune == 0x2029) {
      if (rune == 0x0D && i + 1 < runes.length && runes[i + 1] == 0x0A) {
        i++;
      }
      buffer.write(' ');
      continue;
    }
    final char = String.fromCharCode(rune);
    if (_markdownEscapes.contains(char)) {
      buffer.write('\\');
    }
    buffer.write(char);
  }
  return buffer.toString();
}

/// Generates the clipboard Markdown for [bookmarks].
///
/// The exact output contract is:
///
/// ```
/// # <escaped title> — <escaped heading>
///
/// - <escaped pageToken> · <escaped kindLabel> — <escaped label>
/// ```
///
/// Orphan bookmarks (whose page id is missing from [pages]) are skipped.
/// Duplicate page ids keep the first bookmark, entries are sorted by document
/// page index ascending (stable for ties), and an empty title falls back to
/// [untitled]. A label suffix is only emitted for non-blank labels. Returns
/// an empty string when no valid bookmark remains.
String bookmarksMarkdown({
  required String title,
  required List<PageSummary> pages,
  required List<BookmarkEntry> bookmarks,
  required String heading,
  required String untitled,
  required String sourceLabel,
  required String noteLabel,
  required String Function(int pageIndex) pageTokenFor,
}) {
  final pagesById = <String, PageSummary>{
    for (final page in pages) page.id: page,
  };
  final seenPageIds = <String>{};
  final entries = <({PageSummary page, BookmarkEntry bookmark, int order})>[];
  var order = 0;
  for (final bookmark in bookmarks) {
    if (!seenPageIds.add(bookmark.pageId)) continue;
    final page = pagesById[bookmark.pageId];
    if (page == null) continue;
    entries.add((page: page, bookmark: bookmark, order: order++));
  }
  if (entries.isEmpty) return '';
  entries.sort((a, b) {
    final byIndex = a.page.index.compareTo(b.page.index);
    if (byIndex != 0) return byIndex;
    return a.order.compareTo(b.order);
  });
  final lines = <String>[
    '# ${escapeBookmarksMarkdown(title.trim().isEmpty ? untitled : title)}'
        ' — ${escapeBookmarksMarkdown(heading)}',
    '',
  ];
  for (final entry in entries) {
    final page = entry.page;
    final bookmark = entry.bookmark;
    final token = escapeBookmarksMarkdown(pageTokenFor(page.index));
    final kind = escapeBookmarksMarkdown(
      page.isNotePage ? noteLabel : sourceLabel,
    );
    final label = bookmark.label.trim().isEmpty
        ? ''
        : ' — ${escapeBookmarksMarkdown(bookmark.label)}';
    lines.add('- $token · $kind$label');
  }
  return lines.join('\n');
}
