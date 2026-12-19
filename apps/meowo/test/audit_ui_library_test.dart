import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';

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

void main() {
  testWidgets('library search field stays in sync after returning from editor', (tester) async {
    _setSurface(tester, const Size(1280, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    await tester.runAsync(() async {
      for (final title in ['Alpha', 'Beta']) {
        await harness.workspace.createDocument(title: title, kind: DocumentKind.paged);
        await harness.workspace.closeTab(harness.workspace.activeTab!);
        await harness.workspace.showLibrary();
      }
    });
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    await tester.enterText(find.byType(TextField).first, 'Alpha');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(harness.workspace.query, 'Alpha');
    await tester.tap(find.descendant(of: find.byType(Card), matching: find.text('Alpha')));
    await tester.pumpAndSettle();
    expect(harness.workspace.activeTab, isNotNull);
    await tester.tap(find.byTooltip(l10n.backToLibrary).first);
    await tester.pumpAndSettle();
    final field = tester.widget<TextField>(find.byType(TextField).first);
    expect(field.controller?.text, 'Alpha');
    expect(find.byTooltip(l10n.clearSelection), findsOneWidget);
    expect(harness.workspace.documents.map((d) => d.title), ['Alpha']);
  });

  testWidgets('empty trash confirmation counts all trashed documents even when searching', (tester) async {
    _setSurface(tester, const Size(1280, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    await tester.runAsync(() async {
      for (final title in ['Alpha', 'Beta']) {
        await harness.workspace.createDocument(title: title, kind: DocumentKind.paged);
        await harness.workspace.closeTab(harness.workspace.activeTab!);
        await harness.workspace.showLibrary();
      }
      final ids = harness.repository.listDocuments().map((d) => d.id).toList();
      await harness.workspace.bulkTrash(ids);
      await harness.workspace.setFilter(LibraryFilter.trash);
    });
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    await tester.enterText(find.byType(TextField).first, 'Alpha');
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();
    expect(harness.workspace.documents.map((d) => d.title), ['Alpha']);
    await tester.tap(find.text(l10n.emptyTrash));
    await tester.pumpAndSettle();
    expect(find.text(l10n.emptyTrashBody(2)), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, l10n.confirm));
    await tester.pumpAndSettle();
    expect(harness.repository.listDocuments(trash: true), isEmpty);
  });

  testWidgets('read-only trash view hides empty trash and card actions', (tester) async {
    _setSurface(tester, const Size(1280, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    await tester.runAsync(() async {
      await harness.workspace.createDocument(title: 'Trashed', kind: DocumentKind.paged);
      final id = harness.workspace.activeTab!.documentId;
      await harness.workspace.closeTab(harness.workspace.activeTab!);
      await harness.workspace.showLibrary();
      await harness.workspace.deleteDocument(id);
      await harness.workspace.setFilter(LibraryFilter.trash);
    });
    final second = (await tester.runAsync(() async {
      final core = await MeowoCore.open(harness.dir.path);
      final repo = MeowoRepository(core: core, libraryRoot: harness.dir.path);
      final workspace = WorkspaceController(repository: repo);
      await workspace.initialize();
      await workspace.setFilter(LibraryFilter.trash);
      return (core: core, workspace: workspace);
    }))!;
    addTearDown(() async {
      second.workspace.dispose();
      second.core.close();
    });
    expect(second.workspace.readOnly, isTrue);
    await tester.pumpWidget(MeowoApp(workspace: second.workspace));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    expect(find.text('Trashed'), findsOneWidget);
    expect(find.text(l10n.emptyTrash), findsNothing);
    expect(find.byTooltip(l10n.more), findsNothing);
  });

  testWidgets('new document created inside a folder inherits that folder', (tester) async {
    _setSurface(tester, const Size(1280, 900));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final folder = (await tester.runAsync(() async {
      final created = harness.repository.createFolder('Inbox');
      await harness.workspace.setFolder(created.id);
      return created;
    }))!;
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    await tester.tap(find.byTooltip(l10n.newDocument));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PopupMenuItem<DocumentKind>, l10n.newPaged));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, l10n.create));
    await tester.pumpAndSettle();
    expect(harness.workspace.activeTab, isNotNull);
    await tester.tap(find.byTooltip(l10n.backToLibrary).first);
    await tester.pumpAndSettle();
    expect(harness.workspace.selectedFolderId, folder.id);
    final docs = harness.repository.listDocuments(folderId: folder.id);
    expect(docs, hasLength(1));
    expect(docs.single.title, l10n.documentTitleDefaultPaged);
  });

  testWidgets('empty library and create dialog remain usable at 200% portrait and landscape', (tester) async {
    _setSurface(tester, const Size(360, 640), textScale: 2.0);
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final l10n = l10nOf(tester);

    tester.view.physicalSize = const Size(640, 360);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text(l10n.newPaged), findsOneWidget);
    await tester.ensureVisible(find.text(l10n.newPaged));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.newPaged));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final dialog = tester.widget<AlertDialog>(find.byType(AlertDialog));
    expect(dialog.scrollable, isTrue);
    for (final label in [l10n.bgBlank, l10n.bgRuled, l10n.bgGrid, l10n.bgDotted]) {
      expect(find.text(label), findsOneWidget);
    }
    await tester.ensureVisible(find.text(l10n.bgDotted));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('document cards avoid favorite/menu overlap and use singular counts at 200%', (tester) async {
    _setSurface(tester, const Size(360, 800), textScale: 2.0);
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    await tester.runAsync(() async {
      await harness.workspace.createDocument(title: 'Phone Note', kind: DocumentKind.paged);
      final id = harness.workspace.activeTab!.documentId;
      await harness.workspace.toggleFavorite(id);
      await harness.workspace.closeTab(harness.workspace.activeTab!);
      await harness.workspace.showLibrary();
    });
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final l10n = l10nOf(tester);
    final star = find.byIcon(Icons.star);
    final more = find.byIcon(Icons.more_horiz);
    expect(star, findsOneWidget);
    expect(more, findsOneWidget);
    expect(tester.getRect(star).overlaps(tester.getRect(more)), isFalse);
    expect(find.text('${l10n.allDocuments} · ${l10n.oneDocument}'), findsOneWidget);
    expect(find.text('${l10n.kindPaged} · ${l10n.onePage}'), findsOneWidget);
  });
}
