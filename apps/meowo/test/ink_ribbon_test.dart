import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/features/editor/editor_controller.dart';
import 'package:meowo/features/editor/ink_ribbon.dart';
import 'package:meowo/features/editor/ink_smoother.dart';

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
}
