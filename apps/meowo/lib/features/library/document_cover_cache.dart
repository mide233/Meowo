import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../data/render_worker.dart';
import '../../data/repository.dart';
import '../editor/book_raster.dart';
import '../editor/page_painter.dart';

/// Bounded LRU cache of real page-1 cover previews (`ui.Image`) for library
/// bookshelf cards.
///
/// - Exposes per-document [notifierFor] (`ValueNotifier<ui.Image?>`) so each
///   Library card rebuilds ONLY when its own cover finishes decoding (zero
///   O(N²) full-grid rebuild storms), while still extending [ChangeNotifier]
///   for backward compatibility.
/// - For unencrypted PDF/EPUB books, renders Page 0 in the low-priority lane
///   of [NativeRenderWorker] so foreground book page renders always preempt
///   background Library covers.
/// - For paged/infinite notes, schedules Page 0 loading and miniature
///   rasterization at [Priority.idle] so Library scrolling stays smooth.
class DocumentCoverCache extends ChangeNotifier {
  DocumentCoverCache({
    required this.repository,
    this.maxEntries = 24,
    this.maxConcurrent = 2,
  });

  final MeowoRepository repository;
  final int maxEntries;
  final int maxConcurrent;

  final LinkedHashMap<String, ui.Image> _cache = LinkedHashMap();
  final Map<String, String> _activeKeyByDocId = {};
  final Map<String, ValueNotifier<ui.Image?>> _notifiers = {};
  final List<ui.Image> _retired = [];
  final List<Timer> _retireTimers = [];
  final List<({Timer timer, VoidCallback cancel})> _idleJobs = [];
  final Set<String> _inFlight = {};
  final LinkedHashSet<String> _failed = LinkedHashSet();
  final Queue<DocumentSummary> _queue = Queue();
  Timer? _deferTimer;
  int _active = 0;
  int _epoch = 0;
  bool _disposed = false;

  static DateTime? _deferUntil;

  /// Temporarily pauses new cover rasterization during shell transitions so
  /// heavy note cover rendering never contends with `Home <-> Editor` frames.
  static void deferFor(
    Duration duration, {
    @visibleForTesting bool forceInTests = false,
  }) {
    if (duration <= Duration.zero) return;
    if (!forceInTests) {
      try {
        if (WidgetsBinding.instance is! WidgetsFlutterBinding) return;
      } catch (_) {
        return;
      }
    }
    final target = DateTime.now().add(duration);
    final current = _deferUntil;
    if (current == null || target.isAfter(current)) {
      _deferUntil = target;
    }
  }

  @visibleForTesting
  static void clearDeferForTesting() {
    _deferUntil = null;
  }

  static Duration? _remainingDefer() {
    final until = _deferUntil;
    if (until == null) return null;
    final remaining = until.difference(DateTime.now());
    if (remaining <= Duration.zero) {
      _deferUntil = null;
      return null;
    }
    return remaining;
  }

  void _retireImage(ui.Image? img) {
    if (img == null) return;
    if (_disposed) {
      img.dispose();
      return;
    }
    _retired.add(img);
    late Timer timer;
    timer = Timer(const Duration(milliseconds: 260), () {
      _retireTimers.remove(timer);
      if (_retired.remove(img)) {
        img.dispose();
      }
    });
    _retireTimers.add(timer);
  }

  static String cacheKeyFor(DocumentSummary doc) =>
      '${doc.id}:${doc.updatedAt}:${doc.pageCount}';

  ui.Image? _currentImageForDocId(String docId) {
    final activeKey = _activeKeyByDocId[docId];
    if (activeKey == null) return null;
    return _cache[activeKey];
  }

  /// Returns a per-document [ValueNotifier] that updates only when [docId]'s
  /// cover image is decoded or evicted, avoiding full-grid rebuilds.
  ValueNotifier<ui.Image?> notifierFor(String docId) {
    return _notifiers.putIfAbsent(
      docId,
      () => ValueNotifier<ui.Image?>(_currentImageForDocId(docId)),
    );
  }

  void _pruneEvictedNotifier(String evictedKey) {
    final sep = evictedKey.indexOf(':');
    final docId = sep > 0 ? evictedKey.substring(0, sep) : evictedKey;
    if (_activeKeyByDocId[docId] != evictedKey) return;
    _activeKeyByDocId.remove(docId);
    final notifier = _notifiers[docId];
    if (notifier == null) return;
    notifier.value = null;
    if (!notifier.hasListeners) {
      _notifiers.remove(docId);
      notifier.dispose();
    }
  }

  ui.Image? peek(DocumentSummary doc) {
    final key = cacheKeyFor(doc);
    final img = _cache.remove(key);
    if (img == null) return null;
    _cache[key] = img; // touch MRU
    return img;
  }

