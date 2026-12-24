import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/errors.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/data/save_batch.dart';
import 'package:meowo/features/editor/book_raster.dart';
import 'package:meowo/features/editor/bookmarks_markdown.dart';
import 'package:meowo/features/editor/canvas_view.dart';
import 'package:meowo/features/editor/editor_bars.dart';
import 'package:meowo/features/editor/editor_controller.dart';
import 'package:meowo/features/editor/editor_panels.dart';
import 'package:meowo/features/editor/page_render.dart';
import 'package:meowo/features/editor/reader_scroll_view.dart';
import 'package:meowo/features/editor/reader_ui.dart';
import 'package:meowo/l10n/count_text.dart';
import 'package:meowo/l10n/error_text.dart';
import 'package:meowo/l10n/l10n.dart';

import 'test_helpers.dart';

void _setSurface(WidgetTester tester, Size size, {double textScale = 1.0}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
    tester.platformDispatcher.clearTextScaleFactorTestValue();
  });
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

void _writeOutlinePdf(File file) {
  const content1 = 'BT /F1 24 Tf 40 340 Td (Hello Vector) Tj ET\n';
  const content2 = 'BT /F1 20 Tf 40 340 Td (Page Two) Tj ET\n';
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

void _writeTwoLinePdf(File file) {
  const content =
      'BT /F1 24 Tf 40 360 Td (Hello) Tj 0 -34 Td (World) Tj ET\n';
  _writePdf(file, [
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] '
        '/Resources << /Font << /F1 5 0 R >> >> /Contents 4 0 R >>',
    '<< /Length ${content.length} >>\nstream\n${content}endstream',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
  ]);
}

void _writeDeepOutlinePdf(File file, {int depth = 9}) {
  const content = 'BT /F1 20 Tf 40 340 Td (Deep Page) Tj ET\n';
  final fontObj = 6 + depth;
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R /Outlines 5 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] '
        '/Resources << /Font << /F1 $fontObj 0 R >> >> /Contents 4 0 R >>',
    '<< /Length ${content.length} >>\nstream\n${content}endstream',
    '<< /Type /Outlines /First 6 0 R /Last 6 0 R /Count $depth >>',
  ];
  for (var level = 1; level <= depth; level++) {
    final objNum = 5 + level;
    final parent = level == 1 ? 5 : 4 + level;
    final child = level < depth
        ? ' /First ${objNum + 1} 0 R /Last ${objNum + 1} 0 R /Count ${depth - level}'
        : '';
    objects.add(
      '<< /Title (Level $level) /Parent $parent 0 R$child /Dest [3 0 R /Fit] >>',
    );
  }
  objects.add('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');
  _writePdf(file, objects);
}

class _FailSaveRepository extends MeowoRepository {
  _FailSaveRepository({required super.core, required super.libraryRoot});

  bool failSave = false;

  @override
  int saveDocument(String documentId, SaveBatch batch) {
    if (failSave) {
      throw MeowoException('storage_failed', 'disk full');
    }
    return super.saveDocument(documentId, batch);
  }
}

RenderedRgbaBytes _syntheticRgba() => (
  pixels: Uint8List.fromList(List<int>.filled(16, 220)),
  width: 2,
  height: 2,
  stride: 8,
);

class _ControlledVectorRepository extends MeowoRepository {
  _ControlledVectorRepository({required super.core, required super.libraryRoot});

  Completer<RenderedRgbaBytes?>? rasterCompleter;

  @override
  Future<RenderedRgbaBytes?> renderBookPageRgba(
    String documentId,
    int pageIndex, {
    required double scale,
    int clipX = 0,
    int clipY = 0,
    int clipW = 0,
    int clipH = 0,
  }) {
    final completer = rasterCompleter;
    if (completer != null) return completer.future;
    return Future.value(_syntheticRgba());
  }
}

class _UnavailableSearchRepository extends MeowoRepository {
  _UnavailableSearchRepository({required super.core, required super.libraryRoot});

  @override
  Future<BookReaderInfo> getBookReaderInfo(String documentId) async =>
      BookReaderInfo(
        available: false,
        reason: 'encrypted_pdf',
        pageCount: 2,
      );

  @override
  Future<BookSearchResult> searchBookText(String documentId, String query) async {
    throw MeowoException('vector_unavailable', 'Book has no stored searchable text');
  }
}

/// Simulates a locked encrypted book whose stored text was indexed at import
/// time: `getBookReaderInfo` reports unavailable (`encrypted_pdf`) and
/// `searchBookText` queries native `stored_text` mode (empty quads).
class _LockedStoredTextRepository extends MeowoRepository {
  _LockedStoredTextRepository({required super.core, required super.libraryRoot});

  @override
  Future<BookReaderInfo> getBookReaderInfo(String documentId) async =>
      BookReaderInfo(
        available: false,
        reason: 'encrypted_pdf',
        pageCount: 2,
      );

  @override
  Future<BookSearchResult> searchBookText(String documentId, String query) async {
    final raw = core.call('search_book_text', {
      'documentId': documentId,
      'query': query,
      'mode': 'stored_text',
    });
    return BookSearchResult.fromJson(raw);
  }
}

class _SaveCountingRepository extends MeowoRepository {
  _SaveCountingRepository({required super.core, required super.libraryRoot});

  int saveCalls = 0;

  @override
  int saveDocument(String documentId, SaveBatch batch) {
    saveCalls++;
    return super.saveDocument(documentId, batch);
  }
}

class _FailingPageRepository extends MeowoRepository {
  _FailingPageRepository({required super.core, required super.libraryRoot});

  final Set<String> failingPageIds = {};

  @override
  PageModel getPage(String documentId, {String? pageId, int? pageIndex}) {
    if (pageId != null && failingPageIds.contains(pageId)) {
      throw MeowoException('invalid_document_format', 'Corrupt page');
    }
    return super.getPage(documentId, pageId: pageId, pageIndex: pageIndex);
  }
}

class _FailingVectorRepository extends MeowoRepository {
  _FailingVectorRepository({required super.core, required super.libraryRoot});

  @override
  Future<RenderedRgbaBytes?> renderBookPageRgba(
    String documentId,
    int pageIndex, {
    required double scale,
    int clipX = 0,
    int clipY = 0,
    int clipW = 0,
    int clipH = 0,
  }) async {
    throw MeowoException('storage_failed', 'raster render failed');
  }
}

class _ScrollTestRepository extends MeowoRepository {
  _ScrollTestRepository({required super.core, required super.libraryRoot});

  int saveCalls = 0;
  BookSearchResult? searchResult;
  final List<int> rgbaRequests = [];

  @override
  int saveDocument(String documentId, SaveBatch batch) {
    saveCalls++;
    return super.saveDocument(documentId, batch);
  }

  @override
  Future<RenderedRgbaBytes?> renderBookPageRgba(
    String documentId,
    int pageIndex, {
    required double scale,
    int clipX = 0,
    int clipY = 0,
    int clipW = 0,
    int clipH = 0,
  }) async {
    rgbaRequests.add(pageIndex);
    return _syntheticRgba();
  }

  @override
  Future<BookSearchResult> searchBookText(
    String documentId,
    String query,
  ) async {
    final synthetic = searchResult;
    if (synthetic != null) return synthetic;
    return super.searchBookText(documentId, query);
  }
}

class _SearchTestRepository extends _ScrollTestRepository {
  _SearchTestRepository({required super.core, required super.libraryRoot});

  bool failSave = false;
  int setSettingCalls = 0;
  Completer<BookSearchResult>? searchCompleter;
  Object? searchError;
  final Set<String> failingPageIds = {};

  @override
  int saveDocument(String documentId, SaveBatch batch) {
    if (failSave) {
      throw MeowoException('storage_failed', 'disk full');
    }
    return super.saveDocument(documentId, batch);
  }

  @override
  void setSetting(String key, String? value) {
    setSettingCalls++;
    super.setSetting(key, value);
  }

  @override
  PageModel getPage(String documentId, {String? pageId, int? pageIndex}) {
    if (pageId != null && failingPageIds.contains(pageId)) {
      throw MeowoException('invalid_document_format', 'Corrupt page');
    }
    return super.getPage(documentId, pageId: pageId, pageIndex: pageIndex);
  }

  @override
  Future<BookSearchResult> searchBookText(
    String documentId,
    String query,
  ) async {
    final completer = searchCompleter;
    if (completer != null) return completer.future;
    final error = searchError;
    if (error != null) throw error;
    return super.searchBookText(documentId, query);
  }
}

class _PageLabelsRepository extends _ScrollTestRepository {
  _PageLabelsRepository({required super.core, required super.libraryRoot});

  int readerInfoCalls = 0;
  int setSettingCalls = 0;
  BookReaderInfo? readerInfo;
  Completer<BookReaderInfo>? readerInfoCompleter;
  bool failReaderInfo = false;

  @override
  Future<BookReaderInfo> getBookReaderInfo(String documentId) async {
    readerInfoCalls++;
    if (failReaderInfo) {
      throw MeowoException('source_open_failed', 'reader info failed');
    }
    final pending = readerInfoCompleter;
    if (pending != null) return pending.future;
    final configured = readerInfo;
    if (configured != null) return configured;
    return super.getBookReaderInfo(documentId);
  }

  @override
  void setSetting(String key, String? value) {
    setSettingCalls++;
    super.setSetting(key, value);
  }
}

class _DelayedTextRepository extends _ScrollTestRepository {
  _DelayedTextRepository({required super.core, required super.libraryRoot});

  final Map<int, Completer<BookPageReaderBatch>> _held = {};

  void hold(int index) {
    _held[index] = Completer<BookPageReaderBatch>();
  }

  bool isHeld(int index) => _held.containsKey(index);

  void completeHeld(int index, BookPageReaderBatch batch) {
    _held.remove(index)!.complete(batch);
  }

  @override
  Future<BookPageReaderBatch> getBookPageReaderData(
    String documentId,
    List<int> pageIndexes,
  ) {
    if (pageIndexes.length == 1) {
      final held = _held[pageIndexes.single];
      if (held != null) return held.future;
    }
    return super.getBookPageReaderData(documentId, pageIndexes);
  }
}

class _PendingCurrentLinesRepository extends _ScrollTestRepository {
  _PendingCurrentLinesRepository({
    required super.core,
    required super.libraryRoot,
  });

  final Completer<BookPageReaderBatch> pending =
      Completer<BookPageReaderBatch>();
  bool holdCurrentBatch = true;
  int readerDataRequests = 0;

  @override
  Future<BookPageReaderBatch> getBookPageReaderData(
    String documentId,
    List<int> pageIndexes,
  ) {
    readerDataRequests++;
    if (holdCurrentBatch && pageIndexes.contains(0)) {
      holdCurrentBatch = false;
      return pending.future;
    }
    return super.getBookPageReaderData(documentId, pageIndexes);
  }
}

PageTextLine _singleCharLine(
  String character, {
  double left = 50,
  double top = 50,
  double size = 20,
}) {
  return PageTextLine(
    text: character,
    bbox: Rect.fromLTWH(left, top, size, size),
    fontSize: 16,
    chars: [
      PageTextChar(
        c: character,
        quad: _axisQuad(left, top, left + size, top + size),
      ),
    ],
  );
}

void _writeSelectionPdf(
  File file, {
  int count = 2,
  double width = 300,
  double height = 400,
}) {
  final fontObj = 3 + count * 2;
  final kids = [for (var i = 0; i < count; i++) '${3 + i * 2} 0 R'].join(' ');
  final top = height - 60;
  final content =
      'BT /F1 20 Tf 40 ${top.toStringAsFixed(1)} Td (Alpha Beta) Tj '
      '0 -30 Td (Gamma Delta) Tj 0 -30 Td (Alpha End) Tj ET\n';
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [$kids] /Count $count >>',
  ];
  for (var i = 0; i < count; i++) {
    objects.add(
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${width.toInt()} ${height.toInt()}] '
      '/Resources << /Font << /F1 $fontObj 0 R >> >> /Contents ${4 + i * 2} 0 R >>',
    );
    objects.add('<< /Length ${content.length} >>\nstream\n${content}endstream');
  }
  objects.add('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');
  _writePdf(file, objects);
}

void _writeBoundaryPdf(File file, {int count = 3}) {
  final fontObj = 3 + count * 2;
  final kids = [for (var i = 0; i < count; i++) '${3 + i * 2} 0 R'].join(' ');
  const content =
      'BT /F1 20 Tf 40 15 Td (Alpha Beta) Tj ET\n';
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [$kids] /Count $count >>',
  ];
  for (var i = 0; i < count; i++) {
    objects.add(
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] '
      '/Resources << /Font << /F1 $fontObj 0 R >> >> /Contents ${4 + i * 2} 0 R >>',
    );
    objects.add('<< /Length ${content.length} >>\nstream\n${content}endstream');
  }
  objects.add('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');
  _writePdf(file, objects);
}

TextQuad _axisQuad(double left, double top, double right, double bottom) =>
    TextQuad(
      ul: Offset(left, top),
      ur: Offset(right, top),
      ll: Offset(left, bottom),
      lr: Offset(right, bottom),
    );

void _writeManyPagePdf(
  File file,
  int count, {
  double width = 300,
  double height = 400,
}) {
  final fontObj = 3 + count * 2;
  final kids = [for (var i = 0; i < count; i++) '${3 + i * 2} 0 R'].join(' ');
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [$kids] /Count $count >>',
  ];
  for (var i = 0; i < count; i++) {
    final content =
        'BT /F1 20 Tf 40 ${height - 60} Td (Page ${i + 1} text) Tj ET\n';
    objects.add(
      '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 ${width.toInt()} ${height.toInt()}] '
      '/Resources << /Font << /F1 $fontObj 0 R >> >> /Contents ${4 + i * 2} 0 R >>',
    );
    objects.add('<< /Length ${content.length} >>\nstream\n${content}endstream');
  }
  objects.add('<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>');
  _writePdf(file, objects);
}

Future<EditorController> _openBookWithRepository(
  WidgetTester tester,
  TestHarness harness,
  MeowoRepository repository, {
  void Function(File file)? writer,
  bool loadReader = true,
  bool encrypted = false,
}) async {
  final workspace = WorkspaceController(repository: repository);
  addTearDown(workspace.dispose);
  final controller = (await tester.runAsync(() async {
    await workspace.initialize();
    final file = File(
      '${harness.dir.path}/book-${DateTime.now().microsecondsSinceEpoch}.pdf',
    );
    if (encrypted) {
      File('test/fixtures/encrypted.pdf').copySync(file.path);
    } else {
      (writer ?? writeTestPdf)(file);
    }
    final imported = await repository.importBook(
      file.path,
      password: encrypted ? 'secret' : '',
    );
    await workspace.refresh();
    await workspace.openDocument(imported.id);
    final active = workspace.activeTab!;
    if (loadReader) {
      await active.loadReaderInfo();
      await active.loadCurrentPageReaderData();
    }
    return active;
  }))!;
  await tester.pumpWidget(MeowoApp(workspace: workspace));
  await tester.pumpAndSettle();
  return controller;
}

Future<void> _enableScrollLayout(WidgetTester tester) async {
  await tester.tap(find.byKey(const ValueKey('reader-more')));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(const ValueKey('reader-layout-scroll')));
  await tester.pumpAndSettle();
}

Future<void> _openReaderBookmarks(WidgetTester tester) async {
  final tabFinder = find.byKey(const ValueKey('nav-tab-bookmarks'));
  if (tabFinder.evaluate().isEmpty) {
    await tester.tap(find.byKey(const ValueKey('reader-outline')));
    await tester.pumpAndSettle();
  }
  await tester.tap(tabFinder);
  await tester.pumpAndSettle();
}

Finder _bookmarksPanelFinder() {
  final embedded = find.byKey(const ValueKey('bookmarks-sheet-embedded'));
  return embedded.evaluate().isNotEmpty
      ? embedded
      : find.byKey(const ValueKey('bookmarks-sheet'));
}

ReaderScrollViewState _scrollState(WidgetTester tester) =>
    tester.state<ReaderScrollViewState>(find.byType(ReaderScrollView));

Offset _scrollGapPointBelow(
  WidgetTester tester,
  EditorController controller,
  ReaderScrollViewState state,
  int pageIndex,
) {
  final tile = find.byKey(
    ValueKey('reader-page-${controller.documentId}-${controller.pages[pageIndex].id}'),
  );
  final metrics = state.debugMetrics!;
  return tester.getTopLeft(tile) +
      Offset(
        metrics.pageLeft + metrics.pageWidth / 2,
        metrics.extentFor(pageIndex) + metrics.pageGap / 2,
      );
}

CustomPainter _scrollOverlayPainter(
  WidgetTester tester,
  EditorController controller,
  int pageIndex,
) {
  final paint = tester.widget<CustomPaint>(
    find.byKey(
      ValueKey(
        'reader-page-overlay-${controller.documentId}-${controller.pages[pageIndex].id}',
      ),
    ),
  );
  return paint.painter!;
}

Offset _scrollPageToGlobal(
  WidgetTester tester,
  EditorController controller,
  int index,
  Offset pagePoint,
) {
  final state = _scrollState(tester);
  final metrics = state.debugMetrics!;
  final tile = find.byKey(
    ValueKey('reader-page-${controller.documentId}-${controller.pages[index].id}'),
  );
  final tileTopLeft = tester.getTopLeft(tile);
  final scale = metrics.scaleFor(index);
  return tileTopLeft +
      Offset(
        metrics.pageLeft + pagePoint.dx * scale,
        pagePoint.dy * scale,
      );
}

Future<EditorController> _openTestBook(
  WidgetTester tester,
  TestHarness harness, {
  bool outline = false,
  bool encryptedFixture = false,
  void Function(File file)? writer,
}) async {
  WorkspaceController activeWorkspace = harness.workspace;
  final controller = (await tester.runAsync(() async {
    final file = File(
      '${harness.dir.path}/book-${DateTime.now().microsecondsSinceEpoch}.pdf',
    );
    if (writer != null) {
      writer(file);
    } else if (outline) {
      _writeOutlinePdf(file);
    } else {
      writeTestPdf(file);
    }
    final imported = await harness.repository.importBook(file.path);
    var status = await harness.repository.getBookIndexStatus(imported.id);
    while (!status.done) {
      status = await harness.repository.indexBookPagesStep(
        imported.id,
        batchSize: 16,
      );
    }
    if (encryptedFixture) {
      final lockedRepo = _LockedStoredTextRepository(
        core: harness.core,
        libraryRoot: harness.dir.path,
      );
      activeWorkspace = WorkspaceController(repository: lockedRepo);
      addTearDown(() {
        activeWorkspace.dispose();
        lockedRepo.dispose();
      });
      await activeWorkspace.initialize();
    } else {
      await activeWorkspace.refresh();
    }
    await activeWorkspace.openDocument(imported.id);
    final active = activeWorkspace.activeTab!;
    await active.loadReaderInfo();
    await active.loadCurrentPageReaderData();
    return active;
  }))!;
  await tester.pumpWidget(MeowoApp(workspace: activeWorkspace));
  await tester.pumpAndSettle();
  return controller;
}

Future<({MeowoCore core, WorkspaceController workspace, EditorController controller})>
_openReadOnlyCopy(WidgetTester tester, TestHarness harness, String docId) async {
  final result = await tester.runAsync(() async {
    final core = await MeowoCore.open(harness.dir.path);
    final repo = MeowoRepository(core: core, libraryRoot: harness.dir.path);
    final workspace = WorkspaceController(repository: repo);
    await workspace.initialize();
    await workspace.openDocument(docId);
    final controller = workspace.activeTab!;
    await controller.loadReaderInfo();
    await controller.loadCurrentPageReaderData();
    return (core: core, workspace: workspace, controller: controller);
  });
  return result!;
}

Future<({
  MeowoCore core,
  _SearchTestRepository repository,
  WorkspaceController workspace,
  EditorController controller,
})>
_openReadOnlySearchBook(
  WidgetTester tester,
  TestHarness harness,
  String docId,
) async {
  final result = await tester.runAsync(() async {
    final core = await MeowoCore.open(harness.dir.path);
    final repo = _SearchTestRepository(
      core: core,
      libraryRoot: harness.dir.path,
    );
    final workspace = WorkspaceController(repository: repo);
    await workspace.initialize();
    await workspace.openDocument(docId);
    final controller = workspace.activeTab!;
    await controller.loadReaderInfo();
    await controller.loadCurrentPageReaderData();
    return (
      core: core,
      repository: repo,
      workspace: workspace,
      controller: controller,
    );
  });
  return result!;
}

String _bookmarksMarkdownFor(
  EditorController controller,
  AppLocalizations l10n,
) {
  return bookmarksMarkdown(
    title: controller.meta.title,
    pages: controller.pages,
    bookmarks: controller.bookmarks,
    heading: l10n.readerBookmarks,
    untitled: l10n.untitled,
    sourceLabel: l10n.sourcePageLabel,
    noteLabel: l10n.notePageLabel,
    pageTokenFor: controller.pageLabelOrNumber,
  );
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  final watch = Stopwatch()..start();
  while (!condition() && watch.elapsed < timeout) {
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 15)));
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(condition(), isTrue, reason: 'condition was not reached before timeout');
  await tester.pump();
}

List<String> _mockClipboard(WidgetTester tester, {bool fail = false}) {
  final writes = <String>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
    if (call.method == 'Clipboard.setData') {
      if (fail) {
        throw PlatformException(code: 'clipboard_unavailable', message: 'no clipboard');
      }
      final args = call.arguments;
      if (args is Map && args['text'] is String) {
        writes.add(args['text'] as String);
      }
      return null;
    }
    if (call.method == 'Clipboard.getData') {
      return {'text': writes.isEmpty ? '' : writes.last};
    }
    return null;
  });
  addTearDown(
    () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
  );
  return writes;
}

CustomPainter _canvasPainter(WidgetTester tester) {
  return tester
      .widget<CustomPaint>(find.byKey(const ValueKey('meowo-canvas')))
      .painter!;
}

Offset _pageToGlobal(WidgetTester tester, CanvasViewState state, Offset pagePoint) {
  final canvas = find.byKey(const ValueKey('meowo-canvas'));
  return tester.getTopLeft(canvas) + state.worldToScreen(pagePoint);
}

