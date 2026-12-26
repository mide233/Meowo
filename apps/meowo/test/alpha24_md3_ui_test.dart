import 'dart:convert';
import 'dart:io';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/features/editor/canvas_view.dart';
import 'package:meowo/features/editor/editor_controller.dart';
import 'package:meowo/features/editor/epub_reflow_view.dart';
import 'package:meowo/features/editor/reader_scroll_view.dart';
import 'package:meowo/features/editor/reader_ui.dart';
import 'package:meowo/features/library/document_cover_cache.dart';
import 'package:meowo/l10n/l10n.dart';
import 'package:meowo/platform/dynamic_color.dart';
import 'package:meowo/ui/motion.dart';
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
    expect(light.primary, AppColors.accentStrong);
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

    // Portrait Library shows the unified Add (+) button and omits the redundant Import button.
    expect(find.byIcon(Icons.add), findsOneWidget);
    expect(find.byIcon(Icons.file_open_outlined), findsNothing);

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

  testWidgets('Phone editor uses unified top tab bar and shows first-screen ink colors', (tester) async {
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

    // Narrow phone (< 600dp) hides redundant outer tab bar for 1 tab.
    expect(find.byKey(const ValueKey('meowo-tabs-bar')), findsNothing);
    // Quick ink color dots are visible on first screen without scrolling!
    final firstColorHex =
        AppColors.penPalette.first.toARGB32().toRadixString(16).padLeft(8, '0');
    final dotFinder = find.byKey(ValueKey('quick-color-$firstColorHex'));
    expect(dotFinder, findsOneWidget);
    expect(tester.getRect(dotFinder).right, lessThanOrEqualTo(412.0));

    // Opening a second tab reveals the compact outer tab bar cleanly.
    await tester.runAsync(() => workspace.openDocument(doc2));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('meowo-tabs-bar')), findsOneWidget);
  });

  testWidgets('Tablet portrait (711dp) and landscape (1138dp) share single 48dp merged top bar and smooth multi-tab flight', (tester) async {
    _setPhoneSurface(tester, const Size(1138, 711));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final workspace = WorkspaceController(repository: harness.repository);
    addTearDown(workspace.dispose);
    late String noteId;
    late String outlineId;
    await tester.runAsync(() async {
      await workspace.initialize();
      noteId = harness.repository
          .createDocument(title: 'Alpha Note', kind: DocumentKind.paged)
          .document
          .id;
      outlineId = harness.repository
          .createDocument(title: 'Beta Wiki', kind: DocumentKind.outline)
          .document
          .id;
      await workspace.refresh();
      await workspace.openDocument(noteId);
      await workspace.openDocument(outlineId);
      await workspace.activeTab?.outlineController?.initialize();
    });

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();

    // Landscape: inline tabs sit inside the single 48dp top bar (not stacked above it).
    final landTabsRect = tester.getRect(find.byKey(const ValueKey('meowo-tabs-bar')));
    expect(landTabsRect.top, lessThanOrEqualTo(12.0));
    expect(landTabsRect.height, lessThanOrEqualTo(48.0));

    // Return to Home -> tabs fly cleanly without throwing and land inside Home.
    await tester.runAsync(() => workspace.showLibrary());
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byKey(const ValueKey('meowo-tabs-flight')), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('meowo-tabs-flight')), findsNothing);
    expect(find.byKey(const ValueKey('meowo-tabs-bar')), findsOneWidget);

    // Rotate to Xiaomi Pad 5 portrait (711x1138) and re-enter Note:
    // Portrait >= 600dp also uses the unified single 48dp merged top bar!
    _setPhoneSurface(tester, const Size(711, 1138));
    await tester.pumpAndSettle();
    await tester.runAsync(() => workspace.openDocument(noteId));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 60));
    expect(find.byKey(const ValueKey('meowo-tabs-flight')), findsOneWidget);
    await tester.pumpAndSettle();
    final portTabsRect = tester.getRect(find.byKey(const ValueKey('meowo-tabs-bar')));
    expect(portTabsRect.top, lessThanOrEqualTo(12.0));
    expect(portTabsRect.height, lessThanOrEqualTo(48.0));

    // Switch back to landscape with 28dp status bar and toggle Split Screen
    // on & off: status bar inset never collapses below 28dp and right split
    // pane animates smoothly without overflow.
    _setPhoneSurface(tester, const Size(1138, 711));
    tester.view.viewPadding = const FakeViewPadding(top: 28);
    tester.view.padding = const FakeViewPadding(top: 28);
    await tester.pumpAndSettle();

    await tester.tap(find.byKey(const ValueKey('tabs-split-toggle')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('meowo-split-tabs-flight')), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('meowo-split-tabs-flight')), findsNothing);
    final fullSplitRect = tester.getRect(find.byKey(const ValueKey('meowo-split-view')));
    expect(fullSplitRect.top, closeTo(76.0, 1.0));

    // Close split screen smoothly back to single merged 48dp top bar:
    // outgoing secondary document stays intact behind the veil until peak swap
    // (must NOT flash into the empty split library picker!) and tabs glide back.
    await tester.tap(find.byKey(const ValueKey('tabs-split-toggle')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('meowo-split-tabs-flight')), findsOneWidget);
    expect(find.byKey(const ValueKey('split-library-picker-pane')), findsNothing);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('meowo-split-tabs-flight')), findsNothing);
    expect(find.byKey(const ValueKey('meowo-split-view')), findsNothing);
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
      await workspace.activeTab!.loadReaderInfo();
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
    for (var i = 0; i < 60 && find.byType(CircularProgressIndicator).evaluate().isNotEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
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
      () => harness.repository.importBook(epubPath.path),
    ))!;
    // In Storage vNext, books render on-demand via native RGBA without pre-baked
    // PNG snapshots; attach a stored PNG asset as page 0's sourceAssetId via the
    // test repo wrapper to exercise DocumentCoverCache's snapshot fallback path.
    final snapshotPng = File('${harness.dir.path}/cover-snapshot.png');
    snapshotPng.writeAsBytesSync(
      base64Decode(
        'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==',
      ),
    );
    final snapshotAsset = (await tester.runAsync(
      () => harness.repository.addAssetFromFile(
        imported.id,
        snapshotPng.path,
        name: 'cover-snapshot.png',
        mime: 'image/png',
        kind: 'image',
      ),
    ))!;
    final docs = harness.repository.listDocuments();
    final summary = docs.firstWhere((d) => d.id == imported.id);
    // Simulate a book whose native RGBA render throws (e.g. password-encrypted book).
    final coverCache = DocumentCoverCache(
      repository: _SnapshotOnlyCoverRepo(
        harness.repository,
        fallbackAssetId: snapshotAsset.id,
      ),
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
      await workspace.activeTab!.loadReaderInfo();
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
      await workspace.activeTab!.loadReaderInfo();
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
    // Zoom pill is visible while reader chrome is open (even at 100%) and
    // carries the document details button.
    expect(find.byKey(const ValueKey('reader-scroll-zoom-bar')), findsOneWidget);
    expect(find.byKey(const ValueKey('reader-zoom-doc-details-button')), findsOneWidget);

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
    expect(find.byKey(const ValueKey('reader-scroll-zoom-bar')), findsOneWidget);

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

  testWidgets('Vigorous back-to-back scroll zoom right after opening deep page never flies to other pages', (tester) async {
    _setPhoneSurface(tester, const Size(1238, 825));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final workspace = WorkspaceController(repository: harness.repository);
    addTearDown(workspace.dispose);
    await tester.runAsync(() async {
      await workspace.initialize();
      final pdfFile = File('${harness.dir.path}/many_30p.pdf');
      _writeManyPageTestPdf(pdfFile, 30);
      final imported = await harness.repository.importBook(pdfFile.path);
      await workspace.refresh();
      await workspace.openDocument(imported.id);
      await workspace.activeTab!.goToPage(19); // Page 20/30
    });

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pump();
    final controller = workspace.activeTab!;
    controller.setReaderLayout(ReaderLayout.scroll);
    // Deliberately pump only ONE frame (freshly loaded, adjacent pages unloaded).
    await tester.pump();

    final scrollFinder = find.byType(ReaderScrollView);
    expect(scrollFinder, findsOneWidget);
    final scrollState = tester.state<ReaderScrollViewState>(scrollFinder);
    final center = tester.getCenter(scrollFinder);

    // 6 aggressive pinch cycles: 1.0 -> 0.4 -> 3.5 -> 0.45 -> 3.0 -> 0.4 -> 3.2
    // with simultaneous vertical drift and minimal inter-pinch delay.
    final cycles = <(double startHalf, double endHalf, double driftY)>[
      (220, 75, 160),   // vigorous zoom OUT to ~0.4x with downward drift
      (60, 260, -140),  // vigorous zoom IN to ~3.0x with upward drift
      (240, 70, 180),   // vigorous zoom OUT to ~0.4x
      (65, 250, -150),  // vigorous zoom IN to ~3.0x
      (220, 80, 120),   // zoom OUT
      (70, 240, -120),  // zoom IN
    ];
    for (final (startHalf, endHalf, driftY) in cycles) {
      final g1 = await tester.startGesture(center + Offset(-startHalf, 0));
      final g2 = await tester.startGesture(center + Offset(startHalf, 0));
      await tester.pump();
      for (var s = 1; s <= 5; s++) {
        final t = s / 5.0;
        final half = startHalf + (endHalf - startHalf) * t;
        final dy = driftY * t;
        await g1.moveTo(center + Offset(-half, dy));
        await g2.moveTo(center + Offset(half, dy));
        await tester.pump();
      }
      await g1.up();
      await g2.up();
      await tester.pump(); // Only 1 frame before next vigorous pinch!
      expect(
        (scrollState.debugAnchorIndex - 19).abs(),
        lessThanOrEqualTo(1),
        reason: 'Anchor flew to page ${scrollState.debugAnchorIndex + 1} (expected ~20)',
      );
    }

    await tester.pumpAndSettle();
    expect((scrollState.debugAnchorIndex - 19).abs(), lessThanOrEqualTo(1));
  });

  testWidgets('Continuous scroll renders high-DPI zoom tile at 400% and evicts on reset', (tester) async {
    _setPhoneSurface(tester, const Size(1000, 800));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final workspace = WorkspaceController(repository: harness.repository);
    addTearDown(workspace.dispose);
    await tester.runAsync(() async {
      await workspace.initialize();
      final pdfFile = File('${harness.dir.path}/sharp_scroll.pdf');
      _writeManyPageTestPdf(pdfFile, 2);
      final imported = await harness.repository.importBook(pdfFile.path);
      await workspace.refresh();
      await workspace.openDocument(imported.id);
      await workspace.activeTab!.loadReaderInfo();
    });

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();
    final controller = workspace.activeTab!;
    controller.setReaderLayout(ReaderLayout.scroll);
    await tester.pumpAndSettle();

    final scrollState =
        tester.state<ReaderScrollViewState>(find.byType(ReaderScrollView));
    final pageId = controller.pages.first.id;
    expect(controller.readerZoomTileForPage(pageId), isNull);

    scrollState.setScrollZoom(4.0);
    await tester.pump();
    // Advance fake test clock past the 80ms scroll-zoom-tile debounce timer.
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 30 && controller.readerZoomTileForPage(pageId) == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump();
    }

    final sharpTile = controller.readerZoomTileForPage(pageId);
    expect(sharpTile, isNotNull);
    expect(sharpTile!.scale, greaterThan(4.0));

    // Resetting back to 100% evicts the high-DPI zoom tile cleanly.
    scrollState.resetZoom();
    await tester.pumpAndSettle();
    expect(controller.readerZoomTileForPage(pageId), isNull);
  });

  testWidgets('Paged/Edit zoom-out evicting zoom tile inside LayoutBuilder never throws or freezes EditorScreen', (tester) async {
    tester.view.physicalSize = const Size(3095, 2062);
    tester.view.devicePixelRatio = 2.5;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final workspace = WorkspaceController(repository: harness.repository);
    addTearDown(workspace.dispose);
    await tester.runAsync(() async {
      await workspace.initialize();
      final pdfFile = File('${harness.dir.path}/freeze_repro.pdf');
      _writeManyPageTestPdf(pdfFile, 2);
      final imported = await harness.repository.importBook(pdfFile.path);
      await workspace.refresh();
      await workspace.openDocument(imported.id);
      await workspace.activeTab!.loadReaderInfo();
    });

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();
    final controller = workspace.activeTab!;
    controller.setReaderMode(false);
    controller.setTool(EditorTool.hand);
    await tester.pumpAndSettle();

    final canvasState =
        tester.state<CanvasViewState>(find.byType(CanvasView));
    // Zoom in to 3.0x so a high-DPI zoom tile is created.
    canvasState.zoomBy(3.0);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    for (var i = 0; i < 30 && controller.currentZoomTile == null; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 40)));
      await tester.pump(const Duration(milliseconds: 80));
    }
    expect(controller.currentZoomTile, isNotNull);

    // Zoom back out through 1.66x and 1.0x (previously triggered synchronous
    // _notify() inside CanvasView's LayoutBuilder, freezing EditorScreen in release).
    canvasState.zoomBy(1.66 / 3.0);
    await tester.pump();
    expect(tester.takeException(), isNull);
    canvasState.resetToFit();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(tester.takeException(), isNull);
    expect(controller.currentZoomTile, isNull);

    // Verify EditorScreen remains 100% live and rebuilds on tool & UI changes.
    controller.setTool(EditorTool.pen);
    await tester.pumpAndSettle();
    final firstColorHex =
        AppColors.penPalette.first.toARGB32().toRadixString(16).padLeft(8, '0');
    expect(find.byKey(ValueKey('quick-color-$firstColorHex')), findsOneWidget);
  });

  testWidgets('Material You Monet dynamic palette drives light/dark schemes and live MeowoApp theme', (tester) async {
    const glacialPalette = DynamicPalette(
      accent1: Color(0xFF2B6CB0),
      accent2: Color(0xFF4A607A),
      accent3: Color(0xFF7B5EA7),
    );
    final lightScheme = MeowoTheme.light(dynamicPalette: glacialPalette).colorScheme;
    final darkScheme = MeowoTheme.dark(dynamicPalette: glacialPalette).colorScheme;
    expect(lightScheme.primary, isNot(AppColors.accent));
    expect(lightScheme.surfaceContainerLowest, const Color(0xFFFFFFFF));
    expect(darkScheme.primary, isNot(const Color(0xFFE9B380)));
    expect(darkScheme.brightness, Brightness.dark);

    _setPhoneSurface(tester, const Size(1100, 760));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final workspace = WorkspaceController(repository: harness.repository);
    addTearDown(workspace.dispose);
    await tester.runAsync(() => workspace.initialize());

    await tester.pumpWidget(
      MeowoApp(
        workspace: workspace,
        dynamicPaletteOverride: glacialPalette,
      ),
    );
    await tester.pumpAndSettle();

    final scaffoldContext = tester.element(find.byType(Scaffold).first);
    final appliedPrimary = Theme.of(scaffoldContext).colorScheme.primary;
    expect(appliedPrimary, equals(lightScheme.primary));
  });

  testWidgets('Wide tablet renders centered floating MD3 dock while narrow phone keeps edge-to-edge bar', (tester) async {
    _setPhoneSurface(tester, const Size(1100, 760));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final workspace = WorkspaceController(repository: harness.repository);
    addTearDown(workspace.dispose);
    late String docId;
    await tester.runAsync(() async {
      await workspace.initialize();
      docId = harness.repository
          .createDocument(title: 'Dock Note', kind: DocumentKind.paged)
          .document
          .id;
      await workspace.refresh();
      await workspace.openDocument(docId);
    });

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('editor-floating-dock')), findsOneWidget);

    // Narrow phone switches cleanly to full-width compact bar without floating dock.
    tester.view.physicalSize = const Size(412, 860);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('editor-floating-dock')), findsNothing);
  });

  testWidgets('Locked active layer shows one-tap Unlock SnackBar action that unlocks immediately', (tester) async {
    _setPhoneSurface(tester, const Size(1000, 760));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final workspace = WorkspaceController(repository: harness.repository);
    addTearDown(workspace.dispose);
    await tester.runAsync(() async {
      await workspace.initialize();
      final created = harness.repository.createDocument(
        title: 'Lock Unlock Note',
        kind: DocumentKind.paged,
      );
      await workspace.refresh();
      await workspace.openDocument(created.document.id);
    });

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();
    final controller = workspace.activeTab!;
    final activeLayerId = controller.activeLayerId!;
    controller.setLayerLocked(activeLayerId, true);
    await tester.pumpAndSettle();
    expect(controller.activeLayer!.locked, isTrue);

    // Attempting to add a text box on a locked layer emits layer_locked notice.
    controller.addTextBox('Blocked note', center: Offset.zero, infinite: false);
    await tester.pumpAndSettle();

    final unlockAction = find.byKey(const ValueKey('notice-unlock-layer'));
    expect(unlockAction, findsOneWidget);
    await tester.tap(unlockAction);
    await tester.pumpAndSettle();
    expect(controller.activeLayer!.locked, isFalse);

    // Draw a stroke on the unlocked layer, then lock it and verify:
    // 1) Pen drag immediately shows the locked notice WITHOUT needing an extra rebuild;
    // 2) Repeated pen drags keep the notice visible without flicker-hiding it;
    // 3) Select tap on the locked stroke ALSO triggers the locked notice & unlocks that layer.
    controller.addStroke(
      const [Offset(120, 140), Offset(220, 140)],
      const [0.8, 0.8],
      false,
    );
    await tester.pumpAndSettle();
    controller.setLayerLocked(activeLayerId, true);
    controller.setTool(EditorTool.pen);
    await tester.pumpAndSettle();

    final canvasCenter = tester.getCenter(find.byKey(const ValueKey('meowo-canvas')));
    final g1 = await tester.startGesture(canvasCenter, kind: PointerDeviceKind.stylus);
    await g1.moveBy(const Offset(30, 10));
    await g1.up();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('notice-unlock-layer')), findsOneWidget);

    // Repeated attempt on locked layer must NOT hide the active SnackBar.
    final g2 = await tester.startGesture(canvasCenter, kind: PointerDeviceKind.stylus);
    await g2.moveBy(const Offset(20, 15));
    await g2.up();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.byKey(const ValueKey('notice-unlock-layer')), findsOneWidget);

    // Dismiss snack, switch to a second unlocked layer, then try selecting the
    // stroke on the locked first layer -> notice appears and unlocks first layer.
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    controller.addLayer();
    await tester.pumpAndSettle();
    expect(controller.activeLayer!.id, isNot(activeLayerId));
    expect(controller.activeLayer!.locked, isFalse);

    controller.selectAt(const Offset(170, 140));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(const ValueKey('notice-unlock-layer')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('notice-unlock-layer')));
    await tester.pumpAndSettle();
    expect(controller.page!.layerById(activeLayerId)!.locked, isFalse);
  });

  testWidgets('Reader progress scrubber shows floating live page preview pill while dragging', (tester) async {
    _setPhoneSurface(tester, const Size(1000, 760));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final workspace = WorkspaceController(repository: harness.repository);
    addTearDown(workspace.dispose);
    await tester.runAsync(() async {
      await workspace.initialize();
      final pdfFile = File('${harness.dir.path}/scrub_10p.pdf');
      _writeManyPageTestPdf(pdfFile, 10);
      final imported = await harness.repository.importBook(pdfFile.path);
      await workspace.refresh();
      await workspace.openDocument(imported.id);
      await workspace.activeTab!.loadReaderInfo();
    });

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reader-scrub-preview-pill')), findsNothing);

    final scrubber = find.byKey(const ValueKey('reader-page-scrubber'));
    expect(scrubber, findsOneWidget);
    final rect = tester.getRect(scrubber);
    final gesture = await tester.startGesture(Offset(rect.left + 16, rect.center.dy));
    await tester.pump();
    await gesture.moveTo(Offset(rect.left + rect.width * 0.65, rect.center.dy));
    await tester.pump();
    for (var i = 0; i < 20; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pump();
      if (find
          .descendant(
            of: find.byKey(const ValueKey('reader-scrub-preview-pill')),
            matching: find.byType(RawImage),
          )
          .evaluate()
          .isNotEmpty) {
        break;
      }
    }

    expect(find.byKey(const ValueKey('reader-scrub-preview-pill')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('reader-scrub-preview-pill')),
        matching: find.byType(RawImage),
      ),
      findsOneWidget,
    );

    await gesture.up();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reader-scrub-preview-pill')), findsNothing);
    expect(workspace.activeTab!.pageIndex, greaterThan(3));
  });

  testWidgets('Wide tablet library shows Hero Spotlight card with zero duplicate titles and Editor supports Focus Zen mode', (tester) async {
    _setPhoneSurface(tester, const Size(1200, 820));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final workspace = WorkspaceController(repository: harness.repository);
    addTearDown(workspace.dispose);
    late String doc1;
    await tester.runAsync(() async {
      await workspace.initialize();
      harness.repository.createDocument(title: 'Archive Note', kind: DocumentKind.paged);
      doc1 = harness.repository
          .createDocument(title: 'Active Studio Book', kind: DocumentKind.paged)
          .document
          .id;
      await workspace.refresh();
    });

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();

    // Both documents render cleanly in the calm, uniform bookshelf grid.
    expect(find.text('Active Studio Book'), findsOneWidget);
    expect(find.text('Archive Note'), findsOneWidget);

    // Open the hero document and verify Focus/Zen Mode via the decluttered menu.
    await tester.runAsync(() => workspace.openDocument(doc1));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('editor-floating-dock')), findsOneWidget);
    await tester.tap(find.byTooltip('Export'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('editor-focus-toggle')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('editor-focus-toggle')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('editor-focus-exit')), findsOneWidget);
    expect(find.byTooltip('Exit focus mode'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('editor-focus-exit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('editor-focus-exit')), findsNothing);
  });

  testWidgets('MeowoPressScale and MeowoMotion honor disableAnimations and disabled state', (tester) async {
    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(disableAnimations: true),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: MeowoPressScale(
            enabled: true,
            child: SizedBox(width: 80, height: 44),
          ),
        ),
      ),
    );
    expect(find.byType(AnimatedScale), findsNothing);

    await tester.pumpWidget(
      const MediaQuery(
        data: MediaQueryData(disableAnimations: false),
        child: Directionality(
          textDirection: TextDirection.ltr,
          child: MeowoPressScale(
            enabled: false,
            child: SizedBox(width: 80, height: 44),
          ),
        ),
      ),
    );
    expect(find.byType(AnimatedScale), findsNothing);
  });

  testWidgets('Library supports 1-tap favorite star, folder chip navigation, breadcrumbs and localized single appTitle', (tester) async {
    _setPhoneSurface(tester, const Size(1200, 820));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final workspace = WorkspaceController(repository: harness.repository);
    addTearDown(workspace.dispose);
    late String docId;
    late String folderId;
    await tester.runAsync(() async {
      await workspace.initialize();
      final folder = harness.repository.createFolder('Research');
      folderId = folder.id;
      docId = harness.repository
          .createDocument(title: 'Paper Note', kind: DocumentKind.paged)
          .document
          .id;
      harness.repository.moveDocument(docId, folderId);
      harness.repository.createDocument(title: 'Other Note', kind: DocumentKind.paged);
      await workspace.setLocale('zh');
      await workspace.refresh();
    });

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();

    // Chinese locale displays ONLY '喵记' (not '喵记 Meowo').
    expect(find.text('喵记'), findsOneWidget);
    expect(find.text('喵记 Meowo'), findsNothing);

    // 1-tap favorite star toggles favorite state and updates live workspace count.
    expect(workspace.favoriteDocumentCount, 0);
    await tester.tap(find.byKey(ValueKey('doc-favorite-$docId')));
    await tester.pumpAndSettle();
    expect(workspace.favoriteDocumentCount, 1);

    // Tapping folder chip jumps directly into the folder and reveals breadcrumb bar.
    await tester.tap(find.byKey(ValueKey('doc-folder-chip-$docId')));
    await tester.pumpAndSettle();
    expect(workspace.selectedFolderId, folderId);
    expect(find.byKey(const ValueKey('folder-header-bar')), findsOneWidget);
    // Sidebar has no subtitle under main title.
    expect(find.text('Local-first notes & reader'), findsNothing);
    expect(find.text('本地优先笔记与阅读'), findsNothing);
  });

  testWidgets('Portrait tablet library navigates folders cleanly via Navigation Drawer without duplicate chip strip', (tester) async {
    _setPhoneSurface(tester, const Size(825, 1238));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final workspace = WorkspaceController(repository: harness.repository);
    addTearDown(workspace.dispose);
    late String folderId;
    await tester.runAsync(() async {
      await workspace.initialize();
      folderId = harness.repository.createFolder('Lectures').id;
      final doc = harness.repository
          .createDocument(title: 'Week 1', kind: DocumentKind.paged)
          .document;
      harness.repository.moveDocument(doc.id, folderId);
      await workspace.refresh();
    });

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();

    // Portrait uses the FlClash adaptive Locations & Folders sheet via the
    // single heading dropdown trigger without duplicate top-right folder button.
    expect(find.byType(Drawer), findsNothing);
    expect(find.byKey(const ValueKey('library-locations-sheet-btn')), findsNothing);
    expect(find.byKey(const ValueKey('library-heading-selector')), findsOneWidget);
    expect(find.byKey(ValueKey('narrow-folder-chip-$folderId')), findsNothing);

    // Open locations sheet via heading selector and tap the folder to enter it cleanly.
    await tester.tap(find.byKey(const ValueKey('library-heading-selector')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('library-sheet-new-folder')), findsOneWidget);
    await tester.tap(
      find.descendant(of: find.byType(Dialog), matching: find.text('Lectures')),
    );
    await tester.pumpAndSettle();
    expect(workspace.selectedFolderId, folderId);
    expect(find.byKey(const ValueKey('folder-header-bar')), findsOneWidget);
  });

  testWidgets('Save indicator hides at rest without cloud icon and PagePickerSheet toggles Grid/List', (tester) async {
    _setPhoneSurface(tester, const Size(1238, 825));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final workspace = WorkspaceController(repository: harness.repository);
    addTearDown(workspace.dispose);
    await tester.runAsync(() async {
      await workspace.initialize();
      final doc = harness.repository
          .createDocument(title: 'Studio Note', kind: DocumentKind.paged)
          .document;
      await workspace.openDocument(doc.id);
      workspace.activeTab!.addPageAfterCurrent();
      await workspace.activeTab!.flush();
    });

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();

    // Save indicator is hidden when saved and never uses a cloud sync icon.
    expect(find.byIcon(Icons.cloud_done_outlined), findsNothing);
    expect(find.byKey(const ValueKey('save-idle')), findsOneWidget);
    expect(find.byKey(const ValueKey('save-saved')), findsNothing);

    // On wide screens (>= 1040dp), the left Pages/Outline sidebar opens by
    // default in Annotate mode; toggle from Grid to Rectangular List view.
    final sheet = find.byKey(const ValueKey('page-picker-sheet'));
    expect(find.descendant(of: sheet, matching: find.byType(GridView)), findsOneWidget);
    expect(find.byKey(const ValueKey('page-picker-view-toggle')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('page-picker-view-toggle')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: sheet, matching: find.byType(ListView)), findsOneWidget);
    expect(find.descendant(of: sheet, matching: find.byType(GridView)), findsNothing);

    // Toggle back to Grid view cleanly.
    await tester.tap(find.byKey(const ValueKey('page-picker-view-toggle')));
    await tester.pumpAndSettle();
    expect(find.descendant(of: sheet, matching: find.byType(GridView)), findsOneWidget);
  });

  testWidgets('Book Reader places Annotate in top bar and unifies Outline & Pages in left-docked side sheet', (tester) async {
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
      await workspace.activeTab!.loadReaderInfo();
    });

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();

    // Annotate button sits in ReaderTopChrome (same top-right slot as Reading Mode).
    expect(
      find.descendant(
        of: find.byType(ReaderTopChrome),
        matching: find.byKey(const ValueKey('reader-annotate')),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: find.byType(ReaderBottomChrome),
        matching: find.byKey(const ValueKey('reader-annotate')),
      ),
      findsNothing,
    );

    // Tapping the sidebar toggle opens the left-docked unified navigator on
    // its remembered tab (default Pages); switching to Outline persists it.
    await tester.tap(find.byKey(const ValueKey('reader-outline')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('nav-tab-pages')), findsOneWidget);
    expect(find.byKey(const ValueKey('nav-tab-outline')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('nav-tab-outline')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('outline-sheet')), findsOneWidget);
    // Panel is docked to the left edge (left == 0, width < half screen).
    final rect = tester.getRect(find.byKey(const ValueKey('outline-sheet')));
    expect(rect.left, closeTo(0.0, 2.0));
    expect(rect.width, lessThan(500.0));

    // Re-opening after closing remembers the Outline tab!
    await tester.tap(find.byKey(const ValueKey('reader-outline')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('outline-sheet')), findsNothing);
    await tester.tap(find.byKey(const ValueKey('reader-outline')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('outline-sheet')), findsOneWidget);

    // Switching to Pages tab inside the same left panel reveals PagePickerSheet,
    // and tapping a page navigates while keeping the docked sidebar open so
    // navigation and reading coexist cleanly side-by-side.
    await tester.tap(find.byKey(const ValueKey('nav-tab-pages')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-picker-sheet')), findsOneWidget);
    expect(find.byKey(const ValueKey('page-picker-view-toggle')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('page-picker-close')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('page-picker-sheet')), findsNothing);
  });

  testWidgets('buildSystemUiRegion disables contrast scrims and aligns icon brightness', (tester) async {
    for (final brightness in Brightness.values) {
      final theme = brightness == Brightness.dark
          ? MeowoTheme.dark()
          : MeowoTheme.light();
      await tester.pumpWidget(
        MaterialApp(
          theme: theme,
          themeAnimationDuration: Duration.zero,
          builder: buildSystemUiRegion,
          home: const SizedBox.shrink(),
        ),
      );
      final region = tester.widget<AnnotatedRegion<SystemUiOverlayStyle>>(
        find.byType(AnnotatedRegion<SystemUiOverlayStyle>).last,
      );
      final style = region.value;
      final expectedIconBrightness = brightness == Brightness.dark
          ? Brightness.light
          : Brightness.dark;
      expect(style.statusBarColor, Colors.transparent);
      expect(style.systemNavigationBarColor, Colors.transparent);
      expect(style.systemNavigationBarDividerColor, Colors.transparent);
      expect(style.systemStatusBarContrastEnforced, isFalse);
      expect(style.systemNavigationBarContrastEnforced, isFalse);
      expect(style.statusBarIconBrightness, expectedIconBrightness);
      expect(style.systemNavigationBarIconBrightness, expectedIconBrightness);
      expect(style.statusBarBrightness, brightness);
    }
  });

  testWidgets('Tablet landscape immerses status bar behind tab bar and keeps tab pill compact', (tester) async {
    tester.view.physicalSize = const Size(1138, 711);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(
      top: 28,
      bottom: 16,
      left: 0,
      right: 0,
    );
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
      tester.view.resetPadding();
    });

    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final workspace = WorkspaceController(repository: harness.repository);
    addTearDown(workspace.dispose);
    late String docId;
    await tester.runAsync(() async {
      await workspace.initialize();
      docId = harness.repository
          .createDocument(title: 'Tablet Tab', kind: DocumentKind.paged)
          .document
          .id;
      await workspace.refresh();
      await workspace.openDocument(docId);
    });

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();

    // Editor inline tab bar: compact pill height (<= 38dp, not bloated to 48dp).
    final editorTabPill = find.ancestor(
      of: find.text('Tablet Tab'),
      matching: find.byType(AnimatedContainer),
    );
    expect(editorTabPill, findsOneWidget);
    expect(tester.getRect(editorTabPill).height, lessThanOrEqualTo(38.0));

    final editorCloseBtn = find.descendant(
      of: editorTabPill,
      matching: find.byType(IconButton),
    );
    expect(editorCloseBtn, findsOneWidget);
    expect(tester.getRect(editorCloseBtn).width, lessThanOrEqualTo(34.0));
    expect(tester.getRect(editorCloseBtn).height, lessThanOrEqualTo(34.0));

    // Return to Library with the tab kept open: tab bar starts at y == 0
    // (behind the 28dp status bar) with total height 28 + 48 == 76dp.
    await tester.runAsync(() => workspace.showLibrary());
    await tester.pumpAndSettle();

    final libraryTabsBar = find.byKey(const ValueKey('meowo-tabs-bar'));
    expect(libraryTabsBar, findsOneWidget);
    final barRect = tester.getRect(libraryTabsBar);
    expect(barRect.top, 0.0);
    expect(barRect.height, closeTo(76.0, 0.5));

    final libTabPill = find.ancestor(
      of: find.text('Tablet Tab'),
      matching: find.byType(AnimatedContainer),
    );
    expect(libTabPill, findsOneWidget);
    expect(tester.getRect(libTabPill).height, lessThanOrEqualTo(38.0));
  });

  testWidgets('Batch 5 (SHELL-04, SHELL-05, SHELL-09, LIB-07, LIB-08): wide Hero Spotlight, Root folder filter, landscape global search scope, Memo sidebar dedup, and split menu in tabs bar', (tester) async {
    _setPhoneSurface(tester, const Size(1280, 800));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final workspace = WorkspaceController(repository: harness.repository);
    addTearDown(workspace.dispose);
    late String folderId;
    late String rootDocId;
    late String folderDocId;
    await tester.runAsync(() async {
      await workspace.initialize();
      folderId = harness.repository.createFolder('Projects').id;
      rootDocId = harness.repository
          .createDocument(title: 'Root Unfiled Note', kind: DocumentKind.paged)
          .document
          .id;
      folderDocId = harness.repository
          .createDocument(title: 'Inside Folder Note', kind: DocumentKind.paged)
          .document
          .id;
      harness.repository.moveDocument(folderDocId, folderId);
      await workspace.refresh();
    });

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();

    // LIB-08: Wide Library root view shows Hero Spotlight for top doc!
    expect(find.byKey(const ValueKey('library-hero-spotlight')), findsOneWidget);

    // LIB-07: Root folder filter under Folders shows only documents not in any folder!
    expect(find.byKey(const ValueKey('library-root-folder-tile')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('library-root-folder-tile')));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 80)));
    await tester.pumpAndSettle();
    expect(workspace.filter, LibraryFilter.uncategorized);
    expect(workspace.documents.map((d) => d.id), [rootDocId]);

    // SHELL-05: Typing a search query in landscape shows the This Tab / All scope toggle!
    await tester.runAsync(() => workspace.setFilter(LibraryFilter.all));
    await tester.pumpAndSettle();
    await tester.runAsync(() => workspace.setQuery('Root'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-scope-tab')), findsOneWidget);
    expect(find.byKey(const ValueKey('search-scope-all')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('search-scope-all')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('home-wide-global-search-bar')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('search-scope-tab')));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
    await tester.pumpAndSettle();
    await tester.runAsync(() => workspace.setQuery(''));
    await tester.pumpAndSettle();

    // SHELL-04: Landscape Memo hides duplicate All/Pinned segmented control next to search bar.
    workspace.setHomeSection(HomeSection.memo);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('search-scope-tab')), findsNothing);

    // SHELL-09: Split screen menu lives in top tabs bar (not 14dp divider), and double-tap animates back to 0.5!
    await tester.runAsync(() async {
      await workspace.openDocument(rootDocId);
      await workspace.openDocument(folderDocId);
      await workspace.toggleSplitScreen(notesSuffix: 'Notes');
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('tabs-split-menu')), findsOneWidget);
    expect(find.byKey(const ValueKey('split-divider-menu')), findsNothing);
    workspace.setSplitRatio(0.35);
    await tester.pump();
    final divider = find.byKey(const ValueKey('split-screen-divider'));
    await tester.tap(divider);
    await tester.pump(const Duration(milliseconds: 50));
    await tester.tap(divider);
    await tester.pumpAndSettle();
    expect(workspace.splitRatio, closeTo(0.5, 0.01));
  });

  testWidgets('Split Screen -> Home keeps split layout stable without vertical jump and flies tab strip horizontally', (tester) async {
    _setPhoneSurface(tester, const Size(1138, 711));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async {
      harness.repository.dispose();
      await harness.dispose();
    });
    final workspace = WorkspaceController(repository: harness.repository);
    addTearDown(workspace.dispose);
    late String docAId;
    late String docBId;
    await tester.runAsync(() async {
      await workspace.initialize();
      await workspace.createDocument(title: 'Split A', kind: DocumentKind.paged);
      docAId = workspace.activeTab!.documentId;
      await workspace.createDocument(title: 'Split B', kind: DocumentKind.paged);
      docBId = workspace.activeTab!.documentId;
      await workspace.showLibrary();
    });

    await tester.pumpWidget(MeowoApp(workspace: workspace));
    await tester.pumpAndSettle();

    // Case 1: 1-doc + Split Library Picker -> Home (must keep picker pane intact
    // during fade-out instead of snapping to full-width single-pane editor!).
    await tester.runAsync(() async {
      await workspace.closeTab(workspace.tabs.last);
      await workspace.openDocument(docAId);
      await workspace.toggleSplitScreen(notesSuffix: 'Notes');
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('meowo-split-view')), findsOneWidget);
    expect(find.byKey(const ValueKey('split-library-picker-pane')), findsOneWidget);
    final splitTopBefore = tester.getRect(find.byKey(const ValueKey('meowo-split-view'))).top;
    expect(splitTopBefore, closeTo(48.0, 0.5));

    // Trigger Split Screen -> Home!
    await tester.runAsync(workspace.showLibrary);
    await tester.pump();
    // Frame 0: split view MUST NOT jump up by 48dp, picker pane stays intact,
    // and flying tab strip is active.
    expect(find.byKey(const ValueKey('meowo-split-view')), findsOneWidget);
    expect(find.byKey(const ValueKey('split-library-picker-pane')), findsOneWidget);
    expect(
      tester.getRect(find.byKey(const ValueKey('meowo-split-view'))).top,
      closeTo(splitTopBefore, 0.5),
    );
    expect(find.byKey(const ValueKey('meowo-tabs-flight')), findsOneWidget);
    final flightTopStart =
        tester.getRect(find.byKey(const ValueKey('meowo-tabs-flight'))).top;
    final flightLeftStart =
        tester.getRect(find.byKey(const ValueKey('meowo-tabs-flight'))).left;

    // Mid-transition: first pump starts the post-frame ticker, next advances
    // 110ms into the 215ms reverse flight; tab strip glides rightward on exact same Y!
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 110));
    expect(find.byKey(const ValueKey('meowo-tabs-flight')), findsOneWidget);
    final flightRectMid =
        tester.getRect(find.byKey(const ValueKey('meowo-tabs-flight')));
    expect(flightRectMid.top, closeTo(flightTopStart, 0.5));
    expect(flightRectMid.left, greaterThan(flightLeftStart + 100.0));

    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('meowo-split-view')), findsNothing);
    expect(find.byKey(const ValueKey('meowo-tabs-flight')), findsNothing);
    expect(workspace.activeTab, isNull);

    // Case 2: 2-doc Split Screen -> Home.
    await tester.runAsync(() async {
      await workspace.openDocument(docAId);
      await workspace.openDocument(docBId);
      await workspace.toggleSplitScreen(notesSuffix: 'Notes');
    });
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('meowo-split-view')), findsOneWidget);
    final twoDocTopBefore =
        tester.getRect(find.byKey(const ValueKey('meowo-split-view'))).top;

    await tester.runAsync(workspace.showLibrary);
    await tester.pump();
    expect(find.byKey(const ValueKey('meowo-split-view')), findsOneWidget);
    expect(
      tester.getRect(find.byKey(const ValueKey('meowo-split-view'))).top,
      closeTo(twoDocTopBefore, 0.5),
    );
    expect(find.byKey(const ValueKey('meowo-tabs-flight')), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('meowo-split-view')), findsNothing);
    expect(find.byKey(const ValueKey('meowo-tabs-flight')), findsNothing);
    expect(tester.takeException(), isNull);
  });
}

