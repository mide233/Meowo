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
    return super.listDocuments(
      trash: trash,
      favorites: favorites,
      folderId: folderId,
      query: query,
      sort: sort,
    );
  }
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
    expect(workspace.readingPositions.keys, [bookId]);
    expect(workspace.readingPositionFor(bookId)?.pageIndex, 1);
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
    // Cleanup genuinely failed, yet the purge completed without throwing.
    expect(harness.repository.getSetting(readingSettingKey(id)), isNotNull);
    expect(harness.repository.getSetting(bookmarksSettingKey(id)), isNotNull);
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
}
