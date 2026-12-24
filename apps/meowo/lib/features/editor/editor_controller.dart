import 'dart:async';
import 'dart:collection';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../../core/errors.dart';
import '../../core/ids.dart';
import '../../core/models.dart';
import '../../data/render_worker.dart';
import '../../data/repository.dart';
import '../../data/save_batch.dart';
import '../../platform/export_target.dart';
import '../../platform/open_temp_cleanup.dart';
import '../../ui/theme.dart';
import 'asset_cache.dart';
import 'book_raster.dart';
import 'brush_presets.dart';
import 'brush_state.dart';
import 'document_text_search.dart';
import 'ink_geometry.dart';
import 'markdown_text.dart';
import 'mindmap_tree_logic.dart';
import 'page_render.dart';
import 'page_thumbnail_cache.dart';
import 'reader_page_labels.dart';
import 'reader_text_selection.dart';
import 'reading_pace.dart';
import 'stamp_library.dart';
import 'study_board_logic.dart';
import 'wiki_link_parser.dart';

part 'editor_controller_pages.dart';
part 'editor_controller_scroll.dart';
part 'editor_controller_reader.dart';
part 'editor_controller_tools.dart';
part 'editor_controller_selection.dart';
part 'editor_controller_content.dart';

enum EditorTool { pen, highlighter, eraser, select, textSelect, hand, shape, laser }

enum SaveStatus { saved, saving, failed }

enum EraserMode { pixel, stroke }

class _HistoryEntry {
  _HistoryEntry({required this.label, required this.weight, required this.undo, required this.redo});
  final String label;
  final int weight;
  final VoidCallback undo;
  final VoidCallback redo;
}

class _ReaderTextLoadEntry {
  _ReaderTextLoadEntry({required this.generation, required this.future});

  final int generation;
  final Future<List<PageTextLine>> future;
}

class _ReaderPageLoadTask {
  _ReaderPageLoadTask();

  final Completer<PageModel?> completer = Completer<PageModel?>();
  final List<bool Function()?> waiters = <bool Function()?>[];

  Future<PageModel?> get future => completer.future;

  void complete(PageModel? value) {
    if (!completer.isCompleted) completer.complete(value);
  }

  bool get hasActiveWaiter =>
      waiters.any((waiter) => waiter == null || waiter());
}

/// Per-document editor state: current page, tools, selection, history and
/// batched persistence. Pages are loaded lazily and saved as entity diffs.
class EditorController extends ChangeNotifier {
  void _notifyListeners() => notifyListeners();

  EditorController({
    required this.repository,
    required DocumentOpenResult opened,
    required this.readOnly,
    this.onDocumentChanged,
  }) : _meta = opened.document,
       _pages = List.of(opened.pages) {
    pages = UnmodifiableListView(_pages);
    assetCache = AssetImageCache(repository: repository, documentId: _meta.id)
      ..addListener(_onAssetCacheChanged);
  }

  final MeowoRepository repository;
  final void Function(DocumentMeta meta)? onDocumentChanged;
  final bool readOnly;

  final List<PageSummary> _pages;
  late final UnmodifiableListView<PageSummary> pages;
  late final AssetImageCache assetCache;
  final BrushState brushState = BrushState();
  final BookRasterCache _rasters = BookRasterCache(maxEntries: 4);
  static const int maxScrollVectorActivePages = 5;
  static const int maxScrollVectorTotalPages = 6;
  static const int maxVectorBatchPages = 8;
  final BookRasterCache _scrollRasters = BookRasterCache(
    maxEntries: maxScrollVectorTotalPages,
  );
  bool _bookIndexingStarted = false;
  BookRasterTile? _zoomTile;
  int _zoomTileGeneration = 0;
  Timer? _zoomTileTimer;
  final Map<String, BookRasterTile> _scrollZoomTiles = {};
  int _scrollZoomTileGeneration = 0;
  Timer? _scrollZoomTileTimer;
  Timer? _deferredNotifyTimer;

  DocumentMeta _meta;
  PageModel? _page;
  int _pageIndex = 0;
  bool _loading = true;
  String? _loadError;

  EditorTool _tool = EditorTool.pen;
  ShapeKind _shapeKind = ShapeKind.line;
  ui.Color _penColor = AppColors.ink;
  double _penWidth = 2.5;
  ui.Color _highlighterColor = AppColors.highlighterPalette.first;
  double _highlighterWidth = 14;
  final List<ui.Color> _recentColors = [];
  final ReadingPaceTracker _readingPace = ReadingPaceTracker();
  final List<VectorStamp> _customStamps = [];
  List<VectorStamp> get customStamps => List.unmodifiable(_customStamps);

  /// True when the active page has Study Tape or any page in a multi-page
  /// document has annotations (allowing Quiz/Answer-key PDF export from any page).
  bool get documentMayHaveStudyTape {
    if (pageHasTapeStrokes) return true;
    for (final cached in _pageCache.values) {
      for (final layer in cached.layers) {
        if (!layer.visible) continue;
        for (final el in layer.elements) {
          if (el is StrokeElement &&
              !el.highlighter &&
              el.brush == BrushKind.tape) {
            return true;
          }
        }
      }
    }
    return _pages.length > 1 && _pages.any((p) => p.annotationCount > 0);
  }

  int? get readingEtaMinutes {
    if (!_meta.isBook) return null;
    var furthestVisible = _pageIndex;
    if (_readerLayout == ReaderLayout.spread && _pages.length > 1) {
      if (_pageIndex > 0 && _pageIndex.isOdd && _pageIndex + 1 < _pages.length) {
        furthestVisible = _pageIndex + 1;
      }
    }
    return _readingPace.estimatedMinutesRemaining(
      _pages.length - 1 - furthestVisible,
    );
  }
  EraserMode _eraserMode = EraserMode.pixel;
  bool _eraseAllLayers = false;
  bool _eraserHighlighterOnly = false;
  double _eraserRadius = 14.0;
  bool _lassoRectangle = false;
  String? _activeLayerId;

  final Set<String> _selectedIds = {};
  bool _additiveSelection = false;
  final List<CanvasElement> _clipboard = [];
  String? _clipboardPageId;

  PageModel? _transformBeforePage;
  Map<String, CanvasElement> _transformOriginals = {};
  ui.Rect? _transformStartBounds;
  ui.Offset? _transformPivot;

  PageModel? _eraseBeforePage;
  bool _eraseChanged = false;
  bool _eraseNotified = false;

  SaveBatch _pending = SaveBatch();
  Timer? _saveTimer;
  Timer? _maxSaveTimer;
  SaveStatus _saveStatus = SaveStatus.saved;
  /// Granular notifier for [_SaveIndicator] so routine `saving -> saved`
  /// autosave ticks never rebuild the whole editor tree or canvas.
  final ValueNotifier<SaveStatus> saveStatusNotifier = ValueNotifier(
    SaveStatus.saved,
  );

  /// Granular notifier for active [EditorTool] changes.
  final ValueNotifier<EditorTool> toolNotifier = ValueNotifier(
    EditorTool.pen,
  );

  /// Granular chrome version notifier used by top-level editor chrome and
  /// navigation panels so high-frequency 120Hz live erase/transform pointer
  /// updates only repaint the canvas without rebuilding toolbars/panels.
  final ValueNotifier<int> chromeNotifier = ValueNotifier<int>(0);

  void _setSaveStatus(SaveStatus next) {
    _saveStatus = next;
    if (!_disposed && saveStatusNotifier.value != next) {
      saveStatusNotifier.value = next;
    }
  }
  String? _saveError;
  int _saveGeneration = 0;

  final List<_HistoryEntry> _undoStack = [];
  final List<_HistoryEntry> _redoStack = [];
  int _undoBytes = 0;
  static const int _maxHistoryEntries = 100;
  static const int _maxHistoryBytes = 48 * 1024 * 1024;

  final LinkedHashMap<String, PageModel> _pageCache = LinkedHashMap();
  static const int _maxCachedPages = 16;
  final PageThumbnailCache _thumbnails = PageThumbnailCache();
  PageModel? _assetIdsPage;
  Set<String> _assetIdsCache = const {};

  int _vectorGeneration = 0;
  bool _disposed = false;
  final ValueNotifier<String?> notice = ValueNotifier<String?>(null);

  // Reading mode and resources.
  bool _readerMode = false;
  ReaderLayout _readerLayout = ReaderLayout.paged;
  final List<int> _scrollWindow = [];
  int _scrollAnchorIndex = 0;
  int _scrollVectorGeneration = 0;
  int _scrollVectorRequestId = 0;
  bool _scrollVectorInFlight = false;
  final Map<String, _ReaderPageLoadTask> _readerPageLoadsInFlight = {};
  String? _readerScrollAnchorCandidatePageId;
  int _readerWindowGeneration = 0;
  int _readerAnchorGeneration = 0;
  bool _lastPageChangeWasScrollAnchor = false;

  bool get lastPageChangeWasScrollAnchor => _lastPageChangeWasScrollAnchor;
  int _debugReaderPageLoads = 0;
  int _debugReaderCancelledLoads = 0;
  int _debugReaderWindowUpdates = 0;
  int _debugReaderVectorBatchRequests = 0;
  int _debugReaderLayoutSwitches = 0;
  BookReaderInfo? _readerInfo;
  ReaderPageLabelIndex _readerLabelIndex = ReaderPageLabelIndex.empty;
  bool _readerInfoLoading = false;
  String? _readerInfoError;
  int _readerInfoGeneration = 0;
  Future<BookReaderInfo?>? _readerInfoInFlight;

  static const int _maxCachedReaderPages = 12;
  final LinkedHashMap<int, BookPageReaderData> _readerPageCache = LinkedHashMap();
  final Set<int> _readerDataFailedIndexes = {};
  final Map<int, String> _readerPageErrors = {};
  final Map<int, _ReaderTextLoadEntry> _readerTextLoadsInFlight = {};
  bool _readerDataUnavailable = false;
  int _readerDataGeneration = 0;
  String? _readerDataCurrentPageId;
  Future<void>? _readerDataCurrentFuture;
  Set<int> _readerDataPendingIndexes = {};
  bool _textLayerLoading = false;

  // Book text search.
  BookSearchStatus _bookSearchStatus = BookSearchStatus.idle;
  String _bookSearchQuery = '';
  BookSearchResult? _bookSearchResult;
  String? _bookSearchError;
  int _activeSearchMatchIndex = -1;
  int _bookSearchGeneration = 0;
  int _searchNavigationGeneration = 0;
  int _viewportFitGeneration = 0;
  int _canvasFocusGeneration = 0;
  ui.Offset? _pendingCanvasFocusPoint;
  double _pendingCanvasFocusMinZoom = 1.0;

  // Ephemeral (never persisted) exact-region focus halo pulsed when jumping
  // back from a Study Board visual excerpt `[[Book#pN@l,t,r,b]]`.
  ({int pageIndex, ui.Rect normalizedRect, int generation})? _regionFocusHalo;
  int _regionFocusGeneration = 0;
  Timer? _regionFocusTimer;

  ({int pageIndex, ui.Rect normalizedRect, int generation})? get regionFocusHalo =>
      _regionFocusHalo;

