import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';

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

  bool _disposed = false;
  bool _initialized = false;
  bool sending = false;
  String query = '';
  bool pinnedOnly = false;
  List<MemoItemModel> memos = const [];
  int total = 0;

  // Bounded LRU cache of decoded image thumbnails extracted to temp files
  // via streaming file-path decoding (ImmutableBuffer.fromFilePath).
  static const int _maxThumbEntries = 36;
  final LinkedHashMap<String, ui.Image> _thumbs = LinkedHashMap();
  final Set<String> _loadingThumbs = {};
  final Set<String> _failedThumbs = {};

  bool get initialized => _initialized;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void refresh() {
    if (_disposed) return;
    final result = repository.listMemos(
      query: query,
      pinnedOnly: pinnedOnly,
    );
    memos = result.memos;
    total = result.total;
    _initialized = true;
    _notify();
  }

  void setQuery(String value) {
    if (query == value) return;
    query = value;
    refresh();
  }

  void togglePinnedOnly() {
    pinnedOnly = !pinnedOnly;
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
    List<StagedMemoAttachment> attachments = const [],
  }) async {
    sending = true;
    _notify();
    try {
      var created = repository.createMemo(basicMarkdown: basicMarkdown);
      if (attachments.isNotEmpty) {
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
      }
      refresh();
      return created;
    } finally {
      sending = false;
      _notify();
    }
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
    refresh();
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
    final ref = MemoAssetRef(
      assetId: meta.id,
      name: meta.name.isNotEmpty ? meta.name : picked.name,
      mime: meta.mime.isNotEmpty ? meta.mime : picked.mime,
      size: meta.size,
      isImage: isImage || meta.mime.startsWith('image/'),
    );
    final updated = toDetail
        ? updateMemo(
            id: memo.id,
            detailAssets: [...memo.detailAssets, ref],
          )
        : updateMemo(
            id: memo.id,
            basicAssets: [...memo.basicAssets, ref],
          );
    return updated;
  }

  Future<MemoItemModel> removeAssetFromMemo(
    MemoItemModel memo,
    String assetId, {
    required bool fromDetail,
  }) async {
    final nextBasic = fromDetail
        ? memo.basicAssets
        : memo.basicAssets.where((a) => a.assetId != assetId).toList();
    final nextDetail = fromDetail
        ? memo.detailAssets.where((a) => a.assetId != assetId).toList()
        : memo.detailAssets;
    final updated = updateMemo(
      id: memo.id,
      basicAssets: nextBasic,
      detailAssets: nextDetail,
    );
    final stillReferenced =
        nextBasic.any((a) => a.assetId == assetId) ||
        nextDetail.any((a) => a.assetId == assetId);
    if (!stillReferenced) {
      final cacheKey = '${memo.documentId}:$assetId';
      _thumbs.remove(cacheKey)?.dispose();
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
    final safeName = asset.name.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    final fileName =
        safeName.isEmpty || safeName == '.' || safeName == '..'
            ? 'asset'
            : safeName;
    final baseDir = Directory(
      '${Directory.systemTemp.path}${Platform.pathSeparator}meowo-open'
      '${Platform.pathSeparator}$documentId',
    );
    await baseDir.create(recursive: true);
    final dir = Directory(
      '${baseDir.path}${Platform.pathSeparator}${IdGenerator.next()}',
    );
    protectOpenTempPath(dir.path);
    await dir.create(recursive: true);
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
        _failedThumbs.contains(key)) {
      return;
    }
    _loadingThumbs.add(key);
    unawaited(_loadThumb(documentId, asset, key));
  }

  Future<void> _loadThumb(
    String documentId,
    MemoAssetRef asset,
    String key,
  ) async {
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
      ui.Codec? codec;
      ui.FrameInfo? frame;
      try {
        codec = await ui.instantiateImageCodecFromBuffer(
          buffer,
          targetWidth: 720,
        );
        frame = await codec.getNextFrame();
      } finally {
        buffer.dispose();
        codec?.dispose();
      }
      if (_disposed) {
        frame.image.dispose();
        return;
      }
      _thumbs.remove(key)?.dispose();
      _thumbs[key] = frame.image;
      while (_thumbs.length > _maxThumbEntries) {
        final oldest = _thumbs.keys.first;
        _thumbs.remove(oldest)?.dispose();
      }
      _notify();
    } catch (_) {
      _failedThumbs.add(key);
    } finally {
      _loadingThumbs.remove(key);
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
      final prefix = '${target.documentId}:';
      final removeKeys =
          _thumbs.keys.where((k) => k.startsWith(prefix)).toList();
      for (final k in removeKeys) {
        _thumbs.remove(k)?.dispose();
      }
    }
    refresh();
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
    for (final img in _thumbs.values) {
      img.dispose();
    }
    _thumbs.clear();
    super.dispose();
  }
}
