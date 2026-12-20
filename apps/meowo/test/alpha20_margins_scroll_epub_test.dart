import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/export_models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/data/save_batch.dart';
import 'package:meowo/features/editor/editor_controller.dart';
import 'package:meowo/features/editor/margin_dialog.dart';
import 'package:meowo/features/editor/pdf_export_scope.dart';
import 'package:meowo/features/editor/reader_scroll_view.dart';
import 'package:meowo/l10n/l10n.dart';

Widget _wrapApp(Widget child) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  test('PageMargins serializes, clamps, and triggers diffPage', () {
    const margins = PageMargins(top: 20, right: 220, bottom: 100, left: 40);
    expect(margins.isZero, isFalse);
    expect(margins.expandedWidth(595), 595 + 260);
    expect(margins.expandedHeight(842), 842 + 120);
    expect(
      margins.expandedRect(595, 842),
      const Rect.fromLTRB(-40, -20, 595 + 220, 842 + 100),
    );
    expect(PageMargins.fromJson(margins.toJson()), margins);
    expect(PageMargins.fromJson(null), PageMargins.zero);
    expect(
      PageMargins.fromJson({'right': 5000, 'left': -10}),
      const PageMargins(right: PageMargins.maxSidePt, left: 0),
    );

    final base = PageModel(
      id: 'p1',
      index: 0,
      width: 595,
      height: 842,
      background: PageBackground.blank,
      isNotePage: false,
      sourceIndex: null,
      sourceAssetId: null,
      body: null,
      layers: [
        PageLayer(
          id: 'l1',
          index: 0,
          name: 'Layer 1',
          visible: true,
          locked: false,
          opacity: 1,
          elements: const [],
        ),
      ],
    );
    expect(diffPage(base, base).isEmpty, isTrue);
    final expanded = base.copyWith(margins: margins);
    final batch = diffPage(base, expanded);
    expect(batch.upsertPages.containsKey('p1'), isTrue);
    expect(expanded.toPageWriteJson()['margins'], margins.toJson());
    expect(base.toPageWriteJson().containsKey('margins'), isFalse);
  });

  test('ReaderScrollMetrics respects PageMargins and zoom', () {
    const summary = PageSummary(
      id: 'p1',
      index: 0,
      width: 500,
      height: 700,
      background: PageBackground.blank,
      isNotePage: false,
      sourceIndex: 0,
      sourceAssetId: null,
      hasBody: false,
      margins: PageMargins(right: 200, bottom: 100),
    );
    final m1 = ReaderScrollMetrics(
      pages: const [summary],
      viewport: const Size(732, 900),
      zoom: 1.0,
    );
    // Available width = 732 - 32 = 700; expanded width = 700, expanded height = 800.
    expect(m1.pageWidth, closeTo(700, 0.01));
    expect(m1.extentFor(0), closeTo(800, 0.01));
    expect(m1.scaleFor(0), closeTo(1.0, 0.01));

    final m2 = ReaderScrollMetrics(
      pages: const [summary],
      viewport: const Size(732, 900),
      zoom: 2.0,
    );
    expect(m2.pageWidth, closeTo(1400, 0.01));
    expect(m2.extentFor(0), closeTo(1600, 0.01));
    expect(m2.contentWidth, greaterThan(732));
  });

  testWidgets('PageMarginsDialog applies presets and returns selected margins', (
    tester,
  ) async {
    PageMargins? result;
    await tester.pumpWidget(
      _wrapApp(
        Builder(
          builder: (context) => ElevatedButton(
            onPressed: () async {
              result = await showPageMarginsDialog(
                context,
                initial: PageMargins.zero,
              );
            },
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    expect(find.byKey(kPageMarginsDialogKey), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('margin-preset-right')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(kPageMarginsApplyKey));
    await tester.pumpAndSettle();

    expect(result, const PageMargins(right: 220));
  });

  testWidgets(
    'showPdfExportOptionsDialog exposes preserveTextLayer toggle cleanly',
    (tester) async {
      PdfExportOptionsResult? result;
      const pages = [
        PdfExportPageSnapshot(id: 'p1', isNotePage: false, annotationCount: 1),
        PdfExportPageSnapshot(id: 'p2', isNotePage: true, annotationCount: 0),
      ];
      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () async {
                result = await showPdfExportOptionsDialog(
                  context,
                  pages: pages,
                  currentIndex: 0,
                  showPreserveTextOption: true,
                  initialPreserveTextLayer: true,
                );
              },
              child: const Text('Export'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Export'));
      await tester.pumpAndSettle();

      final toggle = find.byKey(kPdfExportPreserveTextKey);
      expect(toggle, findsOneWidget);
      await tester.tap(toggle);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(kPdfExportSubmitKey));
      await tester.pumpAndSettle();

      expect(result, isNotNull);
      expect(result!.pageIndexes, [0, 1]);
      expect(result!.preserveTextLayer, isFalse);
    },
  );

  test(
    'EditorController persists margins and continuous scroll strokes via native v3 core',
    () async {
      final dir = await Directory.systemTemp.createTemp('meowo-a20-test-');
      MeowoCore? core;
      try {
        core = await MeowoCore.open(dir.path);
        final repo = MeowoRepository(core: core, libraryRoot: dir.path);
        final created = repo.createDocument(
          title: 'Alpha20Test',
          kind: DocumentKind.paged,
        );
        final controller = EditorController(
          repository: repo,
          opened: created,
          readOnly: false,
        );
        await controller.initialize();

        // Expand margins and draw a stroke inside the right margin (x > width).
        expect(
          controller.setPageMargins(const PageMargins(right: 220, bottom: 80)),
          isTrue,
        );
        expect(controller.page!.margins, const PageMargins(right: 220, bottom: 80));
        expect(
          controller.pages.first.margins,
          const PageMargins(right: 220, bottom: 80),
        );

        final w = controller.page!.width;
        expect(
          controller.addScrollStroke(
            0,
            [Offset(w + 40, 100), Offset(w + 180, 140)],
            const [0.6, 0.9],
            false,
            brush: BrushKind.fountain,
          ),
          isTrue,
        );
        await controller.flush();
        controller.dispose();

        // Reload fresh from SQLite v3 DB and verify margins + packed binary stroke round-trip.
        final reopened = repo.openDocument(created.document.id);
        expect(
          reopened.pages.first.margins,
          const PageMargins(right: 220, bottom: 80),
        );
        final reloadedPage = repo.getPage(
          created.document.id,
          pageId: reopened.pages.first.id,
        );
        expect(reloadedPage.margins, const PageMargins(right: 220, bottom: 80));
        final strokes = reloadedPage.layers.first.elements
            .whereType<StrokeElement>()
            .toList();
        expect(strokes, hasLength(1));
        expect(strokes.first.brush, BrushKind.fountain);
        expect(strokes.first.points.first.offset.dx, closeTo(w + 40, 0.05));
      } finally {
        core?.close();
        if (await dir.exists()) {
          await dir.delete(recursive: true);
        }
      }
    },
  );
}
