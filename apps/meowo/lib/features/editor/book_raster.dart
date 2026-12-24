import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

/// A full-page native MuPDF RGBA raster background.
///
/// Rendered directly from the SQLite `book_source` BLOB via C ABI RGBA buffer
/// (zero SVG XML serialization, 100% PDF spec fidelity, crisp at device DPI).
class BookRasterPage {
  BookRasterPage._(this.image, this.pageSize, this.scale);

  final ui.Image image;
  final Size pageSize;
  final double scale;
  bool _disposed = false;
  int _lastUsed = 0;

  bool get isDisposed => _disposed;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    image.dispose();
  }
}

/// A viewport-clipped high-DPI native MuPDF tile overlaid when zoomed in past
/// the base [BookRasterPage] resolution so zooming 2×–8× stays pixel-sharp.
class BookRasterTile {
  BookRasterTile({
    required this.pageId,
    required this.image,
    required this.pageRect,
    required this.scale,
  });

  final String pageId;
  final ui.Image image;
  final Rect pageRect;
  final double scale;
  bool _disposed = false;

  bool get isDisposed => _disposed;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    image.dispose();
  }
}

/// Decodes tightly packed RGBA8888 pixel bytes directly into a GPU [ui.Image].
Future<ui.Image> decodeRgbaImage(Uint8List pixels, int width, int height) {
  final completer = Completer<ui.Image>();
  ui.decodeImageFromPixels(
    pixels,
    width,
    height,
    ui.PixelFormat.rgba8888,
    (ui.Image image) {
      if (!completer.isCompleted) completer.complete(image);
    },
  );
  return completer.future;
}

/// Paints a native MuPDF [BookRasterPage] into [pageRect], plus an optional
/// viewport-clipped high-DPI [tile] overlaid onto [tile.pageRect].
/// When [colorFilter] is non-null, attaches it directly to `Paint` for zero-FBO
/// reading themes (Sepia / Mint / Dark) on Impeller OpenGLES.
void paintBookRaster(
  Canvas canvas,
  Rect pageRect,
  BookRasterPage page, {
  BookRasterTile? tile,
  ColorFilter? colorFilter,
}) {
  if (page.isDisposed) return;
  final basePaint = Paint()..filterQuality = FilterQuality.medium;
  if (colorFilter != null) basePaint.colorFilter = colorFilter;
  canvas.drawImageRect(
    page.image,
    Rect.fromLTWH(0, 0, page.image.width.toDouble(), page.image.height.toDouble()),
    pageRect,
    basePaint,
  );
  if (tile != null && !tile.isDisposed && !tile.pageRect.isEmpty) {
    final tilePaint = Paint()..filterQuality = FilterQuality.low;
    if (colorFilter != null) tilePaint.colorFilter = colorFilter;
    canvas.drawImageRect(
      tile.image,
      Rect.fromLTWH(0, 0, tile.image.width.toDouble(), tile.image.height.toDouble()),
      tile.pageRect,
      tilePaint,
    );
  }
}

typedef BookRasterLoader = Future<BookRasterPage?> Function();

/// Bounded LRU cache for native MuPDF RGBA full-page rasters.
///
/// Uses an active + retired + grace-period disposal design
/// so page transitions and continuous scroll viewports never flicker or paint
/// disposed [ui.Image]s.
class BookRasterCache {
  BookRasterCache({
    this.maxEntries = 4,
    this.retireGrace = const Duration(milliseconds: 500),
  }) {
    if (maxEntries < 1) {
      throw ArgumentError.value(maxEntries, 'maxEntries', 'must be at least 1');
    }
  }

  final int maxEntries;
  final Duration retireGrace;

  final _pages = <String, BookRasterPage>{};
  final _retired = <String, BookRasterPage>{};
  final _pendingDisposal = <Timer, BookRasterPage>{};
  final _pending = <String, _PendingRasterLoad>{};
  final _unavailable = <String>{};
  final Set<String> _desired = <String>{};
  bool _hasDesired = false;
  bool _disposed = false;
  int _epoch = 0;
  int _tick = 0;

  BookRasterPage? operator [](String key) {
    final page = _pages[key];
    if (page == null) return null;
    page._lastUsed = ++_tick;
    return page;
  }

  bool isUnavailable(String key) => _unavailable.contains(key);
  bool isPending(String key) => _pending.containsKey(key);
  int get activeCount => _pages.length;
  int get retiredCount => _retired.length;
  int get cachedCount => _pages.length + _retired.length;
  bool get isDisposed => _disposed;

  void markUnavailable(String key) {
    if (_disposed) return;
    _unavailable.add(key);
  }

  static BookRasterPage wrap(ui.Image image, Size pageSize, double scale) =>
      BookRasterPage._(image, pageSize, scale);

