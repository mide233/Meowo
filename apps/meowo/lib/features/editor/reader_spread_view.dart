import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models.dart';
import 'book_raster.dart';
import 'book_vector.dart';
import 'editor_controller.dart';
import 'page_painter.dart';

/// Minimum logical width (dp) required to render two book pages side-by-side.
/// Narrower viewports automatically fall back to single-page [CanvasView]
/// without altering the user's saved [ReaderLayout.spread] preference.
const double kReaderSpreadMinWidth = 840.0;

/// Computes the `(left, right)` zero-based document page indices for a 2-page
/// book spread containing [pageIndex].
///
/// When [coverSolo] is true and `pageCount > 1`, page `0` renders alone as a
/// centered cover `(left: null, right: 0)`, and interior pages pair as
/// `(1, 2)`, `(3, 4)`, …
({int? left, int? right}) spreadPagesFor(
  int pageIndex,
  int pageCount, {
  bool coverSolo = true,
}) {
  if (pageCount <= 0) return (left: null, right: null);
  final clamped = pageIndex.clamp(0, pageCount - 1);
  if (pageCount == 1) return (left: null, right: 0);
  if (coverSolo) {
    if (clamped == 0) return (left: null, right: 0);
    final left = clamped.isOdd ? clamped : clamped - 1;
    final right = left + 1 < pageCount ? left + 1 : null;
    return (left: left, right: right);
  }
  final left = clamped.isEven ? clamped : clamped - 1;
  final right = left + 1 < pageCount ? left + 1 : null;
  return (left: left, right: right);
}

/// Target document page index when advancing forward by one spread.
int? nextSpreadPageIndex(
  int pageIndex,
  int pageCount, {
  bool coverSolo = true,
}) {
  if (pageCount <= 1) return null;
  final pair = spreadPagesFor(pageIndex, pageCount, coverSolo: coverSolo);
  final furthest = pair.right ?? pair.left ?? pageIndex;
  final next = furthest + 1;
  return next < pageCount ? next : null;
}

/// Target document page index when stepping backward by one spread.
int? previousSpreadPageIndex(
  int pageIndex,
  int pageCount, {
  bool coverSolo = true,
}) {
  if (pageCount <= 1) return null;
  final pair = spreadPagesFor(pageIndex, pageCount, coverSolo: coverSolo);
  final earliest = pair.left ?? pair.right ?? pageIndex;
  if (earliest <= 0) return null;
  final prev = earliest - 1;
  final prevPair = spreadPagesFor(prev, pageCount, coverSolo: coverSolo);
  return prevPair.left ?? prevPair.right ?? prev;
}

/// Adaptive 2-page book spread reader for tablets and wide desktop displays.
///
/// Renders paired pages side-by-side with a subtle center book-spine crease,
/// pinch-to-zoom, swipe & edge-tap 2-page turns, keyboard navigation, and
/// interactive Study Tape tap-to-peel on either side.
class ReaderSpreadView extends StatefulWidget {
  const ReaderSpreadView({
    super.key,
    required this.controller,
    required this.onReaderChromeToggle,
    this.coverSolo = true,
    this.onSaveFailure,
  });

  final EditorController controller;
  final VoidCallback onReaderChromeToggle;
  final bool coverSolo;
  final VoidCallback? onSaveFailure;

  @override
  State<ReaderSpreadView> createState() => ReaderSpreadViewState();
}

class ReaderSpreadViewState extends State<ReaderSpreadView> {
  final TransformationController _transform = TransformationController();
  // Keyed by immutable pageId so page inserts/deletes/reorders never render a
  // stale or wrong page in a spread slot.
  final Map<String, PageModel> _loadedById = <String, PageModel>{};
  final Set<String> _loadingIds = <String>{};
  int _lastSpreadLeft = -1;
  int _lastSpreadRight = -1;
  double _zoom = 1.0;
  bool _isZoomed = false;

