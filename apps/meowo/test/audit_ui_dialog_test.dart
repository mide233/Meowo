import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/image_edit_dialog.dart';
import 'package:meowo/features/editor/markdown_dialog.dart';
import 'package:meowo/ui/controls.dart';
import 'package:meowo/features/editor/markdown_text.dart';
import 'package:meowo/features/editor/pressure_curve_dialog.dart';
import 'package:meowo/features/editor/text_style_dialog.dart';
import 'package:meowo/l10n/l10n.dart';
import 'package:meowo/ui/input_dialog.dart';
import 'package:meowo/ui/theme.dart';

Future<List<int>> _paintMarkdownPainter(
  MarkdownTextPainter painter,
  Size size,
) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  painter.paint(canvas, size);
  final picture = recorder.endRecording();
  final image = await picture.toImage(size.width.round(), size.height.round());
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    return data!.buffer.asUint8List().toList(growable: false);
  } finally {
    image.dispose();
    picture.dispose();
  }
}

Widget _localizedApp(Widget home) => MaterialApp(
  locale: const Locale('en'),
  supportedLocales: AppLocalizations.supportedLocales,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  theme: MeowoTheme.light(),
  home: home,
);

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
  testWidgets('text input dialog validates empty values and selects all on focus', (tester) async {
    String? result;
    await tester.pumpWidget(
      _localizedApp(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await showTextInputDialog(
                    context,
                    title: 'Rename',
                    initialValue: 'hello',
                    emptyErrorText: 'Required',
                    selectAllOnFocus: true,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.pump();

    final editable = tester.widget<EditableText>(find.byType(EditableText));
    expect(editable.controller.selection.baseOffset, 0);
    expect(editable.controller.selection.extentOffset, 5);

    await tester.enterText(find.byType(TextField), '   ');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pump();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('Required'), findsOneWidget);
    expect(result, isNull);

    await tester.enterText(find.byType(TextField), 'New title');
    await tester.tap(find.widgetWithText(FilledButton, 'Save'));
    await tester.pumpAndSettle();
    expect(result, 'New title');
  });

  testWidgets('text input dialog enforces UTF-8 byte limit', (tester) async {
    await tester.pumpWidget(
      _localizedApp(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showTextInputDialog(
                  context,
                  title: 'Name',
                  maxLength: 200,
                  maxUtf8Bytes: 6,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '汉汉汉');
    await tester.pump();
    final editable = tester.widget<EditableText>(find.byType(EditableText));
    expect(utf8.encode(editable.controller.text).length, lessThanOrEqualTo(6));
    expect(editable.controller.text, '汉汉');
  });

  testWidgets('pressure curve dialog fits landscape and supports keyboard nudging', (tester) async {
    _setSurface(tester, const Size(640, 360));
    List<Offset>? result;
    await tester.pumpWidget(
      _localizedApp(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await showPressureCurveDialog(
                    context,
                    curve: BrushSettings.defaultCurve,
                    color: Colors.black,
                    title: 'Curve',
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    await tester.ensureVisible(find.byType(AspectRatio).first);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(AspectRatio).first);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    final defaultSum = BrushSettings.defaultCurve.fold<double>(0, (sum, p) => sum + p.dy);
    final resultSum = result!.fold<double>(0, (sum, p) => sum + p.dy);
    expect(resultSum, greaterThan(defaultSum));
  });

  testWidgets('markdown wide preview updates while typing', (tester) async {
    _setSurface(tester, const Size(1280, 900));
    await tester.pumpWidget(
      _localizedApp(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showMarkdownEditor(context, initial: '', title: 'Edit'),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'hello preview');
    await tester.pump();
    final body = tester.widget<MarkdownBody>(find.byType(MarkdownBody));
    expect(body.data, 'hello preview');
    expect(body.softLineBreak, isTrue);
  });

  testWidgets('text style dialog previews rich markdown and stays responsive', (tester) async {
    _setSurface(tester, const Size(360, 800), textScale: 2.0);
    final semantics = tester.ensureSemantics();
    TextStyleSpec? result;
    await tester.pumpWidget(
      _localizedApp(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await showTextStyleDialog(
                    context,
                    initial: const TextStyleSpec(fontSize: 16, lineHeight: 1.5),
                    previewMarkdown: '# Title\n\n**Bold** *em* `code`',
                    previewWidth: 180,
                    previewHeight: 24,
                  );
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.byKey(const ValueKey('text-style-overflow-hint')), findsOneWidget);

    final previewFinder = find.byKey(const ValueKey('text-style-preview'));
    expect(previewFinder, findsOneWidget);
    final previewPaint = tester.widget<CustomPaint>(previewFinder);
    expect(previewPaint.painter, isA<MarkdownTextPainter>());
    final painter = previewPaint.painter! as MarkdownTextPainter;
    expect(painter.markdown, '# Title\n\n**Bold** *em* `code`');
    expect(painter.fontSize, 16);
    expect(painter.opacity, 1);
    expect(painter.fillBlockWidth, isTrue);

    // Semantics derive plain text from the rich model without raw markers.
    final previewSemantics = tester.getSemantics(previewFinder);
    expect(previewSemantics.label, contains('Title'));
    expect(previewSemantics.label, contains('Bold em code'));
    expect(previewSemantics.label, isNot(contains('**')));
    expect(previewSemantics.label, isNot(contains('*em*')));
    expect(previewSemantics.label, isNot(contains('`')));

    // The real preview painter renders rich formatting, not plain text.
    final richPixels = (await tester.runAsync(
      () => _paintMarkdownPainter(painter, const Size(160, 96)),
    ))!;
    final plainPainter = MarkdownTextPainter(
      markdown: plainTextForSemantics(painter.markdown),
      fontSize: painter.fontSize,
      lineHeight: painter.lineHeight,
      color: painter.color,
      align: painter.align,
      opacity: painter.opacity,
      showOverflowMarker: painter.showOverflowMarker,
      fillBlockWidth: painter.fillBlockWidth,
    );
    final plainPixels = (await tester.runAsync(
      () => _paintMarkdownPainter(plainPainter, const Size(160, 96)),
    ))!;
    expect(listEquals(richPixels, plainPixels), isFalse);
    expect(richPixels.any((value) => value != 0), isTrue);

    tester
        .widget<MeowoExpressiveSlider>(find.byKey(const ValueKey('text-style-font-size')))
        .onChanged!(24);
    await tester.pump();
    await tester.ensureVisible(find.byKey(const ValueKey('text-style-align-center')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('text-style-align-center')));
    await tester.pump();
    final updated = tester.widget<CustomPaint>(previewFinder).painter! as MarkdownTextPainter;
    expect(updated.fontSize, 24);
    expect(updated.align, TextAlignment.center);

    // Landscape 200% remains usable and does not throw.
    tester.view.physicalSize = const Size(640, 340);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.ensureVisible(find.byKey(const ValueKey('text-style-apply')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('text-style-apply')));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.fontSize, 24);
    expect(result!.align, TextAlignment.center);
    expect(result!.lineHeight, 1.5);
    semantics.dispose();
  });

  testWidgets('text style dialog overflow check uses rich heading metrics', (tester) async {
    _setSurface(tester, const Size(360, 800));
    await tester.pumpWidget(
      _localizedApp(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showTextStyleDialog(
                  context,
                  initial: const TextStyleSpec(fontSize: 16, lineHeight: 1.5),
                  previewMarkdown: '# Heading',
                  previewWidth: 180,
                  previewHeight: 30,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    // Legacy plain text ("Heading") is 24px tall and would not overflow 30px;
    // the rich heading is ~38px tall, proving shared rich measurement is used.
    expect(find.byKey(const ValueKey('text-style-overflow-hint')), findsOneWidget);
  });

  testWidgets('text style dialog overflow measures the real preview inner width', (tester) async {
    _setSurface(tester, const Size(360, 800));
    String preview = 'Hello world';
    await tester.pumpWidget(
      _localizedApp(
        StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () => showTextStyleDialog(
                  context,
                  initial: const TextStyleSpec(fontSize: 16, lineHeight: 1.5),
                  // A tiny legacy previewWidth must not override the actual
                  // inner width of dialogWidth - 2 * 8px padding.
                  previewMarkdown: preview,
                  previewWidth: 10,
                  previewHeight: 24,
                ),
                child: const Text('open'),
              ),
            ),
            floatingActionButton: TextButton(
              onPressed: () => setState(() {
                preview = 'A' * 200;
              }),
              child: const Text('long'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('text-style-overflow-hint')), findsNothing);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('long'));
    await tester.pump();
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('text-style-overflow-hint')), findsOneWidget);
  });

  testWidgets('image edit dialog works at 200% and rotates 90 degrees', (tester) async {
    _setSurface(tester, const Size(360, 800), textScale: 2.0);
    final recorder = ui.PictureRecorder();
    ui.Canvas(recorder).drawRect(
      const ui.Rect.fromLTWH(0, 0, 100, 60),
      ui.Paint()..color = Colors.blue,
    );
    final image = await recorder.endRecording().toImage(100, 60);
    addTearDown(image.dispose);
    const element = ImageElement(id: 'img1', x: 0, y: 0, w: 200, h: 120, assetId: 'asset');
    ImageEditResult? result;
    await tester.pumpWidget(
      _localizedApp(
        Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: ElevatedButton(
                onPressed: () async {
                  result = await showImageEditorDialog(context, image: image, element: element);
                },
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('Rotate right'));
    await tester.pump();
    await tester.tap(find.widgetWithText(FilledButton, 'Apply'));
    await tester.pumpAndSettle();
    expect(result, isNotNull);
    expect(result!.rotation, 90);
  });
}
