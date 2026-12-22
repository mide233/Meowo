import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/features/editor/editor_controller.dart';
import 'package:meowo/features/editor/editor_panels.dart';
import 'package:meowo/l10n/count_text.dart';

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

Future<({MeowoCore core, WorkspaceController workspace})> _openReadOnly(
  WidgetTester tester,
  TestHarness harness,
  String documentId,
) async {
  return (await tester.runAsync(() async {
    final core = await MeowoCore.open(harness.dir.path);
    final repo = MeowoRepository(core: core, libraryRoot: harness.dir.path);
    final workspace = WorkspaceController(repository: repo);
    await workspace.initialize();
    await workspace.openDocument(documentId);
    return (core: core, workspace: workspace);
  }))!;
}

void main() {
  testWidgets('keyboard shortcuts keep working after Tab focus traversal', (tester) async {
    _setSurface(tester, const Size(1100, 800));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    await tester.runAsync(() async {
      await harness.workspace.createDocument(title: 'Keys', kind: DocumentKind.paged);
    });
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    final controller = harness.workspace.activeTab!;
    controller.setTool(EditorTool.select);
    controller.addTextBox('one', center: Offset.zero, infinite: false);
    await tester.pumpAndSettle();
    expect(controller.page!.layers.first.elements, hasLength(1));

    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyZ);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    expect(controller.page!.layers.first.elements, isEmpty);

    controller.setTool(EditorTool.select);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.pumpAndSettle();
    expect(controller.tool, EditorTool.pen);
  });

  testWidgets('page picker opens without Material assertion and uses page counts', (tester) async {
    _setSurface(tester, const Size(1100, 800));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    await tester.runAsync(() async {
      await harness.workspace.createDocument(title: 'Pages', kind: DocumentKind.paged);
    });
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    final controller = harness.workspace.activeTab!;
    controller.addPageAfterCurrent();
    await tester.pumpAndSettle();
    // On wide screens (>= 1040dp), the left Pages/Outline sidebar opens by
    // default in Annotate mode.
    expect(tester.takeException(), isNull);
    expect(find.text(l10n.pagePickerTitle), findsWidgets);
    expect(find.text(pageCountText(l10n, 2)), findsOneWidget);
  });

  testWidgets('read-only editor banner fits 360 width at 200% text scale', (tester) async {
    _setSurface(tester, const Size(360, 800), textScale: 2.0);
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final docId = (await tester.runAsync(() async {
      await harness.workspace.createDocument(title: 'Shared', kind: DocumentKind.paged);
      final id = harness.workspace.activeTab!.documentId;
      await harness.workspace.closeTab(harness.workspace.activeTab!);
      await harness.workspace.showLibrary();
      return id;
    }))!;
    final second = await _openReadOnly(tester, harness, docId);
    addTearDown(() async {
      second.workspace.dispose();
      second.core.close();
    });
    await tester.pumpWidget(MeowoApp(workspace: second.workspace));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text(l10nOf(tester).readOnlyBanner), findsOneWidget);
  });

  testWidgets('layer tooltips reflect visibility/lock and read-only hides layer menu', (tester) async {
    _setSurface(tester, const Size(1200, 800));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    final docId = (await tester.runAsync(() async {
      await harness.workspace.createDocument(title: 'Layers', kind: DocumentKind.paged);
      return harness.workspace.activeTab!.documentId;
    }))!;
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);
    // Layers right panel starts collapsed by default; tap Layers icon to open.
    await tester.tap(find.byTooltip(l10n.layers));
    await tester.pumpAndSettle();
    expect(find.byType(LayersPanel), findsOneWidget);
    expect(find.byTooltip(l10n.layerHide), findsOneWidget);
    expect(find.byTooltip(l10n.layerLock), findsOneWidget);
    await tester.tap(find.byTooltip(l10n.layerHide));
    await tester.pumpAndSettle();
    expect(find.byTooltip(l10n.layerShow), findsOneWidget);
    await tester.tap(find.byTooltip(l10n.layerLock));
    await tester.pumpAndSettle();
    expect(find.byTooltip(l10n.layerUnlock), findsOneWidget);

    final second = await _openReadOnly(tester, harness, docId);
    addTearDown(() async {
      second.workspace.dispose();
      second.core.close();
    });
    await tester.pumpWidget(MeowoApp(workspace: second.workspace));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(l10n.layers));
    await tester.pumpAndSettle();
    expect(find.byType(LayersPanel), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(LayersPanel),
        matching: find.byType(PopupMenuButton<String>),
      ),
      findsNothing,
    );
  });

  testWidgets('right click and multi-touch pinch do not create strokes', (tester) async {
    _setSurface(tester, const Size(1100, 800));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    await tester.runAsync(() async {
      await harness.workspace.createDocument(title: 'Gesture', kind: DocumentKind.paged);
    });
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    final controller = harness.workspace.activeTab!;
    final canvas = find.byKey(const ValueKey('meowo-canvas'));
    final center = tester.getCenter(canvas);

    final right = await tester.startGesture(
      center,
      kind: PointerDeviceKind.mouse,
      buttons: kSecondaryMouseButton,
    );
    await right.moveBy(const Offset(30, 10));
    await tester.pump();
    await right.up();
    await tester.pumpAndSettle();
    expect(controller.page!.layers.first.elements, isEmpty);

    final first = await tester.startGesture(center - const Offset(30, 0), pointer: 10);
    final second = await tester.startGesture(center + const Offset(30, 0), pointer: 11);
    await first.moveBy(const Offset(-20, 0));
    await second.moveBy(const Offset(20, 0));
    await tester.pump();
    await second.up();
    await tester.pump();
    final third = await tester.startGesture(center + const Offset(20, 0), pointer: 12);
    await first.moveBy(const Offset(10, 0));
    await third.moveBy(const Offset(10, 0));
    await tester.pump();
    await third.up();
    await first.up();
    await tester.pumpAndSettle();
    expect(controller.page!.layers.first.elements, isEmpty);
  });

  testWidgets('editor bottom bar renders zoom and stroke width at 200% in 360 width', (tester) async {
    _setSurface(tester, const Size(360, 800), textScale: 2.0);
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    await tester.runAsync(() async {
      await harness.workspace.createDocument(title: 'Bars', kind: DocumentKind.paged);
    });
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('100%'), findsOneWidget);
    expect(find.textContaining(' pt'), findsOneWidget);
    final zoomRect = tester.getRect(find.byKey(const ValueKey('zoom-percentage')));
    expect(zoomRect.right, lessThanOrEqualTo(360));
    expect(zoomRect.width, greaterThan(40));
  });
}
