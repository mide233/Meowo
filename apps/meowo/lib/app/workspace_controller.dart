import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';

import '../core/errors.dart';
import '../core/models.dart';
import '../data/repository.dart';
import '../features/editor/editor_controller.dart';

enum LibraryFilter { all, favorites, trash }

enum LibrarySort { updated, created, title }

enum ImportKind { pdf, epub, markdown }

/// Application shell state: library view, open document tabs, preferences and
/// background import progress. Editor-specific state lives in EditorController.
class WorkspaceController extends ChangeNotifier {
  WorkspaceController({required this.repository});

  final MeowoRepository repository;

  late WorkspaceInfo info;
  final List<DocumentSummary> _documents = [];
  final List<FolderInfo> _folders = [];
  final List<EditorController> _tabs = [];

  List<DocumentSummary> get documents => UnmodifiableListView(_documents);
  List<FolderInfo> get folders => UnmodifiableListView(_folders);
  List<EditorController> get tabs => UnmodifiableListView(_tabs);

  LibraryFilter filter = LibraryFilter.all;
  String? selectedFolderId;
  String query = '';
  LibrarySort sort = LibrarySort.updated;
  bool loading = false;
  String? error;

  EditorController? activeTab;
  Locale? locale;
  ThemeMode themeMode = ThemeMode.system;

  bool importing = false;
  ImportKind? importKind;
  double? importProgress;
  int importCompleted = 0;
  int importTotal = 0;
  String importPhase = 'reading';
  Timer? _importPollTimer;
  int _importGeneration = 0;

  bool _disposed = false;

  String get libraryRoot => repository.libraryRoot;
  bool get readOnly => info.readOnly;
  String? get legacyBackupPath => info.legacyBackup;

  Future<void> initialize() async {
    info = repository.workspaceInfo();
    _loadPreferences();
    await refresh();
  }

  void _loadPreferences() {
    final localeSetting = repository.getSetting('locale');
    locale = switch (localeSetting) {
      'zh' => const Locale('zh'),
      'en' => const Locale('en'),
      _ => null,
    };
    final themeSetting = repository.getSetting('theme');
    themeMode = switch (themeSetting) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      _ => ThemeMode.system,
    };
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> refresh() async {
    loading = true;
    error = null;
    _notify();
    try {
      _documents
        ..clear()
        ..addAll(
          repository.listDocuments(
            trash: filter == LibraryFilter.trash,
            favorites: filter == LibraryFilter.favorites,
            folderId: selectedFolderId,
            query: query,
            sort: switch (sort) {
              LibrarySort.updated => 'updated',
              LibrarySort.created => 'created',
              LibrarySort.title => 'title',
            },
          ),
        );
      _folders
        ..clear()
        ..addAll(repository.listFolders());
    } catch (caught) {
      error = caught.toString();
    } finally {
      loading = false;
      _notify();
    }
  }

  Future<void> setFilter(LibraryFilter value) async {
    if (filter == value && selectedFolderId == null) return;
    filter = value;
    selectedFolderId = null;
    await refresh();
  }

  Future<void> setFolder(String? id) async {
    selectedFolderId = id;
    if (id != null && filter != LibraryFilter.all) filter = LibraryFilter.all;
    await refresh();
  }

  Future<void> setQuery(String value) async {
    if (query == value) return;
    query = value;
    await refresh();
  }

  Future<void> setSort(LibrarySort value) async {
    if (sort == value) return;
    sort = value;
    await refresh();
  }

  Future<void> setLocale(String? code) async {
    locale = switch (code) {
      'zh' => const Locale('zh'),
      'en' => const Locale('en'),
      _ => null,
    };
    if (!readOnly) {
      try {
        repository.setSetting('locale', code);
      } catch (_) {
        // Keep the in-memory preference even if persisting failed.
      }
    }
    _notify();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    themeMode = mode;
    if (!readOnly) {
      try {
        repository.setSetting(
          'theme',
          switch (mode) {
            ThemeMode.light => 'light',
            ThemeMode.dark => 'dark',
            ThemeMode.system => null,
          },
        );
      } catch (_) {
        // Keep the in-memory preference even if persisting failed.
      }
    }
    _notify();
  }

  EditorController _makeController(DocumentOpenResult opened) {
    return EditorController(
      repository: repository,
      opened: opened,
      readOnly: readOnly,
      onDocumentChanged: _onDocumentMetaChanged,
    );
  }

  void _onDocumentMetaChanged(DocumentMeta meta) {
    final index = _documents.indexWhere((doc) => doc.id == meta.id);
    if (index >= 0) {
      final old = _documents[index];
      _documents[index] = DocumentSummary(
        id: old.id,
        title: meta.title,
        kind: old.kind,
        createdAt: old.createdAt,
        updatedAt: meta.updatedAt,
        folderId: old.folderId,
        favorite: old.favorite,
        deletedAt: old.deletedAt,
        lastOpened: old.lastOpened,
        pageCount: old.pageCount,
        bookFormat: old.bookFormat,
        author: old.author,
      );
    }
    _notify();
  }

