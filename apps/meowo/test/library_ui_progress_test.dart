import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/errors.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/features/library/library_screen.dart';
import 'package:meowo/l10n/l10n.dart';
import 'package:meowo/ui/theme.dart';

class _SyncCatalogRepository extends MeowoRepository {
  _SyncCatalogRepository({required super.core, required super.libraryRoot});

  @override
  Future<List<DocumentSummary>> listDocumentsAsync({
    bool trash = false,
    bool favorites = false,
    String? folderId,
    String? query,
    String sort = 'updated',
  }) async =>
      super.listDocuments(
        trash: trash,
        favorites: favorites,
        folderId: folderId,
        query: query,
        sort: sort,
      );

  @override
  Future<List<FolderInfo>> listFoldersAsync() async => super.listFolders();
}

class _DelayedSettingsRepository extends _SyncCatalogRepository {
  _DelayedSettingsRepository({required super.core, required super.libraryRoot});

  Completer<Map<String, String>>? delayedGate;
  Completer<void>? delayedStarted;

  @override
  Future<Map<String, String>> listSettings({String prefix = ''}) {
    final gate = delayedGate;
    if (gate != null) {
      delayedGate = null;
      delayedStarted?.complete();
      return gate.future;
    }
    return super.listSettings(prefix: prefix);
  }
}

class _UiCatalogRepository extends _SyncCatalogRepository {
  _UiCatalogRepository({required super.core, required super.libraryRoot});

  bool gateDocuments = false;
  final List<Completer<List<DocumentSummary>>> documentGates = [];

  @override
  Future<List<DocumentSummary>> listDocumentsAsync({
    bool trash = false,
    bool favorites = false,
    String? folderId,
    String? query,
    String sort = 'updated',
  }) {
    if (gateDocuments) {
      final gate = Completer<List<DocumentSummary>>();
      documentGates.add(gate);
      return gate.future;
    }
    return super.listDocumentsAsync(
      trash: trash,
      favorites: favorites,
      folderId: folderId,
      query: query,
      sort: sort,
    );
  }

  @override
  Future<Map<String, String>> listSettings({String prefix = ''}) async =>
      const <String, String>{};
}

class _SnippetLibraryRepository extends MeowoRepository {
  _SnippetLibraryRepository({
    required super.core,
    required super.libraryRoot,
    this.readOnlyWorkspace = false,
  });

  final bool readOnlyWorkspace;
  Future<List<DocumentSummary>> Function(String? query)? onDocuments;
  Map<String, String> settings = const <String, String>{};
  final List<String?> documentQueries = [];

  @override
  bool get readOnly => readOnlyWorkspace;

  @override
  WorkspaceInfo workspaceInfo() => WorkspaceInfo(
    root: libraryRoot,
    version: 'test',
    schema: 2,
    documentSchema: 2,
    readOnly: readOnlyWorkspace,
    documentCount: 0,
    legacyBackup: null,
  );

  @override
  Future<List<DocumentSummary>> listDocumentsAsync({
    bool trash = false,
    bool favorites = false,
    String? folderId,
    String? query,
    String sort = 'updated',
  }) {
    documentQueries.add(query);
    final handler = onDocuments;
    if (handler != null) return handler(query);
    return Future.value(const <DocumentSummary>[]);
  }

  @override
  Future<List<FolderInfo>> listFoldersAsync() async => const <FolderInfo>[];

  @override
  Future<Map<String, String>> listSettings({String prefix = ''}) async =>
      prefix == readingKeyPrefix ? settings : const <String, String>{};
}

DocumentSummary _summary(
  String id,
  String title, {
  String? author,
  int pageCount = 1,
  DocumentKind kind = DocumentKind.paged,
  List<DocumentSearchSnippet> snippets = const [],
}) {
  return DocumentSummary(
    id: id,
    title: title,
    kind: kind,
    createdAt: 1,
    updatedAt: 1,
    folderId: null,
    favorite: false,
    deletedAt: null,
    lastOpened: null,
    pageCount: pageCount,
    bookFormat: null,
    author: author,
    snippets: snippets,
  );
}

class _Harness {
  _Harness(this.dir, this.core, this.repository, this.workspace);

