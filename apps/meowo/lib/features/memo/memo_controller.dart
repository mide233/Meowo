import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../../core/ids.dart';
import '../../core/models.dart';
import '../../data/repository.dart';
import '../../platform/export_target.dart';
import '../../platform/open_temp_cleanup.dart';

class StagedMemoAttachment {
  const StagedMemoAttachment({
    required this.picked,
    required this.isImage,
  });

  final PickedFile picked;
  final bool isImage;

  String get name => picked.name;
  String get path => picked.path;
  String get mime => picked.mime;
}

class MemoController extends ChangeNotifier {
  MemoController({required this.repository, this.readOnly = false});

  final MeowoRepository repository;
  final bool readOnly;

  static const int _pageSize = 200;

  bool _disposed = false;
  bool _initialized = false;
  bool _loadingInitial = false;
  Future<void>? _initialLoadFuture;
  int _refreshGen = 0;
  bool sending = false;
  bool loadingMore = false;
  String query = '';
  String? selectedTag;
  bool pinnedOnly = false;
  List<MemoItemModel> memos = const [];
  List<MemoTagCount> tags = const [];
  int total = 0;
  int allTotal = 0;
  bool hasMore = false;
  String? _pendingFocusMemoId;
  int _focusGeneration = 0;

  String? get pendingFocusMemoId => _pendingFocusMemoId;
  int get focusGeneration => _focusGeneration;

  /// Requests that the Memo timeline scroll to and highlight [memoId].
  void focusMemo(String memoId) {
    if (_disposed || memoId.trim().isEmpty) return;
    _pendingFocusMemoId = memoId.trim();
    _focusGeneration++;
    _notify();
  }

  /// Consumes and clears the currently queued focus target, if any.
  String? consumePendingFocusMemoId() {
    final target = _pendingFocusMemoId;
    _pendingFocusMemoId = null;
    return target;
  }

  /// Ensures [memoId] is present in [memos], clearing incompatible active
  /// filters and paginating older memos when necessary.
  Future<bool> revealMemo(String memoId) async {
    if (_disposed) return false;
    if (!_initialized) {
      refresh();
    }
    if (memoById(memoId) != null) return true;
    if (query.isNotEmpty || selectedTag != null || pinnedOnly) {
      query = '';
      selectedTag = null;
      pinnedOnly = false;
      refresh();
      if (memoById(memoId) != null) return true;
    }
    var pagesLoaded = 0;
    while (!_disposed && memoById(memoId) == null && hasMore && pagesLoaded < 25) {
      final beforeCount = memos.length;
      await loadMoreOlder();
      pagesLoaded++;
      if (memos.length <= beforeCount) break;
    }
    return !_disposed && memoById(memoId) != null;
  }

  // Bounded LRU cache of decoded image thumbnails extracted to temp files
  // via streaming file-path decoding (ImmutableBuffer.fromFilePath).
  // Evicted images are retired via an 800ms grace timer so in-flight frames
  // or RawImage widgets in Navigator routes never paint a disposed ui.Image.
  static const int _maxThumbEntries = 36;
  static const int _maxConcurrentThumbLoads = 3;
  static const Duration _retireGrace = Duration(milliseconds: 800);
  final LinkedHashMap<String, ui.Image> _thumbs = LinkedHashMap();
  final Map<String, ValueNotifier<ui.Image?>> _thumbNotifiers = {};
  final Set<String> _loadingThumbs = {};
  final Queue<({String documentId, MemoAssetRef asset, String key})>
      _thumbQueue = Queue();
  final Set<String> _queuedKeys = {};
  final Set<String> _failedThumbs = {};
  final List<({ui.Image image, Timer timer})> _retiredImages = [];
  int _activeThumbLoads = 0;
  int _thumbGeneration = 0;

  /// Notifies mounted thumbnail tiles after an explicit visual cache reset so
  /// they reload from the replacement workspace. LRU evictions intentionally
  /// do not bump this signal.
  final ValueNotifier<int> thumbResetSignal = ValueNotifier<int>(0);

  void _retireImage(ui.Image? image) {
    if (image == null) return;
    if (_disposed) {
      image.dispose();
      return;
    }
    late final ({ui.Image image, Timer timer}) entry;
    final timer = Timer(_retireGrace, () {
      _retiredImages.remove(entry);
      image.dispose();
    });
    entry = (image: image, timer: timer);
    _retiredImages.add(entry);
  }

