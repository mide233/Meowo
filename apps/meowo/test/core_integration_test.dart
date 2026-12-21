import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Color;

import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/errors.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/data/export_models.dart';
import 'package:meowo/data/save_batch.dart';

import 'test_helpers.dart';

Map<String, dynamic> _assetJson(
  String id, {
  String name = 'a.bin',
  String mime = 'application/octet-stream',
  String kind = 'attachment',
  int size = 4,
  List<dynamic> references = const [],
  Object? referenced,
  Object? referenceCount,
}) => {
  'id': id,
  'name': name,
  'mime': mime,
  'kind': kind,
  'size': size,
  'referenced': referenced ?? references.isNotEmpty,
  'referenceCount': referenceCount ?? references.length,
  'references': references,
};

class _MalformedCatalogCore implements MeowoCore {
  _MalformedCatalogCore(this.response);

  final Map<String, dynamic> response;

  @override
  Map<String, dynamic> call(String op, [Map<String, dynamic>? args]) => response;

  @override
  RenderedRgbaBytes renderBookPageRgba(
    String documentId,
    int pageIndex,
    double scale, {
    int clipX = 0,
    int clipY = 0,
    int clipW = 0,
    int clipH = 0,
  }) => throw UnimplementedError();

  @override
  Uint8List getPagePacked(Map<String, dynamic> args) =>
      throw UnimplementedError();

  @override
  Map<String, dynamic> saveDocumentPacked(Uint8List payload) =>
      throw UnimplementedError();

  @override
  void close() {}
}