  Future<void> _activateController(EditorController controller) async {
    if (activeTab == controller) return;
    final previous = activeTab;
    if (previous != null) {
      final saved = await previous.flush();
      if (!saved) throw MeowoException('save_failed', 'Unable to save the current document.');
    }
    activeTab = controller;
    _notify();
  }

  Future<void> createDocument({
    required String title,
    required DocumentKind kind,
    String paperPreset = 'A4',
    bool landscape = false,
    PageBackground background = PageBackground.blank,
    String? folderId,
  }) async {
    final previous = activeTab;
    if (previous != null) {
      final saved = await previous.flush();
      if (!saved) throw MeowoException('save_failed', 'Unable to save the current document.');
    }
    final opened = repository.createDocument(
      title: title,
      kind: kind,
      paperPreset: paperPreset,
      landscape: landscape,
      background: background,
      folderId: folderId,
    );
    final controller = _makeController(opened);
    await controller.initialize();
    _tabs.add(controller);
    activeTab = controller;
    await refresh();
  }

  Future<void> openDocument(String id) async {
    final existing = _tabs.where((tab) => tab.documentId == id).firstOrNull;
    if (existing != null) {
      await _activateController(existing);
      return;
    }
    final previous = activeTab;
    if (previous != null) {
      final saved = await previous.flush();
      if (!saved) throw MeowoException('save_failed', 'Unable to save the current document.');
    }
    final opened = repository.openDocument(id);
    final controller = _makeController(opened);
    await controller.initialize();
    _tabs.add(controller);
    activeTab = controller;
    _notify();
  }

  Future<void> activateTab(EditorController tab) async {
    if (!_tabs.contains(tab)) return;
    await _activateController(tab);
  }

  Future<void> showLibrary() async {
    final current = activeTab;
    if (current == null) return;
    final saved = await current.flush();
    if (!saved) throw MeowoException('save_failed', 'Unable to save the current document.');
    activeTab = null;
    await refresh();
  }

  Future<void> closeTab(EditorController tab) async {
    if (activeTab == tab) {
      final saved = await tab.flush();
      if (!saved) throw MeowoException('save_failed', 'Unable to save the current document.');
    }
    final index = _tabs.indexOf(tab);
    if (index < 0) return;
    _tabs.removeAt(index);
    if (activeTab == tab) {
      activeTab = _tabs.isEmpty
          ? null
          : _tabs[(index - 1).clamp(0, _tabs.length - 1).toInt()];
    }
    tab.dispose();
    _notify();
    await refresh();
  }

  Future<void> _flushAndDropTabs(Iterable<String> ids, {required bool dispose}) async {
    final idSet = ids.toSet();
    final matching = _tabs.where((tab) => idSet.contains(tab.documentId)).toList();
    for (final tab in matching) {
      final saved = await tab.flush();
      if (!saved) {
        throw MeowoException('save_failed', 'Unable to save the document before removing it.');
      }
    }
    if (dispose) {
      for (final tab in matching) {
        _tabs.remove(tab);
        tab.dispose();
      }
      if (activeTab != null && !_tabs.contains(activeTab)) {
        activeTab = _tabs.isEmpty ? null : _tabs.last;
      }
    }
  }

  Future<void> renameDocument(String id, String title) async {
    final result = repository.renameDocument(id, title);
    final tab = _tabs.where((t) => t.documentId == id).firstOrNull;
    tab?.applyExternalMeta(title: result.title, updatedAt: result.updatedAt);
    await refresh();
  }

  Future<void> toggleFavorite(String id) async {
    repository.toggleFavorite(id);
    await refresh();
  }

  Future<void> deleteDocument(String id) async {
    await _flushAndDropTabs([id], dispose: false);
    repository.deleteDocument(id);
    await _flushAndDropTabs([id], dispose: true);
    await refresh();
  }

  Future<void> restoreDocument(String id) async {
    repository.restoreDocument(id);
    await refresh();
  }

  Future<void> purgeDocument(String id) async {
    await _flushAndDropTabs([id], dispose: false);
    repository.purgeDocument(id);
    await _flushAndDropTabs([id], dispose: true);
    await refresh();
  }

  Future<void> createFolder(String name, {String? parentId}) async {
    repository.createFolder(name, parentId: parentId);
    await refresh();
  }

  Future<void> renameFolder(String id, String name) async {
    repository.renameFolder(id, name);
    await refresh();
  }

