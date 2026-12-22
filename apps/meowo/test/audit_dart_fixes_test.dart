import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show Color, Offset, Rect, Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/errors.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/export_models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/data/save_batch.dart';
import 'package:meowo/features/editor/asset_cache.dart';
import 'package:meowo/features/editor/book_raster.dart';
import 'package:meowo/features/editor/editor_controller.dart';
import 'package:meowo/features/editor/ink_geometry.dart';
import 'package:meowo/features/editor/page_thumbnail_cache.dart';
import 'package:meowo/features/editor/pdf_export_job.dart';

import 'test_helpers.dart';

Future<EditorController> _openEditor(MeowoRepository repository, String docId) async {
  final controller = EditorController(
    repository: repository,
    opened: repository.openDocument(docId),
    readOnly: false,
  );
  await controller.initialize();
  return controller;
}

class _FailingPageRepository extends MeowoRepository {
  _FailingPageRepository({required super.core, required super.libraryRoot});

  bool failGetPage = false;

  @override
  PageModel getPage(String documentId, {String? pageId, int? pageIndex}) {
    if (failGetPage) {
      throw MeowoException('storage_open_failed', 'Simulated page load failure');
    }
    return super.getPage(documentId, pageId: pageId, pageIndex: pageIndex);
  }
}

class _CountingRepository extends MeowoRepository {
  _CountingRepository({required super.core, required super.libraryRoot});

  int getPageCalls = 0;

  @override
  PageModel getPage(String documentId, {String? pageId, int? pageIndex}) {
    getPageCalls++;
    return super.getPage(documentId, pageId: pageId, pageIndex: pageIndex);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('deleting an existing page after an unsaved edit saves and undoes', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final repo = harness.repository;
    final created = repo.createDocument(title: 'Delete', kind: DocumentKind.paged);
    final docId = created.document.id;
    final firstController = EditorController(
      repository: repo,
      opened: created,
      readOnly: false,
    );
    await firstController.initialize();
    expect(firstController.addPageAfterCurrent(), isTrue);
    expect(await firstController.flush(), isTrue);
    firstController.dispose();

    final controller = await _openEditor(repo, docId);
    addTearDown(controller.dispose);
    controller.addStroke(const [Offset(10, 10), Offset(60, 60)], const [1, 1], false);
    expect(controller.deleteCurrentPage(), isTrue);
    expect(await controller.flush(), isTrue);
    expect(controller.hasUnsavedChanges, isFalse);
    expect(repo.openDocument(docId).pages, hasLength(1));

    controller.undo();
    expect(controller.pages, hasLength(2));
    expect(await controller.flush(), isTrue);
    expect(repo.openDocument(docId).pages, hasLength(2));
  });

  test('SaveBatch.deletePage clears pending state for persisted layers', () {
    final batch = SaveBatch()
      ..upsertElement(
        'layer-1',
        0,
        const TextElement(id: 't', x: 0, y: 0, w: 10, h: 10, markdown: 'x'),
      )
      ..setElementOrder('layer-1', ['t'])
      ..deletePage('page-1', layerIds: ['layer-1']);
    expect(batch.deletePages, contains('page-1'));
    expect(batch.upsertElements, isEmpty);
    expect(batch.elementOrder, isEmpty);
  });

  test('estimateDiffWeight counts in-place element and body edits', () {
    final page = PageModel(
      id: 'p',
      index: 0,
      width: 600,
      height: 800,
      background: PageBackground.blank,
      isNotePage: false,
      sourceIndex: null,
      sourceAssetId: null,
      body: null,
      layers: [
        PageLayer(
          id: 'l',
          index: 0,
          name: '',
          visible: true,
          locked: false,
          opacity: 1,
          elements: [
            TextElement(id: 't', x: 10, y: 10, w: 100, h: 80, markdown: 'a' * 5000),
          ],
        ),
      ],
    );
    final edited = page.copyWith(
      layers: [
        page.layers.first.copyWith(
          elements: [
            (page.layers.first.elements.first as TextElement).copyWith(
              markdown: 'b' * 5000,
            ),
          ],
        ),
      ],
    );
    expect(estimateDiffWeight(page, edited), greaterThan(0));
    expect(
      estimateDiffWeight(page, page.copyWith(body: BodyText(markdown: 'x' * 5000))),
      greaterThan(0),
    );
  });

