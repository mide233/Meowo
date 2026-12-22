import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/errors.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/data/save_batch.dart';
import 'package:meowo/features/editor/canvas_view.dart';
import 'package:meowo/features/editor/editor_bars.dart';
import 'package:meowo/features/editor/editor_controller.dart';
import 'package:meowo/features/editor/editor_panels.dart';
import 'package:meowo/features/editor/ink_geometry.dart';
import 'package:meowo/features/editor/markdown_text.dart';
import 'package:meowo/features/editor/text_style_dialog.dart';
import 'package:meowo/l10n/l10n.dart';
import 'package:meowo/ui/controls.dart';
import 'package:meowo/ui/theme.dart';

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

Widget _localizedApp(Widget home, {Locale locale = const Locale('en')}) {
  return MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    theme: MeowoTheme.light(),
    home: home,
  );
}

Future<TestHarness> _newHarness(WidgetTester tester) async {
  final harness = (await tester.runAsync(createHarness))!;
  addTearDown(() async {
    await harness.dispose();
  });
  return harness;
}

Future<EditorController> _pumpDocument(
  WidgetTester tester,
  TestHarness harness, {
  Size size = const Size(1000, 800),
  double textScale = 1.0,
  DocumentKind kind = DocumentKind.paged,
  String title = 'Study',
  PageBackground background = PageBackground.blank,
}) async {
  _setSurface(tester, size, textScale: textScale);
  await tester.runAsync(() async {
    await harness.workspace.createDocument(
      title: title,
      kind: kind,
      background: background,
    );
  });
  await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
  await tester.pumpAndSettle();
  return harness.workspace.activeTab!;
}

