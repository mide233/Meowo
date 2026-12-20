import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/errors.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/data/save_batch.dart';
import 'package:meowo/features/editor/brush_presets.dart';
import 'package:meowo/features/editor/editor_controller.dart';
import 'package:meowo/features/editor/ink_geometry.dart';
import 'package:meowo/features/editor/markdown_text.dart';
import 'package:meowo/platform/open_temp_cleanup.dart';
import 'package:meowo/ui/theme.dart';

class _StudyHarness {
  _StudyHarness({
    required this.dir,
    required this.core,
    required this.repository,
  });

  final Directory dir;
  final MeowoCore core;
  final MeowoRepository repository;

  Future<void> dispose() async {
    core.close();
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  }
}

Future<_StudyHarness> _createHarness() async {
  final dir = await Directory.systemTemp.createTemp('meowo-study-');
  final core = await MeowoCore.open(dir.path);
  return _StudyHarness(
    dir: dir,
    core: core,
    repository: MeowoRepository(core: core, libraryRoot: dir.path),
  );
}

Future<
  ({
    _StudyHarness harness,
    MeowoRepository repository,
    EditorController controller,
    String docId,
    String pageId,
  })
>
_createEditor({
  DocumentKind kind = DocumentKind.paged,
  bool readOnly = false,
  PageBackground background = PageBackground.blank,
  MeowoRepository Function(MeowoCore core, String root)? repositoryFactory,
}) async {
  final harness = await _createHarness();
  final repository =
      repositoryFactory?.call(harness.core, harness.dir.path) ??
      harness.repository;
  final created = repository.createDocument(
    title: 'Study',
    kind: kind,
    background: background,
  );
  final controller = EditorController(
    repository: repository,
    opened: created,
    readOnly: readOnly,
  );
  await controller.initialize();
  return (
    harness: harness,
    repository: repository,
    controller: controller,
    docId: created.document.id,
    pageId: created.pages.first.id,
  );
}

typedef _LayerSpec = ({bool visible, bool locked, List<CanvasElement> elements});

Future<
  ({
    _StudyHarness harness,
    MeowoRepository repository,
    EditorController controller,
    String docId,
    String pageId,
  })
>
_createEditorWithLayers({
  required List<_LayerSpec> layers,
  DocumentKind kind = DocumentKind.paged,
  bool readOnly = false,
  PageBackground background = PageBackground.blank,
}) async {
  final harness = await _createHarness();
  final repo = harness.repository;
  final created = repo.createDocument(
    title: 'Study',
    kind: kind,
    background: background,
  );
  final docId = created.document.id;
  final pageId = created.pages.first.id;
  final existing = repo.getPage(docId, pageId: pageId);
  final baseLayerId = existing.layers.first.id;
  final page = PageModel(
    id: pageId,
    index: 0,
    width: existing.width,
    height: existing.height,
    background: existing.background,
    isNotePage: existing.isNotePage,
    sourceIndex: null,
    sourceAssetId: null,
    body: null,
    layers: [
      for (var i = 0; i < layers.length; i++)
        PageLayer(
          id: i == 0 ? baseLayerId : 'layer-${i + 1}',
          index: i,
          name: '',
          visible: layers[i].visible,
          locked: layers[i].locked,
          opacity: 1,
          elements: layers[i].elements,
        ),
    ],
  );
  final batch = SaveBatch()..upsertPage(page);
  final layerIds = <String>[];
  for (final layer in page.layers) {
    layerIds.add(layer.id);
    batch.upsertLayer(page.id, layer);
    batch.setElementOrder(layer.id, [
      for (final element in layer.elements) element.id,
    ]);
    for (var i = 0; i < layer.elements.length; i++) {
      batch.upsertElement(layer.id, i, layer.elements[i]);
    }
  }
  batch.setLayerOrder(page.id, layerIds);
  repo.saveDocument(docId, batch);
  final opened = repo.openDocument(docId);
  final controller = EditorController(
    repository: repo,
    opened: opened,
    readOnly: readOnly,
  );
  await controller.initialize();
  return (
    harness: harness,
    repository: repo,
    controller: controller,
    docId: docId,
    pageId: pageId,
  );
}

