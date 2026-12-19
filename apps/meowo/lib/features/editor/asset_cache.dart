import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../../data/repository.dart';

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
class AssetImageCache extends ChangeNotifier {
  AssetImageCache({required this.repository, required this.documentId});

  final MeowoRepository repository;
  final String documentId;

  static const int _maxEntries = 48;
  static const int _maxBytes = 128 * 1024 * 1024;
  static const int _maxSingleImagePixels = _maxBytes ~/ 4;

  final Map<String, _CachedImage> _entries = {};
  final Map<String, _CachedImage> _retired = {};
  final Map<String, Timer> _retireTimers = {};
  final Map<String, Future<ui.Image?>> _pending = {};
  final Set<String> _failed = {};
  final Set<String> _desired = <String>{};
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

  Future<ui.Image?> load(String? id) {
    if (id == null || id.isEmpty) return Future<ui.Image?>.value(null);
    return _loadInternal(id, pin: false);
  }

  Future<ui.Image?> _loadInternal(String id, {required bool pin}) async {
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
    final pending = _pending[id];
    if (pending != null) {
      final image = await pending;
      if (image == null || _disposed) return null;
      return _loadInternal(id, pin: pin);
    }
    final completer = Completer<ui.Image?>();
    _pending[id] = completer.future;
    try {
      final file = File('${_cacheDir.path}${Platform.pathSeparator}$id.bin');
      if (!await file.exists()) {
        await _cacheDir.create(recursive: true);
        repository.extractAsset(documentId, id, file.path);
      }
      if (_disposed) {
        completer.complete(null);
        return null;
      }
      final image = await _decodeFile(file);
      if (_disposed) {
        image.dispose();
        completer.complete(null);
        return null;
      }
      final entry = _CachedImage(
        image,
        image.width * image.height * 4,
      );
      if (pin) entry.pins++;
      _entries[id] = entry;
      _totalBytes += entry.bytes;
      _evictIfNeeded();
      notifyListeners();
      completer.complete(entry.image);
      return entry.image;
    } catch (_) {
      if (!_disposed) {
        _failed.add(id);
        notifyListeners();
      }
      if (!completer.isCompleted) completer.complete(null);
      return null;
    } finally {
      _pending.remove(id);
    }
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
      if (pixels > _maxSingleImagePixels) {
        final scale = math.sqrt(_maxSingleImagePixels / pixels);
        var tw = math.max(1, (intrinsicWidth * scale).floor()).toInt();
        var th = math.max(1, (intrinsicHeight * scale).floor()).toInt();
        while (tw * th > _maxSingleImagePixels) {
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
        _loadInternal(id, pin: true).then((image) {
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
    final lease = await loadManyLease(ids);
    final result = Map<String, ui.Image>.of(lease.images);
    lease.release();
    return result;
  }

  void _evictIfNeeded() {
    while (_entries.length > _maxEntries || _totalBytes > _maxBytes) {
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
    _retireTimers[id] = Timer(const Duration(milliseconds: 800), () {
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
    _hasDesired = true;
    _desired
      ..clear()
      ..addAll(keep);
    _pruneDesired();
    _evictIfNeeded();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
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
