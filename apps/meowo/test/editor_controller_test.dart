import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/errors.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/data/save_batch.dart';
import 'package:meowo/features/editor/audio_notes.dart';
import 'package:meowo/features/editor/editor_controller.dart';
import 'package:meowo/features/editor/ink_geometry.dart';
import 'package:meowo/features/editor/stamp_library.dart';

import 'test_helpers.dart';

class _FailingSaveRepository extends MeowoRepository {
  _FailingSaveRepository({required super.core, required super.libraryRoot});

  bool failSave = false;

  @override
  int saveDocument(String documentId, SaveBatch batch) {
    if (failSave) {
      throw MeowoException('storage_save_failed', 'Simulated save failure');
    }
    return super.saveDocument(documentId, batch);
  }
}

Future<({TestHarness harness, EditorController controller, String docId, String pageId})>
createEditor({DocumentKind kind = DocumentKind.paged}) async {
  final harness = await createHarness();
  final created = harness.repository.createDocument(title: 'Editor', kind: kind);
  final controller = EditorController(
    repository: harness.repository,
    opened: created,
    readOnly: false,
  );
  await controller.initialize();
  return (
    harness: harness,
    controller: controller,
    docId: created.document.id,
    pageId: created.pages.first.id,
  );
}

void main() {
  test('pen strokes save, undo and redo through the repository', () async {
    final ctx = await createEditor();
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    expect(controller.page!.layers, hasLength(1));
    controller.addStroke(const [Offset(10, 20), Offset(50, 60)], const [0.5, 1], false);
    final stroke = controller.page!.layers.first.elements.single as StrokeElement;
    expect(stroke.points.first.offset, const Offset(10, 20));
    expect(stroke.points.first.pressure, 0.5);
    expect(await controller.flush(), isTrue);
    expect(ctx.harness.repository.getPage(ctx.docId, pageId: ctx.pageId).layers.first.elements, hasLength(1));

    controller.undo();
    expect(controller.page!.layers.first.elements, isEmpty);
    expect(await controller.flush(), isTrue);
    expect(ctx.harness.repository.getPage(ctx.docId, pageId: ctx.pageId).layers.first.elements, isEmpty);

    controller.redo();
    expect(controller.page!.layers.first.elements, hasLength(1));
    expect(await controller.flush(), isTrue);
    final saved = ctx.harness.repository.getPage(ctx.docId, pageId: ctx.pageId);
    expect((saved.layers.first.elements.single as StrokeElement).points, hasLength(2));
  });

  test('pixel and stroke erasers split and remove strokes with undo', () async {
    final ctx = await createEditor();
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    controller.addStroke(const [Offset(0, 0), Offset(100, 0)], const [1, 1], false);
    await controller.flush();
    controller.setTool(EditorTool.eraser);
    controller.eraseBegin();
    controller.eraseAt(const Offset(50, 0));
    controller.eraseEnd();
    expect(controller.page!.layers.first.elements, hasLength(2));
    expect(await controller.flush(), isTrue);
    expect(ctx.harness.repository.getPage(ctx.docId, pageId: ctx.pageId).layers.first.elements, hasLength(2));

    controller.undo();
    expect(controller.page!.layers.first.elements, hasLength(1));
    final original = controller.page!.layers.first.elements.single as StrokeElement;
    expect(original.points.length, 2);

    controller.setEraserMode(EraserMode.stroke);
    controller.eraseBegin();
    controller.eraseAt(const Offset(0, 0));
    controller.eraseEnd();
    expect(controller.page!.layers.first.elements, isEmpty);
    await controller.flush();
    expect(ctx.harness.repository.getPage(ctx.docId, pageId: ctx.pageId).layers.first.elements, isEmpty);
    controller.undo();
    expect(controller.page!.layers.first.elements, hasLength(1));
  });

  test('layer limits, ordering and properties persist', () async {
    final ctx = await createEditor();
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    for (var i = 0; i < 4; i++) {
      controller.addLayer();
    }
    expect(controller.page!.layers, hasLength(5));
    controller.addLayer();
    expect(controller.page!.layers, hasLength(5));
    expect(controller.notice.value, 'layer_limit');

    final newLayerId = controller.page!.layers.last.id;
    controller.renameLayer(newLayerId, 'Markup');
    controller.setLayerOpacity(newLayerId, 0.4);
    controller.setLayerLocked(newLayerId, true);
    controller.moveLayer(newLayerId, -1);
    expect(controller.page!.layers[3].id, newLayerId);
    expect(controller.page!.layers[3].name, 'Markup');
    expect(controller.page!.layers[3].opacity, 0.4);
    expect(controller.page!.layers[3].locked, isTrue);
    expect(await controller.flush(), isTrue);
    final saved = ctx.harness.repository.getPage(ctx.docId, pageId: ctx.pageId);
    expect(saved.layers[3].name, 'Markup');
    expect(saved.layers[3].locked, isTrue);
    expect(saved.layers[3].opacity, 0.4);

    for (var i = 0; i < 4; i++) {
      controller.deleteLayer(controller.page!.layers.last.id);
    }
    expect(controller.page!.layers, hasLength(1));
    controller.deleteLayer(controller.page!.layers.first.id);
    expect(controller.page!.layers, hasLength(1));
    expect(controller.notice.value, 'layer_minimum');
  });

  test('selection transform, clipboard and polygon selection', () async {
    final ctx = await createEditor();
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    controller.setTool(EditorTool.select);
    controller.addTextBox('Hello box', center: Offset.zero, infinite: false);
    expect(controller.page!.layers.first.elements, hasLength(1));
    final text = controller.page!.layers.first.elements.single as TextElement;
    expect(controller.selectedIds, {text.id});

    controller.selectAt(text.bounds.center);
    expect(controller.selectedIds, {text.id});
    expect(controller.setSelectedCardTint(CardTint.paper), 1);
    controller.beginSelectionTransform();
    controller.updateSelectionTranslation(const Offset(20, 30));
    controller.endSelectionTransform();
    final moved = controller.page!.layers.first.elements.single as TextElement;
    expect(moved.x, text.x + 20);
    expect(moved.y, text.y + 30);
    expect(await controller.flush(), isTrue);
    var saved = ctx.harness.repository.getPage(ctx.docId, pageId: ctx.pageId);
    expect((saved.layers.first.elements.single as TextElement).x, text.x + 20);

    controller.undo();
    expect((controller.page!.layers.first.elements.single as TextElement).x, text.x);
    controller.copySelection();
    controller.pasteClipboard();
    expect(controller.page!.layers.first.elements, hasLength(2));
    final pasted = controller.page!.layers.first.elements.last as TextElement;
    expect(pasted.id, isNot(text.id));
    expect(pasted.x, text.x + 12);
    expect(pasted.cardTint, CardTint.paper);
    expect(controller.selectedIds, {pasted.id});

    controller.deleteSelection();
    expect(controller.page!.layers.first.elements, hasLength(1));
    controller.selectByPolygon(
      [
        text.bounds.topLeft - const Offset(5, 5),
        text.bounds.topRight + const Offset(5, -5),
        text.bounds.bottomRight + const Offset(5, 5),
        text.bounds.bottomLeft + const Offset(-5, 5),
      ],
      true,
    );
    expect(controller.selectedIds, {text.id});
    controller.nudgeSelection(const Offset(5, 0));
    expect((controller.page!.layers.first.elements.single as TextElement).x, text.x + 5);
    controller.clearSelection();
    expect(controller.selectedIds, isEmpty);
  });

  test('text boxes, body text, image and attachment elements persist', () async {
    final ctx = await createEditor();
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    controller.addTextBox('first', center: Offset.zero, infinite: false);
    final textId = (controller.page!.layers.first.elements.single as TextElement).id;
    controller.editTextElement(textId, '**edited**');
    expect((controller.page!.layers.first.elements.single as TextElement).markdown, '**edited**');

    controller.addImageElement(
      assetId: 'asset-img',
      aspectRatio: 2,
      center: Offset.zero,
      infinite: false,
    );
    final image = controller.page!.layers.first.elements.last as ImageElement;
    expect(image.h, image.w / 2);
    controller.updateImageElement(
      image.id,
      rotation: 90,
      cropLeft: 0.1,
      flipH: true,
    );
    final updated = controller.page!.layers.first.elements.last as ImageElement;
    expect(updated.rotation, 90);
    expect(updated.cropLeft, 0.1);
    expect(updated.flipH, isTrue);

    const asset = AssetInfo(id: 'a-1', name: 'doc.pdf', mime: 'application/pdf', kind: 'attachment', size: 42);
    controller.addAttachmentElement(asset: asset, center: Offset.zero, infinite: false);
    expect(controller.page!.layers.first.elements.last, isA<AttachmentElement>());
    expect(await controller.flush(), isTrue);

    final saved = ctx.harness.repository.getPage(ctx.docId, pageId: ctx.pageId);
    expect(saved.layers.first.elements, hasLength(3));
    expect(ctx.harness.repository.search('edited').single.id, ctx.docId);
  });

  test('page add, duplicate, delete and undo keep order consistent', () async {
    final ctx = await createEditor();
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    controller.addTextBox('page one', center: Offset.zero, infinite: false);
    expect(controller.addPageAfterCurrent(), isTrue);
    expect(controller.pages, hasLength(2));
    expect(controller.pageIndex, 1);
    expect(controller.page!.id, controller.pages[1].id);
    controller.addTextBox('page two', center: Offset.zero, infinite: false);
    expect(controller.duplicateCurrentPage(), isTrue);
    expect(controller.pages, hasLength(3));
    final duplicatedPageId = controller.page!.id;
    // The duplicate carries a copy of the text box with a fresh id.
    final duplicated = controller.page!.layers.first.elements.single as TextElement;
    expect(duplicated.markdown, 'page two');
    expect(controller.deleteCurrentPage(), isTrue);
    expect(controller.pages, hasLength(2));
    expect(controller.pageIndex, 1);

    // Undo restores the deleted page, redo deletes it again.
    controller.undo();
    expect(controller.pages, hasLength(3));
    expect(controller.page!.id, duplicatedPageId);
    controller.redo();
    expect(controller.pages, hasLength(2));
    // Undo the remaining edit, duplicate and page insertion, then redo them.
    controller.undo(); // delete
    controller.undo(); // duplicate
    controller.undo(); // text on page two
    controller.undo(); // inserted page
    expect(controller.pages, hasLength(1));
    controller.redo(); // inserted page
    expect(controller.pages, hasLength(2));
    controller.redo(); // text on page two
    controller.redo(); // duplicate
    expect(controller.pages, hasLength(3));
    expect(await controller.flush(), isTrue);
    final saved = ctx.harness.repository.openDocument(ctx.docId);
    expect(saved.pages.map((p) => p.id), controller.pages.map((p) => p.id));
    final firstPage = ctx.harness.repository.getPage(ctx.docId, pageId: saved.pages.first.id);
    expect(firstPage.layers.first.elements.single, isA<TextElement>());
  });

  test('page edits stay valid after inserting a page before a cached page', () async {
    final ctx = await createEditor();
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    expect(controller.addPageAfterCurrent(), isTrue);
    final originalSecondId = controller.pages[1].id;
    await controller.goToPage(1);
    await controller.goToPage(0);
    expect(controller.addPageAfterCurrent(), isTrue);
    // Pages are [first, new note, original second]; the original second was
    // cached with the stale index 1 before the insertion.
    expect(controller.pages, hasLength(3));
    expect(controller.pages[2].id, originalSecondId);
    expect(controller.pages[2].index, 2);
    await controller.goToPage(2);
    expect(controller.page!.id, originalSecondId);
    expect(controller.page!.index, 2);
    controller.addTextBox('text after reorder', center: Offset.zero, infinite: false);
    expect(await controller.flush(), isTrue);
    final saved = ctx.harness.repository.getPage(ctx.docId, pageId: originalSecondId);
    expect(
      saved.layers.first.elements.whereType<TextElement>().single.markdown,
      'text after reorder',
    );
    final opened = ctx.harness.repository.openDocument(ctx.docId);
    expect(opened.pages.map((p) => p.id), controller.pages.map((p) => p.id));
    expect(ctx.harness.repository.search('text after reorder').single.id, ctx.docId);
  });

  test('book source pages stay immutable while note pages can be added', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final pdf = File('${harness.dir.path}/book.pdf');
    writeTestPdf(pdf);
    final imported = await harness.repository.importBook(pdf.path);
    final opened = harness.repository.openDocument(imported.id);
    final controller = EditorController(
      repository: harness.repository,
      opened: opened,
      readOnly: false,
    );
    await controller.initialize();
    addTearDown(controller.dispose);

    expect(controller.readerMode, isTrue);
    expect(controller.tool, EditorTool.hand);
    expect(controller.isBookSourcePage, isTrue);
    expect(controller.deleteCurrentPage(), isFalse);
    expect(controller.notice.value, 'book_source_immutable');
    expect(controller.addPageAfterCurrent(), isTrue);
    expect(controller.pageIndex, 1);
    expect(controller.page!.isNotePage, isTrue);
    expect(controller.page!.sourceAssetId, isNull);
    controller.addStroke(const [Offset(10, 10), Offset(80, 80)], const [1, 1], false);
    controller.addTextBox('note text', center: const Offset(100, 100), infinite: false);
    expect(await controller.flush(), isTrue);

    final saved = harness.repository.openDocument(imported.id);
    expect(saved.pages, hasLength(3));
    expect(saved.pages[1].isNotePage, isTrue);
    expect(saved.pages[2].isNotePage, isFalse);
    final note = harness.repository.getPage(imported.id, pageId: saved.pages[1].id);
    expect(note.layers.first.elements.whereType<StrokeElement>(), hasLength(1));
    expect(
      note.layers.first.elements.whereType<TextElement>().single.markdown,
      'note text',
    );
  });

  test('save failure keeps pending edits and blocks navigation', () async {
    final harness = await createHarness();
    final repo = _FailingSaveRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final created = repo.createDocument(title: 'Editor', kind: DocumentKind.paged);
    final controller = EditorController(
      repository: repo,
      opened: created,
      readOnly: false,
    );
    addTearDown(() async {
      controller.dispose();
      repo.dispose();
      await harness.dispose();
    });
    await controller.initialize();
    controller.addStroke(const [Offset(0, 0), Offset(10, 10)], const [1, 1], false);
    repo.failSave = true;
    expect(await controller.flush(), isFalse);
    expect(controller.saveStatus, SaveStatus.failed);
    expect(controller.hasUnsavedChanges, isTrue);
    expect(controller.notice.value, 'save_failed');
  });

  test('rename, pressure curves and read-only guard', () async {
    final ctx = await createEditor();
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    await controller.rename('Renamed');
    expect(controller.meta.title, 'Renamed');
    expect(ctx.harness.repository.openDocument(ctx.docId).document.title, 'Renamed');
    await controller.setPressureCurve(false, const [Offset(0, 1), Offset(1, 0)]);
    expect(await controller.flush(), isTrue);
    final reopened = ctx.harness.repository.openDocument(ctx.docId).document;
    expect(reopened.brushes.penCurve.first, const Offset(0, 1));

    final readOnly = EditorController(
      repository: ctx.harness.repository,
      opened: ctx.harness.repository.openDocument(ctx.docId),
      readOnly: true,
    );
    await readOnly.initialize();
    addTearDown(readOnly.dispose);
    readOnly.addStroke(const [Offset(0, 0), Offset(5, 5)], const [1, 1], false);
    expect(readOnly.page!.layers.first.elements, isEmpty);
    expect(readOnly.notice.value, 'workspace_read_only');
    expect(readOnly.addPageAfterCurrent(), isFalse);
  });

  test(
    'updateTextContainerGeometry preserves active inline editing and silent audio dim clear',
    () async {
      final ctx = await createEditor();
      addTearDown(() async {
        ctx.controller.dispose();
        await ctx.harness.dispose();
      });
      final controller = ctx.controller;
      controller.addTextBox(
        'Initial text',
        center: const Offset(100, 100),
        infinite: false,
      );
      final el = controller.page!.layers.first.elements
          .whereType<TextElement>()
          .single;
      controller.beginInlineEditText(el.id);
      var hookCalled = false;
      controller.registerInlineCommitHook(() => hookCalled = true);
      controller.updateTextContainerGeometry(el.id, x: 80, y: 90, w: 320);
      expect(hookCalled, isFalse);
      expect(controller.inlineEditingElementId, el.id);
      final moved = controller.page!.elementById(el.id) as TextElement;
      expect(moved.x, 80);
      expect(moved.y, 90);
      expect(moved.w, 320);

      controller.setAudioDimmedElementIds({el.id});
      var notified = 0;
      controller.addListener(() => notified++);
      controller.setAudioDimmedElementIds(const {}, notify: false);
      expect(notified, 0);
      expect(controller.audioDimmedElementIds, isEmpty);
    },
  );

  test(
    'Round-2: splitStroke detaches connectors, insertStamp syncs device tools, and discard clears interrupted error',
    () async {
      // 1. splitStroke omits connector IDs on split fragments.
      final connector = StrokeElement(
        id: 'conn-1',
        color: const Color(0xFF000000),
        width: 2.0,
        opacity: 1.0,
        highlighter: false,
        fromElementId: 'card-a',
        toElementId: 'card-b',
        points: const [
          StrokePoint(Offset(0, 0), 0.5),
          StrokePoint(Offset(50, 0), 0.5),
          StrokePoint(Offset(100, 0), 0.5),
        ],
      );
      final pieces = splitStroke(connector, const Offset(50, 0), 10);
      expect(pieces.length, greaterThanOrEqualTo(2));
      for (final p in pieces) {
        expect(p.fromElementId, isNull);
        expect(p.toElementId, isNull);
      }

      // 2. insertStamp switches fingerTool and stylusTool to select.
      final ctx = await createEditor();
      addTearDown(() async {
        ctx.controller.dispose();
        await ctx.harness.dispose();
      });
      final controller = ctx.controller;
      controller.setTool(EditorTool.pen);
      controller.insertStamp(
        const VectorStamp(
          id: 's1',
          name: 'Check',
          strokes: [
            VectorStampStroke(
              points: [Offset(0.1, 0.5), Offset(0.4, 0.8), Offset(0.9, 0.2)],
            ),
          ],
        ),
        center: const Offset(100, 100),
      );
      expect(controller.tool, EditorTool.select);
      expect(controller.fingerTool, EditorTool.select);
      expect(controller.stylusTool, EditorTool.select);

      // 3. discardPendingRecording clears record_interrupted error.
      final audio = AudioNoteController(
        repository: ctx.harness.repository,
        documentId: ctx.docId,
        readOnly: false,
        bridge: _FakeInterruptedAudioBridge(),
      );
      await audio.startRecording();
      await Future<void>.delayed(const Duration(milliseconds: 140));
      expect(audio.errorCode, 'record_interrupted');
      audio.discardPendingRecording();
      expect(audio.errorCode, isNull);
      audio.dispose();
    },
  );
}

class _FakeInterruptedAudioBridge implements AudioSessionBridge {
  @override
  Future<bool> isSupported() async => true;

  @override
  Future<bool> startRecording(String outputPath) async => true;

  @override
  Future<({bool recording, int elapsedMs, double amplitude})>
      getRecordingStatus() async =>
          (recording: false, elapsedMs: 100, amplitude: 0.2);

  @override
  Future<({String path, int durationMs})?> stopRecording() async => null;

  @override
  Future<int?> loadAudio(String path) async => null;

  @override
  Future<void> play() async {}

  @override
  Future<void> pause() async {}

  @override
  Future<void> seekTo(int positionMs) async {}

  @override
  Future<void> setSpeed(double speed) async {}

  @override
  Future<({bool playing, int positionMs, int durationMs, bool completed})>
      getPlaybackStatus() async =>
          (playing: false, positionMs: 0, durationMs: 0, completed: false);

  @override
  Future<void> stopPlayback() async {}
}
