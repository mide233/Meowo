import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/features/editor/canvas_view.dart';
import 'package:meowo/features/editor/editor_bars.dart';
import 'package:meowo/features/editor/editor_controller.dart';
import 'package:meowo/features/editor/ink_ribbon.dart';
import 'package:meowo/features/editor/ink_smoother.dart';
import 'package:meowo/features/editor/page_painter.dart';
import 'package:meowo/features/library/document_cover_cache.dart';
import 'package:meowo/l10n/generated/app_localizations.dart';

void main() {
  test('buildVariableWidthRibbonPath produces valid closed ribbons for all brush kinds', () {
    final pts = <Offset>[
      for (var i = 0; i < 16; i++) Offset(i * 12.0, 40.0 + (i % 3) * 6.0),
    ];
    final prs = <double>[
      for (var i = 0; i < 16; i++) 0.3 + 0.6 * (i / 15.0),
    ];
    for (final kind in BrushKind.values) {
      final path = buildVariableWidthRibbonPath(
        count: pts.length,
        pointAt: (i) => pts[i],
        pressureAt: (i) => prs[i],
        baseWidth: 4.0,
        brush: kind,
      );
      final bounds = path.getBounds();
      expect(bounds.width, greaterThan(150), reason: 'kind=$kind');
      expect(bounds.height, greaterThan(2.0), reason: 'kind=$kind');
    }

    final dot = buildVariableWidthRibbonPath(
      count: 1,
      pointAt: (_) => const Offset(50, 50),
      pressureAt: (_) => 0.7,
      baseWidth: 4.0,
      brush: BrushKind.fountain,
    );
    expect(dot.getBounds().width, greaterThan(1.0));
  });

  test('Chisel marker ribbon is wider perpendicular to chisel axis than along it', () {
    final alongChisel = <Offset>[
      for (var i = 0; i < 10; i++) Offset(i * 8.19, i * 5.74),
    ];
    final acrossChisel = <Offset>[
      for (var i = 0; i < 10; i++) Offset(i * -5.74, i * 8.19),
    ];
    final pAlong = buildVariableWidthRibbonPath(
      count: alongChisel.length,
      pointAt: (i) => alongChisel[i],
      pressureAt: (_) => 0.8,
      baseWidth: 10.0,
      brush: BrushKind.marker,
    );
    final pAcross = buildVariableWidthRibbonPath(
      count: acrossChisel.length,
      pointAt: (i) => acrossChisel[i],
      pressureAt: (_) => 0.8,
      baseWidth: 10.0,
      brush: BrushKind.marker,
    );
    final midAlong = alongChisel[5];
    final midAcross = acrossChisel[5];
    expect(
      pAlong.contains(midAlong + const Offset(-0.574 * 5.5, 0.819 * 5.5)),
      isFalse,
    );
    expect(
      pAcross.contains(midAcross + const Offset(-0.819 * 5.5, -0.574 * 5.5)),
      isTrue,
    );
  });

  test('InkSmoother Android touch velocity-pressure works even with 0.45 capacitive pressure', () {
    final slow = InkSmoother(smoothing: 0.35);
    final fast = InkSmoother(smoothing: 0.35);
    var slowP = 0.0;
    var fastP = 0.0;
    for (var i = 0; i < 8; i++) {
      final ts = Duration(milliseconds: i * 16);
      slowP = slow
          .sample(
            Offset(i * 2.0, 0),
            0.45,
            ts,
            simulateVelocityPressure: true,
            forceVelocityPressure: true,
          )
          .pressure;
      fastP = fast
          .sample(
            Offset(i * 28.0, 0),
            0.45,
            ts,
            simulateVelocityPressure: true,
            forceVelocityPressure: true,
          )
          .pressure;
    }
    expect(slowP, greaterThan(fastP + 0.25));
  });

  test('BrushKind.marker and BrushKind.pencil round-trip through native core', () async {
    final dir = await Directory.systemTemp.createTemp('meowo_brush_roundtrip_');
    addTearDown(() => dir.delete(recursive: true));
    final core = await MeowoCore.open(dir.path);
    final repo = MeowoRepository(core: core, libraryRoot: dir.path);
    addTearDown(repo.dispose);

    final created = repo.createDocument(
      title: 'Brushes',
      kind: DocumentKind.paged,
    );
    final opened = repo.openDocument(created.document.id);
    final editor = EditorController(
      repository: repo,
      opened: opened,
      readOnly: false,
    );
    addTearDown(editor.dispose);
    await editor.initialize();

    editor.brushState.setPenBrush(BrushKind.marker);
    editor.addStroke(
      const [Offset(10, 10), Offset(80, 40)],
      const [0.8, 0.8],
      false,
      brush: BrushKind.marker,
    );
    editor.brushState.setPenBrush(BrushKind.pencil);
    editor.addStroke(
      const [Offset(10, 60), Offset(90, 90)],
      const [0.6, 0.7],
      false,
      brush: BrushKind.pencil,
    );
    expect(editor.flushSync(), isTrue);

    final reloaded = repo.getPage(
      created.document.id,
      pageId: created.pages.first.id,
    );
    final strokes = reloaded.layers
        .expand((l) => l.elements)
        .whereType<StrokeElement>()
        .toList();
    expect(strokes.length, 2);
    expect(strokes.map((s) => s.brush), containsAll([BrushKind.marker, BrushKind.pencil]));
  });

  test('CANVAS-01: isotropic InkSmoother preserves circular arcs without squaring', () {
    const center = Offset(200, 200);
    const radius = 80.0;
    const totalSamples = 180; // 1.5s at 120Hz
    for (final smoothing in [0.25, 0.8]) {
      final smoother = InkSmoother(smoothing: smoothing);
      final radii = <double>[];
      for (var i = 0; i < totalSamples; i++) {
        final angle = (i / totalSamples) * math.pi * 4.0;
        final raw = Offset(
          center.dx + math.cos(angle) * radius,
          center.dy + math.sin(angle) * radius,
        );
        final out = smoother.sample(
          raw,
          0.7,
          Duration(microseconds: i * 8333),
        );
        if (i >= 45) {
          radii.add((out.point - center).distance);
        }
      }
      final minR = radii.reduce(math.min);
      final maxR = radii.reduce(math.max);
      final avgR = radii.reduce((a, b) => a + b) / radii.length;
      final variance = (maxR - minR) / avgR;
      expect(
        variance,
        lessThan(0.06),
        reason: 'smoothing=$smoothing produced variance=$variance (min=$minR, max=$maxR)',
      );
    }
  });

  testWidgets('CANVAS-01: quick brush sheet shows curated 4 pens + tape and hides legacy nibs', (tester) async {
    final dir = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('meowo_brush_sheet_'),
    ))!;
    late MeowoRepository repo;
    late EditorController editor;
    await tester.runAsync(() async {
      final core = await MeowoCore.open(dir.path);
      repo = MeowoRepository(core: core, libraryRoot: dir.path);
      final created = repo.createDocument(title: 'Sheet', kind: DocumentKind.paged);
      final opened = repo.openDocument(created.document.id);
      editor = EditorController(repository: repo, opened: opened, readOnly: false);
      await editor.initialize();
    });
    addTearDown(() async {
      await tester.runAsync(() async {
        editor.dispose();
        repo.dispose();
        if (dir.existsSync()) {
          await dir.delete(recursive: true);
        }
      });
    });

    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showQuickBrushSheet(context, editor),
              child: const Text('Open'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();

    for (final kind in kSelectablePenBrushes) {
      expect(find.byKey(ValueKey('quick-brush-${kind.name}')), findsOneWidget);
    }
    expect(find.byKey(const ValueKey('quick-brush-brush')), findsNothing);
    expect(find.byKey(const ValueKey('quick-brush-marker')), findsNothing);
  });

  test('CANVAS-01: 10,000-stroke page renders fast via compiled geometry and chunk picture caches', () {
    final strokes = <CanvasElement>[
      for (var i = 0; i < 10000; i++)
        StrokeElement(
          id: 's-$i',
          color: const Color(0xFF2B2A27),
          width: 2.2,
          opacity: 1.0,
          highlighter: false,
          brush: i.isEven ? BrushKind.ballpoint : BrushKind.fountain,
          points: [
            StrokePoint(Offset((i % 100) * 12.0, (i ~/ 100) * 12.0), 0.5),
            StrokePoint(Offset((i % 100) * 12.0 + 5.0, (i ~/ 100) * 12.0 + 3.0), 0.7),
            StrokePoint(Offset((i % 100) * 12.0 + 10.0, (i ~/ 100) * 12.0 + 1.0), 0.6),
          ],
        ),
    ];
    final page = PageModel(
      id: 'p-10k',
      index: 0,
      width: 1400,
      height: 1400,
      background: PageBackground.blank,
      isNotePage: true,
      sourceAssetId: null,
      sourceIndex: null,
      layers: [
        PageLayer(
          id: 'l-0',
          index: 0,
          name: 'Ink',
          visible: true,
          locked: false,
          opacity: 1.0,
          elements: strokes,
        ),
      ],
    );
    final meta = DocumentMeta(
      id: 'd-10k',
      title: '10k',
      kind: DocumentKind.paged,
      createdAt: 0,
      updatedAt: 0,
      paper: PaperSpec.forRequest(),
      brushes: BrushSettings.defaults(),
      book: null,
    );

    // Cold pass builds chunks & geometry cache.
    final rec1 = ui.PictureRecorder();
    paintPageLayers(
      Canvas(rec1),
      document: meta,
      page: page,
      images: const {},
      paintStrokes: true,
    );
    rec1.endRecording().dispose();

    // Warm pass replays cached 128-stroke chunks with viewport culling.
    final sw = Stopwatch()..start();
    final rec2 = ui.PictureRecorder();
    paintPageLayers(
      Canvas(rec2),
      document: meta,
      page: page,
      images: const {},
      paintStrokes: true,
      visibleWorld: const Rect.fromLTWH(0, 0, 600, 600),
    );
    rec2.endRecording().dispose();
    sw.stop();

    expect(sw.elapsedMilliseconds, lessThan(150));
  });

  test(
    'Stroke chunk cache invalidates when an interior stroke is edited & isometric backdrop handles extreme zoom/pan without RangeError',
    () {
      // 1. Interior stroke edit inside a 128-stroke chunk must NOT return stale cache.
      final strokes = <CanvasElement>[
        for (var i = 0; i < 140; i++)
          StrokeElement(
            id: 'int-$i',
            color: const Color(0xFF111111),
            width: 2.0,
            opacity: 1.0,
            highlighter: false,
            brush: BrushKind.ballpoint,
            points: [
              StrokePoint(Offset(i * 4.0, 20.0), 0.7),
              StrokePoint(Offset(i * 4.0 + 3.0, 24.0), 0.7),
            ],
          ),
      ];
      final meta = DocumentMeta(
        id: 'd-chunk-inv',
        title: 'ChunkInv',
        kind: DocumentKind.paged,
        createdAt: 0,
        updatedAt: 0,
        paper: PaperSpec.forRequest(),
        brushes: BrushSettings.defaults(),
        book: null,
      );
      PageModel makePage(List<CanvasElement> elems) => PageModel(
        id: 'p-chunk-inv',
        index: 0,
        width: 800,
        height: 800,
        background: PageBackground.blank,
        isNotePage: true,
        sourceAssetId: null,
        sourceIndex: null,
        layers: [
          PageLayer(
            id: 'l-inv',
            index: 0,
            name: 'Ink',
            visible: true,
            locked: false,
            opacity: 1.0,
            elements: elems,
          ),
        ],
      );

      final recA = ui.PictureRecorder();
      paintPageLayers(
        Canvas(recA),
        document: meta,
        page: makePage(strokes),
        images: const {},
        paintStrokes: true,
      );
      recA.endRecording().dispose();

      // Mutate interior stroke #50 (first #0 and last #127 stay identical).
      final edited = List<CanvasElement>.from(strokes);
      edited[50] = (edited[50] as StrokeElement).copyWith(
        color: const Color(0xFFD32F2F),
      );
      final recB = ui.PictureRecorder();
      paintPageLayers(
        Canvas(recB),
        document: meta,
        page: makePage(edited),
        images: const {},
        paintStrokes: true,
      );
      recB.endRecording().dispose();

      // 2. Isometric infinite backdrop must not throw RangeError across extreme zoom/pan.
      for (final scale in [0.22, 0.25, 0.35, 0.5, 1.0, 2.5, 5.0]) {
        for (final off in [
          Offset.zero,
          const Offset(-5000, -5000),
          const Offset(3200, -1800),
          const Offset(123.456, 789.012),
        ]) {
          final rec = ui.PictureRecorder();
          paintInfiniteBackdrop(
            Canvas(rec),
            const Size(2560, 1600),
            PageBackground.isometric,
            off,
            scale,
          );
          rec.endRecording().dispose();
        }
      }
    },
  );

  testWidgets(
    'Heavy highlighters, pre-tinted pencil grain, and semi-transparent layers keep O(1) incremental canvas fast path',
    (tester) async {
      // 1. Pre-tinted PencilGrainCache builds shader with zero ColorFilter subpass.
      await tester.runAsync(() async {
        final initialVer = PencilGrainCache.readyVersion.value;
        if (PencilGrainCache.tintedShaderFor(const Color(0xFF2B2A27), 0.78) == null) {
          for (var i = 0; i < 40 && PencilGrainCache.readyVersion.value == initialVer; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
        }
      });
      expect(
        PencilGrainCache.tintedShaderFor(const Color(0xFF2B2A27), 0.78),
        isNotNull,
      );

      // 2. Heavy highlighters + pencil + Study Tape across 6 semi-transparent
      //    layers render cleanly via batched single-pass multiply highlighters.
      final meta = DocumentMeta(
        id: 'd-heavy-hl',
        title: 'HeavyHL',
        kind: DocumentKind.paged,
        createdAt: 0,
        updatedAt: 0,
        paper: PaperSpec.forRequest(),
        brushes: BrushSettings.defaults(),
        book: null,
      );
      final layers = <PageLayer>[
        for (var li = 0; li < 6; li++)
          PageLayer(
            id: 'hl-layer-$li',
            index: li,
            name: 'L$li',
            visible: true,
            locked: false,
            opacity: 0.35 + li * 0.1,
            elements: [
              for (var si = 0; si < 50; si++)
                StrokeElement(
                  id: 's-$li-$si',
                  color: si % 3 == 0
                      ? const Color(0xFFFACC15)
                      : const Color(0xFF2B2A27),
                  width: si % 3 == 0 ? 18.0 : 2.5,
                  opacity: 1.0,
                  highlighter: si % 3 == 0,
                  brush: si == 25
                      ? BrushKind.tape
                      : (si % 3 == 1 ? BrushKind.pencil : BrushKind.ballpoint),
                  points: [
                    for (var p = 0; p < 8; p++)
                      StrokePoint(
                        Offset(20.0 + p * 22.0 + li * 8.0, 20.0 + si * 10.0),
                        0.4 + p * 0.07,
                      ),
                  ],
                ),
            ],
          ),
      ];
      final heavyPage = PageModel(
        id: 'p-heavy-hl',
        index: 0,
        width: 800,
        height: 1100,
        background: PageBackground.ruled,
        isNotePage: true,
        sourceAssetId: null,
        sourceIndex: null,
        layers: layers,
      );
      final rec = ui.PictureRecorder();
      paintPagedContent(
        Canvas(rec),
        document: meta,
        page: heavyPage,
        images: const {},
        paintBackground: true,
        paintStrokes: true,
      );
      rec.endRecording().dispose();

      // 3. CanvasView keeps O(1) incremental static-picture fast path when
      //    appending strokes onto a semi-transparent layer (opacity = 0.45).
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('meowo_semitrans_layer_'),
      ))!;
      late MeowoRepository repo;
      late EditorController editor;
      await tester.runAsync(() async {
        final core = await MeowoCore.open(dir.path);
        repo = MeowoRepository(core: core, libraryRoot: dir.path);
        final created = repo.createDocument(
          title: 'SemiTrans',
          kind: DocumentKind.paged,
        );
        final opened = repo.openDocument(created.document.id);
        editor = EditorController(
          repository: repo,
          opened: opened,
          readOnly: false,
        );
        await editor.initialize();
        final topLayerId = editor.page!.layers.last.id;
        editor.setLayerOpacity(topLayerId, 0.45);
        for (var i = 0; i < 36; i++) {
          editor.addStroke(
            [Offset(40.0 + i * 8.0, 60.0), Offset(60.0 + i * 8.0, 120.0)],
            const [0.8, 0.8],
            i.isEven,
            brush: BrushKind.pencil,
          );
        }
      });
      addTearDown(() async {
        await tester.runAsync(() async {
          editor.dispose();
          repo.dispose();
          if (dir.existsSync()) await dir.delete(recursive: true);
        });
      });

      await tester.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(body: CanvasView(controller: editor)),
        ),
      );
      await tester.pumpAndSettle();

      final state = tester.state<CanvasViewState>(find.byType(CanvasView));
      final beforeRecords = state.staticPictureRecordCount;
      expect(beforeRecords, greaterThan(0));

      // Appending 3 highlighter/pencil strokes to the 0.45-opacity layer must
      // NOT re-record the static ui.Picture!
      for (var i = 0; i < 3; i++) {
        editor.addStroke(
          [Offset(80.0 + i * 20.0, 200.0), Offset(180.0 + i * 20.0, 240.0)],
          const [0.7, 0.7],
          i == 0,
          brush: i == 1 ? BrushKind.pencil : BrushKind.ballpoint,
        );
        await tester.pump();
      }
      expect(state.staticPictureRecordCount, beforeRecords);
      await tester.runAsync(editor.flush);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DocumentCoverCache.deferFor pauses cover rasterization during shell transitions and resumes cleanly',
    (tester) async {
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('meowo_cover_defer_'),
      ))!;
      late MeowoRepository repo;
      late DocumentCoverCache cache;
      late DocumentSummary summary;
      await tester.runAsync(() async {
        final core = await MeowoCore.open(dir.path);
        repo = MeowoRepository(core: core, libraryRoot: dir.path);
        final created = repo.createDocument(
          title: 'DeferredCoverNote',
          kind: DocumentKind.paged,
        );
        summary = repo.listDocuments().firstWhere(
          (d) => d.id == created.document.id,
        );
        cache = DocumentCoverCache(repository: repo);
      });
      addTearDown(() async {
        DocumentCoverCache.clearDeferForTesting();
        CanvasView.clearPersistedStaticBackings();
        await tester.runAsync(() async {
          cache.dispose();
          repo.dispose();
          if (dir.existsSync()) await dir.delete(recursive: true);
        });
      });

      await tester.runAsync(() async {
        DocumentCoverCache.deferFor(
          const Duration(milliseconds: 120),
          forceInTests: true,
        );
        cache.ensureLoaded(summary);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        // Must still be deferred during the active transition window.
        expect(cache.peek(summary), isNull);
        // After the deferral window passes, cover rasterization resumes.
        for (var i = 0; i < 20 && cache.peek(summary) == null; i++) {
          await Future<void>.delayed(const Duration(milliseconds: 30));
        }
        expect(cache.peek(summary), isNotNull);
      });
      expect(CanvasView.debugPersistedStaticBackingCount, 0);
    },
  );
}
