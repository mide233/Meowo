import 'dart:async';

import '../core/errors.dart';
import '../core/meowo_core.dart';
import '../core/models.dart';
import 'db_worker.dart';
import 'export_models.dart';
import 'packed_codec.dart';
import 'render_worker.dart';
import 'save_batch.dart';

typedef ExportDocumentResult = ({String path, int size});

const int _maxSettingsPageItems = 500;
const int _maxListSettingsPages = 1000;
const int _maxSettingsOffset = 0x7fffffff;

/// Collects every page of a `list_settings` response in key order.
///
/// Exposed as a pure helper so pagination and strict response validation can
/// be tested independently of isolate workers.
Future<Map<String, String>> collectListSettingsPages(
  Future<Map<String, dynamic>> Function(int offset) fetchPage, {
  int maxPages = _maxListSettingsPages,
}) async {
  if (maxPages <= 0) {
    throw ArgumentError.value(maxPages, 'maxPages');
  }
  final items = <String, String>{};
  var offset = 0;
  for (var page = 0; page < maxPages; page++) {
    final result = await fetchPage(offset);
    final parsed = _parseListSettingsPageChecked(result);
    _mergeListSettingsPage(items, parsed.items);
    if (!parsed.truncated) return items;
    if (parsed.items.isEmpty) {
      throw MeowoException(
        'bad_core',
        'Invalid list_settings response: truncated page made no progress',
      );
    }
    final nextOffset = offset + parsed.items.length;
    if (nextOffset <= offset) {
      throw MeowoException(
        'bad_core',
        'Invalid list_settings response: offset did not advance',
      );
    }
    if (nextOffset > _maxSettingsOffset) {
      throw MeowoException(
        'bad_core',
        'Invalid list_settings response: offset out of range',
      );
    }
    offset = nextOffset;
  }
  throw MeowoException(
    'bad_core',
    'Invalid list_settings response: pagination limit exceeded',
  );
}

({List<MapEntry<String, String>> items, bool truncated}) _parseListSettingsPage(
  Map<String, dynamic> result,
) {
  final rawItems = result['items'];
  if (rawItems is! List) {
    throw const FormatException('items must be a list');
  }
  if (rawItems.length > _maxSettingsPageItems) {
    throw const FormatException('items exceeds page limit');
  }
  final rawTruncated = result['truncated'];
  if (rawTruncated is! bool) {
    throw const FormatException('truncated must be a bool');
  }
  final items = <MapEntry<String, String>>[];
  final seen = <String>{};
  for (final raw in rawItems) {
    if (raw is! Map) {
      throw const FormatException('item must be an object');
    }
    final key = raw['key'];
    final value = raw['value'];
    if (key is! String || value is! String) {
      throw const FormatException('item key/value must be strings');
    }
    if (!seen.add(key)) {
      throw const FormatException('duplicate key in page');
    }
    items.add(MapEntry<String, String>(key, value));
  }
  return (items: items, truncated: rawTruncated);
}

({List<MapEntry<String, String>> items, bool truncated})
_parseListSettingsPageChecked(Map<String, dynamic> result) {
  try {
    return _parseListSettingsPage(result);
  } on FormatException catch (error) {
    throw MeowoException(
      'bad_core',
      'Invalid list_settings response: ${error.message}',
    );
  }
}

void _mergeListSettingsPage(
  Map<String, String> items,
  List<MapEntry<String, String>> pageItems,
) {
  for (final entry in pageItems) {
    if (items.containsKey(entry.key)) {
      throw MeowoException(
        'bad_core',
        'Invalid list_settings response: duplicate key',
      );
    }
    items[entry.key] = entry.value;
  }
}

/// Strictly parses a `list_assets` response.
///
/// Throws [FormatException] when the envelope, required asset fields,
/// references, reference counts or duplicate ids are inconsistent.
List<AssetInfo> parseAssetListResponse(dynamic result) {
  if (result is! Map) {
    throw const FormatException('response must be an object');
  }
  final rawAssets = result['assets'];
  if (rawAssets is! List) {
    throw const FormatException('assets must be a list');
  }
  final assets = <AssetInfo>[];
  final seenIds = <String>{};
  for (final rawAsset in rawAssets) {
    if (rawAsset is! Map) {
      throw const FormatException('asset must be an object');
    }
    final id = _requireAssetString(rawAsset, 'id', 'asset');
    if (id.isEmpty) {
      throw const FormatException('Invalid asset.id');
    }
    if (!seenIds.add(id)) {
      throw const FormatException('Duplicate asset id');
    }
    final name = _requireAssetString(rawAsset, 'name', 'asset');
    final mime = _requireAssetString(rawAsset, 'mime', 'asset');
    final kind = _requireAssetString(rawAsset, 'kind', 'asset');
    final size = _requireAssetNonNegativeInt(rawAsset, 'size', 'asset');
    final referenced = _requireAssetBool(rawAsset, 'referenced', 'asset');
    final referenceCount = _requireAssetNonNegativeInt(
      rawAsset,
      'referenceCount',
      'asset',
    );
    final rawReferences = rawAsset['references'];
    if (rawReferences is! List) {
      throw const FormatException('asset.references must be a list');
    }
    final references = <AssetReference>[];
    for (final rawReference in rawReferences) {
      if (rawReference is! Map) {
        throw const FormatException('reference must be an object');
      }
      final type = _requireAssetString(rawReference, 'type', 'reference');
      if (type.isEmpty) {
        throw const FormatException('Invalid reference.type');
      }
      final pageIndex = _optionalAssetNonNegativeInt(
        rawReference,
        'pageIndex',
        'reference',
      );
      final elementId = _optionalAssetNullableString(
        rawReference,
        'elementId',
        'reference',
      );
      final layerId = _optionalAssetNullableString(
        rawReference,
        'layerId',
        'reference',
      );
      _optionalAssetNullableString(rawReference, 'pageId', 'reference');
      references.add(
        AssetReference(
          pageIndex: pageIndex,
          type: type,
          elementId: elementId,
          layerId: layerId,
        ),
      );
    }
    if (referenceCount != references.length) {
      throw const FormatException('asset.referenceCount does not match references');
    }
    if (referenced != references.isNotEmpty) {
      throw const FormatException('asset.referenced does not match references');
    }
    assets.add(
      AssetInfo(
        id: id,
        name: name,
        mime: mime,
        kind: kind,
        size: size,
        referenced: referenced,
        referenceCount: referenceCount,
        references: List.unmodifiable(references),
      ),
    );
  }
  return List.unmodifiable(assets);
}

/// Strictly validates a `delete_asset` response.
///
/// Throws [FormatException] unless `id` matches [assetId] and `deleted` is
/// exactly `true`.
void validateDeleteAssetResponse(dynamic result, String assetId) {
  if (result is! Map) {
    throw const FormatException('response must be an object');
  }
  final id = _requireAssetString(result, 'id', 'delete_asset');
  if (id != assetId) {
    throw const FormatException('delete_asset id mismatch');
  }
  final deleted = result['deleted'];
  if (deleted is! bool) {
    throw const FormatException('Invalid delete_asset.deleted');
  }
  if (!deleted) {
    throw const FormatException('delete_asset did not delete an asset');
  }
}

String _requireAssetString(Map<dynamic, dynamic> map, String key, String where) {
  if (!map.containsKey(key)) {
    throw FormatException('Missing $where.$key');
  }
  final value = map[key];
  if (value is! String) {
    throw FormatException('Invalid $where.$key');
  }
  return value;
}

String? _optionalAssetNullableString(
  Map<dynamic, dynamic> map,
  String key,
  String where,
) {
  if (!map.containsKey(key) || map[key] == null) return null;
  final value = map[key];
  if (value is! String) {
    throw FormatException('Invalid $where.$key');
  }
  return value;
}

bool _requireAssetBool(Map<dynamic, dynamic> map, String key, String where) {
  if (!map.containsKey(key)) {
    throw FormatException('Missing $where.$key');
  }
  final value = map[key];
  if (value is! bool) {
    throw FormatException('Invalid $where.$key');
  }
  return value;
}