  /// Briefly pulses a glowing highlight rectangle over [normalizedRect] on
  /// [pageIndex] (auto-clears after 1.8s; never mutates document state).
  void pulseRegionFocus(int pageIndex, ui.Rect normalizedRect) {
    if (_disposed || !normalizedRect.isFinite || normalizedRect.isEmpty) return;
    _regionFocusTimer?.cancel();
    final gen = ++_regionFocusGeneration;
    _regionFocusHalo = (
      pageIndex: pageIndex,
      normalizedRect: normalizedRect,
      generation: gen,
    );
    _regionFocusTimer = Timer(const Duration(milliseconds: 1800), () {
      if (_disposed) return;
      if (_regionFocusHalo?.generation == gen) {
        _regionFocusHalo = null;
        _notify();
      }
    });
    _notify();
  }

  // Bookmarks.
  final List<BookmarkEntry> _bookmarks = [];

  // Navigation jump-back stack (document page indexes, pure UI state).
  final List<int> _jumpBackStack = [];
  static const int _maxJumpBackEntries = 16;

  // Text selection (pure UI state, never persisted into PageModel/history).
  int? _textAnchorIndex;
  int? _textFocusIndex;
  ui.Offset? _textAnchorPoint;
  ui.Offset? _textFocusPoint;
  List<PageTextLine>? _flatTextLines;
  List<ReaderTextGlyph> _flatTextChars = const [];

  // Getters.
  DocumentMeta get meta => _meta;
  String get documentId => _meta.id;
  DocumentKind get kind => _meta.kind;
  PageModel? get page => _page;
  int get pageIndex => _pageIndex;
  bool get loading => _loading;
  String? get loadError => _loadError;
  EditorTool get tool => _tool;
  ShapeKind get shapeKind => _shapeKind;
  bool get additiveSelection => _additiveSelection;
  ui.Color get penColor => _penColor;
  double get penWidth => _penWidth;
  ui.Color get highlighterColor => _highlighterColor;
  double get highlighterWidth => _highlighterWidth;
  List<ui.Color> get recentColors => List.unmodifiable(_recentColors);
  EraserMode get eraserMode => _eraserMode;
  bool get eraseAllLayers => _eraseAllLayers;
  bool get eraserHighlighterOnly => _eraserHighlighterOnly;
  double get eraserRadius => _eraserRadius;
  bool get lassoRectangle => _lassoRectangle;
  String? get activeLayerId => _activeLayerId;
  SaveStatus get saveStatus => _saveStatus;
  String? get saveError => _saveError;
  bool get hasUnsavedChanges => _pending.isNotEmpty;
  bool get canUndo => _undoStack.isNotEmpty;
  bool get canRedo => _redoStack.isNotEmpty;
  bool get hasSelection => _selectedIds.isNotEmpty;
  bool get isDisposed => _disposed;
  final Set<String> _revealedTapeIds = {};
  Set<String> get revealedTapeIds => UnmodifiableSetView(_revealedTapeIds);

  // Interactive Mindmap Studio 2.0 (non-destructive UI-level subtree folding).
  final Set<String> _foldedMindmapRoots = {};
  PageModel? _cachedMindmapPage;
  MindmapGraph? _cachedMindmapGraph;
  Set<String>? _cachedHiddenMindmapIds;
  Map<String, int>? _cachedFoldableMindmapParents;

  MindmapGraph? _currentMindmapGraph() {
    final page = _page;
    if (page == null) return null;
    if (!identical(_cachedMindmapPage, page) || _cachedMindmapGraph == null) {
      _cachedMindmapPage = page;
      _cachedMindmapGraph = MindmapGraph.fromPage(page);
      _cachedHiddenMindmapIds = null;
      _cachedFoldableMindmapParents = null;
    }
    return _cachedMindmapGraph;
  }

  void _invalidateMindmapFoldCache() {
    _cachedHiddenMindmapIds = null;
    _cachedFoldableMindmapParents = null;
  }

  Set<String> get foldedMindmapRoots => UnmodifiableSetView(_foldedMindmapRoots);

  bool get pageHasMindmapConnectors {
    final g = _currentMindmapGraph();
    return g != null && g.hasConnectors;
  }

  bool get hasFoldedMindmapBranches => hiddenMindmapElementIds.isNotEmpty;

  Set<String> get hiddenMindmapElementIds {
    final g = _currentMindmapGraph();
    if (g == null || _foldedMindmapRoots.isEmpty) return const {};
    return _cachedHiddenMindmapIds ??= UnmodifiableSetView(
      g.computeHiddenElementIds(_foldedMindmapRoots),
    );
  }

  Map<String, int> get foldableMindmapParents {
    final g = _currentMindmapGraph();
    if (g == null || !g.hasConnectors) return const {};
    return _cachedFoldableMindmapParents ??= Map.unmodifiable(
      g.visibleFoldableParents(_foldedMindmapRoots),
    );
  }

  bool hasMindmapDescendants(String cardId) {
    final g = _currentMindmapGraph();
    if (g == null) return false;
    return (g.childrenById[cardId]?.isNotEmpty ?? false);
  }

  /// Toggles non-destructive collapse/expand of the Mindmap subtree rooted at
  /// [rootId]. Never mutates persisted `.meowo` document data.
  bool toggleMindmapFold(String rootId) {
    if (_disposed) return false;
    final g = _currentMindmapGraph();
    if (g == null || !(g.childrenById[rootId]?.isNotEmpty ?? false)) {
      return false;
    }
    final collapsed = !_foldedMindmapRoots.remove(rootId);
    if (collapsed) {
      _foldedMindmapRoots.add(rootId);
    }
    _invalidateMindmapFoldCache();
    final hidden = hiddenMindmapElementIds;
    if (hidden.isNotEmpty) {
      _selectedIds.removeWhere(hidden.contains);
      if (_inlineEditingElementId != null &&
          hidden.contains(_inlineEditingElementId)) {
        cancelInlineEditText();
      }
    }
    _notify();
    return collapsed;
  }

  void expandAllMindmapBranches() {
    if (_disposed || _foldedMindmapRoots.isEmpty) return;
    _foldedMindmapRoots.clear();
    _invalidateMindmapFoldCache();
    _notify();
  }

  /// Unfolds any collapsed Mindmap ancestors hiding [elementId] so jumping to
  /// a search hit inside a folded subtree reveals it immediately.
  bool expandAncestorsOf(String elementId) {
    if (_disposed || _foldedMindmapRoots.isEmpty) return false;
    final graph = _currentMindmapGraph();
    if (graph == null) return false;
    var changed = false;
    for (final root in List<String>.of(_foldedMindmapRoots)) {
      if (graph.descendantsOf(root).contains(elementId)) {
        _foldedMindmapRoots.remove(root);
        changed = true;
      }
    }
    if (changed) {
      _invalidateMindmapFoldCache();
      _notify();
    }
    return changed;
  }

