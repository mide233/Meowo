import 'dart:async';
import 'dart:typed_data';

/// Serializes expensive page thumbnail renders and keeps a bounded LRU.
///
/// Entries are recency-ordered on insert, cache hit and [peek]. In-flight
/// loads are shared per key; [invalidate] / [invalidatePage] bump a per-key
/// generation so a stale completion can neither repopulate the cache nor be
/// returned as fresh data. [clear] keeps its historical behavior of returning
/// an already-started task's bytes to that caller without caching them.
class PageThumbnailCache {
  PageThumbnailCache({this.maxEntries = 32}) {
    if (maxEntries < 1) {
      throw ArgumentError.value(maxEntries, 'maxEntries', 'must be at least 1');
    }
  }

  final int maxEntries;
  final Map<String, Uint8List> _items = {};
  final Map<String, Future<Uint8List?>> _pending = {};
  final Map<String, int> _keyVersions = {};
  Future<void> _tail = Future.value();
  int _epoch = 0;

  int get length => _items.length;

  bool containsKey(String key) => _items.containsKey(key);

  bool isPending(String key) => _pending.containsKey(key);

  Iterable<String> get keys => _items.keys;

  Uint8List? peek(String key) {
    final cached = _items[key];
    if (cached == null) return null;
    _touch(key);
    return cached;
  }

  Future<Uint8List?> load(String key, Future<Uint8List?> Function() task) {
    final cached = _items[key];
    if (cached != null) {
      _touch(key);
      return Future.value(cached);
    }
    final pending = _pending[key];
    if (pending != null) return pending;
    final epoch = _epoch;
    final version = _keyVersions[key] ?? 0;
    final future = _tail.then((_) async {
      if (epoch != _epoch) return null;
      if (version != (_keyVersions[key] ?? 0)) return null;
      final again = _items[key];
      if (again != null) {
        _touch(key);
        return again;
      }
      final result = await task();
      if (result == null) return null;
      if (version != (_keyVersions[key] ?? 0)) return null;
      if (epoch != _epoch) return result;
      _put(key, result);
      return result;
    });
    _pending[key] = future;
    _tail = future.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    future.then<void>(
      (_) {
        if (identical(_pending[key], future)) _pending.remove(key);
      },
      onError: (Object error, StackTrace stackTrace) {
        if (identical(_pending[key], future)) _pending.remove(key);
      },
    );
    return future;
  }

  /// Invalidates one key (for example a page id) and discards any in-flight
  /// load for it. A stale in-flight completion resolves to `null`.
  void invalidate(String key) {
    _keyVersions[key] = (_keyVersions[key] ?? 0) + 1;
    _items.remove(key);
    _pending.remove(key);
  }

  /// Alias for [invalidate] keyed by page id.
  void invalidatePage(String pageId) => invalidate(pageId);

  /// Invalidates several keys in one call.
  void invalidateKeys(Iterable<String> keys) {
    for (final key in keys) {
      invalidate(key);
    }
  }

  void _touch(String key) {
    final cached = _items.remove(key);
    if (cached == null) return;
    _items[key] = cached;
  }

  void _put(String key, Uint8List data) {
    _items.remove(key);
    _items[key] = data;
    while (_items.length > maxEntries && _items.isNotEmpty) {
      _items.remove(_items.keys.first);
    }
  }

  void clear() {
    _epoch++;
    _items.clear();
    _pending.clear();
    _keyVersions.clear();
  }
}