int _requireAssetNonNegativeInt(
  Map<dynamic, dynamic> map,
  String key,
  String where,
) {
  if (!map.containsKey(key)) {
    throw FormatException('Missing $where.$key');
  }
  final value = map[key];
  if (value is! int || value < 0) {
    throw FormatException('Invalid $where.$key');
  }
  return value;
}

int? _optionalAssetNonNegativeInt(
  Map<dynamic, dynamic> map,
  String key,
  String where,
) {
  if (!map.containsKey(key) || map[key] == null) return null;
  final value = map[key];
  if (value is! int || value < 0) {
    throw FormatException('Invalid $where.$key');
  }
  return value;
}

Map<String, dynamic> _updateMemoArgs({
  required String id,
  required String? basicMarkdown,
  required String? detailMarkdown,
  required List<MemoAssetRef>? basicAssets,
  required List<MemoAssetRef>? detailAssets,
  required SourceRef? sourceRef,
  required bool clearSourceRef,
  required bool? pinned,
}) {
  return {
    'id': id,
    'basicMarkdown': ?basicMarkdown,
    'detailMarkdown': ?detailMarkdown,
    if (basicAssets != null)
      'basicAssets': [for (final a in basicAssets) a.toJson()],
    if (detailAssets != null)
      'detailAssets': [for (final a in detailAssets) a.toJson()],
    if (sourceRef != null) 'sourceRef': sourceRef.toJson(),
    if (clearSourceRef) 'clearSourceRef': true,
    'pinned': ?pinned,
  };
}

MemoItemModel _parseMemoResult(Map<String, dynamic> result) =>
    MemoItemModel.fromJson(asMap(result['memo']));

/// Typed application-facing API over [MeowoCore].
///
/// Fast local operations run synchronously so page edits remain simple and
/// ordered. Slow file-heavy work (import, PDF export, snapshot export, large
/// asset writes) runs in a short-lived isolate that opens the same library
/// without taking the workspace lock.
class MeowoRepository {
  MeowoRepository({required this.core, required this.libraryRoot});

  final MeowoCore core;
  final String libraryRoot;

  bool? _readOnly;
  NativeRenderWorker? _renderWorker;
  NativeDbWorker? _dbWorker;
  NativeDbWorker? _bgDbWorker;

  /// Whether the workspace handle was opened read-only because another
  /// instance holds the library lock.
  bool get readOnly => _readOnly ??= workspaceInfo().readOnly;

  /// Whether this repository supports direct native MuPDF RGBA page/tile
  /// rendering via [renderBookPageRgba].
  bool get supportsNativeRgbaRender => true;

  NativeRenderWorker _ensureRenderWorker() =>
      _renderWorker ??= NativeRenderWorker(
      libraryRoot: libraryRoot,
      readOnly: readOnly,
    );

  NativeDbWorker _ensureDbWorker() =>
      _dbWorker ??= NativeDbWorker(
      libraryRoot: libraryRoot,
      readOnly: readOnly,
    );

  NativeDbWorker _ensureBgDbWorker() =>
      _bgDbWorker ??= NativeDbWorker(
      libraryRoot: libraryRoot,
      readOnly: readOnly,
    );

  /// Releases the persistent native render and DB worker isolates and their
  /// cached handles. Safe to call multiple times.
  void dispose() {
    _renderWorker?.dispose();
    _renderWorker = null;
    _dbWorker?.dispose();
    _dbWorker = null;
    _bgDbWorker?.dispose();
    _bgDbWorker = null;
  }

  /// Shuts down any persistent background workers and awaits clean native
  /// SQLite/MuPDF handle closure before a workspace backup swap. Fresh workers
  /// are spawned lazily on the next call.
  Future<void> resetRenderWorker() async {
    // Requests may lazily spawn a replacement worker while we await shutdown
    // of the previous ones; drain until no worker remains bound to the old
    // workspace snapshot.
    while (true) {
      final rw = _renderWorker;
      _renderWorker = null;
      final dw = _dbWorker;
      _dbWorker = null;
      final bgw = _bgDbWorker;
      _bgDbWorker = null;
      if (rw == null && dw == null && bgw == null) return;
      await Future.wait([
        if (rw != null) rw.disposeAndWait(),
        if (dw != null) dw.disposeAndWait(),
        if (bgw != null) bgw.disposeAndWait(),
      ]);
    }
  }

  /// Long-running / heavy jobs isolated onto [_bgDbWorker] so background book
  /// indexing, imports, exports, and GC never head-of-line block interactive
  /// catalog, search, reader, or asset extraction queries on [_dbWorker].
  static const Set<String> _backgroundWorkerOps = {
    'index_book_pages_step',
    'import_book',
    'import_document',
    'import_markdown',
    'export_document',
    'export_markdown',
    'export_outline_markdown_tree',
    'import_outline_markdown_tree',
    'export_original_book',
    'export_pdf',
    'bake_epub_to_pdf',
    'gc_blobs',
    'evict_blobs_lru',
    'optimize_workspace',
    'export_workspace_backup',
    'inspect_workspace_backup',
  };

  static const Set<String> _workerWriteOps = {
    'add_asset_file',
    'delete_asset',
    'touch_document_opened',
    'update_memo',
    'import_book',
    'import_document',
    'import_markdown',
    'index_book_pages_step',
    'upsert_epub_annotation',
    'delete_epub_annotation',
    'update_outline_page',
    'duplicate_outline_page',
    'purge_outline_page',
    'import_outline_markdown_tree',
    'bake_epub_to_pdf',
    'gc_blobs',
    'evict_blobs_lru',
    'optimize_workspace',
    'sync_apply_delta',
  };

  Map<String, dynamic> _call(String op, [Map<String, dynamic>? args]) =>
      core.call(op, args);

  T _parseResponse<T>(String op, T Function() parse) {
    try {
      return parse();
    } on FormatException catch (error) {
      throw MeowoException('bad_core', 'Invalid $op response: ${error.message}');
    }
  }

  Future<Map<String, dynamic>> _worker(String op, Map<String, dynamic> args) async {
    if (_workerWriteOps.contains(op) && readOnly) {
      throw MeowoException(
        'workspace_read_only',
        'The library is open read-only in another instance',
      );
    }
    final target = _backgroundWorkerOps.contains(op)
        ? _ensureBgDbWorker()
        : _ensureDbWorker();
    return target.invoke(op, args);
  }

  WorkspaceInfo workspaceInfo() => WorkspaceInfo.fromJson(_call('workspace_info'));

  List<DocumentSummary> listDocuments({
    bool trash = false,
    bool favorites = false,
    String? folderId,
    String? query,
    String sort = 'updated',
  }) {
    final result = _call('list_documents', _listDocumentsRequest(
      trash: trash,
      favorites: favorites,
      folderId: folderId,
      query: query,
      sort: sort,
    ));
    return _parseResponse(
      'list_documents',
      () => _parseDocumentSummaryItems(result, strict: true),
    );
  }

  /// Runs `list_documents` in a short-lived worker isolate so catalog refresh
  /// and search/filter/sort changes never block the UI thread. Read-only
  /// workspaces are allowed because this operation only reads the catalog.
  Future<List<DocumentSummary>> listDocumentsAsync({
    bool trash = false,
    bool favorites = false,
    String? folderId,
    String? query,
    String sort = 'updated',
  }) async {
    final result = await _worker('list_documents', _listDocumentsRequest(
      trash: trash,
      favorites: favorites,
      folderId: folderId,
      query: query,
      sort: sort,
    ));
    return _parseResponse(
      'list_documents',
      () => _parseDocumentSummaryItems(result, strict: true),
    );
  }

  Map<String, dynamic> _listDocumentsRequest({
    required bool trash,
    required bool favorites,
    required String? folderId,
    required String? query,
    required String sort,
  }) {
    final trimmedQuery = query?.trim() ?? '';
    return {
      'trash': trash,
      'favorites': favorites,
      if (folderId != null && folderId.isNotEmpty) 'folderId': folderId,
      if (trimmedQuery.isNotEmpty) 'query': trimmedQuery,
      if (trimmedQuery.isNotEmpty) 'includeSnippets': true,
      'sort': sort,
    };
  }

