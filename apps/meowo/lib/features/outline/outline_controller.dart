import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import '../../core/models.dart';
import '../../data/repository.dart';
import '../editor/editor_controller.dart';
import '../todo/embedded_task_harvester.dart' show toggleVerifiedMarkdownTaskAt;
import 'outline_block_model.dart';
import 'outline_markdown_codec.dart';
import 'outline_markdown_utils.dart';
import 'outline_templates.dart';

part 'outline_controller_editing.dart';

/// Represents a live `/` slash command trigger detected in an active block.
class OutlineSlashTrigger {
  const OutlineSlashTrigger({
    required this.blockIndex,
    required this.query,
    required this.slashStartOffset,
    required this.cursorOffset,
  });

  final int blockIndex;
  final String query;
  final int slashStartOffset;
  final int cursorOffset;
}

/// Represents a live `[[` wiki-link trigger detected in an active block.
class OutlineWikiTrigger {
  const OutlineWikiTrigger({
    required this.blockIndex,
    required this.query,
    required this.triggerStartOffset,
    required this.cursorOffset,
  });

  final int blockIndex;
  final String query;
  final int triggerStartOffset;
  final int cursorOffset;
}

class _OutlineHistoryEntry {
  _OutlineHistoryEntry({
    required this.blocks,
    required this.title,
    required this.timestamp,
    this.coalesceKey,
    this.focusedBlockId,
  });

  final List<OutlineBlock> blocks;
  final String title;
  final int timestamp;
  final String? coalesceKey;
  final String? focusedBlockId;
}

/// Find-and-replace hit inside the active Outline page.
enum OutlineFindField { text, secondaryText, metaName, tableCell }

class OutlineFindMatch {
  const OutlineFindMatch({
    required this.blockIndex,
    required this.start,
    required this.end,
    this.field = OutlineFindField.text,
    this.tableRow = -1,
    this.tableColumn = -1,
  });

  final int blockIndex;
  final int start;
  final int end;
  final OutlineFindField field;
  final int tableRow;
  final int tableColumn;
}

/// Manages one Outline Wiki Notebook (`DocumentKind.outline`):
/// - Nested page tree (active, pinned, templates, archived, trashed)
/// - Block-based Markdown buffer with undo/redo & real-time input rules
/// - Debounced autosave (650 ms, max 3 s) with strict failure retention
/// - `/` slash commands, `[[` wiki-links, in-page Find & Replace
/// - Streaming local blob asset staging (`FileImage` path cache, zero base64)
class OutlineController extends ChangeNotifier {
  OutlineController({
    required this.repository,
    required this.meta,
    required this.readOnly,
    this.onDocumentChanged,
  }) {
    _loadViewPrefs();
  }

  final MeowoRepository repository;
  DocumentMeta meta;
  final bool readOnly;
  final void Function(DocumentMeta meta)? onDocumentChanged;

  String get documentId => meta.id;

  bool _disposed = false;
  bool get isDisposed => _disposed;

  bool _loading = true;
  bool get loading => _loading;

  String? _loadError;
  String? get loadError => _loadError;

  // Granular notifiers so typing never forces sidebar/TOC/backlinks rebuilds.
  final ValueNotifier<int> treeNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> headingsNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> backlinksNotifier = ValueNotifier<int>(0);
  final ValueNotifier<int> wordCountNotifier = ValueNotifier<int>(0);
  Timer? _wordCountTimer;
  Timer? _treeTimer;

  // Cached tree-derived lists (invalidated on _allPages / activePage change).
  List<OutlinePageSummary> _allPages = const [];
  List<OutlinePageSummary> get allPages => _allPages;
  List<OutlinePageSummary>? _cachedActivePages;
  List<OutlineTreeNode>? _cachedActiveTree;
  List<OutlinePageSummary>? _cachedPinnedPages;
  List<OutlinePageSummary>? _cachedTemplatePages;
  List<OutlinePageSummary>? _cachedArchivedPages;
  List<OutlinePageSummary>? _cachedTrashedPages;
  List<OutlinePageSummary>? _cachedBreadcrumbs;
  String? _cachedBreadcrumbsPageId;

  // Cached block-derived lists (invalidated on _blocks change).
  List<OutlineHeadingAnchor>? _cachedHeadings;
  List<int>? _cachedOrderedListNumbers;
  int? _cachedWordCount;

  void _invalidateTreeCaches() {
    _cachedActivePages = null;
    _cachedActiveTree = null;
    _cachedPinnedPages = null;
    _cachedTemplatePages = null;
    _cachedArchivedPages = null;
    _cachedTrashedPages = null;
    _cachedBreadcrumbs = null;
    _cachedBreadcrumbsPageId = null;
  }

  void _invalidateBlockCaches() {
    _cachedHeadings = null;
    _cachedOrderedListNumbers = null;
    _cachedWordCount = null;
  }

  /// Invalidates block-derived caches after a content mutation and schedules
  /// a throttled word-count refresh.
  void _onBlockContentChanged({bool headings = true}) {
    _invalidateBlockCaches();
    if (headings) _bumpHeadings();
    _slashTrigger = null;
    _wikiTrigger = null;
    if (_findOpen) _recomputeFindMatches();
    _scheduleWordCountBump();
  }

