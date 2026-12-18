import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

import '../../data/repository.dart';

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

  final Map<String, _CachedImage> _entries = {};
  final Map<String, _CachedImage> _retired = {};
  final Map<String, Timer> _retireTimers = {};
  final Map<String, Future<ui.Image?>> _pending = {};
  final Set<String> _failed = {};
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

  Future<ui.Image?> load(String? id) async {
    if (id == null || id.isEmpty) return null;
    final existing = _entries[id];
    if (existing != null) {
      existing.lastUsed = ++_tick;
      return existing.image;
    }
    final retired = _retired.remove(id);
    if (retired != null) {
      _retireTimers.remove(id)?.cancel();
      _entries[id] = retired;
      _totalBytes += retired.bytes;
      retired.lastUsed = ++_tick;
      _evictIfNeeded();
      return retired.image;
    }
    if (_failed.contains(id)) return null;
    final pending = _pending[id];
    if (pending != null) return pending;
    final completer = Completer<ui.Image?>();
    _pending[id] = completer.future;
    try {
      final file = File('${_cacheDir.path}${Platform.pathSeparator}$id.bin');
      if (!await file.exists()) {
        await _cacheDir.create(recursive: true);
        repository.extractAsset(documentId, id, file.path);
      }
      final bytes = await file.readAsBytes();
      final codec = await ui.instantiateImageCodec(bytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (_disposed) {
        frame.image.dispose();
        completer.complete(null);
        return null;
      }
      final entry = _CachedImage(frame.image, frame.image.width * frame.image.height * 4);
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

  Future<Map<String, ui.Image>> loadMany(Iterable<String> ids) async {
    final result = <String, ui.Image>{};
    final unique = ids.where((id) => id.isNotEmpty).toSet();
    await Future.wait([
      for (final id in unique)
        load(id).then((image) {
          if (image != null) result[id] = image;
        }),
    ]);
    return result;
  }

  void _evictIfNeeded() {
    while (_entries.length > _maxEntries || _totalBytes > _maxBytes) {
      String? oldestId;
      int oldest = 1 << 60;
      for (final entry in _entries.entries) {
        if (entry.value.lastUsed < oldest) {
          oldest = entry.value.lastUsed;
          oldestId = entry.key;
        }
      }
      if (oldestId == null || _entries.length <= 1) break;
      final removed = _entries.remove(oldestId)!;
      _totalBytes -= removed.bytes;
      _retired[oldestId] = removed;
      _retireTimers[oldestId]?.cancel();
      _retireTimers[oldestId] = Timer(const Duration(milliseconds: 800), () {
        _retireTimers.remove(oldestId);
        final retired = _retired.remove(oldestId);
        retired?.image.dispose();
      });
    }
  }

  /// Drops assets no longer needed by the current page while keeping a small
  /// current-page working set hot.
  void retain(Set<String> keep) {
    final removable = [
      for (final id in _entries.keys)
        if (!keep.contains(id)) id,
    ];
    for (final id in removable) {
      final removed = _entries.remove(id)!;
      _totalBytes -= removed.bytes;
      _retired[id] = removed;
      _retireTimers[id]?.cancel();
      _retireTimers[id] = Timer(const Duration(milliseconds: 800), () {
        _retireTimers.remove(id);
        _retired.remove(id)?.image.dispose();
      });
    }
  }

  @override
  void dispose() {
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
}