  final Directory dir;
  final MeowoCore core;
  final MeowoRepository repository;
  final WorkspaceController workspace;

  Future<void> dispose() async {
    workspace.dispose();
    core.close();
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
  }
}

Future<_Harness> _createHarness() async {
  final dir = await Directory.systemTemp.createTemp('meowo-library-ui-test-');
  final core = await MeowoCore.open(dir.path);
  final repository = _SyncCatalogRepository(core: core, libraryRoot: dir.path);
  final workspace = WorkspaceController(repository: repository);
  await workspace.initialize();
  return _Harness(dir, core, repository, workspace);
}

Future<_Harness> _createSnippetHarness({
  bool readOnly = false,
  Map<String, String> settings = const <String, String>{},
  Future<List<DocumentSummary>> Function(String? query)? onDocuments,
}) async {
  final dir = await Directory.systemTemp.createTemp('meowo-library-snippet-test-');
  final core = await MeowoCore.open(dir.path);
  final repository = _SnippetLibraryRepository(
    core: core,
    libraryRoot: dir.path,
    readOnlyWorkspace: readOnly,
  );
  repository.settings = settings;
  repository.onDocuments = onDocuments;
  final workspace = WorkspaceController(repository: repository);
  await workspace.initialize();
  return _Harness(dir, core, repository, workspace);
}

AppLocalizations _l10nOf(WidgetTester tester) {
  final context = tester.element(find.byType(Scaffold).first);
  return AppLocalizations.of(context);
}

Widget _libraryApp(WorkspaceController workspace) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  theme: MeowoTheme.light(),
  home: Scaffold(body: LibraryScreen(workspace: workspace)),
);

Widget _libraryHostApp(WorkspaceController workspace) => MaterialApp(
  locale: const Locale('en'),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  theme: MeowoTheme.light(),
  home: Scaffold(
    body: ListenableBuilder(
      listenable: workspace,
      builder: (context, _) => workspace.activeTab == null
          ? LibraryScreen(workspace: workspace)
          : const Center(child: Text('editor-open')),
    ),
  ),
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

String _pdfEscape(String value) =>
    value.replaceAll(r'\', r'\\').replaceAll('(', r'\(').replaceAll(')', r'\)');

/// Writes a small two-page PDF with Title/Author Info metadata for the library
/// author/progress cards.
void _writeAuthoredPdf(File file, {required String title, required String author}) {
  const content1 = 'BT /F1 24 Tf 40 340 Td (Hello Reader) Tj ET\n';
  const content2 = 'BT /F1 20 Tf 40 340 Td (Page Two) Tj ET\n';
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R 5 0 R] /Count 2 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] '
        '/Resources << /Font << /F1 7 0 R >> >> /Contents 4 0 R >>',
    '<< /Length ${content1.length} >>\nstream\n${content1}endstream',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] '
        '/Resources << /Font << /F1 7 0 R >> >> /Contents 6 0 R >>',
    '<< /Length ${content2.length} >>\nstream\n${content2}endstream',
    '<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>',
    '<< /Title (${_pdfEscape(title)}) /Author (${_pdfEscape(author)}) >>',
  ];
  final buffer = BytesBuilder();
  void add(String text) => buffer.add(latin1.encode(text));
  add('%PDF-1.4\n');
  add('%\u00e2\u00e3\u00cf\u00d3\n');
  final offsets = <int>[];
  for (var i = 0; i < objects.length; i++) {
    offsets.add(buffer.length);
    add('${i + 1} 0 obj\n${objects[i]}\nendobj\n');
  }
  final xref = buffer.length;
  add('xref\n0 ${objects.length + 1}\n0000000000 65535 f \n');
  for (final offset in offsets) {
    add('${offset.toString().padLeft(10, '0')} 00000 n \n');
  }
  add('trailer\n<< /Size ${objects.length + 1} /Root 1 0 R /Info 8 0 R >>\n');
  add('startxref\n$xref\n%%EOF\n');
  file.writeAsBytesSync(buffer.toBytes());
}

