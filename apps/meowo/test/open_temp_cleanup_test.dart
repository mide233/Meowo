import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/app/meowo_app.dart';
import 'package:meowo/platform/open_temp_cleanup.dart';

import 'test_helpers.dart';

const String _docA = '0194a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b';
const String _docB = '0194a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5c';
final DateTime _now = DateTime.utc(2026, 12, 20, 12);
final DateTime _old = _now.subtract(const Duration(days: 8));

String _uuid(int index) =>
    '00000000-0000-4000-8000-${index.toRadixString(16).padLeft(12, '0')}';

Future<void> _setModified(String path, DateTime time) async {
  final seconds = time.toUtc().millisecondsSinceEpoch ~/ 1000;
  final result = await Process.run('touch', [
    '-m',
    '-d',
    '@$seconds',
    path,
  ]);
  if (result.exitCode != 0) {
    throw StateError('touch failed: ${result.stderr}');
  }
}

Directory _root(Directory tempRoot) =>
    Directory('${tempRoot.path}${Platform.pathSeparator}meowo-open');

Future<Directory> _makeLeafAt(
  String docPath,
  int index,
  DateTime modified, {
  bool withFile = true,
  bool nested = false,
}) async {
  final leaf = Directory(
    '$docPath${Platform.pathSeparator}${_uuid(index)}',
  )..createSync(recursive: true);
  if (withFile) {
    File(
      '${leaf.path}${Platform.pathSeparator}asset.txt',
    ).writeAsStringSync('asset $index');
  }
  if (nested) {
    File(
      '${leaf.path}${Platform.pathSeparator}nested${Platform.pathSeparator}inner.txt',
    )
      ..createSync(recursive: true)
      ..writeAsStringSync('nested $index');
  }
  await _setModified(leaf.path, modified);
  return leaf;
}

String _baseName(String path) {
  final sep = Platform.pathSeparator;
  var trimmed = path;
  while (trimmed.length > 1 && trimmed.endsWith(sep)) {
    trimmed = trimmed.substring(0, trimmed.length - 1);
  }
  final index = trimmed.lastIndexOf(sep);
  return index < 0 ? trimmed : trimmed.substring(index + 1);
}

List<Directory> _leafDirs(Directory doc) {
  final uuid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
  );
  return doc
      .listSync(followLinks: false)
      .whereType<Directory>()
      .where((entity) => uuid.hasMatch(_baseName(entity.path)))
      .toList();
}

bool _isLink(String path) =>
    FileSystemEntity.typeSync(path, followLinks: false) ==
    FileSystemEntityType.link;

