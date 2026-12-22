import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/companion_peek_sheet.dart';
import 'package:meowo/l10n/l10n.dart';
import 'package:meowo/ui/theme.dart';

import 'test_helpers.dart';

Widget _localizedApp(Widget home) {
  return MaterialApp(
    locale: const Locale('en'),
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    theme: MeowoTheme.light(),
    home: home,
  );
}

void main() {
  group('Mobile Companion Peek UI', () {
    testWidgets(
      'showMobileCompanionPeekSheet pins a quick deep-linked note onto companion Study Board without leaving reader',
      (tester) async {
        final harness = (await tester.runAsync(createHarness))!;
        addTearDown(() async => tester.runAsync(harness.dispose));

        final ctrl = (await tester.runAsync(() async {
          final doc = harness.repository.createDocument(
            title: 'Linear Algebra',
            kind: DocumentKind.paged,
            background: PageBackground.blank,
          );
          await harness.workspace.refresh();
          await harness.workspace.openDocument(doc.document.id);
          return harness.workspace.activeTab!;
        }))!;

        await tester.pumpWidget(
          _localizedApp(
            Scaffold(
              body: Builder(
                builder: (ctx) => TextButton(
                  onPressed: () => showMobileCompanionPeekSheet(
                    ctx,
                    workspace: harness.workspace,
                    bookController: ctrl,
                  ),
                  child: const Text('Open Peek'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Peek'));
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('mobile-companion-peek-sheet')),
          findsOneWidget,
        );
        await tester.enterText(
          find.byKey(const ValueKey('companion-peek-input')),
          'Eigenvalues represent scaling factors',
        );
        await tester.pump();
        await tester.tap(find.byKey(const ValueKey('companion-peek-send')));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Eigenvalues represent scaling factors'),
          findsOneWidget,
        );
        expect(tester.takeException(), isNull);
      },
    );
  });
}
