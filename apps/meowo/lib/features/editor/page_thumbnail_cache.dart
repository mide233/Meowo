import 'dart:async';
import 'dart:typed_data';

/// Serializes expensive page thumbnail renders and keeps a small LRU.
class PageThumbnailCache {
  PageThumbnailCache({this.maxEntries = 32});

  final int maxEntries;
  final Map<String, Uint8List> _items = {};
  final Map<String, Future<Uint8List?>> _pending = {};
  Future<void> _tail = Future.value();

  Uint8List? peek(String key) => _items[key];

  Future<Uint8List?> load(String key, Future<Uint8List?> Function() task) {
    final cached = _items[key];
    if (cached != null) return Future.value(cached);
    final pending = _pending[key];
    if (pending != null) return pending;
    final future = _tail.then((_) async {
      final again = _items[key];
      if (again != null) return again;
      final result = await task();
      if (result != null) _put(key, result);
      return result;
    });
    _pending[key] = future;
    _tail = future.then<void>((_) {}, onError: (_) {});
    future.whenComplete(() => _pending.remove(key));
    return future;
  }

  void _put(String key, Uint8List data) {
    _items.remove(key);
    _items[key] = data;
    while (_items.length > maxEntries) {
      _items.remove(_items.keys.first);
    }
  }

  void clear() {
    _items.clear();
  }
}
