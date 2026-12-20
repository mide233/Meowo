import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import '../../core/models.dart';
import '../../l10n/l10n.dart';
import 'book_vector.dart';
import 'editor_controller.dart';
import 'page_painter.dart';
import 'reader_text_selection.dart';
import 'reader_ui.dart';

const double kReaderScrollHorizontalMargin = 16.0;
const double kReaderScrollMaxContentWidth = 920.0;
const double kReaderScrollPageGap = 20.0;
const double kReaderScrollTopPadding = 80.0;
const double kReaderScrollBottomPadding = 80.0;
const double kReaderScrollReadingLineFraction = 0.25;

/// Pure, deterministic fit-width vertical layout metrics for the continuous
/// book reader.
///
/// All offsets are content coordinates measured from the top of the scroll
/// view (including [topPadding]); page heights are derived from each summary's
/// aspect ratio. Prefix sums allow O(log n) page/range lookups for 500–2000
/// pages.
class ReaderScrollMetrics {
  ReaderScrollMetrics({
    required List<PageSummary> pages,
    required this.viewport,
    this.horizontalMargin = kReaderScrollHorizontalMargin,
    this.maxContentWidth = kReaderScrollMaxContentWidth,
    this.pageGap = kReaderScrollPageGap,
    this.topPadding = kReaderScrollTopPadding,
    this.bottomPadding = kReaderScrollBottomPadding,
  }) : pages = List.unmodifiable(pages) {
    final count = this.pages.length;
    final safeTop = topPadding.isFinite && topPadding >= 0 ? topPadding : 0.0;
    final safeBottom =
        bottomPadding.isFinite && bottomPadding >= 0 ? bottomPadding : 0.0;
    final safeGap = pageGap.isFinite && pageGap >= 0 ? pageGap : 0.0;
    _effectiveTopPadding = safeTop;
    _effectiveBottomPadding = safeBottom;
    _effectivePageGap = safeGap;
    _effectiveHorizontalMargin =
        horizontalMargin.isFinite && horizontalMargin >= 0
            ? horizontalMargin
            : 0.0;
    _pageHeights = List<double>.filled(count, 0);
    _pageOffsets = List<double>.filled(count, 0);
    var cursor = safeTop;
    for (var i = 0; i < count; i++) {
      final height = _computePageHeight(this.pages[i]);
      _pageHeights[i] = height;
      _pageOffsets[i] = cursor;
      cursor += height + (i == count - 1 ? 0 : safeGap);
    }
    _totalExtent = count == 0 ? safeTop + safeBottom : cursor + safeBottom;
  }

  final List<PageSummary> pages;
  final Size viewport;
  final double horizontalMargin;
  final double maxContentWidth;
  final double pageGap;
  final double topPadding;
  final double bottomPadding;

  late final List<double> _pageHeights;
  late final List<double> _pageOffsets;
  late final double _totalExtent;
  late final double _effectiveTopPadding;
  late final double _effectiveBottomPadding;
  late final double _effectivePageGap;
  late final double _effectiveHorizontalMargin;

  int get pageCount => pages.length;

  double get _safeViewportWidth =>
      viewport.width.isFinite && viewport.width > 0 ? viewport.width : 0.0;

  double get pageWidth {
    final width = _safeViewportWidth;
    final available = math.max(1.0, width - _effectiveHorizontalMargin * 2);
    final maxWidth = maxContentWidth.isFinite && maxContentWidth > 0
        ? maxContentWidth
        : available;
    return math.min(available, math.max(1.0, maxWidth));
  }

  double get pageLeft =>
      math.max(0.0, (_safeViewportWidth - pageWidth) / 2);

  double get totalExtent =>
      _totalExtent.isFinite && _totalExtent > 0 ? _totalExtent : 0.0;

  /// Total extent of all page boxes (including inter-page gaps, excluding the
  /// top/bottom chrome padding).
  double get contentExtent => math.max(
    0.0,
    totalExtent - _effectiveTopPadding - _effectiveBottomPadding,
  );

  double get maxScrollExtent {
    final height = viewport.height.isFinite && viewport.height > 0
        ? viewport.height
        : 0.0;
    final value = totalExtent - height;
    return value.isFinite && value > 0 ? value : 0.0;
  }

  double _computePageHeight(PageSummary summary) {
    final width = summary.width;
    final height = summary.height;
    if (!width.isFinite || !height.isFinite || width <= 0 || height <= 0) {
      return pageWidth * 1.414;
    }
    final ratio = height / width;
    if (!ratio.isFinite || ratio <= 0) return pageWidth * 1.414;
    return pageWidth * ratio.clamp(0.05, 50.0).toDouble();
  }

  double scaleFor(int index) {
    if (index < 0 || index >= pages.length) return 1.0;
    final width = pages[index].width;
    if (!width.isFinite || width <= 0) return 1.0;
    return pageWidth / width;
  }

  double extentFor(int index) {
    if (index < 0 || index >= _pageHeights.length) return 0;
    return _pageHeights[index];
  }

  /// Scroll extent of item [index] in the sliver list (page height plus the
  /// trailing gap for all but the last page).
  double itemExtentFor(int index) {
    if (index < 0 || index >= pages.length) return 0;
    final height = extentFor(index);
    return index == pages.length - 1
        ? height
        : height + _effectivePageGap;
  }

  /// Layout offset of item [index] relative to the start of the sliver list
  /// (excluding top/bottom padding). Index == pageCount returns the end of the
  /// list content.
  double itemOffsetFor(int index) {
    final count = pages.length;
    if (count == 0 || index <= 0) return 0;
    if (index >= count) return contentExtent;
    final offset = _pageOffsets[index] - _effectiveTopPadding;
    return offset.isFinite ? offset : 0;
  }

  /// First item index whose box intersects [scrollOffset] from above (item end
  /// strictly greater than the offset), or the last index when past the end.
  int firstItemIndexForOffset(double scrollOffset) {
    final count = pages.length;
    if (count == 0) return 0;
    final offset = scrollOffset.isFinite ? scrollOffset : 0.0;
    if (offset <= 0) return 0;
    var low = 0;
    var high = count;
    while (low < high) {
      final mid = (low + high) >> 1;
      final end = itemOffsetFor(mid + 1);
      if (end > offset) {
        high = mid;
      } else {
        low = mid + 1;
      }
    }
    return low.clamp(0, count - 1).toInt();
  }

  /// Last item index whose start is strictly before [scrollOffset], clamped to
  /// the first item.
  int lastItemIndexForOffset(double scrollOffset) {
    final count = pages.length;
    if (count == 0) return 0;
    final offset = scrollOffset.isFinite ? scrollOffset : 0.0;
    if (offset <= 0) return 0;
    var low = 0;
    var high = count;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (itemOffsetFor(mid) < offset) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return (low - 1).clamp(0, count - 1).toInt();
  }

  /// Content offset of the top edge of page [index].
  double offsetForPage(int index) {
    if (_pageOffsets.isEmpty) return _effectiveTopPadding;
    final clamped = index.clamp(0, _pageOffsets.length - 1).toInt();
    final value = _pageOffsets[clamped];
    return value.isFinite ? value : 0;
  }

  /// Page at [scrollOffset] using page bands that include the trailing gap;
  /// an offset inside the top padding maps to the first page and an offset in
  /// the bottom padding maps to the last page.
  int pageAtScrollOffset(double scrollOffset) {
    final count = pages.length;
    if (count == 0) return 0;
    final offset = scrollOffset.isFinite ? scrollOffset : 0.0;
    if (offset < _pageOffsets.first) return 0;
    var low = 0;
    var high = count;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (_pageOffsets[mid] <= offset) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return (low - 1).clamp(0, count - 1).toInt();
  }

  /// Inclusive range of pages whose displayed page rect intersects the
  /// viewport at [scrollOffset], or `(-1, -1)` when none are visible.
  ({int first, int last}) visibleRange(double scrollOffset) {
    final count = pages.length;
    final height = viewport.height.isFinite ? viewport.height : 0.0;
    if (count == 0 || height <= 0 || !scrollOffset.isFinite) {
      return (first: -1, last: -1);
    }
    final viewTop = scrollOffset;
    final viewBottom = scrollOffset + height;
    var low = 0;
    var high = count;
    while (low < high) {
      final mid = (low + high) >> 1;
      final end = _pageOffsets[mid] + _pageHeights[mid];
      if (end > viewTop) {
        high = mid;
      } else {
        low = mid + 1;
      }
    }
    final first = low;
    if (first >= count || _pageOffsets[first] >= viewBottom) {
      return (first: -1, last: -1);
    }
    low = 0;
    high = count;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (_pageOffsets[mid] < viewBottom) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    final last = math.min(count - 1, low - 1);
    if (last < first) return (first: -1, last: -1);
    return (first: first, last: last);
  }

  List<int> visibleIndexes(double scrollOffset) {
    final range = visibleRange(scrollOffset);
    if (range.first < 0) return const [];
    return [for (var i = range.first; i <= range.last; i++) i];
  }

  /// Anchor page determined by the reading line at [lineFraction] of the
  /// viewport height, clamped to half of the topmost visible page height.
  ///
  /// At the bottom edge of short pages (where several pages fit in one
  /// viewport and [maxScrollExtent] is smaller than later page offsets), the
  /// last page is the deterministic anchor so reaching the bottom can never
  /// collapse back to an earlier page.
  int anchorPageForScrollOffset(
    double scrollOffset, {
    double lineFraction = kReaderScrollReadingLineFraction,
  }) {
    final count = pages.length;
    if (count == 0) return 0;
    final offset = scrollOffset.isFinite ? scrollOffset : 0.0;
    final maxExtent = maxScrollExtent;
    if (maxExtent > 0 && offset >= maxExtent - 1.0) return count - 1;
    final range = visibleRange(offset);
    final top = range.first >= 0
        ? range.first
        : pageAtScrollOffset(offset).clamp(0, count - 1).toInt();
    final topStart = _pageOffsets[top];
    final topHeight = _pageHeights[top];
    final safeFraction = lineFraction.isFinite
        ? lineFraction.clamp(0.0, 1.0)
        : kReaderScrollReadingLineFraction;
    final height = viewport.height.isFinite && viewport.height > 0
        ? viewport.height
        : 0.0;
    final lineOffset = math.min(
      math.max(0.0, height * safeFraction),
      topHeight / 2,
    );
    final line = offset + lineOffset;
    if (line < topStart) return top;
    final page = pageAtScrollOffset(line);
    if (page < top) return top;
    return page.clamp(0, count - 1).toInt();
  }

  /// Maps a page-local point on [pageIndex] to scroll-content coordinates.
  Offset offsetForPagePoint(int pageIndex, Offset pagePoint) {
    if (pageIndex < 0 || pageIndex >= pages.length) return Offset.zero;
    if (!pagePoint.dx.isFinite || !pagePoint.dy.isFinite) {
      return Offset.zero;
    }
    final scale = scaleFor(pageIndex);
    if (!scale.isFinite || scale <= 0) return Offset.zero;
    return Offset(
      pageLeft + pagePoint.dx * scale,
      offsetForPage(pageIndex) + pagePoint.dy * scale,
    );
  }