  bool get isEmptyPage =>
      _blocks.isEmpty ||
      (_blocks.length == 1 &&
          _blocks.first.kind == OutlineBlockKind.paragraph &&
          _blocks.first.text.trim().isEmpty);

  void _bumpTree() {
    _invalidateTreeCaches();
    if (!_disposed) treeNotifier.value++;
  }

  void _bumpHeadings() {
    _cachedHeadings = null;
    if (!_disposed) headingsNotifier.value++;
  }

  void _bumpBacklinks() {
    if (!_disposed) backlinksNotifier.value++;
  }

  void _scheduleTreeBump() {
    if (_disposed) return;
    _invalidateTreeCaches();
    _treeTimer?.cancel();
    _treeTimer = Timer(const Duration(milliseconds: 250), () {
      _treeTimer = null;
      if (!_disposed) treeNotifier.value++;
    });
  }

  void _clearActivePageState() {
    _activePage = null;
    _title = '';
    _blocks = [OutlineBlock(kind: OutlineBlockKind.paragraph)];
    _undoStack.clear();
    _redoStack.clear();
    _findMatches = const [];
    _findActiveIndex = 0;
    _backlinks = DocumentBacklinks.empty;
    _focusedBlockId = null;
    _pendingFocusOffset = -1;
    _slashTrigger = null;
    _wikiTrigger = null;
    _bufferVersion++;
    _invalidateBlockCaches();
    _bumpHeadings();
    _bumpBacklinks();
  }

  void _scheduleWordCountBump() {
    if (_disposed) return;
    _wordCountTimer?.cancel();
    _wordCountTimer = Timer(const Duration(milliseconds: 250), () {
      if (!_disposed) wordCountNotifier.value++;
    });
  }

  List<OutlinePageSummary> get activePages => _cachedActivePages ??=
      _allPages.where((p) => p.isActive).toList(growable: false);

  List<OutlineTreeNode> get activeTree =>
      _cachedActiveTree ??= buildOutlineTree(activePages);

  List<OutlinePageSummary> get pinnedPages => _cachedPinnedPages ??=
      activePages.where((p) => p.pinned).toList(growable: false);

  List<OutlinePageSummary> get templatePages => _cachedTemplatePages ??=
      _allPages
          .where((p) => p.isTemplate && !p.isTrashed)
          .toList(growable: false);

  List<OutlinePageSummary> get archivedPages => _cachedArchivedPages ??=
      _allPages
          .where((p) => p.isArchived && !p.isTrashed && !p.isTemplate)
          .toList(growable: false);

  List<OutlinePageSummary> get trashedPages => _cachedTrashedPages ??=
      _allPages.where((p) => p.isTrashed).toList(growable: false);

  OutlinePage? _activePage;
  OutlinePage? get activePage => _activePage;

  String _title = '';
  String get title => _title;

  List<OutlineBlock> _blocks = [OutlineBlock(kind: OutlineBlockKind.paragraph)];
  List<OutlineBlock> get blocks => List.unmodifiable(_blocks);

  List<OutlineHeadingAnchor> get headings =>
      _cachedHeadings ??= extractOutlineHeadings(_blocks);

  List<int> get orderedListNumbers =>
      _cachedOrderedListNumbers ??= computeOrderedListNumbers(_blocks);

  int get wordCount => _cachedWordCount ??= countOutlineWords(_blocks);

  List<OutlinePageSummary> get breadcrumbs {
    final activeId = _activePage?.id;
    if (activeId == null) return const [];
    if (_cachedBreadcrumbs != null && _cachedBreadcrumbsPageId == activeId) {
      return _cachedBreadcrumbs!;
    }
    _cachedBreadcrumbsPageId = activeId;
    return _cachedBreadcrumbs = outlineAncestors(_allPages, activeId);
  }

  List<OutlinePageSummary> childPagesOf(String parentId) =>
      activePages.where((p) => p.parentId == parentId).toList(growable: false);

  // Active editing / focus state
  String? _focusedBlockId;
  String? get focusedBlockId => _focusedBlockId;
  int _focusRequestSeq = 0;
  int get focusRequestSeq => _focusRequestSeq;
  int _pendingFocusOffset = -1;
  int consumePendingFocusOffset() {
    final v = _pendingFocusOffset;
    _pendingFocusOffset = -1;
    return v;
  }

  /// Monotonically bumped when controller replaces block texts externally
  /// (undo/redo/replaceAll/page switch/input rule), so focused TextFields sync.
  int _bufferVersion = 0;
  int get bufferVersion => _bufferVersion;

  // Save state (strict failure retention)
  SaveStatus _saveStatus = SaveStatus.saved;
  SaveStatus get saveStatus => _saveStatus;
  String? _saveError;
  String? get saveError => _saveError;
  bool _dirty = false;
  bool get hasUnsavedChanges => _dirty;
  int _dirtyVersion = 0;
  int _flushSyncGeneration = 0;
  Future<bool>? _flushInflight;
  Timer? _debounceTimer;
  Timer? _maxWaitTimer;
  String? _dirtyPageId;

  // Undo / redo stacks
  final List<_OutlineHistoryEntry> _undoStack = [];
  final List<_OutlineHistoryEntry> _redoStack = [];
  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;