  /// Read-only safe in-document text search across up to 120 pages of a Paged
  /// Note or Infinite Study Board (BodyText + visible TextElement cards).
  List<DocumentTextHit> searchDocumentText(String query) {
    if (_disposed) return const [];
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];
    final hits = <DocumentTextHit>[];
    final activePage = _page;
    final activeIdx = _pageIndex;
    final activeHidden = hiddenMindmapElementIds;
    final maxPages = math.min(_pages.length, 120);
    for (var i = 0; i < maxPages; i++) {
      final summary = _pages[i];
      PageModel? model;
      if (activePage != null && i == activeIdx && activePage.id == summary.id) {
        model = activePage;
      } else {
        model = _pageCache[summary.id];
      }
      if (model == null &&
          (summary.hasBody || summary.annotationCount > 0 || _meta.isInfinite)) {
        try {
          model = repository.getPage(documentId, pageIndex: i);
        } catch (_) {
          model = null;
        }
      }
      if (model == null) continue;
      hits.addAll(
        searchPageTextHits(
          model,
          trimmed,
          pageIndexOverride: i,
          hiddenIds: i == activeIdx ? activeHidden : const {},
        ),
      );
      if (hits.length >= 200) break;
    }
    return hits.length > 200 ? hits.sublist(0, 200) : hits;
  }

  /// Non-destructive set of element IDs dimmed during Audio Note playback
  /// (written after the current audio playhead timestamp).
  Set<String> _audioDimmedElementIds = const {};
  Set<String> get audioDimmedElementIds => _audioDimmedElementIds;

  /// Optional callback fired right when a new stroke, shape, or text card is
  /// committed so Audio Notes can stamp its live recording timestamp cue.
  void Function(int pageIndex, String elementId)? onElementCommitted;

  void setAudioDimmedElementIds(Set<String> ids) {
    if (_disposed) return;
    if (setEquals(_audioDimmedElementIds, ids)) return;
    _audioDimmedElementIds = ids.isEmpty ? const {} : Set<String>.unmodifiable(ids);
    _notify();
  }

  /// True when the active selection includes at least one [StrokeElement]
  /// (for the 1-tap stroke recolor & thickness pill action).
  bool get selectionHasStrokes => firstSelectedStroke != null;

  /// First selected [StrokeElement] on a visible unlocked layer, or `null`.
  StrokeElement? get firstSelectedStroke {
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return null;
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) continue;
      for (final el in layer.elements) {
        if (_selectedIds.contains(el.id) && el is StrokeElement) {
          return el;
        }
      }
    }
    return null;
  }

  /// Atomically erases all visible, unlocked, non-hidden, non-connector ink
  /// strokes intersected by a Scribble-to-Erase gesture in 1 undoable step.
  ///
  /// Returns the number of strokes erased (`0` if nothing was intersected, in
  /// which case the caller commits the stroke normally so blank-paper shading
  /// is never lost).
  int scribbleEraseIntersectingStrokes(
    List<ui.Offset> scribblePoints, {
    double extraRadius = 4.0,
  }) => _scribbleEraseIntersectingStrokesImpl(scribblePoints, extraRadius: extraRadius);

  /// Applies a semantic [CardTint] to all selected [TextElement]s in 1 atomic
  /// Undoable step.
  int setSelectedCardTint(CardTint tint) => _setSelectedCardTintImpl(tint);

  /// True when the active page contains at least one visible Study Tape stroke.
  bool get pageHasTapeStrokes {
    final page = _page;
    if (page == null) return false;
    for (final layer in page.layers) {
      if (!layer.visible) continue;
      for (final el in layer.elements) {
        if (el is StrokeElement && !el.highlighter && el.brush == BrushKind.tape) {
          return true;
        }
      }
    }
    return false;
  }

  /// True when every visible Study Tape stroke on the active page is currently revealed.
  bool get allPageTapeRevealed {
    final page = _page;
    if (page == null) return false;
    var found = false;
    for (final layer in page.layers) {
      if (!layer.visible) continue;
      for (final el in layer.elements) {
        if (el is StrokeElement && !el.highlighter && el.brush == BrushKind.tape) {
          found = true;
          if (!_revealedTapeIds.contains(el.id)) return false;
        }
      }
    }
    return found;
  }

  /// Ephemerally peels or re-covers a tapped Study Tape strip (works even in
  /// read-only and reader modes with zero document writes).
  bool tryToggleTapeAt(ui.Offset pagePoint, {PageModel? targetPage}) => _tryToggleTapeAtImpl(pagePoint, targetPage: targetPage);

  /// Toggles visibility of all Study Tape strips on the active page at once.
  void toggleAllTapeVisibility() => _toggleAllTapeVisibilityImpl();
  String? _inlineEditingElementId;
  String? _ephemeralNewCardId;
  String? _ephemeralNewConnectorId;
  VoidCallback? _inlineCommitHook;
  bool _committingInline = false;
  String? get inlineEditingElementId => _inlineEditingElementId;
  bool get isInlineEditing => _inlineEditingElementId != null;

  void registerInlineCommitHook(VoidCallback? hook) {
    _inlineCommitHook = hook;
  }

  /// Opens direct on-canvas inline editing for a [TextElement] on the active page.
  bool beginInlineEditText(String id) => _beginInlineEditTextImpl(id);

  /// Commits inline text edits atomically into one undoable history entry.
  void commitInlineEditText(
    String id,
    String markdown, {
    double? x,
    double? y,
    double? width,
    double? height,
  }) => _commitInlineEditTextImpl(id, markdown, x: x, y: y, width: width, height: height);

  /// Updates an active OneNote-style note container's position or column width
  /// smoothly (with Undo/Redo support).
  void updateTextContainerGeometry(
    String id, {
    double? x,
    double? y,
    double? w,
    double? h,
  }) => _updateTextContainerGeometryImpl(id, x: x, y: y, w: w, h: h);

  void cancelInlineEditText() => _cancelInlineEditTextImpl();
  Set<String> get selectedIds => UnmodifiableSetView(_selectedIds);
  List<CanvasElement> get clipboard => List.unmodifiable(_clipboard);
  bool get canPaste => _clipboard.isNotEmpty;
  BookRasterPage? get currentRaster => _page == null ? null : _rasters[_page!.id];
  BookRasterTile? get currentZoomTile =>
      (_page != null && _zoomTile != null && _zoomTile!.pageId == _page!.id && !_zoomTile!.isDisposed)
          ? _zoomTile
          : null;

  @visibleForTesting
  PageThumbnailCache get debugThumbnails => _thumbnails;

  // Reading mode/resource getters.
  bool get readerMode => _readerMode;
  ReaderLayout get readerLayout => _readerLayout;
  BookReaderInfo? get readerInfo => _readerInfo;

  @visibleForTesting
  int get debugReaderPageLoads => _debugReaderPageLoads;
  @visibleForTesting
  int get debugReaderCancelledLoads => _debugReaderCancelledLoads;
  @visibleForTesting
  int get debugReaderWindowUpdates => _debugReaderWindowUpdates;
  @visibleForTesting
  int get debugReaderVectorBatchRequests => _debugReaderVectorBatchRequests;
  @visibleForTesting
  int get debugReaderVectorInFlight => _scrollVectorInFlight ? 1 : 0;
  @visibleForTesting
  int get debugReaderLayoutSwitches => _debugReaderLayoutSwitches;
  @visibleForTesting
  int get debugReaderScrollVectorActiveCount => _scrollRasters.activeCount;
  @visibleForTesting
  int get debugReaderScrollVectorRetiredCount => _scrollRasters.retiredCount;
  @visibleForTesting
  int get debugReaderScrollVectorCachedCount => _scrollRasters.cachedCount;
  @visibleForTesting
  int get debugReaderPagedVectorActiveCount => _rasters.activeCount;
  @visibleForTesting
  int get debugReaderPagedVectorCachedCount => _rasters.cachedCount;
  @visibleForTesting
  List<int> get debugReaderWindow => List.unmodifiable(_scrollWindow);
  int get scrollAnchorIndex => _scrollAnchorIndex;

  @visibleForTesting
  int get debugReaderAnchorIndex => _scrollAnchorIndex;
  @visibleForTesting
  int get debugReaderPageCacheLength => _pageCache.length;
  @visibleForTesting
  int get debugReaderTextCacheLength => _readerPageCache.length;
  @visibleForTesting
  bool debugReaderScrollVectorUnavailable(String pageId) =>
      _scrollRasters.isUnavailable(pageId);
  bool get readerInfoLoading => _readerInfoLoading;
  String? get readerInfoError => _readerInfoError;

  /// Normalized custom PDF page label for the document page at [documentIndex].
  ///
  /// Returns `null` for non-book documents, note pages, unlabeled pages,
  /// malformed/duplicate labels and out-of-range indexes. Purely derived from
  /// cached reader info: never triggers repository calls or writes.
  String? customPageLabelForDocumentIndex(int documentIndex) => _customPageLabelForDocumentIndexImpl(documentIndex);

  /// Display token for the document page at [documentIndex]: its usable custom
  /// label when available, otherwise the 1-based document page number.
  String pageLabelOrNumber(int documentIndex) {
    return customPageLabelForDocumentIndex(documentIndex) ??
        '${documentIndex + 1}';
  }

  int? get currentSourceIndex {
    final page = _page;
    if (page == null || !_meta.isBook || page.isNotePage) return null;
    return page.sourceIndex;
  }

  List<PageTextLine> get currentTextLines {
    final sourceIndex = currentSourceIndex;
    if (sourceIndex == null) return const [];
    final data = _cachedReaderPage(sourceIndex);
    return data?.lines ?? const [];
  }

  List<BookLink> get currentBookLinks {
    final sourceIndex = currentSourceIndex;
    if (sourceIndex == null) return const [];
    final data = _cachedReaderPage(sourceIndex);
    return data?.links ?? const [];
  }

  bool get textLayerLoading => _textLayerLoading;
  String? get currentTextLayerError {
    final sourceIndex = currentSourceIndex;
    if (sourceIndex == null) return null;
    return _readerPageErrors[sourceIndex];
  }

  // Text selection getters.
  bool get hasTextSelection {
    if (_textAnchorIndex == null || _textFocusIndex == null) return false;
    final flat = _flatCharsForCurrentLines();
    if (flat.isEmpty) return false;
    final anchor = _textAnchorIndex!;
    final focus = _textFocusIndex!;
    return anchor >= 0 && anchor < flat.length && focus >= 0 && focus < flat.length;
  }

  String get selectedText {
    if (_textAnchorIndex == null || _textFocusIndex == null) return '';
    final flat = _flatCharsForCurrentLines();
    if (flat.isEmpty) return '';
    var start = _textAnchorIndex!;
    var end = _textFocusIndex!;
    if (start < 0 || end < 0 || start >= flat.length || end >= flat.length) {
      return '';
    }
    if (start > end) {
      final temp = start;
      start = end;
      end = temp;
    }
    final lines = currentTextLines;
    final startChar = flat[start];
    final endChar = flat[end];
    final parts = <String>[];
    for (var lineIndex = startChar.lineIndex; lineIndex <= endChar.lineIndex; lineIndex++) {
      if (lineIndex < 0 || lineIndex >= lines.length) continue;
      final lineChars = lines[lineIndex].chars;
      final from = lineIndex == startChar.lineIndex ? startChar.charIndex : 0;
      final to = lineIndex == endChar.lineIndex ? endChar.charIndex : lineChars.length - 1;
      if (from < 0 || to < 0 || from >= lineChars.length || to >= lineChars.length || from > to) {
        continue;
      }
      final buffer = StringBuffer();
      for (var i = from; i <= to; i++) {
        buffer.write(lineChars[i].c);
      }
      parts.add(buffer.toString());
    }
    return parts.join('\n');
  }

  List<TextQuad> get selectedTextQuads {
    if (_textAnchorIndex == null || _textFocusIndex == null) return const [];
    final flat = _flatCharsForCurrentLines();
    if (flat.isEmpty) return const [];
    var start = _textAnchorIndex!;
    var end = _textFocusIndex!;
    if (start < 0 || end < 0 || start >= flat.length || end >= flat.length) {
      return const [];
    }
    if (start > end) {
      final temp = start;
      start = end;
      end = temp;
    }
    return List.unmodifiable([
      for (var i = start; i <= end; i++) flat[i].char.quad,
    ]);
  }

  ui.Offset? get selectionAnchor => hasTextSelection ? _textAnchorPoint : null;
  ui.Offset? get selectionFocus => hasTextSelection ? _textFocusPoint : null;

  /// Visual/logical start point of the text selection in reading order,
  /// regardless of drag direction.
  ui.Offset? get selectionStart {
    if (!hasTextSelection) return null;
    final flat = _flatCharsForCurrentLines();
    if (flat.isEmpty) return null;
    final anchor = _textAnchorIndex!;
    final focus = _textFocusIndex!;
    if (anchor <= focus) {
      return _textAnchorPoint ?? flat[anchor.clamp(0, flat.length - 1)].char.quad.ll;
    }
    return _textFocusPoint ?? flat[focus.clamp(0, flat.length - 1)].char.quad.ll;
  }

  /// Visual/logical end point of the text selection in reading order,
  /// regardless of drag direction.
  ui.Offset? get selectionEnd {
    if (!hasTextSelection) return null;
    final flat = _flatCharsForCurrentLines();
    if (flat.isEmpty) return null;
    final anchor = _textAnchorIndex!;
    final focus = _textFocusIndex!;
    if (anchor <= focus) {
      return _textFocusPoint ?? flat[focus.clamp(0, flat.length - 1)].char.quad.lr;
    }
    return _textAnchorPoint ?? flat[anchor.clamp(0, flat.length - 1)].char.quad.lr;
  }

  // Search getters.
  String get bookSearchQuery => _bookSearchQuery;
  BookSearchStatus get bookSearchStatus => _bookSearchStatus;
  BookSearchResult? get bookSearchResult => _bookSearchResult;
  String? get bookSearchError => _bookSearchError;
  int get activeSearchMatchIndex => _activeSearchMatchIndex;

  /// Monotonic counter incremented on every successful match navigation,
  /// including re-selecting the currently active match.
  int get searchNavigationGeneration => _searchNavigationGeneration;
  int get viewportFitGeneration => _viewportFitGeneration;
  int get canvasFocusGeneration => _canvasFocusGeneration;
  ui.Offset? get pendingCanvasFocusPoint => _pendingCanvasFocusPoint;
  double get pendingCanvasFocusMinZoom => _pendingCanvasFocusMinZoom;

  /// Requests any attached infinite [CanvasView] to re-fit its viewport onto
  /// the current page's content (e.g., after Mindmap synthesis or tree layout).
  void requestViewportFit() {
    if (_disposed) return;
    _viewportFitGeneration++;
    _notify();
  }

  /// Smoothly centers the attached [CanvasView] onto [worldPoint] (e.g. from
  /// in-document `Ctrl+F` search on Notes & Infinite Study Boards).
  void requestFocusWorldPoint(ui.Offset worldPoint, {double minZoom = 1.0}) => _requestFocusWorldPointImpl(worldPoint, minZoom: minZoom);

  List<BookSearchMatch> get currentPageSearchMatches {
    final result = _bookSearchResult;
    final sourceIndex = currentSourceIndex;
    if (result == null || sourceIndex == null) return const [];
    final matches = [
      for (final match in result.matches)
        if (match.pageIndex == sourceIndex) match,
    ];
    return matches.isEmpty ? const [] : List.unmodifiable(matches);
  }

  // Bookmark getters.
  List<BookmarkEntry> get bookmarks => List.unmodifiable(_bookmarks);
  bool isPageBookmarked(String pageId) =>
      _bookmarks.any((entry) => entry.pageId == pageId);
  bool get isCurrentPageBookmarked =>
      _page != null && isPageBookmarked(_page!.id);

  // Jump-back navigation getters.
  bool get canJumpBack => _jumpBackStack.isNotEmpty;
  int? get jumpBackPageIndex =>
      _jumpBackStack.isEmpty ? null : _jumpBackStack.last;

  /// Explicitly dismisses the reader jump-back breadcrumb stack.
  void clearJumpBack() {
    if (_disposed || _jumpBackStack.isEmpty) return;
    _jumpBackStack.clear();
    _notify();
  }

  ui.Color get activeColor =>
      _tool == EditorTool.highlighter ? _highlighterColor : _penColor;
  double get activeWidth =>
      _tool == EditorTool.highlighter ? _highlighterWidth : _penWidth;

  PageSummary get currentSummary => _pages[_pageIndex];
  PageSummary? get previousSummary =>
      _pageIndex > 0 ? _pages[_pageIndex - 1] : null;
  PageSummary? get nextSummary =>
      _pageIndex + 1 < _pages.length ? _pages[_pageIndex + 1] : null;
  bool get isBookSourcePage =>
      _meta.isBook && _page != null && !_page!.isNotePage;
  bool get canChangePageBackground =>
      !_disposed && !readOnly && _page != null && !isBookSourcePage;

  PageLayer? get activeLayer {
    final page = _page;
    if (page == null) return null;
    if (_activeLayerId != null) {
      final found = page.layerById(_activeLayerId!);
      if (found != null) return found;
    }
    if (page.layers.isEmpty) return null;
    _activeLayerId = page.layers.first.id;
    return page.layers.first;
  }

  ui.Rect? get selectionBounds {
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return null;
    ui.Rect? result;
    for (final id in _selectedIds) {
      final element = page.elementById(id);
      if (element == null) continue;
      final bounds = element.visualBounds;
      result = result == null ? bounds : result.expandToInclude(bounds);
    }
    return result;
  }

  List<CanvasElement> get selectedElements {
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return const [];
    return [
      for (final id in _selectedIds)
        if (page.elementById(id) != null) page.elementById(id)!,
    ];
  }

  bool get hasSelectedStroke => selectionHasStrokes;

  CanvasElement? get singleSelectedElement {
    if (_selectedIds.length != 1 || _page == null) return null;
    return _page!.elementById(_selectedIds.first);
  }

  // ---------------------------------------------------------------------------
  // Loading and page navigation
  // ---------------------------------------------------------------------------

  Future<void> initialize() => _initializeImpl();

  /// Commits any active inline card text edit or live stroke/transform gesture
  /// cleanly before switching modes (e.g., Mindmap Presentation Mode).
  void commitActiveInlineEdit() => _commitLiveGestures();

  final List<({BookRasterTile tile, Timer timer})> _retiredZoomTiles = [];

  BookRasterTile? readerZoomTileForPage(String pageId) {
    if (_disposed) return null;
    final tile = _scrollZoomTiles[pageId];
    if (tile == null || tile.isDisposed) return null;
    return tile;
  }

  /// Requests debounced, viewport-clipped high-DPI native MuPDF tiles for the
  /// currently visible continuous-scroll pages whenever physical display scale
  /// exceeds the base [BookRasterPage] resolution.
  void updateScrollZoomTiles(
    List<
      ({
        PageSummary summary,
        ui.Rect visiblePageRect,
        double effectiveScale,
      })
    >
    requests,
  ) {
    if (_disposed || !_isScrollReaderActive || !repository.supportsNativeRgbaRender) {
      return;
    }
    final book = _meta.book;
    if (book == null || book.encrypted) {
      _clearScrollZoomTiles(notify: true);
      return;
    }

    final keepIds = <String>{};
    final toRender =
        <
          ({
            String pageId,
            int sourceIndex,
            double scale,
            int clipX,
            int clipY,
            int clipW,
            int clipH,
            ui.Rect pageRect,
          })
        >[];

    for (final req in requests.take(2)) {
      final summary = req.summary;
      final sourceIndex = summary.sourceIndex;
      if (summary.isNotePage ||
          sourceIndex == null ||
          sourceIndex < 0 ||
          sourceIndex >= book.pageCount ||
          summary.width <= 0 ||
          summary.height <= 0 ||
          !req.effectiveScale.isFinite) {
        continue;
      }
      final base = readerRasterForPage(summary.id);
      final baseScale =
          base?.scale ?? _baseRasterScaleFor(summary.width, summary.height);
      if (req.effectiveScale <= baseScale * 1.15) continue;

      final clampedRect = req.visiblePageRect.intersect(
        ui.Rect.fromLTWH(0, 0, summary.width, summary.height),
      );
      if (clampedRect.isEmpty) continue;

      final padX = clampedRect.width * 0.14;
      final padY = clampedRect.height * 0.14;
      final padded = ui.Rect.fromLTRB(
        (clampedRect.left - padX).clamp(0.0, summary.width),
        (clampedRect.top - padY).clamp(0.0, summary.height),
        (clampedRect.right + padX).clamp(0.0, summary.width),
        (clampedRect.bottom + padY).clamp(0.0, summary.height),
      );
      var targetScale = req.effectiveScale.clamp(baseScale, 8.0).toDouble();
      final maxDim = math.max(padded.width, padded.height);
      if (maxDim * targetScale > 2048.0) {
        targetScale = (2048.0 / maxDim).clamp(baseScale, 8.0).toDouble();
      }
      if (targetScale <= baseScale * 1.1) continue;

      keepIds.add(summary.id);
      final existing = _scrollZoomTiles[summary.id];
      if (existing != null &&
          !existing.isDisposed &&
          (existing.scale - targetScale).abs() < 0.15 &&
          existing.pageRect.contains(clampedRect.topLeft) &&
          existing.pageRect.contains(clampedRect.bottomRight)) {
        continue;
      }

      final pagePxW = math.max(1, (summary.width * targetScale).floor());
      final pagePxH = math.max(1, (summary.height * targetScale).floor());
      final clipX = (padded.left * targetScale).floor().clamp(0, pagePxW - 1);
      final clipY = (padded.top * targetScale).floor().clamp(0, pagePxH - 1);
      final clipRight = (padded.right * targetScale).ceil().clamp(
        clipX + 1,
        pagePxW,
      );
      final clipBottom = (padded.bottom * targetScale).ceil().clamp(
        clipY + 1,
        pagePxH,
      );
      final clipW = (clipRight - clipX).clamp(1, 2048);
      final clipH = (clipBottom - clipY).clamp(1, 2048);
      final actualPageRect = ui.Rect.fromLTWH(
        clipX / targetScale,
        clipY / targetScale,
        clipW / targetScale,
        clipH / targetScale,
      );
      toRender.add((
        pageId: summary.id,
        sourceIndex: sourceIndex,
        scale: targetScale,
        clipX: clipX,
        clipY: clipY,
        clipW: clipW,
        clipH: clipH,
        pageRect: actualPageRect,
      ));
    }

    var evicted = false;
    final removeIds = [
      for (final id in _scrollZoomTiles.keys)
        if (!keepIds.contains(id)) id,
    ];
    for (final id in removeIds) {
      _scrollZoomTiles.remove(id)?.dispose();
      evicted = true;
    }
    if (evicted) _scheduleDeferredNotify();
    if (toRender.isEmpty) {
      return;
    }

    final generation = ++_scrollZoomTileGeneration;
    _scrollZoomTileTimer?.cancel();
    _scrollZoomTileTimer = Timer(const Duration(milliseconds: 80), () {
      unawaited(_runScrollZoomTileBatch(toRender, generation));
    });
  }

  Future<void> _runScrollZoomTileBatch(
    List<
      ({
        String pageId,
        int sourceIndex,
        double scale,
        int clipX,
        int clipY,
        int clipW,
        int clipH,
        ui.Rect pageRect,
      })
    >
    batch,
    int generation,
  ) async {
    for (final item in batch) {
      if (_disposed ||
          generation != _scrollZoomTileGeneration ||
          !_isScrollReaderActive) {
        return;
      }
      try {
        final rendered = await repository.renderBookPageRgba(
          documentId,
          item.sourceIndex,
          scale: item.scale,
          clipX: item.clipX,
          clipY: item.clipY,
          clipW: item.clipW,
          clipH: item.clipH,
        );
        if (_disposed ||
            generation != _scrollZoomTileGeneration ||
            !_isScrollReaderActive) {
          return;
        }
        if (rendered == null) continue;
        final image = await decodeRgbaImage(
          rendered.pixels,
          rendered.width,
          rendered.height,
        );
        if (_disposed ||
            generation != _scrollZoomTileGeneration ||
            !_isScrollReaderActive) {
          image.dispose();
          return;
        }
        _retireZoomTile(_scrollZoomTiles[item.pageId]);
        _scrollZoomTiles[item.pageId] = BookRasterTile(
          pageId: item.pageId,
          image: image,
          pageRect: item.pageRect,
          scale: item.scale,
        );
        _notifyCanvasOnly();
      } catch (_) {
        // Base scroll raster stays crisp and visible if tile render fails.
      }
    }
  }

  /// Requests a high-DPI viewport-clipped native MuPDF tile when zoomed in
  /// beyond the base [BookRasterPage] resolution. Debounced so pinch-zoom
  /// gestures stay 120Hz smooth and only the settled viewport is rasterized.
  void requestZoomTile(
    PageModel page,
    ui.Rect visiblePageRect,
    double effectiveScale,
  ) => _requestZoomTileImpl(page, visiblePageRect, effectiveScale);

  // ---------------------------------------------------------------------------
  // Continuous scroll reader (books-only, read-only presentation)
  // ---------------------------------------------------------------------------

  bool get _isScrollReaderActive =>
      !_disposed &&
      _meta.isBook &&
      _readerMode &&
      _readerLayout == ReaderLayout.scroll;

  ReadingTheme _readingTheme = ReadingTheme.paper;
  ReadingTheme get readingTheme => _readingTheme;

  PaperTone _paperTone = PaperTone.paper;
  PaperTone get paperTone => _paperTone;

  void setPaperTone(PaperTone next) => _setPaperToneImpl(next);

  ({ui.Rect rect, ui.Offset point}) _textHitGeometry(
    TextElement el,
    ui.Offset pagePoint,
  ) {
    final outerRect = ui.Rect.fromLTWH(el.x, el.y, el.w, el.h);
    final rect = cardTextContentRect(outerRect, el.cardTint);
    var localPoint = pagePoint;
    if (el.rotation.abs() > 1e-6) {
      final c = outerRect.center;
      final dx = pagePoint.dx - c.dx;
      final dy = pagePoint.dy - c.dy;
      final rad = -el.rotation * math.pi / 180.0;
      final cos = math.cos(rad);
      final sin = math.sin(rad);
      localPoint = ui.Offset(
        c.dx + dx * cos - dy * sin,
        c.dy + dx * sin + dy * cos,
      );
    }
    return (rect: rect, point: localPoint);
  }

  /// Toggles a GFM task checkbox (`- [ ]` <-> `- [x]`) directly on the canvas
  /// when [pagePoint] lands on a checkbox inside a visible [TextElement] or the
  /// paged [PageBody]. Returns `true` when toggled (with full Undo/Redo).
  bool tryToggleTaskCheckboxAt(ui.Offset pagePoint) => _tryToggleTaskCheckboxAtImpl(pagePoint);

  /// Toggles an embedded Markdown `- [ ]` / `- [x]` task by exact [taskIndex]
  /// on the active page (either [BodyText] when [elementId] is `null` or a
  /// specific [TextElement]), verifying [expectedCompleted] and [expectedText]
  /// when provided so stale indexes never mutate the wrong line.
  bool toggleEmbeddedTaskAt({
    required String pageId,
    String? elementId,
    required int taskIndex,
    bool? expectedCompleted,
    String? expectedText,
  }) => _toggleEmbeddedTaskAtImpl(pageId: pageId, elementId: elementId, taskIndex: taskIndex, expectedCompleted: expectedCompleted, expectedText: expectedText);

  /// Synchronizes an externally persisted [updated] page (e.g., from To Do
  /// 2-way task toggle on a non-active page) into this controller's cache so
  /// switching back to that page never serves stale data!
  void syncExternalPage(PageModel updated) => _syncExternalPageImpl(updated);

  /// Returns the target document title if [pagePoint] lands on a rendered
  /// `[[Wiki-Link]]` inside any visible [TextElement] (including rotated text
  /// boxes) or the paged [PageBody]. Safe in both writable and read-only modes.
  String? hitTestWikiLinkAt(ui.Offset pagePoint, {PageModel? targetPage}) => _hitTestWikiLinkAtImpl(pagePoint, targetPage: targetPage);

  /// Bulk duplicates all selected non-source pages in ascending order.
  Future<int> bulkDuplicatePages(Set<String> pageIds) => _bulkDuplicatePagesImpl(pageIds);

  /// Bulk deletes selected removable pages while guaranteeing at least 1 page
  /// remains and never touching immutable book source pages.
  Future<int> bulkDeletePages(Set<String> pageIds) => _bulkDeletePagesImpl(pageIds);

  void setReadingTheme(ReadingTheme next) => _setReadingThemeImpl(next);

  void setReaderLayout(ReaderLayout layout) => _setReaderLayoutImpl(layout);

  PageModel? peekReaderPage(int index) => _peekReaderPageImpl(index);

  Future<PageModel?> loadReaderPageModel(
    int index, {
    bool Function()? shouldLoad,
  }) => _loadReaderPageModelImpl(index, shouldLoad: shouldLoad);

  /// Records a lightweight scroll-anchor candidate without notifying or
  /// persisting. View controllers call this as the anchor moves so an
  /// outgoing flush/dispose can commit the current reading page before a tab
  /// switch or close.
  void noteReaderScrollAnchor(int index) => _noteReaderScrollAnchorImpl(index);

  bool syncReaderScrollPage(int index, {bool notify = true}) => _syncReaderScrollPageImpl(index, notify: notify);

  void updateReaderWindow(
    Iterable<int> pageIndexes, {
    required int anchorIndex,
  }) => _updateReaderWindowImpl(pageIndexes, anchorIndex: anchorIndex);

  List<({String pageId, int sourceIndex})> _desiredScrollVectorPages() {
    if (!_isScrollReaderActive) return const [];
    final book = _meta.book;
    final eligibleBook = repository.supportsNativeRgbaRender
        ? (book != null && !book.encrypted)
        : (book != null && book.supportsVector);
    if (!eligibleBook) return const [];
    final eligible = <({int documentIndex, String pageId, int sourceIndex})>[];
    for (final index in _scrollWindow) {
      if (index < 0 || index >= _pages.length) continue;
      final summary = _pages[index];
      if (summary.isNotePage) continue;
      final sourceIndex = summary.sourceIndex;
      if (sourceIndex == null ||
          sourceIndex < 0 ||
          sourceIndex >= book.pageCount) {
        continue;
      }
      eligible.add((
        documentIndex: index,
        pageId: summary.id,
        sourceIndex: sourceIndex,
      ));
    }
    eligible.sort((a, b) {
      final da = (a.documentIndex - _scrollAnchorIndex).abs();
      final db = (b.documentIndex - _scrollAnchorIndex).abs();
      if (da != db) return da.compareTo(db);
      return a.documentIndex.compareTo(b.documentIndex);
    });
    final limited = eligible.take(maxScrollVectorActivePages).toList();
    return [
      for (final entry in limited)
        (pageId: entry.pageId, sourceIndex: entry.sourceIndex),
    ];
  }

  Future<void> _runScrollRasterBatch(
    List<({String pageId, int sourceIndex})> batch,
    int generation,
    int requestId,
  ) async {
    var changed = false;
    try {
      for (final entry in batch) {
        if (_disposed ||
            generation != _scrollVectorGeneration ||
            !_isScrollReaderActive) {
          return;
        }
        final desiredNow = {
          for (final item in _desiredScrollVectorPages()) item.pageId,
        };
        if (!desiredNow.contains(entry.pageId)) continue;
        final summary = _pages.cast<PageSummary?>().firstWhere(
          (p) => p?.id == entry.pageId,
          orElse: () => null,
        );
        final w = summary?.width ?? 595.276;
        final h = summary?.height ?? 841.89;
        final scale = _baseRasterScaleFor(w, h);
        final loaded = await _scrollRasters.load(entry.pageId, () async {
          final rendered = await repository.renderBookPageRgba(
            documentId,
            entry.sourceIndex,
            scale: scale,
          );
          if (rendered == null) return null;
          final image = await decodeRgbaImage(
            rendered.pixels,
            rendered.width,
            rendered.height,
          );
          return BookRasterCache.wrap(image, ui.Size(w, h), scale);
        });
        if (_disposed ||
            generation != _scrollVectorGeneration ||
            !_isScrollReaderActive) {
          return;
        }
        if (loaded != null) {
          changed = true;
          _notify();
        }
      }
    } catch (_) {
      // Unavailable entries are marked inside BookRasterCache.load.
    } finally {
      if (requestId == _scrollVectorRequestId) {
        _scrollVectorInFlight = false;
      }
      if (!_disposed &&
          generation == _scrollVectorGeneration &&
          _isScrollReaderActive) {
        if (!changed) _scheduleScrollVectors();
        if (changed) _scheduleScrollVectors();
      }
    }
  }

  BookRasterPage? readerRasterForPage(String pageId) {
    if (_disposed) return null;
    final scroll = _scrollRasters[pageId];
    if (scroll != null) return scroll;
    return _rasters[pageId];
  }

  /// Retains embedded assets and book raster media across all visible
  /// pages of a 2-page spread inside `_scrollRasters` so sibling spread pages
  /// never evict each other or drop right-page images.
  void retainSpreadPages(List<PageModel> visiblePages) => _retainSpreadPagesImpl(visiblePages);

  List<BookLink> readerLinksForDocumentPage(int index) => _readerLinksForDocumentPageImpl(index);

  /// Cached text lines for the book source page at [documentIndex], if its
  /// reader data has already been loaded. Note pages, out-of-range indexes and
  /// unavailable data return an empty list. Promotes the cached entry in the
  /// bounded reader-data LRU.
  List<PageTextLine> readerTextLinesForDocumentPage(int documentIndex) => _readerTextLinesForDocumentPageImpl(documentIndex);

  /// Ensures the text lines for the book source page at [documentIndex] are
  /// loaded, fetching a single source page once and deduplicating concurrent
  /// callers. Failures and unavailable books resolve to an empty list without
  /// throwing. Read-only safe: never writes files or settings.
  Future<List<PageTextLine>> ensureReaderTextLinesForPageIndex(
    int documentIndex,
  ) => _ensureReaderTextLinesForPageIndexImpl(documentIndex);

  int _navigationGeneration = 0;

  Future<bool> goToPage(int index) => _navigateToPageIndex(index);

  /// Records a jump origin page index so the user can return with [jumpBack].
  void recordJumpOrigin(int fromIndex) => _recordJumpOriginImpl(fromIndex);

  /// Jumps to [index] while recording the current page on the jump-back stack
  /// when navigating away from the current page.
  Future<bool> jumpToPage(int index) => _jumpToPageImpl(index);

  /// Navigates back to the most recent jump origin without pushing onto the
  /// stack again. Restores the entry if navigation fails (e.g. save failure).
  Future<bool> jumpBack() => _jumpBackImpl();

  Future<bool> turnPage(int delta) async => goToPage(_pageIndex + delta);

  // ---------------------------------------------------------------------------
  // Book reader resources, search, text selection and bookmarks
  // ---------------------------------------------------------------------------

  Future<bool> goToSourcePage(int sourceIndex) async {
    if (_disposed || !_meta.isBook || sourceIndex < 0) return false;
    final index = _sourceToDocumentIndex(sourceIndex);
    if (index == null) return false;
    return _navigateToPageIndex(index);
  }

  Future<bool> goToBookLink(BookLink link) => _goToBookLinkImpl(link);

  Future<void> loadCurrentPageReaderData() => _loadCurrentPageReaderDataImpl();

  Future<BookReaderInfo?> loadReaderInfo({bool refresh = false}) => _loadReaderInfoImpl(refresh: refresh);

  Future<void> searchInBook(String query) => _searchInBookImpl(query);

  void clearBookSearch() => _clearBookSearchImpl();

  Future<bool> goToSearchMatch(int index) => _goToSearchMatchImpl(index);

  Future<bool> nextSearchMatch({bool forward = true}) => _nextSearchMatchImpl(forward: forward);

  bool beginTextSelection(ui.Offset pagePoint) => _beginTextSelectionImpl(pagePoint);

  bool extendTextSelection(ui.Offset pagePoint) => _extendTextSelectionImpl(pagePoint);

  bool selectWordAt(ui.Offset pagePoint) => _selectWordAtImpl(pagePoint);

  /// Moves the logical start or end handle to [pagePoint] while preserving
  /// the opposite normalized endpoint. Falls back to the nearest glyph within
  /// a generous radius so dragging across line gaps stays fluid.
  bool setSelectionHandle({required bool start, required ui.Offset pagePoint}) => _setSelectionHandleImpl(start: start, pagePoint: pagePoint);

  void clearTextSelection() {
    if (_disposed) return;
    if (!_hasTextSelectionState()) return;
    _clearTextSelectionState();
    _notify();
  }

  /// Converts the active PDF/book text selection into clean per-line
  /// highlighter [StrokeElement] annotations on the active editable layer.
  /// Returns `true` when at least one highlight stroke was created.
  ///
  /// When [clearSelection] is `false` (default), the active text selection is
  /// kept so users can highlight first and immediately capture to Memo/Todo/Note
  /// or copy without re-selecting.
  bool highlightSelectedText({ui.Color? color, bool clearSelection = false}) => _highlightSelectedTextImpl(color: color, clearSelection: clearSelection);

  /// Creates a Markdown blockquote [TextElement] from the active PDF/book text
  /// selection, positioned neatly beside the selection within page bounds.
  /// Appends a formatted Markdown quote box onto the active page (used for
  /// cross-pane Quote-to-Split-Note workflows).
  bool appendQuotedText(String rawText, {String? sourceLabel}) => _appendQuotedTextImpl(rawText, sourceLabel: sourceLabel);

  bool quoteSelectedTextToNote() => _quoteSelectedTextToNoteImpl();

  void setReaderMode(bool enabled) => _setReaderModeImpl(enabled);

  Future<void> reloadBookmarks() => _reloadBookmarksImpl();

  String? toggleBookmark(String pageId) => _toggleBookmarkImpl(pageId);

  String? setBookmarkLabel(String pageId, String label) => _setBookmarkLabelImpl(pageId, label);

  String? removeBookmark(String pageId) => _removeBookmarkImpl(pageId);

  List<({int index, BookmarkEntry entry})> _pruneOrphanBookmarksBestEffort() {
    if (_disposed) return const [];
    final validPageIds = {for (final page in _pages) page.id};
    final removed = <({int index, BookmarkEntry entry})>[];
    for (var i = 0; i < _bookmarks.length; i++) {
      final entry = _bookmarks[i];
      if (!validPageIds.contains(entry.pageId)) {
        removed.add((index: i, entry: entry));
      }
    }
    if (removed.isEmpty) return const [];
    _bookmarks.removeWhere((entry) => !validPageIds.contains(entry.pageId));
    if (!readOnly) {
      final encoded = encodeBookmarks(_bookmarks);
      if (encoded != null) {
        try {
          repository.setSetting(bookmarksSettingKey(documentId), encoded);
        } catch (_) {
          // Bookmark cleanup is best effort and must not break page operations.
        }
      }
    }
    return removed;
  }

  void _restorePrunedBookmarks(
    List<({int index, BookmarkEntry entry})> removed,
  ) {
    if (_disposed || removed.isEmpty) return;
    final validPageIds = {for (final page in _pages) page.id};
    final ordered = List<({int index, BookmarkEntry entry})>.from(removed)
      ..sort((a, b) => a.index.compareTo(b.index));
    var changed = false;
    for (final item in ordered) {
      if (!validPageIds.contains(item.entry.pageId)) continue;
      if (_bookmarks.any((entry) => entry.pageId == item.entry.pageId)) {
        continue;
      }
      final at = item.index.clamp(0, _bookmarks.length).toInt();
      _bookmarks.insert(at, item.entry);
      changed = true;
    }
    if (!changed || readOnly) return;
    final encoded = encodeBookmarks(_bookmarks);
    if (encoded == null) return;
    try {
      repository.setSetting(bookmarksSettingKey(documentId), encoded);
    } catch (_) {
      // Restoring bookmarks is best effort and must not break undo/redo.
    }
  }

  Future<Map<String, ui.Image>> loadImagesForPage(PageModel page) =>
      assetCache.loadMany(_assetIdsFor(page));

  /// Like [loadImagesForPage] but keeps the images pinned until the caller
  /// releases the returned lease. Callers that render asynchronously (PNG/PDF
  /// export) should prefer this API and release in `finally`.
  Future<AssetImageLease> loadImagesLeaseForPage(PageModel page) =>
      assetCache.loadManyLease(_assetIdsFor(page));

  /// Releases heavy GPU raster, vector, and thumbnail caches when this tab is
  /// inactive in the background or under OS memory pressure. Preserves unsaved
  /// edits, undo history, and the current page model.
  void releaseBackgroundResources() => _releaseBackgroundResourcesImpl();

  /// Re-warms the active page's raster and asset representations if GPU caches
  /// were released while this tab was inactive in the background.
  void ensureForegroundResources() => _ensureForegroundResourcesImpl();

  Uint8List? peekThumbnail(PageSummary summary) => _thumbnails.peek(summary.id);

  Future<Uint8List?> thumbnailFor(PageSummary summary) => _thumbnailForImpl(summary);

  // ---------------------------------------------------------------------------
  // Persistence
  // ---------------------------------------------------------------------------

  /// Synchronously commits live gestures and flushes any pending debounced
  /// edits without suspending on async scroll-anchor page loads. Used by
  /// synchronous teardown paths like `WorkspaceController.dispose()`.
  bool flushSync() => _flushSyncImpl();

  /// Commits pending edits immediately. Returns false when saving failed and
  /// the caller should not navigate away or close the document.
  Future<bool> flush() => _flushImpl();

  void retrySave() {
    if (_disposed) return;
    _commitLiveGestures();
    _saveNow();
  }

  // ---------------------------------------------------------------------------
  // History
  // ---------------------------------------------------------------------------

  void undo() => _undoImpl();

  void redo() => _redoImpl();

  // ---------------------------------------------------------------------------
  // Tools and brush state
  // ---------------------------------------------------------------------------

  void setTool(EditorTool tool, {ui.PointerDeviceKind? inputKind}) => _setToolImpl(tool, inputKind: inputKind);

  /// Restores the active toolbar display to the stylus tool when leaving
  /// Reader mode without overwriting the independent finger tool (default Hand).
  void restoreAnnotateTool() => _restoreAnnotateToolImpl();

  void setShapeKind(ShapeKind kind) {
    if (_disposed) return;
    _commitLiveGestures();
    _shapeKind = kind;
    _notify();
  }

  void setAdditiveSelection(bool enabled) {
    if (_disposed) return;
    _additiveSelection = enabled;
    _notify();
  }

  // Always-on independent per-device tool slots (Procreate / Concepts style):
  // - Finger defaults to Hand (pan/scroll) and remembers the tool tapped by finger.
  // - Stylus defaults to Pen and remembers the tool tapped by stylus.
  // - Mouse/trackpad follows the active displayed tool (`_tool`).
  EditorTool _fingerTool = EditorTool.hand;
  late EditorTool _stylusTool = readOnly ? EditorTool.hand : EditorTool.pen;

  EditorTool get fingerTool => _fingerTool;
  EditorTool get stylusTool => _stylusTool;

  static bool _isMutatingTool(EditorTool tool) =>
      tool != EditorTool.select &&
      tool != EditorTool.textSelect &&
      tool != EditorTool.hand &&
      tool != EditorTool.laser;

  /// Resolves the effective tool for an incoming pointer event so finger touch
  /// and active stylus always operate with their own independently chosen tools.
  EditorTool effectiveToolForPointer(ui.PointerDeviceKind kind) => _effectiveToolForPointerImpl(kind);

  void setScribbleToErase(bool enabled) => _setScribbleToEraseImpl(enabled);

  void setSmartStraightHighlighter(bool enabled) => _setSmartStraightHighlighterImpl(enabled);

  void setMultiFingerGestures(bool enabled) => _setMultiFingerGesturesImpl(enabled);

  void setQuickShape(bool enabled) => _setQuickShapeImpl(enabled);

  /// Inserts a reusable [VectorStamp] as an atomic undoable multi-stroke group
  /// and auto-selects it so the user can immediately reposition/scale/rotate it.
  bool insertStamp(
    VectorStamp stamp, {
    ui.Offset? center,
    double size = 92.0,
  }) => _insertStampImpl(stamp, center: center, size: size);

  /// Captures the currently selected strokes into [customStamps] (`editor.customStamps`).
  bool saveSelectionAsStamp(String name) => _saveSelectionAsStampImpl(name);

  /// Removes a saved custom stamp by [stampId].
  bool deleteCustomStamp(String stampId) => _deleteCustomStampImpl(stampId);

  void setActiveColor(ui.Color color) => _setActiveColorImpl(color);

  void applyBrushPreset(BrushPreset preset) => _applyBrushPresetImpl(preset);

  void setActiveWidth(double width) => _setActiveWidthImpl(width);

  void setEraserMode(EraserMode mode) {
    if (_disposed) return;
    _eraserMode = mode;
    _notify();
  }

  void setEraseAllLayers(bool value) {
    if (_disposed) return;
    _eraseAllLayers = value;
    _notify();
  }

  void setEraserHighlighterOnly(bool value) {
    if (_disposed) return;
    if (_eraserHighlighterOnly == value) return;
    _eraserHighlighterOnly = value;
    _notify();
  }

  void setEraserRadius(double radius) {
    if (_disposed) return;
    final clamped = radius.clamp(4.0, 48.0).toDouble();
    if (_eraserRadius == clamped) return;
    _eraserRadius = clamped;
    _notify();
  }

  void setLassoRectangle(bool value) {
    if (_disposed) return;
    _lassoRectangle = value;
    _notify();
  }

  // ---------------------------------------------------------------------------
  // Drawing / erasing
  // ---------------------------------------------------------------------------

  bool get canDraw {
    if (readOnly) return false;
    final layer = activeLayer;
    return layer != null && layer.visible && !layer.locked;
  }

  /// Checks write access and shows the right localized notice when the active
  /// layer is hidden or locked. Called when a drawing gesture starts.
  bool requestDrawingAllowed() {
    if (!_requireWritable()) return false;
    return _editableLayer() != null;
  }

  /// Commits a stroke drawn directly on page [pageIndex] in continuous scroll.
  bool addScrollStroke(
    int pageIndex,
    List<ui.Offset> points,
    List<double> pressures,
    bool highlighter, {
    BrushKind? brush,
  }) => _addScrollStrokeImpl(pageIndex, points, pressures, highlighter, brush: brush);

  /// Atomically erases ink strokes on page [pageIndex] intersected by a
  /// Scribble-to-Erase gesture in continuous scroll mode.
  int scribbleEraseScrollStrokes(
    int pageIndex,
    List<ui.Offset> scribblePoints, {
    double extraRadius = 4.0,
  }) => _scribbleEraseScrollStrokesImpl(pageIndex, scribblePoints, extraRadius: extraRadius);

  /// Erases strokes along a segment on page [pageIndex] in continuous scroll.
  bool eraseScrollSegment(int pageIndex, ui.Offset from, ui.Offset to) {
    if (!_ensureScrollEditPage(pageIndex)) return false;
    eraseSegment(from, to);
    return true;
  }

  void eraseScrollEnd() => eraseEnd();

  void addStroke(
    List<ui.Offset> points,
    List<double> pressures,
    bool highlighter, {
    BrushKind? brush,
  }) => _addStrokeImpl(points, pressures, highlighter, brush: brush);

  bool addShape({
    required ShapeKind kind,
    required ui.Offset start,
    required ui.Offset end,
    double minimumExtent = 2.0,
    bool constrain = false,
  }) => _addShapeImpl(kind: kind, start: start, end: end, minimumExtent: minimumExtent, constrain: constrain);

  void eraseBegin() => _eraseBeginImpl();

  void eraseAt(ui.Offset point) => eraseSegment(point, point);

  /// Sweeps the eraser along the capsule from [from] to [to] so fast pointer
  /// drags never tunnel through thin strokes.
  void eraseSegment(ui.Offset from, ui.Offset to) => _eraseSegmentImpl(from, to);

  void eraseEnd() => _eraseEndImpl();

  // ---------------------------------------------------------------------------
  // Selection, transforms, clipboard
  // ---------------------------------------------------------------------------

  void clearSelection() => _clearSelectionImpl();

  bool selectAt(ui.Offset point, {bool additive = false}) => _selectAtImpl(point, additive: additive);

  void selectByPolygon(List<ui.Offset> polygon, bool rectangle, {bool additive = false}) => _selectByPolygonImpl(polygon, rectangle, additive: additive);

  bool selectAll() => _selectAllImpl();

  List<({CanvasElement element, ui.Rect bounds})> _selectedVisibleEntries(
    PageModel page,
  ) {
    final entries = <({CanvasElement element, ui.Rect bounds})>[];
    for (final layer in page.layers) {
      if (!layer.visible || layer.locked) continue;
      for (final element in layer.elements) {
        if (!_selectedIds.contains(element.id)) continue;
        entries.add((element: element, bounds: element.visualBounds));
      }
    }
    return entries;
  }

  bool alignSelection(SelectionAlign align) => _alignSelectionImpl(align);

  bool distributeSelection({required bool horizontal}) => _distributeSelectionImpl(horizontal: horizontal);

  bool bringSelectionToFront() => _reorderSelectionZ(toFront: true);

  bool sendSelectionToBack() => _reorderSelectionZ(toFront: false);

  void beginSelectionTransform() => _beginSelectionTransformImpl();

  void updateSelectionRotation(double radians) => _updateSelectionRotationImpl(radians);

  /// Reflows a single selected [TextElement]'s horizontal bounds without
  /// altering its [fontSize], auto-expanding height to keep content visible.
  void updateSelectionTextReflow(double left, double right) => _updateSelectionTextReflowImpl(left, right);

  bool recolorSelectedStrokes(ui.Color color, {bool? highlighterOnly}) => _recolorSelectedStrokesImpl(color, highlighterOnly: highlighterOnly);

  bool setSelectedStrokesWidth(double width, {bool? highlighterOnly}) => _setSelectedStrokesWidthImpl(width, highlighterOnly: highlighterOnly);

  bool setSelectedStrokesBrush(BrushKind brush) => _setSelectedStrokesBrushImpl(brush);

  bool convertSelectedStrokesToShapes() => _convertSelectedStrokesToShapesImpl();

  void updateSelectionTranslation(ui.Offset totalDelta) => _updateSelectionTranslationImpl(totalDelta);

  void updateSelectionScale(ui.Rect bounds) => _updateSelectionScaleImpl(bounds);

  void endSelectionTransform() {
    final before = _transformBeforePage;
    _resetTransformState();
    if (_disposed || before == null) return;
    _finishLivePageChange(before, label: 'transform');
  }

  void nudgeSelection(ui.Offset delta) => _nudgeSelectionImpl(delta);

  /// Selected [TextElement] cards on the current page.
  List<TextElement> get selectedTextElements {
    final page = _page;
    if (page == null || _selectedIds.isEmpty) return const [];
    final out = <TextElement>[];
    for (final layer in page.layers) {
      if (!layer.visible) continue;
      for (final el in layer.elements) {
        if (el is TextElement && _selectedIds.contains(el.id)) {
          out.add(el);
        }
      }
    }
    return out;
  }

  /// Number of selected logical card units that can be linked or auto-arranged
  /// (treating docked visual excerpt Image+Caption pairs as a single unit so
  /// pinning one visual card never offers bogus self-connect).
  int get selectedConnectableCount {
    final page = _page;
    if (page == null || _selectedIds.length < 2) return 0;
    final selectedCards = <CanvasElement>[];
    final connectors = <StrokeElement>[];
    for (final layer in page.layers) {
      if (!layer.visible) continue;
      for (final el in layer.elements) {
        if (el is StrokeElement && el.isConnector) {
          connectors.add(el);
        } else if (_selectedIds.contains(el.id) &&
            (el is TextElement || el is ImageElement || el is AttachmentElement)) {
          selectedCards.add(el);
        }
      }
    }
    if (selectedCards.length < 2) return selectedCards.length;
    final captionPairs = detectVisualExcerptCaptionPairs(
      selectedCards,
      connectors,
    );
    return selectedCards.length - captionPairs.length;
  }

  /// Whether this page currently has at least one visible unlocked layer
  /// capable of receiving a newly pinned Study Board card.
  bool get hasEditableLayer {
    if (_disposed || readOnly) return false;
    final page = _page;
    if (page == null) return false;
    if (_editableLayer() != null) return true;
    return page.layers.any((l) => l.visible && !l.locked);
  }

  /// Pins a linked PDF/EPUB/Note excerpt card onto this page in a clean,
  /// non-overlapping spatial masonry layout, embedding a clickable Sprint 17
  /// `[[SourceTitle#pN]]` deep-link header pill.
  TextElement? addExcerptCard({
    required String sourceTitle,
    required int sourcePageIndex,
    required String excerpt,
    bool isInfiniteSource = false,
  }) => _addExcerptCardImpl(sourceTitle: sourceTitle, sourcePageIndex: sourcePageIndex, excerpt: excerpt, isInfiniteSource: isInfiniteSource);

  /// Adds a freely authored Markdown card onto the current page's editable
  /// layer using the spatial masonry layout.
  TextElement? addCustomMarkdownCard({required String markdown}) => _addCustomMarkdownCardImpl(markdown: markdown);

  /// Connects 2+ selected cards in reading order with live auto-routing cubic
  /// Bézier connector arrows (skipping pairs already connected). Returns the
  /// number of new connectors created.
  int connectSelectedCards({ui.Color? color}) => _connectSelectedCardsImpl(color: color);

  /// Auto-arranges 2+ selected cards into a clean layered Mindmap/DAG (when
  /// connected by arrows) or crisp masonry grid, automatically re-routing all
  /// live Bézier connector arrows in ONE atomic undoable step.
  int autoArrangeSelectedCards() => _autoArrangeSelectedCardsImpl();

  /// Pins a crisp cropped PDF/EPUB figure snapshot onto this Study Board as a
  /// framed [ImageElement] paired with a clickable `[[SourceTitle#pN]]` caption
  /// below it in one atomic undoable batch.
  ({ImageElement image, TextElement caption})? addVisualExcerptCard({
    required String assetId,
    required double aspectRatio,
    required String sourceTitle,
    required int sourcePageIndex,
    ui.Rect? normalizedRegion,
  }) {
    if (!_requireWritable() || assetId.isEmpty) return null;
    _commitLiveGestures();
    final page = _page;
    if (page == null) return null;
    var layer = _editableLayer();
    if (layer == null) {
      for (final candidate in page.layers) {
        if (candidate.visible && !candidate.locked) {
          layer = candidate;
          break;
        }
      }
    }
    if (layer == null) return null;
    final safeAspect = (aspectRatio.isFinite && aspectRatio > 0.05)
        ? aspectRatio.clamp(0.15, 8.0).toDouble()
        : 1.4;
    final cardWidth = _meta.isInfinite
        ? 300.0
        : math.min(280.0, math.max(180.0, page.width - 72.0));
    final imgHeight = (cardWidth / safeAspect).clamp(72.0, 380.0).toDouble();
    final imgWidth = (imgHeight * safeAspect).clamp(96.0, cardWidth).toDouble();
    const captionGap = 6.0;
    final captionWidth = _meta.isInfinite
        ? math.max(imgWidth, 220.0)
        : math.min(math.max(imgWidth, 220.0), math.max(120.0, page.width - 48.0));
    final captionMd = formatPageWikiLink(
      sourceTitle,
      sourcePageIndex,
      normalizedRegion: normalizedRegion,
    );
    final captionText = captionMd.isEmpty ? sourceTitle : captionMd;
    final inkColor =
        _paperTone.isDark ? const ui.Color(0xFFE8E6E1) : AppColors.ink;
    final captionMetrics = measureMarkdownText(
      markdown: captionText,
      maxWidth: captionWidth,
      fontSize: 13.5,
      lineHeight: 1.35,
      color: inkColor,
      align: TextAlignment.left,
    );
    final captionHeight = (captionMetrics.height + 8.0).clamp(28.0, 96.0).toDouble();
    final unitWidth = math.max(imgWidth, captionWidth);
    final totalHeight = imgHeight + captionGap + captionHeight;
    final origin = computeNextStudyBoardCardOrigin(
      page,
      cardWidth: unitWidth,
      cardHeight: totalHeight,
      columns: _meta.isInfinite ? 3 : 2,
    );
    final x = _meta.isInfinite
        ? origin.dx
        : origin.dx.clamp(24.0, math.max(24.0, page.width - unitWidth - 24.0));
    final y = _meta.isInfinite
        ? origin.dy
        : origin.dy.clamp(24.0, math.max(24.0, page.height - totalHeight - 24.0));

    final image = ImageElement(
      id: IdGenerator.next(),
      x: x.toDouble(),
      y: y.toDouble(),
      w: imgWidth,
      h: imgHeight,
      assetId: assetId,
    );
    final caption = TextElement(
      id: IdGenerator.next(),
      x: x.toDouble(),
      y: y.toDouble() + imgHeight + captionGap,
      w: captionWidth,
      h: captionHeight,
      markdown: captionText,
      fontSize: 13.5,
      lineHeight: 1.35,
      color: inkColor,
      align: TextAlignment.left,
      opacity: 1.0,
      cardTint: _meta.isInfinite ? CardTint.paper : CardTint.none,
    );
    final nextLayer = layer.copyWith(
      elements: [...layer.elements, image, caption],
    );
    final after = page.copyWith(
      layers: [for (final l in page.layers) l.id == layer.id ? nextLayer : l],
    );
    _selectedIds
      ..clear()
      ..add(image.id)
      ..add(caption.id);
    _applyPageChange(after, label: 'pin_visual_excerpt');
    return (image: image, caption: caption);
  }

  /// Appends a synthesized Book-to-Mindmap batch of [TextElement] cards and
  /// directed [StrokeElement] Bézier connectors onto the active unlocked layer
  /// in a single atomic Undoable command.
  int applySynthesizedMindmap({
    required List<TextElement> newCards,
    required List<StrokeElement> newConnectors,
  }) => _applySynthesizedMindmapImpl(newCards: newCards, newConnectors: newConnectors);

  /// Spawns a connected Mindmap child card to the right of [parentId] (or the
  /// single selected card) with a live horizontal Bézier connector in 1 atomic
  /// Undo step, automatically unfolding the parent and entering inline editing!
  TextElement? addMindmapChildCard({
    String? parentId,
    String initialMarkdown = '',
    bool startInlineEdit = true,
  }) => _addMindmapChildCardImpl(parentId: parentId, initialMarkdown: initialMarkdown, startInlineEdit: startInlineEdit);

  /// Spawns a sibling Mindmap card directly beneath [siblingId] (or the single
  /// selected card). If [siblingId] has a Mindmap parent, connects the new
  /// sibling from that same parent automatically!
  TextElement? addMindmapSiblingCard({
    String? siblingId,
    String initialMarkdown = '',
    bool startInlineEdit = true,
  }) => _addMindmapSiblingCardImpl(siblingId: siblingId, initialMarkdown: initialMarkdown, startInlineEdit: startInlineEdit);

  /// OneNote-style quick note container on Infinite Canvas: spawns a clean,
  /// borderless auto-growing Markdown container right at [worldPoint] and
  /// immediately focuses inline typing!
  TextElement? addQuickCanvasCard(
    ui.Offset worldPoint, {
    String initialMarkdown = '',
    bool startInlineEdit = true,
  }) => _addQuickCanvasCardImpl(worldPoint, initialMarkdown: initialMarkdown, startInlineEdit: startInlineEdit);

  /// Selects [rootId] (or the single selected card) PLUS all of its currently
  /// visible Mindmap descendants so dragging moves the whole branch together!
  int selectMindmapBranch({String? rootId}) => _selectMindmapBranchImpl(rootId: rootId);

  /// Re-lays out all visible connected Mindmap trees on the active Infinite
  /// Study Board into a crisp, zero-overlap left-to-right tree with horizontal
  /// Bézier connectors in 1 atomic Undoable step, and auto-fits the camera!
  int relayoutMindmapTree() => _relayoutMindmapTreeImpl();

  /// Builds a topologically sorted Markdown synthesis outline from the
  /// currently selected [TextElement] cards and any connector arrows between them.
  String buildSelectedCardsOutline() => _buildSelectedCardsOutlineImpl();

  void copySelection() => _copySelectionImpl();

  void pasteClipboard() => _pasteClipboardImpl();

  /// Pastes internal canvas elements if available, otherwise falls back to
  /// system clipboard text creating a cleanly sized [TextElement].
  Future<bool> pasteClipboardSmart({ui.Offset? center}) => _pasteClipboardSmartImpl(center: center);

  void duplicateSelection() {
    if (!_requireWritable() || _selectedIds.isEmpty) return;
    copySelection();
    pasteClipboard();
  }

  void deleteSelection() => _deleteSelectionImpl();

  // ---------------------------------------------------------------------------
  // Inserting and editing content
  // ---------------------------------------------------------------------------

  void addTextBox(String markdown, {required ui.Offset center, required bool infinite}) => _addTextBoxImpl(markdown, center: center, infinite: infinite);

  void editTextElement(String id, String markdown) => _editTextElementImpl(id, markdown);

  ({double x, double y, double w, double h}) _repairedTextGeometry(
    TextElement element,
    PageModel page,
  ) {
    const minWidth = 40.0;
    const minHeight = 24.0;
    final double minX;
    final double minY;
    final double maxX;
    final double maxY;
    if (_meta.isInfinite) {
      minX = kInfiniteCanvasBounds.left;
      minY = kInfiniteCanvasBounds.top;
      maxX = kInfiniteCanvasBounds.right;
      maxY = kInfiniteCanvasBounds.bottom;
    } else {
      minX = 0;
      minY = 0;
      maxX = page.width.isFinite && page.width > 0 ? page.width : 600.0;
      maxY = page.height.isFinite && page.height > 0 ? page.height : 800.0;
    }
    final x = element.x;
    final y = element.y;
    final w = element.w;
    final h = element.h;
    final right = x + w;
    final bottom = y + h;
    final valid = x.isFinite &&
        y.isFinite &&
        w.isFinite &&
        h.isFinite &&
        right.isFinite &&
        bottom.isFinite &&
        w >= minWidth &&
        h >= minHeight &&
        x >= minX &&
        y >= minY &&
        right <= maxX &&
        bottom <= maxY;
    if (valid) return (x: x, y: y, w: w, h: h);
    final maxWidth = math.max(minWidth, maxX - minX);
    final maxHeight = math.max(minHeight, maxY - minY);
    final repairedW = w.isFinite
        ? w.clamp(minWidth, maxWidth).toDouble()
        : minWidth;
    final repairedH = h.isFinite
        ? h.clamp(minHeight, maxHeight).toDouble()
        : minHeight;
    final rawX = x.isFinite ? x : minX;
    final rawY = y.isFinite ? y : minY;
    final repairedX = rawX
        .clamp(minX, math.max(minX, maxX - repairedW))
        .toDouble();
    final repairedY = rawY
        .clamp(minY, math.max(minY, maxY - repairedH))
        .toDouble();
    return (x: repairedX, y: repairedY, w: repairedW, h: repairedH);
  }

  bool updateTextElementStyle(
    String id, {
    double? fontSize,
    double? lineHeight,
    ui.Color? color,
    TextAlignment? align,
    double? opacity,
  }) => _updateTextElementStyleImpl(id, fontSize: fontSize, lineHeight: lineHeight, color: color, align: align, opacity: opacity);

  /// Explicitly resizes the text box [id] to fit its rendered Markdown
  /// content while keeping its position, width, Markdown and style fields.
  bool fitTextElementToContent(String id) => _fitTextElementToContentImpl(id);

  void addBodyText(String markdown) => _addBodyTextImpl(markdown);

  bool updateBodyStyle({
    double? fontSize,
    double? lineHeight,
    ui.Color? color,
    TextAlignment? align,
    double? opacity,
  }) => _updateBodyStyleImpl(fontSize: fontSize, lineHeight: lineHeight, color: color, align: align, opacity: opacity);

  void addImageElement({
    required String assetId,
    required double aspectRatio,
    required ui.Offset center,
    required bool infinite,
  }) => _addImageElementImpl(assetId: assetId, aspectRatio: aspectRatio, center: center, infinite: infinite);

  void updateImageElement(
    String id, {
    double? cropLeft,
    double? cropTop,
    double? cropRight,
    double? cropBottom,
    num? rotation,
    bool? flipH,
    bool? flipV,
  }) => _updateImageElementImpl(id, cropLeft: cropLeft, cropTop: cropTop, cropRight: cropRight, cropBottom: cropBottom, rotation: rotation, flipH: flipH, flipV: flipV);

  void addAttachmentElement({
    required AssetInfo asset,
    required ui.Offset center,
    required bool infinite,
  }) => _addAttachmentElementImpl(asset: asset, center: center, infinite: infinite);

  /// Guarded asset upload entry point for editor UI callers. Returns null when
  /// the controller is read-only/disposed or the upload finished after dispose
  /// (in which case the created asset is removed again when unreferenced).
  Future<AssetInfo?> addAssetFromFile(
    String sourcePath, {
    String kind = 'attachment',
    String? name,
    String? mime,
  }) => _addAssetFromFileImpl(sourcePath, kind: kind, name: name, mime: mime);

  Future<void> openAttachment(AttachmentElement element) =>
      openAsset(element.assetId, element.name, mime: element.mime);

  Future<void> openAsset(String assetId, String name, {String mime = 'application/octet-stream'}) => _openAssetImpl(assetId, name, mime: mime);

  // ---------------------------------------------------------------------------
  // Layers
  // ---------------------------------------------------------------------------

  void selectLayer(String id) {
    if (_disposed) return;
    final page = _page;
    if (page == null || page.layerById(id) == null) return;
    _activeLayerId = id;
    _notify();
  }

  void addLayer() => _addLayerImpl();

  void deleteLayer(String id) => _deleteLayerImpl(id);

  void renameLayer(String id, String name) => _renameLayerImpl(id, name);

  void setLayerVisibility(String id, bool visible) {
    _updateLayer(id, (layer) => layer.copyWith(visible: visible));
  }

  void setLayerLocked(String id, bool locked) {
    _updateLayer(id, (layer) => layer.copyWith(locked: locked));
  }

  void setLayerOpacity(String id, double opacity) {
    _updateLayer(id, (layer) => layer.copyWith(opacity: opacity.clamp(0.0, 1.0).toDouble()));
  }

  void moveLayer(String id, int delta) => _moveLayerImpl(id, delta);

  // ---------------------------------------------------------------------------
  // Metadata and brushes
  // ---------------------------------------------------------------------------

  Future<void> rename(String title) => _renameImpl(title);

  Future<void> setPressureCurve(bool highlighter, List<ui.Offset> curve) => _setPressureCurveImpl(highlighter, curve);

  /// Keeps an open editor in sync when metadata is renamed elsewhere (for
  /// example from the library card menu).
  void applyExternalMeta({required String title, int? updatedAt}) {
    if (_disposed) return;
    _meta = _meta.copyWith(title: title, updatedAt: updatedAt ?? _meta.updatedAt);
    _notify();
  }

  /// Reloads the active page and invalidates cached pages & history after an
  /// out-of-band disk update (such as atomic `[[Wiki-Link]]` refactoring on
  /// rename of a document). Skips if this tab still has unflushed local edits.
  void reloadCurrentPageFromDisk() => _reloadCurrentPageFromDiskImpl();

  // ---------------------------------------------------------------------------
  // Page structure
  // ---------------------------------------------------------------------------

  static List<PageSummary> _reindex(List<PageSummary> pages) => [
    for (var i = 0; i < pages.length; i++) pages[i].copyWith(index: i),
  ];

  bool canReorderPage(int index) {
    if (_disposed || readOnly) return false;
    if (_pages.length < 2) return false;
    if (index < 0 || index >= _pages.length) return false;
    if (_meta.isBook && !_pages[index].isNotePage) return false;
    return true;
  }

  bool reorderPage(int from, int to) => _reorderPageImpl(from, to);

  bool setPageMargins(PageMargins margins) => _setPageMarginsImpl(margins);

  bool setPageBackground(PageBackground background) => _setPageBackgroundImpl(background);

  static const int maxPageTitleLength = 120;

  static String cleanPageTitle(String raw) {
    final collapsed = raw
        .replaceAll(RegExp(r'[\r\n\u2028\u2029]+'), ' ')
        .replaceAll(RegExp(r'[ \t]+'), ' ')
        .trim();
    if (collapsed.length <= maxPageTitleLength) return collapsed;
    return collapsed.substring(0, maxPageTitleLength).trimRight();
  }

  bool renameCurrentPage(String rawTitle) => renamePage(_pageIndex, rawTitle);

  bool renamePage(int index, String rawTitle) => _renamePageImpl(index, rawTitle);

  bool addPageAfterCurrent({PageBackground? background}) => _addPageAfterCurrentImpl(background: background);

  bool duplicateCurrentPage() => _duplicateCurrentPageImpl();

  bool deleteCurrentPage() => _deleteCurrentPageImpl();

  // ---------------------------------------------------------------------------
  // Lifecycle
  // ---------------------------------------------------------------------------

  @override
  void dispose() {
    if (_disposed) return;
    _commitLiveGestures();
    if (!readOnly && hasUnsavedChanges) {
      flushSync();
    }
    if (_isScrollReaderActive) {
      unawaited(_commitPendingScrollAnchorCandidate(loadMissing: false));
    }
    _disposed = true;
    _vectorGeneration++;
    _scrollVectorGeneration++;
    _readerWindowGeneration++;
    _readerAnchorGeneration++;
    _scrollVectorInFlight = false;
    _readerScrollAnchorCandidatePageId = null;
    for (final task in _readerPageLoadsInFlight.values) {
      task.complete(null);
    }
    _readerPageLoadsInFlight.clear();
    _readerInfoGeneration++;
    _readerLabelIndex = ReaderPageLabelIndex.empty;
    _readerDataGeneration++;
    _bookSearchGeneration++;
    _readerInfoInFlight = null;
    _readerDataCurrentFuture = null;
    _readerDataPendingIndexes = {};
    _readerTextLoadsInFlight.clear();
    _textLayerLoading = false;
    _assetIdsPage = null;
    _assetIdsCache = const {};
    _clearTextSelectionState();
    _flatTextLines = null;
    _flatTextChars = const [];
    _saveTimer?.cancel();
    _saveTimer = null;
    _maxSaveTimer?.cancel();
    _maxSaveTimer = null;
    assetCache.removeListener(_onAssetCacheChanged);
    assetCache.dispose();
    _rasters.dispose();
    _scrollRasters.dispose();
    _clearZoomTile();
    _clearScrollZoomTiles();
    for (final entry in _retiredZoomTiles) {
      entry.timer.cancel();
      entry.tile.dispose();
    }
    _retiredZoomTiles.clear();
    _deferredNotifyTimer?.cancel();
    _deferredNotifyTimer = null;
    _regionFocusTimer?.cancel();
    _regionFocusTimer = null;
    _regionFocusHalo = null;
    _thumbnails.clear();
    brushState.dispose();
    saveStatusNotifier.dispose();
    toolNotifier.dispose();
    chromeNotifier.dispose();
    notice.dispose();
    super.dispose();
  }
}