  /// Scroll offset that places a page-local point on [pageIndex] at the
  /// reading line ([lineFraction] of the viewport height), clamped to the
  /// scrollable range. Non-finite points or geometry fall back to page top.
  double offsetForPagePointAtReadingLine(
    int pageIndex,
    Offset pagePoint, {
    double lineFraction = kReaderScrollReadingLineFraction,
  }) {
    if (pageIndex < 0 || pageIndex >= pages.length) return 0;
    final pageTop = offsetForPage(pageIndex)
        .clamp(0.0, maxScrollExtent)
        .toDouble();
    if (!pagePoint.dx.isFinite || !pagePoint.dy.isFinite) return pageTop;
    final height = viewport.height;
    if (!height.isFinite || height <= 0) return pageTop;
    final mapped = offsetForPagePoint(pageIndex, pagePoint);
    if (!mapped.dx.isFinite || !mapped.dy.isFinite) return pageTop;
    final fraction = lineFraction.isFinite
        ? lineFraction.clamp(0.0, 1.0).toDouble()
        : kReaderScrollReadingLineFraction;
    final desired = mapped.dy - height * fraction;
    if (!desired.isFinite) return pageTop;
    return desired.clamp(0.0, maxScrollExtent).toDouble();
  }
}

/// Returns the center of the first valid quad of [match] in page points, or
/// null when the match has no usable quads (for example stored-text fallback
/// results or malformed quads).
Offset? readerSearchMatchPagePoint(BookSearchMatch match) {
  for (final quad in match.quads) {
    final points = [quad.ul, quad.ur, quad.ll, quad.lr];
    var finite = true;
    for (final point in points) {
      if (!point.dx.isFinite || !point.dy.isFinite) {
        finite = false;
        break;
      }
    }
    if (!finite) continue;
    final bounds = quad.bounds;
    if (!bounds.left.isFinite ||
        !bounds.top.isFinite ||
        !bounds.right.isFinite ||
        !bounds.bottom.isFinite) {
      continue;
    }
    if (bounds.width <= 0 || bounds.height <= 0) continue;
    final center = bounds.center;
    if (center.dx.isFinite && center.dy.isFinite) return center;
  }
  return null;
}

class ReaderScrollView extends StatefulWidget {
  const ReaderScrollView({
    super.key,
    required this.controller,
    this.onReaderChromeToggle,
    this.onExternalLinkTap,
    this.onSaveFailure,
    this.keyboardFocusNode,
  });

  final EditorController controller;
  final VoidCallback? onReaderChromeToggle;
  final ValueChanged<BookLink>? onExternalLinkTap;
  final VoidCallback? onSaveFailure;
  final FocusNode? keyboardFocusNode;

  @override
  State<ReaderScrollView> createState() => ReaderScrollViewState();
}

class ReaderScrollViewState extends State<ReaderScrollView> {
  ScrollController? _scrollController;
  ReaderScrollMetrics? _metrics;
  Timer? _anchorTimer;
  Timer? _windowTimer;
  List<String> _pagesSignature = const [];
  int _observedControllerPageIndex = 0;
  String? _lastAnchorPageId;
  int _anchorIndex = 0;
  int _lastSyncedAnchorIndex = -1;
  List<int> _lastReportedWindow = const [];
  int _lastReportedAnchor = -1;
  bool _programmaticScroll = false;
  bool _syncingFromScroll = false;
  int? _pendingJumpPageIndex;
  int? _pendingControllerJumpIndex;
  String? _pendingRestoreAnchorId;
  double? _pendingRestoreOffset;
  bool _pendingActionScheduled = false;
  final Map<Object, int> _mountedTiles = {};
  int _staticPictureRecordCount = 0;
  bool _disposed = false;
  int? _pinnedAnchorIndex;
  int? _pendingResizeAnchorIndex;
  int _scrollSessionId = 0;
  bool _readerInfoLoadScheduled = false;
  int _debugTileBuildCount = 0;
  final Set<int> _debugBuiltPageIndexes = {};

  // Search target observation and pending active-match jump.
  int? _pendingSearchTargetIndex;
  Offset? _pendingSearchTargetPagePoint;
  BookSearchResult? _observedSearchResult;
  int _observedActiveSearchMatchIndex = -1;
  int _observedSearchNavigationGeneration = 0;

  // Single-page continuous-scroll text selection gesture state.
  int? _textSelectPointer;
  double _textSelectPointerScale = 1.0;
  Offset? _textSelectStartPoint;
  Offset? _textSelectLastPoint;
  bool _textSelectOutside = false;
  bool _textSelectMoved = false;
  int _textSelectHandleIndex = -1;
  bool _textSelecting = false;
  bool _textSelectCreatedSelection = false;
  bool _textSelectPending = false;
  bool _textSelectReleased = false;
  int _textPrepGeneration = 0;
  bool _clearTextSelectionScheduled = false;

  EditorController get controller => widget.controller;

  @visibleForTesting
  ReaderScrollMetrics? get debugMetrics => _metrics;

  @visibleForTesting
  double get debugScrollOffset {
    final controller = _scrollController;
    if (controller != null && controller.hasClients) {
      return controller.position.pixels;
    }
    return 0;
  }

  @visibleForTesting
  int get debugAnchorIndex => _anchorIndex;

  @visibleForTesting
  int? get debugPinnedAnchorIndex => _pinnedAnchorIndex;

  @visibleForTesting
  int get debugStaticPictureRecordCount => _staticPictureRecordCount;

  @visibleForTesting
  int get debugMountedTileCount => _mountedTiles.length;

  @visibleForTesting
  int get debugTileBuildCount => _debugTileBuildCount;

  @visibleForTesting
  Set<int> get debugBuiltPageIndexes =>
      Set.unmodifiable(_debugBuiltPageIndexes);

  @visibleForTesting
  Set<int> get debugMountedPageIndexes =>
      Set.unmodifiable(_mountedTiles.values);

  @visibleForTesting
  ScrollController? get scrollController => _scrollController;

  @visibleForTesting
  int? get debugPendingSearchTargetIndex => _pendingSearchTargetIndex;

  @override
  void initState() {
    super.initState();
    controller.addListener(_onControllerChanged);
    _pagesSignature = _signatureFor(controller.pages);
    _observedControllerPageIndex = controller.pageIndex;
    _anchorIndex = controller.pageIndex;
    _lastSyncedAnchorIndex = controller.pageIndex;
    _lastAnchorPageId = _pageIdAt(controller.pageIndex);
    _observedSearchResult = controller.bookSearchResult;
    _observedActiveSearchMatchIndex = controller.activeSearchMatchIndex;
    _observedSearchNavigationGeneration =
        controller.searchNavigationGeneration;
    _scheduleReaderInfoLoad();
  }

