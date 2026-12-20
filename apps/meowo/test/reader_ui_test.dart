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
import 'package:meowo/features/editor/book_vector.dart';
import 'package:meowo/features/editor/canvas_view.dart';
import 'package:meowo/features/editor/editor_bars.dart';
import 'package:meowo/features/editor/editor_controller.dart';
import 'package:meowo/features/editor/page_render.dart';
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

class _ControlledVectorRepository extends MeowoRepository {
  _ControlledVectorRepository({required super.core, required super.libraryRoot});

  Completer<Map<int, String>>? vectorCompleter;

  @override
  Future<Map<int, String>> renderBookPagesSvg(
    String documentId,
    List<int> pageIndexes,
  ) {
    final completer = vectorCompleter;
    if (completer != null) return completer.future;
    return Future.value({
      for (final index in pageIndexes)
        index: '<svg xmlns="http://www.w3.org/2000/svg" width="300" height="400">'
            '<rect width="300" height="400" fill="#e5e5e5"/></svg>',
    });
  }
}

class _UnavailableSearchRepository extends MeowoRepository {
  _UnavailableSearchRepository({required super.core, required super.libraryRoot});

  @override
  Future<BookSearchResult> searchBookText(String documentId, String query) async {
    throw MeowoException('vector_unavailable', 'Book has no stored searchable text');
  }
}

Future<EditorController> _openTestBook(
  WidgetTester tester,
  TestHarness harness, {
  bool outline = false,
  bool encryptedFixture = false,
  void Function(File file)? writer,
}) async {
  final controller = (await tester.runAsync(() async {
    final imported = encryptedFixture
        ? await harness.repository.importBook(
            'test/fixtures/encrypted.pdf',
            password: 'secret',
          )
        : await harness.repository.importBook(
            () {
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
              return file.path;
            }(),
          );
    await harness.workspace.refresh();
    await harness.workspace.openDocument(imported.id);
    final active = harness.workspace.activeTab!;
    await active.loadReaderInfo();
    await active.loadCurrentPageReaderData();
    return active;
  }))!;
  await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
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
    expect(find.byKey(const ValueKey('meowo-tabs-bar')), findsNothing);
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
    expect(find.byKey(const ValueKey('meowo-tabs-bar')), findsNothing);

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
    expect(find.byKey(const ValueKey('outline-sheet')), findsOneWidget);
    expect(find.text('Chapter 1'), findsOneWidget);
    expect(find.text('Section 1.1'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('outline-toggle-0')));
    await tester.pumpAndSettle();
    expect(find.text('Section 1.1'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('outline-node-0/0')));
    await tester.pumpAndSettle();
    await _pumpUntil(tester, () => controller.pageIndex == 1);
    expect(find.byKey(const ValueKey('outline-sheet')), findsNothing);

    await tester.tap(find.byKey(const ValueKey('reader-outline')));
    await tester.pumpAndSettle();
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
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('outline-sheet')),
        matching: find.byTooltip(l10n.close),
      ),
    );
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

    await tester.tap(find.byKey(const ValueKey('reader-more')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.readerBookmarks));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('bookmarks-sheet')), findsOneWidget);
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
    expect(find.byKey(const ValueKey('page-picker-sheet')), findsNothing);

    // Invalid jump validation.
    await tester.tap(find.byKey(const ValueKey('reader-page-button')));
    await tester.pumpAndSettle();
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
    expect(find.byKey(const ValueKey('page-picker-sheet')), findsNothing);
    expect(controller.pageIndex, 2);
    expect(controller.currentSummary.isNotePage, isTrue);
    final noteId = controller.pages[2].id;

    await tester.tap(find.byKey(const ValueKey('reader-page-button')));
    await tester.pumpAndSettle();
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
    expect(find.text(l10n.readerOutline), findsOneWidget);
    expect(find.text(l10n.readerPageText), findsOneWidget);
    expect(find.text(l10n.readerBookmarks), findsOneWidget);
    expect(find.text(l10n.readingMode), findsOneWidget);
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
      final imported = await repo.importBook(file.path);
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
    final vectorCompleter = Completer<Map<int, String>>();
    repo.vectorCompleter = vectorCompleter;
    await tester.runAsync(() async {
      await workspace.initialize();
      final file = File('${harness.dir.path}/static-book.pdf');
      _writeOutlinePdf(file);
      final imported = await repo.importBook(file.path);
      await workspace.openDocument(imported.id);
      final active = workspace.activeTab!;
      await active.loadReaderInfo();
      await active.loadCurrentPageReaderData();
    });
    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();
    final controller = workspace.activeTab!;
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));
    expect(controller.currentVector, isNull);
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
    expect(state.debugStaticSceneKeyWouldMatch(vector: null), isTrue);
    expect(state.debugStaticSceneKeyWouldMatch(imageTokens: const ['asset:1']), isFalse);

    vectorCompleter.complete({
      0: '<svg xmlns="http://www.w3.org/2000/svg" width="300" height="400">'
          '<rect width="300" height="400" fill="#dddddd"/></svg>',
    });
    repo.vectorCompleter = null;
    await _pumpUntil(tester, () => controller.currentVector != null);
    await tester.pumpAndSettle();
    expect(state.staticPictureRecordCount, greaterThan(initialRecords));
    expect(state.debugStaticSceneKeyWouldMatch(vector: null), isFalse);
    expect(state.debugStaticSceneKeyWouldMatch(vector: controller.currentVector), isTrue);
    final otherVector = await tester.runAsync(
      () => loadBookVectorPage(
        '<svg xmlns="http://www.w3.org/2000/svg" width="50" height="50">'
        '<circle cx="25" cy="25" r="20" fill="#ff0000"/></svg>',
      ),
    );
    expect(otherVector, isNotNull);
    expect(state.debugStaticSceneKeyWouldMatch(vector: otherVector), isFalse);
    otherVector!.dispose();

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
            vector: controller.currentVector,
            pixelRatio: 1,
          );
        } finally {
          lease.release();
        }
      }))!;
    }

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
    final beforeSwipePainter = _canvasPainter(tester);
    final swipeGesture = await tester.startGesture(tester.getCenter(canvas));
    await swipeGesture.moveBy(const Offset(-40, 0));
    await tester.pump();
    final swipePainter = _canvasPainter(tester);
    expect(swipePainter.shouldRepaint(beforeSwipePainter), isTrue);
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
}
