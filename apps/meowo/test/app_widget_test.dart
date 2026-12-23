import 'dart:ui' show PointerDeviceKind;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/features/editor/canvas_view.dart';
import 'package:meowo/features/editor/editor_controller.dart';

import 'test_helpers.dart';

void main() {
  testWidgets('library creates a paged note, opens the editor and lists it again', (tester) async {
    setTestSurface(tester, const Size(1280, 900));
    final harness = await tester.runAsync(createHarness);
    addTearDown(() async => harness!.dispose());
    await tester.pumpWidget(MeowoApp(workspace: harness!.workspace));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    expect(find.text(l10n.noDocuments), findsOneWidget);

    await tester.tap(find.text(l10n.newDocument));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(PopupMenuItem<String>, l10n.newPaged));
    await tester.pumpAndSettle();
    expect(find.text(l10n.newPagedTitle), findsOneWidget);
    await tester.enterText(
      find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)).first,
      'First Note',
    );
    await tester.tap(find.widgetWithText(ChoiceChip, l10n.bgGrid));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, l10n.create));
    await tester.pumpAndSettle();

    expect(harness.workspace.activeTab, isNotNull);
    expect(find.byKey(const ValueKey('meowo-canvas')), findsOneWidget);
    expect(find.text('First Note'), findsWidgets);
    expect(find.text(l10n.pageIndicator(1, 1)), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip(l10n.backToLibrary).first);
    await tester.pumpAndSettle();
    expect(find.text('First Note'), findsWidgets);
    expect(harness.workspace.documents, hasLength(1));
    expect(harness.workspace.documents.single.pageCount, 1);
  });

  testWidgets('editor and library fit phone width without overflow', (tester) async {
    setTestSurface(tester, const Size(360, 800));
    final harness = await tester.runAsync(createHarness);
    addTearDown(() async => harness!.dispose());
    await tester.runAsync(
      () => harness!.workspace.createDocument(title: 'Phone Note', kind: DocumentKind.paged),
    );
    await tester.pumpWidget(MeowoApp(workspace: harness!.workspace));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('meowo-canvas')), findsOneWidget);

    final l10n = l10nOf(tester);
    await tester.tap(find.byTooltip(l10n.backToLibrary).first);
    await tester.pumpAndSettle();
    expect(find.text('Phone Note'), findsWidgets);
    expect(tester.takeException(), isNull);

    // Narrow library search, selection and inline controls.
    await tester.enterText(find.byType(TextField).first, 'Phone');
    await tester.pump(const Duration(milliseconds: 350));
    await tester.pumpAndSettle();
    expect(harness.workspace.query, 'Phone');
    expect(tester.takeException(), isNull);
  });

  testWidgets('pen drag commits a stroke and undo removes it', (tester) async {
    setTestSurface(tester, const Size(1100, 800));
    final harness = await tester.runAsync(createHarness);
    addTearDown(() async => harness!.dispose());
    await tester.runAsync(
      () => harness!.workspace.createDocument(title: 'Ink', kind: DocumentKind.paged),
    );
    await tester.pumpWidget(MeowoApp(workspace: harness!.workspace));
    await tester.pumpAndSettle();
    final controller = harness.workspace.activeTab!;
    expect(controller.page!.layers.first.elements, isEmpty);
    final canvas = find.byKey(const ValueKey('meowo-canvas'));
    final center = tester.getCenter(canvas);
    final gesture = await tester.startGesture(
      center,
      kind: PointerDeviceKind.stylus,
    );
    await gesture.moveBy(const Offset(30, 10));
    await tester.pump();
    await gesture.moveBy(const Offset(30, 20));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    expect(controller.page!.layers.first.elements, hasLength(1));
    expect(controller.page!.layers.first.elements.single, isA<StrokeElement>());
    await tester.pumpAndSettle();
    expect(harness.repository.getPage(controller.documentId, pageId: controller.page!.id).layers.first.elements, hasLength(1));

    final l10n = l10nOf(tester);
    await tester.tap(find.byTooltip(l10n.undo));
    await tester.pumpAndSettle();
    expect(controller.page!.layers.first.elements, isEmpty);
  });

  testWidgets('select tool moves, copies and deletes elements on canvas', (tester) async {
    setTestSurface(tester, const Size(1100, 800));
    final harness = await tester.runAsync(createHarness);
    addTearDown(() async => harness!.dispose());
    await tester.runAsync(
      () => harness!.workspace.createDocument(title: 'Selection', kind: DocumentKind.paged),
    );
    await tester.pumpWidget(MeowoApp(workspace: harness!.workspace));
    await tester.pumpAndSettle();
    final controller = harness.workspace.activeTab!;
    controller.setTool(EditorTool.select);
    controller.addTextBox('hello', center: Offset.zero, infinite: false);
    await tester.pumpAndSettle();
    final original = controller.page!.layers.first.elements.single as TextElement;
    final canvasState = tester.state<CanvasViewState>(find.byType(CanvasView));
    final canvasOrigin = tester.getTopLeft(find.byType(CanvasView));
    final start = canvasOrigin + canvasState.worldToScreen(original.bounds.center);
    final gesture = await tester.startGesture(start);
    await gesture.moveBy(const Offset(40, 30));
    await tester.pump();
    await gesture.up();
    await tester.pumpAndSettle();
    final moved = controller.page!.layers.first.elements.single as TextElement;
    expect(moved.x, greaterThan(original.x));
    expect(moved.y, greaterThan(original.y));
    expect(find.byKey(const ValueKey('selection-bar')), findsOneWidget);

    final l10n = l10nOf(tester);
    await tester.tap(find.byTooltip(l10n.copy));
    await tester.pump();
    await tester.tap(find.byTooltip(l10n.paste));
    await tester.pumpAndSettle();
    expect(controller.page!.layers.first.elements, hasLength(2));
    expect(find.byKey(const ValueKey('selection-bar')), findsOneWidget);
    await tester.tap(
      find.descendant(of: find.byKey(const ValueKey('selection-bar')), matching: find.byTooltip(l10n.delete)),
    );
    await tester.pumpAndSettle();
    expect(controller.page!.layers.first.elements, hasLength(1));
    await tester.tap(find.byTooltip(l10n.undo));
    await tester.pumpAndSettle();
    expect(controller.page!.layers.first.elements, hasLength(2));
  });

  testWidgets('settings switches language and theme immediately', (tester) async {
    setTestSurface(tester, const Size(1280, 900));
    final harness = await tester.runAsync(createHarness);
    addTearDown(() async => harness!.dispose());
    await tester.pumpWidget(MeowoApp(workspace: harness!.workspace));
    await tester.pumpAndSettle();
    var l10n = l10nOf(tester);
    await tester.tap(find.text(l10n.settings));
    await tester.pump(const Duration(milliseconds: 60));
    final dialogFinder = find.byType(AlertDialog);
    expect(dialogFinder, findsOneWidget);
    expect(
      find.ancestor(of: dialogFinder, matching: find.byType(FadeTransition)),
      findsOneWidget,
    );
    expect(
      find.ancestor(of: dialogFinder, matching: find.byType(ScaleTransition)),
      findsNothing,
    );
    expect(
      Theme.of(tester.element(dialogFinder)).dialogTheme.elevation,
      equals(0),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.settingsLanguage), findsOneWidget);
    await tester.tap(find.widgetWithText(ChoiceChip, l10n.languageChinese));
    await tester.pumpAndSettle();
    l10n = l10nOf(tester);
    expect(find.text('设置'), findsWidgets);
    expect(harness.workspace.locale, const Locale('zh'));
    await tester.tap(find.widgetWithText(ChoiceChip, 'English'));
    await tester.pumpAndSettle();
    l10n = l10nOf(tester);
    expect(find.text('Settings'), findsWidgets);
    await tester.tap(find.widgetWithText(ChoiceChip, l10n.themeDark));
    await tester.pumpAndSettle();
    expect(harness.workspace.themeMode, ThemeMode.dark);
    await tester.tap(find.widgetWithText(FilledButton, l10n.close));
    await tester.pumpAndSettle();
  });

  testWidgets('second instance opens read-only with a banner and disabled creation', (tester) async {
    setTestSurface(tester, const Size(1280, 900));
    final harness = await tester.runAsync(createHarness);
    addTearDown(() async => harness!.dispose());
    await tester.runAsync(
      () => harness!.workspace.createDocument(title: 'Shared', kind: DocumentKind.paged),
    );
    final second = await tester.runAsync(() async {
      final core = await MeowoCore.open(harness!.dir.path);
      final repo = MeowoRepository(core: core, libraryRoot: harness.dir.path);
      final controller = WorkspaceController(repository: repo);
      await controller.initialize();
      return (core: core, workspace: controller);
    });
    addTearDown(() async {
      second!.workspace.dispose();
      second.core.close();
    });
    await tester.pumpWidget(MeowoApp(workspace: second!.workspace));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    expect(find.text(l10n.readOnlySessionBody), findsOneWidget);
    expect(second.workspace.readOnly, isTrue);
    expect(find.byWidgetPredicate((w) => w is PopupMenuButton<DocumentKind>), findsNothing);
  });

  testWidgets('library multi-select bulk trash and empty trash', (tester) async {
    setTestSurface(tester, const Size(1280, 900));
    final harness = await tester.runAsync(createHarness);
    addTearDown(() async => harness!.dispose());
    for (final title in ['Alpha', 'Beta']) {
      await tester.runAsync(
        () => harness!.workspace.createDocument(title: title, kind: DocumentKind.paged),
      );
    }
    await tester.runAsync(() async {
      for (final tab in List.of(harness!.workspace.tabs)) {
        await harness.workspace.closeTab(tab);
      }
      await harness.workspace.showLibrary();
    });
    await tester.pumpWidget(MeowoApp(workspace: harness!.workspace));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);

    await tester.longPress(find.text('Alpha'));
    await tester.pumpAndSettle();
    expect(find.text(l10n.selectedCount(1)), findsOneWidget);
    await tester.tap(find.text(l10n.selectAll));
    await tester.pumpAndSettle();
    expect(find.text(l10n.selectedCount(2)), findsOneWidget);
    await tester.tap(find.widgetWithText(OutlinedButton, l10n.moveToTrash));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, l10n.confirm));
    await tester.pumpAndSettle();
    expect(harness.workspace.documents, isEmpty);

    await tester.tap(find.text(l10n.trash));
    await tester.pumpAndSettle();
    expect(find.text('Alpha'), findsOneWidget);
    expect(find.text('Beta'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, l10n.emptyTrash));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, l10n.confirm));
    await tester.pumpAndSettle();
    expect(find.text(l10n.noTrash), findsOneWidget);
  });
}
