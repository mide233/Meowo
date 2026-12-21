import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:meowo/core/meowo_core.dart';
import 'package:meowo/core/models.dart';
import 'package:meowo/data/repository.dart';
import 'package:meowo/data/save_batch.dart';
import 'package:meowo/features/editor/asset_cache.dart';
import 'package:meowo/features/editor/book_vector.dart';
import 'package:meowo/features/editor/editor_controller.dart';
import 'package:meowo/features/editor/ink_geometry.dart';
import 'package:meowo/features/editor/page_painter.dart';
import 'package:meowo/features/editor/page_thumbnail_cache.dart';
import 'package:meowo/features/editor/reader_scroll_view.dart';
import 'package:meowo/l10n/l10n.dart';

const String _redSvg =
    '<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10">'
    '<rect width="10" height="10" fill="#ff0000"/></svg>';

const String _onePixelPngBase64 =
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4nGP4z8DwHwAFAAH/iZk9HQAAAABJRU5ErkJggg==';

Future<ui.Image> _makeTestImage({int size = 2}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, size.toDouble(), size.toDouble()),
    ui.Paint()..color = const ui.Color(0xFFFF0000),
  );
  final picture = recorder.endRecording();
  try {
    return await picture.toImage(size, size);
  } finally {
    picture.dispose();
  }
}

typedef _AssetFixture = ({
  Directory dir,
  MeowoCore core,
  MeowoRepository repository,
  String docId,
  List<AssetInfo> assets,
});

class _ExtractControlRepository extends MeowoRepository {
  _ExtractControlRepository({required super.core, required super.libraryRoot});

  final List<({String documentId, String assetId, String targetPath})>
      extractRequests = [];
  Future<({String path, int size, String mime})> Function(
    String documentId,
    String assetId,
    String targetPath,
  )? extractHandler;

  @override
  Future<({String path, int size, String mime})> extractAssetAsync(
    String documentId,
    String assetId,
    String targetPath,
  ) {
    extractRequests.add(
      (documentId: documentId, assetId: assetId, targetPath: targetPath),
    );
    final handler = extractHandler;
    if (handler != null) return handler(documentId, assetId, targetPath);
    return extractViaSuper(documentId, assetId, targetPath);
  }

  Future<({String path, int size, String mime})> extractViaSuper(
    String documentId,
    String assetId,
    String targetPath,
  ) => super.extractAssetAsync(documentId, assetId, targetPath);

  @override
  ({String path, int size, String mime}) extractAsset(
    String documentId,
    String assetId,
    String targetPath,
  ) {
    throw StateError('sync extractAsset must not be called');
  }
}

class _ScrollPerfRepository extends MeowoRepository {
  _ScrollPerfRepository({
    required super.core,
    required super.libraryRoot,
    required this.opened,
  }) {
    for (final summary in opened.pages) {
      models[summary.id] = PageModel(
        id: summary.id,
        index: summary.index,
        width: summary.width,
        height: summary.height,
        background: summary.background,
        isNotePage: summary.isNotePage,
        sourceIndex: summary.sourceIndex,
        sourceAssetId: null,
        body: null,
        layers: [
          PageLayer(
            id: '${summary.id}-layer',
            index: 0,
            name: '',
            visible: true,
            locked: false,
            opacity: 1,
            elements: const [],
          ),
        ],
      );
    }
  }

  @override
  bool get supportsNativeRgbaRender => false;

  final DocumentOpenResult opened;
  final Map<String, PageModel> models = {};
  final Map<String, String> settings = {};
  int svgRequests = 0;
  int saveCalls = 0;
  int getPageCalls = 0;
  BookSearchResult? searchResult;

  @override
  String? getSetting(String key) => settings[key];

  @override
  void setSetting(String key, String? value) {
    if (value == null) {
      settings.remove(key);
    } else {
      settings[key] = value;
    }
  }

  @override
  DocumentOpenResult openDocument(String id) => opened;

  @override
  PageModel getPage(String documentId, {String? pageId, int? pageIndex}) {
    getPageCalls++;
    final resolved = pageId ?? opened.pages[pageIndex!].id;
    return models[resolved]!;
  }

  @override
  int saveDocument(String documentId, SaveBatch batch) {
    saveCalls++;
    return 1;
  }

  @override
  Future<Map<int, String>> renderBookPagesSvg(
    String documentId,
    List<int> pageIndexes,
  ) {
    svgRequests++;
    return Future.value(const {});
  }

  @override
  Future<BookReaderInfo> getBookReaderInfo(String documentId) async =>
      BookReaderInfo(
        available: true,
        pageCount: opened.document.book?.pageCount ?? 0,
      );

  @override
  Future<BookPageReaderBatch> getBookPageReaderData(
    String documentId,
    List<int> pageIndexes,
  ) async =>
      BookPageReaderBatch(
        pages: [
          for (final index in pageIndexes)
            BookPageReaderData(
              index: index,
              width: 300,
              height: 400,
              lines: [
                PageTextLine(
                  text: 'Text',
                  bbox: ui.Rect.fromLTWH(10, 10, 60, 18),
                  fontSize: 16,
                  chars: [
                    for (var i = 0; i < 4; i++)
                      PageTextChar(
                        c: 'Text'[i],
                        quad: TextQuad(
                          ul: ui.Offset(10 + i * 15, 10),
                          ur: ui.Offset(25 + i * 15, 10),
                          ll: ui.Offset(10 + i * 15, 28),
                          lr: ui.Offset(25 + i * 15, 28),
                        ),
                      ),
                  ],
                ),
              ],
            ),
        ],
      );

  @override
  Future<BookSearchResult> searchBookText(
    String documentId,
    String query,
  ) async =>
      searchResult ?? BookSearchResult(query: query);
}

Future<_AssetFixture> _assetFixture(
  int count, {
  MeowoRepository Function(MeowoCore core, String root)? repositoryFactory,
}) async {
  final dir = await Directory.systemTemp.createTemp('meowo-perf-');
  MeowoCore? core;
  try {
    core = await MeowoCore.open(dir.path);
    final repository =
        repositoryFactory?.call(core, dir.path) ??
        MeowoRepository(core: core, libraryRoot: dir.path);
    final created = repository.createDocument(
      title: 'Performance assets',
      kind: DocumentKind.paged,
    );
    final docId = created.document.id;
    final pngFile = File('${dir.path}/pixel.png')
      ..writeAsBytesSync(base64Decode(_onePixelPngBase64));
    final assets = <AssetInfo>[];
    for (var i = 0; i < count; i++) {
      assets.add(
        await repository.addAssetFromFile(
          docId,
          pngFile.path,
          name: 'pixel-$i.png',
          kind: 'image',
        ),
      );
    }
    return (
      dir: dir,
      core: core,
      repository: repository,
      docId: docId,
      assets: assets,
    );
  } catch (_) {
    core?.close();
    try {
      await dir.delete(recursive: true);
    } catch (_) {}
    rethrow;
  }
}

Future<void> _disposeAssetFixture(_AssetFixture fixture) async {
  fixture.core.close();
  try {
    await fixture.dir.delete(recursive: true);
  } catch (_) {}
}

Future<Uint8List> _renderPixels(
  void Function(ui.Canvas canvas) paint, {
  int width = 96,
  int height = 64,
}) async {
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder);
  canvas.drawRect(
    ui.Rect.fromLTWH(0, 0, width.toDouble(), height.toDouble()),
    ui.Paint()..color = const ui.Color(0xFFFFFFFF),
  );
  paint(canvas);
  final picture = recorder.endRecording();
  final image = await picture.toImage(width, height);
  try {
    final data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
    return data!.buffer.asUint8List();
  } finally {
    image.dispose();
    picture.dispose();
  }
}