  List<DocumentSummary> _parseDocumentSummaryItems(
    Map<String, dynamic> result, {
    required bool strict,
  }) {
    final rawItems = result['items'];
    if (strict && rawItems is! List) {
      throw const FormatException('items must be a list');
    }
    final items = rawItems is List ? rawItems : const <dynamic>[];
    final summaries = <DocumentSummary>[];
    for (final raw in items) {
      if (strict && raw is! Map) {
        throw const FormatException('item must be an object');
      }
      summaries.add(DocumentSummary.fromJson(asMap(raw)));
    }
    return summaries;
  }

  List<DocumentSummary> search(String query) {
    final result = _call('search', {'query': query.trim()});
    return [
      for (final raw in asList(result['items'])) DocumentSummary.fromJson(asMap(raw)),
    ];
  }

  Future<List<DocumentSummary>> searchDocumentsAsync(
    String query, {
    bool includeSnippets = true,
  }) async {
    final result = await _worker('search', {
      'query': query.trim(),
      if (includeSnippets) 'includeSnippets': true,
    });
    return [
      for (final raw in asList(result['items']))
        DocumentSummary.fromJson(asMap(raw)),
    ];
  }

  DocumentOpenResult createDocument({
    required String title,
    required DocumentKind kind,
    String paperPreset = 'A4',
    bool landscape = false,
    PageBackground background = PageBackground.blank,
    String? folderId,
  }) {
    final result = _call('create_document', {
      'title': title,
      'kind': kind.wire,
      'paper': {
        'preset': paperPreset,
        'landscape': landscape,
        'background': background.wire,
      },
      if (folderId != null && folderId.isNotEmpty) 'folderId': folderId,
    });
    return DocumentOpenResult.fromJson(result);
  }

  DocumentOpenResult openDocument(String id) =>
      DocumentOpenResult.fromJson(_call('open_document', {'id': id}));

  int saveDocument(String documentId, SaveBatch batch) {
    if (batch.isEmpty) return DateTime.now().millisecondsSinceEpoch;
    final payload = encodeSaveBatchMpk1(documentId, batch);
    final result = core.saveDocumentPacked(payload);
    return readInt(result['updatedAt']);
  }

  ({
    String title,
    int updatedAt,
    int updatedWikiLinks,
    List<String> updatedDocumentIds,
  }) renameDocument(String id, String title) {
    final result = _call('rename_document', {'id': id, 'title': title});
    final updatedDocIds = <String>[
      for (final raw in asList(result['updatedDocumentIds']))
        if (raw is String && raw.isNotEmpty) raw,
    ];
    return (
      title: readString(result['title'], title),
      updatedAt: readInt(result['updatedAt']),
      updatedWikiLinks: readInt(result['updatedWikiLinks']),
      updatedDocumentIds: List.unmodifiable(updatedDocIds),
    );
  }

  bool toggleFavorite(String id) =>
      readBool(_call('toggle_favorite', {'id': id})['favorite']);

  void moveDocument(String id, String? folderId) {
    _call('move_document', {'id': id, 'folderId': folderId ?? ''});
  }

  void deleteDocument(String id) => _call('delete_document', {'id': id});
  void restoreDocument(String id) => _call('restore_document', {'id': id});
  void purgeDocument(String id) {
    unawaited(evictBookSession(id));
    _call('purge_document', {'id': id});
  }

  int bulkDocumentAction(Iterable<String> ids, String action, {String? folderId}) {
    final result = _call('bulk_document_action', {
      'ids': ids.toList(),
      'action': action,
      'folderId': ?folderId,
    });
    return readInt(result['affected'] ?? result['updated']);
  }

  List<String> bulkPurgeDocuments(Iterable<String> ids) {
    unawaited(evictBookSession());
    final result = _call('bulk_purge_documents', {'ids': ids.toList()});
    return [for (final raw in asList(result['ids'])) readString(raw)];
  }

  List<String> emptyTrash() {
    unawaited(evictBookSession());
    final result = _call('empty_trash');
    return [for (final raw in asList(result['ids'])) readString(raw)];
  }

  List<FolderInfo> listFolders() {
    final result = _call('list_folders');
    return _parseFolderItems(result, strict: false);
  }

  /// Runs `list_folders` in a short-lived worker isolate so folder sidebar
  /// refresh never blocks the UI thread. Allowed on read-only workspaces.
  Future<List<FolderInfo>> listFoldersAsync() async {
    final result = await _worker('list_folders', {});
    return _parseResponse(
      'list_folders',
      () => _parseFolderItems(result, strict: true),
    );
  }

  List<FolderInfo> _parseFolderItems(
    Map<String, dynamic> result, {
    required bool strict,
  }) {
    final rawItems = result['items'];
    if (strict && rawItems is! List) {
      throw const FormatException('items must be a list');
    }
    final items = rawItems is List ? rawItems : const <dynamic>[];
    final folders = <FolderInfo>[];
    for (final raw in items) {
      if (strict && raw is! Map) {
        throw const FormatException('item must be an object');
      }
      folders.add(FolderInfo.fromJson(asMap(raw)));
    }
    return folders;
  }

  FolderInfo createFolder(String name, {String? parentId}) =>
      FolderInfo.fromJson(_call('create_folder', {
        'name': name,
        if (parentId != null && parentId.isNotEmpty) 'parentId': parentId,
      }));

  void renameFolder(String id, String name) => _call('rename_folder', {'id': id, 'name': name});
  void deleteFolder(String id) => _call('delete_folder', {'id': id});

  String? getSetting(String key) =>
      readNullableString(_call('get_setting', {'key': key})['value']);

  void setSetting(String key, String? value) =>
      _call('set_setting', {'key': key, 'value': value});

  Future<Map<String, String>> listSettings({String prefix = ''}) {
    return collectListSettingsPages(
      (offset) => _worker('list_settings', {'prefix': prefix, 'offset': offset}),
    );
  }

  /// Synchronously fetches all settings matching [prefix] (defaults to global
  /// `settings` table rows, excluding `reading.` / `bookmarks.`) in bounded
  /// pages so [EditorController.initialize] pays 1 FFI round-trip instead of 9.
  Map<String, String> listSettingsSync({String prefix = ''}) {
    final items = <String, String>{};
    var offset = 0;
    for (var page = 0; page < 20; page++) {
      final result = _call('list_settings', {
        'prefix': prefix,
        'offset': offset,
      });
      final parsed = _parseListSettingsPageChecked(result);
      _mergeListSettingsPage(items, parsed.items);
      if (!parsed.truncated) return items;
      if (parsed.items.isEmpty) {
        throw MeowoException(
          'bad_core',
          'Invalid list_settings response: truncated page made no progress',
        );
      }
      final nextOffset = offset + parsed.items.length;
      if (nextOffset <= offset || nextOffset > _maxSettingsOffset) {
        throw MeowoException(
          'bad_core',
          'Invalid list_settings response: offset out of range',
        );
      }
      offset = nextOffset;
    }
    throw MeowoException(
      'bad_core',
      'Invalid list_settings response: pagination limit exceeded',
    );
  }

  PageModel getPage(String documentId, {String? pageId, int? pageIndex}) {
    final args = <String, dynamic>{
      'documentId': documentId,
      'pageId': ?pageId,
      if (pageId == null) 'pageIndex': ?pageIndex,
    };
    final packed = core.getPagePacked(args);
    return _parseResponse('get_page', () => decodePageMpk1(packed));
  }