void main() {
  test('repository manages document lifecycle, folders and search', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final repo = harness.repository;

    final created = repo.createDocument(
      title: 'Physics',
      kind: DocumentKind.paged,
      paperPreset: 'A5',
      landscape: true,
      background: PageBackground.ruled,
    );
    final id = created.document.id;
    expect(created.pages, hasLength(1));
    expect(created.document.paper.background, PageBackground.ruled);
    expect(created.document.paper.width, greaterThan(created.document.paper.height));

    expect(repo.listDocuments(), hasLength(1));
    final renamed = repo.renameDocument(id, 'Linear Algebra');
    expect(renamed.title, 'Linear Algebra');
    expect(repo.toggleFavorite(id), isTrue);
    expect(repo.listDocuments(favorites: true), hasLength(1));

    final folder = repo.createFolder('School');
    final child = repo.createFolder('Term 1', parentId: folder.id);
    final grandchild = repo.createFolder('Week 1', parentId: child.id);
    expect(() => repo.createFolder('Too deep', parentId: grandchild.id), throwsA(isA<MeowoException>()));
    expect(repo.listFolders(), hasLength(3));

    repo.moveDocument(id, folder.id);
    expect(repo.listDocuments(folderId: folder.id).single.id, id);

    final page = repo.getPage(id, pageIndex: 0);
    final layerId = page.layers.first.id;
    final batch = SaveBatch()
      ..upsertElement(layerId, 0, const TextElement(
        id: 'search-text',
        x: 40,
        y: 40,
        w: 280,
        h: 80,
        markdown: '量子力学 notes',
      ));
    repo.saveDocument(id, batch);
    expect(repo.search('量子').single.id, id);
    expect(repo.listDocuments(query: 'Linear').single.id, id);
    expect(repo.listDocuments(query: '%'), isEmpty);

    repo.deleteDocument(id);
    expect(repo.listDocuments(), isEmpty);
    expect(repo.listDocuments(trash: true).single.id, id);
    repo.restoreDocument(id);
    expect(repo.listDocuments(), hasLength(1));
    repo.deleteDocument(id);
    repo.purgeDocument(id);
    expect(repo.listDocuments(trash: true), isEmpty);
    expect(File('${harness.dir.path}/documents/$id.meowo').existsSync(), isFalse);
  });

  test('list documents returns search snippets sync, async and read-only', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final repo = MeowoRepository(core: harness.core, libraryRoot: harness.dir.path);
    final created = repo.createDocument(title: 'Alpha Physics', kind: DocumentKind.paged);
    final id = created.document.id;
    final page = repo.getPage(id, pageId: created.pages.single.id);
    final layer = page.layers.single.id;
    repo.saveDocument(
      id,
      SaveBatch()
        ..upsertElement(
          layer,
          0,
          const TextElement(
            id: 'snippet-text',
            x: 40,
            y: 40,
            w: 280,
            h: 100,
            markdown: 'Quantum mechanics introduces wave functions.',
          ),
        ),
    );
    final titleOnly = repo.createDocument(title: 'UniqueTitleOnly', kind: DocumentKind.paged);

    final sync = repo.listDocuments(query: '  quantum  ');
    expect(sync.map((doc) => doc.id), [id]);
    final snippet = sync.single.snippets.single;
    expect(snippet.match, 'Quantum');
    expect(snippet.text, '${snippet.before}${snippet.match}${snippet.after}');
    expect(snippet.text.toLowerCase(), contains('quantum mechanics'));
    expect(snippet.after.toLowerCase(), contains('introduces'));
    expect(repo.listDocuments(query: 'QUANTUM').single.snippets.single.match, 'Quantum');

    final unfiltered = repo.listDocuments();
    expect(unfiltered.every((doc) => doc.snippets.isEmpty), isTrue);
    final blankQuery = repo.listDocuments(query: '   ');
    expect(blankQuery.every((doc) => doc.snippets.isEmpty), isTrue);
    expect(repo.listDocuments(query: 'no-such-term-xyz'), isEmpty);

    final titleHit = repo.listDocuments(query: 'UniqueTitleOnly');
    expect(titleHit.map((doc) => doc.id), [titleOnly.document.id]);
    expect(titleHit.single.snippets, isEmpty);

    final asyncDocs = await repo.listDocumentsAsync(query: '  quantum  ');
    expect(asyncDocs.map((doc) => doc.id), sync.map((doc) => doc.id));
    expect(asyncDocs.single.snippets.single.toJson(), snippet.toJson());
    final asyncTitleHit = await repo.listDocumentsAsync(query: 'UniqueTitleOnly');
    expect(asyncTitleHit.single.snippets, isEmpty);

    final secondCore = await MeowoCore.open(harness.dir.path);
    addTearDown(secondCore.close);
    final readOnly = MeowoRepository(core: secondCore, libraryRoot: harness.dir.path);
    expect(readOnly.readOnly, isTrue);
    final roSync = readOnly.listDocuments(query: 'quantum');
    expect(roSync.single.id, id);
    expect(roSync.single.snippets.single.toJson(), snippet.toJson());
    final roAsync = await readOnly.listDocumentsAsync(query: 'quantum');
    expect(roAsync.single.id, id);
    expect(roAsync.single.snippets.single.toJson(), snippet.toJson());
  });

  test('sync list documents wraps malformed responses as bad_core', () {
    final malformed = <Map<String, dynamic>>[
      {'items': 'bad'},
      {
        'items': ['bad'],
      },
      {
        'items': [
          {'id': 'doc', 'snippets': 'bad'},
        ],
      },
      {
        'items': [
          {
            'id': 'doc',
            'snippets': [
              {'before': '', 'match': '', 'after': ''},
            ],
          },
        ],
      },
    ];
    for (final response in malformed) {
      final repo = MeowoRepository(
        core: _MalformedCatalogCore(response),
        libraryRoot: '/tmp',
      );
      expect(
        () => repo.listDocuments(),
        throwsA(
          isA<MeowoException>()
              .having((error) => error.code, 'code', 'bad_core')
              .having((error) => error.message, 'message', contains('list_documents')),
        ),
        reason: '$response',
      );
    }
  });

  test('save batch persists entities incrementally and exports snapshot', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final repo = harness.repository;
    final created = repo.createDocument(title: 'Batch', kind: DocumentKind.paged);
    final id = created.document.id;
    final page = repo.getPage(id, pageId: created.pages.single.id);
    final layer = page.layers.single.id;

    final stroke = StrokeElement(
      id: 's-1',
      color: const Color(0xFF112233),
      width: 3,
      opacity: 0.9,
      highlighter: false,
      points: const [StrokePoint(Offset(10, 20), 0.5), StrokePoint(Offset(30, 40), 1)],
    );
    final updatedAt = repo.saveDocument(
      id,
      SaveBatch()..upsertElement(layer, 0, stroke),
    );
    expect(updatedAt, greaterThan(0));
    final reloaded = repo.getPage(id, pageId: page.id);
    expect(reloaded.layers.single.elements, hasLength(1));
    expect((reloaded.layers.single.elements.single as StrokeElement).points.last.offset, const Offset(30, 40));

    // Add a second page with an explicit full page order.
    final newPage = PageModel(
      id: 'page-2',
      index: 1,
      width: page.width,
      height: page.height,
      background: PageBackground.blank,
      isNotePage: false,
      sourceIndex: null,
      sourceAssetId: null,
      body: null,
      layers: [
        PageLayer(id: 'layer-2', index: 0, name: '', visible: true, locked: false, opacity: 1, elements: const []),
      ],
    );
    final orderBatch = SaveBatch()
      ..upsertPage(newPage)
      ..upsertLayer(newPage.id, newPage.layers.single)
      ..setPageOrder([page.id, newPage.id]);
    repo.saveDocument(id, orderBatch);
    final opened = repo.openDocument(id);
    expect(opened.pages.map((p) => p.id), [page.id, 'page-2']);

    // Delete the second page; order remains contiguous.
    final deleteBatch = SaveBatch()
      ..deletePage('page-2')
      ..setPageOrder([page.id]);
    repo.saveDocument(id, deleteBatch);
    expect(repo.openDocument(id).pages.single.id, page.id);

    // Delete an element without reordering is rejected; with order succeeds.
    final addSecond = SaveBatch()
      ..upsertElement(layer, 1, const TextElement(id: 't-2', x: 1, y: 2, w: 30, h: 40, markdown: 'x'));
    repo.saveDocument(id, addSecond);
    expect(
      () => repo.saveDocument(id, SaveBatch()..deleteElement('s-1')),
      throwsA(isA<MeowoException>()),
    );
    repo.saveDocument(
      id,
      SaveBatch()
        ..deleteElement('s-1')
        ..setElementOrder(layer, ['t-2']),
    );
    final afterDelete = repo.getPage(id, pageId: page.id);
    expect(afterDelete.layers.single.elements.single.id, 't-2');

    final target = File('${harness.dir.path}/snapshot.meowo');
    final exported = await repo.exportDocument(id, target.path);
    expect(exported.path, target.path);
    expect(exported.size, greaterThan(0));
    expect(target.existsSync(), isTrue);
    expect(File('${target.path}-wal').existsSync(), isFalse);
    expect(
      () => repo.exportDocument(id, target.path),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'target_exists')),
    );
  });

  test('assets stream through worker isolate and protect references', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final repo = harness.repository;
    final created = repo.createDocument(title: 'Assets', kind: DocumentKind.paged);
    final id = created.document.id;
    final source = File('${harness.dir.path}/notes.bin');
    final bytes = List<int>.generate(2 * 1024 * 1024 + 17, (i) => (i * 31) & 0xff);
    source.writeAsBytesSync(bytes);

    final asset = await repo.addAssetFromFile(id, source.path, name: 'notes.bin', kind: 'attachment');
    expect(asset.size, bytes.length);
    expect(asset.kind, 'attachment');
    expect(repo.search('notes.bin').single.id, id);

    final extracted = File('${harness.dir.path}/cache/out.bin');
    repo.extractAsset(id, asset.id, extracted.path);
    expect(extracted.readAsBytesSync(), bytes);

    final asyncTarget = File('${harness.dir.path}/cache/out-async.bin');
    final asyncExtracted = await repo.extractAssetAsync(id, asset.id, asyncTarget.path);
    expect(asyncExtracted.path, asyncTarget.path);
    expect(asyncExtracted.size, bytes.length);
    expect(asyncExtracted.mime, asset.mime);
    expect(asyncTarget.readAsBytesSync(), bytes);
    await expectLater(
      repo.extractAssetAsync(id, 'missing-asset', '${harness.dir.path}/cache/missing.bin'),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'asset_not_found')),
    );
    final directoryTarget = Directory('${harness.dir.path}/cache/extract-dir')
      ..createSync(recursive: true);
    await expectLater(
      repo.extractAssetAsync(id, asset.id, directoryTarget.path),
      throwsA(
        isA<MeowoException>()
            .having((e) => e.code, 'code', 'file_write_failed')
            .having((e) => e.message, 'message', isNotEmpty),
      ),
    );
    expect(directoryTarget.existsSync(), isTrue);
    final existingTarget = File('${harness.dir.path}/cache/existing.bin')
      ..writeAsBytesSync([9, 8, 7]);
    final symlinkTarget = Link('${harness.dir.path}/cache/extract-link.bin')
      ..createSync(existingTarget.path);
    await expectLater(
      repo.extractAssetAsync(id, asset.id, symlinkTarget.path),
      throwsA(
        isA<MeowoException>()
            .having((e) => e.code, 'code', 'file_write_failed')
            .having((e) => e.message, 'message', isNotEmpty),
      ),
    );
    expect(FileSystemEntity.isLinkSync(symlinkTarget.path), isTrue);
    expect(existingTarget.readAsBytesSync(), [9, 8, 7]);

    final page = repo.getPage(id, pageId: created.pages.single.id);
    final layer = page.layers.single.id;
    repo.saveDocument(
      id,
      SaveBatch()
        ..upsertElement(layer, 0, AttachmentElement(
          id: 'att-1',
          x: 10,
          y: 20,
          w: 220,
          h: 50,
          assetId: asset.id,
          name: asset.name,
          mime: asset.mime,
          size: asset.size,
        )),
    );
    final listed = repo.listAssets(id).single;
    expect(listed.referenced, isTrue);
    expect(listed.referenceCount, 1);
    expect(listed.references.single.pageIndex, 0);
    expect(listed.name, 'notes.bin');
    expect(listed.size, bytes.length);

    final listedAsync = (await repo.listAssetsAsync(id)).single;
    expect(listedAsync.id, listed.id);
    expect(listedAsync.name, listed.name);
    expect(listedAsync.mime, listed.mime);
    expect(listedAsync.kind, listed.kind);
    expect(listedAsync.size, listed.size);
    expect(listedAsync.referenced, isTrue);
    expect(listedAsync.referenceCount, 1);
    expect(listedAsync.references.single.type, listed.references.single.type);
    expect(listedAsync.references.single.pageIndex, 0);
    expect(listedAsync.references.single.elementId, 'att-1');

    expect(
      () => repo.deleteAsset(id, asset.id),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'asset_in_use')),
    );
    await expectLater(
      repo.deleteAssetAsync(id, asset.id),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'asset_in_use')),
    );
    expect(await repo.listAssetsAsync(id), hasLength(1));

    repo.saveDocument(id, SaveBatch()..deleteElement('att-1'));
    final unreferenced = (await repo.listAssetsAsync(id)).single;
    expect(unreferenced.referenced, isFalse);
    expect(unreferenced.referenceCount, 0);
    expect(unreferenced.references, isEmpty);
    await repo.deleteAssetAsync(id, asset.id);
    expect(await repo.listAssetsAsync(id), isEmpty);
    await expectLater(
      repo.deleteAssetAsync(id, asset.id),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'asset_not_found')),
    );

    // Sync deletion remains available for callers that still use it.
    final secondSource = File('${harness.dir.path}/second.bin')
      ..writeAsBytesSync([4, 5, 6]);
    final secondAsset = await repo.addAssetFromFile(
      id,
      secondSource.path,
      name: 'second.bin',
    );
    expect((await repo.listAssetsAsync(id)).single.id, secondAsset.id);
    repo.deleteAsset(id, secondAsset.id);
    expect(repo.listAssets(id), isEmpty);
  });

  test('imports PDF and Markdown, renders vector pages and exports PDF', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final repo = harness.repository;

    final pdf = File('${harness.dir.path}/vector.pdf');
    writeTestPdf(pdf);
    final probe = await repo.probeBook(pdf.path);
    expect(probe.pageCount, 2);
    expect(probe.encrypted, isFalse);
    expect(probe.format, contains('PDF'));

    final progress = File('${harness.dir.path}/import.json');
    final imported = await repo.importBook(pdf.path, progressPath: progress.path);
    expect(imported.pages, 2);
    final opened = repo.openDocument(imported.id);
    expect(opened.document.kind, DocumentKind.book);
    expect(opened.document.book?.format, 'pdf');
    expect(opened.document.book?.supportsVector, isTrue);
    expect(opened.pages, hasLength(2));
    expect(opened.pages.first.sourceIndex, 0);
    expect(opened.pages.first.annotationCount, 0);
    final sourcePage = repo.getPage(imported.id, pageId: opened.pages.first.id);
    expect(sourcePage.textContent, contains('Hello Vector'));
    expect(sourcePage.toPageWriteJson().containsKey('textContent'), isFalse);
    final readerInfo = await repo.getBookReaderInfo(imported.id);
    expect(readerInfo.available, isTrue);
    expect(readerInfo.pageCount, 2);
    final readerBatch = await repo.getBookPageReaderData(imported.id, const [0, 1]);
    expect(readerBatch.failedIndexes, isEmpty);
    expect(readerBatch.pages, hasLength(2));
    expect(
      readerBatch.pageAt(0)!.lines.map((line) => line.text).join('\n'),
      contains('Hello Vector'),
    );
    final bookSearch = await repo.searchBookText(imported.id, 'Hello');
    expect(bookSearch.mode, BookSearchMode.vector);
    expect(bookSearch.textOnly, isFalse);
    expect(bookSearch.matches.first.pageIndex, 0);
    expect(bookSearch.matches.first.quads, isNotEmpty);
    repo.setSetting('reader.test', 'ok');
    final listedSettings = await repo.listSettings(prefix: 'reader.');
    expect(listedSettings['reader.test'], 'ok');
    expect(repo.search('Hello Vector').single.id, imported.id);

    final svgPages = await repo.renderBookPagesSvg(imported.id, [0, 1]);
    expect(svgPages.keys.toSet(), {0, 1});
    for (final svg in svgPages.values) {
      expect(svg.startsWith('<svg'), isTrue);
      expect(svg, contains('<path'));
    }

    final overlayDir = Directory('${harness.dir.path}/overlays')..createSync();
    final target = File('${harness.dir.path}/out.pdf');
    final export = await repo.exportPdf(
      documentId: imported.id,
      targetPath: target.path,
      pageIndexes: const [0, 1],
      overlayDir: overlayDir.path,
      progressPath: '${harness.dir.path}/export-progress.json',
      cancelPath: '${harness.dir.path}/cancel.flag',
    );
    expect(export.ok, isTrue);
    expect(export.cancelled, isFalse);
    expect(export.exportedPages, [1, 2]);
    expect(export.vectorPages, [1, 2]);
    expect(export.fallbackPages, isEmpty);
    expect(target.existsSync(), isTrue);
    expect(target.lengthSync(), greaterThan(200));

    final markdown = File('${harness.dir.path}/notes.md')
      ..writeAsStringSync('# Lecture\n\nQuantum mechanics notes.');
    final md = await repo.importMarkdown(markdown.path);
    expect(md.pages, 1);
    final mdDoc = repo.openDocument(md.id);
    expect(mdDoc.document.kind, DocumentKind.paged);
    expect(mdDoc.pages.single.hasBody, isTrue);
    final mdPage = repo.getPage(md.id, pageId: mdDoc.pages.single.id);
    expect(mdPage.body?.markdown, contains('Quantum mechanics'));
    expect(repo.search('Quantum mechanics').map((d) => d.id), contains(md.id));
  });

  test('encrypted PDF requires password and uses raster fallback', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final repo = harness.repository;
    final fixture = File('test/fixtures/encrypted.pdf');
    expect(fixture.existsSync(), isTrue);
    await expectLater(
      repo.probeBook(fixture.path),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'book_password_required')),
    );
    await expectLater(
      repo.probeBook(fixture.path, password: 'wrong'),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'book_password_invalid')),
    );
    final probe = await repo.probeBook(fixture.path, password: 'secret');
    expect(probe.pageCount, 2);
    expect(probe.encrypted, isTrue);
    await expectLater(
      repo.importBook(fixture.path, password: 'wrong'),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'book_password_invalid')),
    );
    final imported = await repo.importBook(fixture.path, password: 'secret');
    final opened = repo.openDocument(imported.id);
    expect(opened.document.book?.vector, 'raster');
    expect(opened.document.book?.vectorFallbackReason, 'encrypted_pdf');
    expect(opened.document.book?.encrypted, isTrue);
    await expectLater(
      repo.renderBookPagesSvg(imported.id, const [0]),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'vector_unavailable')),
    );
    final overlayDir = Directory('${harness.dir.path}/enc-overlays')..createSync();
    final target = File('${harness.dir.path}/enc-out.pdf');
    final result = await repo.exportPdf(
      documentId: imported.id,
      targetPath: target.path,
      pageIndexes: const [0, 1],
      overlayDir: overlayDir.path,
      progressPath: '${harness.dir.path}/enc-progress.json',
      cancelPath: '${harness.dir.path}/enc-cancel.flag',
    );
    expect(result.fallbackPages, hasLength(2));
    expect(result.fallbackPages.first.reason, 'encrypted_pdf');
    expect(result.vectorPages, isEmpty);
    expect(target.existsSync(), isTrue);
    // ImportResult type is referenced via exported models.
    final PdfExportResult typed = result;
    expect(typed.exportedPages, [1, 2]);
  });

  test('second instance is read-only while the first keeps writing', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final first = harness.repository;
    final created = first.createDocument(title: 'Shared', kind: DocumentKind.paged);
    final id = created.document.id;

    final secondCore = await MeowoCore.open(harness.dir.path);
    addTearDown(secondCore.close);
    final second = MeowoRepository(core: secondCore, libraryRoot: harness.dir.path);
    expect(second.workspaceInfo().readOnly, isTrue);
    expect(second.listDocuments(), hasLength(1));
    expect(second.openDocument(id).document.title, 'Shared');
    final source = File('${harness.dir.path}/ro.bin')..writeAsBytesSync([1, 2, 3]);
    final asset = await first.addAssetFromFile(id, source.path, name: 'ro.bin');
    final roAssets = await second.listAssetsAsync(id);
    expect(roAssets.single.id, asset.id);
    expect(roAssets.single.name, 'ro.bin');
    await expectLater(
      second.deleteAssetAsync(id, asset.id),
      throwsA(
        isA<MeowoException>().having((e) => e.code, 'code', 'workspace_read_only'),
      ),
    );
    expect((await first.listAssetsAsync(id)).single.id, asset.id);
    final roTarget = File('${harness.dir.path}/ro-extract.bin');
    final roExtracted = await second.extractAssetAsync(id, asset.id, roTarget.path);
    expect(roExtracted.size, 3);
    expect(roTarget.readAsBytesSync(), [1, 2, 3]);
    await expectLater(
      second.extractAssetAsync(
        id,
        'missing-asset',
        '${harness.dir.path}/ro-missing.bin',
      ),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'asset_not_found')),
    );
    expect(
      () => second.createDocument(title: 'No', kind: DocumentKind.paged),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'workspace_read_only')),
    );
    expect(
      () => second.setSetting('locale', 'zh'),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'workspace_read_only')),
    );
    expect(first.toggleFavorite(id), isTrue);
    expect(second.listDocuments().single.favorite, isTrue);
  });

  group('asset response parsers', () {
    test('parseAssetListResponse accepts consistent assets and references', () {
      final parsed = parseAssetListResponse({
        'assets': [
          _assetJson(
            'a1',
            name: 'notes.bin',
            mime: 'application/octet-stream',
            kind: 'attachment',
            size: 3,
            references: [
              {
                'type': 'attachment',
                'pageId': 'p1',
                'pageIndex': 0,
                'layerId': 'l1',
                'elementId': 'e1',
              },
            ],
          ),
          _assetJson('a2', references: [
            {'type': 'book'},
          ]),
          _assetJson('a3'),
        ],
      });
      expect(parsed, hasLength(3));
      expect(parsed[0].id, 'a1');
      expect(parsed[0].name, 'notes.bin');
      expect(parsed[0].size, 3);
      expect(parsed[0].referenced, isTrue);
      expect(parsed[0].referenceCount, 1);
      expect(parsed[0].references.single.type, 'attachment');
      expect(parsed[0].references.single.pageIndex, 0);
      expect(parsed[0].references.single.layerId, 'l1');
      expect(parsed[0].references.single.elementId, 'e1');
      expect(parsed[1].referenced, isTrue);
      expect(parsed[1].references.single.type, 'book');
      expect(parsed[1].references.single.pageIndex, isNull);
      expect(parsed[1].references.single.layerId, isNull);
      expect(parsed[1].references.single.elementId, isNull);
      expect(parsed[2].referenced, isFalse);
      expect(parsed[2].referenceCount, 0);
      expect(parsed[2].references, isEmpty);
    });

    test('parseAssetListResponse rejects malformed envelopes and fields', () {
      expect(() => parseAssetListResponse(null), throwsFormatException);
      expect(() => parseAssetListResponse([]), throwsFormatException);
      expect(() => parseAssetListResponse({}), throwsFormatException);
      expect(() => parseAssetListResponse({'assets': {}}), throwsFormatException);
      expect(() => parseAssetListResponse({'assets': ['bad']}), throwsFormatException);
      expect(
        () => parseAssetListResponse({
          'assets': [_assetJson('a1'), _assetJson('a1')],
        }),
        throwsFormatException,
      );
      expect(
        () => parseAssetListResponse({
          'assets': [_assetJson('')],
        }),
        throwsFormatException,
      );

      final badAssets = <Map<String, dynamic>>[
        {..._assetJson('a1'), 'id': 5},
        {..._assetJson('a1'), 'id': null},
        {..._assetJson('a1'), 'name': 5},
        {..._assetJson('a1'), 'mime': null},
        {..._assetJson('a1'), 'kind': true},
        {..._assetJson('a1'), 'size': -1},
        {..._assetJson('a1'), 'size': 1.5},
        {..._assetJson('a1'), 'size': '4'},
        {..._assetJson('a1'), 'size': null},
        {..._assetJson('a1'), 'referenced': 1},
        {..._assetJson('a1'), 'referenced': null},
        {..._assetJson('a1'), 'referenceCount': -1},
        {..._assetJson('a1'), 'referenceCount': 0.0},
        {..._assetJson('a1'), 'referenceCount': '0'},
        {..._assetJson('a1'), 'references': {}},
        {..._assetJson('a1'), 'references': ['bad']},
      ];
      for (final bad in badAssets) {
        expect(
          () => parseAssetListResponse({'assets': [bad]}),
          throwsFormatException,
          reason: '$bad',
        );
      }
      for (final key in [
        'id',
        'name',
        'mime',
        'kind',
        'size',
        'referenced',
        'referenceCount',
        'references',
      ]) {
        final missing = Map<String, dynamic>.of(_assetJson('a1'))..remove(key);
        expect(
          () => parseAssetListResponse({'assets': [missing]}),
          throwsFormatException,
          reason: key,
        );
      }
    });

    test('parseAssetListResponse validates references and consistency', () {
      final badReferences = <Object?>[
        null,
        'bad',
        5,
        {},
        {'type': ''},
        {'type': 5},
        {'type': 'element', 'pageIndex': -1},
        {'type': 'element', 'pageIndex': 1.5},
        {'type': 'element', 'pageIndex': '0'},
        {'type': 'element', 'elementId': 5},
        {'type': 'element', 'layerId': false},
        {'type': 'element', 'pageId': 7},
      ];
      for (final ref in badReferences) {
        expect(
          () => parseAssetListResponse({
            'assets': [
              _assetJson('a1', references: [ref]),
            ],
          }),
          throwsFormatException,
          reason: '$ref',
        );
      }
      expect(
        () => parseAssetListResponse({
          'assets': [_assetJson('a1', referenced: true)],
        }),
        throwsFormatException,
      );
      expect(
        () => parseAssetListResponse({
          'assets': [
            _assetJson('a1', referenced: false, references: [
              {'type': 'book'},
            ]),
          ],
        }),
        throwsFormatException,
      );
      expect(
        () => parseAssetListResponse({
          'assets': [_assetJson('a1', referenceCount: 1)],
        }),
        throwsFormatException,
      );
      expect(
        () => parseAssetListResponse({
          'assets': [
            _assetJson('a1', referenceCount: 2, references: [
              {'type': 'book'},
            ]),
          ],
        }),
        throwsFormatException,
      );
      final parsed = parseAssetListResponse({
        'assets': [
          _assetJson('a1', references: [
            {
              'type': 'book',
              'pageIndex': null,
              'elementId': null,
              'layerId': null,
              'pageId': null,
            },
          ]),
        ],
      });
      expect(parsed.single.references.single.pageIndex, isNull);
      expect(parsed.single.references.single.elementId, isNull);
      expect(parsed.single.references.single.layerId, isNull);
    });

    test('validateDeleteAssetResponse checks id and deleted flag strictly', () {
      expect(
        () => validateDeleteAssetResponse({'id': 'a1', 'deleted': true}, 'a1'),
        returnsNormally,
      );
      expect(
        () => validateDeleteAssetResponse(
          {'id': 'a1', 'deleted': true, 'extra': 1},
          'a1',
        ),
        returnsNormally,
      );
      for (final bad in <Object?>[
        null,
        [],
        {},
        {'id': 'a1'},
        {'id': 'a1', 'deleted': false},
        {'id': 'a1', 'deleted': 1},
        {'id': 'a1', 'deleted': 'true'},
        {'id': 'a2', 'deleted': true},
        {'id': 5, 'deleted': true},
        {'deleted': true},
      ]) {
        expect(
          () => validateDeleteAssetResponse(bad, 'a1'),
          throwsFormatException,
          reason: '$bad',
        );
      }
    });
  });
}
