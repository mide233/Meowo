import 'dart:convert';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/save_batch.dart';
import 'package:meowo/features/editor/reader_page_labels.dart';

PageModel _page({
  String id = 'p1',
  String textContent = '',
  List<CanvasElement> elements = const [],
  List<PageLayer>? layers,
}) {
  return PageModel(
    id: id,
    index: 0,
    width: 300,
    height: 400,
    background: PageBackground.blank,
    isNotePage: false,
    sourceIndex: null,
    sourceAssetId: null,
    body: null,
    textContent: textContent,
    layers: layers ??
        [
          PageLayer(
            id: '$id-layer',
            index: 0,
            name: '',
            visible: true,
            locked: false,
            opacity: 1,
            elements: elements,
          ),
        ],
  );
}

PageSummary _summary(int index, {bool note = false, int? sourceIndex}) {
  return PageSummary(
    id: 'summary-$index',
    index: index,
    width: 300,
    height: 400,
    background: PageBackground.blank,
    isNotePage: note,
    sourceIndex: sourceIndex,
    sourceAssetId: null,
    hasBody: false,
  );
}

TextQuad _quad({double left = 10, double top = 10, double width = 8, double height = 12}) {
  return TextQuad(
    ul: Offset(left, top),
    ur: Offset(left + width, top),
    ll: Offset(left, top + height),
    lr: Offset(left + width, top + height),
  );
}