  /// Loads a page off the UI isolate via the persistent DB worker when running
  /// on a real [MeowoRepository], preventing SQLite stalls during continuous
  /// scroll and spread page turns. Subclasses (test fakes/overrides) fall back
  /// to [getPage] so custom test doubles continue to work transparently.
  Future<PageModel> getPageAsync(
    String documentId, {
    String? pageId,
    int? pageIndex,
  }) async {
    if (runtimeType != MeowoRepository) {
      return getPage(documentId, pageId: pageId, pageIndex: pageIndex);
    }
    final args = <String, dynamic>{
      'documentId': documentId,
      'pageId': ?pageId,
      if (pageId == null) 'pageIndex': ?pageIndex,
    };
    final packed = await _ensureDbWorker().getPagePacked(args);
    return _parseResponse('get_page', () => decodePageMpk1(packed));
  }

  Future<AssetInfo> addAssetFromFile(
    String documentId,
    String sourcePath, {
    String? name,
    String? mime,
    String kind = 'attachment',
  }) async {
    final result = await _worker('add_asset_file', {
      'documentId': documentId,
      'sourcePath': sourcePath,
      if (name != null && name.isNotEmpty) 'name': name,
      if (mime != null && mime.isNotEmpty) 'mime': mime,
      'kind': kind,
    });
    return AssetInfo.fromJson(result);
  }

  ({String path, int size, String mime}) extractAsset(
    String documentId,
    String assetId,
    String targetPath,
  ) {
    final result = _call('extract_asset', {
      'documentId': documentId,
      'assetId': assetId,
      'targetPath': targetPath,
    });
    return (
      path: readString(result['path'], targetPath),
      size: readInt(result['size']),
      mime: readString(result['mime']),
    );
  }

  /// Extracts an asset to [targetPath] in a short-lived worker isolate so
  /// large attachment/image writes never block the UI thread. Read-only
  /// workspaces allow extraction because it only writes outside the library.
  Future<({String path, int size, String mime})> extractAssetAsync(
    String documentId,
    String assetId,
    String targetPath,
  ) async {
    final result = await _worker('extract_asset', {
      'documentId': documentId,
      'assetId': assetId,
      'targetPath': targetPath,
    });
    return _parseResponse(
      'extract_asset',
      () => (
        path: readString(result['path'], targetPath),
        size: readInt(result['size']),
        mime: readString(result['mime']),
      ),
    );
  }

  AssetInfo assetInfo(String documentId, String assetId) =>
      AssetInfo.fromJson(_call('asset_info', {'documentId': documentId, 'assetId': assetId}));

  List<AssetInfo> listAssets(String documentId) {
    final result = _call('list_assets', {'documentId': documentId});
    return [
      for (final raw in asList(result['assets'])) AssetInfo.fromJson(asMap(raw)),
    ];
  }

  /// Lists attachments in a short-lived worker isolate. Read-only workspaces
  /// are allowed because this operation only reads document metadata.
  Future<List<AssetInfo>> listAssetsAsync(String documentId) async {
    final result = await _worker('list_assets', {'documentId': documentId});
    return _parseResponse(
      'list_assets',
      () => parseAssetListResponse(result),
    );
  }

  void deleteAsset(String documentId, String assetId) =>
      _call('delete_asset', {'documentId': documentId, 'assetId': assetId});

  /// Deletes an attachment in a short-lived worker isolate. Rejected up front
  /// on read-only workspaces; read-write workspaces rely on the native
  /// reference and protection checks.
  Future<void> deleteAssetAsync(String documentId, String assetId) async {
    final result = await _worker('delete_asset', {
      'documentId': documentId,
      'assetId': assetId,
    });
    _parseResponse<void>('delete_asset', () {
      validateDeleteAssetResponse(result, assetId);
    });
  }

  Future<ExportDocumentResult> exportDocument(
    String id,
    String targetPath, {
    bool overwrite = false,
  }) async {
    final result = await _worker('export_document', {
      'id': id,
      'targetPath': targetPath,
      'overwrite': overwrite,
    });
    return (path: readString(result['path'], targetPath), size: readInt(result['size']));
  }

  /// Writes stored notes as Markdown through a read-only worker isolate.
  /// Must stay outside [_workerWriteOps] so read-only workspaces can export.
  Future<ExportDocumentResult> exportMarkdown(
    String documentId,
    String targetPath, {
    bool overwrite = false,
  }) async {
    final result = await _worker('export_markdown', {
      'documentId': documentId,
      'targetPath': targetPath,
      'overwrite': overwrite,
    });
    return _parseResponse('export_markdown', () {
      final path = result['path'];
      final size = result['size'];
      if (path is! String || path.isEmpty) {
        throw const FormatException('export_markdown response missing path');
      }
      if (size is! int || size < 0) {
        throw const FormatException('export_markdown response missing size');
      }
      return (path: path, size: size);
    });
  }

  Future<ProbeInfo> probeBook(String path, {String password = ''}) async {
    final result = await _worker('probe_book', {
      'sourcePath': path,
      if (password.isNotEmpty) 'password': password,
    });
    return ProbeInfo.fromJson(result);
  }

  Future<ImportResult> importBook(
    String path, {
    String password = '',
    String? title,
    String progressPath = '',
    bool preRenderSnapshots = false,
  }) async {
    final result = await _worker('import_book', {
      'sourcePath': path,
      if (password.isNotEmpty) 'password': password,
      if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
      if (progressPath.isNotEmpty) 'progressPath': progressPath,
      if (preRenderSnapshots) 'preRenderSnapshots': true,
    });
    return ImportResult.fromJson(result);
  }

  Future<ImportResult> importMarkdown(
    String path, {
    String? title,
    String progressPath = '',
  }) async {
    final result = await _worker('import_markdown', {
      'sourcePath': path,
      if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
      if (progressPath.isNotEmpty) 'progressPath': progressPath,
    });
    return ImportResult.fromJson(result);
  }

  /// Imports a standalone `.meowo` document package (schema v2 or v3),
  /// validating integrity read-only before migrating and assigning a new ID.
  Future<ImportResult> importDocument(
    String path, {
    String? title,
    String? folderId,
  }) async {
    final result = await _worker('import_document', {
      'sourcePath': path,
      if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
      if (folderId != null && folderId.isNotEmpty) 'folderId': folderId,
    });
    return ImportResult.fromJson(result);
  }

  /// Renders a book page (or viewport-clipped zoom tile) directly to RGBA8888
  /// pixels via the persistent native render worker (zero JSON/SVG overhead).
  Future<RenderedRgbaBytes?> renderBookPageRgba(
    String documentId,
    int pageIndex, {
    required double scale,
    int clipX = 0,
    int clipY = 0,
    int clipW = 0,
    int clipH = 0,
  }) async {
    if (!supportsNativeRgbaRender) return null;
    return _ensureRenderWorker().renderBookPageRgba(
      documentId,
      pageIndex,
      scale,
      clipX: clipX,
      clipY: clipY,
      clipW: clipW,
      clipH: clipH,
    );
  }

  /// Renders a reflowable EPUB page directly to RGBA8888 pixels at the
  /// requested layout dimensions and font size without reverting to fixed A4.
  Future<RenderedRgbaBytes?> renderEpubReflowRgba(
    String documentId,
    int pageIndex, {
    required double width,
    required double height,
    required double fontSize,
    required double scale,
  }) async {
    if (!supportsNativeRgbaRender) return null;
    return _ensureRenderWorker().renderEpubReflowRgba(
      documentId,
      pageIndex,
      width: width,
      height: height,
      fontSize: fontSize,
      scale: scale,
    );
  }

  /// Evicts cached MuPDF sessions on all spawned workers.
  Future<void> evictBookSession([String? documentId]) async {
    final args = <String, dynamic>{
      if (documentId != null && documentId.isNotEmpty) 'documentId': documentId,
    };
    await Future.wait([
      if (_renderWorker != null) _renderWorker!.evictBookSession(documentId),
      if (_dbWorker != null)
        _dbWorker!.invoke('evict_book_session', args).catchError((_) => <String, dynamic>{}),
      if (_bgDbWorker != null)
        _bgDbWorker!.invoke('evict_book_session', args).catchError((_) => <String, dynamic>{}),
    ]);
  }

