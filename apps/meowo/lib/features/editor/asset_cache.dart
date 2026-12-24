import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../../core/models.dart';
import '../../data/repository.dart';


/// Ordered image asset ids referenced by [page]: the page background asset
/// first, then visible image layers in paint order.
List<String> collectPageImageIds(PageModel page) {
  return <String>[
    if (page.sourceAssetId != null) page.sourceAssetId!,
    for (final layer in page.layers)
      if (layer.visible)
        for (final element in layer.elements)
          if (element is ImageElement && element.assetId.isNotEmpty)
            element.assetId,
  ];
}

/// Resolves the cached images for [ids], omitting ids that are not loaded.
Map<String, ui.Image> resolveCachedImages(
  AssetImageCache cache,
  Iterable<String> ids,
) {
  final images = <String, ui.Image>{};
  for (final id in ids) {
    final image = cache.peek(id);
    if (image != null) images[id] = image;
  }
  return images;
}

/// Resolves all cached images referenced by [page] without allocating an
/// intermediate id list.
Map<String, ui.Image> resolvePageImages(
  AssetImageCache cache,
  PageModel page,
) {
  final images = <String, ui.Image>{};
  final bgId = page.sourceAssetId;
  if (bgId != null) {
    final bg = cache.peek(bgId);
    if (bg != null) images[bgId] = bg;
  }
  for (final layer in page.layers) {
    if (!layer.visible) continue;
    for (final element in layer.elements) {
      if (element is ImageElement && element.assetId.isNotEmpty) {
        final image = cache.peek(element.assetId);
        if (image != null) images[element.assetId] = image;
      }
    }
  }
  return images;
}
/// Remembers the ordered image ids for one page instance and resolves its
/// currently cached images.
class PageImageCache {
  PageModel? _page;
  List<String> _ids = const [];

  List<String> idsFor(PageModel page) {
    if (!identical(_page, page)) {
      _page = page;
      _ids = collectPageImageIds(page);
    }
    return _ids;
  }

  Map<String, ui.Image> resolve(AssetImageCache cache, PageModel page) {
    final ids = idsFor(page);
    if (ids.isEmpty) return const {};
    return resolveCachedImages(cache, ids);
  }

  void clear() {
    _page = null;
    _ids = const [];
  }
}

const String _assetTempPrefix = 'meowo-assets-';

/// Removes stale `meowo-assets-<docId>` extraction directories from
/// [rootDir] (defaults to [Directory.systemTemp]). Only deletes real
/// directories (never symlinks) that are not in [activeDocumentIds] and older
/// than [maxAge]. Swallows all I/O errors so startup is never blocked.
Future<int> cleanupStaleAssetTempDirs({
  Directory? rootDir,
  Set<String> activeDocumentIds = const {},
  Duration maxAge = const Duration(hours: 24),
  int maxDeletes = 64,
}) async {
  final root = rootDir ?? Directory.systemTemp;
  var deleted = 0;
  try {
    if (!await root.exists()) return 0;
    final cutoff = DateTime.now().subtract(maxAge);
    await for (final entity in root.list(followLinks: false)) {
      if (deleted >= maxDeletes) break;
      try {
        final type = await FileSystemEntity.type(entity.path, followLinks: false);
        if (type != FileSystemEntityType.directory) continue;
        final name = entity.path.split(Platform.pathSeparator).last;
        if (!name.startsWith(_assetTempPrefix)) continue;
        final docId = name.substring(_assetTempPrefix.length);
        if (docId.isEmpty || activeDocumentIds.contains(docId)) continue;
        final stat = await entity.stat();
        if (stat.modified.isAfter(cutoff)) continue;
        await Directory(entity.path).delete(recursive: true);
        deleted++;
      } catch (_) {
        // Ignore individual entry races/permissions.
      }
    }
  } catch (_) {
    // Best-effort cleanup.
  }
  return deleted;
}

/// Keeps decoded images alive for a batch consumer (e.g. PDF/PNG rendering).
///
/// Call [release] in a `finally` block once the caller no longer paints the
/// images; while a lease is active its images are not evicted from the cache.
class AssetImageLease {
  AssetImageLease._(this._cache, this.images, this._pinnedIds);

  final AssetImageCache _cache;
  final Map<String, ui.Image> images;
  final List<String> _pinnedIds;
  bool _released = false;

  bool get released => _released;

  void release() {
    if (_released) return;
    _released = true;
    _cache._releasePins(_pinnedIds);
  }
}