  @override
  void didUpdateWidget(covariant ReaderScrollView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      final outgoing = oldWidget.controller;
      final incoming = widget.controller;
      _resetTextSelectionGesture();
      _commitOutgoingAnchor(outgoing);
      outgoing.removeListener(_onControllerChanged);
      incoming.addListener(_onControllerChanged);
      _resetForNewController();
      scheduleMicrotask(() {
        if (!outgoing.isDisposed) outgoing.clearTextSelection();
        if (!incoming.isDisposed) incoming.clearTextSelection();
      });
      _scheduleReaderInfoLoad();
    }
  }

  bool get _shouldAutoLoadReaderInfo {
    final active = controller;
    return !active.isDisposed &&
        active.meta.isBook &&
        active.readerMode &&
        active.readerInfo == null &&
        !active.readerInfoLoading &&
        active.readerInfoError == null;
  }

  void _scheduleReaderInfoLoad() {
    if (_disposed || !mounted || _readerInfoLoadScheduled) return;
    if (!_shouldAutoLoadReaderInfo) return;
    _readerInfoLoadScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _readerInfoLoadScheduled = false;
      if (!mounted || _disposed) return;
      maybeAutoLoadReaderInfo(controller);
    });
  }

  int? _outgoingAnchorIndexFor(EditorController oldController) {
    if (oldController.pages.isEmpty) return null;
    final metrics = _metrics;
    final scrollController = _scrollController;
    int candidate;
    if (metrics != null && metrics.pageCount == oldController.pages.length) {
      if (_pinnedAnchorIndex != null) {
        candidate = _pinnedAnchorIndex!;
      } else if (scrollController != null && scrollController.hasClients) {
        candidate = metrics.anchorPageForScrollOffset(
          scrollController.position.pixels,
        );
      } else {
        candidate = _anchorIndex;
      }
      candidate = candidate.clamp(0, metrics.pageCount - 1).toInt();
    } else {
      candidate = oldController.pageIndex.clamp(
        0,
        oldController.pages.length - 1,
      );
    }
    return candidate;
  }

  void _commitOutgoingAnchor(EditorController oldController) {
    if (oldController.isDisposed) return;
    final target = _outgoingAnchorIndexFor(oldController);
    if (target == null) return;
    final pages = oldController.pages;
    final pageId = pages[target].id;
    if (oldController.peekReaderPage(target) != null) {
      oldController.syncReaderScrollPage(target, notify: false);
      return;
    }
    unawaited(() async {
      final model = await oldController.loadReaderPageModel(target);
      if (model == null || model.id != pageId || oldController.isDisposed) {
        return;
      }
      final index = oldController.pages.indexWhere((p) => p.id == pageId);
      if (index < 0) return;
      oldController.syncReaderScrollPage(index, notify: false);
    }());
  }

  void _resetForNewController() {
    _anchorTimer?.cancel();
    _anchorTimer = null;
    _windowTimer?.cancel();
    _windowTimer = null;
    final oldScrollController = _scrollController;
    _scrollController = null;
    if (oldScrollController != null) {
      oldScrollController.removeListener(_onScrollChanged);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        oldScrollController.dispose();
      });
    }
    _metrics = null;
    _pagesSignature = _signatureFor(controller.pages);
    _observedControllerPageIndex = controller.pageIndex;
    final clamped = _clampedIndex(controller.pageIndex);
    _anchorIndex = clamped;
    _lastSyncedAnchorIndex = clamped;
    _lastAnchorPageId = _pageIdAt(clamped);
    _lastReportedWindow = const [];
    _lastReportedAnchor = -1;
    _programmaticScroll = false;
    _syncingFromScroll = false;
    _pendingJumpPageIndex = null;
    _pendingControllerJumpIndex = null;
    _pendingSearchTargetIndex = null;
    _pendingSearchTargetPagePoint = null;
    _pendingRestoreAnchorId = null;
    _pendingRestoreOffset = null;
    _pendingResizeAnchorIndex = null;
    _pendingActionScheduled = false;
    _pinnedAnchorIndex = clamped != 0 ? clamped : null;
    _observedSearchResult = controller.bookSearchResult;
    _observedActiveSearchMatchIndex = controller.activeSearchMatchIndex;
    _observedSearchNavigationGeneration =
        controller.searchNavigationGeneration;
    _resetTextSelectionGesture();
    _scrollSessionId++;
    _mountedTiles.clear();
    _staticPictureRecordCount = 0;
    _debugTileBuildCount = 0;
    _debugBuiltPageIndexes.clear();
  }

  @override
  void dispose() {
    final outgoing = controller;
    _resetTextSelectionGesture();
    _pendingSearchTargetIndex = null;
    _pendingSearchTargetPagePoint = null;
    if (!outgoing.isDisposed) {
      _commitOutgoingAnchor(outgoing);
    }
    _disposed = true;
    _anchorTimer?.cancel();
    _windowTimer?.cancel();
    controller.removeListener(_onControllerChanged);
    _scrollController?.removeListener(_onScrollChanged);
    _scrollController?.dispose();
    if (!outgoing.isDisposed) {
      scheduleMicrotask(() {
        if (!outgoing.isDisposed) outgoing.clearTextSelection();
      });
    }
    super.dispose();
  }

  List<String> _signatureFor(List<PageSummary> pages) =>
      [for (final page in pages) page.id];

  int _clampedIndex(int index) {
    final pages = controller.pages;
    if (pages.isEmpty) return 0;
    return index.clamp(0, pages.length - 1).toInt();
  }

  String? _pageIdAt(int index) {
    final pages = controller.pages;
    if (index < 0 || index >= pages.length) return null;
    return pages[index].id;
  }

  void _requestKeyboardFocus() {
    widget.keyboardFocusNode?.requestFocus();
  }

  void _onTileMounted(Object token, int index) {
    _mountedTiles[token] = index;
  }

  void _onTileIndexChanged(Object token, int index) {
    if (_mountedTiles.containsKey(token)) _mountedTiles[token] = index;
  }

  void _onTileDisposed(Object token) {
    _mountedTiles.remove(token);
  }

  void _onStaticPictureRecorded() {
    _staticPictureRecordCount++;
  }

  int _currentAnchorIndexFor([ReaderScrollMetrics? metrics]) {
    final activeMetrics = metrics ?? _metrics;
    if (activeMetrics == null || activeMetrics.pageCount == 0) {
      return _clampedIndex(controller.pageIndex);
    }
    final pinned = _pinnedAnchorIndex;
    if (pinned != null) {
      return pinned.clamp(0, activeMetrics.pageCount - 1).toInt();
    }
    return activeMetrics
        .anchorPageForScrollOffset(debugScrollOffset)
        .clamp(0, activeMetrics.pageCount - 1)
        .toInt();
  }

  void _clearPendingSearchTarget() {
    _pendingSearchTargetIndex = null;
    _pendingSearchTargetPagePoint = null;
  }

  int? _documentIndexForSourceIndex(int sourceIndex) {
    final pages = controller.pages;
    for (var i = 0; i < pages.length; i++) {
      final page = pages[i];
      if (!page.isNotePage && page.sourceIndex == sourceIndex) return i;
    }
    return null;
  }

  bool get _isScrollTextSelectionActive =>
      !_disposed &&
      mounted &&
      !controller.isDisposed &&
      controller.meta.isBook &&
      controller.readerMode &&
      controller.readerLayout == ReaderLayout.scroll &&
      controller.tool == EditorTool.textSelect;

  void _resetTextSelectionGesture() {
    _textSelectPointer = null;
    _textSelectPointerScale = 1.0;
    _textSelectStartPoint = null;
    _textSelectLastPoint = null;
    _textSelectOutside = false;
    _textSelectMoved = false;
    _textSelectHandleIndex = -1;
    _textSelecting = false;
    _textSelectCreatedSelection = false;
    _textSelectPending = false;
    _textSelectReleased = false;
    _textPrepGeneration++;
  }

  void _clearTextSelectionForNavigation() {
    _resetTextSelectionGesture();
    if (!controller.isDisposed) controller.clearTextSelection();
  }

  void _pinCurrentPageForTextSelection(int index, String pageId) {
    _anchorTimer?.cancel();
    _anchorTimer = null;
    _pinnedAnchorIndex = index;
    _anchorIndex = index;
    _lastAnchorPageId = pageId;
    _lastSyncedAnchorIndex = index;
    controller.noteReaderScrollAnchor(index);
  }

  void _resumeAnchorSyncIfPending() {
    if (_disposed || controller.isDisposed) return;
    if (!controller.meta.isBook ||
        !controller.readerMode ||
        controller.readerLayout != ReaderLayout.scroll) {
      return;
    }
    final target = _clampedIndex(_anchorIndex);
    if (controller.pageIndex == target &&
        target == _lastSyncedAnchorIndex) {
      return;
    }
    _scheduleAnchorSync();
  }

  void _abortTextSelectionAttempt(EditorController activeController) {
    _resetTextSelectionGesture();
    if (!activeController.isDisposed) {
      activeController.clearTextSelection();
    }
    _resumeAnchorSyncIfPending();
  }

  void _cancelActiveTextGesture() {
    final created = _textSelecting && _textSelectCreatedSelection;
    final activeController = controller;
    _resetTextSelectionGesture();
    if (created && !activeController.isDisposed) {
      activeController.clearTextSelection();
    }
    _resumeAnchorSyncIfPending();
  }

  void _cancelTextSelectionForResize() {
    final activeController = controller;
    _resetTextSelectionGesture();
    if (_clearTextSelectionScheduled) return;
    _clearTextSelectionScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _clearTextSelectionScheduled = false;
      if (!mounted || _disposed) return;
      if (!activeController.isDisposed) activeController.clearTextSelection();
    });
  }

  int _hitTextSelectionHandle(Offset pagePoint, double scale) {
    final activeController = controller;
    if (!activeController.hasTextSelection) return -1;
    final start = activeController.selectionStart;
    final end = activeController.selectionEnd;
    if (start == null || end == null) return -1;
    final threshold = 16 / math.max(scale, 0.01);
    if ((pagePoint - end).distance <= threshold) return 1;
    if ((pagePoint - start).distance <= threshold) return 0;
    return -1;
  }

  void _onTextSelectPointerDown(
    int index,
    String pageId,
    int pointer,
    Offset pagePoint,
    double scale,
    PointerDeviceKind kind,
    int buttons,
  ) {
    if (!_isScrollTextSelectionActive) return;
    if (kind == PointerDeviceKind.mouse && (buttons & kPrimaryButton) == 0) {
      return;
    }
    if (!pagePoint.dx.isFinite ||
        !pagePoint.dy.isFinite ||
        !scale.isFinite ||
        scale <= 0) {
      return;
    }
    final activePointer = _textSelectPointer;
    if (activePointer != null) {
      if (activePointer == pointer) {
        // A second click with the same mouse pointer may arrive while the
        // previous async preflight is still waiting for released state.
        if (!_textSelectReleased) return;
        _resetTextSelectionGesture();
      } else if (_textSelectReleased) {
        _resetTextSelectionGesture();
      } else {
        // Another contact while the active gesture is down: keep the first
        // pointer (and ignore palm touches alongside a stylus/mouse).
        return;
      }
    }
    _anchorTimer?.cancel();
    _anchorTimer = null;
    _requestKeyboardFocus();
    final activeController = controller;
    final isCurrentSelectionPage =
        index == activeController.pageIndex &&
        index >= 0 &&
        index < activeController.pages.length &&
        activeController.pages[index].id == pageId &&
        activeController.page?.id == pageId;
    if (isCurrentSelectionPage && activeController.hasTextSelection) {
      final handle = _hitTextSelectionHandle(pagePoint, scale);
      if (handle >= 0) {
        _textSelectPointer = pointer;
        _textSelectPointerScale = scale;
        _textSelectHandleIndex = handle;
        _textSelectStartPoint = pagePoint;
        _textSelectLastPoint = pagePoint;
        _textSelectOutside = false;
        _textSelectMoved = false;
        _textSelecting = true;
        _textSelectCreatedSelection = false;
        _textSelectPending = false;
        _textSelectReleased = false;
        _textPrepGeneration++;
        _pinCurrentPageForTextSelection(index, pageId);
        return;
      }
    }
    _textSelectPointer = pointer;
    _textSelectPointerScale = scale;
    _textSelectHandleIndex = -1;
    _textSelectStartPoint = pagePoint;
    _textSelectLastPoint = pagePoint;
    _textSelectOutside = false;
    _textSelectMoved = false;
    _textSelecting = false;
    _textSelectCreatedSelection = false;
    _textSelectPending = true;
    _textSelectReleased = false;
    final generation = ++_textPrepGeneration;
    final lines = activeController.readerTextLinesForDocumentPage(index);
    if (isCurrentSelectionPage && lines.isNotEmpty) {
      _textSelectPending = false;
      final began = activeController.beginTextSelection(pagePoint);
      _textSelecting = began;
      _textSelectCreatedSelection = began;
      if (began) {
        // Keep the selected page as the anchor without scrolling or syncing:
        // a debounced scroll-anchor commit must not move the selection away.
        _pinCurrentPageForTextSelection(index, pageId);
      } else {
        _resetTextSelectionGesture();
        _resumeAnchorSyncIfPending();
      }
      return;
    }
    unawaited(
      _prepareTextSelection(
        generation: generation,
        pointer: pointer,
        index: index,
        pageId: pageId,
        downPoint: pagePoint,
      ),
    );
  }

  void _onTextSelectPointerMove(
    int pointer,
    Offset pagePoint,
    bool outside,
  ) {
    if (pointer != _textSelectPointer || _disposed) return;
    if (!_isScrollTextSelectionActive) {
      _resetTextSelectionGesture();
      return;
    }
    _textSelectLastPoint = pagePoint;
    _textSelectOutside = outside;
    final scale = _textSelectPointerScale;
    final start = _textSelectStartPoint;
    if (start != null &&
        scale.isFinite &&
        scale > 0 &&
        (pagePoint - start).distance > 2 / scale) {
      _textSelectMoved = true;
    }
    if (_textSelectPending || !_textSelecting) return;
    if (_textSelectHandleIndex == 0 || _textSelectHandleIndex == 1) {
      if (!outside) {
        controller.setSelectionHandle(
          start: _textSelectHandleIndex == 0,
          pagePoint: pagePoint,
        );
      }
      return;
    }
    if (!_textSelectMoved || outside) return;
    controller.extendTextSelection(pagePoint);
  }

  void _onTextSelectPointerUp(int pointer, Offset pagePoint, bool outside) {
    if (pointer != _textSelectPointer || _disposed) return;
    if (!_isScrollTextSelectionActive) {
      _resetTextSelectionGesture();
      return;
    }
    _textSelectLastPoint = pagePoint;
    _textSelectOutside = outside;
    final scale = _textSelectPointerScale;
    final start = _textSelectStartPoint;
    if (start != null &&
        scale.isFinite &&
        scale > 0 &&
        (pagePoint - start).distance > 2 / scale) {
      _textSelectMoved = true;
    }
    if (_textSelectPending) {
      _textSelectReleased = true;
      return;
    }
    if (!_textSelecting) {
      _resetTextSelectionGesture();
      return;
    }
    if (_textSelectHandleIndex == 0 || _textSelectHandleIndex == 1) {
      if (!outside) {
        controller.setSelectionHandle(
          start: _textSelectHandleIndex == 0,
          pagePoint: pagePoint,
        );
      }
    } else if (!_textSelectMoved) {
      controller.selectWordAt(outside ? (start ?? pagePoint) : pagePoint);
    } else if (!outside) {
      controller.extendTextSelection(pagePoint);
    }
    _resetTextSelectionGesture();
  }

  void _onTextSelectPointerCancel(int pointer) {
    if (pointer != _textSelectPointer || _disposed) return;
    _cancelActiveTextGesture();
  }

  Future<void> _prepareTextSelection({
    required int generation,
    required int pointer,
    required int index,
    required String pageId,
    required Offset downPoint,
  }) async {
    final activeController = controller;
    bool stillValid() =>
        mounted &&
        !_disposed &&
        generation == _textPrepGeneration &&
        _textSelectPointer == pointer &&
        identical(controller, activeController) &&
        !activeController.isDisposed &&
        _isScrollTextSelectionActive &&
        index >= 0 &&
        index < activeController.pages.length &&
        activeController.pages[index].id == pageId;
    if (!stillValid()) return;
    final lines = await activeController.ensureReaderTextLinesForPageIndex(index);
    if (!stillValid()) return;
    if (hitTestReaderTextLines(lines, downPoint) == null) {
      _abortTextSelectionAttempt(activeController);
      return;
    }
    if (index != activeController.pageIndex ||
        activeController.page?.id != pageId) {
      PageModel? model = activeController.peekReaderPage(index);
      if (model == null || model.id != pageId) {
        model = await activeController.loadReaderPageModel(
          index,
          shouldLoad: stillValid,
        );
        if (!stillValid()) return;
      }
      if (model == null || model.id != pageId) {
        _abortTextSelectionAttempt(activeController);
        return;
      }
      final pinned = _pinAnchorForTextSelection(index, pageId);
      if (!pinned) {
        _abortTextSelectionAttempt(activeController);
        return;
      }
      if (!stillValid()) return;
      if (activeController.pageIndex != index ||
          activeController.page?.id != pageId) {
        _abortTextSelectionAttempt(activeController);
        return;
      }
    }
    final began = activeController.beginTextSelection(downPoint);
    if (!began) {
      _abortTextSelectionAttempt(activeController);
      return;
    }
    if (generation != _textPrepGeneration || _textSelectPointer != pointer) {
      if (_isScrollTextSelectionActive) {
        activeController.clearTextSelection();
      }
      return;
    }
    _textSelectPending = false;
    _textSelecting = true;
    _textSelectCreatedSelection = true;
    final start = _textSelectStartPoint ?? downPoint;
    final last = _textSelectLastPoint ?? downPoint;
    final outside = _textSelectOutside;
    if (_textSelectReleased) {
      final moved = _textSelectMoved;
      _resetTextSelectionGesture();
      if (moved) {
        if (!outside) activeController.extendTextSelection(last);
      } else {
        activeController.selectWordAt(outside ? start : last);
      }
      return;
    }
    if (_textSelectMoved && !outside) {
      activeController.extendTextSelection(last);
    }
  }

  bool _pinAnchorForTextSelection(int index, String pageId) {
    final activeController = controller;
    if (activeController.isDisposed ||
        index < 0 ||
        index >= activeController.pages.length ||
        activeController.pages[index].id != pageId) {
      return false;
    }
    final previousPinned = _pinnedAnchorIndex;
    final previousAnchor = _anchorIndex;
    final previousAnchorId = _lastAnchorPageId;
    final previousSynced = _lastSyncedAnchorIndex;
    _anchorTimer?.cancel();
    _anchorTimer = null;
    _pinnedAnchorIndex = index;
    _anchorIndex = index;
    _lastAnchorPageId = pageId;
    activeController.noteReaderScrollAnchor(index);
    _syncingFromScroll = true;
    final ok = activeController.syncReaderScrollPage(index);
    _observedControllerPageIndex = _clampedIndex(activeController.pageIndex);
    _syncingFromScroll = false;
    if (!ok ||
        activeController.isDisposed ||
        activeController.pageIndex != index ||
        activeController.pages.length <= index ||
        activeController.pages[index].id != pageId ||
        activeController.page?.id != pageId) {
      _pinnedAnchorIndex = previousPinned;
      _anchorIndex = previousAnchor;
      _lastAnchorPageId = previousAnchorId;
      _lastSyncedAnchorIndex = previousSynced;
      if (!activeController.isDisposed) {
        activeController.noteReaderScrollAnchor(previousAnchor);
      }
      _resumeAnchorSyncIfPending();
      return false;
    }
    _lastSyncedAnchorIndex = index;
    _lastAnchorPageId = pageId;
    _scheduleWindowUpdate(force: true);
    return true;
  }

  void _onControllerChanged() {
    if (!mounted || _disposed || controller.isDisposed) return;
    _scheduleReaderInfoLoad();
    final activeScroll = controller.meta.isBook &&
        controller.readerMode &&
        controller.readerLayout == ReaderLayout.scroll;
    if (!activeScroll) {
      if (_textSelectPointer != null || _textSelectPending) {
        _resetTextSelectionGesture();
      }
      _clearPendingSearchTarget();
    } else if (controller.tool != EditorTool.textSelect) {
      if (_textSelectPointer != null || _textSelectPending) {
        _resetTextSelectionGesture();
        _resumeAnchorSyncIfPending();
      }
    }
    if (_textSelecting &&
        _textSelectPointer != null &&
        !_textSelectPending &&
        !controller.hasTextSelection) {
      _resetTextSelectionGesture();
    }
    final pages = controller.pages;
    final nextSignature = _signatureFor(pages);
    final pagesChanged = !listEquals(nextSignature, _pagesSignature);
    final controllerIndex = _clampedIndex(controller.pageIndex);
    final pageChanged = controllerIndex != _observedControllerPageIndex;
    final currentAnchor = _currentAnchorIndexFor();
    final previousAnchorId = pagesChanged
        ? (_lastAnchorPageId ?? _pageIdAt(currentAnchor))
        : (_pageIdAt(currentAnchor) ?? _lastAnchorPageId);
    if (pagesChanged) {
      _pagesSignature = nextSignature;
      _clearPendingSearchTarget();
      if (_textSelectPointer != null || _textSelectPending) {
        _resetTextSelectionGesture();
      }
      if (!pageChanged) {
        _pendingRestoreAnchorId = previousAnchorId;
        _pendingResizeAnchorIndex = null;
      }
    }
    if (pageChanged) {
      _observedControllerPageIndex = controllerIndex;
      if (_syncingFromScroll) {
        _lastSyncedAnchorIndex = controllerIndex;
        _lastAnchorPageId = _pageIdAt(controllerIndex);
      } else if (controllerIndex == currentAnchor) {
        // Completion of an asynchronous scroll anchor commit.
        _lastSyncedAnchorIndex = controllerIndex;
        _lastAnchorPageId = _pageIdAt(controllerIndex);
      } else if (controller.readerLayout == ReaderLayout.scroll) {
        _pendingControllerJumpIndex = controllerIndex;
        _pendingRestoreAnchorId = null;
        _pendingResizeAnchorIndex = null;
        _schedulePendingAction();
      }
      if (!_syncingFromScroll &&
          (_textSelectPointer != null || _textSelectPending)) {
        _resetTextSelectionGesture();
      }
    } else if (pagesChanged) {
      _schedulePendingAction();
    }
    final searchResult = controller.bookSearchResult;
    final activeMatch = controller.activeSearchMatchIndex;
    final searchNavigationGeneration = controller.searchNavigationGeneration;
    final searchChanged =
        !identical(searchResult, _observedSearchResult) ||
        activeMatch != _observedActiveSearchMatchIndex ||
        searchNavigationGeneration != _observedSearchNavigationGeneration;
    _observedSearchResult = searchResult;
    _observedActiveSearchMatchIndex = activeMatch;
    _observedSearchNavigationGeneration = searchNavigationGeneration;
    if (activeScroll && searchChanged) {
      if (searchResult == null ||
          activeMatch < 0 ||
          activeMatch >= searchResult.matches.length) {
        _clearPendingSearchTarget();
      } else {
        final match = searchResult.matches[activeMatch];
        final documentIndex = _documentIndexForSourceIndex(match.pageIndex);
        if (documentIndex == null) {
          _clearPendingSearchTarget();
        } else {
          _pendingSearchTargetIndex = documentIndex;
          _pendingSearchTargetPagePoint = readerSearchMatchPagePoint(match);
          _pendingControllerJumpIndex = null;
          _pendingJumpPageIndex = null;
          _pendingRestoreAnchorId = null;
          _pendingRestoreOffset = null;
          _pendingResizeAnchorIndex = null;
          _schedulePendingAction();
        }
      }
    }
  }

  void _schedulePendingAction() {
    if (_pendingActionScheduled) return;
    _pendingActionScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _pendingActionScheduled = false;
      if (!mounted || _disposed) return;
      _applyPendingNavigation();
    });
  }

  void _applyPendingNavigation() {
    final metrics = _metrics;
    final scrollController = _scrollController;
    if (metrics == null ||
        scrollController == null ||
        !scrollController.hasClients ||
        controller.pages.isEmpty) {
      return;
    }
    var targetIndex = _pendingControllerJumpIndex;
    Offset? targetPagePoint;
    var isSearchTarget = false;
    var scheduleSync = false;
    var scheduleWindow = false;
    var pinTarget = false;
    if (_pendingSearchTargetIndex != null) {
      targetIndex = _pendingSearchTargetIndex;
      targetPagePoint = _pendingSearchTargetPagePoint;
      _pendingSearchTargetIndex = null;
      _pendingSearchTargetPagePoint = null;
      _pendingControllerJumpIndex = null;
      _pendingJumpPageIndex = null;
      _pendingRestoreAnchorId = null;
      _pendingRestoreOffset = null;
      _pendingResizeAnchorIndex = null;
      scheduleSync = true;
      scheduleWindow = true;
      pinTarget = true;
      isSearchTarget = true;
    } else if (targetIndex != null) {
      _pendingControllerJumpIndex = null;
      _pendingRestoreAnchorId = null;
      _pendingRestoreOffset = null;
      _pendingResizeAnchorIndex = null;
      pinTarget = true;
    } else if (_pendingRestoreAnchorId != null) {
      final id = _pendingRestoreAnchorId!;
      _pendingRestoreAnchorId = null;
      final found = controller.pages.indexWhere((page) => page.id == id);
      if (found >= 0) {
        targetIndex = found;
        scheduleSync = true;
        scheduleWindow = true;
        pinTarget = true;
      }
    } else if (_pendingJumpPageIndex != null) {
      targetIndex = _pendingJumpPageIndex;
      _pendingJumpPageIndex = null;
      scheduleSync = true;
      scheduleWindow = true;
      pinTarget = true;
    } else if (_pendingRestoreOffset != null) {
      final offset = _pendingRestoreOffset!;
      _pendingRestoreOffset = null;
      final resizeAnchor = _pendingResizeAnchorIndex;
      _pendingResizeAnchorIndex = null;
      _clearTextSelectionForNavigation();
      final clamped = offset.clamp(0.0, metrics.maxScrollExtent).toDouble();
      _programmaticScroll = true;
      try {
        scrollController.jumpTo(clamped);
      } finally {
        _programmaticScroll = false;
      }
      if (resizeAnchor != null) {
        final clampedAnchor = _clampedIndex(resizeAnchor);
        _pinnedAnchorIndex = clampedAnchor;
        _anchorIndex = clampedAnchor;
        if (controller.pageIndex != clampedAnchor &&
            controller.peekReaderPage(clampedAnchor) != null) {
          scheduleSync = true;
        }
      } else {
        _anchorIndex = _currentAnchorIndexFor(metrics);
      }
      _lastAnchorPageId = _pageIdAt(_anchorIndex);
      controller.noteReaderScrollAnchor(_anchorIndex);
      scheduleWindow = true;
    }
    if (targetIndex != null) {
      _clearTextSelectionForNavigation();
      final clampedIndex = _clampedIndex(targetIndex);
      final double offset;
      if (isSearchTarget && targetPagePoint != null) {
        offset = metrics.offsetForPagePointAtReadingLine(
          clampedIndex,
          targetPagePoint,
        );
      } else {
        offset = metrics
            .offsetForPage(clampedIndex)
            .clamp(0.0, metrics.maxScrollExtent)
            .toDouble();
      }
      _programmaticScroll = true;
      try {
        scrollController.jumpTo(offset);
      } finally {
        _programmaticScroll = false;
      }
      if (pinTarget) _pinnedAnchorIndex = clampedIndex;
      _anchorIndex = clampedIndex;
      _lastAnchorPageId = _pageIdAt(clampedIndex);
      controller.noteReaderScrollAnchor(clampedIndex);
      scheduleWindow = true;
      if (scheduleSync) {
        _scheduleAnchorSync();
        _lastSyncedAnchorIndex = controller.pageIndex == clampedIndex
            ? clampedIndex
            : _lastSyncedAnchorIndex;
      } else {
        _anchorTimer?.cancel();
        _anchorTimer = null;
        _lastSyncedAnchorIndex = controller.pageIndex == clampedIndex
            ? clampedIndex
            : _lastSyncedAnchorIndex;
      }
    }
    if (scheduleSync && targetIndex == null) {
      _scheduleAnchorSync();
    }
    if (scheduleWindow) {
      _scheduleWindowUpdate(force: true);
    }
  }

  void _onScrollChanged() {
    if (!mounted || _disposed) return;
    final metrics = _metrics;
    final scrollController = _scrollController;
    if (metrics == null ||
        scrollController == null ||
        !scrollController.hasClients) {
      return;
    }
    if (controller.isDisposed ||
        !controller.readerMode ||
        controller.readerLayout != ReaderLayout.scroll) {
      return;
    }
    if (_programmaticScroll) return;
    _pendingSearchTargetIndex = null;
    _pendingSearchTargetPagePoint = null;
    _resetTextSelectionGesture();
    if (!controller.isDisposed) controller.clearTextSelection();
    _pinnedAnchorIndex = null;
    final offset = scrollController.position.pixels;
    final anchor = _clampedIndex(
      metrics.anchorPageForScrollOffset(offset),
    );
    _anchorIndex = anchor;
    _lastAnchorPageId = _pageIdAt(anchor);
    controller.noteReaderScrollAnchor(anchor);
    _scheduleWindowUpdate();
    _scheduleAnchorSync();
  }

  void _scheduleAnchorSync() {
    _anchorTimer?.cancel();
    _anchorTimer = Timer(const Duration(milliseconds: 120), () {
      _anchorTimer = null;
      if (!mounted || _disposed) return;
      _commitAnchorFromScroll();
    });
  }

  void _commitAnchorFromScroll() {
    if (controller.isDisposed) return;
    if (!controller.readerMode ||
        controller.readerLayout != ReaderLayout.scroll) {
      return;
    }
    final target = _clampedIndex(_anchorIndex);
    if (target == _lastSyncedAnchorIndex &&
        controller.pageIndex == target) {
      return;
    }
    _syncingFromScroll = true;
    final ok = controller.syncReaderScrollPage(target);
    _observedControllerPageIndex = _clampedIndex(controller.pageIndex);
    _syncingFromScroll = false;
    if (ok) {
      _lastSyncedAnchorIndex = target;
    }
  }

  /// Forces the current anchor page to the controller immediately. Used by
  /// the screen before page-dependent actions and layout/reader transitions.
  Future<bool> commitCurrentPage() async {
    _anchorTimer?.cancel();
    _anchorTimer = null;
    final activeController = controller;
    if (activeController.isDisposed || activeController.pages.isEmpty) {
      return false;
    }
    var target = _clampedIndex(
      _metrics == null
          ? activeController.pageIndex
          : _currentAnchorIndexFor(),
    );
    final targetPageId = activeController.pages[target].id;
    _anchorIndex = target;
    if (activeController.peekReaderPage(target) == null) {
      final model = await activeController.loadReaderPageModel(target);
      if (!mounted || _disposed) return false;
      if (activeController.isDisposed) return false;
      if (model == null || model.id != targetPageId) return false;
      final currentIndex = activeController.pages.indexWhere(
        (page) => page.id == targetPageId,
      );
      if (currentIndex < 0) return false;
      target = currentIndex;
      _anchorIndex = target;
    }
    if (activeController.isDisposed || target >= activeController.pages.length) {
      return false;
    }
    if (activeController.pages[target].id != targetPageId) return false;
    if (activeController.peekReaderPage(target) == null) return false;
    _syncingFromScroll = true;
    final ok = activeController.syncReaderScrollPage(target);
    _observedControllerPageIndex = _clampedIndex(activeController.pageIndex);
    _syncingFromScroll = false;
    if (ok) {
      _lastSyncedAnchorIndex = target;
      _lastAnchorPageId = _pageIdAt(target);
    }
    return ok;
  }

  /// Best-effort synchronous anchor commit for tests and legacy callers.
  @visibleForTesting
  bool commitCurrentPageSync() {
    _anchorTimer?.cancel();
    _anchorTimer = null;
    if (controller.isDisposed || controller.pages.isEmpty) return false;
    final target = _clampedIndex(
      _metrics == null ? controller.pageIndex : _currentAnchorIndexFor(),
    );
    _anchorIndex = target;
    _syncingFromScroll = true;
    final ok = controller.syncReaderScrollPage(target);
    _observedControllerPageIndex = _clampedIndex(controller.pageIndex);
    _syncingFromScroll = false;
    if (ok) {
      _lastSyncedAnchorIndex = target;
      _lastAnchorPageId = _pageIdAt(target);
    }
    return ok;
  }

  List<int> _desiredWindowFor(ReaderScrollMetrics metrics, double offset) {
    final count = metrics.pageCount;
    if (count == 0) return const [];
    final range = metrics.visibleRange(offset);
    int first;
    int last;
    if (range.first < 0) {
      first = last = metrics
          .anchorPageForScrollOffset(offset)
          .clamp(0, count - 1)
          .toInt();
    } else {
      first = range.first;
      last = range.last;
    }
    first = math.max(0, first - 1);
    last = math.min(count - 1, last + 1);
    return [for (var i = first; i <= last; i++) i];
  }

  void _scheduleWindowUpdate({bool force = false}) {
    if (controller.isDisposed ||
        !controller.readerMode ||
        controller.readerLayout != ReaderLayout.scroll) {
      return;
    }
    if (force) {
      _windowTimer?.cancel();
      _windowTimer = null;
      _reportWindow();
      return;
    }
    _windowTimer?.cancel();
    _windowTimer = Timer(const Duration(milliseconds: 60), () {
      _windowTimer = null;
      if (mounted && !_disposed) _reportWindow();
    });
  }

  void _reportWindow() {
    final metrics = _metrics;
    if (metrics == null || metrics.pageCount == 0) return;
    if (controller.isDisposed ||
        !controller.readerMode ||
        controller.readerLayout != ReaderLayout.scroll) {
      return;
    }
    final offset = debugScrollOffset;
    final window = _desiredWindowFor(metrics, offset);
    final anchor = _clampedIndex(
      _pinnedAnchorIndex ?? metrics.anchorPageForScrollOffset(offset),
    );
    if (!window.contains(anchor)) {
      final withAnchor = [...window, anchor]..sort();
      if (listEquals(withAnchor, _lastReportedWindow) &&
          anchor == _lastReportedAnchor) {
        return;
      }
      _lastReportedWindow = withAnchor;
      _lastReportedAnchor = anchor;
      controller.updateReaderWindow(withAnchor, anchorIndex: anchor);
      return;
    }
    if (listEquals(window, _lastReportedWindow) &&
        anchor == _lastReportedAnchor) {
      return;
    }
    _lastReportedWindow = window;
    _lastReportedAnchor = anchor;
    controller.updateReaderWindow(window, anchorIndex: anchor);
  }

  /// Scrolls the view to the top of [index]. Jumps exactly by default.
  Future<void> scrollToPage(int index, {bool animate = false}) async {
    if (controller.isDisposed || controller.pages.isEmpty) return;
    _pendingSearchTargetIndex = null;
    _pendingSearchTargetPagePoint = null;
    _clearTextSelectionForNavigation();
    final target = _clampedIndex(index);
    final metrics = _metrics;
    final scrollController = _scrollController;
    if (metrics == null ||
        scrollController == null ||
        !scrollController.hasClients) {
      _pendingJumpPageIndex = target;
      _pinnedAnchorIndex = target;
      _schedulePendingAction();
      return;
    }
    final offset = metrics
        .offsetForPage(target)
        .clamp(0.0, metrics.maxScrollExtent)
        .toDouble();
    _programmaticScroll = true;
    try {
      if (animate && (offset - scrollController.position.pixels).abs() > 0.5) {
        await scrollController.animateTo(
          offset,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        );
      } else {
        scrollController.jumpTo(offset);
      }
    } finally {
      _programmaticScroll = false;
    }
    if (!mounted || _disposed) return;
    _pinnedAnchorIndex = target;
    _anchorIndex = target;
    _lastAnchorPageId = _pageIdAt(target);
    controller.noteReaderScrollAnchor(target);
    _scheduleWindowUpdate(force: true);
    _scheduleAnchorSync();
  }

  /// Scrolls by a screen-space delta (used by keyboard arrow navigation).
  void scrollBy(double delta) {
    if (!controller.isDisposed) {
      _pendingSearchTargetIndex = null;
      _pendingSearchTargetPagePoint = null;
      _clearTextSelectionForNavigation();
    }
    final scrollController = _scrollController;
    if (scrollController == null || !scrollController.hasClients) return;
    final position = scrollController.position;
    final target = (position.pixels + delta)
        .clamp(position.minScrollExtent, position.maxScrollExtent)
        .toDouble();
    if ((target - position.pixels).abs() < 0.01) return;
    _pinnedAnchorIndex = null;
    _programmaticScroll = true;
    try {
      scrollController.jumpTo(target);
    } finally {
      _programmaticScroll = false;
    }
    final metrics = _metrics;
    _anchorIndex = _clampedIndex(
      metrics?.anchorPageForScrollOffset(target) ?? controller.pageIndex,
    );
    _lastAnchorPageId = _pageIdAt(_anchorIndex);
    controller.noteReaderScrollAnchor(_anchorIndex);
    _scheduleWindowUpdate();
    _scheduleAnchorSync();
  }

  void _handleResizeCapture(
    ReaderScrollMetrics oldMetrics,
    double oldOffset,
    int oldAnchor,
  ) {
    if (oldMetrics.pageCount == 0) return;
    final pageTop = oldMetrics.offsetForPage(oldAnchor);
    final pageHeight = oldMetrics.extentFor(oldAnchor);
    if (pageHeight <= 0) return;
    final line =
        oldOffset + oldMetrics.viewport.height * kReaderScrollReadingLineFraction;
    final fraction = ((line - pageTop) / pageHeight).clamp(0.0, 1.0).toDouble();
    _pendingRestoreOffset = null;
    _resizeRestoreAnchor = oldAnchor;
    _resizeRestoreFraction = fraction;
  }

  int? _resizeRestoreAnchor;
  double? _resizeRestoreFraction;

  @override
  Widget build(BuildContext context) {
    final pages = controller.pages;
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = Size(
          constraints.maxWidth.isFinite ? constraints.maxWidth : 0,
          constraints.maxHeight.isFinite ? constraints.maxHeight : 0,
        );
        final oldMetrics = _metrics;
        if (oldMetrics != null && oldMetrics.viewport != viewport) {
          _cancelTextSelectionForResize();
        }
        var preserveAnchor = _resizeRestoreAnchor;
        var preserveFraction = _resizeRestoreFraction;
        _resizeRestoreAnchor = null;
        _resizeRestoreFraction = null;
        final scrollControllerBefore = _scrollController;
        if (scrollControllerBefore != null &&
            scrollControllerBefore.hasClients &&
            oldMetrics != null &&
            oldMetrics.viewport != viewport &&
            pages.isNotEmpty) {
          final oldOffset = scrollControllerBefore.position.pixels;
          final oldAnchor = _clampedIndex(
            oldMetrics.anchorPageForScrollOffset(oldOffset),
          );
          _handleResizeCapture(oldMetrics, oldOffset, oldAnchor);
          preserveAnchor = _resizeRestoreAnchor ?? oldAnchor;
          preserveFraction = _resizeRestoreFraction;
          _resizeRestoreAnchor = null;
          _resizeRestoreFraction = null;
        }
        final metrics = ReaderScrollMetrics(pages: pages, viewport: viewport);
        _metrics = metrics;

        if (_scrollController == null) {
          final hasSearchTarget = _pendingSearchTargetIndex != null;
          final pendingIndex = _pendingSearchTargetIndex ??
              _pendingJumpPageIndex ??
              _pendingControllerJumpIndex;
          final pendingPagePoint = hasSearchTarget
              ? _pendingSearchTargetPagePoint
              : null;
          final initialIndex = _clampedIndex(
            pendingIndex ??
                (controller.pageIndex.clamp(0, math.max(0, pages.length - 1))
                    .toInt()),
          );
          _pendingSearchTargetIndex = null;
          _pendingSearchTargetPagePoint = null;
          _pendingJumpPageIndex = null;
          _pendingControllerJumpIndex = null;
          _pendingRestoreAnchorId = null;
          _pendingRestoreOffset = null;
          _pendingResizeAnchorIndex = null;
          final double initialOffset;
          if (pages.isEmpty) {
            initialOffset = 0.0;
          } else if (pendingPagePoint != null) {
            initialOffset = metrics.offsetForPagePointAtReadingLine(
              initialIndex,
              pendingPagePoint,
            );
          } else {
            initialOffset = metrics
                .offsetForPage(initialIndex)
                .clamp(0.0, metrics.maxScrollExtent)
                .toDouble();
          }
          _scrollController = ScrollController(
            initialScrollOffset: initialOffset,
            keepScrollOffset: false,
          )..addListener(_onScrollChanged);
          _anchorIndex = initialIndex;
          _pinnedAnchorIndex = initialIndex != 0 || hasSearchTarget
              ? initialIndex
              : null;
          _lastAnchorPageId = _pageIdAt(initialIndex);
          _lastSyncedAnchorIndex = _clampedIndex(controller.pageIndex);
          _observedControllerPageIndex = _clampedIndex(controller.pageIndex);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || _disposed) return;
            _reportWindow();
          });
        } else if (preserveAnchor != null && preserveFraction != null) {
          final clampedAnchor = _clampedIndex(preserveAnchor);
          if (pages.isNotEmpty) {
            final newPageTop = metrics.offsetForPage(clampedAnchor);
            final newPageHeight = metrics.extentFor(clampedAnchor);
            final target =
                newPageTop +
                preserveFraction * newPageHeight -
                metrics.viewport.height * kReaderScrollReadingLineFraction;
            _pendingRestoreOffset =
                target.clamp(0.0, metrics.maxScrollExtent).toDouble();
            _pendingResizeAnchorIndex = clampedAnchor;
            _schedulePendingAction();
          }
        }
        if (_pendingRestoreAnchorId != null ||
            _pendingControllerJumpIndex != null ||
            _pendingJumpPageIndex != null ||
            _pendingRestoreOffset != null ||
            _pendingSearchTargetIndex != null) {
          _schedulePendingAction();
        }

        if (pages.isEmpty ||
            viewport.width <= 0 ||
            viewport.height <= 0 ||
            _scrollController == null) {
          return const SizedBox.expand();
        }

        final delegate = SliverChildBuilderDelegate(
          (context, index) {
            if (index < 0 || index >= pages.length) return null;
            _debugTileBuildCount++;
            _debugBuiltPageIndexes.add(index);
            final summary = pages[index];
            final pageHeight = metrics.extentFor(index);
            final itemHeight = metrics.itemExtentFor(index);
            return ReaderPageTile(
              key: ValueKey(
                'reader-page-${controller.documentId}-${summary.id}',
              ),
              controller: controller,
              index: index,
              summary: summary,
              pageWidth: metrics.pageWidth,
              pageHeight: pageHeight,
              itemHeight: itemHeight,
              pageLeft: metrics.pageLeft,
              onTapBlank: () => widget.onReaderChromeToggle?.call(),
              onExternalLinkTap: widget.onExternalLinkTap,
              onSaveFailure: widget.onSaveFailure,
              onFocusRequested: _requestKeyboardFocus,
              onTileMounted: _onTileMounted,
              onTileIndexChanged: _onTileIndexChanged,
              onTileDisposed: _onTileDisposed,
              onStaticPictureRecorded: _onStaticPictureRecorded,
              onTextSelectPointerDown:
                  (pointer, pagePoint, scale, kind, buttons) =>
                      _onTextSelectPointerDown(
                        index,
                        summary.id,
                        pointer,
                        pagePoint,
                        scale,
                        kind,
                        buttons,
                      ),
              onTextSelectPointerMove: _onTextSelectPointerMove,
              onTextSelectPointerUp: _onTextSelectPointerUp,
              onTextSelectPointerCancel: _onTextSelectPointerCancel,
            );
          },
          childCount: pages.length,
        );
        return Scrollbar(
          key: const ValueKey('reader-scrollbar'),
          controller: _scrollController,
          interactive: true,
          child: Listener(
            onPointerDown: (_) => _requestKeyboardFocus(),
            onPointerSignal: (_) => _requestKeyboardFocus(),
            child: KeyedSubtree(
              key: ValueKey(
                'reader-scroll-session-${controller.documentId}-$_scrollSessionId',
              ),
              child: CustomScrollView(
                key: const ValueKey('reader-scroll-list'),
                controller: _scrollController,
                physics: const ClampingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                slivers: [
                  SliverPadding(
                    padding: EdgeInsets.only(
                      top: metrics.topPadding,
                      bottom: metrics.bottomPadding,
                    ),
                    sliver: _ReaderMetricsSliverList(
                      delegate: delegate,
                      metrics: metrics,
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ReaderMetricsSliverList extends SliverMultiBoxAdaptorWidget {
  const _ReaderMetricsSliverList({
    required super.delegate,
    required this.metrics,
  });

  final ReaderScrollMetrics metrics;

  @override
  SliverMultiBoxAdaptorElement createElement() =>
      SliverMultiBoxAdaptorElement(this);

  @override
  RenderSliverMultiBoxAdaptor createRenderObject(BuildContext context) {
    final element = context as SliverMultiBoxAdaptorElement;
    return _RenderReaderMetricsSliverList(
      childManager: element,
      metrics: metrics,
    );
  }

  @override
  void updateRenderObject(
    BuildContext context,
    covariant _RenderReaderMetricsSliverList renderObject,
  ) {
    renderObject.updateMetrics(metrics);
  }

  @override
  double? estimateMaxScrollOffset(
    SliverConstraints? constraints,
    int firstIndex,
    int lastIndex,
    double leadingScrollOffset,
    double trailingScrollOffset,
  ) => metrics.contentExtent;
}

class _RenderReaderMetricsSliverList extends RenderSliverFixedExtentBoxAdaptor {
  _RenderReaderMetricsSliverList({
    required super.childManager,
    required this.metrics,
  });

  ReaderScrollMetrics metrics;

  void updateMetrics(ReaderScrollMetrics value) {
    if (identical(metrics, value)) return;
    metrics = value;
    markNeedsLayout();
  }

  @override
  double? get itemExtent => null;

  @override
  ItemExtentBuilder get itemExtentBuilder => (index, dimensions) {
    if (index < 0 || index >= metrics.pageCount) return null;
    return metrics.itemExtentFor(index);
  };

  @override
  double indexToLayoutOffset(double itemExtent, int index) =>
      metrics.itemOffsetFor(index);

  @override
  int getMinChildIndexForScrollOffset(
    double scrollOffset,
    double itemExtent,
  ) => metrics.firstItemIndexForOffset(scrollOffset);

  @override
  int getMaxChildIndexForScrollOffset(
    double scrollOffset,
    double itemExtent,
  ) => metrics.lastItemIndexForOffset(scrollOffset);

  @override
  double computeMaxScrollOffset(
    SliverConstraints constraints,
    double itemExtent,
  ) => metrics.contentExtent;
}

class _ReaderSearchHighlight {
  const _ReaderSearchHighlight({required this.quad, required this.active});

  final TextQuad quad;
  final bool active;

  @override
  bool operator ==(Object other) =>
      other is _ReaderSearchHighlight &&
      other.quad == quad &&
      other.active == active;

  @override
  int get hashCode => Object.hash(quad, active);
}

class ReaderPageTile extends StatefulWidget {
  const ReaderPageTile({
    super.key,
    required this.controller,
    required this.index,
    required this.summary,
    required this.pageWidth,
    required this.pageHeight,
    required this.itemHeight,
    required this.pageLeft,
    required this.onTapBlank,
    required this.onTileMounted,
    required this.onTileDisposed,
    this.onExternalLinkTap,
    this.onSaveFailure,
    this.onFocusRequested,
    this.onTileIndexChanged,
    this.onStaticPictureRecorded,
    this.onTextSelectPointerDown,
    this.onTextSelectPointerMove,
    this.onTextSelectPointerUp,
    this.onTextSelectPointerCancel,
  });

  final EditorController controller;
  final int index;
  final PageSummary summary;
  final double pageWidth;
  final double pageHeight;
  final double itemHeight;
  final double pageLeft;
  final VoidCallback onTapBlank;
  final ValueChanged<BookLink>? onExternalLinkTap;
  final VoidCallback? onSaveFailure;
  final VoidCallback? onFocusRequested;
  final void Function(Object token, int index) onTileMounted;
  final void Function(Object token, int index)? onTileIndexChanged;
  final void Function(Object token) onTileDisposed;
  final VoidCallback? onStaticPictureRecorded;
  final void Function(
    int pointer,
    Offset pagePoint,
    double scale,
    PointerDeviceKind kind,
    int buttons,
  )? onTextSelectPointerDown;
  final void Function(int pointer, Offset pagePoint, bool outside)?
      onTextSelectPointerMove;
  final void Function(int pointer, Offset pagePoint, bool outside)?
      onTextSelectPointerUp;
  final void Function(int pointer)? onTextSelectPointerCancel;

  @override
  State<ReaderPageTile> createState() => ReaderPageTileState();
}

class ReaderPageTileState extends State<ReaderPageTile> {
  final Object _token = Object();
  PageModel? _model;
  bool _loading = false;
  bool _error = false;
  bool _disposed = false;
  ui.Picture? _staticPicture;
  _ReaderTileSceneKey? _staticKey;
  int _staticRecordCount = 0;
  PageModel? _imageIdsPage;
  List<String> _imageIds = const [];

  EditorController get controller => widget.controller;

  @visibleForTesting
  int get staticPictureRecordCount => _staticRecordCount;

  @visibleForTesting
  bool get debugHasStaticPicture => _staticPicture != null;

  @override
  void initState() {
    super.initState();
    widget.onTileMounted(_token, widget.index);
    _model = controller.peekReaderPage(widget.index);
    if (_model == null) _startLoad();
  }

  @override
  void didUpdateWidget(covariant ReaderPageTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      widget.onTileIndexChanged?.call(_token, widget.index);
    }
    if (oldWidget.controller != widget.controller ||
        oldWidget.summary.id != widget.summary.id) {
      _staticPicture?.dispose();
      _staticPicture = null;
      _staticKey = null;
      _imageIdsPage = null;
      _imageIds = const [];
      _model = controller.peekReaderPage(widget.index);
      _loading = false;
      _error = false;
      if (_model == null) _startLoad();
      return;
    }
    final model = controller.peekReaderPage(widget.index);
    if (model != null) {
      _model = model;
      _error = false;
      _loading = false;
    } else if (_model == null && !_loading && !_error) {
      _startLoad();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    widget.onTileDisposed(_token);
    _staticPicture?.dispose();
    _staticPicture = null;
    super.dispose();
  }

  void _startLoad() {
    if (_disposed) return;
    _loading = true;
    _error = false;
    final activeController = controller;
    final index = widget.index;
    final pageId = widget.summary.id;
    unawaited(
      activeController
          .loadReaderPageModel(
            index,
            shouldLoad: () =>
                mounted &&
                !_disposed &&
                widget.controller == activeController &&
                widget.summary.id == pageId,
          )
          .then((model) {
            if (!mounted || _disposed) return;
            if (widget.controller != activeController) return;
            if (model != null && model.id == pageId) {
              setState(() {
                _model = model;
                _loading = false;
                _error = false;
              });
            } else {
              setState(() {
                _loading = false;
                _error = true;
              });
            }
          })
          .catchError((_) {
            if (!mounted || _disposed) return;
            setState(() {
              _loading = false;
              _error = true;
            });
          }),
    );
  }

  void _retry() {
    if (_disposed || controller.isDisposed) return;
    setState(() {
      _error = false;
      _loading = true;
    });
    _startLoad();
  }

  List<String> _cachedImageIds(PageModel page) {
    if (!identical(_imageIdsPage, page)) {
      _imageIdsPage = page;
      _imageIds = <String>[
        if (page.sourceAssetId != null) page.sourceAssetId!,
        for (final layer in page.layers)
          if (layer.visible)
            for (final element in layer.elements)
              if (element is ImageElement && element.assetId.isNotEmpty)
                element.assetId,
      ];
    }
    return _imageIds;
  }

  Map<String, ui.Image> _resolveImages(PageModel page) {
    final ids = _cachedImageIds(page);
    if (ids.isEmpty) return const {};
    final images = <String, ui.Image>{};
    for (final id in ids) {
      final image = controller.assetCache.peek(id);
      if (image != null) images[id] = image;
    }
    return images;
  }

  ui.Picture _pictureFor(
    DocumentMeta document,
    PageModel page,
    Map<String, ui.Image> images,
    BookVectorPage? vector,
  ) {
    final imageTokens = <String>[
      for (final entry in images.entries)
        '${entry.key}:${identityHashCode(entry.value)}',
    ]..sort();
    final key = _ReaderTileSceneKey(
      kind: document.kind,
      paper: document.paper,
      brushes: document.brushes,
      page: page,
      vector: vector,
      imageTokens: imageTokens,
    );
    if (_staticPicture != null && _staticKey == key) return _staticPicture!;
    _staticPicture?.dispose();
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final sceneMeta = DocumentMeta(
      id: '',
      title: '',
      kind: document.kind,
      createdAt: 0,
      updatedAt: 0,
      paper: document.paper,
      brushes: document.brushes,
      book: null,
    );
    paintPagedContent(
      canvas,
      document: sceneMeta,
      page: page,
      images: images,
      vector: vector,
      paintBackground: true,
      paintStrokes: true,
    );
    _staticPicture = recorder.endRecording();
    _staticKey = key;
    _staticRecordCount++;
    widget.onStaticPictureRecorded?.call();
    return _staticPicture!;
  }

  List<_ReaderSearchHighlight> _searchHighlightsFor(PageModel page) {
    final result = controller.bookSearchResult;
    final sourceIndex = page.isNotePage ? null : page.sourceIndex;
    if (result == null || sourceIndex == null) return const [];
    final active = controller.activeSearchMatchIndex;
    final highlights = <_ReaderSearchHighlight>[];
    for (var i = 0; i < result.matches.length; i++) {
      final match = result.matches[i];
      if (match.pageIndex != sourceIndex) continue;
      final isActive = i == active;
      for (final quad in match.quads) {
        highlights.add(_ReaderSearchHighlight(quad: quad, active: isActive));
      }
    }
    return highlights.isEmpty ? const [] : highlights;
  }

  void _handleTap(Offset localPosition, PageModel page) {
    widget.onFocusRequested?.call();
    final scale = widget.pageWidth <= 0 ? 1.0 : widget.pageWidth / page.width;
    if (!scale.isFinite || scale <= 0) {
      widget.onTapBlank();
      return;
    }
    if (localPosition.dx < widget.pageLeft ||
        localPosition.dx > widget.pageLeft + widget.pageWidth ||
        localPosition.dy < 0 ||
        localPosition.dy > widget.pageHeight) {
      widget.onTapBlank();
      return;
    }
    // The page box owns pointers in text-selection mode; taps inside it are
    // handled by the selection listener (links stay active for the hand tool).
    if (controller.tool == EditorTool.textSelect) return;
    final pagePoint = Offset(
      (localPosition.dx - widget.pageLeft) / scale,
      localPosition.dy / scale,
    );
    if (controller.meta.isBook && controller.readerMode) {
      final links = controller.readerLinksForDocumentPage(widget.index);
      if (links.isNotEmpty) {
        final tolerance = 4 / scale;
        for (final link in links.reversed) {
          if (!link.rect.isFinite || link.rect.isEmpty) continue;
          if (link.rect.inflate(tolerance).contains(pagePoint)) {
            _activateLink(link);
            return;
          }
        }
      }
    }
    widget.onTapBlank();
  }

  Widget _wrapTextSelection(Widget child, double scale) {
    // Eager recognition on the page box keeps selection drags from turning
    // into scroll drags while textSelect is active. Only the page box is
    // wrapped: tile gaps, padding, the scrollbar and the hand tool still
    // scroll normally, and switching Hand restores page drag scrolling.
    Offset toPagePoint(Offset local) =>
        Offset(local.dx / scale, local.dy / scale);
    bool isOutside(Offset local) =>
        local.dx < 0 ||
        local.dx > widget.pageWidth ||
        local.dy < 0 ||
        local.dy > widget.pageHeight;
    return MouseRegion(
      cursor: SystemMouseCursors.text,
      child: RawGestureDetector(
        behavior: HitTestBehavior.opaque,
        gestures: <Type, GestureRecognizerFactory>{
          EagerGestureRecognizer:
              GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
                () => EagerGestureRecognizer(),
                (_) {},
              ),
        },
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (event) {
            if (!scale.isFinite || scale <= 0) return;
            widget.onTextSelectPointerDown?.call(
              event.pointer,
              toPagePoint(event.localPosition),
              scale,
              event.kind,
              event.buttons,
            );
          },
          onPointerMove: (event) {
            if (!scale.isFinite || scale <= 0) return;
            widget.onTextSelectPointerMove?.call(
              event.pointer,
              toPagePoint(event.localPosition),
              isOutside(event.localPosition),
            );
          },
          onPointerUp: (event) {
            if (!scale.isFinite || scale <= 0) return;
            widget.onTextSelectPointerUp?.call(
              event.pointer,
              toPagePoint(event.localPosition),
              isOutside(event.localPosition),
            );
          },
          onPointerCancel: (event) {
            widget.onTextSelectPointerCancel?.call(event.pointer);
          },
          child: child,
        ),
      ),
    );
  }

  void _activateLink(BookLink link) {
    if (link.external) {
      widget.onExternalLinkTap?.call(link);
      return;
    }
    if (link.pageIndex == null) return;
    final activeController = controller;
    final onSaveFailure = widget.onSaveFailure;
    unawaited(() async {
      final navigated = await activeController.goToBookLink(link);
      if (!mounted || _disposed) return;
      if (!navigated && activeController.saveStatus == SaveStatus.failed) {
        onSaveFailure?.call();
      }
    }());
  }

  Widget _placeholder(BuildContext context, {required bool error}) {
    final l10n = context.l10n;
    final scheme = Theme.of(context).colorScheme;
    final maxWidth = math.max(80.0, widget.pageWidth - 24);
    return ColoredBox(
      color: error ? scheme.surfaceContainerLow : Colors.white,
      child: ClipRect(
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: SizedBox(
              width: math.min(240, maxWidth),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      error ? Icons.error_outline : Icons.hourglass_empty,
                      size: 32,
                      color: error ? scheme.error : scheme.outline,
                    ),
                    if (error) ...[
                      const SizedBox(height: 8),
                      Text(
                        l10n.errorPageLoadFailed,
                        textAlign: TextAlign.center,
                        maxLines: 3,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 13, color: scheme.onSurface),
                      ),
                      const SizedBox(height: 6),
                      OutlinedButton(
                        key: ValueKey(
                          'reader-page-retry-${widget.controller.documentId}-${widget.summary.id}',
                        ),
                        onPressed: _retry,
                        child: Text(l10n.retry),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final peeked = controller.peekReaderPage(widget.index);
    if (peeked != null) {
      _model = peeked;
      _error = false;
      _loading = false;
    }
    final model = _model;
    final pageLabel = widget.summary.isNotePage
        ? l10n.notePageLabel
        : l10n.sourcePageLabel;
    final pageToken = controller.pageLabelOrNumber(widget.index);
    final semanticsLabel =
        '${l10n.readingProgressFormat(pageToken, controller.pages.length)} · $pageLabel';
    final pageRect = Rect.fromLTWH(
      widget.pageLeft,
      0,
      widget.pageWidth,
      widget.pageHeight,
    );
    Widget pageChild;
    if (model == null) {
      pageChild = KeyedSubtree(
        key: ValueKey(
          _error
              ? 'reader-page-error-${controller.documentId}-${widget.summary.id}'
              : 'reader-page-loading-${controller.documentId}-${widget.summary.id}',
        ),
        child: _placeholder(context, error: _error),
      );
    } else {
      final document = controller.meta;
      final images = _resolveImages(model);
      final vector = controller.readerVectorForPage(model.id);
      final picture = _pictureFor(document, model, images, vector);
      final highlights = _searchHighlightsFor(model);
      final links = controller.meta.isBook && controller.readerMode
          ? controller.readerLinksForDocumentPage(widget.index)
          : const <BookLink>[];
      final scale = widget.pageWidth <= 0
          ? 1.0
          : widget.pageWidth / model.width;
      final isSelectionPage =
          widget.index == controller.pageIndex &&
          controller.page?.id == model.id;
      final hasSelection = isSelectionPage && controller.hasTextSelection;
      final selectionQuads = hasSelection
          ? controller.selectedTextQuads
          : const <TextQuad>[];
      final selectionStart = hasSelection ? controller.selectionStart : null;
      final selectionEnd = hasSelection ? controller.selectionEnd : null;
      pageChild = RepaintBoundary(
        child: Stack(
          fit: StackFit.expand,
          children: [
            CustomPaint(
              key: ValueKey(
                'reader-page-static-${controller.documentId}-${widget.summary.id}',
              ),
              painter: _ReaderStaticPagePainter(
                picture: picture,
                scale: scale,
              ),
            ),
            CustomPaint(
              key: ValueKey(
                'reader-page-overlay-${controller.documentId}-${widget.summary.id}',
              ),
              painter: _ReaderOverlayPainter(
                scale: scale,
                searchHighlights: highlights,
                bookLinks: links,
                showLinkOverlays:
                    controller.meta.isBook && controller.readerMode,
                textSelectionQuads: selectionQuads,
                textSelectionStart: selectionStart,
                textSelectionEnd: selectionEnd,
              ),
            ),
          ],
        ),
      );
      if (controller.tool == EditorTool.textSelect) {
        pageChild = _wrapTextSelection(pageChild, scale);
      }
    }

    return Semantics(
      container: true,
      label: semanticsLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapUp: (details) {
          widget.onFocusRequested?.call();
          if (model == null) {
            widget.onTapBlank();
          } else {
            _handleTap(details.localPosition, model);
          }
        },
        child: SizedBox(
          height: widget.itemHeight,
          width: double.infinity,
          child: Stack(
            children: [
              Positioned(
                left: pageRect.left,
                top: 0,
                width: pageRect.width,
                height: pageRect.height,
                child: pageChild,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ReaderTileSceneKey {
  _ReaderTileSceneKey({
    required this.kind,
    required this.paper,
    required this.brushes,
    required this.page,
    required this.vector,
    required this.imageTokens,
  });

  final DocumentKind kind;
  final PaperSpec paper;
  final BrushSettings brushes;
  final PageModel page;
  final BookVectorPage? vector;
  final List<String> imageTokens;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    if (other is! _ReaderTileSceneKey) return false;
    if (kind != other.kind ||
        !identical(paper, other.paper) ||
        !identical(brushes, other.brushes) ||
        !identical(page, other.page) ||
        !identical(vector, other.vector)) {
      return false;
    }
    if (imageTokens.length != other.imageTokens.length) return false;
    for (var i = 0; i < imageTokens.length; i++) {
      if (imageTokens[i] != other.imageTokens[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    kind,
    identityHashCode(paper),
    identityHashCode(brushes),
    identityHashCode(page),
    identityHashCode(vector),
    Object.hashAll(imageTokens),
  );
}

class _ReaderStaticPagePainter extends CustomPainter {
  const _ReaderStaticPagePainter({
    required this.picture,
    required this.scale,
  });

  final ui.Picture picture;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    if (scale <= 0 || !scale.isFinite) return;
    canvas.save();
    canvas.scale(scale);
    canvas.drawPicture(picture);
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _ReaderStaticPagePainter oldDelegate) =>
      !identical(picture, oldDelegate.picture) || scale != oldDelegate.scale;
}

class _ReaderOverlayPainter extends CustomPainter {
  const _ReaderOverlayPainter({
    required this.scale,
    required this.searchHighlights,
    required this.bookLinks,
    required this.showLinkOverlays,
    this.textSelectionQuads = const <TextQuad>[],
    this.textSelectionStart,
    this.textSelectionEnd,
  });

  final double scale;
  final List<_ReaderSearchHighlight> searchHighlights;
  final List<BookLink> bookLinks;
  final bool showLinkOverlays;
  final List<TextQuad> textSelectionQuads;
  final Offset? textSelectionStart;
  final Offset? textSelectionEnd;

  Path _quadPath(TextQuad quad) {
    return Path()
      ..moveTo(quad.ul.dx, quad.ul.dy)
      ..lineTo(quad.ur.dx, quad.ur.dy)
      ..lineTo(quad.lr.dx, quad.lr.dy)
      ..lineTo(quad.ll.dx, quad.ll.dy)
      ..close();
  }

  @override
  void paint(Canvas canvas, Size size) {
    if (scale <= 0 || !scale.isFinite) return;
    canvas.save();
    canvas.scale(scale);
    _paintSearchHighlights(canvas);
    _paintLinkOverlays(canvas);
    _paintTextSelection(canvas);
    canvas.restore();
  }

  void _paintSearchHighlights(Canvas canvas) {
    if (searchHighlights.isEmpty) return;
    final normalPaint = Paint()
      ..color = const Color(0xFFFFD54F).withValues(alpha: 0.42);
    final activePaint = Paint()
      ..color = const Color(0xFFFFA000).withValues(alpha: 0.58);
    final borderPaint = Paint()
      ..color = const Color(0xFFB4692A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3 / scale;
    for (final highlight in searchHighlights) {
      final path = _quadPath(highlight.quad);
      canvas.drawPath(path, highlight.active ? activePaint : normalPaint);
      if (highlight.active) canvas.drawPath(path, borderPaint);
    }
  }

  void _paintLinkOverlays(Canvas canvas) {
    if (!showLinkOverlays || bookLinks.isEmpty) return;
    final fill = Paint()
      ..color = const Color(0xFF275D8C).withValues(alpha: 0.06);
    final stroke = Paint()
      ..color = const Color(0xFF275D8C).withValues(alpha: 0.32)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0 / scale;
    for (final link in bookLinks) {
      if (link.rect.isEmpty || !link.rect.isFinite) continue;
      final rrect = RRect.fromRectAndRadius(
        link.rect,
        Radius.circular(2 / scale),
      );
      canvas.drawRRect(rrect, fill);
      canvas.drawRRect(rrect, stroke);
    }
  }

  void _paintTextSelection(Canvas canvas) {
    if (textSelectionQuads.isEmpty) return;
    const accent = Color(0xFF275D8C);
    final fill = Paint()..color = accent.withValues(alpha: 0.26);
    for (final quad in textSelectionQuads) {
      canvas.drawPath(_quadPath(quad), fill);
    }
    final handles = textSelectionStart != null && textSelectionEnd != null
        ? (start: textSelectionStart!, end: textSelectionEnd!)
        : (
            start: textSelectionQuads.first.ll,
            end: textSelectionQuads.last.lr,
          );
    final radius = 6.5 / scale;
    final handleFill = Paint()..color = accent;
    final handleBorder = Paint()
      ..color = const Color(0xFFFFFCF5)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.3 / scale;
    for (final point in [handles.start, handles.end]) {
      canvas.drawCircle(point, radius, handleFill);
      canvas.drawCircle(point, radius, handleBorder);
    }
  }

  @override
  bool shouldRepaint(covariant _ReaderOverlayPainter oldDelegate) {
    return scale != oldDelegate.scale ||
        showLinkOverlays != oldDelegate.showLinkOverlays ||
        !listEquals(searchHighlights, oldDelegate.searchHighlights) ||
        !listEquals(bookLinks, oldDelegate.bookLinks) ||
        !listEquals(textSelectionQuads, oldDelegate.textSelectionQuads) ||
        textSelectionStart != oldDelegate.textSelectionStart ||
        textSelectionEnd != oldDelegate.textSelectionEnd;
  }
}