  // Overlays: slash commands & wiki-links
  OutlineSlashTrigger? _slashTrigger;
  OutlineSlashTrigger? get slashTrigger => _slashTrigger;

  OutlineWikiTrigger? _wikiTrigger;
  OutlineWikiTrigger? get wikiTrigger => _wikiTrigger;

  // Find & Replace
  bool _findOpen = false;
  bool get findOpen => _findOpen;
  String _findQuery = '';
  String get findQuery => _findQuery;
  List<OutlineFindMatch> _findMatches = const [];
  List<OutlineFindMatch> get findMatches => _findMatches;
  int _findActiveIndex = 0;
  int get findActiveIndex => _findActiveIndex;

  // View preferences
  bool _readMode = false;
  bool get readMode => _readMode;
  bool _fullWidth = false;
  bool get fullWidth => _fullWidth;

  // Sidebar search
  String _sidebarSearchQuery = '';
  String get sidebarSearchQuery => _sidebarSearchQuery;
  List<OutlineSearchHit> _sidebarSearchHits = const [];
  List<OutlineSearchHit> get sidebarSearchHits => _sidebarSearchHits;
  int _sidebarSearchGen = 0;

  // Backlinks cache for active page
  DocumentBacklinks _backlinks = DocumentBacklinks.empty;
  DocumentBacklinks get backlinks => _backlinks;
  int _backlinksGen = 0;

  // Monotonic generation counter to serialize initialize()/selectPage() loads.
  int _loadGen = 0;

  // Local blob extracted file path cache (streaming, zero base64)
  final Map<String, String> _blobFileCache = {};
  final Map<String, Future<String?>> _blobFileInflight = {};
  final Set<String> _blobFileFailed = {};
  // Only temp files we extracted under meowo-outline-blobs may be deleted.
  final Set<String> _ownedBlobShas = {};

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  void _loadViewPrefs() {
    try {
      _readMode = repository.getSetting('outline.readMode') == '1';
      _fullWidth = repository.getSetting('outline.fullWidth') == '1';
    } catch (_) {}
  }

  void setReadMode(bool value) {
    if (_readMode == value) return;
    _readMode = value;
    if (value) {
      _focusedBlockId = null;
      _slashTrigger = null;
      _wikiTrigger = null;
    }
    if (!readOnly) {
      try {
        repository.setSetting('outline.readMode', value ? '1' : '0');
      } catch (_) {}
    }
    _notify();
  }

  void setFullWidth(bool value) {
    if (_fullWidth == value) return;
    _fullWidth = value;
    if (!readOnly) {
      try {
        repository.setSetting('outline.fullWidth', value ? '1' : '0');
      } catch (_) {}
    }
    _notify();
  }

  void applyExternalMeta({String? title, int? updatedAt}) {
    meta = DocumentMeta(
      id: meta.id,
      title: title ?? meta.title,
      kind: meta.kind,
      createdAt: meta.createdAt,
      updatedAt: updatedAt ?? meta.updatedAt,
      paper: meta.paper,
      brushes: meta.brushes,
      book: meta.book,
    );
    _notify();
  }

  Future<void> initialize({String? initialPageId}) async {
    final gen = ++_loadGen;
    _loading = true;
    _loadError = null;
    _notify();
    try {
      await _reloadPageList();
      if (_disposed || gen != _loadGen) return;
      OutlinePageSummary? target;
      if (initialPageId != null && initialPageId.isNotEmpty) {
        for (final p in _allPages) {
          if (p.id == initialPageId) {
            target = p;
            break;
          }
        }
      }
      target ??= pinnedPages.isNotEmpty
          ? pinnedPages.first
          : (activePages.isNotEmpty ? activePages.first : null);
      if (target != null) {
        await _openPageInternal(target.id, expectedGen: gen);
      } else if (!readOnly) {
        final created = repository.createOutlinePage(
          documentId,
          title: meta.title,
        );
        await _reloadPageList();
        if (_disposed || gen != _loadGen) return;
        _applyLoadedPage(created);
      }
    } catch (e) {
      if (gen == _loadGen && !_disposed) {
        _loadError = e.toString();
      }
    } finally {
      if (gen == _loadGen && !_disposed) {
        _loading = false;
        _notify();
      }
    }
  }

  Future<void> _reloadPageList() async {
    final list = await repository.listOutlinePagesAsync(
      documentId,
      includeArchived: true,
      includeTemplates: true,
      includeTrashed: true,
    );
    if (_disposed) return;
    _allPages = list;
    _bumpTree();
  }

  Future<bool> _openPageInternal(String pageId, {int? expectedGen}) async {
    final gen = expectedGen ?? ++_loadGen;
    final page = await repository.getOutlinePageAsync(documentId, pageId);
    if (_disposed || gen != _loadGen) return false;
    if (_dirty) {
      final flushed = await flush();
      if (!flushed || _disposed || gen != _loadGen) return false;
    }
    _applyLoadedPage(page);
    unawaited(refreshBacklinks());
    return true;
  }

