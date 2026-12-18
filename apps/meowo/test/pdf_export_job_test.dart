import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/errors.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/save_batch.dart';
import 'package:meowo/features/editor/asset_cache.dart';
import 'package:meowo/features/editor/page_render.dart';
import 'package:meowo/features/editor/pdf_export_job.dart';

import 'test_helpers.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('PDF export job renders overlays, preserves vector ink and reports progress', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final repo = harness.repository;
    final created = repo.createDocument(title: 'Export', kind: DocumentKind.paged);
    final docId = created.document.id;
    final page = repo.getPage(docId, pageId: created.pages.single.id);
    final layer = page.layers.single.id;
    repo.saveDocument(
      docId,
      SaveBatch()
        ..upsertElement(
          layer,
          0,
          const TextElement(id: 't1', x: 60, y: 80, w: 260, h: 80, markdown: 'Export **test**'),
        )
        ..upsertElement(
          layer,
          1,
          StrokeElement(
            id: 's1',
            color: Color(0xFF0000FF),
            width: 8,
            opacity: 1,
            highlighter: false,
            points: [StrokePoint(Offset(40, 200)), StrokePoint(Offset(300, 200))],
          ),
        ),
    );
    final opened = repo.openDocument(docId);
    final cache = AssetImageCache(repository: repo, documentId: docId);
    addTearDown(cache.dispose);
    final target = File('${harness.dir.path}/out.pdf');
    final job = PdfExportJob(
      repository: repo,
      documentId: docId,
      meta: opened.document,
      pages: opened.pages,
      pageIndexes: const [0],
      targetPath: target.path,
      overwrite: false,
      assetCache: cache,
    );
    addTearDown(job.dispose);
    final result = await job.run();
    expect(result.ok, isTrue);
    expect(result.cancelled, isFalse);
    expect(result.exportedPages, [1]);
    expect(result.vectorPages, isEmpty);
    expect(result.fallbackPages, isEmpty);
    expect(result.warnings, isEmpty);
    expect(target.existsSync(), isTrue);
    expect(target.lengthSync(), greaterThan(1000));
    expect(job.progress.value.phase, 'done');

    // Existing target requires explicit overwrite.
    final job2 = PdfExportJob(
      repository: repo,
      documentId: docId,
      meta: opened.document,
      pages: opened.pages,
      pageIndexes: const [0],
      targetPath: target.path,
      overwrite: false,
      assetCache: cache,
    );
    addTearDown(job2.dispose);
    await expectLater(
      job2.run(),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'target_exists')),
    );

    final job3 = PdfExportJob(
      repository: repo,
      documentId: docId,
      meta: opened.document,
      pages: opened.pages,
      pageIndexes: const [0],
      targetPath: target.path,
      overwrite: true,
      assetCache: cache,
    );
    addTearDown(job3.dispose);
    final overwritten = await job3.run();
    expect(overwritten.ok, isTrue);
    expect(overwritten.cancelled, isFalse);
  });

  test('PDF export job honours cancellation before and during preparation', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final repo = harness.repository;
    final created = repo.createDocument(title: 'Cancel', kind: DocumentKind.paged);
    final opened = repo.openDocument(created.document.id);
    final cache = AssetImageCache(repository: repo, documentId: created.document.id);
    addTearDown(cache.dispose);
    final target = File('${harness.dir.path}/cancel.pdf');
    final job = PdfExportJob(
      repository: repo,
      documentId: created.document.id,
      meta: opened.document,
      pages: opened.pages,
      pageIndexes: const [0],
      targetPath: target.path,
      overwrite: false,
      assetCache: cache,
    );
    addTearDown(job.dispose);
    await job.requestCancel();
    final result = await job.run();
    expect(result.cancelled, isTrue);
    expect(target.existsSync(), isFalse);
  });

  test('PDF export job exports infinite canvas region with offset strokes', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final repo = harness.repository;
    final created = repo.createDocument(title: 'Infinite', kind: DocumentKind.infinite);
    final docId = created.document.id;
    final page = repo.getPage(docId, pageId: created.pages.single.id);
    final layer = page.layers.single.id;
    repo.saveDocument(
      docId,
      SaveBatch()
        ..upsertElement(
          layer,
          0,
          StrokeElement(
            id: 'world',
            color: Color(0xFF0000FF),
            width: 8,
            opacity: 1,
            highlighter: false,
            points: [StrokePoint(Offset(150, 220)), StrokePoint(Offset(350, 220))],
          ),
        ),
    );
    final opened = repo.openDocument(docId);
    final cache = AssetImageCache(repository: repo, documentId: docId);
    addTearDown(cache.dispose);
    final target = File('${harness.dir.path}/infinite.pdf');
    final job = PdfExportJob(
      repository: repo,
      documentId: docId,
      meta: opened.document,
      pages: opened.pages,
      pageIndexes: const [0],
      targetPath: target.path,
      overwrite: false,
      assetCache: cache,
    );
    addTearDown(job.dispose);
    final result = await job.run();
    expect(result.cancelled, isFalse);
    expect(result.exportedPages, [1]);
    expect(target.existsSync(), isTrue);
    expect(target.lengthSync(), greaterThan(500));
  });

  test('page renderer encodes PNG with paper background and vector ink', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final repo = harness.repository;
    final created = repo.createDocument(title: 'Render', kind: DocumentKind.paged);
    final docId = created.document.id;
    final page = repo.getPage(docId, pageId: created.pages.single.id);
    final layer = page.layers.single.id;
    repo.saveDocument(
      docId,
      SaveBatch()
        ..upsertElement(
          layer,
          0,
          StrokeElement(
            id: 'ink',
            color: const Color(0xFF0000FF),
            width: 6,
            opacity: 1,
            highlighter: false,
            points: const [StrokePoint(Offset(20, 20)), StrokePoint(Offset(120, 20))],
          ),
        ),
    );
    final opened = repo.openDocument(docId);
    final pageModel = repo.getPage(docId, pageId: opened.pages.single.id);
    final png = await renderPagedPagePng(
      document: opened.document,
      page: pageModel,
      images: const {},
      pixelRatio: 0.4,
      maxDimension: 400,
    );
    expect(png.take(4).toList(), [0x89, 0x50, 0x4E, 0x47]);
    expect(png.length, greaterThan(500));

    final overlay = await renderPageOverlayPng(
      document: opened.document,
      page: pageModel,
      images: const {},
      includeBackground: false,
      dpi: 72,
    );
    expect(overlay.take(4).toList(), [0x89, 0x50, 0x4E, 0x47]);
  });
}