  /// Unlocks an encrypted PDF in the render, DB, and background export workers
  /// (password lives in RAM only).
  Future<void> unlockBookSession(String documentId, String password) async {
    final args = <String, dynamic>{
      'documentId': documentId,
      'password': password,
    };
    await _ensureRenderWorker().invoke('unlock_book_session', args);
    await _worker('unlock_book_session', args);
    await _ensureBgDbWorker().invoke('unlock_book_session', args);
  }

  /// Advances incremental background full-text indexing for a book.
  Future<BookIndexStatus> indexBookPagesStep(
    String documentId, {
    int batchSize = 16,
  }) async {
    final result = await _worker('index_book_pages_step', {
      'documentId': documentId,
      'batchSize': batchSize,
    });
    return _parseResponse(
      'index_book_pages_step',
      () => BookIndexStatus.fromJson(result),
    );
  }

  Future<BookIndexStatus> getBookIndexStatus(String documentId) async {
    final result = await _worker('get_book_index_status', {
      'documentId': documentId,
    });
    return _parseResponse(
      'get_book_index_status',
      () => BookIndexStatus.fromJson(result),
    );
  }

  /// Streams a 1:1 byte-identical copy of the original imported PDF/EPUB.
  Future<ExportDocumentResult> exportOriginalBook(
    String documentId,
    String targetPath, {
    bool overwrite = false,
  }) async {
    final result = await _worker('export_original_book', {
      'documentId': documentId,
      'targetPath': targetPath,
      'overwrite': overwrite,
    });
    final path = readString(result['path']);
    final size = readInt(result['size'], -1);
    if (path.isEmpty || size < 0) {
      throw MeowoException('bad_core', 'Invalid export_original_book response');
    }
    return (path: path, size: size);
  }

  Future<void> touchDocumentOpenedAsync(String documentId) async {
    if (readOnly) return;
    await _worker('touch_document_opened', {'id': documentId});
  }

  Future<List<EpubAnnotationModel>> listEpubAnnotations(
    String documentId,
  ) async {
    final result = await _worker('list_epub_annotations', {
      'documentId': documentId,
    });
    return asList(result['items'] ?? result['annotations'])
        .map((raw) => EpubAnnotationModel.fromJson(asMap(raw)))
        .toList(growable: false);
  }

  Future<EpubAnnotationModel> upsertEpubAnnotation(
    EpubAnnotationModel annotation,
  ) async {
    final result = await _worker('upsert_epub_annotation', annotation.toJson());
    return EpubAnnotationModel.fromJson(asMap(result['annotation']));
  }

  Future<void> deleteEpubAnnotation(String id) async {
    await _worker('delete_epub_annotation', {'id': id});
  }

  /// Bakes an EPUB into a new fixed-layout PDF book document for full ink
  /// annotation & lossless PDF export.
  Future<ImportResult> bakeEpubToPdf(
    String documentId, {
    double width = 595.28,
    double height = 841.89,
    double fontSize = 14.0,
    String? title,
    String? folderId,
  }) async {
    final result = await _worker('bake_epub_to_pdf', {
      'documentId': documentId,
      'width': width,
      'height': height,
      'fontSize': fontSize,
      if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
      if (folderId != null && folderId.isNotEmpty) 'folderId': folderId,
    });
    return ImportResult.fromJson(result);
  }

  /// Batched workspace startup snapshot (info + folders + documents + settings).
  Future<Map<String, dynamic>> workspaceBootstrapAsync({
    String sort = 'updated',
  }) => _worker('workspace_bootstrap', {'sort': sort});

  /// Native read-only query harvesting Markdown `- [ ]`/`- [x]` tasks from the
  /// `embedded_tasks` index without touching `last_opened_at` or opening docs.
  Future<List<Map<String, dynamic>>> harvestEmbeddedTasksAsync({
    bool includeCompleted = true,
    int limit = 200,
  }) async {
    final result = await _worker('harvest_embedded_tasks', {
      'includeCompleted': includeCompleted,
      'limit': limit,
    });
    return asList(result['items'] ?? result['tasks'])
        .map(asMap)
        .toList(growable: false);
  }

  Future<Map<String, dynamic>> gcBlobsAsync() => _worker('gc_blobs', {});

  Future<Map<String, dynamic>> evictBlobsLruAsync({
    int targetFreeBytes = 512 * 1024 * 1024,
  }) => _worker('evict_blobs_lru', {'targetFreeBytes': targetFreeBytes});

  Future<Map<String, dynamic>> syncPackDeltaAsync({
    int sinceSeq = 0,
  }) => _worker('sync_pack_delta', {'sinceLocalSeq': sinceSeq});

  Future<Map<String, dynamic>> syncApplyDeltaAsync(
    Map<String, dynamic> delta, {
    int lastSyncedLocalSeq = 0,
  }) => _worker('sync_apply_delta', {
    'delta': delta,
    'lastSyncedLocalSeq': lastSyncedLocalSeq,
  });

  Future<Map<String, dynamic>> syncStatusAsync() => _worker('sync_status', {});

  Future<BookReaderInfo> getBookReaderInfo(String documentId) async {
    final result = await _worker('get_book_reader_info', {'documentId': documentId});
    return _parseResponse(
      'get_book_reader_info',
      () => BookReaderInfo.fromJson(result),
    );
  }

  Future<BookPageReaderBatch> getBookPageReaderData(
    String documentId,
    List<int> pageIndexes,
  ) async {
    if (pageIndexes.isEmpty) {
      return BookPageReaderBatch(pages: const [], failures: const []);
    }
    final result = await _worker('get_book_page_reader_data', {
      'documentId': documentId,
      'pageIndexes': List<int>.of(pageIndexes),
    });
    return _parseResponse(
      'get_book_page_reader_data',
      () => BookPageReaderBatch.fromJson(result),
    );
  }

  Future<BookSearchResult> searchBookText(String documentId, String query) async {
    final result = await _worker('search_book_text', {
      'documentId': documentId,
      'query': query,
      'mode': 'auto',
    });
    return _parseResponse(
      'search_book_text',
      () => BookSearchResult.fromJson(result),
    );
  }

  Future<EpubReflowPage> getEpubReflowPage(
    String documentId, {
    required int pageIndex,
    required double width,
    required double height,
    required double fontSize,
  }) async {
    final result = await _ensureRenderWorker().invoke('get_epub_reflow_page', {
      'documentId': documentId,
      'pageIndex': pageIndex,
      'width': width,
      'height': height,
      'fontSize': fontSize,
    });
    return _parseResponse(
      'get_epub_reflow_page',
      () => EpubReflowPage.fromJson(result),
    );
  }

  /// Atomically publishes [tempPath] to [targetPath] via the core's safe
  /// `publish_temp_file` helper (rejects symlinks/dirs/special files).
  void publishTempFile(
    String tempPath,
    String targetPath, {
    bool overwrite = false,
  }) {
    _call('publish_temp_file', {
      'tempPath': tempPath,
      'targetPath': targetPath,
      'overwrite': overwrite,
    });
  }

  Future<PdfExportResult> exportPdf({
    required String documentId,
    required String targetPath,
    required List<int> pageIndexes,
    required String overlayDir,
    required String progressPath,
    required String cancelPath,
    bool overwrite = false,
    bool preserveTextLayer = true,
    StudyTapeExportMode studyTapeMode = StudyTapeExportMode.covered,
    Map<String, dynamic>? region,
    Map<String, Map<String, dynamic>>? regionsByPage,
  }) async {
    final result = await _worker('export_pdf', {
      'documentId': documentId,
      'targetPath': targetPath,
      'pageIndexes': pageIndexes,
      'overlayDir': overlayDir,
      'progressPath': progressPath,
      'cancelPath': cancelPath,
      'overwrite': overwrite,
      'preserveTextLayer': preserveTextLayer,
      'studyTapeMode': studyTapeMode.wire,
      'region': ?region,
      'regionsByPage': ?regionsByPage,
    });
    return PdfExportResult.fromJson(result);
  }

  // ---------------------------------------------------------------------------
  // Todo lists & items
  // ---------------------------------------------------------------------------

