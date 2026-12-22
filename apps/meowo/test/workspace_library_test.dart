import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/errors.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';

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
  final dir = await Directory.systemTemp.createTemp('meowo-workspace-test-');
  final core = await MeowoCore.open(dir.path);
  final repository = MeowoRepository(core: core, libraryRoot: dir.path);
  final workspace = WorkspaceController(repository: repository);
  await workspace.initialize();
  return _Harness(dir, core, repository, workspace);
}

void _writeTestPdf(File file) {
  const content1 =
      'BT /F1 24 Tf 40 340 Td (Hello Vector) Tj ET\n'
      '0 0 1 rg 20 20 260 100 re f\n'
      '1 0 0 RG 3 w 20 200 m 280 300 l S\n';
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
  add('trailer\n<< /Size ${objects.length + 1} /Root 1 0 R >>\n');
  add('startxref\n$xref\n%%EOF\n');
  file.writeAsBytesSync(buffer.toBytes());
}

class _RecordingRepository extends MeowoRepository {
  _RecordingRepository({required super.core, required super.libraryRoot});

  final List<String> settingPrefixes = [];
  final List<String> documentSorts = [];
  final List<String?> documentQueries = [];
  final List<
    ({
      bool trash,
      bool favorites,
      String? folderId,
      String? query,
      String sort,
    })
  >
  documentRequests = [];
  int folderListCalls = 0;

  @override
  Future<Map<String, String>> listSettings({String prefix = ''}) {
    settingPrefixes.add(prefix);
    return super.listSettings(prefix: prefix);
  }

  @override
  List<DocumentSummary> listDocuments({
    bool trash = false,
    bool favorites = false,
    String? folderId,
    String? query,
    String sort = 'updated',
  }) {
    documentSorts.add(sort);
    documentQueries.add(query);
    documentRequests.add((
      trash: trash,
      favorites: favorites,
      folderId: folderId,
      query: query,
      sort: sort,
    ));
    return super.listDocuments(
      trash: trash,
      favorites: favorites,
      folderId: folderId,
      query: query,
      sort: sort,
    );
  }

  @override
  Future<List<DocumentSummary>> listDocumentsAsync({
    bool trash = false,
    bool favorites = false,
    String? folderId,
    String? query,
    String sort = 'updated',
  }) {
    documentSorts.add(sort);
    documentQueries.add(query);
    documentRequests.add((
      trash: trash,
      favorites: favorites,
      folderId: folderId,
      query: query,
      sort: sort,
    ));
    return super.listDocumentsAsync(
      trash: trash,
      favorites: favorites,
      folderId: folderId,
      query: query,
      sort: sort,
    );
  }

  @override
  Future<List<FolderInfo>> listFoldersAsync() {
    folderListCalls++;
    return super.listFoldersAsync();
  }
}

class _ControlledCatalogRepository extends MeowoRepository {
  _ControlledCatalogRepository({required super.core, required super.libraryRoot});

  final List<
    ({
      bool trash,
      bool favorites,
      String? folderId,
      String? query,
      String sort,
    })
  >
  documentRequests = [];
  int folderRequests = 0;
  final List<String> settingPrefixes = [];
  Future<List<DocumentSummary>> Function()? onDocuments;
  Future<List<FolderInfo>> Function()? onFolders;
  Future<Map<String, String>> Function(String prefix)? onSettings;

  @override
  Future<List<DocumentSummary>> listDocumentsAsync({
    bool trash = false,
    bool favorites = false,
    String? folderId,
    String? query,
    String sort = 'updated',
  }) {
    documentRequests.add((
      trash: trash,
      favorites: favorites,
      folderId: folderId,
      query: query,
      sort: sort,
    ));
    final handler = onDocuments;
    if (handler != null) return handler();
    return Future.value(const <DocumentSummary>[]);
  }

  @override
  Future<List<FolderInfo>> listFoldersAsync() {
    folderRequests++;
    final handler = onFolders;
    if (handler != null) return handler();
    return Future.value(const <FolderInfo>[]);
  }

  @override
  Future<Map<String, String>> listSettings({String prefix = ''}) {
    settingPrefixes.add(prefix);
    final handler = onSettings;
    if (handler != null) return handler(prefix);
    return Future.value(const <String, String>{});
  }
}

DocumentSummary _summary(
  String id,
  String title, {
  bool favorite = false,
  int updatedAt = 1,
  List<DocumentSearchSnippet> snippets = const [],
}) {
  return DocumentSummary(
    id: id,
    title: title,
    kind: DocumentKind.paged,
    createdAt: 1,
    updatedAt: updatedAt,
    folderId: null,
    favorite: favorite,
    deletedAt: null,
    lastOpened: null,
    pageCount: 1,
    bookFormat: null,
    author: null,
    snippets: snippets,
  );
}

