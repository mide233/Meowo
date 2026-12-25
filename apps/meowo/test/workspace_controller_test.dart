import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/errors.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';

import 'test_helpers.dart';

void main() {
  test('workspace imports PDF and Markdown with progress state reset', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final workspace = harness.workspace;
    final pdf = File('${harness.dir.path}/book.pdf');
    writeTestPdf(pdf);
    final progressPath = '${harness.dir.path}/progress-check.json';

    final result = await workspace.importFile(
      kind: ImportKind.pdf,
      path: pdf.path,
    );
    expect(workspace.importing, isFalse);
    expect(workspace.importKind, isNull);
    expect(workspace.importProgress, isNull);
    expect(result.pages, 2);
    expect(workspace.documents.map((d) => d.id), contains(result.id));
    expect(workspace.activeTab?.documentId, result.id);
    expect(workspace.activeTab!.page!.sourceIndex, 0);

    final markdown = File('${harness.dir.path}/note.md')
      ..writeAsStringSync('# Heading\n\nSome body text');
    final md = await workspace.importFile(kind: ImportKind.markdown, path: markdown.path);
    expect(md.pages, 1);
    expect(workspace.activeTab?.documentId, md.id);
    expect(
      (workspace.activeTab!.page!.layers.first.elements.first as TextElement)
          .markdown,
      contains('Some body text'),
    );
    expect(File(progressPath).existsSync(), isFalse);
  });

  test('workspace filters, folders, preferences and snapshot export', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final workspace = harness.workspace;
    await workspace.createDocument(title: 'Alpha', kind: DocumentKind.paged);
    final aId = workspace.activeTab!.documentId;
    await workspace.createDocument(title: 'Beta', kind: DocumentKind.infinite);
    final bId = workspace.activeTab!.documentId;
    await workspace.setLocale('zh');
    await workspace.setThemeMode(ThemeMode.dark);
    expect(workspace.locale, const Locale('zh'));
    expect(workspace.themeMode, ThemeMode.dark);
    expect(harness.repository.getSetting('locale'), 'zh');

    // Close tabs and show the library so list operations are visible.
    for (final tab in List.of(workspace.tabs)) {
      await workspace.closeTab(tab);
    }
    await workspace.showLibrary();
    expect(workspace.tabs, isEmpty);
    expect(workspace.documents, hasLength(2));
    await workspace.setFilter(LibraryFilter.favorites);
    expect(workspace.documents, isEmpty);
    await workspace.setFilter(LibraryFilter.all);
    await workspace.createFolder('Studies');
    final folder = workspace.folders.single;
    await workspace.moveDocument(aId, folder.id);
    await workspace.setFolder(folder.id);
    expect(workspace.documents.single.id, aId);
    await workspace.setFolder(null);
    await workspace.setQuery('Beta');
    expect(workspace.documents.single.id, bId);
    await workspace.setQuery('');
    await workspace.setSort(LibrarySort.title);
    expect(workspace.documents.first.title, 'Alpha');

    final target = File('${harness.dir.path}/snapshot.meowo');
    final exported = await workspace.exportDocument(bId, target.path);
    expect(exported.path, target.path);
    expect(target.existsSync(), isTrue);
    await workspace.showLibrary();
    await workspace.openDocument(bId);
    expect(workspace.activeTab?.documentId, bId);
    await workspace.setLocale(null);
    expect(workspace.locale, isNull);
  });

  test('read-only workspace rejects imports and keeps state clean', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final second = await _openSecond(harness);
    addTearDown(second.dispose);
    final workspace2 = second.workspace;
    expect(workspace2.readOnly, isTrue);
    final pdf = File('${harness.dir.path}/book.pdf');
    writeTestPdf(pdf);
    await expectLater(
      workspace2.importFile(kind: ImportKind.pdf, path: pdf.path),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'workspace_read_only')),
    );
    expect(workspace2.importing, isFalse);
    expect(workspace2.importKind, isNull);
  });

  test('bulkDocumentAction returns affected count and publishTempFile publishes atomically', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final repo = harness.repository;
    final d1 = repo.createDocument(title: 'Bulk 1', kind: DocumentKind.paged);
    final d2 = repo.createDocument(title: 'Bulk 2', kind: DocumentKind.paged);
    final affected = repo.bulkDocumentAction(
      [d1.document.id, d2.document.id],
      'trash',
    );
    expect(affected, 2);

    final extDir = await Directory.systemTemp.createTemp('meowo_pub_test_');
    addTearDown(() async {
      if (await extDir.exists()) await extDir.delete(recursive: true);
    });
    final tmp = File('${extDir.path}/src.tmp');
    final dst = File('${extDir.path}/dst.png');
    await tmp.writeAsString('v1', flush: true);
    repo.publishTempFile(tmp.path, dst.path, overwrite: false);
    expect(await dst.readAsString(), 'v1');
    await tmp.writeAsString('v2', flush: true);
    expect(
      () => repo.publishTempFile(tmp.path, dst.path, overwrite: false),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'target_exists')),
    );
    repo.publishTempFile(tmp.path, dst.path, overwrite: true);
    expect(await dst.readAsString(), 'v2');
  });
}

class _Second {
  _Second(this.core, this.workspace);
  final MeowoCore core;
  final WorkspaceController workspace;

  void dispose() {
    workspace.dispose();
    core.close();
  }
}

Future<_Second> _openSecond(TestHarness harness) async {
  final core = await MeowoCore.open(harness.dir.path);
  final repository = MeowoRepository(core: core, libraryRoot: harness.dir.path);
  final workspace = WorkspaceController(repository: repository);
  await workspace.initialize();
  return _Second(core, workspace);
}