  List<TodoListModel> listTodoLists() {
    final result = core.call('list_todo_lists');
    return asList(result['lists'])
        .map((raw) => TodoListModel.fromJson(asMap(raw)))
        .toList(growable: false);
  }

  Future<List<TodoListModel>> listTodoListsAsync() async {
    final result = await _worker('list_todo_lists', const {});
    return asList(result['lists'])
        .map((raw) => TodoListModel.fromJson(asMap(raw)))
        .toList(growable: false);
  }

  TodoListModel createTodoList({
    required String name,
    int? color,
    String? icon,
    int sortOrder = 0,
  }) {
    final result = core.call('create_todo_list', {
      'name': name,
      'color': ?color,
      'icon': ?icon,
      'sortOrder': sortOrder,
    });
    return TodoListModel.fromJson(asMap(result['list']));
  }

  TodoListModel updateTodoList({
    required String id,
    String? name,
    int? color,
    bool clearColor = false,
    String? icon,
    bool clearIcon = false,
    int? sortOrder,
  }) {
    final result = core.call('update_todo_list', {
      'id': id,
      'name': ?name,
      'color': ?color,
      if (clearColor) 'clearColor': true,
      'icon': ?icon,
      if (clearIcon) 'clearIcon': true,
      'sortOrder': ?sortOrder,
    });
    return TodoListModel.fromJson(asMap(result['list']));
  }

  void deleteTodoList(String id, {bool deleteItems = false}) {
    core.call('delete_todo_list', {
      'id': id,
      'deleteItems': deleteItems,
    });
  }

  Map<String, Object?> _todoListArgs({
    required TodoSmartFilter filter,
    String? listId,
    String? today,
    String? query,
    required bool includeCompleted,
  }) {
    return {
      'filter': filter.wire,
      if (listId != null && listId.isNotEmpty) 'listId': listId,
      if (today != null && today.isNotEmpty) 'today': today,
      if (query != null && query.trim().isNotEmpty) 'query': query.trim(),
      'includeCompleted': includeCompleted,
    };
  }

  TodoListResult _parseTodoListResult(Map<String, dynamic> result) {
    final items = asList(result['items'])
        .map((raw) => TodoItemModel.fromJson(asMap(raw)))
        .toList(growable: false);
    final counts = TodoCounts.fromJson(asMap(result['counts']));
    return TodoListResult(items: items, counts: counts);
  }

  TodoListResult listTodoItems({
    TodoSmartFilter filter = TodoSmartFilter.all,
    String? listId,
    String? today,
    String? query,
    bool includeCompleted = true,
  }) {
    final result = core.call(
      'list_todo_items',
      _todoListArgs(
        filter: filter,
        listId: listId,
        today: today,
        query: query,
        includeCompleted: includeCompleted,
      ),
    );
    return _parseTodoListResult(result);
  }

  Future<TodoListResult> listTodoItemsAsync({
    TodoSmartFilter filter = TodoSmartFilter.all,
    String? listId,
    String? today,
    String? query,
    bool includeCompleted = true,
  }) async {
    final result = await _worker(
      'list_todo_items',
      _todoListArgs(
        filter: filter,
        listId: listId,
        today: today,
        query: query,
        includeCompleted: includeCompleted,
      ),
    );
    return _parseTodoListResult(result);
  }

  TodoItemModel createTodoItem({
    required String title,
    String? listId,
    bool important = false,
    String? myDayDate,
    String? dueDate,
    String note = '',
    List<TodoStep> steps = const [],
    SourceRef? sourceRef,
    TodoRecurrence? recurrence,
  }) {
    final result = core.call('create_todo_item', {
      'title': title,
      if (listId != null && listId.isNotEmpty) 'listId': listId,
      'important': important,
      if (myDayDate != null && myDayDate.isNotEmpty) 'myDayDate': myDayDate,
      if (dueDate != null && dueDate.isNotEmpty) 'dueDate': dueDate,
      'note': note,
      if (steps.isNotEmpty) 'steps': [for (final s in steps) s.toJson()],
      if (sourceRef != null) 'sourceRef': sourceRef.toJson(),
      if (recurrence != null) 'recurrence': recurrence.toJson(),
    });
    return TodoItemModel.fromJson(asMap(result['item']));
  }

  TodoItemModel updateTodoItem({
    required String id,
    String? title,
    String? listId,
    bool clearListId = false,
    bool? completed,
    bool? important,
    String? myDayDate,
    bool clearMyDayDate = false,
    String? dueDate,
    bool clearDueDate = false,
    String? note,
    List<TodoStep>? steps,
    SourceRef? sourceRef,
    bool clearSourceRef = false,
    TodoRecurrence? recurrence,
    bool clearRecurrence = false,
    String? today,
    int? sortOrder,
  }) {
    final result = core.call('update_todo_item', {
      'id': id,
      'title': ?title,
      'listId': ?listId,
      if (clearListId) 'clearList': true,
      'completed': ?completed,
      'important': ?important,
      'myDayDate': ?myDayDate,
      if (clearMyDayDate) 'clearMyDay': true,
      'dueDate': ?dueDate,
      if (clearDueDate) 'clearDueDate': true,
      'note': ?note,
      if (steps != null) 'steps': [for (final s in steps) s.toJson()],
      if (sourceRef != null) 'sourceRef': sourceRef.toJson(),
      if (clearSourceRef) 'clearSourceRef': true,
      if (recurrence != null) 'recurrence': recurrence.toJson(),
      if (clearRecurrence) 'clearRecurrence': true,
      if (today != null && today.isNotEmpty) 'today': today,
      'sortOrder': ?sortOrder,
    });
    return TodoItemModel.fromJson(asMap(result['item']));
  }

  void reorderTodoItems(List<String> orderedIds) {
    if (orderedIds.isEmpty) return;
    core.call('reorder_todo_items', {'orderedIds': orderedIds});
  }

  void deleteTodoItem(String id) {
    core.call('delete_todo_item', {'id': id});
  }

  // ---------------------------------------------------------------------------
  // Memos (IM-style single-page notes)
  // ---------------------------------------------------------------------------

  Map<String, Object?> _memoListArgs({
    String? query,
    String? tag,
    required bool pinnedOnly,
    required int limit,
    required int offset,
  }) {
    return {
      if (query != null && query.trim().isNotEmpty) 'query': query.trim(),
      if (tag != null && tag.trim().isNotEmpty) 'tag': tag.trim(),
      'pinnedOnly': pinnedOnly,
      'limit': limit,
      'offset': offset,
    };
  }

  ({List<MemoItemModel> memos, int total, bool hasMore}) _parseMemoListResult(
    Map<String, dynamic> result,
    int offset,
  ) {
    final memos = asList(result['memos'])
        .map((raw) => MemoItemModel.fromJson(asMap(raw)))
        .toList(growable: false);
    final total = readInt(result['total'], memos.length);
    final hasMore = readBool(result['hasMore'], offset + memos.length < total);
    return (memos: memos, total: total, hasMore: hasMore);
  }

  ({List<MemoItemModel> memos, int total, bool hasMore}) listMemos({
    String? query,
    String? tag,
    bool pinnedOnly = false,
    int limit = 200,
    int offset = 0,
  }) {
    final result = core.call(
      'list_memos',
      _memoListArgs(
        query: query,
        tag: tag,
        pinnedOnly: pinnedOnly,
        limit: limit,
        offset: offset,
      ),
    );
    return _parseMemoListResult(result, offset);
  }

  Future<({List<MemoItemModel> memos, int total, bool hasMore})>
  listMemosAsync({
    String? query,
    String? tag,
    bool pinnedOnly = false,
    int limit = 200,
    int offset = 0,
  }) async {
    final result = await _worker(
      'list_memos',
      _memoListArgs(
        query: query,
        tag: tag,
        pinnedOnly: pinnedOnly,
        limit: limit,
        offset: offset,
      ),
    );
    return _parseMemoListResult(result, offset);
  }

