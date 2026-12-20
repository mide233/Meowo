import 'dart:ui' show Offset, Rect, Size;

import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/features/editor/reader_scroll_view.dart';
import 'package:meowo/features/editor/reader_text_selection.dart';

PageSummary _summary(
  String id,
  int index, {
  double width = 300,
  double height = 400,
  bool note = false,
  int? sourceIndex,
}) {
  return PageSummary(
    id: id,
    index: index,
    width: width,
    height: height,
    background: PageBackground.blank,
    isNotePage: note,
    sourceIndex: sourceIndex,
    sourceAssetId: null,
    hasBody: false,
  );
}

void main() {
  group('ReaderLayout preference', () {
    test('decodes defensively and encodes canonical values', () {
      expect(readerLayoutSettingKey, 'reader.layout');
      expect(decodeReaderLayout(null), ReaderLayout.paged);
      expect(decodeReaderLayout(''), ReaderLayout.paged);
      expect(decodeReaderLayout('paged'), ReaderLayout.paged);
      expect(decodeReaderLayout('scroll'), ReaderLayout.scroll);
      expect(decodeReaderLayout('SCROLL'), ReaderLayout.paged);
      expect(decodeReaderLayout('{bad'), ReaderLayout.paged);
      expect(encodeReaderLayout(ReaderLayout.paged), 'paged');
      expect(encodeReaderLayout(ReaderLayout.scroll), 'scroll');
      // Workspace-global setting: not a per-document reading.* key, so it is
      // never stored in .meowo snapshots and never purged with a document.
      expect(readerLayoutSettingKey.startsWith(readingKeyPrefix), isFalse);
      expect(readerLayoutSettingKey.startsWith(bookmarksKeyPrefix), isFalse);
    });
  });

  group('ReaderScrollMetrics', () {
    test('computes fit-width geometry, gaps, chrome padding and prefix offsets', () {
      final pages = [_summary('p0', 0), _summary('p1', 1, height: 500)];
      final metrics = ReaderScrollMetrics(
        pages: pages,
        viewport: const Size(800, 900),
      );
      expect(metrics.pageWidth, 768);
      expect(metrics.pageLeft, 16);
      expect(metrics.pageGap, kReaderScrollPageGap);
      expect(metrics.topPadding, kReaderScrollTopPadding);
      expect(metrics.bottomPadding, kReaderScrollBottomPadding);
      expect(metrics.extentFor(0), closeTo(768 * 400 / 300, 1e-9));
      expect(metrics.extentFor(1), closeTo(768 * 500 / 300, 1e-9));
      expect(metrics.offsetForPage(0), kReaderScrollTopPadding);
      expect(
        metrics.offsetForPage(1),
        closeTo(kReaderScrollTopPadding + 768 * 400 / 300 + kReaderScrollPageGap, 1e-9),
      );
      expect(
        metrics.totalExtent,
        closeTo(
          kReaderScrollTopPadding +
              metrics.extentFor(0) +
              kReaderScrollPageGap +
              metrics.extentFor(1) +
              kReaderScrollBottomPadding,
          1e-9,
        ),
      );
      expect(
        metrics.maxScrollExtent,
        closeTo(metrics.totalExtent - 900, 1e-9),
      );
      expect(metrics.scaleFor(0), closeTo(768 / 300, 1e-9));
    });

    test('caps content width and centers wide landscape viewports', () {
      final metrics = ReaderScrollMetrics(
        pages: [_summary('p0', 0)],
        viewport: const Size(1400, 600),
      );
      expect(metrics.pageWidth, kReaderScrollMaxContentWidth);
      expect(metrics.pageLeft, closeTo((1400 - kReaderScrollMaxContentWidth) / 2, 1e-9));
    });

    test('handles variable page sizes with inverse page point mapping', () {
      final pages = [
        _summary('p0', 0, width: 300, height: 400),
        _summary('p1', 1, width: 600, height: 300),
        _summary('p2', 2, width: 250, height: 500, note: true),
      ];
      final metrics = ReaderScrollMetrics(
        pages: pages,
        viewport: const Size(800, 900),
      );
      for (var i = 0; i < pages.length; i++) {
        final top = metrics.offsetForPage(i);
        final height = metrics.extentFor(i);
        expect(metrics.pageAtScrollOffset(top), i);
        expect(metrics.pageAtScrollOffset(top + height / 2), i);
        if (i + 1 < pages.length) {
          final next = metrics.offsetForPage(i + 1);
          expect(next, greaterThan(top + height));
          expect(metrics.pageAtScrollOffset(next), i + 1);
        }
        final scale = metrics.scaleFor(i);
        final point = const Offset(30, 50);
        final mapped = metrics.offsetForPagePoint(i, point);
        expect(mapped.dx, closeTo(metrics.pageLeft + 30 * scale, 1e-9));
        expect(mapped.dy, closeTo(top + 50 * scale, 1e-9));
        // Inverse consistency: the global y maps back to the same page and the
        // local page point round-trips within the page band.
        expect(metrics.pageAtScrollOffset(mapped.dy.clamp(top, top + height - 0.001)), i);
        expect((mapped.dx - metrics.pageLeft) / scale, closeTo(point.dx, 1e-9));
        expect((mapped.dy - top) / scale, closeTo(point.dy, 1e-9));
      }
    });

    test('visibleRange and anchor handle short landscape viewports, gaps and boundaries', () {
      final pages = [
        for (var i = 0; i < 4; i++) _summary('p$i', i, width: 600, height: 100),
      ];
      final metrics = ReaderScrollMetrics(
        pages: pages,
        viewport: const Size(640, 340),
      );
      final pageHeight = metrics.extentFor(0);
      expect(pageHeight, closeTo(metrics.pageWidth / 6, 1e-9));
      expect(metrics.visibleRange(0).first, 0);
      expect(metrics.visibleRange(0).last, greaterThanOrEqualTo(1));
      // Top-aligned viewport keeps the first page as the anchor even when a
      // page is shorter than the reading line.
      expect(metrics.anchorPageForScrollOffset(0), 0);
      final secondTop = metrics.offsetForPage(1);
      expect(metrics.anchorPageForScrollOffset(secondTop), 1);
      final lastTop = metrics.offsetForPage(pages.length - 1);
      expect(metrics.anchorPageForScrollOffset(lastTop), pages.length - 1);
      final clamped = metrics.maxScrollExtent;
      expect(metrics.visibleRange(clamped).last, pages.length - 1);
      // An offset inside a gap still resolves to the preceding page band.
      final gapOffset = metrics.offsetForPage(0) + pageHeight + 1;
      expect(metrics.pageAtScrollOffset(gapOffset), 0);
    });

    test('serves 1 to 2000 pages deterministically with O(log n) lookups', () {
      final single = ReaderScrollMetrics(
        pages: [_summary('only', 0, width: 200, height: 100)],
        viewport: const Size(500, 300),
      );
      expect(single.pageAtScrollOffset(0), 0);
      expect(single.pageAtScrollOffset(single.totalExtent * 4), 0);
      expect(single.visibleRange(0), (first: 0, last: 0));
      expect(single.anchorPageForScrollOffset(0), 0);

      final pages = [
        for (var i = 0; i < 2000; i++)
          _summary('p$i', i, height: 360 + (i % 3) * 20),
      ];
      final metrics = ReaderScrollMetrics(
        pages: pages,
        viewport: const Size(700, 500),
      );
      expect(metrics.pageCount, 2000);
      for (final index in [0, 1, 17, 500, 1000, 1999]) {
        final top = metrics.offsetForPage(index);
        expect(metrics.pageAtScrollOffset(top), index);
        expect(metrics.pageAtScrollOffset(top + metrics.extentFor(index) / 2), index);
        final range = metrics.visibleRange(top);
        expect(range.first, lessThanOrEqualTo(index));
        expect(range.last, greaterThanOrEqualTo(index));
        expect(metrics.anchorPageForScrollOffset(top), index);
      }
      // Rotating/resizing only changes width-derived geometry deterministically.
      final rotated = ReaderScrollMetrics(
        pages: pages,
        viewport: const Size(500, 700),
      );
      expect(rotated.pageWidth, 500 - 32);
      expect(rotated.pageWidth, lessThan(metrics.pageWidth));
      expect(rotated.offsetForPage(1000), lessThan(metrics.offsetForPage(1000)));
      expect(rotated.pageAtScrollOffset(rotated.offsetForPage(1999)), 1999);
    });

    test('empty page lists are safe', () {
      final metrics = ReaderScrollMetrics(
        pages: const [],
        viewport: const Size(400, 600),
      );
      expect(metrics.pageAtScrollOffset(0), 0);
      expect(metrics.visibleRange(0), (first: -1, last: -1));
      expect(metrics.offsetForPage(0), metrics.topPadding);
      expect(metrics.extentFor(0), 0);
      expect(metrics.offsetForPagePoint(0, Offset.zero), Offset.zero);
      expect(metrics.contentExtent, 0);
      expect(metrics.itemOffsetFor(0), 0);
      expect(metrics.itemExtentFor(0), 0);
    });

    test('short wide pages clamp the bottom anchor to the last page and item mapping is binary-search safe', () {
      final pages = [
        for (var i = 0; i < 5; i++)
          _summary('wide-$i', i, width: 800, height: 450),
      ];
      final metrics = ReaderScrollMetrics(
        pages: pages,
        viewport: const Size(360, 800),
      );
      expect(metrics.pageWidth, 328);
      final pageHeight = metrics.extentFor(0);
      expect(pageHeight, closeTo(328 * 450 / 800, 1e-9));
      final maxExtent = metrics.maxScrollExtent;
      expect(maxExtent, lessThan(metrics.offsetForPage(2)));
      expect(metrics.offsetForPage(4), greaterThan(maxExtent));
      expect(metrics.anchorPageForScrollOffset(maxExtent), 4);
      expect(metrics.anchorPageForScrollOffset(maxExtent - 0.5), 4);
      expect(metrics.anchorPageForScrollOffset(0), 0);
      expect(metrics.anchorPageForScrollOffset(maxExtent - 40), lessThan(4));

      // Item layout offsets exclude chrome padding while page offsets include
      // it, and the custom sliver binary search agrees with page ranges.
      expect(metrics.itemOffsetFor(0), 0);
      expect(metrics.itemOffsetFor(1), closeTo(pageHeight + metrics.pageGap, 1e-9));
      expect(
        metrics.offsetForPage(1),
        closeTo(metrics.topPadding + metrics.itemOffsetFor(1), 1e-9),
      );
      expect(
        metrics.contentExtent,
        closeTo(5 * pageHeight + 4 * metrics.pageGap, 1e-9),
      );
      expect(metrics.itemOffsetFor(5), closeTo(metrics.contentExtent, 1e-9));
      expect(metrics.firstItemIndexForOffset(0), 0);
      expect(metrics.lastItemIndexForOffset(0), 0);
      for (var i = 0; i < 5; i++) {
        final start = metrics.itemOffsetFor(i);
        final end = metrics.itemOffsetFor(i + 1);
        expect(metrics.firstItemIndexForOffset(start + 1), i);
        expect(metrics.lastItemIndexForOffset(start + 1), i);
        expect(metrics.firstItemIndexForOffset(end - 0.01), i);
        expect(metrics.lastItemIndexForOffset(end - 0.01), i);
      }
      expect(metrics.firstItemIndexForOffset(metrics.contentExtent + 50), 4);
      expect(metrics.lastItemIndexForOffset(metrics.contentExtent + 50), 4);
    });

    test('zero, NaN and infinite dimensions never leak non-finite metrics', () {
      final cases = <({Size viewport, List<PageSummary> pages})>[
        (
          viewport: Size.zero,
          pages: [_summary('zero', 0, width: 0, height: 0)],
        ),
        (
          viewport: const Size(double.nan, double.infinity),
          pages: [
            _summary('nan', 0, width: double.nan, height: double.nan),
            _summary('neg', 1, width: -10, height: -20),
          ],
        ),
        (
          viewport: const Size(360, 800),
          pages: [
            _summary('bad', 0, width: double.infinity, height: 0),
          ],
        ),
      ];
      for (final item in cases) {
        final metrics = ReaderScrollMetrics(
          pages: item.pages,
          viewport: item.viewport,
          horizontalMargin: double.nan,
          maxContentWidth: double.infinity,
          pageGap: double.nan,
          topPadding: double.nan,
          bottomPadding: double.negativeInfinity,
        );
        expect(metrics.pageWidth.isFinite, isTrue);
        expect(metrics.pageWidth, greaterThan(0));
        expect(metrics.pageLeft.isFinite, isTrue);
        expect(metrics.totalExtent.isFinite, isTrue);
        expect(metrics.contentExtent.isFinite, isTrue);
        expect(metrics.maxScrollExtent.isFinite, isTrue);
        expect(metrics.extentFor(0).isFinite, isTrue);
        expect(metrics.offsetForPage(0).isFinite, isTrue);
        expect(metrics.pageAtScrollOffset(double.nan), 0);
        expect(metrics.pageAtScrollOffset(double.infinity), isA<int>());
        expect(metrics.visibleRange(double.nan), (first: -1, last: -1));
        expect(metrics.anchorPageForScrollOffset(double.nan), 0);
        expect(metrics.offsetForPagePoint(0, const Offset(double.nan, 0)), Offset.zero);
        expect(metrics.offsetForPagePoint(0, Offset.zero).dx.isFinite, isTrue);
      }
    });

    test('offsetForPagePointAtReadingLine places points at the reading line and clamps edges', () {
      final pages = [
        _summary('p0', 0, width: 300, height: 400),
        _summary('p1', 1, width: 300, height: 400),
      ];
      final metrics = ReaderScrollMetrics(
        pages: pages,
        viewport: const Size(800, 900),
      );
      final scale = metrics.scaleFor(0);
      const point = Offset(120, 180);
      final expected = metrics.offsetForPagePoint(0, point).dy -
          metrics.viewport.height * kReaderScrollReadingLineFraction;
      expect(
        metrics.offsetForPagePointAtReadingLine(0, point),
        closeTo(expected, 1e-9),
      );
      // A point near the top of the first page clamps to zero.
      expect(
        metrics.offsetForPagePointAtReadingLine(0, const Offset(50, 0)),
        0.0,
      );
      // A point near the bottom of the last page clamps to maxScrollExtent.
      expect(
        metrics.offsetForPagePointAtReadingLine(
          1,
          const Offset(50, 400),
        ),
        closeTo(metrics.maxScrollExtent, 1e-9),
      );
      // Non-finite inputs and time fractions fall back to the page top.
      expect(
        metrics.offsetForPagePointAtReadingLine(
          1,
          const Offset(double.nan, 10),
        ),
        closeTo(metrics.offsetForPage(1), 1e-9),
      );
      expect(
        metrics.offsetForPagePointAtReadingLine(
          1,
          const Offset(20, 20),
          lineFraction: double.nan,
        ),
        closeTo(
          metrics.offsetForPagePoint(1, const Offset(20, 20)).dy -
              metrics.viewport.height * kReaderScrollReadingLineFraction,
          1e-9,
        ),
      );
      expect(metrics.offsetForPagePointAtReadingLine(-1, point), 0);
      expect(metrics.offsetForPagePointAtReadingLine(9, point), 0);
      expect(scale, greaterThan(0));
    });

    test('readerSearchMatchPagePoint uses the first valid quad bounds center and rejects invalid quads', () {
      TextQuad quad(Rect rect) => TextQuad(
        ul: rect.topLeft,
        ur: rect.topRight,
        ll: rect.bottomLeft,
        lr: rect.bottomRight,
      );
      final first = quad(const Rect.fromLTWH(10, 20, 40, 10));
      final second = quad(const Rect.fromLTWH(100, 200, 30, 20));
      final match = BookSearchMatch(
        pageIndex: 0,
        snippet: 'Alpha',
        quads: [first, second],
      );
      expect(readerSearchMatchPagePoint(match), first.bounds.center);
      expect(
        readerSearchMatchPagePoint(
          BookSearchMatch(pageIndex: 0, snippet: 'stored'),
        ),
        isNull,
      );
      final invalid = BookSearchMatch(
        pageIndex: 0,
        snippet: 'bad',
        quads: [
          TextQuad(
            ul: const Offset(double.nan, 0),
            ur: const Offset(1, 0),
            ll: const Offset(0, 1),
            lr: const Offset(1, 1),
          ),
          quad(const Rect.fromLTWH(0, 0, 0, 0)),
        ],
      );
      expect(readerSearchMatchPagePoint(invalid), isNull);
      // A later valid quad is used when an earlier one is malformed.
      final mixed = BookSearchMatch(
        pageIndex: 0,
        snippet: 'mixed',
        quads: [
          TextQuad(
            ul: const Offset(0, double.infinity),
            ur: const Offset(1, 0),
            ll: const Offset(0, 1),
            lr: const Offset(1, 1),
          ),
          second,
        ],
      );
      expect(readerSearchMatchPagePoint(mixed), second.bounds.center);
    });
  });

  group('reader text selection hit testing', () {
    PageTextLine line(
      String text, {
      double left = 10,
      double top = 10,
      double charWidth = 10,
      double fontSize = 12,
    }) {
      final chars = <PageTextChar>[];
      var x = left;
      for (final rune in text.runes) {
        final c = String.fromCharCode(rune);
        chars.add(
          PageTextChar(
            c: c,
            quad: TextQuad(
              ul: Offset(x, top),
              ur: Offset(x + charWidth, top),
              ll: Offset(x, top + fontSize),
              lr: Offset(x + charWidth, top + fontSize),
            ),
          ),
        );
        x += charWidth;
      }
      return PageTextLine(
        text: text,
        bbox: Rect.fromLTRB(left, top, x, top + fontSize),
        fontSize: fontSize,
        chars: chars,
      );
    }

    test('flattens in reading order and matches paged tolerance and scoring', () {
      final first = line('AB', top: 10);
      final second = line('CD', top: 30);
      final lines = [first, second];
      final flat = flattenReaderTextLines(lines);
      expect(flat.map((glyph) => glyph.char.c).join(), 'ABCD');
      expect(flat[2].lineIndex, 1);
      expect(flat[2].charIndex, 0);
      expect(readerTextHitTolerance(first), closeTo(9.6, 1e-9));
      expect(readerTextHitTolerance(line('x', fontSize: 4)), 6.0);

      // Inside a char hits that char.
      expect(
        hitTestReaderTextLines(lines, first.chars[0].quad.center),
        0,
      );
      // Within tolerance of the shared edge prefers the closer center.
      final edgePoint = Offset(20, 16);
      expect(hitTestReaderTextLines(lines, edgePoint), 0);
      // Tolerance is max(6, fontSize * 0.8): 8 px from a 10pt line misses.
      final small = line('A', fontSize: 10);
      expect(
        hitTestReaderTextLines(
          [small],
          small.chars[0].quad.lr + const Offset(8.1, 0),
        ),
        isNull,
      );
      expect(
        hitTestReaderTextLines(
          [small],
          small.chars[0].quad.lr + const Offset(7.5, 0),
        ),
        isNotNull,
      );
      // Nearest boundary wins before center distance.
      final wide = line('AB', charWidth: 30, fontSize: 20);
      final nearLeft = Offset(wide.chars[0].quad.lr.dx - 1, 30);
      expect(hitTestReaderTextLines([wide], nearLeft), 0);
      expect(
        hitTestReaderTextLines([wide], const Offset(double.nan, 0)),
        isNull,
      );
      expect(hitTestReaderTextLines(const [], Offset.zero), isNull);
    });
  });
}