void main() {
  late Directory tempRoot;

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('meowo-open-cleanup-test-');
  });

  tearDown(() {
    OpenTempRegistry.instance.clear();
    try {
      tempRoot.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('openTempFileName sanitizes unsafe characters and UTF-8 byte length', () {
    expect(openTempFileName('report.pdf'), 'report.pdf');
    expect(openTempFileName('a/b\\c:d*e?f"g<h>i|j'), 'a_b_c_d_e_f_g_h_i_j');
    expect(openTempFileName('bad\nname\u0001.txt'), 'bad_name_.txt');
    expect(openTempFileName(' .. '), 'asset');
    final long = '笔' * 200;
    final sanitized = openTempFileName('$long.png');
    expect(sanitized.endsWith('.png'), isTrue);
    expect(utf8.encode(sanitized).length, lessThanOrEqualTo(200));
    expect(sanitized.runes.length, greaterThan(1));
  });

  test('deletes only old leaf directories and preserves root and doc parents', () async {
    final root = _root(tempRoot)..createSync();
    final doc = Directory('${root.path}/$_docA')..createSync();
    final oldLeaf = await _makeLeafAt(
      doc.path,
      1,
      _old,
      nested: true,
    );
    final oldEmptyLeaf = await _makeLeafAt(
      doc.path,
      2,
      _old,
      withFile: false,
    );
    final recentLeaf = await _makeLeafAt(
      doc.path,
      3,
      _now.subtract(const Duration(days: 6)),
    );
    final futureLeaf = await _makeLeafAt(
      doc.path,
      4,
      _now.add(const Duration(hours: 1)),
    );
    final justUnderMinAge = await _makeLeafAt(
      doc.path,
      5,
      _now.subtract(const Duration(days: 7)).add(const Duration(seconds: 1)),
    );

    final report = await sweepOpenTemp(
      tempRoot: tempRoot,
      now: _now,
      minAge: const Duration(days: 7),
      registry: OpenTempRegistry(),
    );

    expect(report.deletedLeaves, 2);
    expect(report.scannedEntries, lessThanOrEqualTo(openTempMaxEntries));
    expect(oldLeaf.existsSync(), isFalse);
    expect(oldEmptyLeaf.existsSync(), isFalse);
    expect(recentLeaf.existsSync(), isTrue);
    expect(futureLeaf.existsSync(), isTrue);
    expect(justUnderMinAge.existsSync(), isTrue);
    expect(
      File(
        '${recentLeaf.path}/asset.txt',
      ).existsSync(),
      isTrue,
    );
    expect(root.existsSync(), isTrue);
    expect(doc.existsSync(), isTrue);
  });

  test('preserves protected leaves from registry and protectedPaths', () async {
    final root = _root(tempRoot)..createSync();
    final doc = Directory('${root.path}/$_docA')..createSync();
    final registryLeaf = await _makeLeafAt(doc.path, 10, _old);
    final injectedLeaf = await _makeLeafAt(doc.path, 11, _old);
    final removableLeaf = await _makeLeafAt(doc.path, 12, _old);

    final registry = OpenTempRegistry();
    final sep = Platform.pathSeparator;
    registry.protect(
      '${root.path}$sep$_docA$sep.$sep..$sep$_docA$sep${_uuid(10)}$sep',
    );
    expect(
      registry.protectedPaths,
      [normalizeOpenTempPath(registryLeaf.path)],
    );
    expect(registry.isProtected(registryLeaf.path), isTrue);
    expect(registry.isProtected(removableLeaf.path), isFalse);

    final report = await sweepOpenTemp(
      tempRoot: tempRoot,
      now: _now,
      registry: registry,
      protectedPaths: [
        '${root.path}/$_docA/${_uuid(11)}/../${_uuid(11)}/',
      ],
    );

    expect(report.deletedLeaves, 1);
    expect(report.protectedLeaves, 2);
    expect(registryLeaf.existsSync(), isTrue);
    expect(injectedLeaf.existsSync(), isTrue);
    expect(removableLeaf.existsSync(), isFalse);
  });

  test('preserves leaves protected after the sweep has started', () async {
    final root = _root(tempRoot)..createSync();
    final doc = Directory('${root.path}/$_docA')..createSync();
    final leaf = await _makeLeafAt(doc.path, 13, _old);
    final registry = OpenTempRegistry();

    final pending = sweepOpenTemp(
      tempRoot: tempRoot,
      now: _now,
      registry: registry,
    );
    registry.protect(leaf.path);
    final report = await pending;

    expect(report.deletedLeaves, 0);
    expect(report.protectedLeaves, 1);
    expect(leaf.existsSync(), isTrue);
    expect(File('${leaf.path}/asset.txt').existsSync(), isTrue);
    expect(root.existsSync(), isTrue);
    expect(doc.existsSync(), isTrue);
  });

  test('protectOpenTempPath registers normalized paths on the default registry', () async {
    final root = _root(tempRoot)..createSync();
    final doc = Directory('${root.path}/$_docA')..createSync();
    final leaf = await _makeLeafAt(doc.path, 20, _old);
    final messyPath =
        '${root.path}/$_docA/./../$_docA//${_uuid(20)}/presentation/..';
    protectOpenTempPath(messyPath);
    expect(
      OpenTempRegistry.instance.protectedPaths,
      [normalizeOpenTempPath(leaf.path)],
    );

    final report = await sweepOpenTemp(tempRoot: tempRoot, now: _now);
    expect(report.deletedLeaves, 0);
    expect(report.protectedLeaves, 1);
    expect(leaf.existsSync(), isTrue);
    expect(root.existsSync(), isTrue);
    expect(doc.existsSync(), isTrue);
  });

  test('expires stale temp protections while keeping recent ones', () async {
    final root = _root(tempRoot)..createSync();
    final doc = Directory('${root.path}/$_docA')..createSync();
    final stale = await _makeLeafAt(doc.path, 21, _old);
    final fresh = await _makeLeafAt(doc.path, 22, _old);
    final registry = OpenTempRegistry();
    registry.protect(stale.path, at: _old);
    registry.protect(fresh.path, at: _now.subtract(const Duration(hours: 1)));

    final report = await sweepOpenTemp(
      tempRoot: tempRoot,
      now: _now,
      registry: registry,
    );
    expect(report.deletedLeaves, 1);
    expect(report.protectedLeaves, 1);
    expect(stale.existsSync(), isFalse);
    expect(fresh.existsSync(), isTrue);
    expect(
      registry.protectedPaths,
      isNot(contains(normalizeOpenTempPath(stale.path))),
    );
    expect(registry.isProtectedAt(fresh.path, _now), isTrue);
  });

  test('isProtectedAt does not destructively prune protectedPaths', () {
    final registry = OpenTempRegistry();
    final leaf = '${tempRoot.path}/meowo-open/$_docA/${_uuid(99)}';
    final normalized = normalizeOpenTempPath(leaf);
    final t0 = DateTime.utc(2026, 12, 20, 12);
    registry.protect(leaf, at: t0);

    // Query with a short retention after t0: should report unprotected,
    // without removing the entry from protectedPaths.
    expect(
      registry.isProtectedAt(
        leaf,
        t0.add(const Duration(minutes: 5)),
        retention: const Duration(minutes: 1),
      ),
      isFalse,
    );
    expect(registry.protectedPaths, contains(normalized));
    // Subsequent query with normal retention still sees it protected.
    expect(
      registry.isProtectedAt(
        leaf,
        t0.add(const Duration(minutes: 5)),
      ),
      isTrue,
    );
  });

  test('skips symlink root, doc and leaf entries without touching targets', () async {
    final externalRootTarget = Directory('${tempRoot.path}/external-open')
      ..createSync();
    final externalRootLeaf = await _makeLeafAt(
      '${externalRootTarget.path}/$_docA',
      30,
      _old,
    );
    final rootLink = Link('${tempRoot.path}/meowo-open')
      ..createSync(externalRootTarget.path);

    final rootReport = await sweepOpenTemp(
      tempRoot: tempRoot,
      now: _now,
      registry: OpenTempRegistry(),
    );
    expect(rootReport.deletedLeaves, 0);
    expect(_isLink(rootLink.path), isTrue);
    expect(externalRootLeaf.existsSync(), isTrue);

    rootLink.deleteSync();
    final root = _root(tempRoot)..createSync();

    final externalDocTarget = Directory('${tempRoot.path}/external-doc')
      ..createSync();
    final externalDocLeaf = await _makeLeafAt(
      externalDocTarget.path,
      31,
      _old,
    );
    final docLink = Link('${root.path}/$_docA')
      ..createSync(externalDocTarget.path);

    final externalLeafTarget = Directory('${tempRoot.path}/external-leaf')
      ..createSync();
    final externalLeafFile = File('${externalLeafTarget.path}/keep.txt')
      ..writeAsStringSync('keep');
    await _setModified(externalLeafTarget.path, _old);
    final doc = Directory('${root.path}/$_docB')..createSync();
    final leafLink = Link('${doc.path}/${_uuid(32)}')
      ..createSync(externalLeafTarget.path);

    final leafWithLink = await _makeLeafAt(
      doc.path,
      33,
      _old,
      withFile: false,
    );
    final outsideFile = File('${tempRoot.path}/outside.txt')
      ..writeAsStringSync('outside');
    final insideFile = File('${leafWithLink.path}/normal.txt')
      ..writeAsStringSync('normal');
    Link('${leafWithLink.path}/link-out').createSync(outsideFile.path);
    await _setModified(leafWithLink.path, _old);

    final removableLeaf = await _makeLeafAt(doc.path, 34, _old);

    final report = await sweepOpenTemp(
      tempRoot: tempRoot,
      now: _now,
      registry: OpenTempRegistry(),
    );

    expect(report.deletedLeaves, 1);
    expect(removableLeaf.existsSync(), isFalse);
    expect(_isLink(docLink.path), isTrue);
    expect(externalDocLeaf.existsSync(), isTrue);
    expect(_isLink(leafLink.path), isTrue);
    expect(externalLeafFile.existsSync(), isTrue);
    expect(leafWithLink.existsSync(), isTrue);
    expect(insideFile.existsSync(), isTrue);
    expect(_isLink('${leafWithLink.path}/link-out'), isTrue);
    expect(outsideFile.existsSync(), isTrue);
    expect(root.existsSync(), isTrue);
    expect(doc.existsSync(), isTrue);
  });

  test('preserves unknown entries and leaves containing special entries', () async {
    final root = _root(tempRoot)..createSync();
    final rootFile = File('${root.path}/notes.txt')..writeAsStringSync('notes');
    final unknownDoc = Directory('${root.path}/not a valid doc')
      ..createSync();
    final unknownDocLeaf = await _makeLeafAt(
      unknownDoc.path,
      40,
      _old,
    );
    final fifoAtRoot = '${root.path}/pipe-root';
    final fifoDocPath = '${root.path}/$_docA/pipe-doc';
    final mkfifo = Platform.isWindows
        ? null
        : Process.runSync('mkfifo', [fifoAtRoot]);
    if (mkfifo != null) {
      expect(mkfifo.exitCode, 0);
    }

    final doc = Directory('${root.path}/$_docA')..createSync();
    final strayDocFile = File('${doc.path}/readme.txt')
      ..writeAsStringSync('readme');
    final unknownLeafDir = Directory('${doc.path}/not-a-uuid')
      ..createSync();
    final unknownLeafFile = File('${unknownLeafDir.path}/asset.txt')
      ..writeAsStringSync('unknown');
    await _setModified(unknownLeafDir.path, _old);
    if (!Platform.isWindows) {
      final fifoDoc = Process.runSync('mkfifo', [fifoDocPath]);
      expect(fifoDoc.exitCode, 0);
    }

    final leafWithSpecial = await _makeLeafAt(
      doc.path,
      41,
      _old,
      withFile: false,
    );
    final specialLeafFile = File('${leafWithSpecial.path}/regular.txt')
      ..writeAsStringSync('regular');
    if (!Platform.isWindows) {
      final fifoLeaf = Process.runSync('mkfifo', [
        '${leafWithSpecial.path}/pipe',
      ]);
      expect(fifoLeaf.exitCode, 0);
    }
    await _setModified(leafWithSpecial.path, _old);

    final removableLeaf = await _makeLeafAt(doc.path, 42, _old);

    final report = await sweepOpenTemp(
      tempRoot: tempRoot,
      now: _now,
      registry: OpenTempRegistry(),
    );

    expect(report.deletedLeaves, 1);
    expect(removableLeaf.existsSync(), isFalse);
    expect(rootFile.existsSync(), isTrue);
    expect(unknownDoc.existsSync(), isTrue);
    expect(unknownDocLeaf.existsSync(), isTrue);
    expect(strayDocFile.existsSync(), isTrue);
    expect(unknownLeafDir.existsSync(), isTrue);
    expect(unknownLeafFile.existsSync(), isTrue);
    expect(leafWithSpecial.existsSync(), isTrue);
    expect(specialLeafFile.existsSync(), isTrue);
    if (!Platform.isWindows) {
      expect(
        FileSystemEntity.typeSync(fifoAtRoot, followLinks: false),
        FileSystemEntityType.pipe,
      );
      expect(
        FileSystemEntity.typeSync(fifoDocPath, followLinks: false),
        FileSystemEntityType.pipe,
      );
      expect(
        FileSystemEntity.typeSync(
          '${leafWithSpecial.path}/pipe',
          followLinks: false,
        ),
        FileSystemEntityType.pipe,
      );
    }
    expect(root.existsSync(), isTrue);
    expect(doc.existsSync(), isTrue);
  });

  test('returns safely for missing or file roots and failures do not block other leaves', () async {
    final missingReport = await sweepOpenTemp(
      tempRoot: Directory('${tempRoot.path}/missing'),
      now: _now,
      registry: OpenTempRegistry(),
    );
    expect(missingReport.deletedLeaves, 0);
    expect(missingReport.scannedEntries, 0);

    final fileTempRoot = Directory('${tempRoot.path}/file-root')..createSync();
    final rootFile = File('${fileTempRoot.path}/meowo-open')
      ..writeAsStringSync('not a directory');
    final fileRootReport = await sweepOpenTemp(
      tempRoot: fileTempRoot,
      now: _now,
      registry: OpenTempRegistry(),
    );
    expect(fileRootReport.deletedLeaves, 0);
    expect(rootFile.existsSync(), isTrue);

    final root = _root(tempRoot)..createSync();
    final brokenRootLink = Link('${root.path}/broken-root')
      ..createSync('${tempRoot.path}/does-not-exist');
    final doc = Directory('${root.path}/$_docB')..createSync();
    final brokenDocLink = Link('${doc.path}/broken-doc')
      ..createSync('${tempRoot.path}/does-not-exist-either');
    final strayFile = File('${doc.path}/stray.txt')..writeAsStringSync('x');
    final removableLeaf = await _makeLeafAt(doc.path, 50, _old);

    final lockedDoc = Directory('${root.path}/$_docA')..createSync();
    final lockedLeaf = await _makeLeafAt(lockedDoc.path, 51, _old);
    final isRootUser = Platform.isWindows
        ? false
        : Process.runSync('id', ['-u']).stdout.toString().trim() == '0';
    if (!Platform.isWindows && !isRootUser) {
      final chmod = Process.runSync('chmod', ['000', lockedDoc.path]);
      expect(chmod.exitCode, 0);
    }
    late OpenTempCleanupReport report;
    try {
      report = await sweepOpenTemp(
        tempRoot: tempRoot,
        now: _now,
        registry: OpenTempRegistry(),
      );
    } finally {
      if (!Platform.isWindows && !isRootUser) {
        Process.runSync('chmod', ['700', lockedDoc.path]);
      }
    }

    expect(report.deletedLeaves, isRootUser ? 2 : 1);
    expect(removableLeaf.existsSync(), isFalse);
    if (!isRootUser) {
      expect(lockedLeaf.existsSync(), isTrue);
    } else {
      expect(lockedLeaf.existsSync(), isFalse);
    }
    expect(_isLink(brokenRootLink.path), isTrue);
    expect(_isLink(brokenDocLink.path), isTrue);
    expect(strayFile.existsSync(), isTrue);
    expect(root.existsSync(), isTrue);
    expect(doc.existsSync(), isTrue);
    expect(lockedDoc.existsSync(), isTrue);
  });

  test('maxEntries bounds each pass and repeated passes drain old leaves', () async {
    final root = _root(tempRoot)..createSync();
    final doc = Directory('${root.path}/$_docA')..createSync();
    for (var i = 0; i < 5; i++) {
      await _makeLeafAt(doc.path, 60 + i, _old, withFile: false);
    }
    expect(_leafDirs(doc), hasLength(5));

    var totalDeleted = 0;
    var passes = 0;
    while (_leafDirs(doc).isNotEmpty && passes < 10) {
      final report = await sweepOpenTemp(
        tempRoot: tempRoot,
        now: _now,
        maxEntries: 2,
        maxDeletions: openTempMaxDeletions,
        registry: OpenTempRegistry(),
      );
      expect(report.scannedEntries, lessThanOrEqualTo(2));
      expect(report.deletedLeaves, lessThanOrEqualTo(1));
      totalDeleted += report.deletedLeaves;
      passes++;
    }
    expect(_leafDirs(doc), isEmpty);
    expect(totalDeleted, 5);
    expect(passes, 5);
    expect(root.existsSync(), isTrue);
    expect(doc.existsSync(), isTrue);

    for (var i = 0; i < 3; i++) {
      await _makeLeafAt(doc.path, 70 + i, _old, withFile: false);
    }
    var deleted = 0;
    for (var pass = 0; pass < 3; pass++) {
      final report = await sweepOpenTemp(
        tempRoot: tempRoot,
        now: _now,
        maxEntries: openTempMaxEntries,
        maxDeletions: 1,
        registry: OpenTempRegistry(),
      );
      expect(report.deletedLeaves, 1);
      deleted += report.deletedLeaves;
    }
    final emptyPass = await sweepOpenTemp(
      tempRoot: tempRoot,
      now: _now,
      maxEntries: openTempMaxEntries,
      maxDeletions: 1,
      registry: OpenTempRegistry(),
    );
    expect(emptyPass.deletedLeaves, 0);
    expect(deleted, 3);
    expect(_leafDirs(doc), isEmpty);
    expect(root.existsSync(), isTrue);
    expect(doc.existsSync(), isTrue);
  });

  test('leaf deletion failure is skipped while later leaves still delete', () async {
    final root = _root(tempRoot)..createSync();
    final doc = Directory('${root.path}/$_docA')..createSync();
    final failingLeaf = await _makeLeafAt(doc.path, 90, _old);
    final laterLeaf = await _makeLeafAt(doc.path, 91, _old);
    if (Platform.isWindows) return;
    final isRootUser =
        Process.runSync('id', ['-u']).stdout.toString().trim() == '0';
    if (isRootUser) return;
    final chmod = Process.runSync('chmod', ['555', failingLeaf.path]);
    expect(chmod.exitCode, 0);
    late OpenTempCleanupReport report;
    try {
      report = await sweepOpenTemp(
        tempRoot: tempRoot,
        now: _now,
        registry: OpenTempRegistry(),
      );
    } finally {
      Process.runSync('chmod', ['755', failingLeaf.path]);
    }

    expect(report.deletedLeaves, 1);
    expect(report.skippedLeaves, greaterThanOrEqualTo(1));
    expect(failingLeaf.existsSync(), isTrue);
    expect(
      File('${failingLeaf.path}/asset.txt').existsSync(),
      isTrue,
    );
    expect(laterLeaf.existsSync(), isFalse);
    expect(root.existsSync(), isTrue);
    expect(doc.existsSync(), isTrue);
  });

  test('normalizes protection paths and matches overlapping paths', () {
    final base = '${tempRoot.path}${Platform.pathSeparator}meowo-open'
        '${Platform.pathSeparator}$_docA${Platform.pathSeparator}'
        '${_uuid(80)}';
    expect(
      normalizeOpenTempPath('$base/./../${_uuid(80)}/'),
      normalizeOpenTempPath(base),
    );
    final registry = OpenTempRegistry()
      ..protect('$base/nested/../asset.txt');
    expect(registry.isProtected(base), isTrue);
    expect(registry.isProtected('${base}2'), isFalse);
    final ancestorRegistry = OpenTempRegistry()..protect(base);
    expect(ancestorRegistry.isProtected('$base/sub'), isTrue);
    expect(ancestorRegistry.isProtected('${base}2'), isFalse);
    expect(
      registry.isProtected(
        '${tempRoot.path}/meowo-open/$_docA/${_uuid(81)}',
      ),
      isFalse,
    );
  });

  testWidgets('startup sweep is post-frame, single-flight and cancelled on dispose', (tester) async {
    final harness = await tester.runAsync(createHarness);
    addTearDown(() async => harness!.dispose());
    final calls = <Completer<void>>[];
    await tester.pumpWidget(
      MeowoApp(
        workspace: harness!.workspace,
        openTempSweep: () {
          final completer = Completer<void>();
          calls.add(completer);
          return completer.future;
        },
      ),
    );
    await tester.pump();
    expect(calls, hasLength(1));

    // A periodic trigger while the first pass is still running is ignored.
    await tester.pump(openTempSweepInterval);
    expect(calls, hasLength(1));
    calls.single.complete();
    await tester.pump();

    // The next interval passes the single-flight guard and starts a new sweep.
    await tester.pump(openTempSweepInterval);
    expect(calls, hasLength(2));

    // Disposing the shell cancels the timer even while a sweep is in flight.
    await tester.pumpWidget(const SizedBox.shrink());
    calls.last.complete();
    await tester.pump();
    await tester.pump(openTempSweepInterval * 2);
    expect(calls, hasLength(2));
    expect(tester.takeException(), isNull);
  });

  testWidgets('thrown sweep errors are swallowed and reset single-flight', (tester) async {
    final harness = await tester.runAsync(createHarness);
    addTearDown(() async => harness!.dispose());
    var calls = 0;
    await tester.pumpWidget(
      MeowoApp(
        workspace: harness!.workspace,
        openTempSweep: () async {
          calls++;
          throw StateError('sweep failed');
        },
      ),
    );
    await tester.pump();
    expect(calls, 1);
    expect(tester.takeException(), isNull);

    await tester.pump(openTempSweepInterval);
    expect(calls, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('resume sweeps respect openTempResumeInterval', (tester) async {
    if (tester.binding.lifecycleState != AppLifecycleState.resumed) {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    }
    final harness = await tester.runAsync(createHarness);
    addTearDown(() async => harness!.dispose());
    var now = DateTime.utc(2026, 12, 20, 12);
    var calls = 0;
    await tester.pumpWidget(
      MeowoApp(
        workspace: harness!.workspace,
        openTempSweep: () async {
          calls++;
        },
        openTempClock: () => now,
      ),
    );
    await tester.pump();
    expect(calls, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(calls, 1);

    now = now.add(
      openTempResumeInterval - const Duration(seconds: 1),
    );
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(calls, 1);

    now = now.add(const Duration(seconds: 1));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(calls, 2);
    expect(tester.takeException(), isNull);
  });
}
