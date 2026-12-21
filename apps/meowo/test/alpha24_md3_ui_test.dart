import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/features/editor/canvas_view.dart';
import 'package:meowo/features/editor/epub_reflow_view.dart';
import 'package:meowo/features/editor/reader_scroll_view.dart';
import 'package:meowo/features/library/document_cover_cache.dart';
import 'package:meowo/l10n/l10n.dart';
import 'package:meowo/ui/theme.dart';

import 'test_helpers.dart';

void _setPhoneSurface(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  test('MD3 light and dark themes use calibrated warm-stone neutral surfaces', () {
    final light = MeowoTheme.light().colorScheme;
    final dark = MeowoTheme.dark().colorScheme;
    expect(light.surface, AppColors.lightBackground);
    expect(light.surfaceContainerLowest, const Color(0xFFFFFFFF));
    expect(light.primary, AppColors.accent);
    expect(dark.surface, AppColors.darkBackground);
    expect(dark.brightness, Brightness.dark);
  });

  testWidgets('Library renders 2-column MD3 bookshelf on phone and toggles to list view', (tester) async {
    _setPhoneSurface(tester, const Size(412, 860));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final workspace = WorkspaceController(repository: harness.repository);
    addTearDown(workspace.dispose);
    await tester.runAsync(() async {
      await workspace.initialize();
      harness.repository.createDocument(title: 'First Note', kind: DocumentKind.paged);
      harness.repository.createDocument(title: 'Second Note', kind: DocumentKind.paged);
      await workspace.refresh();
    });

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();

    // Two cards sit side-by-side in 2-column bookshelf grid on 412dp phone.
    final firstRect = tester.getRect(find.text('First Note'));
    final secondRect = tester.getRect(find.text('Second Note'));
    expect((firstRect.top - secondRect.top).abs(), lessThan(4.0));
    expect((firstRect.left - secondRect.left).abs(), greaterThan(120.0));

    // Toggle to compact list view: cards stack vertically.
    await tester.tap(find.byKey(const ValueKey('library-view-toggle')));
    await tester.pumpAndSettle();
    final firstListRect = tester.getRect(find.text('First Note'));
    final secondListRect = tester.getRect(find.text('Second Note'));
    expect((firstListRect.top - secondListRect.top).abs(), greaterThan(50.0));
  });

  testWidgets('Phone editor hides redundant single-tab bar and shows first-screen ink colors', (tester) async {
    _setPhoneSurface(tester, const Size(412, 860));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final workspace = WorkspaceController(repository: harness.repository);
    addTearDown(workspace.dispose);
    late String doc1;
    late String doc2;
    await tester.runAsync(() async {
      await workspace.initialize();
      doc1 = harness.repository
          .createDocument(title: 'Solo Note', kind: DocumentKind.paged)
          .document
          .id;
      doc2 = harness.repository
          .createDocument(title: 'Second Note', kind: DocumentKind.paged)
          .document
          .id;
      await workspace.refresh();
      await workspace.openDocument(doc1);
    });

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();

    // Single tab on phone hides redundant tab bar (title is already in EditorTopBar).
    expect(find.byKey(const ValueKey('meowo-tabs-bar')), findsNothing);
    // Quick ink color dots are visible on first screen without scrolling!
    final firstColorHex =
        AppColors.penPalette.first.toARGB32().toRadixString(16).padLeft(8, '0');
    final dotFinder = find.byKey(ValueKey('quick-color-$firstColorHex'));
    expect(dotFinder, findsOneWidget);
    expect(tester.getRect(dotFinder).right, lessThanOrEqualTo(412.0));

    // Opening a second tab restores the tab switcher bar.
    await tester.runAsync(() => workspace.openDocument(doc2));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('meowo-tabs-bar')), findsOneWidget);
  });

  testWidgets('EPUB Reflow Aa typography sheet fits 360dp narrow phone with zero overflow', (tester) async {
    _setPhoneSurface(tester, const Size(360, 760));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final epubPath = File(
      '${Directory.current.path}/../../packages/meowo_core/native/tests/fixtures/sample.epub',
    );
    if (!epubPath.existsSync()) return;
    final workspace = WorkspaceController(repository: harness.repository);
    addTearDown(workspace.dispose);
    await tester.runAsync(() async {
      await workspace.initialize();
      final imported = await harness.repository.importBook(epubPath.path);
      await workspace.refresh();
      await workspace.openDocument(imported.id);
    });

    final controller = workspace.activeTab!;
    await tester.pumpWidget(
      MaterialApp(
        theme: MeowoTheme.light(),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: EpubReflowView(
            controller: controller,
            onExitReflow: () {},
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
    await tester.pumpAndSettle();

    final aaButton = find.byKey(const ValueKey('epub-typography-button'));
    expect(aaButton, findsOneWidget);
    expect(tester.getRect(aaButton).right, lessThanOrEqualTo(360.0));

    await tester.tap(aaButton);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('epub-typography-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('epub-theme-dark')), findsOneWidget);
    expect(find.byKey(const ValueKey('epub-font-increase')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('epub-theme-dark')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('DocumentCoverCache falls back to Page 0 PNG snapshot when RGBA unavailable', (tester) async {
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final epubPath = File(
      '${Directory.current.path}/../../packages/meowo_core/native/tests/fixtures/sample.epub',
    );
    if (!epubPath.existsSync()) return;
    final imported = (await tester.runAsync(
      () => harness.repository.importBook(epubPath.path, preRenderSnapshots: true),
    ))!;
    final docs = harness.repository.listDocuments();
    final summary = docs.firstWhere((d) => d.id == imported.id);
    // Simulate a book whose native RGBA render throws (e.g. password-encrypted book).
    final coverCache = DocumentCoverCache(
      repository: _SnapshotOnlyCoverRepo(harness.repository),
    );
    addTearDown(coverCache.dispose);
    await tester.runAsync(() async {
      coverCache.ensureLoaded(summary);
      for (var i = 0; i < 40 && coverCache.peek(summary) == null; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 50));
      }
    });
    expect(coverCache.peek(summary), isNotNull);
  });

  testWidgets('CanvasView mid-zoom pinch crossing viewport width stays continuous with zero jump', (tester) async {
    _setPhoneSurface(tester, const Size(1238, 825));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final epubPath = File(
      '${Directory.current.path}/../../packages/meowo_core/native/tests/fixtures/sample.epub',
    );
    if (!epubPath.existsSync()) return;
    final workspace = WorkspaceController(repository: harness.repository);
    addTearDown(workspace.dispose);
    await tester.runAsync(() async {
      await workspace.initialize();
      final imported = await harness.repository.importBook(epubPath.path);
      await workspace.refresh();
      await workspace.openDocument(imported.id);
    });

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();
    final state = tester.state<CanvasViewState>(find.byType(CanvasView));
    expect(state.zoom, closeTo(1.0, 0.01));

    // Start an off-center 2-finger pinch (natural right-hand tablet grip) and
    // smoothly expand past the pageWidth == viewport.width threshold (~225%).
    const focusX = 820.0;
    const focusY = 420.0;
    final g1 = await tester.startGesture(const Offset(focusX - 40, focusY));
    final g2 = await tester.startGesture(const Offset(focusX + 40, focusY));
    await tester.pump();

    var prevRect = state.pagePixelRect!;
    var crossedViewportWidth = false;
    for (var step = 1; step <= 18; step++) {
      final halfSpan = 40.0 + step * 12.0; // 80 -> 512 (zooms past 3x)
      await g1.moveTo(Offset(focusX - halfSpan, focusY));
      await g2.moveTo(Offset(focusX + halfSpan, focusY));
      await tester.pump();
      final currRect = state.pagePixelRect!;
      if (prevRect.width <= 1238.0 && currRect.width > 1238.0) {
        crossedViewportWidth = true;
      }
      // Every single pinch frame must move smoothly (no sideways teleport).
      expect(
        (currRect.center.dx - prevRect.center.dx).abs(),
        lessThan(45.0),
        reason: 'Step $step jumped horizontally from ${prevRect.center.dx} to ${currRect.center.dx} (width=${currRect.width})',
      );
      prevRect = currRect;
    }
    await g1.up();
    await g2.up();
    await tester.pumpAndSettle();

    expect(crossedViewportWidth, isTrue);
    expect(state.zoom, greaterThan(2.5));
  });

  testWidgets('Continuous scroll reader supports 2-finger pinch zoom and zoom pill reset', (tester) async {
    _setPhoneSurface(tester, const Size(1000, 800));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final epubPath = File(
      '${Directory.current.path}/../../packages/meowo_core/native/tests/fixtures/sample.epub',
    );
    if (!epubPath.existsSync()) return;
    final workspace = WorkspaceController(repository: harness.repository);
    addTearDown(workspace.dispose);
    await tester.runAsync(() async {
      await workspace.initialize();
      final imported = await harness.repository.importBook(epubPath.path);
      await workspace.refresh();
      await workspace.openDocument(imported.id);
    });

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();
    final controller = workspace.activeTab!;
    controller.setReaderLayout(ReaderLayout.scroll);
    await tester.pumpAndSettle();

    final scrollFinder = find.byType(ReaderScrollView);
    expect(scrollFinder, findsOneWidget);
    final scrollState = tester.state<ReaderScrollViewState>(scrollFinder);
    expect(scrollState.scrollZoom, closeTo(1.0, 0.01));
    expect(find.byKey(const ValueKey('reader-scroll-zoom-bar')), findsNothing);

    // Pinch outward with 2 touch pointers on the continuous scroll surface.
    final center = tester.getCenter(scrollFinder);
    final g1 = await tester.startGesture(center + const Offset(-60, 0));
    final g2 = await tester.startGesture(center + const Offset(60, 0));
    await tester.pump();
    for (var i = 1; i <= 8; i++) {
      final dx = 60.0 + i * 18.0; // 120 -> 408
      await g1.moveTo(center + Offset(-dx, 0));
      await g2.moveTo(center + Offset(dx, 0));
      await tester.pump();
    }
    await g1.up();
    await g2.up();
    await tester.pumpAndSettle();

    expect(scrollState.scrollZoom, greaterThan(1.8));
    expect(find.byKey(const ValueKey('reader-scroll-zoom-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('scroll-zoom-reset')), findsOneWidget);

    // Tap '+' to zoom further and verify max zoom > 2.5 works smoothly.
    final beforePlus = scrollState.scrollZoom;
    await tester.tap(find.byKey(const ValueKey('scroll-zoom-in')));
    await tester.pumpAndSettle();
    expect(scrollState.scrollZoom, greaterThan(beforePlus));

    // Tap percentage pill to reset back to 100%.
    await tester.tap(find.byKey(const ValueKey('scroll-zoom-reset')));
    await tester.pumpAndSettle();
    expect(scrollState.scrollZoom, closeTo(1.0, 0.01));
    expect(find.byKey(const ValueKey('reader-scroll-zoom-bar')), findsNothing);

    // Staggered 2-finger pinch-out below 100% (Finger 1 moves briefly before
    // Finger 2 lands, and lifts after Finger 2): zooms smoothly down to < 65%
    // without page runaway or fling.
    final startAnchor = scrollState.debugAnchorIndex;
    final p1 = await tester.startGesture(center + const Offset(-200, 0));
    await tester.pump();
    await p1.moveBy(const Offset(0, -14)); // Finger-1 starts dragging first
    await tester.pump();
    final p2 = await tester.startGesture(center + const Offset(200, 0));
    await tester.pump();
    for (var i = 1; i <= 6; i++) {
      final dx = 200.0 - i * 18.0; // 400 -> 184 (~0.46x)
      await p1.moveTo(center + Offset(-dx, 0));
      await p2.moveTo(center + Offset(dx, 0));
      await tester.pump();
    }
    await p2.up(); // Lift Finger 2 first
    await tester.pump();
    await p1.moveBy(const Offset(0, 60)); // Stray Finger-1 tail movement ignored
    await tester.pump();
    await p1.up();
    await tester.pumpAndSettle();

    expect(scrollState.scrollZoom, lessThan(0.65));
    expect(scrollState.scrollZoom, greaterThanOrEqualTo(kReaderScrollMinZoom));
    expect(scrollState.debugAnchorIndex, startAnchor);
    expect(find.byKey(const ValueKey('reader-scroll-zoom-bar')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('scroll-zoom-reset')));
    await tester.pumpAndSettle();
    expect(scrollState.scrollZoom, closeTo(1.0, 0.01));
  });
}

class _SnapshotOnlyCoverRepo extends MeowoRepository {
  _SnapshotOnlyCoverRepo(this._inner)
      : super(core: _inner.core, libraryRoot: _inner.libraryRoot);
  final MeowoRepository _inner;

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
    throw StateError('Encrypted book uses stored raster snapshots');
  }

  @override
  PageModel getPage(String documentId, {String? pageId, int? pageIndex}) =>
      _inner.getPage(documentId, pageId: pageId, pageIndex: pageIndex);

  @override
  Future<({String path, int size, String mime})> extractAssetAsync(
    String documentId,
    String assetId,
    String targetPath,
  ) =>
      _inner.extractAssetAsync(documentId, assetId, targetPath);
}