  /// Requests asynchronous loading of [doc]'s first-page cover if not already
  /// cached or failed.
  void ensureLoaded(DocumentSummary doc) {
    if (_disposed || doc.isDeleted || doc.pageCount <= 0) return;
    final key = cacheKeyFor(doc);
    if (_cache.containsKey(key) ||
        _inFlight.contains(key) ||
        _failed.contains(key)) {
      return;
    }
    _inFlight.add(key);
    _queue.add(doc);
    _pump();
  }

  void _pump() {
    if (_disposed || _queue.isEmpty) return;
    final defer = _remainingDefer();
    if (defer != null) {
      _deferTimer?.cancel();
      _deferTimer = Timer(defer, () {
        _deferTimer = null;
        if (!_disposed) _pump();
      });
      return;
    }
    while (!_disposed && _active < maxConcurrent && _queue.isNotEmpty) {
      final doc = _queue.removeFirst();
      final key = cacheKeyFor(doc);
      _active++;
      unawaited(_loadOne(doc, key));
    }
  }

  Future<T?> _scheduleIdle<T>(T? Function() task) {
    if (_disposed) return Future<T?>.value(null);
    // Yield to the macrotask event loop (and past any active shell transition
    // deferral window) so cover decoding runs AFTER animations settle, while
    // remaining cancellable on reset() or dispose().
    final completer = Completer<T?>();
    late final ({Timer timer, VoidCallback cancel}) job;
    void cancel() {
      if (!completer.isCompleted) {
        completer.complete(null);
      }
    }

    final delay = _remainingDefer() ?? Duration.zero;
    final timer = Timer(delay, () {
      _idleJobs.remove(job);
      if (_disposed) {
        if (!completer.isCompleted) completer.complete(null);
        return;
      }
      try {
        if (!completer.isCompleted) completer.complete(task());
      } catch (error, stackTrace) {
        if (!completer.isCompleted) {
          completer.completeError(error, stackTrace);
        }
      }
    });
    job = (timer: timer, cancel: cancel);
    _idleJobs.add(job);
    return completer.future;
  }

  void _cancelIdleJobs() {
    if (_idleJobs.isEmpty) return;
    final jobs = _idleJobs.toList();
    _idleJobs.clear();
    for (final job in jobs) {
      job.timer.cancel();
      job.cancel();
    }
  }

  Future<void> _loadOne(DocumentSummary doc, String key) async {
    final epoch = _epoch;
    ui.Image? image;
    try {
      if (doc.kind == DocumentKind.outline) {
        image = null;
      } else if (doc.kind == DocumentKind.book) {
        if (repository.supportsNativeRgbaRender) {
          try {
            final rendered = await NativeRenderWorker.runWithLowPriority(
              () => repository.renderBookPageRgba(
                doc.id,
                0,
                scale: 0.45,
              ),
            );
            if (rendered != null && !_disposed && epoch == _epoch) {
              image = await decodeRgbaImage(
                rendered.pixels,
                rendered.width,
                rendered.height,
              );
            }
          } catch (_) {
            // Fall through to stored Page 0 snapshot for password-encrypted books.
          }
        }
        if (image == null && !_disposed && epoch == _epoch) {
          image = await _loadBookSnapshotCover(doc);
        }
      } else {
        final page = (_disposed || epoch != _epoch)
            ? null
            : await repository.getPageAsync(doc.id, pageIndex: 0);
        if (page != null && !_disposed && epoch == _epoch) {
          final picture = await _scheduleIdle(
            () => (_disposed || epoch != _epoch)
                ? null
                : _recordNoteCoverPicture(doc, page),
          );
          if (picture != null) {
            try {
              if (!_disposed && epoch == _epoch) {
                image = await picture.picture.toImage(
                  picture.width,
                  picture.height,
                );
              }
            } finally {
              picture.picture.dispose();
            }
          }
        }
      }
    } catch (_) {
      image = null;
    } finally {
      _active = math.max(0, _active - 1);
      if (_disposed || epoch != _epoch) {
        image?.dispose();
        if (!_disposed) _pump();
      } else {
        _inFlight.remove(key);
        if (image != null) {
          final staleKeys = [
            for (final existing in _cache.keys)
              if (existing.startsWith('${doc.id}:') && existing != key) existing,
          ];
          for (final stale in staleKeys) {
            _retireImage(_cache.remove(stale));
          }
          _retireImage(_cache.remove(key));
          _cache[key] = image;
          _activeKeyByDocId[doc.id] = key;
          while (_cache.length > maxEntries) {
            final oldestKey = _cache.keys.first;
            final evicted = _cache.remove(oldestKey);
            _pruneEvictedNotifier(oldestKey);
            _retireImage(evicted);
          }
          _notifiers[doc.id]?.value = image;
          notifyListeners();
        } else {
          _failed.add(key);
          while (_failed.length > 128) {
            _failed.remove(_failed.first);
          }
        }
        _pump();
      }
    }
  }