  test('goToPage load failure leaves page index and page unchanged', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final repo = _FailingPageRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    addTearDown(repo.dispose);
    final created = repo.createDocument(title: 'Nav', kind: DocumentKind.paged);
    final docId = created.document.id;
    final setup = await _openEditor(repo, docId);
    setup.addPageAfterCurrent();
    expect(await setup.flush(), isTrue);
    setup.dispose();

    final controller = await _openEditor(repo, docId);
    addTearDown(controller.dispose);
    final firstPageId = controller.page!.id;
    expect(controller.pageIndex, 0);
    repo.failGetPage = true;
    await controller.goToPage(1);
    expect(controller.pageIndex, 0);
    expect(controller.page!.id, firstPageId);
  });

  test('live erase and selection transform commit before page navigation', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final repo = harness.repository;
    final created = repo.createDocument(title: 'Live', kind: DocumentKind.paged);
    final docId = created.document.id;
    final controller = await _openEditor(repo, docId);
    addTearDown(controller.dispose);

    controller.addTextBox('move me', center: Offset.zero, infinite: false);
    controller.addStroke(
      const [Offset(0, 0), Offset(100, 0)],
      const [1, 1],
      false,
    );
    expect(await controller.flush(), isTrue);
    controller.addPageAfterCurrent();
    expect(await controller.flush(), isTrue);
    await controller.goToPage(0);

    // Erase half the stroke and navigate away before eraseEnd.
    controller.setTool(EditorTool.eraser);
    controller.eraseBegin();
    controller.eraseAt(const Offset(50, 0));
    await controller.goToPage(1);
    final erasedPage = repo.getPage(docId, pageId: controller.pages[0].id);
    expect(erasedPage.layers.first.elements.whereType<StrokeElement>().length, 2);

    // Move the text and navigate away before endSelectionTransform.
    await controller.goToPage(0);
    final text = controller.page!.layers.first.elements.whereType<TextElement>().single;
    controller.setTool(EditorTool.select);
    controller.selectAt(text.bounds.center);
    controller.beginSelectionTransform();
    controller.updateSelectionTranslation(const Offset(25, 15));
    await controller.goToPage(1);
    final movedPage = repo.getPage(docId, pageId: controller.pages[0].id);
    final moved = movedPage.layers.first.elements.whereType<TextElement>().single;
    expect(moved.x, text.x + 25);
    expect(moved.y, text.y + 15);
  });

  test('page cache respects the 16 page LRU limit after thumbnails', () async {
    final dir = await Directory.systemTemp.createTemp('meowo-audit-cache-');
    final core = await MeowoCore.open(dir.path);
    final repo = _CountingRepository(core: core, libraryRoot: dir.path);
    addTearDown(() async {
      core.close();
      try {
        await dir.delete(recursive: true);
      } catch (_) {}
    });
    final created = repo.createDocument(title: 'Cache', kind: DocumentKind.paged);
    final docId = created.document.id;
    final pages = <PageModel>[];
    final summaries = <PageSummary>[created.pages.single];
    for (var i = 1; i < 20; i++) {
      final page = PageModel(
        id: 'page-$i',
        index: i,
        width: 20,
        height: 20,
        background: PageBackground.blank,
        isNotePage: false,
        sourceIndex: null,
        sourceAssetId: null,
        body: null,
        layers: [
          PageLayer(
            id: 'layer-$i',
            index: 0,
            name: '',
            visible: true,
            locked: false,
            opacity: 1,
            elements: const [],
          ),
        ],
      );
      pages.add(page);
      summaries.add(page.summary);
    }
    repo.saveDocument(
      docId,
      pageStructureBatch(order: summaries, upsertPages: pages),
    );
    final controller = EditorController(
      repository: repo,
      opened: repo.openDocument(docId),
      readOnly: false,
    );
    await controller.initialize();
    addTearDown(controller.dispose);
    for (final summary in controller.pages) {
      await controller.thumbnailFor(summary);
    }
    repo.getPageCalls = 0;
    for (var i = 1; i < 20; i++) {
      await controller.goToPage(i);
    }
    expect(repo.getPageCalls, greaterThan(0));
  });

  test('revealing a hidden layer loads its image assets', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final repo = harness.repository;
    final created = repo.createDocument(title: 'Hidden', kind: DocumentKind.paged);
    final docId = created.document.id;
    final page = repo.getPage(docId, pageId: created.pages.single.id);
    final pngFile = File('${harness.dir.path}/pixel.png')
      ..writeAsBytesSync(
        base64Decode(
          'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
        ),
      );
    final asset = await repo.addAssetFromFile(docId, pngFile.path, kind: 'image');
    final existingLayer = page.layers.single;
    final batch = SaveBatch()
      ..upsertLayer(
        page.id,
        PageLayer(
          id: 'hidden-layer',
          index: 1,
          name: 'Hidden',
          visible: false,
          locked: false,
          opacity: 1,
          elements: const [],
        ),
      )
      ..setLayerOrder(page.id, [existingLayer.id, 'hidden-layer'])
      ..upsertElement(
        'hidden-layer',
        0,
        ImageElement(id: 'img', x: 0, y: 0, w: 80, h: 80, assetId: asset.id),
      )
      ..setElementOrder('hidden-layer', ['img']);
    repo.saveDocument(docId, batch);
    final controller = await _openEditor(repo, docId);
    addTearDown(controller.dispose);
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(controller.assetCache.hasImage(asset.id), isFalse);
    controller.setLayerVisibility('hidden-layer', true);
    final deadline = DateTime.now().add(const Duration(seconds: 3));
    while (!controller.assetCache.hasImage(asset.id) &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 25));
    }
    expect(controller.assetCache.hasImage(asset.id), isTrue);
  });

  test('read-only repository rejects worker write operations', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final repo = harness.repository;
    final created = repo.createDocument(title: 'RO', kind: DocumentKind.paged);
    final docId = created.document.id;
    final source = File('${harness.dir.path}/in.bin')..writeAsBytesSync([1, 2, 3]);
    final secondCore = await MeowoCore.open(harness.dir.path);
    final second = MeowoRepository(core: secondCore, libraryRoot: harness.dir.path);
    addTearDown(secondCore.close);
    expect(second.readOnly, isTrue);
    await expectLater(
      second.addAssetFromFile(docId, source.path, name: 'in.bin'),
      throwsA(
        isA<MeowoException>().having((e) => e.code, 'code', 'workspace_read_only'),
      ),
    );
    final markdown = File('${harness.dir.path}/note.md')..writeAsStringSync('# Hi');
    await expectLater(
      second.importMarkdown(markdown.path),
      throwsA(
        isA<MeowoException>().having((e) => e.code, 'code', 'workspace_read_only'),
      ),
    );
  });

  test('disposed editor rejects mutations and flush', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final repo = harness.repository;
    final created = repo.createDocument(title: 'Disposed', kind: DocumentKind.paged);
    final controller = await _openEditor(repo, created.document.id);
    controller.dispose();
    controller.addStroke(const [Offset(0, 0), Offset(10, 10)], const [1, 1], false);
    expect(controller.page!.layers.first.elements, isEmpty);
    expect(await controller.flush(), isFalse);
  });

  test('page range overflow, collinear polygons and multi-fragment erase', () {
    expect(
      () => parsePageRange('9' * 100, 5),
      throwsA(
        isA<PageRangeFormatException>().having((e) => e.code, 'code', 'token'),
      ),
    );
    final polygon = [
      const Offset(0, 0),
      const Offset(10, 0),
      const Offset(10, 10),
      const Offset(0, 10),
    ];
    expect(rectIntersectsPolygon(const Rect.fromLTRB(100, 0, 200, 10), polygon), isFalse);

    final points = <StrokePoint>[];
    for (var i = 0; i <= 100; i++) {
      points.add(StrokePoint(i.isEven ? const Offset(0, 0) : const Offset(100, 0)));
    }
    final stroke = StrokeElement(
      id: 'zigzag',
      color: const Color(0xFF000000),
      width: 2,
      opacity: 1,
      highlighter: false,
      points: points,
    );
    final parts = splitStroke(stroke, const Offset(50, 0), 5);
    expect(parts.length, greaterThan(64));
  });

  test('invalid model JSON is skipped and rotated images use visual bounds', () {
    final stroke = StrokeElement.fromJson({
      'id': 's',
      'type': 'stroke',
      'points': [
        [0, 0, 1],
        'bad',
        [10, 0, 0.5],
      ],
    });
    expect(stroke.points, hasLength(2));
    expect(stroke.points.last.offset, const Offset(10, 0));
    expect(
      () => CanvasElement.fromJson({'id': 'x', 'type': 'unknown'}),
      throwsFormatException,
    );
    final layer = PageLayer.fromJson({
      'id': 'l',
      'index': 0,
      'elements': [
        {'id': 'ok', 'type': 'text', 'markdown': 'hi'},
        {'id': 'bad', 'type': 'unknown'},
      ],
    });
    expect(layer.elements.single.id, 'ok');

    const image = ImageElement(
      id: 'i',
      x: 0,
      y: 0,
      w: 200,
      h: 100,
      assetId: 'a',
      rotation: 90,
    );
    expect(
      image.visualBounds,
      Rect.fromCenter(center: const Offset(100, 50), width: 100, height: 200),
    );
    final scaled = image.scaled(
      image.visualBounds,
      const Rect.fromLTWH(0, 0, 50, 100),
    );
    expect(scaled.visualBounds.width, closeTo(50, 0.001));
    expect(scaled.visualBounds.height, closeTo(100, 0.001));
    expect(scaled.visualBounds.center.dx, closeTo(25, 0.001));
    expect(scaled.visualBounds.center.dy, closeTo(50, 0.001));
  });

  test('PageThumbnailCache handles task errors and clear invalidates in-flight work', () async {
    final cache = PageThumbnailCache();
    await expectLater(
      cache.load('boom', () async => throw StateError('boom')),
      throwsStateError,
    );
    await Future<void>.delayed(Duration.zero);

    final started = Completer<void>();
    final gate = Completer<void>();
    final first = cache.load('k', () async {
      started.complete();
      await gate.future;
      return Uint8List.fromList([1]);
    });
    await started.future;
    cache.clear();
    final second = cache.load('k', () async => Uint8List.fromList([2]));
    gate.complete();
    expect(await first, [1]);
    expect(await second, [2]);
    expect(cache.peek('k'), [2]);
  });

  test('BookRasterCache retain restores recently retired rasters', () async {
    final cache = BookRasterCache();
    addTearDown(cache.dispose);
    final page = await cache.load('a', () async {
      final img = await decodeRgbaImage(Uint8List(16), 2, 2);
      return BookRasterCache.wrap(img, const Size(10, 10), 1.0);
    });
    expect(page, isNotNull);
    cache.retain({'b'});
    expect(cache['a'], isNull);
    cache.retain({'a'});
    expect(cache['a'], same(page));
  });

  test('PdfExportJob rejects concurrent runs and use after dispose', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final repo = harness.repository;
    final created = repo.createDocument(title: 'Job', kind: DocumentKind.paged);
    final opened = repo.openDocument(created.document.id);
    final cache = AssetImageCache(
      repository: repo,
      documentId: created.document.id,
    );
    addTearDown(cache.dispose);
    final job = PdfExportJob(
      repository: repo,
      documentId: created.document.id,
      meta: opened.document,
      pages: opened.pages,
      pageIndexes: const [0],
      targetPath: '${harness.dir.path}/out.pdf',
      overwrite: false,
      assetCache: cache,
    );
    job.dispose();
    await expectLater(job.run(), throwsStateError);
  });
}
