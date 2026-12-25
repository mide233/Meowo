import 'dart:io';

import '../core/ids.dart';
import 'export_target.dart';

/// Directory under the OS temp root used for extracted attachments opened
/// through an external viewer.
const String openTempDirectoryName = 'meowo-open';

/// Sanitizes an asset file name for staging under the open-temp directory.
///
/// Reuses the export filename policy so control characters, path separators
/// and very long UTF-8 names cannot escape staging or trigger ENAMETOOLONG.
String openTempFileName(String name) =>
    sanitizeExportFileName(name, fallback: 'asset');

/// Ensures the per-document staging directory exists and returns it.
Future<Directory> ensureOpenTempDocumentDirectory(String documentId) async {
  final baseDir = Directory(
    '${Directory.systemTemp.path}${Platform.pathSeparator}$openTempDirectoryName'
    '${Platform.pathSeparator}$documentId',
  );
  await baseDir.create(recursive: true);
  return baseDir;
}

/// Creates and protects one leaf staging directory for an opened asset.
Future<Directory> createOpenTempLeaf(Directory baseDir) async {
  final dir = Directory(
    '${baseDir.path}${Platform.pathSeparator}${IdGenerator.next()}',
  );
  protectOpenTempPath(dir.path);
  await dir.create(recursive: true);
  return dir;
}

/// Best-effort retention for temporary `meowo-open` leaves.
const Duration openTempRetention = Duration(days: 7);

/// How often the app repeats the bounded cleanup pass while running.
const Duration openTempSweepInterval = Duration(hours: 12);

/// Minimum delay between opportunistic resume sweeps.
const Duration openTempResumeInterval = Duration(hours: 6);

/// Upper bound for entries inspected by one cleanup pass.
const int openTempMaxEntries = 512;

/// Upper bound for leaf directories deleted by one cleanup pass.
const int openTempMaxDeletions = 64;

final RegExp _safeDocComponent = RegExp(r'^[A-Za-z0-9_-]{1,128}$');
final RegExp _uuidPattern = RegExp(
  r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$',
);

/// Process-wide registry of temporary paths that must not be swept while the
/// current process is using them.
///
/// Paths are normalized to absolute lexical paths so relative segments,
/// duplicate separators and trailing separators compare consistently with the
/// paths discovered by [sweepOpenTemp].
class OpenTempRegistry {
  OpenTempRegistry();

  static final OpenTempRegistry instance = OpenTempRegistry();

  final Map<String, DateTime> _protectedAt = <String, DateTime>{};

  /// Registers [path] (a leaf directory or any path inside an active leaf).
  void protect(String path, {DateTime? at}) {
    final normalized = normalizeOpenTempPath(path);
    if (normalized.isEmpty) return;
    _protectedAt[normalized] = at ?? DateTime.now();
  }

  /// Removes all registrations. Intended for tests and process reset.
  void clear() {
    _protectedAt.clear();
  }

  /// Normalized protected paths (snapshot).
  List<String> get protectedPaths =>
      List<String>.unmodifiable(_protectedAt.keys);

  void pruneExpired(
    DateTime now, {
    Duration retention = openTempRetention,
  }) {
    if (_protectedAt.isEmpty) return;
    final effectiveRetention = retention.isNegative ? Duration.zero : retention;
    final expired = <String>[];
    for (final entry in _protectedAt.entries) {
      final age = now.difference(entry.value);
      if (!age.isNegative && age >= effectiveRetention) {
        expired.add(entry.key);
      }
    }
    for (final key in expired) {
      _protectedAt.remove(key);
    }
  }

  /// Whether [leafPath] overlaps any protected path.
  bool isProtected(String leafPath) => isProtectedAt(leafPath, DateTime.now());

