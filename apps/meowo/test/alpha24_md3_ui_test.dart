import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/features/editor/epub_reflow_view.dart';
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