FolderInfo _folder(String id, String name) {
  return FolderInfo(id: id, name: name, parentId: null, createdAt: 1);
}

class _ThrowingSettingsRepository extends MeowoRepository {
  _ThrowingSettingsRepository({required super.core, required super.libraryRoot});

  @override
  Future<Map<String, String>> listSettings({String prefix = ''}) async {
    throw MeowoException('storage_failed', 'Settings are unavailable');
  }
}

class _ToggleSettingsRepository extends MeowoRepository {
  _ToggleSettingsRepository({required super.core, required super.libraryRoot});

  bool fail = false;

  @override
  Future<Map<String, String>> listSettings({String prefix = ''}) async {
    if (fail) throw MeowoException('storage_failed', 'Settings are unavailable');
    return super.listSettings(prefix: prefix);
  }
}

class _CleanupFailingRepository extends MeowoRepository {
  _CleanupFailingRepository({required super.core, required super.libraryRoot});

  @override
  void setSetting(String key, String? value) {
    if (value == null &&
        (key.startsWith(readingKeyPrefix) || key.startsWith(bookmarksKeyPrefix))) {
      throw MeowoException('storage_failed', 'Cleanup is unavailable');
    }
    super.setSetting(key, value);
  }
}

class _GatedSettingsRepository extends MeowoRepository {
  _GatedSettingsRepository({required super.core, required super.libraryRoot});

  Completer<Map<String, String>>? gate;
  Completer<void>? snapshotReady;

  @override
  Future<Map<String, String>> listSettings({String prefix = ''}) async {
    final currentGate = gate;
    if (currentGate == null) return super.listSettings(prefix: prefix);
    final snapshot = await super.listSettings(prefix: prefix);
    snapshotReady?.complete();
    await currentGate.future;
    return snapshot;
  }
}

Future<String> _importBook(_Harness harness, {String name = 'book.pdf'}) async {
  final pdf = File('${harness.dir.path}/$name');
  _writeTestPdf(pdf);
  final result = await harness.workspace.importFile(kind: ImportKind.pdf, path: pdf.path);
  return result.id;
}

