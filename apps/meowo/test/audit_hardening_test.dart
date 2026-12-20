import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/core/ids.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/editor_controller.dart';
import 'package:meowo/features/editor/editor_panels.dart';
import 'package:meowo/features/editor/pressure_curve_dialog.dart';
import 'package:meowo/features/editor/text_style_dialog.dart';
import 'package:meowo/l10n/l10n.dart';
import 'package:meowo/ui/theme.dart';

import 'test_helpers.dart';

void main() {
  test('IdGenerator.next produces strictly monotonic UUIDv7 strings', () {
    final ids = List<String>.generate(256, (_) => IdGenerator.next());
    for (var i = 1; i < ids.length; i++) {
      expect(
        ids[i].compareTo(ids[i - 1]),
        greaterThan(0),
        reason: 'ID $i (${ids[i]}) should sort strictly after ${ids[i - 1]}',
      );
      expect('89ab'.contains(ids[i][19]), isTrue);
      expect(ids[i][14], '7');
    }
  });

  test('WorkspaceController.dispose flushes pending debounced edits synchronously', () async {
    final harness = await createHarness();
    final doc = harness.repository.createDocument(title: 'DisposeFlush', kind: DocumentKind.paged);
    final docId = doc.document.id;
    await harness.workspace.openDocument(docId);
    final tab = harness.workspace.activeTab!;
    tab.addStroke(
      const [Offset(10, 10), Offset(60, 60)],
      const [0.5, 0.5],
      false,
    );
    expect(tab.saveStatus, SaveStatus.saving);

    // Dispose without awaiting flush() explicitly.
    harness.workspace.dispose();

    // Reopen from disk via repository: the stroke must have been persisted.
    final reopened = harness.repository.openDocument(docId);
    final page = harness.repository.getPage(docId, pageId: reopened.pages.first.id);
    final strokes = page.layers.expand((l) => l.elements).whereType<StrokeElement>().toList();
    expect(strokes, hasLength(1));

    harness.core.close();
    if (harness.dir.existsSync()) harness.dir.deleteSync(recursive: true);
  });

  test('WorkspaceController.openDocument deduplicates concurrent opens and closeTab flushes background tabs', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final docA = harness.repository.createDocument(title: 'DocA', kind: DocumentKind.paged);
    final docB = harness.repository.createDocument(title: 'DocB', kind: DocumentKind.paged);

    await Future.wait([
      harness.workspace.openDocument(docA.document.id),
      harness.workspace.openDocument(docA.document.id),
    ]);
    expect(harness.workspace.tabs.where((t) => t.documentId == docA.document.id), hasLength(1));

    final tabA = harness.workspace.activeTab!;
    await harness.workspace.openDocument(docB.document.id);
    expect(harness.workspace.activeTab!.documentId, docB.document.id);

    tabA.addStroke(
      const [Offset(12, 12), Offset(42, 42)],
      const [0.5, 0.5],
      false,
    );
    expect(tabA.saveStatus, SaveStatus.saving);
    await harness.workspace.closeTab(tabA);

    final reopenedA = harness.repository.openDocument(docA.document.id);
    final pageA = harness.repository.getPage(docA.document.id, pageId: reopenedA.pages.first.id);
    expect(pageA.layers.expand((l) => l.elements).whereType<StrokeElement>(), hasLength(1));
  });

  test('EditorController editTextElement respects locked and hidden layers', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final doc = harness.repository.createDocument(title: 'LayerGuard', kind: DocumentKind.paged);
    await harness.workspace.openDocument(doc.document.id);
    final controller = harness.workspace.activeTab!;

    controller.addTextBox('Original', center: const Offset(120, 120), infinite: false);
    final layerId = controller.page!.layers.first.id;
    final textId = controller.page!.layers.first.elements.whereType<TextElement>().single.id;

    controller.setLayerLocked(layerId, true);
    controller.editTextElement(textId, 'ShouldNotApply');
    expect((controller.page!.elementById(textId) as TextElement).markdown, 'Original');

    controller.setLayerLocked(layerId, false);
    controller.setLayerVisibility(layerId, false);
    controller.editTextElement(textId, 'StillBlocked');
    expect((controller.page!.elementById(textId) as TextElement).markdown, 'Original');

    controller.setLayerVisibility(layerId, true);
    controller.editTextElement(textId, 'Updated');
    expect((controller.page!.elementById(textId) as TextElement).markdown, 'Updated');
  });

  testWidgets('BodyText default color matches AppColors.ink and localizedColorName avoids penColor fallback', (tester) async {
    expect(const BodyText(markdown: 'hello').color, AppColors.ink);
    late AppLocalizations l10n;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('zh'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) {
            l10n = context.l10n;
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    expect(localizedColorName(l10n, const Color(0xFF222222)), l10n.colorBlack);
    final customLabel = localizedColorName(
      l10n,
      const Color(0xFF123456),
      fallbackLabel: l10n.textColor,
    );
    expect(customLabel, contains('#123456'));
    expect(customLabel, isNot(l10n.penColor));
  });

  testWidgets('Mobile LayersPanel in modal sheet rebuilds immediately on addLayer', (tester) async {
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() => tester.runAsync(harness.dispose));
    await tester.runAsync(() async {
      final doc = harness.repository.createDocument(title: 'LayersSheet', kind: DocumentKind.paged);
      await harness.workspace.openDocument(doc.document.id);
    });
    final controller = harness.workspace.activeTab!;

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                builder: (_) => SizedBox(
                  height: 360,
                  child: LayersPanel(controller: controller),
                ),
              ),
              child: const Text('OpenLayers'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('OpenLayers'));
    await tester.pumpAndSettle();
    expect(controller.page!.layers, hasLength(1));

    await tester.tap(find.byKey(const ValueKey('layer-add')));
    await tester.pumpAndSettle();
    expect(controller.page!.layers, hasLength(2));
    expect(find.textContaining('2'), findsAtLeastNWidgets(1));
  });

  testWidgets('TabsBar fits two long-titled tabs on 360px portrait at 200% without clipping close button', (tester) async {
    setTestSurface(tester, const Size(360, 800));
    tester.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() => tester.runAsync(harness.dispose));
    await tester.runAsync(() async {
      final doc1 = harness.repository.createDocument(
        title: 'alpha18-long-document-one',
        kind: DocumentKind.paged,
      );
      final doc2 = harness.repository.createDocument(
        title: 'alpha18-long-document-two',
        kind: DocumentKind.paged,
      );
      await harness.workspace.openDocument(doc1.document.id);
      await harness.workspace.openDocument(doc2.document.id);
      await harness.workspace.showLibrary();
    });

    await tester.pumpWidget(MeowoApp(workspace: harness.workspace, openTempSweep: () async {}));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final closeButtons = find.byWidgetPredicate(
      (widget) => widget is IconButton && widget.icon is Icon && (widget.icon as Icon).icon == Icons.close,
    );
    expect(closeButtons, findsNWidgets(2));
    final secondRect = tester.getRect(closeButtons.at(1));
    expect(secondRect.right, lessThanOrEqualTo(360.0));
    expect(secondRect.width, greaterThanOrEqualTo(40.0));
  });

  testWidgets('PressureCurveDialog does not teleport point after tapping and dragging empty space', (tester) async {
    List<Offset>? result;
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async {
                result = await showPressureCurveDialog(
                  context,
                  title: 'Curve',
                  curve: BrushSettings.defaultCurve,
                  color: AppColors.ink,
                );
              },
              child: const Text('OpenCurve'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('OpenCurve'));
    await tester.pumpAndSettle();

    final chart = find.descendant(
      of: find.byType(AlertDialog),
      matching: find.byType(CustomPaint),
    ).first;
    final rect = tester.getRect(chart);
    await tester.tapAt(rect.center);
    await tester.pump();
    await tester.dragFrom(rect.topLeft + const Offset(20, 20), const Offset(0, 40));
    await tester.pump();
    await tester.tap(find.text('Apply'));
    await tester.pumpAndSettle();

    expect(result, isNotNull);
    expect(result![2].dx, closeTo(0.5, 0.05));
    expect(result![2].dy, closeTo(0.5, 0.05));
  });

  testWidgets('Reader mode blocks P editing keyboard shortcut', (tester) async {
    final harness = await tester.runAsync(createHarness);
    addTearDown(() => tester.runAsync(harness!.dispose));
    final imported = await tester.runAsync(() async {
      final pdf = File('${harness!.dir.path}/sample.pdf');
      writeTestPdf(pdf);
      final result = await harness.repository.importBook(pdf.path);
      await harness.workspace.openDocument(result.id);
      return result;
    });
    expect(imported, isNotNull);
    final controller = harness!.workspace.activeTab!;
    expect(controller.readerMode, isTrue);

    await tester.pumpWidget(MeowoApp(workspace: harness.workspace, openTempSweep: () async {}));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    await tester.sendKeyEvent(LogicalKeyboardKey.keyP);
    await tester.pump();
    expect(controller.tool, EditorTool.hand);
  });
}