  void _applyLoadedPage(OutlinePage page) {
    if (_disposed) return;
    _cancelTimers();
    _loading = false;
    _loadError = null;
    _activePage = page;
    _title = page.title;
    _blocks = parseOutlineMarkdown(page.contentMarkdown);
    _focusedBlockId = null;
    _slashTrigger = null;
    _wikiTrigger = null;
    _undoStack.clear();
    _redoStack.clear();
    _dirty = false;
    _dirtyPageId = null;
    _saveStatus = SaveStatus.saved;
    _saveError = null;
    _bufferVersion++;
    _invalidateBlockCaches();
    _bumpTree();
    _bumpHeadings();
    wordCountNotifier.value++;
    if (_findOpen) _recomputeFindMatches();
    _backlinks = DocumentBacklinks.empty;
    ++_backlinksGen;
    _bumpBacklinks();
  }

  /// Switches to [pageId]. Flushes pending changes first; aborts on save error
  /// so edits are never silently dropped.
  Future<bool> selectPage(String pageId) async {
    if (_activePage?.id == pageId && !_loading) return true;
    if (_dirty || _flushInflight != null) {
      final ok = await flush();
      if (!ok) return false;
    }
    try {
      if (_allPages.isEmpty) {
        await _reloadPageList();
        if (_disposed) return false;
      }
      final ok = await _openPageInternal(pageId);
      if (!_disposed && ok) _notify();
      return ok;
    } catch (e) {
      if (!_disposed) {
        _loadError = e.toString();
        _notify();
      }
      return false;
    }
  }

  /// Best-effort reload of page tree and active page after external disk edits
  /// (e.g. wikilink rewrite on rename). No-op when dirty edits are pending.
  Future<void> reloadActivePageFromDisk() async {
    final page = _activePage;
    if (_disposed || _dirty || _flushInflight != null || page == null) return;
    final gen = ++_loadGen;
    try {
      await _reloadPageList();
      if (_disposed || _dirty || gen != _loadGen) return;
      final fresh = await repository.getOutlinePageAsync(documentId, page.id);
      if (_disposed || _dirty || gen != _loadGen) return;
      _applyLoadedPage(fresh);
      unawaited(refreshBacklinks());
      _notify();
    } catch (_) {
      // Best-effort refresh; keep existing in-memory page on failure.
    }
  }

  Future<void> refreshBacklinks() async {
    final page = _activePage;
    if (page == null) return;
    final gen = ++_backlinksGen;
    try {
      final result = await repository.listDocumentBacklinksAsync(
        documentId,
        pageTitle: page.title.isEmpty ? meta.title : page.title,
        excludeOutlinePageId: page.id,
      );
      if (_disposed || gen != _backlinksGen) return;
      _backlinks = result;
      _bumpBacklinks();
      _notify();
    } catch (_) {}
  }

  Future<void> setSidebarSearchQuery(String raw) async {
    _sidebarSearchQuery = raw;
    final q = raw.trim();
    final gen = ++_sidebarSearchGen;
    if (q.isEmpty) {
      _sidebarSearchHits = const [];
      _bumpTree();
      _notify();
      return;
    }
    _bumpTree();
    _notify();
    try {
      final hits = await repository.searchOutlinePagesAsync(documentId, q);
      if (_disposed || gen != _sidebarSearchGen) return;
      _sidebarSearchHits = hits;
      _bumpTree();
      _notify();
    } catch (_) {}
  }

  // ---------------------------------------------------------------------------
  // Page Tree CRUD
  // ---------------------------------------------------------------------------

  Future<OutlinePage?> createPage({
    String? parentId,
    String title = '',
    String icon = '',
    String contentMarkdown = '',
    bool isTemplate = false,
    bool openAfter = true,
  }) async {
    if (readOnly) return null;
    if ((_dirty || _flushInflight != null) && openAfter) {
      final ok = await flush();
      if (!ok) return null;
    }
    final created = repository.createOutlinePage(
      documentId,
      parentId: parentId,
      title: title,
      icon: icon,
      contentMarkdown: contentMarkdown,
      isTemplate: isTemplate,
    );
    await _reloadPageList();
    if (_disposed) return null;
    if (openAfter) {
      _applyLoadedPage(created);
      if (_blocks.isNotEmpty) _focusedBlockId = _blocks.first.id;
      unawaited(refreshBacklinks());
    }
    _notify();
    return created;
  }

  Future<OutlinePage?> createPageFromTemplate(
    OutlineStarterTemplate tpl, {
    required bool zh,
    String? parentId,
  }) => createPage(
    parentId: parentId,
    title: tpl.titleFor(zh),
    icon: tpl.icon,
    contentMarkdown: tpl.markdownFor(zh),
    openAfter: true,
  );

  /// Applies [tpl] directly into the active (empty) page instead of creating
  /// an orphan sibling page.
  Future<void> applyTemplateToActivePage(
    OutlineStarterTemplate tpl, {
    required bool zh,
  }) async {
    if (readOnly || _activePage == null) return;
    _pushUndo(null);
    _title = tpl.titleFor(zh);
    _blocks = parseOutlineMarkdown(tpl.markdownFor(zh));
    _activePage = _activePage!.copyWith(
      summary: _activePage!.summary.copyWith(
        title: _title,
        icon: tpl.icon,
      ),
    );
    _bufferVersion++;
    _onBlockContentChanged();
    _markDirty();
    _notify();
    await setPageIcon(_activePage!.id, tpl.icon);
    await flush();
  }

