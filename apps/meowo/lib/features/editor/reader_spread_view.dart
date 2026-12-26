import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/models.dart';
import '../../l10n/error_text.dart';
import '../../l10n/l10n.dart';
import '../../ui/motion.dart';
import 'book_raster.dart';
import 'asset_cache.dart';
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

class ReaderSpreadViewState extends State<ReaderSpreadView>
    with TickerProviderStateMixin {
  final TransformationController _transform = TransformationController();
  late final AnimationController _zoomAnimController;
  Animation<Matrix4>? _zoomAnimation;
  // Keyed by immutable pageId so page inserts/deletes/reorders never render a
  // stale or wrong page in a spread slot.
  final Map<String, PageModel> _loadedById = <String, PageModel>{};
  final Set<String> _loadingIds = <String>{};
  final Map<String, Object> _loadErrors = <String, Object>{};
  final Map<String, ({_SpreadSceneKey key, ui.Picture picture})> _pictureCache =
      <String, ({_SpreadSceneKey key, ui.Picture picture})>{};
  final Map<String, BookRasterTile> _zoomTiles = <String, BookRasterTile>{};
  final Map<String, double> _slotScaleByPageId = <String, double>{};
  Timer? _zoomTileTimer;
  int _zoomTileGeneration = 0;
  double _devicePixelRatio = 1.0;
  int _lastSpreadLeft = -1;
  int _lastSpreadRight = -1;
  double _zoom = 1.0;
  bool _isZoomed = false;
  int _spreadTurnDirection = 0;
  final Set<int> _activePointers = <int>{};
  int? _swipePointer;
  Offset _swipeStart = Offset.zero;
  Offset _swipeLast = Offset.zero;
  DateTime? _swipeStartTime;
  bool _swipeHorizontalLocked = false;
  double _swipeDragDx = 0.0;

  EditorController get controller => widget.controller;

  @override
  void initState() {
    super.initState();
    _zoomAnimController = AnimationController(
      vsync: this,
      duration: MeowoMotion.enterMedium,
    )..addListener(_onZoomAnimTick);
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
      _loadErrors.clear();
      _disposeAllPictures();
      _clearZoomTiles();
      widget.controller.addListener(_onControllerChanged);
      resetZoom();
      _syncCurrentSpread();
    } else if (oldWidget.coverSolo != widget.coverSolo) {
      _syncCurrentSpread();
    }
  }

  final List<ui.Picture> _retiredPictures = <ui.Picture>[];
  final List<BookRasterTile> _retiredZoomTiles = <BookRasterTile>[];
  bool _spreadDisposeScheduled = false;

  void _scheduleRetiredFlush() {
    if (_spreadDisposeScheduled) return;
    _spreadDisposeScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _spreadDisposeScheduled = false;
      _flushRetiredResources();
    });
  }

  void _retirePicture(ui.Picture? picture, {bool immediate = false}) {
    if (picture == null) return;
    if (immediate) {
      picture.dispose();
      return;
    }
    _retiredPictures.add(picture);
    _scheduleRetiredFlush();
  }

  void _retireZoomTile(BookRasterTile? tile, {bool immediate = false}) {
    if (tile == null || tile.isDisposed) return;
    if (immediate) {
      tile.dispose();
      return;
    }
    _retiredZoomTiles.add(tile);
    _scheduleRetiredFlush();
  }

  void _flushRetiredResources() {
    for (final p in _retiredPictures) {
      p.dispose();
    }
    _retiredPictures.clear();
    for (final tile in _retiredZoomTiles) {
      tile.dispose();
    }
    _retiredZoomTiles.clear();
  }

  @override
  void dispose() {
    _zoomAnimController.removeListener(_onZoomAnimTick);
    _zoomAnimController.dispose();
    controller.removeListener(_onControllerChanged);
    _transform.removeListener(_onTransformChanged);
    _transform.dispose();
    _disposeAllPictures(immediate: true);
    _clearZoomTiles(immediate: true);
    _flushRetiredResources();
    super.dispose();
  }

  void _onZoomAnimTick() {
    final anim = _zoomAnimation;
    if (anim != null) {
      _transform.value = anim.value;
    }
  }

  void _animateTransformTo(Matrix4 target, {bool animate = true}) {
    _zoomAnimController.stop();
    if (!animate || !mounted || MeowoMotion.reduce(context)) {
      _zoomAnimation = null;
      _transform.value = target;
      return;
    }
    _zoomAnimation = Matrix4Tween(
      begin: _transform.value.clone(),
      end: target,
    ).animate(
      CurvedAnimation(
        parent: _zoomAnimController,
        curve: MeowoMotion.standard,
      ),
    );
    _zoomAnimController.forward(from: 0.0);
  }

  void _disposeAllPictures({bool immediate = false}) {
    for (final entry in _pictureCache.values) {
      _retirePicture(entry.picture, immediate: immediate);
    }
    _pictureCache.clear();
  }

  void _evictPicturesNotIn(Set<String> keepIds) {
    final toRemove = <String>[
      for (final id in _pictureCache.keys)
        if (!keepIds.contains(id)) id,
    ];
    for (final id in toRemove) {
      _retirePicture(_pictureCache.remove(id)?.picture);
    }
  }

  void _clearZoomTiles({bool notify = false, bool immediate = false}) {
    _zoomTileTimer?.cancel();
    _zoomTileTimer = null;
    _zoomTileGeneration++;
    final had = _zoomTiles.isNotEmpty;
    for (final tile in _zoomTiles.values) {
      _retireZoomTile(tile, immediate: immediate);
    }
    _zoomTiles.clear();
    if (notify && had && mounted) {
      setState(() {});
    }
  }

  void _scheduleSettledZoomTiles() {
    _zoomTileTimer?.cancel();
    if (_zoom <= 1.2) {
      _clearZoomTiles(notify: true);
      return;
    }
    if (!controller.meta.isBook ||
        !controller.repository.supportsNativeRgbaRender ||
        (controller.meta.book?.encrypted ?? false)) {
      return;
    }
    final generation = ++_zoomTileGeneration;
    _zoomTileTimer = Timer(const Duration(milliseconds: 180), () {
      _zoomTileTimer = null;
      if (!mounted || controller.isDisposed || generation != _zoomTileGeneration) {
        return;
      }
      unawaited(_upgradeZoomTiles(generation));
    });
  }

  Future<void> _upgradeZoomTiles(int generation) async {
    final book = controller.meta.book;
    if (book == null || book.encrypted) return;
    final pair = spreadPagesFor(
      controller.pageIndex,
      controller.pages.length,
      coverSolo: widget.coverSolo,
    );
    final targetIndices = <int>[
      if (pair.left != null) pair.left!,
      if (pair.right != null) pair.right!,
    ];
    for (final idx in targetIndices) {
      if (!mounted ||
          controller.isDisposed ||
          generation != _zoomTileGeneration ||
          idx < 0 ||
          idx >= controller.pages.length) {
        return;
      }
      final summary = controller.pages[idx];
      final sourceIndex = summary.sourceIndex;
      if (summary.isNotePage ||
          sourceIndex == null ||
          sourceIndex < 0 ||
          sourceIndex >= book.pageCount ||
          summary.width <= 0 ||
          summary.height <= 0) {
        continue;
      }
      final slotScale = _slotScaleByPageId[summary.id];
      if (slotScale == null || !slotScale.isFinite || slotScale <= 0) continue;
      final base = controller.readerRasterForPage(summary.id);
      final baseScale = base?.scale ?? 1.5;
      var targetScale = (slotScale * _zoom * _devicePixelRatio)
          .clamp(baseScale, 6.0)
          .toDouble();
      final maxDim = math.max(summary.width, summary.height);
      if (maxDim * targetScale > 2048.0) {
        targetScale = (2048.0 / maxDim).clamp(baseScale, 6.0).toDouble();
      }
      if (targetScale <= baseScale * 1.15) continue;
      final existing = _zoomTiles[summary.id];
      if (existing != null &&
          !existing.isDisposed &&
          (existing.scale - targetScale).abs() < 0.15) {
        continue;
      }
      BookRasterTile? tile;
      try {
        final rendered = await controller.repository.renderBookPageRgba(
          controller.documentId,
          sourceIndex,
          scale: targetScale,
        );
        if (rendered == null) continue;
        if (!mounted ||
            controller.isDisposed ||
            generation != _zoomTileGeneration) {
          return;
        }
        final image = await decodeRgbaImage(
          rendered.pixels,
          rendered.width,
          rendered.height,
        );
        if (!mounted ||
            controller.isDisposed ||
            generation != _zoomTileGeneration) {
          image.dispose();
          return;
        }
        tile = BookRasterTile(
          pageId: summary.id,
          image: image,
          pageRect: Rect.fromLTWH(0, 0, summary.width, summary.height),
          scale: targetScale,
        );
      } catch (_) {
        continue;
      }
      final builtTile = tile;
      _retireZoomTile(_zoomTiles.remove(summary.id));
      _zoomTiles[summary.id] = builtTile;
      setState(() {});
    }
  }

  ui.Picture _pictureFor(
    PageModel page,
    Map<String, ui.Image> images,
    BookRasterPage? raster,
    BookRasterTile? rasterTile,
    Set<String> revealedTapeIds,
  ) {
    final imageTokens = images.isEmpty
        ? const <String>[]
        : (<String>[
            for (final entry in images.entries)
              '${entry.key}:${identityHashCode(entry.value)}',
          ]..sort());
    final revealedSig = Object.hashAllUnordered(revealedTapeIds);
    final key = _SpreadSceneKey(
      kind: controller.meta.kind,
      paper: controller.meta.paper,
      brushes: controller.meta.brushes,
      page: page,
      raster: raster,
      rasterTile: rasterTile,
      imageTokens: imageTokens,
      readingTheme: controller.readingTheme,
      paperTone: controller.paperTone,
      revealedSig: revealedSig,
      revealedCount: revealedTapeIds.length,
    );
    final cached = _pictureCache[page.id];
    if (cached != null && cached.key == key) {
      return cached.picture;
    }
    _retirePicture(cached?.picture);
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    paintPagedContent(
      canvas,
      document: controller.meta,
      page: page,
      images: images,
      raster: raster,
      rasterTile: rasterTile,
      paintBackground: true,
      paintStrokes: true,
      readingTheme: controller.readingTheme,
      paperTone: controller.paperTone,
      revealedTapeIds: revealedTapeIds,
    );
    final recorded = recorder.endRecording();
    _pictureCache[page.id] = (key: key, picture: recorded);
    return recorded;
  }

  void _onTransformChanged() {
    final s = _transform.value.getMaxScaleOnAxis();
    if ((s - _zoom).abs() > 0.01) {
      _zoom = s;
      _scheduleSettledZoomTiles();
    }
    final nextZoomed = s > 1.05;
    if (nextZoomed != _isZoomed && mounted) {
      setState(() => _isZoomed = nextZoomed);
    }
  }

  void resetZoom({bool animate = false}) {
    _animateTransformTo(Matrix4.identity(), animate: animate);
    _zoom = 1.0;
    _clearZoomTiles();
    if (_isZoomed && mounted) {
      setState(() => _isZoomed = false);
    } else {
      _isZoomed = false;
    }
  }

  void zoomBy(double factor) {
    final prev = _zoom;
    final next = (prev * factor).clamp(1.0, 4.0);
    if ((next - prev).abs() < 1e-4) return;
    if (next <= 1.001) {
      resetZoom(animate: true);
      return;
    }
    final size = context.size;
    Matrix4 target;
    if (size != null && !size.isEmpty) {
      final center = Offset(size.width * 0.5, size.height * 0.5);
      final cur = _transform.value;
      final tx = cur.storage[12];
      final ty = cur.storage[13];
      final scaleRatio = next / math.max(prev, 1e-4);
      final nextTx = center.dx - (center.dx - tx) * scaleRatio;
      final nextTy = center.dy - (center.dy - ty) * scaleRatio;
      final minTx = size.width * (1.0 - next);
      final minTy = size.height * (1.0 - next);
      target = Matrix4.identity()
        ..translateByDouble(
          nextTx.clamp(minTx, 0.0).toDouble(),
          nextTy.clamp(minTy, 0.0).toDouble(),
          0.0,
          1.0,
        )
        ..scaleByDouble(next, next, 1.0, 1.0);
    } else {
      target = Matrix4.diagonal3Values(next, next, 1.0);
    }
    _animateTransformTo(target, animate: true);
    _zoom = next;
    _scheduleSettledZoomTiles();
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
    if (next != null) {
      _spreadTurnDirection = 1;
      unawaited(_goTo(next));
    }
  }

  void stepPrev() {
    final prev = previousSpreadPageIndex(
      controller.pageIndex,
      controller.pages.length,
      coverSolo: widget.coverSolo,
    );
    if (prev != null) {
      _spreadTurnDirection = -1;
      unawaited(_goTo(prev));
    }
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
      final prevAnchor = _lastSpreadLeft >= 0 ? _lastSpreadLeft : _lastSpreadRight;
      final nextAnchor = left >= 0 ? left : right;
      if (prevAnchor >= 0 && nextAnchor >= 0 && prevAnchor != nextAnchor) {
        _spreadTurnDirection = nextAnchor > prevAnchor ? 1 : -1;
      }
      _lastSpreadLeft = left;
      _lastSpreadRight = right;
      _swipeDragDx = 0.0;
      resetZoom();
    }
    final activeIds = <String>{};
    final keepIds = <String>{};
    final visibleModels = <PageModel>[];
    for (final idx in [pair.left, pair.right]) {
      if (idx == null || idx < 0 || idx >= controller.pages.length) continue;
      final summary = controller.pages[idx];
      activeIds.add(summary.id);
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
    _evictPicturesNotIn(activeIds);
    final staleTiles = <String>[
      for (final id in _zoomTiles.keys)
        if (!activeIds.contains(id)) id,
    ];
    for (final id in staleTiles) {
      _retireZoomTile(_zoomTiles.remove(id));
    }
    _loadErrors.removeWhere((id, _) => !keepIds.contains(id));
    if (_loadedById.length > 8) {
      _loadedById.removeWhere((id, _) => !keepIds.contains(id));
    }
  }

  void _ensurePageLoaded(PageSummary summary) {
    if (controller.page?.id == summary.id && controller.page != null) {
      _loadedById[summary.id] = controller.page!;
      _loadErrors.remove(summary.id);
      return;
    }
    final peekIdx = controller.pages.indexWhere((p) => p.id == summary.id);
    if (peekIdx >= 0) {
      final peeked = controller.peekReaderPage(peekIdx);
      if (peeked != null) {
        _loadedById[summary.id] = peeked;
        _loadErrors.remove(summary.id);
        return;
      }
    }
    if (_loadedById.containsKey(summary.id) ||
        _loadingIds.contains(summary.id) ||
        _loadErrors.containsKey(summary.id)) {
      return;
    }
    _loadingIds.add(summary.id);
    final pageId = summary.id;
    final activeController = controller;
    final docId = activeController.documentId;
    unawaited(
      activeController.repository
          .getPageAsync(docId, pageId: pageId)
          .then((model) {
            if (!mounted ||
                !identical(controller, activeController) ||
                activeController.isDisposed) {
              return;
            }
            _loadingIds.remove(pageId);
            _loadErrors.remove(pageId);
            _loadedById[pageId] = model;
            _syncCurrentSpread();
            setState(() {});
          })
          .catchError((Object error) {
            if (!mounted ||
                !identical(controller, activeController) ||
                activeController.isDisposed) {
              return;
            }
            _loadingIds.remove(pageId);
            _loadErrors[pageId] = error;
            setState(() {});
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

  Map<String, ui.Image> _resolveImages(PageModel page) =>
      resolvePageImages(controller.assetCache, page);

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
      final loadError = _loadErrors[summary.id];
      if (loadError != null) {
        return SizedBox(
          width: slotSize.width,
          height: slotSize.height,
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    describeError(context.l10n, loadError),
                    textAlign: TextAlign.center,
                    style: TextStyle(color: scheme.error),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () {
                      setState(() {
                        _loadErrors.remove(summary.id);
                      });
                      _ensurePageLoaded(summary);
                    },
                    child: Text(context.l10n.retry),
                  ),
                ],
              ),
            ),
          ),
        );
      }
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
    _slotScaleByPageId[page.id] = scale;
    final renderW = pageSize.width * scale;
    final renderH = pageSize.height * scale;
    final BookRasterPage? raster =
        (controller.meta.isBook && !page.isNotePage)
        ? controller.readerRasterForPage(page.id)
        : null;
    final BookRasterTile? zoomTile =
        (controller.meta.isBook && !page.isNotePage)
        ? _zoomTiles[page.id]
        : null;
    final revealedSnapshot = Set<String>.of(controller.revealedTapeIds);
    final picture = _pictureFor(
      page,
      _resolveImages(page),
      raster,
      zoomTile,
      revealedSnapshot,
    );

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
      child: RepaintBoundary(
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
                  picture: picture,
                  scale: scale,
                  margins: page.margins,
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
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    _devicePixelRatio = MediaQuery.devicePixelRatioOf(context);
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

        final spreadKey = ValueKey('spread-${pair.left}-${pair.right}');
        final turnDir = _spreadTurnDirection;
        final reduced = MeowoMotion.reduce(context);
        final spreadRow = Row(
          key: spreadKey,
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
        );

        final hasPrev =
            previousSpreadPageIndex(
              controller.pageIndex,
              controller.pages.length,
              coverSolo: widget.coverSolo,
            ) !=
            null;
        final hasNext =
            nextSpreadPageIndex(
              controller.pageIndex,
              controller.pages.length,
              coverSolo: widget.coverSolo,
            ) !=
            null;
        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) {
            if (_zoomAnimController.isAnimating) {
              _zoomAnimController.stop();
              _zoomAnimation = null;
            }
            _activePointers.add(event.pointer);
            if (_activePointers.length > 1 || _isZoomed) {
              _swipePointer = null;
              _swipeHorizontalLocked = false;
              if (_swipeDragDx != 0.0) {
                setState(() => _swipeDragDx = 0.0);
              }
              return;
            }
            _swipePointer = event.pointer;
            _swipeStart = event.localPosition;
            _swipeLast = event.localPosition;
            _swipeStartTime = DateTime.now();
            _swipeHorizontalLocked = false;
          },
          onPointerMove: (event) {
            if (_swipePointer != event.pointer ||
                _isZoomed ||
                _activePointers.length > 1) {
              return;
            }
            _swipeLast = event.localPosition;
            final delta = event.localPosition - _swipeStart;
            if (!_swipeHorizontalLocked) {
              if (delta.dx.abs() > 14.0 &&
                  delta.dx.abs() > delta.dy.abs() * 1.25) {
                _swipeHorizontalLocked = true;
              } else if (delta.dy.abs() > 18.0) {
                _swipePointer = null;
                return;
              }
            }
            if (_swipeHorizontalLocked) {
              final canTurnDir = delta.dx < 0 ? hasNext : hasPrev;
              final factor = canTurnDir ? 0.28 : 0.10;
              final limit = canTurnDir ? 64.0 : 20.0;
              final clamped = (delta.dx * factor).clamp(-limit, limit).toDouble();
              if ((clamped - _swipeDragDx).abs() > 0.5) {
                setState(() => _swipeDragDx = clamped);
              }
            }
          },
          onPointerUp: (event) {
            _activePointers.remove(event.pointer);
            if (_swipePointer != event.pointer) return;
            final delta = _swipeLast - _swipeStart;
            final elapsedMs = _swipeStartTime == null
                ? 1000
                : math.max(
                    1,
                    DateTime.now().difference(_swipeStartTime!).inMilliseconds,
                  );
            final vx = delta.dx * 1000.0 / elapsedMs;
            final wantsTurn =
                !_isZoomed &&
                delta.dx.abs() > delta.dy.abs() * 1.2 &&
                (delta.dx.abs() > 48.0 ||
                    (delta.dx.abs() > 22.0 && vx.abs() > 280.0));
            final canTurn = wantsTurn && (delta.dx < 0 ? hasNext : hasPrev);
            _swipePointer = null;
            _swipeHorizontalLocked = false;
            if (canTurn) {
              if (delta.dx < 0) {
                stepNext();
              } else {
                stepPrev();
              }
            } else if (_swipeDragDx != 0.0) {
              setState(() => _swipeDragDx = 0.0);
            }
          },
          onPointerCancel: (event) {
            _activePointers.remove(event.pointer);
            if (_swipePointer == event.pointer) {
              _swipePointer = null;
              _swipeHorizontalLocked = false;
              if (_swipeDragDx != 0.0) {
                setState(() => _swipeDragDx = 0.0);
              }
            }
          },
          child: InteractiveViewer(
            key: const ValueKey('reader-spread-viewer'),
            transformationController: _transform,
            onInteractionStart: (_) {
              if (_zoomAnimController.isAnimating) {
                _zoomAnimController.stop();
                _zoomAnimation = null;
              }
            },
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
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(end: _swipeDragDx),
                  duration: (_swipePointer != null || reduced)
                      ? Duration.zero
                      : MeowoMotion.exitFast,
                  curve: MeowoMotion.standard,
                  builder: (context, dx, child) =>
                      Transform.translate(offset: Offset(dx, 0), child: child),
                  child: AnimatedSwitcher(
                    duration: reduced ? Duration.zero : MeowoMotion.enterMedium,
                    switchInCurve: MeowoMotion.standard,
                    switchOutCurve: MeowoMotion.exit,
                    transitionBuilder: (child, animation) {
                      if (reduced || turnDir == 0) {
                        return FadeTransition(
                          opacity: animation,
                          child: child,
                        );
                      }
                      final isIncoming = child.key == spreadKey;
                      final slide = Tween<Offset>(
                        begin: Offset(
                          isIncoming ? turnDir * 0.08 : -turnDir * 0.08,
                          0,
                        ),
                        end: Offset.zero,
                      ).animate(animation);
                      return FadeTransition(
                        opacity: animation,
                        child: SlideTransition(
                          position: slide,
                          child: child,
                        ),
                      );
                    },
                    child: spreadRow,
                  ),
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SpreadSceneKey extends PageSceneKey {
  _SpreadSceneKey({
    required super.kind,
    required super.paper,
    required super.brushes,
    required super.page,
    required super.raster,
    required super.rasterTile,
    required super.imageTokens,
    required super.readingTheme,
    required super.paperTone,
    required this.revealedSig,
    required this.revealedCount,
  });

  final int revealedSig;
  final int revealedCount;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! _SpreadSceneKey) return false;
    if (revealedSig != other.revealedSig ||
        revealedCount != other.revealedCount) {
      return false;
    }
    return baseEquals(other);
  }

  @override
  int get hashCode => Object.hash(baseHash, revealedSig, revealedCount);
}

class _SpreadPagePainter extends CustomPainter {
  _SpreadPagePainter({
    required this.picture,
    required this.scale,
    this.margins = PageMargins.zero,
  });

  final ui.Picture picture;
  final double scale;
  final PageMargins margins;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(scale);
    if (!margins.isZero) {
      canvas.translate(margins.left, margins.top);
    }
    canvas.drawPicture(picture);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SpreadPagePainter old) =>
      !identical(old.picture, picture) ||
      old.scale != scale ||
      old.margins != margins;
}