  EditorController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    controller.addListener(_onControllerChanged);
    _transform.addListener(_onTransformChanged);
    _syncCurrentSpread();
  }

  @override
  void didUpdateWidget(covariant ReaderSpreadView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.controller, widget.controller)) {
      oldWidget.controller.removeListener(_onControllerChanged);
      _loadedById.clear();
      _loadingIds.clear();
      widget.controller.addListener(_onControllerChanged);
      resetZoom();
      _syncCurrentSpread();
    } else if (oldWidget.coverSolo != widget.coverSolo) {
      _syncCurrentSpread();
    }
  }

  @override
  void dispose() {
    controller.removeListener(_onControllerChanged);
    _transform.removeListener(_onTransformChanged);
    _transform.dispose();
    super.dispose();
  }

  void _onTransformChanged() {
    final s = _transform.value.getMaxScaleOnAxis();
    if ((s - _zoom).abs() > 0.01) {
      _zoom = s;
    }
    final nextZoomed = s > 1.05;
    if (nextZoomed != _isZoomed && mounted) {
      setState(() => _isZoomed = nextZoomed);
    }
  }

  void resetZoom() {
    _transform.value = Matrix4.identity();
    _zoom = 1.0;
    if (_isZoomed && mounted) {
      setState(() => _isZoomed = false);
    } else {
      _isZoomed = false;
    }
  }

  void zoomBy(double factor) {
    final next = (_zoom * factor).clamp(1.0, 4.0);
    _transform.value = Matrix4.diagonal3Values(next, next, 1.0);
    _zoom = next;
    final nextZoomed = next > 1.05;
    if (nextZoomed != _isZoomed && mounted) {
      setState(() => _isZoomed = nextZoomed);
    }
  }

  void stepNext() {
    final next = nextSpreadPageIndex(
      controller.pageIndex,
      controller.pages.length,
      coverSolo: widget.coverSolo,
    );
    if (next != null) unawaited(_goTo(next));
  }

  void stepPrev() {
    final prev = previousSpreadPageIndex(
      controller.pageIndex,
      controller.pages.length,
      coverSolo: widget.coverSolo,
    );
    if (prev != null) unawaited(_goTo(prev));
  }

  void _onControllerChanged() {
    if (!mounted || controller.isDisposed) return;
    _syncCurrentSpread();
    setState(() {});
  }

  void _syncCurrentSpread() {
    if (controller.isDisposed) return;
    final pair = spreadPagesFor(
      controller.pageIndex,
      controller.pages.length,
      coverSolo: widget.coverSolo,
    );
    final left = pair.left ?? -1;
    final right = pair.right ?? -1;
    if (left != _lastSpreadLeft || right != _lastSpreadRight) {
      _lastSpreadLeft = left;
      _lastSpreadRight = right;
      resetZoom();
    }
    final keepIds = <String>{};
    final visibleModels = <PageModel>[];
    for (final idx in [pair.left, pair.right]) {
      if (idx == null || idx < 0 || idx >= controller.pages.length) continue;
      final summary = controller.pages[idx];
      keepIds.add(summary.id);
      _ensurePageLoaded(summary);
      final model = _loadedById[summary.id];
      if (model != null) visibleModels.add(model);
    }
    // Prefetch next spread's pages in the background without evicting them.
    final nextIdx = nextSpreadPageIndex(
      controller.pageIndex,
      controller.pages.length,
      coverSolo: widget.coverSolo,
    );
    if (nextIdx != null) {
      final nextPair = spreadPagesFor(
        nextIdx,
        controller.pages.length,
        coverSolo: widget.coverSolo,
      );
      for (final idx in [nextPair.left, nextPair.right]) {
        if (idx == null || idx < 0 || idx >= controller.pages.length) continue;
        final summary = controller.pages[idx];
        keepIds.add(summary.id);
        _ensurePageLoaded(summary);
      }
    }
    if (visibleModels.isNotEmpty) {
      controller.retainSpreadPages(visibleModels);
    }
    if (_loadedById.length > 8) {
      _loadedById.removeWhere((id, _) => !keepIds.contains(id));
    }
  }

  void _ensurePageLoaded(PageSummary summary) {
    if (controller.page?.id == summary.id && controller.page != null) {
      _loadedById[summary.id] = controller.page!;
      return;
    }
    if (_loadedById.containsKey(summary.id)) return;
    if (_loadingIds.contains(summary.id)) return;
    _loadingIds.add(summary.id);
    final pageId = summary.id;
    unawaited(
      Future<PageModel>(
            () => controller.repository.getPage(
              controller.documentId,
              pageId: pageId,
            ),
          )
          .then((model) {
            _loadingIds.remove(pageId);
            if (!mounted || controller.isDisposed) return;
            _loadedById[pageId] = model;
            _syncCurrentSpread();
            setState(() {});
          })
          .catchError((_) {
            _loadingIds.remove(pageId);
          }),
    );
  }

  Future<void> _goTo(int? targetIndex) async {
    if (targetIndex == null || controller.isDisposed) return;
    final ok = await controller.jumpToPage(targetIndex);
    if (!mounted) return;
    if (!ok && controller.saveStatus == SaveStatus.failed) {
      widget.onSaveFailure?.call();
    }
  }

  Map<String, ui.Image> _resolveImages(PageModel page) {
    final out = <String, ui.Image>{};
    if (page.sourceAssetId != null) {
      final img = controller.assetCache.peek(page.sourceAssetId!);
      if (img != null) out[page.sourceAssetId!] = img;
    }
    for (final layer in page.layers) {
      if (!layer.visible) continue;
      for (final el in layer.elements) {
        if (el is ImageElement && el.assetId.isNotEmpty) {
          final img = controller.assetCache.peek(el.assetId);
          if (img != null) out[el.assetId] = img;
        }
      }
    }
    return out;
  }

  Widget _buildSpreadPage(
    BuildContext context,
    int pageIndex,
    Size slotSize, {
    required bool isLeftSide,
    required bool hasNeighbor,
  }) {
    final summary = controller.pages[pageIndex];
    final page = controller.page?.id == summary.id
        ? controller.page
        : _loadedById[summary.id];
    final scheme = Theme.of(context).colorScheme;
    if (page == null) {
      return SizedBox(
        width: slotSize.width,
        height: slotSize.height,
        child: Center(
          child: SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: scheme.primary.withValues(alpha: 0.6),
            ),
          ),
        ),
      );
    }
    final pageSize = page.expandedSize;
    final scale = math.min(
      slotSize.width / pageSize.width,
      slotSize.height / pageSize.height,
    );
    final renderW = pageSize.width * scale;
    final renderH = pageSize.height * scale;
    final BookRasterPage? raster =
        (controller.meta.isBook && !page.isNotePage)
        ? controller.readerRasterForPage(page.id)
        : null;
    final BookVectorPage? vector =
        (controller.meta.isBook && !page.isNotePage)
        ? controller.readerVectorForPage(page.id)
        : null;
    final revealedSnapshot = Set<String>.of(controller.revealedTapeIds);

    return GestureDetector(
      key: ValueKey('spread-page-$pageIndex'),
      behavior: HitTestBehavior.opaque,
      onTapUp: (details) {
        final local = details.localPosition;
        final pagePoint = Offset(
          local.dx / scale - page.margins.left,
          local.dy / scale - page.margins.top,
        );
        if (controller.tryToggleTapeAt(pagePoint, targetPage: page)) {
          unawaited(HapticFeedback.selectionClick());
          return;
        }
        if (!_isZoomed) {
          final relX = local.dx / renderW;
          if (isLeftSide && relX < 0.30) {
            stepPrev();
            return;
          }
          if (!isLeftSide && relX > 0.70) {
            stepNext();
            return;
          }
          if (!hasNeighbor) {
            if (relX < 0.22) {
              stepPrev();
              return;
            }
            if (relX > 0.78) {
              stepNext();
              return;
            }
          }
        }
        widget.onReaderChromeToggle();
      },
      child: Container(
        width: renderW,
        height: renderH,
        decoration: BoxDecoration(
          color: controller.readingTheme.pageBackdropColor,
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.14),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(
              size: Size(renderW, renderH),
              painter: _SpreadPagePainter(
                document: controller.meta,
                page: page,
                scale: scale,
                images: _resolveImages(page),
                raster: raster,
                vector: vector,
                readingTheme: controller.readingTheme,
                paperTone: controller.paperTone,
                revealedTapeIds: revealedSnapshot,
              ),
            ),
            if (hasNeighbor)
              Positioned(
                top: 0,
                bottom: 0,
                left: isLeftSide ? null : 0,
                right: isLeftSide ? 0 : null,
                width: 14,
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: isLeftSide
                            ? Alignment.centerLeft
                            : Alignment.centerRight,
                        end: isLeftSide
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        colors: [
                          Colors.transparent,
                          Colors.black.withValues(alpha: 0.10),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final pair = spreadPagesFor(
      controller.pageIndex,
      controller.pages.length,
      coverSolo: widget.coverSolo,
    );
    final hasBoth = pair.left != null && pair.right != null;

    return LayoutBuilder(
      builder: (context, constraints) {
        const padH = 24.0;
        const padV = 18.0;
        final availW = math.max(200.0, constraints.maxWidth - padH * 2);
        final availH = math.max(200.0, constraints.maxHeight - padV * 2);
        final slotW = hasBoth ? (availW - 2.0) * 0.5 : math.min(availW, availH * 0.82);
        final slotSize = Size(slotW, availH);

        return GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragEnd: !_isZoomed
              ? (details) {
                  final vx = details.primaryVelocity ?? 0.0;
                  if (vx < -280) {
                    stepNext();
                  } else if (vx > 280) {
                    stepPrev();
                  }
                }
              : null,
          child: InteractiveViewer(
            key: const ValueKey('reader-spread-viewer'),
            transformationController: _transform,
            panEnabled: _isZoomed,
            minScale: 1.0,
            maxScale: 4.0,
            boundaryMargin: _isZoomed ? const EdgeInsets.all(48) : EdgeInsets.zero,
            child: Center(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: padH,
                  vertical: padV,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    if (pair.left != null)
                      _buildSpreadPage(
                        context,
                        pair.left!,
                        slotSize,
                        isLeftSide: true,
                        hasNeighbor: hasBoth,
                      ),
                    if (hasBoth)
                      Container(
                        width: 1.0,
                        height: slotSize.height * 0.94,
                        color: Colors.black.withValues(alpha: 0.14),
                      ),
                    if (pair.right != null)
                      _buildSpreadPage(
                        context,
                        pair.right!,
                        slotSize,
                        isLeftSide: false,
                        hasNeighbor: hasBoth,
                      ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SpreadPagePainter extends CustomPainter {
  _SpreadPagePainter({
    required this.document,
    required this.page,
    required this.scale,
    required this.images,
    required this.raster,
    required this.vector,
    required this.readingTheme,
    required this.paperTone,
    required this.revealedTapeIds,
  });

  final DocumentMeta document;
  final PageModel page;
  final double scale;
  final Map<String, ui.Image> images;
  final BookRasterPage? raster;
  final BookVectorPage? vector;
  final ReadingTheme readingTheme;
  final PaperTone paperTone;
  final Set<String> revealedTapeIds;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(scale);
    paintPagedContent(
      canvas,
      document: document,
      page: page,
      images: images,
      raster: raster,
      vector: vector,
      paintBackground: true,
      paintStrokes: true,
      readingTheme: readingTheme,
      paperTone: paperTone,
      revealedTapeIds: revealedTapeIds,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SpreadPagePainter old) =>
      old.page != page ||
      old.scale != scale ||
      old.raster != raster ||
      old.vector != vector ||
      old.readingTheme != readingTheme ||
      old.paperTone != paperTone ||
      !setEquals(old.revealedTapeIds, revealedTapeIds) ||
      !mapEquals(old.images, images);
}