  /// Whether [leafPath] has an unexpired protection at [now].
  /// Pure query: does not mutate the registry.
  bool isProtectedAt(
    String leafPath,
    DateTime now, {
    Duration retention = openTempRetention,
  }) {
    final normalized = normalizeOpenTempPath(leafPath);
    if (normalized.isEmpty) return false;
    final effectiveRetention = retention.isNegative ? Duration.zero : retention;
    for (final entry in _protectedAt.entries) {
      final age = now.difference(entry.value);
      if (!age.isNegative && age >= effectiveRetention) continue;
      if (_overlapsAny(normalized, [entry.key])) return true;
    }
    return false;
  }
}

/// Protects a path from the process-wide cleanup sweep.
///
/// Call with the future leaf directory path before creating/extracting the
/// opened attachment (or with a path inside an active leaf).
void protectOpenTempPath(String path) {
  OpenTempRegistry.instance.protect(path);
}

/// Normalizes [path] to an absolute lexical path with `.`/`..` collapsed and
/// duplicate/trailing separators removed. Does not touch the filesystem.
String normalizeOpenTempPath(String path) {
  if (path.isEmpty) return '';
  final sep = Platform.pathSeparator;
  var value = path;
  if (!_isAbsolutePath(value)) {
    value = '${Directory.current.path}$sep$value';
  }
  final collapsed = Platform.isWindows
      ? value.replaceAll(RegExp(r'[\\/]+'), sep)
      : value.replaceAll(RegExp(r'/+'), '/');
  try {
    var normalized = Uri.file(collapsed).normalizePath().toFilePath();
    if (Platform.isWindows) {
      normalized = normalized.replaceAll('/', r'\');
    }
    while (normalized.length > 1 && normalized.endsWith(sep)) {
      if (Platform.isWindows && RegExp(r'^[A-Za-z]:\\$').hasMatch(normalized)) {
        break;
      }
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  } catch (_) {
    return collapsed;
  }
}

/// Summary of one bounded cleanup pass.
class OpenTempCleanupReport {
  const OpenTempCleanupReport({
    this.scannedEntries = 0,
    this.deletedLeaves = 0,
    this.protectedLeaves = 0,
    this.skippedLeaves = 0,
  });

  /// Directory entries inspected (bounded by `maxEntries`).
  final int scannedEntries;

  /// Old leaf directories deleted.
  final int deletedLeaves;

  /// Old leaf candidates kept because they are registered as protected.
  final int protectedLeaves;

  /// Leaf candidates skipped for age, symlink/special content or errors.
  final int skippedLeaves;
}

/// Best-effort bounded cleanup of `meowo-open/<docId>/<uuid>/...` leaves.
///
/// Only real directories at every level are traversed (symlinks and special
/// entries are never followed). Old leaves whose entire tree contains only
/// regular files and real directories are explicitly deleted without following
/// links; parent `meowo-open` and document directories are never removed.
/// Protected leaves, missing/unexpected entries, recent/future leaves and all
/// filesystem errors are ignored so one failure cannot block other leaves.
Future<OpenTempCleanupReport> sweepOpenTemp({
  Directory? tempRoot,
  DateTime? now,
  Duration minAge = openTempRetention,
  int maxEntries = openTempMaxEntries,
  int maxDeletions = openTempMaxDeletions,
  Iterable<String>? protectedPaths,
  OpenTempRegistry? registry,
}) async {
  final protections = _normalizeProtectedPaths(protectedPaths);
  final activeRegistry = registry ?? OpenTempRegistry.instance;
  final runner = _OpenTempCleanup(
    tempRoot: tempRoot ?? Directory.systemTemp,
    now: now ?? DateTime.now(),
    minAge: minAge.isNegative ? Duration.zero : minAge,
    maxEntries: maxEntries,
    maxDeletions: maxDeletions,
    activeRegistry: activeRegistry,
    protectedPaths: protections,
  );
  return runner.run();
}

List<String> _normalizeProtectedPaths(Iterable<String>? protectedPaths) {
  final protections = <String>[];
  if (protectedPaths != null) {
    for (final path in protectedPaths) {
      final normalized = normalizeOpenTempPath(path);
      if (normalized.isNotEmpty) protections.add(normalized);
    }
  }
  return protections;
}

abstract class _BoundedCleanupRunner {
  _BoundedCleanupRunner({
    required this.tempRoot,
    required this.now,
    required this.maxEntries,
    required this.maxDeletions,
    required this.activeRegistry,
    required this.protectedPaths,
  }) : _remainingEntries = maxEntries < 0 ? 0 : maxEntries;

  final Directory tempRoot;
  final DateTime now;
  final int maxEntries;
  final int maxDeletions;
  final OpenTempRegistry activeRegistry;
  final List<String> protectedPaths;

  int _remainingEntries;
  int _scannedEntries = 0;
  int _deletedLeaves = 0;
  int _protectedLeaves = 0;
  int _skippedLeaves = 0;

  OpenTempCleanupReport get _report => OpenTempCleanupReport(
    scannedEntries: _scannedEntries,
    deletedLeaves: _deletedLeaves,
    protectedLeaves: _protectedLeaves,
    skippedLeaves: _skippedLeaves,
  );

  bool get _budgetExhausted => _remainingEntries <= 0;

  bool get _shouldStop =>
      _budgetExhausted || _deletedLeaves >= maxDeletions;

  bool _consumeEntry() {
    if (_remainingEntries <= 0) return false;
    _remainingEntries--;
    _scannedEntries++;
    return true;
  }

  Duration get _protectionRetention => openTempRetention;

  bool _isProtectedNow(String dirPath) {
    final normalized = normalizeOpenTempPath(dirPath);
    if (normalized.isEmpty) return false;
    if (activeRegistry.isProtectedAt(
      normalized,
      now,
      retention: _protectionRetention,
    )) {
      return true;
    }
    return _overlapsAny(normalized, protectedPaths);
  }
}

class _OpenTempCleanup extends _BoundedCleanupRunner {
  _OpenTempCleanup({
    required super.tempRoot,
    required super.now,
    required this.minAge,
    required super.maxEntries,
    required super.maxDeletions,
    required super.activeRegistry,
    required super.protectedPaths,
  });

  final Duration minAge;

  @override
  Duration get _protectionRetention =>
      minAge > openTempRetention ? minAge : openTempRetention;

  String get _rootPath => _joinPath(tempRoot.path, openTempDirectoryName);

  Future<OpenTempCleanupReport> run() async {
    activeRegistry.pruneExpired(now, retention: _protectionRetention);
    if (maxEntries <= 0 || maxDeletions <= 0) return _report;
    if (await _entityType(_rootPath) != FileSystemEntityType.directory) {
      return _report;
    }
    await _scanRoot();
    return _report;
  }

  Future<void> _scanRoot() async {
    try {
      final root = Directory(_rootPath);
      await for (final entity in root.list(followLinks: false)) {
        if (_shouldStop) break;
        if (!_consumeEntry()) break;
        final docName = _baseName(entity.path);
        if (!_safeDocComponent.hasMatch(docName)) continue;
        if (await _entityType(entity.path) !=
            FileSystemEntityType.directory) {
          continue;
        }
        await _scanDoc(entity.path);
        if (_shouldStop) break;
      }
    } catch (_) {
      // Best effort: a root listing race must never escape cleanup.
    }
  }

  Future<void> _scanDoc(String docPath) async {
    try {
      final doc = Directory(docPath);
      await for (final entity in doc.list(followLinks: false)) {
        if (_shouldStop) break;
        if (!_consumeEntry()) break;
        final leafName = _baseName(entity.path);
        if (!_uuidPattern.hasMatch(leafName)) continue;
        if (await _entityType(entity.path) !=
            FileSystemEntityType.directory) {
          continue;
        }
        await _considerLeaf(entity.path);
        if (_shouldStop) break;
      }
    } catch (_) {
      // Best effort: skip this document directory and keep scanning others.
    }
  }

  Future<void> _considerLeaf(String leafPath) async {
    if (_isProtectedNow(leafPath)) {
      _protectedLeaves++;
      return;
    }
    if (await _entityType(leafPath) != FileSystemEntityType.directory) {
      _skippedLeaves++;
      return;
    }

    DateTime modified;
    try {
      final stat = await FileStat.stat(leafPath);
      if (stat.type != FileSystemEntityType.directory) {
        _skippedLeaves++;
        return;
      }
      modified = stat.modified;
    } catch (_) {
      _skippedLeaves++;
      return;
    }
    if (modified.isAfter(now)) {
      _skippedLeaves++;
      return;
    }
    final age = now.difference(modified);
    if (age.isNegative || age < minAge) {
      _skippedLeaves++;
      return;
    }
    if (await _entityType(leafPath) != FileSystemEntityType.directory) {
      _skippedLeaves++;
      return;
    }
    if (_deletedLeaves >= maxDeletions) return;
    if (_isProtectedNow(leafPath)) {
      _protectedLeaves++;
      return;
    }

    if (!await _inspectLeafContents(leafPath)) {
      _skippedLeaves++;
      return;
    }
    if (_deletedLeaves >= maxDeletions) return;
    // Re-check the live registry after asynchronous inspection and right
    // before starting deletion so a path protected mid-sweep is preserved.
    if (_isProtectedNow(leafPath)) {
      _protectedLeaves++;
      return;
    }
    if (await _entityType(leafPath) != FileSystemEntityType.directory) {
      _skippedLeaves++;
      return;
    }
    if (_isProtectedNow(leafPath)) {
      _protectedLeaves++;
      return;
    }
    final result = await _deleteLeafNonFollowing(leafPath);
    switch (result) {
      case _LeafDeleteResult.deleted:
        _deletedLeaves++;
      case _LeafDeleteResult.protected:
        _protectedLeaves++;
      case _LeafDeleteResult.failed:
        _skippedLeaves++;
    }
  }

  Future<bool> _inspectLeafContents(String leafPath) async {
    final pending = <String>[leafPath];
    while (pending.isNotEmpty) {
      final dirPath = pending.removeLast();
      try {
        final dir = Directory(dirPath);
        await for (final entity in dir.list(followLinks: false)) {
          if (!_consumeEntry()) return false;
          final type = await _entityType(entity.path);
          if (type == FileSystemEntityType.file) continue;
          if (type == FileSystemEntityType.directory) {
            pending.add(entity.path);
            continue;
          }
          // Symlinks, sockets, pipes and vanished entries make the leaf unsafe.
          return false;
        }
      } catch (_) {
        return false;
      }
    }
    return true;
  }

  Future<_LeafDeleteResult> _deleteLeafNonFollowing(String leafPath) async {
    if (await _entityType(leafPath) != FileSystemEntityType.directory) {
      return _LeafDeleteResult.failed;
    }
    if (_isProtectedNow(leafPath)) return _LeafDeleteResult.protected;

    final files = <String>[];
    final directories = <String>[];
    final pending = <String>[leafPath];
    var visited = 0;
    try {
      while (pending.isNotEmpty) {
        final dirPath = pending.removeLast();
        if (++visited > maxEntries) return _LeafDeleteResult.failed;
        directories.add(dirPath);
        final dir = Directory(dirPath);
        await for (final entity in dir.list(followLinks: false)) {
          if (++visited > maxEntries) return _LeafDeleteResult.failed;
          final type = await _entityType(entity.path);
          if (type == FileSystemEntityType.directory) {
            pending.add(entity.path);
          } else if (type == FileSystemEntityType.file) {
            files.add(entity.path);
          } else {
            return _LeafDeleteResult.failed;
          }
        }
      }
      if (_isProtectedNow(leafPath)) return _LeafDeleteResult.protected;
      for (final filePath in files) {
        if (_isProtectedNow(leafPath)) return _LeafDeleteResult.protected;
        try {
          await File(filePath).delete();
        } catch (_) {
          return _LeafDeleteResult.failed;
        }
      }
      for (final dirPath in directories.reversed) {
        if (_isProtectedNow(leafPath)) return _LeafDeleteResult.protected;
        try {
          await Directory(dirPath).delete(recursive: false);
        } catch (_) {
          return _LeafDeleteResult.failed;
        }
      }
      return _LeafDeleteResult.deleted;
    } catch (_) {
      return _LeafDeleteResult.failed;
    }
  }
}

/// Prefixes of temporary work directories created during export/clip/sketch
/// flows that may be left orphaned after an abrupt crash or force-kill.
const List<String> orphanWorkDirPrefixes = <String>[
  'meowo-export-',
  'meowo-pdf-export-',
  'meowo-clip-',
  'meowo-sketch-',
  'meowo-outline-blobs',
];

/// Default age threshold before sweeping orphaned work directories.
const Duration orphanWorkDirMaxAge = Duration(hours: 24);

/// Best-effort bounded cleanup of orphaned `meowo-export-*`,
/// `meowo-pdf-export-*`, `meowo-clip-*`, and `meowo-sketch-*` directories in
/// [tempRoot] older than [maxAge].
///
/// Only real directories matching [orphanWorkDirPrefixes] are inspected and
/// removed without following symlinks; bounded by [maxEntries] and
/// [maxDeletions], respecting [OpenTempRegistry] protections and swallowing
/// all filesystem errors.
Future<OpenTempCleanupReport> sweepOrphanWorkDirs({
  Directory? tempRoot,
  DateTime? now,
  Duration maxAge = orphanWorkDirMaxAge,
  int maxEntries = openTempMaxEntries,
  int maxDeletions = openTempMaxDeletions,
  Iterable<String>? protectedPaths,
  OpenTempRegistry? registry,
}) async {
  final protections = _normalizeProtectedPaths(protectedPaths);
  final activeRegistry = registry ?? OpenTempRegistry.instance;
  final runner = _OrphanWorkDirCleanup(
    tempRoot: tempRoot ?? Directory.systemTemp,
    now: now ?? DateTime.now(),
    maxAge: maxAge.isNegative ? Duration.zero : maxAge,
    maxEntries: maxEntries,
    maxDeletions: maxDeletions,
    activeRegistry: activeRegistry,
    protectedPaths: protections,
  );
  return runner.run();
}

class _OrphanWorkDirCleanup extends _BoundedCleanupRunner {
  _OrphanWorkDirCleanup({
    required super.tempRoot,
    required super.now,
    required this.maxAge,
    required super.maxEntries,
    required super.maxDeletions,
    required super.activeRegistry,
    required super.protectedPaths,
  });

  final Duration maxAge;

  @override
  Duration get _protectionRetention =>
      maxAge > openTempRetention ? maxAge : openTempRetention;

  static bool _matchesOrphanPrefix(String name) {
    for (final prefix in orphanWorkDirPrefixes) {
      if (name.startsWith(prefix) && name.length > prefix.length) return true;
    }
    return false;
  }

  Future<OpenTempCleanupReport> run() async {
    activeRegistry.pruneExpired(now, retention: _protectionRetention);
    if (maxEntries <= 0 || maxDeletions <= 0) return _report;
    if (await _entityType(tempRoot.path) != FileSystemEntityType.directory) {
      return _report;
    }
    try {
      await for (final entity in tempRoot.list(followLinks: false)) {
        if (_shouldStop) break;
        if (!_consumeEntry()) break;
        final name = _baseName(entity.path);
        if (!_matchesOrphanPrefix(name)) continue;
        if (await _entityType(entity.path) != FileSystemEntityType.directory) {
          continue;
        }
        await _considerOrphanDir(entity.path);
        if (_shouldStop) break;
      }
    } catch (_) {
      // Best effort: never surface filesystem errors.
    }
    return _report;
  }

  Future<void> _considerOrphanDir(String dirPath) async {
    if (_isProtectedNow(dirPath)) {
      _protectedLeaves++;
      return;
    }
    DateTime modified;
    try {
      final stat = await FileStat.stat(dirPath);
      if (stat.type != FileSystemEntityType.directory) {
        _skippedLeaves++;
        return;
      }
      modified = stat.modified;
    } catch (_) {
      _skippedLeaves++;
      return;
    }
    if (modified.isAfter(now)) {
      _skippedLeaves++;
      return;
    }
    final age = now.difference(modified);
    if (age.isNegative || age < maxAge) {
      _skippedLeaves++;
      return;
    }
    if (_deletedLeaves >= maxDeletions) return;
    final result = await _deleteDirNonFollowing(dirPath);
    switch (result) {
      case _LeafDeleteResult.deleted:
        _deletedLeaves++;
      case _LeafDeleteResult.protected:
        _protectedLeaves++;
      case _LeafDeleteResult.failed:
        _skippedLeaves++;
    }
  }

  Future<_LeafDeleteResult> _deleteDirNonFollowing(String rootDir) async {
    if (await _entityType(rootDir) != FileSystemEntityType.directory) {
      return _LeafDeleteResult.failed;
    }
    if (_isProtectedNow(rootDir)) return _LeafDeleteResult.protected;

    final files = <String>[];
    final directories = <String>[];
    final pending = <String>[rootDir];
    try {
      while (pending.isNotEmpty) {
        final dirPath = pending.removeLast();
        directories.add(dirPath);
        final dir = Directory(dirPath);
        await for (final entity in dir.list(followLinks: false)) {
          if (!_consumeEntry()) return _LeafDeleteResult.failed;
          final type = await _entityType(entity.path);
          if (type == FileSystemEntityType.directory) {
            pending.add(entity.path);
          } else if (type == FileSystemEntityType.file) {
            files.add(entity.path);
          } else {
            // Skip directories containing symlinks or special entries.
            return _LeafDeleteResult.failed;
          }
        }
      }
      if (_isProtectedNow(rootDir)) return _LeafDeleteResult.protected;
      for (final filePath in files) {
        if (_isProtectedNow(rootDir)) return _LeafDeleteResult.protected;
        try {
          await File(filePath).delete();
        } catch (_) {
          return _LeafDeleteResult.failed;
        }
      }
      for (final dirPath in directories.reversed) {
        if (_isProtectedNow(rootDir)) return _LeafDeleteResult.protected;
        try {
          await Directory(dirPath).delete(recursive: false);
        } catch (_) {
          return _LeafDeleteResult.failed;
        }
      }
      return _LeafDeleteResult.deleted;
    } catch (_) {
      return _LeafDeleteResult.failed;
    }
  }
}

enum _LeafDeleteResult { deleted, protected, failed }

Future<FileSystemEntityType> _entityType(String path) async {
  try {
    return await FileSystemEntity.type(path, followLinks: false);
  } catch (_) {
    return FileSystemEntityType.notFound;
  }
}

bool _overlapsAny(String normalizedLeaf, Iterable<String> protectedPaths) {
  final sep = Platform.pathSeparator;
  for (final raw in protectedPaths) {
    final protected = normalizeOpenTempPath(raw);
    if (protected.isEmpty) continue;
    if (normalizedLeaf == protected ||
        normalizedLeaf.startsWith('$protected$sep') ||
        protected.startsWith('$normalizedLeaf$sep')) {
      return true;
    }
  }
  return false;
}

bool _isAbsolutePath(String path) {
  if (path.isEmpty) return false;
  if (path.startsWith('/')) return true;
  if (Platform.isWindows) {
    return RegExp(r'^[A-Za-z]:[\\/]').hasMatch(path) ||
        path.startsWith(r'\\');
  }
  return false;
}

String _joinPath(String parent, String child) {
  final sep = Platform.pathSeparator;
  if (parent.endsWith(sep)) return '$parent$child';
  return '$parent$sep$child';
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
