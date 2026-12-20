import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Tristate;

import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/export_models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/features/editor/editor_controller.dart';
import 'package:meowo/features/editor/pdf_export_scope.dart';
import 'package:meowo/l10n/generated/app_localizations_en.dart';
import 'package:meowo/l10n/generated/app_localizations_zh.dart';
import 'package:meowo/l10n/l10n.dart';
import 'package:meowo/ui/theme.dart';

import 'test_helpers.dart';

PdfExportPageSnapshot _page(
  int index, {
  bool note = false,
  int annotations = 0,
}) => PdfExportPageSnapshot(
  id: 'p$index',
  isNotePage: note,
  annotationCount: annotations,
);

List<PdfExportPageSnapshot> _samplePages() => [
  _page(0, annotations: 2),
  _page(1, note: true),
  _page(2, annotations: 1),
  _page(3, note: true),
  _page(4),
  _page(5, annotations: 3),
];

const _sampleBookmarks = <String>{'p4', 'p1'};

class _DialogProbe {
  List<int>? value;
  bool completed = false;
  Object? error;
}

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

Widget _localizedApp(Widget home, {Locale locale = const Locale('en')}) {
  return MaterialApp(
    locale: locale,
    supportedLocales: AppLocalizations.supportedLocales,
    localizationsDelegates: AppLocalizations.localizationsDelegates,
    theme: MeowoTheme.light(),
    home: home,
  );
}

Future<_DialogProbe> _openScopeDialog(
  WidgetTester tester, {
  required List<PdfExportPageSnapshot> pages,
  Set<String> bookmarkedPageIds = const <String>{},
  int currentIndex = 0,
  Locale locale = const Locale('en'),
  Size size = const Size(800, 700),
  double textScale = 1.0,
}) async {
  _setSurface(tester, size, textScale: textScale);
  final probe = _DialogProbe();
  await tester.pumpWidget(
    _localizedApp(
      Scaffold(
        body: Builder(
          builder: (context) => Center(
            child: ElevatedButton(
              key: const ValueKey('open-export-scope-dialog'),
              onPressed: () async {
                try {
                  final result = await showPdfExportScopeDialog(
                    context,
                    pages: pages,
                    bookmarkedPageIds: bookmarkedPageIds,
                    currentIndex: currentIndex,
                  );
                  probe.value = result;
                } catch (error) {
                  probe.error = error;
                }
                probe.completed = true;
              },
              child: const Text('open'),
            ),
          ),
        ),
      ),
      locale: locale,
    ),
  );
  await tester.tap(find.byKey(const ValueKey('open-export-scope-dialog')));
  await tester.pumpAndSettle();
  return probe;
}

ChoiceChip _chip(WidgetTester tester, PdfExportScope scope) {
  return tester.widget<ChoiceChip>(
    find.byKey(pdfExportScopeChipKey(scope)),
  );
}

void _expectChipLabel(
  WidgetTester tester,
  PdfExportScope scope,
  String label,
) {
  expect(
    find.descendant(
      of: find.byKey(pdfExportScopeChipKey(scope)),
      matching: find.text(label),
    ),
    findsOneWidget,
    reason: '$scope should show "$label"',
  );
}

Future<void> _tapChip(
  WidgetTester tester,
  PdfExportScope scope,
) async {
  final finder = find.byKey(pdfExportScopeChipKey(scope));
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<TestHarness> _newHarness(WidgetTester tester) async {
  final harness = (await tester.runAsync(createHarness))!;
  addTearDown(() async {
    await harness.dispose();
  });
  return harness;
}

Future<void> _submitDialog(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(kPdfExportSubmitKey));
  await tester.pumpAndSettle();
  await tester.tap(find.byKey(kPdfExportSubmitKey));
  await tester.pumpAndSettle();
}