void _writeTestPdf(File file) {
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

Future<
  ({
    _StudyHarness harness,
    MeowoRepository repository,
    EditorController controller,
    String docId,
    String pageId,
  })
>
_importBookEditor() async {
  final harness = await _createHarness();
  final pdf = File('${harness.dir.path}/book.pdf');
  _writeTestPdf(pdf);
  final imported = await harness.repository.importBook(pdf.path);
  final opened = harness.repository.openDocument(imported.id);
  final controller = EditorController(
    repository: harness.repository,
    opened: opened,
    readOnly: false,
  );
  await controller.initialize();
  return (
    harness: harness,
    repository: harness.repository,
    controller: controller,
    docId: imported.id,
    pageId: opened.pages.first.id,
  );
}

class _FixedPageRepository extends MeowoRepository {
  _FixedPageRepository({
    required super.core,
    required super.libraryRoot,
    required this.page,
  });

  final PageModel page;

  @override
  PageModel getPage(String documentId, {String? pageId, int? pageIndex}) {
    if (pageId == page.id) return page;
    if (pageId == null && pageIndex == page.index) return page;
    return super.getPage(
      documentId,
      pageId: pageId,
      pageIndex: pageIndex,
    );
  }
}

class _OpenAssetRepository extends MeowoRepository {
  _OpenAssetRepository({required super.core, required super.libraryRoot});

  final List<({String documentId, String assetId, String targetPath})>
      requests = [];
  int syncCalls = 0;
  Future<({String path, int size, String mime})> Function(
    String documentId,
    String assetId,
    String targetPath,
  )? handler;

  @override
  Future<({String path, int size, String mime})> extractAssetAsync(
    String documentId,
    String assetId,
    String targetPath,
  ) {
    requests.add(
      (documentId: documentId, assetId: assetId, targetPath: targetPath),
    );
    final h = handler;
    if (h != null) return h(documentId, assetId, targetPath);
    return Future.value(
      (path: targetPath, size: 0, mime: 'application/octet-stream'),
    );
  }

  @override
  ({String path, int size, String mime}) extractAsset(
    String documentId,
    String assetId,
    String targetPath,
  ) {
    syncCalls++;
    throw StateError('sync extractAsset must not be called');
  }
}

class _SettingsProbeRepository extends MeowoRepository {
  _SettingsProbeRepository({required super.core, required super.libraryRoot});

  bool throwGet = false;
  bool throwSet = false;
  String? throwingKey;
  int getCalls = 0;
  int setCalls = 0;
  final Map<String, int> writesByKey = {};

  @override
  String? getSetting(String key) {
    getCalls++;
    if (throwGet && (throwingKey == null || throwingKey == key)) {
      throw MeowoException('storage_failed', 'read failed');
    }
    return super.getSetting(key);
  }

  @override
  void setSetting(String key, String? value) {
    setCalls++;
    if (throwSet && (throwingKey == null || throwingKey == key)) {
      throw MeowoException('storage_failed', 'write failed');
    }
    writesByKey[key] = (writesByKey[key] ?? 0) + 1;
    super.setSetting(key, value);
  }
}

Future<
  ({
    _StudyHarness harness,
    _SettingsProbeRepository repository,
    EditorController controller,
    String docId,
    String pageId,
  })
>
_createProbeEditor({
  bool readOnly = false,
  String? recentRaw,
  bool throwGet = false,
  bool throwSet = false,
  String? throwingKey,
}) async {
  final harness = await _createHarness();
  final repository = _SettingsProbeRepository(
    core: harness.core,
    libraryRoot: harness.dir.path,
  );
  if (recentRaw != null) {
    repository.setSetting(editorRecentColorsKey, recentRaw);
  }
  repository
    ..getCalls = 0
    ..setCalls = 0
    ..writesByKey.clear()
    ..throwGet = throwGet
    ..throwSet = throwSet
    ..throwingKey = throwingKey;
  final created = repository.createDocument(
    title: 'Prefs',
    kind: DocumentKind.paged,
  );
  final controller = EditorController(
    repository: repository,
    opened: created,
    readOnly: readOnly,
  );
  await controller.initialize();
  return (
    harness: harness,
    repository: repository,
    controller: controller,
    docId: created.document.id,
    pageId: created.pages.first.id,
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('shapes add as ordinary strokes with styles, persistence and undo/redo', () async {
    final ctx = await _createEditor();
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    expect(controller.shapeKind, ShapeKind.line);
    controller.setShapeKind(ShapeKind.rectangle);
    expect(controller.shapeKind, ShapeKind.rectangle);
    expect(controller.hasUnsavedChanges, isFalse);
    expect(controller.canUndo, isFalse);

    controller.setTool(EditorTool.shape);
    expect(controller.tool, EditorTool.shape);
    const color = Color(0xFF1E88E5);
    controller.setActiveColor(color);
    controller.setActiveWidth(5.5);
    final ok = controller.addShape(
      kind: ShapeKind.rectangle,
      start: const Offset(10, 20),
      end: const Offset(110, 80),
    );
    expect(ok, isTrue);
    final element =
        controller.page!.layers.first.elements.single as StrokeElement;
    expect(element.color, color);
    expect(element.width, 5.5);
    expect(element.opacity, 1);
    expect(element.highlighter, isFalse);
    expect(element.points, hasLength(5));
    expect(element.points.every((p) => p.pressure == 1.0), isTrue);
    expect(
      [for (final p in element.points) p.offset],
      shapePolyline(
        ShapeKind.rectangle,
        const Offset(10, 20),
        const Offset(110, 80),
      ),
    );
    expect(controller.currentSummary.annotationCount, 1);
    expect(controller.hasUnsavedChanges, isTrue);
    expect(controller.canUndo, isTrue);

    expect(await controller.flush(), isTrue);
    final saved = ctx.repository.getPage(ctx.docId, pageId: ctx.pageId);
    final savedStroke = saved.layers.first.elements.single as StrokeElement;
    expect(savedStroke.toJson(), element.toJson());
    expect(savedStroke.points.length, 5);

    controller.undo();
    expect(controller.page!.layers.first.elements, isEmpty);
    expect(await controller.flush(), isTrue);
    expect(
      ctx.repository.getPage(ctx.docId, pageId: ctx.pageId).layers.first.elements,
      isEmpty,
    );
    controller.redo();
    expect(controller.page!.layers.first.elements, hasLength(1));
    expect(await controller.flush(), isTrue);
    expect(
      ctx.repository.getPage(ctx.docId, pageId: ctx.pageId).layers.first.elements,
      hasLength(1),
    );

    // Degenerate / non-finite shapes are rejected without history or batches.
    final canUndoBefore = controller.canUndo;
    expect(
      controller.addShape(
        kind: ShapeKind.line,
        start: const Offset(0, 0),
        end: const Offset(1, 1),
      ),
      isFalse,
    );
    expect(
      controller.addShape(
        kind: ShapeKind.line,
        start: const Offset(double.nan, 0),
        end: const Offset(50, 50),
      ),
      isFalse,
    );
    expect(controller.page!.layers.first.elements, hasLength(1));
    expect(controller.hasUnsavedChanges, isFalse);
    expect(controller.canUndo, canUndoBefore);

    // Zero-width vertical line is valid and finite.
    expect(
      controller.addShape(
        kind: ShapeKind.line,
        start: const Offset(7, 0),
        end: const Offset(7, 40),
      ),
      isTrue,
    );
    final vertical =
        controller.page!.layers.first.elements.last as StrokeElement;
    expect(vertical.points, hasLength(2));
    expect(
      vertical.points.every((p) => p.offset.dx == 7 && p.offset.dy.isFinite),
      isTrue,
    );
  });

  test('shapes use pen color and width while highlighter tool is active', () async {
    final ctx = await _createEditor();
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    const penColor = Color(0xFF123456);
    controller.setActiveColor(penColor);
    controller.setActiveWidth(3.5);
    controller.setTool(EditorTool.highlighter);
    const highlighterColor = Color(0xFFFFEE00);
    controller.setActiveColor(highlighterColor);
    controller.setActiveWidth(18);
    expect(controller.penColor, penColor);
    expect(controller.penWidth, 3.5);
    expect(controller.highlighterColor, highlighterColor);
    expect(controller.highlighterWidth, 18);

    expect(
      controller.addShape(
        kind: ShapeKind.line,
        start: const Offset(10, 10),
        end: const Offset(90, 10),
      ),
      isTrue,
    );
    final element =
        controller.page!.layers.first.elements.single as StrokeElement;
    expect(element.color, penColor);
    expect(element.width, 3.5);
    expect(element.highlighter, isFalse);

    // Highlighter tool still updates its own color normally.
    const nextHighlighter = Color(0xFF00FF00);
    controller.setActiveColor(nextHighlighter);
    expect(controller.highlighterColor, nextHighlighter);
    expect(controller.penColor, penColor);
  });

  test('read-only controller rejects shape tool and addShape', () async {
    final ctx = await _createEditor(readOnly: true);
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    controller.setTool(EditorTool.shape);
    expect(controller.tool, EditorTool.pen);
    expect(controller.notice.value, 'workspace_read_only');
    expect(
      controller.addShape(
        kind: ShapeKind.arrow,
        start: Offset.zero,
        end: const Offset(40, 40),
      ),
      isFalse,
    );
    expect(controller.page!.layers.first.elements, isEmpty);
    expect(controller.notice.value, 'workspace_read_only');
    expect(controller.hasUnsavedChanges, isFalse);
    expect(controller.canUndo, isFalse);

    controller.setTool(EditorTool.select);
    expect(controller.tool, EditorTool.select);
    controller.setTool(EditorTool.hand);
    expect(controller.tool, EditorTool.hand);
    controller.setShapeKind(ShapeKind.ellipse);
    expect(controller.shapeKind, ShapeKind.ellipse);
  });

  test('shapes respect locked/hidden layers and work on book source annotations', () async {
    final locked = await _createEditorWithLayers(
      layers: [(visible: true, locked: true, elements: const [])],
    );
    addTearDown(() async {
      locked.controller.dispose();
      await locked.harness.dispose();
    });
    final controller = locked.controller;
    expect(
      controller.addShape(
        kind: ShapeKind.line,
        start: Offset.zero,
        end: const Offset(50, 50),
      ),
      isFalse,
    );
    expect(controller.notice.value, 'layer_locked');
    expect(controller.page!.layers.first.elements, isEmpty);
    final layerId = controller.page!.layers.first.id;
    controller.setLayerLocked(layerId, false);
    controller.setLayerVisibility(layerId, false);
    expect(
      controller.addShape(
        kind: ShapeKind.line,
        start: Offset.zero,
        end: const Offset(50, 50),
      ),
      isFalse,
    );
    expect(controller.notice.value, 'layer_hidden');
    expect(controller.page!.layers.first.elements, isEmpty);

    final book = await _importBookEditor();
    addTearDown(() async {
      book.controller.dispose();
      await book.harness.dispose();
    });
    expect(book.controller.isBookSourcePage, isTrue);
    book.controller.setTool(EditorTool.shape);
    expect(book.controller.tool, EditorTool.shape);
    expect(
      book.controller.addShape(
        kind: ShapeKind.line,
        start: const Offset(10, 10),
        end: const Offset(80, 60),
      ),
      isTrue,
    );
    expect(book.controller.page!.layers.first.elements, hasLength(1));
    expect(await book.controller.flush(), isTrue);
    final saved = book.repository.getPage(book.docId, pageId: book.pageId);
    expect(saved.layers.first.elements.single, isA<StrokeElement>());
  });

  test('updateTextElementStyle clamps, preserves markdown/geometry and undoes', () async {
    final ctx = await _createEditor();
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    controller.addTextBox(
      'Hello **markdown**',
      center: Offset.zero,
      infinite: false,
    );
    final original =
        controller.page!.layers.first.elements.single as TextElement;
    const blue = Color(0xFF1234AB);
    expect(
      controller.updateTextElementStyle(
        original.id,
        fontSize: 2,
        lineHeight: 0.2,
        color: blue,
        align: TextAlignment.center,
        opacity: 3,
      ),
      isTrue,
    );
    var updated =
        controller.page!.layers.first.elements.single as TextElement;
    expect(updated.fontSize, 4);
    expect(updated.lineHeight, 1.0);
    expect(updated.opacity, 1.0);
    expect(updated.color, blue);
    expect(updated.align, TextAlignment.center);
    expect(updated.markdown, original.markdown);
    expect(updated.x, original.x);
    expect(updated.y, original.y);
    expect(updated.w, original.w);
    expect(updated.h, original.h);
    expect(await controller.flush(), isTrue);
    var savedText =
        ctx.repository
                .getPage(ctx.docId, pageId: ctx.pageId)
                .layers
                .first
                .elements
                .single
            as TextElement;
    expect(savedText.fontSize, 4);
    expect(savedText.color, blue);
    expect(savedText.align, TextAlignment.center);

    expect(
      controller.updateTextElementStyle(
        original.id,
        fontSize: 999,
        lineHeight: 99,
        opacity: -5,
      ),
      isTrue,
    );
    updated = controller.page!.layers.first.elements.single as TextElement;
    expect(updated.fontSize, 200);
    expect(updated.lineHeight, 3.0);
    expect(updated.opacity, 0.0);
    expect(updated.h, original.h);
    expect(await controller.flush(), isTrue);
    savedText =
        ctx.repository
                .getPage(ctx.docId, pageId: ctx.pageId)
                .layers
                .first
                .elements
                .single
            as TextElement;
    expect(savedText.fontSize, 200);

    // Non-finite values are ignored; equal styles are a no-op.
    expect(
      controller.updateTextElementStyle(
        original.id,
        fontSize: double.nan,
        lineHeight: double.infinity,
        opacity: double.negativeInfinity,
      ),
      isFalse,
    );
    expect(controller.hasUnsavedChanges, isFalse);
    expect(
      controller.updateTextElementStyle(
        original.id,
        fontSize: 200,
        opacity: 0,
      ),
      isFalse,
    );
    expect(
      (controller.page!.layers.first.elements.single as TextElement).fontSize,
      200,
    );
    expect(
      controller.updateTextElementStyle('missing', fontSize: 20),
      isFalse,
    );

    controller.undo();
    updated = controller.page!.layers.first.elements.single as TextElement;
    expect(updated.fontSize, 4);
    expect(updated.lineHeight, 1.0);
    expect(await controller.flush(), isTrue);
    savedText =
        ctx.repository
                .getPage(ctx.docId, pageId: ctx.pageId)
                .layers
                .first
                .elements
                .single
            as TextElement;
    expect(savedText.fontSize, 4);
    controller.redo();
    updated = controller.page!.layers.first.elements.single as TextElement;
    expect(updated.fontSize, 200);
    expect(updated.lineHeight, 3.0);

    // Locked and hidden layers reject style edits.
    final layerId = controller.page!.layers.first.id;
    controller.setLayerLocked(layerId, true);
    expect(
      controller.updateTextElementStyle(original.id, fontSize: 12),
      isFalse,
    );
    expect(controller.notice.value, 'layer_locked');
    expect(
      (controller.page!.layers.first.elements.single as TextElement).fontSize,
      200,
    );
    controller.setLayerLocked(layerId, false);
    controller.setLayerVisibility(layerId, false);
    expect(
      controller.updateTextElementStyle(original.id, fontSize: 12),
      isFalse,
    );
    expect(controller.notice.value, 'layer_hidden');
    expect(
      (controller.page!.layers.first.elements.single as TextElement).fontSize,
      200,
    );
  });

  test('updateTextElementStyle sanitizes corrupt geometry within page bounds', () async {
    final harness = await _createHarness();
    addTearDown(harness.dispose);
    final created = harness.repository.createDocument(
      title: 'Corrupt',
      kind: DocumentKind.paged,
    );
    final docId = created.document.id;
    final pageId = created.pages.first.id;
    final existing = harness.repository.getPage(docId, pageId: pageId);
    final layerId = existing.layers.first.id;
    const ids = [
      'corrupt-nonfinite',
      'corrupt-negative',
      'tiny',
      'outside-low',
      'outside-high',
      'overflow',
    ];
    final batch = SaveBatch();
    for (var i = 0; i < ids.length; i++) {
      batch.upsertElement(
        layerId,
        i,
        TextElement(
          id: ids[i],
          x: 10 + i * 80,
          y: 10,
          w: 100,
          h: 50,
          markdown: 'seed-$i',
        ),
      );
    }
    batch.setElementOrder(layerId, ids);
    harness.repository.saveDocument(docId, batch);
    const corruptNonFinite = TextElement(
      id: 'corrupt-nonfinite',
      x: double.nan,
      y: -50,
      w: double.infinity,
      h: -10,
      markdown: 'keep',
    );
    const corruptNegative = TextElement(
      id: 'corrupt-negative',
      x: 590,
      y: 790,
      w: -5,
      h: -1,
      markdown: 'keep2',
    );
    const tiny = TextElement(
      id: 'tiny',
      x: 10,
      y: 20,
      w: 10,
      h: 5,
      markdown: 'tiny',
    );
    const outsideLow = TextElement(
      id: 'outside-low',
      x: -50,
      y: -30,
      w: 100,
      h: 80,
      markdown: 'low',
    );
    final outsideHigh = TextElement(
      id: 'outside-high',
      x: existing.width - 10,
      y: existing.height - 10,
      w: 100,
      h: 80,
      markdown: 'high',
    );
    const overflow = TextElement(
      id: 'overflow',
      x: 1e308,
      y: 1e308,
      w: 1e308,
      h: 1e308,
      markdown: 'overflow',
    );
    final corruptPage = existing.copyWith(
      layers: [
        existing.layers.first.copyWith(
          elements: [
            corruptNonFinite,
            corruptNegative,
            tiny,
            outsideLow,
            outsideHigh,
            overflow,
          ],
        ),
      ],
    );
    final repository = _FixedPageRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
      page: corruptPage,
    );
    final controller = EditorController(
      repository: repository,
      opened: harness.repository.openDocument(docId),
      readOnly: false,
    );
    await controller.initialize();
    addTearDown(controller.dispose);

    expect(
      controller.updateTextElementStyle('corrupt-nonfinite', fontSize: 20),
      isTrue,
    );
    final fixed1 =
        controller.page!.elementById('corrupt-nonfinite') as TextElement;
    expect(fixed1.fontSize, 20);
    expect(fixed1.markdown, 'keep');
    expect(fixed1.x.isFinite && fixed1.y.isFinite, isTrue);
    expect(fixed1.w.isFinite && fixed1.h.isFinite, isTrue);
    expect(fixed1.w, greaterThanOrEqualTo(40));
    expect(fixed1.h, greaterThanOrEqualTo(24));
    expect(fixed1.x, greaterThanOrEqualTo(0));
    expect(fixed1.y, greaterThanOrEqualTo(0));
    expect(fixed1.x + fixed1.w, lessThanOrEqualTo(existing.width + 1e-6));
    expect(fixed1.y + fixed1.h, lessThanOrEqualTo(existing.height + 1e-6));

    expect(
      controller.updateTextElementStyle('corrupt-negative', fontSize: 18),
      isTrue,
    );
    final fixed2 =
        controller.page!.elementById('corrupt-negative') as TextElement;
    expect(fixed2.fontSize, 18);
    expect(fixed2.markdown, 'keep2');
    expect(fixed2.w, greaterThanOrEqualTo(40));
    expect(fixed2.h, greaterThanOrEqualTo(24));
    expect(fixed2.x, greaterThanOrEqualTo(0));
    expect(fixed2.y, greaterThanOrEqualTo(0));
    expect(fixed2.x + fixed2.w, lessThanOrEqualTo(existing.width + 1e-6));
    expect(fixed2.y + fixed2.h, lessThanOrEqualTo(existing.height + 1e-6));

    expect(controller.updateTextElementStyle('tiny', fontSize: 14), isTrue);
    final fixedTiny = controller.page!.elementById('tiny') as TextElement;
    expect(fixedTiny.x, 10);
    expect(fixedTiny.y, 20);
    expect(fixedTiny.w, 40);
    expect(fixedTiny.h, 24);
    expect(fixedTiny.x + fixedTiny.w, lessThanOrEqualTo(existing.width + 1e-6));
    expect(fixedTiny.y + fixedTiny.h, lessThanOrEqualTo(existing.height + 1e-6));

    expect(
      controller.updateTextElementStyle('outside-low', fontSize: 15),
      isTrue,
    );
    final fixedLow =
        controller.page!.elementById('outside-low') as TextElement;
    expect(fixedLow.x, 0);
    expect(fixedLow.y, 0);
    expect(fixedLow.w, 100);
    expect(fixedLow.h, 80);

    expect(
      controller.updateTextElementStyle('outside-high', fontSize: 16),
      isTrue,
    );
    final fixedHigh =
        controller.page!.elementById('outside-high') as TextElement;
    expect(fixedHigh.x, closeTo(existing.width - 100, 1e-9));
    expect(fixedHigh.y, closeTo(existing.height - 80, 1e-9));
    expect(fixedHigh.w, 100);
    expect(fixedHigh.h, 80);
    expect(fixedHigh.x + fixedHigh.w, lessThanOrEqualTo(existing.width + 1e-6));
    expect(fixedHigh.y + fixedHigh.h, lessThanOrEqualTo(existing.height + 1e-6));

    expect(
      controller.updateTextElementStyle('overflow', fontSize: 17),
      isTrue,
    );
    final fixedOverflow =
        controller.page!.elementById('overflow') as TextElement;
    expect(fixedOverflow.x.isFinite && fixedOverflow.y.isFinite, isTrue);
    expect(fixedOverflow.w.isFinite && fixedOverflow.h.isFinite, isTrue);
    expect(fixedOverflow.w, greaterThanOrEqualTo(40));
    expect(fixedOverflow.h, greaterThanOrEqualTo(24));
    expect(fixedOverflow.x, greaterThanOrEqualTo(0));
    expect(fixedOverflow.y, greaterThanOrEqualTo(0));
    expect(
      fixedOverflow.x + fixedOverflow.w,
      lessThanOrEqualTo(existing.width + 1e-6),
    );
    expect(
      fixedOverflow.y + fixedOverflow.h,
      lessThanOrEqualTo(existing.height + 1e-6),
    );

    expect(await controller.flush(), isTrue);
    final savedPage = harness.repository.getPage(docId, pageId: pageId);
    for (final id in ids) {
      final saved = savedPage.elementById(id) as TextElement;
      expect(saved.x.isFinite && saved.y.isFinite, isTrue);
      expect(saved.w.isFinite && saved.h.isFinite, isTrue);
      expect(saved.w, greaterThanOrEqualTo(40));
      expect(saved.h, greaterThanOrEqualTo(24));
      expect(saved.x, greaterThanOrEqualTo(0));
      expect(saved.y, greaterThanOrEqualTo(0));
      expect(saved.x + saved.w, lessThanOrEqualTo(existing.width + 1e-6));
      expect(saved.y + saved.h, lessThanOrEqualTo(existing.height + 1e-6));
    }
  });

  test('updateTextElementStyle repairs infinite canvas geometry without paper clamping', () async {
    final harness = await _createHarness();
    addTearDown(harness.dispose);
    final created = harness.repository.createDocument(
      title: 'Infinite repair',
      kind: DocumentKind.infinite,
    );
    final docId = created.document.id;
    final pageId = created.pages.first.id;
    final existing = harness.repository.getPage(docId, pageId: pageId);
    const validInfinite = TextElement(
      id: 'valid-infinite',
      x: -200,
      y: 900,
      w: 120,
      h: 60,
      markdown: 'valid',
    );
    const tinyInfinite = TextElement(
      id: 'tiny-infinite',
      x: -500,
      y: -400,
      w: 10,
      h: 5,
      markdown: 'tiny',
    );
    const overflowInfinite = TextElement(
      id: 'overflow-infinite',
      x: 1e308,
      y: 1e308,
      w: 1e308,
      h: 1e308,
      markdown: 'overflow',
    );
    final corruptPage = existing.copyWith(
      layers: [
        existing.layers.first.copyWith(
          elements: const [validInfinite, tinyInfinite, overflowInfinite],
        ),
      ],
    );
    final repository = _FixedPageRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
      page: corruptPage,
    );
    final controller = EditorController(
      repository: repository,
      opened: harness.repository.openDocument(docId),
      readOnly: false,
    );
    await controller.initialize();
    addTearDown(controller.dispose);

    expect(
      controller.updateTextElementStyle('valid-infinite', fontSize: 20),
      isTrue,
    );
    final valid =
        controller.page!.elementById('valid-infinite') as TextElement;
    expect(valid.x, -200);
    expect(valid.y, 900);
    expect(valid.w, 120);
    expect(valid.h, 60);
    expect(valid.fontSize, 20);

    expect(
      controller.updateTextElementStyle('tiny-infinite', fontSize: 14),
      isTrue,
    );
    final tiny = controller.page!.elementById('tiny-infinite') as TextElement;
    expect(tiny.x, -500);
    expect(tiny.y, -400);
    expect(tiny.w, 40);
    expect(tiny.h, 24);

    expect(
      controller.updateTextElementStyle('overflow-infinite', fontSize: 17),
      isTrue,
    );
    final overflow =
        controller.page!.elementById('overflow-infinite') as TextElement;
    expect(overflow.x.isFinite && overflow.y.isFinite, isTrue);
    expect(overflow.w.isFinite && overflow.h.isFinite, isTrue);
    expect(overflow.w, greaterThanOrEqualTo(40));
    expect(overflow.h, greaterThanOrEqualTo(24));
    expect(overflow.x, greaterThanOrEqualTo(kInfiniteCanvasBounds.left));
    expect(overflow.y, greaterThanOrEqualTo(kInfiniteCanvasBounds.top));
    expect(
      overflow.x + overflow.w,
      lessThanOrEqualTo(kInfiniteCanvasBounds.right + 1e-6),
    );
    expect(
      overflow.y + overflow.h,
      lessThanOrEqualTo(kInfiniteCanvasBounds.bottom + 1e-6),
    );
  });

  test('fitTextElementToContent measures multiline, heading, list and code Markdown', () async {
    const samples = [
      (
        id: 'paragraph',
        markdown:
            'This is a long paragraph with **bold** and _emphasis_ words that '
            'wraps across several lines inside a narrow box.\n'
            'Second line with more words so the box needs extra height.',
      ),
      (
        id: 'heading',
        markdown:
            '# Heading\n\nBody paragraph after the heading with **bold** text '
            'and enough words to wrap onto another line.',
      ),
      (
        id: 'list',
        markdown:
            '- first item\n'
            '- second item with more text that wraps around\n'
            '- third item\n'
            '1. ordered one\n'
            '2. ordered two',
      ),
      (
        id: 'code',
        markdown:
            '~~~dart\nfinal alpha = 1;\nfinal beta = 2;\nfinal gamma = 3;\n~~~',
      ),
    ];
    const align = TextAlignment.right;
    const color = Color(0xFF1234AB);
    final ctx = await _createEditorWithLayers(
      layers: [
        (
          visible: true,
          locked: false,
          elements: [
            for (var i = 0; i < samples.length; i++)
              TextElement(
                id: samples[i].id,
                x: 20.0 + i * 10,
                y: 30.0,
                w: 180,
                h: 24,
                markdown: samples[i].markdown,
                fontSize: 16,
                lineHeight: 1.5,
                color: color,
                align: align,
                opacity: 0.75,
              ),
          ],
        ),
      ],
    );
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    final initialPage = controller.page!;
    for (final sample in samples) {
      final before = initialPage.elementById(sample.id)! as TextElement;
      final expected = math.max(
        24.0,
        measureMarkdownText(
          markdown: before.markdown,
          maxWidth: before.w,
          fontSize: before.fontSize,
          lineHeight: before.lineHeight,
          color: before.color,
          align: before.align,
          opacity: before.opacity,
        ).height.ceilToDouble(),
      );
      expect(expected, greaterThan(24), reason: sample.id);
      expect(controller.fitTextElementToContent(before.id), isTrue, reason: sample.id);
      final fitted = controller.page!.elementById(before.id)! as TextElement;
      expect(fitted.h, expected, reason: sample.id);
      expect(fitted.x, before.x);
      expect(fitted.y, before.y);
      expect(fitted.w, before.w);
      expect(fitted.markdown, before.markdown);
      expect(fitted.fontSize, before.fontSize);
      expect(fitted.lineHeight, before.lineHeight);
      expect(fitted.color, before.color);
      expect(fitted.align, before.align);
      expect(fitted.opacity, before.opacity);
    }
    expect(await controller.flush(), isTrue);
    final saved = ctx.repository.getPage(ctx.docId, pageId: ctx.pageId);
    for (final sample in samples) {
      final original = initialPage.elementById(sample.id)! as TextElement;
      final fitted = saved.elementById(sample.id) as TextElement;
      expect(
        fitted.h,
        math.max(
          24.0,
          measureMarkdownText(
            markdown: original.markdown,
            maxWidth: original.w,
            fontSize: original.fontSize,
            lineHeight: original.lineHeight,
            color: original.color,
            align: original.align,
            opacity: original.opacity,
          ).height.ceilToDouble(),
        ),
        reason: '${sample.id} persisted',
      );
      expect(fitted.markdown, original.markdown);
    }
  });

  test('fitTextElementToContent clamps height, no-ops and round-trips undo/redo/persistence', () async {
    final tallMarkdown = List.filled(
      60,
      'A long line of text that wraps in a narrow box.',
    ).join('\n');
    final ctx = await _createEditorWithLayers(
      layers: [
        (
          visible: true,
          locked: false,
          elements: [
            const TextElement(
              id: 'tiny',
              x: 20,
              y: 20,
              w: 100,
              h: 160,
              markdown: 'x',
              fontSize: 4,
              lineHeight: 1,
            ),
            TextElement(
              id: 'tall',
              x: 20,
              y: 40,
              w: 200,
              h: 160,
              markdown: tallMarkdown,
            ),
            const TextElement(
              id: 'preserve',
              x: 50,
              y: 200,
              w: 150,
              h: 300,
              markdown: 'Short **fitted** text',
              fontSize: 18,
              lineHeight: 1.6,
              color: Color(0xFF2E6B4F),
              align: TextAlignment.center,
              opacity: 0.6,
            ),
            StrokeElement(
              id: 'stroke',
              color: const Color(0xFF000000),
              width: 2,
              opacity: 1,
              highlighter: false,
              points: const [StrokePoint(Offset(10, 10), 1)],
            ),
          ],
        ),
      ],
    );
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    final page = controller.page!;

    expect(controller.fitTextElementToContent('tiny'), isTrue);
    expect((controller.page!.elementById('tiny')! as TextElement).h, 24);

    expect(controller.fitTextElementToContent('tall'), isTrue);
    final tall = controller.page!.elementById('tall')! as TextElement;
    expect(tall.h, page.height - 40);
    expect(tall.x, 20);
    expect(tall.y, 40);
    expect(tall.w, 200);
    expect(tall.markdown, tallMarkdown);
    expect(tall.y + tall.h, lessThanOrEqualTo(page.height));

    final before = page.elementById('preserve')! as TextElement;
    final measured = measureMarkdownText(
      markdown: before.markdown,
      maxWidth: before.w,
      fontSize: before.fontSize,
      lineHeight: before.lineHeight,
      color: before.color,
      align: before.align,
      opacity: before.opacity,
    );
    final expectedPreserved = math.max(
      24.0,
      measured.height.ceilToDouble(),
    );
    expect(expectedPreserved, lessThan(300));
    expect(controller.fitTextElementToContent('preserve'), isTrue);
    var preserved = controller.page!.elementById('preserve')! as TextElement;
    expect(preserved.h, expectedPreserved);
    expect(preserved.x, before.x);
    expect(preserved.y, before.y);
    expect(preserved.w, before.w);
    expect(preserved.markdown, before.markdown);
    expect(preserved.fontSize, before.fontSize);
    expect(preserved.lineHeight, before.lineHeight);
    expect(preserved.color, before.color);
    expect(preserved.align, before.align);
    expect(preserved.opacity, before.opacity);

    // The fit is one history entry and persists through save and reload.
    controller.undo();
    expect((controller.page!.elementById('preserve')! as TextElement).h, 300);
    expect((controller.page!.elementById('tall')! as TextElement).h, page.height - 40);
    controller.redo();
    expect(
      (controller.page!.elementById('preserve')! as TextElement).h,
      expectedPreserved,
    );
    expect(await controller.flush(), isTrue);
    expect(
      (ctx.repository.getPage(ctx.docId, pageId: ctx.pageId).elementById('preserve')!
              as TextElement)
          .h,
      expectedPreserved,
    );
    expect(controller.fitTextElementToContent('preserve'), isFalse);
    expect(controller.hasUnsavedChanges, isFalse);
    expect(controller.fitTextElementToContent('missing'), isFalse);
    expect(controller.fitTextElementToContent('stroke'), isFalse);

    final reopened = EditorController(
      repository: ctx.repository,
      opened: ctx.repository.openDocument(ctx.docId),
      readOnly: false,
    );
    await reopened.initialize();
    addTearDown(reopened.dispose);
    final reloaded = reopened.page!.elementById('preserve')! as TextElement;
    expect(reloaded.h, expectedPreserved);
    expect(reloaded.x, before.x);
    expect(reloaded.y, before.y);
    expect(reloaded.w, before.w);
    expect(reloaded.markdown, before.markdown);
    expect(reloaded.fontSize, before.fontSize);
    expect(reloaded.lineHeight, before.lineHeight);
    expect(reloaded.color, before.color);
    expect(reloaded.align, before.align);
    expect(reloaded.opacity, before.opacity);
    expect(reopened.fitTextElementToContent('preserve'), isFalse);
  });

  test('fitTextElementToContent uses infinite canvas bounds instead of paper bounds', () async {
    final ctx = await _createEditorWithLayers(
      kind: DocumentKind.infinite,
      layers: [
        (
          visible: true,
          locked: false,
          elements: [
            TextElement(
              id: 'far',
              x: -200,
              y: 900,
              w: 160,
              h: 60,
              markdown: List.filled(
                6,
                'Infinite canvas text that wraps to several lines inside this box.',
              ).join('\n'),
            ),
            TextElement(
              id: 'bottom',
              x: 0,
              y: kInfiniteCanvasBounds.bottom - 100,
              w: 40,
              h: 24,
              markdown: List.filled(
                30,
                'Long narrow line of text that overflows the available height.',
              ).join('\n'),
            ),
          ],
        ),
      ],
    );
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    final farBefore = controller.page!.elementById('far')! as TextElement;
    final farExpected = math.max(
      24.0,
      measureMarkdownText(
        markdown: farBefore.markdown,
        maxWidth: farBefore.w,
        fontSize: farBefore.fontSize,
        lineHeight: farBefore.lineHeight,
        color: farBefore.color,
        align: farBefore.align,
        opacity: farBefore.opacity,
      ).height.ceilToDouble(),
    );
    expect(farExpected, greaterThan(60));
    expect(controller.fitTextElementToContent('far'), isTrue);
    final far = controller.page!.elementById('far')! as TextElement;
    expect(far.h, farExpected);
    expect(far.x, farBefore.x);
    expect(far.y, farBefore.y);
    expect(far.w, farBefore.w);

    expect(controller.fitTextElementToContent('bottom'), isTrue);
    final bottom = controller.page!.elementById('bottom')! as TextElement;
    expect(bottom.h, 100);
    expect(bottom.x, 0);
    expect(bottom.y, kInfiniteCanvasBounds.bottom - 100);
    expect(bottom.w, 40);
    expect(bottom.y + bottom.h, lessThanOrEqualTo(kInfiniteCanvasBounds.bottom));
  });

  test('fitTextElementToContent rejects read-only, hidden and locked layers', () async {
    final harness = await _createHarness();
    addTearDown(harness.dispose);
    final repository = harness.repository;
    final created = repository.createDocument(
      title: 'Fit guards',
      kind: DocumentKind.paged,
    );
    final docId = created.document.id;
    final pageId = created.pages.first.id;
    final existing = repository.getPage(docId, pageId: pageId);
    final baseLayerId = existing.layers.first.id;
    const hiddenText = TextElement(
      id: 'hidden-text',
      x: 20,
      y: 20,
      w: 200,
      h: 160,
      markdown: 'hidden',
    );
    const lockedText = TextElement(
      id: 'locked-text',
      x: 20,
      y: 20,
      w: 200,
      h: 160,
      markdown: 'locked',
    );
    const visibleText = TextElement(
      id: 'visible-text',
      x: 20,
      y: 20,
      w: 200,
      h: 160,
      markdown: 'visible',
    );
    final page = existing.copyWith(
      layers: [
        PageLayer(
          id: baseLayerId,
          index: 0,
          name: '',
          visible: true,
          locked: false,
          opacity: 1,
          elements: const [visibleText],
        ),
        PageLayer(
          id: 'hidden-layer',
          index: 1,
          name: '',
          visible: false,
          locked: false,
          opacity: 1,
          elements: const [hiddenText],
        ),
        PageLayer(
          id: 'locked-layer',
          index: 2,
          name: '',
          visible: true,
          locked: true,
          opacity: 1,
          elements: const [lockedText],
        ),
      ],
    );
    final batch = SaveBatch()..upsertPage(page);
    batch.setLayerOrder(page.id, [for (final layer in page.layers) layer.id]);
    for (final layer in page.layers) {
      batch.upsertLayer(page.id, layer);
      batch.setElementOrder(layer.id, [for (final e in layer.elements) e.id]);
      for (var i = 0; i < layer.elements.length; i++) {
        batch.upsertElement(layer.id, i, layer.elements[i]);
      }
    }
    repository.saveDocument(docId, batch);
    final editor = EditorController(
      repository: repository,
      opened: repository.openDocument(docId),
      readOnly: false,
    );
    await editor.initialize();
    addTearDown(editor.dispose);

    expect(editor.fitTextElementToContent('hidden-text'), isFalse);
    expect(editor.notice.value, 'layer_hidden');
    expect(editor.fitTextElementToContent('locked-text'), isFalse);
    expect(editor.notice.value, 'layer_locked');
    expect(
      (editor.page!.elementById('hidden-text')! as TextElement).h,
      160,
    );
    expect(
      (editor.page!.elementById('locked-text')! as TextElement).h,
      160,
    );
    expect(editor.fitTextElementToContent('visible-text'), isTrue);
    expect(editor.page!.elementById('visible-text')! is TextElement, isTrue);
    final fitted = editor.page!.elementById('visible-text')! as TextElement;
    expect(fitted.h, isNot(160));
    expect(await editor.flush(), isTrue);

    final readOnly = EditorController(
      repository: repository,
      opened: repository.openDocument(docId),
      readOnly: true,
    );
    await readOnly.initialize();
    addTearDown(readOnly.dispose);
    expect(readOnly.fitTextElementToContent('visible-text'), isFalse);
    expect(readOnly.notice.value, 'workspace_read_only');
    expect(
      (readOnly.page!.elementById('visible-text')! as TextElement).h,
      fitted.h,
    );
  });

  test('updateBodyStyle clamps, guards, persists and undoes', () async {
    final ctx = await _createEditor();
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    expect(controller.updateBodyStyle(fontSize: 20), isFalse);
    controller.addBodyText('**Body**');
    final original = controller.page!.body!;
    expect(
      controller.updateBodyStyle(
        fontSize: 500,
        lineHeight: 0.2,
        opacity: 5,
        color: const Color(0xFF880000),
        align: TextAlignment.right,
      ),
      isTrue,
    );
    var body = controller.page!.body!;
    expect(body.fontSize, 200);
    expect(body.lineHeight, 1.0);
    expect(body.opacity, 1.0);
    expect(body.color, const Color(0xFF880000));
    expect(body.align, TextAlignment.right);
    expect(body.markdown, original.markdown);
    expect(body.x, original.x);
    expect(body.y, original.y);
    expect(body.w, original.w);
    expect(body.h, original.h);
    expect(await controller.flush(), isTrue);
    var saved = ctx.repository
        .getPage(ctx.docId, pageId: ctx.pageId)
        .body!;
    expect(saved.fontSize, 200);
    expect(saved.align, TextAlignment.right);
    expect(saved.markdown, original.markdown);

    expect(
      controller.updateBodyStyle(
        fontSize: double.nan,
        lineHeight: double.negativeInfinity,
        opacity: double.infinity,
      ),
      isFalse,
    );
    expect(controller.hasUnsavedChanges, isFalse);
    expect(controller.updateBodyStyle(fontSize: 200), isFalse);
    expect(
      controller.updateBodyStyle(fontSize: 12, lineHeight: 9, opacity: -1),
      isTrue,
    );
    body = controller.page!.body!;
    expect(body.fontSize, 12);
    expect(body.lineHeight, 3.0);
    expect(body.opacity, 0.0);
    controller.undo();
    body = controller.page!.body!;
    expect(body.fontSize, 200);
    expect(body.lineHeight, 1.0);
    expect(await controller.flush(), isTrue);
    expect(
      ctx.repository.getPage(ctx.docId, pageId: ctx.pageId).body!.fontSize,
      200,
    );
    controller.redo();
    expect(controller.page!.body!.fontSize, 12);
    expect(await controller.flush(), isTrue);

    final readOnly = EditorController(
      repository: ctx.repository,
      opened: ctx.repository.openDocument(ctx.docId),
      readOnly: true,
    );
    await readOnly.initialize();
    addTearDown(readOnly.dispose);
    expect(readOnly.updateBodyStyle(fontSize: 24), isFalse);
    expect(readOnly.notice.value, 'workspace_read_only');
    expect(readOnly.page!.body!.fontSize, 12);
  });

  test('updateBodyStyle rejects infinite and book source pages', () async {
    final infinite = await _createEditor(kind: DocumentKind.infinite);
    addTearDown(() async {
      infinite.controller.dispose();
      await infinite.harness.dispose();
    });
    expect(infinite.controller.updateBodyStyle(fontSize: 20), isFalse);
    expect(infinite.controller.notice.value, 'body_no_book_source');

    final book = await _importBookEditor();
    addTearDown(() async {
      book.controller.dispose();
      await book.harness.dispose();
    });
    final controller = book.controller;
    expect(controller.isBookSourcePage, isTrue);
    expect(controller.updateBodyStyle(fontSize: 20), isFalse);
    expect(controller.notice.value, 'body_no_book_source');
    expect(controller.hasUnsavedChanges, isFalse);
    expect(controller.addPageAfterCurrent(), isTrue);
    expect(controller.page!.isNotePage, isTrue);
    controller.addBodyText('Note body');
    expect(controller.updateBodyStyle(fontSize: 22), isTrue);
    expect(controller.page!.body!.fontSize, 22);
    expect(controller.page!.body!.markdown, 'Note body');
  });

  test('additive selection toggles and selectAll respects visibility and readOnly', () async {
    const a = TextElement(id: 'a', x: 0, y: 0, w: 50, h: 20, markdown: 'A');
    const b = TextElement(id: 'b', x: 100, y: 0, w: 50, h: 20, markdown: 'B');
    const c = TextElement(id: 'c', x: 0, y: 0, w: 50, h: 20, markdown: 'C');
    const d = TextElement(id: 'd', x: 0, y: 0, w: 50, h: 20, markdown: 'D');
    final ctx = await _createEditorWithLayers(
      layers: [
        (visible: true, locked: false, elements: const [a, b]),
        (visible: false, locked: false, elements: const [c]),
        (visible: true, locked: true, elements: const [d]),
      ],
    );
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    controller.setTool(EditorTool.select);
    expect(controller.additiveSelection, isFalse);
    expect(controller.selectAt(const Offset(25, 10)), isTrue);
    expect(controller.selectedIds, {'a'});
    expect(controller.selectAt(const Offset(125, 10)), isTrue);
    expect(controller.selectedIds, {'b'});
    expect(controller.selectAt(const Offset(400, 300)), isFalse);
    expect(controller.selectedIds, isEmpty);

    controller.setAdditiveSelection(true);
    expect(controller.additiveSelection, isTrue);
    expect(controller.selectAt(const Offset(25, 10), additive: true), isTrue);
    expect(controller.selectedIds, {'a'});
    expect(controller.selectAt(const Offset(125, 10), additive: true), isTrue);
    expect(controller.selectedIds, {'a', 'b'});
    expect(controller.selectAt(const Offset(25, 10), additive: true), isTrue);
    expect(controller.selectedIds, {'b'});
    expect(controller.selectAt(const Offset(400, 300), additive: true), isFalse);
    expect(controller.selectedIds, {'b'});
    expect(controller.hasUnsavedChanges, isFalse);
    expect(controller.canUndo, isFalse);

    const polygonAB = [
      Offset(-10, -10),
      Offset(200, -10),
      Offset(200, 50),
      Offset(-10, 50),
    ];
    const polygonA = [
      Offset(-10, -10),
      Offset(60, -10),
      Offset(60, 50),
      Offset(-10, 50),
    ];
    const polygonB = [
      Offset(90, -10),
      Offset(200, -10),
      Offset(200, 50),
      Offset(90, 50),
    ];
    const polygonBlank = [
      Offset(400, 400),
      Offset(450, 400),
      Offset(450, 450),
      Offset(400, 450),
    ];
    controller.selectAt(const Offset(25, 10));
    expect(controller.selectedIds, {'a'});
    controller.selectByPolygon(polygonAB, true, additive: true);
    expect(controller.selectedIds, {'a', 'b'});
    // Re-lassoing already selected hits keeps them; it must not toggle off.
    controller.selectByPolygon(polygonA, true, additive: true);
    expect(controller.selectedIds, {'a', 'b'});

    controller.selectAt(const Offset(25, 10));
    expect(controller.selectedIds, {'a'});
    controller.selectByPolygon(polygonA, true, additive: true);
    expect(controller.selectedIds, {'a'});
    // Additive blank lasso preserves the existing selection.
    controller.selectByPolygon(polygonBlank, true, additive: true);
    expect(controller.selectedIds, {'a'});
    // Non-additive polygon still replaces the selection.
    controller.selectByPolygon(polygonB, true);
    expect(controller.selectedIds, {'b'});
    // Additive click still toggles membership and misses preserve selection.
    expect(controller.selectAt(const Offset(25, 10), additive: true), isTrue);
    expect(controller.selectedIds, {'a', 'b'});
    expect(controller.selectAt(const Offset(25, 10), additive: true), isTrue);
    expect(controller.selectedIds, {'b'});
    expect(controller.selectAt(const Offset(400, 300), additive: true), isFalse);
    expect(controller.selectedIds, {'b'});

    expect(controller.selectAll(), isTrue);
    expect(controller.selectedIds, {'a', 'b'});
    expect(controller.selectAll(), isFalse);
    controller.setTool(EditorTool.pen);
    expect(controller.selectedIds, isEmpty);
    expect(controller.additiveSelection, isFalse);

    final readOnly = EditorController(
      repository: ctx.repository,
      opened: ctx.repository.openDocument(ctx.docId),
      readOnly: true,
    );
    await readOnly.initialize();
    addTearDown(readOnly.dispose);
    expect(readOnly.selectAll(), isTrue);
    expect(readOnly.selectedIds, {'a', 'b'});
    readOnly.selectAt(const Offset(25, 10));
    expect(readOnly.selectedIds, {'a'});
    readOnly.selectByPolygon(polygonAB, true, additive: true);
    expect(readOnly.selectedIds, {'a', 'b'});
    readOnly.selectByPolygon(polygonBlank, true, additive: true);
    expect(readOnly.selectedIds, {'a', 'b'});
    readOnly.selectByPolygon(polygonA, true, additive: true);
    expect(readOnly.selectedIds, {'a', 'b'});
    expect(readOnly.hasUnsavedChanges, isFalse);
    expect(readOnly.canUndo, isFalse);
    expect(readOnly.notice.value, isNull);

    final empty = await _createEditor();
    addTearDown(() async {
      empty.controller.dispose();
      await empty.harness.dispose();
    });
    expect(empty.controller.selectAll(), isFalse);
  });

  test('alignSelection aligns visual bounds and guards readOnly/no-op', () async {
    const a = TextElement(id: 'a', x: 10, y: 10, w: 40, h: 20, markdown: 'a');
    const b = TextElement(id: 'b', x: 100, y: 30, w: 60, h: 40, markdown: 'b');
    const c = TextElement(id: 'c', x: 200, y: 80, w: 20, h: 10, markdown: 'c');
    final ctx = await _createEditorWithLayers(
      layers: [
        (visible: true, locked: false, elements: const [a, b, c]),
      ],
    );
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    controller.setTool(EditorTool.select);
    expect(controller.selectAll(), isTrue);

    TextElement byId(String id) =>
        controller.page!.elementById(id) as TextElement;

    expect(controller.alignSelection(SelectionAlign.left), isTrue);
    expect(byId('a').x, 10);
    expect(byId('b').x, 10);
    expect(byId('c').x, 10);
    expect(byId('b').y, 30);
    expect(byId('c').y, 80);
    expect(controller.selectedIds, {'a', 'b', 'c'});
    expect(controller.canUndo, isTrue);
    controller.undo();
    expect(byId('b').x, 100);
    expect(byId('c').x, 200);
    expect(controller.selectedIds, {'a', 'b', 'c'});

    expect(controller.alignSelection(SelectionAlign.left), isTrue);
    expect(controller.alignSelection(SelectionAlign.left), isFalse);
    controller.undo();

    expect(controller.alignSelection(SelectionAlign.centerHorizontal), isTrue);
    expect(byId('a').bounds.center.dx, closeTo(115, 1e-9));
    expect(byId('b').bounds.center.dx, closeTo(115, 1e-9));
    expect(byId('c').bounds.center.dx, closeTo(115, 1e-9));
    expect(byId('a').y, 10);
    expect(byId('b').y, 30);
    controller.undo();

    expect(controller.alignSelection(SelectionAlign.right), isTrue);
    expect(byId('a').bounds.right, closeTo(220, 1e-9));
    expect(byId('b').bounds.right, closeTo(220, 1e-9));
    expect(byId('c').bounds.right, closeTo(220, 1e-9));
    expect(byId('a').y, 10);
    controller.undo();

    expect(controller.alignSelection(SelectionAlign.top), isTrue);
    expect(byId('a').y, 10);
    expect(byId('b').y, 10);
    expect(byId('c').y, 10);
    expect(byId('b').x, 100);
    controller.undo();

    expect(controller.alignSelection(SelectionAlign.centerVertical), isTrue);
    expect(byId('a').bounds.center.dy, closeTo(50, 1e-9));
    expect(byId('b').bounds.center.dy, closeTo(50, 1e-9));
    expect(byId('c').bounds.center.dy, closeTo(50, 1e-9));
    expect(byId('b').x, 100);
    controller.undo();

    expect(controller.alignSelection(SelectionAlign.bottom), isTrue);
    expect(byId('a').bounds.bottom, closeTo(90, 1e-9));
    expect(byId('b').bounds.bottom, closeTo(90, 1e-9));
    expect(byId('c').bounds.bottom, closeTo(90, 1e-9));
    expect(byId('b').x, 100);
    controller.undo();

    // Fewer than two selected elements is a no-op.
    controller.clearSelection();
    expect(controller.selectAt(const Offset(30, 20)), isTrue);
    expect(controller.selectedIds, {'a'});
    final canUndoBefore = controller.canUndo;
    expect(controller.alignSelection(SelectionAlign.left), isFalse);
    expect(controller.canUndo, canUndoBefore);

    final readOnly = EditorController(
      repository: ctx.repository,
      opened: ctx.repository.openDocument(ctx.docId),
      readOnly: true,
    );
    await readOnly.initialize();
    addTearDown(readOnly.dispose);
    readOnly.setTool(EditorTool.select);
    expect(readOnly.selectAll(), isTrue);
    expect(readOnly.alignSelection(SelectionAlign.left), isFalse);
    expect(readOnly.notice.value, 'workspace_read_only');
    expect(readOnly.canUndo, isFalse);
    expect(readOnly.hasUnsavedChanges, isFalse);
  });

  test('alignSelection uses visual bounds for rotated images', () async {
    const image = ImageElement(
      id: 'img',
      x: 0,
      y: 0,
      w: 100,
      h: 40,
      assetId: 'asset',
      rotation: 90,
    );
    const text = TextElement(
      id: 'txt',
      x: 10,
      y: 10,
      w: 30,
      h: 20,
      markdown: 't',
    );
    final ctx = await _createEditorWithLayers(
      layers: [
        (visible: true, locked: false, elements: const [image, text]),
      ],
    );
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    controller.setTool(EditorTool.select);
    expect(controller.selectAll(), isTrue);
    expect(controller.alignSelection(SelectionAlign.left), isTrue);
    final moved = controller.page!.elementById('img') as ImageElement;
    expect(moved.visualBounds.left, closeTo(10, 1e-9));
    expect((controller.page!.elementById('txt') as TextElement).x, 10);
  });

  test('distributeSelection equalizes gaps and handles overlap/no-op', () async {
    const a = TextElement(id: 'a', x: 0, y: 0, w: 20, h: 10, markdown: 'a');
    const b = TextElement(id: 'b', x: 50, y: 0, w: 20, h: 10, markdown: 'b');
    const c = TextElement(id: 'c', x: 200, y: 0, w: 20, h: 10, markdown: 'c');
    final ctx = await _createEditorWithLayers(
      layers: [
        (visible: true, locked: false, elements: const [a, b, c]),
      ],
    );
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    controller.setTool(EditorTool.select);
    expect(controller.selectAll(), isTrue);
    TextElement byId(String id) =>
        controller.page!.elementById(id) as TextElement;

    expect(controller.distributeSelection(horizontal: true), isTrue);
    expect(byId('a').x, 0);
    expect(byId('c').x, 200);
    expect(byId('b').x, closeTo(100, 1e-9));
    expect(controller.selectedIds, {'a', 'b', 'c'});
    expect(controller.distributeSelection(horizontal: true), isFalse);
    controller.undo();
    expect(byId('b').x, 50);
    expect(controller.distributeSelection(horizontal: true), isTrue);
    controller.undo();

    controller.clearSelection();
    expect(controller.selectAt(const Offset(10, 5)), isTrue);
    final canUndoBefore = controller.canUndo;
    expect(controller.distributeSelection(horizontal: true), isFalse);
    expect(controller.canUndo, canUndoBefore);

    // Vertical with overlapping items produces equal negative gaps.
    const va = TextElement(id: 'a', x: 0, y: 0, w: 10, h: 20, markdown: 'a');
    const vb = TextElement(id: 'b', x: 0, y: 10, w: 10, h: 20, markdown: 'b');
    const vc = TextElement(id: 'c', x: 0, y: 20, w: 10, h: 20, markdown: 'c');
    const vd = TextElement(id: 'd', x: 0, y: 50, w: 10, h: 20, markdown: 'd');
    final vertical = await _createEditorWithLayers(
      layers: [
        (visible: true, locked: false, elements: const [va, vb, vc, vd]),
      ],
    );
    addTearDown(() async {
      vertical.controller.dispose();
      await vertical.harness.dispose();
    });
    final verticalController = vertical.controller;
    verticalController.setTool(EditorTool.select);
    expect(verticalController.selectAll(), isTrue);
    expect(
      verticalController.distributeSelection(horizontal: false),
      isTrue,
    );
    TextElement vById(String id) =>
        verticalController.page!.elementById(id) as TextElement;
    expect(vById('a').y, 0);
    expect(vById('d').y, 50);
    expect(vById('b').y, closeTo(50 / 3, 1e-6));
    expect(vById('c').y, closeTo(100 / 3, 1e-6));
    final gap1 = vById('b').bounds.top - vById('a').bounds.bottom;
    final gap2 = vById('c').bounds.top - vById('b').bounds.bottom;
    final gap3 = vById('d').bounds.top - vById('c').bounds.bottom;
    expect(gap1, closeTo(-10 / 3, 1e-6));
    expect(gap2, closeTo(-10 / 3, 1e-6));
    expect(gap3, closeTo(-10 / 3, 1e-6));

    final readOnly = EditorController(
      repository: vertical.repository,
      opened: vertical.repository.openDocument(vertical.docId),
      readOnly: true,
    );
    await readOnly.initialize();
    addTearDown(readOnly.dispose);
    expect(readOnly.selectAll(), isTrue);
    expect(readOnly.distributeSelection(horizontal: true), isFalse);
    expect(readOnly.notice.value, 'workspace_read_only');
    expect(readOnly.canUndo, isFalse);
  });

  test('bringSelectionToFront and sendSelectionToBack reorder within layers', () async {
    const a = TextElement(id: 'a', x: 0, y: 0, w: 20, h: 20, markdown: 'a');
    const b = TextElement(id: 'b', x: 0, y: 100, w: 20, h: 20, markdown: 'b');
    const c = TextElement(id: 'c', x: 0, y: 200, w: 20, h: 20, markdown: 'c');
    const d = TextElement(id: 'd', x: 100, y: 0, w: 20, h: 20, markdown: 'd');
    const e = TextElement(id: 'e', x: 100, y: 100, w: 20, h: 20, markdown: 'e');
    final ctx = await _createEditorWithLayers(
      layers: [
        (visible: true, locked: false, elements: const [a, b, c]),
        (visible: true, locked: false, elements: const [d, e]),
      ],
    );
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    controller.setTool(EditorTool.select);
    controller.setAdditiveSelection(true);
    expect(controller.selectAt(const Offset(10, 110), additive: true), isTrue);
    expect(controller.selectAt(const Offset(110, 10), additive: true), isTrue);
    expect(controller.selectedIds, {'b', 'd'});

    expect(controller.bringSelectionToFront(), isTrue);
    List<String> ids(PageLayer layer) =>
        [for (final element in layer.elements) element.id];
    expect(ids(controller.page!.layers[0]), ['a', 'c', 'b']);
    expect(ids(controller.page!.layers[1]), ['e', 'd']);
    expect(controller.selectedIds, {'b', 'd'});
    expect(await controller.flush(), isTrue);
    final saved = ctx.repository.getPage(ctx.docId, pageId: ctx.pageId);
    expect(ids(saved.layers[0]), ['a', 'c', 'b']);
    expect(ids(saved.layers[1]), ['e', 'd']);
    expect(controller.bringSelectionToFront(), isFalse);

    controller.undo();
    expect(ids(controller.page!.layers[0]), ['a', 'b', 'c']);
    expect(ids(controller.page!.layers[1]), ['d', 'e']);
    expect(controller.selectedIds, {'b', 'd'});
    expect(controller.sendSelectionToBack(), isTrue);
    expect(ids(controller.page!.layers[0]), ['b', 'a', 'c']);
    expect(ids(controller.page!.layers[1]), ['d', 'e']);
    expect(controller.sendSelectionToBack(), isFalse);
    controller.undo();

    controller.clearSelection();
    controller.setAdditiveSelection(true);
    expect(controller.selectAt(const Offset(10, 10), additive: true), isTrue);
    expect(controller.selectAt(const Offset(10, 210), additive: true), isTrue);
    expect(controller.selectedIds, {'a', 'c'});
    expect(controller.bringSelectionToFront(), isTrue);
    expect(ids(controller.page!.layers[0]), ['b', 'a', 'c']);

    final readOnly = EditorController(
      repository: ctx.repository,
      opened: ctx.repository.openDocument(ctx.docId),
      readOnly: true,
    );
    await readOnly.initialize();
    addTearDown(readOnly.dispose);
    readOnly.setTool(EditorTool.select);
    expect(readOnly.selectAll(), isTrue);
    expect(readOnly.sendSelectionToBack(), isFalse);
    expect(readOnly.notice.value, 'workspace_read_only');
    expect(readOnly.canUndo, isFalse);
  });

  test('book source annotations support z-order arrange', () async {
    final book = await _importBookEditor();
    addTearDown(() async {
      book.controller.dispose();
      await book.harness.dispose();
    });
    final controller = book.controller;
    expect(controller.isBookSourcePage, isTrue);
    controller.setTool(EditorTool.pen);
    controller.addStroke(const [Offset(10, 10), Offset(60, 10)], const [1, 1], false);
    controller.addStroke(const [Offset(10, 40), Offset(60, 40)], const [1, 1], false);
    final firstId = controller.page!.layers.first.elements.first.id;
    controller.setTool(EditorTool.select);
    controller.setAdditiveSelection(true);
    expect(controller.selectAt(const Offset(35, 10), additive: true), isTrue);
    expect(controller.selectedIds, {firstId});
    expect(controller.bringSelectionToFront(), isTrue);
    final ids = [
      for (final element in controller.page!.layers.first.elements) element.id,
    ];
    expect(ids.last, firstId);
  });

  test('page background updates summary, persists, undoes and guards sources', () async {
    final ctx = await _createEditor(background: PageBackground.ruled);
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    expect(controller.canChangePageBackground, isTrue);
    expect(controller.page!.background, PageBackground.ruled);
    expect(controller.currentSummary.background, PageBackground.ruled);
    expect(controller.setPageBackground(PageBackground.ruled), isFalse);
    expect(controller.hasUnsavedChanges, isFalse);

    controller.addTextBox('select me', center: Offset.zero, infinite: false);
    final textId = controller.page!.layers.first.elements.single.id;
    expect(controller.setPageBackground(PageBackground.grid), isTrue);
    expect(controller.page!.background, PageBackground.grid);
    expect(controller.currentSummary.background, PageBackground.grid);
    expect(controller.selectedIds, {textId});
    expect(controller.hasUnsavedChanges, isTrue);
    expect(await controller.flush(), isTrue);
    expect(
      ctx.repository.getPage(ctx.docId, pageId: ctx.pageId).background,
      PageBackground.grid,
    );
    expect(
      ctx.repository.openDocument(ctx.docId).pages.first.background,
      PageBackground.grid,
    );

    controller.undo();
    expect(controller.page!.background, PageBackground.ruled);
    expect(controller.currentSummary.background, PageBackground.ruled);
    expect(await controller.flush(), isTrue);
    expect(
      ctx.repository.getPage(ctx.docId, pageId: ctx.pageId).background,
      PageBackground.ruled,
    );
    controller.redo();
    expect(controller.page!.background, PageBackground.grid);
    expect(controller.currentSummary.background, PageBackground.grid);
    expect(await controller.flush(), isTrue);

    expect(controller.setPageBackground(PageBackground.grid), isFalse);
    expect(controller.addPageAfterCurrent(), isTrue);
    expect(controller.page!.background, PageBackground.ruled);

    final infinite = await _createEditor(kind: DocumentKind.infinite);
    addTearDown(() async {
      infinite.controller.dispose();
      await infinite.harness.dispose();
    });
    expect(infinite.controller.canChangePageBackground, isTrue);
    expect(
      infinite.controller.setPageBackground(PageBackground.dotted),
      isTrue,
    );
    expect(infinite.controller.page!.background, PageBackground.dotted);
    expect(await infinite.controller.flush(), isTrue);
    expect(
      infinite.repository
          .getPage(infinite.docId, pageId: infinite.pageId)
          .background,
      PageBackground.dotted,
    );

    final book = await _importBookEditor();
    addTearDown(() async {
      book.controller.dispose();
      await book.harness.dispose();
    });
    final bookController = book.controller;
    expect(bookController.canChangePageBackground, isFalse);
    expect(bookController.setPageBackground(PageBackground.grid), isFalse);
    expect(bookController.notice.value, 'book_source_immutable');
    expect(bookController.page!.background, PageBackground.blank);
    expect(bookController.hasUnsavedChanges, isFalse);
    expect(bookController.canUndo, isFalse);
    expect(bookController.addPageAfterCurrent(), isTrue);
    expect(bookController.canChangePageBackground, isTrue);
    expect(
      bookController.setPageBackground(PageBackground.dotted),
      isTrue,
    );
    expect(bookController.page!.background, PageBackground.dotted);
    expect(await bookController.flush(), isTrue);
    expect(
      book.repository.getPage(book.docId, pageId: bookController.page!.id).background,
      PageBackground.dotted,
    );

    final readOnly = EditorController(
      repository: ctx.repository,
      opened: ctx.repository.openDocument(ctx.docId),
      readOnly: true,
    );
    await readOnly.initialize();
    addTearDown(readOnly.dispose);
    expect(readOnly.canChangePageBackground, isFalse);
    expect(readOnly.setPageBackground(PageBackground.grid), isFalse);
    expect(readOnly.notice.value, 'workspace_read_only');
    expect(readOnly.page!.background, PageBackground.grid);
    expect(readOnly.hasUnsavedChanges, isFalse);
    expect(readOnly.canUndo, isFalse);

    bookController.dispose();
    expect(bookController.canChangePageBackground, isFalse);
    expect(bookController.setPageBackground(PageBackground.blank), isFalse);
  });

  test('page edits and structure selectively invalidate thumbnails', () async {
    final ctx = await _createEditor();
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    expect(controller.addPageAfterCurrent(), isTrue);
    expect(await controller.flush(), isTrue);
    final pageAId = controller.pages[0].id;
    final pageBId = controller.pages[1].id;
    final summaryA = controller.pages[0];
    final summaryB = controller.pages[1];
    expect(await controller.thumbnailFor(summaryA), isNotNull);
    expect(await controller.thumbnailFor(summaryB), isNotNull);
    expect(controller.debugThumbnails.containsKey(pageAId), isTrue);
    expect(controller.debugThumbnails.containsKey(pageBId), isTrue);
    expect(controller.debugThumbnails.length, 2);

    expect(await controller.goToPage(0), isTrue);
    controller.addStroke(
      const [Offset(20, 20), Offset(200, 200)],
      const [1, 1],
      false,
    );
    expect(controller.debugThumbnails.containsKey(pageAId), isFalse);
    expect(controller.debugThumbnails.containsKey(pageBId), isTrue);
    expect(controller.debugThumbnails.length, 1);
    expect(await controller.thumbnailFor(summaryA), isNotNull);
    expect(controller.debugThumbnails.containsKey(pageAId), isTrue);
    expect(controller.debugThumbnails.containsKey(pageBId), isTrue);

    controller.undo();
    expect(controller.debugThumbnails.containsKey(pageAId), isFalse);
    expect(controller.debugThumbnails.containsKey(pageBId), isTrue);
    expect(await controller.thumbnailFor(summaryA), isNotNull);
    controller.redo();
    expect(controller.debugThumbnails.containsKey(pageAId), isFalse);
    expect(controller.debugThumbnails.containsKey(pageBId), isTrue);
    expect(await controller.thumbnailFor(summaryA), isNotNull);
    expect(controller.debugThumbnails.containsKey(pageAId), isTrue);

    final keysBeforeAdd = controller.debugThumbnails.keys.toSet();
    expect(controller.addPageAfterCurrent(), isTrue);
    final addedId = controller.page!.id;
    expect(controller.debugThumbnails.containsKey(addedId), isFalse);
    expect(controller.debugThumbnails.keys.toSet(), keysBeforeAdd);
    expect(controller.debugThumbnails.containsKey(pageAId), isTrue);
    expect(controller.debugThumbnails.containsKey(pageBId), isTrue);

    controller.undo();
    expect(controller.debugThumbnails.containsKey(addedId), isFalse);
    expect(controller.debugThumbnails.containsKey(pageAId), isTrue);
    expect(controller.debugThumbnails.containsKey(pageBId), isTrue);

    final currentSummary = controller.pages[controller.pageIndex];
    final currentId = currentSummary.id;
    final otherId = controller.pages.firstWhere((p) => p.id != currentId).id;
    expect(await controller.thumbnailFor(currentSummary), isNotNull);
    expect(controller.debugThumbnails.containsKey(currentId), isTrue);
    expect(controller.debugThumbnails.containsKey(otherId), isTrue);
    expect(controller.deleteCurrentPage(), isTrue);
    expect(controller.debugThumbnails.containsKey(currentId), isFalse);
    expect(controller.debugThumbnails.containsKey(otherId), isTrue);
    controller.undo();
    expect(controller.debugThumbnails.containsKey(currentId), isFalse);
    expect(controller.debugThumbnails.containsKey(otherId), isTrue);

    // A stale in-flight thumbnail completion cannot repopulate the cache.
    final started = Completer<void>();
    final gate = Completer<void>();
    final stale = controller.debugThumbnails.load(currentId, () async {
      if (!started.isCompleted) started.complete();
      await gate.future;
      return Uint8List.fromList([1, 2, 3]);
    });
    await started.future;
    controller.addStroke(
      const [Offset(30, 30), Offset(90, 120)],
      const [1, 1],
      false,
    );
    gate.complete();
    expect(await stale, isNull);
    expect(controller.debugThumbnails.containsKey(currentId), isFalse);
  });

  test('openAsset extracts asynchronously with unique safe paths and propagates errors', () async {
    final harness = await _createHarness();
    addTearDown(harness.dispose);
    final repo = _OpenAssetRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final created = repo.createDocument(
      title: 'Open',
      kind: DocumentKind.paged,
    );
    final controller = EditorController(
      repository: repo,
      opened: created,
      readOnly: false,
    );
    await controller.initialize();
    addTearDown(controller.dispose);
    repo.handler = (documentId, assetId, targetPath) async {
      throw MeowoException('asset_not_found', 'missing');
    };
    await expectLater(
      controller.openAsset(
        'asset-1',
        'report:final?.pdf',
        mime: 'application/pdf',
      ),
      throwsA(
        isA<MeowoException>().having((e) => e.code, 'code', 'asset_not_found'),
      ),
    );
    await expectLater(
      controller.openAsset(
        'asset-1',
        'report:final?.pdf',
        mime: 'application/pdf',
      ),
      throwsA(isA<MeowoException>()),
    );
    expect(repo.syncCalls, 0);
    expect(repo.requests, hasLength(2));
    final firstPath = repo.requests[0].targetPath;
    final secondPath = repo.requests[1].targetPath;
    expect(firstPath, isNot(secondPath));
    expect(
      firstPath.endsWith('${Platform.pathSeparator}report_final_.pdf'),
      isTrue,
    );
    expect(
      secondPath.endsWith('${Platform.pathSeparator}report_final_.pdf'),
      isTrue,
    );
    final base =
        '${Directory.systemTemp.path}${Platform.pathSeparator}meowo-open'
        '${Platform.pathSeparator}${created.document.id}';
    expect(firstPath.startsWith('$base${Platform.pathSeparator}'), isTrue);
    expect(File(firstPath).parent.existsSync(), isTrue);
    expect(File(secondPath).parent.existsSync(), isTrue);
    expect(
      Directory(firstPath).parent.path,
      isNot(Directory(secondPath).parent.path),
    );
    expect(
      OpenTempRegistry.instance.isProtected(Directory(firstPath).parent.path),
      isTrue,
    );
    expect(
      OpenTempRegistry.instance.isProtected(Directory(secondPath).parent.path),
      isTrue,
    );

    const attachment = AttachmentElement(
      id: 'att',
      x: 0,
      y: 0,
      w: 100,
      h: 40,
      assetId: 'asset-2',
      name: 'notes.txt',
      mime: 'text/plain',
      size: 3,
    );
    await expectLater(
      controller.openAttachment(attachment),
      throwsA(isA<MeowoException>()),
    );
    expect(repo.requests.last.assetId, 'asset-2');
    expect(
      repo.requests.last.targetPath.endsWith('${Platform.pathSeparator}notes.txt'),
      isTrue,
    );

    final readOnly = EditorController(
      repository: repo,
      opened: created,
      readOnly: true,
    );
    await readOnly.initialize();
    addTearDown(readOnly.dispose);
    await expectLater(
      readOnly.openAsset('asset-3', 'ro.txt'),
      throwsA(
        isA<MeowoException>().having((e) => e.code, 'code', 'asset_not_found'),
      ),
    );
    expect(repo.requests.last.assetId, 'asset-3');
    expect(readOnly.notice.value, isNull);

    final requestsBefore = repo.requests.length;
    controller.dispose();
    await controller.openAsset('asset-4', 'late.txt');
    expect(repo.requests.length, requestsBefore);

    final started = Completer<void>();
    final gate = Completer<({String path, int size, String mime})>();
    final controller2 = EditorController(
      repository: repo,
      opened: created,
      readOnly: false,
    );
    await controller2.initialize();
    repo.handler = (documentId, assetId, targetPath) {
      if (!started.isCompleted) started.complete();
      return gate.future;
    };
    final future = controller2.openAsset('asset-5', 'late2.bin');
    await started.future;
    controller2.dispose();
    gate.complete((
      path: repo.requests.last.targetPath,
      size: 1,
      mime: 'application/octet-stream',
    ));
    await future;
  });

  test('recent colors load, move to front, dedupe, cap and persist', () async {
    const c1 = Color(0xFFB3261E);
    const c2 = Color(0xFF2E6B4F);
    const c3 = Color(0xFF275D8C);
    final ctx = await _createProbeEditor(
      recentRaw: encodeRecentColors(const [c1, c2, c1, c3]),
    );
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    final repository = ctx.repository;
    expect(controller.recentColors, const [c1, c2, c3]);
    expect(repository.writesByKey[editorRecentColorsKey], isNull);

    controller.setActiveColor(c2);
    expect(controller.penColor, c2);
    expect(controller.recentColors, const [c2, c1, c3]);
    expect(
      decodeRecentColors(repository.getSetting(editorRecentColorsKey)),
      const [c2, c1, c3],
    );
    expect(repository.writesByKey[editorRecentColorsKey], 1);
    expect(controller.notice.value, isNull);
    expect(controller.hasUnsavedChanges, isFalse);
    expect(controller.saveStatus, SaveStatus.saved);
    expect(controller.canUndo, isFalse);
    expect(controller.tool, EditorTool.pen);

    // Already at the front: no settings write and no state change.
    controller.setActiveColor(c2);
    expect(repository.writesByKey[editorRecentColorsKey], 1);

    final colors = [
      for (var i = 0; i < 10; i++) Color(0xFF100000 + i),
    ];
    for (final color in colors) {
      controller.setActiveColor(color);
    }
    expect(controller.recentColors.length, maxRecentColors);
    expect(controller.recentColors, colors.reversed.take(maxRecentColors).toList());
    expect(
      decodeRecentColors(repository.getSetting(editorRecentColorsKey)),
      controller.recentColors,
    );
    expect(repository.writesByKey[editorRecentColorsKey], 11);
    expect(controller.notice.value, isNull);
    expect(controller.hasUnsavedChanges, isFalse);
    expect(controller.saveStatus, SaveStatus.saved);
  });

  test('recent colors tolerate missing, corrupt and unreadable settings', () async {
    final missing = await _createProbeEditor();
    addTearDown(() async {
      missing.controller.dispose();
      await missing.harness.dispose();
    });
    expect(missing.controller.recentColors, isEmpty);

    final corrupt = await _createProbeEditor(recentRaw: '{not json');
    addTearDown(() async {
      corrupt.controller.dispose();
      await corrupt.harness.dispose();
    });
    expect(corrupt.controller.recentColors, isEmpty);
    corrupt.controller.setActiveColor(const Color(0xFF112233));
    expect(corrupt.controller.recentColors, const [Color(0xFF112233)]);

    final failing = await _createProbeEditor(
      throwGet: true,
      throwingKey: editorRecentColorsKey,
    );
    addTearDown(() async {
      failing.controller.dispose();
      await failing.harness.dispose();
    });
    final controller = failing.controller;
    expect(controller.recentColors, isEmpty);
    expect(controller.loadError, isNull);
    expect(controller.loading, isFalse);
    controller.setActiveColor(const Color(0xFF445566));
    expect(controller.penColor, const Color(0xFF445566));
    expect(controller.recentColors, const [Color(0xFF445566)]);
    expect(failing.repository.writesByKey[editorRecentColorsKey], 1);
    expect(controller.notice.value, isNull);
  });

  test('read-only controllers read recents but never persist color changes', () async {
    const c1 = Color(0xFFB3261E);
    const c2 = Color(0xFF275D8C);
    final ctx = await _createProbeEditor(
      readOnly: true,
      recentRaw: encodeRecentColors(const [c1]),
    );
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    final repository = ctx.repository;
    expect(controller.recentColors, const [c1]);

    controller.setActiveColor(c2);
    expect(controller.penColor, c2);
    expect(controller.recentColors, const [c2, c1]);
    controller.applyBrushPreset(BrushPreset.bold);
    expect(controller.penColor, AppColors.ink);
    expect(controller.penWidth, 5.0);
    expect(controller.tool, EditorTool.pen);
    expect(repository.writesByKey[editorRecentColorsKey], isNull);
    expect(
      repository.getSetting(editorRecentColorsKey),
      encodeRecentColors(const [c1]),
    );
    expect(controller.notice.value, isNull);
  });

  test('recent color persistence failures never affect editing state', () async {
    final ctx = await _createProbeEditor(
      throwSet: true,
      throwingKey: editorRecentColorsKey,
    );
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    final repository = ctx.repository;
    const color = Color(0xFF123456);
    controller.setActiveColor(color);
    expect(controller.penColor, color);
    expect(controller.recentColors, const [color]);
    expect(repository.writesByKey[editorRecentColorsKey], isNull);
    expect(controller.notice.value, isNull);
    expect(controller.hasUnsavedChanges, isFalse);
    expect(controller.saveStatus, SaveStatus.saved);
    expect(controller.saveError, isNull);
    expect(controller.canUndo, isFalse);
    expect(controller.canRedo, isFalse);
    expect(controller.tool, EditorTool.pen);
    expect(controller.meta.brushes.penCurve, BrushSettings.defaultCurve);

    const other = Color(0xFF654321);
    controller.setActiveColor(other);
    expect(controller.recentColors, const [other, color]);
    expect(controller.notice.value, isNull);
    expect(controller.hasUnsavedChanges, isFalse);
    expect(controller.saveStatus, SaveStatus.saved);
    expect(await controller.flush(), isTrue);
    expect(controller.notice.value, isNull);
  });

  test('non-opaque colors never enter recent colors or block persistence', () async {
    const existing = Color(0xFFB3261E);
    const translucent = Color(0x80123456);
    const faint = Color(0x00FFFFFF);
    const opaque = Color(0xFF275D8C);
    final ctx = await _createProbeEditor(
      recentRaw: encodeRecentColors(const [existing]),
    );
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    final repository = ctx.repository;
    expect(controller.recentColors, const [existing]);

    controller.setActiveColor(translucent);
    expect(controller.penColor, translucent);
    expect(controller.recentColors, const [existing]);
    expect(repository.writesByKey[editorRecentColorsKey], isNull);
    expect(
      repository.getSetting(editorRecentColorsKey),
      encodeRecentColors(const [existing]),
    );
    expect(controller.notice.value, isNull);
    expect(controller.hasUnsavedChanges, isFalse);
    expect(controller.saveStatus, SaveStatus.saved);

    controller.setActiveColor(opaque);
    expect(controller.penColor, opaque);
    expect(controller.recentColors, const [opaque, existing]);
    final persisted = repository.getSetting(editorRecentColorsKey);
    expect(decodeRecentColors(persisted), const [opaque, existing]);
    expect(persisted, encodeRecentColors(const [opaque, existing]));
    final json = jsonDecode(persisted!) as Map<String, dynamic>;
    expect(json['colors'], ['#275d8c', '#b3261e']);
    expect(repository.writesByKey[editorRecentColorsKey], 1);

    controller.setActiveColor(faint);
    expect(controller.penColor, faint);
    expect(controller.recentColors, const [opaque, existing]);
    expect(repository.writesByKey[editorRecentColorsKey], 1);
    expect(repository.getSetting(editorRecentColorsKey), persisted);
    expect(controller.notice.value, isNull);
    expect(controller.hasUnsavedChanges, isFalse);
    expect(controller.saveStatus, SaveStatus.saved);
  });

  test('brush presets adjust the active slot without changing tool or history', () async {
    final ctx = await _createProbeEditor();
    addTearDown(() async {
      ctx.controller.dispose();
      await ctx.harness.dispose();
    });
    final controller = ctx.controller;
    final repository = ctx.repository;
    final curveBefore = controller.meta.brushes.penCurve;
    controller.setActiveColor(const Color(0xFF123456));
    final writesBefore = repository.writesByKey[editorRecentColorsKey];
    expect(writesBefore, 1);

    for (final preset in penBrushPresets) {
      controller.applyBrushPreset(preset);
      expect(controller.tool, EditorTool.pen);
      expect(controller.penColor, preset.color);
      expect(controller.penWidth, preset.width);
      expect(controller.activeColor, preset.color);
      expect(controller.activeWidth, preset.width);
      expect(controller.highlighterColor, AppColors.highlighterPalette.first);
      expect(controller.highlighterWidth, 14.0);
      expect(controller.notice.value, isNull);
      expect(controller.hasUnsavedChanges, isFalse);
      expect(controller.saveStatus, SaveStatus.saved);
      expect(controller.canUndo, isFalse);
      expect(controller.meta.brushes.penCurve, curveBefore);
      expect(repository.writesByKey[editorRecentColorsKey], writesBefore);
    }
    expect(controller.penColor, AppColors.ink);
    expect(controller.penWidth, 5.0);

    controller.setTool(EditorTool.highlighter);
    const green = Color(0xFF00FF00);
    controller.setActiveColor(green);
    controller.setActiveWidth(20);
    final writesBeforeHighlighter =
        repository.writesByKey[editorRecentColorsKey];
    final penColor = controller.penColor;
    final penWidth = controller.penWidth;
    controller.applyBrushPreset(BrushPreset.highlighter);
    expect(controller.tool, EditorTool.highlighter);
    expect(controller.highlighterColor, AppColors.highlighterPalette.first);
    expect(controller.highlighterWidth, 14.0);
    expect(controller.penColor, penColor);
    expect(controller.penWidth, penWidth);
    expect(repository.writesByKey[editorRecentColorsKey], writesBeforeHighlighter);

    controller.setTool(EditorTool.shape);
    controller.setShapeKind(ShapeKind.rectangle);
    controller.applyBrushPreset(BrushPreset.fine);
    expect(controller.tool, EditorTool.shape);
    expect(controller.shapeKind, ShapeKind.rectangle);
    expect(controller.penColor, AppColors.ink);
    expect(controller.penWidth, 1.5);
    expect(controller.highlighterColor, AppColors.highlighterPalette.first);
    expect(controller.highlighterWidth, 14.0);
    expect(repository.writesByKey[editorRecentColorsKey], writesBeforeHighlighter);
    expect(controller.canUndo, isFalse);
    expect(
      controller.addShape(
        kind: ShapeKind.rectangle,
        start: const Offset(10, 10),
        end: const Offset(60, 50),
      ),
      isTrue,
    );
    final shape = controller.page!.layers.first.elements.single as StrokeElement;
    expect(shape.color, AppColors.ink);
    expect(shape.width, 1.5);
    expect(shape.highlighter, isFalse);
    expect(controller.hasUnsavedChanges, isTrue);
    expect(controller.canUndo, isTrue);
  });
}