void main() {
  group('TextQuad geometry', () {
    test('bounds, center and contains handle axis-aligned and rotated quads', () {
      final quad = TextQuad(
        ul: const Offset(10, 10),
        ur: const Offset(20, 10),
        ll: const Offset(5, 20),
        lr: const Offset(15, 20),
      );
      expect(quad.bounds, const Rect.fromLTRB(5, 10, 20, 20));
      expect(quad.center, const Offset(12.5, 15));
      expect(quad.contains(const Offset(12.5, 15)), isTrue);
      expect(quad.contains(const Offset(5, 20)), isTrue);
      expect(quad.contains(const Offset(-5, 15)), isFalse);
      expect(quad.contains(const Offset(6, 15), tolerance: 2), isTrue);
      expect(quad.distanceTo(const Offset(-5, 15)), greaterThan(0));
    });

    test('degenerate zero-width/height and collinear quads match only near edges', () {
      final vertical = TextQuad(
        ul: const Offset(10, 10),
        ur: const Offset(10, 10),
        ll: const Offset(10, 20),
        lr: const Offset(10, 20),
      );
      expect(vertical.contains(const Offset(10, 15)), isTrue);
      expect(vertical.contains(const Offset(10, 30)), isFalse);
      expect(vertical.contains(const Offset(10, 25), tolerance: 2), isFalse);
      expect(vertical.contains(const Offset(11.5, 15), tolerance: 2), isTrue);
      expect(vertical.contains(const Offset(15, 15), tolerance: 2), isFalse);
      expect(vertical.distanceTo(const Offset(15, 15)), closeTo(5, 0.001));

      final horizontal = TextQuad(
        ul: const Offset(10, 10),
        ur: const Offset(20, 10),
        ll: const Offset(10, 10),
        lr: const Offset(20, 10),
      );
      expect(horizontal.contains(const Offset(15, 10)), isTrue);
      expect(horizontal.contains(const Offset(30, 10)), isFalse);
      expect(horizontal.contains(const Offset(15, 12), tolerance: 2), isTrue);
      expect(horizontal.contains(const Offset(15, 15), tolerance: 2), isFalse);
      expect(horizontal.contains(const Offset(15, 30)), isFalse);

      final point = TextQuad(
        ul: const Offset(5, 5),
        ur: const Offset(5, 5),
        ll: const Offset(5, 5),
        lr: const Offset(5, 5),
      );
      expect(point.contains(const Offset(5, 5)), isTrue);
      expect(point.contains(const Offset(6, 5)), isFalse);
      expect(point.contains(const Offset(6, 5), tolerance: 1), isTrue);

      final diagonal = TextQuad(
        ul: const Offset(0, 0),
        ur: const Offset(10, 10),
        ll: const Offset(0, 0),
        lr: const Offset(10, 10),
      );
      expect(diagonal.contains(const Offset(5, 5)), isTrue);
      expect(diagonal.contains(const Offset(20, 20)), isFalse);
      expect(diagonal.contains(const Offset(5, 15), tolerance: 1), isFalse);
    });

    test('rejects malformed or non-finite quad JSON', () {
      expect(
        () => TextQuad.fromJson([0, 0, 1, 0, 0, 1, 1, 1]),
        returnsNormally,
      );
      expect(() => TextQuad.fromJson([0, 0, 1, 0, 0, 1]), throwsFormatException);
      expect(
        () => TextQuad.fromJson(['0', 0, 1, 0, 0, 1, 1, 1]),
        throwsFormatException,
      );
      expect(
        () => TextQuad.fromJson([double.nan, 0, 1, 0, 0, 1, 1, 1]),
        throwsFormatException,
      );
      expect(
        () => TextQuad.fromJson([double.infinity, 0, 1, 0, 0, 1, 1, 1]),
        throwsFormatException,
      );
      expect(TextQuad.tryFromJson([0, 0, 1, 0, 0, 1, 1, 1]), isNotNull);
      expect(TextQuad.tryFromJson('bad'), isNull);
    });
  });

  group('reader models', () {
    test('roundtrip nested outline, page text and search results', () {
      final info = BookReaderInfo(
        available: true,
        reason: '',
        pageCount: 12,
        outline: [
          BookOutlineNode(
            title: '第一章',
            pageIndex: 0,
            uri: '',
            children: [
              BookOutlineNode(title: 'External', uri: 'https://example.com/a'),
            ],
          ),
        ],
      );
      final infoJson = jsonDecode(jsonEncode(info.toJson()));
      final restoredInfo = BookReaderInfo.fromJson(infoJson);
      expect(restoredInfo.available, isTrue);
      expect(restoredInfo.pageCount, 12);
      expect(restoredInfo.outline.single.title, '第一章');
      expect(restoredInfo.outline.single.pageIndex, 0);
      expect(restoredInfo.outline.single.uri, '');
      expect(restoredInfo.outline.single.children.single.title, 'External');
      expect(restoredInfo.outline.single.children.single.pageIndex, isNull);
      expect(
        restoredInfo.outline.single.children.single.uri,
        'https://example.com/a',
      );

      final page = BookPageReaderData(
        index: 2,
        width: 300,
        height: 400,
        lines: [
          PageTextLine(
            text: 'Hi',
            bbox: const Rect.fromLTRB(10, 10, 26, 22),
            fontSize: 12,
            chars: [
              PageTextChar(c: 'H', quad: _quad()),
              PageTextChar(c: 'i', quad: _quad(left: 18)),
            ],
          ),
        ],
        links: [
          BookLink(
            rect: const Rect.fromLTRB(1, 2, 30, 40),
            uri: 'https://example.com',
            external: true,
          ),
          const BookLink(
            rect: Rect.fromLTRB(1, 2, 30, 40),
            pageIndex: 1,
          ),
        ],
      );
      final restoredPage = BookPageReaderData.fromJson(
        jsonDecode(jsonEncode(page.toJson())),
      );
      expect(restoredPage.index, 2);
      expect(restoredPage.width, 300);
      expect(restoredPage.lines.single.text, 'Hi');
      expect(restoredPage.lines.single.fontSize, 12);
      expect(restoredPage.lines.single.chars.length, 2);
      expect(restoredPage.lines.single.chars[0].c, 'H');
      expect(restoredPage.lines.single.chars[0].quad.bounds, const Rect.fromLTRB(10, 10, 18, 22));
      expect(restoredPage.links.length, 2);
      expect(restoredPage.links[0].external, isTrue);
      expect(restoredPage.links[0].pageIndex, isNull);
      expect(restoredPage.links[1].external, isFalse);
      expect(restoredPage.links[1].pageIndex, 1);

      final batch = BookPageReaderBatch(
        pages: [page],
        failures: const [BookPageFailure(index: 1, error: 'text_layer_too_large')],
      );
      final restoredBatch = BookPageReaderBatch.fromJson(
        jsonDecode(jsonEncode(batch.toJson())),
      );
      expect(restoredBatch.pages.single.index, 2);
      expect(restoredBatch.failedIndexes, [1]);
      expect(restoredBatch.failureFor(1)?.error, 'text_layer_too_large');
      expect(restoredBatch.failureFor(0), isNull);

      final search = BookSearchResult(
        query: 'Hi',
        matches: [
          BookSearchMatch(
            pageIndex: 2,
            snippet: 'Hi there',
            quads: [_quad()],
          ),
        ],
        truncated: true,
      );
      final restoredSearch = BookSearchResult.fromJson(
        jsonDecode(jsonEncode(search.toJson())),
      );
      expect(restoredSearch.query, 'Hi');
      expect(restoredSearch.mode, BookSearchMode.vector);
      expect(restoredSearch.textOnly, isFalse);
      expect(restoredSearch.truncated, isTrue);
      expect(restoredSearch.matches.single.pageIndex, 2);
      expect(restoredSearch.matches.single.snippet, 'Hi there');
      expect(restoredSearch.matches.single.quads.single, _quad());
      expect(search.toJson()['mode'], 'vector');
    });

    test('missing optional fields use defaults', () {
      final info = BookReaderInfo.fromJson({'available': false});
      expect(info.reason, '');
      expect(info.pageCount, 0);
      expect(info.outline, isEmpty);

      final link = BookLink.fromJson({
        'rect': [0, 0, 10, 10],
      });
      expect(link.uri, '');
      expect(link.pageIndex, isNull);
      expect(link.external, isFalse);

      final line = PageTextLine.fromJson({
        'text': '',
        'bbox': [0, 0, 0, 0],
        'fontSize': 0,
      });
      expect(line.chars, isEmpty);

      final page = BookPageReaderData.fromJson({
        'index': 0,
        'width': 1,
        'height': 1,
      });
      expect(page.lines, isEmpty);
      expect(page.links, isEmpty);

      final batch = BookPageReaderBatch.fromJson(const {});
      expect(batch.pages, isEmpty);
      expect(batch.failures, isEmpty);
      expect(batch.failedIndexes, isEmpty);

      final search = BookSearchResult.fromJson(const {});
      expect(search.query, '');
      expect(search.mode, BookSearchMode.vector);
      expect(search.textOnly, isFalse);
      expect(search.matches, isEmpty);
      expect(search.truncated, isFalse);
      expect(
        BookSearchResult.fromJson(const {'mode': null}).mode,
        BookSearchMode.vector,
      );
    });

    test('search modes parse strictly and text-only results allow empty quads', () {
      final stored = BookSearchResult.fromJson(const {
        'query': 'Hi',
        'mode': 'stored_text',
        'matches': [
          {'index': 0, 'snippet': 'Hi there', 'quads': []},
          {'index': 1, 'snippet': 'Hi again'},
        ],
        'truncated': false,
      });
      expect(stored.mode, BookSearchMode.storedText);
      expect(stored.textOnly, isTrue);
      expect(stored.matches, hasLength(2));
      expect(stored.matches.every((match) => match.quads.isEmpty), isTrue);
      expect(stored.toJson()['mode'], 'stored_text');
      expect(
        BookSearchResult.fromJson(jsonDecode(jsonEncode(stored.toJson())))
            .mode,
        BookSearchMode.storedText,
      );

      final vector = BookSearchResult.fromJson(const {'mode': 'vector'});
      expect(vector.mode, BookSearchMode.vector);
      expect(vector.textOnly, isFalse);
      expect(BookSearchResult().mode, BookSearchMode.vector);
      expect(BookSearchResult(mode: BookSearchMode.storedText).textOnly, isTrue);

      expect(
        () => BookSearchResult.fromJson(const {'mode': 'storedText'}),
        throwsFormatException,
      );
      expect(
        () => BookSearchResult.fromJson(const {'mode': 'auto'}),
        throwsFormatException,
      );
      expect(
        () => BookSearchResult.fromJson(const {'mode': 1}),
        throwsFormatException,
      );
      expect(
        () => BookSearchResult.fromJson(const {'mode': true}),
        throwsFormatException,
      );
    });

    test('rejects malformed types and out-of-range values', () {
      expect(
        () => BookReaderInfo.fromJson({'available': 'yes'}),
        throwsFormatException,
      );
      expect(
        () => BookReaderInfo.fromJson({'available': true, 'pageCount': -1}),
        throwsFormatException,
      );
      expect(
        () => BookReaderInfo.fromJson({'available': true, 'pageCount': 1.5}),
        throwsFormatException,
      );
      expect(
        () => BookReaderInfo.fromJson({'available': true, 'outline': 'bad'}),
        throwsFormatException,
      );
      expect(
        () => BookOutlineNode.fromJson({'title': 5}),
        throwsFormatException,
      );
      expect(
        () => BookOutlineNode.fromJson({'title': 'x', 'pageIndex': -2}),
        throwsFormatException,
      );
      expect(
        () => BookOutlineNode.fromJson({'title': 'x', 'children': 'bad'}),
        throwsFormatException,
      );
      expect(
        () => BookLink.fromJson({
          'rect': [10, 0, 0, 10],
        }),
        throwsFormatException,
      );
      expect(
        () => BookLink.fromJson({
          'rect': [0, 0, 10, 10],
          'pageIndex': -1,
        }),
        throwsFormatException,
      );
      expect(
        () => BookLink.fromJson({
          'rect': [0, 0, 10, 10],
          'external': 1,
        }),
        throwsFormatException,
      );
      expect(
        () => PageTextLine.fromJson({
          'text': 'x',
          'bbox': [0, 0, 10, 10],
          'fontSize': -1,
        }),
        throwsFormatException,
      );
      expect(
        () => PageTextLine.fromJson({
          'text': 'x',
          'bbox': [0, 0, 10],
          'fontSize': 12,
        }),
        throwsFormatException,
      );
      expect(
        () => PageTextLine.fromJson({
          'text': 'x',
          'bbox': [0, 0, 10, 10],
          'fontSize': 12,
          'chars': 'bad',
        }),
        throwsFormatException,
      );
      expect(
        () => PageTextChar.fromJson({'c': 1, 'quad': [0, 0, 1, 0, 0, 1, 1, 1]}),
        throwsFormatException,
      );
      expect(
        () => BookPageReaderData.fromJson({
          'index': -1,
          'width': 10,
          'height': 10,
        }),
        throwsFormatException,
      );
      expect(
        () => BookPageReaderData.fromJson({
          'index': 0,
          'width': 0,
          'height': 10,
        }),
        throwsFormatException,
      );
      expect(
        () => BookPageReaderData.fromJson({
          'index': 0,
          'width': double.infinity,
          'height': 10,
        }),
        throwsFormatException,
      );
      expect(
        () => BookPageReaderData.fromJson({
          'index': 0,
          'width': 10,
          'height': 10,
          'lines': 'bad',
        }),
        throwsFormatException,
      );
      expect(
        () => BookPageReaderBatch.fromJson({
          'pages': [
            {'index': 0, 'width': 10, 'height': 10},
            {'index': 0, 'width': 10, 'height': 10},
          ],
        }),
        throwsFormatException,
      );
      expect(
        () => BookPageReaderBatch.fromJson({
          'failures': [
            {'index': 0, 'error': 'a'},
            {'index': 0, 'error': 'b'},
          ],
        }),
        throwsFormatException,
      );
      expect(
        () => BookSearchMatch.fromJson({
          'index': -1,
          'snippet': 'x',
        }),
        throwsFormatException,
      );
      expect(
        () => BookSearchMatch.fromJson({
          'index': 0,
          'snippet': 'x',
          'quads': ['bad'],
        }),
        throwsFormatException,
      );
      expect(
        () => BookSearchResult.fromJson({'truncated': 'no'}),
        throwsFormatException,
      );
    });

    test('outline depth and node limits are rejected', () {
      Map<String, dynamic> leaf = {'title': 'leaf', 'pageIndex': null, 'uri': '', 'children': []};
      for (var i = 0; i < 34; i++) {
        leaf = {
          'title': 'n$i',
          'pageIndex': i,
          'uri': '',
          'children': [leaf],
        };
      }
      expect(() => BookReaderInfo.fromJson({'available': true, 'outline': [leaf]}), throwsFormatException);

      final flat = [
        for (var i = 0; i <= maxBookOutlineNodes; i++)
          {'title': 'n$i', 'pageIndex': 0, 'uri': '', 'children': []},
      ];
      expect(
        () => BookReaderInfo.fromJson({'available': true, 'outline': flat}),
        throwsFormatException,
      );
    });

    test('pageLabels default empty, roundtrip as unmodifiable strings', () {
      final plain = BookReaderInfo(available: false);
      expect(plain.pageLabels, isEmpty);
      expect(plain.pageLabels, isA<List<String>>());
      expect(plain.toJson()['pageLabels'], isEmpty);
      expect(
        BookReaderInfo.fromJson({'available': false}).pageLabels,
        isEmpty,
      );
      expect(
        BookReaderInfo.fromJson({
          'available': true,
          'pageCount': 2,
          'pageLabels': null,
        }).pageLabels,
        isEmpty,
      );
      expect(
        BookReaderInfo.fromJson({
          'available': true,
          'pageCount': 2,
          'pageLabels': <String>[],
        }).pageLabels,
        isEmpty,
      );
      expect(
        BookReaderInfo.fromJson({
          'available': true,
          'pageCount': 0,
          'pageLabels': <String>[],
        }).pageLabels,
        isEmpty,
      );

      final source = <String>['  i  ', 'ii'];
      final info = BookReaderInfo(
        available: true,
        pageCount: 2,
        pageLabels: source,
      );
      source.add('iii');
      expect(info.pageLabels, ['  i  ', 'ii']);
      expect(() => info.pageLabels.add('iii'), throwsUnsupportedError);
      final json = jsonDecode(jsonEncode(info.toJson())) as Map<String, dynamic>;
      expect(json['pageLabels'], ['  i  ', 'ii']);
      final restored = BookReaderInfo.fromJson(json);
      expect(restored.pageCount, 2);
      expect(restored.pageLabels, ['  i  ', 'ii']);
      expect(() => restored.pageLabels.clear(), throwsUnsupportedError);
    });

    test('pageLabels JSON is strict about list, elements, length and cap', () {
      final valid5000 = List<String>.generate(5000, (i) => '$i');
      expect(
        BookReaderInfo.fromJson({
          'available': true,
          'pageCount': 5000,
          'pageLabels': valid5000,
        }).pageLabels.length,
        5000,
      );

      for (final bad in <dynamic>[
        'labels',
        {'0': 'i'},
        42,
        true,
      ]) {
        expect(
          () => BookReaderInfo.fromJson({
            'available': true,
            'pageCount': 1,
            'pageLabels': bad,
          }),
          throwsFormatException,
        );
      }
      for (final badList in <List<dynamic>>[
        [1],
        ['1', null],
        ['1', true],
        [<String, String>{'label': '1'}],
      ]) {
        expect(
          () => BookReaderInfo.fromJson({
            'available': true,
            'pageCount': badList.length,
            'pageLabels': badList,
          }),
          throwsFormatException,
        );
      }
      expect(
        () => BookReaderInfo.fromJson({
          'available': true,
          'pageCount': 3,
          'pageLabels': ['1', '2'],
        }),
        throwsFormatException,
      );
      expect(
        () => BookReaderInfo.fromJson({
          'available': true,
          'pageCount': 0,
          'pageLabels': ['1'],
        }),
        throwsFormatException,
      );
      expect(
        () => BookReaderInfo.fromJson({
          'available': true,
          'pageCount': 5001,
          'pageLabels': List<String>.generate(5001, (i) => '$i'),
        }),
        throwsFormatException,
      );
      expect(
        () => BookReaderInfo.fromJson({
          'available': false,
          'pageCount': 0,
          'pageLabels': List<String>.generate(5001, (i) => '$i'),
        }),
        throwsFormatException,
      );
    });
  });

  group('reader page labels', () {
    test('normalizes trimming, length and UTF-8 bytes', () {
      expect(normalizeReaderPageLabel('  Chapter 1  '), 'Chapter 1');
      expect(normalizeReaderPageLabel(' A  B '), 'A  B');
      expect(normalizeReaderPageLabel('\u00A0iv\u00A0'), 'iv');
      expect(normalizeReaderPageLabel('  '), isNull);
      expect(normalizeReaderPageLabel(''), isNull);
      expect(normalizeReaderPageLabel('a' * maxPageLabelBytes), 'a' * 128);
      expect(normalizeReaderPageLabel('a' * 129), isNull);
      expect(normalizeReaderPageLabel('é' * 64), 'é' * 64);
      expect(normalizeReaderPageLabel('${'é' * 64}a'), isNull);
      expect(normalizeReaderPageLabel('😀' * 32), '😀' * 32);
      expect(normalizeReaderPageLabel('😀' * 33), isNull);
      expect(normalizeReaderPageLabel('  ${'a' * 128}  '), 'a' * 128);
      expect(normalizeReaderPageLabel('\u200B'), isNull);
      expect(normalizeReaderPageLabel('\uFEFF\u2060\u202E'), isNull);
      expect(normalizeReaderPageLabel(' \u200B\u00A0 '), isNull);
      expect(normalizeReaderPageLabel('\u200Biv\u200B'), '\u200Biv\u200B');
      expect(normalizeReaderPageLabel('\u{1F600}\u200D\u{1F600}'), '\u{1F600}\u200D\u{1F600}');
    });

    test('rejects controls and malformed UTF-16', () {
      for (final raw in [
        'a\nb',
        'a\tb',
        'a\rb',
        'a\u0000b',
        'a\u001Fb',
        'a\u007Fb',
        'a\u0080b',
        'a\u009Fb',
        '\n12',
        '\t12',
        '\u0000',
      ]) {
        expect(normalizeReaderPageLabel(raw), isNull, reason: raw);
      }
      expect(normalizeReaderPageLabel(String.fromCharCode(0xD800)), isNull);
      expect(normalizeReaderPageLabel(String.fromCharCode(0xDC00)), isNull);
      expect(
        normalizeReaderPageLabel('${String.fromCharCode(0xD800)}a'),
        isNull,
      );
      expect(
        normalizeReaderPageLabel('a${String.fromCharCode(0xDC00)}'),
        isNull,
      );
      expect(normalizeReaderPageLabel('\u{1F600}'), '\u{1F600}');
    });

    test('builds usable unique normalized source labels and maps documents', () {
      expect(ReaderPageLabelIndex.fromInfo(null).isEmpty, isTrue);
      expect(
        ReaderPageLabelIndex.fromInfo(
          BookReaderInfo(
            available: false,
            pageCount: 2,
            pageLabels: const ['i', 'ii'],
          ),
        ).isEmpty,
        isTrue,
      );
      expect(
        ReaderPageLabelIndex.fromInfo(
          BookReaderInfo(
            available: true,
            pageCount: 3,
            pageLabels: const ['i', 'ii'],
          ),
        ).isEmpty,
        isTrue,
      );
      expect(
        ReaderPageLabelIndex.fromInfo(
          BookReaderInfo(
            available: true,
            pageCount: 0,
            pageLabels: const ['i'],
          ),
        ).isEmpty,
        isTrue,
      );
      expect(
        ReaderPageLabelIndex.fromInfo(
          BookReaderInfo(
            available: true,
            pageCount: 5001,
            pageLabels: List<String>.filled(5001, 'x'),
          ),
        ).isEmpty,
        isTrue,
      );

      final info = BookReaderInfo(
        available: true,
        pageCount: 4,
        pageLabels: const ['  Cover  ', 'iv', '', 'v\n'],
      );
      final index = ReaderPageLabelIndex.fromInfo(info);
      expect(index.length, 2);
      expect(index.customLabelForSourceIndex(0), 'Cover');
      expect(index.customLabelForSourceIndex(1), 'iv');
      expect(index.customLabelForSourceIndex(2), isNull);
      expect(index.customLabelForSourceIndex(3), isNull);
      expect(index.customLabelForSourceIndex(null), isNull);
      expect(index.customLabelForSourceIndex(-1), isNull);
      expect(index.customLabelForSourceIndex(4), isNull);

      final pages = [
        _summary(0, sourceIndex: 0),
        _summary(1, note: true),
        _summary(2, sourceIndex: 1),
        _summary(3, sourceIndex: 3),
        _summary(4, sourceIndex: null),
        _summary(5, note: true, sourceIndex: 0),
      ];
      expect(index.customLabelForDocumentIndex(0, pages), 'Cover');
      expect(index.customLabelForDocumentIndex(1, pages), isNull);
      expect(index.customLabelForDocumentIndex(2, pages), 'iv');
      expect(index.customLabelForDocumentIndex(3, pages), isNull);
      expect(index.customLabelForDocumentIndex(4, pages), isNull);
      expect(index.customLabelForDocumentIndex(5, pages), isNull);
      expect(index.customLabelForDocumentIndex(-1, pages), isNull);
      expect(index.customLabelForDocumentIndex(6, pages), isNull);
    });

    test('duplicate normalized labels are unusable for every occurrence', () {
      final index = ReaderPageLabelIndex.fromInfo(
        BookReaderInfo(
          available: true,
          pageCount: 5,
          pageLabels: const ['iv', ' iv ', 'v', 'V', ''],
        ),
      );
      expect(index.length, 2);
      expect(index.customLabelForSourceIndex(0), isNull);
      expect(index.customLabelForSourceIndex(1), isNull);
      expect(index.customLabelForSourceIndex(2), 'v');
      expect(index.customLabelForSourceIndex(3), 'V');
      expect(index.customLabelForSourceIndex(4), isNull);
    });

    test('labels are trimmed before byte validation', () {
      expect(normalizeReaderPageLabel(' ${'a' * 128} '), 'a' * 128);
      expect(normalizeReaderPageLabel(' ${'a' * 129} '), isNull);
    });
  });

  group('reading position codec', () {
    test('roundtrips and validates compact JSON', () {
      const position = ReadingPosition(pageId: 'page-1', pageIndex: 3);
      final encoded = encodeReadingPosition(position);
      expect(encoded, '{"v":1,"pageId":"page-1","pageIndex":3}');
      final decoded = decodeReadingPosition(encoded);
      expect(decoded?.pageId, 'page-1');
      expect(decoded?.pageIndex, 3);

      expect(decodeReadingPosition(null), isNull);
      expect(decodeReadingPosition('not json'), isNull);
      expect(decodeReadingPosition('[]'), isNull);
      expect(decodeReadingPosition('{"v":2,"pageId":"p","pageIndex":0}'), isNull);
      expect(decodeReadingPosition('{"v":"1","pageId":"p","pageIndex":0}'), isNull);
      expect(decodeReadingPosition('{"v":1,"pageId":"","pageIndex":0}'), isNull);
      expect(decodeReadingPosition('{"v":1,"pageId":5,"pageIndex":0}'), isNull);
      expect(decodeReadingPosition('{"v":1,"pageId":"p","pageIndex":-1}'), isNull);
      expect(decodeReadingPosition('{"v":1,"pageId":"p","pageIndex":1.5}'), isNull);
      expect(decodeReadingPosition('{"v":1,"pageId":"p"}'), isNull);
    });

    test('enforces the 128-byte limit', () {
      expect(
        encodeReadingPosition(ReadingPosition(pageId: 'p' * 200, pageIndex: 1)),
        isNull,
      );
      final tooLong = jsonEncode({
        'v': 1,
        'pageId': 'p' * 120,
        'pageIndex': 1,
      });
      expect(utf8.encode(tooLong).length, greaterThan(128));
      expect(decodeReadingPosition(tooLong), isNull);
    });
  });

  group('bookmark codec', () {
    test('roundtrips labels and normalizes whitespace', () {
      final encoded = encodeBookmarks([
        const BookmarkEntry(pageId: 'p1', label: '  First  '),
        const BookmarkEntry(pageId: 'p2', label: '   '),
      ]);
      expect(encoded, isNotNull);
      final decoded = decodeBookmarks(encoded);
      expect(decoded, [
        const BookmarkEntry(pageId: 'p1', label: 'First'),
        const BookmarkEntry(pageId: 'p2', label: ''),
      ]);
    });

    test('decodes corrupt or out-of-range values defensively', () {
      expect(decodeBookmarks(null), isEmpty);
      expect(decodeBookmarks('not json'), isEmpty);
      expect(decodeBookmarks('[]'), isEmpty);
      expect(decodeBookmarks('{"v":2,"marks":[]}'), isEmpty);
      expect(decodeBookmarks('{"v":1,"marks":{}}'), isEmpty);
      expect(decodeBookmarks('{"v":1,"marks":[{"p":1,"label":"x"}]}'), isEmpty);
      expect(decodeBookmarks('{"v":1,"marks":[{"p":"p","label":5}]}'), isEmpty);
      expect(
        decodeBookmarks('{"v":1,"marks":[{"p":"p0","label":"  ok  "},{"p":"p0","label":"dup"},{"p":"","label":"x"},{"p":"p1","label":"${'a' * 41}"}]}'),
        [const BookmarkEntry(pageId: 'p0', label: 'ok')],
      );
      expect(decodeBookmarks('{"v":1,"marks":[]}'), isEmpty);
      expect(decodeBookmarks('{"v":1,"marks":[{"p":"p","label":"x"}]}${' ' * 4096}'), isEmpty);
    });

    test('caps entries at 40 and keeps first duplicates', () {
      final marks = [
        for (var i = 0; i < 50; i++) {'p': 'p$i', 'label': '$i'},
      ];
      final raw = jsonEncode({'v': 1, 'marks': marks});
      final decoded = decodeBookmarks(raw);
      expect(decoded.length, maxBookmarkCount);
      expect(decoded.first.pageId, 'p0');
      expect(decoded.last.pageId, 'p39');

      final tooMany = [
        for (var i = 0; i <= maxBookmarkCount; i++)
          BookmarkEntry(pageId: 'p$i', label: ''),
      ];
      expect(encodeBookmarks(tooMany), isNull);
      expect(
        encodeBookmarks([
          const BookmarkEntry(pageId: 'p', label: 'a'),
          const BookmarkEntry(pageId: 'p', label: 'b'),
        ]),
        isNull,
      );
    });

    test('enforces label scalar and UTF-8 byte limits', () {
      expect(normalizeBookmarkLabel(' ${'a' * 40} '), 'a' * 40);
      expect(normalizeBookmarkLabel('a' * 41), isNull);
      expect(normalizeBookmarkLabel('字' * 40), '字' * 40);
      expect(normalizeBookmarkLabel('字' * 41), isNull);
      expect(normalizeBookmarkLabel('😀' * 30), '😀' * 30);
      expect(normalizeBookmarkLabel('😀' * 31), isNull);
      expect(encodeBookmarks([BookmarkEntry(pageId: 'p', label: 'a' * 41)]), isNull);
      expect(encodeBookmarks([BookmarkEntry(pageId: 'p', label: '😀' * 31)]), isNull);
    });

    test('enforces the 4096-byte encoded value limit', () {
      final entries = <BookmarkEntry>[
        for (var i = 0; i < 40; i++)
          BookmarkEntry(pageId: 'p$i', label: '😀' * 30),
      ];
      expect(encodeBookmarks(entries), isNull);
      // A value that fits is accepted.
      final fitting = <BookmarkEntry>[
        for (var i = 0; i < 10; i++)
          BookmarkEntry(pageId: 'p$i', label: '😀' * 30),
      ];
      final encoded = encodeBookmarks(fitting);
      expect(encoded, isNotNull);
      expect(utf8.encode(encoded!).length, lessThanOrEqualTo(maxBookmarksValueBytes));
      expect(decodeBookmarks(encoded).length, 10);
    });
  });

  group('page summary and model fields', () {
    test('annotationCount defaults, parses, clamps and copyWith preserves', () {
      final summary = PageSummary.fromJson({
        'id': 'p',
        'index': 0,
        'width': 10,
        'height': 20,
        'background': 'blank',
        'isNotePage': false,
        'hasBody': false,
      });
      expect(summary.annotationCount, 0);
      expect(summary.copyWith(annotationCount: 3).annotationCount, 3);
      expect(summary.copyWith(index: 2).annotationCount, 0);
      final parsed = PageSummary.fromJson({
        'id': 'p',
        'index': 0,
        'width': 10,
        'height': 20,
        'background': 'blank',
        'isNotePage': false,
        'hasBody': false,
        'annotationCount': 7,
      });
      expect(parsed.annotationCount, 7);
      expect(parsed.copyWith(hasBody: true).annotationCount, 7);
      expect(
        PageSummary.fromJson({
          'id': 'p',
          'annotationCount': -4,
        }).annotationCount,
        0,
      );
    });

    test('textContent parses, survives copyWith and never writes back', () {
      final page = PageModel.fromJson({
        'id': 'p1',
        'index': 0,
        'width': 300,
        'height': 400,
        'background': 'blank',
        'isNotePage': false,
        'textContent': 'Hello source',
        'layers': [
          {
            'id': 'l1',
            'index': 0,
            'elements': [
              {
                'id': 's1',
                'type': 'stroke',
                'points': [
                  [0, 0, 1],
                  [5, 5, 1],
                ],
              },
            ],
          },
        ],
      });
      expect(page.textContent, 'Hello source');
      expect(page.copyWith(index: 2).textContent, 'Hello source');
      expect(
        page.copyWith(layers: [page.layers.first.copyWith(elements: const [])]).textContent,
        'Hello source',
      );
      expect(page.summary.annotationCount, 1);
      expect(page.toPageWriteJson().containsKey('textContent'), isFalse);
      expect(
        PageModel.fromJson({
          'id': 'p2',
          'index': 0,
          'width': 300,
          'height': 400,
          'layers': const [],
        }).textContent,
        '',
      );
      final batch = SaveBatch()..upsertPage(page);
      final request = batch.toRequest('doc');
      final upsert = (request['upsertPages'] as List).single as Map<String, dynamic>;
      expect(upsert.containsKey('textContent'), isFalse);
    });
  });

  group('save batch fast paths', () {
    test('identity and equal body comparisons avoid unnecessary entities', () {
      final body = const BodyText(markdown: 'same');
      final element = const TextElement(
        id: 't',
        x: 1,
        y: 2,
        w: 30,
        h: 40,
        markdown: 'x',
      );
      final before = _page(elements: [element]).copyWith(body: body);
      expect(diffPage(before, before).isEmpty, isTrue);
      expect(estimateDiffWeight(before, before), 0);

      final sameBodyNewInstance = before.copyWith(
        body: const BodyText(markdown: 'same'),
      );
      expect(diffPage(before, sameBodyNewInstance).isEmpty, isTrue);
      expect(estimateDiffWeight(before, sameBodyNewInstance), 0);

      final changedBody = before.copyWith(
        body: const BodyText(markdown: 'changed'),
      );
      final bodyBatch = diffPage(before, changedBody);
      expect(bodyBatch.upsertPages.keys, ['p1']);
      expect(bodyBatch.upsertElements, isEmpty);
      expect(estimateDiffWeight(before, changedBody), greaterThan(0));

      // Shared element with same position/index stays out of the batch.
      final samePageNewLayers = before.copyWith(
        layers: [
          before.layers.first.copyWith(elements: [element]),
        ],
      );
      expect(diffPage(before, samePageNewLayers).isEmpty, isTrue);

      // Shared element moved to another layer still needs an upsert.
      final secondLayer = PageLayer(
        id: 'p1-layer2',
        index: 1,
        name: '',
        visible: true,
        locked: false,
        opacity: 1,
        elements: const [],
      );
      final movedLayers = before.copyWith(
        layers: [
          before.layers.first.copyWith(elements: const []),
          secondLayer.copyWith(elements: [element]),
        ],
      );
      final movedBatch = diffPage(before, movedLayers);
      expect(movedBatch.upsertElements.keys, ['t']);
      expect(movedBatch.layerOrder['p1'], ['p1-layer', 'p1-layer2']);
    });
  });
}