/// Bounded LRU cache for decoded image assets.
///
/// Assets are extracted to temporary files and decoded from disk, so the
/// database/base64 never holds a second full-file copy in Dart memory. Evicted
/// images are disposed after a short grace period so an in-flight frame can
/// finish painting safely.
///
/// In-flight desired loads are discarded when their asset leaves the desired
/// set (for example after a fast page turn) and no external lease pins them.
/// Pinned leases used by thumbnails and exports always finish normally.
class AssetImageCache extends ChangeNotifier {
  AssetImageCache({
    required this.repository,
    required this.documentId,
    this.maxConcurrentLoads = 4,
    this.maxEntries = 48,
    this.maxBytes = 128 * 1024 * 1024,
    this.retireGrace = const Duration(milliseconds: 800),
    Future<ui.Image> Function(File file)? decodeFile,
  }) : _decodeFileOverride = decodeFile {
    if (maxConcurrentLoads < 1) {
      throw ArgumentError.value(
        maxConcurrentLoads,
        'maxConcurrentLoads',
        'must be at least 1',
      );
    }
    if (maxEntries < 1) {
      throw ArgumentError.value(maxEntries, 'maxEntries', 'must be at least 1');
    }
    if (maxBytes < 1) {
      throw ArgumentError.value(maxBytes, 'maxBytes', 'must be at least 1');
    }
    if (retireGrace.isNegative) {
      throw ArgumentError.value(
        retireGrace,
        'retireGrace',
        'must not be negative',
      );
    }
  }

  final MeowoRepository repository;
  final String documentId;
  final int maxConcurrentLoads;
  final int maxEntries;
  final int maxBytes;
  final Duration retireGrace;
  final Future<ui.Image> Function(File file)? _decodeFileOverride;

  final Map<String, _CachedImage> _entries = {};
  final Map<String, _CachedImage> _retired = {};
  final Map<String, Timer> _retireTimers = {};
  final Map<String, _PendingLoad> _pending = {};
  final Set<String> _failed = {};
  final Set<String> _desired = <String>{};
  late final _AsyncLimiter _limiter = _AsyncLimiter(maxConcurrentLoads);
  bool _hasDesired = false;
  int _totalBytes = 0;
  int _tick = 0;
  bool _disposed = false;

  Directory get _cacheDir => Directory(
    '${Directory.systemTemp.path}${Platform.pathSeparator}meowo-assets-$documentId',
  );

  ui.Image? peek(String? id) {
    if (id == null) return null;
    final entry = _entries[id];
    if (entry == null) return null;
    entry.lastUsed = ++_tick;
    return entry.image;
  }

  bool hasImage(String? id) => id != null && _entries.containsKey(id);

  int get entryCount => _entries.length;

  bool isPending(String? id) => id != null && _pending.containsKey(id);

  Future<ui.Image?> load(String? id) {
    if (id == null || id.isEmpty) return Future<ui.Image?>.value(null);
    return _loadInternal(id, pin: false, requireCompletion: true);
  }

  Future<ui.Image?> _loadInternal(
    String id, {
    required bool pin,
    bool externalPin = false,
    bool requireCompletion = false,
  }) async {
    if (_disposed) return null;
    final existing = _entries[id];
    if (existing != null) {
      existing.lastUsed = ++_tick;
      if (pin) existing.pins++;
      return existing.image;
    }
    final retired = _retired.remove(id);
    if (retired != null) {
      _retireTimers.remove(id)?.cancel();
      _entries[id] = retired;
      _totalBytes += retired.bytes;
      retired.lastUsed = ++_tick;
      if (pin) retired.pins++;
      _evictIfNeeded();
      return retired.image;
    }
    if (_failed.contains(id)) return null;
    final desiredAtCall = _hasDesired && _desired.contains(id);
    final mustComplete = requireCompletion || !desiredAtCall;
    final pending = _pending[id];
    if (pending != null) {
      if (pin) pending.pins++;
      if (pin && externalPin) pending.externalPins++;
      if (mustComplete) pending.mustComplete = true;
      return pending.future;
    }
    final load = _PendingLoad(
      id,
      trackDesired: desiredAtCall,
      mustComplete: mustComplete,
      pins: pin ? 1 : 0,
      externalPins: pin && externalPin ? 1 : 0,
    );
    _pending[id] = load;
    unawaited(_runLoad(load));
    return load.future;
  }

  bool _isStale(_PendingLoad load) =>
      load.trackDesired &&
      !load.mustComplete &&
      load.externalPins == 0 &&
      _hasDesired &&
      !_desired.contains(load.id);