  bool get initialized => _initialized;
  bool get loadingInitial => _loadingInitial;

  /// Hydrates memos off the UI thread (via background worker isolate in
  /// production, or synchronously under FakeAsync widget tests) so switching to
  /// the Memo tab after cold start never blocks frame rendering.
  Future<void> ensureInitializedAsync() {
    if (_disposed || _initialized) return Future<void>.value();
    final inFlight = _initialLoadFuture;
    if (inFlight != null) return inFlight;
    if (WidgetsBinding.instance is! WidgetsFlutterBinding) {
      refresh();
      return Future<void>.value();
    }
    _loadingInitial = true;
    _notify();
    final future = refreshAsync().whenComplete(() {
      _loadingInitial = false;
      _initialLoadFuture = null;
      _notify();
    });
    _initialLoadFuture = future;
    return future;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Drops decoded thumbnails and pending loads after the workspace database
  /// has been replaced, keeping mounted [ValueNotifier] listeners alive so
  /// visible tiles can reload from the new workspace.
  void resetVisualCaches() {
    if (_disposed) return;
    _thumbGeneration++;
    _thumbQueue.clear();
    _queuedKeys.clear();
    _failedThumbs.clear();
    _loadingThumbs.clear();
    _activeThumbLoads = 0;
    for (final entry in _thumbNotifiers.entries.toList()) {
      entry.value.value = null;
      if (!entry.value.hasListeners) {
        _thumbNotifiers.remove(entry.key);
        entry.value.dispose();
      }
    }
    for (final image in _thumbs.values) {
      _retireImage(image);
    }
    _thumbs.clear();
    thumbResetSignal.value++;
  }

  void refresh() {
    if (_disposed) return;
    _refreshGen++;
    _failedThumbs.clear();
    final result = repository.listMemos(
      query: query,
      tag: selectedTag,
      pinnedOnly: pinnedOnly,
      limit: _pageSize,
      offset: 0,
    );
    memos = result.memos;
    total = result.total;
    if (query.trim().isEmpty && selectedTag == null && !pinnedOnly) {
      allTotal = result.total;
    } else {
      allTotal = repository.listMemos(limit: 1, offset: 0).total;
    }
    hasMore = result.hasMore;
    tags = repository.listMemoTags();
    _initialized = true;
    _notify();
  }

  /// Off-UI-thread worker refresh used for live search queries.
  Future<void> refreshAsync() async {
    if (_disposed) return;
    final gen = ++_refreshGen;
    final result = await repository.listMemosAsync(
      query: query,
      tag: selectedTag,
      pinnedOnly: pinnedOnly,
      limit: _pageSize,
      offset: 0,
    );
    final nextTags = await repository.listMemoTagsAsync();
    final isUnfiltered =
        query.trim().isEmpty && selectedTag == null && !pinnedOnly;
    final nextAllTotal = isUnfiltered
        ? result.total
        : (await repository.listMemosAsync(limit: 1, offset: 0)).total;
    if (_disposed || gen != _refreshGen) return;
    _failedThumbs.clear();
    memos = result.memos;
    total = result.total;
    allTotal = nextAllTotal;
    hasMore = result.hasMore;
    tags = nextTags;
    _initialized = true;
    _notify();
  }

  /// Loads the next older page of memos (upward IM pagination) cleanly.
  Future<void> loadMoreOlder() async {
    if (_disposed || loadingMore || !hasMore) return;
    loadingMore = true;
    final gen = _refreshGen;
    _notify();
    try {
      final result = await repository.listMemosAsync(
        query: query,
        tag: selectedTag,
        pinnedOnly: pinnedOnly,
        limit: _pageSize,
        offset: memos.length,
      );
      if (_disposed || gen != _refreshGen) return;
      final existingIds = {for (final m in memos) m.id};
      final older = [
        for (final m in result.memos)
          if (!existingIds.contains(m.id)) m,
      ];
      memos = [...older, ...memos];
      total = result.total;
      hasMore = result.hasMore;
    } finally {
      loadingMore = false;
      _notify();
    }
  }

  void setTag(String? tag) {
    final normalized = tag?.trim().isEmpty ?? true ? null : tag!.trim();
    if (selectedTag == normalized) return;
    selectedTag = normalized;
    refresh();
  }

  void setQuery(String value) {
    if (query == value) return;
    query = value;
    refresh();
  }

  Future<void> setQueryAsync(String value) async {
    if (query == value) return;
    query = value;
    await refreshAsync();
  }

  void _pruneThumbNotifier(String key) {
    final notifier = _thumbNotifiers[key];
    if (notifier == null) return;
    notifier.value = null;
    if (!notifier.hasListeners) {
      _thumbNotifiers.remove(key);
      notifier.dispose();
    }
  }

  /// Returns a per-asset [ValueNotifier] so thumbnail arrival repaints only
  /// the single [MemoImageThumbTile] without rebuilding the whole chat list.
  ValueNotifier<ui.Image?> thumbNotifierFor(String documentId, String assetId) {
    final key = '$documentId:$assetId';
    return _thumbNotifiers.putIfAbsent(
      key,
      () => ValueNotifier<ui.Image?>(_thumbs[key]),
    );
  }

  void togglePinnedOnly() {
    pinnedOnly = !pinnedOnly;
    refresh();
  }

  void setPinnedOnly(bool value) {
    if (pinnedOnly == value) return;
    pinnedOnly = value;
    refresh();
  }

  /// Atomically updates [selectedTag] and [pinnedOnly] with a single refresh.
  void setFilter({bool clearTag = false, String? tag, bool? pinnedOnly}) {
    final nextTag = clearTag ? null : (tag ?? selectedTag);
    final nextPinned = pinnedOnly ?? this.pinnedOnly;
    if (nextTag == selectedTag && nextPinned == this.pinnedOnly) return;
    selectedTag = nextTag;
    this.pinnedOnly = nextPinned;
    refresh();
  }

  MemoItemModel? memoById(String id) {
    for (final m in memos) {
      if (m.id == id) return m;
    }
    return null;
  }

  /// Sends a new IM-style memo bubble carrying [basicMarkdown] and optional
  /// staged images/attachments streamed directly into the memo's `.meowo` store.
  Future<MemoItemModel> sendMemo({
    required String basicMarkdown,
    String detailMarkdown = '',
    List<StagedMemoAttachment> attachments = const [],
    SourceRef? sourceRef,
  }) async {
    sending = true;
    _notify();
    try {
      var created = repository.createMemo(
        basicMarkdown: basicMarkdown,
        detailMarkdown: detailMarkdown,
        sourceRef: sourceRef,
      );
      if (attachments.isNotEmpty) {
        try {
          final refs = <MemoAssetRef>[];
          for (final item in attachments) {
            final meta = await repository.addAssetFromFile(
              created.documentId,
              item.path,
              kind: item.isImage ? 'image' : 'attachment',
              name: item.name,
              mime: item.mime,
            );
            refs.add(
              MemoAssetRef(
                assetId: meta.id,
                name: meta.name.isNotEmpty ? meta.name : item.name,
                mime: meta.mime.isNotEmpty ? meta.mime : item.mime,
                size: meta.size,
                isImage: item.isImage || meta.mime.startsWith('image/'),
              ),
            );
          }
          created = repository.updateMemo(
            id: created.id,
            basicAssets: refs,
          );
        } catch (_) {
          // Roll back partial memo and its backing .meowo/BLOBs on failure so
          // retrying never leaves orphan memos behind.
          try {
            repository.deleteMemo(created.id);
          } catch (_) {}
          rethrow;
        }
      }
      refresh();
      return created;
    } finally {
      sending = false;
      _notify();
    }
  }

  void _applyTagDeltaInMemory(List<String> oldTags, List<String> newTags) {
    if (listEquals(oldTags, newTags)) return;
    final counts = <String, int>{
      for (final entry in tags) entry.tag: entry.count,
    };
    for (final t in oldTags) {
      final next = (counts[t] ?? 0) - 1;
      if (next <= 0) {
        counts.remove(t);
      } else {
        counts[t] = next;
      }
    }
    for (final t in newTags) {
      counts[t] = (counts[t] ?? 0) + 1;
    }
    final sorted = [
      for (final e in counts.entries) MemoTagCount(tag: e.key, count: e.value),
    ]..sort((a, b) {
      final cmp = b.count.compareTo(a.count);
      return cmp != 0 ? cmp : a.tag.compareTo(b.tag);
    });
    tags = sorted.length > 200
        ? List<MemoTagCount>.unmodifiable(sorted.sublist(0, 200))
        : List<MemoTagCount>.unmodifiable(sorted);
  }

  /// Patches a single updated memo in memory without synchronously re-listing
  /// up to 200 memos + tags from SQLite on every debounced edit.
  void patchMemoInMemory(MemoItemModel updated) {
    if (_disposed) return;
    final idx = memos.indexWhere((m) => m.id == updated.id);
    final prev = idx >= 0 ? memos[idx] : null;
    if (prev != null) {
      _applyTagDeltaInMemory(prev.tags, updated.tags);
    }

    final excludedByPin = pinnedOnly && !updated.pinned;
    final excludedByTag =
        selectedTag != null &&
        !updated.tags.any(
          (t) => t == selectedTag || t.startsWith('$selectedTag/'),
        );
    final trimmedQuery = query.trim().toLowerCase();
    final excludedByQuery =
        trimmedQuery.isNotEmpty &&
        !updated.basicMarkdown.toLowerCase().contains(trimmedQuery) &&
        !updated.detailMarkdown.toLowerCase().contains(trimmedQuery) &&
        !updated.tags.any((t) => t.toLowerCase().contains(trimmedQuery)) &&
        !updated.basicAssets.any(
          (a) => a.name.toLowerCase().contains(trimmedQuery),
        ) &&
        !updated.detailAssets.any(
          (a) => a.name.toLowerCase().contains(trimmedQuery),
        );

    if (excludedByPin || excludedByTag || excludedByQuery) {
      if (idx >= 0) {
        final next = List<MemoItemModel>.of(memos)..removeAt(idx);
        memos = next;
        if (total > 0) total--;
      }
      _notify();
      return;
    }

    if (idx >= 0) {
      final next = List<MemoItemModel>.of(memos);
      next[idx] = updated;
      memos = next;
      _notify();
      return;
    }

    // Updated memo wasn't in the current window (e.g. newly pinned while viewing
    // Pinned Only): reconcile asynchronously without blocking UI typing.
    unawaited(refreshAsync());
  }

  MemoItemModel updateMemo({
    required String id,
    String? basicMarkdown,
    String? detailMarkdown,
    List<MemoAssetRef>? basicAssets,
    List<MemoAssetRef>? detailAssets,
    bool? pinned,
  }) {
    final updated = repository.updateMemo(
      id: id,
      basicMarkdown: basicMarkdown,
      detailMarkdown: detailMarkdown,
      basicAssets: basicAssets,
      detailAssets: detailAssets,
      pinned: pinned,
    );
    patchMemoInMemory(updated);
    return updated;
  }

  Future<MemoItemModel> updateMemoAsync({
    required String id,
    String? basicMarkdown,
    String? detailMarkdown,
    List<MemoAssetRef>? basicAssets,
    List<MemoAssetRef>? detailAssets,
    bool? pinned,
  }) async {
    final updated = await repository.updateMemoAsync(
      id: id,
      basicMarkdown: basicMarkdown,
      detailMarkdown: detailMarkdown,
      basicAssets: basicAssets,
      detailAssets: detailAssets,
      pinned: pinned,
    );
    if (!_disposed) {
      patchMemoInMemory(updated);
    }
    return updated;
  }

  MemoItemModel togglePinned(MemoItemModel memo) =>
      updateMemo(id: memo.id, pinned: !memo.pinned);

  Future<MemoItemModel> addAssetToMemo(
    MemoItemModel memo,
    PickedFile picked, {
    required bool toDetail,
    required bool isImage,
  }) async {
    final meta = await repository.addAssetFromFile(
      memo.documentId,
      picked.path,
      kind: isImage ? 'image' : 'attachment',
      name: picked.name,
      mime: picked.mime,
    );
    if (_disposed) {
      try {
        await repository.deleteAssetAsync(memo.documentId, meta.id);
      } catch (_) {}
      return memo;
    }
    final ref = MemoAssetRef(
      assetId: meta.id,
      name: meta.name.isNotEmpty ? meta.name : picked.name,
      mime: meta.mime.isNotEmpty ? meta.mime : picked.mime,
      size: meta.size,
      isImage: isImage || meta.mime.startsWith('image/'),
    );
    try {
      // Re-read the latest memo after the async upload so concurrent mutations
      // never clobber previously added or removed asset references.
      final latest = memoById(memo.id) ?? repository.getMemo(memo.id);
      return toDetail
          ? updateMemo(
              id: latest.id,
              detailAssets: [...latest.detailAssets, ref],
            )
          : updateMemo(
              id: latest.id,
              basicAssets: [...latest.basicAssets, ref],
            );
    } catch (_) {
      try {
        await repository.deleteAssetAsync(memo.documentId, meta.id);
      } catch (_) {}
      rethrow;
    }
  }

  Future<MemoItemModel> removeAssetFromMemo(
    MemoItemModel memo,
    String assetId, {
    required bool fromDetail,
  }) async {
    final latest = memoById(memo.id) ?? memo;
    final nextBasic = fromDetail
        ? latest.basicAssets
        : latest.basicAssets.where((a) => a.assetId != assetId).toList();
    final nextDetail = fromDetail
        ? latest.detailAssets.where((a) => a.assetId != assetId).toList()
        : latest.detailAssets;
    final updated = updateMemo(
      id: latest.id,
      basicAssets: nextBasic,
      detailAssets: nextDetail,
    );
    final stillReferenced =
        nextBasic.any((a) => a.assetId == assetId) ||
        nextDetail.any((a) => a.assetId == assetId);
    if (!stillReferenced) {
      final cacheKey = '${memo.documentId}:$assetId';
      _retireImage(_thumbs.remove(cacheKey));
      _pruneThumbNotifier(cacheKey);
      _failedThumbs.remove(cacheKey);
      try {
        await repository.deleteAssetAsync(memo.documentId, assetId);
      } catch (_) {
        // Best-effort cleanup if asset was already absent.
      }
    }
    return updated;
  }

  Future<String> extractMemoAssetToTemp(
    String documentId,
    MemoAssetRef asset,
  ) async {
    final fileName = openTempFileName(asset.name);
    final baseDir = await ensureOpenTempDocumentDirectory(documentId);
    final dir = await createOpenTempLeaf(baseDir);
    final path = '${dir.path}${Platform.pathSeparator}$fileName';
    final extracted = await repository.extractAssetAsync(
      documentId,
      asset.assetId,
      path,
    );
    return extracted.path.isNotEmpty ? extracted.path : path;
  }

  Future<void> openMemoAsset(String documentId, MemoAssetRef asset) async {
    if (_disposed) return;
    final path = await extractMemoAssetToTemp(documentId, asset);
    if (_disposed) return;
    await openFileWithSystem(path: path, mime: asset.mime);
  }

  ui.Image? peekImageThumb(String documentId, String assetId) {
    final key = '$documentId:$assetId';
    final hit = _thumbs.remove(key);
    if (hit != null) {
      _thumbs[key] = hit;
      return hit;
    }
    return null;
  }

  void ensureImageThumb(String documentId, MemoAssetRef asset) {
    if (_disposed || !asset.isImage) return;
    final key = '$documentId:${asset.assetId}';
    if (_thumbs.containsKey(key) ||
        _loadingThumbs.contains(key) ||
        _queuedKeys.contains(key) ||
        _failedThumbs.contains(key)) {
      return;
    }
    _queuedKeys.add(key);
    _thumbQueue.add((documentId: documentId, asset: asset, key: key));
    _pumpThumbQueue();
  }

  void _pumpThumbQueue() {
    if (_disposed) return;
    while (_activeThumbLoads < _maxConcurrentThumbLoads &&
        _thumbQueue.isNotEmpty) {
      final next = _thumbQueue.removeFirst();
      _queuedKeys.remove(next.key);
      if (_thumbs.containsKey(next.key) || _loadingThumbs.contains(next.key)) {
        continue;
      }
      _loadingThumbs.add(next.key);
      _activeThumbLoads++;
      unawaited(_loadThumb(next.documentId, next.asset, next.key));
    }
  }

  Future<void> _loadThumb(
    String documentId,
    MemoAssetRef asset,
    String key,
  ) async {
    final generation = _thumbGeneration;
    Directory? tempDir;
    try {
      final base = Directory(
        '${Directory.systemTemp.path}${Platform.pathSeparator}meowo-memo-thumb',
      );
      await base.create(recursive: true);
      tempDir = Directory(
        '${base.path}${Platform.pathSeparator}${IdGenerator.next()}',
      );
      await tempDir.create(recursive: true);
      final target = '${tempDir.path}${Platform.pathSeparator}img';
      final extracted = await repository.extractAssetAsync(
        documentId,
        asset.assetId,
        target,
      );
      final filePath = extracted.path.isNotEmpty ? extracted.path : target;
      final buffer = await ui.ImmutableBuffer.fromFilePath(filePath);
      ui.ImageDescriptor? descriptor;
      ui.Codec? codec;
      ui.FrameInfo? frame;
      try {
        descriptor = await ui.ImageDescriptor.encoded(buffer);
        final iw = descriptor.width;
        final ih = descriptor.height;
        if (iw <= 0 || ih <= 0) {
          throw StateError('Invalid image dimensions');
        }
        int? targetW;
        int? targetH;
        const maxSide = 720;
        if (iw > maxSide || ih > maxSide) {
          final scale = maxSide / math.max(iw, ih);
          targetW = math.max(1, (iw * scale).round());
          targetH = math.max(1, (ih * scale).round());
        }
        codec = await descriptor.instantiateCodec(
          targetWidth: targetW,
          targetHeight: targetH,
        );
        frame = await codec.getNextFrame();
      } finally {
        codec?.dispose();
        descriptor?.dispose();
        buffer.dispose();
      }
      if (_disposed || generation != _thumbGeneration) {
        frame.image.dispose();
        return;
      }
      _retireImage(_thumbs.remove(key));
      _thumbs[key] = frame.image;
      _thumbNotifiers[key]?.value = frame.image;
      while (_thumbs.length > _maxThumbEntries) {
        final oldest = _thumbs.keys.first;
        final evicted = _thumbs.remove(oldest);
        _pruneThumbNotifier(oldest);
        _retireImage(evicted);
      }
    } catch (e, st) {
      if (kDebugMode) {
        debugPrint('MemoController._loadThumb failed for $key: $e\n$st');
      }
      if (!_disposed && generation == _thumbGeneration) {
        _failedThumbs.add(key);
      }
    } finally {
      if (generation == _thumbGeneration) {
        _loadingThumbs.remove(key);
        _activeThumbLoads = (_activeThumbLoads - 1)
            .clamp(0, _maxConcurrentThumbLoads);
        _pumpThumbQueue();
      }
      if (tempDir != null) {
        try {
          await tempDir.delete(recursive: true);
        } catch (_) {}
      }
    }
  }

  void deleteMemo(String id) {
    final target = memoById(id);
    repository.deleteMemo(id);
    if (target != null) {
      _evictMemoThumbs(target.documentId);
    }
    refresh();
  }

  void _evictMemoThumbs(String documentId) {
    final prefix = '$documentId:';
    final removeKeys =
        _thumbs.keys.where((k) => k.startsWith(prefix)).toList();
    for (final k in removeKeys) {
      _pruneThumbNotifier(k);
      _retireImage(_thumbs.remove(k));
    }
  }

  void batchSetPinned(Iterable<String> ids, bool pinned) {
    if (_disposed || readOnly) return;
    var mutated = false;
    try {
      for (final id in ids) {
        final existing = memoById(id);
        if (existing != null && existing.pinned == pinned) continue;
        repository.updateMemo(id: id, pinned: pinned);
        mutated = true;
      }
    } finally {
      if (mutated) refresh();
    }
  }

  void batchDelete(Iterable<String> ids) {
    if (_disposed || readOnly) return;
    var mutated = false;
    try {
      for (final id in ids) {
        final target = memoById(id);
        repository.deleteMemo(id);
        if (target != null) _evictMemoThumbs(target.documentId);
        mutated = true;
      }
    } finally {
      if (mutated) refresh();
    }
  }

  ({String id, String title}) promoteMemoToNote(
    String id, {
    String? title,
    String? folderId,
  }) {
    final promoted = repository.promoteMemoToNote(
      id,
      title: title,
      folderId: folderId,
    );
    refresh();
    return promoted;
  }

  @override
  void dispose() {
    _disposed = true;
    _thumbQueue.clear();
    _queuedKeys.clear();
    for (final entry in _retiredImages) {
      entry.timer.cancel();
      entry.image.dispose();
    }
    _retiredImages.clear();
    for (final n in _thumbNotifiers.values) {
      n.dispose();
    }
    _thumbNotifiers.clear();
    for (final img in _thumbs.values) {
      img.dispose();
    }
    _thumbs.clear();
    thumbResetSignal.dispose();
    super.dispose();
  }
}