  List<MemoTagCount> listMemoTags() {
    final result = core.call('list_memo_tags', const {});
    return asList(result['tags'])
        .map((raw) => MemoTagCount.fromJson(asMap(raw)))
        .toList(growable: false);
  }

  Future<List<MemoTagCount>> listMemoTagsAsync() async {
    final result = await _worker('list_memo_tags', const {});
    return asList(result['tags'])
        .map((raw) => MemoTagCount.fromJson(asMap(raw)))
        .toList(growable: false);
  }

  MemoItemModel getMemo(String id) {
    final result = core.call('get_memo', {'id': id});
    return MemoItemModel.fromJson(asMap(result['memo']));
  }

  MemoItemModel createMemo({
    String basicMarkdown = '',
    String detailMarkdown = '',
    List<MemoAssetRef> basicAssets = const [],
    List<MemoAssetRef> detailAssets = const [],
    SourceRef? sourceRef,
    bool pinned = false,
  }) {
    final result = core.call('create_memo', {
      'basicMarkdown': basicMarkdown,
      'detailMarkdown': detailMarkdown,
      if (basicAssets.isNotEmpty)
        'basicAssets': [for (final a in basicAssets) a.toJson()],
      if (detailAssets.isNotEmpty)
        'detailAssets': [for (final a in detailAssets) a.toJson()],
      if (sourceRef != null) 'sourceRef': sourceRef.toJson(),
      'pinned': pinned,
    });
    return _parseMemoResult(result);
  }

  MemoItemModel updateMemo({
    required String id,
    String? basicMarkdown,
    String? detailMarkdown,
    List<MemoAssetRef>? basicAssets,
    List<MemoAssetRef>? detailAssets,
    SourceRef? sourceRef,
    bool clearSourceRef = false,
    bool? pinned,
  }) {
    final result = core.call(
      'update_memo',
      _updateMemoArgs(
        id: id,
        basicMarkdown: basicMarkdown,
        detailMarkdown: detailMarkdown,
        basicAssets: basicAssets,
        detailAssets: detailAssets,
        sourceRef: sourceRef,
        clearSourceRef: clearSourceRef,
        pinned: pinned,
      ),
    );
    return _parseMemoResult(result);
  }

  /// Persists memo edits off the UI isolate via the interactive DB worker so
  /// debounced autosave while typing never stalls frame rendering. Test
  /// subclasses fall back to synchronous [updateMemo].
  Future<MemoItemModel> updateMemoAsync({
    required String id,
    String? basicMarkdown,
    String? detailMarkdown,
    List<MemoAssetRef>? basicAssets,
    List<MemoAssetRef>? detailAssets,
    SourceRef? sourceRef,
    bool clearSourceRef = false,
    bool? pinned,
  }) async {
    if (runtimeType != MeowoRepository) {
      return updateMemo(
        id: id,
        basicMarkdown: basicMarkdown,
        detailMarkdown: detailMarkdown,
        basicAssets: basicAssets,
        detailAssets: detailAssets,
        sourceRef: sourceRef,
        clearSourceRef: clearSourceRef,
        pinned: pinned,
      );
    }
    final result = await _worker(
      'update_memo',
      _updateMemoArgs(
        id: id,
        basicMarkdown: basicMarkdown,
        detailMarkdown: detailMarkdown,
        basicAssets: basicAssets,
        detailAssets: detailAssets,
        sourceRef: sourceRef,
        clearSourceRef: clearSourceRef,
        pinned: pinned,
      ),
    );
    return _parseMemoResult(result);
  }

  void deleteMemo(String id) {
    core.call('delete_memo', {'id': id});
  }

  ({String id, String title}) promoteMemoToNote(
    String id, {
    String? title,
    String? folderId,
  }) {
    final result = core.call('promote_memo_to_note', {
      'id': id,
      if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
      if (folderId != null && folderId.isNotEmpty) 'folderId': folderId,
    });
    final doc = asMap(result['document']);
    return (id: readString(doc['id']), title: readString(doc['title']));
  }

  DocumentBacklinks listDocumentBacklinks(
    String documentId, {
    int? pageIndex,
    String? pageTitle,
    String? excludeOutlinePageId,
    int limit = 50,
    int? nowMs,
  }) {
    final result = _call('list_document_backlinks', {
      'documentId': documentId,
      'pageIndex': ?pageIndex,
      if (pageTitle != null && pageTitle.trim().isNotEmpty)
        'pageTitle': pageTitle.trim(),
      if (excludeOutlinePageId != null &&
          excludeOutlinePageId.trim().isNotEmpty)
        'excludeOutlinePageId': excludeOutlinePageId.trim(),
      'limit': limit,
      'nowMs': ?nowMs,
    });
    return DocumentBacklinks.fromJson(result);
  }

  /// Read-only worker query for bidirectional document backlinks (never blocks UI).
  Future<DocumentBacklinks> listDocumentBacklinksAsync(
    String documentId, {
    int? pageIndex,
    String? pageTitle,
    String? excludeOutlinePageId,
    int limit = 50,
    int? nowMs,
  }) async {
    final result = await _worker('list_document_backlinks', {
      'documentId': documentId,
      'pageIndex': ?pageIndex,
      if (pageTitle != null && pageTitle.trim().isNotEmpty)
        'pageTitle': pageTitle.trim(),
      if (excludeOutlinePageId != null &&
          excludeOutlinePageId.trim().isNotEmpty)
        'excludeOutlinePageId': excludeOutlinePageId.trim(),
      'limit': limit,
      'nowMs': ?nowMs,
    });
    return DocumentBacklinks.fromJson(result);
  }

  // ---------------------------------------------------------------------------
  // Outline Wiki Notebook APIs
  // ---------------------------------------------------------------------------

  List<OutlinePageSummary> listOutlinePages(
    String documentId, {
    bool includeTrashed = false,
    bool includeArchived = false,
    bool includeTemplates = false,
  }) {
    final result = _call('list_outline_pages', {
      'documentId': documentId,
      'includeTrashed': includeTrashed,
      'includeArchived': includeArchived,
      'includeTemplates': includeTemplates,
    });
    return List.unmodifiable(
      asList(result['items']).map((e) => OutlinePageSummary.fromJson(asMap(e))),
    );
  }

  Future<List<OutlinePageSummary>> listOutlinePagesAsync(
    String documentId, {
    bool includeTrashed = false,
    bool includeArchived = false,
    bool includeTemplates = false,
  }) async {
    final result = await _worker('list_outline_pages', {
      'documentId': documentId,
      'includeTrashed': includeTrashed,
      'includeArchived': includeArchived,
      'includeTemplates': includeTemplates,
    });
    return List.unmodifiable(
      asList(result['items']).map((e) => OutlinePageSummary.fromJson(asMap(e))),
    );
  }

  OutlinePage getOutlinePage(String documentId, String pageId) =>
      OutlinePage.fromJson(
        _call('get_outline_page', {
          'documentId': documentId,
          'pageId': pageId,
        }),
      );

  Future<OutlinePage> getOutlinePageAsync(
    String documentId,
    String pageId,
  ) async => OutlinePage.fromJson(
    await _worker('get_outline_page', {
      'documentId': documentId,
      'pageId': pageId,
    }),
  );

  OutlinePage createOutlinePage(
    String documentId, {
    String? parentId,
    String title = '',
    String icon = '',
    String? coverJson,
    String contentMarkdown = '',
    bool isTemplate = false,
    bool pinned = false,
    String? afterPageId,
  }) => OutlinePage.fromJson(
    _call('create_outline_page', {
      'documentId': documentId,
      if (parentId != null && parentId.isNotEmpty) 'parentId': parentId,
      'title': title,
      'icon': icon,
      'coverJson': ?coverJson,
      'contentMarkdown': contentMarkdown,
      'isTemplate': isTemplate,
      'pinned': pinned,
      if (afterPageId != null && afterPageId.isNotEmpty)
        'afterPageId': afterPageId,
    }),
  );

