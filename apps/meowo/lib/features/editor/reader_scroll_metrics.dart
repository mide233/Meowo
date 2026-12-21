part of 'reader_scroll_view.dart';

const double kReaderScrollHorizontalMargin = 16.0;
const double kReaderScrollMaxContentWidth = 920.0;
const double kReaderScrollPageGap = 20.0;
const double kReaderScrollTopPadding = 80.0;
const double kReaderScrollBottomPadding = 80.0;
const double kReaderScrollReadingLineFraction = 0.25;
const double kReaderScrollMinZoom = 1.0;
const double kReaderScrollMaxZoom = 4.0;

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
    this.zoom = 1.0,
  }) : pages = List.unmodifiable(pages) {
    final count = this.pages.length;
    final safeTop = topPadding.isFinite && topPadding >= 0 ? topPadding : 0.0;
    final safeBottom =
        bottomPadding.isFinite && bottomPadding >= 0 ? bottomPadding : 0.0;
    final safeGap = pageGap.isFinite && pageGap >= 0 ? pageGap : 0.0;
    _effectiveZoom = zoom.isFinite && zoom >= kReaderScrollMinZoom
        ? zoom.clamp(kReaderScrollMinZoom, kReaderScrollMaxZoom).toDouble()
        : kReaderScrollMinZoom;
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
  final double zoom;

  late final List<double> _pageHeights;
  late final List<double> _pageOffsets;
  late final double _totalExtent;
  late final double _effectiveTopPadding;
  late final double _effectiveBottomPadding;
  late final double _effectivePageGap;
  late final double _effectiveHorizontalMargin;
  late final double _effectiveZoom;

  int get pageCount => pages.length;

  double get _safeViewportWidth =>
      viewport.width.isFinite && viewport.width > 0 ? viewport.width : 0.0;

  double get pageWidth {
    final width = _safeViewportWidth;
    final available = math.max(1.0, width - _effectiveHorizontalMargin * 2);
    final maxWidth = maxContentWidth.isFinite && maxContentWidth > 0
        ? maxContentWidth
        : available;
    return math.min(available, math.max(1.0, maxWidth)) * _effectiveZoom;
  }

  double get contentWidth => _effectiveZoom <= 1.0
      ? _safeViewportWidth
      : math.max(_safeViewportWidth, pageWidth + _effectiveHorizontalMargin * 2);

  double get pageLeft =>
      math.max(0.0, (contentWidth - pageWidth) / 2);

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
    final width = summary.expandedWidth;
    final height = summary.expandedHeight;
    if (!width.isFinite || !height.isFinite || width <= 0 || height <= 0) {
      return pageWidth * 1.414;
    }
    final ratio = height / width;
    if (!ratio.isFinite || ratio <= 0) return pageWidth * 1.414;
    return pageWidth * ratio.clamp(0.05, 50.0).toDouble();
  }

  double scaleFor(int index) {
    if (index < 0 || index >= pages.length) return 1.0;
    final width = pages[index].expandedWidth;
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