Future<void> _openExportScopeFromEditor(
  WidgetTester tester,
  AppLocalizations l10n,
) async {
  await tester.tap(find.byTooltip(l10n.export));
  await tester.pumpAndSettle();
  await tester.tap(find.text(l10n.exportPdf));
  await tester.pumpAndSettle();
  expect(find.byType(PdfExportScopeDialog), findsOneWidget);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('resolvePdfExportScope', () {
    test('resolves all, current and custom scopes with sorted unique indexes', () {
      final pages = _samplePages();
      expect(
        resolvePdfExportScope(scope: PdfExportScope.all, pages: pages),
        [0, 1, 2, 3, 4, 5],
      );
      expect(
        resolvePdfExportScope(
          scope: PdfExportScope.current,
          pages: pages,
          currentIndex: 2,
        ),
        [2],
      );
      expect(
        resolvePdfExportScope(
          scope: PdfExportScope.current,
          pages: pages,
          currentIndex: 6,
        ),
        isEmpty,
      );
      expect(
        resolvePdfExportScope(
          scope: PdfExportScope.current,
          pages: pages,
          currentIndex: -1,
        ),
        isEmpty,
      );
      expect(
        resolvePdfExportScope(scope: PdfExportScope.current, pages: pages),
        isEmpty,
      );
      expect(
        resolvePdfExportScope(
          scope: PdfExportScope.custom,
          pages: pages,
          customIndexes: const [4, 1, 1, 0, 99, -3],
        ),
        [0, 1, 4],
      );
      expect(
        resolvePdfExportScope(
          scope: PdfExportScope.custom,
          pages: pages,
          customRange: '5-6, 2, 2',
        ),
        [1, 4, 5],
      );
      expect(
        resolvePdfExportScope(
          scope: PdfExportScope.custom,
          pages: pages,
          customIndexes: const [2, 0],
          customRange: '6',
        ),
        [5],
        reason: 'customRange takes precedence when both are provided',
      );
      expect(
        resolvePdfExportScope(
          scope: PdfExportScope.custom,
          pages: pages,
        ),
        isEmpty,
      );
      // Existing parser remains unchanged and reusable.
      expect(parsePageRange('8, 1-2', 10), [0, 1, 7]);
    });

    test('reports empty scopes and malformed custom ranges cleanly', () {
      final pages = _samplePages();
      expect(
        () => resolvePdfExportScope(
          scope: PdfExportScope.custom,
          pages: pages,
          customRange: '',
        ),
        throwsA(
          isA<PageRangeFormatException>().having(
            (error) => error.code,
            'code',
            'empty',
          ),
        ),
      );
      expect(
        () => resolvePdfExportScope(
          scope: PdfExportScope.custom,
          pages: pages,
          customRange: '1-7',
        ),
        throwsA(
          isA<PageRangeFormatException>()
              .having((error) => error.code, 'code', 'out_of_bounds')
              .having((error) => error.page, 'page', 7)
              .having((error) => error.total, 'total', 6),
        ),
      );
      const emptyPages = <PdfExportPageSnapshot>[];
      for (final scope in [
        PdfExportScope.all,
        PdfExportScope.current,
        PdfExportScope.annotated,
        PdfExportScope.notes,
        PdfExportScope.bookmarked,
      ]) {
        expect(
          resolvePdfExportScope(
            scope: scope,
            pages: emptyPages,
            currentIndex: 0,
            bookmarkedPageIds: const {'p0'},
          ),
          isEmpty,
          reason: '$scope on an empty document',
        );
      }
      expect(
        resolvePdfExportScope(
          scope: PdfExportScope.custom,
          pages: emptyPages,
          customIndexes: const [0, 1],
        ),
        isEmpty,
      );
      expect(
        () => resolvePdfExportScope(
          scope: PdfExportScope.custom,
          pages: emptyPages,
          customRange: '1',
        ),
        throwsA(
          isA<PageRangeFormatException>().having(
            (error) => error.code,
            'code',
            'no_export_pages',
          ),
        ),
      );
    });

    test('filters annotated, note and bookmarked page snapshots', () {
      final pages = [
        _page(0, annotations: 2),
        _page(1, note: true),
        _page(2, annotations: 1),
        _page(3, note: true, annotations: 0),
        _page(4, annotations: -1),
        _page(5, annotations: 3),
      ];
      expect(
        resolvePdfExportScope(scope: PdfExportScope.annotated, pages: pages),
        [0, 2, 5],
      );
      expect(
        resolvePdfExportScope(scope: PdfExportScope.notes, pages: pages),
        [1, 3],
      );
      expect(
        resolvePdfExportScope(
          scope: PdfExportScope.bookmarked,
          pages: pages,
          bookmarkedPageIds: const {'p4', 'p1', 'missing', 'p99'},
        ),
        [1, 4],
      );
      final duplicateBookmarks = <String>{'p4', 'p1', 'missing'}..add('p1');
      expect(
        resolvePdfExportScope(
          scope: PdfExportScope.bookmarked,
          pages: pages,
          bookmarkedPageIds: duplicateBookmarks,
        ),
        [1, 4],
        reason: 'duplicate bookmark IDs resolve once in page order',
      );
      expect(
        resolvePdfExportScope(
          scope: PdfExportScope.bookmarked,
          pages: pages,
          bookmarkedPageIds: const <String>{},
        ),
        isEmpty,
      );
      expect(
        resolvePdfExportScope(
          scope: PdfExportScope.annotated,
          pages: [_page(0), _page(1, annotations: 0)],
        ),
        isEmpty,
      );
      expect(
        resolvePdfExportScope(
          scope: PdfExportScope.notes,
          pages: [_page(0), _page(1)],
        ),
        isEmpty,
      );
      final summary = PageSummary(
        id: 'summary-page',
        index: 4,
        width: 595,
        height: 842,
        background: PageBackground.blank,
        isNotePage: true,
        sourceIndex: null,
        sourceAssetId: null,
        hasBody: false,
        annotationCount: 3,
      );
      final snapshot = PdfExportPageSnapshot.fromPage(summary);
      expect(snapshot.id, 'summary-page');
      expect(snapshot.isNotePage, isTrue);
      expect(snapshot.annotationCount, 3);
    });
  });

  testWidgets('dialog shows scope counts, keys, selection and accessibility', (
    tester,
  ) async {
    final pages = _samplePages();
    final semantics = tester.ensureSemantics();
    await _openScopeDialog(
      tester,
      pages: pages,
      bookmarkedPageIds: _sampleBookmarks,
      currentIndex: 2,
    );
    final l10n = AppLocalizationsEn();
    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text(l10n.exportPdfTitle), findsOneWidget);
    expect(find.text(l10n.exportPdfRangeBody), findsOneWidget);
    expect(find.byKey(kPdfExportRangeFieldKey), findsNothing);
    expect(find.byKey(kPdfExportSubmitKey), findsOneWidget);
    expect(find.byKey(kPdfExportCancelKey), findsOneWidget);

    _expectChipLabel(tester, PdfExportScope.all, 'All pages (6)');
    _expectChipLabel(tester, PdfExportScope.current, 'Current page (3)');
    _expectChipLabel(tester, PdfExportScope.custom, 'Custom range');
    _expectChipLabel(tester, PdfExportScope.annotated, 'Annotated pages (3)');
    _expectChipLabel(tester, PdfExportScope.notes, 'Note pages (2)');
    _expectChipLabel(
      tester,
      PdfExportScope.bookmarked,
      'Bookmarked pages (2)',
    );
    expect(_chip(tester, PdfExportScope.all).selected, isTrue);
    for (final scope in PdfExportScope.values.where(
      (scope) => scope != PdfExportScope.all,
    )) {
      expect(_chip(tester, scope).selected, isFalse, reason: '$scope');
      expect(_chip(tester, scope).onSelected, isNotNull, reason: '$scope');
    }

    final allNode = tester.getSemantics(
      find.byKey(pdfExportScopeChipKey(PdfExportScope.all)),
    );
    expect(allNode.label, contains('All pages (6)'));
    expect(
      allNode.getSemanticsData().flagsCollection.isSelected,
      Tristate.isTrue,
    );
    final annotatedNode = tester.getSemantics(
      find.byKey(pdfExportScopeChipKey(PdfExportScope.annotated)),
    );
    expect(annotatedNode.label, contains('Annotated pages (3)'));
    expect(
      annotatedNode.getSemanticsData().hasAction(SemanticsAction.tap),
      isTrue,
    );

    await _tapChip(tester, PdfExportScope.notes);
    expect(_chip(tester, PdfExportScope.notes).selected, isTrue);
    expect(_chip(tester, PdfExportScope.all).selected, isFalse);
    semantics.dispose();
  });

  testWidgets('dialog disables zero-count scopes and reports empty selection', (
    tester,
  ) async {
    final plainPages = [_page(0), _page(1)];
    await _openScopeDialog(tester, pages: plainPages, currentIndex: 1);
    for (final scope in [
      PdfExportScope.annotated,
      PdfExportScope.notes,
      PdfExportScope.bookmarked,
    ]) {
      expect(_chip(tester, scope).onSelected, isNull, reason: '$scope disabled');
      expect(_chip(tester, scope).selected, isFalse, reason: '$scope');
      await tester.tap(
        find.byKey(pdfExportScopeChipKey(scope)),
        warnIfMissed: false,
      );
      await tester.pumpAndSettle();
      expect(_chip(tester, scope).selected, isFalse, reason: '$scope');
      expect(_chip(tester, PdfExportScope.all).selected, isTrue);
    }
    final semantics = tester.ensureSemantics();
    final disabledNode = tester.getSemantics(
      find.byKey(pdfExportScopeChipKey(PdfExportScope.bookmarked)),
    );
    expect(
      disabledNode.getSemanticsData().hasAction(SemanticsAction.tap),
      isFalse,
    );
    semantics.dispose();

    final l10n = AppLocalizationsEn();
    await _tapChip(tester, PdfExportScope.custom);
    await tester.ensureVisible(find.byKey(kPdfExportRangeFieldKey));
    await tester.enterText(find.byKey(kPdfExportRangeFieldKey), '   ');
    await tester.tap(find.byKey(kPdfExportSubmitKey));
    await tester.pumpAndSettle();
    expect(find.byType(PdfExportScopeDialog), findsOneWidget);
    expect(find.text(l10n.exportRangeEmpty), findsOneWidget);
    await tester.tap(find.byKey(kPdfExportCancelKey));
    await tester.pumpAndSettle();
    expect(find.byType(PdfExportScopeDialog), findsNothing);

    // An empty document disables counted scopes and localizes the failure.
    await _openScopeDialog(
      tester,
      pages: const [],
      currentIndex: 0,
    );
    expect(_chip(tester, PdfExportScope.all).onSelected, isNull);
    expect(_chip(tester, PdfExportScope.current).onSelected, isNull);
    await tester.tap(find.byKey(kPdfExportSubmitKey));
    await tester.pumpAndSettle();
    expect(find.byType(PdfExportScopeDialog), findsOneWidget);
    expect(find.text(l10n.exportRangeNoExportPages), findsOneWidget);
    expect(find.byKey(kPdfExportRangeErrorKey), findsOneWidget);
  });

  testWidgets('dialog returns sorted indexes for every export scope', (
    tester,
  ) async {
    final pages = _samplePages();
    final cases = <(PdfExportScope, List<int>)>[
      (PdfExportScope.all, [0, 1, 2, 3, 4, 5]),
      (PdfExportScope.current, [2]),
      (PdfExportScope.annotated, [0, 2, 5]),
      (PdfExportScope.notes, [1, 3]),
      (PdfExportScope.bookmarked, [1, 4]),
    ];
    for (final (scope, expected) in cases) {
      final probe = await _openScopeDialog(
        tester,
        pages: pages,
        bookmarkedPageIds: _sampleBookmarks,
        currentIndex: 2,
      );
      if (scope != PdfExportScope.all) {
        await _tapChip(tester, scope);
      }
      await _submitDialog(tester);
      expect(probe.error, isNull, reason: '$scope');
      expect(probe.completed, isTrue, reason: '$scope');
      expect(probe.value, expected, reason: '$scope');
      expect(find.byType(PdfExportScopeDialog), findsNothing);
    }

    // Custom range reuses parsePageRange and reports localized errors.
    final l10n = AppLocalizationsEn();
    final probe = await _openScopeDialog(
      tester,
      pages: pages,
      bookmarkedPageIds: _sampleBookmarks,
      currentIndex: 2,
    );
    await _tapChip(tester, PdfExportScope.custom);
    await tester.enterText(find.byKey(kPdfExportRangeFieldKey), '9');
    await _submitDialog(tester);
    expect(probe.completed, isFalse);
    expect(find.byType(PdfExportScopeDialog), findsOneWidget);
    expect(find.text(l10n.exportRangeOutOfBounds(9, 6)), findsOneWidget);
    await tester.enterText(find.byKey(kPdfExportRangeFieldKey), '5-6, 2, 2');
    await _submitDialog(tester);
    expect(probe.error, isNull);
    expect(probe.completed, isTrue);
    expect(probe.value, [1, 4, 5]);
    expect(find.byType(PdfExportScopeDialog), findsNothing);
  });

  testWidgets('dialog cancels without mutating input and uses snapshots', (
    tester,
  ) async {
    final pages = List<PdfExportPageSnapshot>.of(_samplePages());
    final bookmarks = <String>{'p4', 'p1'};
    final originalPages = List<PdfExportPageSnapshot>.of(pages);
    final originalBookmarks = Set<String>.of(bookmarks);
    final probe = await _openScopeDialog(
      tester,
      pages: pages,
      bookmarkedPageIds: bookmarks,
      currentIndex: 2,
    );
    expect(pages, originalPages);
    expect(bookmarks, originalBookmarks);
    await tester.tap(find.byKey(kPdfExportCancelKey));
    await tester.pumpAndSettle();
    expect(probe.completed, isTrue);
    expect(probe.value, isNull);
    expect(pages, originalPages);
    expect(bookmarks, originalBookmarks);

    final snapshotProbe = await _openScopeDialog(
      tester,
      pages: pages,
      bookmarkedPageIds: bookmarks,
      currentIndex: 2,
    );
    // Mutating the caller lists after opening cannot change the dialog.
    pages.clear();
    bookmarks.clear();
    _expectChipLabel(tester, PdfExportScope.all, 'All pages (6)');
    _expectChipLabel(tester, PdfExportScope.annotated, 'Annotated pages (3)');
    _expectChipLabel(tester, PdfExportScope.notes, 'Note pages (2)');
    _expectChipLabel(
      tester,
      PdfExportScope.bookmarked,
      'Bookmarked pages (2)',
    );
    await _tapChip(tester, PdfExportScope.bookmarked);
    await _submitDialog(tester);
    expect(snapshotProbe.error, isNull);
    expect(snapshotProbe.value, [1, 4]);
  });

  testWidgets('dialog fits 360x800 at 200% text scale without overflow', (
    tester,
  ) async {
    final pages = _samplePages();
    final probe = await _openScopeDialog(
      tester,
      pages: pages,
      bookmarkedPageIds: _sampleBookmarks,
      currentIndex: 2,
      size: const Size(360, 800),
      textScale: 2.0,
    );
    expect(tester.takeException(), isNull);
    for (final scope in PdfExportScope.values) {
      expect(find.byKey(pdfExportScopeChipKey(scope)), findsOneWidget);
    }
    await _tapChip(tester, PdfExportScope.custom);
    expect(tester.takeException(), isNull);
    await tester.enterText(find.byKey(kPdfExportRangeFieldKey), '1-99');
    await _submitDialog(tester);
    expect(find.byType(PdfExportScopeDialog), findsOneWidget);
    expect(find.text(AppLocalizationsEn().exportRangeOutOfBounds(99, 6)), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.enterText(find.byKey(kPdfExportRangeFieldKey), '5-6, 2');
    await _submitDialog(tester);
    expect(probe.error, isNull);
    expect(probe.value, [1, 4, 5]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('dialog fits 640x340 landscape and scrolls wrapped chips', (
    tester,
  ) async {
    final probe = await _openScopeDialog(
      tester,
      pages: _samplePages(),
      bookmarkedPageIds: _sampleBookmarks,
      currentIndex: 2,
      size: const Size(640, 340),
      textScale: 1.0,
    );
    expect(tester.takeException(), isNull);
    for (final scope in PdfExportScope.values) {
      expect(find.byKey(pdfExportScopeChipKey(scope)), findsOneWidget);
    }
    await _tapChip(tester, PdfExportScope.bookmarked);
    expect(tester.takeException(), isNull);
    await _submitDialog(tester);
    expect(probe.error, isNull);
    expect(probe.value, [1, 4]);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Chinese localization renders new and existing scope labels', (
    tester,
  ) async {
    final zh = AppLocalizationsZh();
    final probe = await _openScopeDialog(
      tester,
      pages: _samplePages(),
      bookmarkedPageIds: _sampleBookmarks,
      currentIndex: 2,
      locale: const Locale('zh'),
    );
    _expectChipLabel(tester, PdfExportScope.all, zh.exportAllPages(6));
    _expectChipLabel(tester, PdfExportScope.current, zh.exportCurrentPage(3));
    _expectChipLabel(tester, PdfExportScope.custom, zh.exportCustomRange);
    _expectChipLabel(
      tester,
      PdfExportScope.annotated,
      zh.exportAnnotatedPages(3),
    );
    _expectChipLabel(tester, PdfExportScope.notes, zh.exportNotePages(2));
    _expectChipLabel(
      tester,
      PdfExportScope.bookmarked,
      zh.exportBookmarkedPages(2),
    );
    await _tapChip(tester, PdfExportScope.custom);
    await tester.enterText(find.byKey(kPdfExportRangeFieldKey), '1-9');
    await _submitDialog(tester);
    expect(find.text(zh.exportRangeOutOfBounds(9, 6)), findsOneWidget);
    await _tapChip(tester, PdfExportScope.notes);
    await _submitDialog(tester);
    expect(probe.error, isNull);
    expect(probe.value, [1, 3]);
  });

  test('ARB and generated localizations expose matching new export keys', () {
    final enArb =
        jsonDecode(File('lib/l10n/app_en.arb').readAsStringSync())
            as Map<String, dynamic>;
    final zhArb =
        jsonDecode(File('lib/l10n/app_zh.arb').readAsStringSync())
            as Map<String, dynamic>;
    for (final key in [
      'exportAnnotatedPages',
      'exportNotePages',
      'exportBookmarkedPages',
    ]) {
      final enValue = enArb[key];
      final zhValue = zhArb[key];
      expect(enValue, isA<String>(), reason: key);
      expect(zhValue, isA<String>(), reason: key);
      expect((enValue as String).trim(), isNotEmpty, reason: key);
      expect((zhValue as String).trim(), isNotEmpty, reason: key);
      expect(enValue.contains('{n}'), isTrue, reason: key);
      expect(zhValue.contains('{n}'), isTrue, reason: key);
    }
    final en = AppLocalizationsEn();
    final zh = AppLocalizationsZh();
    expect(en.exportAnnotatedPages(3), 'Annotated pages (3)');
    expect(en.exportNotePages(2), 'Note pages (2)');
    expect(en.exportBookmarkedPages(1), 'Bookmarked pages (1)');
    expect(zh.exportAnnotatedPages(3), '有标注的页面（3）');
    expect(zh.exportNotePages(2), '笔记页（2）');
    expect(zh.exportBookmarkedPages(1), '已加书签的页面（1）');
    expect(en.exportAllPages(6), 'All pages (6)');
    expect(en.exportCurrentPage(3), 'Current page (3)');
    expect(en.exportCustomRange, 'Custom range');
    expect(zh.exportAllPages(6), '全部（6 页）');
    expect(zh.exportCurrentPage(3), '当前页（3）');
    expect(zh.exportCustomRange, '自定义范围');
  });

  testWidgets('editor snapshots pages and bookmarks for the export chooser', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    _setSurface(tester, const Size(900, 800));
    late EditorController controller;
    await tester.runAsync(() async {
      await harness.workspace.createDocument(
        title: 'Export Scope',
        kind: DocumentKind.paged,
      );
      controller = harness.workspace.activeTab!;
      expect(controller.addPageAfterCurrent(), isTrue);
      expect(controller.addPageAfterCurrent(), isTrue);
      expect(controller.pages, hasLength(3));
      expect(await controller.goToPage(0), isTrue);
      controller.addTextBox('First annotation', center: Offset.zero, infinite: false);
      expect(controller.toggleBookmark(controller.pages[2].id), isNull);
      await controller.flush();
    });
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    final l10n = AppLocalizationsEn();
    final pageIdsBefore = [for (final page in controller.pages) page.id];
    final bookmarksBefore = [
      for (final bookmark in controller.bookmarks) bookmark.pageId,
    ];
    await _openExportScopeFromEditor(tester, l10n);
    _expectChipLabel(tester, PdfExportScope.all, 'All pages (3)');
    _expectChipLabel(tester, PdfExportScope.current, 'Current page (1)');
    _expectChipLabel(tester, PdfExportScope.annotated, 'Annotated pages (1)');
    _expectChipLabel(tester, PdfExportScope.notes, 'Note pages (0)');
    _expectChipLabel(tester, PdfExportScope.bookmarked, 'Bookmarked pages (1)');
    expect(_chip(tester, PdfExportScope.notes).onSelected, isNull);

    // Changes made after the dialog opens do not alter its page snapshot.
    controller.addTextBox('Second annotation', center: Offset.zero, infinite: false);
    expect(controller.toggleBookmark(controller.pages[1].id), isNull);
    await tester.pump();
    expect(controller.pages[0].annotationCount, 2);
    expect(controller.bookmarks, hasLength(2));
    _expectChipLabel(tester, PdfExportScope.annotated, 'Annotated pages (1)');
    _expectChipLabel(tester, PdfExportScope.bookmarked, 'Bookmarked pages (1)');

    await tester.tap(find.byKey(kPdfExportCancelKey));
    await tester.pumpAndSettle();
    expect(find.byType(PdfExportScopeDialog), findsNothing);
    expect([for (final page in controller.pages) page.id], pageIdsBefore);
    expect(
      controller.bookmarks.map((entry) => entry.pageId),
      containsAll(bookmarksBefore),
    );
    expect(controller.readOnly, isFalse);
    await tester.runAsync(controller.flush);
  });

  testWidgets('editor counts inserted book note pages in export scope', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    _setSurface(tester, const Size(900, 800));
    late EditorController controller;
    await tester.runAsync(() async {
      final file = File(
        '${harness.dir.path}/export-scope-${DateTime.now().microsecondsSinceEpoch}.pdf',
      );
      writeTestPdf(file);
      final imported = await harness.repository.importBook(file.path);
      await harness.workspace.refresh();
      await harness.workspace.openDocument(imported.id);
      controller = harness.workspace.activeTab!;
      await controller.loadReaderInfo();
      expect(controller.addPageAfterCurrent(), isTrue);
      expect(controller.pages, hasLength(3));
      expect(controller.pages[1].isNotePage, isTrue);
      expect(controller.toggleBookmark(controller.pages[0].id), isNull);
      await controller.flush();
    });
    await tester.pumpWidget(MeowoApp(workspace: harness.workspace));
    await tester.pumpAndSettle();
    controller.setReaderMode(false);
    await tester.pumpAndSettle();
    controller.addTextBox(
      'Note annotation',
      center: Offset.zero,
      infinite: false,
    );
    await tester.runAsync(controller.flush);
    await tester.pumpAndSettle();
    final l10n = AppLocalizationsEn();
    expect(controller.pages[1].isNotePage, isTrue);
    expect(controller.pages[1].annotationCount, 1);
    expect(controller.pageIndex, 1);

    await tester.tap(find.byTooltip(l10n.readerMenu));
    await tester.pumpAndSettle();
    await tester.tap(find.text(l10n.exportPdf));
    await tester.pumpAndSettle();
    expect(find.byType(PdfExportScopeDialog), findsOneWidget);
    _expectChipLabel(tester, PdfExportScope.all, 'All pages (3)');
    _expectChipLabel(tester, PdfExportScope.current, 'Current page (2)');
    _expectChipLabel(tester, PdfExportScope.annotated, 'Annotated pages (1)');
    _expectChipLabel(tester, PdfExportScope.notes, 'Note pages (1)');
    _expectChipLabel(tester, PdfExportScope.bookmarked, 'Bookmarked pages (1)');
    // The inserted note page has no elements, while source pages retain
    // their annotations. Toggling note/bookmark chips resolves in range.
    await _tapChip(tester, PdfExportScope.notes);
    expect(_chip(tester, PdfExportScope.notes).selected, isTrue);
    await tester.tap(find.byKey(kPdfExportCancelKey));
    await tester.pumpAndSettle();
    expect(find.byType(PdfExportScopeDialog), findsNothing);
  });

  testWidgets('read-only editor can inspect export scopes without mutation', (
    tester,
  ) async {
    final harness = await _newHarness(tester);
    _setSurface(tester, const Size(900, 800));
    late String docId;
    late String bookmarkedPageId;
    await tester.runAsync(() async {
      await harness.workspace.createDocument(
        title: 'Read Only Export',
        kind: DocumentKind.paged,
      );
      final controller = harness.workspace.activeTab!;
      expect(controller.addPageAfterCurrent(), isTrue);
      expect(controller.addPageAfterCurrent(), isTrue);
      expect(await controller.goToPage(0), isTrue);
      controller.addTextBox('Read only annotation', center: Offset.zero, infinite: false);
      bookmarkedPageId = controller.pages.last.id;
      expect(controller.toggleBookmark(bookmarkedPageId), isNull);
      await controller.flush();
      docId = controller.documentId;
    });
    final readOnly = (await tester.runAsync(() async {
      final core = await MeowoCore.open(harness.dir.path);
      final repository = MeowoRepository(
        core: core,
        libraryRoot: harness.dir.path,
      );
      final workspace = WorkspaceController(repository: repository);
      await workspace.initialize();
      await workspace.openDocument(docId);
      return (
        core: core,
        workspace: workspace,
        controller: workspace.activeTab!,
      );
    }))!;
    addTearDown(() async {
      readOnly.workspace.dispose();
      readOnly.core.close();
    });
    await tester.pumpWidget(MeowoApp(workspace: readOnly.workspace));
    await tester.pumpAndSettle();
    final controller = readOnly.controller;
    expect(controller.readOnly, isTrue);
    expect(controller.pages, hasLength(3));
    expect(controller.bookmarks.map((entry) => entry.pageId), [bookmarkedPageId]);
    final beforePages = [
      for (final page in controller.pages)
        (page.id, page.isNotePage, page.annotationCount),
    ];
    final beforeBookmarks = [
      for (final bookmark in controller.bookmarks)
        (bookmark.pageId, bookmark.label),
    ];
    final beforeSetting = readOnly.controller.repository.getSetting(
      bookmarksSettingKey(docId),
    );

    final l10n = AppLocalizationsEn();
    await _openExportScopeFromEditor(tester, l10n);
    _expectChipLabel(tester, PdfExportScope.all, 'All pages (3)');
    _expectChipLabel(tester, PdfExportScope.current, 'Current page (1)');
    _expectChipLabel(tester, PdfExportScope.annotated, 'Annotated pages (1)');
    _expectChipLabel(tester, PdfExportScope.notes, 'Note pages (0)');
    _expectChipLabel(tester, PdfExportScope.bookmarked, 'Bookmarked pages (1)');
    expect(_chip(tester, PdfExportScope.notes).onSelected, isNull);
    await _tapChip(tester, PdfExportScope.bookmarked);
    await tester.tap(find.byKey(kPdfExportCancelKey));
    await tester.pumpAndSettle();
    expect(find.byType(PdfExportScopeDialog), findsNothing);
    expect(controller.readOnly, isTrue);
    expect(
      [
        for (final page in controller.pages)
          (page.id, page.isNotePage, page.annotationCount),
      ],
      beforePages,
    );
    expect(
      [
        for (final bookmark in controller.bookmarks)
          (bookmark.pageId, bookmark.label),
      ],
      beforeBookmarks,
    );
    expect(
      readOnly.controller.repository.getSetting(bookmarksSettingKey(docId)),
      beforeSetting,
    );
    expect(controller.hasUnsavedChanges, isFalse);
  });

  test('notes Markdown filename sanitizes title and handles fallback', () {
    expect(notesMarkdownFileName('Alpha: notes?'), 'Alpha_ notes_-notes.md');
    expect(notesMarkdownFileName('  My / Book  '), 'My _ Book-notes.md');
    expect(notesMarkdownFileName('', fallback: 'Untitled'), 'Untitled-notes.md');
    expect(notesMarkdownFileName('   ', fallback: '未命名'), '未命名-notes.md');
  });
}