  Future<void> _runLoad(_PendingLoad load) async {
    final id = load.id;
    var acquired = false;
    ui.Image? decoded;
    try {
      final allowed = await _limiter.acquire();
      if (!allowed) {
        _complete(load, null);
        return;
      }
      acquired = true;
      if (_disposed || _isStale(load)) {
        _complete(load, null);
        return;
      }
      final file = File('${_cacheDir.path}${Platform.pathSeparator}$id.bin');
      Future<void> extractFresh() async {
        await _cacheDir.create(recursive: true);
        if (_disposed || _isStale(load)) return;
        await repository.extractAssetAsync(documentId, id, file.path);
      }

      final existedBefore = await file.exists();
      if (!existedBefore) {
        if (_disposed || _isStale(load)) {
          _complete(load, null);
          return;
        }
        await extractFresh();
      }
      if (_disposed || _isStale(load)) {
        _complete(load, null);
        return;
      }
      ui.Image image;
      try {
        image = await _decode(file);
      } catch (_) {
        if (!existedBefore) rethrow;
        // Recover once from a stale/corrupt cached .bin left by a prior session.
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
        if (_disposed || _isStale(load)) {
          _complete(load, null);
          return;
        }
        await extractFresh();
        if (_disposed || _isStale(load)) {
          _complete(load, null);
          return;
        }
        image = await _decode(file);
      }
      decoded = image;
      if (_disposed || _isStale(load)) {
        _complete(load, null);
        return;
      }
      final entry = _CachedImage(image, image.width * image.height * 4)
        ..lastUsed = ++_tick
        ..pins = load.pins;
      _entries[id] = entry;
      _failed.remove(id);
      decoded = null;
      _totalBytes += entry.bytes;
      _evictIfNeeded();
      if (!_disposed) notifyListeners();
      _complete(load, entry.image);
    } catch (_) {
      if (!_disposed && !_isStale(load)) {
        _failed.add(id);
        notifyListeners();
      }
      _complete(load, null);
    } finally {
      decoded?.dispose();
      if (identical(_pending[id], load)) _pending.remove(id);
      if (acquired) _limiter.release();
    }
  }

  void _complete(_PendingLoad load, ui.Image? image) {
    if (!load.completer.isCompleted) load.completer.complete(image);
  }

  Future<ui.Image> _decode(File file) {
    final override = _decodeFileOverride;
    if (override != null) return override(file);
    return _decodeFile(file);
  }

  Future<ui.Image> _decodeFile(File file) async {
    final buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    try {
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final intrinsicWidth = descriptor.width;
      final intrinsicHeight = descriptor.height;
      if (intrinsicWidth <= 0 || intrinsicHeight <= 0) {
        throw StateError('Invalid image dimensions');
      }
      int? targetWidth;
      int? targetHeight;
      final pixels = intrinsicWidth * intrinsicHeight;
      final maxSingleImagePixels = maxBytes ~/ 4;
      if (pixels > maxSingleImagePixels) {
        final scale = math.sqrt(maxSingleImagePixels / pixels);
        var tw = math.max(1, (intrinsicWidth * scale).floor()).toInt();
        var th = math.max(1, (intrinsicHeight * scale).floor()).toInt();
        while (tw * th > maxSingleImagePixels) {
          if (tw >= th && tw > 1) {
            tw--;
          } else if (th > 1) {
            th--;
          } else {
            break;
          }
        }
        targetWidth = tw;
        targetHeight = th;
      }
      codec = await descriptor.instantiateCodec(
        targetWidth: targetWidth,
        targetHeight: targetHeight,
      );
      final frame = await codec.getNextFrame();
      return frame.image;
    } finally {
      codec?.dispose();
      descriptor?.dispose();
      buffer.dispose();
    }
  }

  Future<AssetImageLease> loadManyLease(Iterable<String> ids) async {
    final unique = ids.where((id) => id.isNotEmpty).toSet().toList();
    final images = <String, ui.Image>{};
    final pinned = <String>[];
    await Future.wait([
      for (final id in unique)
        _loadInternal(
          id,
          pin: true,
          externalPin: true,
          requireCompletion: true,
        ).then((image) {
          if (image != null) {
            images[id] = image;
            pinned.add(id);
          }
        }),
    ]);
    if (_disposed) {
      _releasePins(pinned);
      return AssetImageLease._(this, <String, ui.Image>{}, <String>[]);
    }
    return AssetImageLease._(this, images, pinned);
  }

  Future<Map<String, ui.Image>> loadMany(Iterable<String> ids) async {
    final unique = ids.where((id) => id.isNotEmpty).toSet().toList();
    final images = <String, ui.Image>{};
    final pinned = <String>[];
    await Future.wait([
      for (final id in unique)
        _loadInternal(id, pin: true).then((image) {
          if (image != null) {
            images[id] = image;
            pinned.add(id);
          }
        }),
    ]);
    if (_disposed) {
      _releasePins(pinned);
      return <String, ui.Image>{};
    }
    _releasePins(pinned);
    return images;
  }

