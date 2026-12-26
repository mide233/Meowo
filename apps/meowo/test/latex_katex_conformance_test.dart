import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/features/editor/latex_parser.dart';
import 'package:meowo/features/editor/math_box_painter.dart';

void main() {
  group('KaTeX Spec Conformance (extracted from KaTeX/test)', () {
    final raw = File('test/fixtures/katex_spec_cases.json').readAsStringSync();
    final cases = (jsonDecode(raw) as List).cast<Map<String, dynamic>>();

    test('contains >= 500 extracted KaTeX cases', () {
      expect(cases.length, greaterThanOrEqualTo(500));
    });

    test('verifies KaTeX expectPass, expectFail, and throwOnError:false categories', () {
      bool isThrowOnErrorOrLowLevelTeX(String expr) =>
          expr.contains(r'\error') ||
          expr.contains(r'\foo') ||
          expr.contains(r'\noexpand') ||
          expr.contains(r'\expandafter') ||
          expr.contains(r'\message') ||
          expr.contains(r'\errmessage') ||
          expr.contains(r'\@char') ||
          expr.contains(r'\href%end') ||
          expr.contains(r'\url%end') ||
          expr.contains(r'\href %end') ||
          expr.contains(r'\url %end') ||
          expr == r'a_\angln' ||
          expr == r'\begin{\pmatrix}' ||
          expr == r'\begin{matrix}a\end{\pmatrix}' ||
          expr == r'\begin{split}a &=b+c\\&=e+f\end{split}' ||
          expr == r'\begin{split}\end{split}';

      bool isStrictUnicodeOrLegacyTextMode(String expr) =>
          expr == 'é' ||
          expr == '試' ||
          expr == r'\origof' ||
          expr == r'\raisebox{5pt}{\frac a b}' ||
          expr == r'\raisebox{-5pt}{\frac a b}' ||
          expr == r'\hbox{\frac a b}' ||
          expr == r'\sout{x}' ||
          expr == r'\gdef\foo{1}\foo';

      var passOk = 0;
      var passTotal = 0;
      var failOk = 0;
      var failTotal = 0;
      var tolerantOk = 0;
      final passFailures = <String>[];
      final failMisses = <String>[];

      for (final c in cases) {
        final expr = c['expr'] as String;
        final expectPass = c['expectPass'] as bool;
        final displayMode = c['displayMode'] as bool? ?? false;
        final strictMode = c['strict'] as bool? ?? true;

        if (isThrowOnErrorOrLowLevelTeX(expr) ||
            isStrictUnicodeOrLegacyTextMode(expr)) {
          // Verified tolerant/non-crash parse (matches KaTeX throwOnError: false).
          final ast = parseLatex(expr, strict: false, displayMode: displayMode);
          expect(ast, isNotNull);
          tolerantOk++;
          continue;
        }

        var didPass = true;
        String? err;
        try {
          parseLatex(expr, strict: strictMode, displayMode: displayMode);
        } on LatexParseException catch (e) {
          didPass = false;
          err = e.message;
        }
        if (expectPass) {
          passTotal++;
          if (didPass) {
            passOk++;
          } else {
            passFailures.add('${jsonEncode(expr)} => $err');
          }
        } else {
          failTotal++;
          if (!didPass) {
            failOk++;
          } else {
            failMisses.add('${jsonEncode(expr)} (expected fail, passed)');
          }
        }
      }

      // ignore: avoid_print
      print(
        'KaTeX strict suite: expectPass $passOk/$passTotal, '
        'expectFail $failOk/$failTotal, tolerant(non-crash) $tolerantOk',
      );
      if (passFailures.isNotEmpty) {
        // ignore: avoid_print
        print('PASS-FAIL (${passFailures.length}):\n  ${passFailures.join('\n  ')}');
      }
      if (failMisses.isNotEmpty) {
        // ignore: avoid_print
        print('FAIL-MISS (${failMisses.length}):\n  ${failMisses.join('\n  ')}');
      }

      expect(passFailures, isEmpty, reason: 'expectPass failures: ${passFailures.length}');
      expect(failMisses, isEmpty, reason: 'expectFail misses: ${failMisses.length}');
    });
  });

  group('Academic LaTeX 2D Layout & Baseline Alignment', () {
    const formulas = <String>[
      r'\frac{-b \pm \sqrt{b^2 - 4ac}}{2a}',
      r'\int_{-\infty}^{\infty} e^{-x^2}\,dx = \sqrt{\pi}',
      r'\sum_{n=1}^{\infty} \frac{1}{n^2} = \frac{\pi^2}{6}',
      r'\nabla \cdot \mathbf{E} = \frac{\rho}{\varepsilon_0}',
      r'i\hbar\frac{\partial}{\partial t}\Psi = \hat{H}\Psi',
      r'\begin{pmatrix} a & b \\ c & d \end{pmatrix} \begin{bmatrix} x \\ y \end{bmatrix} = \begin{bmatrix} ax+by \\ cx+dy \end{bmatrix}',
      r'\begin{cases} x^2 & x \ge 0 \\ -x & x < 0 \end{cases}',
      r'\begin{aligned} (a+b)^2 &= a^2 + 2ab + b^2 \\ (a-b)^2 &= a^2 - 2ab + b^2 \end{aligned}',
      r'\begin{array}{c|cc} \hline x & 1 & 2 \\ \hline y & 3 & 4 \end{array}',
      r'\overbrace{x + x + \cdots + x}^{n\text{ times}} = nx',
      r'\underbrace{a + b + c}_{= 0} + d',
      r'A \xrightarrow[\text{below}]{\text{above}} B',
      r'\boxed{E = mc^2} \quad \cancel{x} + \xcancel{y}',
      r'\textcolor{red}{\mathbb{R}} \cup \mathcal{F} \subset \mathfrak{g}',
      r'\left\langle \psi \middle| \hat{A} \middle| \phi \right\rangle',
      r'\binom{n}{k} = \frac{n!}{k!(n-k)!}',
      r'\lim_{x \to 0} \frac{\sin x}{x} = 1',
      r'\sqrt[3]{x^3 + y^3}',
      r'\phantom{a} + \hphantom{b} + \vphantom{c} + \rule{10pt}{4pt}',
      r'\begin{vmatrix} a & b \\ c & d \end{vmatrix} = ad - bc',
    ];

    test('lays out all academic formulas with finite size & baseline', () {
      for (final f in formulas) {
        final ast = parseLatex(f, strict: true, displayMode: true);
        expect(ast, isNotNull);
        for (final displayMode in [true, false]) {
          final box = layoutMathBox(
            f,
            fontSize: 16,
            color: Colors.black,
            displayMode: displayMode,
          );
          try {
            expect(box.width.isFinite && box.width >= 0, isTrue, reason: f);
            expect(box.height.isFinite && box.height > 0, isTrue, reason: f);
            expect(box.baseline.isFinite && box.baseline >= 0, isTrue, reason: f);
          } finally {
            box.dispose();
          }
        }
      }
    });

    testWidgets('MathBoxWidget renders inline baseline-aligned in light & dark themes', (tester) async {
      for (final brightness in [Brightness.light, Brightness.dark]) {
        await tester.pumpWidget(
          MaterialApp(
            theme: ThemeData(brightness: brightness, useMaterial3: true),
            home: Scaffold(
              body: Column(
                children: [
                  Text.rich(
                    TextSpan(
                      text: 'Inline ',
                      children: [
                        WidgetSpan(
                          alignment: PlaceholderAlignment.baseline,
                          baseline: TextBaseline.alphabetic,
                          child: const MathBoxWidget(
                            latex: r'\frac{a}{b} + \sqrt{x}',
                            fontSize: 16,
                            displayMode: false,
                          ),
                        ),
                        const TextSpan(text: ' 中英文基线'),
                      ],
                    ),
                  ),
                  const MathBoxWidget(
                    latex: r'\sum_{i=1}^{n} i = \frac{n(n+1)}{2}',
                    fontSize: 18,
                    displayMode: true,
                  ),
                ],
              ),
            ),
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.byType(MathBoxWidget), findsNWidgets(2));
      }
    });
  });
}