  Future<void> deleteFolder(String id) async {
    repository.deleteFolder(id);
    if (selectedFolderId == id) selectedFolderId = null;
    await refresh();
  }

  Future<void> moveDocument(String id, String? folderId) async {
    repository.moveDocument(id, folderId);
    await refresh();
  }

  Future<void> bulkFavorite(Iterable<String> ids, bool favorite) async {
    repository.bulkDocumentAction(ids, favorite ? 'favorite' : 'unfavorite');
    await refresh();
  }

  Future<void> bulkTrash(Iterable<String> ids) async {
    final list = ids.toList();
    await _flushAndDropTabs(list, dispose: false);
    repository.bulkDocumentAction(list, 'trash');
    await _flushAndDropTabs(list, dispose: true);
    await refresh();
  }

  Future<void> bulkRestore(Iterable<String> ids) async {
    repository.bulkDocumentAction(ids, 'restore');
    await refresh();
  }

  Future<void> bulkMove(Iterable<String> ids, String? folderId) async {
    repository.bulkDocumentAction(ids, 'move', folderId: folderId ?? '');
    await refresh();
  }

  Future<void> bulkPurge(Iterable<String> ids) async {
    final list = ids.toList();
    await _flushAndDropTabs(list, dispose: false);
    repository.bulkPurgeDocuments(list);
    await _flushAndDropTabs(list, dispose: true);
    await refresh();
  }

  Future<void> emptyTrash() async {
    final ids = repository.emptyTrash();
    await _flushAndDropTabs(ids, dispose: true);
    await refresh();
  }

  Future<ExportDocumentResult> exportDocument(
    String id,
    String targetPath, {
    bool overwrite = false,
  }) {
    return repository.exportDocument(id, targetPath, overwrite: overwrite);
  }

  Future<ProbeInfo> probeBook(String path, {String password = ''}) =>
      repository.probeBook(path, password: password);

  /// Imports a book or Markdown file in a worker isolate while polling the
  /// progress file written by the native core.
  Future<ImportResult> importFile({
    required ImportKind kind,
    required String path,
    String password = '',
  }) async {
    if (readOnly) {
      throw MeowoException('workspace_read_only', 'The library is open read-only.');
    }
    if (importing) {
      throw MeowoException('import_in_progress', 'Another import is already running.');
    }
    importing = true;
    importKind = kind;
    importPhase = 'reading';
    importProgress = null;
    importCompleted = 0;
    importTotal = 0;
    error = null;
    final generation = ++_importGeneration;
    _notify();

    final progressDir = Directory('$libraryRoot${Platform.pathSeparator}.import');
    final progressPath =
        '${progressDir.path}${Platform.pathSeparator}progress-${DateTime.now().microsecondsSinceEpoch}.json';
    try {
      await progressDir.create(recursive: true);
    } catch (_) {
      // The core also tries to create the directory; progress is best effort.
    }
    _importPollTimer?.cancel();
    _importPollTimer = Timer.periodic(const Duration(milliseconds: 180), (_) async {
      if (_disposed || generation != _importGeneration) return;
      try {
        final file = File(progressPath);
        if (!await file.exists()) return;
        if (_disposed || generation != _importGeneration) return;
        final text = await file.readAsString();
        if (text.isEmpty || _disposed || generation != _importGeneration) return;
        final data = jsonDecode(text);
        if (data is! Map) return;
        if (_disposed || generation != _importGeneration) return;
        final total = (data['total'] as num?)?.toInt() ?? 0;
        final completed = (data['completed'] as num?)?.toInt() ?? 0;
        importTotal = total;
        importCompleted = completed;
        importPhase = data['phase'] as String? ?? 'rendering';
        importProgress = total > 0 ? (completed / total).clamp(0.0, 1.0) : null;
        _notify();
      } catch (_) {
        // Writers replace the progress file atomically; ignore partial reads.
      }
    });
    try {
      final ImportResult result;
      if (kind == ImportKind.markdown) {
        result = await repository.importMarkdown(path, progressPath: progressPath);
      } else {
        result = await repository.importBook(
          path,
          password: password,
          progressPath: progressPath,
        );
      }
      await refresh();
      await openDocument(result.id);
      return result;
    } finally {
      _importGeneration++;
      _importPollTimer?.cancel();
      _importPollTimer = null;
      try {
        await File(progressPath).delete();
      } catch (_) {}
      importing = false;
      importKind = null;
      importPhase = 'reading';
      importProgress = null;
      importCompleted = 0;
      importTotal = 0;
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _importGeneration++;
    _importPollTimer?.cancel();
    for (final tab in _tabs) {
      // Best-effort synchronous flush of any debounced edit before teardown.
      unawaited(tab.flush());
      tab.dispose();
    }
    _tabs.clear();
    super.dispose();
  }
}
