import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Color, Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/errors.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/data/save_batch.dart';
import 'package:meowo/features/editor/editor_controller.dart';

void writeTestPdf(File file) {
  const content1 =
      'BT /F1 24 Tf 40 340 Td (Hello Vector) Tj ET\n'
      '0 0 1 rg 20 20 260 100 re f\n'
      '1 0 0 RG 3 w 20 200 m 280 300 l S\n';
  const content2 =
      'BT /F1 20 Tf 40 340 Td (Page Two) Tj ET\n'
      '0 .6 .2 rg 100 100 100 100 re f\n';
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] '
        '/Resources << /Font << /F1 7 0 R >> >> /Contents 4 0 R >>',
    '<< /Length ${content1.length} >>\nstream\n${content1}endstream',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] '
        '/Resources << /Font << /F1 7 0 R >> >> /Contents 6 0 R >>',
    '<< /Length ${content2.length} >>\nstream\n${content2}endstream',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ];
  _writePdf(file, objects);
}

void writePageLabelsTestPdf(File file) {
  const content1 =
      'BT /F1 24 Tf 40 340 Td (Hello Vector) Tj ET\n';
  const content2 =
      'BT /F1 20 Tf 40 340 Td (Page Two) Tj ET\n';
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R /PageLabels 8 0 R >>',
    '<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] '
        '/Resources << /Font << /F1 7 0 R >> >> /Contents 4 0 R >>',
    '<< /Length ${content1.length} >>\nstream\n${content1}endstream',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] '
        '/Resources << /Font << /F1 7 0 R >> >> /Contents 6 0 R >>',
    '<< /Length ${content2.length} >>\nstream\n${content2}endstream',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    '<< /Nums [0 << /S /r >>] >>',
  ];
  _writePdf(file, objects);
}

void writeOutlineTestPdf(File file) {
  const content1 =
      'BT /F1 24 Tf 40 340 Td (Hello Vector) Tj ET\n';
  const content2 =
      'BT /F1 20 Tf 40 340 Td (Page Two) Tj ET\n';
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R /Outlines 8 0 R >>',
    '<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] '
        '/Resources << /Font << /F1 7 0 R >> >> /Contents 4 0 R '
        '/Annots [10 0 R 11 0 R] >>',
    '<< /Length ${content1.length} >>\nstream\n${content1}endstream',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] '
        '/Resources << /Font << /F1 7 0 R >> >> /Contents 6 0 R >>',
    '<< /Length ${content2.length} >>\nstream\n${content2}endstream',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    '<< /Type /Outlines /First 9 0 R /Last 13 0 R /Count 2 >>',
    '<< /Title (Chapter 1) /Parent 8 0 R /Next 13 0 R /First 14 0 R '
        '/Last 14 0 R /Dest [3 0 R /Fit] >>',
    '<< /Type /Annot /Subtype /Link /Rect [10 10 100 40] '
        '/Border [0 0 0] /Dest [5 0 R /Fit] >>',
    '<< /Type /Annot /Subtype /Link /Rect [100 10 200 40] '
        '/Border [0 0 0] /A << /S /URI /URI (https://example.com) >> >>',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    '<< /Title (External) /Parent 8 0 R /Prev 9 0 R '
        '/A << /S /URI /URI (https://example.com) >> >>',
    '<< /Title (Section 1.1) /Parent 9 0 R /Dest [5 0 R /Fit] >>',
  ];
  _writePdf(file, objects);
}