  ({int updatedAt, int wordCount, String excerpt}) updateOutlinePage(
    String documentId,
    String pageId, {
    String? title,
    String? icon,
    String? coverJson,
    bool clearCover = false,
    String? contentMarkdown,
    bool? pinned,
    bool? isTemplate,
  }) {
    final result = _call('update_outline_page', {
      'documentId': documentId,
      'pageId': pageId,
      'title': ?title,
      'icon': ?icon,
      if (clearCover) 'coverJson': null else 'coverJson': ?coverJson,
      'contentMarkdown': ?contentMarkdown,
      'pinned': ?pinned,
      'isTemplate': ?isTemplate,
    });
    return (
      updatedAt: readInt(result['updatedAt']),
      wordCount: readInt(result['wordCount']),
      excerpt: readString(result['excerpt']),
    );
  }

  Future<({int updatedAt, int wordCount, String excerpt})> updateOutlinePageAsync(
    String documentId,
    String pageId, {
    String? title,
    String? icon,
    String? coverJson,
    bool clearCover = false,
    String? contentMarkdown,
    bool? pinned,
    bool? isTemplate,
  }) async {
    final result = await _worker('update_outline_page', {
      'documentId': documentId,
      'pageId': pageId,
      'title': ?title,
      'icon': ?icon,
      if (clearCover) 'coverJson': null else 'coverJson': ?coverJson,
      'contentMarkdown': ?contentMarkdown,
      'pinned': ?pinned,
      'isTemplate': ?isTemplate,
    });
    return (
      updatedAt: readInt(result['updatedAt']),
      wordCount: readInt(result['wordCount']),
      excerpt: readString(result['excerpt']),
    );
  }

  ({String? parentId, String sortKey, int updatedAt}) moveOutlinePage(
    String documentId,
    String pageId, {
    String? newParentId,
    String? beforePageId,
    String? afterPageId,
  }) {
    final result = _call('move_outline_page', {
      'documentId': documentId,
      'pageId': pageId,
      'newParentId': newParentId,
      if (beforePageId != null && beforePageId.isNotEmpty)
        'beforePageId': beforePageId,
      if (afterPageId != null && afterPageId.isNotEmpty)
        'afterPageId': afterPageId,
    });
    return (
      parentId: readNullableString(result['parentId']),
      sortKey: readString(result['sortKey'], 'V'),
      updatedAt: readInt(result['updatedAt']),
    );
  }

  OutlinePage duplicateOutlinePage(
    String documentId,
    String pageId, {
    bool includeChildren = true,
  }) => OutlinePage.fromJson(
    _call('duplicate_outline_page', {
      'documentId': documentId,
      'pageId': pageId,
      'includeChildren': includeChildren,
    }),
  );

  Future<OutlinePage> duplicateOutlinePageAsync(
    String documentId,
    String pageId, {
    bool includeChildren = true,
  }) async => OutlinePage.fromJson(
    await _worker('duplicate_outline_page', {
      'documentId': documentId,
      'pageId': pageId,
      'includeChildren': includeChildren,
    }),
  );

  void trashOutlinePage(String documentId, String pageId) {
    _call('trash_outline_page', {'documentId': documentId, 'pageId': pageId});
  }

  void restoreOutlinePage(String documentId, String pageId) {
    _call('restore_outline_page', {
      'documentId': documentId,
      'pageId': pageId,
    });
  }

  void purgeOutlinePage(String documentId, String pageId) {
    _call('purge_outline_page', {'documentId': documentId, 'pageId': pageId});
  }

  Future<void> purgeOutlinePageAsync(String documentId, String pageId) async {
    await _worker('purge_outline_page', {
      'documentId': documentId,
      'pageId': pageId,
    });
  }

  int? archiveOutlinePage(
    String documentId,
    String pageId, {
    required bool archived,
  }) {
    final result = _call('archive_outline_page', {
      'documentId': documentId,
      'pageId': pageId,
      'archived': archived,
    });
    return readNullableInt(result['archivedAt']);
  }

  Future<List<OutlineSearchHit>> searchOutlinePagesAsync(
    String documentId,
    String query, {
    int limit = 50,
  }) async {
    final result = await _worker('search_outline_pages', {
      'documentId': documentId,
      'query': query,
      'limit': limit,
    });
    return List.unmodifiable(
      asList(result['items']).map((e) => OutlineSearchHit.fromJson(asMap(e))),
    );
  }

  OutlineExportTreeResult exportOutlineMarkdownTree(
    String documentId,
    String targetDir, {
    bool overwrite = false,
  }) => OutlineExportTreeResult.fromJson(
    _call('export_outline_markdown_tree', {
      'documentId': documentId,
      'targetDir': targetDir,
      'overwrite': overwrite,
    }),
  );

  Future<OutlineExportTreeResult> exportOutlineMarkdownTreeAsync(
    String documentId,
    String targetDir, {
    bool overwrite = false,
  }) async => OutlineExportTreeResult.fromJson(
    await _worker('export_outline_markdown_tree', {
      'documentId': documentId,
      'targetDir': targetDir,
      'overwrite': overwrite,
    }),
  );

  OutlineImportTreeResult importOutlineMarkdownTree(
    String sourceDir, {
    String? documentId,
    String? folderId,
    String? title,
  }) => OutlineImportTreeResult.fromJson(
    _call('import_outline_markdown_tree', {
      'sourceDir': sourceDir,
      if (documentId != null && documentId.isNotEmpty) 'documentId': documentId,
      if (folderId != null && folderId.isNotEmpty) 'folderId': folderId,
      if (title != null && title.isNotEmpty) 'title': title,
    }),
  );

  Future<OutlineImportTreeResult> importOutlineMarkdownTreeAsync(
    String sourceDir, {
    String? documentId,
    String? folderId,
    String? title,
  }) async => OutlineImportTreeResult.fromJson(
    await _worker('import_outline_markdown_tree', {
      'sourceDir': sourceDir,
      if (documentId != null && documentId.isNotEmpty) 'documentId': documentId,
      if (folderId != null && folderId.isNotEmpty) 'folderId': folderId,
      if (title != null && title.isNotEmpty) 'title': title,
    }),
  );

  WorkspaceHealthModel getWorkspaceHealth() =>
      WorkspaceHealthModel.fromJson(_call('get_workspace_health'));

  Future<WorkspaceHealthModel> getWorkspaceHealthAsync() async =>
      WorkspaceHealthModel.fromJson(await _worker('get_workspace_health', {}));

  WorkspaceOptimizeResult optimizeWorkspace() =>
      WorkspaceOptimizeResult.fromJson(_call('optimize_workspace'));

  Future<WorkspaceOptimizeResult> optimizeWorkspaceAsync() async =>
      WorkspaceOptimizeResult.fromJson(await _worker('optimize_workspace', {}));

  /// Streams a CRC32-checksummed `.meowo-vault` backup in a background worker.
  /// Must stay outside [_workerWriteOps] so read-only workspaces can back up.
  Future<WorkspaceBackupExportResult> exportWorkspaceBackupAsync(
    String targetPath, {
    bool overwrite = false,
  }) async {
    final raw = await _worker('export_workspace_backup', {
      'targetPath': targetPath,
      'overwrite': overwrite,
    });
    return _parseResponse(
      'export_workspace_backup',
      () => WorkspaceBackupExportResult.fromJson(raw),
    );
  }

  /// Verifies a `.meowo-vault` archive in a background worker without touching
  /// the active workspace.
  Future<WorkspaceBackupInfo> inspectWorkspaceBackupAsync(
    String sourcePath,
  ) async => WorkspaceBackupInfo.fromJson(
    await _worker('inspect_workspace_backup', {'sourcePath': sourcePath}),
  );

  /// Atomically restores a verified `.meowo-vault` archive on the main handle
  /// (keeping a non-destructive pre-restore archive copy).
  WorkspaceBackupRestoreResult restoreWorkspaceBackup(String sourcePath) =>
      WorkspaceBackupRestoreResult.fromJson(
        _call('restore_workspace_backup', {'sourcePath': sourcePath}),
      );
}