void main() {
  test('workspace loads reading progress with prefix, skips malformed entries and survives read failure', () async {
    final harness = await _createHarness();
    addTearDown(harness.dispose);
    final bookId = await _importBook(harness);
    harness.repository.setSetting(
      readingSettingKey(bookId),
      encodeReadingPosition(const ReadingPosition(pageId: 'source-1', pageIndex: 1))!,
    );
    harness.repository.setSetting('reading.malformed', '{not json');
    harness.repository.setSetting(
      readingSettingKey('wrong-version'),
      jsonEncode({'v': 2, 'pageId': 'p', 'pageIndex': 0}),
    );
    harness.repository.setSetting(bookmarksSettingKey(bookId), '{"v":1,"marks":[]}');
    await harness.workspace.showLibrary();

    final recording = _RecordingRepository(core: harness.core, libraryRoot: harness.dir.path);
    final workspace = WorkspaceController(repository: recording);
    addTearDown(workspace.dispose);
    await workspace.initialize();

    expect(recording.settingPrefixes, contains('reading.'));
    expect(workspace.error, isNull);
    expect(workspace.readingPositions.keys, [bookId]);
    expect(workspace.readingPositionFor(bookId)?.pageId, 'source-1');
    expect(workspace.readingPositionFor(bookId)?.pageIndex, 1);
    expect(workspace.readingPositionFor('malformed'), isNull);
    expect(workspace.readingPositionFor('wrong-version'), isNull);

    final failing = _ThrowingSettingsRepository(core: harness.core, libraryRoot: harness.dir.path);
    final failedWorkspace = WorkspaceController(repository: failing);
    addTearDown(failedWorkspace.dispose);
    await failedWorkspace.initialize();
    expect(failedWorkspace.error, isNull);
    expect(failedWorkspace.documents, hasLength(1));
    expect(failedWorkspace.readingPositions, isEmpty);
    await failedWorkspace.refresh();
    expect(failedWorkspace.error, isNull);
    expect(failedWorkspace.documents, hasLength(1));
    expect(failedWorkspace.readingPositions, isEmpty);

    final toggle = _ToggleSettingsRepository(core: harness.core, libraryRoot: harness.dir.path);
    final toggleWorkspace = WorkspaceController(repository: toggle);
    addTearDown(toggleWorkspace.dispose);
    await toggleWorkspace.initialize();
    expect(toggleWorkspace.readingPositionFor(bookId)?.pageIndex, 1);
    toggle.fail = true;
    await toggleWorkspace.refresh();
    expect(toggleWorkspace.error, isNull);
    expect(toggleWorkspace.readingPositions, isEmpty);
    toggle.fail = false;
    await toggleWorkspace.refresh();
    expect(toggleWorkspace.readingPositionFor(bookId)?.pageIndex, 1);
  });

  test('read-only workspace still loads reading progress safely', () async {
    final harness = await _createHarness();
    addTearDown(harness.dispose);
    final bookId = await _importBook(harness);
    harness.repository.setSetting(
      readingSettingKey(bookId),
      encodeReadingPosition(const ReadingPosition(pageId: 'source-1', pageIndex: 1))!,
    );
    final folder = harness.repository.createFolder('Read only folder');
    await harness.workspace.showLibrary();

    final core = await MeowoCore.open(harness.dir.path);
    final repository = MeowoRepository(core: core, libraryRoot: harness.dir.path);
    final workspace = WorkspaceController(repository: repository);
    addTearDown(() {
      workspace.dispose();
      core.close();
    });
    await workspace.initialize();
    expect(workspace.readOnly, isTrue);
    expect(workspace.error, isNull);
    expect(workspace.documents.map((d) => d.id), [bookId]);
    expect(workspace.folders.map((f) => f.id), contains(folder.id));
    expect(workspace.readingPositions.keys, [bookId]);
    expect(workspace.readingPositionFor(bookId)?.pageIndex, 1);

    // Read-only repositories allow the async catalog worker operations.
    expect((await repository.listDocumentsAsync()).map((d) => d.id), [bookId]);
    expect(
      (await repository.listFoldersAsync()).map((f) => f.id),
      contains(folder.id),
    );
  });

  test('Recently opened sort maps to opened through search/filter/sort and orders by last opened', () async {
    final harness = await _createHarness();
    addTearDown(harness.dispose);
    final recording = _RecordingRepository(core: harness.core, libraryRoot: harness.dir.path);
    final workspace = WorkspaceController(repository: recording);
    addTearDown(workspace.dispose);
    await workspace.initialize();

    await workspace.setSort(LibrarySort.opened);
    expect(workspace.sort, LibrarySort.opened);
    await workspace.setQuery('alpha');
    await workspace.setFilter(LibraryFilter.favorites);
    expect(recording.documentSorts.length, greaterThanOrEqualTo(4));
    expect(recording.documentSorts.skip(1).every((sort) => sort == 'opened'), isTrue);
    expect(recording.documentQueries.last, 'alpha');
    expect(recording.documentRequests.first.sort, 'updated');
    expect(recording.documentRequests[1].sort, 'opened');
    expect(recording.documentRequests[2].query, 'alpha');
    expect(recording.documentRequests.last.favorites, isTrue);
    expect(recording.documentRequests.last.trash, isFalse);
    expect(recording.documentRequests.last.query, 'alpha');
    expect(recording.documentRequests.last.sort, 'opened');
    expect(recording.documentRequests.every((request) => request.folderId == null), isTrue);

    final real = harness.workspace;
    await real.createDocument(title: 'Alpha', kind: DocumentKind.paged);
    final alphaId = real.activeTab!.documentId;
    await real.closeTab(real.activeTab!);
    await Future<void>.delayed(const Duration(milliseconds: 15));
    await real.createDocument(title: 'Beta', kind: DocumentKind.paged);
    final betaId = real.activeTab!.documentId;
    await real.closeTab(real.activeTab!);
    await real.setSort(LibrarySort.opened);
    expect(real.documents.map((d) => d.id).toList(), [betaId, alphaId]);

    await Future<void>.delayed(const Duration(milliseconds: 15));
    await real.openDocument(alphaId);
    await real.showLibrary();
    expect(real.sort, LibrarySort.opened);
    expect(real.documents.map((d) => d.id).toList(), [alphaId, betaId]);
  });

  test('reopening or activating an existing tab updates last-opened order without replacing controllers', () async {
    final harness = await _createHarness();
    addTearDown(harness.dispose);
    final workspace = harness.workspace;
    await workspace.createDocument(title: 'Alpha', kind: DocumentKind.paged);
    final alphaId = workspace.activeTab!.documentId;
    final alphaTab = workspace.activeTab!;
    await workspace.showLibrary();
    await Future<void>.delayed(const Duration(milliseconds: 15));
    await workspace.createDocument(title: 'Beta', kind: DocumentKind.paged);
    final betaId = workspace.activeTab!.documentId;
    final betaTab = workspace.activeTab!;
    await workspace.showLibrary();
    await workspace.setSort(LibrarySort.opened);
    expect(workspace.documents.map((d) => d.id).toList(), [betaId, alphaId]);

    await Future<void>.delayed(const Duration(milliseconds: 15));
    await workspace.openDocument(alphaId);
    expect(identical(workspace.activeTab, alphaTab), isTrue);
    await workspace.showLibrary();
    expect(workspace.sort, LibrarySort.opened);
    expect(workspace.documents.map((d) => d.id).toList(), [alphaId, betaId]);

    await Future<void>.delayed(const Duration(milliseconds: 15));
    await workspace.activateTab(betaTab);
    expect(identical(workspace.activeTab, betaTab), isTrue);
    await workspace.showLibrary();
    expect(workspace.documents.map((d) => d.id).toList(), [betaId, alphaId]);
  });

  test('showLibrary refreshes reading progress after editor navigation', () async {
    final harness = await _createHarness();
    addTearDown(harness.dispose);
    final workspace = harness.workspace;
    final bookId = await _importBook(harness);
    final controller = workspace.activeTab!;
    expect(controller.pageIndex, 0);
    await controller.goToPage(1);
    expect(controller.pageIndex, 1);
    final saved = decodeReadingPosition(
      harness.repository.getSetting(readingSettingKey(bookId)),
    );
    expect(saved?.pageIndex, 1);

    await workspace.showLibrary();
    expect(workspace.readingPositionFor(bookId)?.pageIndex, 1);

    await workspace.openDocument(bookId);
    await workspace.activeTab!.goToPage(0);
    await workspace.showLibrary();
    expect(workspace.readingPositionFor(bookId)?.pageIndex, 0);
  });

  test('purge cleans reading and bookmark settings after success while trash and restore preserve them', () async {
    final harness = await _createHarness();
    addTearDown(harness.dispose);
    final workspace = harness.workspace;
    final repository = harness.repository;

    Future<String> createDoc(String title) async {
      await workspace.createDocument(title: title, kind: DocumentKind.paged);
      final id = workspace.activeTab!.documentId;
      await workspace.closeTab(workspace.activeTab!);
      return id;
    }

    void seedSettings(String id) {
      repository.setSetting(
        readingSettingKey(id),
        encodeReadingPosition(ReadingPosition(pageId: 'page-$id', pageIndex: 1))!,
      );
      repository.setSetting(
        bookmarksSettingKey(id),
        encodeBookmarks([BookmarkEntry(pageId: 'page-$id', label: 'Mark')])!,
      );
    }

    void expectSettings(String id, {required bool present}) {
      expect(
        repository.getSetting(readingSettingKey(id)),
        present ? isNotNull : isNull,
        reason: 'reading setting for $id',
      );
      expect(
        repository.getSetting(bookmarksSettingKey(id)),
        present ? isNotNull : isNull,
        reason: 'bookmarks setting for $id',
      );
    }

    final a = await createDoc('A');
    final b = await createDoc('B');
    seedSettings(a);
    seedSettings(b);
    await workspace.refresh();
    expect(workspace.readingPositionFor(a)?.pageIndex, 1);

    await workspace.deleteDocument(a);
    expectSettings(a, present: true);
    await workspace.restoreDocument(a);
    expectSettings(a, present: true);
    await workspace.deleteDocument(a);
    await workspace.purgeDocument(a);
    expectSettings(a, present: false);
    expectSettings(b, present: true);
    expect(workspace.readingPositionFor(a), isNull);
    expect(workspace.readingPositionFor(b)?.pageIndex, 1);

    final c = await createDoc('C');
    final d = await createDoc('D');
    final e = await createDoc('E');
    for (final id in [c, d, e]) {
      seedSettings(id);
    }
    await workspace.refresh();
    await workspace.bulkTrash([c, d]);
    await workspace.bulkPurge([c, d]);
    expectSettings(c, present: false);
    expectSettings(d, present: false);
    expectSettings(e, present: true);

    final f = await createDoc('F');
    final g = await createDoc('G');
    for (final id in [f, g]) {
      seedSettings(id);
    }
    await workspace.refresh();
    await workspace.deleteDocument(f);
    await workspace.deleteDocument(g);
    await workspace.restoreDocument(f);
    await workspace.emptyTrash();
    expectSettings(g, present: false);
    expectSettings(f, present: true);
    expectSettings(e, present: true);
    expect(workspace.readingPositionFor(g), isNull);
    expect(workspace.readingPositionFor(f)?.pageIndex, 1);
  });

  test('purge succeeds when best-effort settings cleanup fails', () async {
    final harness = await _createHarness();
    addTearDown(harness.dispose);
    await harness.workspace.createDocument(title: 'Blocked cleanup', kind: DocumentKind.paged);
    final id = harness.workspace.activeTab!.documentId;
    await harness.workspace.closeTab(harness.workspace.activeTab!);
    harness.repository.setSetting(
      readingSettingKey(id),
      encodeReadingPosition(ReadingPosition(pageId: 'page-$id', pageIndex: 0))!,
    );
    harness.repository.setSetting(
      bookmarksSettingKey(id),
      encodeBookmarks([BookmarkEntry(pageId: 'page-$id')])!,
    );
    await harness.workspace.deleteDocument(id);

    final repository = _CleanupFailingRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final workspace = WorkspaceController(repository: repository);
    addTearDown(workspace.dispose);
    await workspace.initialize();
    expect(workspace.readingPositionFor(id)?.pageIndex, 0);

    await workspace.purgeDocument(id);
    expect(harness.repository.listDocuments(trash: true), isEmpty);
    expect(harness.repository.listDocuments().any((doc) => doc.id == id), isFalse);
    expect(workspace.readingPositionFor(id), isNull);
    // In Storage vNext, purge_document atomically deletes reading_progress and
    // bookmarks inside SQLite even when best-effort Dart cleanup throws.
    expect(harness.repository.getSetting(readingSettingKey(id)), isNull);
    expect(harness.repository.getSetting(bookmarksSettingKey(id)), isNull);
  });

  test('stale in-flight reading settings load cannot resurrect purged progress', () async {
    final harness = await _createHarness();
    addTearDown(harness.dispose);
    await harness.workspace.createDocument(title: 'Stale', kind: DocumentKind.paged);
    final id = harness.workspace.activeTab!.documentId;
    await harness.workspace.closeTab(harness.workspace.activeTab!);
    harness.repository.setSetting(
      readingSettingKey(id),
      encodeReadingPosition(ReadingPosition(pageId: 'page-$id', pageIndex: 1))!,
    );
    harness.repository.setSetting(
      bookmarksSettingKey(id),
      encodeBookmarks([BookmarkEntry(pageId: 'page-$id')])!,
    );
    await harness.workspace.deleteDocument(id);

    final repository = _GatedSettingsRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final workspace = WorkspaceController(repository: repository);
    addTearDown(workspace.dispose);
    await workspace.initialize();
    expect(workspace.readingPositionFor(id)?.pageIndex, 1);

    final gate = Completer<Map<String, String>>();
    final snapshotReady = Completer<void>();
    repository.gate = gate;
    repository.snapshotReady = snapshotReady;
    final inflight = workspace.refresh();
    await snapshotReady.future;

    await workspace.purgeDocument(id);
    expect(workspace.readingPositionFor(id), isNull);
    expect(harness.repository.getSetting(readingSettingKey(id)), isNull);

    gate.complete(const {});
    await inflight;
    expect(workspace.readingPositionFor(id), isNull);
    expect(workspace.readingPositions, isEmpty);
  });

  test('repository async catalog methods match sync results across filters and sorts', () async {
    final harness = await _createHarness();
    addTearDown(harness.dispose);
    final repository = harness.repository;
    final alpha = repository.createDocument(title: 'Alpha', kind: DocumentKind.paged);
    final beta = repository.createDocument(title: 'Beta', kind: DocumentKind.paged);
    final folder = repository.createFolder('Studies');
    repository.moveDocument(alpha.document.id, folder.id);
    repository.toggleFavorite(beta.document.id);
    repository.deleteDocument(beta.document.id);

    Future<void> expectParity({
      bool trash = false,
      bool favorites = false,
      String? folderId,
      String? query,
      String sort = 'updated',
    }) async {
      final sync = repository.listDocuments(
        trash: trash,
        favorites: favorites,
        folderId: folderId,
        query: query,
        sort: sort,
      );
      final async = await repository.listDocumentsAsync(
        trash: trash,
        favorites: favorites,
        folderId: folderId,
        query: query,
        sort: sort,
      );
      expect(async.map((doc) => doc.id), sync.map((doc) => doc.id));
    }

    await expectParity();
    await expectParity(sort: 'title');
    await expectParity(sort: 'created');
    await expectParity(sort: 'opened');
    await expectParity(folderId: folder.id);
    await expectParity(query: 'Alp');
    await expectParity(trash: true);
    repository.restoreDocument(beta.document.id);
    await expectParity(favorites: true);

    final folders = repository.listFolders();
    final asyncFolders = await repository.listFoldersAsync();
    expect(asyncFolders.map((f) => f.id), folders.map((f) => f.id));
    expect(asyncFolders.single.name, 'Studies');
  });

  test('catalog refresh forwards filter, folder, query and sort arguments', () async {
    final harness = await _createHarness();
    addTearDown(harness.dispose);
    final repository = _ControlledCatalogRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final workspace = WorkspaceController(repository: repository);
    addTearDown(workspace.dispose);
    await workspace.initialize();
    expect(repository.documentRequests, hasLength(1));
    expect(
      repository.documentRequests.single,
      (
        trash: false,
        favorites: false,
        folderId: null,
        query: '',
        sort: 'updated',
      ),
    );
    expect(repository.folderRequests, 1);

    await workspace.setFilter(LibraryFilter.trash);
    expect(repository.documentRequests.last.trash, isTrue);
    expect(repository.documentRequests.last.favorites, isFalse);
    expect(repository.documentRequests.last.folderId, isNull);

    await workspace.setFolder('folder-1');
    expect(workspace.filter, LibraryFilter.all);
    expect(repository.documentRequests.last.folderId, 'folder-1');
    expect(repository.documentRequests.last.trash, isFalse);
    expect(repository.documentRequests.last.favorites, isFalse);
    final countBeforeNoop = repository.documentRequests.length;
    await workspace.setFolder('folder-1');
    expect(repository.documentRequests.length, countBeforeNoop);

    await workspace.setQuery(' Algebra ');
    expect(repository.documentRequests.last.query, ' Algebra ');
    expect(repository.documentRequests.last.folderId, 'folder-1');

    await workspace.setFilter(LibraryFilter.favorites);
    expect(repository.documentRequests.last.favorites, isTrue);
    expect(repository.documentRequests.last.folderId, isNull);

    await workspace.setSort(LibrarySort.title);
    expect(repository.documentRequests.last.sort, 'title');

    await workspace.refresh();
    expect(repository.folderRequests, 2);
  });

  test('catalog refresh is latest-wins and drops stale successes and errors', () async {
    final harness = await _createHarness();
    addTearDown(harness.dispose);
    final repository = _ControlledCatalogRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final documentGates = <Completer<List<DocumentSummary>>>[];
    final folderGates = <Completer<List<FolderInfo>>>[];
    repository.onDocuments = () {
      final gate = Completer<List<DocumentSummary>>();
      documentGates.add(gate);
      return gate.future;
    };
    repository.onFolders = () {
      final gate = Completer<List<FolderInfo>>();
      folderGates.add(gate);
      return gate.future;
    };
    final workspace = WorkspaceController(repository: repository);
    addTearDown(workspace.dispose);

    final init = workspace.initialize();
    expect(documentGates, hasLength(1));
    expect(folderGates, hasLength(1));
    expect(workspace.loading, isTrue);
    documentGates[0].complete([_summary('init', 'Initial')]);
    folderGates[0].complete([_folder('folders-init', 'Initial Folder')]);
    await init;
    expect(workspace.documents.single.id, 'init');
    expect(workspace.folders.single.id, 'folders-init');
    expect(workspace.loading, isFalse);

    final slow = workspace.setQuery('slow');
    final fast = workspace.setQuery('fast');
    expect(documentGates, hasLength(3));
    expect(repository.documentRequests[1].query, 'slow');
    expect(repository.documentRequests[2].query, 'fast');
    documentGates[2].complete([_summary('fast', 'Fast')]);
    await fast;
    expect(workspace.documents.single.id, 'fast');
    expect(workspace.loading, isFalse);
    documentGates[1].complete([_summary('slow', 'Slow')]);
    await slow;
    expect(workspace.documents.single.id, 'fast');
    expect(workspace.error, isNull);
    expect(workspace.loading, isFalse);

    final slowFailure = workspace.setQuery('slow-fail');
    final latest = workspace.setQuery('latest');
    expect(documentGates, hasLength(5));
    documentGates[4].complete([_summary('latest', 'Latest')]);
    await latest;
    expect(workspace.documents.single.id, 'latest');
    documentGates[3].completeError(
      MeowoException('storage_failed', 'stale failure'),
    );
    await slowFailure;
    expect(workspace.documents.single.id, 'latest');
    expect(workspace.error, isNull);
    expect(workspace.loading, isFalse);

    final slowFolders = workspace.refresh(
      reloadFolders: true,
      reloadReadingProgress: false,
    );
    final fastFolders = workspace.refresh(
      reloadFolders: true,
      reloadReadingProgress: false,
    );
    expect(documentGates, hasLength(7));
    expect(folderGates, hasLength(3));
    documentGates[6].complete([_summary('docs-fast-folders', 'Docs Fast')]);
    folderGates[2].complete([_folder('folder-fast', 'Fast Folder')]);
    await fastFolders;
    expect(workspace.documents.single.id, 'docs-fast-folders');
    expect(workspace.folders.single.id, 'folder-fast');
    documentGates[5].complete([_summary('docs-slow-folders', 'Docs Slow')]);
    folderGates[1].complete([_folder('folder-slow', 'Slow Folder')]);
    await slowFolders;
    expect(workspace.documents.single.id, 'docs-fast-folders');
    expect(workspace.folders.single.id, 'folder-fast');
    expect(workspace.loading, isFalse);
  });

  test('catalog errors retain previous items and recover on retry', () async {
    final harness = await _createHarness();
    addTearDown(harness.dispose);
    final repository = _ControlledCatalogRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    var mode = 'initial';
    repository.onDocuments = () async {
      if (mode == 'failDocuments') {
        throw MeowoException('storage_failed', 'catalog down');
      }
      if (mode == 'failFolders') return [_summary('partial', 'Partial')];
      if (mode == 'recovered') return [_summary('new', 'New')];
      return [_summary('old', 'Old')];
    };
    repository.onFolders = () async {
      if (mode == 'failFolders') {
        throw MeowoException('workspace_unavailable', 'folders down');
      }
      if (mode == 'recovered') return [_folder('new-folder', 'New Folder')];
      return [_folder('old-folder', 'Old Folder')];
    };
    final workspace = WorkspaceController(repository: repository);
    addTearDown(workspace.dispose);
    await workspace.initialize();
    expect(workspace.documents.single.id, 'old');
    expect(workspace.folders.single.id, 'old-folder');

    mode = 'failDocuments';
    await workspace.refresh(reloadReadingProgress: false);
    expect(workspace.error, 'catalog down');
    expect(workspace.documents.single.id, 'old');
    expect(workspace.folders.single.id, 'old-folder');
    expect(workspace.loading, isFalse);

    mode = 'failFolders';
    await workspace.refresh(reloadReadingProgress: false);
    expect(workspace.error, 'folders down');
    expect(workspace.documents.single.id, 'old');
    expect(workspace.folders.single.id, 'old-folder');
    expect(workspace.loading, isFalse);

    mode = 'recovered';
    await workspace.refresh(reloadReadingProgress: false);
    expect(workspace.error, isNull);
    expect(workspace.documents.single.id, 'new');
    expect(workspace.folders.single.id, 'new-folder');
    expect(workspace.loading, isFalse);
  });

  test('catalog loading retains previous documents until latest result arrives', () async {
    final harness = await _createHarness();
    addTearDown(harness.dispose);
    final repository = _ControlledCatalogRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final documentGates = <Completer<List<DocumentSummary>>>[];
    repository.onDocuments = () {
      final gate = Completer<List<DocumentSummary>>();
      documentGates.add(gate);
      return gate.future;
    };
    repository.onFolders = () async => const <FolderInfo>[];
    final workspace = WorkspaceController(repository: repository);
    addTearDown(workspace.dispose);

    final init = workspace.initialize();
    expect(workspace.loading, isTrue);
    expect(workspace.documents, isEmpty);
    documentGates[0].complete([_summary('a', 'Alpha')]);
    await init;
    expect(workspace.loading, isFalse);
    expect(workspace.documents.single.id, 'a');

    final refresh = workspace.refresh(reloadReadingProgress: false);
    expect(workspace.loading, isTrue);
    expect(workspace.documents.single.id, 'a');
    expect(documentGates, hasLength(2));
    var notifications = 0;
    workspace.addListener(() => notifications++);
    documentGates[1].complete([_summary('b', 'Beta')]);
    await refresh;
    expect(workspace.loading, isFalse);
    expect(workspace.documents.single.id, 'b');
    expect(notifications, greaterThanOrEqualTo(1));
  });

  test('catalog query and snippets activate only with latest applied documents', () async {
    final harness = await _createHarness();
    addTearDown(harness.dispose);
    final repository = _ControlledCatalogRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    final documentGates = <Completer<List<DocumentSummary>>>[];
    repository.onDocuments = () {
      final gate = Completer<List<DocumentSummary>>();
      documentGates.add(gate);
      return gate.future;
    };
    repository.onFolders = () async => const <FolderInfo>[];
    final workspace = WorkspaceController(repository: repository);
    addTearDown(workspace.dispose);

    const initSnippet = DocumentSearchSnippet(before: 'init ', match: 'Init', after: '');
    const alphaSnippet = DocumentSearchSnippet(
      before: 'one ',
      match: 'Alpha',
      after: ' two',
    );
    const fastSnippet = DocumentSearchSnippet(before: '', match: 'Fast', after: ' s');
    const slowSnippet = DocumentSearchSnippet(before: '', match: 'Slow', after: ' s');
    const latestSnippet = DocumentSearchSnippet(before: '', match: 'Latest', after: ' l');

    final init = workspace.initialize();
    expect(documentGates, hasLength(1));
    documentGates[0].complete([
      _summary('init', 'Initial', snippets: const [initSnippet]),
    ]);
    await init;
    expect(workspace.catalogQuery, '');
    expect(workspace.snippetsActive, isFalse);

    final firstSearch = workspace.setQuery('  alpha  ');
    expect(documentGates, hasLength(2));
    expect(workspace.query, '  alpha  ');
    expect(workspace.catalogQuery, '');
    expect(workspace.snippetsActive, isFalse);
    expect(workspace.documents.single.id, 'init');
    documentGates[1].complete([
      _summary('alpha', 'Alpha', snippets: const [alphaSnippet]),
    ]);
    await firstSearch;
    expect(workspace.error, isNull);
    expect(workspace.catalogQuery, 'alpha');
    expect(workspace.snippetsActive, isTrue);
    expect(workspace.documents.single.snippets.single.match, 'Alpha');

    final slow = workspace.setQuery('slow');
    final fast = workspace.setQuery('fast');
    expect(documentGates, hasLength(4));
    expect(repository.documentRequests[2].query, 'slow');
    expect(repository.documentRequests[3].query, 'fast');
    expect(workspace.catalogQuery, 'alpha');
    expect(workspace.snippetsActive, isFalse);
    expect(workspace.documents.single.id, 'alpha');
    documentGates[3].complete([
      _summary('fast', 'Fast', snippets: const [fastSnippet]),
    ]);
    await fast;
    expect(workspace.documents.single.id, 'fast');
    expect(workspace.catalogQuery, 'fast');
    expect(workspace.snippetsActive, isTrue);
    expect(workspace.documents.single.snippets.single.match, 'Fast');
    documentGates[2].complete([
      _summary('slow', 'Slow', snippets: const [slowSnippet]),
    ]);
    await slow;
    expect(workspace.documents.single.id, 'fast');
    expect(workspace.catalogQuery, 'fast');
    expect(workspace.snippetsActive, isTrue);
    expect(workspace.documents.single.snippets.single.match, 'Fast');

    final slowError = workspace.setQuery('slow-error');
    final latest = workspace.setQuery('latest');
    expect(documentGates, hasLength(6));
    documentGates[5].complete([
      _summary('latest', 'Latest', snippets: const [latestSnippet]),
    ]);
    await latest;
    expect(workspace.catalogQuery, 'latest');
    expect(workspace.snippetsActive, isTrue);
    expect(workspace.documents.single.snippets.single.match, 'Latest');
    documentGates[4].completeError(
      MeowoException('storage_failed', 'stale failure'),
    );
    await slowError;
    expect(workspace.error, isNull);
    expect(workspace.documents.single.id, 'latest');
    expect(workspace.catalogQuery, 'latest');
    expect(workspace.snippetsActive, isTrue);

    repository.onDocuments = () async =>
        throw MeowoException('storage_failed', 'catalog down');
    await workspace.refresh(reloadReadingProgress: false);
    expect(workspace.error, 'catalog down');
    expect(workspace.documents.single.id, 'latest');
    expect(workspace.documents.single.snippets.single.match, 'Latest');
    expect(workspace.catalogQuery, 'latest');
    expect(workspace.snippetsActive, isFalse);

    repository.onDocuments = () async => [
      _summary('latest', 'Latest', snippets: const [latestSnippet]),
    ];
    await workspace.refresh(reloadReadingProgress: false);
    expect(workspace.error, isNull);
    expect(workspace.catalogQuery, 'latest');
    expect(workspace.snippetsActive, isTrue);

    await workspace.setQuery('');
    expect(workspace.catalogQuery, '');
    expect(workspace.snippetsActive, isFalse);
  });

  test('open tab metadata merge preserves catalog search snippets', () async {
    final harness = await _createHarness();
    addTearDown(harness.dispose);
    final repository = _ControlledCatalogRepository(
      core: harness.core,
      libraryRoot: harness.dir.path,
    );
    repository.onDocuments = () async => const <DocumentSummary>[];
    repository.onFolders = () async => const <FolderInfo>[];
    final workspace = WorkspaceController(repository: repository);
    addTearDown(workspace.dispose);
    await workspace.initialize();

    final created = harness.repository.createDocument(
      title: 'Original',
      kind: DocumentKind.paged,
    );
    final id = created.document.id;
    await workspace.openDocument(id);
    final tab = workspace.activeTab!;
    expect(tab.meta.title, 'Original');

    const snippet = DocumentSearchSnippet(
      before: 'context ',
      match: 'Match',
      after: ' tail',
    );
    repository.onDocuments = () async => [
      _summary(
        id,
        'Older Snapshot',
        updatedAt: tab.meta.updatedAt - 10,
        snippets: const [snippet],
      ),
    ];
    await workspace.setQuery('match');
    expect(workspace.catalogQuery, 'match');
    expect(workspace.snippetsActive, isTrue);
    expect(workspace.documents.single.title, 'Original');
    expect(workspace.documents.single.updatedAt, tab.meta.updatedAt);
    expect(workspace.documents.single.snippets.single.match, 'Match');
    expect(workspace.documents.single.snippets.single.before, 'context ');

    await workspace.renameDocument(id, 'Renamed');
    expect(workspace.documents.single.title, 'Renamed');
    expect(workspace.documents.single.snippets.single.text, 'context Match tail');
    expect(workspace.snippetsActive, isTrue);
  });
}
