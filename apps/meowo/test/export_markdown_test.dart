import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/errors.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/data/save_batch.dart';

import 'test_helpers.dart';

void main() {
  test('repository exports notes Markdown atomically and read-only workers work', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final repo = harness.repository;
    final created = repo.createDocument(title: 'Study: notes?', kind: DocumentKind.paged);
    final id = created.document.id;
    final page = repo.getPage(id, pageIndex: 0);
    final layerId = page.layers.first.id;
    repo.saveDocument(
      id,
      SaveBatch()
        ..upsertElement(
          layerId,
          0,
          const TextElement(
            id: 't1',
            x: 20,
            y: 20,
            w: 220,
            h: 80,
            markdown: 'Key **point**',
          ),
        ),
    );

    final target = File('${harness.dir.path}/notes.md');
    final exported = await repo.exportMarkdown(id, target.path);
    expect(exported.path, target.path);
    expect(exported.size, target.lengthSync());
    final content = target.readAsStringSync();
    expect(content, contains('# Study: notes?'));
    expect(content, contains('## Page 1'));
    expect(content, contains('Key **point**'));
    expect(content, contains('Annotations: 0 stroke(s), 1 text box(es), 0 image(s), 0 attachment(s)'));

    expect(
      () => repo.exportMarkdown(id, target.path),
      throwsA(
        isA<MeowoException>()
            .having((e) => e.code, 'code', 'target_exists')
            .having((e) => e.message, 'message', isNotEmpty),
      ),
    );
    expect(target.readAsStringSync(), content);

    final replaced = await repo.exportMarkdown(id, target.path, overwrite: true);
    expect(replaced.path, target.path);
    expect(replaced.size, target.lengthSync());

    final directoryTarget = Directory('${harness.dir.path}/existing-dir')..createSync();
    final marker = File('${directoryTarget.path}/keep.txt')..writeAsStringSync('keep');
    expect(
      () => repo.exportMarkdown(id, directoryTarget.path, overwrite: true),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'target_exists')),
    );
    expect(marker.readAsStringSync(), 'keep');

    final linkTarget = Link('${harness.dir.path}/link.md');
    linkTarget.createSync(target.path);
    expect(
      () => repo.exportMarkdown(id, linkTarget.path, overwrite: true),
      throwsA(isA<MeowoException>().having((e) => e.code, 'code', 'target_exists')),
    );
    expect(target.readAsStringSync(), content);

    expect(
      () => repo.exportMarkdown(id, '${harness.dir.path}/missing/notes.md'),
      throwsA(
        isA<MeowoException>().having((e) => e.code, 'code', 'target_directory_missing'),
      ),
    );
    expect(
      () => repo.exportMarkdown('missing-document', '${harness.dir.path}/none.md'),
      throwsA(
        isA<MeowoException>().having((e) => e.code, 'code', 'document_not_found'),
      ),
    );
  });

  test('read-only repository exports Markdown through a worker without writes', () async {
    final harness = await createHarness();
    addTearDown(harness.dispose);
    final created = harness.repository.createDocument(
      title: 'Read Only Notes',
      kind: DocumentKind.paged,
    );
    final id = created.document.id;
    final secondCore = await MeowoCore.open(harness.dir.path);
    addTearDown(secondCore.close);
    final readOnly = MeowoRepository(core: secondCore, libraryRoot: harness.dir.path);
    expect(readOnly.readOnly, isTrue);

    final target = File('${harness.dir.path}/readonly.md');
    final exported = await readOnly.exportMarkdown(id, target.path);
    expect(exported.path, target.path);
    expect(exported.size, target.lengthSync());
    expect(target.readAsStringSync(), startsWith('# Read Only Notes\n'));
    expect(readOnly.readOnly, isTrue);
  });
}
