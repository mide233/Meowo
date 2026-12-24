import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/markdown_text.dart';
import 'package:meowo/features/editor/wiki_link_helper.dart';
import 'package:meowo/l10n/generated/app_localizations.dart';

import 'test_helpers.dart';

void main() {
  group('Sprint 17 Page-Anchored Deep Wiki-Links, Peek Sheet & Split View', () {
    test('parseWikiLinkTarget & formatters handle #pN and literal # titles cleanly', () {
      final anchored = parseWikiLinkTarget('Linear Algebra#p12');
      expect(anchored.title, 'Linear Algebra');
      expect(anchored.pageIndex, 11);
      expect(anchored.pageLabel, 'p.12');
      expect(
        formatWikiLinkDisplayLabel('Linear Algebra#p12'),
        'Linear Algebra · p.12',
      );
      expect(
        formatWikiLinkDisplayLabel('Linear Algebra#p12', alias: 'Thm 3'),
        'Thm 3',
      );

      // Literal '#' in title is preserved both with and without page anchor!
      final csharp = parseWikiLinkTarget('C# Basics');
      expect(csharp.title, 'C# Basics');
      expect(csharp.pageIndex, isNull);
      final csharpPage = parseWikiLinkTarget('C# Basics#p2');
      expect(csharpPage.title, 'C# Basics');
      expect(csharpPage.pageIndex, 1);
      expect(csharpPage.pageLabel, 'p.2');

      // Invalid page anchors (#p0, #sec) stay part of literal title.
      expect(parseWikiLinkTarget('Notes#p0').pageIndex, isNull);
      expect(parseWikiLinkTarget('Issue #42').title, 'Issue #42');

      // Copy page link formatter strips backticks & illegal chars cleanly.
      expect(formatPageWikiLink('Color & Light', 77), '[[Color & Light#p78]]');
      expect(formatPageWikiLink('C++ `span` Guide', 2), '[[C++ span Guide#p3]]');
      expect(
        formatPageWikiLink('Infinite Board', 0, isInfinite: true),
        '[[Infinite Board]]',
      );

      // Canvas Markdown parser formats anchored links cleanly while preserving full target.
      final doc = parseMarkdownDocument('Read [[Linear Algebra#p12]]');
      final para = doc.blocks.single as MarkdownParagraphBlock;
      final link = para.inlines.firstWhere((i) => i.isWikiLink);
      expect(link.text, '→ Linear Algebra · p.12');
      expect(link.wikiLinkTarget, 'Linear Algebra#p12');
    });

    testWidgets(
      'showWikiLinkPeekSheet adapts to wide Split View vs narrow phone, infinite boards, literal #p2 titles & create',
      (tester) async {
        final harness = await tester.runAsync(createHarness);
        addTearDown(() async {
          await tester.runAsync(harness!.dispose);
        });

        late String sourceId;
        late String targetId;
        late String literalId;
        await tester.runAsync(() async {
          // 2-page target document with distinct text on page 2.
          await harness!.workspace.createDocument(
            title: 'Reference Book',
            kind: DocumentKind.paged,
          );
          final targetCtrl = harness.workspace.activeTab!;
          targetId = targetCtrl.documentId;
          targetCtrl.addTextBox('Page one intro text.', center: const Offset(160, 120), infinite: false);
          targetCtrl.addPageAfterCurrent();
          targetCtrl.addTextBox('Eigenvalue decomposition proof on page two.', center: const Offset(160, 120), infinite: false);
          expect(await targetCtrl.flush(), isTrue);

          // Infinite board (should never show "Page 1 of 1").
          await harness.workspace.createDocument(
            title: 'Mind Map',
            kind: DocumentKind.infinite,
          );

          // Literal title ending with #p2.
          await harness.workspace.createDocument(
            title: 'Sprint #p2',
            kind: DocumentKind.paged,
          );
          literalId = harness.workspace.activeTab!.documentId;
          harness.workspace.activeTab!.addTextBox('Literal sprint body.', center: const Offset(160, 120), infinite: false);
          expect(await harness.workspace.activeTab!.flush(), isTrue);

          // Primary study note.
          await harness.workspace.createDocument(
            title: 'My Study Note',
            kind: DocumentKind.paged,
          );
          sourceId = harness.workspace.activeTab!.documentId;
          await harness.workspace.refresh();
        });

        // 1. Wide viewport (>= 680dp): Split view is shown and opens at page 2!
        tester.view.physicalSize = const Size(1024, 768);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.reset);

        Future<void> pumpHost(String target) async {
          await tester.pumpWidget(
            MaterialApp(
              localizationsDelegates: AppLocalizations.localizationsDelegates,
              supportedLocales: AppLocalizations.supportedLocales,
              home: Scaffold(
                body: Builder(
                  builder: (ctx) => Center(
                    child: ElevatedButton(
                      onPressed: () => showWikiLinkPeekSheet(
                        ctx,
                        harness!.workspace,
                        target,
                        currentDocumentId: sourceId,
                      ),
                      child: const Text('Peek'),
                    ),
                  ),
                ),
              ),
            ),
          );
        }

        await pumpHost('Reference Book#p2');
        await tester.tap(find.text('Peek'));
        await tester.pumpAndSettle();

        expect(find.byKey(const ValueKey('wikilink-peek-sheet')), findsOneWidget);
        expect(find.text('Reference Book'), findsOneWidget);
        expect(find.text('Page 2 of 2'), findsOneWidget);
        expect(
          find.textContaining('Eigenvalue decomposition proof on page two.'),
          findsOneWidget,
        );
        expect(find.byKey(const ValueKey('wikilink-peek-split')), findsOneWidget);

        await tester.tap(find.byKey(const ValueKey('wikilink-peek-split')));
        await tester.pumpAndSettle();

        expect(harness!.workspace.activeTab?.documentId, sourceId);
        expect(harness.workspace.secondaryTab?.documentId, targetId);
        expect(harness.workspace.secondaryTab?.pageIndex, 1);

        // Opening the current secondaryTab as primary must clear secondaryTab (no zombie split).
        await tester.runAsync(() async {
          await harness.workspace.openDocument(targetId);
        });
        expect(harness.workspace.activeTab?.documentId, targetId);
        expect(harness.workspace.secondaryTab, isNull);

        // Switch back to sourceId for narrow-phone & infinite checks.
        await tester.runAsync(() async {
          await harness.workspace.openDocument(sourceId);
        });

        // 2. Narrow phone (< 680dp): Split view button MUST be hidden!
        tester.view.physicalSize = const Size(360, 800);
        await pumpHost('Reference Book#p2');
        await tester.tap(find.text('Peek'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('wikilink-peek-open')), findsOneWidget);
        expect(find.byKey(const ValueKey('wikilink-peek-split')), findsNothing);
        Navigator.of(tester.element(find.byKey(const ValueKey('wikilink-peek-sheet')))).pop();
        await tester.pumpAndSettle();

        // 3. Infinite canvas: no "Page 1 of 1" badge!
        await pumpHost('Mind Map');
        await tester.tap(find.text('Peek'));
        await tester.pumpAndSettle();
        expect(find.text('Mind Map'), findsOneWidget);
        expect(find.textContaining('Page 1'), findsNothing);
        Navigator.of(tester.element(find.byKey(const ValueKey('wikilink-peek-sheet')))).pop();
        await tester.pumpAndSettle();

        // 4. Literal "Sprint #p2" resolves directly to literalId!
        await pumpHost('Sprint #p2');
        await tester.tap(find.text('Peek'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Literal sprint body.'), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('wikilink-peek-open')));
        await tester.pumpAndSettle();
        expect(harness.workspace.activeTab?.documentId, literalId);

        // 5. Missing target: Peek sheet offers "Create note" and creates cleanly!
        await pumpHost('Brand New Topic#p3');
        await tester.tap(find.text('Peek'));
        await tester.pumpAndSettle();
        expect(find.byKey(const ValueKey('wikilink-peek-create')), findsOneWidget);
        await tester.tap(find.byKey(const ValueKey('wikilink-peek-create')));
        await tester.pumpAndSettle();
        expect(harness.workspace.activeTab?.meta.title, 'Brand New Topic');
      },
    );
  });
}
