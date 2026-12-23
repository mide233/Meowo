import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/data/library_recovery.dart';
import 'package:meowo/startup_error_app.dart';

void main() {
  testWidgets('StartupErrorApp renders proper dark mode surfaces and text', (
    tester,
  ) async {
    tester.platformDispatcher.platformBrightnessTestValue = Brightness.dark;
    addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);

    await tester.pumpWidget(
      StartupErrorApp(
        error: StateError('workspace_open_failed'),
        stack: StackTrace.current,
      ),
    );
    await tester.pumpAndSettle();

    final titleFinder = find.text('Meowo could not start');
    expect(titleFinder, findsOneWidget);
    final titleText = tester.widget<Text>(titleFinder);
    expect(
      titleText.style?.color?.computeLuminance(),
      greaterThan(0.5),
      reason: 'Title should be light-colored on dark card',
    );

    final errorBox = tester.widget<Container>(
      find.byKey(const ValueKey('startup-error-box')),
    );
    final decoration = errorBox.decoration as BoxDecoration;
    expect(
      decoration.color?.computeLuminance(),
      lessThan(0.25),
      reason: 'Error box background should be dark in dark mode',
    );
  });

  test('exportLibraryDirectoryToTarGz streams files and clearLibraryDirectory empties root', () async {
    final temp = await Directory.systemTemp.createTemp('meowo-recovery-test-');
    addTearDown(() async {
      if (await temp.exists()) await temp.delete(recursive: true);
    });

    final lib = Directory('${temp.path}/library')..createSync(recursive: true);
    final sub = Directory('${lib.path}/docs')..createSync(recursive: true);
    await File('${lib.path}/catalog.db').writeAsString('sqlite-bytes');
    await File('${sub.path}/笔记.txt').writeAsString('hello utf8 content');

    final archivePath = '${temp.path}/backup.tar.gz';
    final count = await exportLibraryDirectoryToTarGz(
      libraryPath: lib.path,
      targetPath: archivePath,
    );
    expect(count, 2);

    final compressed = await File(archivePath).readAsBytes();
    final tarBytes = gzip.decode(compressed);
    final tarText = utf8.decode(tarBytes, allowMalformed: true);
    expect(tarText, contains('catalog.db'));
    expect(tarText, contains('sqlite-bytes'));
    expect(tarText, contains('docs/笔记.txt'));
    expect(tarText, contains('hello utf8 content'));

    await clearLibraryDirectory(lib.path);
    expect(await lib.exists(), isTrue);
    expect(lib.listSync(followLinks: false), isEmpty);
  });

  testWidgets('StartupErrorApp clear data confirms before clearing and retrying', (
    tester,
  ) async {
    final lib = Directory.systemTemp.createTempSync('meowo-clear-ui-test-');
    addTearDown(() {
      if (lib.existsSync()) lib.deleteSync(recursive: true);
    });
    final sample = File('${lib.path}/test.db')..writeAsStringSync('data');
    var retried = 0;

    await tester.pumpWidget(
      StartupErrorApp(
        error: StateError('cross-arch'),
        stack: StackTrace.current,
        libraryPath: lib.path,
        onRetryStartup: () async {
          retried++;
        },
      ),
    );
    await tester.pumpAndSettle();

    // Cancel leaves files untouched.
    await tester.tap(find.byKey(const ValueKey('startup-error-clear')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('startup-error-clear-dialog')),
      findsOneWidget,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(sample.existsSync(), isTrue);
    expect(retried, 0);

    // Confirm clears library directory and invokes onRetryStartup once.
    await tester.tap(find.byKey(const ValueKey('startup-error-clear')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('startup-error-clear-confirm')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 250));
    await tester.runAsync(() async {
      final deadline = DateTime.now().add(const Duration(seconds: 2));
      while ((sample.existsSync() || retried == 0) &&
          DateTime.now().isBefore(deadline)) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    });
    await tester.pumpAndSettle();
    expect(sample.existsSync(), isFalse);
    expect(lib.listSync(followLinks: false), isEmpty);
    expect(retried, 1);
  });
}
