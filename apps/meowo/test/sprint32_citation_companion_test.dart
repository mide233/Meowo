import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/citation_formatter.dart';
import 'package:meowo/features/editor/citation_sheet.dart';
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
  group('Sprint 32 Academic Citation & Obsidian PKM Bundle Engine', () {
    test('CitationMetadata extracts DOI/year, generates ASCII citekey, and formats all 5 citation styles', () {
      final meta = DocumentMeta(
        id: 'book-1',
        title: 'Color and Light',
        kind: DocumentKind.book,
        createdAt: 1700000000000,
        updatedAt: 1700000000000,
        paper: PaperSpec.fromJson(const {}),
        brushes: BrushSettings.defaults(),
        book: const BookInfo(
          format: 'pdf',
          mime: 'application/pdf',
          assetId: 'a1',
          pageCount: 224,
          title: 'Color & Light: A Guide for the Realist Painter',
          author: 'James Gurney',
          vector: 'svg',
          vectorFallbackReason: '',
          encrypted: false,
        ),
      );

      final cite = CitationMetadata.fromDocument(
        meta,
        pageLabel: '78',
        samplePageText:
            'Published 2010. Reference DOI: 10.1000/xyz123.45. All rights reserved.',
      );
      expect(cite.author, 'James Gurney');
      expect(cite.year, '2010');
      expect(cite.doi, '10.1000/xyz123.45');
      expect(cite.citekey, 'gurney2010color');

      final bib = formatCitation(cite, CitationStyle.bibtex);
      expect(bib, contains('@article{gurney2010color,'));
      expect(bib, contains(r'Color \& Light: A Guide for the Realist Painter'));
      expect(bib, contains('doi = {10.1000/xyz123.45}'));

      final apa = formatCitation(cite, CitationStyle.apa7);
      expect(apa, contains('James Gurney. (2010).'));
      expect(apa, contains('(p. 78).'));
      expect(apa, contains('https://doi.org/10.1000/xyz123.45'));

      final mla = formatCitation(cite, CitationStyle.mla9);
      expect(mla, contains('p. 78.'));

      final ieee = formatCitation(cite, CitationStyle.ieee);
      expect(ieee, contains('doi: 10.1000/xyz123.45.'));

      final chicago = formatCitation(cite, CitationStyle.chicago);
      expect(chicago, contains('p. 78.'));

      final quoted = formatQuotedCitation('Light reveals form.', cite, CitationStyle.apa7);
      expect(quoted, startsWith('> Light reveals form.'));
      expect(quoted, contains('— James Gurney.'));

      // Single-pass BibTeX escaping + DOI normalization + multi-author + historical year!
      const tricky = CitationMetadata(
        title: r'C# $100 Guide_v2 ~ 10^2 \notes',
        author: 'Isaac Newton and Robert Hooke',
        year: '1704',
        doi: 'https://doi.org/10.1000/abc_123',
      );
      expect(tricky.citekey, 'newton1704guide');
      final trickyBib = formatCitation(tricky, CitationStyle.bibtex);
      expect(trickyBib, contains(r'\textbackslash{}notes'));
      expect(trickyBib, isNot(contains(r'\textbackslash\{\}')));
      expect(trickyBib, contains(r'C\# \$100 Guide\_v2 \textasciitilde{} 10\textasciicircum{}2'));
      expect(trickyBib, contains('doi = {10.1000/abc_123}'));
      final trickyApa = formatCitation(tricky, CitationStyle.apa7);
      expect(trickyApa, contains('https://doi.org/10.1000/abc_123'));
      expect(trickyApa, isNot(contains('doi.org/https://')));
    });

    test('buildObsidianResearchMarkdown emits YAML frontmatter, citekey, bookmarks & callouts', () {
      final meta = DocumentMeta(
        id: 'book-2',
        title: 'Physics Notes',
        kind: DocumentKind.book,
        createdAt: 1700000000000,
        updatedAt: 1700000000000,
        paper: PaperSpec.fromJson(const {}),
        brushes: BrushSettings.defaults(),
        book: const BookInfo(
          format: 'pdf',
          mime: 'application/pdf',
          assetId: 'a2',
          pageCount: 10,
          title: 'The Feynman Lectures',
          author: 'Richard Feynman',
          vector: 'svg',
          vectorFallbackReason: '',
          encrypted: false,
        ),
      );
      final cite = CitationMetadata.fromDocument(meta, pageLabel: '12');
      final md = buildObsidianResearchMarkdown(
        meta: meta,
        citation: cite,
        exportedAt: DateTime.utc(2026, 12, 22),
        bookmarks: const [
          (pageIndex: 2, pageLabel: '3', label: 'Conservation of Energy'),
        ],
        pages: const [
          ResearchPageInput(
            pageIndex: 2,
            pageLabel: '3',
            isNotePage: false,
            textBoxes: ['- [ ] Review Hamiltonian\n\$\$H = T + V\$\$'],
            sourceExcerpt: 'Energy is conserved in every isolated system.',
            annotationCount: 2,
          ),
        ],
      );
      expect(md, startsWith('---\ntitle: "The Feynman Lectures"'));
      expect(md, contains('citekey: feynmanfeynman'));
      expect(md, contains('exported: 2026-12-22'));
      expect(md, contains('> [!cite] Citation'));
      expect(md, contains('[[Physics Notes#p3]] (p. 3) — Conservation of Energy'));
      expect(md, contains('> [!note] Card'));
      expect(md, contains('- [ ] Review Hamiltonian'));
      expect(md, contains('> [!quote] Source excerpt (p. 3)'));
    });
  });

  group('Sprint 32 Citation Sheet & Mobile Companion Peek UI', () {
    testWidgets('showCitationSheet switches styles, edits metadata live, and fits 360x800@200%', (tester) async {
      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1.0;
      tester.platformDispatcher.textScaleFactorTestValue = 2.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
        tester.platformDispatcher.clearTextScaleFactorTestValue();
      });

      final harness = (await tester.runAsync(createHarness))!;
      addTearDown(() async => tester.runAsync(harness.dispose));

      final ctrl = (await tester.runAsync(() async {
        final doc = harness.repository.createDocument(
          title: 'Optics Monograph',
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
                onPressed: () => showCitationSheet(ctx, controller: ctrl),
                child: const Text('Open Citation'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open Citation'));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('citation-sheet')), findsOneWidget);
      expect(find.textContaining('@book{'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('citation-author-field')),
        'Isaac Newton',
      );
      await tester.enterText(
        find.byKey(const ValueKey('citation-year-field')),
        '1704',
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('citation-style-apa7')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Isaac Newton.'), findsOneWidget);
      expect(find.textContaining('(1704).'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('showMobileCompanionPeekSheet pins a quick deep-linked note onto companion Study Board without leaving reader', (tester) async {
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
      await tester.runAsync(() async {
        // Trigger send directly through the sheet button.
      });
      await tester.tap(find.byKey(const ValueKey('companion-peek-send')));
      await tester.pumpAndSettle();

      // Companion board now exists and shows the newly pinned card!
      expect(
        find.textContaining('Eigenvalues represent scaling factors'),
        findsOneWidget,
      );
      expect(find.byKey(const ValueKey('companion-peek-open-full')), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
