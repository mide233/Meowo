import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/ids.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/export_models.dart';
import 'package:meowo/data/save_batch.dart';
import 'package:meowo/features/editor/ink_geometry.dart';

PageModel emptyPage({String id = 'page-1', PageBackground background = PageBackground.blank}) {
  return PageModel(
    id: id,
    index: 0,
    width: 600,
    height: 800,
    background: background,
    isNotePage: false,
    sourceIndex: null,
    sourceAssetId: null,
    body: null,
    layers: [
      PageLayer(
        id: 'layer-1',
        index: 0,
        name: '',
        visible: true,
        locked: false,
        opacity: 1,
        elements: const [],
      ),
    ],
  );
}

void main() {
  group('ids and colors', () {
    test('uuid v7 has canonical shape and stays unique', () {
      final ids = <String>{};
      final pattern = RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      );
      for (var i = 0; i < 500; i++) {
        final id = IdGenerator.next();
        expect(pattern.hasMatch(id), isTrue, reason: id);
        expect(ids.add(id), isTrue);
      }
    });

    test('hex colors roundtrip and fall back safely', () {
      expect(colorFromHex('#ff0088'), const Color(0xFFFF0088));
      expect(colorFromHex('0a0b0c'), const Color(0xFF0A0B0C));
      expect(colorToHex(const Color(0xFF123456)), '#123456');
      expect(colorFromHex('bad'), const Color(0xFF222222));
    });
  });

  group('model json', () {
    test('document meta rounds trip', () {
      final meta = DocumentMeta(
        id: 'doc',
        title: 'Notes',
        kind: DocumentKind.book,
        createdAt: 10,
        updatedAt: 20,
        paper: PaperSpec.forRequest(preset: 'A5', landscape: true, background: PageBackground.grid),
        brushes: const BrushSettings(
          penCurve: [Offset(0, 0), Offset(0.5, 0.9), Offset(1, 1)],
          highlighterCurve: BrushSettings.defaultCurve,
        ),
        book: const BookInfo(
          format: 'pdf',
          mime: 'application/pdf',
          assetId: 'asset',
          pageCount: 12,
          title: 'Book',
          author: 'Author',
          vector: 'svg',
          vectorFallbackReason: '',
          encrypted: false,
        ),
      );
      final restored = DocumentMeta.fromJson({
        ...meta.copyWith().toJsonForTest(),
      });
      expect(restored.id, meta.id);
      expect(restored.title, meta.title);
      expect(restored.kind, DocumentKind.book);
      expect(restored.paper.background, PageBackground.grid);
      expect(restored.paper.landscape, isTrue);
      expect(restored.book?.pageCount, 12);
      expect(restored.brushes.penCurve[1], const Offset(0.5, 0.9));
    });

    test('elements and page roundtrip including body', () {
      final page = PageModel(
        id: 'p1',
        index: 2,
        width: 300,
        height: 400,
        background: PageBackground.dotted,
        isNotePage: true,
        sourceIndex: null,
        sourceAssetId: null,
        body: const BodyText(markdown: '# Hello', w: 204, h: 304),
        textContent: '# Extracted text',
        layers: [
          PageLayer(
            id: 'l1',
            index: 0,
            name: 'Ink',
            visible: true,
            locked: false,
            opacity: 0.8,
            elements: [
              StrokeElement(
                id: 's1',
                color: const Color(0xFF0000FF),
                width: 3,
                opacity: 0.9,
                highlighter: true,
                points: const [StrokePoint(Offset(1, 2), 0.4), StrokePoint(Offset(3, 4))],
              ),
              const TextElement(
                id: 't1',
                x: 10,
                y: 20,
                w: 120,
                h: 40,
                markdown: '**hi**',
                align: TextAlignment.center,
              ),
              const ImageElement(
                id: 'i1',
                x: 30,
                y: 40,
                w: 80,
                h: 60,
                assetId: 'a1',
                rotation: 90,
                flipH: true,
                cropLeft: 0.1,
              ),
              const AttachmentElement(
                id: 'a1',
                x: 5,
                y: 6,
                w: 200,
                h: 50,
                assetId: 'asset-1',
                name: 'file.pdf',
                mime: 'application/pdf',
                size: 123,
              ),
            ],
          ),
        ],
      );
      final restored = PageModel.fromJson({
        'id': page.id,
        'index': page.index,
        'width': page.width,
        'height': page.height,
        'background': page.background.wire,
        'isNotePage': page.isNotePage,
        'sourceIndex': null,
        'sourceAssetId': null,
        'body': page.body!.toJson(),
        'textContent': page.textContent,
        'layers': [
          {
            ...page.layers.first.toLayerJson(),
            'elements': [for (final e in page.layers.first.elements) e.toJson()],
          },
        ],
      });
      expect(restored.body?.markdown, '# Hello');
      expect(restored.layers.single.elements.length, 4);
      expect(restored.layers.single.elements[0], isA<StrokeElement>());
      final stroke = restored.layers.single.elements[0] as StrokeElement;
      expect(stroke.highlighter, isTrue);
      expect(stroke.points[0].pressure, 0.4);
      expect((restored.layers.single.elements[1] as TextElement).align, TextAlignment.center);
      expect((restored.layers.single.elements[2] as ImageElement).rotation, 90);
      expect((restored.layers.single.elements[3] as AttachmentElement).name, 'file.pdf');
      expect(restored.textContent, '# Extracted text');
      expect(restored.copyWith(index: 5).textContent, '# Extracted text');
      expect(restored.toPageWriteJson().containsKey('textContent'), isFalse);
      expect(restored.summary.annotationCount, 4);
      expect(restored.summary.background, PageBackground.dotted);
      expect(restored.summary.copyWith(index: 1).annotationCount, 4);
      expect(
        restored.summary.copyWith(background: PageBackground.grid).background,
        PageBackground.grid,
      );
      expect(restored.summary.copyWith(index: 3).background, PageBackground.dotted);
    });

    test('page summary parses annotationCount with a zero default', () {
      final summary = PageSummary.fromJson({
        'id': 'p',
        'index': 0,
        'width': 100,
        'height': 200,
        'background': 'blank',
        'isNotePage': false,
        'sourceIndex': null,
        'sourceAssetId': null,
        'hasBody': false,
      });
      expect(summary.annotationCount, 0);
      expect(summary.copyWith(annotationCount: 3).annotationCount, 3);
      final parsed = PageSummary.fromJson({
        'id': 'p',
        'index': 0,
        'annotationCount': 9,
      });
      expect(parsed.annotationCount, 9);
      expect(parsed.copyWith(hasBody: true).annotationCount, 9);
    });
  });

  group('document search snippets', () {
    Map<String, dynamic> summaryJson({Object? snippets, bool includeSnippets = false}) => {
      'id': 'doc-1',
      'title': 'Physics',
      'kind': 'paged',
      'createdAt': 1,
      'updatedAt': 2,
      'folderId': null,
      'favorite': false,
      'deletedAt': null,
      'lastOpened': null,
      'pageCount': 3,
      'bookFormat': null,
      'author': 'Ada',
      if (includeSnippets) 'snippets': snippets,
    };

    test('snippet parses, composes text and roundtrips', () {
      const snippet = DocumentSearchSnippet(
        before: 'Intro ',
        match: 'Quantum',
        after: ' mechanics',
      );
      expect(snippet.text, 'Intro Quantum mechanics');
      expect(snippet.toJson(), {
        'before': 'Intro ',
        'match': 'Quantum',
        'after': ' mechanics',
      });
      final parsed = DocumentSearchSnippet.fromJson(snippet.toJson());
      expect(parsed.before, 'Intro ');
      expect(parsed.match, 'Quantum');
      expect(parsed.after, ' mechanics');
      expect(parsed.text, snippet.text);

      for (final bad in <Map<String, dynamic>>[
        {'match': 'x', 'after': ''},
        {'before': 'x', 'after': ''},
        {'before': 'x', 'match': 'y'},
        {'before': 1, 'match': 'x', 'after': ''},
        {'before': '', 'match': 2, 'after': ''},
        {'before': '', 'match': 'x', 'after': null},
        {'before': '', 'match': '', 'after': ''},
      ]) {
        expect(
          () => DocumentSearchSnippet.fromJson(bad),
          throwsFormatException,
          reason: '$bad',
        );
      }
    });

    test('DocumentSummary snippets default to empty, parse strictly and stay unmodifiable', () {
      final absent = DocumentSummary.fromJson(summaryJson());
      expect(absent.snippets, isEmpty);
      final explicitNull = DocumentSummary.fromJson(
        summaryJson(snippets: null, includeSnippets: true),
      );
      expect(explicitNull.snippets, isEmpty);
      final empty = DocumentSummary.fromJson(
        summaryJson(snippets: <Object>[], includeSnippets: true),
      );
      expect(empty.snippets, isEmpty);

      final raw = summaryJson(
        snippets: [
          {'before': 'a ', 'match': 'Alpha', 'after': ' b'},
          {'before': '', 'match': 'Beta', 'after': ''},
          {'before': '', 'match': 'Gamma', 'after': ' end'},
        ],
        includeSnippets: true,
      );
      final parsed = DocumentSummary.fromJson(raw);
      expect(parsed.snippets, hasLength(3));
      expect(parsed.snippets[0].text, 'a Alpha b');
      expect(parsed.snippets[1].text, 'Beta');
      expect(parsed.snippets[2].text, 'Gamma end');
      expect(() => parsed.snippets.add(parsed.snippets.first), throwsUnsupportedError);

      final json = parsed.toJson();
      expect(json['snippets'], [
        {'before': 'a ', 'match': 'Alpha', 'after': ' b'},
        {'before': '', 'match': 'Beta', 'after': ''},
        {'before': '', 'match': 'Gamma', 'after': ' end'},
      ]);
      final restored = DocumentSummary.fromJson(json);
      expect(restored.snippets.map((s) => s.text), ['a Alpha b', 'Beta', 'Gamma end']);
      expect(restored.title, parsed.title);
      expect(restored.kind, DocumentKind.paged);

      final mutable = [
        const DocumentSearchSnippet(before: '', match: 'X', after: ''),
      ];
      final constructed = DocumentSummary(
        id: 'doc',
        title: 'Title',
        kind: DocumentKind.paged,
        createdAt: 1,
        updatedAt: 1,
        folderId: null,
        favorite: false,
        deletedAt: null,
        lastOpened: null,
        pageCount: 1,
        bookFormat: null,
        author: null,
        snippets: mutable,
      );
      mutable.add(const DocumentSearchSnippet(before: '', match: 'Y', after: ''));
      expect(constructed.snippets, hasLength(1));
      expect(() => constructed.snippets.add(mutable.first), throwsUnsupportedError);

      final malformedSnippets = <Object?>[
        'bad',
        5,
        {'before': '', 'match': 'x', 'after': ''},
        ['bad'],
        [null],
        [5],
        [
          {'before': 1, 'match': 'x', 'after': ''},
        ],
        [
          {'before': '', 'match': null, 'after': ''},
        ],
        [
          {'before': '', 'match': 'x'},
        ],
        [
          {'before': '', 'match': '', 'after': ''},
        ],
        [for (var i = 0; i < 4; i++) {'before': '', 'match': 'm$i', 'after': ''}],
      ];
      for (final bad in malformedSnippets) {
        expect(
          () => DocumentSummary.fromJson(
            summaryJson(snippets: bad, includeSnippets: true),
          ),
          throwsFormatException,
          reason: '$bad',
        );
      }
    });
  });

  group('ink geometry', () {
    test('pressure curve interpolation clamps values', () {
      const curve = [Offset(0, 0), Offset(0.5, 1), Offset(1, 0.5)];
      expect(applyPressureCurve(-1, curve), 0);
      expect(applyPressureCurve(0.25, curve), 0.5);
      expect(applyPressureCurve(0.75, curve), 0.75);
      expect(applyPressureCurve(2, curve), 0.5);
      expect(normalizePressureCurve(const [Offset(2, 2), Offset(-1, -1)]), const [Offset(0, 0), Offset(1, 1)]);
    });

    test('stroke hit testing and bounds', () {
      final stroke = StrokeElement(
        id: 's',
        color: const Color(0xFF000000),
        width: 4,
        opacity: 1,
        highlighter: false,
        points: const [StrokePoint(Offset(0, 0)), StrokePoint(Offset(100, 0))],
      );
      expect(strokeTouches(stroke, const Offset(50, 5), 10), isTrue);
      expect(strokeTouches(stroke, const Offset(50, 30), 10), isFalse);
      expect(stroke.bounds.left, lessThan(0));
      expect(stroke.translated(const Offset(10, 20)).points.first.offset, const Offset(10, 20));
      final scaled = stroke.scaled(const Rect.fromLTWH(0, 0, 100, 10), const Rect.fromLTWH(0, 0, 200, 20));
      expect(scaled.points.last.offset, const Offset(200, 0));
      expect(scaled.width, 8);
    });

    test('pixel erase splits a stroke and keeps style', () {
      final stroke = StrokeElement(
        id: 's',
        color: const Color(0xFF112233),
        width: 6,
        opacity: 0.7,
        highlighter: true,
        points: const [StrokePoint(Offset(0, 0)), StrokePoint(Offset(100, 0))],
      );
      final parts = splitStroke(stroke, const Offset(50, 0), 10);
      expect(parts.length, 2);
      expect(parts[0].id, isNot(parts[1].id));
      expect(parts[0].id, isNot(stroke.id));
      expect(parts[0].color, stroke.color);
      expect(parts[0].width, stroke.width);
      expect(parts[0].highlighter, isTrue);
      expect(parts[0].points.last.offset.dx, lessThanOrEqualTo(40.1));
      expect(parts[1].points.first.offset.dx, greaterThanOrEqualTo(59.9));
      expect(splitStroke(stroke, const Offset(0, 0), 200), isEmpty);
    });

    test('polygon hit testing', () {
      const square = [Offset(0, 0), Offset(100, 0), Offset(100, 100), Offset(0, 100)];
      expect(pointInPolygon(const Offset(50, 50), square), isTrue);
      expect(pointInPolygon(const Offset(150, 50), square), isFalse);
      expect(rectIntersectsPolygon(const Rect.fromLTWH(90, 90, 30, 30), square), isTrue);
      expect(rectIntersectsPolygon(const Rect.fromLTWH(200, 200, 10, 10), square), isFalse);
    });

    test('image crop and rotation helpers clamp safely', () {
      const element = ImageElement(
        id: 'i',
        x: 0,
        y: 0,
        w: 100,
        h: 100,
        assetId: 'a',
        cropLeft: 0.99,
        cropRight: 0.995,
        cropTop: 0.5,
        cropBottom: 0.52,
      );
      final crop = normalizeImageCrop(element);
      expect(crop.width, greaterThanOrEqualTo(0.05));
      expect(crop.height, greaterThanOrEqualTo(0.05));
      expect(crop.right, lessThanOrEqualTo(1));
      expect(crop.bottom, lessThanOrEqualTo(1));
      expect(normalizeImageRotation(-90), 270);
      expect(normalizeImageRotation(450), 90);
    });

    test('infinite bounds ignore hidden layers and use fallback', () {
      expect(infiniteContentBounds(emptyPage()), const Rect.fromLTWH(0, 0, 1000, 700));
      final page = emptyPage().copyWith(layers: [
        PageLayer(
          id: 'l',
          index: 0,
          name: '',
          visible: true,
          locked: false,
          opacity: 1,
          elements: const [TextElement(id: 't', x: 10, y: 20, w: 30, h: 40, markdown: 'x')],
        ),
      ]);
      expect(infiniteContentBounds(page), const Rect.fromLTRB(-22, -12, 72, 92));
    });
  });

  group('export helpers', () {
    test('page ranges parse and validate', () {
      expect(parsePageRange('1-2, 4', 5), [0, 1, 3]);
      expect(parsePageRange('3；1', 5), [0, 2]);
      expect(
        () => parsePageRange('', 5),
        throwsA(isA<PageRangeFormatException>().having((e) => e.code, 'code', 'empty')),
      );
      expect(
        () => parsePageRange('1,,2', 5),
        throwsA(isA<PageRangeFormatException>().having((e) => e.code, 'code', 'empty_item')),
      );
      expect(
        () => parsePageRange('x', 5),
        throwsA(isA<PageRangeFormatException>().having((e) => e.code, 'code', 'token')),
      );
      expect(
        () => parsePageRange('0', 5),
        throwsA(isA<PageRangeFormatException>().having((e) => e.code, 'code', 'start_at_one')),
      );
      expect(
        () => parsePageRange('4-2', 5),
        throwsA(isA<PageRangeFormatException>().having((e) => e.code, 'code', 'start_end')),
      );
      expect(
        () => parsePageRange('1-9', 5),
        throwsA(isA<PageRangeFormatException>().having((e) => e.code, 'code', 'out_of_bounds')),
      );
      expect(
        () => parsePageRange('1', 0),
        throwsA(isA<PageRangeFormatException>().having((e) => e.code, 'code', 'no_export_pages')),
      );
    });

    test('compact ranges, filenames and sizes', () {
      expect(compactPageRanges([3, 1, 2, 5, 7, 8]), '1–3, 5, 7–8');
      expect(compactPageRanges([]), '—');
      expect(sanitizeFileTitle(' a/b:c '), 'a_b_c');
      expect(sanitizeFileTitle('  ', fallback: 'x'), 'x');
      expect(annotatedPdfFileName('Book', DateTime(2026, 2, 3)), 'Book-annotated-20260203.pdf');
      expect(formatBytes(512), '512 B');
      expect(formatBytes(2048), '2 KB');
      expect(formatBytes(3 * 1024 * 1024), '3.0 MB');
    });

    test('export estimate warns for large ranges', () {
      final meta = DocumentMeta(
        id: 'd',
        title: 'T',
        kind: DocumentKind.paged,
        createdAt: 0,
        updatedAt: 0,
        paper: PaperSpec.forRequest(),
        brushes: BrushSettings.defaults(),
        book: null,
      );
      final pages = [
        for (var i = 0; i < 250; i++)
          PageSummary(
            id: 'p$i',
            index: i,
            width: 595,
            height: 842,
            background: PageBackground.blank,
            isNotePage: false,
            sourceIndex: null,
            sourceAssetId: null,
            hasBody: false,
          ),
      ];
      final small = estimatePdfExport(
        document: meta,
        pages: pages,
        pageIndexes: const [0],
        sourceBytes: 0,
      );
      final large = estimatePdfExport(
        document: meta,
        pages: pages,
        pageIndexes: [for (var i = 0; i < 250; i++) i],
        sourceBytes: 0,
      );
      expect(small.warns, isFalse);
      expect(large.warns, isTrue);
    });
  });

  group('save batch diffs', () {
    test('diffPage reports added, changed and deleted elements', () {
      final before = emptyPage();
      final stroke = StrokeElement(
        id: 's1',
        color: const Color(0xFF000000),
        width: 2,
        opacity: 1,
        highlighter: false,
        points: const [StrokePoint(Offset(0, 0)), StrokePoint(Offset(10, 0))],
      );
      final after1 = before.copyWith(
        body: const BodyText(markdown: 'body'),
        layers: [before.layers.first.copyWith(elements: [stroke])],
      );
      final batch1 = diffPage(before, after1);
      expect(batch1.upsertPages, contains('page-1'));
      expect(batch1.upsertElements.keys, ['s1']);
      expect(batch1.toRequest('doc')['documentId'], 'doc');
      expect((batch1.toRequest('doc')['upsertElements'] as List).length, 1);

      final batchSame = diffPage(after1, after1);
      expect(batchSame.isEmpty, isTrue);

      final moved = stroke.translated(const Offset(5, 5));
      final after2 = after1.copyWith(
        layers: [after1.layers.first.copyWith(elements: [moved])],
      );
      final batch2 = diffPage(after1, after2);
      expect(batch2.upsertPages, isEmpty);
      expect(batch2.upsertElements.keys, ['s1']);
      expect(batch2.deleteElements, isEmpty);

      final after3 = after2.copyWith(layers: [after2.layers.first.copyWith(elements: [])]);
      final batch3 = diffPage(after2, after3);
      expect(batch3.deleteElements, contains('s1'));
      expect(batch3.upsertElements, isEmpty);
    });

    test('diffPage and estimateDiffWeight tolerate non-finite values conservatively', () {
      const bad = TextElement(
        id: 'bad',
        x: double.nan,
        y: double.infinity,
        w: double.negativeInfinity,
        h: 50,
        markdown: 'x',
      );
      final before = emptyPage().copyWith(
        layers: [emptyPage().layers.first.copyWith(elements: const [bad])],
      );
      final afterNewInstance = before.copyWith(
        layers: [
          before.layers.first.copyWith(elements: [bad.copyWith()]),
        ],
      );
      final batch = diffPage(before, afterNewInstance);
      expect(batch.upsertElements.keys, ['bad']);
      expect(estimateDiffWeight(before, afterNewInstance), greaterThan(0));

      final afterChanged = before.copyWith(
        layers: [
          before.layers.first.copyWith(
            elements: [bad.copyWith(markdown: 'changed')],
          ),
        ],
      );
      final changedBatch = diffPage(before, afterChanged);
      expect(changedBatch.upsertElements.keys, ['bad']);
      expect(estimateDiffWeight(before, afterChanged), greaterThan(0));
      expect(diffPage(before, before).isEmpty, isTrue);
      expect(estimateDiffWeight(before, before), 0);
    });

    test('diffPage reports layer order and element order changes', () {
      final strokeA = StrokeElement(
        id: 'a',
        color: Color(0xFF000000),
        width: 2,
        opacity: 1,
        highlighter: false,
        points: [StrokePoint(Offset.zero)],
      );
      final strokeB = StrokeElement(
        id: 'b',
        color: Color(0xFF000000),
        width: 2,
        opacity: 1,
        highlighter: false,
        points: [StrokePoint(Offset(1, 1))],
      );
      final before = emptyPage().copyWith(
        layers: [emptyPage().layers.first.copyWith(elements: [strokeA, strokeB])],
      );
      final after = before.copyWith(
        layers: [before.layers.first.copyWith(elements: [strokeB, strokeA])],
      );
      final batch = diffPage(before, after);
      expect(batch.elementOrder['layer-1'], ['b', 'a']);
      expect(batch.upsertElements.keys.toSet(), {'a', 'b'});

      final secondLayer = PageLayer(
        id: 'layer-2',
        index: 1,
        name: '',
        visible: true,
        locked: false,
        opacity: 1,
        elements: const [],
      );
      final withLayer = before.copyWith(layers: [...before.layers, secondLayer]);
      expect(diffPage(before, withLayer).upsertLayers['layer-2']?.pageId, 'page-1');
      final movedLayer = before.copyWith(layers: [secondLayer, before.layers.first]);
      final layerBatch = diffPage(before, movedLayer);
      expect(layerBatch.layerOrder['page-1'], ['layer-2', 'layer-1']);
    });

    test('SaveBatch absorbs edits and cancels upserts on delete', () {
      final batch = SaveBatch();
      final page = emptyPage();
      final stroke = StrokeElement(
        id: 's',
        color: Color(0xFF000000),
        width: 2,
        opacity: 1,
        highlighter: false,
        points: [StrokePoint(Offset.zero)],
      );
      batch.upsertElement('layer-1', 0, stroke);
      expect(batch.upsertElements.keys, ['s']);
      batch.deleteElement('s');
      expect(batch.upsertElements, isEmpty);
      expect(batch.deleteElements, contains('s'));

      final other = SaveBatch()..upsertPage(page);
      batch.absorb(other);
      expect(batch.upsertPages, contains('page-1'));
      batch.deletePage('page-1');
      expect(batch.upsertPages, isEmpty);
      expect(batch.deletePages, contains('page-1'));
      expect(batch.isEmpty, isFalse);
      batch.clear();
      expect(batch.isEmpty, isTrue);
    });
  });
}

extension on DocumentMeta {
  Map<String, dynamic> toJsonForTest() => {
    'id': id,
    'title': title,
    'kind': kind.wire,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
    'paper': paper.toJson(),
    'brushes': brushes.toJson(),
    'book': book?.toJson(),
  };
}