  Future<ui.Image?> _loadBookSnapshotCover(DocumentSummary doc) async {
    if (_disposed) return null;
    final page = await repository.getPageAsync(doc.id, pageIndex: 0);
    if (_disposed) return null;
    final assetId = page.sourceAssetId;
    if (assetId == null || assetId.isEmpty) return null;
    Directory? tempDir;
    try {
      tempDir = await Directory.systemTemp.createTemp('meowo-cover-');
      final targetPath = '${tempDir.path}${Platform.pathSeparator}cover.png';
      final extracted = await repository.extractAssetAsync(
        doc.id,
        assetId,
        targetPath,
      );
      if (_disposed) return null;
      final buffer = await ui.ImmutableBuffer.fromFilePath(extracted.path);
      ui.ImageDescriptor? descriptor;
      ui.Codec? codec;
      try {
        descriptor = await ui.ImageDescriptor.encoded(buffer);
        final iw = descriptor.width;
        final ih = descriptor.height;
        if (iw <= 0 || ih <= 0) return null;
        final targetW = math.min(320, iw);
        final targetH = math.max(1, (ih * targetW / iw).round());
        codec = await descriptor.instantiateCodec(
          targetWidth: targetW,
          targetHeight: targetH,
        );
        final frame = await codec.getNextFrame();
        return frame.image;
      } finally {
        codec?.dispose();
        descriptor?.dispose();
        buffer.dispose();
      }
    } catch (_) {
      return null;
    } finally {
      if (tempDir != null) {
        try {
          await tempDir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  ({ui.Picture picture, int width, int height}) _recordNoteCoverPicture(
    DocumentSummary summary,
    PageModel page,
  ) {
    const targetW = 240;
    const targetH = 310;
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final meta = DocumentMeta(
      id: summary.id,
      title: summary.title,
      kind: summary.kind,
      createdAt: summary.createdAt,
      updatedAt: summary.updatedAt,
      paper: PaperSpec.forRequest(
        preset: 'A4',
        landscape: page.width > page.height,
        background: page.background,
      ),
      brushes: BrushSettings.defaults(),
      book: null,
    );
    if (summary.kind == DocumentKind.infinite) {
      Rect? bounds;
      for (final layer in page.layers) {
        if (!layer.visible) continue;
        for (final el in layer.elements) {
          final b = el.bounds;
          bounds = bounds == null ? b : bounds.expandToInclude(b);
        }
      }
      final region = bounds != null && !bounds.isEmpty
          ? bounds.inflate(48)
          : const Rect.fromLTWH(0, 0, 560, 720);
      final scale = math.min(
        targetW / math.max(1.0, region.width),
        targetH / math.max(1.0, region.height),
      );
      canvas.scale(scale);
      paintInfiniteRegionContent(
        canvas,
        document: meta,
        page: page,
        images: const {},
        region: region,
        paintBackground: true,
        paintStrokes: true,
      );
      return (picture: recorder.endRecording(), width: targetW, height: targetH);
    }
    final pw = math.max(1.0, page.width);
    final ph = math.max(1.0, page.height);
    final scale = math.min(targetW / pw, targetH / ph);
    final outW = math.max(1, (pw * scale).round());
    final outH = math.max(1, (ph * scale).round());
    canvas.scale(scale);
    paintPagedContent(
      canvas,
      document: meta,
      page: page,
      images: const {},
      paintBackground: true,
      paintStrokes: true,
    );
    return (picture: recorder.endRecording(), width: outW, height: outH);
  }

  /// Clears cached cover entries cleanly after a workspace epoch change (e.g.
  /// vault restore), retiring GPU images safely across the grace period and
  /// resetting live per-document notifiers without disposing them mid-frame.
  void reset() {
    if (_disposed) return;
    _epoch++;
    _deferTimer?.cancel();
    _deferTimer = null;
    _cancelIdleJobs();
    _queue.clear();
    _failed.clear();
    _inFlight.clear();
    _activeKeyByDocId.clear();
    final oldImages = _cache.values.toList();
    _cache.clear();
    for (final img in oldImages) {
      _retireImage(img);
    }
    for (final notifier in _notifiers.values) {
      notifier.value = null;
    }
    notifyListeners();
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _epoch++;
    _deferTimer?.cancel();
    _deferTimer = null;
    _cancelIdleJobs();
    _queue.clear();
    for (final timer in _retireTimers) {
      timer.cancel();
    }
    _retireTimers.clear();
    for (final img in _retired) {
      img.dispose();
    }
    _retired.clear();
    for (final notifier in _notifiers.values) {
      notifier.dispose();
    }
    _notifiers.clear();
    _activeKeyByDocId.clear();
    for (final img in _cache.values) {
      img.dispose();
    }
    _cache.clear();
    super.dispose();
  }
}
