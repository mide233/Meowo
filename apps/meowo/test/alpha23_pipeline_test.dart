import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/errors.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/packed_codec.dart';
import 'package:meowo/data/save_batch.dart';
import 'package:meowo/features/editor/asset_cache.dart';
import 'package:meowo/features/editor/book_raster.dart';
import 'package:meowo/features/editor/editor_controller.dart';

import 'test_helpers.dart';

void _writeTestPdf(File file, {int pages = 2}) {
  final objects = <String>[
    '1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n',
    '2 0 obj\n<< /Type /Pages /Kids [${[for (var i = 0; i < pages; i++) '${4 + i * 2} 0 R'].join(' ')}] /Count $pages >>\nendobj\n',
    '3 0 obj\n<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>\nendobj\n',
  ];
  for (var i = 0; i < pages; i++) {
    final pageObj = 4 + i * 2;
    final contentObj = 5 + i * 2;
    final stream = 'BT /F1 18 Tf 48 320 Td (Alpha23 Page ${i + 1}) Tj ET\n';
    objects.add(
      '$pageObj 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] '
      '/Resources << /Font << /F1 3 0 R >> >> /Contents $contentObj 0 R >>\nendobj\n',
    );
    objects.add(
      '$contentObj 0 obj\n<< /Length ${stream.length} >>\nstream\n$stream'
      'endstream\nendobj\n',
    );
  }
  final buf = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[0];
  for (final obj in objects) {
    offsets.add(buf.length);
    buf.write(obj);
  }
  final xrefOffset = buf.length;
  buf.writeln('xref');
  buf.writeln('0 ${objects.length + 1}');
  buf.writeln('0000000000 65535 f ');
  for (var i = 1; i < offsets.length; i++) {
    buf.writeln('${offsets[i].toString().padLeft(10, '0')} 00000 n ');
  }
  buf.writeln(
    'trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\nstartxref\n$xrefOffset\n%%EOF',
  );
  file.writeAsStringSync(buf.toString());
}

