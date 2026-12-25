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
///
/// UI contract: while [isRunning] is true the host must prevent dismissing
/// the progress dialog (e.g. `PopScope(canPop: false)`) and block starting a
/// second export or editing the document. [run] rejects concurrent calls.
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
    this.preserveTextLayer = false,
    this.studyTapeMode = StudyTapeExportMode.covered,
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
  final bool preserveTextLayer;
  final StudyTapeExportMode studyTapeMode;
  final AssetImageCache assetCache;
  final ValueNotifier<PdfExportProgress> progress;

  bool _cancelRequested = false;
  bool _running = false;
  bool _finished = false;
  bool _disposed = false;
  String? _cancelPath;
  Timer? _progressPoll;

  bool get cancelRequested => _cancelRequested;
  bool get isRunning => _running;
  bool get isFinished => _finished;
  bool get isDisposed => _disposed;

  Future<void> requestCancel() async {
    if (_disposed || _finished || _cancelRequested) return;
    _cancelRequested = true;
    _setProgress(
      PdfExportProgress(
        phase: 'cancelling',
        completed: progress.value.completed,
        total: progress.value.total,
        pageNumber: progress.value.pageNumber,
      ),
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

  void _setProgress(PdfExportProgress value) {
    if (_disposed) return;
    progress.value = value;
  }

  Future<PdfExportResult> run() async {
    if (_disposed) {
      throw StateError('PdfExportJob has been disposed.');
    }
    if (_running) {
      throw StateError('PdfExportJob is already running.');
    }
    _running = true;
    _finished = false;
    Directory? temp;
    var resultCancelled = false;
    PdfExportResult cancelledResult() {
      resultCancelled = true;
      return PdfExportResult(
        ok: true,
        cancelled: true,
        exportedPages: const [],
        vectorPages: const [],
        fallbackPages: const [],
        warnings: const [],
        outputBytes: 0,
      );
    }

    try {
      temp = await Directory.systemTemp.createTemp('meowo-pdf-export-');
      final overlayDir = temp.path;
      final progressPath = '${temp.path}/progress.json';
      final cancelPath = '${temp.path}/cancel.flag';
      _cancelPath = cancelPath;
      final total = pageIndexes.length;
      Rect? infiniteRegion;
      final regionsByPage = <String, Map<String, dynamic>>{};

      for (var i = 0; i < pageIndexes.length; i++) {
        if (_cancelRequested) return cancelledResult();
        final pageIndex = pageIndexes[i];
        final summary = pages[pageIndex];
        final page = await repository.getPageAsync(
          documentId,
          pageId: summary.id,
        );
        if (_cancelRequested) return cancelledResult();
        final region = meta.isInfinite ? infiniteContentBounds(page) : null;
        infiniteRegion = region;
        if (meta.isInfinite && region != null) {
          regionsByPage['$pageIndex'] = {
            'x': region.left,
            'y': region.top,
            'width': region.width,
            'height': region.height,
          };
        }
        final needsOverlay = pageNeedsOverlay(meta, page);
        if (needsOverlay) {
          final imageIds = <String>{
            for (final layer in page.layers)
              if (layer.visible && layer.opacity > 0.01)
                for (final element in layer.elements)
                  if (element is ImageElement && element.assetId.isNotEmpty)
                    element.assetId,
          };
          final lease = await assetCache.loadManyLease(imageIds);
          try {
            final images = lease.images;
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
          } finally {
            lease.release();
          }
        }
        _setProgress(
          PdfExportProgress(
            phase: 'preparing',
            completed: i + 1,
            total: total,
            pageNumber: pageIndex + 1,
          ),
        );
      }
      if (_cancelRequested) return cancelledResult();

      _setProgress(
        PdfExportProgress(
          phase: 'exporting',
          completed: 0,
          total: total,
        ),
      );
      _progressPoll = Timer.periodic(const Duration(milliseconds: 150), (_) async {
        if (_disposed || _finished) return;
        try {
          final file = File(progressPath);
          if (!await file.exists()) return;
          if (_disposed || _finished) return;
          final text = await file.readAsString();
          if (text.isEmpty || _disposed || _finished) return;
          final decoded = jsonDecode(text);
          if (_disposed || _finished) return;
          if (decoded is Map) {
            final parsed = PdfExportProgress.fromJson(decoded.cast<String, dynamic>());
            if (!_cancelRequested || parsed.phase == 'cancelled') {
              _setProgress(parsed);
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
        preserveTextLayer: preserveTextLayer,
        studyTapeMode: studyTapeMode,
        region: regionArg,
        regionsByPage: regionsByPage.isEmpty ? null : regionsByPage,
      );
      if (result.cancelled) {
        resultCancelled = true;
      } else {
        _setProgress(
          PdfExportProgress(
            phase: 'done',
            completed: total,
            total: total,
          ),
        );
      }
      return result;
    } finally {
      _finished = true;
      _running = false;
      _progressPoll?.cancel();
      _progressPoll = null;
      _cancelPath = null;
      if (!_disposed) {
        final current = progress.value;
        progress.value = PdfExportProgress(
          phase: resultCancelled ? 'cancelled' : current.phase,
          completed: current.completed,
          total: current.total,
        );
      }
      if (temp != null) {
        try {
          await temp.delete(recursive: true);
        } catch (_) {
          // OS temp cleanup is best effort.
        }
      }
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _running = false;
    _progressPoll?.cancel();
    _progressPoll = null;
    progress.dispose();
  }
}
