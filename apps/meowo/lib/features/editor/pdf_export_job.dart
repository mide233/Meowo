import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Rect;

import 'package:flutter/foundation.dart';

import '../../core/models.dart';
import '../../data/export_models.dart';
import '../../data/repository.dart';
import 'asset_cache.dart';
import 'ink_geometry.dart';
import 'page_render.dart';

/// Runs one vector-preserving PDF export with progress and cancellation.
///
/// Dart renders only the text/image/attachment overlay for each page (at
/// about 300 DPI); the native worker rebuilds source pages and ink as vector
/// paths. Pages are prepared one at a time so memory stays bounded.
class PdfExportJob {
  PdfExportJob({
    required this.repository,
    required this.documentId,
    required this.meta,
    required this.pages,
    required this.pageIndexes,
    required this.targetPath,
    required this.overwrite,
    required this.assetCache,
  }) : progress = ValueNotifier(
         PdfExportProgress(phase: 'preparing', completed: 0, total: pageIndexes.length),
       );

  final MeowoRepository repository;
  final String documentId;
  final DocumentMeta meta;
  final List<PageSummary> pages;
  final List<int> pageIndexes;
  final String targetPath;
  final bool overwrite;
  final AssetImageCache assetCache;
  final ValueNotifier<PdfExportProgress> progress;

  bool _cancelRequested = false;
  String? _cancelPath;
  Timer? _progressPoll;

  bool get cancelRequested => _cancelRequested;

  Future<void> requestCancel() async {
    if (_cancelRequested) return;
    _cancelRequested = true;
    progress.value = PdfExportProgress(
      phase: 'cancelling',
      completed: progress.value.completed,
      total: progress.value.total,
      pageNumber: progress.value.pageNumber,
    );
    final path = _cancelPath;
    if (path != null) {
      try {
        await File(path).writeAsString('1', flush: true);
      } catch (_) {
        // Best effort; the in-memory flag still stops overlay preparation.
      }
    }
  }

  Future<PdfExportResult> run() async {
    final temp = await Directory.systemTemp.createTemp('meowo-pdf-export-');
    final overlayDir = temp.path;
    final progressPath = '${temp.path}/progress.json';
    final cancelPath = '${temp.path}/cancel.flag';
    _cancelPath = cancelPath;
    final total = pageIndexes.length;
    Rect? infiniteRegion;

    PdfExportResult cancelledResult() => PdfExportResult(
      ok: true,
      cancelled: true,
      exportedPages: const [],
      vectorPages: const [],
      fallbackPages: const [],
      warnings: const [],
      outputBytes: 0,
    );

    try {
      for (var i = 0; i < pageIndexes.length; i++) {
        if (_cancelRequested) return cancelledResult();
        final pageIndex = pageIndexes[i];
        final summary = pages[pageIndex];
        final page = repository.getPage(documentId, pageId: summary.id);
        final region = meta.isInfinite ? infiniteContentBounds(page) : null;
        infiniteRegion = region;
        final needsOverlay = pageNeedsOverlay(meta, page);
        if (needsOverlay) {
          final imageIds = <String>{
            for (final layer in page.layers)
              if (layer.visible && layer.opacity > 0.01)
                for (final element in layer.elements)
                  if (element is ImageElement && element.assetId.isNotEmpty)
                    element.assetId,
          };
          final images = await assetCache.loadMany(imageIds);
          if (_cancelRequested) return cancelledResult();
          final includeBackground = !(meta.isBook && !page.isNotePage);
          final png = await renderPageOverlayPng(
            document: meta,
            page: page,
            images: images,
            region: region,
            includeBackground: includeBackground,
            dpi: 300,
          );
          if (_cancelRequested) return cancelledResult();
          await File('$overlayDir/overlay-$pageIndex.png').writeAsBytes(png, flush: true);
        }
        progress.value = PdfExportProgress(
          phase: 'preparing',
          completed: i + 1,
          total: total,
          pageNumber: pageIndex + 1,
        );
      }
      if (_cancelRequested) return cancelledResult();

      progress.value = PdfExportProgress(
        phase: 'exporting',
        completed: 0,
        total: total,
      );
      _progressPoll = Timer.periodic(const Duration(milliseconds: 150), (_) async {
        try {
          final file = File(progressPath);
          if (!await file.exists()) return;
          final text = await file.readAsString();
          if (text.isEmpty) return;
          final decoded = jsonDecode(text);
          if (decoded is Map) {
            final parsed = PdfExportProgress.fromJson(decoded.cast<String, dynamic>());
            if (!_cancelRequested || parsed.phase == 'cancelled') {
              progress.value = parsed;
            }
          }
        } catch (_) {
          // Progress files are replaced atomically; retry on the next tick.
        }
      });

      final regionArg = meta.isInfinite && infiniteRegion != null
          ? {
              'x': infiniteRegion.left,
              'y': infiniteRegion.top,
              'width': infiniteRegion.width,
              'height': infiniteRegion.height,
            }
          : null;
      final result = await repository.exportPdf(
        documentId: documentId,
        targetPath: targetPath,
        pageIndexes: pageIndexes,
        overlayDir: overlayDir,
        progressPath: progressPath,
        cancelPath: cancelPath,
        overwrite: overwrite,
        region: regionArg,
      );
      if (!result.cancelled) {
        progress.value = PdfExportProgress(
          phase: 'done',
          completed: total,
          total: total,
        );
      }
      return result;
    } finally {
      _progressPoll?.cancel();
      _progressPoll = null;
      progress.value = PdfExportProgress(
        phase: _cancelRequested ? 'cancelled' : progress.value.phase,
        completed: progress.value.completed,
        total: progress.value.total,
      );
      try {
        await temp.delete(recursive: true);
      } catch (_) {
        // OS temp cleanup is best effort.
      }
    }
  }

  void dispose() {
    _progressPoll?.cancel();
    progress.dispose();
  }
}