class _SnapshotOnlyCoverRepo extends MeowoRepository {
  _SnapshotOnlyCoverRepo(this._inner, {required this.fallbackAssetId})
      : super(core: _inner.core, libraryRoot: _inner.libraryRoot);
  final MeowoRepository _inner;
  final String fallbackAssetId;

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
      _inner
          .getPage(documentId, pageId: pageId, pageIndex: pageIndex)
          .copyWith(sourceAssetId: fallbackAssetId);

  @override
  Future<({String path, int size, String mime})> extractAssetAsync(
    String documentId,
    String assetId,
    String targetPath,
  ) =>
      _inner.extractAssetAsync(documentId, assetId, targetPath);
}

void _writeManyPageTestPdf(File file, int pageCount) {
  final objects = <String>[
    '1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n',
    '2 0 obj\n<< /Type /Pages /Count $pageCount /Kids [${[for (var i = 0; i < pageCount; i++) '${3 + i} 0 R'].join(' ')}] >>\nendobj\n',
    for (var i = 0; i < pageCount; i++)
      '${3 + i} 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] >>\nendobj\n',
  ];
  final buffer = StringBuffer('%PDF-1.4\n');
  final offsets = <int>[0];
  for (final obj in objects) {
    offsets.add(buffer.length);
    buffer.write(obj);
  }
  final xref = buffer.length;
  buffer.writeln('xref');
  buffer.writeln('0 ${objects.length + 1}');
  buffer.writeln('0000000000 65535 f ');
  for (var i = 1; i < offsets.length; i++) {
    buffer.writeln('${offsets[i].toString().padLeft(10, '0')} 00000 n ');
  }
  buffer.writeln('trailer');
  buffer.writeln('<< /Size ${objects.length + 1} /Root 1 0 R >>');
  buffer.writeln('startxref');
  buffer.writeln('$xref');
  buffer.writeln('%%EOF');
  file.writeAsStringSync(buffer.toString());
}
