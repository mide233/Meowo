import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Color, Offset;

import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/errors.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/db_worker.dart';
import 'package:meowo/data/export_models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/data/save_batch.dart';
import 'package:meowo/features/editor/editor_controller.dart';
import 'package:meowo/platform/open_temp_cleanup.dart';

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
  RenderedRgbaBytes renderEpubReflowRgba(
    String documentId,
    int pageIndex, {
    required double width,
    required double height,
    required double fontSize,
    required double scale,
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
    expect(RegExp(r'^[0-9a-f]{64}$').hasMatch(asset.id), isTrue);

    final cacheDir = Directory('${harness.dir.path}/cache')..createSync();
    final extracted = File('${cacheDir.path}/out.bin');
    repo.extractAsset(id, asset.id, extracted.path);
    expect(extracted.readAsBytesSync(), bytes);

    final asyncTarget = File('${cacheDir.path}/out-async.bin');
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
            .having((e) => e.code, 'code', anyOf('file_write_failed', 'target_exists'))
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
            .having((e) => e.code, 'code', anyOf('file_write_failed', 'target_exists'))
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
    expect(repo.search('notes.bin').single.id, id);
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
    // In vNext content-addressed storage, listAssets lists document-referenced
    // blobs; removing the element unreferences the blob so it can be deleted.
    expect(await repo.listAssetsAsync(id), isEmpty);
    await repo.deleteAssetAsync(id, asset.id);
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
    expect(repo.assetInfo(id, secondAsset.id).id, secondAsset.id);
    repo.deleteAsset(id, secondAsset.id);
    expect(
      () => repo.assetInfo(id, secondAsset.id),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'asset_not_found')),
    );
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
    expect(opened.document.book?.vector, 'rgba');
    expect(opened.document.book?.supportsVector, isTrue);
    expect(opened.pages, hasLength(2));
    expect(opened.pages.first.sourceIndex, 0);
    expect(opened.pages.first.annotationCount, 0);

    // Advance background full-text indexing so stored textContent and FTS are populated.
    var indexStatus = await repo.getBookIndexStatus(imported.id);
    while (!indexStatus.done) {
      indexStatus = await repo.indexBookPagesStep(imported.id, batchSize: 16);
    }
    expect(indexStatus.done, isTrue);
    expect(indexStatus.indexedPages, 2);
    expect(indexStatus.totalPages, 2);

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

    for (final pageIndex in const [0, 1]) {
      final rendered = await repo.renderBookPageRgba(
        imported.id,
        pageIndex,
        scale: 1.0,
      );
      expect(rendered, isNotNull);
      expect(rendered!.width, greaterThan(0));
      expect(rendered.height, greaterThan(0));
      expect(rendered.pixels.length, rendered.stride * rendered.height);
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
    final mdPage = repo.getPage(md.id, pageId: mdDoc.pages.single.id);
    expect(
      (mdPage.layers.single.elements.single as TextElement).markdown,
      contains('Quantum mechanics'),
    );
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
    expect(opened.document.book?.vector, 'rgba');
    expect(opened.document.book?.encrypted, isTrue);
    await expectLater(
      repo.renderBookPageRgba(imported.id, 0, scale: 1.0),
      throwsA(isA<MeowoException>()),
    );
    await repo.unlockBookSession(imported.id, 'secret');
    final unlockedRgba = await repo.renderBookPageRgba(
      imported.id,
      0,
      scale: 1.0,
    );
    expect(unlockedRgba, isNotNull);
    expect(unlockedRgba!.width, greaterThan(0));
    expect(unlockedRgba.height, greaterThan(0));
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
    expect(target.existsSync(), isTrue);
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
    addTearDown(second.dispose);
    expect(second.workspaceInfo().readOnly, isTrue);
    expect(second.workspaceInfo().schema, 5);
    expect(second.listDocuments(), hasLength(1));
    expect(second.openDocument(id).document.title, 'Shared');
    final source = File('${harness.dir.path}/ro.bin')..writeAsBytesSync([1, 2, 3]);
    final asset = await first.addAssetFromFile(id, source.path, name: 'ro.bin');
    final page = first.getPage(id, pageId: created.pages.single.id);
    first.saveDocument(
      id,
      SaveBatch()
        ..upsertElement(
          page.layers.single.id,
          0,
          AttachmentElement(
            id: 'ro-att-1',
            x: 10,
            y: 10,
            w: 120,
            h: 40,
            assetId: asset.id,
            name: 'ro.bin',
            mime: asset.mime,
            size: asset.size,
          ),
        ),
    );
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

  group('Storage vNext integration', () {
    int crc32(List<int> bytes) {
      var crc = 0xffffffff;
      for (final b in bytes) {
        crc ^= b;
        for (var i = 0; i < 8; i++) {
          crc = (crc & 1) != 0 ? (crc >>> 1) ^ 0xedb88320 : (crc >>> 1);
        }
      }
      return (crc ^ 0xffffffff) & 0xffffffff;
    }

    void writeMinimalEpub(File file) {
      final entries = <MapEntry<String, List<int>>>[
        MapEntry('mimetype', utf8.encode('application/epub+zip')),
        MapEntry(
          'META-INF/container.xml',
          utf8.encode(
            '<?xml version="1.0" encoding="UTF-8"?>'
            '<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">'
            '<rootfiles><rootfile full-path="OEBPS/content.opf" '
            'media-type="application/oebps-package+xml"/></rootfiles></container>',
          ),
        ),
        MapEntry(
          'OEBPS/content.opf',
          utf8.encode(
            '<?xml version="1.0" encoding="UTF-8"?>'
            '<package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="uid">'
            '<metadata xmlns:dc="http://purl.org/dc/elements/1.1/">'
            '<dc:title>Bake Test Book</dc:title>'
            '<dc:creator>Meowo Test</dc:creator>'
            '<dc:language>en</dc:language>'
            '<dc:identifier id="uid">urn:uuid:12345678-1234-1234-1234-1234567890ab</dc:identifier>'
            '</metadata>'
            '<manifest>'
            '<item id="ch1" href="ch1.xhtml" media-type="application/xhtml+xml"/>'
            '</manifest>'
            '<spine><itemref idref="ch1"/></spine>'
            '</package>',
          ),
        ),
        MapEntry(
          'OEBPS/ch1.xhtml',
          utf8.encode(
            '<?xml version="1.0" encoding="UTF-8"?>'
            '<html xmlns="http://www.w3.org/1999/xhtml">'
            '<head><title>Chapter 1</title></head>'
            '<body><h1>Hello Baked EPUB</h1>'
            '<p>Fixed layout PDF baking preserves crisp typography and ink.</p>'
            '</body></html>',
          ),
        ),
      ];

      final out = BytesBuilder();
      final central = BytesBuilder();
      void writeU16(BytesBuilder b, int v) => b.add([v & 0xff, (v >> 8) & 0xff]);
      void writeU32(BytesBuilder b, int v) => b.add([
        v & 0xff,
        (v >> 8) & 0xff,
        (v >> 16) & 0xff,
        (v >> 24) & 0xff,
      ]);

      for (final entry in entries) {
        final nameBytes = utf8.encode(entry.key);
        final data = entry.value;
        final c = crc32(data);
        final offset = out.length;

        // Local file header (stored, method 0).
        writeU32(out, 0x04034b50);
        writeU16(out, 20);
        writeU16(out, 0);
        writeU16(out, 0);
        writeU16(out, 0);
        writeU16(out, 0);
        writeU32(out, c);
        writeU32(out, data.length);
        writeU32(out, data.length);
        writeU16(out, nameBytes.length);
        writeU16(out, 0);
        out.add(nameBytes);
        out.add(data);

        // Central directory header.
        writeU32(central, 0x02014b50);
        writeU16(central, 20);
        writeU16(central, 20);
        writeU16(central, 0);
        writeU16(central, 0);
        writeU16(central, 0);
        writeU16(central, 0);
        writeU32(central, c);
        writeU32(central, data.length);
        writeU32(central, data.length);
        writeU16(central, nameBytes.length);
        writeU16(central, 0);
        writeU16(central, 0);
        writeU16(central, 0);
        writeU16(central, 0);
        writeU32(central, 0);
        writeU32(central, offset);
        central.add(nameBytes);
      }

      final cdOffset = out.length;
      final cdBytes = central.toBytes();
      out.add(cdBytes);

      // End of central directory record.
      writeU32(out, 0x06054b50);
      writeU16(out, 0);
      writeU16(out, 0);
      writeU16(out, entries.length);
      writeU16(out, entries.length);
      writeU32(out, cdBytes.length);
      writeU32(out, cdOffset);
      writeU16(out, 0);

      file.writeAsBytesSync(out.toBytes());
    }

    test('workspace schema v4 uses single workspace.sqlite and NativeDbWorker handles warm calls', () async {
      final harness = await createHarness();
      addTearDown(harness.dispose);
      expect(harness.repository.workspaceInfo().schema, 5);
      expect(File('${harness.dir.path}/workspace.sqlite').existsSync(), isTrue);

      final created = harness.repository.createDocument(
        title: 'Warm Worker Note',
        kind: DocumentKind.paged,
      );

      final worker = NativeDbWorker(libraryRoot: harness.dir.path);
      addTearDown(worker.dispose);

      final results = await Future.wait([
        worker.invoke('workspace_info', const {}),
        worker.invoke('list_documents', const {'trash': false, 'favorites': false, 'sort': 'updated'}),
        worker.invoke('list_folders', const {}),
      ]);
      expect(results[0]['schema'], 5);
      final items = results[1]['items'] as List;
      expect(items, hasLength(1));
      expect((items.single as Map)['id'], created.document.id);
      expect(results[2]['items'], isEmpty);

      // Sequential reuse stays warm on the same isolate.
      final second = await worker.invoke('workspace_info', const {});
      expect(second['schema'], 5);

      worker.dispose();
      expect(worker.isDisposed, isTrue);
      await expectLater(
        worker.invoke('workspace_info', const {}),
        throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'invalid_handle')),
      );
    });

    test('NativeDbWorker reset aborts startup cleanly and can restart', () async {
      final harness = await createHarness();
      addTearDown(harness.dispose);
      final worker = NativeDbWorker(libraryRoot: harness.dir.path);
      addTearDown(worker.dispose);

      final pending = worker.invoke('workspace_info', const {});
      final pendingResult = expectLater(
        pending,
        throwsA(
          isA<MeowoException>().having((e) => e.code, 'code', 'invalid_handle'),
        ),
      );
      await worker.reset();
      await pendingResult;

      final recovered = await worker.invoke('workspace_info', const {});
      expect(recovered['schema'], 5);
      await worker.disposeAndWait();
      expect(worker.isDisposed, isTrue);
    });

    test('exportOriginalBook streams a 1:1 byte-identical PDF and enforces overwrite', () async {
      final harness = await createHarness();
      addTearDown(harness.dispose);
      final repo = harness.repository;

      final sourcePdf = File('${harness.dir.path}/original.pdf');
      writeTestPdf(sourcePdf, padding: 128);
      final expectedBytes = sourcePdf.readAsBytesSync();

      final imported = await repo.importBook(sourcePdf.path);
      final target = File('${harness.dir.path}/exported-original.pdf');
      final exported = await repo.exportOriginalBook(imported.id, target.path);
      expect(exported.path, target.path);
      expect(exported.size, expectedBytes.length);
      expect(target.existsSync(), isTrue);
      expect(target.readAsBytesSync(), expectedBytes);

      // Overwrite=false refuses replacing an existing file.
      await expectLater(
        repo.exportOriginalBook(imported.id, target.path, overwrite: false),
        throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'target_exists')),
      );
      // Overwrite=true succeeds and stays byte-identical.
      final overwritten = await repo.exportOriginalBook(
        imported.id,
        target.path,
        overwrite: true,
      );
      expect(overwritten.size, expectedBytes.length);
      expect(target.readAsBytesSync(), expectedBytes);
    });

    test('indexBookPagesStep and getBookIndexStatus incrementally index pages for FTS search', () async {
      final harness = await createHarness();
      addTearDown(harness.dispose);
      final repo = harness.repository;

      final pdf = File('${harness.dir.path}/indexable.pdf');
      writeTestPdf(pdf);
      final imported = await repo.importBook(pdf.path);

      var status = await repo.getBookIndexStatus(imported.id);
      expect(status.documentId, imported.id);
      expect(status.totalPages, 2);

      var steps = 0;
      while (!status.done && steps < 10) {
        status = await repo.indexBookPagesStep(imported.id, batchSize: 1);
        steps++;
      }
      expect(status.done, isTrue);
      expect(status.indexedPages, 2);
      expect(status.totalPages, 2);

      final verified = await repo.getBookIndexStatus(imported.id);
      expect(verified.done, isTrue);
      expect(verified.indexedPages, 2);

      final page0 = repo.getPage(imported.id, pageIndex: 0);
      final page1 = repo.getPage(imported.id, pageIndex: 1);
      expect(page0.textContent, contains('Hello Vector'));
      expect(page1.textContent, contains('Page Two'));
      expect(repo.search('Hello Vector').map((d) => d.id), contains(imported.id));
      expect(repo.search('Page Two').map((d) => d.id), contains(imported.id));
    });

    test('harvestEmbeddedTasksAsync harvests tasks read-only without mutating lastOpened', () async {
      final harness = await createHarness();
      addTearDown(harness.dispose);
      final repo = harness.repository;

      final created = repo.createDocument(title: 'Task Note', kind: DocumentKind.paged);
      final docId = created.document.id;
      final page = repo.getPage(docId, pageIndex: 0);
      final layer = page.layers.first;
      repo.saveDocument(
        docId,
        SaveBatch()
          ..upsertElement(
            layer.id,
            0,
            const TextElement(
              id: 'task-note-el',
              x: 40,
              y: 40,
              w: 360,
              h: 120,
              markdown: '- [ ] Read chapter 1\n- [x] Setup workspace',
            ),
          ),
      );
      repo.createMemo(basicMarkdown: '- [ ] Buy coffee beans');

      final before = repo.listDocuments().singleWhere((d) => d.id == docId);
      final tasks = await repo.harvestEmbeddedTasksAsync(includeCompleted: true);
      final titles = tasks.map((row) => row['title']).toList();
      expect(titles, containsAll(['Read chapter 1', 'Setup workspace', 'Buy coffee beans']));

      final openOnly = await repo.harvestEmbeddedTasksAsync(includeCompleted: false);
      final openTitles = openOnly.map((row) => row['title']).toList();
      expect(openTitles, containsAll(['Read chapter 1', 'Buy coffee beans']));
      expect(openTitles, isNot(contains('Setup workspace')));

      // Read-only guarantee: harvesting must NOT bump lastOpened on closed docs.
      final after = repo.listDocuments().singleWhere((d) => d.id == docId);
      expect(after.lastOpened, before.lastOpened);
    });

    test('bakeEpubToPdf converts an EPUB into a fixed-layout PDF book with RGBA rendering', () async {
      final harness = await createHarness();
      addTearDown(harness.dispose);
      final repo = harness.repository;

      final epubFile = File('${harness.dir.path}/sample.epub');
      writeMinimalEpub(epubFile);
      final imported = await repo.importBook(epubFile.path);
      final openedEpub = repo.openDocument(imported.id);
      expect(openedEpub.document.book?.format, 'epub');

      final baked = await repo.bakeEpubToPdf(
        imported.id,
        width: 595.28,
        height: 841.89,
        fontSize: 14.0,
        title: 'Baked Study Copy',
      );
      expect(baked.id, isNot(imported.id));
      expect(baked.pages, greaterThanOrEqualTo(1));

      final openedPdf = repo.openDocument(baked.id);
      expect(openedPdf.document.kind, DocumentKind.book);
      expect(openedPdf.document.title, 'Baked Study Copy');
      expect(openedPdf.document.book?.format, 'pdf');
      expect(openedPdf.document.book?.vector, 'rgba');

      final rgba = await repo.renderBookPageRgba(baked.id, 0, scale: 1.0);
      expect(rgba, isNotNull);
      expect(rgba!.width, greaterThan(0));
      expect(rgba.height, greaterThan(0));
      expect(rgba.pixels.length, rgba.stride * rgba.height);
    });

    test('sweepOrphanWorkDirs removes stale meowo-export-* dirs while sparing recent and protected entries', () async {
      final tempRoot = await Directory.systemTemp.createTemp('meowo-orphan-root-');
      addTearDown(() async {
        if (tempRoot.existsSync()) await tempRoot.delete(recursive: true);
      });

      final staleExport = Directory('${tempRoot.path}/meowo-export-stale')..createSync();
      File('${staleExport.path}/tmp.bin').writeAsBytesSync([1, 2, 3]);
      final stalePdf = Directory('${tempRoot.path}/meowo-pdf-export-stale')..createSync();
      final protectedExport = Directory('${tempRoot.path}/meowo-export-protected')..createSync();
      final recentExport = Directory('${tempRoot.path}/meowo-export-recent')..createSync();
      final unrelated = Directory('${tempRoot.path}/other-dir-keep')..createSync();

      final now = DateTime.now();
      final futureNow = now.add(const Duration(hours: 30));
      // Mark recentExport modified closer to futureNow (only 2h old relative to futureNow).
      // Since Dart Directory doesn't expose setLastModified, use `now` as current mtime
      // and pass a custom `now` + `maxAge` for deterministic age verification:
      // 1) With futureNow (30h ahead) and maxAge=24h, stale dirs are >24h old;
      //    protectedExport is shielded by registry; unrelated doesn't match prefix.
      final registry = OpenTempRegistry()..protect(protectedExport.path);
      final report = await sweepOrphanWorkDirs(
        tempRoot: tempRoot,
        now: futureNow,
        maxAge: const Duration(hours: 24),
        protectedPaths: [recentExport.path],
        registry: registry,
      );
      expect(report.deletedLeaves, 2);
      expect(report.protectedLeaves, 2);
      expect(staleExport.existsSync(), isFalse);
      expect(stalePdf.existsSync(), isFalse);
      expect(protectedExport.existsSync(), isTrue);
      expect(recentExport.existsSync(), isTrue);
      expect(unrelated.existsSync(), isTrue);

      // 2) A directory younger than maxAge (0h old vs 24h threshold) is skipped.
      final freshExport = Directory('${tempRoot.path}/meowo-export-fresh')..createSync();
      final freshReport = await sweepOrphanWorkDirs(
        tempRoot: tempRoot,
        now: DateTime.now(),
        maxAge: const Duration(hours: 24),
        registry: OpenTempRegistry(),
      );
      expect(freshReport.deletedLeaves, 0);
      expect(freshExport.existsSync(), isTrue);
    });
  });

  test('infinite canvas multi-sheet create, draw, reorder, delete saves through native core', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final repo = harness.repository;

    final created = repo.createDocument(
      title: 'OneNote Multi-Sheet Canvas',
      kind: DocumentKind.infinite,
      background: PageBackground.dotted,
    );
    final docId = created.document.id;
    final controller = EditorController(
      repository: repo,
      opened: created,
      readOnly: false,
    );
    await controller.initialize();

    // Draw a 4th-quadrant stroke on Sheet 1, then add Sheet 2 and draw on it.
    controller.addStroke(
      const [Offset(120, 140), Offset(1400, 920)],
      const [0.5, 0.7],
      false,
    );
    expect(controller.addPageAfterCurrent(background: PageBackground.grid), isTrue);
    expect(controller.pages.length, 2);
    expect(controller.pageIndex, 1);

    controller.addStroke(
      const [Offset(40, 60), Offset(640, 480)],
      const [0.6, 0.6],
      false,
    );
    expect(await controller.flush(), isTrue);
    expect(controller.saveStatus, SaveStatus.saved);

    // Turn pages directly with turnPage() (previously blocked on infinite).
    expect(await controller.turnPage(-1), isTrue);
    expect(controller.pageIndex, 0);
    expect(await controller.turnPage(1), isTrue);
    expect(controller.pageIndex, 1);

    // Rename current sheet and non-current sheet, verify undo/redo & reopen.
    expect(controller.renameCurrentPage('Architecture  \n  Sketch'), isTrue);
    expect(controller.page!.title, 'Architecture Sketch');
    expect(controller.pages[1].title, 'Architecture Sketch');
    expect(controller.renamePage(0, 'Overview'), isTrue);
    expect(controller.pages[0].title, 'Overview');
    expect(controller.canUndo, isTrue);
    controller.undo();
    expect(controller.pages[0].title, '');
    controller.redo();
    expect(controller.pages[0].title, 'Overview');

    // Duplicate Sheet 2 -> 3 sheets (preserving title), reorder, delete Sheet 2 -> 2 sheets.
    expect(controller.duplicateCurrentPage(), isTrue);
    expect(controller.pages.length, 3);
    expect(controller.page!.title, 'Architecture Sketch');
    expect(controller.reorderPage(2, 0), isTrue);
    expect(await controller.flush(), isTrue);
    expect(controller.saveStatus, SaveStatus.saved);

    expect(await controller.goToPage(0), isTrue);
    expect(controller.deleteCurrentPage(), isTrue);
    expect(controller.pages.length, 2);
    expect(await controller.flush(), isTrue);
    expect(controller.saveStatus, SaveStatus.saved);
    controller.dispose();

    // Reopen from SQLite and confirm both sheets, titles & strokes survived.
    final reopened = repo.openDocument(docId);
    expect(reopened.document.kind, DocumentKind.infinite);
    expect(reopened.pages.length, 2);
    expect(reopened.pages[0].title, 'Overview');
    expect(reopened.pages[1].title, 'Architecture Sketch');
    final sheet1 = repo.getPage(docId, pageId: reopened.pages[0].id);
    final sheet2 = repo.getPage(docId, pageId: reopened.pages[1].id);
    expect(sheet1.title, 'Overview');
    expect(sheet2.title, 'Architecture Sketch');
    expect(sheet1.layers.first.elements, hasLength(1));
    expect(sheet2.layers.first.elements, hasLength(1));
  });

  test('forceReadOnly worker opens workspace read-only and rejects writes', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final worker = NativeDbWorker(
      libraryRoot: harness.dir.path,
      readOnly: true,
    );
    addTearDown(worker.disposeAndWait);
    final info = await worker.invoke('workspace_info', {});
    expect(info['readOnly'], isTrue);
    await expectLater(
      worker.invoke('create_document', {
        'title': 'Locked',
        'kind': 'paged',
      }),
      throwsA(isA<MeowoException>()),
    );
  });
}