void main() {
  test('error codes for reader/bookmark failures are localized', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final zh = lookupAppLocalizations(const Locale('zh'));
    expect(errorCodeText(en, 'source_open_failed'), en.errorSourceOpenFailed);
    expect(errorCodeText(en, 'source_unavailable'), en.errorSourceUnavailable);
    expect(errorCodeText(en, 'bookmark_limit_reached'), en.errorBookmarkLimitReached);
    expect(errorCodeText(en, 'invalid_bookmark_label'), en.errorInvalidBookmarkLabel);
    expect(errorCodeText(en, 'bookmark_not_found'), en.errorBookmarkNotFound);
    expect(errorCodeText(en, 'text_layer_too_large'), en.errorTextLayerTooLarge);
    expect(errorCodeText(en, 'page_reader_failed'), en.errorPageReaderFailed);
    expect(errorCodeText(zh, 'bookmark_limit_reached'), zh.errorBookmarkLimitReached);
    expect(errorCodeText(en, 'yet_unknown_code'), en.errorGeneric);
  });

  testWidgets('reader mode hides tabs and edit bars, toggles chrome and turns pages on edge taps', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness);
    final l10n = l10nOf(tester);

    expect(controller.readerMode, isTrue);
    expect(controller.tool, EditorTool.hand);
    // Wide Reader mode retains inline tab control inside ReaderTopChrome.
    expect(find.byKey(const ValueKey('meowo-tabs-bar')), findsOneWidget);
    expect(find.byType(EditorTopBar), findsNothing);
    expect(find.byType(EditorBottomBar), findsNothing);
    expect(find.byKey(const ValueKey('reader-top-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('reader-bottom-bar')), findsOneWidget);
    expect(find.text(l10n.readingProgressFormat(1, 2)), findsOneWidget);

    final canvas = find.byKey(const ValueKey('meowo-canvas'));
    final canvasRect = tester.getRect(canvas);
    await tester.tapAt(canvasRect.center);
    await tester.pumpAndSettle();
    final hiddenPointer = tester
        .widget<IgnorePointer>(
          find
              .ancestor(
                of: find.byKey(const ValueKey('reader-top-bar')),
                matching: find.byType(IgnorePointer),
              )
              .first,
        );
    expect(hiddenPointer.ignoring, isTrue);

    await tester.tapAt(canvasRect.center);
    await tester.pumpAndSettle();
    final visiblePointer = tester
        .widget<IgnorePointer>(
          find
              .ancestor(
                of: find.byKey(const ValueKey('reader-top-bar')),
                matching: find.byType(IgnorePointer),
              )
              .first,
        );
    expect(visiblePointer.ignoring, isFalse);

    await tester.tapAt(Offset(canvasRect.right - 16, canvasRect.center.dy));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 1);
    expect(find.text(l10n.readingProgressFormat(2, 2)), findsOneWidget);

    await tester.tapAt(Offset(canvasRect.left + 16, canvasRect.center.dy));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 0);
  });

  testWidgets('reader hide tabs mid-session and back handling restores chrome before leaving', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness);
    final canvas = find.byKey(const ValueKey('meowo-canvas'));
    await tester.tapAt(tester.getRect(canvas).center);
    await tester.pumpAndSettle();
    // Inline tab bar hides cleanly along with ReaderTopChrome during immersive reading.
    final hiddenTabsPointer = tester.widget<IgnorePointer>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('meowo-tabs-bar')),
            matching: find.byType(IgnorePointer),
          )
          .first,
    );
    expect(hiddenTabsPointer.ignoring, isTrue);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(harness.workspace.activeTab, same(controller));
    final restored = tester.widget<IgnorePointer>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('reader-top-bar')),
            matching: find.byType(IgnorePointer),
          )
          .first,
    );
    expect(restored.ignoring, isFalse);

    controller.setReaderMode(false);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('meowo-tabs-bar')), findsOneWidget);
    expect(find.byType(EditorTopBar), findsOneWidget);
  });

  testWidgets('text selection tool shows distinct bar, copies, handles Ctrl+C and clears', (tester) async {
    _setSurface(tester, const Size(1000, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness);
    final l10n = l10nOf(tester);
    final clipboard = _mockClipboard(tester);

    await tester.tap(find.byKey(const ValueKey('reader-annotate')));
    await tester.pumpAndSettle();
    expect(controller.readerMode, isFalse);
    expect(find.byType(EditorTopBar), findsOneWidget);
    expect(find.byTooltip(l10n.toolTextSelect), findsOneWidget);
    await tester.tap(find.byTooltip(l10n.toolTextSelect));
    await tester.pumpAndSettle();
    expect(controller.tool, EditorTool.textSelect);
    expect(controller.hasSelection, isFalse);

    final state = tester.state<CanvasViewState>(find.byType(CanvasView));
    final firstChar = controller.currentTextLines.first.chars.first;
    await tester.tapAt(_pageToGlobal(tester, state, firstChar.quad.center));
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    expect(controller.selectedText, isNotEmpty);
    expect(find.byKey(const ValueKey('text-selection-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('selection-bar')), findsNothing);
    expect(find.byTooltip(l10n.copy), findsOneWidget);
    expect(find.byTooltip(l10n.clearSelection), findsOneWidget);

    final selected = controller.selectedText;
    await tester.tap(find.byKey(const ValueKey('text-selection-copy')));
    await tester.pumpAndSettle();
    expect(clipboard.last, selected);
    expect(find.text(l10n.copied), findsOneWidget);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(clipboard.length, greaterThanOrEqualTo(2));
    expect(clipboard.last, selected);

    await tester.tap(find.byKey(const ValueKey('text-selection-clear')));
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isFalse);
    expect(find.byKey(const ValueKey('text-selection-bar')), findsNothing);

    // Drag selection across characters and ensure switching tools clears it.
    final line = controller.currentTextLines.first;
    final startPoint = line.chars[0].quad.center;
    final endPoint = line.chars[line.chars.length - 1].quad.center;
    final start = _pageToGlobal(tester, state, startPoint);
    final end = _pageToGlobal(tester, state, endPoint);
    final gesture = await tester.startGesture(start);
    await gesture.moveTo(end);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    expect(controller.selectedText.length, greaterThan(1));
    await tester.tap(find.byTooltip(l10n.toolHand));
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isFalse);
  });

  testWidgets('read-only reader allows selection, copy, search and outline but disables writes', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final docId = (await tester.runAsync(() async {
      final file = File('${harness.dir.path}/ro-book.pdf');
      _writeOutlinePdf(file);
      final imported = await harness.repository.importBook(file.path);
      return imported.id;
    }))!;
    final second = await _openReadOnlyCopy(tester, harness, docId);
    addTearDown(() async {
      second.workspace.dispose();
      second.core.close();
    });
    await tester.pumpWidget(MeowoApp(workspace: second.workspace));
    await tester.pumpAndSettle();
    final controller = second.controller;
    final l10n = l10nOf(tester);
    expect(controller.readOnly, isTrue);
    expect(controller.readerMode, isTrue);
    final bookmarkButton = tester.widget<IconButton>(
      find.byKey(const ValueKey('reader-bookmark')),
    );
    expect(bookmarkButton.onPressed, isNull);
    expect(controller.toggleBookmark(controller.page!.id), 'workspace_read_only');

    final clipboard = _mockClipboard(tester);
    await tester.tap(find.byKey(const ValueKey('reader-annotate')));
    await tester.pumpAndSettle();
    expect(controller.readerMode, isFalse);
    expect(find.byTooltip(l10n.readerTools), findsNothing);
    expect(find.byType(EditorBottomBar), findsOneWidget);
    await tester.tap(find.byTooltip(l10n.toolTextSelect));
    await tester.pumpAndSettle();
    expect(controller.tool, EditorTool.textSelect);
    controller.beginTextSelection(controller.currentTextLines.first.chars.first.quad.center);
    await tester.pump();
    expect(controller.hasTextSelection, isTrue);
    await tester.tap(find.byKey(const ValueKey('text-selection-copy')));
    await tester.pumpAndSettle();
    expect(clipboard, isNotEmpty);
    expect(clipboard.last, controller.selectedText);
    controller.clearTextSelection();
    await tester.pumpAndSettle();

    controller.setReaderMode(true);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reader-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('book-search-field')), 'Hello');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _pumpUntil(tester, () => controller.bookSearchStatus == BookSearchStatus.ready);
    expect(find.byKey(const ValueKey('search-match-0')), findsOneWidget);
    controller.clearBookSearch();
    Navigator.of(tester.element(find.byKey(const ValueKey('book-search-sheet')))).pop();
    await tester.pumpAndSettle();
  });

  testWidgets('search sheet debounces, highlights results, navigates and shows empty state', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness);
    final l10n = l10nOf(tester);

    await tester.tap(find.byKey(const ValueKey('reader-search')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('book-search-sheet')), findsOneWidget);
    final editable = tester.widget<EditableText>(
      find.descendant(
        of: find.byKey(const ValueKey('book-search-field')),
        matching: find.byType(EditableText),
      ),
    );
    expect(editable.focusNode.hasFocus, isTrue);

    await tester.enterText(find.byKey(const ValueKey('book-search-field')), 'Page Two');
    await tester.pump(const Duration(milliseconds: 100));
    expect(controller.bookSearchQuery, isEmpty);
    await tester.pump(const Duration(milliseconds: 200));
    await _pumpUntil(tester, () => controller.bookSearchStatus == BookSearchStatus.ready);
    expect(controller.bookSearchQuery, 'Page Two');
    expect(find.byKey(const ValueKey('search-match-0')), findsOneWidget);
    expect(find.textContaining(l10n.sourcePageLabel), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('search-match-0')));
    await tester.pumpAndSettle();
    await _pumpUntil(tester, () => controller.pageIndex == 1);
    expect(find.byKey(const ValueKey('book-search-sheet')), findsNothing);
    expect(controller.activeSearchMatchIndex, 0);
    expect(controller.currentPageSearchMatches, isNotEmpty);
    expect(find.byKey(const ValueKey('meowo-canvas')), findsOneWidget);

    // Immediate submit via keyboard action.
    await tester.tap(find.byKey(const ValueKey('reader-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('book-search-field')), 'Hello');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _pumpUntil(tester, () => controller.bookSearchStatus == BookSearchStatus.ready);
    expect(controller.bookSearchQuery, 'Hello');
    expect(controller.bookSearchResult!.matches, hasLength(1));
    expect(find.byKey(const ValueKey('search-match-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('book-search-text-only-notice')), findsNothing);
    expect(find.text(l10n.oneSearchMatch), findsOneWidget);
    expect(find.text(l10n.searchResultsCount(1)), findsNothing);

    await tester.enterText(find.byKey(const ValueKey('book-search-field')), 'zzzz-no-match');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _pumpUntil(tester, () => controller.bookSearchStatus == BookSearchStatus.ready);
    expect(find.text(l10n.searchNoResults), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('book-search-clear')));
    await tester.pumpAndSettle();
    expect(controller.bookSearchStatus, BookSearchStatus.idle);
    expect(controller.bookSearchQuery, isEmpty);

    // Active match steps and current match indication on a page with several hits.
    await tester.enterText(find.byKey(const ValueKey('book-search-field')), 'e');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _pumpUntil(tester, () => controller.bookSearchStatus == BookSearchStatus.ready);
    final matchCount = controller.bookSearchResult!.matches.length;
    expect(matchCount, greaterThanOrEqualTo(2));
    expect(find.text(searchMatchCountText(l10n, matchCount)), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('book-search-next')));
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 0);
    await tester.tap(find.byKey(const ValueKey('book-search-next')));
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 1);
    expect(
      find.text(
        l10n.searchMatchPosition(2, controller.bookSearchResult!.matches.length),
      ),
      findsOneWidget,
    );
    expect(find.byIcon(Icons.my_location), findsOneWidget);
  });

  testWidgets('encrypted book search uses stored text with notice and empty quads safely', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness, encryptedFixture: true);
    final l10n = l10nOf(tester);
    expect(controller.readerInfo?.available, isFalse);
    final sourceText = controller.page?.textContent ?? '';
    expect(sourceText.trim(), isNotEmpty);
    final query = sourceText.trim().split(RegExp(r'\s+')).first;

    await tester.tap(find.byKey(const ValueKey('reader-search')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('book-search-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('book-search-field')), findsOneWidget);
    expect(find.byKey(const ValueKey('book-search-unavailable')), findsNothing);

    await tester.enterText(find.byKey(const ValueKey('book-search-field')), query);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _pumpUntil(tester, () => controller.bookSearchStatus == BookSearchStatus.ready);
    expect(controller.bookSearchResult?.textOnly, isTrue);
    expect(controller.bookSearchResult!.matches, isNotEmpty);
    expect(
      controller.bookSearchResult!.matches.every((match) => match.quads.isEmpty),
      isTrue,
    );
    expect(find.byKey(const ValueKey('search-match-0')), findsOneWidget);
    expect(find.byKey(const ValueKey('book-search-text-only-notice')), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('book-search-text-only-notice')))
          .data,
      l10n.searchTextOnlyNotice,
    );
    expect(find.textContaining(l10n.sourcePageLabel), findsWidgets);

    await tester.tap(find.byKey(const ValueKey('book-search-next')));
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 0);
    expect(find.byKey(const ValueKey('book-search-text-only-notice')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('search-match-0')));
    await tester.pump();
    for (var i = 0; i < 20; i++) {
      if (find.byKey(const ValueKey('book-search-sheet')).evaluate().isEmpty) {
        break;
      }
      await tester.pump(const Duration(milliseconds: 25));
    }
    expect(find.byKey(const ValueKey('book-search-sheet')), findsNothing);
    expect(find.byKey(const ValueKey('book-search-text-only-notice')), findsNothing);
    expect(find.text(l10n.searchTextOnlyNotice), findsOneWidget);
    expect(controller.currentPageSearchMatches, isNotEmpty);
    expect(
      controller.currentPageSearchMatches.every((match) => match.quads.isEmpty),
      isTrue,
    );
    expect(find.byKey(const ValueKey('meowo-canvas')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('search sheet still shows unavailable state when book has no stored text', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _UnavailableSearchRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final workspace = WorkspaceController(repository: repo);
    addTearDown(workspace.dispose);
    await tester.runAsync(() async {
      await workspace.initialize();
      final imported = await repo.importBook('test/fixtures/encrypted.pdf', password: 'secret');
      await workspace.refresh();
      await workspace.openDocument(imported.id);
      final active = workspace.activeTab!;
      await active.loadReaderInfo();
      await active.loadCurrentPageReaderData();
    });
    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();
    final controller = workspace.activeTab!;
    final l10n = l10nOf(tester);
    expect(controller.readerInfo?.available, isFalse);
    await tester.tap(find.byKey(const ValueKey('reader-search')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('book-search-field')), findsOneWidget);
    expect(find.byKey(const ValueKey('book-search-unavailable')), findsNothing);
    await tester.enterText(find.byKey(const ValueKey('book-search-field')), 'missing');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _pumpUntil(tester, () => controller.bookSearchStatus == BookSearchStatus.error);
    expect(find.byKey(const ValueKey('book-search-unavailable')), findsOneWidget);
    expect(find.text(l10n.searchUnavailable), findsOneWidget);
    expect(find.textContaining('OCR'), findsWidgets);
  });

  testWidgets('stored-text search notice fits 360 width at 200% text scale', (tester) async {
    _setSurface(tester, const Size(360, 800), textScale: 2.0);
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness, encryptedFixture: true);
    final l10n = l10nOf(tester);
    final sourceText = controller.page?.textContent ?? '';
    expect(sourceText.trim(), isNotEmpty);
    final query = sourceText.trim().split(RegExp(r'\s+')).first;
    await tester.tap(find.byKey(const ValueKey('reader-search')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('book-search-field')), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('book-search-field')), query);
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _pumpUntil(tester, () => controller.bookSearchStatus == BookSearchStatus.ready);
    expect(find.byKey(const ValueKey('book-search-text-only-notice')), findsOneWidget);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('book-search-text-only-notice')))
          .data,
      l10n.searchTextOnlyNotice,
    );
    expect(tester.takeException(), isNull);
    final noticeRect = tester.getRect(
      find.byKey(const ValueKey('book-search-text-only-notice')),
    );
    expect(noticeRect.left, greaterThanOrEqualTo(0));
    expect(noticeRect.right, lessThanOrEqualTo(360.5));
  });

  testWidgets('outline sheet expands, navigates, and external links are copy-only; canvas links navigate and show safe dialog', (tester) async {
    _setSurface(tester, const Size(1000, 1000));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness, outline: true);
    final l10n = l10nOf(tester);
    final clipboard = _mockClipboard(tester);

    await tester.tap(find.byKey(const ValueKey('reader-outline')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('nav-tab-outline')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('outline-sheet')), findsOneWidget);
    expect(find.text('Chapter 1'), findsOneWidget);
    expect(find.text('Section 1.1'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('outline-toggle-0')));
    await tester.pumpAndSettle();
    expect(find.text('Section 1.1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('outline-node-0/0')));
    await tester.pumpAndSettle();
    await _pumpUntil(tester, () => controller.pageIndex == 1);
    // On wide tablet screens, docked outline sidebar stays open alongside document.
    expect(find.byKey(const ValueKey('outline-sheet')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('outline-node-1')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('https://example.com'), findsOneWidget);
    expect(controller.pageIndex, 1);
    await tester.tap(find.byKey(const ValueKey('external-link-copy')));
    await tester.pumpAndSettle();
    expect(clipboard.last, 'https://example.com');
    expect(find.text(l10n.copied), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, l10n.close));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-picker-close')));
    await tester.pumpAndSettle();

    // Canvas internal and external link taps.
    await tester.runAsync(() async {
      await controller.goToPage(0);
      await controller.loadCurrentPageReaderData();
    });
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 0);
    final links = controller.currentBookLinks;
    final internal = links.firstWhere((link) => !link.external && link.pageIndex != null);
    final external = links.firstWhere((link) => link.external);
    final canvas = find.byKey(const ValueKey('meowo-canvas'));
    await tester.tapAt(tester.getRect(canvas).center);
    await tester.pumpAndSettle();
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));
    await tester.tapAt(_pageToGlobal(tester, state, external.rect.center));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text(external.uri), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, l10n.close));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 0);

    await tester.tapAt(_pageToGlobal(tester, state, internal.rect.center));
    await tester.pumpAndSettle();
    await _pumpUntil(tester, () => controller.pageIndex == 1);
  });

  testWidgets('page text sheet copies all text and shows empty state on note pages', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness);
    final l10n = l10nOf(tester);
    final clipboard = _mockClipboard(tester);

    await tester.tap(find.byKey(const ValueKey('reader-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.readerPageText));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-text-sheet')), findsOneWidget);
    final content = tester.widget<SelectableText>(
      find.byKey(const ValueKey('page-text-content')),
    );
    expect(content.data, contains('Hello Vector'));
    await tester.tap(find.byKey(const ValueKey('page-text-copy')));
    await tester.pumpAndSettle();
    expect(clipboard.last, content.data);
    expect(find.text(l10n.copied), findsWidgets);
    await tester.tap(find.byTooltip(l10n.close));
    await tester.pumpAndSettle();

    controller.addPageAfterCurrent();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reader-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.readerPageText));
    await tester.pumpAndSettle();
    expect(find.text(l10n.pageTextEmpty), findsOneWidget);
    expect(find.byKey(const ValueKey('page-text-copy')), findsNothing);
  });

  testWidgets('bookmarks toggle with feedback, edit labels, jump and remove; limit error is shown', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness);
    final l10n = l10nOf(tester);
    final source0 = controller.pages[0].id;
    final source1 = controller.pages[1].id;

    await tester.tap(find.byKey(const ValueKey('reader-bookmark')));
    await tester.pumpAndSettle();
    expect(controller.isPageBookmarked(source0), isTrue);
    expect(find.text(l10n.readerBookmarkAdded), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('reader-next')));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 1);
    await tester.tap(find.byKey(const ValueKey('reader-bookmark')));
    await tester.pumpAndSettle();
    expect(controller.isPageBookmarked(source1), isTrue);

    await _openReaderBookmarks(tester);
    expect(_bookmarksPanelFinder(), findsOneWidget);
    expect(find.byKey(ValueKey('bookmark-item-$source0')), findsOneWidget);
    expect(find.byKey(ValueKey('bookmark-item-$source1')), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('bookmark-edit-$source0')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('bookmark-label-field')), '  Intro  ');
    await tester.tap(find.byKey(const ValueKey('bookmark-label-save')));
    await tester.pumpAndSettle();
    expect(
      controller.bookmarks.firstWhere((entry) => entry.pageId == source0).label,
      'Intro',
    );
    expect(find.text('Intro'), findsOneWidget);
    await tester.tap(find.byKey(ValueKey('bookmark-remove-$source1')));
    await tester.pumpAndSettle();
    expect(controller.isPageBookmarked(source1), isFalse);
    await tester.tap(find.byKey(ValueKey('bookmark-item-$source0')));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 0);
    expect(find.byKey(const ValueKey('bookmarks-sheet')), findsNothing);

    // Limit: fill 40 bookmarks on a book with 41 pages, then tap current page.
    for (var i = 0; i < 39; i++) {
      controller.addPageAfterCurrent();
    }
    await tester.pumpAndSettle();
    expect(controller.pages.length, 41);
    final lastId = controller.pages.last.id;
    for (final page in controller.pages) {
      if (page.id == lastId) continue;
      if (controller.isPageBookmarked(page.id)) continue;
      if (controller.bookmarks.length >= 40) break;
      expect(controller.toggleBookmark(page.id), isNull);
    }
    expect(controller.bookmarks.length, 40);
    await controller.goToPage(40);
    await tester.pumpAndSettle();
    expect(controller.isCurrentPageBookmarked, isFalse);
    await tester.tap(find.byKey(const ValueKey('reader-bookmark')));
    await tester.pumpAndSettle();
    expect(find.text(l10n.errorBookmarkLimitReached), findsOneWidget);
    expect(controller.isCurrentPageBookmarked, isFalse);
  });

  testWidgets('page navigator jumps, filters, inserts note pages and reorders only note pages', (tester) async {
    _setSurface(tester, const Size(800, 960));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness);
    final l10n = l10nOf(tester);
    final source0 = controller.pages[0].id;
    final source1 = controller.pages[1].id;

    await tester.tap(find.byKey(const ValueKey('reader-page-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-picker-sheet')), findsOneWidget);
    expect(find.text(l10n.pagePickerTitle), findsOneWidget);
    expect(find.text(pageCountText(l10n, 2)), findsOneWidget);
    expect(find.byKey(ValueKey(source0)), findsOneWidget);
    await tester.enterText(find.byKey(const ValueKey('page-jump-field')), '2');
    await tester.tap(find.byKey(const ValueKey('page-jump-go')));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 1);
    // Docked sidebar stays open alongside document on wide viewports.
    expect(find.byKey(const ValueKey('page-picker-sheet')), findsOneWidget);

    // Invalid jump validation.
    await tester.enterText(find.byKey(const ValueKey('page-jump-field')), '9');
    await tester.tap(find.byKey(const ValueKey('page-jump-go')));
    await tester.pumpAndSettle();
    expect(find.text(l10n.pageJumpInvalid(2)), findsOneWidget);
    expect(find.byKey(const ValueKey('page-picker-sheet')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('page-picker-add-note')));
    await tester.pumpAndSettle();
    expect(find.text(l10n.addNotePage), findsWidgets);
    await tester.tap(find.byKey(const ValueKey('insert-at-end')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('insert-note-confirm')));
    await tester.pumpAndSettle();
    await _pumpUntil(tester, () => controller.pages.length == 3);
    expect(find.byKey(const ValueKey('page-picker-sheet')), findsOneWidget);
    expect(controller.pageIndex, 2);
    expect(controller.currentSummary.isNotePage, isTrue);
    final noteId = controller.pages[2].id;

    expect(find.byKey(ValueKey(noteId)), findsOneWidget);
    expect(
      find.ancestor(
        of: find.byKey(ValueKey(source0)),
        matching: find.byType(LongPressDraggable<int>),
      ),
      findsNothing,
    );
    expect(
      find.ancestor(
        of: find.byKey(ValueKey(noteId)),
        matching: find.byType(LongPressDraggable<int>),
      ),
      findsOneWidget,
    );
    expect(controller.reorderPage(0, 2), isFalse);

    await tester.tap(find.byKey(const ValueKey('page-filter-notes')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey(noteId)), findsOneWidget);
    expect(find.byKey(ValueKey(source0)), findsNothing);
    await tester.tap(find.byKey(const ValueKey('page-filter-annotated')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-picker-empty')), findsOneWidget);
    expect(find.text(l10n.filterEmptyAnnotated), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('page-filter-bookmarked')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-picker-empty')), findsOneWidget);
    expect(find.text(l10n.filterEmptyBookmarked), findsOneWidget);
    controller.toggleBookmark(source0);
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey(source0)), findsOneWidget);
    expect(find.byKey(ValueKey(source1)), findsNothing);

    await tester.tap(find.byKey(const ValueKey('page-filter-all')));
    await tester.pumpAndSettle();
    final noteFinder = find.byKey(ValueKey(noteId));
    final sourceFinder = find.byKey(ValueKey(source0));
    final noteCenter = tester.getCenter(noteFinder);
    final sourceCenter = tester.getCenter(sourceFinder);
    final gesture = await tester.startGesture(noteCenter);
    await tester.pump(const Duration(milliseconds: 650));
    await gesture.moveTo(sourceCenter);
    await tester.pump(const Duration(milliseconds: 80));
    await gesture.up();
    await tester.pumpAndSettle();
    expect(controller.pages.first.id, noteId);
    expect(
      controller.pages.where((page) => !page.isNotePage).map((page) => page.id),
      [source0, source1],
    );
    await tester.runAsync(() async {
      await controller.flush();
    });
    await tester.pumpAndSettle();
  });

  testWidgets('page navigator disables insert and reorder when read-only', (tester) async {
    _setSurface(tester, const Size(800, 960));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final docId = (await tester.runAsync(() async {
      final file = File('${harness.dir.path}/ro-nav.pdf');
      writeTestPdf(file);
      final imported = await harness.repository.importBook(file.path);
      return imported.id;
    }))!;
    final second = await _openReadOnlyCopy(tester, harness, docId);
    addTearDown(() async {
      second.workspace.dispose();
      second.core.close();
    });
    await tester.pumpWidget(MeowoApp(workspace: second.workspace));
    await tester.pumpAndSettle();
    final controller = second.controller;
    await tester.tap(find.byKey(const ValueKey('reader-page-button')));
    await tester.pumpAndSettle();
    final addButton = tester.widget<OutlinedButton>(
      find.byKey(const ValueKey('page-picker-add-note')),
    );
    expect(addButton.onPressed, isNull);
    expect(find.byType(LongPressDraggable<int>), findsNothing);
    expect(find.byKey(ValueKey('page-actions-${controller.pages.first.id}')), findsNothing);
    expect(controller.canReorderPage(0), isFalse);
    expect(controller.addPageAfterCurrent(background: PageBackground.grid), isFalse);
    expect(controller.pages.length, 2);
    await tester.tap(find.byKey(const ValueKey('page-picker-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-picker-sheet')), findsNothing);
  });

  testWidgets('static picture is not re-recorded on rename/save metadata and updates on edits', (tester) async {
    _setSurface(tester, const Size(1000, 800));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    await tester.runAsync(
      () => harness.workspace.createDocument(title: 'Static', kind: DocumentKind.paged),
    );
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    final controller = harness.workspace.activeTab!;
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));
    final initial = state.staticPictureRecordCount;
    expect(initial, greaterThan(0));

    controller.applyExternalMeta(title: 'Renamed', updatedAt: 123456);
    await tester.pumpAndSettle();
    expect(state.staticPictureRecordCount, initial);

    await tester.runAsync(() => harness.workspace.renameDocument(controller.documentId, 'Renamed Again'));
    await tester.pumpAndSettle();
    expect(state.staticPictureRecordCount, initial);

    controller.setTool(EditorTool.pen);
    controller.addStroke(
      const [Offset(10, 10), Offset(80, 80)],
      const [1, 1],
      false,
    );
    await tester.pumpAndSettle();
    expect(state.staticPictureRecordCount, greaterThan(initial));
  });

  testWidgets('mouse wheel zooms with Ctrl, pans when zoomed and turns pages at fit with throttle', (tester) async {
    _setSurface(tester, const Size(1000, 800));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    await tester.runAsync(
      () => harness.workspace.createDocument(title: 'Wheel', kind: DocumentKind.paged),
    );
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    final controller = harness.workspace.activeTab!;
    controller.addPageAfterCurrent();
    await tester.pumpAndSettle();
    await controller.goToPage(0);
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 0);

    final canvas = find.byKey(const ValueKey('meowo-canvas'));
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));
    final center = tester.getCenter(canvas);
    final pointer = TestPointer(1, PointerDeviceKind.mouse);
    tester.binding.handlePointerEvent(pointer.hover(center));

    tester.binding.handlePointerEvent(pointer.scroll(const Offset(0, 60)));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 1);

    // Throttled immediately after the first turn.
    tester.binding.handlePointerEvent(pointer.scroll(const Offset(0, -60)));
    await tester.pump();
    expect(controller.pageIndex, 1);

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    tester.binding.handlePointerEvent(pointer.scroll(const Offset(0, -120)));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(state.zoom, greaterThan(1.0));

    final beforePan = state.pagePixelRect!;
    tester.binding.handlePointerEvent(pointer.scroll(const Offset(0, 50)));
    await tester.pumpAndSettle();
    expect(state.pagePixelRect!.top, isNot(closeTo(beforePan.top, 0.5)));
    expect(controller.pageIndex, 1);
  });

  testWidgets('reader zoom is preserved across page turns and disables edge page taps', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness);
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));
    state.zoomBy(2.0);
    await tester.pumpAndSettle();
    expect(state.zoom, closeTo(2.0, 0.01));

    final canvasRect = tester.getRect(find.byKey(const ValueKey('meowo-canvas')));
    await tester.tapAt(Offset(canvasRect.right - 16, canvasRect.center.dy));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 0);

    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 1);
    expect(state.zoom, closeTo(2.0, 0.01));
    await tester.pump(const Duration(milliseconds: 900));
  });

  testWidgets('reader keyboard shortcuts turn pages, zoom, fit and open search', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness);
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));

    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 1);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 0);

    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.pumpAndSettle();
    expect(state.zoom, greaterThan(1.0));
    await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
    await tester.pumpAndSettle();
    expect(state.zoom, closeTo(1.0, 0.001));

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('book-search-sheet')), findsOneWidget);
    Navigator.of(tester.element(find.byKey(const ValueKey('book-search-sheet')))).pop();
    await tester.pumpAndSettle();

    final canvasRect = tester.getRect(find.byKey(const ValueKey('meowo-canvas')));
    await tester.tapAt(canvasRect.center);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    final restored = tester.widget<IgnorePointer>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('reader-top-bar')),
            matching: find.byType(IgnorePointer),
          )
          .first,
    );
    expect(restored.ignoring, isFalse);
  });

  testWidgets('edit book menu exposes reading tools, search and bookmark toggle', (tester) async {
    _setSurface(tester, const Size(1000, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness);
    final l10n = l10nOf(tester);

    await tester.tap(find.byKey(const ValueKey('reader-annotate')));
    await tester.pumpAndSettle();
    expect(find.byType(EditorTopBar), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byType(EditorTopBar),
        matching: find.byTooltip(l10n.readerMenu),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.readerSearch), findsOneWidget);
    expect(find.text(l10n.readerPageText), findsOneWidget);
    expect(find.text(l10n.readerBookmarkAdd), findsOneWidget);
    // Redundant Outline, Bookmarks, and wide Reading Mode entries are removed
    // from the Annotate menu (accessible via the left sidebar and top bar).
    expect(find.text(l10n.readerOutline), findsNothing);
    expect(find.text(l10n.readerBookmarks), findsNothing);
    expect(find.byKey(const ValueKey('editor-reading-mode')), findsOneWidget);
    await tester.tap(find.text(l10n.readerPageText));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-text-sheet')), findsOneWidget);
    await tester.tap(find.byTooltip(l10n.close));
    await tester.pumpAndSettle();

    await tester.tap(
      find.descendant(
        of: find.byType(EditorTopBar),
        matching: find.byTooltip(l10n.readerMenu),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.readerBookmarkAdd));
    await tester.pumpAndSettle();
    expect(controller.isCurrentPageBookmarked, isTrue);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('disposing the canvas clears text selection safely', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness);
    controller.setTool(EditorTool.textSelect);
    controller.beginTextSelection(controller.currentTextLines.first.chars.first.quad.center);
    await tester.pump();
    expect(controller.hasTextSelection, isTrue);
    controller.setReaderMode(false);
    await tester.pumpAndSettle();
    await tester.pumpWidget(const MaterialApp(home: Scaffold(body: SizedBox())));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(controller.hasTextSelection, isFalse);
  });

  testWidgets('page navigator opens scrolled to a far current page', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    await tester.runAsync(
      () => harness.workspace.createDocument(title: 'Long', kind: DocumentKind.paged),
    );
    final controller = harness.workspace.activeTab!;
    for (var i = 0; i < 24; i++) {
      controller.addPageAfterCurrent();
    }
    await controller.goToPage(24);
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    final currentId = controller.pages[24].id;
    await tester.tap(find.byKey(const ValueKey('page-count-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey(currentId)), findsOneWidget);
    expect(find.byKey(ValueKey(controller.pages.first.id)), findsNothing);
    await tester.tap(find.byKey(const ValueKey('page-picker-close')));
    await tester.pumpAndSettle();
    await tester.runAsync(() => controller.flush());
  });

  test('reader ARB keys required by the library and reader UI exist in both locales', () {
    final en = jsonDecode(File('lib/l10n/app_en.arb').readAsStringSync()) as Map<String, dynamic>;
    final zh = jsonDecode(File('lib/l10n/app_zh.arb').readAsStringSync()) as Map<String, dynamic>;
    for (final key in [
      'sortRecentlyOpened',
      'readingProgressFormat',
      'continueReading',
      'toolTextSelect',
      'errorSourceOpenFailed',
      'errorSourceUnavailable',
      'errorBookmarkLimitReached',
      'errorInvalidBookmarkLabel',
      'errorBookmarkNotFound',
      'errorTextLayerTooLarge',
      'errorPageReaderFailed',
      'moveToEnd',
      'searchTextOnlyNotice',
      'readerLayoutScroll',
      'readerLayoutPaged',
    ]) {
      expect(en[key], isA<String>(), reason: key);
      expect(zh[key], isA<String>(), reason: key);
    }
    expect(en['readingProgressFormat'], 'Page {page} of {total}');
    expect(zh['readingProgressFormat'], '第 {page} / {total} 页');
  });

  testWidgets('reader UI fits 360 width at 200% text scale', (tester) async {
    _setSurface(tester, const Size(360, 800), textScale: 2.0);
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('reader-top-bar')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('reader-search')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('book-search-sheet')), findsOneWidget);
    expect(tester.takeException(), isNull);
    tester.view.viewInsets = const FakeViewPadding(bottom: 280);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    Navigator.of(tester.element(find.byKey(const ValueKey('book-search-sheet')))).pop();
    await tester.pumpAndSettle();
    tester.view.resetViewInsets();
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('reader-page-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-picker-sheet')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('page-picker-add-note')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final background in PageBackground.values) {
      expect(find.byKey(ValueKey('insert-bg-${background.name}')), findsOneWidget);
    }
    Navigator.of(tester.element(find.byType(AlertDialog))).pop();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-picker-close')));
    await tester.pumpAndSettle();

    controller.setReaderMode(false);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byTooltip(l10nOf(tester).toolTextSelect), findsOneWidget);
  });

  testWidgets('switching tabs resets reader zoom instead of leaking it', (tester) async {
    _setSurface(tester, const Size(1000, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final ids = (await tester.runAsync(() async {
      final ids = <String>[];
      for (var i = 0; i < 2; i++) {
        final file = File('${harness.dir.path}/tab-book-$i.pdf');
        writeTestPdf(file);
        final imported = await harness.repository.importBook(file.path);
        ids.add(imported.id);
      }
      await harness.workspace.refresh();
      await harness.workspace.openDocument(ids[0]);
      final active = harness.workspace.activeTab!;
      await active.loadReaderInfo();
      await active.loadCurrentPageReaderData();
      return ids;
    }))!;
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));
    state.zoomBy(2.0);
    await tester.pumpAndSettle();
    expect(state.zoom, closeTo(2.0, 0.01));

    await tester.runAsync(() async {
      await harness.workspace.openDocument(ids[1]);
      final next = harness.workspace.activeTab!;
      await next.loadReaderInfo();
      await next.loadCurrentPageReaderData();
    });
    await tester.pumpAndSettle();
    expect(harness.workspace.activeTab!.documentId, ids[1]);
    expect(identical(tester.state<CanvasViewState>(find.byType(CanvasView)), state), isTrue);
    expect(state.zoom, closeTo(1.0, 0.001));
    final viewport = tester.getSize(find.byKey(const ValueKey('meowo-canvas')));
    final rect = state.pagePixelRect!;
    expect(rect.center.dx, closeTo(viewport.width / 2, 1.5));
    expect(rect.center.dy, closeTo(viewport.height / 2, 1.5));
  });

  testWidgets('paged fit pan stays centered and zoomed pan/pinch keep the page in view', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    await tester.runAsync(
      () => harness.workspace.createDocument(title: 'Clamp', kind: DocumentKind.paged),
    );
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    final controller = harness.workspace.activeTab!;
    controller.setTool(EditorTool.hand);
    await tester.pumpAndSettle();
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));
    final canvas = find.byKey(const ValueKey('meowo-canvas'));
    final size = tester.getSize(canvas);

    void expectFitCentered() {
      final rect = state.pagePixelRect!;
      expect(rect.center.dx, closeTo(size.width / 2, 1.5));
      expect(rect.center.dy, closeTo(size.height / 2, 1.5));
      expect(rect.left, greaterThanOrEqualTo(-0.5));
      expect(rect.top, greaterThanOrEqualTo(-0.5));
      expect(rect.right, lessThanOrEqualTo(size.width + 0.5));
      expect(rect.bottom, lessThanOrEqualTo(size.height + 0.5));
    }

    void expectClampedVisible() {
      final rect = state.pagePixelRect!;
      expect(rect.left, lessThanOrEqualTo(size.width / 2 + 0.5));
      expect(rect.top, lessThanOrEqualTo(size.height / 2 + 0.5));
      expect(rect.right, greaterThanOrEqualTo(size.width / 2 - 0.5));
      expect(rect.bottom, greaterThanOrEqualTo(size.height / 2 - 0.5));
      expect(rect.right, greaterThan(0));
      expect(rect.bottom, greaterThan(0));
      expect(rect.left, lessThan(size.width));
      expect(rect.top, lessThan(size.height));
    }

    expectFitCentered();
    for (final key in [
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowDown,
    ]) {
      await tester.sendKeyEvent(key);
      await tester.pump();
      expectFitCentered();
    }

    final center = tester.getCenter(canvas);
    final fitDrag = await tester.startGesture(center);
    await fitDrag.moveBy(const Offset(0, -80));
    await tester.pump();
    await fitDrag.moveBy(const Offset(0, -80));
    await tester.pump();
    await fitDrag.up();
    await tester.pumpAndSettle();
    expectFitCentered();

    state.zoomBy(2.5);
    await tester.pumpAndSettle();
    expect(state.zoom, closeTo(2.5, 0.01));
    for (var i = 0; i < 40; i++) {
      await tester.sendKeyEvent(
        i.isEven ? LogicalKeyboardKey.arrowLeft : LogicalKeyboardKey.arrowUp,
      );
    }
    await tester.pump();
    expectClampedVisible();

    final zoomedDrag = await tester.startGesture(center);
    await zoomedDrag.moveBy(const Offset(500, 500));
    await tester.pump();
    await zoomedDrag.moveBy(const Offset(500, 500));
    await tester.pump();
    await zoomedDrag.up();
    await tester.pumpAndSettle();
    expectClampedVisible();

    state.resetToFit();
    await tester.pumpAndSettle();
    expect(state.zoom, closeTo(1.0, 0.001));
    expectFitCentered();

    final first = await tester.startGesture(center - const Offset(80, 0), pointer: 21);
    final second = await tester.startGesture(center + const Offset(80, 0), pointer: 22);
    await tester.pump();
    await first.moveTo(center - const Offset(25, 0));
    await second.moveTo(center + const Offset(25, 0));
    await tester.pump();
    expect(state.zoom, closeTo(1.0, 0.01));
    expectFitCentered();

    await first.moveTo(center - const Offset(120, 0));
    await second.moveTo(center + const Offset(120, 0));
    await tester.pump();
    expect(state.zoom, greaterThan(1.0));
    expectClampedVisible();

    await first.moveTo(center - const Offset(40, 0));
    await second.moveTo(center + const Offset(40, 0));
    await tester.pump();
    await first.moveTo(center - const Offset(20, 0));
    await second.moveTo(center + const Offset(20, 0));
    await tester.pump();
    expect(state.zoom, closeTo(1.0, 0.01));
    expectFitCentered();
    await first.up();
    await second.up();
    await tester.pumpAndSettle();
  });

  testWidgets('text selection endpoints normalize forward, reverse, multiline and word taps', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness, writer: _writeTwoLinePdf);
    final lines = controller.currentTextLines;
    expect(lines.length, greaterThanOrEqualTo(2));
    final hello = lines.firstWhere((line) => line.text.contains('Hello'));
    final world = lines.firstWhere((line) => line.text.contains('World'));
    final h0 = hello.chars.first.quad.center;
    final h2 = hello.chars[2].quad.center;
    final h3 = hello.chars[3].quad.center;
    final w1 = world.chars[1].quad.center;
    final w2 = world.chars[2].quad.center;
    final wEnd = world.chars.last.quad.center;

    controller.setTool(EditorTool.textSelect);
    expect(controller.beginTextSelection(h0), isTrue);
    expect(controller.extendTextSelection(wEnd), isTrue);
    expect(controller.selectedText, 'Hello\nWorld');
    expect(controller.selectionStart, h0);
    expect(controller.selectionEnd, wEnd);

    expect(controller.beginTextSelection(wEnd), isTrue);
    expect(controller.extendTextSelection(h0), isTrue);
    expect(controller.selectedText, 'Hello\nWorld');
    expect(controller.selectionStart, h0);
    expect(controller.selectionEnd, wEnd);

    // Dragging the visual start handle on a reverse drag preserves the end.
    expect(controller.beginTextSelection(wEnd), isTrue);
    expect(controller.extendTextSelection(h2), isTrue);
    expect(controller.selectionStart, h2);
    expect(controller.selectionEnd, wEnd);
    expect(controller.setSelectionHandle(start: true, pagePoint: h0), isTrue);
    expect(controller.selectionStart, h0);
    expect(controller.selectionEnd, wEnd);
    expect(controller.selectedText, 'Hello\nWorld');
    expect(controller.setSelectionHandle(start: false, pagePoint: w1), isTrue);
    expect(controller.selectionStart, h0);
    expect(controller.selectionEnd, w1);
    expect(controller.selectedText, 'Hello\nWo');

    expect(controller.selectWordAt(h2), isTrue);
    expect(controller.selectedText, 'Hello');
    expect(controller.selectionStart, hello.chars.first.quad.ll);
    expect(controller.selectionEnd, hello.chars.last.quad.lr);
    expect(controller.selectionStart, isNot(controller.selectionEnd));
    expect(controller.setSelectionHandle(start: false, pagePoint: w1), isTrue);
    expect(controller.selectionStart, hello.chars.first.quad.ll);
    expect(controller.selectionEnd, w1);
    expect(controller.selectedText, 'Hello\nWo');

    expect(controller.selectWordAt(w2), isTrue);
    expect(controller.selectedText, 'World');
    final wordEnd = controller.selectionEnd;
    expect(controller.setSelectionHandle(start: true, pagePoint: h3), isTrue);
    expect(controller.selectionEnd, wordEnd);
    expect(controller.selectionStart, h3);
    expect(controller.selectedText, 'lo\nWorld');
    controller.clearTextSelection();
  });

  testWidgets('canvas text selection handles drag word and reverse selections', (tester) async {
    _setSurface(tester, const Size(1000, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness, writer: _writeTwoLinePdf);
    final lines = controller.currentTextLines;
    final hello = lines.firstWhere((line) => line.text.contains('Hello'));
    final world = lines.firstWhere((line) => line.text.contains('World'));
    controller.setTool(EditorTool.textSelect);
    await tester.pump();
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));

    // Tap selects a word, then dragging its end handle extends across lines.
    await tester.tapAt(_pageToGlobal(tester, state, hello.chars[2].quad.center));
    await tester.pumpAndSettle();
    expect(controller.selectedText, 'Hello');
    final startBefore = controller.selectionStart!;
    final endHandle = _pageToGlobal(tester, state, controller.selectionEnd!);
    final target = _pageToGlobal(tester, state, world.chars[1].quad.center);
    final drag = await tester.startGesture(endHandle);
    await drag.moveTo(target);
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    expect(controller.selectionStart, startBefore);
    expect(controller.selectionEnd, world.chars[1].quad.center);
    expect(controller.selectedText, 'Hello\nWo');

    // Select a word on the second line and drag its start handle backwards.
    expect(controller.selectWordAt(world.chars[2].quad.center), isTrue);
    await tester.pump();
    expect(controller.selectedText, 'World');
    final endBefore = controller.selectionEnd!;
    final startHandle = _pageToGlobal(tester, state, controller.selectionStart!);
    final newStart = _pageToGlobal(tester, state, hello.chars[3].quad.center);
    final reverseDrag = await tester.startGesture(startHandle);
    await reverseDrag.moveTo(newStart);
    await tester.pump();
    await reverseDrag.up();
    await tester.pumpAndSettle();
    expect(controller.selectionEnd, endBefore);
    expect(controller.selectionStart, hello.chars[3].quad.center);
    expect(controller.selectedText, 'lo\nWorld');
  });

  testWidgets('hand-mode paged reader handle drags survive rebuilds and handle crossing', (tester) async {
    _setSurface(tester, const Size(1000, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness, writer: _writeTwoLinePdf);
    final lines = controller.currentTextLines;
    final hello = lines.firstWhere((line) => line.text.contains('Hello'));
    final world = lines.firstWhere((line) => line.text.contains('World'));
    controller.setTool(EditorTool.hand);
    await tester.pump();
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));

    expect(controller.selectWordAt(hello.chars[2].quad.center), isTrue);
    await tester.pump();
    expect(controller.selectedText, 'Hello');

    // Drag the end handle forward in MULTIPLE steps while staying in Hand mode
    // (must NOT abort on frame 1 when setSelectionHandle triggers rebuild!).
    final endHandle = _pageToGlobal(tester, state, controller.selectionEnd!);
    final midTarget = _pageToGlobal(tester, state, world.chars[0].quad.center);
    final endTarget = _pageToGlobal(tester, state, world.chars[3].quad.center);
    final endDrag = await tester.startGesture(endHandle);
    await endDrag.moveTo(midTarget);
    await tester.pump();
    await endDrag.moveTo(endTarget);
    await tester.pump();
    await endDrag.up();
    await tester.pumpAndSettle();
    expect(controller.selectedText, 'Hello\nWorl');

    // Drag start handle backward, then FORWARD PAST the end handle without collapsing!
    expect(controller.selectWordAt(hello.chars[2].quad.center), isTrue);
    await tester.pump();
    final startHandle = _pageToGlobal(tester, state, controller.selectionStart!);
    final crossTarget = _pageToGlobal(tester, state, world.chars[2].quad.center);
    final crossDrag = await tester.startGesture(startHandle);
    await crossDrag.moveTo(_pageToGlobal(tester, state, hello.chars[3].quad.center));
    await tester.pump();
    await crossDrag.moveTo(crossTarget);
    await tester.pump();
    await crossDrag.up();
    await tester.pumpAndSettle();
    expect(controller.selectedText, 'o\nWor');
  });

  testWidgets('hand-mode scroll reader handle drags adjust range accurately including crossing', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness, writer: _writeTwoLinePdf);
    controller.setReaderLayout(ReaderLayout.scroll);
    controller.setTool(EditorTool.hand);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => ReaderScrollView(controller: controller),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () => controller.readerTextLinesForDocumentPage(0).isNotEmpty,
    );
    final lines = controller.readerTextLinesForDocumentPage(0);
    final hello = lines.firstWhere((line) => line.text.contains('Hello'));
    final world = lines.firstWhere((line) => line.text.contains('World'));
    expect(controller.selectWordAt(hello.chars[2].quad.center), isTrue);
    await tester.pumpAndSettle();
    expect(controller.selectedText, 'Hello');

    final endFinder = find.byKey(const ValueKey('reader-selection-handle-end'));
    final startFinder = find.byKey(const ValueKey('reader-selection-handle-start'));
    expect(endFinder, findsOneWidget);
    expect(startFinder, findsOneWidget);

    final pageBox = tester.renderObject<RenderBox>(
      find.byKey(
        ValueKey('reader-page-overlay-${controller.documentId}-${controller.pages[0].id}'),
      ),
    );
    final scale = pageBox.size.width / controller.page!.expandedWidth;
    final margins = controller.page!.margins;
    Offset pagePtToGlobal(Offset pagePt) => pageBox.localToGlobal(
      Offset((pagePt.dx + margins.left) * scale, (pagePt.dy + margins.top) * scale),
    );

    final endCenter = tester.getCenter(endFinder);
    final endDrag = await tester.startGesture(endCenter);
    await endDrag.moveTo(pagePtToGlobal(world.chars[1].quad.center));
    await tester.pump();
    await endDrag.moveTo(pagePtToGlobal(world.chars[3].quad.center));
    await tester.pump();
    await endDrag.up();
    await tester.pumpAndSettle();
    expect(controller.selectedText.startsWith('Hello'), isTrue);
    expect(controller.selectedText.contains('\n'), isTrue);

    // Cross start handle past the end handle: fixed end anchor must stay pinned.
    expect(controller.selectWordAt(hello.chars[2].quad.center), isTrue);
    await tester.pumpAndSettle();
    final startCenter = tester.getCenter(startFinder);
    final crossDrag = await tester.startGesture(startCenter);
    await crossDrag.moveTo(pagePtToGlobal(world.chars[1].quad.center));
    await tester.pump();
    await crossDrag.moveTo(pagePtToGlobal(world.chars[2].quad.center));
    await tester.pump();
    await crossDrag.up();
    await tester.pumpAndSettle();
    expect(controller.selectedText, 'o\nWor');
  });

  testWidgets('hidden reader chrome is excluded from keyboard focus traversal', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness);
    final canvasRect = tester.getRect(find.byKey(const ValueKey('meowo-canvas')));
    await tester.tapAt(canvasRect.center);
    await tester.pumpAndSettle();
    final hidden = tester.widget<IgnorePointer>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('reader-top-bar')),
            matching: find.byType(IgnorePointer),
          )
          .first,
    );
    expect(hidden.ignoring, isTrue);
    for (var i = 0; i < 10; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focusContext = FocusManager.instance.primaryFocus?.context;
      if (focusContext == null) continue;
      expect(focusContext.findAncestorWidgetOfExactType<ReaderTopChrome>(), isNull);
      expect(focusContext.findAncestorWidgetOfExactType<ReaderBottomChrome>(), isNull);
    }
    expect(controller.pageIndex, 0);
  });

  testWidgets('focused chrome buttons receive Space and navigation shortcuts do not repeat', (tester) async {
    _setSurface(tester, const Size(1000, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness);

    bool focusInsideKey(String key) {
      final focusContext = FocusManager.instance.primaryFocus?.context;
      if (focusContext == null) return false;
      return find
          .descendant(
            of: find.byKey(ValueKey(key)),
            matching: find.byElementPredicate((element) => element == focusContext),
          )
          .evaluate()
          .isNotEmpty;
    }

    Future<void> focusByTab(String key) async {
      var found = focusInsideKey(key);
      for (var i = 0; i < 16 && !found; i++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pump();
        found = focusInsideKey(key);
      }
      expect(found, isTrue, reason: 'focus did not reach $key');
    }

    await focusByTab('reader-search');
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('book-search-sheet')), findsOneWidget);
    expect(controller.pageIndex, 0);
    Navigator.of(tester.element(find.byKey(const ValueKey('book-search-sheet')))).pop();
    await tester.pumpAndSettle();

    await focusByTab('reader-back');
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(harness.workspace.activeTab, isNull);
    expect(controller.pageIndex, 0);

    // Repeat events must not trigger multiple page turns.
    if (harness.workspace.activeTab == null) {
      await tester.runAsync(() => harness.workspace.openDocument(controller.documentId));
      await tester.pumpAndSettle();
    }
    final active = harness.workspace.activeTab!;
    active.addPageAfterCurrent();
    await active.goToPage(0);
    await tester.pumpAndSettle();
    Focus.of(tester.element(find.byType(CanvasView))).requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.pageDown);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(active.pageIndex, 1);

    await active.goToPage(0);
    await tester.pumpAndSettle();
    Focus.of(tester.element(find.byType(CanvasView))).requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.space);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
    await tester.sendKeyRepeatEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(active.pageIndex, 1);
    await tester.runAsync(() => active.flush());
    await tester.pump(const Duration(milliseconds: 900));
  });

  testWidgets('zoomed hand tap toggles chrome and activates links; edit hand mode ignores hidden links', (tester) async {
    _setSurface(tester, const Size(1000, 1200));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness, outline: true);
    final l10n = l10nOf(tester);
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));
    final canvas = find.byKey(const ValueKey('meowo-canvas'));
    state.zoomBy(1.05);
    await tester.pumpAndSettle();
    expect(state.zoom, closeTo(1.05, 0.01));
    final beforeRect = state.pagePixelRect!;

    final center = tester.getRect(canvas).center;
    final slopTap = await tester.startGesture(center);
    await slopTap.moveBy(const Offset(4, 4));
    await slopTap.up();
    await tester.pumpAndSettle();
    expect(state.pagePixelRect, beforeRect);
    var hidden = tester.widget<IgnorePointer>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('reader-top-bar')),
            matching: find.byType(IgnorePointer),
          )
          .first,
    );
    expect(hidden.ignoring, isTrue);

    await tester.tapAt(center);
    await tester.pumpAndSettle();
    hidden = tester.widget<IgnorePointer>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('reader-top-bar')),
            matching: find.byType(IgnorePointer),
          )
          .first,
    );
    expect(hidden.ignoring, isFalse);

    await tester.tapAt(center);
    await tester.pumpAndSettle();
    final links = controller.currentBookLinks;
    final internal = links.firstWhere((link) => !link.external && link.pageIndex != null);
    final external = links.firstWhere((link) => link.external);
    final externalPoint = _pageToGlobal(tester, state, external.rect.center);
    final internalPoint = _pageToGlobal(tester, state, internal.rect.center);
    expect(tester.getRect(canvas).contains(externalPoint), isTrue);
    expect(tester.getRect(canvas).contains(internalPoint), isTrue);

    await tester.tapAt(externalPoint);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text(external.uri), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, l10n.close));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 0);

    await tester.tapAt(internalPoint);
    await tester.pumpAndSettle();
    await _pumpUntil(tester, () => controller.pageIndex == 1);

    // Non-reader hand mode: links are not visible and must not be tappable.
    await tester.runAsync(() async {
      await controller.goToPage(0);
      await controller.loadCurrentPageReaderData();
    });
    await tester.pumpAndSettle();
    controller.setReaderMode(false);
    controller.setTool(EditorTool.hand);
    await tester.pumpAndSettle();
    final editState = tester.state<CanvasViewState>(find.byType(CanvasView));
    final editCanvas = find.byKey(const ValueKey('meowo-canvas'));
    final hiddenExternal = _pageToGlobal(tester, editState, external.rect.center);
    final hiddenInternal = _pageToGlobal(tester, editState, internal.rect.center);
    expect(tester.getRect(editCanvas).contains(hiddenExternal), isTrue);
    expect(tester.getRect(editCanvas).contains(hiddenInternal), isTrue);
    await tester.tapAt(hiddenExternal);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    await tester.tapAt(hiddenInternal);
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 0);
  });

  test('count labels and reader error mappings cover singular and new codes', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final zh = lookupAppLocalizations(const Locale('zh'));
    expect(searchMatchCountText(en, 1), '1 match');
    expect(searchMatchCountText(en, 1), en.oneSearchMatch);
    expect(searchMatchCountText(en, 2), en.searchResultsCount(2));
    expect(searchMatchCountText(zh, 1), zh.oneSearchMatch);
    expect(searchMatchCountText(zh, 3), zh.searchResultsCount(3));
    expect(annotationCountText(en, 1), '1 annotation');
    expect(annotationCountText(en, 1), en.oneAnnotation);
    expect(annotationCountText(en, 4), en.annotationsCount(4));
    expect(annotationCountText(zh, 1), zh.oneAnnotation);
    expect(annotationCountText(zh, 4), zh.annotationsCount(4));
    expect(errorCodeText(en, 'outline_load_failed'), en.errorOutlineLoadFailed);
    expect(errorCodeText(zh, 'outline_load_failed'), zh.errorOutlineLoadFailed);
    expect(fallbackReasonText(en, 'source_open_failed'), en.errorSourceOpenFailed);
    expect(fallbackReasonText(zh, 'source_open_failed'), zh.errorSourceOpenFailed);
    expect(fallbackReasonText(en, 'source_unavailable'), en.fallbackMissingSource);
    expect(errorCodeText(en, 'source_open_failed'), en.errorSourceOpenFailed);
    expect(errorCodeText(en, 'source_unavailable'), en.errorSourceUnavailable);
    expect(errorCodeText(en, 'text_layer_too_large'), en.errorTextLayerTooLarge);
    expect(errorCodeText(en, 'page_reader_failed'), en.errorPageReaderFailed);
  });

  testWidgets('page tile semantics use singular annotations and bookmark marker', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness);
    final l10n = l10nOf(tester);
    controller.addStroke(
      const [Offset(10, 10), Offset(50, 50)],
      const [1, 1],
      false,
    );
    controller.toggleBookmark(controller.pages.first.id);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reader-page-button')));
    await tester.pumpAndSettle();
    final expected = [
      l10n.pageTileSemantic(1, 2, l10n.oneAnnotation),
      l10n.bookmarkMarker,
    ].join(' · ');
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Semantics && widget.properties.label == expected,
      ),
      findsOneWidget,
    );
    expect(expected, contains('1 annotation'));
    expect(expected, isNot(contains('1 annotations')));
    await tester.tap(find.byKey(const ValueKey('page-picker-close')));
    await tester.pumpAndSettle();
    await tester.runAsync(() => controller.flush());
  });

  testWidgets('reader surfaces save failure in chrome and failed navigation does not lie', (tester) async {
    _setSurface(tester, const Size(1000, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _FailSaveRepository(core: harness.core, libraryRoot: harness.dir.path);
    final workspace = WorkspaceController(repository: repo);
    addTearDown(workspace.dispose);
    await tester.runAsync(() async {
      await workspace.initialize();
      final file = File('${harness.dir.path}/fail-save.pdf');
      writeTestPdf(file);
      final imported = await repo.importBook(
        file.path,
        preRenderSnapshots: true,
      );
      await workspace.openDocument(imported.id);
      final active = workspace.activeTab!;
      await active.loadReaderInfo();
      await active.loadCurrentPageReaderData();
    });
    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();
    final controller = workspace.activeTab!;
    final l10n = l10nOf(tester);

    expect(controller.addPageAfterCurrent(), isTrue);
    await tester.pump();
    repo.failSave = true;
    await tester.tap(find.byKey(const ValueKey('reader-next')));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 1);
    expect(controller.saveStatus, SaveStatus.failed);
    expect(controller.hasUnsavedChanges, isTrue);
    expect(find.byKey(const ValueKey('reader-save-failed')), findsOneWidget);
    expect(find.text(l10n.saveFailedBody), findsOneWidget);

    final canvasRect = tester.getRect(find.byKey(const ValueKey('meowo-canvas')));
    await tester.tapAt(Offset(canvasRect.right - 16, canvasRect.center.dy));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 1);
    expect(find.text(l10n.saveFailedBody), findsOneWidget);

    final pointer = TestPointer(3, PointerDeviceKind.mouse);
    final center = tester.getCenter(find.byKey(const ValueKey('meowo-canvas')));
    tester.binding.handlePointerEvent(pointer.hover(center));
    tester.binding.handlePointerEvent(pointer.scroll(const Offset(0, 60)));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 1);
    expect(controller.saveStatus, SaveStatus.failed);

    repo.failSave = false;
    await tester.tap(find.byKey(const ValueKey('reader-save-failed')));
    await tester.pumpAndSettle();
    expect(controller.saveStatus, SaveStatus.saved);
    expect(controller.hasUnsavedChanges, isFalse);
    expect(find.byKey(const ValueKey('reader-save-failed')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('reader-next')));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 2);

    controller.addStroke(
      const [Offset(10, 10), Offset(40, 40)],
      const [1, 1],
      false,
    );
    await tester.pump();
    repo.failSave = true;
    await tester.tap(find.byKey(const ValueKey('reader-page-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('page-jump-field')), '1');
    await tester.tap(find.byKey(const ValueKey('page-jump-go')));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 2);
    expect(controller.saveStatus, SaveStatus.failed);
    expect(find.byKey(const ValueKey('reader-save-failed')), findsOneWidget);

    repo.failSave = false;
    await tester.tap(find.byKey(const ValueKey('reader-save-failed')));
    await tester.pumpAndSettle();
    expect(controller.saveStatus, SaveStatus.saved);
    await tester.runAsync(() => controller.flush());
  });

  testWidgets('insert note dialog applies background and undo/redo preserve it', (tester) async {
    _setSurface(tester, const Size(800, 960));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness);
    final sourceIds = [
      for (final page in controller.pages)
        if (!page.isNotePage) page.id,
    ];

    await tester.tap(find.byKey(const ValueKey('reader-page-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-picker-add-note')));
    await tester.pumpAndSettle();
    for (final background in PageBackground.values) {
      expect(find.byKey(ValueKey('insert-bg-${background.name}')), findsOneWidget);
    }
    await tester.tap(find.byKey(const ValueKey('insert-bg-ruled')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('insert-after-current')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('insert-note-confirm')));
    await tester.pumpAndSettle();
    await _pumpUntil(tester, () => controller.pages.length == 3);
    expect(controller.pageIndex, 1);
    expect(controller.pages[1].isNotePage, isTrue);
    expect(controller.pages[1].background, PageBackground.ruled);

    controller.undo();
    await tester.pumpAndSettle();
    expect(controller.pages.length, 2);
    controller.redo();
    await tester.pumpAndSettle();
    expect(controller.pages.length, 3);
    expect(controller.pages[1].background, PageBackground.ruled);
    expect(controller.pages[1].isNotePage, isTrue);
    expect(
      [
        for (final page in controller.pages)
          if (!page.isNotePage) page.id,
      ],
      sourceIds,
    );
    await tester.runAsync(() => controller.flush());
    await tester.pump(const Duration(milliseconds: 900));
  });

  testWidgets('page tile delete confirms first and duplicate targets the selected page', (tester) async {
    _setSurface(tester, const Size(800, 960));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness);
    final l10n = l10nOf(tester);
    final source0 = controller.pages[0].id;
    final source1 = controller.pages[1].id;
    expect(controller.addPageAfterCurrent(background: PageBackground.grid), isTrue);
    final noteId = controller.pages[1].id;
    await controller.goToPage(0);
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 0);

    await tester.tap(find.byKey(const ValueKey('reader-page-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('page-actions-$noteId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.duplicatePage));
    await tester.pumpAndSettle();
    expect(controller.pages.length, 4);
    expect(controller.pages[1].id, noteId);
    final duplicateId = controller.pages[2].id;
    expect(duplicateId, isNot(noteId));
    expect(controller.pages[2].isNotePage, isTrue);
    expect(controller.pages[2].background, PageBackground.grid);
    expect(controller.pageIndex, 2);

    await tester.tap(find.byKey(ValueKey('page-actions-$noteId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.deletePage).last);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text(l10n.deletePageBody), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, l10n.cancel));
    await tester.pumpAndSettle();
    expect(controller.pages.length, 4);

    await tester.tap(find.byKey(ValueKey('page-actions-$noteId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.deletePage).last);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-delete-confirm')));
    await tester.pumpAndSettle();
    expect(controller.pages.length, 3);
    expect(controller.pages.any((page) => page.id == noteId), isFalse);
    expect(controller.pages[1].id, duplicateId);
    expect(
      [
        for (final page in controller.pages)
          if (!page.isNotePage) page.id,
      ],
      [source0, source1],
    );
    await tester.tap(find.byKey(const ValueKey('page-picker-close')));
    await tester.pumpAndSettle();
    await tester.runAsync(() => controller.flush());
  });

  testWidgets('page text copy failure shows an inline error inside the sheet', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    await _openTestBook(tester, harness);
    final l10n = l10nOf(tester);
    _mockClipboard(tester, fail: true);

    await tester.tap(find.byKey(const ValueKey('reader-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.readerPageText));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-text-copy')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-text-copy-error')), findsOneWidget);
    expect(find.text(l10n.copyFailed), findsOneWidget);
    expect(find.text(l10n.copied), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('deep outline indentation stays within a 360px viewport', (tester) async {
    _setSurface(tester, const Size(360, 800), textScale: 2.0);
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(
      tester,
      harness,
      writer: (file) => _writeDeepOutlinePdf(file, depth: 9),
    );
    expect(controller.readerInfo?.outline, isNotEmpty);
    var d = 0;
    var node = controller.readerInfo!.outline.first;
    while (true) {
      d++;
      if (node.children.isEmpty) break;
      node = node.children.first;
    }
    expect(d, 9, reason: 'outline depth');
    await tester.tap(find.byKey(const ValueKey('reader-outline')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('nav-tab-outline')));
    await tester.pumpAndSettle();
    final outlineScrollable = find.descendant(
      of: find.byKey(const ValueKey('outline-list')),
      matching: find.byType(Scrollable),
    );
    var path = '0';
    for (var level = 1; level < 9; level++) {
      final toggleFinder = find.byKey(ValueKey('outline-toggle-$path'));
      await tester.scrollUntilVisible(
        toggleFinder,
        120,
        scrollable: outlineScrollable,
      );
      await tester.pumpAndSettle();
      await tester.tap(toggleFinder);
      await tester.pumpAndSettle();
      path = '$path/0';
    }
    final leaf = find.byKey(ValueKey('outline-node-$path'));
    await tester.scrollUntilVisible(
      leaf,
      120,
      scrollable: outlineScrollable,
    );
    await tester.pumpAndSettle();
    expect(leaf, findsOneWidget);
    expect(find.text('Level 9'), findsOneWidget);
    expect(tester.takeException(), isNull);
    final rect = tester.getRect(leaf);
    expect(rect.left, greaterThanOrEqualTo(0));
    expect(rect.right, lessThanOrEqualTo(360.5));
  });

  testWidgets('static scene cache keys cover scene inputs while overlays stay live/export-only', (tester) async {
    _setSurface(tester, const Size(1000, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _ControlledVectorRepository(core: harness.core, libraryRoot: harness.dir.path);
    final workspace = WorkspaceController(repository: repo);
    addTearDown(workspace.dispose);
    final rasterCompleter = Completer<RenderedRgbaBytes?>();
    repo.rasterCompleter = rasterCompleter;
    await tester.runAsync(() async {
      await workspace.initialize();
      final file = File('${harness.dir.path}/static-book.pdf');
      _writeOutlinePdf(file);
      final imported = await repo.importBook(
        file.path,
        preRenderSnapshots: true,
      );
      await workspace.openDocument(imported.id);
      final active = workspace.activeTab!;
      await active.loadReaderInfo();
      await active.loadCurrentPageReaderData();
    });
    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();
    final controller = workspace.activeTab!;
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));
    expect(controller.currentRaster, isNull);
    final initialRecords = state.staticPictureRecordCount;
    expect(initialRecords, greaterThan(0));
    expect(state.debugStaticSceneKeyWouldMatch(), isTrue);
    expect(
      state.debugStaticSceneKeyWouldMatch(paper: PaperSpec.forRequest(preset: 'A5')),
      isFalse,
    );
    expect(state.debugStaticSceneKeyWouldMatch(kind: DocumentKind.infinite), isFalse);
    expect(
      state.debugStaticSceneKeyWouldMatch(
        brushes: BrushSettings.defaults().copyWith(
          penCurve: const [Offset(0, 0), Offset(0.5, 0.9), Offset(1, 1)],
        ),
      ),
      isFalse,
    );
    expect(
      state.debugStaticSceneKeyWouldMatch(
        page: controller.page!.copyWith(sourceAssetId: 'other-asset'),
      ),
      isFalse,
    );
    expect(state.debugStaticSceneKeyWouldMatch(raster: null), isTrue);
    expect(state.debugStaticSceneKeyWouldMatch(imageTokens: const ['asset:1']), isFalse);

    rasterCompleter.complete(_syntheticRgba());
    repo.rasterCompleter = null;
    await _pumpUntil(tester, () => controller.currentRaster != null);
    await tester.pumpAndSettle();
    expect(state.staticPictureRecordCount, greaterThan(initialRecords));
    expect(state.debugStaticSceneKeyWouldMatch(raster: null), isFalse);
    expect(state.debugStaticSceneKeyWouldMatch(raster: controller.currentRaster), isTrue);
    final otherRaster = await tester.runAsync(() async {
      final img = await decodeRgbaImage(Uint8List(16), 2, 2);
      return BookRasterCache.wrap(img, const Size(50, 50), 1.0);
    });
    expect(otherRaster, isNotNull);
    expect(state.debugStaticSceneKeyWouldMatch(raster: otherRaster), isFalse);
    otherRaster!.dispose();

    final beforeMeta = state.staticPictureRecordCount;
    controller.applyExternalMeta(title: 'Renamed Book', updatedAt: 424242);
    await tester.pumpAndSettle();
    expect(state.staticPictureRecordCount, beforeMeta);
    final beforePaint = _canvasPainter(tester);
    controller.applyExternalMeta(title: 'Renamed Again', updatedAt: 999999);
    await tester.pumpAndSettle();
    expect(_canvasPainter(tester).shouldRepaint(beforePaint), isFalse);

    await controller.setPressureCurve(
      false,
      const [Offset(0, 0), Offset(0.5, 0.8), Offset(1, 1)],
    );
    await tester.pumpAndSettle();
    expect(state.staticPictureRecordCount, greaterThan(beforeMeta));

    Future<Uint8List> renderExportPng() async {
      return (await tester.runAsync(() async {
        final page = controller.page!;
        final lease = await controller.loadImagesLeaseForPage(page);
        try {
          return await renderPagedPagePng(
            document: controller.meta,
            page: page,
            images: lease.images,
            raster: controller.currentRaster,
            pixelRatio: 1,
          );
        } finally {
          lease.release();
        }
      }))!;
    }

    // Add a real image element to page 0 so debugImageTokens exercises image
    // cache invalidation (vNext books render via RGBA without PNG snapshots).
    await tester.runAsync(() async {
      final png = File('${harness.dir.path}/scene-key-img.png')
        ..writeAsBytesSync(
          base64Decode(
            'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
          ),
        );
      final imgAsset = await repo.addAssetFromFile(
        controller.documentId,
        png.path,
        name: 'scene-key-img.png',
        mime: 'image/png',
        kind: 'image',
      );
      controller.addImageElement(
        assetId: imgAsset.id,
        aspectRatio: 1.0,
        center: const Offset(100, 100),
        infinite: false,
      );
      await controller.flush();
    });
    await tester.pumpAndSettle();
    final tokensBeforeImage = state.debugImageTokens;
    final recordsBeforeImage = state.staticPictureRecordCount;
    await tester.runAsync(() => controller.loadImagesForPage(controller.page!));
    await tester.pumpAndSettle();
    expect(state.debugImageTokens, isNotEmpty);
    if (tokensBeforeImage.isEmpty) {
      expect(state.staticPictureRecordCount, greaterThan(recordsBeforeImage));
    } else {
      expect(state.staticPictureRecordCount, recordsBeforeImage);
    }
    expect(
      state.debugStaticSceneKeyWouldMatch(imageTokens: state.debugImageTokens),
      isTrue,
    );
    expect(
      state.debugStaticSceneKeyWouldMatch(
        imageTokens: [...state.debugImageTokens, 'replacement:1'],
      ),
      isFalse,
    );
    final baselineExport = await renderExportPng();
    await tester.pumpAndSettle();
    final recordsBeforeOverlays = state.staticPictureRecordCount;
    final basePainter = _canvasPainter(tester);

    await tester.runAsync(() => controller.searchInBook('Hello'));
    await tester.pumpAndSettle();
    expect(controller.bookSearchStatus, BookSearchStatus.ready);
    expect(controller.currentPageSearchMatches, isNotEmpty);
    final searchPainter = _canvasPainter(tester);
    expect(searchPainter.shouldRepaint(basePainter), isTrue);
    expect(state.staticPictureRecordCount, recordsBeforeOverlays);

    controller.setReaderMode(false);
    await tester.pumpAndSettle();
    final editPainter = _canvasPainter(tester);
    expect(editPainter.shouldRepaint(searchPainter), isTrue);
    expect(state.staticPictureRecordCount, recordsBeforeOverlays);
    controller.setReaderMode(true);
    await tester.pumpAndSettle();

    controller.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    final preSelectionPainter = _canvasPainter(tester);
    final firstCenter = controller.currentTextLines.first.chars.first.quad.center;
    controller.beginTextSelection(firstCenter);
    await tester.pump();
    final selectionPainter = _canvasPainter(tester);
    expect(selectionPainter.shouldRepaint(preSelectionPainter), isTrue);
    expect(state.staticPictureRecordCount, recordsBeforeOverlays);

    final exportWithOverlays = await renderExportPng();
    expect(listEquals(baselineExport, exportWithOverlays), isTrue);

    controller.clearTextSelection();
    controller.setTool(EditorTool.hand);
    await tester.pumpAndSettle();
    final canvas = find.byKey(const ValueKey('meowo-canvas'));
    final swipeGesture = await tester.startGesture(tester.getCenter(canvas));
    await swipeGesture.moveBy(const Offset(-40, 0));
    await tester.pump();
    expect(state.staticPictureRecordCount, recordsBeforeOverlays);
    await swipeGesture.up();
    await tester.pumpAndSettle();

    controller.setTool(EditorTool.select);
    controller.addTextBox('Note', center: Offset.zero, infinite: false);
    await tester.pumpAndSettle();
    controller.clearSelection();
    await tester.pump();
    final afterBoxRecords = state.staticPictureRecordCount;
    final box = controller.page!.layers
        .expand((layer) => layer.elements)
        .whereType<TextElement>()
        .last;
    final beforeBoxSelect = _canvasPainter(tester);
    controller.selectAt(box.visualBounds.center);
    await tester.pump();
    final afterBoxSelect = _canvasPainter(tester);
    expect(afterBoxSelect.shouldRepaint(beforeBoxSelect), isTrue);
    expect(state.staticPictureRecordCount, afterBoxRecords);
    controller.clearSelection();
    controller.clearBookSearch();
    await tester.pumpAndSettle();
    await tester.runAsync(() => controller.flush());
  });

  testWidgets('continuous scroll is opt-in per book, toggles both ways and persists layout', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(
      tester,
      harness,
      writer: (file) => _writeManyPagePdf(file, 5),
    );
    final l10n = l10nOf(tester);

    // Default stays paged.
    expect(controller.readerLayout, ReaderLayout.paged);
    expect(find.byType(CanvasView), findsOneWidget);
    expect(find.byType(ReaderScrollView), findsNothing);

    await tester.tap(find.byKey(const ValueKey('reader-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reader-layout-paged')), findsOneWidget);
    expect(find.byKey(const ValueKey('reader-layout-scroll')), findsOneWidget);
    expect(find.byKey(const ValueKey('reader-layout-spread')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('reader-layout-scroll')));
    await tester.pumpAndSettle();

    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(find.byType(ReaderScrollView), findsOneWidget);
    expect(find.byType(CanvasView), findsNothing);
    expect(harness.repository.getSetting(readerLayoutSettingKey), 'scroll');
    expect(find.byKey(const ValueKey('reader-scroll-list')), findsOneWidget);
    expect(find.byKey(const ValueKey('reader-scrollbar')), findsOneWidget);
    expect(find.text(l10n.readingProgressFormat(1, 5)), findsOneWidget);
    final state = _scrollState(tester);
    expect(state.debugMetrics, isNotNull);
    expect(state.debugAnchorIndex, 0);
    expect(state.debugMountedTileCount, lessThan(5));
    expect(state.debugMountedTileCount, greaterThan(0));
    expect(find.byType(ReaderPageTile), findsWidgets);
    expect(state.debugStaticPictureRecordCount, greaterThan(0));

    // Focus lands on the scroll surface after the menu closes, so keyboard
    // scrolling works immediately without an extra tap.
    final beforeFocusScroll = state.debugScrollOffset;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(state.debugScrollOffset, greaterThan(beforeFocusScroll));

    // The menu now offers returning to paged view directly.
    await tester.tap(find.byKey(const ValueKey('reader-more')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reader-layout-paged')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('reader-layout-paged')));
    await tester.pumpAndSettle();
    expect(controller.readerLayout, ReaderLayout.paged);
    expect(find.byType(CanvasView), findsOneWidget);
    expect(find.byType(ReaderScrollView), findsNothing);
    expect(harness.repository.getSetting(readerLayoutSettingKey), 'paged');

    // Paged docs keep paged layout and do not offer the toggle in reader menus.
    controller.setReaderLayout(ReaderLayout.scroll);
    controller.setReaderMode(false);
    await tester.pumpAndSettle();
    expect(find.byType(CanvasView), findsOneWidget);
    await tester.runAsync(() async {
      final paged = harness.repository.createDocument(
        title: 'Paged doc',
        kind: DocumentKind.paged,
      );
      await harness.workspace.refresh();
      await harness.workspace.openDocument(paged.document.id);
    });
    await tester.pumpAndSettle();
    expect(harness.workspace.activeTab!.readerLayout, ReaderLayout.paged);
    expect(find.byType(CanvasView), findsOneWidget);
    expect(find.byType(ReaderScrollView), findsNothing);
  });

  testWidgets('continuous scroll restores saved layout and reading position without flash', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final docId = (await tester.runAsync(() async {
      final file = File('${harness.dir.path}/saved-scroll.pdf');
      _writeManyPagePdf(file, 5);
      final imported = await harness.repository.importBook(file.path);
      final opened = harness.repository.openDocument(imported.id);
      harness.repository.setSetting(readerLayoutSettingKey, 'scroll');
      harness.repository.setSetting(
        readingSettingKey(imported.id),
        jsonEncode({
          'v': 1,
          'pageId': opened.pages[2].id,
          'pageIndex': 2,
        }),
      );
      await harness.workspace.refresh();
      await harness.workspace.openDocument(imported.id);
      final active = harness.workspace.activeTab!;
      await active.loadReaderInfo();
      await active.loadCurrentPageReaderData();
      return imported.id;
    }))!;
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    final controller = harness.workspace.activeTab!;
    expect(controller.documentId, docId);
    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(controller.pageIndex, 2);
    expect(find.byType(ReaderScrollView), findsOneWidget);
    final state = _scrollState(tester);
    final metrics = state.debugMetrics!;
    expect(
      state.debugScrollOffset,
      closeTo(metrics.offsetForPage(2), 0.5),
    );
    expect(state.debugAnchorIndex, 2);
    expect(find.text(l10nOf(tester).readingProgressFormat(3, 5)), findsOneWidget);
  });

  testWidgets('continuous scroll drag and wheel update anchor/progress/setting with zero document saves', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _SaveCountingRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeManyPagePdf(file, 5),
    );
    final l10n = l10nOf(tester);
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    expect(repo.saveCalls, 0);
    expect(controller.pageIndex, 0);

    final scrollRect = tester.getRect(find.byType(ReaderScrollView));
    expect(state.debugMetrics!.maxScrollExtent, greaterThan(1000));
    await tester.drag(
      find.byKey(const ValueKey('reader-scroll-list')),
      const Offset(0, -900),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 200));
    expect(state.debugScrollOffset, greaterThan(700));
    expect(state.debugAnchorIndex, 1);
    expect(controller.pageIndex, 1);
    expect(find.text(l10n.readingProgressFormat(2, 5)), findsOneWidget);
    final saved = decodeReadingPosition(
      repo.getSetting(readingSettingKey(controller.documentId)),
    );
    expect(saved?.pageIndex, 1);
    expect(saved?.pageId, controller.pages[1].id);
    expect(repo.saveCalls, 0);
    expect(controller.hasUnsavedChanges, isFalse);

    // Return to the top and verify mouse wheel scrolling also moves the anchor.
    await state.scrollToPage(0);
    await tester.pump(const Duration(milliseconds: 200));
    expect(controller.pageIndex, 0);
    final pointer = TestPointer(9, PointerDeviceKind.mouse);
    final center = scrollRect.center;
    tester.binding.handlePointerEvent(pointer.hover(center));
    tester.binding.handlePointerEvent(pointer.scroll(const Offset(0, 900)));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 200));
    expect(state.debugScrollOffset, greaterThan(700));
    expect(controller.pageIndex, 1);
    expect(find.text(l10n.readingProgressFormat(2, 5)), findsOneWidget);
    expect(repo.saveCalls, 0);
  });

  testWidgets('continuous scroll disables edge/swipe turns, toggles chrome and hits links per tile', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(
      tester,
      harness,
      writer: _writeOutlinePdf,
    );
    final l10n = l10nOf(tester);
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    final pageLinkRect = tester.getRect(find.byType(ReaderScrollView));

    // Edge taps only toggle chrome; they never turn pages in scroll mode.
    await tester.tapAt(
      Offset(pageLinkRect.left + 12, pageLinkRect.center.dy),
    );
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 0);
    final hidden = tester.widget<IgnorePointer>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('reader-top-bar')),
            matching: find.byType(IgnorePointer),
          )
          .first,
    );
    expect(hidden.ignoring, isTrue);
    final blankPoint = _scrollPageToGlobal(
      tester,
      controller,
      0,
      const Offset(150, 200),
    );
    await tester.tapAt(blankPoint);
    await tester.pumpAndSettle();
    final visible = tester.widget<IgnorePointer>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('reader-top-bar')),
            matching: find.byType(IgnorePointer),
          )
          .first,
    );
    expect(visible.ignoring, isFalse);

    // Horizontal swipe does not turn pages or change vertical offset.
    final beforeSwipeOffset = state.debugScrollOffset;
    await tester.drag(
      find.byKey(const ValueKey('reader-scroll-list')),
      const Offset(-300, 0),
    );
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 0);
    expect(state.debugScrollOffset, closeTo(beforeSwipeOffset, 0.5));

    final links = controller.readerLinksForDocumentPage(0);
    final external = links.firstWhere((link) => link.external);
    final metricsForLinks = state.debugMetrics!;
    final linkContentY = metricsForLinks.offsetForPage(0) +
        external.rect.center.dy * metricsForLinks.scaleFor(0);
    final targetOffset = (linkContentY - 450)
        .clamp(0.0, metricsForLinks.maxScrollExtent)
        .toDouble();
    state.scrollController!.jumpTo(targetOffset);
    await tester.pump();
    await tester.tapAt(
      _scrollPageToGlobal(tester, controller, 0, external.rect.center),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text(external.uri), findsOneWidget);
    expect(controller.pageIndex, 0);
    final stillVisible = tester.widget<IgnorePointer>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('reader-top-bar')),
            matching: find.byType(IgnorePointer),
          )
          .first,
    );
    expect(stillVisible.ignoring, isFalse);
    await tester.tap(find.widgetWithText(TextButton, l10n.close));
    await tester.pumpAndSettle();

    final internal = links.firstWhere(
      (link) => !link.external && link.pageIndex == 1,
    );
    await tester.tapAt(
      _scrollPageToGlobal(tester, controller, 0, internal.rect.center),
    );
    await _pumpUntil(tester, () => controller.pageIndex == 1);
    await tester.pumpAndSettle();
    final metrics = state.debugMetrics!;
    expect(state.debugScrollOffset, closeTo(metrics.offsetForPage(1), 0.5));
    expect(state.debugAnchorIndex, 1);
    expect(find.text(l10n.readingProgressFormat(2, 2)), findsOneWidget);
    final afterLinkChrome = tester.widget<IgnorePointer>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('reader-top-bar')),
            matching: find.byType(IgnorePointer),
          )
          .first,
    );
    expect(afterLinkChrome.ignoring, isFalse);
  });

  testWidgets('continuous scroll keeps live overlays out of the static picture and updates search navigation', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _ControlledVectorRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeManyPagePdf(file, 3),
    );
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    bool assetsIdle() {
      for (final page in controller.pages) {
        final assetId = page.sourceAssetId;
        if (assetId != null && controller.assetCache.isPending(assetId)) {
          return false;
        }
      }
      return true;
    }

    await _pumpUntil(
      tester,
      () =>
          controller.readerRasterForPage(controller.pages[0].id) != null &&
          controller.readerRasterForPage(controller.pages[1].id) != null &&
          controller.debugReaderVectorInFlight == 0 &&
          assetsIdle(),
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    final records = state.debugStaticPictureRecordCount;
    expect(records, greaterThan(0));
    expect(
      find.byKey(
        ValueKey(
          'reader-page-overlay-${controller.documentId}-${controller.pages[0].id}',
        ),
      ),
      findsOneWidget,
    );

    controller.applyExternalMeta(title: 'Renamed', updatedAt: 123);
    await tester.pumpAndSettle();
    expect(state.debugStaticPictureRecordCount, records);

    unawaited(controller.searchInBook('text'));
    await _pumpUntil(
      tester,
      () => controller.bookSearchStatus == BookSearchStatus.ready,
    );
    await tester.pumpAndSettle();
    expect(controller.bookSearchResult!.matches, isNotEmpty);
    expect(state.debugStaticPictureRecordCount, records);
    await controller.goToSearchMatch(0);
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 0);
    expect(state.debugStaticPictureRecordCount, records);
  });

  testWidgets('continuous scroll handles keys, hidden chrome focus exclusion, annotate and select-text switches', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(
      tester,
      harness,
      writer: (file) => _writeManyPagePdf(file, 5),
    );
    final l10n = l10nOf(tester);
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    final initialOffset = state.debugScrollOffset;

    Future<void> focusScroll() async {
      Focus.of(tester.element(find.byType(ReaderScrollView))).requestFocus();
      await tester.pump();
    }

    await focusScroll();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    expect(state.debugScrollOffset, closeTo(initialOffset + 120, 0.5));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    expect(state.debugScrollOffset, closeTo(initialOffset, 0.5));
    // Zooming in and resetting with '=' then '0' restores the initial offset.
    await tester.sendKeyEvent(LogicalKeyboardKey.equal);
    await tester.sendKeyEvent(LogicalKeyboardKey.digit0);
    await tester.pump();
    expect(state.scrollZoom, closeTo(1.0, 0.01));
    expect(state.debugScrollOffset, closeTo(initialOffset, 0.5));

    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 1);
    expect(state.debugScrollOffset, closeTo(state.debugMetrics!.offsetForPage(1), 0.5));

    await focusScroll();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 2);
    await focusScroll();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 1);
    await focusScroll();
    await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 0);

    await focusScroll();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('book-search-sheet')), findsOneWidget);
    Navigator.of(tester.element(find.byKey(const ValueKey('book-search-sheet')))).pop();
    await tester.pumpAndSettle();

    // Hidden chrome is excluded from focus traversal; Escape restores it.
    final scrollRect = tester.getRect(find.byType(ReaderScrollView));
    await tester.tapAt(scrollRect.center);
    await tester.pumpAndSettle();
    final hidden = tester.widget<IgnorePointer>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('reader-top-bar')),
            matching: find.byType(IgnorePointer),
          )
          .first,
    );
    expect(hidden.ignoring, isTrue);
    for (var i = 0; i < 10; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focusContext = FocusManager.instance.primaryFocus?.context;
      if (focusContext == null) continue;
      expect(focusContext.findAncestorWidgetOfExactType<ReaderTopChrome>(), isNull);
      expect(focusContext.findAncestorWidgetOfExactType<ReaderBottomChrome>(), isNull);
    }
    await focusScroll();
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    final restored = tester.widget<IgnorePointer>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('reader-top-bar')),
            matching: find.byType(IgnorePointer),
          )
          .first,
    );
    expect(restored.ignoring, isFalse);

    // Annotate commits the anchor before leaving to the paged editor.
    state.scrollBy(900);
    await tester.pump();
    expect(state.debugAnchorIndex, 1);
    await tester.tap(find.byKey(const ValueKey('reader-annotate')));
    await tester.pumpAndSettle();
    expect(controller.readerMode, isFalse);
    expect(controller.pageIndex, 1);
    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(find.byType(CanvasView), findsOneWidget);
    expect(find.byType(ReaderScrollView), findsNothing);

    // Re-entering reading mode restores the continuous scroll at that page.
    await tester.tap(find.byKey(const ValueKey('editor-reading-mode')));
    await tester.pumpAndSettle();
    expect(find.byType(ReaderScrollView), findsOneWidget);
    expect(controller.readerMode, isTrue);
    final resumed = _scrollState(tester);
    expect(
      resumed.debugScrollOffset,
      closeTo(resumed.debugMetrics!.offsetForPage(1), 0.5),
    );

    // T switches to scroll text selection at the current page without leaving scroll.
    Focus.of(tester.element(find.byType(ReaderScrollView))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    await tester.pumpAndSettle();
    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(controller.tool, EditorTool.textSelect);
    expect(controller.pageIndex, 1);
    expect(find.byType(ReaderScrollView), findsOneWidget);
    expect(find.byType(CanvasView), findsNothing);
    await _pumpUntil(
      tester,
      () => controller.readerTextLinesForDocumentPage(1).isNotEmpty,
    );
    final firstChar = controller.readerTextLinesForDocumentPage(1).first.chars.first;
    await tester.tapAt(_scrollPageToGlobal(tester, controller, 1, firstChar.quad.center));
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    expect(find.byKey(const ValueKey('text-selection-bar')), findsOneWidget);
    controller.clearTextSelection();
    controller.setTool(EditorTool.hand);
    await tester.pumpAndSettle();

    // The More menu Select Text action also stays in scroll at the current page.
    await tester.tap(find.byKey(const ValueKey('reader-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.readerSelectText));
    await tester.pumpAndSettle();
    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(controller.tool, EditorTool.textSelect);
    expect(controller.pageIndex, 1);
    expect(find.byType(ReaderScrollView), findsOneWidget);
    expect(find.byType(CanvasView), findsNothing);
    await tester.runAsync(() => controller.flush());
  });

  testWidgets('continuous scroll navigates via buttons, outline, bookmarks, page picker and handles notes safely', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(
      tester,
      harness,
      writer: _writeOutlinePdf,
    );
    final l10n = l10nOf(tester);
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    final metrics = state.debugMetrics!;
    expect(controller.pageIndex, 0);
    expect(controller.nextSummary, isNotNull);

    await tester.tap(find.byKey(const ValueKey('reader-next')));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 1);
    expect(state.debugScrollOffset, closeTo(metrics.offsetForPage(1), 0.5));
    expect(state.debugAnchorIndex, 1);
    expect(find.text(l10n.readingProgressFormat(2, 2)), findsOneWidget);
    final nextButton = tester.widget<IconButton>(
      find.byKey(const ValueKey('reader-next')),
    );
    expect(nextButton.onPressed, isNull);
    await tester.tap(find.byKey(const ValueKey('reader-prev')));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 0);
    expect(state.debugScrollOffset, closeTo(metrics.offsetForPage(0), 0.5));

    // External controller navigation jumps to the exact target page.
    await controller.goToPage(1);
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 1);
    expect(state.debugScrollOffset, closeTo(metrics.offsetForPage(1), 0.5));

    // Bookmark toggles the committed anchor page and jumps via the sheet.
    expect(controller.isPageBookmarked(controller.pages[1].id), isFalse);
    await tester.tap(find.byKey(const ValueKey('reader-bookmark')));
    await tester.pumpAndSettle();
    expect(controller.isPageBookmarked(controller.pages[1].id), isTrue);
    controller.toggleBookmark(controller.pages[0].id);
    await _openReaderBookmarks(tester);
    await tester.tap(
      find.byKey(ValueKey('bookmark-item-${controller.pages[0].id}')),
    );
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 0);
    expect(state.debugScrollOffset, closeTo(metrics.offsetForPage(0), 0.5));

    // Page picker jump.
    await tester.tap(find.byKey(const ValueKey('reader-page-button')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('page-jump-field')), '2');
    await tester.tap(find.byKey(const ValueKey('page-jump-go')));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 1);
    final dockedJumpMetrics = state.debugMetrics!;
    expect(
      state.debugScrollOffset,
      closeTo(
        dockedJumpMetrics
            .offsetForPage(1)
            .clamp(0.0, state.scrollController!.position.maxScrollExtent),
        0.5,
      ),
    );
    await tester.tap(find.byKey(const ValueKey('page-picker-close')));
    await tester.pumpAndSettle();

    // Page text uses the committed anchor page.
    await tester.tap(find.byKey(const ValueKey('reader-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.readerPageText));
    await tester.pumpAndSettle();
    final content = tester.widget<SelectableText>(
      find.byKey(const ValueKey('page-text-content')),
    );
    expect(content.data, contains('Page Two'));
    await tester.tap(find.byTooltip(l10n.close));
    await tester.pumpAndSettle();

    // Outline jump.
    await tester.tap(find.byKey(const ValueKey('reader-outline')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('nav-tab-outline')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('outline-sheet')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('outline-toggle-0')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('outline-node-0/0')));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 1);
    final dockedMetrics = state.debugMetrics!;
    expect(
      state.debugScrollOffset,
      closeTo(
        dockedMetrics
            .offsetForPage(1)
            .clamp(0.0, state.scrollController!.position.maxScrollExtent),
        0.5,
      ),
    );
    await tester.tap(find.byKey(const ValueKey('page-picker-close')));
    await tester.pumpAndSettle();

    // Inserting and deleting a note page rebuilds extents safely.
    expect(controller.addPageAfterCurrent(), isTrue);
    await tester.pumpAndSettle();
    expect(controller.pages.length, 3);
    expect(controller.pageIndex, 2);
    expect(controller.pages[2].isNotePage, isTrue);
    final noteMetrics = state.debugMetrics!;
    expect(
      state.debugScrollOffset,
      closeTo(noteMetrics.offsetForPage(2), 0.5),
    );
    expect(
      find.byKey(
        ValueKey('reader-page-${controller.documentId}-${controller.pages[2].id}'),
      ),
      findsOneWidget,
    );
    expect(controller.addPageAfterCurrent(), isTrue);
    await tester.pumpAndSettle();
    expect(controller.pages.length, 4);
    expect(controller.pageIndex, 3);
    final secondNoteId = controller.pages[3].id;
    expect(controller.reorderPage(2, 3), isTrue);
    await tester.pumpAndSettle();
    expect(controller.pages[2].id, secondNoteId);
    expect(controller.pageIndex, 2);
    expect(state.debugAnchorIndex, 2);
    expect(
      state.debugScrollOffset,
      closeTo(state.debugMetrics!.offsetForPage(2), 0.5),
    );
    expect(controller.deleteCurrentPage(), isTrue);
    await tester.pumpAndSettle();
    expect(controller.pages.length, 3);
    expect(controller.pageIndex, 2);
    expect(state.debugAnchorIndex, 2);
    expect(controller.deleteCurrentPage(), isTrue);
    await tester.pumpAndSettle();
    expect(controller.pages.length, 2);
    expect(controller.pageIndex, 1);
    final afterDeleteMetrics = state.debugMetrics!;
    expect(
      state.debugScrollOffset,
      closeTo(afterDeleteMetrics.offsetForPage(1), 0.5),
    );
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => controller.flush());
    await tester.pump();
  });

  testWidgets('continuous scroll is fully usable read-only without writing settings', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final docId = (await tester.runAsync(() async {
      final file = File('${harness.dir.path}/readonly-scroll.pdf');
      _writeOutlinePdf(file);
      final imported = await harness.repository.importBook(file.path);
      var status = await harness.repository.getBookIndexStatus(imported.id);
      while (!status.done) {
        status = await harness.repository.indexBookPagesStep(
          imported.id,
          batchSize: 16,
        );
      }
      return imported.id;
    }))!;
    final second = await _openReadOnlyCopy(tester, harness, docId);
    addTearDown(() async {
      second.workspace.dispose();
      second.core.close();
    });
    await tester.pumpWidget(MeowoApp(workspace: second.workspace));
    await tester.pumpAndSettle();
    final controller = second.controller;
    final l10n = l10nOf(tester);
    expect(controller.readOnly, isTrue);
    expect(harness.repository.getSetting(readerLayoutSettingKey), isNull);

    await _enableScrollLayout(tester);
    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(find.byType(ReaderScrollView), findsOneWidget);
    expect(harness.repository.getSetting(readerLayoutSettingKey), isNull);
    final bookmarkButton = tester.widget<IconButton>(
      find.byKey(const ValueKey('reader-bookmark')),
    );
    expect(bookmarkButton.onPressed, isNull);
    expect(controller.toggleBookmark(controller.pages.first.id), 'workspace_read_only');

    // Read-only text selection works in scroll without writing settings.
    controller.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    expect(controller.readerLayout, ReaderLayout.scroll);
    await _pumpUntil(
      tester,
      () => controller.readerTextLinesForDocumentPage(0).isNotEmpty,
    );
    final readOnlyLine = controller.readerTextLinesForDocumentPage(0).first;
    await tester.tapAt(
      _scrollPageToGlobal(
        tester,
        controller,
        0,
        readOnlyLine.chars.first.quad.center,
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    expect(find.byKey(const ValueKey('text-selection-bar')), findsOneWidget);
    expect(controller.selectedText, isNotEmpty);
    controller.clearTextSelection();
    controller.setTool(EditorTool.hand);
    await tester.pumpAndSettle();
    expect(controller.readerLayout, ReaderLayout.scroll);

    final state = _scrollState(tester);
    await tester.tap(find.byKey(const ValueKey('reader-next')));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 1);
    expect(state.debugScrollOffset, closeTo(state.debugMetrics!.offsetForPage(1), 0.5));
    expect(find.text(l10n.readingProgressFormat(2, 2)), findsOneWidget);
    expect(harness.repository.getSetting(readingSettingKey(docId)), isNull);

    // Read-only search, page text, outline and link flows use the committed
    // anchor without writing any settings.
    await tester.tap(find.byKey(const ValueKey('reader-search')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('book-search-field')), 'Hello');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await _pumpUntil(
      tester,
      () => controller.bookSearchStatus == BookSearchStatus.ready,
    );
    expect(find.byKey(const ValueKey('search-match-0')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('search-match-0')));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('book-search-sheet')), findsNothing);
    expect(controller.pageIndex, 0);
    final readOnlyMatchPoint = readerSearchMatchPagePoint(
      controller.bookSearchResult!.matches[0],
    );
    expect(readOnlyMatchPoint, isNotNull);
    expect(
      state.debugScrollOffset,
      closeTo(
        state.debugMetrics!.offsetForPagePointAtReadingLine(
          0,
          readOnlyMatchPoint!,
        ),
        0.5,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('reader-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.readerPageText));
    await tester.pumpAndSettle();
    final pageText = tester.widget<SelectableText>(
      find.byKey(const ValueKey('page-text-content')),
    );
    expect(pageText.data, contains('Hello Vector'));
    await tester.tap(find.byTooltip(l10n.close));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('reader-outline')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('nav-tab-outline')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('outline-sheet')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('outline-node-0')));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 0);
    expect(find.byKey(const ValueKey('outline-sheet')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('page-picker-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('outline-sheet')), findsNothing);

    final links = controller.readerLinksForDocumentPage(0);
    final external = links.firstWhere((link) => link.external);
    final linkMetrics = state.debugMetrics!;
    final linkContentY = linkMetrics.offsetForPage(0) +
        external.rect.center.dy * linkMetrics.scaleFor(0);
    state.scrollController!.jumpTo(
      (linkContentY - 450).clamp(0.0, linkMetrics.maxScrollExtent).toDouble(),
    );
    await tester.pump();
    await tester.tapAt(
      _scrollPageToGlobal(tester, controller, 0, external.rect.center),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text(external.uri), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, l10n.close));
    await tester.pumpAndSettle();
    final internal = links.firstWhere(
      (link) => !link.external && link.pageIndex == 1,
    );
    await tester.tapAt(
      _scrollPageToGlobal(tester, controller, 0, internal.rect.center),
    );
    await _pumpUntil(tester, () => controller.pageIndex == 1);
    await tester.pumpAndSettle();
    expect(harness.repository.getSetting(readingSettingKey(docId)), isNull);
    expect(harness.repository.getSetting(readerLayoutSettingKey), isNull);

    // Page text on the second page still works read-only.
    await tester.tap(find.byKey(const ValueKey('reader-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.readerPageText));
    await tester.pumpAndSettle();
    final pageTwoText = tester.widget<SelectableText>(
      find.byKey(const ValueKey('page-text-content')),
    );
    expect(pageTwoText.data, contains('Page Two'));
    await tester.tap(find.byTooltip(l10n.close));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('reader-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reader-layout-paged')));
    await tester.pumpAndSettle();
    expect(controller.readerLayout, ReaderLayout.paged);
    expect(find.byType(CanvasView), findsOneWidget);
    expect(harness.repository.getSetting(readerLayoutSettingKey), isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('save failure blocks entering continuous scroll until edits commit', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _FailSaveRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeManyPagePdf(file, 3),
    );
    final l10n = l10nOf(tester);
    expect(controller.addPageAfterCurrent(), isTrue);
    repo.failSave = true;
    expect(await controller.flush(), isFalse);
    expect(controller.saveStatus, SaveStatus.failed);
    expect(controller.hasUnsavedChanges, isTrue);

    await _enableScrollLayout(tester);
    expect(controller.readerLayout, ReaderLayout.paged);
    expect(find.byType(ReaderScrollView), findsNothing);
    expect(find.byType(CanvasView), findsOneWidget);
    expect(controller.saveStatus, SaveStatus.failed);
    expect(controller.hasUnsavedChanges, isTrue);
    expect(find.byKey(const ValueKey('reader-save-failed')), findsOneWidget);
    expect(find.text(l10n.saveFailedBody), findsOneWidget);

    repo.failSave = false;
    await tester.tap(find.byKey(const ValueKey('reader-save-failed')));
    await tester.pumpAndSettle();
    expect(controller.saveStatus, SaveStatus.saved);
    expect(controller.hasUnsavedChanges, isFalse);
    await _enableScrollLayout(tester);
    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(find.byType(ReaderScrollView), findsOneWidget);
    await tester.pump(const Duration(seconds: 6));
  });

  testWidgets('continuous scroll page load failure shows retry placeholder and recovers', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _FailingPageRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeManyPagePdf(file, 4),
    );
    final secondId = controller.pages[1].id;
    repo.failingPageIds.add(secondId);
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    final metrics = state.debugMetrics!;
    state.scrollController!.jumpTo(metrics.offsetForPage(1));
    await tester.pump();
    final errorKey = ValueKey(
      'reader-page-error-${controller.documentId}-$secondId',
    );
    await _pumpUntil(
      tester,
      () => find.byKey(errorKey).evaluate().isNotEmpty,
    );
    expect(controller.peekReaderPage(1), isNull);
    final retryKey = ValueKey(
      'reader-page-retry-${controller.documentId}-$secondId',
    );
    expect(find.byKey(retryKey), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    final failedLoads = controller.debugReaderPageLoads;
    controller.applyExternalMeta(title: 'Rebuild', updatedAt: 42);
    await tester.pumpAndSettle();
    expect(controller.debugReaderPageLoads, failedLoads);
    expect(find.byKey(errorKey), findsOneWidget);
    final scrollRect = tester.getRect(find.byType(ReaderScrollView));
    await tester.tapAt(scrollRect.center);
    await tester.pumpAndSettle();
    expect(controller.debugReaderPageLoads, failedLoads);
    expect(find.byKey(errorKey), findsOneWidget);
    tester.view.physicalSize = const Size(820, 900);
    await tester.pumpAndSettle();
    expect(controller.debugReaderPageLoads, failedLoads);
    expect(find.byKey(errorKey), findsOneWidget);
    tester.view.physicalSize = const Size(800, 900);
    await tester.pumpAndSettle();
    repo.failingPageIds.remove(secondId);
    await tester.tap(find.byKey(retryKey));
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () =>
          find
              .byKey(
                ValueKey(
                  'reader-page-static-${controller.documentId}-$secondId',
                ),
              )
              .evaluate()
              .isNotEmpty,
    );
    expect(controller.peekReaderPage(1), isNotNull);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 200));
  });

  testWidgets('continuous scroll vector fallback shows PNG page and failed/upgraded vectors stay safe', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _ControlledVectorRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final completer = Completer<RenderedRgbaBytes?>();
    repo.rasterCompleter = completer;
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeManyPagePdf(file, 3),
    );
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    final page0Id = controller.pages[0].id;
    await _pumpUntil(
      tester,
      () =>
          find
              .byKey(
                ValueKey('reader-page-static-${controller.documentId}-$page0Id'),
              )
              .evaluate()
              .isNotEmpty,
    );
    expect(controller.readerRasterForPage(page0Id), isNull);
    expect(find.byKey(const ValueKey('meowo-canvas')), findsNothing);
    final recordsBefore = state.debugStaticPictureRecordCount;
    completer.complete(_syntheticRgba());
    repo.rasterCompleter = null;
    await _pumpUntil(
      tester,
      () =>
          controller.debugReaderVectorInFlight == 0 &&
          controller.readerRasterForPage(page0Id) != null,
    );
    await tester.pumpAndSettle();
    expect(state.debugStaticPictureRecordCount, greaterThan(recordsBefore));
    expect(
      find.byKey(
        ValueKey('reader-page-static-${controller.documentId}-$page0Id'),
      ),
      findsOneWidget,
    );

    // A failing vector repository keeps the PNG fallback and never crashes.
    final failHarness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => failHarness.dispose());
    final failingRepo = _FailingVectorRepository(
      core: failHarness.core,
      libraryRoot: failHarness.dir.path,
    );
    final failController = await _openBookWithRepository(
      tester,
      failHarness,
      failingRepo,
      writer: (file) => _writeManyPagePdf(file, 2),
    );
    await _enableScrollLayout(tester);
    await tester.pumpAndSettle();
    final failPage0 = failController.pages[0].id;
    expect(failController.readerRasterForPage(failPage0), isNull);
    expect(failController.debugReaderScrollVectorUnavailable(failPage0), isTrue);
    expect(
      find.byKey(
        ValueKey('reader-page-static-${failController.documentId}-$failPage0'),
      ),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('continuous scroll stored-text search with empty quads navigates safely and shows notice', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(
      tester,
      harness,
      encryptedFixture: true,
    );
    await _enableScrollLayout(tester);
    expect(find.byType(ReaderScrollView), findsOneWidget);
    final stored = controller.page!.textContent.trim();
    expect(stored, isNotEmpty);
    final query = stored.split(RegExp(r'\s+')).first;
    unawaited(controller.searchInBook(query));
    await _pumpUntil(
      tester,
      () => controller.bookSearchStatus == BookSearchStatus.ready,
    );
    final result = controller.bookSearchResult!;
    expect(result.textOnly, isTrue);
    expect(result.matches, isNotEmpty);
    expect(result.matches.every((match) => match.quads.isEmpty), isTrue);
    expect(await controller.goToSearchMatch(0), isTrue);
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 0);
    expect(find.byType(ReaderScrollView), findsOneWidget);
    final storedState = _scrollState(tester);
    final storedMetrics = storedState.debugMetrics!;
    expect(
      storedState.debugScrollOffset,
      closeTo(
        storedMetrics
            .offsetForPage(controller.pageIndex)
            .clamp(0.0, storedMetrics.maxScrollExtent),
        0.5,
      ),
    );

    await tester.tap(find.byKey(const ValueKey('reader-search')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('book-search-text-only-notice')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('search-match-0')));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('book-search-sheet')), findsNothing);
    expect(find.byType(ReaderScrollView), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('continuous scroll switching tabs resets scroll position and timers', (tester) async {
    _setSurface(tester, const Size(1000, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final ids = (await tester.runAsync(() async {
      harness.repository.setSetting(readerLayoutSettingKey, 'scroll');
      final ids = <String>[];
      for (var i = 0; i < 2; i++) {
        final file = File('${harness.dir.path}/scroll-tab-$i.pdf');
        _writeManyPagePdf(file, 4);
        final imported = await harness.repository.importBook(file.path);
        ids.add(imported.id);
      }
      await harness.workspace.refresh();
      await harness.workspace.openDocument(ids[0]);
      final active = harness.workspace.activeTab!;
      await active.loadReaderInfo();
      await active.loadCurrentPageReaderData();
      return ids;
    }))!;
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    final first = harness.workspace.activeTab!;
    expect(first.readerLayout, ReaderLayout.scroll);
    expect(find.byType(ReaderScrollView), findsOneWidget);
    final firstState = _scrollState(tester);
    firstState.scrollBy(1100);
    await tester.pump();
    expect(firstState.debugAnchorIndex, 1);

    await tester.runAsync(() async {
      await harness.workspace.openDocument(ids[1]);
      final next = harness.workspace.activeTab!;
      await next.loadReaderInfo();
      await next.loadCurrentPageReaderData();
    });
    await tester.pumpAndSettle();
    final second = harness.workspace.activeTab!;
    expect(second.documentId, ids[1]);
    expect(second.readerLayout, ReaderLayout.scroll);
    expect(second.pageIndex, 0);
    expect(find.byType(ReaderScrollView), findsOneWidget);
    final secondState = _scrollState(tester);
    expect(secondState.debugAnchorIndex, 0);
    expect(
      secondState.debugScrollOffset,
      closeTo(secondState.debugMetrics!.offsetForPage(0), 0.5),
    );
    // Switching away committed the outgoing controller's pending scroll
    // anchor and reading position before the timer was cancelled.
    expect(first.pageIndex, 1);
    final savedFirst = decodeReadingPosition(
      harness.repository.getSetting(readingSettingKey(first.documentId)),
    );
    expect(savedFirst?.pageIndex, 1);
    expect(savedFirst?.pageId, first.pages[1].id);

    // Returning to the old tab restores its page/progress/scroll position.
    await tester.runAsync(() async {
      await harness.workspace.activateTab(first);
    });
    await tester.pumpAndSettle();
    expect(harness.workspace.activeTab, same(first));
    expect(find.byType(ReaderScrollView), findsOneWidget);
    expect(first.pageIndex, 1);
    final restoredState = _scrollState(tester);
    expect(restoredState.debugAnchorIndex, 1);
    expect(
      restoredState.debugScrollOffset,
      closeTo(restoredState.debugMetrics!.offsetForPage(1), 0.5),
    );
    expect(
      find.text(l10nOf(tester).readingProgressFormat(2, 4)),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 200));
  });

  testWidgets('continuous scroll fits narrow 200% text and handles one-page bounds', (tester) async {
    _setSurface(tester, const Size(360, 800), textScale: 2.0);
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(
      tester,
      harness,
      writer: (file) => _writeManyPagePdf(file, 4),
    );
    await _enableScrollLayout(tester);
    expect(find.byType(ReaderScrollView), findsOneWidget);
    expect(tester.takeException(), isNull);
    final semantics = tester.ensureSemantics();
    final semanticsLabel =
        '${l10nOf(tester).readingProgressFormat(1, 4)} · ${l10nOf(tester).sourcePageLabel}';
    expect(find.bySemanticsLabel(semanticsLabel), findsWidgets);
    semantics.dispose();
    final state = _scrollState(tester);
    await state.scrollToPage(3);
    await tester.pump(const Duration(milliseconds: 200));
    expect(controller.pageIndex, 3);
    expect(tester.takeException(), isNull);

    final singleHarness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => singleHarness.dispose());
    _setSurface(tester, const Size(800, 900));
    final single = await _openTestBook(
      tester,
      singleHarness,
      writer: (file) => _writeManyPagePdf(file, 1),
    );
    await _enableScrollLayout(tester);
    expect(single.pages.length, 1);
    expect(find.byType(ReaderPageTile), findsOneWidget);
    final prev = tester.widget<IconButton>(
      find.byKey(const ValueKey('reader-prev')),
    );
    final next = tester.widget<IconButton>(
      find.byKey(const ValueKey('reader-next')),
    );
    expect(prev.onPressed, isNull);
    expect(next.onPressed, isNull);
    await tester.drag(
      find.byKey(const ValueKey('reader-scroll-list')),
      const Offset(0, -300),
    );
    await tester.pumpAndSettle();
    expect(single.pageIndex, 0);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 200));
  });

  testWidgets('continuous scroll handles short landscape viewport and resize preserves the current page', (tester) async {
    _setSurface(tester, const Size(640, 340));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(
      tester,
      harness,
      writer: (file) => _writeManyPagePdf(file, 4),
    );
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    expect(find.byType(ReaderScrollView), findsOneWidget);
    expect(state.debugMetrics!.viewport, const Size(640, 340));
    expect(state.debugMetrics!.pageWidth, 640 - 32);
    final beforeDragOffset = state.debugScrollOffset;
    await tester.drag(
      find.byKey(const ValueKey('reader-scroll-list')),
      const Offset(0, -500),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 200));
    expect(state.debugScrollOffset, greaterThan(beforeDragOffset));
    expect(tester.takeException(), isNull);

    // Rotate/resize to a wider viewport and preserve the reading anchor page.
    await controller.goToPage(1);
    await tester.pumpAndSettle();
    expect(state.debugAnchorIndex, 1);
    tester.view.physicalSize = const Size(1000, 700);
    await tester.pumpAndSettle();
    expect(state.debugMetrics!.viewport, const Size(1000, 700));
    expect(state.debugMetrics!.pageWidth, kReaderScrollMaxContentWidth);
    expect(state.debugAnchorIndex, 1);
    expect(controller.pageIndex, 1);
    final newMetrics = state.debugMetrics!;
    expect(
      state.debugScrollOffset,
      greaterThan(
        newMetrics.offsetForPage(1) -
            newMetrics.viewport.height * kReaderScrollReadingLineFraction,
      ),
    );
    expect(
      state.debugScrollOffset,
      lessThan(newMetrics.offsetForPage(1) + newMetrics.extentFor(1)),
    );
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 200));
  });

  testWidgets('continuous scroll short wide pages clamp bottom anchor and navigate all pages stably', (tester) async {
    _setSurface(tester, const Size(360, 800));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(
      tester,
      harness,
      writer: (file) =>
          _writeManyPagePdf(file, 5, width: 800, height: 450),
    );
    final l10n = l10nOf(tester);
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    final metrics = state.debugMetrics!;
    expect(metrics.pageWidth, 328);
    expect(metrics.maxScrollExtent, lessThan(metrics.offsetForPage(2)));
    expect(metrics.anchorPageForScrollOffset(metrics.maxScrollExtent), 4);

    await tester.drag(
      find.byKey(const ValueKey('reader-scroll-list')),
      const Offset(0, -2000),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 200));
    expect(state.debugScrollOffset, closeTo(metrics.maxScrollExtent, 0.5));
    expect(state.debugAnchorIndex, 4);
    expect(controller.pageIndex, 4);
    expect(find.text(l10n.readingProgressFormat(5, 5)), findsOneWidget);
    expect(
      tester.widget<IconButton>(find.byKey(const ValueKey('reader-next'))).onPressed,
      isNull,
    );

    // Explicit jumps preserve the requested target even when the scroll offset
    // is clamped at maxScrollExtent, and step buttons/keys stay stable.
    await controller.goToPage(3);
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 3);
    expect(state.debugAnchorIndex, 3);
    expect(state.debugPinnedAnchorIndex, 3);
    expect(state.debugScrollOffset, closeTo(metrics.maxScrollExtent, 0.5));
    expect(find.text(l10n.readingProgressFormat(4, 5)), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('reader-next')));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 4);
    expect(state.debugAnchorIndex, 4);
    await tester.tap(find.byKey(const ValueKey('reader-prev')));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 3);
    expect(state.debugAnchorIndex, 3);
    await tester.tap(find.byKey(const ValueKey('reader-prev')));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 2);
    expect(state.debugAnchorIndex, 2);
    expect(state.debugPinnedAnchorIndex, 2);

    Future<void> focusScroll() async {
      Focus.of(tester.element(find.byType(ReaderScrollView))).requestFocus();
      await tester.pump();
    }

    await focusScroll();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 3);
    expect(state.debugAnchorIndex, 3);
    await focusScroll();
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 4);
    expect(state.debugAnchorIndex, 4);
    await focusScroll();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.shiftLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.space);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.shiftLeft);
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 3);
    expect(state.debugAnchorIndex, 3);
    await focusScroll();
    await tester.sendKeyEvent(LogicalKeyboardKey.pageDown);
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 4);
    expect(state.debugAnchorIndex, 4);
    await focusScroll();
    await tester.sendKeyEvent(LogicalKeyboardKey.pageUp);
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 3);
    expect(state.debugAnchorIndex, 3);

    await controller.goToPage(1);
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 1);
    expect(state.debugAnchorIndex, 1);
    expect(state.debugPinnedAnchorIndex, 1);
    expect(
      state.debugScrollOffset,
      closeTo(metrics.offsetForPage(1), 0.5),
    );
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 200));
  });

  testWidgets('continuous scroll ignores editing shortcuts and never mutates the document', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _SaveCountingRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeManyPagePdf(file, 3),
    );
    controller.addStroke(
      const [Offset(10, 10), Offset(60, 60)],
      const [1, 1],
      false,
    );
    controller.addTextBox('clip', center: const Offset(20, 20), infinite: false);
    controller.setTool(EditorTool.select);
    controller.selectAll();
    controller.copySelection();
    expect(controller.canPaste, isTrue);
    expect(await controller.flush(), isTrue);
    final saveCallsBeforeScroll = repo.saveCalls;
    final annotationCount = controller.page!.annotationCount;
    expect(saveCallsBeforeScroll, greaterThan(0));

    await _enableScrollLayout(tester);
    expect(controller.readerLayout, ReaderLayout.scroll);
    final state = _scrollState(tester);
    expect(state.debugAnchorIndex, 0);
    expect(controller.canUndo, isTrue);
    expect(controller.canPaste, isTrue);
    expect(controller.hasUnsavedChanges, isFalse);

    Focus.of(tester.element(find.byType(ReaderScrollView))).requestFocus();
    await tester.pump();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyV);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.delete);
    await tester.sendKeyEvent(LogicalKeyboardKey.backspace);
    await tester.pumpAndSettle();

    expect(controller.pageIndex, 0);
    expect(state.debugAnchorIndex, 0);
    expect(controller.page!.annotationCount, annotationCount);
    expect(controller.canUndo, isTrue);
    expect(controller.canPaste, isTrue);
    expect(controller.hasUnsavedChanges, isFalse);
    expect(repo.saveCalls, saveCallsBeforeScroll);
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 200));
  });

  testWidgets('continuous scroll annotate schedules paged vector for current page', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _ControlledVectorRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeManyPagePdf(file, 3),
    );
    await _enableScrollLayout(tester);
    await controller.goToPage(1);
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 1);
    expect(controller.currentRaster, isNull);
    await tester.tap(find.byKey(const ValueKey('reader-annotate')));
    await tester.pumpAndSettle();
    expect(controller.readerMode, isFalse);
    expect(controller.pageIndex, 1);
    expect(find.byType(CanvasView), findsOneWidget);
    await _pumpUntil(tester, () => controller.currentRaster != null);
    expect(controller.debugReaderPagedVectorActiveCount, greaterThanOrEqualTo(1));
    expect(controller.debugReaderScrollVectorActiveCount, 0);
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => controller.flush());
  });

  testWidgets('continuous scroll failed page retry applies page assets and renders', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _FailingPageRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeManyPagePdf(file, 4),
    );
    final secondId = controller.pages[1].id;
    final secondAssetId = controller.pages[1].sourceAssetId;
    final thirdId = controller.pages[3].id;
    final thirdAssetId = controller.pages[3].sourceAssetId;
    repo.failingPageIds.add(secondId);
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    state.scrollController!.jumpTo(state.debugMetrics!.offsetForPage(1));
    await tester.pump();
    final errorKey = ValueKey(
      'reader-page-error-${controller.documentId}-$secondId',
    );
    await _pumpUntil(tester, () => find.byKey(errorKey).evaluate().isNotEmpty);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pumpAndSettle();
    final loadsAtError = controller.debugReaderPageLoads;
    controller.applyExternalMeta(title: 'Still error', updatedAt: 7);
    await tester.pumpAndSettle();
    expect(controller.debugReaderPageLoads, loadsAtError);
    expect(find.byKey(errorKey), findsOneWidget);

    repo.failingPageIds.remove(secondId);
    await tester.tap(
      find.byKey(ValueKey('reader-page-retry-${controller.documentId}-$secondId')),
    );
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () =>
          find
              .byKey(
                ValueKey(
                  'reader-page-static-${controller.documentId}-$secondId',
                ),
              )
              .evaluate()
              .isNotEmpty,
    );
    if (secondAssetId != null) {
      await _pumpUntil(
        tester,
        () => controller.assetCache.hasImage(secondAssetId),
      );
      expect(controller.assetCache.hasImage(secondAssetId), isTrue);
    } else {
      expect(controller.peekReaderPage(1), isNotNull);
    }

    // Direct loadReaderPageModel also applies assets for a page outside the
    // current window.
    if (thirdAssetId != null) {
      expect(controller.peekReaderPage(3), isNull);
      final model = await controller.loadReaderPageModel(3);
      expect(model?.id, thirdId);
      await _pumpUntil(
        tester,
        () => controller.assetCache.hasImage(thirdAssetId),
      );
      expect(controller.assetCache.hasImage(thirdAssetId), isTrue);
    }
    expect(tester.takeException(), isNull);
    await tester.pump(const Duration(milliseconds: 200));
  });

  testWidgets('continuous scroll system back waits for uncached anchor commit before leaving', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(
      tester,
      harness,
      writer: (file) => _writeManyPagePdf(file, 5),
    );
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    final metrics = state.debugMetrics!;
    final targetOffset = metrics.offsetForPage(3);
    state.scrollBy(targetOffset - state.debugScrollOffset);
    expect(state.debugAnchorIndex, 3);
    expect(controller.peekReaderPage(3), isNull);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(harness.workspace.activeTab, isNull);
    expect(controller.pageIndex, 3);
    expect(controller.page?.id, controller.pages[3].id);
    final saved = decodeReadingPosition(
      harness.repository.getSetting(readingSettingKey(controller.documentId)),
    );
    expect(saved?.pageIndex, 3);
    expect(saved?.pageId, controller.pages[3].id);
    expect(harness.workspace.readingPositions[controller.documentId]?.pageIndex, 3);
    expect(find.byKey(const ValueKey('meowo-tabs-bar')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('continuous scroll window asset union prefetches and preserves external leases', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    // Import book and attach two distinct image assets onto pages 0 and 1
    // BEFORE opening so both pages carry real ImageElements in scroll view.
    final basePng = base64Decode(
      'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
    );
    final setup = (await tester.runAsync(() async {
      final pdf = File('${harness.dir.path}/scroll-union.pdf');
      writeTestPdf(pdf);
      final imported = await harness.repository.importBook(pdf.path);
      final opened = harness.repository.openDocument(imported.id);
      final ids = <String>[];
      for (var i = 0; i < 2; i++) {
        final png = File('${harness.dir.path}/scroll-asset-$i.png')
          ..writeAsBytesSync([...basePng, 0x00, i]);
        final asset = await harness.repository.addAssetFromFile(
          imported.id,
          png.path,
          name: 'scroll-asset-$i.png',
          mime: 'image/png',
          kind: 'image',
        );
        ids.add(asset.id);
        final page = harness.repository.getPage(
          imported.id,
          pageId: opened.pages[i].id,
        );
        harness.repository.saveDocument(
          imported.id,
          SaveBatch()
            ..upsertElement(
              page.layers.first.id,
              0,
              ImageElement(
                id: 'img-$i',
                x: 20,
                y: 20,
                w: 40,
                h: 40,
                assetId: asset.id,
              ),
            ),
        );
      }
      await harness.workspace.refresh();
      await harness.workspace.openDocument(imported.id);
      final active = harness.workspace.activeTab!;
      await active.loadReaderInfo();
      await active.loadCurrentPageReaderData();
      return (controller: active, assetIds: ids);
    }))!;
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    final controller = setup.controller;
    final assetIds = setup.assetIds;
    expect(controller.pages.length, 2);
    expect(assetIds.length, 2);
    await _enableScrollLayout(tester);
    await _pumpUntil(
      tester,
      () => assetIds.every(controller.assetCache.hasImage),
    );
    expect(assetIds.every(controller.assetCache.hasImage), isTrue);

    await controller.loadReaderPageModel(1);
    await controller.goToPage(1);
    await tester.pumpAndSettle();
    final lease = (await tester.runAsync(
      () => controller.assetCache.loadManyLease([assetIds[0]]),
    ))!;
    expect(lease.images[assetIds[0]], isNotNull);
    // Insert a note page at the end so the viewport window excludes page 0.
    expect(controller.addPageAfterCurrent(), isTrue);
    await tester.pumpAndSettle();
    expect(controller.pages.length, 3);
    expect(controller.pageIndex, 2);
    await tester.pump(const Duration(milliseconds: 200));
    expect(controller.assetCache.hasImage(assetIds[0]), isTrue);
    expect(controller.assetCache.hasImage(assetIds[1]), isTrue);
    lease.release();
    await tester.pump();
    expect(controller.assetCache.hasImage(assetIds[0]), isFalse);
    expect(controller.assetCache.hasImage(assetIds[1]), isTrue);

    controller.updateReaderWindow(const [0, 1], anchorIndex: 0);
    await _pumpUntil(
      tester,
      () => controller.assetCache.hasImage(assetIds[0]),
    );
    expect(controller.assetCache.hasImage(assetIds[0]), isTrue);
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => controller.flush());
    await tester.pump(const Duration(milliseconds: 200));
  });

  testWidgets('continuous scroll text selection supports tap, drag, handles, copy, escape and back', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _ScrollTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeSelectionPdf(file, count: 2),
    );
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    await _pumpUntil(
      tester,
      () =>
          controller.readerRasterForPage(controller.pages[0].id) != null &&
          controller.debugReaderVectorInFlight == 0,
    );
    await tester.pumpAndSettle();
    controller.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(controller.tool, EditorTool.textSelect);
    await _pumpUntil(
      tester,
      () => controller.readerTextLinesForDocumentPage(0).isNotEmpty,
    );
    final lines = controller.readerTextLinesForDocumentPage(0);
    expect(lines.length, greaterThanOrEqualTo(2));
    final alphaLine = lines.firstWhere((line) => line.text.contains('Alpha'));
    final alphaChar = alphaLine.chars.firstWhere((char) => char.c == 'A');
    final records = state.debugStaticPictureRecordCount;
    expect(records, greaterThan(0));
    final clipboard = _mockClipboard(tester);
    final baseOverlay = _scrollOverlayPainter(tester, controller, 0);

    await tester.tapAt(
      _scrollPageToGlobal(tester, controller, 0, alphaChar.quad.center),
    );
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    expect(controller.selectedText, contains('Alpha'));
    expect(find.byKey(const ValueKey('text-selection-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('selection-bar')), findsNothing);
    expect(state.debugStaticPictureRecordCount, records);
    final selectionOverlay = _scrollOverlayPainter(tester, controller, 0);
    expect(selectionOverlay.shouldRepaint(baseOverlay), isTrue);
    final selected = controller.selectedText;

    await tester.tap(find.byKey(const ValueKey('text-selection-copy')));
    await tester.pumpAndSettle();
    expect(clipboard.last, selected);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyC);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(clipboard.length, greaterThanOrEqualTo(2));
    expect(clipboard.last, selected);

    // Drag across lines; the page box captures the drag instead of scrolling.
    final beforeDragOffset = state.debugScrollOffset;
    final dragStart = _scrollPageToGlobal(
      tester,
      controller,
      0,
      lines.first.chars.first.quad.center,
    );
    final dragEnd = _scrollPageToGlobal(
      tester,
      controller,
      0,
      lines.last.chars.last.quad.center,
    );
    final drag = await tester.startGesture(dragStart);
    await drag.moveTo(dragEnd);
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    expect(state.debugScrollOffset, closeTo(beforeDragOffset, 0.5));
    expect(controller.hasTextSelection, isTrue);
    expect(controller.selectedText, contains('\n'));
    expect(state.debugStaticPictureRecordCount, records);

    // Dragging a handle updates the selection endpoint.
    final selectedBeforeHandle = controller.selectedText;
    final endHandle = controller.selectionEnd!;
    final handleStart = _scrollPageToGlobal(tester, controller, 0, endHandle);
    final handleTarget = _scrollPageToGlobal(
      tester,
      controller,
      0,
      lines.first.chars[1].quad.center,
    );
    final handleGesture = await tester.startGesture(handleStart);
    await handleGesture.moveTo(handleTarget);
    await tester.pump();
    await handleGesture.up();
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    expect(controller.selectedText, isNot(selectedBeforeHandle));
    expect(controller.selectedText, isNotEmpty);
    expect(state.debugStaticPictureRecordCount, records);

    // Reverse drag produces reading-order text across lines.
    final reverseStart = _scrollPageToGlobal(
      tester,
      controller,
      0,
      lines.last.chars[3].quad.center,
    );
    final reverseEnd = _scrollPageToGlobal(
      tester,
      controller,
      0,
      lines.first.chars[1].quad.center,
    );
    final reverse = await tester.startGesture(reverseStart);
    await reverse.moveTo(reverseEnd);
    await tester.pump();
    await reverse.up();
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    expect(controller.selectedText, contains('\n'));
    expect(state.debugStaticPictureRecordCount, records);

    // Escape clears the selection.
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isFalse);
    expect(find.byKey(const ValueKey('text-selection-bar')), findsNothing);
    final clearedOverlay = _scrollOverlayPainter(tester, controller, 0);
    expect(clearedOverlay.shouldRepaint(selectionOverlay), isTrue);

    // System back clears the selection before leaving the reader.
    await tester.tapAt(
      _scrollPageToGlobal(tester, controller, 0, alphaChar.quad.center),
    );
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isFalse);
    expect(find.byType(ReaderScrollView), findsOneWidget);
    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(repo.saveCalls, 0);
    expect(controller.hasUnsavedChanges, isFalse);
    expect(controller.canUndo, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('continuous scroll non-anchor selection pins without moving scroll and blank misses keep progress', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _ScrollTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeSelectionPdf(
        file,
        count: 3,
        width: 600,
        height: 300,
      ),
    );
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    await _pumpUntil(
      tester,
      () =>
          controller.pages.every(
            (page) =>
                controller.readerRasterForPage(page.id) != null ||
                controller.readerRasterForPage(page.id) != null,
          ) &&
          controller.debugReaderVectorInFlight == 0,
    );
    await tester.pumpAndSettle();
    controller.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () =>
          controller.readerTextLinesForDocumentPage(0).isNotEmpty &&
          controller.readerTextLinesForDocumentPage(1).isNotEmpty,
    );
    final page0Line = controller.readerTextLinesForDocumentPage(0)
        .firstWhere((line) => line.text.contains('Alpha'));
    final page0Char = page0Line.chars.firstWhere((char) => char.c == 'A');
    final page1Line = controller.readerTextLinesForDocumentPage(1)
        .firstWhere((line) => line.text.contains('Alpha'));
    final page1Char = page1Line.chars.firstWhere((char) => char.c == 'A');
    final initialOffset = state.debugScrollOffset;
    final records = state.debugStaticPictureRecordCount;
    expect(controller.pageIndex, 0);

    await tester.tapAt(
      _scrollPageToGlobal(tester, controller, 0, page0Char.quad.center),
    );
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);

    // Blank miss on a non-anchor page clears selection without moving anchor.
    await tester.tapAt(
      _scrollPageToGlobal(tester, controller, 1, const Offset(520, 260)),
    );
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isFalse);
    expect(controller.pageIndex, 0);
    expect(state.debugAnchorIndex, 0);
    expect(state.debugScrollOffset, closeTo(initialOffset, 0.5));

    // Hitting text on a non-anchor page pins it without changing scroll offset.
    await tester.tapAt(
      _scrollPageToGlobal(tester, controller, 1, page1Char.quad.center),
    );
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    expect(controller.selectedText, contains('Alpha'));
    expect(controller.pageIndex, 1);
    expect(state.debugAnchorIndex, 1);
    expect(state.debugPinnedAnchorIndex, 1);
    expect(state.debugScrollOffset, closeTo(initialOffset, 0.5));
    expect(controller.debugReaderAnchorIndex, 1);
    expect(state.debugStaticPictureRecordCount, records);
    final saved = decodeReadingPosition(
      repo.getSetting(readingSettingKey(controller.documentId)),
    );
    expect(saved?.pageIndex, 1);
    expect(repo.saveCalls, 0);

    // Tapping the gap between pages still toggles reader chrome.
    final tile0 = find.byKey(
      ValueKey('reader-page-${controller.documentId}-${controller.pages[0].id}'),
    );
    final metrics = state.debugMetrics!;
    final gapPoint =
        tester.getTopLeft(tile0) +
        Offset(
          metrics.pageLeft + metrics.pageWidth / 2,
          metrics.extentFor(0) + metrics.pageGap / 2,
        );
    await tester.tapAt(gapPoint);
    await tester.pumpAndSettle();
    var topBarIgnore = tester.widget<IgnorePointer>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('reader-top-bar')),
            matching: find.byType(IgnorePointer),
          )
          .first,
    );
    expect(topBarIgnore.ignoring, isTrue);
    await tester.tapAt(gapPoint);
    await tester.pumpAndSettle();
    topBarIgnore = tester.widget<IgnorePointer>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('reader-top-bar')),
            matching: find.byType(IgnorePointer),
          )
          .first,
    );
    expect(topBarIgnore.ignoring, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('continuous scroll clears selection on scroll, tool, layout, navigation and search', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _ScrollTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeSelectionPdf(
        file,
        count: 3,
        width: 600,
        height: 300,
      ),
    );
    await _enableScrollLayout(tester);
    var state = _scrollState(tester);
    await _pumpUntil(
      tester,
      () =>
          controller.readerTextLinesForDocumentPage(0).isNotEmpty &&
          controller.debugReaderVectorInFlight == 0,
    );
    controller.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    final page0Line = controller.readerTextLinesForDocumentPage(0)
        .firstWhere((line) => line.text.contains('Alpha'));
    final page0Char = page0Line.chars.firstWhere((char) => char.c == 'A');

    Future<void> selectPageWord(int pageIndex) async {
      final lines = controller.readerTextLinesForDocumentPage(pageIndex);
      final line = lines.firstWhere((item) => item.text.contains('Alpha'));
      final char = line.chars.firstWhere((item) => item.c == 'A');
      await tester.tapAt(
        _scrollPageToGlobal(tester, controller, pageIndex, char.quad.center),
      );
      await tester.pumpAndSettle();
      expect(controller.hasTextSelection, isTrue);
    }

    await tester.tapAt(
      _scrollPageToGlobal(tester, controller, 0, page0Char.quad.center),
    );
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);

    // User scroll clears the selection.
    final beforeScroll = state.debugScrollOffset;
    state.scrollBy(40);
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isFalse);
    expect(find.byKey(const ValueKey('text-selection-bar')), findsNothing);
    expect(state.debugScrollOffset, greaterThan(beforeScroll));
    await state.scrollToPage(0);
    await tester.pumpAndSettle();

    await selectPageWord(0);
    controller.setTool(EditorTool.hand);
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isFalse);
    expect(controller.readerLayout, ReaderLayout.scroll);

    // Layout switch to paged clears selection and back to scroll works.
    controller.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    await selectPageWord(0);
    controller.setReaderLayout(ReaderLayout.paged);
    await tester.pumpAndSettle();
    expect(controller.readerLayout, ReaderLayout.paged);
    expect(controller.hasTextSelection, isFalse);
    expect(find.byType(CanvasView), findsOneWidget);
    await _enableScrollLayout(tester);
    state = _scrollState(tester);
    await _pumpUntil(
      tester,
      () =>
          controller.readerTextLinesForDocumentPage(0).isNotEmpty &&
          controller.debugReaderVectorInFlight == 0,
    );
    controller.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    await selectPageWord(0);

    // Next-page navigation clears selection and jumps to the page top.
    await tester.tap(find.byKey(const ValueKey('reader-next')));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 1);
    expect(controller.hasTextSelection, isFalse);
    expect(controller.readerLayout, ReaderLayout.scroll);
    await _pumpUntil(
      tester,
      () => controller.readerTextLinesForDocumentPage(1).isNotEmpty,
    );
    await selectPageWord(1);

    // Active search navigation clears selection and scrolls to the match.
    unawaited(controller.searchInBook('Alpha'));
    await _pumpUntil(
      tester,
      () => controller.bookSearchStatus == BookSearchStatus.ready,
    );
    final result = controller.bookSearchResult!;
    final matchIndex = result.matches.indexWhere((match) => match.pageIndex == 1);
    expect(matchIndex, greaterThanOrEqualTo(0));
    expect(await controller.goToSearchMatch(matchIndex), isTrue);
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, matchIndex);
    expect(controller.hasTextSelection, isFalse);
    expect(controller.readerLayout, ReaderLayout.scroll);
    final metrics = state.debugMetrics!;
    final matchPoint = readerSearchMatchPagePoint(result.matches[matchIndex]);
    expect(matchPoint, isNotNull);
    expect(
      state.debugScrollOffset,
      closeTo(metrics.offsetForPagePointAtReadingLine(1, matchPoint!), 0.5),
    );
    expect(repo.saveCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('continuous scroll selection fits narrow 200% and landscape and resize clears it', (tester) async {
    _setSurface(tester, const Size(360, 800), textScale: 2.0);
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _ScrollTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeSelectionPdf(file, count: 2),
    );
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    await _pumpUntil(
      tester,
      () =>
          controller.readerTextLinesForDocumentPage(0).isNotEmpty &&
          controller.debugReaderVectorInFlight == 0,
    );
    controller.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    final line = controller.readerTextLinesForDocumentPage(0)
        .firstWhere((item) => item.text.contains('Alpha'));
    final char = line.chars.firstWhere((item) => item.c == 'A');
    await tester.tapAt(
      _scrollPageToGlobal(tester, controller, 0, char.quad.center),
    );
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    expect(find.byKey(const ValueKey('text-selection-bar')), findsOneWidget);
    expect(tester.takeException(), isNull);

    // Resize/rotate clears selection and keeps the layout usable.
    tester.view.physicalSize = const Size(640, 340);
    await tester.pumpAndSettle();
    expect(state.debugMetrics!.viewport, const Size(640, 340));
    expect(controller.hasTextSelection, isFalse);
    expect(find.byKey(const ValueKey('text-selection-bar')), findsNothing);
    await state.scrollToPage(0);
    await tester.pumpAndSettle();
    final landscapeLines = controller.readerTextLinesForDocumentPage(0);
    final landscapeLine = landscapeLines.firstWhere(
      (item) => item.text.contains('Alpha'),
    );
    final landscapeChar = landscapeLine.chars.firstWhere(
      (item) => item.c == 'A',
    );
    await tester.tapAt(
      _scrollPageToGlobal(tester, controller, 0, landscapeChar.quad.center),
    );
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    expect(find.byKey(const ValueKey('text-selection-bar')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('continuous scroll positions active search matches precisely with page-top fallback and no saves', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _ScrollTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeManyPagePdf(file, 4, width: 600, height: 180),
    );
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    await _pumpUntil(
      tester,
      () =>
          controller.pages.every(
            (page) =>
                controller.peekReaderPage(controller.pages.indexOf(page)) !=
                    null &&
                controller.readerRasterForPage(page.id) != null,
          ) &&
          controller.debugReaderVectorInFlight == 0,
    );
    await tester.pumpAndSettle();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    final records = state.debugStaticPictureRecordCount;
    expect(records, greaterThan(0));
    final metrics = state.debugMetrics!;
    final match0 = BookSearchMatch(
      pageIndex: 0,
      snippet: 'Alpha',
      quads: [_axisQuad(80, 150, 160, 170)],
    );
    final match1 = BookSearchMatch(
      pageIndex: 0,
      snippet: 'Alpha',
      quads: [_axisQuad(50, 20, 120, 40)],
    );
    final match2 = BookSearchMatch(
      pageIndex: 1,
      snippet: 'Alpha',
      quads: [_axisQuad(100, 100, 160, 120)],
    );
    final matchEdge = BookSearchMatch(
      pageIndex: 2,
      snippet: 'Alpha',
      quads: [_axisQuad(500, 160, 580, 175)],
    );
    final matchInvalid = BookSearchMatch(
      pageIndex: 0,
      snippet: 'bad',
      quads: [
        TextQuad(
          ul: const Offset(double.nan, 0),
          ur: const Offset(1, 0),
          ll: const Offset(0, 1),
          lr: const Offset(1, 1),
        ),
      ],
    );
    final matchEmpty = BookSearchMatch(pageIndex: 1, snippet: 'stored');
    repo.searchResult = BookSearchResult(
      query: 'Alpha',
      mode: BookSearchMode.vector,
      matches: [match0, match1, match2, matchEdge, matchInvalid, matchEmpty],
    );
    unawaited(controller.searchInBook('Alpha'));
    await _pumpUntil(
      tester,
      () => controller.bookSearchStatus == BookSearchStatus.ready,
    );
    expect(controller.bookSearchResult!.matches, hasLength(6));

    double pageTop(int index) => metrics
        .offsetForPage(index)
        .clamp(0.0, metrics.maxScrollExtent)
        .toDouble();

    await tester.tap(find.byKey(const ValueKey('reader-search')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('search-match-0')));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('book-search-sheet')), findsNothing);
    expect(controller.activeSearchMatchIndex, 0);
    final expected0 = metrics.offsetForPagePointAtReadingLine(
      0,
      readerSearchMatchPagePoint(match0)!,
    );
    expect(state.debugScrollOffset, closeTo(expected0, 0.5));
    expect(state.debugAnchorIndex, 0);
    expect(state.debugPinnedAnchorIndex, 0);
    expect(state.debugStaticPictureRecordCount, records);
    expect(repo.saveCalls, 0);

    // Same-page next clears an active selection and moves to the next match.
    controller.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () => controller.readerTextLinesForDocumentPage(0).isNotEmpty,
    );
    final line = controller.readerTextLinesForDocumentPage(0).first;
    expect(
      controller.beginTextSelection(line.chars.first.quad.center),
      isTrue,
    );
    expect(controller.hasTextSelection, isTrue);
    expect(await controller.nextSearchMatch(forward: true), isTrue);
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 1);
    expect(controller.hasTextSelection, isFalse);
    final expected1 = metrics.offsetForPagePointAtReadingLine(
      0,
      readerSearchMatchPagePoint(match1)!,
    );
    expect(state.debugScrollOffset, closeTo(expected1, 0.5));
    expect(state.debugPinnedAnchorIndex, 0);
    expect(state.debugStaticPictureRecordCount, records);

    // Previous returns to match 0; next twice crosses to page 1.
    expect(await controller.nextSearchMatch(forward: false), isTrue);
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 0);
    expect(state.debugScrollOffset, closeTo(expected0, 0.5));
    expect(await controller.nextSearchMatch(forward: true), isTrue);
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 1);
    expect(await controller.nextSearchMatch(forward: true), isTrue);
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 2);
    expect(controller.pageIndex, 1);
    expect(state.debugAnchorIndex, 1);
    expect(state.debugPinnedAnchorIndex, 1);
    final expected2 = metrics.offsetForPagePointAtReadingLine(
      1,
      readerSearchMatchPagePoint(match2)!,
    );
    expect(state.debugScrollOffset, closeTo(expected2, 0.5));
    expect(state.debugStaticPictureRecordCount, records);

    // Edge quads clamp to maxScrollExtent.
    expect(await controller.goToSearchMatch(3), isTrue);
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 3);
    expect(controller.pageIndex, 2);
    expect(state.debugPinnedAnchorIndex, 2);
    expect(
      state.debugScrollOffset,
      closeTo(metrics.maxScrollExtent, 0.5),
    );

    // Invalid and empty quads fall back to the existing page-top jump.
    expect(await controller.goToSearchMatch(4), isTrue);
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 4);
    expect(controller.pageIndex, 0);
    expect(state.debugScrollOffset, closeTo(pageTop(0), 0.5));
    expect(await controller.goToSearchMatch(5), isTrue);
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 5);
    expect(controller.pageIndex, 1);
    expect(state.debugScrollOffset, closeTo(pageTop(1), 0.5));
    expect(state.debugStaticPictureRecordCount, records);
    expect(repo.saveCalls, 0);

    // Manual scroll and clearing search keep the viewport where the user left it.
    final beforeManual = state.debugScrollOffset;
    state.scrollBy(-80);
    await tester.pumpAndSettle();
    final manualOffset = state.debugScrollOffset;
    expect(manualOffset, isNot(closeTo(beforeManual, 0.5)));
    controller.applyExternalMeta(title: 'Renamed', updatedAt: 99);
    await tester.pumpAndSettle();
    expect(state.debugScrollOffset, closeTo(manualOffset, 0.5));
    controller.clearBookSearch();
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, -1);
    expect(state.debugPendingSearchTargetIndex, isNull);
    expect(state.debugScrollOffset, closeTo(manualOffset, 0.5));
    expect(repo.saveCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('continuous scroll non-anchor preflight waits for lines and cancels stale gestures', (tester) async {
    _setSurface(tester, const Size(800, 1200));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _DelayedTextRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeSelectionPdf(
        file,
        count: 3,
        width: 600,
        height: 300,
      ),
    );
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    await _pumpUntil(
      tester,
      () =>
          controller.pages.every(
            (page) =>
                controller.readerRasterForPage(page.id) != null ||
                controller.readerRasterForPage(page.id) != null,
          ) &&
          controller.debugReaderVectorInFlight == 0,
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    repo.hold(2);
    controller.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () =>
          controller.readerTextLinesForDocumentPage(0).isNotEmpty &&
          controller.debugReaderVectorInFlight == 0,
    );
    expect(controller.readerTextLinesForDocumentPage(2), isEmpty);
    final offset = state.debugScrollOffset;
    final records = state.debugStaticPictureRecordCount;
    final page2Point = _scrollPageToGlobal(
      tester,
      controller,
      2,
      const Offset(60, 60),
    );
    await tester.tapAt(page2Point);
    await tester.pump();
    expect(repo.isHeld(2), isTrue);
    expect(controller.hasTextSelection, isFalse);
    expect(controller.pageIndex, 0);

    // Switching tools cancels the pending preflight; late data is ignored.
    controller.setTool(EditorTool.hand);
    await tester.pumpAndSettle();
    repo.completeHeld(
      2,
      BookPageReaderBatch(
        pages: [
          BookPageReaderData(
            index: 2,
            width: 600,
            height: 300,
            lines: [_singleCharLine('Z')],
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isFalse);
    expect(controller.pageIndex, 0);
    expect(state.debugScrollOffset, closeTo(offset, 0.5));

    // The cached lines now let a fresh async preflight pin and select.
    controller.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    await tester.tapAt(page2Point);
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    expect(controller.selectedText, 'Z');
    expect(controller.pageIndex, 2);
    expect(state.debugAnchorIndex, 2);
    expect(state.debugPinnedAnchorIndex, 2);
    expect(state.debugScrollOffset, closeTo(offset, 0.5));
    expect(state.debugStaticPictureRecordCount, records);
    expect(repo.saveCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('continuous scroll non-anchor selection aborts when anchor sync fails', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _FailSaveRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeSelectionPdf(
        file,
        count: 2,
        width: 600,
        height: 300,
      ),
    );
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    controller.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () =>
          controller.readerTextLinesForDocumentPage(0).isNotEmpty &&
          controller.readerTextLinesForDocumentPage(1).isNotEmpty,
    );
    final page1Line = controller.readerTextLinesForDocumentPage(1)
        .firstWhere((line) => line.text.contains('Alpha'));
    final page1Char = page1Line.chars.firstWhere((char) => char.c == 'A');

    controller.addStroke(
      const [Offset(10, 10), Offset(60, 60)],
      const [1, 1],
      false,
    );
    repo.failSave = true;
    expect(await controller.flush(), isFalse);
    expect(controller.saveStatus, SaveStatus.failed);
    final offset = state.debugScrollOffset;
    await tester.tapAt(
      _scrollPageToGlobal(tester, controller, 1, page1Char.quad.center),
    );
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isFalse);
    expect(controller.pageIndex, 0);
    expect(state.debugAnchorIndex, 0);
    expect(state.debugPinnedAnchorIndex, isNull);
    expect(state.debugScrollOffset, closeTo(offset, 0.5));
    expect(controller.saveStatus, SaveStatus.failed);
    expect(controller.hasUnsavedChanges, isTrue);

    // Once saving recovers, non-anchor selection pins normally again.
    repo.failSave = false;
    controller.retrySave();
    await tester.pumpAndSettle();
    expect(controller.saveStatus, SaveStatus.saved);
    await tester.tapAt(
      _scrollPageToGlobal(tester, controller, 1, page1Char.quad.center),
    );
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    expect(controller.pageIndex, 1);
    expect(state.debugPinnedAnchorIndex, 1);
    expect(state.debugScrollOffset, closeTo(offset, 0.5));
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => controller.flush());
  });

  testWidgets('continuous scroll selection pins current page against pending anchor timer', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _ScrollTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeBoundaryPdf(file, count: 3),
    );
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    await _pumpUntil(
      tester,
      () =>
          controller.readerRasterForPage(controller.pages[0].id) != null &&
          controller.debugReaderVectorInFlight == 0,
    );
    await tester.pumpAndSettle();
    controller.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () =>
          controller.readerTextLinesForDocumentPage(0).isNotEmpty &&
          controller.readerTextLinesForDocumentPage(1).isNotEmpty,
    );
    final line0 = controller.readerTextLinesForDocumentPage(0)
        .firstWhere((line) => line.text.contains('Alpha'));
    final char0 = line0.chars.firstWhere((char) => char.c == 'A');

    // Cross into page 1's reading band while page 0 text stays visible and
    // its debounced anchor sync is still pending.
    state.scrollBy(900 - state.debugScrollOffset);
    await tester.pump();
    expect(state.debugAnchorIndex, 1);
    expect(controller.pageIndex, 0);
    await tester.tapAt(
      _scrollPageToGlobal(tester, controller, 0, char0.quad.center),
    );
    await tester.pump(const Duration(milliseconds: 250));
    expect(controller.hasTextSelection, isTrue);
    expect(controller.selectedText, contains('Alpha'));
    expect(controller.pageIndex, 0);
    expect(state.debugAnchorIndex, 0);
    expect(state.debugPinnedAnchorIndex, 0);
    expect(state.debugScrollOffset, closeTo(900, 0.5));

    // A held drag with another pending anchor commit never selects page 1.
    final offsetBeforeDrag = state.debugScrollOffset;
    state.scrollBy(30);
    await tester.pump();
    expect(controller.hasTextSelection, isFalse);
    expect(state.debugAnchorIndex, 1);
    expect(controller.pageIndex, 0);
    expect(state.debugScrollOffset, greaterThan(offsetBeforeDrag));
    final dragStart = _scrollPageToGlobal(
      tester,
      controller,
      0,
      char0.quad.center,
    );
    final dragEnd = _scrollPageToGlobal(
      tester,
      controller,
      0,
      line0.chars.last.quad.center,
    );
    final gesture = await tester.startGesture(dragStart);
    await tester.pump(const Duration(milliseconds: 250));
    expect(controller.hasTextSelection, isTrue);
    expect(controller.pageIndex, 0);
    expect(state.debugAnchorIndex, 0);
    expect(state.debugPinnedAnchorIndex, 0);
    await gesture.moveTo(dragEnd);
    await tester.pump(const Duration(milliseconds: 250));
    expect(controller.hasTextSelection, isTrue);
    await gesture.up();
    await tester.pump(const Duration(milliseconds: 250));
    expect(controller.hasTextSelection, isTrue);
    expect(controller.selectedText, isNotEmpty);
    expect(controller.pageIndex, 0);
    expect(state.debugAnchorIndex, 0);
    expect(state.debugPinnedAnchorIndex, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('continuous scroll second mouse click during pending preflight wins', (tester) async {
    _setSurface(tester, const Size(800, 1200));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _DelayedTextRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeSelectionPdf(
        file,
        count: 3,
        width: 600,
        height: 300,
      ),
    );
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    await _pumpUntil(
      tester,
      () =>
          controller.pages.every(
            (page) =>
                controller.readerRasterForPage(page.id) != null ||
                controller.readerRasterForPage(page.id) != null,
          ) &&
          controller.debugReaderVectorInFlight == 0,
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    repo.hold(2);
    controller.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () => controller.readerTextLinesForDocumentPage(0).isNotEmpty,
    );
    final offset = state.debugScrollOffset;
    final pointA = _scrollPageToGlobal(
      tester,
      controller,
      2,
      const Offset(60, 60),
    );
    final pointB = _scrollPageToGlobal(
      tester,
      controller,
      2,
      const Offset(210, 60),
    );
    final pointer = TestPointer(7, PointerDeviceKind.mouse);
    tester.binding.handlePointerEvent(
      pointer.down(pointA, buttons: kPrimaryButton),
    );
    tester.binding.handlePointerEvent(pointer.up());
    await tester.pump();
    expect(repo.isHeld(2), isTrue);
    expect(controller.hasTextSelection, isFalse);

    // The same mouse pointer clicks again before the first preflight resolves.
    tester.binding.handlePointerEvent(
      pointer.down(pointB, buttons: kPrimaryButton),
    );
    tester.binding.handlePointerEvent(pointer.up());
    await tester.pump();
    expect(controller.hasTextSelection, isFalse);
    repo.completeHeld(
      2,
      BookPageReaderBatch(
        pages: [
          BookPageReaderData(
            index: 2,
            width: 600,
            height: 300,
            lines: [
              _singleCharLine('A', left: 50, top: 50),
              _singleCharLine('B', left: 200, top: 50),
            ],
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    expect(controller.selectedText, 'B');
    expect(controller.pageIndex, 2);
    expect(state.debugAnchorIndex, 2);
    expect(state.debugPinnedAnchorIndex, 2);
    expect(state.debugScrollOffset, closeTo(offset, 0.5));
    expect(repo.saveCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('continuous scroll Select Text keeps an existing selection', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _ScrollTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeSelectionPdf(file, count: 2),
    );
    final l10n = l10nOf(tester);
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    await _pumpUntil(
      tester,
      () =>
          controller.readerRasterForPage(controller.pages[0].id) != null &&
          controller.debugReaderVectorInFlight == 0,
    );
    await tester.pumpAndSettle();
    controller.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () => controller.readerTextLinesForDocumentPage(0).isNotEmpty,
    );
    final line = controller.readerTextLinesForDocumentPage(0)
        .firstWhere((item) => item.text.contains('Alpha'));
    final char = line.chars.firstWhere((item) => item.c == 'A');
    await tester.tapAt(_scrollPageToGlobal(tester, controller, 0, char.quad.center));
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    final selected = controller.selectedText;
    final readingBefore = repo.getSetting(
      readingSettingKey(controller.documentId),
    );
    final layoutBefore = repo.getSetting(readerLayoutSettingKey);

    Focus.of(tester.element(find.byType(ReaderScrollView))).requestFocus();
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyT);
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    expect(controller.selectedText, selected);
    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(controller.tool, EditorTool.textSelect);
    expect(find.byKey(const ValueKey('text-selection-bar')), findsOneWidget);
    expect(
      repo.getSetting(readingSettingKey(controller.documentId)),
      readingBefore,
    );
    expect(repo.getSetting(readerLayoutSettingKey), layoutBefore);

    await tester.tap(find.byKey(const ValueKey('reader-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.readerSelectText));
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    expect(controller.selectedText, selected);
    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(controller.tool, EditorTool.textSelect);
    expect(controller.pageIndex, 0);
    expect(find.byKey(const ValueKey('text-selection-bar')), findsOneWidget);
    expect(
      repo.getSetting(readingSettingKey(controller.documentId)),
      readingBefore,
    );
    expect(repo.getSetting(readerLayoutSettingKey), layoutBefore);
    expect(repo.saveCalls, 0);
    expect(state.debugAnchorIndex, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('continuous scroll controller clear while pointer down resets gesture', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _ScrollTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeSelectionPdf(file, count: 2),
    );
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    await _pumpUntil(
      tester,
      () =>
          controller.readerRasterForPage(controller.pages[0].id) != null &&
          controller.debugReaderVectorInFlight == 0,
    );
    await tester.pumpAndSettle();
    controller.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () => controller.readerTextLinesForDocumentPage(0).isNotEmpty,
    );
    final line = controller.readerTextLinesForDocumentPage(0)
        .firstWhere((item) => item.text.contains('Alpha'));
    final firstPoint = _scrollPageToGlobal(
      tester,
      controller,
      0,
      line.chars.first.quad.center,
    );
    final secondPoint = _scrollPageToGlobal(
      tester,
      controller,
      0,
      line.chars[3].quad.center,
    );
    final gesture = await tester.startGesture(firstPoint);
    await tester.pump();
    expect(controller.hasTextSelection, isTrue);
    controller.clearTextSelection();
    await tester.pump();
    expect(controller.hasTextSelection, isFalse);
    await gesture.moveTo(secondPoint);
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isFalse);

    // System back while the pointer is held also cancels the gesture.
    final backGesture = await tester.startGesture(firstPoint);
    await tester.pump();
    expect(controller.hasTextSelection, isTrue);
    await tester.binding.handlePopRoute();
    await tester.pump();
    expect(controller.hasTextSelection, isFalse);
    expect(find.byType(ReaderScrollView), findsOneWidget);
    await backGesture.moveTo(secondPoint);
    await tester.pump();
    await backGesture.up();
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isFalse);
    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(controller.pageIndex, 0);
    expect(state.debugAnchorIndex, 0);
    expect(repo.saveCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('continuous scroll re-selecting the active search match repositions it precisely', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _ScrollTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeManyPagePdf(file, 4, width: 600, height: 180),
    );
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    await _pumpUntil(
      tester,
      () =>
          controller.pages.every(
            (page) =>
                controller.readerRasterForPage(page.id) != null ||
                controller.readerRasterForPage(page.id) != null,
          ) &&
          controller.debugReaderVectorInFlight == 0,
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    final records = state.debugStaticPictureRecordCount;
    final metrics = state.debugMetrics!;
    final match0 = BookSearchMatch(
      pageIndex: 0,
      snippet: 'Alpha',
      quads: [_axisQuad(40, 130, 100, 150)],
    );
    final match1 = BookSearchMatch(
      pageIndex: 1,
      snippet: 'Alpha',
      quads: [_axisQuad(100, 90, 160, 110)],
    );
    final expected0 = metrics.offsetForPagePointAtReadingLine(
      0,
      readerSearchMatchPagePoint(match0)!,
    );
    final expected1 = metrics.offsetForPagePointAtReadingLine(
      1,
      readerSearchMatchPagePoint(match1)!,
    );
    repo.searchResult = BookSearchResult(
      query: 'Alpha',
      matches: [match0, match1],
    );
    unawaited(controller.searchInBook('Alpha'));
    await _pumpUntil(
      tester,
      () => controller.bookSearchStatus == BookSearchStatus.ready,
    );
    await tester.pumpAndSettle();
    expect(await controller.goToSearchMatch(0), isTrue);
    await tester.pumpAndSettle();
    expect(state.debugScrollOffset, closeTo(expected0, 0.5));
    expect(state.debugPinnedAnchorIndex, 0);

    // Manually scroll away on the same page, then re-select match 0.
    state.scrollBy(expected0 + 90 - state.debugScrollOffset);
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 0);
    expect(state.debugScrollOffset, isNot(closeTo(expected0, 0.5)));
    expect(await controller.goToSearchMatch(0), isTrue);
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 0);
    expect(state.debugScrollOffset, closeTo(expected0, 0.5));
    expect(state.debugAnchorIndex, 0);
    expect(state.debugPinnedAnchorIndex, 0);
    expect(state.debugStaticPictureRecordCount, records);
    expect(repo.saveCalls, 0);

    // Move to match 1, scroll back to page 0, then re-select match 1 across
    // pages: the match jump must win over the page-top navigation jump.
    expect(await controller.nextSearchMatch(), isTrue);
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 1);
    expect(controller.pageIndex, 1);
    expect(state.debugScrollOffset, closeTo(expected1, 0.5));
    await state.scrollToPage(0);
    await tester.pump(const Duration(milliseconds: 200));
    expect(controller.pageIndex, 0);
    expect(controller.activeSearchMatchIndex, 1);
    expect(await controller.goToSearchMatch(1), isTrue);
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 1);
    expect(controller.pageIndex, 1);
    expect(state.debugScrollOffset, closeTo(expected1, 0.5));
    expect(state.debugAnchorIndex, 1);
    expect(state.debugPinnedAnchorIndex, 1);
    expect(state.debugStaticPictureRecordCount, records);
    expect(repo.saveCalls, 0);

    // A single-result next-search wraps onto the same active match index.
    repo.searchResult = BookSearchResult(
      query: 'Only',
      matches: [match0],
    );
    unawaited(controller.searchInBook('Only'));
    await _pumpUntil(
      tester,
      () =>
          controller.bookSearchStatus == BookSearchStatus.ready &&
          controller.bookSearchResult?.query == 'Only',
    );
    await tester.pumpAndSettle();
    expect(await controller.goToSearchMatch(0), isTrue);
    await tester.pumpAndSettle();
    expect(state.debugScrollOffset, closeTo(expected0, 0.5));
    state.scrollBy(expected0 + 100 - state.debugScrollOffset);
    await tester.pumpAndSettle();
    expect(state.debugScrollOffset, isNot(closeTo(expected0, 0.5)));
    expect(await controller.nextSearchMatch(), isTrue);
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 0);
    expect(controller.pageIndex, 0);
    expect(state.debugScrollOffset, closeTo(expected0, 0.5));
    expect(state.debugPinnedAnchorIndex, 0);
    expect(state.debugStaticPictureRecordCount, records);
    expect(repo.saveCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('continuous scroll non-anchor failure clears prior selection and rollback restores anchor sync', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _FailSaveRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeSelectionPdf(
        file,
        count: 3,
        width: 600,
        height: 300,
      ),
    );
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    controller.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () =>
          controller.readerTextLinesForDocumentPage(0).isNotEmpty &&
          controller.readerTextLinesForDocumentPage(1).isNotEmpty,
    );
    final page0Line = controller.readerTextLinesForDocumentPage(0)
        .firstWhere((line) => line.text.contains('Alpha'));
    final page0Char = page0Line.chars.firstWhere((char) => char.c == 'A');
    final page1Line = controller.readerTextLinesForDocumentPage(1)
        .firstWhere((line) => line.text.contains('Alpha'));
    final page1Char = page1Line.chars.firstWhere((char) => char.c == 'A');

    controller.addStroke(
      const [Offset(10, 10), Offset(60, 60)],
      const [1, 1],
      false,
    );
    repo.failSave = true;
    expect(await controller.flush(), isFalse);
    expect(controller.saveStatus, SaveStatus.failed);
    // Existing selection on page 0 survives the failed save until the failed
    // non-anchor tap clears it consistently.
    expect(
      controller.beginTextSelection(page0Char.quad.center),
      isTrue,
    );
    final offset = state.debugScrollOffset;
    await tester.tapAt(
      _scrollPageToGlobal(tester, controller, 1, page1Char.quad.center),
    );
    await tester.pump();
    expect(controller.hasTextSelection, isFalse);
    expect(controller.pageIndex, 0);
    expect(state.debugAnchorIndex, 0);
    expect(state.debugPinnedAnchorIndex, isNull);
    expect(state.debugScrollOffset, closeTo(offset, 0.5));
    expect(controller.saveStatus, SaveStatus.failed);
    expect(controller.hasUnsavedChanges, isTrue);

    // Pending anchor sync cancels at pointer-down and resumes after rollback.
    controller.clearTextSelection();
    state.scrollBy(220);
    await tester.pump();
    expect(state.debugAnchorIndex, 1);
    expect(controller.pageIndex, 0);
    await tester.tapAt(
      _scrollPageToGlobal(tester, controller, 1, page1Char.quad.center),
    );
    await tester.pump();
    await tester.pump();
    expect(controller.hasTextSelection, isFalse);
    expect(controller.pageIndex, 0);
    expect(state.debugAnchorIndex, 1);
    expect(state.debugPinnedAnchorIndex, isNull);
    repo.failSave = false;
    controller.retrySave();
    await tester.pump();
    expect(controller.saveStatus, SaveStatus.saved);
    await tester.pump(const Duration(milliseconds: 250));
    expect(controller.pageIndex, 1);
    expect(state.debugAnchorIndex, 1);
    expect(
      decodeReadingPosition(
        repo.getSetting(readingSettingKey(controller.documentId)),
      )?.pageIndex,
      1,
    );
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => controller.flush());
  });

  testWidgets('continuous scroll real gap drag and wheel clear selection and pending search target', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _ScrollTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeSelectionPdf(
        file,
        count: 3,
        width: 600,
        height: 300,
      ),
    );
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    await _pumpUntil(
      tester,
      () =>
          controller.pages.every(
            (page) =>
                controller.readerRasterForPage(page.id) != null ||
                controller.readerRasterForPage(page.id) != null,
          ) &&
          controller.debugReaderVectorInFlight == 0,
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    controller.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () => controller.readerTextLinesForDocumentPage(0).isNotEmpty,
    );
    final line = controller.readerTextLinesForDocumentPage(0)
        .firstWhere((item) => item.text.contains('Alpha'));
    final char = line.chars.firstWhere((item) => item.c == 'A');
    final metrics = state.debugMetrics!;
    final match = BookSearchMatch(
      pageIndex: 0,
      snippet: 'Alpha',
      quads: [_axisQuad(100, 250, 200, 270)],
    );
    final matchTarget = metrics.offsetForPagePointAtReadingLine(
      0,
      readerSearchMatchPagePoint(match)!,
    );
    repo.searchResult = BookSearchResult(query: 'Alpha', matches: [match]);
    unawaited(controller.searchInBook('Alpha'));
    await _pumpUntil(
      tester,
      () => controller.bookSearchStatus == BookSearchStatus.ready,
    );
    await tester.pumpAndSettle();
    final initialOffset = state.debugScrollOffset;
    expect(await controller.goToSearchMatch(0), isTrue);
    expect(state.debugPendingSearchTargetIndex, 0);
    final pendingGap = _scrollGapPointBelow(tester, controller, state, 0);
    final pendingDrag = await tester.startGesture(pendingGap);
    await pendingDrag.moveBy(const Offset(0, -30));
    await pendingDrag.moveBy(const Offset(0, -40));
    await tester.pump();
    expect(state.debugPendingSearchTargetIndex, isNull);
    await pendingDrag.up();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 200));
    expect(controller.activeSearchMatchIndex, 0);
    expect(controller.pageIndex, 0);
    expect(state.debugScrollOffset, greaterThan(initialOffset));
    expect((state.debugScrollOffset - matchTarget).abs(), greaterThan(1.0));
    expect(repo.saveCalls, 0);

    // Real user scrolling with no selection produces no controller notify.
    await state.scrollToPage(0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    var notifications = 0;
    void countNotify() => notifications++;
    controller.addListener(countNotify);
    final zeroStart = state.debugScrollOffset;
    final zeroGap = _scrollGapPointBelow(tester, controller, state, 0);
    final zeroDrag = await tester.startGesture(zeroGap);
    await zeroDrag.moveBy(const Offset(0, -25));
    await zeroDrag.moveBy(const Offset(0, -25));
    await tester.pump();
    await zeroDrag.up();
    await tester.pumpAndSettle();
    final wheelPointer = TestPointer(11, PointerDeviceKind.mouse);
    final center = tester.getRect(find.byType(ReaderScrollView)).center;
    tester.binding.handlePointerEvent(wheelPointer.hover(center));
    tester.binding.handlePointerEvent(
      wheelPointer.scroll(const Offset(0, 20)),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 200));
    expect(state.debugScrollOffset, greaterThan(zeroStart));
    expect(notifications, 0);
    expect(repo.saveCalls, 0);
    controller.removeListener(countNotify);

    // Gap drag clears an active selection.
    await state.scrollToPage(0);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tapAt(
      _scrollPageToGlobal(tester, controller, 0, char.quad.center),
    );
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    final beforeGapSelection = state.debugScrollOffset;
    final clearGap = _scrollGapPointBelow(tester, controller, state, 0);
    final clearDrag = await tester.startGesture(clearGap);
    await clearDrag.moveBy(const Offset(0, -30));
    await clearDrag.moveBy(const Offset(0, -40));
    await tester.pump();
    await clearDrag.up();
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isFalse);
    expect(find.byKey(const ValueKey('text-selection-bar')), findsNothing);
    expect(state.debugScrollOffset, greaterThan(beforeGapSelection));

    // Mouse wheel clears an active selection too.
    await state.scrollToPage(0);
    await tester.pump(const Duration(milliseconds: 200));
    await tester.tapAt(
      _scrollPageToGlobal(tester, controller, 0, char.quad.center),
    );
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    final beforeWheelSelection = state.debugScrollOffset;
    final wheelPointer2 = TestPointer(12, PointerDeviceKind.mouse);
    tester.binding.handlePointerEvent(wheelPointer2.hover(center));
    tester.binding.handlePointerEvent(
      wheelPointer2.scroll(const Offset(0, 40)),
    );
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isFalse);
    expect(find.byKey(const ValueKey('text-selection-bar')), findsNothing);
    expect(state.debugScrollOffset, greaterThan(beforeWheelSelection));
    expect(repo.saveCalls, 0);
    expect(tester.takeException(), isNull);
  });

  testWidgets('continuous scroll read-only non-anchor pin writes no settings', (tester) async {
    _setSurface(tester, const Size(800, 1200));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final docId = (await tester.runAsync(() async {
      final file = File('${harness.dir.path}/ro-short-selection.pdf');
      _writeSelectionPdf(file, count: 2, width: 600, height: 300);
      final imported = await harness.repository.importBook(file.path);
      return imported.id;
    }))!;
    final second = await _openReadOnlyCopy(tester, harness, docId);
    addTearDown(() async {
      second.workspace.dispose();
      second.core.close();
    });
    await tester.pumpWidget(MeowoApp(workspace: second.workspace));
    await tester.pumpAndSettle();
    final controller = second.controller;
    expect(controller.readOnly, isTrue);
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    await _pumpUntil(
      tester,
      () =>
          controller.pages.every(
            (page) =>
                controller.readerRasterForPage(page.id) != null ||
                controller.readerRasterForPage(page.id) != null,
          ) &&
          controller.debugReaderVectorInFlight == 0,
    );
    controller.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () =>
          controller.readerTextLinesForDocumentPage(0).isNotEmpty &&
          controller.readerTextLinesForDocumentPage(1).isNotEmpty,
    );
    final page1Line = controller.readerTextLinesForDocumentPage(1)
        .firstWhere((line) => line.text.contains('Alpha'));
    final page1Char = page1Line.chars.firstWhere((char) => char.c == 'A');
    final initialOffset = state.debugScrollOffset;
    await tester.tapAt(
      _scrollPageToGlobal(tester, controller, 1, page1Char.quad.center),
    );
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    expect(controller.selectedText, contains('Alpha'));
    expect(controller.pageIndex, 1);
    expect(state.debugAnchorIndex, 1);
    expect(state.debugPinnedAnchorIndex, 1);
    expect(state.debugScrollOffset, closeTo(initialOffset, 0.5));
    expect(harness.repository.getSetting(readingSettingKey(docId)), isNull);
    expect(harness.repository.getSetting(readerLayoutSettingKey), isNull);
    controller.clearTextSelection();
    controller.setTool(EditorTool.hand);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('continuous scroll current-page tap waits for pending text lines', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _PendingCurrentLinesRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeSelectionPdf(file, count: 1),
      loadReader: false,
    );
    await _enableScrollLayout(tester);
    final state = _scrollState(tester);
    await _pumpUntil(
      tester,
      () =>
          controller.readerRasterForPage(controller.pages[0].id) != null &&
          controller.debugReaderVectorInFlight == 0,
    );
    await tester.pumpAndSettle();
    controller.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    expect(controller.readerTextLinesForDocumentPage(0), isEmpty);
    expect(repo.readerDataRequests, 1);
    final point = _scrollPageToGlobal(
      tester,
      controller,
      0,
      const Offset(60, 60),
    );
    await tester.tapAt(point);
    await tester.pump();
    expect(controller.hasTextSelection, isFalse);
    expect(repo.readerDataRequests, 1);
    repo.pending.complete(
      BookPageReaderBatch(
        pages: [
          BookPageReaderData(
            index: 0,
            width: 300,
            height: 400,
            lines: [_singleCharLine('A')],
          ),
        ],
      ),
    );
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    expect(controller.selectedText, 'A');
    expect(controller.pageIndex, 0);
    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(repo.readerDataRequests, 1);
    expect(repo.saveCalls, 0);
    expect(state.debugScrollOffset, isNotNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('continuous scroll selection handles pointer cancel and out-of-bounds drags', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _ScrollTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeSelectionPdf(file, count: 2),
    );
    await _enableScrollLayout(tester);
    await _pumpUntil(
      tester,
      () =>
          controller.readerRasterForPage(controller.pages[0].id) != null &&
          controller.debugReaderVectorInFlight == 0,
    );
    await tester.pumpAndSettle();
    controller.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () => controller.readerTextLinesForDocumentPage(0).isNotEmpty,
    );
    final line = controller.readerTextLinesForDocumentPage(0)
        .firstWhere((item) => item.text.contains('Alpha'));
    final charPoint = _scrollPageToGlobal(
      tester,
      controller,
      0,
      line.chars.first.quad.center,
    );

    await tester.tapAt(charPoint);
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    final selectedWord = controller.selectedText;
    final handlePoint = _scrollPageToGlobal(
      tester,
      controller,
      0,
      controller.selectionEnd!,
    );
    final handleGesture = await tester.startGesture(handlePoint);
    await handleGesture.moveTo(Offset(2, handlePoint.dy));
    await tester.pump();
    await handleGesture.up();
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    expect(controller.selectedText, selectedWord);

    // Pointer cancel clears a gesture-created selection.
    controller.clearTextSelection();
    await tester.pumpAndSettle();
    final cancelGesture = await tester.startGesture(charPoint);
    await tester.pump();
    expect(controller.hasTextSelection, isTrue);
    await cancelGesture.cancel();
    await tester.pump();
    expect(controller.hasTextSelection, isFalse);
    expect(find.byKey(const ValueKey('text-selection-bar')), findsNothing);

    // Releasing a drag outside the page box stays bounded and crash-free.
    final boundsGesture = await tester.startGesture(charPoint);
    await boundsGesture.moveTo(Offset(2, charPoint.dy));
    await tester.pump();
    await boundsGesture.up();
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isTrue);
    expect(controller.selectedText, isNotEmpty);
    expect(controller.pageIndex, 0);

    // Cancelling a handle drag preserves existing selection.
    controller.clearTextSelection();
    await tester.pumpAndSettle();
    await tester.tapAt(charPoint);
    await tester.pumpAndSettle();
    final preserved = controller.selectedText;
    final cancelHandlePoint = _scrollPageToGlobal(
      tester,
      controller,
      0,
      controller.selectionEnd!,
    );
    final cancelHandle = await tester.startGesture(cancelHandlePoint);
    await tester.pump();
    await cancelHandle.cancel();
    await tester.pump();
    expect(controller.hasTextSelection, isTrue);
    expect(controller.selectedText, preserved);
    expect(tester.takeException(), isNull);
  });

  testWidgets('continuous scroll view controller swap and dispose clear selection', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _ScrollTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controllers = (await tester.runAsync(() async {
      final created = <EditorController>[];
      for (var i = 0; i < 2; i++) {
        final file = File('${harness.dir.path}/swap-scroll-$i.pdf');
        _writeSelectionPdf(file, count: 1);
        final imported = await repo.importBook(
        file.path,
        preRenderSnapshots: true,
      );
        final controller = EditorController(
          repository: repo,
          opened: repo.openDocument(imported.id),
          readOnly: false,
        );
        await controller.initialize();
        controller.setReaderLayout(ReaderLayout.scroll);
        controller.setTool(EditorTool.textSelect);
        await controller.loadCurrentPageReaderData();
        created.add(controller);
      }
      return created;
    }))!;
    addTearDown(() {
      for (final controller in controllers) {
        if (!controller.isDisposed) controller.dispose();
      }
    });
    Widget appFor(EditorController controller) => MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(
        body: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => ReaderScrollView(controller: controller),
        ),
      ),
    );
    await tester.pumpWidget(appFor(controllers[0]));
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () => controllers[0].readerTextLinesForDocumentPage(0).isNotEmpty,
    );
    final line0 = controllers[0]
        .readerTextLinesForDocumentPage(0)
        .first
        .chars
        .first;
    expect(
      controllers[0].beginTextSelection(line0.quad.center),
      isTrue,
    );
    await tester.pump();
    expect(controllers[0].hasTextSelection, isTrue);

    await tester.pumpWidget(appFor(controllers[1]));
    await tester.pump();
    expect(controllers[0].hasTextSelection, isFalse);
    expect(controllers[1].hasTextSelection, isFalse);
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () => controllers[1].readerTextLinesForDocumentPage(0).isNotEmpty,
    );
    final line1 = controllers[1]
        .readerTextLinesForDocumentPage(0)
        .first
        .chars
        .first;
    expect(
      controllers[1].beginTextSelection(line1.quad.center),
      isTrue,
    );
    await tester.pump();
    expect(controllers[1].hasTextSelection, isTrue);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(controllers[1].hasTextSelection, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('continuous scroll pending search target clears on layout switch and dispose', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _ScrollTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeManyPagePdf(file, 4, width: 600, height: 180),
    );
    await _enableScrollLayout(tester);
    var state = _scrollState(tester);
    await _pumpUntil(
      tester,
      () =>
          controller.pages.every(
            (page) =>
                controller.readerRasterForPage(page.id) != null ||
                controller.readerRasterForPage(page.id) != null,
          ) &&
          controller.debugReaderVectorInFlight == 0,
    );
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 100)),
    );
    await tester.pumpAndSettle();
    final match = BookSearchMatch(
      pageIndex: 0,
      snippet: 'Alpha',
      quads: [_axisQuad(40, 130, 100, 150)],
    );
    repo.searchResult = BookSearchResult(query: 'Alpha', matches: [match]);
    unawaited(controller.searchInBook('Alpha'));
    await _pumpUntil(
      tester,
      () => controller.bookSearchStatus == BookSearchStatus.ready,
    );
    await tester.pumpAndSettle();
    expect(await controller.goToSearchMatch(0), isTrue);
    expect(state.debugPendingSearchTargetIndex, 0);
    controller.setReaderLayout(ReaderLayout.paged);
    await tester.pumpAndSettle();
    expect(controller.readerLayout, ReaderLayout.paged);
    expect(find.byType(CanvasView), findsOneWidget);
    expect(state.debugPendingSearchTargetIndex, isNull);

    await _enableScrollLayout(tester);
    state = _scrollState(tester);
    await _pumpUntil(
      tester,
      () =>
          controller.readerRasterForPage(controller.pages[0].id) != null &&
          controller.debugReaderVectorInFlight == 0,
    );
    await tester.pumpAndSettle();
    expect(await controller.goToSearchMatch(0), isTrue);
    expect(state.debugPendingSearchTargetIndex, 0);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(state.debugPendingSearchTargetIndex, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('continuous scroll text selection ignores note pages safely', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _ScrollTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeSelectionPdf(
        file,
        count: 2,
        width: 600,
        height: 300,
      ),
    );
    await _enableScrollLayout(tester);
    await _pumpUntil(
      tester,
      () =>
          controller.readerRasterForPage(controller.pages[0].id) != null &&
          controller.debugReaderVectorInFlight == 0,
    );
    await tester.pumpAndSettle();
    controller.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    await _pumpUntil(
      tester,
      () => controller.readerTextLinesForDocumentPage(0).isNotEmpty,
    );
    expect(controller.addPageAfterCurrent(), isTrue);
    await tester.pumpAndSettle();
    expect(controller.pages.length, 3);
    expect(controller.pages[1].isNotePage, isTrue);
    expect(controller.pageIndex, 1);
    final notePoint = _scrollPageToGlobal(
      tester,
      controller,
      1,
      const Offset(300, 150),
    );
    await tester.tapAt(notePoint);
    await tester.pumpAndSettle();
    expect(controller.hasTextSelection, isFalse);
    expect(controller.pageIndex, 1);
    expect(controller.readerLayout, ReaderLayout.scroll);
    expect(find.byType(ReaderScrollView), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => controller.flush());
  });

  testWidgets('custom page labels auto-load and drive paged chrome, picker, bookmarks, search, outline and editor indicator', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _PageLabelsRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    repo.readerInfo = BookReaderInfo(
      available: true,
      pageCount: 2,
      pageLabels: const ['  iv  ', '12'],
      outline: [
        BookOutlineNode(title: 'Chapter 1', pageIndex: 0),
        BookOutlineNode(title: 'Chapter 2', pageIndex: 1),
      ],
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      loadReader: false,
      writer: writeTestPdf,
    );
    final l10n = l10nOf(tester);
    Future<void> pumpUntilReady() async {
      await tester.pumpAndSettle();
    }

    await pumpUntilReady();
    expect(repo.readerInfoCalls, 1);
    expect(controller.readerInfo?.available, isTrue);
    expect(controller.pageLabelOrNumber(0), 'iv');
    expect(controller.pageLabelOrNumber(1), '12');
    expect(find.text(l10n.readingProgressFormat('iv', 2)), findsOneWidget);
    expect(find.text(l10n.readingProgressFormat(1, 2)), findsNothing);
    final bottomProgress = find.descendant(
      of: find.byKey(const ValueKey('reader-bottom-bar')),
      matching: find.byType(MeowoExpressiveScrubberTrack),
    );
    expect(
      tester.widget<MeowoExpressiveScrubberTrack>(bottomProgress).value,
      closeTo(0.5, 1e-6),
    );

    await tester.tap(find.byKey(const ValueKey('reader-next')));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 1);
    expect(find.text(l10n.readingProgressFormat('12', 2)), findsOneWidget);
    expect(
      tester.widget<MeowoExpressiveScrubberTrack>(bottomProgress).value,
      closeTo(1.0, 1e-6),
    );
    await tester.tap(find.byKey(const ValueKey('reader-prev')));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 0);

    String tileSemantics(String token, int displayIndex, int total) {
      final annotations = annotationCountText(l10n, 0);
      final numeric = l10n.pageTileSemantic(displayIndex + 1, total, annotations);
      final numericPrefix = l10n.readingProgressFormat(displayIndex + 1, total);
      final tokenPrefix = l10n.readingProgressFormat(token, total);
      return '$tokenPrefix${numeric.substring(numericPrefix.length)}';
    }

    // Page picker tiles/semantics use custom labels while jump stays numeric.
    await tester.tap(find.byKey(const ValueKey('reader-page-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-picker-sheet')), findsOneWidget);
    final sheetFinder = find.byKey(const ValueKey('page-picker-sheet'));
    expect(
      find.descendant(of: sheetFinder, matching: find.text('iv')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheetFinder, matching: find.text('12')),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label == tileSemantics('iv', 0, 2),
      ),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label == tileSemantics('12', 1, 2),
      ),
      findsOneWidget,
    );
    final jumpField = find.byKey(const ValueKey('page-jump-field'));
    await tester.enterText(jumpField, 'iv');
    await tester.pump();
    expect(
      tester.widget<TextField>(jumpField).controller?.text,
      isEmpty,
    );
    await tester.tap(find.byKey(const ValueKey('page-jump-go')));
    await tester.pump();
    expect(find.text(l10n.pageJumpInvalid(2)), findsOneWidget);
    await tester.enterText(jumpField, 'x2y');
    await tester.pump();
    expect(tester.widget<TextField>(jumpField).controller?.text, '2');
    await tester.tap(find.byKey(const ValueKey('page-jump-go')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-picker-sheet')), findsOneWidget);
    expect(controller.pageIndex, 1);
    await tester.tap(find.byKey(const ValueKey('page-picker-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-picker-sheet')), findsNothing);

    // Inserting a note page keeps source labels on their source pages and
    // falls back to the numeric document page for the note page.
    await tester.runAsync(() => controller.goToPage(0));
    await tester.pumpAndSettle();
    expect(controller.addPageAfterCurrent(), isTrue);
    await tester.pumpAndSettle();
    expect(controller.pages.length, 3);
    expect(controller.pageIndex, 1);
    expect(controller.pages[1].isNotePage, isTrue);
    expect(controller.pageLabelOrNumber(0), 'iv');
    expect(controller.pageLabelOrNumber(1), '2');
    expect(controller.pageLabelOrNumber(2), '12');
    expect(find.text(l10n.readingProgressFormat('2', 3)), findsOneWidget);
    expect(find.text(l10n.readingProgressFormat('12', 3)), findsNothing);

    await tester.tap(find.byKey(const ValueKey('reader-page-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-picker-sheet')), findsOneWidget);
    expect(
      find.descendant(of: sheetFinder, matching: find.text('iv')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheetFinder, matching: find.text('12')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheetFinder, matching: find.text('2')),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label == tileSemantics('2', 1, 3),
      ),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label == tileSemantics('12', 2, 3),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('page-picker-close')));
    await tester.pumpAndSettle();

    for (final page in controller.pages) {
      expect(controller.toggleBookmark(page.id), isNull);
    }
    await tester.pumpAndSettle();
    await _openReaderBookmarks(tester);
    final bookmarksSheet = _bookmarksPanelFinder();
    expect(bookmarksSheet, findsOneWidget);
    for (final token in ['iv', '2', '12']) {
      expect(
        find.descendant(
          of: bookmarksSheet,
          matching: find.text(l10n.readingProgressFormat(token, 3)),
        ),
        findsOneWidget,
        reason: token,
      );
    }
    await tester.tap(find.byKey(const ValueKey('reader-outline')));
    await tester.pumpAndSettle();

    // Search group headers use the mapped document page label.
    repo.searchResult = BookSearchResult(
      query: 'Alpha',
      matches: [
        BookSearchMatch(pageIndex: 0, snippet: 'Alpha'),
        BookSearchMatch(pageIndex: 1, snippet: 'Beta alpha'),
      ],
    );
    await tester.runAsync(() => controller.searchInBook('Alpha'));
    await tester.pumpAndSettle();
    expect(controller.bookSearchStatus, BookSearchStatus.ready);
    await tester.tap(find.byKey(const ValueKey('reader-search')));
    await tester.pumpAndSettle();
    final searchSheet = find.byKey(const ValueKey('book-search-sheet'));
    expect(searchSheet, findsOneWidget);
    expect(
      find.descendant(
        of: searchSheet,
        matching: find.text(
          '${l10n.readingProgressFormat('iv', 3)} · ${l10n.sourcePageLabel}',
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: searchSheet,
        matching: find.text(
          '${l10n.readingProgressFormat('12', 3)} · ${l10n.sourcePageLabel}',
        ),
      ),
      findsOneWidget,
    );
    await tester.tap(
      find.descendant(of: searchSheet, matching: find.byTooltip(l10n.close)),
    );
    await tester.pumpAndSettle();

    // Outline trailing numbers use the custom labels and ellipsize.
    await tester.tap(find.byKey(const ValueKey('reader-outline')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('nav-tab-outline')));
    await tester.pumpAndSettle();
    final outlineSheet = find.byKey(const ValueKey('outline-sheet'));
    expect(outlineSheet, findsOneWidget);
    expect(
      find.descendant(of: outlineSheet, matching: find.text('iv')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: outlineSheet, matching: find.text('12')),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('page-picker-close')));
    await tester.pumpAndSettle();
    expect(repo.readerInfoCalls, 1);

    // The paged editor indicator uses the same token after leaving reader mode.
    await tester.runAsync(() => controller.goToPage(2));
    await tester.pumpAndSettle();
    controller.setReaderMode(false);
    await tester.pumpAndSettle();
    expect(find.text(l10n.pageIndicator('12', 3)), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => controller.flush());
    await tester.pumpAndSettle();
  });

  testWidgets('continuous scroll auto-loads labels and uses custom tile semantics for init and controller swap', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repoA = _PageLabelsRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    repoA.readerInfo = BookReaderInfo(
      available: true,
      pageCount: 4,
      pageLabels: const [' Cover ', '', ' B ', 'B'],
    );
    final repoB = _PageLabelsRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    repoB.readerInfo = BookReaderInfo(
      available: true,
      pageCount: 2,
      pageLabels: const ['P', 'Q'],
    );
    final controllers = (await tester.runAsync(() async {
      final fileA = File('${harness.dir.path}/labels-scroll-a.pdf');
      _writeManyPagePdf(fileA, 4);
      final importedA = await repoA.importBook(fileA.path);
      final controllerA = EditorController(
        repository: repoA,
        opened: repoA.openDocument(importedA.id),
        readOnly: false,
      );
      await controllerA.initialize();
      controllerA.setReaderLayout(ReaderLayout.scroll);

      final fileB = File('${harness.dir.path}/labels-scroll-b.pdf');
      _writeManyPagePdf(fileB, 2);
      final importedB = await repoB.importBook(fileB.path);
      final controllerB = EditorController(
        repository: repoB,
        opened: repoB.openDocument(importedB.id),
        readOnly: false,
      );
      await controllerB.initialize();
      controllerB.setReaderLayout(ReaderLayout.scroll);
      return (a: controllerA, b: controllerB);
    }))!;
    addTearDown(() {
      if (!controllers.a.isDisposed) controllers.a.dispose();
      if (!controllers.b.isDisposed) controllers.b.dispose();
    });
    Widget appFor(EditorController controller) => MaterialApp(
      locale: const Locale('en'),
      supportedLocales: AppLocalizations.supportedLocales,
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: Scaffold(
        body: ListenableBuilder(
          listenable: controller,
          builder: (context, _) => ReaderScrollView(controller: controller),
        ),
      ),
    );

    expect(controllers.a.readerInfo, isNull);
    expect(controllers.a.customPageLabelForDocumentIndex(0), isNull);
    await tester.pumpWidget(appFor(controllers.a));
    await tester.pumpAndSettle();
    expect(repoA.readerInfoCalls, 1);
    expect(controllers.a.readerInfo?.pageLabels, [' Cover ', '', ' B ', 'B']);
    expect(controllers.a.pageLabelOrNumber(0), 'Cover');
    expect(controllers.a.pageLabelOrNumber(1), '2');
    expect(controllers.a.pageLabelOrNumber(2), '3');
    expect(controllers.a.pageLabelOrNumber(3), '4');

    final l10n = lookupAppLocalizations(const Locale('en'));
    final semantics = tester.ensureSemantics();
    expect(
      find.bySemanticsLabel(
        '${l10n.readingProgressFormat('Cover', 4)} · ${l10n.sourcePageLabel}',
      ),
      findsWidgets,
    );
    final state = tester.state<ReaderScrollViewState>(
      find.byType(ReaderScrollView),
    );
    await state.scrollToPage(1);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      find.bySemanticsLabel(
        '${l10n.readingProgressFormat(2, 4)} · ${l10n.sourcePageLabel}',
      ),
      findsWidgets,
    );
    await state.scrollToPage(3);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(
      find.bySemanticsLabel(
        '${l10n.readingProgressFormat(4, 4)} · ${l10n.sourcePageLabel}',
      ),
      findsWidgets,
    );
    expect(find.bySemanticsLabel(RegExp('Page B of 4')), findsNothing);

    // Swapping controllers triggers a fresh auto-load only for the new one.
    expect(controllers.b.readerInfo, isNull);
    await tester.pumpWidget(appFor(controllers.b));
    await tester.pumpAndSettle();
    expect(repoA.readerInfoCalls, 1);
    expect(repoB.readerInfoCalls, 1);
    expect(controllers.b.readerInfo?.pageLabels, ['P', 'Q']);
    expect(controllers.b.pageLabelOrNumber(0), 'P');
    expect(controllers.b.pageLabelOrNumber(1), 'Q');
    expect(
      find.bySemanticsLabel(
        '${l10n.readingProgressFormat('P', 2)} · ${l10n.sourcePageLabel}',
      ),
      findsWidgets,
    );
    semantics.dispose();
    expect(tester.takeException(), isNull);
  });

  testWidgets('page picker auto-loads labels once for reading books and skips non-books', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _PageLabelsRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    repo.readerInfo = BookReaderInfo(
      available: true,
      pageCount: 4,
      pageLabels: const [' A ', 'A', 'bad\t', ' B '],
      outline: const [],
    );
    final setup = (await tester.runAsync(() async {
      final file = File('${harness.dir.path}/labels-picker.pdf');
      _writeManyPagePdf(file, 4);
      final imported = await repo.importBook(
        file.path,
        preRenderSnapshots: true,
      );
      final controller = EditorController(
        repository: repo,
        opened: repo.openDocument(imported.id),
        readOnly: false,
      );
      await controller.initialize();
      final paged = repo.createDocument(
        title: 'Paged',
        kind: DocumentKind.paged,
      );
      final pagedController = EditorController(
        repository: repo,
        opened: paged,
        readOnly: false,
      );
      await pagedController.initialize();
      return (book: controller, paged: pagedController);
    }))!;
    addTearDown(() {
      if (!setup.book.isDisposed) setup.book.dispose();
      if (!setup.paged.isDisposed) setup.paged.dispose();
    });
    final l10n = lookupAppLocalizations(const Locale('en'));

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: ListenableBuilder(
            listenable: setup.book,
            builder: (context, _) => PagePickerSheet(controller: setup.book),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(repo.readerInfoCalls, 1);
    expect(
      setup.book.readerInfo?.pageLabels,
      [' A ', 'A', 'bad\t', ' B '],
    );
    expect(setup.book.pageLabelOrNumber(0), '1');
    expect(setup.book.pageLabelOrNumber(1), '2');
    expect(setup.book.pageLabelOrNumber(2), '3');
    expect(setup.book.pageLabelOrNumber(3), 'B');
    final picker = find.byKey(const ValueKey('page-picker-sheet'));
    expect(
      find.descendant(of: picker, matching: find.text('A')),
      findsNothing,
    );
    for (final token in ['1', '2', '3', 'B']) {
      expect(
        find.descendant(of: picker, matching: find.text(token)),
        findsOneWidget,
        reason: token,
      );
    }
    final annotations = annotationCountText(l10n, 0);
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label ==
                l10n.pageTileSemantic(1, 4, annotations),
      ),
      findsOneWidget,
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label ==
                '${l10n.readingProgressFormat('B', 4)}, $annotations',
      ),
      findsOneWidget,
    );

    // Non-book page pickers never request reader info.
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: ListenableBuilder(
            listenable: setup.paged,
            builder: (context, _) =>
                PagePickerSheet(controller: setup.paged),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(repo.readerInfoCalls, 1);
    expect(setup.paged.readerInfo, isNull);
    expect(setup.paged.pageLabelOrNumber(0), '1');
  });

  testWidgets('page labels display and auto-load read-only without writes', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final opened = (await tester.runAsync(() async {
      final file = File('${harness.dir.path}/labels-readonly.pdf');
      writeTestPdf(file);
      final imported = await harness.repository.importBook(file.path);
      final secondCore = await MeowoCore.open(harness.dir.path);
      final repo = _PageLabelsRepository(
        core: secondCore,
        libraryRoot: harness.dir.path,
      );
      repo.readerInfo = BookReaderInfo(
        available: true,
        pageCount: 2,
        pageLabels: const ['iv', 'v'],
        outline: const [],
      );
      final workspace = WorkspaceController(repository: repo);
      await workspace.initialize();
      await workspace.openDocument(imported.id);
      return (
        secondCore: secondCore,
        repo: repo,
        workspace: workspace,
        controller: workspace.activeTab!,
      );
    }))!;
    addTearDown(() async {
      opened.workspace.dispose();
      opened.secondCore.close();
    });
    final controller = opened.controller;
    expect(opened.repo.readOnly, isTrue);
    expect(controller.readOnly, isTrue);
    final writesAfterOpen = opened.repo.setSettingCalls;
    expect(controller.readerInfo, isNull);

    await tester.pumpWidget(MeowoApp(workspace: opened.workspace));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    expect(opened.repo.readerInfoCalls, 1);
    expect(controller.readerInfo?.pageLabels, ['iv', 'v']);
    expect(controller.pageLabelOrNumber(0), 'iv');
    expect(controller.pageLabelOrNumber(1), 'v');
    expect(find.text(l10n.readingProgressFormat('iv', 2)), findsOneWidget);
    expect(opened.repo.setSettingCalls, writesAfterOpen);

    await tester.tap(find.byKey(const ValueKey('reader-page-button')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('page-picker-sheet')),
        matching: find.text('iv'),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const ValueKey('page-picker-close')));
    await tester.pumpAndSettle();
    final bookmarkButton = tester.widget<IconButton>(
      find.byKey(const ValueKey('reader-bookmark')),
    );
    expect(bookmarkButton.onPressed, isNull);
    expect(opened.repo.readerInfoCalls, 1);
    expect(opened.repo.setSettingCalls, writesAfterOpen);
    expect(tester.takeException(), isNull);
  });

  testWidgets('page picker auto-loads labels for annotate-mode books', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _PageLabelsRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    repo.readerInfo = BookReaderInfo(
      available: true,
      pageCount: 2,
      pageLabels: const ['i', 'ii'],
      outline: const [],
    );
    final controller = (await tester.runAsync(() async {
      final file = File('${harness.dir.path}/labels-annotate.pdf');
      writeTestPdf(file);
      final imported = await repo.importBook(
        file.path,
        preRenderSnapshots: true,
      );
      final opened = repo.openDocument(imported.id);
      final c = EditorController(
        repository: repo,
        opened: opened,
        readOnly: false,
      );
      await c.initialize();
      c.setReaderMode(false);
      return c;
    }))!;
    addTearDown(() {
      if (!controller.isDisposed) controller.dispose();
    });
    expect(controller.readerMode, isFalse);
    expect(controller.readerInfo, isNull);

    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => PagePickerSheet(controller: controller),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(repo.readerInfoCalls, 1);
    expect(controller.pageLabelOrNumber(0), 'i');
    expect(controller.pageLabelOrNumber(1), 'ii');
    final picker = find.byKey(const ValueKey('page-picker-sheet'));
    expect(
      find.descendant(of: picker, matching: find.text('i')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: picker, matching: find.text('ii')),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('long custom page labels fit 360 width at 200% text and landscape', (tester) async {
    _setSurface(tester, const Size(360, 800), textScale: 2.0);
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final longLabel = 'Chapter ${'X' * 100}';
    final repo = _PageLabelsRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    repo.readerInfo = BookReaderInfo(
      available: true,
      pageCount: 2,
      pageLabels: [longLabel, ' ii '],
      outline: [
        BookOutlineNode(title: 'Chapter 1', pageIndex: 0),
        BookOutlineNode(title: 'Chapter 2', pageIndex: 1),
      ],
    );
    repo.searchResult = BookSearchResult(
      query: 'Alpha',
      matches: [
        BookSearchMatch(pageIndex: 0, snippet: 'Alpha'),
      ],
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      loadReader: false,
      writer: writeTestPdf,
    );
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    expect(repo.readerInfoCalls, 1);
    expect(controller.pageLabelOrNumber(0), longLabel);
    expect(tester.takeException(), isNull);

    final bottomProgressText = tester.widget<Text>(
      find.descendant(
        of: find.byKey(const ValueKey('reader-bottom-bar')),
        matching: find.text(l10n.readingProgressFormat(longLabel, 2)),
      ),
    );
    expect(bottomProgressText.maxLines, 2);
    expect(bottomProgressText.overflow, TextOverflow.ellipsis);

    await tester.tap(find.byKey(const ValueKey('reader-page-button')));
    await tester.pumpAndSettle();
    final sheet = find.byKey(const ValueKey('page-picker-sheet'));
    final tileToken = find.descendant(
      of: sheet,
      matching: find.text(longLabel),
    );
    expect(tileToken, findsOneWidget);
    expect(tester.widget<Text>(tileToken).maxLines, 1);
    expect(tester.widget<Text>(tileToken).overflow, TextOverflow.ellipsis);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('page-picker-close')));
    await tester.pumpAndSettle();

    expect(controller.toggleBookmark(controller.pages.first.id), isNull);
    await tester.pumpAndSettle();
    await _openReaderBookmarks(tester);
    final bookmarks = _bookmarksPanelFinder();
    final bookmarkTitle = find.descendant(
      of: bookmarks,
      matching: find.text(l10n.readingProgressFormat(longLabel, 2)),
    );
    expect(bookmarkTitle, findsOneWidget);
    expect(tester.widget<Text>(bookmarkTitle).maxLines, 2);
    expect(tester.widget<Text>(bookmarkTitle).overflow, TextOverflow.ellipsis);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip(l10n.close).first);
    await tester.pumpAndSettle();

    await tester.runAsync(() => controller.searchInBook('Alpha'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reader-search')));
    await tester.pumpAndSettle();
    final searchSheet = find.byKey(const ValueKey('book-search-sheet'));
    final searchHeader = find.descendant(
      of: searchSheet,
      matching: find.text(
        '${l10n.readingProgressFormat(longLabel, 2)} · ${l10n.sourcePageLabel}',
      ),
    );
    expect(searchHeader, findsOneWidget);
    expect(tester.widget<Text>(searchHeader).maxLines, 2);
    expect(tester.widget<Text>(searchHeader).overflow, TextOverflow.ellipsis);
    expect(tester.takeException(), isNull);
    await tester.tap(
      find.descendant(of: searchSheet, matching: find.byTooltip(l10n.close)),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('reader-outline')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('nav-tab-outline')));
    await tester.pumpAndSettle();
    final outlineSheet = find.byKey(const ValueKey('outline-sheet'));
    final outlineToken = find.descendant(
      of: outlineSheet,
      matching: find.text(longLabel),
    );
    expect(outlineToken, findsOneWidget);
    expect(tester.widget<Text>(outlineToken).maxLines, 1);
    expect(tester.widget<Text>(outlineToken).overflow, TextOverflow.ellipsis);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('page-picker-close')));
    await tester.pumpAndSettle();

    // Landscape viewport keeps long labels ellipsized without overflow.
    _setSurface(tester, const Size(640, 360));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reader-page-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-picker-sheet')), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('page-picker-close')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.runAsync(() => controller.flush());
    await tester.pumpAndSettle();
  });

  testWidgets('book search sheet auto-scrolls active match and ignores unrelated rebuilds', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _SearchTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: writeTestPdf,
    );
    final matches = [
      for (var i = 0; i < 40; i++)
        BookSearchMatch(pageIndex: 0, snippet: 'Match $i'),
    ];
    repo.searchResult = BookSearchResult(query: 'Match', matches: matches);
    await tester.runAsync(() => controller.searchInBook('Match'));
    await tester.pumpAndSettle();
    expect(controller.bookSearchStatus, BookSearchStatus.ready);
    expect(await controller.goToSearchMatch(20), isTrue);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('reader-search')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reader-search-bar')), findsNothing);
    final resultsFinder = find.byKey(const ValueKey('book-search-results'));
    expect(resultsFinder, findsOneWidget);
    final scrollController = tester
        .widget<SingleChildScrollView>(resultsFinder)
        .controller!;
    expect(scrollController.offset, greaterThan(0));
    final centeredOffset = scrollController.offset;
    expect(
      tester.getCenter(find.byKey(const ValueKey('search-match-20'))).dy,
      closeTo(tester.getCenter(resultsFinder).dy, 1.0),
    );

    // Manual scrolling is not fought by an unrelated controller notification
    // that keeps the result identity, active index and navigation generation.
    await tester.drag(resultsFinder, const Offset(0, 220));
    await tester.pumpAndSettle();
    final manualOffset = scrollController.offset;
    expect(manualOffset, lessThan(centeredOffset - 50));
    await tester.runAsync(() => controller.goToPage(1));
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 1);
    expect(scrollController.offset, closeTo(manualOffset, 0.5));

    // Active index changes scroll the new active row into view.
    await tester.tap(find.byKey(const ValueKey('book-search-next')));
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 21);
    final centered21Offset = scrollController.offset;
    expect(centered21Offset, greaterThan(manualOffset));
    expect(
      tester.getCenter(find.byKey(const ValueKey('search-match-21'))).dy,
      closeTo(tester.getCenter(resultsFinder).dy, 1.0),
    );

    // Same-index re-selection (navigation generation change) scrolls again.
    await tester.drag(resultsFinder, const Offset(0, 260));
    await tester.pumpAndSettle();
    final awayOffset = scrollController.offset;
    expect(awayOffset, lessThan(centered21Offset - 50));
    await tester.runAsync(() => controller.goToSearchMatch(21));
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 21);
    expect(scrollController.offset, isNot(closeTo(awayOffset, 0.5)));
    expect(
      tester.getCenter(find.byKey(const ValueKey('search-match-21'))).dy,
      closeTo(tester.getCenter(resultsFinder).dy, 1.0),
    );

    // A new result without an active match returns to the top.
    repo.searchResult = BookSearchResult(
      query: 'Other',
      matches: [
        for (var i = 0; i < 40; i++)
          BookSearchMatch(pageIndex: 0, snippet: 'Other $i'),
      ],
    );
    await tester.runAsync(() => controller.searchInBook('Other'));
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, -1);
    expect(scrollController.offset, closeTo(0, 0.5));
  });

  testWidgets('book search sheet step failure keeps inline save error', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _SearchTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeManyPagePdf(file, 2),
    );
    repo.searchResult = BookSearchResult(
      query: 'Alpha',
      matches: [
        BookSearchMatch(pageIndex: 0, snippet: 'Alpha'),
        BookSearchMatch(pageIndex: 1, snippet: 'Alpha two'),
      ],
    );
    await tester.runAsync(() => controller.searchInBook('Alpha'));
    await tester.pumpAndSettle();
    expect(await controller.goToSearchMatch(0), isTrue);
    await tester.pumpAndSettle();
    controller.addStroke(
      const [Offset(10, 10), Offset(60, 60)],
      const [1, 1],
      false,
    );
    repo.failSave = true;
    expect(await controller.flush(), isFalse);
    expect(controller.saveStatus, SaveStatus.failed);
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);

    await tester.tap(find.byKey(const ValueKey('reader-search')));
    await tester.pumpAndSettle();
    final sheet = find.byKey(const ValueKey('book-search-sheet'));
    expect(sheet, findsOneWidget);
    expect(
      find.descendant(of: sheet, matching: find.text(l10n.saveFailedBody)),
      findsNothing,
    );
    await tester.tap(find.byKey(const ValueKey('book-search-next')));
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 0);
    expect(controller.pageIndex, 0);
    expect(controller.saveStatus, SaveStatus.failed);
    expect(
      find.descendant(of: sheet, matching: find.text(l10n.saveFailedBody)),
      findsOneWidget,
    );
    expect(sheet, findsOneWidget);
    repo.failSave = false;
    controller.retrySave();
    await tester.pumpAndSettle();
  });

  testWidgets('reader search bar reflects states, hides while sheet open and clears', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _SearchTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: writeTestPdf,
    );
    final l10n = l10nOf(tester);
    expect(find.byKey(const ValueKey('reader-search-bar')), findsNothing);

    final completer = Completer<BookSearchResult>();
    repo.searchCompleter = completer;
    unawaited(controller.searchInBook('Alpha'));
    await tester.pump();
    expect(controller.bookSearchStatus, BookSearchStatus.loading);
    expect(find.byKey(const ValueKey('reader-search-bar')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('reader-search-bar')),
        matching: find.text(l10n.searchLoading),
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('reader-search-prev')),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('reader-search-next')),
          )
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('reader-search-clear')),
          )
          .onPressed,
      isNotNull,
    );

    repo.searchCompleter = null;
    completer.complete(
      BookSearchResult(
        query: 'Alpha',
        matches: [
          for (var i = 0; i < 3; i++)
            BookSearchMatch(pageIndex: 0, snippet: 'Alpha $i'),
        ],
      ),
    );
    await _pumpUntil(
      tester,
      () => controller.bookSearchStatus == BookSearchStatus.ready,
    );
    await tester.pumpAndSettle();
    expect(find.text(searchMatchCountText(l10n, 3)), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('reader-search-next')),
          )
          .onPressed,
      isNotNull,
    );

    await tester.tap(find.byKey(const ValueKey('reader-search-next')));
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 0);
    expect(find.text(l10n.searchMatchPosition(1, 3)), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('reader-search-clear')));
    await tester.pumpAndSettle();
    expect(controller.bookSearchStatus, BookSearchStatus.idle);
    expect(controller.bookSearchQuery, isEmpty);
    expect(find.byKey(const ValueKey('reader-search-bar')), findsNothing);

    repo.searchError = MeowoException('vector_unavailable', 'no text');
    await tester.runAsync(() => controller.searchInBook('bad'));
    await tester.pumpAndSettle();
    expect(controller.bookSearchStatus, BookSearchStatus.error);
    expect(
      find.text(errorCodeText(l10n, controller.bookSearchError ?? '')),
      findsOneWidget,
    );
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('reader-search-next')),
          )
          .onPressed,
      isNull,
    );
    repo.searchError = null;

    repo.searchResult = BookSearchResult(query: 'none', matches: const []);
    await tester.runAsync(() => controller.searchInBook('none'));
    await tester.pumpAndSettle();
    expect(controller.bookSearchStatus, BookSearchStatus.ready);
    expect(find.text(l10n.searchNoResults), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('reader-search-prev')),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const ValueKey('reader-search-clear')));
    await tester.pumpAndSettle();

    // Re-enter a ready result, then open the sheet: the persistent bar hides
    // to avoid duplicate status text/tooltips while the panel is shown.
    repo.searchResult = BookSearchResult(
      query: 'Alpha',
      matches: [BookSearchMatch(pageIndex: 0, snippet: 'Alpha')],
    );
    await tester.runAsync(() => controller.searchInBook('Alpha'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reader-search')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('book-search-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('reader-search-bar')), findsNothing);
    expect(find.byTooltip(l10n.previousMatch), findsOneWidget);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('book-search-sheet')),
        matching: find.byTooltip(l10n.close),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reader-search-bar')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('reader-search-clear')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reader-search-bar')), findsNothing);
  });

  testWidgets('reader search bar uses stored-text icon plus snackbar without visible duplicate', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _SearchTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: writeTestPdf,
    );
    repo.searchResult = BookSearchResult(
      query: 'stored',
      mode: BookSearchMode.storedText,
      matches: [BookSearchMatch(pageIndex: 0, snippet: 'stored')],
    );
    await tester.runAsync(() => controller.searchInBook('stored'));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    final bar = find.byKey(const ValueKey('reader-search-bar'));
    expect(bar, findsOneWidget);
    final infoIcon = find.byKey(const ValueKey('reader-search-text-only'));
    expect(infoIcon, findsOneWidget);
    final infoTooltip = tester.widget<Tooltip>(
      find.ancestor(of: infoIcon, matching: find.byType(Tooltip)).first,
    );
    expect(infoTooltip.message, l10n.searchTextOnlyNotice);
    expect(infoTooltip.excludeFromSemantics, isTrue);
    expect(
      tester
          .widget<Semantics>(
            find.ancestor(of: infoIcon, matching: find.byType(Semantics)).first,
          )
          .properties
          .label,
      l10n.searchTextOnlyNotice,
    );
    expect(
      find.byWidgetPredicate(
        (widget) =>
            widget is Semantics &&
            widget.properties.label == l10n.searchTextOnlyNotice,
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: bar,
        matching: find.text(l10n.searchTextOnlyNotice),
      ),
      findsNothing,
    );
    expect(find.text(l10n.searchTextOnlyNotice), findsNothing);
    expect(controller.bookSearchResult?.textOnly, isTrue);

    await tester.tap(find.byKey(const ValueKey('reader-search-next')));
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 0);
    expect(find.text(l10n.searchTextOnlyNotice), findsOneWidget);
    expect(
      find.descendant(
        of: bar,
        matching: find.text(l10n.searchTextOnlyNotice),
      ),
      findsNothing,
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('reader search bar save failure notifies; non-save failure shows generic error', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _SearchTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeManyPagePdf(file, 2),
    );
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));
    final match0 = BookSearchMatch(
      pageIndex: 0,
      snippet: 'Alpha one',
      quads: [_axisQuad(140, 190, 160, 210)],
    );
    final match1 = BookSearchMatch(
      pageIndex: 1,
      snippet: 'Alpha two',
      quads: [_axisQuad(40, 40, 80, 60)],
    );
    final point0 = const Offset(150, 200);
    final point1 = const Offset(60, 50);
    repo.searchResult = BookSearchResult(
      query: 'Alpha',
      matches: [match0, match1],
    );
    await tester.runAsync(() => controller.searchInBook('Alpha'));
    await tester.pumpAndSettle();
    expect(await controller.goToSearchMatch(0), isTrue);
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    final canvasCenter = tester
        .getSize(find.byKey(const ValueKey('meowo-canvas')))
        .center(Offset.zero);
    expect(state.zoom, closeTo(kPagedSearchRevealMinZoom, 0.001));
    expect(
      (state.worldToScreen(point0) - canvasCenter).distance,
      lessThan(1.0),
    );
    expect(find.text(l10n.searchMatchPosition(1, 2)), findsOneWidget);
    final rectBeforeFailure = state.pagePixelRect!;
    final zoomBeforeFailure = state.zoom;
    final pointBeforeFailure = state.worldToScreen(point0);
    controller.addStroke(
      const [Offset(10, 10), Offset(60, 60)],
      const [1, 1],
      false,
    );
    repo.failSave = true;
    await tester.tap(find.byKey(const ValueKey('reader-search-next')));
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 0);
    expect(controller.pageIndex, 0);
    expect(controller.saveStatus, SaveStatus.failed);
    expect(controller.hasUnsavedChanges, isTrue);
    expect(find.text(l10n.saveFailedBody), findsOneWidget);
    expect(find.text(l10n.searchMatchPosition(1, 2)), findsOneWidget);
    expect(state.zoom, closeTo(zoomBeforeFailure, 0.001));
    expect(state.pagePixelRect, rectBeforeFailure);
    expect(state.worldToScreen(point0), pointBeforeFailure);

    repo.failSave = false;
    controller.retrySave();
    await tester.pumpAndSettle();
    expect(controller.saveStatus, SaveStatus.saved);

    // Non-save page load failure also reports generic feedback and keeps the
    // active match/page/viewport unchanged.
    repo.failingPageIds.add(controller.pages[1].id);
    await tester.tap(find.byKey(const ValueKey('reader-search-next')));
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 0);
    expect(controller.pageIndex, 0);
    expect(find.text(l10n.errorGeneric), findsOneWidget);
    expect(find.text(l10n.searchMatchPosition(1, 2)), findsOneWidget);
    expect(state.zoom, closeTo(zoomBeforeFailure, 0.001));
    expect(state.pagePixelRect, rectBeforeFailure);
    expect(state.worldToScreen(point0), pointBeforeFailure);

    repo.failingPageIds.clear();
    await tester.tap(find.byKey(const ValueKey('reader-search-next')));
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 1);
    expect(controller.pageIndex, 1);
    expect(find.text(l10n.searchMatchPosition(2, 2)), findsOneWidget);
    expect(
      (state.worldToScreen(point1) - canvasCenter).distance,
      lessThan(1.0),
    );
    await tester.runAsync(() => controller.flush());
  });

  testWidgets('reader search bar fits 360@200%, landscape, selection and hidden chrome exclusion', (tester) async {
    _setSurface(tester, const Size(360, 800), textScale: 2.0);
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _SearchTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: writeTestPdf,
    );
    repo.searchResult = BookSearchResult(
      query: 'Alpha',
      matches: [
        for (var i = 0; i < 12; i++)
          BookSearchMatch(pageIndex: 0, snippet: 'Alpha $i'),
      ],
    );
    await tester.runAsync(() => controller.searchInBook('Alpha'));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    final bar = find.byKey(const ValueKey('reader-search-bar'));
    expect(bar, findsOneWidget);
    expect(tester.takeException(), isNull);
    final statusText = find.descendant(
      of: bar,
      matching: find.text(searchMatchCountText(l10n, 12)),
    );
    expect(statusText, findsOneWidget);
    expect(tester.widget<Text>(statusText).maxLines, 2);
    expect(tester.widget<Text>(statusText).overflow, TextOverflow.ellipsis);
    for (final key in [
      'reader-search-prev',
      'reader-search-next',
      'reader-search-clear',
    ]) {
      final size = tester.getSize(find.byKey(ValueKey(key)));
      expect(size.width, inInclusiveRange(44, 48), reason: key);
      expect(size.height, inInclusiveRange(44, 48), reason: key);
    }
    final barRect = tester.getRect(bar);
    expect(barRect.left, greaterThanOrEqualTo(-0.5));
    expect(barRect.right, lessThanOrEqualTo(360.5));

    await _pumpUntil(tester, () => controller.currentTextLines.isNotEmpty);
    controller.setTool(EditorTool.textSelect);
    expect(
      controller.beginTextSelection(
        controller.currentTextLines.first.chars.first.quad.center,
      ),
      isTrue,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('text-selection-bar')), findsOneWidget);
    expect(bar, findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(
      tester.getRect(find.byKey(const ValueKey('text-selection-bar'))).bottom,
      lessThanOrEqualTo(tester.getRect(bar).top + 0.5),
    );
    controller.clearTextSelection();
    controller.setTool(EditorTool.hand);
    await tester.pumpAndSettle();

    _setSurface(tester, const Size(640, 360));
    await tester.pumpAndSettle();
    expect(bar, findsOneWidget);
    expect(tester.takeException(), isNull);
    expect(tester.getRect(bar).right, lessThanOrEqualTo(640.5));

    final canvasRect = tester.getRect(find.byKey(const ValueKey('meowo-canvas')));
    await tester.tapAt(canvasRect.center);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<IgnorePointer>(
            find
                .ancestor(of: bar, matching: find.byType(IgnorePointer))
                .first,
          )
          .ignoring,
      isTrue,
    );
    expect(
      tester
          .widget<ExcludeFocus>(
            find.ancestor(of: bar, matching: find.byType(ExcludeFocus)).first,
          )
          .excluding,
      isTrue,
    );
    expect(
      tester
          .widget<ExcludeSemantics>(
            find
                .ancestor(of: bar, matching: find.byType(ExcludeSemantics))
                .first,
          )
          .excluding,
      isTrue,
    );
    for (var i = 0; i < 10; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await tester.pump();
      final focusContext = FocusManager.instance.primaryFocus?.context;
      if (focusContext == null) continue;
      expect(
        focusContext.findAncestorWidgetOfExactType<ReaderSearchMatchBar>(),
        isNull,
      );
    }
    await tester.tapAt(canvasRect.center);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<IgnorePointer>(
            find
                .ancestor(of: bar, matching: find.byType(IgnorePointer))
                .first,
          )
          .ignoring,
      isFalse,
    );
    expect(bar, findsOneWidget);
  });

  testWidgets('paged search reveal zooms to match, preserves static picture and ignores unusable matches', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _SearchTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: writeTestPdf,
    );
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));
    await _pumpUntil(tester, () => controller.currentRaster != null);
    await tester.pumpAndSettle();
    final canvas = find.byKey(const ValueKey('meowo-canvas'));
    final canvasCenter = tester.getSize(canvas).center(Offset.zero);
    expect(state.zoom, closeTo(1.0, 0.001));
    final initialRecords = state.staticPictureRecordCount;
    expect(initialRecords, greaterThan(0));

    final match0 = BookSearchMatch(
      pageIndex: 0,
      snippet: 'Alpha',
      quads: [_axisQuad(120, 170, 180, 200)],
    );
    final match1 = BookSearchMatch(
      pageIndex: 0,
      snippet: 'Alpha',
      quads: [_axisQuad(20, 20, 80, 50)],
    );
    final point0 = const Offset(150, 185);
    final point1 = const Offset(50, 35);
    repo.searchResult = BookSearchResult(
      query: 'Alpha',
      matches: [match0, match1],
    );
    await tester.runAsync(() => controller.searchInBook('Alpha'));
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, -1);
    expect(state.zoom, closeTo(1.0, 0.001));
    expect(state.staticPictureRecordCount, initialRecords);

    expect(await controller.goToSearchMatch(0), isTrue);
    await tester.pumpAndSettle();
    expect(state.zoom, closeTo(kPagedSearchRevealMinZoom, 0.001));
    expect(
      (state.worldToScreen(point0) - canvasCenter).distance,
      lessThan(1.0),
    );
    expect(state.staticPictureRecordCount, initialRecords);

    state.panByScreen(const Offset(120, 80));
    await tester.pump();
    expect(
      (state.worldToScreen(point0) - canvasCenter).distance,
      greaterThan(10.0),
    );
    expect(await controller.goToSearchMatch(0), isTrue);
    await tester.pumpAndSettle();
    expect(state.zoom, closeTo(kPagedSearchRevealMinZoom, 0.001));
    expect(
      (state.worldToScreen(point0) - canvasCenter).distance,
      lessThan(1.0),
    );

    state.zoomBy(1.5);
    await tester.pumpAndSettle();
    expect(state.zoom, closeTo(3.0, 0.01));
    state.panByScreen(const Offset(-80, -70));
    await tester.pump();
    expect(await controller.goToSearchMatch(0), isTrue);
    await tester.pumpAndSettle();
    expect(state.zoom, closeTo(3.0, 0.01));
    expect(
      (state.worldToScreen(point0) - canvasCenter).distance,
      lessThan(1.0),
    );
    expect(await controller.goToSearchMatch(1), isTrue);
    await tester.pumpAndSettle();
    expect(
      (state.worldToScreen(point1) - canvasCenter).distance,
      lessThan(1.0),
    );
    expect(state.staticPictureRecordCount, initialRecords);

    controller.clearBookSearch();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reader-search-bar')), findsNothing);
    expect(state.zoom, closeTo(3.0, 0.01));
    expect(
      (state.worldToScreen(point1) - canvasCenter).distance,
      lessThan(1.0),
    );

    final stored = BookSearchMatch(pageIndex: 0, snippet: 'stored');
    repo.searchResult = BookSearchResult(
      query: 'stored',
      mode: BookSearchMode.storedText,
      matches: [stored],
    );
    await tester.runAsync(() => controller.searchInBook('stored'));
    await tester.pumpAndSettle();
    expect(await controller.goToSearchMatch(0), isTrue);
    await tester.pumpAndSettle();
    expect(state.zoom, closeTo(3.0, 0.01));
    expect(
      (state.worldToScreen(point1) - canvasCenter).distance,
      lessThan(1.0),
    );
    expect(state.staticPictureRecordCount, initialRecords);

    final invalid = BookSearchMatch(
      pageIndex: 0,
      snippet: 'bad',
      quads: [
        TextQuad(
          ul: const Offset(double.nan, 0),
          ur: const Offset(1, 0),
          ll: const Offset(0, 1),
          lr: const Offset(1, 1),
        ),
      ],
    );
    repo.searchResult = BookSearchResult(query: 'bad', matches: [invalid]);
    await tester.runAsync(() => controller.searchInBook('bad'));
    await tester.pumpAndSettle();
    expect(await controller.goToSearchMatch(0), isTrue);
    await tester.pumpAndSettle();
    expect(state.zoom, closeTo(3.0, 0.01));
    expect(
      (state.worldToScreen(point1) - canvasCenter).distance,
      lessThan(1.0),
    );
    expect(state.staticPictureRecordCount, initialRecords);

    // Non-reader mode ignores search navigation for reveal purposes.
    repo.searchResult = BookSearchResult(
      query: 'Alpha',
      matches: [match0],
    );
    await tester.runAsync(() => controller.searchInBook('Alpha'));
    await tester.pumpAndSettle();
    controller.setReaderMode(false);
    controller.setTool(EditorTool.pen);
    await tester.pumpAndSettle();
    expect(find.byType(CanvasView), findsOneWidget);
    final beforeRect = state.pagePixelRect!;
    expect(await controller.goToSearchMatch(0), isTrue);
    await tester.pumpAndSettle();
    expect(state.pagePixelRect, beforeRect);

    controller.setReaderMode(true);
    controller.setTool(EditorTool.hand);
    await tester.pumpAndSettle();
    state.resetToFit();
    await tester.pumpAndSettle();
    expect(state.zoom, closeTo(1.0, 0.001));
    final beforeDirect = state.staticPictureRecordCount;
    expect(state.revealPagePoint(const Offset(double.nan, 10)), isFalse);
    expect(
      state.revealPagePoint(const Offset(150, 200), minZoom: double.nan),
      isFalse,
    );
    expect(state.zoom, closeTo(1.0, 0.001));
    expect(
      state.revealPagePoint(const Offset(150, 200), minZoom: 1.25),
      isTrue,
    );
    await tester.pumpAndSettle();
    expect(state.zoom, closeTo(1.25, 0.001));
    expect(state.staticPictureRecordCount, beforeDirect);
    expect(kPagedSearchRevealMinZoom, 2.0);
  });

  testWidgets('read-only reader search bar and paged reveal work with zero writes', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final docId = (await tester.runAsync(() async {
      final file = File('${harness.dir.path}/ro-search.pdf');
      writeTestPdf(file);
      final imported = await harness.repository.importBook(file.path);
      return imported.id;
    }))!;
    final second = await _openReadOnlySearchBook(tester, harness, docId);
    addTearDown(() async {
      second.workspace.dispose();
      second.core.close();
    });
    await tester.pumpWidget(MeowoApp(workspace: second.workspace));
    await tester.pumpAndSettle();
    final controller = second.controller;
    final repo = second.repository;
    final l10n = l10nOf(tester);
    await _pumpUntil(tester, () => controller.currentRaster != null);
    await tester.pumpAndSettle();
    expect(controller.readOnly, isTrue);
    expect(controller.readerMode, isTrue);
    expect(controller.readerLayout, ReaderLayout.paged);
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));
    final canvas = find.byKey(const ValueKey('meowo-canvas'));
    final canvasCenter = tester.getSize(canvas).center(Offset.zero);
    final initialRecords = state.staticPictureRecordCount;
    final match = BookSearchMatch(
      pageIndex: 0,
      snippet: 'Alpha',
      quads: [_axisQuad(140, 190, 160, 210)],
    );
    final point = const Offset(150, 200);
    repo.searchResult = BookSearchResult(
      query: 'Alpha',
      matches: [match],
    );
    repo.setSettingCalls = 0;
    repo.saveCalls = 0;
    await tester.runAsync(() => controller.searchInBook('Alpha'));
    await tester.pumpAndSettle();
    expect(controller.bookSearchStatus, BookSearchStatus.ready);
    expect(find.text(searchMatchCountText(l10n, 1)), findsOneWidget);
    expect(find.byKey(const ValueKey('reader-search-prev')), findsOneWidget);
    expect(find.byKey(const ValueKey('reader-search-next')), findsOneWidget);
    expect(find.byKey(const ValueKey('reader-search-clear')), findsOneWidget);
    expect(repo.setSettingCalls, 0);
    expect(repo.saveCalls, 0);

    await tester.tap(find.byKey(const ValueKey('reader-search-next')));
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 0);
    expect(find.text(l10n.searchMatchPosition(1, 1)), findsOneWidget);
    expect(state.zoom, closeTo(kPagedSearchRevealMinZoom, 0.001));
    expect(
      (state.worldToScreen(point) - canvasCenter).distance,
      lessThan(1.0),
    );
    expect(state.staticPictureRecordCount, initialRecords);
    expect(repo.setSettingCalls, 0);
    expect(repo.saveCalls, 0);
    expect(controller.hasUnsavedChanges, isFalse);

    final zoomAfterReveal = state.zoom;
    final rectAfterReveal = state.pagePixelRect!;
    await tester.tap(find.byKey(const ValueKey('reader-search-clear')));
    await tester.pumpAndSettle();
    expect(controller.bookSearchStatus, BookSearchStatus.idle);
    expect(controller.bookSearchQuery, isEmpty);
    expect(find.byKey(const ValueKey('reader-search-bar')), findsNothing);
    expect(state.zoom, closeTo(zoomAfterReveal, 0.001));
    expect(state.pagePixelRect, rectAfterReveal);
    expect(repo.setSettingCalls, 0);
    expect(repo.saveCalls, 0);
  });

  testWidgets('bookmarks copy markdown writes clipboard and updates button state', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _SearchTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: writeTestPdf,
    );
    final l10n = l10nOf(tester);
    expect(controller.toggleBookmark(controller.pages[0].id), isNull);
    expect(controller.setBookmarkLabel(controller.pages[0].id, 'Intro'), isNull);
    expect(controller.toggleBookmark(controller.pages[1].id), isNull);
    await tester.pumpAndSettle();
    final expected = _bookmarksMarkdownFor(controller, l10n);
    expect(expected, contains('# '));
    expect(expected, contains(' — ${l10n.readerBookmarks}\n\n'));
    expect(expected, contains(' — Intro'));
    expect(expected, contains('· ${l10n.sourcePageLabel}'));

    await _openReaderBookmarks(tester);
    expect(_bookmarksPanelFinder(), findsOneWidget);
    final copyButton = find.byKey(const ValueKey('bookmarks-copy-markdown'));
    expect(copyButton, findsOneWidget);
    expect(
      find.descendant(
        of: copyButton,
        matching: find.text(l10n.copyBookmarksMarkdown),
      ),
      findsOneWidget,
    );
    final clipboard = _mockClipboard(tester);
    final beforeFiles = harness.dir
        .listSync(recursive: true)
        .whereType<File>()
        .map((file) => file.path)
        .toSet();
    final bookmarksBefore = List<BookmarkEntry>.of(controller.bookmarks);
    repo.saveCalls = 0;
    repo.setSettingCalls = 0;
    await tester.tap(copyButton);
    await tester.pumpAndSettle();
    expect(clipboard.last, expected);
    expect(
      find.descendant(of: copyButton, matching: find.text(l10n.copied)),
      findsOneWidget,
    );
    expect(find.text(l10n.copied), findsWidgets);
    expect(
      find.byKey(const ValueKey('bookmarks-copy-error')),
      findsNothing,
    );
    expect(controller.bookmarks, bookmarksBefore);
    expect(repo.saveCalls, 0);
    expect(repo.setSettingCalls, 0);
    final afterFiles = harness.dir
        .listSync(recursive: true)
        .whereType<File>()
        .map((file) => file.path)
        .toSet();
    expect(afterFiles, beforeFiles);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('bookmarks copy failure shows inline error and empty list hides action', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness);
    final l10n = l10nOf(tester);
    _mockClipboard(tester, fail: true);
    final pageId = controller.pages[0].id;
    expect(controller.toggleBookmark(pageId), isNull);
    await tester.pumpAndSettle();
    await _openReaderBookmarks(tester);
    final copyButton = find.byKey(const ValueKey('bookmarks-copy-markdown'));
    expect(copyButton, findsOneWidget);
    await tester.tap(copyButton);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('bookmarks-copy-error')),
      findsOneWidget,
    );
    expect(find.text(l10n.copyFailed), findsOneWidget);
    expect(
      find.descendant(
        of: copyButton,
        matching: find.text(l10n.copyBookmarksMarkdown),
      ),
      findsOneWidget,
    );
    expect(find.text(l10n.copied), findsNothing);

    await tester.tap(find.byKey(ValueKey('bookmark-remove-$pageId')));
    await tester.pumpAndSettle();
    expect(controller.bookmarks, isEmpty);
    expect(find.byKey(const ValueKey('bookmarks-copy-markdown')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('read-only bookmarks copy markdown succeeds with zero writes', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness);
    final l10n = l10nOf(tester);
    final docId = controller.documentId;
    final pageId = controller.pages[0].id;
    expect(controller.toggleBookmark(pageId), isNull);
    expect(controller.setBookmarkLabel(pageId, 'Intro'), isNull);
    final second = await _openReadOnlySearchBook(tester, harness, docId);
    addTearDown(() async {
      second.workspace.dispose();
      second.core.close();
    });
    await tester.pumpWidget(MeowoApp(workspace: second.workspace));
    await tester.pumpAndSettle();
    final roController = second.controller;
    final repo = second.repository;
    expect(roController.readOnly, isTrue);
    expect(roController.bookmarks, isNotEmpty);
    final expected = _bookmarksMarkdownFor(roController, l10n);
    final clipboard = _mockClipboard(tester);
    await _openReaderBookmarks(tester);
    final copyButton = find.byKey(const ValueKey('bookmarks-copy-markdown'));
    expect(copyButton, findsOneWidget);
    final bookmarksBefore = List<BookmarkEntry>.of(roController.bookmarks);
    repo.setSettingCalls = 0;
    repo.saveCalls = 0;
    await tester.tap(copyButton);
    await tester.pumpAndSettle();
    expect(clipboard.last, expected);
    expect(
      find.descendant(of: copyButton, matching: find.text(l10n.copied)),
      findsOneWidget,
    );
    expect(roController.bookmarks, bookmarksBefore);
    expect(repo.setSettingCalls, 0);
    expect(repo.saveCalls, 0);
    expect(roController.hasUnsavedChanges, isFalse);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('bookmarks sheet hides copy action when there are no bookmarks', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness);
    final l10n = l10nOf(tester);
    expect(controller.bookmarks, isEmpty);
    await _openReaderBookmarks(tester);
    expect(_bookmarksPanelFinder(), findsOneWidget);
    expect(find.text(l10n.bookmarksEmpty), findsOneWidget);
    expect(
      find.byKey(const ValueKey('bookmarks-copy-markdown')),
      findsNothing,
    );
  });

  testWidgets('stored-text search snackbars clear persistent search bar at typical and 200%', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _SearchTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: writeTestPdf,
    );
    repo.searchResult = BookSearchResult(
      query: 'stored',
      mode: BookSearchMode.storedText,
      matches: [
        for (var i = 0; i < 3; i++)
          BookSearchMatch(pageIndex: 0, snippet: 'stored $i'),
      ],
    );
    await tester.runAsync(() => controller.searchInBook('stored'));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    final bar = find.byKey(const ValueKey('reader-search-bar'));

    void expectSnackClearsBar() {
      final snack = find.ancestor(
        of: find.text(l10n.searchTextOnlyNotice),
        matching: find.byType(SnackBar),
      );
      expect(snack, findsOneWidget);
      final snackSurface = find
          .descendant(of: snack, matching: find.byType(Material))
          .first;
      final snackRect = tester.getRect(snackSurface);
      final barRect = tester.getRect(bar);
      expect(snackRect.bottom, lessThanOrEqualTo(barRect.top + 0.5));
      expect(snackRect.intersect(barRect).isEmpty, isTrue);
    }

    await tester.tap(find.byKey(const ValueKey('reader-search-next')));
    await tester.pumpAndSettle();
    expectSnackClearsBar();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('reader-search')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('search-match-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('book-search-sheet')), findsNothing);
    expect(bar, findsOneWidget);
    expectSnackClearsBar();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    _setSurface(tester, const Size(360, 800), textScale: 2.0);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reader-search-next')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expectSnackClearsBar();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('reader-search')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('search-match-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('book-search-sheet')), findsNothing);
    expect(bar, findsOneWidget);
    expect(tester.takeException(), isNull);
    expectSnackClearsBar();
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('paged search reveal crosses intervening note pages and ignores note current page', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _SearchTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeManyPagePdf(file, 4),
    );
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));
    final canvasCenter = tester
        .getSize(find.byKey(const ValueKey('meowo-canvas')))
        .center(Offset.zero);
    expect(controller.addPageAfterCurrent(), isTrue);
    await tester.pumpAndSettle();
    expect(controller.pages.length, 5);
    expect(controller.pages[1].isNotePage, isTrue);
    expect(controller.pages[2].isNotePage, isFalse);
    expect(controller.pages[2].sourceIndex, 1);
    expect(await controller.goToPage(0), isTrue);
    await tester.pumpAndSettle();

    final match0 = BookSearchMatch(
      pageIndex: 0,
      snippet: 'Alpha zero',
      quads: [_axisQuad(140, 190, 160, 210)],
    );
    final match1 = BookSearchMatch(
      pageIndex: 1,
      snippet: 'Alpha one',
      quads: [_axisQuad(100, 100, 140, 130)],
    );
    final point0 = const Offset(150, 200);
    final point1 = const Offset(120, 115);
    repo.searchResult = BookSearchResult(
      query: 'Alpha',
      matches: [match0, match1],
    );
    await tester.runAsync(() => controller.searchInBook('Alpha'));
    await tester.pumpAndSettle();
    expect(await controller.goToPage(1), isTrue);
    await tester.pumpAndSettle();
    expect(controller.page!.isNotePage, isTrue);

    expect(await controller.goToSearchMatch(1), isTrue);
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 2);
    expect(controller.page!.id, controller.pages[2].id);
    expect(controller.page!.isNotePage, isFalse);
    expect(state.zoom, closeTo(kPagedSearchRevealMinZoom, 0.001));
    expect(
      (state.worldToScreen(point1) - canvasCenter).distance,
      lessThan(1.0),
    );

    expect(await controller.goToSearchMatch(0), isTrue);
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 0);
    expect(controller.page!.isNotePage, isFalse);
    expect(state.zoom, closeTo(kPagedSearchRevealMinZoom, 0.001));
    expect(
      (state.worldToScreen(point0) - canvasCenter).distance,
      lessThan(1.0),
    );
  });

  testWidgets('scroll mode persistent search bar steps, clears and handles stored text', (tester) async {
    _setSurface(tester, const Size(800, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final repo = _SearchTestRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final controller = await _openBookWithRepository(
      tester,
      harness,
      repo,
      writer: (file) => _writeManyPagePdf(file, 3, width: 600, height: 300),
    );
    await _enableScrollLayout(tester);
    expect(find.byType(ReaderScrollView), findsOneWidget);
    final state = _scrollState(tester);
    final metrics = state.debugMetrics!;
    final l10n = l10nOf(tester);
    final bar = find.byKey(const ValueKey('reader-search-bar'));
    final match0 = BookSearchMatch(
      pageIndex: 0,
      snippet: 'Alpha',
      quads: [_axisQuad(40, 100, 100, 120)],
    );
    final match1 = BookSearchMatch(
      pageIndex: 1,
      snippet: 'Alpha',
      quads: [_axisQuad(100, 80, 160, 100)],
    );
    repo.searchResult = BookSearchResult(
      query: 'Alpha',
      matches: [match0, match1],
    );
    await tester.runAsync(() => controller.searchInBook('Alpha'));
    await tester.pumpAndSettle();
    expect(bar, findsOneWidget);
    expect(find.text(searchMatchCountText(l10n, 2)), findsOneWidget);
    expect(repo.saveCalls, 0);

    await tester.tap(find.byKey(const ValueKey('reader-search-next')));
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 0);
    expect(find.text(l10n.searchMatchPosition(1, 2)), findsOneWidget);
    expect(
      state.debugScrollOffset,
      closeTo(
        metrics.offsetForPagePointAtReadingLine(
          0,
          readerSearchMatchPagePoint(match0)!,
        ),
        0.5,
      ),
    );
    expect(repo.saveCalls, 0);

    await tester.tap(find.byKey(const ValueKey('reader-search-next')));
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 1);
    expect(find.text(l10n.searchMatchPosition(2, 2)), findsOneWidget);
    expect(
      state.debugScrollOffset,
      closeTo(
        metrics.offsetForPagePointAtReadingLine(
          1,
          readerSearchMatchPagePoint(match1)!,
        ),
        0.5,
      ),
    );
    expect(repo.saveCalls, 0);

    repo.searchResult = BookSearchResult(
      query: 'stored',
      mode: BookSearchMode.storedText,
      matches: [BookSearchMatch(pageIndex: 0, snippet: 'stored')],
    );
    await tester.runAsync(() => controller.searchInBook('stored'));
    await tester.pumpAndSettle();
    expect(find.text(searchMatchCountText(l10n, 1)), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('reader-search-next')));
    await tester.pumpAndSettle();
    expect(controller.activeSearchMatchIndex, 0);
    expect(find.text(l10n.searchTextOnlyNotice), findsOneWidget);
    expect(
      find.descendant(
        of: bar,
        matching: find.text(l10n.searchTextOnlyNotice),
      ),
      findsNothing,
    );
    expect(
      state.debugScrollOffset,
      closeTo(
        metrics
            .offsetForPage(0)
            .clamp(0.0, metrics.maxScrollExtent)
            .toDouble(),
        0.5,
      ),
    );
    expect(repo.saveCalls, 0);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    final offsetBeforeClear = state.debugScrollOffset;
    await tester.tap(find.byKey(const ValueKey('reader-search-clear')));
    await tester.pumpAndSettle();
    expect(controller.bookSearchStatus, BookSearchStatus.idle);
    expect(controller.bookSearchQuery, isEmpty);
    expect(bar, findsNothing);
    expect(state.debugScrollOffset, closeTo(offsetBeforeClear, 0.5));
    expect(repo.saveCalls, 0);
  });

  testWidgets('bookmarks copy state resets after label edit and remove mutations', (tester) async {
    _setSurface(tester, const Size(900, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness);
    final l10n = l10nOf(tester);
    final page0 = controller.pages[0].id;
    final page1 = controller.pages[1].id;
    expect(controller.toggleBookmark(page0), isNull);
    expect(controller.setBookmarkLabel(page0, 'Intro'), isNull);
    expect(controller.toggleBookmark(page1), isNull);
    await tester.pumpAndSettle();
    final clipboard = _mockClipboard(tester);
    await _openReaderBookmarks(tester);
    final copyButton = find.byKey(const ValueKey('bookmarks-copy-markdown'));
    expect(copyButton, findsOneWidget);

    await tester.tap(copyButton);
    await tester.pumpAndSettle();
    expect(clipboard.last, _bookmarksMarkdownFor(controller, l10n));
    expect(
      find.descendant(of: copyButton, matching: find.text(l10n.copied)),
      findsOneWidget,
    );

    await tester.tap(find.byKey(ValueKey('bookmark-edit-$page0')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('bookmark-label-field')),
      'Updated',
    );
    await tester.tap(find.byKey(const ValueKey('bookmark-label-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bookmarks-copy-error')), findsNothing);
    expect(
      find.descendant(
        of: copyButton,
        matching: find.text(l10n.copyBookmarksMarkdown),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: copyButton, matching: find.text(l10n.copied)),
      findsNothing,
    );
    final updatedExpected = _bookmarksMarkdownFor(controller, l10n);
    expect(updatedExpected, contains(' — Updated'));
    await tester.tap(copyButton);
    await tester.pumpAndSettle();
    expect(clipboard.last, updatedExpected);
    expect(
      find.descendant(of: copyButton, matching: find.text(l10n.copied)),
      findsOneWidget,
    );

    await tester.tap(find.byKey(ValueKey('bookmark-remove-$page1')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: copyButton,
        matching: find.text(l10n.copyBookmarksMarkdown),
      ),
      findsOneWidget,
    );
    final afterRemoveExpected = _bookmarksMarkdownFor(controller, l10n);
    expect(afterRemoveExpected, isNot(contains(l10n.readingProgressFormat('2', 2))));
    await tester.tap(copyButton);
    await tester.pumpAndSettle();
    expect(clipboard.last, afterRemoveExpected);
    expect(
      find.descendant(of: copyButton, matching: find.text(l10n.copied)),
      findsOneWidget,
    );

    _mockClipboard(tester, fail: true);
    await tester.tap(copyButton);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bookmarks-copy-error')), findsOneWidget);
    expect(
      find.descendant(
        of: copyButton,
        matching: find.text(l10n.copyBookmarksMarkdown),
      ),
      findsOneWidget,
    );
    await tester.tap(find.byKey(ValueKey('bookmark-edit-$page0')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('bookmark-label-field')),
      'Again',
    );
    await tester.tap(find.byKey(const ValueKey('bookmark-label-save')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bookmarks-copy-error')), findsNothing);
    final restoredClipboard = _mockClipboard(tester);
    await tester.tap(copyButton);
    await tester.pumpAndSettle();
    expect(restoredClipboard.last, _bookmarksMarkdownFor(controller, l10n));
    expect(restoredClipboard.last, contains(' — Again'));
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('bookmarks copy action fits 360@200% and landscape with inline error', (tester) async {
    _setSurface(tester, const Size(360, 800), textScale: 2.0);
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final controller = await _openTestBook(tester, harness);
    final pageId = controller.pages[0].id;
    expect(controller.toggleBookmark(pageId), isNull);
    await tester.pumpAndSettle();
    _mockClipboard(tester, fail: true);
    await _openReaderBookmarks(tester);
    final copyButton = find.byKey(const ValueKey('bookmarks-copy-markdown'));
    expect(copyButton, findsOneWidget);
    expect(tester.takeException(), isNull);
    var copyRect = tester.getRect(copyButton);
    expect(copyRect.left, greaterThanOrEqualTo(-0.5));
    expect(copyRect.right, lessThanOrEqualTo(360.5));
    await tester.tap(copyButton);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final error = find.byKey(const ValueKey('bookmarks-copy-error'));
    expect(error, findsOneWidget);
    final errorRect = tester.getRect(error);
    expect(errorRect.left, greaterThanOrEqualTo(-0.5));
    expect(errorRect.right, lessThanOrEqualTo(360.5));
    copyRect = tester.getRect(copyButton);
    expect(copyRect.left, greaterThanOrEqualTo(-0.5));
    expect(copyRect.right, lessThanOrEqualTo(360.5));

    _setSurface(tester, const Size(640, 360));
    await tester.pumpAndSettle();
    expect(_bookmarksPanelFinder(), findsOneWidget);
    expect(copyButton, findsOneWidget);
    expect(error, findsOneWidget);
    expect(tester.takeException(), isNull);
    copyRect = tester.getRect(copyButton);
    expect(copyRect.left, greaterThanOrEqualTo(-0.5));
    expect(copyRect.right, lessThanOrEqualTo(640.5));
    expect(copyRect.bottom, lessThanOrEqualTo(360.5));
    expect(tester.takeException(), isNull);
  });
}
