import 'dart:async';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';

/// A parsed, device-independent PDF page background.
///
/// The SVG is produced by MuPDF from the original PDF at import/open time, so
/// painting this picture stays sharp at any zoom instead of upscaling a
/// fixed-DPI snapshot.
class BookVectorPage {
  BookVectorPage._(this.picture, this.size);

  final ui.Picture picture;
  final Size size;
  bool _disposed = false;
  int _lastUsed = 0;

  bool get isDisposed => _disposed;

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    picture.dispose();
  }
}

/// Parses one page of SVG. Returns null when the document uses an SVG feature
/// that flutter_svg cannot compile; callers keep the PNG fallback.
Future<BookVectorPage?> loadBookVectorPage(String svg) async {
  if (svg.isEmpty) return null;
  try {
    final info = await vg.loadPicture(SvgStringLoader(svg), null);
    if (info.size.isEmpty) {
      info.picture.dispose();
      return null;
    }
    return BookVectorPage._(info.picture, info.size);
  } catch (_) {
    return null;
  }
}

/// Draws a vector page into [rect]. The page box is stretched to the document
/// page bounds, matching the previous `BoxFit.fill` PNG background.
void paintBookVector(Canvas canvas, Rect rect, BookVectorPage page) {
  if (page.size.isEmpty || page.isDisposed) return;
  canvas.save();
  canvas.clipRect(rect);
  canvas.translate(rect.left, rect.top);
  canvas.scale(rect.width / page.size.width, rect.height / page.size.height);
  canvas.drawPicture(page.picture);
  canvas.restore();
}

/// Bounded LRU cache for parsed page pictures.
///
/// Active pages live in [pages]; pictures that recently left the desired set
/// stay in a bounded retired LRU so revisiting one of the last few pages is
/// immediate and does not flicker. The hard cap covers `_pages + _retired`;
/// the least-recently-used picture is evicted and disposed after
/// [retireGrace] because a page-slide transition keeps the outgoing canvas
/// mounted briefly.
class BookVectorCache {
  BookVectorCache({
    this.maxEntries = 3,
    this.retireGrace = const Duration(milliseconds: 500),
    Future<BookVectorPage?> Function(String svg)? loader,
  }) : _loader = loader ?? loadBookVectorPage {
    if (maxEntries < 1) {
      throw ArgumentError.value(maxEntries, 'maxEntries', 'must be at least 1');
    }
    if (retireGrace.isNegative) {
      throw ArgumentError.value(
        retireGrace,
        'retireGrace',
        'must not be negative',
      );
    }
  }

  final int maxEntries;
  final Duration retireGrace;
  final Future<BookVectorPage?> Function(String svg) _loader;

  final _pages = <String, BookVectorPage>{};
  final _retired = <String, BookVectorPage>{};
  final _pendingDisposal = <Timer, BookVectorPage>{};
  final _pending = <String, _PendingVectorLoad>{};
  final _unavailable = <String>{};
  final Set<String> _desired = <String>{};
  bool _hasDesired = false;
  bool _disposed = false;
  int _epoch = 0;
  int _tick = 0;

  BookVectorPage? operator [](String key) {
    final page = _pages[key];
    if (page == null) return null;
    page._lastUsed = ++_tick;
    return page;
  }

  /// Read-only-ish view used by painters. The map identity is stable; the
  /// background painter compares its length and the current page entry.
  Map<String, BookVectorPage> get pages => _pages;

  bool isUnavailable(String key) => _unavailable.contains(key);

  int get activeCount => _pages.length;

  int get retiredCount => _retired.length;

  int get pendingCount => _pending.length;

  int get cachedCount => _pages.length + _retired.length;

  bool isRetired(String key) => _retired.containsKey(key);

  bool isPending(String key) => _pending.containsKey(key);

  bool get isDisposed => _disposed;

  void markUnavailable(String key) {
    if (_disposed) return;
    _unavailable.add(key);
  }

