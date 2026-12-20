import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/bookmarks_markdown.dart';

PageSummary _page(String id, int index, {bool note = false}) => PageSummary(
  id: id,
  index: index,
  width: 300,
  height: 400,
  background: PageBackground.blank,
  isNotePage: note,
  sourceIndex: note ? null : index,
  sourceAssetId: null,
  hasBody: false,
);

void main() {
  test('bookmarksMarkdown emits exact sorted, deduped, orphan-free output', () {
    final pages = [
      _page('p2', 2, note: true),
      _page('p0', 0),
      _page('p1', 1),
    ];
    final tokens = <String>['iv', '2', '12'];
    final requested = <int>[];
    final markdown = bookmarksMarkdown(
      title: 'My *Book*',
      pages: pages,
      bookmarks: const [
        BookmarkEntry(pageId: 'p2'),
        BookmarkEntry(pageId: 'p0', label: 'Intro #1'),
        BookmarkEntry(pageId: 'missing', label: 'Orphan'),
        BookmarkEntry(pageId: 'p0', label: 'Duplicate'),
        BookmarkEntry(pageId: 'p1'),
      ],
      heading: 'Bookmarks',
      untitled: 'Untitled',
      sourceLabel: 'Source',
      noteLabel: 'Note',
      pageTokenFor: (index) {
        requested.add(index);
        return tokens[index];
      },
    );
    expect(
      markdown,
      '# My \\*Book\\* — Bookmarks\n\n'
      '- iv · Source — Intro \\#1\n'
      '- 2 · Source\n'
      '- 12 · Note',
    );
    expect(requested, [0, 1, 2]);
    expect(markdown.startsWith('# '), isTrue);
    expect(markdown.endsWith('· Note'), isTrue);
  });

  test('bookmarksMarkdown falls back to untitled for empty or blank titles', () {
    final pages = [_page('p0', 0)];
    final bookmarks = const [BookmarkEntry(pageId: 'p0')];
    for (final title in ['', '   ']) {
      final markdown = bookmarksMarkdown(
        title: title,
        pages: pages,
        bookmarks: bookmarks,
        heading: 'Bookmarks',
        untitled: 'Untitled',
        sourceLabel: 'Source',
        noteLabel: 'Note',
        pageTokenFor: (_) => '1',
      );
      expect(markdown, '# Untitled — Bookmarks\n\n- 1 · Source');
    }
  });

  test('bookmarksMarkdown returns empty for empty and orphan-only lists', () {
    final pages = [_page('p0', 0)];
    var tokenCalls = 0;
    String tokenFor(int index) {
      tokenCalls++;
      return '$index';
    }

    expect(
      bookmarksMarkdown(
        title: 'Book',
        pages: pages,
        bookmarks: const [],
        heading: 'Bookmarks',
        untitled: 'Untitled',
        sourceLabel: 'Source',
        noteLabel: 'Note',
        pageTokenFor: tokenFor,
      ),
      '',
    );
    expect(
      bookmarksMarkdown(
        title: 'Book',
        pages: pages,
        bookmarks: const [
          BookmarkEntry(pageId: 'orphan', label: 'Gone'),
        ],
        heading: 'Bookmarks',
        untitled: 'Untitled',
        sourceLabel: 'Source',
        noteLabel: 'Note',
        pageTokenFor: tokenFor,
      ),
      '',
    );
    expect(tokenCalls, 0);
  });

  test('bookmarksMarkdown escapes punctuation and normalizes line separators', () {
    expect(
      escapeBookmarksMarkdown(
        r'a\b`c*d_e{f}g[h]i(j)k#l+m-n.o!p|q>r~s<t',
      ),
      r'a\\b\`c\*d\_e\{f\}g\[h\]i\(j\)k\#l\+m\-n\.o\!p\|q\>r\~s\<t',
    );
    expect(
      escapeBookmarksMarkdown('a\r\nb\rc\nd\u2028e\u2029f'),
      'a b c d e f',
    );
    final markdown = bookmarksMarkdown(
      title: 'T\n1',
      pages: [_page('p0', 0)],
      bookmarks: const [BookmarkEntry(pageId: 'p0', label: 'L *1*')],
      heading: 'H\r',
      untitled: 'Untitled',
      sourceLabel: 'Source',
      noteLabel: 'Note',
      pageTokenFor: (_) => 'p.1',
    );
    expect(
      markdown,
      '# T 1 — H \n\n- p\\.1 · Source — L \\*1\\*',
    );
  });

  test('bookmarksMarkdown omits whitespace-only labels', () {
    for (final label in ['   ', '\t\n', ' \u2028 ']) {
      final markdown = bookmarksMarkdown(
        title: 'Book',
        pages: [_page('p0', 0)],
        bookmarks: [BookmarkEntry(pageId: 'p0', label: label)],
        heading: 'Bookmarks',
        untitled: 'Untitled',
        sourceLabel: 'Source',
        noteLabel: 'Note',
        pageTokenFor: (_) => '1',
      );
      expect(markdown, '# Book — Bookmarks\n\n- 1 · Source');
    }
  });

  test('bookmarksMarkdown keeps bookmark order for equal page indexes', () {
    final pages = [_page('a', 7), _page('b', 7)];
    final markdown = bookmarksMarkdown(
      title: 'Book',
      pages: pages,
      bookmarks: const [
        BookmarkEntry(pageId: 'b', label: 'Second'),
        BookmarkEntry(pageId: 'a', label: 'First'),
      ],
      heading: 'Bookmarks',
      untitled: 'Untitled',
      sourceLabel: 'Source',
      noteLabel: 'Note',
      pageTokenFor: (_) => '7',
    );
    expect(
      markdown,
      '# Book — Bookmarks\n\n'
      '- 7 · Source — Second\n'
      '- 7 · Source — First',
    );
  });
}
