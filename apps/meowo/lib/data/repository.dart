import 'dart:isolate';

import '../core/errors.dart';
import '../core/meowo_core.dart';
import '../core/models.dart';
import 'export_models.dart';
import 'save_batch.dart';

typedef ExportDocumentResult = ({String path, int size});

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

  /// Whether the workspace handle was opened read-only because another
  /// instance holds the library lock.
  bool get readOnly => _readOnly ??= workspaceInfo().readOnly;

  static const Set<String> _workerWriteOps = {
    'add_asset_file',
    'import_book',
    'import_markdown',
  };

  Map<String, dynamic> _call(String op, [Map<String, dynamic>? args]) =>
      core.call(op, args);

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
    final result = _call('list_documents', {
      'trash': trash,
      'favorites': favorites,
      if (folderId != null && folderId.isNotEmpty) 'folderId': folderId,
      if (query != null && query.trim().isNotEmpty) 'query': query.trim(),
      'sort': sort,
    });
    return [
      for (final raw in asList(result['items'])) DocumentSummary.fromJson(asMap(raw)),
    ];
  }

  List<DocumentSummary> search(String query) {
    final result = _call('search', {'query': query.trim()});
    return [
      for (final raw in asList(result['items'])) DocumentSummary.fromJson(asMap(raw)),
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
    final result = _call('save_document', batch.toRequest(documentId));
    return readInt(result['updatedAt']);
  }

  ({String title, int updatedAt}) renameDocument(String id, String title) {
    final result = _call('rename_document', {'id': id, 'title': title});
    return (title: readString(result['title'], title), updatedAt: readInt(result['updatedAt']));
  }

  bool toggleFavorite(String id) =>
      readBool(_call('toggle_favorite', {'id': id})['favorite']);

  void moveDocument(String id, String? folderId) {
    _call('move_document', {'id': id, 'folderId': folderId ?? ''});
  }

  void deleteDocument(String id) => _call('delete_document', {'id': id});
  void restoreDocument(String id) => _call('restore_document', {'id': id});
  void purgeDocument(String id) => _call('purge_document', {'id': id});

  int bulkDocumentAction(Iterable<String> ids, String action, {String? folderId}) {
    final result = _call('bulk_document_action', {
      'ids': ids.toList(),
      'action': action,
      'folderId': ?folderId,
    });
    return readInt(result['updated']);
  }

  List<String> bulkPurgeDocuments(Iterable<String> ids) {
    final result = _call('bulk_purge_documents', {'ids': ids.toList()});
    return [for (final raw in asList(result['ids'])) readString(raw)];
  }

  List<String> emptyTrash() {
    final result = _call('empty_trash');
    return [for (final raw in asList(result['ids'])) readString(raw)];
  }

  List<FolderInfo> listFolders() {
    final result = _call('list_folders');
    return [for (final raw in asList(result['items'])) FolderInfo.fromJson(asMap(raw))];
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

  PageModel getPage(String documentId, {String? pageId, int? pageIndex}) {
    final args = <String, dynamic>{
      'documentId': documentId,
      'pageId': ?pageId,
      if (pageId == null) 'pageIndex': ?pageIndex,
    };
    return PageModel.fromJson(_call('get_page', args));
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

  AssetInfo assetInfo(String documentId, String assetId) =>
      AssetInfo.fromJson(_call('asset_info', {'documentId': documentId, 'assetId': assetId}));

  List<AssetInfo> listAssets(String documentId) {
    final result = _call('list_assets', {'documentId': documentId});
    return [
      for (final raw in asList(result['assets'])) AssetInfo.fromJson(asMap(raw)),
    ];
  }

  void deleteAsset(String documentId, String assetId) =>
      _call('delete_asset', {'documentId': documentId, 'assetId': assetId});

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
  }) async {
    final result = await _worker('import_book', {
      'sourcePath': path,
      if (password.isNotEmpty) 'password': password,
      if (title != null && title.trim().isNotEmpty) 'title': title.trim(),
      if (progressPath.isNotEmpty) 'progressPath': progressPath,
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

  Future<PdfExportResult> exportPdf({
    required String documentId,
    required String targetPath,
    required List<int> pageIndexes,
    required String overlayDir,
    required String progressPath,
    required String cancelPath,
    bool overwrite = false,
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
      'region': ?region,
    });
    return PdfExportResult.fromJson(result);
  }
}