  Future<BookVectorPage?> load(String key, String? svg) async {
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
    if (svg == null || svg.isEmpty || _unavailable.contains(key)) return null;
    final desiredAtCall = _hasDesired && _desired.contains(key);
    final mustComplete = !desiredAtCall;
    final pending = _pending[key];
    if (pending != null) {
      if (mustComplete) pending.mustComplete = true;
      return pending.future;
    }
    final load = _PendingVectorLoad(
      key,
      trackDesired: desiredAtCall,
      mustComplete: mustComplete,
      epoch: _epoch,
    );
    _pending[key] = load;
    unawaited(_resolveLoad(load, svg));
    return load.future;
  }

  Future<void> _resolveLoad(_PendingVectorLoad load, String svg) async {
    final key = load.key;
    BookVectorPage? page;
    var parseReturnedNull = false;
    try {
      page = await _loader(svg);
      parseReturnedNull = page == null;
    } catch (_) {
      page = null;
      parseReturnedNull = false;
    }
    try {
      if (_disposed || load.epoch != _epoch) {
        page?.dispose();
        load.complete(null);
        return;
      }
      if (page == null) {
        final stillCurrent = !_hasDesired || _desired.contains(key);
        if (parseReturnedNull && stillCurrent) {
          _unavailable.add(key);
        }
        load.complete(null);
        return;
      }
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

  /// Drops every picture whose cache key is not in [keep]. Recently used
  /// pictures move to a bounded retired LRU, so returning to one of the last
  /// few pages before it is evicted restores the same parsed picture without
  /// re-rendering or flicker.
  ///
  /// Eviction itself is still deferred by [retireGrace] because a page-slide
  /// transition keeps the outgoing canvas mounted for 240 ms; disposing its
  /// picture immediately would leave the old widget painting a disposed
  /// Picture.
  void retain(Set<String> keep) {
    if (_disposed) return;
    _hasDesired = true;
    _desired
      ..clear()
      ..addAll(keep);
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
      String? evictKey;
      var fromPages = false;
      var oldest = 1 << 62;
      for (final entry in _pages.entries) {
        if (entry.value._lastUsed < oldest) {
          oldest = entry.value._lastUsed;
          evictKey = entry.key;
          fromPages = true;
        }
      }
      for (final entry in _retired.entries) {
        if (entry.value._lastUsed < oldest) {
          oldest = entry.value._lastUsed;
          evictKey = entry.key;
          fromPages = false;
        }
      }
      if (evictKey == null) break;
      final page = fromPages
          ? _pages.remove(evictKey)
          : _retired.remove(evictKey);
      if (page != null) _scheduleDispose(page);
    }
  }

  void _scheduleDispose(BookVectorPage page) {
    if (_disposed || page.isDisposed) return;
    late final Timer timer;
    timer = Timer(retireGrace, () {
      if (_pendingDisposal.remove(timer) != null) {
        page.dispose();
      }
    });
    _pendingDisposal[timer] = page;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _epoch += 1;
    _hasDesired = true;
    _desired.clear();
    for (final load in _pending.values) {
      load.complete(null);
    }
    _pending.clear();
    for (final entry in _pendingDisposal.entries) {
      entry.key.cancel();
      entry.value.dispose();
    }
    _pendingDisposal.clear();
    for (final page in _pages.values) {
      page.dispose();
    }
    for (final page in _retired.values) {
      page.dispose();
    }
    _pages.clear();
    _retired.clear();
    _unavailable.clear();
  }
}

class _PendingVectorLoad {
  _PendingVectorLoad(
    this.key, {
    required this.trackDesired,
    required this.mustComplete,
    required this.epoch,
  });

  final String key;
  final bool trackDesired;
  final int epoch;
  bool mustComplete;
  final Completer<BookVectorPage?> completer = Completer<BookVectorPage?>();

  Future<BookVectorPage?> get future => completer.future;

  void complete(BookVectorPage? value) {
    if (!completer.isCompleted) completer.complete(value);
  }
}