  Future<OutlinePage?> instantiatePageTemplate(
    String templatePageId, {
    String? parentId,
  }) async {
    if (readOnly) return null;
    final tpl = await repository.getOutlinePageAsync(documentId, templatePageId);
    return createPage(
      parentId: parentId,
      title: tpl.title,
      icon: tpl.icon,
      contentMarkdown: tpl.contentMarkdown,
      openAfter: true,
    );
  }

  Future<bool> saveActivePageAsTemplate() async {
    if (readOnly || _activePage == null) return false;
    if (_dirty && !await flush()) return false;
    repository.createOutlinePage(
      documentId,
      title: _title.isEmpty ? 'Template' : _title,
      icon: _activePage!.icon,
      coverJson: _activePage!.summary.coverJson,
      contentMarkdown: serializeOutlineBlocks(_blocks),
      isTemplate: true,
    );
    await _reloadPageList();
    _notify();
    return true;
  }

  /// Safely toggles a Markdown task checkbox inside [pageId], keeping the
  /// live in-memory buffer and SQLite synchronized.
  Future<bool> toggleTaskByIndex({
    required String pageId,
    required int taskIndex,
    required bool expectedCompleted,
    required String expectedText,
  }) async {
    if (readOnly) return false;
    if (_activePage?.id == pageId) {
      final serialized = serializeOutlineBlocks(_blocks);
      final nextMd = toggleVerifiedMarkdownTaskAt(
        serialized,
        taskIndex,
        expectedCompleted: expectedCompleted,
        expectedText: expectedText,
      );
      if (nextMd == null) return false;
      _pushUndo(null);
      _blocks = parseOutlineMarkdown(nextMd);
      _focusedBlockId = null;
      _slashTrigger = null;
      _wikiTrigger = null;
      _bufferVersion++;
      _onBlockContentChanged();
      _markDirty();
      _notify();
      return flush();
    }
    final page = repository.getOutlinePage(documentId, pageId);
    final nextMd = toggleVerifiedMarkdownTaskAt(
      page.contentMarkdown,
      taskIndex,
      expectedCompleted: expectedCompleted,
      expectedText: expectedText,
    );
    if (nextMd == null) return false;
    repository.updateOutlinePage(
      documentId,
      pageId,
      contentMarkdown: nextMd,
    );
    return true;
  }

  Future<void> setPageIcon(String pageId, String icon) async {
    if (readOnly) return;
    repository.updateOutlinePage(documentId, pageId, icon: icon);
    if (_activePage?.id == pageId) {
      _activePage = _activePage!.copyWith(
        summary: _activePage!.summary.copyWith(icon: icon),
      );
    }
    await _reloadPageList();
    _notify();
  }

  Future<void> setPageCover(String pageId, OutlineCover cover) async {
    if (readOnly) return;
    final encoded = cover.toJsonString();
    repository.updateOutlinePage(
      documentId,
      pageId,
      coverJson: encoded,
      clearCover: encoded == null,
    );
    if (_activePage?.id == pageId) {
      _activePage = _activePage!.copyWith(
        summary: _activePage!.summary.copyWith(coverJson: encoded),
      );
    }
    await _reloadPageList();
    _notify();
  }

  Future<void> togglePinPage(String pageId) async {
    if (readOnly) return;
    OutlinePageSummary? target;
    for (final p in _allPages) {
      if (p.id == pageId) target = p;
    }
    if (target == null) return;
    final next = !target.pinned;
    repository.updateOutlinePage(documentId, pageId, pinned: next);
    if (_activePage?.id == pageId) {
      _activePage = _activePage!.copyWith(
        summary: _activePage!.summary.copyWith(pinned: next),
      );
    }
    await _reloadPageList();
    _notify();
  }

  Future<void> renamePage(String pageId, String newTitle) async {
    if (readOnly) return;
    repository.updateOutlinePage(documentId, pageId, title: newTitle);
    if (_activePage?.id == pageId) {
      _title = newTitle;
      _activePage = _activePage!.copyWith(
        summary: _activePage!.summary.copyWith(title: newTitle),
      );
      _bufferVersion++;
    }
    await _reloadPageList();
    _notify();
  }

