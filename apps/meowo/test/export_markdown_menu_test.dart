import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/editor_bars.dart';

import 'test_helpers.dart';

void main() {
  testWidgets('book reader and editor menus expose Markdown notes export', (tester) async {
    setTestSurface(tester, const Size(1000, 800));
    final harness = (await tester.runAsync(createHarness))!;
    addTearDown(() async => harness.dispose());
    await tester.runAsync(() async {
      await harness.workspace.createDocument(
        title: 'Menu Notes',
        kind: DocumentKind.paged,
      );
      harness.workspace.activeTab!.setReaderMode(true);
    });
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    final l10n = l10nOf(tester);

    expect(find.byKey(const ValueKey('reader-more')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('reader-more')));
    await tester.pumpAndSettle();
    expect(find.text(l10n.exportMarkdown), findsOneWidget);

    await tester.tapAt(const Offset(12, 400));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('reader-annotate')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('reader-more')), findsNothing);
    await tester.tap(
      find.descendant(
        of: find.byType(EditorTopBar),
        matching: find.byTooltip(l10n.export),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text(l10n.exportMarkdown), findsOneWidget);
  });
}