  Future<BookRasterPage?> load(String key, BookRasterLoader loader) async {
    if (_disposed) return null;
    final existing = _pages[key];
    if (existing != null) {
      existing._lastUsed = ++_tick;
      return existing;
    }
    final retired = _retired.remove(key);
    if (retired != null) {
      retired._lastUsed = ++_tick;
      _pages[key] = retired;
      _enforceCapacity();
      return retired;
    }
    if (_unavailable.contains(key)) return null;
    final desiredAtCall = _hasDesired && _desired.contains(key);
    final mustComplete = !desiredAtCall;
    final pending = _pending[key];
    if (pending != null) {
      if (mustComplete) pending.mustComplete = true;
      return pending.future;
    }
    final load = _PendingRasterLoad(
      key,
      trackDesired: desiredAtCall,
      mustComplete: mustComplete,
      epoch: _epoch,
    );
    _pending[key] = load;
    unawaited(_resolveLoad(load, loader));
    return load.future;
  }

  Future<void> _resolveLoad(_PendingRasterLoad load, BookRasterLoader loader) async {
    final key = load.key;
    BookRasterPage? page;
    var threw = false;
    try {
      page = await loader();
    } catch (_) {
      page = null;
      threw = true;
    }
    try {
      if (_disposed || load.epoch != _epoch) {
        page?.dispose();
        load.complete(null);
        return;
      }
      if (page == null) {
        // A thrown loader error is treated as transient so the next attempt can
        // retry; an explicit null answer marks the key unavailable.
        final stillCurrent = !_hasDesired || _desired.contains(key);
        if (stillCurrent && !threw) _unavailable.add(key);
        load.complete(null);
        return;
      }
      _unavailable.remove(key);
      final desiredNow = !_hasDesired || _desired.contains(key);
      if (load.trackDesired && !desiredNow && !load.mustComplete) {
        page.dispose();
        load.complete(null);
        return;
      }
      final existing = _pages[key];
      if (existing != null) {
        page.dispose();
        existing._lastUsed = ++_tick;
        load.complete(existing);
        return;
      }
      _retired.remove(key)?.dispose();
      page._lastUsed = ++_tick;
      if (desiredNow) {
        _pages[key] = page;
      } else {
        _retired[key] = page;
      }
      _enforceCapacity();
      load.complete(page);
    } finally {
      if (identical(_pending[key], load)) _pending.remove(key);
    }
  }

  void retain(Set<String> keep) {
    if (_disposed) return;
    _hasDesired = true;
    _desired
      ..clear()
      ..addAll(keep);
    if (keep.isEmpty) {
      // Explicit empty retain (mode switch / background tab release): schedule
      // disposal for all active and retired GPU textures instead of keeping
      // them pinned up to maxEntries indefinitely.
      for (final page in _pages.values) {
        _scheduleDispose(page);
      }
      _pages.clear();
      for (final page in _retired.values) {
        _scheduleDispose(page);
      }
      _retired.clear();
      return;
    }
    final restore = _retired.keys.where(keep.contains).toList(growable: false);
    for (final key in restore) {
      final page = _retired.remove(key);
      if (page == null) continue;
      _pages.remove(key)?.dispose();
      page._lastUsed = ++_tick;
      _pages[key] = page;
    }
    final remove = _pages.keys
        .where((key) => !keep.contains(key))
        .toList(growable: false);
    for (final key in remove) {
      final page = _pages.remove(key);
      if (page == null) continue;
      _retired.remove(key)?.dispose();
      _retired[key] = page;
    }
    _enforceCapacity();
  }

  void _enforceCapacity() {
    while (_pages.length + _retired.length > maxEntries) {
      final targetMap = _retired.isNotEmpty ? _retired : _pages;
      String? evictKey;
      var oldest = 1 << 62;
      for (final entry in targetMap.entries) {
        if (entry.value._lastUsed < oldest) {
          oldest = entry.value._lastUsed;
          evictKey = entry.key;
        }
      }
      if (evictKey == null) break;
      final page = targetMap.remove(evictKey);
      if (page != null) _scheduleDispose(page);
    }
  }

  void _scheduleDispose(BookRasterPage page) {
    if (retireGrace == Duration.zero) {
      page.dispose();
      return;
    }
    late final Timer timer;
    timer = Timer(retireGrace, () {
      _pendingDisposal.remove(timer);
      page.dispose();
    });
    _pendingDisposal[timer] = page;
  }

  void clear() {
    _epoch++;
    _desired.clear();
    _hasDesired = false;
    _unavailable.clear();
    for (final pending in _pending.values.toList(growable: false)) {
      pending.complete(null);
    }
    _pending.clear();
    for (final page in _pages.values) {
      page.dispose();
    }
    _pages.clear();
    for (final page in _retired.values) {
      page.dispose();
    }
    _retired.clear();
    for (final entry in _pendingDisposal.entries) {
      entry.key.cancel();
      entry.value.dispose();
    }
    _pendingDisposal.clear();
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    clear();
  }
}

class _PendingRasterLoad {
  _PendingRasterLoad(
    this.key, {
    required this.trackDesired,
    required this.mustComplete,
    required this.epoch,
  });

  final String key;
  final bool trackDesired;
  bool mustComplete;
  final int epoch;
  final Completer<BookRasterPage?> _completer = Completer<BookRasterPage?>();

  Future<BookRasterPage?> get future => _completer.future;

  void complete(BookRasterPage? page) {
    if (!_completer.isCompleted) _completer.complete(page);
  }
}