  void _evictIfNeeded() {
    while (_entries.length > maxEntries || _totalBytes > maxBytes) {
      String? oldestId;
      int oldest = 1 << 60;
      for (final entry in _entries.entries) {
        if (entry.value.pins > 0) continue;
        if (entry.value.lastUsed < oldest) {
          oldest = entry.value.lastUsed;
          oldestId = entry.key;
        }
      }
      if (oldestId == null) break;
      _retireEntry(oldestId);
    }
  }

  void _retireEntry(String id) {
    final removed = _entries.remove(id);
    if (removed == null) return;
    _totalBytes -= removed.bytes;
    _retireTimers.remove(id)?.cancel();
    _retired.remove(id)?.image.dispose();
    _retired[id] = removed;
    _retireTimers[id] = Timer(retireGrace, () {
      _retireTimers.remove(id);
      _retired.remove(id)?.image.dispose();
    });
  }

  void _pruneDesired() {
    if (!_hasDesired) return;
    final removable = [
      for (final id in _entries.keys)
        if (!_desired.contains(id) && _entries[id]!.pins == 0) id,
    ];
    for (final id in removable) {
      _retireEntry(id);
    }
  }

  void _releasePins(Iterable<String> ids) {
    var changed = false;
    for (final id in ids) {
      final entry = _entries[id];
      if (entry != null && entry.pins > 0) {
        entry.pins--;
        changed = true;
      }
    }
    if (!changed) return;
    _pruneDesired();
    _evictIfNeeded();
  }

  /// Drops assets no longer needed by the current page while keeping a small
  /// current-page working set hot.
  void retain(Set<String> keep) {
    if (_disposed) return;
    _hasDesired = true;
    _desired
      ..clear()
      ..addAll(keep);
    _failed.removeWhere((id) => !_desired.contains(id));
    _pruneDesired();
    _evictIfNeeded();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final load in _pending.values) {
      _complete(load, null);
    }
    _limiter.close();
    for (final timer in _retireTimers.values) {
      timer.cancel();
    }
    _retireTimers.clear();
    for (final entry in _entries.values) {
      entry.image.dispose();
    }
    for (final entry in _retired.values) {
      entry.image.dispose();
    }
    _entries.clear();
    _retired.clear();
    _pending.clear();
    _failed.clear();
    _desired.clear();
    unawaited(() async {
      await _limiter.whenIdle();
      try {
        await _cacheDir.delete(recursive: true);
      } catch (_) {}
    }());
    super.dispose();
  }
}

class _CachedImage {
  _CachedImage(this.image, this.bytes);
  final ui.Image image;
  final int bytes;
  int lastUsed = 0;
  int pins = 0;
}

class _PendingLoad {
  _PendingLoad(
    this.id, {
    required this.trackDesired,
    required this.mustComplete,
    required this.pins,
    required this.externalPins,
  });

  final String id;
  final bool trackDesired;
  bool mustComplete;
  final Completer<ui.Image?> completer = Completer<ui.Image?>();
  int pins;
  int externalPins;

  Future<ui.Image?> get future => completer.future;
}

class _AsyncLimiter {
  _AsyncLimiter(this._maxConcurrent);
  final int _maxConcurrent;
  int _active = 0;
  bool _closed = false;
  final Queue<Completer<bool>> _waiters = Queue<Completer<bool>>();
  final List<Completer<void>> _idleWaiters = <Completer<void>>[];

  Future<bool> acquire() {
    if (_closed) return Future<bool>.value(false);
    if (_active < _maxConcurrent) {
      _active++;
      return Future<bool>.value(true);
    }
    final completer = Completer<bool>();
    _waiters.add(completer);
    return completer.future;
  }

  void release() {
    if (_waiters.isNotEmpty) {
      final next = _waiters.removeFirst();
      next.complete(true);
      return;
    }
    if (_active > 0) _active--;
    if (_active == 0 && _idleWaiters.isNotEmpty) {
      final waiters = List<Completer<void>>.of(_idleWaiters);
      _idleWaiters.clear();
      for (final waiter in waiters) {
        if (!waiter.isCompleted) waiter.complete();
      }
    }
  }

  Future<void> whenIdle() {
    if (_active == 0) return Future<void>.value();
    final completer = Completer<void>();
    _idleWaiters.add(completer);
    return completer.future;
  }

  void close() {
    if (_closed) return;
    _closed = true;
    while (_waiters.isNotEmpty) {
      _waiters.removeFirst().complete(false);
    }
  }
}
