import 'dart:async';
import 'dart:isolate';

import '../core/errors.dart';
import '../core/meowo_core.dart';
import '../core/models.dart';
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
    final ({List<MapEntry<String, String>> items, bool truncated}) parsed;
    try {
      parsed = _parseListSettingsPage(result);
    } on FormatException catch (error) {
      throw MeowoException('bad_core', 'Invalid list_settings response: ${error.message}');
    }
    for (final entry in parsed.items) {
      if (items.containsKey(entry.key)) {
        throw MeowoException(
          'bad_core',
          'Invalid list_settings response: duplicate key',
        );
      }
      items[entry.key] = entry.value;
    }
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

  /// Whether the workspace handle was opened read-only because another
  /// instance holds the library lock.
  bool get readOnly => _readOnly ??= workspaceInfo().readOnly;

  /// Whether this repository supports direct native MuPDF RGBA page/tile
  /// rendering via [renderBookPageRgba]. Real workspaces return true; legacy
  /// SVG-mock test repositories may override to false.
  bool get supportsNativeRgbaRender => true;

  NativeRenderWorker _ensureRenderWorker() =>
      _renderWorker ??= NativeRenderWorker(libraryRoot: libraryRoot);

  /// Releases the persistent native render worker isolate and its cached MuPDF
  /// sessions. Safe to call multiple times.
  void dispose() {
    _renderWorker?.dispose();
    _renderWorker = null;
  }

  /// Shuts down any persistent background render isolate so no cached SQLite or
  /// MuPDF handles remain attached to pre-restore files before a workspace
  /// backup swap. A fresh worker is spawned lazily on the next render.
  Future<void> resetRenderWorker() async {
    final w = _renderWorker;
    _renderWorker = null;
    w?.dispose();
    // Yield a microtask so isolate termination propagates cleanly.
    await Future<void>.delayed(Duration.zero);
  }

  static const Set<String> _workerWriteOps = {
    'add_asset_file',
    'delete_asset',
    'import_apkg',
    'import_book',
    'import_document',
    'import_markdown',
    'optimize_workspace',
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
    final root = libraryRoot;
    final outcome = await Isolate.run(() async {
      MeowoCore? worker;
      try {
        worker = await MeowoCore.open(root, acquireLock: false);
        final result = worker.call(op, args);
        return <String, dynamic>{'ok': true, 'result': result};
      } on MeowoException catch (e) {
        return <String, dynamic>{'ok': false, 'code': e.code, 'message': e.message};
      } catch (error) {
        return <String, dynamic>{
          'ok': false,
          'code': 'internal_error',
          'message': error.toString(),
        };
      } finally {
        worker?.close();
      }
    });
    if (outcome['ok'] != true) {
      throw MeowoException(
        outcome['code'] as String? ?? 'internal_error',
        outcome['message'] as String? ?? 'Background operation failed.',
      );
    }
    final result = outcome['result'];
    if (result is Map) return result.cast<String, dynamic>();
    return <String, dynamic>{};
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
    unawaited(_renderWorker?.evictBookSession(id));
    _call('purge_document', {'id': id});
  }

  int bulkDocumentAction(Iterable<String> ids, String action, {String? folderId}) {
    final result = _call('bulk_document_action', {
      'ids': ids.toList(),
      'action': action,
      'folderId': ?folderId,
    });
    return readInt(result['updated']);
  }

  List<String> bulkPurgeDocuments(Iterable<String> ids) {
    unawaited(_renderWorker?.evictBookSession());
    final result = _call('bulk_purge_documents', {'ids': ids.toList()});
    return [for (final raw in asList(result['ids'])) readString(raw)];
  }

  List<String> emptyTrash() {
    unawaited(_renderWorker?.evictBookSession());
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

  PageModel getPage(String documentId, {String? pageId, int? pageIndex}) {
    final args = <String, dynamic>{
      'documentId': documentId,
      'pageId': ?pageId,
      if (pageId == null) 'pageIndex': ?pageIndex,
    };
    final packed = core.getPagePacked(args);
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

  /// Evicts cached MuPDF sessions on the persistent render worker.
  Future<void> evictBookSession([String? documentId]) async {
    await _renderWorker?.evictBookSession(documentId);
  }

  Future<Map<int, String>> renderBookPagesSvg(String documentId, List<int> pageIndexes) async {
    if (pageIndexes.isEmpty) return const {};
    final result = await _worker('render_book_pages_svg', {
      'documentId': documentId,
      'pageIndexes': pageIndexes,
    });
    final pages = <int, String>{};
    for (final raw in asList(result['pages'])) {
      final entry = asMap(raw);
      final index = readNullableInt(entry['index']);
      final svg = readNullableString(entry['svg']);
      if (index != null && svg != null) pages[index] = svg;
    }
    return pages;
  }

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

  Future<PdfExportResult> exportPdf({
    required String documentId,
    required String targetPath,
    required List<int> pageIndexes,
    required String overlayDir,
    required String progressPath,
    required String cancelPath,
    bool overwrite = false,
    bool preserveTextLayer = false,
    StudyTapeExportMode studyTapeMode = StudyTapeExportMode.covered,
    Map<String, dynamic>? region,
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

  TodoListResult listTodoItems({
    TodoSmartFilter filter = TodoSmartFilter.all,
    String? listId,
    String? today,
    String? query,
    bool includeCompleted = true,
  }) {
    final result = core.call('list_todo_items', {
      'filter': filter.wire,
      if (listId != null && listId.isNotEmpty) 'listId': listId,
      if (today != null && today.isNotEmpty) 'today': today,
      if (query != null && query.trim().isNotEmpty) 'query': query.trim(),
      'includeCompleted': includeCompleted,
    });
    final items = asList(result['items'])
        .map((raw) => TodoItemModel.fromJson(asMap(raw)))
        .toList(growable: false);
    final counts = TodoCounts.fromJson(asMap(result['counts']));
    return TodoListResult(items: items, counts: counts);
  }

  Future<TodoListResult> listTodoItemsAsync({
    TodoSmartFilter filter = TodoSmartFilter.all,
    String? listId,
    String? today,
    String? query,
    bool includeCompleted = true,
  }) async {
    final result = await _worker('list_todo_items', {
      'filter': filter.wire,
      if (listId != null && listId.isNotEmpty) 'listId': listId,
      if (today != null && today.isNotEmpty) 'today': today,
      if (query != null && query.trim().isNotEmpty) 'query': query.trim(),
      'includeCompleted': includeCompleted,
    });
    final items = asList(result['items'])
        .map((raw) => TodoItemModel.fromJson(asMap(raw)))
        .toList(growable: false);
    final counts = TodoCounts.fromJson(asMap(result['counts']));
    return TodoListResult(items: items, counts: counts);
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
      if (clearListId) 'clearListId': true,
      'completed': ?completed,
      'important': ?important,
      'myDayDate': ?myDayDate,
      if (clearMyDayDate) 'clearMyDayDate': true,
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

  ({List<MemoItemModel> memos, int total, bool hasMore}) listMemos({
    String? query,
    String? tag,
    bool pinnedOnly = false,
    int limit = 200,
    int offset = 0,
  }) {
    final result = core.call('list_memos', {
      if (query != null && query.trim().isNotEmpty) 'query': query.trim(),
      if (tag != null && tag.trim().isNotEmpty) 'tag': tag.trim(),
      'pinnedOnly': pinnedOnly,
      'limit': limit,
      'offset': offset,
    });
    final memos = asList(result['memos'])
        .map((raw) => MemoItemModel.fromJson(asMap(raw)))
        .toList(growable: false);
    final total = readInt(result['total'], memos.length);
    final hasMore = readBool(result['hasMore'], offset + memos.length < total);
    return (memos: memos, total: total, hasMore: hasMore);
  }

  Future<({List<MemoItemModel> memos, int total, bool hasMore})>
  listMemosAsync({
    String? query,
    String? tag,
    bool pinnedOnly = false,
    int limit = 200,
    int offset = 0,
  }) async {
    final result = await _worker('list_memos', {
      if (query != null && query.trim().isNotEmpty) 'query': query.trim(),
      if (tag != null && tag.trim().isNotEmpty) 'tag': tag.trim(),
      'pinnedOnly': pinnedOnly,
      'limit': limit,
      'offset': offset,
    });
    final memos = asList(result['memos'])
        .map((raw) => MemoItemModel.fromJson(asMap(raw)))
        .toList(growable: false);
    final total = readInt(result['total'], memos.length);
    final hasMore = readBool(result['hasMore'], offset + memos.length < total);
    return (memos: memos, total: total, hasMore: hasMore);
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
    return MemoItemModel.fromJson(asMap(result['memo']));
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
    final result = core.call('update_memo', {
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
    });
    return MemoItemModel.fromJson(asMap(result['memo']));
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

  // ---------------------------------------------------------------------------
  // Spaced-Repetition Flashcards & Study Activity Heatmap
  // ---------------------------------------------------------------------------

  FlashcardListResult listFlashcards({
    String? deck,
    bool dueOnly = false,
    int? nowMs,
    int limit = 200,
  }) {
    final result = _call('list_flashcards', {
      if (deck != null && deck.trim().isNotEmpty) 'deck': deck.trim(),
      'dueOnly': dueOnly,
      'nowMs': ?nowMs,
      'limit': limit,
    });
    return FlashcardListResult(
      flashcards: [
        for (final raw in asList(result['flashcards']))
          FlashcardModel.fromJson(asMap(raw)),
      ],
      dueCount: readInt(result['dueCount']),
      totalCount: readInt(result['totalCount']),
      decks: [
        for (final raw in asList(result['decks']))
          FlashcardDeckSummary.fromJson(asMap(raw)),
      ],
    );
  }

  FlashcardModel createFlashcard({
    required String frontMarkdown,
    required String backMarkdown,
    String deck = '',
    SourceRef? sourceRef,
  }) {
    final result = _call('create_flashcard', {
      'frontMarkdown': frontMarkdown,
      'backMarkdown': backMarkdown,
      if (deck.trim().isNotEmpty) 'deck': deck.trim(),
      if (sourceRef != null) 'sourceRef': sourceRef.toJson(),
    });
    return FlashcardModel.fromJson(asMap(result['flashcard']));
  }

  FlashcardModel updateFlashcard({
    required String id,
    String? frontMarkdown,
    String? backMarkdown,
    String? deck,
  }) {
    final result = _call('update_flashcard', {
      'id': id,
      'frontMarkdown': ?frontMarkdown,
      'backMarkdown': ?backMarkdown,
      'deck': ?deck,
    });
    return FlashcardModel.fromJson(asMap(result['flashcard']));
  }

  void deleteFlashcard(String id) {
    _call('delete_flashcard', {'id': id});
  }

  ({FlashcardModel flashcard, int dueCount}) reviewFlashcard(
    String id,
    int rating, {
    int? nowMs,
    String? scheduler,
    double? desiredRetention,
  }) {
    final result = _call('review_flashcard', {
      'id': id,
      'rating': rating,
      'nowMs': ?nowMs,
      'scheduler': ?scheduler,
      'desiredRetention': ?desiredRetention,
    });
    return (
      flashcard: FlashcardModel.fromJson(asMap(result['flashcard'])),
      dueCount: readInt(result['dueCount']),
    );
  }

  StudyHeatmapModel getStudyHeatmap({
    int days = 84,
    String? deck,
    int? tzOffsetMinutes,
    int? nowMs,
  }) {
    final result = _call('get_study_heatmap', {
      'days': days,
      if (deck != null && deck.trim().isNotEmpty) 'deck': deck.trim(),
      'tzOffsetMinutes': ?tzOffsetMinutes,
      'nowMs': ?nowMs,
    });
    return StudyHeatmapModel.fromJson(result);
  }

  ApkgImportResult importApkg(
    String sourcePath, {
    String? defaultDeck,
    int maxCards = 5000,
  }) {
    final raw = _call('import_apkg', {
      'sourcePath': sourcePath,
      if (defaultDeck != null && defaultDeck.trim().isNotEmpty)
        'defaultDeck': defaultDeck.trim(),
      'maxCards': maxCards,
    });
    return _parseResponse('import_apkg', () => ApkgImportResult.fromJson(raw));
  }

  Future<ApkgImportResult> importApkgAsync(
    String sourcePath, {
    String? defaultDeck,
    int maxCards = 5000,
  }) async {
    final raw = await _worker('import_apkg', {
      'sourcePath': sourcePath,
      if (defaultDeck != null && defaultDeck.trim().isNotEmpty)
        'defaultDeck': defaultDeck.trim(),
      'maxCards': maxCards,
    });
    return _parseResponse('import_apkg', () => ApkgImportResult.fromJson(raw));
  }

  /// Exports flashcards to an Anki-compatible `.apkg` archive on a worker
  /// isolate. Must stay outside [_workerWriteOps] so read-only workspaces work.
  Future<ApkgExportResult> exportApkgAsync(
    String targetPath, {
    String? deck,
    bool overwrite = false,
  }) async {
    final raw = await _worker('export_apkg', {
      'targetPath': targetPath,
      if (deck != null && deck.trim().isNotEmpty) 'deck': deck.trim(),
      'overwrite': overwrite,
    });
    return _parseResponse('export_apkg', () => ApkgExportResult.fromJson(raw));
  }

  DocumentBacklinks listDocumentBacklinks(
    String documentId, {
    int? pageIndex,
    int limit = 50,
    int? nowMs,
  }) {
    final result = _call('list_document_backlinks', {
      'documentId': documentId,
      'pageIndex': ?pageIndex,
      'limit': limit,
      'nowMs': ?nowMs,
    });
    return DocumentBacklinks.fromJson(result);
  }

  /// Read-only worker query for bidirectional document backlinks (never blocks UI).
  Future<DocumentBacklinks> listDocumentBacklinksAsync(
    String documentId, {
    int? pageIndex,
    int limit = 50,
    int? nowMs,
  }) async {
    final result = await _worker('list_document_backlinks', {
      'documentId': documentId,
      'pageIndex': ?pageIndex,
      'limit': limit,
      'nowMs': ?nowMs,
    });
    return DocumentBacklinks.fromJson(result);
  }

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

  /// Read-only local Knowledge Graph snapshot (documents, memos, #tags, decks,
  /// sourceRef & [[Wiki-Link]] edges) executed in a background worker isolate.
  Future<KnowledgeGraphModel> getKnowledgeGraphAsync({
    int maxNodes = 160,
    int maxEdges = 400,
  }) async => KnowledgeGraphModel.fromJson(
    await _worker('get_knowledge_graph', {
      'maxNodes': maxNodes,
      'maxEdges': maxEdges,
    }),
  );
}