/// Frozen copy of the pre-optimization stroke loop used to prove pixel parity.
void _referencePaintStrokeElement(
  ui.Canvas canvas, {
  required List<ui.Offset> points,
  required List<double> pressures,
  required ui.Color color,
  required double width,
  required bool highlighter,
  required double opacity,
  required List<ui.Offset> curve,
}) {
  if (points.isEmpty || opacity <= 0 || width <= 0) return;
  final paint = ui.Paint()
    ..color = highlighter
        ? color.withValues(alpha: (0.38 * opacity).clamp(0.0, 1.0))
        : color.withValues(alpha: opacity.clamp(0.0, 1.0))
    ..style = ui.PaintingStyle.stroke
    ..strokeCap = ui.StrokeCap.round
    ..strokeJoin = ui.StrokeJoin.round;
  if (points.length == 1) {
    final raw = pressures.isNotEmpty ? pressures.first : 1.0;
    final pressure = applyPressureCurve(raw, curve);
    canvas.drawCircle(
      points.first,
      width * (0.45 + pressure * 0.85) * 0.5,
      paint..style = ui.PaintingStyle.fill,
    );
    return;
  }
  for (var i = 1; i < points.length; i++) {
    final p = pressures.length > i ? pressures[i] : 1.0;
    final start = pressures.length > i - 1 ? pressures[i - 1] : p;
    final pressure =
        ((applyPressureCurve(p, curve) + applyPressureCurve(start, curve)) / 2)
            .clamp(0.05, 1.0)
            .toDouble();
    paint.strokeWidth = width * (0.45 + pressure * 0.85);
    canvas.drawLine(points[i - 1], points[i], paint);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'PageThumbnailCache is a true LRU and touches on hit and peek',
    () async {
      final cache = PageThumbnailCache(maxEntries: 2);
      var calls = 0;
      Future<Uint8List?> load(String key, int value) {
        return cache.load(key, () async {
          calls++;
          return Uint8List.fromList([value]);
        });
      }

      expect(await load('a', 1), [1]);
      expect(await load('b', 2), [2]);
      expect(calls, 2);
      expect(cache.length, 2);
      expect(cache.keys.toList(), ['a', 'b']);

      expect(cache.peek('a'), [1]);
      expect(cache.keys.toList(), ['b', 'a']);

      expect(await load('c', 3), [3]);
      expect(cache.peek('b'), isNull);
      expect(cache.containsKey('a'), isTrue);
      expect(cache.length, 2);

      // A cached load is a hit and refreshes recency too.
      expect(await load('a', 9), [1]);
      expect(calls, 3);
      expect(cache.keys.toList(), ['c', 'a']);
      expect(await load('d', 4), [4]);
      expect(cache.peek('c'), isNull);
      expect(cache.containsKey('a'), isTrue);
      expect(cache.containsKey('d'), isTrue);
      expect(cache.length, 2);
    },
  );

  test(
    'PageThumbnailCache invalidate discards cached and stale in-flight entries',
    () async {
      final cache = PageThumbnailCache(maxEntries: 4);
      expect(await cache.load('p1', () async => Uint8List.fromList([1])), [1]);
      cache.invalidatePage('p1');
      expect(cache.peek('p1'), isNull);
      expect(await cache.load('p1', () async => Uint8List.fromList([2])), [2]);

      final started = Completer<void>();
      final gate = Completer<void>();
      final stale = cache.load('p2', () async {
        started.complete();
        await gate.future;
        return Uint8List.fromList([10]);
      });
      await started.future;
      expect(cache.isPending('p2'), isTrue);
      cache.invalidate('p2');
      expect(cache.isPending('p2'), isFalse);
      final fresh = cache.load('p2', () async => Uint8List.fromList([20]));
      gate.complete();
      expect(await stale, isNull);
      expect(await fresh, [20]);
      expect(cache.peek('p2'), [20]);
      expect(cache.isPending('p2'), isFalse);

      cache.invalidateKeys(['p1', 'p2']);
      expect(cache.length, 0);
    },
  );

  test('PageThumbnailCache clear keeps in-flight bytes uncached and errors propagate', () async {
    final cache = PageThumbnailCache();
    await expectLater(
      cache.load('boom', () async => throw StateError('boom')),
      throwsStateError,
    );
    await Future<void>.delayed(Duration.zero);
    expect(cache.isPending('boom'), isFalse);

    final started = Completer<void>();
    final gate = Completer<void>();
    final first = cache.load('k', () async {
      started.complete();
      await gate.future;
      return Uint8List.fromList([1]);
    });
    await started.future;
    cache.clear();
    final second = cache.load('k', () async => Uint8List.fromList([2]));
    gate.complete();
    expect(await first, [1]);
    expect(await second, [2]);
    expect(cache.peek('k'), [2]);
  });

  test(
    'PageThumbnailCache drops queued work invalidated before it runs',
    () async {
      final cache = PageThumbnailCache();
      final started = Completer<void>();
      final gate = Completer<void>();
      final blocker = cache.load('block', () async {
        started.complete();
        await gate.future;
        return Uint8List.fromList([0]);
      });
      await started.future;
      var ran = false;
      final queued = cache.load('queued', () async {
        ran = true;
        return Uint8List.fromList([1]);
      });
      cache.invalidate('queued');
      gate.complete();
      expect(await blocker, [0]);
      expect(await queued, isNull);
      expect(ran, isFalse);
      expect(cache.peek('queued'), isNull);
      expect(cache.isPending('queued'), isFalse);
    },
  );

  test('PageThumbnailCache rejects invalid capacity and returns null for missing peek', () {
    expect(() => PageThumbnailCache(maxEntries: 0), throwsArgumentError);
    expect(() => PageThumbnailCache(maxEntries: -2), throwsArgumentError);
    final cache = PageThumbnailCache();
    expect(cache.peek('missing'), isNull);
    expect(cache.length, 0);
    expect(cache.keys, isEmpty);
  });

  test('PageThumbnailCache deduplicates concurrent loads per key', () async {
    final cache = PageThumbnailCache();
    final started = Completer<void>();
    final gate = Completer<void>();
    var calls = 0;
    Future<Uint8List?> task() async {
      calls++;
      if (!started.isCompleted) started.complete();
      await gate.future;
      return Uint8List.fromList([7]);
    }

    final first = cache.load('k', task);
    final second = cache.load('k', task);
    await started.future;
    expect(calls, 1);
    expect(cache.isPending('k'), isTrue);
    gate.complete();
    expect(await first, [7]);
    expect(await second, [7]);
    expect(calls, 1);
    expect(cache.isPending('k'), isFalse);
    expect(cache.peek('k'), [7]);
  });

  test(
    'PageThumbnailCache stale throwing tasks do not poison replacement loads',
    () async {
      for (final invalidateFirst in [false, true]) {
        final cache = PageThumbnailCache();
        final started = Completer<void>();
        final gate = Completer<void>();
        final first = cache.load('k', () async {
          if (!started.isCompleted) started.complete();
          await gate.future;
          throw StateError('stale');
        });
        await started.future;
        if (invalidateFirst) {
          cache.invalidate('k');
        } else {
          cache.clear();
        }
        final second = cache.load('k', () async => Uint8List.fromList([5]));
        gate.complete();
        await expectLater(first, throwsStateError);
        expect(await second, [5]);
        expect(cache.peek('k'), [5]);
        expect(cache.isPending('k'), isFalse);
      }
    },
  );

  test(
    'BookVectorCache keeps a bounded LRU and restores repeated visits',
    () async {
      var parses = 0;
      final cache = BookVectorCache(
        maxEntries: 3,
        retireGrace: const Duration(milliseconds: 20),
        loader: (svg) async {
          parses++;
          return loadBookVectorPage(svg);
        },
      );
      addTearDown(cache.dispose);

      Future<BookVectorPage?> visit(String key) async {
        cache.retain({key});
        return cache.load(key, _redSvg);
      }

      final a = await visit('a');
      final b = await visit('b');
      final c = await visit('c');
      expect(a, isNotNull);
      expect(b, isNotNull);
      expect(c, isNotNull);
      expect(parses, 3);
      expect(cache.activeCount, 1);
      expect(cache.retiredCount, 2);
      expect(cache.cachedCount, 3);
      expect(cache['a'], isNull);
      expect(cache.isRetired('a'), isTrue);
      expect(cache.isRetired('b'), isTrue);

      expect(await visit('a'), same(a));
      expect(await visit('b'), same(b));
      expect(await visit('c'), same(c));
      expect(parses, 3);
      expect(cache.cachedCount, 3);

      await visit('d');
      expect(parses, 4);
      expect(cache.cachedCount, 3);
      expect(cache.isRetired('a'), isFalse);
      expect(cache.isRetired('b'), isTrue);
      expect(cache.isRetired('c'), isTrue);
      expect(cache.activeCount, 1);

      await Future<void>.delayed(const Duration(milliseconds: 60));
      expect(a!.isDisposed, isTrue);
      expect(b!.isDisposed, isFalse);
      expect(c!.isDisposed, isFalse);
      expect(await visit('b'), same(b));
      expect(parses, 4);
    },
  );

  test(
    'BookVectorCache discards a stale in-flight page when retain changes',
    () async {
      final started = Completer<void>();
      final gate = Completer<void>();
      BookVectorPage? produced;
      final cache = BookVectorCache(
        loader: (svg) async {
          started.complete();
          await gate.future;
          produced = await loadBookVectorPage(svg);
          return produced;
        },
      );
      addTearDown(cache.dispose);

      cache.retain({'a'});
      final future = cache.load('a', _redSvg);
      await started.future;
      expect(cache.isPending('a'), isTrue);
      cache.retain({'b'});
      gate.complete();
      expect(await future, isNull);
      expect(produced, isNotNull);
      expect(produced!.isDisposed, isTrue);
      expect(cache['a'], isNull);
      expect(cache.isRetired('a'), isFalse);
      expect(cache.pendingCount, 0);
      expect(cache.cachedCount, 0);
    },
  );

  test(
    'BookVectorCache explicit load joins a stale pending load and succeeds',
    () async {
      final started = Completer<void>();
      final gate = Completer<void>();
      var parses = 0;
      final cache = BookVectorCache(
        loader: (svg) async {
          parses++;
          if (!started.isCompleted) started.complete();
          await gate.future;
          return loadBookVectorPage(svg);
        },
      );
      addTearDown(cache.dispose);

      cache.retain({'a'});
      final first = cache.load('a', _redSvg);
      await started.future;
      cache.retain({'b'});
      final second = cache.load('a', _redSvg);
      gate.complete();
      final one = await first;
      final two = await second;
      expect(one, isNotNull);
      expect(two, same(one));
      expect(parses, 1);
      expect(cache.isRetired('a'), isTrue);
      expect(cache.pendingCount, 0);
      expect(cache.cachedCount, 1);
    },
  );

  test('BookVectorCache bounds direct loads and active pages', () async {
    var parses = 0;
    final cache = BookVectorCache(
      maxEntries: 2,
      retireGrace: const Duration(milliseconds: 20),
      loader: (svg) async {
        parses++;
        return loadBookVectorPage(svg);
      },
    );
    addTearDown(cache.dispose);

    final a = await cache.load('a', _redSvg);
    final b = await cache.load('b', _redSvg);
    final c = await cache.load('c', _redSvg);
    expect(parses, 3);
    expect(cache.activeCount, 2);
    expect(cache.cachedCount, 2);
    expect(cache['a'], isNull);
    expect(cache['b'], same(b));
    expect(cache['c'], same(c));
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(a!.isDisposed, isTrue);
    expect(b!.isDisposed, isFalse);
    expect(c!.isDisposed, isFalse);

    cache.retain({'b', 'c', 'd'});
    final d = await cache.load('d', _redSvg);
    expect(parses, 4);
    expect(cache.cachedCount, lessThanOrEqualTo(2));
    expect(cache.activeCount, lessThanOrEqualTo(2));
    expect(cache['d'], same(d));
  });

  test('BookVectorCache deduplicates concurrent same-key loads', () async {
    final started = Completer<void>();
    final gate = Completer<void>();
    var parses = 0;
    final cache = BookVectorCache(
      loader: (svg) async {
        parses++;
        if (!started.isCompleted) started.complete();
        await gate.future;
        return loadBookVectorPage(svg);
      },
    );
    addTearDown(cache.dispose);

    cache.retain({'a'});
    final first = cache.load('a', _redSvg);
    final second = cache.load('a', _redSvg);
    await started.future;
    expect(parses, 1);
    expect(cache.isPending('a'), isTrue);
    expect(cache.pendingCount, 1);
    gate.complete();
    final one = await first;
    final two = await second;
    expect(one, isNotNull);
    expect(two, same(one));
    expect(parses, 1);
    expect(cache.pendingCount, 0);
  });

  test('BookVectorCache discards an in-flight page after dispose', () async {
    final started = Completer<void>();
    final gate = Completer<void>();
    final lateProduced = <BookVectorPage>[];
    final cache = BookVectorCache(
      loader: (svg) async {
        if (!started.isCompleted) started.complete();
        await gate.future;
        final page = await loadBookVectorPage(svg);
        if (page != null) lateProduced.add(page);
        return page;
      },
    );

    cache.retain({'a', 'b'});
    final first = cache.load('a', _redSvg);
    final second = cache.load('b', _redSvg);
    await started.future;
    expect(cache.pendingCount, 2);
    cache.dispose();
    expect(await first.timeout(const Duration(seconds: 2)), isNull);
    expect(await second.timeout(const Duration(seconds: 2)), isNull);
    expect(cache.isDisposed, isTrue);
    expect(cache.pendingCount, 0);
    expect(cache.cachedCount, 0);
    gate.complete();
    final deadline = DateTime.now().add(const Duration(seconds: 2));
    while (lateProduced.length < 2 && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(lateProduced, hasLength(2));
    expect(lateProduced.every((page) => page.isDisposed), isTrue);
    expect(await cache.load('a', _redSvg), isNull);
  });

  test('BookVectorCache stale failures do not poison retry and transient errors retry', () async {
    for (final throwError in [false, true]) {
      final started = Completer<void>();
      final gate = Completer<void>();
      var calls = 0;
      final cache = BookVectorCache(
        loader: (svg) async {
          calls++;
          if (calls == 1) {
            started.complete();
            await gate.future;
            if (throwError) throw StateError('transient');
            return null;
          }
          return loadBookVectorPage(svg);
        },
      );
      addTearDown(cache.dispose);

      cache.retain({'a'});
      final first = cache.load('a', _redSvg);
      await started.future;
      cache.retain({'b'});
      gate.complete();
      expect(await first, isNull);
      expect(cache.isUnavailable('a'), isFalse);
      cache.retain({'a'});
      final page = await cache.load('a', _redSvg);
      expect(page, isNotNull);
      expect(calls, 2);
    }

    final transientStarted = Completer<void>();
    final transientGate = Completer<void>();
    var transientCalls = 0;
    final transientCache = BookVectorCache(
      loader: (svg) async {
        transientCalls++;
        if (transientCalls == 1) {
          transientStarted.complete();
          await transientGate.future;
          throw StateError('transient');
        }
        return loadBookVectorPage(svg);
      },
    );
    addTearDown(transientCache.dispose);
    transientCache.retain({'a'});
    final failing = transientCache.load('a', _redSvg);
    await transientStarted.future;
    transientGate.complete();
    expect(await failing, isNull);
    expect(transientCache.isUnavailable('a'), isFalse);
    expect(await transientCache.load('a', _redSvg), isNotNull);
    expect(transientCalls, 2);

    final parseNullCache = BookVectorCache(loader: (svg) async => null);
    addTearDown(parseNullCache.dispose);
    parseNullCache.retain({'a'});
    expect(await parseNullCache.load('a', _redSvg), isNull);
    expect(parseNullCache.isUnavailable('a'), isTrue);
  });

  test(
    'BookVectorCache dispose cancels timers and disposes retired pages',
    () async {
      final pages = <String, BookVectorPage?>{};
      final cache = BookVectorCache(
        maxEntries: 2,
        retireGrace: const Duration(milliseconds: 100),
        loader: (svg) async => loadBookVectorPage(svg),
      );
      pages['a'] = await cache.load('a', _redSvg);
      pages['b'] = await cache.load('b', _redSvg);
      cache.retain({'c'});
      final c = await cache.load('c', _redSvg);
      pages['c'] = c;
      expect(cache.activeCount, 1);
      expect(cache.retiredCount, 1);
      expect(cache.isRetired('b'), isTrue);
      expect(pages['a']!.isDisposed, isFalse);
      cache.dispose();
      expect(pages.values.every((page) => page!.isDisposed), isTrue);
      expect(cache.activeCount, 0);
      expect(cache.retiredCount, 0);
      await Future<void>.delayed(const Duration(milliseconds: 130));
      expect(pages.values.every((page) => page!.isDisposed), isTrue);
    },
  );

  test(
    'AssetImageCache discards stale desired loads and keeps explicit loads',
    () async {
      final fixture = await _assetFixture(2);
      addTearDown(() => _disposeAssetFixture(fixture));
      final assets = fixture.assets;
      final decodeStarted = Completer<void>();
      final decodeGate = Completer<void>();
      ui.Image? decodedBeforeGate;
      final cache = AssetImageCache(
        repository: fixture.repository,
        documentId: fixture.docId,
        maxConcurrentLoads: 2,
        decodeFile: (file) async {
          if (!decodeStarted.isCompleted) decodeStarted.complete();
          await decodeGate.future;
          final image = await _makeTestImage();
          decodedBeforeGate = image;
          return image;
        },
      );
      addTearDown(cache.dispose);

      cache.retain({assets[0].id});
      final stale = cache.loadMany([assets[0].id]);
      await decodeStarted.future;
      expect(cache.isPending(assets[0].id), isTrue);
      cache.retain({assets[1].id});
      decodeGate.complete();
      expect(await stale, isEmpty);
      expect(decodedBeforeGate, isNotNull);
      expect(decodedBeforeGate!.debugDisposed, isTrue);
      expect(cache.hasImage(assets[0].id), isFalse);
      expect(cache.peek(assets[0].id), isNull);
      expect(cache.isPending(assets[0].id), isFalse);

      // Explicit loads for an asset that was not in the desired set (e.g. a
      // freshly picked image before the page references it) must still succeed.
      final explicit = await cache.load(assets[0].id);
      expect(explicit, isNotNull);
      expect(cache.hasImage(assets[0].id), isTrue);
    },
  );

  test(
    'AssetImageCache preserves pinned lease loads when desired changes',
    () async {
      final fixture = await _assetFixture(2);
      addTearDown(() => _disposeAssetFixture(fixture));
      final assets = fixture.assets;
      final started = Completer<void>();
      final gate = Completer<void>();
      final cache = AssetImageCache(
        repository: fixture.repository,
        documentId: fixture.docId,
        decodeFile: (file) async {
          if (!started.isCompleted) started.complete();
          await gate.future;
          return _makeTestImage();
        },
      );
      addTearDown(cache.dispose);

      cache.retain({assets[0].id});
      final leaseFuture = cache.loadManyLease([assets[0].id]);
      await started.future;
      cache.retain({assets[1].id});
      gate.complete();
      final lease = await leaseFuture;
      expect(lease.images, contains(assets[0].id));
      expect(cache.hasImage(assets[0].id), isTrue);
      lease.release();
      expect(lease.released, isTrue);
      expect(cache.hasImage(assets[0].id), isFalse);
      expect(cache.peek(assets[0].id), isNull);
    },
  );

  test('AssetImageCache bounds concurrent decodes', () async {
    final fixture = await _assetFixture(4);
    addTearDown(() => _disposeAssetFixture(fixture));
    final twoStarted = Completer<void>();
    final release = Completer<void>();
    var active = 0;
    var peak = 0;
    final cache = AssetImageCache(
      repository: fixture.repository,
      documentId: fixture.docId,
      maxConcurrentLoads: 2,
      decodeFile: (file) async {
        active++;
        if (active > peak) peak = active;
        if (active == 2 && !twoStarted.isCompleted) twoStarted.complete();
        try {
          await release.future;
          return await _makeTestImage();
        } finally {
          active--;
        }
      },
    );
    addTearDown(cache.dispose);

    final loads = [for (final asset in fixture.assets) cache.load(asset.id)];
    await twoStarted.future;
    await Future<void>.delayed(Duration.zero);
    expect(active, 2);
    expect(peak, 2);
    release.complete();
    final images = await Future.wait(loads);
    expect(images.every((image) => image != null), isTrue);
    expect(peak, 2);
    expect(active, 0);
    expect(cache.entryCount, fixture.assets.length);
  });

  test(
    'AssetImageCache explicit load joins a stale pending preload and succeeds',
    () async {
      final fixture = await _assetFixture(2);
      addTearDown(() => _disposeAssetFixture(fixture));
      final assets = fixture.assets;
      final started = Completer<void>();
      final gate = Completer<void>();
      var calls = 0;
      final cache = AssetImageCache(
        repository: fixture.repository,
        documentId: fixture.docId,
        maxConcurrentLoads: 1,
        decodeFile: (file) async {
          calls++;
          if (calls == 1) {
            started.complete();
            await gate.future;
          }
          return _makeTestImage();
        },
      );
      addTearDown(cache.dispose);

      cache.retain({assets[0].id});
      final preload = cache.loadMany([assets[0].id]);
      await started.future;
      cache.retain({assets[1].id});
      final explicit = cache.load(assets[0].id);
      gate.complete();
      final explicitImage = await explicit;
      expect(explicitImage, isNotNull);
      final preloadImages = await preload;
      expect(preloadImages, contains(assets[0].id));
      expect(cache.isPending(assets[0].id), isFalse);
      expect(calls, 1);
    },
  );

  test('AssetImageCache load+load repro survives retain change', () async {
    final fixture = await _assetFixture(2);
    addTearDown(() => _disposeAssetFixture(fixture));
    final asset = fixture.assets[0];
    final started = Completer<void>();
    final gate = Completer<void>();
    var calls = 0;
    final cache = AssetImageCache(
      repository: fixture.repository,
      documentId: fixture.docId,
      decodeFile: (file) async {
        calls++;
        if (calls == 1) {
          started.complete();
          await gate.future;
        }
        return _makeTestImage();
      },
    );
    addTearDown(cache.dispose);

    cache.retain({asset.id});
    final first = cache.load(asset.id);
    await started.future;
    cache.retain({fixture.assets[1].id});
    final second = cache.load(asset.id);
    gate.complete();
    expect(await first, isNotNull);
    expect(await second, isNotNull);
    expect(calls, 1);
  });

  test('AssetImageCache skips stale queued preloads before extraction or decode (maxConcurrentLoads=1)', () async {
    final fixture = await _assetFixture(3);
    addTearDown(() => _disposeAssetFixture(fixture));
    final assets = fixture.assets;
    final started = Completer<void>();
    final gate = Completer<void>();
    var calls = 0;
    final cache = AssetImageCache(
      repository: fixture.repository,
      documentId: fixture.docId,
      maxConcurrentLoads: 1,
      decodeFile: (file) async {
        calls++;
        if (calls == 1) {
          started.complete();
          await gate.future;
        }
        return _makeTestImage();
      },
    );
    addTearDown(cache.dispose);

    cache.retain({assets[0].id, assets[1].id, assets[2].id});
    final active = cache.load(assets[0].id);
    await started.future;
    final preloadB = cache.loadMany([assets[1].id]);
    final preloadC = cache.loadMany([assets[2].id]);
    expect(cache.isPending(assets[1].id), isTrue);
    expect(cache.isPending(assets[2].id), isTrue);
    cache.retain({assets[0].id, assets[2].id});
    gate.complete();

    expect(await active, isNotNull);
    expect(await preloadB, isEmpty);
    expect((await preloadC).keys, contains(assets[2].id));
    expect(calls, 2);
    expect(cache.hasImage(assets[1].id), isFalse);
    expect(cache.hasImage(assets[2].id), isTrue);
    final staleFile = File(
      '${Directory.systemTemp.path}${Platform.pathSeparator}'
      'meowo-assets-${fixture.docId}${Platform.pathSeparator}'
      '${assets[1].id}.bin',
    );
    expect(staleFile.existsSync(), isFalse);
  });

  test('AssetImageCache dispose resolves pending futures promptly and defers cache dir cleanup', () async {
    final fixture = await _assetFixture(2);
    addTearDown(() => _disposeAssetFixture(fixture));
    final assets = fixture.assets;
    final started = Completer<void>();
    final gate = Completer<void>();
    final decoded = <ui.Image>[];
    var calls = 0;
    final cache = AssetImageCache(
      repository: fixture.repository,
      documentId: fixture.docId,
      maxConcurrentLoads: 1,
      decodeFile: (file) async {
        calls++;
        if (calls == 1) {
          started.complete();
          await gate.future;
        }
        final image = await _makeTestImage();
        decoded.add(image);
        return image;
      },
    );
    addTearDown(cache.dispose);

    cache.retain({assets[0].id, assets[1].id});
    final active = cache.loadMany([assets[0].id]);
    await started.future;
    final queued = cache.loadMany([assets[1].id]);
    expect(cache.isPending(assets[1].id), isTrue);
    final cacheDir = Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}'
      'meowo-assets-${fixture.docId}',
    );
    expect(cacheDir.existsSync(), isTrue);
    cache.dispose();
    expect(await active.timeout(const Duration(seconds: 2)), isEmpty);
    expect(await queued.timeout(const Duration(seconds: 2)), isEmpty);
    expect(cacheDir.existsSync(), isTrue);

    gate.complete();
    final deadline = DateTime.now().add(const Duration(seconds: 2));
    while (decoded.isEmpty && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(decoded, hasLength(1));
    while ((!decoded.single.debugDisposed || cacheDir.existsSync()) &&
        DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(decoded.single.debugDisposed, isTrue);
    expect(cacheDir.existsSync(), isFalse);
    expect(calls, 1);
  });

  test('AssetImageCache keeps pinned entries across eviction and honors concurrent leases', () async {
    final fixture = await _assetFixture(3);
    addTearDown(() => _disposeAssetFixture(fixture));
    final assets = fixture.assets;
    final cache = AssetImageCache(
      repository: fixture.repository,
      documentId: fixture.docId,
      maxEntries: 2,
      decodeFile: (file) => _makeTestImage(),
    );
    addTearDown(cache.dispose);

    cache.retain({assets[0].id, assets[1].id, assets[2].id});
    final lease1 = await cache.loadManyLease([assets[0].id]);
    final lease2 = await cache.loadManyLease([assets[0].id]);
    expect(cache.hasImage(assets[0].id), isTrue);
    await cache.load(assets[1].id);
    await cache.load(assets[2].id);
    expect(cache.hasImage(assets[0].id), isTrue);
    expect(cache.hasImage(assets[1].id), isFalse);
    expect(cache.hasImage(assets[2].id), isTrue);

    lease1.release();
    cache.retain({assets[2].id});
    expect(cache.hasImage(assets[0].id), isTrue);
    expect(cache.hasImage(assets[2].id), isTrue);
    lease2.release();
    expect(cache.hasImage(assets[0].id), isFalse);
    expect(cache.hasImage(assets[2].id), isTrue);
    lease2.release();
  });

  test('AssetImageCache retired restore cancels its disposal timer', () async {
    final fixture = await _assetFixture(1);
    addTearDown(() => _disposeAssetFixture(fixture));
    final asset = fixture.assets[0];
    final cache = AssetImageCache(
      repository: fixture.repository,
      documentId: fixture.docId,
      maxEntries: 4,
      retireGrace: const Duration(milliseconds: 50),
      decodeFile: (file) => _makeTestImage(),
    );
    addTearDown(cache.dispose);

    cache.retain({asset.id});
    final image = await cache.load(asset.id);
    expect(image, isNotNull);
    expect(cache.hasImage(asset.id), isTrue);
    cache.retain(const {});
    expect(cache.hasImage(asset.id), isFalse);
    expect(cache.peek(asset.id), isNull);
    final restored = await cache.load(asset.id);
    expect(restored, same(image));
    expect(cache.hasImage(asset.id), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 90));
    expect(cache.hasImage(asset.id), isTrue);
    expect(image!.debugDisposed, isFalse);
  });

  test('AssetImageCache real failures are cached while stale failures do not poison retries', () async {
    final fixture = await _assetFixture(1);
    addTearDown(() => _disposeAssetFixture(fixture));
    final asset = fixture.assets[0];

    var failureCalls = 0;
    final failureCache = AssetImageCache(
      repository: fixture.repository,
      documentId: fixture.docId,
      decodeFile: (file) async {
        failureCalls++;
        throw StateError('decode failed');
      },
    );
    addTearDown(failureCache.dispose);
    expect(await failureCache.load(asset.id), isNull);
    expect(failureCalls, 1);
    expect(await failureCache.load(asset.id), isNull);
    expect(failureCalls, 1);
    expect(failureCache.hasImage(asset.id), isFalse);

    final started = Completer<void>();
    final gate = Completer<void>();
    var staleCalls = 0;
    final staleCache = AssetImageCache(
      repository: fixture.repository,
      documentId: fixture.docId,
      maxConcurrentLoads: 1,
      decodeFile: (file) async {
        staleCalls++;
        if (staleCalls == 1) {
          started.complete();
          await gate.future;
          throw StateError('stale decode failed');
        }
        return _makeTestImage();
      },
    );
    addTearDown(staleCache.dispose);
    staleCache.retain({asset.id});
    final stale = staleCache.loadMany([asset.id]);
    await started.future;
    staleCache.retain(const {});
    gate.complete();
    expect(await stale, isEmpty);
    expect(staleCalls, 1);
    final retry = await staleCache.load(asset.id);
    expect(retry, isNotNull);
    expect(staleCalls, 2);
    expect(staleCache.hasImage(asset.id), isTrue);
  });

  test('AssetImageCache uses async extraction inside the limiter slot', () async {
    late _ExtractControlRepository control;
    final fixture = await _assetFixture(
      1,
      repositoryFactory: (core, root) {
        control = _ExtractControlRepository(core: core, libraryRoot: root);
        return control;
      },
    );
    addTearDown(() => _disposeAssetFixture(fixture));
    final asset = fixture.assets.single;
    final cache = AssetImageCache(
      repository: fixture.repository,
      documentId: fixture.docId,
      decodeFile: (file) => _makeTestImage(),
    );
    addTearDown(cache.dispose);

    final image = await cache.load(asset.id);
    expect(image, isNotNull);
    expect(cache.hasImage(asset.id), isTrue);
    expect(control.extractRequests, hasLength(1));
    expect(control.extractRequests.single.documentId, fixture.docId);
    expect(control.extractRequests.single.assetId, asset.id);
    expect(control.extractRequests.single.targetPath, endsWith('${asset.id}.bin'));
    expect(File(control.extractRequests.single.targetPath).existsSync(), isTrue);
  });

  test('AssetImageCache async extraction respects the concurrency limiter', () async {
    late _ExtractControlRepository control;
    final fixture = await _assetFixture(
      2,
      repositoryFactory: (core, root) {
        control = _ExtractControlRepository(core: core, libraryRoot: root);
        return control;
      },
    );
    addTearDown(() => _disposeAssetFixture(fixture));
    final assets = fixture.assets;
    final started = Completer<void>();
    final gate = Completer<void>();
    var active = 0;
    var peak = 0;
    control.extractHandler = (documentId, assetId, targetPath) async {
      active++;
      if (active > peak) peak = active;
      if (!started.isCompleted) started.complete();
      try {
        if (assetId == assets[0].id) await gate.future;
        return await control.extractViaSuper(documentId, assetId, targetPath);
      } finally {
        active--;
      }
    };
    final cache = AssetImageCache(
      repository: fixture.repository,
      documentId: fixture.docId,
      maxConcurrentLoads: 1,
      decodeFile: (file) => _makeTestImage(),
    );
    addTearDown(cache.dispose);

    final first = cache.loadMany([assets[0].id]);
    await started.future;
    final second = cache.loadMany([assets[1].id]);
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(control.extractRequests, hasLength(1));
    expect(cache.isPending(assets[1].id), isTrue);
    gate.complete();
    final results = await Future.wait([first, second]);
    expect(results[0].keys, contains(assets[0].id));
    expect(results[1].keys, contains(assets[1].id));
    expect(control.extractRequests, hasLength(2));
    expect(peak, 1);
  });

  test('AssetImageCache stale async extraction does not cache or poison retries', () async {
    late _ExtractControlRepository control;
    final fixture = await _assetFixture(
      1,
      repositoryFactory: (core, root) {
        control = _ExtractControlRepository(core: core, libraryRoot: root);
        return control;
      },
    );
    addTearDown(() => _disposeAssetFixture(fixture));
    final asset = fixture.assets.single;
    final started = Completer<void>();
    final gate = Completer<void>();
    control.extractHandler = (documentId, assetId, targetPath) async {
      if (!started.isCompleted) started.complete();
      await gate.future;
      return control.extractViaSuper(documentId, assetId, targetPath);
    };
    final cache = AssetImageCache(
      repository: fixture.repository,
      documentId: fixture.docId,
      maxConcurrentLoads: 1,
      decodeFile: (file) => _makeTestImage(),
    );
    addTearDown(cache.dispose);

    cache.retain({asset.id});
    final stale = cache.loadMany([asset.id]);
    await started.future;
    expect(cache.isPending(asset.id), isTrue);
    cache.retain(const {});
    gate.complete();
    expect(await stale, isEmpty);
    expect(cache.hasImage(asset.id), isFalse);
    expect(cache.isPending(asset.id), isFalse);

    control.extractHandler = null;
    final loaded = await cache.load(asset.id);
    expect(loaded, isNotNull);
    expect(cache.hasImage(asset.id), isTrue);
    expect(control.extractRequests, hasLength(1));
  });

  test('AssetImageCache stale async extraction failure does not poison retry', () async {
    late _ExtractControlRepository control;
    final fixture = await _assetFixture(
      1,
      repositoryFactory: (core, root) {
        control = _ExtractControlRepository(core: core, libraryRoot: root);
        return control;
      },
    );
    addTearDown(() => _disposeAssetFixture(fixture));
    final asset = fixture.assets.single;
    final started = Completer<void>();
    final gate = Completer<void>();
    control.extractHandler = (documentId, assetId, targetPath) async {
      if (!started.isCompleted) started.complete();
      await gate.future;
      throw StateError('stale extract failed');
    };
    final cache = AssetImageCache(
      repository: fixture.repository,
      documentId: fixture.docId,
      maxConcurrentLoads: 1,
      decodeFile: (file) => _makeTestImage(),
    );
    addTearDown(cache.dispose);

    cache.retain({asset.id});
    final stale = cache.loadMany([asset.id]);
    await started.future;
    cache.retain(const {});
    gate.complete();
    expect(await stale, isEmpty);
    expect(cache.isPending(asset.id), isFalse);
    expect(cache.hasImage(asset.id), isFalse);

    control.extractHandler = null;
    final loaded = await cache.load(asset.id);
    expect(loaded, isNotNull);
    expect(control.extractRequests, hasLength(2));
    expect(cache.hasImage(asset.id), isTrue);
  });

  test('AssetImageCache dispose waits for async extraction before deleting cache dir', () async {
    late _ExtractControlRepository control;
    final fixture = await _assetFixture(
      1,
      repositoryFactory: (core, root) {
        control = _ExtractControlRepository(core: core, libraryRoot: root);
        return control;
      },
    );
    addTearDown(() => _disposeAssetFixture(fixture));
    final asset = fixture.assets.single;
    final started = Completer<void>();
    final gate = Completer<void>();
    var decodeCalls = 0;
    control.extractHandler = (documentId, assetId, targetPath) async {
      if (!started.isCompleted) started.complete();
      await gate.future;
      return control.extractViaSuper(documentId, assetId, targetPath);
    };
    final cache = AssetImageCache(
      repository: fixture.repository,
      documentId: fixture.docId,
      maxConcurrentLoads: 1,
      decodeFile: (file) async {
        decodeCalls++;
        return _makeTestImage();
      },
    );
    cache.retain({asset.id});
    final pending = cache.loadMany([asset.id]);
    await started.future;
    final cacheDir = Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}'
      'meowo-assets-${fixture.docId}',
    );
    expect(cacheDir.existsSync(), isTrue);
    cache.dispose();
    expect(await pending.timeout(const Duration(seconds: 2)), isEmpty);
    expect(cacheDir.existsSync(), isTrue);
    gate.complete();
    final deadline = DateTime.now().add(const Duration(seconds: 2));
    while (cacheDir.existsSync() && DateTime.now().isBefore(deadline)) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    expect(cacheDir.existsSync(), isFalse);
    expect(decodeCalls, 0);
  });

  test('plainTextFromMarkdown keeps its output after regex hoisting', () {
    expect(
      plainTextFromMarkdown(
        '# Heading\n**bold** __u__ ~~s~~ `code` [label](https://example.com)',
      ),
      'Heading\nbold u s code label',
    );
    expect(plainTextFromMarkdown('a\n```dart\nb'), 'a\nb');
    expect(plainTextFromMarkdown('# One\ntext\n### Three'), 'One\ntext\nThree');
    expect(plainTextFromMarkdown('`a` and `b`'), 'a and b');
    expect(plainTextFromMarkdown('before\n```dart'), 'before\n');
    expect(plainTextFromMarkdown('before\n```'), 'before\n');
  });

  test(
    'paintStrokeElement and paintStroke keep pixel-identical rendering',
    () async {
      const points = [
        ui.Offset(8, 12),
        ui.Offset(30, 45),
        ui.Offset(62, 20),
        ui.Offset(88, 52),
      ];
      const pressures = [0.2, 0.9, 0.4, 1.0];
      final curves = <List<ui.Offset>>[
        BrushSettings.defaultCurve,
        const [
          ui.Offset(0.6, 0.8),
          ui.Offset(0.1, 0.2),
          ui.Offset(1.0, 0.95),
          ui.Offset(0.3, 0.4),
        ],
      ];
      final blank = await _renderPixels((canvas) {});
      for (final curve in curves) {
        final brushes = BrushSettings(penCurve: curve, highlighterCurve: curve);
        for (final highlighter in [false, true]) {
          final color = highlighter
              ? const ui.Color(0xFFFFEB3B)
              : const ui.Color(0xFF1F2933);
          final stroke = StrokeElement(
            id: 'stroke',
            color: color,
            width: 8,
            opacity: 0.9,
            highlighter: highlighter,
            points: [
              for (var i = 0; i < points.length; i++)
                StrokePoint(points[i], pressures[i]),
            ],
          );
          final direct = await _renderPixels(
            (canvas) => paintStrokeElement(
              canvas,
              points: points,
              pressures: pressures,
              color: color,
              width: 8,
              highlighter: highlighter,
              opacity: 0.9,
              curve: curve,
            ),
          );
          final viaElement = await _renderPixels(
            (canvas) => paintStroke(canvas, stroke, 1.0, brushes),
          );
          expect(direct, isNot(orderedEquals(blank)));
          expect(viaElement, orderedEquals(direct));
          if (highlighter) {
            // Single-path highlighter (0xFFFFEB3B, B=59) over white (B=255)
            // at alpha = 0.38 * 0.9 = 0.342 yields B ≈ 188 everywhere;
            // double-stacked joint beading would drop B to ~142.
            final minExpectedBlue = (59 * 0.342 + 255 * (1 - 0.342)).floor() - 3;
            var minObservedBlue = 255;
            for (var i = 2; i < direct.length; i += 4) {
              if (direct[i] < minObservedBlue) minObservedBlue = direct[i];
            }
            expect(minObservedBlue, lessThan(255));
            expect(minObservedBlue, greaterThanOrEqualTo(minExpectedBlue));
          }
        }
      }

      const singlePoint = [ui.Offset(40, 30)];
      const singlePressure = [0.65];
      const singleColor = ui.Color(0xFF000000);
      final singleExpected = await _renderPixels(
        (canvas) => _referencePaintStrokeElement(
          canvas,
          points: singlePoint,
          pressures: singlePressure,
          color: singleColor,
          width: 10,
          highlighter: false,
          opacity: 1,
          curve: BrushSettings.defaultCurve,
        ),
      );
      final singleActual = await _renderPixels(
        (canvas) => paintStrokeElement(
          canvas,
          points: singlePoint,
          pressures: singlePressure,
          color: singleColor,
          width: 10,
          highlighter: false,
          opacity: 1,
          curve: BrushSettings.defaultCurve,
        ),
      );
      expect(singleActual, orderedEquals(singleExpected));
    },
  );

  test('painter stroke edge cases draw nothing or match reference', () async {
    final blank = await _renderPixels((canvas) {});
    const color = ui.Color(0xFF1F2933);
    const points = [ui.Offset(10, 12), ui.Offset(50, 30), ui.Offset(80, 50)];
    const pressures = [0.4, 0.8, 1.0];

    for (final width in [0.0, -3.0]) {
      final actual = await _renderPixels(
        (canvas) => paintStrokeElement(
          canvas,
          points: points,
          pressures: pressures,
          color: color,
          width: width,
          highlighter: false,
          opacity: 1,
          curve: BrushSettings.defaultCurve,
        ),
      );
      expect(actual, orderedEquals(blank));
    }
    for (final opacity in [0.0, -0.5]) {
      final actual = await _renderPixels(
        (canvas) => paintStrokeElement(
          canvas,
          points: points,
          pressures: pressures,
          color: color,
          width: 8,
          highlighter: true,
          opacity: opacity,
          curve: BrushSettings.defaultCurve,
        ),
      );
      expect(actual, orderedEquals(blank));
    }
    final empty = await _renderPixels(
      (canvas) => paintStrokeElement(
        canvas,
        points: const [],
        pressures: const [1],
        color: color,
        width: 8,
        highlighter: false,
        opacity: 1,
        curve: BrushSettings.defaultCurve,
      ),
    );
    expect(empty, orderedEquals(blank));
    final emptyStroke = await _renderPixels(
      (canvas) => paintStroke(
        canvas,
        StrokeElement(
          id: 'empty',
          color: color,
          width: 8,
          opacity: 1,
          highlighter: false,
          points: const [],
        ),
        1,
        BrushSettings.defaults(),
      ),
    );
    expect(emptyStroke, orderedEquals(blank));
    final zeroWidthStroke = await _renderPixels(
      (canvas) => paintStroke(
        canvas,
        StrokeElement(
          id: 'zero-width',
          color: color,
          width: 0,
          opacity: 1,
          highlighter: false,
          points: const [
            StrokePoint(ui.Offset(10, 10)),
            StrokePoint(ui.Offset(60, 40)),
          ],
        ),
        1,
        BrushSettings.defaults(),
      ),
    );
    expect(zeroWidthStroke, orderedEquals(blank));

    for (final shortPressures in <List<double>>[
      const [],
      const [0.3],
      const [0.2, 0.9],
    ]) {
      final padded = [
        for (var i = 0; i < points.length; i++)
          i < shortPressures.length ? shortPressures[i] : 1.0,
      ];
      final expected = await _renderPixels(
        (canvas) => paintStrokeElement(
          canvas,
          points: points,
          pressures: padded,
          color: color,
          width: 8,
          highlighter: true,
          opacity: 0.8,
          curve: BrushSettings.defaultCurve,
        ),
      );
      final actual = await _renderPixels(
        (canvas) => paintStrokeElement(
          canvas,
          points: points,
          pressures: shortPressures,
          color: color,
          width: 8,
          highlighter: true,
          opacity: 0.8,
          curve: BrushSettings.defaultCurve,
        ),
      );
      expect(actual, orderedEquals(expected));
    }

    const single = [ui.Offset(40, 30)];
    final curves = <List<ui.Offset>>[
      BrushSettings.defaultCurve,
      const [ui.Offset(0.8, 0.9), ui.Offset(0.2, 0.1), ui.Offset(1.0, 0.7)],
      const <ui.Offset>[],
      const [ui.Offset(0.5, 0.5)],
    ];
    for (final curve in curves) {
      for (final singlePressures in <List<double>>[
        const [],
        const [0.65],
      ]) {
        for (final highlighter in [false, true]) {
          final expected = await _renderPixels(
            (canvas) => _referencePaintStrokeElement(
              canvas,
              points: single,
              pressures: singlePressures,
              color: color,
              width: 10,
              highlighter: highlighter,
              opacity: 0.9,
              curve: curve,
            ),
          );
          final actual = await _renderPixels(
            (canvas) => paintStrokeElement(
              canvas,
              points: single,
              pressures: singlePressures,
              color: color,
              width: 10,
              highlighter: highlighter,
              opacity: 0.9,
              curve: curve,
            ),
          );
          expect(actual, orderedEquals(expected));
        }
      }
    }
  });

  testWidgets('continuous scroll 500 pages mounts only nearby tiles and stays bounded', (tester) async {
    tester.view.physicalSize = const Size(800, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() {
      tester.view.resetPhysicalSize();
      tester.view.resetDevicePixelRatio();
    });
    final dir = await tester.runAsync(
      () => Directory.systemTemp.createTemp('meowo-scroll-perf-'),
    );
    final core = await tester.runAsync(() => MeowoCore.open(dir!.path));
    addTearDown(() async {
      try {
        await dir!.delete(recursive: true);
      } catch (_) {}
    });
    addTearDown(() => core!.close());

    final summaries = [
      for (var i = 0; i < 500; i++)
        PageSummary(
          id: 'perf-page-$i',
          index: i,
          width: 300,
          height: 400,
          background: PageBackground.blank,
          isNotePage: false,
          sourceIndex: i,
          sourceAssetId: null,
          hasBody: false,
        ),
    ];
    final meta = DocumentMeta(
      id: 'perf-doc',
      title: 'Synthetic 500',
      kind: DocumentKind.book,
      createdAt: 0,
      updatedAt: 0,
      paper: PaperSpec.forRequest(),
      brushes: BrushSettings.defaults(),
      book: const BookInfo(
        format: 'pdf',
        mime: 'application/pdf',
        assetId: 'source',
        pageCount: 500,
        title: 'Synthetic 500',
        author: '',
        vector: 'svg',
        vectorFallbackReason: '',
        encrypted: false,
      ),
    );
    final opened = DocumentOpenResult(document: meta, pages: summaries);
    final repo = _ScrollPerfRepository(
      core: core!,
      libraryRoot: dir!.path,
      opened: opened,
    );
    repo.settings[readerLayoutSettingKey] = 'scroll';
    final controller = EditorController(
      repository: repo,
      opened: opened,
      readOnly: false,
    );
    addTearDown(controller.dispose);

    // Metrics stay deterministic and fast across 500 pages.
    final metrics = ReaderScrollMetrics(
      pages: summaries,
      viewport: const Size(800, 900),
    );
    final watch = Stopwatch()..start();
    var checksum = 0;
    for (var i = 0; i < 500; i++) {
      checksum += metrics.pageAtScrollOffset(metrics.offsetForPage(i));
    }
    final metricsMicros = watch.elapsedMicroseconds;
    expect(checksum, 500 * 499 ~/ 2);
    expect(metrics.pageCount, 500);

    await controller.initialize();
    expect(controller.readerLayout, ReaderLayout.scroll);
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: ListenableBuilder(
            listenable: controller,
            builder: (context, _) => ReaderScrollView(controller: controller),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final state = tester.state<ReaderScrollViewState>(find.byType(ReaderScrollView));
    expect(find.byType(ReaderPageTile), findsWidgets);
    expect(find.byType(ReaderPageTile).evaluate().length, lessThan(10));
    expect(state.debugMountedTileCount, lessThan(10));
    expect(controller.debugReaderPageCacheLength, lessThanOrEqualTo(16));
    expect(controller.debugReaderVectorBatchRequests, lessThanOrEqualTo(2));
    expect(controller.debugReaderVectorInFlight, 0);
    expect(controller.debugReaderWindowUpdates, lessThanOrEqualTo(2));
    expect(state.debugMetrics!.pageCount, 500);
    expect(state.debugTileBuildCount, lessThan(10));
    expect(state.debugBuiltPageIndexes.any((index) => index > 5), isFalse);
    expect(controller.debugReaderPageLoads, lessThan(10));
    expect(repo.getPageCalls, lessThan(10));

    // Scrolling within the current page produces no controller notifications,
    // no document saves and no extra vector batches.
    final notificationsBefore = <int>[];
    void countNotify() => notificationsBefore.add(1);
    controller.addListener(countNotify);
    final windowUpdatesBefore = controller.debugReaderWindowUpdates;
    final vectorRequestsBefore = repo.svgRequests;
    final scrollOffsetBefore = state.debugScrollOffset;
    state.scrollBy(80);
    await tester.pump(const Duration(milliseconds: 200));
    expect(state.debugScrollOffset, greaterThan(scrollOffsetBefore));
    expect(notificationsBefore, isEmpty);
    expect(controller.debugReaderWindowUpdates, windowUpdatesBefore);
    expect(repo.svgRequests, vectorRequestsBefore);
    expect(repo.saveCalls, 0);
    controller.removeListener(countNotify);

    // A far external jump rebuilds only the nearby tiles/window.
    final builtBeforeJump = Set<int>.of(state.debugBuiltPageIndexes);
    final tileBuildsBeforeJump = state.debugTileBuildCount;
    final loadsBeforeJump = controller.debugReaderPageLoads;
    final getPagesBeforeJump = repo.getPageCalls;
    await controller.goToPage(499);
    await tester.pumpAndSettle();
    expect(controller.pageIndex, 499);
    expect(state.debugAnchorIndex, 499);
    expect(find.byType(ReaderPageTile).evaluate().length, lessThan(10));
    expect(state.debugMountedTileCount, lessThan(10));
    expect(controller.debugReaderPageCacheLength, lessThanOrEqualTo(16));
    expect(controller.debugReaderVectorInFlight, 0);
    expect(controller.debugReaderVectorBatchRequests, lessThanOrEqualTo(3));
    expect(repo.saveCalls, 0);
    final newBuiltAfterJump = state.debugBuiltPageIndexes.difference(
      builtBeforeJump,
    );
    expect(newBuiltAfterJump, isNotEmpty);
    expect(newBuiltAfterJump.every((index) => index >= 490), isTrue);
    expect(state.debugTileBuildCount - tileBuildsBeforeJump, lessThan(10));
    expect(controller.debugReaderPageLoads - loadsBeforeJump, lessThan(10));
    expect(repo.getPageCalls - getPagesBeforeJump, lessThan(10));
    expect(tester.takeException(), isNull);

    // Restoring a saved position near page 400 constructs only nearby tiles
    // and performs a bounded number of page loads.
    repo.settings[readingSettingKey('perf-doc')] = jsonEncode({
      'v': 1,
      'pageId': 'perf-page-400',
      'pageIndex': 400,
    });
    final restoredController = EditorController(
      repository: repo,
      opened: opened,
      readOnly: false,
    );
    addTearDown(restoredController.dispose);
    await restoredController.initialize();
    expect(restoredController.readerLayout, ReaderLayout.scroll);
    expect(restoredController.pageIndex, 400);
    final getPagesBeforeRestore = repo.getPageCalls;
    await tester.pumpWidget(
      MaterialApp(
        locale: const Locale('en'),
        supportedLocales: AppLocalizations.supportedLocales,
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: ListenableBuilder(
            listenable: restoredController,
            builder: (context, _) =>
                ReaderScrollView(controller: restoredController),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final restoredState = tester.state<ReaderScrollViewState>(
      find.byType(ReaderScrollView),
    );
    expect(restoredState.debugBuiltPageIndexes, isNotEmpty);
    expect(
      restoredState.debugBuiltPageIndexes.every((index) => index >= 390),
      isTrue,
    );
    expect(restoredState.debugBuiltPageIndexes.every((index) => index <= 410), isTrue);
    expect(restoredState.debugTileBuildCount, lessThan(10));
    expect(restoredController.debugReaderPageLoads, lessThan(10));
    expect(repo.getPageCalls - getPagesBeforeRestore, lessThan(15));
    expect(restoredController.debugReaderPageCacheLength, lessThanOrEqualTo(16));
    expect(
      restoredState.debugScrollOffset,
      closeTo(restoredState.debugMetrics!.offsetForPage(400), 0.5),
    );
    expect(restoredState.debugAnchorIndex, 400);
    expect(find.byType(ReaderPageTile).evaluate().length, lessThan(10));

    // Text selection stays live-only with no extra page loads, saves or
    // static picture re-records.
    final recordsBeforeText = restoredState.debugStaticPictureRecordCount;
    final getPagesBeforeText = repo.getPageCalls;
    final pageLoadsBeforeText = restoredController.debugReaderPageLoads;
    final savesBeforeText = repo.saveCalls;
    expect(
      await tester.runAsync(
        () => restoredController.ensureReaderTextLinesForPageIndex(400),
      ),
      isNotEmpty,
    );
    restoredController.setTool(EditorTool.textSelect);
    await tester.pumpAndSettle();
    expect(restoredController.readerLayout, ReaderLayout.scroll);
    expect(restoredController.tool, EditorTool.textSelect);
    final lines = restoredController.readerTextLinesForDocumentPage(400);
    expect(lines, isNotEmpty);
    final glyphs = lines.first.chars;
    expect(
      restoredController.beginTextSelection(glyphs.first.quad.center),
      isTrue,
    );
    expect(
      restoredController.extendTextSelection(glyphs.last.quad.center),
      isTrue,
    );
    expect(restoredController.selectedText, 'Text');
    expect(
      restoredController.setSelectionHandle(
        start: false,
        pagePoint: glyphs[2].quad.center,
      ),
      isTrue,
    );
    expect(restoredController.selectedText, 'Tex');
    await tester.pumpAndSettle();
    expect(restoredState.debugStaticPictureRecordCount, recordsBeforeText);
    expect(repo.getPageCalls, getPagesBeforeText);
    expect(restoredController.debugReaderPageLoads, pageLoadsBeforeText);
    expect(repo.saveCalls, savesBeforeText);
    expect(restoredState.debugMountedTileCount, lessThan(10));
    expect(restoredController.hasUnsavedChanges, isFalse);

    // Active search match navigation repositions within the page without
    // re-recording static pictures, loading pages or saving.
    restoredController.clearTextSelection();
    restoredController.setTool(EditorTool.hand);
    await tester.pumpAndSettle();
    final recordsBeforeSearch = restoredState.debugStaticPictureRecordCount;
    final builtBeforeSearch = Set<int>.of(restoredState.debugBuiltPageIndexes);
    final getPagesBeforeSearch = repo.getPageCalls;
    final loadsBeforeSearch = restoredController.debugReaderPageLoads;
    final savesBeforeSearch = repo.saveCalls;
    final svgRequestsBeforeSearch = repo.svgRequests;
    final restoredMetrics = restoredState.debugMetrics!;
    final searchMatch = BookSearchMatch(
      pageIndex: 400,
      snippet: 'Text',
      quads: [
        TextQuad(
          ul: const ui.Offset(20, 100),
          ur: const ui.Offset(120, 100),
          ll: const ui.Offset(20, 120),
          lr: const ui.Offset(120, 120),
        ),
      ],
    );
    repo.searchResult = BookSearchResult(
      query: 'Text',
      matches: [searchMatch],
    );
    await restoredController.searchInBook('Text');
    expect(restoredController.bookSearchStatus, BookSearchStatus.ready);
    expect(await restoredController.goToSearchMatch(0), isTrue);
    await tester.pumpAndSettle();
    expect(restoredController.activeSearchMatchIndex, 0);
    expect(restoredController.pageIndex, 400);
    final targetOffset = restoredMetrics.offsetForPagePointAtReadingLine(
      400,
      readerSearchMatchPagePoint(searchMatch)!,
    );
    expect(restoredState.debugScrollOffset, closeTo(targetOffset, 0.5));
    expect(restoredState.debugStaticPictureRecordCount, recordsBeforeSearch);
    expect(
      restoredState.debugBuiltPageIndexes.difference(builtBeforeSearch),
      isEmpty,
    );
    expect(repo.getPageCalls, getPagesBeforeSearch);
    expect(restoredController.debugReaderPageLoads, loadsBeforeSearch);
    expect(repo.saveCalls, savesBeforeSearch);
    expect(repo.svgRequests, svgRequestsBeforeSearch);
    expect(restoredState.debugMountedTileCount, lessThan(10));

    debugPrint(
      'reader_scroll_perf: metrics_500=${metricsMicros}us '
      'tiles=${state.debugMountedTileCount} '
      'vector_batches=${controller.debugReaderVectorBatchRequests} '
      'restore_tiles=${restoredState.debugTileBuildCount} '
      'restore_loads=${restoredController.debugReaderPageLoads}',
    );
  });

  test('performance foundation microbench timing (informational)', () {
    const markdown =
        '# Heading\n**bold** __u__ ~~s~~ `code` [label](https://example.com)';
    final watch = Stopwatch()..start();
    String text = '';
    for (var i = 0; i < 500; i++) {
      text = plainTextFromMarkdown(markdown);
    }
    final markdownMicros = watch.elapsedMicroseconds;
    watch.reset();

    final stroke = StrokeElement(
      id: 'bench',
      color: const ui.Color(0xFF1F2933),
      width: 6,
      opacity: 1,
      highlighter: false,
      points: [
        for (var i = 0; i < 128; i++)
          StrokePoint(
            ui.Offset(i * 3.0, 20 + (i % 12) * 2.5),
            0.25 + (i % 7) * 0.1,
          ),
      ],
    );
    final recorder = ui.PictureRecorder();
    final canvas = ui.Canvas(recorder);
    final brushes = BrushSettings.defaults();
    for (var i = 0; i < 40; i++) {
      paintStroke(canvas, stroke, 1.0, brushes);
    }
    final picture = recorder.endRecording();
    picture.dispose();
    final strokeMicros = watch.elapsedMicroseconds;

    debugPrint(
      'performance_foundation timings: markdown_500=${markdownMicros}us '
      'stroke_40x128=${strokeMicros}us',
    );
    expect(text, isNotEmpty);
    expect(strokeMicros, greaterThanOrEqualTo(0));
  });
}
