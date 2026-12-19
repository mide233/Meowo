import 'dart:convert';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/image_edit_dialog.dart';
import 'package:meowo/features/editor/markdown_dialog.dart';
import 'package:meowo/features/editor/pressure_curve_dialog.dart';
import 'package:meowo/l10n/l10n.dart';
import 'package:meowo/ui/input_dialog.dart';
import 'package:meowo/ui/theme.dart';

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