void main() {
  testWidgets('book cards show author and valid progress, hide invalid or missing progress', (tester) async {
    _setSurface(tester, const Size(1280, 900));
    final harness = (await tester.runAsync(_createHarness))!;
    addTearDown(() async => harness.dispose());

    late String bookId;
    await tester.runAsync(() async {
      final pdf = File('${harness.dir.path}/authored.pdf');
      _writeAuthoredPdf(pdf, title: 'Reading Book', author: 'Ada Lovelace');
      final imported = await harness.workspace.importFile(
        kind: ImportKind.pdf,
        path: pdf.path,
      );
      bookId = imported.id;
      await harness.workspace.closeTab(harness.workspace.activeTab!);
      await harness.workspace.showLibrary();
    });

    await tester.pumpWidget(_libraryApp(harness.workspace));
    await tester.pumpAndSettle();
    final l10n = _l10nOf(tester);

    // Missing progress: author is shown, no fake progress.
    expect(find.text('Reading Book'), findsOneWidget);
    expect(find.text('Ada Lovelace'), findsOneWidget);
    expect(find.byKey(ValueKey('document-progress-$bookId')), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text(l10n.readingProgressFormat(2, 2)), findsNothing);

    // Stored pageIndex is zero-based; second of two pages shows 2 / 2.
    await tester.runAsync(() async {
      harness.repository.setSetting(
        readingSettingKey(bookId),
        encodeReadingPosition(const ReadingPosition(pageId: 'source-1', pageIndex: 1))!,
      );
      await harness.workspace.refresh();
    });
    await tester.pumpAndSettle();
    expect(find.text(l10n.readingProgressFormat(2, 2)), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsOneWidget);
    final bar = tester.widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator));
    expect(bar.value, 1.0);
    final semantics = tester.ensureSemantics();
    expect(
      find.bySemanticsLabel(RegExp(RegExp.escape(l10n.continueReading))),
      findsOneWidget,
    );
    semantics.dispose();

    // Malformed progress is ignored and the card falls back to just the author.
    await tester.runAsync(() async {
      harness.repository.setSetting(readingSettingKey(bookId), '{not json');
      await harness.workspace.refresh();
    });
    await tester.pumpAndSettle();
    expect(find.text('Ada Lovelace'), findsOneWidget);
    expect(find.byKey(ValueKey('document-progress-$bookId')), findsNothing);
    expect(find.byType(LinearProgressIndicator), findsNothing);
    expect(find.text(l10n.readingProgressFormat(2, 2)), findsNothing);

    // Deleted/missing progress also hides progress.
    await tester.runAsync(() async {
      harness.repository.setSetting(readingSettingKey(bookId), null);
      await harness.workspace.refresh();
    });
    await tester.pumpAndSettle();
    expect(find.text('Ada Lovelace'), findsOneWidget);
    expect(find.byType(LinearProgressIndicator), findsNothing);
  });

  testWidgets('book card with long author and progress fits 360px at 200% text scale', (tester) async {
    _setSurface(tester, const Size(360, 800), textScale: 2.0);
    final harness = (await tester.runAsync(_createHarness))!;
    addTearDown(() async => harness.dispose());
    const title = 'A Very Long Book Title That Should Ellipsize Cleanly';
    const author = 'A Very Long Author Name That Should Not Overflow The Card';

    await tester.runAsync(() async {
      final pdf = File('${harness.dir.path}/long.pdf');
      _writeAuthoredPdf(pdf, title: title, author: author);
      final imported = await harness.workspace.importFile(
        kind: ImportKind.pdf,
        path: pdf.path,
      );
      harness.repository.setSetting(
        readingSettingKey(imported.id),
        encodeReadingPosition(const ReadingPosition(pageId: 'source-1', pageIndex: 1))!,
      );
      await harness.workspace.closeTab(harness.workspace.activeTab!);
      await harness.workspace.showLibrary();
    });

    await tester.pumpWidget(_libraryApp(harness.workspace));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final l10n = _l10nOf(tester);
    expect(find.text(title), findsOneWidget);
    expect(find.text(author), findsOneWidget);
    expect(find.text(l10n.readingProgressFormat(2, 2)), findsOneWidget);
    final titleText = tester.widget<Text>(find.text(title));
    expect(titleText.maxLines, 1);
    expect(titleText.overflow, TextOverflow.ellipsis);
    final authorText = tester.widget<Text>(find.text(author));
    expect(authorText.maxLines, 1);
    expect(authorText.overflow, TextOverflow.ellipsis);
  });

  testWidgets('sort menu exposes Recently opened and search keeps the sort', (tester) async {
    _setSurface(tester, const Size(1280, 900));
    final harness = (await tester.runAsync(_createHarness))!;
    addTearDown(() async => harness.dispose());

    await tester.runAsync(() async {
      await harness.workspace.createDocument(title: 'Alpha', kind: DocumentKind.paged);
      await harness.workspace.closeTab(harness.workspace.activeTab!);
      await Future<void>.delayed(const Duration(milliseconds: 15));
      await harness.workspace.createDocument(title: 'Beta', kind: DocumentKind.paged);
      await harness.workspace.closeTab(harness.workspace.activeTab!);
      await harness.workspace.showLibrary();
    });

    await tester.pumpWidget(_libraryApp(harness.workspace));
    await tester.pumpAndSettle();
    final l10n = _l10nOf(tester);
    expect(harness.workspace.sort, LibrarySort.updated);

    await tester.tap(find.byTooltip(l10n.sortBy));
    await tester.pumpAndSettle();
    expect(find.text(l10n.sortRecentlyOpened), findsOneWidget);
    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<LibrarySort>, l10n.sortRecentlyOpened),
    );
    await tester.pumpAndSettle();
    expect(harness.workspace.sort, LibrarySort.opened);
    expect(harness.workspace.documents.map((d) => d.title).toList(), ['Beta', 'Alpha']);

    await tester.enterText(find.byType(TextField).first, 'Alpha');
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pumpAndSettle();
    expect(harness.workspace.query, 'Alpha');
    expect(harness.workspace.sort, LibrarySort.opened);
    expect(harness.workspace.documents.map((d) => d.title).toList(), ['Alpha']);
  });

  testWidgets('returning to library applies fresh reading progress before the first library frame', (tester) async {
    _setSurface(tester, const Size(1280, 900));
    final harness = (await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('meowo-library-delay-test-');
      final core = await MeowoCore.open(dir.path);
      final repository = _DelayedSettingsRepository(core: core, libraryRoot: dir.path);
      final workspace = WorkspaceController(repository: repository);
      await workspace.initialize();
      return _Harness(dir, core, repository, workspace);
    }))!;
    addTearDown(() async => harness.dispose());
    final repository = harness.repository as _DelayedSettingsRepository;
    final workspace = harness.workspace;

    late String bookId;
    await tester.runAsync(() async {
      final pdf = File('${harness.dir.path}/back.pdf');
      _writeAuthoredPdf(pdf, title: 'Back Book', author: 'Ada Lovelace');
      final imported = await workspace.importFile(kind: ImportKind.pdf, path: pdf.path);
      bookId = imported.id;
      await workspace.closeTab(workspace.activeTab!);
      await workspace.showLibrary();
      harness.repository.setSetting(
        readingSettingKey(bookId),
        encodeReadingPosition(const ReadingPosition(pageId: 'source-0', pageIndex: 0))!,
      );
      await workspace.refresh();
    });

    await tester.pumpWidget(_libraryHostApp(workspace));
    await tester.pumpAndSettle();
    final l10n = _l10nOf(tester);
    expect(find.text(l10n.readingProgressFormat(1, 2)), findsOneWidget);

    await tester.runAsync(() async {
      await workspace.openDocument(bookId);
      await workspace.activeTab!.goToPage(1);
    });
    await tester.pump();
    expect(find.text('editor-open'), findsOneWidget);

    late Completer<Map<String, String>> gate;
    late Completer<void> started;
    late Future<void> showFuture;
    late Map<String, String> freshSettings;
    await tester.runAsync(() async {
      freshSettings = await repository.listSettings(prefix: readingKeyPrefix);
      expect(
        decodeReadingPosition(freshSettings[readingSettingKey(bookId)])?.pageIndex,
        1,
      );
      gate = Completer<Map<String, String>>();
      started = Completer<void>();
      repository.delayedGate = gate;
      repository.delayedStarted = started;
      showFuture = workspace.showLibrary();
      await started.future;
    });

    // Settings reload is still in flight, but the first post-back frame already
    // shows the fresh progress synchronously rather than the stale 1 / 2 value.
    await tester.pump();
    expect(find.text('editor-open'), findsNothing);
    expect(find.text(l10n.readingProgressFormat(2, 2)), findsOneWidget);
    expect(find.text(l10n.readingProgressFormat(1, 2)), findsNothing);

    await tester.runAsync(() async {
      gate.complete(freshSettings);
      await showFuture;
    });
    await tester.pump();
    expect(find.text(l10n.readingProgressFormat(2, 2)), findsOneWidget);
    expect(find.text(l10n.readingProgressFormat(1, 2)), findsNothing);
    expect(workspace.readingPositionFor(bookId)?.pageIndex, 1);
  });

  testWidgets('library shows spinner for empty load and retains previous cards during refresh', (tester) async {
    _setSurface(tester, const Size(1280, 900));
    final harness = (await tester.runAsync(() async {
      final dir = await Directory.systemTemp.createTemp('meowo-library-loading-test-');
      final core = await MeowoCore.open(dir.path);
      final repository = _UiCatalogRepository(core: core, libraryRoot: dir.path);
      final workspace = WorkspaceController(repository: repository);
      return _Harness(dir, core, repository, workspace);
    }))!;
    addTearDown(() async => harness.dispose());
    final repository = harness.repository as _UiCatalogRepository;
    final workspace = harness.workspace;

    repository.gateDocuments = true;
    late Future<void> initFuture;
    await tester.runAsync(() async {
      initFuture = workspace.initialize();
    });
    await tester.pumpWidget(_libraryApp(workspace));
    await tester.pump();
    expect(workspace.loading, isTrue);
    expect(workspace.documents, isEmpty);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);

    await tester.runAsync(() async {
      repository.documentGates.removeAt(0).complete([_summary('doc-1', 'Loaded Note')]);
      await initFuture;
    });
    await tester.pumpAndSettle();
    expect(workspace.loading, isFalse);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Loaded Note'), findsOneWidget);

    late Future<void> refreshFuture;
    await tester.runAsync(() async {
      refreshFuture = workspace.refresh(reloadReadingProgress: false);
    });
    await tester.pump();
    expect(workspace.loading, isTrue);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Loaded Note'), findsOneWidget);

    await tester.runAsync(() async {
      repository.documentGates.removeAt(0).complete([_summary('doc-2', 'Updated Note')]);
      await refreshFuture;
    });
    await tester.pumpAndSettle();
    expect(workspace.loading, isFalse);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(find.text('Loaded Note'), findsNothing);
    expect(find.text('Updated Note'), findsOneWidget);
  });

  testWidgets('search snippets render spans, highlight, ordering and semantics', (tester) async {
    _setSurface(tester, const Size(1280, 900));
    const docId = 'doc-1';
    const snippet = DocumentSearchSnippet(
      before: '<b>Intro ',
      match: 'Quantum',
      after: ' mechanics</b>',
    );
    final harness = (await tester.runAsync(
      () => _createSnippetHarness(
        settings: {
          readingSettingKey(docId): encodeReadingPosition(
            const ReadingPosition(pageId: 'source-1', pageIndex: 1),
          )!,
        },
        onDocuments: (query) async => [
          _summary(
            docId,
            'Physics Notes',
            author: 'Ada Lovelace',
            kind: DocumentKind.book,
            pageCount: 2,
            snippets: query != null && query.trim().isNotEmpty
                ? const [snippet]
                : const [],
          ),
        ],
      ),
    ))!;
    addTearDown(() async => harness.dispose());
    await tester.pumpWidget(_libraryApp(harness.workspace));
    await tester.pumpAndSettle();
    final l10n = _l10nOf(tester);
    final snippetFinder = find.byKey(const ValueKey('document-snippet-$docId'));
    expect(snippetFinder, findsNothing);

    await tester.enterText(find.byType(TextField).first, 'quantum');
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pumpAndSettle();
    expect(harness.workspace.snippetsActive, isTrue);
    expect(find.text('Physics Notes'), findsOneWidget);
    expect(find.byType(Card), findsOneWidget);
    expect(snippetFinder, findsOneWidget);
    expect(tester.takeException(), isNull);

    final text = tester.widget<Text>(snippetFinder);
    expect(text.maxLines, 2);
    expect(text.overflow, TextOverflow.ellipsis);
    expect(text.style?.fontSize, 12);
    expect(text.style?.height, 1.3);
    final scheme = Theme.of(tester.element(snippetFinder)).colorScheme;
    expect(text.style?.color, scheme.onSurfaceVariant);
    final rootSpan = text.textSpan! as TextSpan;
    expect(rootSpan.children, hasLength(3));
    final beforeSpan = rootSpan.children![0] as TextSpan;
    final matchSpan = rootSpan.children![1] as TextSpan;
    final afterSpan = rootSpan.children![2] as TextSpan;
    expect(beforeSpan.text, '<b>Intro ');
    expect(matchSpan.text, 'Quantum');
    expect(afterSpan.text, ' mechanics</b>');
    expect(beforeSpan.style, isNull);
    expect(afterSpan.style, isNull);
    expect(matchSpan.style?.fontWeight, FontWeight.bold);
    expect(matchSpan.style?.backgroundColor, scheme.tertiaryContainer);
    expect(matchSpan.style?.color, scheme.onTertiaryContainer);

    final authorFinder = find.text('Ada Lovelace');
    final metadataFinder = find.textContaining(l10n.kindBook);
    final progressFinder = find.byKey(const ValueKey('document-progress-$docId'));
    expect(authorFinder, findsOneWidget);
    expect(metadataFinder, findsOneWidget);
    expect(progressFinder, findsOneWidget);
    expect(
      tester.getTopLeft(snippetFinder).dy,
      greaterThan(tester.getTopLeft(authorFinder).dy),
    );
    expect(
      tester.getTopLeft(metadataFinder).dy,
      greaterThan(tester.getTopLeft(snippetFinder).dy),
    );
    expect(
      tester.getTopLeft(progressFinder).dy,
      greaterThan(tester.getTopLeft(metadataFinder).dy),
    );

    final semantics = tester.ensureSemantics();
    expect(
      find.bySemanticsLabel(l10n.searchMatchContext(snippet.text)),
      findsOneWidget,
    );
    semantics.dispose();
  });

  testWidgets('search snippets hide title echoes, empty snippets and inactive queries', (tester) async {
    _setSurface(tester, const Size(1280, 900));
    const echo = DocumentSearchSnippet(before: '', match: 'Quantum', after: ' Physics');
    const good = DocumentSearchSnippet(before: 'ctx ', match: 'Quantum', after: ' notes');
    final harness = (await tester.runAsync(
      () => _createSnippetHarness(
        onDocuments: (query) async => [
          _summary(
            'doc-echo',
            'Quantum Physics',
            snippets: const [echo],
          ),
          _summary(
            'doc-good',
            'Good Notes',
            snippets: const [good],
          ),
          _summary('doc-empty', 'Empty Notes'),
        ],
      ),
    ))!;
    addTearDown(() async => harness.dispose());
    await tester.pumpWidget(_libraryApp(harness.workspace));
    await tester.pumpAndSettle();
    expect(harness.workspace.query, '');
    expect(find.byKey(const ValueKey('document-snippet-doc-good')), findsNothing);
    expect(find.byKey(const ValueKey('document-snippet-doc-echo')), findsNothing);

    await tester.enterText(find.byType(TextField).first, 'quantum');
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pumpAndSettle();
    expect(harness.workspace.snippetsActive, isTrue);
    expect(find.text('Quantum Physics'), findsOneWidget);
    expect(find.byKey(const ValueKey('document-snippet-doc-echo')), findsNothing);
    expect(find.byKey(const ValueKey('document-snippet-doc-empty')), findsNothing);
    expect(find.byKey(const ValueKey('document-snippet-doc-good')), findsOneWidget);
  });

  testWidgets('search snippets hide on error and after clear, and recover on retry', (tester) async {
    _setSurface(tester, const Size(1280, 900));
    const snippet = DocumentSearchSnippet(before: '', match: 'Alpha', after: ' text');
    var fail = false;
    final harness = (await tester.runAsync(
      () => _createSnippetHarness(
        onDocuments: (query) async {
          if (fail) {
            throw MeowoException('storage_failed', 'catalog down');
          }
          return [
            _summary(
              'doc-1',
              'Alpha Doc',
              snippets: const [snippet],
            ),
          ];
        },
      ),
    ))!;
    addTearDown(() async => harness.dispose());
    final workspace = harness.workspace;
    await tester.pumpWidget(_libraryApp(workspace));
    await tester.pumpAndSettle();
    final l10n = _l10nOf(tester);
    final snippetFinder = find.byKey(const ValueKey('document-snippet-doc-1'));
    expect(snippetFinder, findsNothing);

    await tester.enterText(find.byType(TextField).first, 'alpha');
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pumpAndSettle();
    expect(workspace.snippetsActive, isTrue);
    expect(snippetFinder, findsOneWidget);

    fail = true;
    await tester.tap(find.byTooltip(l10n.sortBy));
    await tester.pumpAndSettle();
    await tester.tap(
      find.widgetWithText(CheckedPopupMenuItem<LibrarySort>, l10n.sortTitle),
    );
    await tester.pumpAndSettle();
    expect(workspace.error, 'catalog down');
    expect(find.text(l10n.errorGeneric), findsOneWidget);
    expect(find.text('Alpha Doc'), findsOneWidget);
    expect(workspace.documents.single.snippets.single.match, 'Alpha');
    expect(workspace.snippetsActive, isFalse);
    expect(snippetFinder, findsNothing);

    fail = false;
    await tester.tap(find.text(l10n.retry));
    await tester.pumpAndSettle();
    expect(workspace.error, isNull);
    expect(workspace.snippetsActive, isTrue);
    expect(snippetFinder, findsOneWidget);

    await tester.tap(find.byTooltip(l10n.clearSelection));
    await tester.pumpAndSettle();
    expect(workspace.query, '');
    expect(workspace.snippetsActive, isFalse);
    expect(find.text('Alpha Doc'), findsOneWidget);
    expect(workspace.documents.single.snippets.single.match, 'Alpha');
    expect(snippetFinder, findsNothing);
  });

  testWidgets('search snippets hide while loading and stale results are ignored', (tester) async {
    _setSurface(tester, const Size(1280, 900));
    const oldSnippet = DocumentSearchSnippet(before: '', match: 'Old', after: ' one');
    const alphaSnippet = DocumentSearchSnippet(before: '', match: 'Alpha', after: ' stale');
    const betaSnippet = DocumentSearchSnippet(before: '', match: 'Beta', after: ' fresh');
    final pending = <String, Completer<List<DocumentSummary>>>{};
    final harness = (await tester.runAsync(
      () => _createSnippetHarness(
        onDocuments: (query) {
          final trimmed = query?.trim() ?? '';
          if (trimmed == 'alpha' || trimmed == 'beta') {
            final gate = Completer<List<DocumentSummary>>();
            pending[trimmed] = gate;
            return gate.future;
          }
          return Future.value([
            _summary('doc-old', 'Old Doc', snippets: const [oldSnippet]),
          ]);
        },
      ),
    ))!;
    addTearDown(() async => harness.dispose());
    final workspace = harness.workspace;
    await tester.pumpWidget(_libraryApp(workspace));
    await tester.pumpAndSettle();
    expect(find.text('Old Doc'), findsOneWidget);
    expect(find.byKey(const ValueKey('document-snippet-doc-old')), findsNothing);

    await tester.enterText(find.byType(TextField).first, 'alpha');
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pump();
    expect(pending.containsKey('alpha'), isTrue);
    expect(workspace.query, 'alpha');
    expect(workspace.catalogQuery, '');
    expect(workspace.snippetsActive, isFalse);
    expect(find.text('Old Doc'), findsOneWidget);
    expect(find.byKey(const ValueKey('document-snippet-doc-old')), findsNothing);

    await tester.enterText(find.byType(TextField).first, 'beta');
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pump();
    expect(pending.containsKey('beta'), isTrue);
    expect(workspace.snippetsActive, isFalse);
    expect(find.text('Old Doc'), findsOneWidget);

    pending['beta']!.complete([
      _summary('doc-beta', 'Beta Doc', snippets: const [betaSnippet]),
    ]);
    await tester.pumpAndSettle();
    expect(workspace.catalogQuery, 'beta');
    expect(workspace.snippetsActive, isTrue);
    expect(find.text('Beta Doc'), findsOneWidget);
    expect(find.byKey(const ValueKey('document-snippet-doc-beta')), findsOneWidget);

    pending['alpha']!.complete([
      _summary('doc-alpha', 'Alpha Doc', snippets: const [alphaSnippet]),
    ]);
    await tester.pumpAndSettle();
    expect(workspace.catalogQuery, 'beta');
    expect(find.text('Beta Doc'), findsOneWidget);
    expect(find.text('Alpha Doc'), findsNothing);
    final betaText = tester.widget<Text>(
      find.byKey(const ValueKey('document-snippet-doc-beta')),
    );
    expect(
      ((betaText.textSpan! as TextSpan).children![1] as TextSpan).text,
      'Beta',
    );
  });

  testWidgets('read-only library still shows search snippets', (tester) async {
    _setSurface(tester, const Size(1280, 900));
    const snippet = DocumentSearchSnippet(before: 'ro ', match: 'Quantum', after: ' view');
    final harness = (await tester.runAsync(
      () => _createSnippetHarness(
        readOnly: true,
        onDocuments: (query) async => [
          _summary(
            'doc-ro',
            'Read Only Book',
            snippets: query != null && query.trim().isNotEmpty
                ? const [snippet]
                : const [],
          ),
        ],
      ),
    ))!;
    addTearDown(() async => harness.dispose());
    final workspace = harness.workspace;
    await tester.pumpWidget(_libraryApp(workspace));
    await tester.pumpAndSettle();
    final l10n = _l10nOf(tester);
    expect(workspace.readOnly, isTrue);
    expect(find.text(l10n.readOnlySessionBody), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'quantum');
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pumpAndSettle();
    expect(workspace.snippetsActive, isTrue);
    expect(find.byKey(const ValueKey('document-snippet-doc-ro')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('book card with author, progress and search snippet fits 360px at 200% text scale', (tester) async {
    _setSurface(tester, const Size(360, 800), textScale: 2.0);
    const docId = 'doc-long';
    const title = 'A Very Long Book Title That Should Ellipsize Cleanly';
    const author = 'A Very Long Author Name That Should Not Overflow The Card';
    const snippet = DocumentSearchSnippet(
      before: 'A very long search context before the highlighted term ',
      match: 'Quantum',
      after: ' and a long trailing context that should wrap cleanly to two lines',
    );
    final harness = (await tester.runAsync(
      () => _createSnippetHarness(
        settings: {
          readingSettingKey(docId): encodeReadingPosition(
            const ReadingPosition(pageId: 'source-1', pageIndex: 1),
          )!,
        },
        onDocuments: (query) async => [
          _summary(
            docId,
            title,
            author: author,
            kind: DocumentKind.book,
            pageCount: 120,
            snippets: query != null && query.trim().isNotEmpty
                ? const [snippet]
                : const [],
          ),
        ],
      ),
    ))!;
    addTearDown(() async => harness.dispose());
    final workspace = harness.workspace;
    await tester.pumpWidget(_libraryApp(workspace));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text(title), findsOneWidget);

    await tester.enterText(find.byType(TextField).first, 'quantum');
    await tester.pump(const Duration(milliseconds: 320));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final l10n = _l10nOf(tester);
    expect(workspace.snippetsActive, isTrue);
    expect(find.text(title), findsOneWidget);
    expect(find.text(author), findsOneWidget);
    expect(find.text(l10n.readingProgressFormat(2, 120)), findsOneWidget);
    expect(find.byKey(ValueKey('document-progress-$docId')), findsOneWidget);
    expect(find.byKey(const ValueKey('document-snippet-$docId')), findsOneWidget);
  });
}
