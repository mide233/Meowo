import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/canvas_ruler.dart';
import 'package:meowo/features/editor/markdown_stats.dart';
import 'package:meowo/features/editor/math_composer_bar.dart';
import 'package:meowo/features/library/cover_studio.dart';
import 'package:meowo/features/library/workspace_health_dialog.dart';
import 'package:meowo/l10n/generated/app_localizations.dart';

import 'test_helpers.dart';

Widget _wrapApp(Widget child) {
  return MaterialApp(
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    supportedLocales: AppLocalizations.supportedLocales,
    home: Scaffold(body: child),
  );
}

void main() {
  group('Sprint 12 Virtual Ruler, STEM Formula Composer, Workspace Health & Cover Studio', () {
    test('CanvasRulerState projects strokes onto top/bottom edges and snaps 15° angles', () {
      const ruler = CanvasRulerState(
        center: Offset(300, 300),
        angleRadians: 0.0,
        length: 400,
        thickness: 40,
      );
      expect(ruler.hitTestBody(const Offset(300, 300)), isTrue);
      expect(ruler.hitTestBody(const Offset(300, 400)), isFalse);

      // Point 5pt above top edge (y = 280 - 5 = 275) snaps to top edge (-1).
      final topHit = ruler.projectDrawingPoint(
        const Offset(320, 275),
        snapMargin: 14,
        penHalfWidth: 2,
      );
      expect(topHit.snapped, isTrue);
      expect(topHit.edgeSign, -1);
      expect(topHit.projected.dx, closeTo(320, 1e-6));
      expect(topHit.projected.dy, closeTo(278, 1e-6));

      // Locked edge stays on top edge even if stylus drifts downward.
      final locked = ruler.projectDrawingPoint(
        const Offset(380, 350),
        lockedEdgeSign: -1,
        penHalfWidth: 2,
      );
      expect(locked.projected.dx, closeTo(380, 1e-6));
      expect(locked.projected.dy, closeTo(278, 1e-6));

      // 15° magnetic detent catches 14° -> 15°.
      final angleSnap = CanvasRulerState.snapAngle(14.0 * math.pi / 180.0);
      expect(angleSnap.snapped, isTrue);
      expect(angleSnap.displayDegrees, closeTo(15.0, 1e-6));
    });

    test('computeMarkdownStats counts CJK + Latin words and skips fenced code headings', () {
      const md = '''
# Linear Algebra
矩阵分解与特征值分析 (eigenvalues).

```python
# Not a heading
print("hello")
```

## Spectral Theorem
### Proof
''';
      final stats = computeMarkdownStats(md);
      expect(stats.cjkCharacters, 10);
      expect(stats.words, greaterThanOrEqualTo(15));
      expect(stats.readingMinutes, 1);
      expect(stats.headings.length, 3);
      expect(stats.headings.map((h) => h.title).toList(), [
        'Linear Algebra',
        'Spectral Theorem',
        'Proof',
      ]);
    });

    test('insertMathSnippet auto-wraps outside math mode and stays raw inside math', () {
      final frac = mathQuickSnippets.firstWhere((s) => s.id == 'frac');
      const outside = TextEditingValue(
        text: 'Result: ',
        selection: TextSelection.collapsed(offset: 8),
      );
      final wrapped = insertMathSnippet(outside, frac);
      expect(wrapped.text, r'Result: $\frac{}{}$');
      expect(wrapped.selection.baseOffset, 8 + 1 + 6);

      const inside = TextEditingValue(
        text: r'$x + $',
        selection: TextSelection.collapsed(offset: 5),
      );
      final raw = insertMathSnippet(inside, frac);
      expect(raw.text, r'$x + \frac{}{}$');

      // Currency "$5" on a prior line and inline code "`$HOME`" do not poison math mode.
      const afterCurrency = TextEditingValue(
        text: 'Price is \$5 and `\$HOME`\nValue: ',
        selection: TextSelection.collapsed(offset: 31),
      );
      expect(isCursorInsideMath(afterCurrency.text, 31), isFalse);
      final wrappedAfterCurrency = insertMathSnippet(afterCurrency, frac);
      expect(wrappedAfterCurrency.text, endsWith(r'Value: $\frac{}{}$'));

      // Mid-line display block (pmatrix) isolates $$ on its own lines.
      final pmatrix = mathQuickSnippets.firstWhere((s) => s.id == 'pmatrix');
      const midLine = TextEditingValue(
        text: 'Matrix: end',
        selection: TextSelection.collapsed(offset: 8),
      );
      final insertedMatrix = insertMathSnippet(midLine, pmatrix);
      expect(
        insertedMatrix.text,
        'Matrix: \n\$\$\n${pmatrix.template}\n\$\$\nend',
      );
    });

    test('computeMarkdownStats strips CRLF closing hashes cleanly', () {
      const crlf = '# Hello World ##\r\nBody text\r\n';
      final stats = computeMarkdownStats(crlf);
      expect(stats.headings.length, 1);
      expect(stats.headings.first.title, 'Hello World');
    });

    testWidgets('VectorNotebookCover never overflows in 54x70 list view at 2x text scale', (tester) async {
      await tester.pumpWidget(
        _wrapApp(
          MediaQuery(
            data: const MediaQueryData(textScaler: TextScaler.linear(2.0)),
            child: Row(
              children: [
                for (final style in DocumentCoverStyle.values)
                  if (style != DocumentCoverStyle.pagePreview)
                    SizedBox(
                      width: 54,
                      height: 70,
                      child: VectorNotebookCover(
                        theme: DocumentCoverTheme(
                          style: style,
                          colorArgb: kCoverStudioPalette.first,
                        ),
                        title: 'Very Long Multi Word Notebook Title That Would Overflow',
                        compact: true,
                      ),
                    ),
              ],
            ),
          ),
        ),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('MathComposerBar switches categories and inserts snippet cleanly', (tester) async {
      final ctrl = TextEditingController();
      addTearDown(ctrl.dispose);
      await tester.pumpWidget(_wrapApp(MathComposerBar(controller: ctrl)));

      await tester.tap(find.byKey(const ValueKey('math-cat-calculus')));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('math-snippet-sum')));
      await tester.pump();
      expect(ctrl.text, contains(r'\sum_{i=1}^{n}'));
    });

    test('DocumentCoverTheme roundtrips JSON and falls back cleanly on corrupt input', () {
      const theme = DocumentCoverTheme(
        style: DocumentCoverStyle.leather,
        colorArgb: 0xFF2F5D50,
      );
      final decoded = DocumentCoverTheme.decode(theme.encode());
      expect(decoded, isNotNull);
      expect(decoded!.style, DocumentCoverStyle.leather);
      expect(decoded.colorArgb, 0xFF2F5D50);
      expect(DocumentCoverTheme.decode('invalid'), isNull);
      expect(
        DocumentCoverTheme.decode(DocumentCoverTheme.defaultPreview.encode()),
        isNull,
      );
    });

    testWidgets('WorkspaceHealthDialog loads native SQLite health and optimizes cleanly', (tester) async {
      final harness = await tester.runAsync(createHarness);
      addTearDown(() async {
        await tester.runAsync(harness!.dispose);
      });
      await tester.runAsync(() async {
        await harness!.workspace.createDocument(
          title: 'Health Test Note',
          kind: DocumentKind.paged,
        );
        await harness.workspace.showLibrary();
      });

      await tester.pumpWidget(
        _wrapApp(
          Builder(
            builder: (context) => ElevatedButton(
              onPressed: () => showWorkspaceHealthDialog(
                context,
                harness!.workspace,
              ),
              child: const Text('Health'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Health'));
      for (var i = 0; i < 25; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pump();
        if (find.text('Database integrity verified').evaluate().isNotEmpty) break;
      }
      expect(find.text('Database integrity verified'), findsOneWidget);
      expect(find.byKey(const ValueKey('workspace-health-optimize-btn')), findsOneWidget);
    });
  });
}