void main() {
  test('MPK1 binary codec encodes and decodes dense strokes with float32 fidelity', () async {
    final harness = await createHarness();
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final repo = harness.repository;
    final opened = repo.createDocument(title: 'Packed Ink', kind: DocumentKind.paged);
    final docId = opened.document.id;
    final page = repo.getPage(docId, pageIndex: 0);
    final layerId = page.layers.first.id;

    final strokes = [
      for (var i = 0; i < 40; i++)
        StrokeElement(
          id: 'st-$i',
          color: const ui.Color(0xFF1E3A8A),
          width: 2.5,
          opacity: 0.85,
          highlighter: false,
          brush: BrushKind.fountain,
          points: [
            for (var j = 0; j < 10; j++)
              StrokePoint(
                ui.Offset(12.5 + i * 2 + j * 1.5, 24.25 + j * 3.0),
                0.4 + j * 0.05,
              ),
          ],
        ),
    ];

    final batch = SaveBatch();
    for (var i = 0; i < strokes.length; i++) {
      batch.upsertElement(layerId, i, strokes[i]);
    }
    final wire = encodeSaveBatchMpk1(docId, batch);
    expect(wire.length, greaterThan(12));

    // Save & reload through WorkspaceRepository (which now uses MPK1 end-to-end).
    final updatedAt = repo.saveDocument(docId, batch);
    expect(updatedAt, greaterThan(0));

    final reloaded = repo.getPage(docId, pageId: page.id);
    expect(reloaded.layers.first.elements, hasLength(40));
    final first = reloaded.layers.first.elements.first as StrokeElement;
    expect(first.id, 'st-0');
    expect(first.brush, BrushKind.fountain);
    expect(first.points, hasLength(10));
    expect(first.points.first.offset.dx, closeTo(12.5, 1e-3));
    expect(first.points.first.offset.dy, closeTo(24.25, 1e-3));
    expect(first.points.first.pressure, closeTo(0.4, 1e-3));

    // Rejects malformed MPK1 payloads cleanly.
    expect(() => decodePageMpk1(Uint8List(4)), throwsFormatException);
    expect(
      () => decodePageMpk1(Uint8List.fromList([0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0])),
      throwsFormatException,
    );
  });

  test('Lazy PDF import, NativeRenderWorker RGBA full-page/zoom-tile, and thumbnails work end-to-end', () async {
    final harness = await createHarness();
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final repo = harness.repository;
    final pdfFile = File('${harness.dir.path}/sample-lazy.pdf');
    _writeTestPdf(pdfFile, pages: 2);

    final imported = await repo.importBook(pdfFile.path);
    expect(imported.pages, 2);

    final opened = repo.openDocument(imported.id);
    expect(opened.pages, hasLength(2));
    // Lazy PDF import stores zero book_page PNG snapshots!
    expect(opened.pages[0].sourceAssetId, isNull);
    expect(opened.pages[1].sourceAssetId, isNull);

    // Direct RGBA rendering via persistent NativeRenderWorker.
    final full = await repo.renderBookPageRgba(imported.id, 0, scale: 2.0);
    expect(full, isNotNull);
    expect(full!.width, 600);
    expect(full.height, 800);
    expect(full.pixels.length, 600 * 800 * 4);

    // Clipped high-DPI zoom tile.
    final tile = await repo.renderBookPageRgba(
      imported.id,
      0,
      scale: 4.0,
      clipX: 60,
      clipY: 80,
      clipW: 256,
      clipH: 256,
    );
    expect(tile, isNotNull);
    expect(tile!.width, 256);
    expect(tile.height, 256);

    // Decode RGBA into GPU ui.Image and verify BookRasterCache LRU & disposal.
    final img = await decodeRgbaImage(tile.pixels, tile.width, tile.height);
    final cache = BookRasterCache(maxEntries: 2, retireGrace: Duration.zero);
    final pageObj = await cache.load(
      'p0',
      () async => BookRasterCache.wrap(img, const ui.Size(300, 400), 4.0),
    );
    expect(pageObj, isNotNull);
    expect(cache['p0'], isNotNull);
    cache.dispose();
    expect(pageObj!.isDisposed, isTrue);

    // EditorController thumbnailFor works cleanly on lazy PDF with null sourceAssetId!
    final controller = EditorController(
      repository: repo,
      opened: opened,
      readOnly: false,
    );
    addTearDown(controller.dispose);
    await controller.initialize();
    final thumbBytes = await controller.thumbnailFor(opened.pages[0]);
    expect(thumbBytes, isNotNull);
    expect(thumbBytes!.length, greaterThan(100));
  });

  test('WorkspaceController imports exported .meowo package with fresh ID and search index', () async {
    final harness = await createHarness();
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final repo = harness.repository;
    final created = repo.createDocument(title: 'Quantum Notes', kind: DocumentKind.paged);
    final origId = created.document.id;
    final page = repo.getPage(origId, pageIndex: 0);
    final batch = SaveBatch()
      ..upsertElement(
        page.layers.first.id,
        0,
        const TextElement(
          id: 'txt-q',
          x: 20,
          y: 20,
          w: 220,
          h: 60,
          markdown: 'Schrodinger Wave Equation',
        ),
      );
    repo.saveDocument(origId, batch);

    final pkgPath = '${harness.dir.path}/quantum.meowo';
    await repo.exportDocument(origId, pkgPath);
    expect(File(pkgPath).existsSync(), isTrue);

    final workspace = WorkspaceController(repository: repo);
    addTearDown(workspace.dispose);
    await workspace.initialize();
    final imported = await workspace.importFile(
      kind: ImportKind.meowo,
      path: pkgPath,
    );
    expect(imported.id, isNot(origId));
    expect(imported.title, 'Quantum Notes');
    expect(imported.pages, 1);
    expect(workspace.activeTab?.documentId, imported.id);

    final hits = repo.listDocuments(query: 'Schrodinger');
    expect(hits.map((d) => d.id), containsAll([origId, imported.id]));

    // Bad file fails with invalid_document_format.
    final bogus = File('${harness.dir.path}/corrupt.meowo')
      ..writeAsStringSync('not a meowo package');
    await expectLater(
      () => repo.importDocument(bogus.path),
      throwsA(
        isA<MeowoException>().having(
          (e) => e.code,
          'code',
          'invalid_document_format',
        ),
      ),
    );
  });

  test('cleanupStaleAssetTempDirs deletes only stale non-active real directories', () async {
    final tempRoot = await Directory.systemTemp.createTemp('meowo-asset-sweep-');
    addTearDown(() async {
      try {
        await tempRoot.delete(recursive: true);
      } catch (_) {}
    });

    final staleDir = Directory('${tempRoot.path}/meowo-assets-stale-doc')
      ..createSync();
    final activeDir = Directory('${tempRoot.path}/meowo-assets-active-doc')
      ..createSync();
    final unrelatedDir = Directory('${tempRoot.path}/other-dir')..createSync();

    // Use maxAge = Duration.zero so freshly created non-active staleDir qualifies.
    final deleted = await cleanupStaleAssetTempDirs(
      rootDir: tempRoot,
      activeDocumentIds: const {'active-doc'},
      maxAge: Duration.zero,
    );
    expect(deleted, 1);
    expect(staleDir.existsSync(), isFalse);
    expect(activeDir.existsSync(), isTrue);
    expect(unrelatedDir.existsSync(), isTrue);
  });
}