Future<EditorController> _openBook(
  WidgetTester tester,
  TestHarness harness, {
  Size size = const Size(1000, 800),
}) async {
  _setSurface(tester, size);
  final controller = (await tester.runAsync(() async {
    final file = File(
      '${harness.dir.path}/book-${DateTime.now().microsecondsSinceEpoch}.pdf',
    );
    writeTestPdf(file);
    final imported = await harness.repository.importBook(file.path);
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

Future<
  ({
    MeowoCore core,
    WorkspaceController workspace,
    EditorController controller,
  })
>
_openReadOnly(
  WidgetTester tester,
  TestHarness harness,
  String documentId,
) async {
  final result = (await tester.runAsync(() async {
    final core = await MeowoCore.open(harness.dir.path);
    final repository = MeowoRepository(core: core, libraryRoot: harness.dir.path);
    final workspace = WorkspaceController(repository: repository);
    await workspace.initialize();
    await workspace.openDocument(documentId);
    final controller = workspace.activeTab!;
    if (controller.meta.isBook) {
      await controller.loadReaderInfo();
      await controller.loadCurrentPageReaderData();
    }
    return (core: core, workspace: workspace, controller: controller);
  }))!;
  addTearDown(() async {
    result.workspace.dispose();
    result.core.close();
  });
  await tester.pumpWidget(MeowoApp(workspace: result.workspace));
  await tester.pumpAndSettle();
  return result;
}

Offset _pageToGlobal(
  WidgetTester tester,
  CanvasViewState state,
  Offset pagePoint,
) {
  final origin = tester.getTopLeft(find.byType(CanvasView));
  return origin + state.worldToScreen(pagePoint);
}

TextElement _addPagedText(
  EditorController controller,
  String markdown,
  Offset topLeft,
) {
  controller.addTextBox(markdown, center: Offset.zero, infinite: false);
  final added =
      controller.page!.layers.first.elements.last as TextElement;
  controller.selectAt(added.bounds.center);
  controller.nudgeSelection(topLeft - added.position);
  controller.clearSelection();
  return controller.page!.elementById(added.id)! as TextElement;
}

bool _hasSemantics(
  WidgetTester tester,
  Finder finder,
  bool Function(SemanticsProperties properties) test,
) {
  final ancestors = find.ancestor(of: finder, matching: find.byType(Semantics));
  for (final element in ancestors.evaluate()) {
    final widget = element.widget as Semantics;
    if (test(widget.properties)) return true;
  }
  return false;
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 8),
}) async {
  final watch = Stopwatch()..start();
  while (!condition() && watch.elapsed < timeout) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump(const Duration(milliseconds: 20));
  }
  expect(condition(), isTrue, reason: 'condition not reached before timeout');
  await tester.pump();
}

Uint8List? _tileThumbnailBytes(WidgetTester tester, String pageId) {
  final images = find.descendant(
    of: find.byKey(ValueKey(pageId)),
    matching: find.byType(Image),
  );
  if (images.evaluate().isEmpty) return null;
  final provider = tester.widget<Image>(images.first).image;
  return provider is MemoryImage ? provider.bytes : null;
}

AssetInfo _testAsset(
  String id, {
  String? name,
  String mime = 'application/pdf',
  int size = 1024,
  bool referenced = false,
  List<AssetReference> references = const [],
}) {
  return AssetInfo(
    id: id,
    name: name ?? '$id.pdf',
    mime: mime,
    kind: 'attachment',
    size: size,
    referenced: referenced,
    referenceCount: references.length,
    references: references,
  );
}

class _AttachmentsTestRepository extends SyncCatalogRepository {
  _AttachmentsTestRepository({required super.core, required super.libraryRoot});

  Future<List<AssetInfo>> Function(String documentId)? listAssetsHandler;
  Future<void> Function(String documentId, String assetId)? deleteAssetHandler;
  Future<({String path, int size, String mime})> Function(
    String documentId,
    String assetId,
    String targetPath,
  )?
  extractAssetHandler;
  bool failSave = false;
  int listCalls = 0;
  int deleteCalls = 0;
  int extractCalls = 0;
  final List<({String documentId, String assetId})> deletions = [];

  @override
  Future<List<AssetInfo>> listAssetsAsync(String documentId) {
    listCalls++;
    final handler = listAssetsHandler;
    if (handler != null) return handler(documentId);
    return Future.value(const <AssetInfo>[]);
  }

  @override
  Future<void> deleteAssetAsync(String documentId, String assetId) {
    deleteCalls++;
    deletions.add((documentId: documentId, assetId: assetId));
    final handler = deleteAssetHandler;
    if (handler != null) return handler(documentId, assetId);
    return Future.value();
  }

  @override
  Future<({String path, int size, String mime})> extractAssetAsync(
    String documentId,
    String assetId,
    String targetPath,
  ) {
    extractCalls++;
    final handler = extractAssetHandler;
    if (handler != null) return handler(documentId, assetId, targetPath);
    return Future.value((
      path: targetPath,
      size: 0,
      mime: 'application/octet-stream',
    ));
  }

  @override
  int saveDocument(String documentId, SaveBatch batch) {
    if (failSave) {
      throw MeowoException('storage_failed', 'disk full');
    }
    return super.saveDocument(documentId, batch);
  }
}

Future<
  ({
    TestHarness harness,
    _AttachmentsTestRepository repository,
    WorkspaceController workspace,
    EditorController controller,
  })
>
_createAttachmentsSetup(WidgetTester tester) async {
  final harness = await _newHarness(tester);
  final repository = _AttachmentsTestRepository(
    core: harness.core,
    libraryRoot: harness.dir.path,
  );
  final workspace = WorkspaceController(repository: repository);
  addTearDown(workspace.dispose);
  await tester.runAsync(() async {
    await workspace.initialize();
    await workspace.createDocument(title: 'Attachments', kind: DocumentKind.paged);
  });
  final controller = workspace.activeTab!;
  return (
    harness: harness,
    repository: repository,
    workspace: workspace,
    controller: controller,
  );
}

Future<void> _pumpAttachmentsSheet(
  WidgetTester tester, {
  required EditorController controller,
  Future<void> Function()? onAdd,
}) async {
  _setSurface(tester, const Size(800, 900));
  await tester.pumpWidget(
    _localizedApp(
      Scaffold(
        body: AttachmentsSheet(
          controller: controller,
          onAdd: onAdd ?? () async {},
        ),
      ),
    ),
  );
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets('shape toolbar exposes kind, color and width controls with unique text', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(tester, harness);
    final l10n = l10nOf(tester);

    expect(find.byTooltip(l10n.toolShape), findsOneWidget);
    expect(find.text('100%'), findsOneWidget);
    expect(find.textContaining(' pt'), findsOneWidget);

    await tester.tap(find.byTooltip(l10n.toolShape));
    await tester.pumpAndSettle();
    expect(controller.tool, EditorTool.shape);
    expect(find.byKey(const ValueKey('shape-kind-menu')), findsOneWidget);
    expect(find.byTooltip(l10n.shapeKind), findsOneWidget);
    expect(find.byTooltip(l10n.penColor), findsOneWidget);
    expect(find.byTooltip(l10n.strokeWidth), findsOneWidget);
    expect(find.byTooltip(l10n.pressureCurve), findsNothing);
    expect(find.textContaining(' pt'), findsOneWidget);
    expect(find.bySemanticsLabel(l10n.penColor), findsWidgets);

    for (final entry in [
      (ShapeKind.arrow, l10n.shapeArrow),
      (ShapeKind.rectangle, l10n.shapeRectangle),
      (ShapeKind.ellipse, l10n.shapeEllipse),
      (ShapeKind.line, l10n.shapeLine),
    ]) {
      await tester.tap(find.byKey(const ValueKey('shape-kind-menu')));
      await tester.pumpAndSettle();
      expect(find.text(l10n.shapeLine), findsOneWidget);
      expect(find.text(l10n.shapeArrow), findsOneWidget);
      expect(find.text(l10n.shapeRectangle), findsOneWidget);
      expect(find.text(l10n.shapeEllipse), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('shape-kind-${entry.$1.name}')));
      await tester.pumpAndSettle();
      expect(controller.shapeKind, entry.$1);
      await tester.tap(find.byKey(const ValueKey('shape-kind-menu')));
      await tester.pumpAndSettle();
      final checked = tester.widget<CheckedPopupMenuItem<String>>(
        find.byKey(ValueKey('shape-kind-${entry.$1.name}')),
      );
      expect(checked.checked, isTrue);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
    }

    // Shape color opens the pen palette and width opens the shared dialog.
    await tester.tap(find.byTooltip(l10n.penColor));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(l10n.penColor),
      ),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(TextButton, l10n.cancel));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip(l10n.strokeWidth));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(l10n.strokeWidth),
      ),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(TextButton, l10n.cancel));
    await tester.pumpAndSettle();
  });

  testWidgets('shape toolbar fits 360 width at 200% and read-only disables it', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(
      tester,
      harness,
      size: const Size(360, 800),
      textScale: 2.0,
    );
    final l10n = l10nOf(tester);
    await tester.ensureVisible(find.byTooltip(l10n.toolShape));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.toolShape));
    await tester.pumpAndSettle();
    expect(controller.tool, EditorTool.shape);
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('shape-kind-menu')), findsOneWidget);
    expect(find.textContaining(' pt'), findsOneWidget);

    // Open the kind menu at 200% and make sure it renders without overflow.
    await tester.ensureVisible(find.byKey(const ValueKey('shape-kind-menu')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shape-kind-menu')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('shape-kind-ellipse')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(controller.shapeKind, ShapeKind.ellipse);

    await tester.runAsync(() => controller.flush());
    final docId = controller.documentId;
    await tester.runAsync(() => harness.workspace.showLibrary());
    await tester.pumpAndSettle();
    final readOnly = await _openReadOnly(tester, harness, docId);
    expect(readOnly.controller.readOnly, isTrue);
    expect(find.byTooltip(l10n.toolShape), findsOneWidget);
    await tester.tap(find.byTooltip(l10n.toolShape), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(readOnly.controller.tool, isNot(EditorTool.shape));
    readOnly.controller.setTool(EditorTool.shape);
    await tester.pumpAndSettle();
    expect(readOnly.controller.tool, isNot(EditorTool.shape));
    expect(find.byKey(const ValueKey('shape-kind-menu')), findsNothing);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('shape canvas previews live, commits all kinds, and cancels safely', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(tester, harness);
    final l10n = l10nOf(tester);
    await tester.tap(find.byTooltip(l10n.toolShape));
    await tester.pumpAndSettle();
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));

    Future<StrokeElement> dragShape(
      ShapeKind kind,
      Offset startPage,
      Offset endPage,
    ) async {
      controller.setShapeKind(kind);
      await tester.pump();
      final start = _pageToGlobal(tester, state, startPage);
      final end = _pageToGlobal(tester, state, endPage);
      final beforeCount = controller.page!.layers.first.elements.length;
      final beforeRecords = state.staticPictureRecordCount;
      final gesture = await tester.startGesture(
        start,
        kind: PointerDeviceKind.mouse,
      );
      await tester.pump();
      expect(state.debugShaping, isTrue);
      await gesture.moveTo(end);
      await tester.pump();
      final expected = shapePolyline(kind, startPage, endPage)!;
      expect(state.debugShapePreview, hasLength(expected.length));
      for (var i = 0; i < expected.length; i++) {
        expect((state.debugShapePreview[i] - expected[i]).distance, lessThan(0.05));
      }
      expect(controller.page!.layers.first.elements, hasLength(beforeCount));
      expect(state.staticPictureRecordCount, beforeRecords);
      await gesture.up();
      await tester.pumpAndSettle();
      expect(controller.page!.layers.first.elements, hasLength(beforeCount + 1));
      final element =
          controller.page!.layers.first.elements.last as StrokeElement;
      expect(element.highlighter, isFalse);
      expect(element.opacity, 1);
      expect(element.color.toARGB32(), controller.penColor.toARGB32());
      expect(element.width, controller.penWidth);
      expect(element.points, hasLength(expected.length));
      for (var i = 0; i < expected.length; i++) {
        expect((element.points[i].offset - expected[i]).distance, lessThan(0.05));
        expect(element.points[i].pressure, 1.0);
      }
      expect(state.staticPictureRecordCount, greaterThan(beforeRecords));
      return element;
    }

    await dragShape(
      ShapeKind.line,
      const Offset(120, 160),
      const Offset(300, 220),
    );
    await dragShape(
      ShapeKind.arrow,
      const Offset(120, 260),
      const Offset(300, 320),
    );
    await dragShape(
      ShapeKind.rectangle,
      const Offset(120, 360),
      const Offset(300, 440),
    );
    await dragShape(
      ShapeKind.ellipse,
      const Offset(120, 500),
      const Offset(300, 590),
    );
    expect(controller.page!.layers.first.elements, hasLength(4));
    controller.undo();
    await tester.pumpAndSettle();
    expect(controller.page!.layers.first.elements, hasLength(3));
    controller.redo();
    await tester.pumpAndSettle();
    expect(controller.page!.layers.first.elements, hasLength(4));

    // Degenerate drags do not commit.
    final beforeDegenerate = controller.page!.layers.first.elements.length;
    final same = _pageToGlobal(tester, state, const Offset(350, 300));
    final tiny = await tester.startGesture(same, kind: PointerDeviceKind.mouse);
    await tiny.moveTo(same + const Offset(1, 1));
    await tester.pump();
    expect(state.debugShapePreview, isEmpty);
    await tiny.up();
    await tester.pumpAndSettle();
    expect(controller.page!.layers.first.elements, hasLength(beforeDegenerate));

    // Pointer cancel drops the preview.
    final cancelStart = _pageToGlobal(tester, state, const Offset(350, 400));
    final cancelGesture = await tester.startGesture(
      cancelStart,
      kind: PointerDeviceKind.mouse,
    );
    await cancelGesture.moveTo(cancelStart + const Offset(60, 40));
    await tester.pump();
    expect(state.debugShaping, isTrue);
    await cancelGesture.cancel();
    await tester.pumpAndSettle();
    expect(state.debugShaping, isFalse);
    expect(controller.page!.layers.first.elements, hasLength(beforeDegenerate));

    // Right click cancels an in-progress shape.
    final rightStart = _pageToGlobal(tester, state, const Offset(350, 500));
    final left = await tester.startGesture(
      rightStart,
      kind: PointerDeviceKind.mouse,
    );
    await left.moveTo(rightStart + const Offset(60, 40));
    await tester.pump();
    final right = await tester.startGesture(
      rightStart + const Offset(10, 10),
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await tester.pump();
    expect(state.debugShaping, isFalse);
    await right.up();
    await left.up();
    await tester.pumpAndSettle();
    expect(controller.page!.layers.first.elements, hasLength(beforeDegenerate));

    // Tool change cancels the preview.
    final toolStart = _pageToGlobal(tester, state, const Offset(350, 350));
    final toolGesture = await tester.startGesture(
      toolStart,
      kind: PointerDeviceKind.mouse,
    );
    await toolGesture.moveTo(toolStart + const Offset(60, 40));
    await tester.pump();
    expect(state.debugShaping, isTrue);
    controller.setTool(EditorTool.pen);
    await tester.pump();
    expect(state.debugShaping, isFalse);
    await toolGesture.up();
    await tester.pumpAndSettle();
    expect(controller.page!.layers.first.elements, hasLength(beforeDegenerate));

    // Second touch starts a pinch and cancels the shape gesture.
    controller.setTool(EditorTool.shape);
    await tester.pump();
    final pinchCenter = _pageToGlobal(tester, state, const Offset(250, 300));
    final first = await tester.startGesture(pinchCenter, pointer: 41);
    await first.moveBy(const Offset(30, 0));
    await tester.pump();
    expect(state.debugShaping, isTrue);
    final second = await tester.startGesture(
      pinchCenter + const Offset(80, 0),
      pointer: 42,
    );
    await tester.pump();
    expect(state.debugShaping, isFalse);
    await second.up();
    await first.up();
    await tester.pumpAndSettle();
    expect(controller.page!.layers.first.elements, hasLength(beforeDegenerate));

    // A palm/touch during an active stylus shape is ignored.
    controller.setTool(EditorTool.shape);
    await tester.pump();
    final stylusStart = _pageToGlobal(tester, state, const Offset(150, 650));
    final stylus = await tester.startGesture(
      stylusStart,
      kind: PointerDeviceKind.stylus,
    );
    await stylus.moveTo(stylusStart + const Offset(80, 40));
    await tester.pump();
    expect(state.debugShaping, isTrue);
    final palm = await tester.startGesture(
      stylusStart + const Offset(-40, 20),
      pointer: 51,
    );
    await tester.pump();
    expect(state.debugShaping, isTrue);
    await palm.up();
    await tester.pump();
    expect(state.debugShaping, isTrue);
    await stylus.up();
    controller.flush();
    await tester.pumpAndSettle();
    expect(controller.page!.layers.first.elements, hasLength(beforeDegenerate + 1));
  });

  testWidgets('shape preview clears when the originating page changes mid-gesture', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(tester, harness);
    final l10n = l10nOf(tester);
    await tester.tap(find.byTooltip(l10n.toolShape));
    await tester.pumpAndSettle();
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));

    // Undo replaces the page model while a shape drag is in flight.
    controller.addStroke(
      const [Offset(80, 80), Offset(200, 90)],
      const [1, 1],
      false,
    );
    await tester.pumpAndSettle();
    final start = _pageToGlobal(tester, state, const Offset(150, 200));
    final gesture = await tester.startGesture(start, kind: PointerDeviceKind.mouse);
    await gesture.moveTo(_pageToGlobal(tester, state, const Offset(280, 260)));
    await tester.pump();
    expect(state.debugShaping, isTrue);
    expect(state.debugShapePreview, isNotEmpty);
    controller.undo(); // no pump before pointer events
    await gesture.moveTo(_pageToGlobal(tester, state, const Offset(320, 300)));
    await tester.pump();
    expect(state.debugShaping, isFalse);
    expect(state.debugShapePreview, isEmpty);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(controller.page!.layers.first.elements, isEmpty);

    // Page switch without a pump aborts the drag on the next pointer event and up.
    await tester.runAsync(() async {
      expect(controller.addPageAfterCurrent(), isTrue);
      expect(await controller.goToPage(0), isTrue);
    });
    controller.setTool(EditorTool.shape);
    await tester.pumpAndSettle();
    final pageZeroId = controller.page!.id;
    final pageGesture = await tester.startGesture(
      _pageToGlobal(tester, state, const Offset(150, 320)),
      kind: PointerDeviceKind.mouse,
    );
    await pageGesture.moveTo(_pageToGlobal(tester, state, const Offset(280, 380)));
    await tester.pump();
    expect(state.debugShaping, isTrue);
    await tester.runAsync(() => controller.goToPage(1));
    expect(controller.page!.id, isNot(pageZeroId));
    await pageGesture.moveTo(_pageToGlobal(tester, state, const Offset(300, 400)));
    await tester.pump();
    expect(state.debugShaping, isFalse);
    expect(state.debugShapePreview, isEmpty);
    await pageGesture.up();
    await tester.pumpAndSettle();
    expect(controller.page!.layers.first.elements, isEmpty);
    await tester.runAsync(() => controller.goToPage(0));
    await tester.pumpAndSettle();
    expect(controller.page!.layers.first.elements, isEmpty);
  });

  testWidgets('shape minimum extent follows zoom-aware pointer slop', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(tester, harness);
    final l10n = l10nOf(tester);
    await tester.tap(find.byTooltip(l10n.toolShape));
    await tester.pumpAndSettle();
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));

    Future<void> attempt(
      Offset startPage,
      Offset endPage, {
      required bool commits,
    }) async {
      final before = controller.page!.layers.first.elements.length;
      final gesture = await tester.startGesture(
        _pageToGlobal(tester, state, startPage),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveTo(_pageToGlobal(tester, state, endPage));
      await tester.pump();
      if (commits) {
        expect(state.debugShapePreview, isNotEmpty);
      } else {
        expect(state.debugShapePreview, isEmpty);
      }
      await gesture.up();
      await tester.pumpAndSettle();
      expect(
        controller.page!.layers.first.elements.length,
        before + (commits ? 1 : 0),
      );
    }

    final minZoom = state.currentScale;
    final minExtent = math.max(2.0, 4.0 / minZoom);
    expect(minExtent, greaterThan(2.0));
    const origin = Offset(200, 300);
    await attempt(origin, origin + Offset(minExtent * 0.6, 0), commits: false);
    await attempt(origin, origin + Offset(minExtent * 1.5, 0), commits: true);
    controller.undo();
    await tester.pumpAndSettle();

    state.zoomBy(8.0);
    await tester.pumpAndSettle();
    expect(state.currentScale, greaterThan(4.0));
    expect(math.max(2.0, 4.0 / state.currentScale), 2.0);
    final center = state.visibleWorldCenter;
    await attempt(center, center + const Offset(1.0, 0), commits: false);
    await attempt(center, center + const Offset(3.0, 0), commits: true);
    controller.undo();
    await tester.pumpAndSettle();
    expect(controller.page!.layers.first.elements, isEmpty);
  });

  testWidgets('shape respects locked and hidden layers and annotates book source pages', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(tester, harness);
    final l10n = l10nOf(tester);
    await tester.tap(find.byTooltip(l10n.toolShape));
    await tester.pumpAndSettle();
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));
    final layerId = controller.activeLayer!.id;

    controller.setLayerLocked(layerId, true);
    await tester.pumpAndSettle();
    final lockedGesture = await tester.startGesture(
      _pageToGlobal(tester, state, const Offset(150, 200)),
      kind: PointerDeviceKind.mouse,
    );
    await lockedGesture.moveTo(
      _pageToGlobal(tester, state, const Offset(260, 260)),
    );
    await lockedGesture.up();
    // Schedule a frame so the notice post-frame callback runs.
    controller.setShapeKind(controller.shapeKind);
    await tester.pumpAndSettle();
    expect(state.debugShaping, isFalse);
    expect(state.debugShapePreview, isEmpty);
    expect(controller.page!.layers.first.elements, isEmpty);
    expect(find.text(l10n.activeLayerLocked), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    controller.setLayerLocked(layerId, false);
    controller.setLayerVisibility(layerId, false);
    await tester.pumpAndSettle();
    final hiddenGesture = await tester.startGesture(
      _pageToGlobal(tester, state, const Offset(150, 200)),
      kind: PointerDeviceKind.mouse,
    );
    await hiddenGesture.moveTo(
      _pageToGlobal(tester, state, const Offset(260, 260)),
    );
    await hiddenGesture.up();
    controller.setShapeKind(controller.shapeKind);
    await tester.pumpAndSettle();
    expect(state.debugShaping, isFalse);
    expect(controller.page!.layers.first.elements, isEmpty);
    expect(find.text(l10n.activeLayerHidden), findsOneWidget);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('shape annotations commit on book source pages', (tester) async {
    final harness = await _newHarness(tester);
    final controller = await _openBook(tester, harness);
    controller.setReaderMode(false);
    controller.setTool(EditorTool.shape);
    await tester.pumpAndSettle();
    expect(controller.isBookSourcePage, isTrue);
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));
    final gesture = await tester.startGesture(
      _pageToGlobal(tester, state, const Offset(80, 160)),
      kind: PointerDeviceKind.mouse,
    );
    await gesture.moveTo(_pageToGlobal(tester, state, const Offset(180, 220)));
    await tester.pump();
    expect(state.debugShapePreview, isNotEmpty);
    await gesture.up();
    await tester.pumpAndSettle();
    final elements = controller.page!.layers.first.elements;
    expect(elements, hasLength(1));
    expect(elements.single, isA<StrokeElement>());
    controller.undo();
    await tester.pumpAndSettle();
    expect(controller.page!.layers.first.elements, isEmpty);
  });

  testWidgets('shape and selection controls expose accessible 44dp targets and clean width semantics', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(tester, harness);
    final l10n = l10nOf(tester);
    await tester.tap(find.byTooltip(l10n.toolShape));
    await tester.pumpAndSettle();
    final semantics = tester.ensureSemantics();

    final colorSize = tester.getSize(
      find.byKey(const ValueKey('shape-color-button')),
    );
    expect(colorSize.width, greaterThanOrEqualTo(44));
    expect(colorSize.height, greaterThanOrEqualTo(44));
    final colorNode = tester.getSemantics(
      find.bySemanticsLabel(l10n.penColor),
    );
    expect(colorNode.label, l10n.penColor);
    expect(colorNode.value, l10n.colorBlack);
    expect(
      colorNode.getSemanticsData().hasAction(SemanticsAction.tap),
      isTrue,
    );

    final widthSize = tester.getSize(
      find.byKey(const ValueKey('shape-width-button')),
    );
    expect(widthSize.height, greaterThanOrEqualTo(44));
    final widthNode = tester.getSemantics(
      find.bySemanticsLabel(l10n.strokeWidth),
    );
    expect(widthNode.label, l10n.strokeWidth);
    expect(widthNode.value, '2.5 pt');
    expect(widthNode.label.contains('pt'), isFalse);
    expect(
      widthNode.getSemanticsData().hasAction(SemanticsAction.tap),
      isTrue,
    );

    controller.setTool(EditorTool.select);
    await tester.pumpAndSettle();
    final additiveSize = tester.getSize(
      find.byKey(const ValueKey('selection-additive')),
    );
    expect(additiveSize.width, greaterThanOrEqualTo(44));
    expect(additiveSize.height, greaterThanOrEqualTo(44));
    final selectAllSize = tester.getSize(
      find.byKey(const ValueKey('select-all')),
    );
    expect(selectAllSize.width, greaterThanOrEqualTo(44));
    expect(selectAllSize.height, greaterThanOrEqualTo(44));

    controller.addTextBox('scroll text', center: Offset.zero, infinite: false);
    final text = controller.page!.layers.first.elements.single as TextElement;
    controller.selectAt(text.bounds.center);
    await tester.pumpAndSettle();
    final styleSize = tester.getSize(
      find.byKey(const ValueKey('selection-text-style')),
    );
    expect(styleSize.width, greaterThanOrEqualTo(44));
    expect(styleSize.height, greaterThanOrEqualTo(44));

    controller.clearSelection();
    controller.setTool(EditorTool.pen);
    await tester.pumpAndSettle();
    expect(
      tester.getSize(find.byTooltip(l10n.strokeWidth)).height,
      greaterThanOrEqualTo(44),
    );
    final penWidthNode = tester.getSemantics(
      find.bySemanticsLabel(l10n.strokeWidth),
    );
    expect(penWidthNode.label, l10n.strokeWidth);
    expect(penWidthNode.value, '2.5 pt');
    semantics.dispose();
  });

  testWidgets('additive selection toggles, supports modifiers, lasso union and select all', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(
      tester,
      harness,
      size: const Size(1100, 800),
    );
    final l10n = l10nOf(tester);
    final e1 = _addPagedText(controller, 'one', const Offset(50, 60));
    final e2 = _addPagedText(controller, 'two', const Offset(50, 260));
    final e3 = _addPagedText(controller, 'three', const Offset(50, 460));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip(l10n.toolSelect));
    await tester.pumpAndSettle();
    expect(controller.tool, EditorTool.select);
    expect(find.byKey(const ValueKey('selection-additive')), findsOneWidget);
    expect(find.byKey(const ValueKey('select-all')), findsOneWidget);
    expect(find.byTooltip(l10n.additiveSelection), findsOneWidget);
    expect(find.byTooltip(l10n.selectAll), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('selection-additive')));
    await tester.pumpAndSettle();
    expect(controller.additiveSelection, isTrue);
    expect(
      _hasSemantics(
        tester,
        find.byKey(const ValueKey('selection-additive')),
        (p) => p.toggled == true && p.selected == true,
      ),
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey('selection-additive')));
    await tester.pumpAndSettle();
    expect(controller.additiveSelection, isFalse);
    expect(
      _hasSemantics(
        tester,
        find.byKey(const ValueKey('selection-additive')),
        (p) => p.toggled == false && p.selected == false,
      ),
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey('selection-additive')));
    await tester.pumpAndSettle();

    final state = tester.state<CanvasViewState>(find.byType(CanvasView));
    Offset centerOf(String id) {
      final element = controller.page!.elementById(id)! as TextElement;
      return _pageToGlobal(tester, state, element.bounds.center);
    }

    await tester.tapAt(centerOf(e1.id));
    await tester.pumpAndSettle();
    expect(controller.selectedIds, {e1.id});
    await tester.tapAt(centerOf(e2.id));
    await tester.pumpAndSettle();
    expect(controller.selectedIds, {e1.id, e2.id});
    await tester.tapAt(centerOf(e1.id));
    await tester.pumpAndSettle();
    expect(controller.selectedIds, {e2.id});

    // Additive drags never move or scale elements.
    final before = controller.page!.elementById(e2.id)! as TextElement;
    final dragStart = centerOf(e2.id);
    final drag = await tester.startGesture(dragStart, kind: PointerDeviceKind.mouse);
    await drag.moveBy(const Offset(45, 0));
    await tester.pump();
    await drag.up();
    await tester.pumpAndSettle();
    final after = controller.page!.elementById(e2.id)! as TextElement;
    expect(after.x, before.x);
    expect(after.y, before.y);
    expect(after.w, before.w);
    expect(after.h, before.h);

    // Additive lasso unions with the current selection.
    controller.selectAt((controller.page!.elementById(e1.id)! as TextElement).bounds.center);
    controller.setLassoRectangle(true);
    await tester.pumpAndSettle();
    final l2 = controller.page!.elementById(e2.id)! as TextElement;
    final lassoStart = _pageToGlobal(
      tester,
      state,
      Offset(l2.x - 25, l2.y - 25),
    );
    final lassoEnd = _pageToGlobal(
      tester,
      state,
      Offset(l2.x + l2.w + 25, l2.y + l2.h + 25),
    );
    final lasso = await tester.startGesture(lassoStart, kind: PointerDeviceKind.mouse);
    await lasso.moveTo(lassoEnd);
    await tester.pump();
    await lasso.up();
    await tester.pumpAndSettle();
    expect(controller.selectedIds, {e1.id, e2.id});

    // Lassoing an already selected element is a union, not a toggle.
    final l1 = controller.page!.elementById(e1.id)! as TextElement;
    final repeatLasso = await tester.startGesture(
      _pageToGlobal(tester, state, Offset(l1.x - 25, l1.y - 25)),
      kind: PointerDeviceKind.mouse,
    );
    await repeatLasso.moveTo(
      _pageToGlobal(tester, state, Offset(l1.x + l1.w + 25, l1.y + l1.h + 25)),
    );
    await tester.pump();
    await repeatLasso.up();
    await tester.pumpAndSettle();
    expect(controller.selectedIds, {e1.id, e2.id});

    // An additive lasso on empty space keeps the current selection.
    final emptyLasso = await tester.startGesture(
      _pageToGlobal(tester, state, const Offset(450, 60)),
      kind: PointerDeviceKind.mouse,
    );
    await emptyLasso.moveTo(
      _pageToGlobal(tester, state, const Offset(540, 140)),
    );
    await tester.pump();
    await emptyLasso.up();
    await tester.pumpAndSettle();
    expect(controller.selectedIds, {e1.id, e2.id});

    // Additive clicks still toggle membership via selectAt.
    await tester.tapAt(centerOf(e1.id));
    await tester.pumpAndSettle();
    expect(controller.selectedIds, {e2.id});
    await tester.tapAt(centerOf(e1.id));
    await tester.pumpAndSettle();
    expect(controller.selectedIds, {e1.id, e2.id});

    // Toggle additive off and verify Shift/Ctrl/Meta clicks add to selection.
    await tester.tap(find.byKey(const ValueKey('selection-additive')));
    await tester.pumpAndSettle();
    expect(controller.additiveSelection, isFalse);
    for (final key in [
      LogicalKeyboardKey.shiftLeft,
      LogicalKeyboardKey.controlLeft,
      LogicalKeyboardKey.metaLeft,
    ]) {
      controller.selectAt((controller.page!.elementById(e2.id)! as TextElement).bounds.center);
      await tester.pumpAndSettle();
      await tester.sendKeyDownEvent(key);
      await tester.tapAt(centerOf(e1.id));
      await tester.pumpAndSettle();
      await tester.sendKeyUpEvent(key);
      await tester.pumpAndSettle();
      expect(
        controller.selectedIds,
        {e1.id, e2.id},
        reason: 'modifier $key should add to selection',
      );
    }

    // Select all via the toolbar button.
    controller.clearSelection();
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('select-all')));
    await tester.pumpAndSettle();
    expect(controller.selectedIds, {e1.id, e2.id, e3.id});
    expect(find.byKey(const ValueKey('selection-bar')), findsOneWidget);
    expect(find.text(l10n.selectedCount(3)), findsOneWidget);
  });

  testWidgets('additive click uses the pointer-down point under jitter', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(tester, harness);
    final l10n = l10nOf(tester);
    final element = _addPagedText(controller, 'jitter', const Offset(80, 100));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.toolSelect));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('selection-additive')));
    await tester.pumpAndSettle();
    expect(controller.additiveSelection, isTrue);
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));
    final threshold = 4.0 / state.currentScale;
    final inflatedRight = element.x + element.w + 4;
    final downPage = Offset(inflatedRight - 0.05, element.y + element.h / 2);
    final upPage = Offset(downPage.dx + threshold * 0.8, downPage.dy);
    expect(element.bounds.inflate(4).contains(downPage), isTrue);
    expect(element.bounds.inflate(4).contains(upPage), isFalse);
    expect((upPage - downPage).distance, lessThan(threshold));

    Future<void> jitterClick() async {
      final gesture = await tester.startGesture(
        _pageToGlobal(tester, state, downPage),
        kind: PointerDeviceKind.mouse,
      );
      await gesture.moveTo(_pageToGlobal(tester, state, upPage));
      await tester.pump();
      await gesture.up();
      await tester.pumpAndSettle();
    }

    await jitterClick();
    expect(controller.selectedIds, {element.id});
    await jitterClick();
    expect(controller.selectedIds, isEmpty);
  });

  testWidgets('selection arrange menu reflects counts and performs align, distribute and z-order', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(
      tester,
      harness,
      size: const Size(1100, 800),
    );
    final l10n = l10nOf(tester);
    final e1 = _addPagedText(controller, 'alpha', const Offset(40, 80));
    final e2 = _addPagedText(controller, 'beta', const Offset(80, 250));
    final e3 = _addPagedText(controller, 'gamma', const Offset(200, 520));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.toolSelect));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('select-all')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('selection-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('text-selection-bar')), findsNothing);
    expect(find.byTooltip(l10n.copy), findsOneWidget);
    expect(find.byTooltip(l10n.clearSelection), findsOneWidget);
    expect(find.byTooltip(l10n.arrangeSelection), findsOneWidget);
    expect(find.byKey(const ValueKey('selection-arrange')), findsOneWidget);
    expect(find.byKey(const ValueKey('selection-fit-text')), findsNothing);

    Future<void> openArrange() async {
      await tester.tap(find.byKey(const ValueKey('selection-arrange')));
      await tester.pumpAndSettle();
    }

    Future<void> closeMenu() async {
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
    }

    await openArrange();
    for (final value in [
      'alignLeft',
      'alignHorizontalCenter',
      'alignRight',
      'alignTop',
      'alignVerticalCenter',
      'alignBottom',
      'distributeHorizontal',
      'distributeVertical',
      'bringToFront',
      'sendToBack',
    ]) {
      final item = tester.widget<PopupMenuItem<String>>(
        find.byKey(ValueKey('selection-arrange-$value')),
      );
      expect(item.enabled, isTrue, reason: '$value should be enabled');
    }
    await tester.tap(find.byKey(const ValueKey('selection-arrange-alignLeft')));
    await tester.pumpAndSettle();
    for (final id in [e1.id, e2.id, e3.id]) {
      expect(
        (controller.page!.elementById(id)! as TextElement).x,
        closeTo(40, 0.01),
      );
    }
    controller.undo();
    await tester.pumpAndSettle();
    expect((controller.page!.elementById(e2.id)! as TextElement).x, closeTo(80, 0.01));

    controller.selectAll();
    await tester.pumpAndSettle();
    await openArrange();
    await tester.tap(find.byKey(const ValueKey('selection-arrange-distributeVertical')));
    await tester.pumpAndSettle();
    expect((controller.page!.elementById(e2.id)! as TextElement).y, closeTo(300, 0.01));
    controller.undo();
    await tester.pumpAndSettle();
    expect((controller.page!.elementById(e2.id)! as TextElement).y, closeTo(250, 0.01));

    // Single selection disables align/distribute but allows z-order changes.
    controller.selectAt((controller.page!.elementById(e3.id)! as TextElement).bounds.center);
    await tester.pumpAndSettle();
    expect(controller.selectedIds, {e3.id});
    await openArrange();
    for (final value in [
      'alignLeft',
      'alignHorizontalCenter',
      'alignRight',
      'alignTop',
      'alignVerticalCenter',
      'alignBottom',
      'distributeHorizontal',
      'distributeVertical',
    ]) {
      final item = tester.widget<PopupMenuItem<String>>(
        find.byKey(ValueKey('selection-arrange-$value')),
      );
      expect(item.enabled, isFalse, reason: '$value should be disabled for one item');
    }
    expect(
      tester
          .widget<PopupMenuItem<String>>(
            find.byKey(const ValueKey('selection-arrange-bringToFront')),
          )
          .enabled,
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey('selection-arrange-sendToBack')));
    await tester.pumpAndSettle();
    expect(
      controller.page!.layers.first.elements.map((e) => e.id).toList(),
      [e3.id, e1.id, e2.id],
    );
    controller.undo();
    await tester.pumpAndSettle();
    expect(
      controller.page!.layers.first.elements.map((e) => e.id).toList(),
      [e1.id, e2.id, e3.id],
    );

    controller.selectAt((controller.page!.elementById(e2.id)! as TextElement).bounds.center);
    await tester.pumpAndSettle();
    await openArrange();
    await tester.tap(find.byKey(const ValueKey('selection-arrange-bringToFront')));
    await tester.pumpAndSettle();
    expect(
      controller.page!.layers.first.elements.map((e) => e.id).toList(),
      [e1.id, e3.id, e2.id],
    );

    // Two selections enable alignment but not distributions.
    controller.selectAt((controller.page!.elementById(e1.id)! as TextElement).bounds.center);
    controller.selectAt(
      (controller.page!.elementById(e2.id)! as TextElement).bounds.center,
      additive: true,
    );
    await tester.pumpAndSettle();
    await openArrange();
    expect(
      tester
          .widget<PopupMenuItem<String>>(
            find.byKey(const ValueKey('selection-arrange-alignLeft')),
          )
          .enabled,
      isTrue,
    );
    expect(
      tester
          .widget<PopupMenuItem<String>>(
            find.byKey(const ValueKey('selection-arrange-distributeHorizontal')),
          )
          .enabled,
      isFalse,
    );
    await closeMenu();
  });

  testWidgets('read-only selection allows additive/select-all but disables edits and arrange', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(tester, harness);
    final l10n = l10nOf(tester);
    final left = _addPagedText(controller, 'left', const Offset(60, 100));
    final right = _addPagedText(controller, 'right', const Offset(60, 320));
    await tester.runAsync(() => controller.flush());
    final docId = controller.documentId;
    await tester.runAsync(() => harness.workspace.showLibrary());
    await tester.pumpAndSettle();

    final readOnly = await _openReadOnly(tester, harness, docId);
    expect(readOnly.controller.readOnly, isTrue);
    readOnly.controller.setTool(EditorTool.select);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('selection-additive')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('select-all')));
    await tester.pumpAndSettle();
    expect(readOnly.controller.selectedIds, {left.id, right.id});
    expect(find.byKey(const ValueKey('selection-bar')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('selection-arrange')));
    await tester.pumpAndSettle();
    for (final value in [
      'alignLeft',
      'alignHorizontalCenter',
      'alignRight',
      'alignTop',
      'alignVerticalCenter',
      'alignBottom',
      'distributeHorizontal',
      'distributeVertical',
      'bringToFront',
      'sendToBack',
    ]) {
      final item = tester.widget<PopupMenuItem<String>>(
        find.byKey(ValueKey('selection-arrange-$value')),
      );
      expect(item.enabled, isFalse, reason: '$value must be disabled read-only');
    }
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    readOnly.controller.selectAt(
      (readOnly.controller.page!.elementById(left.id)! as TextElement).bounds.center,
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('selection-text-style')), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('selection-text-style')))
          .onPressed,
      isNull,
    );
    await tester.tap(find.byKey(const ValueKey('selection-text-style')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);

    expect(find.byKey(const ValueKey('selection-fit-text')), findsOneWidget);
    expect(find.byTooltip(l10n.fitTextBox), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(find.byKey(const ValueKey('selection-fit-text')))
          .onPressed,
      isNull,
    );
    final readOnlyHeightBefore =
        (readOnly.controller.page!.elementById(left.id)! as TextElement).h;
    await tester.tap(find.byKey(const ValueKey('selection-fit-text')));
    await tester.pumpAndSettle();
    expect(
      (readOnly.controller.page!.elementById(left.id)! as TextElement).h,
      readOnlyHeightBefore,
    );

    // Additive mode can still be toggled in read-only.
    await tester.tap(find.byKey(const ValueKey('selection-additive')));
    await tester.pumpAndSettle();
    expect(readOnly.controller.additiveSelection, isTrue);

    // Read-only layers never expose the layer popup menu.
    expect(
      find.descendant(
        of: find.byType(LayersPanel),
        matching: find.byType(PopupMenuButton<String>),
      ),
      findsNothing,
    );
  });

  testWidgets('selection text style dialog applies and cancels while preserving markdown', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(tester, harness);
    final l10n = l10nOf(tester);
    controller.addTextBox('**Bold** text', center: Offset.zero, infinite: false);
    final element = controller.page!.layers.first.elements.single as TextElement;
    await tester.pumpAndSettle();
    controller.setTool(EditorTool.select);
    controller.selectAt(element.bounds.center);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('selection-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('selection-text-style')), findsOneWidget);
    expect(find.byTooltip(l10n.textStyle), findsOneWidget);
    expect(find.byTooltip(l10n.edit), findsOneWidget);
    expect(find.byTooltip(l10n.copy), findsOneWidget);
    expect(find.byTooltip(l10n.clearSelection), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('selection-text-style')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(l10n.textStyle),
      ),
      findsOneWidget,
    );
    final dialog = tester.widget<AlertDialog>(find.byType(AlertDialog));
    expect(dialog.scrollable, isTrue);
    final fontSlider = tester.widget<MeowoExpressiveSlider>(
      find.byKey(const ValueKey('text-style-font-size')),
    );
    expect(fontSlider.min, 8);
    expect(fontSlider.max, 72);
    expect(fontSlider.semanticFormatterCallback, isNotNull);
    expect(fontSlider.semanticFormatterCallback!(24), '24 pt');
    final lineSlider = tester.widget<MeowoExpressiveSlider>(
      find.byKey(const ValueKey('text-style-line-height')),
    );
    expect(lineSlider.min, 1);
    expect(lineSlider.max, 3);
    expect(lineSlider.semanticFormatterCallback, isNotNull);
    final opacitySlider = tester.widget<MeowoExpressiveSlider>(
      find.byKey(const ValueKey('text-style-opacity')),
    );
    expect(opacitySlider.min, 0);
    expect(opacitySlider.max, 1);
    expect(opacitySlider.divisions, 20);
    expect(opacitySlider.semanticFormatterCallback, isNotNull);
    expect(opacitySlider.semanticFormatterCallback!(0.5), '50%');
    expect(find.byKey(const ValueKey('text-style-align-left')), findsOneWidget);
    expect(find.byKey(const ValueKey('text-style-align-center')), findsOneWidget);
    expect(find.byKey(const ValueKey('text-style-align-right')), findsOneWidget);
    expect(find.byTooltip(l10n.textAlignLeft), findsOneWidget);
    expect(find.byTooltip(l10n.textAlignCenter), findsOneWidget);
    expect(find.byTooltip(l10n.textAlignRight), findsOneWidget);
    expect(find.text(l10n.fontSize), findsOneWidget);
    expect(find.text(l10n.lineHeight), findsOneWidget);
    expect(find.text(l10n.textColor), findsOneWidget);
    expect(find.text(l10n.textOpacity), findsOneWidget);
    expect(find.bySemanticsLabel(l10n.fontSize), findsWidgets);
    expect(find.bySemanticsLabel(l10n.lineHeight), findsWidgets);
    expect(find.bySemanticsLabel(l10n.textOpacity), findsWidgets);

    const red = Color(0xFFB3261E);
    final redKey = ValueKey('text-style-color-${colorToHex(red)}');
    expect(find.byKey(redKey), findsOneWidget);
    expect(
      _hasSemantics(
        tester,
        find.byKey(redKey),
        (p) => p.button == true && p.label == l10n.colorRed && p.selected == false,
      ),
      isTrue,
    );

    tester
        .widget<MeowoExpressiveSlider>(find.byKey(const ValueKey('text-style-font-size')))
        .onChanged!(24);
    await tester.pump();
    tester
        .widget<MeowoExpressiveSlider>(find.byKey(const ValueKey('text-style-line-height')))
        .onChanged!(2.0);
    await tester.pump();
    tester
        .widget<MeowoExpressiveSlider>(find.byKey(const ValueKey('text-style-opacity')))
        .onChanged!(0.5);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('text-style-align-center')));
    await tester.pump();
    await tester.tap(find.byKey(redKey));
    await tester.pump();
    expect(
      _hasSemantics(
        tester,
        find.byKey(redKey),
        (p) => p.selected == true && p.label == l10n.colorRed,
      ),
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey('text-style-apply')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    final updated = controller.page!.layers.first.elements.single as TextElement;
    expect(updated.markdown, '**Bold** text');
    expect(updated.fontSize, 24);
    expect(updated.lineHeight, 2.0);
    expect(updated.opacity, 0.5);
    expect(updated.align, TextAlignment.center);
    expect(updated.color.toARGB32(), red.toARGB32());

    controller.undo();
    await tester.pumpAndSettle();
    final reverted = controller.page!.layers.first.elements.single as TextElement;
    expect(reverted.fontSize, 16);
    expect(reverted.markdown, '**Bold** text');

    controller.selectAt(reverted.bounds.center);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('selection-text-style')));
    await tester.pumpAndSettle();
    tester
        .widget<MeowoExpressiveSlider>(find.byKey(const ValueKey('text-style-font-size')))
        .onChanged!(30);
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, l10n.cancel));
    await tester.pumpAndSettle();
    final afterCancel =
        controller.page!.layers.first.elements.single as TextElement;
    expect(afterCancel.fontSize, 16);

    // Opacity 0 applies and round-trips for text boxes.
    controller.selectAt(afterCancel.bounds.center);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('selection-text-style')));
    await tester.pumpAndSettle();
    tester
        .widget<MeowoExpressiveSlider>(find.byKey(const ValueKey('text-style-opacity')))
        .onChanged!(0);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('text-style-apply')));
    await tester.pumpAndSettle();
    final transparent =
        controller.page!.layers.first.elements.single as TextElement;
    expect(transparent.opacity, 0);

    controller.selectAt(transparent.bounds.center);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('selection-text-style')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<MeowoExpressiveSlider>(find.byKey(const ValueKey('text-style-opacity')))
          .value,
      0,
    );
    await tester.tap(find.byKey(const ValueKey('text-style-apply')));
    await tester.pumpAndSettle();
    expect(
      (controller.page!.layers.first.elements.single as TextElement).opacity,
      0,
    );
  });

  testWidgets('body text style menu applies on paged notes while source pages and infinite stay disabled', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(tester, harness);
    final l10n = l10nOf(tester);
    controller.addBodyText('**Body** markdown');
    await tester.pumpAndSettle();
    final body = controller.page!.body!;
    expect(body.markdown, '**Body** markdown');

    await tester.tap(find.byTooltip(l10n.insertMenu));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('insert-body-style')), findsOneWidget);
    expect(find.text(l10n.bodyTextStyle), findsOneWidget);
    final bodyStyleItem = tester.widget<PopupMenuItem<String>>(
      find.byKey(const ValueKey('insert-body-style')),
    );
    expect(bodyStyleItem.enabled, isTrue);
    await tester.tap(find.byKey(const ValueKey('insert-body-style')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    const blue = Color(0xFF275D8C);
    tester
        .widget<MeowoExpressiveSlider>(find.byKey(const ValueKey('text-style-font-size')))
        .onChanged!(20);
    await tester.pump();
    tester
        .widget<MeowoExpressiveSlider>(find.byKey(const ValueKey('text-style-line-height')))
        .onChanged!(1.8);
    await tester.pump();
    tester
        .widget<MeowoExpressiveSlider>(find.byKey(const ValueKey('text-style-opacity')))
        .onChanged!(0.8);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('text-style-align-right')));
    await tester.pump();
    await tester.tap(
      find.byKey(ValueKey('text-style-color-${colorToHex(blue)}')),
    );
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('text-style-apply')));
    await tester.pumpAndSettle();
    final updated = controller.page!.body!;
    expect(updated.markdown, '**Body** markdown');
    expect(updated.fontSize, 20);
    expect(updated.lineHeight, 1.8);
    expect(updated.opacity, 0.8);
    expect(updated.align, TextAlignment.right);
    expect(updated.color.toARGB32(), blue.toARGB32());

    controller.undo();
    await tester.pumpAndSettle();
    expect(controller.page!.body!.markdown, '**Body** markdown');
    expect(controller.page!.body!.fontSize, 16);

    // Body style uses its own dialog title and opacity 0 round-trips.
    await tester.tap(find.byTooltip(l10n.insertMenu));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('insert-body-style')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(l10n.bodyTextStyle),
      ),
      findsOneWidget,
    );
    tester
        .widget<MeowoExpressiveSlider>(find.byKey(const ValueKey('text-style-opacity')))
        .onChanged!(0);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('text-style-apply')));
    await tester.pumpAndSettle();
    expect(controller.page!.body!.opacity, 0);
    expect(controller.page!.body!.markdown, '**Body** markdown');

    await tester.tap(find.byTooltip(l10n.insertMenu));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('insert-body-style')));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<MeowoExpressiveSlider>(find.byKey(const ValueKey('text-style-opacity')))
          .value,
      0,
    );
    await tester.tap(find.widgetWithText(TextButton, l10n.cancel));
    await tester.pumpAndSettle();

    // Removing the body disables the style entry while keeping the insert entry.
    controller.addBodyText('');
    await tester.pumpAndSettle();
    expect(controller.page!.body, isNull);
    await tester.tap(find.byTooltip(l10n.insertMenu));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<PopupMenuItem<String>>(
            find.byKey(const ValueKey('insert-body-style')),
          )
          .enabled,
      isFalse,
    );
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    // Infinite canvas keeps body styling disabled.
    await tester.runAsync(
      () => harness.workspace.createDocument(
        title: 'Infinite Style',
        kind: DocumentKind.infinite,
      ),
    );
    await tester.pumpAndSettle();
    final infiniteController = harness.workspace.activeTab!;
    expect(infiniteController.kind, DocumentKind.infinite);
    await tester.tap(find.byTooltip(l10n.insertMenu));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<PopupMenuItem<String>>(
            find.byKey(const ValueKey('insert-body-style')),
          )
          .enabled,
      isFalse,
    );
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
  });

  testWidgets('book source page disables body styling and background while note pages allow them', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _openBook(tester, harness);
    final l10n = l10nOf(tester);
    controller.setReaderMode(false);
    controller.setTool(EditorTool.pen);
    await tester.pumpAndSettle();
    expect(controller.isBookSourcePage, isTrue);

    await tester.tap(find.byTooltip(l10n.insertMenu));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<PopupMenuItem<String>>(
            find.byKey(const ValueKey('insert-body-style')),
          )
          .enabled,
      isFalse,
    );
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip(l10n.more));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<PopupMenuItem<String>>(
            find.byKey(const ValueKey('page-more-background')),
          )
          .enabled,
      isFalse,
    );
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    final sourceBackground = controller.page!.background;
    expect(controller.setPageBackground(PageBackground.grid), isFalse);
    await tester.pumpAndSettle();
    expect(controller.page!.background, sourceBackground);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    expect(controller.addPageAfterCurrent(background: PageBackground.blank), isTrue);
    await tester.pumpAndSettle();
    expect(controller.page!.isNotePage, isTrue);
    controller.setTool(EditorTool.pen);
    await tester.pumpAndSettle();
    controller.addBodyText('note body');
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip(l10n.insertMenu));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<PopupMenuItem<String>>(
            find.byKey(const ValueKey('insert-body-style')),
          )
          .enabled,
      isTrue,
    );
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip(l10n.more));
    await tester.pumpAndSettle();
    final backgroundItem = tester.widget<PopupMenuItem<String>>(
      find.byKey(const ValueKey('page-more-background')),
    );
    expect(backgroundItem.enabled, isTrue);
    await tester.tap(find.byKey(const ValueKey('page-more-background')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-background-dialog')), findsOneWidget);

    // Switching to the immutable source page while the dialog is open aborts apply.
    await tester.runAsync(() => controller.goToPage(0));
    await tester.pump();
    expect(controller.isBookSourcePage, isTrue);
    await tester.tap(find.byKey(const ValueKey('page-bg-dotted')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('page-background-apply')));
    await tester.pumpAndSettle();
    expect(controller.page!.isNotePage, isFalse);
    expect(controller.page!.background, sourceBackground);
    expect(controller.pages[1].background, PageBackground.blank);
    await tester.runAsync(() => controller.goToPage(1));
    await tester.pumpAndSettle();
    expect(controller.page!.isNotePage, isTrue);

    await tester.tap(find.byTooltip(l10n.more));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-more-background')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-background-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('page-bg-ruled')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('page-background-apply')));
    await tester.pumpAndSettle();
    expect(controller.page!.background, PageBackground.ruled);
    expect(controller.currentSummary.background, PageBackground.ruled);
    expect(controller.pages[0].background, sourceBackground);
    controller.undo();
    await tester.pumpAndSettle();
    expect(controller.page!.background, PageBackground.blank);
    expect(controller.pages[0].background, sourceBackground);
  });

  testWidgets('page picker background action updates the target page and keeps source pages disabled', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _openBook(tester, harness);
    final l10n = l10nOf(tester);
    final sourceId = controller.pages[0].id;

    await tester.tap(find.byKey(const ValueKey('reader-page-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('page-actions-$sourceId')));
    await tester.pumpAndSettle();
    final sourceBackgroundItem = find.ancestor(
      of: find.text(l10n.pageBackground),
      matching: find.byType(PopupMenuItem<String>),
    );
    expect(
      tester.widget<PopupMenuItem<String>>(sourceBackgroundItem).enabled,
      isFalse,
    );
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-picker-close')));
    await tester.pumpAndSettle();

    expect(controller.addPageAfterCurrent(background: PageBackground.blank), isTrue);
    controller.setReaderMode(false);
    await tester.pumpAndSettle();
    final noteId = controller.page!.id;
    await tester.tap(find.byKey(const ValueKey('page-count-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(ValueKey('page-actions-$noteId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.pageBackground));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-background-dialog')), findsOneWidget);

    // Switching away from the target page while the dialog is open aborts apply.
    await tester.runAsync(() => controller.goToPage(0));
    await tester.pump();
    expect(controller.isBookSourcePage, isTrue);
    await tester.tap(find.byKey(const ValueKey('page-bg-dotted')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('page-background-apply')));
    await tester.pumpAndSettle();
    expect(controller.pages[0].background, PageBackground.blank);
    expect(controller.pages[1].background, PageBackground.blank);

    // Reopening from the tile menu navigates back and applies to the note page.
    await tester.tap(find.byKey(ValueKey('page-actions-$noteId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.pageBackground));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-background-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('page-bg-grid')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('page-background-apply')));
    await tester.pumpAndSettle();
    expect(controller.page!.background, PageBackground.grid);
    expect(controller.currentSummary.background, PageBackground.grid);
    expect(controller.pages[0].background, PageBackground.blank);
    await tester.tap(find.byKey(const ValueKey('page-picker-close')));
    await tester.pumpAndSettle();
  });

  testWidgets('page picker tile thumbnail refreshes after background change', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(tester, harness);
    final l10n = l10nOf(tester);
    final summary = controller.currentSummary;
    final pageId = summary.id;
    final initialBytes = await tester.runAsync(
      () => controller.thumbnailFor(summary),
    );
    expect(initialBytes, isNotNull);

    await tester.tap(find.byKey(const ValueKey('page-count-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(ValueKey(pageId)), findsOneWidget);
    await _pumpUntil(tester, () => _tileThumbnailBytes(tester, pageId) != null);
    final before = _tileThumbnailBytes(tester, pageId);
    expect(before, isNotNull);
    expect(listEquals(before, initialBytes), isTrue);

    await tester.tap(find.byKey(ValueKey('page-actions-$pageId')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.pageBackground));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-bg-grid')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('page-background-apply')));
    await tester.pumpAndSettle();
    expect(controller.page!.background, PageBackground.grid);

    await _pumpUntil(tester, () {
      final bytes = _tileThumbnailBytes(tester, pageId);
      return bytes != null && !listEquals(bytes, before);
    });
    final after = _tileThumbnailBytes(tester, pageId);
    expect(after, isNotNull);
    expect(listEquals(after, before), isFalse);
    expect(listEquals(after, initialBytes), isFalse);
  });

  testWidgets('dialogs re-check target page before applying styles or background', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(tester, harness);
    final l10n = l10nOf(tester);
    controller.addBodyText('page zero');
    controller.addTextBox('zero text', center: Offset.zero, infinite: false);
    final textZero =
        controller.page!.layers.first.elements.single as TextElement;
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      expect(controller.addPageAfterCurrent(), isTrue);
      controller.addBodyText('page one');
      expect(await controller.goToPage(0), isTrue);
    });
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 0);
    final pageZero = controller.page!.id;
    final pageOne = controller.pages[1].id;

    // Body style dialog: switching page while it is open aborts the apply.
    await tester.tap(find.byTooltip(l10n.insertMenu));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('insert-body-style')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.runAsync(() => controller.goToPage(1));
    await tester.pump();
    tester
        .widget<MeowoExpressiveSlider>(find.byKey(const ValueKey('text-style-font-size')))
        .onChanged!(30);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('text-style-apply')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(controller.page!.id, pageOne);
    expect(controller.page!.body!.fontSize, 16);
    await tester.runAsync(() => controller.goToPage(0));
    await tester.pumpAndSettle();
    expect(controller.page!.id, pageZero);
    expect(controller.page!.body!.fontSize, 16);

    // Text style dialog: switching page while it is open aborts the apply.
    controller.setTool(EditorTool.select);
    controller.selectAt(textZero.bounds.center);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('selection-text-style')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    await tester.runAsync(() => controller.goToPage(1));
    await tester.pump();
    tester
        .widget<MeowoExpressiveSlider>(find.byKey(const ValueKey('text-style-font-size')))
        .onChanged!(28);
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('text-style-apply')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(controller.page!.id, pageOne);
    await tester.runAsync(() => controller.goToPage(0));
    await tester.pumpAndSettle();
    expect(
      (controller.page!.elementById(textZero.id)! as TextElement).fontSize,
      16,
    );

    // Editor background dialog: switching page while it is open aborts apply.
    controller.setTool(EditorTool.pen);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.more));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-more-background')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-background-dialog')), findsOneWidget);
    await tester.runAsync(() => controller.goToPage(1));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('page-bg-grid')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('page-background-apply')));
    await tester.pumpAndSettle();
    expect(controller.page!.id, pageOne);
    expect(controller.page!.background, PageBackground.blank);
    await tester.runAsync(() => controller.goToPage(0));
    await tester.pumpAndSettle();
    expect(controller.page!.id, pageZero);
    expect(controller.page!.background, PageBackground.blank);
  });

  testWidgets('page background dialog works for paged and infinite, cancels and undoes', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(tester, harness);
    final l10n = l10nOf(tester);
    expect(controller.page!.background, PageBackground.blank);

    await tester.tap(find.byTooltip(l10n.more));
    await tester.pumpAndSettle();
    expect(find.text(l10n.pageBackground), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('page-more-background')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-background-dialog')), findsOneWidget);
    expect(
      tester.widget<AlertDialog>(find.byType(AlertDialog)).scrollable,
      isTrue,
    );
    for (final background in PageBackground.values) {
      expect(find.byKey(ValueKey('page-bg-${background.name}')), findsOneWidget);
    }
    expect(find.text(l10n.bgBlank), findsOneWidget);
    expect(find.text(l10n.bgRuled), findsOneWidget);
    expect(find.text(l10n.bgGrid), findsOneWidget);
    expect(find.text(l10n.bgDotted), findsOneWidget);
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const ValueKey('page-bg-blank')))
          .selected,
      isTrue,
    );

    // System back dismisses without applying.
    await tester.tap(find.byKey(const ValueKey('page-bg-dotted')));
    await tester.pump();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-background-dialog')), findsNothing);
    expect(controller.page!.background, PageBackground.blank);

    // Barrier tap dismisses without applying.
    await tester.tap(find.byTooltip(l10n.more));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-more-background')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-bg-ruled')));
    await tester.pump();
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-background-dialog')), findsNothing);
    expect(controller.page!.background, PageBackground.blank);

    await tester.tap(find.byTooltip(l10n.more));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-more-background')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-background-dialog')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('page-bg-grid')));
    await tester.pump();
    expect(
      tester
          .widget<ChoiceChip>(find.byKey(const ValueKey('page-bg-grid')))
          .selected,
      isTrue,
    );
    await tester.tap(find.byKey(const ValueKey('page-background-apply')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-background-dialog')), findsNothing);
    expect(controller.page!.background, PageBackground.grid);
    expect(controller.currentSummary.background, PageBackground.grid);
    controller.undo();
    await tester.pumpAndSettle();
    expect(controller.page!.background, PageBackground.blank);
    controller.redo();
    await tester.pumpAndSettle();
    expect(controller.page!.background, PageBackground.grid);

    // Cancel keeps the current background.
    await tester.tap(find.byTooltip(l10n.more));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-more-background')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-bg-dotted')));
    await tester.pump();
    await tester.tap(find.widgetWithText(TextButton, l10n.cancel));
    await tester.pumpAndSettle();
    expect(controller.page!.background, PageBackground.grid);

    // Infinite canvas has a dedicated toolbar button.
    await tester.runAsync(
      () => harness.workspace.createDocument(
        title: 'Infinite Background',
        kind: DocumentKind.infinite,
      ),
    );
    await tester.pumpAndSettle();
    final infinite = harness.workspace.activeTab!;
    expect(find.byKey(const ValueKey('page-background-button')), findsOneWidget);
    expect(find.byTooltip(l10n.pageBackground), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('page-background-button')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('page-bg-dotted')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('page-background-apply')));
    await tester.pumpAndSettle();
    expect(infinite.page!.background, PageBackground.dotted);
    expect(infinite.currentSummary.background, PageBackground.dotted);
    infinite.undo();
    await tester.pumpAndSettle();
    expect(infinite.page!.background, PageBackground.blank);
  });

  testWidgets('read-only background controls are disabled for paged and infinite', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(tester, harness);
    final l10n = l10nOf(tester);
    await tester.runAsync(() => controller.flush());
    final pagedId = controller.documentId;
    await tester.runAsync(() => harness.workspace.showLibrary());
    await tester.pumpAndSettle();

    final readOnlyPaged = await _openReadOnly(tester, harness, pagedId);
    await tester.tap(find.byTooltip(l10n.more));
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<PopupMenuItem<String>>(
            find.byKey(const ValueKey('page-more-background')),
          )
          .enabled,
      isFalse,
    );
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    expect(
      readOnlyPaged.controller.setPageBackground(PageBackground.ruled),
      isFalse,
    );
    expect(readOnlyPaged.controller.page!.background, PageBackground.blank);
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();

    final infinite = await _pumpDocument(
      tester,
      harness,
      kind: DocumentKind.infinite,
      title: 'Infinite RO',
    );
    await tester.runAsync(() => infinite.flush());
    final infiniteId = infinite.documentId;
    await tester.runAsync(() => harness.workspace.showLibrary());
    await tester.pumpAndSettle();
    final readOnlyInfinite = await _openReadOnly(tester, harness, infiniteId);
    final button = tester.widget<IconButton>(
      find.byKey(const ValueKey('page-background-button')),
    );
    expect(button.onPressed, isNull);
    expect(
      readOnlyInfinite.controller.setPageBackground(PageBackground.grid),
      isFalse,
    );
    await tester.pump(const Duration(seconds: 3));
    await tester.pumpAndSettle();
  });

  testWidgets('text style dialog is scrollable, semantic, overflow-aware and responsive', (
    tester,
  ) async {
    _setSurface(tester, const Size(360, 800), textScale: 2.0);
    TextStyleSpec? result;
    await tester.pumpWidget(
      _localizedApp(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await showTextStyleDialog(
                    context,
                    initial: const TextStyleSpec(
                      fontSize: 16,
                      lineHeight: 1.5,
                      color: Color(0xFF2B2A27),
                      align: TextAlignment.left,
                      opacity: 1,
                    ),
                    previewMarkdown:
                        'This is a long preview paragraph that should overflow the tiny box multiple times over so the overflow hint appears reliably.',
                    previewWidth: 180,
                    previewHeight: 24,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    final semantics = tester.ensureSemantics();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      tester.widget<AlertDialog>(find.byType(AlertDialog)).scrollable,
      isTrue,
    );
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.byType(SingleChildScrollView),
      ),
      findsWidgets,
    );
    expect(find.byKey(const ValueKey('text-style-overflow-hint')), findsOneWidget);
    final l10n = l10nOf(tester);
    expect(
      tester
          .widget<Text>(find.byKey(const ValueKey('text-style-overflow-hint')))
          .data,
      l10n.pageTextOverflowHint,
    );
    expect(
      _hasSemantics(
        tester,
        find.byKey(ValueKey('text-style-color-${colorToHex(const Color(0xFF2B2A27))}')),
        (p) => p.button == true && p.selected == true && p.label == l10n.colorBlack,
      ),
      isTrue,
    );
    final opacitySlider = tester.widget<MeowoExpressiveSlider>(
      find.byKey(const ValueKey('text-style-opacity')),
    );
    expect(opacitySlider.min, 0);
    expect(opacitySlider.max, 1);
    expect(opacitySlider.divisions, 20);
    expect(opacitySlider.semanticFormatterCallback!(0), '0%');
    opacitySlider.onChanged!(0);
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('text-style-apply')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('text-style-apply')));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.fontSize, 16);
    expect(result!.opacity, 0);

    // Landscape 200% keeps the dialog usable and scrollable.
    tester.view.physicalSize = const Size(640, 340);
    await tester.pumpAndSettle();
    result = null;
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byKey(const ValueKey('text-style-apply')));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('text-style-align-right')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('text-style-align-right')));
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('text-style-apply')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('text-style-apply')));
    await tester.pumpAndSettle();
    expect(result!.align, TextAlignment.right);
    semantics.dispose();
  });

  testWidgets('Chinese study UI smoke and dialogs fit 360 at 200%', (tester) async {
    final harness = await _newHarness(tester);
    _setSurface(tester, const Size(360, 800), textScale: 2.0);
    await tester.runAsync(() async {
      await harness.workspace.setLocale('zh');
      await harness.workspace.createDocument(
        title: '中文学习',
        kind: DocumentKind.paged,
      );
    });
    final controller = harness.workspace.activeTab!;
    controller.addTextBox('中文 **正文**', center: Offset.zero, infinite: false);
    controller.addBodyText('**页面**正文');
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    expect(l10n.textStyle, '文本样式');
    expect(l10n.pageBackground, '页面背景');

    controller.setTool(EditorTool.select);
    controller.selectAll();
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('selection-text-style')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('selection-text-style')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(l10n.textStyle),
      ),
      findsOneWidget,
    );
    expect(find.text(l10n.fontSize), findsOneWidget);
    expect(find.text(l10n.textColor), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('text-style-apply')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, l10n.cancel));
    await tester.pumpAndSettle();

    controller.clearSelection();
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.more));
    await tester.pumpAndSettle();
    expect(find.text(l10n.pageBackground), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('page-more-background')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const ValueKey('page-bg-dotted')));
    await tester.pump();
    await tester.tap(find.byKey(const ValueKey('page-background-apply')));
    await tester.pumpAndSettle();
    expect(controller.page!.background, PageBackground.dotted);

    await tester.ensureVisible(find.byTooltip(l10n.toolShape));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.toolShape));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byTooltip(l10n.shapeKind), findsOneWidget);
  });

  testWidgets('reader chrome keeps reading features and hides editor action bars', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _openBook(tester, harness);
    final l10n = l10nOf(tester);
    expect(controller.readerMode, isTrue);
    expect(find.byType(EditorTopBar), findsNothing);
    expect(find.byType(EditorBottomBar), findsNothing);
    expect(find.byTooltip(l10n.toolShape), findsNothing);
    expect(find.byKey(const ValueKey('reader-top-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('reader-bottom-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('reader-more')), findsOneWidget);

    // Hidden chrome excludes focus, pointer and semantics.
    final canvas = find.byKey(const ValueKey('meowo-canvas'));
    await tester.tapAt(tester.getRect(canvas).center);
    await tester.pumpAndSettle();
    final ignore = tester.widget<IgnorePointer>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('reader-top-bar')),
            matching: find.byType(IgnorePointer),
          )
          .first,
    );
    expect(ignore.ignoring, isTrue);
    final excludeFocus = tester.widget<ExcludeFocus>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('reader-top-bar')),
            matching: find.byType(ExcludeFocus),
          )
          .first,
    );
    expect(excludeFocus.excluding, isTrue);
    final excludeSemantics = tester.widget<ExcludeSemantics>(
      find
          .ancestor(
            of: find.byKey(const ValueKey('reader-top-bar')),
            matching: find.byType(ExcludeSemantics),
          )
          .first,
    );
    expect(excludeSemantics.excluding, isTrue);
    await tester.tapAt(tester.getRect(canvas).center);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<IgnorePointer>(
            find
                .ancestor(
                  of: find.byKey(const ValueKey('reader-top-bar')),
                  matching: find.byType(IgnorePointer),
                )
                .first,
          )
          .ignoring,
      isFalse,
    );

    // Annotate reveals the editor toolbar with the new shape tool.
    await tester.tap(find.byKey(const ValueKey('reader-annotate')));
    await tester.pumpAndSettle();
    expect(controller.readerMode, isFalse);
    expect(find.byType(EditorTopBar), findsOneWidget);
    expect(find.byType(EditorBottomBar), findsOneWidget);
    expect(find.byTooltip(l10n.readerMenu), findsOneWidget);
    expect(find.byTooltip(l10n.toolShape), findsOneWidget);
    expect(find.byTooltip(l10n.toolTextSelect), findsOneWidget);
    expect(find.byTooltip(l10n.toolHand), findsOneWidget);
    expect(find.byKey(const ValueKey('reader-top-bar')), findsNothing);
  });

  testWidgets('selection fit text box resizes to content, undoes and fits 360 at 200% and landscape', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(
      tester,
      harness,
      size: const Size(360, 800),
      textScale: 2.0,
    );
    final l10n = l10nOf(tester);
    final semantics = tester.ensureSemantics();
    const markdown =
        'This is a long text box paragraph with enough words to wrap across '
        'multiple lines so it needs to grow taller than the default height '
        'while still fitting on the page. '
        'This is a long text box paragraph with enough words to wrap across '
        'multiple lines so it needs to grow taller than the default height '
        'while still fitting on the page.';
    controller.addTextBox(markdown, center: Offset.zero, infinite: false);
    final original = controller.page!.layers.first.elements.single as TextElement;
    await tester.pumpAndSettle();
    controller.setTool(EditorTool.select);
    controller.selectAt(original.bounds.center);
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('selection-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('selection-text-style')), findsOneWidget);
    expect(find.byKey(const ValueKey('selection-fit-text')), findsOneWidget);
    expect(find.byTooltip(l10n.fitTextBox), findsOneWidget);
    final fitSemantics = tester.getSemantics(
      find.byKey(const ValueKey('selection-fit-text')),
    );
    expect(fitSemantics.tooltip, l10n.fitTextBox);
    expect(
      fitSemantics.getSemanticsData().hasAction(SemanticsAction.tap),
      isTrue,
    );
    final fitSize = tester.getSize(
      find.byKey(const ValueKey('selection-fit-text')),
    );
    expect(fitSize.width, greaterThanOrEqualTo(44));
    expect(fitSize.height, greaterThanOrEqualTo(44));
    final beforeMetrics = measureMarkdownText(
      markdown: original.markdown,
      maxWidth: original.w,
      fontSize: original.fontSize,
      lineHeight: original.lineHeight,
      color: original.color,
      align: original.align,
      opacity: original.opacity,
      maxHeight: original.h,
    );
    expect(beforeMetrics.overflow, isTrue);
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(find.byKey(const ValueKey('selection-fit-text')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('selection-fit-text')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final fitted = controller.page!.layers.first.elements.single as TextElement;
    final expected = math.max(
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
    );
    expect(fitted.h, expected);
    expect(fitted.h, greaterThan(original.h));
    expect(fitted.h, lessThanOrEqualTo(controller.page!.height - original.y));
    expect(fitted.x, original.x);
    expect(fitted.y, original.y);
    expect(fitted.w, original.w);
    expect(fitted.markdown, original.markdown);
    final afterMetrics = measureMarkdownText(
      markdown: fitted.markdown,
      maxWidth: fitted.w,
      fontSize: fitted.fontSize,
      lineHeight: fitted.lineHeight,
      color: fitted.color,
      align: fitted.align,
      opacity: fitted.opacity,
      maxHeight: fitted.h,
    );
    expect(afterMetrics.overflow, isFalse);
    expect(controller.canUndo, isTrue);

    await tester.tap(find.byTooltip(l10n.undo));
    await tester.pumpAndSettle();
    expect(
      (controller.page!.layers.first.elements.single as TextElement).h,
      original.h,
    );
    expect(tester.takeException(), isNull);

    controller.selectAt(
      (controller.page!.layers.first.elements.single as TextElement).bounds.center,
    );
    await tester.pumpAndSettle();
    tester.view.physicalSize = const Size(640, 340);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('selection-fit-text')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('selection-fit-text')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      (controller.page!.layers.first.elements.single as TextElement).h,
      expected,
    );
    semantics.dispose();
  });

  testWidgets('selection bar stays unique and fits 360 at 200% with arrange menu', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(
      tester,
      harness,
      size: const Size(360, 800),
      textScale: 2.0,
    );
    final l10n = l10nOf(tester);
    controller.addTextBox('one', center: Offset.zero, infinite: false);
    controller.addTextBox('two', center: Offset.zero, infinite: false);
    controller.setTool(EditorTool.select);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('selection-additive')), findsOneWidget);
    expect(find.byKey(const ValueKey('select-all')), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('select-all')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('select-all')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('selection-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('text-selection-bar')), findsNothing);
    expect(find.byTooltip(l10n.copy), findsOneWidget);
    expect(find.byTooltip(l10n.clearSelection), findsOneWidget);
    expect(find.byTooltip(l10n.delete), findsOneWidget);
    expect(find.byTooltip(l10n.edit), findsNothing);
    expect(find.byKey(const ValueKey('selection-fit-text')), findsNothing);
    expect(find.text(l10n.selectedCount(2)), findsOneWidget);
    await tester.ensureVisible(find.byKey(const ValueKey('selection-arrange')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('selection-arrange')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tapAt(const Offset(5, 5));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.byKey(const ValueKey('selection-additive')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('selection-additive')), findsOneWidget);
  });

  testWidgets('color dialog shows brush presets, recent colors and applies without editing state', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(tester, harness);
    final l10n = l10nOf(tester);
    final curveBefore = controller.meta.brushes.penCurve;
    final semantics = tester.ensureSemantics();

    await tester.tap(find.byTooltip(l10n.penColor));
    await tester.pumpAndSettle();
    final dialog = tester.widget<AlertDialog>(find.byType(AlertDialog));
    expect(dialog.scrollable, isTrue);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(l10n.penColor),
      ),
      findsOneWidget,
    );
    expect(find.text(l10n.brushPresets), findsOneWidget);
    expect(find.text(l10n.brushPresetFine), findsOneWidget);
    expect(find.text(l10n.brushPresetStandard), findsOneWidget);
    expect(find.text(l10n.brushPresetBold), findsOneWidget);
    expect(find.text(l10n.brushPresetHighlighter), findsNothing);
    expect(find.byKey(const ValueKey('brush-preset-fine')), findsOneWidget);
    expect(find.byKey(const ValueKey('brush-preset-standard')), findsOneWidget);
    expect(find.byKey(const ValueKey('brush-preset-bold')), findsOneWidget);
    expect(find.byKey(const ValueKey('brush-preset-highlighter')), findsNothing);
    expect(find.text(l10n.recentColors), findsNothing);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.textContaining(' pt'),
      ),
      findsNothing,
    );
    expect(find.textContaining(' pt'), findsOneWidget);
    expect(
      _hasSemantics(
        tester,
        find.byKey(const ValueKey('brush-preset-fine')),
        (p) =>
            p.button == true &&
            p.label == l10n.brushPresetFine &&
            p.value == '1.5 pt',
      ),
      isTrue,
    );
    expect(
      _hasSemantics(
        tester,
        find.byKey(const ValueKey('brush-preset-standard')),
        (p) =>
            p.button == true &&
            p.label == l10n.brushPresetStandard &&
            p.value == '2.5 pt',
      ),
      isTrue,
    );
    expect(
      _hasSemantics(
        tester,
        find.byKey(const ValueKey('brush-preset-bold')),
        (p) =>
            p.button == true &&
            p.label == l10n.brushPresetBold &&
            p.value == '5.0 pt',
      ),
      isTrue,
    );
    const red = Color(0xFFB3261E);
    final redSwatch = ValueKey('color-swatch-${colorToHex(red)}');
    expect(find.byKey(redSwatch), findsOneWidget);
    expect(
      _hasSemantics(
        tester,
        find.byKey(redSwatch),
        (p) =>
            p.button == true &&
            p.selected == false &&
            p.label == l10n.colorRed,
      ),
      isTrue,
    );

    await tester.tap(find.byKey(const ValueKey('brush-preset-bold')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(controller.tool, EditorTool.pen);
    expect(controller.penColor, AppColors.ink);
    expect(controller.penWidth, 5.0);
    expect(controller.meta.brushes.penCurve, curveBefore);
    expect(controller.canUndo, isFalse);
    expect(controller.hasUnsavedChanges, isFalse);
    expect(controller.saveStatus, SaveStatus.saved);
    expect(controller.recentColors, isEmpty);
    expect(find.text('5.0 pt'), findsOneWidget);

    await tester.tap(find.byTooltip(l10n.penColor));
    await tester.pumpAndSettle();
    expect(find.text(l10n.recentColors), findsNothing);
    await tester.tap(find.byKey(redSwatch));
    await tester.pumpAndSettle();
    expect(controller.penColor.toARGB32(), red.toARGB32());
    expect(controller.recentColors.first.toARGB32(), red.toARGB32());
    expect(controller.tool, EditorTool.pen);
    expect(controller.canUndo, isFalse);
    expect(controller.hasUnsavedChanges, isFalse);

    await tester.tap(find.byTooltip(l10n.penColor));
    await tester.pumpAndSettle();
    expect(find.text(l10n.recentColors), findsOneWidget);
    final recentSwatch = ValueKey('recent-color-${colorToHex(red)}');
    expect(find.byKey(recentSwatch), findsOneWidget);
    expect(
      _hasSemantics(
        tester,
        find.byKey(recentSwatch),
        (p) =>
            p.button == true &&
            p.selected == true &&
            p.label == l10n.colorRed,
      ),
      isTrue,
    );
    expect(
      _hasSemantics(
        tester,
        find.byKey(redSwatch),
        (p) =>
            p.button == true &&
            p.selected == true &&
            p.label == l10n.colorRed,
      ),
      isTrue,
    );
    await tester.tap(find.widgetWithText(TextButton, l10n.cancel));
    await tester.pumpAndSettle();
    semantics.dispose();
  });

  testWidgets('highlighter shows only highlighter preset and shape keeps tool with pen presets', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(tester, harness);
    final l10n = l10nOf(tester);
    final curveBefore = controller.meta.brushes.highlighterCurve;

    controller.setTool(EditorTool.highlighter);
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.penColor));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('brush-preset-highlighter')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('brush-preset-fine')), findsNothing);
    expect(find.byKey(const ValueKey('brush-preset-standard')), findsNothing);
    expect(find.byKey(const ValueKey('brush-preset-bold')), findsNothing);
    expect(find.text(l10n.brushPresetHighlighter), findsOneWidget);
    expect(find.text(l10n.brushPresetFine), findsNothing);
    final semantics = tester.ensureSemantics();
    expect(
      _hasSemantics(
        tester,
        find.byKey(const ValueKey('brush-preset-highlighter')),
        (p) =>
            p.button == true &&
            p.label == l10n.brushPresetHighlighter &&
            p.value == '14.0 pt',
      ),
      isTrue,
    );
    semantics.dispose();
    await tester.tap(find.byKey(const ValueKey('brush-preset-highlighter')));
    await tester.pumpAndSettle();
    expect(controller.tool, EditorTool.highlighter);
    expect(controller.highlighterColor, AppColors.highlighterPalette.first);
    expect(controller.highlighterWidth, 14.0);
    expect(controller.penColor, AppColors.ink);
    expect(controller.penWidth, 2.5);
    expect(controller.meta.brushes.highlighterCurve, curveBefore);
    expect(controller.canUndo, isFalse);
    expect(controller.hasUnsavedChanges, isFalse);

    controller.setTool(EditorTool.shape);
    controller.setShapeKind(ShapeKind.rectangle);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('shape-color-button')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('brush-preset-fine')), findsOneWidget);
    expect(find.byKey(const ValueKey('brush-preset-standard')), findsOneWidget);
    expect(find.byKey(const ValueKey('brush-preset-bold')), findsOneWidget);
    expect(find.byKey(const ValueKey('brush-preset-highlighter')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('brush-preset-fine')));
    await tester.pumpAndSettle();
    expect(controller.tool, EditorTool.shape);
    expect(controller.shapeKind, ShapeKind.rectangle);
    expect(controller.penColor, AppColors.ink);
    expect(controller.penWidth, 1.5);
    expect(controller.highlighterColor, AppColors.highlighterPalette.first);
    expect(controller.highlighterWidth, 14.0);
    expect(controller.canUndo, isFalse);
    expect(controller.hasUnsavedChanges, isFalse);
  });

  testWidgets('color dialog with presets and recent colors fits 360 at 200%', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(
      tester,
      harness,
      size: const Size(360, 800),
      textScale: 2.0,
    );
    final l10n = l10nOf(tester);
    await tester.ensureVisible(find.byTooltip(l10n.penColor));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.penColor));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(
      tester.widget<AlertDialog>(find.byType(AlertDialog)).scrollable,
      isTrue,
    );
    await tester.ensureVisible(find.byKey(const ValueKey('brush-preset-bold')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    const red = Color(0xFFB3261E);
    final redKey = find.byKey(ValueKey('color-swatch-${colorToHex(red)}'));
    await tester.ensureVisible(redKey);
    await tester.pumpAndSettle();
    await tester.tap(redKey);
    await tester.pumpAndSettle();
    expect(controller.penColor.toARGB32(), red.toARGB32());
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(find.byTooltip(l10n.penColor));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.penColor));
    await tester.pumpAndSettle();
    expect(find.text(l10n.recentColors), findsOneWidget);
    final recentKey = find.byKey(ValueKey('recent-color-${colorToHex(red)}'));
    await tester.ensureVisible(recentKey);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(TextButton, l10n.cancel));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.widgetWithText(TextButton, l10n.cancel));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('read-only color controls do not open the dialog or persist settings', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    final controller = await _pumpDocument(tester, harness);
    const red = Color(0xFFB3261E);
    controller.setActiveColor(red);
    await tester.runAsync(() => controller.flush());
    final docId = controller.documentId;
    final settingBefore = harness.repository.getSetting(editorRecentColorsKey);
    await tester.runAsync(() => harness.workspace.showLibrary());
    await tester.pumpAndSettle();
    final readOnly = await _openReadOnly(tester, harness, docId);
    final l10n = l10nOf(tester);
    expect(readOnly.controller.readOnly, isTrue);
    expect(readOnly.controller.recentColors.first.toARGB32(), red.toARGB32());
    expect(find.byTooltip(l10n.penColor), findsOneWidget);
    await tester.tap(find.byTooltip(l10n.penColor), warnIfMissed: false);
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    readOnly.controller.setActiveColor(const Color(0xFF2E6B4F));
    expect(
      harness.repository.getSetting(editorRecentColorsKey),
      settingBefore,
    );
  });

  testWidgets('attachments sheet loads asynchronously and discards stale reloads', (
    tester,
  ) async {
    final setup = await _createAttachmentsSetup(tester);
    final pending = <Completer<List<AssetInfo>>>[];
    setup.repository.listAssetsHandler = (_) {
      final completer = Completer<List<AssetInfo>>();
      pending.add(completer);
      return completer.future;
    };
    await _pumpAttachmentsSheet(tester, controller: setup.controller);
    await _pumpUntil(tester, () => pending.length == 1);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    expect(setup.repository.listCalls, 1);

    await tester.tap(find.byKey(const ValueKey('attachment-add')));
    await tester.pump();
    await _pumpUntil(tester, () => pending.length == 2);
    pending[0].complete([_testAsset('stale')]);
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('attachment-stale')), findsNothing);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    pending[1].complete([_testAsset('fresh')]);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('attachment-fresh')), findsOneWidget);
    expect(find.byKey(const ValueKey('attachment-stale')), findsNothing);
    expect(setup.repository.listCalls, 2);
  });

  testWidgets('attachments sheet surfaces reload errors and retry keeps rows visible', (
    tester,
  ) async {
    final setup = await _createAttachmentsSetup(tester);
    final pending = <Completer<List<AssetInfo>>>[];
    setup.repository.listAssetsHandler = (_) {
      final completer = Completer<List<AssetInfo>>();
      pending.add(completer);
      return completer.future;
    };
    await _pumpAttachmentsSheet(tester, controller: setup.controller);
    final l10n = l10nOf(tester);
    await _pumpUntil(tester, () => pending.length == 1);
    pending[0].completeError(MeowoException('storage_failed', 'disk full'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.errorStorage), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, l10n.retry), findsOneWidget);

    await tester.tap(find.widgetWithText(OutlinedButton, l10n.retry));
    await tester.pump();
    await _pumpUntil(tester, () => pending.length == 2);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    pending[1].complete([_testAsset('a1')]);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('attachment-a1')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('attachment-add')));
    await tester.pump();
    await _pumpUntil(tester, () => pending.length == 3);
    pending[2].completeError(MeowoException('storage_failed', 'disk full'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('attachment-a1')), findsOneWidget);
    expect(find.text(l10n.errorStorage), findsOneWidget);
    expect(find.widgetWithText(TextButton, l10n.retry), findsOneWidget);

    await tester.tap(find.widgetWithText(TextButton, l10n.retry));
    await tester.pump();
    await _pumpUntil(tester, () => pending.length == 4);
    pending[3].complete([_testAsset('a1'), _testAsset('a2')]);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('attachment-a2')), findsOneWidget);
    expect(find.text(l10n.errorStorage), findsNothing);
  });

  testWidgets('attachments sheet add guards busy, disables actions and reloads', (
    tester,
  ) async {
    final setup = await _createAttachmentsSetup(tester);
    var listCall = 0;
    setup.repository.listAssetsHandler = (_) async {
      listCall++;
      return listCall == 1
          ? [_testAsset('a1')]
          : [_testAsset('a1'), _testAsset('a2')];
    };
    final addCompleter = Completer<void>();
    var addCalls = 0;
    await _pumpAttachmentsSheet(
      tester,
      controller: setup.controller,
      onAdd: () {
        addCalls++;
        return addCompleter.future;
      },
    );
    await _pumpUntil(tester, () => setup.repository.listCalls == 1);
    await _pumpUntil(
      tester,
      () => find.byKey(const ValueKey('attachment-a1')).evaluate().isNotEmpty,
    );

    await tester.tap(find.byKey(const ValueKey('attachment-add')));
    await tester.tap(
      find.byKey(const ValueKey('attachment-add')),
      warnIfMissed: false,
    );
    await tester.pump();
    expect(addCalls, 1);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('attachment-add')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<ListTile>(find.byKey(const ValueKey('attachment-a1')))
          .onTap,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('attachment-delete-a1')),
          )
          .onPressed,
      isNull,
    );

    addCompleter.complete();
    await tester.pump();
    await _pumpUntil(tester, () => setup.repository.listCalls == 2);
    await _pumpUntil(
      tester,
      () => find.byKey(const ValueKey('attachment-a2')).evaluate().isNotEmpty,
    );
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('attachment-add')))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('attachments sheet ignores add completion after unmount', (
    tester,
  ) async {
    final setup = await _createAttachmentsSetup(tester);
    setup.repository.listAssetsHandler = (_) async => [_testAsset('a1')];
    final addCompleter = Completer<void>();
    await _pumpAttachmentsSheet(
      tester,
      controller: setup.controller,
      onAdd: () => addCompleter.future,
    );
    await _pumpUntil(tester, () => setup.repository.listCalls == 1);
    await tester.tap(find.byKey(const ValueKey('attachment-add')));
    await tester.pump();
    await tester.pumpWidget(_localizedApp(const Scaffold(body: SizedBox())));
    await tester.pump();
    addCompleter.complete();
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 20)),
    );
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(setup.repository.listCalls, 1);
  });

  testWidgets('attachments sheet delete confirms, respects references and refreshes', (
    tester,
  ) async {
    final setup = await _createAttachmentsSetup(tester);
    final referenced = _testAsset(
      'ref',
      referenced: true,
      references: const [
        AssetReference(
          pageIndex: 0,
          type: 'attachment',
          elementId: 'element-1',
          layerId: 'layer-1',
        ),
      ],
    );
    final free = _testAsset('free');
    var listCall = 0;
    setup.repository.listAssetsHandler = (_) async {
      listCall++;
      return listCall == 1 ? [referenced, free] : [referenced];
    };
    final deleteCompleter = Completer<void>();
    setup.repository.deleteAssetHandler = (documentId, assetId) {
      expect(documentId, setup.controller.documentId);
      expect(assetId, 'free');
      return deleteCompleter.future;
    };
    await _pumpAttachmentsSheet(tester, controller: setup.controller);
    await _pumpUntil(
      tester,
      () => find.byKey(const ValueKey('attachment-free')).evaluate().isNotEmpty,
    );
    final l10n = l10nOf(tester);
    final refDelete = tester.widget<IconButton>(
      find.byKey(const ValueKey('attachment-delete-ref')),
    );
    expect(refDelete.onPressed, isNull);
    expect(find.byTooltip(l10n.attachmentDeleteBlocked), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('attachment-delete-free')));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text(free.name),
      ),
      findsOneWidget,
    );
    await tester.tap(find.widgetWithText(TextButton, l10n.cancel));
    await tester.pumpAndSettle();
    expect(find.byType(AlertDialog), findsNothing);
    expect(setup.repository.deleteCalls, 0);

    await tester.tap(find.byKey(const ValueKey('attachment-delete-free')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, l10n.delete));
    await tester.pump();
    await _pumpUntil(tester, () => setup.repository.deleteCalls == 1);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('attachment-add')))
          .onPressed,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('attachment-delete-free')),
          )
          .onPressed,
      isNull,
    );
    deleteCompleter.complete();
    await tester.pump();
    await _pumpUntil(tester, () => setup.repository.listCalls == 2);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('attachment-free')), findsNothing);
    expect(find.byKey(const ValueKey('attachment-ref')), findsOneWidget);
  });

  testWidgets('attachments sheet delete failure keeps row and re-enables actions', (
    tester,
  ) async {
    final setup = await _createAttachmentsSetup(tester);
    setup.repository.listAssetsHandler = (_) async => [_testAsset('free')];
    setup.repository.deleteAssetHandler = (_, _) async {
      throw MeowoException('asset_in_use', 'still referenced');
    };
    await _pumpAttachmentsSheet(tester, controller: setup.controller);
    await _pumpUntil(
      tester,
      () => find.byKey(const ValueKey('attachment-free')).evaluate().isNotEmpty,
    );
    final l10n = l10nOf(tester);
    await tester.tap(find.byKey(const ValueKey('attachment-delete-free')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, l10n.delete));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('attachment-free')), findsOneWidget);
    expect(find.text(l10n.errorAssetInUse), findsOneWidget);
    expect(setup.repository.listCalls, 1);
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('attachment-delete-free')),
          )
          .onPressed,
      isNotNull,
    );
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('attachment-add')))
          .onPressed,
      isNotNull,
    );
  });

  testWidgets('attachments sheet stops reload and delete when flush fails', (
    tester,
  ) async {
    final setup = await _createAttachmentsSetup(tester);
    setup.repository.listAssetsHandler = (_) async => [_testAsset('free')];
    setup.controller.addStroke(
      const [Offset(10, 10), Offset(60, 60)],
      const [1, 1],
      false,
    );
    expect(setup.controller.hasUnsavedChanges, isTrue);
    setup.repository.failSave = true;
    await _pumpAttachmentsSheet(tester, controller: setup.controller);
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    expect(setup.repository.listCalls, 0);
    expect(find.text(l10n.saveFailedBody), findsOneWidget);
    expect(find.widgetWithText(OutlinedButton, l10n.retry), findsOneWidget);

    setup.repository.failSave = false;
    await tester.tap(find.widgetWithText(OutlinedButton, l10n.retry));
    await tester.pumpAndSettle();
    expect(setup.repository.listCalls, 1);
    expect(find.byKey(const ValueKey('attachment-free')), findsOneWidget);

    setup.controller.addStroke(
      const [Offset(20, 20), Offset(70, 70)],
      const [1, 1],
      false,
    );
    expect(setup.controller.hasUnsavedChanges, isTrue);
    setup.repository.failSave = true;
    await tester.tap(find.byKey(const ValueKey('attachment-delete-free')));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, l10n.delete));
    await tester.pumpAndSettle();
    expect(setup.repository.deleteCalls, 0);
    expect(find.byKey(const ValueKey('attachment-free')), findsOneWidget);
    expect(find.text(l10n.saveFailedBody), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('attachment-delete-free')),
          )
          .onPressed,
      isNotNull,
    );
    setup.repository.failSave = false;
    await tester.runAsync(() => setup.controller.flush());
    await tester.pump();
  });

  testWidgets('attachments sheet open guards repeated taps and recovers from errors', (
    tester,
  ) async {
    final setup = await _createAttachmentsSetup(tester);
    setup.repository.listAssetsHandler = (_) async => [_testAsset('free')];
    final extractCompleter = Completer<({String path, int size, String mime})>();
    setup.repository.extractAssetHandler = (_, _, targetPath) {
      return extractCompleter.future;
    };
    await _pumpAttachmentsSheet(tester, controller: setup.controller);
    await _pumpUntil(
      tester,
      () => find.byKey(const ValueKey('attachment-free')).evaluate().isNotEmpty,
    );
    final l10n = l10nOf(tester);
    await tester.tap(find.byKey(const ValueKey('attachment-free')));
    await tester.pump();
    expect(
      tester
          .widget<ListTile>(find.byKey(const ValueKey('attachment-free')))
          .onTap,
      isNull,
    );
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('attachment-delete-free')),
          )
          .onPressed,
      isNull,
    );
    await tester.tap(
      find.byKey(const ValueKey('attachment-free')),
      warnIfMissed: false,
    );
    await tester.pump();
    await _pumpUntil(tester, () => setup.repository.extractCalls == 1);
    expect(setup.repository.extractCalls, 1);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('attachment-free')),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsOneWidget,
    );

    extractCompleter.completeError(
      MeowoException('attachment_open_failed', 'viewer failed'),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('attachment-free')), findsOneWidget);
    expect(find.text(l10n.openAttachmentFailed('viewer failed')), findsOneWidget);
    expect(
      tester
          .widget<ListTile>(find.byKey(const ValueKey('attachment-free')))
          .onTap,
      isNotNull,
    );
    expect(
      tester
          .widget<IconButton>(
            find.byKey(const ValueKey('attachment-delete-free')),
          )
          .onPressed,
      isNotNull,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('attachment-free')),
        matching: find.byType(CircularProgressIndicator),
      ),
      findsNothing,
    );
  });

  test('study localization keys exist in both ARB files', () {
    final en =
        jsonDecode(File('lib/l10n/app_en.arb').readAsStringSync())
            as Map<String, dynamic>;
    final zh =
        jsonDecode(File('lib/l10n/app_zh.arb').readAsStringSync())
            as Map<String, dynamic>;
    const keys = [
      'toolShape',
      'shapeKind',
      'shapeLine',
      'shapeArrow',
      'shapeRectangle',
      'shapeEllipse',
      'textStyle',
      'bodyTextStyle',
      'fontSize',
      'lineHeight',
      'textColor',
      'textOpacity',
      'textAlignLeft',
      'textAlignCenter',
      'textAlignRight',
      'additiveSelection',
      'arrangeSelection',
      'alignLeft',
      'alignHorizontalCenter',
      'alignRight',
      'alignTop',
      'alignVerticalCenter',
      'alignBottom',
      'distributeHorizontally',
      'distributeVertically',
      'bringToFront',
      'sendToBack',
      'pageBackground',
      'brushPresets',
      'brushPresetFine',
      'brushPresetStandard',
      'brushPresetBold',
      'brushPresetHighlighter',
      'recentColors',
    ];
    for (final key in keys) {
      expect((en[key] as String?)?.trim(), isNotEmpty, reason: 'en[$key]');
      expect((zh[key] as String?)?.trim(), isNotEmpty, reason: 'zh[$key]');
    }
    final enKeys = en.keys.where((key) => !key.startsWith('@')).toSet();
    final zhKeys = zh.keys.where((key) => !key.startsWith('@')).toSet();
    expect(zhKeys.difference(enKeys), isEmpty);
    expect(enKeys.difference(zhKeys), isEmpty);
    final placeholder = RegExp(r'\{([A-Za-z0-9_]+)\}');
    for (final key in enKeys) {
      final enPlaceholders = placeholder
          .allMatches(en[key] as String)
          .map((match) => match.group(1))
          .toSet();
      final zhPlaceholders = placeholder
          .allMatches(zh[key] as String)
          .map((match) => match.group(1))
          .toSet();
      expect(enPlaceholders, zhPlaceholders, reason: 'placeholders for $key');
    }
  });
}
