import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/app/workspace_controller.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/l10n/l10n.dart';

/// Test-only repository that executes catalog reads synchronously on the test
/// isolate instead of spawning short-lived worker isolates. This avoids
/// FakeAsync/`Isolate.run` completion stalls in widget tests while production
/// keeps its asynchronous worker path (covered by dedicated repository tests).
class SyncCatalogRepository extends MeowoRepository {
  SyncCatalogRepository({required super.core, required super.libraryRoot});

  @override
  Future<List<DocumentSummary>> listDocumentsAsync({
    bool trash = false,
    bool favorites = false,
    String? folderId,
    String? query,
    String sort = 'updated',
  }) async => super.listDocuments(
    trash: trash,
    favorites: favorites,
    folderId: folderId,
    query: query,
    sort: sort,
  );

  @override
  Future<List<FolderInfo>> listFoldersAsync() async => super.listFolders();

  @override
  Future<TodoListResult> listTodoItemsAsync({
    TodoSmartFilter filter = TodoSmartFilter.all,
    String? listId,
    String? today,
    String? query,
    bool includeCompleted = true,
  }) async => super.listTodoItems(
    filter: filter,
    listId: listId,
    today: today,
    query: query,
    includeCompleted: includeCompleted,
  );
}

class TestHarness {
  TestHarness({
    required this.dir,
    required this.core,
    required this.repository,
    required this.workspace,
  });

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

Future<void> _noopOpenTempSweep() async {}

Future<TestHarness> createHarness() async {
  MeowoApp.debugDefaultOpenTempSweep = _noopOpenTempSweep;
  final dir = await Directory.systemTemp.createTemp('meowo-test-');
  final core = await MeowoCore.open(dir.path);
  final repository = SyncCatalogRepository(core: core, libraryRoot: dir.path);
  final workspace = WorkspaceController(repository: repository);
  await workspace.initialize();
  return TestHarness(
    dir: dir,
    core: core,
    repository: repository,
    workspace: workspace,
  );
}

void setTestSurface(WidgetTester tester, Size size) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Future<void> pumpMeowoApp(WidgetTester tester, TestHarness harness) async {
  await tester.pumpWidget(
    MeowoApp(workspace: harness.workspace, openTempSweep: _noopOpenTempSweep),
  );
  await tester.pumpAndSettle();
}

AppLocalizations l10nOf(WidgetTester tester) {
  final context = tester.element(find.byType(Scaffold).first);
  return AppLocalizations.of(context);
}

/// Writes a small valid two-page vector PDF using only ASCII bytes.
void writeTestPdf(File file, {int padding = 0}) {
  const content1 =
      'BT /F1 24 Tf 40 340 Td (Hello Vector) Tj ET\n'
      '0 0 1 rg 20 20 260 100 re f\n'
      '1 0 0 RG 3 w 20 200 m 280 300 l S\n';
  const content2 =
      'BT /F1 20 Tf 40 340 Td (Page Two) Tj ET\n'
      '0 .6 .2 rg 100 100 100 100 re f\n';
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
  if (padding > 0) add('%${'x' * padding}\n');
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

void writeRedBluePdf(File file) {
  const content =
      '1 0 0 rg 0 200 300 200 re f\n'
      '0 0 1 rg 0 0 300 200 re f\n';
  final objects = <String>[
    '<< /Type /Catalog /Pages 2 0 R >>',
    '<< /Type /Pages /Kids [3 0 R] /Count 1 >>',
    '<< /Type /Page /Parent 2 0 R /MediaBox [0 0 300 400] '
        '/Resources << >> /Contents 4 0 R >>',
    '<< /Length ${content.length} >>\nstream\n${content}endstream',
  ];
  final buffer = BytesBuilder();
  void add(String text) => buffer.add(latin1.encode(text));
  add('%PDF-1.4\n%\u00e2\u00e3\u00cf\u00d3\n');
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