  Future<bool> movePage(
    String pageId, {
    String? newParentId,
    String? beforePageId,
    String? afterPageId,
  }) async {
    if (readOnly) return false;
    try {
      final moved = repository.moveOutlinePage(
        documentId,
        pageId,
        newParentId: newParentId,
        beforePageId: beforePageId,
        afterPageId: afterPageId,
      );
      if (_activePage?.id == pageId) {
        _activePage = _activePage!.copyWith(
          summary: _activePage!.summary.copyWith(
            parentId: moved.parentId,
            sortKey: moved.sortKey,
            updatedAt: moved.updatedAt,
          ),
        );
      }
      await _reloadPageList();
      _notify();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<OutlinePage?> duplicatePage(
    String pageId, {
    bool includeChildren = true,
  }) async {
    if (readOnly) return null;
    if (_dirty && _activePage?.id == pageId && !await flush()) return null;
    final copy = await repository.duplicateOutlinePageAsync(
      documentId,
      pageId,
      includeChildren: includeChildren,
    );
    await _reloadPageList();
    _notify();
    return copy;
  }

  bool _isSameOrDescendant(String? candidateId, String ancestorId) {
    if (candidateId == null || candidateId.isEmpty) return false;
    if (candidateId == ancestorId) return true;
    for (final a in outlineAncestors(_allPages, candidateId)) {
      if (a.id == ancestorId) return true;
    }
    return false;
  }

  Future<void> archivePage(String pageId, {required bool archived}) async {
    if (readOnly) return;
    if ((_dirty || _flushInflight != null) &&
        (_dirtyPageId ?? _activePage?.id) == pageId &&
        !await flush()) {
      return;
    }
    if (_disposed) return;
    repository.archiveOutlinePage(documentId, pageId, archived: archived);
    await _reloadPageList();
    if (_disposed) return;
    final activeId = _activePage?.id;
    if (archived && activeId != null && _isSameOrDescendant(activeId, pageId)) {
      if (activePages.isNotEmpty) {
        await _openPageInternal(activePages.first.id);
      } else {
        _clearActivePageState();
      }
    }
    _notify();
  }

  Future<void> trashPage(String pageId) async {
    if (readOnly) return;
    if ((_dirty || _flushInflight != null) &&
        _isSameOrDescendant(_dirtyPageId ?? _activePage?.id, pageId)) {
      final flushed = await flush();
      if (!flushed) {
        _notify();
        return;
      }
    }
    if (_disposed) return;
    repository.trashOutlinePage(documentId, pageId);
    await _reloadPageList();
    if (_disposed) return;
    final activeId = _activePage?.id;
    if (activeId != null &&
        (_isSameOrDescendant(activeId, pageId) ||
            !_allPages.any((p) => p.id == activeId && !p.isTrashed))) {
      if (activePages.isNotEmpty) {
        await _openPageInternal(activePages.first.id);
      } else {
        _clearActivePageState();
      }
    }
    _notify();
  }

  Future<void> restorePage(String pageId) async {
    if (readOnly) return;
    repository.restoreOutlinePage(documentId, pageId);
    await _reloadPageList();
    if (_disposed) return;
    _notify();
  }

  Future<void> purgePage(String pageId) async {
    if (readOnly) return;
    if ((_dirty || _flushInflight != null) &&
        _isSameOrDescendant(_dirtyPageId ?? _activePage?.id, pageId)) {
      final flushed = await flush();
      if (!flushed) {
        _notify();
        return;
      }
    }
    if (_disposed) return;
    await repository.purgeOutlinePageAsync(documentId, pageId);
    if (_disposed) return;
    await _reloadPageList();
    if (_disposed) return;
    final activeId = _activePage?.id;
    if (activeId != null &&
        (_isSameOrDescendant(activeId, pageId) ||
            !_allPages.any((p) => p.id == activeId))) {
      if (activePages.isNotEmpty) {
        await _openPageInternal(activePages.first.id);
      } else {
        _clearActivePageState();
      }
    }
    _notify();
  }

  // ---------------------------------------------------------------------------
  // Streaming Asset Blob File Path Cache (zero base64, zero build() disk stat)
  // ---------------------------------------------------------------------------

  String? cachedBlobFilePath(String sha256) => _blobFileCache[sha256];

  bool isBlobFileFailed(String sha256) =>
      _blobFileFailed.contains(sha256) && !_blobFileCache.containsKey(sha256);

  bool isOwnedBlobFile(String sha256) => _ownedBlobShas.contains(sha256);

  void evictCachedBlob(String sha256, {bool markFailed = false}) {
    final cached = _blobFileCache.remove(sha256);
    final owned = _ownedBlobShas.remove(sha256);
    if (markFailed) {
      _blobFileFailed.add(sha256);
    } else {
      _blobFileFailed.remove(sha256);
    }
    if (cached != null && owned) {
      try {
        final file = File(cached);
        if (file.existsSync()) file.deleteSync();
      } catch (_) {}
    }
  }

  static String _extForBlob({String? fileName, String? mime}) {
    if (fileName != null && fileName.contains('.')) {
      final raw = fileName.split('.').last.toLowerCase();
      if (raw.isNotEmpty && raw.length <= 8 && RegExp(r'^[a-z0-9]+$').hasMatch(raw)) {
        return '.$raw';
      }
    }
    return switch (mime?.toLowerCase()) {
      'image/png' => '.png',
      'image/jpeg' || 'image/jpg' => '.jpg',
      'image/webp' => '.webp',
      'image/gif' => '.gif',
      'image/svg+xml' => '.svg',
      'application/pdf' => '.pdf',
      'audio/mp4' || 'audio/m4a' => '.m4a',
      'audio/mpeg' => '.mp3',
      'text/plain' => '.txt',
      'text/markdown' => '.md',
      _ => '.bin',
    };
  }

  Future<String?> resolveBlobFilePath(
    String sha256, {
    String? mime,
    String? fileName,
    bool forceRetry = false,
  }) {
    final existing = _blobFileCache[sha256];
    if (existing != null && !forceRetry) return Future.value(existing);
    if (!forceRetry && _blobFileFailed.contains(sha256)) {
      return Future.value(null);
    }
    final inflight = _blobFileInflight[sha256];
    if (inflight != null) return inflight;
    final ext = _extForBlob(fileName: fileName, mime: mime);
    final future = () async {
      String? outPath;
      try {
        final dir = await getTemporaryDirectory();
        if (_disposed) return null;
        final outDir = Directory('${dir.path}/meowo-outline-blobs');
        if (!outDir.existsSync()) outDir.createSync(recursive: true);
        outPath = '${outDir.path}/$sha256$ext';
        if (!File(outPath).existsSync()) {
          await repository.extractAssetAsync(documentId, sha256, outPath);
        }
        if (_disposed) return null;
        _blobFileFailed.remove(sha256);
        _blobFileCache[sha256] = outPath;
        _ownedBlobShas.add(sha256);
        _notify();
        return outPath;
      } catch (_) {
        if (outPath != null && File(outPath).existsSync() && !_disposed) {
          _blobFileFailed.remove(sha256);
          _blobFileCache[sha256] = outPath;
          _ownedBlobShas.add(sha256);
          _notify();
          return outPath;
        }
        _blobFileFailed.add(sha256);
        _notify();
        return null;
      } finally {
        _blobFileInflight.remove(sha256);
      }
    }();
    _blobFileInflight[sha256] = future;
    return future;
  }

  Future<void> _deleteUploadedAssetBestEffort(String assetId) async {
    try {
      await repository.deleteAssetAsync(documentId, assetId);
    } catch (_) {}
  }

  Future<OutlineBlock?> insertImageFromFile(
    String path, {
    required String name,
    required String mime,
    int? afterIndex,
  }) async {
    final pageId = _activePage?.id;
    if (readOnly || pageId == null) return null;
    final asset = await repository.addAssetFromFile(
      documentId,
      path,
      name: name,
      mime: mime,
      kind: 'image',
    );
    if (_disposed || _activePage?.id != pageId) {
      await _deleteUploadedAssetBestEffort(asset.id);
      return null;
    }
    _blobFileCache[asset.id] = path;
    _ownedBlobShas.remove(asset.id);
    final block = OutlineBlock(
      kind: OutlineBlockKind.image,
      text: '',
      url: 'meowo-blob://${asset.id}',
      metaName: name,
      metaMime: mime,
      metaSize: asset.size,
      imageWidth: ImageWidthPreset.medium,
      imageAlign: 'center',
    );
    _pushUndo('insert-image');
    final idx = afterIndex == null
        ? _blocks.length
        : (afterIndex + 1).clamp(0, _blocks.length);
    _blocks.insert(idx, block);
    _blocks.insert(
      idx + 1,
      OutlineBlock(kind: OutlineBlockKind.paragraph),
    );
    _bufferVersion++;
    _onBlockContentChanged();
    _markDirty();
    _notify();
    return block;
  }

  Future<OutlineBlock?> insertAttachmentFromFile(
    String path, {
    required String name,
    required String mime,
    int? afterIndex,
  }) async {
    final pageId = _activePage?.id;
    if (readOnly || pageId == null) return null;
    final asset = await repository.addAssetFromFile(
      documentId,
      path,
      name: name,
      mime: mime,
      kind: 'attachment',
    );
    if (_disposed || _activePage?.id != pageId) {
      await _deleteUploadedAssetBestEffort(asset.id);
      return null;
    }
    final block = OutlineBlock(
      kind: OutlineBlockKind.attachment,
      url: 'meowo-blob://${asset.id}',
      metaName: name,
      metaMime: mime,
      metaSize: asset.size,
    );
    _pushUndo('insert-attachment');
    final idx = afterIndex == null
        ? _blocks.length
        : (afterIndex + 1).clamp(0, _blocks.length);
    _blocks.insert(idx, block);
    _bufferVersion++;
    _onBlockContentChanged();
    _markDirty();
    _notify();
    return block;
  }

  Future<void> setCoverFromFile(String path, String mime) async {
    final pageId = _activePage?.id;
    if (readOnly || pageId == null) return;
    final asset = await repository.addAssetFromFile(
      documentId,
      path,
      name: 'cover',
      mime: mime,
      kind: 'image',
    );
    if (_disposed || _activePage?.id != pageId) {
      await _deleteUploadedAssetBestEffort(asset.id);
      return;
    }
    _blobFileCache[asset.id] = path;
    _ownedBlobShas.remove(asset.id);
    await setPageCover(
      pageId,
      OutlineCover(type: OutlineCoverType.blob, value: asset.id),
    );
  }

  // ---------------------------------------------------------------------------
  // Debounced Persistence & Strict Save-Failure Protection
  // ---------------------------------------------------------------------------

  void _cancelTimers() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _maxWaitTimer?.cancel();
    _maxWaitTimer = null;
  }

  void _markDirty() {
    if (_disposed || readOnly || _activePage == null) return;
    _dirty = true;
    _dirtyVersion++;
    _dirtyPageId = _activePage!.id;
    if (_saveStatus != SaveStatus.saving) {
      _saveStatus = SaveStatus.saving;
      _saveError = null;
    }
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 650), () {
      unawaited(flush());
    });
    _maxWaitTimer ??= Timer(const Duration(seconds: 3), () {
      _maxWaitTimer = null;
      if (_dirty) unawaited(flush());
    });
  }

  Future<bool> flush() {
    if (_disposed || readOnly) return Future.value(true);
    final existing = _flushInflight;
    if (existing != null) return existing;
    final f = _flushAsyncImpl().whenComplete(() {
      _flushInflight = null;
    });
    _flushInflight = f;
    return f;
  }

  Future<bool> _flushAsyncImpl() async {
    _cancelTimers();
    if (!_dirty) return _saveStatus != SaveStatus.failed;
    final pageId = _dirtyPageId ?? _activePage?.id;
    if (pageId == null) return true;

    try {
      while (true) {
        final syncGeneration = _flushSyncGeneration;
        final savedVersion = _dirtyVersion;
        final titleSnap = _title;
        final mdSnap = serializeOutlineBlocks(_blocks);
        final res = await repository.updateOutlinePageAsync(
          documentId,
          pageId,
          title: titleSnap,
          contentMarkdown: mdSnap,
        );
        if (_disposed) return true;
        if (_activePage?.id != pageId) {
          // Active page changed while this async write was in flight; never
          // re-serialize the newly loaded page back onto the previous pageId.
          return true;
        }
        if (_flushSyncGeneration != syncGeneration) {
          // A synchronous flush persisted newer data while this async write was
          // in flight. Re-persist the latest snapshot so the older write cannot
          // win once it lands.
          continue;
        }
        final stillDirty = _dirtyVersion != savedVersion;
        if (stillDirty) {
          // Loop until every concurrent edit made during the in-flight write
          // is actually persisted, so flush() never resolves true while dirty.
          continue;
        }
        _dirty = false;
        _dirtyPageId = null;
        _saveStatus = SaveStatus.saved;
        _saveError = null;
        if (_activePage?.id == pageId) {
          final nextSummary = _activePage!.summary.copyWith(
            title: titleSnap,
            updatedAt: res.updatedAt,
            wordCount: res.wordCount,
            excerpt: res.excerpt,
          );
          _activePage = _activePage!.copyWith(
            summary: nextSummary,
            contentMarkdown: mdSnap,
          );
          _allPages = [
            for (final p in _allPages)
              if (p.id == pageId) nextSummary else p,
          ];
          _bumpTree();
        }
        meta = DocumentMeta(
          id: meta.id,
          title: meta.title,
          kind: meta.kind,
          createdAt: meta.createdAt,
          updatedAt: res.updatedAt,
          paper: meta.paper,
          brushes: meta.brushes,
          book: meta.book,
        );
        onDocumentChanged?.call(meta);
        _notify();
        return true;
      }
    } catch (e) {
      if (_disposed) return false;
      _saveStatus = SaveStatus.failed;
      _saveError = e.toString();
      _notify();
      return false;
    }
  }

  bool flushSync({bool forDispose = false}) {
    if (_disposed || readOnly) return true;
    _cancelTimers();
    if (!_dirty) return _saveStatus != SaveStatus.failed;
    final pageId = _dirtyPageId ?? _activePage?.id;
    if (pageId == null) return true;

    final titleSnap = _title;
    final mdSnap = serializeOutlineBlocks(_blocks);
    try {
      final res = repository.updateOutlinePage(
        documentId,
        pageId,
        title: titleSnap,
        contentMarkdown: mdSnap,
      );
      _flushSyncGeneration++;
      _dirtyVersion++;
      _dirty = false;
      _dirtyPageId = null;
      _saveStatus = SaveStatus.saved;
      _saveError = null;
      if (!forDispose) {
        if (_activePage?.id == pageId) {
          final nextSummary = _activePage!.summary.copyWith(
            title: titleSnap,
            updatedAt: res.updatedAt,
            wordCount: res.wordCount,
            excerpt: res.excerpt,
          );
          _activePage = _activePage!.copyWith(
            summary: nextSummary,
            contentMarkdown: mdSnap,
          );
          _allPages = [
            for (final p in _allPages)
              if (p.id == pageId) nextSummary else p,
          ];
          _bumpTree();
        }
        meta = DocumentMeta(
          id: meta.id,
          title: meta.title,
          kind: meta.kind,
          createdAt: meta.createdAt,
          updatedAt: res.updatedAt,
          paper: meta.paper,
          brushes: meta.brushes,
          book: meta.book,
        );
        onDocumentChanged?.call(meta);
        _notify();
      }
      return true;
    } catch (e) {
      // STRICT: keep _dirty = true and preserve user edits in memory!
      _saveStatus = SaveStatus.failed;
      _saveError = e.toString();
      if (!forDispose) _notify();
      return false;
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _cancelTimers();
    _wordCountTimer?.cancel();
    _wordCountTimer = null;
    _treeTimer?.cancel();
    _treeTimer = null;
    if (_dirty && !readOnly) {
      flushSync(forDispose: true);
    }
    _disposed = true;
    treeNotifier.dispose();
    headingsNotifier.dispose();
    backlinksNotifier.dispose();
    wordCountNotifier.dispose();
    super.dispose();
  }
}