void _writePdf(File file, List<String> objects) {
  final buffer = BytesBuilder();
  void add(String text) => buffer.add(latin1.encode(text));
  add('%PDF-1.4\n');
  add('%\u00e2\u00e3\u00cf\u00d3\n');
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(buffer.length);
    add('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final xref = buffer.length;
  add('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final offset in offsets) {
    add('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  add('trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n');
  add('startxref\n$xref\n%%EOF\n');
  file.writeAsBytesSync(buffer.toBytes());
}

Future<({Directory dir, MeowoCore core, MeowoRepository repository})>
_createRepo() async {
  final dir = await Directory.systemTemp.createTemp('meowo-reader-it-');
  final core = await MeowoCore.open(dir.path);
  final repository = MeowoRepository(core: core, libraryRoot: dir.path);
  return (dir: dir, core: core, repository: repository);
}

Future<void> _disposeRepo(
  ({Directory dir, MeowoCore core, MeowoRepository repository}) ctx,
) async {
  ctx.repository.dispose();
  ctx.core.close();
  try {
    await ctx.dir.delete(recursive: true);
  } catch (_) {}
}

Future<void> _waitFor(
  bool Function() condition, {
  String? reason,
  Duration timeout = const Duration(seconds: 8),
}) async {
  final watch = Stopwatch()..start();
  while (!condition()) {
    if (watch.elapsed > timeout) {
      throw TestFailure(
        'condition${reason == null ? '' : ' ($reason)'} was not reached before timeout',
      );
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  group('collectListSettingsPages', () {
    test('collects pages in order with advancing offsets and stops when complete', () async {
      final offsets = <int>[];
      final result = await collectListSettingsPages((offset) async {
        offsets.add(offset);
        if (offset == 0) {
          return {
            'items': [
              {'key': 'a', 'value': '1'},
              {'key': 'b', 'value': '2'},
            ],
            'truncated': true,
          };
        }
        if (offset == 2) {
          return {
            'items': [
              {'key': 'c', 'value': '3'},
            ],
            'truncated': false,
          };
        }
        throw StateError('unexpected offset $offset');
      });
      expect(offsets, [0, 2]);
      expect(result.keys.toList(), ['a', 'b', 'c']);
      expect(result['a'], '1');
      expect(result['b'], '2');
      expect(result['c'], '3');
    });

    test('handles empty and single-page responses without extra calls', () async {
      var calls = 0;
      final empty = await collectListSettingsPages((offset) async {
        calls++;
        expect(offset, 0);
        return {'items': <Object>[], 'truncated': false};
      });
      expect(empty, isEmpty);
      expect(calls, 1);

      calls = 0;
      final single = await collectListSettingsPages((offset) async {
        calls++;
        return {
          'items': [
            {'key': 'k', 'value': 'v'},
          ],
          'truncated': false,
        };
      });
      expect(single, {'k': 'v'});
      expect(calls, 1);
    });

    test('rejects malformed page responses with bad_core', () async {
      final malformedPages = <Map<String, dynamic>>[
        {'truncated': false},
        {'items': 'bad', 'truncated': false},
        {'items': <Object>[], 'truncated': 'no'},
        {'items': <Object>[]},
        {'items': [1], 'truncated': false},
        {'items': [{'key': 1, 'value': 'v'}], 'truncated': false},
        {'items': [{'key': 'k', 'value': null}], 'truncated': false},
        {
          'items': [
            for (var i = 0; i <= 500; i++) {'key': 'k$i', 'value': 'v'},
          ],
          'truncated': false,
        },
      ];
      for (final page in malformedPages) {
        await expectLater(
          collectListSettingsPages((offset) async => page),
          throwsA(
            isA<MeowoException>()
                .having((error) => error.code, 'code', 'bad_core')
                .having((error) => error.message, 'message', contains('list_settings')),
          ),
        );
      }
    });

    test('rejects duplicate keys across or within pages', () async {
      await expectLater(
        collectListSettingsPages((offset) async {
          if (offset == 0) {
            return {
              'items': [
                {'key': 'a', 'value': '1'},
              ],
              'truncated': true,
            };
          }
          return {
            'items': [
              {'key': 'a', 'value': '2'},
            ],
            'truncated': false,
          };
        }),
        throwsA(
          isA<MeowoException>()
              .having((error) => error.code, 'code', 'bad_core')
              .having((error) => error.message, 'message', contains('duplicate')),
        ),
      );
      await expectLater(
        collectListSettingsPages((offset) async => {
          'items': [
            {'key': 'a', 'value': '1'},
            {'key': 'a', 'value': '2'},
          ],
          'truncated': false,
        }),
        throwsA(isA<MeowoException>().having((error) => error.code, 'code', 'bad_core')),
      );
    });

    test('rejects non-advancing pagination and enforces the page cap', () async {
      await expectLater(
        collectListSettingsPages((offset) async => {
          'items': <Object>[],
          'truncated': true,
        }),
        throwsA(
          isA<MeowoException>()
              .having((error) => error.code, 'code', 'bad_core')
              .having((error) => error.message, 'message', contains('no progress')),
        ),
      );

      var calls = 0;
      await expectLater(
        collectListSettingsPages(
          (offset) async {
            calls++;
            return {
              'items': [
                {'key': 'k$offset', 'value': 'v'},
              ],
              'truncated': true,
            };
          },
          maxPages: 3,
        ),
        throwsA(
          isA<MeowoException>()
              .having((error) => error.code, 'code', 'bad_core')
              .having((error) => error.message, 'message', contains('pagination limit')),
        ),
      );
      expect(calls, 3);
    });

    test('propagates fetch errors unchanged', () async {
      final failure = MeowoException('workspace_unavailable', 'busy');
      await expectLater(
        collectListSettingsPages((offset) async => throw failure),
        throwsA(same(failure)),
      );
    });
  });

  test('listSettings fetches all pages beyond 500 with exact page boundaries', () async {
    final ctx = await _createRepo();
    addTearDown(() => _disposeRepo(ctx));
    final repo = ctx.repository;
    for (var i = 0; i < 500; i++) {
      final suffix = i.toString().padLeft(4, '0');
      repo.setSetting('a$suffix', 'va$suffix');
    }
    for (var i = 0; i < 5; i++) {
      final suffix = i.toString().padLeft(4, '0');
      repo.setSetting('b$suffix', 'vb$suffix');
    }

    // Exact 500-entry boundary: a single page with truncated=false.
    final rawPage = repo.core.call('list_settings', {'prefix': 'a', 'offset': 0});
    expect((rawPage['items'] as List).length, 500);
    expect(rawPage['truncated'], isFalse);
    final exact = await repo.listSettings(prefix: 'a');
    expect(exact.length, 500);
    expect(
      exact.keys.toList(),
      [for (var i = 0; i < 500; i++) 'a${i.toString().padLeft(4, '0')}'],
    );
    expect(exact['a0000'], 'va0000');
    expect(exact['a0499'], 'va0499');

    final all = await repo.listSettings();
    expect(all.length, 505);
    expect(
      all.keys.toList(),
      [
        for (var i = 0; i < 500; i++) 'a${i.toString().padLeft(4, '0')}',
        for (var i = 0; i < 5; i++) 'b${i.toString().padLeft(4, '0')}',
      ],
    );
    expect(all['a0000'], 'va0000');
    expect(all['b0004'], 'vb0004');
    final bOnly = await repo.listSettings(prefix: 'b');
    expect(bOnly.length, 5);
    expect(bOnly['b0000'], 'vb0000');

    // Read-only repository paginates through all worker pages too.
    final secondCore = await MeowoCore.open(ctx.dir.path);
    addTearDown(secondCore.close);
    final readOnly = MeowoRepository(core: secondCore, libraryRoot: ctx.dir.path);
    expect(readOnly.readOnly, isTrue);
    final readOnlyAll = await readOnly.listSettings();
    expect(readOnlyAll.length, 505);
    expect(readOnlyAll.keys.toList(), all.keys.toList());
    expect(readOnlyAll['b0004'], 'vb0004');
  });

  test('repository reader ops, settings, annotationCount and textContent via real FFI', () async {
    final ctx = await _createRepo();
    addTearDown(() => _disposeRepo(ctx));
    final repo = ctx.repository;

    final pdf = File('${ctx.dir.path}/reader.pdf');
    writeTestPdf(pdf);
    final imported = await repo.importBook(pdf.path);
    final docId = imported.id;
    final opened = repo.openDocument(docId);
    expect(opened.pages, hasLength(2));
    expect(opened.pages.first.annotationCount, 0);
    expect(opened.pages.last.annotationCount, 0);

    final sourcePage = repo.getPage(docId, pageId: opened.pages.first.id);
    expect(sourcePage.textContent, contains('Hello Vector'));
    expect(sourcePage.toPageWriteJson().containsKey('textContent'), isFalse);

    final info = await repo.getBookReaderInfo(docId);
    expect(info.available, isTrue);
    expect(info.reason, '');
    expect(info.pageCount, 2);
    expect(info.outline, isEmpty);
    expect(info.pageLabels, isEmpty);

    final batch = await repo.getBookPageReaderData(docId, const [0, 1]);
    expect(batch.failedIndexes, isEmpty);
    expect(batch.pages, hasLength(2));
    final page0 = batch.pageAt(0)!;
    final page1 = batch.pageAt(1)!;
    expect(page0.width, 300);
    expect(page0.height, 400);
    expect(page1.width, 300);
    expect(page0.lines, isNotEmpty);
    expect(page0.lines.map((line) => line.text).join('\n'), contains('Hello Vector'));
    expect(page0.lines.expand((line) => line.chars), isNotEmpty);
    for (final line in page0.lines) {
      expect(line.fontSize, greaterThan(0));
      expect(line.bbox.isFinite, isTrue);
      for (final char in line.chars) {
        final points = [char.quad.ul, char.quad.ur, char.quad.ll, char.quad.lr];
        for (final point in points) {
          expect(point.dx.isFinite, isTrue);
          expect(point.dy.isFinite, isTrue);
        }
      }
    }
    expect(page1.lines.map((line) => line.text).join('\n'), contains('Page Two'));
    expect((await repo.getBookPageReaderData(docId, const [])).pages, isEmpty);
    await expectLater(
      repo.getBookPageReaderData(docId, const [0, 0]),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'bad_request')),
    );

    final search = await repo.searchBookText(docId, 'Hello');
    expect(search.query, 'Hello');
    expect(search.mode, BookSearchMode.vector);
    expect(search.textOnly, isFalse);
    expect(search.truncated, isFalse);
    expect(search.matches, isNotEmpty);
    expect(search.matches.first.pageIndex, 0);
    expect(search.matches.first.snippet, contains('Hello'));
    expect(search.matches.first.quads, isNotEmpty);
    final lowercase = await repo.searchBookText(docId, 'hello vector');
    expect(lowercase.mode, BookSearchMode.vector);
    expect(lowercase.matches, isNotEmpty);
    final noMatch = await repo.searchBookText(docId, 'zzzz-not-found');
    expect(noMatch.mode, BookSearchMode.vector);
    expect(noMatch.matches, isEmpty);
    await expectLater(
      repo.searchBookText(docId, '   '),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'bad_request')),
    );

    // Settings worker and read-only behavior.
    repo.setSetting('a.one', '1');
    repo.setSetting('b.two', '2');
    final all = await repo.listSettings();
    expect(all['a.one'], '1');
    expect(all['b.two'], '2');
    final filtered = await repo.listSettings(prefix: 'a.');
    expect(filtered, {'a.one': '1'});
    await expectLater(
      repo.listSettings(prefix: 'bad key'),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'bad_request')),
    );

    // Save an annotation on the source page; annotationCount and textContent persist.
    final layerId = sourcePage.layers.first.id;
    final updatedAt = repo.saveDocument(
      docId,
      SaveBatch()
        ..upsertElement(
          layerId,
          0,
          StrokeElement(
            id: 's-reader',
            color: const Color(0xFF000000),
            width: 2,
            opacity: 1,
            highlighter: false,
            points: const [StrokePoint(Offset(5, 5)), StrokePoint(Offset(20, 20))],
          ),
        ),
    );
    expect(updatedAt, greaterThan(0));
    final reopened = repo.openDocument(docId);
    expect(reopened.pages.first.annotationCount, 1);
    expect(reopened.pages.last.annotationCount, 0);
    final reloadedPage = repo.getPage(docId, pageId: sourcePage.id);
    expect(reloadedPage.layers.first.elements, hasLength(1));
    expect(reloadedPage.textContent, contains('Hello Vector'));

    // Read-only repository allows the new read-only worker ops and rejects writes.
    final secondCore = await MeowoCore.open(ctx.dir.path);
    addTearDown(secondCore.close);
    final readOnly = MeowoRepository(core: secondCore, libraryRoot: ctx.dir.path);
    expect(readOnly.readOnly, isTrue);
    final roInfo = await readOnly.getBookReaderInfo(docId);
    expect(roInfo.available, isTrue);
    expect(roInfo.pageCount, 2);
    final roBatch = await readOnly.getBookPageReaderData(docId, const [0]);
    expect(roBatch.pages.single.lines, isNotEmpty);
    final roSearch = await readOnly.searchBookText(docId, 'Page');
    expect(roSearch.mode, BookSearchMode.vector);
    expect(roSearch.matches, isNotEmpty);
    final roSettings = await readOnly.listSettings(prefix: 'a.');
    expect(roSettings, {'a.one': '1'});
    await expectLater(
      () => readOnly.setSetting('a.one', 'x'),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'workspace_read_only')),
    );
  });

  test('reader info outline and links parse from real FFI JSON', () async {
    final ctx = await _createRepo();
    addTearDown(() => _disposeRepo(ctx));
    final repo = ctx.repository;
    final pdf = File('${ctx.dir.path}/outline.pdf');
    writeOutlineTestPdf(pdf);
    final imported = await repo.importBook(pdf.path);
    final docId = imported.id;

    final info = await repo.getBookReaderInfo(docId);
    expect(info.available, isTrue);
    expect(info.pageCount, 2);
    expect(info.outline, isNotEmpty);
    expect(info.outline.first.title, contains('Chapter'));
    expect(info.outline.first.pageIndex, 0);
    expect(info.outline.first.children, isNotEmpty);
    expect(info.outline.first.children.first.title, contains('Section'));
    expect(info.outline.first.children.first.pageIndex, 1);
    final external = info.outline.where((node) => node.uri.contains('example.com'));
    expect(external, isNotEmpty);
    expect(external.first.pageIndex, isNull);
    expect(external.first.uri, contains('https://example.com'));

    final batch = await repo.getBookPageReaderData(docId, const [0]);
    final links = batch.pages.single.links;
    expect(links, isNotEmpty);
    final externalLinks = links.where((link) => link.external);
    expect(externalLinks, isNotEmpty);
    expect(externalLinks.first.uri, contains('https://example.com'));
    final internalLinks = links.where((link) => !link.external && link.pageIndex != null);
    expect(internalLinks, isNotEmpty);
    expect(internalLinks.first.pageIndex, 1);
    for (final link in links) {
      expect(link.rect.isFinite, isTrue);
    }
  });

  test('reader info page labels parse from real FFI JSON including read-only', () async {
    final ctx = await _createRepo();
    addTearDown(() => _disposeRepo(ctx));
    final repo = ctx.repository;
    final pdf = File('${ctx.dir.path}/page-labels.pdf');
    writePageLabelsTestPdf(pdf);
    final imported = await repo.importBook(pdf.path);
    final docId = imported.id;
    final info = await repo.getBookReaderInfo(docId);
    expect(info.available, isTrue);
    expect(info.pageCount, 2);
    expect(info.pageLabels, ['i', 'ii']);

    final controller = EditorController(
      repository: repo,
      opened: repo.openDocument(docId),
      readOnly: false,
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    expect(controller.pageLabelOrNumber(0), '1');
    await controller.loadReaderInfo();
    expect(controller.customPageLabelForDocumentIndex(0), 'i');
    expect(controller.customPageLabelForDocumentIndex(1), 'ii');
    expect(controller.pageLabelOrNumber(0), 'i');
    expect(controller.pageLabelOrNumber(1), 'ii');

    final secondCore = await MeowoCore.open(ctx.dir.path);
    addTearDown(secondCore.close);
    final readOnly = MeowoRepository(core: secondCore, libraryRoot: ctx.dir.path);
    expect(readOnly.readOnly, isTrue);
    final roInfo = await readOnly.getBookReaderInfo(docId);
    expect(roInfo.available, isTrue);
    expect(roInfo.pageLabels, ['i', 'ii']);
    final readOnlyController = EditorController(
      repository: readOnly,
      opened: readOnly.openDocument(docId),
      readOnly: true,
    );
    addTearDown(readOnlyController.dispose);
    await readOnlyController.initialize();
    await readOnlyController.loadReaderInfo();
    expect(readOnlyController.pageLabelOrNumber(0), 'i');
    expect(readOnlyController.pageLabelOrNumber(1), 'ii');
    expect(readOnlyController.readOnly, isTrue);
  });

  test('encrypted raster book search falls back to stored text including read-only', () async {
    final ctx = await _createRepo();
    addTearDown(() => _disposeRepo(ctx));
    final repo = ctx.repository;
    final fixture = File('test/fixtures/encrypted.pdf');
    expect(fixture.existsSync(), isTrue);
    final imported = await repo.importBook(fixture.path, password: 'secret');
    final docId = imported.id;
    final opened = repo.openDocument(docId);
    expect(opened.document.book?.vector, 'raster');
    final info = await repo.getBookReaderInfo(docId);
    expect(info.available, isFalse);
    expect(info.reason, 'encrypted_pdf');
    expect(info.pageCount, 2);
    expect(info.outline, isEmpty);
    await expectLater(
      repo.getBookPageReaderData(docId, const [0]),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'vector_unavailable')),
    );

    final storedText =
        repo.getPage(docId, pageId: opened.pages.first.id).textContent;
    expect(storedText.trim(), isNotEmpty);
    final query = storedText.trim().split(RegExp(r'\s+')).first;
    final search = await repo.searchBookText(docId, query);
    expect(search.query, query);
    expect(search.mode, BookSearchMode.storedText);
    expect(search.textOnly, isTrue);
    expect(search.truncated, isFalse);
    expect(search.matches, isNotEmpty);
    expect(search.matches.first.pageIndex, 0);
    expect(
      search.matches.first.snippet.toLowerCase(),
      contains(query.toLowerCase()),
    );
    expect(search.matches.every((match) => match.quads.isEmpty), isTrue);
    final noMatch = await repo.searchBookText(docId, 'zzzz-not-found');
    expect(noMatch.mode, BookSearchMode.storedText);
    expect(noMatch.matches, isEmpty);
    expect(noMatch.truncated, isFalse);
    await expectLater(
      repo.searchBookText(docId, '   '),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'bad_request')),
    );

    final secondCore = await MeowoCore.open(ctx.dir.path);
    addTearDown(secondCore.close);
    final readOnly = MeowoRepository(core: secondCore, libraryRoot: ctx.dir.path);
    expect(readOnly.readOnly, isTrue);
    expect((await readOnly.getBookReaderInfo(docId)).available, isFalse);
    final roSearch = await readOnly.searchBookText(docId, query);
    expect(roSearch.mode, BookSearchMode.storedText);
    expect(roSearch.textOnly, isTrue);
    expect(roSearch.matches, isNotEmpty);
    expect(roSearch.matches.every((match) => match.quads.isEmpty), isTrue);
    await expectLater(
      readOnly.getBookPageReaderData(docId, const [0]),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'vector_unavailable')),
    );
  });

  test('editor controller uses real FFI reader resources, selection, search, bookmarks and resume', () async {
    final ctx = await _createRepo();
    addTearDown(() => _disposeRepo(ctx));
    final repo = ctx.repository;
    final pdf = File('${ctx.dir.path}/controller.pdf');
    writeTestPdf(pdf);
    final imported = await repo.importBook(pdf.path);
    final docId = imported.id;
    final opened = repo.openDocument(docId);
    final controller = EditorController(
      repository: repo,
      opened: opened,
      readOnly: false,
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    expect(controller.readerMode, isTrue);
    expect(controller.tool, EditorTool.hand);
    await controller.loadReaderInfo();
    expect(controller.readerInfo?.available, isTrue);
    expect(controller.readerInfo?.pageCount, 2);
    expect(controller.readerInfoLoading, isFalse);
    expect(controller.readerInfoError, isNull);

    await controller.loadCurrentPageReaderData();
    expect(controller.textLayerLoading, isFalse);
    expect(controller.currentTextLayerError, isNull);
    expect(controller.currentTextLines, isNotEmpty);
    expect(controller.currentTextLines.map((line) => line.text).join('\n'), contains('Hello Vector'));

    controller.setTool(EditorTool.textSelect);
    final firstChar = controller.currentTextLines
        .expand((line) => line.chars)
        .first;
    expect(controller.beginTextSelection(firstChar.quad.center), isTrue);
    expect(controller.hasTextSelection, isTrue);
    expect(controller.selectedText, isNotEmpty);
    expect(controller.selectedTextQuads, isNotEmpty);
    controller.clearTextSelection();
    controller.setTool(EditorTool.hand);

    await controller.searchInBook('Hello');
    expect(controller.bookSearchStatus, BookSearchStatus.ready);
    expect(controller.bookSearchError, isNull);
    expect(controller.bookSearchResult?.mode, BookSearchMode.vector);
    expect(controller.bookSearchResult?.textOnly, isFalse);
    expect(controller.bookSearchResult?.matches, isNotEmpty);
    expect(controller.currentPageSearchMatches, isNotEmpty);
    expect(await controller.nextSearchMatch(), isTrue);
    expect(controller.activeSearchMatchIndex, 0);
    expect(controller.pageIndex, 0);

    // Annotation on a source page keeps textContent intact through the real core.
    controller.addStroke(
      const [Offset(10, 10), Offset(60, 60)],
      const [1, 1],
      false,
    );
    expect(controller.currentSummary.annotationCount, 1);
    expect(await controller.flush(), isTrue);
    final savedSource = repo.getPage(docId, pageId: opened.pages.first.id);
    expect(savedSource.layers.first.elements, hasLength(1));
    expect(savedSource.textContent, contains('Hello Vector'));

    // Bookmarks and reading progress persist through workspace settings.
    final page0Id = controller.pages.first.id;
    final page1Id = controller.pages.last.id;
    expect(controller.toggleBookmark(page0Id), isNull);
    expect(controller.setBookmarkLabel(page0Id, '  Chapter 1  '), isNull);
    expect(controller.isPageBookmarked(page0Id), isTrue);
    expect(controller.bookmarks.single.label, 'Chapter 1');
    await controller.goToPage(1);
    expect(controller.pageIndex, 1);
    final savedReading = decodeReadingPosition(repo.getSetting(readingSettingKey(docId)));
    expect(savedReading?.pageId, page1Id);
    expect(savedReading?.pageIndex, 1);
    expect(repo.getSetting(bookmarksSettingKey(docId)), isNotNull);
    controller.dispose();

    final reopened = repo.openDocument(docId);
    final resumed = EditorController(
      repository: repo,
      opened: reopened,
      readOnly: false,
    );
    addTearDown(resumed.dispose);
    await resumed.initialize();
    expect(resumed.pageIndex, 1);
    expect(resumed.page!.id, page1Id);
    expect(resumed.bookmarks.single.pageId, page0Id);
    expect(resumed.isCurrentPageBookmarked, isFalse);
  });

  test('listen continuous scroll window uses real FFI vectors, links, progress and read-only session', () async {
    final ctx = await _createRepo();
    addTearDown(() => _disposeRepo(ctx));
    final repo = ctx.repository;
    final pdf = File('${ctx.dir.path}/scroll.pdf');
    writeOutlineTestPdf(pdf);
    final imported = await repo.importBook(pdf.path);
    final docId = imported.id;
    final opened = repo.openDocument(docId);
    final controller = EditorController(
      repository: repo,
      opened: opened,
      readOnly: false,
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    expect(controller.readerLayout, ReaderLayout.paged);
    controller.setReaderLayout(ReaderLayout.scroll);
    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(repo.getSetting(readerLayoutSettingKey), 'scroll');
    expect(controller.tool, EditorTool.hand);

    controller.updateReaderWindow(const [0, 1], anchorIndex: 0);
    await controller.loadCurrentPageReaderData();
    expect(controller.readerTextLinesForDocumentPage(0), isNotEmpty);
    controller.setTool(EditorTool.textSelect);
    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(controller.tool, EditorTool.textSelect);
    expect(repo.getSetting(readerLayoutSettingKey), 'scroll');
    final scrollGlyph = controller
        .readerTextLinesForDocumentPage(0)
        .first
        .chars
        .first;
    expect(controller.beginTextSelection(scrollGlyph.quad.center), isTrue);
    expect(controller.hasTextSelection, isTrue);
    expect(controller.selectedText, isNotEmpty);
    expect(await controller.ensureReaderTextLinesForPageIndex(0), isNotEmpty);
    expect(controller.hasUnsavedChanges, isFalse);
    controller.clearTextSelection();
    controller.setTool(EditorTool.hand);
    expect(controller.readerLayout, ReaderLayout.scroll);
    await _waitFor(
      () => controller.readerLinksForDocumentPage(0).isNotEmpty,
      reason: 'links page 0',
    );
    expect(
      controller.readerLinksForDocumentPage(0).any((link) => link.external),
      isTrue,
    );
    await _waitFor(
      () => controller.debugReaderVectorBatchRequests > 0,
      reason: 'vector request started',
    );
    await _waitFor(
      () =>
          controller.debugReaderVectorInFlight == 0 &&
          (controller.readerRasterForPage(controller.pages[0].id) != null ||
              controller.readerVectorForPage(controller.pages[0].id) != null ||
              controller.debugReaderScrollVectorUnavailable(
                controller.pages[0].id,
              )),
      reason: 'vector page 0 settled',
    );
    expect(controller.readerRasterForPage(controller.pages[0].id), isNotNull);
    if (controller.readerVectorForPage(controller.pages[0].id) != null) {
      expect(controller.debugReaderScrollVectorActiveCount, lessThanOrEqualTo(5));
      expect(controller.debugReaderScrollVectorCachedCount, lessThanOrEqualTo(6));
    }

    if (!controller.syncReaderScrollPage(1)) {
      await _waitFor(
        () => controller.pageIndex == 1,
        reason: 'sync reader scroll page 1',
      );
    }
    expect(controller.pageIndex, 1);
    expect(controller.page?.id, controller.pages[1].id);
    await _waitFor(
      () => controller.currentTextLines.isNotEmpty,
      reason: 'text page 1',
    );
    expect(controller.readerLinksForDocumentPage(1), isEmpty);
    final reading = decodeReadingPosition(repo.getSetting(readingSettingKey(docId)));
    expect(reading?.pageIndex, 1);
    expect(reading?.pageId, controller.pages[1].id);
    // No document edits were introduced by scrolling.
    final reopenedDocument = repo.openDocument(docId);
    expect(reopenedDocument.pages.first.annotationCount, 0);
    expect(reopenedDocument.pages.last.annotationCount, 0);

    // Resume with saved scroll layout and reading position.
    controller.dispose();
    final resumed = EditorController(
      repository: repo,
      opened: repo.openDocument(docId),
      readOnly: false,
    );
    addTearDown(resumed.dispose);
    await resumed.initialize();
    expect(resumed.readerLayout, ReaderLayout.scroll);
    expect(resumed.pageIndex, 1);

    // Read-only session keeps layout/navigation resources but writes nothing.
    final secondCore = await MeowoCore.open(ctx.dir.path);
    addTearDown(secondCore.close);
    final readOnlyRepo = MeowoRepository(core: secondCore, libraryRoot: ctx.dir.path);
    addTearDown(readOnlyRepo.dispose);
    expect(readOnlyRepo.readOnly, isTrue);
    final readOnly = EditorController(
      repository: readOnlyRepo,
      opened: readOnlyRepo.openDocument(docId),
      readOnly: true,
    );
    addTearDown(readOnly.dispose);
    await readOnly.initialize();
    expect(readOnly.readerLayout, ReaderLayout.scroll);
    expect(readOnly.pageIndex, 1);
    readOnly.updateReaderWindow(const [0, 1], anchorIndex: 0);
    await _waitFor(
      () =>
          readOnly.debugReaderVectorInFlight == 0 &&
          readOnly.debugReaderVectorBatchRequests > 0 &&
          (readOnly.readerRasterForPage(readOnly.pages[0].id) != null ||
              readOnly.readerVectorForPage(readOnly.pages[0].id) != null ||
              readOnly.debugReaderScrollVectorUnavailable(
                readOnly.pages[0].id,
              )),
      reason: 'read-only vector page 0 settled',
    );
    expect(readOnly.readerRasterForPage(readOnly.pages[0].id), isNotNull);
    await readOnly.loadReaderPageModel(0);
    expect(readOnly.syncReaderScrollPage(0), isTrue);
    expect(readOnly.pageIndex, 0);
    final stillReading = decodeReadingPosition(
      repo.getSetting(readingSettingKey(docId)),
    );
    expect(stillReading?.pageIndex, 1);
    expect(repo.getSetting(readerLayoutSettingKey), 'scroll');

    // Read-only scroll selection via real FFI loads lines and writes nothing.
    readOnly.setTool(EditorTool.textSelect);
    expect(readOnly.readerLayout, ReaderLayout.scroll);
    expect(readOnly.tool, EditorTool.textSelect);
    final readOnlyLines = await readOnly.ensureReaderTextLinesForPageIndex(0);
    expect(readOnlyLines, isNotEmpty);
    expect(
      readOnly.beginTextSelection(readOnlyLines.first.chars.first.quad.center),
      isTrue,
    );
    expect(readOnly.selectedText, isNotEmpty);
    expect(readOnly.hasUnsavedChanges, isFalse);
    readOnly.clearTextSelection();
    readOnly.setTool(EditorTool.hand);
    expect(
      decodeReadingPosition(repo.getSetting(readingSettingKey(docId)))?.pageIndex,
      1,
    );
    expect(repo.getSetting(readerLayoutSettingKey), 'scroll');
  });

  test('raster encrypted continuous scroll never requests vector SVG and keeps PNG fallback', () async {
    final ctx = await _createRepo();
    addTearDown(() => _disposeRepo(ctx));
    final repo = ctx.repository;
    final fixture = File('test/fixtures/encrypted.pdf');
    final imported = await repo.importBook(fixture.path, password: 'secret');
    final docId = imported.id;
    final controller = EditorController(
      repository: repo,
      opened: repo.openDocument(docId),
      readOnly: false,
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    expect(controller.meta.book?.vector, 'raster');
    controller.setReaderLayout(ReaderLayout.scroll);
    controller.updateReaderWindow(const [0, 1], anchorIndex: 0);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(controller.debugReaderVectorBatchRequests, 0);
    expect(controller.readerVectorForPage(controller.pages[0].id), isNull);
    expect(controller.debugReaderScrollVectorActiveCount, 0);
    await controller.loadReaderPageModel(1);
    expect(controller.syncReaderScrollPage(1), isTrue);
    expect(controller.pageIndex, 1);
    final saved = decodeReadingPosition(repo.getSetting(readingSettingKey(docId)));
    expect(saved?.pageIndex, 1);
  });

  test('editor controller reorders pages through real FFI and persists order', () async {
    final ctx = await _createRepo();
    addTearDown(() => _disposeRepo(ctx));
    final repo = ctx.repository;
    final created = repo.createDocument(title: 'Reorder', kind: DocumentKind.paged);
    final controller = EditorController(
      repository: repo,
      opened: created,
      readOnly: false,
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    expect(controller.addPageAfterCurrent(), isTrue);
    expect(controller.addPageAfterCurrent(), isTrue);
    expect(await controller.flush(), isTrue);
    expect(controller.pages, hasLength(3));
    final firstId = controller.pages[0].id;
    final secondId = controller.pages[1].id;
    final thirdId = controller.pages[2].id;
    // Unflushed edit on the current page must survive the reorder save.
    controller.addStroke(
      const [Offset(10, 10), Offset(40, 40)],
      const [1, 1],
      false,
    );
    expect(controller.pages[2].annotationCount, 1);
    expect(controller.reorderPage(0, 2), isTrue);
    expect(controller.pages.map((page) => page.id), [secondId, thirdId, firstId]);
    expect(controller.page!.id, thirdId);
    expect(controller.pageIndex, 1);
    expect(controller.pages[1].annotationCount, 1);
    expect(await controller.flush(), isTrue);
    final saved = repo.openDocument(created.document.id);
    expect(saved.pages.map((page) => page.id), [secondId, thirdId, firstId]);
    expect(saved.pages.map((page) => page.index), [0, 1, 2]);
    expect(saved.pages[1].annotationCount, 1);
    expect(
      repo.getPage(created.document.id, pageId: thirdId).layers.first.elements,
      hasLength(1),
    );
    controller.undo();
    expect(controller.pages.map((page) => page.id), [firstId, secondId, thirdId]);
    expect(controller.page!.id, thirdId);
    expect(controller.pageIndex, 2);
    expect(await controller.flush(), isTrue);
    expect(
      repo.openDocument(created.document.id).pages.map((page) => page.id),
      [firstId, secondId, thirdId],
    );
    controller.redo();
    expect(await controller.flush(), isTrue);
    expect(
      repo.openDocument(created.document.id).pages.map((page) => page.id),
      [secondId, thirdId, firstId],
    );
  });
}
