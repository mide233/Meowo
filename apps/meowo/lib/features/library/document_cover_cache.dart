import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import '../../core/models.dart';
import '../../data/repository.dart';
import '../editor/book_raster.dart';
import '../editor/page_painter.dart';

/// Bounded LRU cache of real page-1 cover previews (`ui.Image`) for library
/// bookshelf cards.
///
/// - For unencrypted PDF/EPUB books, renders Page 0 directly from the native
///   MuPDF RGBA session cache via [MeowoRepository.renderBookPageRgba] (zero
///   temp files, zero PNG re-encoding).
/// - For paged/infinite notes, paints Page 0 (paper template + Markdown body +
///   strokes) into a crisp miniature `ui.Image`.
/// - Gracefully swallows errors from mock repositories or corrupt documents so
///   cards smoothly show the MD3 placeholder cover without throwing.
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
  final List<ui.Image> _retired = [];
  final List<Timer> _retireTimers = [];
  final Set<String> _inFlight = {};
  final Set<String> _failed = {};
  final Queue<DocumentSummary> _queue = Queue();
  int _active = 0;
  bool _disposed = false;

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
    while (!_disposed && _active < maxConcurrent && _queue.isNotEmpty) {
      final doc = _queue.removeFirst();
      final key = cacheKeyFor(doc);
      _active++;
      unawaited(_loadOne(doc, key));
    }
  }

  Future<void> _loadOne(DocumentSummary doc, String key) async {
    ui.Image? image;
    try {
      if (doc.kind == DocumentKind.book) {
        if (repository.supportsNativeRgbaRender) {
          try {
            final rendered = await repository.renderBookPageRgba(
              doc.id,
              0,
              scale: 0.45,
            );
            if (rendered != null && !_disposed) {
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
        if (image == null && !_disposed) {
          image = await _loadBookSnapshotCover(doc);
        }
      } else {
        final page = repository.getPage(doc.id, pageIndex: 0);
        if (!_disposed) {
          image = await _renderNoteCover(doc, page);
        }
      }
    } catch (_) {
      image = null;
    } finally {
      _active--;
      _inFlight.remove(key);
      if (_disposed) {
        image?.dispose();
      } else if (image != null) {
        // Evict stale keys for the same document id first.
        final staleKeys = [
          for (final existing in _cache.keys)
            if (existing.startsWith('${doc.id}:') && existing != key) existing,
        ];
        for (final stale in staleKeys) {
          _retireImage(_cache.remove(stale));
        }
        _cache[key] = image;
        while (_cache.length > maxEntries) {
          final oldestKey = _cache.keys.first;
          _retireImage(_cache.remove(oldestKey));
        }
        notifyListeners();
      } else {
        _failed.add(key);
      }
      _pump();
    }
  }

  Future<ui.Image?> _loadBookSnapshotCover(DocumentSummary doc) async {
    final page = repository.getPage(doc.id, pageIndex: 0);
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

  Future<ui.Image?> _renderNoteCover(
    DocumentSummary summary,
    PageModel page,
  ) async {
    final targetW = 240;
    final targetH = 310;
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
    } else {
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
      final picture = recorder.endRecording();
      try {
        return await picture.toImage(outW, outH);
      } finally {
        picture.dispose();
      }
    }
    final picture = recorder.endRecording();
    try {
      return await picture.toImage(targetW, targetH);
    } finally {
      picture.dispose();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _queue.clear();
    for (final timer in _retireTimers) {
      timer.cancel();
    }
    _retireTimers.clear();
    for (final img in _retired) {
      img.dispose();
    }
    _retired.clear();
    for (final img in _cache.values) {
      img.dispose();
    }
    _cache.clear();
    super.dispose();
  }
}
